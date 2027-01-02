// Bind only on a real background transition. Inactive alerts and Control Center never arm this gate.
#import <objc/message.h>
#import "DKSmartPlayback.h"
#import "DKPlaybackSession.h"
#import "DKContentFilter.h"
#import "DKAwemeMedia.h"
#import "DKVideoQualityRuntime.h"
#import "DKDiagnosticRecorder.h"

static __weak AWEPlayVideoViewController *gGuardLeaf;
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

void DKPBCheckForegroundOptions(void) {
    if (!gGuardWork) return;
    AWEPlayVideoViewController *selected = DKPBSelectedLeaf(nil);
    if (!gGuardLeaf || ![DKSmartPlaybackEngine shared].keepsPausedOnReturn ||
        (selected && selected != gGuardLeaf && selected.viewIfLoaded.window.windowScene == gGuardScene))
        DKPBDisarm();
}

BOOL DKPBHeld(AWEPlayVideoViewController *vc) {
    if (!vc || vc != gGuardLeaf || !gGuardWork) return NO;
    if (!NSThread.isMainThread) return gGuard.returning || !gGuard.backgroundAudio;
    if (gGuardMerge != vc.parentViewController || ![gGuardWork isEqual:DKVideoQualityAwemeID(DKFilterObject(vc, @selector(model)))]) return NO;
    return DKReturnBlocks(gGuard, YES, gGuardScene.activationState == UISceneActivationStateBackground);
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
    if (!vc || (scene && vc.viewIfLoaded.window.windowScene != scene)) return;
    id model = DKFilterObject(vc, @selector(model));
    NSString *work = DKVideoQualityAwemeID(model);
    if (!work.length || DKFilterIsLive(model) || DKAwemeIsPhotoPost(model)
        || DKFilterSpecialCard(model, NULL) || DKFilterIsArticle(model)) return;
    if (gGuardLeaf == vc && [work isEqual:gGuardWork] && !gGuard.returning) return;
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

static void DKPBReturn(UIScene *scene) {
    if (!gGuardWork || gGuard.returning || (scene && scene != gGuardScene)) return;
    DKPBCheckForegroundOptions();
    if (!gGuardLeaf) return;
    gGuard.returning = YES;
    // A continuous background audio session has no resume call. Stop it before foreground presentation.
    AWEDPlayerViewController_Merge *merge = (AWEDPlayerViewController_Merge *)gGuardMerge;
    if (DKPBHeld(gGuardLeaf)) {
        if (merge.isPlaying || DKFilterBool(gGuardLeaf, @selector(isPlaying))) [merge pause];
        if (DKFilterMethod(object_getClass(merge), @selector(updatePauseBySingleClick:), "v", @[@"B"]))
            ((void (*)(id, SEL, BOOL))objc_msgSend)(merge, @selector(updatePauseBySingleClick:), YES);
        DKDiagnosticRecordVideoEvent(@"foreground_held", nil, nil);
    }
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

%group DKPBDecoderGuard
%hook AWEVideoPlayerController
- (void)play {
    if (self == gGuardDecoder && DKPBHeld(gGuardLeaf) &&
        (!NSThread.isMainThread || self == DKFilterObject(gGuardLeaf, @selector(playerController)))) return;
    %orig;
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
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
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
