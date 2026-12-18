#import "DKSmartClean.h"
#import "DKSmartPlayback.h"
#import "DKInstagramPlayerControls.h"
#import "DKPlaybackClean.h"
#import "DKProfileSwipeWorks.h"
#import "DKInteractionAnimations.h"
#import "DKVideoSwitchSpeed.h"
#import "DKTabBarCollapse.h"
#import "DKContentFilter.h"
#import "DKVideoQualityRuntime.h"
#import "DouyinHeaders.h"

%group DKSmartCleanPageHooks
%hook AWEPlayInteractionViewController

- (void)viewDidLayoutSubviews {
    %orig;
    DKSmartCleanQuickClearPageDidLayout(self);
    DKPlaybackRecognitionDidLayout(self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKSmartCleanPageDidAppear(self);
    DKInsPlayerNotifyPageAppear(self);
}

- (void)viewWillDisappear:(BOOL)animated {
    DKSmartCleanPageDidDisappear(self);
    DKInsPlayerNotifyPageDisappear(self);
    %orig;
}

- (void)setModel:(id)model {
    %orig;
    DKSmartCleanPageDidSwitchWork(self, DKVideoQualityAwemeID(model));
    DKInsPlayerNotifyWorkSwitched(self, model);
    if (self.isDisplaying) DKSmartCleanPlaybackDidChange(self, YES);
}

%end
%end

%group DKSmartCleanPlaybackHooks
%hook AWEPlayInteractionViewController
- (void)onPlayerPause:(id)player {
    %orig;
    DKSmartCleanPagePlayerEvent(self, player, YES, NO);
    DKInsPlayerNotifyPause(self, player);
}

- (void)onPlayerStop:(id)player {
    %orig;
    DKSmartCleanPagePlayerEvent(self, player, YES, NO);
    DKInsPlayerNotifyPause(self, player);
}

- (void)onPlayerPlay:(id)player ifPlay:(BOOL)ifPlay {
    %orig;
    DKSmartCleanPagePlayerEvent(self, player, !ifPlay, NO);
    DKInsPlayerNotifyPlay(self, player, ifPlay);
}

%end
%end

%group DKSmartCleanReadbackHooks
%hook AWEPlayInteractionViewController
- (void)onPlayer:(id)player didChangePlaybackStateWithAction:(long long)action {
    %orig;
    DKSmartCleanPagePlayerEvent(self, player, NO, NO);
}

- (void)onPlayerDidReadyForDisplay:(id)player {
    %orig;
    DKSmartCleanPagePlayerEvent(self, player, NO, YES);
    DKInsPlayerNotifyReady(self, player);
}

%end
%end

%group DKSmartCleanShareHooks
%hook AWEPlayInteractionViewController
- (void)setSharePanelShowed:(BOOL)showed {
    %orig;
    DKSmartCleanPageSetOverlayActive(self, showed);
}

%end
%end

%group DKSmartCleanCellLifecycle
%hook AWEPlayInteractionViewController
- (void)didDisplay {
    %orig;
    DKSmartCleanPageDidAppear(self);
    DKInsPlayerNotifyPageAppear(self);
}
%end
%end

%group DKQuickClearFeedCells
%hook AWEFeedTableViewController
- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path {
    if (table == self.tableView) DKSmartCleanQuickClearCell(self, cell, YES);
    %orig;
    if (table == self.tableView) DKSmartCleanQuickClearCell(self, cell, YES);
}
- (void)tableView:(UITableView *)table didEndDisplayingCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path {
    if (table == self.tableView) DKSmartCleanQuickClearCell(self, cell, NO);
    %orig;
}
%end
%end

%group DKQuickClearLivePreview
%hook AWELiveNewPreStreamViewController
- (void)viewWillAppear:(BOOL)animated {
    DKSmartCleanQuickClearPageDidLayout(self);
    %orig;
    DKSmartCleanQuickClearPageDidLayout(self);
}
- (void)viewDidLayoutSubviews {
    %orig;
    DKSmartCleanQuickClearPageDidLayout(self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKSmartCleanQuickClearPageDidLayout(self);
    if ([self.parentViewController isKindOfClass:%c(AWEFeedTableViewController)])
        DKSmartCleanFeedOwnerDidSettle(self.parentViewController);
}
%end
%end

%group DKQuickClearLivePrepareDisplay
%hook AWELiveNewPreStreamViewController
- (void)prepareForDisplay {
    %orig;
    DKSmartCleanQuickClearPageDidLayout(self);
}
%end
%end

%group DKQuickClearLivePrepareElements
%hook AWELiveNewPreStreamViewController
- (void)prepareForElementsDisplay {
    %orig;
    DKSmartCleanQuickClearPageDidLayout(self);
}
%end
%end

%group DKQuickClearLivePageWillAppear
%hook AWELiveNewPreStreamViewController
- (void)pageWillAppear:(BOOL)animated {
    %orig;
    DKSmartCleanQuickClearPageDidLayout(self);
}
%end
%end

%group DKQuickClearLiveDecelEnd
%hook AWELiveNewPreStreamViewController
- (void)deceleratingEndToDisplay {
    %orig;
    DKSmartCleanQuickClearPageDidLayout(self);
}
%end
%end

%group DKQuickClearLiveSetAllElements
%hook AWELiveNewPreStreamViewController
- (void)setAllUIElementsHidden:(BOOL)hidden withAnimation:(BOOL)animated {
    if (!hidden && DKSmartCleanQuickClearIsClearedForPage(self)) {
        %orig(YES, NO);
        DKSmartCleanQuickClearPageDidLayout(self);
        return;
    }
    %orig;
    if (DKSmartCleanQuickClearIsClearedForPage(self)) DKSmartCleanQuickClearPageDidLayout(self);
}
%end
%end

%group DKQuickClearLiveCellHidden
%hook AWEFeedLiveStreamTableViewCell
- (void)setHidden:(BOOL)hidden {
    if (!hidden) DKSmartCleanQuickClearHideViewTree(self.contentView);
    %orig;
}
%end
%end

%group DKQuickClearLiveCellPrepare
%hook AWEFeedLiveStreamTableViewCell
- (void)prepareForDisplay {
    %orig;
    DKSmartCleanQuickClearHideViewTree(self.contentView);
}
%end
%end

%group DKQuickClearLiveCellWillDisplay
%hook AWEFeedLiveStreamTableViewCell
- (void)willDisplay {
    DKSmartCleanQuickClearHideViewTree(self.contentView);
    %orig;
    DKSmartCleanQuickClearHideViewTree(self.contentView);
}
%end
%end

%group DKQuickClearLiveCellDidDisplay
%hook AWEFeedLiveStreamTableViewCell
- (void)didDisplay {
    %orig;
    DKSmartCleanQuickClearHideViewTree(self.contentView);
}
%end
%end

%group DKQuickClearLiveStreamView
%hook AWELivePreStreamView
- (void)didMoveToWindow {
    %orig;
    if (self.window) DKSmartCleanQuickClearHideViewTree(self);
}
- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (self.window) DKSmartCleanQuickClearHideViewTree(subview);
}
- (void)layoutSubviews {
    %orig;
    if (self.window) DKSmartCleanQuickClearHideViewTree(self);
}
%end
%end

%group DKSmartCleanFeedLifecycle
%hook AWEFeedTableViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKSmartCleanFeedOwnerDidSettle(self);
    DKNativeAutoPlayFeedDidAppear(self.tableView);
}
- (void)viewDidDisappear:(BOOL)animated {
    DKSmartCleanQuickClearFeedDidDisappear(self);
    %orig;
}
- (void)setDidDisplayFeedCell:(id)cell {
    %orig;
    if (cell) DKSmartCleanFeedOwnerDidSettle(self);
}
%end
%end

