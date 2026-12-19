//
//  DKFriendCleanTopBar.xm
//  DYKiller
//
//  朋友页精简 —— 顶栏三项：左上角头像和加号（日常相机）、中间「限时日常」胶囊、右上角朋友按钮。
//
//  实现：
//   - 头像和加号、朋友按钮固定在顶栏两端，不涉及收拢。隐藏与移除都给入口挂全透明 mask（未读角标在按钮内，一并不绘制）；
//     移除另让顶栏 hitTest 落在该入口里时返回 nil，触摸交给下层视图。顶栏布局时按设置挂上或摘掉 mask。
//   - 限时日常胶囊：隐藏挂全透明 mask，点击仍可展开；移除时胶囊的 setHidden: 写入「抖音请求值 || 移除」，
//     并让天窗总闸门 enableOpenWithEnterMethod: 返回 NO，点胶囊、刷新后自动展开、下拉都不再展开天窗。
//   - 设置改动：已见顶栏重新挂 mask；胶囊按设置重写 hidden，不再移除时写回抖音最近一次请求的值。
//

#import "DouyinHeaders.h"
#import "DKFriendClean.h"
#import "DKInstagramStyle.h"
#import "DKKeys.h"
#import "DKSmartClean.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import <objc/runtime.h>

static char kDKFriendBubbleRequestedHiddenKey;
static char kDKFriendSmartHiddenKey;
// 弱表（顶栏、胶囊、天窗控制器），只在主线程读写。
static NSHashTable *gDKFriendNavViews;
static NSHashTable *gDKFriendBubbles;
static NSHashTable *gDKFriendSkylights;
static NSMapTable<AWEFamiliarNavView *, UIView *> *gDKFriendAvatars;
static NSMapTable<AWEFamiliarNavView *, UIView *> *gDKFriendButtons;

static void DKFriendTopBarTrack(NSHashTable * __strong *table, id object) {
    if (!object) return;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKFriendTopBarTrack(table, object); });
        return;
    }
    if (!*table) *table = [NSHashTable weakObjectsHashTable];
    [*table addObject:object];
}

static BOOL DKFriendRemoved(NSString *key) {
    return DKPrefDisplayMode(key) == DKDisplayModeRemove;
}

static BOOL DKFriendSmartHidden(UIView *view) {
    return objc_getAssociatedObject(view, &kDKFriendSmartHiddenKey) != nil;
}

