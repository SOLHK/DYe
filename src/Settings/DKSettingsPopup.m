//
//  DKSettingsPopup.m
//  设置页弹层：说明气泡与作者信息卡片。两者共用一层铺满窗口的承载视图，
//  它接住弹层以外的触摸并收起弹层，这一下不再传给下面的控件；同一时刻只有一个弹层。
//

#import "DKSettingsInternal.h"
#import "DKKeys.h"

static NSString *const kDKAuthorName   = @"Hierarch";
static NSString *const kDKAuthorRole   = @"Dye 上游 DYKiller 作者";
static NSString *const kDKAuthorHandle = @"@Hierarch";
static NSString *const kDKRepoTitle    = @"上游 GitHub · DYKiller";
static NSString *const kDKRepoURL      = @"https://github.com/HierarchThurs/DYKiller";
static NSString *const kDKTelegramName  = @"上游 Telegram";
static NSString *const kDKTelegramTitle = @"t.me/DYKiller";
static NSString *const kDKTelegramURL   = @"https://t.me/DYKiller";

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
    self.layer.cornerRadius = 16.0;
    self.layer.masksToBounds = YES;
    self.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *name = DKLabel(kDKAuthorName, [UIFont systemFontOfSize:19.0 weight:UIFontWeightSemibold], text);
    UILabel *role = DKLabel(kDKAuthorRole, [UIFont systemFontOfSize:13.0], sub);

    // 仓库行与 Telegram 行。
    DKSettingsPressRow *repo = [self dk_linkRowWithSymbol:@"chevron.left.forwardslash.chevron.right" fallback:@"link"
                                                    title:kDKAuthorHandle subtitle:kDKRepoTitle url:kDKRepoURL];
    DKSettingsPressRow *telegram = [self dk_linkRowWithSymbol:@"paperplane" fallback:@"link"
                                                        title:kDKTelegramName subtitle:kDKTelegramTitle url:kDKTelegramURL];

    UIView *separator = [[UIView alloc] init];
    separator.backgroundColor = line;
    separator.translatesAutoresizingMaskIntoConstraints = NO;

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    [close setTitleColor:text forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightMedium];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close addTarget:self action:@selector(dk_close) forControlEvents:UIControlEventTouchUpInside];

    for (UIView *view in @[ name, role, repo, telegram, separator, close ]) [self addSubview:view];

    [NSLayoutConstraint activateConstraints:@[
        [self.widthAnchor constraintEqualToConstant:300.0],
        [name.topAnchor constraintEqualToAnchor:self.topAnchor constant:26.0],
        [name.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [role.topAnchor constraintEqualToAnchor:name.bottomAnchor constant:2.0],
        [role.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],

        [repo.topAnchor constraintEqualToAnchor:role.bottomAnchor constant:20.0],
        [repo.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16.0],
        [repo.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16.0],
        [telegram.topAnchor constraintEqualToAnchor:repo.bottomAnchor constant:20.0],
        [telegram.leadingAnchor constraintEqualToAnchor:repo.leadingAnchor],
        [telegram.trailingAnchor constraintEqualToAnchor:repo.trailingAnchor],

        [separator.topAnchor constraintEqualToAnchor:telegram.bottomAnchor constant:20.0],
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
        [card.centerYAnchor constraintEqualToAnchor:popup.centerYAnchor],
    ]];
    [popup layoutIfNeeded];
    popup.content = card;
    [popup presentFromScale:1.06];
}

#pragma mark - 版本与更新日志卡片

@interface DKSettingsVersionCard : UIView
@end

@implementation DKSettingsVersionCard

