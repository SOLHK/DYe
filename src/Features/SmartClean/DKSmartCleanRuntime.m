#import "DKSmartClean.h"
#import "DKQuickClearIcon.h"
#import "DKSmartCleanPolicy.h"
#import "DKContentFilter.h"
#import "DKDebugInspector.h"
#import "DKFeedPagingBridge.h"
#import "DKSettingsInternal.h"
#import "DKSettings.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DKVideoFeedTable.h"
#import "DKVideoSwitchSpeed.h"
#import "DKViewAdjust.h"
#import "DouyinHeaders.h"
#import <math.h>
#import <objc/runtime.h>

static NSTimeInterval gDKSmartCleanImmersiveDelay = 2.5;
static const NSUInteger kDKSmartCleanMaxOutcomeRecords = 64;

static DKSmartCleanRule DKSmartCleanUnchanged(void) {
    return (DKSmartCleanRule){DKSmartCleanVisibilityInherit, 1.0, DKSmartCleanRuleSourceNone, NO};
}

@interface DKSmartCleanOutcomeRecord : NSObject
@property (nonatomic, weak) UIView *target;
@property (nonatomic, copy) NSString *componentID;
@property (nonatomic, copy) NSString *owner;
@property (nonatomic) DKSmartCleanScene scene;
@property (nonatomic) DKSmartCleanMode mode;
@property (nonatomic) NSUInteger configVersion;
@property (nonatomic) DKSmartCleanOutcomeKind outcome;
@property (nonatomic, copy) NSString *targetClass;
@property (nonatomic, copy) NSString *structuredIdentity;
@property (nonatomic, copy) NSString *detail;
@end

@implementation DKSmartCleanOutcomeRecord
@end

@interface DKSmartCleanPageSession : NSObject {
@public
    DKImmersionState immersion;
}
@property (nonatomic, weak) UIViewController *page;
@property (nonatomic, weak) UIWindow *window;
@property (nonatomic, copy) NSString *workID;
@property (nonatomic) DKSmartCleanScene scene;
@property (nonatomic) NSUInteger lastAppliedConfigVersion;
@property (nonatomic, strong) NSTimer *immersiveTimer;
@property (nonatomic) BOOL displaying;
@property (nonatomic, weak) id<UIViewControllerTransitionCoordinator> transition;
@property (nonatomic) BOOL navigating;
@property (nonatomic) BOOL playing;
@property (nonatomic, weak) id boundPlayer;
@property (nonatomic, weak) id boundVideo;
@property (nonatomic) BOOL observedFirstFrame;
@property (nonatomic) BOOL progressSliding;
@property (nonatomic) BOOL overlayActive;
@end

@implementation DKSmartCleanPageSession
- (void)dealloc {
    [_immersiveTimer invalidate];
}
@end

@interface DKSmartCleanWindowContext : NSObject
@property (nonatomic, weak) UIViewController *playback;
@property (nonatomic, weak) UIViewController *feedOwner;
@property (nonatomic) BOOL touching;
@property (nonatomic) DKSmartCleanScene playbackScene;
@property (nonatomic, weak) UIViewController *comment;
@property (nonatomic, weak) UIView *lastView;
@property (nonatomic) DKSmartCleanScene lastScene;
@property (nonatomic, strong) NSMutableDictionary<NSString *, DKSmartCleanOutcomeRecord *> *outcomes;
@end

@implementation DKSmartCleanWindowContext
- (instancetype)init {
    if ((self = [super init])) {
        _outcomes = [NSMutableDictionary dictionary];
    }
    return self;
}
@end

static NSMapTable<UIWindow *, DKSmartCleanWindowContext *> *gSmartCleanWindows;
static NSMapTable<UIViewController *, DKSmartCleanPageSession *> *gSmartCleanPageSessions;
static __weak UIWindow *gSmartCleanLastWindow;
static BOOL gSmartCleanAppInactive = NO;

static void DKSmartCleanRefreshImmersiveOwners(void);
static void DKSmartCleanResetIdle(DKSmartCleanPageSession *session) {
    if (!session) return;
    BOOL restore = session->immersion.phase == DKCleanImmersive;
    DKImmersionRequest(&session->immersion, DKCleanTransitioning);
    if (restore) DKSmartCleanRefreshImmersiveOwners();
    [session.immersiveTimer invalidate];
    session.immersiveTimer = nil;
}

void DKSmartCleanSetImmersiveDelay(NSTimeInterval seconds) {
    if (!isfinite(seconds) || seconds < 0.0) seconds = 2.5;
    gDKSmartCleanImmersiveDelay = seconds;
    if (NSThread.isMainThread && gSmartCleanPageSessions) {
        for (UIViewController *page in gSmartCleanPageSessions.keyEnumerator.allObjects) {
            DKSmartCleanResetIdle([gSmartCleanPageSessions objectForKey:page]);
        }
    }
}

static NSMutableDictionary<NSString *, dispatch_block_t> *gSmartCleanRefreshers;
static NSMutableSet<NSString *> *gSmartCleanPendingOwners;
static BOOL gSmartCleanRefreshAll;
static BOOL gSmartCleanScheduled;
static BOOL gSmartCleanAnimateTransition;

BOOL DKSmartCleanChromeTransitionPending(void) {
    return gSmartCleanAnimateTransition && gSmartCleanScheduled;
}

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

static DKSmartCleanPageSession *DKSmartCleanSessionForPage(UIViewController *page, BOOL create) {
    if (!page) return nil;
    if (!gSmartCleanPageSessions) gSmartCleanPageSessions = [NSMapTable weakToStrongObjectsMapTable];
    DKSmartCleanPageSession *session = [gSmartCleanPageSessions objectForKey:page];
    if (!session && create) {
        session = [DKSmartCleanPageSession new];
        session.page = page;
        session.window = page.viewIfLoaded.window;
        [gSmartCleanPageSessions setObject:session forKey:page];
    }
    if (session && page.viewIfLoaded.window) session.window = page.viewIfLoaded.window;
    return session;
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

static NSString *DKSmartCleanWorkIDForModel(id model) {
    id itemID = DKFilterObject(model, NSSelectorFromString(@"itemID"));
    if ([itemID isKindOfClass:NSString.class] && [(NSString *)itemID length]) return itemID;
    id awemeID = DKFilterObject(model, NSSelectorFromString(@"awemeID"));
    if ([awemeID isKindOfClass:NSString.class] && [(NSString *)awemeID length]) return awemeID;
    return nil;
}

static NSString *DKSmartCleanWorkIDForPage(UIViewController *page) {
    return DKSmartCleanWorkIDForModel(DKFilterObject(page, @selector(model)));
}

// A feed table keeps several complete, mounted interaction controllers. Only
// its currentInteractionController describes the work presented to the user.
static BOOL DKSmartCleanIsCurrentPage(UIViewController *page) {
    if (!page) return NO;
    UIViewController *owner = DKSmartCleanAncestor(page, @"AWEFeedTableViewController");
    SEL current = NSSelectorFromString(@"currentInteractionController");
    BOOL hasCurrent = [owner respondsToSelector:current];
    return DKImmersionPageIsSelected(DKSmartCleanVisible(page.viewIfLoaded), DKFilterBool(page, @selector(isPreload)),
                                     hasCurrent, hasCurrent && DKFilterObject(owner, current) == page,
                                     !hasCurrent && DKFilterBool(page, @selector(isDisplaying)));
}

// The 41.2 capture places the merge player and interaction controller under
// the same parent in both ordinary and rich-content cells. Never sample a
// neighboring/preloaded cell's player, even when the table reports playing.
static id DKSmartCleanPlayerForSession(DKSmartCleanPageSession *session) {
    UIViewController *page = session.page;
    if (!page || !session.workID.length) return nil;
    id player = nil;
    for (UIViewController *sibling in page.parentViewController.childViewControllers) {
        if (DKSmartCleanIsKind(sibling, @"AWEDPlayerViewController_Merge")
            && [session.workID isEqual:DKSmartCleanWorkIDForModel(DKFilterObject(sibling, @selector(model)))]) {
            player = sibling;
            break;
        }
    }
    if (!player) {
        player = DKFilterObject(page, NSSelectorFromString(@"videoDelegate"));
        if (![session.workID isEqual:DKSmartCleanWorkIDForModel(DKFilterObject(player, @selector(model)))]) return nil;
    }
    return [player respondsToSelector:@selector(isPlaying)] ? player : nil;
}

static id DKSmartCleanLeafForPlayer(id player) {
    SEL selector = NSSelectorFromString(@"playerViewController");
    return [player respondsToSelector:selector] ? DKFilterObject(player, selector) : player;
}

static BOOL DKSmartCleanPlayerIsReadyAndPlaying(DKSmartCleanPageSession *session) {
    id player = session.boundPlayer;
    id video = session.boundVideo;
    if (!player || !video || !DKFilterBool(player, @selector(isPlaying))
        || DKFilterBool(player, NSSelectorFromString(@"isPlayerInStall"))
        || DKFilterBool(player, NSSelectorFromString(@"isPausedByUserClick"))
        || DKFilterBool(video, NSSelectorFromString(@"isPausedVideoByHand"))
        || (video != player && DKFilterBool(video, NSSelectorFromString(@"isPlayerInStall")))) return NO;
    SEL ready = NSSelectorFromString(@"isReadyForDisplay");
    return [video respondsToSelector:ready] ? DKFilterBool(video, ready) : session.observedFirstFrame;
}

// Binding changes independently of the work ID (e.g. replacement video VC).
// A merged player's last frame or remaining idle interval belongs to the old leaf.
static void DKSmartCleanSyncBinding(DKSmartCleanPageSession *session) {
    id player = DKSmartCleanPlayerForSession(session);
    id video = DKSmartCleanLeafForPlayer(player);
    if (session.boundPlayer == player && session.boundVideo == video) return;
    DKSmartCleanResetIdle(session);
    session.boundPlayer = player;
    session.boundVideo = video;
    session.observedFirstFrame = NO;
    session.playing = DKSmartCleanPlayerIsReadyAndPlaying(session);
}

static DKSmartCleanScene DKSmartCleanClassifyPlayback(UIViewController *page, BOOL requireCurrent, NSString **reasonOut) {
    UIView *root = page.viewIfLoaded;
    if (!DKSmartCleanUsableWindow(root.window)) {
        if (reasonOut) *reasonOut = @"播放页未挂载到正常窗口";
        return DKSmartCleanSceneUnknown;
    }
    if (!DKSmartCleanControllerSelected(page)) {
        if (reasonOut) *reasonOut = @"播放页不在当前选中导航/标签栈顶";
        return DKSmartCleanSceneUnknown;
    }
    if (requireCurrent && !DKSmartCleanIsCurrentPage(page)) {
        if (reasonOut) *reasonOut = @"播放页当前未在展示中";
        return DKSmartCleanSceneUnknown;
    }

    id model = DKFilterObject(page, @selector(model));
    if (DKSmartCleanAncestor(page, @"AWEAwemeDetailTableViewController")) {
        BOOL photo = DKSmartCleanIsPhoto(page, model);
        if (reasonOut) *reasonOut = photo ? @"作品详情容器 + 图文模型" : @"作品详情容器";
        return photo ? DKSmartCleanScenePhoto : DKSmartCleanSceneDetail;
    }
    UITableView *table = (id)DKFeedTableForView(root);
    BOOL waitingForMount = NO;
    if (!table || !DKVideoFeedTableIsSelectedRoot(table, &waitingForMount)) {
        if (reasonOut) *reasonOut = waitingForMount ? @"根视频表尚未完成挂载" : @"非当前选中根视频表";
        return DKSmartCleanSceneUnknown;
    }
    BOOL photo = DKSmartCleanIsPhoto(page, model);
    if (photo && requireCurrent) {
        if (reasonOut) *reasonOut = @"当前根表 + 图文模型";
        return DKSmartCleanScenePhoto;
    }
    if (DKSmartCleanAncestor(page, @"AFDFamiliarViewController")) {
        if (reasonOut) *reasonOut = @"朋友页容器";
        return photo ? DKSmartCleanScenePhoto : DKSmartCleanSceneFriends;
    }

    // 严格区分「来源证据缺失」与「明确来源冲突」，既不把未确认页误判为首页，也不忽略真实冲突。
    UIViewController *owner = DKSmartCleanAncestor(DKSmartCleanOwningController(table), @"AWEFeedTableViewController");
    if (!owner && DKSmartCleanIsKind(table.delegate, @"AWEFeedTableViewController")
        && [(AWEFeedTableViewController *)table.delegate tableView] == table) owner = (id)table.delegate;
    id data = DKFilterObject(owner, @selector(dataController));
    DKFilterSource binding = data ? DKFilterControllerSource(data) : DKFilterSourceUnknown;
    NSString *boundRefer = binding == DKFilterSourceOther ? DKFilterControllerReferString(data) : nil;
    BOOL boundFollowing = [boundRefer isEqualToString:@"homepage_follow"];
    if ((binding == DKFilterSourceOther && !boundFollowing) || binding == DKFilterSourceConflict) {
        if (reasonOut) *reasonOut = (binding == DKFilterSourceConflict)
            ? @"数据源来源冲突（已按未知保留）"
            : @"数据源属于非首页推荐流（保留原设置）";
        return DKSmartCleanSceneUnknown;
    }

    BOOL recommended = (binding == DKFilterSourceRecommended);
    NSString *ownerRefer = nil;
    id rawOwner = DKFilterObject(owner, @selector(referString));
    if (![rawOwner isKindOfClass:NSString.class] || ![(NSString *)rawOwner length]) {
        rawOwner = DKFilterObject(owner, @selector(currentReferString));
    }
    if (![rawOwner isKindOfClass:NSString.class] || ![(NSString *)rawOwner length]) {
        rawOwner = DKFilterObject(owner, @selector(realReferString));
    }
    if ([rawOwner isKindOfClass:NSString.class] && [(NSString *)rawOwner length]) ownerRefer = rawOwner;
    id rawModel = DKFilterObject(model, @selector(referString));
    NSString *modelRefer = ([rawModel isKindOfClass:NSString.class] && [(NSString *)rawModel length]) ? rawModel : nil;

    if (boundFollowing || [ownerRefer isEqualToString:@"homepage_follow"] || [modelRefer isEqualToString:@"homepage_follow"]) {
        if (recommended || (ownerRefer && ![ownerRefer isEqualToString:@"homepage_follow"])
            || (modelRefer && ![modelRefer isEqualToString:@"homepage_follow"])) {
            if (reasonOut) *reasonOut = @"关注和其他页面的来源冲突";
            return DKSmartCleanSceneUnknown;
        }
        if (reasonOut) *reasonOut = @"当前根表及关注流来源已确认";
        if (photo) return DKSmartCleanScenePhoto;
        return DKFilterIsLive(model) ? DKSmartCleanSceneLivePreview : DKSmartCleanSceneFollowing;
    }

    NSArray<NSString *> *knownOtherSources = @[
        @"homepage_familiar", @"general_search", @"search_result",
        @"personal_homepage", @"others_homepage", @"homepage_mall", @"homepage_nearby",
    ];
    for (NSString *src in (ownerRefer ? (modelRefer ? @[ownerRefer, modelRefer] : @[ownerRefer])
                                      : (modelRefer ? @[modelRefer] : @[]))) {
        if ([src isEqualToString:@"homepage_hot"]) {
            recommended = YES;
        } else if ([knownOtherSources containsObject:src] || !recommended) {
            if (reasonOut) *reasonOut = [NSString stringWithFormat:@"来源标记为 %@（非首页推荐，保留原设置）", src];
            return DKSmartCleanSceneUnknown;
        }
    }

    if (recommended) {
        BOOL live = DKFilterIsLive(model);
        if (reasonOut) *reasonOut = live ? @"首页推荐根表 + 直播预览模型" : @"首页推荐根表 + 正向来源确认";
        if (photo) return DKSmartCleanScenePhoto;
        return live ? DKSmartCleanSceneLivePreview : DKSmartCleanSceneHome;
    }
    if (reasonOut) *reasonOut = @"缺少正向来源证据（保守保留原设置）";
    return DKSmartCleanSceneUnknown;
}

static DKSmartCleanScene DKSmartCleanSceneForPlayback(UIViewController *page) {
    return DKSmartCleanClassifyPlayback(page, YES, NULL);
}

// No context survives the synchronous layout that established it. A nested
// layout gets its own context; UIKit's native layout runs between our passes.
typedef struct DKCleanLayoutPass {
    __unsafe_unretained UIView *root;
    __unsafe_unretained UIWindow *window;
    BOOL hasScene;
    DKSmartCleanScene scene;
    BOOL hasCellScene;
    DKSmartCleanScene cellScene;
    BOOL hasCurrentScene;
    DKSmartCleanScene currentScene;
    struct DKCleanLayoutPass *parent;
} DKCleanLayoutPass;

static DKCleanLayoutPass *gLayoutPass; // main thread

void DKSmartCleanPerformLayoutPass(UIView *root, dispatch_block_t apply) {
    if (!NSThread.isMainThread || !root.window || !DKSmartCleanEnabled()) {
        apply();
        return;
    }
    DKCleanLayoutPass pass = {.root = root, .window = root.window, .parent = gLayoutPass};
    gLayoutPass = &pass;
    @try { apply(); }
    @finally { gLayoutPass = pass.parent; }
}

static void DKCleanInvalidateLayoutPasses(void) {
    for (DKCleanLayoutPass *pass = gLayoutPass; pass; pass = pass->parent)
        pass->hasScene = pass->hasCellScene = pass->hasCurrentScene = NO;
}

static BOOL DKCleanPassOwnsView(UIView *view) {
    if (!gLayoutPass || !view || view.window != gLayoutPass->window || gLayoutPass->root.window != view.window) return NO;
    // Stop at a child controller boundary rather than borrowing its parent's scene.
    for (UIResponder *node = view; node && ![node isKindOfClass:UIViewController.class]; node = node.nextResponder)
        if (node == gLayoutPass->root) return YES;
    return NO;
}

static DKSmartCleanScene DKSmartCleanUncachedSceneForView(UIView *view) {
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

static DKSmartCleanScene DKSmartCleanSceneForView(UIView *view) {
    if (!DKCleanPassOwnsView(view)) return DKSmartCleanUncachedSceneForView(view);
    if (!gLayoutPass->hasScene) {
        gLayoutPass->scene = DKSmartCleanUncachedSceneForView(gLayoutPass->root);
        gLayoutPass->hasScene = YES;
    }
    return gLayoutPass->scene;
}

#pragma mark - 刷新调度

void DKSmartCleanRegisterRefresh(NSString *owner, dispatch_block_t refresh) {
    if (!owner.length || !refresh) return;
    if (!gSmartCleanRefreshers) gSmartCleanRefreshers = [NSMutableDictionary dictionary];
    gSmartCleanRefreshers[owner] = [refresh copy];
}

static void DKClearButtonRefreshInWindow(UIWindow *window);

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
        BOOL animate = gSmartCleanAnimateTransition;
        gSmartCleanAnimateTransition = NO;
        dispatch_block_t apply = ^{
            for (NSString *key in owners) {
                dispatch_block_t refresh = gSmartCleanRefreshers[key];
                if (refresh) refresh();
            }
        };
        if (animate) {
            [UIView animateWithDuration:0.20 delay:0
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                             animations:apply completion:nil];
        } else {
            apply();
        }
    });
}

