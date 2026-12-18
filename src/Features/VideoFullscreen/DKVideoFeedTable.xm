// 视频表撑高与 HUD 钉位：首页和详情页共用几何判据。
// 同时拦截 setFrame: / setBounds: / setCenter:，杜绝 Auto Layout 绕过 setFrame: 将表高瞬时压回 873pt 造成翻页跳动。

#import "DKVideoFeedTable.h"
#import "DKVideoSwitchSpeed.h"
#import "DKVideoFullscreen.h"
#import "DKInstagramStyle.h"
#import "DKGlassTabBar.h"
#import "DKProgressOffset.h"
#import "DKFeedImmersionGeometry.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>
#import <math.h>

static const CGFloat kDKFeedTolerance = 0.5;
static const CGFloat kDKFeedMinHeightRatio = 0.5;
static const NSUInteger kDKFeedAncestorLimit = 16;

static char kDKFeedOriginalHeightKey;
static char kDKSearchViewportKey;
static void DKRefreshFeedTable(UITableView *table);
static void DKPrepareMountedSearchTable(UITableView *table);
static char kDKPadFeedBottomReserveKey;
static char kDKFeedReflowHeightKey;
static NSHashTable<UITableView *> *gStretchedTables = nil;
static NSHashTable<UITableView *> *gSeenFeedTables = nil;
static BOOL gFeedRefreshing;
static BOOL gFeedInitialRefreshScheduled;
static BOOL gFeedDeferredIdleRefreshScheduled;

#pragma mark - 命中统计

static NSUInteger gHitSetFrame = 0;
static NSUInteger gHitFallback = 0;
static NSUInteger gHitTableSetFrame = 0;
static NSUInteger gHitTableLayout = 0;
struct DKFeedTableLayoutStats {
    NSUInteger runs;
    NSUInteger adjustments;
};
static DKFeedTableLayoutStats gFeedTableLayoutStats = {};
static DKFeedTableLayoutStats gDetailTableLayoutStats = {};
static DKFeedTableLayoutStats gFeedTableLayoutPreStats = {};
static DKFeedTableLayoutStats gDetailTableLayoutPreStats = {};

NSString *DKVideoFeedTableStats(void) {
    return [NSString stringWithFormat:
            @"HUD setFrame=%lu  HUD 布局后兜底=%lu  表 setFrame补正=%lu  表控制器布局补正=%lu  "
             "首页控制器布局 跑=%lu 补正=%lu  详情控制器布局 跑=%lu 补正=%lu  "
             "首页原生布局前 跑=%lu 补正=%lu  详情原生布局前 跑=%lu 补正=%lu  %@  %@",
            (unsigned long)gHitSetFrame,
            (unsigned long)gHitFallback,
            (unsigned long)gHitTableSetFrame,
            (unsigned long)gHitTableLayout,
            (unsigned long)gFeedTableLayoutStats.runs,
            (unsigned long)gFeedTableLayoutStats.adjustments,
            (unsigned long)gDetailTableLayoutStats.runs,
            (unsigned long)gDetailTableLayoutStats.adjustments,
            (unsigned long)gFeedTableLayoutPreStats.runs,
            (unsigned long)gFeedTableLayoutPreStats.adjustments,
            (unsigned long)gDetailTableLayoutPreStats.runs,
            (unsigned long)gDetailTableLayoutPreStats.adjustments,
            DKVideoPadFeedTableStats(), DKGlassFeedRowHeightStats()];
}

static BOOL DKFeedTableIsActivelyScrolling(UITableView *table) {
    if (!table) return NO;
    if (table.isDragging || table.isTracking || table.isDecelerating
        || DKVideoSwitchSpeedIsAnimatingTable(table)) return YES;
    UIGestureRecognizerState panState = table.panGestureRecognizer.state;
    return (panState == UIGestureRecognizerStateBegan || panState == UIGestureRecognizerStateChanged);
}

static void DKScheduleDeferredIdleFeedRefresh(void) {
    if (gFeedDeferredIdleRefreshScheduled) return;
    gFeedDeferredIdleRefreshScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        gFeedDeferredIdleRefreshScheduled = NO;
        DKVideoFeedTableRefresh();
    });
}

#pragma mark - 目标判定

Class DKVideoFeedTableClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cls = NSClassFromString(@"AWEFeedDataSafeTableView"); });
    return cls;
}

