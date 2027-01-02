//
//  DKFeedPagingBridge.xm
//  原生翻页桥接实现：ABI 探测宿主翻页接口 + UITableView 合法下一行滚动兜底，
//  严禁模拟触摸事件，严格避让评论区、弹窗、拖动、后台与已销毁页面。
//

#import "DKFeedPagingBridge.h"
#import "DKSmartPlayback.h"
#import "DKContentFilter.h"
#import "DKSmartClean.h"
#import "DKVideoFeedTable.h"
#import "DKVideoSwitchSpeed.h"
#import "DKVideoFullscreen.h"
#import "DKVideoQualityRuntime.h"
#import "DouyinHeaders.h"
#import <objc/message.h>
#import <objc/runtime.h>

static __weak UIViewController *gDKActiveInteractionVC = nil;
static __weak UITableView *gDKActiveFeedTable = nil;
static __weak UIViewController *gDKActiveFeedTableVC = nil;
static __weak id gDKActiveAwemeModel = nil;
static NSString *gDKActiveAwemeID = nil;
static DKSmartFeedScene gDKActiveScene = DKSmartFeedSceneUnknown;

static NSUInteger gDKBridgeExecutedCount = 0;
static NSUInteger gDKBridgeBlockedCount = 0;
static NSUInteger gDKBridgeNativeMethodHits = 0;
static NSUInteger gDKBridgeTableScrollHits = 0;
static NSString *gDKBridgeLastMethod = @"none";
static NSString *gDKBridgeLastBlockReason = @"none";

static BOOL DKBridgeIsKind(id obj, NSString *className) {
    Class cls = NSClassFromString(className);
    return obj && cls && [obj isKindOfClass:cls];
}

static UIViewController *DKBridgeAncestor(UIViewController *vc, NSString *className) {
    Class cls = NSClassFromString(className);
    if (!cls) return nil;
    for (NSUInteger depth = 0; vc && depth < 24; depth++, vc = vc.parentViewController) {
        if ([vc isKindOfClass:cls]) return vc;
    }
    return nil;
}

static UIViewController *DKBridgeOwningController(UIView *view) {
    UIResponder *responder = view;
    for (NSUInteger depth = 0; responder && depth < 32; depth++, responder = responder.nextResponder) {
        if ([responder isKindOfClass:UIViewController.class]) return (UIViewController *)responder;
    }
    return nil;
}

static UITableView *DKBridgeTableForInteraction(UIViewController *interactionVC, UIViewController **outOwnerVC) {
    UIView *root = interactionVC.viewIfLoaded;
    UITableView *table = root ? (UITableView *)DKFeedTableForView(root) : nil;
    if (![table isKindOfClass:UITableView.class]) table = nil;
    UIViewController *owner = nil;
    if (table) {
        UIViewController *tableOwner = DKBridgeOwningController(table);
        owner = DKBridgeAncestor(tableOwner, @"AWEFeedTableViewController")
            ?: DKBridgeAncestor(tableOwner, @"AWEAwemeDetailTableViewController");
        if (!owner && [table.delegate isKindOfClass:UIViewController.class]) {
            if (DKBridgeIsKind(table.delegate, @"AWEFeedTableViewController")
                || DKBridgeIsKind(table.delegate, @"AWEAwemeDetailTableViewController")) {
                owner = (UIViewController *)table.delegate;
            }
        }
    }
    if (!owner && interactionVC) {
        owner = DKBridgeAncestor(interactionVC, @"AWEFeedTableViewController")
            ?: DKBridgeAncestor(interactionVC, @"AWEAwemeDetailTableViewController");
        if (!table && owner && [owner respondsToSelector:@selector(tableView)]) {
            id candidate = DKFilterObject(owner, @selector(tableView));
            if ([candidate isKindOfClass:UITableView.class]) table = candidate;
        }
    }
    if (outOwnerVC) *outOwnerVC = owner;
    return table;
}

static NSString *DKBridgeRefer(id source, SEL selector) {
    id value = DKFilterObject(source, selector);
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}

