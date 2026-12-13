//
//  DKInstagramRuntimeBridge.m
//  DYKiller / Dye
//
//  所有 Instagram Reels 按钮的真实原生路由与功能桥接实现（严格禁止空壳按钮与伪交互）。
//

#import "DKInstagramRuntimeBridge.h"
#import "DKInstagramAuthorView.h"
#import "DKContextSearchRouter.h"
#import "DKFeedHorizontalWake.h"
#import "DKInstagramLikeAnimation.h"
#import "DKInstagramPlayerControls.h"
#import "DKLongPressMenu.h"
#import "DKMediaResolver.h"
#import "DKMediaSaveRuntime.h"
#import "DKMediaSaveTask.h"
#import "DKMediaSelect.h"
#import "DKProfileSwipeWorks.h"
#import "DKTabBarPagePan.h"
#import "DKTabBarRemoval.h"
#import "DKTopChannels.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

static void DKInsShowLightweightToast(UIViewController *vc, NSString *text);
static BOOL DKInsOpenRouterURL(NSString *urlString);
static BOOL DKInsSwitchFeedChannel(AWEFeedContainerViewController *feed,
                                   NSArray<NSString *> *channelIDs,
                                   NSArray<NSString *> *referStrings,
                                   NSArray<NSString *> *fallbackTitles);
static NSString *DKInsCurrentSelectedBottomTabID(void);
static UIWindow *DKInsActiveKeyWindow(void);

UIUserInterfaceStyle DKInsPageInterfaceStyle(UIView *view) {
    UIWindow *window = view.window ?: DKInsActiveKeyWindow();
    UIWindowScene *scene = window.windowScene;
    if (!scene) {
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if ([s isKindOfClass:UIWindowScene.class]
                && s.activationState == UISceneActivationStateForegroundActive) {
                scene = (UIWindowScene *)s;
                break;
            }
        }
    }
    UIUserInterfaceStyle style = scene ? scene.traitCollection.userInterfaceStyle : UIUserInterfaceStyleUnspecified;
    if (style == UIUserInterfaceStyleUnspecified) {
        style = UIScreen.mainScreen.traitCollection.userInterfaceStyle;
    }
    return style == UIUserInterfaceStyleDark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
}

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
static NSString *gInsLastHomeSource = @"none";
static NSString *gInsLastMusicMethod = @"none";
static NSString *gInsLastMoreSheetMethod = @"none";

static BOOL gInsDirectLongPressVMDispatching = NO;
static BOOL gInsHeadlessLongPressDismissInstant = NO;
static BOOL gInsFriendsEnteredFromHomeDock = NO;

BOOL DKInsIsDirectLongPressVMDispatching(void) {
    return gInsDirectLongPressVMDispatching;
}

BOOL DKInsIsHeadlessLongPressDismissInstant(void) {
    return gInsHeadlessLongPressDismissInstant;
}

// Home 双列信息流状态隔离：记录双列滚动偏移，切换至 Reels 再返回时完整保留滚动位置。
static __weak UICollectionView *gInsSavedHomeCollectionView = nil;
static CGPoint gInsSavedHomeOffset = { 0.0, 0.0 };
static BOOL gInsHasSavedHomeOffset = NO;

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

static __weak UIGestureRecognizer *gDKInsSyntheticLocGR = nil;
static __weak UIView *gDKInsSyntheticLocAnchor = nil;
static __weak UIGestureRecognizer *gDKInsSyntheticStateBeganGR = nil;
static CGPoint (*gDKOrigGestureLocationInView)(id, SEL, UIView *) = NULL;
static UIGestureRecognizerState (*gDKOrigGestureState)(id, SEL) = NULL;

static CGPoint DKInsSwizzledGestureLocationInView(UIGestureRecognizer *self, SEL _cmd, UIView *view) {
    if (__builtin_expect(gDKInsSyntheticLocGR == self, 0)) {
        UIView *anchor = gDKInsSyntheticLocAnchor;
        if (anchor) {
            CGPoint center = CGPointMake(CGRectGetMidX(anchor.bounds), CGRectGetMidY(anchor.bounds));
            return (!view || view == anchor) ? center : [anchor convertPoint:center toView:view];
        }
    }
    return gDKOrigGestureLocationInView ? gDKOrigGestureLocationInView(self, _cmd, view) : CGPointZero;
}

static UIGestureRecognizerState DKInsSwizzledGestureState(UIGestureRecognizer *self, SEL _cmd) {
    if (__builtin_expect(gDKInsSyntheticStateBeganGR == self, 0)) {
        return UIGestureRecognizerStateBegan;
    }
    return gDKOrigGestureState ? gDKOrigGestureState(self, _cmd) : UIGestureRecognizerStatePossible;
}

static void DKInsInstallSyntheticGestureLocHookOnce(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Method m = class_getInstanceMethod(UIGestureRecognizer.class, @selector(locationInView:));
        if (m) {
            gDKOrigGestureLocationInView = (CGPoint (*)(id, SEL, UIView *))method_getImplementation(m);
            method_setImplementation(m, (IMP)DKInsSwizzledGestureLocationInView);
        }
        Method sm = class_getInstanceMethod(UIGestureRecognizer.class, @selector(state));
        if (sm) {
            gDKOrigGestureState = (UIGestureRecognizerState (*)(id, SEL))method_getImplementation(sm);
            method_setImplementation(sm, (IMP)DKInsSwizzledGestureState);
        }
    });
}

static BOOL DKInsInvokeSingleTapGestureFiltered(UIGestureRecognizer *gesture,
                                                UIView *anchor,
                                                BOOL (^filter)(id target, SEL action),
                                                NSString **matchedDescOut) {
    if (matchedDescOut) *matchedDescOut = nil;
    if (!gesture) return NO;
    id targets = DKInsSafeValue(gesture, @"_targets");
    if (![targets isKindOfClass:NSArray.class]) return NO;
    DKInsInstallSyntheticGestureLocHookOnce();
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
            if (filter && !filter(target, action)) continue;
            NSMethodSignature *sig = [target methodSignatureForSelector:action];
            if (!sig) continue;
            UIGestureRecognizer *prevGR = gDKInsSyntheticLocGR;
            UIView *prevAnchor = gDKInsSyntheticLocAnchor;
            gDKInsSyntheticLocGR = gesture;
            gDKInsSyntheticLocAnchor = anchor ?: gesture.view;
            @try {
                if (sig.numberOfArguments == 2) {
                    ((void (*)(id, SEL))objc_msgSend)(target, action);
                    invoked = YES;
                } else if (sig.numberOfArguments == 3) {
                    const char *argType = [sig getArgumentTypeAtIndex:2];
                    if (argType && argType[0] == '@') {
                        ((void (*)(id, SEL, id))objc_msgSend)(target, action, gesture);
                        invoked = YES;
                    }
                }
            } @finally {
                gDKInsSyntheticLocGR = prevGR;
                gDKInsSyntheticLocAnchor = prevAnchor;
            }
            if (invoked && matchedDescOut && !*matchedDescOut) {
                *matchedDescOut = [NSString stringWithFormat:@"%@.%@",
                                   NSStringFromClass([target class]), NSStringFromSelector(action)];
            }
        }
    }
    return invoked;
}

static BOOL DKInsInvokeSingleTapGesture(UIGestureRecognizer *gesture) {
    return DKInsInvokeSingleTapGestureFiltered(gesture, gesture.view, nil, NULL);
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
    SEL sel = NSSelectorFromString(@"hpTopTabGetCurrentChannelID");
    if ([feed respondsToSelector:sel]) {
        id val = ((id (*)(id, SEL))objc_msgSend)(feed, sel);
        if ([val isKindOfClass:NSString.class] && [(NSString *)val length] > 0) return val;
    }
    SEL sel2 = NSSelectorFromString(@"currentTabId");
    if ([feed respondsToSelector:sel2]) {
        id val = ((id (*)(id, SEL))objc_msgSend)(feed, sel2);
        if ([val isKindOfClass:NSString.class] && [(NSString *)val length] > 0) return val;
    }
    SEL sel3 = NSSelectorFromString(@"feedSegmentedControlGetTabIdWithIndex:");
    if ([feed respondsToSelector:sel3]) {
        long long idx = feed.currentIndex;
        if (idx >= 0) {
            id val = ((id (*)(id, SEL, long long))objc_msgSend)(feed, sel3, idx);
            if ([val isKindOfClass:NSString.class] && [(NSString *)val length] > 0) return val;
        }
    }
    return nil;
}

static NSString *DKInsCurrentFeedReferString(AWEFeedContainerViewController *feed) {
    if (!feed) return nil;
    SEL sel = NSSelectorFromString(@"currentTabReferString");
    if ([feed respondsToSelector:sel]) {
        id val = ((id (*)(id, SEL))objc_msgSend)(feed, sel);
        if ([val isKindOfClass:NSString.class] && [(NSString *)val length] > 0) return val;
    }
    SEL sel2 = NSSelectorFromString(@"referStringForIndex:");
    if ([feed respondsToSelector:sel2]) {
        long long idx = feed.currentIndex;
        if (idx >= 0) {
            id val = ((id (*)(id, SEL, long long))objc_msgSend)(feed, sel2, idx);
            if ([val isKindOfClass:NSString.class] && [(NSString *)val length] > 0) return val;
        }
    }
    return nil;
}

static NSString *DKInsTitleOfTopTabItemView(UIView *itemView) {
    if (!itemView) return nil;
    NSString *a11y = [itemView.accessibilityLabel stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (a11y.length > 0) return a11y;
    for (UIView *sub in itemView.subviews) {
        if ([sub isKindOfClass:UILabel.class]) {
            NSString *t = [((UILabel *)sub).text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (t.length > 0) return t;
        }
        for (UIView *leaf in sub.subviews) {
            if ([leaf isKindOfClass:UILabel.class]) {
                NSString *t = [((UILabel *)leaf).text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (t.length > 0) return t;
            }
        }
    }
    return nil;
}

static BOOL DKInsChannelIDIsHotspot(NSString *channelID) {
    if (!channelID.length) return NO;
    NSString *low = channelID.lowercaseString;
    return [low containsString:@"hotspot"]
        || [low containsString:@"hot_spot"]
        || [low containsString:@"hotsearch"]
        || [low containsString:@"hot_search"]
        || [low containsString:@"trending"];
}

static BOOL DKInsChannelIDIsReels(NSString *channelID) {
    if (!channelID.length || DKInsChannelIDIsHotspot(channelID)) return NO;
    return [channelID isEqualToString:@"homepage_hot"]
        || [channelID isEqualToString:@"homepage_hot_container"]
        || [channelID isEqualToString:@"homepage_recommend"];
}

static BOOL DKInsChannelIDIsFollow(NSString *channelID) {
    if (!channelID.length) return NO;
    return [channelID isEqualToString:@"homepage_follow"]
        || [channelID isEqualToString:@"homepage_concern"];
}

static NSInteger DKInsResolveChannelIndex(AWEFeedContainerViewController *feed,
                                          NSArray<NSString *> *channelIDs,
                                          NSArray<NSString *> *referStrings,
                                          NSArray<NSString *> *titles,
                                          NSString **resolvedIDOut) {
    if (resolvedIDOut) *resolvedIDOut = nil;
    if (!feed) return NSNotFound;

    AWEFeedMultiTabSegmentedControl *seg = DKInsSafeValue(feed, @"segmentControl");
    if (!seg) seg = feed.topBarContainer.segmentControlView;
    NSArray *idList = DKInsSafeValue(seg, @"tabIdentiferList");
    if (![idList isKindOfClass:NSArray.class]) idList = nil;
    NSArray<UIView *> *items = [seg.itemViews isKindOfClass:NSArray.class] ? seg.itemViews : nil;
    NSArray *orderedVCs = DKInsSafeValue(feed, @"orderedViewControllers");
    if (![orderedVCs isKindOfClass:NSArray.class]) orderedVCs = nil;

    NSUInteger count = MAX(MAX(idList.count, items.count), orderedVCs.count);
    if (count == 0) return NSNotFound;

    SEL getTabIdSel = NSSelectorFromString(@"feedSegmentedControlGetTabIdWithIndex:");
    SEL getReferSel = NSSelectorFromString(@"referStringForIndex:");

    // 1. 优先匹配精确频道 ID（兼容抖音 41.x 推荐频道 ID 为 homepage_hot_container 或 homepage_hot）
    for (NSString *wantID in channelIDs) {
        for (NSUInteger i = 0; i < count; i++) {
            NSString *tid = nil;
            if ([feed respondsToSelector:getTabIdSel]) {
                id v = ((id (*)(id, SEL, long long))objc_msgSend)(feed, getTabIdSel, (long long)i);
                if ([v isKindOfClass:NSString.class]) tid = v;
            }
            if (!tid.length && i < idList.count && [idList[i] isKindOfClass:NSString.class]) {
                tid = idList[i];
            }
            if (tid.length && [tid isEqualToString:wantID]) {
                if (resolvedIDOut) *resolvedIDOut = tid;
                return (NSInteger)i;
            }
        }
    }

    // 2. 其次匹配 referString（例如 homepage_hot / homepage_follow）
    for (NSString *wantRefer in referStrings) {
        if (![feed respondsToSelector:getReferSel]) break;
        for (NSUInteger i = 0; i < count; i++) {
            id ref = ((id (*)(id, SEL, long long))objc_msgSend)(feed, getReferSel, (long long)i);
            if ([ref isKindOfClass:NSString.class] && [(NSString *)ref isEqualToString:wantRefer]) {
                NSString *tid = (i < idList.count && [idList[i] isKindOfClass:NSString.class]) ? idList[i] : nil;
                if (!tid.length && [feed respondsToSelector:getTabIdSel]) {
                    id v = ((id (*)(id, SEL, long long))objc_msgSend)(feed, getTabIdSel, (long long)i);
                    if ([v isKindOfClass:NSString.class]) tid = v;
                }
                if (resolvedIDOut) *resolvedIDOut = tid;
                return (NSInteger)i;
            }
        }
    }

    // 3. 最后按顶栏 itemViews 文案匹配（「推荐」/「关注」），itemViews 严格按左到右下标排列
    for (NSString *wantTitle in titles) {
        for (NSUInteger i = 0; i < items.count; i++) {
            NSString *t = DKInsTitleOfTopTabItemView(items[i]);
            if (t.length && [t isEqualToString:wantTitle]) {
                NSString *tid = (i < idList.count && [idList[i] isKindOfClass:NSString.class]) ? idList[i] : nil;
                if (!tid.length && [feed respondsToSelector:getTabIdSel]) {
                    id v = ((id (*)(id, SEL, long long))objc_msgSend)(feed, getTabIdSel, (long long)i);
                    if ([v isKindOfClass:NSString.class]) tid = v;
                }
                if (resolvedIDOut) *resolvedIDOut = tid;
                return (NSInteger)i;
            }
        }
    }
    return NSNotFound;
}

static BOOL DKInsChannelIDIsDoubleColumnHome(NSString *channelID) {
    if (!channelID.length) return NO;
    NSString *low = channelID.lowercaseString;
    return [low isEqualToString:@"homepage_square"]
        || [low isEqualToString:@"homepage_experience"]
        || [low isEqualToString:@"homepage_knowledge"]
        || [low isEqualToString:@"homepage_mediumvideo"]
        || [low containsString:@"experience"]
        || [low containsString:@"double_column"]
        || [low containsString:@"c2_feed"]
        || [low containsString:@"graphic"]
        || [low containsString:@"note_feed"];
}

static BOOL DKInsIsShowingDoubleColumnInFeed(AWEFeedContainerViewController *feed) {
    UIViewController *curVC = feed.currentViewController;
    if (!curVC) return NO;
    NSArray<NSString *> *dcClasses = @[
        @"AWEFeedNewDoubleColumnViewController",
        @"AWENewMVChannelViewController",
        @"AWEDCFeedListViewController",
    ];
    for (NSString *clsName in dcClasses) {
        Class cls = NSClassFromString(clsName);
        if (!cls) continue;
        UIViewController *dc = DKInsFindChildVCOfClass(curVC, cls, 5);
        if (dc && dc.isViewLoaded && dc.view.window != nil && !dc.view.isHidden) {
            return YES;
        }
    }
    return NO;
}

static UICollectionView *DKInsFindActiveDoubleColumnCollectionView(AWEFeedContainerViewController *feed) {
    UIViewController *curVC = feed.currentViewController;
    if (!curVC) return nil;
    Class listCls = NSClassFromString(@"AWEDCFeedListViewController");
    if (listCls) {
        UIViewController *listVC = DKInsFindChildVCOfClass(curVC, listCls, 6);
        id cv = DKInsSafeValue(listVC, @"collectionView");
        if ([cv isKindOfClass:UICollectionView.class]) return (UICollectionView *)cv;
    }
    return nil;
}

static void DKInsSaveHomeDoubleColumnScrollPosition(AWEFeedContainerViewController *feed) {
    UICollectionView *cv = DKInsFindActiveDoubleColumnCollectionView(feed);
    if (!cv || !cv.window) return;
    gInsSavedHomeCollectionView = cv;
    gInsSavedHomeOffset = cv.contentOffset;
    gInsHasSavedHomeOffset = YES;
}

static void DKInsRestoreHomeDoubleColumnScrollIfNeeded(AWEFeedContainerViewController *feed) {
    if (!gInsHasSavedHomeOffset) return;
    UICollectionView *savedCV = gInsSavedHomeCollectionView;
    CGPoint saved = gInsSavedHomeOffset;
    dispatch_async(dispatch_get_main_queue(), ^{
        UICollectionView *curCV = DKInsFindActiveDoubleColumnCollectionView(feed);
        if (!curCV || (savedCV && curCV != savedCV)) return;
        // 仅在系统意外重置回顶且原位置明显低于顶部时温和恢复，绝不干扰原生已保留的位置。
        if (saved.y > 24.0 && curCV.contentOffset.y <= 2.0
            && saved.y <= MAX(0.0, curCV.contentSize.height - CGRectGetHeight(curCV.bounds) + curCV.adjustedContentInset.bottom)) {
            [curCV setContentOffset:saved animated:NO];
        }
    });
}

static void DKInsPauseBackgroundReelsPlayersInFeed(AWEFeedContainerViewController *feed) {
    if (!feed) return;
    Class mergeCls = NSClassFromString(@"AWEDPlayerViewController_Merge");
    if (!mergeCls) return;
    // 在进入双列图文首页时安全暂停单列推荐视频播放器，避免多路音频同时在后台发声。
    NSMutableArray<UIViewController *> *stack = [NSMutableArray arrayWithObject:feed];
    NSUInteger visited = 0;
    while (stack.count > 0 && visited < 64) {
        UIViewController *vc = stack.lastObject;
        [stack removeLastObject];
        visited++;
        if ([vc isKindOfClass:mergeCls]) {
            BOOL playing = NO;
            if ([vc respondsToSelector:@selector(isPlaying)]) {
                playing = ((BOOL (*)(id, SEL))objc_msgSend)(vc, @selector(isPlaying));
            }
            if (playing && [vc respondsToSelector:@selector(pause)]) {
                ((void (*)(id, SEL))objc_msgSend)(vc, @selector(pause));
            }
            continue;
        }
        for (UIViewController *child in vc.childViewControllers) {
            [stack addObject:child];
        }
    }
}

static BOOL DKInsTrySwitchXTabSubchannel(UIViewController *xtab, NSString *targetTabID) {
    if (!xtab || !targetTabID.length) return NO;
    id mgr = DKInsSafeValue(xtab, @"manager");
    NSArray<id> *receivers = mgr ? @[ mgr, xtab ] : @[ xtab ];
    for (id recv in receivers) {
        for (NSString *selName in @[ @"switchToChannelWithTabId:", @"switchToTabWithId:", @"selectChannelWithTabId:", @"switchSelectedChannelWithTabId:" ]) {
            SEL sel = NSSelectorFromString(selName);
            if (![recv respondsToSelector:sel]) continue;
            NSMethodSignature *sig = [recv methodSignatureForSelector:sel];
            if (!sig || sig.numberOfArguments != 3) continue;
            const char *argType = [sig getArgumentTypeAtIndex:2];
            if (!argType || argType[0] != '@') continue;
            ((void (*)(id, SEL, id))objc_msgSend)(recv, sel, targetTabID);
            return YES;
        }
        for (NSString *selName in @[ @"switchToChannelWithTabId:params:", @"hpSwitchToTab:callerId:" ]) {
            SEL sel = NSSelectorFromString(selName);
            if (![recv respondsToSelector:sel]) continue;
            NSMethodSignature *sig = [recv methodSignatureForSelector:sel];
            if (!sig || sig.numberOfArguments != 4) continue;
            const char *a2 = [sig getArgumentTypeAtIndex:2];
            const char *a3 = [sig getArgumentTypeAtIndex:3];
            if (!a2 || a2[0] != '@' || !a3 || a3[0] != '@') continue;
            id arg3 = [selName containsString:@"callerId"] ? (id)@"dye.ins.home" : (id)nil;
            ((void (*)(id, SEL, id, id))objc_msgSend)(recv, sel, targetTabID, arg3);
            return YES;
        }
    }
    // 兼容抖音 40.x/41.x：通过 AWEHPXTabChannelManager 子频道对象表查找目标并调用 switchSelectedChannelFrom:to:config:
    SEL switchObjSel = NSSelectorFromString(@"channelManager:switchSelectedChannelFrom:to:config:");
    if (mgr && [xtab respondsToSelector:switchObjSel]) {
        id curChannel = DKInsSafeValue(mgr, @"currentChannel") ?: DKInsSafeValue(mgr, @"selectedChannel");
        NSArray *candidates = nil;
        for (NSString *listKey in @[ @"channels", @"channelList", @"subChannels", @"tabList", @"channelModels" ]) {
            id arr = DKInsSafeValue(mgr, listKey);
            if ([arr isKindOfClass:NSArray.class] && [(NSArray *)arr count] > 0) {
                candidates = (NSArray *)arr;
                break;
            }
        }
        for (id ch in candidates) {
            NSString *cid = DKInsSafeString(ch, @"tabId")
                ?: DKInsSafeString(ch, @"channelID")
                ?: DKInsSafeString(ch, @"tabID")
                ?: DKInsSafeString(ch, @"channelId");
            if (cid.length && [cid isEqualToString:targetTabID]) {
                ((void (*)(id, SEL, id, id, id, id))objc_msgSend)(xtab, switchObjSel, mgr, curChannel, ch, nil);
                return YES;
            }
        }
    }
    return NO;
}

static void DKInsScheduleHomeThemeResync(AWEFeedContainerViewController *feed, BOOL pauseReels) {
    __weak AWEFeedContainerViewController *weakFeed = feed;
    void (^syncOnce)(void) = ^{
        AWEFeedContainerViewController *f = weakFeed;
        if (f && pauseReels && DKInsIsShowingDoubleColumnInFeed(f)) {
            DKInsPauseBackgroundReelsPlayersInFeed(f);
            DKInsRestoreHomeDoubleColumnScrollIfNeeded(f);
        }
        DKInstagramTopBarSyncChannelState();
        DKInstagramDockSyncSelection();
        DKInstagramTopBarSetHidden(NO, YES);
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)), dispatch_get_main_queue(), syncOnce);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.32 * NSEC_PER_SEC)), dispatch_get_main_queue(), syncOnce);
}

