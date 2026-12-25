//
//  DKTopBarMotionController.m
//  DYKiller / Dye
//
//  顶栏三体对称（左圆钮 + 中间频道胶囊 + 右圆钮）TikTok / SiriAI 动态交互运行时驱动器。
//  特点：
//   - 独立 DKDockMotion 物理状态机 + 复用单只 120Hz CADisplayLink（接入 DKRefreshRateCoordinator）；
//   - 纯 GPU CGAffineTransform + DKAdjustPresentationAlphaForOwner（零 Auto Layout 冲突、零文字压扁）；
//   - 完整支持「跟随底栏」「独立 tiktok交互」「独立 Siriai交互」，与底栏可任意组合混搭；
//   - 完整兼容下拉刷新提示、频道横向滚动、长按拖选、评论区与左侧栏入口隐藏/移除。
//

#import "DKTopBarMotionController.h"
#import "DKGlassGuard.h"
#import "DKInstagramStyle.h"
#import "DKKeys.h"
#import "DKRefreshRateCoordinator.h"
#import "DKSmartClean.h"
#import "DKTabBarCollapse.h"
#import "DKTikTokSpring.h"
#import "DKTopBarGlass.h"
#import "DKTopChannelCapsule.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"

#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <math.h>

static NSString *const kDKTopBarAlphaOwner = @"topbar.motion";
static NSString *const kDKTopBarSiriaiBreathKey = @"DYe.topBarSiriaiBreath";

static __weak UIView *gTopContainer = nil;
static __weak UIView *gTopLeftItem = nil;
static __weak UIView *gTopLeftCircle = nil;
static __weak UIView *gTopRightItem = nil;
static __weak UIView *gTopRightCircle = nil;
static __weak UIView *gTopControl = nil;
static __weak UIView *gTopCapsule = nil;
static __weak UIView *gTopPill = nil;
static __weak UIView *gTopScrollContainer = nil;
static __weak UIView *gTopArrow = nil;

static DKTopBarRestMetrics gTopRest = {0};
static BOOL gTopLightPage = NO;
static CGFloat gTopRefreshTipProgress = 0.0;
static DKTopBarCollapseMode gTopActiveMode = DKTopBarCollapseModeOff;

static DKDockMotion gTopMotion;
static DKDockFrame gTopSubmittedFrame;
static BOOL gTopHasPose = NO;
static BOOL gTopFollowing = NO;
static BOOL gTopCompact = NO;
static CGFloat gTopProgress = 0.0;
static CGFloat gTopOvertravel = 0.0;
static CGFloat gTopGrabOvertravel = 0.0;
static CGFloat gTopDragTarget = 0.0;
static CGFloat gTopGripWindowX = 0.0;
static CGFloat gTopGripWidth = 1.0;
static CGFloat gTopGripFraction = 0.5;
static double gTopLastFrameTime = 0.0;

static double gTopSiriaiMaterial = 1.0;
static double gTopSubmittedMaterial = 1.0;
static double gTopBreathScale = 1.0;
static double gTopSubmittedBreath = 1.0;
static BOOL gTopSiriaiBreathing = NO;
static BOOL gTopSiriaiHidesLine = NO;
static BOOL gTopSiriaiFadingLine = NO;
static BOOL gTopVelocityAdaptiveCached = NO;
static NSUInteger gTopFadeGen = 0;
static NSUInteger gTopSessionGen = 0;

static CALayer *gTopSiriaiLine = nil;
static NSInteger gTopAppliedLinePalette = -1;
static CGRect gTopLineFrame = { {0, 0}, {0, 0} };
static DKTopBarGeometry gTopLastGeometry = {0};

static CADisplayLink *gTopDisplayLink = nil;
static id gTopDisplayTarget = nil;
static __weak UIScreen *gTopConfiguredScreen = nil;
static UIViewPropertyAnimator *gTopTikTokAnimator = nil;
static NSUInteger gTopTikTokAnimGen = 0;

static BOOL gTopDirectDragActive = NO;
static UIPanGestureRecognizer *gTopDirectPan = nil;
static UITapGestureRecognizer *gTopSiriaiTap = nil;

static BOOL DKTopBarMotionSupported(void) {
    return DKGlassOSAvailable() && UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
}

static BOOL DKTopBarSiriaiShouldHideLine(void) {
    DKTopBarCollapseMode raw = DKTopBarCollapseCurrentMode();
    if (raw == DKTopBarCollapseModeFollowDock) {
        return DKPrefBool(DKKeyTopBarSiriaiHideLine) || DKPrefBool(DKKeySiriaiHideLine);
    }
    return DKPrefBool(DKKeyTopBarSiriaiHideLine);
}

DKTopBarCollapseMode DKTopBarCollapseCurrentMode(void) {
    if (!DKTopBarMotionSupported() || !DKTopBarGlassEnabled()) return DKTopBarCollapseModeOff;
    NSInteger val = DKPrefInteger(DKKeyTopBarGlassCollapse);
    if (val >= DKTopBarCollapseModeFollowDock && val <= DKTopBarCollapseModeSiriai) {
        return (DKTopBarCollapseMode)val;
    }
    return DKTopBarCollapseModeOff;
}

DKTopBarCollapseMode DKTopBarCollapseResolvedMode(void) {
    DKTopBarCollapseMode raw = DKTopBarCollapseCurrentMode();
    if (raw == DKTopBarCollapseModeOff) return DKTopBarCollapseModeOff;
    int dockSide = (int)DKTabBarCollapseCurrentSide();
    if (!DKPrefBool(DKKeyGlassTabBar) && !DKInstagramBottomDockActive()) dockSide = 0;
    return DKTopBarResolveEffectiveMode(raw, dockSide);
}

BOOL DKTopBarMotionIsActive(void) {
    return DKTopBarCollapseResolvedMode() != DKTopBarCollapseModeOff;
}

BOOL DKTopBarMotionFeedReady(void) {
    return DKTopBarMotionIsActive()
        && gTopContainer.window != nil
        && !gTopContainer.isHidden
        && gTopRest.containerWidth > 1.0
        && gTopRest.capsuleWidth > 1.0
        && gTopRefreshTipProgress <= 0.01;
}

BOOL DKTopBarMotionIsCompact(void) {
    return gTopCompact;
}

CGFloat DKTopBarMotionCurrentShown(void) {
    return (CGFloat)DKDockLimit(gTopProgress + gTopOvertravel, 0.0, 1.0);
}

BOOL DKTopBarMotionHasActiveDirectPan(void) {
    return gTopDirectDragActive;
}

UIView *DKTopBarMotionContainerCurrent(void) {
    return gTopContainer;
}

#pragma mark - 内部辅助

static BOOL DKTopTransformNear(CGAffineTransform a, CGAffineTransform b) {
    return fabs(a.a - b.a) <= 1e-4 && fabs(a.b - b.b) <= 1e-4
        && fabs(a.c - b.c) <= 1e-4 && fabs(a.d - b.d) <= 1e-4
        && fabs(a.tx - b.tx) <= 1e-3 && fabs(a.ty - b.ty) <= 1e-3;
}

static void DKTopSetTransform(UIView *view, CGAffineTransform t, BOOL exact) {
    if (!view || !isfinite(t.a) || !isfinite(t.d) || !isfinite(t.tx) || !isfinite(t.ty)) return;
    if (exact ? !CGAffineTransformEqualToTransform(view.transform, t)
              : !DKTopTransformNear(view.transform, t)) {
        view.transform = t;
    }
}

static void DKTopStopTikTokAnimator(void) {
    gTopTikTokAnimGen++;
    if (gTopTikTokAnimator) {
        UIViewPropertyAnimator *anim = gTopTikTokAnimator;
        gTopTikTokAnimator = nil;
        if (anim.state != UIViewAnimatingStateInactive) {
            [anim stopAnimation:YES];
            if (anim.state == UIViewAnimatingStateStopped) {
                [anim finishAnimationAtPosition:UIViewAnimatingPositionCurrent];
            }
        }
    }
}

static void DKTopPauseDisplayLink(void) {
    BOOL wasRunning = gTopDisplayLink && !gTopDisplayLink.paused;
    if (wasRunning) gTopDisplayLink.paused = YES;
    gTopLastFrameTime = 0.0;
}

static void DKTopStopSiriaiBreath(void) {
    if (!gTopSiriaiBreathing) return;
    if (gTopSiriaiLine && [gTopSiriaiLine animationForKey:kDKTopBarSiriaiBreathKey]) {
        CALayer *pres = gTopSiriaiLine.presentationLayer;
        float modelOp = gTopSiriaiLine.opacity;
        if (pres && isfinite(pres.opacity) && modelOp > 1e-4f) {
            double scale = DKSiriaiBreathTakeoverScale(modelOp, pres.opacity);
            gTopBreathScale = scale;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            gTopSiriaiLine.opacity = (float)fmax(0.0, fmin(1.0, modelOp * scale));
            [gTopSiriaiLine removeAnimationForKey:kDKTopBarSiriaiBreathKey];
            [CATransaction commit];
        } else {
            [gTopSiriaiLine removeAnimationForKey:kDKTopBarSiriaiBreathKey];
            gTopBreathScale = 1.0;
        }
    }
    gTopSiriaiBreathing = NO;
}

