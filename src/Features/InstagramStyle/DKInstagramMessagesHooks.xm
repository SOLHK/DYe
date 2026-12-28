//
//  DKInstagramMessagesHooks.xm
//  DYKiller / Dye
//
//  Instagram Direct 风格消息页（第三栏，1:1 复刻 Instagram Direct）：
//   - 顶部纯色自适应导航栏（居中用户名 + 极细下拉矢量箭头 + 右侧极简新建消息矢量按钮）；
//   - 紧接导航栏下方的全宽圆角搜索胶囊（灰阶矢量放大镜 +「搜索」，点击直达原生搜索），位于 Skylight 便签头像行之上；
//   - Skylight 头像行：仅在本人首格（AWEIMSkylightBizViewModel）上方挂载「痴迷于...」思考便签气泡、文案改为「你的便签」并隐藏绿色加号角标，同时隐藏「状态设置」齿轮格；
//   - 聊天列表分段头：「消息」（左加粗）+「陌生消息」（右浅灰），移除单元格分隔线并适配深/浅外观；
//   - 严格限定仅在开启 Instagram风 + 消息页子开关时生效，关闭后即时无损还原所有原生节点与列表尺寸。
//

#import "DKInstagramStyle.h"
#import "DKInstagramPalette.h"
#import "DKInstagramSystemThemeSync.h"
#import "DKInstagramNoteComposer.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKContextSearchRouter.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"

#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

static BOOL DKMessagesThemeActive(void) {
    return DKInstagramMessagesUIActive() || !DKAppearanceFollowsDouyin();
}

static UIColor *DKMessagesEffectivePageBackground(BOOL dark) {
    if (!dark) return UIColor.whiteColor;
    return DKInstagramMessagesUIActive() ? DKInsPageBackground(YES) : DKInsRGBColor(0x161616);
}

static void DKInsMsgSyncSubtreeContentColors(UIView *root, BOOL active, BOOL dark, int depth);

@interface AWEIMChatListViewController : UIViewController
@property (nonatomic, strong) UITableView *tableView;
@end

@interface AWEIMChatTabTableView : UITableView
@end

@interface AWEIMMessageTabRootViewController : UIViewController
@end

static const CGFloat kDKInsMsgSearchStripHeight = 50.0;

static char kDKInsMsgNavOverlayKey;
static char kDKInsMsgSavedHiddenKey;
static char kDKInsMsgSavedClipsKey;
static char kDKInsMsgSavedBgKey;
static char kDKInsMsgSectionHeaderKey;
static char kDKInsMsgNoteBubbleKey;
static char kDKInsMsgTableSavedBgKey;
static char kDKInsMsgCellIsBizKey;
static char kDKInsMsgSavedLabelTextKey;
static char kDKInsMsgSavedLabelColorKey;
static char kDKInsMsgSavedBadgeAlphaKey;
static char kDKInsMsgViewportKey;
static char kDKInsMsgFillAlphaKey;

static NSHashTable<AWENavigationBar *> *gDKInsMsgNavBars = nil;
static NSHashTable<AWEIMChatTabTableView *> *gDKInsMsgTables = nil;
static NSHashTable<AWEIMSkylightListView *> *gDKInsMsgSkylightLists = nil;
static NSHashTable<UICollectionViewCell *> *gDKInsMsgSkylightCells = nil;

#pragma mark - 辅助工具

static id DKInsMsgSafeVal(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

static NSString *DKInsMsgCurrentUsername(void) {
    @try {
        Class svcCls = NSClassFromString(@"AWEUserService");
        if (svcCls && [svcCls respondsToSelector:NSSelectorFromString(@"sharedService")]) {
            id svc = ((id (*)(id, SEL))objc_msgSend)(svcCls, NSSelectorFromString(@"sharedService"));
            id imp = DKInsMsgSafeVal(svc, @"serviceImp") ?: svc;
            id user = DKInsMsgSafeVal(imp, @"currentLoginUser") ?: DKInsMsgSafeVal(imp, @"currentUser");
            if (user) {
                NSString *nick = DKInsMsgSafeVal(user, @"nickname");
                if ([nick isKindOfClass:NSString.class] && nick.length) return nick;
                NSString *uid = DKInsMsgSafeVal(user, @"uniqueID");
                if ([uid isKindOfClass:NSString.class] && uid.length) return uid;
            }
        }
    } @catch (__unused NSException *e) {}
    return @"消息";
}

static BOOL DKInsMsgIsMessageTabNavBar(AWENavigationBar *bar) {
    if (!bar) return NO;
    // 通过响应链或子视图类名精准识别消息页顶栏（绝不误伤聊天详情/设置/其它页面导航栏！）
    for (UIResponder *r = bar; r; r = r.nextResponder) {
        NSString *cls = NSStringFromClass([r class]);
        if ([cls containsString:@"AWEIMMessageTab"] || [cls containsString:@"AWEIMChatListViewController"]) {
            return YES;
        }
        if ([r isKindOfClass:UIViewController.class] && ![cls containsString:@"Navigation"]) {
            break;
        }
    }
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:bar];
    for (NSUInteger cursor = 0; cursor < q.count; ++cursor) {
        UIView *cur = q[cursor];
        NSString *cls = NSStringFromClass(cur.class);
        if ([cls containsString:@"AWEIMMessageTab"]) return YES;
        [q addObjectsFromArray:cur.subviews];
    }
    return NO;
}

static void DKInsMsgTriggerNativeComposeInNavBar(AWENavigationBar *bar) {
    if (!bar) return;
    UIControl *bestCtrl = nil;
    UIView *bestTapView = nil;
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:bar];
    for (NSUInteger cursor = 0; cursor < q.count; ++cursor) {
        UIView *cur = q[cursor];
        if (cur.tag == 918273) continue;
        NSString *cls = NSStringFromClass(cur.class);
        NSString *a11y = cur.accessibilityLabel ?: @"";
        BOOL looksCompose = ([cls containsString:@"Plus"] || [cls containsString:@"Compose"]
                             || [a11y containsString:@"发起"] || [a11y containsString:@"新建"]
                             || [a11y containsString:@"加号"] || [a11y containsString:@"添加"]);
        if (looksCompose) {
            if ([cur isKindOfClass:UIControl.class]) {
                bestCtrl = (UIControl *)cur;
                break;
            }
            if (cur.gestureRecognizers.count > 0) {
                bestTapView = cur;
            }
        }
        if (!bestCtrl && [cur isKindOfClass:UIControl.class] && CGRectGetMidX(cur.frame) > CGRectGetWidth(bar.bounds) * 0.65) {
            bestCtrl = (UIControl *)cur;
        }
        [q addObjectsFromArray:cur.subviews];
    }
    if (bestCtrl) {
        [bestCtrl sendActionsForControlEvents:UIControlEventTouchUpInside];
        return;
    }
    if (bestTapView) {
        DKInsInvokeNativeTapOnView(bestTapView);
    }
}

static UIImage *DKInsMsgRenderChevronDown(void) {
    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
    fmt.opaque = NO;
    UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(12.0, 8.0) format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGContextRef c = ctx.CGContext;
            CGContextSetStrokeColorWithColor(c, UIColor.whiteColor.CGColor);
            CGContextSetLineWidth(c, 1.75);
            CGContextSetLineCap(c, kCGLineCapRound);
            CGContextSetLineJoin(c, kCGLineJoinRound);
            CGContextMoveToPoint(c, 2.0, 2.0);
            CGContextAddLineToPoint(c, 6.0, 6.0);
            CGContextAddLineToPoint(c, 10.0, 2.0);
            CGContextStrokePath(c);
        }];
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIImage *DKInsMsgRenderComposeIcon(void) {
    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
    fmt.opaque = NO;
    UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(24.0, 24.0) format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGContextRef c = ctx.CGContext;
            CGContextSetStrokeColorWithColor(c, UIColor.whiteColor.CGColor);
            CGContextSetLineWidth(c, 1.95);
            CGContextSetLineCap(c, kCGLineCapRound);
            CGContextSetLineJoin(c, kCGLineJoinRound);
            // 圆角方框（右上开口）
            UIBezierPath *box = [UIBezierPath bezierPath];
            [box moveToPoint:CGPointMake(12.8, 3.6)];
            [box addLineToPoint:CGPointMake(7.0, 3.6)];
            [box addQuadCurveToPoint:CGPointMake(3.4, 7.2) controlPoint:CGPointMake(3.4, 3.6)];
            [box addLineToPoint:CGPointMake(3.4, 17.0)];
            [box addQuadCurveToPoint:CGPointMake(7.0, 20.6) controlPoint:CGPointMake(3.4, 20.6)];
            [box addLineToPoint:CGPointMake(16.8, 20.6)];
            [box addQuadCurveToPoint:CGPointMake(20.4, 17.0) controlPoint:CGPointMake(20.4, 20.6)];
            [box addLineToPoint:CGPointMake(20.4, 11.2)];
            CGContextAddPath(c, box.CGPath);
            CGContextStrokePath(c);
            // 铅笔斜线 + 笔尖微顿
            CGContextMoveToPoint(c, 10.2, 13.8);
            CGContextAddLineToPoint(c, 19.6, 4.4);
            CGContextStrokePath(c);
        }];
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIImage *DKInsMsgRenderSearchIcon(void) {
    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
    fmt.opaque = NO;
    UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(16.0, 16.0) format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGContextRef c = ctx.CGContext;
            CGContextSetStrokeColorWithColor(c, UIColor.whiteColor.CGColor);
            CGContextSetLineWidth(c, 1.7);
            CGContextSetLineCap(c, kCGLineCapRound);
            CGContextAddEllipseInRect(c, CGRectMake(2.0, 2.0, 9.6, 9.6));
            CGContextMoveToPoint(c, 10.3, 10.3);
            CGContextAddLineToPoint(c, 14.0, 14.0);
            CGContextStrokePath(c);
        }];
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

#pragma mark - Instagram Direct 顶部浮层视图（导航栏 + 下挂全宽搜索胶囊）

@interface DKInsMessagesNavOverlay : UIView
@property (nonatomic, weak) AWENavigationBar *hostNavBar;
@property (nonatomic, strong, readonly) UIView *bgFillView;
@property (nonatomic, strong, readonly) UIControl *titleControl;
@property (nonatomic, strong, readonly) UILabel *titleLabel;
@property (nonatomic, strong, readonly) UIImageView *chevronView;
@property (nonatomic, strong, readonly) UIButton *composeButton;
@property (nonatomic, strong, readonly) UIButton *searchPillButton;
@property (nonatomic, strong, readonly) UIImageView *searchIconView;
@property (nonatomic, strong, readonly) UILabel *searchPlaceholderLabel;
- (void)refreshThemeAndTitle;
@end

@implementation DKInsMessagesNavOverlay

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.tag = 918273;
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;

        _bgFillView = [[UIView alloc] initWithFrame:CGRectZero];
        _bgFillView.userInteractionEnabled = NO;
        [self addSubview:_bgFillView];

        _titleControl = [[UIControl alloc] initWithFrame:CGRectZero];
        [_titleControl addTarget:self action:@selector(handleTitleTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_titleControl];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.font = [UIFont systemFontOfSize:20.5 weight:UIFontWeightBold];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _titleLabel.userInteractionEnabled = NO;
        [_titleControl addSubview:_titleLabel];

        _chevronView = [[UIImageView alloc] initWithImage:DKInsMsgRenderChevronDown()];
        _chevronView.contentMode = UIViewContentModeCenter;
        _chevronView.userInteractionEnabled = NO;
        [_titleControl addSubview:_chevronView];

        _composeButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [_composeButton setImage:DKInsMsgRenderComposeIcon() forState:UIControlStateNormal];
        [_composeButton addTarget:self action:@selector(handleComposeTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_composeButton];

        _searchPillButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _searchPillButton.layer.cornerRadius = 19.0;
        _searchPillButton.layer.cornerCurve = kCACornerCurveContinuous;
        [_searchPillButton addTarget:self action:@selector(handleSearchTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_searchPillButton];

        _searchIconView = [[UIImageView alloc] initWithImage:DKInsMsgRenderSearchIcon()];
        _searchIconView.contentMode = UIViewContentModeCenter;
        _searchIconView.userInteractionEnabled = NO;
        [_searchPillButton addSubview:_searchIconView];

        _searchPlaceholderLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _searchPlaceholderLabel.text = @"搜索";
        _searchPlaceholderLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
        _searchPlaceholderLabel.userInteractionEnabled = NO;
        [_searchPillButton addSubview:_searchPlaceholderLabel];

        [self refreshThemeAndTitle];
    }
    return self;
}

- (void)refreshThemeAndTitle {
    BOOL dark = DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark;
    UIColor *bg = DKInsPageBackground(dark);
    UIColor *ink = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.06 alpha:1.0];
    UIColor *pillBg = dark
        ? DKInsDarkControlColor()
        : [UIColor colorWithRed:240.0 / 255.0 green:242.0 / 255.0 blue:245.0 / 255.0 alpha:1.0];
    UIColor *muted = dark
        ? DKInsDarkSecondaryInk()
        : [UIColor colorWithWhite:0.46 alpha:1.0];

    _bgFillView.backgroundColor = bg;
    _titleLabel.text = DKInsMsgCurrentUsername();
    _titleLabel.textColor = ink;
    _chevronView.tintColor = ink;
    _composeButton.tintColor = ink;
    BOOL hideCompose = DKPrefBool(DKKeyInsMessagesHideCompose);
    _composeButton.hidden = hideCompose;
    _composeButton.userInteractionEnabled = !hideCompose;
    _searchPillButton.backgroundColor = pillBg;
    _searchIconView.tintColor = muted;
    _searchPlaceholderLabel.textColor = muted;
    [self setNeedsLayout];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (previousTraitCollection.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
        [self refreshThemeAndTitle];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 10.0 || h <= 10.0) return;

    CGFloat navH = MAX(44.0, h - kDKInsMsgSearchStripHeight);
    CGFloat barH = 44.0;
    CGFloat barY = MAX(0.0, navH - barH);

    // 向上覆盖状态栏，向下包住搜索条
    _bgFillView.frame = CGRectMake(0.0, -80.0, w, h + 80.0);

    _composeButton.frame = CGRectMake(w - 50.0, barY, 44.0, barH);

    CGFloat maxTitleW = MAX(80.0, w - 120.0);
    CGSize tsz = [_titleLabel sizeThatFits:CGSizeMake(maxTitleW, barH)];
    CGFloat tw = MIN(maxTitleW, ceil(tsz.width));
    CGFloat chevW = 12.0;
    CGFloat gap = 5.0;
    CGFloat totalW = tw + gap + chevW;
    CGFloat ctrlW = totalW + 16.0;
    _titleControl.frame = CGRectMake(round((w - ctrlW) * 0.5), barY, ctrlW, barH);
    _titleLabel.frame = CGRectMake(8.0, 0.0, tw, barH);
    _chevronView.frame = CGRectMake(8.0 + tw + gap, round((barH - 8.0) * 0.5) + 1.0, chevW, 8.0);

    CGFloat pillY = navH + 5.0;
    CGFloat pillW = MAX(120.0, w - 32.0);
    _searchPillButton.frame = CGRectMake(16.0, pillY, pillW, 38.0);
    _searchIconView.frame = CGRectMake(14.0, 11.0, 16.0, 16.0);
    _searchPlaceholderLabel.frame = CGRectMake(38.0, 0.0, MAX(40.0, pillW - 50.0), 38.0);
}

