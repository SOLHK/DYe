//
//  DKInstagramDockHooks.xm
//  DYKiller / Dye
//
//  Instagram Reels 液态玻璃五栏底栏挂载、全真实页面路由、实时未读角标镜像，
//  统一双轴 120Hz 物理引擎（左右微拉 / 快速横推 / 斜向拖动 / 边角受力 / 动画中断无瞬移接管）
//  以及 TikTok / SiriAI 动态收缩联动。
//

#import "DKInstagramStyle.h"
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
#import "DKTabBarNativeCover.h"
#import "DKTabBarPagePan.h"
#import "DKTopBarMotionController.h"
#import "DKUtils.h"
#import "DKVideoFullscreen.h"
#import "DKViewAdjust.h"
#import "DouyinHeaders.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

static __weak AWENormalModeTabBar *gInsDouyinBar = nil;
static DKInstagramDockView *gInsDockView = nil;
static NSHashTable<UIWindowScene *> *gInsDockObservedScenes = nil;
static NSHashTable<UIView *> *gInsSuppressedNativeViews = nil;
static BOOL gInsDockNativeCover = NO;
static BOOL gInsBadgeSyncScheduled = NO;

// 统一双轴 120Hz 物理状态（INS / TikTok / SiriAI 共享内核、独立调校参数）
static DKDockMotion gInsDockMotion;
static DKDockFrame gInsSubmittedFrame;
static BOOL gInsHasSubmittedPose = NO;
static DKDisplayedDock2D gInsPrevDockPose, gInsLastDockPose;
static BOOL gInsDockMotionInit = NO;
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
static UIGestureRecognizer *gInsDirectPan = nil;

static void DKInsDockSyncBar(AWENormalModeTabBar *bar);

static BOOL DKInsDockMotionEnabled(void) {
    return DKInstagramBottomDockActive()
        && DKTabBarCollapseUsesFeedMotion(DKTabBarCollapseCurrentSide());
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
    //  - TikTok 收缩档：TikTok Q 弹丝滑物理（与原生玻璃底栏 TikTok 交互共享更强物理内核）；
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
    // 120Hz 亚像素连续联动：消除原先 0.75pt/0.45pt 粗量化在 TikTok 8pt 行程内仅跳变 ~10 次造成的肉眼卡顿阶梯感；
    // 运动帧走 O(1) 纯浮点位移快路径 DKProgressOffsetFollowLiveDockTop（~0.01ms/帧），落位帧走精确对齐。
    const CGFloat stepQuantum = 0.015;
    BOOL same = exact ? (fabs(top - gInsPublishedDockTop) < 1e-4) : (fabs(top - gInsPublishedDockTop) < stepQuantum);
    BOOL shouldPublish = !same || (exact && !gInsPublishedDockExact);
    gInsPublishedDockExact = exact;
    if (!shouldPublish) return;
    gInsPublishedDockTop = top;
    if (exact) {
        DKProgressOffsetRefreshDock();
    } else {
        DKProgressOffsetFollowLiveDockTop(window, top, NO);
    }
    DKVideoPageChromeRefreshLiveDock();
}

