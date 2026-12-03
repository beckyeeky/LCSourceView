#import "PluginRelease.h"
#import "Catalog.h"

NSString *const LCSVSelfRepository = @"beckyeeky/LCSourceView";
NSString *const LCSVGridRepository = @"Kan9e/LCGridLayout";
NSUInteger const LCSVMaxPluginSize = 64 * 1024 * 1024;

static BOOL IsSafeComponent(NSString *name) {
    return name.length && name.length <= 150 && ![name hasPrefix:@"."] &&
        [name rangeOfString:@"[^A-Za-z0-9_.+-]" options:NSRegularExpressionSearch].location == NSNotFound;
}

BOOL LCSVPluginRepositoryIsValid(NSString *repository) {
    NSArray<NSString *> *names = [repository componentsSeparatedByString:@"/"];
    return names.count == 2 && IsSafeComponent(names.firstObject) && IsSafeComponent(names.lastObject) &&
        ![repository containsString:@"+"];
}
BOOL LCSVPluginStemIsValid(NSString *stem) { return IsSafeComponent(stem); }

NSString *LCSVPluginFilenameVersion(NSString *filename, NSString **stem) {
    NSString *base = filename.lastPathComponent.stringByDeletingPathExtension;
    NSRange suffix = [base rangeOfString:@"[_-][vV]?[0-9]+(\\.[0-9]+)*$" options:NSRegularExpressionSearch];
    if (stem) *stem = suffix.location != NSNotFound ? [base substringToIndex:suffix.location] : base;
    return suffix.location == NSNotFound ? nil : [base substringFromIndex:suffix.location + 1];
}