static void DKTopSyncSiriaiBreath(BOOL eligible, float baseOpacity) {
    // 与底栏保持一致：静息短线态零常驻 CABasicAnimation，彻底释放空闲播放期 RenderServer 合成负载。
    (void)eligible;
    (void)baseOpacity;
    DKTopStopSiriaiBreath();
}

#import "DKGlassTabBar.h"
#import "DKInstagramStyle.h"

static void DKTopStartDisplayLink(void);
static NSUInteger gTopScheduledFadeTicket = 0;
static NSUInteger gTopScheduledFadeSession = 0;
static BOOL gTopSyncingLinePeer = NO;

static void DKTopNotifyPeerSiriaiLineFade(BOOL fading) {
    if (gTopSyncingLinePeer) return;
    gTopSyncingLinePeer = YES;
    if (DKInstagramBottomDockActive()) {
        DKInstagramDockSyncSiriaiLineFade(fading);
    } else {
        DKGlassTabBarSyncSiriaiLineFade(fading);
    }
    gTopSyncingLinePeer = NO;
}

void DKTopBarMotionSyncSiriaiLineFade(BOOL fading) {
    if (gTopSyncingLinePeer || gTopActiveMode != DKTopBarCollapseModeSiriai || !gTopContainer.window) return;
    if (fading) {
        if (!gTopSiriaiHidesLine || !gTopCompact || gTopFollowing || gTopSiriaiFadingLine) return;
        gTopFadeGen++;
        gTopScheduledFadeTicket = 0;
        DKTopStopSiriaiBreath();
        gTopSiriaiFadingLine = YES;
        DKTopStartDisplayLink();
    } else {
        if (!gTopSiriaiFadingLine && gTopScheduledFadeTicket == 0) return;
        gTopSiriaiFadingLine = NO;
        gTopFadeGen++;
        gTopScheduledFadeTicket = 0;
        DKTopStartDisplayLink();
    }
}

static void DKTopScheduleSiriaiFade(void) {
    gTopSiriaiHidesLine = DKTopBarSiriaiShouldHideLine();
    if (!gTopSiriaiHidesLine || !gTopCompact || gTopFollowing || gTopSiriaiFadingLine) return;
    if (gTopSiriaiMaterial >= DKSiriaiHiddenProgress - 0.001) return;
    if (gTopScheduledFadeTicket != 0 && gTopScheduledFadeTicket == gTopFadeGen
        && gTopScheduledFadeSession == gTopSessionGen) return;
    NSUInteger ticket = ++gTopFadeGen;
    NSUInteger session = gTopSessionGen;
    gTopScheduledFadeTicket = ticket;
    gTopScheduledFadeSession = session;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(DKSiriaiAutoHideDelaySeconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (gTopScheduledFadeTicket == ticket) gTopScheduledFadeTicket = 0;
        if (gTopActiveMode != DKTopBarCollapseModeSiriai) return;
        gTopSiriaiHidesLine = DKTopBarSiriaiShouldHideLine();
        if (!DKSiriaiCanAcceptFadeTicket(ticket, gTopFadeGen, session, gTopSessionGen,
                                         gTopFollowing ? 1 : 0, gTopSiriaiHidesLine ? 1 : 0, gTopCompact ? 1 : 0)) {
            return;
        }
        DKTopStopSiriaiBreath();
        gTopSiriaiFadingLine = YES;
        DKTopStartDisplayLink();
        DKTopNotifyPeerSiriaiLineFade(YES);
    });
}

static void DKTopSyncSiriaiLineLayer(DKTopBarGeometry geom, BOOL exact) {
    float rawFill = (float)fmax(0.0, fmin(1.0, geom.whiteAmount * geom.surfaceAlpha * (1.0 + 0.04 * geom.luminousSheen)));
    if (gTopActiveMode != DKTopBarCollapseModeSiriai || rawFill <= 0.0005f || !gTopContainer.window) {
        DKTopStopSiriaiBreath();
        gTopBreathScale = 1.0;
        gTopLineFrame = CGRectZero;
        if (gTopSiriaiLine && gTopSiriaiLine.opacity != 0.0f) gTopSiriaiLine.opacity = 0.0f;
        return;
    }

    if (!gTopSiriaiLine) {
        gTopSiriaiLine = [CALayer layer];
        gTopSiriaiLine.cornerCurve = kCACornerCurveCircular;
        gTopSiriaiLine.zPosition = 8.0;
    }
    if (gTopSiriaiLine.superlayer != gTopContainer.layer) {
        [gTopContainer.layer addSublayer:gTopSiriaiLine];
        gTopAppliedLinePalette = -1;
    }

    DKFeedDockLinePalette palette = DKFeedDockLinePaletteForPage(gTopLightPage ? 1 : 0, geom.luminousSheen);
    BOOL paletteChanged = (gTopAppliedLinePalette != (NSInteger)(gTopLightPage ? 1 : 0));
    if (paletteChanged) {
        gTopSiriaiLine.backgroundColor = [UIColor colorWithWhite:palette.fillWhite alpha:palette.fillAlpha].CGColor;
        gTopAppliedLinePalette = gTopLightPage ? 1 : 0;
    }
    CGColorRef curRim = gTopSiriaiLine.borderColor;
    if (!curRim || fabs(CGColorGetAlpha(curRim) - palette.rimAlpha) > 0.002) {
        CGColorRef rim = CGColorCreateCopyWithAlpha(UIColor.whiteColor.CGColor, palette.rimAlpha);
        if (rim) {
            gTopSiriaiLine.borderColor = rim;
            CGColorRelease(rim);
        }
    }

    CGPoint pos = CGPointMake((CGFloat)geom.capsuleCenterX, (CGFloat)geom.capsuleCenterY);
    CGRect bounds = CGRectMake(0.0, 0.0, (CGFloat)geom.capsuleWidth, (CGFloat)geom.capsuleHeight);
    gTopLineFrame = CGRectMake(pos.x - bounds.size.width * 0.5, pos.y - bounds.size.height * 0.5,
                               bounds.size.width, bounds.size.height);
    if (exact ? !CGPointEqualToPoint(gTopSiriaiLine.position, pos)
              : (fabs(gTopSiriaiLine.position.x - pos.x) > 1e-3 || fabs(gTopSiriaiLine.position.y - pos.y) > 1e-3)) {
        gTopSiriaiLine.position = pos;
    }
    if (!CGRectEqualToRect(gTopSiriaiLine.bounds, bounds)) gTopSiriaiLine.bounds = bounds;
    CGFloat radius = (CGFloat)geom.cornerRadius;
    if (fabs(gTopSiriaiLine.cornerRadius - radius) > 1e-3) gTopSiriaiLine.cornerRadius = radius;
    CGFloat border = MIN(0.5, (CGFloat)geom.capsuleHeight * 0.16);
    if (fabs(gTopSiriaiLine.borderWidth - border) > 1e-3) gTopSiriaiLine.borderWidth = border;

    if (gTopFollowing || gTopSiriaiFadingLine || geom.whiteAmount < 0.95 || geom.surfaceAlpha < 0.95) {
        DKTopStopSiriaiBreath();
    }
    float alpha = (float)fmax(0.0, fmin(1.0, rawFill * gTopBreathScale));
    if (exact ? (gTopSiriaiLine.opacity != alpha) : (fabsf(gTopSiriaiLine.opacity - alpha) > 1e-4f)) {
        gTopSiriaiLine.opacity = alpha;
    }
}

