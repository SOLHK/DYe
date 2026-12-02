#import "DKSmartClean.h"
#import "DKSmartCleanPolicy.h"
#import "DKContentFilter.h"
#import "DKSettingsInternal.h"
#import "DKUtils.h"
#import "DKVideoFeedTable.h"
#import "DouyinHeaders.h"
#import <math.h>
#import <objc/runtime.h>

static NSTimeInterval gDKSmartCleanImmersiveDelay = 2.5;
static const NSUInteger kDKSmartCleanMaxOutcomeRecords = 64;

static DKSmartCleanRule DKSmartCleanUnchanged(void) {
    return (DKSmartCleanRule){DKSmartCleanVisibilityInherit, 1.0, DKSmartCleanRuleSourceNone, NO};
}

@interface DKSmartCleanOutcomeRecord : NSObject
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

@interface DKSmartCleanPageSession : NSObject
@property (nonatomic, weak) UIViewController *page;
@property (nonatomic, weak) UIWindow *window;
@property (nonatomic, copy) NSString *workID;
@property (nonatomic) DKSmartCleanScene scene;
@property (nonatomic) NSUInteger configVersion;
@property (nonatomic) NSUInteger lastAppliedConfigVersion;
@property (nonatomic) NSUInteger timerGeneration;
@property (nonatomic, strong) NSTimer *immersiveTimer;
@property (nonatomic) BOOL displaying;
@property (nonatomic) BOOL paused;
@property (nonatomic) BOOL captionExpanded;
@property (nonatomic) BOOL progressSliding;
@property (nonatomic) BOOL overlayActive;
@property (nonatomic) BOOL userInteracting;
@property (nonatomic) BOOL recalled;
@property (nonatomic) BOOL immersiveCoreActive;
@end

@implementation DKSmartCleanPageSession
- (void)dealloc {
    [_immersiveTimer invalidate];
}
@end

@interface DKSmartCleanWindowContext : NSObject
@property (nonatomic, weak) UIViewController *playback;
@property (nonatomic) DKSmartCleanScene playbackScene;
@property (nonatomic, copy) NSString *sceneReason;
@property (nonatomic, weak) UIViewController *comment;
@property (nonatomic, weak) UIView *lastView;
@property (nonatomic) DKSmartCleanScene lastScene;
@property (nonatomic, strong) NSMutableDictionary<NSString *, DKSmartCleanOutcomeRecord *> *outcomes;
@end

@implementation DKSmartCleanWindowContext
- (instancetype)init {
    if ((self = [super init])) {
        _outcomes = [NSMutableDictionary dictionary];
        _sceneReason = @"未采集到活跃页面";
    }
    return self;
}
@end

static NSMapTable<UIWindow *, DKSmartCleanWindowContext *> *gSmartCleanWindows;
static NSMapTable<UIViewController *, DKSmartCleanPageSession *> *gSmartCleanPageSessions;
static __weak UIWindow *gSmartCleanLastWindow;
static BOOL gSmartCleanAppInactive = NO;

static void DKSmartCleanCancelImmersiveTimer(DKSmartCleanPageSession *session) {
    if (!session) return;
    session.timerGeneration++;
    [session.immersiveTimer invalidate];
    session.immersiveTimer = nil;
}

void DKSmartCleanSetImmersiveDelay(NSTimeInterval seconds) {
    if (!isfinite(seconds) || seconds < 0.0) seconds = 2.5;
    gDKSmartCleanImmersiveDelay = seconds;
    if (NSThread.isMainThread && gSmartCleanPageSessions) {
        for (UIViewController *page in gSmartCleanPageSessions.keyEnumerator.allObjects) {
            DKSmartCleanCancelImmersiveTimer([gSmartCleanPageSessions objectForKey:page]);
        }
    }
}

static NSMutableDictionary<NSString *, dispatch_block_t> *gSmartCleanRefreshers;
static NSMutableSet<NSString *> *gSmartCleanPendingOwners;
static BOOL gSmartCleanRefreshAll;
static BOOL gSmartCleanScheduled;

static void (^gSmartCleanRecallOverlayUpdater)(UIViewController *page, BOOL showPill, BOOL recalled);

