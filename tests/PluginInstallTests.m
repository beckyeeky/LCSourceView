#import "../Sources/PluginFile.h"
#import <CommonCrypto/CommonDigest.h>
#import <arpa/inet.h>
#import <mach-o/fat.h>

static void Check(BOOL ok, NSString *message) {
    if (!ok) { NSLog(@"FAIL: %@", message); exit(1); }
}

static LCSVPluginRelease *ReleaseFor(NSData *data) {
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
    NSMutableString *digest = [NSMutableString stringWithString:@"sha256:"];
    for (NSUInteger i = 0; i < sizeof(hash); i++) [digest appendFormat:@"%02x", hash[i]];
    NSString *url = @"https://github.com/beckyeeky/LCSourceView/releases/download/v2/LCSourceView.dylib";
    NSDictionary *asset = @{@"name":@"LCSourceView.dylib", @"size":@(data.length), @"digest":digest, @"browser_download_url":url};
    NSDictionary *json = @{@"tag_name":@"v2", @"draft":@(NO), @"prerelease":@(NO), @"assets":@[asset]};
    return [LCSVPluginRelease newerRelease:json current:@"1" error:NULL];
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        Check(argc == 3, @"需要设备产物和测试临时目录");
        NSData *binary = [NSData dataWithContentsOfFile:@(argv[1])];
        LCSVPluginRelease *release = ReleaseFor(binary);
        Check(release && LCSVPluginDownloadIsValid(binary, release), @"更新器接受实际构建的设备产物");
        NSString *installName = nil, *version = nil;
        Check(LCSVDevicePlugin(binary, &installName, &version, NULL) && [installName isEqual:@"@rpath/LCSourceView.dylib"] &&
              [version isEqual:@LCSV_PLUGIN_VERSION], @"设备产物包含可读取的已安装版本");
        Check(LCSVVerifiedPluginDownload(binary, release, installName) &&
              !LCSVVerifiedPluginDownload(binary, release, @"@rpath/AnotherTweak.dylib"), @"只替换匹配身份的已安装模块");
        const uint32_t sliceOffset = 4096;
        struct fat_header wrapper = {htonl(FAT_MAGIC), htonl(1)};
        struct fat_arch slice = {htonl(CPU_TYPE_ARM64), htonl(CPU_SUBTYPE_ARM64_ALL),
                                 htonl(sliceOffset), htonl((uint32_t)binary.length), htonl(12)};
        NSMutableData *universal = [NSMutableData dataWithLength:sliceOffset];
        [universal replaceBytesInRange:NSMakeRange(0, sizeof(wrapper)) withBytes:&wrapper];
        [universal replaceBytesInRange:NSMakeRange(sizeof(wrapper), sizeof(slice)) withBytes:&slice];
        [universal appendData:binary];
        Check([LCSVVerifiedPluginDownload(universal, ReleaseFor(universal), installName) isEqual:binary],
              @"先核对通用 dylib 摘要，再提取 iOS arm64 切片");
        slice.offset = htonl(UINT32_MAX);
        [universal replaceBytesInRange:NSMakeRange(sizeof(wrapper), sizeof(slice)) withBytes:&slice];
        Check(!LCSVVerifiedPluginDownload(universal, ReleaseFor(universal), installName), @"拒绝越界的通用 dylib 切片");
        NSMutableData *damaged = [binary mutableCopy];
        ((uint8_t *)damaged.mutableBytes)[damaged.length - 1] ^= 1;
        Check(!LCSVPluginDownloadIsValid(damaged, release), @"拒绝大小相同但摘要不同的下载");
        ((struct mach_header_64 *)damaged.mutableBytes)->filetype = MH_EXECUTE;
        Check(!LCSVPluginDownloadIsValid(damaged, ReleaseFor(damaged)), @"即使摘要匹配，也拒绝其他二进制类型");

        NSURL *root = [NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
        NSURL *installed = [root URLByAppendingPathComponent:@"LCSourceView.dylib"];
        NSURL *stage = [root URLByAppendingPathComponent:@"test.pending"];
        NSData *old = [@"old" dataUsingEncoding:NSUTF8StringEncoding];
        Check([old writeToURL:installed atomically:YES], @"创建已有安装");
        Check(!LCSVPluginFileWasRemoved(installed), @"保留仍存在的已安装模块");
        NSString *canonicalRoot = LCSVCanonicalTweakPath(root);
        NSString *alias = [root.path stringByAppendingString:@"//./LCSourceView.dylib"];
        NSString *canonicalFile = LCSVCanonicalTweakPath([NSURL fileURLWithPath:alias]);
        Check([[LCSVCanonicalTweakPath(installed) description] isEqual:canonicalFile] &&
              [LCSVRelativeTweakPath(canonicalRoot, canonicalFile) isEqual:@"LCSourceView.dylib"] &&
              !LCSVRelativeTweakPath([canonicalRoot stringByAppendingString:@"Other"], canonicalFile),
              @"目录与文件使用相同的规范路径，兼容重复斜杠并拒绝目录外路径");
        Check(LCSVIsNativeTweakPath(@"LCGridLayout_v0.0.6.dylib", NO) &&
              !LCSVIsNativeTweakPath(@"LCGridLayout_v22.dylib", YES) &&
              !LCSVIsNativeTweakPath(@"X/LCGridLayout_v22.dylib", NO) &&
              LCSVIsNativeTweakPath(@"TweakLoader.dylib", NO),
              @"原生模块页范围只包含本地全局根目录中的 dylib");
        struct stat original;
        Check(lstat(installed.path.fileSystemRepresentation, &original) == 0, @"记录加载的文件");
        Check(!LCSVCommitPluginFile(stage, installed, &original) && [old isEqual:[NSData dataWithContentsOfURL:installed]], @"临时文件丢失时保留旧安装");
        Check([binary writeToURL:stage atomically:YES] && LCSVCommitPluginFile(stage, installed, &original), @"替换确认过的安装");
        Check([old writeToURL:stage atomically:YES] && !LCSVCommitPluginFile(stage, installed, &original) &&
              [binary isEqual:[NSData dataWithContentsOfURL:installed]], @"过期宿主不能覆盖已更新的文件");
        Check([NSFileManager.defaultManager removeItemAtURL:installed error:NULL] && LCSVPluginFileWasRemoved(installed),
              @"删除模块后立即从本地文件状态识别移除");
        puts("PASS: plugin artifact identity, digest and atomic replacement");
    }
    return 0;
}
