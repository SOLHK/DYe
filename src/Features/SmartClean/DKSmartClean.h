#ifndef DKSmartClean_h
#define DKSmartClean_h

#import <UIKit/UIKit.h>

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

typedef struct {
    DKSmartCleanVisibility visibility;
    CGFloat opacity;
} DKSmartCleanRule;

#ifdef __cplusplus
extern "C" {
#endif

BOOL DKSmartCleanEnabled(void);
BOOL DKSmartCleanAutomaticEnabled(void);
DKSmartCleanScene DKSmartCleanManualScene(void);
DKSmartCleanRule DKSmartCleanResolve(DKSmartCleanScene scene, NSString *component);

// Feed adapters use the owning playback/root hierarchy. Other adapters pass a
// scene only after checking their existing native owner/slot.
DKSmartCleanRule DKSmartCleanRuleForView(UIView *view, NSString *component);
DKSmartCleanRule DKSmartCleanRuleForOwnedView(UIView *view, DKSmartCleanScene scene, NSString *component);
DKSmartCleanScene DKSmartCleanCurrentScene(void);
void DKSmartCleanObserveOwnedScene(UIView *view, DKSmartCleanScene scene);
void DKSmartCleanPlaybackDidChange(UIViewController *page, BOOL displaying);
void DKSmartCleanCommentDidChange(UIViewController *controller, BOOL displaying);
BOOL DKSmartCleanCommentIsActiveInWindow(UIWindow *window);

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