void DKSmartCleanRegisterRecallOverlayUpdater(void (^updater)(UIViewController *page, BOOL showPill, BOOL recalled)) {
    gSmartCleanRecallOverlayUpdater = [updater copy];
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
        session.configVersion = DKSmartCleanConfigVersion();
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

static NSString *DKSmartCleanWorkIDForPage(UIViewController *page) {
    id model = DKFilterObject(page, @selector(model));
    id itemID = DKFilterObject(model, NSSelectorFromString(@"itemID"));
    if ([itemID isKindOfClass:NSString.class] && [(NSString *)itemID length]) return itemID;
    id awemeID = DKFilterObject(model, NSSelectorFromString(@"awemeID"));
    if ([awemeID isKindOfClass:NSString.class] && [(NSString *)awemeID length]) return awemeID;
    return nil;
}

static DKSmartCleanScene DKSmartCleanSceneForPlaybackWithReason(UIViewController *page, NSString **reasonOut) {
    UIView *root = page.viewIfLoaded;
    if (!DKSmartCleanUsableWindow(root.window)) {
        if (reasonOut) *reasonOut = @"播放页未挂载到正常窗口";
        return DKSmartCleanSceneUnknown;
    }
    if (!DKSmartCleanControllerSelected(page)) {
        if (reasonOut) *reasonOut = @"播放页不在当前选中导航/标签栈顶";
        return DKSmartCleanSceneUnknown;
    }
    if (!DKFilterBool(page, @selector(isDisplaying))) {
        if (reasonOut) *reasonOut = @"播放页当前未在展示中";
        return DKSmartCleanSceneUnknown;
    }
    if (DKFilterBool(page, @selector(isPreload))) {
        if (reasonOut) *reasonOut = @"预加载页不接管当前场景";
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
    if (DKSmartCleanIsPhoto(page, model)) {
        if (reasonOut) *reasonOut = @"当前根表 + 图文模型";
        return DKSmartCleanScenePhoto;
    }
    if (DKSmartCleanAncestor(page, @"AFDFamiliarViewController")) {
        if (reasonOut) *reasonOut = @"朋友页容器";
        return DKSmartCleanSceneFriends;
    }

    // 严格区分「来源证据缺失」与「明确来源冲突」，既不把未确认页误判为首页，也不忽略真实冲突。
    UIViewController *owner = DKSmartCleanAncestor(DKSmartCleanOwningController(table), @"AWEFeedTableViewController");
    if (!owner && DKSmartCleanIsKind(table.delegate, @"AWEFeedTableViewController")
        && [(AWEFeedTableViewController *)table.delegate tableView] == table) owner = (id)table.delegate;
    id data = DKFilterObject(owner, @selector(dataController));
    DKFilterSource binding = data ? DKFilterControllerSource(data) : DKFilterSourceUnknown;
    if (binding == DKFilterSourceOther || binding == DKFilterSourceConflict) {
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
    if ([rawOwner isKindOfClass:NSString.class] && [(NSString *)rawOwner length]) ownerRefer = rawOwner;
    id rawModel = DKFilterObject(model, @selector(referString));
    NSString *modelRefer = ([rawModel isKindOfClass:NSString.class] && [(NSString *)rawModel length]) ? rawModel : nil;

    // 显式冲突来源（如 homepage_follow / general_search / others_homepage 等）立即判为未知保留。
    NSArray<NSString *> *knownOtherSources = @[
        @"homepage_follow", @"homepage_familiar", @"general_search", @"search_result",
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
        return live ? DKSmartCleanSceneLivePreview : DKSmartCleanSceneHome;
    }
    if (reasonOut) *reasonOut = @"缺少正向来源证据（保守保留原设置）";
    return DKSmartCleanSceneUnknown;
}

static DKSmartCleanScene DKSmartCleanSceneForPlayback(UIViewController *page) {
    return DKSmartCleanSceneForPlaybackWithReason(page, NULL);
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

#pragma mark - 刷新调度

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

static DKSmartCleanInteractionState DKSmartCleanComputeState(DKSmartCleanPageSession *session) {
    if (!session || !session.page) return DKSmartCleanStatePageLeft;
    if (gSmartCleanAppInactive) return DKSmartCleanStateAppInactive;
    if (!session.displaying || !session.page.viewIfLoaded.window) return DKSmartCleanStatePageLeft;
    if (DKSmartCleanPageHasActiveOverlay(session)) return DKSmartCleanStateOverlayActive;
    if (session.progressSliding || DKFilterBool(session.page, @selector(isSlidingPorgressSlider))) {
        return DKSmartCleanStateProgressSliding;
    }
    if (session.paused || session.captionExpanded) return DKSmartCleanStatePausedOrReading;
    if (session.userInteracting) return DKSmartCleanStateUserInteracting;
    if (session.recalled) return DKSmartCleanStateTemporarilyRecalled;
    return DKSmartCleanStateNormalWatching;
}

static void DKSmartCleanNotifyRecallOverlay(DKSmartCleanPageSession *session) {
    if (!gSmartCleanRecallOverlayUpdater || !session.page) return;
    BOOL inImmersiveVideo = DKSmartCleanEnabled()
        && DKSmartCleanCurrentMode() == DKSmartCleanModeImmersive
        && session.displaying
        && (session.scene == DKSmartCleanSceneHome
            || session.scene == DKSmartCleanSceneDetail
            || session.scene == DKSmartCleanSceneFriends);
    BOOL showPill = inImmersiveVideo && session.immersiveCoreActive;
    gSmartCleanRecallOverlayUpdater(session.page, showPill, session.recalled);
}

static void DKSmartCleanRefreshImmersiveOwners(void) {
    DKSmartCleanScheduleRefresh(@"feed.info");
    DKSmartCleanScheduleRefresh(@"feed.interaction");
    DKSmartCleanScheduleRefresh(@"feed.playback-stacks");
    DKSmartCleanScheduleRefresh(@"feed.top-bar");
    DKSmartCleanScheduleRefresh(@"feed.detail-navigation");
}

static void DKSmartCleanReconcileSession(DKSmartCleanPageSession *session) {
    if (!session || !session.page) return;
    DKSmartCleanInteractionState state = DKSmartCleanComputeState(session);
    BOOL canImmerse = DKSmartCleanEnabled()
        && DKSmartCleanCurrentMode() == DKSmartCleanModeImmersive
        && (session.scene == DKSmartCleanSceneHome
            || session.scene == DKSmartCleanSceneDetail
            || session.scene == DKSmartCleanSceneFriends)
        && state == DKSmartCleanStateNormalWatching;

    if (!canImmerse) {
        DKSmartCleanCancelImmersiveTimer(session);
        BOOL wasCore = session.immersiveCoreActive;
        session.immersiveCoreActive = NO;
        DKSmartCleanNotifyRecallOverlay(session);
        if (wasCore) DKSmartCleanRefreshImmersiveOwners();
        return;
    }

    if (session.immersiveCoreActive) {
        DKSmartCleanNotifyRecallOverlay(session);
        return;
    }

    NSUInteger cfgVer = DKSmartCleanConfigVersion();
    UIWindow *currentWindow = session.page.viewIfLoaded.window;
    if (session.immersiveTimer.isValid && session.configVersion == cfgVer && session.window == currentWindow) {
        return;
    }

    // 安排可取消的 2.5s 安全观看延迟（主线程 RunLoop DefaultMode NSTimer：滚动追踪时自动延后，取消立即销毁）；
    // 绑定 window / controller / workID / configVersion / timerGeneration。
    DKSmartCleanCancelImmersiveTimer(session);
    NSUInteger ticket = session.timerGeneration;
    session.configVersion = cfgVer;
    session.window = currentWindow;
    NSString *workID = [session.workID copy];
    __weak UIViewController *weakPage = session.page;
    __weak UIWindow *weakWindow = currentWindow;
    session.immersiveTimer = [NSTimer scheduledTimerWithTimeInterval:gDKSmartCleanImmersiveDelay
                                                             repeats:NO
                                                               block:^(NSTimer *timer) {
        UIViewController *strongPage = weakPage;
        UIWindow *strongWindow = weakWindow;
        if (!strongPage || !strongWindow || strongPage.viewIfLoaded.window != strongWindow) return;
        DKSmartCleanPageSession *live = [gSmartCleanPageSessions objectForKey:strongPage];
        if (!live) return;
        if (live.immersiveTimer == timer) live.immersiveTimer = nil;
        if (live.timerGeneration != ticket || cfgVer != DKSmartCleanConfigVersion()) return;
        if (workID.length && live.workID.length && ![workID isEqualToString:live.workID]) return;
        if (DKSmartCleanComputeState(live) != DKSmartCleanStateNormalWatching) return;
        if (!DKSmartCleanEnabled() || DKSmartCleanCurrentMode() != DKSmartCleanModeImmersive) return;
        live.immersiveCoreActive = YES;
        DKSmartCleanNotifyRecallOverlay(live);
        DKSmartCleanRefreshImmersiveOwners();
    }];
}

DKSmartCleanInteractionState DKSmartCleanStateForPage(UIViewController *page) {
    if (!NSThread.isMainThread) return DKSmartCleanStatePageLeft;
    return DKSmartCleanComputeState(DKSmartCleanSessionForPage(page, NO));
}

BOOL DKSmartCleanIsImmersiveCoreActiveForPage(UIViewController *page) {
    if (!NSThread.isMainThread || !page) return NO;
    if (!DKSmartCleanEnabled() || DKSmartCleanCurrentMode() != DKSmartCleanModeImmersive) return NO;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, NO);
    if (!session || !session.immersiveCoreActive) return NO;
    return DKSmartCleanComputeState(session) == DKSmartCleanStateNormalWatching;
}

BOOL DKSmartCleanIsImmersiveCoreActiveForView(UIView *view) {
    if (!NSThread.isMainThread || !view.window) return NO;
    UIViewController *page = DKPlayInteractionControllerForView(view);
    if (!page) {
        DKSmartCleanWindowContext *ctx = [gSmartCleanWindows objectForKey:view.window];
        page = ctx.playback;
    }
    return DKSmartCleanIsImmersiveCoreActiveForPage(page);
}

BOOL DKSmartCleanIsTemporarilyRecalledForPage(UIViewController *page) {
    if (!NSThread.isMainThread || !page) return NO;
    return DKSmartCleanSessionForPage(page, NO).recalled;
}

void DKSmartCleanSetTemporarilyRecalledForPage(UIViewController *page, BOOL recalled) {
    if (!NSThread.isMainThread || !page) return;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, YES);
    if (session.recalled == recalled && (!recalled || !session.immersiveCoreActive)) return;
    session.recalled = recalled;
    DKSmartCleanCancelImmersiveTimer(session);
    if (recalled) {
        session.immersiveCoreActive = NO;
        DKSmartCleanNotifyRecallOverlay(session);
        DKSmartCleanRefreshImmersiveOwners();
    } else {
        // 用户选择「返回沉浸」：若当前处于安全观看状态则立即进入沉浸核心层，否则按状态机等待。
        if (DKSmartCleanComputeState(session) == DKSmartCleanStateNormalWatching
            && DKSmartCleanEnabled() && DKSmartCleanCurrentMode() == DKSmartCleanModeImmersive
            && (session.scene == DKSmartCleanSceneHome
                || session.scene == DKSmartCleanSceneDetail
                || session.scene == DKSmartCleanSceneFriends)) {
            session.immersiveCoreActive = YES;
            DKSmartCleanNotifyRecallOverlay(session);
            DKSmartCleanRefreshImmersiveOwners();
        } else {
            DKSmartCleanReconcileSession(session);
        }
    }
}

void DKSmartCleanPageSetPaused(UIViewController *page, BOOL paused) {
    if (!NSThread.isMainThread || !page) return;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, YES);
    if (session.paused == paused) return;
    session.paused = paused;
    DKSmartCleanReconcileSession(session);
}

void DKSmartCleanPageSetCaptionExpanded(UIViewController *page, BOOL expanded) {
    if (!NSThread.isMainThread || !page) return;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, YES);
    if (session.captionExpanded == expanded) return;
    session.captionExpanded = expanded;
    DKSmartCleanReconcileSession(session);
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
    if (session.overlayActive == active) return;
    session.overlayActive = active;
    DKSmartCleanReconcileSession(session);
}