static BOOL DKInsEnsureXTabDoubleColumnSquare(AWEFeedContainerViewController *feed) {
    if (!feed) return NO;
    if (DKInsIsShowingDoubleColumnInFeed(feed)) return YES;

    // 1. 先确保主容器处于「推荐」XTab（homepage_hot_container，原生双列瀑布流 AWEFeedNewDoubleColumnViewController 挂在其下）。
    NSString *curCh = DKInsCurrentFeedChannelID(feed);
    if (!DKInsChannelIDIsReels(curCh)) {
        DKInsSwitchFeedChannel(feed,
                               @[ @"homepage_hot_container", @"homepage_hot", @"homepage_recommend" ],
                               @[ @"homepage_hot" ],
                               @[ @"推荐" ]);
        if (DKInsIsShowingDoubleColumnInFeed(feed)) return YES;
    }

    Class xtabCls = NSClassFromString(@"AWEHPXTabChannelViewController");
    UIViewController *xtab = (xtabCls && feed.currentViewController)
        ? DKInsFindChildVCOfClass(feed.currentViewController, xtabCls, 3) : nil;

    // 2. 尝试通过 AWEHPXTabChannelViewController / AWEHPXTabChannelManager 显式子频道接口切换到 homepage_square。
    if (xtab && DKInsTrySwitchXTabSubchannel(xtab, @"homepage_square") && DKInsIsShowingDoubleColumnInFeed(feed)) {
        gInsLastHomeSource = @"AWEHPXTabChannelViewController(homepage_square)";
        return YES;
    }

    // 3. 抖音 41.x 原生路径：在「推荐」单列下调用 -[AWEFeedContainerViewController handleTabBarDidSingleClick]，
    //    与用户在原生抖音点击底部「首页」进入双列瀑布流完全同一入口（含主题过渡、预加载与转场动画）。
    SEL singleClickSel = NSSelectorFromString(@"handleTabBarDidSingleClick");
    if ([feed respondsToSelector:singleClickSel]) {
        BOOL handled = ((BOOL (*)(id, SEL))objc_msgSend)(feed, singleClickSel);
        if (DKInsIsShowingDoubleColumnInFeed(feed)) {
            gInsLastHomeSource = @"AWEFeedNewDoubleColumnViewController(singleClick)";
            return YES;
        }
        if (handled && xtab != nil) {
            // 部分过渡带微延迟（animateDelayTime）在下一帧挂载子控制器；不误报未开放，由后续帧完成浅色主题同步。
            gInsLastHomeSource = @"AWEFeedNewDoubleColumnViewController(singleClick.async)";
            return YES;
        }
    }

    // 4. 兜底：部分版本把 homepage_square 放为顶层频道，直接尝试 hpSwitchToTab:callerId:。
    SEL switchSel = NSSelectorFromString(@"hpSwitchToTab:callerId:");
    if ([feed respondsToSelector:switchSel]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(feed, switchSel, @"homepage_square", @"dye.ins.home");
        if (DKInsIsShowingDoubleColumnInFeed(feed)) {
            gInsLastHomeSource = @"AWEFeedNewDoubleColumnViewController(hpSwitchToTab)";
            return YES;
        }
    }

    return DKInsIsShowingDoubleColumnInFeed(feed);
}

static void DKInsRefreshDoubleColumnFeedOnly(AWEFeedContainerViewController *feed) {
    UICollectionView *cv = DKInsFindActiveDoubleColumnCollectionView(feed);
    if (!cv) return;
    CGFloat topY = -cv.adjustedContentInset.top;
    if (cv.contentOffset.y > topY + 24.0) {
        [cv setContentOffset:CGPointMake(cv.contentOffset.x, topY) animated:YES];
        return;
    }
    UIViewController *curVC = feed.currentViewController;
    Class listCls = NSClassFromString(@"AWEDCFeedListViewController");
    UIViewController *listVC = (curVC && listCls) ? DKInsFindChildVCOfClass(curVC, listCls, 6) : nil;
    for (NSString *selName in @[ @"animatedRefreshWithCompletion:", @"refreshWithCompletion:", @"beginRefresh" ]) {
        SEL sel = NSSelectorFromString(selName);
        if (listVC && [listVC respondsToSelector:sel]) {
            Method m = class_getInstanceMethod(object_getClass(listVC), sel);
            if (!m) continue;
            unsigned int nargs = method_getNumberOfArguments(m);
            if (nargs == 3) {
                ((void (*)(id, SEL, id))objc_msgSend)(listVC, sel, nil);
                return;
            } else if (nargs == 2) {
                ((void (*)(id, SEL))objc_msgSend)(listVC, sel);
                return;
            }
        }
    }
}

static void DKInsEnsureXTabSingleColumnHot(AWEFeedContainerViewController *feed) {
    if (!feed || !DKInsIsShowingDoubleColumnInFeed(feed)) return;
    // 若「推荐」XTab 当前停留在双列瀑布流（homepage_square），切回单列推荐视频流（homepage_hot）。
    Class xtabCls = NSClassFromString(@"AWEHPXTabChannelViewController");
    UIViewController *xtab = (xtabCls && feed.currentViewController)
        ? DKInsFindChildVCOfClass(feed.currentViewController, xtabCls, 3) : nil;
    if (xtab && DKInsTrySwitchXTabSubchannel(xtab, @"homepage_hot") && !DKInsIsShowingDoubleColumnInFeed(feed)) {
        DKInsScheduleHomeThemeResync(feed, NO);
        return;
    }
    SEL switchSel = NSSelectorFromString(@"hpSwitchToTab:callerId:");
    if ([feed respondsToSelector:switchSel]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(feed, switchSel, @"homepage_hot", @"dye.ins.reels");
    }
    if (!DKInsIsShowingDoubleColumnInFeed(feed)) {
        DKInsScheduleHomeThemeResync(feed, NO);
        return;
    }
    if (xtab) {
        SEL swipeSwitch = NSSelectorFromString(@"updateSelectedChannelByRightSwipe:");
        if ([xtab respondsToSelector:swipeSwitch]) {
            ((void (*)(id, SEL, id))objc_msgSend)(xtab, swipeSwitch, nil);
        }
    }
    if (!DKInsIsShowingDoubleColumnInFeed(feed)) {
        DKInsScheduleHomeThemeResync(feed, NO);
        return;
    }
    // 兜底：原生双列态下再次触发 handleTabBarDidSingleClick 即可平滑翻回单列推荐流。
    SEL singleClickSel = NSSelectorFromString(@"handleTabBarDidSingleClick");
    if ([feed respondsToSelector:singleClickSel]) {
        ((BOOL (*)(id, SEL))objc_msgSend)(feed, singleClickSel);
    }
    DKInsScheduleHomeThemeResync(feed, NO);
}

static BOOL DKInsSwitchFeedChannel(AWEFeedContainerViewController *feed,
                                   NSArray<NSString *> *channelIDs,
                                   NSArray<NSString *> *referStrings,
                                   NSArray<NSString *> *fallbackTitles) {
    if (!feed) return NO;
    NSString *resolvedID = nil;
    NSInteger targetIndex = DKInsResolveChannelIndex(feed, channelIDs, referStrings, fallbackTitles, &resolvedID);

    // 1. 最可靠路径：直接按解析到的真实下标调用 AWEFeedContainerViewController 的 hpSwitchToTabWithIndex:callerId:
    //    绕过可能被遮罩/禁交互的 segmentControl，且绝不因 homepage_hot vs homepage_hot_container 命名差异失配。
    SEL switchIdxSel = NSSelectorFromString(@"hpSwitchToTabWithIndex:callerId:");
    if (targetIndex != NSNotFound && [feed respondsToSelector:switchIdxSel]) {
        ((void (*)(id, SEL, long long, id))objc_msgSend)(feed, switchIdxSel, (long long)targetIndex, @"dye.ins");
        if (feed.currentIndex == (long long)targetIndex) return YES;
    }

    // 2. 次选：用实测解析出的真实 channelID（如 homepage_hot_container / homepage_follow）调用 hpSwitchToTab:callerId:
    SEL switchSel = NSSelectorFromString(@"hpSwitchToTab:callerId:");
    if ([feed respondsToSelector:switchSel]) {
        NSMutableArray<NSString *> *tryIDs = [NSMutableArray array];
        if (resolvedID.length) [tryIDs addObject:resolvedID];
        for (NSString *cid in channelIDs) {
            if (cid.length && ![tryIDs containsObject:cid]) [tryIDs addObject:cid];
        }
        for (NSString *cid in tryIDs) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(feed, switchSel, cid, @"dye.ins");
            NSString *now = DKInsCurrentFeedChannelID(feed);
            if (now.length && ([now isEqualToString:cid] || (targetIndex != NSNotFound && feed.currentIndex == (long long)targetIndex))) {
                return YES;
            }
        }
    }

    // 3. 再次兜底：直接驱动 slidingViewController 与 segmentControl 同步切页
    if (targetIndex != NSNotFound) {
        id sliding = [feed respondsToSelector:@selector(slidingViewController)] ? [feed slidingViewController] : DKInsSafeValue(feed, @"slidingViewController");
        SEL hpUpdateIdx = NSSelectorFromString(@"hpUpdateSelectedIndex:ignoreScrolling:isByTap:extraInfo:");
        if (sliding && [sliding respondsToSelector:hpUpdateIdx]) {
            ((void (*)(id, SEL, long long, BOOL, BOOL, id))objc_msgSend)(sliding, hpUpdateIdx, (long long)targetIndex, NO, YES, nil);
        } else if (sliding && [sliding respondsToSelector:@selector(setSelectedIndex:)]) {
            ((void (*)(id, SEL, long long))objc_msgSend)(sliding, @selector(setSelectedIndex:), (long long)targetIndex);
        }
        AWEFeedMultiTabSegmentedControl *seg = DKInsSafeValue(feed, @"segmentControl") ?: feed.topBarContainer.segmentControlView;
        if (seg) {
            SEL setIdxAnim = NSSelectorFromString(@"setSelectedIndex:animated:");
            if ([seg respondsToSelector:setIdxAnim]) {
                ((void (*)(id, SEL, long long, BOOL))objc_msgSend)(seg, setIdxAnim, (long long)targetIndex, YES);
            } else if ([seg respondsToSelector:@selector(segmentedControlTapped:)]) {
                [seg segmentedControlTapped:(long long)targetIndex];
            }
        }
        return YES;
    }
    return NO;
}

static void DKInsRefreshSingleColumnFeedOnly(UIViewController *containerVC) {
    if (!containerVC) return;
    // 严禁调用 handleTabBarDidSingleClick（抖音首页单击会在单列推荐与双列瀑布流之间来回翻转！），
    // 仅直接刷新当前单列 AWEFeedTableViewController。
    id feedTableVC = DKInsSafeValue(containerVC, @"currentFeedVC") ?: DKInsSafeValue(containerVC, @"feedTableVC");
    if (!feedTableVC) {
        Class tblCls = NSClassFromString(@"AWEFeedTableViewController");
        if (tblCls) feedTableVC = DKInsFindChildVCOfClass(containerVC, tblCls, 6);
    }
    if (!feedTableVC) return;
    SEL animRefresh = NSSelectorFromString(@"animatedRefreshWithCompletion:");
    if ([feedTableVC respondsToSelector:animRefresh]) {
        ((void (*)(id, SEL, id))objc_msgSend)(feedTableVC, animRefresh, nil);
        return;
    }
    SEL refreshSel = NSSelectorFromString(@"refreshWithCompletion:");
    if ([feedTableVC respondsToSelector:refreshSel]) {
        ((BOOL (*)(id, SEL, id))objc_msgSend)(feedTableVC, refreshSel, nil);
    }
}

BOOL DKInsIsOnDoubleColumnHome(void) {
    AWEFeedContainerViewController *feed = DKInsFindFeedContainerVC();
    if (!feed) return NO;
    if (DKInsIsShowingDoubleColumnInFeed(feed)) return YES;
    NSString *ch = DKInsCurrentFeedChannelID(feed);
    if (DKInsChannelIDIsDoubleColumnHome(ch)) return YES;
    NSString *ref = DKInsCurrentFeedReferString(feed);
    if (DKInsChannelIDIsDoubleColumnHome(ref)) return YES;
    return NO;
}

BOOL DKInsFeedIsOnReelsChannel(void) {
    AWEFeedContainerViewController *feed = DKInsFindFeedContainerVC();
    if (!feed) return YES;
    // 关键隔离：若当前呈现的是原生双列瀑布流（homepage_square / 经验 / 精选），即使外层频道 ID 是 homepage_hot_container，
    // 也严格归属 Home（双列图文），绝不误判为 Reels 单列视频流！
    if (DKInsIsShowingDoubleColumnInFeed(feed)) return NO;

    NSString *ch = DKInsCurrentFeedChannelID(feed);
    if (DKInsChannelIDIsDoubleColumnHome(ch)) return NO;
    if (DKInsChannelIDIsReels(ch)) return YES;
    if (DKInsChannelIDIsFollow(ch)) return NO;

    NSString *ref = DKInsCurrentFeedReferString(feed);
    if (DKInsChannelIDIsDoubleColumnHome(ref)) return NO;
    if ([ref isEqualToString:@"homepage_hot"]) return YES;
    if ([ref isEqualToString:@"homepage_follow"] || [ref isEqualToString:@"homepage_concern"]) return NO;

    if ([feed respondsToSelector:@selector(currentTabIsFeed)]) {
        if ([feed currentTabIsFeed]) return YES;
    }
    UIViewController *curVC = feed.currentViewController;
    Class followCls = NSClassFromString(@"AWEFollowContainerViewController");
    if (followCls && curVC && DKInsFindChildVCOfClass(curVC, followCls, 3) != nil) return NO;

    NSInteger hotIdx = DKInsResolveChannelIndex(feed,
                                                @[ @"homepage_hot_container", @"homepage_hot", @"homepage_recommend" ],
                                                @[ @"homepage_hot" ],
                                                @[ @"推荐" ],
                                                NULL);
    if (hotIdx != NSNotFound) return (feed.currentIndex == (long long)hotIdx);
    return YES;
}

NSString *DKInsCurrentHomeChannelTitle(void) {
    AWEFeedContainerViewController *feed = DKInsFindFeedContainerVC();
    if (!feed) return @"首页";
    if (DKInsIsShowingDoubleColumnInFeed(feed)) {
        NSString *ch = DKInsCurrentFeedChannelID(feed);
        if ([ch.lowercaseString containsString:@"experience"] || [ch.lowercaseString containsString:@"knowledge"]) {
            return @"经验";
        }
        AWEFeedMultiTabSegmentedControl *seg = DKInsSafeValue(feed, @"segmentControl") ?: feed.topBarContainer.segmentControlView;
        NSArray<UIView *> *items = [seg.itemViews isKindOfClass:NSArray.class] ? seg.itemViews : nil;
        long long idx = feed.currentIndex;
        if (idx >= 0 && (NSUInteger)idx < items.count) {
            NSString *t = DKInsTitleOfTopTabItemView(items[(NSUInteger)idx]);
            if (t.length > 0 && ![t isEqualToString:@"推荐"]) return t;
        }
        return @"首页";
    }
    AWEFeedMultiTabSegmentedControl *seg = DKInsSafeValue(feed, @"segmentControl") ?: feed.topBarContainer.segmentControlView;
    NSArray<UIView *> *items = [seg.itemViews isKindOfClass:NSArray.class] ? seg.itemViews : nil;
    long long idx = feed.currentIndex;
    if (idx >= 0 && (NSUInteger)idx < items.count) {
        NSString *t = DKInsTitleOfTopTabItemView(items[(NSUInteger)idx]);
        if (t.length > 0 && ![t isEqualToString:@"推荐"]) return t;
    }
    NSString *ch = DKInsCurrentFeedChannelID(feed);
    if (DKInsChannelIDIsFollow(ch)) return @"关注";
    return @"首页";
}

NSArray<NSDictionary<NSString *, NSString *> *> *DKInsLiveHomeChannelEntries(void) {
    AWEFeedContainerViewController *feed = DKInsFindFeedContainerVC();
    if (!feed) return @[];
    AWEFeedMultiTabSegmentedControl *seg = DKInsSafeValue(feed, @"segmentControl") ?: feed.topBarContainer.segmentControlView;
    NSArray *idList = DKInsSafeValue(seg, @"tabIdentiferList");
    if (![idList isKindOfClass:NSArray.class]) idList = nil;
    NSArray<UIView *> *items = [seg.itemViews isKindOfClass:NSArray.class] ? seg.itemViews : nil;
    NSUInteger count = MAX(idList.count, items.count);
    SEL getTabIdSel = NSSelectorFromString(@"feedSegmentedControlGetTabIdWithIndex:");

    NSMutableArray<NSDictionary<NSString *, NSString *> *> *entries = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];

    // 若宿主存在原生双列推荐瀑布流（AWEFeedNewDoubleColumnViewController），提供真实的「双列广场」入口
    if (NSClassFromString(@"AWEFeedNewDoubleColumnViewController") != nil) {
        [entries addObject:@{ @"id": @"homepage_square", @"title": @"双列首页" }];
        [seen addObject:@"homepage_square"];
    }

    for (NSUInteger i = 0; i < count; i++) {
        NSString *tid = nil;
        if ([feed respondsToSelector:getTabIdSel]) {
            id v = ((id (*)(id, SEL, long long))objc_msgSend)(feed, getTabIdSel, (long long)i);
            if ([v isKindOfClass:NSString.class]) tid = v;
        }
        if (!tid.length && i < idList.count && [idList[i] isKindOfClass:NSString.class]) {
            tid = idList[i];
        }
        NSString *title = (i < items.count) ? DKInsTitleOfTopTabItemView(items[i]) : nil;
        if (!tid.length || !title.length || [seen containsObject:tid]) continue;
        // 跳过单列推荐（由底栏 Reels 专属承担），保留所有真实可读原生频道（经验/精选/关注/同城等）
        if (DKInsChannelIDIsReels(tid) || [title isEqualToString:@"推荐"]) continue;
        [seen addObject:tid];
        [entries addObject:@{ @"id": tid, @"title": title }];
    }
    return entries;
}

