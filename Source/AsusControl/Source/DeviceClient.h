// Copyright (c) 2026 samuelnotfound. MIT License.
#import <Foundation/Foundation.h>

// Only cached IORegistry properties are read. Firmware calls run in AsusSMC's
// workloop, never in this client or the driver's property handler.
NSDictionary *AsusControlReadStatus(void);
BOOL AsusControlSendCommand(BOOL keyboard, uint32_t value, NSError **error);
// Explicit userspace refresh from the pane or opted-in user-session agent.
BOOL AsusControlRefreshSettings(NSError **error);
// Model-approved device controls on supported firmware.
BOOL AsusControlSendDeviceCommand(uint32_t command, NSError **error);
// Intel RAPL package limits (PL1/PL2), feature revision 7 and later.
BOOL AsusControlSetCPUPower(uint32_t pl1, uint32_t pl2, NSError **error);
BOOL AsusControlDecodeNumber32(id value, uint32_t *result);
NSString *AsusControlProfileName(NSInteger profile);

// Stable per-boot identifier. Do not derive this from kern.boottime: a clock
// adjustment changes its microsecond field and makes every policy context look
// like a new driver session.
NSString *AsusControlBootSessionIdentifier(void);

// Pure compatibility helpers, also exercised without opening a driver service.
NSDictionary *AsusControlNormalizeFnStatus(NSDictionary *status);
uint32_t AsusControlDeviceCommandForHardware(uint32_t command, NSDictionary *properties);
// 60/80/100 -> current explicit charge-limit command; 0 for any other value.
uint32_t AsusControlChargeLimitCommand(uint32_t percent);
