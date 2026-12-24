#import <Foundation/Foundation.h>
NSDictionary *AsusDefaultPreferences(void);
BOOL AsusNeedsAgent(NSDictionary *preferences);
BOOL AsusChargeLimitManaged(NSDictionary *preferences);
BOOL AsusChargeLimitAdoptable(NSDictionary *preferences, NSDictionary *hardware, NSDictionary *state, uint64_t seenHotkeyCount);
// F9 mic-mute: act only when the driver counter moved since the media helper
// last observed it and the matched firmware exposes the indicator. A manual
// input-mute change in System Settings is therefore never overridden.
BOOL AsusMicMuteActionNeeded(NSDictionary *status, NSDictionary *state);
NSInteger AsusEffectiveProfile(NSDictionary *preferences, NSDictionary *system);
// EC threshold percent that makes the macOS battery percentage stop at the
// Windows reference (one point below the selection: 59 for 60, 79 for 80).
// The scale comes from the live pack: the displayed IOPS percentage compared
// with the ACPI current/full capacities. Falls back to the selection when the
// telemetry is missing or implausible, so nothing is hardcoded per pack.
uint32_t AsusChargeLimitFirmwareTarget(NSInteger limit, NSDictionary *system);
NSArray<NSDictionary *> *AsusPolicyActions(NSDictionary *preferences, NSDictionary *hardware, NSDictionary *system, NSDictionary *state, NSTimeInterval now);
typedef BOOL (^AsusPolicySender)(NSString *kind, BOOL keyboard, uint32_t value, NSError **error);
typedef NSDictionary *(^AsusPolicyReader)(NSError **error);
BOOL AsusExecutePolicyActions(NSArray<NSDictionary *> *actions, NSMutableDictionary *state, AsusPolicySender sender, AsusPolicyReader reader, NSError **error);

NSString *AsusChargePolicyContext(NSDictionary *preferences, NSDictionary *hardware, NSDictionary *system);
NSString *AsusFnPolicyContext(NSDictionary *preferences, NSDictionary *hardware);
NSString *AsusCPUContext(NSDictionary *preferences, NSDictionary *hardware);

BOOL AsusFnReadbackReliable(NSDictionary *hardware);
void AsusRecoverFnReadbackState(NSDictionary *preferences, NSDictionary *hardware, NSMutableDictionary *state);
NSString *AsusPolicyCompletionResult(NSDictionary *preferences, NSDictionary *hardware, NSDictionary *state);
NSDictionary *AsusFnStatusForUI(NSDictionary *preferences, NSDictionary *hardware, NSDictionary *state);
NSDictionary *AsusFanSessionPreferences(NSDictionary *preferences, NSDictionary *hardware, NSDictionary *system, NSDictionary *state);
