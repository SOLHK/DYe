//
//  DKInstagramMessagesHooks.xm
//  DYKiller / Dye
//
//  Instagram Direct 风格消息页（第三栏，1:1 复刻 Instagram Direct）：
//   - 顶部纯色自适应导航栏（居中用户名 + 极细下拉矢量箭头 + 右侧极简新建消息矢量按钮）；
//   - 紧接导航栏下方的全宽圆角搜索胶囊（灰阶矢量放大镜 +「搜索」，点击直达原生搜索），位于 Skylight 便签头像行之上；
//   - Skylight 头像行：仅在本人首格（AWEIMSkylightBizViewModel）上方挂载「痴迷于...」思考便签气泡、文案改为「你的便签」并隐藏绿色加号角标，同时隐藏「状态设置」齿轮格；
//   - 聊天列表分段头：「消息」（左加粗）+「陌生消息」（右浅灰），移除单元格分隔线并适配深/浅外观；
//   - 严格限定仅在开启 Instagram风 + 消息页子开关时生效，关闭后即时无损还原所有原生节点与 inset。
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

#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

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
static char kDKInsMsgAddedInsetKey;
static char kDKInsMsgShiftedSkylightKey;

static NSHashTable<AWENavigationBar *> *gDKInsMsgNavBars = nil;
static NSHashTable<AWEIMChatTabTableView *> *gDKInsMsgTables = nil;
static NSHashTable<AWEIMSkylightListView *> *gDKInsMsgSkylightLists = nil;
static NSHashTable<UICollectionViewCell *> *gDKInsMsgSkylightCells = nil;
static NSHashTable<UIScrollView *> *gDKInsMsgInsetScrolls = nil;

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
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
        NSString *cls = NSStringFromClass(cur.class);
        if ([cls containsString:@"AWEIMMessageTab"]) return YES;
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
    }
    return NO;
}

static void DKInsMsgTriggerNativeComposeInNavBar(AWENavigationBar *bar) {
    if (!bar) return;
    UIControl *bestCtrl = nil;
    UIView *bestTapView = nil;
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:bar];
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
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
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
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

#pragma mark - 顶部 Inset 与 Skylight 位置协调

static void DKInsMsgSetScrollExtraTopInset(UIScrollView *sv, BOOL apply) {
    if (!sv) return;
    if (!gDKInsMsgInsetScrolls) gDKInsMsgInsetScrolls = [NSHashTable weakObjectsHashTable];
    [gDKInsMsgInsetScrolls addObject:sv];

    NSNumber *applied = objc_getAssociatedObject(sv, &kDKInsMsgAddedInsetKey);
    CGFloat curAdded = applied ? applied.doubleValue : 0.0;
    CGFloat target = apply ? kDKInsMsgSearchStripHeight : 0.0;
    CGFloat delta = target - curAdded;
    if (fabs(delta) < 0.5) return;

    UIEdgeInsets inset = sv.contentInset;
    BOOL atTop = (sv.contentOffset.y <= -inset.top + 4.0);
    inset.top += delta;
    sv.contentInset = inset;
    UIEdgeInsets ind = sv.scrollIndicatorInsets;
    ind.top += delta;
    sv.scrollIndicatorInsets = ind;
    if (atTop) {
        sv.contentOffset = CGPointMake(sv.contentOffset.x, -inset.top);
    }
    objc_setAssociatedObject(sv, &kDKInsMsgAddedInsetKey,
                             apply ? @(target) : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static UIScrollView *DKInsMsgEnclosingScrollViewFor(UIView *view) {
    UIView *cur = view.superview;
    for (int depth = 0; cur && depth < 6; depth++, cur = cur.superview) {
        if ([cur isKindOfClass:UIScrollView.class]) {
            return (UIScrollView *)cur;
        }
    }
    return nil;
}

static UICollectionView *DKInsMsgSkylightCollectionView(AWEIMSkylightListView *list) {
    if (!list) return nil;
    id iface = [list respondsToSelector:@selector(skylightInterface)] ? list.skylightInterface : nil;
    if (iface && [iface respondsToSelector:@selector(collectionView)]) {
        UICollectionView *cv = [(AWEIMSkylightViewComponent *)iface collectionView];
        if ([cv isKindOfClass:UICollectionView.class]) return cv;
    }
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:list];
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
        if ([cur isKindOfClass:UICollectionView.class]) return (UICollectionView *)cur;
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
    }
    return nil;
}

