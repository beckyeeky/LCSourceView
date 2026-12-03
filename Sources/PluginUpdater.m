#import "PluginUpdater.h"
#import "AppUpdater.h"
#import "Catalog.h"

NSNotificationName const LCSVPluginUpdateChanged = @"LCSourceView.PluginUpdateChanged";
static NSString *const DisableChecks = @"LCSourceView.DisablePluginUpdateChecks";

typedef void (^LCSVReleasePayload)(id json, NSString *gridTag, NSString *checksums, NSError *error);
typedef void (^LCSVHTTPResult)(NSData *data, NSHTTPURLResponse *response, NSError *error);

@interface LCSVPluginUpdater ()
@property(nonatomic,copy) NSArray<LCSVInstalledTweak *> *tweaks;
@property(nonatomic,copy) NSString *status;
@property(nonatomic) BOOL busy, installing;
@property(nonatomic,strong) NSDate *lastCheck;
@property(nonatomic,strong) NSMutableSet<NSString *> *pending;
@end

@implementation LCSVPluginUpdater
+ (instancetype)shared {
    static LCSVPluginUpdater *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [self new]; instance.pending = [NSMutableSet new]; });
    return instance;
}
- (BOOL)automaticallyChecks { return ![NSUserDefaults.standardUserDefaults boolForKey:DisableChecks]; }
- (void)setAutomaticallyChecks:(BOOL)enabled {
    [NSUserDefaults.standardUserDefaults setBool:!enabled forKey:DisableChecks];
    [self changed];
    if (enabled) [self checkManually:NO];
}
- (NSArray<LCSVInstalledTweak *> *)availableUpdates {
    return [self.tweaks filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(LCSVInstalledTweak *tweak, NSDictionary *bindings) {
        return tweak.availableRelease && !tweak.pendingRestart;
    }]] ?: @[];
}
- (void)changed {
    [NSNotificationCenter.defaultCenter postNotificationName:LCSVPluginUpdateChanged object:self];
}
- (void)checkManually:(BOOL)manual {
    if (self.busy) return;
    if (!manual && (!self.automaticallyChecks || (self.lastCheck && self.lastCheck.timeIntervalSinceNow > -6 * 3600))) return;
    self.lastCheck = NSDate.date;
    [self scanCheckingReleases:YES manual:manual];
}
- (void)scanInstalled {
    if (!self.busy && !self.tweaks) [self scanCheckingReleases:NO manual:NO];
}
- (void)scanCheckingReleases:(BOOL)checkReleases manual:(BOOL)manual {
    self.busy = YES;
    self.status = @"正在扫描已安装 dylib…";
    [self changed];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSArray<LCSVInstalledTweak *> *installed = LCSVInstalledTweaks();
        dispatch_async(dispatch_get_main_queue(), ^{
            self.tweaks = installed;
            NSMutableArray *repos = [NSMutableArray new];
            for (LCSVInstalledTweak *tweak in installed) {
                tweak.pendingRestart |= [self.pending containsObject:tweak.key];
                if (tweak.pendingRestart) tweak.status = @"重启 LiveContainer 后生效";
                else if (!tweak.repository.length) tweak.status = @"点按绑定 GitHub 仓库";
                else if (!checkReleases) tweak.status = @"尚未检查更新";
                else {
                    tweak.status = @"等待检查";
                    if (![repos containsObject:tweak.repository]) [repos addObject:tweak.repository];
                }
            }
            [self checkRepositories:repos index:0 failures:0 manual:manual];
        });
    });
}

- (void)get:(NSString *)url api:(BOOL)api completion:(LCSVHTTPResult)completion {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15];
    if (api) [request setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(data, (NSHTTPURLResponse *)response, error); });
    }] resume];
}
- (void)fetchGridChecksums:(LCSVReleasePayload)completion {
    [self get:[NSString stringWithFormat:@"https://github.com/%@/releases/latest", LCSVGridRepository]
           api:NO completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        NSString *prefix = [NSString stringWithFormat:@"/%@/releases/tag/", LCSVGridRepository];
        NSString *path = response.URL.path;
        if (error || response.statusCode != 200 || ![response.URL.host isEqual:@"github.com"] || ![path hasPrefix:prefix]) {
            completion(nil, nil, nil, error ?: LCSVError(@"LCGridLayout 发布页不可用。"));
            return;
        }
        NSString *tag = [path substringFromIndex:prefix.length];
        NSComparisonResult unused;
        if (tag.length > 64 || !LCSVCompareVersions(tag, tag, &unused)) {
            completion(nil, nil, nil, LCSVError(@"无法识别 LCGridLayout 正式版本。"));
            return;
        }
        NSString *url = [NSString stringWithFormat:@"https://github.com/%@/releases/download/%@/SHA256SUMS.txt", LCSVGridRepository, tag];
        [self get:url api:NO completion:^(NSData *bytes, NSHTTPURLResponse *checksumsResponse, NSError *checksumsError) {
            NSString *checksums = bytes.length <= 65536 ? [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding] : nil;
            if (checksumsError || checksumsResponse.statusCode != 200 || !checksums.length) {
                completion(nil, nil, nil, checksumsError ?: LCSVError(@"LCGridLayout 发布的校验清单不可用。"));
            } else completion(nil, tag, checksums, nil);
        }];
    }];
}
- (void)fetchRepository:(NSString *)repo manifest:(BOOL)manifest completion:(LCSVReleasePayload)completion {
    NSString *url = manifest ?
        [NSString stringWithFormat:@"https://github.com/%@/releases/latest/download/LCSourceView-update.json", repo] :
        [NSString stringWithFormat:@"https://api.github.com/repos/%@/releases/latest", repo];
    [self get:url api:!manifest completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        NSInteger code = response.statusCode;
        if (manifest && !error && code == 404) {
            [self fetchRepository:repo manifest:NO completion:completion];
        } else if (!manifest && [repo isEqual:LCSVGridRepository] && (code == 403 || code == 429)) {
            [self fetchGridChecksums:completion];
        } else if (!error && code == 200 && data.length && data.length <= 1024 * 1024) {
            NSError *parseError = nil;
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&parseError];
            completion(json, nil, nil, parseError);
        } else {
            completion(nil, nil, nil, error ?: LCSVError(code == 404 ? @"没有可读取的正式 Release。" :
                [NSString stringWithFormat:@"GitHub 发布检查失败（HTTP %ld）。", (long)code]));
        }
    }];
}

