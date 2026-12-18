#import "DKInteractionAnimations.h"
#import "DKInteractionMotion.h"
#import "DKGeminiMessageTransition.h"
#import "DKChatGlassStore.h"
#import "DKGlassFlexView.h"
#import "DKSettingsInternal.h"
#import "DKCommentGlass.h"
#import "DKInstagramStyle.h"
#import "DKKeys.h"
#import "DKFeedImmersionGeometry.h"
#import "DKVideoSwitchSpeed.h"
#import "DKVideoSwitchSpeedMath.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

// All transient feedback is strictly additive on presentation layers.
// Never mutate a host view's model frame/transform or delay its native action.
// Zero-latency invariant: every interaction animation begins at t = 0 of user intent,
// never in a post-dismiss or interactive-completion callback.
static BOOL gMotionEnabled;
static BOOL gReduceMotion;
static __weak UITouch *gPressTouch;
static __weak UIView *gPressedView;
static __weak UIView *gPressedSecondaryIcon;
static CGPoint gPressOrigin;
static CGPoint gTouchBeganWindowPoint;
static CGPoint gPressLastTrackedPoint;
static CFTimeInterval gPressLastTrackTime = 0.0;
static NSTimeInterval gPressStart;
static __weak CAGradientLayer *gPressLight;
static BOOL gPressInList;
static BOOL gPressSwitch;
static BOOL gPressDragged;

// Passive horizontal Dock slide tracker (supports both DKInstagramDockView and native 4-tab DKGlassTabBar).
static __weak UITouch *gDockSlideTouch;
static __weak UIView *gDockSlideContainer;
static NSArray<UIView *> *gDockSlideHoveredGroup;
static NSArray<NSArray<UIView *> *> *gDockSlideCachedSlotGroups;
static CGFloat gDockSlideCachedMidX[8];
static CGRect gDockSlideCachedHitZone;
static NSInteger gDockSlideStartSlot = NSNotFound;
static NSInteger gDockSlideCurrentSlot = NSNotFound;
static BOOL gDockSlideMovedAcrossSlots = NO;
static UISelectionFeedbackGenerator *gDockSlideHaptic;

// Pending bottom-bar tab switch state (unifies INS 5-tab Dock and native 4-tab bar).
static NSInteger gPendingTabDirection = 0;
static CFTimeInterval gPendingTabTimestamp = 0.0;
static CFTimeInterval gLastTabAnimTimestamp = 0.0;

// Active comment / share sheet references for t = 0 close-tap & backdrop-tap folding.
static NSHashTable<UIViewController *> *gLiveSheetControllers;
static CFTimeInterval gLastKeyboardOpenTimestamp = 0.0;
static CFTimeInterval gLastKeyboardCloseTimestamp = 0.0;
static __weak UIView *gActiveEditingTextInput;
static BOOL gComposerSessionOpen = NO;
static __weak UIView *gComposerOpenSurface = nil;

// Comment reply unfold (GlassAccordion staggered sub-reply reveal) state.
static __weak UICollectionView *gReplyUnfoldCollection;
static NSHashTable<UIView *> *gReplyPreExistingCells;
static CFTimeInterval gReplyUnfoldDeadline = 0.0;
static int gReplyUnfoldCount = 0;

static NSString *const DKPressKey = @"dye.interaction.press";
static NSString *const DKPageKey = @"dye.interaction.page";
static NSString *const DKPageFadeKey = @"dye.interaction.pageFade";
static NSString *const DKInputKey = @"dye.interaction.input";
static NSString *const DKTabSwitchKey = @"dye.interaction.tabSwitch";
static NSString *const DKReplyUnfoldKey = @"dye.interaction.replyUnfold";
static NSString *const DKIconAccentKey = @"dye.interaction.iconAccent";
static NSString *const DKDockHoverKey = @"dye.interaction.dockHover";

static char kDKPanelCloseFoldStampKey;
static char kDKPanelOpenStampKey;
static char kDKCommentInputAnimatedStampKey;
static char kDKCommentListAnimatedStampKey;
static char kDKChatOpenStampKey;
static char kDKChatAnimatedMaskKey;
static char kDKShareCascadeStampKey;
static char kDKCachedMediaLayerBoxKey;

@interface DKWeakLayerRefBox : NSObject
@property (nonatomic, weak) CALayer *layer;
@property (nonatomic, assign) BOOL searched;
@property (nonatomic, assign) NSUInteger subviewCountStamp;
@property (nonatomic, assign) CFTimeInterval lastMissTime;
@end
@implementation DKWeakLayerRefBox
@end

static void DKMotionConfigureHighFPS(CAAnimation *animation) {
    if (!animation) return;
    if (@available(iOS 15.0, *)) {
        animation.preferredFrameRateRange = CAFrameRateRangeMake(80.0f, 120.0f, 120.0f);
    }
}

static CAMediaTimingFunction *DKLiquidDecelCurve(void) {
    return [CAMediaTimingFunction functionWithControlPoints:0.16f :1.0f :0.30f :1.0f];
}

static CAMediaTimingFunction *DKLiquidSoftCurve(void) {
    return [CAMediaTimingFunction functionWithControlPoints:0.22f :0.92f :0.28f :1.0f];
}

static CAMediaTimingFunction *DKLiquidExitCurve(void) {
    // 速度连续的 iOS 26 流体退场缓出（起手初速与手势/模态滑落顺滑对齐，尾段柔和缓冲落定）
    return [CAMediaTimingFunction functionWithControlPoints:0.25f :0.88f :0.34f :1.0f];
}

static NSValue *DKMotionPose(CGFloat scale, CGFloat y) {
    CATransform3D pose = CATransform3DMakeScale(scale, scale, 1.0);
    pose.m42 = y;
    return [NSValue valueWithCATransform3D:pose];
}

static CATransform3D DKMotionTransformXYScale(CGFloat tx, CGFloat ty, CGFloat sx, CGFloat sy) {
    CATransform3D pose = CATransform3DMakeScale(sx, sy, 1.0);
    pose.m41 = tx;
    pose.m42 = ty;
    return pose;
}

static UIWindow *DKActiveForegroundKeyWindow(void) {
    UIWindow *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState != UISceneActivationStateForegroundActive
            && ws.activationState != UISceneActivationStateForegroundInactive) continue;
        for (UIWindow *w in ws.windows) {
            if (w.hidden || w.windowLevel != UIWindowLevelNormal) continue;
            if (w.isKeyWindow) return w;
            if (!fallback) fallback = w;
        }
    }
    return fallback;
}

// DUXSettingSwitch wraps a UISwitch. Let UIKit move its own lens across
// the track and add only the temporary swell, never a second value change.
static UIView *DKSwitchLens(UIView *root, NSUInteger depth) {
    if (!depth || !root) return nil;
    for (UIView *child in root.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"_UILiquidLensView")]) return child;
        UIView *lens = DKSwitchLens(child, depth - 1);
        if (lens) return lens;
    }
    return nil;
}

static void DKMotionPlayTimed(UIView *view, NSString *key, NSArray<NSValue *> *poses,
                              NSArray<NSNumber *> *keyTimes, CFTimeInterval duration) {
    if (!view || !gMotionEnabled || poses.count < 2) return;
    CAKeyframeAnimation *animation = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
    animation.additive = YES;
    animation.values = poses;
    if (keyTimes.count == poses.count) {
        animation.keyTimes = keyTimes;
    }
    animation.duration = duration;
    NSMutableArray *curves = [NSMutableArray arrayWithCapacity:poses.count - 1];
    CAMediaTimingFunction *curve = DKLiquidSoftCurve();
    for (NSUInteger i = 1; i < poses.count; i++) {
        [curves addObject:(i + 1 == poses.count) ? DKLiquidDecelCurve() : curve];
    }
    animation.timingFunctions = curves;
    DKMotionConfigureHighFPS(animation);
    [view.layer addAnimation:animation forKey:key];
}

static void DKMotionPlay(UIView *view, NSString *key, NSArray<NSValue *> *poses,
                         CFTimeInterval duration) {
    DKMotionPlayTimed(view, key, poses, nil, duration);
}

static CATransform3D DKAdditivePresentationTransform(UIView *view, NSString *key) {
    if (!view || !key) return CATransform3DIdentity;
    CALayer *layer = view.layer;
    CALayer *pres = layer.presentationLayer;
    if (!pres || ![layer animationForKey:key]) return CATransform3DIdentity;
    return CATransform3DConcat(pres.transform, CATransform3DInvert(layer.transform));
}

static void DKMotionSpringTransformWithVelocity(UIView *view, NSString *key,
                                                CATransform3D from, CATransform3D to,
                                                CGFloat omega, CGFloat dampingRatio,
                                                CGFloat initialVelocity,
                                                CFTimeInterval delay, BOOL hold) {
    if (!view || !gMotionEnabled) return;
    CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"transform"];
    spring.additive = YES;
    spring.fromValue = [NSValue valueWithCATransform3D:from];
    spring.toValue = [NSValue valueWithCATransform3D:to];
    spring.mass = 1.0;
    spring.stiffness = omega * omega;
    spring.damping = 2.0 * omega * dampingRatio;
    if (isfinite(initialVelocity) && fabs(initialVelocity) > 1e-4) {
        spring.initialVelocity = initialVelocity;
    }
    CFTimeInterval settle = spring.settlingDuration;
    spring.duration = (settle > 0.08 && settle < 1.35)
        ? settle
        : DKInteractionSpringSettleDuration(omega, dampingRatio);
    if (delay > 0.0005) {
        spring.beginTime = [view.layer convertTime:CACurrentMediaTime() fromLayer:nil] + delay;
        spring.fillMode = hold ? kCAFillModeBoth : kCAFillModeBackwards;
    } else if (hold) {
        spring.fillMode = kCAFillModeForwards;
    }
    if (hold) {
        spring.removedOnCompletion = NO;
    }
    DKMotionConfigureHighFPS(spring);
    [view.layer addAnimation:spring forKey:key];
}

static void DKMotionSpringTransform(UIView *view, NSString *key,
                                    CATransform3D from, CATransform3D to,
                                    CGFloat omega, CGFloat dampingRatio,
                                    CFTimeInterval delay, BOOL hold) {
    DKMotionSpringTransformWithVelocity(view, key, from, to, omega, dampingRatio, 0.0, delay, hold);
}

static void DKMotionFadeIn(UIView *view, NSString *key, CGFloat fromOpacity,
                           CFTimeInterval duration, CFTimeInterval delay) {
    if (!view || !gMotionEnabled) return;
    CGFloat currentOpacity = view.layer.opacity;
    if (currentOpacity < 0.15f) return;
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @(MAX(0.0, MIN(currentOpacity, fromOpacity)));
    fade.toValue = @(currentOpacity);
    fade.duration = duration;
    fade.timingFunction = DKLiquidDecelCurve();
    if (delay > 0.0005) {
        fade.beginTime = [view.layer convertTime:CACurrentMediaTime() fromLayer:nil] + delay;
        fade.fillMode = kCAFillModeBackwards;
    }
    DKMotionConfigureHighFPS(fade);
    [view.layer addAnimation:fade forKey:key];
}

BOOL DKInteractionMotionEnabled(void) {
    return gMotionEnabled;
}

void DKInteractionPulseTabGlyph(UIView *glyphOrButton) {
    if (!gMotionEnabled || !glyphOrButton) return;
    UIView *target = glyphOrButton;
    for (UIView *sub in glyphOrButton.subviews) {
        if ([sub isKindOfClass:UIImageView.class]) {
            target = sub;
            break;
        }
    }
    // 无缝承接按压期 DKDockHoverKey 的实时呈现姿态，彻底消除松手瞬间从 1.13x 硬跳回 0.85x 的单帧闪断
    CATransform3D liveHover = DKAdditivePresentationTransform(target, DKDockHoverKey);
    CATransform3D livePulse = DKAdditivePresentationTransform(target, @"dk.insTabGlyphPulse");
    CATransform3D live = CATransform3DConcat(liveHover, livePulse);
    [target.layer removeAnimationForKey:DKDockHoverKey];
    [target.layer removeAnimationForKey:@"dk.insTabGlyphPulse"];

    CATransform3D p0 = CATransform3DIsIdentity(live)
        ? DKMotionTransformXYScale(0.0, 0.4, 0.95, 0.94)
        : live;
    CATransform3D p1 = DKMotionTransformXYScale(0.0, -2.5, 1.16, 1.18);
    CATransform3D p2 = DKMotionTransformXYScale(0.0, 0.18, 0.988, 0.986);
    CAKeyframeAnimation *pulse = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
    pulse.additive = YES;
    pulse.values = @[
        [NSValue valueWithCATransform3D:p0],
        [NSValue valueWithCATransform3D:p1],
        [NSValue valueWithCATransform3D:p2],
        [NSValue valueWithCATransform3D:CATransform3DIdentity],
    ];
    pulse.keyTimes = @[ @0.0, @0.32, @0.74, @1.0 ];
    pulse.duration = 0.34;
    CAMediaTimingFunction *rise = [CAMediaTimingFunction functionWithControlPoints:0.20f :0.90f :0.28f :1.0f];
    CAMediaTimingFunction *settle = [CAMediaTimingFunction functionWithControlPoints:0.22f :0.96f :0.34f :1.0f];
    pulse.timingFunctions = @[ rise, settle, DKLiquidDecelCurve() ];
    DKMotionConfigureHighFPS(pulse);
    [target.layer addAnimation:pulse forKey:@"dk.insTabGlyphPulse"];
}

// Search is driven by editing and empty/nonempty edges, never by each
// keystroke. Animate the material separately from the text/caret with continuous presentation handoff.
void DKInteractionSearchMotion(UIView *surface, UIView *button, UIView *panel, BOOL opening) {
    if (!gMotionEnabled) return;
    if (surface && !surface.hidden) {
        CATransform3D live = DKAdditivePresentationTransform(surface, DKInputKey);
        [surface.layer removeAnimationForKey:DKInputKey];
        CATransform3D start = CATransform3DConcat(
            live,
            CATransform3DMakeScale(opening ? 0.984 : 1.012, opening ? 0.962 : 1.024, 1.0));
        DKMotionSpringTransform(surface, DKInputKey, start, CATransform3DIdentity,
                                opening ? 18.2 : 18.8, 0.86, 0.0, NO);
    }
    if (button && !button.hidden) {
        CATransform3D liveBtn = DKAdditivePresentationTransform(button, DKInputKey);
        [button.layer removeAnimationForKey:DKInputKey];
        CATransform3D pinch = CATransform3DMakeScale(opening ? 0.84 : 0.90, 0.88, 1.0);
        pinch.m41 = (button.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? 1 : -1)
            * (opening ? 10.0 : 6.0);
        DKMotionSpringTransform(button, DKInputKey, CATransform3DConcat(liveBtn, pinch), CATransform3DIdentity,
                                opening ? 18.0 : 18.6, 0.85, 0.0, NO);
    }
    if (panel && !panel.hidden && panel.superview) {
        CATransform3D livePanel = DKAdditivePresentationTransform(panel, DKPageKey);
        [panel.layer removeAnimationForKey:DKPageKey];
        CATransform3D start = CATransform3DMakeScale(0.988, 0.986, 1.0);
        start.m42 = -MIN(12.0, CGRectGetHeight(panel.bounds) * 0.020);
        DKMotionSpringTransform(panel, DKPageKey, CATransform3DConcat(livePanel, start), CATransform3DIdentity,
                                opening ? 17.8 : 18.4, 0.87, 0.0, NO);
    }
}

#pragma mark - Bottom Bar Tab Switch & Horizontal Slide Choreography (GlassTabs Spatial Flow)

static UIScrollView *DKFindPrimaryScrollView(UIView *root, NSUInteger depth);
static UIView *DKFindTopNavigationBar(UIView *root, NSUInteger depth);