#pragma mark - 每页状态协调与沉浸核心层调度

static BOOL DKSmartCleanPageHasActiveOverlay(DKSmartCleanPageSession *session) {
    UIViewController *page = session.page;
    UIWindow *window = page.viewIfLoaded.window ?: session.window;
    if (!window) return YES;
    if (session.overlayActive) return YES;
    if (DKSmartCleanCommentIsActiveInWindow(window)) return YES;
    if (!DKSmartCleanControllerUncovered(page)) return YES;
    if (DKFilterBool(page, @selector(isCommentVCShowing))
        || DKFilterBool(page, NSSelectorFromString(@"isCommentListShowing"))
        || DKFilterBool(page, NSSelectorFromString(@"sharePanelShowed"))
        || DKFilterBool(page, NSSelectorFromString(@"isLongPressPanelShowing"))) {
        return YES;
    }
    return NO;
}


@interface DKClearScreenButton : UIButton
@property (nonatomic, weak) UIViewController *page;
@property (nonatomic, weak) UIViewController *feedOwner;
@property (nonatomic, strong) NSHashTable<UIView *> *hiddenControls;
@property (nonatomic, strong) UIPanGestureRecognizer *drag;
@property (nonatomic) BOOL cleared;
@property (nonatomic, strong) NSHashTable<UIView *> *transparentProgress;
@property (nonatomic, strong) UIImageView *customIcon;
@property (nonatomic) NSUInteger options;
- (void)refreshLabel;
- (void)placeAtSavedPosition;
- (void)applyToPage:(UIViewController *)page;
@end

static char kDKClearButtonKey;
static BOOL gDKClearRestoring = NO;
static NSString *const kDKClearPositionX = @"DYKillerClearScreenPositionX";
static NSString *const kDKClearPositionY = @"DYKillerClearScreenPositionY";
static NSString *const kDKClearUnlocked = @"DYKillerClearScreenPositionUnlocked";

static UIViewController *DKClearOwner(UIViewController *page) {
    return DKSmartCleanAncestor(page, @"AWEAwemeDetailTableViewController")
        ?: DKSmartCleanAncestor(page, @"AWEFeedTableViewController");
}

static UIViewController *DKClearFeedOwnerForView(UIView *view) {
    if (!view) return nil;
    UIViewController *owner = DKClearOwner(DKSmartCleanOwningController(view));
    if (owner) return owner;
    UITableView *table = (UITableView *)DKFeedTableForView(view);
    if (table) {
        owner = DKClearOwner(DKSmartCleanOwningController(table));
        if (!owner && DKSmartCleanIsKind(table.delegate, @"AWEFeedTableViewController")) {
            owner = (UIViewController *)table.delegate;
        }
    }
    if (!owner) {
        for (UIView *node = view; node; node = node.superview) {
            if ([node isKindOfClass:UITableViewCell.class]) {
                id parentVC = DKFilterObject(node, NSSelectorFromString(@"parentVC"));
                if (DKSmartCleanIsKind(parentVC, @"AWEFeedTableViewController")) return parentVC;
                break;
            }
        }
    }
    return owner;
}

static UIViewController *DKClearButtonPage(UIWindow *window) {
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
    UIViewController *page = context.playback;
    // 作品详情和推荐流可以同时留在同一个窗口，不能用后台推荐页的 live cell 覆盖主页作品。
    UIViewController *detail = DKSmartCleanAncestor(page, @"AWEAwemeDetailTableViewController");
    if (detail) {
        DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, NO);
        if (page.viewIfLoaded.window != window || !DKSmartCleanControllerUncovered(page)
            || !DKSmartCleanControllerSelected(page) || DKSmartCleanCommentIsActiveInWindow(window)
            || (session && DKSmartCleanPageHasActiveOverlay(session))) return nil;
        NSString *refer = DKFilterObject(detail, @selector(referString));
        if ([refer isEqual:@"personal_homepage"] || DKSmartCleanIsKind(detail, @"AWEAwemeIMDetailTableViewController")) return nil;
        DKSmartFeedScene scene = DKFeedPagingSceneForController(page, DKFilterObject(page, @selector(model)));
        if (scene == DKSmartFeedSceneProfile || [refer isEqual:@"others_homepage"] || [refer isEqual:@"user_homepage"]) return page;
        if (scene != DKSmartFeedSceneDetail) return nil;
        NSArray *stack = detail.navigationController.viewControllers;
        UIViewController *source = stack.count > 1 ? stack[stack.count - 2] : nil;
        return (DKSmartCleanIsKind(source, @"AWEUserHomeViewControllerV2") ||
                DKSmartCleanIsKind(source, @"AWEProfileBaseContainerViewController")) ? page : nil;
    }
    if (!page && context.feedOwner) {
        id current = DKFilterObject(context.feedOwner, NSSelectorFromString(@"currentInteractionController"));
        if ([current isKindOfClass:UIViewController.class]) page = (UIViewController *)current;
    }
    // The feed's live preview has no AWEPlayInteractionViewController.
    // Only accept the actual displayed feed cell, never a live room or preload.
    UITableViewCell *cell = DKFilterObject(context.feedOwner, NSSelectorFromString(@"didDisplayFeedCell"));
    if (!DKSmartCleanVisible(cell)) {
        UITableView *table = DKFilterObject(context.feedOwner, @selector(tableView));
        CGPoint center = CGPointMake(CGRectGetMidX(table.bounds), CGRectGetMidY(table.bounds));
        cell = nil;
        CGFloat bestArea = 0.0;
        for (UITableViewCell *candidate in table.visibleCells) {
            if (!DKSmartCleanVisible(candidate)) continue;
            if (CGRectContainsPoint(candidate.frame, center)) {
                cell = candidate;
                break;
            }
            CGRect overlap = CGRectIntersection(candidate.frame, table.bounds);
            CGFloat area = CGRectIsNull(overlap) ? 0.0 : CGRectGetWidth(overlap) * CGRectGetHeight(overlap);
            if (area > bestArea) {
                bestArea = area;
                cell = candidate;
            }
        }
    }
    if (DKSmartCleanIsKind(cell, @"AWEFeedLiveStreamTableViewCell")) {
        UIViewController *live = DKFilterObject(cell, NSSelectorFromString(@"currentController"))
            ?: DKFilterObject(cell, @selector(viewController));
        if (DKSmartCleanIsKind(live, @"AWELiveNewPreStreamViewController")) page = live;
    } else if (!page && DKSmartCleanIsKind(cell, @"AWEFeedViewCell")) {
        page = DKFilterObject(cell, @selector(viewController));
    }
    UIWindow *pageWindow = page.viewIfLoaded.window ?: (DKSmartCleanIsKind(cell, @"AWEFeedLiveStreamTableViewCell") ? cell.window : nil);
    if (!page || pageWindow != window || DKSmartCleanCommentIsActiveInWindow(window)
        || !DKSmartCleanControllerUncovered(page) || !DKSmartCleanControllerSelected(page)) return nil;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, NO);
    if (session && DKSmartCleanPageHasActiveOverlay(session)) return nil;
    if (DKSmartCleanAncestor(page, @"AWEFeedTableViewController")) return page;
    if (DKSmartCleanIsKind(page, @"AWELiveNewPreStreamViewController")
        && DKSmartCleanIsKind(context.feedOwner, @"AWEFeedTableViewController")
        && DKSmartCleanVisible(context.feedOwner.viewIfLoaded)) return page;
    return nil;
}

