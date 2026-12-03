#import "../Sources/Catalog.h"
#import "../Sources/Installed.h"
#import "../Sources/PluginRelease.h"

static void Check(BOOL condition, NSString *message) {
    if (!condition) { NSLog(@"FAIL: %@", message); exit(1); }
}

static void WriteApp(NSString *root, NSString *name, NSDictionary *info, NSDictionary *settings) {
    NSString *path = [root stringByAppendingPathComponent:name];
    Check([NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:NULL], @"创建测试应用目录");
    Check([info writeToFile:[path stringByAppendingPathComponent:@"Info.plist"] atomically:YES], @"写入应用版本");
    if (settings) Check([settings writeToFile:[path stringByAppendingPathComponent:@"LCAppInfo.plist"] atomically:YES], @"写入宿主设置");
}

static LCSVCatalog *DecodeRefreshFeed(NSDictionary *feed, NSURL *base, NSJSONWritingOptions options) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:feed options:options error:NULL];
    return [LCSVCatalog decode:data address:base error:NULL];
}

static void CheckRefreshContent(NSURL *base) {
    NSMutableDictionary *entry = [@{@"bundleIdentifier":@"test.app", @"name":@"App", @"version":@"2",
                                    @"downloadURL":@"old.ipa", @"versionDescription":@"旧更新说明"} mutableCopy];
    NSDictionary *feed = @{@"name":@"源", @"apps":@[entry]};
    LCSVCatalog *original = DecodeRefreshFeed(feed, base, 0);
    Check([original hasSameContentAs:DecodeRefreshFeed(feed, base, NSJSONWritingPrettyPrinted)], @"JSON 格式变化不需要重载源");
    [entry setObject:@"新更新说明" forKey:@"versionDescription"];
    Check(![original hasSameContentAs:DecodeRefreshFeed(feed, base, 0)], @"刷新后详情可读取新更新说明");
    [entry setObject:@"旧更新说明" forKey:@"versionDescription"];
    [entry setObject:@"new.ipa" forKey:@"downloadURL"];
    Check(![original hasSameContentAs:DecodeRefreshFeed(feed, base, 0)], @"刷新后版本号相同时也使用新下载地址");
}

static void CheckUpdateDates(NSURL *base) {
    NSMutableDictionary *modern = [@{@"name":@"Modern", @"bundleIdentifier":@"modern", @"version":@"3",
        @"versionDate":@"2030-01-01", @"versions":@[
            @{@"version":@"3", @"downloadURL":@"3.ipa", @"date":@"2030-01-01", @"minOSVersion":@"99"},
            @{@"version":@"2", @"downloadURL":@"2.ipa", @"date":@"2026-11-30T08:00:00.125+08:00"}]} mutableCopy];
    NSMutableDictionary *legacy = [@{@"name":@"Legacy", @"bundleIdentifier":@"legacy", @"versionDate":@"2026-11-30"} mutableCopy];
    NSDictionary *feed = @{@"name":@"日期", @"apps":@[legacy, modern,
        @{@"name":@"Same", @"bundleIdentifier":@"same", @"versionDate":@"2026-11-30T00:00:00Z"},
        @{@"name":@"Bad", @"bundleIdentifier":@"bad", @"versionDate":@"2026-02-30"},
        @{@"name":@"Unknown", @"bundleIdentifier":@"unknown"}]};
    NSData *data = [NSJSONSerialization dataWithJSONObject:feed options:0 error:NULL];
    LCSVCatalog *catalog = [LCSVCatalog decode:data address:base systemVersion:@"16" error:NULL];
    LCSVApp *day = [catalog.apps objectAtIndex:0], *newer = [catalog.apps objectAtIndex:1], *same = [catalog.apps objectAtIndex:2];
    LCSVApp *bad = [catalog.apps objectAtIndex:3], *missing = catalog.apps.lastObject;
    Check(day.updateDate && [day.updateDate isEqual:same.updateDate] && [same compareNewestFirst:day] == NSOrderedSame, @"旧式日期与 UTC 时间等价");
    Check(newer.updateDate && fabs([newer.updateDate timeIntervalSinceDate:day.updateDate] - 0.125) < 0.001 &&
          [newer compareNewestFirst:day] == NSOrderedAscending, @"选中兼容版本并按含时区和毫秒的发布时间倒序");
    Check(!bad.updateDate && !missing.updateDate && [bad compareNewestFirst:day] == NSOrderedDescending &&
          [day compareNewestFirst:missing] == NSOrderedAscending && [bad compareNewestFirst:missing] == NSOrderedSame, @"无效和缺失日期均排在末尾");
    [modern setObject:@[@{@"version":@"2", @"downloadURL":@"2.ipa"}] forKey:@"versions"];
    LCSVCatalog *undated = DecodeRefreshFeed(feed, base, 0);
    Check(![(LCSVApp *)[undated.apps objectAtIndex:1] updateDate], @"缺少日期时不借用其他版本的日期");
    [modern setObject:@"2" forKey:@"version"];
    Check([(LCSVApp *)[DecodeRefreshFeed(feed, base, 0).apps objectAtIndex:1] updateDate] != nil, @"同版本可回退到旧式日期");
    [legacy setObject:@"2026-12-01" forKey:@"versionDate"];
    Check(![day isEqual:DecodeRefreshFeed(feed, base, 0).apps.firstObject], @"仅变更日期也能触发目录刷新");
}

