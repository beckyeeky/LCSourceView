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
    content.secondaryText = [NSString stringWithFormat:@"%@ · %@\n%@", tweak.repository ?: @"未绑定 GitHub",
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
    if (tweak.installName && !tweak.pendingRestart && (!tweak.builtIn || !tweak.localVersion.length)) {
        [self configure:tweak];
        return;
    }
    UIAlertController *detail = [UIAlertController alertControllerWithTitle:tweak.url.lastPathComponent
          message:[NSString stringWithFormat:@"%@\n%@ · %@\n%@", tweak.location, tweak.repository ?: @"未绑定 GitHub",
                   tweak.localVersion ?: @"版本未知", tweak.status ?: @""] preferredStyle:UIAlertControllerStyleAlert];
    [detail addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:detail animated:YES completion:nil];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)path {
    LCSVPluginUpdater *updater = LCSVPluginUpdater.shared;
    LCSVInstalledTweak *tweak = updater.tweaks[path.row];
    if (updater.busy || tweak.builtIn || tweak.pendingRestart || !tweak.installName) return nil;
    UIContextualAction *edit = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"发布源"
                                                                    handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
        done(YES);
        if (!updater.busy) [self configure:tweak];
    }];
    UISwipeActionsConfiguration *actions = [UISwipeActionsConfiguration configurationWithActions:@[edit]];
    actions.performsFirstActionWithFullSwipe = NO;
    return actions;
}
- (void)configure:(LCSVInstalledTweak *)tweak {
    UIAlertController *form = [UIAlertController alertControllerWithTitle:tweak.builtIn ? @"填写本地版本" : @"GitHub 发布源"
        message:tweak.builtIn ? tweak.repository : @"填写 owner/repo 与 Release 中 dylib 的基本名称。清空仓库可移除绑定。"
        preferredStyle:UIAlertControllerStyleAlert];
    if (!tweak.builtIn) {
        [form addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.placeholder = @"owner/repo";
            field.text = tweak.repository;
            field.autocapitalizationType = UITextAutocapitalizationTypeNone;
            field.autocorrectionType = UITextAutocorrectionTypeNo;
        }];
        [form addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.placeholder = @"附件名（如 MyTweak）";
            field.text = tweak.assetStem;
            field.autocorrectionType = UITextAutocorrectionTypeNo;
        }];
    }
    [form addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"本地版本（如 1.2.3）";
        field.text = tweak.localVersion;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [form addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [form addAction:[UIAlertAction actionWithTitle:@"保存并检查" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        NSString *repo = tweak.builtIn ? tweak.repository : [form.textFields[0].text stringByTrimmingCharactersInSet:spaces];
        NSString *asset = tweak.builtIn ? tweak.assetStem : [form.textFields[1].text stringByTrimmingCharactersInSet:spaces];
        if ([asset.pathExtension isEqual:@"dylib"]) asset = asset.stringByDeletingPathExtension;
        NSString *version = [form.textFields.lastObject.text stringByTrimmingCharactersInSet:spaces];
        if (LCSVPluginUpdater.shared.busy || !LCSVConfigureTweak(tweak, repo, asset, version)) {
            UIAlertController *error = [UIAlertController alertControllerWithTitle:@"无法保存"
                message:@"请核对仓库、附件名和数字版本，或刷新后重试。" preferredStyle:UIAlertControllerStyleAlert];
            [error addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:error animated:YES completion:nil];
            return;
        }
        [self check];
    }]];
    [self presentViewController:form animated:YES completion:nil];
}
@end