BOOL DKInsSwitchToHomeChannelID(NSString *channelID) {
    if (!channelID.length) return NO;
    BOOL alreadyHomeTab = [DKInsCurrentSelectedBottomTabID() isEqualToString:@"homepage_home"];
    if (!alreadyHomeTab) DKInsClickNativeTab(@"homepage_home", 0);
    AWEFeedContainerViewController *feed = DKInsFindFeedContainerVC();
    if (!feed) return NO;
    BOOL ok = NO;
    if ([channelID isEqualToString:@"homepage_square"]) {
        ok = DKInsEnsureXTabDoubleColumnSquare(feed);
        if (ok) gInsLastHomeSource = @"homepage_square(dropdown)";
    } else {
        ok = DKInsSwitchFeedChannel(feed, @[ channelID ], @[ channelID ], @[]);
        if (ok) gInsLastHomeSource = [NSString stringWithFormat:@"%@(dropdown)", channelID];
    }
    if (ok) {
        DKInsPauseBackgroundReelsPlayersInFeed(feed);
        DKInstagramTopBarSyncChannelState();
        DKInstagramDockSyncSelection();
        DKInstagramTopBarSetHidden(NO, YES);
    }
    return ok;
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
    if ([tid isEqualToString:@"homepage_familiar"]) {
        // 若用户将底栏首页按钮自定义接入「好友」并通过底栏首页进入，高亮底栏第一项 Home；否则归属 Reels 顶栏切换。
        if (DKInstagramHomeTabTarget() == DKInsHomeTabTargetFriends && gInsFriendsEnteredFromHomeDock) {
            return DKInsBottomTabHome;
        }
        return DKInsBottomTabReels;
    }
    if ([tid isEqualToString:@"homepage_home"] || !tid.length) {
        if (DKInstagramHomeFeedIsVisible()) return DKInsBottomTabHome;
        // ins 的 Reels = 推荐（底栏第 2 个按钮刷视频）；同城/关注/热点/经验/团购/直播等非推荐频道归属底栏第 1 个按钮 Home。
        return DKInsFeedIsOnReelsChannel() ? DKInsBottomTabReels : DKInsBottomTabHome;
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

static void DKInsCollectCatalogChannelIDsForTitles(NSArray<NSString *> *titles,
                                                 NSMutableArray<NSString *> *outIDs) {
    if (titles.count == 0 || !outIDs) return;
    for (NSDictionary *entry in DKTopChannelCatalog()) {
        NSString *cid = entry[DKTopChannelFieldID];
        NSString *name = entry[DKTopChannelFieldName];
        NSString *title = entry[DKTopChannelFieldTitle];
        if (![cid isKindOfClass:NSString.class] || cid.length == 0) continue;
        BOOL matched = NO;
        for (NSString *want in titles) {
            if (([name isKindOfClass:NSString.class] && [name containsString:want])
                || ([title isKindOfClass:NSString.class] && [title containsString:want])) {
                matched = YES;
                break;
            }
        }
        if (matched && ![outIDs containsObject:cid]) {
            [outIDs insertObject:cid atIndex:0];
        }
    }
}

static NSInteger DKInsResolveChannelIndexWithSubstrings(AWEFeedContainerViewController *feed,
                                                        NSArray<NSString *> *channelIDs,
                                                        NSArray<NSString *> *referStrings,
                                                        NSArray<NSString *> *titles,
                                                        NSArray<NSString *> *idSubstrings,
                                                        NSString **resolvedIDOut) {
    NSInteger idx = DKInsResolveChannelIndex(feed, channelIDs, referStrings, titles, resolvedIDOut);
    if (idx != NSNotFound || !feed) return idx;

    // 兜底子串匹配：兼容各地区/灰度版本的频道 ID（如同城城市名展示、团购/热点/直播细分 ID）
    AWEFeedMultiTabSegmentedControl *seg = DKInsSafeValue(feed, @"segmentControl") ?: feed.topBarContainer.segmentControlView;
    NSArray *idList = DKInsSafeValue(seg, @"tabIdentiferList");
    if (![idList isKindOfClass:NSArray.class]) idList = nil;
    NSArray<UIView *> *items = [seg.itemViews isKindOfClass:NSArray.class] ? seg.itemViews : nil;
    NSUInteger count = MAX(idList.count, items.count);
    SEL getTabIdSel = NSSelectorFromString(@"feedSegmentedControlGetTabIdWithIndex:");

    for (NSUInteger i = 0; i < count; i++) {
        NSString *tid = nil;
        if ([feed respondsToSelector:getTabIdSel]) {
            id v = ((id (*)(id, SEL, long long))objc_msgSend)(feed, getTabIdSel, (long long)i);
            if ([v isKindOfClass:NSString.class]) tid = v;
        }
        if (!tid.length && i < idList.count && [idList[i] isKindOfClass:NSString.class]) {
            tid = idList[i];
        }
        NSString *lowID = tid.lowercaseString ?: @"";
        NSString *itemTitle = (i < items.count) ? (DKInsTitleOfTopTabItemView(items[i]) ?: @"") : @"";

        for (NSString *t in titles) {
            if (itemTitle.length && [itemTitle containsString:t]) {
                if (resolvedIDOut) *resolvedIDOut = tid;
                return (NSInteger)i;
            }
        }
        for (NSString *sub in idSubstrings) {
            if (lowID.length && [lowID containsString:sub]) {
                if (resolvedIDOut) *resolvedIDOut = tid;
                return (NSInteger)i;
            }
        }
    }
    return NSNotFound;
}

static BOOL DKInsRouteToLiveSquare(void) {
    // The native Live Square route is available independently of the home channel list.
    if (!DKInsOpenRouterURL(@"snssdk1128://webcast_feed")) return NO;
    gInsHitHome++;
    gInsLastHomeSource = @"custom_home_live(square)";
    return YES;
}

static BOOL DKInsRouteToCustomHomeTarget(DKInsHomeTabTarget target) {
    // 离开 INS 首页浮层，直通用户指定的真实抖音原生频道
    if (DKInstagramHomeFeedIsVisible()) {
        DKInstagramHomeFeedSetVisible(NO);
    }

    if (target == DKInsHomeTabTargetFriends) {
        gInsFriendsEnteredFromHomeDock = YES;
        NSString *curTab = DKInsCurrentSelectedBottomTabID();
        if ([curTab isEqualToString:@"homepage_familiar"]) {
            UIViewController *afd = DKInsFindFriendsContainerVC();
            DKInsRefreshSingleColumnFeedOnly(afd);
            gInsHitHome++;
            gInsLastHomeSource = @"custom_home_friends(refresh)";
            DKInstagramDockSyncSelection();
            DKInstagramTopBarSyncSelection(DKInsTopNavTabFriends);
            DKInstagramTopBarSetHidden(NO, YES);
            return YES;
        }
        BOOL switched = DKInsClickNativeTab(@"homepage_familiar", 8);
        if (switched) {
            gInsHitHome++;
            gInsLastHomeSource = @"custom_home_friends(native_tab)";
            DKInstagramDockSyncSelection();
            DKInstagramTopBarSyncSelection(DKInsTopNavTabFriends);
            DKInstagramTopBarSetHidden(NO, YES);
            return YES;
        }
        // 若底栏未挂独立朋友页，回退尝试顶栏朋友频道
    } else {
        gInsFriendsEnteredFromHomeDock = NO;
    }

    NSString *targetLabel = @"首页";
    NSMutableArray<NSString *> *channelIDs = [NSMutableArray array];
    NSArray<NSString *> *referStrings = @[];
    NSArray<NSString *> *titles = @[];
    NSArray<NSString *> *substrings = @[];

    switch (target) {
        case DKInsHomeTabTargetNearby:
            targetLabel = @"同城";
            [channelIDs addObjectsFromArray:@[ @"homepage_fresh", @"homepage_nearby", @"homepage_city", @"homepage_local" ]];
            referStrings = @[ @"homepage_fresh", @"homepage_nearby" ];
            titles = @[ @"同城", @"附近" ];
            substrings = @[ @"fresh", @"nearby", @"local" ];
            break;
        case DKInsHomeTabTargetFollow:
            targetLabel = @"关注";
            [channelIDs addObjectsFromArray:@[ @"homepage_follow", @"homepage_concern" ]];
            referStrings = @[ @"homepage_follow", @"homepage_concern" ];
            titles = @[ @"关注" ];
            substrings = @[ @"follow", @"concern" ];
            break;
        case DKInsHomeTabTargetFriends:
            targetLabel = @"好友";
            [channelIDs addObjectsFromArray:@[ @"homepage_familiar", @"homepage_friends", @"homepage_friend" ]];
            referStrings = @[ @"homepage_familiar" ];
            titles = @[ @"好友", @"朋友" ];
            substrings = @[ @"familiar", @"friend" ];
            break;
        case DKInsHomeTabTargetHotspot:
            targetLabel = @"热点";
            [channelIDs addObjectsFromArray:@[ @"homepage_hotspot", @"homepage_hot_spot", @"homepage_trending", @"homepage_hot_search", @"homepage_discovery", @"homepage_news" ]];
            referStrings = @[ @"homepage_hotspot", @"homepage_hot_spot", @"homepage_trending" ];
            titles = @[ @"热点", @"热榜" ];
            substrings = @[ @"hotspot", @"hot_spot", @"hotsearch", @"trending" ];
            break;
        case DKInsHomeTabTargetExperience:
            targetLabel = @"经验";
            [channelIDs addObjectsFromArray:@[ @"homepage_experience", @"homepage_knowledge", @"homepage_note", @"homepage_graphic" ]];
            referStrings = @[ @"homepage_experience", @"homepage_knowledge" ];
            titles = @[ @"经验", @"知识", @"图文" ];
            substrings = @[ @"experience", @"knowledge" ];
            break;
        case DKInsHomeTabTargetGroupon:
            targetLabel = @"团购";
            [channelIDs addObjectsFromArray:@[ @"homepage_groupon", @"homepage_life", @"homepage_nearby_groupon", @"homepage_mall_groupon", @"homepage_life_service", @"homepage_poi" ]];
            referStrings = @[ @"homepage_groupon", @"homepage_life", @"homepage_nearby_groupon" ];
            titles = @[ @"团购", @"生活", @"吃喝玩乐" ];
            substrings = @[ @"groupon", @"life_service" ];
            break;
        case DKInsHomeTabTargetLive:
            targetLabel = @"直播";
            [channelIDs addObjectsFromArray:@[ @"homepage_tablive", @"homepage_live", @"homepage_xlive", @"live_tab" ]];
            referStrings = @[ @"homepage_tablive", @"homepage_live" ];
            titles = @[ @"直播" ];
            substrings = @[ @"tablive", @"_live" ];
            break;
        default:
            return NO;
    }

    // 融合 Dye 顶部频道扫描目录中的真实 channelID（特别是同城显示为城市名时仍能精确还原）
    DKInsCollectCatalogChannelIDsForTitles(titles, channelIDs);

    BOOL alreadyHomeTab = [DKInsCurrentSelectedBottomTabID() isEqualToString:@"homepage_home"];
    if (!alreadyHomeTab) {
        DKInsClickNativeTab(@"homepage_home", 0);
    }
    AWEFeedContainerViewController *feed = DKInsFindFeedContainerVC();
    if (!feed) return target == DKInsHomeTabTargetLive && DKInsRouteToLiveSquare();

    NSString *resolvedID = nil;
    NSInteger targetIdx = DKInsResolveChannelIndexWithSubstrings(feed, channelIDs, referStrings, titles, substrings, &resolvedID);
    BOOL alreadyOnTarget = (alreadyHomeTab && targetIdx != NSNotFound && feed.currentIndex == (long long)targetIdx
                            && !DKInsIsShowingDoubleColumnInFeed(feed));
    if (alreadyOnTarget) {
        if (DKInsIsOnDoubleColumnHome()) {
            DKInsRefreshDoubleColumnFeedOnly(feed);
        } else {
            DKInsRefreshSingleColumnFeedOnly(feed.currentViewController ?: feed);
        }
        gInsHitHome++;
        gInsLastHomeSource = [NSString stringWithFormat:@"custom_home_%@(refresh)", targetLabel];
        DKInstagramTopBarSyncChannelState();
        DKInstagramDockSyncSelection();
        DKInstagramTopBarSetHidden(NO, YES);
        return YES;
    }

    if (DKInsIsShowingDoubleColumnInFeed(feed)) {
        DKInsEnsureXTabSingleColumnHot(feed);
    }

    NSArray<NSString *> *tryIDs = resolvedID.length ? [@[ resolvedID ] arrayByAddingObjectsFromArray:channelIDs] : channelIDs;
    BOOL switched = NO;
    if (targetIdx != NSNotFound) {
        SEL switchIdxSel = NSSelectorFromString(@"hpSwitchToTabWithIndex:callerId:");
        if ([feed respondsToSelector:switchIdxSel]) {
            ((void (*)(id, SEL, long long, id))objc_msgSend)(feed, switchIdxSel, (long long)targetIdx, @"dye.ins.home");
            switched = (feed.currentIndex == (long long)targetIdx);
        }
    }
    if (!switched) {
        switched = DKInsSwitchFeedChannel(feed, tryIDs, referStrings, titles);
    }

    if (switched) {
        gInsHitHome++;
        gInsLastHomeSource = [NSString stringWithFormat:@"custom_home_%@(%@)", targetLabel, resolvedID ?: @"matched"];
        DKInstagramTopBarSyncChannelState();
        DKInstagramDockSyncSelection();
        DKInstagramTopBarSetHidden(NO, YES);
        DKInsScheduleHomeThemeResync(feed, NO);
        return YES;
    }

    if (target == DKInsHomeTabTargetLive) {
        if (DKInsRouteToLiveSquare()) return YES;
        DKInsShowLightweightToast(feed, @"暂时无法打开直播广场");
    } else {
        DKInsShowLightweightToast(feed, [NSString stringWithFormat:@"当前账号顶栏未找到「%@」频道", targetLabel]);
    }
    DKInstagramTopBarSyncChannelState();
    DKInstagramDockSyncSelection();
    return NO;
}

BOOL DKInsRouteToHome(void) {
    // 若用户在插件中为底栏首页按钮指定了特定原生频道（同城/关注/好友/热点/经验/团购/直播），直接接入该频道
    DKInsHomeTabTarget customTarget = DKInstagramHomeTabTarget();
    if (customTarget != DKInsHomeTabTargetDefault) {
        return DKInsRouteToCustomHomeTarget(customTarget);
    }

    gInsFriendsEnteredFromHomeDock = NO;
    // 未单独选择时默认进入 Instagram 首页信息流（图三页面）
    if (DKInstagramHomeFeedActive()) {
        BOOL alreadyHomeTab = [DKInsCurrentSelectedBottomTabID() isEqualToString:@"homepage_home"];
        if (!alreadyHomeTab) {
            DKInsClickNativeTab(@"homepage_home", 0);
        }
        DKInstagramHomeFeedSetVisible(YES);
        gInsHitHome++;
        gInsLastHomeSource = @"ins_home_feed";
        DKInstagramDockSyncSelection();
        return YES;
    }
    // 关闭 INS 首页子开关时回退至原双列图文频道。
    BOOL alreadyHomeTab = [DKInsCurrentSelectedBottomTabID() isEqualToString:@"homepage_home"];
    BOOL switched = alreadyHomeTab ? YES : DKInsClickNativeTab(@"homepage_home", 0);
    AWEFeedContainerViewController *feed = DKInsFindFeedContainerVC();
    if (!feed) return NO;

    // 已在原生双列首页：平滑回顶或触发双列原生刷新，绝不翻转回单列推荐流。
    if (alreadyHomeTab && DKInsIsOnDoubleColumnHome()) {
        DKInsRefreshDoubleColumnFeedOnly(feed);
        gInsHitHome++;
        DKInstagramTopBarSyncChannelState();
        DKInstagramDockSyncSelection();
        DKInstagramTopBarSetHidden(NO, YES);
        return YES;
    }

    // 切换前暂停单列视频播放器，防止后台残留音频与多路并发播放。
    DKInsPauseBackgroundReelsPlayersInFeed(feed);

    BOOL enteredDoubleColumn = NO;

    // 1. 首选：接入抖音 41.x 原生首页双列瀑布流（推荐 XTab -> AWEFeedNewDoubleColumnViewController / homepage_square），
    //    与用户原生点击首页进入的双列图文界面完全一致。
    if (DKInsEnsureXTabDoubleColumnSquare(feed)) {
        enteredDoubleColumn = YES;
    }

    // 2. 从其他底栏页（消息 / 朋友 / 我）刚切回首页时，若 AWEFeedContainerViewController 尚未完成本帧 appear，
    //    延迟到下一帧主循环再补执行一次 XTab 双列切换，避免误弹「未开放」。
    if (!enteredDoubleColumn && !alreadyHomeTab) {
        Class xtabCls = NSClassFromString(@"AWEHPXTabChannelViewController");
        BOOL hasXTab = (xtabCls && feed.currentViewController
                        && DKInsFindChildVCOfClass(feed.currentViewController, xtabCls, 3) != nil);
        if (hasXTab || [feed respondsToSelector:NSSelectorFromString(@"handleTabBarDidSingleClick")]) {
            __weak AWEFeedContainerViewController *weakFeed = feed;
            dispatch_async(dispatch_get_main_queue(), ^{
                AWEFeedContainerViewController *f = weakFeed;
                if (!f) return;
                if (DKInsEnsureXTabDoubleColumnSquare(f)) {
                    DKInsPauseBackgroundReelsPlayersInFeed(f);
                    DKInsRestoreHomeDoubleColumnScrollIfNeeded(f);
                    DKInsScheduleHomeThemeResync(f, YES);
                }
            });
            gInsLastHomeSource = @"AWEFeedNewDoubleColumnViewController(deferredAfterTabSwitch)";
            if (switched) gInsHitHome++;
            DKInsScheduleHomeThemeResync(feed, YES);
            return YES;
        }
    }

    // 3. 次选：接入当前账号开放的原生「经验 / 图文」双列频道（真实数据源与控制器）。
    if (!enteredDoubleColumn) {
        NSString *expResolvedID = nil;
        NSInteger expIdx = DKInsResolveChannelIndex(feed,
                                                    @[ @"homepage_experience", @"homepage_knowledge", @"homepage_note", @"homepage_graphic" ],
                                                    @[ @"homepage_experience", @"homepage_knowledge" ],
                                                    @[ @"经验", @"图文" ],
                                                    &expResolvedID);
        if (expIdx != NSNotFound) {
            enteredDoubleColumn = DKInsSwitchFeedChannel(feed,
                                                         expResolvedID.length ? @[ expResolvedID ] : @[ @"homepage_experience", @"homepage_knowledge" ],
                                                         @[ @"homepage_experience", @"homepage_knowledge" ],
                                                         @[ @"经验", @"图文" ]);
            if (enteredDoubleColumn) {
                gInsLastHomeSource = [NSString stringWithFormat:@"native_experience(%@)", expResolvedID ?: @"matched"];
            }
        }
    }

    // 4. 再次兜底：若账号灰度关闭了双列推荐与经验，检查真实原生双列「精选」频道（AWENewMVChannelViewController）。
    if (!enteredDoubleColumn) {
        NSString *mvResolvedID = nil;
        NSInteger mvIdx = DKInsResolveChannelIndex(feed,
                                                   @[ @"homepage_mediumvideo", @"homepage_selected", @"homepage_jingxuan" ],
                                                   @[ @"homepage_mediumvideo" ],
                                                   @[ @"精选" ],
                                                   &mvResolvedID);
        if (mvIdx != NSNotFound) {
            enteredDoubleColumn = DKInsSwitchFeedChannel(feed,
                                                         mvResolvedID.length ? @[ mvResolvedID ] : @[ @"homepage_mediumvideo" ],
                                                         @[ @"homepage_mediumvideo" ],
                                                         @[ @"精选" ]);
            if (enteredDoubleColumn) {
                gInsLastHomeSource = [NSString stringWithFormat:@"AWENewMVChannelViewController(%@)", mvResolvedID ?: @"精选"];
            }
        }
    }

    // 5. 账号未灰度开放原生双列图文频道（如部分账号或精简顶栏仅保留「关注 / 推荐」）：
    //    平滑切至「关注」（或首个非推荐原生频道），已在目标页则刷新，不再弹出未开放报错提示。
    if (!enteredDoubleColumn) {
        BOOL alreadyOnNonReels = alreadyHomeTab && !DKInsFeedIsOnReelsChannel();
        if (alreadyOnNonReels) {
            DKInsRefreshSingleColumnFeedOnly(feed.currentViewController ?: feed);
            gInsLastHomeSource = @"native_follow(refresh)";
            gInsHitHome++;
            DKInstagramTopBarSyncChannelState();
            DKInstagramDockSyncSelection();
            DKInstagramTopBarSetHidden(NO, YES);
            return YES;
        }

        BOOL switchedFallback = DKInsSwitchFeedChannel(feed,
                                                       @[ @"homepage_follow", @"homepage_concern" ],
                                                       @[ @"homepage_follow", @"homepage_concern" ],
                                                       @[ @"关注" ]);
        if (switchedFallback) {
            gInsLastHomeSource = @"native_follow(fallback)";
        } else {
            // 若用户连「关注」也移除了，切到顶栏任意首个非推荐频道；若只剩推荐流则停留在首页并温和刷新。
            for (NSDictionary<NSString *, NSString *> *entry in DKInsLiveHomeChannelEntries()) {
                NSString *cid = entry[@"id"];
                if (!cid.length || [cid isEqualToString:@"homepage_square"]) continue;
                if (DKInsSwitchFeedChannel(feed, @[ cid ], @[ cid ], @[])) {
                    switchedFallback = YES;
                    gInsLastHomeSource = [NSString stringWithFormat:@"native_channel(%@)", cid];
                    break;
                }
            }
            if (!switchedFallback) {
                DKInsRefreshSingleColumnFeedOnly(feed.currentViewController ?: feed);
                gInsLastHomeSource = @"native_home(refresh_fallback)";
            }
        }
        gInsHitHome++;
        DKInstagramTopBarSyncChannelState();
        DKInstagramDockSyncSelection();
        DKInstagramTopBarSetHidden(NO, YES);
        DKInsScheduleHomeThemeResync(feed, NO);
        return YES;
    }

    DKInsRestoreHomeDoubleColumnScrollIfNeeded(feed);
    if (switched) gInsHitHome++;
    DKInstagramTopBarSyncChannelState();
    DKInstagramDockSyncSelection();
    DKInstagramTopBarSetHidden(NO, YES);
    DKInsScheduleHomeThemeResync(feed, YES);
    return YES;
}

BOOL DKInsRouteToReels(BOOL allowRefreshIfActive) {
    gInsFriendsEnteredFromHomeDock = NO;
    BOOL wasInInsHome = DKInstagramHomeFeedIsVisible();
    if (wasInInsHome) {
        DKInstagramHomeFeedSetVisible(NO);
    }
    NSString *curTab = DKInsCurrentSelectedBottomTabID();
    BOOL alreadyHomeTab = [curTab isEqualToString:@"homepage_home"];
    AWEFeedContainerViewController *feedBefore = DKInsFindFeedContainerVC();
    if (feedBefore && DKInsIsOnDoubleColumnHome()) {
        // 离开双列首页前保存原生瀑布流滚动位置，实现 Home 与 Reels 状态隔离。
        DKInsSaveHomeDoubleColumnScrollPosition(feedBefore);
    }

    BOOL switched = alreadyHomeTab ? YES : DKInsClickNativeTab(@"homepage_home", 0);
    AWEFeedContainerViewController *feed = DKInsFindFeedContainerVC();
    if (feed) {
        BOOL onReels = alreadyHomeTab && DKInsFeedIsOnReelsChannel();
        BOOL inDoubleCol = DKInsIsShowingDoubleColumnInFeed(feed);
        if (onReels && !inDoubleCol) {
            if (allowRefreshIfActive) {
                DKInsRefreshSingleColumnFeedOnly(feed.currentViewController ?: feed);
            }
        } else {
            DKInsSwitchFeedChannel(feed,
                                   @[ @"homepage_hot_container", @"homepage_hot", @"homepage_recommend" ],
                                   @[ @"homepage_hot" ],
                                   @[ @"推荐" ]);
            DKInsEnsureXTabSingleColumnHot(feed);
        }
    }
    if (switched) gInsHitReels++;
    DKInstagramTopBarSyncSelection(DKInsTopNavTabReels);
    DKInstagramTopBarSyncChannelState();
    DKInstagramDockSyncSelection();
    DKInstagramTopBarSetHidden(NO, YES);
    return switched;
}

BOOL DKInsRouteToFriends(BOOL allowRefreshIfActive) {
    gInsFriendsEnteredFromHomeDock = NO;
    if (DKInstagramHomeFeedIsVisible()) {
        DKInstagramHomeFeedSetVisible(NO);
    }
    NSString *curTab = DKInsCurrentSelectedBottomTabID();
    BOOL alreadyFriends = [curTab isEqualToString:@"homepage_familiar"];
    if (alreadyFriends) {
        if (allowRefreshIfActive) {
            UIViewController *afd = DKInsFindFriendsContainerVC();
            DKInsRefreshSingleColumnFeedOnly(afd);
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
        switched = DKInsSwitchFeedChannel(feed,
                                          @[ @"homepage_follow", @"homepage_concern" ],
                                          @[ @"homepage_follow" ],
                                          @[ @"关注" ]);
    }
    if (switched) gInsHitFriends++;
    DKInstagramDockSyncSelection();
    DKInstagramTopBarSyncSelection(DKInsTopNavTabFriends);
    DKInstagramTopBarSetHidden(NO, YES);
    return switched;
}

BOOL DKInsRouteToDirect(void) {
    if (DKInstagramHomeFeedIsVisible()) DKInstagramHomeFeedSetVisible(NO);
    BOOL ok = DKInsClickNativeTab(@"homepage_notification", 3);
    if (ok) gInsHitDirect++;
    DKInstagramDockSyncSelection();
    return ok;
}

BOOL DKInsRouteToNotifications(void) {
    // 首页右上角通知入口直达真实消息/互动通知页（homepage_notification）。
    return DKInsRouteToDirect();
}

BOOL DKInsRouteToSearch(void) {
    // 统一经由全局上下文搜索路由器 DKContextSearchRouter 按当前可见页面触发对应原生搜索。
    BOOL ok = DKContextSearchTrigger();
    if (ok) {
        gInsHitSearch++;
        gInsLastSearchMethod = DKContextSearchDiagnostics();
    }
    return ok;
}

BOOL DKInsRouteToProfile(void) {
    if (DKInstagramHomeFeedIsVisible()) DKInstagramHomeFeedSetVisible(NO);
    BOOL ok = DKInsClickNativeTab(@"homepage_profile", 4);
    if (ok) gInsHitProfile++;
    DKInstagramDockSyncSelection();
    return ok;
}

#pragma mark - 作品模型与元素查找

@interface DKInsWeakModelBox : NSObject
@property (nonatomic, weak) id model;
@end
@implementation DKInsWeakModelBox
@end

static char kDKInsPendingInteractionModelKey;
static char kDKInsPicViewBoundUIDKey;

void DKInsBindPendingInteractionModel(UIViewController *interactionVC, id model) {
    if (!interactionVC) return;
    if (!model) {
        objc_setAssociatedObject(interactionVC, &kDKInsPendingInteractionModelKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    DKInsWeakModelBox *box = objc_getAssociatedObject(interactionVC, &kDKInsPendingInteractionModelKey);
    if (!box) {
        box = [DKInsWeakModelBox new];
        objc_setAssociatedObject(interactionVC, &kDKInsPendingInteractionModelKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    box.model = model;
}

static BOOL DKInsInteractionOwnerHasDeferredUpdate(UIViewController *vc, id *outRegModel) {
    if (outRegModel) *outRegModel = nil;
    if (!vc) return NO;
    BOOL found = NO;
    long long deferred = DKInsSafeLongLong(vc, @"hasDeferredInteractionUpdate", &found);
    if (found && deferred != 0) {
        if (outRegModel) *outRegModel = DKInsSafeValue(vc, @"registerElementModel");
        return YES;
    }
    UIViewController *parent = vc.parentViewController;
    if (parent && [NSStringFromClass(parent.class) containsString:@"CellViewController"]) {
        id superCell = DKInsSafeValue(parent, @"superCell");
        if (superCell) {
            BOOL cellFound = NO;
            long long cellDef = DKInsSafeLongLong(superCell, @"hasDeferredInteractionUpdate", &cellFound);
            if (cellFound && cellDef != 0) {
                if (outRegModel) {
                    *outRegModel = DKInsSafeValue(superCell, @"registerElementModel")
                        ?: DKInsSafeValue(parent, @"model");
                }
                return YES;
            }
        }
    }
    return NO;
}

id DKInsEffectiveModelForInteraction(UIViewController *vc) {
    if (!vc) return nil;
    DKInsWeakModelBox *pendingBox = objc_getAssociatedObject(vc, &kDKInsPendingInteractionModelKey);
    if (pendingBox.model) return pendingBox.model;

    id regModel = nil;
    if (DKInsInteractionOwnerHasDeferredUpdate(vc, &regModel) && regModel) {
        return regModel;
    }

    UIViewController *parent = vc.parentViewController;
    if (parent && [NSStringFromClass(parent.class) containsString:@"CellViewController"]) {
        id superCell = DKInsSafeValue(parent, @"superCell");
        id cellRegModel = superCell ? DKInsSafeValue(superCell, @"registerElementModel") : nil;
        id parentModel = DKInsSafeValue(parent, @"model") ?: cellRegModel;
        if (parentModel) {
            id direct = DKInsSafeValue(vc, @"model");
            if (!direct) return parentModel;
            NSString *pID = DKInsSafeString(parentModel, @"itemID");
            NSString *dID = DKInsSafeString(direct, @"itemID");
            if (pID.length && ![pID isEqualToString:dID]) return parentModel;
        }
    }

    return DKInsSafeValue(vc, @"model")
        ?: DKInsSafeValue(vc, @"registerElementModel")
        ?: DKInsSafeValue(vc, @"awemeModel")
        ?: DKInsSafeValue(vc, @"currentModel");
}

static id DKInsModelForInteraction(UIViewController *vc) {
    return DKInsEffectiveModelForInteraction(vc);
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
    BOOL supported = (model != nil || entrance != nil || tagView != nil);
    if (outActive) *outActive = active;
    if (outCount) *outCount = count;
    if (outSupported) *outSupported = supported;
}

static BOOL DKInsExecuteLongPressBizVM(UIViewController *interactionVC,
                                       NSArray<NSString *> *bizIDs,
                                       NSArray<NSString *> *classKeywords);
static BOOL DKInsSafeSetPropertyIfResponds(id target, NSString *setterName, id value);

static NSArray<Class> *DKInsDiscoverRepostServiceClasses(void) {
    static NSArray<Class> *cached = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray<Class> *found = [NSMutableArray array];
        for (NSString *name in @[
            @"AFDFamiliarRecommendService", @"AFDFamiliarRecommendServiceImpl",
            @"AFDFamiliarRecommendManager", @"AFDFamiliarRecommendActionManager",
            @"AFDRecommendToFriendService", @"AFDRecommendToFriendServiceImpl",
            @"AFDRecommendToFriendManager", @"AFDRecommendToFriendActionManager",
            @"AWERecommendToFriendService", @"AWERecommendToFriendManager",
            @"AWEFamiliarRecommendService", @"AWEFamiliarRecommendManager",
            @"AWERepostService", @"AWERepostManager", @"AFDRepostService",
        ]) {
            Class c = NSClassFromString(name);
            if (c && ![found containsObject:c]) [found addObject:c];
        }
        unsigned int count = 0;
        Class *classes = objc_copyClassList(&count);
        if (classes) {
            for (unsigned int i = 0; i < count; i++) {
                Class c = classes[i];
                const char *cname = class_getName(c);
                if (!cname) continue;
                if (strncmp(cname, "AWE", 3) != 0 && strncmp(cname, "AFD", 3) != 0 && strncmp(cname, "IES", 3) != 0) {
                    continue;
                }
                BOOL isRec = (strstr(cname, "RecommendToFriend") != NULL
                              || strstr(cname, "FamiliarRecommend") != NULL
                              || strstr(cname, "FriendRecommend") != NULL
                              || strstr(cname, "Repost") != NULL);
                if (!isRec) continue;
                if (!strstr(cname, "Manager") && !strstr(cname, "Service") && !strstr(cname, "Action")
                    && !strstr(cname, "Helper") && !strstr(cname, "Handler") && !strstr(cname, "Network")
                    && !strstr(cname, "Impl")) {
                    continue;
                }
                if (strstr(cname, "View") || strstr(cname, "Cell") || strstr(cname, "Controller")
                    || strstr(cname, "Layout") || strstr(cname, "Track") || strstr(cname, "Log")
                    || strstr(cname, "Model") || strstr(cname, "Config") || strstr(cname, "Test")
                    || strstr(cname, "Button") || strstr(cname, "Icon") || strstr(cname, "Tag")
                    || strstr(cname, "List") || strstr(cname, "Alert") || strstr(cname, "Dialog")
                    || strstr(cname, "Guide") || strstr(cname, "Prompt") || strstr(cname, "Label")
                    || strstr(cname, "Badge") || strstr(cname, "Banner") || strstr(cname, "Card")
                    || strstr(cname, "Bubble") || strstr(cname, "Toast") || strstr(cname, "User")
                    || strstr(cname, "Notice") || strstr(cname, "Feed") || strstr(cname, "Dislike")) {
                    continue;
                }
                if (![found containsObject:c]) [found addObject:c];
            }
            free(classes);
        }
        cached = [found copy];
    });
    return cached;
}

static void DKInsCollectRepostHTSServices(NSMutableArray<id> *receivers) {
    Class centerCls = NSClassFromString(@"HTSServiceCenter");
    if (!centerCls) return;
    id center = nil;
    for (NSString *s in @[ @"defaultCenter", @"sharedCenter", @"sharedInstance" ]) {
        SEL sel = NSSelectorFromString(s);
        if ([centerCls respondsToSelector:sel]) {
            NSMethodSignature *sig = [centerCls methodSignatureForSelector:sel];
            if (sig && sig.numberOfArguments == 2 && sig.methodReturnType[0] == '@') {
                center = ((id (*)(id, SEL))objc_msgSend)(centerCls, sel);
                if (center) break;
            }
        }
    }
    if (!center) return;
    SEL getSel = NSSelectorFromString(@"getService:");
    if (![center respondsToSelector:getSel]) getSel = NSSelectorFromString(@"serviceForProtocol:");
    if (![center respondsToSelector:getSel]) return;

    NSArray<NSString *> *protoNames = @[
        @"AFDFamiliarRecommendService", @"AFDFamiliarRecommendServiceProtocol",
        @"AFDRecommendToFriendService", @"AFDRecommendToFriendServiceProtocol",
        @"AWERecommendToFriendService", @"AWERecommendToFriendServiceProtocol",
        @"AWEFamiliarRecommendService", @"AWEFamiliarRecommendServiceProtocol",
        @"AWERepostService", @"AWERepostServiceProtocol",
    ];
    for (NSString *pname in protoNames) {
        Protocol *proto = NSProtocolFromString(pname);
        if (!proto) continue;
        @try {
            id svc = ((id (*)(id, SEL, Protocol *))objc_msgSend)(center, getSel, proto);
            if (svc && ![receivers containsObject:svc]) [receivers addObject:svc];
        } @catch (__unused NSException *e) {}
    }
}

static BOOL DKInsIsRepostActionSelectorName(NSString *low, BOOL wantCancel) {
    if (!low.length) return NO;
    BOOL match = wantCancel
        ? ([low containsString:@"unrecommend"] || [low containsString:@"cancelrecommend"]
           || [low containsString:@"deleterecommend"] || [low containsString:@"cancelrepost"]
           || [low containsString:@"togglerecommend"])
        : (([low containsString:@"recommend"] && ![low containsString:@"unrecommend"]
            && ![low containsString:@"cancelrecommend"] && ![low containsString:@"notrecommend"]
            && ![low containsString:@"dislike"])
           || ([low containsString:@"repost"] && ![low containsString:@"cancelrepost"]));
    if (!match) return NO;
    NSArray<NSString *> *banned = @[
        @"didfinish", @"will", @"track", @"log", @"metric", @"check", @"status", @"update",
        @"refresh", @"sync", @"notify", @"broadcast", @"alert", @"dialog", @"confirm", @"sheet",
        @"pop", @"toast", @"guide", @"cache", @"local", @"mock", @"view", @"button", @"icon",
        @"anim", @"show", @"hide", @"remove", @"clear", @"reset", @"delegate", @"observer",
        @"handler", @"callback", @"block", @"label", @"title", @"text", @"color", @"image",
        @"list", @"fetch", @"load", @"query", @"count", @"badge", @"bubble", @"hint", @"card",
        @"reason", @"user", @"friendlist", @"panel",
    ];
    for (NSString *b in banned) {
        if ([low containsString:b]) return NO;
    }
    if ([low hasPrefix:@"set"] || [low hasPrefix:@"get"] || [low hasPrefix:@"is"]
        || [low hasPrefix:@"has"] || [low hasPrefix:@"can"] || [low hasPrefix:@"should"]
        || [low hasPrefix:@"p_"] || [low hasPrefix:@"_"]) {
        return NO;
    }
    return YES;
}

static BOOL DKInsTryInvokeRepostService(UIViewController *interactionVC, BOOL currentlyRecommended, NSString **methodOut) {
    if (methodOut) *methodOut = nil;
    id model = DKInsModelForInteraction(interactionVC);
    if (!model) return NO;
    NSString *itemID = DKInsSafeString(model, @"itemID");
    NSString *refer = DKInsSafeString(interactionVC, @"referString") ?: @"homepage_hot";

    NSMutableArray<id> *receivers = [NSMutableArray array];
    DKInsCollectRepostHTSServices(receivers);
    for (Class cls in DKInsDiscoverRepostServiceClasses()) {
        if (![receivers containsObject:cls]) [receivers addObject:cls];
        for (NSString *singSelName in @[ @"sharedInstance", @"shareInstance", @"sharedManager", @"defaultManager", @"sharedService" ]) {
            SEL singSel = NSSelectorFromString(singSelName);
            if ([cls respondsToSelector:singSel]) {
                NSMethodSignature *ssig = [cls methodSignatureForSelector:singSel];
                if (ssig && ssig.numberOfArguments == 2 && ssig.methodReturnType[0] == '@') {
                    @try {
                        id inst = ((id (*)(id, SEL))objc_msgSend)(cls, singSel);
                        if (inst && ![receivers containsObject:inst]) [receivers addObject:inst];
                    } @catch (__unused NSException *e) {}
                }
            }
        }
    }
    if (receivers.count == 0) return NO;

    void (^completion)(intptr_t, intptr_t) = ^(__unused intptr_t p1, __unused intptr_t p2) {
        dispatch_async(dispatch_get_main_queue(), ^{
            DKInstagramRightRailRefresh();
        });
    };

    NSArray<NSString *> *prioritySels = currentlyRecommended
        ? @[ @"cancelRecommendAweme:completion:", @"unrecommendAweme:completion:",
             @"cancelRecommendToFriendWithAweme:completion:", @"cancelRecommendWithAweme:completion:",
             @"cancelRecommendAweme:enterFrom:completion:", @"toggleRecommendAweme:completion:",
             @"cancelRecommendWithItemID:completion:" ]
        : @[ @"recommendAweme:completion:", @"recommendToFriendWithAweme:completion:",
             @"recommendWithAweme:completion:", @"familiarRecommendAweme:completion:",
             @"recommendAweme:enterFrom:completion:", @"recommendAweme:referString:completion:",
             @"recommendToFriendWithModel:completion:", @"repostAweme:completion:",
             @"toggleRecommendAweme:completion:", @"recommendWithItemID:completion:",
             @"recommendAweme:" ];

    for (id recv in receivers) {
        NSMutableArray<NSString *> *candidates = [NSMutableArray arrayWithArray:prioritySels];
        BOOL isClassObj = object_isClass(recv);
        Class scanCls = isClassObj ? object_getClass(recv) : [recv class];
        unsigned int mCount = 0;
        Method *methods = class_copyMethodList(scanCls, &mCount);
        if (methods) {
            for (unsigned int i = 0; i < mCount; i++) {
                NSString *name = NSStringFromSelector(method_getName(methods[i]));
                if (DKInsIsRepostActionSelectorName(name.lowercaseString, currentlyRecommended)
                    && ![candidates containsObject:name]) {
                    [candidates addObject:name];
                }
            }
            free(methods);
        }

        for (NSString *selName in candidates) {
            SEL sel = NSSelectorFromString(selName);
            if (![recv respondsToSelector:sel]) continue;
            NSMethodSignature *sig = [recv methodSignatureForSelector:sel];
            if (!sig) continue;
            char rt = sig.methodReturnType[0];
            if (rt != 'v' && rt != 'B' && rt != 'c' && rt != '@') continue;
            NSString *low = selName.lowercaseString;
            NSUInteger n = sig.numberOfArguments;
            BOOL wantsID = ([low containsString:@"itemid:"] || [low containsString:@"awemeid:"]);
            id primaryArg = wantsID ? itemID : model;
            if (!primaryArg) continue;
            @try {
                if (n == 3 && [sig getArgumentTypeAtIndex:2][0] == '@') {
                    ((void (*)(id, SEL, id))objc_msgSend)(recv, sel, primaryArg);
                    if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([recv class]), selName];
                    return YES;
                } else if (n == 4 && [sig getArgumentTypeAtIndex:2][0] == '@' && [sig getArgumentTypeAtIndex:3][0] == '@') {
                    id arg3 = ([low containsString:@"completion"] || [low containsString:@"callback"]) ? (id)completion : (id)refer;
                    ((void (*)(id, SEL, id, id))objc_msgSend)(recv, sel, primaryArg, arg3);
                    if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([recv class]), selName];
                    return YES;
                } else if (n == 5 && [sig getArgumentTypeAtIndex:2][0] == '@'
                           && [sig getArgumentTypeAtIndex:3][0] == '@' && [sig getArgumentTypeAtIndex:4][0] == '@') {
                    id arg3 = ([low containsString:@"extra"] || [low containsString:@"param"]) ? (id)@{} : (id)refer;
                    ((void (*)(id, SEL, id, id, id))objc_msgSend)(recv, sel, primaryArg, arg3, completion);
                    if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([recv class]), selName];
                    return YES;
                }
            } @catch (__unused NSException *e) {}
        }
    }
    return NO;
}

static BOOL DKInsSafeSetPropertyIfResponds(id target, NSString *setterName, id value);
static BOOL DKInsTriggerHeadlessLongPressAction(UIViewController *interactionVC,
                                                NSArray<NSString *> *bizIDs,
                                                NSArray<NSString *> *titleKeywords,
                                                NSArray<NSString *> *fallbackClassKeywords,
                                                NSString *unsupportedToast,
                                                NSString **methodOut);

static BOOL DKInsSafeInvokeVMConfig(id vm) {
    if (!vm) return NO;
    Class baseCls = NSClassFromString(@"AWELongPressPanelBaseViewModel");
    Class ownCls = [vm class];
    if (baseCls && ownCls) {
        Method baseM = class_getInstanceMethod(baseCls, @selector(configVM));
        Method ownM = class_getInstanceMethod(ownCls, @selector(configVM));
        if (!ownM || ownM == baseM) return NO;
    }
    if ([vm respondsToSelector:@selector(configVMIfNeeded)]) {
        ((void (*)(id, SEL))objc_msgSend)(vm, @selector(configVMIfNeeded));
        return YES;
    }
    if ([vm respondsToSelector:@selector(configVM)]) {
        ((void (*)(id, SEL))objc_msgSend)(vm, @selector(configVM));
        return YES;
    }
    return NO;
}

static BOOL DKInsTriggerLongPressRecommendVM(UIViewController *interactionVC, NSString **methodOut) {
    if (methodOut) *methodOut = nil;
    id model = DKInsModelForInteraction(interactionVC);
    if (!model) return NO;
    NSString *refer = DKInsSafeString(interactionVC, @"referString") ?: @"homepage_hot";
    id logExtra = DKInsSafeValue(interactionVC, @"logExtraDict");

    // 优先通过无痕原生面板通道直达真实 familiar_recommend 业务 VM（即使被「长按菜单精简」隐藏也有效）
    if (DKInsTriggerHeadlessLongPressAction(interactionVC,
                                            @[ @"familiar_recommend", @"repost" ],
                                            @[ @"推荐给朋友", @"推荐" ],
                                            @[ @"familiarrecommend", @"friendrecommend", @"repost" ],
                                            nil,
                                            methodOut)) {
        return YES;
    }

    // 兜底扫描 AWELongPressPanelBaseViewModel 子类中属于「推荐给朋友 / 转发」的真实原生业务 VM（严格排除 teen/dislike）。
    Class baseCls = NSClassFromString(@"AWELongPressPanelBaseViewModel");
    if (!baseCls) return NO;
    unsigned int count = 0;
    Class *classes = objc_copyClassList(&count);
    if (!classes) return NO;
    NSMutableArray<Class> *matched = [NSMutableArray array];
    for (unsigned int i = 0; i < count; i++) {
        Class c = classes[i];
        if (c == baseCls) continue;
        const char *cname = class_getName(c);
        if (!cname) continue;
        NSString *low = [NSString stringWithUTF8String:cname].lowercaseString;
        BOOL looksRepost = ([low containsString:@"familiarrecommend"] || [low containsString:@"friendrecommend"]
                            || [low containsString:@"repost"] || [low containsString:@"forward"]
                            || ([low containsString:@"recommend"] && ![low containsString:@"teen"]
                                && ![low containsString:@"minor"] && ![low containsString:@"youth"]
                                && ![low containsString:@"anti"] && ![low containsString:@"feedback"]));
        if (!looksRepost) continue;
        if ([low containsString:@"dislike"] || [low containsString:@"unrecommend"]
            || [low containsString:@"notrecommend"] || [low containsString:@"notinterest"]
            || [low containsString:@"reduce"] || [low containsString:@"block"]
            || [low containsString:@"report"] || [low containsString:@"feedback"]
            || [low containsString:@"teen"] || [low containsString:@"minor"]) {
            continue;
        }
        Class sup = class_getSuperclass(c);
        while (sup) {
            if (sup == baseCls) { [matched addObject:c]; break; }
            sup = class_getSuperclass(sup);
        }
    }
    free(classes);

    for (Class c in matched) {
        @try {
            id vm = nil;
            SEL lpSel = NSSelectorFromString(@"longPressPanelViewModel");
            if ([c respondsToSelector:lpSel]) {
                NSMethodSignature *sig = [c methodSignatureForSelector:lpSel];
                if (sig && sig.numberOfArguments == 2 && sig.methodReturnType[0] == '@') {
                    vm = ((id (*)(id, SEL))objc_msgSend)(c, lpSel);
                }
            }
            if (!vm) vm = [[c alloc] init];
            if (!vm) continue;
            DKInsSafeSetPropertyIfResponds(vm, @"setAwemeModel:", model);
            DKInsSafeSetPropertyIfResponds(vm, @"setReferString:", refer);
            DKInsSafeSetPropertyIfResponds(vm, @"setEnterFrom:", refer);
            if (logExtra) DKInsSafeSetPropertyIfResponds(vm, @"setLogExtraDict:", logExtra);
            DKInsSafeInvokeVMConfig(vm);
            NSString *bizID = [vm respondsToSelector:@selector(panelBizVMIdentifier)]
                ? ((id (*)(id, SEL))objc_msgSend)(vm, @selector(panelBizVMIdentifier)) : nil;
            if (bizID.length) {
                NSString *bLow = bizID.lowercaseString;
                if ([bLow containsString:@"dislike"] || [bLow containsString:@"not_"]
                    || [bLow containsString:@"report"] || [bLow containsString:@"teen"]) {
                    continue;
                }
            }
            id actionObj = [vm respondsToSelector:@selector(action)] ? [vm valueForKey:@"action"] : nil;
            if (actionObj) {
                void (^blk)(void) = actionObj;
                gInsDirectLongPressVMDispatching = YES;
                @try {
                    blk();
                } @finally {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        gInsDirectLongPressVMDispatching = NO;
                    });
                }
                if (methodOut) *methodOut = [NSString stringWithFormat:@"LP:%@(%@)", NSStringFromClass(c), bizID ?: @""];
                return YES;
            }
        } @catch (__unused NSException *e) {}
    }
    return NO;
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

    // 4. 扫描长按面板原生「推荐给朋友 / 转发」业务 VM（与抖音原生长按「推荐」同源）
    NSString *matched = nil;
    if (DKInsTriggerLongPressRecommendVM(interactionVC, &matched)) {
        gInsHitRepost++;
        gInsLastRepostMethod = matched ?: @"LongPressRecommendVM";
        return YES;
    }

    BOOL currentlyActive = NO;
    DKInsQueryRepostState(interactionVC, &currentlyActive, NULL, NULL);
    NSString *awemeID = nil;
    id curModel = DKInsSafeValue(interactionVC, @"model");
    if (curModel) {
        awemeID = DKInsSafeString(curModel, @"itemID");
        if (awemeID.length && DKInstagramIsLocallyReposted(awemeID)) {
            currentlyActive = YES;
        }
    }

    if (DKInsTryInvokeRepostService(interactionVC, currentlyActive, &matched)) {
        gInsHitRepost++;
        gInsLastRepostMethod = matched ?: @"RepostService";
        BOOL nextState = !currentlyActive;
        if (awemeID.length) DKInstagramSetLocallyReposted(awemeID, nextState);
        UIWindow *win = interactionVC.viewIfLoaded.window ?: DKInsActiveKeyWindow();
        if (win && DKInstagramStyleEnabled()) {
            __weak UIViewController *weakVC = interactionVC;
            [DKInstagramLikeAnimation showRepostToastInWindow:win
                                                     reposted:nextState
                                                  bottomInset:0.0
                                                       onUndo:nextState ? ^{
                UIViewController *sVC = weakVC;
                if (sVC) DKInsTriggerRepostAction(sVC);
            } : nil];
        }
        return YES;
    }

    // 6. 静默调起抖音原生分享面板并自动定位点击「推荐给朋友 / 取消推荐 / 转发到日常」真实业务单元；
    //    若在安全超时内未匹配到单元格，自动恢复分享面板可见让用户手动操作（绝不卡死）。
    BOOL wantUndo = currentlyActive;
    __weak UIViewController *weakVC = interactionVC;
    DKInstagramArmSilentSharePanelRepost(interactionVC, awemeID, wantUndo, ^(BOOL succeeded, BOOL isNowReposted) {
        UIViewController *sVC = weakVC;
        if (!succeeded) return;
        UIWindow *win = sVC.viewIfLoaded.window ?: DKInsActiveKeyWindow();
        if (win && DKInstagramStyleEnabled()) {
            [DKInstagramLikeAnimation showRepostToastInWindow:win
                                                     reposted:isNowReposted
                                                  bottomInset:0.0
                                                       onUndo:isNowReposted ? ^{
                UIViewController *uVC = weakVC;
                if (uVC) DKInsTriggerRepostAction(uVC);
            } : nil];
        }
        DKInstagramRightRailRefresh();
    });

    SEL sharePanelSel = NSSelectorFromString(@"showSharePanel");
    if ([interactionVC respondsToSelector:sharePanelSel]) {
        ((void (*)(id, SEL))objc_msgSend)(interactionVC, sharePanelSel);
        gInsHitRepost++;
        gInsLastRepostMethod = wantUndo ? @"silentSharePanel.undo" : @"silentSharePanel.repost";
        return YES;
    }
    SEL shareBtnSel = NSSelectorFromString(@"onShareButtonTapped:");
    if ([interactionVC respondsToSelector:shareBtnSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(interactionVC, shareBtnSel, nil);
        gInsHitRepost++;
        gInsLastRepostMethod = wantUndo ? @"silentShareBtn.undo" : @"silentShareBtn.repost";
        return YES;
    }

    // 尝试 AWEShareService 全局入口兜底
    Class shareSvcCls = NSClassFromString(@"AWEShareService");
    if (shareSvcCls && curModel && [shareSvcCls respondsToSelector:NSSelectorFromString(@"sharedInstance")]) {
        id svc = ((id (*)(id, SEL))objc_msgSend)(shareSvcCls, NSSelectorFromString(@"sharedInstance"));
        SEL showSel = NSSelectorFromString(@"showPanelWithAweme:extraLogInfo:onViewController:");
        if (svc && [svc respondsToSelector:showSel]) {
            @try {
                ((void (*)(id, SEL, id, id, id))objc_msgSend)(svc, showSel, curModel, nil, interactionVC);
                gInsHitRepost++;
                gInsLastRepostMethod = @"silentShareService.repost";
                return YES;
            } @catch (__unused NSException *e) {}
        }
    }

    DKInsShowLightweightToast(interactionVC, @"当前视频暂不支持原生转发");
    return NO;
}

BOOL DKInsOpenCommentPanelForInteractionVC(UIViewController *interactionVC) {
    if (!interactionVC) return NO;
    // 1. 最稳妥原生入口（与 DKDoubleTapComment 同源：自动顶部缩小视频 + 弹出完整原生评论流）
    SEL performSel = NSSelectorFromString(@"performCommentAction");
    if ([interactionVC respondsToSelector:performSel]) {
        @try {
            ((void (*)(id, SEL))objc_msgSend)(interactionVC, performSel);
            return YES;
        } @catch (__unused NSException *e) {}
    }
    SEL clickSel = NSSelectorFromString(@"onCommentButtonClicked:");
    if ([interactionVC respondsToSelector:clickSel]) {
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(interactionVC, clickSel, nil);
            return YES;
        } @catch (__unused NSException *e) {}
    }
    UIView *rightStack = DKInsSafeValue(interactionVC, @"rightContainerView");
    if ([rightStack isKindOfClass:UIStackView.class]) {
        for (UIView *row in ((UIStackView *)rightStack).arrangedSubviews) {
            id elem = DKInsSafeValue(row, @"element");
            if (elem && [NSStringFromClass([elem class]) containsString:@"CommentElement"]) {
                if (DKInsInvokeNativeTapOnView(row)) return YES;
            }
        }
    }
    return NO;
}

