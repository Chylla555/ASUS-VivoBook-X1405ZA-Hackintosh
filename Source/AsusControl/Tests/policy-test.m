#import "../Source/Policy.h"
#import "../Source/ChargeLimit.h"
#include <assert.h>
static NSDictionary *action(NSArray *items,NSString *kind) {for(NSDictionary *a in items)if([a[@"Kind"]isEqual:kind])return a;return nil;}
int main(void) { @autoreleasepool {
    NSMutableDictionary *p=[AsusDefaultPreferences()mutableCopy];
    assert([p[@"CPUManaged"] boolValue] && [p[@"CPUSustainedWatts"] integerValue]==45 && [p[@"CPUPeakWatts"] integerValue]==55);
    p[@"CPUManaged"]=@NO;
    NSMutableDictionary *h=[@{@"DeviceControlAllowed":@YES,@"ChargeLimitAvailable":@YES,@"BatteryCareAvailable":@YES,
        @"ThermalProfileValid":@YES,@"ThermalProfile":@0,@"FanRequestedMode":@0,@"FnLockAvailable":@YES,@"FnLockHotkeys":@YES,
        @"KeyboardReadingValid":@YES,@"KeyboardControlAvailable":@YES,@"KeyboardPercent":@67} mutableCopy];
    NSMutableDictionary *s=[@{@"PowerSourceKnown":@YES,@"ACPower":@YES,@"BatteryKnown":@YES,@"BatteryPercent":@75,@"IdleSeconds":@0}mutableCopy];
    assert(!AsusNeedsAgent(p) && [p[@"ChargeLimit"]intValue]==100 && !AsusChargeLimitManaged(p));
    p[@"ChargeLimit"]=@80;
    assert(AsusNeedsAgent(p) && AsusChargeLimitManaged(p));
    NSDictionary *charge=action(AsusPolicyActions(p,h,s,@{},1000),@"device");
    assert([charge[@"Value"]isEqual:@13] && [charge[@"AcknowledgedOnly"]boolValue]);
    assert([charge[@"Intent"]isEqual:AsusChargePolicyContext(p,h,s)]);
    p[@"ChargeLimit"]=@60;
    assert([action(AsusPolicyActions(p,h,s,@{},1000),@"device")[@"Value"]isEqual:@12]);
    p[@"ChargeLimit"]=@100;
    assert(!AsusNeedsAgent(p));
    assert([action(AsusPolicyActions(p,h,s,@{},1000),@"device")[@"Value"]isEqual:@14]);
    // The calibrated threshold is measured from the live pack, not hardcoded:
    // the menu bar basis is CurrentCapacity*100/displayed (2618 mAh here), so
    // the Windows reference (one point below the selection) needs 76/56.
    NSDictionary *pack=@{@"BatteryPercent":@83,@"BatteryRawCurrent":@2173,@"BatteryRawMax":@2734};
    assert(AsusChargeLimitFirmwareTarget(80,pack)==76);
    assert(AsusChargeLimitFirmwareTarget(60,pack)==57);
    // Captured stop with firmware 75: the bar showed 78 instead of 79. The
    // rounded-up target must be one point higher for the same pack sample.
    NSDictionary *stop=@{@"BatteryPercent":@78,@"BatteryRawCurrent":@2038,@"BatteryRawMax":@2734};
    assert(AsusChargeLimitFirmwareTarget(80,stop)==76);
    assert(AsusChargeLimitFirmwareTarget(60,stop)==57);
    assert(AsusChargeLimitFirmwareTarget(100,pack)==100);
    assert(AsusChargeLimitFirmwareTarget(80,@{})==80);
    assert(AsusChargeLimitFirmwareTarget(60,@{@"BatteryPercent":@50,@"BatteryRawCurrent":@100,@"BatteryRawMax":@2734})==60);
    h[@"AsusControlRevision"]=@8;p[@"ChargeLimit"]=@60;
    NSDictionary *calibrated=action(AsusPolicyActions(p,h,pack,@{},1000),@"device");
    uint32_t codedLimit=0,codedFirmware=0;
    assert(calibrated && AsusChargeLimitDecodeDeviceCommand([calibrated[@"Value"]unsignedIntValue],&codedLimit,&codedFirmware));
    assert(codedLimit==60 && codedFirmware==57);
    assert([calibrated[@"Intent"]isEqual:AsusChargePolicyContext(p,h,pack)]);
    assert(AsusChargeLimitFirmwareTarget(80,pack)==76); // still deterministic
    // An older driver gets the explicit legacy family instead of an
    // unsupported calibrated command.
    h[@"AsusControlRevision"]=@7;
    assert([action(AsusPolicyActions(p,h,pack,@{},1000),@"device")[@"Value"]isEqual:@12]);
    [h removeObjectForKey:@"AsusControlRevision"];
    // CPU package limits are managed from the first install (45 W / 55 W) and
    // use one packed base/turbo action.
    assert(AsusNeedsAgent(AsusDefaultPreferences()));
    p[@"CPUManaged"]=@YES;p[@"CPUSustainedWatts"]=@20;p[@"CPUPeakWatts"]=@45;
    assert(AsusNeedsAgent(p));
    h[@"CPUPowerLimitAvailable"]=@YES;h[@"CPUPL1Watts"]=@15;h[@"CPUPL2Watts"]=@55;h[@"DriverSessionID"]=@"cpu:1";
    NSDictionary *cpu=action(AsusPolicyActions(p,h,s,@{},1000),@"cpu");
    assert(cpu && [cpu[@"Value"] unsignedIntValue]==((20<<8)|45));
    assert([cpu[@"Intent"] isEqual:AsusCPUContext(p,h)]);
    h[@"CPUPL1Watts"]=@20;h[@"CPUPL2Watts"]=@45;
    assert(!action(AsusPolicyActions(p,h,s,@{@"CPUIntent":AsusCPUContext(p,h)},1000),@"cpu"));
    h[@"CPUPowerLimitAvailable"]=@NO;
    assert(!action(AsusPolicyActions(p,h,s,@{},1000),@"cpu"));
    h[@"CPUPowerLimitAvailable"]=@YES;
    NSDictionary *cpuRequest=@{@"Kind":@"cpu",@"Value":@((20<<8)|45),@"IntentKey":@"CPUIntent",@"Intent":@"cpu:test"};
    NSDictionary *cpuHardware=@{@"CPUPowerLimitAvailable":@YES,@"CPUPL1Watts":@20,@"CPUPL2Watts":@45};
    // Legacy charging preferences are retired, but the current limit survives.
    p[@"ChargeLimit"]=@80;p[@"BatteryManaged"]=@YES;p[@"BatteryCare"]=@YES;p[@"FullChargeUntil"]=@87400;
    NSDictionary *cleaned=AsusFanSessionPreferences(p,h,s,@{});
    assert(!cleaned[@"BatteryManaged"] && !cleaned[@"BatteryCare"] && !cleaned[@"FullChargeUntil"]);
    assert([cleaned[@"ChargeLimit"]intValue]==80);
    // External charge changes are adopted; in-flight pane changes are not.
    NSDictionary *pane=@{@"ChargeLimit":@100,@"Revision":@"r2"};
    NSDictionary *driver=@{@"ChargeLimitAvailable":@YES,@"ChargeLimitRequested":@80,@"ChargeLimitHotkeyCount":@1};
    assert(AsusChargeLimitAdoptable(pane,driver,@{},0)); // F12 moved the counter.
    assert(!AsusChargeLimitAdoptable(pane,driver,@{@"Revision":@"r1"},1)); // Pane change not applied yet.
    assert(AsusChargeLimitAdoptable(pane,driver,@{@"Revision":@"r2"},1)); // Helper already applied r2.
    assert(!AsusChargeLimitAdoptable(pane,driver,@{@"Revision":@"r2",@"ChargeIntent":@"charge:100"},1));
    assert(!AsusChargeLimitAdoptable(pane,driver,@{@"Revision":@"r2",@"FailedFamilies":@{@"ChargeIntent":@"err"}},1));
    NSDictionary *same=@{@"ChargeLimitAvailable":@YES,@"ChargeLimitRequested":@80,@"ChargeLimitHotkeyCount":@2};
    assert(!AsusChargeLimitAdoptable(pane,same,@{@"Revision":@"r1"},2)); // Nothing changed; pane change in flight.
    assert(AsusChargeLimitAdoptable(pane,same,@{@"Revision":@"r2"},2)); // Settled difference is external.
    assert(!AsusChargeLimitAdoptable(@{@"ChargeLimit":@80,@"Revision":@"r2"},driver,@{},0)); // Already equal.
    NSDictionary *bad=@{@"ChargeLimitAvailable":@YES,@"ChargeLimitRequested":@75,@"ChargeLimitHotkeyCount":@1};
    assert(!AsusChargeLimitAdoptable(pane,bad,@{},0));
    NSDictionary *off=@{@"ChargeLimitAvailable":@NO,@"ChargeLimitRequested":@80,@"ChargeLimitHotkeyCount":@1};
    assert(!AsusChargeLimitAdoptable(pane,off,@{},0));
    p=[AsusDefaultPreferences()mutableCopy];
    p=[AsusDefaultPreferences()mutableCopy];p[@"FanManaged"]=@YES;p[@"ManualProfile"]=@2;
    assert(AsusEffectiveProfile(p,s)==2);
    assert([action(AsusPolicyActions(p,h,s,@{},1000),@"device")[@"Value"]isEqual:@9]);
    // On AC, Full Speed and Performance stay available at any charge level.
    s[@"BatteryPercent"]=@40;assert(AsusEffectiveProfile(p,s)==2);
    s[@"BatteryPercent"]=@1;assert(AsusEffectiveProfile(p,s)==2);
    // On battery both are available from 30% upwards, not AC-only.
    s[@"BatteryPercent"]=@75;s[@"ACPower"]=@NO;assert(AsusEffectiveProfile(p,s)==2);
    p[@"ManualProfile"]=@3;assert(AsusEffectiveProfile(p,s)==3);
    s[@"BatteryPercent"]=@30;assert(AsusEffectiveProfile(p,s)==3);
    s[@"BatteryPercent"]=@29.9;assert(AsusEffectiveProfile(p,s)==0);
    s[@"ACPower"]=@YES;assert(AsusEffectiveProfile(p,s)==3);
    s[@"BatteryPercent"]=@1;assert(AsusEffectiveProfile(p,s)==3);
    s[@"BatteryKnown"]=@NO;assert(AsusEffectiveProfile(p,s)==3);
    s[@"BatteryKnown"]=@YES;s[@"PowerSourceKnown"]=@NO;assert(AsusEffectiveProfile(p,s)==0);
    s[@"PowerSourceKnown"]=@YES;s[@"BatteryPercent"]=@75;
    // Performance follows the same 30% rule on battery.
    p[@"ManualProfile"]=@2;s[@"ACPower"]=@NO;
    s[@"BatteryPercent"]=@31;assert(AsusEffectiveProfile(p,s)==2);
    s[@"BatteryPercent"]=@30;assert(AsusEffectiveProfile(p,s)==2);
    s[@"BatteryPercent"]=@29.9;assert(AsusEffectiveProfile(p,s)==0);
    s[@"ACPower"]=@YES;s[@"BatteryPercent"]=@1;assert(AsusEffectiveProfile(p,s)==2);
    s[@"BatteryPercent"]=@75;
    // Manual Performance expires after reboot or a battery drop below 30%.
    p[@"ManualProfile"]=@2;p[@"AutoPerformanceOnAC"]=@YES;
    h[@"BootSessionID"]=@"boot-a";h[@"ThermalProfile"]=@2;
    NSDictionary *session=@{@"FanBootSessionID":@"boot-a"};
    s[@"ACPower"]=@YES;s[@"BatteryPercent"]=@1;s[@"PerformanceActive"]=@YES;
    assert(AsusEffectiveProfile(p,s)==2);
    assert([AsusFanSessionPreferences(p,h,s,session)[@"ManualProfile"]intValue]==2);
    // Unplugging keeps Performance at 31%; a drop below 30% retires it.
    s[@"ACPower"]=@NO;s[@"BatteryPercent"]=@31;
    assert([AsusFanSessionPreferences(p,h,s,session)[@"ManualProfile"]intValue]==2);
    s[@"BatteryPercent"]=@29.9;
    NSDictionary *expired=AsusFanSessionPreferences(p,h,s,session);
    assert([expired[@"ManualProfile"]intValue]==0 && !expired[@"AutoPerformanceOnAC"]);
    s[@"ACPower"]=@YES;s[@"BatteryPercent"]=@75;
    assert([AsusFanSessionPreferences(expired,h,s,session)[@"ManualProfile"]intValue]==0);
    assert([AsusFanSessionPreferences(p,h,s,@{@"FanBootSessionID":@"previous-boot"})[@"ManualProfile"]intValue]==0);
    assert([AsusFanSessionPreferences(p,h,s,@{})[@"ManualProfile"]intValue]==0);
    [s removeObjectForKey:@"PerformanceActive"];
    p=[AsusDefaultPreferences()mutableCopy];p[@"FnManaged"]=@YES;p[@"FnHotkeys"]=@NO;p[@"CPUManaged"]=@NO;
    assert([action(AsusPolicyActions(p,h,s,@{},1000),@"device")[@"Value"]isEqual:@4]);
    h[@"FnLockHotkeys"]=@NO;
    // A matching mirror alone cannot substitute for sending the selection.
    assert([action(AsusPolicyActions(p,h,s,@{},1000),@"device")[@"Value"]isEqual:@4]);
    h[@"DriverSessionID"]=@"boot-a:1";
    NSDictionary *appliedFn=@{@"FnIntent":AsusFnPolicyContext(p,h),@"ChargeIntent":AsusChargePolicyContext(p,h,s)};
    assert(AsusPolicyActions(p,h,s,appliedFn,1000).count==0);
    h[@"DriverSessionID"]=@"boot-b:1";
    assert(action(AsusPolicyActions(p,h,s,appliedFn,1000),@"device"));
    p=[AsusDefaultPreferences()mutableCopy];p[@"BacklightSleepMode"]=@1;s[@"IdleSeconds"]=@60;
    assert([action(AsusPolicyActions(p,h,s,@{},1000),@"keyboard")[@"Value"]isEqual:@0]);
    h[@"KeyboardPercent"]=@0;s[@"IdleSeconds"]=@0;
    assert([action(AsusPolicyActions(p,h,s,@{@"Dimmed":@YES,@"RestoreKeyboard":@67},1000),@"keyboard")[@"Value"]isEqual:@67]);
    NSDictionary *request=@{@"Kind":@"device",@"Value":@8,@"IntentKey":@"ThermalIntent",@"Intent":@"whisper"};
    NSMutableDictionary *state=[NSMutableDictionary dictionary];__block unsigned sends=0;NSError *error=nil;
    BOOL result=AsusExecutePolicyActions(@[request],state,^BOOL(NSString *kind,BOOL keyboard,uint32_t value,NSError **failure){(void)kind;(void)keyboard;(void)value;(void)failure;sends++;return YES;},
      ^NSDictionary *(NSError **failure){(void)failure;return @{@"ThermalProfileValid":@YES,@"ThermalProfile":@0,@"FanRequestedMode":@0};},&error);
    assert(!result && sends==1 && error.code==9 && !state[@"ThermalIntent"]);
    // Charge limiting has no numeric readback: acknowledge once, never poll.
    NSDictionary *chargeRequest=@{@"Kind":@"device",@"Value":@13,@"IntentKey":@"ChargeIntent",
        @"Intent":@"charge:80:driver:test",@"AcknowledgedOnly":@YES};
    [state removeAllObjects];sends=0;__block unsigned chargeReads=0;
    result=AsusExecutePolicyActions(@[chargeRequest],state,^BOOL(NSString *kind,BOOL keyboard,uint32_t value,NSError **failure){(void)kind;(void)keyboard;(void)value;(void)failure;sends++;return YES;},
      ^NSDictionary *(NSError **failure){(void)failure;chargeReads++;return @{};},&error);
    assert(result && sends==1 && chargeReads==0 && [state[@"ChargeIntent"]isEqual:@"charge:80:driver:test"]);
    assert([state[@"ChargeVerification"]isEqual:@"acknowledged"]);
    // The CPU action uses one packed PL1/PL2 sender and verifies the readback.
    NSMutableDictionary *cpuState=[NSMutableDictionary dictionary];sends=0;
    result=AsusExecutePolicyActions(@[cpuRequest],cpuState,^BOOL(NSString *kind,BOOL keyboard,uint32_t value,NSError **failure){(void)keyboard;(void)value;(void)failure;assert([kind isEqual:@"cpu"]);sends++;return YES;},
      ^NSDictionary *(NSError **failure){(void)failure;return cpuHardware;},&error);
    assert(result && sends==1 && [cpuState[@"CPUIntent"] isEqual:@"cpu:test"]);
    // Fn mirror changes asynchronously: poll reads while sending exactly once.
    NSDictionary *fn=@{@"Kind":@"device",@"Value":@3,@"IntentKey":@"FnIntent",@"Intent":@"fn:test"};
    [state removeAllObjects];sends=0;__block unsigned reads=0;
    result=AsusExecutePolicyActions(@[fn],state,^BOOL(NSString *kind,BOOL keyboard,uint32_t value,NSError **failure){(void)kind;(void)keyboard;(void)value;(void)failure;sends++;return YES;},
      ^NSDictionary *(NSError **failure){(void)failure;reads++;return @{@"FnLockAvailable":@YES,@"FnLockHotkeys":@(reads>=5)};},&error);
    assert(result && sends==1 && reads==5 && [state[@"FnIntent"]isEqual:@"fn:test"] && !state[@"FnPendingIntent"]);
    // A known stale mirror cannot establish failure or physical verification.
    NSMutableDictionary *acceptedAction=[fn mutableCopy];acceptedAction[@"FnReadbackReliable"]=@NO;
    [state removeAllObjects];sends=0;reads=0;
    result=AsusExecutePolicyActions(@[acceptedAction],state,^BOOL(NSString *kind,BOOL keyboard,uint32_t value,NSError **failure){(void)kind;(void)keyboard;(void)value;(void)failure;sends++;return YES;},
      ^NSDictionary *(NSError **failure){(void)failure;reads++;return @{};},&error);
    assert(result && sends==1 && reads==0 && [state[@"FnAcceptedIntent"]isEqual:@"fn:test"] && !state[@"FnIntent"]);
    assert([state[@"FnVerification"]isEqual:@"acknowledged"]);
    // Recovery is limited to the exact prior accepted readback mismatch. Keep
    // unrelated errors and never promote a transport failure to accepted.
    p=[AsusDefaultPreferences()mutableCopy];p[@"FnManaged"]=@YES;
    h[@"FnLockReadbackReliable"]=@NO;
    NSString *intent=AsusFnPolicyContext(p,h);
    NSString *mismatch=@"Firmware acknowledged the function-key mode, but readback did not confirm it. Choose Try Again to reapply it.";
    state=[@{@"FnPendingIntent":intent,@"FailedFamilies":@{@"FnIntent":mismatch,@"ThermalIntent":@"Fan rejected"},@"Error":mismatch}mutableCopy];
    AsusRecoverFnReadbackState(p,h,state);
    assert([state[@"FnAcceptedIntent"]isEqual:intent] && !state[@"FailedFamilies"][@"FnIntent"]);
    assert([state[@"FailedFamilies"][@"ThermalIntent"]isEqual:@"Fan rejected"] && [state[@"Error"]isEqual:@"Fan rejected"]);
    state=[@{@"FnPendingIntent":intent,@"FailedFamilies":@{@"FnIntent":@"The driver rejected the request."}}mutableCopy];
    AsusRecoverFnReadbackState(p,h,state);
    assert(state[@"FailedFamilies"][@"FnIntent"] && !state[@"FnAcceptedIntent"]);
    // F9 mic-mute: act only when the driver counter moved and the indicator
    // exists. A matching count (or an unavailable key) must stay passive.
    NSDictionary *mic=@{@"MicMuteLEDAvailable":@YES,@"MicMuteLED":@YES,@"MicMuteToggleCount":@4};
    assert(AsusMicMuteActionNeeded(mic,@{@"MicMuteToggleCountObserved":@3}));
    assert(!AsusMicMuteActionNeeded(mic,@{@"MicMuteToggleCountObserved":@4}));
    assert(!AsusMicMuteActionNeeded(@{@"MicMuteLEDAvailable":@NO,@"MicMuteToggleCount":@4},@{@"MicMuteToggleCountObserved":@3}));
    assert(!AsusMicMuteActionNeeded(mic,@{}));
    puts("PASS: manual profiles and restart/power resets, restrictions, three-level charge policy, strict Fn readback, acknowledgement-only state and error-preserving recovery.");
} }
