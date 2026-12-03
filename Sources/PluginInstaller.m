#import "PluginInstaller.h"
#import "Catalog.h"
#import "PluginFile.h"
#import <dlfcn.h>
#import <sys/fcntl.h>
#import <sys/stat.h>
#import <unistd.h>

@interface NSObject (LCSVNativeSigner)
+ (NSProgress *)signFilesWithZSignWithURLs:(NSArray<NSURL *> *)urls completionHandler:(void (^)(BOOL, NSError *))handler;
+ (NSData *)certificateData;
+ (NSString *)certificatePassword;
+ (NSURL *)appGroupPath;
@end

@implementation LCSVInstalledTweak
@end

static NSString *const SourcesKey = @"LCSourceView.TweakSources";
static NSString *const ReceiptsKey = @"LCSourceView.TweakVersions";
static NSString *loadedPlugin;
static struct stat loadedFile;

static NSDictionary<NSString *, NSURL *> *TweakRoots(void) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *documents = [files URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    Class shared = NSClassFromString(@"LCSharedUtils");
    NSURL *group = [shared respondsToSelector:@selector(appGroupPath)] ? [shared appGroupPath] : nil;
    NSMutableDictionary *roots = [NSMutableDictionary new];
    if (documents) roots[@"本地"] = [documents URLByAppendingPathComponent:@"Tweaks"];
    if (group) roots[@"共享"] = [group URLByAppendingPathComponent:@"LiveContainer/Tweaks"];
    return roots;
}

static NSArray *FileIdentity(const struct stat *file) {
    return @[@(file->st_dev), @(file->st_ino), @(file->st_size),
             @(file->st_mtimespec.tv_sec), @(file->st_mtimespec.tv_nsec)];
}

static BOOL SameTweakFile(LCSVInstalledTweak *tweak) {
    struct stat file;
    return [LCSVCanonicalTweakPath(tweak.url) isEqual:tweak.canonicalPath] &&
        lstat(tweak.url.fileSystemRepresentation, &file) == 0 && S_ISREG(file.st_mode) &&
        [FileIdentity(&file) isEqual:FileIdentity(&tweak->_file)];
}

static BOOL SignedPluginIsLoadable(NSURL *url) {
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];
    struct linkedit_data_command signature = {0};
    if (!LCSVDevicePlugin(data, NULL, NULL, &signature) || !signature.datasize) return NO;
    int fd = open(url.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return NO;
    fsignatures_t blob = {.fs_blob_start = (void *)(uintptr_t)signature.dataoff, .fs_blob_size = signature.datasize};
    char message[512] = {0};
    fchecklv_t validation = {.lv_error_message = message, .lv_error_message_size = sizeof(message)};
    BOOL valid = fcntl(fd, F_ADDFILESIGS_RETURN, &blob) == 0 && fcntl(fd, F_CHECK_LV, &validation) == 0;
    close(fd);
    return valid;
}

void LCSVRecordLoadedPlugin(void) {
    Dl_info image = {0};
    if (!dladdr((const void *)&LCSVRecordLoadedPlugin, &image) || !image.dli_fname) return;
    NSURL *url = [NSURL fileURLWithFileSystemRepresentation:image.dli_fname isDirectory:NO relativeToURL:nil];
    NSString *path = LCSVCanonicalTweakPath(url);
    if (path && lstat(path.fileSystemRepresentation, &loadedFile) == 0 && S_ISREG(loadedFile.st_mode)) loadedPlugin = path;
}

