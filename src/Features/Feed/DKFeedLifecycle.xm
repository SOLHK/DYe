// 同一宿主事件只有一个展示入口。不会吞掉原生调用，分页驱动仍独立处理减速和中断。
#import "DKFeedLifecycle.h"
#import "DKHDRControls.h"
#import "DKContentFilter.h"
#import "DKFeedPagingArbiter.h"
#import "DKInstagramPlayerControls.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKInstagramStyle.h"
#import "DKPlaybackClean.h"
#import "DKProgressOffset.h"
#import "DKSmartClean.h"
#import "DKSmartPlayback.h"
#import "DKVideoFullscreen.h"
#import "DKVideoSwitchSpeed.h"
#import "DKVideoQualityRuntime.h"
#import "DouyinHeaders.h"

%group DKFeedModel
%hook AWEPlayInteractionViewController
- (void)setModel:(id)model {
    DKHDREnd(self);
    DKInsPrepareAuthorForBinding(self, model);
    DKSmartFeedResetPresentation(self);
    @try {
        %orig;
    } @finally {
        if (model) DKInsBindPendingInteractionModel(self, nil);
    }
    if (model) DKInsSyncAuthorOverlay(self, YES);
    DKInsPrepareRightRail(self, NO);
    DKInsSyncScrimForInteraction(self);
    DKProgressOffsetHandlePageContentBind(self, YES);
    DKSmartCleanPageDidSwitchWork(self, DKVideoQualityAwemeID(model));
    DKInsPlayerNotifyWorkSwitched(self, model);
    if (self.isDisplaying) {
        DKSmartCleanPlaybackDidChange(self, YES);
        if (model) DKHDRAppear(self);
    }
}
%end
%end

%group DKFeedWillDisplay
%hook AWEPlayInteractionViewController
- (void)willDisplay {
    DKInsPrepareAuthorForBinding(self, nil);
    %orig;
    DKSmartFeedEvaluatePresentation(self, NO);
    DKInsSyncAuthorOverlay(self, YES);
    DKInsPrepareRightRail(self, YES);
    DKInsSyncScrimForInteraction(self);
    DKProgressOffsetHandlePageContentBind(self, NO);
}
%end
%end

static void DKFeedPageVisible(AWEPlayInteractionViewController *page) {
    DKSmartCleanPageDidAppear(page);
    DKInsPlayerNotifyPageAppear(page);
    DKHDRAppear(page);
}

%group DKFeedDidDisplay
%hook AWEPlayInteractionViewController
- (void)didDisplay {
    DKPBWillDisplayWork(self);
    %orig;
    DKInsSyncAuthorOverlay(self, YES);
    DKInsSyncScrimForInteraction(self);
    DKFeedPageVisible(self);
}
%end
%end

