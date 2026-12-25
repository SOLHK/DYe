#import "DKDockLabels.h"
//
//  DKGlassTabBar.xm
//  自建 UITabBar（4 个 tab 的玻璃胶囊）+ 右侧独立玻璃圆键（拍摄），顶替抖音自绘底栏。
//  内容全部镜像自抖音自己的按钮：标题、顺序、拍摄图标、未读角标，抖音改什么这里跟着变。
//
//  两条不可回退的结论：
//
//  · 不能复活抖音自带的 AWEFakeTabBar。它与自建 UITabBar 的 appearance、platter 子树、
//    layer 属性完全一致，却只有自建的渲染出玻璃——它自创建起即隐藏，UIKit 从未为它建过
//    玻璃背景层，事后改可见性不会补建。
//
//  · 两块玻璃都做成抖音底栏的【子视图】。父底栏的显隐、透明度、位置、生命周期沿视图树
//    继承。驱动点放在抖音底栏自己的 layoutSubviews，冷启动首帧即可挂上。
//    内容级的 customCoverView 接管另行让位；深浅色跟随见 DKGlassApplyStyle。
//

#import "DKDiagnosticRecorder.h"
#import "DKGlassTabBar.h"
#import "DKInstagramStyle.h"
#import "DKInteractionAnimations.h"
#import "DKSmartCleanChrome.h"
#import "DKGlassPadElements.h"
#import "DKDoubleColumnFeed.h"
#import "DKPlaybackClean.h"
#import "DKPlaybackOverlay.h"
#import "DKVideoFullscreen.h"
#import "DKVideoSwitchSpeed.h"
#import "DKAudioVisualizer.h"
#import "DKPlusIcon.h"
#import "DKTabBarAppearance.h"
#import "DKTabBarBackdrop.h"
#import "DKTabBarCollapse.h"
#import "DKTabBarPagePan.h"
#import "DKProgressOffset.h"
#import "DKFeedDockPresentation.h"
#import "DKDockMaterialGeometry.h"
#import "DKSiriaiDockMotion.h"
#import "DKTabBarPageImmersion.h"
#import "DKTabBarIcons.h"
#import "DKTabBarRemoval.h"
#import "DKTabBarNativeCover.h"
#import "DKTikTokSpring.h"
#import "DKFeedCardFit.h"
#import "DouyinHeaders.h"
#import "DKAdjustRange.h"
#import "DKGlassGuard.h"
#import "DKImageOpaque.h"
#import "DKKeys.h"
#import "DKRefreshRateCoordinator.h"
#import "DKSettings.h"
#import "DKTopBarMotionController.h"
#import "DKUtils.h"
#import "DKVideoStyleSurface.h"
#import "DKViewAdjust.h"

#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const kDKGlassTikTokBarAnimKey = @"DYe.tt.bar";
static NSString *const kDKGlassTikTokPlusAnimKey = @"DYe.tt.plus";
static NSString *const kDKGlassTikTokBtnAnimKey = @"DYe.tt.btn";
static NSString *const kDKGlassTikTokCapOpAnimKey = @"DYe.tt.capOp";
static NSString *const kDKGlassTikTokCapTfAnimKey = @"DYe.tt.capTf";
static NSString *const kDKGlassTikTokBadgeOpAnimKey = @"DYe.tt.badgeOp";

static CAKeyframeAnimation *DKGlassMakeTikTokKeyframe(NSString *keyPath,
                                                      NSArray *values,
                                                      double duration,
                                                      UIScreen *screen) {
    CAKeyframeAnimation *anim = [CAKeyframeAnimation animationWithKeyPath:keyPath];
    anim.values = values;
    anim.duration = MAX(1.0 / 60.0, duration);
    anim.calculationMode = kCAAnimationLinear;
    anim.fillMode = kCAFillModeBackwards;
    anim.removedOnCompletion = YES;
    DKRefreshRateConfigureAnimation(anim, screen);
    return anim;
}

static CASpringAnimation *DKGlassMakeTikTokSpring(NSString *keyPath, id fromValue, id toValue,
                                                  double omega0, double zeta,
                                                  double initialVelocity, double duration,
                                                  UIScreen *screen) {
    CASpringAnimation *anim = [CASpringAnimation animationWithKeyPath:keyPath];
    anim.mass = 1.0;
    anim.stiffness = (CGFloat)(omega0 * omega0);
    anim.damping = (CGFloat)(2.0 * zeta * omega0);
    anim.initialVelocity = (CGFloat)initialVelocity;
    anim.fromValue = fromValue;
    anim.toValue = toValue;
    anim.duration = MAX(duration, anim.settlingDuration);
    anim.fillMode = kCAFillModeBackwards;
    anim.removedOnCompletion = YES;
    DKRefreshRateConfigureAnimation(anim, screen);
    return anim;
}

// 依赖的抖音/UIKit 私有符号集中在此，抖音改名时只改这里。
static NSString *const kDKBadgeContainerClass = @"AWENormalModeTabBarBadgeContainerView";
static NSString *const kDKBadgeClass = @"DUXBadge";
// 悬浮胶囊底板：iOS 26 为该类本身，iOS 27 为其子类 _UITabBarItemPlatterView；底板内部的
// ContentView / BadgeContainerView 是嵌套类而非子类，按 isKindOfClass 判定不会误中。
static NSString *const kDKPlatterClass = @"UIKit._UITabBarPlatterView";
static NSString *const kDKTabButtonClass = @"_UITabButton";
static NSString *const kDKPlusClickSelector = @"plusTabBarButtonDidClick:";
static NSString *const kDKTabClickSelector = @"tabBarButtonDidTouchUpInside:gestureRecognizer:";

// 抖音按钮的 type：拍摄入口。它不是页面，不参与 selectedIndex，单独做成右侧圆键。
static const long long kDKPlusButtonType = 2;
// 标题字号。抖音原生底栏是 10pt——那是留给「图标在上、10pt 标签在下」的层叠布局的，
// 标题独占整个按钮后 10pt 会显得空落，故按纯文字胶囊的比例取值。
static const CGFloat kDKTitleFontSize = 15.0;
// 胶囊与拍摄键之间的间距。
static const CGFloat kDKPlusKeyGap = 12.0;
// 拍摄图标在圆键内的四周留白。
static const CGFloat kDKPlusIconInset = 14.0;
// 自定义图标本身就是一枚圆，只留一圈窄边把它嵌进圆键，不需要给字形留呼吸空间。
static const CGFloat kDKPlusIconCustomInset = 7.0;
// 照相机图标（新图标 / 新双色图标）在 62pt 圆键里画 32pt，网格四周已留白。
static const CGFloat kDKPlusIconCameraInset = 15.0;
// 底栏样式「单图标」的图标边长；「图标+文字」为 24pt 图标加 10pt 文字。
static const CGFloat kDKItemIconSide = 26.0;
static const CGFloat kDKItemIconTextSide = 24.0;
// 收缩后未读红点的直径（100% 时），随宿主视图一起缩放。
static const CGFloat kDKCollapseDotSide = 10.0;
// 按系统数字角标与图标的相对位置换算成 10pt 红点，偏移以图标边长为单位。
static const CGPoint kDKCollapseDotIconOffsetRatio = {12.0 / 26.0, -11.0 / 26.0};
static const CGFloat kDKItemIconTextGap = 2.0;
static const CGFloat kDKItemCaptionFontSize = 10.0;
// 标题图的最大宽度：相邻项间距只有 70pt，过宽会压到邻项，超出时缩字。
static const CGFloat kDKTitleMaxWidth = 64.0;
static const CGFloat kDKTitleMinFontSize = 11.0;
// platter 还没建起来时的兜底几何（beta7 实测值），量到真实值后即被取代。
static const CGFloat kDKPlatterFallbackHeight = 62.0;
static const CGFloat kDKPlatterFallbackInset = 21.0;
// 胶囊里每颗 _UITabButton 的宽与首颗距胶囊左缘的距离（0.6.1-beta1 实测值），用法同上。
static const CGFloat kDKTabButtonFallbackWidth = 94.0;
static const CGFloat kDKTabButtonFallbackPad = 4.0;
static const CGFloat kDKFeedCompactWidth = 0.81;
static const CGFloat kDKFeedCompactHeight = 0.83;

#pragma mark - 状态

static UITabBar *gBar = nil;
static id gProxy = nil;
// 动态收缩开启时持有 gBar：系统的收缩形变只对控制器管理的 UITabBar 生效。关闭时为 nil。
// 控制器不进抖音的控制器层级，只把 view 挂进抖音底栏，几何改写到 view 上。
static UITabBarController *gBarHost = nil;
static DKTabBarCollapseSide gHostSide = DKTabBarCollapseSideOff;
static BOOL gCollapsed = NO;
static BOOL gFeedCompact = NO;
static __weak UIViewController *gFeedSelectedTab = nil;
static CGFloat gFeedProgress = 0.0;
static BOOL gFeedFollowing = NO;
static BOOL gSiriaiHidesLine = NO;
static BOOL gSiriaiFadingLine = NO;
static NSUInteger gSiriaiFadeGeneration = 0;
static NSUInteger gFeedSessionGeneration = 0;
static CALayer *gSiriaiMinimumFill = nil;
static CGFloat gSiriaiMaterialProgress = 1.0;
static DKDockMotion gDockMotion;
static DKTikTokSpringState gGlassTikTokSpring;
static DKTikTokScrollTrigger gGlassTikTokTrigger;
static BOOL gGlassTikTokSpringInit = NO;
static BOOL gGlassTikTokOwned = NO;
static NSUInteger gGlassTikTokSettleGen = 0;
static BOOL gSiriaiBreathing = NO;
static NSString *const kDKSiriaiBreathAnimKey = @"dk.siriai.breath";
static CGFloat gFeedDragTarget = 0.0;
static CFTimeInterval gFeedLastFrame;
static CGFloat gFeedOvertravel;
// A grab between display frames samples the pose that Core Animation is displaying.
static DKDisplayedDock2D gPreviousDockPose, gLastDockPose;
static DKDockFrame gSubmittedDockFrame;
static CGFloat gSubmittedMaterial, gSubmittedBreath;
static CGFloat gPublishedDockTop = CGFLOAT_MAX;
static BOOL gPublishedDockExact;
static __weak UIWindow *gPublishedDockWindow;
static CGRect gDockPlatterInBar;
static BOOL gHasDockPose;
static __weak UIView *gDockSelection;
static __weak CALayer *gDockLensCarrier;
static CGFloat gGripWindowX, gGripWindowY, gGripFraction, gGripFractionY, gGripWidth, gGripHeight, gGrabOvertravel;
static UIGestureRecognizer *gDockDirectPan = nil;
static BOOL gDockDirectDragActive = NO;
static BOOL gFeedHasLastItemState = NO;
static CGFloat gFeedLastItemSx = 1.0;
static CGFloat gFeedLastItemSy = 1.0;
static CGFloat gFeedLastItemGlyphScale = 1.0;
static CGFloat gFeedLastItemIconY = 0.0;
static CGFloat gFeedLastItemCaptionY = 0.0;
static CGFloat gFeedLastItemCaptionScale = 1.0;
static CGFloat gFeedLastItemCaptionAlpha = 1.0;
static CGFloat gFeedLastItemContentAlpha = 1.0;
static CGFloat gFeedLastItemMicroY = 0.0;
static NSUInteger gPendingTabIndex = NSNotFound;
static CFTimeInterval gPendingTabDeadline = 0.0;
static CADisplayLink *gFeedDisplayLink = nil;
static id gFeedSpringTarget = nil;
static BOOL gFeedMotionDeferredUpdate = NO;
static BOOL gFeedWasDeferringLayout = NO;
static __weak UITableView *gPagingFeedTable;
static CGSize gFeedLastBarSize = {0.0, 0.0};
static CGRect gFeedCapsuleAtRest;
static CGRect gFeedCameraAtRest;
static CGPoint gFeedHostAtRest;
static CGFloat gFeedBaseScaleX = 1.0;
static CGFloat gFeedBaseScaleY = 1.0;
static CGFloat gFeedCompactCapsuleWidth;
// 收缩底板及其在 UITabBar 内的位置，由 DKGlassPlaceCollapsePlatter 算出。
static __weak UIView *gCollapsePlatter = nil;
static CGRect gCollapseFrame = {{0.0, 0.0}, {0.0, 0.0}};
static UIView *gCollapseDot = nil;
// 每个 item 对应的 tab 序号（validIndex）。与 items 同序等长。
static NSArray<NSNumber *> *gItemKinds = nil;
// 每个 item 对应的抖音按钮，转发点击与读取角标都用它。与 items 同序等长。
static NSArray *gItemButtons = nil;
// 每个 item 的抖音 tabID（取不到为 NSNull），按样式出图用。与 items 同序等长。
static NSArray *gItemTabIDs = nil;
// 上次构建 items 用的签名，变了才重建，避免每次布局都换 items。
static NSString *gSignature = nil;
// 最近一次见到的抖音底栏，供开关变化时立即生效。
static __weak AWENormalModeTabBar *gDouyinBar = nil;
// 原生业务覆盖层接管底栏时，两块自建玻璃一起让位，不改原生按钮或覆盖层的状态。
static BOOL gNativeCoverActive = NO;
static UIView *gGlassTransitionSnapshotView = nil;
static BOOL gGlassCapturingSnapshot = NO;
static void DKGlassStopSiriaiBreath(void);
static void DKGlassClearTikTokSpringAnimations(void);
static void DKGlassApplyTikTokSpringPose(BOOL compact, double fromProgress,
                                         double initialVelocity, double omega0, double zeta,
                                         double duration, BOOL animated);
static void DKGlassApplyFeedMotionExact(CGFloat progress, BOOL exact);
static void DKGlassApplyFeedMotion(CGFloat progress);
static __weak UIView *gCapsuleBar = nil;
static CGRect gCapsuleFrame;
static CGRect gFeedCameraFrame;
static CGRect gLayoutCapsuleFrame;
static CGRect gLayoutCameraFrame;
// 已挂上深浅色监听的场景，避免重复注册。
static __weak UIWindowScene *gObservedScene = nil;

static inline BOOL DKGlassUsesTikTok(void) {
    return gHostSide == DKTabBarCollapseSideFeed;
}

static inline void DKGlassEnsureTikTokInit(void) {
    if (gGlassTikTokSpringInit) return;
    gGlassTikTokSpringInit = YES;
    DKTikTokSpringReset(&gGlassTikTokSpring, gFeedCompact ? 1 : 0);
}

// 拍摄圆键及其内容。
static UIVisualEffectView *gPlusKey = nil;
static UIImageView *gPlusIcon = nil;
// 新双色图标的青红层，垫在 gPlusIcon 下面；其他样式隐藏。
static UIImageView *gPlusAccent = nil;
// 上次出图时的拍摄样式，样式变了要重新取图与着色。
static DKPlusStyle gPlusStyleApplied = DKPlusStyleDefault;
static UIButton *gPlusHit = nil;
// 抖音的拍摄按钮；被其他插件移除时为 nil，圆键随之隐藏。
static __weak UIView *gPlusButton = nil;
// 上次裁过的图标源图，按指针比对，变了才重裁。
static UIImage *gPlusSourceIcon = nil;

UITabBar *DKGlassTabBarCurrent(void) {
    return gBar;
}

static UIView *DKGlassHostView(void) {
    return gBarHost ? gBarHost.view : gBar;
}

UIView *DKGlassBarHostCurrent(void) {
    return DKGlassHostView();
}

UIVisualEffectView *DKGlassPlusKeyCurrent(void) {
    return gPlusKey;
}

// 每次布局由 DKGlassLayoutGlass 刷新。弱引用：UIKit 换掉 platter 时这里自动变 nil。
static __weak UIView *gPlatter = nil;

UIView *DKGlassPlatterCurrent(void) {
    return (gCollapsed || gNativeCoverActive || (gHostSide == DKTabBarCollapseSideSiriai && gBar.accessibilityElementsHidden)) ? nil : gPlatter;
}

static CGRect DKGlassFeedOutline(void) {
    if (CGRectIsEmpty(gFeedCameraFrame)) return gCapsuleFrame;
    return CGRectUnion(gCapsuleFrame, gFeedCameraFrame);
}

static CGRect DKGlassFeedLayoutOutline(void) {
    CGRect cap = CGRectIsEmpty(gLayoutCapsuleFrame) ? gCapsuleFrame : gLayoutCapsuleFrame;
    CGRect cam = CGRectIsEmpty(gLayoutCameraFrame) ? gFeedCameraFrame : gLayoutCameraFrame;
    if (CGRectIsEmpty(cam)) return cap;
    return CGRectUnion(cap, cam);
}

CGFloat DKGlassTabBarCurrentMacroDockTopInWindow(UIWindow *window) {
    if (!window) return NAN;
    if (DKInstagramBottomDockActive()) {
        return DKInstagramDockMacroTopInWindow(window);
    }
    if (!DKGlassTabBarActive() || DKTabBarCollapseCurrentSide() != gHostSide || gNativeCoverActive
        || (!DKTabBarCollapseUsesFeedMotion(gHostSide) && gCollapsed)
        || gDouyinBar.window != window || gBar.window != window
        || gCapsuleBar != gDouyinBar || CGRectIsEmpty(gCapsuleFrame)
        || !DKTabBarHostIsVisibleOnScreen(DKGlassHostView(), gDouyinBar)) {
        return NAN;
    }
    return CGRectGetMinY([gDouyinBar convertRect:DKGlassFeedLayoutOutline() toView:window]);
}

static CGFloat DKGlassSizeFactor(NSString *key);

static void DKGlassClearPublishedDock(void) {
    if (gPublishedDockWindow) DKFeedTopChromeApplyDockPose(gPublishedDockWindow, nil, 0.0, 0.0);
    gPublishedDockWindow = nil;
    gPublishedDockTop = CGFLOAT_MAX;
    gPublishedDockExact = NO;
}

BOOL DKGlassTabBarFeedIsCovered(UIViewController *page) {
    if (DKInstagramBottomDockActive()) {
        return DKInstagramDockIsCovered();
    }
    UIWindow *window = gDouyinBar.window;
    return gNativeCoverActive && window && page.viewIfLoaded.window == window
        && DKTabBarCollapseUsesFeedMotion(gHostSide) && DKTabBarCollapseCurrentSide() == gHostSide;
}

CGRect DKGlassTabBarFeedDockFrame(UIViewController *page) {
    if (DKInstagramBottomDockActive()) {
        return DKInstagramDockFeedDockFrame(page);
    }
    UIWindow *window = gDouyinBar.window;
    UIView *root = page.viewIfLoaded;
    if (!DKGlassTabBarActive() || DKTabBarCollapseCurrentSide() != gHostSide || gNativeCoverActive
        || (!DKTabBarCollapseUsesFeedMotion(gHostSide) && gCollapsed)
        || !window || root.window != window || gBar.window != window
        || gCapsuleBar != gDouyinBar || CGRectIsEmpty(gCapsuleFrame)
        || !DKTabBarHostIsVisibleOnScreen(DKGlassHostView(), gDouyinBar)) return CGRectNull;
    UITabBarController *controller = DKTabBarControllerForView(gDouyinBar);
    if (!controller || DKTabBarControllerForView(root) != controller
        || (controller.presentedViewController && !controller.presentedViewController.isBeingDismissed)) return CGRectNull;
    // 胶囊和拍摄键使用同一帧的形变几何。透明度只控制绘制，白线淡出和圆键淡出都不切换布局锚点。
    return [gDouyinBar convertRect:DKGlassFeedLayoutOutline() toView:window];
}

#pragma mark - 小工具

static id DKGlassValue(id object, NSString *key) {
    if (!object || key.length == 0) return nil;
    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

// 原生 cover 的独立 UIKit helper 只处理自建视图的显隐与层级，不接管原生行为。
static void DKGlassResetDirectPan(void);
static void DKGlassClearTikTokOptics(void);

static void DKGlassPauseFeedDisplayLink(void) {
    if (gFeedDisplayLink && !gFeedDisplayLink.paused) gFeedDisplayLink.paused = YES;
    gFeedLastFrame = 0.0;
    gFeedWasDeferringLayout = NO;
    DKRefreshRateResetUIAnimationClock();
}

static void DKGlassSyncNativeCover(AWENormalModeTabBar *bar) {
    if (!gBar || bar != gDouyinBar) return;
    BOOL active = DKTabBarNativeCoverApply(bar, DKGlassHostView(), gPlusKey, gPlusButton != nil);
    BOOL changed = gNativeCoverActive != active;
    gNativeCoverActive = active;
    if (changed) {
        if (DKTabBarCollapseUsesFeedMotion(gHostSide)) {
            if (active) {
                DKGlassClearPublishedDock();
                [gSiriaiMinimumFill removeFromSuperlayer];
                DKTabBarCollapseResetFeedGesture();
                DKGlassResetDirectPan();
                DKGlassStopSiriaiBreath();
                DKGlassClearTikTokOptics();
                DKGlassClearTikTokSpringAnimations();
                gGlassTikTokSettleGen++;
                DKTikTokScrollTriggerReset(&gGlassTikTokTrigger);
                DKTikTokSpringReset(&gGlassTikTokSpring, gFeedCompact ? 1 : 0);
                gFeedFollowing = NO;
                DKGlassPauseFeedDisplayLink();
                DKDockMotionReset(&gDockMotion, gHostSide == DKTabBarCollapseSideSiriai, gFeedProgress);
                gHasDockPose = NO;
                gFeedSessionGeneration++;
                gSiriaiFadeGeneration++;
            } else if (gFeedCompact || fabs(gFeedProgress) > 0.01) {
                // 仅在原本确实处于收缩态时沿同一弹簧平滑展开；本就处于展开态时零脉冲、零跳动。
                if (!DKGlassUsesTikTok()) DKGlassApplyFeedMotion(gFeedProgress);
                DKGlassTabBarSetFeedCompact(NO, YES);
            }
        }
        DKAudioVisualizerLayout(bar);
        DKProgressOffsetRefreshDock();
    }
}

static void DKGlassNativeCoverDidChange(AWENormalModeTabBar *bar) {
    if (!gBar || bar != gDouyinBar) return;
    DKGlassSyncNativeCover(bar);
    DKTabBarNativeCoverOrder(bar, DKGlassHostView(), gPlusKey);
    DKTabBarNativeCoverObserveTransitions(bar, ^(UIView *current) {
        DKGlassSyncNativeCover((AWENormalModeTabBar *)current);
    });
}

static NSString *DKGlassButtonTitle(id button) {
    id inner = DKGlassValue(button, @"innerView");
    NSString *text = DKGlassValue(DKGlassValue(inner, @"label"), @"text");
    if (text.length > 0) return text;

    NSString *current = DKGlassValue(inner, @"currentTitleText");
    if (current.length > 0) return current;

    NSString *label = [button isKindOfClass:UIView.class] ? [(UIView *)button accessibilityLabel] : nil;
    return label.length > 0 ? label : nil;
}

static UITabBarController *DKGlassControllerForView(UIView *view) {
    for (UIResponder *responder = view.nextResponder; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:UITabBarController.class]) return (UITabBarController *)responder;
    }
    return nil;
}

#pragma mark - 开关

static BOOL DKGlassTabBarEnabled(void) {
    return DKGlassOSAvailable() && DKPrefBool(DKKeyGlassTabBar) && !DKInstagramBottomDockActive();
}

BOOL DKGlassTabBarActive(void) {
    return DKGlassTabBarEnabled();
}

static BOOL DKGlassTabBarUsesClear(void) {
    return DKGlassOSAvailable() && DKPrefBool(DKKeyGlassTabBarClear)
        && !DKPrefBool(DKKeyGlassTabBarMatte) && !DKPrefBool(DKKeyGlassTabBarPinkMist);
}

BOOL DKGlassTabBarUsesMatte(void) {
    return DKGlassOSAvailable() && DKPrefBool(DKKeyGlassTabBar)
        && DKPrefBool(DKKeyGlassTabBarMatte) && !DKPrefBool(DKKeyGlassTabBarPinkMist);
}

BOOL DKGlassTabBarUsesPinkMistGlass(void) {
    return DKGlassOSAvailable() && DKPrefBool(DKKeyGlassTabBar) && DKPrefBool(DKKeyGlassTabBarPinkMist);
}

BOOL DKGlassTabBarUsesSakuraSelected(void) {
    return DKGlassOSAvailable() && DKPrefBool(DKKeyGlassTabBar)
        && DKPrefInteger(DKKeyGlassTabBarSelectedStyle) == DKVideoSelectedStyleSakuraMist;
}

// 尺寸设置的生效比例。扩展范围下限为 0，而缩放为 0 的变换不可逆，按 1% 计。
static CGFloat DKGlassSizeFactor(NSString *key) {
    return MAX(DKAdjustValue(key), 1) / 100.0;
}

#pragma mark - 材质

// 胶囊与拍摄圆键共用。档位跟「清透玻璃」开关走：关＝系统默认磨砂，开＝Clear。
//
// 深色档两种材质认的不是同一条：Clear 对 overrideUserInterfaceStyle 不敏感、只认染色
// （实测中位亮度 136.6 → 99.8；改用 override 是 157.9，等于没压暗），Regular 归 override 管，
// 再叠一层染色会压暗两次。所以染色只给 Clear。
static UIGlassEffect *DKGlassMakeGlassEffect(UIUserInterfaceStyle style, BOOL interactive)
    API_AVAILABLE(ios(26.0)) {
    BOOL pinkMist = DKGlassTabBarUsesPinkMistGlass();
    BOOL clear = DKGlassTabBarUsesClear();
    UIGlassEffect *effect = [UIGlassEffect effectWithStyle:
        (clear || pinkMist) ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
    if (pinkMist) {
        effect.tintColor = DKVideoPinkMistGlassTintColor(style == UIUserInterfaceStyleLight);
    } else if (clear) {
        effect.tintColor = DKGlassTintForStyle(style);
    }
    effect.interactive = interactive;
    return effect;
}

UIGlassEffect *DKGlassTabBarMakeEffect(UIUserInterfaceStyle style, BOOL interactive) {
    return DKGlassMakeGlassEffect(style, interactive);
}

// 悬浮胶囊的材质由底板（platter）自己持有的 glassEffect 决定——
// UITabBarAppearance.backgroundEffect 是悬浮布局之前的旧 API，floating provider 根本不读它
// （实测出厂态 / Regular / Clear 三者渲染逐像素相同，均为 9.x% 细节保留）。改写这个属性才
// 拿得到清透，且原生透镜、长按拖动、角标完全不受影响：细节保留 5.9% → 26.8%，
// 与自建 Clear（31.4%）、Apple 的 clearGlassButtonConfiguration（29.8%）同档。
//
// 两条纪律：
// · glassEffect 是 UIKit 内部属性，iOS 大版本可能改名。首次读不到就永久放弃，此后整段不进入
//   （逐帧路径上反复 @try/@catch 既慢又吵），底栏保持系统默认磨砂，功能不受影响。
// · 只还原自己改过的：首次接管前把原厂那只存在 platter 上，关开关时原样放回。
//
// 接管状态记在 platter 自己身上，不比较材质对象：glassEffect 是 copy 属性，回读的副本既不是
// 同一只、也不携带档位（实测副本之间 isEqual 为指针比较；写入 Clear 后回读 style 仍为 0）。
// 读回值只用来取 interactive 和留作还原快照，「装过没有」由已装档位这条记录回答。
static NSString *const kDKPlatterGlassKey = @"glassEffect";
static char kDKPlatterOriginalGlassKey;     // 首次接管前的原厂材质（可能 NSNull）
static char kDKPlatterAppliedStyleKey;      // 已装上的材质签名；存在即本进程接管过这只 platter
static char kDKPlatterMatteLayerKey;        // 挂在 platter.layer 上的纯 CALayer 柔性粉雾底色（不碰私有 subviews）
static char kDKPlatterPinkMistLayerKey;     // 挂在 platter.layer 上的纯 CALayer 粉雾玻璃透明叠层（不碰私有 subviews）
static char kDKSelectionSakuraLayerKey;     // 挂在 _UITabSelectionView.layer 上的纯 CALayer 樱粉微光选中胶囊
static char kDKPlusMatteBackdropKey;        // 拍摄圆键柔性粉雾底色视图（挂在 gPlusKey.contentView 内）
static char kDKPlusPinkMistBackdropKey;     // 拍摄圆键粉雾玻璃透明叠层视图（挂在 gPlusKey.contentView 内）
static BOOL gPlatterGlassProbed = NO;
static BOOL gPlatterGlassSupported = NO;

static UIView *DKGlassFindSelectionView(UIView *root, NSUInteger depth) {
    if (!root || depth > 4) return nil;
    NSString *cls = NSStringFromClass(root.class);
    if ([cls containsString:@"_UITabSelectionView"]) return root;
    for (UIView *sub in root.subviews) {
        UIView *hit = DKGlassFindSelectionView(sub, depth + 1);
        if (hit) return hit;
    }
    return nil;
}

static void DKGlassSyncPlusMatteBackdrop(UIView *contentView, BOOL enabled) {
    if (!contentView) return;
    DKVideoMatteBackdropView *matte = objc_getAssociatedObject(contentView, &kDKPlusMatteBackdropKey);
    if (enabled) {
        if (!matte) {
            matte = [[DKVideoMatteBackdropView alloc] initWithFrame:contentView.bounds];
            matte.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            objc_setAssociatedObject(contentView, &kDKPlusMatteBackdropKey, matte, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (matte.superview != contentView) [contentView insertSubview:matte atIndex:0];
        if (!CGRectEqualToRect(matte.frame, contentView.bounds)) matte.frame = contentView.bounds;
    } else if (matte) {
        [matte removeFromSuperview];
        objc_setAssociatedObject(contentView, &kDKPlusMatteBackdropKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKGlassSyncPlusPinkMistBackdrop(UIView *contentView, BOOL enabled, BOOL lightBackdrop) {
    if (!contentView) return;
    DKVideoPinkMistGlassView *overlay = objc_getAssociatedObject(contentView, &kDKPlusPinkMistBackdropKey);
    if (enabled) {
        if (!overlay) {
            overlay = [[DKVideoPinkMistGlassView alloc] initWithFrame:contentView.bounds];
            overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            objc_setAssociatedObject(contentView, &kDKPlusPinkMistBackdropKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        overlay.lightBackdrop = lightBackdrop;
        if (overlay.superview != contentView) [contentView insertSubview:overlay atIndex:0];
        if (!CGRectEqualToRect(overlay.frame, contentView.bounds)) overlay.frame = contentView.bounds;
    } else if (overlay) {
        [overlay removeFromSuperview];
        objc_setAssociatedObject(contentView, &kDKPlusPinkMistBackdropKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// 纯 CALayer 挂入 platter.layer 最底层：绝不修改 Swift 私有 _UITabBarItemPlatterView.subviews，也不向 glassEffect 写 nil。
static void DKGlassSyncPlatterMatteLayer(UIView *platter, BOOL enabled) {
    if (!platter) return;
    DKVideoMatteBackdropLayer *matteLayer = objc_getAssociatedObject(platter, &kDKPlatterMatteLayerKey);
    if (enabled) {
        if (!matteLayer) {
            matteLayer = [[DKVideoMatteBackdropLayer alloc] init];
            objc_setAssociatedObject(platter, &kDKPlatterMatteLayerKey, matteLayer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (matteLayer.superlayer != platter.layer) {
            [platter.layer insertSublayer:matteLayer atIndex:0];
        }
        if (!CGRectEqualToRect(matteLayer.frame, platter.bounds)) {
            matteLayer.frame = platter.bounds;
        }
        [CATransaction commit];
    } else if (matteLayer) {
        [matteLayer removeFromSuperlayer];
        objc_setAssociatedObject(platter, &kDKPlatterMatteLayerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// 纯 CALayer 粉雾玻璃透明叠层挂入 platter.layer 最底层：保留系统液态玻璃折射，绝不修改私有 subviews。
static void DKGlassSyncPlatterPinkMistLayer(UIView *platter, BOOL enabled, BOOL lightBackdrop) {
    if (!platter) return;
    DKVideoPinkMistGlassLayer *pinkLayer = objc_getAssociatedObject(platter, &kDKPlatterPinkMistLayerKey);
    if (enabled) {
        if (!pinkLayer) {
            pinkLayer = [[DKVideoPinkMistGlassLayer alloc] init];
            objc_setAssociatedObject(platter, &kDKPlatterPinkMistLayerKey, pinkLayer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        pinkLayer.lightBackdrop = lightBackdrop;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (pinkLayer.superlayer != platter.layer) {
            [platter.layer insertSublayer:pinkLayer atIndex:0];
        }
        if (!CGRectEqualToRect(pinkLayer.frame, platter.bounds)) {
            pinkLayer.frame = platter.bounds;
        }
        [CATransaction commit];
    } else if (pinkLayer) {
        [pinkLayer removeFromSuperlayer];
        objc_setAssociatedObject(platter, &kDKPlatterPinkMistLayerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// 纯 CALayer 挂入 _UITabSelectionView.layer：
// iOS 26/27 液态玻璃底板（!matte）下 _UITabSelectionView.layer 为 CABackdropLayer，CARenderServer 仅执行背景压暗透镜而不合成子层，
// 故仅在非玻璃柔性粉雾档（matte && sakura）挂载柔粉胶囊子层，确保稳态与左右滑转场副本 100% 同色零跳变。
static void DKGlassSyncPlatterSelection(UIView *platter, BOOL matte, BOOL sakura, UIUserInterfaceStyle inkStyle) {
    if (!platter) return;
    UIView *selView = DKGlassFindSelectionView(platter, 0);
    gDockSelection = selView;
    // 若 iOS 26/27 在 selView.superview 内新增同级视图，退回 selView.layer 保持胶囊跟随不静默失效。
    gDockLensCarrier = (selView.superview && selView.superview.subviews.count == 1)
        ? selView.superview.layer : selView.layer;
    if (!selView) return;
    DKVideoSelectedPillLayer *pillLayer = objc_getAssociatedObject(selView, &kDKSelectionSakuraLayerKey);
    if (!matte || !sakura) {
        if (pillLayer) {
            [pillLayer removeFromSuperlayer];
            objc_setAssociatedObject(selView, &kDKSelectionSakuraLayerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (!pillLayer) {
        pillLayer = [[DKVideoSelectedPillLayer alloc] init];
        objc_setAssociatedObject(selView, &kDKSelectionSakuraLayerKey, pillLayer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    pillLayer.lightBackdrop = matte || (inkStyle == UIUserInterfaceStyleLight);
    pillLayer.translucentGlass = NO;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (pillLayer.superlayer != selView.layer) {
        [selView.layer addSublayer:pillLayer];
    }
    if (!CGRectEqualToRect(pillLayer.frame, selView.bounds)) {
        pillLayer.frame = selView.bounds;
    }
    [CATransaction commit];
}

static void DKGlassSyncSelectionLayerBounds(UIView *selView) {
    if (!selView) return;
    if (selView != gDockSelection && gPlatter && [selView isDescendantOfView:gPlatter]) {
        gDockSelection = selView;
        gDockLensCarrier = (selView.superview && selView.superview.subviews.count == 1)
            ? selView.superview.layer : selView.layer;
    }
    DKVideoSelectedPillLayer *pillLayer = objc_getAssociatedObject(selView, &kDKSelectionSakuraLayerKey);
    if (!pillLayer) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!CGRectEqualToRect(pillLayer.frame, selView.bounds)) {
        pillLayer.frame = selView.bounds;
    }
    [CATransaction commit];
}

static UIUserInterfaceStyle gInkStyle = UIUserInterfaceStyleUnspecified;
typedef NS_OPTIONS(NSUInteger, DKGlassSelectedInk) {
    DKGlassSelectedInkIcon = 1 << 0,
    DKGlassSelectedInkTitle = 1 << 1,
};
static DKGlassSelectedInk gSelectedInk;

static BOOL DKGlassApplyPlatterGlass(UIView *platter, UIUserInterfaceStyle style)
    API_AVAILABLE(ios(26.0)) {
    if (!platter) return NO;
    BOOL matte = DKGlassTabBarUsesMatte();
    BOOL pinkMist = DKGlassTabBarUsesPinkMistGlass();
    BOOL clear = DKGlassTabBarUsesClear();
    BOOL lightBackdrop = (gInkStyle != UIUserInterfaceStyleUnspecified)
        ? (gInkStyle == UIUserInterfaceStyleLight)
        : (style == UIUserInterfaceStyleLight);
    NSNumber *applied = objc_getAssociatedObject(platter, &kDKPlatterAppliedStyleKey);

    DKGlassSyncPlatterMatteLayer(platter, matte);
    DKGlassSyncPlatterPinkMistLayer(platter, pinkMist, lightBackdrop);

    // 清透玻璃与粉雾玻璃均改写私有 glassEffect（Clear + 对应染色）；
    // 柔性粉雾直接由不透明纯 CALayer 覆盖，绝不向私有 Swift 属性写 nil。
    if (!clear && !pinkMist) {
        if (!applied) return NO;                    // 没接管过，无需还原
        id original = objc_getAssociatedObject(platter, &kDKPlatterOriginalGlassKey);
        if (original && original != NSNull.null) {
            @try {
                [platter setValue:original forKey:kDKPlatterGlassKey];
            } @catch (__unused NSException *exception) {}
        }
        objc_setAssociatedObject(platter, &kDKPlatterAppliedStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(platter, &kDKPlatterOriginalGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [platter setNeedsLayout];
        return YES;
    }

    NSInteger targetSig = (pinkMist ? 100 : 0) + (NSInteger)style;
    if (gPlatterGlassProbed && !gPlatterGlassSupported) return NO;

    id current = nil;
    @try {
        current = [platter valueForKey:kDKPlatterGlassKey];
    } @catch (__unused NSException *exception) {
        gPlatterGlassProbed = YES;      // 属性不在，永久放弃
        gPlatterGlassSupported = NO;
        return NO;
    }
    gPlatterGlassProbed = YES;
    gPlatterGlassSupported = YES;

    if (applied && applied.integerValue == targetSig && current != nil) {
        return NO;
    }

    if (!objc_getAssociatedObject(platter, &kDKPlatterOriginalGlassKey)) {
        objc_setAssociatedObject(platter, &kDKPlatterOriginalGlassKey, current ?: NSNull.null,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    BOOL interactive = [current isKindOfClass:UIGlassEffect.class]
        ? ((UIGlassEffect *)current).interactive : YES;
    UIGlassEffect *installed = DKGlassMakeGlassEffect(style, interactive);
    @try {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            [platter setValue:installed forKey:kDKPlatterGlassKey];
        }];
        [CATransaction commit];
    } @catch (__unused NSException *exception) {
        [CATransaction commit];
        gPlatterGlassSupported = NO;
        return NO;
    }
    objc_setAssociatedObject(platter, &kDKPlatterAppliedStyleKey, @(targetSig), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [platter setNeedsLayout];
    return YES;
}

NSString *DKGlassPlatterGlassStatus(void) {
    UIView *platter = gPlatter;
    if (!platter) return @"未尝试（platter 尚未建立）";
    if (DKGlassTabBarUsesMatte()) return @"柔性粉雾（非玻璃纯 CALayer 雾白底色）";
    if (gPlatterGlassProbed && !gPlatterGlassSupported) return @"属性不存在，已放弃——保持系统默认磨砂";
    NSNumber *applied = objc_getAssociatedObject(platter, &kDKPlatterAppliedStyleKey);
    if (!applied) {
        if (DKGlassTabBarUsesPinkMistGlass()) return @"粉雾玻璃开启但尚未装上，下一次布局补";
        return DKGlassTabBarUsesClear() ? @"清透开关开启但尚未装上，下一次布局补"
                                        : @"清透开关关闭 · 系统默认磨砂";
    }
    NSInteger raw = applied.integerValue;
    BOOL pinkMist = raw >= 100;
    UIUserInterfaceStyle style = (UIUserInterfaceStyle)(pinkMist ? raw - 100 : raw);
    UIColor *tint = pinkMist
        ? DKVideoPinkMistGlassTintColor(style == UIUserInterfaceStyleLight)
        : DKGlassTintForStyle(style);
    return [NSString stringWithFormat:@"已改写 · %@ · %@档 · 染色 %@",
            pinkMist ? @"粉雾玻璃（Clear）" : @"Clear",
            style == UIUserInterfaceStyleDark ? @"深色" : @"浅色",
            tint ? tint.description : @"(nil，浅色档)"];
}

#pragma mark - 深浅色

// 深浅色是唯一不能靠继承拿到的东西：抖音把 window.overrideUserInterfaceStyle 钉死为浅色
// （beta3 探针逐级实证），它的深色模式是自己换肤画出来的，压根不进 UIKit 的 trait，
// 所以沿视图树继承到的永远是浅色。
//
// UIWindowScene 的 trait 由系统直接下发，而 overrideUserInterfaceStyle 只存在于
// UIView / UIViewController / UIWindow 上——抖音没有 API 能盖住场景那一层，取它即得真值。
//
// 评论面板的玻璃同源，见 DKCommentGlass.xm 的 DKApplyGlassStyle。
//
// override 与染色分工明确：override 只管内容着色（标题模板图、拍摄图标靠 trait 取色），
// 玻璃材质归染色管——Clear 对 override 不敏感，实测给 platter 加 override 深色后中位亮度
// 157.9，等于没压暗；换成染色黑 30% 才是 99.8。
static UIUserInterfaceStyle gGlassStyle = UIUserInterfaceStyleUnspecified;
// 2.0.7：材质实际下发的档位。「模糊玻璃」（Regular）不再跟场景 trait 走，而跟底色极性 gInkStyle 走：
// 浅色模式下首页是黑视频、图标是白色，若材质仍跟系统浅色就会是一块白雾压白图标，几乎读不出来。
// 暗底页 → 深色磨砂 + 白图标（与旧版 DYKiller 的黑色模糊一致）；亮底页 → 浅色磨砂 + 黑图标。
// 清透 / 柔性粉雾 / 粉雾玻璃均有自己的染色口径，维持场景 trait。
static UIUserInterfaceStyle gGlassMaterialStyle = UIUserInterfaceStyleUnspecified;

static UIUserInterfaceStyle DKGlassMaterialStyleFor(UIUserInterfaceStyle sceneStyle) {
    if (DKGlassTabBarUsesMatte()) {
        return UIUserInterfaceStyleLight;
    }
    return sceneStyle;
}

static void DKGlassApplyStyle(UIUserInterfaceStyle style) API_AVAILABLE(ios(26.0)) {
    if (style == UIUserInterfaceStyleUnspecified) return;
    UIUserInterfaceStyle material = DKGlassMaterialStyleFor(style);
    if (style == gGlassStyle && material == gGlassMaterialStyle) return;
    gGlassStyle = style;
    gGlassMaterialStyle = material;

    if (gBar) {
        BOOL barTraitChanged = (gBar.overrideUserInterfaceStyle != material);
        gBar.overrideUserInterfaceStyle = material;
        if (barTraitChanged) {
            [gBar setNeedsLayout];
            [gBar layoutIfNeeded];
            if (gPlatter) DKGlassApplyPlatterGlass(gPlatter, style);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (gPlatter && gGlassStyle != UIUserInterfaceStyleUnspecified) {
                    DKGlassApplyPlatterGlass(gPlatter, gGlassStyle);
                }
            });
        }
    }
    if (gPlusKey) {
        BOOL matte = DKGlassTabBarUsesMatte();
        BOOL pinkMist = DKGlassTabBarUsesPinkMistGlass();
        BOOL lightBackdrop = (gInkStyle != UIUserInterfaceStyleUnspecified)
            ? (gInkStyle == UIUserInterfaceStyleLight)
            : (style == UIUserInterfaceStyleLight);
        gPlusKey.overrideUserInterfaceStyle = matte ? UIUserInterfaceStyleLight : material;
        gPlusKey.effect = matte ? nil : DKGlassMakeGlassEffect(material, YES);
        DKGlassSyncPlusMatteBackdrop(gPlusKey.contentView, matte);
        DKGlassSyncPlusPinkMistBackdrop(gPlusKey.contentView, pinkMist, lightBackdrop);
    }
    [gDouyinBar setNeedsLayout];
}

// 挂在场景上监听，系统一切深浅色即刻改；否则只能等抖音下次布局，就是 beta3 那种「切一下页才变」。
static void DKGlassObserveStyle(UIView *host) API_AVAILABLE(ios(26.0)) {
    UIWindowScene *scene = host.window.windowScene;
    if (!scene || scene == gObservedScene) return;
    gObservedScene = scene;
    [scene registerForTraitChanges:@[ UITraitUserInterfaceStyle.class ]
                       withHandler:^(__unused UIWindowScene *changed, __unused UITraitCollection *previous) {
        if (gBar) {
            DKGlassApplyStyle(DKPluginInterfaceStyle(gDouyinBar));
            DKPlaybackCleanRefresh();
        }
    }];
}

#pragma mark - 内容取色

// 内容的黑白极性跟【底色】走，不跟深浅色模式走：抖音首页在浅色模式下也是黑视频，消息页在
// 深色模式下是黑底——模式说不清底色。选中/未选中的区别交给浓度（100% / 60%），这样两种极性
// 下都保留切换指示，而不像出厂那样把「选中/未选中」当成「白/黑」两极用。
//
// 出厂两个色的来源（0.5.7-beta2 导出实证，见 docs/tab-bar-liquid-glass.md）：
// · SelectedContentView 里那份 _UITabButton 的 tintColor 是白——UIKit 没写它，沿视图树继承
//   到了 AWENormalModeTabBar.tintColor（抖音设的白），所以选中恒白、与深浅色无关。
// · ContentView 里那份是纯黑——UIKit 按我们下发的 override trait 取。
// 于是浅色模式下同一块玻璃上同时出现两种极性，深色模式下两者塌成同一个色。
//
// 选中透镜（_UITabSelectionView，CABackdropLayer）只取样背后内容（黑底页实测 #000000、
// 白底页浅灰），不提供任何对比度保证，指望它兜底是错的。
//
// 两个色最终由标题图自己携带（见 DKGlassTitleImage）：beta3 实测 tint 那条路走不通。
// 只管内容色。材质档（override 与 Clear 染色）仍归 DKGlassApplyStyle 按场景 trait 管。
static UIImage *DKGlassTitleImage(NSString *title, UIColor *color);

// 上一次分类过的宿主文字色，按指针比对做缓存——这是逐帧路径，指针没变就不必再解析一次。
static UIColor *gInkHostColor = nil;
static BOOL gInkHostIsLight = NO;
// 判定用到的宿主色描述，只给探针看。
static NSString *gInkSource = nil;
// 事件计数，只给探针看。beta3 就是因为只有快照没有事件，才要交叉比对两行才看出样本是过期的。
static NSUInteger gInkResolveCount = 0;    // 真正重新解析过宿主色的次数
static NSUInteger gInkApplyCount = 0;      // 档位真的变了、重渲染过标题图的次数
static NSUInteger gInkColorHits = 0;       // textColorChangedWithSelectedStatus: 命中次数
static NSUInteger gInkStatusHits = 0;      // tabbarStatusDidChanged:animated: 命中次数
// 已经写给拍摄图标的档位。按档位比对而不是按颜色比对：那是逐帧路径，UIColor 的相等性
// 一旦对不上就会每帧重写 tintColor，白白触发 tintColorDidChange。
static UIUserInterfaceStyle gPlusIconInkStyle = UIUserInterfaceStyleUnspecified;

// 未选中的浓度。实测：50% 在亮底只有 3.94:1 不达 AA、55% 是 4.68:1 卡线，
// 60% 两侧分别 6.69 / 5.59。不用系统 secondaryLabel——它浅色档是 #3C3C43 而非纯黑，
// 压在白页上只有 3.4:1。保留 alpha、底色取纯黑白，与 DKGlassInkTextColor 同一口径。
static const CGFloat kDKInkSecondaryAlpha = 0.60;

static UIColor *DKGlassInkColor(BOOL selected) {
    CGFloat white = (gInkStyle == UIUserInterfaceStyleDark) ? 1.0 : 0.0;
    return [UIColor colorWithWhite:white alpha:(selected ? 1.0 : kDKInkSecondaryAlpha)];
}

// 颜色改档与图标换样式共用；自定义图片保留原色。
static void DKGlassSyncPlusInk(void) {
    if (!gPlusIcon || DKPlusCurrentStyle() == DKPlusStyleCustom
        || gPlusIconInkStyle == gInkStyle) return;
    gPlusIconInkStyle = gInkStyle;
    gPlusIcon.tintColor = DKGlassInkColor(YES);
}

static UIColor *DKGlassItemInk(BOOL selected, DKGlassSelectedInk component) {
    if (selected && (gSelectedInk & component)) {
        return [UIColor colorWithRed:254.0 / 255.0 green:44.0 / 255.0 blue:85.0 / 255.0 alpha:1.0];
    }
    return DKGlassInkColor(selected);
}

static DKTabBarStyle DKGlassItemStyle(void) {
    DKTabBarStyle style = DKTabBarCurrentStyle();
    if ([NSUserDefaults.standardUserDefaults objectForKey:DKKeyDockShowText]) return style;
    if ((style == DKTabBarStyleIcon && (gSelectedInk & DKGlassSelectedInkTitle))
        || (style == DKTabBarStyleDefault && (gSelectedInk & DKGlassSelectedInkIcon))) return DKTabBarStyleIconText;
    return style;
}

static UIImage *DKGlassItemImage(NSString *tabID, NSString *title, BOOL selected);
static UIImage *DKGlassCircleImage(NSString *tabID);
static void DKGlassSyncFeedCaptionColors(void);

// 按当前极性与底栏样式重渲染每个 item 的两张图。就地改 image / selectedImage，不重建 items——
// 极性变化和切页是同一时刻，重建 items 会打断系统正在跑的透镜位移动画。
static void DKGlassApplyItemImages(void) {
    if (!gBar) return;
    [gBar.items enumerateObjectsUsingBlock:^(UITabBarItem *item, NSUInteger index, __unused BOOL *stop) {
        // 标题不另存一份：建 item 时就写进 accessibilityLabel 了，跟着 item 走不会失配。
        NSString *title = item.accessibilityLabel;
        if (title.length == 0) return;
        id tabID = index < gItemTabIDs.count ? gItemTabIDs[index] : nil;
        if (![tabID isKindOfClass:NSString.class]) tabID = nil;
        // 圆键显示选中项的图：文字样式也要换成图标。其余项不动，胶囊形变时保持原样。
        if (gCollapsed && item == gBar.selectedItem && DKTabBarHasIcon(tabID)) {
            item.image = item.selectedImage = DKGlassCircleImage(tabID);
            return;
        }
        item.image = DKGlassItemImage(tabID, title, NO);
        item.selectedImage = DKGlassItemImage(tabID, title, YES);
    }];
    DKGlassSyncFeedCaptionColors();
}

// 底色明暗只有抖音自己知道：它每页都重算自绘按钮的文字色（首页白、浅色消息 #161823、
// 深色消息白），那就是「这一页底色是什么」的现成答案，而且是抖音自己保证读得清的答案。
// 这条判据还能修一个 trait 修不了的偏差：抖音把 window 的 override 钉死为浅色、深色模式是
// 自己换肤画的、不进 UIKit trait，跟场景 trait 等于跟系统，抖音单独锁深色时会取错。
//
// 只取【选中】那颗按钮：未选中那颗可能是中灰或半透明，按明度分类会判错。
// 直接从抖音的按钮数组里找，不依赖 gItemButtons——那样取色就得排在 DKGlassSyncItems 之后，
// 而标题图要按极性渲染，必须先定极性。拍摄按钮的 validIndex 同样是 0，按 type 排除掉。
static UIColor *DKGlassHostTitleColor(NSArray *buttons, NSInteger selectedIndex) {
    for (id button in buttons) {
        UIView *view = [button isKindOfClass:UIView.class] ? button : nil;
        if (!view || view.isHidden || !view.superview) continue;
        if ([DKGlassValue(button, @"type") longLongValue] == kDKPlusButtonType) continue;
        if ([DKGlassValue(button, @"validIndex") integerValue] != selectedIndex) continue;
        id inner = DKGlassValue(button, @"innerView");
        return DKGlassValue(DKGlassValue(inner, @"label"), @"textColor");
    }
    return nil;
}

static UIUserInterfaceStyle DKGlassInkStyleFor(NSArray *buttons, NSInteger selectedIndex,
                                               UIUserInterfaceStyle fallback) {
    UIColor *host = DKGlassHostTitleColor(buttons, selectedIndex);
    if (!host) {
        gInkSource = @"宿主文字色取不到，回落场景 trait";
        return gInkStyle != UIUserInterfaceStyleUnspecified ? gInkStyle : fallback;
    }
    if (host == gInkHostColor) return gInkHostIsLight ? UIUserInterfaceStyleLight
                                                      : UIUserInterfaceStyleDark;

    // 宿主给的可能是动态色，按当前场景解析后才是真值。
    UIColor *resolved = [host resolvedColorWithTraitCollection:
        [UITraitCollection traitCollectionWithUserInterfaceStyle:fallback]];
    // 切页过渡里抖音会把文字整体淡出，那一帧的色不能用来判极性，保持上一次的结论。
    if (CGColorGetAlpha(resolved.CGColor) < 0.5) {
        gInkSource = [NSString stringWithFormat:@"样本 alpha 过低（%@），保持上次结论", resolved];
        return gInkStyle != UIUserInterfaceStyleUnspecified ? gInkStyle : fallback;
    }

    // 宿主用黑系文字 → 这一页底色偏亮 → 我们也用黑系。
    gInkHostColor = host;
    gInkHostIsLight = DKGlassColorIsInk(resolved);
    gInkSource = [NSString stringWithFormat:@"宿主文字色 %@", resolved];
    gInkResolveCount++;
    return gInkHostIsLight ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
}

// 与 DKGlassApplyStyle 同样的纪律：档位没变就什么都不做。
// 不写 tintColor / unselectedItemTintColor：0.5.7-beta4 导出实证前者对 AlwaysOriginal 的
// 标题图无效（浅色模式首页那份里未选中副本的 tintColor 是 trait 推出的黑，字却按我们烤进
// 图里的白 60% 渲染，实测 RGB 166 = 0.6×255 + 0.4×32），后者根本不被悬浮 provider 采纳。
static BOOL gSiriaiFillLight = NO;
static CGFloat gSiriaiFillSheen = 0.0;
static NSInteger gSiriaiAppliedPalette = -1;

static void DKGlassSyncSiriaiMinimumFillColorWithSheen(CGFloat sheen) {
    gSiriaiFillSheen = sheen;
    if (!gSiriaiMinimumFill) return;
    DKFeedDockLinePalette palette = DKFeedDockLinePaletteForPage(gSiriaiFillLight, sheen);
    BOOL fillChanged = gSiriaiAppliedPalette != (NSInteger)gSiriaiFillLight;
    CGColorRef currentRim = gSiriaiMinimumFill.borderColor;
    BOOL rimChanged = !currentRim || fabs(CGColorGetAlpha(currentRim) - palette.rimAlpha) > 0.0015;
    if (!fillChanged && !rimChanged) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (fillChanged) {
        gSiriaiMinimumFill.backgroundColor = [UIColor colorWithWhite:palette.fillWhite alpha:palette.fillAlpha].CGColor;
        gSiriaiAppliedPalette = (NSInteger)gSiriaiFillLight;
    }
    if (rimChanged) {
        CGColorRef rim = CGColorCreateCopyWithAlpha(UIColor.whiteColor.CGColor, palette.rimAlpha);
        if (rim) {
            gSiriaiMinimumFill.borderColor = rim;
            CGColorRelease(rim);
        }
    }
    [CATransaction commit];
}

static void DKGlassApplyInk(UIUserInterfaceStyle style) {
    // gBar 的判定放在记录档位之前：没底栏可写就不能把档位记下来，否则下次同档会被跳过。
    if (style == UIUserInterfaceStyleUnspecified || !gBar) return;
    BOOL lineOverLightPage = gInkHostColor ? gInkHostIsLight
        : (DKGlassTabBarUsesMatte() ? gGlassStyle : style) == UIUserInterfaceStyleLight;
    if (gSiriaiFillLight != lineOverLightPage) {
        gSiriaiFillLight = lineOverLightPage;
        DKGlassSyncSiriaiMinimumFillColorWithSheen(gSiriaiFillSheen);
    }
    NSInteger preference = DKPrefInteger(DKKeyGlassTabBarSelectedInk);
    DKGlassSelectedInk ink = (DKGlassSelectedInk)(preference >= 0 && preference <= 3 ? preference : 0);
    if (style == gInkStyle && ink == gSelectedInk) return;
    gSelectedInk = ink;
    gInkStyle = style;
    gInkApplyCount++;
    DKGlassApplyItemImages();
    DKGlassSyncPlusInk();
    // 模糊玻璃的材质档跟底色极性走（见 DKGlassMaterialStyleFor），极性变了顺手重写一次。
    if (@available(iOS 26.0, *)) {
        if (gGlassStyle != UIUserInterfaceStyleUnspecified) DKGlassApplyStyle(gGlassStyle);
    }
    if (gPlusKey && DKGlassTabBarUsesPinkMistGlass()) {
        DKGlassSyncPlusPinkMistBackdrop(gPlusKey.contentView, YES, style == UIUserInterfaceStyleLight);
    }
    if (gPlatter && (DKGlassTabBarUsesPinkMistGlass() || DKGlassTabBarUsesSakuraSelected())) {
        [gDouyinBar setNeedsLayout];
    }
}

NSString *DKGlassInkStatus(void) {
    if (gInkStyle == UIUserInterfaceStyleUnspecified) return @"未判定（功能关闭或尚未布局）";
    return [NSString stringWithFormat:
            @"底色%@ · 选中 %@ · 未选中 %@\n"
            @"                       依据：%@\n"
            @"                       事件：写色 %lu · 状态变 %lu · 重新解析 %lu · 改档 %lu",
            gInkStyle == UIUserInterfaceStyleDark ? @"偏暗（内容用白）" : @"偏亮（内容用黑）",
            DKGlassInkColor(YES), DKGlassInkColor(NO), gInkSource ?: @"(无)",
            (unsigned long)gInkColorHits, (unsigned long)gInkStatusHits,
            (unsigned long)gInkResolveCount, (unsigned long)gInkApplyCount];
}

#pragma mark - 标题图

// iOS 26 悬浮底栏按「图标在上、标签在下」排版，只给标题时图标槽空着、标题落到按钮底部；
// titlePositionAdjustment 属于旧版层叠布局，悬浮 provider 完全忽略（实测给到 -168 仍纹丝
// 不动）。故把标题渲染成模板图当图标用、标题置空，由系统把它当图标居中。
// 颜色直接烤进图里、走 AlwaysOriginal，不留给任何 tint API 决定：0.5.7-beta3 实测
// `unselectedItemTintColor` 不被悬浮 provider 采纳（截图逐像素量到未选中字仍是纯白
// L=0.965，而白 60% 压在 L=0.019 的胶囊上应为 L≈0.32），选中与未选中因此毫无区别。
// 两张图字形与字号完全相同，只有颜色和浓度不同，所以尺寸一致、胶囊宽度不会跳。
// 字重取 Semibold：玻璃胶囊上压着的内容要够重，太细在半透明底上会发糊。
static UIImage *DKGlassTitleImage(NSString *title, UIColor *color) {
    UIFont *font = [UIFont systemFontOfSize:kDKTitleFontSize weight:UIFontWeightSemibold];
    CGFloat width = [title sizeWithAttributes:@{ NSFontAttributeName: font }].width;
    if (width > kDKTitleMaxWidth) {
        CGFloat fontSize = MAX(kDKTitleMinFontSize, floor(kDKTitleFontSize * kDKTitleMaxWidth / width));
        font = [UIFont systemFontOfSize:fontSize weight:UIFontWeightSemibold];
    }
    NSDictionary *attributes = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: color
    };
    CGSize size = [title sizeWithAttributes:attributes];
    size.width = ceil(size.width);
    size.height = ceil(size.height);

    UIGraphicsImageRendererFormat *format = UIGraphicsImageRendererFormat.preferredFormat;
    format.opaque = NO;
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format]
        imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
            [title drawAtPoint:CGPointZero withAttributes:attributes];
        }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

// 「图标+文字」：图标在上、10pt 文字在下合成一张图，交给系统当图标居中；文字宽度同样受邻项间距限制。
static UIImage *DKGlassIconCaptionImage(UIImage *icon, NSString *title, UIColor *color) {
    CGFloat pitch = CGRectGetWidth(gBar.bounds) / MAX(1., (CGFloat)gItemButtons.count);
    CGFloat limit = MIN(kDKTitleMaxWidth, pitch > 24. ? pitch - 6. : kDKTitleMaxWidth);
    NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
    paragraph.alignment = NSTextAlignmentCenter;
    paragraph.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attributes = @{
        NSFontAttributeName: DKDockCaptionFont(title, limit),
        NSForegroundColorAttributeName: color,
        NSParagraphStyleAttributeName: paragraph
    };
    CGSize textSize = [title sizeWithAttributes:attributes];
    CGFloat side = kDKItemIconTextSide;
    CGFloat width = ceil(MAX(side, MIN(textSize.width, limit)));
    CGFloat textHeight = ceil(textSize.height);
    CGSize size = CGSizeMake(width, side + kDKItemIconTextGap + textHeight);

    UIGraphicsImageRendererFormat *format = UIGraphicsImageRendererFormat.preferredFormat;
    format.opaque = NO;
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format]
        imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
            [icon drawInRect:CGRectMake((width - side) / 2.0, 0, side, side)];
            [title drawWithRect:CGRectMake(0, side + kDKItemIconTextGap, width, textHeight)
                        options:NSStringDrawingUsesLineFragmentOrigin attributes:attributes context:nil];
        }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

// 按底栏样式出一张 item 图，颜色烤进图里（悬浮 provider 不采纳 tint）。表外 tabID 回落标题图。
static UIImage *DKGlassCircleImage(NSString *tabID) {
    CGFloat side = DKGlassItemStyle() == DKTabBarStyleIconText ? kDKItemIconTextSide : kDKItemIconSide;
    return [DKTabBarIconTemplate(tabID, YES, side)
        imageWithTintColor:DKGlassItemInk(YES, DKGlassSelectedInkIcon) renderingMode:UIImageRenderingModeAlwaysOriginal];
}

static UIImage *DKGlassItemImage(NSString *tabID, NSString *title, BOOL selected) {
    DKTabBarStyle style = DKGlassItemStyle();
    UIColor *titleColor = DKGlassItemInk(selected, DKGlassSelectedInkTitle);
    if (DKTabBarCollapseUsesFeedMotion(gHostSide) && style == DKTabBarStyleDefault) style = DKTabBarStyleIconText;
    if (style != DKTabBarStyleDefault && DKTabBarHasIcon(tabID)) {
        CGFloat side = style == DKTabBarStyleIcon ? kDKItemIconSide : kDKItemIconTextSide;
        UIImage *icon = [DKTabBarIconTemplate(tabID, selected, side)
            imageWithTintColor:DKGlassItemInk(selected, DKGlassSelectedInkIcon) renderingMode:UIImageRenderingModeAlwaysOriginal];
        return style == DKTabBarStyleIcon || DKTabBarCollapseUsesFeedMotion(gHostSide)
            ? icon : DKGlassIconCaptionImage(icon, title, titleColor);
    }
    return DKGlassTitleImage(title, titleColor);
}

#pragma mark - 拍摄图标

// 取抖音当前真实显示的拍摄图标。别的插件替换图标改的正是这个 image view，故天然跟随
//（UIButton 自己的 state image 也经 imageView 渲染，同样命中）。
static UIImage *DKGlassPlusSourceIcon(UIView *button) {
    for (UIView *subview in button.subviews) {
        if (![subview isKindOfClass:UIImageView.class]) continue;
        UIImage *image = ((UIImageView *)subview).image;
        if (image) return image;
    }
    return nil;
}

// 按 alpha 裁掉四周透明留白。抖音给的图是 75×49 而字形只有约 33×30，直接缩进圆键会小到看不清；
// 裁完再排版，换了图标也自适应，不必写死内缩。
static UIImage *DKGlassTrimTransparent(UIImage *image) {
    CGRect opaque = DKImageOpaquePixelRect(image);
    if (CGRectIsNull(opaque)) return image;   // 无位图或整张全透明，原样返回

    CGImageRef cropped = CGImageCreateWithImageInRect(image.CGImage, opaque);
    if (!cropped) return image;

    UIImage *result = [UIImage imageWithCGImage:cropped
                                          scale:image.scale
                                    orientation:image.imageOrientation];
    CGImageRelease(cropped);
    return result;
}

// 图标同样走模板图：抖音会随页面在白/黑两版图标间切换，只取 alpha 则两版形状一致，
// 着色跟内容极性走（见「内容取色」），黑视频上不会出现看不见的黑图标。
// 各档内缩按默认直径调定，「拍摄键大小」缩放圆键时同比例缩放。
CGFloat DKGlassPlusIconInset(void) {
    CGFloat inset = kDKPlusIconInset;
    switch (DKPlusCurrentStyle()) {
        case DKPlusStyleCustom: inset = kDKPlusIconCustomInset; break;
        case DKPlusStyleCamera:
        case DKPlusStyleBrand: inset = kDKPlusIconCameraInset; break;
        case DKPlusStyleDefault: break;
    }
    return inset * DKGlassSizeFactor(DKKeyGlassTabBarPlusSize) * DKDockScaleFactor() * DKDockHeightFactor();
}

// 拍摄圆键的图按「拍摄按钮」选项出：默认镜像抖音原图；新图标 / 新双色图标为照相机，
// 双色在机身下垫一层青红；自定义图片用用户的圆形图。
static void DKGlassSyncPlusIcon(UIView *button) {
    DKPlusStyle style = DKPlusCurrentStyle();
    if (style != gPlusStyleApplied) {
        gPlusStyleApplied = style;
        gPlusSourceIcon = nil;
        gPlusIconInkStyle = UIUserInterfaceStyleUnspecified;
    }
    BOOL brand = style == DKPlusStyleBrand;
    if (gPlusAccent.isHidden == brand) gPlusAccent.hidden = !brand;

    // 自定义图标是用户选的照片，两道加工都要跳过：模板化只取 alpha，会把彩色抹成单色块；
    // 圆形 alpha 已在裁剪时烘进图内，再裁一次透明包围盒会毁掉 3pt 均匀留边的前提。
    if (style == DKPlusStyleCustom) {
        UIImage *custom = DKPlusIconCustom();
        if (custom == gPlusSourceIcon) return;
        gPlusSourceIcon = custom;
        gPlusIcon.image = custom;
        return;
    }

    DKGlassSyncPlusInk();

    if (style == DKPlusStyleCamera || brand) {
        CGFloat side = CGRectGetWidth(gPlusIcon.bounds);
        UIImage *body = DKTabBarCameraTemplate(side);
        if (gPlusIcon.image != body) gPlusIcon.image = body;
        UIImage *accent = brand ? DKTabBarCameraAccent(side) : nil;
        if (gPlusAccent.image != accent) gPlusAccent.image = accent;
        gPlusSourceIcon = nil;
        return;
    }

    UIImage *source = DKGlassPlusSourceIcon(button);
    if (!source || source == gPlusSourceIcon) return;
    gPlusSourceIcon = source;
    gPlusIcon.image = [DKGlassTrimTransparent(source)
        imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

#pragma mark - 点击转发

@interface DKGlassTabBarProxy : NSObject <UITabBarDelegate, UITabBarControllerDelegate, UIGestureRecognizerDelegate>
- (void)plusKeyDidTap;
- (void)selectItemAtIndex:(NSUInteger)index;
- (void)forwardSelectionAtIndex:(NSUInteger)index;
@end

static BOOL DKGlassFeedHasNonRestState(void) {
    return gFeedCompact || gFeedFollowing || gSiriaiBreathing || fabs(gFeedProgress) > 1e-4
        || (DKGlassUsesTikTok() && gGlassTikTokSpringInit
            && DKTikTokSpringIsAnimating(&gGlassTikTokSpring, CACurrentMediaTime()))
        || (gFeedDisplayLink && !gFeedDisplayLink.paused);
}

// 零延迟点击识别器：保留 iOS 26 悬浮胶囊原生按压高光与透镜拖动手势（cancelsTouchesInView=NO），
// 在轻点离手瞬间即刻切页并同步展开紧凑底栏，消除原生 UITabBar 委托 0.2~0.3s 延迟。
@interface DKGlassFastTapRecognizer : UIGestureRecognizer
- (BOOL)consumeNativeSelection:(UITabBarItem *)item;
@end

static __weak DKGlassFastTapRecognizer *gFastTap;

@implementation DKGlassFastTapRecognizer {
    CGPoint _startInWindow;
    CFTimeInterval _startTime;
    DKTabBarTapDelivery *_delivery;
}

- (void)reset {
    [super reset];
    [_delivery beginItem:nil];
}

- (UITabBarItem *)itemAtTouch:(UITouch *)touch {
    UIView *platter = gPlatter;
    NSArray<UITabBarItem *> *items = gBar.items;
    CGFloat width = CGRectGetWidth(platter.bounds);
    CGPoint point = [touch locationInView:platter];
    if (!items.count || width <= 0 || !CGRectContainsPoint(CGRectInset(platter.bounds, -6, -10), point)) return nil;
    NSUInteger column = (NSUInteger)floor(MIN(0.9999, MAX(0.0, point.x / width)) * items.count);
    return items[gBar.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft
                 ? items.count - 1 - column : column];
}

- (BOOL)consumeNativeSelection:(UITabBarItem *)item {
    return !UIAccessibilityIsVoiceOverRunning() && !UIAccessibilityIsSwitchControlRunning()
        && [_delivery consumeNativeItem:item atTime:CACurrentMediaTime()];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    if (touches.count != 1 || self.numberOfTouches > 1 || UIAccessibilityIsVoiceOverRunning()
        || UIAccessibilityIsSwitchControlRunning()) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    UITouch *touch = touches.anyObject;
    _startInWindow = [touch locationInView:touch.window];
    _startTime = touch.timestamp;
    if (!_delivery) _delivery = [DKTabBarTapDelivery new];
    [_delivery beginItem:[self itemAtTouch:touch]];
    if (!_delivery.pressedItem) self.state = UIGestureRecognizerStateFailed;
}

- (BOOL)touchStayedWithinTap:(UITouch *)touch {
    CGPoint point = [touch locationInView:touch.window];
    CGFloat dx = point.x - _startInWindow.x, dy = point.y - _startInWindow.y;
    return hypot(dx, dy) <= 10.0 && !DKFeedDirectPanClaimsTouch(dx, dy);
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    UITouch *touch = touches.anyObject;
    if (!touch) return;
    if (![self touchStayedWithinTap:touch]) {
        [_delivery beginItem:nil];
        self.state = UIGestureRecognizerStateFailed;
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    UITouch *touch = touches.anyObject;
    UITabBarItem *item = _delivery.pressedItem;
    if (!item || !touch || gBarHost || touch.timestamp - _startTime > 0.38 ||
        ![self touchStayedWithinTap:touch] || item != [self itemAtTouch:touch]) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    BOOL forward = [_delivery finishAtTime:CACurrentMediaTime()];
    self.state = UIGestureRecognizerStateEnded;
    if (forward) [(DKGlassTabBarProxy *)gProxy selectItemAtIndex:[gBar.items indexOfObjectIdenticalTo:item]];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    self.state = UIGestureRecognizerStateCancelled;
}

@end

@implementation DKGlassTabBarProxy

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return otherGestureRecognizer != gDockDirectPan;
}

// 拍摄不是页面，走抖音自己的拍摄回调，传它自己的按钮。
- (void)plusKeyDidTap {
    if (DKTabBarCollapseUsesFeedMotion(gHostSide) && DKGlassFeedHasNonRestState()) {
        if (gFeedFollowing) DKTabBarCollapseResetFeedGesture();
        DKGlassTabBarSetFeedCompact(NO, YES);
    }
    UITabBarController *controller = DKGlassControllerForView(gPlusKey);
    SEL selector = NSSelectorFromString(kDKPlusClickSelector);
    if (controller && gPlusButton && [controller respondsToSelector:selector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, selector, gPlusButton);
    }
}

- (void)tabBar:(UITabBar *)tabBar didSelectItem:(UITabBarItem *)item {
    NSUInteger index = [tabBar.items indexOfObjectIdenticalTo:item];
    if (index == NSNotFound) return;
    if ([gFastTap consumeNativeSelection:item]) {
        NSUInteger current = gPendingTabIndex;
        if (current == NSNotFound) {
            UITabBarController *host = DKGlassControllerForView(gDouyinBar);
            if (host) current = [gItemKinds indexOfObject:@(host.selectedIndex)];
        }
        if (current < tabBar.items.count && tabBar.selectedItem != tabBar.items[current])
            tabBar.selectedItem = tabBar.items[current];
        return;
    }
    [self selectItemAtIndex:index];
}

static void DKGlassPulseNativeTabButtonAtIndex(NSUInteger index) {
    if (!gBar || index >= gBar.items.count) return;
    NSMutableArray<UIView *> *buttons = [NSMutableArray arrayWithCapacity:6];
    void (^collect)(UIView *, NSUInteger) = nil;
    __block __weak void (^weakCollect)(UIView *, NSUInteger) = nil;
    collect = ^(UIView *node, NSUInteger depth) {
        if (!node || depth == 0 || node.hidden || node.alpha < 0.05) return;
        NSString *cn = NSStringFromClass(node.class);
        if ([cn containsString:@"TabButton"] || [cn containsString:@"UITabBarButton"]) {
            [buttons addObject:node];
            return;
        }
        for (UIView *sub in node.subviews) {
            void (^fn)(UIView *, NSUInteger) = weakCollect;
            if (fn) fn(sub, depth - 1);
        }
    };
    weakCollect = collect;
    collect(gBar, 5);
    if (buttons.count == 0) return;
    [buttons sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGRect ra = [a convertRect:a.bounds toView:gBar];
        CGRect rb = [b convertRect:b.bounds toView:gBar];
        return CGRectGetMidX(ra) < CGRectGetMidX(rb) ? NSOrderedAscending : NSOrderedDescending;
    }];
    NSUInteger resolved = (gBar.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft && index < buttons.count)
        ? (buttons.count - 1 - index) : index;
    if (resolved < buttons.count) {
        DKInteractionPulseTabGlyph(buttons[resolved]);
    }
}

- (void)selectItemAtIndex:(NSUInteger)index {
    if (index >= gBar.items.count) return;
    NSUInteger priorIndex = (gPendingTabIndex != NSNotFound) ? gPendingTabIndex
        : (gBar.selectedItem ? [gBar.items indexOfObjectIdenticalTo:gBar.selectedItem] : NSNotFound);
    if (priorIndex == NSNotFound) {
        UITabBarController *host = DKGlassControllerForView(gDouyinBar);
        if (host) priorIndex = [gItemKinds indexOfObject:@(host.selectedIndex)];
    }
    gPendingTabIndex = index;
    gPendingTabDeadline = CACurrentMediaTime() + 0.42;
    UITabBarItem *item = gBar.items[index];
    if (gBar.selectedItem != item) gBar.selectedItem = item;
    DKGlassPulseNativeTabButtonAtIndex(index);
    if (priorIndex != NSNotFound && priorIndex != index) {
        DKInteractionNotifyBottomTabSwitch((NSInteger)priorIndex, (NSInteger)index);
    }
    DKGlassSyncFeedCaptionColors();
    if (DKTabBarCollapseUsesFeedMotion(gHostSide) && DKGlassFeedHasNonRestState()) {
        if (gFeedFollowing) DKTabBarCollapseResetFeedGesture();
        DKGlassTabBarSetFeedCompact(NO, YES);
    }
    [self forwardSelectionAtIndex:index];
}

- (void)tabBarController:(UITabBarController *)tabBarController
 didSelectViewController:(UIViewController *)viewController {
    DKGlassSyncFeedCaptionColors();
    [self forwardSelectionAtIndex:[tabBarController.viewControllers indexOfObjectIdenticalTo:viewController]];
}

// 从抖音底栏取控制器：玻璃底栏向上会先遇到 gBarHost。
- (void)forwardSelectionAtIndex:(NSUInteger)index {
    UITabBarController *controller = gDouyinBar ? DKGlassControllerForView(gDouyinBar) : nil;
    if (!controller || index == NSNotFound || index >= gItemButtons.count) return;

    id button = gItemButtons[index];
    // 切页必须走抖音自己的按钮点击回调。直接写 selectedIndex 会被它的 override 吞掉——
    // 实测底栏选中态变了、抖音的 selectedIndex 仍是 0、页面也没换，只是「看着切了」。
    // 连手势一并原样回传，抖音据此构造点击上下文，与真实点按走完全相同的路径。
    SEL selector = NSSelectorFromString(kDKTabClickSelector);
    if ([controller respondsToSelector:selector]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(controller, selector, button,
                                                  DKGlassValue(button, @"singleTapGes"));
    }
}

@end

#pragma mark - 未读角标镜像

// 读抖音按钮当前的角标。走子视图扫描而不是 badge / badgeContainerView 属性：那两个 getter
// 可能懒建对象，而这里是逐帧路径，只读不建才安全。
static NSString *DKGlassBadgeValue(id button) {
    if (![button isKindOfClass:UIView.class]) return nil;

    UIView *badge = nil;
    for (UIView *container in ((UIView *)button).subviews) {
        if (![NSStringFromClass(container.class) isEqualToString:kDKBadgeContainerClass]
            || container.isHidden || container.alpha < 0.01) {
            continue;
        }
        for (UIView *candidate in container.subviews) {
            // 尺寸也要判：抖音会把角标留在树里收成零尺寸，那不算「有角标」。
            if ([NSStringFromClass(candidate.class) isEqualToString:kDKBadgeClass]
                && !candidate.isHidden && candidate.alpha >= 0.01
                && !CGRectIsEmpty(candidate.bounds)) {
                badge = candidate;
                break;
            }
        }
        if (badge) break;
    }
    if (!badge) return nil;

    NSString *text = DKGlassValue(badge, @"badgeText");
    if (text.length > 0) return text;                      // 抖音自己给的文案，如 "99+"
    unsigned long long count = [DKGlassValue(badge, @"badgeNumber") unsignedLongLongValue];
    if (count > 0) return @(count).stringValue;
    return @"";                                            // 有角标但无数字 → 纯红点
}

// badgeValue 交给系统渲染即得 iOS 26 悬浮胶囊里的原生红点，badgeColor 留 nil 用系统默认色。
// 圆键上的系统角标始终隐藏（见 DKGlassPlaceCollapsePlatter），未读红点按设置显示。
static NSHashTable<UIView *> *gCachedNativeBadges = nil;
static NSString *gCachedBadgeScanSig = nil;
static __weak UITabBar *gCachedBadgeBar = nil;
static CGFloat gLastAppliedBadgeAlpha = -1.0;
static BOOL gCachedHideDotPref = NO;
static BOOL gCachedPhysicsEnabled = YES;
static BOOL gCachedVelocityAdaptive = NO;

static void DKGlassCollectNativeBadgeSubviews(UIView *root, NSUInteger depth) {
    if (!root || depth > 7) return;
    for (UIView *sub in root.subviews) {
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"Badge"]) {
            [gCachedNativeBadges addObject:sub];
            continue;
        }
        DKGlassCollectNativeBadgeSubviews(sub, depth + 1);
    }
}

// 120Hz 运动帧仅遍历已缓存的角标节点并按阈值跳过无变化帧，纯 CALayer.opacity 避免每帧隐藏切换与 UIKit 布局失效。
static void DKGlassApplyCachedBadgeAlpha(CGFloat badgeAlpha, BOOL force) {
    if (!gCachedNativeBadges || gCachedNativeBadges.count == 0) return;
    if (!force && fabs(badgeAlpha - gLastAppliedBadgeAlpha) < 0.004) return;
    gLastAppliedBadgeAlpha = badgeAlpha;
    float op = (float)fmax(0.0, fmin(1.0, badgeAlpha));
    for (UIView *sub in gCachedNativeBadges.allObjects) {
        if (sub.isHidden) sub.hidden = NO;
        CALayer *layer = sub.layer;
        [layer removeAnimationForKey:@"position"];
        [layer removeAnimationForKey:@"bounds"];
        if (fabsf(layer.opacity - op) > 0.004f) layer.opacity = op;
    }
}

static void DKGlassRefreshMotionPrefsCache(void) {
    gCachedHideDotPref = DKPrefBool(DKKeyGlassTabBarCollapseHideDot);
    gCachedPhysicsEnabled = DKDockPhysicsEnabled();
    gCachedVelocityAdaptive = DKPrefBool(DKKeyDockVelocityAdaptiveSpeed);
    gSiriaiHidesLine = DKPrefBool(DKKeySiriaiHideLine);
}

static void DKGlassSyncBadges(void) {
    DKGlassRefreshMotionPrefsCache();
    NSUInteger count = MIN(gItemButtons.count, gBar.items.count);
    __block BOOL unread = NO;
    BOOL prefHideDot = gCachedHideDotPref;
    BOOL feedCollapsedNow = gFeedCompact || (DKTabBarCollapseUsesFeedMotion(gHostSide) && gFeedProgress >= 0.55);
    BOOL hideCompactBadge = (feedCollapsedNow || gCollapsed || gCollapseDot != nil) && prefHideDot;
    __block BOOL anyItemBadgeMutated = NO;
    NSMutableString *sig = [NSMutableString stringWithFormat:@"%lu:", (unsigned long)count];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        for (NSUInteger i = 0; i < count; i++) {
            UITabBarItem *item = gBar.items[i];
            NSString *value = DKGlassBadgeValue(gItemButtons[i]);
            unread = unread || value != nil;
            // 仅在 iOS 圆形收缩（gCollapsed）时清空系统 badgeValue；TikTok/SiriAI 收缩态保留 item.badgeValue，
            // 由 DKGlassApplyCachedBadgeAlpha 纯透明度淡隐淡显，彻底消除切入消息页或展开底栏时重建 _UIBarBadgeView 引起的红点跳动！
            if (gCollapsed && prefHideDot) value = nil;
            NSString *current = item.badgeValue;
            if (current != value && ![current isEqualToString:value]) {
                item.badgeValue = value;
                anyItemBadgeMutated = YES;
            }
            [sig appendFormat:@"%@|", value ?: @"~"];
        }
        if (gBar) {
            if (anyItemBadgeMutated) {
                [gBar setNeedsLayout];
                [gBar layoutIfNeeded];
            }
            if (!gCachedNativeBadges || gCachedBadgeBar != gBar || anyItemBadgeMutated || ![sig isEqualToString:gCachedBadgeScanSig]
                || (unread && gCachedNativeBadges.count == 0)) {
                if (!gCachedNativeBadges) gCachedNativeBadges = [NSHashTable weakObjectsHashTable];
                else [gCachedNativeBadges removeAllObjects];
                DKGlassCollectNativeBadgeSubviews(gBar, 0);
                gCachedBadgeScanSig = [sig copy];
                gCachedBadgeBar = gBar;
            }
            BOOL tikTokAnimating = DKGlassUsesTikTok() && gGlassTikTokOwned
                && ([gBar.layer animationForKey:kDKGlassTikTokBarAnimKey] != nil);
            if (!tikTokAnimating) {
                CGFloat badgeAlpha = 1.0;
                if (gCollapsed && prefHideDot) {
                    badgeAlpha = 0.0;
                } else if (DKGlassUsesTikTok() && prefHideDot) {
                    badgeAlpha = gFeedCompact ? 0.0 : 1.0;
                } else if (DKTabBarCollapseUsesFeedMotion(gHostSide) && prefHideDot) {
                    badgeAlpha = (CGFloat)(1.0 - DKSiriaiSmoothstep(0.12, 0.48, gFeedProgress));
                }
                DKGlassApplyCachedBadgeAlpha(badgeAlpha, YES);
            }
        }
        gCollapseDot.backgroundColor = [UIColor.systemRedColor resolvedColorWithTraitCollection:gBar.traitCollection];
        gCollapseDot.hidden = !unread || hideCompactBadge;
    }];
    [CATransaction commit];
}

#pragma mark - 内容镜像

// 控制器管理的 UITabBar 不允许直接写 items，走占位页面；占位页不显示内容、不接收触摸。
static void DKGlassInstallItems(NSArray<UITabBarItem *> *items) {
    if (!gBarHost) {
        [UIView performWithoutAnimation:^{
            gBar.items = items;
        }];
        return;
    }
    NSMutableArray<UIViewController *> *pages = [NSMutableArray arrayWithCapacity:items.count];
    for (UITabBarItem *item in items) {
        UIViewController *page = [[UIViewController alloc] init];
        page.tabBarItem = item;
        page.view.userInteractionEnabled = NO;
        [pages addObject:page];
    }
    gBarHost.viewControllers = pages;
}

static void DKGlassSyncSelection(UITabBarController *controller) {
    NSUInteger current = [gItemKinds indexOfObject:@((NSInteger)controller.selectedIndex)];
    if (current != NSNotFound && current < gBar.items.count) {
        if (gPendingTabIndex == current || CACurrentMediaTime() >= gPendingTabDeadline) {
            gPendingTabIndex = NSNotFound;
        }
        if (gBarHost) {
            if (gBarHost.selectedIndex != current) {
                gBarHost.selectedIndex = current;
                if (gCollapsed) DKGlassApplyItemImages();
                else DKGlassSyncFeedCaptionColors();
            }
        } else if (gPendingTabIndex == NSNotFound) {
            UITabBarItem *item = gBar.items[current];
            if (gBar.selectedItem != item) {
                gBar.selectedItem = item;
                DKGlassSyncFeedCaptionColors();
            }
        }
    }
}

// 抖音的按钮数组本身就是视觉顺序，直接照抄；拍摄入口按 type 认出来单独交给圆键，
// 其余按 validIndex 映射到 tab。
//
// 分两段走：先用一轮廉价循环算出内容签名，签名没变就不碰 items。渲染标题图并不便宜，
// 而这个函数每次底栏布局都会跑一遍。返回值表示 items 是否真的重建过。
static BOOL DKGlassSyncItems(UITabBarController *controller, NSArray *buttons) {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *kinds = [NSMutableArray array];
    NSMutableArray *mirrored = [NSMutableArray array];
    NSMutableArray *tabIDs = [NSMutableArray array];
    // 底栏样式进签名：换样式即重建 items、重新出图。
    NSMutableString *signature = [NSMutableString stringWithFormat:@"style%ld|", (long)DKTabBarCurrentStyle()];
    if (DKPrefBool(DKKeyDockShowText)) [signature appendFormat:@"%@|%.0f|", UIApplication.sharedApplication.preferredContentSizeCategory, gBar.bounds.size.width];
    UIView *plus = nil;

    for (id button in buttons) {
        UIView *view = [button isKindOfClass:UIView.class] ? button : nil;
        // 源按钮的 opacity 会被本功能置零，不能作为存在性信号；显隐与父视图关系保留原始语义。
        if (!view || view.isHidden || !view.superview) continue;

        if ([DKGlassValue(button, @"type") longLongValue] == kDKPlusButtonType) {
            plus = view;
            continue;                  // 拍摄不进胶囊，见 DKGlassMakePlusKey
        }

        NSString *title = DKGlassButtonTitle(button);
        NSInteger kind = [DKGlassValue(button, @"validIndex") integerValue];
        NSString *tabID = DKTabBarButtonTabID(button);
        if (DKPrefBool(DKKeyDockShowText)) title = DKNativeDockCaption(tabID, DKPrefInteger(DKKeyDockLanguage), title);
        if (title.length == 0) continue;
        [titles addObject:title];
        [kinds addObject:@(kind)];
        [mirrored addObject:button];
        [tabIDs addObject:tabID ?: (id)NSNull.null];
        // tabID 与图标变体一并进签名：映射表就绪或用户切换单页图标样式时立即重建并出图。
        [signature appendFormat:@"%@:%ld:%@:%ld|", title, (long)kind, tabID ?: @"-", (long)DKTabBarIconStyleForTabID(tabID)];
    }

    gPlusButton = plus;

    if (mirrored.count == 0) return NO;
    // 按钮引用每次都刷新：抖音可能重建出标题相同的新按钮，签名察觉不到，
    // 拿着旧对象转发点击就会落空。items 与它同序等长，只在签名变化时才重建。
    gItemButtons = mirrored;

    BOOL rebuilt = ![signature isEqualToString:gSignature];
    if (rebuilt) {
        NSMutableArray<UITabBarItem *> *items = [NSMutableArray arrayWithCapacity:titles.count];
        [titles enumerateObjectsUsingBlock:^(NSString *title, NSUInteger index, __unused BOOL *stop) {
            // 标题走 image 槽（见 DKGlassTitleImage），title 置空，否则系统还会再排一行标签。
            // 图交给 DKGlassApplyItemImages 按极性统一渲染，选中与未选中各一张。
            UITabBarItem *item = [[UITabBarItem alloc] initWithTitle:nil image:nil
                                                                 tag:(NSInteger)index];
            item.accessibilityLabel = title;   // 标题不再是文字，旁白与探针都靠它认人
            [items addObject:item];
        }];
        DKGlassInstallItems(items);
        gItemKinds = kinds;
        gItemTabIDs = tabIDs;
        gSignature = [signature copy];
        DKGlassApplyItemImages();
    }

    DKGlassSyncSelection(controller);

    DKGlassSyncBadges();
    return rebuilt;
}

// 其他插件（DYYY 等）改标题、隐红点都发生在按钮的子视图里，而 UIKit 的布局遍历是父先子后，
// 抖音底栏那一轮读到的必然是它们改写前的旧值；改标题本身又不会让底栏重新布局，不补这一次
// 就会一直停在旧内容。
//
// 延到主队列再读，而不是在子视图的 hook 里直接读：谁的 hook 在外层取决于插件加载顺序，
// 只有等整轮布局结束才保证读到最终值。gPendingMirror 让一轮布局最多排一次。
// 区分「物理/淡出时钟仍在运行」与「可见 Dock 主体运动期间仍需延后布局维护」：
// 端点不可见尾部或 SiriAI 短线淡出不应长期阻断文字重测、角标同步与相邻页预热。
static BOOL DKGlassFeedPhysicsActive(void) {
    if (DKGlassUsesTikTok()) {
        return gDockDirectDragActive
            || (gGlassTikTokSpringInit && DKTikTokSpringIsAnimating(&gGlassTikTokSpring, CACurrentMediaTime()));
    }
    return DKTabBarCollapseUsesFeedMotion(gHostSide)
        && (gFeedFollowing || (gFeedDisplayLink && !gFeedDisplayLink.paused));
}

static BOOL DKGlassFeedMotionDefersLayout(void) {
    if (DKGlassUsesTikTok()) {
        return DKGlassFeedPhysicsActive();
    }
    return DKTabBarCollapseUsesFeedMotion(gHostSide)
        && (gFeedFollowing
            || (gFeedDisplayLink && !gFeedDisplayLink.paused && DKDockMotionDefersLayout(&gDockMotion)));
}

BOOL DKGlassTabBarFeedMotionBusy(void) {
    if (DKInstagramBottomDockActive()) {
        return DKInstagramDockMotionBusy();
    }
    return DKGlassFeedMotionDefersLayout();
}

static BOOL DKGlassDeferHostLayout(void) {
    UITableView *table = gPagingFeedTable;
    return DKGlassFeedMotionDefersLayout()
        || DKTabBarCollapseHasActiveFeedPan()
        || (table && table.window == gDouyinBar.window
            && (table.dragging || table.decelerating || DKVideoSwitchSpeedIsAnimatingTable(table)));
}

void DKGlassTabBarSetFeedPaging(UITableView *table, BOOL paging) {
    if (paging) {
        gPagingFeedTable = table;
    } else if (table == gPagingFeedTable) {
        gPagingFeedTable = nil;
        if (gFeedMotionDeferredUpdate && !DKGlassFeedMotionDefersLayout()) [gDouyinBar setNeedsLayout];
    }
}

static BOOL gPendingMirror = NO;

// 同栏位二级导航 push/pop（如左滑进入或右滑退出作者个人主页 AWEUserDetailViewControllerV2）期间，
// 锁定底栏已生效的材质深浅色与图标/文字极性，严禁抖音过渡期改写主题或标签颜色引发底栏闪烁变色；
// 并在转场完成或取消回到根页后自动在单次无动画事务内重对齐。
static void DKGlassUpdate(AWENormalModeTabBar *douyinBar) API_AVAILABLE(ios(26.0));

static void DKGlassObserveNestedTransitionCompletion(UITabBarController *controller, AWENormalModeTabBar *bar) {
    if (!controller || !bar) return;
    UIViewController *sel = controller.selectedViewController;
    id<UIViewControllerTransitionCoordinator> transition =
        sel.transitionCoordinator ?: controller.transitionCoordinator;
    if (!transition || !transition.isAnimated) return;
    static __weak id<UIViewControllerTransitionCoordinator> sPendingTransition = nil;
    if (sPendingTransition == transition) return;
    sPendingTransition = transition;
    __weak id<UIViewControllerTransitionCoordinator> current = transition;
    __weak AWENormalModeTabBar *weakBar = bar;
    BOOL registered = [transition animateAlongsideTransition:nil completion:^(__unused id<UIViewControllerTransitionCoordinatorContext> ctx) {
        if (current != sPendingTransition) return;
        sPendingTransition = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            AWENormalModeTabBar *strongBar = weakBar;
            if (!strongBar || strongBar != gDouyinBar || !DKGlassTabBarActive()) return;
            if (@available(iOS 26.0, *)) {
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                [UIView performWithoutAnimation:^{
                    DKGlassUpdate(strongBar);
                }];
                [CATransaction commit];
            }
        });
    }];
    if (!registered) sPendingTransition = nil;
}

static BOOL DKGlassIsSameTabNestedPushOrPop(UITabBarController *controller) {
    if (!controller) return NO;
    UIViewController *sel = controller.selectedViewController;
    if ([sel isKindOfClass:UINavigationController.class]) {
        UINavigationController *nav = (UINavigationController *)sel;
        if (nav.viewControllers.count > 1 || nav.transitionCoordinator != nil) {
            DKGlassObserveNestedTransitionCompletion(controller, gDouyinBar);
            return YES;
        }
    }
    if (controller.transitionCoordinator != nil) {
        DKGlassObserveNestedTransitionCompletion(controller, gDouyinBar);
        return YES;
    }
    return NO;
}

static UIUserInterfaceStyle DKGlassResolvedTargetStyle(UITabBarController *controller, AWENormalModeTabBar *bar) {
    if (gGlassStyle != UIUserInterfaceStyleUnspecified && DKGlassIsSameTabNestedPushOrPop(controller)) {
        return gGlassStyle;
    }
    return DKPluginInterfaceStyle(bar);
}

static UIUserInterfaceStyle DKGlassResolvedTargetInkStyle(UITabBarController *controller, NSArray *buttons) {
    if (DKGlassTabBarUsesMatte()) return UIUserInterfaceStyleLight;
    UIUserInterfaceStyle pluginStyle = DKGlassResolvedTargetStyle(controller, gDouyinBar);
    if (!DKGlassTabBarUsesClear() && !DKGlassTabBarUsesPinkMistGlass()) {
        return pluginStyle;
    }
    if (gInkStyle != UIUserInterfaceStyleUnspecified && DKGlassIsSameTabNestedPushOrPop(controller)) {
        return gInkStyle;
    }
    // 「跟随系统」且系统为暗色时，全部页面（含原生个人主页与原生消息页）统一为暗色外观，
    // 不再读取抖音隐藏浅色按钮的黑色标题导致底栏胶囊图标变黑发灰。
    if (pluginStyle == UIUserInterfaceStyleDark && !DKAppearanceFollowsDouyin()) {
        return UIUserInterfaceStyleDark;
    }
    return DKGlassInkStyleFor(buttons, (NSInteger)controller.selectedIndex, pluginStyle);
}

static void DKGlassScheduleMirror(void) {
    if (!gBar) return;
    if (DKGlassDeferHostLayout()) {
        gFeedMotionDeferredUpdate = YES;
        return;
    }
    if (gPendingMirror) return;
    gPendingMirror = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gPendingMirror = NO;
        if (DKGlassDeferHostLayout()) {
            gFeedMotionDeferredUpdate = YES;
            return;
        }
        AWENormalModeTabBar *bar = gDouyinBar;
        UITabBarController *controller = bar ? DKGlassControllerForView(bar) : nil;
        if (!gBar || !controller) return;
        // 内容没变时纯空转；变了才重建 items，并要求底栏重排一次几何——胶囊宽度归 UIKit 算，
        // 圆键位置得跟着它走。签名收敛后不再标脏，不会形成布局环。
        // 取色排在同步之前：标题图要按极性渲染，极性得先定下来。
        NSArray *buttons = DKGlassValue(bar, @"tabBarButtons");
        DKGlassApplyInk(DKGlassResolvedTargetInkStyle(controller, buttons));
        if (DKGlassSyncItems(controller, buttons)) [bar setNeedsLayout];
    });
}

#pragma mark - 拍摄圆键

// interactive 是 iOS 26 玻璃自带的触摸反馈（按压形变），不需要我们画任何东西；
// capsuleConfiguration 作用在正方形 frame 上即为正圆。
// 触发用铺满的透明 UIButton：touchUpInside 同时满足「轻点触发」与「长按后松手仍触发」。
// 材质与胶囊同为 Clear（见 DKGlassMakeGlassEffect）——胶囊清透了圆键必须跟上，
// 否则又是「胶囊清透、圆键磨砂」的割裂。
static UIVisualEffectView *DKGlassMakePlusKey(id target) API_AVAILABLE(ios(26.0)) {
    UIVisualEffectView *key =
        [[UIVisualEffectView alloc] initWithEffect:DKGlassMakeGlassEffect(gGlassStyle, YES)];
    key.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];

    gPlusAccent = [[UIImageView alloc] init];
    gPlusAccent.contentMode = UIViewContentModeScaleAspectFit;
    gPlusAccent.hidden = YES;
    [key.contentView addSubview:gPlusAccent];

    gPlusIcon = [[UIImageView alloc] init];
    gPlusIcon.contentMode = UIViewContentModeScaleAspectFit;
    [key.contentView addSubview:gPlusIcon];

    gPlusHit = [UIButton buttonWithType:UIButtonTypeCustom];
    [gPlusHit addTarget:target action:@selector(plusKeyDidTap)
       forControlEvents:UIControlEventTouchUpInside];
    [key.contentView addSubview:gPlusHit];
    return key;
}

static UIView *DKGlassFindKind(UIView *root, Class cls) {
    for (UIView *subview in root.subviews) {
        if ([subview isKindOfClass:cls]) return subview;
        UIView *found = DKGlassFindKind(subview, cls);
        if (found) return found;
    }
    return nil;
}

@interface DKFeedDockItemView : NSObject
@property (nonatomic, weak) CALayer *buttonLayer;
@property (nonatomic, weak) UIImageView *icon;
@property (nonatomic, strong) UILabel *caption;
@property (nonatomic, assign) NSUInteger itemIndex;
@property (nonatomic) CGFloat iconMidY, iconHalfHeight, gripX, layoutX;
@end

@implementation DKFeedDockItemView
@end

static NSArray<DKFeedDockItemView *> *gFeedDockItems = nil;
static char kDKFeedDockItemKey;

static void DKGlassSyncFeedCaptionColors(void) {
    if (!gBar || gFeedDockItems.count == 0) return;
    NSArray<UITabBarItem *> *items = gBar.items;
    UITabBarItem *selectedItem = gBar.selectedItem;
    for (DKFeedDockItemView *part in gFeedDockItems) {
        UILabel *caption = part.caption;
        if (!caption || caption.hidden || part.itemIndex >= items.count) continue;
        UIColor *ink = DKGlassItemInk(items[part.itemIndex] == selectedItem, DKGlassSelectedInkTitle);
        if (![caption.textColor isEqual:ink]) caption.textColor = ink;
    }
}

static Class DKGlassPlatterClass(void) {
    static Class platterClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ platterClass = NSClassFromString(kDKPlatterClass); });
    return platterClass;
}

// 控制器管理的 UITabBar 有胶囊与收缩两块底板，都是底板类。收缩底板恒为正方形；
// 胶囊在控制器还没有页面时宽度为 0，不能按宽度区分。
static BOOL DKGlassIsCollapseShape(UIView *platter) {
    CGSize size = platter.bounds.size;
    return size.width == size.height;
}

static UIView *DKGlassFindPlatter(UIView *root) {
    Class platterClass = DKGlassPlatterClass();
    if (!platterClass) return nil;
    UIView *first = DKGlassFindKind(root, platterClass);
    for (UIView *sibling in first.superview.subviews) {
        if ([sibling isKindOfClass:platterClass] && !DKGlassIsCollapseShape(sibling)) return sibling;
    }
    return first;
}

static UIView *DKGlassFindCollapsePlatter(void) {
    if (gCollapsePlatter) return gCollapsePlatter;
    Class platterClass = DKGlassPlatterClass();
    if (!platterClass || !gBarHost || !gPlatter) return nil;
    for (UIView *sibling in gPlatter.superview.subviews) {
        if (sibling != gPlatter && [sibling isKindOfClass:platterClass] && DKGlassIsCollapseShape(sibling)) {
            return sibling;
        }
    }
    return nil;
}

#pragma mark - 几何

// 悬浮胶囊的几何口径（40.7.0 / iOS 27 实测，见 docs/tab-bar-removal.md）：
// · 胶囊宽 = min(自然宽, UITabBar 宽 − 2×内缩)，在 UITabBar 内居中。内缩是 UIKit 内部常量，没有 API。
// · 每颗 _UITabButton 宽 b、首颗距胶囊左缘 pad；自然排布时相邻间距为 b − 2·pad，压缩时间距线性收窄。
// 这些量都从实物上量，量到之前用兜底值。
typedef struct {
    CGFloat buttonWidth;   // b
    CGFloat buttonPad;     // pad
    CGFloat height;        // 胶囊高（缩放前），即圆键的默认直径
    CGFloat top;           // 胶囊在 UITabBar 内的 y
    CGFloat inset;         // UITabBar 左右到胶囊的内缩
} DKGlassMetrics;

static const DKGlassMetrics kDKGlassFallbackMetrics = {
    kDKTabButtonFallbackWidth, kDKTabButtonFallbackPad, kDKPlatterFallbackHeight, 0.0, kDKPlatterFallbackInset
};
static DKGlassMetrics gMetrics = kDKGlassFallbackMetrics;

CGFloat DKGlassTabBarFallbackMacroDockTopInWindow(UIWindow *window) {
    if (!window) return NAN;
    if (DKInstagramBottomDockActive()) {
        return DKInstagramDockFallbackMacroTopInWindow(window);
    }
    if (!DKGlassTabBarActive() || gNativeCoverActive) return NAN;
    if (gDouyinBar && DKSmartCleanChromeIsHidden(gDouyinBar)) return NAN;
    if (DKTabBarCollapseCurrentSide() == gHostSide
        && (DKTabBarCollapseUsesFeedMotion(gHostSide) || !gCollapsed)
        && gDouyinBar && gDouyinBar.window == window
        && gBar && gBar.window == window
        && gCapsuleBar == gDouyinBar && !CGRectIsEmpty(gCapsuleFrame)) {
        return CGRectGetMinY([gDouyinBar convertRect:DKGlassFeedLayoutOutline() toView:window]);
    }
    // 冷启动确定性几何回退：无后台刚打开抖音首帧，首批视频 Cell 入屏排版可能早于 AWENormalModeTabBar 首次
    // layoutSubviews（此时 gBar 或 gCapsuleFrame 尚未生成）。直接按窗口/底栏几何与用户胶囊高度设置推导展开态顶边，
    // 确保冷启动第 1~3 条视频首帧即精确避让底栏，绝不发生文案与玩同款唱片压进底栏！
    CGFloat winW = CGRectGetWidth(window.bounds), winH = CGRectGetHeight(window.bounds);
    if (winW <= 0.0 || winH <= 200.0 || winW >= winH) return NAN;
    CGFloat barMinY = NAN;
    if (gDouyinBar && gDouyinBar.window == window && CGRectGetHeight(gDouyinBar.bounds) >= 48.0) {
        barMinY = CGRectGetMinY([gDouyinBar convertRect:gDouyinBar.bounds toView:window]);
    }
    if (!isfinite(barMinY) || barMinY <= 80.0 || barMinY >= winH) {
        CGFloat safeBottom = window.safeAreaInsets.bottom;
        if (safeBottom <= 0.0 && winH >= 800.0) safeBottom = 34.0;
        barMinY = winH - (49.0 + safeBottom);
    }
    CGFloat capsuleScaleY = DKGlassSizeFactor(DKKeyGlassTabBarCapsuleHeight) * DKDockScaleFactor() * DKDockHeightFactor();
    CGFloat baseBottomInBar = gMetrics.top + (gMetrics.height > 10.0 ? gMetrics.height : kDKPlatterFallbackHeight);
    CGFloat capH = (gMetrics.height > 10.0 ? gMetrics.height : kDKPlatterFallbackHeight) * capsuleScaleY;
    return barMinY + (baseBottomInBar - capH);
}


// 量这些值时抖音底栏的宽度；宽度变了全部作废，重新量。
static CGFloat gMetricsBarWidth = 0.0;
// 最近一次布局的读数，只给探针看。
static NSUInteger gGeometryCount = 0;
static NSUInteger gGeometryReference = 0;
static CGFloat gGeometryTarget = 0.0;
static CGFloat gGeometryMeasured = 0.0;
static BOOL gInsetMeasured = NO;

static void DKGlassCollectTabButtons(UIView *root, Class buttonClass, NSMutableArray<UIView *> *result) {
    for (UIView *subview in root.subviews) {
        if (subview.class == buttonClass) [result addObject:subview];
        else DKGlassCollectTabButtons(subview, buttonClass, result);
    }
}

static BOOL DKGlassMetricChanged(CGFloat a, CGFloat b) {
    return fabs(a - b) > 0.5;
}

// 从 platter 实物量出各项；返回 YES 表示有量变了，需要按新值重算一轮。
// 胶囊里每颗按钮画两份（选中 / 未选中），frame 相同，取 minX 最小与次小的两个不同值即可。
// 内缩只在压缩态量：此时胶囊两侧各让出一个内缩；自然态胶囊比可用宽度窄，读数偏大不可信。
static BOOL DKGlassMeasure(UIView *platter, NSArray<UIView *> *buttons, NSUInteger count, CGFloat length) {
    if (!platter || CGRectGetHeight(platter.bounds) <= 0.0) return NO;
    CGRect frame = [platter convertRect:platter.bounds toView:gBar];
    DKGlassMetrics metrics = gMetrics;
    metrics.height = CGRectGetHeight(frame);
    metrics.top = CGRectGetMinY(frame);

    CGFloat first = CGFLOAT_MAX, second = CGFLOAT_MAX, width = 0.0;
    for (UIView *button in buttons) {
        CGRect rect = [button convertRect:button.bounds toView:platter];
        CGFloat x = CGRectGetMinX(rect);
        if (x < first - 0.5) {
            if (first < CGFLOAT_MAX) second = first;
            first = x;
            width = CGRectGetWidth(rect);
        } else if (x > first + 0.5 && x < second - 0.5) {
            second = x;
        }
    }
    // 胶囊长度低于 100% 时 UIKit 会压缩按钮，读数不是自然宽度，沿用已有值。
    if (first < CGFLOAT_MAX && width > 0.0 && length >= 1.0) {
        metrics.buttonPad = first;
        metrics.buttonWidth = width;
    }
    CGFloat naturalPitch = metrics.buttonWidth - 2.0 * metrics.buttonPad;
    if (count >= 2 && second < CGFLOAT_MAX && second - first < naturalPitch - 0.5) {
        metrics.inset = (CGRectGetWidth(gBar.bounds) - CGRectGetWidth(frame)) / 2.0;
        gInsetMeasured = YES;
    }

    BOOL changed = DKGlassMetricChanged(metrics.buttonWidth, gMetrics.buttonWidth) ||
                   DKGlassMetricChanged(metrics.buttonPad, gMetrics.buttonPad) ||
                   DKGlassMetricChanged(metrics.height, gMetrics.height) ||
                   DKGlassMetricChanged(metrics.inset, gMetrics.inset);
    gMetrics = metrics;
    return changed;
}

// 胶囊宽度跟着 4+1 参考态走：参考态是 reference 个项目、右侧有拍摄圆键、整组占满底栏两侧内缩之间。
// 由参考态得出相邻间距，少几项就少几个间距——每项的大小与位置间隔都与参考态相同，不拉长。
// 「胶囊长度」按比例缩放参考态宽度，间距随之等比变化，由 UIKit 等距排布；间距最大到自然间距，
// 放大到自然宽后不再变长。
static CGFloat DKGlassCapsuleWidth(NSUInteger count, NSUInteger reference, CGFloat barWidth, CGFloat length) {
    CGFloat single = gMetrics.buttonWidth + 2.0 * gMetrics.buttonPad;
    CGFloat naturalPitch = MAX(gMetrics.buttonWidth - 2.0 * gMetrics.buttonPad, 0.0);
    reference = MAX(reference, count);
    if (count <= 1 || reference <= 1) return single;

    CGFloat available = barWidth - gMetrics.height - kDKPlusKeyGap - 2.0 * gMetrics.inset;
    CGFloat referenceWidth = MIN(available, single + (reference - 1) * naturalPitch) * length;
    CGFloat pitch = MIN(MAX((referenceWidth - single) / (reference - 1), 0.0), naturalPitch);
    return single + (count - 1) * pitch;
}

NSString *DKGlassGeometryStatus(void) {
    if (!gBar) return @"未建立（功能关闭或尚未布局）";
    return [NSString stringWithFormat:
            @"项目 %lu / 参考 %lu · 胶囊目标 %.1f 实测 %.1f · 按钮宽 %.1f 首距 %.1f 高 %.1f · 内缩 %.1f（%@）"
            @" · 尺寸 高 %ld%% 长 %ld%% 拍摄 %ld%% · 胶囊显示 %@ 圆键 %@ · 动态收缩 档位 %ld 状态 %@ · 原生覆盖 %@",
            (unsigned long)gGeometryCount, (unsigned long)gGeometryReference, gGeometryTarget, gGeometryMeasured,
            gMetrics.buttonWidth, gMetrics.buttonPad, gMetrics.height, gMetrics.inset,
            gInsetMeasured ? @"实测" : @"兜底",
            (long)DKAdjustValue(DKKeyGlassTabBarCapsuleHeight), (long)DKAdjustValue(DKKeyGlassTabBarCapsuleLength),
            (long)DKAdjustValue(DKKeyGlassTabBarPlusSize),
            gPlatter ? NSStringFromCGRect([gPlatter convertRect:gPlatter.bounds toView:gBar.superview]) : @"-",
            gPlusKey.isHidden ? @"隐藏" : NSStringFromCGRect(gPlusKey.frame),
            (long)gHostSide, (gCollapsed || gFeedCompact) ? @"收缩" : @"展开", gNativeCoverActive ? @"让位" : @"无"];
}

// 圆键内容与角标是底板的嵌套类，按类名后缀区分。系统角标隐藏，未读由内容层里的红点表示：
// 它随底板进入形变，直径由宿主变换带上底栏缩放。
static void DKGlassPrepareCollapseContent(UIView *collapse) {
    UIView *content = nil;
    for (UIView *subview in collapse.subviews) {
        NSString *name = NSStringFromClass(subview.class);
        if ([name hasSuffix:@"BadgeContainerView"]) {
            if (!subview.isHidden) subview.hidden = YES;
        } else if ([name hasSuffix:@"ContentView"]) {
            content = subview;
        }
    }
    if (!content) return;
    if (gCollapseDot.superview != content) [content addSubview:gCollapseDot];

    CGRect iconFrame = CGRectZero;
    for (UIView *button in content.subviews) {
        if (![NSStringFromClass(button.class) isEqualToString:kDKTabButtonClass]) continue;
        for (UIView *icon in button.subviews) {
            if (![icon isKindOfClass:UIImageView.class] || CGRectIsEmpty(icon.bounds)) continue;
            iconFrame = [icon convertRect:icon.bounds toView:content];
            break;
        }
        if (!CGRectIsEmpty(iconFrame)) break;
    }
    if (CGRectIsEmpty(iconFrame)) {
        CGRect circle = [collapse convertRect:collapse.bounds toView:content];
        iconFrame = CGRectMake(CGRectGetMidX(circle) - kDKItemIconSide / 2.0,
                               CGRectGetMidY(circle) - kDKItemIconSide / 2.0,
                               kDKItemIconSide, kDKItemIconSide);
    }
    CGFloat iconSide = CGRectGetWidth(iconFrame);
    CGRect dotFrame = CGRectMake(CGRectGetMidX(iconFrame) + kDKCollapseDotIconOffsetRatio.x * iconSide - kDKCollapseDotSide / 2.0,
                                 CGRectGetMidY(iconFrame) + kDKCollapseDotIconOffsetRatio.y * iconSide - kDKCollapseDotSide / 2.0,
                                 kDKCollapseDotSide, kDKCollapseDotSide);
    if (!CGRectEqualToRect(gCollapseDot.frame, dotFrame)) gCollapseDot.frame = dotFrame;
}

// 圆键直径等于胶囊高度。按档位确定圆键左缘在抖音底栏内的 x，再换算到 UITabBar 坐标，作为系统形变终点。
// capsuleLeft 是胶囊左缘在抖音底栏内的 x，capsuleX 是胶囊左缘在 UITabBar 内的 x。
static void DKGlassPlaceCollapsePlatter(UIView *collapse, CGFloat barWidth, CGFloat capsuleLeft,
                                        CGFloat capsuleX, CGFloat scale) {
    if (!collapse) return;
    CGFloat side = gMetrics.height;
    CGFloat diameter = side * scale;
    CGFloat targetX = gMetrics.inset;
    switch (gHostSide) {
        case DKTabBarCollapseSideRight:
            targetX = barWidth - gMetrics.inset - diameter;
            break;
        case DKTabBarCollapseSideCenter:
            targetX = (barWidth - diameter) / 2.0;
            break;
        case DKTabBarCollapseSideOff:
        case DKTabBarCollapseSideLeft:
        case DKTabBarCollapseSideFeed:
        case DKTabBarCollapseSideSiriai:
            break;
    }
    gCollapseFrame = CGRectMake(capsuleX + (targetX - capsuleLeft) / scale, gMetrics.top, side, side);
    gCollapsePlatter = collapse;
    if (!CGRectEqualToRect(collapse.frame, gCollapseFrame)) collapse.frame = gCollapseFrame;
    DKGlassPrepareCollapseContent(collapse);
}

// UIKit 在选中透镜内外各画一套按钮。按物理位置合并重复项，让两套标题对应同一个 tab，
// 并按相邻列真实间距收敛标题最大宽度，防止不同标题长度或缩短胶囊时相邻项发生横向重叠。
static void DKGlassPrepareFeedItems(UIView *platter, NSMutableArray<UIView *> *buttons) {
    // Measure each button once, including the copy inside the selection lens.
    for (UIView *button in buttons) {
        DKFeedDockItemView *part = objc_getAssociatedObject(button, &kDKFeedDockItemKey);
        if (!part) {
            part = [DKFeedDockItemView new];
            part.buttonLayer = button.layer;
            objc_setAssociatedObject(button, &kDKFeedDockItemKey, part, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        part.layoutX = [platter convertPoint:button.center fromView:button.superview].x;
    }
    [buttons sortUsingComparator:^NSComparisonResult(UIView *left, UIView *right) {
        CGFloat ax = ((DKFeedDockItemView *)objc_getAssociatedObject(left, &kDKFeedDockItemKey)).layoutX;
        CGFloat bx = ((DKFeedDockItemView *)objc_getAssociatedObject(right, &kDKFeedDockItemKey)).layoutX;
        return ax < bx ? NSOrderedAscending : (ax > bx ? NSOrderedDescending : NSOrderedSame);
    }];

    CGFloat minPitch = CGFLOAT_MAX;
    CGFloat prevUniqueX = -CGFLOAT_MAX;
    for (UIView *button in buttons) {
        CGFloat x = ((DKFeedDockItemView *)objc_getAssociatedObject(button, &kDKFeedDockItemKey)).layoutX;
        if (prevUniqueX == -CGFLOAT_MAX) {
            prevUniqueX = x;
        } else if (fabs(x - prevUniqueX) > 0.5) {
            CGFloat pitch = fabs(x - prevUniqueX);
            if (pitch < minPitch) minPitch = pitch;
            prevUniqueX = x;
        }
    }

    NSArray<UITabBarItem *> *items = gBar.items;
    BOOL rtl = gBar.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    BOOL showCaption = DKGlassItemStyle() != DKTabBarStyleIcon;
    NSMutableArray<DKFeedDockItemView *> *views = [NSMutableArray array];
    NSInteger column = -1;
    CGFloat lastX = -CGFLOAT_MAX;
    for (UIView *button in buttons) {
        DKFeedDockItemView *part = objc_getAssociatedObject(button, &kDKFeedDockItemKey);
        CGFloat x = part.layoutX;
        if (fabs(x - lastX) > 0.5) column++;
        lastX = x;
        if ((NSUInteger)column >= items.count) continue;

        UIImageView *icon = (UIImageView *)DKGlassFindKind(button, UIImageView.class);
        if (!icon) continue;
        NSUInteger index = rtl ? items.count - 1 - (NSUInteger)column : (NSUInteger)column;
        UITabBarItem *item = items[index];
        id tabID = index < gItemTabIDs.count ? gItemTabIDs[index] : NSNull.null;
        BOOL captionWanted = showCaption && [tabID isKindOfClass:NSString.class] && DKTabBarHasIcon(tabID);

        if (part.icon != icon) part.icon = icon;
        part.itemIndex = index;
        part.gripX = (x - CGRectGetMinX(platter.bounds)) / MAX(1.0, CGRectGetWidth(platter.bounds));
        part.iconMidY = [icon.superview convertPoint:icon.center toView:button].y - CGRectGetMidY(button.bounds);
        part.iconHalfHeight = CGRectGetHeight(icon.bounds) * 0.5;
        if (captionWanted && !part.caption) {
            UILabel *caption = [[UILabel alloc] initWithFrame:CGRectZero];
            caption.font = [UIFont systemFontOfSize:kDKItemCaptionFontSize weight:UIFontWeightSemibold];
            caption.textAlignment = NSTextAlignmentCenter;
            caption.adjustsFontSizeToFitWidth = YES;
            caption.minimumScaleFactor = 0.68;
            caption.lineBreakMode = NSLineBreakByTruncatingTail;
            caption.userInteractionEnabled = NO;
            caption.isAccessibilityElement = NO;
            [button addSubview:caption];
            part.caption = caption;
        }
        UILabel *caption = part.caption;
        if (caption) {
            if (caption.hidden == captionWanted) caption.hidden = !captionWanted;
            if (!captionWanted) {
                if (fabs(caption.alpha - 1.0) > 1e-4) caption.alpha = 1.0;
                if (!CGAffineTransformIsIdentity(caption.transform)) caption.transform = CGAffineTransformIdentity;
            }
            if (![caption.text isEqualToString:item.accessibilityLabel]) caption.text = item.accessibilityLabel;
            UIColor *ink = DKGlassItemInk(item == gBar.selectedItem, DKGlassSelectedInkTitle);
            if (![caption.textColor isEqual:ink]) caption.textColor = ink;
            CGFloat maxCaptionWidth = MIN(kDKTitleMaxWidth, CGRectGetWidth(button.bounds) - 6.0);
            if (minPitch < CGFLOAT_MAX) {
                maxCaptionWidth = MIN(maxCaptionWidth, minPitch - 6.0);
            }
            if (captionWanted) caption.font = DKDockCaptionFont(caption.text, maxCaptionWidth);
            CGRect bounds = CGRectMake(0, 0, MAX(24.0, maxCaptionWidth),
                                       ceil(caption.font.lineHeight));
            CGPoint center = CGPointMake(CGRectGetMidX(button.bounds), CGRectGetMidY(button.bounds));
            if (!CGRectEqualToRect(caption.bounds, bounds)) caption.bounds = bounds;
            if (!CGPointEqualToPoint(caption.center, center)) caption.center = center;
        }
        [views addObject:part];
    }
    gFeedDockItems = views;
}

static BOOL DKGlassTransformNear(CGAffineTransform a, CGAffineTransform b) {
    return fabs(a.a - b.a) <= 1e-4 && fabs(a.b - b.b) <= 1e-4
        && fabs(a.c - b.c) <= 1e-4 && fabs(a.d - b.d) <= 1e-4
        && fabs(a.tx - b.tx) <= 1e-3 && fabs(a.ty - b.ty) <= 1e-3;
}

static BOOL DKGlassTransform3DNear(CATransform3D a, CATransform3D b) {
    return fabs(a.m11 - b.m11) <= 1e-4 && fabs(a.m22 - b.m22) <= 1e-4
        && fabs(a.m33 - b.m33) <= 1e-4 && fabs(a.m41 - b.m41) <= 1e-3
        && fabs(a.m42 - b.m42) <= 1e-3 && fabs(a.m43 - b.m43) <= 1e-3;
}

static BOOL DKGlassPointNear(CGPoint a, CGPoint b) {
    return fabs(a.x - b.x) <= 1e-3 && fabs(a.y - b.y) <= 1e-3;
}

static void DKGlassApplyFeedItemsExplicit(CGFloat sx, CGFloat sy, CGFloat glyphScale,
                                          CGFloat iconBaseY, CGFloat captionBaseY,
                                          CGFloat captionRelScale, CGFloat captionAlpha,
                                          CGFloat contentAlpha, CGFloat iconMicroFollowY,
                                          BOOL exact) {
    // 图标通过按钮子层变换保持 1:1 视觉等比与独立缩放节奏，文字保持基线稳定并在下方原位独立淡出/恢复，绝不干预选中透镜动画。
    CGFloat safeSx = MAX(0.001, isfinite(sx) ? sx : 1.0);
    CGFloat safeSy = MAX(0.001, isfinite(sy) ? sy : 1.0);
    CGFloat safeGlyph = MAX(0.001, isfinite(glyphScale) ? glyphScale : safeSy);
    CGFloat safeRelScale = MAX(0.001, isfinite(captionRelScale) ? captionRelScale : 1.0);
    gFeedHasLastItemState = YES;
    gFeedLastItemSx = safeSx;
    gFeedLastItemSy = safeSy;
    gFeedLastItemGlyphScale = safeGlyph;
    gFeedLastItemIconY = iconBaseY;
    gFeedLastItemCaptionY = captionBaseY;
    gFeedLastItemCaptionScale = safeRelScale;
    gFeedLastItemCaptionAlpha = captionAlpha;
    gFeedLastItemContentAlpha = contentAlpha;
    gFeedLastItemMicroY = iconMicroFollowY;
    CGFloat captionLocalY = captionBaseY - iconBaseY;
    CATransform3D text3D = CATransform3DMakeScale(safeRelScale, safeRelScale, 1.0);
    text3D.m42 = captionLocalY;
    float iconOp = (float)fmax(0.0, fmin(1.0, contentAlpha));
    float capOp = (float)fmax(0.0, fmin(1.0, captionAlpha));
    for (DKFeedDockItemView *part in gFeedDockItems) {
        UILabel *caption = part.caption;
        BOOL hasCaption = caption && !caption.hidden;
        CALayer *layer = part.buttonLayer;
        CATransform3D contents = CATransform3DMakeScale(safeGlyph / safeSx, safeGlyph / safeSy, 1);
        CGFloat baseY = hasCaption ? (iconBaseY * contents.m22) : 0.0;
        CGFloat weight = 1.0 - 0.45 * MIN(1.0, fabs(part.gripX - gDockMotion.frame.originX));
        CGFloat lagY = weight * iconMicroFollowY / MAX(0.001, safeSy * gFeedBaseScaleY);
        CGFloat lagX = weight * (CGFloat)gDockMotion.frame.iconLagX / MAX(0.001, safeSx * gFeedBaseScaleX);
        CGFloat top = (part.iconMidY - part.iconHalfHeight) * contents.m22 + baseY;
        CGFloat bottom = (part.iconMidY + part.iconHalfHeight) * contents.m22 + baseY;
        if (hasCaption && captionAlpha > 0.01) {
            CGFloat halfText = CGRectGetHeight(caption.bounds) * safeRelScale * 0.5;
            top = MIN(top, (captionLocalY - halfText) * contents.m22 + baseY);
            bottom = MAX(bottom, (captionLocalY + halfText) * contents.m22 + baseY);
        }
        // 双轴惯性滞后仅写入按钮视觉子层矩阵，UIButton 实际命中边界丝毫不动。
        contents.m41 = MAX(-4.5, MIN(4.5, lagX));
        contents.m42 = baseY + DKDockClipContentLag(CGRectGetHeight(layer.bounds), top, bottom, lagY);
        if (layer && (exact ? !CATransform3DEqualToTransform(layer.sublayerTransform, contents)
                            : !DKGlassTransform3DNear(layer.sublayerTransform, contents))) {
            layer.sublayerTransform = contents;
        }
        CALayer *iconLayer = part.icon.layer;
        if (iconLayer && (exact ? (iconLayer.opacity != iconOp) : (fabsf(iconLayer.opacity - iconOp) > 1e-4f))) {
            iconLayer.opacity = iconOp;
        }
        if (hasCaption) {
            CALayer *capLayer = caption.layer;
            if (exact ? (capLayer.opacity != capOp) : (fabsf(capLayer.opacity - capOp) > 1e-4f)) {
                capLayer.opacity = capOp;
            }
            if (capOp > 0.001f || exact) {
                if (exact ? !CATransform3DEqualToTransform(capLayer.transform, text3D)
                          : !DKGlassTransform3DNear(capLayer.transform, text3D)) {
                    capLayer.transform = text3D;
                }
            }
        }
    }
}

static void DKGlassReapplyCurrentFeedItems(void) {
    if (!gFeedHasLastItemState) return;
    DKGlassApplyFeedItemsExplicit(gFeedLastItemSx, gFeedLastItemSy, gFeedLastItemGlyphScale,
                                  gFeedLastItemIconY, gFeedLastItemCaptionY, gFeedLastItemCaptionScale,
                                  gFeedLastItemCaptionAlpha, gFeedLastItemContentAlpha, gFeedLastItemMicroY,
                                  NO);
}

static void DKGlassSetViewGeometry(UIView *view, CGAffineTransform transform, CGPoint center, BOOL exact) {
    if (!view || !isfinite(transform.a) || !isfinite(transform.d) || !isfinite(transform.tx) || !isfinite(transform.ty)
        || !isfinite(center.x) || !isfinite(center.y)) return;
    CALayer *layer = view.layer;
    if (exact) {
        if (!CGAffineTransformEqualToTransform(layer.affineTransform, transform)) {
            layer.affineTransform = transform;
        }
        if (!CGPointEqualToPoint(layer.position, center)) {
            layer.position = center;
        }
        return;
    }
    CGPoint pos = layer.position;
    CGAffineTransform combined = CGAffineTransformMake(transform.a, transform.b, transform.c, transform.d,
                                                       transform.tx + (center.x - pos.x),
                                                       transform.ty + (center.y - pos.y));
    if (!DKGlassTransformNear(layer.affineTransform, combined)) {
        layer.affineTransform = combined;
    }
}

static CGFloat DKGlassFeedRestTarget(BOOL compact) {
    if (!compact) return 0.0;
    if (gHostSide != DKTabBarCollapseSideSiriai) return 1.0;
    return gSiriaiFadingLine ? DKSiriaiHiddenProgress : DKSiriaiWhiteProgress;
}

static void DKGlassStartFeedDisplayLink(void);
static void DKGlassPrepareFeedDisplayLink(void);

static double gSiriaiBreathTakeoverScale = 1.0;
static BOOL gFeedBarInteractive = YES;
static BOOL gFeedCameraInteractive = YES;

static void DKGlassStopSiriaiBreath(void) {
    if (!gSiriaiBreathing) return;
    if (gSiriaiMinimumFill && [gSiriaiMinimumFill animationForKey:kDKSiriaiBreathAnimKey]) {
        CALayer *presentation = gSiriaiMinimumFill.presentationLayer;
        float modelOpacity = gSiriaiMinimumFill.opacity;
        if (presentation && isfinite(presentation.opacity) && modelOpacity > 1e-4f) {
            double scale = DKSiriaiBreathTakeoverScale(modelOpacity, presentation.opacity);
            gSiriaiBreathTakeoverScale = scale;
            float snapped = (float)fmax(0.0, fmin(1.0, modelOpacity * scale));
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            gSiriaiMinimumFill.opacity = snapped;
            [gSiriaiMinimumFill removeAnimationForKey:kDKSiriaiBreathAnimKey];
            [CATransaction commit];
        } else {
            [gSiriaiMinimumFill removeAnimationForKey:kDKSiriaiBreathAnimKey];
            gSiriaiBreathTakeoverScale = 1.0;
        }
    }
    gSiriaiBreathing = NO;
}

// 保持短线静息态沉稳通透，取消不必要的周期性闪烁呼吸动画。
static void DKGlassSyncSiriaiBreath(BOOL eligible, float baseOpacity) {
    (void)eligible;
    (void)baseOpacity;
    DKGlassStopSiriaiBreath();
}

static NSUInteger gScheduledSiriaiFadeTicket = 0;
static BOOL gGlassSyncingSiriaiPeer = NO;

static void DKGlassStartFeedDisplayLink(void);

void DKGlassTabBarSyncSiriaiLineFade(BOOL fading) {
    if (gGlassSyncingSiriaiPeer || gHostSide != DKTabBarCollapseSideSiriai || gNativeCoverActive || !gBar.window) return;
    if (fading) {
        if (!gSiriaiHidesLine || !gFeedCompact || gFeedFollowing || gSiriaiFadingLine) return;
        gSiriaiFadeGeneration++;
        gScheduledSiriaiFadeTicket = 0;
        DKGlassStopSiriaiBreath();
        gSiriaiFadingLine = YES;
        DKGlassStartFeedDisplayLink();
    } else {
        if (!gSiriaiFadingLine && gScheduledSiriaiFadeTicket == 0) return;
        gSiriaiFadingLine = NO;
        gSiriaiFadeGeneration++;
        gScheduledSiriaiFadeTicket = 0;
        DKGlassStartFeedDisplayLink();
    }
}

static NSUInteger gScheduledSiriaiFadeSession = 0;
static NSUInteger gFeedFinishFlushGeneration = 0;

static void DKGlassScheduleSiriaiFade(void) {
    gSiriaiHidesLine = DKPrefBool(DKKeySiriaiHideLine);
    if (!gSiriaiHidesLine || !gFeedCompact || gFeedFollowing || gSiriaiFadingLine || gNativeCoverActive) return;
    if (gSiriaiMaterialProgress >= DKSiriaiHiddenProgress - 0.001) return;
    if (gScheduledSiriaiFadeTicket != 0 && gScheduledSiriaiFadeTicket == gSiriaiFadeGeneration
        && gScheduledSiriaiFadeSession == gFeedSessionGeneration) return;
    NSUInteger ticket = ++gSiriaiFadeGeneration;
    NSUInteger session = gFeedSessionGeneration;
    gScheduledSiriaiFadeTicket = ticket;
    gScheduledSiriaiFadeSession = session;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(DKSiriaiAutoHideDelaySeconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (gScheduledSiriaiFadeTicket == ticket) gScheduledSiriaiFadeTicket = 0;
        gSiriaiHidesLine = DKPrefBool(DKKeySiriaiHideLine);
        if (gHostSide != DKTabBarCollapseSideSiriai || gNativeCoverActive
            || !DKSiriaiCanAcceptFadeTicket(ticket, gSiriaiFadeGeneration, session, gFeedSessionGeneration,
                                            gFeedFollowing ? 1 : 0, gSiriaiHidesLine ? 1 : 0, gFeedCompact ? 1 : 0)) {
            return;
        }
        DKGlassStopSiriaiBreath();
        gSiriaiFadingLine = YES;
        DKGlassStartFeedDisplayLink();
        if (!gGlassSyncingSiriaiPeer) {
            gGlassSyncingSiriaiPeer = YES;
            DKTopBarMotionSyncSiriaiLineFade(YES);
            gGlassSyncingSiriaiPeer = NO;
        }
    });
}

static void DKGlassApplySiriaiSurface(DKSiriaiLiquidGeometry shape, BOOL exact) {
    // 原生液态玻璃与通透短线重叠平滑交接；玻璃完全退场后同步隐藏宿主 UITabBar，杜绝小横条处残余黑块。
    CGFloat glassAlpha = shape.glassAlpha;
    CGFloat barAlpha = (glassAlpha <= 0.004) ? 0.0 : 1.0;
    if (gBar && (exact ? (gBar.alpha != barAlpha) : (fabs(gBar.alpha - barAlpha) > 1e-4))) {
        gBar.alpha = barAlpha;
    }
    if (gPlatter && (exact ? (gPlatter.alpha != glassAlpha) : (fabs(gPlatter.alpha - glassAlpha) > 1e-4))) {
        gPlatter.alpha = glassAlpha;
    }
    float lensOp = (float)fmax(0.0, fmin(1.0, fmin(glassAlpha, shape.iconAlpha)));
    if (gDockLensCarrier && (exact ? (gDockLensCarrier.opacity != lensOp) : (fabsf(gDockLensCarrier.opacity - lensOp) > 1e-4f))) {
        gDockLensCarrier.opacity = lensOp;
    }

    float rawFill = (float)fmax(0.0, fmin(1.0, shape.whiteAmount * shape.surfaceAlpha));
    if (rawFill <= 0.0005f) {
        DKGlassStopSiriaiBreath();
        gSiriaiBreathTakeoverScale = 1.0;
        if (gSiriaiMinimumFill && gSiriaiMinimumFill.opacity != 0.0f) gSiriaiMinimumFill.opacity = 0.0f;
        return;
    }

    CALayer *container = gBar.layer.superlayer;
    if (gNativeCoverActive || gBar.hidden || !gBar.window || !container) {
        [gSiriaiMinimumFill removeFromSuperlayer];
        return;
    }
    if (!gSiriaiMinimumFill) {
        gSiriaiMinimumFill = [CALayer layer];
        gSiriaiMinimumFill.cornerCurve = kCACornerCurveCircular;
    }
    if (gSiriaiMinimumFill.superlayer != container)
        [container insertSublayer:gSiriaiMinimumFill above:gBar.layer];
    DKGlassSyncSiriaiMinimumFillColorWithSheen((CGFloat)shape.luminousSheen);
    // Draw directly in the native bar's coordinates. The translucent line
    // shares the committed capsule center; it never counter-scales a nearly
    // flat UITabBar or inherits its live glass compositor transform.
    CGPoint pos = CGPointMake(CGRectGetMidX(gCapsuleFrame), CGRectGetMidY(gCapsuleFrame));
    if (exact ? !CGPointEqualToPoint(gSiriaiMinimumFill.position, pos)
              : !DKGlassPointNear(gSiriaiMinimumFill.position, pos)) {
        gSiriaiMinimumFill.position = pos;
    }
    CGRect fillBounds = CGRectMake(0.0, 0.0, shape.width, shape.height);
    if (!CGRectEqualToRect(gSiriaiMinimumFill.bounds, fillBounds)) gSiriaiMinimumFill.bounds = fillBounds;
    CGFloat radius = (CGFloat)shape.cornerRadius;
    if (fabs(gSiriaiMinimumFill.cornerRadius - radius) > 1e-3) gSiriaiMinimumFill.cornerRadius = radius;
    CGFloat border = MIN(0.5, shape.height * 0.16);
    if (fabs(gSiriaiMinimumFill.borderWidth - border) > 1e-3) gSiriaiMinimumFill.borderWidth = border;
    if (gFeedFollowing || gSiriaiFadingLine || shape.whiteAmount < 0.95 || shape.surfaceAlpha < 0.95) {
        DKGlassStopSiriaiBreath();
    }
    float fillAlpha = (float)fmax(0.0, fmin(1.0, rawFill * gSiriaiBreathTakeoverScale));
    if (exact ? (gSiriaiMinimumFill.opacity != fillAlpha) : (fabsf(gSiriaiMinimumFill.opacity - fillAlpha) > 1e-4f)) {
        gSiriaiMinimumFill.opacity = fillAlpha;
    }
}

// 两种形变各自求解，提交时使用同一套静止几何、命中和进度条轮廓。
typedef struct {
    __weak CALayer *layer;
    CATransform3D base, applied;
} DKDockLayerPose;
static DKDockLayerPose gDockShellPose, gDockLensPose;

// Compose only on sublayerTransform. UIKit retains its animated lens position,
// size and transform when dragging horizontally between native tabs.
static void DKGlassSetMaterialTransform(DKDockLayerPose *slot, CALayer *layer, CATransform3D delta) {
    CALayer *old = slot->layer;
    BOOL rest = CATransform3DIsIdentity(delta);
    if (old && (old != layer || rest)) {
        if (CATransform3DEqualToTransform(old.sublayerTransform, slot->applied))
            old.sublayerTransform = slot->base;
        slot->layer = nil;
    }
    if (rest || !layer) return;
    CATransform3D current = layer.sublayerTransform;
    if (slot->layer != layer || !CATransform3DEqualToTransform(current, slot->applied)) slot->base = current;
    slot->layer = layer;
    CATransform3D composed = CATransform3DConcat(slot->base, delta);
    if (!CATransform3DEqualToTransform(current, composed)) layer.sublayerTransform = composed;
    // Keep CA's stored representation, including any float quantization. A
    // subsequent delta must never treat our own rounded matrix as a native edit.
    slot->applied = layer.sublayerTransform;
}

static void DKGlassDeformMaterial(CGRect capsule, CGFloat sx, CGFloat sy) {
    // 始终保持 gPlatter.layer.sublayerTransform 为恒等矩阵，彻底消除 iOS 26/27 UIGlassEffect 重投影掉帧；
    // 非 SiriAI 模式同样保持 gDockLensCarrier 为恒等矩阵。
    DKGlassSetMaterialTransform(&gDockShellPose, nil, CATransform3DIdentity);
    if (gHostSide != DKTabBarCollapseSideSiriai || UIAccessibilityIsReduceMotionEnabled() || !gCachedPhysicsEnabled || !gPlatter) {
        DKGlassSetMaterialTransform(&gDockLensPose, nil, CATransform3DIdentity);
        return;
    }
    DKDockFrame f = gDockMotion.frame;
    CGFloat h = CGRectGetHeight(capsule), w = CGRectGetWidth(gPlatter.bounds);
    CGFloat xScale = MAX(0.001, sx * gFeedBaseScaleX);
    CGFloat yScale = MAX(0.001, sy * gFeedBaseScaleY);
    CGFloat visible = MIN(1.0, MAX(0.0, (h - 8.0) / 18.0));
    UIView *lens = gDockSelection;
    CGFloat clearanceY = lens ? MAX(0.0, 0.5 * (CGRectGetHeight(gPlatter.bounds) - CGRectGetHeight(lens.bounds)) - 0.35) : 3.2;
    CGFloat lagY = MAX(-clearanceY, MIN(clearanceY, visible * (CGFloat)(f.pillLagY * 1.20) / yScale));
    CGRect lensInPlatter = (lens && lens.superview) ? [lens convertRect:lens.bounds toView:gPlatter] : CGRectZero;
    double rawLagX = visible * (double)(f.pillLagX * 1.18) / xScale;
    CGFloat lagX = (CGFloat)DKDockClampPillOffsetX(rawLagX, 0.0,
                                                   CGRectGetMinX(lensInPlatter), CGRectGetMaxX(lensInPlatter),
                                                   w, 0.65, 4.6);
    DKGlassSetMaterialTransform(&gDockLensPose, gDockLensCarrier, CATransform3DMakeTranslation(lagX, lagY, 0.0));
}

static void DKGlassApplyFeedFrame(CGRect capsule, CGFloat sx, CGFloat sy,
                                   CGPoint cameraCenter, CGFloat cameraScale,
                                   CGFloat cameraAlpha, CGFloat iconAlpha, BOOL exact) {
    CGFloat glassFraction = MIN(1.0, MAX(0.0, (capsule.size.height - 4.0) / 16.0));
    CGFloat shiftY = (CGFloat)gDockMotion.frame.shellY * glassFraction;
    CGFloat shiftX = (CGFloat)gDockMotion.frame.shellX * glassFraction;
    capsule.origin.x += shiftX;
    capsule.origin.y += shiftY;
    cameraCenter.x += shiftX * 0.84;
    cameraCenter.y += shiftY * 0.86;
    CGPoint pivot = CGPointMake(CGRectGetMidX(gFeedCapsuleAtRest), CGRectGetMidY(gFeedCapsuleAtRest));
    CGPoint center = CGPointMake(CGRectGetMidX(capsule) + (gFeedHostAtRest.x - pivot.x) * sx,
                                 CGRectGetMidY(capsule) + (gFeedHostAtRest.y - pivot.y) * sy);
    CGAffineTransform barTransform = (exact && fabs(gFeedBaseScaleX * sx - 1.0) <= 1e-9
                                      && fabs(gFeedBaseScaleY * sy - 1.0) <= 1e-9)
        ? CGAffineTransformIdentity
        : CGAffineTransformMakeScale(gFeedBaseScaleX * sx, gFeedBaseScaleY * sy);
    DKGlassSetViewGeometry(gBar, barTransform, center, exact);
    DKGlassDeformMaterial(capsule, sx, sy);
    DKDisplayedDock2D pose = {
        gDockMotion.frame.progress, gDockMotion.frame.shellX, gDockMotion.frame.shellY,
        gBar.bounds.size.width * (gFeedBaseScaleX * sx), center.x, center.y
    };
    if (!gHasDockPose || pose.width != gLastDockPose.width || pose.centerX != gLastDockPose.centerX
        || pose.centerY != gLastDockPose.centerY || pose.progress != gLastDockPose.progress
        || pose.shellX != gLastDockPose.shellX || pose.shellY != gLastDockPose.shellY) {
        gPreviousDockPose = gHasDockPose ? gLastDockPose : pose;
        gLastDockPose = pose;
    }
    gHasDockPose = YES;
    gCapsuleFrame = capsule;
    BOOL dockInteractive = !gNativeCoverActive
        && DKFeedDockControlAcceptsTouchWithHysteresis(iconAlpha, MIN(capsule.size.width, capsule.size.height),
                                                       gFeedBarInteractive ? 1 : 0) != 0;
    gFeedBarInteractive = dockInteractive;
    if (gBar.accessibilityElementsHidden == dockInteractive) gBar.accessibilityElementsHidden = !dockInteractive;
    if (gBar.userInteractionEnabled != dockInteractive) gBar.userInteractionEnabled = dockInteractive;

    gFeedCameraFrame = CGRectZero;
    if (CGRectIsEmpty(gFeedCameraAtRest)) return;
    CGFloat safeScale = MAX(0.0001, cameraScale);
    CGFloat diameter = CGRectGetWidth(gFeedCameraAtRest) * safeScale;
    gFeedCameraFrame = CGRectMake(cameraCenter.x - diameter * 0.5, cameraCenter.y - diameter * 0.5,
                                  diameter, diameter);
    CGAffineTransform camTransform = (exact && fabs(safeScale - 1.0) <= 1e-9)
        ? CGAffineTransformIdentity
        : CGAffineTransformMakeScale(safeScale, safeScale);
    DKGlassSetViewGeometry(gPlusKey, camTransform, cameraCenter, exact);
    if (!CGAffineTransformIsIdentity(gPlusIcon.transform)) gPlusIcon.transform = CGAffineTransformIdentity;
    if (!CGAffineTransformIsIdentity(gPlusAccent.transform)) gPlusAccent.transform = CGAffineTransformIdentity;
    if (exact ? (gPlusKey.alpha != cameraAlpha) : (fabs(gPlusKey.alpha - cameraAlpha) > 1e-4)) gPlusKey.alpha = cameraAlpha;
    BOOL cameraInteractive = !gNativeCoverActive
        && DKFeedDockControlAcceptsTouchWithHysteresis(cameraAlpha, diameter, gFeedCameraInteractive ? 1 : 0) != 0;
    gFeedCameraInteractive = cameraInteractive;
    if (gPlusKey.accessibilityElementsHidden == cameraInteractive) gPlusKey.accessibilityElementsHidden = !cameraInteractive;
    if (gPlusKey.userInteractionEnabled != cameraInteractive) gPlusKey.userInteractionEnabled = cameraInteractive;
    if (gPlusHit.userInteractionEnabled != cameraInteractive) gPlusHit.userInteractionEnabled = cameraInteractive;
}

static void DKGlassClearTikTokOptics(void) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKGlassSetMaterialTransform(&gDockShellPose, nil, CATransform3DIdentity);
    DKGlassSetMaterialTransform(&gDockLensPose, nil, CATransform3DIdentity);
    if (gBar && (gBar.layer.shadowOpacity > 0.0f || gBar.layer.shadowPath != NULL)) {
        gBar.layer.shadowOpacity = 0.0f;
        gBar.layer.shadowPath = NULL;
    }
    if (gPlusKey && (gPlusKey.layer.shadowOpacity > 0.0f || gPlusKey.layer.shadowPath != NULL)) {
        gPlusKey.layer.shadowOpacity = 0.0f;
        gPlusKey.layer.shadowPath = NULL;
    }
    if (gPlatter) {
        DKVideoMatteBackdropLayer *matte = objc_getAssociatedObject(gPlatter, &kDKPlatterMatteLayerKey);
        if (matte) {
            matte.shadowOpacity = 0.08f;
            matte.shadowRadius = 7.0;
            matte.shadowOffset = CGSizeMake(0.0, 2.0);
        }
    }
    [CATransaction commit];
}

// 精简零离屏光学调制：iOS 26+ _UITabBarPlatterView 自带硬件级 SDF 折射边缘与阴影，仅在柔性粉雾档同步单层阴影参数。
static void DKGlassApplyDockOptics(DKTikTokLiquidOptics optics, BOOL lightPage, CGFloat glassAlpha, BOOL exact) {
    (void)lightPage;
    (void)glassAlpha;
    (void)exact;
    if (gBar && (gBar.layer.shadowOpacity > 0.0f || gBar.layer.shadowPath != NULL)) {
        gBar.layer.shadowOpacity = 0.0f;
        gBar.layer.shadowPath = NULL;
    }
    if (gPlusKey && (gPlusKey.layer.shadowOpacity > 0.0f || gPlusKey.layer.shadowPath != NULL)) {
        gPlusKey.layer.shadowOpacity = 0.0f;
        gPlusKey.layer.shadowPath = NULL;
    }
    CALayer *matteShadow = gPlatter ? objc_getAssociatedObject(gPlatter, &kDKPlatterMatteLayerKey) : nil;
    if (!matteShadow) return;
    DKDockFrame f = gDockMotion.frame;
    BOOL siri = gHostSide == DKTabBarCollapseSideSiriai;
    CGFloat lift = MAX(0.0, -f.shellY) / 5.3;
    float opacity = (float)fmin(0.22, 0.08 + optics.shadowOpacity + lift * (siri ? 0.04 : 0.12));
    CGFloat radius = optics.shadowRadius + 2.4 * lift;
    CGFloat offsetY = optics.shadowOffsetY + 1.6 * lift;
    if (fabs(matteShadow.shadowOpacity - opacity) > 0.004) matteShadow.shadowOpacity = opacity;
    if (fabs(matteShadow.shadowRadius - radius) > 0.40) matteShadow.shadowRadius = radius;
    if (fabs(matteShadow.shadowOffset.height - offsetY) > 0.25) {
        matteShadow.shadowOffset = CGSizeMake(0.0, offsetY);
    }
}

// Progress/text depends on the outer top edge, not on animated lens sheen,
// icon inertia or line opacity. Compare with the last published position.
static void DKGlassPublishDockTop(BOOL exact) {
    UIWindow *window = gDouyinBar.window;
    BOOL windowChanged = gPublishedDockWindow != window;
    if (windowChanged) DKGlassClearPublishedDock();
    if (gNativeCoverActive || !window) return;
    gPublishedDockWindow = window;
    static CGFloat sLastTopChromeProgress = -10.0;
    static CGFloat sLastTopChromeShellY = -1000.0;
    if (exact || windowChanged || fabs(gFeedProgress - sLastTopChromeProgress) >= 0.0005
        || fabs((CGFloat)gDockMotion.frame.shellY - sLastTopChromeShellY) >= 0.015) {
        sLastTopChromeProgress = gFeedProgress;
        sLastTopChromeShellY = (CGFloat)gDockMotion.frame.shellY;
        DKFeedTopChromeApplyDockPose(window, gDouyinBar, gFeedProgress, gDockMotion.frame.shellY);
    }
    CGFloat top = CGRectGetMinY([gDouyinBar convertRect:DKGlassFeedLayoutOutline() toView:window]);
    // 120Hz 亚像素连续联动：运动帧以 0.015pt 粒度走 O(1) 纯浮点平移快路径，消除 0.55pt/0.33pt 阶梯跳变，静止帧精确对齐。
    const CGFloat stepQuantum = 0.015;
    BOOL sameTop = exact ? (fabs(top - gPublishedDockTop) < 1e-4) : (fabs(top - gPublishedDockTop) < stepQuantum);
    BOOL publish = !sameTop || (exact && !gPublishedDockExact);
    gPublishedDockExact = exact;
    if (!publish) return;
    CGFloat prevTop = gPublishedDockTop;
    gPublishedDockTop = top;
    BOOL tableScrolling = gPagingFeedTable
        && (gPagingFeedTable.isDragging || gPagingFeedTable.isDecelerating || DKVideoSwitchSpeedIsAnimatingTable(gPagingFeedTable));
    DKProgressOffsetFollowLiveDockTop(window, top, exact && !tableScrolling && fabs(top - prevTop) >= 0.02);
    DKVideoPageChromeRefreshLiveDock();
}

static void DKGlassApplySiriaiMotion(CGFloat progress, BOOL exact, BOOL materialOnly) {
    CGRect group = gFeedCapsuleAtRest;
    BOOL hasCamera = !CGRectIsEmpty(gFeedCameraAtRest);
    if (hasCamera) group = CGRectUnion(group, gFeedCameraAtRest);
    CGFloat width = CGRectGetWidth(gFeedCapsuleAtRest), height = CGRectGetHeight(gFeedCapsuleAtRest);
    CGFloat x = CGRectGetMinX(group), y = CGRectGetMinY(group);
    CGFloat camera = hasCamera ? CGRectGetWidth(gFeedCameraAtRest) : 0.0;
    CGFloat bottomLimit = CGRectGetMaxY(gDouyinBar.bounds) - y;
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled() || !gCachedPhysicsEnabled;
    DKSiriaiLiquidGeometry layoutShape = DKSiriaiLiquidShape(
        width, height, camera, hasCamera ? kDKPlusKeyGap : 0.0, bottomLimit,
        progress, gSiriaiMaterialProgress, gDockMotion.frame.directionBlend,
        reduceMotion ? 0.0 : (gDockMotion.frame.strain * 0.88));
    if (!materialOnly && layoutShape.width > 0.0 && layoutShape.height > 0.0) {
        gLayoutCapsuleFrame = CGRectMake(x + layoutShape.centerX - layoutShape.width * 0.5,
                                         y + layoutShape.centerY - layoutShape.height * 0.5,
                                         layoutShape.width, layoutShape.height);
        if (hasCamera && layoutShape.cameraScale > 1e-4) {
            CGFloat camD = camera * layoutShape.cameraScale;
            gLayoutCameraFrame = CGRectMake(x + layoutShape.cameraX - camD * 0.5,
                                            y + layoutShape.cameraY - camD * 0.5, camD, camD);
        } else {
            gLayoutCameraFrame = CGRectZero;
        }
    }

    // Only the sheen depends on strain. Reuse the measured shape before rebound.
    DKSiriaiLiquidGeometry shape = layoutShape;
    DKSiriaiLiquidApplyRebound(&shape, reduceMotion ? 0.0 : gFeedOvertravel,
                               CGRectGetWidth(group), camera, bottomLimit);
    if (shape.width <= 0.0 || shape.height <= 0.0) return;

    double qStrain = reduceMotion ? 0.0 : DKDockLimit(gDockMotion.frame.strain * 0.046, -0.052, 0.052);
    CGFloat visW = (CGFloat)(shape.width * (1.0 - qStrain * 0.52));
    CGFloat visH = (CGFloat)(shape.height * (1.0 + qStrain));
    CGRect capsule = CGRectMake(x + shape.centerX - visW * 0.5, y + shape.centerY - visH * 0.5,
                                 visW, visH);
    CGFloat sx = MAX(1e-4, (CGFloat)(visW / width));
    CGFloat sy = MAX(1e-4, (CGFloat)(visH / height));
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        if (!materialOnly) {
            DKGlassApplyFeedFrame(capsule, sx, sy, CGPointMake(x + shape.cameraX, y + shape.cameraY),
                                  shape.cameraScale, shape.cameraAlpha, shape.iconAlpha, exact);
        }
        DKGlassApplySiriaiSurface(shape, exact);
        DKAudioVisualizerSyncDockPose(gDouyinBar, gCapsuleFrame,
                                      CGRectIsEmpty(gFeedCameraFrame) ? CGRectNull : gFeedCameraFrame,
                                      (CGFloat)shape.glassAlpha, (CGFloat)shape.cameraAlpha);
        if (materialOnly && gDockMotion.frame.highlight <= 0.002 && fabs(gDockMotion.frame.strain) <= 0.002) return;
        DKTikTokLiquidOptics edges = {};
        double tension = gDockMotion.frame.strain + 10.0 * gFeedOvertravel;
        edges.rimOpacity = fmin(0.28, 0.25 * fabs(tension)) * shape.glassAlpha;
        edges.topEdgeSheen = 0.6 + 0.35 * tanh(2.0 * tension);
        edges.bottomEdgeSheen = 1.2 - edges.topEdgeSheen;
        edges.cornerSoftness = 1.0;
        edges.shadowRadius = 7.0;
        edges.shadowOffsetY = 2.0;
        DKGlassApplyDockOptics(edges, gSiriaiFillLight, shape.glassAlpha, exact);
        if (materialOnly) return;
        DKGlassApplyFeedItemsExplicit(sx, sy, shape.iconScale, shape.iconOffsetY,
                                      shape.captionOffsetY, shape.captionScale,
                                      shape.captionAlpha, shape.iconAlpha,
                                      gDockMotion.frame.iconLagY * shape.iconAlpha, exact);
        if (gBar) {
            CGFloat badgeAlpha = (CGFloat)shape.iconAlpha
                * (gCachedHideDotPref ? (CGFloat)(1.0 - DKSiriaiSmoothstep(0.12, 0.48, progress)) : 1.0);
            DKGlassApplyCachedBadgeAlpha(badgeAlpha, exact);
        }
        DKGlassPublishDockTop(exact);
    }];
    [CATransaction commit];
}

static void DKGlassApplyFeedMotionExact(CGFloat progress, BOOL exact) {
    if (gGlassTikTokOwned) DKGlassClearTikTokSpringAnimations();
    CGFloat width = CGRectGetWidth(gFeedCapsuleAtRest);
    CGFloat height = CGRectGetHeight(gFeedCapsuleAtRest);
    if (width <= 0.0 || height <= 0.0) return;
    CGFloat geometry = MIN(1.0, MAX(0.0, progress));
    gFeedProgress = geometry;
    gSubmittedDockFrame = gDockMotion.frame;
    gSubmittedMaterial = gSiriaiMaterialProgress;
    gSubmittedBreath = gSiriaiBreathTakeoverScale;
    if (gHostSide == DKTabBarCollapseSideSiriai) {
        DKGlassApplySiriaiMotion(geometry, exact, NO);
        return;
    }
    BOOL hasCamera = !CGRectIsEmpty(gFeedCameraAtRest);
    CGFloat camera = hasCamera ? CGRectGetWidth(gFeedCameraAtRest) : 0.0;
    CGFloat gap = hasCamera ? kDKPlusKeyGap : 0.0;
    CGFloat x = CGRectGetMinX(gFeedCapsuleAtRest), y = CGRectGetMinY(gFeedCapsuleAtRest);
    CGFloat bottomLimit = gDouyinBar ? (CGRectGetMaxY(gDouyinBar.bounds) - y) : (height + 16.0);
    BOOL lightPage = gSiriaiFillLight || (gInkStyle == UIUserInterfaceStyleLight);
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled() || !gCachedPhysicsEnabled;
    double anchorP = isfinite(gDockMotion.grabProgress)
        ? DKDockLimit(gDockMotion.grabProgress, 0.0, 1.0)
        : (gFeedCompact ? 1.0 : 0.0);
    BOOL tableScrolling = gPagingFeedTable
        && (gPagingFeedTable.isDragging || gPagingFeedTable.isDecelerating || DKVideoSwitchSpeedIsAnimatingTable(gPagingFeedTable));
    double hudGeometry = exact ? geometry
        : DKTikTokResolveCalmHUDProgress(geometry, anchorP, gDockMotion.macroGoal,
                                         gDockMotion.held, tableScrolling ? 1 : 0);
    DKTikTokDockGeometry layoutShape = DKTikTokDockShape(
        width, height, gFeedCompactCapsuleWidth, camera, gap, gFeedBaseScaleY, hudGeometry, 0.0);
    if (layoutShape.capsuleWidth > 0.0 && layoutShape.capsuleHeight > 0.0) {
        gLayoutCapsuleFrame = CGRectMake(x + layoutShape.capsuleCenterX - layoutShape.capsuleWidth * 0.5,
                                         y + layoutShape.capsuleCenterY - layoutShape.capsuleHeight * 0.5,
                                         layoutShape.capsuleWidth, layoutShape.capsuleHeight);
        if (hasCamera && layoutShape.cameraScale > 1e-4) {
            CGFloat camD = camera * layoutShape.cameraScale;
            gLayoutCameraFrame = CGRectMake(x + layoutShape.cameraX - camD * 0.5,
                                            y + layoutShape.cameraY - camD * 0.5, camD, camD);
        } else {
            gLayoutCameraFrame = CGRectZero;
        }
    }

    // 底栏本体全量液态物理引擎（解耦静止 HUD 文案/头像）：
    // · 将 liveMicro 直接送入 DKTikTokDockShapeLiquid，完整激活 optics.liftY 纵向悬浮上浮(-4.75pt)/下压缓冲(+2.41pt)、
    //   体积守恒纵伸横敛/纵压横展以及快速滑动时的流体动量脉冲，使「上微提、下微拉、快速滑动」真正体现为底栏本身的鲜明 Q 弹物理反馈！
    double travelFromGrab = fabs(geometry - anchorP);
    double uTension = DKDockLimit((travelFromGrab - 0.04) / 0.36, 0.0, 1.0);
    double tensionHandoff = 1.0 - uTension * uTension * uTension * (uTension * (uTension * 6.0 - 15.0) + 10.0);
    double liveMicro = reduceMotion ? 0.0
        : DKTikTokResolveBodyMicroDrive(gDockMotion.frame.strain,
                                        gDockMotion.frame.velocity,
                                        gDockMotion.frame.fingerVelocity,
                                        travelFromGrab,
                                        gDockMotion.held);
    double liveTension = reduceMotion ? 0.0
        : DKDockLimit((gDockMotion.frame.velocity * 0.14 + gDockMotion.frame.strain * 0.50)
                      * (0.28 + 0.72 * tensionHandoff), -1.0, 1.0);
    DKTikTokLiquidOptics optics = {0};
    DKTikTokDockGeometry shape = DKTikTokDockShapeLiquid(
        width, height, gFeedCompactCapsuleWidth, camera, gap, gFeedBaseScaleY, bottomLimit,
        geometry + gFeedOvertravel, liveTension, liveMicro * 0.62, gDockMotion.frame.directionBlend,
        lightPage ? 1 : 0, reduceMotion ? 1 : 0, &optics);
    if (shape.capsuleWidth <= 0.0 || shape.capsuleHeight <= 0.0) return;
    CGFloat iconScaleBreath = 1.0;
    CGFloat iconFollowDelta = (CGFloat)(optics.iconFollowY * 0.35);
    CGRect capsule = CGRectMake(x + shape.capsuleCenterX - shape.capsuleWidth * 0.5,
                                 y + shape.capsuleCenterY - shape.capsuleHeight * 0.5,
                                 shape.capsuleWidth, shape.capsuleHeight);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        if (gBar && gBar.alpha != 1.0) gBar.alpha = 1.0;
        if (gDockLensCarrier && gDockLensCarrier.opacity != 1.0f) gDockLensCarrier.opacity = 1.0f;
        DKGlassApplyFeedFrame(capsule, shape.scaleX, shape.scaleY,
                              CGPointMake(x + shape.cameraX, y + shape.cameraY), shape.cameraScale, 1.0, 1.0, exact);
        DKAudioVisualizerSyncDockPose(gDouyinBar, gCapsuleFrame,
                                      CGRectIsEmpty(gFeedCameraFrame) ? CGRectNull : gFeedCameraFrame,
                                      1.0, 1.0);
        if (gPlatter && (exact ? (gPlatter.alpha != 1.0) : (fabs(gPlatter.alpha - 1.0) > 1e-4))) gPlatter.alpha = 1.0;
        DKGlassApplyDockOptics(optics, lightPage, 1.0, exact);
        DKGlassApplyFeedItemsExplicit(shape.scaleX, shape.scaleY, shape.iconScale * iconScaleBreath,
                                      shape.iconOffsetY, shape.captionOffsetY,
                                      shape.captionScale, shape.captionAlpha, 1.0,
                                      (CGFloat)gDockMotion.frame.iconLagY + iconFollowDelta, exact);
        if (gBar && gCachedHideDotPref) {
            CGFloat badgeAlpha = (CGFloat)(1.0 - DKSiriaiSmoothstep(0.12, 0.48, geometry));
            DKGlassApplyCachedBadgeAlpha(badgeAlpha, exact);
        }
        DKGlassPublishDockTop(exact);
    }];
    [CATransaction commit];
}

static void DKGlassApplyFeedMotion(CGFloat progress) {
    DKGlassApplyFeedMotionExact(progress, NO);
}

static BOOL gDKGlassLayoutInProgress = NO;

// 胶囊与拍摄圆键作为一组在抖音底栏内水平居中，项目少了只缩短胶囊、不拉长。
// UITabBar 宽度按目标胶囊宽 + 两侧内缩写入后立即布局再量；量到的值变了就按新值再来一轮，首帧也一次到位。
//
// 尺寸设置：胶囊高 62pt 由 UIKit 内部决定，改 platter 或 UITabBar 的 frame 都会被写回，
// 「胶囊高度」只能对整个 UITabBar 等比缩放，图标、文字、选中透镜随之缩放；拍摄圆键是自建视图，直接改直径。
// 两者都以默认几何的底边为锚，离屏幕底边的距离不变。
//
// UITabBar 带变换后 frame 没有定义，宽度写 bounds、位置写 center。定位用实测胶囊宽，
// 平移与缩放都不改 bounds，不会再触发重排。写入先比较，不会形成布局环。
static void DKGlassLayoutGlass(AWENormalModeTabBar *douyinBar, NSUInteger reference) API_AVAILABLE(ios(26.0)) {
    BOOL wasInLayout = gDKGlassLayoutInProgress;
    gDKGlassLayoutInProgress = YES;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    @try {
        [UIView performWithoutAnimation:^{
            CGSize size = douyinBar.bounds.size;
            if (DKGlassMetricChanged(size.width, gMetricsBarWidth)) {
                gMetrics = kDKGlassFallbackMetrics;
                gMetricsBarWidth = size.width;
                gInsetMeasured = NO;
            }

            // 拍摄按钮被移除时圆键一并隐藏。
            BOOL available = gPlusButton != nil;
            BOOL hidePlus = !available || gNativeCoverActive;
            if (gPlusKey.isHidden != hidePlus) gPlusKey.hidden = hidePlus;

            CGFloat dockScale = DKDockScaleFactor();
            CGFloat dockLength = DKDockLengthFactor();
            CGFloat dockHeight = DKDockHeightFactor();
            CGFloat capsuleScale = DKGlassSizeFactor(DKKeyGlassTabBarCapsuleHeight);
            CGFloat capsuleScaleX = capsuleScale * dockScale * dockLength;
            CGFloat capsuleScaleY = capsuleScale * dockScale * dockHeight;
            CGFloat plusScale = DKGlassSizeFactor(DKKeyGlassTabBarPlusSize) * dockScale * dockHeight;
            CGFloat plusGap = kDKPlusKeyGap * dockScale;
            CGFloat length = DKGlassSizeFactor(DKKeyGlassTabBarCapsuleLength);
            NSUInteger count = gBar.items.count;
            UIView *host = DKGlassHostView();
            static CGSize sLastMeasuredHostSize = {0.0, 0.0};
            static NSUInteger sLastMeasuredCount = NSNotFound;
            static NSUInteger sLastMeasuredRef = NSNotFound;
            static CGFloat sLastMeasuredLength = -1.0;
            BOOL canReusePlatter = (gPlatter != nil && gPlatter.window != nil && [gPlatter isDescendantOfView:gBar]
                                    && gInsetMeasured
                                    && fabs(sLastMeasuredHostSize.width - size.width) < 0.01
                                    && fabs(sLastMeasuredHostSize.height - size.height) < 0.01
                                    && sLastMeasuredCount == count
                                    && sLastMeasuredRef == reference
                                    && fabs(sLastMeasuredLength - length) < 0.0005);
            UIView *platterView = canReusePlatter ? gPlatter : nil;
            Class buttonClass = NSClassFromString(kDKTabButtonClass);
            NSMutableArray<UIView *> *buttons = [NSMutableArray array];
            if (!canReusePlatter) {
                for (NSUInteger pass = 0; pass < 2; pass++) {
                    gGeometryTarget = DKGlassCapsuleWidth(count, reference, size.width, length);
                    CGFloat barWidth = gGeometryTarget + 2.0 * gMetrics.inset;
                    CGRect barBounds = host.bounds;
                    if (fabs(CGRectGetWidth(barBounds) - barWidth) > 0.01 || CGRectGetHeight(barBounds) != size.height) {
                        host.bounds = CGRectMake(0.0, 0.0, barWidth, size.height);
                    }
                    [host layoutIfNeeded];
                    platterView = DKGlassFindPlatter(gBar);
                    [buttons removeAllObjects];
                    DKGlassCollectTabButtons(platterView, buttonClass, buttons);
                    if (!DKGlassMeasure(platterView, buttons, count, length)) break;
                }
                if (platterView) {
                    sLastMeasuredHostSize = size;
                    sLastMeasuredCount = count;
                    sLastMeasuredRef = reference;
                    sLastMeasuredLength = length;
                }
            }
            gGeometryCount = count;
            gGeometryReference = reference;
            gPlatter = platterView;
            // 找到 platter 就顺手把它的玻璃换成 Clear。放在所有提前 return 之前：
            // 拍摄按钮被移除时下面会早退，但胶囊材质照样要生效。
            BOOL changedGlass = DKGlassApplyPlatterGlass(platterView, gGlassStyle);
            DKGlassSyncPlatterSelection(platterView, DKGlassTabBarUsesMatte(), DKGlassTabBarUsesSakuraSelected(), gInkStyle);
            UIView *collapsePlatter = DKGlassFindCollapsePlatter();
            DKGlassApplyPlatterGlass(collapsePlatter, gGlassStyle);

            // 实测量都在 UITabBar 自身坐标里，不受它的缩放影响。
            CGRect platter = platterView ? [platterView convertRect:platterView.bounds toView:gBar] : CGRectZero;
            gDockPlatterInBar = platter;
            BOOL measured = CGRectGetWidth(platter) > 0.0;
            CGFloat capsule = measured ? CGRectGetWidth(platter) : gGeometryTarget;
            CGFloat capsuleX = measured ? CGRectGetMinX(platter) : gMetrics.inset;
            // 默认几何下胶囊的底边；UITabBar 不缩放时 y 为 0，两套坐标同值。
            CGFloat bottom = gMetrics.top + gMetrics.height;
            CGFloat capsuleWidth = capsule * capsuleScaleX;
            CGFloat diameter = gMetrics.height * plusScale;
            gGeometryMeasured = capsule;

            // 纵向取默认胶囊带：iPad 两侧元素按钮按它排高度，不随尺寸设置变化。
            CGFloat group = capsuleWidth + (available ? plusGap + diameter : 0.0);
            CGRect groupFrame = CGRectMake((size.width - group) / 2.0, gMetrics.top, group, gMetrics.height);
            // iPad 可把玻璃组靠到左端 / 右端，两侧元素按钮随之重排（见 DKGlassPadElements.xm）。
            groupFrame.origin.x = DKGlassPadGroupLeft(douyinBar, groupFrame);
            CGFloat left = CGRectGetMinX(groupFrame);
            CGFloat capsuleHeight = gMetrics.height * capsuleScaleY;
            CGRect capsuleFrame = CGRectMake(left, bottom - capsuleHeight, capsuleWidth, capsuleHeight);
            BOOL followsFeed = DKTabBarCollapseUsesFeedMotion(gHostSide);
            gCapsuleBar = douyinBar;
            CGRect barBounds = host.bounds;
            CGPoint center = CGPointMake(left - capsuleScaleX * (capsuleX - CGRectGetMidX(barBounds)),
                                        bottom - capsuleScaleY * (bottom - CGRectGetMidY(barBounds)));
            CGRect keyFrame = CGRectMake(left + capsuleWidth + plusGap, bottom - diameter, diameter, diameter);
            if (followsFeed) {
                CGRect prevCapsuleRest = gFeedCapsuleAtRest;
                CGRect prevCameraRest = gFeedCameraAtRest;
                CGPoint prevHostRest = gFeedHostAtRest;
                gFeedBaseScaleX = capsuleScaleX;
                gFeedBaseScaleY = capsuleScaleY;
                gFeedCapsuleAtRest = capsuleFrame;
                if (!DKGlassUsesTikTok() && douyinBar.window && !gNativeCoverActive) DKGlassPrepareFeedDisplayLink();
                gFeedHostAtRest = center;
                gFeedCameraAtRest = available ? keyFrame : CGRectZero;
                CGFloat accessory = available ? (plusGap * 0.82 + diameter * kDKFeedCompactHeight) : 0.0;
                CGFloat minItemWidth = 44.0 * MIN(1.0, capsuleScaleX);
                gFeedCompactCapsuleWidth = MIN(capsuleWidth, MAX(MIN(capsuleWidth, count * minItemWidth), group * kDKFeedCompactWidth - accessory));
                BOOL restChanged = !CGRectEqualToRect(prevCapsuleRest, gFeedCapsuleAtRest)
                    || !CGRectEqualToRect(prevCameraRest, gFeedCameraAtRest)
                    || !CGPointEqualToPoint(prevHostRest, gFeedHostAtRest);
                if (!DKGlassUsesTikTok() && DKDockMotionSetPhysicsEnabled(&gDockMotion, DKDockPhysicsEnabled())) {
                    gFeedProgress = gDockMotion.frame.progress;
                    gFeedOvertravel = 0.0;
                    DKGlassStopSiriaiBreath();
                    DKGlassClearTikTokOptics();
                    if (!gDockMotion.frame.settled) DKGlassStartFeedDisplayLink();
                }
                if (gHostSide == DKTabBarCollapseSideSiriai) {
                    BOOL hideLine = DKPrefBool(DKKeySiriaiHideLine);
                    if (hideLine != gSiriaiHidesLine) {
                        BOOL wasFading = gSiriaiFadingLine || gSiriaiMaterialProgress > DKSiriaiWhiteProgress;
                        gSiriaiHidesLine = hideLine;
                        gSiriaiFadingLine = NO;
                        gSiriaiFadeGeneration++;
                        if (wasFading && !hideLine && !gFeedFollowing && gFeedCompact && !gNativeCoverActive) {
                            DKGlassStartFeedDisplayLink();
                        }
                        if (!gNativeCoverActive && !DKGlassFeedPhysicsActive() && gFeedCompact && hideLine) DKGlassScheduleSiriaiFade();
                    }
                }
                if (!gNativeCoverActive && !DKGlassFeedPhysicsActive()) {
                    gFeedProgress = gFeedCompact ? 1.0 : 0.0;
                    if (gHostSide == DKTabBarCollapseSideSiriai) {
                        gSiriaiMaterialProgress = DKGlassFeedRestTarget(gFeedCompact);
                    }
                }
                // 只复用本轮最终量过的按钮；材质切换可能替换内容，需重新读取。
                if (changedGlass || canReusePlatter) {
                    [buttons removeAllObjects];
                    DKGlassCollectTabButtons(platterView, buttonClass, buttons);
                }
                DKGlassPrepareFeedItems(platterView, buttons);
                if (available) {
                    CGRect bounds = CGRectMake(0.0, 0.0, diameter, diameter);
                    if (!CGRectEqualToRect(gPlusKey.bounds, bounds)) gPlusKey.bounds = bounds;
                }
                if (DKGlassUsesTikTok()) {
                    DKGlassEnsureTikTokInit();
                    if (!gGlassTikTokOwned || restChanged || ![gBar.layer animationForKey:kDKGlassTikTokBarAnimKey]) {
                        double p = gFeedCompact ? 1.0 : 0.0;
                        DKGlassApplyTikTokSpringPose(gFeedCompact, p, 0.0,
                                                     kDKTikTokSpringOmega0, kDKTikTokSpringZeta, 0.0, NO);
                        DKGlassPublishDockTop(YES);
                    }
                } else {
                    DKGlassApplyFeedMotionExact(gFeedProgress, !DKGlassFeedPhysicsActive());
                }
            } else {
                gCapsuleFrame = capsuleFrame;
                gFeedCameraFrame = (available && !gCollapsed) ? keyFrame : CGRectZero;
                gLayoutCapsuleFrame = gCapsuleFrame;
                gLayoutCameraFrame = gFeedCameraFrame;
                if (gBar && gBar.alpha != 1.0) gBar.alpha = 1.0;
                if (gDockLensCarrier && gDockLensCarrier.opacity != 1.0f) gDockLensCarrier.opacity = 1.0f;
                DKGlassSetViewGeometry(host, CGAffineTransformMakeScale(capsuleScaleX, capsuleScaleY), center, YES);
                DKGlassPlaceCollapsePlatter(collapsePlatter, size.width, left, capsuleX, capsuleScaleY);
                DKGlassPadElementsLayout(douyinBar, groupFrame);
                if (available && !CGRectEqualToRect(gPlusKey.frame, keyFrame)) gPlusKey.frame = keyFrame;
                DKGlassPublishDockTop(YES);
            }
            if (!available) return;

            CGFloat plusAlpha = gCollapsed ? 0.0 : 1.0;
            if (!followsFeed && gPlusKey.alpha != plusAlpha) gPlusKey.alpha = plusAlpha;

            CGRect bounds = gPlusKey.bounds;
            CGFloat iconInset = DKGlassPlusIconInset();
            CGRect iconFrame = CGRectInset(bounds, iconInset, iconInset);
            CGRect iconBounds = (CGRect){ CGPointZero, iconFrame.size };
            CGPoint iconCenter = CGPointMake(CGRectGetMidX(iconFrame), CGRectGetMidY(iconFrame));
            if (!CGRectEqualToRect(gPlusIcon.bounds, iconBounds)) gPlusIcon.bounds = iconBounds;
            if (!CGRectEqualToRect(gPlusAccent.bounds, iconBounds)) gPlusAccent.bounds = iconBounds;
            if (!CGPointEqualToPoint(gPlusIcon.center, iconCenter)) gPlusIcon.center = iconCenter;
            if (!CGPointEqualToPoint(gPlusAccent.center, iconCenter)) gPlusAccent.center = iconCenter;
            if (!CGRectEqualToRect(gPlusHit.frame, bounds)) gPlusHit.frame = bounds;

            DKGlassSyncPlusIcon(gPlusButton);
        }];
    } @finally {
        gDKGlassLayoutInProgress = wasInLayout;
        [CATransaction commit];
    }
}

// 抖音自绘底栏的内容隐去：背景层与按钮都不可见、不接收触摸，交互交给覆盖其上的玻璃底栏。
// 只动内容，不动底栏自身的 hidden/alpha——那是抖音的显隐状态，玻璃底栏靠继承跟随它。
//
// 驱动点是抖音底栏的 layoutSubviews，每帧都会走到这里，因此所有写入都必须先比较：
// 值没变还照写会让 UITabBar 反复重新布局，把系统的选中状态与长按拖动手势冲掉。
static char kDKGlassSuppressedNativeViewsKey;
static NSHashTable<UIView *> *gGlassSuppressedFakeViews = nil;

static void DKGlassSuppressFakeTabBarViews(UITabBar *fakeBar) {
    if (!fakeBar || DKInstagramBottomDockActive()) return;
    if (!fakeBar.layer.isHidden) {
        fakeBar.layer.hidden = YES;
    }
    if (fakeBar.backgroundColor && CGColorGetAlpha(fakeBar.backgroundColor.CGColor) > 0.001) {
        fakeBar.backgroundColor = UIColor.clearColor;
    }
    if (!gGlassSuppressedFakeViews) gGlassSuppressedFakeViews = [NSHashTable weakObjectsHashTable];
    for (UIView *sub in fakeBar.subviews) {
        [gGlassSuppressedFakeViews addObject:sub];
        DKTabBarNativeContentSetSuppressed(sub, YES, YES);
        if (DKAdjustFadeFactor(sub) != 0.0) DKAdjustFade(sub, 0.0, CGSizeZero);
    }
}

static void DKGlassRestoreSuppressedFakeTabBarViews(void) {
    if (!gGlassSuppressedFakeViews || gGlassSuppressedFakeViews.count == 0) return;
    if (!DKInstagramBottomDockActive() && !DKVideoFullscreenOn()) {
        for (UIView *sub in gGlassSuppressedFakeViews.allObjects) {
            DKTabBarNativeContentSetSuppressed(sub, NO, YES);
            if (DKAdjustFadeFactor(sub) == 0.0) DKAdjustFade(sub, 1.0, CGSizeZero);
        }
    }
    [gGlassSuppressedFakeViews removeAllObjects];
}

static UIView *DKGlassDirectIvarView(UIView *owner, const char *ivarName) {
    if (!owner || !ivarName) return nil;
    Ivar iv = class_getInstanceVariable(owner.class, ivarName);
    if (!iv) return nil;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || enc[0] != '@') return nil;
    id val = object_getIvar(owner, iv);
    return [val isKindOfClass:UIView.class] ? (UIView *)val : nil;
}

static UIView *DKGlassCustomCoverRootInBar(AWENormalModeTabBar *bar) {
    if (!bar) return nil;
    UIView *cover = DKGlassValue(bar, @"customCoverView");
    if (![cover isKindOfClass:UIView.class] || cover.isHidden || cover.alpha <= 0.01) return nil;
    UIView *cur = cover;
    while (cur.superview && cur.superview != bar) {
        cur = cur.superview;
    }
    return (cur.superview == bar) ? cur : nil;
}

static void DKGlassSetDouyinContentVisible(AWENormalModeTabBar *douyinBar, NSArray *buttons, BOOL visible) {
    NSMapTable<UIView *, NSNumber *> *suppressed = objc_getAssociatedObject(douyinBar, &kDKGlassSuppressedNativeViewsKey);
    if (visible) {
        for (UIView *view in suppressed.keyEnumerator) {
            BOOL button = [[suppressed objectForKey:view] boolValue];
            DKTabBarNativeContentSetSuppressed(view, NO, button);
            if (DKAdjustFadeFactor(view) == 0.0) DKAdjustFade(view, 1.0, CGSizeZero);
        }
        objc_setAssociatedObject(douyinBar, &kDKGlassSuppressedNativeViewsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKGlassRestoreSuppressedFakeTabBarViews();
    } else {
        if (!douyinBar) return;
        if (douyinBar.backgroundColor && CGColorGetAlpha(douyinBar.backgroundColor.CGColor) > 0.001) {
            douyinBar.backgroundColor = UIColor.clearColor;
        }
        UITabBarController *tbc = DKGlassControllerForView(douyinBar);
        if (tbc.tabBar && (UIView *)tbc.tabBar != (UIView *)douyinBar) {
            DKGlassSuppressFakeTabBarViews(tbc.tabBar);
        }
        if (!suppressed) {
            suppressed = [NSMapTable weakToStrongObjectsMapTable];
            objc_setAssociatedObject(douyinBar, &kDKGlassSuppressedNativeViewsKey, suppressed, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIView *host = DKGlassHostView();
        UIView *coverRoot = DKGlassCustomCoverRootInBar(douyinBar);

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
            UIView *bgv = DKGlassDirectIvarView(douyinBar, kNativeBgIvars[i]);
            if (bgv && bgv != host && bgv != gPlusKey && bgv != gGlassTransitionSnapshotView && bgv != coverRoot) {
                if (![suppressed objectForKey:bgv]) [suppressed setObject:@NO forKey:bgv];
                DKTabBarNativeContentSetSuppressed(bgv, YES, NO);
                if (DKAdjustFadeFactor(bgv) != 0.0) DKAdjustFade(bgv, 0.0, CGSizeZero);
            }
        }

        NSArray *fallbackBackdrops = @[ DKGlassValue(douyinBar, @"backgroundView") ?: NSNull.null,
                                        DKGlassValue(douyinBar, @"awe_blurView") ?: NSNull.null,
                                        DKGlassValue(douyinBar, @"separatorLine") ?: NSNull.null,
                                        DKGlassValue(douyinBar, @"skinContainerView") ?: NSNull.null,
                                        DKGlassValue(douyinBar, @"darkBackgroundImageView") ?: NSNull.null,
                                        DKGlassValue(douyinBar, @"lightBackgroundImageView") ?: NSNull.null,
                                        DKGlassValue(douyinBar, @"compactModeBackgroundView") ?: NSNull.null ];
        for (id backdrop in fallbackBackdrops) {
            if (![backdrop isKindOfClass:UIView.class]) continue;
            UIView *bgv = (UIView *)backdrop;
            if (bgv == host || bgv == gPlusKey || bgv == gGlassTransitionSnapshotView || bgv == coverRoot) continue;
            if (![suppressed objectForKey:bgv]) [suppressed setObject:@NO forKey:bgv];
            DKTabBarNativeContentSetSuppressed(bgv, YES, NO);
            if (DKAdjustFadeFactor(bgv) != 0.0) DKAdjustFade(bgv, 0.0, CGSizeZero);
        }

        for (id button in buttons) {
            if (![button isKindOfClass:UIView.class]) continue;
            UIView *view = button;
            [suppressed setObject:@YES forKey:view];
            DKTabBarNativeContentSetSuppressed(view, YES, YES);
            if (DKAdjustFadeFactor(view) != 0.0) DKAdjustFade(view, 0.0, CGSizeZero);
        }

        // 与 INS 模式（Log 3）严格对齐：压制 AWENormalModeTabBar 下包括抖音自带 _UITabBarItemPlatterView 与过渡背景在内的全部非插件子视图。
        for (UIView *sub in douyinBar.subviews) {
            if (sub == host || sub == gPlusKey || sub == gGlassTransitionSnapshotView || sub == coverRoot) continue;
            if (DKAudioVisualizerOwnsView(sub) || DKGlassPadElementsOwnsView(douyinBar, sub)) continue;
            if (![suppressed objectForKey:sub]) [suppressed setObject:@YES forKey:sub];
            BOOL disableHit = [[suppressed objectForKey:sub] boolValue];
            DKTabBarNativeContentSetSuppressed(sub, YES, disableHit);
            if (DKAdjustFadeFactor(sub) != 0.0) DKAdjustFade(sub, 0.0, CGSizeZero);
        }

        if (coverRoot) {
            DKTabBarNativeContentSetSuppressed(coverRoot, NO, YES);
            if (DKAdjustFadeFactor(coverRoot) == 0.0) DKAdjustFade(coverRoot, 1.0, CGSizeZero);
            [suppressed removeObjectForKey:coverRoot];
        }
    }

    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        UIView *compactBackground = DKGlassValue(douyinBar, @"compactModeBackgroundView");
        DKAdjustFade(compactBackground, visible ? 1.0 : 0.0, compactBackground.bounds.size);
    }
}

// 4+1 参考态里胶囊的项目数：当前在镜像的项目，加上被「移除底栏项目」隐藏的。
// 抖音或其他插件自己藏起的按钮不算，那不是参考态的一部分。
static NSUInteger DKGlassReferenceCount(NSArray *buttons) {
    NSUInteger count = 0;
    for (id button in buttons) {
        UIView *view = [button isKindOfClass:UIView.class] ? button : nil;
        if (!view.superview) continue;
        if ([DKGlassValue(button, @"type") longLongValue] == kDKPlusButtonType) continue;
        if (!view.isHidden || DKTabBarRemovalHides(view)) count++;
    }
    return count;
}

#pragma mark - 挂载与拆除

static void DKGlassTeardown(AWENormalModeTabBar *douyinBar, BOOL restoreNative) {
    gPagingFeedTable = nil;
    DKGlassClearPublishedDock();
    if (restoreNative) DKGlassSetDouyinContentVisible(douyinBar, nil, YES);
    DKTabBarCollapseDetach();
    DKGlassResetDirectPan();
    if (gDockDirectPan) {
        [gDockDirectPan.view removeGestureRecognizer:gDockDirectPan];
        gDockDirectPan = nil;
    }
    DKGlassClearTikTokOptics();
    DKGlassClearTikTokSpringAnimations();
    gGlassTikTokSettleGen++;
    gGlassTikTokSpringInit = NO;
    DKTikTokScrollTriggerReset(&gGlassTikTokTrigger);
    DKTikTokSpringReset(&gGlassTikTokSpring, 0);
    [gFeedDisplayLink invalidate];
    gFeedDisplayLink = nil;
    gFeedSpringTarget = nil;
    gFeedMotionDeferredUpdate = NO;
    gFeedWasDeferringLayout = NO;
    gFeedLastBarSize = CGSizeZero;
    gFeedProgress = 0.0;
    gFeedDragTarget = 0.0;
    gFeedFollowing = NO;
    gFeedOvertravel = 0.0;
    gHasDockPose = NO;
    DKDockMotionReset(&gDockMotion, 0, 0);
    gFeedHasLastItemState = NO;
    gDockDirectDragActive = NO;
    gPendingTabIndex = NSNotFound;
    gPendingTabDeadline = 0.0;
    gFastTap = nil;
    gFeedLastFrame = 0.0;
    DKGlassStopSiriaiBreath();
    gSiriaiBreathTakeoverScale = 1.0;
    gFeedBarInteractive = YES;
    gFeedCameraInteractive = YES;
    [gSiriaiMinimumFill removeFromSuperlayer];
    gSiriaiMinimumFill = nil;
    gSiriaiAppliedPalette = -1;
    gSiriaiFillSheen = 0;
    gSiriaiMaterialProgress = 1.0;
    gSiriaiHidesLine = NO;
    gSiriaiFadingLine = NO;
    gSiriaiFadeGeneration++;
    gFeedSessionGeneration++;
    gFeedCapsuleAtRest = CGRectZero;
    gFeedCameraAtRest = CGRectZero;
    gFeedDockItems = nil;
    [gGlassTransitionSnapshotView removeFromSuperview];
    gGlassTransitionSnapshotView = nil;
    [DKGlassHostView() removeFromSuperview];
    [gPlusKey removeFromSuperview];
    gBarHost.delegate = nil;
    gBarHost = nil;
    gHostSide = DKTabBarCollapseSideOff;
    gCollapsed = NO;
    gFeedCompact = NO;
    gFeedSelectedTab = nil;
    gCollapsePlatter = nil;
    gCollapseDot = nil;
    gBar = nil;
    gNativeCoverActive = NO;
    gCapsuleBar = nil;
    gCapsuleFrame = CGRectZero;
    gDockPlatterInBar = CGRectZero;
    gFeedCameraFrame = CGRectZero;
    gPlatter = nil;
    gPlusKey = nil;
    gPlusIcon = nil;
    gPlusAccent = nil;
    gPlusStyleApplied = DKPlusStyleDefault;
    gPlusHit = nil;
    gPlusButton = nil;
    gPlusSourceIcon = nil;
    gProxy = nil;
    gItemKinds = nil;
    gItemButtons = nil;
    gItemTabIDs = nil;
    gSignature = nil;
    // 重新开启时材质要能重新装上；platter 玻璃的记录挂在 platter 上，随新底栏一起重建。
    // 探测结果不复位，那是设备能力，一次为准。
    gGlassStyle = UIUserInterfaceStyleUnspecified;
    gGlassMaterialStyle = UIUserInterfaceStyleUnspecified;
    gInkStyle = UIUserInterfaceStyleUnspecified;
    gInkHostColor = nil;
    gPlusIconInkStyle = UIUserInterfaceStyleUnspecified;
    // 玻璃底栏是可视化的落位基准，它一撤可视化必须跟着撤，否则会留下一层孤儿视图。
    DKAudioVisualizerLayout(douyinBar);
    DKGlassPadElementsLayout(douyinBar, CGRectNull);
    if (restoreNative) DKProgressOffsetRefreshDock();
}

// UIKit 在角标/图标更新或内部重排时会直接驱动 UITabBar layoutSubviews 而不经过抖音底栏，
// 立即同步动态底栏姿态可防止图标、标题与玻璃材质在单帧内回跳闪烁。
@interface DKGlassManagedTabBar : UITabBar
@end

@implementation DKGlassManagedTabBar

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self == gBar && !self.window) {
        [gSiriaiMinimumFill removeFromSuperlayer];
        DKGlassClearPublishedDock();
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (gDKGlassLayoutInProgress || self != gBar || !DKTabBarCollapseUsesFeedMotion(gHostSide)) return;
    if (CGRectGetWidth(gFeedCapsuleAtRest) <= 0.0) return;
    gDKGlassLayoutInProgress = YES;
    @try {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        @try {
            [UIView performWithoutAnimation:^{
                BOOL itemsIntact = [gPlatter isDescendantOfView:self] && gFeedDockItems.count != 0;
                for (DKFeedDockItemView *part in gFeedDockItems) {
                    if (!itemsIntact) break;
                    itemsIntact = part.buttonLayer.superlayer && [part.icon isDescendantOfView:gPlatter];
                }
                if (DKGlassUsesTikTok() && gGlassTikTokOwned) {
                    BOOL barAnimRunning = [gBar.layer animationForKey:kDKGlassTikTokBarAnimKey] != nil;
                    if (itemsIntact && barAnimRunning) {
                        gDockPlatterInBar = [gPlatter convertRect:gPlatter.bounds toView:self];
                        return;
                    }
                    if (!itemsIntact) {
                        UIView *platterView = DKGlassFindPlatter(self);
                        if (platterView) {
                            gPlatter = platterView;
                            if (gGlassStyle != UIUserInterfaceStyleUnspecified) {
                                DKGlassApplyPlatterGlass(platterView, gGlassStyle);
                            }
                            gDockPlatterInBar = [platterView convertRect:platterView.bounds toView:self];
                            NSMutableArray<UIView *> *buttons = [NSMutableArray array];
                            DKGlassCollectTabButtons(platterView, NSClassFromString(kDKTabButtonClass), buttons);
                            if (buttons.count) DKGlassPrepareFeedItems(platterView, buttons);
                        }
                    } else {
                        gDockPlatterInBar = [gPlatter convertRect:gPlatter.bounds toView:self];
                    }
                    if (!barAnimRunning || !itemsIntact) {
                        double p = gFeedCompact ? 1.0 : 0.0;
                        DKGlassApplyTikTokSpringPose(gFeedCompact, p, 0.0,
                                                     kDKTikTokSpringOmega0, kDKTikTokSpringZeta, 0.0, NO);
                    }
                    return;
                }
                BOOL cachedItemsMatch = DKGlassFeedPhysicsActive() && itemsIntact;
                if (cachedItemsMatch) {
                    // UIKit may reposition its platter independently of the host.
                    gDockPlatterInBar = [gPlatter convertRect:gPlatter.bounds toView:self];
                    // 120Hz 动画进行中仅同步按钮子层变换，不越过 DisplayLink 重复重写宿主帧与进度条布局。
                    if (gFeedHasLastItemState) {
                        DKGlassReapplyCurrentFeedItems();
                        return;
                    }
                } else {
                    UIView *platterView = DKGlassFindPlatter(self);
                    if (platterView) {
                        gPlatter = platterView;
                        if (gGlassStyle != UIUserInterfaceStyleUnspecified) {
                            DKGlassApplyPlatterGlass(platterView, gGlassStyle);
                        }
                        gDockPlatterInBar = [platterView convertRect:platterView.bounds toView:self];
                        NSMutableArray<UIView *> *buttons = [NSMutableArray array];
                        DKGlassCollectTabButtons(platterView, NSClassFromString(kDKTabButtonClass), buttons);
                        if (buttons.count) DKGlassPrepareFeedItems(platterView, buttons);
                    }
                }
                DKGlassApplyFeedMotionExact(gFeedProgress, !DKGlassFeedPhysicsActive());
            }];
        } @finally {
            [CATransaction commit];
        }
    } @finally {
        gDKGlassLayoutInProgress = NO;
    }
}

@end

// 不写 UITabBar 的 delegate / items：控制器管理的底栏写入会抛异常。
static void DKGlassMakeBar(DKTabBarCollapseSide side, CGRect frame) API_AVAILABLE(ios(26.0)) {
    gHostSide = side;
    DKDockMotionReset(&gDockMotion, side == DKTabBarCollapseSideSiriai, 0);
    if (side == DKTabBarCollapseSideOff || DKTabBarCollapseUsesFeedMotion(side)) {
        gBar = [[DKGlassManagedTabBar alloc] initWithFrame:frame];
        gBar.delegate = gProxy;
        DKGlassFastTapRecognizer *fastTap = [[DKGlassFastTapRecognizer alloc] init];
        gFastTap = fastTap;
        fastTap.cancelsTouchesInView = NO;
        fastTap.delaysTouchesBegan = NO;
        fastTap.delaysTouchesEnded = NO;
        fastTap.delegate = gProxy;
        [gBar addGestureRecognizer:fastTap];
        return;
    }
    gBarHost = [[UITabBarController alloc] init];
    gBarHost.delegate = gProxy;
    gBarHost.tabBarMinimizeBehavior = UITabBarMinimizeBehaviorOnScrollDown;
    gBarHost.view.backgroundColor = UIColor.clearColor;
    gBarHost.view.frame = frame;
    gBar = gBarHost.tabBar;
    gCollapseDot = [[UIView alloc] init];
    gCollapseDot.layer.cornerRadius = kDKCollapseDotSide / 2.0;
    gCollapseDot.userInteractionEnabled = NO;
    gCollapseDot.hidden = YES;
}

// Observe the real touch in window coordinates so a sub-point pull can reach the
// next display frame without waiting for UIKit's normal pan threshold.
@interface DKGlassDirectDockPan : UIGestureRecognizer <UIGestureRecognizerDelegate>
@end

@implementation DKGlassDirectDockPan {
    DKFeedPanState _pan;
    CGPoint _origin;
    CGPoint _lastPoint;
    NSTimeInterval _lastTime;
    CGFloat _velocityY;
    BOOL _hasVelocity;
    BOOL _ttMode;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    if (!DKGlassTabBarFeedReady() || DKTabBarCollapseHasActiveFeedPan()
        || gesture.view != gDouyinBar || !gesture.view.window) return NO;
    CGPoint point = [touch locationInView:gesture.view];
    BOOL inBar = gBar.userInteractionEnabled && !CGRectIsEmpty(gCapsuleFrame)
        && CGRectContainsPoint(CGRectInset(gCapsuleFrame, -8.0, -10.0), point);
    BOOL inPlus = gPlusKey && !gPlusKey.hidden && gPlusKey.userInteractionEnabled && !CGRectIsEmpty(gFeedCameraFrame)
        && CGRectContainsPoint(CGRectInset(gFeedCameraFrame, -6.0, -8.0), point);
    return inBar || inPlus;
}

- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other { return NO; }

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    if (self.numberOfTouches > 1 || touches.count != 1) {
        if (gDockDirectDragActive) {
            if (_ttMode) {
                DKGlassTabBarEndTikTokDrag(0.0, gFeedCompact ? 1 : 0, YES);
            } else {
                DKGlassTabBarEndFeedDrag2D(_pan.startedCompact, 0.0, 0.0, YES);
            }
            gDockDirectDragActive = NO;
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
    _ttMode = DKGlassUsesTikTok();
}

- (void)trackTouch:(UITouch *)touch ended:(BOOL)ended {
    CGPoint point = [touch locationInView:touch.window];
    CGFloat dx = point.x - _origin.x, dy = point.y - _origin.y;
    NSTimeInterval dt = touch.timestamp - _lastTime;
    if (dt > 0.0004) {
        CGFloat sampleY = (CGFloat)DKDockLimit((point.y - _lastPoint.y) / dt, -2500.0, 2500.0);
        if (!_hasVelocity) {
            _velocityY = sampleY;
            _hasVelocity = YES;
        } else {
            CGFloat blend = (CGFloat)(-expm1(-dt / 0.014));
            _velocityY += (sampleY - _velocityY) * blend;
        }
        _lastPoint = point;
        _lastTime = touch.timestamp;
    }

    if (self.state == UIGestureRecognizerStatePossible) {
        if (ended) {
            if (gDockDirectDragActive) {
                if (_ttMode) {
                    DKGlassTabBarEndTikTokDrag(_velocityY, -1, NO);
                } else {
                    DKGlassTabBarEndFeedDrag2D(_pan.startedCompact, 0.0, _velocityY, YES);
                }
                gDockDirectDragActive = NO;
            }
            self.state = UIGestureRecognizerStateFailed;
            return;
        }
        // 横向滑选完全让渡给 iOS 26 原生 _UILiquidLensView 透镜滑轨，绝不劫持晃动整个底栏。
        if (fabs(dx) >= 2.4 && fabs(dx) >= fabs(dy) * 1.15) {
            if (gDockDirectDragActive) {
                if (_ttMode) {
                    DKGlassTabBarEndTikTokDrag(0.0, gFeedCompact ? 1 : 0, YES);
                } else {
                    DKGlassTabBarEndFeedDrag2D(_pan.startedCompact, 0.0, 0.0, YES);
                }
                gDockDirectDragActive = NO;
            }
            self.state = UIGestureRecognizerStateFailed;
            return;
        }
        if (!gDockDirectDragActive) {
            if (!DKTikTokDirectPanShouldEngage(dx, dy)) return;
            if (DKTabBarCollapseHasActiveFeedPan()) {
                self.state = UIGestureRecognizerStateFailed;
                return;
            }
            if (_ttMode) {
                if (!DKGlassTabBarBeginTikTokDrag(0.0)) {
                    self.state = UIGestureRecognizerStateFailed;
                    return;
                }
                gDockDirectDragActive = YES;
            } else {
                BOOL caught = NO;
                if (!DKGlassTabBarBeginFeedDrag(_origin, &caught)) {
                    self.state = UIGestureRecognizerStateFailed;
                    return;
                }
                DKFeedPanReset(&_pan, DKGlassTabBarFeedCompact(), caught, DKGlassTabBarCurrentFeedShown());
                if (caught) {
                    _origin = point;
                    dx = dy = 0.0;
                }
                gDockDirectDragActive = YES;
            }
        }
        // 仅在明确纵向滑动时接管触摸，保留原生点击与横向跨栏滑选零延迟。
        if (DKFeedDirectPanClaimsTouch(dx, dy)) {
            self.state = UIGestureRecognizerStateBegan;
        }
    } else if (!gDockDirectDragActive) {
        return;
    } else if (!ended) {
        self.state = UIGestureRecognizerStateChanged;
    }

    if (_ttMode) {
        if (ended) {
            DKGlassTabBarUpdateTikTokDrag(dx, dy, _velocityY, 0.0, touch.timestamp);
            DKGlassTabBarEndTikTokDrag(_velocityY, -1, NO);
            gDockDirectDragActive = NO;
            self.state = UIGestureRecognizerStateEnded;
        } else {
            DKGlassTabBarUpdateTikTokDrag(dx, dy, _velocityY, 0.0, touch.timestamp);
        }
        return;
    }

    DKFeedPanDecision decision = DKFeedPanStep(&_pan, dx, dy, _velocityY, 0.0,
                                               DKGlassTabBarCurrentFeedShown(), ended);
    if (ended) {
        decision = DKFeedDockEndDecision(&_pan, decision, DKGlassTabBarCurrentFeedShown(),
                                         gHostSide == DKTabBarCollapseSideSiriai);
        DKGlassTabBarEndFeedDrag2D(decision.targetCompact, 0.0, _velocityY,
                                   decision.action != DKFeedPanActionCommit);
        gDockDirectDragActive = NO;
        self.state = UIGestureRecognizerStateEnded;
    } else if (decision.action == DKFeedPanActionUpdate || decision.action == DKFeedPanActionNone) {
        double target = DKFeedDirectMacroTarget(&_pan, decision, gHostSide == DKTabBarCollapseSideSiriai);
        DKGlassTabBarUpdateFeedDragMotion2D((CGFloat)target, dx * 0.24, dy, 0.0, _velocityY, point, touch.timestamp);
    }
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
    if (gDockDirectDragActive) {
        if (_ttMode) {
            DKGlassTabBarEndTikTokDrag(0.0, gFeedCompact ? 1 : 0, YES);
        } else {
            DKGlassTabBarEndFeedDrag2D(_pan.startedCompact, 0.0, 0.0, YES);
        }
    }
    gDockDirectDragActive = NO;
    self.state = self.state == UIGestureRecognizerStatePossible
        ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateCancelled;
}

- (void)reset {
    [super reset];
    if (gDockDirectDragActive && _ttMode) {
        DKGlassTabBarEndTikTokDrag(0.0, gFeedCompact ? 1 : 0, YES);
    }
    gDockDirectDragActive = NO;
    _ttMode = NO;
    _hasVelocity = NO;
    _velocityY = 0.0;
}
@end

static void DKGlassResetDirectPan(void) {
    if (gDockDirectDragActive) {
        gDockDirectDragActive = NO;
        gDockDirectPan.enabled = NO;
        gDockDirectPan.enabled = YES;
    }
}

static void DKGlassSyncDirectDockPan(AWENormalModeTabBar *douyinBar) {
    if (!DKDockPhysicsEnabled() || !DKTabBarCollapseUsesFeedMotion(gHostSide) || !douyinBar) {
        DKGlassResetDirectPan();
        [gDockDirectPan.view removeGestureRecognizer:gDockDirectPan];
        return;
    }
    if (!gDockDirectPan) {
        DKGlassDirectDockPan *pan = [DKGlassDirectDockPan new];
        pan.delegate = pan;
        pan.cancelsTouchesInView = YES;
        pan.delaysTouchesBegan = NO;
        pan.delaysTouchesEnded = NO;
        gDockDirectPan = pan;
    }
    if (gDockDirectPan.view != douyinBar) {
        [gDockDirectPan.view removeGestureRecognizer:gDockDirectPan];
        [douyinBar addGestureRecognizer:gDockDirectPan];
    }
}

// 整个功能只在 iOS 26 及以上成立——低版本没有 UIGlassEffect，装上去只是一条没有玻璃的
// UITabBar 盖住抖音底栏，比原生还差。故在此一处挡住，各 helper 用 API_AVAILABLE 标注。
static void DKGlassUpdate(AWENormalModeTabBar *douyinBar) API_AVAILABLE(ios(26.0)) {
    // 抖音换过底栏实例时，先把旧那条的内容还原——玻璃底栏只会跟着新实例走，
    // 旧实例的按钮若停在 opacity=0，它再次出现时就是一条空底栏。
    AWENormalModeTabBar *previousBar = gDouyinBar;
    if (previousBar && previousBar != douyinBar && gBar) {
        DKGlassSetDouyinContentVisible(
            previousBar, DKGlassValue(previousBar, @"tabBarButtons"), YES);
        DKGlassPadElementsLayout(previousBar, CGRectNull);
    }
    gDouyinBar = douyinBar;

    NSArray *buttons = DKGlassValue(douyinBar, @"tabBarButtons");
    if (!DKGlassTabBarEnabled()) {
        if (!gBar) return;
        DKGlassTeardown(douyinBar, YES);
        return;
    }
    UITabBarController *controller = DKGlassControllerForView(douyinBar);
    // 切换档位与同轮重挂载之间继续接管抖音底栏，防止原生内容闪现。
    DKTabBarCollapseSide side = DKTabBarCollapseCurrentSide();
    BOOL replacingMode = gBar && side != gHostSide;
    if (replacingMode) DKGlassTeardown(douyinBar, controller == nil);
    if (!controller) return;

    if (!gBar) {
        gProxy = [[DKGlassTabBarProxy alloc] init];
        // 不碰 appearance：实测出厂态与装了 Regular backgroundEffect 渲染逐像素相同，
        // 悬浮 provider 不读这个旧 API。材质统一由 DKGlassApplyPlatterGlass 决定。
        DKGlassMakeBar(side, douyinBar.bounds);
        gPlusKey = DKGlassMakePlusKey(gProxy);
    }
    if (gBarHost || DKTabBarCollapseUsesFeedMotion(side)) DKTabBarCollapseAttach(controller.view);
    DKGlassSyncDirectDockPan(douyinBar);
    if (DKTabBarCollapseUsesFeedMotion(side)) {
        UIViewController *selectedTab = controller.selectedViewController;
        BOOL barReplaced = (previousBar != nil && previousBar != douyinBar);
        BOOL tabChanged = (gFeedSelectedTab != nil && selectedTab != nil && gFeedSelectedTab != selectedTab);
        DKFeedTabSyncAction syncAction = DKFeedResolveTabSyncAction(
            barReplaced ? 1 : 0, tabChanged ? 1 : 0, gFeedFollowing ? 1 : 0);
        if (syncAction != DKFeedTabSyncKeep) {
            DKTabBarCollapseResetFeedGesture();
            DKGlassResetDirectPan();
            gFeedSelectedTab = selectedTab;
            gPagingFeedTable = nil;
            gPublishedDockTop = CGFLOAT_MAX;
            // 切页时清理旧页面遗留的拖拽动量、拉伸与呼吸状态，保持新页面优雅展开；换底栏实例才瞬时复位。
            DKGlassStopSiriaiBreath();
            gSiriaiFadeGeneration++;
            gFeedSessionGeneration++;
            gSiriaiFadingLine = NO;
            gFeedFollowing = NO;
            gFeedDragTarget = 0;
            if (syncAction == DKFeedTabSyncResetSnap) gHasDockPose = NO;
            // 仍在屏上的实例沿最后一帧展开，方向混合和形变张力随新弹簧自然归零。
            DKGlassTabBarSetFeedCompact(NO, syncAction == DKFeedTabSyncResetAnimate);
            DKTopBarMotionSetCompact(NO, syncAction == DKFeedTabSyncResetAnimate);
            DKInstagramTopBarSetHidden(NO, syncAction == DKFeedTabSyncResetAnimate);
        } else {
            // 冷启动首次挂载或 selectedViewController 晚就绪时，绝不打断已开始的视频流首滑。
            if (selectedTab && !gFeedSelectedTab) gFeedSelectedTab = selectedTab;
            if (!previousBar && !gFeedFollowing) DKGlassTabBarSetFeedCompact(NO, NO);
        }
        // A tab change can start an expansion spring in this same layout pass.
        // Let that spring drive geometry and keep cover ownership current until it settles.
        CGSize size = douyinBar.bounds.size;
        UIView *host = DKGlassHostView();
        if (host.superview == douyinBar && previousBar == douyinBar && gFeedLastBarSize.width > 0.0
            && !DKGlassMetricChanged(size.width, gFeedLastBarSize.width)
            && !DKGlassMetricChanged(size.height, gFeedLastBarSize.height) && DKGlassDeferHostLayout()) {
            DKTabBarNativeCoverOrder(douyinBar, host, gPlusKey);
            DKGlassSyncNativeCover(douyinBar);
            if (!gNativeCoverActive && DKGlassDeferHostLayout()) {
                if (tabChanged) {
                    DKGlassApplyInk(DKGlassResolvedTargetInkStyle(controller, buttons));
                    DKGlassSyncSelection(controller);
                }
                DKGlassSetDouyinContentVisible(douyinBar, buttons, NO);
                gFeedMotionDeferredUpdate = YES;
                return;
            }
        }
    }

    // 作为子视图挂在抖音底栏内：显隐/透明度/位置全部随父视图继承。
    gFeedMotionDeferredUpdate = NO;
    UIView *host = DKGlassHostView();
    if (host.superview != douyinBar) [douyinBar addSubview:host];
    if (gPlusKey.superview != douyinBar) [douyinBar addSubview:gPlusKey];
    // 只在没有原生业务覆盖层时置顶；原生接管底栏时两块玻璃一起让位。
    DKTabBarNativeCoverOrder(douyinBar, host, gPlusKey);

    DKGlassObserveStyle(douyinBar);
    // 监听之外再逐帧比对一次：严格遵循全局「跟随系统 / 跟随抖音」选择，同栏位二级 push/pop 期间同步锁定材质深浅色与图标墨色不翻转。
    DKGlassApplyStyle(DKGlassResolvedTargetStyle(controller, douyinBar));
    DKGlassApplyInk(DKGlassResolvedTargetInkStyle(controller, buttons));
    DKGlassSyncItems(controller, buttons);
    BOOL hadValidCapsuleBeforeLayout = !CGRectIsEmpty(gCapsuleFrame);
    DKGlassSyncNativeCover(douyinBar);
    DKGlassLayoutGlass(douyinBar, DKGlassReferenceCount(buttons));
    if (replacingMode && !DKTabBarCollapseUsesFeedMotion(side)) DKProgressOffsetRefreshDock();
    if ((!hadValidCapsuleBeforeLayout || !previousBar) && !CGRectIsEmpty(gCapsuleFrame)) {
        DKProgressOffsetRequestDockResync();
    }
    DKGlassSetDouyinContentVisible(douyinBar, buttons, NO);
    gFeedLastBarSize = douyinBar.bounds.size;
    // 放在最后：可视化的环绕轮廓要用 DKGlassLayoutGlass 刚算完的胶囊与圆键几何。
    DKAudioVisualizerLayout(douyinBar);
}

void DKGlassTabBarRefresh(void) {
    DKGlassRefreshMotionPrefsCache();
    DKTopBarMotionRefresh();
    AWENormalModeTabBar *bar = gDouyinBar;
    if (!bar) return;
    if (@available(iOS 26.0, *)) DKGlassUpdate(bar);
}

#pragma mark - 动态收缩

BOOL DKGlassTabBarFeedCompact(void) {
    return gFeedCompact;
}

static CGFloat DKGlassTabBarFeedProgress(void) {
    return MIN(1.0, MAX(0.0, gFeedProgress)) + gFeedOvertravel;
}

static void DKGlassFinishFeedMotion(void) {
    // 复用同一只 CADisplayLink，仅暂停不销毁，消除每次滑动重建与 ProMotion 唤醒掉帧。
    DKGlassPauseFeedDisplayLink();
    gFeedDragTarget = gFeedCompact ? 1.0 : 0.0;
    gFeedOvertravel = 0;
    DKDockMotionReset(&gDockMotion, gHostSide == DKTabBarCollapseSideSiriai, gFeedDragTarget);
    gSiriaiBreathTakeoverScale = 1.0;
    gSiriaiMaterialProgress = (gHostSide == DKTabBarCollapseSideSiriai && gFeedCompact)
        ? DKGlassFeedRestTarget(YES) : 1.0;
    gSiriaiHidesLine = DKPrefBool(DKKeySiriaiHideLine);
    DKGlassApplyFeedMotionExact(gFeedCompact ? 1.0 : 0.0, YES);
    NSUInteger session = gFeedSessionGeneration;
    NSUInteger flushGen = ++gFeedFinishFlushGeneration;
    if (gHostSide == DKTabBarCollapseSideSiriai) {
        double matWhite = DKSiriaiSmoothstep(1.0, DKSiriaiWhiteProgress, gSiriaiMaterialProgress);
        double surfaceAlpha = 1.0 - DKSiriaiSmoothstep(DKSiriaiWhiteProgress, DKSiriaiHiddenProgress, gSiriaiMaterialProgress);
        BOOL breathEligible = DKSiriaiBreathEligible(
            gFeedCompact ? 1 : 0, gFeedFollowing ? 1 : 0, gSiriaiFadingLine ? 1 : 0,
            gNativeCoverActive ? 1 : 0, UIAccessibilityIsReduceMotionEnabled() ? 1 : 0,
            gFeedProgress, 0.0, surfaceAlpha, matWhite) != 0;
        DKGlassSyncSiriaiBreath(breathEligible, gSiriaiMinimumFill ? gSiriaiMinimumFill.opacity : 0.0f);
        if (gSiriaiHidesLine && gFeedCompact && !gSiriaiFadingLine) {
            DKGlassScheduleSiriaiFade();
        }
    } else {
        DKGlassStopSiriaiBreath();
    }
    // 落定后的角标、可视化与延后布局统一合并到空闲主队列帧；严禁在此处自增 gFeedSessionGeneration 误杀刚排队的隐藏短线计时器。
    dispatch_async(dispatch_get_main_queue(), ^{
        if (flushGen != gFeedFinishFlushGeneration || session != gFeedSessionGeneration || !gBar || DKGlassFeedMotionDefersLayout()) return;
        if (gFeedMotionDeferredUpdate && gDouyinBar) {
            gFeedMotionDeferredUpdate = NO;
            if (@available(iOS 26.0, *)) DKGlassUpdate(gDouyinBar);
        } else {
            DKGlassSyncBadges();
            DKAudioVisualizerLayout(gDouyinBar);
        }
        DKProgressOffsetFlushDeferredLayout();
    });
}

@interface DKFeedDockSpring : NSObject
- (void)advance:(CADisplayLink *)link;
@end

@implementation DKFeedDockSpring
- (void)advance:(CADisplayLink *)link {
    if (link != gFeedDisplayLink || !gBar || gNativeCoverActive) return;
    if (DKGlassUsesTikTok()) {
        DKGlassPauseFeedDisplayLink();
        return;
    }
    DKRefreshRateRecordUIAnimationTimestamp(link.timestamp,
        DKRefreshRateHardwareMaxFPS(gDouyinBar.window.windowScene.screen));
    double dt = DKDockPresentationDelta(&gFeedLastFrame, link.timestamp, link.targetTimestamp);
    if (dt <= 0.0) return;
    BOOL siriai = (gHostSide == DKTabBarCollapseSideSiriai);
    double goal = gFeedFollowing ? gFeedDragTarget : (gFeedCompact ? 1.0 : 0.0);
    double prevGeometry = gFeedProgress;
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    if (reduceMotion) DKDockMotionReset(&gDockMotion, siriai, goal);
    double presentationTime = gFeedLastFrame;
    DKDockMotionSetPhysicsEnabled(&gDockMotion, gCachedPhysicsEnabled ? 1 : 0);
    DKDockMotionSetVelocityAdaptive(&gDockMotion, gCachedVelocityAdaptive ? 1 : 0);
    DKDockFrame frame = DKDockMotionStepTimed(&gDockMotion, dt, presentationTime);
    double geometry = fmin(1.0, fmax(0.0, frame.progress));
    gFeedProgress = geometry;
    gFeedOvertravel = frame.progress - geometry;

    double expectedMaterial = 1.0;
    if (siriai) {
        BOOL stayHidden = gSiriaiFadingLine && goal >= 0.92 && geometry >= 0.92;
        expectedMaterial = stayHidden
            ? DKSiriaiHiddenProgress
            : ((goal >= 0.999 && geometry >= 0.985)
                ? (gSiriaiFadingLine ? DKSiriaiHiddenProgress : DKSiriaiWhiteProgress)
                : 1.0);
        double matSpeedScale = gDockMotion.velocityAdaptive ? gDockMotion.adaptiveRateScale : 1.0;
        gSiriaiMaterialProgress = DKSiriaiMaterialStepScaled(
            gSiriaiMaterialProgress, prevGeometry, geometry, goal,
            gSiriaiFadingLine ? 1 : 0, reduceMotion ? 1 : 0, dt, gSiriaiFadingLine ? 1.0 : matSpeedScale);
        // 与顶栏统一在刚抵达细白线态当帧启动隐藏计时器，消除底栏 2D 弹簧尾帧比顶栏慢落定造成的一快一慢
        if (gSiriaiHidesLine && gFeedCompact && !gFeedFollowing && geometry >= 0.985
            && !gSiriaiFadingLine
            && fabs(gSiriaiMaterialProgress - DKSiriaiWhiteProgress) <= 0.001) {
            DKGlassScheduleSiriaiFade();
        }
        // 淡出期间保持中断瞬间的呼吸缩放比例单调淡出至 0；非淡出期间平滑回归 1.0，绝不常驻变暗。
        if (reduceMotion) {
            gSiriaiBreathTakeoverScale = 1.0;
        } else if (!gSiriaiFadingLine && fabs(gSiriaiBreathTakeoverScale - 1.0) > 5e-4) {
            gSiriaiBreathTakeoverScale = DKSiriaiBreathTakeoverStep(gSiriaiBreathTakeoverScale, dt);
        }
    } else {
        gSiriaiMaterialProgress = 1.0;
        gSiriaiBreathTakeoverScale = 1.0;
    }

    BOOL poseChanged = !gHasDockPose || DKDockVisibleFrameChanged(gSubmittedDockFrame, frame);
    BOOL materialChanged = fabs(gSiriaiMaterialProgress - gSubmittedMaterial) > 0.00025
        || fabs(gSiriaiBreathTakeoverScale - gSubmittedBreath) > 0.0005;
    BOOL matSettled = !siriai || fabs(gSiriaiMaterialProgress - expectedMaterial) <= 1e-5;
    BOOL breathSettled = !siriai || gSiriaiFadingLine || fabs(gSiriaiBreathTakeoverScale - 1.0) <= 5e-4;
    BOOL settled = frame.settled && matSettled && breathSettled;
    if (settled && !gFeedFollowing) {
        DKGlassFinishFeedMotion();
        return;
    }
    if (poseChanged) {
        DKGlassApplyFeedMotion(geometry);
    } else if (siriai && materialChanged) {
        // The white-line fade and breathing handoff have their own opacity
        // clock. Leave stationary button layers and HUD geometry alone.
        gSubmittedMaterial = gSiriaiMaterialProgress;
        gSubmittedBreath = gSiriaiBreathTakeoverScale;
        DKGlassApplySiriaiMotion(geometry, NO, YES);
    }
    if (settled) {
        DKGlassPauseFeedDisplayLink();
        return;
    }
    BOOL nowDeferring = DKGlassFeedMotionDefersLayout();
    if (gFeedWasDeferringLayout && !nowDeferring) {
        // 可见主体已经落定，无需等边缘微光/内部状态全部归零再解除布局延后。
        NSUInteger session = gFeedSessionGeneration;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (session != gFeedSessionGeneration || !gBar || DKGlassDeferHostLayout()) return;
            if (gFeedMotionDeferredUpdate && gDouyinBar) {
                gFeedMotionDeferredUpdate = NO;
                if (@available(iOS 26.0, *)) DKGlassUpdate(gDouyinBar);
            } else {
                DKGlassSyncBadges();
            }
            DKProgressOffsetFlushDeferredLayout();
        });
    }
    gFeedWasDeferringLayout = nowDeferring;
}
@end

static __weak UIScreen *gFeedConfiguredScreen = nil;

static void DKGlassPrepareFeedDisplayLink(void) {
    if (gFeedDisplayLink) return;
    gFeedLastFrame = 0.0;
    if (!gFeedSpringTarget) gFeedSpringTarget = [DKFeedDockSpring new];
    gFeedDisplayLink = [CADisplayLink displayLinkWithTarget:gFeedSpringTarget selector:@selector(advance:)];
    gFeedDisplayLink.paused = YES;
    UIScreen *screen = gDouyinBar.window.windowScene.screen;
    gFeedConfiguredScreen = screen;
    DKRefreshRateConfigureDisplayLink(gFeedDisplayLink, DKRefreshRateClientDock, screen);
    [gFeedDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

static void DKGlassStartFeedDisplayLink(void) {
    if (gNativeCoverActive) return;
    DKGlassPrepareFeedDisplayLink();
    if (gFeedDisplayLink.paused) {
        UIScreen *screen = gDouyinBar.window.windowScene.screen;
        if (screen && screen != gFeedConfiguredScreen) {
            gFeedConfiguredScreen = screen;
            DKRefreshRateConfigureDisplayLink(gFeedDisplayLink, DKRefreshRateClientDock, screen);
        }
        gFeedLastFrame = 0.0;
        gFeedDisplayLink.paused = NO;
    }
    if (DKGlassFeedMotionDefersLayout()) gFeedWasDeferringLayout = YES;
}

static void DKGlassClearTikTokSpringAnimations(void) {
    gGlassTikTokOwned = NO;
    [gBar.layer removeAnimationForKey:kDKGlassTikTokBarAnimKey];
    [gPlusKey.layer removeAnimationForKey:kDKGlassTikTokPlusAnimKey];
    for (DKFeedDockItemView *part in gFeedDockItems) {
        [part.buttonLayer removeAnimationForKey:kDKGlassTikTokBtnAnimKey];
        if (part.caption) {
            [part.caption.layer removeAnimationForKey:kDKGlassTikTokCapOpAnimKey];
            [part.caption.layer removeAnimationForKey:kDKGlassTikTokCapTfAnimKey];
        }
    }
    if (gCachedNativeBadges) {
        for (UIView *sub in gCachedNativeBadges.allObjects) {
            [sub.layer removeAnimationForKey:kDKGlassTikTokBadgeOpAnimKey];
        }
    }
}

static void DKGlassApplyTikTokSpringPose(BOOL compact, double fromProgress,
                                         double initialVelocity, double omega0, double zeta,
                                         double duration, BOOL animated) {
    CGFloat width = CGRectGetWidth(gFeedCapsuleAtRest);
    CGFloat height = CGRectGetHeight(gFeedCapsuleAtRest);
    if (!gBar || width <= 0.0 || height <= 0.0) return;

    double toP = compact ? 1.0 : 0.0;
    double fromP = isfinite(fromProgress) ? DKTikTokClamp(fromProgress, -0.10, 1.10) : toP;
    BOOL hasCamera = !CGRectIsEmpty(gFeedCameraAtRest) && gPlusKey != nil;
    CGFloat camera = hasCamera ? CGRectGetWidth(gFeedCameraAtRest) : 0.0;
    CGFloat gap = hasCamera ? MAX(0.0, CGRectGetMinX(gFeedCameraAtRest) - CGRectGetMaxX(gFeedCapsuleAtRest)) : 0.0;
    BOOL hasAnyCaption = NO;
    for (DKFeedDockItemView *part in gFeedDockItems) {
        if (part.caption && !part.caption.hidden) { hasAnyCaption = YES; break; }
    }

    DKTikTokNativePose fromPose = DKTikTokSolveNativePose(
        fromP, width, height, gFeedCompactCapsuleWidth, camera, gap,
        hasAnyCaption ? 1 : 0, gCachedHideDotPref ? 1 : 0);
    DKTikTokNativePose toPose = DKTikTokSolveNativePose(
        toP, width, height, gFeedCompactCapsuleWidth, camera, gap,
        hasAnyCaption ? 1 : 0, gCachedHideDotPref ? 1 : 0);

    CGFloat x = CGRectGetMinX(gFeedCapsuleAtRest);
    CGPoint pivot = CGPointMake(CGRectGetMidX(gFeedCapsuleAtRest), CGRectGetMidY(gFeedCapsuleAtRest));
    CGRect targetCap = CGRectMake(x + (CGFloat)toPose.capsuleCenterX - (CGFloat)toPose.capsuleWidth * 0.5,
                                  pivot.y - (CGFloat)toPose.capsuleHeight * 0.5,
                                  (CGFloat)toPose.capsuleWidth, (CGFloat)toPose.capsuleHeight);
    gCapsuleFrame = targetCap;
    gLayoutCapsuleFrame = targetCap;
    if (hasCamera) {
        CGFloat camMidY = CGRectGetMidY(gFeedCameraAtRest);
        CGFloat camD = (CGFloat)toPose.cameraDiameter;
        gFeedCameraFrame = CGRectMake(x + (CGFloat)toPose.cameraX - camD * 0.5,
                                      camMidY - camD * 0.5, camD, camD);
        gLayoutCameraFrame = gFeedCameraFrame;
    } else {
        gFeedCameraFrame = CGRectZero;
        gLayoutCameraFrame = CGRectZero;
    }

    gGlassTikTokOwned = YES;
    gFeedBarInteractive = !gNativeCoverActive;
    gFeedCameraInteractive = !gNativeCoverActive;
    gFeedHasLastItemState = YES;
    gFeedLastItemSx = (CGFloat)toPose.scaleX;
    gFeedLastItemSy = (CGFloat)toPose.scaleY;
    gFeedLastItemGlyphScale = (CGFloat)toPose.iconScale;
    gFeedLastItemIconY = (CGFloat)toPose.iconOffsetY;
    gFeedLastItemCaptionY = (CGFloat)(toPose.iconOffsetY + toPose.captionLocalY);
    gFeedLastItemCaptionScale = (CGFloat)toPose.captionScale;
    gFeedLastItemCaptionAlpha = (CGFloat)toPose.captionAlpha;
    gFeedLastItemContentAlpha = 1.0;
    gFeedLastItemMicroY = 0.0;

    BOOL doAnim = animated && !UIAccessibilityIsReduceMotionEnabled() && gBar.window != nil && omega0 > 1.0 && duration > 0.01;
    UIScreen *screen = gDouyinBar.window.windowScene.screen;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    DKGlassSetMaterialTransform(&gDockShellPose, nil, CATransform3DIdentity);
    DKGlassSetMaterialTransform(&gDockLensPose, nil, CATransform3DIdentity);
    if (gSiriaiMinimumFill && gSiriaiMinimumFill.opacity != 0.0f) gSiriaiMinimumFill.opacity = 0.0f;

    CALayer *barLayer = gBar.layer;
    if (barLayer.opacity != 1.0f) barLayer.opacity = 1.0f;
    if (gPlatter && gPlatter.layer.opacity != 1.0f) gPlatter.layer.opacity = 1.0f;
    if (gDockLensCarrier && gDockLensCarrier.opacity != 1.0f) gDockLensCarrier.opacity = 1.0f;
    if (gBar.accessibilityElementsHidden == gFeedBarInteractive) gBar.accessibilityElementsHidden = !gFeedBarInteractive;
    if (gBar.userInteractionEnabled != gFeedBarInteractive) gBar.userInteractionEnabled = gFeedBarInteractive;

    CGPoint barPos = barLayer.position;
    if (fabs(barPos.x - gFeedHostAtRest.x) > 0.005 || fabs(barPos.y - gFeedHostAtRest.y) > 0.005) {
        barLayer.position = gFeedHostAtRest;
        barPos = gFeedHostAtRest;
    }
    CGFloat fromBarSx = gFeedBaseScaleX * (CGFloat)fromPose.scaleX;
    CGFloat fromBarSy = gFeedBaseScaleY * (CGFloat)fromPose.scaleY;
    CGPoint fromBarC = CGPointMake(x + (CGFloat)fromPose.capsuleCenterX + (gFeedHostAtRest.x - pivot.x) * (CGFloat)fromPose.scaleX,
                                   pivot.y + (gFeedHostAtRest.y - pivot.y) * (CGFloat)fromPose.scaleY);
    CATransform3D fromBarT = CATransform3DMakeAffineTransform(
        CGAffineTransformMake(fromBarSx, 0.0, 0.0, fromBarSy, fromBarC.x - barPos.x, fromBarC.y - barPos.y));

    CGFloat toBarSx = gFeedBaseScaleX * (CGFloat)toPose.scaleX;
    CGFloat toBarSy = gFeedBaseScaleY * (CGFloat)toPose.scaleY;
    CGPoint toBarC = CGPointMake(x + (CGFloat)toPose.capsuleCenterX + (gFeedHostAtRest.x - pivot.x) * (CGFloat)toPose.scaleX,
                                 pivot.y + (gFeedHostAtRest.y - pivot.y) * (CGFloat)toPose.scaleY);
    CATransform3D toBarT = CATransform3DMakeAffineTransform(
        CGAffineTransformMake(toBarSx, 0.0, 0.0, toBarSy, toBarC.x - barPos.x, toBarC.y - barPos.y));

    [barLayer removeAnimationForKey:kDKGlassTikTokBarAnimKey];
    barLayer.transform = toBarT;
    if (doAnim) {
        CASpringAnimation *barAnim = DKGlassMakeTikTokSpring(
            @"transform", [NSValue valueWithCATransform3D:fromBarT], [NSValue valueWithCATransform3D:toBarT],
            omega0, zeta, initialVelocity, duration, screen);
        [barLayer addAnimation:barAnim forKey:kDKGlassTikTokBarAnimKey];
    }

    if (hasCamera) {
        CALayer *plusLayer = gPlusKey.layer;
        if (plusLayer.opacity != 1.0f) plusLayer.opacity = 1.0f;
        if (gPlusKey.accessibilityElementsHidden == gFeedCameraInteractive) gPlusKey.accessibilityElementsHidden = !gFeedCameraInteractive;
        if (gPlusKey.userInteractionEnabled != gFeedCameraInteractive) gPlusKey.userInteractionEnabled = gFeedCameraInteractive;
        if (gPlusHit.userInteractionEnabled != gFeedCameraInteractive) gPlusHit.userInteractionEnabled = gFeedCameraInteractive;
        if (gPlusIcon && !CGAffineTransformIsIdentity(gPlusIcon.layer.affineTransform)) {
            gPlusIcon.layer.affineTransform = CGAffineTransformIdentity;
        }
        if (gPlusAccent && !CGAffineTransformIsIdentity(gPlusAccent.layer.affineTransform)) {
            gPlusAccent.layer.affineTransform = CGAffineTransformIdentity;
        }
        CGPoint plusRest = CGPointMake(CGRectGetMidX(gFeedCameraAtRest), CGRectGetMidY(gFeedCameraAtRest));
        if (fabs(plusLayer.position.x - plusRest.x) > 0.005 || fabs(plusLayer.position.y - plusRest.y) > 0.005) {
            plusLayer.position = plusRest;
        }
        CATransform3D fromPlusT = CATransform3DMakeAffineTransform(
            CGAffineTransformMake((CGFloat)fromPose.cameraScale, 0.0, 0.0, (CGFloat)fromPose.cameraScale,
                                  (x + (CGFloat)fromPose.cameraX) - plusRest.x, 0.0));
        CATransform3D toPlusT = CATransform3DMakeAffineTransform(
            CGAffineTransformMake((CGFloat)toPose.cameraScale, 0.0, 0.0, (CGFloat)toPose.cameraScale,
                                  (x + (CGFloat)toPose.cameraX) - plusRest.x, 0.0));
        [plusLayer removeAnimationForKey:kDKGlassTikTokPlusAnimKey];
        plusLayer.transform = toPlusT;
        if (doAnim) {
            CASpringAnimation *plusAnim = DKGlassMakeTikTokSpring(
                @"transform", [NSValue valueWithCATransform3D:fromPlusT], [NSValue valueWithCATransform3D:toPlusT],
                omega0, zeta, initialVelocity, duration, screen);
            [plusLayer addAnimation:plusAnim forKey:kDKGlassTikTokPlusAnimKey];
        }
    }

    CATransform3D fromCapT = CATransform3DMakeScale((CGFloat)fromPose.captionScale, (CGFloat)fromPose.captionScale, 1.0);
    fromCapT.m42 = (CGFloat)fromPose.captionLocalY;
    CATransform3D toCapT = CATransform3DMakeScale((CGFloat)toPose.captionScale, (CGFloat)toPose.captionScale, 1.0);
    toCapT.m42 = (CGFloat)toPose.captionLocalY;
    float fromCapOp = (float)fromPose.captionAlpha;
    float toCapOp = (float)toPose.captionAlpha;
    double fromNoCapOffsetY = hasAnyCaption ? (fromPose.iconOffsetY + 6.8 * (1.0 - fromP)) : fromPose.iconOffsetY;

    for (DKFeedDockItemView *part in gFeedDockItems) {
        CALayer *btnLayer = part.buttonLayer;
        if (!btnLayer) continue;
        UILabel *caption = part.caption;
        BOOL hasCap = (caption && !caption.hidden);
        if (btnLayer.opacity != 1.0f) btnLayer.opacity = 1.0f;
        if (part.icon.layer && part.icon.layer.opacity != 1.0f) part.icon.layer.opacity = 1.0f;

        CATransform3D fromBtnT = CATransform3DMakeScale((CGFloat)fromPose.iconCounterX, (CGFloat)fromPose.iconCounterY, 1.0);
        fromBtnT.m42 = (CGFloat)(hasCap ? fromPose.iconOffsetY : fromNoCapOffsetY);
        CATransform3D toBtnT = CATransform3DMakeScale((CGFloat)toPose.iconCounterX, (CGFloat)toPose.iconCounterY, 1.0);
        toBtnT.m42 = hasCap ? (CGFloat)toPose.iconOffsetY : 0.0;

        [btnLayer removeAnimationForKey:kDKGlassTikTokBtnAnimKey];
        btnLayer.sublayerTransform = toBtnT;
        if (doAnim) {
            CASpringAnimation *btnAnim = DKGlassMakeTikTokSpring(
                @"sublayerTransform", [NSValue valueWithCATransform3D:fromBtnT], [NSValue valueWithCATransform3D:toBtnT],
                omega0, zeta, initialVelocity, duration, screen);
            [btnLayer addAnimation:btnAnim forKey:kDKGlassTikTokBtnAnimKey];
        }

        if (hasCap) {
            CALayer *capLayer = caption.layer;
            [capLayer removeAnimationForKey:kDKGlassTikTokCapOpAnimKey];
            [capLayer removeAnimationForKey:kDKGlassTikTokCapTfAnimKey];
            capLayer.opacity = toCapOp;
            capLayer.transform = toCapT;
            if (doAnim) {
                if (fabsf(fromCapOp - toCapOp) > 0.001f) {
                    CASpringAnimation *opAnim = DKGlassMakeTikTokSpring(
                        @"opacity", @(fromCapOp), @(toCapOp),
                        omega0, zeta, initialVelocity, duration, screen);
                    [capLayer addAnimation:opAnim forKey:kDKGlassTikTokCapOpAnimKey];
                }
                CASpringAnimation *tfAnim = DKGlassMakeTikTokSpring(
                    @"transform", [NSValue valueWithCATransform3D:fromCapT], [NSValue valueWithCATransform3D:toCapT],
                    omega0, zeta, initialVelocity, duration, screen);
                [capLayer addAnimation:tfAnim forKey:kDKGlassTikTokCapTfAnimKey];
            }
        }
    }

    if (gCachedNativeBadges && gCachedNativeBadges.count > 0) {
        float fromBadgeOp = (float)fromPose.badgeAlpha;
        float toBadgeOp = (float)toPose.badgeAlpha;
        gLastAppliedBadgeAlpha = (CGFloat)toBadgeOp;
        for (UIView *sub in gCachedNativeBadges.allObjects) {
            if (sub.isHidden) sub.hidden = NO;
            CALayer *badgeLayer = sub.layer;
            [badgeLayer removeAnimationForKey:kDKGlassTikTokBadgeOpAnimKey];
            badgeLayer.opacity = toBadgeOp;
            if (doAnim && fabsf(fromBadgeOp - toBadgeOp) > 0.001f) {
                CASpringAnimation *bOpAnim = DKGlassMakeTikTokSpring(
                    @"opacity", @(fromBadgeOp), @(toBadgeOp),
                    omega0, zeta, initialVelocity, duration, screen);
                [badgeLayer addAnimation:bOpAnim forKey:kDKGlassTikTokBadgeOpAnimKey];
            }
        }
    }

    [CATransaction commit];
}

static void DKGlassApplyTikTokLivePose(double progress, double deform, BOOL expanding) {
    CGFloat width = CGRectGetWidth(gFeedCapsuleAtRest);
    CGFloat height = CGRectGetHeight(gFeedCapsuleAtRest);
    if (!gBar || width <= 0.0 || height <= 0.0) return;

    BOOL hasCamera = !CGRectIsEmpty(gFeedCameraAtRest) && gPlusKey != nil;
    CGFloat camera = hasCamera ? CGRectGetWidth(gFeedCameraAtRest) : 0.0;
    CGFloat gap = hasCamera ? MAX(0.0, CGRectGetMinX(gFeedCameraAtRest) - CGRectGetMaxX(gFeedCapsuleAtRest)) : 0.0;
    BOOL hasAnyCaption = NO;
    for (DKFeedDockItemView *part in gFeedDockItems) {
        if (part.caption && !part.caption.hidden) { hasAnyCaption = YES; break; }
    }

    DKTikTokNativePose pose = DKTikTokSolveLiquidPose(
        progress, 0.0, deform, expanding ? 1 : 0,
        width, height, gFeedCompactCapsuleWidth, camera, gap,
        hasAnyCaption ? 1 : 0, gCachedHideDotPref ? 1 : 0);

    CGFloat x = CGRectGetMinX(gFeedCapsuleAtRest);
    CGPoint pivot = CGPointMake(CGRectGetMidX(gFeedCapsuleAtRest), CGRectGetMidY(gFeedCapsuleAtRest));
    CGRect curCap = CGRectMake(x + (CGFloat)pose.capsuleCenterX - (CGFloat)pose.capsuleWidth * 0.5,
                               pivot.y + (CGFloat)pose.liftY - (CGFloat)pose.capsuleHeight * 0.5,
                               (CGFloat)pose.capsuleWidth, (CGFloat)pose.capsuleHeight);
    gCapsuleFrame = curCap;
    gLayoutCapsuleFrame = curCap;
    if (hasCamera) {
        CGFloat camMidY = CGRectGetMidY(gFeedCameraAtRest);
        CGFloat camD = (CGFloat)pose.cameraDiameter;
        gFeedCameraFrame = CGRectMake(x + (CGFloat)pose.cameraX - camD * 0.5,
                                      camMidY + (CGFloat)pose.liftY - camD * 0.5, camD, camD);
        gLayoutCameraFrame = gFeedCameraFrame;
    }

    gGlassTikTokOwned = YES;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKGlassClearTikTokSpringAnimations();
    gGlassTikTokOwned = YES;
    DKGlassSetMaterialTransform(&gDockShellPose, nil, CATransform3DIdentity);
    DKGlassSetMaterialTransform(&gDockLensPose, nil, CATransform3DIdentity);

    CALayer *barLayer = gBar.layer;
    CGPoint barPos = barLayer.position;
    if (fabs(barPos.x - gFeedHostAtRest.x) > 0.005 || fabs(barPos.y - gFeedHostAtRest.y) > 0.005) {
        barLayer.position = gFeedHostAtRest;
        barPos = gFeedHostAtRest;
    }
    CGFloat barSx = gFeedBaseScaleX * (CGFloat)pose.scaleX;
    CGFloat barSy = gFeedBaseScaleY * (CGFloat)pose.scaleY;
    CGPoint barC = CGPointMake(x + (CGFloat)pose.capsuleCenterX + (gFeedHostAtRest.x - pivot.x) * (CGFloat)pose.scaleX,
                               pivot.y + (CGFloat)pose.liftY + (gFeedHostAtRest.y - pivot.y) * (CGFloat)pose.scaleY);
    barLayer.transform = CATransform3DMakeAffineTransform(
        CGAffineTransformMake(barSx, 0.0, 0.0, barSy, barC.x - barPos.x, barC.y - barPos.y));

    if (hasCamera) {
        CALayer *plusLayer = gPlusKey.layer;
        CGPoint plusRest = CGPointMake(CGRectGetMidX(gFeedCameraAtRest), CGRectGetMidY(gFeedCameraAtRest));
        if (fabs(plusLayer.position.x - plusRest.x) > 0.005 || fabs(plusLayer.position.y - plusRest.y) > 0.005) {
            plusLayer.position = plusRest;
        }
        plusLayer.transform = CATransform3DMakeAffineTransform(
            CGAffineTransformMake((CGFloat)pose.cameraScale, 0.0, 0.0, (CGFloat)pose.cameraScale,
                                  (x + (CGFloat)pose.cameraX) - plusRest.x, (CGFloat)pose.liftY));
    }

    double noCapOffsetY = hasAnyCaption ? (pose.iconOffsetY + 6.8 * (1.0 - DKTikTokClamp(progress, -0.10, 1.10))) : pose.iconOffsetY;
    CATransform3D capT = CATransform3DMakeScale((CGFloat)pose.captionScale, (CGFloat)pose.captionScale, 1.0);
    capT.m42 = (CGFloat)pose.captionLocalY;
    float capOp = (float)pose.captionAlpha;

    for (DKFeedDockItemView *part in gFeedDockItems) {
        CALayer *btnLayer = part.buttonLayer;
        if (!btnLayer) continue;
        BOOL hasCap = (part.caption && !part.caption.hidden);
        CATransform3D btnT = CATransform3DMakeScale((CGFloat)pose.iconCounterX, (CGFloat)pose.iconCounterY, 1.0);
        btnT.m42 = (CGFloat)(hasCap ? pose.iconOffsetY : noCapOffsetY);
        btnLayer.sublayerTransform = btnT;
        if (hasCap) {
            part.caption.layer.opacity = capOp;
            part.caption.layer.transform = capT;
        }
    }
    if (gCachedNativeBadges && gCachedNativeBadges.count > 0) {
        float bOp = (float)pose.badgeAlpha;
        for (UIView *sub in gCachedNativeBadges.allObjects) {
            if (sub.isHidden) sub.hidden = NO;
            sub.layer.opacity = bOp;
        }
    }
    [CATransaction commit];
    DKDiagnosticPulseFrameTrace(0.25, @"glass_dock_live_deform");
}

static void DKGlassApplyTikTokKeyframeState(const DKTikTokSpringState *state, double duration, BOOL animated) {
    CGFloat width = CGRectGetWidth(gFeedCapsuleAtRest);
    CGFloat height = CGRectGetHeight(gFeedCapsuleAtRest);
    if (!state || !gBar || width <= 0.0 || height <= 0.0) return;

    BOOL compact = (state->compact != 0);
    double toP = state->goal;
    BOOL hasCamera = !CGRectIsEmpty(gFeedCameraAtRest) && gPlusKey != nil;
    CGFloat camera = hasCamera ? CGRectGetWidth(gFeedCameraAtRest) : 0.0;
    CGFloat gap = hasCamera ? MAX(0.0, CGRectGetMinX(gFeedCameraAtRest) - CGRectGetMaxX(gFeedCapsuleAtRest)) : 0.0;
    BOOL hasAnyCaption = NO;
    for (DKFeedDockItemView *part in gFeedDockItems) {
        if (part.caption && !part.caption.hidden) { hasAnyCaption = YES; break; }
    }

    BOOL doAnim = animated && !UIAccessibilityIsReduceMotionEnabled() && gBar.window != nil && duration > 0.02;
    if (!doAnim) {
        DKGlassApplyTikTokSpringPose(compact, toP, 0.0, state->omega0, state->zeta, 0.0, NO);
        return;
    }

    DKTikTokNativePose toPose = DKTikTokSolveLiquidPose(
        toP, 0.0, 0.0, state->expanding,
        width, height, gFeedCompactCapsuleWidth, camera, gap,
        hasAnyCaption ? 1 : 0, gCachedHideDotPref ? 1 : 0);

    CGFloat x = CGRectGetMinX(gFeedCapsuleAtRest);
    CGPoint pivot = CGPointMake(CGRectGetMidX(gFeedCapsuleAtRest), CGRectGetMidY(gFeedCapsuleAtRest));
    CGRect targetCap = CGRectMake(x + (CGFloat)toPose.capsuleCenterX - (CGFloat)toPose.capsuleWidth * 0.5,
                                  pivot.y - (CGFloat)toPose.capsuleHeight * 0.5,
                                  (CGFloat)toPose.capsuleWidth, (CGFloat)toPose.capsuleHeight);
    gCapsuleFrame = targetCap;
    gLayoutCapsuleFrame = targetCap;
    if (hasCamera) {
        CGFloat camMidY = CGRectGetMidY(gFeedCameraAtRest);
        CGFloat camD = (CGFloat)toPose.cameraDiameter;
        gFeedCameraFrame = CGRectMake(x + (CGFloat)toPose.cameraX - camD * 0.5,
                                      camMidY - camD * 0.5, camD, camD);
        gLayoutCameraFrame = gFeedCameraFrame;
    } else {
        gFeedCameraFrame = CGRectZero;
        gLayoutCameraFrame = CGRectZero;
    }

    gGlassTikTokOwned = YES;
    gFeedBarInteractive = !gNativeCoverActive;
    gFeedCameraInteractive = !gNativeCoverActive;
    gFeedHasLastItemState = YES;
    gFeedLastItemSx = (CGFloat)toPose.scaleX;
    gFeedLastItemSy = (CGFloat)toPose.scaleY;
    gFeedLastItemGlyphScale = (CGFloat)toPose.iconScale;
    gFeedLastItemIconY = (CGFloat)toPose.iconOffsetY;
    gFeedLastItemCaptionY = (CGFloat)(toPose.iconOffsetY + toPose.captionLocalY);
    gFeedLastItemCaptionScale = (CGFloat)toPose.captionScale;
    gFeedLastItemCaptionAlpha = (CGFloat)toPose.captionAlpha;
    gFeedLastItemContentAlpha = 1.0;
    gFeedLastItemMicroY = 0.0;

    double sampleDur = DKTikTokClamp(duration, 0.16, 0.96);
    NSUInteger sampleCount = (NSUInteger)ceil(sampleDur * 120.0) + 1;
    if (sampleCount < 16) sampleCount = 16;
    if (sampleCount > 120) sampleCount = 120;

    UIScreen *screen = gDouyinBar.window.windowScene.screen;
    NSUInteger itemCount = gFeedDockItems.count;
    NSMutableArray<NSValue *> *barValues = [NSMutableArray arrayWithCapacity:sampleCount];
    NSMutableArray<NSValue *> *plusValues = hasCamera ? [NSMutableArray arrayWithCapacity:sampleCount] : nil;
    NSMutableArray<NSMutableArray<NSValue *> *> *btnValuesList = [NSMutableArray arrayWithCapacity:itemCount];
    NSMutableArray<NSMutableArray<NSNumber *> *> *capOpList = [NSMutableArray arrayWithCapacity:itemCount];
    NSMutableArray<NSMutableArray<NSValue *> *> *capTfList = [NSMutableArray arrayWithCapacity:itemCount];
    for (NSUInteger i = 0; i < itemCount; i++) {
        [btnValuesList addObject:[NSMutableArray arrayWithCapacity:sampleCount]];
        [capOpList addObject:[NSMutableArray arrayWithCapacity:sampleCount]];
        [capTfList addObject:[NSMutableArray arrayWithCapacity:sampleCount]];
    }
    BOOL hasBadges = (gCachedNativeBadges && gCachedNativeBadges.count > 0);
    NSMutableArray<NSNumber *> *badgeOpValues = hasBadges ? [NSMutableArray arrayWithCapacity:sampleCount] : nil;

    CGPoint barPos = gBar.layer.position;
    if (fabs(barPos.x - gFeedHostAtRest.x) > 0.005 || fabs(barPos.y - gFeedHostAtRest.y) > 0.005) {
        barPos = gFeedHostAtRest;
    }
    CGPoint plusRest = hasCamera ? CGPointMake(CGRectGetMidX(gFeedCameraAtRest), CGRectGetMidY(gFeedCameraAtRest)) : CGPointZero;

    for (NSUInteger s = 0; s < sampleCount; s++) {
        double dt = (sampleCount > 1) ? (sampleDur * (double)s / (double)(sampleCount - 1)) : 0.0;
        double p = toP, v = 0.0, def = 0.0;
        if (s + 1 < sampleCount) {
            DKTikTokSpringEvalAtDelta(state, dt, &p, &v);
            DKTikTokSpringEvalDeformAtDelta(state, dt, &def, NULL);
        }
        DKTikTokNativePose hostPose = DKTikTokSolveLiquidPose(
            p, v, def, state->expanding,
            width, height, gFeedCompactCapsuleWidth, camera, gap,
            hasAnyCaption ? 1 : 0, gCachedHideDotPref ? 1 : 0);

        CGFloat barSx = gFeedBaseScaleX * (CGFloat)hostPose.scaleX;
        CGFloat barSy = gFeedBaseScaleY * (CGFloat)hostPose.scaleY;
        CGPoint barC = CGPointMake(x + (CGFloat)hostPose.capsuleCenterX + (gFeedHostAtRest.x - pivot.x) * (CGFloat)hostPose.scaleX,
                                   pivot.y + (CGFloat)hostPose.liftY + (gFeedHostAtRest.y - pivot.y) * (CGFloat)hostPose.scaleY);
        CATransform3D barT = CATransform3DMakeAffineTransform(
            CGAffineTransformMake(barSx, 0.0, 0.0, barSy, barC.x - barPos.x, barC.y - barPos.y));
        [barValues addObject:[NSValue valueWithCATransform3D:barT]];

        if (hasCamera) {
            // Separate '+' pill trails magnetically by ~14ms with strict 1:1 circular scale.
            double camP = toP, camV = 0.0, camDef = 0.0;
            if (s + 1 < sampleCount) {
                double camDt = fmax(0.0, dt - kDKTikTokCameraLagSec);
                DKTikTokSpringEvalAtDelta(state, camDt, &camP, &camV);
                DKTikTokSpringEvalDeformAtDelta(state, camDt, &camDef, NULL);
            }
            DKTikTokNativePose camPose = DKTikTokSolveLiquidPose(
                camP, camV, camDef, state->expanding,
                width, height, gFeedCompactCapsuleWidth, camera, gap,
                hasAnyCaption ? 1 : 0, gCachedHideDotPref ? 1 : 0);
            CATransform3D plusT = CATransform3DMakeAffineTransform(
                CGAffineTransformMake((CGFloat)camPose.cameraScale, 0.0, 0.0, (CGFloat)camPose.cameraScale,
                                      (x + (CGFloat)camPose.cameraX) - plusRest.x, (CGFloat)camPose.liftY));
            [plusValues addObject:[NSValue valueWithCATransform3D:plusT]];
        }

        double midSlot = 0.5 * (double)(itemCount > 1 ? (itemCount - 1) : 1);
        for (NSUInteger i = 0; i < itemCount; i++) {
            double slotDist = itemCount > 1 ? DKTikTokClamp(fabs((double)i - midSlot) / midSlot, 0.0, 1.0) : 0.0;
            DKTikTokNativePose slotPose = (s + 1 == sampleCount)
                ? toPose
                : DKTikTokSolveSlotPose(state, dt, slotDist, &hostPose,
                                        hasAnyCaption ? 1 : 0, gCachedHideDotPref ? 1 : 0);
            BOOL hasCap = (gFeedDockItems[i].caption && !gFeedDockItems[i].caption.hidden);
            double slotP = toP;
            if (s + 1 < sampleCount) DKTikTokEvalSlotProgress(state, dt, slotDist, &slotP, NULL);
            double noCapOff = hasAnyCaption ? (slotPose.iconOffsetY + 6.8 * (1.0 - DKTikTokClamp(slotP, -0.10, 1.10))) : slotPose.iconOffsetY;
            CATransform3D btnT = CATransform3DMakeScale((CGFloat)slotPose.iconCounterX, (CGFloat)slotPose.iconCounterY, 1.0);
            btnT.m42 = (CGFloat)(hasCap ? slotPose.iconOffsetY : noCapOff);
            [btnValuesList[i] addObject:[NSValue valueWithCATransform3D:btnT]];
            if (hasCap) {
                CATransform3D capT = CATransform3DMakeScale((CGFloat)slotPose.captionScale, (CGFloat)slotPose.captionScale, 1.0);
                capT.m42 = (CGFloat)slotPose.captionLocalY;
                [capTfList[i] addObject:[NSValue valueWithCATransform3D:capT]];
                [capOpList[i] addObject:@((float)slotPose.captionAlpha)];
            }
        }
        if (hasBadges) {
            [badgeOpValues addObject:@((float)hostPose.badgeAlpha)];
        }
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKGlassSetMaterialTransform(&gDockShellPose, nil, CATransform3DIdentity);
    DKGlassSetMaterialTransform(&gDockLensPose, nil, CATransform3DIdentity);
    if (gSiriaiMinimumFill && gSiriaiMinimumFill.opacity != 0.0f) gSiriaiMinimumFill.opacity = 0.0f;

    CALayer *barLayer = gBar.layer;
    if (barLayer.opacity != 1.0f) barLayer.opacity = 1.0f;
    if (gPlatter && gPlatter.layer.opacity != 1.0f) gPlatter.layer.opacity = 1.0f;
    if (gDockLensCarrier && gDockLensCarrier.opacity != 1.0f) gDockLensCarrier.opacity = 1.0f;
    if (gBar.accessibilityElementsHidden == gFeedBarInteractive) gBar.accessibilityElementsHidden = !gFeedBarInteractive;
    if (gBar.userInteractionEnabled != gFeedBarInteractive) gBar.userInteractionEnabled = gFeedBarInteractive;
    if (fabs(barLayer.position.x - gFeedHostAtRest.x) > 0.005 || fabs(barLayer.position.y - gFeedHostAtRest.y) > 0.005) {
        barLayer.position = gFeedHostAtRest;
    }
    [barLayer removeAnimationForKey:kDKGlassTikTokBarAnimKey];
    barLayer.transform = barValues.lastObject.CATransform3DValue;
    [barLayer addAnimation:DKGlassMakeTikTokKeyframe(@"transform", barValues, sampleDur, screen)
                    forKey:kDKGlassTikTokBarAnimKey];

    if (hasCamera) {
        CALayer *plusLayer = gPlusKey.layer;
        if (plusLayer.opacity != 1.0f) plusLayer.opacity = 1.0f;
        if (gPlusKey.accessibilityElementsHidden == gFeedCameraInteractive) gPlusKey.accessibilityElementsHidden = !gFeedCameraInteractive;
        if (gPlusKey.userInteractionEnabled != gFeedCameraInteractive) gPlusKey.userInteractionEnabled = gFeedCameraInteractive;
        if (gPlusHit.userInteractionEnabled != gFeedCameraInteractive) gPlusHit.userInteractionEnabled = gFeedCameraInteractive;
        if (gPlusIcon && !CGAffineTransformIsIdentity(gPlusIcon.layer.affineTransform)) gPlusIcon.layer.affineTransform = CGAffineTransformIdentity;
        if (gPlusAccent && !CGAffineTransformIsIdentity(gPlusAccent.layer.affineTransform)) gPlusAccent.layer.affineTransform = CGAffineTransformIdentity;
        if (fabs(plusLayer.position.x - plusRest.x) > 0.005 || fabs(plusLayer.position.y - plusRest.y) > 0.005) {
            plusLayer.position = plusRest;
        }
        [plusLayer removeAnimationForKey:kDKGlassTikTokPlusAnimKey];
        plusLayer.transform = plusValues.lastObject.CATransform3DValue;
        [plusLayer addAnimation:DKGlassMakeTikTokKeyframe(@"transform", plusValues, sampleDur, screen)
                         forKey:kDKGlassTikTokPlusAnimKey];
    }

    for (NSUInteger i = 0; i < itemCount; i++) {
        DKFeedDockItemView *part = gFeedDockItems[i];
        CALayer *btnLayer = part.buttonLayer;
        if (!btnLayer) continue;
        if (btnLayer.opacity != 1.0f) btnLayer.opacity = 1.0f;
        if (part.icon.layer && part.icon.layer.opacity != 1.0f) part.icon.layer.opacity = 1.0f;
        [btnLayer removeAnimationForKey:kDKGlassTikTokBtnAnimKey];
        btnLayer.sublayerTransform = btnValuesList[i].lastObject.CATransform3DValue;
        [btnLayer addAnimation:DKGlassMakeTikTokKeyframe(@"sublayerTransform", btnValuesList[i], sampleDur, screen)
                        forKey:kDKGlassTikTokBtnAnimKey];
        if (part.caption && !part.caption.hidden && capOpList[i].count == sampleCount) {
            CALayer *capLayer = part.caption.layer;
            [capLayer removeAnimationForKey:kDKGlassTikTokCapOpAnimKey];
            [capLayer removeAnimationForKey:kDKGlassTikTokCapTfAnimKey];
            capLayer.opacity = capOpList[i].lastObject.floatValue;
            capLayer.transform = capTfList[i].lastObject.CATransform3DValue;
            [capLayer addAnimation:DKGlassMakeTikTokKeyframe(@"opacity", capOpList[i], sampleDur, screen)
                            forKey:kDKGlassTikTokCapOpAnimKey];
            [capLayer addAnimation:DKGlassMakeTikTokKeyframe(@"transform", capTfList[i], sampleDur, screen)
                            forKey:kDKGlassTikTokCapTfAnimKey];
        }
    }

    if (hasBadges && badgeOpValues.count == sampleCount) {
        gLastAppliedBadgeAlpha = (CGFloat)badgeOpValues.lastObject.floatValue;
        for (UIView *sub in gCachedNativeBadges.allObjects) {
            if (sub.isHidden) sub.hidden = NO;
            CALayer *badgeLayer = sub.layer;
            [badgeLayer removeAnimationForKey:kDKGlassTikTokBadgeOpAnimKey];
            badgeLayer.opacity = badgeOpValues.lastObject.floatValue;
            [badgeLayer addAnimation:DKGlassMakeTikTokKeyframe(@"opacity", badgeOpValues, sampleDur, screen)
                              forKey:kDKGlassTikTokBadgeOpAnimKey];
        }
    }
    [CATransaction commit];
    DKDiagnosticPulseFrameTrace(sampleDur + 0.12, compact ? @"glass_dock_collapse_120hz" : @"glass_dock_expand_120hz");
}

static void DKGlassSubmitTikTokSpringPlan(BOOL compact, const DKTikTokSpringAnimPlan *plan) {
    if (!plan || !gBar) return;
    gFeedCompact = compact;
    gFeedProgress = compact ? 1.0 : 0.0;
    gFeedOvertravel = 0.0;
    gFeedDragTarget = gFeedProgress;
    gHasDockPose = NO;

    DKGlassApplyTikTokKeyframeState(&gGlassTikTokSpring, plan->duration, plan->needsAnimation != 0);
    DKDockMotionReset(&gDockMotion, 0, gFeedProgress);
    DKAudioVisualizerSyncDockPose(gDouyinBar, gCapsuleFrame,
                                  CGRectIsEmpty(gFeedCameraFrame) ? CGRectNull : gFeedCameraFrame,
                                  1.0, 1.0);

    DKDiagnosticRecordInteractionEvent(@"tiktok_dock_glass",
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

    UIWindow *window = gDouyinBar.window;
    if (window && !plan->deformOnly) {
        DKFeedTopChromeApplyDockPose(window, gDouyinBar, gFeedProgress, 0.0);
        CGFloat targetTop = CGRectGetMinY([gDouyinBar convertRect:DKGlassFeedLayoutOutline() toView:window]);
        if (gPublishedDockWindow != window || fabs(targetTop - gPublishedDockTop) >= 0.01) {
            gPublishedDockWindow = window;
            gPublishedDockTop = targetTop;
            gPublishedDockExact = YES;
            DKProgressOffsetFollowLiveDockTopWithSpring(
                window, targetTop, plan->needsAnimation != 0,
                plan->omega0, plan->zeta, plan->initialVelocity, plan->duration);
            DKVideoPageChromeRefreshLiveDock();
        }
    }

    NSUInteger gen = ++gGlassTikTokSettleGen;
    NSUInteger session = gFeedSessionGeneration;
    if (plan->needsAnimation) {
        double waitSec = DKTikTokClamp(plan->duration + 0.03, 0.34, 0.98);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(waitSec * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (gGlassTikTokSettleGen != gen || session != gFeedSessionGeneration) return;
            if (!gBar || !DKGlassUsesTikTok() || gNativeCoverActive) return;
            if (gGlassTikTokTrigger.active || DKTikTokSpringIsAnimating(&gGlassTikTokSpring, CACurrentMediaTime())) return;
            gGlassTikTokSpring.animating = 0;
            if (gFeedMotionDeferredUpdate && gDouyinBar) {
                gFeedMotionDeferredUpdate = NO;
                if (@available(iOS 26.0, *)) DKGlassUpdate(gDouyinBar);
            } else {
                DKGlassSyncBadges();
                DKAudioVisualizerLayout(gDouyinBar);
            }
            DKProgressOffsetFlushDeferredLayout();
        });
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gGlassTikTokSettleGen != gen || session != gFeedSessionGeneration) return;
            if (!gBar || gNativeCoverActive || gGlassTikTokTrigger.active) return;
            if (gFeedMotionDeferredUpdate && gDouyinBar) {
                gFeedMotionDeferredUpdate = NO;
                if (@available(iOS 26.0, *)) DKGlassUpdate(gDouyinBar);
            } else {
                DKGlassSyncBadges();
                DKAudioVisualizerLayout(gDouyinBar);
            }
            DKProgressOffsetFlushDeferredLayout();
        });
    }
}

static void DKGlassRetargetTikTokCompactFromLive(BOOL compact, CGFloat swipeSpeedY, BOOL animated,
                                                 BOOL hasLiveStart, double liveP, double liveDeform) {
    if (!DKGlassUsesTikTok() || !gBar || gNativeCoverActive || CGRectGetWidth(gFeedCapsuleAtRest) <= 0.0) return;

    DKGlassPauseFeedDisplayLink();
    DKGlassStopSiriaiBreath();
    gFeedFollowing = NO;
    DKGlassRefreshMotionPrefsCache();
    DKGlassEnsureTikTokInit();

    BOOL canAnimate = animated && gBar.window != nil && !gBar.isHidden
        && !UIAccessibilityIsReduceMotionEnabled();

    DKTikTokSpringAnimPlan plan = {0};
    double now = CACurrentMediaTime();
    int launched = DKTikTokSpringRetargetFromLive(&gGlassTikTokSpring, compact ? 1 : 0, now,
                                                  fabs((double)swipeSpeedY),
                                                  gCachedVelocityAdaptive ? 1 : 0,
                                                  canAnimate ? 1 : 0,
                                                  hasLiveStart ? 1 : 0, liveP, liveDeform, &plan);
    if (!launched && canAnimate && gGlassTikTokOwned && !hasLiveStart) {
        return;
    }
    DKGlassSubmitTikTokSpringPlan(compact, &plan);
}

// 内部保活手势重目标化：不重置 gGlassTikTokTrigger，保证同一次滑动中反复上下晃动均可实时 C1 反向。
static void DKGlassRetargetTikTokCompact(BOOL compact, CGFloat swipeSpeedY, BOOL animated) {
    DKGlassRetargetTikTokCompactFromLive(compact, swipeSpeedY, animated, NO, 0.0, 0.0);
}

static void DKGlassSubmitBoundaryRebound(BOOL compact, double fromProgress, double deform, double deformVel) {
    if (!DKGlassUsesTikTok() || !gBar || gNativeCoverActive || CGRectGetWidth(gFeedCapsuleAtRest) <= 0.0) return;
    DKGlassEnsureTikTokInit();
    DKTikTokSpringAnimPlan plan = {0};
    double now = CACurrentMediaTime();
    BOOL canAnimate = gBar.window != nil && !gBar.isHidden && !UIAccessibilityIsReduceMotionEnabled();
    if (canAnimate && DKTikTokSpringTriggerBoundaryPulse(&gGlassTikTokSpring, compact ? 1 : 0,
                                                         fromProgress, deform, deformVel, now, &plan)) {
        DKGlassSubmitTikTokSpringPlan(compact, &plan);
    } else {
        DKTikTokSpringReset(&gGlassTikTokSpring, compact ? 1 : 0);
        DKGlassSubmitTikTokSpringPlan(compact, &plan);
    }
}

BOOL DKGlassTabBarBeginTikTokDrag(CGFloat startY) {
    if (DKInstagramBottomDockActive()) {
        return DKInstagramDockBeginTikTokDrag(startY);
    }
    if (!DKGlassUsesTikTok() || !DKGlassTabBarFeedReady()) return NO;
    DKGlassPauseFeedDisplayLink();
    DKGlassStopSiriaiBreath();
    gFeedFollowing = NO;
    DKGlassRefreshMotionPrefsCache();
    DKGlassEnsureTikTokInit();
    DKTikTokScrollTriggerBegin(&gGlassTikTokTrigger, gGlassTikTokSpring.compact, (double)startY);
    DKDiagnosticRecordInteractionEvent(@"tiktok_dock_glass", @"drag_begin", @{
        @"compact": @(gGlassTikTokSpring.compact != 0),
        @"startY": @(startY),
    });
    return YES;
}

void DKGlassTabBarUpdateTikTokDrag(CGFloat dx, CGFloat y, CGFloat velocityY,
                                   CGFloat scrollDeltaY, NSTimeInterval timestamp) {
    if (DKInstagramBottomDockActive()) {
        DKInstagramDockUpdateTikTokDrag(dx, y, velocityY, scrollDeltaY, timestamp);
        return;
    }
    (void)timestamp;
    if (!gGlassTikTokTrigger.active || !DKGlassUsesTikTok() || !gBar || gNativeCoverActive) return;
    DKTikTokScrollTriggerResult res = DKTikTokScrollTriggerStep(
        &gGlassTikTokTrigger, (double)dx, (double)y, (double)velocityY, (double)scrollDeltaY, 0);
    if (res.shouldTrigger) {
        BOOL hasLive = (fabs(res.liveDeform) > 1e-4 || (res.liveProgress > 0.001 && res.liveProgress < 0.999));
        DKGlassRetargetTikTokCompactFromLive(res.targetCompact != 0, (CGFloat)res.speedPts, YES,
                                             hasLive, res.liveProgress, res.liveDeform);
    } else if (res.hasLivePose && !UIAccessibilityIsReduceMotionEnabled()
               && !DKTikTokSpringIsAnimating(&gGlassTikTokSpring, CACurrentMediaTime())) {
        DKGlassApplyTikTokLivePose(res.liveProgress, res.liveDeform, res.targetCompact == 0);
    }
}

void DKGlassTabBarUpdateTikTokHorizontalWake(CGFloat expandFraction, CGFloat strokePts,
                                             CGFloat speedPts, NSTimeInterval timestamp) {
    if (DKInstagramBottomDockActive()) {
        DKInstagramDockUpdateTikTokHorizontalWake(expandFraction, strokePts, speedPts, timestamp);
        return;
    }
    (void)timestamp;
    if (!gGlassTikTokTrigger.active || !DKGlassUsesTikTok() || !gBar || gNativeCoverActive) return;
    if (gGlassTikTokTrigger.targetCompact == 1 && (expandFraction >= 0.18 || strokePts >= 14.0)) {
        gGlassTikTokTrigger.targetCompact = 0;
        gGlassTikTokTrigger.triggered = 1;
        DKGlassRetargetTikTokCompact(NO, fabs(speedPts), YES);
    }
}

void DKGlassTabBarEndTikTokDrag(CGFloat velocityY, NSInteger forcedCompact, BOOL forcedCancel) {
    if (DKInstagramBottomDockActive()) {
        DKInstagramDockEndTikTokDrag(velocityY, forcedCompact, forcedCancel);
        return;
    }
    DKGlassPauseFeedDisplayLink();
    if (!gGlassTikTokTrigger.active) return;
    if (!DKGlassUsesTikTok() || !gBar || gNativeCoverActive || CGRectGetWidth(gFeedCapsuleAtRest) <= 0.0) {
        DKTikTokScrollTriggerReset(&gGlassTikTokTrigger);
        return;
    }
    if (forcedCompact == 0 || forcedCompact == 1) {
        BOOL hadDeform = gGlassTikTokTrigger.inPreTension || gGlassTikTokTrigger.inSameDirDeform;
        double liveP = gGlassTikTokTrigger.liveProgress;
        double liveD = gGlassTikTokTrigger.liveDeform;
        DKTikTokScrollTriggerReset(&gGlassTikTokTrigger);
        if (!forcedCancel) {
            DKGlassRetargetTikTokCompact(forcedCompact != 0, fabs(velocityY), YES);
        } else if (hadDeform) {
            DKGlassSubmitBoundaryRebound(forcedCompact != 0, liveP, liveD, 0.0);
        } else if (!DKTikTokSpringIsAnimating(&gGlassTikTokSpring, CACurrentMediaTime())) {
            gGlassTikTokSpring.animating = 0;
            if (gFeedMotionDeferredUpdate && gDouyinBar) {
                gFeedMotionDeferredUpdate = NO;
                if (@available(iOS 26.0, *)) DKGlassUpdate(gDouyinBar);
            }
            DKProgressOffsetFlushDeferredLayout();
        }
        return;
    }
    DKTikTokScrollTriggerResult res = DKTikTokScrollTriggerStep(
        &gGlassTikTokTrigger, 0.0, gGlassTikTokTrigger.lastY, (double)velocityY, 0.0, 1);
    if (res.shouldTrigger && !forcedCancel) {
        BOOL hasLive = (fabs(res.liveDeform) > 1e-4 || (res.liveProgress > 0.001 && res.liveProgress < 0.999));
        DKGlassRetargetTikTokCompactFromLive(res.targetCompact != 0, (CGFloat)res.speedPts, YES,
                                             hasLive, res.liveProgress, res.liveDeform);
    } else if (res.shouldRebound) {
        DKGlassSubmitBoundaryRebound(res.targetCompact != 0, res.liveProgress,
                                     res.reboundDeform, res.reboundVel);
    } else if (!DKTikTokSpringIsAnimating(&gGlassTikTokSpring, CACurrentMediaTime())) {
        gGlassTikTokSpring.animating = 0;
        if (gFeedMotionDeferredUpdate && gDouyinBar) {
            gFeedMotionDeferredUpdate = NO;
            if (@available(iOS 26.0, *)) DKGlassUpdate(gDouyinBar);
        }
        DKProgressOffsetFlushDeferredLayout();
    }
}

void DKGlassTabBarTriggerTikTokCompact(BOOL compact, CGFloat swipeSpeedY, BOOL animated) {
    if (DKInstagramBottomDockActive()) {
        DKInstagramDockTriggerTikTokCompact(compact, swipeSpeedY, animated);
        return;
    }
    DKTikTokScrollTriggerReset(&gGlassTikTokTrigger);
    DKGlassRetargetTikTokCompact(compact, swipeSpeedY, animated);
}

BOOL DKGlassTabBarFeedReady(void) {
    return DKTabBarCollapseUsesFeedMotion(gHostSide)
        && gBar.window != nil
        && !gNativeCoverActive
        && CGRectGetWidth(gFeedCapsuleAtRest) > 0.0;
}

CGFloat DKGlassTabBarCurrentFeedShown(void) {
    if (DKInstagramBottomDockActive()) {
        return DKInstagramDockCurrentShown();
    }
    if (DKGlassUsesTikTok() && gGlassTikTokSpringInit) {
        double p = gFeedCompact ? 1.0 : 0.0;
        DKTikTokSpringEval(&gGlassTikTokSpring, CACurrentMediaTime(), &p, NULL);
        return (CGFloat)DKTikTokClamp(p, 0.0, 1.0);
    }
    return MIN(1.0, MAX(0.0, DKGlassTabBarFeedProgress()));
}

BOOL DKGlassTabBarFeedLineIsHidden(void) {
    if (DKInstagramBottomDockActive()) {
        return DKInstagramDockLineIsHidden();
    }
    return gHostSide == DKTabBarCollapseSideSiriai && gFeedCompact
        && gSiriaiMaterialProgress >= DKSiriaiHiddenProgress - 1e-5;
}

BOOL DKGlassTabBarBeginFeedDrag(CGPoint originInWindow, BOOL *caughtMotion) {
    if (caughtMotion) *caughtMotion = NO;
    if (!DKGlassTabBarFeedReady()) return NO;
    DKGlassStopSiriaiBreath();
    gFeedSessionGeneration++;
    BOOL active = gHasDockPose && gFeedDisplayLink && !gFeedDisplayLink.paused;
    DKDisplayedDock2D latest = gLastDockPose;
    double progress = gFeedProgress + gFeedOvertravel;
    double shellX = gDockMotion.frame.shellX;
    double shellY = gDockMotion.frame.shellY;
    if (active) {
        CALayer *presented = gBar.layer.presentationLayer;
        if (presented) {
            CGFloat scaleX = hypot(presented.transform.m11, presented.transform.m12);
            if (scaleX <= 1e-4) scaleX = 1.0;
            DKDisplayedDock2D shown = DKDockReadPresentation2D(
                gPreviousDockPose, latest,
                presented.bounds.size.width * scaleX,
                presented.position.x + presented.transform.m41,
                presented.position.y + presented.transform.m42);
            progress = shown.progress;
            shellX = shown.shellX;
            shellY = shown.shellY;
        }
    }
    CGPoint grip = [gDouyinBar convertPoint:originInWindow fromView:gDouyinBar.window];
    double x = gCapsuleFrame.size.width > 1 ? (grip.x - CGRectGetMinX(gCapsuleFrame)) / gCapsuleFrame.size.width : 0.5;
    double y = gCapsuleFrame.size.height > 1 ? (grip.y - CGRectGetMinY(gCapsuleFrame)) / gCapsuleFrame.size.height : 0.5;
    CGRect capInWin = [gDouyinBar convertRect:gCapsuleFrame toView:gDouyinBar.window];
    gGripWindowX = originInWindow.x;
    gGripWindowY = originInWindow.y;
    gGripWidth = MAX(1.0, capInWin.size.width);
    gGripHeight = MAX(1.0, capInWin.size.height);
    gGripFraction = fmin(1.0, fmax(0.0, x));
    gGripFractionY = fmin(1.0, fmax(0.0, y));
    DKGlassRefreshMotionPrefsCache();
    DKDockMotionSetPhysicsEnabled(&gDockMotion, gCachedPhysicsEnabled ? 1 : 0);
    DKDockMotionSetVelocityAdaptive(&gDockMotion, gCachedVelocityAdaptive ? 1 : 0);
    DKDockMotionBegin2D(&gDockMotion, progress, shellX, shellY, gGripFraction, gGripFractionY);
    gFeedProgress = MIN(1.0, MAX(0.0, progress));
    gGrabOvertravel = gFeedOvertravel = progress - gFeedProgress;
    BOOL keepSiriaiFaded = (gHostSide == DKTabBarCollapseSideSiriai)
        && DKSiriaiShouldPreserveHiddenLine(gFeedCompact ? 1 : 0, gSiriaiHidesLine ? 1 : 0,
                                            gSiriaiFadingLine ? 1 : 0, gSiriaiMaterialProgress);
    if (keepSiriaiFaded) {
        gSiriaiFadingLine = YES;
    } else {
        gSiriaiFadingLine = NO;
        gSiriaiFadeGeneration++;
        gScheduledSiriaiFadeTicket = 0;
    }
    gFeedFollowing = YES;
    gFeedDragTarget = progress;
    DKGlassStartFeedDisplayLink();
    if (caughtMotion) *caughtMotion = active;
    return YES;
}

void DKGlassTabBarReconcileFeedIdle(BOOL hasActivePan) {
    gFeedLastFrame = 0.0;
    if (!hasActivePan) DKGlassResetDirectPan();
    if (hasActivePan || !DKTabBarCollapseUsesFeedMotion(gHostSide) || !gBar) return;
    if (gGlassTikTokTrigger.active) {
        DKGlassTabBarEndTikTokDrag(0.0, gFeedCompact ? 1 : 0, YES);
    } else if (gFeedFollowing) {
        DKGlassTabBarEndFeedDrag(gFeedCompact, 0.0, YES);
    } else if (gHostSide == DKTabBarCollapseSideSiriai && gFeedCompact && !DKGlassFeedPhysicsActive()) {
        // 回到前台后若处于稳定短线态且呼吸动画被系统切后台清除，安全补齐呼吸。
        double matWhite = DKSiriaiSmoothstep(1.0, DKSiriaiWhiteProgress, gSiriaiMaterialProgress);
        double surfaceAlpha = 1.0 - DKSiriaiSmoothstep(DKSiriaiWhiteProgress, DKSiriaiHiddenProgress, gSiriaiMaterialProgress);
        BOOL breathEligible = DKSiriaiBreathEligible(
            1, 0, gSiriaiFadingLine ? 1 : 0, gNativeCoverActive ? 1 : 0,
            UIAccessibilityIsReduceMotionEnabled() ? 1 : 0,
            gFeedProgress, 0.0, surfaceAlpha, matWhite) != 0;
        DKGlassSyncSiriaiBreath(breathEligible, gSiriaiMinimumFill ? gSiriaiMinimumFill.opacity : 0.0f);
        if (gSiriaiHidesLine && !gSiriaiFadingLine && gSiriaiMaterialProgress < DKSiriaiHiddenProgress - 0.001) {
            DKGlassScheduleSiriaiFade();
        }
    }
}

void DKGlassTabBarUpdateFeedDragMotion(CGFloat target, CGFloat rawTranslationY, CGFloat velocityY,
                                      CGFloat windowX, NSTimeInterval timestamp) {
    DKGlassTabBarUpdateFeedDragMotion2D(target, 0.0, rawTranslationY, 0.0, velocityY,
                                        CGPointMake(windowX, gGripWindowY), timestamp);
}

void DKGlassTabBarUpdateFeedDragMotion2D(CGFloat target, CGFloat rawTranslationX, CGFloat rawTranslationY,
                                         CGFloat velocityX, CGFloat velocityY,
                                         CGPoint windowPoint, NSTimeInterval timestamp) {
    if (!gFeedFollowing) return;
    BOOL siriai = gHostSide == DKTabBarCollapseSideSiriai;
    target += gGrabOvertravel * exp(-MAX(0.0, fabs(rawTranslationY) - DKFeedDeadZone) / 8.0);
    CGFloat clamped = MAX(siriai ? -0.040 : -0.08, MIN(siriai ? 1.025 : 1.08, target));
    if (UIAccessibilityIsReduceMotionEnabled() || !gCachedPhysicsEnabled) clamped = MAX(0.0, MIN(1.0, clamped));
    gFeedDragTarget = clamped;
    double gx = gGripFraction + (windowPoint.x - gGripWindowX) / MAX(1.0, gGripWidth);
    double gy = gGripFractionY + (windowPoint.y - gGripWindowY) / MAX(1.0, gGripHeight);
    DKDockMotionInput2D(&gDockMotion, clamped, rawTranslationX, rawTranslationY,
                        velocityX, velocityY, gx, gy, timestamp);
    if (DKSiriaiDragShouldWakeHiddenLine(clamped) && siriai && gSiriaiFadingLine) {
        gSiriaiFadingLine = NO;
        gSiriaiFadeGeneration++;
        gScheduledSiriaiFadeTicket = 0;
        if (!gGlassSyncingSiriaiPeer) {
            gGlassSyncingSiriaiPeer = YES;
            DKTopBarMotionSyncSiriaiLineFade(NO);
            gGlassSyncingSiriaiPeer = NO;
        }
    }
    DKGlassStartFeedDisplayLink();
}

void DKGlassTabBarEndFeedDrag2D(BOOL compact, CGFloat velocityX, CGFloat velocityY, BOOL cancelReturn) {
    if (!gFeedFollowing) return;
    DKDockMotionSetPhysicsEnabled(&gDockMotion, DKDockPhysicsEnabled());
    DKDockMotionRelease2D(&gDockMotion, compact ? 1.0 : 0.0, velocityX, velocityY, cancelReturn ? 1 : 0);
    DKGlassTabBarSetFeedCompact(compact, YES);
}

void DKGlassTabBarEndFeedDrag(BOOL compact, CGFloat velocityY, BOOL cancelReturn) {
    DKGlassTabBarEndFeedDrag2D(compact, 0.0, velocityY, cancelReturn);
}

void DKGlassTabBarSetFeedCompact(BOOL compact, BOOL animated) {
    if (!DKTabBarCollapseUsesFeedMotion(gHostSide) || !gBar || gNativeCoverActive) return;
    if (DKGlassUsesTikTok()) {
        DKGlassTabBarTriggerTikTokCompact(compact, 480.0, animated);
        return;
    }
    BOOL wasFollowing = gFeedFollowing;
    gSiriaiHidesLine = DKPrefBool(DKKeySiriaiHideLine);
    if (wasFollowing || !compact) {
        DKGlassStopSiriaiBreath();
        gSiriaiFadingLine = compact && gFeedProgress >= 0.92
            && DKSiriaiShouldPreserveHiddenLine(1, gSiriaiHidesLine ? 1 : 0,
                                                gSiriaiFadingLine ? 1 : 0, gSiriaiMaterialProgress);
        gSiriaiFadeGeneration++;
        gScheduledSiriaiFadeTicket = 0;
    }
    CGFloat expectedMat = (gHostSide == DKTabBarCollapseSideSiriai && compact)
        ? DKGlassFeedRestTarget(YES) : 1.0;
    CGFloat goal = compact ? 1.0 : 0.0;
    BOOL breathSettled = (gHostSide != DKTabBarCollapseSideSiriai) || gSiriaiFadingLine
        || fabs(gSiriaiBreathTakeoverScale - 1.0) <= 5e-4;
    if (gFeedCompact == compact && !wasFollowing && animated && !gDockMotion.held && gDockMotion.macroGoal == goal
        && ((gFeedDisplayLink && !gFeedDisplayLink.paused)
            || (gFeedProgress == goal && gFeedOvertravel == 0.0 && gDockMotion.frame.settled && breathSettled
                && fabs(gSiriaiMaterialProgress - expectedMat) <= 1e-5))) {
        if (gHostSide == DKTabBarCollapseSideSiriai && compact && gSiriaiHidesLine && !gSiriaiFadingLine
            && gSiriaiMaterialProgress < DKSiriaiHiddenProgress - 0.001) {
            DKGlassScheduleSiriaiFade();
        }
        return;
    }
    DKDockMotionSetPhysicsEnabled(&gDockMotion, DKDockPhysicsEnabled());
    if (!wasFollowing || gDockMotion.held) DKDockMotionRelease(&gDockMotion, goal, 0.0, 0);
    BOOL compactChanged = (gFeedCompact != compact);
    gFeedCompact = compact;
    gFeedFollowing = NO;

    if (!animated || !gBar.window || UIAccessibilityIsReduceMotionEnabled()
        || (gFeedProgress == goal && gFeedOvertravel == 0.0
            && gDockMotion.frame.settled && breathSettled
            && fabs(gSiriaiMaterialProgress - expectedMat) <= 1e-5)) {
        if (compactChanged) DKGlassSyncBadges();
        DKGlassFinishFeedMotion();
        return;
    }
    // 动画进行中绝不同步改写 UITabBarItem.badgeValue（会触发 UIKit 重建 _UIBadgeView 与整栏 layoutSubviews 卡顿），
    // 运动帧由 DKGlassApplyCachedBadgeAlpha 纯透明度渐隐渐显，静息帧由 DKGlassFinishFeedMotion 统一落盘。
    DKGlassStartFeedDisplayLink();
}

BOOL DKGlassTabBarFeedAllowsHit(UIView *bar, CGPoint point) {
    // 展开态也可能因为用户缩小胶囊而留出空区；同样使用真实轮廓分配命中。
    // 顶部热区外扩收紧为 6pt，让 8pt 留白上的进度条拖动绝不与 Dock 顶边抢事件。
    if (!DKTabBarCollapseUsesFeedMotion(gHostSide) || gNativeCoverActive || bar != gCapsuleBar) return YES;
    if (gBar.userInteractionEnabled && CGRectContainsPoint(CGRectInset(gCapsuleFrame, -8.0, -6.0), point)) return YES;
    if (gPlusKey && !gPlusKey.isHidden && gPlusKey.userInteractionEnabled
        && !CGRectIsEmpty(gFeedCameraFrame)
        && CGRectContainsPoint(CGRectInset(gFeedCameraFrame, -6.0, -6.0), point)) return YES;
    return NO;
}

// 拍摄键与系统形变同时淡入淡出；形变本身由 UIKit 完成。
static void DKGlassAnimatePlusKey(void) {
    [UIView animateWithDuration:0.28 delay:0.0 usingSpringWithDamping:0.95 initialSpringVelocity:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ gPlusKey.alpha = gCollapsed ? 0.0 : 1.0; } completion:nil];
    DKAudioVisualizerLayout(gDouyinBar);
}

// 系统没有公开手动收缩的方法，入口在 visual provider。系统改名时不收缩，底栏保持展开。
void DKGlassTabBarSetCollapsed(BOOL collapsed) {
    if (collapsed == gCollapsed || !gCollapsePlatter) return;
    static Ivar providerIvar;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ providerIvar = class_getInstanceVariable(UITabBar.class, "_visualProvider"); });
    id provider = providerIvar ? object_getIvar(gBar, providerIvar) : nil;
    SEL selector = NSSelectorFromString(@"setMinimized:");
    if (![provider respondsToSelector:selector]) return;

    // 图片先换好：圆键沿用选中项的图。
    gCollapsed = collapsed;
    DKGlassApplyItemImages();
    ((void (*)(id, SEL, BOOL))objc_msgSend)(provider, selector, collapsed);
    DKGlassAnimatePlusKey();
}

// 点圆键由系统直接展开，胶囊一显示就同步状态，拍摄键与系统形变同时开始。
void DKGlassTabBarPlatterDidShow(UIView *platter) {
    if (!gCollapsed || platter != gPlatter) return;
    gCollapsed = NO;
    DKGlassApplyItemImages();
    DKGlassAnimatePlusKey();
}

UIView *DKGlassTabBarCollapsePlatter(void) {
    return gCollapsePlatter;
}

CGRect DKGlassTabBarCollapseFrame(void) {
    return gCollapseFrame;
}

UIView *DKGlassTabBarCollapsedHitView(void) {
    return (gCollapsed && !gNativeCoverActive) ? gCollapsePlatter : nil;
}

#pragma mark - 左滑转场与离屏快照无损镜像（修复原生液态玻璃底栏左滑进主页残缺/黑条）

// iOS 26/27 UITabBar 悬浮胶囊（_UITabBarItemPlatterView + _UILiquidLensView）依赖 CABackdropLayer / CASDFLayer / CAPortalLayer：
// 在抖音左滑进入作者主页的交互转场快照（awe_snapshotImageView）或跨容器重挂载期间，
// 1. gPlatter 与右侧拍摄圆键 gPlusKey 的 UIGlassEffect 无法在离屏上下文合成而整块透明消失；
// 2. _UILiquidLensView 的 DestOutView 仍会挖空当前选中项（如 Tab 0「首页」），而 SelectedContentView(CAPortalLayer) 失效导致「首页」被抹空只剩一圈空透镜残边（图一）。
//
// 解决方案：构建纯 Core Animation / UIKit 实视图镜像层 DKGlassTransitionSnapshotView，1:1 复刻当前四栏胶囊（含模糊/清透/柔性粉雾/粉雾玻璃与柔粉微光选中胶囊）、
// 全部 4 颗栏目图标/标题/未读角标、右侧独立圆形拍摄键（含双色相机叠层）以及圆键收缩态/SiriAI 短线态：
// · 非导航转场快照（如关闭评论区）：在单次禁动画事务内瞬时垫底截取并立即恢复，零闪烁；
// · 左滑/右滑 hidesBottomBarWhenPushed 导航转场期间：无缝接管显示直至转场结束，彻底根除底栏残缺与黑底露出。

@interface AWENormalModeTabBar (DKGlassSnapshotHooks)
- (id)awe_snapshotImageView;
- (id)awe_snapshotImageViewAfterScreenUpdates:(BOOL)afterUpdates;
- (id)awe_snapshotImageAfterScreenUpdates:(BOOL)afterUpdates;
- (id)awe_snapshotImage;
- (id)awe_snapshotImageOptimize:(BOOL)optimize;
@end

@interface AWEFakeTabBar : UITabBar
@property (nonatomic, weak) UITabBar *realBar;
- (id)awe_snapshotImageView;
- (id)awe_snapshotImageViewAfterScreenUpdates:(BOOL)afterUpdates;
- (id)awe_snapshotImageAfterScreenUpdates:(BOOL)afterUpdates;
- (id)awe_snapshotImage;
- (id)awe_snapshotImageOptimize:(BOOL)optimize;
@end

// 与 INS 底栏 DKInsTransitionReplicaHostView 同构的单宿主无遮罩转场容器：
//  - 满足 replica.subviews.count == 1 几何契约；
//  - 外胶囊与右侧拍摄圆键直接挂载无 clipsToBounds 外壳、非零 frame 后赋值的 UIVisualEffectView + capsuleConfiguration，
//    并在入窗/布局/外观变化时即时校验 effect 与 CABackdropLayer，彻底消除离屏零尺寸初始化导致的实心暗灰块；
//  - 选中态直接挂载原生 _UITabSelectionView(CABackdropLayer + updateBackground) 压暗透镜，消除亮灰白胶囊变色；
//  - 未读角标 1:1 实时转换 _UIBarBadgeView 屏幕坐标与圆角，零跳位、零形变。
@interface DKGlassTransitionReplicaHostView : UIView
@property (nonatomic, strong) UIVisualEffectView *capsuleEffectView;
@property (nonatomic, strong) UIVisualEffect *capsuleDesiredEffect;
@property (nonatomic, strong) UIVisualEffectView *plusEffectView;
@property (nonatomic, strong) UIVisualEffect *plusDesiredEffect;
@property (nonatomic, strong) UIVisualEffectView *collapseEffectView;
@property (nonatomic, strong) UIVisualEffect *collapseDesiredEffect;
@property (nonatomic, strong) UIView *selectionBackdropView;
@property (nonatomic, assign) UIUserInterfaceStyle targetStyle;
- (void)syncBackdropNow;
@end

@implementation DKGlassTransitionReplicaHostView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    (void)point;
    (void)event;
    return nil;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self syncBackdropNow];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self syncBackdropNow];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self syncBackdropNow];
}

static void DKGlassSyncReplicaEffectSurface(UIVisualEffectView *vev, UIVisualEffect *desired, UIUserInterfaceStyle style) {
    if (!vev || vev.hidden) return;
    if (vev.overrideUserInterfaceStyle != style) {
        vev.overrideUserInterfaceStyle = style;
    }
    if (desired && vev.effect != desired && CGRectGetWidth(vev.bounds) >= 4.0 && CGRectGetHeight(vev.bounds) >= 4.0) {
        vev.effect = desired;
    }
}

- (void)syncBackdropNow {
    [UIView performWithoutAnimation:^{
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        DKGlassSyncReplicaEffectSurface(self->_capsuleEffectView, self->_capsuleDesiredEffect, self->_targetStyle);
        DKGlassSyncReplicaEffectSurface(self->_plusEffectView, self->_plusDesiredEffect, self->_targetStyle);
        DKGlassSyncReplicaEffectSurface(self->_collapseEffectView, self->_collapseDesiredEffect, self->_targetStyle);
        if (self->_selectionBackdropView && !self->_selectionBackdropView.hidden) {
            if (self->_selectionBackdropView.overrideUserInterfaceStyle != self->_targetStyle) {
                self->_selectionBackdropView.overrideUserInterfaceStyle = self->_targetStyle;
            }
            CGFloat ph = CGRectGetHeight(self->_selectionBackdropView.bounds);
            if (ph >= 2.0) {
                self->_selectionBackdropView.layer.cornerRadius = ph * 0.5;
            }
            SEL updateBgSel = NSSelectorFromString(@"updateBackground");
            if ([self->_selectionBackdropView respondsToSelector:updateBgSel]) {
                ((void (*)(id, SEL))objc_msgSend)(self->_selectionBackdropView, updateBgSel);
            }
        }
        [CATransaction commit];
    }];
}

@end

@interface DKGlassTransitionSnapshotView : UIImageView
- (void)syncFromLiveTabBar:(AWENormalModeTabBar *)douyinBar;
@end

@implementation DKGlassTransitionSnapshotView {
    DKGlassTransitionReplicaHostView *_hostView;

    UIVisualEffectView *_capsuleGlassView;
    DKVideoMatteBackdropView *_capsuleMatteView;
    DKVideoPinkMistGlassView *_capsulePinkView;

    UIView *_nativeSelectionLens;
    UIView *_fallbackSelectionPill;
    UIView *_selectionRimView;
    DKVideoSelectedPillView *_sakuraPillView;

    NSMutableArray<UIImageView *> *_itemIcons;
    NSMutableArray<UILabel *> *_itemCaptions;
    NSMutableArray<UILabel *> *_itemBadges;

    UIVisualEffectView *_plusGlassView;
    DKVideoMatteBackdropView *_plusMatteView;
    DKVideoPinkMistGlassView *_plusPinkView;
    UIImageView *_plusAccentView;
    UIImageView *_plusIconView;

    UIVisualEffectView *_collapseGlassView;
    DKVideoMatteBackdropView *_collapseMatteView;
    DKVideoPinkMistGlassView *_collapsePinkView;
    UIImageView *_collapseIconView;
    UIView *_collapseDotView;

    UIView *_siriLineView;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.image = nil;
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.opaque = NO;
        self.clipsToBounds = NO;
        self.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;

        _hostView = [[DKGlassTransitionReplicaHostView alloc] initWithFrame:self.bounds];
        _hostView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _hostView.userInteractionEnabled = NO;
        _hostView.backgroundColor = UIColor.clearColor;
        _hostView.opaque = NO;
        _hostView.clipsToBounds = NO;
        _hostView.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
        [self addSubview:_hostView];

        _itemIcons = [NSMutableArray arrayWithCapacity:5];
        _itemCaptions = [NSMutableArray arrayWithCapacity:5];
        _itemBadges = [NSMutableArray arrayWithCapacity:5];

        _siriLineView = [[UIView alloc] initWithFrame:CGRectZero];
        _siriLineView.userInteractionEnabled = NO;
        _siriLineView.layer.cornerCurve = kCACornerCurveCircular;
        _siriLineView.hidden = YES;
        [_hostView addSubview:_siriLineView];
    }
    return self;
}

- (UIVisualEffect *)configureSurfaceGlass:(UIVisualEffectView * __strong *)ioGlass
                                    matte:(DKVideoMatteBackdropView * __strong *)ioMatte
                                     pink:(DKVideoPinkMistGlassView * __strong *)ioPink
                                    frame:(CGRect)rect
                                 useMatte:(BOOL)matte
                              usePinkMist:(BOOL)pinkMist
                            lightBackdrop:(BOOL)lightBackdrop
                                 barTrait:(UIUserInterfaceStyle)barTrait
                               glassStyle:(UIUserInterfaceStyle)glassStyle
                                    alpha:(CGFloat)alpha API_AVAILABLE(ios(26.0)) {
    if (matte) {
        if (*ioGlass) (*ioGlass).hidden = YES;
        if (*ioPink) (*ioPink).hidden = YES;
        if (!*ioMatte) {
            *ioMatte = [[DKVideoMatteBackdropView alloc] initWithFrame:rect];
            (*ioMatte).userInteractionEnabled = NO;
            [_hostView insertSubview:*ioMatte atIndex:0];
        }
        (*ioMatte).frame = rect;
        (*ioMatte).alpha = alpha;
        (*ioMatte).hidden = NO;
        return nil;
    }
    if (*ioMatte) (*ioMatte).hidden = YES;

    if (!*ioGlass) {
        UIVisualEffectView *vev = [[UIVisualEffectView alloc] initWithEffect:nil];
        vev.userInteractionEnabled = NO;
        [_hostView insertSubview:vev atIndex:0];
        *ioGlass = vev;
    }
    UIVisualEffectView *glassView = *ioGlass;
    // 严格先赋非零 frame 与 capsuleConfiguration，再写 effect，保证 Clear 液态玻璃折射与边缘高光 100% 激活。
    glassView.frame = rect;
    glassView.overrideUserInterfaceStyle = barTrait;
    if ([UICornerConfiguration respondsToSelector:@selector(capsuleConfiguration)]) {
        glassView.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
    } else {
        glassView.layer.cornerCurve = kCACornerCurveCircular;
        glassView.layer.cornerRadius = 0.5 * MIN(CGRectGetWidth(rect), CGRectGetHeight(rect));
        glassView.clipsToBounds = YES;
    }
    UIGlassEffect *effect = DKGlassMakeGlassEffect(glassStyle, NO);
    glassView.effect = effect;
    glassView.alpha = alpha;
    glassView.hidden = NO;

    if (pinkMist) {
        if (!*ioPink) {
            *ioPink = [[DKVideoPinkMistGlassView alloc] initWithFrame:glassView.bounds];
            (*ioPink).userInteractionEnabled = NO;
            [glassView.contentView insertSubview:*ioPink atIndex:0];
        }
        (*ioPink).lightBackdrop = lightBackdrop;
        (*ioPink).frame = glassView.bounds;
        (*ioPink).hidden = NO;
    } else if (*ioPink) {
        (*ioPink).hidden = YES;
    }
    return effect;
}

- (void)ensureItemPoolCount:(NSUInteger)count {
    while (_itemIcons.count < count) {
        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectZero];
        iv.userInteractionEnabled = NO;
        iv.contentMode = UIViewContentModeScaleAspectFit;
        [_hostView addSubview:iv];
        [_itemIcons addObject:iv];

        UILabel *cap = [[UILabel alloc] initWithFrame:CGRectZero];
        cap.userInteractionEnabled = NO;
        cap.textAlignment = NSTextAlignmentCenter;
        cap.adjustsFontSizeToFitWidth = YES;
        cap.minimumScaleFactor = 0.68;
        cap.lineBreakMode = NSLineBreakByTruncatingTail;
        [_hostView addSubview:cap];
        [_itemCaptions addObject:cap];

        UILabel *badge = [[UILabel alloc] initWithFrame:CGRectZero];
        badge.userInteractionEnabled = NO;
        badge.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
        badge.textColor = UIColor.whiteColor;
        badge.backgroundColor = [UIColor.systemRedColor resolvedColorWithTraitCollection:
            [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark]];
        badge.textAlignment = NSTextAlignmentCenter;
        badge.layer.cornerCurve = kCACornerCurveCircular;
        badge.layer.masksToBounds = YES;
        badge.hidden = YES;
        [_hostView addSubview:badge];
        [_itemBadges addObject:badge];
    }
}

- (void)hideAllMainSurfaces {
    if (_capsuleGlassView) _capsuleGlassView.hidden = YES;
    if (_capsuleMatteView) _capsuleMatteView.hidden = YES;
    if (_nativeSelectionLens) _nativeSelectionLens.hidden = YES;
    if (_fallbackSelectionPill) _fallbackSelectionPill.hidden = YES;
    if (_selectionRimView) _selectionRimView.hidden = YES;
    if (_sakuraPillView) _sakuraPillView.hidden = YES;
    for (UIView *v in _itemIcons) v.hidden = YES;
    for (UIView *v in _itemCaptions) v.hidden = YES;
    for (UIView *v in _itemBadges) v.hidden = YES;
    if (_plusGlassView) _plusGlassView.hidden = YES;
    if (_plusMatteView) _plusMatteView.hidden = YES;
    if (_plusAccentView) _plusAccentView.hidden = YES;
    if (_plusIconView) _plusIconView.hidden = YES;
    if (_collapseGlassView) _collapseGlassView.hidden = YES;
    if (_collapseMatteView) _collapseMatteView.hidden = YES;
    if (_collapseIconView) _collapseIconView.hidden = YES;
    if (_collapseDotView) _collapseDotView.hidden = YES;
}

- (void)syncFromLiveTabBar:(AWENormalModeTabBar *)douyinBar API_AVAILABLE(ios(26.0)) {
    if (!douyinBar || !gBar) return;
    self.frame = douyinBar.bounds;
    _hostView.frame = self.bounds;

    BOOL matte = DKGlassTabBarUsesMatte();
    BOOL pinkMist = DKGlassTabBarUsesPinkMistGlass();
    BOOL clearGlass = DKGlassTabBarUsesClear();
    BOOL sakura = DKGlassTabBarUsesSakuraSelected();
    UIUserInterfaceStyle pluginStyle = (gGlassStyle != UIUserInterfaceStyleUnspecified)
        ? gGlassStyle : DKPluginInterfaceStyle(douyinBar);
    UIUserInterfaceStyle barTrait = (gGlassMaterialStyle != UIUserInterfaceStyleUnspecified)
        ? gGlassMaterialStyle : DKGlassMaterialStyleFor(pluginStyle);
    UIUserInterfaceStyle glassStyle = (clearGlass || pinkMist) ? pluginStyle : barTrait;
    BOOL lightBackdrop = matte || (gInkStyle == UIUserInterfaceStyleLight);
    self.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
    self.overrideUserInterfaceStyle = barTrait;
    _hostView.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
    _hostView.overrideUserInterfaceStyle = barTrait;
    _hostView.targetStyle = barTrait;

    // 1. SiriAI 极简短线收缩态
    if (gHostSide == DKTabBarCollapseSideSiriai && gFeedProgress > 0.86) {
        [self hideAllMainSurfaces];
        if (gSiriaiMinimumFill && gSiriaiMinimumFill.opacity > 0.01f && !gSiriaiHidesLine) {
            _siriLineView.frame = gSiriaiMinimumFill.frame;
            _siriLineView.layer.cornerRadius = gSiriaiMinimumFill.cornerRadius;
            _siriLineView.layer.backgroundColor = gSiriaiMinimumFill.backgroundColor;
            _siriLineView.layer.borderColor = gSiriaiMinimumFill.borderColor;
            _siriLineView.layer.borderWidth = gSiriaiMinimumFill.borderWidth;
            _siriLineView.alpha = gSiriaiMinimumFill.opacity;
            _siriLineView.hidden = NO;
        } else {
            _siriLineView.hidden = YES;
        }
        return;
    }
    _siriLineView.hidden = YES;

    // 2. 系统单圆键收缩态（左/中/右圆键收缩）
    if (gCollapsed && gCollapsePlatter) {
        [self hideAllMainSurfaces];
        CGRect colRect = [gCollapsePlatter convertRect:gCollapsePlatter.bounds toView:douyinBar];
        _hostView.collapseDesiredEffect = [self configureSurfaceGlass:&_collapseGlassView
                                                                matte:&_collapseMatteView
                                                                 pink:&_collapsePinkView
                                                                frame:colRect
                                                             useMatte:matte
                                                          usePinkMist:pinkMist
                                                        lightBackdrop:lightBackdrop
                                                             barTrait:barTrait
                                                           glassStyle:glassStyle
                                                                alpha:1.0];
        _hostView.collapseEffectView = _collapseGlassView;
        if (!_collapseIconView) {
            _collapseIconView = [[UIImageView alloc] initWithFrame:CGRectZero];
            _collapseIconView.userInteractionEnabled = NO;
            _collapseIconView.contentMode = UIViewContentModeScaleAspectFit;
            [_hostView addSubview:_collapseIconView];
        }
        UIImage *selImg = gBar.selectedItem.selectedImage ?: gBar.selectedItem.image;
        _collapseIconView.image = selImg;
        CGSize imgSz = selImg ? selImg.size : CGSizeMake(26.0, 26.0);
        _collapseIconView.frame = CGRectMake(CGRectGetMidX(colRect) - imgSz.width * 0.5,
                                             CGRectGetMidY(colRect) - imgSz.height * 0.5,
                                             imgSz.width, imgSz.height);
        _collapseIconView.hidden = (selImg == nil);
        [_hostView bringSubviewToFront:_collapseIconView];

        if (gCollapseDot && !gCollapseDot.isHidden && gCollapseDot.superview) {
            if (!_collapseDotView) {
                _collapseDotView = [[UIView alloc] initWithFrame:CGRectZero];
                _collapseDotView.userInteractionEnabled = NO;
                [_hostView addSubview:_collapseDotView];
            }
            CGRect dotRect = [gCollapseDot convertRect:gCollapseDot.bounds toView:douyinBar];
            _collapseDotView.frame = dotRect;
            _collapseDotView.layer.cornerRadius = 0.5 * CGRectGetHeight(dotRect);
            _collapseDotView.backgroundColor = gCollapseDot.backgroundColor;
            _collapseDotView.hidden = NO;
            [_hostView bringSubviewToFront:_collapseDotView];
        } else if (_collapseDotView) {
            _collapseDotView.hidden = YES;
        }
        [_hostView syncBackdropNow];
        return;
    }
    if (_collapseGlassView) _collapseGlassView.hidden = YES;
    if (_collapseMatteView) _collapseMatteView.hidden = YES;
    if (_collapseIconView) _collapseIconView.hidden = YES;
    if (_collapseDotView) _collapseDotView.hidden = YES;

    // 3. 标准展开态 / TikTok 紧凑胶囊态 / SiriAI 过渡胶囊态（直接取实时 gPlatter 屏幕几何）
    CGRect capRect = CGRectZero;
    if (gPlatter && gPlatter.superview && !gPlatter.hidden && gPlatter.alpha > 0.01
        && CGRectGetWidth(gPlatter.bounds) > 2.0 && CGRectGetHeight(gPlatter.bounds) > 2.0) {
        capRect = [gPlatter convertRect:gPlatter.bounds toView:douyinBar];
    } else if (!CGRectIsEmpty(gCapsuleFrame)) {
        capRect = gCapsuleFrame;
    }
    if (CGRectIsEmpty(capRect) || CGRectGetWidth(capRect) <= 2.0 || CGRectGetHeight(capRect) <= 2.0) {
        [self hideAllMainSurfaces];
        return;
    }

    CGFloat barAlpha = gBar ? gBar.alpha : 1.0;
    CGFloat platterAlpha = (gPlatter ? gPlatter.alpha : 1.0) * barAlpha;
    CGFloat lensAlpha = gDockLensCarrier ? MIN(platterAlpha, (CGFloat)gDockLensCarrier.opacity * barAlpha) : platterAlpha;

    _hostView.capsuleDesiredEffect = [self configureSurfaceGlass:&_capsuleGlassView
                                                           matte:&_capsuleMatteView
                                                            pink:&_capsulePinkView
                                                           frame:capRect
                                                        useMatte:matte
                                                     usePinkMist:pinkMist
                                                   lightBackdrop:lightBackdrop
                                                        barTrait:barTrait
                                                      glassStyle:glassStyle
                                                           alpha:platterAlpha];
    _hostView.capsuleEffectView = _capsuleGlassView;

    NSArray<UITabBarItem *> *items = gBar.items;
    NSUInteger count = items.count;
    [self ensureItemPoolCount:count];

    NSInteger selectedIndex = (gBar.selectedItem && count > 0) ? (NSInteger)[items indexOfObjectIdenticalTo:gBar.selectedItem] : 0;
    if (selectedIndex < 0 || (NSUInteger)selectedIndex >= count) selectedIndex = 0;

    // 3a. 收集实时 _UITabButton 列几何（按 X 去重排序）
    NSMutableArray<UIView *> *uniqueButtons = [NSMutableArray arrayWithCapacity:MAX((NSUInteger)1, count)];
    if (gPlatter) {
        Class btnCls = NSClassFromString(kDKTabButtonClass);
        if (btnCls) {
            NSMutableArray<UIView *> *rawBtns = [NSMutableArray array];
            DKGlassCollectTabButtons(gPlatter, btnCls, rawBtns);
            [rawBtns sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
                CGFloat ax = [gPlatter convertPoint:a.center fromView:a.superview].x;
                CGFloat bx = [gPlatter convertPoint:b.center fromView:b.superview].x;
                return ax < bx ? NSOrderedAscending : (ax > bx ? NSOrderedDescending : NSOrderedSame);
            }];
            CGFloat lastX = -CGFLOAT_MAX;
            for (UIView *b in rawBtns) {
                CGFloat x = [gPlatter convertPoint:b.center fromView:b.superview].x;
                if (fabs(x - lastX) > 0.5) {
                    [uniqueButtons addObject:b];
                    lastX = x;
                }
            }
            if (gBar.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft
                && uniqueButtons.count > 1) {
                NSArray<UIView *> *rev = [[uniqueButtons reverseObjectEnumerator] allObjects];
                [uniqueButtons setArray:rev];
            }
        }
    }

    // 3b. 选中槽位胶囊（_hostView 坐标系，直接挂载原生 _UITabSelectionView 压暗透镜，消除亮灰白选中块变色）
    CGRect pillInHost = CGRectZero;
    CGFloat expectedSlotMidX = CGRectGetMinX(capRect)
        + CGRectGetWidth(capRect) * (((CGFloat)selectedIndex + 0.5) / (CGFloat)MAX((NSUInteger)1, count));
    if ((NSUInteger)selectedIndex < uniqueButtons.count) {
        UIView *selBtn = uniqueButtons[(NSUInteger)selectedIndex];
        expectedSlotMidX = [douyinBar convertPoint:selBtn.center fromView:selBtn.superview].x;
    }
    if (gDockSelection && gDockSelection.superview && !CGRectIsEmpty(gDockSelection.bounds)) {
        CGRect livePill = [gDockSelection convertRect:gDockSelection.bounds toView:douyinBar];
        if (CGRectGetWidth(livePill) > 4.0 && CGRectGetHeight(livePill) > 4.0) {
            if (fabs(CGRectGetMidX(livePill) - expectedSlotMidX) <= CGRectGetWidth(capRect) * 0.14) {
                pillInHost = livePill;
            } else {
                pillInHost = CGRectMake(expectedSlotMidX - CGRectGetWidth(livePill) * 0.5,
                                        CGRectGetMinY(livePill),
                                        CGRectGetWidth(livePill),
                                        CGRectGetHeight(livePill));
            }
        }
    }
    if (CGRectIsEmpty(pillInHost) && count > 0) {
        CGFloat pad = 4.0;
        CGFloat innerW = MAX(10.0, CGRectGetWidth(capRect) - pad * 2.0);
        CGFloat slotW = innerW / (CGFloat)count;
        pillInHost = CGRectMake(CGRectGetMinX(capRect) + pad + slotW * (CGFloat)selectedIndex,
                                CGRectGetMinY(capRect) + 4.0,
                                slotW,
                                MAX(10.0, CGRectGetHeight(capRect) - 8.0));
    }

    if (count == 0) {
        if (_nativeSelectionLens) _nativeSelectionLens.hidden = YES;
        if (_fallbackSelectionPill) _fallbackSelectionPill.hidden = YES;
        if (_selectionRimView) _selectionRimView.hidden = YES;
        if (_sakuraPillView) _sakuraPillView.hidden = YES;
    } else if (matte && sakura) {
        if (_nativeSelectionLens) _nativeSelectionLens.hidden = YES;
        if (_fallbackSelectionPill) _fallbackSelectionPill.hidden = YES;
        if (_selectionRimView) _selectionRimView.hidden = YES;
        if (!_sakuraPillView) {
            _sakuraPillView = [[DKVideoSelectedPillView alloc] initWithFrame:pillInHost];
            _sakuraPillView.userInteractionEnabled = NO;
            [_hostView addSubview:_sakuraPillView];
        }
        _sakuraPillView.lightBackdrop = YES;
        _sakuraPillView.translucentGlass = NO;
        _sakuraPillView.frame = pillInHost;
        _sakuraPillView.alpha = lensAlpha;
        _sakuraPillView.hidden = NO;
        [_hostView bringSubviewToFront:_sakuraPillView];
    } else if (matte) {
        if (_nativeSelectionLens) _nativeSelectionLens.hidden = YES;
        if (_sakuraPillView) _sakuraPillView.hidden = YES;
        if (_selectionRimView) _selectionRimView.hidden = YES;
        if (!_fallbackSelectionPill) {
            _fallbackSelectionPill = [[UIView alloc] initWithFrame:pillInHost];
            _fallbackSelectionPill.userInteractionEnabled = NO;
            _fallbackSelectionPill.layer.cornerCurve = kCACornerCurveCircular;
            [_hostView addSubview:_fallbackSelectionPill];
        }
        _fallbackSelectionPill.frame = pillInHost;
        _fallbackSelectionPill.layer.cornerRadius = pillInHost.size.height * 0.5;
        _fallbackSelectionPill.backgroundColor = [UIColor colorWithRed:228.0 / 255.0 green:226.0 / 255.0 blue:232.0 / 255.0 alpha:0.92];
        _fallbackSelectionPill.alpha = lensAlpha;
        _fallbackSelectionPill.hidden = NO;
        [_hostView bringSubviewToFront:_fallbackSelectionPill];
    } else {
        // 液态玻璃底板（模糊/清透/粉雾玻璃）统一采用原生 _UITabSelectionView(CABackdropLayer + updateBackground) 压暗透镜（对齐 Log 3 INS 模式），
        // 与实时 DKGlassManagedTabBar 内的 _UILiquidLensView -> _UITabSelectionView 保持 1:1 光学一致，彻底根除进出主页滑动时首页选中胶囊变灰粉/发白！
        if (_sakuraPillView) _sakuraPillView.hidden = YES;
        BOOL useNativeLens = NO;
        Class selCls = NSClassFromString(@"_UITabSelectionView");
        if (selCls && !_nativeSelectionLens) {
            @try {
                UIView *selView = [[selCls alloc] initWithFrame:pillInHost];
                if (selView && [NSStringFromClass(selView.layer.class) containsString:@"Backdrop"]) {
                    selView.userInteractionEnabled = NO;
                    selView.layer.cornerCurve = kCACornerCurveCircular;
                    selView.layer.masksToBounds = YES;
                    [_hostView addSubview:selView];
                    _nativeSelectionLens = selView;
                }
            } @catch (__unused NSException *e) {}
        }
        if (_nativeSelectionLens) {
            _nativeSelectionLens.frame = pillInHost;
            _nativeSelectionLens.overrideUserInterfaceStyle = barTrait;
            if ([_nativeSelectionLens respondsToSelector:@selector(setCornerConfiguration:)]
                && [UICornerConfiguration respondsToSelector:@selector(capsuleConfiguration)]) {
                _nativeSelectionLens.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
            }
            _nativeSelectionLens.layer.cornerRadius = pillInHost.size.height * 0.5;
            _nativeSelectionLens.alpha = lensAlpha;
            SEL updateBgSel = NSSelectorFromString(@"updateBackground");
            if ([_nativeSelectionLens respondsToSelector:updateBgSel]) {
                [UIView performWithoutAnimation:^{
                    ((void (*)(id, SEL))objc_msgSend)(_nativeSelectionLens, updateBgSel);
                }];
            }
            if (_nativeSelectionLens.layer.filters.count > 0 || _nativeSelectionLens.backgroundColor != nil) {
                _nativeSelectionLens.hidden = NO;
                [_hostView bringSubviewToFront:_nativeSelectionLens];
                _hostView.selectionBackdropView = _nativeSelectionLens;
                useNativeLens = YES;
            } else {
                _nativeSelectionLens.hidden = YES;
            }
        }
        if (!useNativeLens) {
            if (!_fallbackSelectionPill) {
                _fallbackSelectionPill = [[UIView alloc] initWithFrame:pillInHost];
                _fallbackSelectionPill.userInteractionEnabled = NO;
                _fallbackSelectionPill.layer.cornerCurve = kCACornerCurveCircular;
                [_hostView addSubview:_fallbackSelectionPill];
            }
            _fallbackSelectionPill.frame = pillInHost;
            _fallbackSelectionPill.layer.cornerRadius = pillInHost.size.height * 0.5;
            _fallbackSelectionPill.backgroundColor = (barTrait == UIUserInterfaceStyleLight)
                ? [UIColor colorWithWhite:0.0 alpha:0.065]
                : [UIColor colorWithWhite:0.0 alpha:0.22];
            _fallbackSelectionPill.alpha = lensAlpha;
            _fallbackSelectionPill.hidden = NO;
            [_hostView bringSubviewToFront:_fallbackSelectionPill];
        } else if (_fallbackSelectionPill) {
            _fallbackSelectionPill.hidden = YES;
        }

        if (!_selectionRimView) {
            _selectionRimView = [[UIView alloc] initWithFrame:pillInHost];
            _selectionRimView.userInteractionEnabled = NO;
            _selectionRimView.backgroundColor = UIColor.clearColor;
            _selectionRimView.layer.cornerCurve = kCACornerCurveCircular;
            _selectionRimView.layer.borderWidth = 0.5;
            [_hostView addSubview:_selectionRimView];
        }
        _selectionRimView.frame = pillInHost;
        _selectionRimView.layer.cornerRadius = pillInHost.size.height * 0.5;
        _selectionRimView.layer.borderColor = ((barTrait == UIUserInterfaceStyleLight)
            ? [UIColor colorWithWhite:0.0 alpha:0.04]
            : [UIColor colorWithWhite:1.0 alpha:0.045]).CGColor;
        _selectionRimView.alpha = lensAlpha;
        _selectionRimView.hidden = NO;
        [_hostView bringSubviewToFront:_selectionRimView];
    }

    // 3c. 收集实时原生未读角标（_UIBarBadgeView），按屏幕 X 归属到对应栏目，消除转场角标移位与字号跳变
    NSMutableArray<UIView *> *liveBadgeViews = [NSMutableArray array];
    if (gPlatter) {
        if (!gCachedNativeBadges || gCachedBadgeBar != gBar || gCachedNativeBadges.count == 0) {
            if (!gCachedNativeBadges) gCachedNativeBadges = [NSHashTable weakObjectsHashTable];
            else [gCachedNativeBadges removeAllObjects];
            DKGlassCollectNativeBadgeSubviews(gBar, 0);
            gCachedBadgeBar = gBar;
        }
        for (UIView *bv in gCachedNativeBadges.allObjects) {
            if (!bv || bv.hidden || bv.alpha <= 0.01 || !bv.superview || CGRectIsEmpty(bv.bounds)) continue;
            if ([NSStringFromClass(bv.class) hasSuffix:@"BadgeContainerView"]) continue;
            [liveBadgeViews addObject:bv];
        }
    }

    CGFloat pad = 4.0;
    CGFloat slotW = count > 0 ? (MAX(10.0, CGRectGetWidth(capRect) - pad * 2.0) / (CGFloat)count) : CGRectGetWidth(capRect);
    BOOL hideBadgeCompact = gCachedHideDotPref && DKTabBarCollapseUsesFeedMotion(gHostSide) && gFeedProgress >= 0.48;
    UIColor *sysRed = [UIColor.systemRedColor resolvedColorWithTraitCollection:gBar.traitCollection];

    for (NSUInteger i = 0; i < _itemIcons.count; i++) {
        UIImageView *iconView = _itemIcons[i];
        UILabel *capLabel = _itemCaptions[i];
        UILabel *badgeLabel = _itemBadges[i];
        if (i >= count) {
            iconView.hidden = YES;
            capLabel.hidden = YES;
            badgeLabel.hidden = YES;
            continue;
        }

        UITabBarItem *item = items[i];
        BOOL isSel = ((NSInteger)i == selectedIndex);
        UIImage *img = isSel ? (item.selectedImage ?: item.image) : (item.image ?: item.selectedImage);
        iconView.image = img;

        CGRect iconRectInHost = CGRectZero;
        BOOL hasCaption = NO;

        if (DKTabBarCollapseUsesFeedMotion(gHostSide) && gFeedDockItems.count > 0) {
            for (DKFeedDockItemView *part in gFeedDockItems) {
                if (part.itemIndex != i || !part.icon || !part.icon.superview) continue;
                CGRect rBar = [part.icon convertRect:part.icon.bounds toView:douyinBar];
                if (!CGRectIsEmpty(rBar)) {
                    iconRectInHost = rBar;
                }
                UILabel *liveCap = part.caption;
                if (liveCap && !liveCap.hidden && liveCap.alpha > 0.01 && liveCap.text.length > 0 && liveCap.superview) {
                    capLabel.frame = [liveCap convertRect:liveCap.bounds toView:douyinBar];
                    capLabel.text = liveCap.text;
                    capLabel.font = liveCap.font;
                    capLabel.textColor = liveCap.textColor;
                    capLabel.alpha = liveCap.alpha * barAlpha;
                    hasCaption = YES;
                }
                break;
            }
        } else if (i < uniqueButtons.count) {
            UIView *liveBtn = uniqueButtons[i];
            UIImageView *liveIcon = (UIImageView *)DKGlassFindKind(liveBtn, UIImageView.class);
            if (liveIcon && liveIcon.superview && !CGRectIsEmpty(liveIcon.bounds)) {
                iconRectInHost = [liveIcon convertRect:liveIcon.bounds toView:douyinBar];
            }
        }

        if (CGRectIsEmpty(iconRectInHost) || CGRectGetWidth(iconRectInHost) <= 1.0) {
            CGSize sz = img ? img.size : CGSizeMake(24.0, 24.0);
            CGFloat cx = CGRectGetMinX(capRect) + pad + slotW * ((CGFloat)i + 0.5);
            CGFloat cy = CGRectGetMinY(capRect) + CGRectGetHeight(capRect) * (hasCaption ? 0.39 : 0.5);
            iconRectInHost = CGRectMake(cx - sz.width * 0.5, cy - sz.height * 0.5, sz.width, sz.height);
        }

        iconView.frame = iconRectInHost;
        iconView.alpha = (gFeedHasLastItemState ? gFeedLastItemContentAlpha : 1.0) * barAlpha;
        iconView.hidden = (img == nil);
        [_hostView bringSubviewToFront:iconView];

        capLabel.hidden = !hasCaption;
        if (hasCaption) [_hostView bringSubviewToFront:capLabel];

        NSString *badgeVal = hideBadgeCompact ? nil : item.badgeValue;
        if (!badgeVal && !hideBadgeCompact && i < gItemButtons.count) {
            badgeVal = DKGlassBadgeValue(gItemButtons[i]);
        }
        if (badgeVal != nil) {
            CGFloat slotCenterX = CGRectGetMinX(iconRectInHost) + CGRectGetWidth(iconRectInHost) * 0.5;
            CGRect liveBadgeRect = CGRectZero;
            CGFloat liveBadgeAlpha = 1.0;
            for (UIView *bv in liveBadgeViews) {
                CGRect rInBar = [bv convertRect:bv.bounds toView:douyinBar];
                if (CGRectGetHeight(rInBar) >= 4.0 && fabs(CGRectGetMidX(rInBar) - slotCenterX) <= slotW * 0.55) {
                    liveBadgeRect = rInBar;
                    liveBadgeAlpha = bv.alpha;
                    break;
                }
            }
            badgeLabel.backgroundColor = sysRed;
            if (!CGRectIsEmpty(liveBadgeRect)) {
                badgeLabel.text = badgeVal;
                CGFloat bh = CGRectGetHeight(liveBadgeRect);
                badgeLabel.font = [UIFont systemFontOfSize:MAX(9.0, bh * 0.65) weight:UIFontWeightSemibold];
                badgeLabel.frame = liveBadgeRect;
                badgeLabel.layer.cornerRadius = bh * 0.5;
                badgeLabel.alpha = liveBadgeAlpha * barAlpha;
            } else if (badgeVal.length == 0) {
                CGFloat dot = 8.0;
                badgeLabel.text = @"";
                badgeLabel.frame = CGRectMake(slotCenterX + 8.0, CGRectGetMidY(capRect) - 17.0, dot, dot);
                badgeLabel.layer.cornerRadius = dot * 0.5;
                badgeLabel.alpha = barAlpha;
            } else {
                badgeLabel.text = badgeVal;
                badgeLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
                CGSize bsz = [badgeLabel sizeThatFits:CGSizeMake(44.0, 18.0)];
                CGFloat bh = 18.0;
                CGFloat bw = MAX(bh, ceil(bsz.width) + 8.0);
                badgeLabel.frame = CGRectMake(slotCenterX + 5.0, CGRectGetMinY(capRect) + 6.0, bw, bh);
                badgeLabel.layer.cornerRadius = bh * 0.5;
                badgeLabel.alpha = barAlpha;
            }
            badgeLabel.hidden = NO;
            [_hostView bringSubviewToFront:badgeLabel];
        } else {
            badgeLabel.hidden = YES;
        }
    }

    // 4. 右侧独立圆形拍摄按钮（同样直接挂载无遮罩 UIVisualEffectView + capsuleConfiguration）
    BOOL showPlus = gPlusKey && !gPlusKey.isHidden && gPlusKey.alpha > 0.01 && !gCollapsed;
    CGRect plusRect = CGRectZero;
    if (showPlus) {
        plusRect = (DKTabBarCollapseUsesFeedMotion(gHostSide) && !CGRectIsEmpty(gFeedCameraFrame))
            ? gFeedCameraFrame : gPlusKey.frame;
        if (CGRectIsEmpty(plusRect) || CGRectGetWidth(plusRect) <= 2.0) showPlus = NO;
    }
    if (showPlus) {
        _hostView.plusDesiredEffect = [self configureSurfaceGlass:&_plusGlassView
                                                            matte:&_plusMatteView
                                                             pink:&_plusPinkView
                                                            frame:plusRect
                                                         useMatte:matte
                                                      usePinkMist:pinkMist
                                                    lightBackdrop:lightBackdrop
                                                         barTrait:(matte ? UIUserInterfaceStyleLight : barTrait)
                                                       glassStyle:(matte ? UIUserInterfaceStyleLight : glassStyle)
                                                            alpha:gPlusKey.alpha];
        _hostView.plusEffectView = _plusGlassView;

        CGFloat baseD = MAX(1.0, CGRectGetWidth(gPlusKey.bounds));
        CGFloat scaleRatio = CGRectGetWidth(plusRect) / baseD;
        CGSize iconSz = gPlusIcon ? CGSizeMake(CGRectGetWidth(gPlusIcon.bounds) * scaleRatio,
                                               CGRectGetHeight(gPlusIcon.bounds) * scaleRatio)
                                  : CGSizeMake(CGRectGetWidth(plusRect) * 0.52, CGRectGetHeight(plusRect) * 0.52);
        CGRect centeredIcon = CGRectMake(CGRectGetMidX(plusRect) - iconSz.width * 0.5,
                                         CGRectGetMidY(plusRect) - iconSz.height * 0.5,
                                         iconSz.width, iconSz.height);
        if (gPlusAccent && !gPlusAccent.isHidden && gPlusAccent.image) {
            if (!_plusAccentView) {
                _plusAccentView = [[UIImageView alloc] initWithFrame:CGRectZero];
                _plusAccentView.userInteractionEnabled = NO;
                _plusAccentView.contentMode = UIViewContentModeScaleAspectFit;
                [_hostView addSubview:_plusAccentView];
            }
            _plusAccentView.image = gPlusAccent.image;
            _plusAccentView.frame = centeredIcon;
            _plusAccentView.alpha = gPlusKey.alpha;
            _plusAccentView.hidden = NO;
            [_hostView bringSubviewToFront:_plusAccentView];
        } else if (_plusAccentView) {
            _plusAccentView.hidden = YES;
        }
        if (!_plusIconView) {
            _plusIconView = [[UIImageView alloc] initWithFrame:CGRectZero];
            _plusIconView.userInteractionEnabled = NO;
            _plusIconView.contentMode = UIViewContentModeScaleAspectFit;
            [_hostView addSubview:_plusIconView];
        }
        _plusIconView.image = gPlusIcon.image;
        _plusIconView.tintColor = gPlusIcon.tintColor;
        _plusIconView.frame = centeredIcon;
        _plusIconView.alpha = gPlusKey.alpha;
        _plusIconView.hidden = (gPlusIcon.image == nil);
        [_hostView bringSubviewToFront:_plusIconView];
    } else {
        if (_plusGlassView) _plusGlassView.hidden = YES;
        if (_plusMatteView) _plusMatteView.hidden = YES;
        if (_plusAccentView) _plusAccentView.hidden = YES;
        if (_plusIconView) _plusIconView.hidden = YES;
    }

    [_hostView syncBackdropNow];
}

@end

static AWENormalModeTabBar *DKGlassTargetBarForFakeTabBar(AWEFakeTabBar *fakeBar) {
    if (!fakeBar || !gDouyinBar || !DKGlassTabBarActive() || gNativeCoverActive) return nil;
    UITabBar *real = [fakeBar respondsToSelector:@selector(realBar)] ? fakeBar.realBar : nil;
    if (!real || real == (UITabBar *)gDouyinBar
        || (fakeBar.window && fakeBar.window == gDouyinBar.window)) {
        return gDouyinBar;
    }
    return nil;
}

static UIImage *DKGlassRenderTransitionImageIfActive(AWENormalModeTabBar *bar) {
    if (@available(iOS 26.0, *)) {
        if (!NSThread.isMainThread || gGlassCapturingSnapshot || !bar || bar != gDouyinBar
            || !gBar || !DKGlassTabBarActive() || gNativeCoverActive || CGRectIsEmpty(bar.bounds)) {
            return nil;
        }
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
        fmt.opaque = NO;
        CGFloat sc = bar.window.windowScene.screen.scale;
        fmt.scale = sc > 0.0 ? sc : UIScreen.mainScreen.scale;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:bar.bounds format:fmt];
        return [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *ctx) {
            BOOL matte = DKGlassTabBarUsesMatte();
            UIUserInterfaceStyle pluginStyle = (gGlassStyle != UIUserInterfaceStyleUnspecified)
                ? gGlassStyle : DKPluginInterfaceStyle(bar);
            BOOL darkSurface = !matte && (pluginStyle == UIUserInterfaceStyleDark);
            UIColor *fillColor = matte
                ? [UIColor colorWithRed:245.0 / 255.0 green:242.0 / 255.0 blue:246.0 / 255.0 alpha:0.95]
                : (darkSurface ? [UIColor colorWithWhite:0.0 alpha:0.30]
                               : [UIColor colorWithWhite:1.0 alpha:0.14]);
            UIColor *rimColor = darkSurface
                ? [UIColor colorWithWhite:1.0 alpha:0.14]
                : [UIColor colorWithWhite:1.0 alpha:0.26];

            CGRect capRect = (gPlatter && gPlatter.superview && !CGRectIsEmpty(gPlatter.bounds))
                ? [gPlatter convertRect:gPlatter.bounds toView:bar] : gCapsuleFrame;
            if (!CGRectIsEmpty(capRect) && CGRectGetWidth(capRect) > 4.0) {
                CGFloat r = CGRectGetHeight(capRect) * 0.5;
                UIBezierPath *cp = [UIBezierPath bezierPathWithRoundedRect:capRect cornerRadius:r];
                [fillColor setFill];
                [cp fill];
                cp.lineWidth = 0.6;
                [rimColor setStroke];
                [cp stroke];

                if (gDockSelection && gDockSelection.superview && !CGRectIsEmpty(gDockSelection.bounds)) {
                    CGRect pill = [gDockSelection convertRect:gDockSelection.bounds toView:bar];
                    UIBezierPath *pp = [UIBezierPath bezierPathWithRoundedRect:pill cornerRadius:CGRectGetHeight(pill) * 0.5];
                    if (!matte) {
                        [pp fillWithBlendMode:kCGBlendModeDestinationOut alpha:1.0];
                    }
                    [(matte ? [UIColor colorWithRed:228.0 / 255.0 green:226.0 / 255.0 blue:232.0 / 255.0 alpha:0.92]
                            : (darkSurface ? [UIColor colorWithWhite:0.0 alpha:0.22]
                                           : [UIColor colorWithWhite:0.0 alpha:0.065])) setFill];
                    [pp fill];
                }
                NSArray<UITabBarItem *> *items = gBar.items;
                NSInteger selIdx = (gBar.selectedItem && items.count > 0)
                    ? (NSInteger)[items indexOfObjectIdenticalTo:gBar.selectedItem] : 0;
                if (DKTabBarCollapseUsesFeedMotion(gHostSide) && gFeedDockItems.count > 0) {
                    for (DKFeedDockItemView *part in gFeedDockItems) {
                        if (part.itemIndex >= items.count || !part.icon.superview) continue;
                        UITabBarItem *it = items[part.itemIndex];
                        BOOL isSel = ((NSInteger)part.itemIndex == selIdx);
                        UIImage *im = isSel ? (it.selectedImage ?: it.image) : (it.image ?: it.selectedImage);
                        if (im) [im drawInRect:[part.icon convertRect:part.icon.bounds toView:bar]];
                        if (part.caption && !part.caption.hidden && part.caption.text.length > 0 && part.caption.superview) {
                            NSDictionary *attrs = @{
                                NSFontAttributeName: part.caption.font ?: [UIFont systemFontOfSize:10.0 weight:UIFontWeightSemibold],
                                NSForegroundColorAttributeName: part.caption.textColor ?: UIColor.whiteColor,
                            };
                            CGRect cr = [part.caption convertRect:part.caption.bounds toView:bar];
                            CGSize tsz = [part.caption.text sizeWithAttributes:attrs];
                            [part.caption.text drawInRect:CGRectMake(CGRectGetMidX(cr) - tsz.width * 0.5,
                                                                     CGRectGetMidY(cr) - tsz.height * 0.5,
                                                                     tsz.width, tsz.height)
                                           withAttributes:attrs];
                        }
                    }
                } else if (gPlatter && items.count > 0) {
                    Class btnCls = NSClassFromString(kDKTabButtonClass);
                    NSMutableArray<UIView *> *rawBtns = [NSMutableArray array];
                    if (btnCls) DKGlassCollectTabButtons(gPlatter, btnCls, rawBtns);
                    [rawBtns sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
                        CGFloat ax = [gPlatter convertPoint:a.center fromView:a.superview].x;
                        CGFloat bx = [gPlatter convertPoint:b.center fromView:b.superview].x;
                        return ax < bx ? NSOrderedAscending : (ax > bx ? NSOrderedDescending : NSOrderedSame);
                    }];
                    NSMutableArray<UIView *> *uniqueBtns = [NSMutableArray arrayWithCapacity:items.count];
                    CGFloat lastX = -CGFLOAT_MAX;
                    for (UIView *b in rawBtns) {
                        CGFloat x = [gPlatter convertPoint:b.center fromView:b.superview].x;
                        if (fabs(x - lastX) > 0.5) {
                            [uniqueBtns addObject:b];
                            lastX = x;
                        }
                    }
                    for (NSUInteger i = 0; i < items.count; i++) {
                        UITabBarItem *it = items[i];
                        BOOL isSel = ((NSInteger)i == selIdx);
                        UIImage *im = isSel ? (it.selectedImage ?: it.image) : (it.image ?: it.selectedImage);
                        if (!im) continue;
                        CGRect ir = CGRectZero;
                        if (i < uniqueBtns.count) {
                            UIImageView *liveIcon = (UIImageView *)DKGlassFindKind(uniqueBtns[i], UIImageView.class);
                            if (liveIcon && liveIcon.superview && !CGRectIsEmpty(liveIcon.bounds)) {
                                ir = [liveIcon convertRect:liveIcon.bounds toView:bar];
                            }
                        }
                        if (CGRectIsEmpty(ir)) {
                            CGFloat slotW = MAX(10.0, CGRectGetWidth(capRect) - 8.0) / (CGFloat)items.count;
                            CGFloat cx = CGRectGetMinX(capRect) + 4.0 + slotW * ((CGFloat)i + 0.5);
                            CGFloat cy = CGRectGetMidY(capRect);
                            ir = CGRectMake(cx - im.size.width * 0.5, cy - im.size.height * 0.5, im.size.width, im.size.height);
                        }
                        [im drawInRect:ir];
                    }
                }
            }
            if (gPlusKey && !gPlusKey.isHidden && gPlusKey.alpha > 0.01 && !gCollapsed) {
                CGRect pr = (DKTabBarCollapseUsesFeedMotion(gHostSide) && !CGRectIsEmpty(gFeedCameraFrame))
                    ? gFeedCameraFrame : gPlusKey.frame;
                if (!CGRectIsEmpty(pr)) {
                    UIBezierPath *kp = [UIBezierPath bezierPathWithRoundedRect:pr cornerRadius:CGRectGetHeight(pr) * 0.5];
                    [fillColor setFill];
                    [kp fill];
                    kp.lineWidth = 0.6;
                    [rimColor setStroke];
                    [kp stroke];
                    if (gPlusIcon.image) {
                        CGFloat ratio = CGRectGetWidth(pr) / MAX(1.0, CGRectGetWidth(gPlusKey.bounds));
                        CGSize isz = CGSizeMake(CGRectGetWidth(gPlusIcon.bounds) * ratio, CGRectGetHeight(gPlusIcon.bounds) * ratio);
                        CGRect ir = CGRectMake(CGRectGetMidX(pr) - isz.width * 0.5, CGRectGetMidY(pr) - isz.height * 0.5, isz.width, isz.height);
                        UIImage *pImg = gPlusIcon.tintColor
                            ? [gPlusIcon.image imageWithTintColor:gPlusIcon.tintColor renderingMode:UIImageRenderingModeAlwaysOriginal]
                            : gPlusIcon.image;
                        [pImg drawInRect:ir];
                    }
                }
            }
        }];
    }
    return nil;
}

static UIView *DKGlassMakeLiveTransitionReplicaIfActive(AWENormalModeTabBar *bar);

static UIView *DKGlassMakeResizableTransitionSnapshot(AWENormalModeTabBar *bar, CGRect cropRect) {
    UIView *full = DKGlassMakeLiveTransitionReplicaIfActive(bar);
    if (!full) return nil;
    if (CGRectIsEmpty(cropRect) || CGRectEqualToRect(cropRect, bar.bounds)) return full;
    UIView *clip = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, CGRectGetWidth(cropRect), CGRectGetHeight(cropRect))];
    clip.userInteractionEnabled = NO;
    clip.backgroundColor = UIColor.clearColor;
    clip.clipsToBounds = NO;
    full.frame = CGRectMake(-CGRectGetMinX(cropRect), -CGRectGetMinY(cropRect),
                            CGRectGetWidth(bar.bounds), CGRectGetHeight(bar.bounds));
    [clip addSubview:full];
    return clip;
}

static DKGlassTransitionSnapshotView *DKGlassEnsureTransitionSnapshotView(AWENormalModeTabBar *bar) {
    if (!gGlassTransitionSnapshotView) {
        gGlassTransitionSnapshotView = [[DKGlassTransitionSnapshotView alloc] initWithFrame:bar.bounds];
    }
    if (gGlassTransitionSnapshotView.superview != bar) {
        [bar addSubview:gGlassTransitionSnapshotView];
    }
    return (DKGlassTransitionSnapshotView *)gGlassTransitionSnapshotView;
}

static UIView *DKGlassMakeLiveTransitionReplicaIfActive(AWENormalModeTabBar *bar) {
    if (@available(iOS 26.0, *)) {
        if (NSThread.isMainThread && !gGlassCapturingSnapshot
            && bar && bar == gDouyinBar && gBar && DKGlassTabBarActive() && !gNativeCoverActive) {
            DKGlassTransitionSnapshotView *replica = [[DKGlassTransitionSnapshotView alloc] initWithFrame:bar.bounds];
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [UIView performWithoutAnimation:^{
                [replica syncFromLiveTabBar:bar];
            }];
            [CATransaction commit];
            return replica;
        }
    }
    return nil;
}

static id DKGlassCaptureWithSnapshotFallback(AWENormalModeTabBar *bar,
                                             id (^captureBlock)(BOOL effectiveUpdates),
                                             BOOL requestedUpdates) {
    if (@available(iOS 26.0, *)) {
        BOOL shouldWrap = NSThread.isMainThread && !gGlassCapturingSnapshot
            && bar && bar == gDouyinBar && gBar && DKGlassTabBarActive() && !gNativeCoverActive;
        if (!shouldWrap) {
            return captureBlock(requestedUpdates);
        }
        UIView *host = DKGlassHostView();
        BOOL wasHostHidden = host ? host.isHidden : YES;
        BOOL wasPlusHidden = gPlusKey ? gPlusKey.isHidden : YES;
        BOOL wasSiriHidden = gSiriaiMinimumFill ? gSiriaiMinimumFill.isHidden : YES;
        DKGlassTransitionSnapshotView *snapView = DKGlassEnsureTransitionSnapshotView(bar);
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            [snapView syncFromLiveTabBar:bar];
            snapView.hidden = NO;
            [bar insertSubview:snapView belowSubview:host ?: bar.subviews.firstObject];
        }];
        [CATransaction commit];

        gGlassCapturingSnapshot = YES;
        @try {
            return captureBlock(requestedUpdates);
        } @finally {
            gGlassCapturingSnapshot = NO;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [UIView performWithoutAnimation:^{
                snapView.hidden = YES;
                if (host) host.hidden = wasHostHidden;
                if (gPlusKey) gPlusKey.hidden = wasPlusHidden;
                if (gSiriaiMinimumFill) gSiriaiMinimumFill.hidden = wasSiriHidden;
            }];
            [CATransaction commit];
        }
    }
    return captureBlock(requestedUpdates);
}

#pragma mark - Hook

%group DKGlassTabBarHooks

%hook AWENormalModeTabBar

- (void)layoutSubviews {
    %orig;
    if (@available(iOS 26.0, *)) {
        DKGlassUpdate(self);
    }
}

- (void)setBackgroundColor:(UIColor *)backgroundColor {
    if (self == gDouyinBar && gBar && DKGlassTabBarActive() && !gNativeCoverActive
        && backgroundColor && CGColorGetAlpha(backgroundColor.CGColor) > 0.001) {
        %orig(UIColor.clearColor);
        return;
    }
    %orig;
}

- (UIView *)snapshotViewAfterScreenUpdates:(BOOL)afterUpdates {
    UIView *liveReplica = DKGlassMakeLiveTransitionReplicaIfActive(self);
    if (liveReplica) return liveReplica;
    return (UIView *)DKGlassCaptureWithSnapshotFallback(self, ^id(BOOL effectiveUpdates) {
        return %orig(effectiveUpdates);
    }, afterUpdates);
}

- (UIView *)resizableSnapshotViewFromRect:(CGRect)rect afterScreenUpdates:(BOOL)afterUpdates withCapInsets:(UIEdgeInsets)capInsets {
    UIView *cropped = DKGlassMakeResizableTransitionSnapshot(self, rect);
    if (cropped) return cropped;
    return (UIView *)DKGlassCaptureWithSnapshotFallback(self, ^id(BOOL effectiveUpdates) {
        return %orig(rect, effectiveUpdates, capInsets);
    }, afterUpdates);
}

- (BOOL)drawViewHierarchyInRect:(CGRect)rect afterScreenUpdates:(BOOL)afterUpdates {
    UIImage *img = DKGlassRenderTransitionImageIfActive(self);
    if (img) {
        [img drawInRect:rect];
        return YES;
    }
    __block BOOL ok = NO;
    DKGlassCaptureWithSnapshotFallback(self, ^id(BOOL effectiveUpdates) {
        ok = %orig(rect, effectiveUpdates);
        return nil;
    }, afterUpdates);
    return ok;
}

- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (self == gDouyinBar && gBar && DKGlassTabBarActive() && !gNativeCoverActive
        && subview != DKGlassHostView() && subview != gPlusKey && subview != gGlassTransitionSnapshotView) {
        DKGlassSetDouyinContentVisible(self, DKGlassValue(self, @"tabBarButtons"), NO);
    }
}

- (void)setHidden:(BOOL)hidden {
    BOOL wasHidden = self.isHidden;
    %orig;
    if (!hidden && self == gDouyinBar && DKGlassTabBarActive()) {
        if (!gNativeCoverActive) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [UIView performWithoutAnimation:^{
                DKGlassSetDouyinContentVisible(self, DKGlassValue(self, @"tabBarButtons"), NO);
            }];
            [CATransaction commit];
        }
        if (wasHidden) DKProgressOffsetRequestDockResync();
    }
}

- (void)setAlpha:(CGFloat)alpha {
    CGFloat prevAlpha = self.alpha;
    %orig;
    if (alpha > 0.01 && self == gDouyinBar && DKGlassTabBarActive()) {
        if (!gNativeCoverActive) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [UIView performWithoutAnimation:^{
                DKGlassSetDouyinContentVisible(self, DKGlassValue(self, @"tabBarButtons"), NO);
            }];
            [CATransaction commit];
        }
        if (prevAlpha <= 0.01) DKProgressOffsetRequestDockResync();
    }
}

%end



// 角标变化不一定伴随底栏重新布局（收到推送时就不会），故在抖音写入角标的两个入口上
// 立即重跑一次同步。逐帧同步只兜稳态。
%hook AWENormalModeTabBarGeneralButton

- (id)p_showBadgeWithStyle:(unsigned long long)style count:(long long)count text:(id)text config:(id)config {
    id result = %orig;
    if (gBar) {
        if (DKGlassDeferHostLayout()) gFeedMotionDeferredUpdate = YES;
        else DKGlassSyncBadges();
    }
    return result;
}

- (void)hideBadge {
    %orig;
    if (gBar) {
        if (DKGlassDeferHostLayout()) gFeedMotionDeferredUpdate = YES;
        else DKGlassSyncBadges();
    }
}

%end

// 这两个子视图是其他插件改底栏内容的落点：DYYY 在 TextView 里写 label.text 改标题，
// 在 BadgeContainerView 里把 DUXBadge 隐掉。见 DKGlassScheduleMirror。
%hook AWENormalModeTabBarTextView

- (void)layoutSubviews {
    %orig;
    DKGlassScheduleMirror();
}

// 抖音写文字色的两个入口（类信息实证；首页那颗的 AWENormalModeTabBarFeedView 继承本类、
// 不重写这两个方法，所以一处覆盖全部四颗）。挂布局读到的必然是写入之前的旧值——写色本身
// 不触发布局，beta3 首页因此一直停在上一页的样本上。%orig 之后排一次补读，合并调度保证
// 一轮最多跑一趟。两处各自记数：若某一个长期为 0，说明它是多余的，可以删。
- (void)textColorChangedWithSelectedStatus:(BOOL)selected {
    %orig;
    gInkColorHits++;
    DKGlassScheduleMirror();
}

- (void)tabbarStatusDidChanged:(long long)status animated:(BOOL)animated {
    %orig;
    gInkStatusHits++;
    DKGlassScheduleMirror();
}

%end

%hook AWENormalModeTabBarBadgeContainerView

- (void)layoutSubviews {
    %orig;
    DKGlassScheduleMirror();
}

%end

%end

// The lifted glass and its punchout move with the native lens, outside
// the resting selection layer. Leave all other UIKit lenses untouched.
@interface DKGlassDockLens : UIView
@end

%group DKGlassDockLensHooks
%hook DKGlassDockLens
- (void)setFrame:(CGRect)frame {
    UIView *lens = (UIView *)self;
    UIView *platter = lens.superview;
    if (platter && platter == gPlatter) {
        CGFloat w = CGRectGetWidth(frame);
        frame.origin.x = DKDockLensCenterX(CGRectGetMidX(frame), w, CGRectGetWidth(platter.bounds)) - w * 0.5;
    }
    %orig(frame);
}

- (void)setCenter:(CGPoint)center {
    UIView *lens = (UIView *)self;
    UIView *platter = lens.superview;
    if (platter && platter == gPlatter) {
        CGAffineTransform t = lens.transform;
        CGFloat width = CGRectGetWidth(CGRectApplyAffineTransform(lens.bounds, t));
        center.x = DKDockLensCenterX(center.x + t.tx, width, CGRectGetWidth(platter.bounds)) - t.tx;
    }
    %orig(center);
}

- (void)setTransform:(CGAffineTransform)t {
    UIView *lens = (UIView *)self;
    UIView *platter = lens.superview;
    if (platter && platter == gPlatter && !CGAffineTransformIsIdentity(t)) {
        CGFloat width = CGRectGetWidth(CGRectApplyAffineTransform(lens.bounds, t));
        CGFloat x = lens.center.x;
        t.tx = DKDockLensCenterX(x + t.tx, width, CGRectGetWidth(platter.bounds)) - x;
    }
    %orig(t);
}
%end
%end

@interface _UITabSelectionView : UIView
@end

%group DKGlassSelectionLayerHooks
%hook _UITabSelectionView

- (void)layoutSubviews {
    %orig;
    DKGlassSyncSelectionLayerBounds(self);
}

%end
%end

// 方法名与参数来自 41.1 的本机类转储；整组仅在这些入口实际存在时安装。
// 覆盖层自身显隐不要求底栏布局，因此同步在业务入口与原生动画完成时执行。
%group DKGlassNativeCoverHooks
%hook AWENormalModeTabBar

- (void)updateCustomCoverViewWithModel:(id)model {
    %orig;
    DKGlassNativeCoverDidChange(self);
}

- (void)p_showCustomCoverView:(id)model {
    %orig;
    DKGlassNativeCoverDidChange(self);
}

- (void)p_hideCustomCoverView {
    %orig;
    DKGlassNativeCoverDidChange(self);
}

- (void)setCustomCoverView:(UIView *)cover {
    %orig;
    DKGlassNativeCoverDidChange(self);
}

%end
%end

static void DKGlassSuppressNativeBackdropNonAnimated(AWENormalModeTabBar *bar) {
    if (!bar || bar != gDouyinBar || !gBar || !DKGlassTabBarActive() || gNativeCoverActive) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        DKGlassSetDouyinContentVisible(bar, DKGlassValue(bar, @"tabBarButtons"), NO);
    }];
    [CATransaction commit];
}

%group DKGlassLightModeSetupHooks
%hook AWENormalModeTabBar

- (void)setupWithLightMode:(BOOL)lightMode businessID:(id)businessID {
    %orig;
    DKGlassSuppressNativeBackdropNonAnimated(self);
}

- (void)tabBarBlurView:(id)blurView didSetBackgroundColor:(id)color {
    %orig;
    DKGlassSuppressNativeBackdropNonAnimated(self);
}

%end
%end

%group DKGlassHambSkinProgressHooks
%hook AWENormalModeTabBar

- (void)updateBackgroundImagesByHambLightModeWithProgress:(double)progress {
    %orig;
    DKGlassSuppressNativeBackdropNonAnimated(self);
}

- (void)showBackgroundImagesByHambWithProgress:(double)progress needReloadRenderer:(BOOL)reload {
    %orig;
    DKGlassSuppressNativeBackdropNonAnimated(self);
}

%end
%end

%group DKGlassLightModeTransitionHooks
%hook AWENormalModeTabBar

- (void)switchToLightModeWithProgress:(double)progress businessID:(id)businessID {
    %orig;
    DKGlassSuppressNativeBackdropNonAnimated(self);
}

%end
%end

%group DKGlassCompactLightProgressHooks
%hook AWENormalModeTabBar

- (void)updateCompactModeViewToLightModeWithProgress:(double)progress {
    %orig;
    DKGlassSuppressNativeBackdropNonAnimated(self);
}

- (void)setBackgroundImagesHidden:(BOOL)hidden {
    %orig;
    DKGlassSuppressNativeBackdropNonAnimated(self);
}

%end
%end

%group DKGlassAweSnapshotHooks
%hook AWENormalModeTabBar

- (id)awe_snapshotImageView {
    UIView *liveReplica = DKGlassMakeLiveTransitionReplicaIfActive(self);
    if (liveReplica) return liveReplica;
    return DKGlassCaptureWithSnapshotFallback(self, ^id(__unused BOOL effectiveUpdates) {
        return %orig;
    }, YES);
}

- (id)awe_snapshotImageViewAfterScreenUpdates:(BOOL)afterUpdates {
    UIView *liveReplica = DKGlassMakeLiveTransitionReplicaIfActive(self);
    if (liveReplica) return liveReplica;
    return DKGlassCaptureWithSnapshotFallback(self, ^id(BOOL effectiveUpdates) {
        return %orig(effectiveUpdates);
    }, afterUpdates);
}

- (id)awe_snapshotImageAfterScreenUpdates:(BOOL)afterUpdates {
    UIImage *img = DKGlassRenderTransitionImageIfActive(self);
    if (img) return img;
    return DKGlassCaptureWithSnapshotFallback(self, ^id(BOOL effectiveUpdates) {
        return %orig(effectiveUpdates);
    }, afterUpdates);
}

%end
%end

%group DKGlassAweSnapshotExtraHooks
%hook AWENormalModeTabBar

- (id)awe_snapshotImage {
    UIImage *img = DKGlassRenderTransitionImageIfActive(self);
    if (img) return img;
    return DKGlassCaptureWithSnapshotFallback(self, ^id(__unused BOOL effectiveUpdates) {
        return %orig;
    }, YES);
}

- (id)awe_snapshotImageOptimize:(BOOL)optimize {
    UIImage *img = DKGlassRenderTransitionImageIfActive(self);
    if (img) return img;
    return DKGlassCaptureWithSnapshotFallback(self, ^id(__unused BOOL effectiveUpdates) {
        return %orig(optimize);
    }, YES);
}

%end
%end

%group DKGlassFakeTabBarSnapshotHooks
%hook AWEFakeTabBar

- (void)layoutSubviews {
    %orig;
    if (DKGlassTabBarActive() && !gNativeCoverActive) {
        DKGlassSuppressFakeTabBarViews(self);
    }
}

- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (DKGlassTabBarActive() && !gNativeCoverActive) {
        DKGlassSuppressFakeTabBarViews(self);
    }
}

- (void)setBackgroundColor:(UIColor *)backgroundColor {
    if (DKGlassTabBarActive() && !gNativeCoverActive && backgroundColor && CGColorGetAlpha(backgroundColor.CGColor) > 0.001) {
        %orig(UIColor.clearColor);
        return;
    }
    %orig;
}

- (void)setHidden:(BOOL)hidden {
    %orig;
    if (!hidden && DKGlassTabBarActive() && !gNativeCoverActive) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            DKGlassSuppressFakeTabBarViews(self);
        }];
        [CATransaction commit];
    }
}

- (void)setAlpha:(CGFloat)alpha {
    %orig;
    if (alpha > 0.01 && DKGlassTabBarActive() && !gNativeCoverActive) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            DKGlassSuppressFakeTabBarViews(self);
        }];
        [CATransaction commit];
    }
}

- (UIView *)snapshotViewAfterScreenUpdates:(BOOL)afterUpdates {
    AWENormalModeTabBar *target = DKGlassTargetBarForFakeTabBar(self);
    if (target) {
        UIView *liveReplica = DKGlassMakeLiveTransitionReplicaIfActive(target);
        if (liveReplica) return liveReplica;
    }
    return %orig;
}

- (UIView *)resizableSnapshotViewFromRect:(CGRect)rect afterScreenUpdates:(BOOL)afterUpdates withCapInsets:(UIEdgeInsets)capInsets {
    AWENormalModeTabBar *target = DKGlassTargetBarForFakeTabBar(self);
    if (target) {
        UIView *cropped = DKGlassMakeResizableTransitionSnapshot(target, rect);
        if (cropped) return cropped;
    }
    return %orig;
}

- (BOOL)drawViewHierarchyInRect:(CGRect)rect afterScreenUpdates:(BOOL)afterUpdates {
    AWENormalModeTabBar *target = DKGlassTargetBarForFakeTabBar(self);
    if (target) {
        UIImage *img = DKGlassRenderTransitionImageIfActive(target);
        if (img) {
            [img drawInRect:rect];
            return YES;
        }
    }
    return %orig;
}

- (id)awe_snapshotImageView {
    AWENormalModeTabBar *target = DKGlassTargetBarForFakeTabBar(self);
    if (target) {
        UIView *liveReplica = DKGlassMakeLiveTransitionReplicaIfActive(target);
        if (liveReplica) return liveReplica;
    }
    return %orig;
}

%end
%end

%group DKGlassFakeTabBarSnapshotViewExtraHooks
%hook AWEFakeTabBar

- (id)awe_snapshotImageViewAfterScreenUpdates:(BOOL)afterUpdates {
    AWENormalModeTabBar *target = DKGlassTargetBarForFakeTabBar(self);
    if (target) {
        UIView *liveReplica = DKGlassMakeLiveTransitionReplicaIfActive(target);
        if (liveReplica) return liveReplica;
    }
    return %orig;
}

%end
%end

%group DKGlassFakeTabBarSnapshotImageHooks
%hook AWEFakeTabBar

- (id)awe_snapshotImageAfterScreenUpdates:(BOOL)afterUpdates {
    AWENormalModeTabBar *target = DKGlassTargetBarForFakeTabBar(self);
    if (target) {
        UIImage *img = DKGlassRenderTransitionImageIfActive(target);
        if (img) return img;
    }
    return %orig;
}

- (id)awe_snapshotImage {
    AWENormalModeTabBar *target = DKGlassTargetBarForFakeTabBar(self);
    if (target) {
        UIImage *img = DKGlassRenderTransitionImageIfActive(target);
        if (img) return img;
    }
    return %orig;
}

%end
%end

%group DKGlassFakeTabBarSnapshotOptimizeHooks
%hook AWEFakeTabBar

- (id)awe_snapshotImageOptimize:(BOOL)optimize {
    AWENormalModeTabBar *target = DKGlassTargetBarForFakeTabBar(self);
    if (target) {
        UIImage *img = DKGlassRenderTransitionImageIfActive(target);
        if (img) return img;
    }
    return %orig;
}

%end
%end

#pragma mark - 设置项注册

%ctor {
    DKSettingsRegister(DKKeyGlassTabBar, ^AWESettingItemModel *{
        // 选定后立刻生效，不必等抖音下一次布局。
        AWESettingItemModel *item = DKMakeGlassChoiceWithMatte(
            DKKeyGlassTabBar, DKKeyGlassTabBarClear, DKKeyGlassTabBarMatte, DKKeyGlassTabBarPinkMist, @"悬浮底栏外观", ^{
                // 玻璃接管与否决定抖音底栏背景归谁管，背景让位与底栏页面沉浸跟着重判。
                DKTabBarBackdropSetNeedsUpdate();
                DKTabBarPageImmersionSetNeedsUpdate();
                DKDoubleColumnImmersionSetNeedsUpdate();
                if (!DKGlassTabBarActive() && !DKVideoFullscreenOn()) DKFeedCardRestore();
                DKPlaybackOverlayRefresh();
                DKProgressUnderlineRefresh();
                DKPlaybackCleanRefresh();
                DKTopBarMotionRefresh();
                AWENormalModeTabBar *bar = gDouyinBar;
                if (@available(iOS 26.0, *)) {
                    if (!bar) return;
                    // 材质变了但深浅色没变，DKGlassApplyStyle 会因档位相同而空转；
                    // 复位它，让拍摄圆键与底板效果都跟着重建。
                    gGlassStyle = UIUserInterfaceStyleUnspecified;
                    gGlassMaterialStyle = UIUserInterfaceStyleUnspecified;
                    DKGlassUpdate(bar);
                }
            });
        return DKSettingsWithInfo(item,
            @"悬浮底栏以及短视频/短剧界面的全屏观看、弹幕、清屏与倍速提示共用此材质。"
            @"模糊玻璃使用系统 Regular；清透玻璃显示更多背后细节；"
            @"「柔性粉雾」为视频同款纯净哑光雾白底色（#F5F2F6，非液态玻璃/非模糊玻璃，自动切换深色图标文字）；"
            @"「粉雾玻璃」为带视频同款樱粉微光与珍珠粉雾色系的透明液态玻璃，保留真实折射通透感。");
    });

    DKSettingsRegister(DKKeyGlassTabBarSelectedInk, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyGlassTabBarSelectedInk, @"底栏选中图标与文字",
            @[@"随页面", @"红色图标", @"红色文字", @"红色图标与文字"]);
        DKSettingsOnChange(item, ^{ DKGlassTabBarRefresh(); });
        return DKSettingsWithInfo(item, @"仅当前选中的栏目使用红色。未选中栏目继续随页面配色。");
    });

    DKSettingsRegister(DKKeyGlassTabBarSelectedStyle, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyGlassTabBarSelectedStyle, @"底栏选中色",
                                                 @[ @"默认", @"柔粉微光" ]);
        DKSettingsOnChange(item, ^{
            DKGlassTabBarRefresh();
        });
        return DKSettingsWithInfo(item,
            @"切换 Dock 栏选中项高亮颜色：「柔粉微光」完全还原视频同款左上角樱粉微光渐隐至珍珠雾灰胶囊及淡光边；"
            @"模糊玻璃、清透玻璃、柔性粉雾与粉雾玻璃下均生效，并完整保留滑动切换与弹性交互。需开启悬浮底栏外观。");
    });

    DKSettingsRegister(DKKeyGlassTabBarCollapseHideDot, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyGlassTabBarCollapseHideDot, @"收缩后不显示未读红点",
            @"开启后，底栏缩小时隐藏未读角标（原生悬浮玻璃底栏与 Instagram 五栏底栏的 tiktok / Siriai 收缩均生效）。底栏展开后恢复显示。");
        return DKSettingsOnChange(item, ^{
            DKGlassSyncBadges();
            DKInstagramDockRefresh();
        });
    });

    if (DKGlassOSAvailable()) {
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification
                                                       object:nil queue:NSOperationQueue.mainQueue
                                                   usingBlock:^(__unused NSNotification *notification) {
            if (!DKTabBarCollapseUsesFeedMotion(gHostSide) || !gBar) return;
            DKGlassPauseFeedDisplayLink();
            if (!gFeedFollowing && !gNativeCoverActive) {
                DKDockMotionReset(&gDockMotion, gHostSide == DKTabBarCollapseSideSiriai, gFeedCompact ? 1.0 : 0.0);
                gFeedProgress = gFeedCompact ? 1.0 : 0.0;
                gFeedOvertravel = 0.0;
            }
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIAccessibilityReduceMotionStatusDidChangeNotification
                                                       object:nil queue:NSOperationQueue.mainQueue
                                                   usingBlock:^(__unused NSNotification *notification) {
            if (UIAccessibilityIsReduceMotionEnabled()) {
                DKGlassStopSiriaiBreath();
                DKGlassClearTikTokOptics();
                DKDockMotionReset(&gDockMotion, gHostSide == DKTabBarCollapseSideSiriai, gFeedProgress);
                DKGlassApplyFeedMotion(gFeedProgress);
            } else if (!gFeedFollowing) {
                DKGlassTabBarReconcileFeedIdle(NO);
            }
        }];
        %init(DKGlassTabBarHooks);
        Class lensClass = NSClassFromString(@"_UILiquidLensView");
        if (lensClass && [lensClass isSubclassOfClass:UIView.class]) {
            %init(DKGlassDockLensHooks, DKGlassDockLens = lensClass);
        }
        if (NSClassFromString(@"_UITabSelectionView")) {
            %init(DKGlassSelectionLayerHooks);
        }
        Class barClass = NSClassFromString(@"AWENormalModeTabBar");
        if (barClass
            && class_getInstanceMethod(barClass, @selector(setupWithLightMode:businessID:))
            && class_getInstanceMethod(barClass, @selector(tabBarBlurView:didSetBackgroundColor:))) {
            %init(DKGlassLightModeSetupHooks);
        }
        if (barClass
            && class_getInstanceMethod(barClass, @selector(updateBackgroundImagesByHambLightModeWithProgress:))
            && class_getInstanceMethod(barClass, @selector(showBackgroundImagesByHambWithProgress:needReloadRenderer:))) {
            %init(DKGlassHambSkinProgressHooks);
        }
        if (barClass
            && class_getInstanceMethod(barClass, @selector(switchToLightModeWithProgress:businessID:))) {
            %init(DKGlassLightModeTransitionHooks);
        }
        if (barClass
            && class_getInstanceMethod(barClass, @selector(updateCompactModeViewToLightModeWithProgress:))
            && class_getInstanceMethod(barClass, @selector(setBackgroundImagesHidden:))) {
            %init(DKGlassCompactLightProgressHooks);
        }
        if (barClass
            && [barClass instancesRespondToSelector:@selector(awe_snapshotImageView)]
            && [barClass instancesRespondToSelector:@selector(awe_snapshotImageViewAfterScreenUpdates:)]
            && [barClass instancesRespondToSelector:@selector(awe_snapshotImageAfterScreenUpdates:)]) {
            %init(DKGlassAweSnapshotHooks);
        }
        if (barClass
            && [barClass instancesRespondToSelector:@selector(awe_snapshotImage)]
            && [barClass instancesRespondToSelector:@selector(awe_snapshotImageOptimize:)]) {
            %init(DKGlassAweSnapshotExtraHooks);
        }
        Class fakeBarClass = NSClassFromString(@"AWEFakeTabBar");
        if (fakeBarClass && [fakeBarClass instancesRespondToSelector:@selector(awe_snapshotImageView)]) {
            %init(DKGlassFakeTabBarSnapshotHooks);
            if ([fakeBarClass instancesRespondToSelector:@selector(awe_snapshotImageViewAfterScreenUpdates:)]) {
                %init(DKGlassFakeTabBarSnapshotViewExtraHooks);
            }
            if ([fakeBarClass instancesRespondToSelector:@selector(awe_snapshotImageAfterScreenUpdates:)]
                && [fakeBarClass instancesRespondToSelector:@selector(awe_snapshotImage)]) {
                %init(DKGlassFakeTabBarSnapshotImageHooks);
            }
            if ([fakeBarClass instancesRespondToSelector:@selector(awe_snapshotImageOptimize:)]) {
                %init(DKGlassFakeTabBarSnapshotOptimizeHooks);
            }
        }
        if (class_getInstanceMethod(barClass, NSSelectorFromString(@"isDisplayingCustomCoverView"))
            && class_getInstanceMethod(barClass, NSSelectorFromString(@"updateCustomCoverViewWithModel:"))
            && class_getInstanceMethod(barClass, NSSelectorFromString(@"p_showCustomCoverView:"))
            && class_getInstanceMethod(barClass, NSSelectorFromString(@"p_hideCustomCoverView"))
            && class_getInstanceMethod(barClass, NSSelectorFromString(@"setCustomCoverView:"))) {
            %init(DKGlassNativeCoverHooks);
        }
    }
}