#pragma mark - 作者信息、真实关注与主页/音乐跳转

void DKInsRecordProfilePictureViewUserID(UIView *picView, NSString *userID) {
    if (!picView) return;
    objc_setAssociatedObject(picView, &kDKInsPicViewBoundUIDKey, userID, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

static void DKInsCollectURLStringsFromModel(id urlModel, NSMutableArray<NSString *> *preferred, NSMutableArray<NSString *> *others) {
    if (!urlModel) return;
    NSArray *lists = @[
        DKInsSafeValue(urlModel, @"URLList") ?: @[],
        DKInsSafeValue(urlModel, @"originURLList") ?: @[],
    ];
    for (id list in lists) {
        if (![list isKindOfClass:NSArray.class]) continue;
        for (id item in (NSArray *)list) {
            if (![item isKindOfClass:NSString.class] || ![(NSString *)item hasPrefix:@"http"]) continue;
            NSString *s = (NSString *)item;
            if ([preferred containsObject:s] || [others containsObject:s]) continue;
            NSString *low = s.lowercaseString;
            BOOL isCustomCodec = ([low containsString:@".avis"] || [low containsString:@".avif"] || [low containsString:@"awebp"]);
            if (!isCustomCodec) {
                [preferred addObject:s];
            } else {
                [others addObject:s];
            }
        }
    }
}

static NSString *DKInsExtractURLString(id urlModel) {
    if (!urlModel) return nil;
    NSMutableArray<NSString *> *preferred = [NSMutableArray arrayWithCapacity:4];
    NSMutableArray<NSString *> *others = [NSMutableArray arrayWithCapacity:4];
    DKInsCollectURLStringsFromModel(urlModel, preferred, others);
    return preferred.firstObject ?: others.firstObject;
}

NSArray<NSString *> *DKInsExtractModelAvatarURLs(id model) {
    if (!model) return @[];
    id author = DKInsSafeValue(model, @"author");
    if (!author) return @[];
    NSMutableArray<NSString *> *preferred = [NSMutableArray arrayWithCapacity:6];
    NSMutableArray<NSString *> *others = [NSMutableArray arrayWithCapacity:6];
    DKInsCollectURLStringsFromModel(DKInsSafeValue(author, @"avatarThumb"), preferred, others);
    DKInsCollectURLStringsFromModel(DKInsSafeValue(author, @"avatarMedium"), preferred, others);
    DKInsCollectURLStringsFromModel(DKInsSafeValue(author, @"avatarLarger"), preferred, others);
    if (others.count > 0) [preferred addObjectsFromArray:others];
    return [preferred copy];
}

NSString *DKInsExtractModelAuthorUID(id model) {
    if (!model) return nil;
    id author = DKInsSafeValue(model, @"author");
    if (!author) return nil;
    return DKInsSafeString(author, @"userID") ?: DKInsSafeString(author, @"uid");
}

NSString *DKInsExtractModelAvatarURL(id model) {
    return DKInsExtractModelAvatarURLs(model).firstObject;
}

static UIImage *DKInsExtractLiveAvatarImageForUID(UIViewController *interactionVC, NSString *expectedUID) {
    UIView *root = interactionVC.viewIfLoaded;
    if (!root) return nil;
    Class picCls = NSClassFromString(@"AWEPlayInteractionUserProfilePictureView");
    UIView *picView = picCls ? DKInsFindViewOfClass(root, picCls, 10) : nil;
    if (!picView) return nil;

    if (expectedUID.length > 0) {
        NSString *boundUID = objc_getAssociatedObject(picView, &kDKInsPicViewBoundUIDKey);
        if (boundUID.length > 0) {
            if (![boundUID isEqualToString:expectedUID]) return nil;
        } else {
            // 严禁在 Cell 延迟交互更新期或 directModel 尚未绑定（nil）时误取复用残留的上一条视频头像！
            if (DKInsInteractionOwnerHasDeferredUpdate(interactionVC, NULL)) return nil;
            id directModel = DKInsSafeValue(interactionVC, @"model");
            id directAuthor = DKInsSafeValue(directModel, @"author");
            NSString *directUID = DKInsSafeString(directAuthor, @"userID") ?: DKInsSafeString(directAuthor, @"uid");
            if (directUID.length == 0 || ![directUID isEqualToString:expectedUID]) return nil;
        }
    } else if (DKInsInteractionOwnerHasDeferredUpdate(interactionVC, NULL)) {
        return nil;
    }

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

DKInsAuthorSnapshot *DKInsReadAuthorSnapshot(UIViewController *interactionVC) {
    return DKInsReadAuthorSnapshotFast(interactionVC, YES);
}

DKInsAuthorSnapshot *DKInsReadAuthorSnapshotFast(UIViewController *interactionVC, BOOL includeMusicAndViewTree) {
    DKInsAuthorSnapshot *snap = [DKInsAuthorSnapshot new];
    id model = DKInsModelForInteraction(interactionVC);
    snap.model = model;
    snap.awemeID = DKInsSafeString(model, @"itemID") ?: [NSString stringWithFormat:@"%p", model ?: interactionVC];

    id author = DKInsSafeValue(model, @"author");
    snap.authorName = DKInsSafeString(author, @"nickname")
        ?: DKInsSafeString(author, @"uniqueID")
        ?: DKInsSafeString(author, @"shortID");
    if (!snap.authorName.length && interactionVC.viewIfLoaded) {
        // 模型昵称未就绪时回落读取原生左侧作者标签（去掉前缀 @），绝不留空
        UIView *leftStack = DKInsSafeValue(interactionVC, @"leftContainerView");
        if ([leftStack isKindOfClass:UIStackView.class]) {
            for (UIView *row in ((UIStackView *)leftStack).arrangedSubviews) {
                id elem = DKInsSafeValue(row, @"element");
                if (elem && [NSStringFromClass([elem class]) containsString:@"Author"]) {
                    UILabel *lbl = (UILabel *)DKInsFindViewOfClass(row, UILabel.class, 6);
                    NSString *txt = [lbl.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                    if ([txt hasPrefix:@"@"]) txt = [txt substringFromIndex:1];
                    if (txt.length) { snap.authorName = txt; break; }
                }
            }
        }
    }
    snap.authorUID = DKInsSafeString(author, @"userID") ?: DKInsSafeString(author, @"uid");
    snap.avatarURLs = DKInsExtractModelAvatarURLs(model);
    snap.avatarURL = snap.avatarURLs.firstObject;
    UIImage *cachedAvatar = DKInsCachedAvatarImageForCandidates(snap.avatarURLs, snap.authorUID);
    if (cachedAvatar) {
        snap.liveAvatarImage = cachedAvatar;
    } else {
        snap.liveAvatarImage = DKInsExtractLiveAvatarImageForUID(interactionVC, snap.authorUID);
        if (snap.liveAvatarImage) {
            DKInsStoreAvatarImageForCandidates(snap.liveAvatarImage, snap.avatarURLs, snap.authorUID);
        }
    }

    BOOL fsFound = NO;
    long long fs = DKInsSafeLongLong(author, @"followStatus", &fsFound);
    snap.followStatus = fsFound ? (NSInteger)fs : 0;

    BOOL isSelf = NO;
    BOOL selfFound = NO;
    long long sVal = DKInsSafeLongLong(author, @"isCurrentUser", &selfFound);
    if (selfFound) isSelf = (sVal != 0);
    snap.isSelfAuthor = isSelf;

    if (includeMusicAndViewTree) {
        // 真实音乐数据：仅在打开「=」更多菜单或展开详情时读取，刷视频热路径跳过 12 层视图树扫描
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
        snap.musicCoverURL = DKInsExtractURLString(DKInsSafeValue(music, @"coverThumb"))
            ?: DKInsExtractURLString(DKInsSafeValue(music, @"coverMedium"))
            ?: DKInsExtractURLString(DKInsSafeValue(music, @"avatarThumb"))
            ?: snap.avatarURL;
        if (interactionVC.viewIfLoaded) {
            Class mcCls = NSClassFromString(@"AWEMusicCoverButton");
            UIView *mcBtn = mcCls ? DKInsFindViewOfClass(interactionVC.viewIfLoaded, mcCls, 12) : nil;
            UIImageView *ownerIV = DKInsSafeValue(mcBtn, @"ownerImageView");
            if ([ownerIV isKindOfClass:UIImageView.class] && ownerIV.image.size.width > 1.0) {
                snap.liveMusicCoverImage = ownerIV.image;
            }
        }
        if (!snap.liveMusicCoverImage) snap.liveMusicCoverImage = snap.liveAvatarImage;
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

    // 真实发布日期（如「11月27日」或跨年「2025年11月27日」，与 Instagram 图四完全一致）
    BOOL ctFound = NO;
    long long createSec = DKInsSafeLongLong(model, @"createTime", &ctFound);
    if (!ctFound || createSec <= 0) {
        id ctObj = DKInsSafeValue(model, @"createTime");
        if ([ctObj respondsToSelector:@selector(doubleValue)]) {
            createSec = (long long)[ctObj doubleValue];
        }
    }
    if (createSec > 1000000000LL) {
        if (createSec > 100000000000LL) createSec /= 1000LL; // 兼容毫秒时间戳
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)createSec];
        NSCalendar *cal = [NSCalendar currentCalendar];
        NSDateComponents *dc = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay) fromDate:date];
        NSDateComponents *now = [cal components:NSCalendarUnitYear fromDate:[NSDate date]];
        if (dc.year == now.year) {
            snap.publishDateText = [NSString stringWithFormat:@"%ld月%ld日", (long)dc.month, (long)dc.day];
        } else {
            snap.publishDateText = [NSString stringWithFormat:@"%ld年%ld月%ld日", (long)dc.year, (long)dc.month, (long)dc.day];
        }
    } else {
        snap.publishDateText = @"";
    }
    return snap;
}

BOOL DKInsOpenAuthorProfile(UIViewController *interactionVC) {
    if (!interactionVC) return NO;
    DKProfileSwipeMarkNonSwipeEntry(DKProfileEntrySourceAvatarTap);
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

static BOOL DKInsOpenRouterURL(NSString *urlString) {
    if (urlString.length == 0) return NO;
    Class routerCls = NSClassFromString(@"AWERouter");
    if (!routerCls) return NO;
    SEL canSel = NSSelectorFromString(@"canOpenURLString:");
    if ([routerCls respondsToSelector:canSel]) {
        NSMethodSignature *csig = [routerCls methodSignatureForSelector:canSel];
        if (csig && csig.numberOfArguments == 3 && (csig.methodReturnType[0] == 'B' || csig.methodReturnType[0] == 'c')) {
            BOOL ok = NO;
            @try {
                ok = ((BOOL (*)(id, SEL, id))objc_msgSend)(routerCls, canSel, urlString);
            } @catch (__unused NSException *e) { ok = NO; }
            if (!ok) return NO;
        }
    }
    for (NSString *selName in @[ @"transferToURLString:", @"openURLString:" ]) {
        SEL sel = NSSelectorFromString(selName);
        if (![routerCls respondsToSelector:sel]) continue;
        NSMethodSignature *sig = [routerCls methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 3) continue;
        @try {
            if (sig.methodReturnType[0] == 'B' || sig.methodReturnType[0] == 'c') {
                if (((BOOL (*)(id, SEL, id))objc_msgSend)(routerCls, sel, urlString)) return YES;
            } else {
                ((void (*)(id, SEL, id))objc_msgSend)(routerCls, sel, urlString);
                return YES;
            }
        } @catch (__unused NSException *e) {}
    }
    return NO;
}

static NSString *DKInsExtractMusicID(id model) {
    id music = DKInsSafeValue(model, @"music");
    if (!music) return nil;
    for (NSString *k in @[ @"musicID", @"idStr", @"mid", @"songID", @"id" ]) {
        id v = DKInsSafeValue(music, k);
        if ([v isKindOfClass:NSString.class] && [(NSString *)v length] > 0) return (NSString *)v;
        if ([v isKindOfClass:NSNumber.class] && [v longLongValue] > 0) return [v stringValue];
    }
    return nil;
}

static BOOL DKInsTryInvokeMusicElementClick(id elem, UIView *senderView, NSString **methodOut) {
    if (!elem) return NO;
    NSArray<NSString *> *sels = @[
        @"didClickMusicView:", @"didClickMusicView",
        @"onMusicButtonClicked:", @"onMusicButtonClicked",
        @"enterMusicDetail:", @"enterMusicDetail",
        @"musicButtonClicked:", @"musicCoverTapped:",
        @"didTapMusicView:", @"didTapMusicView",
        @"handleMusicTap:", @"clickMusicButton:",
        @"didClickAction:", @"didClickAction",
        @"didTap:", @"handleTap:",
    ];
    for (NSString *selName in sels) {
        SEL sel = NSSelectorFromString(selName);
        if (![elem respondsToSelector:sel]) continue;
        NSMethodSignature *sig = [elem methodSignatureForSelector:sel];
        if (!sig) continue;
        char rt = sig.methodReturnType[0];
        if (rt != 'v' && rt != 'B' && rt != 'c') continue;
        @try {
            if (sig.numberOfArguments == 2) {
                ((void (*)(id, SEL))objc_msgSend)(elem, sel);
                if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([elem class]), selName];
                return YES;
            } else if (sig.numberOfArguments == 3 && [sig getArgumentTypeAtIndex:2][0] == '@') {
                ((void (*)(id, SEL, id))objc_msgSend)(elem, sel, senderView);
                if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([elem class]), selName];
                return YES;
            }
        } @catch (__unused NSException *e) {}
    }
    unsigned int mCount = 0;
    Method *methods = class_copyMethodList([elem class], &mCount);
    if (methods) {
        SEL chosen = NULL;
        for (unsigned int i = 0; i < mCount; i++) {
            SEL sel = method_getName(methods[i]);
            NSString *low = NSStringFromSelector(sel).lowercaseString;
            if (!([low containsString:@"music"] || [low containsString:@"audio"] || [low containsString:@"song"])) continue;
            if (!([low containsString:@"click"] || [low containsString:@"tap"] || [low containsString:@"enter"])) continue;
            if ([low containsString:@"track"] || [low containsString:@"log"] || [low containsString:@"report"]
                || [low containsString:@"anim"] || [low containsString:@"show"] || [low containsString:@"hide"]
                || [low containsString:@"config"] || [low containsString:@"update"] || [low hasPrefix:@"set"]
                || [low hasPrefix:@"is"] || [low hasPrefix:@"can"] || [low hasPrefix:@"should"]) {
                continue;
            }
            NSMethodSignature *sig = [elem methodSignatureForSelector:sel];
            if (!sig) continue;
            char rt = sig.methodReturnType[0];
            if (rt != 'v' && rt != 'B' && rt != 'c') continue;
            if (sig.numberOfArguments == 2
                || (sig.numberOfArguments == 3 && [sig getArgumentTypeAtIndex:2][0] == '@')) {
                chosen = sel;
                break;
            }
        }
        free(methods);
        if (chosen) {
            NSMethodSignature *sig = [elem methodSignatureForSelector:chosen];
            @try {
                if (sig.numberOfArguments == 2) ((void (*)(id, SEL))objc_msgSend)(elem, chosen);
                else ((void (*)(id, SEL, id))objc_msgSend)(elem, chosen, senderView);
                if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([elem class]), NSStringFromSelector(chosen)];
                return YES;
            } @catch (__unused NSException *e) {}
        }
    }
    return NO;
}

