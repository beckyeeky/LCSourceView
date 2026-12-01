#import <UIKit/UIKit.h>
#import "Catalog.h"
#import "Installed.h"

// Shared icon loading for source rows and application rows.
@interface LCSVIconView : UIImageView
- (void)load:(NSURL *)url placeholder:(NSString *)symbol;
@end

@interface LCSVAppCell : UITableViewCell
- (void)showApp:(LCSVApp *)app installed:(NSArray<LCSVInstalledVersion *> *)installed
         update:(BOOL)update title:(NSString *)action enabled:(BOOL)enabled install:(void (^)(LCSVApp *))install;
@end
