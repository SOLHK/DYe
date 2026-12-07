//
//  DKInstagramMessagesHooks.xm
//  DYKiller / Dye
//
//  Instagram Direct 风格消息页（第三栏）：
//   - 顶部纯光学渐进模糊（DKInstagramVariableBlurView）+ 居中用户名下拉标题 + 右侧极简新建消息矢量按钮；
//   - 列表顶部注入 Instagram 圆角搜索胶囊（点击直达原生搜索）与「消息 / 请求」分段栏；
//   - 保留抖音原生 Skylight 好友在线头像行全部真实交互，在首格（本人）上方叠加与个人主页共享的思考便签气泡；
//   - 净化聊天列表单元格分隔线与背景，完美自适应深色/浅色外观；
//   - 严格限定仅在开启 Instagram风 + 消息页子开关时生效，关闭后即时无损恢复所有原生节点状态。
//

#import "DKInstagramStyle.h"
#import "DKInstagramNoteComposer.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKInstagramVariableBlurView.h"
#import "DKContextSearchRouter.h"
#import "DouyinHeaders.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

@interface AWEIMChatTabTableView : UITableView
@end

@interface AWEIMMessageTabRootViewController : UIViewController
@end

static char kDKInsMsgNavOverlayKey;
static char kDKInsMsgSavedHiddenKey;
static char kDKInsMsgSearchHeaderKey;
static char kDKInsMsgNoteBubbleKey;
static char kDKInsMsgTableSavedBgKey;

static NSHashTable<AWENavigationBar *> *gDKInsMsgNavBars = nil;
static NSHashTable<AWEIMChatTabTableView *> *gDKInsMsgTables = nil;
static NSHashTable<AWEIMSkylightCommonCell *> *gDKInsMsgSkylightCells = nil;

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
    // 在原生消息顶栏子视图中寻找新建聊天/加号按钮并触发其真实点击事件
    UIControl *bestCtrl = nil;
    UIView *bestTapView = nil;
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:bar];
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
        if ([cur isKindOfClass:DKInstagramVariableBlurView.class] || cur.tag == 918273) continue;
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

#pragma mark - Instagram Direct 顶部浮层视图

@interface DKInsMessagesNavOverlay : UIView
@property (nonatomic, weak) AWENavigationBar *hostNavBar;
@property (nonatomic, strong, readonly) DKInstagramVariableBlurView *blurView;
@property (nonatomic, strong, readonly) UIButton *titleButton;
@property (nonatomic, strong, readonly) UIButton *composeButton;
- (void)refreshThemeAndTitle;
@end

@implementation DKInsMessagesNavOverlay

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.tag = 918273;
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;

        _blurView = [[DKInstagramVariableBlurView alloc] initWithFrame:CGRectZero];
        _blurView.direction = DKInstagramBlurDirectionTopToBottom;
        _blurView.blurRadius = 20.0;
        _blurView.rampSpan = 0.74;
        _blurView.curveExponent = 1.25;
        [self addSubview:_blurView];

        _titleButton = [UIButton buttonWithType:UIButtonTypeSystem];
        _titleButton.titleLabel.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightBold];
        _titleButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        [_titleButton addTarget:self action:@selector(handleTitleTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_titleButton];

        _composeButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [_composeButton addTarget:self action:@selector(handleComposeTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_composeButton];

        [self refreshThemeAndTitle];
    }
    return self;
}

- (UIImage *)composeIconImage {
    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
    fmt.opaque = NO;
    UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(22.0, 22.0) format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGContextRef c = ctx.CGContext;
            CGContextSetStrokeColorWithColor(c, UIColor.whiteColor.CGColor);
            CGContextSetLineWidth(c, 1.9);
            CGContextSetLineCap(c, kCGLineCapRound);
            CGContextSetLineJoin(c, kCGLineJoinRound);
            // 圆角方框（右上开口）
            UIBezierPath *box = [UIBezierPath bezierPath];
            [box moveToPoint:CGPointMake(12.2, 3.2)];
            [box addLineToPoint:CGPointMake(5.8, 3.2)];
            [box addQuadCurveToPoint:CGPointMake(2.8, 6.2) controlPoint:CGPointMake(2.8, 3.2)];
            [box addLineToPoint:CGPointMake(2.8, 16.2)];
            [box addQuadCurveToPoint:CGPointMake(5.8, 19.2) controlPoint:CGPointMake(2.8, 19.2)];
            [box addLineToPoint:CGPointMake(15.8, 19.2)];
            [box addQuadCurveToPoint:CGPointMake(18.8, 16.2) controlPoint:CGPointMake(18.8, 19.2)];
            [box addLineToPoint:CGPointMake(18.8, 9.8)];
            CGContextAddPath(c, box.CGPath);
            CGContextStrokePath(c);
            // 铅笔斜线
            CGContextMoveToPoint(c, 9.5, 12.5);
            CGContextAddLineToPoint(c, 18.8, 3.2);
            CGContextStrokePath(c);
        }];
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