NSArray<LCSVInstalledTweak *> *LCSVInstalledTweaks(BOOL includeAdditional) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSDictionary *sources = [NSUserDefaults.standardUserDefaults dictionaryForKey:SourcesKey];
    NSDictionary *receipts = [NSUserDefaults.standardUserDefaults dictionaryForKey:ReceiptsKey];
    NSDictionary *roots = TweakRoots();
    NSMutableArray *tweaks = [NSMutableArray new];
    NSMutableSet *seen = [NSMutableSet new];
    for (NSString *location in @[@"本地", @"共享"]) {
        BOOL shared = [location isEqual:@"共享"];
        if (shared && !includeAdditional) continue;
        NSURL *root = roots[location];
        NSString *rootPath = root ? LCSVCanonicalTweakPath(root) : nil;
        if (!rootPath) continue;
        NSDirectoryEnumerationOptions options = NSDirectoryEnumerationSkipsHiddenFiles | NSDirectoryEnumerationSkipsPackageDescendants;
        if (!includeAdditional) options |= NSDirectoryEnumerationSkipsSubdirectoryDescendants;
        NSDirectoryEnumerator<NSURL *> *paths = [files enumeratorAtURL:root
                                          includingPropertiesForKeys:@[NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey]
                                                             options:options
                                                        errorHandler:nil];
        for (NSURL *url in paths) {
            NSNumber *symlink = nil;
            if (![url getResourceValue:&symlink forKey:NSURLIsSymbolicLinkKey error:NULL] || symlink.boolValue) {
                [paths skipDescendants];
                continue;
            }
            NSString *filename = url.lastPathComponent;
            if ([filename.pathExtension isEqual:@"disabled"]) filename = filename.stringByDeletingPathExtension;
            if (![filename.pathExtension isEqual:@"dylib"]) continue;
            NSString *canonicalPath = LCSVCanonicalTweakPath(url);
            NSString *relative = LCSVRelativeTweakPath(rootPath, canonicalPath);
            if (!relative || [seen containsObject:canonicalPath]) continue;
            struct stat file;
            if (lstat(url.fileSystemRepresentation, &file) != 0 || !S_ISREG(file.st_mode)) continue;

            LCSVInstalledTweak *tweak = [LCSVInstalledTweak new];
            tweak->_file = file;
            tweak.canonicalPath = canonicalPath;
            tweak.url = [NSURL fileURLWithPath:canonicalPath isDirectory:NO];
            tweak.location = [NSString stringWithFormat:@"%@/%@", location, relative];
            tweak.key = tweak.location;
            tweak.nativeRoot = LCSVIsNativeTweakPath(relative, shared);
            tweak.displayName = filename;
            tweak.hostManaged = [filename isEqual:@"TweakLoader.dylib"];
            if (tweak.hostManaged) {
                if (tweak.nativeRoot) [tweaks addObject:tweak];
                continue;
            }
            BOOL isLoaded = [canonicalPath isEqual:loadedPlugin];
            if (isLoaded && ![FileIdentity(&file) isEqual:FileIdentity(&loadedFile)]) tweak.pendingRestart = YES;
            NSDictionary *configured = sources[tweak.key], *receipt = receipts[tweak.key];
            NSString *imageVersion = nil, *installName = nil;
            NSData *data = (file.st_size > 0 && file.st_size <= (off_t)LCSVMaxPluginSize) ?
                [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL] : nil;
            if (!SameTweakFile(tweak)) continue;
            NSData *deviceImage = LCSVDevicePlugin(data, &installName, &imageVersion, NULL);
            if (deviceImage) tweak.installName = installName;
            else if (isLoaded && !tweak.pendingRestart) {
                // dyld already loaded this exact LCSourceView file. The new asset
                // still has to match our install name, digest and signing checks.
                tweak.installName = @"@rpath/LCSourceView.dylib";
            }
            NSString *stem = nil, *fileVersion = LCSVPluginFilenameVersion(filename, &stem);
            NSString *imageStem = nil, *namedImageVersion = LCSVPluginFilenameVersion(installName, &imageStem);
            BOOL selfModule = isLoaded || [imageStem isEqual:@"LCSourceView"] || [stem isEqual:@"LCSourceView"];
            BOOL grid = [imageStem isEqual:@"LCGridLayout"] || [stem isEqual:@"LCGridLayout"];
            tweak.builtIn = selfModule || grid;
            NSMutableOrderedSet<NSString *> *stems = [NSMutableOrderedSet new];
            if (selfModule || grid) [stems addObject:selfModule ? @"LCSourceView" : @"LCGridLayout"];
            else for (NSString *possible in @[configured[@"asset"] ?: @"", imageStem ?: @"", stem ?: @""])
                if (LCSVPluginStemIsValid(possible)) [stems addObject:possible];
            tweak.assetStems = stems.array;
            BOOL floating = [installName isEqual:@"@rpath/LCFloatingMenu.dylib"];
            tweak.repository = selfModule ? LCSVSelfRepository : (grid ? LCSVGridRepository :
                (configured[@"repo"] ?: (floating ? LCSVFloatingRepository : nil)));
            NSArray *identity = FileIdentity(&file);
            NSString *recorded = [receipt[@"file"] isEqual:identity] ? receipt[@"version"] : nil;
            NSString *manualVersion = [configured[@"file"] isEqual:identity] ? configured[@"version"] : nil;
            tweak.localVersion = recorded ?: manualVersion ?: (isLoaded && !tweak.pendingRestart ? @LCSV_PLUGIN_VERSION :
                (namedImageVersion ?: fileVersion ?: imageVersion));
            if (!tweak.localVersion && floating && [tweak.repository caseInsensitiveCompare:LCSVFloatingRepository] == NSOrderedSame)
                tweak.localVersion = LCSVFloatingMenuVersion(deviceImage);
            [seen addObject:canonicalPath];
            [tweaks addObject:tweak];
        }
    }
    return [tweaks sortedArrayUsingComparator:^NSComparisonResult(LCSVInstalledTweak *a, LCSVInstalledTweak *b) {
        return [a.location localizedStandardCompare:b.location];
    }];
}

