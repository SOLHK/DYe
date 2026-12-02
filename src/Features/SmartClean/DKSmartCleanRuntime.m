#import "DKSmartClean.h"
#import "DKSmartCleanPolicy.h"
#import "DKContentFilter.h"
#import "DKSettingsInternal.h"
#import "DKUtils.h"
#import "DKVideoFeedTable.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>

static DKSmartCleanRule DKSmartCleanUnchanged(void) {
    return (DKSmartCleanRule){DKSmartCleanVisibilityInherit, 1.0};
}

@interface DKSmartCleanWindowContext : NSObject
@property (nonatomic, weak) UIViewController *playback;
@property (nonatomic) DKSmartCleanScene playbackScene;
@property (nonatomic, weak) UIViewController *comment;
@property (nonatomic, weak) UIView *lastView;
@property (nonatomic) DKSmartCleanScene lastScene;
@end

@implementation DKSmartCleanWindowContext
@end

static NSMapTable<UIWindow *, DKSmartCleanWindowContext *> *gSmartCleanWindows;
static __weak UIWindow *gSmartCleanLastWindow;

static BOOL DKSmartCleanIsKind(id object, NSString *name) {
    Class cls = NSClassFromString(name);
    return cls && [object isKindOfClass:cls];
}

static BOOL DKSmartCleanUsableWindow(UIWindow *window) {
    return window && !window.hidden && window.alpha > 0.01
        && window.windowLevel == UIWindowLevelNormal;
}

static DKSmartCleanWindowContext *DKSmartCleanContext(UIWindow *window) {
    if (!DKSmartCleanUsableWindow(window)) return nil;
    if (!gSmartCleanWindows) gSmartCleanWindows = [NSMapTable weakToStrongObjectsMapTable];
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
    if (!context) {
        context = [DKSmartCleanWindowContext new];
        [gSmartCleanWindows setObject:context forKey:window];
    }
    return context;
}

static UIViewController *DKSmartCleanOwningController(UIView *view) {
    UIResponder *responder = view;
    for (NSUInteger depth = 0; responder && depth < 32; depth++, responder = responder.nextResponder) {
        if ([responder isKindOfClass:UIViewController.class]) return (UIViewController *)responder;
    }
    return nil;
}

static UIViewController *DKSmartCleanAncestor(UIViewController *owner, NSString *name) {
    for (NSUInteger depth = 0; owner && depth < 24; depth++, owner = owner.parentViewController) {
        if (DKSmartCleanIsKind(owner, name)) return owner;
    }
    return nil;
}

static BOOL DKSmartCleanControllerSelected(UIViewController *owner) {
    for (NSUInteger depth = 0; owner && depth < 24; depth++) {
        UIViewController *parent = owner.parentViewController;
        if ([parent isKindOfClass:UINavigationController.class]
            && ((UINavigationController *)parent).topViewController != owner) return NO;
        if ([parent isKindOfClass:UITabBarController.class]
            && ((UITabBarController *)parent).selectedViewController != owner) return NO;
        owner = parent;
    }
    return YES;
}

static BOOL DKSmartCleanControllerUncovered(UIViewController *owner) {
    for (NSUInteger depth = 0; owner && depth < 24; depth++, owner = owner.parentViewController) {
        UIViewController *presented = owner.presentedViewController;
        if (presented && !presented.isBeingDismissed) return NO;
    }
    return YES;
}

static BOOL DKSmartCleanVisible(UIView *view) {
    UIWindow *window = view.window;
    if (!DKSmartCleanUsableWindow(window) || CGRectIsEmpty(view.bounds)) return NO;
    for (UIView *node = view; node && node != window; node = node.superview) {
        if (node.hidden || node.alpha <= 0.01) return NO;
    }
    CGRect bounds = [view convertRect:view.bounds toView:window];
    return CGRectIntersectsRect(bounds, window.bounds);
}

static BOOL DKSmartCleanMountedOwner(UIView *view) {
    return DKSmartCleanUsableWindow(view.window)
        && DKSmartCleanControllerSelected(DKSmartCleanOwningController(view));
}