typedef NS_OPTIONS(NSUInteger, DKClearOption) {
    DKClearRemoveProgress = 1 << 0,
    DKClearHideProgress = 1 << 1,
    DKClearHideSlider = 1 << 2,
    DKClearHideChapter = 1 << 3,
    DKClearHideDanmaku = 1 << 4,
    DKClearHideBottom = 1 << 5,
    DKClearHideSpeed = 1 << 6,
};

static NSUInteger DKClearOptions(void) {
    return (DKPrefBool(DKKeyPlaybackClearRemoveProgress) ? DKClearRemoveProgress : 0)
        | (DKPrefBool(DKKeyPlaybackClearHideProgress) ? DKClearHideProgress : 0)
        | (DKPrefBool(DKKeyPlaybackClearHideSlider) ? DKClearHideSlider : 0)
        | (DKPrefBool(DKKeyPlaybackClearHideChapter) ? DKClearHideChapter : 0)
        | (DKPrefBool(DKKeyPlaybackClearHideDanmaku) ? DKClearHideDanmaku : 0)
        | (DKPrefBool(DKKeyPlaybackClearHideBottom) ? DKClearHideBottom : 0)
        | (DKPrefBool(DKKeyPlaybackClearHideSpeed) ? DKClearHideSpeed : 0);
}

static NSUInteger DKClearOptionForView(UIView *view) {
    static NSDictionary<NSString *, NSNumber *> *kinds;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        kinds = @{
            @"AWEDPlayerProgressContainerView": @(DKClearRemoveProgress),
            @"AWEPlayInteractionProgressContainerView": @(DKClearRemoveProgress),
            @"AWEFeedProgressSlider": @(DKClearRemoveProgress),
            @"AWEStoryProgressContainerView": @(DKClearHideSlider),
            @"AWEStoryProgressSlideView": @(DKClearHideSlider),
            @"AWEDemaciaChapterProgressSlider": @(DKClearHideChapter),
            @"AWEDanmakuContainerView": @(DKClearHideDanmaku),
            @"AWEVideoPlayDanmakuContainerView": @(DKClearHideDanmaku),
            @"AFDFastSpeedView": @(DKClearHideSpeed),
            @"FloatingSpeedButton": @(DKClearHideSpeed),
            @"AWECommentInputBackgroundView": @(DKClearHideBottom),
        };
    });
    for (Class cls = object_getClass(view); cls && cls != UIView.class; cls = class_getSuperclass(cls)) {
        NSNumber *kind = kinds[NSStringFromClass(cls)];
        if (kind) return kind.unsignedIntegerValue;
    }
    return 0;
}

static BOOL DKClearScreenIsControl(UIView *view) {
    static NSSet<NSString *> *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = [NSSet setWithArray:@[
            @"AWEElementStackView", @"AWEBaseElementView", @"AWEPlayInteractionDescriptionLabel",
            @"AWEPlayInteractionFollowPromptView", @"AWEPlayInteractionUserProfileContainerView",
            @"AWEPlayInteractionMusicView", @"AWEPlayInteractionSearchAnchorView",
            @"AWEFeedAnchorContainerView", @"AWEFeedStickerContainerView", @"AWEFeedVideoButtonContainerView",
            @"AWEAwemePlayVideoPauseIcon", @"AWELandscapeFeedEntryView", @"AWEPlayDanmakuInputContainView",
            @"AWELivePrestreamGuideView", @"AWELiveFeedLabelTagView", @"AWELivingTagView",
        ]];
    });
    for (Class cls = object_getClass(view); cls && cls != UIView.class; cls = class_getSuperclass(cls)) {
        if ([names containsObject:NSStringFromClass(cls)]) return YES;
    }
    return NO;
}

static void DKClearScreenHide(UIView *view, NSHashTable<UIView *> *hiddenControls) {
    if (!view || view.hidden) return;
    [hiddenControls addObject:view];
    view.hidden = YES;
}

// 只改变显示层透明度，不动 hidden、alpha、frame 和手势，原进度条保留命中。
static NSString *const kDKClearProgressOpacity = @"DYe.quickClear.progress";

static void DKClearScreenHidePlaybackControls(UIView *root, DKClearScreenButton *button) {
    for (UIView *view in root.subviews) {
        if (DKSmartCleanIsKind(view, @"AWECommentInputViewSwiftImpl.CommentInputContainerView")) continue;
        NSUInteger option = DKClearOptionForView(view);
        if (option) {
            if (button.options & option) {
                DKClearScreenHide(view, button.hiddenControls);
            } else if (option == DKClearRemoveProgress) {
                if (button.options & DKClearHideProgress) {
                    if (![view.layer animationForKey:kDKClearProgressOpacity]) {
                        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
                        fade.additive = YES;
                        fade.fromValue = fade.toValue = @(-1);
                        fade.duration = 0;
                        fade.fillMode = kCAFillModeForwards;
                        fade.removedOnCompletion = NO;
                        [view.layer addAnimation:fade forKey:kDKClearProgressOpacity];
                    }
                    [button.transparentProgress addObject:view];
                } else if (button.options & DKClearHideChapter) {
                    DKClearScreenHidePlaybackControls(view, button);
                }
            }
            continue;
        }
        if (DKClearScreenIsControl(view)) DKClearScreenHide(view, button.hiddenControls);
        else DKClearScreenHidePlaybackControls(view, button);
    }
}

// 详情页底部输入框和导航栏可挂在表外。保留输入框时不穿透它去隐藏图片、@、表情。
static void DKClearDetailBars(UIViewController *owner, DKClearScreenButton *button) {
    if (!DKSmartCleanIsKind(owner, @"AWEAwemeDetailTableViewController")) return;
    id coordinator = DKFilterObject(owner, @selector(bottomBarCoordinator));
    UIView *bar = DKFilterObject(DKFilterObject(coordinator, @selector(activeBottomBarController)), @selector(bottomBarView));
    if (button.options & DKClearHideBottom) {
        DKClearScreenHide(bar, button.hiddenControls);
        DKClearScreenHide(DKFilterObject(coordinator, @selector(bottomBarBackgroundView)), button.hiddenControls);
    }
    for (UIView *view in owner.viewIfLoaded.subviews) {
        if ([view isKindOfClass:UIScrollView.class] || view == bar || [bar isDescendantOfView:view]) continue;
        if (DKSmartCleanIsKind(view, @"AWECommentInputBackgroundView")) {
            if (button.options & DKClearHideBottom) DKClearScreenHide(view, button.hiddenControls);
            continue;
        }
        if (CGRectGetMaxY(view.frame) > owner.viewIfLoaded.safeAreaInsets.top + 108) continue;
        if (DKClearScreenIsControl(view)) DKClearScreenHide(view, button.hiddenControls);
        else DKClearScreenHidePlaybackControls(view, button);
    }
}

static void DKClearRestoreControls(DKClearScreenButton *button, UIView *root) {
    BOOL prev = gDKClearRestoring;
    gDKClearRestoring = YES;
    @try {
        for (UIView *view in button.transparentProgress.allObjects) {
            if (root && ![view isDescendantOfView:root]) continue;
            [view.layer removeAnimationForKey:kDKClearProgressOpacity];
            [button.transparentProgress removeObject:view];
        }
        for (UIView *view in button.hiddenControls.allObjects) {
            if (root && ![view isDescendantOfView:root]) continue;
            [button.hiddenControls removeObject:view];
            view.hidden = NO;
        }
    } @finally {
        gDKClearRestoring = prev;
    }
}

static CGRect DKClearScreenPositionBounds(UIWindow *window) {
    DKClearScreenButton *button = objc_getAssociatedObject(window, &kDKClearButtonKey);
    CGFloat inset = MAX(22, CGRectGetWidth(button.bounds) / 2);
    return CGRectInset(UIEdgeInsetsInsetRect(window.bounds, window.safeAreaInsets), inset, inset);
}

BOOL DKSmartCleanIsQuickClearActiveForPage(UIViewController *page) {
    if (!page || !NSThread.isMainThread) return NO;
    UIWindow *window = page.viewIfLoaded.window;
    DKClearScreenButton *button = objc_getAssociatedObject(window, &kDKClearButtonKey);
    return button.cleared && button.page == page;
}

@implementation DKClearScreenButton

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat inset = MIN(0, (CGRectGetWidth(self.bounds) - 44) / 2);
    return CGRectContainsPoint(CGRectInset(self.bounds, inset, inset), point);
}

- (void)refreshLabel {
    CGFloat size = [NSUserDefaults.standardUserDefaults integerForKey:DKKeyPlaybackClearButtonSize];
    size = size > 0 ? MIN(60, MAX(20, size)) : 40;
    self.bounds = CGRectMake(0, 0, size, size);
    self.titleLabel.font = [UIFont systemFontOfSize:MAX(10, size * 0.28) weight:UIFontWeightMedium];
    BOOL invisible = self.cleared && DKPrefBool(DKKeyPlaybackClearHideButton);
    NSInteger style = [NSUserDefaults.standardUserDefaults integerForKey:DKKeyPlaybackClearButtonIcon];
    NSArray<NSArray<NSString *> *> *icons = @[@[@"eye.slash", @"eye"], @[@"rectangle.dashed", @"rectangle"]];
    NSString *title = self.cleared ? @"显示" : @"隐藏";
    NSString *symbol = style >= 1 && style <= (NSInteger)icons.count ? icons[style - 1][self.cleared] : nil;
    UIImage *image = symbol ? [UIImage systemImageNamed:symbol
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size * 0.46 weight:UIImageSymbolWeightMedium]] : nil;
    UIImage *custom = style == 3 && !invisible ? DKQuickClearCustomIcon(^{
        for (UIWindow *window in gSmartCleanWindows.keyEnumerator.allObjects) {
            DKClearScreenButton *active = objc_getAssociatedObject(window, &kDKClearButtonKey);
            [active refreshLabel];
        }
    }) : nil;
    if (custom && !self.customIcon) {
        self.customIcon = [[UIImageView alloc] initWithFrame:self.bounds];
        self.customIcon.contentMode = UIViewContentModeScaleAspectFit;
        self.customIcon.userInteractionEnabled = NO;
        [self addSubview:self.customIcon];
    }
    self.customIcon.frame = self.bounds;
    self.customIcon.image = custom;
    [self setImage:invisible ? nil : image forState:UIControlStateNormal];
    [self setTitle:(image || custom || invisible) ? nil : title forState:UIControlStateNormal];
    self.titleLabel.adjustsFontSizeToFitWidth = YES;
    self.accessibilityLabel = self.cleared ? @"显示播放控件" : @"隐藏播放控件";
    self.accessibilityHint = invisible ? @"轻点原位置恢复播放控件" : (self.drag.enabled ? @"长按锁定位置，可直接拖动" : @"长按解锁位置");
}

- (void)placeAtSavedPosition {
    CGRect area = DKClearScreenPositionBounds(self.window);
    if (CGRectIsEmpty(area)) return;
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    NSNumber *x = [prefs objectForKey:kDKClearPositionX];
    NSNumber *y = [prefs objectForKey:kDKClearPositionY];
    CGPoint position = CGPointMake(CGRectGetMinX(area) + CGRectGetWidth(area) * (x ? x.doubleValue : 1.0),
                                   y ? CGRectGetMinY(area) + CGRectGetHeight(area) * y.doubleValue : CGRectGetMaxY(area) - 24.0);
    if (!CGPointEqualToPoint(self.center, position)) self.center = position;
}

