// Copyright (c) 2026 samuelnotfound. MIT License.
#import "AsusControlPane.h"
#import "PaneActions.h"
#import "DeviceClient.h"
#import "Policy.h"
#import "Preferences.h"
#import "DeviceEnvironment.h"
#import "PolicySession.h"
#import "AsusControlUI-Swift.h"

@interface AsusControlPane () <AsusPaneActions> {
    AsusSettingsUI *_ui;
    dispatch_queue_t _worker;
    NSTimer *_timer;
    AsusDeviceEnvironment *_monitor;
    NSDictionary *_hardware, *_system, *_preferences, *_agentState;
    BOOL _active, _refreshing, _busy, _refreshStopped;
    NSString *_lastError, *_policyErrorRevision, *_policyErrorFamily, *_pendingControl;
    NSNumber *_pendingValue;
    NSTimeInterval _submittedAt;
    uint64_t _chargeHotkeyCount;
    NSString *_chargeDriverSession;
}
@end
@implementation AsusControlPane
- (NSView *)loadMainView {
    if (self.mainView) return self.mainView;
    _worker = dispatch_queue_create("com.samuelnotfound.AsusControl.controls", DISPATCH_QUEUE_SERIAL);
    _monitor = [[AsusDeviceEnvironment alloc] init];
    _preferences = AsusReadPreferences();
    _ui = [[AsusSettingsUI alloc] initWithActions:self];
    [self setMainView:[_ui makeView]];
    [self displayStatus];
    // The media helper is always installed while the pane is present; it is
    // independent of the opt-in fan/Fn/charge/backlight policies.
    dispatch_async(_worker, ^{ AsusConfigureMediaAgent(AsusControlHostBundle(), NULL); });
    return self.mainView;
}
- (void)didSelect {
    _active = YES; _refreshStopped = NO; _lastError = nil; _policyErrorRevision = nil;
    NSDictionary *state = AsusReadAgentState();
    // Upgrade an already opted-in service when the updated pane is opened.
    if ((AsusNeedsAgent(_preferences) || state[@"ChargeIntent"] || state[@"FailedFamilies"][@"ChargeIntent"]) && ![state[@"Version"] isEqual:@ASUS_CONTROL_VERSION])
        [self savePreferences:_preferences];
    else [self refresh];
    __weak typeof(self) weakSelf = self;
    [_timer invalidate];
    _timer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) { (void)timer; [weakSelf refresh]; }];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)willUnselect { _active = NO; [_timer invalidate]; _timer = nil; }
