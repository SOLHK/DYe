//
//  DKInstagramRuntimeBridge.m
//  DYKiller / Dye
//
//  所有 Instagram Reels 按钮的真实原生路由与功能桥接实现（严格禁止空壳按钮与伪交互）。
//

#import "DKInstagramRuntimeBridge.h"
#import "DKFeedHorizontalWake.h"
#import "DKTabBarPagePan.h"
#import "DKTabBarRemoval.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"

#import <objc/message.h>
#import <objc/runtime.h>

@implementation DKInsAuthorSnapshot
@end

#pragma mark - 诊断计数

static NSUInteger gInsHitPublish = 0;
static NSUInteger gInsHitHome = 0;
static NSUInteger gInsHitReels = 0;
static NSUInteger gInsHitFriends = 0;
static NSUInteger gInsHitDirect = 0;
static NSUInteger gInsHitSearch = 0;
static NSUInteger gInsHitProfile = 0;
static NSUInteger gInsHitRepost = 0;
static NSUInteger gInsHitFollow = 0;
static NSUInteger gInsHitAuthorProfile = 0;
static NSUInteger gInsHitMusicDetail = 0;
static NSString *gInsLastRepostMethod = @"none";
static NSString *gInsLastFollowMethod = @"none";
static NSString *gInsLastSearchMethod = @"none";

#pragma mark - 安全 KVC / 视图查找工具

static id DKInsSafeValue(id object, NSString *key) {
    if (!object || key.length == 0) return nil;
    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *e) {
        return nil;
    }
}

static NSString *DKInsSafeString(id object, NSString *key) {
    id val = DKInsSafeValue(object, key);
    if (![val isKindOfClass:NSString.class]) return nil;
    NSString *trimmed = [(NSString *)val stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return trimmed.length > 0 ? trimmed : nil;
}

static long long DKInsSafeLongLong(id object, NSString *key, BOOL *foundOut) {
    if (foundOut) *foundOut = NO;
    if (!object || key.length == 0) return 0;
    SEL sel = NSSelectorFromString(key);
    if (![object respondsToSelector:sel]) return 0;
    id val = DKInsSafeValue(object, key);
    if ([val respondsToSelector:@selector(longLongValue)]) {
        if (foundOut) *foundOut = YES;
        return [val longLongValue];
    }
    return 0;
}

static UIWindow *DKInsActiveKeyWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *w in ws.windows) {
            if (w.windowLevel == UIWindowLevelNormal && !w.isHidden && w.alpha > 0.01 && w.isKeyWindow) {
                return w;
            }
        }
        for (UIWindow *w in ws.windows) {
            if (w.windowLevel == UIWindowLevelNormal && !w.isHidden && w.alpha > 0.01) {
                return w;
            }
        }
    }
    return nil;
}

static UIView *DKInsFindViewOfClass(UIView *root, Class cls, NSUInteger maxDepth) {
    if (!root || !cls) return nil;
    if ([root isKindOfClass:cls]) return root;
    if (maxDepth == 0) return nil;
    for (UIView *sub in root.subviews) {
        UIView *found = DKInsFindViewOfClass(sub, cls, maxDepth - 1);
        if (found) return found;
    }
    return nil;
}

static UIViewController *DKInsFindChildVCOfClass(UIViewController *root, Class cls, NSUInteger maxDepth) {
    if (!root || !cls) return nil;
    if ([root isKindOfClass:cls]) return root;
    if (maxDepth == 0) return nil;
    if ([root isKindOfClass:UINavigationController.class]) {
        UINavigationController *nav = (UINavigationController *)root;
        for (UIViewController *vc in nav.viewControllers) {
            UIViewController *found = DKInsFindChildVCOfClass(vc, cls, maxDepth - 1);
            if (found) return found;
        }
    }
    if ([root isKindOfClass:UITabBarController.class]) {
        UITabBarController *tabs = (UITabBarController *)root;
        for (UIViewController *vc in tabs.viewControllers) {
            UIViewController *found = DKInsFindChildVCOfClass(vc, cls, maxDepth - 1);
            if (found) return found;
        }
    }
    for (UIViewController *child in root.childViewControllers) {
        UIViewController *found = DKInsFindChildVCOfClass(child, cls, maxDepth - 1);
        if (found) return found;
    }
    return nil;
}

static BOOL DKInsInvokeSingleTapGesture(UIGestureRecognizer *gesture) {
    if (!gesture) return NO;
    id targets = DKInsSafeValue(gesture, @"_targets");
    if (![targets isKindOfClass:NSArray.class]) return NO;
    BOOL invoked = NO;
    for (id pair in (NSArray *)targets) {
        id target = nil;
        SEL action = NULL;
        Ivar targetIvar = class_getInstanceVariable([pair class], "_target");
        Ivar actionIvar = class_getInstanceVariable([pair class], "_action");
        if (targetIvar) target = object_getIvar(pair, targetIvar);
        if (actionIvar) {
            const char *enc = ivar_getTypeEncoding(actionIvar);
            if (enc && enc[0] == ':') {
                action = *(SEL *)((char *)(__bridge void *)pair + ivar_getOffset(actionIvar));
            }
        }
        if (target && action && [target respondsToSelector:action]) {
            NSMethodSignature *sig = [target methodSignatureForSelector:action];
            if (!sig) continue;
            if (sig.numberOfArguments == 2) {
                ((void (*)(id, SEL))objc_msgSend)(target, action);
                invoked = YES;
            } else if (sig.numberOfArguments == 3) {
                ((void (*)(id, SEL, id))objc_msgSend)(target, action, gesture);
                invoked = YES;
            }
        }
    }
    return invoked;
}