- (void)applyToPage:(UIViewController *)page {
    NSUInteger options = DKClearOptions();
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:self.window];
    UIViewController *owner = DKClearOwner(page)
        ?: (page && DKSmartCleanIsKind(context.feedOwner, @"AWEFeedTableViewController") ? context.feedOwner : nil);
    if (!self.cleared || !page || options != self.options || self.feedOwner != owner) {
        DKClearRestoreControls(self, nil);
    }
    if (self.feedOwner != owner && (DKSmartCleanIsKind(self.feedOwner, @"AWEAwemeDetailTableViewController")
        || DKSmartCleanIsKind(owner, @"AWEAwemeDetailTableViewController"))) self.cleared = NO;
    self.options = options;
    self.page = page;
    self.feedOwner = owner;
    if (!self.cleared || !page) return;

    // Both cells can be visible during a pan (including a cancelled pan).
    // Restore the departing one only after it leaves the viewport.
    UITableView *table = DKFilterObject(owner, @selector(tableView));
    NSArray<UITableViewCell *> *cells = table.visibleCells;
    for (UITableViewCell *visible in cells) {
        DKClearScreenHidePlaybackControls(visible.contentView, self);
    }
    if (!cells.count) DKClearScreenHidePlaybackControls(page.viewIfLoaded, self);
    DKClearDetailBars(owner, self);
    if (options & DKClearHideSpeed) {
        for (UIView *overlay in self.window.subviews) {
            if (DKClearOptionForView(overlay) == DKClearHideSpeed) DKClearScreenHide(overlay, self.hiddenControls);
        }
    }
    AWEFeedContainerViewController *feed = (id)(DKSmartCleanAncestor(page, @"AWEFeedContainerViewController")
        ?: DKSmartCleanAncestor(owner, @"AWEFeedContainerViewController"));
    if (feed.topBarContainer.window == self.window) DKClearScreenHide(feed.topBarContainer, self.hiddenControls);
}

- (void)toggleClearScreen {
    UIViewController *page = DKClearButtonPage(self.window);
    if (!self.cleared && !page) return;
    self.cleared = !self.cleared;
    [self applyToPage:page];
    [self refreshLabel];
    DKSmartCleanScheduleRefresh(@"feed.immersive-chrome");
    DKDebugInspectorUpdateWrench();
}

- (void)togglePositionLock:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    self.drag.enabled = !self.drag.enabled;
    [NSUserDefaults.standardUserDefaults setBool:self.drag.enabled forKey:kDKClearUnlocked];
    [self refreshLabel];
    NSString *message = self.drag.enabled ? @"清屏按钮位置已解锁" : @"清屏按钮位置已锁定";
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, message);
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
}

- (void)dragButton:(UIPanGestureRecognizer *)gesture {
    UIWindow *window = self.window;
    CGRect area = DKClearScreenPositionBounds(window);
    if (CGRectIsEmpty(area)) return;
    CGPoint delta = [gesture translationInView:window];
    CGPoint center = self.center;
    center.x = MIN(CGRectGetMaxX(area), MAX(CGRectGetMinX(area), center.x + delta.x));
    center.y = MIN(CGRectGetMaxY(area), MAX(CGRectGetMinY(area), center.y + delta.y));
    self.center = center;
    [gesture setTranslation:CGPointZero inView:window];
    if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled) {
        NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
        [prefs setDouble:(center.x - CGRectGetMinX(area)) / CGRectGetWidth(area) forKey:kDKClearPositionX];
        [prefs setDouble:(center.y - CGRectGetMinY(area)) / CGRectGetHeight(area) forKey:kDKClearPositionY];
    }
}

@end

static BOOL DKClearWindowHasModalOverlayView(UIWindow *window) {
    if (![window isKindOfClass:UIWindow.class]) return NO;
    static NSArray<NSString *> *overlayClasses;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        overlayClasses = @[
            @"DUXContentSheet",
            @"AWEVideoLongPressPanelViewController",
            @"AWEModernLongPressPanelTableViewController",
            @"AWELongPressPanelTableViewController",
            @"AWESharePanelContainerViewController",
            @"DKInstagramMoreSheetView",
        ];
    });
    for (UIView *sub in window.subviews) {
        if (sub.hidden || sub.alpha <= 0.01) continue;
        UIViewController *vc = DKSmartCleanOwningController(sub);
        for (NSString *name in overlayClasses) {
            Class cls = NSClassFromString(name);
            if (!cls) continue;
            if ([sub isKindOfClass:cls] || [vc isKindOfClass:cls]) return YES;
        }
    }
    return NO;
}

static BOOL DKClearFeedHasTransientOverlay(UIWindow *window, UIViewController *owner, UIViewController *page) {
    if (![window isKindOfClass:UIWindow.class] || ![owner isKindOfClass:UIViewController.class]) return NO;
    if (!DKSmartCleanControllerSelected(owner)) return NO;
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
    DKSmartCleanPageSession *session = page ? DKSmartCleanSessionForPage(page, NO) : nil;
    if (context.comment
        || DKSmartCleanCommentIsActiveInWindow(window)
        || DKFilterBool(page, @selector(isCommentVCShowing))
        || DKFilterBool(page, NSSelectorFromString(@"isCommentListShowing"))
        || DKFilterBool(page, NSSelectorFromString(@"sharePanelShowed"))
        || DKFilterBool(page, NSSelectorFromString(@"isLongPressPanelShowing"))
        || session.overlayActive) {
        return owner.viewIfLoaded.window == window || !DKSmartCleanControllerUncovered(owner);
    }
    if (!DKSmartCleanControllerUncovered(owner)
        || (page && !DKSmartCleanControllerUncovered(page))) {
        return YES;
    }
    UIViewController *rootPresented = window.rootViewController.presentedViewController;
    if (rootPresented && !rootPresented.isBeingDismissed) return YES;
    if (owner.viewIfLoaded.window == window && DKClearWindowHasModalOverlayView(window)) return YES;
    return NO;
}

