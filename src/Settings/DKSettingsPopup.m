//
//  DKSettingsPopup.m
//  设置页弹层：说明气泡与作者信息卡片。两者共用一层铺满窗口的承载视图，
//  它接住弹层以外的触摸并收起弹层，这一下不再传给下面的控件；同一时刻只有一个弹层。
//

#import "DKSettingsInternal.h"
#import "DKKeys.h"
#import "DKChangelogData.h"

static NSString *const kDKAuthorName   = @"SOLHK";
static NSString *const kDKAuthorRole   = @"Dye 作者";
static NSString *const kDKAuthorHandle = @"@SOLHK";
static NSString *const kDKRepoTitle    = @"GitHub · Dye";
static NSString *const kDKRepoURL      = @"https://github.com/SOLHK/DYe";
static NSString *const kDKTelegramName  = @"Telegram 频道";
static NSString *const kDKTelegramTitle = @"t.me/Naloiafeed";
static NSString *const kDKTelegramURL   = @"https://t.me/Naloiafeed";

static UIColor *DKDynamicColor(UIColor *light, UIColor *dark) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *trait) {
        return trait.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light;
    }];
}

static UIColor *DKRGB(uint32_t hex, CGFloat alpha) {
    return [UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0 green:((hex >> 8) & 0xFF) / 255.0
                            blue:(hex & 0xFF) / 255.0 alpha:alpha];
}

#pragma mark - 承载层

@interface DKSettingsPopupHost : UIView
@property (nonatomic, strong) UIView *content;
- (void)dismiss;
@end

static __weak DKSettingsPopupHost *gPopup = nil;

@implementation DKSettingsPopupHost

- (instancetype)initWithWindow:(UIWindow *)window dimmed:(BOOL)dimmed {
    if ((self = [super initWithFrame:window.bounds])) {
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.backgroundColor = dimmed ? [UIColor colorWithWhite:0.0 alpha:0.35] : UIColor.clearColor;
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(dismiss)
                                                   name:UIApplicationWillResignActiveNotification object:nil];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

// 弹层自身的空白处也会把触摸转发到这里，按落点区分。
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    CGPoint point = [touches.anyObject locationInView:self];
    if (self.content && CGRectContainsPoint(self.content.frame, point)) return;
    [self dismiss];
}

// 气泡从尖角处放大展开，卡片从略大缩回。
- (void)presentFromScale:(CGFloat)scale {
    self.alpha = 0.0;
    self.content.transform = CGAffineTransformMakeScale(scale, scale);
    [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.alpha = 1.0;
        self.content.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)dismiss {
    if (gPopup == self) gPopup = nil;
    self.userInteractionEnabled = NO;
    [UIView animateWithDuration:0.18 animations:^{
        self.alpha = 0.0;
    } completion:^(__unused BOOL finished) {
        [self removeFromSuperview];
    }];
}

@end

static DKSettingsPopupHost *DKMakeHost(UIView *anchor, BOOL dimmed) {
    UIWindow *window = anchor.window;
    if (!window) return nil;
    [gPopup dismiss];
    DKSettingsPopupHost *host = [[DKSettingsPopupHost alloc] initWithWindow:window dimmed:dimmed];
    host.overrideUserInterfaceStyle = DKSettingsEffectiveInterfaceStyle(anchor);
    [window addSubview:host];
    gPopup = host;
    return host;
}

#pragma mark - 说明气泡

static const CGFloat kDKTipMaxWidth = 264.0;
static const CGFloat kDKTipPadH = 12.0;
static const CGFloat kDKTipPadV = 10.0;
static const CGFloat kDKTipArrowW = 12.0;
static const CGFloat kDKTipArrowH = 6.0;
static const CGFloat kDKTipMargin = 12.0;
static const CGFloat kDKTipIconHalf = 10.0;   // 尖角离 ⓘ 图标中心的距离

// 圆角矩形 + 指向 ⓘ 的尖角，用 CAShapeLayer 画；尖角在上（气泡在下方）或在下。
@interface DKSettingsTipView : UIView
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, assign) CGFloat arrowX;
@property (nonatomic, assign) BOOL arrowUp;
@end