- (void)checkRepositories:(NSArray<NSString *> *)repos index:(NSUInteger)index failures:(NSUInteger)failures manual:(BOOL)manual {
    if (index == repos.count) {
        self.busy = NO;
        if (failures) self.lastCheck = [NSDate dateWithTimeIntervalSinceNow:-(6 * 3600 - 15 * 60)];
        NSUInteger count = self.availableUpdates.count;
        self.status = manual || count || failures ?
            [NSString stringWithFormat:@"%lu 个模块可更新%@", (unsigned long)count, failures ? @"，部分检查失败" : @""] : nil;
        [self changed];
        return;
    }
    NSString *repo = repos[index];
    self.status = [NSString stringWithFormat:@"正在检查 %@…", repo];
    [self changed];
    [self fetchRepository:repo manifest:[repo isEqual:LCSVSelfRepository]
               completion:^(id json, NSString *gridTag, NSString *checksums, NSError *error) {
        NSUInteger failed = failures;
        for (LCSVInstalledTweak *tweak in self.tweaks) {
            if (tweak.pendingRestart || ![tweak.repository isEqual:repo]) continue;
            NSError *problem = error;
            LCSVPluginRelease *release = nil;
            if (!problem) {
                NSString *current = tweak.installName ? tweak.localVersion : nil;
                release = gridTag ? [LCSVPluginRelease gridRelease:gridTag current:current checksums:checksums error:&problem] :
                    [LCSVPluginRelease newerRelease:json current:current repository:repo assetStems:tweak.assetStems error:&problem];
            }
            if (problem) failed++;
            if (problem) tweak.status = problem.localizedDescription;
            else if (!tweak.installName) tweak.status = [NSString stringWithFormat:@"Release %@ 已匹配 · 本地 dylib 无法校验", release.tag];
            else if (!tweak.localVersion.length) tweak.status = [NSString stringWithFormat:@"Release %@ 已匹配 · 点按填写本地版本", release.tag];
            else {
                tweak.availableRelease = release;
                tweak.status = release ? [NSString stringWithFormat:@"可更新至 %@", release.tag] : @"已是最新版";
            }
        }
        [self checkRepositories:repos index:index + 1 failures:failed manual:manual];
    }];
}

- (void)install:(NSArray<LCSVInstalledTweak *> *)tweaks {
    if (self.busy) return;
    if (LCSVAppUpdater.shared.busy || LCSVAppUpdater.shared.signerUnavailable) {
        self.status = LCSVAppUpdater.shared.busy ? @"App 更新进行中，完成后可更新模块。" : @"请重启 LiveContainer 后再签名。";
        [self changed];
        return;
    }
    NSMutableOrderedSet *selected = [NSMutableOrderedSet new];
    NSArray *available = self.availableUpdates;
    for (LCSVInstalledTweak *tweak in tweaks) if ([available containsObject:tweak]) [selected addObject:tweak];
    if (!selected.count) return;
    self.busy = YES;
    self.installing = YES;
    [self installTweaks:selected.array index:0 successes:0];
}

- (void)installTweaks:(NSArray<LCSVInstalledTweak *> *)tweaks index:(NSUInteger)index successes:(NSUInteger)successes {
    if (index == tweaks.count) {
        self.busy = NO;
        self.installing = NO;
        self.status = [NSString stringWithFormat:@"已更新 %lu 个，失败 %lu 个%@",
                       (unsigned long)successes, (unsigned long)(index - successes),
                       successes ? @"。重启 LiveContainer 后生效。" : @"。"];
        [self changed];
        return;
    }
    LCSVInstalledTweak *tweak = tweaks[index];
    LCSVPluginRelease *release = tweak.availableRelease;
    self.status = [NSString stringWithFormat:@"正在下载并签名 %@（%lu/%lu）…", tweak.url.lastPathComponent,
                   (unsigned long)index + 1, (unsigned long)tweaks.count];
    [self changed];
    void (^finish)(NSError *) = ^(NSError *error) {
        if (!error) {
            [self.pending addObject:tweak.key];
            tweak.localVersion = release.tag;
            tweak.availableRelease = nil;
            tweak.pendingRestart = YES;
        }
        tweak.status = error.localizedDescription ?: @"重启 LiveContainer 后生效";
        [self installTweaks:tweaks index:index + 1 successes:successes + (error ? 0 : 1)];
    };
    [[NSURLSession.sharedSession downloadTaskWithURL:release.url completionHandler:^(NSURL *file, NSURLResponse *response, NSError *error) {
        NSInteger code = [(NSHTTPURLResponse *)response statusCode];
        if (error || !file || code != 200) {
            dispatch_async(dispatch_get_main_queue(), ^{ finish(error ?: LCSVError([NSString stringWithFormat:@"下载失败（HTTP %ld）。", (long)code])); });
            return;
        }
        LCSVInstallPlugin(file, tweak, release, finish);
    }] resume];
}
@end
