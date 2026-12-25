//
//  DKInstagramDockHooks.xm
//  DYKiller / Dye
//
//  Instagram Reels 液态玻璃五栏底栏挂载、全真实页面路由、实时未读角标镜像，
//  统一双轴 120Hz 物理引擎（左右微拉 / 快速横推 / 斜向拖动 / 边角受力 / 动画中断无瞬移接管）
//  以及 TikTok / SiriAI 动态收缩联动。
//

#import "DKDiagnosticRecorder.h"
#import "DKInstagramStyle.h"
#import "DKInstagramPlayerControls.h"
#import "DKTopBarGlass.h"
#import "DKInteractionAnimations.h"
#import "DKInstagramDockView.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKInstagramSystemThemeSync.h"
#import "DKDockMaterialGeometry.h"
#import "DKDockMotion.h"
#import "DKGlassTabBar.h"
#import "DKKeys.h"
#import "DKProgressOffset.h"
#import "DKRefreshRateCoordinator.h"
#import "DKSiriaiDockMotion.h"
#import "DKSmartCleanChrome.h"
#import "DKTabBarAppearance.h"
#import "DKTabBarBackdrop.h"
#import "DKTabBarCollapse.h"
#import "DKTabBarAppleNative.h"
#import "DKTabBarNativeCover.h"
#import "DKTabBarPagePan.h"
#import "DKTikTokSpring.h"
#import "DKTopBarMotionController.h"
#import "DKUtils.h"
#import "DKVideoFullscreen.h"
#import "DKViewAdjust.h"
#import "DouyinHeaders.h"

#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

static __weak AWENormalModeTabBar *gInsDouyinBar = nil;
static DKInstagramDockView *gInsDockView = nil;
static NSHashTable<UIWindowScene *> *gInsDockObservedScenes = nil;
static NSHashTable<UIView *> *gInsSuppressedNativeViews = nil;
static BOOL gInsDockNativeCover = NO;
static BOOL gInsBadgeSyncScheduled = NO;

// 统一双轴 120Hz 物理状态（INS / SiriAI 共用，TikTok 模式直连 RenderServer 硬件 CASpringAnimation）
static DKDockMotion gInsDockMotion;
static DKDockFrame gInsSubmittedFrame;
static BOOL gInsHasSubmittedPose = NO;
static DKDisplayedDock2D gInsPrevDockPose, gInsLastDockPose;
static BOOL gInsDockMotionInit = NO;
static DKTikTokSpringState gInsTikTokSpring;
static DKTikTokScrollTrigger gInsTikTokTrigger;
static BOOL gInsTikTokSpringInit = NO;
static BOOL gInsTikTokPoseApplied = NO;
static NSUInteger gInsTikTokSettleGen = 0;
static BOOL gInsDockCompact = NO;
static BOOL gInsDockFollowing = NO;
static BOOL gInsDirectDragActive = NO;
static double gInsDockProgress = 0.0;
static double gInsDockShellX = 0.0;
static double gInsDockShellY = 0.0;
static double gInsDockLastFrame = 0.0;
static double gInsSiriaiMaterialProgress = 1.0;
static BOOL gInsSiriaiFadingLine = NO;
static unsigned long gInsSiriaiFadeGeneration = 0;
static unsigned long gInsSiriaiFadeSession = 0;
static CGFloat gInsPublishedDockTop = CGFLOAT_MAX;
static __weak UIWindow *gInsPublishedDockWindow = nil;
static BOOL gInsDeferredBarSync = NO;
static BOOL gInsCachedPhysicsEnabled = YES;
static BOOL gInsCachedVelocityAdaptive = NO;
static CADisplayLink *gInsDockDisplayLink = nil;
static id gInsDockDisplayTarget = nil;
static UIPanGestureRecognizer *gInsDirectPan = nil;

static void DKInsDockSyncBar(AWENormalModeTabBar *bar);

static BOOL DKInsDockMotionEnabled(void) {
    return DKInstagramBottomDockActive()
        && DKTabBarCollapseUsesFeedMotion(DKTabBarCollapseCurrentSide());
}

static BOOL DKInsDockUsesTikTok(void) {
    return DKTabBarCollapseCurrentSide() == DKTabBarCollapseSideFeed;
}

static BOOL DKInsDockUsesSiriai(void) {
    return DKTabBarCollapseCurrentSide() == DKTabBarCollapseSideSiriai;
}

static BOOL DKInsDockHidesSiriaiLine(void) {
    return DKInsDockUsesSiriai() && DKPrefBool(DKKeySiriaiHideLine);
}

static DKDockPhysicsStyle DKInsDockDesiredPhysicsStyle(void) {
    // 严格按用户所选交互档位匹配物理引擎：
    //  - SiriAI 收缩档：SiriAI 呼吸浮动物理；
    //  - TikTok 收缩档：TikTok 硬件弹簧物理（1:1 对齐真实 TikTok iOS 26 丝滑收缩展开）；
    //  - 未开启收缩时：INS 轻盈 Q 弹物理。
    DKTabBarCollapseSide side = DKTabBarCollapseCurrentSide();
    if (side == DKTabBarCollapseSideSiriai) return DKDockPhysicsStyleSiriai;
    if (side == DKTabBarCollapseSideFeed) return DKDockPhysicsStyleTikTok;
    return DKDockPhysicsStyleInstagram;
}

static void DKInsDockEnsureMotionInit(void) {
    if (gInsDockMotionInit) return;
    gInsDockMotionInit = YES;
    DKDockMotionResetWithStyle(&gInsDockMotion, DKInsDockDesiredPhysicsStyle(), 0.0);
}

static void DKInsDockEnsureTikTokInit(void) {
    if (gInsTikTokSpringInit) return;
    gInsTikTokSpringInit = YES;
    DKTikTokSpringReset(&gInsTikTokSpring, gInsDockCompact ? 1 : 0);
}

static void DKInsDockPauseDisplayLink(void) {
    BOOL wasRunning = gInsDockDisplayLink && !gInsDockDisplayLink.paused;
    if (wasRunning) gInsDockDisplayLink.paused = YES;
    gInsDockLastFrame = 0.0;
    if (wasRunning) DKRefreshRateResetUIAnimationClock();
}

static void DKInsDockInvalidateDisplayLink(void) {
    DKInsDockPauseDisplayLink();
    if (gInsDockDisplayLink) {
        [gInsDockDisplayLink invalidate];
        gInsDockDisplayLink = nil;
    }
}

static void DKInsDockStartDisplayLink(void);

static unsigned long gInsScheduledFadeTicket = 0;
static unsigned long gInsScheduledFadeSession = 0;
static BOOL gInsSyncingSiriaiPeer = NO;

static void DKInsDockCancelSiriaiLineFade(void) {
    BOOL wasActive = gInsSiriaiFadingLine || gInsScheduledFadeTicket != 0;
    gInsSiriaiFadingLine = NO;
    gInsSiriaiFadeGeneration++;
    gInsScheduledFadeTicket = 0;
    if (wasActive && !gInsSyncingSiriaiPeer) {
        gInsSyncingSiriaiPeer = YES;
        DKTopBarMotionSyncSiriaiLineFade(NO);
        gInsSyncingSiriaiPeer = NO;
    }
}

void DKInstagramDockSyncSiriaiLineFade(BOOL fading) {
    if (gInsSyncingSiriaiPeer || !DKInstagramBottomDockActive() || !DKInsDockUsesSiriai()
        || gInsDockNativeCover || !gInsDockView.window) {
        return;
    }
    if (fading) {
        if (!DKInsDockHidesSiriaiLine() || !gInsDockCompact || gInsDockFollowing || gInsSiriaiFadingLine) return;
        gInsSiriaiFadeGeneration++;
        gInsScheduledFadeTicket = 0;
        gInsSiriaiFadingLine = YES;
        DKInsDockStartDisplayLink();
    } else {
        if (!gInsSiriaiFadingLine && gInsScheduledFadeTicket == 0) return;
        gInsSiriaiFadingLine = NO;
        gInsSiriaiFadeGeneration++;
        gInsScheduledFadeTicket = 0;
        DKInsDockStartDisplayLink();
    }
}

static void DKInsDockScheduleSiriaiLineFadeIfNeeded(void) {
    if (!DKInsDockHidesSiriaiLine() || !gInsDockCompact || gInsDockFollowing || gInsDockNativeCover) return;
    if (gInsSiriaiFadingLine || gInsSiriaiMaterialProgress >= DKSiriaiHiddenProgress - 0.001) return;
    if (gInsScheduledFadeTicket != 0 && gInsScheduledFadeTicket == gInsSiriaiFadeGeneration
        && gInsScheduledFadeSession == gInsSiriaiFadeSession) return;
    unsigned long ticket = ++gInsSiriaiFadeGeneration;
    unsigned long session = gInsSiriaiFadeSession;
    gInsScheduledFadeTicket = ticket;
    gInsScheduledFadeSession = session;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(DKSiriaiAutoHideDelaySeconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (gInsScheduledFadeTicket == ticket) gInsScheduledFadeTicket = 0;
        if (!DKSiriaiCanAcceptFadeTicket(ticket, gInsSiriaiFadeGeneration, session, gInsSiriaiFadeSession,
                                         gInsDockFollowing ? 1 : 0, DKInsDockHidesSiriaiLine() ? 1 : 0,
                                         gInsDockCompact ? 1 : 0)) {
            return;
        }
        if (gInsDockNativeCover) return;
        gInsSiriaiFadingLine = YES;
        DKInsDockStartDisplayLink();
        if (!gInsSyncingSiriaiPeer) {
            gInsSyncingSiriaiPeer = YES;
            DKTopBarMotionSyncSiriaiLineFade(YES);
            gInsSyncingSiriaiPeer = NO;
        }
    });
}

static BOOL gInsPublishedDockExact = NO;

static void DKInsDockPublishTopIfChanged(BOOL exact) {
    UIWindow *window = gInsDockView.window;
    if (gInsPublishedDockWindow != window) {
        gInsPublishedDockWindow = window;
        gInsPublishedDockTop = CGFLOAT_MAX;
        gInsPublishedDockExact = NO;
    }
    if (!window || gInsDockNativeCover || !gInsDockView) return;
    CGRect capInWin = [gInsDockView convertRect:[gInsDockView layoutCapsuleFrameInSelf] toView:window];
    if (CGRectIsEmpty(capInWin)) return;
    CGFloat top = CGRectGetMinY(capInWin);
    // 120Hz 流畅联动：0.15pt（半个 @3x 物理像素）消除微上提/微下拉期间每秒 120 次高频无效广播，
    // 同时落位帧保持 1e-4pt 精确对齐，视觉完全零阶梯且零主线程拥堵。
    const CGFloat stepQuantum = 0.15;
    BOOL same = exact ? (fabs(top - gInsPublishedDockTop) < 1e-4) : (fabs(top - gInsPublishedDockTop) < stepQuantum);
    BOOL shouldPublish = !same || (exact && !gInsPublishedDockExact);
    gInsPublishedDockExact = exact;
    if (!shouldPublish) return;
    CGFloat prevTop = gInsPublishedDockTop;
    gInsPublishedDockTop = top;
    // 快速连续上滑切视频（底栏已处于紧凑态 top 未变）或列表滑动途中，不在 VSync 回调里广播全表同步 RefreshDock 重排，改走 O(1) 实时跟随快路径！
    BOOL motionBusy = gInsDockView.feedTableActivelyScrolling;
    DKProgressOffsetFollowLiveDockTop(window, top, exact && !motionBusy && fabs(top - prevTop) >= 0.02);
    DKVideoPageChromeRefreshLiveDock();
}

static void DKInsDockApplyFramePose(DKDockFrame frame, BOOL forceSubmit) {
    static double sSubmittedMat = 1.0;
    gInsDockProgress = frame.progress;
    gInsDockShellX = frame.shellX;
    gInsDockShellY = frame.shellY;
    if (!gInsDockView) return;
    BOOL matChanged = fabs(gInsSiriaiMaterialProgress - sSubmittedMat) > 0.0004
        || (sSubmittedMat != gInsSiriaiMaterialProgress &&
            (gInsSiriaiMaterialProgress == DKSiriaiWhiteProgress || gInsSiriaiMaterialProgress == DKSiriaiHiddenProgress));
    if (!forceSubmit && gInsHasSubmittedPose && !matChanged && !DKDockVisibleFrameChanged(gInsSubmittedFrame, frame)) {
        return;
    }
    gInsSubmittedFrame = frame;
    sSubmittedMat = gInsSiriaiMaterialProgress;
    BOOL siriai = frame.style == DKDockPhysicsStyleSiriai;
    gInsDockView.motionMacroGoal = gInsDockFollowing ? gInsDockMotion.macroGoal : (gInsDockCompact ? 1.0 : 0.0);
    gInsDockView.feedTableActivelyScrolling = gInsDockFollowing || DKTabBarCollapseHasActiveFeedPan();
    [gInsDockView applyDockFrame:frame siriai:siriai materialProgress:(siriai ? gInsSiriaiMaterialProgress : 1.0)];

    // 记录实际提交的双轴渲染几何，供下一次中断接管通过 presentationLayer 精确插值恢复。
    CGRect cap = [gInsDockView capsuleFrameInSelf];
    DKDisplayedDock2D pose = {
        frame.progress, frame.shellX, frame.shellY,
        CGRectGetWidth(cap), CGRectGetMidX(cap), CGRectGetMidY(cap)
    };
    gInsPrevDockPose = gInsHasSubmittedPose ? gInsLastDockPose : pose;
    gInsLastDockPose = pose;
    gInsHasSubmittedPose = YES;

    DKInsDockPublishTopIfChanged(forceSubmit || frame.settled != 0);
}