static void DKInsDockApplyFramePose(DKDockFrame frame, BOOL forceSubmit) {
    static double sSubmittedMat = 1.0;
    gInsDockProgress = frame.progress;
    gInsDockShellX = frame.shellX;
    gInsDockShellY = frame.shellY;
    if (!gInsDockView) return;
    BOOL matChanged = fabs(gInsSiriaiMaterialProgress - sSubmittedMat) > 0.0004;
    if (!forceSubmit && gInsHasSubmittedPose && !matChanged && !DKDockVisibleFrameChanged(gInsSubmittedFrame, frame)) {
        return;
    }
    gInsSubmittedFrame = frame;
    sSubmittedMat = gInsSiriaiMaterialProgress;
    BOOL siriai = DKInsDockUsesSiriai();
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

// 采样宿主底栏文字明暗：浅色页面自动切换浅色液态玻璃+深墨色图标，视频流保持深色液态玻璃黑。
static BOOL DKInsHostColorIsDarkInk(UIColor *color, UITraitCollection *traits) {
    if (!color) return NO;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([resolved getRed:&r green:&g blue:&b alpha:&a]) {
        if (a < 0.25) return NO;
        CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        return lum < 0.45;
    }
    CGFloat w = 0;
    if ([resolved getWhite:&w alpha:&a]) {
        if (a < 0.25) return NO;
        return w < 0.45;
    }
    return NO;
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
            DKInstagramDockRefresh();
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

static BOOL DKInsDetectHostLightPage(AWENormalModeTabBar *bar) {
    if (!bar) return NO;
    DKInsBottomTab curTab = DKInsCurrentActiveBottomTab();
    if (curTab == DKInsBottomTabReels) return NO;

    // 关键优先级：INS 首页信息流 / INS 消息页 / INS 个人主页直接跟随系统深浅色外观，
    // 绝不被底层仍处于暗色视频流的原生 tabBarButtons 白字误导成白底白图标！
    if (DKInstagramHomeFeedIsVisible() || (curTab == DKInsBottomTabHome && DKInsIsOnDoubleColumnHome())) {
        return DKInsPageInterfaceStyle(bar) == UIUserInterfaceStyleLight;
    }
    if ((curTab == DKInsBottomTabDirect && DKInstagramMessagesUIActive())
        || (curTab == DKInsBottomTabProfile && DKInstagramProfileUIActive())) {
        return DKInsPageInterfaceStyle(bar) == UIUserInterfaceStyleLight;
    }

    id buttons = nil;
    @try { buttons = [bar valueForKey:@"tabBarButtons"]; } @catch (__unused NSException *e) {}
    if ([buttons isKindOfClass:NSArray.class]) {
        UITraitCollection *traits = bar.traitCollection;
        for (id btn in (NSArray *)buttons) {
            if (![btn isKindOfClass:UIView.class]) continue;
            UIView *v = (UIView *)btn;
            for (UIView *sub in v.subviews) {
                for (UIView *leaf in sub.subviews) {
                    if ([leaf isKindOfClass:UILabel.class]) {
                        UILabel *lbl = (UILabel *)leaf;
                        if (lbl.text.length > 0 && lbl.textColor) {
                            return DKInsHostColorIsDarkInk(lbl.textColor, traits);
                        }
                    }
                }
                if ([sub isKindOfClass:UILabel.class]) {
                    UILabel *lbl = (UILabel *)sub;
                    if (lbl.text.length > 0 && lbl.textColor) {
                        return DKInsHostColorIsDarkInk(lbl.textColor, traits);
                    }
                }
            }
        }
    }
    return NO;
}

static void DKInsDockSyncAppearance(AWENormalModeTabBar *bar, BOOL animated) {
    if (!bar || DKCommentFullPanelOnScreen()) return;
    DKInsDockBackdropMode mode = DKInstagramDockBackdropMode();
    // The backdrop preference controls tint only. Icons need to contrast with
    // the displayed page even when the iOS and Douyin appearances differ.
    BOOL noBackdrop = mode == DKInsDockBackdropAlwaysClear
        || (mode == DKInsDockBackdropFollowSystem && DKInsPageInterfaceStyle(bar) == UIUserInterfaceStyleLight);
    [gInsDockView setLightAppearance:DKInsDetectHostLightPage(bar) animated:animated];
    [gInsDockView setNoBackdrop:noBackdrop animated:animated];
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
    DKRefreshRateRecordUIAnimationTimestamp(link.timestamp,
        DKRefreshRateHardwareMaxFPS(gInsDockView.window.windowScene.screen));
    double dt = DKDockFrameDelta(&gInsDockLastFrame, link.timestamp, link.targetTimestamp);
    double presentationTime = link.targetTimestamp > link.timestamp
        ? link.targetTimestamp : link.timestamp + dt;
    double prevGeo = gInsDockProgress;
    DKDockMotionSetPhysicsEnabled(&gInsDockMotion, gInsCachedPhysicsEnabled ? 1 : 0);
    DKDockMotionSetVelocityAdaptive(&gInsDockMotion, gInsCachedVelocityAdaptive ? 1 : 0);
    DKDockFrame frame = DKDockMotionStepTimed(&gInsDockMotion, dt, presentationTime);
    BOOL siriai = DKInsDockUsesSiriai();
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
            if (gInsDeferredBarSync && gInsDouyinBar) {
                gInsDeferredBarSync = NO;
                DKInsDockSyncBar(gInsDouyinBar);
            }
            DKProgressOffsetFlushDeferredLayout();
        }
    }
}
@end

