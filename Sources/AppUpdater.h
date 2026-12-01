#import "Store.h"

extern NSNotificationName const LCSVAppUpdateChanged;

@interface LCSVAppUpdater : NSObject
+ (instancetype)shared;
+ (void)activateAtHostStartup;
@property(nonatomic,readonly) BOOL busy, signerUnavailable;
@property(nonatomic,readonly,copy) NSString *status;
@property(nonatomic) BOOL automaticallyUpdates;
- (BOOL)canPrepareUpdate:(LCSVApp *)app;
- (NSArray<LCSVApp *> *)availableUpdates:(NSArray<LCSVApp *> *)apps;
- (void)start:(NSArray<LCSVApp *> *)apps automatic:(BOOL)automatic;
@end
