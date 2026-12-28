//
//  DKContextSearchRouter.m
//  DYKiller / Dye
//
//  全局上下文搜索路由器实现。
//

#import "DKContextSearchRouter.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKInstagramStyle.h"
#import "DouyinHeaders.h"

#import <objc/message.h>
#import <objc/runtime.h>

static DKContextSearchGuard gDKSearchGuard = { -10.0, 0.45, 0, DKSearchContextUnknown, DKSearchRouteTierNone };

// 弱引用表：记录真实挂载的原生搜索按钮/组件（避免重复 Hook）
static NSHashTable<UIView *> *gDKSelfProfileSearchViews = nil;
static NSHashTable<UIView *> *gDKOtherProfileSearchViews = nil;
static NSHashTable *gDKMessageSearchComponents = nil;

// 搜索前状态快照（用于返回后无损恢复滚动位置与 Dock 选中态）
static __weak UIScrollView *gDKPreSearchScrollView = nil;
static CGPoint gDKPreSearchContentOffset = { 0.0, 0.0 };
static BOOL gDKHasPreSearchScroll = NO;
static BOOL gDKHasPreSearchTab = NO;

// 诊断统计
static NSUInteger gDKSearchTriggerCount = 0;
static NSUInteger gDKSearchBlockedCount = 0;
static NSString *gDKSearchLastDetail = @"none";

static id DKSafeVal(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    @try {
        return [obj valueForKey:key];
    } @catch (__unused NSException *e) {
        return nil;
    }
}

static BOOL DKSafeBool(id obj, SEL sel, BOOL *okOut) {
    if (okOut) *okOut = NO;
    if (!obj || !sel || ![obj respondsToSelector:sel]) return NO;
    Method m = class_getInstanceMethod(object_getClass(obj), sel);
    if (!m) return NO;
    char ret[16] = {0};
    method_getReturnType(m, ret, sizeof(ret));
    if (ret[0] != 'B' && ret[0] != 'c') return NO;
    if (okOut) *okOut = YES;
    return ((BOOL (*)(id, SEL))objc_msgSend)(obj, sel);
}

static UIWindow *DKSearchActiveWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ws.windows) {
            if (w.isKeyWindow && !w.isHidden && w.windowLevel == UIWindowLevelNormal) return w;
        }
        for (UIWindow *w in ws.windows) {
            if (!w.isHidden && w.windowLevel == UIWindowLevelNormal) return w;
        }
    }
    return nil;
}

static BOOL DKViewIsVisiblyOnScreen(UIView *view, UIWindow *window) {
    if (!view || !window || view.window != window) return NO;
    if (view.isHidden || view.alpha < 0.01) return NO;
    if (CGRectGetWidth(view.bounds) < 1.0 || CGRectGetHeight(view.bounds) < 1.0) return NO;
    CGRect inWin = [view convertRect:view.bounds toView:window];
    return CGRectIntersectsRect(inWin, window.bounds);
}

