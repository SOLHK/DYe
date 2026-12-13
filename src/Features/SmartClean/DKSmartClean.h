#ifndef DKSmartClean_h
#define DKSmartClean_h

#import <UIKit/UIKit.h>
#import "DKImmersionState.h"

typedef NS_ENUM(NSInteger, DKSmartCleanMode) {
    DKSmartCleanModeNative,
    DKSmartCleanModeLight,
    DKSmartCleanModeImmersive,
    DKSmartCleanModeCustom,
};

typedef NS_ENUM(NSInteger, DKSmartCleanScene) {
    DKSmartCleanSceneUnknown,
    DKSmartCleanSceneHome,
    DKSmartCleanSceneFollowing,
    DKSmartCleanScenePhoto,
    DKSmartCleanSceneLivePreview,
    DKSmartCleanSceneSearch,
    DKSmartCleanSceneProfile,
    DKSmartCleanSceneDetail,
    DKSmartCleanSceneComments,
    DKSmartCleanSceneFriends,
};

typedef NS_ENUM(NSInteger, DKSmartCleanVisibility) {
    DKSmartCleanVisibilityInherit,
    DKSmartCleanVisibilityShow,
    DKSmartCleanVisibilityHide,
};

typedef NS_ENUM(NSInteger, DKSmartCleanRuleSource) {
    DKSmartCleanRuleSourceNone = 0,
    DKSmartCleanRuleSourcePresetLight = 1,
    DKSmartCleanRuleSourcePresetImmersiveBase = 2,
    DKSmartCleanRuleSourcePresetImmersiveCore = 3,
    DKSmartCleanRuleSourceCustom = 4,
};

typedef NS_ENUM(NSInteger, DKSmartCleanOutcomeKind) {
    DKSmartCleanOutcomeRestored = 0,
    DKSmartCleanOutcomeHiddenBySmart = 1,
    DKSmartCleanOutcomeDimmedBySmart = 2,
    DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent = 3,
    DKSmartCleanOutcomeTargetAbsent = 4,
    DKSmartCleanOutcomeDeferredByGuard = 5,
    DKSmartCleanOutcomeUnadapted = 6,
};

typedef struct {
    DKSmartCleanVisibility visibility;
    CGFloat opacity;
    DKSmartCleanRuleSource source;
    BOOL collapsesLayout;
} DKSmartCleanRule;