static void CheckUpdates(NSURL *base) {
    NSDictionary *feed = @{@"name":@"版本源", @"apps":@[
        @{@"name":@"Example", @"bundleIdentifier":@"test.example", @"localizedDescription":@"应用简介",
          @"version":@"9.0", @"downloadURL":@"too-new.ipa", @"versionDescription":@"较新版本说明",
          @"versions":@[
              @{@"version":@"9.0", @"minOSVersion":@"99", @"downloadURL":@"too-new.ipa"},
              @{@"version":@"8.0", @"maxOSVersion":@"15.9", @"downloadURL":@"too-old.ipa"},
              @{@"version":@"1.10", @"buildVersion":@"10", @"minOSVersion":@"16", @"maxOSVersion":@"16.0.0",
                @"downloadURL":@"compatible.ipa", @"localizedDescription":@"修复问题"}]},
        @{@"name":@"Unsupported", @"bundleIdentifier":@"test.unsupported", @"version":@"2",
          @"downloadURL":@"unsupported.ipa", @"versions":@[@{@"version":@"2", @"minOSVersion":@"99", @"downloadURL":@"unsupported.ipa"}]}]};
    NSData *data = [NSJSONSerialization dataWithJSONObject:feed options:0 error:NULL];
    LCSVCatalog *catalog = [LCSVCatalog decode:data address:base systemVersion:@"16.0" error:NULL];
    LCSVApp *app = catalog.apps.firstObject;
    Check([app.download.lastPathComponent isEqual:@"compatible.ipa"] && [[app displayVersion] isEqual:@"1.10 (10)"], @"选取当前系统兼容的 IPA");
    Check([app.releaseNotes isEqual:@"修复问题"] && [app.fullDescription isEqual:@"应用简介"], @"选中版本的说明独立于应用介绍");
    Check(!catalog.apps.lastObject.download && ![catalog.apps.lastObject isUpdateForVersion:@"1" build:nil], @"不提示不兼容的 IPA 或回退到它的旧字段");
    Check([app isUpdateForVersion:@"1.9" build:@"99"], @"优先比较版本且按数字排序");
    Check([app isUpdateForVersion:@"v1.010.0" build:@"9"], @"同版本时比较构建号");
    Check(![app isUpdateForVersion:@"1.10" build:@"10"] && ![app isUpdateForVersion:@"1.10" build:nil] &&
          ![app isUpdateForVersion:@"1.11" build:@"1"], @"相同版本、缺构建号或降级不提示");
    Check(![app isUpdateForVersion:@"latest" build:@"9"] && ![app isUpdateForVersion:nil build:@"1"], @"不可比较和缺失的版本不提示");

    NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSString *local = [root stringByAppendingPathComponent:@"local"], *shared = [root stringByAppendingPathComponent:@"shared"];
    NSDictionary *old = @{@"CFBundleIdentifier":@"test.example", @"CFBundleShortVersionString":@"1.9", @"CFBundleVersion":@"7"};
    WriteApp(local, @"local-copy.app", old, nil);
    WriteApp(shared, @"shared-copy.app", old, nil);
    WriteApp(shared, @"renamed-copy.app", @{@"CFBundleIdentifier":@"host.id", @"CFBundleShortVersionString":@"1.10", @"CFBundleVersion":@9},
             @{@"LCOrignalBundleIdentifier":@"test.example"});
    WriteApp(shared, @"hidden.app", @{@"CFBundleIdentifier":@"test.hidden", @"CFBundleShortVersionString":@"1.9"}, @{@"isHidden":@(YES)});
    WriteApp(local, @"legacy-hidden.app", @{@"CFBundleIdentifier":@"test.legacy-hidden", @"isHidden":@(YES)}, nil);
    WriteApp(local, @"legacy.app", @{@"CFBundleIdentifier":@"host.id", @"LCBundleIdentifier":@"test.legacy", @"CFBundleVersion":@"8"}, nil);
    WriteApp(local, @"broken.app", @{}, nil);
    WriteApp(local, @"not-a-bundle", old, nil);
    NSArray *directories = @[[NSURL fileURLWithPath:local], [NSURL fileURLWithPath:shared]];
    NSDictionary *installed = LCSVReadInstalledApps(directories);
    NSArray<LCSVInstalledVersion *> *versions = [installed objectForKey:app.bundleID];
    Check(installed.count == 2 && versions.count == 3, @"匹配原始 ID，保留每个可更新副本并排除隐藏或无效条目");
    Check([[versions.firstObject displayVersion] isEqual:@"1.9 (7)"] && [[[versions objectAtIndex:1] displayVersion] isEqual:@"1.10 (9)"], @"读取本地和共享版本");
    Check([LCSVInstalledVersionText([installed objectForKey:@"test.legacy"]) isEqual:@"已安装 构建 8"], @"旧包只有构建号时可显示");
    Check(![versions.firstObject.bundleURL isEqual:versions.lastObject.bundleURL] &&
          [LCSVInstalledVersionText(versions) isEqual:@"已安装 1.9 (7)、1.10 (9)"], @"相同版本的不同副本单独安装，显示去重");
    LCSVApp *newest = [LCSVApp new];
    newest.bundleID = app.bundleID; newest.version = @"1.11"; newest.download = app.download;
    LCSVApp *tie = [LCSVApp new];
    tie.bundleID = newest.bundleID; tie.version = newest.version; tie.download = [NSURL URLWithString:@"https://other.example/app.ipa"];
    Check([LCSVPreferredUpdates(@[app, newest, tie, catalog.apps.lastObject], installed) isEqual:@[newest]], @"跨源选择最高兼容版本，同版保留首个订阅");
    Check(LCSVHasUpdate(app, versions) && !LCSVHasUpdate(app, nil), @"只对已安装的旧版本显示更新");
    Check([installed isEqual:LCSVReadInstalledApps(directories)], @"相同包扫描结果保持稳定");
    Check([NSFileManager.defaultManager removeItemAtPath:root error:NULL] && LCSVReadInstalledApps(directories).count == 0, @"移除已安装包后重新扫描");
}

