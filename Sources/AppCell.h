#import <UIKit/UIKit.h>
#import "Catalog.h"

// Shared icon loading for source rows and application rows.
@interface LCSVIconView : UIImageView
- (void)load:(NSURL *)url placeholder:(NSString *)symbol;
@end

@interface LCSVAppCell : UITableViewCell
- (void)showApp:(LCSVApp *)app install:(void (^)(LCSVApp *))install;
@end
