#import "PluginUpdater.h"
#import "AppUpdater.h"
#import "Catalog.h"
#import "PluginFile.h"
#import <UIKit/UIKit.h>

NSNotificationName const LCSVPluginUpdateChanged = @"LCSourceView.PluginUpdateChanged";
static NSString *const DisableChecks = @"LCSourceView.DisablePluginUpdateChecks";
static NSString *const SubscriptionKey = @"LCSourceView.DylibSubscriptions";
static NSString *const AdditionalScopeKey = @"LCSourceView.IncludeAdditionalTweakDirectories";

typedef void (^LCSVReleasePayload)(id json, NSString *gridTag, NSString *checksums, NSError *error);
typedef void (^LCSVHTTPResult)(NSData *data, NSHTTPURLResponse *response, NSError *error);

@interface LCSVRepositoryCheck : NSObject
@property(nonatomic,strong) id json;
@property(nonatomic,copy) NSString *gridTag, *checksums;
@property(nonatomic,strong) NSError *error;
- (LCSVPluginRelease *)releaseForTweak:(LCSVInstalledTweak *)tweak repository:(NSString *)repo
                              strict:(BOOL)strict error:(NSError **)error;
@end

@implementation LCSVRepositoryCheck
- (LCSVPluginRelease *)releaseForTweak:(LCSVInstalledTweak *)tweak repository:(NSString *)repo
                              strict:(BOOL)strict error:(NSError **)error {
    if (self.error) {
        if (error) *error = self.error;
        return nil;
    }
    if (self.gridTag) {
        if (strict && ![tweak.assetStems containsObject:@"LCGridLayout"]) return nil;
        return [LCSVPluginRelease gridRelease:self.gridTag current:nil checksums:self.checksums error:error];
    }
    if (strict) return [LCSVPluginRelease matchingRelease:self.json repository:repo assetStems:tweak.assetStems];
    return [LCSVPluginRelease newerRelease:self.json current:nil repository:repo assetStems:tweak.assetStems error:error];
}
@end

@interface LCSVPluginUpdater ()
@property(nonatomic,copy) NSArray<LCSVInstalledTweak *> *tweaks;
@property(nonatomic,copy) NSString *status;
@property(nonatomic,copy) NSDictionary<NSString *, NSString *> *subscriptionStatus;
@property(nonatomic) BOOL busy, installing, subscriptionCheckPending, inventoryRefreshPending;
@property(nonatomic,strong) NSDate *lastCheck;
@property(nonatomic,strong) NSMutableSet<NSString *> *pending;
@property(nonatomic,copy) NSDictionary<NSString *, LCSVRepositoryCheck *> *releaseResults;
@end