static void CheckPluginReleases(void) {
    NSString *hex = [@"" stringByPaddingToLength:64 withString:@"ab" startingAtIndex:0];
    NSString *url = @"https://github.com/beckyeeky/LCSourceView/releases/download/v1.10.0/LCSourceView.dylib";
    NSDictionary *asset = @{@"name":@"LCSourceView.dylib", @"browser_download_url":url, @"size":@123,
                            @"digest":[@"sha256:" stringByAppendingString:hex]};
    NSMutableDictionary *json = [@{@"tag_name":@"v1.10.0", @"assets":@[asset], @"body":@"修复", @"draft":@(NO), @"prerelease":@(NO)} mutableCopy];
    NSError *error = nil;
    LCSVPluginRelease *release = [LCSVPluginRelease newerRelease:json current:@"1.9" error:&error];
    Check(!error && [release.notes isEqual:@"修复"] && [release.digest isEqual:hex] &&
          [release.url.absoluteString isEqual:url] && release.size == 123, @"选择正式插件更新");
    for (NSString *current in @[@"1.10", @"2.0"])
        Check(![LCSVPluginRelease newerRelease:json current:current error:&error] && !error, @"同版本与旧版不提示安装");
    for (NSDictionary *change in @[@{@"tag_name":@"v1.x"}, @{@"draft":@(YES)}, @{@"prerelease":@(YES)}, @{@"assets":NSNull.null}]) {
        NSMutableDictionary *invalid = [json mutableCopy];
        [invalid addEntriesFromDictionary:change];
        error = nil;
        Check(![LCSVPluginRelease newerRelease:invalid current:@"1.0" error:&error] && error, @"拒绝无效发布");
    }
    for (NSDictionary *change in @[@{@"digest":@"sha256:bad"}, @{@"browser_download_url":@"https://example.com/plugin"},
                                   @{@"name":@"other.dylib"}, @{@"size":@0}]) {
        NSMutableDictionary *invalid = [asset mutableCopy];
        [invalid addEntriesFromDictionary:change];
        [json setObject:@[invalid] forKey:@"assets"];
        error = nil;
        Check(![LCSVPluginRelease newerRelease:json current:@"1.0" error:&error] && error, @"拒绝错误的插件附件");
    }
    Check(!LCSVPluginRepositoryIsValid(@"owner/../other") && LCSVPluginRepositoryIsValid(@"Kan9e/LCGridLayout"), @"校验 GitHub 仓库路径");
    NSString *stem = nil;
    Check([LCSVPluginFilenameVersion(@"@rpath/LCGridLayout_v24.dylib", &stem) isEqual:@"v24"] &&
          [stem isEqual:@"LCGridLayout"], @"识别 LCGridLayout 的已安装版本");
    NSString *gridAsset = @"LCGridLayout_v0.0.6.dylib";
    NSString *gridURL = @"https://github.com/Kan9e/LCGridLayout/releases/download/v0.0.6/LCGridLayout_v0.0.6.dylib";
    NSDictionary *grid = @{@"tag_name":@"v0.0.6", @"draft":@(NO), @"prerelease":@(NO), @"assets":@[
        @{@"name":gridAsset, @"browser_download_url":gridURL, @"size":@456,
          @"digest":[@"sha256:" stringByAppendingString:hex]}]};
    error = nil;
    release = [LCSVPluginRelease newerRelease:grid current:@"v24" repository:LCSVGridRepository assetStem:@"LCGridLayout" error:&error];
    Check(!error && [release.url.absoluteString isEqual:gridURL], @"旧版整数标签可更新到 LCGridLayout 的新版本系列");
    NSString *sums = [NSString stringWithFormat:@"%@  LCGridLayout_v0.0.6-source.zip\n%@ *%@\n", hex, hex, gridAsset];
    release = [LCSVPluginRelease gridRelease:@"v0.0.6" current:@"24" checksums:sums error:&error];
    Check(!error && [release.digest isEqual:hex] && [release.url.absoluteString isEqual:gridURL],
          @"REST 被限流时可验证 LCGridLayout 的正式附件");
    Check(![LCSVPluginRelease gridRelease:@"v24" current:@"0.0.6" checksums:sums error:&error] && !error,
          @"拒绝从 LCGridLayout 新版本系列退到历史整数标签");
    Check(![LCSVPluginRelease gridRelease:@"v0.0.7" current:@"0.0.6" checksums:sums error:&error] && error,
          @"SHA-256 清单必须包含对应版本的精确文件名");
    NSDictionary *generic = @{@"tag_name":@"2.5", @"draft":@(NO), @"prerelease":@(NO), @"assets":@[
        @{@"name":@"Demo-v2.5.dylib", @"browser_download_url":@"https://github.com/owner/releases/releases/download/2.5/Demo-v2.5.dylib",
          @"size":@456, @"digest":[@"sha256:" stringByAppendingString:hex]}]};
    error = nil;
    release = [LCSVPluginRelease newerRelease:generic current:@"2.4" repository:@"owner/releases" assetStem:@"Demo" error:&error];
    Check(!error && [release.assetName isEqual:@"Demo-v2.5.dylib"], @"可比较用户绑定的仓库及带版本附件");
    for (NSString *input in @[@" owner/releases ", @"github.com/owner/releases.git", @"https://github.com/owner/releases/releases/tag/2.5?x=1"])
        Check([LCSVPluginRepositoryFromInput(input) isEqual:@"owner/releases"], @"自动规范化仓库地址和 Release 链接");
    for (NSString *input in @[@"https://github.com.example.com/owner/releases", @"https://github.com/owner/%2e%2e", @"https://user@github.com/owner/releases"])
        Check(!LCSVPluginRepositoryFromInput(input), @"拒绝非 GitHub 仓库地址");
    release = [LCSVPluginRelease newerRelease:generic current:nil repository:@"owner/releases" assetStems:@[@"Unknown"] error:&error];
    Check(!error && [release.assetName isEqual:@"Demo-v2.5.dylib"], @"本地版本未知时仍可关联仓库的唯一 dylib 附件");
    NSDictionary *second = @{@"name":@"Other.dylib", @"browser_download_url":@"https://github.com/owner/releases/releases/download/2.5/Other.dylib",
                              @"size":@456, @"digest":[@"sha256:" stringByAppendingString:hex]};
    NSMutableDictionary *multiple = [generic mutableCopy];
    [multiple setObject:[[generic objectForKey:@"assets"] arrayByAddingObject:second] forKey:@"assets"];
    Check(![LCSVPluginRelease newerRelease:multiple current:nil repository:@"owner/releases" assetStems:@[@"Unknown"] error:&error] && error,
          @"多个不匹配的 dylib 不任意选择");
    error = nil;
    release = [LCSVPluginRelease newerRelease:multiple current:@"2.4" repository:@"owner/releases" assetStems:@[@"Demo", @"LocalRename"] error:&error];
    Check(!error && [release.assetName isEqual:@"Demo-v2.5.dylib"], @"有多个附件时匹配本地二进制名称");
    Check([[LCSVPluginRelease formalTagFromJSON:multiple] isEqual:@"2.5"] &&
          [LCSVPluginRelease matchingRelease:multiple repository:@"owner/releases" assetStems:@[@"Demo"]],
          @"仓库订阅能独立读取正式版本，并关联同名 dylib");
    Check(![LCSVPluginRelease matchingRelease:generic repository:@"owner/releases" assetStems:@[@"Unrelated"]],
          @"即使仓库只有一个附件，订阅也不会关联不相干的本地文件");
    [multiple setObject:@(YES) forKey:@"prerelease"];
    Check(![LCSVPluginRelease formalTagFromJSON:multiple] &&
          ![LCSVPluginRelease matchingRelease:multiple repository:@"owner/releases" assetStems:@[@"Demo"]],
          @"订阅跳过预发布版本");
}

