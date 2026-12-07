// Copyright (c) 2026 samuelnotfound. MIT License.
//
// Always-on per-user media helper. The X1405ZA firmware only exposes the
// mic-mute indicator for F9 (_Q16 -> ATK 0x7C); muting the default input is a
// userspace action. This helper watches the driver's toggle counter so a
// manual mute change in System Settings is never overwritten.
#import "DeviceClient.h"
#import "Policy.h"
#import "Preferences.h"
#import <CoreAudio/CoreAudio.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static BOOL SetDefaultInputMuted(BOOL muted) {
    AudioObjectPropertyAddress defaultDevice = {
        kAudioHardwarePropertyDefaultInputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioDeviceID device = kAudioObjectUnknown;
    UInt32 size = sizeof(device);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &defaultDevice, 0, NULL, &size, &device) != noErr ||
        device == kAudioObjectUnknown) return NO;
    UInt32 value = muted ? 1U : 0U;
    AudioObjectPropertyAddress mute = {
        kAudioDevicePropertyMute,
        kAudioObjectPropertyScopeInput,
        kAudioObjectPropertyElementMain
    };
    return AudioObjectSetPropertyData(device, &mute, 0, NULL, sizeof(value), &value) == noErr;
}

int main(int argc, const char **argv) {
    if (argc == 2 && !strcmp(argv[1], "--version")) { puts(ASUS_CONTROL_VERSION); return 0; }
    if (argc != 1) { fputs("Usage: asuscontrol-mediakeys [--version]\n", stderr); return 2; }
    @autoreleasepool {
        for (;;) {
            @autoreleasepool {
                NSDictionary *status = AsusControlReadStatus();
                NSNumber *count = status[@"MicMuteToggleCount"];
                if ([status[@"MicMuteLEDAvailable"] boolValue] && [count isKindOfClass:NSNumber.class]) {
                    NSMutableDictionary *state = [AsusReadMediaState() mutableCopy];
                    if (![state[@"MicMuteToggleCountObserved"] isKindOfClass:NSNumber.class]) {
                        // First run: remember where the counter is instead of
                        // muting the microphone at login.
                        state[@"MicMuteToggleCountObserved"] = count;
                        state[@"UpdatedAt"] = @(NSDate.date.timeIntervalSince1970);
                        [state removeObjectForKey:@"Error"];
                        AsusWriteMediaState(state, NULL);
                    } else if (AsusMicMuteActionNeeded(status, state)) {
                        BOOL muted = [status[@"MicMuteLED"] boolValue];
                        if (SetDefaultInputMuted(muted)) {
                            state[@"MicMuteAppliedState"] = muted ? @"muted" : @"unmuted";
                            [state removeObjectForKey:@"Error"];
                        } else {
                            state[@"Error"] = @"The default input device did not accept the mute change.";
                        }
                        state[@"MicMuteToggleCountObserved"] = count;
                        state[@"UpdatedAt"] = @(NSDate.date.timeIntervalSince1970);
                        AsusWriteMediaState(state, NULL);
                    }
                }
            }
            sleep(1);
        }
    }
}
