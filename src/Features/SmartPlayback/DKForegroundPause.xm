// Bind only on a real background transition. Inactive alerts and Control Center never arm this gate.
#import "DKSmartPlayback.h"
#import "DKPlaybackSession.h"
#import "DKContentFilter.h"
#import "DKAwemeMedia.h"
#import "DKVideoQualityRuntime.h"
#import "DKDiagnosticRecorder.h"
#import "DKInstagramPlayerControls.h"

static __weak AWEPlayVideoViewController *gGuardLeaf;
static __weak AWEPlayVideoViewController *gLeavingLeaf;
static NSString *gLeavingWork;
static __weak UIViewController *gGuardMerge, *gGuardPage;
static __weak UIScene *gGuardScene;
static __weak id gGuardDecoder;
static NSString *gGuardWork;
static DKReturnGuard gGuard;

static void DKPBDisarm(void) {
    gGuardLeaf = nil;
    gGuardMerge = nil;
    gGuardPage = nil;
    gGuardDecoder = nil;
    gGuardScene = nil;
    gGuardWork = nil;
    DKReturnRelease(&gGuard);
}

void DKPBForgetGuard(AWEPlayVideoViewController *vc) {
    if (vc && vc == gGuardLeaf) DKPBDisarm();
}

void DKPBWillDisplayWork(UIViewController *page) {
    if (!gGuard.returning || page.viewIfLoaded.window.windowScene != gGuardScene) return;
    NSString *work = DKVideoQualityAwemeID(DKFilterObject(page, @selector(model)));
    if (work.length && ![work isEqual:gGuardWork]) DKPBDisarm();
}

void DKPBCheckForegroundOptions(void) {
    if (!gGuardWork) return;
    AWEPlayVideoViewController *selected = DKPBSelectedLeaf(nil);
    if (!gGuardLeaf || ![DKSmartPlaybackEngine shared].keepsPausedOnReturn ||
        ![gGuardWork isEqual:DKVideoQualityAwemeID(DKFilterObject(gGuardLeaf, @selector(model)))] ||
        (selected && selected != gGuardLeaf && selected.viewIfLoaded.window.windowScene == gGuardScene))
        DKPBDisarm();
}

BOOL DKPBHeld(AWEPlayVideoViewController *vc) {
    if (!vc || vc != gGuardLeaf || !gGuardWork) return NO;
    if (!NSThread.isMainThread) return gGuard.returning || !gGuard.backgroundAudio;
    if (gGuardMerge != vc.parentViewController || ![gGuardWork isEqual:DKVideoQualityAwemeID(DKFilterObject(vc, @selector(model)))]) return NO;
    return DKReturnBlocks(gGuard, YES, gGuardScene.activationState == UISceneActivationStateBackground);
}

BOOL DKPBReturnHeldOnPage(UIViewController *page) {
    return gGuard.returning && page && page == gGuardPage && DKPBHeld(gGuardLeaf)
        && [gGuardWork isEqual:DKVideoQualityAwemeID(DKFilterObject(page, @selector(model)))];
}

void DKPBUserPlay(UIViewController *page) {
    if (!gGuardWork || !page || (page != gGuardMerge && page != gGuardPage && page != gGuardLeaf)) return;
    if (DKPBHeld(gGuardLeaf) && UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
        DKDiagnosticRecordVideoEvent(@"foreground_user_play", nil, nil);
        DKPBDisarm();
    }
}

