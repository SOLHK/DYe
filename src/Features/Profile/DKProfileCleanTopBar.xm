//
//  DKProfileCleanTopBar.xm
//  DYKiller
//
//  个人主页精简 —— 顶栏四项：添加好友、访客、搜索图标、侧栏图标。
//
//  实现：
//   - 顶栏组件向条目控制器逐个询问 canShow，为真的放进左右数据源再按顺序排布。
//     移除：自己主页上该项的 canShow 在 %orig 之后返回 NO，同侧其余条目按抖音原生排布收拢。
//   - 隐藏：条目控制器交出 navigationItemView 时记下是哪一项，顶栏容器布局后给它挂全透明 mask，命中不受影响。
//     移除时条目本就不在顶栏上，mask 与容器 hitTest 只作兜底。
//   - 设置改动：对记下的顶栏组件 reloadData（重新询问 canShow 并重排），再给已见条目重挂 mask。
//

#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKContextSearchRouter.h"
#import "DKProfileClean.h"
#import "DKProfileSettingsEntry.h"
#import "DKSmartClean.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import <objc/runtime.h>

typedef NS_ENUM(NSInteger, DKProfileNaviItem) {
    DKProfileNaviItemNone = 0,
    DKProfileNaviItemAddFriend,
    DKProfileNaviItemVisitor,
    DKProfileNaviItemSearch,
    DKProfileNaviItemSideBar,
};

static char kDKProfileNaviItemKey;
static char kDKProfileNaviSmartHiddenKey;
// 弱表（顶栏组件、条目视图），只在主线程读写。
static NSHashTable *gDKProfileNaviComponents;
static NSHashTable<UIView *> *gDKProfileNaviViews;

static NSString *DKProfileNaviKey(DKProfileNaviItem item) {
    switch (item) {
        case DKProfileNaviItemAddFriend: return DKKeyProfileAddFriendMode;
        case DKProfileNaviItemVisitor: return DKKeyProfileVisitorMode;
        case DKProfileNaviItemSearch: return DKKeyProfileSearchMode;
        case DKProfileNaviItemSideBar: return DKKeyProfileSideBarMode;
        default: return nil;
    }
}

static NSString *DKProfileNaviName(DKProfileNaviItem item) {
    switch (item) {
        case DKProfileNaviItemAddFriend: return @"添加好友";
        case DKProfileNaviItemVisitor: return @"访客";
        case DKProfileNaviItemSearch: return @"搜索图标";
        case DKProfileNaviItemSideBar: return @"侧栏图标";
        default: return @"-";
    }
}

static NSString *DKProfileNaviSmartComponent(DKProfileNaviItem item) {
    switch (item) {
        case DKProfileNaviItemAddFriend: return @"profile.add-friend";
        case DKProfileNaviItemVisitor: return @"profile.visitor";
        case DKProfileNaviItemSearch: return @"profile.search";
        case DKProfileNaviItemSideBar: return @"profile.sidebar";
        default: return nil;
    }
}

static DKDisplayMode DKProfileNaviMode(DKProfileNaviItem item) {
    NSString *key = DKProfileNaviKey(item);
    return key ? DKPrefDisplayMode(key) : DKDisplayModeShow;
}

static BOOL DKProfileNaviIsMine(id controller) {
    AWEProfileContext *context = [controller respondsToSelector:@selector(profileContext)] ? [controller profileContext] : nil;
    return [context respondsToSelector:@selector(isCurrentUser)] && [context isCurrentUser];
}

static BOOL DKProfileNaviCanShow(id controller, DKProfileNaviItem item, BOOL canShow) {
    if (!canShow || DKProfileNaviMode(item) != DKDisplayModeRemove) return canShow;
    return !DKProfileNaviIsMine(controller);
}

// 只给自己主页上的条目视图记项目；视图上没有记号的一律按「显示」处理。
static DKProfileNaviItem DKProfileNaviItemOfView(UIView *view) {
    return (DKProfileNaviItem)[objc_getAssociatedObject(view, &kDKProfileNaviItemKey) integerValue];
}

