//
//  DKInstagramTopBar.xm
//  DYKiller / Dye
//
//  Instagram Reels 风格首页顶栏实现：
//   - 无框居中频道排版（去除玻璃胶囊、圆钮、选中块与底部下划线，当前频道清晰加粗纯白，未选频道半透明）；
//   - 左上角简洁「+」矢量按钮（从底栏移入发抖音入口，轻点原生触发发抖音拍摄/发布）；
//   - 隐藏右上角搜索入口（可单独关闭）；
//   - 120Hz 弹簧驱动的 Instagram 顶栏显隐（上滑切下一个视频自动隐藏、下滑回上一个视频与左右横拉/微横拉显示）。
//

#import "DKInstagramStyle.h"
#import "DKDockMotion.h"
#import "DKFeedHorizontalWake.h"
#import "DKGlassTabBar.h"
#import "DKInteractionAppearance.h"
#import "DKInteractionIcons.h"
#import "DKKeys.h"
#import "DKRefreshRateCoordinator.h"
#import "DKSmartCleanChrome.h"
#import "DKTabBarRemoval.h"
#import "DKTopBarEntrance.h"
#import "DKTopBarGlass.h"
#import "DKTopBarMotionController.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import "DouyinHeaders.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/runtime.h>

static NSString *const kDKInsTopAlphaOwner = @"ins.topbar";

static const CGFloat kDKInsTopSlotWidth = 56.0;
static const CGFloat kDKInsTopSlotEdgePadding = 16.0;
static const CGFloat kDKInsTopPlusButtonSize = 44.0;
static const CGFloat kDKInsTopPlusCenterX = 28.0;
static const CGFloat kDKInsTopPlusGlassCenterX = 34.0;
static const CGFloat kDKInsChannelSelectedFontSize = 18.5;
static const CGFloat kDKInsChannelNormalFontSize = 18.0;

static char kDKInsTopSlotOrigKey;
static char kDKInsTopLabelOrigKey;
static char kDKInsTopSyncingKey;
static char kDKInsTopPlusButtonKey;
static char kDKInsTopLineHiddenKey;

static NSHashTable<AWEFeedTopBarContainer *> *gInsContainers;
static __weak AWEFeedTopBarContainer *gInsActiveContainer = nil;
static BOOL gInsRefreshDragging = NO;

// 顶栏上滑隐藏 / 下滑与横拉显示 120Hz 弹簧状态
static BOOL gInsTopHidden = NO;
static BOOL gInsTopFollowing = NO;
static double gInsHideProgress = 0.0;
static double gInsHideTarget = 0.0;
static double gInsHideVelocity = 0.0;
static double gInsLastFrameTime = 0.0;
static DKInsTopBarPose gInsLastPose = { 1.0, 0.0, 1.0, 1 };
static CADisplayLink *gInsDisplayLink = nil;
static id gInsDisplayTarget = nil;

#pragma mark - 偏好判定

DKFeedStyleMode DKFeedStyleCurrentMode(void) {
    return DKPrefInteger(DKKeyFeedStyleMode) == DKFeedStyleModeInstagram
        ? DKFeedStyleModeInstagram : DKFeedStyleModeNative;
}

BOOL DKInstagramStyleEnabled(void) {
    return DKFeedStyleCurrentMode() == DKFeedStyleModeInstagram;
}

BOOL DKInstagramTopBarLayoutActive(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsTopBarLayout);
}

BOOL DKInstagramMovesPublishToTopLeft(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsTopLeftPublish);
}

BOOL DKInstagramHidesTopSearch(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsHideTopSearch);
}

BOOL DKInstagramTopBarAutoHideActive(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsTopBarAutoHide);
}

BOOL DKInstagramRightIconsActive(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsRightIcons);
}

BOOL DKInstagramCleansRightAvatarMusic(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsRightCleanAvatarMusic);
}

#pragma mark - 左上角「+」发抖音按钮

@interface DKInsTopPlusButton : UIButton
@property (nonatomic, assign) BOOL lightTheme;
@end