BOOL DKInsInvokeNativeTapOnView(UIView *view) {
    if (!view) return NO;
    if ([view isKindOfClass:UIControl.class]) {
        UIControl *ctrl = (UIControl *)view;
        if (ctrl.allTargets.count > 0) {
            [ctrl sendActionsForControlEvents:UIControlEventTouchUpInside];
            return YES;
        }
    }
    for (UIGestureRecognizer *gr in view.gestureRecognizers) {
        if ([gr isKindOfClass:UITapGestureRecognizer.class]) {
            UITapGestureRecognizer *tap = (UITapGestureRecognizer *)gr;
            if (tap.numberOfTapsRequired <= 1 && DKInsInvokeSingleTapGesture(tap)) {
                return YES;
            }
        }
    }
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:UIControl.class]) {
            UIControl *ctrl = (UIControl *)sub;
            if (ctrl.allTargets.count > 0) {
                [ctrl sendActionsForControlEvents:UIControlEventTouchUpInside];
                return YES;
            }
        }
        for (UIGestureRecognizer *gr in sub.gestureRecognizers) {
            if ([gr isKindOfClass:UITapGestureRecognizer.class]) {
                UITapGestureRecognizer *tap = (UITapGestureRecognizer *)gr;
                if (tap.numberOfTapsRequired <= 1 && DKInsInvokeSingleTapGesture(tap)) {
                    return YES;
                }
            }
        }
    }
    return NO;
}

NSString *DKInsFormatCountString(long long count) {
    char buf[40];
    DKInsFormatCountC(count, buf, sizeof(buf));
    return buf[0] ? [NSString stringWithUTF8String:buf] : @"";
}

#pragma mark - 根控制器与 Tab 查找

UITabBarController *DKInsFindActiveTabBarController(void) {
    UIWindow *w = DKInsActiveKeyWindow();
    if (!w) return nil;
    UIViewController *root = w.rootViewController;
    if ([root isKindOfClass:UITabBarController.class]) return (UITabBarController *)root;
    Class normalCls = NSClassFromString(@"AWENormalModeTabBarController");
    UIViewController *found = normalCls ? DKInsFindChildVCOfClass(root, normalCls, 4) : nil;
    if ([found isKindOfClass:UITabBarController.class]) return (UITabBarController *)found;
    return (UITabBarController *)DKInsFindChildVCOfClass(root, UITabBarController.class, 4);
}

UIView *DKInsFindActiveDouyinTabBar(void) {
    UITabBarController *tabs = DKInsFindActiveTabBarController();
    if (!tabs) return nil;
    id aweBar = DKInsSafeValue(tabs, @"awe_tabBar");
    if ([aweBar isKindOfClass:UIView.class]) return aweBar;
    Class barCls = NSClassFromString(@"AWENormalModeTabBar");
    if (barCls && [tabs.tabBar isKindOfClass:barCls]) return tabs.tabBar;
    return barCls ? DKInsFindViewOfClass(tabs.viewIfLoaded, barCls, 6) : tabs.tabBar;
}

static NSArray<UIView *> *DKInsTabBarButtons(UIView *douyinBar) {
    id raw = DKInsSafeValue(douyinBar, @"tabBarButtons");
    if (![raw isKindOfClass:NSArray.class]) return @[];
    NSMutableArray<UIView *> *out = [NSMutableArray array];
    for (id obj in (NSArray *)raw) {
        if ([obj isKindOfClass:UIView.class]) [out addObject:obj];
    }
    return out;
}

static UIView *DKInsFindNativeTabButton(UIView *douyinBar, NSString *targetTabID, long long fallbackType) {
    for (UIView *btn in DKInsTabBarButtons(douyinBar)) {
        NSString *tid = DKTabBarButtonTabID(btn);
        if (targetTabID.length && [tid isEqualToString:targetTabID]) return btn;
    }
    if (fallbackType >= 0) {
        for (UIView *btn in DKInsTabBarButtons(douyinBar)) {
            NSNumber *type = DKInsSafeValue(btn, @"type");
            if ([type isKindOfClass:NSNumber.class] && type.longLongValue == fallbackType) return btn;
        }
    }
    return nil;
}

static BOOL DKInsClickNativeTab(NSString *tabID, long long fallbackType) {
    UITabBarController *tabs = DKInsFindActiveTabBarController();
    UIView *bar = DKInsFindActiveDouyinTabBar();
    if (!tabs || !bar) return NO;
    UIView *button = DKInsFindNativeTabButton(bar, tabID, fallbackType);
    if (!button) return NO;

    SEL clickSel = NSSelectorFromString(@"tabBarButtonDidTouchUpInside:gestureRecognizer:");
    if ([tabs respondsToSelector:clickSel]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(tabs, clickSel, button, DKInsSafeValue(button, @"singleTapGes"));
        return YES;
    }
    NSNumber *validIdx = DKInsSafeValue(button, @"validIndex");
    if ([validIdx isKindOfClass:NSNumber.class]) {
        NSUInteger idx = validIdx.unsignedIntegerValue;
        if (idx < tabs.viewControllers.count) {
            tabs.selectedIndex = idx;
            return YES;
        }
    }
    return NO;
}

static AWEFeedContainerViewController *DKInsFindFeedContainerVC(void) {
    UITabBarController *tabs = DKInsFindActiveTabBarController();
    Class cls = NSClassFromString(@"AWEFeedContainerViewController");
    if (!tabs || !cls) return nil;
    return (AWEFeedContainerViewController *)DKInsFindChildVCOfClass(tabs, cls, 8);
}