static BOOL DKSmartCleanIsPhoto(UIViewController *page, id model) {
    if (DKSmartCleanIsKind(page, @"AFDStoryPlayInteractionViewController")) return YES;
    return DKSmartCleanIsKind(model, @"AWEAwemeModel") && [(AWEAwemeModel *)model awemeType] == 68;
}

static DKSmartCleanScene DKSmartCleanSceneForPlayback(UIViewController *page) {
    UIView *root = page.viewIfLoaded;
    if (!DKSmartCleanUsableWindow(root.window) || !DKSmartCleanControllerSelected(page)
        || !DKFilterBool(page, @selector(isDisplaying)) || DKFilterBool(page, @selector(isPreload))) {
        return DKSmartCleanSceneUnknown;
    }

    id model = DKFilterObject(page, @selector(model));
    if (DKSmartCleanAncestor(page, @"AWEAwemeDetailTableViewController")) {
        return DKSmartCleanIsPhoto(page, model) ? DKSmartCleanScenePhoto : DKSmartCleanSceneDetail;
    }
    UITableView *table = (id)DKFeedTableForView(root);
    BOOL waitingForMount = NO;
    if (!table || !DKVideoFeedTableIsSelectedRoot(table, &waitingForMount)) return DKSmartCleanSceneUnknown;
    if (DKSmartCleanIsPhoto(page, model)) return DKSmartCleanScenePhoto;
    if (DKSmartCleanAncestor(page, @"AFDFamiliarViewController")) return DKSmartCleanSceneFriends;

    // Require a positive semantic source as well as the selected native root
    // table. A different or ambiguous source is never treated as Following.
    UIViewController *owner = DKSmartCleanAncestor(DKSmartCleanOwningController(table), @"AWEFeedTableViewController");
    if (!owner && DKSmartCleanIsKind(table.delegate, @"AWEFeedTableViewController")
        && [(AWEFeedTableViewController *)table.delegate tableView] == table) owner = (id)table.delegate;
    id data = DKFilterObject(owner, @selector(dataController));
    DKFilterSource binding = data ? DKFilterControllerSource(data) : DKFilterSourceUnknown;
    if (binding == DKFilterSourceOther || binding == DKFilterSourceConflict) return DKSmartCleanSceneUnknown;
    BOOL recommended = binding == DKFilterSourceRecommended;
    id ownerSource = DKFilterObject(owner, @selector(referString));
    if (![ownerSource isKindOfClass:NSString.class] || ![ownerSource length]) {
        ownerSource = DKFilterObject(owner, @selector(currentReferString));
    }
    id sources[] = {ownerSource, DKFilterObject(model, @selector(referString))};
    for (NSUInteger i = 0; i < sizeof(sources) / sizeof(sources[0]); i++) {
        id source = sources[i];
        if (![source isKindOfClass:NSString.class] || ![source length]) continue;
        if (![source isEqualToString:@"homepage_hot"]) return DKSmartCleanSceneUnknown;
        recommended = YES;
    }
    if (recommended) {
        return DKFilterIsLive(model) ? DKSmartCleanSceneLivePreview : DKSmartCleanSceneHome;
    }
    return DKSmartCleanSceneUnknown;
}

static DKSmartCleanScene DKSmartCleanSceneForView(UIView *view) {
    if (!DKSmartCleanMountedOwner(view)) return DKSmartCleanSceneUnknown;
    UIViewController *owner = DKSmartCleanOwningController(view);
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:view.window];
    UIViewController *comment = DKSmartCleanAncestor(owner, @"AWECommentContainerViewController");
    if (comment) {
        return comment == context.comment && DKSmartCleanCommentIsActiveInWindow(view.window)
            ? DKSmartCleanSceneComments : DKSmartCleanSceneUnknown;
    }

    UIViewController *page = DKPlayInteractionControllerForView(view);
    if (page) return DKSmartCleanSceneForPlayback(page);
    UIViewController *detail = DKSmartCleanAncestor(owner, @"AWEAwemeDetailTableViewController");
    if (detail) {
        if (DKSmartCleanAncestor(context.playback, @"AWEAwemeDetailTableViewController") == detail
            && DKSmartCleanSceneForPlayback(context.playback) == DKSmartCleanScenePhoto) return DKSmartCleanScenePhoto;
        return DKSmartCleanSceneDetail;
    }

    AWEFeedContainerViewController *feed = (id)DKSmartCleanAncestor(owner, @"AWEFeedContainerViewController");
    // The feed's header is a sibling of the currently displaying video.
    if (feed && [feed respondsToSelector:@selector(topBarContainer)]
        && (view == feed.topBarContainer || [view isDescendantOfView:feed.topBarContainer])) {
        if ([context.playback.viewIfLoaded isDescendantOfView:feed.viewIfLoaded]) {
            return DKSmartCleanSceneForPlayback(context.playback);
        }
    }
    return DKSmartCleanSceneUnknown;
}

