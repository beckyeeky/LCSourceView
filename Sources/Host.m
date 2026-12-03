#import "Browser.h"
#import "AppUpdater.h"
#import "PluginInstaller.h"
#import "PluginUpdater.h"

// Selectors exported by LiveContainer's NSUserDefaults category (utils.h).
@interface NSUserDefaults (LCSVHostState)
+ (bool)isLiveProcess;
+ (NSString *)lcGuestAppId;
+ (NSBundle *)lcMainBundle;
@end

static UINavigationController *SourceNavigation(UIViewController *controller, NSString *title, BOOL sourceTab) {
    if (!controller.isViewLoaded || !controller.view.window || controller.view.hidden) return nil;
    if ([controller isKindOfClass:UITabBarController.class]) {
        UITabBarController *tabs = (id)controller;
        BOOL selectedSource = [tabs.tabBar.selectedItem.title isEqual:title] || [tabs.selectedViewController.tabBarItem.title isEqual:title];
        return SourceNavigation(tabs.selectedViewController, title, selectedSource);
    }
    if ([controller isKindOfClass:UINavigationController.class]) {
        UINavigationController *nav = (id)controller;
        UIViewController *top = nav.topViewController;
        if (nav.viewControllers.count == 1 &&
            ([top.navigationItem.title isEqual:title] || [nav.navigationBar.topItem.title isEqual:title] ||
             (sourceTab && !top.navigationItem.title.length && !nav.navigationBar.topItem.title.length))) return nav;
        return nil;
    }
    for (UIViewController *child in controller.childViewControllers) {
        UINavigationController *found = SourceNavigation(child, title, sourceTab);
        if (found) return found;
    }
    return nil;
}

@interface LCSVMount : NSObject
@property(nonatomic,weak) UINavigationController *host;
@property(nonatomic,strong) UINavigationController *browser;
@property(nonatomic,strong) UIButton *entry;
@property(nonatomic,copy) NSArray *lastHostURLs;
@property(nonatomic) BOOL native, originalBarHidden;
@end

@implementation LCSVMount
- (void)detach {
    [self.browser willMoveToParentViewController:nil];
    [self.browser.view removeFromSuperview];
    [self.browser removeFromParentViewController];
    if (self.browser) [self.host setNavigationBarHidden:self.originalBarHidden animated:NO];
    self.browser = nil;
    [self.entry removeFromSuperview]; self.entry = nil;
    self.host = nil;
}
- (void)attach:(UINavigationController *)host {
    self.host = host;
    UIViewController *owner = host.topViewController;
    UIView *surface = owner.view;
    if (self.native) {
        UIButton *entry = [UIButton buttonWithType:UIButtonTypeSystem];
        UIButtonConfiguration *style = UIButtonConfiguration.filledButtonConfiguration;
        style.title = @"源浏览器"; style.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        entry.configuration = style;
        [entry addTarget:self action:@selector(openBrowser) forControlEvents:UIControlEventTouchUpInside];
        entry.translatesAutoresizingMaskIntoConstraints = NO;
        [surface addSubview:entry];
        [NSLayoutConstraint activateConstraints:@[
            [entry.trailingAnchor constraintEqualToAnchor:surface.safeAreaLayoutGuide.trailingAnchor constant:-16],
            [entry.bottomAnchor constraintEqualToAnchor:surface.safeAreaLayoutGuide.bottomAnchor constant:-12]
        ]];
        self.entry = entry;
        return;
    }
    LCSVBrowser *root = [[LCSVBrowser alloc] initWithAddress:nil];
    __weak LCSVMount *weakSelf = self;
    root.showOriginal = ^{ [weakSelf toggleNative:YES]; };
    self.browser = [[UINavigationController alloc] initWithRootViewController:root];
    self.originalBarHidden = host.isNavigationBarHidden;
    [host setNavigationBarHidden:YES animated:NO];
    [owner addChildViewController:self.browser];
    UIView *view = self.browser.view;
    view.frame = surface.bounds;
    view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [surface addSubview:view];
    [self.browser didMoveToParentViewController:owner];
}
- (void)toggleNative:(BOOL)native {
    UINavigationController *host = self.host;
    if (!host) return;
    self.native = native;
    [self detach];
    [self attach:host];
}
- (void)openBrowser { [self toggleNative:NO]; }
- (void)tick {
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    NSString *title = [NSBundle.mainBundle localizedStringForKey:@"lc.tabView.sources" value:@"Sources" table:nil];
    UINavigationController *found = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.hidden || window.windowLevel != UIWindowLevelNormal) continue;
            found = SourceNavigation(window.rootViewController, title, NO);
            if (found) break;
        }
        if (found) break;
    }
    if (!found && (self.browser.presentedViewController.viewIfLoaded.window ||
                   self.browser.topViewController.presentedViewController.viewIfLoaded.window)) return;
    if (found != self.host || (!found && (self.browser || self.entry))) {
        [self detach];
        if (found) [self attach:found];
    }
    if (found && self.browser) {
        if (!found.isNavigationBarHidden) [found setNavigationBarHidden:YES animated:NO];
        NSArray *urls = [NSUserDefaults.standardUserDefaults stringArrayForKey:@"LCAltStoreSourceURLs"] ?: @[];
        if (![self.lastHostURLs isEqual:urls]) {
            self.lastHostURLs = urls;
            [NSNotificationCenter.defaultCenter postNotificationName:LCSVStoreChanged object:LCSVStore.shared];
        }
    }
}
@end

__attribute__((constructor)) static void LCSVStart(void) {
    @autoreleasepool {
        Class defaults = NSUserDefaults.class;
        if (![defaults respondsToSelector:@selector(isLiveProcess)] || ![defaults respondsToSelector:@selector(lcGuestAppId)] ||
            ![defaults respondsToSelector:@selector(lcMainBundle)] || [defaults isLiveProcess] || [defaults lcGuestAppId]) return;
        NSBundle *host = [defaults lcMainBundle];
        if (![host.bundlePath isEqualToString:NSBundle.mainBundle.bundlePath] ||
            ![host.infoDictionary[@"CFBundleShortVersionString"] hasPrefix:@"3.8."] || !NSClassFromString(@"LCUtils")) return;
        // TweakLoader runs before LiveContainerSwiftUIMain, before the source model snapshots defaults.
        LCSVRecordLoadedPlugin();
        [LCSVStore commitAtHostStartup];
        [LCSVAppUpdater activateAtHostStartup];
        dispatch_async(dispatch_get_main_queue(), ^{
            [LCSVPluginUpdater.shared startAutomaticChecks];
            LCSVMount *mount = [LCSVMount new];
            NSTimer *timer = [NSTimer timerWithTimeInterval:0.4 repeats:YES block:^(NSTimer *t) { [mount tick]; }];
            timer.tolerance = 0.1;
            [NSRunLoop.mainRunLoop addTimer:timer forMode:NSDefaultRunLoopMode];
        });
    }
}
