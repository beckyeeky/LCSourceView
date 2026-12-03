#import "PluginRelease.h"
#import <sys/stat.h>

@interface LCSVInstalledTweak : NSObject {
@public
    struct stat _file;
}
@property(nonatomic,strong) NSURL *url;
@property(nonatomic,copy) NSString *key, *location, *canonicalPath, *installName, *localVersion, *repository, *status;
@property(nonatomic,copy) NSString *displayName;
@property(nonatomic,copy) NSArray<NSString *> *assetStems;
@property(nonatomic,strong) LCSVPluginRelease *availableRelease;
@property(nonatomic) BOOL builtIn, pendingRestart, nativeRoot, hostManaged;
@end

void LCSVRecordLoadedPlugin(void);
NSArray<LCSVInstalledTweak *> *LCSVInstalledTweaks(BOOL includeAdditional);
BOOL LCSVConfigureTweak(LCSVInstalledTweak *tweak, NSString *repository, NSString *version);

// Called while the download task's temporary URL is valid.
void LCSVInstallPlugin(NSURL *download, LCSVInstalledTweak *tweak, LCSVPluginRelease *release, void (^completion)(NSError *));
