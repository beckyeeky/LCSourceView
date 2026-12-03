#import <UIKit/UIKit.h>
#import "PluginUpdater.h"

@interface LCSVTweakBrowser : UITableViewController
@end

void LCSVConfirmTweakUpdates(UIViewController *controller, NSArray<LCSVInstalledTweak *> *tweaks);