// 将三体几何以纯 GPU 变换精确提交到左圆钮、中间频道胶囊和右圆钮（零 Auto Layout 重排，零文字拉伸）。
static void DKTopApplyGeometry(BOOL exact, BOOL materialOnly) {
    UIView *container = gTopContainer;
    if (!container || gTopRest.containerWidth <= 1.0 || gTopRest.capsuleWidth <= 1.0) return;

    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    DKDockFrame frame = gTopMotion.frame;
    DKTopBarGeometry geom = (gTopActiveMode == DKTopBarCollapseModeSiriai)
        ? DKTopBarSiriaiShape(gTopRest, frame, gTopSiriaiMaterial, reduceMotion ? 1 : 0)
        : DKTopBarTikTokShape(gTopRest, frame, reduceMotion ? 1 : 0);

    gTopLastGeometry = geom;
    gTopSubmittedFrame = frame;
    gTopSubmittedMaterial = gTopSiriaiMaterial;
    gTopSubmittedBreath = gTopBreathScale;
    gTopHasPose = YES;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        if (!materialOnly) {
            CGFloat midY = (CGFloat)(gTopRest.containerHeight * 0.5);

            // 1. 中间频道胶囊：control 等比缩放到 contentScale（文字/选中块/箭头严格 1:1 零拉伸且点击坐标天然匹配），
            //    capsuleView 仅叠加相对比例 (sx/contentScale, sy/contentScale) 达成精确屏幕宽高。
            UIView *control = gTopControl;
            UIView *capsule = gTopCapsule;
            if (control) {
                CGFloat cScale = (CGFloat)fmax(0.28, geom.contentScale);
                CGFloat dy = (CGFloat)geom.capsuleCenterY - midY;
                CGAffineTransform ctrlT = (exact && fabs(cScale - 1.0) <= 1e-6 && fabs(dy) <= 1e-4)
                    ? CGAffineTransformIdentity
                    : CGAffineTransformMake(cScale, 0.0, 0.0, cScale, 0.0, dy);
                DKTopSetTransform(control, ctrlT, exact);

                if (capsule) {
                    CGFloat relSx = (CGFloat)(geom.capsuleScaleX / cScale);
                    CGFloat relSy = (CGFloat)(geom.capsuleScaleY / cScale);
                    CGAffineTransform capT = (exact && fabs(relSx - 1.0) <= 1e-6 && fabs(relSy - 1.0) <= 1e-6)
                        ? CGAffineTransformIdentity
                        : CGAffineTransformMakeScale(relSx, relSy);
                    DKTopSetTransform(capsule, capT, exact);
                    if (exact ? (capsule.alpha != (CGFloat)geom.glassAlpha)
                              : (fabs(capsule.alpha - (CGFloat)geom.glassAlpha) > 1e-4)) {
                        capsule.alpha = (CGFloat)geom.glassAlpha;
                    }
                }

                BOOL inRefresh = (gTopRefreshTipProgress > 0.01);
                if (!inRefresh) {
                    DKAdjustPresentationAlphaForOwner(gTopScrollContainer, kDKTopBarAlphaOwner, (CGFloat)geom.contentAlpha);
                    DKAdjustPresentationAlphaForOwner(gTopPill, kDKTopBarAlphaOwner, (CGFloat)geom.pillAlpha);
                    DKAdjustPresentationAlphaForOwner(gTopArrow, kDKTopBarAlphaOwner, (CGFloat)geom.contentAlpha);
                }
                DKSmartCleanSetPassthroughForOwner(control, kDKTopBarAlphaOwner, geom.capsuleInteractive == 0);
            }

            // 2. 左圆钮：围绕左圆钮自身圆心做严格 1:1 缩放 + 向心平移（圆玻璃 + 侧边栏图标 + 红点同步一体移动）。
            UIView *leftItem = gTopLeftItem;
            UIView *leftCircle = gTopLeftCircle;
            if (leftItem && gTopRest.hasLeft) {
                CGFloat s = (CGFloat)geom.leftScale;
                CGFloat localCX = leftCircle ? leftCircle.center.x : (CGFloat)gTopRest.leftCenterX;
                CGFloat itemMidX = CGRectGetMidX(leftItem.bounds);
                CGFloat dxMove = (CGFloat)(geom.leftCenterX - gTopRest.leftCenterX);
                CGFloat tx = dxMove + (localCX - itemMidX) * (1.0 - s);
                CGFloat ty = (CGFloat)geom.leftCenterY - midY;
                CGAffineTransform leftT = (exact && fabs(s - 1.0) <= 1e-6 && fabs(tx) <= 1e-4 && fabs(ty) <= 1e-4)
                    ? CGAffineTransformIdentity
                    : CGAffineTransformMake(s, 0.0, 0.0, s, tx, ty);
                DKTopSetTransform(leftItem, leftT, exact);
                DKAdjustPresentationAlphaForOwner(leftItem, kDKTopBarAlphaOwner, (CGFloat)geom.leftAlpha);
                DKSmartCleanSetPassthroughForOwner(leftItem, kDKTopBarAlphaOwner, geom.leftInteractive == 0);
            }

            // 3. 右圆钮：围绕右圆钮自身圆心做严格 1:1 镜像缩放 + 向心平移。
            UIView *rightItem = gTopRightItem;
            UIView *rightCircle = gTopRightCircle;
            if (rightItem && gTopRest.hasRight) {
                CGFloat s = (CGFloat)geom.rightScale;
                CGFloat localCX = rightCircle ? rightCircle.center.x : CGRectGetMidX(rightItem.bounds);
                CGFloat itemMidX = CGRectGetMidX(rightItem.bounds);
                CGFloat dxMove = (CGFloat)(geom.rightCenterX - gTopRest.rightCenterX);
                CGFloat tx = dxMove + (localCX - itemMidX) * (1.0 - s);
                CGFloat ty = (CGFloat)geom.rightCenterY - midY;
                CGAffineTransform rightT = (exact && fabs(s - 1.0) <= 1e-6 && fabs(tx) <= 1e-4 && fabs(ty) <= 1e-4)
                    ? CGAffineTransformIdentity
                    : CGAffineTransformMake(s, 0.0, 0.0, s, tx, ty);
                DKTopSetTransform(rightItem, rightT, exact);
                DKAdjustPresentationAlphaForOwner(rightItem, kDKTopBarAlphaOwner, (CGFloat)geom.rightAlpha);
                DKSmartCleanSetPassthroughForOwner(rightItem, kDKTopBarAlphaOwner, geom.rightInteractive == 0);
            }
        }

        DKTopSyncSiriaiLineLayer(geom, exact);
    }];
    [CATransaction commit];
}

