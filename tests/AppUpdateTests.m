#import "../Sources/UpdateIPA.h"
#import "../Sources/AppUpdateFiles.h"

static void Check(BOOL ok, NSString *message) {
    if (!ok) { NSLog(@"FAIL: %@", message); exit(1); }
}
static NSURL *Child(NSURL *parent, NSString *name) {
    return [parent URLByAppendingPathComponent:name];
}
static NSURL *Directory(NSURL *parent, NSString *name) {
    NSURL *dir = Child(parent, name);
    Check([NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:NULL], @"创建目录");
    return dir;
}
int main(int argc, const char **argv) {
    @autoreleasepool {
        Check(argc == 2, @"需要测试临时目录");
        NSURL *root = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]] isDirectory:YES];
        NSURL *payload = Directory(root, @"Payload/Test.app");
        NSDictionary *info = @{@"CFBundleIdentifier":@"test.app", @"CFBundleShortVersionString":@"2", @"CFBundleVersion":@"22", @"CFBundleExecutable":@"Test"};
        Check([info writeToURL:Child(payload, @"Info.plist") atomically:YES], @"写入测试 IPA");
        Check([@"binary" writeToURL:Child(payload, @"Test") atomically:YES encoding:NSUTF8StringEncoding error:NULL], @"测试程序");
        NSTask *zip = [NSTask new];
        zip.launchPath = @"/usr/bin/zip";
        zip.arguments = @[@"-qr", @"test.ipa", @"Payload"];
        zip.currentDirectoryPath = root.path;
        [zip launch]; [zip waitUntilExit];
        Check(zip.terminationStatus == 0, @"打包测试 IPA");

        LCSVApp *app = [LCSVApp new]; app.bundleID = @"test.app"; app.version = @"2.0"; app.build = @"22";
        NSURL *ipa = Child(root, @"test.ipa");
        NSURL *extracted = LCSVExtractUpdate(ipa, Directory(root, @"unpacked"), app, NULL);
        Check(extracted && [NSFileManager.defaultManager fileExistsAtPath:Child(extracted, @"Test").path], @"解压并验证下载");
        app.build = @"23";
        Check(!LCSVExtractUpdate(ipa, Directory(root, @"badbuild"), app, NULL), @"拒绝与源构建号不符的下载");
        app.build = nil; app.bundleID = @"another.id";
        Check(!LCSVExtractUpdate(ipa, Directory(root, @"wrongid"), app, NULL), @"拒绝更新到另一个 App");

        NSURL *apps = Directory(root, @"Applications"), *target = Directory(apps, @"custom-name.app");
        NSDictionary *old = @{@"CFBundleIdentifier":@"test.app", @"CFBundleShortVersionString":@"1"};
        NSDictionary *settings = @{@"LCDataUUID":@"existing-data", @"LCContainers":@[@{@"folderName":@"existing-data"}],
                                   @"lastLaunched":[NSDate dateWithTimeIntervalSince1970:1700000000.125], @"LCPatchRevision":@7};
        Check(LCSVWriteUpdatePlist(old, Child(target, @"Info.plist"), NULL) &&
              LCSVWriteUpdatePlist(settings, Child(target, @"LCAppInfo.plist"), NULL), @"写入旧安装");
        NSURL *work = Directory(LCSVUpdateWorkspace(apps), @"work"), *ready = Child(work, @"Replacement.app");
        Check([NSFileManager.defaultManager copyItemAtURL:extracted toURL:ready error:NULL], @"准备新包");
        NSDictionary *original = LCSVTargetSnapshot(target);
        NSDictionary *carried = LCSVUpdateSettings(original);
        Check([[carried objectForKey:@"LCContainers"] isEqual:[settings objectForKey:@"LCContainers"]] &&
              ![carried objectForKey:@"LCPatchRevision"], @"保留容器并重置补丁信息");
        Check(LCSVWriteUpdatePlist(carried, Child(ready, @"LCAppInfo.plist"), NULL), @"保留旧设置");
        NSURL *manifest = Child(work, @"Ready.plist");
        Check(LCSVWriteUpdatePlist(@{@"original":original, @"replacement":LCSVTargetSnapshot(ready)}, manifest, NULL), @"写入待覆盖状态");
        NSDictionary *receipt = LCSVReadUpdatePlist(manifest);
        Check(LCSVWriteUpdatePlist(@{@"isHidden":@(YES)}, Child(target, @"LCAppInfo.plist"), NULL) &&
              !LCSVActivateUpdate(work, apps, receipt), @"安装在重启前被改动，保留旧包");
        Check(LCSVWriteUpdatePlist(settings, Child(target, @"LCAppInfo.plist"), NULL) && LCSVActivateUpdate(work, apps, receipt), @"原位激活新版本");
        Check(LCSVActivateUpdate(work, apps, receipt), @"重复启动清理时不会交换回旧包");
        Check([LCSVReadUpdatePlist(Child(target, @"Info.plist")) isEqual:info] &&
              [LCSVReadUpdatePlist(Child(target, @"LCAppInfo.plist")) isEqual:carried], @"验证覆盖后的数据与设置");
        Check([NSFileManager.defaultManager removeItemAtURL:target error:NULL] && !LCSVActivateUpdate(work, apps, receipt) &&
              ![NSFileManager.defaultManager fileExistsAtPath:target.path], @"已删除的目标不能被重新安装");
        puts("PASS: IPA extraction and identity, preserved containers, changed targets, atomic overwrite and restart recovery");
    }
    return 0;
}