static AWEFeedTableViewController *DKRootFeedController(UIView *table, BOOL *waitingForMount = NULL) {
    static Class feedClass, controllerClass, tabClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        feedClass = NSClassFromString(@"AWEFeedTableView");
        controllerClass = NSClassFromString(@"AWEFeedTableViewController");
        tabClass = NSClassFromString(@"AWENormalModeTabBarController");
    });
    if (!table || !feedClass || !controllerClass || !tabClass
        || ![table isKindOfClass:feedClass]) return nil;
    if (table.window && table.window.windowLevel != UIWindowLevelNormal) return nil;

    UIResponder *responder = table.nextResponder;
    for (NSUInteger i = 0; responder && i < 16; i++, responder = responder.nextResponder) {
        if ([responder isKindOfClass:UIViewController.class]) break;
    }
    if (![responder isKindOfClass:controllerClass]) {
        id delegate = ((UITableView *)table).delegate;
        if ([delegate isKindOfClass:controllerClass]
            && ((AWEFeedTableViewController *)delegate).tableView == table) responder = delegate;
    }
    if (![responder isKindOfClass:controllerClass]) {
        if (waitingForMount) *waitingForMount = ![responder isKindOfClass:UIViewController.class];
        return nil;
    }
    AWEFeedTableViewController *owner = (AWEFeedTableViewController *)responder;
    UIViewController *child = owner;
    for (NSUInteger i = 0; child && i < 20; i++) {
        UIViewController *parent = child.parentViewController;
        if ([parent isKindOfClass:UINavigationController.class]) {
            UIViewController *root = ((UINavigationController *)parent).viewControllers.firstObject;
            if (root != child) {
                if (waitingForMount) *waitingForMount = root == nil;
                return nil;
            }
        }
        if ([parent isKindOfClass:tabClass]) return owner;
        if (!parent && waitingForMount) *waitingForMount = !child.presentingViewController;
        child = parent;
    }
    return nil;
}

BOOL DKVideoFeedTableIsSelectedRoot(UITableView *table, BOOL *waitingForMount) {
    *waitingForMount = NO;
    AWEFeedTableViewController *owner = DKRootFeedController(table, waitingForMount);
    if (!table.window || !owner) return NO;
    if (owner.tableView != table) {
        *waitingForMount = owner.tableView == nil;
        return NO;
    }

    for (UIViewController *child = owner; child.parentViewController; child = child.parentViewController) {
        UIViewController *parent = child.parentViewController;
        if ([parent isKindOfClass:UINavigationController.class]) {
            UINavigationController *nav = (UINavigationController *)parent;
            UIViewController *visible = nav.visibleViewController;
            if (visible != child) {
                BOOL dismissingModal = (visible != nil
                    && visible == nav.presentedViewController
                    && visible.isBeingDismissed);
                if (!dismissingModal || nav.topViewController != child) {
                    *waitingForMount = (visible == nil || dismissingModal);
                    return NO;
                }
            }
        }
        if ([parent isKindOfClass:UITabBarController.class]) {
            UIViewController *selected = ((UITabBarController *)parent).selectedViewController;
            *waitingForMount = selected == nil;
            return selected == child;
        }
    }
    return NO;
}

static BOOL DKSearchWantsViewport(void) {
    NSInteger mode = DKPrefInteger(DKKeySearchVideoInputStyle);
    return DKVideoFullscreenOn() || mode == 1 || mode == 2;
}

BOOL DKVideoSearchViewportActive(UIView *table) {
    return [objc_getAssociatedObject(table, &kDKSearchViewportKey) boolValue];
}

BOOL DKVideoFeedTableImmersionActive(UIView *table) {
    if (!table) return NO;
    if (DKVideoSearchViewportActive(table)) return YES;
    if (DKVideoFullscreenOn()) return !DKVideoUsesNativeSearchGeometry(table, nil);
    return (DKGlassTabBarActive() || DKInstagramBottomDockActive()) && DKRootFeedController(table) != nil;
}

UIView *DKFeedTableForView(UIView *view) {
    Class tableCls = DKVideoFeedTableClass();
    if (!tableCls) return nil;

    UIView *ancestor = view.superview;
    for (NSUInteger i = 0; ancestor && i < kDKFeedAncestorLimit; i++, ancestor = ancestor.superview) {
        if ([ancestor isKindOfClass:tableCls]) return ancestor;
    }
    return nil;
}

BOOL DKVideoFeedBackdropActive(UIView *view) {
    UIView *table = DKFeedTableForView(view);
    if (DKVideoSearchViewportActive(table))
        return DKVideoFeedTableOriginalHeight(table) != nil;
    if (DKVideoFullscreenOn()) return !DKVideoUsesNativeSearchGeometry(view, nil);
    return DKVideoFeedTableImmersionActive(table)
        && DKVideoFeedTableOriginalHeight(table) != nil;
}

