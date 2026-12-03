#import "AppUpdater.h"
#import "AppUpdateFiles.h"
#import "UpdateIPA.h"
#import "PluginUpdater.h"

NSNotificationName const LCSVAppUpdateChanged = @"LCSourceView.appUpdateChanged";

@interface NSObject (LCSVHostAppUpdate)
+ (NSString *)appUrlScheme;
+ (NSString *)appGroupID;
- (instancetype)initWithBundlePath:(NSString *)path;
- (void)setDoUseLCBundleId:(bool)value;
- (void)patchExecAndSignIfNeedWithCompletionHandler:(void (^)(bool, NSString *))completion
                                    progressHandler:(void (^)(NSProgress *))progress forceSign:(BOOL)force;
@end

static BOOL PrimaryHost(void) {
    Class utils = NSClassFromString(@"LCUtils");
    return [utils respondsToSelector:@selector(appUrlScheme)] && [[[utils appUrlScheme] lowercaseString] isEqual:@"livecontainer"];
}

static NSString *const SignTimeout = @"LCSourceView.SignTimeout";

static NSError *SignUpdate(NSURL *ready, BOOL useHostID) {
    Class model = NSClassFromString(@"LCAppInfo");
    if (![model instancesRespondToSelector:@selector(initWithBundlePath:)] ||
        ![model instancesRespondToSelector:@selector(patchExecAndSignIfNeedWithCompletionHandler:progressHandler:forceSign:)] ||
        ![model instancesRespondToSelector:@selector(setDoUseLCBundleId:)])
        return LCSVError(@"当前宿主缺少应用更新接口。");
    NSObject *hostApp = [[model alloc] initWithBundlePath:ready.path];
    if (!hostApp) return LCSVError(@"宿主无法读取新版应用。");

    dispatch_semaphore_t signedApp = dispatch_semaphore_create(0);
    __block BOOL success = NO;
    __block NSString *reason = nil;
    [hostApp patchExecAndSignIfNeedWithCompletionHandler:^(bool ok, NSString *message) {
        success = ok;
        reason = [message copy];
        dispatch_semaphore_signal(signedApp);
    } progressHandler:^(NSProgress *progress) {} forceSign:NO];
    if (dispatch_semaphore_wait(signedApp, dispatch_time(DISPATCH_TIME_NOW, 15 * 60 * NSEC_PER_SEC)) != 0)
        return [NSError errorWithDomain:SignTimeout code:1 userInfo:@{NSLocalizedDescriptionKey:@"宿主签名超时，请重启后重试。"}];
    if (!success) return LCSVError(reason ?: @"宿主处理 IPA 失败。");
    if (useHostID) [hostApp setDoUseLCBundleId:true];
    return nil;
}