static DKSmartFeedScene DKBridgeScene(UIViewController *controller, UIViewController *ownerVC, id model) {
    BOOL isFamiliar = DKBridgeAncestor(controller, @"AFDFamiliarViewController") != nil
        || DKBridgeAncestor(ownerVC, @"AFDFamiliarViewController") != nil;
    BOOL isDetail = DKBridgeIsKind(ownerVC, @"AWEAwemeDetailTableViewController")
        || DKBridgeAncestor(controller, @"AWEAwemeDetailTableViewController") != nil;
    BOOL isProfile = DKBridgeAncestor(controller, @"AWEProfileBaseContainerViewController") != nil
        || DKBridgeAncestor(ownerVC, @"AWEProfileBaseContainerViewController") != nil;

    NSString *refer = DKBridgeRefer(ownerVC, @selector(realReferString))
        ?: DKBridgeRefer(ownerVC, @selector(referString))
        ?: DKBridgeRefer(ownerVC, @selector(currentReferString))
        ?: DKBridgeRefer(controller, @selector(referString))
        ?: DKBridgeRefer(model, @selector(referString));
    if (!refer.length && ownerVC) {
        id dataController = DKFilterObject(ownerVC, @selector(dataController));
        NSString *bound = DKFilterControllerReferString(dataController);
        if (bound.length) refer = bound;
        else if (DKFilterControllerSource(dataController) == DKFilterSourceRecommended) refer = @"homepage_hot";
    }
    NSString *clsName = ownerVC ? NSStringFromClass(ownerVC.class) : (controller ? NSStringFromClass(controller.class) : nil);
    return DKSmartFeedSceneClassify(refer, clsName, isFamiliar, isDetail, isProfile);
}

DKSmartFeedScene DKFeedPagingSceneForController(UIViewController *controller, id model) {
    UIViewController *ownerVC = nil;
    DKBridgeTableForInteraction(controller, &ownerVC);
    return DKBridgeScene(controller, ownerVC, model);
}

DKSmartFeedScene DKFeedPagingUpdateActiveContext(UIViewController *interactionVC, id model) {
    if (!NSThread.isMainThread || !interactionVC) return DKSmartFeedSceneUnknown;
    UIViewController *ownerVC = nil;
    UITableView *table = DKBridgeTableForInteraction(interactionVC, &ownerVC);
    id resolvedModel = model ?: DKFilterObject(interactionVC, @selector(model));
    NSString *awemeID = DKVideoQualityAwemeID(resolvedModel);
    DKSmartFeedScene scene = DKBridgeScene(interactionVC, ownerVC, resolvedModel);

    gDKActiveInteractionVC = interactionVC;
    gDKActiveFeedTable = table;
    gDKActiveFeedTableVC = ownerVC;
    gDKActiveAwemeModel = resolvedModel;
    gDKActiveAwemeID = [awemeID copy];
    gDKActiveScene = scene;
    return scene;
}

UIViewController *DKFeedPagingLastObservedPage(void) {
    return NSThread.isMainThread ? gDKActiveInteractionVC : nil;
}

NSString *DKFeedPagingCurrentAwemeID(void) {
    if (!NSThread.isMainThread) return nil;
    UIViewController *vc = gDKActiveInteractionVC;
    if (vc) {
        id liveModel = DKFilterObject(vc, @selector(model));
        NSString *liveID = DKVideoQualityAwemeID(liveModel);
        if (liveID.length) return liveID;
    }
    return gDKActiveAwemeID;
}

id DKFeedPagingCurrentAwemeModel(void) {
    if (!NSThread.isMainThread) return nil;
    UIViewController *vc = gDKActiveInteractionVC;
    if (vc) {
        id liveModel = DKFilterObject(vc, @selector(model));
        if (liveModel) return liveModel;
    }
    return gDKActiveAwemeModel;
}

DKSmartFeedScene DKFeedPagingCurrentScene(void) {
    return gDKActiveScene;
}

static BOOL DKBridgeWindowHasModalOverlay(UIWindow *window, UIViewController *ownerVC) {
    if (!window) return YES;
    // 检查控制器链是否被模态弹层（分享、长按菜单、系统弹窗、设置页等）遮盖。
    for (UIViewController *vc = ownerVC; vc; vc = vc.parentViewController) {
        UIViewController *presented = vc.presentedViewController;
        if (presented && !presented.isBeingDismissed) return YES;
    }
    UIViewController *rootPresented = window.rootViewController.presentedViewController;
    if (rootPresented && !rootPresented.isBeingDismissed) return YES;

    // 检查窗口顶层是否存在可见的 DUXContentSheet / 分享面板 / 长按面板视图。
    Class duxSheet = NSClassFromString(@"DUXContentSheet");
    Class sharePanel = NSClassFromString(@"AWESharePanelContainerViewController");
    Class longPressVC = NSClassFromString(@"AWEVideoLongPressPanelViewController");
    for (UIView *sub in window.subviews) {
        if (sub.hidden || sub.alpha <= 0.01) continue;
        UIViewController *vc = DKBridgeOwningController(sub);
        if ((duxSheet && [vc isKindOfClass:duxSheet])
            || (sharePanel && [vc isKindOfClass:sharePanel])
            || (longPressVC && [vc isKindOfClass:longPressVC])) {
            return YES;
        }
    }
    return NO;
}

