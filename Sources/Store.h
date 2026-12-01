#import "Catalog.h"
#import "Installed.h"

typedef void (^LCSVLoadResult)(LCSVCatalog *catalog, NSData *bytes, NSError *error);

@interface LCSVStore : NSObject
+ (instancetype)shared;
+ (void)commitAtHostStartup;
@property(nonatomic,readonly) NSArray<NSString *> *addresses;
@property(nonatomic,readonly) BOOL hasPendingChanges;
@property(nonatomic,readonly,copy) NSDictionary<NSString *, NSArray<LCSVInstalledVersion *> *> *installed;
@property(nonatomic,readonly,getter=isScanningInstalled) BOOL scanningInstalled;
- (NSString *)nameFor:(NSString *)address;
- (LCSVCatalog *)catalogFor:(NSString *)address;
- (NSString *)aliasFor:(NSString *)address;
- (NSString *)errorFor:(NSString *)address;
- (BOOL)isLoading:(NSString *)address;
- (void)load:(NSString *)address refresh:(BOOL)refresh;
- (void)refreshInstalledApps;
- (void)check:(NSString *)address completion:(LCSVLoadResult)completion;
- (NSError *)saveOld:(NSString *)old next:(NSString *)next alias:(NSString *)alias catalog:(LCSVCatalog *)catalog bytes:(NSData *)bytes;
- (void)remove:(NSString *)address;
- (void)setOrder:(NSArray<NSString *> *)order;
@end
extern NSNotificationName const LCSVStoreChanged;
NSArray<NSURL *> *LCSVInstalledDirectories(void);