static void DKClearButtonRefreshInWindow(UIWindow *window) {
    if (!window) return;
    DKClearScreenButton *button = objc_getAssociatedObject(window, &kDKClearButtonKey);
    if (!DKPrefBool(DKKeyPlaybackClearButton)) {
        if (!button) return;
        [button applyToPage:nil];
        [button removeFromSuperview];
        objc_setAssociatedObject(window, &kDKClearButtonKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKSmartCleanScheduleRefresh(@"feed.immersive-chrome");
        DKDebugInspectorUpdateWrench();
        return;
    }

    UIViewController *page = DKClearButtonPage(window);
    if (!page && !button) return;
    if (!button) {
        button = [DKClearScreenButton buttonWithType:UIButtonTypeCustom];
        button.transparentProgress = [NSHashTable weakObjectsHashTable];
        button.hiddenControls = [NSHashTable weakObjectsHashTable];
        [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        [button setTitleShadowColor:UIColor.blackColor forState:UIControlStateNormal];
        button.titleLabel.shadowOffset = CGSizeMake(0.0, 0.5);
        button.tintColor = UIColor.whiteColor;
        [button addTarget:button action:@selector(toggleClearScreen) forControlEvents:UIControlEventTouchUpInside];
        [button addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:button action:@selector(togglePositionLock:)]];
        button.drag = [[UIPanGestureRecognizer alloc] initWithTarget:button action:@selector(dragButton:)];
        button.drag.enabled = [NSUserDefaults.standardUserDefaults boolForKey:kDKClearUnlocked];
        [button addGestureRecognizer:button.drag];
        [window addSubview:button];
        objc_setAssociatedObject(window, &kDKClearButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Comments, long-press menus, share sheets, and transient modals temporarily
    // cover the player. Keep the cleared controls and cleared state owned until
    // the same feed is uncovered — only an explicit clear-button tap or real feed
    // exit should restore controls.
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
    UIViewController *activeOwner = button.feedOwner ?: DKClearOwner(button.page);
    if (!page && button.cleared && activeOwner && (!context.feedOwner || activeOwner == context.feedOwner
        || DKSmartCleanIsKind(activeOwner, @"AWEAwemeDetailTableViewController"))) {
        if (DKClearFeedHasTransientOverlay(window, activeOwner, button.page)) {
            button.hidden = YES;
            return;
        }
        // Cell handover (e.g. normal video -> live preview) can clear context.playback
        // for one tick before the incoming cell settles. Never restore controls mid-feed.
        if (!context.playback && DKSmartCleanVisible(activeOwner.viewIfLoaded)
            && DKSmartCleanControllerSelected(activeOwner)
            && DKSmartCleanControllerUncovered(activeOwner)
            && !DKSmartCleanCommentIsActiveInWindow(window)) {
            UITableView *table = DKFilterObject(activeOwner, @selector(tableView));
            for (UITableViewCell *visible in table.visibleCells) {
                DKClearScreenHidePlaybackControls(visible.contentView, button);
            }
            return;
        }
    }
    BOOL wasHidden = button.hidden;
    BOOL refreshChrome = button.cleared && (button.page != page || (wasHidden && page != nil));
    [button applyToPage:page];
    button.hidden = page == nil;
    if (page) {
        [window bringSubviewToFront:button];
        [button refreshLabel];
        if (button.drag.state != UIGestureRecognizerStateChanged) [button placeAtSavedPosition];
    }
    if (refreshChrome) {
        DKSmartCleanScheduleRefresh(@"feed.immersive-chrome");
        DKDebugInspectorUpdateWrench();
    }
}

BOOL DKSmartCleanQuickClearOwns(UIView *view) {
    if (gDKClearRestoring || !view) return NO;
    DKClearScreenButton *button = objc_getAssociatedObject(view.window, &kDKClearButtonKey);
    return button.cleared && [button.hiddenControls containsObject:view];
}

BOOL DKSmartCleanQuickClearShouldClaimControl(UIView *view) {
    if (gDKClearRestoring || !view || !NSThread.isMainThread) return NO;
    UIWindow *window = view.window;
    if (!window) return NO;
    DKClearScreenButton *button = objc_getAssociatedObject(window, &kDKClearButtonKey);
    if (!button || !button.cleared) return NO;
    if ([button.hiddenControls containsObject:view]) return YES;
    NSUInteger option = DKClearOptionForView(view);
    if (option && !(button.options & option)) return NO;
    if (option == DKClearHideSpeed && view.superview == window && button.page) {
        [button.hiddenControls addObject:view];
        return YES;
    }
    if (DKSmartCleanIsKind(view, @"AWEElementStackView") || DKSmartCleanIsKind(view, @"AWEBaseElementView")) {
        for (UIView *node = view.superview; node; node = node.superview) {
            if (DKSmartCleanIsKind(node, @"AWECommentInputBackgroundView") ||
                DKSmartCleanIsKind(node, @"AWECommentInputViewSwiftImpl.CommentInputContainerView")) return NO;
            if ([node isKindOfClass:UITableViewCell.class]) break;
        }
    }
    UIViewController *activeOwner = button.feedOwner ?: DKClearOwner(button.page);
    if (!activeOwner) return NO;
    UIViewController *owningVC = DKSmartCleanOwningController(view);
    if (DKSmartCleanAncestor(owningVC, @"AWECommentContainerViewController")) return NO;
    if (DKClearFeedOwnerForView(view) != activeOwner) return NO;
    [button.hiddenControls addObject:view];
    return YES;
}

BOOL DKSmartCleanQuickClearIsClearedForPage(UIViewController *page) {
    if (!page || !NSThread.isMainThread) return NO;
    UIViewController *owner = DKClearOwner(page) ?: DKClearFeedOwnerForView(page.viewIfLoaded);
    UIWindow *window = page.viewIfLoaded.window ?: owner.viewIfLoaded.window;
    DKClearScreenButton *button = objc_getAssociatedObject(window, &kDKClearButtonKey);
    if (!button || !button.cleared) return NO;
    UIViewController *activeOwner = button.feedOwner ?: DKClearOwner(button.page);
    return (button.page == page) || (owner && activeOwner && owner == activeOwner);
}

void DKSmartCleanQuickClearHideViewTree(UIView *root) {
    if (gDKClearRestoring || !root || !NSThread.isMainThread) return;
    UIViewController *viewOwner = DKClearFeedOwnerForView(root);
    UIWindow *window = root.window ?: viewOwner.viewIfLoaded.window;
    if (!window) return;
    DKClearScreenButton *button = objc_getAssociatedObject(window, &kDKClearButtonKey);
    if (!button || !button.cleared) return;
    UIViewController *activeOwner = button.feedOwner ?: DKClearOwner(button.page);
    if (!activeOwner || viewOwner != activeOwner) return;
    DKClearScreenHidePlaybackControls(root, button);
}

void DKSmartCleanQuickClearFeedDidDisappear(UIViewController *owner) {
    DKClearScreenButton *button = objc_getAssociatedObject(owner.viewIfLoaded.window, &kDKClearButtonKey);
    if (!button && !owner.viewIfLoaded.window) {
        for (UIWindow *window in gSmartCleanWindows) {
            DKClearScreenButton *candidate = objc_getAssociatedObject(window, &kDKClearButtonKey);
            if (candidate.feedOwner == owner) { button = candidate; break; }
        }
    }
    UIViewController *activeOwner = button.feedOwner ?: DKClearOwner(button.page);
    if (activeOwner != owner) return;
    UIWindow *window = button.window ?: owner.viewIfLoaded.window;
    if (button.cleared && DKClearFeedHasTransientOverlay(window, owner, button.page)) {
        button.hidden = YES;
        return;
    }
    [button applyToPage:nil];
    button.hidden = YES;
    DKSmartCleanScheduleRefresh(@"feed.immersive-chrome");
}

void DKSmartCleanQuickClearCell(UIViewController *owner, UITableViewCell *cell, BOOL displaying) {
    UIWindow *window = owner.viewIfLoaded.window;
    DKClearScreenButton *button = objc_getAssociatedObject(window, &kDKClearButtonKey);
    if (!button.cleared) return;
    if (!displaying) {
        DKClearRestoreControls(button, cell);
    } else if ((button.feedOwner ?: DKClearOwner(button.page)) == owner) {
        DKClearScreenHidePlaybackControls(cell.contentView, button);
    }
}

void DKSmartCleanQuickClearPageDidLayout(UIViewController *page) {
    UIWindow *window = page.viewIfLoaded.window;
    UIViewController *owner = nil;
    if (!window) {
        owner = DKClearOwner(page) ?: DKClearFeedOwnerForView(page.viewIfLoaded);
        window = owner.viewIfLoaded.window;
    }
    DKClearScreenButton *button = objc_getAssociatedObject(window, &kDKClearButtonKey);
    if (!button || (!button.page && !button.feedOwner)) return;
    if (button.page == page && button.drag.state != UIGestureRecognizerStateChanged) [button placeAtSavedPosition];
    if (!button.cleared) return;
    if (!owner) owner = DKClearOwner(page) ?: DKClearFeedOwnerForView(page.viewIfLoaded);
    UIViewController *activeOwner = button.feedOwner ?: DKClearOwner(button.page);
    if (!owner || owner != activeOwner) return;
    UIViewController *cell = DKSmartCleanAncestor(page, @"AWEFeedCellViewController");
    DKClearScreenHidePlaybackControls(cell.viewIfLoaded ?: page.viewIfLoaded, button);
    if (page == button.page) DKClearDetailBars(owner, button);
}

static char kDKSmartCleanFeedMoving;

static UIScrollView *DKSmartCleanTableForPage(UIViewController *page) {
    UIScrollView *table = (UIScrollView *)DKFeedTableForView(page.viewIfLoaded);
    if (!table) {
        UIViewController *detail = DKSmartCleanAncestor(page, @"AWEAwemeDetailTableViewController");
        table = DKFilterObject(detail, @selector(tableView));
    }
    return table;
}

static DKCleanPhase DKSmartCleanRequestedPhase(DKSmartCleanPageSession *session, BOOL verifyPlayer) {
    if (!DKSmartCleanEnabled()) return DKCleanNative;
    switch (DKSmartCleanCurrentMode()) {
        case DKSmartCleanModeNative: return DKCleanNative;
        case DKSmartCleanModeLight: return DKCleanLightweight;
        case DKSmartCleanModeCustom: return DKCleanCustom;
        case DKSmartCleanModeImmersive: break;
    }
    UIViewController *page = session.page;
    UIWindow *window = page.viewIfLoaded.window;
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
    if (!session.displaying || !session.workID.length || !DKSmartCleanUsableWindow(window)
        || context.playback != page || gSmartCleanAppInactive
        || UIApplication.sharedApplication.applicationState != UIApplicationStateActive
        || !DKSmartCleanIsCurrentPage(page)
        || !DKSmartCleanControllerSelected(page)) return DKCleanTransitioning;
    if (session.scene != DKSmartCleanSceneHome && session.scene != DKSmartCleanSceneFollowing && session.scene != DKSmartCleanSceneDetail
        && session.scene != DKSmartCleanSceneFriends) return DKCleanTemporarilyRevealed;
    if (!DKSmartCleanAutomaticEnabled() && DKSmartCleanManualScene() != session.scene)
        return DKCleanTemporarilyRevealed;
    UIScrollView *table = DKSmartCleanTableForPage(page);
    NSNumber *moving = objc_getAssociatedObject(table, &kDKSmartCleanFeedMoving);
    if (session.navigating || DKVideoSwitchSpeedIsAnimatingTable(table)
        || (moving ? moving.boolValue : (table.dragging || table.decelerating)))
        return DKCleanTransitioning;
    if (!session.playing || context.touching || session.progressSliding
        || DKFilterBool(page, @selector(isSlidingPorgressSlider))
        || DKSmartCleanPageHasActiveOverlay(session)
        || (verifyPlayer && !DKSmartCleanPlayerIsReadyAndPlaying(session)))
        return DKCleanTemporarilyRevealed;
    return DKCleanImmersive;
}

static void DKSmartCleanRefreshImmersiveOwners(void) {
    gSmartCleanAnimateTransition = YES;
    DKSmartCleanScheduleRefresh(@"feed.immersive-chrome");
    DKSmartCleanScheduleRefresh(@"feed.info");
    DKSmartCleanScheduleRefresh(@"feed.interaction");
    DKSmartCleanScheduleRefresh(@"feed.playback-stacks");
    DKSmartCleanScheduleRefresh(@"feed.top-bar");
    DKSmartCleanScheduleRefresh(@"feed.detail-navigation");
}

static void DKSmartCleanReconcileBoundSession(DKSmartCleanPageSession *session, BOOL verifyPlayer) {
    if (!session || !session.page) return;
    DKCleanPhase previous = session->immersion.phase;
    DKImmersionRequest(&session->immersion, DKSmartCleanRequestedPhase(session, verifyPlayer));
    if (!session->immersion.pending) {
        [session.immersiveTimer invalidate];
        session.immersiveTimer = nil;
        if (previous == DKCleanImmersive && session->immersion.phase != previous)
            DKSmartCleanRefreshImmersiveOwners();
        return;
    }
    if (session.immersiveTimer) return;
    uint64_t ticket = session->immersion.generation;
    NSUInteger config = DKSmartCleanConfigVersion();
    NSString *workID = [session.workID copy];
    __weak UIViewController *weakPage = session.page;
    __weak UIWindow *weakWindow = session.window;
    __weak id expectedPlayer = session.boundPlayer;
    __weak id expectedVideo = session.boundVideo;
    session.immersiveTimer = [NSTimer scheduledTimerWithTimeInterval:gDKSmartCleanImmersiveDelay
                                                             repeats:NO block:^(NSTimer *timer) {
        UIViewController *page = weakPage;
        DKSmartCleanPageSession *live = DKSmartCleanSessionForPage(page, NO);
        if (!live || live.immersiveTimer != timer || live->immersion.generation != ticket) return;
        live.immersiveTimer = nil;
        if (weakWindow != page.viewIfLoaded.window || config != DKSmartCleanConfigVersion()
            || ![workID isEqual:DKSmartCleanWorkIDForPage(page)] || ![workID isEqual:live.workID]) {
            DKSmartCleanResetIdle(live);
            return;
        }
        DKSmartCleanSyncBinding(live);
        if (!expectedPlayer || !expectedVideo || live.boundPlayer != expectedPlayer || live.boundVideo != expectedVideo
            || live->immersion.generation != ticket) {
            DKSmartCleanReconcileBoundSession(live, YES);
            return;
        }
        DKImmersionRequest(&live->immersion, DKSmartCleanRequestedPhase(live, YES));
        if (DKImmersionFinishIdle(&live->immersion, ticket)) DKSmartCleanRefreshImmersiveOwners();
    }];
}

static void DKSmartCleanReconcileSession(DKSmartCleanPageSession *session) {
    if (!session) return;
    DKSmartCleanSyncBinding(session);
    DKSmartCleanReconcileBoundSession(session, YES);
}

DKCleanPhase DKSmartCleanStateForPage(UIViewController *page) {
    if (!NSThread.isMainThread || !page) return DKCleanNative;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, NO);
    return session ? session->immersion.phase : DKCleanNative;
}

BOOL DKSmartCleanIsImmersiveCoreActiveForPage(UIViewController *page) {
    if (!page || !NSThread.isMainThread) return NO;
    return DKSmartCleanStateForPage(page) == DKCleanImmersive
        && [gSmartCleanWindows objectForKey:page.viewIfLoaded.window].playback == page;
}

BOOL DKSmartCleanIsImmersiveCoreActiveForView(UIView *view) {
    if (!NSThread.isMainThread || !view.window) return NO;
    // 只有窗口的当前播放页可能进入沉浸状态。普通布局不必逐行追溯响应链。
    UIViewController *active = [gSmartCleanWindows objectForKey:view.window].playback;
    if (!DKSmartCleanIsImmersiveCoreActiveForPage(active)) return NO;
    UIViewController *owner = DKPlayInteractionControllerForView(view);
    return !owner || owner == active;
}

static void DKSmartCleanUpdatePlayer(DKSmartCleanPageSession *session, id sender, BOOL stopped, BOOL firstFrame) {
    if (!session) return;
    DKSmartCleanSyncBinding(session);
    id player = session.boundPlayer;
    if (sender && player) {
        id video = session.boundVideo;
        NSString *senderID = DKSmartCleanWorkIDForModel(DKFilterObject(sender, @selector(model)));
        if (senderID && ![senderID isEqual:session.workID]) return;
        BOOL bound = sender == player || sender == video
            || sender == DKFilterObject(player, NSSelectorFromString(@"playerController"))
            || sender == DKFilterObject(video, NSSelectorFromString(@"playerController"));
        if (firstFrame && (sender == video || sender == DKFilterObject(video, NSSelectorFromString(@"playerController"))))
            session.observedFirstFrame = YES;
        if (bound && stopped) {
            session.playing = NO;
            DKSmartCleanReconcileBoundSession(session, NO);
            return;
        }
    }
    session.playing = DKSmartCleanPlayerIsReadyAndPlaying(session);
    DKSmartCleanReconcileBoundSession(session, NO);
}

void DKSmartCleanPagePlayerEvent(UIViewController *page, id sender, BOOL stopped, BOOL firstFrame) {
    if (!NSThread.isMainThread) {
        __weak UIViewController *weakPage = page;
        dispatch_async(dispatch_get_main_queue(), ^{ DKSmartCleanPagePlayerEvent(weakPage, nil, NO, NO); });
        return;
    }
    if (!page.viewIfLoaded.window) return;
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:page.viewIfLoaded.window];
    NSString *workID = DKSmartCleanWorkIDForPage(page);
    NSString *senderID = DKSmartCleanWorkIDForModel(DKFilterObject(sender, @selector(model)));
    if (senderID.length && ![senderID isEqual:workID]) return;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, NO);
    if (context.playback != page || !session.displaying || ![session.workID isEqual:workID]
        || session.scene == DKSmartCleanSceneUnknown) {
        if (stopped || !DKSmartCleanControllerUncovered(page) || page.transitionCoordinator.isAnimated) return;
        DKSmartCleanPlaybackDidChange(page, YES);
    }
    if (DKSmartCleanPlaybackPageInWindow(page.viewIfLoaded.window) == page)
        DKSmartCleanUpdatePlayer(DKSmartCleanSessionForPage(page, NO), sender, stopped, firstFrame);
}

void DKSmartCleanPageRecheck(UIViewController *page) {
    if (NSThread.isMainThread) DKSmartCleanUpdatePlayer(DKSmartCleanSessionForPage(page, NO), nil, NO, NO);
}

void DKSmartCleanPlayerControllerDidChange(UIViewController *sender, BOOL stopped, BOOL firstFrame) {
    if (!NSThread.isMainThread) {
        __weak UIViewController *weakSender = sender;
        dispatch_async(dispatch_get_main_queue(), ^{ DKSmartCleanPlayerControllerDidChange(weakSender, NO, NO); });
        return;
    }
    if (!sender.viewIfLoaded.window) return;
    UIViewController *owner = DKSmartCleanAncestor(sender, @"AWEFeedTableViewController");
    UIViewController *page = DKFilterObject(owner, NSSelectorFromString(@"currentInteractionController"));
    if (!page || page.viewIfLoaded.window != sender.viewIfLoaded.window) return;
    // A preload player's callback can arrive while another work is active.
    BOOL fromMerge = DKSmartCleanIsKind(sender, @"AWEDPlayerViewController_Merge");
    UIViewController *merge = fromMerge ? sender : sender.parentViewController;
    if (page.parentViewController != merge.parentViewController
        || (!fromMerge && DKSmartCleanLeafForPlayer(merge) != sender)
        || ![DKSmartCleanWorkIDForPage(page) isEqual:DKSmartCleanWorkIDForPage(merge)]) return;
    DKSmartCleanPagePlayerEvent(page, sender, stopped, firstFrame);
}

