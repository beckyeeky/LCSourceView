#import "PluginRelease.h"
#import "Catalog.h"

@implementation LCSVPluginRelease
@synthesize tag = _tag, notes = _notes, digest = _digest, url = _url, size = _size;

+ (instancetype)newerRelease:(id)json current:(NSString *)current error:(NSError **)error {
    NSDictionary *release = [json isKindOfClass:NSDictionary.class] ? json : nil;
    NSString *tag = [release objectForKey:@"tag_name"];
    NSComparisonResult order;
    if (![tag isKindOfClass:NSString.class] || ![tag hasPrefix:@"v"] ||
        !LCSVCompareVersions(tag, current, &order) ||
        ![[release objectForKey:@"draft"] isEqual:@(NO)] || ![[release objectForKey:@"prerelease"] isEqual:@(NO)]) {
        if (error) *error = LCSVError(@"无法识别插件的正式发布版本。");
        return nil;
    }
    if (order != NSOrderedDescending) return nil;

    NSString *url = [NSString stringWithFormat:@"https://github.com/beckyeeky/LCSourceView/releases/download/%@/LCSourceView.dylib", tag];
    NSArray *assets = [release objectForKey:@"assets"];
    for (id asset in [assets isKindOfClass:NSArray.class] ? assets : @[]) {
        if (![asset isKindOfClass:NSDictionary.class] || ![[asset objectForKey:@"name"] isEqual:@"LCSourceView.dylib"] ||
            ![[asset objectForKey:@"browser_download_url"] isEqual:url]) continue;
        NSString *digest = [asset objectForKey:@"digest"];
        NSNumber *size = [asset objectForKey:@"size"];
        if (![size isKindOfClass:NSNumber.class] || size.longLongValue <= 0 || size.longLongValue > 16 * 1024 * 1024 ||
            ![digest isKindOfClass:NSString.class] || digest.length != 71 || ![digest hasPrefix:@"sha256:"]) continue;
        NSString *hex = [digest substringFromIndex:7];
        if ([hex rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet]].location != NSNotFound) continue;
        LCSVPluginRelease *result = [self new];
        result->_tag = [tag copy];
        id notes = [release objectForKey:@"body"];
        result->_notes = [notes isKindOfClass:NSString.class] ? [notes copy] : @"";
        result->_digest = [hex copy];
        result->_url = [NSURL URLWithString:url];
        result->_size = size.unsignedIntegerValue;
        return result;
    }
    if (error) *error = LCSVError(@"新版缺少可校验的 LCSourceView.dylib。");
    return nil;
}
@end