static BOOL DKClassNameContainsAny(id obj, NSArray<NSString *> *tokens) {
    if (!obj) return NO;
    NSString *name = NSStringFromClass(object_getClass(obj));
    if (!name.length) return NO;
    for (NSString *t in tokens) {
        if ([name rangeOfString:t options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }
    return NO;
}

/// 从根控制器递归定位当前最上层可见且有效的业务控制器链（自顶向下收集）。
static void DKCollectVisibleVCs(UIViewController *vc,
                                UIWindow *window,
                                NSMutableArray<UIViewController *> *chain,
                                int depth) {
    if (!vc || depth <= 0 || [chain containsObject:vc]) return;
    [chain addObject:vc];

    UIViewController *presented = vc.presentedViewController;
    if (presented && !presented.isBeingDismissed) {
        DKCollectVisibleVCs(presented, window, chain, depth - 1);
        return;
    }
    if ([vc isKindOfClass:UINavigationController.class]) {
        UIViewController *top = ((UINavigationController *)vc).topViewController;
        if (top) DKCollectVisibleVCs(top, window, chain, depth - 1);
        return;
    }
    if ([vc isKindOfClass:UITabBarController.class]) {
        UIViewController *sel = ((UITabBarController *)vc).selectedViewController;
        if (sel) DKCollectVisibleVCs(sel, window, chain, depth - 1);
        return;
    }
    // AWEFeedContainerViewController 优先沿 currentViewController 下钻，避免扫描离屏兄弟频道。
    id currentChild = DKSafeVal(vc, @"currentViewController");
    if ([currentChild isKindOfClass:UIViewController.class] && currentChild != vc) {
        DKCollectVisibleVCs((UIViewController *)currentChild, window, chain, depth - 1);
        return;
    }
    // 个人主页容器沿当前选中子 Tab 下钻（识别商品橱窗等子页）
    id tabContainer = DKSafeVal(vc, @"tabContainerSectionController");
    if (tabContainer && [tabContainer respondsToSelector:@selector(tabContentViewController)]) {
        id tabVC = ((id (*)(id, SEL))objc_msgSend)(tabContainer, @selector(tabContentViewController));
        if ([tabVC isKindOfClass:UIViewController.class] && tabVC != vc) {
            DKCollectVisibleVCs((UIViewController *)tabVC, window, chain, depth - 1);
            return;
        }
    }
    for (UIViewController *child in vc.childViewControllers) {
        if (child.isViewLoaded && DKViewIsVisiblyOnScreen(child.view, window)) {
            DKCollectVisibleVCs(child, window, chain, depth - 1);
        }
    }
}

static BOOL DKProfileVCIsCurrentUser(UIViewController *vc) {
    if (!vc) return NO;
    BOOL ok = NO;
    BOOL mine = DKSafeBool(vc, NSSelectorFromString(@"isCurrentUser"), &ok);
    if (ok) return mine;
    id ctx = DKSafeVal(vc, @"profileContext") ?: DKSafeVal(vc, @"context");
    if (ctx) {
        mine = DKSafeBool(ctx, @selector(isCurrentUser), &ok);
        if (ok) return mine;
    }
    BOOL inHome = DKSafeBool(vc, NSSelectorFromString(@"isInUserHomePage"), &ok);
    if (ok) return inHome;
    // 若仍在底部「我」Tab 且导航栈未压入他人主页，属于自己的主页
    UINavigationController *nav = vc.navigationController;
    if (nav && nav.viewControllers.count > 1 && nav.topViewController == vc) {
        return NO;
    }
    return DKInsCurrentActiveBottomTab() == DKInsBottomTabProfile;
}

static DKSearchContextSignals DKInspectLiveContext(UIWindow *window,
                                                   NSArray<UIViewController *> **visibleChainOut) {
    DKSearchContextSignals s = {0};
    NSMutableArray<UIViewController *> *chain = [NSMutableArray array];
    UIViewController *root = window.rootViewController;
    if (root) DKCollectVisibleVCs(root, window, chain, 12);
    if (visibleChainOut) *visibleChainOut = chain;

    Class searchVCCls = NSClassFromString(@"AWESearchViewController");
    Class dcVCCls = NSClassFromString(@"AWEFeedNewDoubleColumnViewController");
    Class dcListCls = NSClassFromString(@"AWEDCFeedListViewController");
    Class mvVCCls = NSClassFromString(@"AWENewMVChannelViewController");
    Class feedTableCls = NSClassFromString(@"AWEFeedTableViewController");
    Class followVCCls = NSClassFromString(@"AWEFollowContainerViewController");
    Class friendsVCCls = NSClassFromString(@"AFDContainerViewController");
    Class profileBaseCls = NSClassFromString(@"AWEProfileBaseContainerViewController");
    Class mallBaseCls = NSClassFromString(@"AWEECMallBaseViewController");
    Class mallNewCls = NSClassFromString(@"AWEECNewMallViewController");
    Class mallBottomCls = NSClassFromString(@"AWEECNewBottomMallViewController");

    for (UIViewController *vc in chain) {
        if (vc.transitionCoordinator != nil || vc.isBeingPresented || vc.isBeingDismissed) {
            s.isTransitioning = 1;
        }
        if ((searchVCCls && [vc isKindOfClass:searchVCCls])
            || DKClassNameContainsAny(vc, @[ @"AWESearchViewController", @"AWESearchResultViewController", @"AWESearchMiddle" ])) {
            s.hasActiveModalSearch = 1;
        }
        if ([vc isKindOfClass:UIAlertController.class]) {
            s.hasBlockingModal = 1;
        }
    }

    // 自最顶层可见控制器向根遍历，确保压栈后的他人主页/商品橱窗优先级高于底层 TabBar。
    for (NSInteger i = (NSInteger)chain.count - 1; i >= 0; i--) {
        UIViewController *vc = chain[(NSUInteger)i];
        if ((mallBaseCls && [vc isKindOfClass:mallBaseCls])
            || (mallNewCls && [vc isKindOfClass:mallNewCls])
            || (mallBottomCls && [vc isKindOfClass:mallBottomCls])
            || DKClassNameContainsAny(vc, @[ @"Showcase", @"GoodsList", @"ShopWindow", @"StoreWindow", @"ECShop", @"ECommerceWindow" ])) {
            s.hasShowcaseOrMall = 1;
            break;
        }
        if ((profileBaseCls && [vc isKindOfClass:profileBaseCls])
            || DKClassNameContainsAny(vc, @[ @"AWEUserHomeViewController", @"AWEProfileViewController", @"AWEUserProfileViewController" ])) {
            s.hasProfilePage = 1;
            s.profileIsCurrentUser = DKProfileVCIsCurrentUser(vc) ? 1 : 0;
            break;
        }
        if (DKClassNameContainsAny(vc, @[ @"AWEIMMessageTab", @"IMChatList", @"AWENotificationContainer", @"MessageListViewController" ])) {
            s.hasMessagesPage = 1;
            break;
        }
        if ((dcVCCls && [vc isKindOfClass:dcVCCls])
            || (dcListCls && [vc isKindOfClass:dcListCls])
            || (mvVCCls && [vc isKindOfClass:mvVCCls])) {
            s.hasDoubleColumnFeed = 1;
            break;
        }
        if (followVCCls && [vc isKindOfClass:followVCCls]) {
            s.hasFollowFeed = 1;
            break;
        }
        if ((friendsVCCls && [vc isKindOfClass:friendsVCCls])
            || (feedTableCls && [vc isKindOfClass:feedTableCls])) {
            NSString *ref = DKSafeVal(vc, @"referString");
            if ([ref isKindOfClass:NSString.class]
                && ([ref isEqualToString:@"homepage_follow"] || [ref isEqualToString:@"homepage_concern"])) {
                s.hasFollowFeed = 1;
            } else {
                s.hasReelsVideoFeed = 1;
            }
            break;
        }
    }

    // 若仍在根 Tab 层且尚未由叶子 VC 命中，结合真实原生页面状态补齐（绝不只看下标）。
    if (!s.hasShowcaseOrMall && !s.hasProfilePage && !s.hasMessagesPage
        && !s.hasDoubleColumnFeed && !s.hasFollowFeed && !s.hasReelsVideoFeed) {
        if (DKInsIsOnDoubleColumnHome()) {
            s.hasDoubleColumnFeed = 1;
        } else {
            DKInsBottomTab tab = DKInsCurrentActiveBottomTab();
            if (tab == DKInsBottomTabDirect) s.hasMessagesPage = 1;
            else if (tab == DKInsBottomTabProfile) { s.hasProfilePage = 1; s.profileIsCurrentUser = 1; }
            else if (tab == DKInsBottomTabReels) s.hasReelsVideoFeed = 1;
        }
    }
    return s;
}

#pragma mark - 真实原生搜索入口定位（禁止坐标模拟点击）

static BOOL DKViewLooksLikeSearchTrigger(UIView *view) {
    if ([view isKindOfClass:UISearchBar.class]) return YES;
    NSString *cls = NSStringFromClass(view.class);
    if ([cls isEqualToString:@"AWEHPDiscoverFeedEntranceView"]) return YES;
    BOOL nameMatch = ([cls rangeOfString:@"Search" options:NSCaseInsensitiveSearch].location != NSNotFound)
        && ([cls rangeOfString:@"Button" options:NSCaseInsensitiveSearch].location != NSNotFound
            || [cls rangeOfString:@"Bar" options:NSCaseInsensitiveSearch].location != NSNotFound
            || [cls rangeOfString:@"Entrance" options:NSCaseInsensitiveSearch].location != NSNotFound
            || [cls rangeOfString:@"Icon" options:NSCaseInsensitiveSearch].location != NSNotFound
            || [cls rangeOfString:@"Item" options:NSCaseInsensitiveSearch].location != NSNotFound
            || [view isKindOfClass:UIControl.class]
            || view.gestureRecognizers.count > 0);
    if (nameMatch) return YES;

    // 消息列表的容器可能在读取无障碍名称时整合子项文本。只查询有动作的候选。
    if (![view isKindOfClass:UIControl.class] && !view.gestureRecognizers.count) return NO;
    NSString *a11y = view.accessibilityLabel;
    return a11y.length > 0 && a11y.length <= 16
        && ([a11y containsString:@"搜索"] || [a11y.lowercaseString containsString:@"search"]);
}

static UIView *DKFindNativeSearchViewInRoot(UIView *root, UIWindow *window, int depth,
                                             NSHashTable<UIView *> *missedRoots) {
    if (depth <= 0 || root.isHidden || root.alpha < 0.01 || [missedRoots containsObject:root]) return nil;
    // 排除我们自己的 Instagram Dock（避免递归点到 Dock 放大镜）
    if (root == DKInstagramDockViewCurrent()) return nil;
    if (DKViewLooksLikeSearchTrigger(root) && DKViewIsVisiblyOnScreen(root, window)) {
        // 避免误触页面中部的非导航广告大卡片
        CGRect inWin = [root convertRect:root.bounds toView:window];
        if (CGRectGetHeight(inWin) <= 96.0 && CGRectGetMinY(inWin) < CGRectGetHeight(window.bounds) * 0.45) {
            return root;
        }
    }
    for (UIView *sub in root.subviews) {
        UIView *found = DKFindNativeSearchViewInRoot(sub, window, depth - 1, missedRoots);
        if (found) return found;
    }
    return nil;
}

static BOOL DKTriggerRegisteredProfileSearch(BOOL wantSelf, UIWindow *window, NSString **methodOut) {
    NSHashTable<UIView *> *table = wantSelf ? gDKSelfProfileSearchViews : gDKOtherProfileSearchViews;
    for (UIView *v in table.allObjects) {
        if (!v || v.window != window) continue;
        // 即使被用户设置「隐藏」成透明（非移除），仍通过原生 Control/Gesture 目标动作触发，绝不模拟坐标点击。
        if (DKInsInvokeNativeTapOnView(v)) {
            if (methodOut) *methodOut = wantSelf
                ? @"AWEProfileNavSearchItemController(self).tap"
                : @"AWEProfileNavSearchItemController(other).tap";
            return YES;
        }
    }
    return NO;
}

static BOOL DKTriggerRegisteredMessageSearch(UIWindow *window, NSString **methodOut) {
    for (id comp in gDKMessageSearchComponents.allObjects) {
        if (!comp) continue;
        UIView *v = DKSafeVal(comp, @"navigationItemView")
            ?: DKSafeVal(comp, @"searchView")
            ?: DKSafeVal(comp, @"view");
        if ([v isKindOfClass:UIView.class] && v.window == window && DKInsInvokeNativeTapOnView(v)) {
            if (methodOut) *methodOut = @"AWEIMMessageTabSearchComponent.view.tap";
            return YES;
        }
        NSArray<NSString *> *sels = @[ @"onSearchButtonClicked", @"didClickSearchButton", @"handleSearchTap", @"onTap" ];
        for (NSString *selName in sels) {
            SEL sel = NSSelectorFromString(selName);
            if ([comp respondsToSelector:sel]) {
                Method m = class_getInstanceMethod(object_getClass(comp), sel);
                if (m && method_getNumberOfArguments(m) == 2) {
                    ((void (*)(id, SEL))objc_msgSend)(comp, sel);
                    if (methodOut) *methodOut = [NSString stringWithFormat:@"AWEIMMessageTabSearchComponent.%@", selName];
                    return YES;
                }
            }
        }
    }
    return NO;
}

static BOOL DKTriggerSearchViewInVisibleVCs(NSArray<UIViewController *> *chain,
                                            UIWindow *window,
                                            NSString **methodOut) {
    // 子控制器已用完整深度查过的空分支，父控制器从同一节点只能查得更浅。
    // 仅在本次点击内复用，保留父级导航栏、同级分支及新挂载入口的查找机会。
    NSHashTable<UIView *> *missedRoots = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    for (NSInteger i = (NSInteger)chain.count - 1; i >= 0; i--) {
        UIViewController *vc = chain[(NSUInteger)i];
        UIView *root = vc.viewIfLoaded;
        if (root.window != window) continue;
        UIView *trigger = DKFindNativeSearchViewInRoot(root, window, 7, missedRoots);
        if (!trigger) {
            [missedRoots addObject:root];
            continue;
        }
        if ([trigger isKindOfClass:UISearchBar.class]) {
            if ([trigger becomeFirstResponder]) {
                if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.UISearchBar", NSStringFromClass(vc.class)];
                return YES;
            }
        }
        if (DKInsInvokeNativeTapOnView(trigger)) {
            if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@.tap",
                                         NSStringFromClass(vc.class), NSStringFromClass(trigger.class)];
            return YES;
        }
    }
    return NO;
}

static BOOL DKTriggerHomeDiscoverEntrance(UIWindow *window, NSString **methodOut) {
    UITabBarController *tabs = DKInsFindActiveTabBarController();
    Class feedCls = NSClassFromString(@"AWEFeedContainerViewController");
    if (!tabs || !feedCls) return NO;
    // 查找首页顶栏 AWEHPDiscoverFeedEntranceView（即使隐藏了顶栏搜索图标，原生手势目标仍在）
    UIViewController *feedVC = nil;
    NSMutableArray<UIViewController *> *stack = [NSMutableArray arrayWithObject:tabs];
    while (stack.count > 0) {
        UIViewController *cur = stack.lastObject;
        [stack removeLastObject];
        if ([cur isKindOfClass:feedCls]) { feedVC = cur; break; }
        for (UIViewController *c in cur.childViewControllers) [stack addObject:c];
    }
    if (!feedVC) return NO;
    AWEFeedTopBarContainer *topBar = ((AWEFeedContainerViewController *)feedVC).topBarContainer;
    UIView *discoverSlot = topBar.discoverEntranceContentView ?: DKSafeVal(topBar, @"discoverEntranceView");
    if (!discoverSlot || discoverSlot.window != window) return NO;
    if (DKInsInvokeNativeTapOnView(discoverSlot)) {
        if (methodOut) *methodOut = @"AWEHPDiscoverFeedEntranceView.tap";
        return YES;
    }
    return NO;
}

static BOOL DKTriggerModuleSelectorInChain(NSArray<UIViewController *> *chain, NSString **methodOut) {
    SEL navSearchSel = NSSelectorFromString(@"onNavigationBarSearchButtonClick");
    for (NSInteger i = (NSInteger)chain.count - 1; i >= 0; i--) {
        UIViewController *vc = chain[(NSUInteger)i];
        if ([vc respondsToSelector:navSearchSel]) {
            Method m = class_getInstanceMethod(object_getClass(vc), navSearchSel);
            if (m && method_getNumberOfArguments(m) == 2) {
                ((void (*)(id, SEL))objc_msgSend)(vc, navSearchSel);
                if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.onNavigationBarSearchButtonClick",
                                             NSStringFromClass(vc.class)];
                return YES;
            }
        }
    }
    return NO;
}