BOOL DKInsOpenMusicDetail(UIViewController *interactionVC) {
    if (!interactionVC) return NO;
    UIView *root = interactionVC.viewIfLoaded;

    // 1. 优先命中视频页内真实存在的 AWEMusicCoverButton / AWEPlayInteractionMusicView / 单曲样式视图
    //    （注意：抖音 41.x 中 [interactionVC enterMusicDetail:nil] 为空桩，必须优先走真实控件与元素链路！）
    UIView *mcBtn = nil;
    for (NSString *clsName in @[
        @"AWEMusicCoverButton",
        @"AWEPlayInteractionSingleSongMusicStyleView",
        @"AWEPlayInteractionMusicView",
    ]) {
        Class cls = NSClassFromString(clsName);
        UIView *found = (cls && root) ? DKInsFindViewOfClass(root, cls, 14) : nil;
        if (found) {
            mcBtn = found;
            break;
        }
    }

    if (mcBtn) {
        NSMutableArray<UIView *> *unhiddenViews = [NSMutableArray array];
        NSMutableArray<NSNumber *> *savedAlphas = [NSMutableArray array];
        for (UIView *p = mcBtn; p && p != root; p = p.superview) {
            if (p.isHidden) {
                [unhiddenViews addObject:p];
                [savedAlphas addObject:@(p.alpha)];
                p.alpha = 0.0;
                p.hidden = NO;
            }
        }
        BOOL opened = NO;
        @try {
            // 1a. 沿音乐按钮向上依次尝试 UIControl 事件与原生单击手势（按钮本体 -> 音乐样式容器 -> 音乐元素壳）
            for (UIView *cur = mcBtn; cur && cur != root; cur = cur.superview) {
                if (DKInsInvokeNativeTapOnView(cur)) {
                    gInsLastMusicMethod = [NSString stringWithFormat:@"tap(%@)", NSStringFromClass(cur.class)];
                    opened = YES;
                    break;
                }
                if ([NSStringFromClass(cur.class) isEqualToString:@"AWEBaseElementView"]) break;
            }
            // 1b. 若视图本身由元素控制器响应点击，直接触发对应音乐元素的真实点击方法
            if (!opened) {
                UIView *rightStack = DKInsSafeValue(interactionVC, @"rightContainerView");
                id musicElem = DKInsFindElementInStack(rightStack, @"AWEPlayInteractionMusicAiRefactorElement")
                    ?: DKInsFindElementInStack(rightStack, @"AWEPlayInteractionMusicElement")
                    ?: DKInsFindElementInStack(rightStack, @"MusicElement");
                NSString *em = nil;
                if (musicElem && DKInsTryInvokeMusicElementClick(musicElem, mcBtn, &em)) {
                    gInsLastMusicMethod = em ?: @"musicElement";
                    opened = YES;
                }
            }
        } @finally {
            for (NSUInteger i = 0; i < unhiddenViews.count; i++) {
                unhiddenViews[i].hidden = YES;
                unhiddenViews[i].alpha = savedAlphas[i].doubleValue;
            }
        }
        if (opened) {
            gInsHitMusicDetail++;
            return YES;
        }
    }

    // 2. 尝试左侧原生滚动音乐条 AWEInteractionMusicInfoView
    Class mCls = NSClassFromString(@"AWEInteractionMusicInfoView");
    UIView *mView = (mCls && root) ? DKInsFindViewOfClass(root, mCls, 12) : nil;
    if (mView) {
        SEL didClick = NSSelectorFromString(@"didClickAction");
        if ([mView respondsToSelector:didClick]) {
            ((void (*)(id, SEL))objc_msgSend)(mView, didClick);
            gInsHitMusicDetail++;
            gInsLastMusicMethod = @"AWEInteractionMusicInfoView.didClickAction";
            return YES;
        }
        if (DKInsInvokeNativeTapOnView(mView)) {
            gInsHitMusicDetail++;
            gInsLastMusicMethod = @"AWEInteractionMusicInfoView.tap";
            return YES;
        }
    }

    // 3. 通过抖音真实 AWERouter 跳转当前作品原声详情页（经 canOpenURLString: 校验）
    id model = DKInsModelForInteraction(interactionVC);
    NSString *musicID = DKInsExtractMusicID(model);
    if (musicID.length) {
        NSString *itemID = DKInsSafeString(model, @"itemID") ?: @"";
        NSString *refer = DKInsSafeString(interactionVC, @"referString") ?: @"homepage_hot";
        NSArray<NSString *> *urls = @[
            [NSString stringWithFormat:@"aweme://music/detail/%@?enter_from=%@&aweme_id=%@", musicID, refer, itemID],
            [NSString stringWithFormat:@"snssdk1128://music/detail/%@?enter_from=%@&aweme_id=%@", musicID, refer, itemID],
        ];
        for (NSString *u in urls) {
            if (DKInsOpenRouterURL(u)) {
                gInsHitMusicDetail++;
                gInsLastMusicMethod = @"AWERouter(music/detail)";
                return YES;
            }
        }
    }

    // 4. 最终兜底：携带非空 sender 调用控制器接口
    SEL clickSel = NSSelectorFromString(@"onMusicButtonClicked:");
    if ([interactionVC respondsToSelector:clickSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(interactionVC, clickSel, mcBtn ?: root);
        gInsHitMusicDetail++;
        gInsLastMusicMethod = @"interactionVC.onMusicButtonClicked:";
        return YES;
    }
    SEL enterSel = NSSelectorFromString(@"enterMusicDetail:");
    if ([interactionVC respondsToSelector:enterSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(interactionVC, enterSel, mcBtn ?: root);
        gInsHitMusicDetail++;
        gInsLastMusicMethod = @"interactionVC.enterMusicDetail:";
        return YES;
    }
    return NO;
}

#pragma mark - 动态运行时发现：关系服务（原地取关）与长按业务 VM（第六键菜单）

static NSArray<Class> *DKInsDiscoverRelationServiceClasses(void) {
    static NSArray<Class> *cached = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray<Class> *found = [NSMutableArray array];
        // 1. 优先置顶已知常见类名
        for (NSString *name in @[
            @"AWERelationActionManager", @"AWERelationActionManagerImpl",
            @"AWERelationService", @"AWERelationServiceImpl",
            @"AWEUserRelationManager", @"AWEUserRelationService", @"AWEUserRelationServiceImpl",
            @"AWEUserActionManager", @"AWEUserActionManagerImpl",
            @"AWEFollowActionManager", @"AWEFollowService", @"AWEFollowServiceImpl",
            @"AWEUserService", @"AWEUserServiceImpl",
            @"AWERelationCommonService", @"AWERelationNetworkManager",
            @"AWEUserNetwork", @"AFDUserRelationService", @"AFDUserRelationManager",
        ]) {
            Class c = NSClassFromString(name);
            if (c && ![found containsObject:c]) [found addObject:c];
        }
        // 2. 一次性遍历已加载类，发现抖音 41.x 模块化后的 *Relation* / *Follow* Manager/Service/Impl 类
        unsigned int count = 0;
        Class *classes = objc_copyClassList(&count);
        if (classes) {
            for (unsigned int i = 0; i < count; i++) {
                Class c = classes[i];
                const char *cname = class_getName(c);
                if (!cname) continue;
                if (strncmp(cname, "AWE", 3) != 0 && strncmp(cname, "AFD", 3) != 0 && strncmp(cname, "IES", 3) != 0) {
                    continue;
                }
                if (!strstr(cname, "Relation") && !strstr(cname, "Follow") && !strstr(cname, "UserAction")) {
                    continue;
                }
                if (!strstr(cname, "Manager") && !strstr(cname, "Service") && !strstr(cname, "Action")
                    && !strstr(cname, "Helper") && !strstr(cname, "Network") && !strstr(cname, "Request")
                    && !strstr(cname, "Impl")) {
                    continue;
                }
                if (strstr(cname, "View") || strstr(cname, "Cell") || strstr(cname, "Controller")
                    || strstr(cname, "Layout") || strstr(cname, "Track") || strstr(cname, "Log")
                    || strstr(cname, "Model") || strstr(cname, "Config") || strstr(cname, "Test")
                    || strstr(cname, "Button") || strstr(cname, "Icon") || strstr(cname, "Tag")
                    || strstr(cname, "List") || strstr(cname, "Alert") || strstr(cname, "Dialog")
                    || strstr(cname, "Guide") || strstr(cname, "Prompt")) {
                    continue;
                }
                if (![found containsObject:c]) [found addObject:c];
            }
            free(classes);
        }
        cached = [found copy];
    });
    return cached;
}

