//
//  DKChatVideoBottomBar.xm
//  功能：作品详情页底栏移除（好友页 / 搜索页 / 用户作品页统一），
//        以及全屏开启时底栏背景透明化，让视频与原生背景透出来。
//
//  好友页固定底栏走抖音自身的状态接口；搜索页 / 用户作品页的评论输入栏是另一套，
//  其显隐由 DKCommentBottomBar 统一接管（同一视图两处各记基线会互相污染），
//  本文件只负责背景和材质，保留原生输入框与按钮。
//

#import "DouyinHeaders.h"
#import "DKVideoFullscreen.h"
#import "DKVideoFeedTable.h"
#import "DKInsPortalMirrorView.h"
#import "DKUtils.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import <objc/runtime.h>
#import <math.h>

static char kBarOrigBGKey;   // 底栏原始背景色缓存，便于关闭时还原
static char kBarOrigOpaqueKey;

// 结构签名容差：覆盖 @3x 像素对齐误差。
static const CGFloat kDKBarTolerance = 0.5;

static BOOL DKShouldHideDetailBottomBar(void) {
    return DKPrefBool(DKKeyDetailHideBottomBar);
}

static AWEAwemeIMDetailTableViewController *DKFindIMDetailController(UIViewController *vc) {
    static Class imDetailCls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        imDetailCls = NSClassFromString(@"AWEAwemeIMDetailTableViewController");
    });
    for (int i = 0; vc && i < 10; i++) {
        if (imDetailCls && [vc isKindOfClass:imDetailCls]) return (AWEAwemeIMDetailTableViewController *)vc;
        vc = vc.parentViewController;
    }
    return nil;
}

