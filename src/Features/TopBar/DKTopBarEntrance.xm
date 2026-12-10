//
//  DKTopBarEntrance.xm
//  功能：顶栏入口 —— 左侧栏入口（≡）与搜索图标的隐藏 / 移除。
//
//  实现：
//   - 槽位是 AWEHPTopBarCTAItemView，按子树里的 AWELeftSideBarEntranceView /
//     AWEHPDiscoverFeedEntranceView 判定是哪个入口。
//   - 隐藏：槽位 layer 挂一个全透明 mask，入口连同红点都不绘制；命中测试不受 mask 影响，点击照常。
//     槽位自身的 hitTest 在 customView 隐藏或近乎透明时返回 nil，故不改 hidden / alpha。
//   - 移除：在隐藏的基础上让槽位 hitTest 返回 nil，触摸交给下层视图。
//   - layoutSubviews / didMoveToWindow 时按当前设置挂上或摘掉自己的 mask，从设置页返回首页即生效。
//   - 评论区打开时的搜索图标副本由 AWEHPTopBarSearchEntranceController 配置，跟随搜索图标设置：
//     隐藏同样挂全透明 mask；移除另关掉副本的交互，触摸交给下层视图。显示时按顶栏透明度淡出，
//     一个 mask 只由这里管理。顶栏液态玻璃开启时，副本垫同样的圆钮（DKTopBarGlass.xm）。
//

#import "DKTopBarEntrance.h"
#import "DouyinHeaders.h"
#import "DKInstagramStyle.h"
#import "DKKeys.h"
#import "DKSmartClean.h"
#import "DKSmartCleanChrome.h"
#import "DKSmartCleanPolicy.h"
#import "DKTopBarAlpha.h"
#import "DKTopBarGlass.h"
#import "DKTopBarMotionController.h"
#import "DKInstagramStyle.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import <objc/runtime.h>

typedef NS_ENUM(NSInteger, DKTopBarEntranceKind) {
    DKTopBarEntranceNone = 0,
    DKTopBarEntranceSideBar,
    DKTopBarEntranceSearch,
};

typedef NS_ENUM(NSInteger, DKTopBarEntranceMode) {
    DKTopBarEntranceShown = 0,
    DKTopBarEntranceHidden,
    DKTopBarEntranceRemoved,
};

static char kDKEntranceKindKey;
static char kDKEntranceSmartHiddenKey;
static NSHashTable<UIView *> *gDKEntranceSlots;
static NSMapTable<NSObject *, UIView *> *gDKEntranceSearchCopies;

// 槽位子树只有两三层，按类名找入口视图。
static DKTopBarEntranceKind DKEntranceKindInView(UIView *view, NSInteger depth) {
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:%c(AWELeftSideBarEntranceView)]) return DKTopBarEntranceSideBar;
        if ([sub isKindOfClass:%c(AWEHPDiscoverFeedEntranceView)]) return DKTopBarEntranceSearch;
        if (depth > 1) {
            DKTopBarEntranceKind kind = DKEntranceKindInView(sub, depth - 1);
            if (kind != DKTopBarEntranceNone) return kind;
        }
    }
    return DKTopBarEntranceNone;
}

static DKTopBarEntranceMode DKEntranceMode(DKTopBarEntranceKind kind) {
    if (kind == DKTopBarEntranceSideBar && DKInstagramMovesPublishToTopLeft()) {
        return DKTopBarEntranceRemoved;
    }
    if (kind == DKTopBarEntranceSearch && DKInstagramHidesTopSearch()) {
        return DKTopBarEntranceRemoved;
    }
    NSString *key = kind == DKTopBarEntranceSideBar ? DKKeyTopBarSideBarMode
                  : kind == DKTopBarEntranceSearch ? DKKeyTopBarSearchMode : nil;
    if (!key) return DKTopBarEntranceShown;
    NSInteger mode = DKPrefInteger(key);
    if (mode == DKTopBarEntranceHidden) return DKTopBarEntranceHidden;
    if (mode == DKTopBarEntranceRemoved) return DKTopBarEntranceRemoved;
    return DKTopBarEntranceShown;
}