static void DKInsSchedulePageAppearanceRefresh(void) {
    static BOOL pending = NO;
    if (pending || !DKInstagramStyleEnabled()) return;
    pending = YES;
    // Apply in a single non-animated transaction after Douyin updates its theme state, preventing main-thread animation hitching.
    dispatch_async(dispatch_get_main_queue(), ^{
        pending = NO;
        if (!DKInstagramStyleEnabled()) return;
        [UIView performWithoutAnimation:^{
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            DKInstagramHomeFeedRefreshAppearance();
            DKInstagramMessagesRefreshAppearance();
            DKInstagramProfileRefresh();
            DKInstagramPlayerControlsRefresh();
            DKInstagramDockRefresh();
            DKTopBarGlassRefresh();
            [DKInsFindActiveTabBarController() setNeedsStatusBarAppearanceUpdate];
            [CATransaction commit];
        }];
    });
}

static void DKInsEnsureDockTraitObserver(UIView *refView) {
    if (@available(iOS 17.0, *)) {
        UIWindowScene *scene = refView.window.windowScene;
        if (!scene) return;
        if (!gInsDockObservedScenes) gInsDockObservedScenes = [NSHashTable weakObjectsHashTable];
        if ([gInsDockObservedScenes containsObject:scene]) return;
        [gInsDockObservedScenes addObject:scene];
        [scene registerForTraitChanges:@[ UITraitUserInterfaceStyle.class ]
                           withHandler:^(__unused UIWindowScene *changed, __unused UITraitCollection *previous) {
            DKInsSchedulePageAppearanceRefresh();
        }];
    }
}

// 页面切换期间宿主会先改 theme 和 selectedViewController。完成或取消后再取一次最终值。
static BOOL DKInsDockDefersAppearance(AWENormalModeTabBar *bar) {
    UITabBarController *tabs = DKTabBarControllerForView(bar);
    id<UIViewControllerTransitionCoordinator> transition =
        tabs.selectedViewController.transitionCoordinator ?: tabs.transitionCoordinator;
    if (!transition || !transition.isAnimated) return NO;
    static __weak id<UIViewControllerTransitionCoordinator> pending;
    if (pending == transition) return YES;
    pending = transition;
    __weak id<UIViewControllerTransitionCoordinator> current = transition;
    __weak AWENormalModeTabBar *source = bar;
    BOOL registered = [transition animateAlongsideTransition:nil completion:^(__unused id<UIViewControllerTransitionCoordinatorContext> context) {
        if (current != pending) return;
        pending = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (source && source == gInsDouyinBar) DKInstagramDockSyncSelection();
        });
    }];
    if (!registered) pending = nil;
    return registered;
}

// A push or an interactive pop within the same tab can temporarily
// detach the feed channel. A genuine tab switch changes the selected VC.
static DKInsBottomTab DKInsDockResolvedTab(AWENormalModeTabBar *bar) {
    static __weak UIViewController *lastController;
    UIViewController *current = DKTabBarControllerForView(bar).selectedViewController;
    if (!current || (current == lastController && [current isKindOfClass:UINavigationController.class]
        && (current.transitionCoordinator || ((UINavigationController *)current).viewControllers.count > 1))) {
        return gInsDockView.selectedTab;
    }
    lastController = current;
    return DKInsCurrentActiveBottomTab();
}

static void DKInsDockSyncAppearance(AWENormalModeTabBar *bar, BOOL animateSelection) {
    if (!bar || DKCommentFullPanelOnScreen()) return;
    DKInsBottomTab tab = DKInsDockResolvedTab(bar);
    BOOL systemDark = (DKInsPageInterfaceStyle(bar) == UIUserInterfaceStyleDark);
    DKInsDockBackdropMode backdropMode = DKInstagramDockBackdropMode();
    // 浅色模式下底栏始终保持无黑色底色清透液态玻璃；深色模式下按「始终无底色」或默认暗黑玻璃底渲染。
    BOOL noBackdrop = !systemDark || (backdropMode == DKInsDockBackdropAlwaysClear);

    // 图标墨色与玻璃底板彻底解耦：
    //  - 浅色模式下的白底根页（消息页 / Instagram 首页信息流 / 我的主页）采用清晰深色图标墨色；
    //  - 全部全屏视频流（推荐 / 关注 / 同城 / 好友 / 直播 / 搜索）及深色模式保持纯白图标；
    //  - 同栏位二级 push/pop 期间锁定当前图标墨色不翻转，杜绝转场闪烁。
    UITabBarController *tbc = DKTabBarControllerForView(bar);
    UIViewController *selVC = tbc.selectedViewController;
    BOOL nested = ([selVC isKindOfClass:UINavigationController.class]
                   && (((UINavigationController *)selVC).viewControllers.count > 1 || selVC.transitionCoordinator != nil));
    BOOL wantLightIconInk = gInsDockView.lightAppearance;
    if (!nested) {
        BOOL homeIsLightOverlay = (tab == DKInsBottomTabHome && DKInstagramHomeFeedIsVisible());
        BOOL onLightRootPage = homeIsLightOverlay || (tab == DKInsBottomTabDirect) || (tab == DKInsBottomTabProfile);
        wantLightIconInk = (!systemDark && onLightRootPage);
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        [gInsDockView setNoBackdrop:noBackdrop animated:NO];
        [gInsDockView setLightAppearance:wantLightIconInk animated:NO];
    }];
    [CATransaction commit];
    [gInsDockView setSelectedTab:tab animated:animateSelection];
}

@interface DKInsDockDisplayTarget : NSObject
- (void)step:(CADisplayLink *)link;
@end

@implementation DKInsDockDisplayTarget
- (void)step:(CADisplayLink *)link {
    if (link != gInsDockDisplayLink || !gInsDockView.window || !DKInstagramBottomDockActive() || gInsDockNativeCover) {
        DKInsDockPauseDisplayLink();
        return;
    }
    if (DKInsDockUsesTikTok()) {
        DKInsDockPauseDisplayLink();
        return;
    }
    DKRefreshRateRecordUIAnimationTimestamp(link.timestamp,
        DKRefreshRateHardwareMaxFPS(gInsDockView.window.windowScene.screen));
    double dt = DKDockPresentationDelta(&gInsDockLastFrame, link.timestamp, link.targetTimestamp);
    if (dt <= 0) return;
    double presentationTime = gInsDockLastFrame;
    double prevGeo = gInsDockProgress;
    DKDockMotionSetPhysicsEnabled(&gInsDockMotion, gInsCachedPhysicsEnabled ? 1 : 0);
    DKDockMotionSetVelocityAdaptive(&gInsDockMotion, gInsCachedVelocityAdaptive ? 1 : 0);
    DKDockFrame frame = DKDockMotionStepTimed(&gInsDockMotion, dt, presentationTime);
    BOOL siriai = frame.style == DKDockPhysicsStyleSiriai;
    BOOL matSettled = YES;
    if (siriai) {
        double goal = gInsDockFollowing ? gInsDockMotion.macroGoal : (gInsDockCompact ? 1.0 : 0.0);
        double geom = fmax(0.0, fmin(1.0, frame.progress));
        BOOL stayHidden = gInsSiriaiFadingLine && goal >= 0.92 && geom >= 0.92;
        double expected = stayHidden
            ? DKSiriaiHiddenProgress
            : ((goal >= 0.999 && geom >= 0.985)
                ? (gInsSiriaiFadingLine ? DKSiriaiHiddenProgress : DKSiriaiWhiteProgress) : 1.0);
        double matSpeedScale = gInsDockMotion.velocityAdaptive ? gInsDockMotion.adaptiveRateScale : 1.0;
        gInsSiriaiMaterialProgress = DKSiriaiMaterialStepScaled(
            gInsSiriaiMaterialProgress, prevGeo, geom, goal,
            gInsSiriaiFadingLine ? 1 : 0, UIAccessibilityIsReduceMotionEnabled() ? 1 : 0, dt,
            gInsSiriaiFadingLine ? 1.0 : matSpeedScale);
        matSettled = fabs(gInsSiriaiMaterialProgress - expected) <= 0.0005;
        if (gInsDockCompact && !gInsDockFollowing && geom >= 0.985
            && !gInsSiriaiFadingLine
            && fabs(gInsSiriaiMaterialProgress - DKSiriaiWhiteProgress) <= 0.001) {
            DKInsDockScheduleSiriaiLineFadeIfNeeded();
        }
    } else {
        gInsSiriaiMaterialProgress = 1.0;
    }
    DKInsDockApplyFramePose(frame, NO);
    // 静止即停算（含持指静止态软暂停），零无效 CPU 消耗。
    if (frame.settled && matSettled) {
        DKInsDockPauseDisplayLink();
        if (!gInsDockFollowing) {
            if (siriai && gInsDockCompact && !gInsSiriaiFadingLine) {
                DKInsDockScheduleSiriaiLineFadeIfNeeded();
            }
            // 避免在落位帧同步扫描底栏、重排进度条。新一轮拖动接管时继续延后。
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!gInsDockMotionInit || gInsDockFollowing || !gInsDockMotion.frame.settled
                    || gInsDockNativeCover || !gInsDockView.window) return;
                if (gInsDeferredBarSync && gInsDouyinBar) DKInsDockSyncBar(gInsDouyinBar);
                DKProgressOffsetFlushDeferredLayout();
            });
        }
    }
}
@end

