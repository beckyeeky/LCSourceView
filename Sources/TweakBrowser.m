#import "TweakBrowser.h"

void LCSVConfirmTweakUpdates(UIViewController *controller, NSArray<LCSVInstalledTweak *> *tweaks) {
    LCSVPluginUpdater *updater = LCSVPluginUpdater.shared;
    if (!tweaks.count || updater.busy) return;
    NSArray *available = updater.availableUpdates;
    for (LCSVInstalledTweak *tweak in tweaks) if (![available containsObject:tweak]) return;
    NSMutableArray *details = [NSMutableArray new];
    for (LCSVInstalledTweak *tweak in tweaks) {
        [details addObject:[NSString stringWithFormat:@"%@\n%@ · %@ → %@", tweak.location, tweak.repository,
                            tweak.localVersion, tweak.availableRelease.tag]];
    }
    if (tweaks.count == 1 && tweaks.firstObject.availableRelease.notes.length) [details addObject:tweaks.firstObject.availableRelease.notes];
    [details addObject:@"下载并校验后，将用 LiveContainer 证书重签并覆盖原文件。重启后生效。"];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:tweaks.count == 1 ? @"更新模块" : @"更新全部模块"
                                                                   message:[details componentsJoinedByString:@"\n\n"]
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"下载并更新" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [LCSVPluginUpdater.shared install:tweaks];
    }]];
    [controller presentViewController:alert animated:YES completion:nil];
}

@interface LCSVTweakBrowser ()
@property(nonatomic,strong) NSTimer *inventoryTimer;
@property(nonatomic,copy) NSArray<LCSVInstalledTweak *> *rootTweaks, *additionalTweaks;
@end