@implementation LCSVPluginUpdater
+ (instancetype)shared {
    static LCSVPluginUpdater *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [self new]; instance.pending = [NSMutableSet new]; });
    return instance;
}
- (NSArray<NSString *> *)subscriptions {
    return [NSUserDefaults.standardUserDefaults stringArrayForKey:SubscriptionKey] ?: @[];
}
- (BOOL)addSubscription:(NSString *)input {
    NSString *repo = LCSVPluginRepositoryFromInput(input);
    if (!repo) return NO;
    NSMutableArray *repos = [self.subscriptions mutableCopy];
    for (NSString *saved in repos) if ([saved caseInsensitiveCompare:repo] == NSOrderedSame) return YES;
    [repos addObject:repo];
    [NSUserDefaults.standardUserDefaults setObject:repos forKey:SubscriptionKey];
    [self subscriptionsChanged];
    return YES;
}
- (void)removeSubscription:(NSString *)repository {
    NSMutableArray *repos = [self.subscriptions mutableCopy];
    [repos removeObject:repository];
    [NSUserDefaults.standardUserDefaults setObject:repos forKey:SubscriptionKey];
    [self subscriptionsChanged];
}
- (void)subscriptionsChanged {
    if (self.busy) {
        self.subscriptionCheckPending = YES;
        [self changed];
    } else [self checkManually:YES];
}
- (void)runPendingChecks {
    if (self.subscriptionCheckPending) {
        self.subscriptionCheckPending = NO;
        self.inventoryRefreshPending = NO;
        [self checkManually:YES];
    } else if (self.inventoryRefreshPending) {
        self.inventoryRefreshPending = NO;
        [self scanInstalled];
    }
}
- (void)startAutomaticChecks {
    for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification, UISceneDidActivateNotification])
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(becameActive:) name:name object:nil];
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:15 * 60 repeats:YES block:^(NSTimer *sender) {
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) [self checkManually:NO];
    }];
    timer.tolerance = 60;
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) [self checkManually:NO];
}
- (void)becameActive:(NSNotification *)notification { [self checkManually:NO]; }
- (BOOL)automaticallyChecks { return ![NSUserDefaults.standardUserDefaults boolForKey:DisableChecks]; }
- (void)setAutomaticallyChecks:(BOOL)enabled {
    [NSUserDefaults.standardUserDefaults setBool:!enabled forKey:DisableChecks];
    [self changed];
    if (enabled) [self checkManually:NO];
}
- (BOOL)includesAdditionalTweaks { return [NSUserDefaults.standardUserDefaults boolForKey:AdditionalScopeKey]; }
- (void)setIncludesAdditionalTweaks:(BOOL)enabled {
    if (self.busy || enabled == self.includesAdditionalTweaks) return;
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:AdditionalScopeKey];
    if (!enabled) {
        NSIndexSet *root = [self.tweaks indexesOfObjectsPassingTest:^BOOL(LCSVInstalledTweak *tweak, NSUInteger index, BOOL *stop) {
            return tweak.nativeRoot;
        }];
        self.tweaks = root ? [self.tweaks objectsAtIndexes:root] : nil;
    }
    if (self.automaticallyChecks) [self checkManually:YES];
    else [self scanInstalled];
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
    if (!manual && (self.busy || !self.automaticallyChecks ||
                    (self.lastCheck && self.lastCheck.timeIntervalSinceNow > -6 * 3600))) {
        [self scanInstalled];
        return;
    }
    if (self.busy) return;
    self.lastCheck = NSDate.date;
    [self scanCheckingReleases:YES manual:manual];
}
- (void)refreshRemovedTweaks {
    if ([self pruneMissingTweaks]) [self scanInstalled];
}
- (BOOL)pruneMissingTweaks {
    NSIndexSet *removed = [self.tweaks indexesOfObjectsPassingTest:^BOOL(LCSVInstalledTweak *tweak, NSUInteger index, BOOL *stop) {
        return LCSVPluginFileWasRemoved(tweak.url);
    }];
    if (!removed.count) return NO;
    NSMutableArray *remaining = [self.tweaks mutableCopy];
    for (LCSVInstalledTweak *tweak in [remaining objectsAtIndexes:removed]) [self.pending removeObject:tweak.key];
    [remaining removeObjectsAtIndexes:removed];
    self.tweaks = remaining;
    if (!self.busy) self.status = nil;
    [self changed];
    return YES;
}
- (void)scanInstalled {
    [self pruneMissingTweaks];
    if (self.busy) { self.inventoryRefreshPending = YES; return; }
    [self scanCheckingReleases:NO manual:NO];
}
- (void)scanCheckingReleases:(BOOL)checkReleases manual:(BOOL)manual {
    BOOL includeAdditional = self.includesAdditionalTweaks;
    self.busy = YES;
    self.status = @"正在扫描已安装 dylib…";
    [self changed];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSArray<LCSVInstalledTweak *> *installed = LCSVInstalledTweaks(includeAdditional);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.tweaks = installed;
            NSMutableDictionary<NSString *, NSString *> *uniqueRepos = [NSMutableDictionary new];
            if (checkReleases)
                for (NSString *repo in self.subscriptions) uniqueRepos[repo.lowercaseString] = repo;
            for (LCSVInstalledTweak *tweak in installed) {
                if (tweak.hostManaged) {
                    tweak.status = @"由 LiveContainer 管理";
                    continue;
                }
                tweak.pendingRestart |= [self.pending containsObject:tweak.key];
                if (tweak.pendingRestart) tweak.status = @"重启 LiveContainer 后生效";
                else if (!checkReleases) tweak.status = tweak.repository.length ? @"尚未检查更新" : @"未关联仓库";
                else {
                    tweak.status = @"等待检查";
                    if (tweak.repository.length) uniqueRepos[tweak.repository.lowercaseString] = tweak.repository;
                }
            }
            if (!checkReleases) {
                [self finishChecks:self.releaseResults manual:NO checkReleases:NO];
                return;
            }
            NSArray<NSString *> *repos = [uniqueRepos.allValues sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
            [self checkRepositories:repos index:0 results:[NSMutableDictionary new] manual:manual];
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
        } else if (!manifest && [repo caseInsensitiveCompare:LCSVGridRepository] == NSOrderedSame && (code == 403 || code == 429)) {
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

- (void)checkRepositories:(NSArray<NSString *> *)repos index:(NSUInteger)index
                   results:(NSMutableDictionary<NSString *, LCSVRepositoryCheck *> *)results
                    manual:(BOOL)manual {
    if (index == repos.count) {
        self.releaseResults = results;
        [self finishChecks:results manual:manual checkReleases:YES];
        return;
    }
    NSString *repo = repos[index];
    self.status = [NSString stringWithFormat:@"正在检查 %@…", repo];
    [self changed];
    [self fetchRepository:repo manifest:[repo caseInsensitiveCompare:LCSVSelfRepository] == NSOrderedSame
               completion:^(id json, NSString *gridTag, NSString *checksums, NSError *error) {
        LCSVRepositoryCheck *result = [LCSVRepositoryCheck new];
        result.json = json;
        result.gridTag = gridTag;
        result.checksums = checksums;
        result.error = error;
        if (!error && !gridTag && ![LCSVPluginRelease formalTagFromJSON:json])
            result.error = LCSVError(@"无法识别正式 Release 版本。");
        results[repo.lowercaseString] = result;
        [self checkRepositories:repos index:index + 1 results:results manual:manual];
    }];
}
- (void)finishChecks:(NSDictionary<NSString *, LCSVRepositoryCheck *> *)results
               manual:(BOOL)manual checkReleases:(BOOL)checkReleases {
    NSArray<NSString *> *subscriptions = self.subscriptions;
    NSMutableDictionary<NSString *, NSNumber *> *matched = [NSMutableDictionary new];
    BOOL failed = NO;
    if (results) for (LCSVInstalledTweak *tweak in self.tweaks) {
        if (tweak.hostManaged) continue;
        LCSVPluginRelease *release = nil;
        NSError *problem = nil;
        NSComparisonResult order = NSOrderedSame;
        BOOL current = NO;
        if (tweak.repository.length) {
            LCSVRepositoryCheck *result = results[tweak.repository.lowercaseString];
            NSString *tag = result.gridTag ?: [LCSVPluginRelease formalTagFromJSON:result.json];
            current = tweak.installName && LCSVPluginCompareVersions(tweak.repository, tag, tweak.localVersion, &order) &&
                order != NSOrderedDescending;
            if (!current) release = [result releaseForTweak:tweak repository:tweak.repository strict:NO error:&problem];
        } else {
            NSString *match = nil;
            for (NSString *repo in subscriptions) {
                LCSVPluginRelease *candidate = [results[repo.lowercaseString] releaseForTweak:tweak repository:repo strict:YES error:NULL];
                if (!candidate) continue;
                if (match) {
                    problem = LCSVError(@"多个订阅都匹配，请点按指定此模块的仓库。");
                    break;
                }
                match = repo;
                release = candidate;
            }
            if (match && !problem) tweak.repository = match;
        }
        if (tweak.repository.length) {
            NSString *key = tweak.repository.lowercaseString;
            matched[key] = @(matched[key].unsignedIntegerValue + 1);
        }
        if (tweak.pendingRestart) continue;
        if (problem) { tweak.status = problem.localizedDescription; failed = YES; }
        else if (current) tweak.status = order == NSOrderedAscending ? @"本地版本比 Release 新" : @"已是最新版";
        else if (!release) tweak.status = tweak.repository.length ? @"尚未检查更新" : @"未匹配订阅，点按可绑定仓库";
        else if (!tweak.installName) tweak.status = [NSString stringWithFormat:@"Release %@ 已匹配 · 本地 dylib 无法校验", release.tag];
        else if (!LCSVPluginCompareVersions(tweak.repository, release.tag, tweak.localVersion, &order))
            tweak.status = [NSString stringWithFormat:@"Release %@ 已匹配 · 点按填写本地版本", release.tag];
        else if (order == NSOrderedDescending) {
            tweak.availableRelease = release;
            tweak.status = [NSString stringWithFormat:@"可更新至 %@", release.tag];
        } else tweak.status = order == NSOrderedAscending ? @"本地版本比 Release 新" : @"已是最新版";
    }

    NSMutableDictionary *status = [NSMutableDictionary new];
    for (NSString *repo in subscriptions) {
        LCSVRepositoryCheck *result = results[repo.lowercaseString];
        NSString *tag = result.gridTag ?: [LCSVPluginRelease formalTagFromJSON:result.json];
        NSUInteger count = matched[repo.lowercaseString].unsignedIntegerValue;
        if (result.error) { status[repo] = result.error.localizedDescription; failed = YES; }
        else if (tag) status[repo] = count ?
            [NSString stringWithFormat:@"最新 %@ · %@ %lu 份", tag,
             self.includesAdditionalTweaks ? @"扫描范围内" : @"本地全局", (unsigned long)count] :
            [NSString stringWithFormat:@"最新 %@ · 未匹配本机 dylib", tag];
        else status[repo] = @"尚未检查";
    }
    self.subscriptionStatus = status;
    self.busy = NO;
    if (checkReleases && failed) self.lastCheck = [NSDate dateWithTimeIntervalSinceNow:-(6 * 3600 - 15 * 60)];
    NSUInteger count = self.availableUpdates.count;
    self.status = manual || count || failed ?
        [NSString stringWithFormat:@"%lu 个模块可更新%@", (unsigned long)count, failed ? @"，部分检查失败" : @""] : nil;
    [self changed];
    [self runPendingChecks];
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
        [self runPendingChecks];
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
