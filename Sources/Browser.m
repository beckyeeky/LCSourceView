#import "Browser.h"
#import "AppCell.h"
#import "AppUpdater.h"
#import "TweakBrowser.h"

@interface LCSVSourceCell : UITableViewCell
@property(nonatomic,strong) LCSVIconView *icon;
@property(nonatomic,strong) UILabel *name, *count;
@end
@implementation LCSVSourceCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if (!(self = [super initWithStyle:style reuseIdentifier:identifier])) return nil;
    _icon = [LCSVIconView new];
    _icon.layer.cornerRadius = 9; _icon.clipsToBounds = YES;
    _icon.contentMode = UIViewContentModeScaleAspectFit;
    [_icon.widthAnchor constraintEqualToConstant:42].active = YES;
    [_icon.heightAnchor constraintEqualToConstant:42].active = YES;
    _name = [UILabel new]; _count = [UILabel new];
    _name.numberOfLines = 0;
    _name.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    _count.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _count.textColor = UIColor.secondaryLabelColor;
    _name.adjustsFontForContentSizeCategory = YES;
    _count.adjustsFontForContentSizeCategory = YES;
    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[_name, _count]];
    labels.axis = UILayoutConstraintAxisVertical; labels.spacing = 3;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[_icon, labels]];
    row.alignment = UIStackViewAlignmentCenter; row.spacing = 12;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:row];
    UILayoutGuide *m = self.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:m.leadingAnchor], [row.trailingAnchor constraintEqualToAnchor:m.trailingAnchor],
        [row.topAnchor constraintEqualToAnchor:m.topAnchor], [row.bottomAnchor constraintEqualToAnchor:m.bottomAnchor]
    ]];
    self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return self;
}
@end

@interface LCSVUpdatesCell : UITableViewCell
@end
@implementation LCSVUpdatesCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if (!(self = [super initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:identifier])) return nil;
    self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    self.textLabel.text = @"可更新";
    self.imageView.image = [UIImage systemImageNamed:@"arrow.down.circle"];
    return self;
}
@end

typedef NS_ENUM(NSUInteger, LCSVAppSort) {
    LCSVAppSortSource, LCSVAppSortName, LCSVAppSortUpdated
};

@interface LCSVBrowser () <UISearchResultsUpdating>
@property(nonatomic,copy) NSString *address;
@property(nonatomic,strong) UISearchController *search;
@property(nonatomic,copy) NSArray<NSString *> *sections;
@property(nonatomic,copy) NSArray<NSArray<LCSVApp *> *> *rows;
@property(nonatomic,copy) NSArray<NSString *> *sectionNames, *refreshingAddresses;
@property(nonatomic,copy) NSDictionary<NSString *, NSDictionary *> *sourceRows;
@property(nonatomic,copy) NSDictionary<NSString *, NSArray<LCSVInstalledVersion *> *> *installed;
@property(nonatomic,copy) NSString *footer, *renderedQuery, *updateEntryText;
@property(nonatomic) LCSVAppSort sortOrder;
@property(nonatomic) BOOL managing, showsSources, updatesOnly, storeUpdateScheduled;
@property(nonatomic) BOOL hasUpdateEntry, actionsBusy, scanning;
@property(nonatomic,strong) UIBarButtonItem *updateAllButton;
@property(nonatomic,copy) NSArray<LCSVApp *> *allUpdates;
@property(nonatomic,copy) NSArray<LCSVInstalledTweak *> *tweakUpdates;
@end

