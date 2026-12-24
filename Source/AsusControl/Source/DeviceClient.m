// Copyright (c) 2026 samuelnotfound. MIT License.
#import "DeviceClient.h"
#import "ChargeLimit.h"
#import <IOKit/IOKitLib.h>
#include <limits.h>
#include <unistd.h>
#include <sys/sysctl.h>
#include <sys/time.h>

static NSString * const ErrorDomain = @"com.samuelnotfound.AsusControl";

static BOOL fail(NSError **error, NSString *message, NSInteger code) {
    if (error) *error = [NSError errorWithDomain:ErrorDomain code:code
        userInfo:@{NSLocalizedDescriptionKey: message}];
    return NO;
}

BOOL AsusControlDecodeNumber32(id value, uint32_t *result) {
    if (!value || CFGetTypeID((__bridge CFTypeRef)value) != CFNumberGetTypeID() ||
        CFNumberIsFloatType((__bridge CFNumberRef)value)) return NO;
    int64_t number = 0;
    if (!CFNumberGetValue((__bridge CFNumberRef)value, kCFNumberSInt64Type, &number) ||
        number < INT32_MIN || number > UINT32_MAX) return NO;
    *result = (uint32_t)number;
    return YES;
}

NSString *AsusControlProfileName(NSInteger profile) {
    switch (profile) {
        case 0: return @"Standard";
        case 1: return @"Whisper";
        case 2: return @"Performance";
        case 3: return @"Full Speed";
        default: return @"Unavailable";
    }
}

static NSString * const KnownProfileX1405ZA = @"ASUS X1405ZA / A1405ZA";
static NSString * const KnownProfileX1605VA = @"ASUS X1605VA / BIOS 305";
static BOOL knownProfile(NSDictionary *properties) {
    NSString *name = properties[@"AsusControlHardwareProfile"];
    return [name isEqual:KnownProfileX1405ZA] || [name isEqual:KnownProfileX1605VA];
}
static BOOL legacyInvertedFn(NSDictionary *properties) {
    return knownProfile(properties) && [properties[@"FnLockSemanticsVersion"] integerValue] < 1;
}
NSDictionary *AsusControlNormalizeFnStatus(NSDictionary *status) {
    BOOL known = knownProfile(status);
    if (!known) return status;
    NSMutableDictionary *result = [status mutableCopy];
    if (legacyInvertedFn(status)) {
        if (status[@"FnLockHotkeys"]) result[@"FnLockHotkeys"] = @(![status[@"FnLockHotkeys"] boolValue]);
        if (status[@"FnLockRequestedHotkeys"]) result[@"FnLockRequestedHotkeys"] = @(![status[@"FnLockRequestedHotkeys"] boolValue]);
        result[@"FnLockSemanticsVersion"] = @1;
        result[@"FnLockInverted"] = @YES;
        result[@"FnLockCompatibilityMapping"] = @YES;
    }
    // This profile reads a shared firmware mirror, not the keyboard mode.
    // Honor an explicit future driver capability if a reliable source is added.
    if (known && !status[@"FnLockReadbackReliable"]) result[@"FnLockReadbackReliable"] = @NO;
    return result;
}
uint32_t AsusControlDeviceCommandForHardware(uint32_t command, NSDictionary *properties) {
    return legacyInvertedFn(properties) && (command == 3 || command == 4) ? 7 - command : command;
}
uint32_t AsusControlChargeLimitCommand(uint32_t percent) {
    switch (percent) {
        case 60: return 12;
        case 80: return 13;
        case 100: return 14;
        default: return 0;
    }
}

static NSDictionary *properties(io_service_t service) {
    CFMutableDictionaryRef values = NULL;
    if (IORegistryEntryCreateCFProperties(service, &values, kCFAllocatorDefault, 0) != KERN_SUCCESS)
        return @{};
    return CFBridgingRelease(values);
}

NSString *AsusControlBootSessionIdentifier(void) {
    char identifier[64] = {0};
    size_t size = sizeof(identifier);
    if (sysctlbyname("kern.bootsessionuuid", identifier, &size, NULL, 0) == 0 && identifier[0])
        return [NSString stringWithUTF8String:identifier];
    // Older kernels may not publish the UUID. The seconds field survives a
    // sub-second clock adjustment; never use the unstable microsecond field.
    struct timeval boot = {0}; size = sizeof(boot);
    if (sysctlbyname("kern.boottime", &boot, &size, NULL, 0) == 0)
        return [NSString stringWithFormat:@"%lld", (long long)boot.tv_sec];
    return nil;
}

