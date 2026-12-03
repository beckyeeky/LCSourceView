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
    LCSVPluginUpdater *updater = LCSVPluginUpdater.shared;
    if (updater.automaticallyChecks) [updater checkManually:NO];
    else [updater scanInstalled];
}
- (void)tweaksChanged:(NSNotification *)notification { [self reloadTweaks]; }
- (void)reloadTweaks {
    LCSVPluginUpdater *updater = LCSVPluginUpdater.shared;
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
    UIBarButtonItem *menu = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"]
                                                            menu:[UIMenu menuWithChildren:@[automatic]]];
    self.navigationItem.rightBarButtonItems = @[menu, check, batch];
    [self.tableView reloadData];
}
- (void)check {
    LCSVPluginUpdater *updater = LCSVPluginUpdater.shared;
    [updater checkManually:YES];
}
- (void)updateAll { LCSVConfirmTweakUpdates(self, LCSVPluginUpdater.shared.availableUpdates); }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return LCSVPluginUpdater.shared.tweaks.count;
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return LCSVPluginUpdater.shared.tweaks.count || LCSVPluginUpdater.shared.busy ? nil : @"暂无已安装的 dylib。";
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"tweak"] ?:
        [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"tweak"];
    LCSVInstalledTweak *tweak = LCSVPluginUpdater.shared.tweaks[path.row];
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    content.text = tweak.location;
    content.image = [UIImage systemImageNamed:tweak.availableRelease ? @"arrow.down.circle.fill" : @"shippingbox"];
    content.secondaryText = [NSString stringWithFormat:@"%@ · %@\n%@", tweak.repository.length ? tweak.repository : @"未绑定 GitHub",
                             tweak.localVersion ?: @"版本未知", tweak.status ?: @""];
    content.secondaryTextProperties.numberOfLines = 0;
    cell.contentConfiguration = content;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    LCSVPluginUpdater *updater = LCSVPluginUpdater.shared;
    if (updater.busy) return;
    LCSVInstalledTweak *tweak = updater.tweaks[path.row];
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
    LCSVInstalledTweak *tweak = updater.tweaks[path.row];
    if (updater.busy || tweak.builtIn || tweak.pendingRestart) return nil;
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
        NSString *repo = versionOnly ? tweak.repository : (input.length ? LCSVPluginRepositoryFromInput(input) : @"");
        NSString *version = versionOnly ? input : nil;
        if (!repo || LCSVPluginUpdater.shared.busy || !LCSVConfigureTweak(tweak, repo, version)) {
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
