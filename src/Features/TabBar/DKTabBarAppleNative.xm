//
//  DKTabBarAppleNative.xm
//  DYKiller / Dye
//
//  Apple 原生底栏滚动收缩交互实现：
//  1. 严格仅调用 iOS 26+ 公开 API：
//     - UITabBarController.tabBarMinimizeBehavior = UITabBarMinimizeBehaviorOnScrollDown
//     - UIViewController.setContentScrollView:forEdge: (NSDirectionalRectEdgeBottom)
//  2. 严禁自研弹簧物理、速度映射、缩放/阻尼、手势驱动、CADisplayLink、
//     UIViewPropertyAnimator/CASpringAnimation 模拟、手动修改 transform/frame/bounds 或私有 API。
//  3. 完整保存并还原原始属性，确保与 TikTok / SiriAI / 系统圆键 / 关闭模式之间驱动权互斥、即时无污染切换。
//  4. 真实采集抖音宿主架构限制（AWENormalModeTabBarController.tabBarDecoupleEnabled 与隐藏的 AWEFakeTabBar），
//     绝不使用自研动画伪装成 Apple 原生交互。
//

#import "DKTabBarAppleNative.h"
#import "DKTabBarCollapse.h"
#import "DKTabBarPagePan.h"
#import "DKGlassTabBar.h"
#import "DKInstagramStyle.h"
#import "DKVideoFeedTable.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"

@interface DKAppleNativeSavedScroll : NSObject
@property (nonatomic, weak) UIScrollView *originalScrollView;
@end

@implementation DKAppleNativeSavedScroll
@end

static NSMapTable<UITabBarController *, NSNumber *> *gAppleNativeSavedBehaviors = nil;
static NSMapTable<UIViewController *, DKAppleNativeSavedScroll *> *gAppleNativeSavedScrolls = nil;
static __weak UITabBarController *gAppleNativeController = nil;
static __weak UIScrollView *gAppleNativeScrollView = nil;
static NSUInteger gAppleNativeChainCount = 0;

static void DKAppleNativeEnsureTables(void) {
    if (!gAppleNativeSavedBehaviors) {
        gAppleNativeSavedBehaviors = [NSMapTable weakToStrongObjectsMapTable];
    }
    if (!gAppleNativeSavedScrolls) {
        gAppleNativeSavedScrolls = [NSMapTable weakToStrongObjectsMapTable];
    }
}

BOOL DKTabBarAppleNativeAvailable(void) {
    if (@available(iOS 26.0, *)) {
        return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone
            && [UITabBarController instancesRespondToSelector:@selector(setTabBarMinimizeBehavior:)];
    }
    return NO;
}

BOOL DKTabBarAppleNativeActive(void) {
    return DKTabBarCollapseUsesAppleNative(DKTabBarCollapseCurrentSide()) && DKTabBarAppleNativeAvailable();
}

static UIViewController *DKAppleNativeOwningVC(UIView *view) {
    for (UIResponder *r = view.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) {
            return (UIViewController *)r;
        }
    }
    return nil;
}

static UITabBarController *DKAppleNativeFindTabBarController(void) {
    if (gAppleNativeController && gAppleNativeController.viewIfLoaded.window) {
        return gAppleNativeController;
    }
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *w in ws.windows) {
            if (w.isKeyWindow && w.windowLevel == UIWindowLevelNormal) { window = w; break; }
        }
        if (window) break;
    }
    UIViewController *root = window.rootViewController;
    if (!root) return nil;
    NSMutableArray<UIViewController *> *queue = [NSMutableArray arrayWithObject:root];
    NSUInteger steps = 0;
    while (queue.count > 0 && steps++ < 64) {
        UIViewController *vc = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([vc isKindOfClass:UITabBarController.class]) return (UITabBarController *)vc;
        if (vc.childViewControllers.count > 0) [queue addObjectsFromArray:vc.childViewControllers];
    }
    return nil;
}