NSDictionary *AsusControlReadStatus(void) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AsusSMC"));
    if (!service) return @{@"Available": @NO};
    NSDictionary *values = properties(service);
    uint64_t registryID = 0;
    BOOL identityKnown = IORegistryEntryGetRegistryEntryID(service, &registryID) == KERN_SUCCESS;
    IOObjectRelease(service);
    NSMutableDictionary *status = [NSMutableDictionary dictionaryWithObject:@YES forKey:@"Available"];
    if (identityKnown) {
        status[@"DriverRegistryEntryID"] = @(registryID);
        NSString *bootSession = AsusControlBootSessionIdentifier();
        if (bootSession) {
            status[@"BootSessionID"] = bootSession;
            status[@"DriverSessionID"] = [NSString stringWithFormat:@"%@:%llu", bootSession, (unsigned long long)registryID];
        }
    }
    NSArray *keys = @[@"AsusSMC-Version", @"X1405ZA-ControlAPIVersion", @"X1605VA-ControlAPIVersion", @"FanBackend",
        @"FanRPM", @"FanReadingValid", @"FanSamples", @"FanControlAllowed",
        @"FanRequestedMode", @"ThermalProfile", @"ThermalProfileValid",
        @"KeyboardControlAvailable", @"KeyboardPercent", @"KeyboardReadingValid", @"SettingsRefreshAvailable",
        @"AsusControlAPIVersion", @"AsusControlHardwareProfile", @"DeviceControlAllowed",
        @"AsusControlRevision", @"AsusControlAutoDetected", @"FnLockRaw", @"FnLockWriteAcknowledged", @"FnLockRequestedHotkeys",
        @"FnLockSemanticsVersion", @"FnLockInverted", @"FnLockReadbackReliable",
        @"FnLockAvailable", @"FnLockHotkeys", @"TrackpadControlAvailable", @"TrackpadReadingValid", @"TrackpadEnabled",
        @"ChargeLimitAvailable", @"ChargeLimitRequested", @"ChargeLimitFirmware", @"ChargeLimitScalePermille", @"BatteryConservativeMode",
        @"ChargeLimitHotkeyCount", @"ChargeLimitLastEvent",
        @"CPUPowerLimitAvailable", @"CPUPowerLimitLocked", @"CPUPowerLimitChecked",
        @"CPUPL1Watts", @"CPUPL2Watts", @"CPUPLMaxWatts", @"CPUTemperatureCelsius", @"CPUTemperatureValid",
        @"CPUPL1Requested", @"CPUPL2Requested", @"CPUWriteAcknowledged", @"CPUPowerWriteCount",
        @"CPUPowerLimitSource", @"CPUCommandSucceeded", @"CPUCompletedRequestID",
        @"MicMuteLED", @"MicMuteLEDAvailable", @"MicMuteWriteAcknowledged", @"MicMuteToggleCount",
        @"CameraLED", @"CameraLEDAvailable", @"CameraWriteAcknowledged", @"CameraToggleCount",
        @"MediaKeyLastEvent",
        @"PerformanceOnBattery", @"PerformanceMinimumBattery", @"FullSpeedOnBattery"];
    for (NSString *key in keys) if (values[key]) status[key] = values[key];
    status[@"ControlAPIVersion"] = values[@"AsusControlAPIVersion"] ?: values[@"X1405ZA-ControlAPIVersion"] ?: values[@"X1605VA-ControlAPIVersion"] ?: @0;
    return AsusControlNormalizeFnStatus(status);
}

