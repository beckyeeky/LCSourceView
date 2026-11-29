#import "PluginRelease.h"

extern NSNotificationName const LCSVPluginUpdateChanged;

@interface LCSVPluginUpdater : NSObject
+ (instancetype)shared;
@property(nonatomic,readonly) LCSVPluginRelease *availableRelease;
@property(nonatomic,readonly) NSString *status;
@property(nonatomic,readonly) BOOL busy, needsRestart;
@property(nonatomic) BOOL automaticallyChecks;
- (void)checkManually:(BOOL)manual;
- (void)install:(LCSVPluginRelease *)release;
@end
