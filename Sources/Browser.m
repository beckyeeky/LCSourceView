#import "Browser.h"
#import "AppCell.h"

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

@interface LCSVBrowser () <UISearchResultsUpdating>
@property(nonatomic,copy) NSString *address;
@property(nonatomic,strong) UISearchController *search;
@property(nonatomic,copy) NSArray<NSString *> *sections;
@property(nonatomic,copy) NSArray<NSArray<LCSVApp *> *> *rows;
@property(nonatomic) BOOL alphabetical, managing, showsSources, updatesOnly, loading, updateCheckFailed;
@property(nonatomic) NSUInteger updateCount;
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
    self.refreshControl = [UIRefreshControl new];
    [self.refreshControl addTarget:self action:@selector(refresh) forControlEvents:UIControlEventValueChanged];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(storeChanged:) name:LCSVStoreChanged object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(becameActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [self configureToolbar];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [LCSVStore.shared refreshInstalledApps];
    [self rebuild];
}
- (void)becameActive:(NSNotification *)note {
    if (!self.viewIfLoaded.window || self.navigationController.topViewController != self) return;
    [LCSVStore.shared refreshInstalledApps];
    [self rebuild];
}
- (void)configureToolbar {
    if (self.updatesOnly) return;
    if (self.address) {
        __weak LCSVBrowser *weakSelf = self;
        UIBarButtonItem *menu = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] menu:[UIMenu menuWithChildren:@[
            [UIAction actionWithTitle:self.alphabetical ? @"使用源内顺序" : @"按名称排序" image:nil identifier:nil handler:^(UIAction *a) {
                weakSelf.alphabetical = !weakSelf.alphabetical; [weakSelf configureToolbar]; [weakSelf rebuild];
            }],
            [UIAction actionWithTitle:@"刷新此源" image:nil identifier:nil handler:^(UIAction *a) { [weakSelf refresh]; }],
            [UIAction actionWithTitle:@"编辑源" image:nil identifier:nil handler:^(UIAction *a) { [weakSelf editAddress:weakSelf.address]; }]
        ]]];
        self.navigationItem.rightBarButtonItem = menu;
        return;
    }
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"原生" style:UIBarButtonItemStylePlain target:self action:@selector(original)];
    self.navigationItem.rightBarButtonItems = @[
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)],
        [[UIBarButtonItem alloc] initWithTitle:self.managing ? @"完成" : @"管理" style:UIBarButtonItemStylePlain target:self action:@selector(manage)]
    ];
}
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
    [LCSVStore.shared refreshInstalledApps];
    NSArray *urls = self.address ? @[self.address] : LCSVStore.shared.addresses;
    for (NSString *url in urls) [LCSVStore.shared load:url refresh:YES];
    if (!urls.count) [self.refreshControl endRefreshing];
    [self rebuild];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)controller { [self rebuild]; }