static BOOL sendCommand(BOOL keyboard, BOOL refresh, BOOL device, uint32_t value, NSError **error) {
    uint32_t encodedLimit = 0, encodedFirmware = 0;
    BOOL encoded = AsusChargeLimitDecodeDeviceCommand(value, &encodedLimit, &encodedFirmware);
    if (device ? (!(value >= 1 && value <= 14) && !encoded) : refresh ? value != 1 : (keyboard && value > 100) || (!keyboard && (value < 1 || value > 5)))
        return fail(error, @"Invalid control value.", 1);
    if (!keyboard && !refresh && !device && geteuid() != 0)
        return fail(error, @"Administrator authorization is required for fan settings.", 2);
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AsusSMC"));
    if (!service) return fail(error, @"AsusSMC is not loaded.", 3);
    NSDictionary *before = properties(service);
    NSInteger api = [before[@"AsusControlAPIVersion"] ?: before[@"X1405ZA-ControlAPIVersion"] ?: before[@"X1605VA-ControlAPIVersion"] integerValue];
    if (api < 1 || api > 2 || (device && api < 2) ||
        ![before[device ? @"DeviceControlAllowed" : refresh ? @"SettingsRefreshAvailable" : keyboard ? @"KeyboardControlAvailable" : @"FanControlAllowed"] boolValue]) {
        IOObjectRelease(service);
        return fail(error, device ? @"Device controls require the matching AsusSMC functions and compatible firmware." : refresh ? @"This driver does not support on-demand settings reads." : keyboard ? @"The keyboard-backlight interface is unavailable." :
            @"Fan controls are unavailable with this driver or firmware.", 4);
    }
    // Commands 12/13/14 are the current charge-limit family. Older API 2
    // drivers only understand the legacy 1/2 endpoints and must not receive
    // these values.
    if (device && value >= 12 && [before[@"AsusControlRevision"] integerValue] < 6) {
        IOObjectRelease(service);
        return fail(error, @"This AsusSMC build does not support the three-level charge limit.", 4);
    }
    // Calibrated requests need the measured-threshold command (revision 8).
    if (device && encoded && [before[@"AsusControlRevision"] integerValue] < 8) {
        IOObjectRelease(service);
        return fail(error, @"This AsusSMC build does not support the calibrated charge threshold.", 4);
    }
    NSString *completed = device ? @"DeviceCompletedRequestID" : refresh ? @"SettingsCompletedRequestID" : keyboard ? @"KeyboardCompletedRequestID" : @"FanCompletedRequestID";
    uint32_t previous = 0;
    AsusControlDecodeNumber32(before[completed], &previous);
    uint32_t request;
    do { request = arc4random_uniform(INT32_MAX) + 1; } while (request == previous);
    uint32_t wireValue = device ? AsusControlDeviceCommandForHardware(value, before) : value;
    NSDictionary *command = device ? @{@"DeviceCommand": @(wireValue), @"DeviceRequestID": @(request)} : refresh ? @{@"SettingsCommand": @1, @"SettingsRequestID": @(request)} : keyboard ? @{@"KeyboardPercent": @(value), @"KeyboardRequestID": @(request)} :
        @{@"FanCommand": @(value), @"FanRequestID": @(request)};
    kern_return_t ret = kIOReturnBusy;
    // Competing pane/agent clients share one workloop queue. Retry only an
    // unaccepted busy submission; never resubmit an accepted firmware request.
    for (unsigned attempt = 0; attempt < 20 && ret == kIOReturnBusy; ++attempt) {
        ret = IORegistryEntrySetCFProperties(service, (__bridge CFTypeRef)command);
        if (ret == kIOReturnBusy) usleep(100000);
    }
    if (ret != KERN_SUCCESS) {
        IOObjectRelease(service);
        return fail(error, [NSString stringWithFormat:@"The driver rejected the request (0x%08x).", ret], ret == kIOReturnBusy ? 8 : ret);
    }
    // The driver publishes only the latest completion ID. Callers must
    // serialize through AsusAcquirePolicyLock; otherwise another client's
    // completion can overwrite this request before the loop observes it.
    for (unsigned attempt = 0; attempt < 150; ++attempt) {
        NSDictionary *reply = properties(service);
        uint32_t identifier = 0;
        if (AsusControlDecodeNumber32(reply[completed], &identifier) && identifier == request) {
            BOOL success = NO;
            if (device) {
                success = [reply[@"DeviceCommandSucceeded"] isEqual:@YES];
            } else if (refresh) {
                success = [reply[@"SettingsCommandSucceeded"] isEqual:@YES];
            } else if (keyboard) {
                success = [reply[@"KeyboardCommandSucceeded"] isEqual:@YES];
            } else {
                uint32_t firmwareReply = 0;
                success = AsusControlDecodeNumber32(reply[@"FanCommandReply"], &firmwareReply) && firmwareReply == 1;
            }
            IOObjectRelease(service);
            return success ? YES : fail(error, @"Firmware did not accept the requested setting.", 5);
        }
        usleep(100000);
    }
    IOObjectRelease(service);
    return fail(error, @"The request timed out. It may still complete; it has not been retried.", 6);
}