static void DKTopApplyTikTokGeometryAnimated(DKTopBarGeometry geom,
                                             BOOL animated,
                                             CGFloat releaseSpeedPts,
                                             CGFloat initialUnitVelocity) {
    UIView *container = gTopContainer;
    if (!container || gTopRest.containerWidth <= 1.0 || gTopRest.capsuleWidth <= 1.0) return;

    // 驱动权互斥：TikTok 顶栏完全交由 UIViewPropertyAnimator + UISpringTimingParameters，暂停 CADisplayLink。
    DKTopPauseDisplayLink();
    DKTopStopTikTokAnimator();

    gTopLastGeometry = geom;
    gTopSubmittedFrame = gTopMotion.frame;
    gTopSubmittedMaterial = 1.0;
    gTopSubmittedBreath = 1.0;
    gTopHasPose = YES;

    CGFloat midY = (CGFloat)(gTopRest.containerHeight * 0.5);
    CGFloat cScale = (CGFloat)fmax(0.28, geom.contentScale);
    CGFloat dy = (CGFloat)geom.capsuleCenterY - midY;
    CGAffineTransform ctrlT = (fabs(cScale - 1.0) <= 1e-6 && fabs(dy) <= 1e-4)
        ? CGAffineTransformIdentity
        : CGAffineTransformMake(cScale, 0.0, 0.0, cScale, 0.0, dy);
    CGFloat relSx = (CGFloat)(geom.capsuleScaleX / cScale);
    CGFloat relSy = (CGFloat)(geom.capsuleScaleY / cScale);
    CGAffineTransform capT = (fabs(relSx - 1.0) <= 1e-6 && fabs(relSy - 1.0) <= 1e-6)
        ? CGAffineTransformIdentity
        : CGAffineTransformMakeScale(relSx, relSy);

    CGAffineTransform leftT = CGAffineTransformIdentity;
    if (gTopLeftItem && gTopRest.hasLeft) {
        CGFloat s = (CGFloat)geom.leftScale;
        CGFloat localCX = gTopLeftCircle ? gTopLeftCircle.center.x : (CGFloat)gTopRest.leftCenterX;
        CGFloat itemMidX = CGRectGetMidX(gTopLeftItem.bounds);
        CGFloat dxMove = (CGFloat)(geom.leftCenterX - gTopRest.leftCenterX);
        CGFloat tx = dxMove + (localCX - itemMidX) * (1.0 - s);
        CGFloat ty = (CGFloat)geom.leftCenterY - midY;
        leftT = (fabs(s - 1.0) <= 1e-6 && fabs(tx) <= 1e-4 && fabs(ty) <= 1e-4)
            ? CGAffineTransformIdentity
            : CGAffineTransformMake(s, 0.0, 0.0, s, tx, ty);
    }

    CGAffineTransform rightT = CGAffineTransformIdentity;
    if (gTopRightItem && gTopRest.hasRight) {
        CGFloat s = (CGFloat)geom.rightScale;
        CGFloat localCX = gTopRightCircle ? gTopRightCircle.center.x : CGRectGetMidX(gTopRightItem.bounds);
        CGFloat itemMidX = CGRectGetMidX(gTopRightItem.bounds);
        CGFloat dxMove = (CGFloat)(geom.rightCenterX - gTopRest.rightCenterX);
        CGFloat tx = dxMove + (localCX - itemMidX) * (1.0 - s);
        CGFloat ty = (CGFloat)geom.rightCenterY - midY;
        rightT = (fabs(s - 1.0) <= 1e-6 && fabs(tx) <= 1e-4 && fabs(ty) <= 1e-4)
            ? CGAffineTransformIdentity
            : CGAffineTransformMake(s, 0.0, 0.0, s, tx, ty);
    }

    BOOL inRefresh = (gTopRefreshTipProgress > 0.01);
    void (^applyTargets)(void) = ^{
        if (gTopControl) {
            gTopControl.transform = ctrlT;
            if (gTopCapsule) {
                gTopCapsule.transform = capT;
                gTopCapsule.alpha = (CGFloat)geom.glassAlpha;
            }
            if (!inRefresh) {
                DKAdjustPresentationAlphaForOwner(gTopScrollContainer, kDKTopBarAlphaOwner, (CGFloat)geom.contentAlpha);
                DKAdjustPresentationAlphaForOwner(gTopPill, kDKTopBarAlphaOwner, (CGFloat)geom.pillAlpha);
                DKAdjustPresentationAlphaForOwner(gTopArrow, kDKTopBarAlphaOwner, (CGFloat)geom.contentAlpha);
            }
            DKSmartCleanSetPassthroughForOwner(gTopControl, kDKTopBarAlphaOwner, geom.capsuleInteractive == 0);
        }
        if (gTopLeftItem && gTopRest.hasLeft) {
            gTopLeftItem.transform = leftT;
            DKAdjustPresentationAlphaForOwner(gTopLeftItem, kDKTopBarAlphaOwner, (CGFloat)geom.leftAlpha);
            DKSmartCleanSetPassthroughForOwner(gTopLeftItem, kDKTopBarAlphaOwner, geom.leftInteractive == 0);
        }
        if (gTopRightItem && gTopRest.hasRight) {
            gTopRightItem.transform = rightT;
            DKAdjustPresentationAlphaForOwner(gTopRightItem, kDKTopBarAlphaOwner, (CGFloat)geom.rightAlpha);
            DKSmartCleanSetPassthroughForOwner(gTopRightItem, kDKTopBarAlphaOwner, geom.rightInteractive == 0);
        }
    };

    DKTopSyncSiriaiLineLayer(geom, YES);
    if (!animated || !container.window || UIAccessibilityIsReduceMotionEnabled()) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:applyTargets];
        [CATransaction commit];
        return;
    }

    double omega0 = kDKTikTokSpringOmega0;
    double zeta = kDKTikTokSpringZeta;
    DKTikTokSpringResolveParams(fabs((double)releaseSpeedPts), gTopVelocityAdaptiveCached ? 1 : 0, &omega0, &zeta);
    CGFloat vel = (CGFloat)DKTikTokClamp(initialUnitVelocity, -14.0, 14.0);
    UISpringTimingParameters *timing = [[UISpringTimingParameters alloc] initWithMass:1.0
                                                                            stiffness:(CGFloat)(omega0 * omega0)
                                                                              damping:(CGFloat)(2.0 * zeta * omega0)
                                                                      initialVelocity:CGVectorMake(vel, vel)];
    UIViewPropertyAnimator *animator = [[UIViewPropertyAnimator alloc] initWithDuration:0.0 timingParameters:timing];
    animator.interruptible = YES;
    animator.userInteractionEnabled = YES;
    NSUInteger gen = ++gTopTikTokAnimGen;
    [animator addAnimations:applyTargets];
    [animator addCompletion:^(__unused UIViewAnimatingPosition finalPosition) {
        if (gTopTikTokAnimGen == gen) {
            gTopTikTokAnimator = nil;
        }
    }];
    gTopTikTokAnimator = animator;
    [animator startAnimation];
}

static void DKTopRestoreAllViewsToRest(void) {
    DKTopPauseDisplayLink();
    DKTopStopTikTokAnimator();
    DKTopStopSiriaiBreath();
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        if (gTopControl) {
            if (!CGAffineTransformIsIdentity(gTopControl.transform)) gTopControl.transform = CGAffineTransformIdentity;
            DKSmartCleanSetPassthroughForOwner(gTopControl, kDKTopBarAlphaOwner, NO);
        }
        if (gTopCapsule) {
            if (!CGAffineTransformIsIdentity(gTopCapsule.transform)) gTopCapsule.transform = CGAffineTransformIdentity;
            if (gTopCapsule.alpha != 1.0) gTopCapsule.alpha = 1.0;
        }
        DKAdjustPresentationAlphaForOwner(gTopScrollContainer, kDKTopBarAlphaOwner, 1.0);
        DKAdjustPresentationAlphaForOwner(gTopPill, kDKTopBarAlphaOwner, 1.0);
        DKAdjustPresentationAlphaForOwner(gTopArrow, kDKTopBarAlphaOwner, 1.0);
        if (gTopLeftItem) {
            if (!CGAffineTransformIsIdentity(gTopLeftItem.transform)) gTopLeftItem.transform = CGAffineTransformIdentity;
            DKAdjustPresentationAlphaForOwner(gTopLeftItem, kDKTopBarAlphaOwner, 1.0);
            DKSmartCleanSetPassthroughForOwner(gTopLeftItem, kDKTopBarAlphaOwner, NO);
        }
        if (gTopRightItem) {
            if (!CGAffineTransformIsIdentity(gTopRightItem.transform)) gTopRightItem.transform = CGAffineTransformIdentity;
            DKAdjustPresentationAlphaForOwner(gTopRightItem, kDKTopBarAlphaOwner, 1.0);
            DKSmartCleanSetPassthroughForOwner(gTopRightItem, kDKTopBarAlphaOwner, NO);
        }
        if (gTopSiriaiLine) {
            gTopSiriaiLine.opacity = 0.0f;
            [gTopSiriaiLine removeFromSuperlayer];
        }
    }];
    [CATransaction commit];
    gTopLineFrame = CGRectZero;
    gTopHasPose = NO;
    gTopFollowing = NO;
    gTopCompact = NO;
    gTopProgress = 0.0;
    gTopOvertravel = 0.0;
    gTopGrabOvertravel = 0.0;
    gTopDragTarget = 0.0;
    gTopSiriaiMaterial = 1.0;
    gTopBreathScale = 1.0;
    gTopSiriaiFadingLine = NO;
    gTopFadeGen++;
    gTopScheduledFadeTicket = 0;
    gTopSessionGen++;
    DKDockMotionReset(&gTopMotion, gTopActiveMode == DKTopBarCollapseModeSiriai, 0.0);
}

static void DKTopFinishMotion(void) {
    DKTopPauseDisplayLink();
    DKTopStopTikTokAnimator();
    gTopDragTarget = gTopCompact ? 1.0 : 0.0;
    gTopOvertravel = 0.0;
    BOOL siri = (gTopActiveMode == DKTopBarCollapseModeSiriai);
    DKDockMotionReset(&gTopMotion, siri ? 1 : 0, gTopDragTarget);
    gTopBreathScale = 1.0;
    gTopSiriaiMaterial = (siri && gTopCompact)
        ? (gTopSiriaiFadingLine ? DKSiriaiHiddenProgress : DKSiriaiWhiteProgress)
        : 1.0;
    gTopProgress = gTopCompact ? 1.0 : 0.0;
    gTopSiriaiHidesLine = DKTopBarSiriaiShouldHideLine();
    DKTopApplyGeometry(YES, NO);

    if (siri) {
        double matWhite = DKSiriaiSmoothstep(1.0, DKSiriaiWhiteProgress, gTopSiriaiMaterial);
        double surfaceAlpha = 1.0 - DKSiriaiSmoothstep(DKSiriaiWhiteProgress, DKSiriaiHiddenProgress, gTopSiriaiMaterial);
        BOOL eligible = DKSiriaiBreathEligible(
            gTopCompact ? 1 : 0, gTopFollowing ? 1 : 0, gTopSiriaiFadingLine ? 1 : 0,
            0, UIAccessibilityIsReduceMotionEnabled() ? 1 : 0,
            gTopProgress, 0.0, surfaceAlpha, matWhite) != 0;
        DKTopSyncSiriaiBreath(eligible, gTopSiriaiLine ? gTopSiriaiLine.opacity : 0.0f);
        if (gTopSiriaiHidesLine && gTopCompact && !gTopSiriaiFadingLine) {
            DKTopScheduleSiriaiFade();
        }
    } else {
        DKTopStopSiriaiBreath();
    }
}

#pragma mark - 120Hz DisplayLink 驱动

@interface DKTopBarMotionDisplayTarget : NSObject
- (void)step:(CADisplayLink *)link;
@end