@implementation DKSettingsTipView

+ (Class)layerClass {
    return CAShapeLayer.class;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds), h = CGRectGetHeight(self.bounds);
    CGRect body = self.arrowUp ? CGRectMake(0, kDKTipArrowH, w, h - kDKTipArrowH)
                               : CGRectMake(0, 0, w, h - kDKTipArrowH);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:body cornerRadius:12.0];
    CGFloat baseY = self.arrowUp ? kDKTipArrowH : h - kDKTipArrowH;
    CGFloat tipY = self.arrowUp ? 0 : h;
    UIBezierPath *arrow = [UIBezierPath bezierPath];
    [arrow moveToPoint:CGPointMake(self.arrowX - kDKTipArrowW / 2.0, baseY)];
    [arrow addLineToPoint:CGPointMake(self.arrowX, tipY)];
    [arrow addLineToPoint:CGPointMake(self.arrowX + kDKTipArrowW / 2.0, baseY)];
    [arrow closePath];
    [path appendPath:arrow];
    ((CAShapeLayer *)self.layer).path = path.CGPath;
    self.label.frame = CGRectInset(body, kDKTipPadH, kDKTipPadV);
}

@end

void DKSettingsShowTip(UIView *source, NSString *text) {
    if (!source || !text.length) return;
    DKSettingsPopupHost *host = DKMakeHost(source, NO);
    if (!host) return;

    BOOL dark = host.overrideUserInterfaceStyle == UIUserInterfaceStyleDark;
    DKSettingsTipView *tip = [[DKSettingsTipView alloc] init];
    ((CAShapeLayer *)tip.layer).fillColor = (dark ? DKRGB(0x2E2E32, 0.98) : DKRGB(0x1C1D24, 0.94)).CGColor;
    tip.layer.shadowColor = UIColor.blackColor.CGColor;
    tip.layer.shadowOpacity = 0.18;
    tip.layer.shadowRadius = 12.0;
    tip.layer.shadowOffset = CGSizeMake(0, 6);

    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.numberOfLines = 0;
    label.font = [UIFont systemFontOfSize:13.0];
    label.textColor = UIColor.whiteColor;
    tip.label = label;
    [tip addSubview:label];

    CGSize textSize = [label sizeThatFits:CGSizeMake(kDKTipMaxWidth - kDKTipPadH * 2.0, CGFLOAT_MAX)];
    CGFloat width = ceil(textSize.width) + kDKTipPadH * 2.0;
    CGFloat height = ceil(textSize.height) + kDKTipPadV * 2.0 + kDKTipArrowH;

    // 默认放在 ⓘ 下方，下方放不下且上方放得下时翻到上方。
    CGRect anchor = [source convertRect:source.bounds toView:host];
    UIEdgeInsets safe = source.window.safeAreaInsets;   // 承载层刚插入、尚未布局，安全区取窗口的
    CGFloat belowY = CGRectGetMidY(anchor) + kDKTipIconHalf;
    CGFloat aboveY = CGRectGetMidY(anchor) - kDKTipIconHalf - height;
    BOOL below = belowY + height <= CGRectGetHeight(host.bounds) - safe.bottom - kDKTipMargin
              || aboveY < safe.top + kDKTipMargin;
    CGFloat x = MIN(MAX(CGRectGetMidX(anchor) - width / 2.0, kDKTipMargin),
                    CGRectGetWidth(host.bounds) - kDKTipMargin - width);
    tip.arrowUp = below;
    tip.arrowX = MIN(MAX(CGRectGetMidX(anchor) - x, 16.0), width - 16.0);

    // 缩放从尖角处展开。
    tip.layer.anchorPoint = CGPointMake(tip.arrowX / width, below ? 0.0 : 1.0);
    tip.frame = CGRectMake(x, below ? belowY : aboveY, width, height);
    host.content = tip;
    [host addSubview:tip];
    [host presentFromScale:0.9];
}

#pragma mark - 作者信息卡片

