#import "Catalog.h"

static NSString *StringValue(id value) {
    if (![value isKindOfClass:NSString.class]) return @"";
    return [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

NSError *LCSVError(NSString *message) {
    return [NSError errorWithDomain:@"LCSourceView" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

NSURL *LCSVAddress(NSString *input) {
    NSString *text = StringValue(input);
    if (!text.length) return nil;
    if ([text hasPrefix:@"/"]) return [NSURL fileURLWithPath:text];
    NSURL *url = [NSURL URLWithString:text];
    if (!url.scheme.length) url = [NSURL URLWithString:[@"https://" stringByAppendingString:text]];
    if (url.isFileURL) return url;
    if (![@[@"http", @"https"] containsObject:url.scheme.lowercaseString] || !url.host.length) return nil;
    return url;
}

static NSURL *ResourceURL(id value, NSURL *base) {
    NSString *string = StringValue(value);
    if (!string.length) return nil;
    NSURL *url = [NSURL URLWithString:string];
    if (!url.scheme.length) url = [NSURL URLWithString:string relativeToURL:base].absoluteURL.standardizedURL;
    if (base.isFileURL && url.isFileURL) return url;
    if (url.host.length && [@[@"http", @"https"] containsObject:url.scheme.lowercaseString]) return url;
    return nil;
}

@implementation LCSVApp
@synthesize name = _name, bundleID = _bundleID, version = _version, summary = _summary;
@synthesize fullDescription = _fullDescription, developer = _developer, download = _download, icon = _icon;
- (BOOL)matches:(NSString *)query {
    if (!query.length) return YES;
    for (NSString *value in @[self.name, self.bundleID, self.developer, self.summary]) {
        if ([value rangeOfString:query options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }
    return NO;
}
@end

@implementation LCSVCatalog
@synthesize name = _name, icon = _icon, apps = _apps;
+ (instancetype)decode:(NSData *)data address:(NSURL *)address error:(NSError **)error {
    id feed = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (!feed) return nil;
    if (![feed isKindOfClass:NSDictionary.class] || !StringValue([feed objectForKey:@"name"]).length ||
        ([feed objectForKey:@"apps"] && ![[feed objectForKey:@"apps"] isKindOfClass:NSArray.class])) {
        if (error) *error = LCSVError(@"源格式无效，需要名称和应用列表。");
        return nil;
    }
    LCSVCatalog *catalog = [self new];
    catalog.name = StringValue([feed objectForKey:@"name"]);
    catalog.icon = ResourceURL([feed objectForKey:@"iconURL"], address);
    NSMutableArray *apps = [NSMutableArray array];
    for (id row in [feed objectForKey:@"apps"]) {
        if (![row isKindOfClass:NSDictionary.class]) continue;
        if (!StringValue([row objectForKey:@"name"]).length || !StringValue([row objectForKey:@"bundleIdentifier"]).length) continue;
        LCSVApp *app = [LCSVApp new];
        app.name = StringValue([row objectForKey:@"name"]);
        app.bundleID = StringValue([row objectForKey:@"bundleIdentifier"]);
        app.developer = StringValue([row objectForKey:@"developerName"]);
        app.icon = ResourceURL([row objectForKey:@"iconURL"], address);
        if (!catalog.icon) catalog.icon = app.icon;
        app.fullDescription = StringValue([row objectForKey:@"localizedDescription"]);
        if (!app.fullDescription.length) app.fullDescription = StringValue([row objectForKey:@"versionDescription"]);
        app.summary = StringValue([row objectForKey:@"subtitle"]);
        if (!app.summary.length) app.summary = app.fullDescription;
        app.version = StringValue([row objectForKey:@"version"]);
        app.download = ResourceURL([row objectForKey:@"downloadURL"], address);
        if ([[row objectForKey:@"versions"] isKindOfClass:NSArray.class]) {
            for (id release in [row objectForKey:@"versions"]) {
                if (![release isKindOfClass:NSDictionary.class]) continue;
                NSURL *url = ResourceURL([release objectForKey:@"downloadURL"], address);
                NSString *version = StringValue([release objectForKey:@"version"]);
                if (!url || !version.length) continue;
                app.version = version;
                app.download = url;
                break;
            }
        }
        [apps addObject:app];
    }
    catalog.apps = apps;
    return catalog;
}
@end

NSArray<NSString *> *LCSVApplyChanges(NSArray<NSString *> *original, NSArray<NSDictionary *> *changes) {
    NSMutableArray *urls = [original mutableCopy];
    for (NSDictionary *change in changes) {
        NSString *old = [change objectForKey:@"old"], *next = [change objectForKey:@"new"];
        if (!old) {
            if (next && ![urls containsObject:next]) [urls addObject:next];
            continue;
        }
        NSUInteger index = [urls indexOfObject:old];
        if (index == NSNotFound) continue; // A native deletion wins over a pending rename.
        if (next && ![urls containsObject:next]) [urls replaceObjectAtIndex:index withObject:next];
        else [urls removeObjectAtIndex:index];
    }
    return urls;
}