static void DKInsDockStartDisplayLink(void) {
    if (gInsDockDisplayLink && !gInsDockDisplayLink.paused) return;
    if (!gInsDockView.window || !DKInstagramBottomDockActive() || gInsDockNativeCover) return;
    if (!gInsDockDisplayLink) {
        if (!gInsDockDisplayTarget) gInsDockDisplayTarget = [DKInsDockDisplayTarget new];
        gInsDockDisplayLink = [CADisplayLink displayLinkWithTarget:gInsDockDisplayTarget selector:@selector(step:)];
        gInsDockDisplayLink.paused = YES;
        DKRefreshRateConfigureDisplayLink(gInsDockDisplayLink, DKRefreshRateClientDock,
                                          gInsDockView.window.windowScene.screen);
        [gInsDockDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    if (gInsDockDisplayLink.paused) {
        gInsDockLastFrame = 0.0;
        DKRefreshRateResetUIAnimationClock();
        gInsDockDisplayLink.paused = NO;
    }
}

static void DKInsDockReadPresentedPose(double *progOut, double *sxOut, double *syOut, BOOL *activeOut) {
    BOOL active = gInsHasSubmittedPose && gInsDockDisplayLink && !gInsDockDisplayLink.paused;
    double progress = gInsDockProgress;
    double shellX = gInsDockShellX;
    double shellY = gInsDockShellY;
    if (active && gInsDockView) {
        double segSpan = hypot(gInsLastDockPose.centerX - gInsPrevDockPose.centerX,
                               gInsLastDockPose.centerY - gInsPrevDockPose.centerY)
                       + fabs(gInsLastDockPose.width - gInsPrevDockPose.width);
        if (segSpan >= 0.08) {
            CGFloat shownW = 0.0;
            CGPoint shownC = CGPointZero;
            if ([gInsDockView readPresentedCapsuleWidth:&shownW center:&shownC]) {
                DKDisplayedDock2D shown = DKDockReadPresentation2D(
                    gInsPrevDockPose, gInsLastDockPose, shownW, shownC.x, shownC.y);
                progress = shown.progress;
                shellX = shown.shellX;
                shellY = shown.shellY;
            }
        }
    }
    if (progOut) *progOut = progress;
    if (sxOut) *sxOut = shellX;
    if (syOut) *syOut = shellY;
    if (activeOut) *activeOut = active;
}

static void DKInsComputeGripInDock(CGPoint pointInWindow, double *gxOut, double *gyOut) {
    double gx = 0.5, gy = 0.5;
    if (gInsDockView && gInsDockView.window) {
        CGPoint inDock = [gInsDockView convertPoint:pointInWindow fromView:gInsDockView.window];
        CGRect cap = [gInsDockView restCapsuleFrame];
        if (CGRectGetWidth(cap) > 1.0 && CGRectGetHeight(cap) > 1.0) {
            gx = DKDockLimit((inDock.x - CGRectGetMinX(cap)) / CGRectGetWidth(cap), 0.0, 1.0);
            gy = DKDockLimit((inDock.y - CGRectGetMinY(cap)) / CGRectGetHeight(cap), 0.0, 1.0);
        }
    }
    if (gxOut) *gxOut = gx;
    if (gyOut) *gyOut = gy;
}

#pragma mark - INS Dock 直接双轴物理触摸手势（左右微拉 / 快速横推 / 纵向与斜向拖动 / 中断接管）

@interface DKInsDirectDockPan : UIPanGestureRecognizer <UIGestureRecognizerDelegate>
@end

@implementation DKInsDirectDockPan {
    DKFeedPanState _pan;
    CGPoint _origin;
    CGPoint _trackAnchor;
    CGPoint _lastPoint;
    NSTimeInterval _lastTime;
    CGFloat _velX;
    CGFloat _velY;
    BOOL _hasVel;
    BOOL _verticalEnabled;
    BOOL _ttMode;
    BOOL _tracking;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    if (!DKDockPhysicsEnabled() || !DKInstagramBottomDockActive() || gInsDockNativeCover || !gInsDockView || !gInsDockView.window) return NO;
    if (DKTabBarCollapseUsesAppleNative(DKTabBarCollapseCurrentSide())) return NO;
    if (DKTabBarCollapseHasActiveFeedPan()) return NO;
    CGPoint inDock = [touch locationInView:gInsDockView];
    CGRect cap = [gInsDockView capsuleFrameInSelf];
    if (CGRectIsEmpty(cap)) return NO;
    return CGRectContainsPoint(CGRectInset(cap, -8.0, -10.0), inDock);
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (!_verticalEnabled || DKTabBarCollapseHasActiveFeedPan()) return NO;
    UIWindow *win = self.view.window;
    if (!win) return NO;
    CGPoint t = [self translationInView:win];
    return fabs(t.y) > fabs(t.x) * 1.15;
}

- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other { return NO; }

- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other {
    // 仅在明确进入纵向拖动（Began/Changed）后接管触摸，横向滑选与轻点完全放行给原生 _UILiquidLensView。
    return (self.state == UIGestureRecognizerStateBegan || self.state == UIGestureRecognizerStateChanged);
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    if (self.numberOfTouches > 1 || touches.count != 1) {
        [self finishTrackingCancelled:YES];
        self.state = self.state == UIGestureRecognizerStatePossible
            ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateCancelled;
        return;
    }
    UITouch *t = touches.anyObject;
    _origin = _trackAnchor = _lastPoint = [t locationInView:t.window];
    _lastTime = t.timestamp;
    _velX = 0.0;
    _velY = 0.0;
    _hasVel = NO;
    _tracking = NO;
    _verticalEnabled = DKInsDockMotionEnabled();
    _ttMode = _verticalEnabled && DKInsDockUsesTikTok();
}

- (void)finishTrackingCancelled:(BOOL)cancelled {
    if (!_tracking) return;
    _tracking = NO;
    gInsDirectDragActive = NO;
    if (_ttMode) {
        DKInstagramDockEndTikTokDrag(cancelled ? 0.0 : _velY,
                                     cancelled ? (gInsDockCompact ? 1 : 0) : -1,
                                     cancelled);
        return;
    }
    if (!_verticalEnabled) {
        DKInstagramDockEndFeedDrag2D(gInsDockCompact, 0.0, _velY, YES);
        return;
    }
    DKFeedPanDecision d = DKFeedPanStep(&_pan, _lastPoint.x - _trackAnchor.x, _lastPoint.y - _trackAnchor.y,
                                        _velY, 0.0, DKInstagramDockCurrentShown(), 1);
    d = DKFeedDockEndDecision(&_pan, d, DKInstagramDockCurrentShown(), DKInsDockUsesSiriai());
    BOOL pureCancel = cancelled || (d.action != DKFeedPanActionCommit);
    DKInstagramDockEndFeedDrag2D(cancelled ? _pan.startedCompact : d.targetCompact,
                                 0.0, _velY, pureCancel);
}

- (void)trackTouch:(UITouch *)t ended:(BOOL)ended {
    if (!t.window) return;
    CGPoint pt = [t locationInView:t.window];
    CGFloat rawDx = pt.x - _origin.x;
    CGFloat rawDy = pt.y - _origin.y;
    NSTimeInterval dt = t.timestamp - _lastTime;
    if (dt > 0.0004) {
        CGFloat instVX = (CGFloat)DKDockLimit((pt.x - _lastPoint.x) / dt, -2800.0, 2800.0);
        CGFloat instVY = (CGFloat)DKDockLimit((pt.y - _lastPoint.y) / dt, -2500.0, 2500.0);
        if (!_hasVel) {
            _velX = instVX;
            _velY = instVY;
            _hasVel = YES;
        } else {
            CGFloat alpha = (CGFloat)(-expm1(-dt / 0.014));
            _velX += (instVX - _velX) * alpha;
            _velY += (instVY - _velY) * alpha;
        }
        _lastPoint = pt;
        _lastTime = t.timestamp;
    }

    if (self.state == UIGestureRecognizerStatePossible) {
        if (ended) {
            if (_tracking) [self finishTrackingCancelled:NO];
            self.state = UIGestureRecognizerStateFailed;
            return;
        }
        // 未启用纵向收放或检测到横向拖动时立即让位给原生 _UILiquidLensView 透镜滑选，不晃动整条底栏。
        if (!_verticalEnabled || (fabs(rawDx) >= 2.4 && fabs(rawDx) >= fabs(rawDy) * 1.15)) {
            if (_tracking) [self finishTrackingCancelled:YES];
            self.state = UIGestureRecognizerStateFailed;
            return;
        }
        if (!_tracking) {
            if (!DKTikTokDirectPanShouldEngage(rawDx, rawDy)) return;
            if (_ttMode) {
                if (!DKInstagramDockBeginTikTokDrag(0.0)) {
                    self.state = UIGestureRecognizerStateFailed;
                    return;
                }
                gInsDirectDragActive = YES;
                _tracking = YES;
                _trackAnchor = _origin;
            } else {
                BOOL caught = NO;
                DKInsDockEnsureMotionInit();
                double p0 = 0.0, sx0 = 0.0, sy0 = 0.0;
                DKInsDockReadPresentedPose(&p0, &sx0, &sy0, &caught);
                double gx = 0.5, gy = 0.5;
                DKInsComputeGripInDock(_origin, &gx, &gy);
                BOOL keepFaded = DKInsDockUsesSiriai()
                    && DKSiriaiShouldPreserveHiddenLine(gInsDockCompact ? 1 : 0, DKInsDockHidesSiriaiLine() ? 1 : 0,
                                                        gInsSiriaiFadingLine ? 1 : 0, gInsSiriaiMaterialProgress);
                if (keepFaded) {
                    gInsSiriaiFadingLine = YES;
                } else {
                    DKInsDockCancelSiriaiLineFade();
                    gInsSiriaiFadeSession++;
                }
                gInsDockFollowing = YES;
                gInsDirectDragActive = YES;
                _tracking = YES;
                _trackAnchor = caught ? pt : _origin;
                [gInsDockView beginMotionWithAnchorProgress:p0];
                DKDockMotionSetVelocityAdaptive(&gInsDockMotion, DKPrefBool(DKKeyDockVelocityAdaptiveSpeed) ? 1 : 0);
                DKDockMotionBegin2D(&gInsDockMotion, p0, sx0, sy0, gx, gy);
                DKInsDockStartDisplayLink();
                DKFeedPanReset(&_pan, gInsDockCompact, caught, DKDockLimit(p0, 0.0, 1.0));
            }
        }
        if (_tracking && DKFeedDirectPanClaimsTouch(rawDx, rawDy)) {
            self.state = UIGestureRecognizerStateBegan;
        }
    } else if (!_tracking) {
        return;
    } else if (!ended) {
        self.state = UIGestureRecognizerStateChanged;
    }

    if (!_tracking) return;

    if (ended) {
        if (_ttMode) {
            DKInstagramDockUpdateTikTokDrag(pt.x - _trackAnchor.x, pt.y - _trackAnchor.y, _velY, 0.0, t.timestamp);
        }
        [self finishTrackingCancelled:NO];
        self.state = UIGestureRecognizerStateEnded;
        return;
    }

    if (_ttMode) {
        DKInstagramDockUpdateTikTokDrag(pt.x - _trackAnchor.x, pt.y - _trackAnchor.y, _velY, 0.0, t.timestamp);
        return;
    }

    CGFloat dx = pt.x - _trackAnchor.x;
    CGFloat dy = pt.y - _trackAnchor.y;
    double target = gInsDockCompact ? 1.0 : 0.0;
    DKFeedPanDecision d = DKFeedPanStep(&_pan, dx, dy, _velY, 0.0, DKInstagramDockCurrentShown(), 0);
    if (d.action == DKFeedPanActionUpdate || d.action == DKFeedPanActionNone) {
        target = DKFeedDirectMacroTarget(&_pan, d, DKInsDockUsesSiriai());
    }
    DKInstagramDockUpdateFeedDragMotion2D((CGFloat)target, dx * 0.24, dy, _velX * 0.24, _velY, pt, t.timestamp);
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *t = touches.anyObject;
    if (t && self.state == UIGestureRecognizerStatePossible) {
        CGPoint pt = [t locationInView:t.window];
        CGFloat rawDx = pt.x - _origin.x, rawDy = pt.y - _origin.y;
        if (!_verticalEnabled || (fabs(rawDx) >= 2.4 && fabs(rawDx) >= fabs(rawDy) * 1.15)) {
            if (_tracking) [self finishTrackingCancelled:YES];
            self.state = UIGestureRecognizerStateFailed;
            return;
        }
    }
    [super touchesMoved:touches withEvent:event];
    if (self.state == UIGestureRecognizerStateBegan || self.state == UIGestureRecognizerStateChanged) {
        UIWindow *win = t.window ?: self.view.window;
        if (win) {
            CGPoint v = [self velocityInView:win];
            if (isfinite(v.x) && isfinite(v.y) && (fabs(v.x) > 1.0 || fabs(v.y) > 1.0)) {
                _velX = (CGFloat)DKDockLimit(v.x, -2800.0, 2800.0);
                _velY = (CGFloat)DKDockLimit(v.y, -2500.0, 2500.0);
                _hasVel = YES;
            }
        }
    }
    [self trackTouch:t ended:NO];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    [self trackTouch:touches.anyObject ended:YES];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    [self finishTrackingCancelled:YES];
    self.state = self.state == UIGestureRecognizerStatePossible
        ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateCancelled;
}

- (void)reset {
    [super reset];
    if (_tracking && _ttMode) {
        DKInstagramDockEndTikTokDrag(0.0, gInsDockCompact ? 1 : 0, YES);
    }
    _tracking = NO;
    _ttMode = NO;
    gInsDirectDragActive = NO;
    _hasVel = NO;
    _velX = 0.0;
    _velY = 0.0;
}

@end

static void DKInsSyncDirectDockPan(AWENormalModeTabBar *bar) {
    if (!DKDockPhysicsEnabled() || !DKInstagramBottomDockActive()
        || DKTabBarCollapseUsesAppleNative(DKTabBarCollapseCurrentSide()) || !bar) {
        gInsDirectDragActive = NO;
        [gInsDirectPan.view removeGestureRecognizer:gInsDirectPan];
        return;
    }
    if (!gInsDirectPan) {
        DKInsDirectDockPan *pan = [DKInsDirectDockPan new];
        pan.delegate = pan;
        pan.cancelsTouchesInView = YES;
        pan.delaysTouchesBegan = NO;
        pan.delaysTouchesEnded = NO;
        gInsDirectPan = pan;
    }
    if (gInsDirectPan.view != bar) {
        [gInsDirectPan.view removeGestureRecognizer:gInsDirectPan];
        [bar addGestureRecognizer:gInsDirectPan];
    }
}

#pragma mark - 原生覆盖与子视图托管

static UIView *DKInsDockCustomCoverRootInBar(UIView *bar) {
    if (!bar) return nil;
    SEL sel = NSSelectorFromString(@"customCoverView");
    if (![bar respondsToSelector:sel]) return nil;
    id cover = ((id (*)(id, SEL))objc_msgSend)(bar, sel);
    if (![cover isKindOfClass:UIView.class] || cover == bar) return nil;
    UIView *v = cover;
    while (v.superview && v.superview != bar) v = v.superview;
    return (v.superview == bar) ? v : nil;
}

static void DKInsDockRestoreSuppressedNativeViews(void) {
    for (UIView *v in gInsSuppressedNativeViews.allObjects) {
        DKTabBarNativeContentSetSuppressed(v, NO, YES);
        if (DKAdjustFadeFactor(v) == 0.0) DKAdjustFade(v, 1.0, CGSizeZero);
    }
    [gInsSuppressedNativeViews removeAllObjects];
}

static UIView *DKInsDirectIvarView(id obj, const char *ivarName) {
    if (!obj || !ivarName) return nil;
    Ivar ivar = class_getInstanceVariable(object_getClass(obj), ivarName);
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    if (!type || type[0] != '@') return nil;
    id val = object_getIvar(obj, ivar);
    return [val isKindOfClass:UIView.class] ? (UIView *)val : nil;
}

static void DKInsDockSuppressFakeTabBarViews(UITabBar *fakeBar) {
    if (!fakeBar) return;
    if (!fakeBar.layer.isHidden) {
        fakeBar.layer.hidden = YES;
    }
    if (fakeBar.backgroundColor && CGColorGetAlpha(fakeBar.backgroundColor.CGColor) > 0.001) {
        fakeBar.backgroundColor = UIColor.clearColor;
    }
    if (!gInsSuppressedNativeViews) gInsSuppressedNativeViews = [NSHashTable weakObjectsHashTable];
    for (UIView *sub in fakeBar.subviews) {
        [gInsSuppressedNativeViews addObject:sub];
        DKTabBarNativeContentSetSuppressed(sub, YES, YES);
        if (DKAdjustFadeFactor(sub) != 0.0) DKAdjustFade(sub, 0.0, CGSizeZero);
    }
}

static void DKInsDockSuppressNativeViewsInBar(AWENormalModeTabBar *bar) {
    if (!bar) return;
    if (bar.backgroundColor && CGColorGetAlpha(bar.backgroundColor.CGColor) > 0.001) {
        bar.backgroundColor = UIColor.clearColor;
    }
    UITabBarController *tbc = DKTabBarControllerForView(bar);
    if (tbc.tabBar && (UIView *)tbc.tabBar != (UIView *)bar) {
        DKInsDockSuppressFakeTabBarViews(tbc.tabBar);
    }
    if (!gInsSuppressedNativeViews) gInsSuppressedNativeViews = [NSHashTable weakObjectsHashTable];
    UIView *coverRoot = DKInsDockCustomCoverRootInBar(bar);
    UIView *glassHost = DKGlassBarHostCurrent();
    UIView *plusKey = DKGlassPlusKeyCurrent();
    for (UIView *sub in bar.subviews) {
        if (sub == gInsDockView || sub == coverRoot || sub == glassHost || sub == plusKey) continue;
        [gInsSuppressedNativeViews addObject:sub];
        DKTabBarNativeContentSetSuppressed(sub, YES, YES);
        // 附加模型层 0x0 透明遮罩（与 DKGlassTabBar 同源）：
        // 评论区关闭及进出个人主页时抖音会对原生底栏元素写 alpha=1.0，零尺寸 mask 可保证原生文字/底板 0 帧闪现！
        if (DKAdjustFadeFactor(sub) != 0.0) DKAdjustFade(sub, 0.0, CGSizeZero);
    }
    static const char *const kNativeBgIvars[] = {
        "_backgroundView",
        "_awe_blurView",
        "_skinContainerView",
        "_separatorLine",
        "_darkBackgroundImageView",
        "_lightBackgroundImageView",
        "_compactModeBackgroundView",
    };
    for (size_t i = 0; i < sizeof(kNativeBgIvars) / sizeof(kNativeBgIvars[0]); i++) {
        UIView *bgv = DKInsDirectIvarView(bar, kNativeBgIvars[i]);
        if (bgv && bgv != gInsDockView && bgv != coverRoot) {
            [gInsSuppressedNativeViews addObject:bgv];
            DKTabBarNativeContentSetSuppressed(bgv, YES, YES);
            if (DKAdjustFadeFactor(bgv) != 0.0) DKAdjustFade(bgv, 0.0, CGSizeZero);
        }
    }
    if (coverRoot) {
        DKTabBarNativeContentSetSuppressed(coverRoot, NO, YES);
        if (DKAdjustFadeFactor(coverRoot) == 0.0) DKAdjustFade(coverRoot, 1.0, CGSizeZero);
        [gInsSuppressedNativeViews removeObject:coverRoot];
    }
}

static void DKInsDockSuppressNativeViewsNonAnimated(AWENormalModeTabBar *bar) {
    if (!bar || !DKInstagramBottomDockActive()) return;
    if (bar != gInsDouyinBar && (!gInsDockView || gInsDockView.superview != bar)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        DKInsDockSuppressNativeViewsInBar(bar);
    }];
    [CATransaction commit];
}

static void DKInsDockSyncNativeCover(AWENormalModeTabBar *bar) {
    if (!DKInstagramBottomDockActive() || !gInsDockView || bar != gInsDouyinBar) return;
    BOOL active = DKTabBarNativeCoverApply(bar, gInsDockView, nil, NO);
    BOOL changed = (gInsDockNativeCover != active);
    gInsDockNativeCover = active;

    UIView *coverRoot = DKInsDockCustomCoverRootInBar(bar);
    if (coverRoot && gInsDockView.superview == bar) {
        NSUInteger coverIdx = [bar.subviews indexOfObjectIdenticalTo:coverRoot];
        NSUInteger dockIdx = [bar.subviews indexOfObjectIdenticalTo:gInsDockView];
        if (dockIdx != NSNotFound && coverIdx != NSNotFound && dockIdx > coverIdx) {
            [bar insertSubview:gInsDockView belowSubview:coverRoot];
        }
    } else if (gInsDockView.superview == bar && bar.subviews.lastObject != gInsDockView) {
        [bar bringSubviewToFront:gInsDockView];
    }

    if (changed) {
        DKInsDockEnsureMotionInit();
        if (active) {
            gInsDockFollowing = NO;
            DKInsDockPauseDisplayLink();
            gInsTikTokSettleGen++;
            gInsTikTokPoseApplied = NO;
            DKTikTokScrollTriggerReset(&gInsTikTokTrigger);
            DKTikTokSpringReset(&gInsTikTokSpring, gInsDockCompact ? 1 : 0);
            [gInsDockView clearTikTokSpringAnimations];
            DKDockMotionResetWithStyle(&gInsDockMotion, DKInsDockDesiredPhysicsStyle(), gInsDockProgress);
        } else if (gInsDockCompact || fabs(gInsDockProgress) > 0.01) {
            // 仅在原本确实处于收缩态时平滑展开；若本来就是展开态则零重置、零闪烁！
            DKInstagramDockSetCompact(NO, YES);
        }
    }
}

static void DKInsDockSyncBadgeNow(void) {
    if (!gInsDockView || !DKInstagramBottomDockActive()) return;
    [gInsDockView setDirectBadgeValue:DKInsDirectUnreadBadgeValue()];
}

static void DKInsDockScheduleBadgeSync(void) {
    if (gInsBadgeSyncScheduled || !gInsDockView) return;
    gInsBadgeSyncScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gInsBadgeSyncScheduled = NO;
        DKInsDockSyncBadgeNow();
    });
}