// 槽位类型记在关联对象上，hitTest 直接读，不在每次触摸时遍历子树。
static DKTopBarEntranceKind DKEntranceRefreshKind(UIView *item) {
    DKTopBarEntranceKind kind = DKEntranceKindInView(item, 3);
    objc_setAssociatedObject(item, &kDKEntranceKindKey, kind ? @(kind) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return kind;
}

static DKTopBarEntranceKind DKEntranceCachedKind(UIView *item) {
    return (DKTopBarEntranceKind)[objc_getAssociatedObject(item, &kDKEntranceKindKey) integerValue];
}

static void DKEntranceApplySmartAlpha(UIView *item, BOOL hide) {
    BOOL previous = objc_getAssociatedObject(item, &kDKEntranceSmartHiddenKey) != nil;
    if (!hide && !previous) return;
    DKAdjustPresentationAlphaForOwner(item, @"feed.top-bar", hide ? 0.0 : 1.0);
    if (hide != previous) {
        objc_setAssociatedObject(item, &kDKEntranceSmartHiddenKey, hide ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKEntranceApplyKind(UIView *item, DKTopBarEntranceKind kind) {
    DKTopBarEntranceMode mode = DKEntranceMode(kind);
    DKAdjustFade(item, mode == DKTopBarEntranceShown ? 1.0 : 0.0, item.bounds.size);
    NSString *component = kind == DKTopBarEntranceSearch ? @"feed.search"
        : (kind == DKTopBarEntranceSideBar ? @"feed.sidebar" : nil);
    DKSmartCleanRule rule = item.window && component ? DKSmartCleanRuleForView(item, component)
        : (DKSmartCleanRule){DKSmartCleanVisibilityInherit, 1.0, DKSmartCleanRuleSourceNone, NO};
    BOOL smartHide = rule.visibility == DKSmartCleanVisibilityHide;
    DKEntranceApplySmartAlpha(item, smartHide && !DKSmartCleanInheritsChromeFade(item, rule, component));
    DKSmartCleanSetPassthroughForOwner(item, @"feed.top-bar", smartHide);
    if (component && item.window) {
        BOOL alreadyHidden = item.isHidden || mode != DKTopBarEntranceShown;
        DKSmartCleanOutcomeKind outcome = DKSmartCleanOutcomeRestored;
        if (smartHide) {
            outcome = alreadyHidden ? DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent
                                    : DKSmartCleanOutcomeHiddenBySmart;
        } else if (DKSmartCleanEnabled() && DKSmartCleanCurrentMode() == DKSmartCleanModeImmersive
                   && DKSmartCleanComponentIsImmersiveCore(DKSmartCleanCurrentScene(), component)
                   && !DKSmartCleanIsImmersiveCoreActiveForView(item)) {
            outcome = DKSmartCleanOutcomeDeferredByGuard;
        }
        DKSmartCleanReportOutcome(item, DKSmartCleanSceneUnknown, component, @"feed.top-bar",
                                  outcome, NSStringFromClass(item.class), component, @"");
    }
}

static void DKEntranceApply(UIView *item) {
    DKTopBarEntranceKind kind = DKEntranceRefreshKind(item);
    if (kind != DKTopBarEntranceNone) {
        if (!gDKEntranceSlots) gDKEntranceSlots = [NSHashTable weakObjectsHashTable];
        [gDKEntranceSlots addObject:item];
    }
    DKEntranceApplyKind(item, kind);
}

static BOOL DKEntranceShouldSuppressCommentSearchCopy(void) {
    // 开启顶栏动态收缩隐藏（Siriai交互 / tiktok交互 / 跟随底栏）、INS 顶栏显隐或隐藏右上角搜索、以及默认隐藏顶栏时，
    // 打开评论区严禁在右上角冒出独立的搜索放大镜副本按钮。
    return DKTopBarMotionIsActive()
        || DKInstagramTopBarAutoHideActive()
        || DKInstagramHidesTopSearch()
        || DKPrefBool(DKKeyTopBarHideUntilPaused);
}

static void DKEntranceApplySearchCopy(UIView *copy, BOOL configured) {
    if (![copy isKindOfClass:UIView.class]) return;
    DKTopBarEntranceMode mode = DKEntranceMode(DKTopBarEntranceSearch);
    BOOL collapseHide = DKEntranceShouldSuppressCommentSearchCopy();
    BOOL allowShow = (mode == DKTopBarEntranceShown) && !collapseHide;
    DKAdjustFade(copy, allowShow ? DKTopBarAlphaFactor() : 0.0, copy.bounds.size);
    DKTopBarGlassApplySearchCopy(copy, allowShow);
    // 副本挂在首页根视图，不能从窗口内的响应链把它误判为首页搜索。
    BOOL smartHide = collapseHide || (configured && DKSmartCleanCommentIsActiveInWindow(copy.window)
        && DKSmartCleanRuleForOwnedView(copy, DKSmartCleanSceneComments, @"feed.search").visibility
            == DKSmartCleanVisibilityHide);
    DKEntranceApplySmartAlpha(copy, smartHide);
    DKSmartCleanSetPassthroughForOwner(copy, @"feed.top-bar", smartHide || mode == DKTopBarEntranceRemoved);
    if (configured && copy.window && DKSmartCleanCommentIsActiveInWindow(copy.window)) {
        BOOL alreadyHidden = copy.isHidden || mode != DKTopBarEntranceShown;
        DKSmartCleanReportOutcome(copy, DKSmartCleanSceneComments, @"feed.search", @"feed.top-bar",
                                  smartHide
                                      ? (alreadyHidden ? DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent
                                                       : DKSmartCleanOutcomeHiddenBySmart)
                                      : DKSmartCleanOutcomeRestored,
                                  NSStringFromClass(copy.class), @"comments_search_copy", @"");
    }
}

void DKTopBarEntranceRefresh(void) {
    for (UIView *slot in gDKEntranceSlots.allObjects) DKEntranceApplyKind(slot, DKEntranceCachedKind(slot));
    for (UIView *copy in gDKEntranceSearchCopies.objectEnumerator.allObjects) DKEntranceApplySearchCopy(copy, YES);
}

%hook AWEHPTopBarCTAItemView

- (void)layoutSubviews {
    %orig;
    DKEntranceApply(self);
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        DKEntranceApply(self);
    } else {
        DKEntranceApplySmartAlpha(self, NO);
        DKSmartCleanSetPassthroughForOwner(self, @"feed.top-bar", NO);
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (DKEntranceMode(DKEntranceCachedKind(self)) == DKTopBarEntranceRemoved) return nil;
    if (DKTopBarGlassSlotRejectsPoint(self, point)) return nil;
    return %orig;
}

%end

// 评论区每次打开都会重新配置副本。Smart 设置变化会定向更新当前副本。
%hook AWEHPTopBarSearchEntranceController

- (void)setupCopyFeedDiscoverEntranceView:(UIView *)view {
    %orig;
    if (!gDKEntranceSearchCopies) gDKEntranceSearchCopies = [NSMapTable weakToWeakObjectsMapTable];
    UIView *previous = [gDKEntranceSearchCopies objectForKey:self];
    if (previous && previous != view) DKEntranceApplySearchCopy(previous, NO);
    if (view) [gDKEntranceSearchCopies setObject:view forKey:self];
    else [gDKEntranceSearchCopies removeObjectForKey:self];
    DKEntranceApplySearchCopy(view, YES);
    if (view && !view.window && DKSmartCleanEnabled()) {
        __weak NSObject *owner = self;
        __weak UIView *pendingCopy = view;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSObject *currentOwner = owner;
            UIView *copy = pendingCopy;
            if (currentOwner && copy && [gDKEntranceSearchCopies objectForKey:currentOwner] == copy) {
                DKEntranceApplySearchCopy(copy, YES);
            }
        });
    }
}

%end

%ctor {
    %init;
    DKSmartCleanRegisterRefresh(@"feed.top-bar", ^{ DKTopBarEntranceRefresh(); });
}