NSNumber *DKVideoFeedTableOriginalHeight(UIView *table) {
    NSNumber *original = objc_getAssociatedObject(table, &kDKFeedOriginalHeightKey);
    if (original) {
        NSNumber *reserve = objc_getAssociatedObject(table, &kDKPadFeedBottomReserveKey);
        CGFloat full = CGRectGetHeight(table.superview ? table.superview.bounds : table.bounds);
        CGFloat native = full - reserve.doubleValue;
        if (reserve && isfinite(native) && native > 0.0) return @(native);
    }
    return original;
}

static CGFloat DKFeedEffectiveBottomBarHeight(UITableView *table);

static CGFloat DKFeedOriginalHeight(UIView *view) {
    UIView *table = DKFeedTableForView(view);
    if (!DKVideoFeedTableImmersionActive(table)) return 0.0;
    NSNumber *latched = DKVideoFeedTableOriginalHeight(table);
    if (latched && latched.doubleValue > 80.0) return latched.doubleValue;
    // 冷启动防重叠：刚打开抖音时首批预加载视频 Cell 的 HUD 可能在 AWEFeedNodeTableView 完成首次
    // 873->956pt 撑高写入前即走完 setModel:/viewWillLayoutSubviews；若此时直接返回 0 会导致前几个视频
    // HUD 保持 956pt 未钉位高度（文案压在底栏后方、玩同款唱片落在 y≈925pt）。按宿主窗口与底栏高度确定性反推原高！
    if ([table isKindOfClass:UITableView.class] && DKRootFeedController(table)) {
        UIView *host = table.superview ?: table.window;
        CGFloat fullH = CGRectGetHeight(host ? host.bounds : table.bounds);
        if (fullH > 320.0 && CGRectGetWidth(table.bounds) < fullH) {
            CGFloat barH = DKFeedEffectiveBottomBarHeight((UITableView *)table);
            if (barH >= 48.0 && barH < fullH * 0.35) {
                return fullH - barH;
            }
        }
    }
    return 0.0;
}

static CGFloat DKFeedEffectiveBottomBarHeight(UITableView *table) {
    if (DKVideoSearchViewportActive(table))
        return [objc_getAssociatedObject(table, &kDKPadFeedBottomReserveKey) doubleValue];
    UIView *root = DKRootFeedController(table).viewIfLoaded;
    UIWindow *window = table.window ?: root.window;
    UIView *bar = DKInstagramBottomDockActive()
        ? DKInstagramDockViewCurrent().superview : DKGlassBarHostCurrent().superview;
    CGFloat barHeight = CGRectGetHeight(bar.bounds);
    if (!bar || bar.window != window || barHeight <= 0.0) {
        UIView *layoutView = table.superview ?: root;
        UIEdgeInsets safeArea = window ? window.safeAreaInsets : layoutView.safeAreaInsets;
        barHeight = 49.0 + safeArea.bottom;
    }
    return barHeight;
}

#pragma mark - 撑高视频表（setFrame / setBounds / setCenter 三路封堵）