- (instancetype)initWithMaxHeight:(CGFloat)maxHeight {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    UIColor *panel = DKDynamicColor(UIColor.whiteColor, DKRGB(0x1E1E22, 1.0));
    UIColor *text = DKDynamicColor(DKRGB(0x161823, 1.0), [UIColor colorWithWhite:1.0 alpha:0.92]);
    UIColor *sub = DKDynamicColor(DKRGB(0x8A8B91, 1.0), [UIColor colorWithWhite:1.0 alpha:0.54]);
    UIColor *well = DKDynamicColor(DKRGB(0xF4F5F7, 1.0), DKRGB(0x2A2A2F, 1.0));
    UIColor *line = DKDynamicColor(DKRGB(0x161823, 0.06), [UIColor colorWithWhite:1.0 alpha:0.08]);

    self.backgroundColor = panel;
    self.layer.cornerRadius = 16.0;
    self.layer.masksToBounds = YES;
    self.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *title = DKLabel([NSString stringWithFormat:@"Dye %@", DKVersionDisplayText()],
                             [UIFont systemFontOfSize:19.0 weight:UIFontWeightSemibold], text);
    UILabel *subtitle = DKLabel(DKVersionIsTestingBuild() ? @"完整功能汇总 · 测试版本" : @"完整功能汇总 · 正式发布",
                               [UIFont systemFontOfSize:12.5], sub);

    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.showsVerticalScrollIndicator = YES;
    scroll.alwaysBounceVertical = YES;

    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];

    NSArray<NSArray<NSString *> *> *sections = @[
        @[ @"画质与无水印下载增强",
           @"· 默认播放画质：支持「跟随抖音 / 抖音最高档 / 原画直链」\n"
           @"· 原画仅 Wi-Fi：仅非计费 Wi-Fi 启用原画直链，移动/计费网络自动回退抖音最高档\n"
           @"· 下载视频编码格式：支持「默认 / H264 / H265 / 原画直链」，自动相册兼容校验并兜底回退" ],
        @[ @"iOS 26+ 液态玻璃与外观材质",
           @"· 顶栏与底栏提供 5 档外观：关闭 / 模糊玻璃 / 清透玻璃 / 柔性粉雾 / 粉雾玻璃\n"
           @"· 顶栏与底栏新增「柔粉微光」选中色，完整保留原生透镜滑动与弹性交互\n"
           @"· 播放页回归上游原生排版与按钮位置，消除评论区开合时的进度条与文案抖动\n"
           @"· 评论区、分享面板、聊天页、图文详情页、听抖音、长按菜单、应用内通知与音频可视化全场景适配" ],
        @[ @"Dock 动态交互与 120Hz 流畅度优化",
           @"· 支持系统圆键（左 / 右 / 中）、「tiktok交互」与「Siriai交互」（居中短线形变与自动淡出）\n"
           @"· 优化轻提过渡缓动与快速上下拉黏滞阻尼，120Hz 全程丝滑跟手、自然回弹\n"
           @"· 零延迟点击响应；胶囊、拍摄键、图标与文字原位同步等比缩放零重叠" ],
        @[ @"互动图标与播放体验",
           @"· 内置 Naloia 专属四键动态图标（点赞 / 评论 / 收藏 / 分享），统一视觉大小并优化点赞 0ms 跟手动画\n"
           @"· 支持视频全屏、进度条与底部栏目手动偏移、Lynx 特殊卡片与原生覆盖层避让、双列沉浸\n"
           @"· 支持发布时间与地区显色/渐变、GeoNames 国外地区解析、弹幕改色及全方位界面精简与备份" ],
    ];

    for (NSArray<NSString *> *entry in sections) {
        UIView *card = [[UIView alloc] init];
        card.backgroundColor = well;
        card.layer.cornerRadius = 12.0;
        card.translatesAutoresizingMaskIntoConstraints = NO;

        UILabel *secTitle = DKLabel(entry[0], [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold], text);
        secTitle.numberOfLines = 0;
        UILabel *secBody = DKLabel(entry[1], [UIFont systemFontOfSize:12.5], sub);
        secBody.numberOfLines = 0;

        NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
        para.lineSpacing = 3.0;
        secBody.attributedText = [[NSAttributedString alloc] initWithString:entry[1] attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:12.5],
            NSForegroundColorAttributeName: sub,
            NSParagraphStyleAttributeName: para,
        }];

        [card addSubview:secTitle];
        [card addSubview:secBody];
        [NSLayoutConstraint activateConstraints:@[
            [secTitle.topAnchor constraintEqualToAnchor:card.topAnchor constant:10.0],
            [secTitle.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12.0],
            [secTitle.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12.0],
            [secBody.topAnchor constraintEqualToAnchor:secTitle.bottomAnchor constant:5.0],
            [secBody.leadingAnchor constraintEqualToAnchor:secTitle.leadingAnchor],
            [secBody.trailingAnchor constraintEqualToAnchor:secTitle.trailingAnchor],
            [secBody.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10.0],
        ]];
        [stack addArrangedSubview:card];
    }

    UIView *separator = [[UIView alloc] init];
    separator.backgroundColor = line;
    separator.translatesAutoresizingMaskIntoConstraints = NO;

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    [close setTitleColor:text forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightMedium];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close addTarget:self action:@selector(dk_close) forControlEvents:UIControlEventTouchUpInside];

    for (UIView *view in @[ title, subtitle, scroll, separator, close ]) [self addSubview:view];

    CGFloat scrollHeight = MAX(220.0, MIN(380.0, maxHeight - 130.0));
    [NSLayoutConstraint activateConstraints:@[
        [self.widthAnchor constraintEqualToConstant:320.0],
        [title.topAnchor constraintEqualToAnchor:self.topAnchor constant:22.0],
        [title.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [subtitle.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:3.0],
        [subtitle.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],

        [scroll.topAnchor constraintEqualToAnchor:subtitle.bottomAnchor constant:14.0],
        [scroll.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14.0],
        [scroll.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14.0],
        [scroll.heightAnchor constraintEqualToConstant:scrollHeight],

        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],

        [separator.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:14.0],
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

- (void)dk_close {
    [gPopup dismiss];
}

@end

void DKSettingsShowVersionCard(UIView *host) {
    DKSettingsPopupHost *popup = DKMakeHost(host, YES);
    if (!popup) return;
    CGFloat maxHeight = CGRectGetHeight(popup.bounds) * 0.72;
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