static void DKPlayTabSwitchOnView(UIView *destView, __unused NSInteger directionSign) {
    if (!gMotionEnabled || !destView || destView.hidden || !destView.window) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - gLastTabAnimTimestamp < 0.045) return;
    gLastTabAnimTimestamp = now;

    // 保持外层根容器与横向位移始终为 0、缩放始终为 1.0：
    // 1. 绝不缩小或偏移 AWEFeedDataSafeTableView / 根页面，彻底消除透明底栏边缘露黑/闪边与切栏卡顿；
    // 2. 仅对非视频流分页（消息、个人主页、搜索、商城）赋予零延迟纯纵向微托举，与底栏滑块切换完全解耦。
    [destView.layer removeAnimationForKey:DKPageFadeKey];
    UIView *topNav = DKFindTopNavigationBar(destView, 4);
    UIScrollView *primaryScroll = DKFindPrimaryScrollView(destView, 6);
    Class feedTableCls = NSClassFromString(@"AWEFeedDataSafeTableView");
    BOOL isFeedScroll = (primaryScroll && feedTableCls && [primaryScroll isKindOfClass:feedTableCls])
        || [NSStringFromClass(destView.class) containsString:@"Feed"];
    if (isFeedScroll) {
        [destView.layer removeAnimationForKey:DKTabSwitchKey];
        if (primaryScroll) [primaryScroll.layer removeAnimationForKey:DKTabSwitchKey];
        return;
    }

    if (primaryScroll && !primaryScroll.hidden && primaryScroll != (UIScrollView *)topNav) {
        [destView.layer removeAnimationForKey:DKTabSwitchKey];
        if (topNav && !topNav.hidden) {
            CATransform3D liveNav = DKAdditivePresentationTransform(topNav, @"dye.tabTopNavEnter");
            [topNav.layer removeAnimationForKey:@"dye.tabTopNavEnter"];
            CATransform3D navStart = CATransform3DConcat(liveNav,
                DKMotionTransformXYScale(0.0, -2.5, 1.0, 1.0));
            DKMotionSpringTransformWithVelocity(topNav, @"dye.tabTopNavEnter", navStart, CATransform3DIdentity,
                                                20.4, 0.93, 1.5, 0.0, NO);
        }
        CATransform3D liveBody = CATransform3DConcat(
            DKAdditivePresentationTransform(primaryScroll, DKTabSwitchKey),
            DKAdditivePresentationTransform(primaryScroll, DKPageKey));
        [primaryScroll.layer removeAnimationForKey:DKTabSwitchKey];
        [primaryScroll.layer removeAnimationForKey:DKPageKey];
        CATransform3D bodyStart = CATransform3DConcat(liveBody,
            DKMotionTransformXYScale(0.0, 5.0, 1.0, 1.0));
        DKMotionSpringTransformWithVelocity(primaryScroll, DKTabSwitchKey, bodyStart, CATransform3DIdentity,
                                            20.0, 0.93, 1.8, 0.0, NO);
        return;
    }

    CATransform3D liveTabPose = DKAdditivePresentationTransform(destView, DKTabSwitchKey);
    [destView.layer removeAnimationForKey:DKTabSwitchKey];
    CATransform3D startPose = CATransform3DConcat(liveTabPose,
        DKMotionTransformXYScale(0.0, 4.0, 1.0, 1.0));
    DKMotionSpringTransformWithVelocity(destView, DKTabSwitchKey, startPose, CATransform3DIdentity,
                                        20.0, 0.93, 1.6, 0.0, NO);
}

void DKInteractionNotifyBottomTabSwitch(NSInteger fromSlot, NSInteger toSlot) {
    if (!gMotionEnabled || fromSlot == toSlot) return;
    NSInteger dir = (toSlot > fromSlot) ? 1 : -1;
    gPendingTabDirection = dir;
    CFTimeInterval stamp = CACurrentMediaTime();
    gPendingTabTimestamp = stamp;

    // Only run the next-turn same-VC fallback for INS virtual Home <-> Reels switches (both inside tab index 0).
    // Real UITabBarController index changes can take >1 runloop turn during lazy tab construction, so firing early
    // would prematurely animate the outgoing tab and then double-animate when setSelectedIndex: commits.
    if (DKInstagramBottomDockActive() && fromSlot >= 0 && fromSlot <= 1 && toSlot >= 0 && toSlot <= 1) {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
            if (!gMotionEnabled || fabs(gPendingTabTimestamp - stamp) > 1e-6) return;
            gPendingTabTimestamp = 0.0;
            if (CACurrentMediaTime() - gLastTabAnimTimestamp < 0.05) return;
            UIWindow *keyWin = DKActiveForegroundKeyWindow();
            UIViewController *root = keyWin.rootViewController;
            UITabBarController *tbc = [root isKindOfClass:UITabBarController.class] ? (UITabBarController *)root : nil;
            if (!tbc) {
                for (UIViewController *child in root.childViewControllers) {
                    if ([child isKindOfClass:UITabBarController.class]) { tbc = (UITabBarController *)child; break; }
                }
            }
            UIView *dest = tbc.selectedViewController.viewIfLoaded ?: root.viewIfLoaded;
            if (dest) DKPlayTabSwitchOnView(dest, dir);
        });
        CFRunLoopWakeUp(CFRunLoopGetMain());
    }
}

static UITabBar *DKFindTabBarInView(UIView *root, NSUInteger depth) {
    if (!root || depth == 0) return nil;
    if ([root isKindOfClass:UITabBar.class]) return (UITabBar *)root;
    for (UIView *sub in root.subviews) {
        UITabBar *found = DKFindTabBarInView(sub, depth - 1);
        if (found) return found;
    }
    return nil;
}

static void DKCollectSortedTabButtons(UIView *root, NSMutableArray<UIView *> *out, NSUInteger depth) {
    if (!root || depth == 0 || root.hidden || root.alpha < 0.05) return;
    NSString *cls = NSStringFromClass(root.class);
    if ([cls containsString:@"TabButton"] || [cls containsString:@"UITabBarButton"]) {
        [out addObject:root];
        return;
    }
    for (UIView *sub in root.subviews) {
        DKCollectSortedTabButtons(sub, out, depth - 1);
    }
}

static UIView *DKResolveDockSlideContainer(UIView *hit) {
    Class insDockCls = NSClassFromString(@"DKInstagramDockView");
    for (UIView *v = hit; v && ![v isKindOfClass:UIWindow.class]; v = v.superview) {
        if (insDockCls && [v isKindOfClass:insDockCls]) return v;
        if ([v isKindOfClass:UITabBar.class]) return v;
    }
    return nil;
}

static UIView *DKResolveTabGlyphTarget(UIView *btn) {
    if (!btn) return nil;
    for (UIView *sub in btn.subviews) {
        if ([sub isKindOfClass:UIImageView.class]) return sub;
    }
    return btn;
}

static void DKSettleDockHoveredGroup(NSArray<UIView *> *group, CGFloat velocity, CGFloat omega, CGFloat zeta) {
    for (UIView *btn in group) {
        UIView *glyph = DKResolveTabGlyphTarget(btn);
        if (!glyph) continue;
        CATransform3D cur = DKAdditivePresentationTransform(glyph, DKDockHoverKey);
        [glyph.layer removeAnimationForKey:DKDockHoverKey];
        DKMotionSpringTransformWithVelocity(glyph, DKDockHoverKey, cur, CATransform3DIdentity,
                                            omega, zeta, velocity, 0.0, NO);
    }
}

static void DKLiftDockHoveredGroup(NSArray<UIView *> *group, CATransform3D targetPose,
                                   CGFloat omega, CGFloat zeta, BOOL useFallbackStart) {
    for (UIView *btn in group) {
        UIView *glyph = DKResolveTabGlyphTarget(btn);
        if (!glyph) continue;
        CATransform3D cur = DKAdditivePresentationTransform(glyph, DKDockHoverKey);
        CATransform3D from = (useFallbackStart && CATransform3DIsIdentity(cur))
            ? DKMotionTransformXYScale(0.0, 0.8, 0.94, 0.93) : cur;
        DKMotionSpringTransform(glyph, DKDockHoverKey, from, targetPose, omega, zeta, 0.0, YES);
    }
}

static void DKUpdateDockSlideHover(UIWindow *window, CGPoint winPt, BOOL began) {
    UIView *container = gDockSlideContainer;
    if (!container || !container.window) return;

    NSArray<NSArray<UIView *> *> *groups = gDockSlideCachedSlotGroups;
    if (began || groups.count < 2) {
        UITabBar *tabBar = [container isKindOfClass:UITabBar.class]
            ? (UITabBar *)container
            : DKFindTabBarInView(container, 4);

        NSMutableArray<UIView *> *collected = [NSMutableArray arrayWithCapacity:12];
        if (tabBar) {
            DKCollectSortedTabButtons(tabBar, collected, 5);
        }
        if (collected.count == 0) {
            for (UIView *sub in container.subviews) {
                for (UIView *b in sub.subviews) {
                    if ([b isKindOfClass:UIButton.class] && !b.hidden) [collected addObject:b];
                }
            }
        }
        if (collected.count < 2) return;

        [collected sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
            CGRect ra = [a convertRect:a.bounds toView:window];
            CGRect rb = [b convertRect:b.bounds toView:window];
            return CGRectGetMidX(ra) < CGRectGetMidX(rb) ? NSOrderedAscending : NSOrderedDescending;
        }];

        // iOS 26/27 _UITabBarPlatterView renders ContentView + SelectedContentView twin _UITabButton layers
        // at identical X centers; group twins into one logical slot so all 5 tabs survive and animate together.
        NSMutableArray<NSMutableArray<UIView *> *> *grouped = [NSMutableArray arrayWithCapacity:8];
        CGFloat groupMidXSum[8] = {0};
        for (UIView *btn in collected) {
            CGRect rb = [btn convertRect:btn.bounds toView:window];
            CGFloat mx = CGRectGetMidX(rb);
            if (grouped.count > 0) {
                NSUInteger lastIdx = grouped.count - 1;
                CGFloat lastAvg = groupMidXSum[lastIdx] / (CGFloat)grouped[lastIdx].count;
                if (fabs(mx - lastAvg) <= 3.5) {
                    [grouped[lastIdx] addObject:btn];
                    groupMidXSum[lastIdx] += mx;
                    continue;
                }
            }
            if (grouped.count >= 8) break;
            NSUInteger idx = grouped.count;
            [grouped addObject:[NSMutableArray arrayWithObject:btn]];
            groupMidXSum[idx] = mx;
        }
        if (grouped.count < 2) return;

        UIView *firstRep = grouped.firstObject.firstObject;
        UIView *lastRep = grouped.lastObject.firstObject;
        CGRect firstR = [firstRep convertRect:firstRep.bounds toView:window];
        CGRect lastR = [lastRep convertRect:lastRep.bounds toView:window];
        CGFloat minX = CGRectGetMinX(firstR) - 10.0;
        CGFloat maxX = CGRectGetMaxX(lastR) + 10.0;
        CGFloat minY = MIN(CGRectGetMinY(firstR), CGRectGetMinY(lastR)) - 22.0;
        CGFloat maxY = MAX(CGRectGetMaxY(firstR), CGRectGetMaxY(lastR)) + 22.0;
        gDockSlideCachedHitZone = CGRectMake(minX, minY, MAX(1.0, maxX - minX), MAX(1.0, maxY - minY));

        NSMutableArray<NSArray<UIView *> *> *immutable = [NSMutableArray arrayWithCapacity:grouped.count];
        for (NSUInteger i = 0; i < grouped.count; i++) {
            gDockSlideCachedMidX[i] = groupMidXSum[i] / (CGFloat)grouped[i].count;
            [immutable addObject:[grouped[i] copy]];
        }
        gDockSlideCachedSlotGroups = [immutable copy];
        groups = gDockSlideCachedSlotGroups;
    }

    if (!CGRectContainsPoint(gDockSlideCachedHitZone, winPt)) return;

    NSInteger bestSlot = 0;
    CGFloat bestDist = CGFLOAT_MAX;
    NSInteger count = MIN(8, (NSInteger)groups.count);
    for (NSInteger i = 0; i < count; i++) {
        CGFloat d = fabs(winPt.x - gDockSlideCachedMidX[i]);
        if (d < bestDist) {
            bestDist = d;
            bestSlot = i;
        }
    }

    if (began) {
        gDockSlideStartSlot = bestSlot;
        gDockSlideCurrentSlot = bestSlot;
        gDockSlideMovedAcrossSlots = NO;
        NSArray<UIView *> *grp = groups[(NSUInteger)bestSlot];
        gDockSlideHoveredGroup = grp;
        DKLiftDockHoveredGroup(grp, DKMotionTransformXYScale(0.0, -1.8, 1.09, 1.10), 20.6, 0.85, NO);
        return;
    }

    if (bestSlot != gDockSlideCurrentSlot) {
        if (gDockSlideHoveredGroup.count) {
            DKSettleDockHoveredGroup(gDockSlideHoveredGroup, 0.0, 19.6, 0.88);
        }
        gDockSlideCurrentSlot = bestSlot;
        gDockSlideMovedAcrossSlots = YES;
        NSArray<UIView *> *newGrp = groups[(NSUInteger)bestSlot];
        gDockSlideHoveredGroup = newGrp;
        DKLiftDockHoveredGroup(newGrp, DKMotionTransformXYScale(0.0, -2.4, 1.13, 1.14), 20.2, 0.84, YES);
        if (!DKPrefBool(DKKeyTabBarDisableHaptic)) {
            if (!gDockSlideHaptic) gDockSlideHaptic = [[UISelectionFeedbackGenerator alloc] init];
            [gDockSlideHaptic selectionChanged];
        }
    }
}

static void DKFinishDockSlideHover(BOOL cancelled) {
    NSArray<UIView *> *hovered = gDockSlideHoveredGroup;
    NSInteger startSlot = gDockSlideStartSlot;
    NSInteger endSlot = gDockSlideCurrentSlot;
    BOOL crossed = gDockSlideMovedAcrossSlots;
    gDockSlideTouch = nil;
    gDockSlideContainer = nil;
    gDockSlideHoveredGroup = nil;
    gDockSlideCachedSlotGroups = nil;
    gDockSlideCachedHitZone = CGRectZero;
    gDockSlideStartSlot = NSNotFound;
    gDockSlideCurrentSlot = NSNotFound;
    gDockSlideMovedAcrossSlots = NO;
    if (hovered.count) {
        DKSettleDockHoveredGroup(hovered, cancelled ? 0.0 : 2.6, cancelled ? 20.4 : 18.8, cancelled ? 0.92 : 0.82);
    }
    if (!cancelled && crossed && startSlot != NSNotFound && endSlot != NSNotFound && startSlot != endSlot) {
        // Record pending slide direction only; let AWENormalModeTabBarController -setSelectedIndex:
        // or DKInstagramDockView's committed tab switch trigger the page animation so non-switching drags never misfire early.
        gPendingTabDirection = (endSlot > startSlot) ? 1 : -1;
        gPendingTabTimestamp = CACurrentMediaTime();
    }
}

#pragma mark - Special Controls Detection & Micro-Interactions (图四 回复展开 / 点赞 / 点踩 / 分享)

static UIImageView *DKFindFirstImageSubview(UIView *root, NSUInteger depth) {
    if (!root || depth == 0) return nil;
    if ([root isKindOfClass:UIImageView.class]) return (UIImageView *)root;
    for (UIView *sub in root.subviews) {
        UIImageView *found = DKFindFirstImageSubview(sub, depth - 1);
        if (found) return found;
    }
    return nil;
}

static UILabel *DKFindFirstLabelSubview(UIView *root, NSUInteger depth) {
    if (!root || depth == 0) return nil;
    if ([root isKindOfClass:UILabel.class]) return (UILabel *)root;
    for (UIView *sub in root.subviews) {
        UILabel *found = DKFindFirstLabelSubview(sub, depth - 1);
        if (found) return found;
    }
    return nil;
}

static UICollectionView *DKEnclosingCollectionView(UIView *view) {
    for (UIView *v = view.superview; v; v = v.superview) {
        if ([v isKindOfClass:UICollectionView.class]) return (UICollectionView *)v;
    }
    return nil;
}

static void DKPlayHeartRippleOnView(UIView *host, UIView *iconView) {
    if (!host || !iconView) return;
    CGRect iconRect = [iconView convertRect:iconView.bounds toView:host];
    CGPoint center = CGPointMake(CGRectGetMidX(iconRect), CGRectGetMidY(iconRect));
    CGFloat radius = MAX(10.0, MAX(CGRectGetWidth(iconRect), CGRectGetHeight(iconRect)) * 0.68);

    CAShapeLayer *ring = [CAShapeLayer layer];
    ring.bounds = CGRectMake(0.0, 0.0, radius * 2.0, radius * 2.0);
    ring.position = center;
    ring.path = [UIBezierPath bezierPathWithOvalInRect:ring.bounds].CGPath;
    ring.fillColor = UIColor.clearColor.CGColor;
    ring.strokeColor = [UIColor colorWithRed:1.0 green:0.28 blue:0.42 alpha:0.68].CGColor;
    ring.lineWidth = 1.5;
    ring.opacity = 0.0f;
    [host.layer addSublayer:ring];

    CABasicAnimation *scale = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    scale.fromValue = @0.46;
    scale.toValue = @1.92;

    CAKeyframeAnimation *alpha = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    alpha.values = @[ @0.0, @0.66, @0.0 ];
    alpha.keyTimes = @[ @0.0, @0.22, @1.0 ];

    CAAnimationGroup *group = [CAAnimationGroup animation];
    group.animations = @[ scale, alpha ];
    group.duration = 0.38;
    group.timingFunction = DKLiquidDecelCurve();
    DKMotionConfigureHighFPS(group);

    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        [ring removeFromSuperlayer];
    }];
    [ring addAnimation:group forKey:@"dye.heartRipple"];
    [CATransaction commit];
}

static void DKArmReplyAccordionUnfold(UIView *footerButton) {
    UICollectionView *cv = DKEnclosingCollectionView(footerButton);
    if (!cv) return;
    gReplyUnfoldCollection = cv;
    if (!gReplyPreExistingCells) {
        gReplyPreExistingCells = [NSHashTable weakObjectsHashTable];
    } else {
        [gReplyPreExistingCells removeAllObjects];
    }
    for (UICollectionViewCell *cell in cv.visibleCells) {
        [gReplyPreExistingCells addObject:cell];
    }
    gReplyUnfoldCount = 0;
    gReplyUnfoldDeadline = CACurrentMediaTime() + 0.65;
}

