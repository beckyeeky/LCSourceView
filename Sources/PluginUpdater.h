#import "PluginInstaller.h"

extern NSNotificationName const LCSVPluginUpdateChanged;

@interface LCSVPluginUpdater : NSObject
+ (instancetype)shared;
@property(nonatomic,readonly,copy) NSArray<LCSVInstalledTweak *> *tweaks;
@property(nonatomic,readonly,copy) NSArray<LCSVInstalledTweak *> *availableUpdates;
@property(nonatomic,readonly,copy) NSArray<NSString *> *subscriptions;
@property(nonatomic,readonly,copy) NSDictionary<NSString *, NSString *> *subscriptionStatus;
@property(nonatomic,readonly,copy) NSString *status;
@property(nonatomic,readonly) BOOL busy, installing;
@property(nonatomic) BOOL automaticallyChecks;
@property(nonatomic) BOOL includesAdditionalTweaks;
- (void)refreshRemovedTweaks;
- (void)startAutomaticChecks;
- (BOOL)addSubscription:(NSString *)input;
- (void)removeSubscription:(NSString *)repository;
- (void)checkManually:(BOOL)manual;
- (void)install:(NSArray<LCSVInstalledTweak *> *)tweaks;
@end