@implementation LCSVTweakBrowser
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"插件 dylib";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 66;
    self.refreshControl = [UIRefreshControl new];
    [self.refreshControl addTarget:self action:@selector(check) forControlEvents:UIControlEventValueChanged];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(tweaksChanged:)
                                               name:LCSVPluginUpdateChanged object:LCSVPluginUpdater.shared];
    [self reloadTweaks];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [LCSVPluginUpdater.shared checkManually:NO];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    self.inventoryTimer = [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *timer) {
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive)
            [LCSVPluginUpdater.shared refreshRemovedTweaks];
    }];
    self.inventoryTimer.tolerance = 1;
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.inventoryTimer invalidate];
    self.inventoryTimer = nil;
}
- (void)tweaksChanged:(NSNotification *)notification { [self reloadTweaks]; }
- (void)reloadTweaks {
    LCSVPluginUpdater *updater = LCSVPluginUpdater.shared;
    NSMutableArray *root = [NSMutableArray new], *additional = [NSMutableArray new];
    for (LCSVInstalledTweak *tweak in updater.tweaks)
        [tweak.nativeRoot ? root : additional addObject:tweak];
    self.rootTweaks = root;
    self.additionalTweaks = additional;
    if (!updater.busy) [self.refreshControl endRefreshing];
    self.navigationItem.prompt = updater.status;
    UIBarButtonItem *check = [[UIBarButtonItem alloc] initWithTitle:@"检查更新" style:UIBarButtonItemStylePlain
                                                            target:self action:@selector(check)];
    check.enabled = !updater.busy;
    UIBarButtonItem *batch = [[UIBarButtonItem alloc] initWithTitle:@"全部更新" style:UIBarButtonItemStylePlain
                                                            target:self action:@selector(updateAll)];
    batch.enabled = !updater.busy && updater.availableUpdates.count;
    UIAction *automatic = [UIAction actionWithTitle:@"自动检查模块更新" image:nil identifier:nil handler:^(UIAction *action) {
        updater.automaticallyChecks = !updater.automaticallyChecks;
    }];
    automatic.state = updater.automaticallyChecks ? UIMenuElementStateOn : UIMenuElementStateOff;
    UIAction *scope = [UIAction actionWithTitle:@"检查共享目录和子文件夹" image:nil identifier:nil handler:^(UIAction *action) {
        updater.includesAdditionalTweaks = !updater.includesAdditionalTweaks;
    }];
    scope.state = updater.includesAdditionalTweaks ? UIMenuElementStateOn : UIMenuElementStateOff;
    if (updater.busy) scope.attributes = UIMenuElementAttributesDisabled;
    UIBarButtonItem *menu = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"]
                                                            menu:[UIMenu menuWithChildren:@[automatic, scope]]];
    self.navigationItem.rightBarButtonItems = @[menu, check, batch];
    [self.tableView reloadData];
}
- (void)check {
    LCSVPluginUpdater *updater = LCSVPluginUpdater.shared;
    [updater checkManually:YES];
}
- (void)updateAll { LCSVConfirmTweakUpdates(self, LCSVPluginUpdater.shared.availableUpdates); }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return LCSVPluginUpdater.shared.includesAdditionalTweaks ? 3 : 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    LCSVPluginUpdater *updater = LCSVPluginUpdater.shared;
    if (section == 0) return updater.subscriptions.count + 1;
    return [self tweaksForSection:section].count;
}
- (NSArray<LCSVInstalledTweak *> *)tweaksForSection:(NSInteger)section {
    return section == 1 ? self.rootTweaks : self.additionalTweaks;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"dylib 订阅";
    return section == 1 ? @"本地全局 dylib" : @"共享目录和子文件夹";
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0 && !LCSVPluginUpdater.shared.subscriptions.count)
        return @"订阅 GitHub 仓库后，自动检查正式 Release，并按附件名匹配已安装的 dylib。";
    return section > 0 && ![self tweaksForSection:section].count && !LCSVPluginUpdater.shared.busy ? @"暂无 dylib。" : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"tweak"] ?:
        [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"tweak"];
    LCSVPluginUpdater *updater = LCSVPluginUpdater.shared;
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    if (path.section == 0) {
        NSString *repo = path.row ? updater.subscriptions[path.row - 1] : nil;
        content.text = repo ?: @"添加 dylib 订阅";
        content.image = [UIImage systemImageNamed:repo ? @"bell" : @"plus.circle"];
        content.secondaryText = repo ? (updater.subscriptionStatus[repo] ?: @"尚未检查") : nil;
        content.secondaryTextProperties.numberOfLines = 0;
        cell.contentConfiguration = content;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    LCSVInstalledTweak *tweak = [self tweaksForSection:path.section][path.row];
    content.text = tweak.nativeRoot ? tweak.displayName : tweak.location;
    content.image = [UIImage systemImageNamed:tweak.availableRelease ? @"arrow.down.circle.fill" : @"shippingbox"];
    content.secondaryText = tweak.hostManaged ? tweak.status : [NSString stringWithFormat:@"%@ · %@\n%@", tweak.repository.length ? tweak.repository : @"未绑定 GitHub",
                             tweak.localVersion ?: @"版本未知", tweak.status ?: @""];
    content.secondaryTextProperties.numberOfLines = 0;
    cell.contentConfiguration = content;
    cell.accessoryType = tweak.hostManaged ? UITableViewCellAccessoryNone : UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    LCSVPluginUpdater *updater = LCSVPluginUpdater.shared;
    if (path.section == 0) {
        if (path.row) [self showSubscription:updater.subscriptions[path.row - 1]];
        else [self addSubscription];
        return;
    }
    if (updater.busy) return;
    LCSVInstalledTweak *tweak = [self tweaksForSection:path.section][path.row];
    if (tweak.hostManaged) return;
    if (tweak.availableRelease) { LCSVConfirmTweakUpdates(self, @[tweak]); return; }
    if (!tweak.pendingRestart && !tweak.builtIn && !tweak.repository.length) {
        [self configure:tweak versionOnly:NO];
        return;
    }
    if (!tweak.pendingRestart && tweak.repository.length && tweak.installName && !tweak.localVersion.length) {
        [self configure:tweak versionOnly:YES];
        return;
    }
    if (!tweak.pendingRestart && !tweak.builtIn) { [self configure:tweak versionOnly:NO]; return; }
    UIAlertController *detail = [UIAlertController alertControllerWithTitle:tweak.url.lastPathComponent
          message:[NSString stringWithFormat:@"%@\n%@ · %@\n%@", tweak.location, tweak.repository ?: @"未绑定 GitHub",
                   tweak.localVersion ?: @"版本未知", tweak.status ?: @""] preferredStyle:UIAlertControllerStyleAlert];
    [detail addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:detail animated:YES completion:nil];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)path {
    LCSVPluginUpdater *updater = LCSVPluginUpdater.shared;
    if (path.section == 0) {
        if (!path.row) return nil;
        NSString *repo = updater.subscriptions[path.row - 1];
        UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"取消订阅"
                                                                          handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
            done(YES);
            [updater removeSubscription:repo];
        }];
        UISwipeActionsConfiguration *actions = [UISwipeActionsConfiguration configurationWithActions:@[remove]];
        actions.performsFirstActionWithFullSwipe = NO;
        return actions;
    }
    LCSVInstalledTweak *tweak = [self tweaksForSection:path.section][path.row];
    if (updater.busy || tweak.hostManaged || tweak.builtIn || tweak.pendingRestart) return nil;
    UIContextualAction *edit = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"发布源"
                                                                    handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
        done(YES);
        if (!updater.busy) [self configure:tweak versionOnly:NO];
    }];
    UIContextualAction *version = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"本地版本"
                                                                       handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
        done(YES);
        if (!updater.busy) [self configure:tweak versionOnly:YES];
    }];
    UISwipeActionsConfiguration *actions = [UISwipeActionsConfiguration configurationWithActions:
        tweak.repository.length && tweak.installName ? @[edit, version] : @[edit]];
    actions.performsFirstActionWithFullSwipe = NO;
    return actions;
}
- (void)addSubscription {
    UIAlertController *form = [UIAlertController alertControllerWithTitle:@"添加 dylib 订阅"
        message:@"输入 owner/repo 或粘贴 GitHub 仓库链接，例如 Kan9e/LCGridLayout。"
        preferredStyle:UIAlertControllerStyleAlert];
    [form addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"owner/repo";
        field.keyboardType = UIKeyboardTypeURL;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [form addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakForm = form;
    [form addAction:[UIAlertAction actionWithTitle:@"订阅并检查" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        if ([LCSVPluginUpdater.shared addSubscription:weakForm.textFields.firstObject.text]) return;
        UIAlertController *error = [UIAlertController alertControllerWithTitle:@"未能添加订阅"
            message:@"请填写有效的 GitHub 仓库地址。" preferredStyle:UIAlertControllerStyleAlert];
        [error addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:error animated:YES completion:nil];
    }]];
    [self presentViewController:form animated:YES completion:nil];
}
- (void)showSubscription:(NSString *)repo {
    LCSVPluginUpdater *updater = LCSVPluginUpdater.shared;
    UIAlertController *detail = [UIAlertController alertControllerWithTitle:repo
        message:updater.subscriptionStatus[repo] ?: @"尚未检查" preferredStyle:UIAlertControllerStyleAlert];
    [detail addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [detail addAction:[UIAlertAction actionWithTitle:@"查看 Release" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://github.com/%@/releases", repo]];
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
    }]];
    [self presentViewController:detail animated:YES completion:nil];
}
- (void)configure:(LCSVInstalledTweak *)tweak versionOnly:(BOOL)versionOnly {
    UIAlertController *form = [UIAlertController alertControllerWithTitle:versionOnly ? @"填写本地版本" : @"绑定 GitHub 仓库"
        message:versionOnly ? tweak.repository : @"输入 owner/repo 或粘贴 GitHub 仓库链接。插件会自动匹配 Release 附件。"
        preferredStyle:UIAlertControllerStyleAlert];
    [form addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = versionOnly ? @"例如 1.2.3" : @"owner/repo";
        field.text = versionOnly ? tweak.localVersion : tweak.repository;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        if (!versionOnly) field.keyboardType = UIKeyboardTypeURL;
    }];
    [form addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakForm = form;
    [form addAction:[UIAlertAction actionWithTitle:@"保存并检查" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        NSString *input = [weakForm.textFields.firstObject.text stringByTrimmingCharactersInSet:spaces] ?: @"";
        NSString *repo = versionOnly ? nil : (input.length ? LCSVPluginRepositoryFromInput(input) : @"");
        if ((!versionOnly && !repo) || LCSVPluginUpdater.shared.busy || !LCSVConfigureTweak(tweak, repo, versionOnly ? input : nil)) {
            UIAlertController *error = [UIAlertController alertControllerWithTitle:@"无法保存"
                message:versionOnly ? @"请输入数字版本，例如 1.2.3。" : @"请检查 GitHub 仓库链接，或刷新模块列表后重试。"
                preferredStyle:UIAlertControllerStyleAlert];
            [error addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:error animated:YES completion:nil];
            return;
        }
        [self check];
    }]];
    [self presentViewController:form animated:YES completion:nil];
}
@end