static NSArray<Class> *DKInsDiscoverRelationContextClasses(void) {
    static NSArray<Class> *cached = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray<Class> *found = [NSMutableArray array];
        for (NSString *name in @[
            @"AWERelationContext", @"AWEFollowContext", @"AWEUserRelationContext",
            @"AWEUserFollowContext", @"AWERelationActionContext", @"AWEFollowActionContext",
        ]) {
            Class c = NSClassFromString(name);
            if (c && ![found containsObject:c]) [found addObject:c];
        }
        unsigned int count = 0;
        Class *classes = objc_copyClassList(&count);
        if (classes) {
            for (unsigned int i = 0; i < count; i++) {
                const char *cname = class_getName(classes[i]);
                if (!cname) continue;
                if (strncmp(cname, "AWE", 3) != 0 && strncmp(cname, "AFD", 3) != 0) continue;
                if (!strstr(cname, "Context")) continue;
                if (!strstr(cname, "Relation") && !strstr(cname, "Follow")) continue;
                if (strstr(cname, "View") || strstr(cname, "Controller") || strstr(cname, "Cell")) continue;
                if (![found containsObject:classes[i]]) [found addObject:classes[i]];
            }
            free(classes);
        }
        cached = [found copy];
    });
    return cached;
}

static void DKInsCollectHTSServiceInstances(NSMutableArray<id> *receivers) {
    Class centerCls = NSClassFromString(@"HTSServiceCenter");
    if (!centerCls) return;
    id center = nil;
    for (NSString *s in @[ @"defaultCenter", @"sharedCenter", @"sharedInstance" ]) {
        SEL sel = NSSelectorFromString(s);
        if ([centerCls respondsToSelector:sel]) {
            NSMethodSignature *sig = [centerCls methodSignatureForSelector:sel];
            if (sig && sig.numberOfArguments == 2 && sig.methodReturnType[0] == '@') {
                center = ((id (*)(id, SEL))objc_msgSend)(centerCls, sel);
                if (center) break;
            }
        }
    }
    if (!center) return;
    SEL getSel = NSSelectorFromString(@"getService:");
    if (![center respondsToSelector:getSel]) getSel = NSSelectorFromString(@"serviceForProtocol:");
    if (![center respondsToSelector:getSel]) return;

    NSArray<NSString *> *protoNames = @[
        @"AWERelationActionManager", @"AWERelationActionManagerProtocol",
        @"AWERelationService", @"AWERelationServiceProtocol",
        @"AWEUserRelationService", @"AWEUserRelationServiceProtocol",
        @"AWEFollowService", @"AWEFollowServiceProtocol",
        @"AWEUserService", @"AWEUserServiceProtocol",
        @"AWERelationCommonService", @"AWERelationCommonServiceProtocol",
        @"AFDUserRelationService", @"AFDUserRelationServiceProtocol",
    ];
    for (NSString *pname in protoNames) {
        Protocol *proto = NSProtocolFromString(pname);
        if (!proto) continue;
        @try {
            id svc = ((id (*)(id, SEL, Protocol *))objc_msgSend)(center, getSel, proto);
            if (svc && ![receivers containsObject:svc]) [receivers addObject:svc];
        } @catch (__unused NSException *e) {}
    }
}

static BOOL DKInsSafeSetPropertyIfResponds(id target, NSString *setterName, id value) {
    if (!target || !setterName.length || !value) return NO;
    SEL sel = NSSelectorFromString(setterName);
    if (![target respondsToSelector:sel]) return NO;
    NSMethodSignature *sig = [target methodSignatureForSelector:sel];
    if (!sig || sig.numberOfArguments != 3) return NO;
    const char *t = [sig getArgumentTypeAtIndex:2];
    if (!t) return NO;
    if (t[0] == '@') {
        ((void (*)(id, SEL, id))objc_msgSend)(target, sel, value);
        return YES;
    }
    if ((t[0] == 'q' || t[0] == 'Q' || t[0] == 'i' || t[0] == 'I' || t[0] == 'l' || t[0] == 'L'
         || t[0] == 'B' || t[0] == 'c')
        && [value respondsToSelector:@selector(longLongValue)]) {
        ((void (*)(id, SEL, long long))objc_msgSend)(target, sel, [value longLongValue]);
        return YES;
    }
    return NO;
}

static id DKInsBuildRelationContextForClass(Class ctxCls, id model, id author, UIViewController *vc) {
    if (!ctxCls) return nil;
    @try {
        id relCtx = [[ctxCls alloc] init];
        if (!relCtx) return nil;
        NSString *uid = DKInsSafeString(author, @"userID") ?: DKInsSafeString(author, @"uid");
        NSString *secUid = DKInsSafeString(author, @"secUid") ?: DKInsSafeString(author, @"secUserID");
        NSString *itemID = DKInsSafeString(model, @"itemID");
        NSString *refer = DKInsSafeString(vc, @"referString") ?: @"homepage_hot";
        NSString *enterFrom = DKInsSafeString(vc, @"enterFrom") ?: refer;
        DKInsSafeSetPropertyIfResponds(relCtx, @"setUser:", author);
        if (uid.length) {
            DKInsSafeSetPropertyIfResponds(relCtx, @"setUserID:", uid);
            DKInsSafeSetPropertyIfResponds(relCtx, @"setUid:", uid);
        }
        if (secUid.length) {
            DKInsSafeSetPropertyIfResponds(relCtx, @"setSecUserID:", secUid);
            DKInsSafeSetPropertyIfResponds(relCtx, @"setSecUid:", secUid);
        }
        if (itemID.length) {
            DKInsSafeSetPropertyIfResponds(relCtx, @"setItemID:", itemID);
            DKInsSafeSetPropertyIfResponds(relCtx, @"setAwemeID:", itemID);
        }
        if (model) DKInsSafeSetPropertyIfResponds(relCtx, @"setAwemeModel:", model);
        DKInsSafeSetPropertyIfResponds(relCtx, @"setEnterFrom:", enterFrom);
        DKInsSafeSetPropertyIfResponds(relCtx, @"setReferString:", refer);
        DKInsSafeSetPropertyIfResponds(relCtx, @"setFromPageType:", @0);
        DKInsSafeSetPropertyIfResponds(relCtx, @"setChannelID:", @0);
        DKInsSafeSetPropertyIfResponds(relCtx, @"setNeedMarkFriends:", @NO);
        return relCtx;
    } @catch (__unused NSException *e) {
        return nil;
    }
}

static BOOL DKInsIsUnfollowActionSelectorName(NSString *low) {
    if (!low.length || ![low containsString:@"unfollow"]) return NO;
    NSArray<NSString *> *banned = @[
        @"didfinish", @"will", @"track", @"log", @"metric", @"check", @"status", @"update",
        @"refresh", @"sync", @"notify", @"broadcast", @"alert", @"dialog", @"confirm", @"sheet",
        @"pop", @"toast", @"guide", @"cache", @"local", @"mock", @"view", @"button", @"icon",
        @"anim", @"show", @"hide", @"remove", @"clear", @"reset", @"delegate", @"observer",
        @"handler", @"callback", @"block", @"label", @"title", @"text", @"color", @"image",
        @"batch", @"all", @"group", @"topic", @"hashtag", @"challenge", @"music", @"poi",
        @"shop", @"store", @"product", @"brand", @"live", @"room", @"anchor", @"circle",
    ];
    for (NSString *b in banned) {
        if ([low containsString:b]) return NO;
    }
    if ([low hasPrefix:@"set"] || [low hasPrefix:@"get"] || [low hasPrefix:@"is"]
        || [low hasPrefix:@"has"] || [low hasPrefix:@"can"] || [low hasPrefix:@"should"]
        || [low hasPrefix:@"p_"] || [low hasPrefix:@"_"]) {
        return NO;
    }
    return YES;
}

