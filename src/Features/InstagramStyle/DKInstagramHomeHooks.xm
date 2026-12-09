//
//  DKInstagramHomeHooks.xm
//  DYKiller / Dye
//
//  Instagram 首页信息流（第一栏）挂载、生命周期管理与底层 Reels 播放器静音隔离：
//   - 挂载于 AWEFeedContainerViewController.view 内（位于 UINavigationController 根页面中，
//     压入作者主页/详情页/设置页时自动享有原生侧滑返回转场，且五栏液态玻璃 Dock 始终自然浮于上方）；
//   - 仅当开启 Instagram风 + 首页信息流子开关 + 用户停留在第一栏 Home 时显现；
//   - 显示期间静默拦截隐藏在底层的 Reels 播放器 -play 防止双路串音，离开即平滑恢复；
//   - 关闭 Instagram风 或子开关时立即销毁视图并 100% 还原原生抖音首页。
//

#import "DKContentFilter.h"
#import "DKInstagramHomeFeed.h"
#import "DKInstagramStyle.h"
#import "DKInstagramRuntimeBridge.h"
#import "DouyinHeaders.h"

#import <objc/runtime.h>

@interface AWEFeedRootViewController : UIViewController
@end

@interface AWEFeedTableViewController (DKInsHomeNativeBatch)
- (NSArray *)awe_getDataSource;
- (void)onDataSourceReload;
@end

static __weak AWEFeedContainerViewController *gDKInsHomeHostVC = nil;
static DKInstagramHomeOverlayView *gDKInsHomeOverlay = nil;
static BOOL gDKInsHomeVisible = NO;

static void DKInsHomeUpdateStatusBar(void) {
    UIViewController *cur = gDKInsHomeHostVC;
    while (cur) {
        [cur setNeedsStatusBarAppearanceUpdate];
        cur = cur.parentViewController;
    }
    UIWindow *win = gDKInsHomeHostVC.viewIfLoaded.window ?: gDKInsHomeOverlay.window;
    if (win.rootViewController) {
        [win.rootViewController setNeedsStatusBarAppearanceUpdate];
    }
}

BOOL DKInstagramHomeFeedIsVisible(void) {
    return DKInstagramHomeFeedActive() && gDKInsHomeVisible && gDKInsHomeOverlay && !gDKInsHomeOverlay.isHidden;
}

static void DKInsHomePauseUnderlyingReelsPlayers(UIView *root) {
    if (!root) return;
    Class playVCCls = NSClassFromString(@"AWEPlayVideoViewController");
    Class mergeCls = NSClassFromString(@"AWEDPlayerViewController_Merge");
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:root];
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
        if (cur == gDKInsHomeOverlay) continue;
        UIResponder *r = cur.nextResponder;
        if ((playVCCls && [r isKindOfClass:playVCCls]) || (mergeCls && [r isKindOfClass:mergeCls])) {
            if ([r respondsToSelector:@selector(pause)]) {
                @try { [(id)r pause]; } @catch (__unused NSException *e) {}
            }
        }
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
    }
}

static BOOL DKInsHomeIsNativeRecommendation(AWEFeedTableViewController *table) {
    NSString *refer = [table respondsToSelector:@selector(currentReferString)] ? [table currentReferString] : nil;
    if (!refer.length) refer = table.referString;
    if (refer.length) {
        return [refer isEqualToString:@"homepage_hot"] || [refer isEqualToString:@"homepage_hot_container"];
    }
    id controller = table.dataController;
    DKFilterSource source = DKFilterControllerSource(controller);
    return source == DKFilterSourceRecommended
        || (source == DKFilterSourceUnknown && [controller isKindOfClass:NSClassFromString(@"AWEHotListDataController")]);
}

static NSArray *DKInsHomeNativeModels(AWEFeedTableViewController *table) {
    id models = [table respondsToSelector:@selector(awe_getDataSource)] ? [table awe_getDataSource] : nil;
    if ([models isKindOfClass:NSArray.class] && [models count]) return [models copy];
    id controller = table.dataController;
    @try { models = [controller valueForKey:@"filteredDataSource"]; } @catch (__unused NSException *e) {}
    if ([models isKindOfClass:NSArray.class]) return [models copy];
    @try { models = [controller valueForKey:@"dataSource"]; } @catch (__unused NSException *e) {}
    return [models isKindOfClass:NSArray.class] ? [models copy] : nil;
}

static NSArray *DKInsHomeExtractLiveFeedModels(UIViewController *rootVC) {
    Class tableClass = NSClassFromString(@"AWEFeedTableViewController");
    if (!rootVC || !tableClass) return nil;
    NSMutableArray<UIViewController *> *stack = [NSMutableArray arrayWithObject:rootVC];
    NSUInteger visited = 0;
    while (stack.count && visited++ < 48) {
        UIViewController *current = stack.lastObject;
        [stack removeLastObject];
        if ([current isKindOfClass:tableClass]
            && DKInsHomeIsNativeRecommendation((AWEFeedTableViewController *)current)) {
            NSArray *models = DKInsHomeNativeModels((AWEFeedTableViewController *)current);
            if (models.count) return models;
        }
        [stack addObjectsFromArray:current.childViewControllers];
    }
    return nil;
}