// 整行可点，按下时变淡；点击打开 url。
@interface DKSettingsPressRow : UIControl
@property (nonatomic, copy) NSString *url;
@end

@implementation DKSettingsPressRow
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.6 : 1.0;
}
@end

static UILabel *DKLabel(NSString *text, UIFont *font, UIColor *color) {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = font;
    label.textColor = color;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    return label;
}

static UIImageView *DKSymbol(NSString *name, NSString *fallback, CGFloat size, UIColor *color) {
    UIImageSymbolConfiguration *config =
        [UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightMedium];
    UIImage *image = [UIImage systemImageNamed:name withConfiguration:config]
                  ?: [UIImage systemImageNamed:fallback withConfiguration:config];
    UIImageView *view = [[UIImageView alloc] initWithImage:image];
    view.tintColor = color;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    return view;
}

@interface DKSettingsAuthorCard : UIView
@property (nonatomic, strong) UIColor *textColor;
@property (nonatomic, strong) UIColor *subColor;
@property (nonatomic, strong) UIColor *wellColor;
@property (nonatomic, strong) UIColor *badgeColor;
@end

@implementation DKSettingsAuthorCard

// 链接行：图标徽章 + 标题 / 副标题 + 外链箭头。
- (DKSettingsPressRow *)dk_linkRowWithSymbol:(NSString *)symbol fallback:(NSString *)fallback
                                       title:(NSString *)title subtitle:(NSString *)subtitle url:(NSString *)url {
    DKSettingsPressRow *link = [[DKSettingsPressRow alloc] init];
    link.url = url;
    link.backgroundColor = self.wellColor;
    link.layer.cornerRadius = 12.0;
    link.translatesAutoresizingMaskIntoConstraints = NO;
    link.isAccessibilityElement = YES;
    link.accessibilityTraits = UIAccessibilityTraitLink;
    link.accessibilityLabel = [NSString stringWithFormat:@"%@，%@", title, subtitle];
    [link addTarget:self action:@selector(dk_openLink:) forControlEvents:UIControlEventTouchUpInside];

    UIView *badge = [[UIView alloc] init];
    badge.backgroundColor = self.badgeColor;
    badge.layer.cornerRadius = 10.0;
    badge.translatesAutoresizingMaskIntoConstraints = NO;
    UIImageView *icon = DKSymbol(symbol, fallback, 13.0, self.textColor);
    [badge addSubview:icon];

    UILabel *name = DKLabel(title, [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold], self.textColor);
    UILabel *detail = DKLabel(subtitle, [UIFont systemFontOfSize:12.0], self.subColor);
    UIImageView *arrow = DKSymbol(@"arrow.up.right", @"arrow.up.right", 12.0, self.subColor);
    for (UIView *view in @[ badge, name, detail, arrow ]) {
        view.userInteractionEnabled = NO;
        [link addSubview:view];
    }

    [NSLayoutConstraint activateConstraints:@[
        [link.heightAnchor constraintEqualToConstant:60.0],
        [badge.leadingAnchor constraintEqualToAnchor:link.leadingAnchor constant:12.0],
        [badge.centerYAnchor constraintEqualToAnchor:link.centerYAnchor],
        [badge.widthAnchor constraintEqualToConstant:36.0],
        [badge.heightAnchor constraintEqualToConstant:36.0],
        [icon.centerXAnchor constraintEqualToAnchor:badge.centerXAnchor],
        [icon.centerYAnchor constraintEqualToAnchor:badge.centerYAnchor],
        [name.leadingAnchor constraintEqualToAnchor:badge.trailingAnchor constant:12.0],
        [name.trailingAnchor constraintLessThanOrEqualToAnchor:arrow.leadingAnchor constant:-8.0],
        [name.bottomAnchor constraintEqualToAnchor:link.centerYAnchor constant:1.0],
        [detail.leadingAnchor constraintEqualToAnchor:name.leadingAnchor],
        [detail.topAnchor constraintEqualToAnchor:name.bottomAnchor constant:1.0],
        [detail.trailingAnchor constraintLessThanOrEqualToAnchor:arrow.leadingAnchor constant:-8.0],
        [arrow.trailingAnchor constraintEqualToAnchor:link.trailingAnchor constant:-14.0],
        [arrow.centerYAnchor constraintEqualToAnchor:link.centerYAnchor],
    ]];
    return link;
}

