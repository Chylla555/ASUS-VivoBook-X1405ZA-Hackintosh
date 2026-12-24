#import "../Source/DeviceClient.h"
#import "../Source/ChargeLimit.h"
#include <assert.h>
#include <unistd.h>
int main(void) {
    @autoreleasepool {
        uint32_t result;
        NSString *bootA = AsusControlBootSessionIdentifier(), *bootB = AsusControlBootSessionIdentifier();
        assert(bootA.length && [bootA isEqual:bootB]);
        // A clock adjustment must not turn the boot session into a new one.
        assert([bootA rangeOfString:@"."].location == NSNotFound);
        assert(AsusControlDecodeNumber32(@((int32_t)-783307621), &result) && result == 3511659675U);
        assert(AsusControlDecodeNumber32(@UINT32_MAX, &result) && result == UINT32_MAX);
        assert(!AsusControlDecodeNumber32(@YES, &result));
        assert(!AsusControlDecodeNumber32(@1.5, &result));
        assert(!AsusControlDecodeNumber32(@4294967296LL, &result));
        assert(!AsusControlDecodeNumber32(@"1", &result));
        NSDictionary *legacy=@{@"AsusControlHardwareProfile":@"ASUS X1605VA / BIOS 305",@"FnLockAvailable":@YES,@"FnLockHotkeys":@NO};
        NSDictionary *normalized=AsusControlNormalizeFnStatus(legacy);
        assert([normalized[@"FnLockHotkeys"]boolValue] && [normalized[@"FnLockCompatibilityMapping"]boolValue]);
        assert([AsusControlNormalizeFnStatus(normalized)[@"FnLockHotkeys"]boolValue]); // Never invert twice.
        assert(AsusControlDeviceCommandForHardware(3,legacy)==4 && AsusControlDeviceCommandForHardware(4,legacy)==3);
        assert(AsusControlDeviceCommandForHardware(3,normalized)==3 && AsusControlDeviceCommandForHardware(4,normalized)==4);
        assert([normalized[@"FnLockReadbackReliable"]isEqual:@NO]);
        NSMutableDictionary *future=[normalized mutableCopy];future[@"FnLockReadbackReliable"]=@YES;
        assert([AsusControlNormalizeFnStatus(future)[@"FnLockReadbackReliable"]isEqual:@YES]);
        NSMutableDictionary *other=[legacy mutableCopy];other[@"AsusControlHardwareProfile"]=@"Other ASUS";
        assert(![AsusControlNormalizeFnStatus(other)[@"FnLockHotkeys"]boolValue] && AsusControlDeviceCommandForHardware(3,other)==3);
        NSMutableDictionary *opposite=[legacy mutableCopy];opposite[@"FnLockHotkeys"]=@YES;
        assert(![AsusControlNormalizeFnStatus(opposite)[@"FnLockHotkeys"]boolValue]);
        for(uint32_t cmd=1;cmd<=14;cmd++) if(cmd!=3 && cmd!=4) assert(AsusControlDeviceCommandForHardware(cmd,legacy)==cmd);
        assert(AsusControlChargeLimitCommand(60)==12 && AsusControlChargeLimitCommand(80)==13 && AsusControlChargeLimitCommand(100)==14);
        assert(AsusControlChargeLimitCommand(0)==0 && AsusControlChargeLimitCommand(59)==0 && AsusControlChargeLimitCommand(61)==0 && AsusControlChargeLimitCommand(101)==0);
        // The calibrated command shares one layout between client, policy and driver.
        uint32_t codedLimit=0,codedFirmware=0;
        assert(AsusChargeLimitDecodeDeviceCommand(AsusChargeLimitDeviceCommand(80,76),&codedLimit,&codedFirmware) && codedLimit==80 && codedFirmware==76);
        assert(AsusChargeLimitDecodeDeviceCommand(AsusChargeLimitDeviceCommand(60,57),&codedLimit,&codedFirmware) && codedLimit==60 && codedFirmware==57);
        assert(!AsusChargeLimitDecodeDeviceCommand(AsusChargeLimitDeviceCommand(60,61),&codedLimit,&codedFirmware));
        assert(!AsusChargeLimitDecodeDeviceCommand(13,&codedLimit,&codedFirmware));
        NSDictionary *x1405=@{@"AsusControlHardwareProfile":@"ASUS X1405ZA / A1405ZA",@"FnLockSemanticsVersion":@1,
            @"FnLockAvailable":@YES,@"FnLockHotkeys":@NO};
        NSDictionary *x1405Normalized=AsusControlNormalizeFnStatus(x1405);
        assert(![x1405Normalized[@"FnLockHotkeys"]boolValue]);
        assert([x1405Normalized[@"FnLockReadbackReliable"]isEqual:@NO]);
        assert(AsusControlDeviceCommandForHardware(3,x1405)==3 && AsusControlDeviceCommandForHardware(4,x1405)==4);
        NSMutableDictionary *x1405Legacy=[x1405 mutableCopy];[x1405Legacy removeObjectForKey:@"FnLockSemanticsVersion"];
        assert([AsusControlNormalizeFnStatus(x1405Legacy)[@"FnLockHotkeys"]boolValue]);
        NSError *error = nil;
        // These invalid values must fail before opening a driver service.
        assert(!AsusControlSendCommand(YES, 101, &error) && error.code == 1);
        assert(!AsusControlSendCommand(NO, 0, &error) && error.code == 1);
        assert(!AsusControlSendCommand(NO, 6, &error) && error.code == 1);
        assert(!AsusControlSendDeviceCommand(0, &error) && error.code == 1);
        assert(!AsusControlSendDeviceCommand(15, &error) && error.code == 1);
        assert(!AsusControlSendDeviceCommand(100, &error) && error.code == 1);
        if (geteuid() != 0) assert(!AsusControlSendCommand(NO, 1, &error) && error.code == 2);
        puts("PASS: stable boot session, X1405ZA/legacy Fn mapping, charge-limit command mapping, profile isolation, completion IDs, invalid values and command boundaries.");
    }
}