@implementation LCSVBrowser
- (instancetype)initWithAddress:(NSString *)address {
    if ((self = [super initWithStyle:UITableViewStylePlain])) _address = [address copy];
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.search = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.search.searchResultsUpdater = self;
    self.search.obscuresBackgroundDuringPresentation = NO;
    self.search.searchBar.placeholder = self.address ? @"搜索此源" : (self.updatesOnly ? @"搜索可更新应用" : @"搜索全部应用");
    self.navigationItem.searchController = self.search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 80;
    [self.tableView registerClass:LCSVSourceCell.class forCellReuseIdentifier:@"source"];
    [self.tableView registerClass:LCSVAppCell.class forCellReuseIdentifier:@"app"];
    [self.tableView registerClass:LCSVUpdatesCell.class forCellReuseIdentifier:@"updates"];
    self.refreshControl = [UIRefreshControl new];
    [self.refreshControl addTarget:self action:@selector(refresh) forControlEvents:UIControlEventValueChanged];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(storeChanged:) name:LCSVStoreChanged object:LCSVStore.shared];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(becameActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    if (!self.address)
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(pluginChanged:) name:LCSVPluginUpdateChanged object:LCSVPluginUpdater.shared];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(storeChanged:) name:LCSVAppUpdateChanged object:LCSVAppUpdater.shared];
    [self configureToolbar];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (!self.address) [LCSVPluginUpdater.shared checkManually:NO];
    [LCSVStore.shared refreshInstalledApps];
    [self applyStoreChanges];
}
- (void)becameActive:(NSNotification *)note {
    if (!self.viewIfLoaded.window || self.navigationController.topViewController != self) return;
    if (!self.address) [LCSVPluginUpdater.shared checkManually:NO];
    [LCSVStore.shared refreshInstalledApps];
    [self applyStoreChanges];
}
- (UIAction *)sortAction:(NSString *)title order:(LCSVAppSort)order {
    __weak LCSVBrowser *weakSelf = self;
    UIAction *action = [UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *a) {
        weakSelf.sortOrder = order;
        [weakSelf configureToolbar];
        [weakSelf rebuild];
    }];
    action.state = self.sortOrder == order ? UIMenuElementStateOn : UIMenuElementStateOff;
    return action;
}
- (void)configureToolbar {
    if (self.address || self.updatesOnly) {
        NSMutableArray *items = [NSMutableArray arrayWithArray:@[
            [self sortAction:@"源内顺序" order:LCSVAppSortSource],
            [self sortAction:@"按名称排序" order:LCSVAppSortName],
            [self sortAction:@"按更新时间排序" order:LCSVAppSortUpdated]
        ]];
        if (self.address) {
            __weak LCSVBrowser *weakSelf = self;
            [items addObject:[UIAction actionWithTitle:@"刷新此源" image:nil identifier:nil handler:^(UIAction *a) { [weakSelf refresh]; }]];
            [items addObject:[UIAction actionWithTitle:@"编辑源" image:nil identifier:nil handler:^(UIAction *a) { [weakSelf editAddress:weakSelf.address]; }]];
        }
        if (self.updatesOnly) {
            LCSVAppUpdater *updater = LCSVAppUpdater.shared;
            __weak LCSVBrowser *weakSelf = self;
            UIAction *automatic = [UIAction actionWithTitle:@"自动更新全部 App" image:nil identifier:nil handler:^(UIAction *action) {
                updater.automaticallyUpdates = !updater.automaticallyUpdates;
                [weakSelf configureToolbar];
                [weakSelf rebuild];
            }];
            automatic.state = updater.automaticallyUpdates ? UIMenuElementStateOn : UIMenuElementStateOff;
            [items addObject:automatic];
        }
        UIBarButtonItem *menu = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"]
                                                                                   menu:[UIMenu menuWithChildren:items]];
        if (self.updatesOnly) {
            self.updateAllButton = [[UIBarButtonItem alloc] initWithTitle:@"更新全部 App" style:UIBarButtonItemStylePlain target:self action:@selector(updateAll)];
            self.navigationItem.rightBarButtonItems = @[menu, self.updateAllButton];
        } else self.navigationItem.rightBarButtonItem = menu;
        return;
    }
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"原生" style:UIBarButtonItemStylePlain target:self action:@selector(original)];
    NSUInteger count = LCSVPluginUpdater.shared.availableUpdates.count;
    UIBarButtonItem *plugin = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:count ? @"shippingbox.fill" : @"shippingbox"]
                                                              style:UIBarButtonItemStylePlain target:self action:@selector(showTweaks)];
    plugin.accessibilityLabel = @"插件 dylib";
    self.navigationItem.rightBarButtonItems = @[
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)],
        [[UIBarButtonItem alloc] initWithTitle:self.managing ? @"完成" : @"管理" style:UIBarButtonItemStylePlain target:self action:@selector(manage)],
        plugin
    ];
}
- (void)pluginChanged:(NSNotification *)note {
    if (!self.updatesOnly) [self configureToolbar];
    [self scheduleStoreUpdate];
}
- (void)showTweaks {
    [self.navigationController pushViewController:[[LCSVTweakBrowser alloc] initWithStyle:UITableViewStyleInsetGrouped] animated:YES];
}
- (void)updateAll { [LCSVAppUpdater.shared start:self.allUpdates automatic:NO]; }
- (void)original { if (self.showOriginal) self.showOriginal(); }
- (void)add { [self editAddress:nil]; }
- (void)editAddress:(NSString *)url {
    LCSVEditor *editor = [[LCSVEditor alloc] initWithAddress:url];
    __weak LCSVBrowser *weakSelf = self;
    editor.didClose = ^{ [weakSelf rebuild]; };
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:editor] animated:YES completion:nil];
}
- (void)manage {
    self.managing = !self.managing;
    self.search.searchBar.text = @"";
    self.search.active = NO;
    self.navigationItem.searchController = self.managing ? nil : self.search;
    [self.tableView setEditing:self.managing animated:YES];
    self.tableView.allowsSelectionDuringEditing = YES;
    [self configureToolbar]; [self rebuild];
}
- (void)refresh {
    if (self.refreshingAddresses) return;
    if (self.updatesOnly) [LCSVPluginUpdater.shared checkManually:YES];
    LCSVStore *store = LCSVStore.shared;
    NSArray *urls = self.address ? @[self.address] : store.addresses;
    if (!urls.count) { [self.refreshControl endRefreshing]; return; }
    self.refreshingAddresses = urls;
    [store refreshInstalledApps];
    for (NSString *url in urls) [store load:url refresh:YES];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)controller {
    if (![self.renderedQuery isEqualToString:self.query]) [self rebuild];
}
- (NSString *)query {
    return [self.search.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
}
- (void)storeChanged:(NSNotification *)note { [self scheduleStoreUpdate]; }
- (void)scheduleStoreUpdate {
    if (self.storeUpdateScheduled) return;
    self.storeUpdateScheduled = YES;
    dispatch_time_t when = self.tableView.hasUncommittedUpdates ? dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10) : DISPATCH_TIME_NOW;
    __weak LCSVBrowser *weakSelf = self;
    dispatch_after(when, dispatch_get_main_queue(), ^{
        LCSVBrowser *self = weakSelf;
        self.storeUpdateScheduled = NO;
        if (!self.viewIfLoaded.window || self.navigationController.topViewController != self) return;
        if (self.tableView.hasUncommittedUpdates) [self scheduleStoreUpdate];
        else [self applyStoreChanges];
    });
}
- (void)applyStoreChanges {
    if (self.refreshingAddresses) {
        LCSVStore *store = LCSVStore.shared;
        if (store.isScanningInstalled) return;
        NSArray *subscribed = store.addresses;
        for (NSString *url in self.refreshingAddresses) {
            if ([subscribed containsObject:url] && [store isLoading:url]) return;
        }
        self.refreshingAddresses = nil;
    }
    [self rebuild];
    if (self.refreshControl.isRefreshing) [self.refreshControl endRefreshing];
}
- (void)rebuild {
    LCSVStore *store = LCSVStore.shared;
    NSArray<NSString *> *all = store.addresses;
    if (self.address && ![all containsObject:self.address]) {
        if (!self.presentedViewController && self.navigationController.topViewController == self)
            [self.navigationController popViewControllerAnimated:NO];
        return;
    }
    NSString *title = self.address ? [store nameFor:self.address] : (self.updatesOnly ? @"可更新" : @"源");
    if (![self.title isEqualToString:title]) self.title = title;
    NSString *query = self.query;
    BOOL showsSources = !self.address && !self.updatesOnly && !query.length;
    NSMutableArray<NSString *> *sections = [NSMutableArray new], *sectionNames = [NSMutableArray new];
    NSMutableArray<NSArray<LCSVApp *> *> *rows = [NSMutableArray new];
    NSMutableDictionary<NSString *, NSDictionary *> *sourceRows = [NSMutableDictionary new];
    NSDictionary<NSString *, NSArray<LCSVInstalledVersion *> *> *installed = store.installed;
    BOOL updatesOnly = self.updatesOnly;
    NSPredicate *filter = nil;
    if (updatesOnly || query.length) {
        filter = [NSPredicate predicateWithBlock:^BOOL(LCSVApp *app, NSDictionary *bindings) {
            return (!updatesOnly || LCSVHasUpdate(app, installed[app.bundleID])) && [app matches:query];
        }];
    }
    LCSVAppUpdater *appUpdater = LCSVAppUpdater.shared;
    NSMutableArray *candidates = [NSMutableArray new];
    NSMutableArray *freshCandidates = [NSMutableArray new];
    BOOL loading = NO, updateCheckFailed = NO;
    for (NSString *url in self.address ? @[self.address] : all) {
        [store load:url refresh:NO];
        if ([store isLoading:url]) loading = YES;
        if (self.updatesOnly && [store errorFor:url]) updateCheckFailed = YES;
        LCSVCatalog *catalog = [store catalogFor:url];
        NSArray<LCSVApp *> *apps = catalog.apps ?: @[];
        if (!self.address && installed.count) {
            for (LCSVApp *app in apps) if (LCSVHasUpdate(app, installed[app.bundleID])) {
                [candidates addObject:app];
                if (appUpdater.automaticallyUpdates && ![store errorFor:url]) [freshCandidates addObject:app];
            }
        }
        if (showsSources) {
            NSString *count = catalog ? [NSString stringWithFormat:@"%lu 个应用", (unsigned long)apps.count] : @"正在读取…";
            NSString *error = [store errorFor:url];
            NSString *status = error ? (catalog ? [count stringByAppendingString:@" · 刷新失败"] : error) : count;
            NSMutableDictionary *source = [@{@"name":[store nameFor:url], @"status":status} mutableCopy];
            if (catalog.icon) source[@"icon"] = catalog.icon;
            sourceRows[url] = source;
            continue;
        }
        if (filter) apps = [apps filteredArrayUsingPredicate:filter];
        if (self.sortOrder != LCSVAppSortSource) apps = [apps sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(LCSVApp *a, LCSVApp *b) {
            return self.sortOrder == LCSVAppSortUpdated ? [a compareNewestFirst:b] : [a.name localizedStandardCompare:b.name];
        }];
        if (!self.address && !apps.count) continue;
        [sections addObject:url]; [rows addObject:apps];
        [sectionNames addObject:self.address ? @"应用" : [store nameFor:url]];
    }
    NSString *footer = nil;
    if (showsSources) {
        if (store.hasPendingChanges) footer = @"订阅变更将在下次启动时同步到原生列表。";
        else if (!all.count) footer = @"轻点右上角的 ＋ 添加源。";
        else if (self.managing) footer = @"点选源进行编辑，拖动右侧手柄排序。";
    } else {
        NSString *problem = self.address ? [store errorFor:self.address] : nil;
        if (self.updatesOnly && !rows.count && loading) footer = @"正在检查更新…";
        else if (self.updatesOnly && updateCheckFailed) footer = @"部分订阅未能刷新。下拉可重试。";
        else if (self.updatesOnly && !rows.count && !query.length) footer = @"没有可更新的应用";
        else if (problem) footer = [NSString stringWithFormat:@"刷新失败：%@。下拉可重试。", problem];
        else if (self.address && ![store catalogFor:self.address]) footer = @"正在读取源…";
        else if (!rows.lastObject.count) footer = @"没有匹配的应用";
    }

    self.allUpdates = [appUpdater availableUpdates:candidates];
    self.updateAllButton.enabled = self.allUpdates.count && !appUpdater.busy && !appUpdater.signerUnavailable &&
        !LCSVPluginUpdater.shared.installing && !loading && !store.scanningInstalled;
    if (self.address || self.updatesOnly)
        self.navigationItem.prompt = appUpdater.status.length ? [appUpdater.status componentsSeparatedByString:@"\n"].firstObject : nil;
    if (!appUpdater.busy && appUpdater.status.length) footer = footer.length ? [@[appUpdater.status, footer] componentsJoinedByString:@"\n"] : appUpdater.status;
    NSArray<LCSVInstalledTweak *> *availableTweaks = LCSVPluginUpdater.shared.availableUpdates;
    NSArray<LCSVInstalledTweak *> *tweakUpdates = self.updatesOnly && !query.length ? availableTweaks : @[];
    BOOL hasUpdateEntry = showsSources && !self.managing;
    NSString *entryText = appUpdater.busy ? appUpdater.status : [NSString stringWithFormat:@"%lu 个 App · %lu 个模块", (unsigned long)self.allUpdates.count, (unsigned long)availableTweaks.count];
    NSArray<NSString *> *nextSections = showsSources ? all : sections;
    BOOL actionsChanged = self.actionsBusy != appUpdater.busy || self.scanning != store.scanningInstalled;
    BOOL reload = self.showsSources != showsSources || ![self.sections isEqualToArray:nextSections] ||
                  ![self.sectionNames isEqualToArray:sectionNames] ||
                  self.hasUpdateEntry != hasUpdateEntry ||
                  ![self.tweakUpdates isEqualToArray:tweakUpdates] ||
                  (self.footer != footer && ![self.footer isEqualToString:footer]);
    if (!reload && !showsSources) {
        for (NSUInteger section = 0; section < rows.count; section++) {
            if (self.rows[section].count != rows[section].count) { reload = YES; break; }
        }
    }

    NSMutableArray<NSIndexPath *> *changedRows = [NSMutableArray new];
    if (!reload && showsSources) {
        if (hasUpdateEntry && ![self.updateEntryText isEqual:entryText]) [changedRows addObject:[NSIndexPath indexPathForRow:0 inSection:0]];
        NSUInteger section = hasUpdateEntry ? 1 : 0;
        [nextSections enumerateObjectsUsingBlock:^(NSString *url, NSUInteger row, BOOL *stop) {
            if (![self.sourceRows[url] isEqualToDictionary:sourceRows[url]])
                [changedRows addObject:[NSIndexPath indexPathForRow:row inSection:section]];
        }];
    } else if (!reload) {
        [rows enumerateObjectsUsingBlock:^(NSArray<LCSVApp *> *apps, NSUInteger section, BOOL *stop) {
            NSArray<LCSVApp *> *previous = self.rows[section];
            if (!actionsChanged && previous == apps && self.installed == installed) return;
            [apps enumerateObjectsUsingBlock:^(LCSVApp *app, NSUInteger row, BOOL *stopRows) {
                NSArray *oldVersions = self.installed[previous[row].bundleID], *newVersions = installed[app.bundleID];
                if (actionsChanged || ![previous[row] isEqual:app] || (oldVersions != newVersions && ![oldVersions isEqualToArray:newVersions]))
                    [changedRows addObject:[NSIndexPath indexPathForRow:row inSection:section + (self.updatesOnly ? 1 : 0)]];
            }];
        }];
    }

    self.showsSources = showsSources;
    self.sections = nextSections;
    self.sectionNames = sectionNames;
    self.rows = rows;
    self.sourceRows = sourceRows;
    self.updateEntryText = entryText;
    self.hasUpdateEntry = hasUpdateEntry;
    self.tweakUpdates = tweakUpdates;
    self.actionsBusy = appUpdater.busy;
    self.scanning = store.scanningInstalled;
    self.installed = installed;
    self.footer = footer;
    self.renderedQuery = query;
    if (reload || changedRows.count) [UIView performWithoutAnimation:^{
        if (reload) [self.tableView reloadData];
        else [self.tableView reconfigureRowsAtIndexPaths:changedRows];
    }];
    if (appUpdater.automaticallyUpdates && !loading && !store.scanningInstalled && self.viewIfLoaded.window)
        [appUpdater start:freshCandidates automatic:YES];
}
- (BOOL)isUpdateEntrySection:(NSInteger)section { return self.hasUpdateEntry && section == 0; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)view {
    return self.showsSources ? (self.hasUpdateEntry ? 2 : 1) : (self.updatesOnly ? 1 + self.sections.count : MAX(1, self.sections.count));
}
- (NSInteger)tableView:(UITableView *)view numberOfRowsInSection:(NSInteger)section {
    if ([self isUpdateEntrySection:section]) return 1;
    if (self.showsSources) return self.sections.count;
    if (self.updatesOnly && section == 0) return 1 + self.tweakUpdates.count;
    return self.rows.count ? self.rows[section - (self.updatesOnly ? 1 : 0)].count : 0;
}
- (NSString *)tableView:(UITableView *)view titleForHeaderInSection:(NSInteger)section {
    if ([self isUpdateEntrySection:section]) return nil;
    if (self.showsSources) return [NSString stringWithFormat:@"已订阅 · %lu", (unsigned long)self.sections.count];
    if (self.updatesOnly && section == 0) return @"插件 dylib";
    if (!self.sections.count) return nil;
    NSUInteger appSection = section - (self.updatesOnly ? 1 : 0);
    return [NSString stringWithFormat:@"%@ · %lu", self.sectionNames[appSection], (unsigned long)self.rows[appSection].count];
}
- (NSString *)tableView:(UITableView *)view titleForFooterInSection:(NSInteger)section {
    return section == [self numberOfSectionsInTableView:view] - 1 ? self.footer : nil;
}
- (UITableViewCell *)tableView:(UITableView *)view cellForRowAtIndexPath:(NSIndexPath *)path {
    if ([self isUpdateEntrySection:path.section]) {
        UITableViewCell *cell = [view dequeueReusableCellWithIdentifier:@"updates" forIndexPath:path];
        cell.detailTextLabel.text = self.updateEntryText;
        return cell;
    }
    if (self.updatesOnly && path.section == 0) {
        UITableViewCell *cell = [view dequeueReusableCellWithIdentifier:@"tweakUpdate"] ?:
            [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"tweakUpdate"];
        LCSVInstalledTweak *tweak = path.row ? self.tweakUpdates[path.row - 1] : nil;
        UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
        content.text = tweak.location ?: @"管理插件 dylib";
        content.image = [UIImage systemImageNamed:tweak ? @"arrow.down.circle" : @"shippingbox"];
        content.secondaryText = tweak ? [NSString stringWithFormat:@"%@ → %@", tweak.localVersion, tweak.availableRelease.tag] : nil;
        cell.contentConfiguration = content;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (self.showsSources) {
        LCSVSourceCell *cell = [view dequeueReusableCellWithIdentifier:@"source" forIndexPath:path];
        NSDictionary *source = self.sourceRows[self.sections[path.row]];
        cell.name.text = source[@"name"];
        cell.count.text = source[@"status"];
        [cell.icon load:source[@"icon"] placeholder:@"books.vertical"];
        return cell;
    }
    LCSVAppCell *cell = [view dequeueReusableCellWithIdentifier:@"app" forIndexPath:path];
    __weak LCSVBrowser *weakSelf = self;
    NSUInteger appSection = path.section - (self.updatesOnly ? 1 : 0);
    LCSVApp *app = self.rows[appSection][path.row];
    NSArray *versions = self.installed[app.bundleID];
    BOOL update = LCSVHasUpdate(app, versions);
    BOOL pending = update && ![LCSVAppUpdater.shared canPrepareUpdate:app];
    NSString *action = pending ? @"待重启" : (update ? @"更新" : (versions.count ? @"已安装" : @"安装"));
    BOOL enabled = app.download && !self.actionsBusy && !self.scanning && !(update && LCSVAppUpdater.shared.signerUnavailable) && !pending && (update || !versions.count);
    [cell showApp:app installed:versions update:update title:action enabled:enabled
          install:^(LCSVApp *selected) { [weakSelf install:selected]; }];
    return cell;
}
- (void)tableView:(UITableView *)view didSelectRowAtIndexPath:(NSIndexPath *)path {
    [view deselectRowAtIndexPath:path animated:YES];
    if ([self isUpdateEntrySection:path.section]) {
        LCSVBrowser *updates = [[LCSVBrowser alloc] initWithAddress:nil];
        updates.updatesOnly = YES;
        [self.navigationController pushViewController:updates animated:YES];
        return;
    }
    if (self.updatesOnly && path.section == 0) {
        if (path.row) LCSVConfirmTweakUpdates(self, @[self.tweakUpdates[path.row - 1]]);
        else [self showTweaks];
        return;
    }
    if (self.showsSources) {
        NSString *url = self.sections[path.row];
        if (self.managing) [self editAddress:url];
        else [self.navigationController pushViewController:[[LCSVBrowser alloc] initWithAddress:url] animated:YES];
    } else {
        NSUInteger appSection = path.section - (self.updatesOnly ? 1 : 0);
        LCSVApp *app = self.rows[appSection][path.row];
        LCSVStore *store = LCSVStore.shared;
        NSArray *versions = self.installed[app.bundleID];
        BOOL update = LCSVHasUpdate(app, versions);
        NSMutableArray *parts = [NSMutableArray arrayWithObjects:[store nameFor:self.sections[appSection]], app.bundleID, nil];
        NSString *installed = LCSVInstalledVersionText(versions);
        if (installed) [parts addObject:installed];
        NSString *target = [app displayVersion];
        if (target.length) [parts addObject:[NSString stringWithFormat:@"%@ %@", update ? @"可更新至" : @"源版本", target]];
        if (app.releaseNotes.length) [parts addObject:[@"更新说明\n" stringByAppendingString:app.releaseNotes]];
        if (app.summary.length && ![app.summary isEqual:app.releaseNotes]) [parts addObject:app.summary];
        if (app.fullDescription.length && ![app.fullDescription isEqual:app.summary] && ![app.fullDescription isEqual:app.releaseNotes])
            [parts addObject:app.fullDescription];
        UIAlertController *detail = [UIAlertController alertControllerWithTitle:app.name message:[parts componentsJoinedByString:@"\n\n"] preferredStyle:UIAlertControllerStyleAlert];
        [detail addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
        if (app.download && !self.actionsBusy && !self.scanning && ((!LCSVAppUpdater.shared.signerUnavailable && [LCSVAppUpdater.shared canPrepareUpdate:app]) || !versions.count)) [detail addAction:[UIAlertAction actionWithTitle:update ? @"更新" : @"安装"
                                                                   style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self install:app]; }]];
        if (versions.count && app.download && !self.actionsBusy) [detail addAction:[UIAlertAction actionWithTitle:@"宿主安装选项…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self openHostInstaller:app];
        }]];
        [self presentViewController:detail animated:YES completion:nil];
    }
}
- (void)install:(LCSVApp *)app {
    NSArray *installed = LCSVStore.shared.installed[app.bundleID];
    if (installed.count || self.installed[app.bundleID].count) {
        [LCSVAppUpdater.shared start:@[app] automatic:NO];
        return;
    }
    if (!LCSVStore.shared.isScanningInstalled) [self openHostInstaller:app];
}
- (void)openHostInstaller:(LCSVApp *)app {
    NSDictionary *type = [NSBundle.mainBundle.infoDictionary[@"CFBundleURLTypes"] firstObject];
    NSString *scheme = [type[@"CFBundleURLSchemes"] firstObject];
    NSURLComponents *link = [NSURLComponents new];
    link.scheme = scheme; link.host = @"install";
    link.queryItems = @[[NSURLQueryItem queryItemWithName:@"url" value:app.download.absoluteString]];
    if (!link.URL || !app.download) return;
    [UIApplication.sharedApplication openURL:link.URL options:@{} completionHandler:^(BOOL success) {
        if (success) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法打开宿主安装页面" message:app.name preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }];
}
- (BOOL)tableView:(UITableView *)view canEditRowAtIndexPath:(NSIndexPath *)path { return self.managing; }
- (UITableViewCellEditingStyle)tableView:(UITableView *)view editingStyleForRowAtIndexPath:(NSIndexPath *)path { return UITableViewCellEditingStyleNone; }
- (BOOL)tableView:(UITableView *)view canMoveRowAtIndexPath:(NSIndexPath *)path { return self.managing; }
- (void)tableView:(UITableView *)view moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    NSMutableArray *order = self.sections.mutableCopy;
    NSString *url = order[from.row]; [order removeObjectAtIndex:from.row]; [order insertObject:url atIndex:to.row];
    self.sections = order; [LCSVStore.shared setOrder:order];
}
@end