static BOOL DKTriggerSpecialControlRelease(UIView *view) {
    if (!view || !gMotionEnabled) return NO;
    NSString *aid = view.accessibilityIdentifier ?: @"";
    NSString *alabel = view.accessibilityLabel ?: @"";

    // 1. 评论右侧点赞按钮（心形绽放 + 柔光涟漪 + 计数跳滚）
    if ([aid isEqualToString:@"CommentCellLikeButton"]) {
        UIImageView *heart = DKFindFirstImageSubview(view, 3);
        UILabel *countLabel = DKFindFirstLabelSubview(view, 3);
        if (heart) {
            CATransform3D p0 = CATransform3DMakeScale(0.76, 0.74, 1.0);
            CATransform3D p1 = DKMotionTransformXYScale(0.0, -3.4, 1.30, 1.34);
            CATransform3D p2 = CATransform3DMakeScale(0.95, 0.94, 1.0);
            DKMotionPlayTimed(heart, DKIconAccentKey, @[
                [NSValue valueWithCATransform3D:p0],
                [NSValue valueWithCATransform3D:p1],
                [NSValue valueWithCATransform3D:p2],
                [NSValue valueWithCATransform3D:CATransform3DIdentity],
            ], @[ @0.0, @0.34, @0.72, @1.0 ], 0.48);
            DKPlayHeartRippleOnView(view, heart);
        }
        if (countLabel && !countLabel.hidden && CGRectGetWidth(countLabel.bounds) > 0.5) {
            CATransform3D cStart = DKMotionTransformXYScale(0.0, 6.5, 0.86, 0.86);
            DKMotionSpringTransform(countLabel, DKIconAccentKey, cStart, CATransform3DIdentity,
                                    16.0, 0.68, 0.018, NO);
        }
        return YES;
    }

    // 2. 评论右侧点踩/碎心按钮（克制微倾回弹）
    if ([aid isEqualToString:@"CommentNewCellDislikeButton"]) {
        UIImageView *brokenHeart = DKFindFirstImageSubview(view, 3);
        UIView *target = brokenHeart ?: view;
        CATransform3D t0 = CATransform3DRotate(CATransform3DMakeScale(0.84, 0.84, 1.0), -0.22, 0, 0, 1);
        CATransform3D t1 = CATransform3DRotate(CATransform3DMakeScale(1.13, 1.13, 1.0), 0.10, 0, 0, 1);
        DKMotionPlayTimed(target, DKIconAccentKey, @[
            [NSValue valueWithCATransform3D:t0],
            [NSValue valueWithCATransform3D:t1],
            [NSValue valueWithCATransform3D:CATransform3DIdentity],
        ], @[ @0.0, @0.42, @1.0 ], 0.42);
        return YES;
    }

    // 3. 评论「展开N条回复」与「收起」按钮（箭头翻转 + 子回复层叠展开）
    BOOL isUnfold = [aid isEqualToString:@"CommentPanelCommentFooterUnfoldView"];
    BOOL isFold = !isUnfold && [aid isEqualToString:@"CommentPanelCommentFooterFoldView"];
    if (isUnfold || isFold) {
        UIImageView *chevron = DKFindFirstImageSubview(view, 3);
        if (chevron) {
            CGFloat angle = isUnfold ? -0.52 : 0.52;
            CGFloat nudgeY = isUnfold ? 2.6 : -2.6;
            CATransform3D start = CATransform3DRotate(DKMotionTransformXYScale(0.0, nudgeY, 0.85, 0.85), angle, 0, 0, 1);
            DKMotionSpringTransform(chevron, DKIconAccentKey, start, CATransform3DIdentity,
                                    15.8, 0.68, 0.0, NO);
        }
        if (isUnfold) {
            DKArmReplyAccordionUnfold(view);
        }
        return NO;
    }

    // 4. 分享按钮纸飞机轻盈起飞微动效（t = 0 即时反馈）
    if ([alabel containsString:@"分享"] || [aid containsString:@"Share"]) {
        UIView *icon = DKFindFirstImageSubview(view, 3) ?: view;
        CATransform3D launch0 = DKMotionTransformXYScale(-2.0, 2.0, 0.88, 0.88);
        CATransform3D launch1 = DKMotionTransformXYScale(3.8, -4.4, 1.22, 1.24);
        DKMotionPlayTimed(icon, DKIconAccentKey, @[
            [NSValue valueWithCATransform3D:launch0],
            [NSValue valueWithCATransform3D:launch1],
            [NSValue valueWithCATransform3D:CATransform3DIdentity],
        ], @[ @0.0, @0.40, @1.0 ], 0.44);
    }
    return NO;
}

static UIView *DKFindNearestNoteBottomIcon(UIView *noteBottomBar, UIWindow *window, CGPoint winPt) {
    if (!noteBottomBar) return nil;
    Class inheritedCls = NSClassFromString(@"DanceUI._InheritedView");
    UIView *best = nil;
    CGFloat bestDist = 46.0;
    // 1. 抖音 41.x KMP Compose 渲染层图标
    if (inheritedCls) {
        for (UIView *sub in noteBottomBar.subviews) {
            for (UIView *lvl1 in sub.subviews) {
                for (UIView *lvl2 in lvl1.subviews) {
                    for (UIView *render in lvl2.subviews) {
                        for (UIView *child in render.subviews) {
                            if (![child isKindOfClass:inheritedCls] || child.hidden) continue;
                            CGRect r = [child convertRect:child.bounds toView:window];
                            CGFloat d = hypot(CGRectGetMidX(r) - winPt.x, CGRectGetMidY(r) - winPt.y);
                            if (d < bestDist) {
                                bestDist = d;
                                best = child;
                            }
                        }
                    }
                }
            }
        }
    }
    if (best) return best;
    // 2. 抖音 40.4 原生 FullPageFeedBottomBarView -> UIStackView -> InteractionItemView -> UIImageView
    for (UIView *sub in noteBottomBar.subviews) {
        for (UIView *lvl1 in sub.subviews) {
            if (![lvl1 isKindOfClass:UIStackView.class]) continue;
            for (UIView *item in lvl1.subviews) {
                if (item.hidden || item.alpha <= 0.01) continue;
                UIImageView *iv = DKFindFirstImageSubview(item, 2);
                UIView *candidate = iv ?: item;
                CGRect r = [candidate convertRect:candidate.bounds toView:window];
                CGFloat d = hypot(CGRectGetMidX(r) - winPt.x, CGRectGetMidY(r) - winPt.y);
                if (d < bestDist) {
                    bestDist = d;
                    best = candidate;
                }
            }
        }
    }
    return best;
}

static DKChatGlassView *DKFindHitChatGlassInView(UIView *root, UIView *coordHost, CGPoint hostPoint, NSUInteger depth) {
    if (!root || depth > 3 || root.hidden || root.alpha <= 0.01) return nil;
    for (UIView *child in root.subviews) {
        if (child.hidden || child.alpha <= 0.01) continue;
        if ([child isKindOfClass:DKChatGlassView.class]) {
            CGRect rect = [child convertRect:child.bounds toView:coordHost];
            if (CGRectContainsPoint(CGRectInset(rect, -4.0, -4.0), hostPoint)) {
                return (DKChatGlassView *)child;
            }
        }
        if (depth < 3) {
            DKChatGlassView *nested = DKFindHitChatGlassInView(child, coordHost, hostPoint, depth + 1);
            if (nested) return nested;
        }
    }
    return nil;
}

static UIView *DKPressTarget(UIView *hit, UIWindow *window, CGPoint point) {
    gPressedSecondaryIcon = nil;
    UIView *candidate = nil;
    static Class dock, notification, settingSwitch, noteTop, noteBottom, noteNativeTop, noteNativeBottom, input, inlineInputCell, detailInputBg, miniEmojiBar;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        settingSwitch = NSClassFromString(@"DUXSettingSwitch");
        noteTop = NSClassFromString(@"AWEUGCKMPImpl.FullPageFeedKMPTopBarView");
        noteBottom = NSClassFromString(@"AWEUGCKMPImpl.FullPageFeedKMPBottomBarView");
        noteNativeTop = NSClassFromString(@"AWEKnowledgeRichContentImpl.FullPageFeedTopBarView");
        noteNativeBottom = NSClassFromString(@"AWEKnowledgeRichContentImpl.FullPageFeedBottomBarView");
        input = NSClassFromString(@"AWECommentInputViewSwiftImpl.CommentInputContainerView");
        inlineInputCell = NSClassFromString(@"AWEKnowledgeRichContentImpl.FullPageFeedCommentInputCell");
        detailInputBg = NSClassFromString(@"AWECommentInputBackgroundView");
        dock = NSClassFromString(@"DKInstagramDockView");
        notification = NSClassFromString(@"AWEInnerPushCommonView");
        miniEmojiBar = NSClassFromString(@"AWECommentMiniEmoticonPanelView");
    });
    for (UIView *v = hit; v && ![v isKindOfClass:UIWindow.class]; v = v.superview) {
        if (miniEmojiBar && [v isKindOfClass:miniEmojiBar]) return nil;
        if ([v isKindOfClass:%c(AWESettingsTableViewCell)] && [v respondsToSelector:@selector(itemModel)]
            && [((AWESettingsTableViewCell *)v).itemModel.identifier isEqualToString:DKKeyInteractionAnimations])
            return nil;

        if (inlineInputCell && [v isKindOfClass:inlineInputCell]) {
            for (UIView *sub in v.subviews) {
                if (sub.class == UIView.class && CGRectGetMinX(sub.frame) >= 44.0 && CGRectGetWidth(sub.frame) > 160.0) {
                    return sub;
                }
            }
            return v;
        }

        // 搜索详情页底部悬浮液态玻璃评论框（图三 & 40.4 cell 内置输入栏）
        if (detailInputBg && [v isKindOfClass:detailInputBg]) {
            CGPoint local = [window convertPoint:point toView:v];
            DKChatGlassView *glassHit = DKFindHitChatGlassInView(v, v, local, 0);
            if (glassHit) return glassHit;
        }

        BOOL isNoteTopBar = (noteTop && [v isKindOfClass:noteTop]) || (noteNativeTop && [v isKindOfClass:noteNativeTop]);
        BOOL isNoteBottomBar = (noteBottom && [v isKindOfClass:noteBottom]) || (noteNativeBottom && [v isKindOfClass:noteNativeBottom]);
        if (isNoteTopBar || isNoteBottomBar || (!candidate && input && [v isKindOfClass:input])) {
            CGPoint local = [window convertPoint:point toView:v];
            DKChatGlassView *glassHit = DKFindHitChatGlassInView(v, v, local, 0);
            if (glassHit) {
                if (isNoteBottomBar) {
                    gPressedSecondaryIcon = DKFindNearestNoteBottomIcon(v, window, point);
                }
                return glassHit;
            }
        }
        if ([v isKindOfClass:settingSwitch] || [v isKindOfClass:UISwitch.class]) {
            if ([v isKindOfClass:UIControl.class] && !((UIControl *)v).enabled) return nil;
            candidate = v;
        }
        // Leave the Dock lens (handled by passive Dock slide hover), sliders and text selection to their own tracking.
        if ([v isKindOfClass:UITabBar.class] || [v isKindOfClass:dock]
            || [v isKindOfClass:UISlider.class] || [v isKindOfClass:%c(AWEFeedProgressSlider)]
            || [v isKindOfClass:%c(AWEDPlayerProgressContainerView)]
            || [v isKindOfClass:UITextView.class] || [v isKindOfClass:UITextField.class]) return nil;
        // Allow search video cards (UICollectionViewCell up to 420pt tall) as tactile press cards, while skipping full-screen feed cells.
        CGFloat maxTargetHeight = ([v isKindOfClass:UICollectionViewCell.class] ? 460.0 : 180.0);
        if (candidate || CGRectIsEmpty(v.bounds) || CGRectGetHeight(v.bounds) > maxTargetHeight) continue;
        if ([v isKindOfClass:UIControl.class]) {
            if (!((UIControl *)v).enabled) return nil;
            candidate = v;
        } else if ([v isKindOfClass:notification] || [v isKindOfClass:UITableViewCell.class]
                   || [v isKindOfClass:UICollectionViewCell.class]) {
            NSString *clsName = NSStringFromClass(v.class);
            if ([clsName containsString:@"CommentNewCell"] || [clsName containsString:@"FeedViewCell"]
                || [clsName containsString:@"DetailTableViewCell"]) continue;
            candidate = v;
        } else if (![v isKindOfClass:UIScrollView.class]) {
            if ([v.accessibilityIdentifier isEqualToString:@"CommentNewCellReplyLabel"]) {
                candidate = v;
                continue;
            }
            for (UIGestureRecognizer *gesture in v.gestureRecognizers) {
                if ([gesture isKindOfClass:UITapGestureRecognizer.class] && gesture.enabled) {
                    candidate = v;
                    break;
                }
            }
        }
    }
    return candidate;
}

static CATransform3D DKPressPresentation(UIView *view) {
    CALayer *layer = view.layer;
    CALayer *visible = layer.presentationLayer;
    if (!visible || ![layer animationForKey:DKPressKey]) return CATransform3DIdentity;
    return CATransform3DConcat(visible.transform, CATransform3DInvert(layer.transform));
}

static void DKPressSpring(UIView *view, CATransform3D from, CATransform3D to,
                          CGFloat omega, CGFloat dampingRatio, BOOL hold) {
    DKMotionSpringTransform(view, DKPressKey, from, to, omega, dampingRatio, 0.0, hold);
}

static UIVisualEffectView *DKFindSpecularGlassHost(UIView *view) {
    if ([view isKindOfClass:DKChatGlassView.class] || [view isKindOfClass:DKGlassFlexView.class]) {
        return (UIVisualEffectView *)view;
    }
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:DKChatGlassView.class] || [sub isKindOfClass:DKGlassFlexView.class]
            || [sub isKindOfClass:UIVisualEffectView.class]) {
            return (UIVisualEffectView *)sub;
        }
    }
    return nil;
}

static void DKTrackPress(UIView *view, UIWindow *window, CGPoint point, BOOL began) {
    CFTimeInterval now = CACurrentMediaTime();
    if (!began && hypot(point.x - gPressLastTrackedPoint.x, point.y - gPressLastTrackedPoint.y) < 0.75
        && (now - gPressLastTrackTime) < 0.007) {
        return;
    }
    gPressLastTrackedPoint = point;
    gPressLastTrackTime = now;
    CGRect frame = [view convertRect:view.bounds toView:window];
    CGFloat w = CGRectGetWidth(frame), h = CGRectGetHeight(frame), size = MAX(w, h);
    gPressDragged |= hypot(point.x - gPressOrigin.x, point.y - gPressOrigin.y) > 6;
    if (gPressSwitch) {
        if (began) DKPressSpring(view, DKPressPresentation(view), CATransform3DMakeScale(1.18, 1.18, 1), 17.2, 0.78, YES);
        return;
    }
    CGFloat dx = DKInteractionPull(size, point.x - gPressOrigin.x, point.x - MIN(MAX(point.x, CGRectGetMinX(frame)), CGRectGetMaxX(frame)));
    CGFloat dy = DKInteractionPull(size, point.y - gPressOrigin.y, point.y - MIN(MAX(point.y, CGRectGetMinY(frame)), CGRectGetMaxY(frame)));
    CGFloat sx = DKInteractionStretch(size, w, dx), sy = DKInteractionStretch(size, h, dy);
    CGFloat swell = DKInteractionSwell(w, h, gPressInList);
    // List/search cards cushion inward with clear tactile depth; buttons & Liquid Glass capsules swell buoyantly like iOS 26 controls.
    BOOL isTableRow = gPressInList && [view isKindOfClass:UITableViewCell.class];
    CGFloat baseScale = isTableRow ? 0.986 : (gPressInList ? (1.0 - swell) : (1.0 + swell));
    CATransform3D pose = isTableRow
        ? CATransform3DMakeScale(baseScale, baseScale, 1.0)
        : CATransform3DMakeScale(baseScale * sx / sqrt(sy), baseScale * sy / sqrt(sx), 1.0);
    pose.m41 = isTableRow ? (dx * 0.12) : (gPressInList ? dx * 0.34 : dx * 0.90);
    pose.m42 = isTableRow ? (dy * 0.08) : (gPressInList ? dy * 0.24 : dy * 0.90);
    DKPressSpring(view, DKPressPresentation(view), pose,
                  began ? (isTableRow ? 20.4 : 18.6) : MAX(22.0, 2.0 * M_PI / (0.13 + size * 0.00030)),
                  began ? (isTableRow ? 0.94 : 0.84) : 0.93, YES);

    UIVisualEffectView *glassHost = DKFindSpecularGlassHost(view);
    if (!glassHost) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (began) {
        [gPressLight removeFromSuperlayer];
        CAGradientLayer *light = [CAGradientLayer layer];
        light.type = kCAGradientLayerRadial;
        // 温润通透的触控高光（峰值 0.21 + 90ms 渐显），既有清晰跟手光泽又绝不刺眼白闪
        light.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.21].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
        light.frame = glassHost.bounds;
        light.cornerRadius = MIN(CGRectGetWidth(glassHost.bounds), CGRectGetHeight(glassHost.bounds)) * 0.5;
        light.opacity = 1.0f;
        [glassHost.contentView.layer addSublayer:light];
        CABasicAnimation *fadeIn = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fadeIn.fromValue = @0.0f;
        fadeIn.toValue = @1.0f;
        fadeIn.duration = 0.09;
        fadeIn.timingFunction = DKLiquidDecelCurve();
        DKMotionConfigureHighFPS(fadeIn);
        [light addAnimation:fadeIn forKey:@"dye.lightIn"];
        gPressLight = light;
    }
    CGFloat x = MIN(1, MAX(0, (point.x - CGRectGetMinX(frame)) / MAX(1, w)));
    CGFloat y = MIN(1, MAX(0, (point.y - CGRectGetMinY(frame)) / MAX(1, h)));
    gPressLight.startPoint = CGPointMake(x, y);
    gPressLight.endPoint = CGPointMake(x + h / MAX(1, w), y + 1);
    [CATransaction commit];
}