- (instancetype)init {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    UIColor *panel = DKDynamicColor(UIColor.whiteColor, DKRGB(0x1E1E22, 1.0));
    UIColor *text = DKDynamicColor(DKRGB(0x161823, 1.0), [UIColor colorWithWhite:1.0 alpha:0.9]);
    UIColor *sub = DKDynamicColor(DKRGB(0x8A8B91, 1.0), [UIColor colorWithWhite:1.0 alpha:0.5]);
    UIColor *line = DKDynamicColor(DKRGB(0x161823, 0.06), [UIColor colorWithWhite:1.0 alpha:0.08]);
    self.textColor = text;
    self.subColor = sub;
    self.wellColor = DKDynamicColor(DKRGB(0xF4F5F7, 1.0), DKRGB(0x2A2A2F, 1.0));
    self.badgeColor = panel;

    self.backgroundColor = panel;
    self.layer.cornerRadius = 28.0;
    if (@available(iOS 13.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.masksToBounds = YES;
    self.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *name = DKLabel(kDKAuthorName, [UIFont systemFontOfSize:19.0 weight:UIFontWeightSemibold], text);
    UILabel *role = DKLabel(kDKAuthorRole, [UIFont systemFontOfSize:13.0], sub);

    DKSettingsPressRow *repo = [self dk_linkRowWithSymbol:@"chevron.left.forwardslash.chevron.right" fallback:@"link"
                                                    title:kDKAuthorHandle subtitle:kDKRepoTitle url:kDKRepoURL];
    DKSettingsPressRow *telegram = [self dk_linkRowWithSymbol:@"paperplane" fallback:@"link"
                                                        title:kDKTelegramName subtitle:kDKTelegramTitle url:kDKTelegramURL];
    DKSettingsPressRow *website = [self dk_linkRowWithSymbol:@"globe" fallback:@"link"
        title:@"官方网站" subtitle:@"naloia.com" url:@"https://naloia.com/"];
    DKSettingsPressRow *wechat = [self dk_linkRowWithSymbol:@"cup.and.saucer" fallback:@"link"
        title:@"请作者喝咖啡 · 微信" subtitle:@"查看微信赞赏码" url:@"https://naloia.com/images/wechat-reward.jpg"];
    DKSettingsPressRow *alipay = [self dk_linkRowWithSymbol:@"cup.and.saucer" fallback:@"link"
        title:@"请作者喝咖啡 · 支付宝" subtitle:@"打开支付宝收款链接" url:@"https://qr.alipay.com/fkx15746koeaejfjaavko8f"];
    UILabel *note = DKLabel(@"插件免费使用，赞赏完全自愿。", [UIFont systemFontOfSize:13.0], sub);
    note.numberOfLines = 0;

    UIStackView *links = [[UIStackView alloc] initWithArrangedSubviews:@[ website, wechat, alipay, repo, telegram, note ]];
    links.axis = UILayoutConstraintAxisVertical;
    links.spacing = 8.0;
    links.translatesAutoresizingMaskIntoConstraints = NO;
    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:links];
    NSLayoutConstraint *fitLinks = [scroll.heightAnchor constraintEqualToAnchor:links.heightAnchor];
    fitLinks.priority = UILayoutPriorityDefaultHigh;

    UIView *separator = [[UIView alloc] init];
    separator.backgroundColor = line;
    separator.translatesAutoresizingMaskIntoConstraints = NO;

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    [close setTitleColor:text forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightMedium];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close addTarget:self action:@selector(dk_close) forControlEvents:UIControlEventTouchUpInside];

    for (UIView *view in @[ name, role, scroll, separator, close ]) [self addSubview:view];

    [NSLayoutConstraint activateConstraints:@[
        [self.widthAnchor constraintEqualToConstant:300.0],
        [name.topAnchor constraintEqualToAnchor:self.topAnchor constant:26.0],
        [name.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [role.topAnchor constraintEqualToAnchor:name.bottomAnchor constant:2.0],
        [role.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],

        [scroll.topAnchor constraintEqualToAnchor:role.bottomAnchor constant:16.0],
        [scroll.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16.0],
        [scroll.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16.0],
        [links.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [links.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [links.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [links.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [links.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        fitLinks,

        [separator.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:12.0],
        [separator.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [separator.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [separator.heightAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale],
        [close.topAnchor constraintEqualToAnchor:separator.bottomAnchor],
        [close.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [close.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [close.heightAnchor constraintEqualToConstant:50.0],
        [close.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
    ]];
    return self;
}

- (void)dk_openLink:(DKSettingsPressRow *)sender {
    NSURL *url = sender.url.length ? [NSURL URLWithString:sender.url] : nil;
    if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
    [self dk_close];
}

- (void)dk_close {
    [gPopup dismiss];
}

@end

void DKSettingsShowAuthorCard(UIView *host) {
    DKSettingsPopupHost *popup = DKMakeHost(host, YES);
    if (!popup) return;
    DKSettingsAuthorCard *card = [[DKSettingsAuthorCard alloc] init];
    [popup addSubview:card];
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:popup.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:popup.safeAreaLayoutGuide.centerYAnchor],
        [card.topAnchor constraintGreaterThanOrEqualToAnchor:popup.safeAreaLayoutGuide.topAnchor constant:8.0],
        [card.bottomAnchor constraintLessThanOrEqualToAnchor:popup.safeAreaLayoutGuide.bottomAnchor constant:-8.0],
    ]];
    [popup layoutIfNeeded];
    popup.content = card;
    [popup presentFromScale:1.06];
}

#pragma mark - 版本与更新日志卡片（iOS 27 风格）

// 第一次点版本号：显示本次版本的更新；再点一次版本号（卡片标题或设置里的版本行/版本胶囊）：
// 切到全部版本的更新日志；再点切回本次。正文由 DKChangelogEntries() 提供（CHANGELOG.md 生成）。

typedef NS_ENUM(NSInteger, DKVersionNotesMode) {
    DKVersionNotesModeCurrent = 0,
    DKVersionNotesModeAll = 1,
};

static NSArray<NSString *> *DKVersionCurrentEntry(void) {
    NSArray<NSArray<NSString *> *> *entries = DKChangelogEntries();
    if (entries.count == 0) return nil;
    NSString *current = DK_VERSION;
    for (NSArray<NSString *> *entry in entries) {
        if (entry.count >= 2 && [entry[0] isEqualToString:current]) return entry;
    }
    return entries.firstObject;
}

static void DKVersionAppendBody(NSMutableAttributedString *out, NSString *body,
                                UIColor *text, UIColor *sub, UIColor *accent) {
    NSMutableParagraphStyle *headPara = [[NSMutableParagraphStyle alloc] init];
    headPara.lineSpacing = 3.0;
    headPara.paragraphSpacingBefore = 10.0;
    headPara.paragraphSpacing = 4.0;
    headPara.headIndent = 14.0;
    headPara.firstLineHeadIndent = 0.0;

    NSMutableParagraphStyle *subPara = [[NSMutableParagraphStyle alloc] init];
    subPara.lineSpacing = 3.0;
    subPara.paragraphSpacing = 3.0;
    subPara.firstLineHeadIndent = 14.0;
    subPara.headIndent = 26.0;

    NSMutableParagraphStyle *plainPara = [[NSMutableParagraphStyle alloc] init];
    plainPara.lineSpacing = 3.0;
    plainPara.paragraphSpacing = 4.0;

    UIFont *headFont = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
    UIFont *subFont = [UIFont systemFontOfSize:13.0];

    for (NSString *rawLine in [body componentsSeparatedByString:@"\n"]) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (line.length == 0) continue;
        if ([line hasPrefix:@"• "]) {
            NSString *content = [line substringFromIndex:2];
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"●  " attributes:@{
                NSFontAttributeName: [UIFont systemFontOfSize:8.0 weight:UIFontWeightBold],
                NSForegroundColorAttributeName: accent,
                NSBaselineOffsetAttributeName: @(2.5),
                NSParagraphStyleAttributeName: headPara,
            }]];
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:[content stringByAppendingString:@"\n"] attributes:@{
                NSFontAttributeName: headFont,
                NSForegroundColorAttributeName: text,
                NSParagraphStyleAttributeName: headPara,
            }]];
        } else if ([line hasPrefix:@"◦ "]) {
            NSString *content = [line substringFromIndex:2];
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"–  %@\n", content] attributes:@{
                NSFontAttributeName: subFont,
                NSForegroundColorAttributeName: sub,
                NSParagraphStyleAttributeName: subPara,
            }]];
        } else if ([line hasPrefix:@"#"]) {
            NSString *content = [[line stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"# "]] copy];
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:[content stringByAppendingString:@"\n"] attributes:@{
                NSFontAttributeName: [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold],
                NSForegroundColorAttributeName: accent,
                NSParagraphStyleAttributeName: headPara,
            }]];
        } else {
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:[line stringByAppendingString:@"\n"] attributes:@{
                NSFontAttributeName: subFont,
                NSForegroundColorAttributeName: sub,
                NSParagraphStyleAttributeName: plainPara,
            }]];
        }
    }
}

