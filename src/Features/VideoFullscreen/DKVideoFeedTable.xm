// 视频表撑高与 HUD 钉位：首页和详情页共用几何判据。
// 原生控制器布局前后分别同步子表，写入入口处理宿主主动改高。
// HUD 写入时取已保存的表原高；尚未入树的 HUD 在布局后同步。

#import "DKVideoFeedTable.h"
#import "DKVideoFullscreen.h"
#import "DKInstagramStyle.h"
#import "DKGlassTabBar.h"
#import "DKProgressOffset.h"
#import "DKFeedImmersionGeometry.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>
#import <math.h>

// 覆盖 @3x 像素对齐带来的亚像素漂移。
static const CGFloat kDKFeedTolerance = 0.5;
// 表高至少要到容器的这个比例才认作「已排好、只差一个底栏」，排除布局早期的半成品尺寸。
static const CGFloat kDKFeedMinHeightRatio = 0.5;
// 从 HUD 或直播预览容器往上找视频表的最大层数（图文、直播预览与复用包装层较深，取 16 与非视频卡一致）。
static const NSUInteger kDKFeedAncestorLimit = 16;

// 撑高前的表高。挂在表上，既是还原依据，也是 HUD 的钉位目标。
static char kDKFeedOriginalHeightKey;
static char kDKPadFeedBottomReserveKey;
static char kDKFeedReflowHeightKey;
// 所有撑高过的表（弱引用），供关闭开关时立即还原。多页并存时可能不止一张。
static NSHashTable<UITableView *> *gStretchedTables = nil;
// 同时记住未撑高的首页表，设置里首次打开玻璃时也能立即更新。
static NSHashTable<UITableView *> *gSeenFeedTables = nil;
static BOOL gFeedRefreshing;
static BOOL gFeedInitialRefreshScheduled;

#pragma mark - 命中统计

// HUD 写入时拦截与布局后同步分别计数。
static NSUInteger gHitSetFrame = 0;
static NSUInteger gHitFallback = 0;
// 表写入与控制器布局分别计数。
static NSUInteger gHitTableSetFrame = 0;
// 控制器布局完成后补正已进入视图树的子表，并分别统计首页与详情入口。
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

#pragma mark - 目标判定

Class DKVideoFeedTableClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cls = NSClassFromString(@"AWEFeedDataSafeTableView"); });
    return cls;
}

// 只沿所属控制器的 parent 链判定，不能凭「玻璃开关开着」接管搜索、作品详情或画中画。
// 冷启动时玻璃控件可能尚未挂上，故不依赖 DKGlassTabBarCurrent() 的可见性。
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
    // 首次建行可能早于 addSubview；UITableView 的真实代理已经是所属控制器。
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

