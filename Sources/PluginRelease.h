#import <Foundation/Foundation.h>

#define LCSV_PLUGIN_VERSION "1.0.0"

@interface LCSVPluginRelease : NSObject {
    NSString *_tag, *_notes, *_digest;
    NSURL *_url;
    NSUInteger _size;
}
@property(nonatomic,readonly,copy) NSString *tag, *notes, *digest;
@property(nonatomic,readonly,strong) NSURL *url;
@property(nonatomic,readonly) NSUInteger size;
// A valid current or older release returns nil with no error.
+ (instancetype)newerRelease:(id)json current:(NSString *)current error:(NSError **)error;
@end
