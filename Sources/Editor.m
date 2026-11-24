#import "Browser.h"

@interface LCSVEditor () <UITextViewDelegate>
@property(nonatomic,copy) NSString *old, *checkedAddress, *status;
@property(nonatomic,strong) LCSVCatalog *checked;
@property(nonatomic,strong) NSData *bytes;
@property(nonatomic,strong) UITextField *alias;
@property(nonatomic,strong) UITextView *address;
@property(nonatomic) NSUInteger generation;
@end

@implementation LCSVEditor
- (instancetype)initWithAddress:(NSString *)address {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) _old = [address copy];
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.old ? @"编辑源" : @"添加源";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(save)];
    self.alias = [UITextField new];
    self.alias.placeholder = @"使用源提供的名称";
    self.alias.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.alias.text = self.old ? [LCSVStore.shared aliasFor:self.old] : @"";
    self.address = [UITextView new];
    self.address.text = self.old ?: @"";
    self.address.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.address.adjustsFontForContentSizeCategory = YES;
    self.address.keyboardType = UIKeyboardTypeURL;
    self.address.autocorrectionType = UITextAutocorrectionTypeNo;
    self.address.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.address.smartDashesType = UITextSmartDashesTypeNo;
    self.address.smartQuotesType = UITextSmartQuotesTypeNo;
    self.address.delegate = self;
    self.address.accessibilityLabel = @"订阅地址";
    self.alias.accessibilityLabel = @"本地名称";
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
}
- (void)close { self.generation++; [self dismissViewControllerAnimated:YES completion:self.didClose]; }
- (void)textViewDidChange:(UITextView *)view {
    self.generation++;
    self.checked = nil; self.bytes = nil; self.checkedAddress = nil;
    [self setMessage:nil];
}
- (void)setMessage:(NSString *)text {
    self.status = text;
    NSIndexPath *path = [NSIndexPath indexPathForRow:1 inSection:1];
    [self.tableView reloadRowsAtIndexPaths:@[path] withRowAnimation:UITableViewRowAnimationNone];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.old ? 3 : 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 1 ? 3 : 1;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"本地名称";
    if (section == 1) return @"订阅地址";
    return nil;
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 1 ? @"订阅变更会立即用于浏览，并在下次启动 LiveContainer 时同步到原生列表。" : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (path.section < 2 && path.row == 0) {
        UIView *field = path.section == 0 ? self.alias : self.address;
        field.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:field];
        UILayoutGuide *m = cell.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [field.leadingAnchor constraintEqualToAnchor:m.leadingAnchor], [field.trailingAnchor constraintEqualToAnchor:m.trailingAnchor],
            [field.topAnchor constraintEqualToAnchor:m.topAnchor], [field.bottomAnchor constraintEqualToAnchor:m.bottomAnchor],
            [field.heightAnchor constraintGreaterThanOrEqualToConstant:path.section == 0 ? 30 : 74]
        ]];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (path.section == 2) {
        cell.textLabel.text = @"移除订阅";
        cell.textLabel.textColor = UIColor.systemRedColor;
    } else {
        cell.textLabel.text = path.row == 1 ? @"检查地址" : @"复制地址";
        cell.textLabel.textColor = self.view.tintColor;
        if (path.row == 1) {
            cell.detailTextLabel.text = self.status;
            cell.detailTextLabel.numberOfLines = 0;
        }
    }
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    if (path.section == 2) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"移除订阅？" message:[LCSVStore.shared nameFor:self.old] preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"移除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            [LCSVStore.shared remove:self.old];
            [self close];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    } else if (path.section == 1 && path.row == 1) [self validateThenSave:NO];
    else if (path.section == 1 && path.row == 2) {
        UIPasteboard.generalPasteboard.string = self.address.text;
        [self setMessage:@"地址已复制"];
    }
}
- (NSString *)currentAddress {
    if (self.old && [self.address.text isEqualToString:self.old]) return self.old;
    return LCSVAddress(self.address.text).absoluteString;
}
- (void)validateThenSave:(BOOL)save {
    NSString *address = [self currentAddress];
    if (!address) { [self setMessage:@"请输入有效的订阅地址。"]; return; }
    NSUInteger generation = ++self.generation;
    [self setMessage:@"正在检查…"];
    [LCSVStore.shared check:address completion:^(LCSVCatalog *catalog, NSData *data, NSError *error) {
        if (generation != self.generation || !self.view.window) return;
        if (!catalog) { self.checked = nil; self.bytes = nil; self.checkedAddress = nil; [self setMessage:error.localizedDescription]; return; }
        self.checked = catalog; self.bytes = data; self.checkedAddress = address;
        [self setMessage:[NSString stringWithFormat:@"%@ · %lu 个应用", catalog.name, (unsigned long)catalog.apps.count]];
        if (save) [self save];
    }];
}
- (void)save {
    NSString *address = [self currentAddress];
    if (!address) { [self setMessage:@"请输入有效的订阅地址。"]; return; }
    if (![self.old isEqualToString:address] && ![self.checkedAddress isEqualToString:address]) {
        [self validateThenSave:YES];
        return;
    }
    NSString *alias = [self.alias.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSError *error = [LCSVStore.shared saveOld:self.old next:address alias:alias catalog:self.checked bytes:self.bytes];
    if (error) [self setMessage:error.localizedDescription];
    else [self close];
}
@end