static BOOL DKTriggerGlobalRouterFallback(NSString **methodOut) {
    Class routerCls = NSClassFromString(@"AWERouter");
    if (!routerCls) return NO;
    for (NSString *selName in @[ @"transferToURLString:", @"openURLString:" ]) {
        SEL sel = NSSelectorFromString(selName);
        if ([routerCls respondsToSelector:sel]) {
            ((void (*)(id, SEL, id))objc_msgSend)(routerCls, sel, @"aweme://search");
            if (methodOut) *methodOut = [NSString stringWithFormat:@"AWERouter.%@(aweme://search)", selName];
            return YES;
        }
    }
    return NO;
}

static UIScrollView *DKFindPrimaryScrollViewInChain(NSArray<UIViewController *> *chain, UIWindow *window) {
    for (NSInteger i = (NSInteger)chain.count - 1; i >= 0; i--) {
        UIViewController *vc = chain[(NSUInteger)i];
        id cv = DKSafeVal(vc, @"collectionView");
        if ([cv isKindOfClass:UIScrollView.class] && ((UIScrollView *)cv).window == window) {
            return (UIScrollView *)cv;
        }
        id tv = DKSafeVal(vc, @"tableView");
        if ([tv isKindOfClass:UIScrollView.class] && ((UIScrollView *)tv).window == window) {
            return (UIScrollView *)tv;
        }
    }
    return nil;
}