- (NSString *)query {
    return [self.search.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
- (void)storeChanged:(NSNotification *)note { [self rebuild]; }
- (void)rebuild {
    LCSVStore *store = LCSVStore.shared;
    NSArray *all = store.addresses;
    if (self.address && ![all containsObject:self.address]) {
        if (!self.presentedViewController && self.navigationController.topViewController == self)
            [self.navigationController popViewControllerAnimated:NO];
        return;
    }
    self.title = self.address ? [store nameFor:self.address] : (self.updatesOnly ? @"可更新" : @"源");
    NSString *query = self.query;
    self.showsSources = !self.address && !self.updatesOnly && !query.length;
    NSMutableArray *sections = [NSMutableArray array], *rows = [NSMutableArray array];
    NSMutableSet *updates = [NSMutableSet new];
    BOOL loading = NO, updateCheckFailed = NO;
    for (NSString *url in self.address ? @[self.address] : all) {
        [store load:url refresh:NO];
        if ([store isLoading:url]) loading = YES;
        if (self.updatesOnly && [store errorFor:url]) updateCheckFailed = YES;
        NSArray *apps = [store catalogFor:url].apps ?: @[];
        if (self.showsSources) {
            if (!self.managing) {
                for (LCSVApp *app in apps) if ([store hasUpdateFor:app]) [updates addObject:app.bundleID];
            }
            continue;
        }
        if (self.updatesOnly) {
            apps = [apps filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(LCSVApp *app, NSDictionary *bindings) {
                return [store hasUpdateFor:app];
            }]];
        }
        if (query.length) {
            apps = [apps filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(LCSVApp *app, NSDictionary *bindings) {
                return [app matches:query];
            }]];
        }
        if (self.alphabetical) apps = [apps sortedArrayUsingComparator:^NSComparisonResult(LCSVApp *a, LCSVApp *b) {
            return [a.name localizedStandardCompare:b.name];
        }];
        if (!self.address && !apps.count) continue;
        [sections addObject:url]; [rows addObject:apps];
    }
    self.sections = self.showsSources ? all : sections; self.rows = rows;
    self.updateCount = updates.count;
    self.loading = loading;
    self.updateCheckFailed = updateCheckFailed;
    if (!loading) [self.refreshControl endRefreshing];
    [self.tableView reloadData];
}
- (BOOL)isUpdateEntrySection:(NSInteger)section { return self.showsSources && self.updateCount && section == 0; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)view {
    return self.showsSources ? (self.updateCount ? 2 : 1) : MAX(1, self.sections.count);
}
- (NSInteger)tableView:(UITableView *)view numberOfRowsInSection:(NSInteger)section {
    if ([self isUpdateEntrySection:section]) return 1;
    if (self.showsSources) return self.sections.count;
    return self.rows.count ? self.rows[section].count : 0;
}
- (NSString *)tableView:(UITableView *)view titleForHeaderInSection:(NSInteger)section {
    if ([self isUpdateEntrySection:section]) return nil;
    if (self.showsSources) return [NSString stringWithFormat:@"已订阅 · %lu", (unsigned long)self.sections.count];
    if (!self.sections.count) return nil;
    NSString *name = self.address ? @"应用" : [LCSVStore.shared nameFor:self.sections[section]];
    return [NSString stringWithFormat:@"%@ · %lu", name, (unsigned long)self.rows[section].count];
}
- (NSString *)tableView:(UITableView *)view titleForFooterInSection:(NSInteger)section {
    if ([self isUpdateEntrySection:section]) return nil;
    if (self.showsSources) {
        if (LCSVStore.shared.hasPendingChanges) return @"订阅变更将在下次启动时同步到原生列表。";
        if (!self.sections.count) return @"轻点右上角的 ＋ 添加源。";
        if (self.managing) return @"点选源进行编辑，拖动右侧手柄排序。";
        return nil;
    }
    if (self.updatesOnly) {
        if (!self.rows.count && self.loading) return @"正在检查更新…";
        if (self.updateCheckFailed && section == (NSInteger)MAX(1, self.rows.count) - 1) return @"部分订阅未能刷新。下拉可重试。";
        if (!self.rows.count && !self.query.length) return @"没有可更新的应用";
    }
    if (self.address) {
        NSString *problem = [LCSVStore.shared errorFor:self.address];
        if (problem) return [NSString stringWithFormat:@"刷新失败：%@。下拉可重试。", problem];
        if (![LCSVStore.shared catalogFor:self.address]) return @"正在读取源…";
    }
    if (!self.rows.count || !self.rows[section].count) return @"没有匹配的应用";
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)view cellForRowAtIndexPath:(NSIndexPath *)path {
    LCSVStore *store = LCSVStore.shared;
    if ([self isUpdateEntrySection:path.section]) {
        UITableViewCell *cell = [view dequeueReusableCellWithIdentifier:@"updates"];
        if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"updates"];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.textLabel.text = @"可更新";
        cell.imageView.image = [UIImage systemImageNamed:@"arrow.down.circle"];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu 个应用", (unsigned long)self.updateCount];
        return cell;
    }
    if (self.showsSources) {
        LCSVSourceCell *cell = [view dequeueReusableCellWithIdentifier:@"source" forIndexPath:path];
        NSString *url = self.sections[path.row];
        LCSVCatalog *catalog = [store catalogFor:url];
        cell.name.text = [store nameFor:url];
        NSString *count = catalog ? [NSString stringWithFormat:@"%lu 个应用", (unsigned long)catalog.apps.count] : @"正在读取…";
        NSString *error = [store errorFor:url];
        cell.count.text = error ? (catalog ? [count stringByAppendingString:@" · 刷新失败"] : error) : count;
        [cell.icon load:catalog.icon placeholder:@"books.vertical"];
        return cell;
    }
    LCSVAppCell *cell = [view dequeueReusableCellWithIdentifier:@"app" forIndexPath:path];
    __weak LCSVBrowser *weakSelf = self;
    LCSVApp *app = self.rows[path.section][path.row];
    [cell showApp:app installed:[store installedVersionsFor:app] update:[store hasUpdateFor:app]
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
    if (self.showsSources) {
        NSString *url = self.sections[path.row];
        if (self.managing) [self editAddress:url];
        else [self.navigationController pushViewController:[[LCSVBrowser alloc] initWithAddress:url] animated:YES];
    } else {
        LCSVApp *app = self.rows[path.section][path.row];
        LCSVStore *store = LCSVStore.shared;
        BOOL update = [store hasUpdateFor:app];
        NSMutableArray *parts = [NSMutableArray arrayWithObjects:[store nameFor:self.sections[path.section]], app.bundleID, nil];
        NSString *installed = LCSVInstalledVersionText([store installedVersionsFor:app]);
        if (installed) [parts addObject:installed];
        NSString *target = [app displayVersion];
        if (target.length) [parts addObject:[NSString stringWithFormat:@"%@ %@", update ? @"可更新至" : @"源版本", target]];
        if (app.releaseNotes.length) [parts addObject:[@"更新说明\n" stringByAppendingString:app.releaseNotes]];
        if (app.summary.length && ![app.summary isEqual:app.releaseNotes]) [parts addObject:app.summary];
        if (app.fullDescription.length && ![app.fullDescription isEqual:app.summary] && ![app.fullDescription isEqual:app.releaseNotes])
            [parts addObject:app.fullDescription];
        UIAlertController *detail = [UIAlertController alertControllerWithTitle:app.name message:[parts componentsJoinedByString:@"\n\n"] preferredStyle:UIAlertControllerStyleAlert];
        [detail addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
        if (app.download) [detail addAction:[UIAlertAction actionWithTitle:update ? @"更新" : @"安装"
                                                                   style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self install:app]; }]];
        [self presentViewController:detail animated:YES completion:nil];
    }
}
- (void)install:(LCSVApp *)app {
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