static void DKPBArm(UIScene *scene) {
    if (![DKSmartPlaybackEngine shared].keepsPausedOnReturn) return;
    AWEPlayVideoViewController *vc = DKPBSelectedLeaf(nil);
    // The feed can mark its HUD as no longer displaying before didEnterBackground.
    if (!vc && gLeavingLeaf.viewIfLoaded.window &&
        [gLeavingWork isEqual:DKVideoQualityAwemeID(DKFilterObject(gLeavingLeaf, @selector(model)))]) vc = gLeavingLeaf;
    if (!vc || (scene && vc.viewIfLoaded.window.windowScene != scene)) return;
    id model = DKFilterObject(vc, @selector(model));
    NSString *work = DKVideoQualityAwemeID(model);
    if (!work.length || DKFilterIsLive(model) || DKAwemeIsPhotoPost(model)
        || DKFilterSpecialCard(model, NULL) || DKFilterIsArticle(model)) return;
    if (gGuardLeaf == vc && [work isEqual:gGuardWork] && !gGuard.returning) return;
    DKPBDisarm();
    gGuardLeaf = vc;
    gGuardWork = work;
    gGuardMerge = vc.parentViewController;
    gGuardScene = vc.viewIfLoaded.window.windowScene;
    gGuardDecoder = DKFilterObject(vc, @selector(playerController));
    for (UIViewController *candidate in gGuardMerge.parentViewController.childViewControllers) {
        if (DKFilterIsClass(candidate, @"AWEPlayInteractionViewController")) { gGuardPage = candidate; break; }
    }
    DKReturnArm(&gGuard, DKFilterBool(vc, @selector(enableBackgroundPlay)));
    [[DKFeedPagingArbiter shared] cancelPendingWithReason:DKFeedPagingStopReasonGuardBlocked resetConsecutiveSkips:NO];
    DKDiagnosticRecordVideoEvent(@"foreground_armed", nil, @{@"background_audio":@(gGuard.backgroundAudio)});
}

void DKPBEnforceReturn(AWEPlayVideoViewController *vc) {
    if (!gGuard.returning || !DKPBHeld(vc)) return;
    gGuardDecoder = DKFilterObject(vc, @selector(playerController));
    AWEDPlayerViewController_Merge *merge = (AWEDPlayerViewController_Merge *)gGuardMerge;
    if (merge.isPlaying || DKFilterBool(vc, @selector(isPlaying))) [merge pause];
    // A return hold is scoped to this page. Writing the host's click flag here
    // carries user-pause state across reused cells and suppresses the next play.
    if (gGuardPage) DKInsPlayerNotifyPause(gGuardPage, merge);
}