void DKSmartCleanPageNotifyUserInteraction(UIViewController *page, BOOL active) {
    if (!NSThread.isMainThread || !page) return;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, YES);
    if (session.userInteracting == active) return;
    session.userInteracting = active;
    DKSmartCleanReconcileSession(session);
}

void DKSmartCleanPageDidSwitchWork(UIViewController *page, NSString *workID) {
    if (!NSThread.isMainThread || !page) return;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, YES);
    NSString *nextID = workID ?: DKSmartCleanWorkIDForPage(page);
    if (session.workID.length && nextID.length && [session.workID isEqualToString:nextID]) return;
    session.workID = [nextID copy];
    session.recalled = NO;
    session.paused = NO;
    session.captionExpanded = NO;
    session.progressSliding = NO;
    session.immersiveCoreActive = NO;
    DKSmartCleanCancelImmersiveTimer(session);
    DKSmartCleanNotifyRecallOverlay(session);
    DKSmartCleanReconcileSession(session);
}

void DKSmartCleanPageDidAppear(UIViewController *page) {
    if (!NSThread.isMainThread || !page) return;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, YES);
    session.overlayActive = NO;
    if (page.viewIfLoaded.window && DKFilterBool(page, @selector(isDisplaying)) && !DKFilterBool(page, @selector(isPreload))) {
        session.displaying = YES;
        DKSmartCleanScene scene = DKSmartCleanSceneForPlayback(page);
        if (scene != DKSmartCleanSceneUnknown) session.scene = scene;
    }
    NSUInteger latest = DKSmartCleanConfigVersion();
    BOOL configStale = (session.lastAppliedConfigVersion != latest);
    session.lastAppliedConfigVersion = latest;
    if (configStale) {
        DKSmartCleanScheduleRefresh(nil);
    }
    DKSmartCleanReconcileSession(session);
}