static NSError *PrepareCopy(NSURL *source, LCSVApp *app, LCSVInstalledVersion *target) {
    NSURL *destination = target.bundleURL;
    NSDictionary *original = LCSVTargetSnapshot(destination);
    NSDictionary *info = original[@"info"], *settings = LCSVUpdateSettings(original);
    NSString *identifier = original[@"settings"][@"LCOrignalBundleIdentifier"] ?: info[@"LCOrignalBundleIdentifier"] ?:
                           info[@"LCBundleIdentifier"] ?: info[@"CFBundleIdentifier"];
    if (![identifier isEqual:app.bundleID] || [settings[@"isHidden"] boolValue] ||
        ![[info[@"CFBundleShortVersionString"] description] isEqual:target.version] ||
        ![([info[@"CFBundleVersion"] description] ?: @"") isEqual:target.build])
        return LCSVError(@"原安装已变更，请刷新后重试。");

    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *root = LCSVUpdateWorkspace(destination.URLByDeletingLastPathComponent);
    NSURL *work = [root URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSURL *ready = [work URLByAppendingPathComponent:@"Replacement.app"];
    NSError *error = nil;
    if (![files createDirectoryAtURL:work withIntermediateDirectories:YES attributes:nil error:&error]) return error;
    if ([files copyItemAtURL:source toURL:ready error:&error]) {
        NSMutableDictionary *preferences = settings.mutableCopy;
        BOOL useHostID = [preferences[@"doUseLCBundleId"] boolValue];
        [preferences removeObjectForKey:@"doUseLCBundleId"];
        preferences[@"installationDate"] = NSDate.date;
        Class shared = NSClassFromString(@"LCSharedUtils");
        NSString *suite = [shared respondsToSelector:@selector(appGroupID)] ? [shared appGroupID] : nil;
        NSUserDefaults *defaults = suite ? [[NSUserDefaults alloc] initWithSuiteName:suite] : NSUserDefaults.standardUserDefaults;
        if ([defaults boolForKey:@"LCDontSignApp"]) preferences[@"dontSign"] = @YES;
        NSURL *settingsURL = [ready URLByAppendingPathComponent:@"LCAppInfo.plist"];
        if (!LCSVWriteUpdatePlist(preferences, settingsURL, &error)) {
            [files removeItemAtURL:work error:nil];
            return error;
        }
        error = SignUpdate(ready, useHostID);
        NSDictionary *replacement = !error ? LCSVTargetSnapshot(ready) : nil;
        if (!error && (!replacement || ![LCSVTargetSnapshot(destination) isEqual:original]))
            error = LCSVError(@"准备期间应用已变更，请刷新后重试。");
        if (!error) {
            NSDictionary *receipt = @{@"original": original, @"replacement": replacement};
            LCSVWriteUpdatePlist(receipt, [work URLByAppendingPathComponent:@"Ready.plist"], &error);
        }
    }
    // A timed-out signer may still own the staging files. Startup removes unfinished work.
    if (error && ![error.domain isEqual:SignTimeout]) [files removeItemAtURL:work error:nil];
    return error;
}

// Called on the serial update worker. URLSession owns its temporary file until its callback returns.
static NSURL *FetchIPA(NSURL *url, NSURL *temp, NSError **error) {
    if (url.isFileURL) return url;
    NSURL *ipa = [temp URLByAppendingPathComponent:@"download.ipa"];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSError *problem = nil;
    [[NSURLSession.sharedSession downloadTaskWithURL:url completionHandler:^(NSURL *file, NSURLResponse *response, NSError *networkError) {
        problem = networkError;
        NSInteger code = [(NSHTTPURLResponse *)response statusCode];
        if (!problem && (code < 200 || code >= 300)) problem = LCSVError([NSString stringWithFormat:@"HTTP %ld", (long)code]);
        if (!problem && !file) problem = LCSVError(@"下载未返回 IPA。");
        if (!problem && ![NSFileManager.defaultManager moveItemAtURL:file toURL:ipa error:&problem])
            problem = problem ?: LCSVError(@"无法保存 IPA。");
        dispatch_semaphore_signal(done);
    }] resume];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    *error = problem;
    return problem ? nil : ipa;
}

@interface LCSVAppUpdater ()
@property(nonatomic) BOOL busy, signerUnavailable;
@property(nonatomic,copy) NSString *status;
@property(nonatomic,strong) NSMutableSet<NSURL *> *prepared;
@property(nonatomic,strong) NSMutableSet<NSArray *> *automaticAttempts;
@end

@implementation LCSVAppUpdater
+ (instancetype)shared {
    static LCSVAppUpdater *updater;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        updater = [self new];
        updater.prepared = [NSMutableSet new];
        updater.automaticAttempts = [NSMutableSet new];
    });
    return updater;
}
+ (void)activateAtHostStartup {
    if (!PrimaryHost()) return;
    NSFileManager *files = NSFileManager.defaultManager;
    NSMutableArray *failed = [NSMutableArray new];
    NSUInteger updated = 0;
    for (NSURL *dir in LCSVInstalledDirectories()) {
        NSURL *root = LCSVUpdateWorkspace(dir);
        for (NSURL *work in [files contentsOfDirectoryAtURL:root includingPropertiesForKeys:nil options:0 error:nil]) {
            if (![[NSUUID alloc] initWithUUIDString:work.lastPathComponent]) continue;
            NSDictionary *receipt = LCSVReadUpdatePlist([work URLByAppendingPathComponent:@"Ready.plist"]);
            if (receipt) {
                if (LCSVActivateUpdate(work, dir, receipt)) updated++;
                else {
                    NSDictionary *original = receipt[@"original"];
                    id name = [original isKindOfClass:NSDictionary.class] ? original[@"name"] : nil;
                    [failed addObject:[name isKindOfClass:NSString.class] ? name : @"未知应用"];
                }
            }
            // Deleting a replaced IPA can be expensive. Keep it off the host's startup thread.
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [files removeItemAtURL:work error:nil]; });
        }
    }
    if (updated || failed.count) {
        NSString *details = failed.count ? [@"。请重新更新：" stringByAppendingString:[failed componentsJoinedByString:@"、"]] : @"";
        LCSVAppUpdater.shared.status = [NSString stringWithFormat:@"已覆盖 %lu 个安装%@", (unsigned long)updated, details];
    }
}
- (BOOL)automaticallyUpdates { return [NSUserDefaults.standardUserDefaults boolForKey:@"LCSourceView.autoUpdateApps"]; }
- (void)setAutomaticallyUpdates:(BOOL)value {
    [NSUserDefaults.standardUserDefaults setBool:value forKey:@"LCSourceView.autoUpdateApps"];
    [self.automaticAttempts removeAllObjects];
}
- (NSArray<LCSVInstalledVersion *> *)targets:(LCSVApp *)app {
    NSMutableArray *targets = [NSMutableArray new];
    for (LCSVInstalledVersion *target in LCSVStore.shared.installed[app.bundleID]) {
        if (![self.prepared containsObject:target.bundleURL] && [app isUpdateForVersion:target.version build:target.build])
            [targets addObject:target];
    }
    return targets;
}
- (BOOL)canPrepareUpdate:(LCSVApp *)app { return [self targets:app].count > 0; }
- (NSArray<LCSVApp *> *)availableUpdates:(NSArray<LCSVApp *> *)apps {
    NSMutableArray *result = [NSMutableArray new];
    for (LCSVApp *app in LCSVPreferredUpdates(apps, LCSVStore.shared.installed))
        if ([self targets:app].count) [result addObject:app];
    return result;
}
- (void)announce {
    [NSNotificationCenter.defaultCenter postNotificationName:LCSVAppUpdateChanged object:self];
}
- (void)start:(NSArray<LCSVApp *> *)apps automatic:(BOOL)automatic {
    if (self.busy || self.signerUnavailable || !apps.count) return;
    if (LCSVPluginUpdater.shared.installing) {
        if (!automatic) { self.status = @"模块更新进行中，完成后可更新 App。"; [self announce]; }
        return;
    }
    if (!PrimaryHost()) {
        if (!automatic) { self.status = @"请在主 LiveContainer 中更新应用。"; [self announce]; }
        return;
    }
    NSMutableArray<LCSVApp *> *queue = [NSMutableArray new];
    NSMutableDictionary *copies = [NSMutableDictionary new];
    for (LCSVApp *app in [self availableUpdates:apps]) {
        NSArray *targets = [self targets:app];
        NSArray *key = @[app.bundleID, app.version, app.build ?: @"", app.download, targets];
        if (automatic && [self.automaticAttempts containsObject:key]) continue;
        [self.automaticAttempts addObject:key];
        [queue addObject:app];
        copies[app.bundleID] = targets;
    }
    if (!queue.count) return;
    self.busy = YES;
    self.status = @"正在准备应用更新…";
    [self announce];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSMutableArray *failures = [NSMutableArray new];
        NSUInteger index = 0;
        BOOL signerTimedOut = NO;
        for (LCSVApp *app in queue) { @autoreleasepool {
            NSString *progress = [NSString stringWithFormat:@"正在更新 %lu/%lu · %@", (unsigned long)++index, (unsigned long)queue.count, app.name];
            dispatch_async(dispatch_get_main_queue(), ^{ self.status = progress; [self announce]; });
            NSFileManager *files = NSFileManager.defaultManager;
            NSURL *temp = [files.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
            NSError *error = nil;
            NSURL *source = nil;
            if ([files createDirectoryAtURL:temp withIntermediateDirectories:NO attributes:nil error:&error]) {
                NSURL *ipa = FetchIPA(app.download, temp, &error);
                if (ipa) source = LCSVExtractUpdate(ipa, temp, app, &error);
            }
            if (!source) [failures addObject:[NSString stringWithFormat:@"%@：%@", app.name, error.localizedDescription ?: @"无法读取 IPA"]];
            else for (LCSVInstalledVersion *target in copies[app.bundleID]) {
                error = PrepareCopy(source, app, target);
                if (error) [failures addObject:[NSString stringWithFormat:@"%@：%@", target.bundleURL.lastPathComponent, error.localizedDescription]];
                else {
                    dispatch_async(dispatch_get_main_queue(), ^{ [self.prepared addObject:target.bundleURL]; });
                }
                if ([error.domain isEqual:SignTimeout]) { signerTimedOut = YES; break; }
            }
            [files removeItemAtURL:temp error:nil];
            if (signerTimedOut) break;
        }}
        dispatch_async(dispatch_get_main_queue(), ^{
            NSMutableArray *lines = [NSMutableArray new];
            if (self.prepared.count) [lines addObject:[NSString stringWithFormat:@"%lu 个安装已就绪，重启 LiveContainer 后覆盖。", (unsigned long)self.prepared.count]];
            [lines addObjectsFromArray:failures];
            self.signerUnavailable = signerTimedOut;
            self.busy = NO;
            self.status = [lines componentsJoinedByString:@"\n"];
            [self announce];
        });
    });
}
@end
