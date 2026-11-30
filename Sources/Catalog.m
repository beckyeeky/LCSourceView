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

// Keep one formatter per format for this decode, including when multiple feeds load in parallel.
static NSDate *ReleaseDate(id value, NSMutableDictionary<NSString *, NSDateFormatter *> *formatters) {
    NSString *text = StringValue(value);
    if (!text.length) return nil;
    NSString *format = @"yyyy-MM-dd";
    if (text.length != 10) {
        format = [text containsString:@"."] ? @"yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX" : @"yyyy-MM-dd'T'HH:mm:ssXXXXX";
    }
    NSDateFormatter *formatter = [formatters objectForKey:format];
    if (!formatter) {
        formatter = [NSDateFormatter new];
        formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        formatter.dateFormat = format;
        formatter.lenient = NO;
        [formatters setObject:formatter forKey:format];
    }
    return [formatter dateFromString:text];
}

static NSArray<NSString *> *VersionParts(NSString *value) {
    if ([value hasPrefix:@"v"] || [value hasPrefix:@"V"]) value = [value substringFromIndex:1];
    if (!value.length) return nil;
    NSCharacterSet *nonDigit = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet];
    NSArray *parts = [value componentsSeparatedByString:@"."];
    for (NSString *part in parts) {
        if (!part.length || [part rangeOfCharacterFromSet:nonDigit].location != NSNotFound) return nil;
    }
    return parts;
}

// Compare dotted numeric components without integer conversion or overflow.
BOOL LCSVCompareVersions(NSString *left, NSString *right, NSComparisonResult *result) {
    NSArray *a = VersionParts(left), *b = VersionParts(right);
    if (!a || !b) return NO;
    for (NSUInteger i = 0; i < MAX(a.count, b.count); i++) {
        NSString *x = i < a.count ? [a objectAtIndex:i] : @"0", *y = i < b.count ? [b objectAtIndex:i] : @"0";
        NSUInteger xStart = 0, yStart = 0;
        while (xStart + 1 < x.length && [x characterAtIndex:xStart] == '0') xStart++;
        while (yStart + 1 < y.length && [y characterAtIndex:yStart] == '0') yStart++;
        x = [x substringFromIndex:xStart]; y = [y substringFromIndex:yStart];
        if (x.length != y.length) {
            *result = x.length > y.length ? NSOrderedDescending : NSOrderedAscending;
            return YES;
        }
        *result = [x compare:y options:NSLiteralSearch];
        if (*result != NSOrderedSame) return YES;
    }
    *result = NSOrderedSame;
    return YES;
}

static BOOL IsCompatible(NSDictionary *release, NSString *systemVersion) {
    NSComparisonResult result;
    if (LCSVCompareVersions(systemVersion, StringValue([release objectForKey:@"minOSVersion"]), &result) && result == NSOrderedAscending) return NO;
    if (LCSVCompareVersions(systemVersion, StringValue([release objectForKey:@"maxOSVersion"]), &result) && result == NSOrderedDescending) return NO;
    return YES;
}

NSString *LCSVDisplayVersion(NSString *version, NSString *build) {
    if (!build.length || [version isEqualToString:build]) return version ?: @"";
    return version.length ? [NSString stringWithFormat:@"%@ (%@)", version, build]
                          : [NSString stringWithFormat:@"构建 %@", build];
}

static BOOL EqualValues(id a, id b) { return a == b || [a isEqual:b]; }