static void DKFadeOutPressLight(CAGradientLayer *light) {
    if (!light || !light.superlayer) return;
    CALayer *pres = light.presentationLayer;
    float liveOpacity = pres ? pres.opacity : light.opacity;
    [light removeAnimationForKey:@"dye.lightIn"];
    if (liveOpacity <= 0.004f) {
        [light removeFromSuperlayer];
        return;
    }
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        [light removeFromSuperlayer];
    }];
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @(liveOpacity);
    fade.toValue = @0.0f;
    fade.duration = 0.24;
    fade.timingFunction = DKLiquidDecelCurve();
    DKMotionConfigureHighFPS(fade);
    light.opacity = 0.0f;
    [light addAnimation:fade forKey:@"dye.lightFade"];
    [CATransaction commit];
}

static void DKPressPulse(UIView *view, CATransform3D from) {
    BOOL row = [view isKindOfClass:UITableViewCell.class] || [view isKindOfClass:UICollectionViewCell.class];
    if (row) {
        // 列表行与搜索卡片采用连续呈现速度的近临界阻尼回弹，消除生硬关键帧折点
        CATransform3D startPose = CATransform3DIsIdentity(from)
            ? CATransform3DMakeScale(0.978, 0.978, 1.0) : from;
        DKPressSpring(view, startPose, CATransform3DIdentity, 19.2, 0.88, NO);
        return;
    }
    CGFloat swell = DKInteractionSwell(CGRectGetWidth(view.bounds), CGRectGetHeight(view.bounds), NO) * 0.92;
    CATransform3D crest = DKMotionTransformXYScale(0.0, -0.9, 1.0 + swell, 1.0 + swell * 1.03);
    DKMotionPlayTimed(view, DKPressKey, @[
        [NSValue valueWithCATransform3D:from],
        [NSValue valueWithCATransform3D:crest],
        [NSValue valueWithCATransform3D:CATransform3DIdentity],
    ], @[ @0.0, @0.34, @1.0 ], 0.34);
}

static void DKPulseSwitchLens(UIView *control) {
    UIView *lens = DKSwitchLens(control, 5);
    DKMotionPlayTimed(lens, DKPressKey, @[
        DKMotionPose(1, 0),
        DKMotionPose(1.28, 0),
        DKMotionPose(0.955, 0),
        DKMotionPose(1, 0),
    ], @[ @0.0, @0.34, @0.72, @1.0 ], 0.46);
}

static void DKReleasePress(BOOL cancelled) {
    UIView *view = gPressedView;
    UIView *secondaryIcon = gPressedSecondaryIcon;
    NSTimeInterval held = gPressTouch.timestamp - gPressStart;
    CAGradientLayer *activeLight = gPressLight;
    gPressedView = nil;
    gPressedSecondaryIcon = nil;
    gPressTouch = nil;
    gPressLight = nil;
    if (activeLight) {
        if (cancelled || !gMotionEnabled) [activeLight removeFromSuperlayer];
        else DKFadeOutPressLight(activeLight);
    }
    if (!view) return;
    CATransform3D from = DKPressPresentation(view);
    [view.layer removeAnimationForKey:DKPressKey];
    if (!gMotionEnabled || !view.window) return;

    if (!cancelled) {
        if (secondaryIcon && secondaryIcon.window) {
            DKMotionPlayTimed(secondaryIcon, DKIconAccentKey, @[
                DKMotionPose(0.84, 0.6),
                DKMotionPose(1.24, -2.5),
                DKMotionPose(0.965, 0.2),
                DKMotionPose(1.0, 0),
            ], @[ @0.0, @0.34, @0.72, @1.0 ], 0.44);
        }
        if (DKTriggerSpecialControlRelease(view)) {
            DKPressSpring(view, from, CATransform3DIdentity, 17.8, 0.84, NO);
            return;
        }
    }

    if (!cancelled && !gPressDragged && held < 0.24) {
        DKPressPulse(view, from);
    } else {
        DKPressSpring(view, from, CATransform3DIdentity, cancelled ? 20.0 : 18.0,
                      cancelled ? 0.92 : 0.85, NO);
    }
}

#pragma mark - Sheet Close t=0 Instant Fold Detection (Zero 1-Second Post-Close Delay!)

static UIView *DKResolveSheetAnimatedSurface(UIViewController *controller) {
    if (!controller || !controller.isViewLoaded) return nil;
    UIView *root = controller.view;
    NSString *cls = NSStringFromClass(controller.class);
    if ([cls containsString:@"Comment"]) {
        UIView *slot = DKCommentGlassCurrentSlot();
        if (slot && !slot.hidden && [slot isDescendantOfView:root]) return slot;
        for (UIViewController *child in controller.childViewControllers) {
            if ([NSStringFromClass(child.class) containsString:@"CommentContainerInner"] && child.isViewLoaded) {
                return child.view;
            }
        }
    }
    if ([cls containsString:@"SharePanel"] || [cls containsString:@"DUXContentSheet"]) {
        for (UIView *sub in root.subviews) {
            if (!sub.hidden && CGRectGetHeight(sub.bounds) > 120.0
                && CGRectGetHeight(sub.bounds) < CGRectGetHeight(root.bounds) * 0.96) {
                return sub;
            }
        }
    }
    return root;
}

static BOOL DKSheetSurfaceIsOnScreen(UIView *surface) {
    if (!surface || surface.hidden || !surface.window || surface.alpha < 0.05) return NO;
    CGRect inWin = [surface convertRect:surface.bounds toView:surface.window];
    CGFloat winH = CGRectGetHeight(surface.window.bounds);
    return winH > 100.0 && CGRectGetHeight(inWin) > 80.0 && CGRectGetMinY(inWin) < winH * 0.76;
}

static UIView *DKResolveCommentSiblingInputContainer(UIViewController *controller, UIView *surface) {
    if (!controller || !controller.isViewLoaded) return nil;
    if (![NSStringFromClass(controller.class) containsString:@"Comment"]) return nil;
    UIView *root = controller.view;
    UIView *glassInput = DKCommentGlassCurrentInputContainer();
    if (glassInput && !glassInput.hidden && [glassInput isDescendantOfView:root]
        && (!surface || ![glassInput isDescendantOfView:surface])) {
        return glassInput;
    }
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithArray:root.subviews];
    NSUInteger idx = 0;
    while (idx < queue.count && idx < 48) {
        UIView *v = queue[idx++];
        if (!v.hidden && [NSStringFromClass(v.class) containsString:@"CommentInputContainerView"]
            && (!surface || ![v isDescendantOfView:surface])) {
            return v;
        }
        if (v != surface) {
            for (UIView *sub in v.subviews) [queue addObject:sub];
        }
    }
    return nil;
}

static void DKClearHeldSurfaceAnimations(UIViewController *controller) {
    if (!controller || !controller.isViewLoaded) return;
    UIView *root = controller.view;
    [root.layer removeAnimationForKey:DKPageKey];
    [root.layer removeAnimationForKey:DKInputKey];
    UIView *surface = DKResolveSheetAnimatedSurface(controller);
    if (surface && surface != root) {
        [surface.layer removeAnimationForKey:DKPageKey];
        [surface.layer removeAnimationForKey:DKInputKey];
    }
    UIView *siblingInput = DKResolveCommentSiblingInputContainer(controller, surface);
    if (siblingInput) {
        [siblingInput.layer removeAnimationForKey:DKPageKey];
        [siblingInput.layer removeAnimationForKey:DKInputKey];
    }
    UIScrollView *commentList = surface ? DKFindPrimaryScrollView(surface, 6) : nil;
    if (commentList) {
        [commentList.layer removeAnimationForKey:@"dye.commentListCascade"];
    }
    UIView *panelInput = DKCommentGlassCurrentField();
    if (panelInput && [panelInput isDescendantOfView:root]) {
        [panelInput.layer removeAnimationForKey:DKInputKey];
    }
}

static void DKScheduleHeldAnimationRollbackOnCancel(UIViewController *controller) {
    id<UIViewControllerTransitionCoordinator> tc =
        controller.transitionCoordinator ?: controller.navigationController.transitionCoordinator;
    if (!tc) return;
    __weak UIViewController *weakVC = controller;
    [tc animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        if (context.isCancelled) {
            DKClearHeldSurfaceAnimations(weakVC);
        }
    }];
}

static void DKPlayImmediateSheetCloseFold(UIViewController *sheetVC) {
    if (!gMotionEnabled || !sheetVC) return;
    NSNumber *lastFold = objc_getAssociatedObject(sheetVC, &kDKPanelCloseFoldStampKey);
    CFTimeInterval now = CACurrentMediaTime();
    if (lastFold && (now - lastFold.doubleValue) < 0.45) return;

    UIView *surface = DKResolveSheetAnimatedSurface(sheetVC);
    if (!DKSheetSurfaceIsOnScreen(surface)) return;

    objc_setAssociatedObject(sheetVC, &kDKPanelCloseFoldStampKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL comment = [NSStringFromClass(sheetVC.class) containsString:@"Comment"];
    CATransform3D liveSheetPose = DKAdditivePresentationTransform(surface, DKPageKey);
    [surface.layer removeAnimationForKey:DKPageKey];
    // 半屏面板同频收拢下沉：保持终态直至离场（kCAFillModeForwards），评论主体与兄弟输入栏满宽 scale=1.0 同步退场
    CABasicAnimation *closeAnim = [CABasicAnimation animationWithKeyPath:@"transform"];
    closeAnim.additive = YES;
    closeAnim.fromValue = [NSValue valueWithCATransform3D:liveSheetPose];
    closeAnim.toValue = [NSValue valueWithCATransform3D:comment
        ? DKMotionTransformXYScale(0.0, 96.0, 1.0, 1.0)
        : DKMotionTransformXYScale(0.0, 26.0, 0.976, 0.962)];
    closeAnim.duration = comment ? 0.25 : 0.26;
    closeAnim.timingFunction = DKLiquidExitCurve();
    closeAnim.fillMode = kCAFillModeForwards;
    closeAnim.removedOnCompletion = NO;
    DKMotionConfigureHighFPS(closeAnim);
    [surface.layer addAnimation:closeAnim forKey:DKPageKey];

    if (comment) {
        UIView *siblingInput = DKResolveCommentSiblingInputContainer(sheetVC, surface);
        if (siblingInput && !siblingInput.hidden) {
            CATransform3D liveInputPose = DKAdditivePresentationTransform(siblingInput, DKPageKey);
            [siblingInput.layer removeAnimationForKey:DKPageKey];
            CABasicAnimation *inputClose = [CABasicAnimation animationWithKeyPath:@"transform"];
            inputClose.additive = YES;
            inputClose.fromValue = [NSValue valueWithCATransform3D:liveInputPose];
            inputClose.toValue = [NSValue valueWithCATransform3D:DKMotionTransformXYScale(0.0, 96.0, 1.0, 1.0)];
            inputClose.duration = 0.25;
            inputClose.timingFunction = DKLiquidExitCurve();
            inputClose.fillMode = kCAFillModeForwards;
            inputClose.removedOnCompletion = NO;
            DKMotionConfigureHighFPS(inputClose);
            [siblingInput.layer addAnimation:inputClose forKey:DKPageKey];
        }
    }

    DKScheduleHeldAnimationRollbackOnCancel(sheetVC);
}

static UIView *DKFindFirstResponderInView(UIView *root);

static BOOL DKTreeHasExpandedComposerOrEmoticonPanel(UIView *root, UIView *hit, NSUInteger depth) {
    if (!root || depth > 5) return NO;
    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha < 0.01) continue;
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"CommentInputContainerView"]) {
            if (CGRectGetHeight(sub.bounds) > 136.0) return YES;
            if (hit && [hit isDescendantOfView:sub]) return YES;
            if (DKTreeHasExpandedComposerOrEmoticonPanel(sub, hit, depth + 1)) return YES;
            continue;
        }
        if ([cls containsString:@"AWEIMEmoticonPanelContainerView"] && CGRectGetHeight(sub.bounds) > 60.0) {
            return YES;
        }
        if (depth < 3 && DKTreeHasExpandedComposerOrEmoticonPanel(sub, hit, depth + 1)) {
            return YES;
        }
    }
    return NO;
}

static BOOL DKIsComposerOrKeyboardActiveForSheet(UIWindow *window, UIViewController *sheetVC, UIView *hit) {
    if (gComposerSessionOpen || gActiveEditingTextInput != nil) return YES;
    if ((CACurrentMediaTime() - gLastKeyboardCloseTimestamp) < 0.48) return YES;
    if (DKCommentFloatingEditCardActiveForContainer(DKCommentGlassCurrentInputContainer())) return YES;
    if (DKCommentActiveDetailEditContainer() != nil) return YES;
    UIView *fr = DKFindFirstResponderInView(window);
    if (fr && ([fr conformsToProtocol:@protocol(UITextInput)]
               || [fr isKindOfClass:UITextView.class]
               || [fr isKindOfClass:UITextField.class])) {
        return YES;
    }
    if (sheetVC.isViewLoaded && DKTreeHasExpandedComposerOrEmoticonPanel(sheetVC.view, hit, 0)) {
        return YES;
    }
    return NO;
}

static void DKCheckSheetInstantDismissTap(UIWindow *window, UITouch *touch) {
    if (!gMotionEnabled || !gLiveSheetControllers.count || !window || !touch) return;
    CGPoint pt = [touch locationInView:window];
    UIView *hit = touch.view;
    for (UIViewController *sheetVC in [gLiveSheetControllers.allObjects copy]) {
        if (!sheetVC.isViewLoaded || sheetVC.view.window != window) continue;
        // 键盘 / 评论输入框 / 表情包面板展开或收起期间，点击面板上方空白遮罩仅退出发评框而不关闭评论面板，
        // 严禁误触发整块评论面板的 DKPlayImmediateSheetCloseFold 下沉动画（否则 0.25s 后评论区整块延迟回弹跳动）。
        if (DKIsComposerOrKeyboardActiveForSheet(window, sheetVC, hit)) continue;
        UIView *surface = DKResolveSheetAnimatedSurface(sheetVC);
        if (!DKSheetSurfaceIsOnScreen(surface)) continue;
        CGRect surfInWin = [surface convertRect:surface.bounds toView:window];

        // 1. 点击面板上方遮罩空白区关闭：手指抬起瞬间（t = 0）即刻触发液态折叠，绝不等面板滑完！
        if ([hit isDescendantOfView:sheetVC.view] && pt.y < CGRectGetMinY(surfInWin) - 4.0) {
            DKPlayImmediateSheetCloseFold(sheetVC);
            return;
        }
        // 2. 点击面板右上角「关闭(X)」按钮：t = 0 同步折叠！
        for (UIView *v = hit; v && v != surface; v = v.superview) {
            NSString *al = v.accessibilityLabel ?: @"";
            NSString *ai = v.accessibilityIdentifier ?: @"";
            NSString *cn = NSStringFromClass(v.class);
            BOOL looksClose = ([al containsString:@"关闭"] || [al.lowercaseString containsString:@"close"]
                               || [ai.lowercaseString containsString:@"close"]
                               || [cn.lowercaseString containsString:@"closebutton"]);
            if (!looksClose && [v isKindOfClass:UIControl.class] && CGRectGetWidth(v.bounds) <= 52.0 && CGRectGetHeight(v.bounds) <= 52.0) {
                CGRect btnInSurf = [v convertRect:v.bounds toView:surface];
                if (CGRectGetMinY(btnInSurf) <= 56.0 && CGRectGetMaxX(btnInSurf) >= CGRectGetWidth(surface.bounds) - 64.0) {
                    // 排除评论搜索、全屏放大/展开与排序按钮，避免点击非关闭按钮提前触发收拢动画
                    NSString *alLow = al.lowercaseString;
                    NSString *aiLow = ai.lowercaseString;
                    NSString *cnLow = cn.lowercaseString;
                    BOOL isNonCloseAction = ([al containsString:@"搜索"] || [al containsString:@"全屏"]
                        || [al containsString:@"放大"] || [al containsString:@"展开"]
                        || [al containsString:@"收起"] || [al containsString:@"排序"]
                        || [alLow containsString:@"search"] || [alLow containsString:@"full"]
                        || [alLow containsString:@"expand"] || [alLow containsString:@"zoom"]
                        || [aiLow containsString:@"search"] || [aiLow containsString:@"full"]
                        || [aiLow containsString:@"expand"] || [aiLow containsString:@"zoom"]
                        || [cnLow containsString:@"fullscreen"] || [cnLow containsString:@"expand"]);
                    if (!isNonCloseAction) {
                        looksClose = YES;
                    }
                }
            }
            if (looksClose) {
                DKPlayImmediateSheetCloseFold(sheetVC);
                return;
            }
        }
    }
}