- (void)handleTitleTap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
}

- (void)handleComposeTap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    DKInsMsgTriggerNativeComposeInNavBar(_hostNavBar);
}

- (void)handleSearchTap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    DKContextSearchTrigger();
}

@end

#pragma mark - 聊天列表分段头（消息 / 陌生消息）

@interface DKInsMessagesSectionHeaderView : UIView
- (void)refreshTheme;
@end

@implementation DKInsMessagesSectionHeaderView {
    UILabel *_titleLbl;
    UIButton *_strangerBtn;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;

        _titleLbl = [[UILabel alloc] init];
        _titleLbl.text = @"消息";
        _titleLbl.font = [UIFont systemFontOfSize:16.5 weight:UIFontWeightBold];
        [self addSubview:_titleLbl];

        _strangerBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_strangerBtn setTitle:@"陌生消息" forState:UIControlStateNormal];
        _strangerBtn.titleLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightRegular];
        _strangerBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
        [_strangerBtn addTarget:self action:@selector(handleStrangerTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_strangerBtn];

        [self refreshTheme];
    }
    return self;
}

- (void)refreshTheme {
    BOOL dark = DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark;
    _titleLbl.textColor = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.06 alpha:1.0];
    [_strangerBtn setTitleColor:(dark ? DKInsDarkSecondaryInk() : [UIColor colorWithWhite:0.46 alpha:1.0])
                       forState:UIControlStateNormal];
    BOOL hideTitle = DKPrefBool(DKKeyInsMessagesHideSectionTitle);
    BOOL hideStranger = DKPrefBool(DKKeyInsMessagesHideStrangerEntry);
    _titleLbl.hidden = hideTitle;
    _strangerBtn.hidden = hideStranger;
    _strangerBtn.userInteractionEnabled = !hideStranger;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (previousTraitCollection.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
        [self refreshTheme];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    _titleLbl.frame = CGRectMake(16.0, 0.0, 120.0, h);
    _strangerBtn.frame = CGRectMake(w - 116.0, 0.0, 100.0, h);
}

- (void)handleStrangerTap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    Class routerCls = NSClassFromString(@"AWERouter");
    SEL sel = NSSelectorFromString(@"transferToURLString:");
    if (routerCls && [routerCls respondsToSelector:sel]) {
        @try { ((void (*)(id, SEL, NSString *))objc_msgSend)(routerCls, sel, @"snssdk1128://im/stranger"); } @catch (__unused NSException *e) {}
    }
}

@end

// 41.5 rewrites the table inset to the current Skylight height (0 or 136).
// Reserve the search strip outside the scrollable area, leaving that inset,
// the header's negative origin and the user's current offset entirely native.
static void DKInsMsgLayoutViewport(AWEIMChatTabTableView *table, BOOL active) {
    UIView *host = table.superview;
    if (!host || !CGAffineTransformIsIdentity(table.transform)) return;
    CGRect frame = table.frame;
    BOOL managed = objc_getAssociatedObject(table, &kDKInsMsgViewportKey) != nil;
    CGFloat strip = kDKInsMsgSearchStripHeight;
    if (active) {
        if (fabs(CGRectGetMinY(frame) - CGRectGetMinY(host.bounds)) > 0.5
            || CGRectGetHeight(frame) <= strip
            || fabs(CGRectGetMaxY(frame) - CGRectGetMaxY(host.bounds)) > 0.5) return;
        frame.origin.y += strip;
        frame.size.height -= strip;
        objc_setAssociatedObject(table, &kDKInsMsgViewportKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        if (!managed) return;
        objc_setAssociatedObject(table, &kDKInsMsgViewportKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (fabs(CGRectGetMinY(frame) - CGRectGetMinY(host.bounds) - strip) > 0.5) return;
        frame.origin.y -= strip;
        frame.size.height += strip;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        table.frame = frame;
    }];
    [CATransaction commit];
}

static UICollectionView *DKInsMsgSkylightCollectionView(AWEIMSkylightListView *list) {
    if (!list) return nil;
    id iface = [list respondsToSelector:@selector(skylightInterface)] ? list.skylightInterface : nil;
    if (iface && [iface respondsToSelector:@selector(collectionView)]) {
        UICollectionView *cv = [(AWEIMSkylightViewComponent *)iface collectionView];
        if ([cv isKindOfClass:UICollectionView.class]) return cv;
    }
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:list];
    for (NSUInteger cursor = 0; cursor < q.count; ++cursor) {
        UIView *cur = q[cursor];
        if ([cur isKindOfClass:UICollectionView.class]) return (UICollectionView *)cur;
        [q addObjectsFromArray:cur.subviews];
    }
    return nil;
}

#pragma mark - Skylight 本人便签气泡、文案与绿色角标同步

static BOOL DKInsMsgCellHasSelfLabelText(UIView *root) {
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:root];
    for (NSUInteger cursor = 0; cursor < q.count; ++cursor) {
        UIView *cur = q[cursor];
        if ([cur isKindOfClass:DKInstagramNoteBubbleView.class]) continue;
        if ([cur isKindOfClass:UILabel.class]) {
            NSString *t = ((UILabel *)cur).text ?: @"";
            if ([t containsString:@"限时日常"] || [t isEqualToString:@"你的便签"] || [t containsString:@"发日常"]) {
                return YES;
            }
        }
        [q addObjectsFromArray:cur.subviews];
    }
    return NO;
}

static BOOL DKInsSkylightCellIsSelfSlot(UICollectionViewCell *cell) {
    if (!cell || cell.hidden || cell.alpha < 0.05) return NO;
    // 1. 优先使用 renderWithViewModel: 记录的精准模型判定（AWEIMSkylightBizViewModel / vmType == 8）
    NSNumber *isBiz = objc_getAssociatedObject(cell, &kDKInsMsgCellIsBizKey);
    if (isBiz != nil) {
        return isBiz.boolValue;
    }
    // 2. 若未经过 AWEIMSkylightCommonCell renderWithViewModel:，按文案或 Biz 分区 (0,0) 判定
    if (DKInsMsgCellHasSelfLabelText(cell.contentView)) {
        return YES;
    }
    UIView *sv = cell.superview;
    while (sv && ![sv isKindOfClass:UICollectionView.class]) sv = sv.superview;
    if ([sv isKindOfClass:UICollectionView.class]) {
        UICollectionView *cv = (UICollectionView *)sv;
        NSIndexPath *ip = [cv indexPathForCell:cell];
        if (ip && ip.section == 0 && ip.item == 0) {
            // 仅当其确实位于最左侧（x < 32pt）且不是状态设置项时视为本人格
            CGRect f = cell.frame;
            if (CGRectGetMinX(f) < 32.0) {
                // 排除明确属于好友或状态设置的标签
                NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:cell.contentView];
                for (NSUInteger cursor = 0; cursor < q.count; ++cursor) {
                    UIView *cur = q[cursor];
                    if ([cur isKindOfClass:UILabel.class] && [((UILabel *)cur).text containsString:@"状态"]) {
                        return NO;
                    }
                    [q addObjectsFromArray:cur.subviews];
                }
                return YES;
            }
        }
    }
    return NO;
}