static void DKAppleNativeRestoreScrollAssociations(void) {
    if (!gAppleNativeSavedScrolls || gAppleNativeSavedScrolls.count == 0) {
        gAppleNativeScrollView = nil;
        gAppleNativeChainCount = 0;
        return;
    }
    if (@available(iOS 15.0, *)) {
        NSArray<UIViewController *> *vcs = gAppleNativeSavedScrolls.keyEnumerator.allObjects;
        for (UIViewController *vc in vcs) {
            DKAppleNativeSavedScroll *saved = [gAppleNativeSavedScrolls objectForKey:vc];
            if ([vc respondsToSelector:@selector(setContentScrollView:forEdge:)]) {
                [vc setContentScrollView:saved.originalScrollView forEdge:NSDirectionalRectEdgeBottom];
            }
        }
    }
    [gAppleNativeSavedScrolls removeAllObjects];
    gAppleNativeScrollView = nil;
    gAppleNativeChainCount = 0;
}

static void DKAppleNativeRestoreAllBehaviors(void) {
    if (@available(iOS 26.0, *)) {
        if (gAppleNativeSavedBehaviors && gAppleNativeSavedBehaviors.count > 0) {
            NSArray<UITabBarController *> *controllers = gAppleNativeSavedBehaviors.keyEnumerator.allObjects;
            for (UITabBarController *tbc in controllers) {
                NSNumber *orig = [gAppleNativeSavedBehaviors objectForKey:tbc];
                if (orig && [tbc respondsToSelector:@selector(setTabBarMinimizeBehavior:)]) {
                    UITabBarMinimizeBehavior behavior = (UITabBarMinimizeBehavior)orig.integerValue;
                    if (tbc.tabBarMinimizeBehavior != behavior) {
                        tbc.tabBarMinimizeBehavior = behavior;
                    }
                }
            }
            [gAppleNativeSavedBehaviors removeAllObjects];
        }
    }
    DKAppleNativeRestoreScrollAssociations();
}

static UIScrollView *DKAppleNativeFindActiveFeedScrollViewInRoot(UIView *root) {
    if (!root) return nil;
    Class feedTableCls = DKVideoFeedTableClass();
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    NSUInteger steps = 0;
    UIScrollView *fallbackScroll = nil;
    while (queue.count > 0 && steps++ < 400) {
        UIView *node = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (node.isHidden || node.alpha <= 0.01) continue;
        if (feedTableCls && [node isKindOfClass:feedTableCls]) {
            UITableView *table = (UITableView *)node;
            BOOL waiting = NO;
            if (table.window && table.scrollEnabled
                && (DKVideoFeedTableIsSelectedRoot(table, &waiting) || waiting)) {
                return table;
            }
        }
        if (!fallbackScroll && [node isKindOfClass:UIScrollView.class]
            && CGRectGetHeight(node.bounds) >= 320.0
            && ((UIScrollView *)node).scrollEnabled) {
            UIScrollView *sv = (UIScrollView *)node;
            if (sv.contentSize.height > CGRectGetHeight(sv.bounds) + 1.0) {
                fallbackScroll = sv;
            }
        }
        if (node.subviews.count > 0) [queue addObjectsFromArray:node.subviews];
    }
    return fallbackScroll;
}

void DKTabBarAppleNativeSyncController(UITabBarController *controller) {
    if (!NSThread.isMainThread) return;
    if (!DKTabBarAppleNativeActive()) {
        DKAppleNativeRestoreAllBehaviors();
        return;
    }
    if (!controller || ![controller isKindOfClass:UITabBarController.class]) return;
    DKAppleNativeEnsureTables();
    gAppleNativeController = controller;

    if (@available(iOS 26.0, *)) {
        if (![gAppleNativeSavedBehaviors objectForKey:controller]) {
            [gAppleNativeSavedBehaviors setObject:@((NSInteger)controller.tabBarMinimizeBehavior)
                                           forKey:controller];
        }
        if (controller.tabBarMinimizeBehavior != UITabBarMinimizeBehaviorOnScrollDown) {
            controller.tabBarMinimizeBehavior = UITabBarMinimizeBehaviorOnScrollDown;
        }
    }

    UIView *selectedRoot = controller.selectedViewController.viewIfLoaded;
    if (selectedRoot) {
        UIScrollView *scrollView = DKAppleNativeFindActiveFeedScrollViewInRoot(selectedRoot);
        if (scrollView) {
            DKTabBarAppleNativeAssociateScrollView(scrollView);
        }
    }
}