BOOL AsusControlSendCommand(BOOL keyboard, uint32_t value, NSError **error) {
    return sendCommand(keyboard, NO, NO, value, error);
}
BOOL AsusControlRefreshSettings(NSError **error) {
    return sendCommand(NO, YES, NO, 1, error);
}
BOOL AsusControlSendDeviceCommand(uint32_t command, NSError **error) {
    return sendCommand(NO, NO, YES, command, error);
}

// Submit one half of the CPU limit pair and wait for the driver's shared
// completion ID. The driver writes both PL1/PL2 in one MSR update; sending the
// two values sequentially keeps PL2 >= PL1 at every intermediate step.
static BOOL sendCPUValue(io_service_t service, NSString *commandKey,
    NSString *requestKey, uint32_t watts, NSError **error) {
    NSDictionary *before = properties(service);
    uint32_t previous = 0;
    AsusControlDecodeNumber32(before[@"CPUCompletedRequestID"], &previous);
    uint32_t request;
    do { request = arc4random_uniform(INT32_MAX) + 1; } while (request == previous);
    NSDictionary *command = @{commandKey: @(watts), requestKey: @(request)};
    kern_return_t ret = kIOReturnBusy;
    for (unsigned attempt = 0; attempt < 20 && ret == kIOReturnBusy; ++attempt) {
        ret = IORegistryEntrySetCFProperties(service, (__bridge CFTypeRef)command);
        if (ret == kIOReturnBusy) usleep(100000);
    }
    if (ret != KERN_SUCCESS)
        return fail(error, [NSString stringWithFormat:@"The driver rejected the CPU power request (0x%08x).", ret],
            ret == kIOReturnBusy ? 8 : ret);
    for (unsigned attempt = 0; attempt < 150; ++attempt) {
        NSDictionary *reply = properties(service);
        uint32_t identifier = 0;
        if (AsusControlDecodeNumber32(reply[@"CPUCompletedRequestID"], &identifier) && identifier == request) {
            if ([reply[@"CPUCommandSucceeded"] isEqual:@YES]) return YES;
            return fail(error, @"The CPU power limit was not acknowledged.", 5);
        }
        usleep(100000);
    }
    return fail(error, @"The CPU power request timed out. It may still complete; it has not been retried.", 6);
}

BOOL AsusControlSetCPUPower(uint32_t pl1, uint32_t pl2, NSError **error) {
    if (pl1 < 15 || pl1 > 157 || pl2 < 15 || pl2 > 157)
        return fail(error, @"CPU power limits must be between 15 and 157 watts.", 1);
    if (pl1 > pl2) pl2 = pl1;
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AsusSMC"));
    if (!service) return fail(error, @"AsusSMC is not loaded.", 3);
    NSDictionary *before = properties(service);
    NSInteger api = [before[@"AsusControlAPIVersion"] ?: before[@"X1405ZA-ControlAPIVersion"] ?: before[@"X1605VA-ControlAPIVersion"] integerValue];
    NSInteger revision = [before[@"AsusControlRevision"] integerValue];
    if (api < 1 || api > 2 || revision < 7 || ![before[@"CPUPowerLimitAvailable"] boolValue]) {
        IOObjectRelease(service);
        return fail(error, @"The CPU power-limit interface is unavailable with this driver, firmware or package-limit lock.", 4);
    }
    BOOL success = sendCPUValue(service, @"CPUSustainedWatts", @"CPUSustainedRequestID", pl1, error);
    if (success)
        success = sendCPUValue(service, @"CPUPeakWatts", @"CPUPeakRequestID", pl2, error);
    IOObjectRelease(service);
    return success;
}