void DKSmartCleanObserveOwnedScene(UIView *view, DKSmartCleanScene scene) {
    if (!NSThread.isMainThread || scene == DKSmartCleanSceneUnknown || scene == DKSmartCleanSceneComments
        || !DKSmartCleanMountedOwner(view)) return;
    // The owner may be a clipped/hidden leaf of a visible page. Use the
    // controlling view for observation, so Smart's own fade can't erase focus.
    UIViewController *owner = DKSmartCleanOwningController(view);
    if (!DKSmartCleanControllerUncovered(owner)) return;
    UIView *ownerView = owner.viewIfLoaded ?: view;
    if (!DKSmartCleanVisible(ownerView)) return;
    UIWindow *window = ownerView.window;
    if (DKSmartCleanCommentIsActiveInWindow(window)) return;
    DKSmartCleanWindowContext *context = DKSmartCleanContext(window);
    if (context.lastView == ownerView && context.lastScene == scene) return;
    context.lastView = ownerView;
    context.lastScene = scene;
    gSmartCleanLastWindow = window;
}

DKSmartCleanRule DKSmartCleanRuleForView(UIView *view, NSString *component) {
    if (!NSThread.isMainThread || !DKSmartCleanEnabled() || !view.window) return DKSmartCleanUnchanged();
    return DKSmartCleanResolve(DKSmartCleanSceneForView(view), component);
}

DKSmartCleanRule DKSmartCleanRuleForOwnedView(UIView *view, DKSmartCleanScene scene, NSString *component) {
    if (!NSThread.isMainThread || !view.window) return DKSmartCleanUnchanged();
    DKSmartCleanObserveOwnedScene(view, scene);
    if (!DKSmartCleanEnabled() || !DKSmartCleanMountedOwner(view)) return DKSmartCleanUnchanged();
    if (scene == DKSmartCleanSceneComments) {
        if (!DKSmartCleanCommentIsActiveInWindow(view.window)) return DKSmartCleanUnchanged();
        UIViewController *comment = DKSmartCleanAncestor(DKSmartCleanOwningController(view), @"AWECommentContainerViewController");
        DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:view.window];
        if (comment && comment != context.comment) return DKSmartCleanUnchanged();
    }
    return DKSmartCleanResolve(scene, component);
}

DKSmartCleanScene DKSmartCleanCurrentScene(void) {
    if (!NSThread.isMainThread) return DKSmartCleanSceneUnknown;
    UIView *settings = DKSettingsCurrentPage().viewIfLoaded;
    UIWindow *window = settings.window ?: gSmartCleanLastWindow;
    if (!window) return DKSmartCleanSceneUnknown;
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
    if (DKSmartCleanCommentIsActiveInWindow(window)) return DKSmartCleanSceneComments;
    DKSmartCleanScene last = context.lastScene;
    if (last != DKSmartCleanSceneUnknown && context.lastView.window == window) {
        // Keep the originating content in the readout while Dye's settings
        // are covering it, without applying that scene to the settings UI.
        if (settings.window == window || (DKSmartCleanVisible(context.lastView)
            && DKSmartCleanMountedOwner(context.lastView)
            && DKSmartCleanControllerUncovered(DKSmartCleanOwningController(context.lastView)))) return last;
    }
    return DKSmartCleanSceneForPlayback(context.playback);
}