void DKSmartCleanPageDidDisappear(UIViewController *page) {
    if (!NSThread.isMainThread || !page) return;
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, NO);
    if (!session) return;
    session.displaying = NO;
    DKSmartCleanCancelImmersiveTimer(session);
    session.immersiveCoreActive = NO;
    session.recalled = NO;
    DKSmartCleanNotifyRecallOverlay(session);
}

UIViewController *DKSmartCleanActivePlaybackPage(void) {
    if (!NSThread.isMainThread) return nil;
    UIWindow *window = DKSettingsCurrentPage().viewIfLoaded.window ?: gSmartCleanLastWindow;
    DKSmartCleanWindowContext *context = window ? [gSmartCleanWindows objectForKey:window] : nil;
    return context.playback;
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
    context.lastView = ownerView;
    context.lastScene = scene;
    gSmartCleanLastWindow = window;
}

DKSmartCleanRule DKSmartCleanRuleForView(UIView *view, NSString *component) {
    if (!NSThread.isMainThread || !DKSmartCleanEnabled() || !view.window) return DKSmartCleanUnchanged();
    DKSmartCleanScene scene = DKSmartCleanSceneForView(view);
    BOOL coreActive = DKSmartCleanIsImmersiveCoreActiveForView(view);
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
    BOOL coreActive = DKSmartCleanIsImmersiveCoreActiveForView(view);
    return DKSmartCleanResolveForState(scene, component, coreActive);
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
        if (settings.window == window || (DKSmartCleanVisible(context.lastView)
            && DKSmartCleanMountedOwner(context.lastView)
            && DKSmartCleanControllerUncovered(DKSmartCleanOwningController(context.lastView)))) return last;
    }
    return DKSmartCleanSceneForPlayback(context.playback);
}

