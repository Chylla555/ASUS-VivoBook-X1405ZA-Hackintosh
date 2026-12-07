#import <Foundation/Foundation.h>
NSURL *AsusSupportDirectory(void);
NSBundle *AsusControlHostBundle(void);
NSDictionary *AsusReadPreferences(void);
BOOL AsusWritePreferences(NSDictionary *preferences, NSError **error);
NSDictionary *AsusReadAgentState(void);
BOOL AsusWriteAgentState(NSDictionary *state, NSError **error);
// Dedicated media-key helper state (F9 mic-mute counter), kept apart from the
// policy agent so neither can overwrite the other's observations.
NSDictionary *AsusReadMediaState(void);
BOOL AsusWriteMediaState(NSDictionary *state, NSError **error);
BOOL AsusConfigureAgent(NSBundle *bundle, NSDictionary *preferences, NSError **error);
BOOL AsusRemoveAgent(NSError **error);
// F9/F10 need a userspace helper that is always present, independent of the
// opt-in fan/Fn/charge/backlight policies.
BOOL AsusConfigureMediaAgent(NSBundle *bundle, NSError **error);
BOOL AsusRemoveMediaAgent(NSError **error);
