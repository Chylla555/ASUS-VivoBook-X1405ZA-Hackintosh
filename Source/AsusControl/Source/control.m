// Copyright (c) 2026 samuelnotfound. MIT License.
#import "DeviceClient.h"
#import "Preferences.h"
#import "Policy.h"
#import "PolicySession.h"
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int usage(void) {
    fputs("Usage: asusctl status | refresh | profile standard|whisper|performance | fan auto|full | keyboard 0..100 | charge 60|80|100 | cpu <base-watts> <turbo-watts> | device fn-hotkeys|fn-keys|touchpad-on|touchpad-off|standard|whisper|performance|full-speed|automatic | activate | service remove | --version\n", stderr);
    return 2;
}

// All firmware commands share the pane/agent transaction lock. The driver has
// one pending-command slot and one completion register; concurrent clients can
// overwrite a completion before its owner polls it.
static BOOL performLocked(BOOL (^operation)(NSError **), NSError **error) {
    int lock = AsusAcquirePolicyLock(3000, error);
    if (lock < 0) return NO;
    BOOL success = operation(error);
    AsusReleasePolicyLock(lock);
    return success;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "--version")) { puts(ASUS_CONTROL_VERSION); return 0; }
        if (argc == 2 && !strcmp(argv[1], "refresh")) {
            NSError *error = nil;
            if (!performLocked(^BOOL(NSError **failure) { return AsusControlRefreshSettings(failure); }, &error)) {
                fprintf(stderr, "%s\n", error.localizedDescription.UTF8String); return 1;
            }
            NSData *json = [NSJSONSerialization dataWithJSONObject:AsusControlReadStatus() options:NSJSONWritingPrettyPrinted error:NULL];
            fwrite(json.bytes, 1, json.length, stdout); puts(""); return 0;
        }
        if (argc == 2 && !strcmp(argv[1], "status")) {
            NSData *json = [NSJSONSerialization dataWithJSONObject:AsusControlReadStatus() options:NSJSONWritingPrettyPrinted error:NULL];
            fwrite(json.bytes, 1, json.length, stdout); puts(""); return 0;
        }
        // Installer entry point: create the per-user login helpers without
        // requiring System Settings to be opened first. The media helper is
        // always installed; the policy helper follows the saved opt-in.
        if (argc == 2 && !strcmp(argv[1], "activate")) {
            NSError *error = nil;
            BOOL configured = performLocked(^BOOL(NSError **failure) {
                return AsusConfigureAgent(AsusControlHostBundle(), AsusReadPreferences(), failure);
            }, &error);
            if (!configured) {
                fprintf(stderr, "%s\n", error.localizedDescription.UTF8String); return 1;
            }
            if (AsusNeedsAgent(AsusReadPreferences()))
                puts("Background helpers installed. They start at login and apply the saved settings.");
            else
                puts("Media-key helper installed. The settings helper starts after a managed setting is saved.");
            return 0;
        }
        if (!strcmp(argv[1], "cpu")) {
            if (argc != 4) return usage();
            char *end; errno = 0;
            unsigned long base = strtoul(argv[2], &end, 10);
            if (errno || end == argv[2] || *end || argv[2][0] == '-') return usage();
            errno = 0;
            unsigned long peak = strtoul(argv[3], &end, 10);
            if (errno || end == argv[3] || *end || argv[3][0] == '-' ||
                base < 15 || base > 157 || peak < 15 || peak > 157)
                return usage();
            NSError *error = nil;
            if (!performLocked(^BOOL(NSError **failure) {
                return AsusControlSetCPUPower((uint32_t)base, (uint32_t)peak, failure);
            }, &error)) {
                fprintf(stderr, "%s\n", error.localizedDescription.UTF8String); return 1;
            }
            puts("Applied the CPU power limits and verified the package readback."); return 0;
        }
        if (argc != 3) return usage();
        if (!strcmp(argv[1], "service") && !strcmp(argv[2], "remove")) {
            NSError *error = nil;
            // Leave settings.json untouched: the uninstaller decides whether to
            // delete it or keep it for --keep-settings.
            BOOL removed = performLocked(^BOOL(NSError **failure) {
                return AsusRemoveAgent(failure) && AsusRemoveMediaAgent(failure);
            }, &error);
            if (!removed) {
                fprintf(stderr, "%s\n", error.localizedDescription.UTF8String); return 1;
            }
            puts("Automatic settings service removed."); return 0;
        }
        if (!strcmp(argv[1], "device")) {
            NSDictionary *commands = @{@"fn-hotkeys":@3,@"fn-keys":@4,@"touchpad-on":@5,@"touchpad-off":@6,
                @"standard":@7,@"whisper":@8,@"performance":@9,@"full-speed":@10,@"automatic":@11};
            NSNumber *command = commands[[NSString stringWithUTF8String:argv[2]]];
            if (!command) return usage();
            NSError *error = nil;
            if (!performLocked(^BOOL(NSError **failure) {
                return AsusControlSendDeviceCommand(command.unsignedIntValue, failure);
            }, &error)) {
                fprintf(stderr, "%s\n", error.localizedDescription.UTF8String); return 1;
            }
            puts("Firmware accepted the request. Read back state to confirm it."); return 0;
        }
        if (!strcmp(argv[1], "charge")) {
            char *end; errno = 0;
            unsigned long value = strtoul(argv[2], &end, 10);
            if (errno || end == argv[2] || *end || argv[2][0] == '-' || (value != 60 && value != 80 && value != 100))
                return usage();
            NSError *error = nil;
            if (!AsusApplyChargeLimit((uint32_t)value, AsusControlHostBundle(), &error)) {
                fprintf(stderr, "%s\n", error.localizedDescription.UTF8String); return 1;
            }
            puts("Firmware accepted the charge-limit request. The active limit cannot be read back."); return 0;
        }
        BOOL keyboard = !strcmp(argv[1], "keyboard");
        BOOL profile = !strcmp(argv[1], "profile");
        uint32_t command = 0;
        if (keyboard) {
            char *end; errno = 0;
            unsigned long value = strtoul(argv[2], &end, 10);
            if (errno || end == argv[2] || *end || value > 100 || argv[2][0] == '-') return usage();
            command = (uint32_t)value;
        } else if (profile) {
            if (!strcmp(argv[2], "standard")) command = 3;
            else if (!strcmp(argv[2], "whisper")) command = 4;
            else if (!strcmp(argv[2], "performance")) command = 5;
            else return usage();
        } else if (!strcmp(argv[1], "fan")) {
            if (!strcmp(argv[2], "auto")) command = 1;
            else if (!strcmp(argv[2], "full")) command = 2;
            else return usage();
        } else return usage();
        NSError *error = nil;
        // A profile uses firmware's automatic fan policy. Explicitly release a
        // previous full-speed override first, under the same authorization.
        BOOL accepted = performLocked(^BOOL(NSError **failure) {
            if (profile && !AsusControlSendCommand(NO, 1, failure)) return NO;
            return AsusControlSendCommand(keyboard, command, failure);
        }, &error);
        if (!accepted) {
            fprintf(stderr, "%s\n", error.localizedDescription.UTF8String); return 1;
        }
        puts("Firmware accepted the setting.");
        return 0;
    }
}