static CGRect DKFeedTableAdjustFrameToHeight(UITableView *table, CGRect frame, CGFloat target) {
    if (!DKVideoFeedTableImmersionActive(table)) {
        return CGRectNull;
    }

    if (!DKVideoFullscreenOn()
        && (!CGAffineTransformIsIdentity(table.transform)
            || fabs(CGRectGetMinY(frame)) > kDKFeedTolerance)) return CGRectNull;

    CGFloat current = CGRectGetHeight(frame);
    if (!DKVideoFullscreenOn()) {
        CGFloat barHeight = DKFeedEffectiveBottomBarHeight(table);
        if (!DKFeedHasBottomBarGap(current, target, barHeight)) return CGRectNull;
    }
    if (!isfinite(target) || !isfinite(current)
        || target <= 0.0
        || current >= target - kDKFeedTolerance
        || current < target * kDKFeedMinHeightRatio) {
        return CGRectNull;
    }

    if (!objc_getAssociatedObject(table, &kDKFeedOriginalHeightKey)) {
        objc_setAssociatedObject(table, &kDKFeedOriginalHeightKey, @(current),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gStretchedTables addObject:table];
        objc_setAssociatedObject(table, &kDKFeedReflowHeightKey, @(current), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad
            || DKGlassTabBarActive()
            || DKInstagramBottomDockActive()) {
            objc_setAssociatedObject(table, &kDKPadFeedBottomReserveKey, @(target - current),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!DKVideoFullscreenOn() && !gFeedRefreshing && !gFeedInitialRefreshScheduled) {
            gFeedInitialRefreshScheduled = YES;
            dispatch_async(dispatch_get_main_queue(), ^{
                gFeedInitialRefreshScheduled = NO;
                DKVideoFeedTableRefresh();
            });
        }
    }
    frame.size.height = target;
    return frame;
}

CGRect DKVideoFeedTableAdjustFrame(UITableView *table, CGRect frame) {
    if (DKRootFeedController(table)) [gSeenFeedTables addObject:table];
    if (!table.superview) return CGRectNull;
    return DKFeedTableAdjustFrameToHeight(table, frame,
        CGRectGetHeight(table.superview.bounds));
}

// 拦截 Auto Layout 通过 setBounds: 传入的 873pt 高度（严格保留 bounds.origin 即 contentOffset 不动！）
static CGRect DKVideoFeedTableAdjustBounds(UITableView *table, CGRect bounds) {
    if (!NSThread.isMainThread || !table || !table.superview) return CGRectNull;
    if (!CGAffineTransformIsIdentity(table.transform)) return CGRectNull;
    CGFloat target = CGRectGetHeight(table.superview.bounds);
    CGFloat current = CGRectGetHeight(bounds);
    // UIScrollView updates only bounds.origin when scrolling.
    if (CGSizeEqualToSize(bounds.size, table.bounds.size)
        || current >= target - kDKFeedTolerance) return CGRectNull;

    CGRect syntheticFrame = CGRectMake(0.0, 0.0, CGRectGetWidth(bounds), current);
    if (DKRootFeedController(table)) [gSeenFeedTables addObject:table];
    CGRect adjusted = DKFeedTableAdjustFrameToHeight(table, syntheticFrame, target);
    if (CGRectIsNull(adjusted)) return CGRectNull;

    bounds.size.height = CGRectGetHeight(adjusted);
    return bounds;
}

// 拦截 Auto Layout 通过 setCenter: 传入的 436.5pt 中心点（873 * 0.5），对齐至 478pt（956 * 0.5）
static BOOL DKVideoFeedTableAdjustCenter(UITableView *table, CGPoint center, CGPoint *outCenter) {
    if (!NSThread.isMainThread || !table || !table.superview || !outCenter) return NO;
    if (!CGAffineTransformIsIdentity(table.transform)
        || fabs(table.layer.anchorPoint.y - 0.5) > 1e-4
        || !DKVideoFeedTableImmersionActive(table)) return NO;
    CGFloat target = CGRectGetHeight(table.superview.bounds);
    if (!isfinite(target) || target <= 0.0) return NO;
    // The native center must describe a top-aligned feed at its incoming or saved height.
    CGFloat impliedHeight = (center.y - CGRectGetMinY(table.superview.bounds)) * 2.0;
    NSNumber *original = DKVideoFeedTableOriginalHeight(table);
    if (fabs(impliedHeight - CGRectGetHeight(table.bounds)) > kDKFeedTolerance
        && (!original || fabs(impliedHeight - original.doubleValue) > kDKFeedTolerance)) return NO;
    if (impliedHeight >= target - kDKFeedTolerance || impliedHeight < target * kDKFeedMinHeightRatio) return NO;

    if (!DKVideoFullscreenOn()) {
        CGFloat barHeight = DKFeedEffectiveBottomBarHeight(table);
        if (!DKFeedHasBottomBarGap(impliedHeight, target, barHeight)) return NO;
    }
    *outCenter = CGPointMake(center.x, CGRectGetMidY(table.superview.bounds));
    return YES;
}

BOOL DKVideoFeedTablePrepareForController(UIViewController *controller, UITableView *table) {
    if (!NSThread.isMainThread || !table) return NO;
    if (DKVideoUsesNativeSearchGeometry(table, controller)) return NO;
    if (DKRootFeedController(table)) [gSeenFeedTables addObject:table];
    if (!DKVideoFeedTableImmersionActive(table)) return NO;
    Class tableClass = DKVideoFeedTableClass();
    UIView *root = controller.viewIfLoaded;
    if (!tableClass || ![table isKindOfClass:tableClass] || !root) return NO;
    UIWindow *window = table.window ?: root.window;
    if (window && window.windowLevel != UIWindowLevelNormal) return NO;
    if (table.superview && ![table isDescendantOfView:root]) return NO;
    if (!CGAffineTransformIsIdentity(table.transform)) return NO;

    CGFloat target = table.superview
        ? CGRectGetHeight(table.superview.bounds) : CGRectGetHeight(root.bounds);
    CGRect adjusted = DKFeedTableAdjustFrameToHeight(table, table.frame, target);
    if (CGRectIsNull(adjusted)) return NO;
    if (DKFeedTableIsActivelyScrolling(table)) {
        DKScheduleDeferredIdleFeedRefresh();
        return NO;
    }
    table.frame = adjusted;
    return YES;
}

%hook AWEFeedDataSafeTableView

- (void)setFrame:(CGRect)frame {
    CGRect adjusted = DKVideoFeedTableAdjustFrame(self, frame);
    if (CGRectIsNull(adjusted)) { %orig; return; }
    gHitTableSetFrame++;
    if (CGRectEqualToRect(adjusted, self.frame)) return;
    %orig(adjusted);
}

- (void)setBounds:(CGRect)bounds {
    CGRect adjusted = DKVideoFeedTableAdjustBounds(self, bounds);
    CGRect effective = CGRectIsNull(adjusted) ? bounds : adjusted;
    if (fabs(effective.size.width - self.bounds.size.width) > kDKFeedTolerance
        || fabs(effective.size.height - self.bounds.size.height) > kDKFeedTolerance) {
        DKVideoSwitchSpeedHandleBoundsSizeChange(self);
    }
    if (CGRectIsNull(adjusted)) { %orig; return; }
    gHitTableSetFrame++;
    if (CGRectEqualToRect(adjusted, self.bounds)) return;
    %orig(adjusted);
}

- (void)setCenter:(CGPoint)center {
    CGPoint adjusted = center;
    if (!DKVideoFeedTableAdjustCenter(self, center, &adjusted)) { %orig; return; }
    if (CGPointEqualToPoint(adjusted, self.center)) return;
    %orig(adjusted);
}

%end

%hook AWEFeedTableView

- (void)setFrame:(CGRect)frame {
    CGRect adjusted = DKVideoFeedTableAdjustFrame(self, frame);
    if (CGRectIsNull(adjusted)) { %orig; return; }
    gHitTableSetFrame++;
    if (CGRectEqualToRect(adjusted, self.frame)) return;
    %orig(adjusted);
}

- (void)setBounds:(CGRect)bounds {
    CGRect adjusted = DKVideoFeedTableAdjustBounds(self, bounds);
    CGRect effective = CGRectIsNull(adjusted) ? bounds : adjusted;
    if (fabs(effective.size.width - self.bounds.size.width) > kDKFeedTolerance
        || fabs(effective.size.height - self.bounds.size.height) > kDKFeedTolerance) {
        DKVideoSwitchSpeedHandleBoundsSizeChange(self);
    }
    if (CGRectIsNull(adjusted)) { %orig; return; }
    gHitTableSetFrame++;
    if (CGRectEqualToRect(adjusted, self.bounds)) return;
    %orig(adjusted);
}

- (void)setCenter:(CGPoint)center {
    CGPoint adjusted = center;
    if (!DKVideoFeedTableAdjustCenter(self, center, &adjusted)) { %orig; return; }
    if (CGPointEqualToPoint(adjusted, self.center)) return;
    %orig(adjusted);
}

%end

static void DKSyncFeedTableLayout(UITableView *table, DKFeedTableLayoutStats *stats) {
    stats->runs++;
    if (!table) return;

    CGRect adjusted = DKVideoFeedTableAdjustFrame(table, table.frame);
    if (CGRectIsNull(adjusted) || CGRectEqualToRect(table.frame, adjusted)) return;

    if (DKFeedTableIsActivelyScrolling(table)) {
        DKScheduleDeferredIdleFeedRefresh();
        return;
    }

    [UIView performWithoutAnimation:^{
        table.frame = adjusted;
    }];
    gHitTableLayout++;
    stats->adjustments++;
}

%hook AWEFeedTableViewController

- (void)viewDidLayoutSubviews {
    if (DKRootFeedController(self.tableView)) [gSeenFeedTables addObject:self.tableView];
    if (DKVideoFeedTableImmersionActive(self.tableView)) DKSyncFeedTableLayout(self.tableView, &gFeedTableLayoutPreStats);
    %orig;
    if (!DKVideoFeedTableImmersionActive(self.tableView)) return;
    DKSyncFeedTableLayout(self.tableView, &gFeedTableLayoutStats);
}

%end

%hook AWEAwemeDetailTableViewController

- (void)viewIsAppearing:(BOOL)animated {
    %orig;
    // Navigation and the bottom bar are now mounted, before the first frame.
    if (DKSearchWantsViewport() && DKVideoUsesNativeSearchGeometry(self.tableView, self))
        DKPrepareMountedSearchTable(self.tableView);
}

- (void)viewDidLayoutSubviews {
    if (DKVideoFullscreenOn() || DKVideoSearchViewportActive(self.tableView))
        DKSyncFeedTableLayout(self.tableView, &gDetailTableLayoutPreStats);
    %orig;
    if (DKSearchWantsViewport() && !DKVideoSearchViewportActive(self.tableView)
        && DKVideoUsesNativeSearchGeometry(self.tableView, self)) {
        DKPrepareMountedSearchTable(self.tableView);
    }
    if (!DKVideoFullscreenOn() && !DKVideoSearchViewportActive(self.tableView)) return;
    DKSyncFeedTableLayout(self.tableView, &gDetailTableLayoutStats);
}

%end

#pragma mark - HUD 钉位

static BOOL DKFeedHUDPinsBothDirections(UIView *view) {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPad) {
        if (!DKCommentFreezeOn()) return NO;
        UIView *table = DKFeedTableForView(view);
        return table && CGRectGetWidth(table.bounds) < CGRectGetHeight(table.bounds);
    }
    if (DKCommentFreezeOn()) return YES;
    id owner = view.nextResponder;
    return [owner respondsToSelector:@selector(isCommentVCShowing)] && ![owner isCommentVCShowing];
}