static UIViewController *DKInsFindFriendsContainerVC(void) {
    UITabBarController *tabs = DKInsFindActiveTabBarController();
    Class cls = NSClassFromString(@"AFDContainerViewController");
    if (!tabs || !cls) return nil;
    return DKInsFindChildVCOfClass(tabs, cls, 8);
}

static NSString *DKInsCurrentFeedChannelID(AWEFeedContainerViewController *feed) {
    if (!feed) return nil;
    SEL sel = NSSelectorFromString(@"currentTabId");
    if ([feed respondsToSelector:sel]) {
        id val = ((id (*)(id, SEL))objc_msgSend)(feed, sel);
        if ([val isKindOfClass:NSString.class]) return val;
    }
    SEL sel2 = NSSelectorFromString(@"hpTopTabGetCurrentChannelID");
    if ([feed respondsToSelector:sel2]) {
        id val = ((id (*)(id, SEL))objc_msgSend)(feed, sel2);
        if ([val isKindOfClass:NSString.class]) return val;
    }
    return nil;
}

static BOOL DKInsSwitchFeedChannel(AWEFeedContainerViewController *feed, NSString *channelID, NSArray<NSString *> *fallbackTitles) {
    if (!feed) return NO;
    SEL switchSel = NSSelectorFromString(@"hpSwitchToTab:callerId:");
    if (channelID.length && [feed respondsToSelector:switchSel]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(feed, switchSel, channelID, @"dye.ins");
        NSString *now = DKInsCurrentFeedChannelID(feed);
        if (!now.length || [now isEqualToString:channelID]) return YES;
    }
    AWEFeedMultiTabSegmentedControl *seg = DKInsSafeValue(feed, @"segmentControl");
    if (!seg) seg = feed.topBarContainer.segmentControlView;
    if (!seg) return NO;
    id idList = DKInsSafeValue(seg, @"tabIdentiferList");
    if (channelID.length && [idList isKindOfClass:NSArray.class]) {
        NSUInteger idx = [(NSArray *)idList indexOfObject:channelID];
        if (idx != NSNotFound) {
            [seg segmentedControlTapped:(long long)idx];
            return YES;
        }
    }
    NSArray<UIView *> *items = seg.itemViews;
    for (NSString *targetTitle in fallbackTitles) {
        for (NSUInteger i = 0; i < items.count; i++) {
            NSString *a11y = items[i].accessibilityLabel;
            if (a11y.length && [a11y isEqualToString:targetTitle]) {
                [seg segmentedControlTapped:(long long)i];
                return YES;
            }
        }
    }
    return NO;
}

static void DKInsScrollFeedToTopOrRefresh(UIViewController *containerVC) {
    if (!containerVC) return;
    SEL singleClick = NSSelectorFromString(@"handleTabBarDidSingleClick");
    if ([containerVC respondsToSelector:singleClick]) {
        ((BOOL (*)(id, SEL))objc_msgSend)(containerVC, singleClick);
        return;
    }
    id feedTableVC = DKInsSafeValue(containerVC, @"currentFeedVC") ?: DKInsSafeValue(containerVC, @"feedTableVC");
    if (feedTableVC) {
        SEL refreshSel = NSSelectorFromString(@"refreshWithCompletion:");
        if ([feedTableVC respondsToSelector:refreshSel]) {
            ((BOOL (*)(id, SEL, id))objc_msgSend)(feedTableVC, refreshSel, nil);
            return;
        }
    }
}

#pragma mark - 角标与当前页面判定

NSString *DKInsDirectUnreadBadgeValue(void) {
    UIView *bar = DKInsFindActiveDouyinTabBar();
    UIView *msgBtn = DKInsFindNativeTabButton(bar, @"homepage_notification", 3);
    if (!msgBtn) return nil;
    Class containerCls = NSClassFromString(@"AWENormalModeTabBarBadgeContainerView");
    Class badgeCls = NSClassFromString(@"DUXBadge");
    if (!containerCls || !badgeCls) return nil;
    for (UIView *container in msgBtn.subviews) {
        if (![container isKindOfClass:containerCls] || container.isHidden || container.alpha < 0.01) continue;
        for (UIView *sub in container.subviews) {
            if (![sub isKindOfClass:badgeCls] || sub.isHidden || sub.alpha < 0.01 || CGRectIsEmpty(sub.bounds)) continue;
            NSString *text = DKInsSafeString(sub, @"badgeText");
            if (text.length > 0) return text;
            BOOL ok = NO;
            long long num = DKInsSafeLongLong(sub, @"badgeNumber", &ok);
            if (ok && num > 0) return @(num).stringValue;
            return @"";
        }
    }
    return nil;
}

static NSString *DKInsCurrentSelectedBottomTabID(void) {
    UITabBarController *tabs = DKInsFindActiveTabBarController();
    UIView *bar = DKInsFindActiveDouyinTabBar();
    if (!tabs || !bar) return nil;
    NSInteger selected = (NSInteger)tabs.selectedIndex;
    for (UIView *btn in DKInsTabBarButtons(bar)) {
        NSNumber *type = DKInsSafeValue(btn, @"type");
        if ([type isKindOfClass:NSNumber.class] && type.longLongValue == 2) continue;
        NSNumber *validIdx = DKInsSafeValue(btn, @"validIndex");
        if ([validIdx isKindOfClass:NSNumber.class] && validIdx.integerValue == selected) {
            return DKTabBarButtonTabID(btn);
        }
    }
    return nil;
}