void DKTabBarAppleNativeAssociateScrollView(UIScrollView *scrollView) {
    if (!NSThread.isMainThread || !DKTabBarAppleNativeActive()) return;
    if (!scrollView || !scrollView.window) return;

    UIViewController *owner = DKAppleNativeOwningVC(scrollView);
    if (!owner) return;

    UITabBarController *tbc = owner.tabBarController ?: DKTabBarControllerForView(scrollView);
    if (!tbc) return;

    DKAppleNativeEnsureTables();
    if (@available(iOS 26.0, *)) {
        if (![gAppleNativeSavedBehaviors objectForKey:tbc]) {
            [gAppleNativeSavedBehaviors setObject:@((NSInteger)tbc.tabBarMinimizeBehavior)
                                           forKey:tbc];
        }
        if (tbc.tabBarMinimizeBehavior != UITabBarMinimizeBehaviorOnScrollDown) {
            tbc.tabBarMinimizeBehavior = UITabBarMinimizeBehaviorOnScrollDown;
        }
    }
    gAppleNativeController = tbc;

    if (gAppleNativeScrollView != scrollView) {
        DKAppleNativeRestoreScrollAssociations();
    }

    NSUInteger boundCount = 0;
    if (@available(iOS 15.0, *)) {
        UIViewController *vc = owner;
        NSUInteger depth = 0;
        while (vc && vc != tbc && depth++ < 12) {
            if ([vc respondsToSelector:@selector(setContentScrollView:forEdge:)]
                && [vc respondsToSelector:@selector(contentScrollViewForEdge:)]) {
                if (![gAppleNativeSavedScrolls objectForKey:vc]) {
                    DKAppleNativeSavedScroll *saved = [DKAppleNativeSavedScroll new];
                    saved.originalScrollView = [vc contentScrollViewForEdge:NSDirectionalRectEdgeBottom];
                    [gAppleNativeSavedScrolls setObject:saved forKey:vc];
                }
                if ([vc contentScrollViewForEdge:NSDirectionalRectEdgeBottom] != scrollView) {
                    [vc setContentScrollView:scrollView forEdge:NSDirectionalRectEdgeBottom];
                }
                boundCount++;
            }
            vc = vc.parentViewController;
        }
    }
    gAppleNativeScrollView = scrollView;
    gAppleNativeChainCount = boundCount;
}

void DKTabBarAppleNativeRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKTabBarAppleNativeRefresh(); });
        return;
    }
    if (!DKTabBarAppleNativeActive()) {
        DKAppleNativeRestoreAllBehaviors();
        return;
    }
    UITabBarController *tbc = DKAppleNativeFindTabBarController();
    if (tbc) {
        DKTabBarAppleNativeSyncController(tbc);
    }
}

void DKTabBarAppleNativeSetMinimized(BOOL minimized) {
    if (!NSThread.isMainThread || !DKTabBarAppleNativeActive()) return;
    if (DKInstagramBottomDockActive()) {
        DKInstagramDockSetAppleNativeMinimized(minimized);
    } else if (DKGlassTabBarActive()) {
        DKGlassTabBarSetCollapsed(minimized);
    }
}

static id DKAppleNativeSafeKVC(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    @try {
        return [obj valueForKey:key];
    } @catch (__unused NSException *e) {
        return nil;
    }
}

