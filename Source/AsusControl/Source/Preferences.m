#import "Preferences.h"
#import "Policy.h"
#import "DeviceClient.h"
#include <unistd.h>
#include <errno.h>
#include <stdio.h>
#include <signal.h>

NSURL *AsusSupportDirectory(void) {
    return [[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"AsusControl" isDirectory:YES];
}
NSBundle *AsusControlHostBundle(void) {
    // The CLI lives in Contents/Helpers. Walk up to the enclosing prefPane so
    // it can install or remove the same login helper as the pane.
    NSString *executable = NSProcessInfo.processInfo.arguments.firstObject;
    if (executable.length) {
        NSURL *url = [NSURL fileURLWithPath:executable];
        for (unsigned depth = 0; depth < 4; ++depth) {
            url = url.URLByDeletingLastPathComponent;
            if ([url.pathExtension isEqualToString:@"prefPane"]) {
                NSBundle *bundle = [NSBundle bundleWithURL:url];
                if (bundle) return bundle;
            }
        }
    }
    return NSBundle.mainBundle;
}
static NSDictionary *readJSON(NSString *name) {
    NSData *data = [NSData dataWithContentsOfURL:[AsusSupportDirectory() URLByAppendingPathComponent:name]];
    id value = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    return [value isKindOfClass:NSDictionary.class] ? value : @{};
}
static BOOL writeJSON(NSString *name, NSDictionary *value, NSError **error) {
    if (![NSFileManager.defaultManager createDirectoryAtURL:AsusSupportDirectory() withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:error]) return NO;
    NSData *data = [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingPrettyPrinted error:error];
    NSURL *url = [AsusSupportDirectory() URLByAppendingPathComponent:name];
    if (!data || ![data writeToURL:url options:NSDataWritingAtomic error:error]) return NO;
    return [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions:@0600} ofItemAtPath:url.path error:error];
}
NSDictionary *AsusReadPreferences(void) {
    NSMutableDictionary *preferences = [AsusDefaultPreferences() mutableCopy];
    NSDictionary *saved = readJSON(@"settings.json");
    [preferences addEntriesFromDictionary:saved];
    if (!saved[@"ManualProfile"] && saved[@"ACProfile"]) preferences[@"ManualProfile"] = saved[@"ACProfile"];
    // The former Battery Care switch meant an 80% limit. Preserve that intent
    // once, then drop the retired keys and the 24-hour full-charge timer.
    if (!saved[@"ChargeLimit"] && [saved[@"BatteryCare"] boolValue]) preferences[@"ChargeLimit"] = @80;
    [preferences removeObjectsForKeys:@[@"SplitProfiles",@"FollowLowPower",@"ACProfile",@"BatteryProfile",@"AutoPerformanceOnAC",@"BatteryManaged",@"BatteryCare",@"FullChargeUntil"]];
    NSInteger charge = [preferences[@"ChargeLimit"] integerValue];
    preferences[@"ChargeLimit"] = @(charge == 60 || charge == 80 || charge == 100 ? charge : 100);
    NSInteger pl1 = [preferences[@"CPUSustainedWatts"] integerValue];
    NSInteger pl2 = [preferences[@"CPUPeakWatts"] integerValue];
    if (pl1 < 15 || pl1 > 157) pl1 = 45;
    if (pl2 < 15 || pl2 > 157) pl2 = 55;
    if (pl2 < pl1) pl2 = pl1;
    preferences[@"CPUSustainedWatts"] = @(pl1);
    preferences[@"CPUPeakWatts"] = @(pl2);
    return preferences;
}
BOOL AsusWritePreferences(NSDictionary *preferences, NSError **error) { return writeJSON(@"settings.json", preferences, error); }
NSDictionary *AsusReadAgentState(void) { return readJSON(@"agent-state.json"); }
BOOL AsusWriteAgentState(NSDictionary *state, NSError **error) { return writeJSON(@"agent-state.json", state, error); }
NSDictionary *AsusReadMediaState(void) { return readJSON(@"media-state.json"); }
BOOL AsusWriteMediaState(NSDictionary *state, NSError **error) { return writeJSON(@"media-state.json", state, error); }

