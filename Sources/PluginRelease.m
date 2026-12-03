#import "PluginRelease.h"
#import "Catalog.h"

NSString *const LCSVSelfRepository = @"beckyeeky/LCSourceView";
NSString *const LCSVGridRepository = @"Kan9e/LCGridLayout";
NSString *const LCSVFloatingRepository = @"dompling/LC-SS-widget-export";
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
NSString *LCSVPluginRepositoryFromInput(NSString *input) {
    NSString *text = [input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([text.lowercaseString hasPrefix:@"github.com/"]) text = [@"https://" stringByAppendingString:text];
    if ([text containsString:@"://"]) {
        NSURLComponents *url = [NSURLComponents componentsWithString:text];
        if (![url.scheme.lowercaseString isEqual:@"https"] || ![url.host.lowercaseString isEqual:@"github.com"] ||
            url.user || url.password || url.port || [url.percentEncodedPath containsString:@"%"]) return nil;
        NSArray<NSString *> *parts = [url.path componentsSeparatedByString:@"/"];
        if (parts.count < 3) return nil;
        text = [NSString stringWithFormat:@"%@/%@", [parts objectAtIndex:1], [parts objectAtIndex:2]];
    }
    while ([text hasSuffix:@"/"]) text = [text substringToIndex:text.length - 1];
    if ([text hasSuffix:@".git"]) text = [text substringToIndex:text.length - 4];
    return LCSVPluginRepositoryIsValid(text) ? text : nil;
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
    return [self resolveRelease:json current:current repository:repo assetStems:stem ? @[stem] : @[]
                 allowUnmatched:NO error:error];
}

+ (instancetype)newerRelease:(id)json current:(NSString *)current repository:(NSString *)repo
                  assetStems:(NSArray<NSString *> *)stems error:(NSError **)error {
    BOOL pinned = [repo isEqual:LCSVSelfRepository] || [repo isEqual:LCSVGridRepository];
    return [self resolveRelease:json current:current repository:repo assetStems:stems allowUnmatched:!pinned error:error];
}

+ (instancetype)matchingRelease:(id)json repository:(NSString *)repo assetStems:(NSArray<NSString *> *)stems {
    return [self resolveRelease:json current:nil repository:repo assetStems:stems allowUnmatched:NO error:NULL];
}

+ (NSString *)formalTagFromJSON:(id)json {
    if (![json isKindOfClass:NSDictionary.class]) return nil;
    NSString *tag = [json objectForKey:@"tag_name"];
    return IsReleaseTag(tag) && [[json objectForKey:@"draft"] isEqual:@(NO)] &&
        [[json objectForKey:@"prerelease"] isEqual:@(NO)] ? tag : nil;
}

+ (instancetype)resolveRelease:(id)json current:(NSString *)current repository:(NSString *)repo
                     assetStems:(NSArray<NSString *> *)stems allowUnmatched:(BOOL)allowUnmatched error:(NSError **)error {
    NSDictionary *release = [json isKindOfClass:NSDictionary.class] ? json : nil;
    NSString *tag = [self formalTagFromJSON:release];
    NSComparisonResult order = NSOrderedDescending;
    if (!tag || !LCSVPluginRepositoryIsValid(repo) ||
        (current.length && !LCSVPluginCompareVersions(repo, tag, current, &order))) {
        if (error) *error = LCSVError(@"无法识别正式发布版本。");
        return nil;
    }
    if (order != NSOrderedDescending) return nil;

    NSArray *assets = [release objectForKey:@"assets"];
    LCSVPluginRelease *best = nil;
    NSUInteger bestRank = NSUIntegerMax, bestCount = 0;
    for (id asset in [assets isKindOfClass:NSArray.class] ? assets : @[]) {
        if (![asset isKindOfClass:NSDictionary.class]) continue;
        NSString *name = [asset objectForKey:@"name"];
        if (![name isKindOfClass:NSString.class] || !IsSafeComponent(name) || ![name.pathExtension isEqual:@"dylib"]) continue;
        NSString *assetStem = nil;
        NSString *assetVersion = LCSVPluginFilenameVersion(name, &assetStem);
        NSUInteger rank = stems.count * 2;
        for (NSUInteger index = 0; index < stems.count; index++) {
            NSString *stem = [stems objectAtIndex:index];
            if (LCSVCompareVersions(tag, assetVersion, &order) && order == NSOrderedSame &&
                [assetStem caseInsensitiveCompare:stem] == NSOrderedSame) { rank = index * 2; break; }
            if ([name.stringByDeletingPathExtension caseInsensitiveCompare:stem] == NSOrderedSame) { rank = index * 2 + 1; break; }
        }
        if ((!allowUnmatched && rank == stems.count * 2) || rank > bestRank) continue;
        NSString *digest = [asset objectForKey:@"digest"];
        NSNumber *size = [asset objectForKey:@"size"];
        if (!IsAssetURL([asset objectForKey:@"browser_download_url"], repo, tag, name) ||
            ![size isKindOfClass:NSNumber.class] || size.longLongValue <= 0 || size.longLongValue > (long long)LCSVMaxPluginSize ||
            ![digest isKindOfClass:NSString.class] || ![digest hasPrefix:@"sha256:"]) continue;
        NSString *hex = ValidatedHex([digest substringFromIndex:7]);
        if (!hex) continue;
        LCSVPluginRelease *candidate = [self releaseWithTag:tag repository:repo asset:name digest:hex
                                                      size:size.unsignedIntegerValue notes:[release objectForKey:@"body"]];
        if (rank < bestRank) { best = candidate; bestRank = rank; bestCount = 1; }
        else bestCount++;
    }
    if (bestCount == 1) return best;
    if (error) *error = LCSVError(bestCount ? @"Release 有多个匹配的 dylib，无法自动选择。" : @"Release 缺少匹配且可校验的 dylib。");
    return nil;
}

+ (instancetype)gridRelease:(NSString *)tag current:(NSString *)current checksums:(NSString *)checksums error:(NSError **)error {
    NSComparisonResult order = NSOrderedDescending;
    if (!IsReleaseTag(tag) || (current.length && !LCSVPluginCompareVersions(LCSVGridRepository, tag, current, &order))) {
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