BOOL DKFeedPagingHasBlockingUI(UIViewController *interactionVC, NSString **outReason) {
    if (!NSThread.isMainThread) {
        if (outReason) *outReason = @"off_main_thread";
        return YES;
    }
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        if (outReason) *outReason = @"app_not_active";
        return YES;
    }
    UIViewController *vc = interactionVC ?: gDKActiveInteractionVC;
    UIView *view = vc.viewIfLoaded;
    UIWindow *window = view.window;
    if (!vc || !view || !window || window.hidden || window.alpha <= 0.01) {
        if (outReason) *outReason = @"view_not_in_window";
        return YES;
    }
    if (DKFilterBool(vc, @selector(isPreload))) {
        if (outReason) *outReason = @"preload_cell";
        return YES;
    }
    if (DKFilterMethod(object_getClass(vc), @selector(isDisplaying), "B", @[])
        && !DKFilterBool(vc, @selector(isDisplaying))) {
        if (outReason) *outReason = @"not_displaying";
        return YES;
    }
    if (DKCommentFullPanelOnScreen() || DKSmartCleanCommentIsActiveInWindow(window)
        || DKFilterBool(vc, @selector(isCommentVCShowing))) {
        if (outReason) *outReason = @"comment_open";
        return YES;
    }
    if (DKFilterBool(vc, @selector(isSlidingPorgressSlider))) {
        if (outReason) *outReason = @"progress_sliding";
        return YES;
    }
    UIViewController *ownerVC = nil;
    UITableView *table = DKBridgeTableForInteraction(vc, &ownerVC);
    if (!table || !table.window || !table.isScrollEnabled) {
        if (outReason) *outReason = @"table_unavailable";
        return YES;
    }
    if (table.isDragging || table.isTracking || table.isDecelerating
        || DKVideoSwitchSpeedIsAnimatingTable(table)) {
        if (outReason) *outReason = @"user_scrolling";
        return YES;
    }
    UIGestureRecognizerState panState = table.panGestureRecognizer.state;
    if (panState == UIGestureRecognizerStateBegan || panState == UIGestureRecognizerStateChanged) {
        if (outReason) *outReason = @"user_pan_active";
        return YES;
    }
    if (DKBridgeWindowHasModalOverlay(window, ownerVC ?: vc)) {
        if (outReason) *outReason = @"modal_or_sheet_open";
        return YES;
    }
    return NO;
}

static NSIndexPath *DKBridgeCurrentIndexPath(UITableView *table, UIViewController *interactionVC) {
    if (!table) return nil;
    UIView *cellView = interactionVC.viewIfLoaded;
    for (UIView *node = cellView; node && node != table; node = node.superview) {
        if ([node isKindOfClass:UITableViewCell.class]) {
            NSIndexPath *path = [table indexPathForCell:(UITableViewCell *)node];
            if (path) return path;
            break;
        }
    }
    CGPoint center = CGPointMake(CGRectGetMidX(table.bounds), table.contentOffset.y + CGRectGetHeight(table.bounds) * 0.5);
    NSIndexPath *atCenter = [table indexPathForRowAtPoint:center];
    if (atCenter) return atCenter;
    return table.indexPathsForVisibleRows.firstObject;
}

static BOOL DKBridgeInvokeNativeNext(UIViewController *ownerVC, UITableView *table, NSIndexPath *currentPath, NSInteger totalRows) {
    // 1. 优先尝试宿主表控制器上 ABI 签名为 void (self, _cmd) 的原生翻页方法。
    if (ownerVC) {
        static NSArray<NSString *> *candidates;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            candidates = @[ @"scrollToNextVideo", @"autoScrollToNextVideo", @"autoPlayNextVideo", @"playNextVideo" ];
        });
        for (NSString *name in candidates) {
            SEL sel = NSSelectorFromString(name);
            if (DKFilterMethod(object_getClass(ownerVC), sel, "v", @[])) {
                @try {
                    ((void (*)(id, SEL))objc_msgSend)(ownerVC, sel);
                    gDKBridgeNativeMethodHits++;
                    gDKBridgeLastMethod = name;
                    return YES;
                } @catch (__unused NSException *exception) {}
            }
        }
    }

    // 2. 兜底使用真实原生 UITableView 滚动到下一行（不模拟手指触摸，不破坏预加载与复用）。
    if (!table || !currentPath || currentPath.row + 1 >= totalRows) return NO;
    NSIndexPath *nextPath = [NSIndexPath indexPathForRow:currentPath.row + 1 inSection:currentPath.section];
    if (nextPath.section >= [table numberOfSections]
        || nextPath.row >= [table numberOfRowsInSection:nextPath.section]) {
        return NO;
    }
    [table scrollToRowAtIndexPath:nextPath atScrollPosition:UITableViewScrollPositionTop animated:YES];
    gDKBridgeTableScrollHits++;
    gDKBridgeLastMethod = @"tableView.scrollToRowAtIndexPath";
    return YES;
}

