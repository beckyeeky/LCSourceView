#import "PluginRelease.h"
#import <sys/stat.h>

@interface LCSVInstalledTweak : NSObject {
@public
    struct stat _file;
}
@property(nonatomic,strong) NSURL *url;
@property(nonatomic,copy) NSString *key, *location, *installName, *localVersion, *repository, *assetStem, *status;
@property(nonatomic,strong) LCSVPluginRelease *availableRelease;
@property(nonatomic) BOOL builtIn, pendingRestart;
@end

void LCSVRecordLoadedPlugin(void);
NSArray<LCSVInstalledTweak *> *LCSVInstalledTweaks(void);
BOOL LCSVConfigureTweak(LCSVInstalledTweak *tweak, NSString *repository, NSString *assetStem, NSString *version);

// Called while the download task's temporary URL is valid.
void LCSVInstallPlugin(NSURL *download, LCSVInstalledTweak *tweak, LCSVPluginRelease *release, void (^completion)(NSError *));