%group DKSmartCleanPlayerReplacement
%hook AWEDPlayerViewController_Merge
- (void)setPlayerViewController:(id)video {
    %orig;
    DKSmartCleanPlayerControllerDidChange(self, NO, NO);
}
%end
%end

%group DKSmartCleanLeafPlayback
%hook AWEPlayVideoViewController
- (void)playStatusDidChangeForIsPlaying:(BOOL)playing loop:(BOOL)loop {
    %orig;
    DKSmartCleanPlayerControllerDidChange(self, !playing, NO);
    DKInsPlayerNotifyControllerChanged(self, !playing);
}
- (void)setIsReadyForDisplay:(BOOL)ready {
    %orig;
    DKSmartCleanPlayerControllerDidChange(self, NO, ready);
}
- (void)setIsPlayerInStall:(BOOL)stalled {
    %orig;
    DKSmartCleanPlayerControllerDidChange(self, stalled, NO);
}
%end
%end

// Observe delivered touch phases without adding a recognizer, changing the hit
// view, or synthesizing a second action. Let the host finish its tap / pause /
// like / scroll callbacks before starting a fresh idle interval on finger-up.
%group DKSmartCleanTouchHooks
%hook UIWindow
- (void)sendEvent:(UIEvent *)event {
    DKVideoSwitchSpeedObserveWindowEvent(self, event, NO);
    DKInteractionObserveTouches(self, event);
    BOOL ended = NO;
    if (event.type == UIEventTypeTouches && DKSmartCleanEnabled()
        && DKSmartCleanTracksWindow(self)) {
        BOOL touching = NO, boundary = NO;
        for (UITouch *touch in [event touchesForWindow:self]) {
            UITouchPhase phase = touch.phase;
            BOOL finished = phase == UITouchPhaseEnded || phase == UITouchPhaseCancelled;
            boundary |= phase == UITouchPhaseBegan || finished;
            touching |= !finished;
        }
        if (boundary && touching) DKSmartCleanWindowSetTouching(self, YES);
        ended = boundary && !touching;
    }
    %orig;
    if (ended) DKSmartCleanWindowSetTouching(self, NO);
    DKVideoSwitchSpeedObserveWindowEvent(self, event, YES);
    DKProfileSwipeObserveWindowEvent(self, event);
    DKTabBarCollapseObserveContact(self, event);
}
%end
%end