static NSAttributedString *DKVersionNotesText(DKVersionNotesMode mode, UIColor *text, UIColor *sub, UIColor *accent) {
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
    if (mode == DKVersionNotesModeCurrent) {
        NSArray<NSString *> *entry = DKVersionCurrentEntry();
        if (entry.count >= 2) DKVersionAppendBody(out, entry[1], text, sub, accent);
    } else {
        NSMutableParagraphStyle *versionPara = [[NSMutableParagraphStyle alloc] init];
        versionPara.paragraphSpacingBefore = 18.0;
        versionPara.paragraphSpacing = 2.0;
        BOOL first = YES;
        for (NSArray<NSString *> *entry in DKChangelogEntries()) {
            if (entry.count < 2) continue;
            NSMutableParagraphStyle *para = [versionPara mutableCopy];
            if (first) para.paragraphSpacingBefore = 2.0;
            first = NO;
            [out appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"Dye %@\n", entry[0]] attributes:@{
                NSFontAttributeName: [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold],
                NSForegroundColorAttributeName: text,
                NSParagraphStyleAttributeName: para,
            }]];
            DKVersionAppendBody(out, entry[1], text, sub, accent);
        }
    }
    if (out.length == 0) {
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"暂无更新说明" attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:13.0],
            NSForegroundColorAttributeName: sub,
        }]];
    }
    return out;
}