- (void)refreshThemeAndTitle {
    BOOL dark = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    UIColor *bg = dark ? UIColor.blackColor : UIColor.whiteColor;
    UIColor *ink = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.08 alpha:1.0];
    _blurView.tintColorOverride = bg;
    _blurView.tintMaxAlpha = dark ? 0.72 : 0.78;
    NSString *title = [NSString stringWithFormat:@"%@ ▾", DKInsMsgCurrentUsername()];
    [_titleButton setTitle:title forState:UIControlStateNormal];
    [_titleButton setTitleColor:ink forState:UIControlStateNormal];
    _composeButton.tintColor = ink;
    [_composeButton setImage:[self composeIconImage] forState:UIControlStateNormal];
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

    CGFloat barH = 44.0;
    CGFloat barY = MAX(0.0, h - barH);
    _blurView.frame = CGRectMake(0.0, 0.0, w, h + 10.0);
    _titleButton.frame = CGRectMake(18.0, barY, w - 76.0, barH);
    _composeButton.frame = CGRectMake(w - 52.0, barY, 44.0, barH);
}

- (void)handleTitleTap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
}

- (void)handleComposeTap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    DKInsMsgTriggerNativeComposeInNavBar(_hostNavBar);
}

@end

#pragma mark - Instagram Direct 搜索胶囊 + 消息/请求 分段条

@interface DKInsMessagesSearchHeaderView : UIView
- (void)refreshTheme;
@end

@implementation DKInsMessagesSearchHeaderView {
    UIButton *_searchPill;
    UILabel *_titleLbl;
    UILabel *_reqLbl;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        _searchPill = [UIButton buttonWithType:UIButtonTypeCustom];
        _searchPill.layer.cornerRadius = 18.0;
        if (@available(iOS 13.0, *)) {
            _searchPill.layer.cornerCurve = kCACornerCurveContinuous;
        }
        _searchPill.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        _searchPill.contentEdgeInsets = UIEdgeInsetsMake(0.0, 14.0, 0.0, 14.0);
        _searchPill.titleLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightRegular];
        [_searchPill setTitle:@"🔍  搜索" forState:UIControlStateNormal];
        [_searchPill addTarget:self action:@selector(handleSearchTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_searchPill];

        _titleLbl = [[UILabel alloc] init];
        _titleLbl.text = @"消息";
        _titleLbl.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightBold];
        [self addSubview:_titleLbl];

        _reqLbl = [[UILabel alloc] init];
        _reqLbl.text = @"请求";
        _reqLbl.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        _reqLbl.textAlignment = NSTextAlignmentRight;
        [self addSubview:_reqLbl];

        [self refreshTheme];
    }
    return self;
}

- (void)refreshTheme {
    BOOL dark = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    _searchPill.backgroundColor = dark
        ? [UIColor colorWithRed:38.0 / 255.0 green:38.0 / 255.0 blue:42.0 / 255.0 alpha:1.0]
        : [UIColor colorWithRed:239.0 / 255.0 green:239.0 / 255.0 blue:242.0 / 255.0 alpha:1.0];
    [_searchPill setTitleColor:(dark ? [UIColor colorWithWhite:0.56 alpha:1.0] : [UIColor colorWithWhite:0.48 alpha:1.0])
                      forState:UIControlStateNormal];
    _titleLbl.textColor = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.08 alpha:1.0];
    _reqLbl.textColor = [UIColor colorWithRed:0.0 green:149.0 / 255.0 blue:246.0 / 255.0 alpha:1.0];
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
    _searchPill.frame = CGRectMake(16.0, 6.0, MAX(120.0, w - 32.0), 36.0);
    _titleLbl.frame = CGRectMake(18.0, 52.0, 120.0, 22.0);
    _reqLbl.frame = CGRectMake(w - 98.0, 52.0, 80.0, 22.0);
}

- (void)handleSearchTap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    DKContextSearchTrigger();
}

@end

#pragma mark - 同步与无损还原逻辑