@implementation DKTopBarMotionDisplayTarget
- (void)step:(CADisplayLink *)link {
    if (link != gTopDisplayLink || !gTopContainer.window || gTopActiveMode == DKTopBarCollapseModeOff) {
        DKTopPauseDisplayLink();
        return;
    }
    DKRefreshRateRecordUIAnimationTimestamp(link.timestamp,
        DKRefreshRateHardwareMaxFPS(gTopContainer.window.windowScene.screen));
    double dt = DKDockFrameDelta(&gTopLastFrameTime, link.timestamp, link.targetTimestamp);
    BOOL siri = (gTopActiveMode == DKTopBarCollapseModeSiriai);
    double goal = gTopFollowing ? gTopDragTarget : (gTopCompact ? 1.0 : 0.0);
    double prevGeom = gTopProgress;
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    if (reduceMotion) DKDockMotionReset(&gTopMotion, siri ? 1 : 0, goal);

    double presentTime = (link.targetTimestamp > link.timestamp) ? link.targetTimestamp : (link.timestamp + dt);
    DKDockMotionSetVelocityAdaptive(&gTopMotion, gTopVelocityAdaptiveCached ? 1 : 0);
    DKDockFrame frame = DKDockMotionStepTimed(&gTopMotion, dt, presentTime);
    double geom = fmin(1.0, fmax(0.0, frame.progress));
    gTopProgress = geom;
    gTopOvertravel = frame.progress - geom;

    double expectedMat = 1.0;
    if (siri) {
        BOOL stayHidden = gTopSiriaiFadingLine && goal >= 0.92 && geom >= 0.92;
        expectedMat = stayHidden
            ? DKSiriaiHiddenProgress
            : ((goal >= 0.999 && geom >= 0.985)
                ? (gTopSiriaiFadingLine ? DKSiriaiHiddenProgress : DKSiriaiWhiteProgress)
                : 1.0);
        double matSpeedScale = gTopMotion.velocityAdaptive ? gTopMotion.adaptiveRateScale : 1.0;
        gTopSiriaiMaterial = DKSiriaiMaterialStepScaled(
            gTopSiriaiMaterial, prevGeom, geom, goal,
            gTopSiriaiFadingLine ? 1 : 0, reduceMotion ? 1 : 0, dt, gTopSiriaiFadingLine ? 1.0 : matSpeedScale);
        // 与底栏统一在刚进入细白线态（geom>=0.985 & mat≈WhiteProgress）当帧启动倒计时，不再等 7 轴/3 轴弹簧尾部完全归零导致一快一慢
        if (gTopSiriaiHidesLine && gTopCompact && !gTopFollowing && geom >= 0.985
            && !gTopSiriaiFadingLine
            && fabs(gTopSiriaiMaterial - DKSiriaiWhiteProgress) <= 0.001) {
            DKTopScheduleSiriaiFade();
        }
        if (reduceMotion) {
            gTopBreathScale = 1.0;
        } else if (!gTopSiriaiFadingLine && fabs(gTopBreathScale - 1.0) > 5e-4) {
            gTopBreathScale = DKSiriaiBreathTakeoverStep(gTopBreathScale, dt);
        }
    } else {
        gTopSiriaiMaterial = 1.0;
        gTopBreathScale = 1.0;
    }

    BOOL poseChanged = !gTopHasPose || DKDockVisibleFrameChanged(gTopSubmittedFrame, frame);
    BOOL matChanged = fabs(gTopSiriaiMaterial - gTopSubmittedMaterial) > 0.00025
        || fabs(gTopBreathScale - gTopSubmittedBreath) > 0.0005;
    BOOL matSettled = !siri || fabs(gTopSiriaiMaterial - expectedMat) <= 1e-5;
    BOOL breathSettled = !siri || gTopSiriaiFadingLine || fabs(gTopBreathScale - 1.0) <= 5e-4;
    BOOL settled = frame.settled && matSettled && breathSettled;

    if (settled && !gTopFollowing) {
        DKTopFinishMotion();
        return;
    }
    if (poseChanged) {
        DKTopApplyGeometry(NO, NO);
    } else if (siri && matChanged) {
        DKTopApplyGeometry(NO, YES);
    }
    if (settled) {
        DKTopPauseDisplayLink();
    }
}
@end

