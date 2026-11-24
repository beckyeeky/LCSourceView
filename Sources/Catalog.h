#import <Foundation/Foundation.h>

@interface LCSVApp : NSObject {
    NSString *_name, *_bundleID, *_version, *_summary, *_fullDescription, *_developer;
    NSURL *_download, *_icon;
}
@property(nonatomic,copy) NSString *name, *bundleID, *version, *summary, *fullDescription, *developer;
@property(nonatomic,strong) NSURL *download, *icon;
- (BOOL)matches:(NSString *)query;
@end

@interface LCSVCatalog : NSObject {
    NSString *_name;
    NSURL *_icon;
    NSArray<LCSVApp *> *_apps;
}
@property(nonatomic,copy) NSString *name;
@property(nonatomic,strong) NSURL *icon;
@property(nonatomic,copy) NSArray<LCSVApp *> *apps;
+ (instancetype)decode:(NSData *)data address:(NSURL *)address error:(NSError **)error;
@end

NSError *LCSVError(NSString *message);
NSURL *LCSVAddress(NSString *input);
// Apply changes to the current host list, preserving unrelated native edits.
NSArray<NSString *> *LCSVApplyChanges(NSArray<NSString *> *original, NSArray<NSDictionary *> *changes);
