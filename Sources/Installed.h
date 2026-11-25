#import <Foundation/Foundation.h>

@interface LCSVInstalledVersion : NSObject {
    NSString *_version, *_build;
}
@property(nonatomic,copy,readonly) NSString *version, *build;
- (NSString *)displayVersion;
@end

NSDictionary<NSString *, NSArray<LCSVInstalledVersion *> *> *LCSVReadInstalledApps(NSArray<NSURL *> *directories);
NSString *LCSVInstalledVersionText(NSArray<LCSVInstalledVersion *> *versions);