#ifdef __cplusplus
extern "C" {
#endif

BOOL DKSmartCleanEnabled(void);
BOOL DKSmartCleanAutomaticEnabled(void);
DKSmartCleanScene DKSmartCleanManualScene(void);
NSUInteger DKSmartCleanConfigVersion(void);

DKSmartCleanRule DKSmartCleanResolve(DKSmartCleanScene scene, NSString *component);
DKSmartCleanRule DKSmartCleanResolveForState(DKSmartCleanScene scene, NSString *component, BOOL immersiveCoreActive);

// Feed adapters use the owning playback/root hierarchy. Other adapters pass a
// scene only after checking their existing native owner/slot.
// Reuse the feed owner's classification within one synchronous adapter layout only.
void DKSmartCleanPerformLayoutPass(UIView *root, dispatch_block_t apply);
BOOL DKSmartCleanKeepsPresetRows(UIViewController *page);
void DKSmartCleanHoldPresetLeaf(UIView *view, BOOL hidden, BOOL persistentBadge);
DKSmartCleanRule DKSmartCleanRuleForView(UIView *view, NSString *component);
DKSmartCleanRule DKSmartCleanRuleForOwnedView(UIView *view, DKSmartCleanScene scene, NSString *component);
DKSmartCleanScene DKSmartCleanCurrentScene(void);
NSString *DKSmartCleanCurrentSceneReason(void);
void DKSmartCleanObserveOwnedScene(UIView *view, DKSmartCleanScene scene);
void DKSmartCleanPlaybackDidChange(UIViewController *page, BOOL displaying);
void DKSmartCleanCommentDidChange(UIViewController *controller, BOOL displaying);
BOOL DKSmartCleanCommentIsActiveInWindow(UIWindow *window);

// Single presentation state for the displayed work.
DKCleanPhase DKSmartCleanStateForPage(UIViewController *page);
BOOL DKSmartCleanIsImmersiveCoreActiveForPage(UIViewController *page);
BOOL DKSmartCleanIsImmersiveCoreActiveForView(UIView *view);
BOOL DKSmartCleanChromeTransitionPending(void);
void DKSmartCleanPagePlayerEvent(UIViewController *page, id sender, BOOL stopped, BOOL firstFrame);
BOOL DKSmartCleanTracksWindow(UIWindow *window);
void DKSmartCleanWindowSetTouching(UIWindow *window, BOOL touching);
void DKSmartCleanFeedSetTransitioning(UIScrollView *table, BOOL transitioning);
void DKSmartCleanPageRecheck(UIViewController *page);
void DKSmartCleanFeedOwnerDidSettle(UIViewController *owner);
void DKSmartCleanPlaybackEnvironmentDidChange(void);
void DKSmartCleanPlayerControllerDidChange(UIViewController *sender, BOOL stopped, BOOL firstFrame);
void DKSmartCleanPageSetProgressSliding(UIViewController *page, BOOL sliding);
void DKSmartCleanPageSetOverlayActive(UIViewController *page, BOOL active);
void DKSmartCleanPageDidSwitchWork(UIViewController *page, NSString *workID);
void DKSmartCleanPageDidAppear(UIViewController *page);
void DKSmartCleanPageDidDisappear(UIViewController *page);
UIViewController *DKSmartCleanPlaybackPageInWindow(UIWindow *window);
UIViewController *DKSmartCleanActivePlaybackPage(void);
BOOL DKSmartCleanIsQuickClearActiveForPage(UIViewController * _Nullable page);
BOOL DKSmartCleanQuickClearOwns(UIView *view);
BOOL DKSmartCleanQuickClearShouldClaimControl(UIView *view);
BOOL DKSmartCleanQuickClearIsClearedForPage(UIViewController * _Nullable page);
void DKSmartCleanQuickClearHideViewTree(UIView *root);
void DKSmartCleanQuickClearFeedDidDisappear(UIViewController *owner);
void DKSmartCleanQuickClearCell(UIViewController *owner, UITableViewCell *cell, BOOL displaying);
void DKSmartCleanQuickClearPageDidLayout(UIViewController *page);
void DKSmartCleanSetImmersiveDelay(NSTimeInterval seconds);

// Real-outcome telemetry reported strictly by adapters that actually execute apply/restore.
void DKSmartCleanBeginAdapterPass(NSString *owner, UIWindow *window);
void DKSmartCleanReportOutcome(UIView *view, DKSmartCleanScene scene, NSString *component,
                               NSString *owner, DKSmartCleanOutcomeKind outcome,
                               NSString *targetClass, NSString *structuredIdentity, NSString *detail);
NSString *DKSmartCleanActualSummaryForCurrentScene(void);
NSString *DKSmartCleanActualDetailsForCurrentScene(void);
NSString *DKSmartCleanDiagnostics(void);

// These callbacks re-read current context. They must apply through the original
// component owner. Callbacks capture neither a view nor a page session.
void DKSmartCleanRegisterRefresh(NSString *owner, dispatch_block_t refresh);
void DKSmartCleanConfigurationDidChange(void);
void DKSmartCleanOwnerConfigurationDidChange(NSString *owner);

// Apply only to the precise interactive unit, never to a mixed parent stack.
void DKSmartCleanSetPassthrough(UIView *view, BOOL passthrough);
void DKSmartCleanSetPassthroughForOwner(UIView *view, NSString *owner, BOOL passthrough);
BOOL DKSmartCleanSuppressesFallbackHit(UIView *container, UIView *hit, CGPoint point);

#ifdef __cplusplus
}
#endif
#endif
