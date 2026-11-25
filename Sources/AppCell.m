#import "AppCell.h"
#import <ImageIO/ImageIO.h>

@implementation LCSVIconView {
    NSURL *_url;
    NSURLSessionDataTask *_task;
}
- (void)load:(NSURL *)url placeholder:(NSString *)symbol {
    if (_url && [_url isEqual:url]) return;
    [_task cancel]; _task = nil; _url = url;
    static NSCache *icons;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ icons = [NSCache new]; icons.countLimit = 220; });
    UIImage *cached = url ? [icons objectForKey:url] : nil;
    self.image = cached ?: [UIImage systemImageNamed:symbol];
    if (!url || cached) return;
    __weak LCSVIconView *weakSelf = self;
    void (^display)(NSData *) = ^(NSData *data) {
        if (!data.length) return;
        CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
        if (!source) return;
        NSDictionary *options = @{(__bridge id)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
            (__bridge id)kCGImageSourceThumbnailMaxPixelSize:@126, (__bridge id)kCGImageSourceCreateThumbnailWithTransform:@YES};
        CGImageRef thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
        CFRelease(source);
        if (!thumb) return;
        UIImage *image = [UIImage imageWithCGImage:thumb];
        CGImageRelease(thumb);
        [icons setObject:image forKey:url];
        dispatch_async(dispatch_get_main_queue(), ^{
            LCSVIconView *view = weakSelf;
            if (view && [view->_url isEqual:url]) view.image = image;
        });
    };
    if (url.isFileURL) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ display([NSData dataWithContentsOfURL:url]); });
    } else {
        _task = [NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            if (!error) display(data);
        }];
        [_task resume];
    }
}
- (void)dealloc { [_task cancel]; }
@end

@implementation LCSVAppCell {
    LCSVIconView *_icon;
    UILabel *_name, *_meta, *_summary;
    UIButton *_button;
    LCSVApp *_app;
    void (^_install)(LCSVApp *);
}
static UILabel *RowLabel(UIFontTextStyle style, UIColor *color) {
    UILabel *label = [UILabel new];
    label.font = [UIFont preferredFontForTextStyle:style];
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if (!(self = [super initWithStyle:style reuseIdentifier:identifier])) return nil;
    _icon = [LCSVIconView new]; _icon.contentMode = UIViewContentModeScaleAspectFit;
    _icon.layer.cornerRadius = 9; _icon.clipsToBounds = YES;
    [_icon.widthAnchor constraintEqualToConstant:42].active = YES;
    [_icon.heightAnchor constraintEqualToConstant:42].active = YES;
    _name = RowLabel(UIFontTextStyleHeadline, UIColor.labelColor);
    _meta = RowLabel(UIFontTextStyleCaption1, UIColor.secondaryLabelColor);
    _summary = RowLabel(UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
    _summary.numberOfLines = 2;
    UIStackView *titles = [[UIStackView alloc] initWithArrangedSubviews:@[_name, _meta]];
    titles.axis = UILayoutConstraintAxisVertical; titles.spacing = 2;
    _button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *buttonStyle = UIButtonConfiguration.tintedButtonConfiguration;
    buttonStyle.title = @"安装"; buttonStyle.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    buttonStyle.buttonSize = UIButtonConfigurationSizeSmall;
    _button.configuration = buttonStyle;
    [_button addTarget:self action:@selector(installApp) forControlEvents:UIControlEventTouchUpInside];
    [_button setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_button setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[_icon, titles, _button]];
    head.alignment = UIStackViewAlignmentCenter; head.spacing = 12;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[head, _summary]];
    stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 5;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:stack];
    UILayoutGuide *m = self.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:m.leadingAnchor], [stack.trailingAnchor constraintEqualToAnchor:m.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:m.topAnchor], [stack.bottomAnchor constraintEqualToAnchor:m.bottomAnchor]
    ]];
    return self;
}
- (void)showApp:(LCSVApp *)app installed:(NSArray<LCSVInstalledVersion *> *)installed
         update:(BOOL)update install:(void (^)(LCSVApp *))install {
    _app = app; _install = [install copy];
    _name.text = app.name;
    NSString *target = [app displayVersion];
    NSString *local = LCSVInstalledVersionText(installed);
    if (local && target.length) {
        _meta.text = [NSString stringWithFormat:@"%@\n%@ %@", local, update ? @"可更新至" : @"源版本", target];
    } else {
        _meta.text = local ?: (target.length ? target : app.bundleID);
    }
    _summary.text = app.summary;
    _summary.hidden = !app.summary.length;
    _button.enabled = app.download != nil;
    NSString *action = update ? @"更新" : @"安装";
    UIButtonConfiguration *style = _button.configuration;
    style.title = action;
    _button.configuration = style;
    _button.accessibilityLabel = [NSString stringWithFormat:@"%@ %@", action, app.name];
    [_icon load:app.icon placeholder:@"app"];
}
- (void)installApp { if (_install && _app.download) _install(_app); }
@end