void DKInteractionObserveTouches(UIWindow *window, UIEvent *event) {
    if (!gMotionEnabled || event.type != UIEventTypeTouches || window.windowLevel > UIWindowLevelAlert) return;
    NSSet<UITouch *> *touches = [event touchesForWindow:window];
    if (touches.count != 1) {
        if (gPressTouch.window == window) DKReleasePress(YES);
        if (gDockSlideTouch.window == window) DKFinishDockSlideHover(YES);
        return;
    }
    UITouch *touch = touches.anyObject;
    UITouchPhase phase = touch.phase;
    if (!gPressTouch && !gDockSlideTouch && phase != UITouchPhaseBegan) {
        if (phase == UITouchPhaseEnded && gLiveSheetControllers.count > 0) {
            CGPoint endPt = [touch locationInView:window];
            if (hypot(endPt.x - gTouchBeganWindowPoint.x, endPt.y - gTouchBeganWindowPoint.y) < 14.0) {
                DKCheckSheetInstantDismissTap(window, touch);
            }
        }
        return;
    }
    if (phase == UITouchPhaseBegan) {
        if (gPressTouch) DKReleasePress(YES);
        if (gDockSlideTouch) DKFinishDockSlideHover(YES);
        CGPoint point = [touch locationInView:window];
        gTouchBeganWindowPoint = point;

        UIView *dockContainer = DKResolveDockSlideContainer(touch.view);
        if (dockContainer) {
            gDockSlideTouch = touch;
            gDockSlideContainer = dockContainer;
            DKUpdateDockSlideHover(window, point, YES);
            return;
        }

        UIView *target = DKPressTarget(touch.view, window, point);
        if (!target) return;
        gPressSwitch = [target isKindOfClass:UISwitch.class] || [target isKindOfClass:NSClassFromString(@"DUXSettingSwitch")];
        if (gPressSwitch) {
            target = DKSwitchLens(target, 5);
            if (!target) return;
        }
        gPressDragged = NO;
        gPressInList = [target isKindOfClass:UITableViewCell.class] || [target isKindOfClass:UICollectionViewCell.class];
        gPressTouch = touch;
        gPressedView = target;
        gPressOrigin = point;
        gPressStart = touch.timestamp;
        DKTrackPress(target, window, point, YES);
        return;
    }

    if (touch == gDockSlideTouch) {
        if (touch.phase == UITouchPhaseCancelled || !gDockSlideContainer.window) {
            DKFinishDockSlideHover(YES);
        } else if (touch.phase == UITouchPhaseMoved) {
            DKUpdateDockSlideHover(window, [touch locationInView:window], NO);
        } else if (touch.phase == UITouchPhaseEnded) {
            DKFinishDockSlideHover(NO);
        }
        return;
    }

    if (touch.phase == UITouchPhaseEnded && gLiveSheetControllers.count > 0) {
        CGPoint endPt = [touch locationInView:window];
        if (hypot(endPt.x - gTouchBeganWindowPoint.x, endPt.y - gTouchBeganWindowPoint.y) < 14.0) {
            DKCheckSheetInstantDismissTap(window, touch);
        }
    }

    if (touch == gPressTouch) {
        UIView *view = gPressedView;
        if (touch.phase == UITouchPhaseCancelled || view.window != window) {
            DKReleasePress(YES);
            return;
        }
        for (UIGestureRecognizer *gesture in touch.gestureRecognizers) {
            if ([gesture.view isKindOfClass:UIScrollView.class] && [gesture isKindOfClass:UIPanGestureRecognizer.class]
                && (gesture.state == UIGestureRecognizerStateBegan || gesture.state == UIGestureRecognizerStateChanged)) {
                DKReleasePress(YES);
                return;
            }
        }
        CGPoint pt = [touch locationInView:window];
        CGRect frame = [view convertRect:view.bounds toView:window];
        if (!gPressSwitch && (DKInteractionShouldCancel(frame.size.width, frame.size.height,
                pt.x - gPressOrigin.x, pt.y - gPressOrigin.y, gPressInList)
            || (touch.phase == UITouchPhaseEnded && !CGRectContainsPoint(CGRectInset(frame, -10, -10), pt)))) {
            DKReleasePress(YES);
            return;
        }
        if (touch.phase == UITouchPhaseEnded) DKReleasePress(NO);
        else if (touch.phase == UITouchPhaseMoved) DKTrackPress(view, window, pt, NO);
    }
}

#pragma mark - Comment Panel, Share Sheet, Search Video Detail, Chat Window & Profile Transitions

typedef NS_ENUM(NSInteger, DKMotionPageKind) {
    DKMotionPageKindStandard = 0,
    DKMotionPageKindCommentPanel = 1,
    DKMotionPageKindChatConversation = 2,
    DKMotionPageKindChatListRoot = 3,
    DKMotionPageKindShareSheet = 4,
    DKMotionPageKindSearchVideoDetail = 5,
    DKMotionPageKindSearchPage = 6,
};

static UIView *DKFindChatBottomInputBar(UIView *chatRoot, NSUInteger depth) {
    if (!chatRoot || depth == 0) return nil;
    for (UIView *sub in chatRoot.subviews) {
        if (sub.hidden || sub.alpha < 0.05) continue;
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"IESIMInput"] || [cls containsString:@"ChatInput"]
            || ([sub.nextResponder isKindOfClass:UIViewController.class]
                && [NSStringFromClass(sub.nextResponder.class) containsString:@"InputViewController"])) {
            return sub;
        }
        UIView *found = DKFindChatBottomInputBar(sub, depth - 1);
        if (found) return found;
    }
    return nil;
}

static UIScrollView *DKFindPrimaryScrollView(UIView *root, NSUInteger depth) {
    if (!root || depth == 0) return nil;
    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha < 0.05) continue;
        if ([sub isKindOfClass:UITableView.class] || [sub isKindOfClass:UICollectionView.class]) {
            if (CGRectGetHeight(sub.bounds) > 180.0) return (UIScrollView *)sub;
        }
        UIScrollView *found = DKFindPrimaryScrollView(sub, depth - 1);
        if (found) return found;
    }
    return nil;
}

static UIView *DKFindDetailBottomInputBar(UIView *root, NSUInteger depth) {
    if (!root || depth == 0) return nil;
    Class bgCls = NSClassFromString(@"AWECommentInputBackgroundView");
    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha < 0.05) continue;
        if ((bgCls && [sub isKindOfClass:bgCls]) || [sub isKindOfClass:DKChatGlassView.class]) return sub;
        UIView *found = DKFindDetailBottomInputBar(sub, depth - 1);
        if (found) return found;
    }
    return nil;
}

static UIView *DKFindTopNavigationBar(UIView *root, NSUInteger depth) {
    if (!root || depth == 0) return nil;
    Class navCls = NSClassFromString(@"AWENavigationBar");
    CGFloat rootW = CGRectGetWidth(root.bounds);
    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha < 0.05) continue;
        if ((navCls && [sub isKindOfClass:navCls]) || [sub isKindOfClass:UINavigationBar.class]) {
            return sub;
        }
        if (rootW > 100.0
            && CGRectGetMinY(sub.frame) <= 64.0
            && CGRectGetHeight(sub.bounds) >= 36.0 && CGRectGetHeight(sub.bounds) <= 116.0
            && CGRectGetWidth(sub.bounds) >= rootW * 0.85
            && ![sub isKindOfClass:UIScrollView.class]) {
            NSString *cls = NSStringFromClass(sub.class);
            if ([cls containsString:@"Nav"] || [cls containsString:@"TopBar"] || [cls containsString:@"Header"]) {
                return sub;
            }
        }
        UIView *found = DKFindTopNavigationBar(sub, depth - 1);
        if (found) return found;
    }
    return nil;
}

static void DKCascadeShareSheetItems(UIView *root, NSUInteger depth, int *counter) {
    if (!root || depth == 0 || !counter || *counter >= 10) return;
    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha < 0.05) continue;
        if ([sub isKindOfClass:UICollectionViewCell.class]) {
            int idx = (*counter)++;
            CFTimeInterval delay = 0.015 * (double)idx;
            CATransform3D start = DKMotionTransformXYScale(0.0, 13.0, 0.92, 0.92);
            DKMotionSpringTransform(sub, @"dye.shareItemCascade", start, CATransform3DIdentity,
                                    17.6, 0.86, delay, NO);
            if (*counter >= 10) return;
            continue;
        }
        DKCascadeShareSheetItems(sub, depth - 1, counter);
    }
}