CGRect DKFeedHUDAdjustFrame(UIView *view, CGRect frame) {
    UIView *table = DKFeedTableForView(view);
    if (!table || !DKVideoFeedTableImmersionActive(table)) return CGRectNull;
    if (!DKVideoFullscreenOn() && !DKCommentFreezeOn()
        && (!CGAffineTransformIsIdentity(view.transform)
            || fabs(CGRectGetMinY(frame)) > kDKFeedTolerance)) return CGRectNull;

    NSNumber *original = DKVideoFeedTableOriginalHeight(table);
    if (!original) return CGRectNull;

    CGFloat pinned = original.doubleValue;
    if (DKFeedHUDPinsBothDirections(view)) {
        if (fabs(CGRectGetMinY(frame)) <= kDKFeedTolerance
            && fabs(CGRectGetHeight(frame) - pinned) <= kDKFeedTolerance) return CGRectNull;
        frame.origin.y = 0.0;
    } else if (CGRectGetHeight(frame) <= pinned + kDKFeedTolerance) return CGRectNull;

    gHitSetFrame++;
    frame.size.height = pinned;
    return frame;
}

static BOOL DKPinFeedHUDView(UIView *view, BOOL countFallback) {
    if (!view) return NO;

    CGFloat original = DKFeedOriginalHeight(view);
    if (original <= 0.0) return NO;

    CGRect frame = view.frame;
    if (!DKVideoFullscreenOn() && !DKCommentFreezeOn()
        && (!CGAffineTransformIsIdentity(view.transform)
            || fabs(CGRectGetMinY(frame)) > kDKFeedTolerance
            || CGRectGetHeight(frame) <= original + kDKFeedTolerance)) return NO;
    BOOL heightFits = DKFeedHUDPinsBothDirections(view)
        ? fabs(CGRectGetHeight(frame) - original) <= kDKFeedTolerance
        : CGRectGetHeight(frame) <= original + kDKFeedTolerance;
    if (fabs(CGRectGetMinY(frame)) <= kDKFeedTolerance && heightFits) return NO;

    CGRect target = CGRectMake(CGRectGetMinX(frame), 0.0, CGRectGetWidth(frame), original);
    [UIView performWithoutAnimation:^{
        view.frame = target;
    }];
    if (countFallback) gHitFallback++;
    return YES;
}

