#import <Foundation/Foundation.h>

@class LCSVApp;

@interface LCSVInstalledVersion : NSObject {
    NSString *_version, *_build;
}
@property(nonatomic,copy,readonly) NSString *version, *build;
- (NSString *)displayVersion;
@end

NSDictionary<NSString *, NSArray<LCSVInstalledVersion *> *> *LCSVReadInstalledApps(NSArray<NSURL *> *directories);
NSString *LCSVInstalledVersionText(NSArray<LCSVInstalledVersion *> *versions);
BOOL LCSVHasUpdate(LCSVApp *app, NSArray<LCSVInstalledVersion *> *versions);
