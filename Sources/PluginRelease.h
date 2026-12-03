#import <Foundation/Foundation.h>

#define LCSV_PLUGIN_VERSION "1.2.1"
extern NSString *const LCSVSelfRepository;
extern NSString *const LCSVGridRepository;
extern NSString *const LCSVFloatingRepository;
extern NSUInteger const LCSVMaxPluginSize;

BOOL LCSVPluginRepositoryIsValid(NSString *repository);
NSString *LCSVPluginRepositoryFromInput(NSString *input);
BOOL LCSVPluginStemIsValid(NSString *stem);
NSString *LCSVPluginFilenameVersion(NSString *filename, NSString **stem);
BOOL LCSVPluginCompareVersions(NSString *repo, NSString *release, NSString *local, NSComparisonResult *order);

@interface LCSVPluginRelease : NSObject {
    NSString *_tag, *_notes, *_digest, *_assetName;
    NSURL *_url;
    NSUInteger _size;
}
@property(nonatomic,readonly,copy) NSString *tag, *notes, *digest, *assetName;
@property(nonatomic,readonly,strong) NSURL *url;
@property(nonatomic,readonly) NSUInteger size;
// A valid current or older release returns nil with no error.
+ (instancetype)newerRelease:(id)json current:(NSString *)current error:(NSError **)error;
+ (instancetype)newerRelease:(id)json current:(NSString *)current repository:(NSString *)repo
                   assetStem:(NSString *)stem error:(NSError **)error;
+ (instancetype)newerRelease:(id)json current:(NSString *)current repository:(NSString *)repo
                  assetStems:(NSArray<NSString *> *)stems error:(NSError **)error;
+ (instancetype)gridRelease:(NSString *)tag current:(NSString *)current checksums:(NSString *)checksums error:(NSError **)error;
@end