DKInsBottomTab DKInsCurrentActiveBottomTab(void) {
    NSString *tid = DKInsCurrentSelectedBottomTabID();
    if ([tid isEqualToString:@"homepage_notification"]) return DKInsBottomTabDirect;
    if ([tid isEqualToString:@"homepage_profile"]) return DKInsBottomTabProfile;
    if ([tid isEqualToString:@"homepage_familiar"]) return DKInsBottomTabReels; // 好友视频流归属 Reels 顶部切换，底栏保持 Reels 选中
    if ([tid isEqualToString:@"homepage_home"] || !tid.length) {
        AWEFeedContainerViewController *feed = DKInsFindFeedContainerVC();
        NSString *ch = DKInsCurrentFeedChannelID(feed);
        if ([ch isEqualToString:@"homepage_follow"]) return DKInsBottomTabHome;
        return DKInsBottomTabReels;
    }
    return DKInsBottomTabReels;
}

DKInsTopNavTab DKInsCurrentActiveTopNavTab(void) {
    NSString *tid = DKInsCurrentSelectedBottomTabID();
    if ([tid isEqualToString:@"homepage_familiar"]) return DKInsTopNavTabFriends;
    return DKInsTopNavTabReels;
}

#pragma mark - 顶部导航与底部五栏真实路由

BOOL DKInsRouteTriggerPublish(void) {
    BOOL ok = DKTabBarTriggerPublishAction();
    if (ok) gInsHitPublish++;
    return ok;
}

BOOL DKInsRouteToHome(void) {
    BOOL alreadyHome = [DKInsCurrentSelectedBottomTabID() isEqualToString:@"homepage_home"];
    BOOL switched = alreadyHome ? YES : DKInsClickNativeTab(@"homepage_home", 0);
    AWEFeedContainerViewController *feed = DKInsFindFeedContainerVC();
    if (feed) {
        NSString *curCh = DKInsCurrentFeedChannelID(feed);
        if (alreadyHome && [curCh isEqualToString:@"homepage_follow"]) {
            DKInsScrollFeedToTopOrRefresh(feed);
        } else {
            DKInsSwitchFeedChannel(feed, @"homepage_follow", @[ @"关注" ]);
        }
    }
    if (switched) gInsHitHome++;
    DKInstagramDockSyncSelection();
    DKInstagramTopBarSyncSelection(DKInsTopNavTabReels);
    DKInstagramTopBarSetHidden(NO, YES);
    return switched;
}

BOOL DKInsRouteToReels(BOOL allowRefreshIfActive) {
    NSString *curTab = DKInsCurrentSelectedBottomTabID();
    BOOL alreadyHome = [curTab isEqualToString:@"homepage_home"];
    BOOL switched = alreadyHome ? YES : DKInsClickNativeTab(@"homepage_home", 0);
    AWEFeedContainerViewController *feed = DKInsFindFeedContainerVC();
    if (feed) {
        NSString *curCh = DKInsCurrentFeedChannelID(feed);
        BOOL alreadyHot = alreadyHome && ([curCh isEqualToString:@"homepage_hot"] || !curCh.length);
        if (alreadyHot) {
            if (allowRefreshIfActive) DKInsScrollFeedToTopOrRefresh(feed);
        } else {
            DKInsSwitchFeedChannel(feed, @"homepage_hot", @[ @"推荐" ]);
        }
    }
    if (switched) gInsHitReels++;
    DKInstagramDockSyncSelection();
    DKInstagramTopBarSyncSelection(DKInsTopNavTabReels);
    DKInstagramTopBarSetHidden(NO, YES);
    return switched;
}

BOOL DKInsRouteToFriends(BOOL allowRefreshIfActive) {
    NSString *curTab = DKInsCurrentSelectedBottomTabID();
    BOOL alreadyFriends = [curTab isEqualToString:@"homepage_familiar"];
    if (alreadyFriends) {
        if (allowRefreshIfActive) {
            UIViewController *afd = DKInsFindFriendsContainerVC();
            DKInsScrollFeedToTopOrRefresh(afd);
        }
        gInsHitFriends++;
        DKInstagramDockSyncSelection();
        DKInstagramTopBarSyncSelection(DKInsTopNavTabFriends);
        DKInstagramTopBarSetHidden(NO, YES);
        return YES;
    }
    BOOL switched = DKInsClickNativeTab(@"homepage_familiar", 8);
    if (!switched) {
        // 若宿主配置不含朋友 Tab，退化到真实原生关注流，绝不构造空白假页。
        AWEFeedContainerViewController *feed = DKInsFindFeedContainerVC();
        switched = DKInsSwitchFeedChannel(feed, @"homepage_follow", @[ @"关注" ]);
    }
    if (switched) gInsHitFriends++;
    DKInstagramDockSyncSelection();
    DKInstagramTopBarSyncSelection(DKInsTopNavTabFriends);
    DKInstagramTopBarSetHidden(NO, YES);
    return switched;
}

BOOL DKInsRouteToDirect(void) {
    BOOL ok = DKInsClickNativeTab(@"homepage_notification", 3);
    if (ok) gInsHitDirect++;
    DKInstagramDockSyncSelection();
    return ok;
}