static BOOL DKInsTryInvokeRelationMethodOnReceiver(id recv,
                                                   SEL sel,
                                                   NSArray *contexts,
                                                   id author,
                                                   NSString *uid,
                                                   NSString *secUid,
                                                   void (^completion)(intptr_t, intptr_t),
                                                   NSString **methodOut) {
    if (!recv || !sel || ![recv respondsToSelector:sel]) return NO;
    NSMethodSignature *sig = [recv methodSignatureForSelector:sel];
    if (!sig) return NO;
    char rt = sig.methodReturnType[0];
    if (rt != 'v' && rt != 'B' && rt != 'c' && rt != '@') return NO;
    NSString *selName = NSStringFromSelector(sel);
    NSString *low = selName.lowercaseString;
    NSUInteger n = sig.numberOfArguments;
    id primaryCtx = contexts.firstObject;

    @try {
        if (n == 4) {
            char t2 = [sig getArgumentTypeAtIndex:2][0];
            char t3 = [sig getArgumentTypeAtIndex:3][0];
            if (t2 == '@' && t3 == '@') {
                BOOL wantsUser = ([low containsString:@"user:"] && ![low containsString:@"userid:"]
                                  && ![low containsString:@"context"]);
                BOOL wantsUID = ([low containsString:@"userid:"] || [low containsString:@"uid:"]);
                id arg2 = wantsUID ? uid : (wantsUser ? author : (primaryCtx ?: author));
                if (!arg2) return NO;
                ((void (*)(id, SEL, id, id))objc_msgSend)(recv, sel, arg2, completion);
                if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([recv class]), selName];
                return YES;
            }
        } else if (n == 5) {
            char t2 = [sig getArgumentTypeAtIndex:2][0];
            char t3 = [sig getArgumentTypeAtIndex:3][0];
            char t4 = [sig getArgumentTypeAtIndex:4][0];
            if (t2 == '@' && t3 == '@' && t4 == '@') {
                if (([low containsString:@"userid:"] || [low containsString:@"uid:"])
                    && ([low containsString:@"secuserid:"] || [low containsString:@"secuid:"])) {
                    if (!uid.length) return NO;
                    ((void (*)(id, SEL, id, id, id))objc_msgSend)(recv, sel, uid, secUid ?: @"", completion);
                    if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([recv class]), selName];
                    return YES;
                }
                if ([low containsString:@"context"] && primaryCtx && author) {
                    ((void (*)(id, SEL, id, id, id))objc_msgSend)(recv, sel, author, primaryCtx, completion);
                    if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([recv class]), selName];
                    return YES;
                }
                if (([low containsString:@"param"] || [low containsString:@"extra"] || [low containsString:@"track"])
                    && (primaryCtx || author)) {
                    BOOL wantsUser = ([low containsString:@"user:"] && ![low containsString:@"userid:"]);
                    id arg2 = wantsUser ? author : (primaryCtx ?: author);
                    ((void (*)(id, SEL, id, id, id))objc_msgSend)(recv, sel, arg2, @{}, completion);
                    if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([recv class]), selName];
                    return YES;
                }
            } else if (t2 == '@' && (t3 == 'q' || t3 == 'Q' || t3 == 'i' || t3 == 'I' || t3 == 'l') && t4 == '@') {
                BOOL wantsUID = ([low containsString:@"userid:"] || [low containsString:@"uid:"]);
                BOOL wantsUser = ([low containsString:@"user:"] && ![low containsString:@"userid:"]);
                id arg2 = wantsUID ? uid : (wantsUser ? author : (primaryCtx ?: author));
                if (!arg2) return NO;
                ((void (*)(id, SEL, id, long long, id))objc_msgSend)(recv, sel, arg2, 0, completion);
                if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([recv class]), selName];
                return YES;
            }
        } else if (n == 6) {
            char t2 = [sig getArgumentTypeAtIndex:2][0];
            char t3 = [sig getArgumentTypeAtIndex:3][0];
            char t4 = [sig getArgumentTypeAtIndex:4][0];
            char t5 = [sig getArgumentTypeAtIndex:5][0];
            BOOL t3Int = (t3 == 'q' || t3 == 'Q' || t3 == 'i' || t3 == 'I' || t3 == 'l');
            BOOL t4Int = (t4 == 'q' || t4 == 'Q' || t4 == 'i' || t4 == 'I' || t4 == 'l');
            if (t2 == '@' && t3 == '@' && t4Int && t5 == '@'
                && ([low containsString:@"userid:"] || [low containsString:@"uid:"])) {
                if (!uid.length) return NO;
                ((void (*)(id, SEL, id, id, long long, id))objc_msgSend)(recv, sel, uid, secUid ?: @"", 0, completion);
                if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([recv class]), selName];
                return YES;
            }
            if (t2 == '@' && t3Int && t4Int && t5 == '@' && (author || primaryCtx)) {
                BOOL wantsUID = ([low containsString:@"userid:"] || [low containsString:@"uid:"]);
                BOOL wantsUser = ([low containsString:@"user:"] && ![low containsString:@"userid:"]);
                id arg2 = wantsUID ? uid : (wantsUser ? author : (primaryCtx ?: author));
                if (!arg2) return NO;
                ((void (*)(id, SEL, id, long long, long long, id))objc_msgSend)(recv, sel, arg2, 0, 0, completion);
                if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([recv class]), selName];
                return YES;
            }
        } else if (n == 3 && [sig getArgumentTypeAtIndex:2][0] == '@') {
            if ([low containsString:@"completion"]) {
                // 如 [author unfollowWithCompletion:]
                if (recv == author) {
                    ((void (*)(id, SEL, id))objc_msgSend)(recv, sel, completion);
                    if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([recv class]), selName];
                    return YES;
                }
            } else {
                BOOL wantsUser = ([low containsString:@"user:"] && ![low containsString:@"userid:"]);
                id arg2 = wantsUser ? author : (primaryCtx ?: author);
                if (!arg2) return NO;
                ((void (*)(id, SEL, id))objc_msgSend)(recv, sel, arg2);
                if (methodOut) *methodOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([recv class]), selName];
                return YES;
            }
        }
    } @catch (__unused NSException *e) {
        return NO;
    }
    return NO;
}

static BOOL DKInsInvokeRelationManagerAction(UIViewController *interactionVC,
                                             BOOL doFollow,
                                             NSString **methodOut) {
    if (methodOut) *methodOut = nil;
    id model = DKInsModelForInteraction(interactionVC);
    id author = DKInsSafeValue(model, @"author");
    if (!author) return NO;

    NSString *uid = DKInsSafeString(author, @"userID") ?: DKInsSafeString(author, @"uid");
    NSString *secUid = DKInsSafeString(author, @"secUid") ?: DKInsSafeString(author, @"secUserID");

    NSMutableArray *contexts = [NSMutableArray array];
    for (Class ctxCls in DKInsDiscoverRelationContextClasses()) {
        id ctx = DKInsBuildRelationContextForClass(ctxCls, model, author, interactionVC);
        if (ctx) [contexts addObject:ctx];
    }

    // ARM64 ABI 安全回调：使用 intptr_t 参数兼容 (long long status, NSError *err) 与 (NSError *err) 两种签名，绝不误对整型执行 objc_retain。
    __weak UIViewController *weakVC = interactionVC;
    void (^completion)(intptr_t, intptr_t) = ^(__unused intptr_t p1, __unused intptr_t p2) {
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *vc = weakVC;
            if (vc) {
                SEL upd = NSSelectorFromString(@"updateFollowStatus");
                if ([vc respondsToSelector:upd]) {
                    ((void (*)(id, SEL))objc_msgSend)(vc, upd);
                }
            }
            DKInstagramAuthorOverlayRefresh();
        });
    };

    // 收集所有候选关系服务接收者（HTSServiceCenter 协议服务 + 类方法 + 单例实例 + 作者模型自身）
    NSMutableArray<id> *receivers = [NSMutableArray array];
    DKInsCollectHTSServiceInstances(receivers);
    for (Class cls in DKInsDiscoverRelationServiceClasses()) {
        if (![receivers containsObject:cls]) [receivers addObject:cls];
        for (NSString *singSelName in @[ @"sharedInstance", @"shareInstance", @"sharedManager", @"defaultManager", @"sharedService" ]) {
            SEL singSel = NSSelectorFromString(singSelName);
            if ([cls respondsToSelector:singSel]) {
                NSMethodSignature *ssig = [cls methodSignatureForSelector:singSel];
                if (ssig && ssig.numberOfArguments == 2 && ssig.methodReturnType[0] == '@') {
                    @try {
                        id inst = ((id (*)(id, SEL))objc_msgSend)(cls, singSel);
                        if (inst && ![receivers containsObject:inst]) [receivers addObject:inst];
                    } @catch (__unused NSException *e) {}
                }
            }
        }
    }
    [receivers addObject:author];

    // 1. 优先匹配已知高置信度 selector
    NSArray<NSString *> *prioritySels = doFollow
        ? @[ @"follow:completion:", @"followWithContext:completion:", @"requireLoginAndFollow:completion:",
             @"followUser:context:completion:", @"followUser:completion:", @"followUser:fromPageType:completion:",
             @"followWithUserID:secUserID:completion:" ]
        : @[ @"unfollow:completion:", @"unfollowWithContext:completion:", @"unfollowUserWithContext:completion:",
             @"unfollowUser:context:completion:", @"unfollowUser:completion:", @"unfollowUser:fromPageType:completion:",
             @"unfollowWithUserID:secUserID:completion:", @"unfollowWithUserID:secUserID:fromPageType:completion:",
             @"unfollowWithCompletion:", @"unfollow:" ];

    for (id recv in receivers) {
        for (NSString *selName in prioritySels) {
            SEL sel = NSSelectorFromString(selName);
            if (DKInsTryInvokeRelationMethodOnReceiver(recv, sel, contexts, author, uid, secUid, completion, methodOut)) {
                return YES;
            }
        }
    }

    // 2. 动态扫描已发现的关系服务类/实例上所有合法 unfollow* 方法（仅在取关路径启用）
    if (!doFollow) {
        for (id recv in receivers) {
            BOOL isClassObj = object_isClass(recv);
            Class scanCls = isClassObj ? object_getClass(recv) : [recv class];
            unsigned int mCount = 0;
            Method *methods = class_copyMethodList(scanCls, &mCount);
            if (!methods) continue;
            NSMutableArray<NSString *> *matchedSels = [NSMutableArray array];
            for (unsigned int i = 0; i < mCount; i++) {
                NSString *name = NSStringFromSelector(method_getName(methods[i]));
                if (DKInsIsUnfollowActionSelectorName(name.lowercaseString)) {
                    [matchedSels addObject:name];
                }
            }
            free(methods);
            for (NSString *selName in matchedSels) {
                SEL sel = NSSelectorFromString(selName);
                if (DKInsTryInvokeRelationMethodOnReceiver(recv, sel, contexts, author, uid, secUid, completion, methodOut)) {
                    return YES;
                }
            }
        }
    }
    return NO;
}

#pragma mark - 第六键「=」菜单真实原生动作桥接

static NSArray<Class> *DKInsDiscoverLongPressVMClasses(void) {
    static NSArray<Class> *cached = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class baseCls = NSClassFromString(@"AWELongPressPanelBaseViewModel");
        NSMutableArray<Class> *list = [NSMutableArray array];
        if (baseCls) {
            unsigned int count = 0;
            Class *classes = objc_copyClassList(&count);
            if (classes) {
                for (unsigned int i = 0; i < count; i++) {
                    Class c = classes[i];
                    if (c == baseCls) continue;
                    Class sup = class_getSuperclass(c);
                    while (sup) {
                        if (sup == baseCls) {
                            [list addObject:c];
                            break;
                        }
                        sup = class_getSuperclass(sup);
                    }
                }
                free(classes);
            }
        }
        cached = [list copy];
    });
    return cached;
}

@interface DKInsHeadlessLongPressRequest : NSObject
@property (nonatomic, copy) NSArray<NSString *> *bizIDs;
@property (nonatomic, copy) NSArray<NSString *> *titleKeywords;
@property (nonatomic, copy) NSArray<NSString *> *fallbackClassKeywords;
@property (nonatomic, copy) NSString *unsupportedToast;
@property (nonatomic, weak) UIViewController *interactionVC;
@property (nonatomic, assign) CFTimeInterval armedAt;
@property (nonatomic, assign) NSUInteger ticket;
@property (nonatomic, assign) BOOL consumed;
@end

@implementation DKInsHeadlessLongPressRequest
@end

static DKInsHeadlessLongPressRequest *gInsHeadlessLPReq = nil;
static NSUInteger gInsHeadlessLPTicket = 0;

static void DKInsDismissNativeLongPressPanelSilently(void) {
    Class mgrCls = NSClassFromString(@"AWELongPressPanelManager");
    AWELongPressPanelManager *mgr = [mgrCls respondsToSelector:@selector(shareInstance)] ? [mgrCls shareInstance] : nil;
    if (mgr && [mgr respondsToSelector:@selector(dismissWithAnimation:completion:)]) {
        @try {
            [mgr dismissWithAnimation:NO completion:nil];
        } @catch (__unused NSException *e) {}
    }
}

static NSArray<NSDictionary *> *DKInsHideLongPressSheetContainers(UIViewController *tableVC) {
    NSMutableArray<NSDictionary *> *saved = [NSMutableArray array];
    NSMutableSet<UIView *> *seen = [NSMutableSet set];
    void (^hideView)(UIView *) = ^(UIView *v) {
        if (!v || [v isKindOfClass:UIWindow.class] || [seen containsObject:v]) return;
        [seen addObject:v];
        [saved addObject:@{ @"view": v, @"alpha": @(v.alpha) }];
        v.alpha = 0.0;
    };
    if (tableVC.isViewLoaded) hideView(tableVC.view);
    for (UIViewController *pvc = tableVC.parentViewController; pvc; pvc = pvc.parentViewController) {
        NSString *cname = NSStringFromClass(pvc.class);
        if ([pvc isKindOfClass:UITabBarController.class] || [cname containsString:@"Feed"] || [cname containsString:@"Root"]) {
            break;
        }
        if (pvc.isViewLoaded) hideView(pvc.view);
        if ([cname containsString:@"Sheet"] || [cname containsString:@"LongPress"]) break;
    }
    for (UIView *v = tableVC.viewIfLoaded.superview; v && ![v isKindOfClass:UIWindow.class]; v = v.superview) {
        NSString *cname = NSStringFromClass(v.class);
        if ([cname containsString:@"LongPress"] || [cname containsString:@"DUXContentSheet"]
            || [cname containsString:@"DUXSheet"] || [cname containsString:@"SheetContainer"]) {
            hideView(v);
        }
    }
    return saved;
}

static void DKInsRestoreHiddenSheetContainers(NSArray<NSDictionary *> *saved) {
    for (NSDictionary *entry in saved) {
        UIView *v = entry[@"view"];
        NSNumber *a = entry[@"alpha"];
        if ([v isKindOfClass:UIView.class] && a) {
            v.alpha = a.doubleValue;
        }
    }
}

static id DKInsMatchLongPressVMInRawGroups(NSArray *rawGroups,
                                           NSArray<NSString *> *bizIDs,
                                           NSArray<NSString *> *titleKeywords) {
    id substringMatch = nil;
    id titleMatch = nil;
    for (id group in rawGroups) {
        NSArray *items = [group respondsToSelector:@selector(groupArr)] ? [group groupArr] : nil;
        if (![items isKindOfClass:NSArray.class]) continue;
        for (id item in items) {
            NSString *bid = [item respondsToSelector:@selector(panelBizVMIdentifier)]
                ? ((id (*)(id, SEL))objc_msgSend)(item, @selector(panelBizVMIdentifier)) : nil;
            NSString *title = [item respondsToSelector:@selector(describeString)]
                ? ((id (*)(id, SEL))objc_msgSend)(item, @selector(describeString)) : nil;
            if ([bid isKindOfClass:NSString.class] && bid.length > 0) {
                NSString *bLow = bid.lowercaseString;
                for (NSString *want in bizIDs) {
                    NSString *wLow = want.lowercaseString;
                    if ([bLow isEqualToString:wLow]) return item;
                    if (!substringMatch && [bLow containsString:wLow]) substringMatch = item;
                }
            }
            if (!titleMatch && [title isKindOfClass:NSString.class] && title.length > 0) {
                for (NSString *kw in titleKeywords) {
                    if ([title containsString:kw]) {
                        titleMatch = item;
                        break;
                    }
                }
            }
        }
    }
    return substringMatch ?: titleMatch;
}

static void DKInsInstallHeadlessLongPressInterceptorOnce(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        DKLongPressMenuRegisterRawGroupsInterceptor(^BOOL(id tableVC, NSArray *rawGroups) {
            DKInsHeadlessLongPressRequest *req = gInsHeadlessLPReq;
            if (!req || req.consumed) return NO;
            CFTimeInterval age = CACurrentMediaTime() - req.armedAt;
            if (age < 0.0 || age > 1.8) {
                gInsHeadlessLPReq = nil;
                return NO;
            }
            req.consumed = YES;
            gInsHeadlessLPReq = nil;

            id matchedVM = DKInsMatchLongPressVMInRawGroups(rawGroups, req.bizIDs, req.titleKeywords);
            UIViewController *tvc = [tableVC isKindOfClass:UIViewController.class] ? (UIViewController *)tableVC : nil;
            NSArray<NSDictionary *> *hiddenViews = tvc ? DKInsHideLongPressSheetContainers(tvc) : @[];
            __weak UIViewController *weakTVC = tvc;
            __weak UIViewController *weakInter = req.interactionVC;
            NSString *toastMsg = req.unsupportedToast;

            dispatch_async(dispatch_get_main_queue(), ^{
                UIViewController *strongTVC = weakTVC;
                gInsHeadlessLongPressDismissInstant = YES;
                if (matchedVM) {
                    NSString *bid = [matchedVM respondsToSelector:@selector(panelBizVMIdentifier)]
                        ? ((id (*)(id, SEL))objc_msgSend)(matchedVM, @selector(panelBizVMIdentifier)) : nil;
                    gInsLastMoreSheetMethod = [NSString stringWithFormat:@"headless(%@:%@)",
                                               NSStringFromClass([matchedVM class]), bid ?: @""];
                    @try {
                        if (strongTVC && [strongTVC respondsToSelector:@selector(executeActionForViewModel:)]) {
                            [(AWELongPressPanelTableViewController *)strongTVC executeActionForViewModel:matchedVM];
                        } else {
                            id act = [matchedVM respondsToSelector:@selector(action)] ? [matchedVM valueForKey:@"action"] : nil;
                            if (act) {
                                void (^blk)(void) = act;
                                blk();
                            }
                        }
                    } @catch (__unused NSException *e) {
                        DKInsDismissNativeLongPressPanelSilently();
                    }
                    // 保险清理：若个别原生 VM 仅发请求未主动收起面板，0.28s 后确保隐藏面板无残留并恢复复用的容器 alpha
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.28 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        UIViewController *stillTVC = weakTVC;
                        if (stillTVC && stillTVC.viewIfLoaded.window && stillTVC.viewIfLoaded.alpha < 0.05) {
                            DKInsDismissNativeLongPressPanelSilently();
                        }
                        DKInsRestoreHiddenSheetContainers(hiddenViews);
                        gInsHeadlessLongPressDismissInstant = NO;
                    });
                } else {
                    gInsLastMoreSheetMethod = [NSString stringWithFormat:@"headless_miss(%@)",
                                               [req.bizIDs componentsJoinedByString:@","]];
                    DKInsDismissNativeLongPressPanelSilently();
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        DKInsRestoreHiddenSheetContainers(hiddenViews);
                        gInsHeadlessLongPressDismissInstant = NO;
                        if (toastMsg.length) {
                            DKInsShowLightweightToast(weakInter, toastMsg);
                        }
                    });
                }
            });
            return YES;
        });
    });
}

static BOOL DKInsExecuteLongPressBizVM(UIViewController *interactionVC,
                                       NSArray<NSString *> *bizIDs,
                                       NSArray<NSString *> *classKeywords) {
    id model = DKInsModelForInteraction(interactionVC);
    if (!model) return NO;
    NSString *refer = DKInsSafeString(interactionVC, @"referString") ?: @"homepage_hot";
    id logExtra = DKInsSafeValue(interactionVC, @"logExtraDict");
    NSArray<Class> *vmClasses = DKInsDiscoverLongPressVMClasses();
    if (vmClasses.count == 0) return NO;

    NSMutableArray<Class> *ordered = [NSMutableArray array];
    for (Class c in vmClasses) {
        NSString *cname = NSStringFromClass(c).lowercaseString;
        for (NSString *kw in classKeywords) {
            if ([cname containsString:kw.lowercaseString]) {
                [ordered addObject:c];
                break;
            }
        }
    }

    Class cfgCls = NSClassFromString(@"AWELongPressPanelConfiguration");
    for (Class c in ordered) {
        @try {
            id vm = nil;
            SEL lpSel = NSSelectorFromString(@"longPressPanelViewModel");
            if ([c respondsToSelector:lpSel]) {
                NSMethodSignature *sig = [c methodSignatureForSelector:lpSel];
                if (sig && sig.numberOfArguments == 2 && sig.methodReturnType[0] == '@') {
                    vm = ((id (*)(id, SEL))objc_msgSend)(c, lpSel);
                }
            }
            if (!vm) vm = [[c alloc] init];
            if (!vm) continue;

            DKInsSafeSetPropertyIfResponds(vm, @"setAwemeModel:", model);
            DKInsSafeSetPropertyIfResponds(vm, @"setReferString:", refer);
            DKInsSafeSetPropertyIfResponds(vm, @"setEnterFrom:", refer);
            if (logExtra) DKInsSafeSetPropertyIfResponds(vm, @"setLogExtraDict:", logExtra);
            if (cfgCls) {
                id cfg = [[cfgCls alloc] init];
                if (cfg) {
                    DKInsSafeSetPropertyIfResponds(cfg, @"setAwemeModel:", model);
                    DKInsSafeSetPropertyIfResponds(cfg, @"setReferString:", refer);
                    DKInsSafeSetPropertyIfResponds(vm, @"setConfiguration:", cfg);
                }
            }
            DKInsSafeInvokeVMConfig(vm);

            // 若提供了精确 bizIDs，先校验命中的 VM 确实是目标业务或类名强匹配
            NSString *bizID = [vm respondsToSelector:@selector(panelBizVMIdentifier)]
                ? ((id (*)(id, SEL))objc_msgSend)(vm, @selector(panelBizVMIdentifier)) : nil;
            if (bizID.length && bizIDs.count > 0) {
                BOOL idMatched = NO;
                for (NSString *want in bizIDs) {
                    if ([bizID.lowercaseString isEqualToString:want.lowercaseString]
                        || [bizID.lowercaseString containsString:want.lowercaseString]) {
                        idMatched = YES;
                        break;
                    }
                }
                if (!idMatched) continue;
            }

            id actionObj = [vm respondsToSelector:@selector(action)] ? [vm valueForKey:@"action"] : nil;
            if (actionObj) {
                void (^blk)(void) = actionObj;
                gInsDirectLongPressVMDispatching = YES;
                @try {
                    blk();
                } @finally {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        gInsDirectLongPressVMDispatching = NO;
                    });
                }
                gInsLastMoreSheetMethod = [NSString stringWithFormat:@"directVM(%@:%@)", NSStringFromClass(c), bizID ?: @""];
                return YES;
            }
        } @catch (__unused NSException *e) {}
    }
    return NO;
}