static void DKPBReturn(UIScene *scene) {
    if (!gGuardWork || (scene && scene != gGuardScene)) return;
    DKPBCheckForegroundOptions();
    if (!gGuardLeaf) return;
    BOOL first = !gGuard.returning;
    if (!first && UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    gGuard.returning = YES;
    DKPBEnforceReturn(gGuardLeaf);
    if (first && DKPBHeld(gGuardLeaf)) DKDiagnosticRecordVideoEvent(@"foreground_held", nil, nil);
}

%group DKPBLeafGuard
%hook AWEPlayVideoViewController
- (BOOL)forbidResumePlayFromBackground { if (DKPBHeld(self)) return YES; return %orig; }
- (BOOL)videoShouldPlay { if (DKPBHeld(self)) return NO; return %orig; }
- (BOOL)play { if (DKPBHeld(self)) return NO; return %orig; }
- (void)resumePlayVideo { if (!DKPBHeld(self)) %orig; }
- (void)playOrResumeVideo:(NSInteger)source { if (!DKPBHeld(self)) %orig; }
- (void)onApplicationWillEnterForeground {
    if (self == gGuardLeaf) DKPBReturn(nil);
    %orig;
}
%end
%end

%group DKPBMergeGuard
%hook AWEDPlayerViewController_Merge
- (BOOL)forbidResumePlayFromBackground { if (self == gGuardMerge && DKPBHeld(gGuardLeaf)) return YES; return %orig; }
- (BOOL)videoShouldPlay { if (self == gGuardMerge && DKPBHeld(gGuardLeaf)) return NO; return %orig; }
- (BOOL)play { if (self == gGuardMerge && DKPBHeld(gGuardLeaf)) return NO; return %orig; }
- (void)playOrResumeVideo:(NSInteger)source { if (self != gGuardMerge || !DKPBHeld(gGuardLeaf)) %orig; }
- (void)onPlayerSingleClick:(BOOL)value { DKPBUserPlay(self); %orig; }
%end
%end

%group DKPBClickGuard
%hook AWEPlayInteractionViewController
- (BOOL)onVideoPlayerViewSingleClicked:(id)gesture { DKPBUserPlay(self); return %orig; }
%end
%end

static BOOL DKPBBlockDecoder(id decoder) {
    return decoder == gGuardDecoder && DKPBHeld(gGuardLeaf) &&
        (!NSThread.isMainThread || decoder == DKFilterObject(gGuardLeaf, @selector(playerController)));
}

%group DKPBDecoderGuard
%hook AWEVideoPlayerController
- (void)play {
    if (!DKPBBlockDecoder(self)) %orig;
}
%end
%end

%group DKPBSimGuard
%hook BDSimMediaPlayer
- (void)play {
    if (!DKPBBlockDecoder(self)) %orig;
}
- (void)playOpt:(BOOL)option {
    if (!DKPBBlockDecoder(self)) %orig;
}
%end
%end

%ctor {
    Class leaf = NSClassFromString(@"AWEPlayVideoViewController");
    Class merge = NSClassFromString(@"AWEDPlayerViewController_Merge");
    if (DKFilterMethod(leaf, @selector(forbidResumePlayFromBackground), "B", @[])
        && DKFilterMethod(leaf, @selector(videoShouldPlay), "B", @[]) && DKFilterMethod(leaf, @selector(play), "B", @[])
        && DKFilterMethod(leaf, @selector(playOrResumeVideo:), "v", @[@"q"])
        && DKFilterMethod(leaf, @selector(resumePlayVideo), "v", @[])
        && DKFilterMethod(leaf, @selector(onApplicationWillEnterForeground), "v", @[])) { %init(DKPBLeafGuard); }
    if (DKFilterMethod(merge, @selector(forbidResumePlayFromBackground), "B", @[])
        && DKFilterMethod(merge, @selector(videoShouldPlay), "B", @[]) && DKFilterMethod(merge, @selector(play), "B", @[])
        && DKFilterMethod(merge, @selector(playOrResumeVideo:), "v", @[@"q"])
        && DKFilterMethod(merge, @selector(onPlayerSingleClick:), "v", @[@"B"])) { %init(DKPBMergeGuard); }
    if (DKFilterMethod(NSClassFromString(@"AWEPlayInteractionViewController"), @selector(onVideoPlayerViewSingleClicked:), "B", @[@"@"])) {
        %init(DKPBClickGuard);
    }
    if (DKFilterMethod(NSClassFromString(@"AWEVideoPlayerController"), @selector(play), "v", @[])) { %init(DKPBDecoderGuard); }
    Class sim = NSClassFromString(@"BDSimMediaPlayer");
    if (DKFilterMethod(sim, @selector(play), "v", @[]) &&
        DKFilterMethod(sim, @selector(playOpt:), "v", @[@"B"])) { %init(DKPBSimGuard); }
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        if (![DKSmartPlaybackEngine shared].keepsPausedOnReturn) return;
        gLeavingLeaf = DKPBSelectedLeaf(nil);
        gLeavingWork = DKVideoQualityAwemeID(DKFilterObject(gLeavingLeaf, @selector(model)));
    }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        gLeavingLeaf = nil;
        gLeavingWork = nil;
        DKPBReturn(nil);
    }];
    for (NSString *name in @[UISceneDidEnterBackgroundNotification, UIApplicationDidEnterBackgroundNotification]) {
        [nc addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            DKPBArm([n.object isKindOfClass:UIScene.class] ? n.object : nil);
        }];
    }
    for (NSString *name in @[UISceneWillEnterForegroundNotification, UIApplicationWillEnterForegroundNotification]) {
        [nc addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            DKPBReturn([n.object isKindOfClass:UIScene.class] ? n.object : nil);
        }];
    }
}