static void DKApplyBarBackground(UIView *view, BOOL clear) {
    if (!view) return;
    id orig = objc_getAssociatedObject(view, &kBarOrigBGKey);

    if (clear) {
        if (!orig) {
            objc_setAssociatedObject(view, &kBarOrigBGKey,
                                     view.backgroundColor ?: (id)[NSNull null],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kBarOrigOpaqueKey,
                                     @(view.opaque),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (![view.backgroundColor isEqual:[UIColor clearColor]]) {
            view.backgroundColor = [UIColor clearColor];
        }
        if (view.opaque) view.opaque = NO;
        return;
    }

    if (orig) {
        view.backgroundColor = (orig == [NSNull null]) ? nil : (UIColor *)orig;
        NSNumber *opaque = objc_getAssociatedObject(view, &kBarOrigOpaqueKey);
        if (opaque) view.opaque = opaque.boolValue;
        objc_setAssociatedObject(view, &kBarOrigBGKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kBarOrigOpaqueKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

#pragma mark - 底栏移除

%hook AWEAwemeDetailTableViewController

- (BOOL)canShowFixedBottomBar {
    if (DKShouldHideDetailBottomBar()) return NO;
    return %orig;
}

- (void)setBottomBarHidden:(BOOL)hidden {
    if (DKShouldHideDetailBottomBar()) hidden = YES;
    %orig(hidden);
}

%end

%hook AWEAwemeIMDetailTableViewController

- (void)setBottomBarHidden:(BOOL)hidden {
    if (DKShouldHideDetailBottomBar()) hidden = YES;
    %orig(hidden);
}

%end

// 协调器挂载私信快捷回复栏时不经过 setBottomBarHidden:，更新完成后经同一入口隐藏；
// 之后的原生显隐请求由详情控制器的 setBottomBarHidden: 统一改写为隐藏。
%hook AWEAwemeDetailBottomBarCoordinator

- (void)updateBottomBarWithAweme:(id)aweme updateTiming:(long long)timing {
    %orig;
    if (DKShouldHideDetailBottomBar()
        && [self.activeBottomBarController isKindOfClass:%c(AWEImBottomInputViewBarController)]) {
        [self setBottomBarHidden:YES];
    }
}

%end

#pragma mark - 好友页快捷回复栏

%hook AWEIMFeedVideoQuickReplayInputViewController

- (void)viewDidLayoutSubviews {
    %orig;

    BOOL clear = DKVideoFullscreenOn() || DKShouldHideDetailBottomBar();
    DKApplyBarBackground(self.view, clear);

    if (DKShouldHideDetailBottomBar()) {
        AWEAwemeIMDetailTableViewController *detail = DKFindIMDetailController(self);
        if (detail) [detail setBottomBarHidden:YES];
    }
}

%end

#pragma mark - 搜索页评论输入栏（仅背景，显隐归 DKCommentBottomBar 统一接管）

static BOOL DKColorIsOpaque(UIColor *color) {
    return color && CGColorGetAlpha(color.CGColor) >= 0.98;
}

static BOOL DKViewFillsSuperview(UIView *view) {
    UIView *parent = view.superview;
    if (!parent) return NO;

    CGRect frame = view.frame;
    CGRect bounds = parent.bounds;
    return fabs(CGRectGetMinX(frame) - CGRectGetMinX(bounds)) <= kDKBarTolerance
        && fabs(CGRectGetMinY(frame) - CGRectGetMinY(bounds)) <= kDKBarTolerance
        && fabs(CGRectGetWidth(frame) - CGRectGetWidth(bounds)) <= kDKBarTolerance
        && fabs(CGRectGetHeight(frame) - CGRectGetHeight(bounds)) <= kDKBarTolerance;
}

// 不透明底色画在容器内层的普通 UIView 上，背景视图自身是透明的。
// 已接管的视图背景已被清空、认不出签名，故优先按标记复用。
static UIView *DKBarFillView(UIView *root, NSUInteger depth) {
    for (UIView *subview in root.subviews) {
        if (objc_getAssociatedObject(subview, &kBarOrigBGKey)) return subview;
        if (!subview.hidden
            && object_getClass(subview) == [UIView class]
            && DKViewFillsSuperview(subview)
            && DKColorIsOpaque(subview.backgroundColor)) {
            return subview;
        }
        if (depth > 0) {
            UIView *match = DKBarFillView(subview, depth - 1);
            if (match) return match;
        }
    }
    return nil;
}

static char kSearchInputGlassKey;
static char kSearchInputEdgeKey;
static NSHashTable<AWECommentInputBackgroundView *> *gDetailInputs;

// The search table ends at the slider. Extend only the live player edge
// under the bar, without changing the native row height or paging origin.
static void DKSyncSearchInputEdge(UIView *bar, UITableView *table) {
    UIView *clip = objc_getAssociatedObject(bar, &kSearchInputEdgeKey);
    DKInsPortalMirrorView *portal = (DKInsPortalMirrorView *)clip.subviews.firstObject;
    UIView *source = nil;
    if (table && table.window == bar.window && !CGRectIsEmpty(table.bounds)) {
        CGPoint center = CGPointMake(CGRectGetMidX(table.bounds), CGRectGetMidY(table.bounds));
        NSIndexPath *index = [table indexPathForRowAtPoint:center];
        UITableViewCell *cell = index ? [table cellForRowAtIndexPath:index] : nil;
        for (UIView *host in cell.contentView.subviews) {
            for (UIView *child in host.subviews) {
                if ([child.nextResponder isKindOfClass:%c(AWEDPlayerViewController_Merge)]
                    && !child.hidden && child.alpha > 0.01) {
                    source = child;
                    break;
                }
            }
            if (source) break;
        }
    }
    if (!source && !clip) return;
    CGRect target = source ? DKVideoContainerTargetFrame(source) : CGRectNull;
    CGFloat rowH = CGRectGetHeight(table.bounds);
    if (CGRectIsNull(target) || CGRectGetHeight(target) < rowH + CGRectGetHeight(bar.bounds) - 0.5) {
        [portal clearPortal];
        [clip removeFromSuperview];
        objc_setAssociatedObject(bar, &kSearchInputEdgeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!clip) {
        portal = [[DKInsPortalMirrorView alloc] initWithFrame:CGRectZero];
        if (!portal.portalSupported) return;
        clip = [[UIView alloc] initWithFrame:bar.bounds];
        clip.userInteractionEnabled = NO;
        clip.clipsToBounds = YES;
        [clip addSubview:portal];
        [bar insertSubview:clip atIndex:0];
        objc_setAssociatedObject(bar, &kSearchInputEdgeKey, clip, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!CGRectEqualToRect(source.frame, target)) source.frame = target;
    clip.frame = bar.bounds;
    // A straight crop of the same layer, without mirroring, blur or a tint.
    portal.frame = CGRectOffset(target, 0, -rowH);
    portal.sourceView = source;
}

static void DKApplyDetailBarTransparency(AWECommentInputBackgroundView *bar) {
    if (!bar.window) {
        DKSyncSearchInputEdge(bar, nil);
        [((UIView *)objc_getAssociatedObject(bar, &kSearchInputGlassKey)) removeFromSuperview];
        objc_setAssociatedObject(bar, &kSearchInputGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    AWEAwemeDetailTableViewController *owner = nil;
    for (UIResponder *r = bar.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:%c(AWEAwemeDetailTableViewController)]) {
            owner = (AWEAwemeDetailTableViewController *)r;
            break;
        }
    }
    UITableView *table = owner.tableView;
    BOOL search = table && DKVideoUsesNativeSearchGeometry(table, owner);
    NSInteger mode = search ? DKPrefInteger(DKKeySearchVideoInputStyle) : 0;
    BOOL clear = DKVideoFullscreenOn() || search;
    UIView *fill = DKBarFillView(bar, 1);
    if (fill) DKApplyBarBackground(fill, clear);
    DKApplyBarBackground(bar, search);
    if ([owner respondsToSelector:@selector(bottomBarCoordinator)]) {
        AWEAwemeDetailBottomBarCoordinator *coordinator = owner.bottomBarCoordinator;
        if ([coordinator respondsToSelector:@selector(bottomBarBackgroundView)]) {
            DKApplyBarBackground(coordinator.bottomBarBackgroundView, clear);
        }
    }
    // The editing composer and keyboard have a different layout.
    CGRect inTable = search ? [bar convertRect:bar.bounds toView:table] : CGRectZero;
    BOOL resting = search && !DKShouldHideDetailBottomBar()
        && fabs(CGRectGetMinY(inTable) - CGRectGetMaxY(table.bounds)) < 1.0
        && CGRectGetHeight(bar.bounds) > 0 && CGRectGetHeight(bar.bounds) < 120;
    DKSyncSearchInputEdge(bar, resting ? table : nil);

    UIVisualEffectView *glass = objc_getAssociatedObject(bar, &kSearchInputGlassKey);
    UIView *middle = nil;
    if (resting && (mode == 1 || mode == 2)) {
        Class cls = NSClassFromString(@"AWECommentInputViewSwiftImpl.CommentInputViewMiddleContainer");
        for (UIView *container in bar.subviews) {
            for (UIView *row in container.subviews) {
                if ([row isKindOfClass:cls]) { middle = row; break; }
            }
            if (middle) break;
        }
    }
    BOOL visible = middle && !middle.hidden && CGRectGetWidth(middle.bounds) > 12 && CGRectGetHeight(middle.bounds) > 8;
    if (!visible || glass.tag != mode) {
        [glass removeFromSuperview];
        objc_setAssociatedObject(bar, &kSearchInputGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        glass = nil;
        if (!visible) return;
    }
    if (!glass) {
        UIVisualEffect *effect = nil;
        if (@available(iOS 26.0, *)) {
            if (mode == 1) {
                UIGlassEffect *liquid = [UIGlassEffect effectWithStyle:UIGlassEffectStyleClear];
                liquid.interactive = NO;
                liquid.tintColor = [UIColor colorWithWhite:0 alpha:0.20];
                effect = liquid;
            }
        }
        if (!effect) effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
        glass = [[UIVisualEffectView alloc] initWithEffect:effect];
        glass.tag = mode;
        glass.userInteractionEnabled = NO;
        glass.accessibilityElementsHidden = YES;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        glass.clipsToBounds = YES;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        objc_setAssociatedObject(bar, &kSearchInputGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Keep text, image picker, mention and emoji controls in their native hierarchy.
    if (glass.superview != middle.superview) [middle.superview insertSubview:glass belowSubview:middle];
    CGRect rect = CGRectInset(middle.frame, 6.0, 4.0);
    glass.frame = rect;
    glass.layer.cornerRadius = CGRectGetHeight(rect) * 0.5;
}

%hook AWECommentInputBackgroundView
- (void)didMoveToWindow {
    %orig;
    if (self.window) [gDetailInputs addObject:self];
    DKApplyDetailBarTransparency(self);
}

- (void)layoutSubviews {
    %orig;
    DKApplyDetailBarTransparency(self);
}
%end

// Rebind the live edge after cell reuse, even when the input bar keeps
// the very same frame and UIKit does not request another layout.
static void DKSearchRefreshVisibleBar(AWEAwemeDetailTableViewController *owner) {
    for (AWECommentInputBackgroundView *bar in gDetailInputs.allObjects) {
        if (bar.window && bar.superview == owner.viewIfLoaded) [bar setNeedsLayout];
    }
}

%group DKSearchInputPaging
%hook AWEAwemeDetailTableViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKSearchRefreshVisibleBar(self);
}
- (void)tableView:(UITableView *)table didDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    %orig;
    if (table == self.tableView) DKSearchRefreshVisibleBar(self);
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scroll {
    %orig;
    if (scroll == self.tableView) DKSearchRefreshVisibleBar(self);
}
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scroll {
    %orig;
    if (scroll == self.tableView) DKSearchRefreshVisibleBar(self);
}
%end
%end

#pragma mark - 协调器整块底色

%group DKDetailBarFillBackgroundHook

%hook AWEAwemeDetailBottomBarCoordinator

- (void)updateBottomBarBackgroundViewWithBottomBarView:(UIView *)bottomBarView {
    %orig;
    DKApplyBarBackground(self.bottomBarBackgroundView, DKVideoFullscreenOn());
    if ([bottomBarView isKindOfClass:%c(AWECommentInputBackgroundView)]) [bottomBarView setNeedsLayout];
}

%end

%end

#pragma mark - 设置项注册

%ctor {
    gDetailInputs = [NSHashTable weakObjectsHashTable];
    %init;
    Class detailClass = NSClassFromString(@"AWEAwemeDetailTableViewController");
    if ([detailClass instancesRespondToSelector:@selector(tableView:didDisplayCell:forRowAtIndexPath:)]
        && [detailClass instancesRespondToSelector:@selector(scrollViewDidEndDecelerating:)]
        && [detailClass instancesRespondToSelector:@selector(scrollViewDidEndScrollingAnimation:)]) {
        %init(DKSearchInputPaging);
    }
    Class coordinatorClass = NSClassFromString(@"AWEAwemeDetailBottomBarCoordinator");
    if (class_getInstanceMethod(coordinatorClass, @selector(updateBottomBarBackgroundViewWithBottomBarView:))
        && class_getInstanceMethod(coordinatorClass, @selector(bottomBarBackgroundView))) {
        %init(DKDetailBarFillBackgroundHook);
    }

    DKSettingsRegister(DKKeySearchVideoInputStyle, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeySearchVideoInputStyle, @"搜索视频底部输入框",
            @[ @"透明", @"悬浮液态玻璃", @"悬浮模糊玻璃" ]);
        DKSettingsOnChange(item, ^{
            for (AWECommentInputBackgroundView *bar in gDetailInputs.allObjects) [bar setNeedsLayout];
        });
        return DKSettingsWithInfo(item, @"仅用于从搜索结果打开的视频。默认透明，保留原生评论、图片、@ 和表情入口。iOS 26 以下液态玻璃使用模糊效果。");
    });
    DKSettingsRegister(DKKeyDetailHideBottomBar, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyDetailHideBottomBar, @"作品详情页底栏移除",
                            @"好友页、搜索页、用户作品页统一隐藏底部输入栏并禁止点击");
    });
}