@interface DKSettingsVersionCard : UIView
- (void)toggleMode;
@end

@implementation DKSettingsVersionCard {
    DKVersionNotesMode _mode;
    UIButton *_titleButton;
    UILabel *_subtitle;
    UILabel *_hint;
    UITextView *_textView;
    NSAttributedString *_currentText;
    NSAttributedString *_allText;
    UIColor *_text;
    UIColor *_sub;
    UIColor *_accent;
}

- (instancetype)initWithMaxHeight:(CGFloat)maxHeight {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    UIColor *panel = DKDynamicColor(DKRGB(0xF9F9FB, 0.98), DKRGB(0x1C1C1F, 0.98));
    _text = DKDynamicColor(DKRGB(0x111216, 1.0), [UIColor colorWithWhite:1.0 alpha:0.94]);
    _sub = DKDynamicColor(DKRGB(0x6E6F76, 1.0), [UIColor colorWithWhite:1.0 alpha:0.58]);
    _accent = DKDynamicColor(DKRGB(0x007AFF, 1.0), DKRGB(0x0A84FF, 1.0));
    UIColor *well = DKDynamicColor(UIColor.whiteColor, DKRGB(0x2A2A2E, 1.0));

    self.backgroundColor = panel;
    self.layer.cornerRadius = 30.0;
    if (@available(iOS 13.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.masksToBounds = YES;
    self.translatesAutoresizingMaskIntoConstraints = NO;

    // 顶部 App 图标式渐变方块。
    UIView *tile = [[UIView alloc] init];
    tile.translatesAutoresizingMaskIntoConstraints = NO;
    tile.layer.cornerRadius = 13.0;
    if (@available(iOS 13.0, *)) tile.layer.cornerCurve = kCACornerCurveContinuous;
    tile.layer.masksToBounds = YES;
    CAGradientLayer *gradient = [CAGradientLayer layer];
    gradient.colors = @[ (id)DKRGB(0xFF5E8A, 1.0).CGColor, (id)DKRGB(0x7B5CFF, 1.0).CGColor, (id)DKRGB(0x2FA8FF, 1.0).CGColor ];
    gradient.startPoint = CGPointMake(0.0, 0.0);
    gradient.endPoint = CGPointMake(1.0, 1.0);
    gradient.frame = CGRectMake(0.0, 0.0, 56.0, 56.0);
    [tile.layer addSublayer:gradient];
    UIImageView *glyph = DKSymbol(@"sparkles", @"star.fill", 24.0, UIColor.whiteColor);
    [tile addSubview:glyph];

    _titleButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _titleButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_titleButton setTitle:[NSString stringWithFormat:@"Dye %@", DKVersionDisplayText()] forState:UIControlStateNormal];
    [_titleButton setTitleColor:_text forState:UIControlStateNormal];
    [_titleButton setTitleColor:[_text colorWithAlphaComponent:0.5] forState:UIControlStateHighlighted];
    _titleButton.titleLabel.font = [UIFont systemFontOfSize:24.0 weight:UIFontWeightBold];
    _titleButton.accessibilityHint = @"再次点击版本号切换本次更新与全部更新日志";
    [_titleButton addTarget:self action:@selector(toggleMode) forControlEvents:UIControlEventTouchUpInside];

    _subtitle = DKLabel(@"", [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold], _accent);
    _hint = DKLabel(@"", [UIFont systemFontOfSize:11.5], _sub);

    UIView *notesWell = [[UIView alloc] init];
    notesWell.translatesAutoresizingMaskIntoConstraints = NO;
    notesWell.backgroundColor = well;
    notesWell.layer.cornerRadius = 22.0;
    if (@available(iOS 13.0, *)) notesWell.layer.cornerCurve = kCACornerCurveContinuous;
    notesWell.layer.masksToBounds = YES;

    _textView = [[UITextView alloc] init];
    _textView.translatesAutoresizingMaskIntoConstraints = NO;
    _textView.editable = NO;
    _textView.selectable = NO;
    _textView.backgroundColor = UIColor.clearColor;
    _textView.textContainerInset = UIEdgeInsetsMake(14.0, 14.0, 16.0, 14.0);
    _textView.textContainer.lineFragmentPadding = 0.0;
    _textView.showsVerticalScrollIndicator = YES;
    _textView.alwaysBounceVertical = YES;
    [notesWell addSubview:_textView];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close setTitle:@"完成" forState:UIControlStateNormal];
    [close setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    close.backgroundColor = _accent;
    close.layer.cornerRadius = 24.0;
    if (@available(iOS 13.0, *)) close.layer.cornerCurve = kCACornerCurveContinuous;
    [close addTarget:self action:@selector(dk_close) forControlEvents:UIControlEventTouchUpInside];

    for (UIView *view in @[ tile, _titleButton, _subtitle, _hint, notesWell, close ]) [self addSubview:view];

    CGFloat notesHeight = MAX(220.0, MIN(460.0, maxHeight - 236.0));
    [NSLayoutConstraint activateConstraints:@[
        [self.widthAnchor constraintEqualToConstant:332.0],
        [tile.topAnchor constraintEqualToAnchor:self.topAnchor constant:24.0],
        [tile.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [tile.widthAnchor constraintEqualToConstant:56.0],
        [tile.heightAnchor constraintEqualToConstant:56.0],
        [glyph.centerXAnchor constraintEqualToAnchor:tile.centerXAnchor],
        [glyph.centerYAnchor constraintEqualToAnchor:tile.centerYAnchor],

        [_titleButton.topAnchor constraintEqualToAnchor:tile.bottomAnchor constant:10.0],
        [_titleButton.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_subtitle.topAnchor constraintEqualToAnchor:_titleButton.bottomAnchor constant:0.0],
        [_subtitle.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_hint.topAnchor constraintEqualToAnchor:_subtitle.bottomAnchor constant:3.0],
        [_hint.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],

        [notesWell.topAnchor constraintEqualToAnchor:_hint.bottomAnchor constant:14.0],
        [notesWell.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14.0],
        [notesWell.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14.0],
        [notesWell.heightAnchor constraintEqualToConstant:notesHeight],
        [_textView.topAnchor constraintEqualToAnchor:notesWell.topAnchor],
        [_textView.leadingAnchor constraintEqualToAnchor:notesWell.leadingAnchor],
        [_textView.trailingAnchor constraintEqualToAnchor:notesWell.trailingAnchor],
        [_textView.bottomAnchor constraintEqualToAnchor:notesWell.bottomAnchor],

        [close.topAnchor constraintEqualToAnchor:notesWell.bottomAnchor constant:14.0],
        [close.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:18.0],
        [close.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-18.0],
        [close.heightAnchor constraintEqualToConstant:48.0],
        [close.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-18.0],
    ]];

    _mode = DKVersionNotesModeCurrent;
    [self dk_applyModeAnimated:NO];
    return self;
}

- (void)dk_applyModeAnimated:(BOOL)animated {
    NSAttributedString *content = nil;
    if (_mode == DKVersionNotesModeCurrent) {
        if (!_currentText) _currentText = DKVersionNotesText(DKVersionNotesModeCurrent, _text, _sub, _accent);
        content = _currentText;
        _subtitle.text = @"本次更新";
        _hint.text = @"再次点击版本号查看全部更新日志";
    } else {
        if (!_allText) _allText = DKVersionNotesText(DKVersionNotesModeAll, _text, _sub, _accent);
        content = _allText;
        _subtitle.text = [NSString stringWithFormat:@"全部更新日志 · %lu 个版本", (unsigned long)DKChangelogEntries().count];
        _hint.text = @"点击版本号返回本次更新";
    }
    void (^apply)(void) = ^{
        self->_textView.attributedText = content;
        [self->_textView setContentOffset:CGPointZero animated:NO];
    };
    if (!animated || UIAccessibilityIsReduceMotionEnabled()) {
        apply();
        return;
    }
    [UIView transitionWithView:_textView duration:0.22
                       options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                    animations:apply completion:nil];
    [UIView transitionWithView:_subtitle duration:0.22 options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:nil completion:nil];
}

- (void)toggleMode {
    _mode = (_mode == DKVersionNotesModeCurrent) ? DKVersionNotesModeAll : DKVersionNotesModeCurrent;
    if (@available(iOS 10.0, *)) {
        UISelectionFeedbackGenerator *feedback = [[UISelectionFeedbackGenerator alloc] init];
        [feedback selectionChanged];
    }
    [self dk_applyModeAnimated:YES];
}

- (void)dk_close {
    [gPopup dismiss];
}

@end

void DKSettingsShowVersionCard(UIView *host) {
    // 卡片已经开着时（例如再点一次设置里的版本号），切换本次 / 全部更新日志。
    DKSettingsPopupHost *existing = gPopup;
    if ([existing.content isKindOfClass:DKSettingsVersionCard.class]) {
        [(DKSettingsVersionCard *)existing.content toggleMode];
        return;
    }
    DKSettingsPopupHost *popup = DKMakeHost(host, YES);
    if (!popup) return;
    CGFloat maxHeight = CGRectGetHeight(popup.bounds) * 0.82;
    DKSettingsVersionCard *card = [[DKSettingsVersionCard alloc] initWithMaxHeight:maxHeight];
    [popup addSubview:card];
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:popup.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:popup.centerYAnchor],
    ]];
    [popup layoutIfNeeded];
    popup.content = card;
    [popup presentFromScale:1.06];
}
