#import "Installed.h"
#import "Catalog.h"

@implementation LCSVInstalledVersion
@synthesize version = _version, build = _build, bundleURL = _bundleURL;
- (instancetype)initWithVersion:(NSString *)version build:(NSString *)build url:(NSURL *)url {
    if ((self = [super init])) {
        _version = [version copy];
        _build = [build copy];
        _bundleURL = [url copy];
    }
    return self;
}
- (NSString *)displayVersion { return LCSVDisplayVersion(self.version, self.build); }
- (BOOL)isEqual:(id)object {
    if (object == self) return YES;
    if (![object isKindOfClass:LCSVInstalledVersion.class]) return NO;
    LCSVInstalledVersion *other = object;
    return [self.bundleURL isEqual:other.bundleURL] && [self.version isEqualToString:other.version] && [self.build isEqualToString:other.build];
}
- (NSUInteger)hash { return self.bundleURL.hash ^ self.version.hash ^ self.build.hash; }
@end

BOOL LCSVHasUpdate(LCSVApp *app, NSArray<LCSVInstalledVersion *> *versions) {
    for (LCSVInstalledVersion *installed in versions) {
        if ([app isUpdateForVersion:installed.version build:installed.build]) return YES;
    }
    return NO;
}

NSString *LCSVInstalledVersionText(NSArray<LCSVInstalledVersion *> *versions) {
    if (!versions.count) return nil;
    NSMutableOrderedSet *labels = [NSMutableOrderedSet new];
    for (LCSVInstalledVersion *version in versions) {
        NSString *label = [version displayVersion];
        [labels addObject:label.length ? label : @"版本未知"];
    }
    return [@"已安装 " stringByAppendingString:[labels.array componentsJoinedByString:@"、"]];
}

static NSString *PlistString(id value) {
    if ([value isKindOfClass:NSNumber.class]) value = [value stringValue];
    if (![value isKindOfClass:NSString.class]) return @"";
    return [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

NSDictionary<NSString *, NSArray<LCSVInstalledVersion *> *> *LCSVReadInstalledApps(NSArray<NSURL *> *directories) {
    NSMutableDictionary<NSString *, NSMutableOrderedSet<LCSVInstalledVersion *> *> *byBundle = [NSMutableDictionary new];
    NSFileManager *files = NSFileManager.defaultManager;
    for (NSURL *directory in directories) {
        NSArray *names = [[files contentsOfDirectoryAtPath:directory.path error:NULL] sortedArrayUsingSelector:@selector(compare:)];
        for (NSString *name in names) {
            if (![name.pathExtension isEqualToString:@"app"]) continue;
            NSString *path = [directory.path stringByAppendingPathComponent:name];
            NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"Info.plist"]];
            if (!info) continue;
            NSDictionary *settings = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"LCAppInfo.plist"]];
            id hidden = [settings objectForKey:@"isHidden"] ?: [info objectForKey:@"isHidden"];
            if ([hidden respondsToSelector:@selector(boolValue)] && [hidden boolValue]) continue;
            // Match the original ID even when LiveContainer temporarily uses its own ID for signing.
            NSString *bundleID = PlistString([settings objectForKey:@"LCOrignalBundleIdentifier"] ?: [info objectForKey:@"LCOrignalBundleIdentifier"]);
            if (!bundleID.length) bundleID = PlistString([info objectForKey:@"LCBundleIdentifier"]);
            if (!bundleID.length) bundleID = PlistString([info objectForKey:@"CFBundleIdentifier"]);
            if (!bundleID.length) continue;
            NSString *version = PlistString([info objectForKey:@"CFBundleShortVersionString"]);
            NSString *build = PlistString([info objectForKey:@"CFBundleVersion"]);
            LCSVInstalledVersion *installed = [[LCSVInstalledVersion alloc] initWithVersion:version build:build url:[NSURL fileURLWithPath:path isDirectory:YES]];
            NSMutableOrderedSet *versions = [byBundle objectForKey:bundleID];
            if (!versions) {
                versions = [NSMutableOrderedSet new];
                [byBundle setObject:versions forKey:bundleID];
            }
            [versions addObject:installed];
        }
    }
    NSMutableDictionary *result = [NSMutableDictionary new];
    for (NSString *bundleID in byBundle) [result setObject:[byBundle objectForKey:bundleID].array forKey:bundleID];
    return result.copy;
}

NSArray<LCSVApp *> *LCSVPreferredUpdates(NSArray<LCSVApp *> *apps, NSDictionary<NSString *, NSArray<LCSVInstalledVersion *> *> *installed) {
    NSMutableArray *order = [NSMutableArray new];
    NSMutableDictionary *best = [NSMutableDictionary new];
    for (LCSVApp *app in apps) {
        if (!LCSVHasUpdate(app, [installed objectForKey:app.bundleID])) continue;
        LCSVApp *previous = [best objectForKey:app.bundleID];
        if (!previous) [order addObject:app.bundleID];
        if (!previous || [app isUpdateForVersion:previous.version build:previous.build])
            [best setObject:app forKey:app.bundleID];
    }
    return [best objectsForKeys:order notFoundMarker:NSNull.null];
}