void DKFeedPagingScheduleExecution(DKFeedPagingTicket *ticket,
                                   UIViewController *interactionVC,
                                   void (^completion)(BOOL executed, DKFeedPagingStopReason stopReason)) {
    if (!ticket) {
        if (completion) completion(NO, DKFeedPagingStopReasonDisabled);
        return;
    }
    __weak UIViewController *weakVC = interactionVC ?: gDKActiveInteractionVC;
    DKFeedPagingTicket *snapshot = [ticket copy];
    dispatch_block_t run = ^{
        UIViewController *vc = weakVC;
        NSString *blockReason = nil;
        if (!vc || DKPBBlocksPaging(snapshot.awemeID) || DKFeedPagingHasBlockingUI(vc, &blockReason)) {
            BOOL cancelledActive = [[DKFeedPagingArbiter shared] cancelTicketIfMatching:snapshot
                                                                                 reason:DKFeedPagingStopReasonGuardBlocked
                                                                  resetConsecutiveSkips:NO];
            if (cancelledActive) {
                gDKBridgeBlockedCount++;
                gDKBridgeLastBlockReason = blockReason ?: @"controller_gone";
            }
            if (completion) {
                completion(NO, cancelledActive ? DKFeedPagingStopReasonGuardBlocked : DKFeedPagingStopReasonStaleSession);
            }
            return;
        }
        UIViewController *ownerVC = nil;
        UITableView *table = DKBridgeTableForInteraction(vc, &ownerVC);
        NSIndexPath *currentPath = DKBridgeCurrentIndexPath(table, vc);
        NSInteger currentRow = currentPath ? currentPath.row : -1;
        NSInteger totalRows = (table && currentPath && currentPath.section < [table numberOfSections])
            ? [table numberOfRowsInSection:currentPath.section] : -1;

        DKFeedPagingStopReason reason = DKFeedPagingStopReasonNone;
        if (![[DKFeedPagingArbiter shared] beginExecutionForTicket:snapshot
                                                        currentRow:currentRow
                                                         totalRows:totalRows
                                                         outReason:&reason]) {
            gDKBridgeBlockedCount++;
            gDKBridgeLastBlockReason = DKFeedPagingStopReasonName(reason);
            if (completion) completion(NO, reason);
            return;
        }

        BOOL ok = DKBridgeInvokeNativeNext(ownerVC, table, currentPath, totalRows);
        [[DKFeedPagingArbiter shared] finishExecutionSuccess:ok];
        if (ok) {
            gDKBridgeExecutedCount++;
            if (completion) completion(YES, DKFeedPagingStopReasonNone);
        } else {
            gDKBridgeBlockedCount++;
            gDKBridgeLastBlockReason = @"no_next_target";
            if (completion) completion(NO, DKFeedPagingStopReasonNoNextTarget);
        }
    };

    if (snapshot.delaySeconds <= 0.001) {
        dispatch_async(dispatch_get_main_queue(), run);
    } else {
        int64_t delta = (int64_t)(snapshot.delaySeconds * (double)NSEC_PER_SEC);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delta), dispatch_get_main_queue(), run);
    }
}

NSString *DKFeedPagingBridgeDiagnostics(void) {
    DKFeedPagingArbiter *arbiter = [DKFeedPagingArbiter shared];
    return [NSString stringWithFormat:
        @"当前作品=%@ 场景=%@ 会话=%lu 代际=%lu 连续跳过=%lu/%lu\n"
        @"翻页执行=%lu（原生接口=%lu 列表滚动=%lu 最近方式=%@）阻断=%lu（最近原因=%@ 最后停止=%@）\n",
        arbiter.currentAwemeID ?: @"(无)",
        DKSmartFeedSceneTitle(arbiter.currentScene),
        (unsigned long)arbiter.currentSessionID,
        (unsigned long)arbiter.currentGeneration,
        (unsigned long)arbiter.consecutiveSkipCount,
        (unsigned long)arbiter.maxConsecutiveSkips,
        (unsigned long)gDKBridgeExecutedCount,
        (unsigned long)gDKBridgeNativeMethodHits,
        (unsigned long)gDKBridgeTableScrollHits,
        gDKBridgeLastMethod,
        (unsigned long)gDKBridgeBlockedCount,
        gDKBridgeLastBlockReason,
        DKFeedPagingStopReasonName(arbiter.lastStopReason)];
}