- (void)dealloc { [_timer invalidate]; }
- (void)refresh {
    if (!_active || _refreshing || _busy) return;
    _refreshing = YES; BOOL query = !_refreshStopped;
    dispatch_async(_worker, ^{
        NSDictionary *hardware = AsusControlReadStatus(); NSError *error = nil;
        if (query && [hardware[@"SettingsRefreshAvailable"] boolValue]) {
            AsusTryRefreshSettings(&error); hardware = AsusControlReadStatus();
        }
        NSDictionary *system = [self->_monitor sample], *preferences = AsusReadPreferences(), *agent = AsusReadAgentState();
        // The MyASUS key (F12) changes the limit inside the driver. The pane
        // adopts the acknowledged value instead of sending its stale preference
        // back. Two independent triggers keep this safe:
        // 1. the hotkey counter moved (an external key press), or
        // 2. the helper already applied this exact preference revision, so any
        //    remaining difference must have come from outside the app.
        // A pane-initiated change is never adopted back, because until the
        // helper finishes, its state still carries the previous revision.
        NSNumber *appliedLimit = hardware[@"ChargeLimitRequested"];
        NSNumber *hotkeyCount = hardware[@"ChargeLimitHotkeyCount"];
        // A kext restart starts the counter over; compare within one session.
        NSString *driverSession = hardware[@"DriverSessionID"];
        if (![driverSession isEqual:self->_chargeDriverSession]) {
            self->_chargeDriverSession = driverSession;
            self->_chargeHotkeyCount = 0;
        }
        BOOL adopt = AsusChargeLimitAdoptable(preferences, hardware, agent, self->_chargeHotkeyCount);
        if ([hotkeyCount isKindOfClass:NSNumber.class]) self->_chargeHotkeyCount = hotkeyCount.unsignedLongLongValue;
        if (adopt) {
            NSMutableDictionary *synced = [preferences mutableCopy];
            synced[@"ChargeLimit"] = appliedLimit;
            NSError *syncError = nil;
            if (AsusConfigureAgent(self.bundle, synced, &syncError)) preferences = AsusReadPreferences();
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_refreshing = NO; if (!self->_active) return;
            self->_hardware = hardware; self->_system = system; self->_preferences = preferences; self->_agentState = agent;
            if(self->_policyErrorRevision && [self->_policyErrorRevision isEqual:agent[@"Revision"]] &&
                [agent[@"Revision"] isEqual:preferences[@"Revision"]] &&
                ([@[@"applied",@"accepted"] containsObject:agent[@"Result"] ?: @""] ||
                    (self->_policyErrorFamily && ![self->_policyErrorFamily isEqual:@"all"] &&
                        !agent[@"FailedFamilies"][self->_policyErrorFamily]))) {
                self->_lastError=nil; self->_policyErrorRevision=nil;
            }
            if (error.code == 6) { self->_refreshStopped = YES; self->_lastError = error.localizedDescription; self->_policyErrorRevision = nil; }
            [self displayStatus];
        });
    });
}
- (void)displayStatus {
    NSMutableDictionary *preferences = [_preferences mutableCopy] ?: [AsusDefaultPreferences() mutableCopy];
    if (![preferences[@"FnManaged"] boolValue] && _hardware[@"FnLockHotkeys"])
        preferences[@"FnHotkeys"] = _hardware[@"FnLockHotkeys"];
    if (![preferences[@"FanManaged"] boolValue])
        preferences[@"ManualProfile"] = [_hardware[@"FanRequestedMode"] integerValue] == 1 ? @3 : _hardware[@"ThermalProfile"] ?: @0;
    // Until the user opts into CPU limits, show the firmware's actual PL1/PL2
    // rather than fixed defaults. Once managed, the saved targets stay visible.
    if (![preferences[@"CPUManaged"] boolValue]) {
        if (_hardware[@"CPUPL1Watts"]) preferences[@"CPUSustainedWatts"] = _hardware[@"CPUPL1Watts"];
        if (_hardware[@"CPUPL2Watts"]) preferences[@"CPUPeakWatts"] = _hardware[@"CPUPL2Watts"];
    }
    NSString *message = @""; BOOL failed = NO, loading = _busy;
    if (_lastError.length) { message = _lastError; failed = YES; }
    else if (_busy) loading = YES;
    else if (![_hardware[@"DeviceControlAllowed"] boolValue])
        message = @"Device controls require the matching AsusSMC functions and compatible firmware.";
    else if (AsusNeedsAgent(preferences)) {
        BOOL same = [_agentState[@"Revision"] isEqual:preferences[@"Revision"]];
        if (same && [_agentState[@"Result"] isEqual:@"failed"]) {
            message = _agentState[@"Error"] ?: @"The setting could not be confirmed."; failed = YES;
        } else if (!same || [_agentState[@"Result"] isEqual:@"applying"]) {
            NSTimeInterval started = same ? [_agentState[@"UpdatedAt"] doubleValue] : (_submittedAt ?: [_agentState[@"UpdatedAt"] doubleValue]);
            NSTimeInterval age = NSDate.date.timeIntervalSince1970 - started;
            if (age > 30) { message = @"Automatic settings have not responded. Choose Try Again to restart them."; failed = YES; }
            else loading = YES;
        } else if ([_agentState[@"Result"] isEqual:@"accepted"]) {
            // An accepted request is not a claim of physical verification.
            message = @"";
        } else {
            // The UI reports completion only for this saved revision.
            message = @"Settings applied.";
        }
    }
    NSString *version = [NSString stringWithFormat:@"ASUS Control %s · AsusSMC %@", ASUS_CONTROL_VERSION, _hardware[@"AsusSMC-Version"] ?: @"Unavailable"];
    [_ui updateWithHardware:AsusFnStatusForUI(preferences,_hardware ?: @{},_agentState ?: @{}) system:_system ?: @{} preferences:preferences message:message error:failed busy:loading version:version pendingControl:loading ? (_pendingControl ?: @"all") : @"" pendingValue:_pendingValue];
}
- (void)savePreferences:(NSDictionary *)preferences { [self savePreferences:preferences family:@"all" control:@"all" value:nil]; }
- (void)savePreferences:(NSDictionary *)preferences family:(NSString *)family control:(NSString *)control value:(NSNumber *)value {
    if (_busy) return;
    _busy=YES; _pendingControl=control; _pendingValue=value;
    _lastError=nil; _policyErrorRevision=nil; [self displayStatus];
    dispatch_async(_worker, ^{
        NSError *error=nil;
        int lock=AsusAcquirePolicyLock(3000,&error);
        BOOL explicitProfile=[@[@"QuickProfile",@"ManualProfile",@"FullSpeed"] containsObject:control];
        NSDictionary *prepared=explicitProfile ? preferences : AsusFanSessionPreferences(preferences,AsusControlReadStatus(),[self->_monitor sample],AsusReadAgentState());
        BOOL configured=lock>=0 && AsusConfigureAgent(self.bundle,prepared,&error);
        NSDictionary *saved=configured ? AsusReadPreferences() : self->_preferences;
        BOOL success=NO;
        if(configured) {
            NSMutableDictionary *state=[AsusReadAgentState() mutableCopy];
            // Migrate accepted legacy Fn mismatches before an explicit retry
            // clears failures; this avoids rewriting the already-working mode.
            AsusRecoverFnReadbackState(saved,AsusControlReadStatus(),state);
            if([family isEqual:@"all"]) {
                if(state[@"FailedFamilies"][@"FnIntent"]) {
                    // A genuine failed Fn request must be retried explicitly,
                    // even if an older accepted selection happens to match.
                    [state removeObjectForKey:@"FnIntent"];
                    [state removeObjectForKey:@"FnAcceptedIntent"];
                }
                [state removeObjectForKey:@"FailedFamilies"];
            }
            success=AsusApplyPolicyFamily(saved,family,self->_monitor,state,&error);
            state[@"Revision"]=saved[@"Revision"] ?: @"";
            NSDictionary *failures=state[@"FailedFamilies"];
            state[@"Result"]=success && !failures.count ? AsusPolicyCompletionResult(saved,AsusControlReadStatus(),state) : @"failed";
            state[@"Version"]=@ASUS_CONTROL_VERSION;
            state[@"UpdatedAt"]=@(NSDate.date.timeIntervalSince1970);
            if(failures.count)state[@"Error"]=failures.allValues.firstObject;
            else if(error)state[@"Error"]=error.localizedDescription;
            else[state removeObjectForKey:@"Error"];
            AsusWriteAgentState(state,NULL);
        }
        AsusReleasePolicyLock(lock);
        NSDictionary *hardware=AsusControlReadStatus(), *agent=AsusReadAgentState();
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy=NO; self->_pendingControl=nil; self->_pendingValue=nil; self->_preferences=saved; self->_hardware=hardware; self->_agentState=agent;
            self->_submittedAt=NSDate.date.timeIntervalSince1970;
            self->_lastError=success ? nil : error.localizedDescription ?: @"The setting could not be applied.";
            self->_policyErrorRevision=!success && configured ? saved[@"Revision"] : nil;
            self->_policyErrorFamily=self->_policyErrorRevision ? family : nil;
            [self displayStatus];
        });
    });
}
- (void)changeSetting:(NSString *)key value:(id)value {
    if (_busy || ![_hardware[@"DeviceControlAllowed"] boolValue] || ![value isKindOfClass:NSNumber.class]) return;
    NSMutableDictionary *preferences = [_preferences mutableCopy]; NSInteger number = [value integerValue];
    if ([key isEqual:@"QuickProfile"]) {
        if (number < 0 || number > 3) return;
        preferences[@"ManualProfile"] = @(number); preferences[@"FanManaged"] = @YES;
    } else if ([key isEqual:@"ManualProfile"]) {
        if (number < 0 || number > 3) return;
        preferences[key] = @(number); preferences[@"FanManaged"] = @YES;
    } else if ([key isEqual:@"FullSpeed"]) {
        NSInteger profile = [value boolValue] ? 3 : [_hardware[@"ThermalProfile"] integerValue];
        if(profile < 0 || profile > 3) profile = 0;
        preferences[@"ManualProfile"] = @(profile); preferences[@"FanManaged"] = @YES;
    } else if ([key isEqual:@"FnHotkeys"]) {
        preferences[@"FnManaged"] = @YES; preferences[key] = @([value boolValue]);
    } else if ([key isEqual:@"ChargeLimit"]) {
        if (![_hardware[@"ChargeLimitAvailable"] boolValue] || ![@[@60,@80,@100] containsObject:@(number)]) return;
        preferences[key] = @(number);
    } else if ([key isEqual:@"BacklightSleepMode"]) {
        if (number < 0 || number > 2) return; preferences[key] = @(number);
    } else if ([key isEqual:@"BacklightTimeout"]) {
        if (![@[@30,@60,@180,@300,@600,@900] containsObject:@(number)]) return; preferences[key] = @(number);
    } else if ([key isEqual:@"CPUSustainedWatts"] || [key isEqual:@"CPUPeakWatts"]) {
        if (![_hardware[@"CPUPowerLimitAvailable"] boolValue] || number < 5 || number > 55) return;
        NSInteger pl1 = [preferences[@"CPUSustainedWatts"] integerValue];
        NSInteger pl2 = [preferences[@"CPUPeakWatts"] integerValue];
        if ([key isEqual:@"CPUSustainedWatts"]) pl1 = number; else pl2 = number;
        if (pl1 < 5 || pl1 > 55) pl1 = 15;
        if (pl2 < 5 || pl2 > 55) pl2 = 55;
        if (pl2 < pl1) pl2 = pl1;
        preferences[@"CPUSustainedWatts"] = @(pl1); preferences[@"CPUPeakWatts"] = @(pl2);
        preferences[@"CPUManaged"] = @YES;
    } else return;
    NSString *family=[@[@"QuickProfile",@"ManualProfile",@"FullSpeed"] containsObject:key] ? @"ThermalIntent" :
        [key isEqual:@"FnHotkeys"] ? @"FnIntent" : [key isEqual:@"ChargeLimit"] ? @"ChargeIntent" :
        ([key isEqual:@"CPUSustainedWatts"] || [key isEqual:@"CPUPeakWatts"]) ? @"CPUIntent" : @"keyboard";
    [self savePreferences:preferences family:family control:key value:value];
}
- (void)retrySettings { _refreshStopped = NO; [self savePreferences:_preferences]; }
- (void)setTouchpadEnabled:(BOOL)enabled {
    if (_busy || ![_hardware[@"TrackpadControlAvailable"] boolValue]) return;
    _busy = YES; _pendingControl = @"Touchpad"; _pendingValue = @(enabled);
    _lastError = nil; _policyErrorRevision = nil; [self displayStatus];
    dispatch_async(_worker, ^{
        NSError *error = nil;
        int lock = AsusAcquirePolicyLock(3000, &error);
        BOOL success = NO, confirmed = NO;
        if (lock >= 0) {
            success = AsusControlSendDeviceCommand(enabled ? 5 : 6, &error);
            if (success) for (unsigned i = 0; i < 3; ++i) {
                if (!AsusControlRefreshSettings(&error)) break;
                NSDictionary *hardware = AsusControlReadStatus();
                if ([hardware[@"TrackpadReadingValid"] boolValue] && [hardware[@"TrackpadEnabled"] boolValue] == enabled) { confirmed = YES; break; }
            }
            AsusReleasePolicyLock(lock);
        }
        NSDictionary *hardware = AsusControlReadStatus();
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy = NO; self->_pendingControl = nil; self->_pendingValue = nil; self->_hardware = hardware;
            NSDictionary *fnStatus = AsusFnStatusForUI(self->_preferences,hardware,self->_agentState);
            NSString *recovery = !fnStatus[@"FnSelectedHotkeys"] ? @"Use the touchpad key to enable it." :
                [fnStatus[@"FnSelectedHotkeys"] boolValue] ? @"Press F6 to enable it." : @"Press Fn + F6 to enable it.";
            self->_lastError = confirmed ? nil : error.localizedDescription ?: [@"The touchpad change was not confirmed. " stringByAppendingString:recovery];
            [self displayStatus]; [self refresh];
        });
    });
}
@end