static void DKApplyChatConversationSublayersIfNeeded(UIViewController *controller, UIView *view) {
    if (!gMotionEnabled || !controller || !view) return;
    NSUInteger mask = [objc_getAssociatedObject(controller, &kDKChatAnimatedMaskKey) unsignedIntegerValue];

    if (!(mask & 1u)) {
        UIView *topNav = DKFindTopNavigationBar(view, 4);
        if (topNav && !topNav.hidden && CGRectGetHeight(topNav.bounds) >= 32.0) {
            mask |= 1u;
            CATransform3D liveNav = DKAdditivePresentationTransform(topNav, @"dye.chatTopBarEnter");
            [topNav.layer removeAnimationForKey:@"dye.chatTopBarEnter"];
            CATransform3D navStart = CATransform3DConcat(liveNav,
                DKMotionTransformXYScale(0.0, -5.5, 0.990, 0.990));
            DKMotionSpringTransformWithVelocity(topNav, @"dye.chatTopBarEnter", navStart, CATransform3DIdentity,
                                                19.4, 0.91, 1.8, 0.0, NO);
        }
    }

    if (!(mask & 2u)) {
        UIScrollView *msgList = DKFindPrimaryScrollView(view, 6);
        if (msgList && !msgList.hidden && CGRectGetHeight(msgList.bounds) > 140.0) {
            mask |= 2u;
            CATransform3D liveList = DKAdditivePresentationTransform(msgList, @"dye.chatMessagesEnter");
            [msgList.layer removeAnimationForKey:@"dye.chatMessagesEnter"];
            CATransform3D listStart = CATransform3DConcat(liveList,
                DKMotionTransformXYScale(0.0, 10.5, 0.994, 0.994));
            DKMotionSpringTransformWithVelocity(msgList, @"dye.chatMessagesEnter", listStart, CATransform3DIdentity,
                                                18.6, 0.90, 2.0, 0.006, NO);
        }
    }

    if (!(mask & 4u)) {
        UIView *chatInput = DKFindChatBottomInputBar(view, 6);
        if (chatInput && !chatInput.hidden && CGRectGetHeight(chatInput.bounds) >= 28.0) {
            mask |= 4u;
            CATransform3D liveBar = DKAdditivePresentationTransform(chatInput, DKInputKey);
            [chatInput.layer removeAnimationForKey:DKInputKey];
            CATransform3D barStart = CATransform3DConcat(liveBar,
                DKMotionTransformXYScale(0.0, 13.5, 0.978, 0.958));
            DKMotionSpringTransformWithVelocity(chatInput, DKInputKey, barStart, CATransform3DIdentity,
                                                18.4, 0.89, 2.0, 0.012, NO);
        }
    }

    objc_setAssociatedObject(controller, &kDKChatAnimatedMaskKey, @(mask), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL DKControllerIsActuallyDismissingOrPopping(UIViewController *controller) {
    for (UIViewController *cur = controller; cur; cur = cur.parentViewController) {
        if (cur.isBeingDismissed || cur.isMovingFromParentViewController) return YES;
    }
    if (controller.navigationController.isBeingDismissed) return YES;
    return NO;
}

static void DKMotionPage(UIViewController *controller, BOOL entering, DKMotionPageKind kind) {
    if (!gMotionEnabled || !controller) return;
    BOOL isPanel = (kind == DKMotionPageKindCommentPanel || kind == DKMotionPageKindShareSheet);
    if (isPanel && entering) {
        if (!gLiveSheetControllers) gLiveSheetControllers = [NSHashTable weakObjectsHashTable];
        [gLiveSheetControllers addObject:controller];
    }

    UIView *view = isPanel ? DKResolveSheetAnimatedSurface(controller) : controller.viewIfLoaded;
    if (!view) return;

    id<UIViewControllerTransitionCoordinator> transition =
        controller.transitionCoordinator ?: controller.navigationController.transitionCoordinator;

    // Interactive swipe-back or pull-down gesture: follow finger 1:1 with ZERO post-completion delayed bounce!
    if (transition.initiallyInteractive || transition.isInteractive) {
        return;
    }

    if (!entering) {
        if (isPanel) {
            // Only play close fold if the panel is STILL on-screen right now (t = 0), NEVER after it slid off-screen!
            if (!DKControllerIsActuallyDismissingOrPopping(controller) && !transition) return;
            DKPlayImmediateSheetCloseFold(controller);
            return;
        }
        if (kind == DKMotionPageKindChatListRoot) {
            // 底层会话列表在进入聊天页时不额外叠加缩小边框与横向位移，避免与系统导航栏叠加成卡片翻页感
            return;
        }
        if (kind == DKMotionPageKindChatConversation) {
            if (DKGeminiMessageTransitionInFlight() || DKGeminiMessageTransitionHandlesController(controller)) {
                return;
            }
            if (!DKControllerIsActuallyDismissingOrPopping(controller)) return;
            UIView *topNav = DKFindTopNavigationBar(view, 4);
            if (topNav && !topNav.hidden) {
                CATransform3D liveNav = DKAdditivePresentationTransform(topNav, @"dye.chatTopBarEnter");
                [topNav.layer removeAnimationForKey:@"dye.chatTopBarEnter"];
                CABasicAnimation *navTuck = [CABasicAnimation animationWithKeyPath:@"transform"];
                navTuck.additive = YES;
                navTuck.fromValue = [NSValue valueWithCATransform3D:liveNav];
                navTuck.toValue = [NSValue valueWithCATransform3D:DKMotionTransformXYScale(0.0, -3.5, 1.0, 1.0)];
                navTuck.duration = 0.24;
                navTuck.timingFunction = DKLiquidExitCurve();
                navTuck.fillMode = kCAFillModeForwards;
                navTuck.removedOnCompletion = NO;
                DKMotionConfigureHighFPS(navTuck);
                [topNav.layer addAnimation:navTuck forKey:@"dye.chatTopBarEnter"];
            }
            UIScrollView *msgList = DKFindPrimaryScrollView(view, 6);
            if (msgList && !msgList.hidden) {
                CATransform3D liveList = DKAdditivePresentationTransform(msgList, @"dye.chatMessagesEnter");
                [msgList.layer removeAnimationForKey:@"dye.chatMessagesEnter"];
                CABasicAnimation *listGlide = [CABasicAnimation animationWithKeyPath:@"transform"];
                listGlide.additive = YES;
                listGlide.fromValue = [NSValue valueWithCATransform3D:liveList];
                listGlide.toValue = [NSValue valueWithCATransform3D:DKMotionTransformXYScale(0.0, 6.5, 1.0, 1.0)];
                listGlide.duration = 0.24;
                listGlide.timingFunction = DKLiquidExitCurve();
                listGlide.fillMode = kCAFillModeForwards;
                listGlide.removedOnCompletion = NO;
                DKMotionConfigureHighFPS(listGlide);
                [msgList.layer addAnimation:listGlide forKey:@"dye.chatMessagesEnter"];
            }
            UIView *chatInput = DKFindChatBottomInputBar(view, 6);
            if (chatInput && !chatInput.hidden) {
                CATransform3D liveBar = DKAdditivePresentationTransform(chatInput, DKInputKey);
                [chatInput.layer removeAnimationForKey:DKInputKey];
                CABasicAnimation *barTuck = [CABasicAnimation animationWithKeyPath:@"transform"];
                barTuck.additive = YES;
                barTuck.fromValue = [NSValue valueWithCATransform3D:liveBar];
                barTuck.toValue = [NSValue valueWithCATransform3D:DKMotionTransformXYScale(0.0, 11.5, 0.984, 0.968)];
                barTuck.duration = 0.24;
                barTuck.timingFunction = DKLiquidExitCurve();
                barTuck.fillMode = kCAFillModeForwards;
                barTuck.removedOnCompletion = NO;
                DKMotionConfigureHighFPS(barTuck);
                [chatInput.layer addAnimation:barTuck forKey:DKInputKey];
            }
            return;
        }
        if (kind == DKMotionPageKindSearchVideoDetail) {
            // 搜索视频/图文详情页由抖音原生缩放过渡代理（transition_navigationProxyDelegate）全程驱动，
            // 侧滑手势与左上角返回按钮均不得叠加反向 transform 动画抢占轨迹。
            return;
        }
        return;
    }

    // Deduplicate panel open within same presentation cycle
    if (isPanel) {
        NSNumber *openStamp = objc_getAssociatedObject(controller, &kDKPanelOpenStampKey);
        CFTimeInterval now = CACurrentMediaTime();
        if (openStamp && (now - openStamp.doubleValue) < 0.35) return;
        objc_setAssociatedObject(controller, &kDKPanelOpenStampKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(controller, &kDKPanelCloseFoldStampKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(controller, &kDKCommentInputAnimatedStampKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(controller, &kDKCommentListAnimatedStampKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    [view.layer removeAnimationForKey:DKPageKey];
    [view.layer removeAnimationForKey:DKPageFadeKey];

    // 学习 iOS 18 / iOS 26 场景化原生流体编排（严禁对液态玻璃叠加 opacity<1 闪白，且不为全屏导航叠加横向卡片翻页位移）：
    if (kind == DKMotionPageKindCommentPanel) {
        // 满幅流体上滑展开（scale=1.0 零露边/零文字缩放变形）：主体面板、兄弟输入栏与列表同频弹性落位
        CATransform3D start = DKMotionTransformXYScale(0.0, 88.0, 1.0, 1.0);
        DKMotionSpringTransformWithVelocity(view, DKPageKey, start, CATransform3DIdentity,
                                            17.6, 0.86, 2.4, 0.0, NO);
        UIView *siblingInput = DKResolveCommentSiblingInputContainer(controller, view);
        if (siblingInput && !siblingInput.hidden) {
            [siblingInput.layer removeAnimationForKey:DKPageKey];
            DKMotionSpringTransformWithVelocity(siblingInput, DKPageKey, start, CATransform3DIdentity,
                                                17.6, 0.86, 2.4, 0.0, NO);
            objc_setAssociatedObject(controller, &kDKCommentInputAnimatedStampKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIScrollView *commentList = DKFindPrimaryScrollView(view, 6);
        if (commentList && commentList != view && !commentList.hidden) {
            [commentList.layer removeAnimationForKey:@"dye.commentListCascade"];
            CATransform3D listStart = DKMotionTransformXYScale(0.0, 22.0, 1.0, 1.0);
            DKMotionSpringTransformWithVelocity(commentList, @"dye.commentListCascade", listStart, CATransform3DIdentity,
                                                16.8, 0.89, 1.8, 0.0, NO);
            objc_setAssociatedObject(controller, &kDKCommentListAnimatedStampKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (kind == DKMotionPageKindShareSheet) {
        CATransform3D start = DKMotionTransformXYScale(0.0, 30.0, 0.980, 0.968);
        DKMotionSpringTransformWithVelocity(view, DKPageKey, start, CATransform3DIdentity,
                                            18.2, 0.89, 2.2, 0.0, NO);
        int count = 0;
        DKCascadeShareSheetItems(view, 7, &count);
    } else if (kind == DKMotionPageKindChatConversation) {
        // 由 DKGeminiMessageTransition 接管消息列表 <-> 聊天详情页的 Gemini iOS 120Hz 横向卡片与底层景深联动，不再叠加纵向子层跳动
        if (DKGeminiMessageTransitionInFlight() || DKGeminiMessageTransitionHandlesController(controller)) {
            return;
        }
        objc_setAssociatedObject(controller, &kDKChatOpenStampKey, @(CACurrentMediaTime()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(controller, &kDKChatAnimatedMaskKey, @0u, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKApplyChatConversationSublayersIfNeeded(controller, view);
    } else if (kind == DKMotionPageKindChatListRoot) {
        if (DKGeminiMessageTransitionInFlight() || DKGeminiMessageTransitionHandlesController(controller)) {
            return;
        }
        if (CACurrentMediaTime() - gLastTabAnimTimestamp < 0.28) return;
        if (transition && !transition.initiallyInteractive) {
            UIView *topNav = DKFindTopNavigationBar(view, 4);
            if (topNav && !topNav.hidden) {
                CATransform3D liveNav = DKAdditivePresentationTransform(topNav, @"dye.tabTopNavEnter");
                [topNav.layer removeAnimationForKey:@"dye.tabTopNavEnter"];
                CATransform3D navStart = CATransform3DConcat(liveNav,
                    DKMotionTransformXYScale(0.0, -3.0, 0.996, 0.996));
                DKMotionSpringTransformWithVelocity(topNav, @"dye.tabTopNavEnter", navStart, CATransform3DIdentity,
                                                    19.6, 0.92, 1.5, 0.0, NO);
            }
            UIScrollView *listScroll = DKFindPrimaryScrollView(view, 6);
            UIView *target = listScroll ?: view;
            CATransform3D liveList = DKAdditivePresentationTransform(target, DKPageKey);
            [target.layer removeAnimationForKey:DKPageKey];
            CGFloat s = (target == view) ? 1.0 : 0.994;
            CATransform3D listStart = CATransform3DConcat(liveList,
                DKMotionTransformXYScale(0.0, 6.5, s, s));
            DKMotionSpringTransformWithVelocity(target, DKPageKey, listStart, CATransform3DIdentity,
                                                18.8, 0.91, 1.8, 0.0, NO);
        }
    } else if (kind == DKMotionPageKindSearchVideoDetail) {
        // 搜索视频详情页由抖音原生缩放转场接管进入与返回，不叠加额外 zoomStart 抢占手势起点。
        return;
    } else if (kind == DKMotionPageKindSearchPage) {
        // 进入搜索页：保持外层整页满幅 scale=1.0 不缩边露底，由顶栏搜索框容器与下方榜单主体做柔和错峰纵向流体舒展
        UIView *topBar = nil;
        SEL barContSel = NSSelectorFromString(@"searchBarContainerView");
        if ([controller respondsToSelector:barContSel]) {
            id raw = ((id (*)(id, SEL))objc_msgSend)(controller, barContSel);
            if ([raw isKindOfClass:UIView.class]) topBar = (UIView *)raw;
        }
        if (!topBar) topBar = DKFindTopNavigationBar(view, 4);
        if (topBar && !topBar.hidden) {
            [topBar.layer removeAnimationForKey:@"dye.searchTopEnter"];
            CATransform3D barStart = DKMotionTransformXYScale(0.0, -7.0, 0.986, 0.986);
            DKMotionSpringTransform(topBar, @"dye.searchTopEnter", barStart, CATransform3DIdentity,
                                    18.2, 0.88, 0.0, NO);
        }
        UIView *bodyTarget = DKFindPrimaryScrollView(view, 6);
        if (!bodyTarget) {
            SEL midSel = NSSelectorFromString(@"searchMiddleViewController");
            if ([controller respondsToSelector:midSel]) {
                id midVC = ((id (*)(id, SEL))objc_msgSend)(controller, midSel);
                if ([midVC isKindOfClass:UIViewController.class] && [(UIViewController *)midVC isViewLoaded]) {
                    bodyTarget = [(UIViewController *)midVC view];
                }
            }
        }
        if (bodyTarget && !bodyTarget.hidden && bodyTarget != topBar) {
            [bodyTarget.layer removeAnimationForKey:@"dye.searchBodyEnter"];
            CATransform3D bodyStart = DKMotionTransformXYScale(0.0, 13.0, 0.992, 0.992);
            DKMotionSpringTransform(bodyTarget, @"dye.searchBodyEnter", bodyStart, CATransform3DIdentity,
                                    17.4, 0.87, 0.010, NO);
        }
    } else {
        // 常规二级页面（他人主页、图文详情页等）：保持满幅 scale=1.0 不缩边翻页，以轻柔纵向内容落位衔接系统推入
        UIScrollView *primaryScroll = DKFindPrimaryScrollView(view, 6);
        UIView *target = primaryScroll ?: view;
        CATransform3D pageStart = DKMotionTransformXYScale(0.0, 10.0, 1.0, 1.0);
        DKMotionSpringTransform(target, DKPageKey, pageStart, CATransform3DIdentity,
                                17.6, 0.88, 0.0, NO);
    }
}

#pragma mark - Comment & Chat Input Box Open/Close (t=0 Keyboard-Synchronized GlassInput Morph)

static UIView *DKFindFirstResponderInView(UIView *root) {
    if (!root) return nil;
    if (root.isFirstResponder) return root;
    for (UIView *sub in root.subviews) {
        UIView *found = DKFindFirstResponderInView(sub);
        if (found) return found;
    }
    return nil;
}

static UIView *DKResolveEditingComposerSurface(UIView *field) {
    if (!field) return nil;
    UIView *floatingCard = nil;
    UIView *keyboardLayout = nil;
    UIView *middleContainer = nil;
    UIView *inputContainer = nil;
    UIView *chatGrow = nil;

    for (UIView *v = field; v && ![v isKindOfClass:UIWindow.class]; v = v.superview) {
        NSString *cls = NSStringFromClass(v.class);
        if ([cls isEqualToString:@"DKCommentFloatingEditCardView"]) {
            floatingCard = v;
            break;
        }
        if (!keyboardLayout && [cls containsString:@"InputViewKeyboardLayoutView"]) {
            keyboardLayout = v;
        }
        if (!middleContainer && [cls containsString:@"CommentInputViewMiddleContainer"]) {
            middleContainer = v;
        }
        if (!inputContainer && [cls containsString:@"CommentInputContainerView"]) {
            inputContainer = v;
            for (UIView *sub in v.subviews) {
                if ([NSStringFromClass(sub.class) isEqualToString:@"DKCommentFloatingEditCardView"] && !sub.hidden) {
                    floatingCard = sub;
                    break;
                }
            }
            break;
        }
        if (!chatGrow && ([cls containsString:@"IESIMGrowingTextView"] || [cls containsString:@"IESIMInput"])) {
            chatGrow = v;
        }
    }

    if (floatingCard && !floatingCard.hidden) return floatingCard;
    if (middleContainer && !middleContainer.hidden && CGRectGetHeight(middleContainer.bounds) <= 280.0) {
        for (UIView *sub in middleContainer.subviews) {
            if ([NSStringFromClass(sub.class) isEqualToString:@"DKCommentFloatingEditCardView"] && !sub.hidden) {
                return sub;
            }
        }
        return middleContainer;
    }
    if (keyboardLayout && !keyboardLayout.hidden && CGRectGetHeight(keyboardLayout.bounds) <= 280.0) {
        return keyboardLayout;
    }
    UIView *glassField = DKCommentGlassCurrentField();
    if (glassField && !glassField.hidden && (!inputContainer || [glassField isDescendantOfView:inputContainer])) {
        return glassField;
    }
    if (chatGrow) {
        return (chatGrow.superview && CGRectGetHeight(chatGrow.superview.bounds) <= 180.0)
            ? chatGrow.superview : chatGrow;
    }
    if (inputContainer) {
        return (field.superview && CGRectGetHeight(field.superview.bounds) <= 220.0) ? field.superview : nil;
    }
    return nil;
}

static void DKAnimateComposerSurfaceOpen(UIView *surface) {
    if (!surface || surface.hidden || !surface.window) return;
    CATransform3D livePose = DKAdditivePresentationTransform(surface, DKInputKey);
    [surface.layer removeAnimationForKey:DKInputKey];
    [surface.layer removeAnimationForKey:@"dye.interaction.inputFade"];
    // 与 iOS 系统键盘同步舒展托举：近临界丝滑弹性无过冲颤动，且绝不叠加 opacity 避免液态玻璃离屏闪白
    CATransform3D openStart = CATransform3DConcat(livePose, DKMotionTransformXYScale(0.0, 18.0, 0.962, 0.924));
    DKMotionSpringTransform(surface, DKInputKey, openStart, CATransform3DIdentity,
                            17.4, 0.86, 0.0, NO);
}

static void DKAnimateComposerCloseAtZeroLatency(UIView *field) {
    BOOL hadOpenSession = gComposerSessionOpen;
    gComposerSessionOpen = NO;
    gComposerOpenSurface = nil;
    if (!gMotionEnabled) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - gLastKeyboardCloseTimestamp < 0.14) return;
    gLastKeyboardCloseTimestamp = now;

    UIView *floatingSurface = DKResolveEditingComposerSurface(field);
    UIView *restingField = DKCommentGlassCurrentField();
    if (!restingField) {
        UIWindow *win = field.window ?: DKActiveForegroundKeyWindow();
        if (win) restingField = DKFindDetailBottomInputBar(win, 8);
    }

    // 1. 评论悬浮编辑卡（DKCommentFloatingEditCardView）：完全交由 DKCommentBottomBar 在 t=0 同步继承系统键盘曲线平滑收敛回底部常驻胶囊，
    // 不再对常驻胶囊叠加多关键帧反向弹跳，彻底消除退出发评框时的奇怪抖动。
    if (floatingSurface && [NSStringFromClass(floatingSurface.class) isEqualToString:@"DKCommentFloatingEditCardView"]) {
        [floatingSurface.layer removeAnimationForKey:DKInputKey];
        if (restingField) {
            [restingField.layer removeAnimationForKey:DKInputKey];
        }
        return;
    }

    // 2. 私聊输入栏及非卡片式输入框随键盘下滑收起：仅在确有打开会话时赋予顺应下滑方向的临界阻尼（zeta=0.94 无过冲）轻柔落位，绝不向上反跳 -10pt
    if (!hadOpenSession && !floatingSurface) return;
    UIView *targetBar = (floatingSurface && !floatingSurface.hidden && floatingSurface.window)
        ? floatingSurface : restingField;
    if (targetBar && !targetBar.hidden && targetBar.window) {
        CATransform3D liveBarPose = DKAdditivePresentationTransform(targetBar, DKInputKey);
        [targetBar.layer removeAnimationForKey:DKInputKey];
        CATransform3D closeStart = CATransform3DConcat(liveBarPose, DKMotionTransformXYScale(0.0, 3.5, 0.994, 0.990));
        DKMotionSpringTransform(targetBar, DKInputKey, closeStart, CATransform3DIdentity,
                                19.5, 0.94, 0.0, NO);
    }
}

static void DKHandleKeyboardWillShow(__unused NSNotification *note) {
    if (!gMotionEnabled) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - gLastKeyboardOpenTimestamp < 0.10) return;

    UIWindow *win = DKActiveForegroundKeyWindow();
    UIView *field = gActiveEditingTextInput ?: DKFindFirstResponderInView(win);
    UIView *surface = DKResolveEditingComposerSurface(field);
    if (gComposerSessionOpen && gComposerOpenSurface && (!surface || surface == gComposerOpenSurface)) {
        return;
    }
    if (surface && !surface.hidden && surface.window) {
        gLastKeyboardOpenTimestamp = now;
        gComposerSessionOpen = YES;
        gComposerOpenSurface = surface;
        DKAnimateComposerSurfaceOpen(surface);
        return;
    }
    // 若宿主在同帧 UIKeyboardWillShow 后续观察者中才创建 DKCommentFloatingEditCardView，在当前帧主循环末尾（<1ms）补抓一次
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        if (!gMotionEnabled || (CACurrentMediaTime() - gLastKeyboardOpenTimestamp) < 0.10) return;
        UIView *lateField = gActiveEditingTextInput ?: DKFindFirstResponderInView(DKActiveForegroundKeyWindow());
        UIView *lateSurface = DKResolveEditingComposerSurface(lateField);
        if (gComposerSessionOpen && gComposerOpenSurface == lateSurface) return;
        if (lateSurface && !lateSurface.hidden && lateSurface.window) {
            gLastKeyboardOpenTimestamp = CACurrentMediaTime();
            gComposerSessionOpen = YES;
            gComposerOpenSurface = lateSurface;
            DKAnimateComposerSurfaceOpen(lateSurface);
        }
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

static void DKHandleKeyboardWillHide(__unused NSNotification *note) {
    if (!gMotionEnabled) return;
    UIView *field = gActiveEditingTextInput ?: DKFindFirstResponderInView(DKActiveForegroundKeyWindow());
    DKAnimateComposerCloseAtZeroLatency(field);
}

static void DKMotionEditing(NSNotification *note, BOOL editing) {
    if (![note.object isKindOfClass:UIView.class]) return;
    UIView *field = (UIView *)note.object;
    if (editing) {
        gActiveEditingTextInput = field;
        if (!gMotionEnabled) return;
        CFTimeInterval now = CACurrentMediaTime();
        if (now - gLastKeyboardOpenTimestamp < 0.10) return;
        UIView *surface = DKResolveEditingComposerSurface(field);
        if (gComposerSessionOpen && gComposerOpenSurface == surface) return;
        if (surface && !surface.hidden && surface.window) {
            gLastKeyboardOpenTimestamp = now;
            gComposerSessionOpen = YES;
            gComposerOpenSurface = surface;
            DKAnimateComposerSurfaceOpen(surface);
        }
    } else {
        // 关闭动画已在 UIKeyboardWillHideNotification 的 t = 0 时刻同步执行（其间已将 gComposerSessionOpen 置 NO）；
        // 严禁用 0.35s 时间差判据，否则系统键盘 0.38s~0.45s 收完后触发 TextDidEndEditing 会延迟二次弹跳！
        // 仅当外接物理键盘未触发 KeyboardWillHide（gComposerSessionOpen 仍为 YES）时在此同帧兜底一次。
        if (gMotionEnabled && gComposerSessionOpen) {
            DKAnimateComposerCloseAtZeroLatency(field);
        } else {
            gComposerSessionOpen = NO;
            gComposerOpenSurface = nil;
        }
        if (gActiveEditingTextInput == field) gActiveEditingTextInput = nil;
    }
}

#pragma mark - ViewController & TabBar Hooks

static void DKSyncLateCommentSubviewsOpen(UIViewController *controller) {
    if (!gMotionEnabled || !controller || !controller.isViewLoaded) return;
    if (objc_getAssociatedObject(controller, &kDKPanelCloseFoldStampKey)) return;
    NSNumber *openStamp = objc_getAssociatedObject(controller, &kDKPanelOpenStampKey);
    if (!openStamp) return;
    CFTimeInterval elapsed = CACurrentMediaTime() - openStamp.doubleValue;
    if (elapsed < 0.0 || elapsed > 0.045) return;

    UIView *surface = DKResolveSheetAnimatedSurface(controller);
    if (!surface || surface == controller.view) return;
    CGFloat progressLeft = MAX(0.25, 1.0 - elapsed / 0.12);
    if (![surface.layer animationForKey:DKPageKey]) {
        CATransform3D start = DKMotionTransformXYScale(0.0, 88.0 * progressLeft, 1.0, 1.0);
        DKMotionSpringTransformWithVelocity(surface, DKPageKey, start, CATransform3DIdentity,
                                            17.6, 0.86, 2.4, 0.0, NO);
    }
    if (!objc_getAssociatedObject(controller, &kDKCommentInputAnimatedStampKey)) {
        UIView *siblingInput = DKResolveCommentSiblingInputContainer(controller, surface);
        if (siblingInput && !siblingInput.hidden) {
            objc_setAssociatedObject(controller, &kDKCommentInputAnimatedStampKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            CATransform3D start = DKMotionTransformXYScale(0.0, 88.0 * progressLeft, 1.0, 1.0);
            DKMotionSpringTransformWithVelocity(siblingInput, DKPageKey, start, CATransform3DIdentity,
                                                17.6, 0.86, 2.4, 0.0, NO);
        }
    }
    if (!objc_getAssociatedObject(controller, &kDKCommentListAnimatedStampKey)) {
        UIScrollView *commentList = DKFindPrimaryScrollView(surface, 6);
        if (commentList && commentList != surface && !commentList.hidden) {
            objc_setAssociatedObject(controller, &kDKCommentListAnimatedStampKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            CATransform3D listStart = DKMotionTransformXYScale(0.0, 22.0 * progressLeft, 1.0, 1.0);
            DKMotionSpringTransformWithVelocity(commentList, @"dye.commentListCascade", listStart, CATransform3DIdentity,
                                                16.8, 0.89, 1.8, 0.0, NO);
        }
    }
}

%hook AWECommentContainerViewController
- (void)viewWillAppear:(BOOL)animated { DKClearHeldSurfaceAnimations(self); %orig; DKMotionPage(self, YES, DKMotionPageKindCommentPanel); }
- (void)viewDidLayoutSubviews { %orig; DKSyncLateCommentSubviewsOpen(self); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, DKMotionPageKindCommentPanel); }
- (void)viewDidDisappear:(BOOL)animated { %orig; DKClearHeldSurfaceAnimations(self); }
%end

%hook AWECommentFullScreenContainerViewController
- (void)viewWillAppear:(BOOL)animated { DKClearHeldSurfaceAnimations(self); %orig; DKMotionPage(self, YES, DKMotionPageKindCommentPanel); }
- (void)viewDidLayoutSubviews { %orig; DKSyncLateCommentSubviewsOpen(self); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, DKMotionPageKindCommentPanel); }
- (void)viewDidDisappear:(BOOL)animated { %orig; DKClearHeldSurfaceAnimations(self); }
%end

@interface AWEFullPageFeedContainerViewController : UIViewController @end
%group DKMotionNoteDetailPageHooks
%hook AWEFullPageFeedContainerViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (self.isMovingToParentViewController || self.isBeingPresented) {
        if (self.navigationController.transitionCoordinator == nil) {
            DKMotionPage(self, YES, DKMotionPageKindStandard);
        }
    }
}
- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    if ((self.isMovingFromParentViewController || self.isBeingDismissed)
        && self.navigationController.transitionCoordinator == nil) {
        DKMotionPage(self, NO, DKMotionPageKindStandard);
    }
}
%end
%end

@interface AWEUserDetailViewControllerV2 : UIViewController @end
@interface AWEUserHomeViewControllerV2 : UIViewController @end
@interface AWEIMMessageTabRootViewController : UIViewController @end

%hook AWEUserDetailViewControllerV2
- (void)viewWillAppear:(BOOL)animated { %orig; DKMotionPage(self, YES, DKMotionPageKindStandard); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, DKMotionPageKindStandard); }
%end

%hook AWEUserHomeViewControllerV2
- (void)viewWillAppear:(BOOL)animated { %orig; DKMotionPage(self, YES, DKMotionPageKindChatListRoot); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, DKMotionPageKindChatListRoot); }
%end

%hook AWEIMMessageTabRootViewController
- (void)viewWillAppear:(BOOL)animated { %orig; DKMotionPage(self, YES, DKMotionPageKindChatListRoot); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, DKMotionPageKindChatListRoot); }
%end

%hook AWEIMMessageBaseViewController
- (void)viewWillAppear:(BOOL)animated {
    if (self.isViewLoaded) {
        UIView *topNav = DKFindTopNavigationBar(self.view, 4);
        UIScrollView *msgList = DKFindPrimaryScrollView(self.view, 6);
        UIView *chatInput = DKFindChatBottomInputBar(self.view, 6);
        [topNav.layer removeAnimationForKey:@"dye.chatTopBarEnter"];
        [msgList.layer removeAnimationForKey:@"dye.chatMessagesEnter"];
        [chatInput.layer removeAnimationForKey:DKInputKey];
    }
    %orig;
    DKMotionPage(self, YES, DKMotionPageKindChatConversation);
}
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, DKMotionPageKindChatConversation); }
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    if (self.isViewLoaded) {
        UIView *topNav = DKFindTopNavigationBar(self.view, 4);
        UIScrollView *msgList = DKFindPrimaryScrollView(self.view, 6);
        UIView *chatInput = DKFindChatBottomInputBar(self.view, 6);
        [topNav.layer removeAnimationForKey:@"dye.chatTopBarEnter"];
        [msgList.layer removeAnimationForKey:@"dye.chatMessagesEnter"];
        [chatInput.layer removeAnimationForKey:DKInputKey];
    }
}
- (void)viewDidLayoutSubviews {
    %orig;
    if (!gMotionEnabled || !self.isViewLoaded) return;
    if (DKGeminiMessageTransitionInFlight() || DKGeminiMessageTransitionHandlesController(self)) return;
    NSNumber *openStamp = objc_getAssociatedObject(self, &kDKChatOpenStampKey);
    if (!openStamp || (CACurrentMediaTime() - openStamp.doubleValue) > 0.036) return;
    NSUInteger mask = [objc_getAssociatedObject(self, &kDKChatAnimatedMaskKey) unsignedIntegerValue];
    if ((mask & 7u) != 7u) {
        DKApplyChatConversationSublayersIfNeeded(self, self.view);
    }
}
%end

// 分享视频面板与长按评论/更多操作弹层（t = 0 液态玻璃展开与即时收拢 + 图标阶梯涌现）
%group DKMotionSharePanelHooks
%hook AWESharePanelContainerViewController
- (void)viewWillAppear:(BOOL)animated { DKClearHeldSurfaceAnimations(self); %orig; DKMotionPage(self, YES, DKMotionPageKindShareSheet); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, DKMotionPageKindShareSheet); }
- (void)viewDidDisappear:(BOOL)animated { %orig; DKClearHeldSurfaceAnimations(self); }
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (!gMotionEnabled || !self.isViewLoaded) return;
    NSNumber *cascaded = objc_getAssociatedObject(self, &kDKShareCascadeStampKey);
    CFTimeInterval now = CACurrentMediaTime();
    if (cascaded && (now - cascaded.doubleValue) < 0.6) return;
    objc_setAssociatedObject(self, &kDKShareCascadeStampKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    int count = 0;
    DKCascadeShareSheetItems(self.view, 7, &count);
}
%end

%hook DUXContentSheet
- (void)viewWillAppear:(BOOL)animated { DKClearHeldSurfaceAnimations(self); %orig; DKMotionPage(self, YES, DKMotionPageKindShareSheet); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, DKMotionPageKindShareSheet); }
- (void)viewDidDisappear:(BOOL)animated { %orig; DKClearHeldSurfaceAnimations(self); }
%end
%end

@interface DKSearchPageMotionTarget : UIViewController @end
%group DKMotionSearchPageHooks
%hook DKSearchPageMotionTarget
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (vc.isMovingToParentViewController || vc.isBeingPresented) {
        DKMotionPage(vc, YES, DKMotionPageKindSearchPage);
    }
}
- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (vc.isMovingFromParentViewController || vc.isBeingDismissed) {
        DKMotionPage(vc, NO, DKMotionPageKindSearchPage);
    }
}
%end
%end

%group DKMotionTabBarSwitchHooks
%hook AWENormalModeTabBarController
- (void)setSelectedIndex:(NSUInteger)selectedIndex {
    NSUInteger prevIndex = self.selectedIndex;
    %orig;
    if (!gMotionEnabled || !self.isViewLoaded || !self.view.window) return;
    NSUInteger curIndex = self.selectedIndex;
    if (curIndex == prevIndex || curIndex == NSNotFound || prevIndex == NSNotFound) return;
    NSInteger dir = (curIndex > prevIndex) ? 1 : -1;
    if (CACurrentMediaTime() - gPendingTabTimestamp < 0.28 && gPendingTabDirection != 0) {
        dir = gPendingTabDirection;
        gPendingTabTimestamp = 0.0;
    }
    UIViewController *selVC = self.selectedViewController;
    UIView *dest = selVC.viewIfLoaded;
    if (dest && dest.window && !dest.hidden) {
        DKPlayTabSwitchOnView(dest, dir);
    } else if (selVC) {
        CFTimeInterval scheduledAt = CACurrentMediaTime();
        __weak UIViewController *weakSel = selVC;
        CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
            UIViewController *strongSel = weakSel;
            UIView *lateView = strongSel.viewIfLoaded;
            if (gMotionEnabled && lateView && lateView.window && !lateView.hidden
                && (CACurrentMediaTime() - scheduledAt) < 0.05) {
                DKPlayTabSwitchOnView(lateView, dir);
            }
        });
        CFRunLoopWakeUp(CFRunLoopGetMain());
    }
}
- (void)setSelectedViewController:(UIViewController *)selectedViewController {
    UIViewController *prevVC = self.selectedViewController;
    NSUInteger prevIndex = prevVC ? [self.viewControllers indexOfObjectIdenticalTo:prevVC] : NSNotFound;
    %orig;
    if (!gMotionEnabled || !self.isViewLoaded || !self.view.window) return;
    UIViewController *curVC = self.selectedViewController;
    if (!curVC || curVC == prevVC) return;
    NSUInteger curIndex = [self.viewControllers indexOfObjectIdenticalTo:curVC];
    NSInteger dir = (curIndex != NSNotFound && prevIndex != NSNotFound && curIndex < prevIndex) ? -1 : 1;
    if (CACurrentMediaTime() - gPendingTabTimestamp < 0.28 && gPendingTabDirection != 0) {
        dir = gPendingTabDirection;
        gPendingTabTimestamp = 0.0;
    }
    UIView *dest = curVC.viewIfLoaded;
    if (dest && dest.window && !dest.hidden) {
        DKPlayTabSwitchOnView(dest, dir);
    } else {
        CFTimeInterval scheduledAt = CACurrentMediaTime();
        __weak UIViewController *weakCur = curVC;
        CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
            UIViewController *strongCur = weakCur;
            UIView *lateView = strongCur.viewIfLoaded;
            if (gMotionEnabled && lateView && lateView.window && !lateView.hidden
                && (CACurrentMediaTime() - scheduledAt) < 0.05) {
                DKPlayTabSwitchOnView(lateView, dir);
            }
        });
        CFRunLoopWakeUp(CFRunLoopGetMain());
    }
}
%end
%end