BOOL DKInsRouteToSearch(void) {
    // 1. 优先复用首页顶栏真实原生搜索入口视图（AWEHPDiscoverFeedEntranceView）的原生点击手势
    AWEFeedContainerViewController *feed = DKInsFindFeedContainerVC();
    AWEFeedTopBarContainer *topBar = feed.topBarContainer;
    UIView *discoverSlot = topBar.discoverEntranceContentView ?: DKInsSafeValue(topBar, @"discoverEntranceView");
    Class discoverCls = NSClassFromString(@"AWEHPDiscoverFeedEntranceView");
    UIView *discoverView = (discoverSlot && discoverCls)
        ? DKInsFindViewOfClass(discoverSlot, discoverCls, 5) : discoverSlot;
    if (discoverView && DKInsInvokeNativeTapOnView(discoverView)) {
        gInsHitSearch++;
        gInsLastSearchMethod = @"AWEHPDiscoverFeedEntranceView.tap";
        return YES;
    }
    // 2. 其次调用实测存在的原生导航栏搜索入口（AWEFollowContainerViewController / AWEFeedTableViewController）
    SEL navSearchSel = NSSelectorFromString(@"onNavigationBarSearchButtonClick");
    UITabBarController *tabs = DKInsFindActiveTabBarController();
    NSArray<NSString *> *candidateVCs = @[ @"AWEFeedTableViewController", @"AWEFollowContainerViewController" ];
    for (NSString *clsName in candidateVCs) {
        Class c = NSClassFromString(clsName);
        UIViewController *vc = (c && tabs) ? DKInsFindChildVCOfClass(tabs, c, 10) : nil;
        if (vc && [vc respondsToSelector:navSearchSel]) {
            ((void (*)(id, SEL))objc_msgSend)(vc, navSearchSel);
            gInsHitSearch++;
            gInsLastSearchMethod = [NSString stringWithFormat:@"%@.%@", clsName, NSStringFromSelector(navSearchSel)];
            return YES;
        }
    }
    // 3. 兜底走抖音全局原生路由 AWERouter 打开真实原生搜索页
    Class routerCls = NSClassFromString(@"AWERouter");
    if (routerCls) {
        NSArray<NSString *> *sels = @[ @"transferToURLString:", @"openURLString:" ];
        for (NSString *selName in sels) {
            SEL sel = NSSelectorFromString(selName);
            if ([routerCls respondsToSelector:sel]) {
                ((void (*)(id, SEL, id))objc_msgSend)(routerCls, sel, @"aweme://search");
                gInsHitSearch++;
                gInsLastSearchMethod = [NSString stringWithFormat:@"AWERouter.%@", selName];
                return YES;
            }
        }
    }
    return NO;
}

BOOL DKInsRouteToProfile(void) {
    BOOL ok = DKInsClickNativeTab(@"homepage_profile", 4);
    if (ok) gInsHitProfile++;
    DKInstagramDockSyncSelection();
    return ok;
}

#pragma mark - 作品模型与元素查找

static id DKInsModelForInteraction(UIViewController *vc) {
    if (!vc) return nil;
    return DKInsSafeValue(vc, @"model")
        ?: DKInsSafeValue(vc, @"awemeModel")
        ?: DKInsSafeValue(vc, @"currentModel");
}

static id DKInsFindElementInStack(UIView *stackView, NSString *className) {
    if (![stackView isKindOfClass:UIStackView.class] || !className.length) return nil;
    Class targetCls = NSClassFromString(className);
    if (!targetCls) return nil;
    for (UIView *row in ((UIStackView *)stackView).arrangedSubviews) {
        id element = DKInsSafeValue(row, @"element");
        if (element && [element isKindOfClass:targetCls]) return element;
    }
    return nil;
}

#pragma mark - Repost（推荐给朋友 / 转发）真实接入

static UIView *DKInsFindRecommendEntranceView(UIViewController *vc) {
    UIView *root = vc.viewIfLoaded;
    if (!root) return nil;
    Class cls = NSClassFromString(@"AFDRecommendToFriendEntranceLabel");
    return cls ? DKInsFindViewOfClass(root, cls, 12) : nil;
}

static UIView *DKInsFindFriendRecommendTagView(UIViewController *vc) {
    UIView *root = vc.viewIfLoaded;
    if (!root) return nil;
    Class cls = NSClassFromString(@"AFDFriendRecommendTagView");
    return cls ? DKInsFindViewOfClass(root, cls, 12) : nil;
}

void DKInsQueryRepostState(UIViewController *interactionVC, BOOL *outActive, long long *outCount, BOOL *outSupported) {
    if (outActive) *outActive = NO;
    if (outCount) *outCount = 0;
    if (outSupported) *outSupported = NO;
    if (!interactionVC) return;

    id model = DKInsModelForInteraction(interactionVC);
    BOOL active = NO;
    long long count = 0;

    // 读取真实模型推荐/转发状态（兼容不同抖音版本字段名）
    NSArray<NSString *> *activeKeys = @[
        @"isFamiliarRecommended", @"userRecommended", @"hasRecommendedToFriends",
        @"hasRecommended", @"isRecommendedBySelf", @"isReposted"
    ];
    for (NSString *k in activeKeys) {
        BOOL found = NO;
        long long v = DKInsSafeLongLong(model, k, &found);
        if (found) { active = (v != 0); break; }
    }
    id recInfo = DKInsSafeValue(model, @"familiarRecommendInfo") ?: DKInsSafeValue(model, @"recommendToFriendInfo");
    if (recInfo) {
        BOOL found = NO;
        long long selfRec = DKInsSafeLongLong(recInfo, @"hasRecommended", &found);
        if (!found) selfRec = DKInsSafeLongLong(recInfo, @"isRecommended", &found);
        if (found) active = (selfRec != 0);
        BOOL cFound = NO;
        long long rc = DKInsSafeLongLong(recInfo, @"recommendCount", &cFound);
        if (cFound && rc > 0) count = rc;
    }

    id stats = DKInsSafeValue(model, @"statistics");
    if (stats && count <= 0) {
        for (NSString *ck in @[ @"recommendCount", @"forwardCount", @"repostCount" ]) {
            BOOL found = NO;
            long long v = DKInsSafeLongLong(stats, ck, &found);
            if (found && v >= 0) { count = v; break; }
        }
    }

    UIView *entrance = DKInsFindRecommendEntranceView(interactionVC);
    UIView *tagView = DKInsFindFriendRecommendTagView(interactionVC);
    if (entrance && !active) {
        UILabel *lbl = DKInsSafeValue(entrance, @"textLabel");
        NSString *t = lbl.text;
        if (t.length && ([t containsString:@"已推荐"] || [t containsString:@"取消推荐"])) {
            active = YES;
        }
    }
    BOOL supported = (entrance != nil || tagView != nil);
    if (outActive) *outActive = active;
    if (outCount) *outCount = count;
    if (outSupported) *outSupported = supported;
}