static BOOL launchctl(NSArray<NSString *> *arguments, BOOL quiet, NSError **error) {
    NSTask *task = [[NSTask alloc] init]; task.executableURL = [NSURL fileURLWithPath:@"/bin/launchctl"];
    task.arguments = arguments;
    NSPipe *output = [NSPipe pipe]; task.standardError = output; task.standardOutput = output;
    if (![task launchAndReturnError:error]) return NO;
    NSData *data = [output.fileHandleForReading readDataToEndOfFile]; [task waitUntilExit];
    if (task.terminationStatus == 0) return YES;
    if (error && !quiet) *error = [NSError errorWithDomain:@"com.samuelnotfound.AsusControl.Service" code:task.terminationStatus
        userInfo:@{NSLocalizedDescriptionKey:[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"The automatic settings service could not start."}];
    return NO;
}
static NSURL *agentPlist(void) {
    return [[NSFileManager.defaultManager URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"LaunchAgents/com.samuelnotfound.AsusControl.Agent.plist"];
}
static NSURL *mediaAgentPlist(void) {
    return [[NSFileManager.defaultManager URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"LaunchAgents/com.samuelnotfound.AsusControl.MediaKeys.plist"];
}
BOOL AsusRemoveAgent(NSError **error) {
    NSDictionary *state = AsusReadAgentState();
    if ([state[@"Dimmed"] boolValue] && [state[@"RestoreKeyboard"] unsignedIntValue] > 0 && [state[@"RestoreKeyboard"] unsignedIntValue] <= 100)
        AsusControlSendCommand(YES, [state[@"RestoreKeyboard"] unsignedIntValue], NULL);
    NSURL *plist = agentPlist();
    if ([NSFileManager.defaultManager fileExistsAtPath:plist.path] && ![NSFileManager.defaultManager removeItemAtURL:plist error:error]) return NO;
    NSString *service = [NSString stringWithFormat:@"gui/%u/com.samuelnotfound.AsusControl.Agent", getuid()];
    launchctl(@[@"bootout", service], YES, NULL);
    return YES;
}
// The media helper stays installed for every user of the pane: F9 mute is not
// tied to the opt-in fan/Fn/charge/backlight policies. Reinstall only when the
// binary changed, so saving an unrelated setting does not restart the helper.
BOOL AsusConfigureMediaAgent(NSBundle *bundle, NSError **error) {
    NSURL *original = [bundle.bundleURL URLByAppendingPathComponent:@"Contents/Helpers/asuscontrol-mediakeys"];
    if (![NSFileManager.defaultManager fileExistsAtPath:original.path]) return YES;
    NSData *source = [NSData dataWithContentsOfURL:original options:0 error:error];
    if (!source) return NO;
    if (![NSFileManager.defaultManager createDirectoryAtURL:AsusSupportDirectory() withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:error]) return NO;
    NSURL *installed = [AsusSupportDirectory() URLByAppendingPathComponent:@"asuscontrol-mediakeys"];
    NSURL *plist = mediaAgentPlist();
    NSData *existing = [NSData dataWithContentsOfURL:installed options:0 error:NULL];
    BOOL binaryChanged = !existing || ![source isEqualToData:existing];
    BOOL plistExists = [NSFileManager.defaultManager fileExistsAtPath:plist.path];
    NSString *domain = [NSString stringWithFormat:@"gui/%u", getuid()];
    NSString *service = [domain stringByAppendingString:@"/com.samuelnotfound.AsusControl.MediaKeys"];
    BOOL loaded = launchctl(@[@"print", service], YES, NULL);
    if (!binaryChanged && plistExists && loaded) return YES;
    if (binaryChanged) {
        NSURL *staged = [AsusSupportDirectory() URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        if (![NSFileManager.defaultManager copyItemAtURL:original toURL:staged error:error]) return NO;
        if (rename(staged.fileSystemRepresentation, installed.fileSystemRepresentation) != 0) {
            if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
            [NSFileManager.defaultManager removeItemAtURL:staged error:NULL]; return NO;
        }
    }
    if (![NSFileManager.defaultManager createDirectoryAtURL:plist.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    NSDictionary *job = @{@"Label":@"com.samuelnotfound.AsusControl.MediaKeys", @"ProgramArguments":@[installed.path],
        @"RunAtLoad":@YES, @"KeepAlive":@YES, @"ProcessType":@"Background", @"LimitLoadToSessionType":@"Aqua"};
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:job format:NSPropertyListXMLFormat_v1_0 options:0 error:error];
    if (!data || ![data writeToURL:plist options:NSDataWritingAtomic error:error]) return NO;
    if (loaded) return binaryChanged ? launchctl(@[@"kickstart", @"-k", service], NO, error) : YES;
    return launchctl(@[@"bootstrap", domain, plist.path], NO, error);
}
BOOL AsusRemoveMediaAgent(NSError **error) {
    NSURL *plist = mediaAgentPlist();
    if ([NSFileManager.defaultManager fileExistsAtPath:plist.path] && ![NSFileManager.defaultManager removeItemAtURL:plist error:error]) return NO;
    NSString *service = [NSString stringWithFormat:@"gui/%u/com.samuelnotfound.AsusControl.MediaKeys", getuid()];
    launchctl(@[@"bootout", service], YES, NULL);
    return YES;
}
BOOL AsusConfigureAgent(NSBundle *bundle, NSDictionary *preferences, NSError **error) {
    NSMutableDictionary *saved = [preferences mutableCopy];
    saved[@"SourceBundlePath"] = bundle.bundlePath;
    saved[@"Revision"] = NSUUID.UUID.UUIDString;
    if (!AsusWritePreferences(saved, error)) return NO;
    if (!AsusConfigureMediaAgent(bundle, error)) return NO;
    if (!AsusNeedsAgent(saved)) return AsusRemoveAgent(error);
    NSURL *original = [bundle.bundleURL URLByAppendingPathComponent:@"Contents/Helpers/asuscontrol-agent"];
    NSURL *installed = [AsusSupportDirectory() URLByAppendingPathComponent:@"asuscontrol-agent"];
    NSURL *staged = [AsusSupportDirectory() URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    if (![NSFileManager.defaultManager copyItemAtURL:original toURL:staged error:error]) return NO;
    // Replace a running executable by inode, without modifying its mapped file.
    if (rename(staged.fileSystemRepresentation, installed.fileSystemRepresentation) != 0) {
        if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
        [NSFileManager.defaultManager removeItemAtURL:staged error:NULL]; return NO;
    }
    NSURL *plist = agentPlist();
    if (![NSFileManager.defaultManager createDirectoryAtURL:plist.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    NSDictionary *job = @{@"Label":@"com.samuelnotfound.AsusControl.Agent", @"ProgramArguments":@[installed.path],
        @"RunAtLoad":@YES, @"KeepAlive":@NO, @"ProcessType":@"Background", @"LimitLoadToSessionType":@"Aqua"};
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:job format:NSPropertyListXMLFormat_v1_0 options:0 error:error];
    if (!data || ![data writeToURL:plist options:NSDataWritingAtomic error:error]) return NO;
    NSString *domain = [NSString stringWithFormat:@"gui/%u", getuid()];
    NSString *service = [domain stringByAppendingString:@"/com.samuelnotfound.AsusControl.Agent"];
    if (launchctl(@[@"print", service], YES, NULL)) {
        // Normal changes wake the existing agent. Restart only an outdated
        // binary or a loaded job whose process has exited.
        if ([AsusReadAgentState()[@"Version"] isEqual:@ASUS_CONTROL_VERSION] &&
            launchctl(@[@"kill", @"SIGUSR1", service], YES, NULL)) return YES;
        return launchctl(@[@"kickstart", @"-k", service], NO, error);
    }
    return launchctl(@[@"bootstrap", domain, plist.path], NO, error);
}