#pragma mark - Skylight 本人便签气泡、文案与绿色角标同步

static BOOL DKInsMsgCellHasSelfLabelText(UIView *root) {
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:root];
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
        if ([cur isKindOfClass:DKInstagramNoteBubbleView.class]) continue;
        if ([cur isKindOfClass:UILabel.class]) {
            NSString *t = ((UILabel *)cur).text ?: @"";
            if ([t containsString:@"限时日常"] || [t isEqualToString:@"你的便签"] || [t containsString:@"发日常"]) {
                return YES;
            }
        }
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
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
                while (q.count > 0) {
                    UIView *cur = q.firstObject;
                    [q removeObjectAtIndex:0];
                    if ([cur isKindOfClass:UILabel.class] && [((UILabel *)cur).text containsString:@"状态"]) {
                        return NO;
                    }
                    if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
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
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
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
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
    }
}

static void DKInsMsgSyncSkylightCellDarkSurfaces(UICollectionViewCell *cell) {
    if (!cell || !DKInstagramMessagesUIActive()) return;
    BOOL dark = DKInsPageInterfaceStyle(cell) == UIUserInterfaceStyleDark;
    if (!dark || DKInsUsesNativeDarkPalette()) return;
    UIColor *insBg = DKInsPageBackground(YES);
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:cell.contentView];
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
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
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
    }
}

static void DKInsMsgPresentNoteForCell(UICollectionViewCell *cell) {
    if (!cell || !cell.window) return;
    UIImage *av = nil;
    CGFloat bestArea = 0.0;
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:cell.contentView];
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
        if ([cur isKindOfClass:DKInstagramNoteBubbleView.class]) continue;
        if ([cur isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)cur;
            CGFloat area = CGRectGetWidth(iv.bounds) * CGRectGetHeight(iv.bounds);
            if (iv.image && iv.image.size.width > 16.0 && area > bestArea) {
                bestArea = area;
                av = iv.image;
            }
        }
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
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
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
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
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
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