static void DKInsHomeMountIfNeeded(void) {
    AWEFeedContainerViewController *host = gDKInsHomeHostVC;
    if (!host || !host.isViewLoaded) return;
    if (!DKInstagramHomeFeedActive()) {
        if (gDKInsHomeOverlay) {
            [gDKInsHomeOverlay pauseInlinePlayback];
            gDKInsHomeOverlay.feedActive = NO;
            [gDKInsHomeOverlay removeFromSuperview];
            gDKInsHomeOverlay = nil;
        }
        gDKInsHomeVisible = NO;
        DKInsHomeUpdateStatusBar();
        return;
    }

    if (!gDKInsHomeVisible) {
        if (gDKInsHomeOverlay) {
            [gDKInsHomeOverlay pauseInlinePlayback];
            gDKInsHomeOverlay.feedActive = NO;
            gDKInsHomeOverlay.hidden = YES;
        }
        DKInsHomeUpdateStatusBar();
        return;
    }

    UIView *hostView = host.view;
    if (!gDKInsHomeOverlay) {
        gDKInsHomeOverlay = [[DKInstagramHomeOverlayView alloc] initWithFrame:hostView.bounds];
    }
    if (gDKInsHomeOverlay.superview != hostView) {
        [hostView addSubview:gDKInsHomeOverlay];
    } else if (hostView.subviews.lastObject != gDKInsHomeOverlay) {
        [hostView bringSubviewToFront:gDKInsHomeOverlay];
    }
    if (!CGRectEqualToRect(gDKInsHomeOverlay.frame, hostView.bounds)) {
        gDKInsHomeOverlay.frame = hostView.bounds;
    }
    gDKInsHomeOverlay.hidden = NO;
    gDKInsHomeOverlay.feedActive = YES;
    [gDKInsHomeOverlay refreshAppearanceAndLayout];
    DKInsHomeUpdateStatusBar();

    // 内存零阻塞瞬时预填首屏卡片，再把播放器暂停与后台刷新延后至下一帧主循环，彻底消除首次点击卡死！
    NSArray *liveModels = DKInsHomeExtractLiveFeedModels(host);
    if (liveModels.count > 0) {
        [gDKInsHomeOverlay seedFromLiveFeedModels:liveModels];
    }
    __weak UIView *weakHostView = hostView;
    __weak DKInstagramHomeOverlayView *weakOverlay = gDKInsHomeOverlay;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gDKInsHomeVisible) return;
        UIView *hv = weakHostView;
        DKInstagramHomeOverlayView *ov = weakOverlay;
        if (ov && !ov.isHidden) [ov loadIfNeededOrRefresh:NO];
        if (hv) DKInsHomePauseUnderlyingReelsPlayers(hv);
    });
}

static void DKInsHomeResumeVisibleReelsPlayer(UIView *root) {
    if (!root || !root.window) return;
    Class playVCCls = NSClassFromString(@"AWEPlayVideoViewController");
    Class mergeCls = NSClassFromString(@"AWEDPlayerViewController_Merge");
    CGRect winRect = root.window.bounds;
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:root];
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
        if (cur == gDKInsHomeOverlay || cur.isHidden || cur.alpha < 0.02) continue;
        UIResponder *r = cur.nextResponder;
        if ((mergeCls && [r isKindOfClass:mergeCls]) || (playVCCls && [r isKindOfClass:playVCCls])) {
            CGRect inWin = [cur convertRect:cur.bounds toView:root.window];
            CGRect inter = CGRectIntersection(inWin, winRect);
            if (CGRectGetHeight(inter) > CGRectGetHeight(winRect) * 0.45 && [r respondsToSelector:@selector(play)]) {
                @try { [(id)r play]; } @catch (__unused NSException *e) {}
                return;
            }
        }
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
    }
}

void DKInstagramHomeFeedSetVisible(BOOL visible) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramHomeFeedSetVisible(visible); });
        return;
    }
    if (!DKInstagramHomeFeedActive()) {
        visible = NO;
    }
    if (visible && gDKInsHomeVisible && gDKInsHomeOverlay && !gDKInsHomeOverlay.isHidden) {
        // 已处于 INS 首页再次点击 Home：回到顶部或刷新
        [gDKInsHomeOverlay scrollToTopOrRefresh];
        return;
    }
    BOOL wasVisible = gDKInsHomeVisible;
    BOOL changed = (gDKInsHomeVisible != visible);
    gDKInsHomeVisible = visible;
    DKInsHomeMountIfNeeded();
    if (wasVisible && !visible && gDKInsHomeHostVC && gDKInsHomeHostVC.isViewLoaded) {
        DKInsHomeResumeVisibleReelsPlayer(gDKInsHomeHostVC.view);
    }
    if (changed) {
        DKInstagramDockSyncSelection();
        DKInstagramDockRefresh();
    }
}

void DKInstagramHomeFeedRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramHomeFeedRefresh(); });
        return;
    }
    DKInsHomeMountIfNeeded();
}

void DKInstagramHomeFeedRefreshAppearance(void) {
    [gDKInsHomeOverlay refreshAppearanceAndLayout];
}

#pragma mark - 宿主视图与播放器隔离钩子（严格仅在 INS 首页可见时介入）

%hook AWEFeedContainerViewController

- (void)viewDidLoad {
    %orig;
    gDKInsHomeHostVC = self;
    DKInsHomeMountIfNeeded();
}

- (void)viewDidLayoutSubviews {
    %orig;
    gDKInsHomeHostVC = self;
    if (gDKInsHomeOverlay && gDKInsHomeOverlay.superview == self.view) {
        if (!CGRectEqualToRect(gDKInsHomeOverlay.frame, self.view.bounds)) {
            gDKInsHomeOverlay.frame = self.view.bounds;
        }
        if (gDKInsHomeVisible && self.view.subviews.lastObject != gDKInsHomeOverlay) {
            [self.view bringSubviewToFront:gDKInsHomeOverlay];
        }
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    if (gDKInsHomeOverlay) {
        [gDKInsHomeOverlay pauseInlinePlayback];
    }
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    gDKInsHomeHostVC = self;
    if (DKInstagramHomeFeedIsVisible()) {
        DKInsHomeMountIfNeeded();
        [gDKInsHomeOverlay resumeInlinePlaybackIfVisible];
    }
    DKInsHomeUpdateStatusBar();
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    if (!DKInstagramHomeFeedIsVisible()) return %orig;
    BOOL dark = DKInsPageInterfaceStyle(self.viewIfLoaded) == UIUserInterfaceStyleDark;
    return dark ? UIStatusBarStyleLightContent : UIStatusBarStyleDarkContent;
}

- (UIViewController *)childViewControllerForStatusBarStyle {
    if (DKInstagramHomeFeedIsVisible()) return nil;
    return %orig;
}

%end

%group DKInsHomeRootVCHooks
%hook AWEFeedRootViewController

- (UIStatusBarStyle)preferredStatusBarStyle {
    if (!DKInstagramHomeFeedIsVisible()) return %orig;
    BOOL dark = DKInsPageInterfaceStyle(self.viewIfLoaded) == UIUserInterfaceStyleDark;
    return dark ? UIStatusBarStyleLightContent : UIStatusBarStyleDarkContent;
}

- (UIViewController *)childViewControllerForStatusBarStyle {
    if (DKInstagramHomeFeedIsVisible()) return nil;
    return %orig;
}

%end
%end

%group DKInsHomeNativeBatchHooks
%hook AWEFeedTableViewController
- (void)onDataSourceReload {
    %orig;
    if (!DKInstagramHomeFeedIsVisible() || !DKInsHomeIsNativeRecommendation(self)) return;
    __weak AWEFeedTableViewController *weakTable = self;
    __weak DKInstagramHomeOverlayView *weakOverlay = gDKInsHomeOverlay;
    dispatch_async(dispatch_get_main_queue(), ^{
        AWEFeedTableViewController *table = weakTable;
        DKInstagramHomeOverlayView *overlay = weakOverlay;
        UIView *root = gDKInsHomeHostVC.viewIfLoaded;
        if (!root || overlay != gDKInsHomeOverlay || !DKInstagramHomeFeedIsVisible()
            || overlay.currentSource != DKInsHomeFeedSourceRecommend
            || ![table.viewIfLoaded isDescendantOfView:root]) return;
        [overlay seedFromLiveFeedModels:DKInsHomeNativeModels(table)];
    });
}
%end
%end

%hook AWEPlayVideoViewController

- (void)play {
    if (DKInstagramHomeFeedIsVisible() && self.viewIfLoaded.window
        && gDKInsHomeHostVC && [self.viewIfLoaded isDescendantOfView:gDKInsHomeHostVC.view]) {
        return;
    }
    %orig;
}

%end

%hook AWEDPlayerViewController_Merge

- (void)play {
    if (DKInstagramHomeFeedIsVisible() && self.viewIfLoaded.window
        && gDKInsHomeHostVC && [self.viewIfLoaded isDescendantOfView:gDKInsHomeHostVC.view]) {
        return;
    }
    %orig;
}

%end

%ctor {
    %init;
    Class nativeTable = NSClassFromString(@"AWEFeedTableViewController");
    if (class_getInstanceMethod(nativeTable, @selector(onDataSourceReload))) {
        %init(DKInsHomeNativeBatchHooks);
    }
    if (NSClassFromString(@"AWEFeedRootViewController")) {
        %init(DKInsHomeRootVCHooks);
    }
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *n) {
        if (gDKInsHomeOverlay) [gDKInsHomeOverlay pauseInlinePlayback];
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *n) {
        if (DKInstagramHomeFeedIsVisible()) [gDKInsHomeOverlay resumeInlinePlaybackIfVisible];
    }];
}
