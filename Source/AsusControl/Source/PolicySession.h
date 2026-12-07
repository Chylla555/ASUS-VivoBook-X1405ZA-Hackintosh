#import <Foundation/Foundation.h>
#import "DeviceEnvironment.h"
// The pane and login agent share one policy transaction at a time.
int AsusAcquirePolicyLock(unsigned waitMilliseconds, NSError **error);
void AsusReleasePolicyLock(int descriptor);
// Best-effort periodic refresh for the pane. Returns YES when another
// transaction owns the driver (the cached state is kept) or the refresh
// succeeds; only a real driver failure is reported.
BOOL AsusTryRefreshSettings(NSError **error);
BOOL AsusApplyPolicyFamily(NSDictionary *preferences, NSString *family, AsusDeviceEnvironment *environment, NSMutableDictionary *state, NSError **error);
// Foreground CLI transaction: persist the charge limit, configure the login
// helper when needed, apply it once, and record the acknowledgement state.
BOOL AsusApplyChargeLimit(uint32_t limit, NSBundle *bundle, NSError **error);