static void DKInsSyncMessagesNavBar(AWENavigationBar *bar) {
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
        if (savedBg) {
            bar.backgroundColor = [savedBg isKindOfClass:UIColor.class] ? (UIColor *)savedBg : nil;
            objc_setAssociatedObject(bar, &kDKInsMsgSavedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        for (UIView *sub in bar.subviews) {
            NSNumber *saved = objc_getAssociatedObject(sub, &kDKInsMsgSavedHiddenKey);
            if (saved) {
                sub.alpha = saved.doubleValue;
                objc_setAssociatedObject(sub, &kDKInsMsgSavedHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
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
    UIColor *targetBg = DKInsPageBackground(dark);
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
    UIScrollView *hostScroll = DKInsMsgEnclosingScrollViewFor(list);

    if (active) {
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
        if (hostScroll) {
            // 如果之前误给子表加了 inset 且 hostScroll 是更外层容器，先卸掉子表 inset 避免双倍留白
            for (AWEIMChatTabTableView *tbl in gDKInsMsgTables.allObjects) {
                if (tbl != hostScroll && [tbl isDescendantOfView:hostScroll]) {
                    DKInsMsgSetScrollExtraTopInset(tbl, NO);
                }
            }
            DKInsMsgSetScrollExtraTopInset(hostScroll, YES);
            if ([objc_getAssociatedObject(list, &kDKInsMsgShiftedSkylightKey) boolValue]) {
                list.transform = CGAffineTransformIdentity;
                objc_setAssociatedObject(list, &kDKInsMsgShiftedSkylightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        } else {
            // Skylight 为静态同级视图：下移 50pt 给上方搜索胶囊腾出空间
            list.transform = CGAffineTransformMakeTranslation(0.0, kDKInsMsgSearchStripHeight);
            objc_setAssociatedObject(list, &kDKInsMsgShiftedSkylightKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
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
        if ([objc_getAssociatedObject(list, &kDKInsMsgShiftedSkylightKey) boolValue]) {
            list.transform = CGAffineTransformIdentity;
            objc_setAssociatedObject(list, &kDKInsMsgShiftedSkylightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (hostScroll) {
            DKInsMsgSetScrollExtraTopInset(hostScroll, NO);
        }
        for (UICollectionViewCell *cell in cv.visibleCells) {
            DKInsMsgRestoreCellDecorations(cell);
        }
    }
}

static void DKInsMsgSyncRowBackground(UITableViewCell *cell, BOOL active, BOOL dark);

static void DKInsSyncMessagesTable(AWEIMChatTabTableView *table) {
    if (!table) return;
    if (!gDKInsMsgTables) gDKInsMsgTables = [NSHashTable weakObjectsHashTable];
    [gDKInsMsgTables addObject:table];

    BOOL active = DKInstagramMessagesUIActive();
    DKInsMessagesSectionHeaderView *hdr = objc_getAssociatedObject(table, &kDKInsMsgSectionHeaderKey);
    BOOL dark = active && DKInsPageInterfaceStyle(table) == UIUserInterfaceStyleDark;

    if (active) {
        if (!objc_getAssociatedObject(table, &kDKInsMsgTableSavedBgKey)) {
            objc_setAssociatedObject(table, &kDKInsMsgTableSavedBgKey,
                                     table.backgroundColor ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIColor *background = DKInsPageBackground(dark);
        if (![table.backgroundColor isEqual:background]) table.backgroundColor = background;
        DKInsMsgSyncAncestorContainerBackgrounds(table.backgroundView ?: table.superview, YES);
        table.separatorStyle = UITableViewCellSeparatorStyleNone;

        // 仅当外层没有已经应用 50pt inset 的滚动容器时，才对 table 自身补足顶部搜索条间距
        BOOL ancestorHasInset = NO;
        for (UIView *cur = table.superview; cur; cur = cur.superview) {
            if ([cur isKindOfClass:UIScrollView.class] && objc_getAssociatedObject(cur, &kDKInsMsgAddedInsetKey)) {
                ancestorHasInset = YES;
                break;
            }
        }
        DKInsMsgSetScrollExtraTopInset(table, !ancestorHasInset);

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
        DKInsMsgSetScrollExtraTopInset(table, NO);
        if (hdr) {
            if (table.tableHeaderView == hdr) {
                table.tableHeaderView = nil;
            } else {
                [hdr removeFromSuperview];
            }
            objc_setAssociatedObject(table, &kDKInsMsgSectionHeaderKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id savedBg = objc_getAssociatedObject(table, &kDKInsMsgTableSavedBgKey);
        if (savedBg) {
            table.backgroundColor = [savedBg isKindOfClass:UIColor.class] ? (UIColor *)savedBg : nil;
            objc_setAssociatedObject(table, &kDKInsMsgTableSavedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    for (UITableViewCell *cell in table.visibleCells) DKInsMsgSyncRowBackground(cell, active, dark);
}

static NSHashTable<UIViewController *> *gDKInsMessageRoots;

void DKInstagramMessagesRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramMessagesRefresh(); });
        return;
    }
    BOOL active = DKInstagramMessagesUIActive();
    for (UIViewController *vc in gDKInsMessageRoots.allObjects) {
        DKInsSyncNativeSystemTheme(vc.viewIfLoaded, active);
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
    if (!DKInstagramMessagesUIActive()) {
        DKInsMsgSyncAncestorContainerBackgrounds(nil, NO);
        for (UIScrollView *sv in gDKInsMsgInsetScrolls.allObjects) {
            DKInsMsgSetScrollExtraTopInset(sv, NO);
        }
    }
    for (UICollectionViewCell *cell in gDKInsMsgSkylightCells.allObjects) {
        DKInsSyncSkylightCell(cell);
    }
}

#pragma mark - Hooks（严格在 DKInstagramMessagesUIActive() 为 YES 时改造，原生模式零侵入）

%hook AWENavigationBar

- (void)layoutSubviews {
    %orig;
    if (DKInstagramMessagesUIActive() || objc_getAssociatedObject(self, &kDKInsMsgNavOverlayKey)) {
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
    %orig;
    if (DKInstagramMessagesUIActive() || objc_getAssociatedObject(self, &kDKInsMsgSectionHeaderKey)) {
        DKInsSyncMessagesTable(self);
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

static void DKInsMsgSyncRowBackground(UITableViewCell *cell, BOOL active, BOOL dark) {
    DKInsSyncNativeSystemThemeWithOptions(cell, active, NO);
    if (!active && !objc_getAssociatedObject(cell, &kDKInsMsgRowStyledKey)) return;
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

    BOOL nativeDark = dark && DKInsUsesNativeDarkPalette();
    BOOL styled = NO;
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
            if (dark && !nativeDark && view == cell) target = DKInsPageBackground(YES);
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
                        UIColor *fill = view == cell.selectedBackgroundView ? DKInsDarkControlColor() : DKInsPageBackground(YES);
                        target = [fill colorWithAlphaComponent:alpha];
                    } else if (dark && darkest >= 0.75 && alpha >= 0.50) {
                        target = nativeDark ? [UIColor colorWithWhite:0.13 alpha:alpha]
                                            : [DKInsPageBackground(YES) colorWithAlphaComponent:alpha];
                    }
                }
            }
        }
        if (target) {
            styled = YES;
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
    objc_setAssociatedObject(cell, &kDKInsMsgRowStyledKey, styled ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void DKInstagramMessagesRefreshAppearance(void) {
    BOOL active = DKInstagramMessagesUIActive();
    if (!active) DKInsMsgSyncAncestorContainerBackgrounds(nil, NO);
    for (UIViewController *vc in gDKInsMessageRoots.allObjects) {
        DKInsSyncNativeSystemTheme(vc.viewIfLoaded, active);
        if (active && vc.isViewLoaded) DKInsMsgSyncAncestorContainerBackgrounds(vc.view, YES);
    }
    for (AWENavigationBar *bar in gDKInsMsgNavBars.allObjects) DKInsSyncMessagesNavBar(bar);
    for (AWEIMSkylightListView *list in gDKInsMsgSkylightLists.allObjects) DKInsSyncSkylightList(list);
    for (UICollectionViewCell *cell in gDKInsMsgSkylightCells.allObjects) DKInsSyncSkylightCell(cell);
    for (AWEIMChatTabTableView *table in gDKInsMsgTables.allObjects) DKInsSyncMessagesTable(table);
}

%group DKInsMsgCellHooks
%hook AWEIMChatListCommonCell

- (void)prepareForReuse {
    DKInsMsgSyncRowBackground(self, NO, NO);
    %orig;
}

- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    %orig;
    if (!highlighted && (DKInstagramMessagesUIActive() || objc_getAssociatedObject(self, &kDKInsMsgRowStyledKey))) {
        DKInsMsgSyncRowBackground(self, DKInstagramMessagesUIActive(), DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
    }
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    %orig;
    if (!selected && (DKInstagramMessagesUIActive() || objc_getAssociatedObject(self, &kDKInsMsgRowStyledKey))) {
        DKInsMsgSyncRowBackground(self, DKInstagramMessagesUIActive(), DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
    }
}

- (void)layoutSubviews {
    %orig;
    DKInsMsgSyncRowBackground(self, DKInstagramMessagesUIActive(), DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
}

%end
%end

%group DKInsMsgCellColorHooks
%hook AWEIMChatListCommonCell

- (id)chatBackgroundColor {
    UIColor *orig = %orig;
    if (!orig || !DKInstagramMessagesUIActive()) return orig;
    BOOL dark = DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark;
    if (dark && DKInsUsesNativeDarkPalette()) return orig;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    UIColor *resolved = [orig resolvedColorWithTraitCollection:self.traitCollection];
    if ([resolved getRed:&r green:&g blue:&b alpha:&a] && a > 0.50) {
        CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
        if (mx - mn <= 0.10) {
            if (dark && mx <= 0.22) return [DKInsPageBackground(YES) colorWithAlphaComponent:a];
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
    if (DKInstagramMessagesUIActive() || objc_getAssociatedObject(self, &kDKInsMsgRowStyledKey)) {
        DKInsMsgSyncRowBackground(self, DKInstagramMessagesUIActive(), DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
    }
}

%end
%end

%group DKInsMsgCellRenderHooks
%hook AWEIMChatListCommonCell
- (void)renderWithHolder:(id)holder {
    %orig;
    if (DKInstagramMessagesUIActive() || objc_getAssociatedObject(self, &kDKInsMsgRowStyledKey)) {
        DKInsMsgSyncRowBackground(self, DKInstagramMessagesUIActive(), DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
    }
}

%end
%end

%group DKInsMsgCellThemeHooks
%hook AWEIMChatListCommonCell
- (void)onThemeDidChanged {
    %orig;
    if (DKInstagramMessagesUIActive() || objc_getAssociatedObject(self, &kDKInsMsgRowStyledKey)) {
        DKInsMsgSyncRowBackground(self, DKInstagramMessagesUIActive(), DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
    }
}

%end
%end

// The list controller sets its own table backing during theme reloads,
// after the tab skeleton has already received the Instagram palette.
%group DKInsMsgListBackground
%hook AWEIMChatListViewController
- (void)__setupTableViewBackgroundColor:(id)color {
    if (DKInstagramMessagesUIActive() && [color isKindOfClass:UIColor.class]) {
        color = DKInsPageBackground(DKInsPageInterfaceStyle(self.viewIfLoaded) == UIUserInterfaceStyleDark);
    }
    %orig(color);
}
%end
%end

%group DKInsMsgListDisplay
%hook AWEIMChatListViewController
- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path {
    %orig;
    if (table == self.tableView && DKInstagramMessagesUIActive()) {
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
    BOOL active = DKInstagramMessagesUIActive();
    DKInsSyncNativeSystemTheme(self.viewIfLoaded, active);
    if (active && self.isViewLoaded) DKInsMsgSyncAncestorContainerBackgrounds(self.view, YES);
}

- (void)viewDidLayoutSubviews {
    %orig;
    if (DKInstagramMessagesUIActive() && self.isViewLoaded) {
        DKInsMsgSyncAncestorContainerBackgrounds(self.view, YES);
    }
}

- (void)awe_themeReload {
    %orig;
    if (DKInsIsNativeSystemThemeSyncing() || !self.viewIfLoaded.window || !DKInstagramMessagesUIActive()) return;
    static BOOL sDKInsMsgThemePending = NO;
    if (sDKInsMsgThemePending) return;
    sDKInsMsgThemePending = YES;
    __weak AWEIMMessageTabRootViewController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        sDKInsMsgThemePending = NO;
        if (!DKInstagramMessagesUIActive()) return;
        [UIView performWithoutAnimation:^{
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            DKInstagramMessagesRefreshAppearance();
            [weakSelf setNeedsStatusBarAppearanceUpdate];
            DKInstagramDockRefresh();
            [CATransaction commit];
        }];
    });
}


- (UIStatusBarStyle)preferredStatusBarStyle {
    if (!DKInstagramMessagesUIActive()) return %orig;
    BOOL dark = DKInsPageInterfaceStyle(self.viewIfLoaded) == UIUserInterfaceStyleDark;
    return dark ? UIStatusBarStyleLightContent : UIStatusBarStyleDarkContent;
}

%end
%end

%ctor {
    %init;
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
    [NSNotificationCenter.defaultCenter addObserverForName:DKInstagramSelfNoteDidChangeNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *n) {
        if (DKInstagramMessagesUIActive()) DKInstagramMessagesRefresh();
    }];
}