static void DKFriendApplyEntrance(UIView *view, NSString *legacyKey, NSString *component) {
    if (!view) return;
    DKSmartCleanRule rule = DKSmartCleanRuleForOwnedView(view, DKSmartCleanSceneFriends, component);
    BOOL hide = rule.visibility == DKSmartCleanVisibilityHide;
    DKDisplayMode legacyMode = DKPrefDisplayMode(legacyKey);
    DKAdjustFade(view, legacyMode == DKDisplayModeShow ? 1.0 : 0.0, view.bounds.size);
    DKAdjustPresentationAlphaForOwner(view, @"friends.top-bar", hide ? 0.0 : 1.0);
    DKSmartCleanSetPassthroughForOwner(view, @"friends.top-bar", hide);
    objc_setAssociatedObject(view, &kDKFriendSmartHiddenKey, hide ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (view.window && component.length) {
        BOOL alreadyHidden = view.isHidden || legacyMode != DKDisplayModeShow;
        DKSmartCleanReportOutcome(view, DKSmartCleanSceneFriends, component, @"friends.top-bar",
                                  hide
                                      ? (alreadyHidden ? DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent
                                                       : DKSmartCleanOutcomeHiddenBySmart)
                                      : DKSmartCleanOutcomeRestored,
                                  NSStringFromClass(view.class), component, @"");
    }
}

static UIView *DKFriendNavAvatarEntrance(AWEFamiliarNavView *nav) {
    UIView *view = [nav respondsToSelector:@selector(publishEntranceView)] ? nav.publishEntranceView : nil;
    return [view isKindOfClass:UIView.class] ? view : nil;
}

static UIView *DKFriendNavButton(AWEFamiliarNavView *nav) {
    UIView *view = [nav respondsToSelector:@selector(friendsRequestButton)] ? nav.friendsRequestButton : nil;
    return [view isKindOfClass:UIView.class] ? view : nil;
}

static void DKFriendSyncNavEntrance(NSMapTable<AWEFamiliarNavView *, UIView *> * __strong *tracked,
                                    AWEFamiliarNavView *nav, UIView *view, NSString *legacyKey, NSString *component) {
    UIView *previous = [*tracked objectForKey:nav];
    if (previous && previous != view) {
        DKAdjustFade(previous, 1.0, CGSizeZero);
        DKAdjustPresentationAlphaForOwner(previous, @"friends.top-bar", 1.0);
        DKSmartCleanSetPassthroughForOwner(previous, @"friends.top-bar", NO);
        objc_setAssociatedObject(previous, &kDKFriendSmartHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!*tracked) *tracked = [NSMapTable weakToWeakObjectsMapTable];
    if (view && previous != view) [*tracked setObject:view forKey:nav];
    if (!view) [*tracked removeObjectForKey:nav];
    DKFriendApplyEntrance(view, legacyKey, component);
}

static void DKFriendNavApply(AWEFamiliarNavView *nav) {
    DKSmartCleanObserveOwnedScene(nav, DKSmartCleanSceneFriends);
    DKFriendSyncNavEntrance(&gDKFriendAvatars, nav, DKFriendNavAvatarEntrance(nav), DKKeyFriendAvatarEntryMode, @"friends.avatar");
    DKFriendSyncNavEntrance(&gDKFriendButtons, nav, DKFriendNavButton(nav), DKKeyFriendButtonMode, @"friends.request");
}

static BOOL DKFriendEntranceRejectsHit(UIView *entrance, NSString *legacyKey, UIView *nav, UIView *hit, CGPoint point) {
    if (!entrance) return NO;
    BOOL smartHidden = DKFriendSmartHidden(entrance);
    if ((smartHidden || DKFriendRemoved(legacyKey)) && [hit isDescendantOfView:entrance]) return YES;
    return smartHidden && hit == nav && CGRectContainsPoint(entrance.bounds, [entrance convertPoint:point fromView:nav]);
}

static void DKFriendBubbleApply(UIView *bubble) {
    DKInstagramPlaceDailyBubble(bubble);
    DKFriendApplyEntrance(bubble, DKKeyFriendDailyMode, @"friends.daily");
}

void DKFriendCleanTopBarRefresh(void) {
    for (AWEFamiliarNavView *nav in gDKFriendNavViews.allObjects) DKFriendNavApply(nav);
    for (UIView *bubble in gDKFriendBubbles.allObjects) {
        NSNumber *requested = objc_getAssociatedObject(bubble, &kDKFriendBubbleRequestedHiddenKey);
        [bubble setHidden:requested ? requested.boolValue : bubble.isHidden];
        DKFriendBubbleApply(bubble);
    }
}

NSString *DKFriendCleanTopBarStatus(void) {
    NSMutableString *out = [NSMutableString string];
    for (AWEFamiliarNavView *nav in gDKFriendNavViews.allObjects) {
        UIView *avatar = DKFriendNavAvatarEntrance(nav), *button = DKFriendNavButton(nav);
        [out appendFormat:@"顶栏 在窗口=%d 头像和加号=%@ hidden=%d 淡出=%.2f 朋友按钮=%@ hidden=%d 淡出=%.2f\n", nav.window != nil,
            avatar ? NSStringFromCGRect([avatar convertRect:avatar.bounds toView:nil]) : @"-", avatar.isHidden, DKAdjustFadeFactor(avatar),
            button ? NSStringFromCGRect([button convertRect:button.bounds toView:nil]) : @"-", button.isHidden, DKAdjustFadeFactor(button)];
    }
    for (UIView *bubble in gDKFriendBubbles.allObjects) {
        NSNumber *requested = objc_getAssociatedObject(bubble, &kDKFriendBubbleRequestedHiddenKey);
        [out appendFormat:@"限时日常胶囊 在窗口=%d hidden=%d 抖音请求=%@ 淡出=%.2f frame=%@\n", bubble.window != nil, bubble.isHidden,
            requested ?: @"-", DKAdjustFadeFactor(bubble), NSStringFromCGRect([bubble convertRect:bubble.bounds toView:nil])];
    }
    for (AWEFamiliarSkylightViewController *skylight in gDKFriendSkylights.allObjects) {
        [out appendFormat:@"天窗 展开中=%d\n", [skylight respondsToSelector:@selector(isOpening)] && [skylight isOpening]];
    }
    return out;
}

%hook AWEFamiliarNavView

- (void)layoutSubviews {
    %orig;
    DKFriendTopBarTrack(&gDKFriendNavViews, self);
    DKFriendNavApply(self);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = %orig;
    if (hit && (DKFriendEntranceRejectsHit(DKFriendNavAvatarEntrance(self), DKKeyFriendAvatarEntryMode, self, hit, point)
        || DKFriendEntranceRejectsHit(DKFriendNavButton(self), DKKeyFriendButtonMode, self, hit, point))) return nil;
    return hit;
}

- (void)didMoveToWindow {
    %orig;
    DKFriendTopBarTrack(&gDKFriendNavViews, self);
    DKFriendNavApply(self);
}

%end

%hook AWEFamiliarSkylightBubbleView

- (void)setCenter:(CGPoint)center {
    %orig;
    if (self.window) DKInstagramPlaceDailyBubble(self);
}

- (void)setFrame:(CGRect)frame {
    %orig;
    if (self.window) DKInstagramPlaceDailyBubble(self);
}

- (void)setHidden:(BOOL)hidden {
    objc_setAssociatedObject(self, &kDKFriendBubbleRequestedHiddenKey, @(hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig(hidden || DKFriendRemoved(DKKeyFriendDailyMode));
}

- (void)layoutSubviews {
    %orig;
    DKFriendTopBarTrack(&gDKFriendBubbles, self);
    DKFriendBubbleApply(self);
}

- (void)didMoveToWindow {
    %orig;
    DKFriendTopBarTrack(&gDKFriendBubbles, self);
    DKFriendBubbleApply(self);
}

%end

%hook AWEFamiliarSkylightViewController

- (BOOL)enableOpenWithEnterMethod:(id)enterMethod {
    BOOL enable = %orig;
    DKFriendTopBarTrack(&gDKFriendSkylights, self);
    return enable && !DKFriendRemoved(DKKeyFriendDailyMode);
}

%end

%ctor {
    %init;
    DKSmartCleanRegisterRefresh(@"friends.top-bar", ^{
        for (AWEFamiliarNavView *nav in gDKFriendNavViews.allObjects) DKFriendNavApply(nav);
        for (UIView *bubble in gDKFriendBubbles.allObjects) DKFriendBubbleApply(bubble);
    });
}
