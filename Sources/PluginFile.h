#import "PluginRelease.h"
#import <mach-o/loader.h>
#import <sys/stat.h>

NSString *LCSVCanonicalTweakPath(NSURL *url);
NSString *LCSVRelativeTweakPath(NSString *root, NSString *path);
BOOL LCSVPluginFileWasRemoved(NSURL *url);
BOOL LCSVIsNativeTweakPath(NSString *relativePath, BOOL shared);
BOOL LCSVPluginSignature(NSData *data, struct linkedit_data_command *signature);
BOOL LCSVPluginDownloadIsValid(NSData *data, LCSVPluginRelease *release);
NSData *LCSVDevicePlugin(NSData *data, NSString **name, NSString **version, struct linkedit_data_command *signature);
NSString *LCSVFloatingMenuVersion(NSData *deviceImage);
NSData *LCSVVerifiedPluginDownload(NSData *data, LCSVPluginRelease *release, NSString *installedName);
BOOL LCSVCommitPluginFile(NSURL *stage, NSURL *destination, const struct stat *original);