void DKSmartCleanFeedOwnerDidSettle(UIViewController *owner) {
    if (!NSThread.isMainThread || !DKSmartCleanVisible(owner.viewIfLoaded)
        || !DKSmartCleanControllerSelected(owner) || !DKSmartCleanControllerUncovered(owner)) return;
    if (DKVideoSwitchSpeedIsAnimatingTable(DKFilterObject(owner, @selector(tableView)))) return;
    if (DKPrefBool(DKKeyPlaybackClearButton)) {
        DKSmartCleanContext(owner.viewIfLoaded.window).feedOwner = owner;
        DKClearButtonRefreshInWindow(owner.viewIfLoaded.window);
    }
    UIViewController *page = DKFilterObject(owner, NSSelectorFromString(@"currentInteractionController"));
    if (page && DKSmartCleanAncestor(page, @"AWEFeedTableViewController") == owner) {
        DKSmartCleanPlaybackDidChange(page, YES);
    }
}

BOOL DKSmartCleanTracksWindow(UIWindow *window) {
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
    return context.touching || (context.playback && DKSmartCleanCurrentMode() == DKSmartCleanModeImmersive);
}

void DKSmartCleanWindowSetTouching(UIWindow *window, BOOL touching) {
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
    if (!context || context.touching == touching) return;
    context.touching = touching;
    DKSmartCleanPageRecheck(context.playback);
}

void DKSmartCleanFeedSetTransitioning(UIScrollView *table, BOOL transitioning) {
    if (!table || (!transitioning && DKVideoSwitchSpeedIsAnimatingTable(table))) return;
    objc_setAssociatedObject(table, &kDKSmartCleanFeedMoving, @(transitioning),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:table.window];
    if (!transitioning) {
        UIViewController *owner = DKSmartCleanAncestor(DKSmartCleanOwningController(table), @"AWEFeedTableViewController");
        if (!owner && DKSmartCleanIsKind(table.delegate, @"AWEFeedTableViewController")) owner = (id)table.delegate;
        DKSmartCleanFeedOwnerDidSettle(owner);
    }
    if (context.playback && DKSmartCleanTableForPage(context.playback) == table)
        DKSmartCleanPageRecheck(context.playback);
}

void DKSmartCleanPageSetProgressSliding(UIViewController *page, BOOL sliding) {
    if (!NSThread.isMainThread || !page) return;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, YES);
    if (session.progressSliding == sliding) return;
    session.progressSliding = sliding;
    DKSmartCleanReconcileSession(session);
}

void DKSmartCleanPageSetOverlayActive(UIViewController *page, BOOL active) {
    if (!NSThread.isMainThread || !page) return;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, YES);
    session.overlayActive = active;
    if (active) DKSmartCleanReconcileSession(session);
    else DKSmartCleanPagePlayerEvent(page, nil, NO, NO);
    DKClearButtonRefreshInWindow(page.viewIfLoaded.window);
    if (!active && DKPrefBool(DKKeyPlaybackClearButton)) {
        DKSmartCleanPlaybackEnvironmentDidChange();
    }
}

void DKSmartCleanPageDidSwitchWork(UIViewController *page, NSString *workID) {
    if (!NSThread.isMainThread || !page) return;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, YES);
    NSString *nextID = workID ?: DKSmartCleanWorkIDForPage(page);
    if ([session.workID isEqual:nextID]) return;
    DKSmartCleanResetIdle(session);
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:session.window];
    if (context.playback == page) [context.outcomes removeAllObjects];
    DKCleanInvalidateLayoutPasses();
    session.workID = nextID;
    session.observedFirstFrame = NO;
    session.playing = NO;
    session.progressSliding = NO;
    session.overlayActive = NO;
    if (page.viewIfLoaded.window && DKSmartCleanEnabled()) {
        AWEPlayInteractionViewController *cell = (id)page;
        [cell.leftContainerView setNeedsLayout];
        [cell.rightContainerView setNeedsLayout];
        [cell.bottomContainerView setNeedsLayout];
    }
    DKSmartCleanReconcileSession(session);
}

void DKSmartCleanPageDidAppear(UIViewController *page) {
    if (NSThread.isMainThread) DKSmartCleanPlaybackDidChange(page, YES);
}

void DKSmartCleanPageDidDisappear(UIViewController *page) {
    if (!NSThread.isMainThread || !page) return;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, NO);
    if (!session) return;
    DKCleanInvalidateLayoutPasses();
    session.displaying = NO;
    session.transition = nil;
    session.navigating = NO;
    session.observedFirstFrame = NO;
    session.playing = NO;
    session.overlayActive = NO;
    session.progressSliding = NO;
    DKSmartCleanResetIdle(session);
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:session.window];
    if (context.playback == page) {
        [context.outcomes removeAllObjects];
        context.playback = nil;
        // A swipe can clear both native page pointers for one layout pass.
        // The owner remains mounted and will settle on the incoming cell.
        UITableView *table = DKFilterObject(context.feedOwner, @selector(tableView));
        if (!(table.dragging || table.decelerating || table.tracking || DKVideoSwitchSpeedIsAnimatingTable(table))
            || !DKSmartCleanControllerSelected(context.feedOwner)) DKClearButtonRefreshInWindow(session.window);
        context.playbackScene = DKSmartCleanSceneUnknown;
        if (context.lastView == page.viewIfLoaded) {
            context.lastView = nil;
            context.lastScene = DKSmartCleanSceneUnknown;
        }
    }
}

UIViewController *DKSmartCleanPlaybackPageInWindow(UIWindow *window) {
    return NSThread.isMainThread && window ? [gSmartCleanWindows objectForKey:window].playback : nil;
}

UIViewController *DKSmartCleanActivePlaybackPage(void) {
    if (!NSThread.isMainThread) return nil;
    return DKSmartCleanPlaybackPageInWindow(DKSettingsCurrentPage().viewIfLoaded.window ?: gSmartCleanLastWindow);
}

#pragma mark - 场景观测与规则解析

void DKSmartCleanObserveOwnedScene(UIView *view, DKSmartCleanScene scene) {
    if (!NSThread.isMainThread || scene == DKSmartCleanSceneUnknown || scene == DKSmartCleanSceneComments
        || !DKSmartCleanMountedOwner(view)) return;
    UIViewController *owner = DKSmartCleanOwningController(view);
    if (!DKSmartCleanControllerUncovered(owner)) return;
    UIView *ownerView = owner.viewIfLoaded ?: view;
    if (!DKSmartCleanVisible(ownerView)) return;
    UIWindow *window = ownerView.window;
    if (DKSmartCleanCommentIsActiveInWindow(window)) return;
    DKSmartCleanWindowContext *context = DKSmartCleanContext(window);
    if (context.lastView == ownerView && context.lastScene == scene) return;
    DKCleanInvalidateLayoutPasses();
    context.lastView = ownerView;
    context.lastScene = scene;
    gSmartCleanLastWindow = window;
}

// A native feed table mounts both sides of its paging animation. Its static
// Lightweight preset can follow each cell's own bound work even before/after
// currentInteractionController changes. The immersive session stays current-only.
static DKSmartCleanScene DKSmartCleanPresetCellScene(UIViewController *page) {
    id model = DKFilterObject(page, @selector(model));
    if (!DKSmartCleanIsKind(model, @"AWEAwemeModel") || !DKSmartCleanWorkIDForModel(model).length)
        return DKSmartCleanSceneUnknown;
    UIScrollView *table = DKSmartCleanTableForPage(page);
    if (!table || table.window != page.viewIfLoaded.window || !DKSmartCleanVisible(table))
        return DKSmartCleanSceneUnknown;
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:table.window];
    if (context.playback && DKSmartCleanTableForPage(context.playback) != table) return DKSmartCleanSceneUnknown;
    UIViewController *detail = DKSmartCleanAncestor(page, @"AWEAwemeDetailTableViewController");
    UIViewController *owner = DKSmartCleanAncestor(page, @"AWEFeedTableViewController");
    if (detail) {
        if (table != DKFilterObject(detail, @selector(tableView))
            || ![page.viewIfLoaded isDescendantOfView:table]) return DKSmartCleanSceneUnknown;
    } else if (!owner || table != DKFilterObject(owner, @selector(tableView))
               || (!context.playback && context.feedOwner && context.feedOwner != owner)) {
        return DKSmartCleanSceneUnknown;
    }
    return DKSmartCleanClassifyPlayback(page, NO, NULL);
}

BOOL DKSmartCleanKeepsPresetRows(UIViewController *page) {
    if (!page || !NSThread.isMainThread || !DKSmartCleanEnabled()) return NO;
    DKSmartCleanMode mode = DKSmartCleanCurrentMode();
    if (mode != DKSmartCleanModeLight && mode != DKSmartCleanModeImmersive) return NO;
    DKSmartCleanScene scene = DKSmartCleanPresetCellScene(page);
    return scene != DKSmartCleanSceneUnknown
        && (DKSmartCleanAutomaticEnabled() || scene == DKSmartCleanManualScene());
}

// Mixed chips and the music container cannot collapse their entire parent.
// Keep their presentation transparent if the host writes model alpha mid-swipe.
void DKSmartCleanHoldPresetLeaf(UIView *view, BOOL hidden, BOOL persistentBadge) {
    DKSmartCleanMode mode = hidden ? DKSmartCleanCurrentMode() : DKSmartCleanModeNative;
    BOOL hold = hidden && DKSmartCleanEnabled()
        && (mode == DKSmartCleanModeLight || (mode == DKSmartCleanModeImmersive && persistentBadge));
    DKAdjustHoldLeafHidden(view, hold);
}

static DKSmartCleanScene DKSmartCleanPresetSceneForRow(UIView *view) {
    BOOL scoped = DKCleanPassOwnsView(view);
    if (scoped && gLayoutPass->hasCellScene) return gLayoutPass->cellScene;
    UIView *root = scoped ? gLayoutPass->root : view;
    AWEPlayInteractionViewController *page = (id)DKPlayInteractionControllerForView(root);
    DKSmartCleanScene scene = DKSmartCleanSceneUnknown;
    if (page) {
        for (UIView *node = root; node && node != page.viewIfLoaded; node = node.superview) {
            if (!DKSmartCleanIsKind(node, @"AWEElementStackView")) continue;
            if (node == page.leftContainerView || node == page.rightContainerView || node == page.bottomContainerView)
                scene = DKSmartCleanPresetCellScene(page);
            break;
        }
    }
    if (scoped) {
        gLayoutPass->hasCellScene = YES;
        gLayoutPass->cellScene = scene;
    }
    return scene;
}

DKSmartCleanRule DKSmartCleanRuleForView(UIView *view, NSString *component) {
    if (!NSThread.isMainThread || !DKSmartCleanEnabled() || !view.window) return DKSmartCleanUnchanged();
    DKSmartCleanScene scene = DKSmartCleanSceneForView(view);
    if (scene == DKSmartCleanSceneUnknown) {
        DKSmartCleanMode mode = DKSmartCleanCurrentMode();
        if (mode == DKSmartCleanModeLight || (mode == DKSmartCleanModeImmersive && DKSmartCleanIsPersistentFeedBadge(component)))
            return DKSmartCleanResolveForState(DKSmartCleanPresetSceneForRow(view), component, NO);
    }
    BOOL coreActive = DKSmartCleanCurrentMode() == DKSmartCleanModeImmersive && DKSmartCleanIsImmersiveCoreActiveForView(view);
    return DKSmartCleanResolveForState(scene, component, coreActive);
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
    BOOL coreActive = DKSmartCleanCurrentMode() == DKSmartCleanModeImmersive && DKSmartCleanIsImmersiveCoreActiveForView(view);
    return DKSmartCleanResolveForState(scene, component, coreActive);
}

static DKSmartCleanScene DKSmartCleanUncachedCurrentScene(void) {
    if (!NSThread.isMainThread) return DKSmartCleanSceneUnknown;
    UIView *settings = DKSettingsCurrentPage().viewIfLoaded;
    UIWindow *window = settings.window ?: gSmartCleanLastWindow;
    if (!window) return DKSmartCleanSceneUnknown;
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
    if (DKSmartCleanCommentIsActiveInWindow(window)) return DKSmartCleanSceneComments;
    DKSmartCleanScene last = context.lastScene;
    if (last != DKSmartCleanSceneUnknown && context.lastView != context.playback.viewIfLoaded
        && context.lastView.window == window) {
        if (settings.window == window || (DKSmartCleanVisible(context.lastView)
            && DKSmartCleanMountedOwner(context.lastView)
            && DKSmartCleanControllerUncovered(DKSmartCleanOwningController(context.lastView)))) return last;
    }
    return DKSmartCleanSceneForPlayback(context.playback);
}

DKSmartCleanScene DKSmartCleanCurrentScene(void) {
    if (!NSThread.isMainThread || !gLayoutPass) return DKSmartCleanUncachedCurrentScene();
    if (!gLayoutPass->hasCurrentScene) {
        gLayoutPass->currentScene = DKSmartCleanUncachedCurrentScene();
        gLayoutPass->hasCurrentScene = YES;
    }
    return gLayoutPass->currentScene;
}

