#import "../Sources/Catalog.h"

static void Check(BOOL condition, NSString *message) {
    if (!condition) { NSLog(@"FAIL: %@", message); exit(1); }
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
        puts("PASS: 500 apps, search, summaries, URLs, malformed feeds and subscription merges");
    }
    return 0;
}