#pragma mark - Comment Sub-Reply Staggered Unfold Hook (图四 展开回复)

static char kDKReplyCellAnimatedStampKey;

static BOOL DKCommentCellIsSubReply(UIView *cell) {
    for (UIView *l1 in cell.subviews) {
        for (UIView *sub in l1.subviews) {
            if ([sub.accessibilityIdentifier isEqualToString:@"CommentNewCellAvatarView"]) {
                return CGRectGetMinX(sub.frame) >= 40.0 || (CGRectGetWidth(sub.frame) > 1.0 && CGRectGetWidth(sub.frame) <= 26.0);
            }
        }
    }
    return NO;
}

static void DKMaybeAnimateUnfoldedReplyCell(UICollectionViewCell *cell) {
    if (!gMotionEnabled || !cell || !cell.window) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now > gReplyUnfoldDeadline || !gReplyUnfoldCollection) return;
    if (DKEnclosingCollectionView(cell) != gReplyUnfoldCollection) return;
    if ([gReplyPreExistingCells containsObject:cell]) return;
    if (!DKCommentCellIsSubReply(cell)) return;

    NSNumber *lastStamp = objc_getAssociatedObject(cell, &kDKReplyCellAnimatedStampKey);
    if (lastStamp && fabs(lastStamp.doubleValue - gReplyUnfoldDeadline) < 1e-4) return;
    objc_setAssociatedObject(cell, &kDKReplyCellAnimatedStampKey, @(gReplyUnfoldDeadline), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [gReplyPreExistingCells addObject:cell];

    CFTimeInterval delay = DKInteractionReplyUnfoldDelay(gReplyUnfoldCount++);
    UIView *target = cell.contentView ?: cell;
    CATransform3D start = DKMotionTransformXYScale(0.0, -14.0, 0.968, 0.956);
    DKMotionSpringTransform(target, DKReplyUnfoldKey, start, CATransform3DIdentity,
                            16.0, 0.77, delay, NO);
    DKMotionFadeIn(target, @"dye.interaction.replyFade", 0.28, 0.24, delay);
}

@interface DKCommentReplyCellTarget : UICollectionViewCell @end
%group DKMotionCommentReplyCellHooks
%hook DKCommentReplyCellTarget
- (void)layoutSubviews {
    %orig;
    DKMaybeAnimateUnfoldedReplyCell((UICollectionViewCell *)self);
}
- (void)didMoveToWindow {
    %orig;
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    if (cell.window) DKMaybeAnimateUnfoldedReplyCell(cell);
}
%end
%end

%hook AWEInnerPushCommonView
- (void)didMoveToWindow {
    %orig;
    if (self.window && gMotionEnabled) {
        CATransform3D start = DKMotionTransformXYScale(0.0, -22.0, 0.93, 0.93);
        DKMotionSpringTransform(self, DKPageKey, start, CATransform3DIdentity, 17.2, 0.84, 0.0, NO);
    }
}
%end

// Follow the existing table offset at 120Hz with O(1) cached media layer lookup,
// velocity-adaptive fast-flick attenuation, and zero-jump slot/presentation continuity.
static __weak UITableView *gMovingTable;
static __weak UITableViewCell *gPageCells[2];
static NSTimeInterval gFeedSwitchDuration = -1.0;
static __weak CALayer *gPageLayers[2];
static CGFloat gPageScale[2];
static CGFloat gPageScaleVel[2];
static CGFloat gLastFeedScrollTop = 0.0;
static CFTimeInterval gLastFeedScrollTime = 0.0;
static CFTimeInterval gLastFeedStepDt = 1.0 / 120.0;
static CGFloat gSmoothedFeedSpeed = 0.0;
static CGFloat gSmoothedVelAtten = 0.48;

static void DKMotionSetPageScale(NSUInteger slot, CALayer *layer, CGFloat targetScale, BOOL smoothReset) {
    // Resolve the near-rest tolerance before dropping ownership of the layer.
    // Otherwise a non-identity scale is left behind and blocks the next swipe.
    if (fabs(targetScale - 1.0) < 0.00015) targetScale = 1.0;
    CALayer *previous = gPageLayers[slot];
    if (previous && CATransform3DEqualToTransform(previous.sublayerTransform,
            CATransform3DMakeScale(gPageScale[slot], gPageScale[slot], 1.0))) {
        if (previous == layer && fabs(targetScale - gPageScale[slot]) < 0.00003 && targetScale != 1.0) return;
        if (previous != layer || targetScale == 1.0) {
            CGFloat priorScale = gPageScale[slot];
            CGFloat priorVel = gPageScaleVel[slot];
            CATransform3D fromSublayer = CATransform3DMakeScale(priorScale, priorScale, 1.0);
            previous.sublayerTransform = CATransform3DIdentity;
            gPageScaleVel[slot] = 0.0;
            if (smoothReset && gMotionEnabled && fabs(priorScale - 1.0) > 0.002) {
                CASpringAnimation *ease = [CASpringAnimation animationWithKeyPath:@"sublayerTransform"];
                ease.fromValue = [NSValue valueWithCATransform3D:fromSublayer];
                ease.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
                ease.mass = 1.0;
                ease.stiffness = 19.2 * 19.2;
                ease.damping = 2.0 * 19.2 * 0.92;
                CGFloat distToRest = 1.0 - priorScale;
                if (fabs(distToRest) > 0.0015 && isfinite(priorVel)) {
                    CGFloat seededV = priorVel / distToRest;
                    ease.initialVelocity = MAX(-6.0, MIN(8.0, seededV));
                }
                CFTimeInterval settle = ease.settlingDuration;
                ease.duration = (settle > 0.08 && settle < 0.60)
                    ? settle
                    : DKInteractionSpringSettleDuration(19.2, 0.92);
                DKMotionConfigureHighFPS(ease);
                [previous addAnimation:ease forKey:@"dye.feedScaleEase"];
            }
        }
    } else {
        previous = nil;
    }
    if (!layer || targetScale == 1.0) {
        gPageLayers[slot] = nil;
        gPageScaleVel[slot] = 0.0;
        return;
    }
    if (layer != previous) {
        gPageLayers[slot] = nil;
        if (!CATransform3DIsIdentity(layer.sublayerTransform)) return;
        [layer removeAnimationForKey:@"dye.feedScaleEase"];
        gPageScaleVel[slot] = 0.0;
        gPageLayers[slot] = layer;
    } else {
        CGFloat dt = MIN(0.05, MAX(0.0015, gLastFeedStepDt));
        CGFloat velocity = (targetScale - gPageScale[slot]) / dt;
        gPageScaleVel[slot] = gPageScaleVel[slot] * 0.45 + velocity * 0.55;
    }
    layer.sublayerTransform = CATransform3DMakeScale(targetScale, targetScale, 1.0);
    gPageScale[slot] = targetScale;
}