@implementation LCSVApp
@synthesize name = _name, bundleID = _bundleID, version = _version, summary = _summary;
@synthesize fullDescription = _fullDescription, developer = _developer, download = _download, icon = _icon;
@synthesize build = _build, releaseNotes = _releaseNotes, updateDate = _updateDate;
- (BOOL)isEqual:(id)object {
    if (object == self) return YES;
    if (![object isKindOfClass:LCSVApp.class]) return NO;
    LCSVApp *other = object;
    return EqualValues(self.bundleID, other.bundleID) && EqualValues(self.name, other.name) &&
        EqualValues(self.version, other.version) && EqualValues(self.build, other.build) &&
        EqualValues(self.download, other.download) && EqualValues(self.icon, other.icon) &&
        EqualValues(self.summary, other.summary) && EqualValues(self.fullDescription, other.fullDescription) &&
        EqualValues(self.updateDate, other.updateDate) && EqualValues(self.releaseNotes, other.releaseNotes) && EqualValues(self.developer, other.developer);
}
- (NSUInteger)hash { return self.bundleID.hash; }
- (NSComparisonResult)compareNewestFirst:(LCSVApp *)other {
    if (!self.updateDate) return other.updateDate ? NSOrderedDescending : NSOrderedSame;
    if (!other.updateDate) return NSOrderedAscending;
    return [other.updateDate compare:self.updateDate];
}
- (BOOL)matches:(NSString *)query {
    if (!query.length) return YES;
    for (NSString *value in @[self.name, self.bundleID, self.developer, self.summary]) {
        if ([value rangeOfString:query options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }
    return NO;
}
- (BOOL)isUpdateForVersion:(NSString *)version build:(NSString *)build {
    if (!self.download || !self.version.length) return NO;
    NSComparisonResult result;
    if (LCSVCompareVersions(self.version, version, &result)) {
        if (result != NSOrderedSame) return result == NSOrderedDescending;
    } else if (![self.version isEqualToString:version]) return NO;
    return LCSVCompareVersions(self.build, build, &result) && result == NSOrderedDescending;
}
- (NSString *)displayVersion { return LCSVDisplayVersion(self.version, self.build); }
@end

@implementation LCSVCatalog
@synthesize name = _name, icon = _icon, apps = _apps;
- (BOOL)hasSameContentAs:(LCSVCatalog *)other {
    return self == other || (other && EqualValues(self.name, other.name) &&
        EqualValues(self.icon, other.icon) && EqualValues(self.apps, other.apps));
}
+ (instancetype)decode:(NSData *)data address:(NSURL *)address error:(NSError **)error {
    return [self decode:data address:address systemVersion:nil error:error];
}
+ (instancetype)decode:(NSData *)data address:(NSURL *)address systemVersion:(NSString *)systemVersion error:(NSError **)error {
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
    NSMutableDictionary *dateFormatters = [NSMutableDictionary new];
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
        app.build = StringValue([row objectForKey:@"buildVersion"]);
        app.releaseNotes = StringValue([row objectForKey:@"versionDescription"]);
        BOOL compatibleLegacy = IsCompatible(row, systemVersion);
        app.download = compatibleLegacy ? ResourceURL([row objectForKey:@"downloadURL"], address) : nil;
        id date = compatibleLegacy ? [row objectForKey:@"versionDate"] : nil;
        if ([[row objectForKey:@"versions"] isKindOfClass:NSArray.class]) {
            for (id release in [row objectForKey:@"versions"]) {
                if (![release isKindOfClass:NSDictionary.class]) continue;
                NSURL *url = ResourceURL([release objectForKey:@"downloadURL"], address);
                NSString *version = StringValue([release objectForKey:@"version"]);
                if (!url || !version.length) continue;
                // Modern feeds often mirror the latest version in the legacy fields.
                app.download = nil;
                if (!IsCompatible(release, systemVersion)) { date = nil; continue; }
                NSString *build = StringValue([release objectForKey:@"buildVersion"]);
                NSString *notes = StringValue([release objectForKey:@"localizedDescription"]);
                BOOL matchesLegacy = [app.version isEqualToString:version] && (!app.build.length || [app.build isEqualToString:build]);
                if (!notes.length && matchesLegacy) notes = app.releaseNotes;
                date = [release objectForKey:@"date"];
                if (!StringValue(date).length && matchesLegacy) date = [row objectForKey:@"versionDate"];
                app.version = version;
                app.build = build;
                app.releaseNotes = notes;
                app.download = url;
                break;
            }
        }
        app.updateDate = ReleaseDate(date, dateFormatters);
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