static BOOL IsReleaseTag(NSString *tag) {
    return [tag isKindOfClass:NSString.class] && tag.length <= 64 &&
        [tag rangeOfString:@"^[vV]?[0-9]+(\\.[0-9]+)*$" options:NSRegularExpressionSearch].location != NSNotFound &&
        [tag rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location == NSNotFound;
}

BOOL LCSVPluginCompareVersions(NSString *repo, NSString *release, NSString *local, NSComparisonResult *order) {
    if (!LCSVCompareVersions(release, local, order)) return NO;
    if (repo.length && [repo caseInsensitiveCompare:LCSVGridRepository] == NSOrderedSame &&
        [release containsString:@"."] != [local containsString:@"."]) {
        // LCGridLayout switched from integer tags such as v24 to dotted releases.
        *order = [release containsString:@"."] ? NSOrderedDescending : NSOrderedAscending;
    }
    return YES;
}

static NSString *ValidatedHex(NSString *value) {
    if (![value isKindOfClass:NSString.class] || value.length != 64 ||
        [value rangeOfString:@"[^0-9a-fA-F]" options:NSRegularExpressionSearch].location != NSNotFound) return nil;
    return value.lowercaseString;
}

static NSString *AssetURL(NSString *repo, NSString *tag, NSString *name) {
    NSURLComponents *url = [NSURLComponents new];
    url.scheme = @"https";
    url.host = @"github.com";
    url.path = [NSString stringWithFormat:@"/%@/releases/download/%@/%@", repo, tag, name];
    return url.string;
}

static BOOL IsAssetURL(id value, NSString *repo, NSString *tag, NSString *name) {
    if (![value isKindOfClass:NSString.class]) return NO;
    NSURLComponents *url = [NSURLComponents componentsWithString:value];
    if (![url.scheme isEqual:@"https"] || ![url.host isEqual:@"github.com"] ||
        url.port || url.user || url.password || url.query || url.fragment) return NO;
    NSString *prefix = [NSString stringWithFormat:@"/%@/", repo];
    NSString *path = url.path;
    return path.length > prefix.length &&
        [[path substringToIndex:prefix.length] caseInsensitiveCompare:prefix] == NSOrderedSame &&
        [[path substringFromIndex:prefix.length] isEqual:[NSString stringWithFormat:@"releases/download/%@/%@", tag, name]];
}

@implementation LCSVPluginRelease
@synthesize tag = _tag, notes = _notes, digest = _digest, url = _url, size = _size, assetName = _assetName;

+ (instancetype)releaseWithTag:(NSString *)tag repository:(NSString *)repo asset:(NSString *)asset
                         digest:(NSString *)digest size:(NSUInteger)size notes:(NSString *)notes {
    LCSVPluginRelease *release = [self new];
    release->_tag = [tag copy];
    release->_assetName = [asset copy];
    release->_url = [NSURL URLWithString:AssetURL(repo, tag, asset)];
    release->_notes = [notes isKindOfClass:NSString.class] ? [notes copy] : @"";
    release->_digest = [digest copy];
    release->_size = size;
    return release;
}

+ (instancetype)newerRelease:(id)json current:(NSString *)current error:(NSError **)error {
    return [self newerRelease:json current:current repository:LCSVSelfRepository assetStem:@"LCSourceView" error:error];
}

+ (instancetype)newerRelease:(id)json current:(NSString *)current repository:(NSString *)repo
                   assetStem:(NSString *)stem error:(NSError **)error {
    NSDictionary *release = [json isKindOfClass:NSDictionary.class] ? json : nil;
    NSString *tag = [release objectForKey:@"tag_name"];
    NSComparisonResult order;
    if (!IsReleaseTag(tag) || !LCSVPluginRepositoryIsValid(repo) || !LCSVPluginStemIsValid(stem) ||
        !LCSVPluginCompareVersions(repo, tag, current, &order) ||
        ![[release objectForKey:@"draft"] isEqual:@(NO)] || ![[release objectForKey:@"prerelease"] isEqual:@(NO)]) {
        if (error) *error = LCSVError(@"无法识别正式发布版本。");
        return nil;
    }
    if (order != NSOrderedDescending) return nil;

    NSArray *assets = [release objectForKey:@"assets"];
    LCSVPluginRelease *stable = nil, *versioned = nil;
    for (id asset in [assets isKindOfClass:NSArray.class] ? assets : @[]) {
        if (![asset isKindOfClass:NSDictionary.class]) continue;
        NSString *name = [asset objectForKey:@"name"];
        if (![name isKindOfClass:NSString.class] || !IsSafeComponent(name) || ![name.pathExtension isEqual:@"dylib"]) continue;
        NSString *assetStem = nil;
        NSString *assetVersion = LCSVPluginFilenameVersion(name, &assetStem);
        if (![name.stringByDeletingPathExtension isEqual:stem] &&
            !([assetStem isEqual:stem] && LCSVCompareVersions(tag, assetVersion, &order) && order == NSOrderedSame)) continue;
        NSString *digest = [asset objectForKey:@"digest"];
        NSNumber *size = [asset objectForKey:@"size"];
        if (!IsAssetURL([asset objectForKey:@"browser_download_url"], repo, tag, name) ||
            ![size isKindOfClass:NSNumber.class] || size.longLongValue <= 0 || size.longLongValue > (long long)LCSVMaxPluginSize ||
            ![digest isKindOfClass:NSString.class] || ![digest hasPrefix:@"sha256:"]) continue;
        NSString *hex = ValidatedHex([digest substringFromIndex:7]);
        if (!hex) continue;
        LCSVPluginRelease *candidate = [self releaseWithTag:tag repository:repo asset:name digest:hex
                                                      size:size.unsignedIntegerValue notes:[release objectForKey:@"body"]];
        if ([name.stringByDeletingPathExtension isEqual:stem]) stable = candidate;
        else if (versioned) {
            if (error) *error = LCSVError(@"发现多个同版本 dylib，请填写完整附件名。");
            return nil;
        } else versioned = candidate;
    }
    LCSVPluginRelease *candidate = versioned ?: stable;
    if (!candidate && error) *error = LCSVError(@"新版缺少匹配且可校验的 dylib 附件。");
    return candidate;
}

+ (instancetype)gridRelease:(NSString *)tag current:(NSString *)current checksums:(NSString *)checksums error:(NSError **)error {
    NSComparisonResult order;
    if (!IsReleaseTag(tag) || !LCSVPluginCompareVersions(LCSVGridRepository, tag, current, &order)) {
        if (error) *error = LCSVError(@"无法识别 LCGridLayout 正式版本。");
        return nil;
    }
    if (order != NSOrderedDescending) return nil;
    NSString *version = [tag.lowercaseString hasPrefix:@"v"] ? [tag substringFromIndex:1] : tag;
    NSString *name = [NSString stringWithFormat:@"LCGridLayout_v%@.dylib", version];
    NSString *hex = nil;
    for (NSString *line in [checksums componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        if (line.length <= 65) continue;
        unichar separator = [line characterAtIndex:64];
        if (separator != ' ' && separator != '\t') continue;
        NSString *filename = [[line substringFromIndex:65] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([filename hasPrefix:@"*"]) filename = [filename substringFromIndex:1];
        if (![filename isEqual:name]) continue;
        NSString *digest = ValidatedHex([line substringToIndex:64]);
        if (!digest || (hex && ![digest isEqual:hex])) { hex = nil; break; }
        hex = digest;
    }
    if (hex) return [self releaseWithTag:tag repository:LCSVGridRepository asset:name digest:hex size:0 notes:nil];
    if (error) *error = LCSVError(@"LCGridLayout 正式发布缺少匹配的 SHA-256。");
    return nil;
}
@end