static void DKInsShowLightweightToast(UIViewController *vc, NSString *text) {
    UIWindow *window = vc.viewIfLoaded.window ?: DKInsActiveKeyWindow();
    if (!window || text.length == 0) return;
    UILabel *toast = [[UILabel alloc] init];
    toast.text = text;
    toast.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    toast.textColor = UIColor.whiteColor;
    toast.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.84];
    toast.textAlignment = NSTextAlignmentCenter;
    toast.layer.cornerRadius = 16.0;
    toast.layer.masksToBounds = YES;
    toast.alpha = 0.0;
    CGSize sz = [toast sizeThatFits:CGSizeMake(280.0, 44.0)];
    CGFloat w = ceil(sz.width) + 28.0;
    CGFloat h = 34.0;
    toast.frame = CGRectMake((CGRectGetWidth(window.bounds) - w) * 0.5,
                             CGRectGetHeight(window.bounds) * 0.5 - h * 0.5, w, h);
    [window addSubview:toast];
    [UIView animateWithDuration:0.18 animations:^{ toast.alpha = 1.0; } completion:^(__unused BOOL f) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:0.22 animations:^{ toast.alpha = 0.0; } completion:^(__unused BOOL d) {
                [toast removeFromSuperview];
            }];
        });
    }];
}

BOOL DKInsTriggerRepostAction(UIViewController *interactionVC) {
    if (!interactionVC) return NO;

    // 1. 优先复用抖音原生「推荐给朋友」入口（AFDRecommendToFriendEntranceLabel）的真实手势/点击动作
    UIView *entrance = DKInsFindRecommendEntranceView(interactionVC);
    if (entrance && DKInsInvokeNativeTapOnView(entrance)) {
        gInsHitRepost++;
        gInsLastRepostMethod = @"AFDRecommendToFriendEntranceLabel.tap";
        return YES;
    }

    // 2. 其次复用 AWEPlayInteractionTagsElement 自身暴露的推荐点击回调
    UIView *leftStack = DKInsSafeValue(interactionVC, @"leftContainerView");
    id tagsElement = DKInsFindElementInStack(leftStack, @"AWEPlayInteractionTagsElement");
    if (tagsElement) {
        NSArray<NSString *> *sels = @[
            @"didClickRecommendEntrance", @"recommendEntranceDidClick",
            @"onRecommendEntranceClicked:", @"didTapRecommendEntranceLabel:",
            @"handleRecommendToFriendTap:", @"clickRecommendToFriendEntrance"
        ];
        for (NSString *selName in sels) {
            SEL sel = NSSelectorFromString(selName);
            if ([tagsElement respondsToSelector:sel]) {
                NSMethodSignature *sig = [tagsElement methodSignatureForSelector:sel];
                if (sig.numberOfArguments == 2) {
                    ((void (*)(id, SEL))objc_msgSend)(tagsElement, sel);
                } else if (sig.numberOfArguments == 3) {
                    ((void (*)(id, SEL, id))objc_msgSend)(tagsElement, sel, entrance);
                }
                gInsHitRepost++;
                gInsLastRepostMethod = [NSString stringWithFormat:@"AWEPlayInteractionTagsElement.%@", selName];
                return YES;
            }
        }
    }

    // 3. 再次复用实测存在的 AFDFriendRecommendTagView 原生点击方法（didClickRecommendTagView / didClickRightBtn）
    UIView *tagView = DKInsFindFriendRecommendTagView(interactionVC);
    if (tagView) {
        SEL clickTag = NSSelectorFromString(@"didClickRecommendTagView");
        if ([tagView respondsToSelector:clickTag]) {
            ((void (*)(id, SEL))objc_msgSend)(tagView, clickTag);
            gInsHitRepost++;
            gInsLastRepostMethod = @"AFDFriendRecommendTagView.didClickRecommendTagView";
            return YES;
        }
        SEL clickRight = NSSelectorFromString(@"didClickRightBtn");
        if ([tagView respondsToSelector:clickRight]) {
            ((void (*)(id, SEL))objc_msgSend)(tagView, clickRight);
            gInsHitRepost++;
            gInsLastRepostMethod = @"AFDFriendRecommendTagView.didClickRightBtn";
            return YES;
        }
    }

    // 绝不将 Share 分享面板冒充为 Repost，也不伪造仅改图标的假状态；诚实提示当前作品不支持。
    DKInsShowLightweightToast(interactionVC, @"当前视频暂不支持原生推荐转发");
    return NO;
}

#pragma mark - 作者信息、真实关注与主页/音乐跳转

