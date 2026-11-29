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

static BOOL SignedPluginIsLoadable(NSURL *url) {
    NSData *data = [NSData dataWithContentsOfURL:url];
    struct linkedit_data_command signature = {0};
    if (!LCSVPluginSignature(data, &signature)) return NO;
    int fd = open(url.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return NO;
    fsignatures_t blob = {.fs_blob_start = (void *)(uintptr_t)signature.dataoff, .fs_blob_size = signature.datasize};
    char message[512] = {0};
    fchecklv_t validation = {.lv_error_message = message, .lv_error_message_size = sizeof(message)};
    BOOL valid = fcntl(fd, F_ADDFILESIGS_RETURN, &blob) == 0 && fcntl(fd, F_CHECK_LV, &validation) == 0;
    close(fd);
    return valid;
}

// Capture the actual host module at startup. Another host instance or the native
// module manager may replace, disable, or move it while this instance is open.
static NSURL *loadedPlugin;
static struct stat loadedFile;

void LCSVRecordLoadedPlugin(void) {
    Dl_info image = {0};
    if (!dladdr((const void *)&LCSVRecordLoadedPlugin, &image) || !image.dli_fname) return;
    NSString *path = @(image.dli_fname);
    if (![path.lastPathComponent isEqualToString:@"LCSourceView.dylib"] ||
        lstat(path.fileSystemRepresentation, &loadedFile) != 0 || !S_ISREG(loadedFile.st_mode)) return;
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *documents = [files URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSString *parent = path.stringByDeletingLastPathComponent.stringByResolvingSymlinksInPath;
    NSURL *privateRoot = [documents URLByAppendingPathComponent:@"Tweaks"];
    if (![parent isEqualToString:privateRoot.path.stringByResolvingSymlinksInPath]) {
        Class shared = NSClassFromString(@"LCSharedUtils");
        NSURL *group = [shared respondsToSelector:@selector(appGroupPath)] ? [shared appGroupPath] : nil;
        NSURL *sharedRoot = [group URLByAppendingPathComponent:@"LiveContainer/Tweaks"];
        if (![parent isEqualToString:sharedRoot.path.stringByResolvingSymlinksInPath]) return;
    }
    loadedPlugin = [NSURL fileURLWithPath:path];
}

void LCSVInstallPlugin(NSURL *download, LCSVPluginRelease *release, void (^completion)(NSError *)) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSError *error = nil;
    NSNumber *size = nil;
    [download getResourceValue:&size forKey:NSURLFileSizeKey error:&error];
    NSData *bytes = size.unsignedIntegerValue == release.size ? [NSData dataWithContentsOfURL:download options:NSDataReadingMappedIfSafe error:&error] : nil;
    if (!LCSVPluginDownloadIsValid(bytes, release)) {
        error = error ?: LCSVError(@"下载的插件未通过文件或 SHA-256 校验。");
    } else if (!loadedPlugin) {
        error = LCSVError(@"请先在 LiveContainer 全局模块根目录安装 LCSourceView.dylib。");
    }
    if (error) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(error); });
        return;
    }

    // Keep the staging file beside the destination for atomic rename. The loader ignores .pending.
    NSURL *stage = [[loadedPlugin URLByDeletingLastPathComponent] URLByAppendingPathComponent:
                    [NSString stringWithFormat:@".LCSourceView.%@.pending", NSUUID.UUID.UUIDString]];
    [bytes writeToURL:stage options:NSDataWritingWithoutOverwriting error:&error];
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
                if (!failure && !LCSVCommitPluginFile(stage, loadedPlugin, &loadedFile))
                    failure = LCSVError(@"无法替换当前插件，请检查模块是否已移动或禁用。");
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