%group DKFeedPage
%hook AWEPlayInteractionViewController
- (void)viewDidLoad {
    %orig;
    DKInsSyncScrimForInteraction(self);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKInsSyncAuthorOverlay(self, NO);
    DKInsSyncScrimForInteraction(self);
    DKProgressOffsetPreparePageBeforeDisplay(self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKSmartFeedEvaluatePresentation(self, YES);
    DKInsSyncAuthorOverlay(self, NO);
    DKFeedPageVisible(self);
}
- (void)viewWillDisappear:(BOOL)animated {
    DKHDREnd(self);
    DKSmartCleanPageDidDisappear(self);
    DKInsPlayerNotifyPageDisappear(self);
    [[DKFeedPagingArbiter shared] cancelPendingWithReason:DKFeedPagingStopReasonStaleSession resetConsecutiveSkips:NO];
    %orig;
}
- (void)viewWillLayoutSubviews {
    DKPinFeedHUDView(self.viewIfLoaded, NO);
    %orig;
}
- (void)viewDidLayoutSubviews {
    DKPinFeedHUDView(self.viewIfLoaded, NO);
    %orig;
    // 原生布局可能覆盖 HUD 高度，先校正再让各模块按同一尺寸测量。
    DKPinFeedHUDView(self.viewIfLoaded, YES);
    DKInsLayoutBoundAuthor(self);
    DKInsSyncScrimForInteraction(self);
    DKProgressOffsetLayoutPage(self);
    DKSmartCleanQuickClearPageDidLayout(self);
    DKPlaybackRecognitionDidLayout(self);
    DKHUDStatusBarCoverSync(self);
}
%end
%end

static void DKFeedScrollSettled(AWEFeedTableViewController *owner, UIScrollView *scroll) {
    UITableView *table = owner.tableView;
    if (table == scroll) {
        // UIKit can signal the end of deceleration while the custom glide
        // still owns this table. Only the final landing should refresh the HUD.
        if (DKVideoSwitchSpeedIsAnimatingTable(table)) return;
        DKProgressOffsetFeedDidScroll(table, YES);
    }
    // Defer non-visual avatar prewarm & smart-clean transition sweep off the critical player-commit VSync frame;
    // skip if the user already started a new consecutive swipe before the next main-queue turn.
    __weak AWEFeedTableViewController *weakOwner = owner;
    __weak UIScrollView *weakScroll = scroll;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIScrollView *strongScroll = weakScroll;
        if (!strongScroll || strongScroll.dragging || strongScroll.decelerating
            || DKVideoSwitchSpeedIsAnimatingTable(strongScroll)) return;
        DKSmartCleanFeedSetTransitioning(strongScroll, NO);
        AWEFeedTableViewController *strongOwner = weakOwner;
        if (strongScroll.window && strongOwner.isViewLoaded && strongOwner.tableView == strongScroll) {
            DKInsScheduleAvatarPrewarm(strongOwner);
        }
    });
    if (table == scroll) DKHDRRebind();
}

%group DKFeedDrag
%hook AWEFeedTableViewController
- (void)scrollViewWillBeginDragging:(UIScrollView *)scroll {
    DKSmartCleanFeedSetTransitioning(scroll, YES);
    %orig;
    DKInstagramTopBarScrollWillBeginDragging(scroll);
}
- (void)scrollViewDidEndDragging:(UIScrollView *)scroll willDecelerate:(BOOL)decelerate {
    %orig;
    DKInstagramTopBarScrollDidEndDragging(scroll, decelerate);
    if (!decelerate) DKFeedScrollSettled(self, scroll);
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scroll {
    %orig;
    DKInstagramTopBarScrollDidEndDecelerating(scroll);
    DKFeedScrollSettled(self, scroll);
}
%end
%end

%group DKFeedScroll
%hook AWEFeedTableViewController
- (void)scrollViewDidScroll:(UIScrollView *)scroll {
    %orig;
    DKInstagramTopBarScrollDidScroll(scroll);
    if (scroll == self.tableView) DKProgressOffsetFeedDidScroll((UITableView *)scroll, NO);
}
%end
%end

%group DKFeedScrollAnimation
%hook AWEFeedTableViewController
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scroll {
    %orig;
    DKFeedScrollSettled(self, scroll);
}
%end
%end

%ctor {
    Class page = NSClassFromString(@"AWEPlayInteractionViewController");
    if (page) { %init(DKFeedPage); }
    if (DKFilterMethod(page, @selector(setModel:), "v", @[@"@"])) { %init(DKFeedModel); }
    if (DKFilterMethod(page, NSSelectorFromString(@"willDisplay"), "v", @[])) { %init(DKFeedWillDisplay); }
    if (DKFilterMethod(page, NSSelectorFromString(@"didDisplay"), "v", @[])) { %init(DKFeedDidDisplay); }

    Class feed = NSClassFromString(@"AWEFeedTableViewController");
    if (DKFilterMethod(feed, @selector(scrollViewWillBeginDragging:), "v", @[@"@"])
        && DKFilterMethod(feed, @selector(scrollViewDidEndDragging:willDecelerate:), "v", @[@"@", @"B"])
        && DKFilterMethod(feed, @selector(scrollViewDidEndDecelerating:), "v", @[@"@"])) {
        %init(DKFeedDrag);
    }
    if (DKFilterMethod(feed, @selector(scrollViewDidScroll:), "v", @[@"@"])) { %init(DKFeedScroll); }
    if (DKFilterMethod(feed, @selector(scrollViewDidEndScrollingAnimation:), "v", @[@"@"])) {
        %init(DKFeedScrollAnimation);
    }
}