BOOL DKInsTriggerNativeLongPressPanel(UIViewController *interactionVC) {
    if (!interactionVC) return NO;
    // 临时放行「长按不弹出长按面板」，保证 INS 菜单中的「播放与更多选项」与无痕原生分发恒可用
    DKFeedMenuNoPanelSetTemporaryBypass(YES);
    BOOL triggered = NO;
    @try {
        // 1. 抖音 41.x 播放页官方主入口：-[AWEPlayInteractionViewController showDislikeOnVideo]
        for (NSString *selName in @[ @"showDislikeOnVideo", @"showLongPressPanel", @"triggerLongPressPanel" ]) {
            SEL sel = NSSelectorFromString(selName);
            if (![interactionVC respondsToSelector:sel]) continue;
            NSMethodSignature *sig = [interactionVC methodSignatureForSelector:sel];
            if (sig && sig.numberOfArguments == 2) {
                ((void (*)(id, SEL))objc_msgSend)(interactionVC, sel);
                gInsLastMoreSheetMethod = [NSString stringWithFormat:@"nativePanel(%@)", selName];
                triggered = YES;
                break;
            }
        }
        // 2. 兜底触发原生 dislikeGesture（模拟 UIGestureRecognizerStateBegan）
        if (!triggered) {
            UIGestureRecognizer *gr = DKInsSafeValue(interactionVC, @"dislikeGesture");
            if ([gr isKindOfClass:UIGestureRecognizer.class]) {
                DKInsInstallSyntheticGestureLocHookOnce();
                UIGestureRecognizer *prevStateGR = gDKInsSyntheticStateBeganGR;
                gDKInsSyntheticStateBeganGR = gr;
                @try {
                    if (DKInsInvokeSingleTapGestureFiltered(gr, interactionVC.viewIfLoaded, nil, NULL)) {
                        gInsLastMoreSheetMethod = @"nativePanel(dislikeGesture)";
                        triggered = YES;
                    }
                } @finally {
                    gDKInsSyntheticStateBeganGR = prevStateGR;
                }
            }
        }
    } @finally {
        dispatch_async(dispatch_get_main_queue(), ^{
            DKFeedMenuNoPanelSetTemporaryBypass(NO);
        });
    }
    return triggered;
}

static BOOL DKInsTriggerHeadlessLongPressAction(UIViewController *interactionVC,
                                                NSArray<NSString *> *bizIDs,
                                                NSArray<NSString *> *titleKeywords,
                                                NSArray<NSString *> *fallbackClassKeywords,
                                                NSString *unsupportedToast,
                                                NSString **methodOut) {
    if (!interactionVC) return NO;
    DKInsInstallHeadlessLongPressInterceptorOnce();

    DKInsHeadlessLongPressRequest *req = [DKInsHeadlessLongPressRequest new];
    req.bizIDs = bizIDs;
    req.titleKeywords = titleKeywords;
    req.fallbackClassKeywords = fallbackClassKeywords;
    req.unsupportedToast = unsupportedToast;
    req.interactionVC = interactionVC;
    req.armedAt = CACurrentMediaTime();
    req.ticket = ++gInsHeadlessLPTicket;
    req.consumed = NO;
    gInsHeadlessLPReq = req;

    BOOL opened = DKInsTriggerNativeLongPressPanel(interactionVC);
    if (!opened) {
        if (gInsHeadlessLPReq == req) gInsHeadlessLPReq = nil;
        BOOL fb = DKInsExecuteLongPressBizVM(interactionVC, bizIDs, fallbackClassKeywords);
        if (!fb && unsupportedToast.length) DKInsShowLightweightToast(interactionVC, unsupportedToast);
        if (fb && methodOut) *methodOut = gInsLastMoreSheetMethod;
        return fb;
    }

    // 超时兜底：若当前页面未走 AWELongPressPanelTableViewController.setDataArray:，自动退回直调 VM
    NSUInteger ticket = req.ticket;
    __weak UIViewController *weakVC = interactionVC;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.55 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (gInsHeadlessLPReq && gInsHeadlessLPReq.ticket == ticket && !gInsHeadlessLPReq.consumed) {
            gInsHeadlessLPReq = nil;
            UIViewController *sVC = weakVC;
            if (sVC && !DKInsExecuteLongPressBizVM(sVC, bizIDs, fallbackClassKeywords) && unsupportedToast.length) {
                DKInsShowLightweightToast(sVC, unsupportedToast);
            }
        }
    });
    if (methodOut) *methodOut = [NSString stringWithFormat:@"headless_armed(%@)", bizIDs.firstObject ?: @""];
    return YES;
}

BOOL DKInsTriggerShootSame(UIViewController *interactionVC) {
    if (!interactionVC) return NO;
    id model = DKInsModelForInteraction(interactionVC);
    NSString *musicID = DKInsExtractMusicID(model);
    NSString *itemID = DKInsSafeString(model, @"itemID") ?: @"";

    // 1. 优先通过 AWERouter 直达原生「拍同款」拍摄页（携带当前作品真实 music_id 与 from_group_id）
    if (musicID.length) {
        NSArray<NSString *> *urls = @[
            [NSString stringWithFormat:@"aweme://studio/create?music_id=%@&shoot_way=single_song&from_group_id=%@", musicID, itemID],
            [NSString stringWithFormat:@"snssdk1128://studio/create?music_id=%@&shoot_way=single_song&from_group_id=%@", musicID, itemID],
            [NSString stringWithFormat:@"aweme://aweme/create?music_id=%@&shoot_way=single_song&from_group_id=%@", musicID, itemID],
        ];
        for (NSString *u in urls) {
            if (DKInsOpenRouterURL(u)) {
                gInsLastMoreSheetMethod = @"shootSame(AWERouter)";
                return YES;
            }
        }
    }
    // 2. 次选进入当前作品真实原声详情页（底部即抖音官方「拍同款」主按钮）
    if (DKInsOpenMusicDetail(interactionVC)) {
        gInsLastMoreSheetMethod = [NSString stringWithFormat:@"shootSame->music(%@)", gInsLastMusicMethod];
        return YES;
    }
    return DKInsTriggerNativeLongPressPanel(interactionVC);
}

BOOL DKInsTriggerDuet(UIViewController *interactionVC) {
    if (!interactionVC) return NO;
    return DKInsTriggerHeadlessLongPressAction(interactionVC,
                                               @[ @"duet", @"co_shoot" ],
                                               @[ @"合拍", @"拼接" ],
                                               @[ @"duet", @"coshoot" ],
                                               @"当前作品暂不支持合拍",
                                               NULL);
}

BOOL DKInsTriggerListenDouyin(UIViewController *interactionVC) {
    if (!interactionVC) return NO;
    UIView *root = interactionVC.viewIfLoaded;
    Class listenCls = NSClassFromString(@"AWEPlayInteractionListenFeedView");
    UIView *listenView = (listenCls && root) ? DKInsFindViewOfClass(root, listenCls, 12) : nil;
    if (listenView && DKInsInvokeNativeTapOnView(listenView)) {
        gInsLastMoreSheetMethod = @"listenDouyin(view.tap)";
        return YES;
    }
    return DKInsTriggerHeadlessLongPressAction(interactionVC,
                                               @[ @"bg_play", @"listen_video", @"listen_feed", @"listen_douyin" ],
                                               @[ @"听抖音", @"后台播放" ],
                                               @[ @"bgplay", @"backgroundplay", @"listenfeed", @"listenvideo", @"listendouyin" ],
                                               @"当前作品暂不支持听抖音",
                                               NULL);
}

BOOL DKInsTriggerSaveMedia(UIViewController *interactionVC) {
    if (!interactionVC) return NO;
    id model = DKInsModelForInteraction(interactionVC);
    if (model) {
        NSDictionary *dict = DKResolveAweme(model);
        NSArray<DKMediaSaveItem *> *items = DKSelectAlbumItems(dict, NO);
        if (items.count == 0) {
            DKMediaSaveItem *mainItem = DKSelectAwemeMain(dict);
            if (mainItem) items = @[ mainItem ];
        }
        if (items.count > 0) {
            DKMediaSaveRun(items, @"INS更多菜单·保存作品", DKPromptSceneForResponder(interactionVC));
            gInsLastMoreSheetMethod = @"saveMedia(DKMediaSaveRun)";
            return YES;
        }
    }
    return DKInsTriggerHeadlessLongPressAction(interactionVC,
                                               @[ @"download" ],
                                               @[ @"保存至相册", @"保存" ],
                                               @[ @"download" ],
                                               @"当前作品暂不支持保存",
                                               NULL);
}

BOOL DKInsTriggerDislike(UIViewController *interactionVC) {
    if (!interactionVC) return NO;
    return DKInsTriggerHeadlessLongPressAction(interactionVC,
                                               @[ @"dislike" ],
                                               @[ @"不感兴趣" ],
                                               @[ @"dislike" ],
                                               @"当前作品暂不支持不感兴趣",
                                               NULL);
}

BOOL DKInsTriggerReport(UIViewController *interactionVC) {
    if (!interactionVC) return NO;
    return DKInsTriggerHeadlessLongPressAction(interactionVC,
                                               @[ @"report" ],
                                               @[ @"举报" ],
                                               @[ @"report" ],
                                               @"当前作品暂不支持举报",
                                               NULL);
}

static BOOL DKInsIsProfileJumpingSelectorName(NSString *selLow) {
    if (!selLow.length) return YES;
    BOOL looksLikeProfile = [selLow containsString:@"avatar"]
        || [selLow containsString:@"profile"]
        || [selLow containsString:@"userdetail"]
        || [selLow containsString:@"enteruser"]
        || [selLow containsString:@"homepage"]
        || [selLow containsString:@"author"]
        || [selLow containsString:@"head"]
        || [selLow containsString:@"live"];
    return looksLikeProfile && ![selLow containsString:@"follow"];
}

static BOOL DKInsTryInvokeFollowGestureOnView(UIView *view,
                                              UIView *anchor,
                                              BOOL requireExplicitFollowName,
                                              NSString **matchedOut) {
    if (matchedOut) *matchedOut = nil;
    if (!view) return NO;
    BOOL (^filter)(id, SEL) = ^BOOL(__unused id target, SEL action) {
        NSString *selLow = NSStringFromSelector(action).lowercaseString;
        if (DKInsIsProfileJumpingSelectorName(selLow)) return NO;
        if (requireExplicitFollowName && ![selLow containsString:@"follow"]) return NO;
        return YES;
    };
    if ([view isKindOfClass:UIControl.class]) {
        UIControl *ctrl = (UIControl *)view;
        for (id target in ctrl.allTargets) {
            for (NSString *actName in [ctrl actionsForTarget:target forControlEvent:UIControlEventTouchUpInside]) {
                SEL act = NSSelectorFromString(actName);
                if (!act || !filter(target, act) || ![target respondsToSelector:act]) continue;
                NSMethodSignature *sig = [target methodSignatureForSelector:act];
                if (!sig) continue;
                if (sig.numberOfArguments == 2) {
                    ((void (*)(id, SEL))objc_msgSend)(target, act);
                    if (matchedOut) *matchedOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([target class]), actName];
                    return YES;
                } else if (sig.numberOfArguments == 3 && [sig getArgumentTypeAtIndex:2][0] == '@') {
                    ((void (*)(id, SEL, id))objc_msgSend)(target, act, ctrl);
                    if (matchedOut) *matchedOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([target class]), actName];
                    return YES;
                }
            }
        }
    }
    for (UIGestureRecognizer *gr in view.gestureRecognizers) {
        if (![gr isKindOfClass:UITapGestureRecognizer.class]) continue;
        UITapGestureRecognizer *tap = (UITapGestureRecognizer *)gr;
        if (tap.numberOfTapsRequired > 1) continue;
        NSString *desc = nil;
        if (DKInsInvokeSingleTapGestureFiltered(tap, anchor ?: view, filter, &desc)) {
            if (matchedOut) *matchedOut = desc ?: @"tap";
            return YES;
        }
    }
    return NO;
}

static BOOL DKInsTryInvokeFollowMethodOnElement(id elem, UIView *followView, NSString **matchedOut) {
    if (matchedOut) *matchedOut = nil;
    if (!elem) return NO;
    NSArray<NSString *> *knownSels = @[
        @"didClickFollowPromptView", @"didClickFollowPromptView:",
        @"onFollowPromptViewClicked:", @"onFollowPromptViewClicked",
        @"onFollowButtonClicked:", @"onFollowButtonClicked",
        @"handleFollowTap:", @"clickFollowButton:",
        @"followUserAction", @"doFollowAction", @"followUser"
    ];
    for (NSString *selName in knownSels) {
        SEL sel = NSSelectorFromString(selName);
        if (![elem respondsToSelector:sel]) continue;
        NSMethodSignature *sig = [elem methodSignatureForSelector:sel];
        if (!sig) continue;
        char rt = sig.methodReturnType[0];
        if (rt != 'v' && rt != 'B' && rt != 'c') continue;
        if (sig.numberOfArguments == 2) {
            ((void (*)(id, SEL))objc_msgSend)(elem, sel);
            if (matchedOut) *matchedOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([elem class]), selName];
            return YES;
        } else if (sig.numberOfArguments == 3 && [sig getArgumentTypeAtIndex:2][0] == '@') {
            ((void (*)(id, SEL, id))objc_msgSend)(elem, sel, followView);
            if (matchedOut) *matchedOut = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([elem class]), selName];
            return YES;
        }
    }
    // 动态扫描实例方法中显式以 click/tap/action 命名的纯关注方法（严格排除 avatar/profile/unfollow/setter）。
    unsigned int mCount = 0;
    Method *methods = class_copyMethodList([elem class], &mCount);
    if (methods) {
        SEL chosen = NULL;
        for (unsigned int i = 0; i < mCount; i++) {
            SEL sel = method_getName(methods[i]);
            NSString *low = NSStringFromSelector(sel).lowercaseString;
            if (![low containsString:@"follow"]) continue;
            if ([low containsString:@"unfollow"] || [low containsString:@"status"] || [low containsString:@"update"]
                || [low containsString:@"refresh"] || [low containsString:@"check"] || [low containsString:@"show"]
                || [low containsString:@"hide"] || [low containsString:@"remove"] || [low containsString:@"reset"]
                || [low containsString:@"config"] || [low containsString:@"track"] || [low containsString:@"log"]
                || [low containsString:@"didfinish"] || [low containsString:@"avatar"] || [low containsString:@"profile"]
                || [low containsString:@"animation"] || [low containsString:@"lottie"] || [low containsString:@"icon"]
                || [low containsString:@"frame"] || [low containsString:@"layout"] || [low hasPrefix:@"set"]
                || [low hasPrefix:@"get"] || [low hasPrefix:@"is"] || [low hasPrefix:@"has"]
                || [low hasPrefix:@"can"] || [low hasPrefix:@"should"]) {
                continue;
            }
            if (!([low containsString:@"click"] || [low containsString:@"tap"]
                  || [low containsString:@"action"] || [low containsString:@"dofollow"])) {
                continue;
            }
            NSMethodSignature *sig = [elem methodSignatureForSelector:sel];
            if (!sig) continue;
            char rt = sig.methodReturnType[0];
            if (rt != 'v' && rt != 'B' && rt != 'c') continue;
            if (sig.numberOfArguments == 2
                || (sig.numberOfArguments == 3 && [sig getArgumentTypeAtIndex:2][0] == '@')) {
                chosen = sel;
                break;
            }
        }
        free(methods);
        if (chosen) {
            NSMethodSignature *sig = [elem methodSignatureForSelector:chosen];
            if (sig.numberOfArguments == 2) ((void (*)(id, SEL))objc_msgSend)(elem, chosen);
            else ((void (*)(id, SEL, id))objc_msgSend)(elem, chosen, followView);
            if (matchedOut) {
                *matchedOut = [NSString stringWithFormat:@"%@.%@",
                               NSStringFromClass([elem class]), NSStringFromSelector(chosen)];
            }
            return YES;
        }
    }
    return NO;
}

BOOL DKInsTriggerFollowToggle(UIViewController *interactionVC, BOOL currentlyFollowed) {
    if (!interactionVC) return NO;
    UIView *root = interactionVC.viewIfLoaded;

    if (!currentlyFollowed) {
        // 严禁跳转到作者主页！仅执行真实原生关注链路。
        Class followCls = NSClassFromString(@"AWEPlayInteractionFollowPromptView");
        UIView *followView = (followCls && root) ? DKInsFindViewOfClass(root, followCls, 12) : nil;

        // 定位内部真正标注 a11y="关注" 的子视图与 "+" 图标锚点（避开上方与头像重叠的 {0,0} 区域）。
        UIView *followChild = nil;
        UIView *plusAnchor = nil;
        for (UIView *sub in followView.subviews) {
            if ([sub.accessibilityLabel containsString:@"关注"]) {
                followChild = sub;
                for (UIView *g in sub.subviews) {
                    if ([g isKindOfClass:UIImageView.class] && !CGRectIsEmpty(g.bounds)) {
                        plusAnchor = g;
                        break;
                    }
                }
                break;
            }
        }
        if (!plusAnchor) plusAnchor = followChild ?: followView;

        // 若右侧头像行因精简开关被置 hidden=YES，临时以 alpha=0 无痕解隐再复原，防止宿主点击校验因 hidden 拦截。
        UIView *hiddenAncestor = nil;
        CGFloat savedAlpha = 1.0;
        for (UIView *p = followView.superview; p && p != root; p = p.superview) {
            if (p.isHidden) {
                hiddenAncestor = p;
                savedAlpha = p.alpha;
                p.alpha = 0.0;
                p.hidden = NO;
                break;
            }
        }

        NSString *matched = nil;
        @try {
            // 1. 优先命中带显式 "follow" 回调名的原生关注手势（且由中心坐标锚定在 "+" 图标，绝不以 (0,0) 误触发头像主页）。
            if (followChild && DKInsTryInvokeFollowGestureOnView(followChild, plusAnchor, YES, &matched)) {
                gInsHitFollow++;
                gInsLastFollowMethod = [NSString stringWithFormat:@"followChild(%@)", matched];
                return YES;
            }
            if (followView && DKInsTryInvokeFollowGestureOnView(followView, plusAnchor, YES, &matched)) {
                gInsHitFollow++;
                gInsLastFollowMethod = [NSString stringWithFormat:@"followView(%@)", matched];
                return YES;
            }

            // 2. 其次直接调用右侧头像元素的显式纯关注方法（过滤所有 avatar/profile 跳转选择器）。
            UIView *rightStack = DKInsSafeValue(interactionVC, @"rightContainerView");
            id avatarElem = DKInsFindElementInStack(rightStack, @"AWEPlayInteractionUserAvatarOptElementElement")
                ?: DKInsFindElementInStack(rightStack, @"AWEPlayInteractionUserAvatarElement");
            if (avatarElem && DKInsTryInvokeFollowMethodOnElement(avatarElem, followView, &matched)) {
                gInsHitFollow++;
                gInsLastFollowMethod = matched;
                return YES;
            }

            // 3. 再次直接走抖音原生关系管理器（AWERelationActionManager / AWEUserActionManager）关注接口，
            //    纯网络关注请求，绝无可能跳转到作者主页。
            if (DKInsInvokeRelationManagerAction(interactionVC, YES, &matched)) {
                gInsHitFollow++;
                gInsLastFollowMethod = matched;
                return YES;
            }

            // 4. 最终兜底：调用 a11y="关注" 子视图上的非头像点击手势（坐标精确落在 "+" 图标中心）。
            if (followChild && DKInsTryInvokeFollowGestureOnView(followChild, plusAnchor, NO, &matched)) {
                gInsHitFollow++;
                gInsLastFollowMethod = [NSString stringWithFormat:@"followChild.any(%@)", matched];
                return YES;
            }
        } @finally {
            if (hiddenAncestor) {
                hiddenAncestor.hidden = YES;
                hiddenAncestor.alpha = savedAlpha;
            }
        }
        DKInsShowLightweightToast(interactionVC, @"关注请求暂不可用");
        return NO;
    } else {
        // 已关注 → 仅走真实原生取消关注接口，绝不跳转作者主页。
        NSString *matched = nil;
        if (DKInsInvokeRelationManagerAction(interactionVC, NO, &matched)) {
            gInsHitFollow++;
            gInsLastFollowMethod = matched;
            return YES;
        }
        NSArray<Class> *relClasses = DKInsDiscoverRelationServiceClasses();
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (NSUInteger i = 0; i < MIN((NSUInteger)5, relClasses.count); i++) {
            [names addObject:NSStringFromClass(relClasses[i])];
        }
        gInsLastFollowMethod = [NSString stringWithFormat:@"unfollow_miss(%lu:%@)",
                                (unsigned long)relClasses.count, [names componentsJoinedByString:@","]];
        DKInsShowLightweightToast(interactionVC, @"当前版本暂不支持快捷取消关注");
        return NO;
    }
}

NSString *DKInsBridgeDiagnostics(void) {
    return [NSString stringWithFormat:
        @"路由命中：发布=%lu Home=%lu(%@) Reels=%lu 好友=%lu Direct=%lu Search=%lu Profile=%lu · "
        @"交互命中：转发=%lu(%@) 关注=%lu(%@) 主页=%lu 音乐=%lu(%@) 更多面板=[%@]\n%@\n%@\n%@\n",
        (unsigned long)gInsHitPublish, (unsigned long)gInsHitHome, gInsLastHomeSource,
        (unsigned long)gInsHitReels,
        (unsigned long)gInsHitFriends, (unsigned long)gInsHitDirect, (unsigned long)gInsHitSearch,
        (unsigned long)gInsHitProfile,
        (unsigned long)gInsHitRepost, gInsLastRepostMethod,
        (unsigned long)gInsHitFollow, gInsLastFollowMethod,
        (unsigned long)gInsHitAuthorProfile, (unsigned long)gInsHitMusicDetail, gInsLastMusicMethod,
        gInsLastMoreSheetMethod,
        DKContextSearchDiagnostics(),
        DKInstagramPlayerControlsStatus(),
        DKProfileSwipeWorksStatus()];
}
