#import "Store.h"
#import <CommonCrypto/CommonDigest.h>

static NSString *const hostKey = @"LCAltStoreSourceURLs";
static NSString *const settingsKey = @"LCSourceView.settings";
static NSTimeInterval const automaticRefreshInterval = 15 * 60;
NSNotificationName const LCSVStoreChanged = @"LCSourceView.storeChanged";

@interface NSObject (LCSVHostAppGroup)
+ (NSURL *)appGroupPath;
@end

static NSUserDefaults *Defaults(void) { return NSUserDefaults.standardUserDefaults; }
static NSDictionary *Settings(void) { return [Defaults() dictionaryForKey:settingsKey] ?: @{}; }
static NSArray *HostAddresses(void) { return [Defaults() stringArrayForKey:hostKey] ?: @[]; }

static NSString *SystemVersion(void) {
    NSOperatingSystemVersion version = NSProcessInfo.processInfo.operatingSystemVersion;
    return [NSString stringWithFormat:@"%ld.%ld.%ld", (long)version.majorVersion, (long)version.minorVersion, (long)version.patchVersion];
}

NSArray<NSURL *> *LCSVInstalledDirectories(void) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *documents = [files URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSMutableArray *directories = [NSMutableArray new];
    if (documents) [directories addObject:[documents URLByAppendingPathComponent:@"Applications" isDirectory:YES]];
    Class sharedUtils = NSClassFromString(@"LCSharedUtils");
    NSURL *group = [sharedUtils respondsToSelector:@selector(appGroupPath)] ? [sharedUtils appGroupPath] : nil;
    if (!group) group = [files containerURLForSecurityApplicationGroupIdentifier:@"group.com.SideStore.SideStore"];
    if (group) [directories addObject:[group URLByAppendingPathComponent:@"LiveContainer/Applications" isDirectory:YES]];
    return directories;
}