static void DKInsDockTeardown(void) {
    DKInsDockInvalidateDisplayLink();
    gInsDockFollowing = NO;
    gInsDirectDragActive = NO;
    gInsDockCompact = NO;
    gInsDockProgress = 0.0;
    gInsDockShellX = 0.0;
    gInsDockShellY = 0.0;
    gInsSiriaiMaterialProgress = 1.0;
    DKInsDockCancelSiriaiLineFade();
    gInsSiriaiFadeSession++;
    gInsTikTokSettleGen++;
    gInsTikTokSpringInit = NO;
    gInsTikTokPoseApplied = NO;
    DKTikTokScrollTriggerReset(&gInsTikTokTrigger);
    DKTikTokSpringReset(&gInsTikTokSpring, 0);
    gInsDockNativeCover = NO;
    gInsHasSubmittedPose = NO;
    gInsPublishedDockTop = CGFLOAT_MAX;
    gInsPublishedDockWindow = nil;
    gInsDeferredBarSync = NO;
    [gInsDirectPan.view removeGestureRecognizer:gInsDirectPan];
    if (gInsDockMotionInit) {
        DKDockMotionResetWithStyle(&gInsDockMotion, DKInsDockDesiredPhysicsStyle(), 0.0);
    }
    if (gInsDockView) {
        [gInsDockView clearTikTokSpringAnimations];
        [gInsDockView removeFromSuperview];
        gInsDockView = nil;
    }
    DKInsDockRestoreSuppressedNativeViews();
}

static void DKInsDockSyncBar(AWENormalModeTabBar *bar) {
    if (!bar) return;
    gInsDouyinBar = bar;

    if (!DKInstagramBottomDockActive()) {
        if (gInsDockView || gInsSuppressedNativeViews.count > 0 || gInsDockDisplayLink) {
            DKInsDockTeardown();
            DKTabBarBackdropSetNeedsUpdate();
        }
        return;
    }

    if (gInsDockView && gInsDockView.superview == bar && CGRectEqualToRect(gInsDockView.frame, bar.bounds)
        && DKInstagramDockMotionBusy()) {
        // Existing views retain their suppression mask. didAddSubview and
        // appearance changes already suppress replacements synchronously.
        if (!gInsDeferredBarSync) DKInsDockSuppressNativeViewsInBar(bar);
        gInsDeferredBarSync = YES;
        return;
    }
    gInsDeferredBarSync = NO;

    BOOL creatingDock = !gInsDockView;
    if (creatingDock) {
        gInsDockView = [[DKInstagramDockView alloc] initWithFrame:bar.bounds];
        gInsDockView.onSystemAppearanceChange = ^{
            DKInsSchedulePageAppearanceRefresh();
        };
        gInsDockView.onSelectTab = ^(DKInsBottomTab tab) {
            DKInsBottomTab priorTab = DKInsCurrentActiveBottomTab();
            if (tab != priorTab) {
                DKInteractionNotifyBottomTabSwitch((NSInteger)priorTab, (NSInteger)tab);
            }
            if (tab != DKInsBottomTabReels && tab != DKInsBottomTabHome && gInsDockCompact) {
                DKInstagramDockSetCompact(NO, YES);
            }
            switch (tab) {
                case DKInsBottomTabHome:    DKInsRouteToHome(); break;
                case DKInsBottomTabReels:   DKInsRouteToReels(YES); break;
                case DKInsBottomTabDirect:  DKInsRouteToDirect(); break;
                case DKInsBottomTabSearch:  DKInsRouteToSearch(); break;
                case DKInsBottomTabProfile: DKInsRouteToProfile(); break;
            }
        };
    }

    BOOL didAttachDockView = (gInsDockView.superview != bar);
    if (didAttachDockView) {
        [bar addSubview:gInsDockView];
    }
    if (!CGRectEqualToRect(gInsDockView.frame, bar.bounds)) {
        gInsDockView.frame = bar.bounds;
    }

    DKInsDockSuppressNativeViewsInBar(bar);
    DKInsDockSyncNativeCover(bar);
    DKInsDockSyncBadgeNow();
    DKInsEnsureDockTraitObserver(bar);
    NSUInteger visibleMask = DKInstagramDockVisibleTabMask();
    BOOL maskChanged = (gInsDockView.visibleTabMask != visibleMask);
    gInsDockView.visibleTabMask = visibleMask;
    [gInsDockView configureLabels:DKPrefBool(DKKeyDockShowText) language:DKPrefInteger(DKKeyDockLanguage)
                    selectedRed:DKPrefBool(DKKeyInsDockRed)];
    if (visibleMask == 0) {
        DKInsDockPauseDisplayLink();
    }
    gInsDockView.tapHapticDisabled = DKPrefBool(DKKeyTabBarDisableHaptic);
    gInsDockView.hideBadgeWhenCompact = DKPrefBool(DKKeyGlassTabBarCollapseHideDot);
    gInsDockView.dockScaleFactor = DKDockScaleFactor();
    gInsDockView.dockLengthFactor = DKDockLengthFactor();
    gInsDockView.dockHeightFactor = DKDockHeightFactor();
    if (creatingDock || !DKInsDockDefersAppearance(bar)) DKInsDockSyncAppearance(bar, NO);
    DKInsSyncDirectDockPan(bar);

    // 关键修复：必须挂载在 UITabBarController.view 而非 bar.window，否则 DKTabBarControllerForView 返回 nil 导致非视频根页滑动与预接触失效！
    UITabBarController *tabController = DKTabBarControllerForView(bar);
    DKTabBarAppleNativeSyncController(tabController);
    DKTabBarCollapseSide collapseSide = DKTabBarCollapseCurrentSide();
    if (tabController.view && DKTabBarCollapseUsesFeedMotion(collapseSide)) {
        DKTabBarCollapseAttach(tabController.view);
    }

    DKInsDockEnsureMotionInit();
    DKDockPhysicsStyle wantStyle = DKInsDockDesiredPhysicsStyle();
    if (!DKInsDockMotionEnabled()) {
        BOOL hasResidualMotion = gInsDockCompact
            || gInsDockFollowing
            || gInsTikTokPoseApplied
            || gInsTikTokTrigger.active
            || fabs(gInsDockProgress) > 0.001
            || fabs(gInsDockShellX) > 0.01
            || fabs(gInsDockShellY) > 0.01
            || (gInsDockDisplayLink && !gInsDockDisplayLink.paused);
        if (hasResidualMotion) {
            DKInsDockPauseDisplayLink();
            gInsDockFollowing = NO;
            gInsDirectDragActive = NO;
            gInsDockCompact = NO;
            gInsTikTokSettleGen++;
            gInsTikTokPoseApplied = NO;
            DKTikTokScrollTriggerReset(&gInsTikTokTrigger);
            DKTikTokSpringReset(&gInsTikTokSpring, 0);
            [gInsDockView clearTikTokSpringAnimations];
            DKDockMotionResetWithStyle(&gInsDockMotion, wantStyle, 0.0);
            DKInsDockApplyFramePose(gInsDockMotion.frame, YES);
        } else if (gInsDockMotion.style != wantStyle) {
            DKDockMotionResetWithStyle(&gInsDockMotion, wantStyle, 0.0);
        }
    } else if (DKInsDockUsesTikTok()) {
        DKInsDockEnsureTikTokInit();
        if (!gInsTikTokTrigger.active && (gInsDockMotion.style != wantStyle || !gInsTikTokPoseApplied)) {
            DKInsDockPauseDisplayLink();
            gInsDockFollowing = NO;
            DKDockMotionResetWithStyle(&gInsDockMotion, wantStyle, gInsDockCompact ? 1.0 : 0.0);
            DKTikTokSpringReset(&gInsTikTokSpring, gInsDockCompact ? 1 : 0);
            DKInstagramDockTriggerTikTokCompact(gInsDockCompact, 0.0, NO);
        }
    } else {
        if (gInsTikTokPoseApplied || gInsTikTokTrigger.active) {
            gInsTikTokSettleGen++;
            gInsTikTokPoseApplied = NO;
            DKTikTokScrollTriggerReset(&gInsTikTokTrigger);
            [gInsDockView clearTikTokSpringAnimations];
        }
        if (gInsDockMotion.style != wantStyle) {
            DKInsDockPauseDisplayLink();
            gInsDockFollowing = NO;
            DKDockMotionResetWithStyle(&gInsDockMotion, wantStyle, gInsDockCompact ? 1.0 : 0.0);
            DKInsDockApplyFramePose(gInsDockMotion.frame, YES);
        }
    }
    gInsCachedPhysicsEnabled = DKDockPhysicsEnabled();
    gInsCachedVelocityAdaptive = DKPrefBool(DKKeyDockVelocityAdaptiveSpeed);
    DKDockMotionSetVelocityAdaptive(&gInsDockMotion, gInsCachedVelocityAdaptive ? 1 : 0);
    if (!DKInsDockUsesTikTok()
        && DKDockMotionSetPhysicsEnabled(&gInsDockMotion, gInsCachedPhysicsEnabled ? 1 : 0)) {
        DKInsDockApplyFramePose(gInsDockMotion.frame, YES);
        if (!gInsDockMotion.frame.settled) DKInsDockStartDisplayLink();
    }
    if ((didAttachDockView || maskChanged) && bar.window) {
        DKProgressOffsetRequestDockResync();
    }
}