static void DKInsMsgRestoreCellDecorations(UICollectionViewCell *cell) {
    if (!cell) return;
    DKInstagramNoteBubbleView *bubble = objc_getAssociatedObject(cell, &kDKInsMsgNoteBubbleKey);
    if (bubble) {
        [bubble removeFromSuperview];
        objc_setAssociatedObject(cell, &kDKInsMsgNoteBubbleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:cell.contentView];
    for (NSUInteger cursor = 0; cursor < q.count; ++cursor) {
        UIView *cur = q[cursor];
        if ([cur isKindOfClass:UILabel.class]) {
            NSString *origText = objc_getAssociatedObject(cur, &kDKInsMsgSavedLabelTextKey);
            if (origText) {
                ((UILabel *)cur).text = origText;
                objc_setAssociatedObject(cur, &kDKInsMsgSavedLabelTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            id origColor = objc_getAssociatedObject(cur, &kDKInsMsgSavedLabelColorKey);
            if (origColor) {
                ((UILabel *)cur).textColor = [origColor isKindOfClass:UIColor.class] ? (UIColor *)origColor : nil;
                objc_setAssociatedObject(cur, &kDKInsMsgSavedLabelColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
        NSNumber *origAlpha = objc_getAssociatedObject(cur, &kDKInsMsgSavedBadgeAlphaKey);
        if (origAlpha) {
            cur.alpha = origAlpha.doubleValue;
            objc_setAssociatedObject(cur, &kDKInsMsgSavedBadgeAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id savedNodeBg = objc_getAssociatedObject(cur, @selector(dk_insMsgSkylightNodeSavedBg));
        if (savedNodeBg) {
            cur.backgroundColor = [savedNodeBg isKindOfClass:UIColor.class] ? (UIColor *)savedNodeBg : nil;
            objc_setAssociatedObject(cur, @selector(dk_insMsgSkylightNodeSavedBg), nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [q addObjectsFromArray:cur.subviews];
    }
}

static void DKInsMsgSyncSkylightCellDarkSurfaces(UICollectionViewCell *cell) {
    if (!cell || !DKInstagramMessagesUIActive()) return;
    BOOL dark = DKInsPageInterfaceStyle(cell) == UIUserInterfaceStyleDark;
    if (!dark || DKInsUsesNativeDarkPalette()) return;
    UIColor *insBg = DKInsPageBackground(YES);
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:cell.contentView];
    for (NSUInteger cursor = 0; cursor < q.count; ++cursor) {
        UIView *cur = q[cursor];
        if ([cur isKindOfClass:DKInstagramNoteBubbleView.class]) continue;
        UIColor *bg = cur.backgroundColor;
        if (bg && ![bg isEqual:insBg]) {
            CGFloat r = 0, g = 0, b = 0, a = 0;
            UIColor *res = [bg resolvedColorWithTraitCollection:cur.traitCollection];
            if ([res getRed:&r green:&g blue:&b alpha:&a] && a >= 0.85) {
                CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
                if (mx - mn <= 0.10 && mx <= 0.22) {
                    if (!objc_getAssociatedObject(cur, @selector(dk_insMsgSkylightNodeSavedBg))) {
                        objc_setAssociatedObject(cur, @selector(dk_insMsgSkylightNodeSavedBg), bg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    cur.backgroundColor = [insBg colorWithAlphaComponent:a];
                }
            }
        }
        [q addObjectsFromArray:cur.subviews];
    }
}

static void DKInsMsgPresentNoteForCell(UICollectionViewCell *cell) {
    if (!cell || !cell.window) return;
    UIImage *av = nil;
    CGFloat bestArea = 0.0;
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:cell.contentView];
    for (NSUInteger cursor = 0; cursor < q.count; ++cursor) {
        UIView *cur = q[cursor];
        if ([cur isKindOfClass:DKInstagramNoteBubbleView.class]) continue;
        if ([cur isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)cur;
            CGFloat area = CGRectGetWidth(iv.bounds) * CGRectGetHeight(iv.bounds);
            if (iv.image && iv.image.size.width > 16.0 && area > bestArea) {
                bestArea = area;
                av = iv.image;
            }
        }
        [q addObjectsFromArray:cur.subviews];
    }
    DKInstagramPresentNoteComposer(cell.window, av, ^(__unused NSString *text) {
        DKInstagramMessagesRefresh();
    });
}

@interface DKInsMsgBubbleTapProxy : NSObject
@property (nonatomic, weak) UICollectionViewCell *cell;
- (void)handleTap;
@end

@implementation DKInsMsgBubbleTapProxy
- (void)handleTap {
    DKInsMsgPresentNoteForCell(self.cell);
}
@end

static char kDKInsMsgBubbleProxyKey;

static void DKInsSyncSkylightCell(UICollectionViewCell *cell) {
    if (!cell) return;
    if (!gDKInsMsgSkylightCells) gDKInsMsgSkylightCells = [NSHashTable weakObjectsHashTable];
    [gDKInsMsgSkylightCells addObject:cell];

    BOOL msgActive = DKInstagramMessagesUIActive();
    if (!msgActive) {
        DKInsMsgRestoreCellDecorations(cell);
        return;
    }
    DKInsMsgSyncSkylightCellDarkSurfaces(cell);
    if (!DKInsSkylightCellIsSelfSlot(cell)) {
        DKInstagramNoteBubbleView *staleBubble = objc_getAssociatedObject(cell, &kDKInsMsgNoteBubbleKey);
        if (staleBubble) DKInsMsgRestoreCellDecorations(cell);
        DKInsMsgSyncSkylightCellDarkSurfaces(cell);
        return;
    }

    BOOL dark = DKInsPageInterfaceStyle(cell) == UIUserInterfaceStyleDark;

    // 1. 查找本人头像矩形，重命名「限时日常」→「你的便签」，并隐藏头像右下角绿色 + 徽标
    CGRect avatarRect = CGRectZero;
    CGFloat bestAvatarSide = 0.0;
    NSMutableArray<UIView *> *allNodes = [NSMutableArray array];
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:cell.contentView];
    for (NSUInteger cursor = 0; cursor < q.count; ++cursor) {
        UIView *cur = q[cursor];
        if ([cur isKindOfClass:DKInstagramNoteBubbleView.class]) continue;
        [allNodes addObject:cur];
        if ([cur isKindOfClass:UIImageView.class] || [NSStringFromClass(cur.class) containsString:@"Avatar"]) {
            CGFloat cw = CGRectGetWidth(cur.bounds);
            CGFloat ch = CGRectGetHeight(cur.bounds);
            if (cw >= 44.0 && ch >= 44.0 && fabs(cw - ch) < 12.0 && cw > bestAvatarSide) {
                bestAvatarSide = cw;
                avatarRect = [cur convertRect:cur.bounds toView:cell.contentView];
            }
        }
        if ([cur isKindOfClass:UILabel.class]) {
            UILabel *lbl = (UILabel *)cur;
            NSString *txt = lbl.text ?: @"";
            if ([txt containsString:@"限时日常"] || [txt containsString:@"发日常"] || [txt isEqualToString:@"你的便签"]) {
                if (!objc_getAssociatedObject(lbl, &kDKInsMsgSavedLabelTextKey)) {
                    objc_setAssociatedObject(lbl, &kDKInsMsgSavedLabelTextKey, txt, OBJC_ASSOCIATION_COPY_NONATOMIC);
                }
                if (!objc_getAssociatedObject(lbl, &kDKInsMsgSavedLabelColorKey)) {
                    objc_setAssociatedObject(lbl, &kDKInsMsgSavedLabelColorKey,
                                             lbl.textColor ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                if (![lbl.text isEqualToString:@"你的便签"]) {
                    lbl.text = @"你的便签";
                }
                lbl.textColor = dark ? DKInsDarkSecondaryInk() : [UIColor colorWithWhite:0.46 alpha:1.0];
            }
        }
        [q addObjectsFromArray:cur.subviews];
    }

    if (bestAvatarSide >= 44.0) {
        for (UIView *node in allNodes) {
            if (node == cell.contentView || [node isKindOfClass:UILabel.class]) continue;
            CGFloat nw = CGRectGetWidth(node.bounds);
            CGFloat nh = CGRectGetHeight(node.bounds);
            if (nw >= 10.0 && nw <= 30.0 && nh >= 10.0 && nh <= 30.0 && fabs(nw - nh) <= 6.0) {
                CGRect r = [node convertRect:node.bounds toView:cell.contentView];
                BOOL inBottomRight = (CGRectGetMidX(r) >= CGRectGetMidX(avatarRect) + 4.0
                                      && CGRectGetMidY(r) >= CGRectGetMidY(avatarRect) + 4.0
                                      && CGRectGetMaxX(r) <= CGRectGetMaxX(avatarRect) + 14.0
                                      && CGRectGetMaxY(r) <= CGRectGetMaxY(avatarRect) + 14.0);
                if (inBottomRight) {
                    if (!objc_getAssociatedObject(node, &kDKInsMsgSavedBadgeAlphaKey)) {
                        objc_setAssociatedObject(node, &kDKInsMsgSavedBadgeAlphaKey, @(node.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    if (node.alpha > 0.001) node.alpha = 0.0;
                }
            }
        }
    }

    // 2. 在本人头像上方挂载 Instagram「痴迷于...」思考便签气泡
    DKInstagramNoteBubbleView *bubble = objc_getAssociatedObject(cell, &kDKInsMsgNoteBubbleKey);
    if (!bubble) {
        bubble = [[DKInstagramNoteBubbleView alloc] initWithFrame:CGRectZero];
        bubble.placeholderText = @"痴迷于...";
        DKInsMsgBubbleTapProxy *proxy = [[DKInsMsgBubbleTapProxy alloc] init];
        proxy.cell = cell;
        objc_setAssociatedObject(bubble, &kDKInsMsgBubbleProxyKey, proxy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [bubble addTarget:proxy action:@selector(handleTap) forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(cell, &kDKInsMsgNoteBubbleKey, bubble, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    cell.clipsToBounds = NO;
    cell.contentView.clipsToBounds = NO;
    if (bubble.superview != cell.contentView) [cell.contentView addSubview:bubble];
    else [cell.contentView bringSubviewToFront:bubble];

    bubble.darkTheme = dark;
    bubble.noteText = DKInstagramReadSelfNote();
    CGFloat cellW = CGRectGetWidth(cell.bounds);
    CGSize sz = [bubble preferredBubbleSizeWithMaxWidth:MAX(84.0, cellW + 14.0)];
    CGFloat bx = (bestAvatarSide >= 44.0)
        ? round(CGRectGetMidX(avatarRect) - sz.width * 0.5)
        : round((cellW - sz.width) * 0.5);
    CGFloat by = (bestAvatarSide >= 44.0)
        ? round(CGRectGetMinY(avatarRect) - sz.height + 16.0)
        : -6.0;
    bubble.frame = CGRectMake(bx, by, sz.width, sz.height);
}

#pragma mark - 顶栏、列表、Skylight 同步与无损还原

static NSHashTable<UIViewController *> *gMessageSecondary;
static char kMsgSecondary, kMsgNativeBackground, kMsgAppliedBackground, kMsgSeparator;
static void DKSyncMessageSecondary(UIViewController *vc);

BOOL DKMessageSecondaryController(UIViewController *vc) {
    if (objc_getAssociatedObject(vc, &kMsgSecondary)) return YES;
    NSString *name = NSStringFromClass(vc.class);
    return [name isEqualToString:@"AWEIMFoldBoxViewController"]
        || [name hasPrefix:@"AWENotificationContainer"]
        || [name hasPrefix:@"AWEIMFansAndInteract"]
        || [name containsString:@"InteractionNotice"]
        || [name hasPrefix:@"AWEIMStrangerBox"]
        || [name hasPrefix:@"AWEIMGroupList"];
}

static BOOL DKMessageHasInteractionTabs(UIView *node, NSUInteger depth) {
    if (depth > 10 || node.hidden) return NO;
    if ([node isKindOfClass:UILabel.class]) {
        NSString *text = [(UILabel *)node text];
        return [text isEqualToString:@"互动消息"] || [text isEqualToString:@"新关注我的"];
    }
    for (UIView *child in node.subviews) {
        if (DKMessageHasInteractionTabs(child, depth + 1)) return YES;
    }
    return NO;
}

static void DKInsSyncMessagesNavBar(AWENavigationBar *bar) {
    UIViewController *owner = nil;
    for (UIResponder *r = bar.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) { owner = (UIViewController *)r; break; }
    }
    if (owner && (DKMessageSecondaryController(owner) ||
        ([NSStringFromClass(owner.class) hasPrefix:@"AWE"] && DKMessageHasInteractionTabs(bar, 0)))) {
        if (!objc_getAssociatedObject(owner, &kMsgSecondary)) DKSyncMessageSecondary(owner);
        DKMessageSecondaryRow(bar);
        return;
    }
    if (!bar || !DKInsMsgIsMessageTabNavBar(bar)) return;
    if (!gDKInsMsgNavBars) gDKInsMsgNavBars = [NSHashTable weakObjectsHashTable];
    [gDKInsMsgNavBars addObject:bar];

    BOOL active = DKInstagramMessagesUIActive();
    DKInsMessagesNavOverlay *overlay = objc_getAssociatedObject(bar, &kDKInsMsgNavOverlayKey);

    if (active) {
        if (!objc_getAssociatedObject(bar, &kDKInsMsgSavedClipsKey)) {
            objc_setAssociatedObject(bar, &kDKInsMsgSavedClipsKey, @(bar.clipsToBounds), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!objc_getAssociatedObject(bar, &kDKInsMsgSavedBgKey)) {
            objc_setAssociatedObject(bar, &kDKInsMsgSavedBgKey,
                                     bar.backgroundColor ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        bar.clipsToBounds = NO;

        for (UIView *sub in bar.subviews) {
            if (sub == overlay) continue;
            if (!objc_getAssociatedObject(sub, &kDKInsMsgSavedHiddenKey)) {
                objc_setAssociatedObject(sub, &kDKInsMsgSavedHiddenKey, @(sub.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (sub.alpha > 0.001) sub.alpha = 0.0;
        }
        CGRect desiredFrame = CGRectMake(0.0, 0.0, CGRectGetWidth(bar.bounds),
                                         CGRectGetHeight(bar.bounds) + kDKInsMsgSearchStripHeight);
        if (!overlay) {
            overlay = [[DKInsMessagesNavOverlay alloc] initWithFrame:desiredFrame];
            overlay.hostNavBar = bar;
            objc_setAssociatedObject(bar, &kDKInsMsgNavOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (overlay.superview != bar) [bar addSubview:overlay];
        else if (bar.subviews.lastObject != overlay) [bar bringSubviewToFront:overlay];
        if (!CGRectEqualToRect(overlay.frame, desiredFrame)) overlay.frame = desiredFrame;
        [overlay refreshThemeAndTitle];
        BOOL dark = DKInsPageInterfaceStyle(bar) == UIUserInterfaceStyleDark;
        bar.backgroundColor = DKInsPageBackground(dark);
    } else {
        if (overlay) {
            [overlay removeFromSuperview];
            objc_setAssociatedObject(bar, &kDKInsMsgNavOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSNumber *savedClips = objc_getAssociatedObject(bar, &kDKInsMsgSavedClipsKey);
        if (savedClips) {
            bar.clipsToBounds = savedClips.boolValue;
            objc_setAssociatedObject(bar, &kDKInsMsgSavedClipsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id savedBg = objc_getAssociatedObject(bar, &kDKInsMsgSavedBgKey);
        for (UIView *sub in bar.subviews) {
            NSNumber *saved = objc_getAssociatedObject(sub, &kDKInsMsgSavedHiddenKey);
            if (saved) {
                sub.alpha = saved.doubleValue;
                objc_setAssociatedObject(sub, &kDKInsMsgSavedHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
        BOOL nativeThemeActive = !DKAppearanceFollowsDouyin();
        BOOL dark = DKInsPageInterfaceStyle(bar) == UIUserInterfaceStyleDark;
        DKInsSyncNativeSystemThemeWithOptions(bar, nativeThemeActive, NO);
        if (nativeThemeActive) {
            if (!savedBg) {
                objc_setAssociatedObject(bar, &kDKInsMsgSavedBgKey,
                                         bar.backgroundColor ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            bar.backgroundColor = DKMessagesEffectivePageBackground(dark);
            DKInsMsgSyncSubtreeContentColors(bar, YES, dark, 0);
        } else {
            if (savedBg) {
                bar.backgroundColor = [savedBg isKindOfClass:UIColor.class] ? (UIColor *)savedBg : nil;
                objc_setAssociatedObject(bar, &kDKInsMsgSavedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            DKInsMsgSyncSubtreeContentColors(bar, NO, NO, 0);
        }
    }
}

static NSHashTable<UIView *> *gDKInsMsgContainerSurfaces;
static char kDKInsMsgContainerOrigBgKey;
static char kDKInsMsgContainerAppliedBgKey;

static void DKInsMsgSyncAncestorContainerBackgrounds(UIView *seedView, BOOL active) {
    if (!gDKInsMsgContainerSurfaces) gDKInsMsgContainerSurfaces = [NSHashTable weakObjectsHashTable];
    if (!active) {
        for (UIView *v in gDKInsMsgContainerSurfaces.allObjects) {
            UIColor *applied = objc_getAssociatedObject(v, &kDKInsMsgContainerAppliedBgKey);
            id orig = objc_getAssociatedObject(v, &kDKInsMsgContainerOrigBgKey);
            if (applied && orig && [v.backgroundColor isEqual:applied]) {
                v.backgroundColor = (orig == NSNull.null) ? nil : (UIColor *)orig;
            }
            objc_setAssociatedObject(v, &kDKInsMsgContainerOrigBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(v, &kDKInsMsgContainerAppliedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [gDKInsMsgContainerSurfaces removeAllObjects];
        return;
    }
    if (!seedView) return;
    BOOL dark = DKInsPageInterfaceStyle(seedView) == UIUserInterfaceStyleDark;
    UIColor *targetBg = DKMessagesEffectivePageBackground(dark);
    NSUInteger hops = 0;
    for (UIView *cur = seedView; cur && hops < 14; cur = cur.superview, hops++) {
        NSString *cls = NSStringFromClass(cur.class);
        if ([cls containsString:@"UIWindow"] || [cls containsString:@"UILayoutContainerView"]
            || [cls containsString:@"UINavigationTransitionView"] || [cls containsString:@"UIViewControllerWrapperView"]) {
            break;
        }
        UIColor *current = cur.backgroundColor;
        UIColor *prevApplied = objc_getAssociatedObject(cur, &kDKInsMsgContainerAppliedBgKey);
        BOOL stillOurs = prevApplied && current && [current isEqual:prevApplied];
        id origObj = stillOurs ? objc_getAssociatedObject(cur, &kDKInsMsgContainerOrigBgKey) : (current ?: NSNull.null);
        BOOL shouldPaint = (hops == 0) || [cls containsString:@"AWEIM"];
        if (!shouldPaint && origObj != NSNull.null) {
            CGFloat r = 0, g = 0, b = 0, a = 0;
            UIColor *res = [(UIColor *)origObj resolvedColorWithTraitCollection:cur.traitCollection];
            if ([res getRed:&r green:&g blue:&b alpha:&a] && a > 0.5) {
                CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
                if (mx - mn <= 0.12 && (mx <= 0.24 || mn >= 0.85)) shouldPaint = YES;
            }
        }
        if (shouldPaint) {
            if (![current isEqual:targetBg]) {
                objc_setAssociatedObject(cur, &kDKInsMsgContainerOrigBgKey, origObj, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(cur, &kDKInsMsgContainerAppliedBgKey, targetBg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [gDKInsMsgContainerSurfaces addObject:cur];
                cur.backgroundColor = targetBg;
            }
        }
    }
}

static void DKInsSyncSkylightList(AWEIMSkylightListView *list) {
    if (!list) return;
    if (!gDKInsMsgSkylightLists) gDKInsMsgSkylightLists = [NSHashTable weakObjectsHashTable];
    [gDKInsMsgSkylightLists addObject:list];

    BOOL active = DKInstagramMessagesUIActive();
    UICollectionView *cv = DKInsMsgSkylightCollectionView(list);

    if (active) {
        // A reused header can still have the old search-strip offset.
        CGRect frame = list.frame;
        if (fabs(frame.origin.y + kDKInsMsgSearchStripHeight) < 0.5
            && fabs(frame.size.height - CGRectGetHeight(list.superview.bounds)) < 0.5) {
            frame.origin.y = 0;
            list.frame = frame;
        }
        BOOL dark = DKInsPageInterfaceStyle(list) == UIUserInterfaceStyleDark;
        UIColor *bg = DKInsPageBackground(dark);
        if (!objc_getAssociatedObject(list, &kDKInsMsgSavedBgKey)) {
            objc_setAssociatedObject(list, &kDKInsMsgSavedBgKey,
                                     list.backgroundColor ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        list.backgroundColor = bg;
        list.clipsToBounds = NO;
        DKInsMsgSyncAncestorContainerBackgrounds(list.superview, YES);
        if (cv) {
            cv.clipsToBounds = NO;
            cv.backgroundColor = UIColor.clearColor;
        }
        for (UICollectionViewCell *cell in cv.visibleCells) {
            DKInsSyncSkylightCell(cell);
        }
    } else {
        id savedBg = objc_getAssociatedObject(list, &kDKInsMsgSavedBgKey);
        if (savedBg) {
            list.backgroundColor = [savedBg isKindOfClass:UIColor.class] ? (UIColor *)savedBg : nil;
            objc_setAssociatedObject(list, &kDKInsMsgSavedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        for (UICollectionViewCell *cell in cv.visibleCells) {
            DKInsMsgRestoreCellDecorations(cell);
        }
    }
}

static void DKInsMsgSyncRowBackground(UITableViewCell *cell, BOOL active, BOOL dark, BOOL tableLayout = NO);

static void DKInsSyncMessagesTable(AWEIMChatTabTableView *table, BOOL layout = NO) {
    if (!table) return;
    if (!gDKInsMsgTables) gDKInsMsgTables = [NSHashTable weakObjectsHashTable];
    [gDKInsMsgTables addObject:table];
    // 折叠群聊也使用 AWEIMChatTabTableView，但没有消息首页的搜索区或分组标题。
    BOOL active = NO;
    for (UIResponder *r = table.nextResponder; r; r = r.nextResponder) {
        if (![r isKindOfClass:UIViewController.class]) continue;
        if (DKMessageSecondaryController((UIViewController *)r)) break;
        if ([NSStringFromClass(r.class) hasPrefix:@"AWEIMMessageTab"]) {
            active = DKInstagramMessagesUIActive();
            break;
        }
    }
    DKInsMsgLayoutViewport(table, active);
    BOOL themeActive = DKMessagesThemeActive();
    DKInsMessagesSectionHeaderView *hdr = objc_getAssociatedObject(table, &kDKInsMsgSectionHeaderKey);
    BOOL dark = themeActive && DKInsPageInterfaceStyle(table) == UIUserInterfaceStyleDark;

    if (active) {
        if (!objc_getAssociatedObject(table, &kDKInsMsgTableSavedBgKey)) {
            objc_setAssociatedObject(table, &kDKInsMsgTableSavedBgKey,
                                     table.backgroundColor ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIColor *background = DKInsPageBackground(dark);
        if (![table.backgroundColor isEqual:background]) table.backgroundColor = background;
        DKInsMsgSyncAncestorContainerBackgrounds(table.backgroundView ?: table.superview, YES);
        if (table.separatorStyle != UITableViewCellSeparatorStyleNone) table.separatorStyle = UITableViewCellSeparatorStyleNone;

        BOOL bothHeaderItemsHidden = DKPrefBool(DKKeyInsMessagesHideSectionTitle)
            && DKPrefBool(DKKeyInsMessagesHideStrangerEntry);
        UIView *curHeader = table.tableHeaderView;
        if (bothHeaderItemsHidden) {
            if (hdr && curHeader == hdr) {
                table.tableHeaderView = nil;
            }
        } else {
            if (!hdr) {
                hdr = [[DKInsMessagesSectionHeaderView alloc] initWithFrame:CGRectMake(0.0, 0.0, MAX(300.0, CGRectGetWidth(table.bounds)), 36.0)];
                objc_setAssociatedObject(table, &kDKInsMsgSectionHeaderKey, hdr, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            [hdr refreshTheme];
            if (!curHeader || (curHeader != hdr && CGRectGetHeight(curHeader.bounds) < 20.0)) {
                hdr.frame = CGRectMake(0.0, 0.0, MAX(300.0, CGRectGetWidth(table.bounds)), 36.0);
                table.tableHeaderView = hdr;
            }
        }
    } else {
        if (hdr) {
            if (table.tableHeaderView == hdr) {
                table.tableHeaderView = nil;
            } else {
                [hdr removeFromSuperview];
            }
            objc_setAssociatedObject(table, &kDKInsMsgSectionHeaderKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (themeActive) {
            if (!objc_getAssociatedObject(table, &kDKInsMsgTableSavedBgKey)) {
                objc_setAssociatedObject(table, &kDKInsMsgTableSavedBgKey,
                                         table.backgroundColor ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            UIColor *background = DKMessagesEffectivePageBackground(dark);
            if (![table.backgroundColor isEqual:background]) table.backgroundColor = background;
            DKInsMsgSyncAncestorContainerBackgrounds(table.backgroundView ?: table.superview, YES);
        } else {
            id savedBg = objc_getAssociatedObject(table, &kDKInsMsgTableSavedBgKey);
            if (savedBg) {
                table.backgroundColor = [savedBg isKindOfClass:UIColor.class] ? (UIColor *)savedBg : nil;
                objc_setAssociatedObject(table, &kDKInsMsgTableSavedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
    for (UITableViewCell *cell in table.visibleCells) DKInsMsgSyncRowBackground(cell, themeActive, dark, layout);
}

static NSHashTable<UIViewController *> *gDKInsMessageRoots;

void DKInstagramMessagesRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramMessagesRefresh(); });
        return;
    }
    BOOL themeActive = DKMessagesThemeActive();
    for (UIViewController *page in gMessageSecondary.allObjects) DKSyncMessageSecondary(page);
    for (UIViewController *vc in gDKInsMessageRoots.allObjects) {
        DKInsSyncNativeSystemTheme(vc.viewIfLoaded, themeActive);
    }
    for (AWENavigationBar *bar in gDKInsMsgNavBars.allObjects) {
        DKInsSyncMessagesNavBar(bar);
    }
    for (AWEIMSkylightListView *list in gDKInsMsgSkylightLists.allObjects) {
        DKInsSyncSkylightList(list);
        // 触发快照刷新以即时隐藏/恢复「状态设置」格
        AWEIMSkylightViewComponent *vc = [list respondsToSelector:@selector(skylightInterface)] ? list.skylightInterface : nil;
        if (vc && [vc respondsToSelector:@selector(dataSource)]) {
            RxDiffableDataSourceSnapshot *snap = [vc.dataSource snapshot];
            if (snap) [vc applySnapshot:snap animatingDifferences:NO completion:^{}];
        }
        if ([list respondsToSelector:@selector(refreshWithIgnoreFrequency:)]) {
            [list refreshWithIgnoreFrequency:YES];
        }
    }
    for (AWEIMChatTabTableView *tbl in gDKInsMsgTables.allObjects) {
        DKInsSyncMessagesTable(tbl);
    }
    if (!themeActive) {
        DKInsMsgSyncAncestorContainerBackgrounds(nil, NO);
    }
    for (UICollectionViewCell *cell in gDKInsMsgSkylightCells.allObjects) {
        DKInsSyncSkylightCell(cell);
    }
}

#pragma mark - Hooks（严格在 DKInstagramMessagesUIActive() 为 YES 时改造，原生模式零侵入）

%hook AWENavigationBar

- (void)layoutSubviews {
    %orig;
    if (DKMessagesThemeActive() || gMessageSecondary.count || DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark
        || objc_getAssociatedObject(self, &kDKInsMsgNavOverlayKey)
        || objc_getAssociatedObject(self, &kDKInsMsgSavedBgKey)) {
        DKInsSyncMessagesNavBar(self);
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    DKInsMessagesNavOverlay *overlay = objc_getAssociatedObject(self, &kDKInsMsgNavOverlayKey);
    if (overlay && !overlay.isHidden && overlay.alpha > 0.01 && DKInstagramMessagesUIActive()) {
        CGPoint ptInOverlay = [self convertPoint:point toView:overlay];
        if (CGRectContainsPoint(overlay.bounds, ptInOverlay)) {
            UIView *hit = [overlay hitTest:ptInOverlay withEvent:event];
            if (hit) return hit;
        }
    }
    return %orig;
}

%end

%group DKInsMsgTableHooks
%hook AWEIMChatTabTableView

- (void)layoutSubviews {
    // 折叠群聊复用同一张表。只在原生布局后按所属页面决定是否预留搜索栏，
    // 避免转场时每轮先缩短 50pt，再被二级页还原。
    %orig;
    if (DKMessagesThemeActive()
        || objc_getAssociatedObject(self, &kDKInsMsgViewportKey)
        || objc_getAssociatedObject(self, &kDKInsMsgSectionHeaderKey)
        || objc_getAssociatedObject(self, &kDKInsMsgTableSavedBgKey)) {
        DKInsSyncMessagesTable(self, YES);
    }
}

%end
%end

%group DKInsMsgSkylightViewCompHooks
%hook AWEIMSkylightViewComponent

- (void)applySnapshot:(RxDiffableDataSourceSnapshot *)snapshot animatingDifferences:(BOOL)animating completion:(id)completion {
    // INS 风格下过滤「状态设置」齿轮格（vmType == 4），对齐 Instagram 简洁便签行
    if (DKInstagramMessagesUIActive()
        && [snapshot respondsToSelector:@selector(itemIdentifiers)]
        && [snapshot respondsToSelector:@selector(deleteItemsWithIdentifiers:)]) {
        NSMutableArray *drop = [NSMutableArray array];
        for (id model in [snapshot itemIdentifiers]) {
            if ([model respondsToSelector:@selector(vmType)]
                && [(AWEIMOnlineContactAvatarViewModel *)model vmType] == 4) {
                [drop addObject:model];
            }
        }
        if (drop.count > 0) {
            [snapshot deleteItemsWithIdentifiers:drop];
        }
    }
    %orig;
}

%end
%end

%group DKInsMsgSkylightListHooks
%hook AWEIMSkylightListView

- (void)layoutSubviews {
    %orig;
    if (DKInstagramMessagesUIActive() || objc_getAssociatedObject(self, &kDKInsMsgSavedBgKey)) {
        DKInsSyncSkylightList(self);
    }
}

- (void)didMoveToWindow {
    %orig;
    if (self.window && (DKInstagramMessagesUIActive() || objc_getAssociatedObject(self, &kDKInsMsgSavedBgKey))) {
        DKInsSyncSkylightList(self);
    }
}

%end
%end

%group DKInsMsgSkylightHooks
%hook AWEIMSkylightCommonCell

- (void)renderWithViewModel:(AWEIMSkylightCellViewModel *)viewModel {
    %orig;
    id model = [viewModel respondsToSelector:@selector(model)] ? viewModel.model : nil;
    Class bizCls = NSClassFromString(@"AWEIMSkylightBizViewModel");
    BOOL isBiz = (bizCls && [model isKindOfClass:bizCls])
        || ([model respondsToSelector:@selector(vmType)] && [(AWEIMOnlineContactAvatarViewModel *)model vmType] == 8);
    objc_setAssociatedObject(self, &kDKInsMsgCellIsBizKey, @(isBiz), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (DKInstagramMessagesUIActive() || objc_getAssociatedObject(self, &kDKInsMsgNoteBubbleKey)) {
        DKInsSyncSkylightCell(self);
    }
}

- (void)prepareForReuse {
    %orig;
    objc_setAssociatedObject(self, &kDKInsMsgCellIsBizKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKInsMsgRestoreCellDecorations(self);
}

- (void)layoutSubviews {
    %orig;
    if (DKInstagramMessagesUIActive() || objc_getAssociatedObject(self, &kDKInsMsgNoteBubbleKey)) {
        DKInsSyncSkylightCell(self);
    }
}

%end
%end

static char kDKInsMsgRowBgKey;
static char kDKInsMsgAppliedRowBgKey;
static char kDKInsMsgRowStyledKey;
static char kDKInsMsgSavedTextColKey;
static char kDKInsMsgAppliedTextColKey;
static char kDKInsMsgSavedAttrTextKey;
static char kDKInsMsgAppliedAttrTextKey;
static char kDKInsMsgSavedYYLayoutKey;
static char kDKInsMsgAppliedYYLayoutKey;
static char kDKInsMsgSavedIconImgKey;
static char kDKInsMsgAppliedIconImgKey;
static char kDKInsMsgIconAnalyzedKey;
static char kDKInsMsgIconWhiteCacheKey;
static char kDKInsMsgSavedAsyncContentsKey;
static char kDKInsMsgAppliedAsyncContentsKey;
static char kDKInsMsgAppliedAsyncModeKey;
static Class sDKInsMsgAsyncDrawableCls = Nil;
static BOOL gDKInsMsgWritingText = NO;
static BOOL gDKInsMsgWritingContents = NO;
static UITableViewCell *DKInsMsgEnclosingChatCell(UIView *view);

static UIColor *DKInsMsgMapForegroundColor(UIColor *color, UITraitCollection *traits, BOOL dark) {
    if (![color isKindOfClass:UIColor.class]) return nil;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![resolved getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 0;
        if (![resolved getWhite:&w alpha:&a]) return nil;
        r = g = b = w;
    }
    if (a < 0.12) return nil;
    CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
    CGFloat chroma = mx - mn;
    CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;

    if (dark) {
        // 中性黑/深灰墨色（#161823 主标题、次要预览、时间、标签字）：反色为高对比白/灰白
        if (lum < 0.48 && chroma <= 0.14) {
            if (a >= 0.76 && lum < 0.22) {
                return [UIColor colorWithWhite:1.0 alpha:0.95];
            }
            if (DKInstagramMessagesUIActive()) {
                return [DKInsDarkSecondaryInk() colorWithAlphaComponent:MAX(0.76, MIN(0.92, a + 0.18))];
            }
            return [UIColor colorWithWhite:1.0 alpha:(a >= 0.50 ? 0.65 : 0.48)];
        }
        // 深蓝 @提及 提亮为清透浅蓝
        if (lum < 0.46 && b > r + 0.12 && b > g + 0.06) {
            return [UIColor colorWithRed:0.46 green:0.75 blue:1.0 alpha:MAX(0.88, a)];
        }
    } else {
        // 浅色外观 + 抖音原始暗黑：中性白/浅灰字反色为抖音深墨色 #161823
        if (lum > 0.56 && chroma <= 0.14) {
            CGFloat outA = (a >= 0.78) ? 0.94 : (a >= 0.45 ? 0.58 : 0.40);
            return [UIColor colorWithRed:0.086 green:0.094 blue:0.137 alpha:outA];
        }
    }
    return nil;
}

static NSAttributedString *DKInsMsgMapAttributedString(NSAttributedString *attr, UITraitCollection *traits, BOOL dark, BOOL treatMissingAsDefault) {
    if (![attr isKindOfClass:NSAttributedString.class] || attr.length == 0) return nil;
    __block NSMutableAttributedString *mut = nil;
    NSString *ctColorKey = (__bridge NSString *)kCTForegroundColorAttributeName;
    [attr enumerateAttributesInRange:NSMakeRange(0, attr.length) options:0
                          usingBlock:^(NSDictionary<NSAttributedStringKey, id> *attrs, NSRange range, __unused BOOL *stop) {
        UIColor *src = nil;
        id nsCol = attrs[NSForegroundColorAttributeName];
        if ([nsCol isKindOfClass:UIColor.class]) {
            src = (UIColor *)nsCol;
        } else {
            id ctCol = attrs[ctColorKey];
            if (ctCol && CFGetTypeID((__bridge CFTypeRef)ctCol) == CGColorGetTypeID()) {
                src = [UIColor colorWithCGColor:(__bridge CGColorRef)ctCol];
            }
        }
        UIColor *mapped = src ? DKInsMsgMapForegroundColor(src, traits, dark) : nil;
        if (!mapped && !src && treatMissingAsDefault && dark) {
            mapped = DKInstagramMessagesUIActive()
                ? [DKInsDarkSecondaryInk() colorWithAlphaComponent:0.86]
                : [UIColor colorWithWhite:1.0 alpha:0.65];
        }
        if (mapped) {
            if (!mut) mut = [attr mutableCopy];
            [mut addAttribute:NSForegroundColorAttributeName value:mapped range:range];
            [mut addAttribute:ctColorKey value:(__bridge id)mapped.CGColor range:range];
        }
    }];
    return mut ? [mut copy] : nil;
}

static BOOL DKInsMsgImageIsMonochromeDarkIcon(UIImage *image) {
    if (!image || !image.CGImage) return NO;
    NSNumber *cached = objc_getAssociatedObject(image, &kDKInsMsgIconAnalyzedKey);
    if (cached) return cached.boolValue;
    const size_t side = 16;
    uint8_t rgba[16 * 16 * 4];
    memset(rgba, 0, sizeof(rgba));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(rgba, side, side, 8, side * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return NO;
    CGContextDrawImage(ctx, CGRectMake(0, 0, side, side), image.CGImage);
    CGContextRelease(ctx);
    NSUInteger opaqueCount = 0, darkNeutral = 0;
    for (size_t i = 0; i < side * side; i++) {
        uint8_t a = rgba[i * 4 + 3];
        if (a < 28) continue;
        opaqueCount++;
        CGFloat af = (CGFloat)a / 255.0;
        CGFloat r = MIN(1.0, ((CGFloat)rgba[i * 4 + 0] / 255.0) / af);
        CGFloat g = MIN(1.0, ((CGFloat)rgba[i * 4 + 1] / 255.0) / af);
        CGFloat b = MIN(1.0, ((CGFloat)rgba[i * 4 + 2] / 255.0) / af);
        CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
        if (mx <= 0.42 && (mx - mn) <= 0.14) darkNeutral++;
    }
    BOOL isMono = (opaqueCount >= 3 && ((double)darkNeutral / (double)opaqueCount) >= 0.80);
    objc_setAssociatedObject(image, &kDKInsMsgIconAnalyzedKey, @(isMono), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return isMono;
}

static UIImage *DKInsMsgWhiteMonochromeIcon(UIImage *orig) {
    if (!orig) return nil;
    UIImage *cached = objc_getAssociatedObject(orig, &kDKInsMsgIconWhiteCacheKey);
    if (cached) return cached;
    CGSize sz = orig.size;
    if (sz.width <= 0.5 || sz.height <= 0.5) return nil;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = orig.scale > 0 ? orig.scale : UIScreen.mainScreen.scale;
    fmt.opaque = NO;
    UIImage *tmpl = [orig imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIImage *whiteImg = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt]
        imageWithActions:^(__unused UIGraphicsImageRendererContext *rc) {
            [[UIColor colorWithWhite:1.0 alpha:0.78] set];
            [tmpl drawInRect:CGRectMake(0.0, 0.0, sz.width, sz.height)];
        }];
    whiteImg = [whiteImg imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    if (whiteImg) {
        objc_setAssociatedObject(whiteImg, &kDKInsMsgIconAnalyzedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(orig, &kDKInsMsgIconWhiteCacheKey, whiteImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return whiteImg;
}

// 抖音 41.x 会话列表（AWEIMChatListCommonCell）的昵称、消息预览、时间戳与「官方」标签字全部由 IESIMAsyncDrawableView
// 在后台光栅化为透明底 CGImage 写入 layer.contents，不存在 UILabel / YYLabel。
// 通过保持原始 CoreText alpha 抗锯齿包络的线性色度感知重映射，将深墨色 #161823 字形无损转换为暗色高对比白/灰白，同时完整保留行内彩色 Emoji 与红字提醒。
static CGImageRef DKInsMsgCreateMappedAsyncCGImage(CGImageRef srcImage, BOOL dark, BOOL insActive) {
    if (!srcImage) return NULL;
    size_t w = CGImageGetWidth(srcImage);
    size_t h = CGImageGetHeight(srcImage);
    if (w < 2 || h < 2 || w > 2400 || h > 260) return NULL;

    size_t pixelCount = w * h;
    size_t byteCount = pixelCount * 4;
    uint8_t *buf = (uint8_t *)calloc(byteCount, 1);
    if (!buf) return NULL;

    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!cs) cs = CGColorSpaceCreateDeviceRGB();
    CGBitmapInfo bmpInfo = (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGContextRef ctx = CGBitmapContextCreate(buf, w, h, 8, w * 4, cs, bmpInfo);
    if (!ctx) {
        CGColorSpaceRelease(cs);
        free(buf);
        return NULL;
    }
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), srcImage);

    NSUInteger opaqueBgCount = 0;
    NSUInteger darkNeutralSolid = 0;
    NSUInteger lightNeutralSolid = 0;
    NSUInteger darkBlueSolid = 0;
    uint8_t maxDarkNeutralAlpha = 0;
    double darkLumSum = 0.0;

    for (size_t i = 0; i < pixelCount; i++) {
        uint8_t a = buf[i * 4 + 3];
        if (a >= 242) opaqueBgCount++;
        if (a < 20) continue;
        float af = (float)a / 255.0f;
        float r = fminf(1.0f, ((float)buf[i * 4 + 0] / 255.0f) / af);
        float g = fminf(1.0f, ((float)buf[i * 4 + 1] / 255.0f) / af);
        float b = fminf(1.0f, ((float)buf[i * 4 + 2] / 255.0f) / af);
        float mx = fmaxf(r, fmaxf(g, b));
        float mn = fminf(r, fminf(g, b));
        float chroma = mx - mn;
        float lum = 0.2126f * r + 0.7152f * g + 0.0722f * b;

        if (chroma <= 0.18f) {
            if (lum < 0.54f) {
                if (a > maxDarkNeutralAlpha) maxDarkNeutralAlpha = a;
                if (a >= 52) {
                    darkNeutralSolid++;
                    darkLumSum += (double)lum;
                }
            } else if (lum > 0.62f && a >= 52) {
                lightNeutralSolid++;
            }
        } else if (lum < 0.52f && b > r + 0.10f && b > g + 0.04f && a >= 48) {
            darkBlueSolid++;
            if (a > maxDarkNeutralAlpha) maxDarkNeutralAlpha = a;
        }
    }

    // 跳过整张不透明照片/实心图片，仅处理透明底文字/标签位图
    if (((double)opaqueBgCount / (double)pixelCount) > 0.85) {
        CGContextRelease(ctx);
        CGColorSpaceRelease(cs);
        free(buf);
        return NULL;
    }

    if (dark) {
        NSUInteger darkTotal = darkNeutralSolid + darkBlueSolid;
        if (darkTotal == 0 || lightNeutralSolid > darkTotal) {
            CGContextRelease(ctx);
            CGColorSpaceRelease(cs);
            free(buf);
            return NULL;
        }
    } else {
        if (lightNeutralSolid == 0 || darkNeutralSolid >= lightNeutralSolid) {
            CGContextRelease(ctx);
            CGColorSpaceRelease(cs);
            free(buf);
            return NULL;
        }
    }

    uint8_t *origBuf = (uint8_t *)malloc(byteCount);
    if (!origBuf) {
        CGContextRelease(ctx);
        CGColorSpaceRelease(cs);
        free(buf);
        return NULL;
    }
    memcpy(origBuf, buf, byteCount);

    float peakA = fmaxf(0.20f, (float)maxDarkNeutralAlpha / 255.0f);
    float avgDarkLum = (darkNeutralSolid > 0) ? (float)(darkLumSum / (double)darkNeutralSolid) : 0.10f;
    float targetR = 1.0f, targetG = 1.0f, targetB = 1.0f;
    float alphaGain = 1.0f;

    if (dark) {
        if (peakA >= 0.84f) {
            if (avgDarkLum <= 0.24f) {
                // 主标题（昵称 / 群名，原始 #161823 @ alpha 1.0）：高对比纯净亮白，1:1 保持字体粗细
                targetR = 1.0f; targetG = 1.0f; targetB = 1.0f;
                alphaGain = 0.96f;
            } else {
                // 全不透明灰字标签（如「官方」#575862）：清晰亮灰白
                if (insActive) {
                    targetR = 0.83f; targetG = 0.86f; targetB = 0.90f;
                } else {
                    targetR = 0.90f; targetG = 0.90f; targetB = 0.92f;
                }
                alphaGain = 0.93f;
            }
        } else if (peakA >= 0.45f) {
            // 消息摘要预览 / 半透明标签字（原始 #161823 @ alpha ≈ 0.55）
            if (insActive) {
                targetR = 0.74f; targetG = 0.77f; targetB = 0.82f;
                alphaGain = fminf(1.60f, 0.88f / peakA);
            } else {
                targetR = 1.0f; targetG = 1.0f; targetB = 1.0f;
                alphaGain = fminf(1.42f, 0.72f / peakA);
            }
        } else {
            // 右上角时间戳（原始 #161823 @ alpha ≈ 0.30..0.38）
            if (insActive) {
                targetR = 0.71f; targetG = 0.74f; targetB = 0.79f;
                alphaGain = fminf(2.20f, 0.74f / peakA);
            } else {
                targetR = 1.0f; targetG = 1.0f; targetB = 1.0f;
                alphaGain = fminf(1.95f, 0.58f / peakA);
            }
        }
    } else {
        targetR = 0.086f; targetG = 0.094f; targetB = 0.137f;
        alphaGain = 1.0f;
    }

    const int dxOff[4] = { -2, 2, 0, 0 };
    const int dyOff[4] = { 0, 0, -2, 2 };

    for (size_t y = 0; y < h; y++) {
        for (size_t x = 0; x < w; x++) {
            size_t idx = (y * w + x) * 4;
            uint8_t a = origBuf[idx + 3];
            if (a < 4) continue;

            float af = (float)a / 255.0f;
            float r = fminf(1.0f, ((float)origBuf[idx + 0] / 255.0f) / af);
            float g = fminf(1.0f, ((float)origBuf[idx + 1] / 255.0f) / af);
            float b = fminf(1.0f, ((float)origBuf[idx + 2] / 255.0f) / af);
            float mx = fmaxf(r, fmaxf(g, b));
            float mn = fminf(r, fminf(g, b));
            float chroma = mx - mn;
            float lum = 0.2126f * r + 0.7152f * g + 0.0722f * b;

            // 保护行内彩色小黄脸 Emoji 内部的深色眼睛/嘴巴描边不被反色
            if (x >= 2 && x + 2 < w && y >= 2 && y + 2 < h) {
                int colorfulOrBrightNeighbors = 0;
                for (int k = 0; k < 4; k++) {
                    size_t nIdx = ((size_t)((int)y + dyOff[k]) * w + (size_t)((int)x + dxOff[k])) * 4;
                    uint8_t na = origBuf[nIdx + 3];
                    if (na >= 180) {
                        float naf = (float)na / 255.0f;
                        float nr = fminf(1.0f, ((float)origBuf[nIdx + 0] / 255.0f) / naf);
                        float ng = fminf(1.0f, ((float)origBuf[nIdx + 1] / 255.0f) / naf);
                        float nb = fminf(1.0f, ((float)origBuf[nIdx + 2] / 255.0f) / naf);
                        float nChroma = fmaxf(nr, fmaxf(ng, nb)) - fminf(nr, fminf(ng, nb));
                        float nLum = 0.2126f * nr + 0.7152f * ng + 0.0722f * nb;
                        if (nChroma > 0.22f || (dark && nLum > 0.56f)) {
                            colorfulOrBrightNeighbors++;
                        }
                    }
                }
                if (colorfulOrBrightNeighbors >= 2) continue;
            }

            if (dark) {
                if (chroma <= 0.18f && lum < 0.55f) {
                    float newAf = fminf(1.0f, af * alphaGain);
                    float shade = (lum <= 0.24f) ? 1.0f : (1.0f - 0.14f * fminf(1.0f, (lum - 0.24f) / 0.31f));
                    buf[idx + 0] = (uint8_t)lrintf(fminf(255.0f, targetR * shade * newAf * 255.0f));
                    buf[idx + 1] = (uint8_t)lrintf(fminf(255.0f, targetG * shade * newAf * 255.0f));
                    buf[idx + 2] = (uint8_t)lrintf(fminf(255.0f, targetB * shade * newAf * 255.0f));
                    buf[idx + 3] = (uint8_t)lrintf(fminf(255.0f, newAf * 255.0f));
                } else if (lum < 0.52f && b > r + 0.10f && b > g + 0.04f) {
                    // 深蓝色 @提及 提亮为清透浅蓝 #75BFFF
                    float blueAf = fminf(1.0f, af * fmaxf(1.0f, fminf(1.45f, alphaGain)));
                    buf[idx + 0] = (uint8_t)lrintf(fminf(255.0f, 0.46f * blueAf * 255.0f));
                    buf[idx + 1] = (uint8_t)lrintf(fminf(255.0f, 0.75f * blueAf * 255.0f));
                    buf[idx + 2] = (uint8_t)lrintf(fminf(255.0f, 1.00f * blueAf * 255.0f));
                    buf[idx + 3] = (uint8_t)lrintf(fminf(255.0f, blueAf * 255.0f));
                }
            } else {
                if (chroma <= 0.18f && lum > 0.56f) {
                    buf[idx + 0] = (uint8_t)lrintf(fminf(255.0f, targetR * af * 255.0f));
                    buf[idx + 1] = (uint8_t)lrintf(fminf(255.0f, targetG * af * 255.0f));
                    buf[idx + 2] = (uint8_t)lrintf(fminf(255.0f, targetB * af * 255.0f));
                    buf[idx + 3] = a;
                }
            }
        }
    }

    CGImageRef result = CGBitmapContextCreateImage(ctx);
    free(origBuf);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    free(buf);
    return result;
}

static void DKInsMsgSyncAsyncDrawableView(UIView *view, BOOL active, BOOL dark) {
    if (!view || gDKInsMsgWritingContents) return;
    id curContents = view.layer.contents;
    id prevApplied = objc_getAssociatedObject(view, &kDKInsMsgAppliedAsyncContentsKey);

    if (!active) {
        if (prevApplied) {
            id rawSaved = objc_getAssociatedObject(view, &kDKInsMsgSavedAsyncContentsKey);
            if (rawSaved && curContents == prevApplied && curContents != rawSaved) {
                gDKInsMsgWritingContents = YES;
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                view.layer.contents = rawSaved;
                [CATransaction commit];
                gDKInsMsgWritingContents = NO;
            }
            objc_setAssociatedObject(view, &kDKInsMsgSavedAsyncContentsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kDKInsMsgAppliedAsyncContentsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kDKInsMsgAppliedAsyncModeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    if (!curContents) return;
    BOOL insActive = DKInstagramMessagesUIActive();
    NSInteger wantMode = (dark ? 2 : 1) | (insActive ? 4 : 0);
    NSNumber *prevMode = objc_getAssociatedObject(view, &kDKInsMsgAppliedAsyncModeKey);
    if (prevApplied && curContents == prevApplied && prevMode && prevMode.integerValue == wantMode) {
        return;
    }

    id rawContents = (prevApplied && curContents == prevApplied)
        ? objc_getAssociatedObject(view, &kDKInsMsgSavedAsyncContentsKey)
        : curContents;
    if (!rawContents || CFGetTypeID((__bridge CFTypeRef)rawContents) != CGImageGetTypeID()) return;
    objc_setAssociatedObject(view, &kDKInsMsgSavedAsyncContentsKey, rawContents, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    CGImageRef mapped = DKInsMsgCreateMappedAsyncCGImage((__bridge CGImageRef)rawContents, dark, insActive);
    id targetContents = mapped ? (__bridge_transfer id)mapped : rawContents;
    objc_setAssociatedObject(view, &kDKInsMsgAppliedAsyncContentsKey, targetContents, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kDKInsMsgAppliedAsyncModeKey, @(wantMode), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (curContents != targetContents) {
        gDKInsMsgWritingContents = YES;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        view.layer.contents = targetContents;
        [CATransaction commit];
        gDKInsMsgWritingContents = NO;
    }
}

static void DKInsMsgSyncYYLabelColors(UIView *yyView, BOOL active, BOOL dark) {
    if (!yyView || gDKInsMsgWritingText) return;
    SEL getLayoutSel = NSSelectorFromString(@"textLayout");
    SEL setLayoutSel = NSSelectorFromString(@"setTextLayout:");
    SEL getAttrSel = NSSelectorFromString(@"attributedText");
    SEL setAttrSel = NSSelectorFromString(@"setAttributedText:");
    SEL getColSel = @selector(textColor);
    SEL setColSel = @selector(setTextColor:);

    if (!active) {
        gDKInsMsgWritingText = YES;
        id origLayout = objc_getAssociatedObject(yyView, &kDKInsMsgSavedYYLayoutKey);
        id appliedLayout = objc_getAssociatedObject(yyView, &kDKInsMsgAppliedYYLayoutKey);
        if (origLayout && [yyView respondsToSelector:getLayoutSel] && [yyView respondsToSelector:setLayoutSel]) {
            id curL = ((id (*)(id, SEL))objc_msgSend)(yyView, getLayoutSel);
            if (!appliedLayout || curL == appliedLayout) {
                ((void (*)(id, SEL, id))objc_msgSend)(yyView, setLayoutSel, origLayout);
            }
        }
        objc_setAssociatedObject(yyView, &kDKInsMsgSavedYYLayoutKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(yyView, &kDKInsMsgAppliedYYLayoutKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        NSAttributedString *origAttr = objc_getAssociatedObject(yyView, &kDKInsMsgSavedAttrTextKey);
        NSAttributedString *appliedAttr = objc_getAssociatedObject(yyView, &kDKInsMsgAppliedAttrTextKey);
        if (origAttr && [yyView respondsToSelector:getAttrSel] && [yyView respondsToSelector:setAttrSel]) {
            id curA = ((id (*)(id, SEL))objc_msgSend)(yyView, getAttrSel);
            if (!appliedAttr || [curA isEqual:appliedAttr]) {
                ((void (*)(id, SEL, id))objc_msgSend)(yyView, setAttrSel, origAttr);
            }
        }
        objc_setAssociatedObject(yyView, &kDKInsMsgSavedAttrTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(yyView, &kDKInsMsgAppliedAttrTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        UIColor *origCol = objc_getAssociatedObject(yyView, &kDKInsMsgSavedTextColKey);
        UIColor *appliedCol = objc_getAssociatedObject(yyView, &kDKInsMsgAppliedTextColKey);
        if (origCol && [yyView respondsToSelector:getColSel] && [yyView respondsToSelector:setColSel]) {
            id curC = ((id (*)(id, SEL))objc_msgSend)(yyView, getColSel);
            if (!appliedCol || [curC isEqual:appliedCol]) {
                ((void (*)(id, SEL, id))objc_msgSend)(yyView, setColSel, origCol);
            }
        }
        objc_setAssociatedObject(yyView, &kDKInsMsgSavedTextColKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(yyView, &kDKInsMsgAppliedTextColKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        gDKInsMsgWritingText = NO;
        return;
    }

    if ([yyView respondsToSelector:getColSel] && [yyView respondsToSelector:setColSel]) {
        UIColor *curCol = ((UIColor *(*)(id, SEL))objc_msgSend)(yyView, getColSel);
        UIColor *prevApplied = objc_getAssociatedObject(yyView, &kDKInsMsgAppliedTextColKey);
        BOOL stillOurs = (prevApplied && curCol && [curCol isEqual:prevApplied]);
        UIColor *baseCol = stillOurs ? objc_getAssociatedObject(yyView, &kDKInsMsgSavedTextColKey) : curCol;
        UIColor *wantCol = DKInsMsgMapForegroundColor(baseCol, yyView.traitCollection, dark);
        if (wantCol && (!curCol || ![curCol isEqual:wantCol])) {
            objc_setAssociatedObject(yyView, &kDKInsMsgSavedTextColKey, baseCol, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(yyView, &kDKInsMsgAppliedTextColKey, wantCol, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            gDKInsMsgWritingText = YES;
            ((void (*)(id, SEL, id))objc_msgSend)(yyView, setColSel, wantCol);
            gDKInsMsgWritingText = NO;
        }
    }

    if ([yyView respondsToSelector:getLayoutSel] && [yyView respondsToSelector:setLayoutSel]) {
        id curLayout = ((id (*)(id, SEL))objc_msgSend)(yyView, getLayoutSel);
        id prevAppliedLayout = objc_getAssociatedObject(yyView, &kDKInsMsgAppliedYYLayoutKey);
        if (curLayout && curLayout != prevAppliedLayout) {
            @try {
                id srcText = [curLayout valueForKey:@"text"];
                id container = [curLayout valueForKey:@"container"];
                Class layoutCls = NSClassFromString(@"YYTextLayout");
                SEL factorySel = NSSelectorFromString(@"layoutWithContainer:text:");
                if ([srcText isKindOfClass:NSAttributedString.class] && container && layoutCls && [layoutCls respondsToSelector:factorySel]) {
                    NSAttributedString *mappedAttr = DKInsMsgMapAttributedString((NSAttributedString *)srcText, yyView.traitCollection, dark, YES);
                    if (mappedAttr) {
                        id newLayout = ((id (*)(id, SEL, id, id))objc_msgSend)(layoutCls, factorySel, container, mappedAttr);
                        if (newLayout) {
                            objc_setAssociatedObject(yyView, &kDKInsMsgSavedYYLayoutKey, curLayout, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            objc_setAssociatedObject(yyView, &kDKInsMsgAppliedYYLayoutKey, newLayout, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            gDKInsMsgWritingText = YES;
                            ((void (*)(id, SEL, id))objc_msgSend)(yyView, setLayoutSel, newLayout);
                            gDKInsMsgWritingText = NO;
                            return;
                        }
                    }
                }
            } @catch (__unused NSException *e) {
                gDKInsMsgWritingText = NO;
            }
        } else if (curLayout && curLayout == prevAppliedLayout) {
            return;
        }
    }

    if ([yyView respondsToSelector:getAttrSel] && [yyView respondsToSelector:setAttrSel]) {
        NSAttributedString *curAttr = ((NSAttributedString *(*)(id, SEL))objc_msgSend)(yyView, getAttrSel);
        NSAttributedString *prevAppliedAttr = objc_getAssociatedObject(yyView, &kDKInsMsgAppliedAttrTextKey);
        BOOL stillOurs = (prevAppliedAttr && curAttr && [curAttr isEqualToAttributedString:prevAppliedAttr]);
        NSAttributedString *baseAttr = stillOurs ? objc_getAssociatedObject(yyView, &kDKInsMsgSavedAttrTextKey) : curAttr;
        NSAttributedString *mapped = DKInsMsgMapAttributedString(baseAttr, yyView.traitCollection, dark, YES);
        if (mapped && (!curAttr || ![curAttr isEqualToAttributedString:mapped])) {
            objc_setAssociatedObject(yyView, &kDKInsMsgSavedAttrTextKey, baseAttr, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(yyView, &kDKInsMsgAppliedAttrTextKey, mapped, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            gDKInsMsgWritingText = YES;
            ((void (*)(id, SEL, id))objc_msgSend)(yyView, setAttrSel, mapped);
            gDKInsMsgWritingText = NO;
        }
    }
}

static void DKInsMsgSyncSubtreeContentColors(UIView *root, BOOL active, BOOL dark, int depth) {
    if (!root || depth > 7) return;
    if (depth && [root isKindOfClass:NSClassFromString(@"AWEIMChatListCommonCell")]) return;
    NSString *cls = NSStringFromClass(root.class);
    if ([cls isEqualToString:@"DKInsMessagesNavOverlay"]
        || [cls isEqualToString:@"DKInsMessagesSectionHeaderView"]
        || [cls isEqualToString:@"DKInstagramNoteBubbleView"]
        || [cls containsString:@"DUXBadge"]) {
        return;
    }

    // 跳过红点/数字未读角标等高饱和度彩色胶囊，同时将「官方」等中性半透明暗灰标签底板提亮为暗色微亮灰底
    if (depth > 0 && root.backgroundColor) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        UIColor *curBg = root.backgroundColor;
        UIColor *prevBg = objc_getAssociatedObject(root, &kDKInsMsgAppliedRowBgKey);
        BOOL stillOursBg = (prevBg && curBg && [curBg isEqual:prevBg]);
        id savedBgObj = stillOursBg ? objc_getAssociatedObject(root, &kDKInsMsgRowBgKey) : curBg;
        UIColor *baseBg = (savedBgObj == NSNull.null) ? nil : (UIColor *)savedBgObj;
        if ([baseBg isKindOfClass:UIColor.class]
            && [[baseBg resolvedColorWithTraitCollection:root.traitCollection] getRed:&r green:&g blue:&b alpha:&a]
            && a >= 0.03) {
            CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
            if ((mx - mn) > 0.18 && a >= 0.35 && CGRectGetWidth(root.bounds) < 120.0) {
                return;
            }
            BOOL isSmallTagPill = (root.layer.cornerRadius >= 2.0
                && CGRectGetWidth(root.bounds) > 10.0 && CGRectGetWidth(root.bounds) <= 140.0
                && CGRectGetHeight(root.bounds) >= 12.0 && CGRectGetHeight(root.bounds) <= 28.0);
            BOOL isHairline = (root.subviews.count == 0
                && CGRectGetHeight(root.bounds) > 0.1 && CGRectGetHeight(root.bounds) <= 1.5
                && CGRectGetWidth(root.bounds) >= 120.0);
            UIColor *wantBg = nil;
            if (active && dark && (mx - mn) <= 0.12) {
                if (isSmallTagPill && ((a < 0.35 && mx <= 0.40) || (a >= 0.35 && mn >= 0.78))) {
                    wantBg = [UIColor colorWithWhite:1.0 alpha:0.13];
                } else if (isHairline && ((a < 0.35 && mx <= 0.40) || mn >= 0.75)) {
                    wantBg = [UIColor colorWithWhite:1.0 alpha:0.10];
                }
            }
            if (wantBg) {
                if (![curBg isEqual:wantBg]) {
                    objc_setAssociatedObject(root, &kDKInsMsgRowBgKey, baseBg ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(root, &kDKInsMsgAppliedRowBgKey, wantBg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    root.backgroundColor = wantBg;
                }
            } else if (prevBg && (isSmallTagPill || isHairline)) {
                if (stillOursBg) root.backgroundColor = baseBg;
                objc_setAssociatedObject(root, &kDKInsMsgRowBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(root, &kDKInsMsgAppliedRowBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }

    if ([root isKindOfClass:UILabel.class]) {
        UILabel *lbl = (UILabel *)root;
        UIColor *curCol = lbl.textColor;
        UIColor *prevCol = objc_getAssociatedObject(lbl, &kDKInsMsgAppliedTextColKey);
        BOOL stillCol = (prevCol && curCol && [curCol isEqual:prevCol]);
        UIColor *origCol = stillCol ? objc_getAssociatedObject(lbl, &kDKInsMsgSavedTextColKey) : curCol;
        UIColor *wantCol = active ? DKInsMsgMapForegroundColor(origCol, lbl.traitCollection, dark) : nil;
        if (wantCol) {
            if (!curCol || ![curCol isEqual:wantCol]) {
                objc_setAssociatedObject(lbl, &kDKInsMsgSavedTextColKey, origCol, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(lbl, &kDKInsMsgAppliedTextColKey, wantCol, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                gDKInsMsgWritingText = YES;
                lbl.textColor = wantCol;
                gDKInsMsgWritingText = NO;
            }
        } else if (prevCol) {
            if (stillCol && origCol) {
                gDKInsMsgWritingText = YES;
                lbl.textColor = origCol;
                gDKInsMsgWritingText = NO;
            }
            objc_setAssociatedObject(lbl, &kDKInsMsgSavedTextColKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(lbl, &kDKInsMsgAppliedTextColKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        NSAttributedString *curAttr = lbl.attributedText;
        NSAttributedString *prevAttr = objc_getAssociatedObject(lbl, &kDKInsMsgAppliedAttrTextKey);
        BOOL stillAttr = (prevAttr && curAttr && [curAttr isEqualToAttributedString:prevAttr]);
        NSAttributedString *origAttr = stillAttr ? objc_getAssociatedObject(lbl, &kDKInsMsgSavedAttrTextKey) : curAttr;
        NSAttributedString *wantAttr = (active && origAttr.length > 0)
            ? DKInsMsgMapAttributedString(origAttr, lbl.traitCollection, dark, NO) : nil;
        if (wantAttr) {
            if (!curAttr || ![curAttr isEqualToAttributedString:wantAttr]) {
                objc_setAssociatedObject(lbl, &kDKInsMsgSavedAttrTextKey, origAttr, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(lbl, &kDKInsMsgAppliedAttrTextKey, wantAttr, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                gDKInsMsgWritingText = YES;
                lbl.attributedText = wantAttr;
                gDKInsMsgWritingText = NO;
            }
        } else if (prevAttr) {
            if (stillAttr && origAttr && [origAttr.string isEqualToString:(lbl.text ?: @"")]) {
                gDKInsMsgWritingText = YES;
                lbl.attributedText = origAttr;
                gDKInsMsgWritingText = NO;
            }
            objc_setAssociatedObject(lbl, &kDKInsMsgSavedAttrTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(lbl, &kDKInsMsgAppliedAttrTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    if ([cls containsString:@"YYLabel"]) {
        DKInsMsgSyncYYLabelColors(root, active, dark);
        return;
    }

    if (sDKInsMsgAsyncDrawableCls && [root isKindOfClass:sDKInsMsgAsyncDrawableCls]) {
        DKInsMsgSyncAsyncDrawableView(root, active, dark);
        return;
    }

    if ([root isKindOfClass:UIButton.class]) {
        UIButton *btn = (UIButton *)root;
        UIImage *curImg = [btn imageForState:UIControlStateNormal];
        UIImage *prevImg = objc_getAssociatedObject(btn, &kDKInsMsgAppliedIconImgKey);
        BOOL stillImg = (prevImg && curImg == prevImg);
        UIImage *origImg = stillImg ? objc_getAssociatedObject(btn, &kDKInsMsgSavedIconImgKey) : curImg;
        UIImage *wantImg = nil;
        if (active && dark && origImg
            && MAX(origImg.size.width, origImg.size.height) <= 30.0
            && DKInsMsgImageIsMonochromeDarkIcon(origImg)) {
            wantImg = DKInsMsgWhiteMonochromeIcon(origImg);
        }
        if (wantImg) {
            if (curImg != wantImg) {
                objc_setAssociatedObject(btn, &kDKInsMsgSavedIconImgKey, origImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(btn, &kDKInsMsgAppliedIconImgKey, wantImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [btn setImage:wantImg forState:UIControlStateNormal];
            }
        } else if (prevImg) {
            if (stillImg && origImg) [btn setImage:origImg forState:UIControlStateNormal];
            objc_setAssociatedObject(btn, &kDKInsMsgSavedIconImgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(btn, &kDKInsMsgAppliedIconImgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if ([root isKindOfClass:UIImageView.class]) {
        UIImageView *iv = (UIImageView *)root;
        CGSize sz = iv.bounds.size;
        BOOL isAvatarOrThumb = (iv.layer.cornerRadius >= 8.0 || MAX(sz.width, sz.height) > 30.0);
        BOOL managedByBtn = ([iv.superview isKindOfClass:UIButton.class]
                             && [(UIButton *)iv.superview imageForState:UIControlStateNormal] != nil);
        UIImage *curImg = iv.image;
        UIImage *prevImg = objc_getAssociatedObject(iv, &kDKInsMsgAppliedIconImgKey);
        BOOL stillImg = (prevImg && curImg == prevImg);
        UIImage *origImg = stillImg ? objc_getAssociatedObject(iv, &kDKInsMsgSavedIconImgKey) : curImg;
        UIImage *wantImg = nil;
        if (active && dark && !isAvatarOrThumb && !managedByBtn && origImg
            && MAX(origImg.size.width, origImg.size.height) <= 30.0
            && DKInsMsgImageIsMonochromeDarkIcon(origImg)) {
            wantImg = DKInsMsgWhiteMonochromeIcon(origImg);
        }
        if (wantImg) {
            if (curImg != wantImg) {
                objc_setAssociatedObject(iv, &kDKInsMsgSavedIconImgKey, origImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(iv, &kDKInsMsgAppliedIconImgKey, wantImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                iv.image = wantImg;
            }
        } else if (prevImg) {
            if (stillImg && origImg) iv.image = origImg;
            objc_setAssociatedObject(iv, &kDKInsMsgSavedIconImgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(iv, &kDKInsMsgAppliedIconImgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    for (UIView *sub in root.subviews) {
        DKInsMsgSyncSubtreeContentColors(sub, active, dark, depth + 1);
    }
}

// UIKit and the host can insert their own background containers beside
// contentView or under a swipe wrapper. Follow only row-sized surfaces.
static void DKInsMsgCollectRowSurfaces(UIView *root, CGSize size, NSMutableArray<UIView *> *surfaces) {
    for (UIView *view in root.subviews) {
        if ([view isKindOfClass:UIControl.class] || [view isKindOfClass:UILabel.class]
            || CGRectGetWidth(view.bounds) < size.width * 0.90
            || CGRectGetHeight(view.bounds) < size.height - 2.0
            || CGRectGetHeight(view.bounds) > size.height + 2.0) continue;
        if (![surfaces containsObject:view]) [surfaces addObject:view];
        DKInsMsgCollectRowSurfaces(view, size, surfaces);
    }
}

static void DKInsMsgSyncRowBackground(UITableViewCell *cell, BOOL active, BOOL dark, BOOL tableLayout) {
    DKInsSyncNativeSystemThemeWithOptions(cell, active, NO);
    NSNumber *previousMode = objc_getAssociatedObject(cell, &kDKInsMsgRowStyledKey);
    if (!active && !previousMode) return;
    UIView *content = cell.contentView;
    NSMutableArray<UIView *> *surfaces = [NSMutableArray arrayWithObjects:cell, content, nil];
    if (cell.backgroundView) [surfaces addObject:cell.backgroundView];
    if (cell.selectedBackgroundView) [surfaces addObject:cell.selectedBackgroundView];
    SEL ccSel = @selector(contentContainerView);
    if ([cell respondsToSelector:ccSel]) {
        UIView *ccView = ((UIView *(*)(id, SEL))objc_msgSend)(cell, ccSel);
        if ([ccView isKindOfClass:UIView.class] && ![surfaces containsObject:ccView]) {
            [surfaces addObject:ccView];
        }
    }
    if (!CGRectIsEmpty(cell.bounds)) DKInsMsgCollectRowSurfaces(cell, cell.bounds.size, surfaces);

    BOOL insActive = DKInstagramMessagesUIActive();
    BOOL nativeDark = dark && (!insActive || DKInsUsesNativeDarkPalette());
    UIColor *pageBg = DKMessagesEffectivePageBackground(dark);
    UIColor *selectedDarkBg = insActive ? DKInsDarkControlColor() : DKInsRGBColor(0x26262A);
    for (UIView *view in surfaces) {
        UIColor *current = view.backgroundColor;
        UIColor *previous = objc_getAssociatedObject(view, &kDKInsMsgAppliedRowBgKey);
        BOOL stillApplied = previous && [current isEqual:previous];
        id saved = stillApplied ? objc_getAssociatedObject(view, &kDKInsMsgRowBgKey) : current;
        UIColor *native = saved == NSNull.null ? nil : (UIColor *)saved;
        UIColor *target = nil;
        if (active) {
            // Anchor the row to the same opaque palette as its section header,
            // even for transparent cells over a native #161616 backing.
            if (dark && view == cell && (!nativeDark || !insActive)) target = pageBg;
            CGFloat red = 0, green = 0, blue = 0, alpha = 0;
            UIColor *resolved = [native resolvedColorWithTraitCollection:view.traitCollection];
            if ([resolved getRed:&red green:&green blue:&blue alpha:&alpha] && alpha > 0.05) {
                CGFloat lightest = MAX(red, MAX(green, blue));
                CGFloat darkest = MIN(red, MIN(green, blue));
                if (lightest - darkest <= 0.10) {
                    if (!dark && lightest <= 0.22) {
                        BOOL selected = view == cell.selectedBackgroundView;
                        target = [UIColor colorWithWhite:selected ? 0.92 : 1.0 alpha:alpha];
                    } else if (dark && !nativeDark && lightest <= 0.22) {
                        // 仅将抖音原生暗黑底色（#161616，lightest≈0.086）替换为 INS 黑色（#0C0F14），
                        // 保留置顶会话的半透明白色微亮层（rgba(1,1,1,0.0588)）自然叠在 #0C0F14 之上。
                        UIColor *fill = view == cell.selectedBackgroundView ? selectedDarkBg : pageBg;
                        target = [fill colorWithAlphaComponent:alpha];
                    } else if (dark && darkest >= 0.75 && alpha >= 0.50) {
                        UIColor *fill = view == cell.selectedBackgroundView ? selectedDarkBg : pageBg;
                        // 原生置顶灰底（#F8F8F8）在暗色下转为柔和半透明置顶微亮层
                        if (darkest < 0.992 && darkest >= 0.92 && view != cell && view != cell.selectedBackgroundView) {
                            target = [UIColor colorWithWhite:1.0 alpha:0.06];
                        } else {
                            target = [fill colorWithAlphaComponent:alpha];
                        }
                    }
                }
            }
        }
        // 41.5 repaints the empty, row-sized first sibling after display.
        // Let the opaque cell show through even if the host writes #161616
        // again. Keep the translucent pinned-row fill and touch feedback.
        NSNumber *savedAlpha = objc_getAssociatedObject(view, &kDKInsMsgFillAlphaKey);
        BOOL suppressFill = active && dark && !cell.highlighted && !cell.selected
            && view.superview == content && view == content.subviews.firstObject
            && object_getClass(view) == UIView.class && !view.subviews.count
            && target && CGColorGetAlpha(target.CGColor) >= 0.98;
        if (suppressFill) {
            if (!savedAlpha) objc_setAssociatedObject(view, &kDKInsMsgFillAlphaKey, @(view.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (view.alpha != 0.0) view.alpha = 0.0;
        } else if (savedAlpha) {
            if (view.alpha == 0.0) view.alpha = savedAlpha.doubleValue;
            objc_setAssociatedObject(view, &kDKInsMsgFillAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (target) {
            if (![current isEqual:target]) {
                objc_setAssociatedObject(view, &kDKInsMsgRowBgKey, native ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(view, &kDKInsMsgAppliedRowBgKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                view.backgroundColor = target;
            }
        } else if (previous) {
            if (stillApplied) view.backgroundColor = native;
            objc_setAssociatedObject(view, &kDKInsMsgRowBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kDKInsMsgAppliedRowBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    // 滚动仍逐行校正宿主重写的置顶底板。普通会话内容由 cell 自身的布局、绑定、
    // 复用、异步绘制和主题回调更新，无需在 table 的每一帧重复遍历整个文字子树。
    NSInteger mode = active ? ((dark ? 2 : 1) | (insActive ? 4 : 0) | (nativeDark ? 8 : 0)) : 0;
    if (!tableLayout || previousMode.integerValue != mode || ![cell isKindOfClass:%c(AWEIMChatListCommonCell)]) {
        DKInsMsgSyncSubtreeContentColors(content, active, dark, 0);
    }
    if (previousMode.integerValue != mode) {
        objc_setAssociatedObject(cell, &kDKInsMsgRowStyledKey, active ? @(mode) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// 只处理二级页实际拥有的中性底板。复用时以最近一次原生赋色为准。
static void DKMessageSecondarySurfaces(UIView *v, BOOL active, BOOL dark, NSUInteger depth) {
    if (!v || depth > 14 || [v isKindOfClass:UIVisualEffectView.class] || [v isKindOfClass:UIImageView.class]
        || [v isKindOfClass:UILabel.class] || [v isKindOfClass:UIControl.class]
        || [v isKindOfClass:NSClassFromString(@"AWEIMChatListCommonCell")]) return;
    UIColor *applied = objc_getAssociatedObject(v, &kMsgAppliedBackground);
    BOOL owned = applied && [applied isEqual:v.backgroundColor];
    id saved = owned ? objc_getAssociatedObject(v, &kMsgNativeBackground) : v.backgroundColor;
    UIColor *original = saved == NSNull.null ? nil : saved;
    CGFloat r,g,b,a;
    BOOL neutral = [[original resolvedColorWithTraitCollection:v.traitCollection] getRed:&r green:&g blue:&b alpha:&a]
        && a > 0.65 && MAX(r,MAX(g,b))-MIN(r,MIN(g,b)) < 0.14;
    BOOL surface = depth == 0 || [v isKindOfClass:NSClassFromString(@"AWENavigationBar")] || [v isKindOfClass:UITableView.class]
        || [v isKindOfClass:UICollectionView.class] || (neutral && v.layer.cornerRadius < 2 && CGRectGetHeight(v.bounds) > 2);
    if (active && surface) {
        UIColor *color = DKMessagesEffectivePageBackground(dark);
        if (![v.backgroundColor isEqual:color]) {
            objc_setAssociatedObject(v, &kMsgNativeBackground, original ?: NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(v, &kMsgAppliedBackground, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            v.backgroundColor = color;
        }
    } else if (applied) {
        if (owned) v.backgroundColor = original;
        objc_setAssociatedObject(v, &kMsgAppliedBackground, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(v, &kMsgNativeBackground, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if ([v isKindOfClass:UITableView.class]) {
        UITableView *table = (UITableView *)v;
        id old = objc_getAssociatedObject(table, &kMsgSeparator);
        if (active) {
            if (!old) objc_setAssociatedObject(table, &kMsgSeparator, table.separatorColor ?: NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            UIColor *line = [UIColor colorWithWhite:dark ? 1 : 0 alpha:0.12];
            if (![table.separatorColor isEqual:line]) table.separatorColor = line;
        } else if (old) {
            table.separatorColor = old == NSNull.null ? nil : old;
            objc_setAssociatedObject(table, &kMsgSeparator, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    for (UIView *child in v.subviews) DKMessageSecondarySurfaces(child, active, dark, depth + 1);
}

void DKMessageSecondaryRow(UIView *row) {
    if (DKInsIsNativeSystemThemeSyncing() || [row isKindOfClass:NSClassFromString(@"AWEIMChatListCommonCell")]) return;
    BOOL dark = DKInsPageInterfaceStyle(row) == UIUserInterfaceStyleDark;
    BOOL active = DKMessagesThemeActive() || dark;
    DKMessageSecondarySurfaces(row, active, dark, 0);
    DKInsMsgSyncSubtreeContentColors(row, active, dark, 0);
}

static void DKSyncMessageSecondary(UIViewController *vc) {
    UIView *root = vc.viewIfLoaded;
    if (!root || DKInsIsNativeSystemThemeSyncing()) return;
    if (!gMessageSecondary) gMessageSecondary = [NSHashTable weakObjectsHashTable];
    [gMessageSecondary addObject:vc];
    BOOL dark = DKInsPageInterfaceStyle(root) == UIUserInterfaceStyleDark;
    BOOL active = DKMessagesThemeActive() || dark;
    NSNumber *style = @(active ? (dark ? 2 : 1) : 0);
    BOOL changed = ![style isEqual:objc_getAssociatedObject(vc, &kMsgSecondary)];
    objc_setAssociatedObject(vc, &kMsgSecondary, style, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKInsSyncNativeSystemThemeWithOptions(root, active, NO);
    DKMessageSecondarySurfaces(root, active, dark, 0);
    for (UIView *child in root.subviews) DKInsMsgSyncSubtreeContentColors(child, active, dark, 0);
    if (changed) [vc setNeedsStatusBarAppearanceUpdate];
}

BOOL DKMessageSecondaryLightStatus(UIWindow *window) {
    for (UIViewController *vc in gMessageSecondary) {
        if (vc.viewIfLoaded.window != window || vc.presentedViewController) continue;
        BOOL visible = YES;
        for (UIView *v = vc.viewIfLoaded; v; v = v.superview) {
            if (v.hidden || v.alpha <= 0.01) { visible = NO; break; }
        }
        if (!visible || !CGRectIntersectsRect(window.bounds, [vc.viewIfLoaded convertRect:vc.viewIfLoaded.bounds toView:window])) continue;
        UINavigationController *nav = vc.navigationController;
        if (nav && nav.topViewController != vc) continue;
        if (DKInsPageInterfaceStyle(vc.viewIfLoaded) == UIUserInterfaceStyleDark) return YES;
    }
    return NO;
}

void DKInstagramMessagesRefreshAppearance(void) {
    BOOL themeActive = DKMessagesThemeActive();
    if (!themeActive) DKInsMsgSyncAncestorContainerBackgrounds(nil, NO);
    for (UIViewController *page in gMessageSecondary.allObjects) DKSyncMessageSecondary(page);
    for (UIViewController *vc in gDKInsMessageRoots.allObjects) {
        DKInsSyncNativeSystemTheme(vc.viewIfLoaded, themeActive);
        if (themeActive && vc.isViewLoaded) DKInsMsgSyncAncestorContainerBackgrounds(vc.view, YES);
    }
    for (AWENavigationBar *bar in gDKInsMsgNavBars.allObjects) DKInsSyncMessagesNavBar(bar);
    for (AWEIMSkylightListView *list in gDKInsMsgSkylightLists.allObjects) DKInsSyncSkylightList(list);
    for (UICollectionViewCell *cell in gDKInsMsgSkylightCells.allObjects) DKInsSyncSkylightCell(cell);
    for (AWEIMChatTabTableView *table in gDKInsMsgTables.allObjects) DKInsSyncMessagesTable(table);
}

static UITableViewCell *DKInsMsgEnclosingChatCell(UIView *view) {
    Class chatCellCls = NSClassFromString(@"AWEIMChatListCommonCell");
    if (!chatCellCls) return nil;
    for (UIView *cur = view.superview; cur && ![cur isKindOfClass:UITableView.class]; cur = cur.superview) {
        if ([cur isKindOfClass:chatCellCls]) return (UITableViewCell *)cur;
    }
    return nil;
}

%group DKInsMsgCellHooks
%hook AWEIMChatListCommonCell

- (void)prepareForReuse {
    DKInsMsgSyncRowBackground(self, NO, NO);
    %orig;
}

- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    %orig;
    if (!highlighted && (DKMessagesThemeActive() || objc_getAssociatedObject(self, &kDKInsMsgRowStyledKey))) {
        DKInsMsgSyncRowBackground(self, DKMessagesThemeActive(), DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
    }
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    %orig;
    if (!selected && (DKMessagesThemeActive() || objc_getAssociatedObject(self, &kDKInsMsgRowStyledKey))) {
        DKInsMsgSyncRowBackground(self, DKMessagesThemeActive(), DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
    }
}

- (void)layoutSubviews {
    %orig;
    if (DKMessagesThemeActive() || objc_getAssociatedObject(self, &kDKInsMsgRowStyledKey)) {
        DKInsMsgSyncRowBackground(self, DKMessagesThemeActive(), DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
    }
}

%end
%end

%group DKInsMsgCellColorHooks
%hook AWEIMChatListCommonCell

- (id)chatBackgroundColor {
    UIColor *orig = %orig;
    if (!orig || !DKMessagesThemeActive()) return orig;
    BOOL insActive = DKInstagramMessagesUIActive();
    BOOL dark = DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark;
    if (insActive && dark && DKInsUsesNativeDarkPalette()) return orig;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    UIColor *resolved = [orig resolvedColorWithTraitCollection:self.traitCollection];
    if ([resolved getRed:&r green:&g blue:&b alpha:&a] && a > 0.50) {
        CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
        if (mx - mn <= 0.10) {
            UIColor *pageBg = DKMessagesEffectivePageBackground(dark);
            if (dark && (mx <= 0.22 || mn >= 0.78)) return [pageBg colorWithAlphaComponent:a];
            if (!dark && mx <= 0.22) return [UIColor colorWithWhite:1.0 alpha:a];
        }
    }
    return orig;
}

%end
%end

%group DKInsMsgCellSetupHooks
%hook AWEIMChatListCommonCell
- (void)setupChatBackgroundColorOf:(id)holder {
    %orig;
    if (DKMessagesThemeActive() || objc_getAssociatedObject(self, &kDKInsMsgRowStyledKey)) {
        DKInsMsgSyncRowBackground(self, DKMessagesThemeActive(), DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
    }
}

%end
%end

%group DKInsMsgCellRenderHooks
%hook AWEIMChatListCommonCell
- (void)renderWithHolder:(id)holder {
    %orig;
    if (DKMessagesThemeActive() || objc_getAssociatedObject(self, &kDKInsMsgRowStyledKey)) {
        DKInsMsgSyncRowBackground(self, DKMessagesThemeActive(), DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
    }
}

%end
%end

%group DKInsMsgCellThemeHooks
%hook AWEIMChatListCommonCell
- (void)onThemeDidChanged {
    %orig;
    if (DKMessagesThemeActive() || objc_getAssociatedObject(self, &kDKInsMsgRowStyledKey)) {
        DKInsMsgSyncRowBackground(self, DKMessagesThemeActive(), DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
    }
}

%end
%end

@interface DKInsMsgAsyncDrawableHookTarget : UIView
- (void)setDrawTask:(id)task;
- (void)refreshContent;
@end

%group DKInsMsgAsyncLayerHooks
%hook CALayer
- (void)setContents:(id)contents {
    if (!gDKInsMsgWritingContents && sDKInsMsgAsyncDrawableCls) {
        id del = self.delegate;
        if (del && [del isKindOfClass:sDKInsMsgAsyncDrawableCls]) {
            UIView *view = (UIView *)del;
            id applied = objc_getAssociatedObject(view, &kDKInsMsgAppliedAsyncContentsKey);
            id saved = objc_getAssociatedObject(view, &kDKInsMsgSavedAsyncContentsKey);
            if (applied && contents == applied && saved) contents = saved;
            if (contents && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID() && DKMessagesThemeActive()) {
                UITableViewCell *cell = DKInsMsgEnclosingChatCell(view);
                if (cell) {
                    BOOL dark = DKInsPageInterfaceStyle(cell) == UIUserInterfaceStyleDark;
                    BOOL insActive = DKInstagramMessagesUIActive();
                    NSInteger mode = (dark ? 2 : 1) | (insActive ? 4 : 0);
                    NSNumber *previous = objc_getAssociatedObject(view, &kDKInsMsgAppliedAsyncModeKey);
                    if (applied && contents == saved && previous.integerValue == mode) {
                        %orig(applied);
                        return;
                    }
                    CGImageRef mapped = DKInsMsgCreateMappedAsyncCGImage((__bridge CGImageRef)contents, dark, insActive);
                    id targetObj = mapped ? (__bridge_transfer id)mapped : contents;
                    objc_setAssociatedObject(view, &kDKInsMsgSavedAsyncContentsKey, contents, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(view, &kDKInsMsgAppliedAsyncContentsKey, targetObj, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(view, &kDKInsMsgAppliedAsyncModeKey, @(mode), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    %orig(targetObj);
                    return;
                }
            }
            if (saved || applied) {
                objc_setAssociatedObject(view, &kDKInsMsgSavedAsyncContentsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(view, &kDKInsMsgAppliedAsyncContentsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(view, &kDKInsMsgAppliedAsyncModeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
    %orig(contents);
}
%end
%end

%group DKInsMsgAsyncDrawableHooks
%hook DKInsMsgAsyncDrawableHookTarget
- (void)setDrawTask:(id)task {
    %orig;
    UIView *v = (UIView *)self;
    if (DKMessagesThemeActive()) {
        UITableViewCell *cell = DKInsMsgEnclosingChatCell(v);
        if (cell) DKInsMsgSyncAsyncDrawableView(v, YES, DKInsPageInterfaceStyle(cell) == UIUserInterfaceStyleDark);
    }
}
- (void)refreshContent {
    %orig;
    UIView *v = (UIView *)self;
    if (DKMessagesThemeActive()) {
        UITableViewCell *cell = DKInsMsgEnclosingChatCell(v);
        if (cell) DKInsMsgSyncAsyncDrawableView(v, YES, DKInsPageInterfaceStyle(cell) == UIUserInterfaceStyleDark);
    }
}
- (void)didMoveToSuperview {
    %orig;
    UIView *v = (UIView *)self;
    if (v.superview && DKMessagesThemeActive()) {
        UITableViewCell *cell = DKInsMsgEnclosingChatCell(v);
        if (cell) DKInsMsgSyncAsyncDrawableView(v, YES, DKInsPageInterfaceStyle(cell) == UIUserInterfaceStyleDark);
    }
}
- (void)didMoveToWindow {
    %orig;
    UIView *v = (UIView *)self;
    if (v.window && DKMessagesThemeActive()) {
        UITableViewCell *cell = DKInsMsgEnclosingChatCell(v);
        if (cell) DKInsMsgSyncAsyncDrawableView(v, YES, DKInsPageInterfaceStyle(cell) == UIUserInterfaceStyleDark);
    }
}
- (void)layoutSubviews {
    %orig;
    UIView *v = (UIView *)self;
    if (DKMessagesThemeActive()) {
        UITableViewCell *cell = DKInsMsgEnclosingChatCell(v);
        if (cell) DKInsMsgSyncAsyncDrawableView(v, YES, DKInsPageInterfaceStyle(cell) == UIUserInterfaceStyleDark);
    }
}
%end
%end

@interface DKInsMsgYYLabelHookTarget : UIView
- (void)setTextLayout:(id)layout;
- (void)setAttributedText:(NSAttributedString *)attr;
- (void)setTextColor:(UIColor *)color;
@end

%group DKInsMsgYYLabelHooks
%hook DKInsMsgYYLabelHookTarget
- (void)setTextLayout:(id)layout {
    %orig;
    if (!gDKInsMsgWritingText && layout && DKMessagesThemeActive() && DKInsMsgEnclosingChatCell(self)) {
        DKInsMsgSyncYYLabelColors(self, YES, DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
    }
}
- (void)setAttributedText:(NSAttributedString *)attr {
    %orig;
    if (!gDKInsMsgWritingText && attr.length > 0 && DKMessagesThemeActive() && DKInsMsgEnclosingChatCell(self)) {
        DKInsMsgSyncYYLabelColors(self, YES, DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
    }
}
- (void)setTextColor:(UIColor *)color {
    %orig;
    if (!gDKInsMsgWritingText && color && DKMessagesThemeActive() && DKInsMsgEnclosingChatCell(self)) {
        DKInsMsgSyncYYLabelColors(self, YES, DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
    }
}
%end
%end

// The list controller sets its own table backing during theme reloads,
// after the tab skeleton has already received the Instagram palette.
%group DKInsMsgListBackground
%hook AWEIMChatListViewController
- (void)__setupTableViewBackgroundColor:(id)color {
    if (DKMessagesThemeActive() && [color isKindOfClass:UIColor.class]) {
        color = DKMessagesEffectivePageBackground(DKInsPageInterfaceStyle(self.viewIfLoaded) == UIUserInterfaceStyleDark);
    }
    %orig(color);
}
%end
%end

%group DKInsMsgListDisplay
%hook AWEIMChatListViewController
- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path {
    %orig;
    if (table == self.tableView && DKMessagesThemeActive()) {
        DKInsMsgSyncRowBackground(cell, YES, DKInsPageInterfaceStyle(table) == UIUserInterfaceStyleDark);
    }
}
%end
%end

%group DKInsMsgRootVCHooks
%hook AWEIMMessageTabRootViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (!gDKInsMessageRoots) gDKInsMessageRoots = [NSHashTable weakObjectsHashTable];
    [gDKInsMessageRoots addObject:self];
    BOOL themeActive = DKMessagesThemeActive();
    DKInsSyncNativeSystemTheme(self.viewIfLoaded, themeActive);
    if (themeActive && self.isViewLoaded) DKInsMsgSyncAncestorContainerBackgrounds(self.view, YES);
}

- (void)viewDidLayoutSubviews {
    %orig;
    if (DKMessagesThemeActive() && self.isViewLoaded) {
        DKInsMsgSyncAncestorContainerBackgrounds(self.view, YES);
    }
}

- (void)awe_themeReload {
    %orig;
    if (DKInsIsNativeSystemThemeSyncing() || !self.viewIfLoaded.window || !DKMessagesThemeActive()) return;
    static BOOL sDKInsMsgThemePending = NO;
    if (sDKInsMsgThemePending) return;
    sDKInsMsgThemePending = YES;
    __weak AWEIMMessageTabRootViewController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        sDKInsMsgThemePending = NO;
        if (!DKMessagesThemeActive()) return;
        [UIView performWithoutAnimation:^{
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            DKInstagramMessagesRefreshAppearance();
            [weakSelf setNeedsStatusBarAppearanceUpdate];
            if (DKInstagramStyleEnabled()) DKInstagramDockRefresh();
            [CATransaction commit];
        }];
    });
}


- (UIStatusBarStyle)preferredStatusBarStyle {
    if (!DKMessagesThemeActive()) return %orig;
    BOOL dark = DKInsPageInterfaceStyle(self.viewIfLoaded) == UIUserInterfaceStyleDark;
    return dark ? UIStatusBarStyleLightContent : UIStatusBarStyleDarkContent;
}

%end
%end

@interface DKSecondaryFoldPage : UIViewController @end
@interface DKSecondaryNoticePage : UIViewController @end
@interface DKSecondaryFansInteractPage : UIViewController @end
@interface DKSecondaryInteractTabPage : UIViewController @end
%group DKSecondaryFold
%hook DKSecondaryFoldPage
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKSyncMessageSecondary(self);
}
- (UIStatusBarStyle)preferredStatusBarStyle {
    if (DKInsPageInterfaceStyle(((UIViewController *)self).viewIfLoaded) == UIUserInterfaceStyleDark) return UIStatusBarStyleLightContent;
    return DKMessagesThemeActive() ? UIStatusBarStyleDarkContent : %orig;
}
%end
%end
%group DKSecondaryNotice
%hook DKSecondaryNoticePage
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKSyncMessageSecondary(self);
}
- (void)viewDidLayoutSubviews {
    %orig;
    DKSyncMessageSecondary(self);
}
- (UIStatusBarStyle)preferredStatusBarStyle {
    if (DKInsPageInterfaceStyle(((UIViewController *)self).viewIfLoaded) == UIUserInterfaceStyleDark) return UIStatusBarStyleLightContent;
    return DKMessagesThemeActive() ? UIStatusBarStyleDarkContent : %orig;
}
%end
%end
%group DKSecondaryFansInteract
%hook DKSecondaryFansInteractPage
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKSyncMessageSecondary((UIViewController *)self);
}
- (void)viewDidLayoutSubviews {
    %orig;
    DKSyncMessageSecondary((UIViewController *)self);
}
- (UIStatusBarStyle)preferredStatusBarStyle {
    if (DKInsPageInterfaceStyle(((UIViewController *)self).viewIfLoaded) == UIUserInterfaceStyleDark) return UIStatusBarStyleLightContent;
    return DKMessagesThemeActive() ? UIStatusBarStyleDarkContent : %orig;
}
%end
%end
%group DKSecondaryInteractTab
%hook DKSecondaryInteractTabPage
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKSyncMessageSecondary((UIViewController *)self);
}
- (void)viewDidLayoutSubviews {
    %orig;
    DKSyncMessageSecondary((UIViewController *)self);
}
%end
%end

%ctor {
    %init;
    Class fold = NSClassFromString(@"AWEIMFoldBoxViewController");
    if ([fold isSubclassOfClass:UIViewController.class]) {
        %init(DKSecondaryFold, DKSecondaryFoldPage=fold);
    }
    Class notice = NSClassFromString(@"AWENotificationContainerViewController");
    if ([notice isSubclassOfClass:UIViewController.class]) {
        %init(DKSecondaryNotice, DKSecondaryNoticePage=notice);
    }
    Class fansInteract = NSClassFromString(@"AWEIMFansAndInteractMergeViewController");
    if ([fansInteract isSubclassOfClass:UIViewController.class]) {
        %init(DKSecondaryFansInteract, DKSecondaryFansInteractPage=fansInteract);
    }
    Class interactTab = NSClassFromString(@"InteractionNoticeTabListContainerViewController");
    if ([interactTab isSubclassOfClass:UIViewController.class]) {
        %init(DKSecondaryInteractTab, DKSecondaryInteractTabPage=interactTab);
    }
    if (NSClassFromString(@"AWEIMChatTabTableView")) {
        %init(DKInsMsgTableHooks);
    }
    if (NSClassFromString(@"AWEIMSkylightViewComponent")) {
        %init(DKInsMsgSkylightViewCompHooks);
    }
    if (NSClassFromString(@"AWEIMSkylightListView")) {
        %init(DKInsMsgSkylightListHooks);
    }
    if (NSClassFromString(@"AWEIMSkylightCommonCell")) {
        %init(DKInsMsgSkylightHooks);
    }
    Class listClass = NSClassFromString(@"AWEIMChatListViewController");
    if ([listClass instancesRespondToSelector:NSSelectorFromString(@"__setupTableViewBackgroundColor:")]) {
        %init(DKInsMsgListBackground);
    }
    if ([listClass instancesRespondToSelector:@selector(tableView)]
        && [listClass instancesRespondToSelector:@selector(tableView:willDisplayCell:forRowAtIndexPath:)]) {
        %init(DKInsMsgListDisplay);
    }
    Class chatCellCls = NSClassFromString(@"AWEIMChatListCommonCell");
    if (chatCellCls) {
        %init(DKInsMsgCellHooks);
        if ([chatCellCls instancesRespondToSelector:NSSelectorFromString(@"chatBackgroundColor")]) {
            %init(DKInsMsgCellColorHooks);
        }
        if ([chatCellCls instancesRespondToSelector:NSSelectorFromString(@"setupChatBackgroundColorOf:")]) {
            %init(DKInsMsgCellSetupHooks);
        }
        if ([chatCellCls instancesRespondToSelector:NSSelectorFromString(@"renderWithHolder:")]) {
            %init(DKInsMsgCellRenderHooks);
        }
        if ([chatCellCls instancesRespondToSelector:NSSelectorFromString(@"onThemeDidChanged")]) {
            %init(DKInsMsgCellThemeHooks);
        }
    }
    if (NSClassFromString(@"AWEIMMessageTabRootViewController")) {
        %init(DKInsMsgRootVCHooks);
    }
    Class msgYYCls = NSClassFromString(@"YYLabel");
    if (msgYYCls
        && [msgYYCls instancesRespondToSelector:NSSelectorFromString(@"setTextLayout:")]
        && [msgYYCls instancesRespondToSelector:NSSelectorFromString(@"setAttributedText:")]) {
        %init(DKInsMsgYYLabelHooks, DKInsMsgYYLabelHookTarget = msgYYCls);
    }
    sDKInsMsgAsyncDrawableCls = NSClassFromString(@"IESIMAsyncDrawableView");
    if (sDKInsMsgAsyncDrawableCls) {
        %init(DKInsMsgAsyncLayerHooks);
        %init(DKInsMsgAsyncDrawableHooks, DKInsMsgAsyncDrawableHookTarget = sDKInsMsgAsyncDrawableCls);
    }
    [NSNotificationCenter.defaultCenter addObserverForName:DKInstagramSelfNoteDidChangeNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *n) {
        if (DKInstagramMessagesUIActive()) DKInstagramMessagesRefresh();
    }];
}