int main(void) {
    @autoreleasepool {
        NSURL *base = [NSURL URLWithString:@"https://example.org/repo/source.json"];
        NSMutableArray *rows = [NSMutableArray array];
        for (NSUInteger index = 1; index <= 500; index++) {
            [rows addObject:@{@"name":[NSString stringWithFormat:@"Music %lu", (unsigned long)index],
                @"bundleIdentifier":[NSString stringWithFormat:@"test.app%lu", (unsigned long)index],
                @"developerName":@"Studio", @"subtitle":@"简短介绍", @"localizedDescription":@"完整介绍",
                @"versions":@[@{}, @{@"version":@"2.0", @"downloadURL":@"../latest.ipa"}],
                @"downloadURL":@"old.ipa", @"version":@"1.0", @"iconURL":@"icon.png"}];
        }
        [rows addObjectsFromArray:@[NSNull.null, @{}, @{@"name":@"无标识"}]];
        NSDictionary *feed = @{@"name":@"大源", @"apps":rows};
        NSData *data = [NSJSONSerialization dataWithJSONObject:feed options:0 error:NULL];
        LCSVCatalog *catalog = [LCSVCatalog decode:data address:base error:NULL];
        Check(catalog.apps.count == 500, @"完整源条目数量");
        Check([[catalog.apps objectAtIndex:50].name isEqual:@"Music 51"], @"第 51 项");
        Check([[catalog.apps objectAtIndex:499].name isEqual:@"Music 500"], @"最后一项");
        NSUInteger matches = 0;
        for (LCSVApp *app in catalog.apps) if ([app matches:@"music"]) matches++;
        Check(matches == 500, @"宽泛搜索应有 500 项");
        LCSVApp *last = catalog.apps.lastObject;
        Check([last matches:@"app500"] && [last matches:@"studio"] && [last matches:@"简短"], @"包名、作者、简介搜索");
        Check([last.summary isEqual:@"简短介绍"] && [last.fullDescription isEqual:@"完整介绍"], @"两种简介");
        Check([last.download.absoluteString isEqual:@"https://example.org/latest.ipa"] && [last.version isEqual:@"2.0"], @"新版相对下载地址");
        Check([catalog.icon.absoluteString isEqual:@"https://example.org/repo/icon.png"], @"回退使用应用图标");
        NSData *legacy = [@"{\"name\":\"old\",\"apps\":[{\"bundleIdentifier\":\"id\",\"name\":\"one\",\"version\":\"1\",\"downloadURL\":\"one.ipa\",\"localizedDescription\":\"详情\"}]}" dataUsingEncoding:NSUTF8StringEncoding];
        LCSVApp *old = [LCSVCatalog decode:legacy address:base error:NULL].apps.firstObject;
        Check([old.download.absoluteString isEqual:@"https://example.org/repo/one.ipa"] && [old.summary isEqual:@"详情"], @"旧格式回退");
        for (NSString *bad in @[@"not-json", @"[]", @"{\"apps\":[]}", @"{\"name\":\"x\",\"apps\":123}"]) {
            NSError *error = nil;
            Check(![LCSVCatalog decode:[bad dataUsingEncoding:NSUTF8StringEncoding] address:base error:&error] && error, @"无效源");
        }
        Check([LCSVAddress(@" example.org/foo ").absoluteString isEqual:@"https://example.org/foo"], @"订阅地址标准化");
        Check(!LCSVAddress(@"javascript:abc") && LCSVAddress(@"/tmp/feed.json").isFileURL, @"地址类型");
        NSArray *changes = @[@{@"old":@"a", @"new":@"b"}, @{@"new":@"c"}, @{@"old":@"d"}];
        NSArray *merged = LCSVApplyChanges(@[@"a",@"native",@"d"], changes);
        Check([merged isEqual:@[@"b",@"native",@"c"]], @"保留原生新增源与顺序");
        Check([LCSVApplyChanges(merged,changes) isEqual:merged], @"重复应用修改");
        Check([LCSVApplyChanges(@[@"native"],changes) isEqual:@[@"native",@"c"]], @"保留原生移除操作");
        Check([LCSVApplyChanges(@[@"a",@"b"], @[@{@"old":@"a",@"new":@"b"}]) isEqual:@[@"b"]], @"目标地址去重");
        CheckRefreshContent(base);
        CheckUpdates(base);
        CheckUpdateDates(base);
        CheckPluginReleases();
        puts("PASS: 500 apps, search, summaries, URLs, malformed feeds, subscription merges, refresh content, update dates, installed IPA updates, plugin releases");
    }
    return 0;
}