NSString *DKSmartCleanCurrentSceneReason(void) {
    if (!NSThread.isMainThread) return @"非主线程";
    UIWindow *window = DKSettingsCurrentPage().viewIfLoaded.window ?: gSmartCleanLastWindow;
    DKSmartCleanWindowContext *context = window ? [gSmartCleanWindows objectForKey:window] : nil;
    if (!context) return @"未找到活跃主窗口";
    if (DKSmartCleanCommentIsActiveInWindow(window)) return @"评论面板正在展示";
    DKSmartCleanScene current = DKSmartCleanCurrentScene();
    NSString *reason = nil;
    if (context.playback && DKSmartCleanClassifyPlayback(context.playback, YES, &reason) == current)
        return reason ?: @"当前播放页";
    return current == DKSmartCleanSceneUnknown ? @"当前窗口没有在屏播放页" : @"由在屏组件所属页面确认";
}

BOOL DKSmartCleanCommentIsActiveInWindow(UIWindow *window) {
    if (!NSThread.isMainThread || !DKSmartCleanUsableWindow(window)) return NO;
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
    UIView *comment = context.comment.viewIfLoaded;
    return comment.window == window && DKSmartCleanVisible(comment);
}

// Recover from a returning tab/overlay even if the transient disappearance
// cleared our page. The paging bridge is a hint only, verified against the
// host's selected table and work; it never decides visibility.
static void DKSmartCleanResampleWindows(BOOL resetDeadline) {
    for (UIWindow *window in gSmartCleanWindows.keyEnumerator.allObjects) {
        DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
        DKSmartCleanPageSession *active = DKSmartCleanSessionForPage(context.playback, NO);
        if (resetDeadline && active) DKSmartCleanResetIdle(active);
        UIScrollView *table = DKFilterObject(context.feedOwner, @selector(tableView));
        if (table && !table.tracking && !table.dragging && !table.decelerating && !DKVideoSwitchSpeedIsAnimatingTable(table))
            objc_setAssociatedObject(table, &kDKSmartCleanFeedMoving, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (context.feedOwner) DKSmartCleanFeedOwnerDidSettle(context.feedOwner);
        if (context.playback) DKSmartCleanPageRecheck(context.playback);
    }
    UIViewController *candidate = DKFeedPagingLastObservedPage();
    if (candidate.viewIfLoaded.window && !DKSmartCleanPlaybackPageInWindow(candidate.viewIfLoaded.window)) {
        UIViewController *owner = DKSmartCleanAncestor(candidate, @"AWEFeedTableViewController");
        if (owner) DKSmartCleanFeedOwnerDidSettle(owner);
        else if (DKSmartCleanControllerUncovered(candidate)) DKSmartCleanPageDidAppear(candidate);
    }
}

static void DKSmartCleanRefreshQuickClearWindows(void) {
    if (!NSThread.isMainThread) return;
    NSMutableSet<UIWindow *> *windows = [NSMutableSet set];
    for (UIWindow *window in gSmartCleanWindows.keyEnumerator.allObjects) {
        if (window) [windows addObject:window];
    }
    if (gSmartCleanLastWindow) [windows addObject:gSmartCleanLastWindow];
    for (UIWindow *window in windows) {
        DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
        DKClearScreenButton *button = objc_getAssociatedObject(window, &kDKClearButtonKey);
        UIViewController *owner = context.feedOwner ?: button.feedOwner;
        if (owner && !context.playback
            && DKSmartCleanVisible(owner.viewIfLoaded)
            && DKSmartCleanControllerSelected(owner)
            && DKSmartCleanControllerUncovered(owner)) {
            DKSmartCleanFeedOwnerDidSettle(owner);
        }
        DKClearButtonRefreshInWindow(window);
    }
}

void DKSmartCleanPlaybackEnvironmentDidChange(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKSmartCleanPlaybackEnvironmentDidChange(); });
        return;
    }
    if (DKSmartCleanEnabled()) DKSmartCleanResampleWindows(NO);
    if (DKPrefBool(DKKeyPlaybackClearButton)) {
        DKSmartCleanRefreshQuickClearWindows();
        // Modal dismissal (e.g. DUXContentSheet / long-press panel) may still
        // hold presentedViewController or overlay views on the current tick.
        dispatch_async(dispatch_get_main_queue(), ^{
            DKSmartCleanRefreshQuickClearWindows();
            if (DKSmartCleanEnabled()) DKSmartCleanResampleWindows(NO);
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            DKSmartCleanRefreshQuickClearWindows();
        });
    }
}

void DKSmartCleanOwnerConfigurationDidChange(NSString *owner) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKSmartCleanOwnerConfigurationDidChange(owner); });
        return;
    }
    DKCleanInvalidateLayoutPasses();
    DKSmartCleanPolicyInvalidate();
    if (!owner || DKSmartCleanCurrentMode() == DKSmartCleanModeImmersive) DKSmartCleanResampleWindows(YES);
    DKSmartCleanScheduleRefresh(owner);
}

void DKSmartCleanConfigurationDidChange(void) {
    DKSmartCleanOwnerConfigurationDidChange(nil);
}

void DKSmartCleanPlaybackDidChange(UIViewController *page, BOOL displaying) {
    if (!NSThread.isMainThread || !page) return;
    DKCleanInvalidateLayoutPasses();
    if (!page.viewIfLoaded.window) {
        if (!displaying) DKSmartCleanPageDidDisappear(page);
        return;
    }
    UIView *root = page.viewIfLoaded;
    DKSmartCleanWindowContext *context = DKSmartCleanContext(root.window);
    if (!displaying && context.playback != page) return;
    // Native visibility changes precede the landing of a custom glide. Keep the
    // outgoing owner until the table settles, including a cancelled swipe.
    if (context.playback && (!displaying || page != context.playback)) {
        UIScrollView *table = DKSmartCleanTableForPage(page);
        if (table && [objc_getAssociatedObject(table, &kDKSmartCleanFeedMoving) boolValue]
            && DKSmartCleanTableForPage(context.playback) == table) return;
    }
    DKSmartCleanScene previous = context.playbackScene;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, displaying);
    if (displaying) {
        if (!DKSmartCleanIsCurrentPage(page) || !DKSmartCleanControllerSelected(page)) return;
        DKSmartCleanScene scene = DKSmartCleanSceneForPlayback(page);
        if (scene == DKSmartCleanSceneUnknown && context.playback && context.playback != page
            && DKSmartCleanIsCurrentPage(context.playback)) return;
        if (context.playback && context.playback != page) DKSmartCleanPageDidDisappear(context.playback);
        if (context.playback != page) [context.outcomes removeAllObjects];
        context.playback = page;
        context.feedOwner = DKSmartCleanAncestor(page, @"AWEFeedTableViewController") ?: context.feedOwner;
        gSmartCleanLastWindow = root.window;
        context.playbackScene = scene;
        if (session) {
            NSString *workID = DKSmartCleanWorkIDForPage(page);
            if (session.workID.length && ![session.workID isEqual:workID]) {
                [context.outcomes removeAllObjects];
                session.playing = NO;
                session.observedFirstFrame = NO;
                session.overlayActive = NO;
                session.progressSliding = NO;
                DKSmartCleanResetIdle(session);
            }
            session.workID = workID;
            session.scene = scene;
            session.displaying = YES;
            id<UIViewControllerTransitionCoordinator> transition = page.transitionCoordinator;
            if (transition.isAnimated && session.transition != transition) {
                session.transition = transition;
                __weak UIViewController *weakPage = page;
                __weak DKSmartCleanPageSession *weakSession = session;
                __weak id<UIViewControllerTransitionCoordinator> weakTransition = transition;
                session.navigating = [transition animateAlongsideTransition:nil completion:^(__unused id context) {
                    DKSmartCleanPageSession *live = weakSession;
                    if (!live || live.transition != weakTransition || !live.displaying) return;
                    live.navigating = NO;
                    DKSmartCleanPageRecheck(weakPage);
                }];
            }
            BOOL configStale = (session.lastAppliedConfigVersion != DKSmartCleanConfigVersion());
            session.lastAppliedConfigVersion = DKSmartCleanConfigVersion();
            if (configStale) DKSmartCleanScheduleRefresh(nil);
            DKSmartCleanUpdatePlayer(session, nil, NO, NO);
        }
        if (scene != DKSmartCleanSceneUnknown) DKSmartCleanObserveOwnedScene(root, scene);
        else if (DKSmartCleanControllerUncovered(page) && !DKSmartCleanCommentIsActiveInWindow(root.window)) {
            context.lastView = nil;
            context.lastScene = DKSmartCleanSceneUnknown;
        }
    } else {
        DKSmartCleanPageDidDisappear(page);
    }
    DKClearButtonRefreshInWindow(root.window);
    if (DKSmartCleanEnabled() && context.playbackScene != previous) DKSmartCleanScheduleRefresh(nil);
}

void DKSmartCleanCommentDidChange(UIViewController *controller, BOOL displaying) {
    if (!NSThread.isMainThread || !controller) return;
    DKCleanInvalidateLayoutPasses();
    UIView *view = controller.viewIfLoaded;
    if (displaying) {
        UIWindow *window = view.window ?: controller.presentingViewController.viewIfLoaded.window
            ?: controller.parentViewController.viewIfLoaded.window;
        DKSmartCleanWindowContext *context = DKSmartCleanContext(window);
        context.comment = controller;
        DKClearButtonRefreshInWindow(window);
        if (context.playback) {
            DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(context.playback, NO);
            if (session) DKSmartCleanReconcileSession(session);
        }
        if (DKSmartCleanVisible(view)) gSmartCleanLastWindow = view.window;
    } else {
        for (UIWindow *window in gSmartCleanWindows) {
            DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
            if (context.comment != controller) continue;
            context.comment = nil;
            DKClearButtonRefreshInWindow(window);
            DKSmartCleanFeedOwnerDidSettle(context.feedOwner);
            if (context.playback) {
                DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(context.playback, NO);
                if (session) DKSmartCleanReconcileSession(session);
            }
            DKSmartCleanObserveOwnedScene(context.playback.viewIfLoaded, DKSmartCleanSceneForPlayback(context.playback));
        }
    }
    if (DKSmartCleanEnabled()) {
        DKSmartCleanScheduleRefresh(@"feed.top-bar");
        DKSmartCleanScheduleRefresh(@"feed.detail-navigation");
        DKSmartCleanScheduleRefresh(@"comments.header-tags");
    }
}

#pragma mark - 真实生效结果采集与诊断

void DKSmartCleanBeginAdapterPass(NSString *owner, UIWindow *window) {
    if (!NSThread.isMainThread || !owner.length || !window) return;
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
    if (!context) return;
    NSArray<NSString *> *keys = context.outcomes.allKeys;
    for (NSString *key in keys) {
        if ([context.outcomes[key].owner isEqualToString:owner]) {
            [context.outcomes removeObjectForKey:key];
        }
    }
}

// Most feed rows never produce an active outcome. Remember keys only on
// measured targets so an ordinary restoration/layout does no reporting work.
static char kDKSmartCleanTargetOutcomeKeys;