#pragma mark - 对外接口实现（声明于 DKInstagramStyle.h）

void DKInstagramDockRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramDockRefresh(); });
        return;
    }
    AWENormalModeTabBar *bar = gInsDouyinBar;
    if (!bar) {
        UIView *found = DKInsFindActiveDouyinTabBar();
        if ([found isKindOfClass:%c(AWENormalModeTabBar)]) bar = (AWENormalModeTabBar *)found;
    }
    if (!DKInstagramBottomDockActive()) {
        DKInsDockTeardown();
        DKTabBarBackdropSetNeedsUpdate();
        [bar setNeedsLayout];
        return;
    }
    if (bar) {
        // 设置更新不能等到一次拖动或回弹结束，先清掉物理分量，保留收放进度。
        gInsCachedPhysicsEnabled = DKDockPhysicsEnabled();
        if (!DKInsDockUsesTikTok() && gInsDockMotionInit
            && DKDockMotionSetPhysicsEnabled(&gInsDockMotion, gInsCachedPhysicsEnabled)) {
            if (!gInsCachedPhysicsEnabled && gInsDirectDragActive) {
                DKInstagramDockEndFeedDrag2D(gInsDockCompact, 0, 0, YES);
            }
            DKInsSyncDirectDockPan(bar);
            DKInsDockApplyFramePose(gInsDockMotion.frame, YES);
            if (!gInsDockMotion.frame.settled) DKInsDockStartDisplayLink();
        }
        DKInsDockSyncBar(bar);
        DKTabBarBackdropSetNeedsUpdate();
        [bar setNeedsLayout];
    }
}

void DKInstagramDockSyncSelection(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramDockSyncSelection(); });
        return;
    }
    if (!gInsDockView || !DKInstagramBottomDockActive() || DKInsDockDefersAppearance(gInsDouyinBar)) return;
    DKInsDockSyncAppearance(gInsDouyinBar, YES);
    DKInsDockSyncBadgeNow();
}

CGFloat DKInstagramDockMacroTopInWindow(UIWindow *window) {
    if (!DKInstagramBottomDockActive() || DKInstagramDockVisibleTabMask() == 0 || gInsDockNativeCover
        || !window || !gInsDockView || gInsDockView.window != window
        || gInsDockView.isHidden || gInsDockView.alpha <= 0.01) {
        return NAN;
    }
    if (gInsDouyinBar && (gInsDouyinBar.isHidden || DKSmartCleanChromeIsHidden(gInsDouyinBar))) return NAN;
    CGRect cap = [gInsDockView layoutCapsuleFrameInSelf];
    if (CGRectIsEmpty(cap)) return NAN;
    return CGRectGetMinY([gInsDockView convertRect:cap toView:window]);
}

CGFloat DKInstagramDockFallbackMacroTopInWindow(UIWindow *window) {
    if (!DKInstagramBottomDockActive() || DKInstagramDockVisibleTabMask() == 0 || gInsDockNativeCover || !window) {
        return NAN;
    }
    if (gInsDouyinBar && DKSmartCleanChromeIsHidden(gInsDouyinBar)) return NAN;
    if (gInsDockView && gInsDockView.window == window && !gInsDockView.isHidden) {
        CGRect cap = [gInsDockView layoutCapsuleFrameInSelf];
        if (!CGRectIsEmpty(cap)) {
            return CGRectGetMinY([gInsDockView convertRect:cap toView:window]);
        }
    }
    // 冷启动首屏确定性胶囊顶边回退：无后台刚进抖音前几条预加载视频在 gInsDockView 完成首轮 layout 前，
    // 直接按窗口高度与安全区推算 INS 胶囊顶边，彻底杜绝首屏文案/头像与底栏重叠。
    CGFloat winH = CGRectGetHeight(window.bounds);
    if (winH < 320.0) return NAN;
    CGFloat safeBottom = window.safeAreaInsets.bottom;
    if (safeBottom <= 0.0 && winH >= 800.0) safeBottom = 34.0;
    CGFloat barH = (gInsDouyinBar && CGRectGetHeight(gInsDouyinBar.bounds) >= 48.0)
        ? CGRectGetHeight(gInsDouyinBar.bounds)
        : (49.0 + safeBottom);
    const CGFloat baseCapH = 62.0;
    CGFloat baseCapY = (barH > baseCapH + safeBottom + 4.0)
        ? (barH - safeBottom - baseCapH - 4.0)
        : MAX(0.0, (barH - baseCapH) * 0.5 - (safeBottom > 0.0 ? 8.0 : 0.0));
    CGFloat scale = MAX(0.10, MIN(2.50, DKDockScaleFactor()));
    CGFloat hgtF = MAX(0.10, MIN(2.50, DKDockHeightFactor()));
    CGFloat capH = MAX(6.0, baseCapH * scale * hgtF);
    CGFloat capTopInBar = (baseCapY + baseCapH) - capH;
    return (winH - barH) + capTopInBar;
}

CGRect DKInstagramDockFeedDockFrame(UIViewController *page) {
    UIWindow *window = gInsDouyinBar.window;
    UIView *root = page.viewIfLoaded;
    if (!DKInstagramBottomDockActive() || DKInstagramDockVisibleTabMask() == 0 || gInsDockNativeCover
        || !window || !root || root.window != window || !gInsDockView || gInsDockView.window != window
        || gInsDockView.isHidden || gInsDockView.alpha <= 0.01) {
        return CGRectNull;
    }
    if (gInsDouyinBar.isHidden || DKSmartCleanChromeIsHidden(gInsDouyinBar)) return CGRectNull;
    CGRect cap = [gInsDockView layoutCapsuleFrameInSelf];
    if (CGRectIsEmpty(cap)) return CGRectNull;
    return [gInsDockView convertRect:cap toView:window];
}

BOOL DKInstagramDockFeedReady(void) {
    return DKInsDockMotionEnabled()
        && DKInstagramDockVisibleTabMask() != 0
        && gInsDockView != nil
        && gInsDockView.window != nil
        && !gInsDockView.isHidden
        && !gInsDockNativeCover;
}

BOOL DKInstagramDockIsCompact(void) {
    return gInsDockCompact;
}

BOOL DKInstagramDockMotionBusy(void) {
    if (!DKInstagramBottomDockActive()) return NO;
    if (DKInsDockUsesTikTok()) {
        return gInsDirectDragActive
            || [gInsDockView isTikTokPropertyAnimating]
            || (gInsTikTokSpringInit && DKTikTokSpringIsAnimating(&gInsTikTokSpring, CACurrentMediaTime()));
    }
    if (!gInsDockMotionInit) return NO;
    return gInsDockFollowing || gInsDirectDragActive
        || (gInsDockDisplayLink && !gInsDockDisplayLink.paused && DKDockMotionDefersLayout(&gInsDockMotion));
}

BOOL DKInstagramDockIsDirectDragging(void) {
    return gInsDirectDragActive;
}

BOOL DKInstagramDockIsCovered(void) {
    return DKInstagramBottomDockActive() && gInsDockNativeCover;
}

BOOL DKInstagramDockLineIsHidden(void) {
    return DKInstagramBottomDockActive() && DKInsDockHidesSiriaiLine()
        && gInsDockCompact && gInsSiriaiMaterialProgress >= DKSiriaiHiddenProgress - 0.01;
}

CGFloat DKInstagramDockCurrentShown(void) {
    if (DKInsDockUsesTikTok() && gInsTikTokSpringInit) {
        double p = gInsDockCompact ? 1.0 : 0.0;
        DKTikTokSpringEval(&gInsTikTokSpring, CACurrentMediaTime(), &p, NULL);
        return (CGFloat)DKTikTokClamp(p, 0.0, 1.0);
    }
    return (CGFloat)fmax(0.0, fmin(1.0, gInsDockProgress));
}

UIView *DKInstagramDockViewCurrent(void) {
    return gInsDockView;
}

static void DKInsDockSubmitTikTokSpringPlan(BOOL compact, const DKTikTokSpringAnimPlan *plan) {
    if (!plan || !gInsDockView) return;
    gInsDockCompact = compact;
    gInsDockProgress = compact ? 1.0 : 0.0;
    gInsDockShellX = 0.0;
    gInsDockShellY = 0.0;
    gInsHasSubmittedPose = NO;
    gInsTikTokPoseApplied = YES;

    [gInsDockView applyTikTokSpringState:&gInsTikTokSpring
                                duration:plan->duration
                                animated:(plan->needsAnimation != 0)];

    DKDockMotionResetWithStyle(&gInsDockMotion, DKDockPhysicsStyleTikTok, gInsDockProgress);

    DKDiagnosticRecordInteractionEvent(@"tiktok_dock_ins",
                                       plan->deformOnly ? @"boundary_rebound" : (compact ? @"collapse_launch" : @"expand_launch"),
                                       @{
                                           @"compact": @(compact),
                                           @"fromP": @(plan->fromProgress),
                                           @"toP": @(plan->toProgress),
                                           @"fromDeform": @(plan->fromDeform),
                                           @"omega0": @(plan->omega0),
                                           @"zeta": @(plan->zeta),
                                           @"initVel": @(plan->initialVelocity),
                                           @"duration": @(plan->duration),
                                           @"animated": @(plan->needsAnimation != 0),
                                       });

    UIWindow *window = gInsDockView.window;
    if (window && !plan->deformOnly) {
        CGRect capInWin = [gInsDockView convertRect:[gInsDockView layoutCapsuleFrameInSelf] toView:window];
        if (!CGRectIsEmpty(capInWin)) {
            CGFloat targetTop = CGRectGetMinY(capInWin);
            if (gInsPublishedDockWindow != window || fabs(targetTop - gInsPublishedDockTop) >= 0.01) {
                gInsPublishedDockWindow = window;
                gInsPublishedDockTop = targetTop;
                gInsPublishedDockExact = YES;
                DKProgressOffsetFollowLiveDockTopWithSpring(
                    window, targetTop, plan->needsAnimation != 0,
                    plan->omega0, plan->zeta, plan->initialVelocity, plan->duration);
                DKVideoPageChromeRefreshLiveDock();
            }
        }
    }

    NSUInteger gen = ++gInsTikTokSettleGen;
    if (plan->needsAnimation) {
        double waitSec = DKTikTokClamp(plan->duration + 0.03, 0.34, 0.98);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(waitSec * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (gInsTikTokSettleGen != gen) return;
            if (!DKInstagramBottomDockActive() || !DKInsDockUsesTikTok() || gInsDockNativeCover || !gInsDockView.window) return;
            if (gInsTikTokTrigger.active || DKTikTokSpringIsAnimating(&gInsTikTokSpring, CACurrentMediaTime())) return;
            gInsTikTokSpring.animating = 0;
            if (gInsDeferredBarSync && gInsDouyinBar) DKInsDockSyncBar(gInsDouyinBar);
            DKProgressOffsetFlushDeferredLayout();
        });
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gInsTikTokSettleGen != gen) return;
            if (!DKInstagramBottomDockActive() || gInsDockNativeCover || !gInsDockView.window) return;
            if (gInsTikTokTrigger.active) return;
            if (gInsDeferredBarSync && gInsDouyinBar) DKInsDockSyncBar(gInsDouyinBar);
            DKProgressOffsetFlushDeferredLayout();
        });
    }
}