static NSURL *CacheURL(NSString *address, BOOL native) {
    NSData *utf8 = [address dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(utf8.bytes, (CC_LONG)utf8.length, hash);
    NSMutableString *name = [NSMutableString string];
    for (unsigned i = 0; i < sizeof hash; i++) [name appendFormat:@"%02x", hash[i]];
    NSURL *root = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [root URLByAppendingPathComponent:native ? @"AltStoreSourceCache" : @"LCSourceView"];
    return [dir URLByAppendingPathComponent:[name stringByAppendingString:@".json"]];
}

@interface LCSVStore ()
@property(nonatomic,strong) NSMutableDictionary *catalogs, *errors, *inflight, *lastFetch;
@property(nonatomic,strong) dispatch_queue_t io;
@property(nonatomic,copy) NSDictionary<NSString *, NSArray<LCSVInstalledVersion *> *> *installed;
@property(nonatomic,getter=isScanningInstalled) BOOL scanningInstalled;
@property(nonatomic) BOOL rescanInstalled;
@end

@implementation LCSVStore
+ (instancetype)shared {
    static LCSVStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ store = [self new]; });
    return store;
}
- (instancetype)init {
    if ((self = [super init])) {
        _catalogs = [NSMutableDictionary new];
        _errors = [NSMutableDictionary new];
        _inflight = [NSMutableDictionary new];
        _lastFetch = [NSMutableDictionary new];
        _installed = @{};
        _io = dispatch_queue_create("LCSourceView.catalog", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}
+ (void)commitAtHostStartup {
    NSMutableDictionary *settings = Settings().mutableCopy;
    NSArray *pending = settings[@"changes"];
    if (!pending.count) return;
    [Defaults() setObject:LCSVApplyChanges(HostAddresses(), pending) forKey:hostKey];
    [settings removeObjectForKey:@"changes"];
    [Defaults() setObject:settings forKey:settingsKey];
}
- (NSArray *)addresses {
    NSDictionary *settings = Settings();
    NSArray *live = LCSVApplyChanges(HostAddresses(), settings[@"changes"]);
    NSMutableOrderedSet *sorted = [NSMutableOrderedSet orderedSetWithArray:settings[@"order"] ?: @[]];
    [sorted intersectOrderedSet:[NSOrderedSet orderedSetWithArray:live]];
    [sorted addObjectsFromArray:live];
    return sorted.array;
}
- (BOOL)hasPendingChanges { return [Settings()[@"changes"] count] > 0; }
- (LCSVCatalog *)catalogFor:(NSString *)address { return self.catalogs[address]; }
- (NSString *)errorFor:(NSString *)address { return self.errors[address]; }
- (NSString *)aliasFor:(NSString *)address { return Settings()[@"aliases"][address]; }
- (NSString *)nameFor:(NSString *)address {
    return [self aliasFor:address] ?: [self catalogFor:address].name ?: [NSURL URLWithString:address].host ?: address;
}
- (void)announce {
    [NSNotificationCenter.defaultCenter postNotificationName:LCSVStoreChanged object:self];
}
- (void)refreshInstalledApps {
    if (self.scanningInstalled) { self.rescanInstalled = YES; return; }
    self.scanningInstalled = YES;
    NSArray *directories = LCSVInstalledDirectories();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSDictionary *installed = LCSVReadInstalledApps(directories);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.scanningInstalled = NO;
            if (self.rescanInstalled) {
                self.rescanInstalled = NO;
                [self refreshInstalledApps];
                return;
            }
            if (![self.installed isEqualToDictionary:installed]) self.installed = installed;
            // A pull-to-refresh can be waiting for the scan even when the versions match.
            [self announce];
        });
    });
}
- (void)writeCache:(NSData *)data address:(NSString *)address {
    dispatch_async(self.io, ^{
        NSURL *file = CacheURL(address, NO);
        [NSFileManager.defaultManager createDirectoryAtURL:file.URLByDeletingLastPathComponent
                              withIntermediateDirectories:YES attributes:nil error:nil];
        [data writeToURL:file options:NSDataWritingAtomic error:nil];
    });
}
- (void)check:(NSString *)address completion:(LCSVLoadResult)completion {
    [self check:address previous:nil completion:completion];
}
- (void)check:(NSString *)address previous:(LCSVCatalog *)previous completion:(LCSVLoadResult)completion {
    NSURL *url = LCSVAddress(address);
    void (^decode)(NSData *, NSError *) = ^(NSData *data, NSError *error) {
        dispatch_async(self.io, ^{
            NSError *problem = error;
            LCSVCatalog *catalog = data && !problem ? [LCSVCatalog decode:data address:url systemVersion:SystemVersion() error:&problem] : nil;
            if (!catalog && !problem) problem = LCSVError(@"未收到源数据。");
            LCSVCatalog *result = [catalog hasSameContentAs:previous] ? previous : catalog;
            dispatch_async(dispatch_get_main_queue(), ^{ completion(result, data, problem); });
        });
    };
    if (!url) { decode(nil, LCSVError(@"订阅地址无效。")); return; }
    if (url.isFileURL) {
        dispatch_async(self.io, ^{
            NSError *error = nil;
            NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&error];
            decode(data, error);
        });
        return;
    }
    NSURLRequest *request = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadRevalidatingCacheData timeoutInterval:30];
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = (id)response;
        if (!error && (http.statusCode < 200 || http.statusCode >= 300))
            error = LCSVError([NSString stringWithFormat:@"HTTP %ld", (long)http.statusCode]);
        decode(data, error);
    }] resume];
}
- (BOOL)isLoading:(NSString *)address { return self.inflight[address] != nil; }
- (void)load:(NSString *)address refresh:(BOOL)refresh {
    if (self.inflight[address]) return;
    NSNumber *lastFetch = self.lastFetch[address];
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!refresh && lastFetch && now - lastFetch.doubleValue < automaticRefreshInterval) return;
    NSObject *ticket = [NSObject new];
    self.inflight[address] = ticket;
    void (^fetch)(void) = ^{
        self.lastFetch[address] = @(NSProcessInfo.processInfo.systemUptime);
        [self check:address previous:self.catalogs[address] completion:^(LCSVCatalog *catalog, NSData *data, NSError *error) {
            if (self.inflight[address] != ticket) return;
            [self.inflight removeObjectForKey:address];
            if (catalog) {
                self.catalogs[address] = catalog;
                [self writeCache:data address:address];
            }
            self.errors[address] = error.localizedDescription;
            [self announce];
        }];
    };
    if (refresh || lastFetch) { fetch(); return; }
    dispatch_async(self.io, ^{
        NSURL *native = CacheURL(address, YES), *local = CacheURL(address, NO);
        NSDate *hostDate = nil, *localDate = nil;
        [native getResourceValue:&hostDate forKey:NSURLContentModificationDateKey error:nil];
        [local getResourceValue:&localDate forKey:NSURLContentModificationDateKey error:nil];
        NSArray *paths = localDate && (!hostDate || [localDate compare:hostDate] == NSOrderedDescending)
                         ? @[local, native] : @[native, local];
        LCSVCatalog *cached = nil;
        for (NSURL *path in paths) {
            NSData *data = [NSData dataWithContentsOfURL:path];
            if (data) cached = [LCSVCatalog decode:data address:LCSVAddress(address) systemVersion:SystemVersion() error:nil];
            if (cached) break;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.inflight[address] != ticket) return;
            if (cached) self.catalogs[address] = cached;
            fetch();
            if (cached) [self announce];
        });
    });
}
- (NSError *)saveOld:(NSString *)old next:(NSString *)next alias:(NSString *)alias catalog:(LCSVCatalog *)catalog bytes:(NSData *)bytes {
    NSArray *current = self.addresses;
    BOOL changed = ![next isEqualToString:old];
    if (old && ![current containsObject:old]) return LCSVError(@"这个订阅已被移除，请返回列表。");
    if (changed && [current containsObject:next]) return LCSVError(@"此地址已经订阅。");
    if (changed && (!catalog || !bytes)) return LCSVError(@"请先检查新地址。");
    NSMutableDictionary *settings = Settings().mutableCopy;
    NSMutableDictionary *aliases = [settings[@"aliases"] mutableCopy] ?: [NSMutableDictionary new];
    NSMutableArray *order = current.mutableCopy;
    if (old) [aliases removeObjectForKey:old];
    if (alias.length) aliases[next] = alias;
    settings[@"aliases"] = aliases;
    if (changed) {
        NSDictionary *op = old ? @{@"old":old, @"new":next} : @{@"new":next};
        settings[@"changes"] = [(settings[@"changes"] ?: @[]) arrayByAddingObject:op];
        if (old) order[[order indexOfObject:old]] = next;
        else [order addObject:next];
        settings[@"order"] = order;
    }
    [Defaults() setObject:settings forKey:settingsKey];
    if (old && changed) {
        [self.inflight removeObjectForKey:old]; [self.catalogs removeObjectForKey:old];
        [self.errors removeObjectForKey:old]; [self.lastFetch removeObjectForKey:old];
    }
    if (catalog) {
        [self.inflight removeObjectForKey:next];
        [self.errors removeObjectForKey:next];
        self.lastFetch[next] = @(NSProcessInfo.processInfo.systemUptime);
        self.catalogs[next] = catalog;
        [self writeCache:bytes address:next];
    }
    [self announce];
    return nil;
}
- (void)remove:(NSString *)address {
    NSMutableDictionary *settings = Settings().mutableCopy;
    settings[@"changes"] = [(settings[@"changes"] ?: @[]) arrayByAddingObject:@{@"old":address}];
    NSMutableDictionary *aliases = [settings[@"aliases"] mutableCopy];
    [aliases removeObjectForKey:address];
    settings[@"aliases"] = aliases;
    NSMutableArray *order = self.addresses.mutableCopy;
    [order removeObject:address];
    settings[@"order"] = order;
    [Defaults() setObject:settings forKey:settingsKey];
    [self.inflight removeObjectForKey:address];
    [self.errors removeObjectForKey:address];
    [self.catalogs removeObjectForKey:address];
    [self.lastFetch removeObjectForKey:address];
    [self announce];
}
- (void)setOrder:(NSArray *)order {
    NSMutableDictionary *settings = Settings().mutableCopy;
    settings[@"order"] = order;
    [Defaults() setObject:settings forKey:settingsKey];
}
@end