@implementation DKInsTopPlusButton {
    CAShapeLayer *_plusLayer;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.accessibilityLabel = @"发布";
        self.accessibilityTraits = UIAccessibilityTraitButton;

        _plusLayer = [CAShapeLayer layer];
        _plusLayer.fillColor = UIColor.clearColor.CGColor;
        _plusLayer.lineWidth = 2.05;
        _plusLayer.lineCap = kCALineCapRound;
        _plusLayer.lineJoin = kCALineJoinRound;
        _plusLayer.shadowColor = UIColor.blackColor.CGColor;
        _plusLayer.shadowOffset = CGSizeMake(0.0, 1.0);
        _plusLayer.shadowRadius = 2.5;
        [self.layer addSublayer:_plusLayer];

        [self addTarget:self action:@selector(handleTouchDown)
       forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [self addTarget:self action:@selector(handleTouchCancel)
       forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        [self addTarget:self action:@selector(handleTouchUpInside)
       forControlEvents:UIControlEventTouchUpInside];

        [self updateAppearance];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    CGFloat cx = CGRectGetMidX(b);
    CGFloat cy = CGRectGetMidY(b);
    // 19.6pt 对称加号，精确匹配 Instagram Reels 左上角「+」的视觉尺寸与笔划比例。
    CGFloat halfArm = 9.8;
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, cx, cy - halfArm);
    CGPathAddLineToPoint(path, NULL, cx, cy + halfArm);
    CGPathMoveToPoint(path, NULL, cx - halfArm, cy);
    CGPathAddLineToPoint(path, NULL, cx + halfArm, cy);
    _plusLayer.frame = b;
    _plusLayer.path = path;
    CGPathRelease(path);
}

- (void)setLightTheme:(BOOL)lightTheme {
    if (_lightTheme == lightTheme) return;
    _lightTheme = lightTheme;
    [self updateAppearance];
}

- (void)updateAppearance {
    UIColor *ink = _lightTheme
        ? [UIColor colorWithRed:22.0 / 255.0 green:24.0 / 255.0 blue:35.0 / 255.0 alpha:1.0]
        : UIColor.whiteColor;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _plusLayer.strokeColor = ink.CGColor;
    _plusLayer.shadowOpacity = _lightTheme ? 0.0f : 0.36f;
    [CATransaction commit];
}

- (void)setPressedVisual:(BOOL)pressed {
    CGFloat scale = pressed ? 0.84 : 1.0;
    float opacity = pressed ? 0.72f : 1.0f;
    if (UIAccessibilityIsReduceMotionEnabled()) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _plusLayer.transform = CATransform3DIdentity;
        _plusLayer.opacity = opacity;
        [CATransaction commit];
        return;
    }
    CATransform3D targetT = CATransform3DMakeScale(scale, scale, 1.0);
    CASpringAnimation *scaleAnim = [CASpringAnimation animationWithKeyPath:@"transform"];
    scaleAnim.fromValue = [NSValue valueWithCATransform3D:_plusLayer.presentationLayer
                           ? _plusLayer.presentationLayer.transform : _plusLayer.transform];
    scaleAnim.toValue = [NSValue valueWithCATransform3D:targetT];
    scaleAnim.mass = 1.0;
    scaleAnim.stiffness = pressed ? 460.0 : 340.0;
    scaleAnim.damping = pressed ? 34.0 : 24.0;
    scaleAnim.duration = scaleAnim.settlingDuration;
    if (@available(iOS 15.0, *)) {
        scaleAnim.preferredFrameRateRange = CAFrameRateRangeMake(80.0f, 120.0f, 120.0f);
    }

    CABasicAnimation *opAnim = [CABasicAnimation animationWithKeyPath:@"opacity"];
    opAnim.fromValue = @(_plusLayer.presentationLayer ? _plusLayer.presentationLayer.opacity : _plusLayer.opacity);
    opAnim.toValue = @(opacity);
    opAnim.duration = pressed ? 0.08 : 0.18;
    if (@available(iOS 15.0, *)) {
        opAnim.preferredFrameRateRange = CAFrameRateRangeMake(80.0f, 120.0f, 120.0f);
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _plusLayer.transform = targetT;
    _plusLayer.opacity = opacity;
    [CATransaction commit];

    [_plusLayer addAnimation:scaleAnim forKey:@"dk.insPlusScale"];
    [_plusLayer addAnimation:opAnim forKey:@"dk.insPlusOpacity"];
}

- (void)handleTouchDown {
    [self setPressedVisual:YES];
}

- (void)handleTouchCancel {
    [self setPressedVisual:NO];
}

- (void)handleTouchUpInside {
    [self setPressedVisual:NO];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    DKTabBarTriggerPublishAction();
}

@end

#pragma mark - 槽位对称与频道文字排版

@interface DKInsLabelSnapshot : NSObject
@property (nonatomic, strong) UIFont *font;
@property (nonatomic, strong) UIColor *textColor;
@property (nonatomic, assign) BOOL adjustsFontSizeToFitWidth;
@property (nonatomic, assign) CGFloat minimumScaleFactor;
@property (nonatomic, assign) float shadowOpacity;
@property (nonatomic, assign) CGFloat shadowRadius;
@property (nonatomic, assign) CGSize shadowOffset;
@property (nonatomic, strong) UIColor *shadowColor;
@end

@implementation DKInsLabelSnapshot
@end

static AWEHPTopBarCTAItemView *DKInsLeftSlot(AWEFeedTopBarContainer *container) {
    UIView *v = container.leftContentView;
    return [v isKindOfClass:%c(AWEHPTopBarCTAItemView)] ? (AWEHPTopBarCTAItemView *)v : nil;
}

static AWEHPTopBarCTAItemView *DKInsRightSlot(AWEFeedTopBarContainer *container) {
    UIView *v = container.discoverEntranceContentView;
    return [v isKindOfClass:%c(AWEHPTopBarCTAItemView)] ? (AWEHPTopBarCTAItemView *)v : nil;
}

static void DKInsSetSlotConfigValues(AWEHPTopTabCTAItemLayoutConfig *config, const CGFloat values[4]) {
    config.leftMargin = values[0];
    config.leftPadding = values[1];
    config.rightPadding = values[2];
    config.rightMargin = values[3];
}

static void DKInsApplySymmetricSlot(AWEHPTopBarCTAItemView *item, BOOL isLeft) {
    AWEHPTopTabCTAItemLayoutConfig *config = item.config;
    if (!config) return;
    if (!objc_getAssociatedObject(config, &kDKInsTopSlotOrigKey)) {
        NSArray *orig = @[ @(config.leftMargin), @(config.leftPadding), @(config.rightPadding), @(config.rightMargin) ];
        objc_setAssociatedObject(config, &kDKInsTopSlotOrigKey, orig, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGFloat iconW = CGRectGetWidth(item.customView.bounds);
    if (!isfinite(iconW) || iconW <= 0.0 || iconW > 40.0) iconW = 24.0;
    CGFloat filler = fmax(0.0, kDKInsTopSlotWidth - kDKInsTopSlotEdgePadding - iconW);
    const CGFloat leftValues[4] = { 0.0, kDKInsTopSlotEdgePadding, 0.0, filler };
    const CGFloat rightValues[4] = { 0.0, filler, kDKInsTopSlotEdgePadding, 0.0 };
    const CGFloat *values = isLeft ? leftValues : rightValues;
    if (fabs(config.leftMargin - values[0]) < 0.01 && fabs(config.leftPadding - values[1]) < 0.01
        && fabs(config.rightPadding - values[2]) < 0.01 && fabs(config.rightMargin - values[3]) < 0.01) {
        return;
    }
    DKInsSetSlotConfigValues(config, values);
    [item updateConfig:config];
}

static void DKInsRestoreSlot(AWEHPTopBarCTAItemView *item) {
    AWEHPTopTabCTAItemLayoutConfig *config = item.config;
    NSArray<NSNumber *> *orig = config ? objc_getAssociatedObject(config, &kDKInsTopSlotOrigKey) : nil;
    if (!orig) return;
    const CGFloat values[4] = { orig[0].doubleValue, orig[1].doubleValue, orig[2].doubleValue, orig[3].doubleValue };
    DKInsSetSlotConfigValues(config, values);
    objc_setAssociatedObject(config, &kDKInsTopSlotOrigKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [item updateConfig:config];
}

static void DKInsStyleChannelLabels(AWEFeedMultiTabSegmentedControl *control, BOOL enable) {
    if (!control) return;
    NSArray<UIView *> *items = control.itemViews;
    NSInteger selectedIdx = (NSInteger)control.selectedIndex;
    BOOL light = control.isLightTheme;

    UIFont *selectedFont = [UIFont systemFontOfSize:kDKInsChannelSelectedFontSize weight:UIFontWeightBold];
    UIFont *normalFont = [UIFont systemFontOfSize:kDKInsChannelNormalFontSize weight:UIFontWeightSemibold];
    UIColor *selectedColor = light
        ? [UIColor colorWithRed:22.0 / 255.0 green:24.0 / 255.0 blue:35.0 / 255.0 alpha:1.0]
        : UIColor.whiteColor;
    UIColor *normalColor = light
        ? [UIColor colorWithRed:22.0 / 255.0 green:24.0 / 255.0 blue:35.0 / 255.0 alpha:0.50]
        : [UIColor colorWithWhite:1.0 alpha:0.60];

    [items enumerateObjectsUsingBlock:^(UIView *item, NSUInteger idx, __unused BOOL *stop) {
        BOOL selected = ((NSInteger)idx == selectedIdx);
        NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:item];
        while (stack.count > 0) {
            UIView *v = stack.lastObject;
            [stack removeLastObject];
            if ([v isKindOfClass:UILabel.class]) {
                UILabel *label = (UILabel *)v;
                // 跳过红点徽标或极小辅助角标文字。
                if (label.font.pointSize < 12.0 || [NSStringFromClass(label.superview.class) containsString:@"Badge"]) {
                    continue;
                }
                DKInsLabelSnapshot *snap = objc_getAssociatedObject(label, &kDKInsTopLabelOrigKey);
                if (enable) {
                    if (!snap) {
                        snap = [DKInsLabelSnapshot new];
                        snap.font = label.font;
                        snap.textColor = label.textColor;
                        snap.adjustsFontSizeToFitWidth = label.adjustsFontSizeToFitWidth;
                        snap.minimumScaleFactor = label.minimumScaleFactor;
                        snap.shadowOpacity = label.layer.shadowOpacity;
                        snap.shadowRadius = label.layer.shadowRadius;
                        snap.shadowOffset = label.layer.shadowOffset;
                        snap.shadowColor = label.layer.shadowColor
                            ? [UIColor colorWithCGColor:label.layer.shadowColor] : nil;
                        objc_setAssociatedObject(label, &kDKInsTopLabelOrigKey, snap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    UIFont *targetFont = selected ? selectedFont : normalFont;
                    UIColor *targetColor = selected ? selectedColor : normalColor;
                    if (![label.font isEqual:targetFont]) label.font = targetFont;
                    if (![label.textColor isEqual:targetColor]) label.textColor = targetColor;
                    if (!label.adjustsFontSizeToFitWidth) label.adjustsFontSizeToFitWidth = YES;
                    if (fabs(label.minimumScaleFactor - 0.82) > 0.01) label.minimumScaleFactor = 0.82;
                    float targetShadow = light ? 0.0f : (selected ? 0.36f : 0.22f);
                    if (fabsf(label.layer.shadowOpacity - targetShadow) > 0.005f) {
                        label.layer.shadowColor = UIColor.blackColor.CGColor;
                        label.layer.shadowOffset = CGSizeMake(0.0, 1.0);
                        label.layer.shadowRadius = 2.5;
                        label.layer.shadowOpacity = targetShadow;
                    }
                } else if (snap) {
                    label.font = snap.font;
                    label.textColor = snap.textColor;
                    label.adjustsFontSizeToFitWidth = snap.adjustsFontSizeToFitWidth;
                    label.minimumScaleFactor = snap.minimumScaleFactor;
                    label.layer.shadowOpacity = snap.shadowOpacity;
                    label.layer.shadowRadius = snap.shadowRadius;
                    label.layer.shadowOffset = snap.shadowOffset;
                    label.layer.shadowColor = snap.shadowColor.CGColor;
                    objc_setAssociatedObject(label, &kDKInsTopLabelOrigKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
            } else {
                for (UIView *sub in v.subviews) [stack addObject:sub];
            }
        }
    }];
}

#pragma mark - 120Hz 显隐姿态提交

static DKInsTopPlusButton *DKInsPlusButtonForContainer(AWEFeedTopBarContainer *container) {
    return container ? objc_getAssociatedObject(container, &kDKInsTopPlusButtonKey) : nil;
}

static void DKInsApplyPoseToContainer(AWEFeedTopBarContainer *container, double progress, BOOL clearOnly) {
    if (!container) return;
    DKInsTopPlusButton *plus = DKInsPlusButtonForContainer(container);
    UIView *control = container.segmentControlView;
    UIView *left = container.leftContentView;
    UIView *right = container.discoverEntranceContentView;

    if (clearOnly || !DKInstagramTopBarAutoHideActive()) {
        gInsLastPose.alpha = 1.0;
        gInsLastPose.translationY = 0.0;
        gInsLastPose.scale = 1.0;
        gInsLastPose.interactive = 1;
        UIView *targets[4] = { plus, control, left, right };
        for (int i = 0; i < 4; i++) {
            UIView *v = targets[i];
            if (!v) continue;
            DKAdjustPresentationAlphaForOwner(v, kDKInsTopAlphaOwner, 1.0);
            DKAdjustTransform(v, CGAffineTransformIdentity);
            DKSmartCleanSetPassthroughForOwner(v, kDKInsTopAlphaOwner, NO);
        }
        if (plus) plus.userInteractionEnabled = YES;
        return;
    }

    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    DKInsTopBarPose pose = DKInsTopBarComputePose(progress, reduceMotion ? 1 : 0);
    gInsLastPose = pose;

    CGAffineTransform xform = (fabs(pose.translationY) < 1e-3 && fabs(pose.scale - 1.0) < 1e-4)
        ? CGAffineTransformIdentity
        : CGAffineTransformScale(CGAffineTransformMakeTranslation(0.0, (CGFloat)pose.translationY),
                                 (CGFloat)pose.scale, (CGFloat)pose.scale);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        UIView *targets[4] = { plus, control, left, right };
        for (int i = 0; i < 4; i++) {
            UIView *v = targets[i];
            if (!v) continue;
            DKAdjustPresentationAlphaForOwner(v, kDKInsTopAlphaOwner, (CGFloat)pose.alpha);
            DKAdjustTransform(v, xform);
            DKSmartCleanSetPassthroughForOwner(v, kDKInsTopAlphaOwner, pose.interactive == 0);
        }
        if (plus) plus.userInteractionEnabled = (pose.interactive != 0);
    }];
    [CATransaction commit];
}

static void DKInsPauseDisplayLink(void) {
    BOOL wasRunning = gInsDisplayLink && !gInsDisplayLink.paused;
    if (wasRunning) gInsDisplayLink.paused = YES;
    gInsLastFrameTime = 0.0;
    if (wasRunning) DKRefreshRateResetUIAnimationClock();
}

@interface DKInsTopBarDisplayTarget : NSObject
- (void)step:(CADisplayLink *)link;
@end

@implementation DKInsTopBarDisplayTarget
- (void)step:(CADisplayLink *)link {
    AWEFeedTopBarContainer *container = gInsActiveContainer;
    if (link != gInsDisplayLink || !container.window || !DKInstagramTopBarAutoHideActive()) {
        DKInsPauseDisplayLink();
        return;
    }
    DKRefreshRateRecordUIAnimationTimestamp(link.timestamp,
        DKRefreshRateHardwareMaxFPS(container.window.windowScene.screen));
    double dt = DKDockFrameDelta(&gInsLastFrameTime, link.timestamp, link.targetTimestamp);

    double goal = gInsTopFollowing ? gInsHideTarget : (gInsTopHidden ? 1.0 : 0.0);
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    if (reduceMotion) {
        gInsHideProgress = goal;
        gInsHideVelocity = 0.0;
        DKInsApplyPoseToContainer(container, gInsHideProgress, NO);
        if (!gInsTopFollowing) DKInsPauseDisplayLink();
        return;
    }

    DKFeedSpringConfig cfg;
    cfg.omega0 = gInsTopFollowing ? 24.0 : 13.8;
    cfg.zeta = gInsTopFollowing ? 0.98 : 0.94;
    double next = DKFeedSpringStepConfigured(gInsHideProgress, goal, &gInsHideVelocity, dt, cfg);
    gInsHideProgress = fmax(0.0, fmin(1.0, next));
    DKInsApplyPoseToContainer(container, gInsHideProgress, NO);

    BOOL settled = fabs(gInsHideProgress - goal) <= 0.0005 && fabs(gInsHideVelocity) <= 0.008;
    if (settled && !gInsTopFollowing) {
        gInsHideProgress = goal;
        gInsHideVelocity = 0.0;
        DKInsApplyPoseToContainer(container, gInsHideProgress, NO);
        DKInsPauseDisplayLink();
    }
}
@end

static void DKInsStartDisplayLink(void) {
    AWEFeedTopBarContainer *container = gInsActiveContainer;
    if (!container.window || !DKInstagramTopBarAutoHideActive()) return;
    if (!gInsDisplayLink) {
        if (!gInsDisplayTarget) gInsDisplayTarget = [DKInsTopBarDisplayTarget new];
        gInsDisplayLink = [CADisplayLink displayLinkWithTarget:gInsDisplayTarget selector:@selector(step:)];
        gInsDisplayLink.paused = YES;
        DKRefreshRateConfigureDisplayLink(gInsDisplayLink, DKRefreshRateClientTopBar,
                                          container.window.windowScene.screen);
        [gInsDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    if (gInsDisplayLink.paused) {
        gInsLastFrameTime = 0.0;
        gInsDisplayLink.paused = NO;
    }
}

#pragma mark - 对外显隐与手势接口

static BOOL DKInsContainerVisiblyMountedInWindow(AWEFeedTopBarContainer *container, UIWindow *window) {
    if (!container || !container.window || (window && container.window != window) || gInsRefreshDragging) return NO;
    if (CGRectGetWidth(container.bounds) <= 1.0 || CGRectGetHeight(container.bounds) <= 1.0) return NO;
    for (UIView *v = container; v; v = v.superview) {
        if (v.isHidden || v.alpha <= 0.01) return NO;
    }
    return YES;
}

BOOL DKInstagramTopBarFeedReadyInWindow(UIWindow *window) {
    if (!DKInstagramTopBarAutoHideActive() || !window) return NO;
    return DKInsContainerVisiblyMountedInWindow(gInsActiveContainer, window);
}

BOOL DKInstagramTopBarIsHidden(void) {
    return gInsTopHidden;
}

BOOL DKInstagramTopBarCanHorizontalReveal(void) {
    if (!DKInstagramTopBarAutoHideActive()) return NO;
    if (!DKInsContainerVisiblyMountedInWindow(gInsActiveContainer, nil)) return NO;
    return gInsTopHidden || gInsHideProgress > 0.05;
}

CGFloat DKInstagramTopBarCurrentHideProgress(void) {
    return (CGFloat)fmax(0.0, fmin(1.0, gInsHideProgress));
}

UIView *DKInstagramTopBarContainerCurrent(void) {
    return gInsActiveContainer;
}

void DKInstagramTopBarBeginDrag(void) {
    if (!DKInstagramTopBarAutoHideActive() || !gInsActiveContainer.window) return;
    gInsTopFollowing = YES;
    gInsHideTarget = gInsHideProgress;
    DKInsStartDisplayLink();
}

void DKInstagramTopBarUpdateDragProgress(CGFloat hideProgress) {
    if (!gInsTopFollowing || !DKInstagramTopBarAutoHideActive()) return;
    gInsHideTarget = fmax(0.0, fmin(1.0, (double)hideProgress));
    DKInsStartDisplayLink();
}

void DKInstagramTopBarEndDrag(BOOL hidden, CGFloat velocityY, BOOL cancelReturn) {
    if (!gInsTopFollowing) return;
    gInsTopFollowing = NO;
    if (!cancelReturn && isfinite(velocityY) && fabs(velocityY) > 120.0) {
        // 速度向下（+）表示展开（progress → 0，负速度）；速度向上（-）表示隐藏（progress → 1，正速度）。
        double mapped = fmax(-3.6, fmin(3.6, -velocityY / 380.0));
        if ((hidden && mapped > gInsHideVelocity) || (!hidden && mapped < gInsHideVelocity)) {
            gInsHideVelocity = mapped;
        }
    }
    DKInstagramTopBarSetHidden(hidden, YES);
}

void DKInstagramTopBarSetHidden(BOOL hidden, BOOL animated) {
    if (!DKInstagramTopBarAutoHideActive()) {
        gInsTopHidden = NO;
        gInsTopFollowing = NO;
        gInsHideProgress = 0.0;
        gInsHideTarget = 0.0;
        gInsHideVelocity = 0.0;
        DKInsPauseDisplayLink();
        DKInsApplyPoseToContainer(gInsActiveContainer, 0.0, YES);
        return;
    }
    gInsTopHidden = hidden;
    gInsTopFollowing = NO;
    gInsHideTarget = hidden ? 1.0 : 0.0;
    AWEFeedTopBarContainer *container = gInsActiveContainer;
    if (!animated || !container.window || UIAccessibilityIsReduceMotionEnabled()) {
        DKInsPauseDisplayLink();
        gInsHideProgress = gInsHideTarget;
        gInsHideVelocity = 0.0;
        DKInsApplyPoseToContainer(container, gInsHideProgress, NO);
        return;
    }
    if (fabs(gInsHideProgress - gInsHideTarget) <= 0.0005 && fabs(gInsHideVelocity) <= 0.008) {
        DKInsPauseDisplayLink();
        gInsHideProgress = gInsHideTarget;
        gInsHideVelocity = 0.0;
        DKInsApplyPoseToContainer(container, gInsHideProgress, NO);
        return;
    }
    DKInsStartDisplayLink();
}

void DKInstagramTopBarReconcileIdle(BOOL hasActivePan) {
    gInsLastFrameTime = 0.0;
    if (hasActivePan || !DKInstagramTopBarAutoHideActive()) return;
    if (gInsTopFollowing) {
        DKInstagramTopBarEndDrag(gInsTopHidden, 0.0, YES);
    }
}

#pragma mark - 顶栏容器同步

static void DKInsSyncContainer(AWEFeedTopBarContainer *container) {
    if (!container) return;
    if ([objc_getAssociatedObject(container, &kDKInsTopSyncingKey) boolValue]) return;
    objc_setAssociatedObject(container, &kDKInsTopSyncingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (!gInsContainers) gInsContainers = [NSHashTable weakObjectsHashTable];
    [gInsContainers addObject:container];
    if (container.window) gInsActiveContainer = container;

    AWEFeedMultiTabSegmentedControl *control = container.segmentControlView;
    AWEHPTopBarCTAItemView *left = DKInsLeftSlot(container);
    AWEHPTopBarCTAItemView *right = DKInsRightSlot(container);

    BOOL wantLayout = DKInstagramTopBarLayoutActive();
    BOOL wantPlus = DKInstagramMovesPublishToTopLeft();
    BOOL wantAutoHide = DKInstagramTopBarAutoHideActive();

    // 1. 顶部无框排版：先确保液态玻璃已拆除并归还槽位，再写入居中对称槽位、隐去下划线并套用 Instagram 频道排版。
    if (wantLayout) {
        DKTopBarGlassTeardownIfNeeded(container);
        if (left) DKInsApplySymmetricSlot(left, YES);
        if (right) DKInsApplySymmetricSlot(right, NO);
        if (control) {
            UIView *line = control.selectedLineContainerView;
            if (line) {
                DKAdjustFade(line, 0.0, line.bounds.size);
                objc_setAssociatedObject(control, &kDKInsTopLineHiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            DKInsStyleChannelLabels(control, YES);
        }
    } else {
        if (left) DKInsRestoreSlot(left);
        if (right) DKInsRestoreSlot(right);
        if (control) {
            if (objc_getAssociatedObject(control, &kDKInsTopLineHiddenKey)) {
                objc_setAssociatedObject(control, &kDKInsTopLineHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (!DKTopBarGlassEnabled()) {
                    DKAdjustFade(control.selectedLineContainerView, 1.0, CGSizeZero);
                }
            }
            DKInsStyleChannelLabels(control, NO);
        }
    }

    // 2. 左上角「+」发抖音按钮。
    DKInsTopPlusButton *plus = DKInsPlusButtonForContainer(container);
    if (wantPlus) {
        if (!plus) {
            plus = [[DKInsTopPlusButton alloc] initWithFrame:CGRectMake(0.0, 0.0,
                                                                        kDKInsTopPlusButtonSize,
                                                                        kDKInsTopPlusButtonSize)];
            objc_setAssociatedObject(container, &kDKInsTopPlusButtonKey, plus, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (plus.superview != container) {
            [container addSubview:plus];
        } else if (container.subviews.lastObject != plus) {
            [container bringSubviewToFront:plus];
        }
        CGFloat cx = DKTopBarGlassEnabled() ? kDKInsTopPlusGlassCenterX : kDKInsTopPlusCenterX;
        CGFloat cy = CGRectGetMidY(container.bounds);
        if (!isfinite(cy) || cy <= 1.0) cy = kDKInsTopPlusButtonSize * 0.5;
        CGRect bounds = CGRectMake(0.0, 0.0, kDKInsTopPlusButtonSize, kDKInsTopPlusButtonSize);
        CGPoint center = CGPointMake(cx, cy);
        if (!CGRectEqualToRect(plus.bounds, bounds)) plus.bounds = bounds;
        if (!CGPointEqualToPoint(plus.center, center)) plus.center = center;
        plus.lightTheme = control ? control.isLightTheme : NO;
        plus.hidden = NO;
    } else if (plus) {
        DKAdjustPresentationAlphaForOwner(plus, kDKInsTopAlphaOwner, 1.0);
        DKAdjustTransform(plus, CGAffineTransformIdentity);
        DKSmartCleanSetPassthroughForOwner(plus, kDKInsTopAlphaOwner, NO);
        [plus removeFromSuperview];
        objc_setAssociatedObject(container, &kDKInsTopPlusButtonKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    // 3. 同步自动显隐姿态。
    if (!wantAutoHide) {
        if (container == gInsActiveContainer) {
            DKInsPauseDisplayLink();
            gInsTopHidden = NO;
            gInsTopFollowing = NO;
            gInsHideProgress = 0.0;
            gInsHideTarget = 0.0;
            gInsHideVelocity = 0.0;
        }
        DKInsApplyPoseToContainer(container, 0.0, YES);
    } else if (container == gInsActiveContainer) {
        DKInsApplyPoseToContainer(container, gInsHideProgress, NO);
    }

    objc_setAssociatedObject(container, &kDKInsTopSyncingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void DKInstagramStyleRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramStyleRefresh(); });
        return;
    }
    BOOL wantInsTop = DKInstagramTopBarLayoutActive();
    // 切入 Instagram 顶栏时先拆顶栏液态玻璃，切回原生时先还原 Instagram 槽位再重挂液态玻璃。
    if (wantInsTop) {
        DKTopBarGlassRefresh();
        DKTopBarMotionRefresh();
    }
    for (AWEFeedTopBarContainer *container in gInsContainers.allObjects) {
        DKInsSyncContainer(container);
        [container setNeedsLayout];
        [container layoutIfNeeded];
    }
    if (!wantInsTop) {
        DKTopBarGlassRefresh();
        DKTopBarMotionRefresh();
    }
    DKTopBarEntranceRefresh();
    DKTabBarRemovalRefresh();
    DKGlassTabBarRefresh();
    DKInteractionAppearanceRefresh();
    DKInteractionIconsRefresh();
}

NSString *DKInstagramStyleStatus(void) {
    return [NSString stringWithFormat:
        @"风格=%@ · 顶栏排版=%d 左上角发布=%d 隐藏搜索=%d 顶栏自动显隐=%d(状态=%@ 进度=%.2f) · 右侧图标=%d 精简头像音乐=%d\n",
        DKInstagramStyleEnabled() ? @"Instagram风" : @"原生",
        DKInstagramTopBarLayoutActive(),
        DKInstagramMovesPublishToTopLeft(),
        DKInstagramHidesTopSearch(),
        DKInstagramTopBarAutoHideActive(),
        gInsTopHidden ? @"隐藏" : @"显示",
        gInsHideProgress,
        DKInstagramRightIconsActive(),
        DKInstagramCleansRightAvatarMusic()];
}

#pragma mark - Hooks

%hook AWEFeedTopBarContainer

- (void)layoutSubviews {
    %orig;
    DKInsSyncContainer(self);
}

- (void)didMoveToWindow {
    %orig;
    if (!self.window) {
        if (self == gInsActiveContainer) {
            DKInsPauseDisplayLink();
            DKInsApplyPoseToContainer(self, 0.0, YES);
            gInsActiveContainer = nil;
        }
        return;
    }
    gInsActiveContainer = self;
    DKInsSyncContainer(self);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!DKSmartCleanChromeIsHidden(self)) {
        if (DKInstagramTopBarAutoHideActive() && self == gInsActiveContainer && !gInsLastPose.interactive) {
            return nil;
        }
        if (DKInstagramMovesPublishToTopLeft()) {
            DKInsTopPlusButton *plus = DKInsPlusButtonForContainer(self);
            if (plus && !plus.isHidden && plus.userInteractionEnabled
                && CGRectContainsPoint(plus.frame, point)) {
                return plus;
            }
        }
    }
    return %orig;
}

%end

%hook AWEFeedMultiTabSegmentedControl

- (void)layoutSubviews {
    %orig;
    if (!DKInstagramTopBarLayoutActive()) return;
    UIView *line = self.selectedLineContainerView;
    if (line) DKAdjustFade(line, 0.0, line.bounds.size);
    DKInsStyleChannelLabels(self, YES);
}

- (void)layoutSelectedLineViewWithIndex:(long long)index {
    %orig;
    if (!DKInstagramTopBarLayoutActive()) return;
    DKInsStyleChannelLabels(self, YES);
    // 切换顶部频道时确保 Instagram 顶栏立即清晰可见。
    if (DKInstagramTopBarAutoHideActive() && (gInsTopHidden || gInsHideProgress > 0.01)) {
        DKInstagramTopBarSetHidden(NO, YES);
    }
}

- (void)updateSelectedLineWhenSlidingDidScroll:(id)scrollView isFigureDragging:(BOOL)dragging {
    %orig;
    if (DKInstagramTopBarLayoutActive()) {
        DKInsStyleChannelLabels(self, YES);
    }
}

- (void)setIsLightTheme:(BOOL)isLightTheme {
    BOOL changed = self.isLightTheme != isLightTheme;
    %orig;
    if (!changed) return;
    if (DKInstagramTopBarLayoutActive()) {
        DKInsStyleChannelLabels(self, YES);
    }
    if (DKInstagramMovesPublishToTopLeft()) {
        for (UIView *v = self.superview; v; v = v.superview) {
            if ([v isKindOfClass:%c(AWEFeedTopBarContainer)]) {
                DKInsPlusButtonForContainer((AWEFeedTopBarContainer *)v).lightTheme = isLightTheme;
                break;
            }
        }
    }
}

%end

%hook AWEHPTopTabItemView

- (void)layoutSubviews {
    %orig;
    if (!DKInstagramTopBarLayoutActive()) return;
    for (UIView *p = self.superview; p; p = p.superview) {
        if ([p isKindOfClass:%c(AWEFeedMultiTabSegmentedControl)]) {
            DKInsStyleChannelLabels((AWEFeedMultiTabSegmentedControl *)p, YES);
            break;
        }
    }
}

%end

%hook AWEFeedContainerViewController

- (void)hideFeedTopBarWithTransform:(CGAffineTransform)transform alpha:(double)alpha {
    if (self.isRefreshDragging && DKInstagramTopBarAutoHideActive()) {
        gInsRefreshDragging = YES;
        if (gInsTopHidden || gInsHideProgress > 0.001 || gInsTopFollowing) {
            DKInstagramTopBarSetHidden(NO, NO);
        }
    }
    %orig;
}

- (void)dragWithProgress:(double)progress {
    %orig;
    if (progress <= 0.0) gInsRefreshDragging = NO;
}

- (void)showFeedTopBar {
    gInsRefreshDragging = NO;
    %orig;
    if (DKInstagramTopBarAutoHideActive() && (gInsTopHidden || gInsHideProgress > 0.001)) {
        DKInstagramTopBarSetHidden(NO, YES);
    }
}

%end

%ctor {
    %init;
}
