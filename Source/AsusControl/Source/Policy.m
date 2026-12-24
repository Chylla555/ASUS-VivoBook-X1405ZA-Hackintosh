// Pure decisions, separated from firmware, launchd and the preference pane.
#import "Policy.h"
#import "ChargeLimit.h"
#include <math.h>

NSDictionary *AsusDefaultPreferences(void) {
    return @{@"FanManaged":@NO, @"ManualProfile":@0,
        @"FnManaged":@NO, @"FnHotkeys":@YES,
        @"ChargeLimit":@100,
        // CPU limits are managed from the first install: 45 W base power and
        // 55 W maximum turbo power. The firmware's higher PL1 must not become
        // the default.
        @"CPUManaged":@YES, @"CPUSustainedWatts":@45, @"CPUPeakWatts":@55,
        @"BacklightSleepMode":@0, @"BacklightTimeout":@60};
}
BOOL AsusChargeLimitManaged(NSDictionary *p) {
    // 100% is the default and does not keep the login helper alive by itself.
    // An explicit 100% selection is still sent once by the foreground action.
    NSInteger limit = [p[@"ChargeLimit"] integerValue];
    return limit == 60 || limit == 80;
}
BOOL AsusChargeLimitAdoptable(NSDictionary *p, NSDictionary *h, NSDictionary *state, uint64_t seenHotkeyCount) {
    // Read-side rule: only a value the driver acknowledged this session can be
    // adopted, and only when it provably came from outside the app. A pane
    // change in flight keeps the helper's old revision, so it is never undone.
    NSNumber *applied = h[@"ChargeLimitRequested"];
    if (![applied isKindOfClass:NSNumber.class] || ![h[@"ChargeLimitAvailable"] boolValue] ||
        ![@[@60, @80, @100] containsObject:applied]) return NO;
    if ([p[@"ChargeLimit"] integerValue] == applied.integerValue) return NO;
    NSNumber *count = h[@"ChargeLimitHotkeyCount"];
    if ([count isKindOfClass:NSNumber.class] && count.unsignedLongLongValue != seenHotkeyCount) return YES;
    NSString *revision = state[@"Revision"];
    return !state[@"ChargeIntent"] && !state[@"FailedFamilies"][@"ChargeIntent"] &&
        [revision isKindOfClass:NSString.class] && [revision isEqual:p[@"Revision"]];
}
BOOL AsusNeedsAgent(NSDictionary *p) {
    return [p[@"FanManaged"] boolValue] || [p[@"FnManaged"] boolValue] ||
        [p[@"CPUManaged"] boolValue] ||
        AsusChargeLimitManaged(p) || [p[@"BacklightSleepMode"] integerValue] != 0;
}
BOOL AsusMicMuteActionNeeded(NSDictionary *h, NSDictionary *state) {
    if (![h[@"MicMuteLEDAvailable"] boolValue]) return NO;
    NSNumber *count = h[@"MicMuteToggleCount"];
    NSNumber *seen = state[@"MicMuteToggleCountObserved"];
    if (![count isKindOfClass:NSNumber.class] || ![seen isKindOfClass:NSNumber.class]) return NO;
    return count.unsignedLongLongValue != seen.unsignedLongLongValue;
}
NSInteger AsusEffectiveProfile(NSDictionary *p, NSDictionary *system) {
    BOOL ac = [system[@"ACPower"] boolValue];
    NSInteger profile = [p[@"ManualProfile"] integerValue];
    if (profile < 0 || profile > 3) return 0;
    // Full Speed and Performance are available on AC at any charge level, and
    // on battery from the hardware minimum (30% for this firmware) upwards.
    // They are not limited to AC-only operation.
    if (profile == 2 || profile == 3) {
        if (![system[@"PowerSourceKnown"] boolValue]) return 0;
        if (ac) return profile;
        NSInteger minimum = system[@"PerformanceMinimumBattery"] ? [system[@"PerformanceMinimumBattery"] integerValue] : 30;
        // Enforce the 30% policy even when an older driver still reports 40%.
        if (minimum > 30) minimum = 30;
        if (minimum > 0) {
            if (![system[@"BatteryKnown"] boolValue]) return 0;
            if ([system[@"BatteryPercent"] doubleValue] < minimum) return 0;
        }
    }
    return profile;
}
static BOOL performanceActive(NSDictionary *h) {
    return [h[@"ThermalProfileValid"] boolValue] && [h[@"ThermalProfile"] integerValue] == 2 &&
        [h[@"FanRequestedMode"] integerValue] != 1;
}
NSDictionary *AsusFanSessionPreferences(NSDictionary *p, NSDictionary *h, NSDictionary *system, NSDictionary *state) {
    NSMutableDictionary *next = [p mutableCopy];
    [next removeObjectsForKeys:@[@"AutoPerformanceOnAC",@"BatteryManaged",@"BatteryCare",@"FullChargeUntil"]];
    if (![p[@"FanManaged"] boolValue] || [p[@"ManualProfile"] integerValue] != 2) return next;
    NSString *boot = h[@"BootSessionID"];
    BOOL restarted = boot && ![state[@"FanBootSessionID"] isEqual:boot];
    double minimum = h[@"PerformanceMinimumBattery"] ? [h[@"PerformanceMinimumBattery"] doubleValue] : 30;
    if (minimum > 30) minimum = 30;
    double percent = [system[@"BatteryPercent"] doubleValue];
    BOOL onBattery = [system[@"PowerSourceKnown"] boolValue] && ![system[@"ACPower"] boolValue];
    // Unplugging no longer retires Performance; only a battery drop below the
    // minimum does. On AC the charge level never matters.
    BOOL low = onBattery && minimum > 0 && [system[@"BatteryKnown"] boolValue] && percent < minimum;
    // Retire the preference, rather than temporarily overriding it and later
    // restoring Performance on reconnect. This runs in the user session only.
    if (restarted || low) next[@"ManualProfile"] = @0;
    return next;
}
uint32_t AsusChargeLimitFirmwareTarget(NSInteger limit, NSDictionary *system) {
    if (limit != 60 && limit != 80) return (uint32_t)MAX(0, MIN(100, limit));
    // The macOS percentage is not CurrentCapacity/MaxCapacity: on the target
    // pack an 80% EC threshold stops at 79.5% of the ACPI full capacity but
    // the menu bar shows 83%. Measure that scale from the live sample instead
    // of assuming a constant, then aim one point below the selection like the
    // Windows app shows (59 for 60, 79 for 80).
    double displayed = [system[@"BatteryPercent"] doubleValue];
    double current = [system[@"BatteryRawCurrent"] doubleValue];
    double maximum = [system[@"BatteryRawMax"] doubleValue];
    if (!(displayed > 1 && displayed <= 100) || current <= 0 || maximum <= 0) return (uint32_t)limit;
    double displayFull = current * 100.0 / displayed;
    // Reject stale or mixed battery samples rather than writing a bad limit.
    if (displayFull < maximum * 0.85 || displayFull > maximum * 1.15) return (uint32_t)limit;
    // The EC stops about half a point below the written threshold (measured:
    // firmware 75 stopped at 74.5% of the full capacity). Round up so that
    // loss cannot pull the displayed stop below the requested reference.
    uint32_t firmware = (uint32_t)ceil((limit - 1) * displayFull / maximum);
    if (firmware < 1) firmware = 1;
    if (firmware >= (uint32_t)limit) firmware = (uint32_t)limit - 1;
    return firmware;
}
static uint32_t chargeLimitActionValue(NSDictionary *h, NSDictionary *system, NSInteger charge) {
    uint32_t firmware = AsusChargeLimitFirmwareTarget(charge, system);
    // The calibrated command carries both values and needs driver revision 8.
    // Fall back to the explicit 12/13/14 family for older builds or when the
    // battery sample is unavailable.
    if (firmware != (uint32_t)charge && [h[@"AsusControlRevision"] integerValue] >= 8)
        return AsusChargeLimitDeviceCommand((uint32_t)charge, firmware);
    return charge == 60 ? 12 : charge == 80 ? 13 : 14;
}
NSString *AsusChargePolicyContext(NSDictionary *p, NSDictionary *h, NSDictionary *system) {
    NSInteger limit = [p[@"ChargeLimit"] integerValue];
    return [NSString stringWithFormat:@"charge:%ld:firmware:%u:driver:%@", (long)limit,
        AsusChargeLimitFirmwareTarget(limit, system),
        h[@"DriverSessionID"] ?: h[@"DriverRegistryEntryID"] ?: @"unknown"];
}
NSString *AsusFnPolicyContext(NSDictionary *p, NSDictionary *h) {
    return [NSString stringWithFormat:@"fn:%@:semantics:1:driver:%@", [p[@"FnHotkeys"] boolValue] ? @"hotkeys" : @"functions",
        h[@"DriverSessionID"] ?: h[@"DriverRegistryEntryID"] ?: @"unknown"];
}
NSString *AsusCPUContext(NSDictionary *p, NSDictionary *h) {
    NSInteger pl1 = MAX(15, MIN(157, [p[@"CPUSustainedWatts"] integerValue]));
    NSInteger pl2 = MAX(pl1, MIN(157, [p[@"CPUPeakWatts"] integerValue]));
    return [NSString stringWithFormat:@"cpu:%ld:%ld:driver:%@", (long)pl1, (long)pl2,
        h[@"DriverSessionID"] ?: h[@"DriverRegistryEntryID"] ?: @"unknown"];
}
BOOL AsusFnReadbackReliable(NSDictionary *h) {
    return !h[@"FnLockReadbackReliable"] || [h[@"FnLockReadbackReliable"] boolValue];
}
void AsusRecoverFnReadbackState(NSDictionary *p, NSDictionary *h, NSMutableDictionary *state) {
    if (![p[@"FnManaged"] boolValue] || AsusFnReadbackReliable(h)) return;
    NSString *intent = AsusFnPolicyContext(p,h);
    NSMutableDictionary *failures = [state[@"FailedFamilies"] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSString *failure = failures[@"FnIntent"];
    BOOL priorSuccess = !failure && [state[@"FnIntent"] isEqual:intent];
    BOOL acceptedMismatch = [state[@"FnPendingIntent"] isEqual:intent] &&
        [failure hasPrefix:@"Firmware acknowledged the function-key mode, but readback did not confirm it."];
    if (!priorSuccess && !acceptedMismatch) return;
    state[@"FnAcceptedIntent"] = intent;
    state[@"FnVerification"] = @"acknowledged";
    [state removeObjectForKey:@"FnIntent"];
    [state removeObjectForKey:@"FnPendingIntent"];
    if (acceptedMismatch) {
        [failures removeObjectForKey:@"FnIntent"]; state[@"FailedFamilies"] = failures;
        NSMutableDictionary *contexts = [state[@"FailedFamilyContexts"] mutableCopy] ?: [NSMutableDictionary dictionary];
        [contexts removeObjectForKey:@"FnIntent"]; state[@"FailedFamilyContexts"] = contexts;
        if ([state[@"Error"] isEqual:failure]) {
            if (failures.count) state[@"Error"] = failures.allValues.firstObject;
            else [state removeObjectForKey:@"Error"];
        }
    }
}
static BOOL fnAccepted(NSDictionary *p, NSDictionary *h, NSDictionary *state) {
    return [p[@"FnManaged"] boolValue] && !AsusFnReadbackReliable(h) &&
        [state[@"FnAcceptedIntent"] isEqual:AsusFnPolicyContext(p,h)];
}
NSString *AsusPolicyCompletionResult(NSDictionary *p, NSDictionary *h, NSDictionary *state) {
    return fnAccepted(p,h,state) ? @"accepted" : @"applied";
}
NSDictionary *AsusFnStatusForUI(NSDictionary *p, NSDictionary *h, NSDictionary *state) {
    NSMutableDictionary *display = [h mutableCopy] ?: [NSMutableDictionary dictionary];
    if (fnAccepted(p,h,state)) {
        display[@"FnSelectedHotkeys"] = p[@"FnHotkeys"];
        display[@"FnSelectionSource"] = @"acknowledged";
    } else if (AsusFnReadbackReliable(h) && [h[@"FnLockAvailable"] boolValue] && h[@"FnLockHotkeys"]) {
        display[@"FnSelectedHotkeys"] = h[@"FnLockHotkeys"];
        display[@"FnSelectionSource"] = @"readback";
    }
    return display;
}
NSArray<NSDictionary *> *AsusPolicyActions(NSDictionary *p, NSDictionary *h,
    NSDictionary *system, NSDictionary *state, NSTimeInterval now) {
    if (![h[@"DeviceControlAllowed"] boolValue]) return @[];
    NSMutableArray *actions = [NSMutableArray array];
    (void)now;
    if ([p[@"FanManaged"] boolValue] && [h[@"ThermalProfileValid"] boolValue] && [system[@"PowerSourceKnown"] boolValue]) {
        NSMutableDictionary *eligibility = [system mutableCopy];
        eligibility[@"PerformanceActive"] = @(performanceActive(h));
        NSInteger profile = AsusEffectiveProfile(p, eligibility);
        NSString *intent = [NSString stringWithFormat:@"profile:%ld", (long)profile];
        BOOL actualMatches = h[@"FanRequestedMode"] && (profile == 3 ? [h[@"FanRequestedMode"] integerValue] == 1 :
            [h[@"ThermalProfile"] integerValue] == profile && [h[@"FanRequestedMode"] integerValue] != 1);
        if (![state[@"ThermalIntent"] isEqual:intent] || !actualMatches)
            [actions addObject:@{@"Kind":actualMatches ? @"remember" : @"device", @"Value":@(profile == 3 ? 10 : 7 + profile), @"IntentKey":@"ThermalIntent", @"Intent":intent}];
    }
    if ([p[@"FnManaged"] boolValue] && [h[@"FnLockAvailable"] boolValue]) {
        BOOL hotkeys = [p[@"FnHotkeys"] boolValue];
        NSString *intent = AsusFnPolicyContext(p, h);
        BOOL matches=[h[@"FnLockHotkeys"] boolValue]==hotkeys;
        // DSTS reads a firmware mirror; a matching value does not establish
        // that this saved selection was actually sent in this driver session.
        BOOL reliable = AsusFnReadbackReliable(h);
        BOOL needsRequest = reliable ? ![state[@"FnIntent"] isEqual:intent] || !matches :
            ![state[@"FnAcceptedIntent"] isEqual:intent];
        if (needsRequest)
            [actions addObject:@{@"Kind":@"device", @"Value":@(hotkeys ? 3 : 4), @"IntentKey":@"FnIntent", @"Intent":intent,
                @"FnReadbackReliable":@(reliable)}];
    }
    NSInteger charge = [p[@"ChargeLimit"] integerValue];
    if ([h[@"ChargeLimitAvailable"] boolValue] && (charge == 60 || charge == 80 || charge == 100)) {
        NSString *intent = AsusChargePolicyContext(p, h, system);
        if (![state[@"ChargeIntent"] isEqual:intent])
            [actions addObject:@{@"Kind":@"device", @"Value":@(chargeLimitActionValue(h, system, charge)),
                @"IntentKey":@"ChargeIntent", @"Intent":intent, @"AcknowledgedOnly":@YES}];
    }
    NSInteger pl1 = MAX(15, MIN(157, [p[@"CPUSustainedWatts"] integerValue]));
    NSInteger pl2 = MAX(pl1, MIN(157, [p[@"CPUPeakWatts"] integerValue]));
    if ([p[@"CPUManaged"] boolValue] && [h[@"CPUPowerLimitAvailable"] boolValue]) {
        NSString *intent = AsusCPUContext(p, h);
        BOOL actualMatches = [h[@"CPUPL1Watts"] integerValue] == pl1 && [h[@"CPUPL2Watts"] integerValue] == pl2;
        if (![state[@"CPUIntent"] isEqual:intent] || !actualMatches)
            [actions addObject:@{@"Kind":@"cpu", @"Value":@(((pl1 & 0xff) << 8) | (pl2 & 0xff)),
                @"IntentKey":@"CPUIntent", @"Intent":intent}];
    }
    NSInteger sleepMode = [p[@"BacklightSleepMode"] integerValue];
    NSInteger timeout = [p[@"BacklightTimeout"] integerValue];
    BOOL applicable = sleepMode == 1 || (sleepMode == 2 && [system[@"PowerSourceKnown"] boolValue] && ![system[@"ACPower"] boolValue]);
    BOOL dimmed = [state[@"Dimmed"] boolValue];
    if (system[@"IdleSeconds"] && [h[@"KeyboardReadingValid"] boolValue] && [h[@"KeyboardControlAvailable"] boolValue]) {
        NSInteger level = [h[@"KeyboardPercent"] integerValue];
        double idle = [system[@"IdleSeconds"] doubleValue];
        if (dimmed && (!applicable || timeout <= 0 || idle < timeout)) {
            if (level == 0 && [state[@"RestoreKeyboard"] integerValue] > 0)
                [actions addObject:@{@"Kind":@"keyboard", @"Value":state[@"RestoreKeyboard"], @"Restore":@YES}];
            else [actions addObject:@{@"Kind":@"clear-dim"}];
        } else if (!dimmed && applicable && timeout >= 30 && idle >= timeout && level > 0) {
            [actions addObject:@{@"Kind":@"keyboard", @"Value":@0, @"SaveKeyboard":@(level)}];
        }
    }
    return actions;
}

// A successful property submission is an acknowledgement. Confirm the resulting
// cache before recording an applied intent; never repeat an accepted write.
static BOOL matches(NSDictionary *action, NSDictionary *hardware) {
    NSString *kind = action[@"Kind"];
    uint32_t value = [action[@"Value"] unsignedIntValue];
    if ([kind isEqual:@"cpu"]) {
        uint32_t pl1 = (value >> 8) & 0xffU, pl2 = value & 0xffU;
        return [hardware[@"CPUPowerLimitAvailable"] boolValue] &&
            [hardware[@"CPUPL1Watts"] unsignedIntValue] == pl1 &&
            [hardware[@"CPUPL2Watts"] unsignedIntValue] == pl2;
    }
    if ([kind isEqual:@"keyboard"])
        return [hardware[@"KeyboardReadingValid"] boolValue] && [hardware[@"KeyboardPercent"] unsignedIntValue] == value;
    if (value == 3 || value == 4) return [hardware[@"FnLockAvailable"] boolValue] && [hardware[@"FnLockHotkeys"] boolValue] == (value == 3);
    if (value >= 7 && value <= 9)
        return [hardware[@"ThermalProfileValid"] boolValue] && [hardware[@"ThermalProfile"] unsignedIntValue] == value - 7 &&
            [hardware[@"FanRequestedMode"] integerValue] == 0;
    if (value == 10) return [hardware[@"FanRequestedMode"] integerValue] == 1;
    return NO;
}
BOOL AsusExecutePolicyActions(NSArray<NSDictionary *> *actions, NSMutableDictionary *state,
    AsusPolicySender sender, AsusPolicyReader reader, NSError **error) {
    for (NSDictionary *action in actions) {
        NSString *kind = action[@"Kind"];
        if ([kind isEqual:@"remember"]) { state[action[@"IntentKey"]]=action[@"Intent"]; continue; }
        if ([kind isEqual:@"clear-dim"]) { [state removeObjectForKey:@"Dimmed"]; continue; }
        BOOL fn = [action[@"IntentKey"] isEqual:@"FnIntent"];
        if (fn) [state removeObjectForKey:@"FnPendingIntent"];
        if (!sender(kind, [kind isEqual:@"keyboard"], [action[@"Value"] unsignedIntValue], error)) return NO;
        if ([action[@"AcknowledgedOnly"] boolValue]) {
            // The firmware acknowledges this request but exposes no numeric
            // readback. Record the accepted intent; do not claim verification
            // or resend it on every policy tick.
            if (action[@"IntentKey"]) state[action[@"IntentKey"]] = action[@"Intent"];
            if ([action[@"IntentKey"] isEqual:@"ChargeIntent"])
                state[@"ChargeVerification"] = @"acknowledged";
            continue;
        }
        if (fn && action[@"FnReadbackReliable"] && ![action[@"FnReadbackReliable"] boolValue]) {
            // Accepted is explicitly distinct from verified. Do not poll a
            // known unreliable mirror or repeatedly rewrite a working mode.
            state[@"FnAcceptedIntent"] = action[@"Intent"];
            state[@"FnVerification"] = @"acknowledged";
            [state removeObjectForKey:@"FnIntent"];
            continue;
        }
        if (fn) state[@"FnPendingIntent"] = action[@"Intent"];
        BOOL confirmed = NO;
        // Observe an accepted Fn request for longer; never resend the write.
        // This runs on the worker, not the UI thread or a kernel workloop.
        for (unsigned attempt = 0; attempt < (fn ? 10U : 3U); ++attempt) {
            if (fn && attempt) [NSThread sleepForTimeInterval:0.1];
            NSDictionary *hardware = reader(error);
            if (!hardware) return NO;
            if (matches(action, hardware)) { confirmed = YES; break; }
        }
        if (!confirmed) {
            uint32_t value = [action[@"Value"] unsignedIntValue];
            NSString *setting = [kind isEqual:@"keyboard"] ? @"the keyboard-light level" : [kind isEqual:@"cpu"] ? @"the CPU power limits" : value <= 4 ? @"the function-key mode" : value == 10 ? @"Full Speed" : value >= 7 && value <= 9 ? @[@"Standard", @"Whisper", @"Performance"][value - 7] : @"the requested setting";
            if (error) *error = [NSError errorWithDomain:@"com.samuelnotfound.AsusControl.Policy" code:9
                userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"Firmware acknowledged %@, but readback did not confirm it. Choose Try Again to reapply it.", setting]}];
            return NO;
        }
        if (action[@"IntentKey"]) state[action[@"IntentKey"]] = action[@"Intent"];
        if (fn) {
            [state removeObjectForKey:@"FnPendingIntent"];
            [state removeObjectForKey:@"FnAcceptedIntent"];
            state[@"FnVerification"] = @"readback";
        }
        if (action[@"SaveKeyboard"]) { state[@"RestoreKeyboard"] = action[@"SaveKeyboard"]; state[@"Dimmed"] = @YES; }
        if (action[@"Restore"]) [state removeObjectForKey:@"Dimmed"];
    }
    return YES;
}