#pragma mark - 对外接口

void DKContextSearchRegisterProfileSearchView(UIView *view, BOOL isCurrentUser) {
    if (![view isKindOfClass:UIView.class]) return;
    if (!gDKSelfProfileSearchViews) gDKSelfProfileSearchViews = [NSHashTable weakObjectsHashTable];
    if (!gDKOtherProfileSearchViews) gDKOtherProfileSearchViews = [NSHashTable weakObjectsHashTable];
    if (isCurrentUser) [gDKSelfProfileSearchViews addObject:view];
    else [gDKOtherProfileSearchViews addObject:view];
}

void DKContextSearchRegisterMessageSearchComponent(id component) {
    if (!component) return;
    if (!gDKMessageSearchComponents) gDKMessageSearchComponents = [NSHashTable weakObjectsHashTable];
    [gDKMessageSearchComponents addObject:component];
}

DKSearchPageContext DKContextSearchCurrentContext(void) {
    UIWindow *window = DKSearchActiveWindow();
    if (!window) return DKSearchContextUnknown;
    DKSearchContextSignals signals = DKInspectLiveContext(window, NULL);
    return DKContextSearchResolve(signals);
}

BOOL DKContextSearchTrigger(void) {
    UIWindow *window = DKSearchActiveWindow();
    if (!window) return NO;

    NSArray<UIViewController *> *chain = nil;
    DKSearchContextSignals signals = DKInspectLiveContext(window, &chain);
    NSTimeInterval now = CACurrentMediaTime();

    if (!DKContextSearchCanTrigger(&gDKSearchGuard, signals, now)) {
        gDKSearchBlockedCount++;
        return NO;
    }

    DKSearchPageContext ctx = DKContextSearchResolve(signals);
    DKContextSearchMarkBegin(&gDKSearchGuard, ctx, now);

    // 记录原页面滚动位置，返回时从宿主实时同步底栏选中态。
    gDKHasPreSearchTab = YES;
    UIScrollView *scroll = DKFindPrimaryScrollViewInChain(chain, window);
    gDKPreSearchScrollView = scroll;
    gDKHasPreSearchScroll = (scroll != nil);
    if (scroll) gDKPreSearchContentOffset = scroll.contentOffset;

    BOOL routed = NO;
    BOOL triedHome = NO;
    DKSearchRouteTier usedTier = DKSearchRouteTierNone;
    NSString *method = nil;

    // 第一优先级：当前页面原生搜索入口
    switch (ctx) {
        case DKSearchContextSelfProfile:
            routed = DKTriggerRegisteredProfileSearch(YES, window, &method)
                  || DKTriggerSearchViewInVisibleVCs(chain, window, &method);
            break;
        case DKSearchContextOtherProfile:
            routed = DKTriggerRegisteredProfileSearch(NO, window, &method)
                  || DKTriggerSearchViewInVisibleVCs(chain, window, &method);
            break;
        case DKSearchContextMessages:
            routed = DKTriggerRegisteredMessageSearch(window, &method)
                  || DKTriggerSearchViewInVisibleVCs(chain, window, &method);
            break;
        case DKSearchContextShowcaseMall:
            routed = DKTriggerSearchViewInVisibleVCs(chain, window, &method);
            break;
        case DKSearchContextHomeDoubleColumn:
        case DKSearchContextReels:
        case DKSearchContextFollow:
            triedHome = YES;
            routed = DKTriggerHomeDiscoverEntrance(window, &method)
                  || DKTriggerSearchViewInVisibleVCs(chain, window, &method);
            break;
        default:
            routed = DKTriggerSearchViewInVisibleVCs(chain, window, &method);
            break;
    }
    if (routed) {
        usedTier = DKSearchRouteTierNativeEntrance;
    }

    // 第二优先级：当前业务模块原生搜索 selector
    if (!routed) {
        if (DKTriggerModuleSelectorInChain(chain, &method)) {
            routed = YES;
            usedTier = DKSearchRouteTierModuleRoute;
        }
    }

    // 第三优先级：抖音全局搜索兜底（不得调用不存在的页面搜索方法）
    if (!routed) {
        if ((!triedHome && DKTriggerHomeDiscoverEntrance(window, &method)) || DKTriggerGlobalRouterFallback(&method)) {
            routed = YES;
            usedTier = DKSearchRouteTierGlobalFallback;
        }
    }

    DKContextSearchMarkFinish(&gDKSearchGuard, usedTier);
    if (routed) {
        gDKSearchTriggerCount++;
        gDKSearchLastDetail = [NSString stringWithFormat:@"ctx=%s tier=%s via=%@",
                               DKContextSearchName(ctx),
                               DKContextSearchTierName(usedTier),
                               method ?: @"unknown"];
    }
    return routed;
}