static void DKInsDockStartDisplayLink(void) {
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

@interface DKInsDirectDockPan : UIGestureRecognizer <UIGestureRecognizerDelegate>
@end

@implementation DKInsDirectDockPan {
    DKFeedPanState _pan;
    CGPoint _origin;
    CGPoint _trackAnchor;
    CGPoint _lastPoint;
    NSTimeInterval _lastTime;
    CGFloat _velY;
    BOOL _hasVel;
    BOOL _verticalEnabled;
    BOOL _tracking;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    if (!DKDockPhysicsEnabled() || !DKInstagramBottomDockActive() || gInsDockNativeCover || !gInsDockView || !gInsDockView.window) return NO;
    if (DKTabBarCollapseHasActiveFeedPan()) return NO;
    CGPoint inDock = [touch locationInView:gInsDockView];
    CGRect cap = [gInsDockView capsuleFrameInSelf];
    if (CGRectIsEmpty(cap)) return NO;
    return CGRectContainsPoint(CGRectInset(cap, -8.0, -10.0), inDock);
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
    _velY = 0.0;
    _hasVel = NO;
    _tracking = NO;
    _verticalEnabled = DKInsDockMotionEnabled();
}

- (void)finishTrackingCancelled:(BOOL)cancelled {
    if (!_tracking) return;
    _tracking = NO;
    gInsDirectDragActive = NO;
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
    CGFloat instVY = _velY;
    NSTimeInterval dt = t.timestamp - _lastTime;
    if (dt > 0.0004) {
        instVY = (CGFloat)DKDockLimit((pt.y - _lastPoint.y) / dt, -2500.0, 2500.0);
        if (!_hasVel) {
            _velY = instVY;
            _hasVel = YES;
        } else {
            CGFloat alpha = (CGFloat)(-expm1(-dt / 0.014));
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
            DKDockMotionSetVelocityAdaptive(&gInsDockMotion, DKPrefBool(DKKeyDockVelocityAdaptiveSpeed) ? 1 : 0);
            DKDockMotionBegin2D(&gInsDockMotion, p0, 0.0, sy0, gx, gy);
            DKInsDockStartDisplayLink();
            DKFeedPanReset(&_pan, gInsDockCompact, caught, DKInstagramDockCurrentShown());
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
        [self finishTrackingCancelled:NO];
        self.state = UIGestureRecognizerStateEnded;
        return;
    }

    CGFloat dx = pt.x - _trackAnchor.x;
    CGFloat dy = pt.y - _trackAnchor.y;
    double target = gInsDockCompact ? 1.0 : 0.0;
    DKFeedPanDecision d = DKFeedPanStep(&_pan, dx, dy, _velY, 0.0, DKInstagramDockCurrentShown(), 0);
    if (d.action == DKFeedPanActionUpdate || d.action == DKFeedPanActionNone) {
        target = DKFeedDirectMacroTarget(&_pan, d, DKInsDockUsesSiriai());
    }
    DKInstagramDockUpdateFeedDragMotion2D((CGFloat)target, 0.0, dy, 0.0, instVY, pt, t.timestamp);
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    [self trackTouch:touches.anyObject ended:NO];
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
    _tracking = NO;
    gInsDirectDragActive = NO;
    _hasVel = NO;
    _velY = 0.0;
}

@end

static void DKInsSyncDirectDockPan(AWENormalModeTabBar *bar) {
    if (!DKDockPhysicsEnabled() || !DKInstagramBottomDockActive() || !bar) {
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

static void DKInsDockSuppressNativeViewsInBar(AWENormalModeTabBar *bar) {
    if (!bar) return;
    if (!gInsSuppressedNativeViews) gInsSuppressedNativeViews = [NSHashTable weakObjectsHashTable];
    UIView *coverRoot = DKInsDockCustomCoverRootInBar(bar);
    UIView *glassHost = DKGlassBarHostCurrent();
    UIView *plusKey = DKGlassPlusKeyCurrent();
    for (UIView *sub in bar.subviews) {
        if (sub == gInsDockView || sub == coverRoot || sub == glassHost || sub == plusKey) continue;
        [gInsSuppressedNativeViews addObject:sub];
        DKTabBarNativeContentSetSuppressed(sub, YES, YES);
        // 附加模型层 0x0 透明遮罩（与 DKGlassTabBar 同源）：
        // 评论区关闭时抖音会对原生 tabBarButtons 动画写入 alpha=1.0，零尺寸 mask 可保证原生底栏文字/底板 0 帧闪现！
        if (DKAdjustFadeFactor(sub) != 0.0) DKAdjustFade(sub, 0.0, CGSizeZero);
    }
    NSArray<NSString *> *nativeBgIvars = @[ @"_backgroundView", @"_awe_blurView", @"_skinContainerView", @"_separatorLine" ];
    for (NSString *ivarKey in nativeBgIvars) {
        @try {
            id v = [bar valueForKey:ivarKey];
            if ([v isKindOfClass:UIView.class] && v != gInsDockView && v != coverRoot) {
                UIView *bgv = (UIView *)v;
                [gInsSuppressedNativeViews addObject:bgv];
                DKTabBarNativeContentSetSuppressed(bgv, YES, YES);
                if (DKAdjustFadeFactor(bgv) != 0.0) DKAdjustFade(bgv, 0.0, CGSizeZero);
            }
        } @catch (__unused NSException *e) {}
    }
    if (coverRoot) {
        DKTabBarNativeContentSetSuppressed(coverRoot, NO, YES);
        if (DKAdjustFadeFactor(coverRoot) == 0.0) DKAdjustFade(coverRoot, 1.0, CGSizeZero);
        [gInsSuppressedNativeViews removeObject:coverRoot];
    }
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
        // 120Hz 交互运动进行中跳过宿主高频非必要布局重建，避免微上提/下拉帧间隔抖动。
        DKInsDockSuppressNativeViewsInBar(bar);
        gInsDeferredBarSync = YES;
        return;
    }
    gInsDeferredBarSync = NO;

    if (!gInsDockView) {
        gInsDockView = [[DKInstagramDockView alloc] initWithFrame:bar.bounds];
        gInsDockView.onSystemAppearanceChange = ^{
            DKInsSchedulePageAppearanceRefresh();
        };
        gInsDockView.onSelectTab = ^(DKInsBottomTab tab) {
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
    gInsDockView.tapHapticDisabled = DKPrefBool(DKKeyTabBarDisableHaptic);
    gInsDockView.hideBadgeWhenCompact = DKPrefBool(DKKeyGlassTabBarCollapseHideDot);
    gInsDockView.dockScaleFactor = DKDockScaleFactor();
    gInsDockView.dockLengthFactor = DKDockLengthFactor();
    gInsDockView.dockHeightFactor = DKDockHeightFactor();
    DKInsDockSyncAppearance(bar, NO);
    if (!DKCommentFullPanelOnScreen()) [gInsDockView setSelectedTab:DKInsCurrentActiveBottomTab() animated:NO];
    DKInsSyncDirectDockPan(bar);

    // 关键修复：必须挂载在 UITabBarController.view 而非 bar.window，否则 DKTabBarControllerForView 返回 nil 导致非视频根页滑动与预接触失效！
    UITabBarController *tabController = DKTabBarControllerForView(bar);
    if (tabController.view && DKTabBarCollapseCurrentSide() != DKTabBarCollapseSideOff) {
        DKTabBarCollapseAttach(tabController.view);
    }

    DKInsDockEnsureMotionInit();
    DKDockPhysicsStyle wantStyle = DKInsDockDesiredPhysicsStyle();
    if (!DKInsDockMotionEnabled()) {
        BOOL hasResidualMotion = gInsDockCompact
            || gInsDockFollowing
            || fabs(gInsDockProgress) > 0.001
            || fabs(gInsDockShellX) > 0.01
            || fabs(gInsDockShellY) > 0.01
            || (gInsDockDisplayLink && !gInsDockDisplayLink.paused);
        if (hasResidualMotion) {
            DKInsDockPauseDisplayLink();
            gInsDockFollowing = NO;
            gInsDirectDragActive = NO;
            gInsDockCompact = NO;
            DKDockMotionResetWithStyle(&gInsDockMotion, wantStyle, 0.0);
            DKInsDockApplyFramePose(gInsDockMotion.frame, YES);
        } else if (gInsDockMotion.style != wantStyle) {
            DKDockMotionResetWithStyle(&gInsDockMotion, wantStyle, 0.0);
        }
    } else if (gInsDockMotion.style != wantStyle) {
        DKInsDockPauseDisplayLink();
        gInsDockFollowing = NO;
        DKDockMotionResetWithStyle(&gInsDockMotion, wantStyle, gInsDockCompact ? 1.0 : 0.0);
        DKInsDockApplyFramePose(gInsDockMotion.frame, YES);
    }
    gInsCachedPhysicsEnabled = DKDockPhysicsEnabled();
    gInsCachedVelocityAdaptive = DKPrefBool(DKKeyDockVelocityAdaptiveSpeed);
    DKDockMotionSetVelocityAdaptive(&gInsDockMotion, gInsCachedVelocityAdaptive ? 1 : 0);
    if (DKDockMotionSetPhysicsEnabled(&gInsDockMotion, gInsCachedPhysicsEnabled ? 1 : 0)) {
        DKInsDockApplyFramePose(gInsDockMotion.frame, YES);
        if (!gInsDockMotion.frame.settled) DKInsDockStartDisplayLink();
    }
    if (didAttachDockView && bar.window) {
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
    if (!gInsDockView || !DKInstagramBottomDockActive()) return;
    [gInsDockView setSelectedTab:DKInsCurrentActiveBottomTab() animated:YES];
    DKInsDockSyncAppearance(gInsDouyinBar, YES);
    DKInsDockSyncBadgeNow();
}

CGFloat DKInstagramDockMacroTopInWindow(UIWindow *window) {
    if (!DKInstagramBottomDockActive() || gInsDockNativeCover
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
    if (!DKInstagramBottomDockActive() || gInsDockNativeCover || !window) {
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
    if (!DKInstagramBottomDockActive() || gInsDockNativeCover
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
        && gInsDockView != nil
        && gInsDockView.window != nil
        && !gInsDockView.isHidden
        && !gInsDockNativeCover;
}

BOOL DKInstagramDockIsCompact(void) {
    return gInsDockCompact;
}

BOOL DKInstagramDockMotionBusy(void) {
    if (!DKInstagramBottomDockActive() || !gInsDockMotionInit) return NO;
    return gInsDockFollowing || gInsDirectDragActive
        || (gInsDockDisplayLink && !gInsDockDisplayLink.paused && DKDockMotionDefersLayout(&gInsDockMotion));
}

BOOL DKInstagramDockIsCovered(void) {
    return DKInstagramBottomDockActive() && gInsDockNativeCover;
}

BOOL DKInstagramDockLineIsHidden(void) {
    return DKInstagramBottomDockActive() && DKInsDockHidesSiriaiLine()
        && gInsDockCompact && gInsSiriaiMaterialProgress >= DKSiriaiHiddenProgress - 0.01;
}

CGFloat DKInstagramDockCurrentShown(void) {
    return (CGFloat)fmax(0.0, fmin(1.0, gInsDockProgress));
}

UIView *DKInstagramDockViewCurrent(void) {
    return gInsDockView;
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
    DKDockMotionSetPhysicsEnabled(&gInsDockMotion, gInsCachedPhysicsEnabled ? 1 : 0);
    DKDockMotionSetVelocityAdaptive(&gInsDockMotion, gInsCachedVelocityAdaptive ? 1 : 0);
    DKDockMotionBegin2D(&gInsDockMotion, p0, sx0, sy0, gx, gy);
    DKInsDockStartDisplayLink();
    return YES;
}

void DKInstagramDockUpdateFeedDragMotion(CGFloat target, CGFloat translationY, CGFloat velocityY,
                                         CGFloat windowX, NSTimeInterval timestamp) {
    if (!gInsDockFollowing || !DKInstagramDockFeedReady()) return;
    double gx = 0.5, gy = 0.5;
    DKInsComputeGripInDock(CGPointMake(windowX, CGRectGetMidY(gInsDockView.window.bounds)), &gx, &gy);
    if (DKSiriaiDragShouldWakeHiddenLine(target) && DKInsDockUsesSiriai() && gInsSiriaiFadingLine) {
        DKInsDockCancelSiriaiLineFade();
        gInsSiriaiFadeSession++;
    }
    DKDockMotionInput2D(&gInsDockMotion, target, 0.0, translationY, 0.0, velocityY, gx, gy, timestamp);
    DKInsDockStartDisplayLink();
}

void DKInstagramDockUpdateFeedDragMotion2D(CGFloat target, CGFloat translationX, CGFloat translationY,
                                           CGFloat velocityX, CGFloat velocityY,
                                           CGPoint windowPoint, NSTimeInterval timestamp) {
    if (!gInsDockFollowing || !DKInstagramDockFeedReady()) return;
    double gx = 0.5, gy = 0.5;
    DKInsComputeGripInDock(windowPoint, &gx, &gy);
    if (DKSiriaiDragShouldWakeHiddenLine(target) && DKInsDockUsesSiriai() && gInsSiriaiFadingLine) {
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
    if (gInsDockFollowing) {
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

static char kDKInsWatchedTransitionCoordKey;
static void DKInsDockSyncTransitionFallback(AWENormalModeTabBar *bar);

static BOOL DKInsNavCoordinatorHidesBottomBar(UINavigationController *nav) {
    if (![nav isKindOfClass:UINavigationController.class]) return NO;
    id<UIViewControllerTransitionCoordinator> tc = nav.transitionCoordinator;
    if (!tc) return NO;
    UIViewController *fromVC = [tc viewControllerForKey:UITransitionContextFromViewControllerKey];
    UIViewController *toVC = [tc viewControllerForKey:UITransitionContextToViewControllerKey];
    BOOL hidesBar = (fromVC && fromVC.hidesBottomBarWhenPushed)
        || (toVC && toVC.hidesBottomBarWhenPushed)
        || (nav.viewControllers.count > 1);
    if (hidesBar && !objc_getAssociatedObject(tc, &kDKInsWatchedTransitionCoordKey)) {
        objc_setAssociatedObject(tc, &kDKInsWatchedTransitionCoordKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [tc animateAlongsideTransition:nil completion:^(__unused id<UIViewControllerTransitionCoordinatorContext> context) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (gInsDouyinBar) DKInsDockSyncTransitionFallback(gInsDouyinBar);
            });
        }];
    }
    return hidesBar;
}

// 左滑进入与右滑退出个人主页时，抖音 41.5.0 自定义交互转场会对 AWENormalModeTabBar 执行横向位移、
// 临时换父容器或调用 awe_snapshotImageView* 快照：该状态下 iOS 26 CABackdropLayer+CASDFLayer 无法采样背板，
// 且 _UILiquidLensView DestOutView 会把最左侧 Home 图标挖空（图二）。全路径即时切换悬浮胶囊兜底并在回正后恢复液态玻璃。
static BOOL DKInsBarIsInNavigationTransition(UIView *bar) {
    if (!bar || !bar.superview) return NO;
    static Class navTransCls, uiTransCls, parallaxCls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        navTransCls = NSClassFromString(@"UINavigationTransitionView");
        uiTransCls = NSClassFromString(@"UITransitionView");
        parallaxCls = NSClassFromString(@"_UIParallaxDimmingView");
    });
    UITabBarController *tbc = DKTabBarControllerForView(bar);
    UIView *tbcView = tbc.isViewLoaded ? tbc.view : nil;
    NSUInteger depth = 0;
    for (UIView *node = bar.superview; node && depth < 24; node = node.superview, depth++) {
        if ((navTransCls && [node isKindOfClass:navTransCls])
            || (uiTransCls && [node isKindOfClass:uiTransCls] && node != tbcView && (!tbcView || [node isDescendantOfView:tbcView]))
            || (parallaxCls && [node isKindOfClass:parallaxCls])) {
            return YES;
        }
        if ([node isKindOfClass:UIWindow.class]) break;
    }
    if (tbcView && bar.superview != tbcView && (!tbc.tabBar || ![bar isDescendantOfView:tbc.tabBar])) {
        return YES;
    }
    if (bar.window) {
        CGPoint originInWin = [bar convertPoint:CGPointZero toView:bar.window];
        if (isfinite(originInWin.x) && fabs(originInWin.x) > 0.5) {
            return YES;
        }
    }
    UIViewController *selected = tbc.selectedViewController;
    if ([selected isKindOfClass:UINavigationController.class]
        && DKInsNavCoordinatorHidesBottomBar((UINavigationController *)selected)) {
        return YES;
    }
    for (UIResponder *resp = bar.nextResponder; resp; resp = resp.nextResponder) {
        if ([resp isKindOfClass:UINavigationController.class]
            && DKInsNavCoordinatorHidesBottomBar((UINavigationController *)resp)) {
            return YES;
        }
    }
    return NO;
}

static void DKInsDockSyncTransitionFallback(AWENormalModeTabBar *bar) {
    if (!gInsDockView) return;
    BOOL want = DKInstagramBottomDockActive() && bar == gInsDouyinBar && DKInsBarIsInNavigationTransition(bar);
    if (gInsDockView.transitionFallback != want) {
        gInsDockView.transitionFallback = want;
    }
}

static id DKInsDockCaptureWithFallback(AWENormalModeTabBar *bar, BOOL *forcedScreenUpdatesOut, id (^captureBlock)(BOOL effectiveUpdates), BOOL requestedUpdates) {
    BOOL shouldWrap = DKInstagramBottomDockActive() && bar == gInsDouyinBar && gInsDockView && !gInsDockView.transitionFallback;
    if (!shouldWrap) {
        if (forcedScreenUpdatesOut) *forcedScreenUpdatesOut = requestedUpdates;
        return captureBlock(requestedUpdates);
    }
    // 关键修复：仅在真实 push/pop 横向导航转场时才切换 transitionFallback 隐藏 _nativeTabBar；
    // 关闭评论区/分享面板时的宿主快照走 performNonDestructiveSnapshot: 垫底截图且保持 requestedUpdates，
    // 绝不隐藏实时 _UILiquidLensView、绝不清空 _lastLaidOutBounds 触发二次双遍重排，彻底消除关闭评论区时底栏闪一下！
    if (!DKInsBarIsInNavigationTransition(bar)) {
        if (forcedScreenUpdatesOut) *forcedScreenUpdatesOut = requestedUpdates;
        __block id snapResult = nil;
        [gInsDockView performNonDestructiveSnapshot:^{
            snapResult = captureBlock(requestedUpdates);
        }];
        return snapResult;
    }
    gInsDockView.transitionFallback = YES;
    [gInsDockView layoutIfNeeded];
    BOOL effectiveUpdates = YES;
    if (forcedScreenUpdatesOut) *forcedScreenUpdatesOut = effectiveUpdates;
    id result = captureBlock(effectiveUpdates);
    if (!DKInsBarIsInNavigationTransition(bar)) {
        gInsDockView.transitionFallback = NO;
    }
    return result;
}

%hook AWENormalModeTabBar

- (void)didMoveToSuperview {
    %orig;
    if (self == gInsDouyinBar || !gInsDouyinBar) DKInsDockSyncTransitionFallback(self);
}

- (void)setFrame:(CGRect)frame {
    %orig;
    if (self == gInsDouyinBar && gInsDockView) DKInsDockSyncTransitionFallback(self);
}

- (void)setCenter:(CGPoint)center {
    %orig;
    if (self == gInsDouyinBar && gInsDockView) DKInsDockSyncTransitionFallback(self);
}

- (void)setTransform:(CGAffineTransform)transform {
    %orig;
    if (self == gInsDouyinBar && gInsDockView) DKInsDockSyncTransitionFallback(self);
}

- (void)layoutSubviews {
    %orig;
    DKInsDockSyncBar(self);
    DKInsDockSyncTransitionFallback(self);
}

- (UIView *)snapshotViewAfterScreenUpdates:(BOOL)afterUpdates {
    return (UIView *)DKInsDockCaptureWithFallback(self, NULL, ^id(BOOL effectiveUpdates) {
        return %orig(effectiveUpdates);
    }, afterUpdates);
}

- (UIView *)resizableSnapshotViewFromRect:(CGRect)rect afterScreenUpdates:(BOOL)afterUpdates withCapInsets:(UIEdgeInsets)capInsets {
    return (UIView *)DKInsDockCaptureWithFallback(self, NULL, ^id(BOOL effectiveUpdates) {
        return %orig(rect, effectiveUpdates, capInsets);
    }, afterUpdates);
}

- (BOOL)drawViewHierarchyInRect:(CGRect)rect afterScreenUpdates:(BOOL)afterUpdates {
    __block BOOL ok = NO;
    DKInsDockCaptureWithFallback(self, NULL, ^id(BOOL effectiveUpdates) {
        ok = %orig(rect, effectiveUpdates);
        return nil;
    }, afterUpdates);
    return ok;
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
        DKInsDockSuppressNativeViewsInBar(self);
        if (wasHidden) DKProgressOffsetRequestDockResync();
    }
}

- (void)setAlpha:(CGFloat)alpha {
    CGFloat prevAlpha = self.alpha;
    %orig;
    if (alpha > 0.01 && DKInstagramBottomDockActive() && self == gInsDouyinBar) {
        DKInsDockSuppressNativeViewsInBar(self);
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
        dispatch_async(dispatch_get_main_queue(), ^{
            DKInstagramDockSyncSelection();
        });
    }
}

%end

@interface AWEFakeTabBar : UITabBar
@property (nonatomic, weak) UITabBar *realBar;
- (id)awe_snapshotImageView;
@end

%group DKInsDockAweSnapshotHooks
%hook AWENormalModeTabBar

- (id)awe_snapshotImageView {
    return DKInsDockCaptureWithFallback(self, NULL, ^id(__unused BOOL effectiveUpdates) {
        return %orig;
    }, YES);
}

- (id)awe_snapshotImageViewAfterScreenUpdates:(BOOL)afterUpdates {
    return DKInsDockCaptureWithFallback(self, NULL, ^id(BOOL effectiveUpdates) {
        return %orig(effectiveUpdates);
    }, afterUpdates);
}

- (id)awe_snapshotImageAfterScreenUpdates:(BOOL)afterUpdates {
    return DKInsDockCaptureWithFallback(self, NULL, ^id(BOOL effectiveUpdates) {
        return %orig(effectiveUpdates);
    }, afterUpdates);
}

%end
%end

%group DKInsDockAweSnapshotExtraHooks
%hook AWENormalModeTabBar

- (id)awe_snapshotImage {
    return DKInsDockCaptureWithFallback(self, NULL, ^id(__unused BOOL effectiveUpdates) {
        return %orig;
    }, YES);
}

- (id)awe_snapshotImageOptimize:(BOOL)optimize {
    return DKInsDockCaptureWithFallback(self, NULL, ^id(__unused BOOL effectiveUpdates) {
        return %orig(optimize);
    }, YES);
}

%end
%end

%group DKInsDockFakeTabBarSnapshotHooks
%hook AWEFakeTabBar

- (id)awe_snapshotImageView {
    UITabBar *real = [self respondsToSelector:@selector(realBar)] ? self.realBar : nil;
    if (DKInstagramBottomDockActive() && real && real == (UITabBar *)gInsDouyinBar
        && [real respondsToSelector:@selector(awe_snapshotImageView)]) {
        return [(AWENormalModeTabBar *)real awe_snapshotImageView];
    }
    return %orig;
}

%end
%end

%hook UINavigationController
- (void)pushViewController:(UIViewController *)viewController animated:(BOOL)animated {
    %orig;
    if (DKInstagramBottomDockActive() && gInsDouyinBar) {
        DKInsDockSyncTransitionFallback(gInsDouyinBar);
    }
}
- (UIViewController *)popViewControllerAnimated:(BOOL)animated {
    UIViewController *popped = %orig;
    if (DKInstagramBottomDockActive() && gInsDouyinBar) {
        DKInsDockSyncTransitionFallback(gInsDouyinBar);
    }
    return popped;
}
%end

%ctor {
    %init;
    Class barClass = NSClassFromString(@"AWENormalModeTabBar");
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