static UIImage *DKInsExtractLiveAvatarImage(UIViewController *interactionVC) {
    UIView *root = interactionVC.viewIfLoaded;
    if (!root) return nil;
    Class picCls = NSClassFromString(@"AWEPlayInteractionUserProfilePictureView");
    UIView *picView = picCls ? DKInsFindViewOfClass(root, picCls, 10) : nil;
    if (!picView) return nil;
    UIButton *avatarBtn = DKInsSafeValue(picView, @"avatarButton");
    if ([avatarBtn isKindOfClass:UIButton.class]) {
        UIImage *img = [avatarBtn imageForState:UIControlStateNormal]
            ?: [avatarBtn backgroundImageForState:UIControlStateNormal]
            ?: avatarBtn.imageView.image;
        if (img && img.size.width > 1.0) return img;
        for (UIView *sub in avatarBtn.subviews) {
            if ([sub isKindOfClass:UIImageView.class]) {
                UIImage *si = ((UIImageView *)sub).image;
                if (si && si.size.width > 1.0) return si;
            }
        }
    }
    return nil;
}

static NSString *DKInsExtractURLString(id urlModel) {
    if (!urlModel) return nil;
    id list = DKInsSafeValue(urlModel, @"originURLList") ?: DKInsSafeValue(urlModel, @"URLList");
    if ([list isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)list) {
            if ([item isKindOfClass:NSString.class] && [(NSString *)item hasPrefix:@"http"]) return item;
        }
    }
    return nil;
}

DKInsAuthorSnapshot *DKInsReadAuthorSnapshot(UIViewController *interactionVC) {
    DKInsAuthorSnapshot *snap = [DKInsAuthorSnapshot new];
    id model = DKInsModelForInteraction(interactionVC);
    snap.awemeID = DKInsSafeString(model, @"itemID") ?: [NSString stringWithFormat:@"%p", model ?: interactionVC];

    id author = DKInsSafeValue(model, @"author");
    snap.authorName = DKInsSafeString(author, @"nickname")
        ?: DKInsSafeString(author, @"uniqueID")
        ?: DKInsSafeString(author, @"shortID");
    snap.authorUID = DKInsSafeString(author, @"userID") ?: DKInsSafeString(author, @"uid");
    snap.avatarURL = DKInsExtractURLString(DKInsSafeValue(author, @"avatarThumb"))
        ?: DKInsExtractURLString(DKInsSafeValue(author, @"avatarMedium"))
        ?: DKInsExtractURLString(DKInsSafeValue(author, @"avatarLarger"));
    snap.liveAvatarImage = DKInsExtractLiveAvatarImage(interactionVC);

    BOOL fsFound = NO;
    long long fs = DKInsSafeLongLong(author, @"followStatus", &fsFound);
    snap.followStatus = fsFound ? (NSInteger)fs : 0;

    BOOL isSelf = NO;
    BOOL selfFound = NO;
    long long sVal = DKInsSafeLongLong(author, @"isCurrentUser", &selfFound);
    if (selfFound) isSelf = (sVal != 0);
    snap.isSelfAuthor = isSelf;

    // 真实音乐数据：优先读 model.music，缺失时回落原生 AWEInteractionMusicInfoView
    id music = DKInsSafeValue(model, @"music");
    NSString *musicName = DKInsSafeString(music, @"musicName") ?: DKInsSafeString(music, @"title");
    NSString *musicAuthor = DKInsSafeString(music, @"authorName") ?: DKInsSafeString(music, @"ownerNickname");
    if (musicName.length && musicAuthor.length && ![musicName containsString:musicAuthor]) {
        snap.musicTitle = [NSString stringWithFormat:@"%@ · %@", musicAuthor, musicName];
    } else if (musicName.length) {
        snap.musicTitle = musicName;
    } else {
        Class mCls = NSClassFromString(@"AWEInteractionMusicInfoView");
        UIView *mView = (mCls && interactionVC.viewIfLoaded)
            ? DKInsFindViewOfClass(interactionVC.viewIfLoaded, mCls, 12) : nil;
        UILabel *ml = DKInsSafeValue(mView, @"musicStringLabel");
        snap.musicTitle = ml.text.length ? ml.text : DKInsSafeString(mView, @"musicLoopString");
    }

    // 真实文案数据：优先读 model.descriptionString / desc，回落原生 AWEPlayInteractionDescriptionLabel
    NSString *desc = DKInsSafeString(model, @"descriptionString")
        ?: DKInsSafeString(model, @"desc")
        ?: DKInsSafeString(model, @"content");
    if (!desc.length && interactionVC.viewIfLoaded) {
        Class dCls = NSClassFromString(@"AWEPlayInteractionDescriptionLabel");
        UIView *dLabel = dCls ? DKInsFindViewOfClass(interactionVC.viewIfLoaded, dCls, 12) : nil;
        if (dLabel && [dLabel respondsToSelector:@selector(attributedText)]) {
            NSAttributedString *attr = [(id)dLabel attributedText];
            if (attr.string.length) desc = attr.string;
        }
    }
    snap.captionText = desc ?: @"";
    return snap;
}

BOOL DKInsOpenAuthorProfile(UIViewController *interactionVC) {
    if (!interactionVC) return NO;
    UIView *root = interactionVC.viewIfLoaded;
    Class picCls = NSClassFromString(@"AWEPlayInteractionUserProfilePictureView");
    UIView *picView = (picCls && root) ? DKInsFindViewOfClass(root, picCls, 10) : nil;
    UIButton *avatarBtn = DKInsSafeValue(picView, @"avatarButton");
    if ([avatarBtn isKindOfClass:UIButton.class] && avatarBtn.allTargets.count > 0) {
        [avatarBtn sendActionsForControlEvents:UIControlEventTouchUpInside];
        gInsHitAuthorProfile++;
        return YES;
    }
    SEL authorClick = NSSelectorFromString(@"onAuthorLabelClicked:");
    if ([interactionVC respondsToSelector:authorClick]) {
        ((void (*)(id, SEL, id))objc_msgSend)(interactionVC, authorClick, nil);
        gInsHitAuthorProfile++;
        return YES;
    }
    return NO;
}