// The feed delegate delivers both dragged and animated scrolling completions.
%group DKSmartCleanScrollHooks
%hook AWEFeedTableViewController

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    DKSmartCleanFeedSetTransitioning(scrollView, YES);
    %orig;
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    %orig;
    if (!decelerate) DKSmartCleanFeedSetTransitioning(scrollView, NO);
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    %orig;
    DKSmartCleanFeedSetTransitioning(scrollView, NO);
}

- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView {
    %orig;
    DKSmartCleanFeedSetTransitioning(scrollView, NO);
}
%end
%end

%group DKSmartCleanPanelHooks
%hook AWEVideoLongPressPanelViewController
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    DKSmartCleanPlaybackEnvironmentDidChange();
}
%end
%end

%ctor {
    // Window touches also drive interaction feedback, independently of the player ABI.
    %init(DKSmartCleanTouchHooks);
    Class page = NSClassFromString(@"AWEPlayInteractionViewController");
    if (page && DKFilterMethod(page, @selector(setModel:), "v", @[@"@"])) {
        %init(DKSmartCleanPageHooks);
    }
    if (DKFilterMethod(page, NSSelectorFromString(@"onPlayerPause:"), "v", @[@"@"])
        && DKFilterMethod(page, NSSelectorFromString(@"onPlayerStop:"), "v", @[@"@"])
        && DKFilterMethod(page, NSSelectorFromString(@"onPlayerPlay:ifPlay:"), "v", @[@"@", @"B"])) {
        %init(DKSmartCleanPlaybackHooks);
    }
    if (DKFilterMethod(page, NSSelectorFromString(@"onPlayer:didChangePlaybackStateWithAction:"), "v", @[@"@", @"q"])
        && DKFilterMethod(page, NSSelectorFromString(@"onPlayerDidReadyForDisplay:"), "v", @[@"@"])) {
        %init(DKSmartCleanReadbackHooks);
    }
    if (DKFilterMethod(page, NSSelectorFromString(@"setSharePanelShowed:"), "v", @[@"B"])) {
        %init(DKSmartCleanShareHooks);
    }
    if (DKFilterMethod(page, NSSelectorFromString(@"didDisplay"), "v", @[])) {
        %init(DKSmartCleanCellLifecycle);
    }
    Class merge = NSClassFromString(@"AWEDPlayerViewController_Merge");
    if (DKFilterMethod(merge, NSSelectorFromString(@"setPlayerViewController:"), "v", @[@"@"])) {
        %init(DKSmartCleanPlayerReplacement);
    }
    Class video = NSClassFromString(@"AWEPlayVideoViewController");
    if (DKFilterMethod(video, NSSelectorFromString(@"playStatusDidChangeForIsPlaying:loop:"), "v", @[@"B", @"B"])
        && DKFilterMethod(video, NSSelectorFromString(@"setIsReadyForDisplay:"), "v", @[@"B"])
        && DKFilterMethod(video, NSSelectorFromString(@"setIsPlayerInStall:"), "v", @[@"B"])) {
        %init(DKSmartCleanLeafPlayback);
    }
    Class tableOwner = NSClassFromString(@"AWEFeedTableViewController");
    if ([tableOwner instancesRespondToSelector:@selector(tableView:willDisplayCell:forRowAtIndexPath:)]
        && [tableOwner instancesRespondToSelector:@selector(tableView:didEndDisplayingCell:forRowAtIndexPath:)]) {
        %init(DKQuickClearFeedCells);
    }
    Class livePreview = NSClassFromString(@"AWELiveNewPreStreamViewController");
    if (livePreview) {
        %init(DKQuickClearLivePreview);
        if (DKFilterMethod(livePreview, NSSelectorFromString(@"prepareForDisplay"), "v", @[])) {
            %init(DKQuickClearLivePrepareDisplay);
        }
        if (DKFilterMethod(livePreview, NSSelectorFromString(@"prepareForElementsDisplay"), "v", @[])) {
            %init(DKQuickClearLivePrepareElements);
        }
        if (DKFilterMethod(livePreview, NSSelectorFromString(@"pageWillAppear:"), "v", @[@"B"])) {
            %init(DKQuickClearLivePageWillAppear);
        }
        if (DKFilterMethod(livePreview, NSSelectorFromString(@"deceleratingEndToDisplay"), "v", @[])) {
            %init(DKQuickClearLiveDecelEnd);
        }
        if (DKFilterMethod(livePreview, NSSelectorFromString(@"setAllUIElementsHidden:withAnimation:"), "v", @[@"B", @"B"])) {
            %init(DKQuickClearLiveSetAllElements);
        }
    }
    Class liveCell = NSClassFromString(@"AWEFeedLiveStreamTableViewCell");
    if (liveCell) {
        %init(DKQuickClearLiveCellHidden);
        if (DKFilterMethod(liveCell, NSSelectorFromString(@"prepareForDisplay"), "v", @[])) {
            %init(DKQuickClearLiveCellPrepare);
        }
        if (DKFilterMethod(liveCell, NSSelectorFromString(@"willDisplay"), "v", @[])) {
            %init(DKQuickClearLiveCellWillDisplay);
        }
        if (DKFilterMethod(liveCell, NSSelectorFromString(@"didDisplay"), "v", @[])) {
            %init(DKQuickClearLiveCellDidDisplay);
        }
    }
    if (NSClassFromString(@"AWELivePreStreamView")) {
        %init(DKQuickClearLiveStreamView);
    }
    if (DKFilterMethod(tableOwner, NSSelectorFromString(@"setDidDisplayFeedCell:"), "v", @[@"@"])) {
        %init(DKSmartCleanFeedLifecycle);
    }
    if (DKFilterMethod(tableOwner, @selector(scrollViewWillBeginDragging:), "v", @[@"@"])
        && DKFilterMethod(tableOwner, @selector(scrollViewDidEndDragging:willDecelerate:), "v", @[@"@", @"B"])
        && DKFilterMethod(tableOwner, @selector(scrollViewDidEndDecelerating:), "v", @[@"@"])
        && DKFilterMethod(tableOwner, @selector(scrollViewDidEndScrollingAnimation:), "v", @[@"@"])) {
        %init(DKSmartCleanScrollHooks);
    }
    if (NSClassFromString(@"AWEVideoLongPressPanelViewController")) {
        %init(DKSmartCleanPanelHooks);
    }
}