static void DKInsDockRetargetTikTokCompactFromLive(BOOL compact, CGFloat swipeSpeedY, BOOL animated,
                                                   BOOL hasLiveStart, double liveP, double liveDeform) {
    if (!DKInstagramBottomDockActive() || gInsDockNativeCover || !gInsDockView) return;
    DKInsDockEnsureMotionInit();
    DKInsDockEnsureTikTokInit();
    DKInsDockPauseDisplayLink();
    gInsDockFollowing = NO;
    DKInsDockCancelSiriaiLineFade();
    gInsSiriaiFadeSession++;
    gInsSiriaiMaterialProgress = 1.0;

    gInsCachedVelocityAdaptive = DKPrefBool(DKKeyDockVelocityAdaptiveSpeed);
    BOOL canAnimate = animated && gInsDockView.window != nil && !gInsDockView.isHidden
        && !UIAccessibilityIsReduceMotionEnabled();

    DKTikTokSpringAnimPlan plan = {0};
    double now = CACurrentMediaTime();
    int launched = DKTikTokSpringRetargetFromLive(&gInsTikTokSpring, compact ? 1 : 0, now,
                                                  fabs((double)swipeSpeedY),
                                                  gInsCachedVelocityAdaptive ? 1 : 0,
                                                  canAnimate ? 1 : 0,
                                                  hasLiveStart ? 1 : 0, liveP, liveDeform, &plan);
    if (!launched && canAnimate && gInsTikTokPoseApplied && !hasLiveStart) {
        return;
    }
    DKInsDockSubmitTikTokSpringPlan(compact, &plan);
}

// 内部保活手势重目标化：不重置 gInsTikTokTrigger，保证同一次滑动中反复上下晃动均可实时 C1 反向。
static void DKInsDockRetargetTikTokCompact(BOOL compact, CGFloat swipeSpeedY, BOOL animated) {
    DKInsDockRetargetTikTokCompactFromLive(compact, swipeSpeedY, animated, NO, 0.0, 0.0);
}

static void DKInsDockSubmitBoundaryRebound(BOOL compact, double fromProgress, double deform, double deformVel) {
    if (!DKInstagramBottomDockActive() || gInsDockNativeCover || !gInsDockView) return;
    DKInsDockEnsureMotionInit();
    DKInsDockEnsureTikTokInit();
    DKTikTokSpringAnimPlan plan = {0};
    double now = CACurrentMediaTime();
    BOOL canAnimate = gInsDockView.window != nil && !gInsDockView.isHidden && !UIAccessibilityIsReduceMotionEnabled();
    if (canAnimate && DKTikTokSpringTriggerBoundaryPulse(&gInsTikTokSpring, compact ? 1 : 0,
                                                         fromProgress, deform, deformVel, now, &plan)) {
        DKInsDockSubmitTikTokSpringPlan(compact, &plan);
    } else {
        DKTikTokSpringReset(&gInsTikTokSpring, compact ? 1 : 0);
        DKInsDockSubmitTikTokSpringPlan(compact, &plan);
    }
}

BOOL DKInstagramDockBeginTikTokDrag(CGFloat startY) {
    if (!DKInstagramDockFeedReady() || !DKInsDockUsesTikTok()) return NO;
    DKInsDockEnsureMotionInit();
    DKInsDockEnsureTikTokInit();
    DKInsDockPauseDisplayLink();
    gInsDockFollowing = NO;
    DKInsDockCancelSiriaiLineFade();
    gInsSiriaiFadeSession++;
    gInsSiriaiMaterialProgress = 1.0;
    gInsCachedVelocityAdaptive = DKPrefBool(DKKeyDockVelocityAdaptiveSpeed);
    DKTikTokScrollTriggerBegin(&gInsTikTokTrigger, gInsTikTokSpring.compact, (double)startY);
    DKDiagnosticRecordInteractionEvent(@"tiktok_dock_ins", @"drag_begin", @{
        @"compact": @(gInsTikTokSpring.compact != 0),
        @"startY": @(startY),
    });
    return YES;
}

void DKInstagramDockUpdateTikTokDrag(CGFloat dx, CGFloat y, CGFloat velocityY,
                                     CGFloat scrollDeltaY, NSTimeInterval timestamp) {
    (void)timestamp;
    if (!gInsTikTokTrigger.active || !DKInstagramBottomDockActive() || !DKInsDockUsesTikTok()
        || gInsDockNativeCover || !gInsDockView.window) return;
    DKTikTokScrollTriggerResult res = DKTikTokScrollTriggerStep(
        &gInsTikTokTrigger, (double)dx, (double)y, (double)velocityY, (double)scrollDeltaY, 0);
    if (res.shouldTrigger) {
        BOOL hasLive = (fabs(res.liveDeform) > 1e-4 || (res.liveProgress > 0.001 && res.liveProgress < 0.999));
        DKInsDockRetargetTikTokCompactFromLive(res.targetCompact != 0, (CGFloat)res.speedPts, YES,
                                               hasLive, res.liveProgress, res.liveDeform);
    } else if (res.hasLivePose && !UIAccessibilityIsReduceMotionEnabled()
               && !DKTikTokSpringIsAnimating(&gInsTikTokSpring, CACurrentMediaTime())) {
        [gInsDockView applyTikTokLivePoseProgress:res.liveProgress
                                           deform:res.liveDeform
                                        expanding:(res.targetCompact == 0)];
    }
}

void DKInstagramDockUpdateTikTokHorizontalWake(CGFloat expandFraction, CGFloat strokePts,
                                               CGFloat speedPts, NSTimeInterval timestamp) {
    (void)timestamp;
    if (!gInsTikTokTrigger.active || !DKInstagramBottomDockActive() || !DKInsDockUsesTikTok()
        || gInsDockNativeCover || !gInsDockView.window) return;
    if (gInsTikTokTrigger.targetCompact == 1 && (expandFraction >= 0.18 || strokePts >= 14.0)) {
        gInsTikTokTrigger.targetCompact = 0;
        gInsTikTokTrigger.triggered = 1;
        DKInsDockRetargetTikTokCompact(NO, fabs(speedPts), YES);
    }
}

void DKInstagramDockEndTikTokDrag(CGFloat velocityY, NSInteger forcedCompact, BOOL forcedCancel) {
    DKInsDockPauseDisplayLink();
    if (!gInsTikTokTrigger.active) return;
    if (!DKInstagramBottomDockActive() || gInsDockNativeCover || !gInsDockView) {
        DKTikTokScrollTriggerReset(&gInsTikTokTrigger);
        return;
    }
    if (forcedCompact == 0 || forcedCompact == 1) {
        BOOL hadDeform = gInsTikTokTrigger.inPreTension || gInsTikTokTrigger.inSameDirDeform;
        double liveP = gInsTikTokTrigger.liveProgress;
        double liveD = gInsTikTokTrigger.liveDeform;
        DKTikTokScrollTriggerReset(&gInsTikTokTrigger);
        if (!forcedCancel) {
            DKInsDockRetargetTikTokCompact(forcedCompact != 0, fabs(velocityY), YES);
        } else if (hadDeform) {
            DKInsDockSubmitBoundaryRebound(forcedCompact != 0, liveP, liveD, 0.0);
        } else if (!DKTikTokSpringIsAnimating(&gInsTikTokSpring, CACurrentMediaTime())) {
            gInsTikTokSpring.animating = 0;
            if (gInsDeferredBarSync && gInsDouyinBar) DKInsDockSyncBar(gInsDouyinBar);
            DKProgressOffsetFlushDeferredLayout();
        }
        return;
    }
    DKTikTokScrollTriggerResult res = DKTikTokScrollTriggerStep(
        &gInsTikTokTrigger, 0.0, gInsTikTokTrigger.lastY, (double)velocityY, 0.0, 1);
    if (res.shouldTrigger && !forcedCancel) {
        BOOL hasLive = (fabs(res.liveDeform) > 1e-4 || (res.liveProgress > 0.001 && res.liveProgress < 0.999));
        DKInsDockRetargetTikTokCompactFromLive(res.targetCompact != 0, (CGFloat)res.speedPts, YES,
                                               hasLive, res.liveProgress, res.liveDeform);
    } else if (res.shouldRebound) {
        DKInsDockSubmitBoundaryRebound(res.targetCompact != 0, res.liveProgress,
                                       res.reboundDeform, res.reboundVel);
    } else if (!DKTikTokSpringIsAnimating(&gInsTikTokSpring, CACurrentMediaTime())) {
        gInsTikTokSpring.animating = 0;
        if (gInsDeferredBarSync && gInsDouyinBar) DKInsDockSyncBar(gInsDouyinBar);
        DKProgressOffsetFlushDeferredLayout();
    }
}

void DKInstagramDockTriggerTikTokCompact(BOOL compact, CGFloat swipeSpeedY, BOOL animated) {
    DKTikTokScrollTriggerReset(&gInsTikTokTrigger);
    DKInsDockRetargetTikTokCompact(compact, swipeSpeedY, animated);
}

BOOL DKInstagramDockBeginFeedDrag(CGPoint originInWindow, BOOL *caughtMotion) {
    if (caughtMotion) *caughtMotion = NO;
    if (!DKInstagramDockFeedReady()) return NO;
    DKInsDockEnsureMotionInit();
    BOOL active = NO;
    double p0 = 0.0, sx0 = 0.0, sy0 = 0.0;
    DKInsDockReadPresentedPose(&p0, &sx0, &sy0, &active);
    if (caughtMotion) *caughtMotion = active;

    double gx = 0.5, gy = 0.5;
    DKInsComputeGripInDock(originInWindow, &gx, &gy);
    BOOL keepSiriaiFaded = DKInsDockUsesSiriai()
        && DKSiriaiShouldPreserveHiddenLine(gInsDockCompact ? 1 : 0, DKInsDockHidesSiriaiLine() ? 1 : 0,
                                            gInsSiriaiFadingLine ? 1 : 0, gInsSiriaiMaterialProgress);
    gInsDockFollowing = YES;
    if (keepSiriaiFaded) {
        gInsSiriaiFadingLine = YES;
    } else {
        DKInsDockCancelSiriaiLineFade();
        gInsSiriaiFadeSession++;
    }
    gInsCachedPhysicsEnabled = DKDockPhysicsEnabled();
    gInsCachedVelocityAdaptive = DKPrefBool(DKKeyDockVelocityAdaptiveSpeed);
    // 中断回弹时，手势判定与弹簧必须从同一帧起步，不能混用上一帧的目标端点。
    gInsDockProgress = p0;
    gInsDockShellX = sx0;
    gInsDockShellY = sy0;
    [gInsDockView beginMotionWithAnchorProgress:p0];
    DKDockMotionSetPhysicsEnabled(&gInsDockMotion, gInsCachedPhysicsEnabled ? 1 : 0);
    DKDockMotionSetVelocityAdaptive(&gInsDockMotion, gInsCachedVelocityAdaptive ? 1 : 0);
    DKDockMotionBegin2D(&gInsDockMotion, p0, sx0, sy0, gx, gy);
    DKInsDockStartDisplayLink();
    return YES;
}