BOOL DKSmartCleanCommentIsActiveInWindow(UIWindow *window) {
    if (!NSThread.isMainThread || !DKSmartCleanUsableWindow(window)) return NO;
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
    UIView *comment = context.comment.viewIfLoaded;
    return comment.window == window && DKSmartCleanVisible(comment);
}

static NSMutableDictionary<NSString *, dispatch_block_t> *gSmartCleanRefreshers;
static NSMutableSet<NSString *> *gSmartCleanPendingOwners;
static BOOL gSmartCleanRefreshAll;
static BOOL gSmartCleanScheduled;

void DKSmartCleanRegisterRefresh(NSString *owner, dispatch_block_t refresh) {
    if (!owner.length || !refresh) return;
    if (!gSmartCleanRefreshers) gSmartCleanRefreshers = [NSMutableDictionary dictionary];
    gSmartCleanRefreshers[owner] = [refresh copy];
}

static void DKSmartCleanScheduleRefresh(NSString *owner) {
    if (owner) {
        if (!gSmartCleanPendingOwners) gSmartCleanPendingOwners = [NSMutableSet set];
        [gSmartCleanPendingOwners addObject:owner];
    } else {
        gSmartCleanRefreshAll = YES;
    }
    if (gSmartCleanScheduled) return;
    gSmartCleanScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gSmartCleanScheduled = NO;
        NSArray<NSString *> *owners = gSmartCleanRefreshAll ? gSmartCleanRefreshers.allKeys
                                                            : gSmartCleanPendingOwners.allObjects;
        gSmartCleanRefreshAll = NO;
        [gSmartCleanPendingOwners removeAllObjects];
        for (NSString *key in owners) {
            dispatch_block_t refresh = gSmartCleanRefreshers[key];
            if (refresh) refresh();
        }
    });
}

void DKSmartCleanOwnerConfigurationDidChange(NSString *owner) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKSmartCleanOwnerConfigurationDidChange(owner); });
        return;
    }
    DKSmartCleanPolicyInvalidate();
    DKSmartCleanScheduleRefresh(owner);
}

void DKSmartCleanConfigurationDidChange(void) {
    DKSmartCleanOwnerConfigurationDidChange(nil);
}

void DKSmartCleanPlaybackDidChange(UIViewController *page, BOOL displaying) {
    if (!NSThread.isMainThread || !page.viewIfLoaded.window) return;
    UIView *root = page.viewIfLoaded;
    DKSmartCleanWindowContext *context = DKSmartCleanContext(root.window);
    if (!displaying && context.playback != page) return;
    DKSmartCleanScene previous = context.playbackScene;
    if (displaying) {
        if (DKFilterBool(page, @selector(isPreload)) || !DKSmartCleanControllerSelected(page)) return;
        context.playback = page;
        DKSmartCleanScene scene = DKSmartCleanSceneForPlayback(page);
        context.playbackScene = scene;
        if (scene != DKSmartCleanSceneUnknown) DKSmartCleanObserveOwnedScene(root, scene);
        else if (DKSmartCleanControllerUncovered(page) && !DKSmartCleanCommentIsActiveInWindow(root.window)) {
            context.lastView = nil;
            context.lastScene = DKSmartCleanSceneUnknown;
        }
    } else {
        context.playback = nil;
        context.playbackScene = DKSmartCleanSceneUnknown;
        if (context.lastView == root) {
            context.lastView = nil;
            context.lastScene = DKSmartCleanSceneUnknown;
        }
    }
    if (DKSmartCleanEnabled() && context.playbackScene != previous) {
        DKSmartCleanScheduleRefresh(@"feed.top-bar");
        DKSmartCleanScheduleRefresh(@"feed.detail-navigation");
    }
}