static void DKMotionFinishFeed(BOOL smooth) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKMotionSetPageScale(0, nil, 1.0, smooth);
    DKMotionSetPageScale(1, nil, 1.0, smooth);
    [CATransaction commit];
    gMovingTable = nil;
    gPageCells[0] = gPageCells[1] = nil;
    gFeedSwitchDuration = -1.0;
    gLastFeedScrollTime = 0.0;
    gLastFeedStepDt = 1.0 / 120.0;
    gSmoothedFeedSpeed = 0.0;
    gSmoothedVelAtten = 0.48;
    gPageScaleVel[0] = gPageScaleVel[1] = 0.0;
}

void DKInteractionFinishFeedMotionForTable(UITableView *table) {
    if (!table || table != gMovingTable) return;
    DKMotionFinishFeed(NO);
}

static CALayer *DKSearchMediaLayerRecursive(UIView *node, Class mergeCls, Class richCls, Class storyCls, NSUInteger depth) {
    if (!node || depth > 5 || node.isHidden || node.alpha <= 0.01) return nil;
    if (richCls && [node.nextResponder isKindOfClass:richCls]) return node.layer;
    if (mergeCls && [node.nextResponder isKindOfClass:mergeCls]) return node.layer;
    if (storyCls && [node isKindOfClass:storyCls]) return node.layer;
    for (UIView *sub in node.subviews) {
        CALayer *found = DKSearchMediaLayerRecursive(sub, mergeCls, richCls, storyCls, depth + 1);
        if (found) return found;
    }
    return nil;
}

// O(1) cached media layer lookup per cell (supports RichContentNewListViewController nesting and skips hidden/alpha=0 layers).
static CALayer *DKMotionMediaLayer(UITableViewCell *cell) {
    if (!cell) return nil;
    DKWeakLayerRefBox *box = objc_getAssociatedObject(cell, &kDKCachedMediaLayerBoxKey);
    CALayer *cached = box.layer;
    if (cached && cached.superlayer && !cached.isHidden && cached.opacity > 0.01f) return cached;
    NSUInteger subCount = cell.contentView.subviews.count;
    CFTimeInterval now = 0.0;
    if (box) {
        if (box.searched && !cached && box.subviewCountStamp == subCount) {
            if (subCount == 0) return nil;
            now = CACurrentMediaTime();
            if (now - box.lastMissTime < 0.15) return nil;
        }
    }

    Class mergeCls = %c(AWEDPlayerViewController_Merge);
    Class richCls = %c(RichContentContainerViewController);
    Class storyCls = %c(AWEStoryContainerCollectionView);
    CALayer *resolved = DKSearchMediaLayerRecursive(cell.contentView, mergeCls, richCls, storyCls, 0);
    if (!box) {
        box = [DKWeakLayerRefBox new];
        objc_setAssociatedObject(cell, &kDKCachedMediaLayerBoxKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    box.layer = resolved;
    box.searched = YES;
    box.subviewCountStamp = subCount;
    box.lastMissTime = resolved ? 0.0 : (now > 0.0 ? now : CACurrentMediaTime());
    return resolved;
}

static void DKMotionUpdatePages(UITableView *table, NSTimeInterval duration, double progress) {
    CGFloat height = CGRectGetHeight(table.bounds);
    if (height < 200) {
        if (table == gMovingTable) DKMotionFinishFeed(NO);
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    CGFloat top = table.contentOffset.y + table.adjustedContentInset.top;
    if (table != gMovingTable) {
        if (gMovingTable) DKMotionFinishFeed(NO);
        gMovingTable = table;
        if (duration < 0.0 && DKCustomVideoSwitchSpeedEnabled() && DKVideoSwitchPagingController(table, table.delegate)) {
            gFeedSwitchDuration = DKCustomVideoSwitchConfiguredDuration();
        } else {
            gFeedSwitchDuration = duration;
        }
        gLastFeedScrollTop = top;
        gLastFeedScrollTime = now;
        gLastFeedStepDt = 1.0 / 120.0;
        gSmoothedFeedSpeed = 0.0;
        gSmoothedVelAtten = 0.48;
    } else if (gLastFeedScrollTime > 0.0) {
        CFTimeInterval dt = now - gLastFeedScrollTime;
        if (dt >= 0.001 && dt < 0.25) {
            gLastFeedStepDt = dt;
            if (dt >= 0.002 && gFeedSwitchDuration < 0.0) {
                CGFloat instSpeed = fabs(top - gLastFeedScrollTop) / (CGFloat)dt;
                CGFloat alpha = (CGFloat)(1.0 - exp(-dt / 0.026));
                gSmoothedFeedSpeed += (instSpeed - gSmoothedFeedSpeed) * alpha;
            }
        }
        gLastFeedScrollTop = top;
        gLastFeedScrollTime = now;
    }
    if (duration >= 0.0) gFeedSwitchDuration = duration;
    CGFloat velAtten = 1.0;
    if (gFeedSwitchDuration < 0.0) {
        CGFloat speedRatio = gSmoothedFeedSpeed / 1150.0;
        CGFloat rawVelAtten = 0.48 / (1.0 + speedRatio * speedRatio);
        CGFloat alpha = 1.0 - exp(-MIN(0.05, MAX(0.0015, gLastFeedStepDt)) / 0.032);
        gSmoothedVelAtten += (rawVelAtten - gSmoothedVelAtten) * alpha;
        velAtten = gSmoothedVelAtten;
    }

    // The same two full-height cells normally cover the whole glide.
    // Resolve visibleCells only when crossing a row or replacing a cell.
    UITableViewCell *cells[2] = { gPageCells[0], gPageCells[1] };
    if (cells[0].superview != table || cells[1].superview != table
        || cells[0].hidden || cells[1].hidden
        || top < CGRectGetMinY(cells[0].frame) || top >= CGRectGetMaxY(cells[0].frame)
        || top >= CGRectGetMinY(cells[1].frame) || top + height > CGRectGetMaxY(cells[1].frame)
        || fabs(CGRectGetHeight(cells[0].frame) - height) > 1.5
        || fabs(CGRectGetHeight(cells[1].frame) - height) > 1.5) {
        cells[0] = cells[1] = nil;
        for (UITableViewCell *cell in table.visibleCells) {
            CGRect frame = cell.frame;
            if (cell.hidden || fabs(CGRectGetHeight(frame) - height) > 1.5
                || CGRectGetMaxY(frame) <= top || CGRectGetMinY(frame) >= top + height) continue;
            cells[CGRectGetMinY(frame) > top ? 1 : 0] = cell;
        }
        gPageCells[0] = cells[0];
        gPageCells[1] = cells[1];
    }
    CALayer *layers[2] = {};
    CGFloat scales[2] = {1.0, 1.0};
    for (NSUInteger slot = 0; slot < 2; slot++) {
        UITableViewCell *cell = cells[slot];
        if (!cell) continue;
        CGFloat delta = CGRectGetMinY(cell.frame) - top;
        if (gFeedSwitchDuration >= 0.0) {
            // Without drag effects the glide starts at identity, even on a half-page release.
            CGFloat distance = gMotionEnabled ? delta : progress * height;
            scales[slot] = DKVideoSwitchTransitionMediaScale(distance, height, gFeedSwitchDuration);
        } else {
            scales[slot] = 1.0 - (1.0 - DKFeedInteractionScale(delta, height)) * velAtten;
        }
        if (scales[slot] != 1.0) layers[slot] = DKMotionMediaLayer(cell);
    }
    // 跨页交接（delta 过零导致 slot 0 与 slot 1 互换）时无损平移槽位状态，绝不硬重置为 Identity 造成单帧跳变！
    // 原生切页曲线 DKFeedInteractionScale 在端点处本身已满足 C1 零值与零斜率，统一 1:1 实时锁相追踪，
    // 彻底消除指数低通滞后在落页瞬间触发额外 CASpringAnimation（dye.feedScaleEase）引起的二次微顿感！
    if (gPageLayers[0] && gPageLayers[0] == layers[1] && gPageLayers[1] == layers[0]) {
        CALayer *tmpL = gPageLayers[0]; gPageLayers[0] = gPageLayers[1]; gPageLayers[1] = tmpL;
        CGFloat tmpS = gPageScale[0]; gPageScale[0] = gPageScale[1]; gPageScale[1] = tmpS;
        CGFloat tmpV = gPageScaleVel[0]; gPageScaleVel[0] = gPageScaleVel[1]; gPageScaleVel[1] = tmpV;
    } else if (gPageLayers[0] && gPageLayers[0] == layers[1]) {
        if (gPageLayers[1]) DKMotionSetPageScale(1, nil, 1.0, NO);
        gPageLayers[1] = gPageLayers[0];
        gPageScale[1] = gPageScale[0];
        gPageScaleVel[1] = gPageScaleVel[0];
        gPageLayers[0] = nil;
        gPageScaleVel[0] = 0.0;
    } else if (gPageLayers[1] && gPageLayers[1] == layers[0]) {
        if (gPageLayers[0]) DKMotionSetPageScale(0, nil, 1.0, NO);
        gPageLayers[0] = gPageLayers[1];
        gPageScale[0] = gPageScale[1];
        gPageScaleVel[0] = gPageScaleVel[1];
        gPageLayers[1] = nil;
        gPageScaleVel[1] = 0.0;
    }
    DKMotionSetPageScale(0, layers[0], scales[0], NO);
    DKMotionSetPageScale(1, layers[1], scales[1], NO);
}

void DKInteractionApplyVideoSwitchMotion(UITableView *table, NSTimeInterval duration, double progress) {
    if (gReduceMotion) return;
    DKMotionUpdatePages(table, duration, progress);
}

static void DKMotionScroll(UITableView *table) {
    // The driver updates the depth once, after all synchronous offset callbacks.
    if (DKVideoSwitchSpeedIsAnimatingTable(table)) return;
    if (!table.window || (!table.dragging && !table.decelerating)) {
        if (table == gMovingTable) DKMotionFinishFeed(gFeedSwitchDuration < 0.0);
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKMotionUpdatePages(table, -1.0, 0.0);
    [CATransaction commit];
}

%hook AWEFeedTableViewController
- (void)scrollViewDidScroll:(UIScrollView *)scroll {
    %orig;
    if (gMotionEnabled && scroll == self.tableView) DKMotionScroll(self.tableView);
}
- (void)scrollViewDidEndDragging:(UIScrollView *)scroll willDecelerate:(BOOL)coast {
    %orig;
    if (!coast && scroll == gMovingTable && !DKVideoSwitchSpeedIsAnimatingTable(scroll)) {
        DKMotionFinishFeed(!DKCustomVideoSwitchSpeedEnabled());
    }
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scroll {
    %orig;
    if (scroll == gMovingTable && !DKVideoSwitchSpeedIsAnimatingTable(scroll)) {
        DKMotionFinishFeed(!DKCustomVideoSwitchSpeedEnabled());
    }
}
%end

// 搜索页点击视频进入作品详情页（AWEAwemeDetailTableViewController）零延迟展开与退出过渡 + 上下切视频缩放
%hook AWEAwemeDetailTableViewController
- (void)viewWillAppear:(BOOL)animated {
    DKClearHeldSurfaceAnimations(self);
    %orig;
    if ((self.isMovingToParentViewController || self.isBeingPresented)
        && self.navigationController.transitionCoordinator == nil) {
        DKMotionPage(self, YES, DKMotionPageKindSearchVideoDetail);
    }
}
- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    if ((self.isMovingFromParentViewController || self.isBeingDismissed)
        && self.navigationController.transitionCoordinator == nil) {
        DKMotionPage(self, NO, DKMotionPageKindSearchVideoDetail);
    }
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    DKClearHeldSurfaceAnimations(self);
}
- (void)scrollViewDidScroll:(UIScrollView *)scroll {
    %orig;
    if (gMotionEnabled && scroll == self.tableView) DKMotionScroll(self.tableView);
}
- (void)scrollViewDidEndDragging:(UIScrollView *)scroll willDecelerate:(BOOL)coast {
    %orig;
    if (!coast && scroll == gMovingTable && !DKVideoSwitchSpeedIsAnimatingTable(scroll)) {
        DKMotionFinishFeed(!DKCustomVideoSwitchSpeedEnabled());
    }
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scroll {
    %orig;
    if (scroll == gMovingTable && !DKVideoSwitchSpeedIsAnimatingTable(scroll)) {
        DKMotionFinishFeed(!DKCustomVideoSwitchSpeedEnabled());
    }
}
%end

%hook AWEFeedDataSafeTableView
- (void)didMoveToWindow {
    %orig;
    if (self == gMovingTable && !self.window) DKMotionFinishFeed(NO);
}
%end

static void DKMotionRefresh(void) {
    gReduceMotion = UIAccessibilityIsReduceMotionEnabled();
    gMotionEnabled = DKPrefBool(DKKeyInteractionAnimations) && !gReduceMotion;
    if (!gMotionEnabled) {
        if (gPressTouch || gPressedView) DKReleasePress(YES);
        if (gDockSlideTouch) DKFinishDockSlideHover(YES);
        if (gMovingTable) DKMotionFinishFeed(NO);
    }
}

%ctor {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ DKKeyInteractionAnimations: @YES }];
    DKSettingsRegister(DKKeyInteractionAnimations, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyInteractionAnimations, @"交互动画",
            @"参考 Liquid Glass 弹性流体动效：为按钮按压与跟手拉伸、评论区开合与输入框浮起收拢、分享面板、搜索视频进入详情、消息进入退出聊天窗口、底栏点击与横向滑动切换页面提供零延迟 120Hz 丝滑过渡动画。系统开启「减弱动态效果」时自动暂停。");
        return DKSettingsOnChange(item, ^{
            DKMotionRefresh();
            if (!gMotionEnabled) return;
            for (AWESettingsTableViewCell *cell in DKSettingsPageTableView(DKSettingsCurrentPage()).visibleCells) {
                if (![cell respondsToSelector:@selector(itemModel)] ||
                    ![cell.itemModel.identifier isEqualToString:DKKeyInteractionAnimations]) continue;
                DKPulseSwitchLens(cell.contentView);
                DKPressPulse(cell.contentView, CATransform3DIdentity);
                break;
            }
        });
    });
    DKMotionRefresh();
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil
                         queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) { DKMotionRefresh(); }];
    [center addObserverForName:UIApplicationWillResignActiveNotification object:nil
                         queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
        if (gPressTouch || gPressedView) DKReleasePress(YES);
        if (gDockSlideTouch) DKFinishDockSlideHover(YES);
        if (gMovingTable) DKMotionFinishFeed(NO);
    }];
    // 键盘升降 t = 0 零延迟同步驱动评论区与聊天输入框开合动画
    [center addObserverForName:UIKeyboardWillShowNotification object:nil
                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { DKHandleKeyboardWillShow(note); }];
    [center addObserverForName:UIKeyboardWillHideNotification object:nil
                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { DKHandleKeyboardWillHide(note); }];
    [center addObserverForName:UITextViewTextDidBeginEditingNotification object:nil
                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { DKMotionEditing(note, YES); }];
    [center addObserverForName:UITextViewTextDidEndEditingNotification object:nil
                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { DKMotionEditing(note, NO); }];
    [center addObserverForName:UITextFieldTextDidBeginEditingNotification object:nil
                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { DKMotionEditing(note, YES); }];
    [center addObserverForName:UITextFieldTextDidEndEditingNotification object:nil
                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { DKMotionEditing(note, NO); }];
    %init;
    if (NSClassFromString(@"AWESharePanelContainerViewController") || NSClassFromString(@"DUXContentSheet")) {
        %init(DKMotionSharePanelHooks);
    }
    if (NSClassFromString(@"AWEFullPageFeedContainerViewController")) {
        %init(DKMotionNoteDetailPageHooks);
    }
    Class searchCls = NSClassFromString(@"AWEGeneralSearchViewController")
        ?: NSClassFromString(@"AWESearchViewController");
    if (searchCls) {
        %init(DKMotionSearchPageHooks, DKSearchPageMotionTarget = searchCls);
    }
    if (NSClassFromString(@"AWENormalModeTabBarController")) {
        %init(DKMotionTabBarSwitchHooks);
    }
    Class commentCellCls = NSClassFromString(@"AWECommentPanelListSwiftImpl.CommentNewCell");
    if (commentCellCls) {
        %init(DKMotionCommentReplyCellHooks, DKCommentReplyCellTarget = commentCellCls);
    }
}