static void DKProfileNaviApplyView(UIView *view) {
    DKProfileNaviItem item = DKProfileNaviItemOfView(view);
    NSString *component = item != DKProfileNaviItemNone ? DKProfileNaviSmartComponent(item) : nil;
    DKSmartCleanRule rule = { DKSmartCleanVisibilityInherit, 1.0, DKSmartCleanRuleSourceNone, NO };
    if (component) {
        rule = DKSmartCleanRuleForOwnedView(view, DKSmartCleanSceneProfile, component);
    }
    BOOL hide = rule.visibility == DKSmartCleanVisibilityHide;
    DKDisplayMode legacyMode = DKProfileNaviMode(item);
    DKAdjustFade(view, legacyMode == DKDisplayModeShow ? 1.0 : 0.0, view.bounds.size);
    DKAdjustPresentationAlphaForOwner(view, @"profile.top-bar", hide ? 0.0 : 1.0);
    DKSmartCleanSetPassthroughForOwner(view, @"profile.top-bar", hide);
    objc_setAssociatedObject(view, &kDKProfileNaviSmartHiddenKey, hide ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (view.window && component) {
        BOOL alreadyHidden = view.isHidden || legacyMode != DKDisplayModeShow;
        DKSmartCleanReportOutcome(view, DKSmartCleanSceneProfile, component, @"profile.top-bar",
                                  hide
                                      ? (alreadyHidden ? DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent
                                                       : DKSmartCleanOutcomeHiddenBySmart)
                                      : DKSmartCleanOutcomeRestored,
                                  NSStringFromClass(view.class), component, @"");
    }
}

static UIView *DKProfileNaviTrackView(id controller, DKProfileNaviItem item, UIView *view) {
    if (![view isKindOfClass:UIView.class] || !NSThread.isMainThread) return view;
    BOOL mine = DKProfileNaviIsMine(controller);
    DKProfileNaviItem previous = DKProfileNaviItemOfView(view);
    objc_setAssociatedObject(view, &kDKProfileNaviItemKey, mine ? @(item) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!gDKProfileNaviViews) gDKProfileNaviViews = [NSHashTable weakObjectsHashTable];
    [gDKProfileNaviViews addObject:view];
    id component = [controller respondsToSelector:@selector(delegate)] ? [controller delegate] : nil;
    if (mine && [component isKindOfClass:%c(AWEProfileNavigationBaseComponent)]) {
        if (!gDKProfileNaviComponents) gDKProfileNaviComponents = [NSHashTable weakObjectsHashTable];
        [gDKProfileNaviComponents addObject:component];
    }
    if ((mine && view.window) || previous != DKProfileNaviItemNone) DKProfileNaviApplyView(view);
    return view;
}

static BOOL DKProfileNaviHitRemoved(UIView *container, UIView *hit, CGPoint point) {
    for (UIView *view in container.subviews) {
        DKProfileNaviItem item = DKProfileNaviItemOfView(view);
        if (item == DKProfileNaviItemNone) continue;
        BOOL smartHidden = objc_getAssociatedObject(view, &kDKProfileNaviSmartHiddenKey) != nil;
        if ((smartHidden || DKProfileNaviMode(item) == DKDisplayModeRemove) && [hit isDescendantOfView:view]) return YES;
        if (smartHidden && hit == container && CGRectContainsPoint(view.bounds, [view convertPoint:point fromView:container])) return YES;
    }
    return NO;
}

static void DKProfileNaviRefreshAppearance(void) {
    for (UIView *view in gDKProfileNaviViews.allObjects) {
        if (DKProfileNaviItemOfView(view) != DKProfileNaviItemNone) DKProfileNaviApplyView(view);
    }
}

void DKProfileCleanTopBarRefresh(void) {
    for (AWEProfileNavigationBaseComponent *component in gDKProfileNaviComponents.allObjects) {
        if ([component respondsToSelector:@selector(reloadData)]) [component reloadData];
    }
    DKProfileNaviRefreshAppearance();
}

NSString *DKProfileCleanTopBarStatus(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"已见顶栏组件=%lu\n", (unsigned long)gDKProfileNaviComponents.allObjects.count];
    for (UIView *view in gDKProfileNaviViews.allObjects) {
        DKProfileNaviItem item = DKProfileNaviItemOfView(view);
        if (item == DKProfileNaviItemNone) continue;
        [out appendFormat:@"  %@ %@ 在顶栏=%d 在窗口=%d frame=%@ 淡出=%.2f\n", DKProfileNaviName(item),
            NSStringFromClass(view.class), [view.superview isKindOfClass:%c(AWEProfileNavigationContainerView)],
            view.window != nil, NSStringFromCGRect([view convertRect:view.bounds toView:nil]), DKAdjustFadeFactor(view)];
    }
    return out;
}

%hook AWEProfileNaviAddFriendItemController

- (BOOL)canShow {
    return DKProfileNaviCanShow(self, DKProfileNaviItemAddFriend, %orig);
}

- (UIView *)navigationItemView {
    return DKProfileNaviTrackView(self, DKProfileNaviItemAddFriend, %orig);
}

%end

%hook AWEProfileNavVisitorItemController

- (BOOL)canShow {
    return DKProfileNaviCanShow(self, DKProfileNaviItemVisitor, %orig);
}

- (UIView *)navigationItemView {
    return DKProfileNaviTrackView(self, DKProfileNaviItemVisitor, %orig);
}

%end

%hook AWEProfileNavSearchItemController

- (BOOL)canShow {
    return DKProfileNaviCanShow(self, DKProfileNaviItemSearch, %orig);
}

- (UIView *)navigationItemView {
    UIView *view = DKProfileNaviTrackView(self, DKProfileNaviItemSearch, %orig);
    if (view) {
        BOOL mine = [self respondsToSelector:@selector(profileContext)] && self.profileContext.isCurrentUser;
        DKContextSearchRegisterProfileSearchView(view, mine);
    }
    return view;
}

%end

%hook AWEProfileNavMoreFuncItemController

- (BOOL)canShow {
    return DKProfileNaviCanShow(self, DKProfileNaviItemSideBar, %orig);
}

- (UIView *)navigationItemView {
    return DKProfileNaviTrackView(self, DKProfileNaviItemSideBar, %orig);
}

%end

%hook AWEProfileNavigationContainerView

- (void)layoutSubviews {
    %orig;
    for (UIView *view in self.subviews) {
        if (DKProfileNaviItemOfView(view) != DKProfileNaviItemNone) DKProfileNaviApplyView(view);
    }
    DKProfileTopEntryLayout(self);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *entryHit = DKProfileTopEntryHit(self, point, event);
    if (entryHit) return entryHit;
    UIView *hit = %orig;
    return (hit && DKProfileNaviHitRemoved(self, hit, point)) ? nil : hit;
}

- (void)didMoveToWindow {
    %orig;
    for (UIView *view in self.subviews) {
        if (DKProfileNaviItemOfView(view) != DKProfileNaviItemNone) DKProfileNaviApplyView(view);
    }
}

%end

%ctor {
    %init;
    DKSmartCleanRegisterRefresh(@"profile.top-bar", ^{ DKProfileNaviRefreshAppearance(); });
}