void DKInstagramDockUpdateFeedDragMotion(CGFloat target, CGFloat translationY, CGFloat velocityY,
                                         CGFloat windowX, NSTimeInterval timestamp) {
    if (!gInsDockFollowing || gInsDockNativeCover || !gInsDockView.window
        || gInsDockView.hidden || !gInsDockView.visibleTabMask) return;
    double gx = 0.5, gy = 0.5;
    DKInsComputeGripInDock(CGPointMake(windowX, CGRectGetMidY(gInsDockView.window.bounds)), &gx, &gy);
    if (gInsSiriaiFadingLine && DKSiriaiDragShouldWakeHiddenLine(target) && DKInsDockUsesSiriai()) {
        DKInsDockCancelSiriaiLineFade();
        gInsSiriaiFadeSession++;
    }
    DKDockMotionInput2D(&gInsDockMotion, target, 0.0, translationY, 0.0, velocityY, gx, gy, timestamp);
    DKInsDockStartDisplayLink();
}

void DKInstagramDockUpdateFeedDragMotion2D(CGFloat target, CGFloat translationX, CGFloat translationY,
                                           CGFloat velocityX, CGFloat velocityY,
                                           CGPoint windowPoint, NSTimeInterval timestamp) {
    if (!gInsDockFollowing || gInsDockNativeCover || !gInsDockView.window
        || gInsDockView.hidden || !gInsDockView.visibleTabMask) return;
    double gx = 0.5, gy = 0.5;
    DKInsComputeGripInDock(windowPoint, &gx, &gy);
    if (gInsSiriaiFadingLine && DKSiriaiDragShouldWakeHiddenLine(target) && DKInsDockUsesSiriai()) {
        DKInsDockCancelSiriaiLineFade();
        gInsSiriaiFadeSession++;
    }
    DKDockMotionInput2D(&gInsDockMotion, target, translationX, translationY,
                        velocityX, velocityY, gx, gy, timestamp);
    DKInsDockStartDisplayLink();
}

void DKInstagramDockEndFeedDrag2D(BOOL compact, CGFloat velocityX, CGFloat velocityY, BOOL cancelReturn) {
    if (!gInsDockFollowing) return;
    gInsDockFollowing = NO;
    gInsDockCompact = compact;
    double endpoint = compact ? 1.0 : 0.0;
    BOOL preserveFaded = compact && DKInsDockUsesSiriai() && gInsDockProgress >= 0.92
        && DKSiriaiShouldPreserveHiddenLine(1, DKInsDockHidesSiriaiLine() ? 1 : 0,
                                            gInsSiriaiFadingLine ? 1 : 0, gInsSiriaiMaterialProgress);
    if (preserveFaded) {
        gInsSiriaiFadingLine = YES;
        gInsSiriaiFadeGeneration++;
    } else {
        DKInsDockCancelSiriaiLineFade();
        gInsSiriaiFadeSession++;
    }
    if (!DKInstagramBottomDockActive() || gInsDockNativeCover || UIAccessibilityIsReduceMotionEnabled()) {
        DKInsDockPauseDisplayLink();
        gInsSiriaiMaterialProgress = (DKInsDockUsesSiriai() && compact)
            ? (DKInsDockHidesSiriaiLine() ? DKSiriaiHiddenProgress : DKSiriaiWhiteProgress) : 1.0;
        DKDockMotionResetWithStyle(&gInsDockMotion, DKInsDockDesiredPhysicsStyle(), endpoint);
        DKInsDockApplyFramePose(gInsDockMotion.frame, YES);
        return;
    }
    DKDockMotionSetPhysicsEnabled(&gInsDockMotion, DKDockPhysicsEnabled());
    DKDockMotionSetVelocityAdaptive(&gInsDockMotion, DKPrefBool(DKKeyDockVelocityAdaptiveSpeed) ? 1 : 0);
    DKDockMotionRelease2D(&gInsDockMotion, endpoint, velocityX, velocityY, cancelReturn ? 1 : 0);
    DKInsDockStartDisplayLink();
}

void DKInstagramDockEndFeedDrag(BOOL compact, CGFloat velocityY, BOOL cancelReturn) {
    DKInstagramDockEndFeedDrag2D(compact, 0.0, velocityY, cancelReturn);
}

void DKInstagramDockSetCompact(BOOL compact, BOOL animated) {
    if (DKInsDockUsesTikTok()) {
        DKInstagramDockTriggerTikTokCompact(compact, 480.0, animated);
        return;
    }
    DKInsDockEnsureMotionInit();
    gInsDockFollowing = NO;
    gInsDockCompact = compact;
    double endpoint = compact ? 1.0 : 0.0;
    DKInsDockCancelSiriaiLineFade();
    gInsSiriaiFadeSession++;
    if (!animated || !DKInstagramDockFeedReady() || UIAccessibilityIsReduceMotionEnabled()) {
        DKInsDockPauseDisplayLink();
        gInsSiriaiMaterialProgress = (DKInsDockUsesSiriai() && compact)
            ? (DKInsDockHidesSiriaiLine() ? DKSiriaiHiddenProgress : DKSiriaiWhiteProgress) : 1.0;
        DKDockMotionResetWithStyle(&gInsDockMotion, DKInsDockDesiredPhysicsStyle(), endpoint);
        DKInsDockApplyFramePose(gInsDockMotion.frame, YES);
        return;
    }
    DKDockMotionSetPhysicsEnabled(&gInsDockMotion, DKDockPhysicsEnabled());
    DKDockMotionRelease2D(&gInsDockMotion, endpoint, 0.0, 0.0, 0);
    DKInsDockStartDisplayLink();
}

void DKInstagramDockReconcileIdle(BOOL hasActivePan) {
    gInsDockLastFrame = 0.0;
    if (hasActivePan || !DKInstagramBottomDockActive()) return;
    if (gInsTikTokTrigger.active) {
        DKInstagramDockEndTikTokDrag(0.0, gInsDockCompact ? 1 : 0, YES);
    } else if (gInsDockFollowing) {
        DKInstagramDockEndFeedDrag2D(gInsDockCompact, 0.0, 0.0, YES);
    } else if (DKInsDockUsesSiriai() && gInsDockCompact && !gInsSiriaiFadingLine) {
        DKInsDockScheduleSiriaiLineFadeIfNeeded();
    }
}

#pragma mark - Hooks

@interface AWENormalModeTabBar (DKInsSnapshotHooks)
- (id)awe_snapshotImageView;
- (id)awe_snapshotImageViewAfterScreenUpdates:(BOOL)afterUpdates;
- (id)awe_snapshotImageAfterScreenUpdates:(BOOL)afterUpdates;
- (id)awe_snapshotImage;
- (id)awe_snapshotImageOptimize:(BOOL)optimize;
@end

static DKInstagramDockView *DKInsDockForSnapshot(AWENormalModeTabBar *bar) {
    if (!NSThread.isMainThread || !bar || !gInsDockView || gInsDockNativeCover || !DKInstagramBottomDockActive()) {
        return nil;
    }
    if (bar != gInsDouyinBar && gInsDockView.superview != bar) {
        return nil;
    }
    if (CGRectIsEmpty([gInsDockView capsuleFrameInSelf])) {
        [gInsDockView layoutIfNeeded];
    }
    return gInsDockView;
}

static UIView *DKInsMakeResizableTransitionSnapshot(DKInstagramDockView *dock, CGRect rect) {
    if (!dock || CGRectIsEmpty(rect)) return nil;
    UIImageView *replica = [dock makeLiveTransitionReplicaView];
    if (!replica) return nil;
    if (CGRectEqualToRect(rect, dock.bounds)) {
        return replica;
    }
    UIView *slice = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, rect.size.width, rect.size.height)];
    slice.userInteractionEnabled = NO;
    slice.backgroundColor = UIColor.clearColor;
    slice.clipsToBounds = NO;
    replica.frame = CGRectOffset(dock.bounds, -rect.origin.x, -rect.origin.y);
    [slice addSubview:replica];
    return slice;
}

%hook AWENormalModeTabBar

- (void)layoutSubviews {
    %orig;
    DKInsDockSyncBar(self);
}

- (void)setBackgroundColor:(UIColor *)backgroundColor {
    if (DKInstagramBottomDockActive() && (self == gInsDouyinBar || (gInsDockView && gInsDockView.superview == self))
        && backgroundColor && CGColorGetAlpha(backgroundColor.CGColor) > 0.001) {
        %orig(UIColor.clearColor);
        return;
    }
    %orig;
}

- (void)switchToLightModeWithProgress:(double)progress businessID:(id)businessID {
    %orig;
    DKInsDockSuppressNativeViewsNonAnimated(self);
}

- (UIView *)snapshotViewAfterScreenUpdates:(BOOL)afterUpdates {
    UIView *snapshot = [DKInsDockForSnapshot(self) makeLiveTransitionReplicaView];
    if (snapshot) return snapshot;
    return %orig;
}

- (UIView *)resizableSnapshotViewFromRect:(CGRect)rect afterScreenUpdates:(BOOL)afterUpdates withCapInsets:(UIEdgeInsets)capInsets {
    UIView *snapshot = DKInsMakeResizableTransitionSnapshot(DKInsDockForSnapshot(self), rect);
    if (snapshot) return snapshot;
    return %orig;
}

- (BOOL)drawViewHierarchyInRect:(CGRect)rect afterScreenUpdates:(BOOL)afterUpdates {
    DKInstagramDockView *dock = DKInsDockForSnapshot(self);
    if (dock) {
        UIImage *img = [dock transitionImage];
        if (img) {
            [img drawInRect:rect];
            return YES;
        }
    }
    return %orig;
}

- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (DKInstagramBottomDockActive() && self == gInsDouyinBar && subview != gInsDockView) {
        DKInsDockSuppressNativeViewsInBar(self);
        DKInsDockSyncNativeCover(self);
    }
}

- (void)setHidden:(BOOL)hidden {
    BOOL wasHidden = self.isHidden;
    %orig;
    if (!hidden && DKInstagramBottomDockActive() && self == gInsDouyinBar) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            DKInsDockSuppressNativeViewsInBar(self);
        }];
        [CATransaction commit];
        if (wasHidden) DKProgressOffsetRequestDockResync();
    }
}

- (void)setAlpha:(CGFloat)alpha {
    CGFloat prevAlpha = self.alpha;
    %orig;
    if (alpha > 0.01 && DKInstagramBottomDockActive() && self == gInsDouyinBar) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            DKInsDockSuppressNativeViewsInBar(self);
        }];
        [CATransaction commit];
        if (prevAlpha <= 0.01) DKProgressOffsetRequestDockResync();
    }
}

- (void)didMoveToWindow {
    %orig;
    if (!self.window && self == gInsDouyinBar) {
        DKInsDockPauseDisplayLink();
        return;
    }
    DKInsDockSyncBar(self);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    // 聊天页/详情页等二级 push 页面中宿主底栏被隐藏（hidden=YES 或祖先隐藏）：
    // 必须立刻返回 nil 放行触摸给当前页面的底部输入栏/控件，严禁隐形 INS Dock 拦截点击！
    if (self.isHidden || !self.userInteractionEnabled || self.alpha < 0.01) {
        return nil;
    }
    for (UIView *ancestor = self.superview; ancestor; ancestor = ancestor.superview) {
        if (ancestor.isHidden || ancestor.alpha < 0.01) return nil;
    }
    if (DKInstagramBottomDockActive() && gInsDockView && gInsDockView.superview == self
        && !gInsDockNativeCover && !gInsDockView.isHidden) {
        if (DKSmartCleanChromeIsHidden(self)) return nil;
        CGPoint inDock = [self convertPoint:point toView:gInsDockView];
        UIView *dockHit = [gInsDockView hitTest:inDock withEvent:event];
        if (dockHit) return dockHit;
        return DKProgressOffsetDockHitTest(self, point, event);
    }
    return %orig;
}

%end

// 原生自定义覆盖层进退场时同步让位（仅在 INS 底栏开启时拦截，绝不抢占原生模式 DKGlassTabBar 的过渡回调！）
%group DKInsDockNativeCoverHooks
%hook AWENormalModeTabBar

- (void)updateCustomCoverViewWithModel:(id)model {
    %orig;
    if (!DKInstagramBottomDockActive()) return;
    DKInsDockSyncNativeCover(self);
    DKTabBarNativeCoverObserveTransitions(self, ^(UIView *cur) {
        DKInsDockSyncNativeCover((AWENormalModeTabBar *)cur);
    });
}

- (void)p_showCustomCoverView:(id)model {
    %orig;
    if (!DKInstagramBottomDockActive()) return;
    DKInsDockSyncNativeCover(self);
    DKTabBarNativeCoverObserveTransitions(self, ^(UIView *cur) {
        DKInsDockSyncNativeCover((AWENormalModeTabBar *)cur);
    });
}

- (void)p_hideCustomCoverView {
    %orig;
    if (!DKInstagramBottomDockActive()) return;
    DKInsDockSyncNativeCover(self);
    DKTabBarNativeCoverObserveTransitions(self, ^(UIView *cur) {
        DKInsDockSyncNativeCover((AWENormalModeTabBar *)cur);
    });
}

- (void)setCustomCoverView:(UIView *)cover {
    %orig;
    if (!DKInstagramBottomDockActive()) return;
    DKInsDockSyncNativeCover(self);
}