static void DKTopEnsureDisplayLink(void) {
    UIScreen *screen = gTopContainer.window.windowScene.screen;
    if (gTopDisplayLink) {
        if (screen && screen != gTopConfiguredScreen) {
            DKRefreshRateConfigureDisplayLink(gTopDisplayLink, DKRefreshRateClientTopBar, screen);
            gTopConfiguredScreen = screen;
        }
        return;
    }
    if (!gTopDisplayTarget) gTopDisplayTarget = [DKTopBarMotionDisplayTarget new];
    gTopDisplayLink = [CADisplayLink displayLinkWithTarget:gTopDisplayTarget selector:@selector(step:)];
    gTopDisplayLink.paused = YES;
    DKRefreshRateConfigureDisplayLink(gTopDisplayLink, DKRefreshRateClientTopBar, screen);
    gTopConfiguredScreen = screen;
    [gTopDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

static void DKTopStartDisplayLink(void) {
    if (gTopActiveMode == DKTopBarCollapseModeOff || gTopActiveMode == DKTopBarCollapseModeTikTok || !gTopContainer.window) return;
    DKTopEnsureDisplayLink();
    if (gTopDisplayLink.paused) {
        gTopLastFrameTime = 0.0;
        gTopDisplayLink.paused = NO;
    }
}

#pragma mark - 顶栏直接上下拖动与 SiriAI 细条点击展开

@interface DKTopBarDirectPanRecognizer : UIPanGestureRecognizer <UIGestureRecognizerDelegate>
@end

@implementation DKTopBarDirectPanRecognizer {
    DKFeedPanState _pan;
    CGPoint _origin;
    CGPoint _lastPoint;
    NSTimeInterval _lastTime;
    CGFloat _velocityY;
    BOOL _hasVelocity;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    if (!DKTopBarMotionFeedReady() || DKTabBarCollapseHasActiveFeedPan()) return NO;
    if (@available(iOS 26.0, *)) {
        if (DKTopChannelCapsule.dragging) return NO;
    }
    return gesture.view == gTopContainer && gesture.view.window != nil;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (!DKTopBarMotionFeedReady() || DKTabBarCollapseHasActiveFeedPan()) return NO;
    UIWindow *win = self.view.window;
    if (!win) return NO;
    CGPoint t = [self translationInView:win];
    return fabs(t.y) > fabs(t.x) * 1.15;
}

- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other {
    return NO;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    if (self.numberOfTouches > 1 || touches.count != 1) {
        if (gTopDirectDragActive) {
            DKTopBarMotionEndFeedDrag(_pan.startedCompact != 0, 0.0, YES);
            gTopDirectDragActive = NO;
        }
        self.state = self.state == UIGestureRecognizerStatePossible
            ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateCancelled;
        return;
    }
    UITouch *touch = touches.anyObject;
    _origin = _lastPoint = [touch locationInView:touch.window];
    _lastTime = touch.timestamp;
    _velocityY = 0.0;
    _hasVelocity = NO;
}

- (void)trackTouch:(UITouch *)touch ended:(BOOL)ended {
    if (!touch) return;
    if (@available(iOS 26.0, *)) {
        if (DKTopChannelCapsule.dragging) {
            if (gTopDirectDragActive) {
                DKTopBarMotionEndFeedDrag(_pan.startedCompact != 0, 0.0, YES);
                gTopDirectDragActive = NO;
            }
            self.state = UIGestureRecognizerStateCancelled;
            return;
        }
    }
    CGPoint point = [touch locationInView:touch.window];
    CGFloat dx = point.x - _origin.x, dy = point.y - _origin.y;
    CGFloat instantVelY = _velocityY;
    NSTimeInterval dt = touch.timestamp - _lastTime;
    if (dt > 0.0) {
        CGFloat sample = fmax(-2500.0, fmin(2500.0, (point.y - _lastPoint.y) / dt));
        instantVelY = sample;
        if (!_hasVelocity) {
            _velocityY = sample;
            _hasVelocity = YES;
        } else {
            _velocityY += (sample - _velocityY) * (-expm1(-dt / 0.014));
        }
        _lastPoint = point;
        _lastTime = touch.timestamp;
    }

    if (self.state == UIGestureRecognizerStatePossible) {
        if (ended || (fabs(dx) > 3.0 && fabs(dy) <= 1.35 * fabs(dx))) {
            if (gTopDirectDragActive) {
                DKTopBarMotionEndFeedDrag(_pan.startedCompact != 0, ended ? _velocityY : 0.0, YES);
                gTopDirectDragActive = NO;
            }
            self.state = UIGestureRecognizerStateFailed;
            return;
        }
        if (!gTopDirectDragActive) {
            if (!DKFeedVerticalContact(dx, dy)) return;
            BOOL caught = NO;
            if (DKTabBarCollapseHasActiveFeedPan() || !DKTopBarMotionBeginFeedDrag(_origin, &caught)) {
                self.state = UIGestureRecognizerStateFailed;
                return;
            }
            DKFeedPanReset(&_pan, DKTopBarMotionIsCompact() ? 1 : 0, caught ? 1 : 0, DKTopBarMotionCurrentShown());
            if (caught) {
                _origin = point;
                dx = dy = 0.0;
            }
            gTopDirectDragActive = YES;
        }
        if (fabs(dy) >= DKFeedCommitDistance && DKFeedVerticalContact(dx, dy)) {
            self.state = UIGestureRecognizerStateBegan;
        }
    } else if (!gTopDirectDragActive) {
        return;
    } else if (!ended) {
        self.state = UIGestureRecognizerStateChanged;
    }

    BOOL siri = (gTopActiveMode == DKTopBarCollapseModeSiriai);
    DKFeedPanDecision decision = DKFeedPanStep(&_pan, dx, dy, _velocityY, 0.0, DKTopBarMotionCurrentShown(), ended ? 1 : 0);
    if (ended) {
        decision = DKFeedDockEndDecision(&_pan, decision, DKTopBarMotionCurrentShown(), siri ? 1 : 0);
        DKTopBarMotionEndFeedDrag(decision.targetCompact != 0, _velocityY, decision.action != DKFeedPanActionCommit);
        gTopDirectDragActive = NO;
        self.state = UIGestureRecognizerStateEnded;
    } else if (decision.action == DKFeedPanActionUpdate || decision.action == DKFeedPanActionNone) {
        double target = (decision.action == DKFeedPanActionUpdate)
            ? DKFeedDockTrackingTarget(&_pan, siri ? 1 : 0) : _pan.anchorProgress;
        DKTopBarMotionUpdateFeedDrag((CGFloat)target, dy, instantVelY, point.x, touch.timestamp);
    }
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *touch = touches.anyObject;
    if (touch && self.state == UIGestureRecognizerStatePossible) {
        CGPoint pt = [touch locationInView:touch.window];
        CGFloat dx = pt.x - _origin.x, dy = pt.y - _origin.y;
        if (fabs(dx) > 3.0 && fabs(dy) <= 1.35 * fabs(dx)) {
            if (gTopDirectDragActive) {
                DKTopBarMotionEndFeedDrag(_pan.startedCompact != 0, 0.0, YES);
                gTopDirectDragActive = NO;
            }
            self.state = UIGestureRecognizerStateFailed;
            return;
        }
    }
    [super touchesMoved:touches withEvent:event];
    if (self.state == UIGestureRecognizerStateBegan || self.state == UIGestureRecognizerStateChanged) {
        UIWindow *win = touch.window ?: self.view.window;
        if (win) {
            CGFloat panVy = [self velocityInView:win].y;
            if (isfinite(panVy) && fabs(panVy) > 1.0) {
                _velocityY = (CGFloat)DKDockLimit(panVy, -2500.0, 2500.0);
                _hasVelocity = YES;
            }
        }
    }
    [self trackTouch:touch ended:NO];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    [self trackTouch:touches.anyObject ended:YES];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    if (gTopDirectDragActive) DKTopBarMotionEndFeedDrag(_pan.startedCompact != 0, 0.0, YES);
    gTopDirectDragActive = NO;
    self.state = self.state == UIGestureRecognizerStatePossible
        ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateCancelled;
}

- (void)reset {
    [super reset];
    gTopDirectDragActive = NO;
    _hasVelocity = NO;
    _velocityY = 0.0;
}
@end

@interface DKTopBarSiriaiTapTarget : NSObject <UIGestureRecognizerDelegate>
- (void)onSiriaiLineTap:(UITapGestureRecognizer *)tap;
@end

@implementation DKTopBarSiriaiTapTarget
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    if (gTopActiveMode != DKTopBarCollapseModeSiriai || !gTopLastGeometry.siriaiLineInteractive) return NO;
    if (!gTopContainer || CGRectIsEmpty(gTopLineFrame)) return NO;
    CGPoint pt = [touch locationInView:gTopContainer];
    return CGRectContainsPoint(CGRectInset(gTopLineFrame, -24.0, -14.0), pt);
}
- (void)onSiriaiLineTap:(__unused UITapGestureRecognizer *)tap {
    if (gTopActiveMode == DKTopBarCollapseModeSiriai && gTopCompact) {
        DKTopBarMotionSetCompact(NO, YES);
    }
}
@end

static DKTopBarSiriaiTapTarget *gTopTapTarget = nil;

static void DKTopSyncGesturesOnContainer(UIView *container, BOOL active) {
    if (!active || !container) {
        if (gTopDirectPan) [gTopDirectPan.view removeGestureRecognizer:gTopDirectPan];
        if (gTopSiriaiTap) [gTopSiriaiTap.view removeGestureRecognizer:gTopSiriaiTap];
        gTopDirectDragActive = NO;
        return;
    }
    if (!gTopDirectPan) {
        DKTopBarDirectPanRecognizer *pan = [DKTopBarDirectPanRecognizer new];
        pan.delegate = pan;
        pan.cancelsTouchesInView = YES;
        pan.delaysTouchesBegan = NO;
        pan.delaysTouchesEnded = NO;
        gTopDirectPan = pan;
    }
    if (gTopDirectPan.view != container) {
        [gTopDirectPan.view removeGestureRecognizer:gTopDirectPan];
        [container addGestureRecognizer:gTopDirectPan];
    }
    if (!gTopSiriaiTap) {
        gTopTapTarget = [DKTopBarSiriaiTapTarget new];
        gTopSiriaiTap = [[UITapGestureRecognizer alloc] initWithTarget:gTopTapTarget action:@selector(onSiriaiLineTap:)];
        gTopSiriaiTap.delegate = gTopTapTarget;
        gTopSiriaiTap.cancelsTouchesInView = NO;
    }
    if (gTopSiriaiTap.view != container) {
        [gTopSiriaiTap.view removeGestureRecognizer:gTopSiriaiTap];
        [container addGestureRecognizer:gTopSiriaiTap];
    }
}

#pragma mark - 对外同步与控制接口

void DKTopBarMotionSyncContainer(UIView *container,
                                 UIView *leftItem,
                                 UIView *leftCircle,
                                 UIView *rightItem,
                                 UIView *rightCircle,
                                 UIView *segmentControl,
                                 UIView *capsuleView,
                                 UIView *pillView,
                                 UIView *scrollContainer,
                                 UIView *arrowView,
                                 DKTopBarRestMetrics restMetrics,
                                 BOOL lightPage,
                                 CGFloat refreshTipProgress) {
    DKTopBarCollapseMode resolved = DKTopBarCollapseResolvedMode();
    BOOL containerChanged = (gTopContainer != nil && gTopContainer != container);
    if (containerChanged) {
        DKTopRestoreAllViewsToRest();
        DKTopSyncGesturesOnContainer(gTopContainer, NO);
    }

    gTopContainer = container;
    gTopLeftItem = leftItem;
    gTopLeftCircle = leftCircle;
    gTopRightItem = rightItem;
    gTopRightCircle = rightCircle;
    gTopControl = segmentControl;
    gTopCapsule = capsuleView;
    gTopPill = pillView;
    gTopScrollContainer = scrollContainer;
    gTopArrow = arrowView;
    gTopRest = restMetrics;
    gTopLightPage = lightPage;
    gTopRefreshTipProgress = refreshTipProgress;

    if (resolved == DKTopBarCollapseModeOff || !container) {
        if (gTopActiveMode != DKTopBarCollapseModeOff || gTopHasPose) {
            gTopActiveMode = DKTopBarCollapseModeOff;
            DKTopRestoreAllViewsToRest();
        }
        DKTopSyncGesturesOnContainer(container, NO);
        return;
    }

    BOOL modeChanged = (resolved != gTopActiveMode);
    if (modeChanged) {
        DKTopRestoreAllViewsToRest();
        gTopActiveMode = resolved;
        DKDockMotionReset(&gTopMotion, resolved == DKTopBarCollapseModeSiriai ? 1 : 0, 0.0);
    }

    gTopVelocityAdaptiveCached = DKPrefBool(DKKeyDockVelocityAdaptiveSpeed);
    DKDockMotionSetVelocityAdaptive(&gTopMotion, gTopVelocityAdaptiveCached ? 1 : 0);
    BOOL hideLine = DKTopBarSiriaiShouldHideLine();
    if (hideLine != gTopSiriaiHidesLine) {
        BOOL wasFading = gTopSiriaiFadingLine || gTopSiriaiMaterial > DKSiriaiWhiteProgress;
        gTopSiriaiHidesLine = hideLine;
        gTopSiriaiFadingLine = NO;
        gTopFadeGen++;
        if (gTopActiveMode == DKTopBarCollapseModeSiriai && gTopCompact && !gTopFollowing) {
            if (wasFading && !hideLine) DKTopStartDisplayLink();
            else if (hideLine && (!gTopDisplayLink || gTopDisplayLink.paused)) DKTopScheduleSiriaiFade();
        }
    }

    DKTopSyncGesturesOnContainer(container, YES);

    if (refreshTipProgress > 0.01 && (gTopCompact || gTopProgress > 0.001 || gTopFollowing)) {
        gTopRefreshTipProgress = 0.0;
        DKTopBarMotionSetCompact(NO, NO);
        gTopRefreshTipProgress = refreshTipProgress;
        return;
    }

    BOOL physicsActive = gTopFollowing
        || (gTopDisplayLink && !gTopDisplayLink.paused)
        || (gTopTikTokAnimator != nil && gTopTikTokAnimator.state == UIViewAnimatingStateActive);
    if (!physicsActive) {
        gTopProgress = gTopCompact ? 1.0 : 0.0;
        if (gTopActiveMode == DKTopBarCollapseModeSiriai) {
            gTopSiriaiMaterial = gTopCompact
                ? (gTopSiriaiFadingLine ? DKSiriaiHiddenProgress : DKSiriaiWhiteProgress)
                : 1.0;
        } else {
            gTopSiriaiMaterial = 1.0;
        }
        DKTopApplyGeometry(YES, NO);
    }
}

BOOL DKTopBarMotionHandleHitTest(UIView *container,
                                 CGPoint point,
                                 UIEvent *event,
                                 UIView **outHitView) {
    (void)event;
    if (!container || container != gTopContainer || gTopActiveMode != DKTopBarCollapseModeSiriai) return NO;
    if (!gTopLastGeometry.siriaiLineInteractive) return NO;
    if (!CGRectIsEmpty(gTopLineFrame) && CGRectContainsPoint(CGRectInset(gTopLineFrame, -24.0, -14.0), point)) {
        if (outHitView) *outHitView = container;
        return YES;
    }
    if (!gTopLastGeometry.capsuleInteractive && !gTopLastGeometry.leftInteractive && !gTopLastGeometry.rightInteractive) {
        if (outHitView) *outHitView = nil;
        return YES;
    }
    return NO;
}

void DKTopBarMotionSetRefreshTipProgress(CGFloat progress) {
    if (progress > 0.01 && gTopActiveMode != DKTopBarCollapseModeOff) {
        if (gTopCompact || gTopProgress > 0.001 || gTopFollowing) {
            gTopRefreshTipProgress = 0.0;
            DKTopBarMotionSetCompact(NO, NO);
        }
    }
    gTopRefreshTipProgress = progress;
}

BOOL DKTopBarMotionBeginFeedDrag(CGPoint originInWindow, BOOL *caughtMotion) {
    if (caughtMotion) *caughtMotion = NO;
    if (!DKTopBarMotionFeedReady()) return NO;
    DKTopStopSiriaiBreath();
    gTopSessionGen++;

    BOOL active = gTopHasPose
        && ((gTopDisplayLink && !gTopDisplayLink.paused)
            || (gTopTikTokAnimator != nil && gTopTikTokAnimator.state == UIViewAnimatingStateActive));
    if (gTopActiveMode == DKTopBarCollapseModeTikTok && gTopTikTokAnimator) {
        // 中途无缝打断：读取 presentationLayer 当前缩放反推出连续进度，避免跳变。
        CALayer *pres = gTopControl.layer.presentationLayer;
        if (pres) {
            CGFloat curScale = hypot(pres.transform.m11, pres.transform.m12);
            double minCompactW = fmin(gTopRest.capsuleWidth, fmax(gTopRest.capsuleHeight * 2.15, gTopRest.capsuleWidth * 0.84));
            double compactScale = fmin(DKDockLimit(minCompactW / fmax(1.0, gTopRest.capsuleWidth), 0.74, 1.0), 0.80);
            if (compactScale < 0.999) {
                gTopProgress = (CGFloat)DKDockLimit((1.0 - curScale) / (1.0 - compactScale), 0.0, 1.0);
                gTopOvertravel = 0.0;
            }
        }
        DKTopStopTikTokAnimator();
    }
    double progress = gTopProgress + gTopOvertravel;
    double shellY = gTopMotion.frame.shellY;

    UIView *container = gTopContainer;
    CGPoint grip = container.window ? [container convertPoint:originInWindow fromView:container.window] : CGPointZero;
    double width = fmax(1.0, (double)CGRectGetWidth(container.bounds));
    gTopGripWindowX = originInWindow.x;
    gTopGripWidth = (CGFloat)width;
    gTopGripFraction = (CGFloat)DKDockLimit(grip.x / width, 0.0, 1.0);

    gTopVelocityAdaptiveCached = DKPrefBool(DKKeyDockVelocityAdaptiveSpeed);
    DKDockMotionSetVelocityAdaptive(&gTopMotion, gTopVelocityAdaptiveCached ? 1 : 0);
    DKDockMotionBegin(&gTopMotion, progress, shellY, gTopGripFraction);
    gTopProgress = (CGFloat)DKDockLimit(progress, 0.0, 1.0);
    gTopGrabOvertravel = gTopOvertravel = (CGFloat)(progress - gTopProgress);

    BOOL keepSiriaiFaded = (gTopActiveMode == DKTopBarCollapseModeSiriai)
        && DKSiriaiShouldPreserveHiddenLine(gTopCompact ? 1 : 0, gTopSiriaiHidesLine ? 1 : 0,
                                            gTopSiriaiFadingLine ? 1 : 0, gTopSiriaiMaterial);
    if (keepSiriaiFaded) {
        gTopSiriaiFadingLine = YES;
    } else {
        gTopSiriaiFadingLine = NO;
        gTopFadeGen++;
        gTopScheduledFadeTicket = 0;
    }

    gTopFollowing = YES;
    gTopDragTarget = (CGFloat)progress;
    DKTopStartDisplayLink();
    if (caughtMotion) *caughtMotion = active;
    return YES;
}

void DKTopBarMotionUpdateFeedDrag(CGFloat target, CGFloat rawTranslationY, CGFloat velocityY,
                                  CGFloat windowX, NSTimeInterval timestamp) {
    if (!gTopFollowing || gTopActiveMode == DKTopBarCollapseModeOff) return;
    BOOL siri = (gTopActiveMode == DKTopBarCollapseModeSiriai);
    double adjTarget = (double)target + gTopGrabOvertravel * exp(-fmax(0.0, fabs(rawTranslationY) - DKFeedDeadZone) / 8.0);
    double clamped = DKDockLimit(adjTarget, siri ? -0.040 : -0.075, siri ? 1.025 : 1.075);
    if (UIAccessibilityIsReduceMotionEnabled()) clamped = DKDockLimit(clamped, 0.0, 1.0);
    gTopDragTarget = (CGFloat)clamped;
    DKDockMotionInput(&gTopMotion, clamped, rawTranslationY, velocityY,
                      gTopGripFraction + (windowX - gTopGripWindowX) / fmax(1.0, (double)gTopGripWidth),
                      timestamp);
    if (DKSiriaiDragShouldWakeHiddenLine(clamped) && siri && gTopSiriaiFadingLine) {
        gTopSiriaiFadingLine = NO;
        gTopFadeGen++;
        gTopScheduledFadeTicket = 0;
    }
    if (gTopActiveMode == DKTopBarCollapseModeTikTok) {
        gTopProgress = (CGFloat)DKDockLimit(clamped, 0.0, 1.0);
        gTopOvertravel = (CGFloat)(clamped - gTopProgress);
        gTopMotion.frame.progress = clamped;
        gTopMotion.frame.shellY = DKDockLimit(rawTranslationY * 0.045, -3.6, 3.2);
        gTopMotion.frame.strain = DKDockLimit(rawTranslationY / 90.0, -1.0, 1.0);
        gTopMotion.frame.settled = 0;
        DKTopStopTikTokAnimator();
        DKTopApplyGeometry(NO, NO);
        return;
    }
    DKTopStartDisplayLink();
}

void DKTopBarMotionEndFeedDrag(BOOL compact, CGFloat velocityY, BOOL cancelReturn) {
    if (!gTopFollowing) return;
    if (gTopActiveMode == DKTopBarCollapseModeTikTok) {
        gTopFollowing = NO;
        gTopCompact = compact;
        double goal = compact ? 1.0 : 0.0;
        double span = goal - (double)gTopProgress;
        double unitVel = (fabs(span) > 0.02 && !cancelReturn)
            ? DKTikTokClamp((-(double)velocityY / 320.0) / span, -10.0, 10.0) : 0.0;
        gTopProgress = (CGFloat)goal;
        gTopOvertravel = 0.0;
        gTopDragTarget = (CGFloat)goal;
        DKDockMotionReset(&gTopMotion, 0, goal);
        DKTopBarGeometry targetGeom = DKTopBarTikTokShape(gTopRest, gTopMotion.frame,
                                                          UIAccessibilityIsReduceMotionEnabled() ? 1 : 0);
        DKTopApplyTikTokGeometryAnimated(targetGeom, YES, fabs(velocityY), (CGFloat)unitVel);
        return;
    }
    DKDockMotionRelease(&gTopMotion, compact ? 1.0 : 0.0, velocityY, cancelReturn ? 1 : 0);
    DKTopBarMotionSetCompact(compact, YES);
}

void DKTopBarMotionSetCompact(BOOL compact, BOOL animated) {
    if (gTopActiveMode == DKTopBarCollapseModeOff || !gTopContainer) return;
    if (gTopActiveMode == DKTopBarCollapseModeTikTok) {
        BOOL wasFollowing = gTopFollowing;
        double goal = compact ? 1.0 : 0.0;
        if (gTopCompact == compact && !wasFollowing && animated
            && (gTopTikTokAnimator != nil && gTopTikTokAnimator.state == UIViewAnimatingStateActive)) {
            return;
        }
        gTopFollowing = NO;
        gTopCompact = compact;
        gTopProgress = (CGFloat)goal;
        gTopOvertravel = 0.0;
        gTopDragTarget = (CGFloat)goal;
        gTopVelocityAdaptiveCached = DKPrefBool(DKKeyDockVelocityAdaptiveSpeed);
        DKDockMotionReset(&gTopMotion, 0, goal);
        DKTopBarGeometry targetGeom = DKTopBarTikTokShape(gTopRest, gTopMotion.frame,
                                                          UIAccessibilityIsReduceMotionEnabled() ? 1 : 0);
        DKTopApplyTikTokGeometryAnimated(targetGeom, animated, 480.0, 0.0);
        return;
    }
    BOOL wasFollowing = gTopFollowing;
    BOOL siri = (gTopActiveMode == DKTopBarCollapseModeSiriai);
    gTopSiriaiHidesLine = DKTopBarSiriaiShouldHideLine();
    if (wasFollowing || !compact) {
        DKTopStopSiriaiBreath();
        gTopSiriaiFadingLine = compact && gTopProgress >= 0.92
            && DKSiriaiShouldPreserveHiddenLine(1, gTopSiriaiHidesLine ? 1 : 0,
                                                gTopSiriaiFadingLine ? 1 : 0, gTopSiriaiMaterial);
        gTopFadeGen++;
        gTopScheduledFadeTicket = 0;
    }
    double goal = compact ? 1.0 : 0.0;
    double expectedMat = (siri && compact)
        ? (gTopSiriaiFadingLine ? DKSiriaiHiddenProgress : DKSiriaiWhiteProgress)
        : 1.0;
    BOOL breathSettled = !siri || gTopSiriaiFadingLine || fabs(gTopBreathScale - 1.0) <= 5e-4;
    if (gTopCompact == compact && !wasFollowing && animated && !gTopMotion.held && gTopMotion.macroGoal == goal
        && ((gTopDisplayLink && !gTopDisplayLink.paused)
            || (fabs(gTopProgress - goal) <= 1e-5 && fabs(gTopOvertravel) <= 1e-5
                && gTopMotion.frame.settled && breathSettled
                && fabs(gTopSiriaiMaterial - expectedMat) <= 1e-5))) {
        if (siri && compact && gTopSiriaiHidesLine && !gTopSiriaiFadingLine
            && gTopSiriaiMaterial < DKSiriaiHiddenProgress - 0.001) {
            DKTopScheduleSiriaiFade();
        }
        return;
    }
    if (!wasFollowing || gTopMotion.held) DKDockMotionRelease(&gTopMotion, goal, 0.0, 0);
    gTopCompact = compact;
    gTopFollowing = NO;

    if (!animated || !gTopContainer.window || UIAccessibilityIsReduceMotionEnabled()
        || (fabs(gTopProgress - goal) <= 1e-5 && fabs(gTopOvertravel) <= 1e-5
            && gTopMotion.frame.settled && breathSettled
            && fabs(gTopSiriaiMaterial - expectedMat) <= 1e-5)) {
        DKTopFinishMotion();
        return;
    }
    DKTopStartDisplayLink();
}

void DKTopBarMotionReconcileIdle(BOOL hasActivePan) {
    gTopLastFrameTime = 0.0;
    if (!hasActivePan && gTopDirectDragActive) {
        gTopDirectDragActive = NO;
        gTopDirectPan.enabled = NO;
        gTopDirectPan.enabled = YES;
    }
    if (hasActivePan || gTopActiveMode == DKTopBarCollapseModeOff || !gTopContainer) return;
    if (gTopFollowing) {
        DKTopBarMotionEndFeedDrag(gTopCompact, 0.0, YES);
    } else if (gTopActiveMode == DKTopBarCollapseModeSiriai && gTopCompact
               && (!gTopDisplayLink || gTopDisplayLink.paused)) {
        double matWhite = DKSiriaiSmoothstep(1.0, DKSiriaiWhiteProgress, gTopSiriaiMaterial);
        double surfaceAlpha = 1.0 - DKSiriaiSmoothstep(DKSiriaiWhiteProgress, DKSiriaiHiddenProgress, gTopSiriaiMaterial);
        BOOL eligible = DKSiriaiBreathEligible(
            1, 0, gTopSiriaiFadingLine ? 1 : 0, 0,
            UIAccessibilityIsReduceMotionEnabled() ? 1 : 0,
            gTopProgress, 0.0, surfaceAlpha, matWhite) != 0;
        DKTopSyncSiriaiBreath(eligible, gTopSiriaiLine ? gTopSiriaiLine.opacity : 0.0f);
        if (gTopSiriaiHidesLine && !gTopSiriaiFadingLine && gTopSiriaiMaterial < DKSiriaiHiddenProgress - 0.001) {
            DKTopScheduleSiriaiFade();
        }
    }
}

void DKTopBarMotionRefresh(void) {
    DKTopBarCollapseMode resolved = DKTopBarCollapseResolvedMode();
    if (resolved == DKTopBarCollapseModeOff) {
        gTopActiveMode = DKTopBarCollapseModeOff;
        DKTopRestoreAllViewsToRest();
        DKTopSyncGesturesOnContainer(gTopContainer, NO);
        return;
    }
    if (resolved != gTopActiveMode) {
        DKTopRestoreAllViewsToRest();
        gTopActiveMode = resolved;
        DKDockMotionReset(&gTopMotion, resolved == DKTopBarCollapseModeSiriai ? 1 : 0, 0.0);
    }
    gTopSiriaiHidesLine = DKTopBarSiriaiShouldHideLine();
    if (gTopContainer) {
        DKTopSyncGesturesOnContainer(gTopContainer, YES);
        DKTopApplyGeometry(YES, NO);
        if (gTopActiveMode == DKTopBarCollapseModeSiriai && gTopCompact && !gTopFollowing
            && gTopSiriaiHidesLine && !gTopSiriaiFadingLine) {
            DKTopScheduleSiriaiFade();
        }
    }
}

void DKTopBarMotionTeardown(UIView *container) {
    if (container && gTopContainer && container != gTopContainer) return;
    DKTopSyncGesturesOnContainer(gTopContainer, NO);
    DKTopRestoreAllViewsToRest();
    gTopActiveMode = DKTopBarCollapseModeOff;
    gTopContainer = nil;
    gTopLeftItem = nil;
    gTopLeftCircle = nil;
    gTopRightItem = nil;
    gTopRightCircle = nil;
    gTopControl = nil;
    gTopCapsule = nil;
    gTopPill = nil;
    gTopScrollContainer = nil;
    gTopArrow = nil;
}

NSString *DKTopBarMotionStatus(void) {
    static NSString *const kRawNames[] = { @"关闭", @"跟随底栏", @"tiktok交互", @"Siriai交互" };
    static NSString *const kEffNames[] = { @"关闭", @"跟随", @"tiktok交互", @"Siriai交互" };
    DKTopBarCollapseMode raw = DKTopBarCollapseCurrentMode();
    DKTopBarCollapseMode eff = DKTopBarCollapseResolvedMode();
    return [NSString stringWithFormat:@"  顶栏动态交互=%@(生效=%@) · 状态=%@(进度=%.2f) · 隐藏短线=%d · 三体中心=(左%.1f 中%.1f 右%.1f) 胶囊=%.1fx%.1f\n",
            kRawNames[(NSUInteger)raw < 4 ? raw : 0],
            kEffNames[(NSUInteger)eff < 4 ? eff : 0],
            gTopCompact ? @"收缩" : @"展开",
            (double)gTopProgress,
            gTopSiriaiHidesLine ? 1 : 0,
            gTopLastGeometry.leftCenterX,
            gTopLastGeometry.capsuleCenterX,
            gTopLastGeometry.rightCenterX,
            gTopLastGeometry.capsuleWidth,
            gTopLastGeometry.capsuleHeight];
}