static void DKInsSyncMessagesNavBar(AWENavigationBar *bar) {
    if (!bar || !DKInsMsgIsMessageTabNavBar(bar)) return;
    if (!gDKInsMsgNavBars) gDKInsMsgNavBars = [NSHashTable weakObjectsHashTable];
    [gDKInsMsgNavBars addObject:bar];

    BOOL active = DKInstagramMessagesUIActive();
    DKInsMessagesNavOverlay *overlay = objc_getAssociatedObject(bar, &kDKInsMsgNavOverlayKey);

    if (active) {
        for (UIView *sub in bar.subviews) {
            if (sub == overlay) continue;
            if (!objc_getAssociatedObject(sub, &kDKInsMsgSavedHiddenKey)) {
                objc_setAssociatedObject(sub, &kDKInsMsgSavedHiddenKey, @(sub.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (sub.alpha > 0.001) sub.alpha = 0.0;
        }
        if (!overlay) {
            overlay = [[DKInsMessagesNavOverlay alloc] initWithFrame:bar.bounds];
            overlay.hostNavBar = bar;
            objc_setAssociatedObject(bar, &kDKInsMsgNavOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (overlay.superview != bar) [bar addSubview:overlay];
        else if (bar.subviews.lastObject != overlay) [bar bringSubviewToFront:overlay];
        if (!CGRectEqualToRect(overlay.frame, bar.bounds)) overlay.frame = bar.bounds;
        [overlay refreshThemeAndTitle];
        bar.backgroundColor = UIColor.clearColor;
    } else {
        if (overlay) {
            [overlay removeFromSuperview];
            objc_setAssociatedObject(bar, &kDKInsMsgNavOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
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

static void DKInsSyncMessagesTable(AWEIMChatTabTableView *table) {
    if (!table) return;
    if (!gDKInsMsgTables) gDKInsMsgTables = [NSHashTable weakObjectsHashTable];
    [gDKInsMsgTables addObject:table];

    BOOL active = DKInstagramMessagesUIActive();
    DKInsMessagesSearchHeaderView *hdr = objc_getAssociatedObject(table, &kDKInsMsgSearchHeaderKey);

    if (active) {
        if (!objc_getAssociatedObject(table, &kDKInsMsgTableSavedBgKey)) {
            objc_setAssociatedObject(table, &kDKInsMsgTableSavedBgKey,
                                     table.backgroundColor ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        BOOL dark = (table.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
        table.backgroundColor = dark ? UIColor.blackColor : UIColor.whiteColor;
        table.separatorStyle = UITableViewCellSeparatorStyleNone;

        // 仅当未挂载或当前表头不是自定义搜索栏时，将其优雅插在原生表头上方（保留 Skylight 好友行！）
        UIView *curHeader = table.tableHeaderView;
        if (!hdr) {
            hdr = [[DKInsMessagesSearchHeaderView alloc] initWithFrame:CGRectMake(0.0, 0.0, CGRectGetWidth(table.bounds), 78.0)];
            objc_setAssociatedObject(table, &kDKInsMsgSearchHeaderKey, hdr, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [hdr refreshTheme];
        if (curHeader && curHeader != hdr && hdr.superview != curHeader) {
            // 如果原生表头就是 Skylight 容器，把搜索条放在顶部并不遮挡下方好友头像
            CGFloat w = MAX(300.0, CGRectGetWidth(table.bounds));
            if (CGRectGetHeight(curHeader.bounds) < 20.0) {
                hdr.frame = CGRectMake(0.0, 0.0, w, 78.0);
                table.tableHeaderView = hdr;
            }
        } else if (!curHeader) {
            hdr.frame = CGRectMake(0.0, 0.0, MAX(300.0, CGRectGetWidth(table.bounds)), 78.0);
            table.tableHeaderView = hdr;
        }
    } else {
        if (hdr) {
            if (table.tableHeaderView == hdr) {
                table.tableHeaderView = nil;
            } else {
                [hdr removeFromSuperview];
            }
            objc_setAssociatedObject(table, &kDKInsMsgSearchHeaderKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id savedBg = objc_getAssociatedObject(table, &kDKInsMsgTableSavedBgKey);
        if (savedBg) {
            table.backgroundColor = [savedBg isKindOfClass:UIColor.class] ? (UIColor *)savedBg : nil;
            objc_setAssociatedObject(table, &kDKInsMsgTableSavedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

static BOOL DKInsSkylightCellIsSelfSlot(AWEIMSkylightCommonCell *cell) {
    if (!cell) return NO;
    // 通过父 UICollectionView indexPath == 0 或标签文案判断首格本人位置
    UIView *sv = cell.superview;
    while (sv && ![sv isKindOfClass:UICollectionView.class]) sv = sv.superview;
    if ([sv isKindOfClass:UICollectionView.class]) {
        NSIndexPath *ip = [(UICollectionView *)sv indexPathForCell:cell];
        if (ip && ip.section == 0 && ip.item == 0) return YES;
    }
    return NO;
}

static void DKInsSyncSkylightNoteBubble(AWEIMSkylightCommonCell *cell) {
    if (!cell) return;
    if (!gDKInsMsgSkylightCells) gDKInsMsgSkylightCells = [NSHashTable weakObjectsHashTable];
    [gDKInsMsgSkylightCells addObject:cell];

    BOOL active = DKInstagramMessagesUIActive() && DKInsSkylightCellIsSelfSlot(cell);
    DKInstagramNoteBubbleView *bubble = objc_getAssociatedObject(cell, &kDKInsMsgNoteBubbleKey);
    if (!active) {
        if (bubble) {
            [bubble removeFromSuperview];
            objc_setAssociatedObject(cell, &kDKInsMsgNoteBubbleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    if (!bubble) {
        bubble = [[DKInstagramNoteBubbleView alloc] initWithFrame:CGRectZero];
        bubble.placeholderText = @"便签...";
        [bubble addTarget:cell action:@selector(dk_insHandleNoteBubbleTap) forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(cell, &kDKInsMsgNoteBubbleKey, bubble, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    cell.clipsToBounds = NO;
    cell.contentView.clipsToBounds = NO;
    if (bubble.superview != cell.contentView) [cell.contentView addSubview:bubble];
    else [cell.contentView bringSubviewToFront:bubble];

    bubble.darkTheme = (cell.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    bubble.noteText = DKInstagramReadSelfNote();
    CGSize sz = [bubble preferredBubbleSizeWithMaxWidth:MAX(76.0, CGRectGetWidth(cell.bounds) + 8.0)];
    bubble.frame = CGRectMake((CGRectGetWidth(cell.bounds) - sz.width) * 0.5, -6.0, sz.width, sz.height);
}

void DKInstagramMessagesRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramMessagesRefresh(); });
        return;
    }
    for (AWENavigationBar *bar in gDKInsMsgNavBars.allObjects) {
        DKInsSyncMessagesNavBar(bar);
    }
    for (AWEIMChatTabTableView *tbl in gDKInsMsgTables.allObjects) {
        DKInsSyncMessagesTable(tbl);
    }
    for (AWEIMSkylightCommonCell *cell in gDKInsMsgSkylightCells.allObjects) {
        DKInsSyncSkylightNoteBubble(cell);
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

%end

%group DKInsMsgTableHooks
%hook AWEIMChatTabTableView

- (void)layoutSubviews {
    %orig;
    if (DKInstagramMessagesUIActive() || objc_getAssociatedObject(self, &kDKInsMsgSearchHeaderKey)) {
        DKInsSyncMessagesTable(self);
    }
}

%end
%end

%group DKInsMsgSkylightHooks
%hook AWEIMSkylightCommonCell

- (void)layoutSubviews {
    %orig;
    if (DKInstagramMessagesUIActive() || objc_getAssociatedObject(self, &kDKInsMsgNoteBubbleKey)) {
        DKInsSyncSkylightNoteBubble(self);
    }
}

%new
- (void)dk_insHandleNoteBubbleTap {
    if (!self.window) return;
    UIImage *av = nil;
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:self.contentView];
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
        if ([cur isKindOfClass:UIImageView.class] && ((UIImageView *)cur).image.size.width > 16.0) {
            av = ((UIImageView *)cur).image;
            break;
        }
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
    }
    DKInstagramPresentNoteComposer(self.window, av, ^(__unused NSString *text) {
        DKInstagramMessagesRefresh();
    });
}

%end
%end

%group DKInsMsgCellHooks
%hook AWEIMChatListCommonCell

- (void)layoutSubviews {
    %orig;
    if (!DKInstagramMessagesUIActive()) return;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
}

%end
%end

%ctor {
    %init;
    if (NSClassFromString(@"AWEIMChatTabTableView")) {
        %init(DKInsMsgTableHooks);
    }
    if (NSClassFromString(@"AWEIMSkylightCommonCell")) {
        %init(DKInsMsgSkylightHooks);
    }
    if (NSClassFromString(@"AWEIMChatListCommonCell")) {
        %init(DKInsMsgCellHooks);
    }
    [NSNotificationCenter.defaultCenter addObserverForName:DKInstagramSelfNoteDidChangeNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *n) {
        if (DKInstagramMessagesUIActive()) DKInstagramMessagesRefresh();
    }];
}