BOOL DKVideoFeedTablePinHUDViewIfNeeded(UIView *view) {
    return DKPinFeedHUDView(view, NO);
}

%hook AWEPlayInteractionViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKProgressOffsetPreparePageBeforeDisplay(self);
}

- (void)viewWillLayoutSubviews {
    DKPinFeedHUDView(self.viewIfLoaded, NO);
    %orig;
}

- (void)viewDidLayoutSubviews {
    DKPinFeedHUDView(self.viewIfLoaded, NO);
    %orig;
    DKPinFeedHUDView(self.viewIfLoaded, YES);
}

%end

%group DKFeedInteractionWillDisplayHooks
%hook AWEPlayInteractionViewController

- (void)willDisplay {
    %orig;
    DKProgressOffsetPreparePageBeforeDisplay(self);
}

%end
%end

#pragma mark - 还原与空闲安全重排

static AWEAwemeDetailTableViewController *DKDetailOwnerForTable(UITableView *table) {
    if (!table) return nil;
    Class detailCls = NSClassFromString(@"AWEAwemeDetailTableViewController");
    if (!detailCls) return nil;
    id delegate = table.delegate;
    if ([delegate isKindOfClass:detailCls]) return (AWEAwemeDetailTableViewController *)delegate;
    for (UIResponder *r = table.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:detailCls]) return (AWEAwemeDetailTableViewController *)r;
    }
    return nil;
}

