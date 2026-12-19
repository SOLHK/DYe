// 榜单末尾的完整榜单入口：限定搜索中间页卡片，同时阻断 Lynx 命中。
#import "DKSearchClean.h"
#import "DKKeys.h"
#import "DKSmartClean.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import <objc/runtime.h>

@interface DKSearchLynxParams : NSObject
@property (nonatomic, readonly) NSDictionary *globalProps;
@end

@interface DKSearchLynxView : UIView
@property (nonatomic, readonly) NSString *url;
@property (nonatomic, readonly) DKSearchLynxParams *bdx_params;
@end

@interface DKSearchLynxContext : NSObject
@property (nonatomic, readonly) DKSearchLynxView *rootView;
@end

@interface LynxUI : NSObject
@property (nonatomic, readonly) UIView *view;
@property (nonatomic, readonly) DKSearchLynxContext *context;
@end

static char kDKSearchFooterTarget;
static char kDKSearchFooterOriginalHidden;
static char kDKSearchFooterSmartHidden;
static NSMapTable<LynxUI *, UIView *> *gDKSearchFooterViews;

static BOOL DKSearchRemoveFooter(void) {
    return DKPrefBool(DKKeySearchRemoveAllRanks) || DKPrefBool(DKKeySearchRemoveRankFooter);
}

// 按卡片配置内容识别中间页；榜单模板路径判据并存。
static BOOL DKSearchFooterScope(DKSearchLynxView *root) {
    if (DKSearchTemplateMatches(root.url, @"search_transfer_rank")) return YES;
    return [root respondsToSelector:@selector(bdx_params)] && DKSearchIsMiddlePageProps(root.bdx_params.globalProps);
}

static void DKSearchFooterApplyVisibility(UIView *view, BOOL remove, BOOL smartHidden) {
    if (!view) return;
    NSNumber *original = objc_getAssociatedObject(view, &kDKSearchFooterOriginalHidden);
    if (remove) {
        if (!original) objc_setAssociatedObject(view, &kDKSearchFooterOriginalHidden, @(view.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.hidden = YES;
    } else if (original) {
        if (view.hidden) view.hidden = original.boolValue;
        objc_setAssociatedObject(view, &kDKSearchFooterOriginalHidden, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL wasSmartHidden = objc_getAssociatedObject(view, &kDKSearchFooterSmartHidden) != nil;
    if (smartHidden || wasSmartHidden) {
        DKAdjustPresentationAlphaForOwner(view, @"search.rank-footer", smartHidden ? 0.0 : 1.0);
        DKSmartCleanSetPassthroughForOwner(view, @"search.rank-footer", smartHidden);
        objc_setAssociatedObject(view, &kDKSearchFooterSmartHidden, smartHidden ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKSearchApplyFooter(LynxUI *ui) {
    if (!NSThread.isMainThread) {
        __weak LynxUI *weakUI = ui;
        dispatch_async(dispatch_get_main_queue(), ^{
            LynxUI *current = weakUI;
            if (current) DKSearchApplyFooter(current);
        });
        return;
    }
    UIView *view = ui.view;
    UIView *previous = [gDKSearchFooterViews objectForKey:ui];
    BOOL target = [objc_getAssociatedObject(ui, &kDKSearchFooterTarget) boolValue] && DKSearchFooterScope(ui.context.rootView);
    if (!target) objc_setAssociatedObject(ui, &kDKSearchFooterTarget, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (previous && (previous != view || !target)) DKSearchFooterApplyVisibility(previous, NO, NO);
    if (!target || !view) {
        [gDKSearchFooterViews removeObjectForKey:ui];
        return;
    }

    if (!gDKSearchFooterViews) gDKSearchFooterViews = [NSMapTable weakToWeakObjectsMapTable];
    if (previous != view) [gDKSearchFooterViews setObject:view forKey:ui];
    DKSmartCleanRule rule = { DKSmartCleanVisibilityInherit, 1.0, DKSmartCleanRuleSourceNone, NO };
    BOOL scopeActive = DKSearchSmartScopeIsActive(view);
    if (scopeActive) {
        rule = DKSmartCleanRuleForOwnedView(view, DKSmartCleanSceneSearch, @"search.rank-footer");
    }
    BOOL remove = DKSearchRemoveFooter();
    BOOL smartHide = !remove && rule.visibility == DKSmartCleanVisibilityHide;
    DKSearchFooterApplyVisibility(view, remove, smartHide);
    if (view.window && scopeActive) {
        BOOL alreadyHidden = remove || view.isHidden;
        DKSmartCleanReportOutcome(view, DKSmartCleanSceneSearch, @"search.rank-footer", @"search.rank-footer",
                                  rule.visibility == DKSmartCleanVisibilityHide
                                      ? (alreadyHidden ? DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent
                                                       : DKSmartCleanOutcomeHiddenBySmart)
                                      : DKSmartCleanOutcomeRestored,
                                  NSStringFromClass(view.class), @"search_transfer_rank", @"");
    }
}

void DKSearchRefreshSmartFooters(UIView *scope) {
    for (LynxUI *ui in gDKSearchFooterViews.keyEnumerator.allObjects) {
        if (!scope || [ui.view isDescendantOfView:scope]) DKSearchApplyFooter(ui);
    }
}

%hook LynxUI
- (void)setAccessibilityLabel:(NSString *)label requestReset:(BOOL)reset {
    %orig;
    BOOL target = [label isKindOfClass:NSString.class] && [label hasPrefix:@"查看完整"];
    if (!target && !objc_getAssociatedObject(self, &kDKSearchFooterTarget)) return;
    objc_setAssociatedObject(self, &kDKSearchFooterTarget, target ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKSearchApplyFooter(self);
}
- (void)propsDidUpdate {
    %orig;
    if (objc_getAssociatedObject(self, &kDKSearchFooterTarget)) DKSearchApplyFooter(self);
}
- (BOOL)shouldHitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (NSThread.isMainThread && [gDKSearchFooterViews objectForKey:self]
        && (DKSearchRemoveFooter() || objc_getAssociatedObject(self.view, &kDKSearchFooterSmartHidden))) return NO;
    return %orig;
}
%end

%ctor {
    %init;
    DKSmartCleanRegisterRefresh(@"search.rank-footer", ^{ DKSearchRefreshSmartFooters(nil); });
}