void DKContextSearchDidDismissSearch(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKContextSearchDidDismissSearch(); });
        return;
    }
    gDKSearchGuard.inFlight = 0;
    if (gDKHasPreSearchScroll) {
        UIScrollView *scroll = gDKPreSearchScrollView;
        CGPoint saved = gDKPreSearchContentOffset;
        gDKHasPreSearchScroll = NO;
        gDKPreSearchScrollView = nil;
        if (scroll && scroll.window && fabs(scroll.contentOffset.y - saved.y) > 2.0
            && saved.y >= -scroll.adjustedContentInset.top
            && saved.y <= MAX(0.0, scroll.contentSize.height - CGRectGetHeight(scroll.bounds) + scroll.adjustedContentInset.bottom)) {
            [scroll setContentOffset:saved animated:NO];
        }
    }
    if (gDKHasPreSearchTab) {
        gDKHasPreSearchTab = NO;
        DKInstagramDockSyncSelection();
        DKInstagramTopBarSyncChannelState();
    }
}

NSString *DKContextSearchDiagnostics(void) {
    return [NSString stringWithFormat:@"ContextSearch: triggers=%lu blocked=%lu last=[%@] curCtx=%s",
            (unsigned long)gDKSearchTriggerCount,
            (unsigned long)gDKSearchBlockedCount,
            gDKSearchLastDetail ?: @"none",
            DKContextSearchName(DKContextSearchCurrentContext())];
}