NSString *DKSmartCleanCurrentSceneReason(void) {
    if (!NSThread.isMainThread) return @"非主线程";
    UIWindow *window = DKSettingsCurrentPage().viewIfLoaded.window ?: gSmartCleanLastWindow;
    DKSmartCleanWindowContext *context = window ? [gSmartCleanWindows objectForKey:window] : nil;
    if (!context) return @"未找到活跃主窗口";
    if (DKSmartCleanCommentIsActiveInWindow(window)) return @"评论面板正在展示";
    return context.sceneReason ?: @"已识别";
}

BOOL DKSmartCleanCommentIsActiveInWindow(UIWindow *window) {
    if (!NSThread.isMainThread || !DKSmartCleanUsableWindow(window)) return NO;
    DKSmartCleanWindowContext *context = [gSmartCleanWindows objectForKey:window];
    UIView *comment = context.comment.viewIfLoaded;
    return comment.window == window && DKSmartCleanVisible(comment);
}

void DKSmartCleanOwnerConfigurationDidChange(NSString *owner) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKSmartCleanOwnerConfigurationDidChange(owner); });
        return;
    }
    DKSmartCleanPolicyInvalidate();
    NSUInteger latest = DKSmartCleanConfigVersion();
    for (UIViewController *page in gSmartCleanPageSessions.keyEnumerator.allObjects) {
        DKSmartCleanPageSession *session = [gSmartCleanPageSessions objectForKey:page];
        if (!session) continue;
        session.configVersion = latest;
        DKSmartCleanCancelImmersiveTimer(session);
        session.recalled = NO;
        session.immersiveCoreActive = NO;
        DKSmartCleanReconcileSession(session);
    }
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
    DKSmartCleanPageSession *session = DKSmartCleanSessionForPage(page, displaying);
    if (displaying) {
        if (DKFilterBool(page, @selector(isPreload)) || !DKSmartCleanControllerSelected(page)) return;
        context.playback = page;
        NSString *reason = nil;
        DKSmartCleanScene scene = DKSmartCleanSceneForPlaybackWithReason(page, &reason);
        context.playbackScene = scene;
        context.sceneReason = reason ?: @"已识别";
        if (session) {
            NSString *workID = DKSmartCleanWorkIDForPage(page);
            if (workID.length && session.workID.length && ![workID isEqualToString:session.workID]) {
                session.recalled = NO;
                session.paused = NO;
                session.captionExpanded = NO;
                session.progressSliding = NO;
                session.immersiveCoreActive = NO;
                DKSmartCleanCancelImmersiveTimer(session);
            }
            if (workID.length) session.workID = workID;
            session.scene = scene;
            session.displaying = YES;
            BOOL configStale = (session.lastAppliedConfigVersion != DKSmartCleanConfigVersion());
            session.lastAppliedConfigVersion = DKSmartCleanConfigVersion();
            if (configStale) DKSmartCleanScheduleRefresh(nil);
            DKSmartCleanReconcileSession(session);
        }
        if (scene != DKSmartCleanSceneUnknown) DKSmartCleanObserveOwnedScene(root, scene);
        else if (DKSmartCleanControllerUncovered(page) && !DKSmartCleanCommentIsActiveInWindow(root.window)) {
            context.lastView = nil;
            context.lastScene = DKSmartCleanSceneUnknown;
        }
    } else {
        context.playback = nil;
        context.playbackScene = DKSmartCleanSceneUnknown;
        if (session) {
            session.displaying = NO;
            session.recalled = NO;
            session.immersiveCoreActive = NO;
            DKSmartCleanCancelImmersiveTimer(session);
            DKSmartCleanNotifyRecallOverlay(session);
        }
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

void DKSmartCleanReportOutcome(UIView *view, DKSmartCleanScene scene, NSString *component,
                               NSString *owner, DKSmartCleanOutcomeKind outcome,
                               NSString *targetClass, NSString *structuredIdentity, NSString *detail) {
    if (!NSThread.isMainThread || !owner.length) return;
    if (scene == DKSmartCleanSceneUnknown && view) {
        scene = DKSmartCleanSceneForView(view);
    }
    if (scene == DKSmartCleanSceneUnknown) return;
    UIWindow *window = view.window ?: gSmartCleanLastWindow;
    DKSmartCleanWindowContext *context = DKSmartCleanContext(window);
    if (!context) return;
    if (context.outcomes.count >= kDKSmartCleanMaxOutcomeRecords) {
        NSString *first = context.outcomes.allKeys.firstObject;
        if (first) [context.outcomes removeObjectForKey:first];
    }
    NSString *comp = component.length ? component : @"unmapped";
    NSString *key = [NSString stringWithFormat:@"%@|%ld|%@|%@",
                     owner, (long)scene, comp, structuredIdentity ?: @""];
    DKSmartCleanOutcomeRecord *rec = [DKSmartCleanOutcomeRecord new];
    rec.componentID = comp;
    rec.owner = owner;
    rec.scene = scene;
    rec.mode = DKSmartCleanCurrentMode();
    rec.configVersion = DKSmartCleanConfigVersion();
    rec.outcome = outcome;
    rec.targetClass = targetClass ?: (view ? NSStringFromClass(view.class) : @"");
    rec.structuredIdentity = structuredIdentity ?: @"";
    rec.detail = detail ?: @"";
    context.outcomes[key] = rec;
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
        if (rec.scene != scene) continue;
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
            [out appendFormat:@"交互状态：%ld · 沉浸核心层=%@ · 临时召回=%@\n",
             (long)DKSmartCleanComputeState(session),
             session.immersiveCoreActive ? @"已收起" : @"展开",
             session.recalled ? @"是" : @"否"];
        }
    }

    NSMutableArray<NSString *> *actualLines = [NSMutableArray array];
    NSArray<NSString *> *sortedKeys = [context.outcomes.allKeys sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *key in sortedKeys) {
        DKSmartCleanOutcomeRecord *rec = context.outcomes[key];
        if (scene != DKSmartCleanSceneUnknown && rec.scene != scene) continue;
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
        for (UIViewController *page in gSmartCleanPageSessions.keyEnumerator.allObjects) {
            DKSmartCleanPageSession *session = [gSmartCleanPageSessions objectForKey:page];
            if (session) DKSmartCleanReconcileSession(session);
        }
    }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *notification) {
        gSmartCleanAppInactive = NO;
        if (DKSmartCleanEnabled()) DKSmartCleanConfigurationDidChange();
    }];
}
