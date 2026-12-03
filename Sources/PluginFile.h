#import "PluginRelease.h"
#import <mach-o/loader.h>
#import <sys/stat.h>

BOOL LCSVPluginSignature(NSData *data, struct linkedit_data_command *signature);
BOOL LCSVPluginDownloadIsValid(NSData *data, LCSVPluginRelease *release);
NSData *LCSVDevicePlugin(NSData *data, NSString **name, NSString **version, struct linkedit_data_command *signature);
NSData *LCSVVerifiedPluginDownload(NSData *data, LCSVPluginRelease *release, NSString *installedName);
BOOL LCSVCommitPluginFile(NSURL *stage, NSURL *destination, const struct stat *original);