void DKSmartCleanReportOutcome(UIView *view, DKSmartCleanScene scene, NSString *component,
                               NSString *owner, DKSmartCleanOutcomeKind outcome,
                               NSString *targetClass, NSString *structuredIdentity, NSString *detail) {
    if (!NSThread.isMainThread || !owner.length || !view.window) return;
    NSMutableDictionary<NSString *, NSString *> *keys = objc_getAssociatedObject(view, &kDKSmartCleanTargetOutcomeKeys);
    NSString *key = keys[owner];
    if (!key && outcome == DKSmartCleanOutcomeRestored) return;
    DKSmartCleanWindowContext *context = DKSmartCleanContext(view.window);
    if (!context) return;
    if (outcome != DKSmartCleanOutcomeRestored && scene == DKSmartCleanSceneUnknown)
        scene = DKSmartCleanSceneForView(view);
    if (outcome == DKSmartCleanOutcomeRestored || scene == DKSmartCleanSceneUnknown) {
        if (key) {
            [context.outcomes removeObjectForKey:key];
            [keys removeObjectForKey:owner];
        }
        return;
    }
    if (!key) {
        if (!keys) {
            keys = [NSMutableDictionary dictionary];
            objc_setAssociatedObject(view, &kDKSmartCleanTargetOutcomeKeys, keys, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        key = [NSString stringWithFormat:@"%@|%p", owner, (__bridge void *)view];
        keys[owner] = key;
    }
    DKSmartCleanOutcomeRecord *rec = context.outcomes[key];
    NSUInteger version = DKSmartCleanConfigVersion();
    NSString *componentID = component.length ? component : @"unmapped";
    targetClass = targetClass ?: NSStringFromClass(view.class);
    structuredIdentity = structuredIdentity ?: @"";
    detail = detail ?: @"";
    if (rec && rec.target == view && rec.scene == scene && rec.configVersion == version && rec.outcome == outcome
        && [rec.componentID isEqualToString:componentID] && [rec.structuredIdentity isEqualToString:structuredIdentity]
        && [rec.targetClass isEqualToString:targetClass] && [rec.detail isEqualToString:detail]) return;
    if (!rec) {
        if (context.outcomes.count >= kDKSmartCleanMaxOutcomeRecords)
            [context.outcomes removeObjectForKey:context.outcomes.allKeys.firstObject];
        rec = [DKSmartCleanOutcomeRecord new];
        context.outcomes[key] = rec;
    }
    rec.target = view;
    rec.componentID = componentID;
    rec.owner = owner;
    rec.scene = scene;
    rec.mode = DKSmartCleanCurrentMode();
    rec.configVersion = version;
    rec.outcome = outcome;
    rec.targetClass = targetClass;
    rec.structuredIdentity = structuredIdentity;
    rec.detail = detail;
}

static NSString *DKSmartCleanModeName(DKSmartCleanMode mode) {
    switch (mode) {
        case DKSmartCleanModeLight: return @"轻量";
        case DKSmartCleanModeImmersive: return @"沉浸";
        case DKSmartCleanModeCustom: return @"自定义";
        default: return @"原生";
    }
}

static NSString *DKSmartCleanOutcomeName(DKSmartCleanOutcomeKind outcome) {
    switch (outcome) {
        case DKSmartCleanOutcomeHiddenBySmart: return @"本次新增隐藏";
        case DKSmartCleanOutcomeDimmedBySmart: return @"已降透明";
        case DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent: return @"原已隐藏（独立/宿主）";
        case DKSmartCleanOutcomeTargetAbsent: return @"本页无此组件";
        case DKSmartCleanOutcomeDeferredByGuard: return @"交互保护暂缓";
        case DKSmartCleanOutcomeUnadapted: return @"未适配结构";
        default: return @"已恢复/未接管";
    }
}

NSString *DKSmartCleanActualSummaryForCurrentScene(void) {
    if (!NSThread.isMainThread) return @"未采集";
    if (!DKSmartCleanEnabled()) {
        return [NSString stringWithFormat:@"未启用（上次：%@）", DKSmartCleanModeName(DKSmartCleanLastActiveMode())];
    }
    DKSmartCleanMode mode = DKSmartCleanCurrentMode();
    if (mode == DKSmartCleanModeNative) return @"原生：不施加纯净覆盖，保留独立设置。";
    DKSmartCleanScene scene = DKSmartCleanCurrentScene();
    if (scene == DKSmartCleanSceneUnknown) {
        return [NSString stringWithFormat:@"当前页面未识别，保持原设置（%@）。", DKSmartCleanCurrentSceneReason()];
    }

    UIWindow *window = DKSettingsCurrentPage().viewIfLoaded.window ?: gSmartCleanLastWindow;
    DKSmartCleanWindowContext *context = window ? [gSmartCleanWindows objectForKey:window] : nil;
    NSUInteger hiddenCount = 0, dimmedCount = 0, alreadyHidden = 0, deferred = 0, unadapted = 0;
    NSMutableSet<NSString *> *seenComponents = [NSMutableSet set];
    for (DKSmartCleanOutcomeRecord *rec in context.outcomes.allValues) {
        if (rec.scene != scene || rec.target.window != window || rec.configVersion != DKSmartCleanConfigVersion()) continue;
        if (rec.outcome == DKSmartCleanOutcomeUnadapted) {
            unadapted++;
            continue;
        }
        if ([seenComponents containsObject:rec.componentID]) continue;
        [seenComponents addObject:rec.componentID];
        switch (rec.outcome) {
            case DKSmartCleanOutcomeHiddenBySmart: hiddenCount++; break;
            case DKSmartCleanOutcomeDimmedBySmart: dimmedCount++; break;
            case DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent: alreadyHidden++; break;
            case DKSmartCleanOutcomeDeferredByGuard: deferred++; break;
            default: break;
        }
    }

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (hiddenCount) [parts addObject:[NSString stringWithFormat:@"已精简 %lu 项", (unsigned long)hiddenCount]];
    if (dimmedCount) [parts addObject:[NSString stringWithFormat:@"调淡 %lu 项", (unsigned long)dimmedCount]];
    if (alreadyHidden) [parts addObject:[NSString stringWithFormat:@"%lu 项原已隐藏", (unsigned long)alreadyHidden]];
    if (deferred) [parts addObject:[NSString stringWithFormat:@"%lu 项交互保护暂缓", (unsigned long)deferred]];
    if (unadapted) [parts addObject:[NSString stringWithFormat:@"%lu 项尚未适配", (unsigned long)unadapted]];
    if (!parts.count) {
        return [NSString stringWithFormat:@"%@：本页暂无可新增精简的目标组件。", DKSmartCleanModeName(mode)];
    }
    return [NSString stringWithFormat:@"%@：%@。", DKSmartCleanModeName(mode), [parts componentsJoinedByString:@"；"]];
}

NSString *DKSmartCleanActualDetailsForCurrentScene(void) {
    if (!NSThread.isMainThread) return @"";
    DKSmartCleanScene scene = DKSmartCleanCurrentScene();
    UIWindow *window = DKSettingsCurrentPage().viewIfLoaded.window ?: gSmartCleanLastWindow;
    DKSmartCleanWindowContext *context = window ? [gSmartCleanWindows objectForKey:window] : nil;
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"状态摘要：%@\n", DKSmartCleanActualSummaryForCurrentScene()];
    [out appendFormat:@"当前场景：%@（%@）\n", DKSmartCleanSceneTitle(scene), DKSmartCleanCurrentSceneReason()];
    [out appendFormat:@"配置版本：v%lu · 规则生效：%@\n",
     (unsigned long)DKSmartCleanConfigVersion(),
     DKSmartCleanEnabled() ? DKSmartCleanModeName(DKSmartCleanCurrentMode()) : @"未启用"];
    if (context.playback) {
        DKSmartCleanPageSession *session = [gSmartCleanPageSessions objectForKey:context.playback];
        if (session) {
            NSArray *phases = @[@"原生", @"轻量", @"自定义", @"切换中", @"临时显示", @"沉浸"];
            [out appendFormat:@"播放界面：%@ · 播放回调=%@ · 空闲计时=%@\n",
             phases[session->immersion.phase], session.playing ? @"播放" : @"暂停或尚未起播",
             session->immersion.pending ? @"进行中" : @"无"];
        }
    }

    NSMutableArray<NSString *> *actualLines = [NSMutableArray array];
    NSArray<NSString *> *sortedKeys = [context.outcomes.allKeys sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *key in sortedKeys) {
        DKSmartCleanOutcomeRecord *rec = context.outcomes[key];
        if (rec.scene != scene || rec.target.window != window || rec.configVersion != DKSmartCleanConfigVersion()) continue;
        if (rec.outcome == DKSmartCleanOutcomeRestored) continue;
        NSString *idInfo = rec.structuredIdentity.length ? [NSString stringWithFormat:@" [%@]", rec.structuredIdentity] : @"";
        [actualLines addObject:[NSString stringWithFormat:@"· %@%@ → %@ (%@)",
                                DKSmartCleanComponentTitle(rec.componentID), idInfo,
                                DKSmartCleanOutcomeName(rec.outcome), rec.owner]];
    }
    [out appendString:@"\n— 当前页面真实命中 —\n"];
    [out appendString:actualLines.count ? [actualLines componentsJoinedByString:@"\n"] : @"（当前页面无活跃命中记录）"];

    NSMutableArray<NSString *> *previewLines = [NSMutableArray array];
    BOOL coreActive = DKSmartCleanIsImmersiveCoreActiveForPage(context.playback);
    for (NSString *component in DKSmartCleanComponentsForScene(scene)) {
        DKSmartCleanRule rule = DKSmartCleanResolveForState(scene, component, coreActive);
        if (rule.visibility == DKSmartCleanVisibilityInherit && rule.opacity >= 0.999) continue;
        NSString *srcName = rule.source == DKSmartCleanRuleSourceCustom ? @"自定义"
            : (rule.source == DKSmartCleanRuleSourcePresetImmersiveCore ? @"沉浸核心"
               : (rule.source == DKSmartCleanRuleSourcePresetImmersiveBase ? @"沉浸基础" : @"轻量预设"));
        [previewLines addObject:[NSString stringWithFormat:@"· %@（%@%s）",
                                 DKSmartCleanComponentTitle(component), srcName,
                                 rule.collapsesLayout ? "·收拢占位" : ""]];
    }
    [out appendString:@"\n\n— 规则策略预览 —\n"];
    [out appendString:previewLines.count ? [previewLines componentsJoinedByString:@"\n"] : @"（无规则覆盖，保留原生与独立设置）"];
    return out;
}

NSString *DKSmartCleanDiagnostics(void) {
    return DKSmartCleanActualDetailsForCurrentScene();
}

#pragma mark - 多 Owner 触摸与无障碍透传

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

__attribute__((constructor)) static void DKSmartCleanObserveLifecycle(void) {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *notification) {
        gSmartCleanAppInactive = YES;
        for (UIWindow *window in gSmartCleanWindows) [gSmartCleanWindows objectForKey:window].touching = NO;
        for (UIViewController *page in gSmartCleanPageSessions.keyEnumerator.allObjects) {
            DKSmartCleanPageSession *session = [gSmartCleanPageSessions objectForKey:page];
            if (session) DKSmartCleanReconcileSession(session);
        }
    }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *notification) {
        gSmartCleanAppInactive = NO;
        DKSmartCleanPlaybackEnvironmentDidChange();
    }];
}


__attribute__((constructor))
static void DKRegisterClearButtonSetting(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    // 已安装的老版本沿用原「保留进度条」选择。新开关一旦单独设置，优先使用用户值。
    if ([prefs objectForKey:DKKeyPlaybackClearKeepProgress]) {
        NSNumber *remove = @(![prefs boolForKey:DKKeyPlaybackClearKeepProgress]);
        [prefs registerDefaults:@{DKKeyPlaybackClearRemoveProgress: remove, DKKeyPlaybackClearHideSlider: remove}];
    }
    dispatch_block_t refresh = ^{
        for (UIWindow *window in gSmartCleanWindows.keyEnumerator.allObjects) DKClearButtonRefreshInWindow(window);
        DKSmartCleanScheduleRefresh(@"feed.immersive-chrome");
    };
    DKSettingsRegister(DKKeyPlaybackClearButtonSize, ^AWESettingItemModel *{
        return DKMakeUnitSlider(DKKeyPlaybackClearButtonSize, @"清屏按钮大小", @"调整按钮大小，点按区域至少为 44 pt。",
            20, 60, 40, @" pt", ^(NSInteger value) { refresh(); });
    });
    DKSettingsRegister(DKKeyPlaybackClearButtonIcon, ^AWESettingItemModel *{
        return DKQuickClearIconSetting(refresh);
    });
    NSArray *switches = @[
        @[DKKeyPlaybackClearButton, @"一键清屏按钮", @"信息流和他人主页作品均可使用。轻点清屏或恢复，长按锁定或解锁拖动。"],
        @[DKKeyPlaybackClearHideDanmaku, @"清屏隐藏弹幕", @"清屏时隐藏正在播放的弹幕，不改动抖音的弹幕开关。"],
        @[DKKeyPlaybackClearRemoveProgress, @"清屏移除进度", @"清屏时移除时间进度条及其拖动区域。"],
        @[DKKeyPlaybackClearHideProgress, @"清屏隐藏进度", @"只隐藏时间进度条，仍可在原位置拖动。"],
        @[DKKeyPlaybackClearHideSlider, @"清屏隐藏滑条", @"清屏时隐藏多图作品下方的分段滑条。"],
        @[DKKeyPlaybackClearHideChapter, @"清屏隐藏章节", @"清屏时隐藏视频的章节进度标记。"],
        @[DKKeyPlaybackClearHideBottom, @"清屏隐藏底栏", @"清屏时隐藏首页底部导航或主页作品的底部评论栏。"],
        @[DKKeyPlaybackClearHideSpeed, @"清屏隐藏倍速", @"清屏时隐藏倍速按钮和长按倍速提示，保留倍速手势。"],
        @[DKKeyPlaybackClearHideButton, @"清屏隐藏清屏按钮", @"清屏后隐藏按钮图标和文字。轻点原位置恢复显示。"],
    ];
    for (NSArray<NSString *> *row in switches) {
        DKSettingsRegister(row[0], ^AWESettingItemModel *{
            return DKSettingsOnChange(DKMakeSwitch(row[0], row[1], row[2]), refresh);
        });
    }
}