%end
%end

// 实时同步 Direct（消息）未读角标
%hook AWENormalModeTabBarGeneralButton

- (id)p_showBadgeWithStyle:(unsigned long long)style count:(long long)count text:(id)text config:(id)config {
    id r = %orig;
    if (DKInstagramBottomDockActive()) DKInsDockScheduleBadgeSync();
    return r;
}

- (void)hideBadge {
    %orig;
    if (DKInstagramBottomDockActive()) DKInsDockScheduleBadgeSync();
}

%end

%hook AWENormalModeTabBarBadgeContainerView

- (void)layoutSubviews {
    %orig;
    if (DKInstagramBottomDockActive()) DKInsDockScheduleBadgeSync();
}

%end

// 监听底栏控制器切页，保证任何原生跳转都会实时同步灰胶囊位置与角标。
%hook AWENormalModeTabBarController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKInsEnsureDockTraitObserver(self.viewIfLoaded);
    DKInsSchedulePageAppearanceRefresh();
    if (DKInstagramBottomDockActive()) {
        DKProgressOffsetRequestDockResync();
    }
}

- (void)awe_themeReload {
    %orig;
    if (!DKInsIsNativeSystemThemeSyncing() && self.viewIfLoaded.window) {
        DKInsSchedulePageAppearanceRefresh();
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    %orig;
    if (self.viewIfLoaded.window && previous.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
        DKInsSchedulePageAppearanceRefresh();
    }
}

- (void)setSelectedIndex:(NSUInteger)selectedIndex {
    %orig;
    if (DKInstagramBottomDockActive()) {
        DKInstagramDockSyncSelection();
    }
}

- (void)setSelectedViewController:(UIViewController *)selectedViewController {
    %orig;
    if (DKInstagramBottomDockActive()) {
        DKInstagramDockSyncSelection();
    }
}

%end

@interface AWEFakeTabBar : UITabBar
@property (nonatomic, weak) UITabBar *realBar;
- (id)awe_snapshotImageView;
- (id)awe_snapshotImageViewAfterScreenUpdates:(BOOL)afterUpdates;
- (id)awe_snapshotImageAfterScreenUpdates:(BOOL)afterUpdates;
- (id)awe_snapshotImage;
- (id)awe_snapshotImageOptimize:(BOOL)optimize;
@end

static AWENormalModeTabBar *DKInsTargetBarForFakeTabBar(AWEFakeTabBar *fakeBar) {
    if (!fakeBar || !gInsDouyinBar) return nil;
    UITabBar *real = [fakeBar respondsToSelector:@selector(realBar)] ? fakeBar.realBar : nil;
    if (!real || real == (UITabBar *)gInsDouyinBar
        || (fakeBar.window && fakeBar.window == gInsDouyinBar.window)) {
        return gInsDouyinBar;
    }
    return nil;
}

%group DKInsDockLightModeSetupHooks
%hook AWENormalModeTabBar

- (void)setupWithLightMode:(BOOL)lightMode businessID:(id)businessID {
    %orig;
    DKInsDockSuppressNativeViewsNonAnimated(self);
}

- (void)tabBarBlurView:(id)blurView didSetBackgroundColor:(id)color {
    %orig;
    DKInsDockSuppressNativeViewsNonAnimated(self);
}

%end
%end

%group DKInsDockHambSkinProgressHooks
%hook AWENormalModeTabBar

- (void)updateBackgroundImagesByHambLightModeWithProgress:(double)progress {
    %orig;
    DKInsDockSuppressNativeViewsNonAnimated(self);
}

- (void)showBackgroundImagesByHambWithProgress:(double)progress needReloadRenderer:(BOOL)reload {
    %orig;
    DKInsDockSuppressNativeViewsNonAnimated(self);
}

%end
%end

%group DKInsDockCompactLightHooks
%hook AWENormalModeTabBar

- (void)setBackgroundImagesHidden:(BOOL)hidden {
    %orig;
    DKInsDockSuppressNativeViewsNonAnimated(self);
}

%end
%end

%group DKInsDockAweSnapshotHooks
%hook AWENormalModeTabBar

- (id)awe_snapshotImageView {
    UIImageView *snapshot = [DKInsDockForSnapshot(self) makeLiveTransitionReplicaView];
    if (snapshot) return snapshot;
    return %orig;
}

- (id)awe_snapshotImageViewAfterScreenUpdates:(BOOL)afterUpdates {
    UIImageView *snapshot = [DKInsDockForSnapshot(self) makeLiveTransitionReplicaView];
    if (snapshot) return snapshot;
    return %orig;
}

- (id)awe_snapshotImageAfterScreenUpdates:(BOOL)afterUpdates {
    UIImage *image = [DKInsDockForSnapshot(self) transitionImage];
    if (image) return image;
    return %orig;
}

%end
%end

%group DKInsDockAweSnapshotExtraHooks
%hook AWENormalModeTabBar

- (id)awe_snapshotImage {
    UIImage *image = [DKInsDockForSnapshot(self) transitionImage];
    if (image) return image;
    return %orig;
}

- (id)awe_snapshotImageOptimize:(BOOL)optimize {
    UIImage *image = [DKInsDockForSnapshot(self) transitionImage];
    if (image) return image;
    return %orig;
}

%end
%end

%group DKInsDockFakeTabBarSnapshotHooks
%hook AWEFakeTabBar

- (void)layoutSubviews {
    %orig;
    if (DKInstagramBottomDockActive()) {
        DKInsDockSuppressFakeTabBarViews(self);
    }
}

- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (DKInstagramBottomDockActive()) {
        DKInsDockSuppressFakeTabBarViews(self);
    }
}

- (void)setBackgroundColor:(UIColor *)backgroundColor {
    if (DKInstagramBottomDockActive() && backgroundColor && CGColorGetAlpha(backgroundColor.CGColor) > 0.001) {
        %orig(UIColor.clearColor);
        return;
    }
    %orig;
}

- (void)setHidden:(BOOL)hidden {
    %orig;
    if (!hidden && DKInstagramBottomDockActive()) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            DKInsDockSuppressFakeTabBarViews(self);
        }];
        [CATransaction commit];
    }
}

- (void)setAlpha:(CGFloat)alpha {
    %orig;
    if (alpha > 0.01 && DKInstagramBottomDockActive()) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            DKInsDockSuppressFakeTabBarViews(self);
        }];
        [CATransaction commit];
    }
}

- (UIView *)snapshotViewAfterScreenUpdates:(BOOL)afterUpdates {
    AWENormalModeTabBar *target = DKInsTargetBarForFakeTabBar(self);
    if (target) {
        UIView *snapshot = [DKInsDockForSnapshot(target) makeLiveTransitionReplicaView];
        if (snapshot) return snapshot;
    }
    return %orig;
}

- (UIView *)resizableSnapshotViewFromRect:(CGRect)rect afterScreenUpdates:(BOOL)afterUpdates withCapInsets:(UIEdgeInsets)capInsets {
    AWENormalModeTabBar *target = DKInsTargetBarForFakeTabBar(self);
    if (target) {
        UIView *snapshot = DKInsMakeResizableTransitionSnapshot(DKInsDockForSnapshot(target), rect);
        if (snapshot) return snapshot;
    }
    return %orig;
}

- (BOOL)drawViewHierarchyInRect:(CGRect)rect afterScreenUpdates:(BOOL)afterUpdates {
    AWENormalModeTabBar *target = DKInsTargetBarForFakeTabBar(self);
    if (target) {
        DKInstagramDockView *dock = DKInsDockForSnapshot(target);
        UIImage *img = [dock transitionImage];
        if (img) {
            [img drawInRect:rect];
            return YES;
        }
    }
    return %orig;
}

- (id)awe_snapshotImageView {
    AWENormalModeTabBar *target = DKInsTargetBarForFakeTabBar(self);
    if (DKInstagramBottomDockActive() && target) {
        UIImageView *snapshot = [DKInsDockForSnapshot(target) makeLiveTransitionReplicaView];
        if (snapshot) return snapshot;
    }
    return %orig;
}

%end
%end

%group DKInsDockFakeTabBarSnapshotViewExtraHooks
%hook AWEFakeTabBar

- (id)awe_snapshotImageViewAfterScreenUpdates:(BOOL)afterUpdates {
    AWENormalModeTabBar *target = DKInsTargetBarForFakeTabBar(self);
    if (DKInstagramBottomDockActive() && target) {
        UIImageView *snapshot = [DKInsDockForSnapshot(target) makeLiveTransitionReplicaView];
        if (snapshot) return snapshot;
    }
    return %orig;
}

%end
%end

%group DKInsDockFakeTabBarSnapshotImageHooks
%hook AWEFakeTabBar

- (id)awe_snapshotImageAfterScreenUpdates:(BOOL)afterUpdates {
    AWENormalModeTabBar *target = DKInsTargetBarForFakeTabBar(self);
    if (DKInstagramBottomDockActive() && target) {
        UIImage *img = [DKInsDockForSnapshot(target) transitionImage];
        if (img) return img;
    }
    return %orig;
}

- (id)awe_snapshotImage {
    AWENormalModeTabBar *target = DKInsTargetBarForFakeTabBar(self);
    if (DKInstagramBottomDockActive() && target) {
        UIImage *img = [DKInsDockForSnapshot(target) transitionImage];
        if (img) return img;
    }
    return %orig;
}

%end
%end

%group DKInsDockFakeTabBarSnapshotOptimizeHooks
%hook AWEFakeTabBar

- (id)awe_snapshotImageOptimize:(BOOL)optimize {
    AWENormalModeTabBar *target = DKInsTargetBarForFakeTabBar(self);
    if (DKInstagramBottomDockActive() && target) {
        UIImage *img = [DKInsDockForSnapshot(target) transitionImage];
        if (img) return img;
    }
    return %orig;
}

%end
%end

%ctor {
    %init;
    Class barClass = NSClassFromString(@"AWENormalModeTabBar");
    if (barClass
        && class_getInstanceMethod(barClass, @selector(setupWithLightMode:businessID:))
        && class_getInstanceMethod(barClass, @selector(tabBarBlurView:didSetBackgroundColor:))) {
        %init(DKInsDockLightModeSetupHooks);
    }
    if (barClass
        && class_getInstanceMethod(barClass, @selector(updateBackgroundImagesByHambLightModeWithProgress:))
        && class_getInstanceMethod(barClass, @selector(showBackgroundImagesByHambWithProgress:needReloadRenderer:))) {
        %init(DKInsDockHambSkinProgressHooks);
    }
    if (barClass && class_getInstanceMethod(barClass, @selector(setBackgroundImagesHidden:))) {
        %init(DKInsDockCompactLightHooks);
    }
    if (barClass
        && [barClass instancesRespondToSelector:@selector(awe_snapshotImageView)]
        && [barClass instancesRespondToSelector:@selector(awe_snapshotImageViewAfterScreenUpdates:)]
        && [barClass instancesRespondToSelector:@selector(awe_snapshotImageAfterScreenUpdates:)]) {
        %init(DKInsDockAweSnapshotHooks);
    }
    if (barClass
        && [barClass instancesRespondToSelector:@selector(awe_snapshotImage)]
        && [barClass instancesRespondToSelector:@selector(awe_snapshotImageOptimize:)]) {
        %init(DKInsDockAweSnapshotExtraHooks);
    }
    Class fakeBarClass = NSClassFromString(@"AWEFakeTabBar");
    if (fakeBarClass && [fakeBarClass instancesRespondToSelector:@selector(awe_snapshotImageView)]) {
        %init(DKInsDockFakeTabBarSnapshotHooks);
        if ([fakeBarClass instancesRespondToSelector:@selector(awe_snapshotImageViewAfterScreenUpdates:)]) {
            %init(DKInsDockFakeTabBarSnapshotViewExtraHooks);
        }
        if ([fakeBarClass instancesRespondToSelector:@selector(awe_snapshotImageAfterScreenUpdates:)]
            && [fakeBarClass instancesRespondToSelector:@selector(awe_snapshotImage)]) {
            %init(DKInsDockFakeTabBarSnapshotImageHooks);
        }
        if ([fakeBarClass instancesRespondToSelector:@selector(awe_snapshotImageOptimize:)]) {
            %init(DKInsDockFakeTabBarSnapshotOptimizeHooks);
        }
    }
    if (barClass
        && class_getInstanceMethod(barClass, NSSelectorFromString(@"isDisplayingCustomCoverView"))
        && class_getInstanceMethod(barClass, NSSelectorFromString(@"updateCustomCoverViewWithModel:"))
        && class_getInstanceMethod(barClass, NSSelectorFromString(@"p_showCustomCoverView:"))
        && class_getInstanceMethod(barClass, NSSelectorFromString(@"p_hideCustomCoverView"))
        && class_getInstanceMethod(barClass, NSSelectorFromString(@"setCustomCoverView:"))) {
        %init(DKInsDockNativeCoverHooks);
    }
}