BOOL DKInsOpenMusicDetail(UIViewController *interactionVC) {
    if (!interactionVC) return NO;
    SEL enterSel = NSSelectorFromString(@"enterMusicDetail:");
    if ([interactionVC respondsToSelector:enterSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(interactionVC, enterSel, nil);
        gInsHitMusicDetail++;
        return YES;
    }
    SEL clickSel = NSSelectorFromString(@"onMusicButtonClicked:");
    if ([interactionVC respondsToSelector:clickSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(interactionVC, clickSel, nil);
        gInsHitMusicDetail++;
        return YES;
    }
    UIView *root = interactionVC.viewIfLoaded;
    Class mCls = NSClassFromString(@"AWEInteractionMusicInfoView");
    UIView *mView = (mCls && root) ? DKInsFindViewOfClass(root, mCls, 12) : nil;
    if (mView) {
        SEL didClick = NSSelectorFromString(@"didClickAction");
        if ([mView respondsToSelector:didClick]) {
            ((void (*)(id, SEL))objc_msgSend)(mView, didClick);
            gInsHitMusicDetail++;
            return YES;
        }
    }
    return NO;
}

BOOL DKInsTriggerFollowToggle(UIViewController *interactionVC, BOOL currentlyFollowed) {
    if (!interactionVC) return NO;
    UIView *root = interactionVC.viewIfLoaded;

    if (!currentlyFollowed) {
        // 1. 未关注 → 优先触发原生 AWEPlayInteractionFollowPromptView 的真实关注点击手势（完整保留网络请求、失败回滚与广播）
        Class followCls = NSClassFromString(@"AWEPlayInteractionFollowPromptView");
        UIView *followView = (followCls && root) ? DKInsFindViewOfClass(root, followCls, 10) : nil;
        if (followView && DKInsInvokeNativeTapOnView(followView)) {
            gInsHitFollow++;
            gInsLastFollowMethod = @"AWEPlayInteractionFollowPromptView.tap";
            return YES;
        }
        // 2. 兜底调用右侧头像元素 AWEPlayInteractionUserAvatarOptElementElement 的关注方法
        UIView *rightStack = DKInsSafeValue(interactionVC, @"rightContainerView");
        id avatarElem = DKInsFindElementInStack(rightStack, @"AWEPlayInteractionUserAvatarOptElementElement")
            ?: DKInsFindElementInStack(rightStack, @"AWEPlayInteractionUserAvatarElement");
        if (avatarElem) {
            for (NSString *selName in @[ @"didClickFollowPromptView", @"onFollowButtonClicked:", @"followUserAction", @"doFollowAction" ]) {
                SEL sel = NSSelectorFromString(selName);
                if ([avatarElem respondsToSelector:sel]) {
                    NSMethodSignature *sig = [avatarElem methodSignatureForSelector:sel];
                    if (sig.numberOfArguments == 2) ((void (*)(id, SEL))objc_msgSend)(avatarElem, sel);
                    else if (sig.numberOfArguments == 3) ((void (*)(id, SEL, id))objc_msgSend)(avatarElem, sel, followView);
                    gInsHitFollow++;
                    gInsLastFollowMethod = [NSString stringWithFormat:@"AvatarElement.%@", selName];
                    return YES;
                }
            }
        }
    } else {
        // 已关注 → 优先尝试真实原生取消关注接口；若需宿主二次确认则直接跳转原生作者主页进行真实取关管理，绝不只改文字。
        id model = DKInsModelForInteraction(interactionVC);
        id author = DKInsSafeValue(model, @"author");
        Class relMgrCls = NSClassFromString(@"AWEUserActionManager") ?: NSClassFromString(@"AWERelationActionManager");
        SEL unfollowSel = NSSelectorFromString(@"unfollowUser:completion:");
        if (author && relMgrCls && [relMgrCls respondsToSelector:unfollowSel]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(relMgrCls, unfollowSel, author, ^(__unused NSError *err) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    SEL upd = NSSelectorFromString(@"updateFollowStatus");
                    if ([interactionVC respondsToSelector:upd]) {
                        ((void (*)(id, SEL))objc_msgSend)(interactionVC, upd);
                    }
                });
            });
            gInsHitFollow++;
            gInsLastFollowMethod = [NSString stringWithFormat:@"%@.unfollowUser:completion:", NSStringFromClass(relMgrCls)];
            return YES;
        }
        // 兜底弹出系统确认并打开真实作者主页（确保用户能真正执行原生取关，不伪造本地状态）。
        if (DKInsOpenAuthorProfile(interactionVC)) {
            gInsHitFollow++;
            gInsLastFollowMethod = @"OpenAuthorProfileForUnfollow";
            return YES;
        }
    }
    return NO;
}

NSString *DKInsBridgeDiagnostics(void) {
    return [NSString stringWithFormat:
        @"路由命中：发布=%lu Home=%lu Reels=%lu 好友=%lu Direct=%lu Search=%lu(%@) Profile=%lu · "
        @"交互命中：转发=%lu(%@) 关注=%lu(%@) 主页=%lu 音乐=%lu\n",
        (unsigned long)gInsHitPublish, (unsigned long)gInsHitHome, (unsigned long)gInsHitReels,
        (unsigned long)gInsHitFriends, (unsigned long)gInsHitDirect, (unsigned long)gInsHitSearch,
        gInsLastSearchMethod, (unsigned long)gInsHitProfile,
        (unsigned long)gInsHitRepost, gInsLastRepostMethod,
        (unsigned long)gInsHitFollow, gInsLastFollowMethod,
        (unsigned long)gInsHitAuthorProfile, (unsigned long)gInsHitMusicDetail];
}