static void DKRefreshFeedTable(UITableView *table) {
    if (!table) return;
    NSNumber *search = objc_getAssociatedObject(table, &kDKSearchViewportKey);
    if (search && !search.boolValue) {
        DKPrepareMountedSearchTable(table);
        return;
    }
    // Keep the old row geometry during a swipe, even when the setting changed.
    BOOL active = search ? DKSearchWantsViewport() : DKVideoFeedTableImmersionActive(table);
    NSNumber *original = DKVideoFeedTableOriginalHeight(table);
    CGRect target = table.frame;
    if (active) {
        CGRect adjusted = DKVideoFeedTableAdjustFrame(table, table.frame);
        if (!CGRectIsNull(adjusted)) target = adjusted;
        original = DKVideoFeedTableOriginalHeight(table);
        if (!original) return;
        NSNumber *lastHeight = objc_getAssociatedObject(table, &kDKFeedReflowHeightKey);
        if (CGRectEqualToRect(target, table.frame) && lastHeight
            && fabs(lastHeight.doubleValue - CGRectGetHeight(target)) <= kDKFeedTolerance) return;
    } else if (!original) return;

    if (DKFeedTableIsActivelyScrolling(table)) {
        DKScheduleDeferredIdleFeedRefresh();
        return;
    }

    CGPoint offset = table.contentOffset;
    NSIndexPath *anchor = [table indexPathForRowAtPoint:
        CGPointMake(CGRectGetMidX(table.bounds), offset.y + 0.5)];
    CGRect oldRow = anchor ? [table rectForRowAtIndexPath:anchor] : CGRectNull;

    if (!active) {
        objc_setAssociatedObject(table, &kDKFeedOriginalHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(table, &kDKPadFeedBottomReserveKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(table, &kDKFeedReflowHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        target = table.frame;
        target.size.height = original.doubleValue;
        objc_setAssociatedObject(table, &kDKSearchViewportKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gStretchedTables removeObject:table];
    }

    AWEAwemeDetailTableViewController *detailOwner = DKDetailOwnerForTable(table);

    [UIView performWithoutAnimation:^{
        table.frame = target;
        if ([detailOwner respondsToSelector:@selector(cellCachedInfoArray)]) {
            id cached = [detailOwner cellCachedInfoArray];
            if ([cached isKindOfClass:NSMutableArray.class]) {
                [(NSMutableArray *)cached removeAllObjects];
            }
        }
        [table beginUpdates];
        [table endUpdates];
        [table layoutIfNeeded];
        if (anchor && anchor.section < [table numberOfSections]
            && anchor.row < [table numberOfRowsInSection:anchor.section]) {
            CGRect newRow = [table rectForRowAtIndexPath:anchor];
            CGFloat y = DKFeedOffsetAfterResize(offset.y,
                CGRectGetMinY(oldRow), CGRectGetHeight(oldRow),
                CGRectGetMinY(newRow), CGRectGetHeight(newRow));
            CGFloat minY = -table.adjustedContentInset.top;
            CGFloat maxY = MAX(minY, table.contentSize.height - CGRectGetHeight(table.bounds)
                + table.adjustedContentInset.bottom);
            CGPoint nextOffset = CGPointMake(offset.x, MIN(MAX(y, minY), maxY));
            if (fabs(nextOffset.y - table.contentOffset.y) > kDKFeedTolerance) {
                table.contentOffset = nextOffset;
            }
            if ([detailOwner respondsToSelector:@selector(setCurrentCellOriginY:)]) {
                [detailOwner setCurrentCellOriginY:CGRectGetMinY(newRow)];
            }
        }
        [table.superview setNeedsLayout];
    }];
    if (active) {
        objc_setAssociatedObject(table, &kDKFeedReflowHeightKey,
            @(CGRectGetHeight(target)), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKProgressOffsetRequestDockResync();
    }
}

static UIView *DKFindMountedSearchInputBarInTree(UIView *root, Class barCls, CGFloat full, NSUInteger depth) {
    if (!root || !barCls || depth > 5) return nil;
    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha <= 0.01) continue;
        if ([sub isKindOfClass:barCls]) {
            UIView *barHost = sub.superview;
            if (barHost && fabs(CGRectGetHeight(barHost.bounds) - full) <= 1.5) {
                return sub;
            }
        }
        if (depth < 5) {
            UIView *hit = DKFindMountedSearchInputBarInTree(sub, barCls, full, depth + 1);
            if (hit) return hit;
        }
    }
    return nil;
}

// Do not turn on frame/row interception while a native swipe is in flight.
// A queued request must re-read the mounted bar (it may now be editing).
static void DKPrepareMountedSearchTable(UITableView *table) {
    if ([objc_getAssociatedObject(table, &kDKSearchViewportKey) boolValue]) return;
    objc_setAssociatedObject(table, &kDKSearchViewportKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!DKSearchWantsViewport() || !table.window || table.window.windowLevel != UIWindowLevelNormal
        || ![table isKindOfClass:%c(AWEAwemeDetailTableView)]
        || !CGAffineTransformIsIdentity(table.transform)
        || fabs(CGRectGetMinY(table.frame)) > kDKFeedTolerance
        || !DKVideoUsesNativeSearchGeometry(table, nil)) return;
    UIView *host = table.superview;
    CGFloat full = CGRectGetHeight(host.bounds);
    Class barCls = %c(AWECommentInputBackgroundView);
    NSMutableArray<UIView *> *candidates = [NSMutableArray array];
    for (UIView *bar in host.subviews) {
        if ([bar isKindOfClass:barCls] && !bar.hidden && bar.alpha > 0.01) {
            [candidates addObject:bar];
        }
    }
    // 抖音 40.4 将 AWECommentInputBackgroundView 挂载在每个 Cell 的 AWEAwemeDetailCellViewController.view 内而非 table.superview
    if (candidates.count == 0) {
        for (UITableViewCell *cell in table.visibleCells) {
            UIView *cellBar = DKFindMountedSearchInputBarInTree(cell, barCls, full, 0);
            if (cellBar) [candidates addObject:cellBar];
        }
        if (candidates.count == 0) {
            UIView *treeBar = DKFindMountedSearchInputBarInTree(table, barCls, full, 0);
            if (treeBar) [candidates addObject:treeBar];
        }
    }
    for (UIView *bar in candidates) {
        CGFloat native = DKSearchNativePageHeight(CGRectGetWidth(table.bounds), CGRectGetHeight(table.bounds),
            full, CGRectGetMinY(bar.frame), CGRectGetHeight(bar.frame));
        if (native <= 0) continue;
        if (DKFeedTableIsActivelyScrolling(table)) {
            [gSeenFeedTables addObject:table];
            objc_setAssociatedObject(table, &kDKSearchViewportKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKScheduleDeferredIdleFeedRefresh();
            return;
        }
        objc_setAssociatedObject(table, &kDKSearchViewportKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(table, &kDKFeedOriginalHeightKey, @(native), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(table, &kDKPadFeedBottomReserveKey, @(full - native), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gStretchedTables addObject:table];
        DKRefreshFeedTable(table);
        DKVideoPageChromeRefresh();
        DKVideoPageChromeSyncSearchBackdrops(table);
        return;
    }
}

void DKVideoPrepareSearchViewport(UITableView *table, CGRect barFrame) {
    if (objc_getAssociatedObject(table, &kDKSearchViewportKey) || !DKSearchWantsViewport()
        || !DKSearchNativePageHeight(CGRectGetWidth(table.bounds), CGRectGetHeight(table.bounds),
            CGRectGetHeight(table.superview.bounds), CGRectGetMinY(barFrame), CGRectGetHeight(barFrame))) return;
    objc_setAssociatedObject(table, &kDKSearchViewportKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    dispatch_async(dispatch_get_main_queue(), ^{
        NSNumber *pending = objc_getAssociatedObject(table, &kDKSearchViewportKey);
        if (pending && !pending.boolValue) DKPrepareMountedSearchTable(table);
    });
}

void DKVideoFeedTableRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKVideoFeedTableRefresh(); });
        return;
    }
    if (gFeedRefreshing) return;
    gFeedRefreshing = YES;
    @try {
        NSMutableSet<UITableView *> *tables = [NSMutableSet setWithArray:gSeenFeedTables.allObjects];
        [tables addObjectsFromArray:gStretchedTables.allObjects];
        for (UITableView *table in tables) DKRefreshFeedTable(table);
    } @finally {
        gFeedRefreshing = NO;
    }
}

%ctor {
    gStretchedTables = [NSHashTable weakObjectsHashTable];
    gSeenFeedTables = [NSHashTable weakObjectsHashTable];
    DKVideoFullscreenRegisterRestore(DKVideoFeedTableRefresh);
    %init;
    Class interactionClass = NSClassFromString(@"AWEPlayInteractionViewController");
    if (class_getInstanceMethod(interactionClass, NSSelectorFromString(@"willDisplay"))) {
        %init(DKFeedInteractionWillDisplayHooks);
    }
}
