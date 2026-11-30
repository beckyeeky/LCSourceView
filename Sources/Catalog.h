#import <Foundation/Foundation.h>

@interface LCSVApp : NSObject {
    NSString *_name, *_bundleID, *_version, *_build, *_releaseNotes, *_summary, *_fullDescription, *_developer;
    NSURL *_download, *_icon;
    NSDate *_updateDate;
}
@property(nonatomic,copy) NSString *name, *bundleID, *version, *summary, *fullDescription, *developer;
@property(nonatomic,copy) NSString *build, *releaseNotes;
@property(nonatomic,strong) NSURL *download, *icon;
@property(nonatomic,copy) NSDate *updateDate;
- (NSComparisonResult)compareNewestFirst:(LCSVApp *)other;
- (BOOL)matches:(NSString *)query;
- (BOOL)isUpdateForVersion:(NSString *)version build:(NSString *)build;
- (NSString *)displayVersion;
@end

@interface LCSVCatalog : NSObject {
    NSString *_name;
    NSURL *_icon;
    NSArray<LCSVApp *> *_apps;
}
@property(nonatomic,copy) NSString *name;
@property(nonatomic,strong) NSURL *icon;
@property(nonatomic,copy) NSArray<LCSVApp *> *apps;
- (BOOL)hasSameContentAs:(LCSVCatalog *)other;
+ (instancetype)decode:(NSData *)data address:(NSURL *)address error:(NSError **)error;
+ (instancetype)decode:(NSData *)data address:(NSURL *)address systemVersion:(NSString *)systemVersion error:(NSError **)error;
@end

NSError *LCSVError(NSString *message);
NSURL *LCSVAddress(NSString *input);
BOOL LCSVCompareVersions(NSString *left, NSString *right, NSComparisonResult *result);
NSString *LCSVDisplayVersion(NSString *version, NSString *build);
// Apply changes to the current host list, preserving unrelated native edits.
NSArray<NSString *> *LCSVApplyChanges(NSArray<NSString *> *original, NSArray<NSDictionary *> *changes);
