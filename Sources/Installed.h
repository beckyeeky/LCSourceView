#import <Foundation/Foundation.h>

@class LCSVApp;

@interface LCSVInstalledVersion : NSObject {
    NSString *_version, *_build;
    NSURL *_bundleURL;
}
@property(nonatomic,copy,readonly) NSString *version, *build;
@property(nonatomic,readonly,copy) NSURL *bundleURL;
- (NSString *)displayVersion;
@end

NSDictionary<NSString *, NSArray<LCSVInstalledVersion *> *> *LCSVReadInstalledApps(NSArray<NSURL *> *directories);
NSString *LCSVInstalledVersionText(NSArray<LCSVInstalledVersion *> *versions);
BOOL LCSVHasUpdate(LCSVApp *app, NSArray<LCSVInstalledVersion *> *versions);

NSArray<LCSVApp *> *LCSVPreferredUpdates(NSArray<LCSVApp *> *apps, NSDictionary<NSString *, NSArray<LCSVInstalledVersion *> *> *installed);