void DKSmartCleanCommentDidChange(UIViewController *controller, BOOL displaying) {
    if (!NSThread.isMainThread || !controller) return;
    UIView *view = controller.viewIfLoaded;
    if (displaying) {
        UIWindow *window = view.window ?: controller.presentingViewController.viewIfLoaded.window
            ?: controller.parentViewController.viewIfLoaded.window;
        DKSmartCleanWindowContext *context = DKSmartCleanContext(window);
        context.comment = controller;
        if (DKSmartCleanVisible(view)) gSmartCleanLastWindow = view.window;
    } else {
        // UIKit may detach the view before viewDidDisappear:.
        for (UIWindow *window in gSmartCleanWindows) {
            DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
            if (context.comment != controller) continue;
            context.comment = nil;
            DKSmartCleanObserveOwnedScene(context.playback.viewIfLoaded, DKSmartCleanSceneForPlayback(context.playback));
        }
    }
    if (DKSmartCleanEnabled()) {
        DKSmartCleanScheduleRefresh(@"feed.top-bar");
        DKSmartCleanScheduleRefresh(@"feed.detail-navigation");
        DKSmartCleanScheduleRefresh(@"comments.header-tags");
    }
}

@interface DKSmartCleanInteraction : NSObject
@property (nonatomic, strong) NSMutableSet<NSString *> *owners;
@property (nonatomic) BOOL originalInteraction;
@property (nonatomic) BOOL originalAccessibilityHidden;
@end

@implementation DKSmartCleanInteraction
@end

static char kDKSmartCleanInteraction;
static NSHashTable<UIView *> *gSmartCleanPassthroughViews;

void DKSmartCleanSetPassthroughForOwner(UIView *view, NSString *owner, BOOL passthrough) {
    if (!view || !owner.length || !NSThread.isMainThread) return;
    DKSmartCleanInteraction *state = objc_getAssociatedObject(view, &kDKSmartCleanInteraction);
    if (passthrough) {
        if (!state) {
            state = [DKSmartCleanInteraction new];
            state.owners = [NSMutableSet set];
            state.originalInteraction = view.userInteractionEnabled;
            state.originalAccessibilityHidden = view.accessibilityElementsHidden;
            objc_setAssociatedObject(view, &kDKSmartCleanInteraction, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (!gSmartCleanPassthroughViews) gSmartCleanPassthroughViews = [NSHashTable weakObjectsHashTable];
            [gSmartCleanPassthroughViews addObject:view];
        }
        [state.owners addObject:owner];
        if (view.userInteractionEnabled) {
            state.originalInteraction = YES;
            view.userInteractionEnabled = NO;
        }
        if (!view.accessibilityElementsHidden) {
            state.originalAccessibilityHidden = NO;
            view.accessibilityElementsHidden = YES;
        }
    } else if ([state.owners containsObject:owner]) {
        [state.owners removeObject:owner];
        if (state.owners.count) return;
        if (!view.userInteractionEnabled && state.originalInteraction) view.userInteractionEnabled = YES;
        if (view.accessibilityElementsHidden && !state.originalAccessibilityHidden) view.accessibilityElementsHidden = NO;
        objc_setAssociatedObject(view, &kDKSmartCleanInteraction, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gSmartCleanPassthroughViews removeObject:view];
    }
}
void DKSmartCleanSetPassthrough(UIView *view, BOOL passthrough) {
    DKSmartCleanSetPassthroughForOwner(view, @"default", passthrough);
}

BOOL DKSmartCleanSuppressesFallbackHit(UIView *container, UIView *hit, CGPoint point) {
    if (!hit || [hit isKindOfClass:UIControl.class] || !gSmartCleanPassthroughViews.count) return NO;
    if (hit != container && ![hit isDescendantOfView:container]) return NO;
    UIWindow *window = container.window;
    if (!window) return NO;
    for (UIView *target in gSmartCleanPassthroughViews) {
        if (target == hit || target.window != window || ![target isDescendantOfView:hit]) continue;
        if (CGRectContainsPoint(target.bounds, [target convertPoint:point fromView:container])) return YES;
    }
    return NO;
}

__attribute__((constructor)) static void DKSmartCleanObserveForeground(void) {
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                   object:nil queue:NSOperationQueue.mainQueue
                                               usingBlock:^(__unused NSNotification *notification) {
        if (DKSmartCleanEnabled()) DKSmartCleanConfigurationDidChange();
    }];
}