BOOL DKVideoFeedTableImmersionActive(UIView *table) {
    if (DKVideoFullscreenOn()) return YES;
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
    if (DKVideoFullscreenOn()) return YES;
    UIView *table = DKFeedTableForView(view);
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

// 该视图所在视频表撑高前的高度，也就是 HUD 的钉位目标；不在撑高作用域内返回 0。
static CGFloat DKFeedOriginalHeight(UIView *view) {
    UIView *table = DKFeedTableForView(view);
    if (!DKVideoFeedTableImmersionActive(table)) return 0.0;
    return DKVideoFeedTableOriginalHeight(table).doubleValue;
}

#pragma mark - 撑高视频表

// 共享撑高规则同时供表写入与控制器布局入口调用。首页表自己实现 setFrame:，
// 详情表继承基类的写入入口；已达到目标高度的写入直接放行。
static CGRect DKFeedTableAdjustFrameToHeight(UITableView *table, CGRect frame, CGFloat target) {
    if (!DKVideoFeedTableImmersionActive(table)) {
        // 关闭后一律放行。基线由统一刷新清理：原生 setFrame 可能早于开关回调，
        // 此处清掉会让仍为 956 的表丢失恢复到 873 的依据。HUD 已按 active 放行。
        return CGRectNull;
    }

    // 玻璃只补足正常根 feed 底栏的留白，不接管原生评论缩放/横屏变换。
    if (!DKVideoFullscreenOn()
        && (!CGAffineTransformIsIdentity(table.transform)
            || fabs(CGRectGetMinY(frame)) > kDKFeedTolerance)) return CGRectNull;

    CGFloat current = CGRectGetHeight(frame);
    if (!DKVideoFullscreenOn()) {
        UIView *root = DKRootFeedController(table).viewIfLoaded;
        UIWindow *window = table.window ?: root.window;
        UIView *bar = DKGlassBarHostCurrent().superview;
        CGFloat barHeight = CGRectGetHeight(bar.bounds);
        if (!bar || bar.window != window || barHeight <= 0.0) {
            UIView *layoutView = table.superview ?: root;
            UIEdgeInsets safeArea = window ? window.safeAreaInsets : layoutView.safeAreaInsets;
            barHeight = 49.0 + safeArea.bottom;
        }
        if (!DKFeedHasBottomBarGap(current, target, barHeight)) return CGRectNull;
    }
    // 容器不比来意的高度更高 → 这张表没被底栏压缩过（搜索页、好友聊天页就是这种），不在作用域内；
    // 高度不到容器一半 → 布局早期的半成品，记下它会把 HUD 钉到错误的位置。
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
        // iPad 与玻璃根 feed 保存底部预留，旋转后按当前容器高度求原高。
        if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad || DKGlassTabBarActive()) {
            objc_setAssociatedObject(table, &kDKPadFeedBottomReserveKey, @(target - current),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        // 冷启动时原生可能先缓存 873 的行高再把表挂进层级。只在首次接管排一次
        // 重算，等当前建行/布局栈结束后处理，不能在 setFrame 里嵌套 batch updates。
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
    return DKFeedTableAdjustFrameToHeight(table, frame,
        CGRectGetHeight(table.superview.bounds));
}

// 详情表在建行前可能尚未挂入父视图，此时取已加载控制器根视图的高度。
// 首次写表尺寸之前记录真实原高，供首个 Cell 的 HUD 钉位使用。
BOOL DKVideoFeedTablePrepareForController(UIViewController *controller, UITableView *table) {
    if (!NSThread.isMainThread || !table) return NO;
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
    table.frame = adjusted;
    return YES;
}

// 在写入时就改成满高：抖音把表高改回原值（如关闭评论区）的那一刻即被顶回去，
// 不必等下一次布局。事后在 layoutSubviews 里改会留下「切一下才恢复」的空窗。
%hook AWEFeedDataSafeTableView

- (void)setFrame:(CGRect)frame {
    CGRect adjusted = DKVideoFeedTableAdjustFrame(self, frame);
    if (CGRectIsNull(adjusted)) {
        %orig;
        return;
    }
    gHitTableSetFrame++;
    %orig(adjusted);
}

%end

%hook AWEFeedTableView

- (void)setFrame:(CGRect)frame {
    CGRect adjusted = DKVideoFeedTableAdjustFrame(self, frame);
    if (CGRectIsNull(adjusted)) {
        %orig;
        return;
    }
    gHitTableSetFrame++;
    %orig(adjusted);
}

%end

// Auto Layout 应用后、原生控制器布局前统一表高，使尺寸适配器按同一高度计算行高与滚动锚点。
// 原生布局结束后沿用同一规则补正子表；两阶段分别计数。
static void DKSyncFeedTableLayout(UITableView *table, DKFeedTableLayoutStats *stats) {
    stats->runs++;
    if (!table) return;

    CGRect adjusted = DKVideoFeedTableAdjustFrame(table, table.frame);
    if (CGRectIsNull(adjusted)) return;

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

- (void)viewDidLayoutSubviews {
    if (DKVideoFullscreenOn()) DKSyncFeedTableLayout(self.tableView, &gDetailTableLayoutPreStats);
    %orig;
    if (!DKVideoFullscreenOn()) return;
    DKSyncFeedTableLayout(self.tableView, &gDetailTableLayoutStats);
}

%end

#pragma mark - HUD 钉位

// iPad 旋转会通过 autoresizing 同时增减 HUD 高度；评论原生缩小态继续由宿主管理。
static BOOL DKFeedHUDPinsBothDirections(UIView *view) {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPad) return NO;
    if (DKCommentFreezeOn()) return YES;
    id owner = view.nextResponder;
    return [owner respondsToSelector:@selector(isCommentVCShowing)] && ![owner isCommentVCShowing];
}

// 由 DKVideoGeometry.xm 的总入口调用，调用方已确认写入方是 AWEPlayInteractionViewController。
// HUD 根视图是裸 UIView、没有类可挂，只能这样拦。返回 CGRectNull 表示放行。
//
// 不在已撑高的表内就在这里放行——那种页面的 HUD 本来就该跟着页面走；误钉成 Cell 满高会让
// 好友聊天页的文案/昵称/点赞栏整体下移一个底栏高。
CGRect DKFeedHUDAdjustFrame(UIView *view, CGRect frame) {
    UIView *table = DKFeedTableForView(view);
    if (!table || !DKVideoFeedTableImmersionActive(table)) return CGRectNull;
    if (!DKVideoFullscreenOn() && !DKCommentFreezeOn()
        && (!CGAffineTransformIsIdentity(view.transform)
            || fabs(CGRectGetMinY(frame)) > kDKFeedTolerance)) return CGRectNull;

    NSNumber *original = DKVideoFeedTableOriginalHeight(table);
    if (!original) return CGRectNull;

    // iPad 按当前基线处理旋转的增高与缩短；其他情况保留原生缩小态。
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

// 在布局前、入屏前与布局后统一钉位 HUD，并关闭隐式/外层动画：
// Auto Layout 会经 setBounds:/setCenter: 绕过 setFrame: 把预加载或复用 Cell 的 HUD 撑到满屏 956，
// 若等到 viewDidLayoutSubviews 的 %orig 之后才改回 873，文案与进度条会在首帧出现 83pt 明显跳动。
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

static void DKPinFeedHUDAndLayoutBeforeDisplay(UIView *view) {
    if (!DKPinFeedHUDView(view, NO)) return;
    [UIView performWithoutAnimation:^{
        [view layoutIfNeeded];
    }];
}

// HUD 入屏与布局前即按表的原高同步尺寸，确保文案与进度条首帧落位在原生高度，零跳动。
%hook AWEPlayInteractionViewController

- (void)viewWillAppear:(BOOL)animated {
    DKPinFeedHUDAndLayoutBeforeDisplay(self.viewIfLoaded);
    %orig;
    DKPinFeedHUDAndLayoutBeforeDisplay(self.viewIfLoaded);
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
    DKPinFeedHUDAndLayoutBeforeDisplay(self.viewIfLoaded);
    %orig;
    DKPinFeedHUDAndLayoutBeforeDisplay(self.viewIfLoaded);
    DKProgressOffsetPreparePageBeforeDisplay(self);
}

%end
%end

#pragma mark - 还原

// 仅在首次接管或开关改变时刷新行高，绝不在逐帧布局中 reloadData。用实际行矩形保存锚点，
// 第五页 5×873 在撑高后仍是第五页 5×956；有特殊行时也不依赖统一行高假设。
static void DKRefreshFeedTable(UITableView *table) {
    BOOL active = DKVideoFeedTableImmersionActive(table);
    NSNumber *original = DKVideoFeedTableOriginalHeight(table);
    CGPoint offset = table.contentOffset;
    NSIndexPath *anchor = [table indexPathForRowAtPoint:
        CGPointMake(CGRectGetMidX(table.bounds), offset.y + 0.5)];
    CGRect oldRow = anchor ? [table rectForRowAtIndexPath:anchor] : CGRectNull;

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

    if (!active) {
        objc_setAssociatedObject(table, &kDKFeedOriginalHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(table, &kDKPadFeedBottomReserveKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(table, &kDKFeedReflowHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        target = table.frame;
        target.size.height = original.doubleValue;
        [gStretchedTables removeObject:table];
    }

    [UIView performWithoutAnimation:^{
        table.frame = target;
        // UITableView 的空批次只重算行高，保留当前播放器和 Cell 实例。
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
            table.contentOffset = CGPointMake(offset.x, MIN(MAX(y, minY), maxY));
        }
        [table.superview setNeedsLayout];
    }];
    if (active) objc_setAssociatedObject(table, &kDKFeedReflowHeightKey,
        @(CGRectGetHeight(target)), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void DKVideoFeedTableRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKVideoFeedTableRefresh(); });
        return;
    }
    if (gFeedRefreshing) return;
    // 在设置回调内先保存/恢复分页锚点，再让底栏自身重新布局；避免异步窗口中
    // 原生已经改了 viewport，旧 offset 却还按 873 计算。后台调用仍转回主线程。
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
