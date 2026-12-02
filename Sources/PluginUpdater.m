#import "PluginUpdater.h"
#import "PluginInstaller.h"
#import "Catalog.h"

NSNotificationName const LCSVPluginUpdateChanged = @"LCSourceView.PluginUpdateChanged";
static NSString *const DisableChecks = @"LCSourceView.DisablePluginUpdateChecks";
static NSString *const ReleaseManifestURL = @"https://github.com/beckyeeky/LCSourceView/releases/latest/download/LCSourceView-update.json";
static NSString *const LegacyReleaseURL = @"https://api.github.com/repos/beckyeeky/LCSourceView/releases/latest";

@interface LCSVPluginUpdater ()
@property(nonatomic,strong) LCSVPluginRelease *availableRelease;
@property(nonatomic,copy) NSString *status;
@property(nonatomic) BOOL busy, needsRestart;
@property(nonatomic,strong) NSDate *lastCheck;
@end

@implementation LCSVPluginUpdater
+ (instancetype)shared {
    static LCSVPluginUpdater *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [self new]; });
    return instance;
}
- (BOOL)automaticallyChecks { return ![NSUserDefaults.standardUserDefaults boolForKey:DisableChecks]; }
- (void)setAutomaticallyChecks:(BOOL)enabled {
    [NSUserDefaults.standardUserDefaults setBool:!enabled forKey:DisableChecks];
    [self changed];
    if (enabled) [self checkManually:NO];
}
- (void)changed {
    [NSNotificationCenter.defaultCenter postNotificationName:LCSVPluginUpdateChanged object:self];
}
- (void)checkManually:(BOOL)manual {
    if (self.busy || self.needsRestart) return;
    if (!manual && (!self.automaticallyChecks || (self.lastCheck && self.lastCheck.timeIntervalSinceNow > -6 * 3600))) return;
    self.lastCheck = NSDate.date;
    self.busy = YES;
    self.status = manual ? @"正在检查插件更新…" : nil;
    [self changed];
    [self fetchRelease:YES manual:manual];
}

- (void)fetchRelease:(BOOL)useManifest manual:(BOOL)manual {
    NSURL *url = [NSURL URLWithString:useManifest ? ReleaseManifestURL : LegacyReleaseURL];
    NSURLRequest *request = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *networkError) {
        NSInteger code = [(NSHTTPURLResponse *)response statusCode];
        // Older formal releases predate the manifest.
        if (useManifest && !networkError && code == 404) {
            [self fetchRelease:NO manual:manual];
            return;
        }
        NSError *error = networkError;
        LCSVPluginRelease *release = nil;
        if (!error && code == 200) {
            id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&error] : nil;
            if (!error) release = [LCSVPluginRelease newerRelease:json current:@LCSV_PLUGIN_VERSION error:&error];
        } else if (!error && code != 404) {
            NSString *endpoint = useManifest ? @"GitHub 更新清单" : @"GitHub 发布接口";
            error = LCSVError([NSString stringWithFormat:@"%@返回 HTTP %ld。", endpoint, (long)code]);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy = NO;
            if (!error) self.availableRelease = release;
            self.status = nil;
            if (manual && (error || !release))
                self.status = error.localizedDescription ?: (code == 404 ? @"尚无正式发布的插件版本。" : @"当前插件已是最新版。");
            [self changed];
        });
    }] resume];
}

- (void)install:(LCSVPluginRelease *)release {
    if (!release || self.availableRelease != release || self.busy || self.needsRestart) return;
    self.busy = YES;
    self.status = @"正在下载并签名…";
    [self changed];
    void (^finish)(NSError *) = ^(NSError *error) {
        self.busy = NO;
        self.needsRestart = !error;
        self.status = error.localizedDescription ?: [NSString stringWithFormat:@"%@ 已安装，完全退出并重启 LiveContainer 后生效。", release.tag];
        [self changed];
    };
    [[NSURLSession.sharedSession downloadTaskWithURL:release.url completionHandler:^(NSURL *file, NSURLResponse *response, NSError *error) {
        if (error || !file || [(NSHTTPURLResponse *)response statusCode] != 200) {
            dispatch_async(dispatch_get_main_queue(), ^{ finish(error ?: LCSVError(@"下载失败，请稍后重试。")); });
            return;
        }
        LCSVInstallPlugin(file, release, finish);
    }] resume];
}
@end