NSString *DKTabBarAppleNativeStatus(void) {
    BOOL avail = DKTabBarAppleNativeAvailable();
    BOOL active = DKTabBarAppleNativeActive();
    UITabBarController *tbc = gAppleNativeController ?: DKAppleNativeFindTabBarController();
    NSInteger behaviorVal = -1;
    if (@available(iOS 26.0, *)) {
        if (tbc && [tbc respondsToSelector:@selector(tabBarMinimizeBehavior)]) {
            behaviorVal = (NSInteger)tbc.tabBarMinimizeBehavior;
        }
    }
    UITabBar *nativeBar = tbc.tabBar;
    NSNumber *decoupled = DKAppleNativeSafeKVC(tbc, @"tabBarDecoupleEnabled");
    UIView *aweBar = DKAppleNativeSafeKVC(tbc, @"awe_tabBar");
    BOOL usingCustomDock = DKInstagramBottomDockActive() || DKGlassTabBarActive();
    BOOL managedHostReady = DKInstagramBottomDockActive()
        ? (DKInstagramDockCollapsePlatter() != nil)
        : (DKGlassTabBarCollapsePlatter() != nil);
    BOOL managedMinimized = DKInstagramBottomDockActive()
        ? (DKInstagramDockCollapsedHitView() != nil)
        : (DKGlassTabBarCollapsedHitView() != nil);

    return [NSString stringWithFormat:
            @"Apple原生交互: available=%d active=%d behavior=%ld(OnScrollDown=2) "
            @"tbc=%@ nativeTabBar=%@(hidden=%d) decoupled=%@ aweBar=%@ "
            @"scrollView=%@ vcChain=%lu customDock=%d managedHostReady=%d minimized=%d",
            avail ? 1 : 0,
            active ? 1 : 0,
            (long)behaviorVal,
            tbc ? NSStringFromClass(tbc.class) : @"(nil)",
            nativeBar ? NSStringFromClass(nativeBar.class) : @"(nil)",
            nativeBar.isHidden ? 1 : 0,
            decoupled ? (decoupled.boolValue ? @"YES" : @"NO") : @"unknown",
            aweBar ? NSStringFromClass(aweBar.class) : @"(nil)",
            gAppleNativeScrollView ? NSStringFromClass(gAppleNativeScrollView.class) : @"(nil)",
            (unsigned long)gAppleNativeChainCount,
            usingCustomDock ? 1 : 0,
            managedHostReady ? 1 : 0,
            managedMinimized ? 1 : 0];
}

#pragma mark - 非动画公开容器关联 Hooks

%group DKTabBarAppleNativeHooks

%hook AWENormalModeTabBarController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (DKTabBarAppleNativeActive()) {
        DKTabBarAppleNativeSyncController((UITabBarController *)self);
    }
}

- (void)setSelectedIndex:(NSUInteger)selectedIndex {
    %orig;
    if (DKTabBarAppleNativeActive()) {
        DKTabBarAppleNativeSetMinimized(NO);
        DKTabBarAppleNativeSyncController((UITabBarController *)self);
    }
}

- (void)setSelectedViewController:(__kindof UIViewController *)selectedViewController {
    %orig;
    if (DKTabBarAppleNativeActive()) {
        DKTabBarAppleNativeSetMinimized(NO);
        DKTabBarAppleNativeSyncController((UITabBarController *)self);
    }
}

%end

%hook AWEFeedTableView

- (void)didMoveToWindow {
    %orig;
    if (self.window && DKTabBarAppleNativeActive()) {
        BOOL waiting = NO;
        if (DKVideoFeedTableIsSelectedRoot((UITableView *)self, &waiting) || waiting) {
            DKTabBarAppleNativeAssociateScrollView((UIScrollView *)self);
        }
    }
}

%end

%end

%ctor {
    if (DKTabBarAppleNativeAvailable()) {
        %init(DKTabBarAppleNativeHooks);
    }
}