BOOL LCSVConfigureTweak(LCSVInstalledTweak *tweak, NSString *repository, NSString *version) {
    NSComparisonResult unused;
    BOOL canChooseRepository = !tweak.builtIn;
    if (tweak.hostManaged || !SameTweakFile(tweak) || (repository.length && !LCSVPluginRepositoryIsValid(repository)) ||
        (version.length && !LCSVCompareVersions(version, version, &unused)) ||
        (!canChooseRepository && repository && ![repository isEqual:tweak.repository])) return NO;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *sources = [[defaults dictionaryForKey:SourcesKey] mutableCopy] ?: [NSMutableDictionary new];
    NSDictionary *existing = sources[tweak.key];
    NSArray *identity = FileIdentity(&tweak->_file);
    NSString *savedRepo = repository ?: existing[@"repo"];
    NSString *savedVersion = version ?: ([existing[@"file"] isEqual:identity] ? existing[@"version"] : nil);
    NSMutableDictionary *entry = [NSMutableDictionary new];
    if (savedRepo.length || (savedRepo && [tweak.installName isEqual:@"@rpath/LCFloatingMenu.dylib"])) entry[@"repo"] = savedRepo;
    if ([savedRepo isEqual:existing[@"repo"]] && existing[@"asset"]) entry[@"asset"] = existing[@"asset"];
    if (savedVersion.length) { entry[@"file"] = identity; entry[@"version"] = savedVersion; }
    if (entry.count) sources[tweak.key] = entry;
    else [sources removeObjectForKey:tweak.key];
    [defaults setObject:sources forKey:SourcesKey];
    return YES;
}

void LCSVInstallPlugin(NSURL *download, LCSVInstalledTweak *tweak, LCSVPluginRelease *release, void (^completion)(NSError *)) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSError *error = nil;
    NSNumber *size = nil;
    [download getResourceValue:&size forKey:NSURLFileSizeKey error:&error];
    NSData *bytes = size.unsignedIntegerValue <= LCSVMaxPluginSize && size.unsignedIntegerValue ?
        [NSData dataWithContentsOfURL:download options:NSDataReadingMappedIfSafe error:&error] : nil;
    NSData *image = LCSVVerifiedPluginDownload(bytes, release, tweak.installName);
    if (!image || !SameTweakFile(tweak)) {
        error = error ?: LCSVError(image ? @"模块文件已变化，请重新检查更新。" : @"新版未通过 dylib 身份或 SHA-256 校验。");
        dispatch_async(dispatch_get_main_queue(), ^{ completion(error); });
        return;
    }

    NSURL *stage = [[tweak.url URLByDeletingLastPathComponent] URLByAppendingPathComponent:
                    [NSString stringWithFormat:@".LCSourceView.%@.pending", NSUUID.UUID.UUIDString]];
    [image writeToURL:stage options:NSDataWritingWithoutOverwriting error:&error];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (error) { completion(error); return; }
        Class signer = NSClassFromString(@"LCUtils"), shared = NSClassFromString(@"LCSharedUtils");
        __block BOOL finished = NO;
        void (^finish)(BOOL, NSError *) = ^(BOOL signedOK, NSError *signError) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (finished) return;
                finished = YES;
                NSError *failure = signError;
                if (!failure && (!signedOK || !SignedPluginIsLoadable(stage)))
                    failure = LCSVError(@"LiveContainer 未能验证新版签名，请检查宿主证书。");
                if (!failure && (!SameTweakFile(tweak) || !LCSVCommitPluginFile(stage, tweak.url, &tweak->_file)))
                    failure = LCSVError(@"无法替换当前模块，请重新检查更新。");
                if (!failure) {
                    struct stat installed;
                    if (lstat(tweak.url.fileSystemRepresentation, &installed) == 0) {
                        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
                        NSMutableDictionary *receipts = [[defaults dictionaryForKey:ReceiptsKey] mutableCopy] ?: [NSMutableDictionary new];
                        receipts[tweak.key] = @{@"file":FileIdentity(&installed), @"version":release.tag};
                        [defaults setObject:receipts forKey:ReceiptsKey];
                    }
                }
                [files removeItemAtURL:stage error:NULL];
                completion(failure);
            });
        };
        if (![signer respondsToSelector:@selector(signFilesWithZSignWithURLs:completionHandler:)] ||
            ![signer respondsToSelector:@selector(certificateData)] || ![signer certificateData].length ||
            ![shared respondsToSelector:@selector(certificatePassword)] || ![shared certificatePassword]) {
            finish(NO, LCSVError(@"请先在 LiveContainer 配置模块签名证书。"));
            return;
        }
        // The host may call back synchronously on setup failure, or return nil if its signer is unavailable.
        if (![signer signFilesWithZSignWithURLs:@[stage] completionHandler:finish])
            finish(NO, LCSVError(@"LiveContainer 的签名服务不可用。"));
    });
}
