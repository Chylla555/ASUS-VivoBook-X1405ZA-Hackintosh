// User-session automatic policies. Foreground clicks use the same transaction
// lock and executor directly; this process handles later transitions/deadlines.
#import "DeviceClient.h"
#import "Policy.h"
#import "Preferences.h"
#import "DeviceEnvironment.h"
#import "PolicySession.h"
#import <IOKit/ps/IOPowerSources.h>
#include <signal.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>
static dispatch_source_t wakeSource;
static void powerChanged(void *context) { (void)context; CFRunLoopStop(CFRunLoopGetMain()); }
int main(int argc, const char **argv) {
    if(argc==2 && !strcmp(argv[1],"--version")) { puts(ASUS_CONTROL_VERSION); return 0; }
    if(argc!=1) { fputs("Usage: asuscontrol-agent [--version]\n",stderr); return 2; }
    @autoreleasepool {
        signal(SIGUSR1,SIG_IGN);
        wakeSource=dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL,SIGUSR1,0,dispatch_get_main_queue());
        dispatch_source_set_event_handler(wakeSource,^{CFRunLoopStop(CFRunLoopGetMain());});dispatch_resume(wakeSource);
        CFRunLoopSourceRef power=IOPSNotificationCreateRunLoopSource(powerChanged,NULL);
        if(power)CFRunLoopAddSource(CFRunLoopGetMain(),power,kCFRunLoopDefaultMode);
        AsusDeviceEnvironment *environment=[[AsusDeviceEnvironment alloc]init];
        while(YES) {
            @autoreleasepool {
                int lock=AsusAcquirePolicyLock(0,NULL);
                if(lock>=0) {
                    NSDictionary *p=AsusReadPreferences();
                    NSString *bundle=p[@"SourceBundlePath"],*revision=p[@"Revision"] ?: @"legacy";
                    BOOL removed=![bundle isKindOfClass:NSString.class] || ![NSFileManager.defaultManager fileExistsAtPath:bundle];
                    if(removed || !AsusNeedsAgent(p)) {
                        AsusReleasePolicyLock(lock);
                        if(removed) { AsusRemoveMediaAgent(NULL); AsusRemoveAgent(NULL); }
                        return 0;
                    }
                    NSMutableDictionary *state=[AsusReadAgentState() mutableCopy];
                    { // Failed families are skipped independently; other controls keep working.
                        NSError *error=nil;
                        NSDictionary *prepared=AsusFanSessionPreferences(p,AsusControlReadStatus(),[environment sample],state);
                        BOOL saved=[prepared isEqual:p] || AsusWritePreferences(prepared,&error);
                        if(saved) p=prepared;
                        BOOL success=saved && AsusControlRefreshSettings(&error) && AsusApplyPolicyFamily(p,@"all",environment,state,&error);
                        state[@"Revision"]=revision;state[@"Version"]=@ASUS_CONTROL_VERSION;
                        state[@"Result"]=success ? AsusPolicyCompletionResult(p,AsusControlReadStatus(),state) : @"failed";
                        state[@"UpdatedAt"]=@(NSDate.date.timeIntervalSince1970);
                        if(error)state[@"Error"]=error.localizedDescription;else[state removeObjectForKey:@"Error"];
                        AsusWriteAgentState(state,NULL);
                    }
                    AsusReleasePolicyLock(lock);
                }
            }
            // Service real power notifications and ProcessInfo changes. Sleeping
            // the main thread indefinitely can leave process-local state stale.
            if(CFRunLoopRunInMode(kCFRunLoopDefaultMode,5,true)==kCFRunLoopRunFinished) usleep(5000000);
        }
    }
}
