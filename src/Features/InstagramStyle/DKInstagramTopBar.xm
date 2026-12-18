//
//  DKInstagramTopBar.xm
//  DYKiller / Dye
//
//  Instagram Reels 风格顶部导航与方向识别显隐控制器：
//   - 严格 LTR 居中「Reels · 好友」真实切换导航 + 左上角「+」真实发布入口；
//   - 左侧「+」完全不影响中间导航以屏幕中心居中；
//   - 同时挂载于首页（AWEFeedTopBarContainer）与好友流（AFDContainerViewController），切换真实同步；
//   - 基于内容滚动偏移 + 手指速度 + 顶部边界强制显示 + 防抖防闪烁状态机的 120Hz 弹簧上滑收起/下滑滑入动画，
//     并兼容左右横拉 / 左右微横拉唤醒。
//

#import "DKInstagramStyle.h"
#import "DKCommentHeaderClean.h"
#import "DKInstagramHDR.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKDockMotion.h"
#import "DKDoubleColumnFeed.h"
#import "DKFeedHorizontalWake.h"
#import "DKGlassTabBar.h"
#import "DKInteractionAppearance.h"
#import "DKInteractionIcons.h"
#import "DKKeys.h"
#import "DKPlaybackClean.h"
#import "DKProgressOffset.h"
#import "DKVideoSwitchSpeed.h"
#import "DKFriendClean.h"
#import "DKProfileSwipeWorks.h"
#import "DKRefreshRateCoordinator.h"
#import "DKSmartCleanChrome.h"
#import "DKTabBarRemoval.h"
#import "DKTopBarAlpha.h"
#import "DKTopBarEntrance.h"
#import "DKTopBarGlass.h"
#import "DKTopBarMotionController.h"
#import "DKUtils.h"
#import "DKVideoFeedTable.h"
#import "DKVideoFullscreen.h"
#import "DKViewAdjust.h"
#import "DouyinHeaders.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/runtime.h>
#include <string.h>

static NSString *const kDKInsTopAlphaOwner = @"ins.topbar";
static NSString *const kDKInsTopFadeOwner  = @"ins.topbar.native";
static NSString *const kDKInsTopPauseOwner = @"ins.topbar.pauseonly";

static const CGFloat kDKInsTopPlusButtonSize = 44.0;
static const CGFloat kDKInsTopPlusCenterX = 28.0;
static const CGFloat kDKInsTopNavGap = 18.0;

static char kDKInsTopNavOverlayKey;
static char kDKInsTopSyncingKey;
static char kDKInsFriendNavOverlayKey;
static char kDKInsTopBarSwipePanKey;
static char kDKInsTopBarSwipeHandlerKey;

@interface AWEFeedSlidingScrollView : UIScrollView
- (BOOL)slidingScrollViewShouldScrollWithPan:(id)pan reason:(void *)reason;
- (BOOL)p_gestureRecognizerShouldBegin:(id)gr reason:(void *)reason;
@end

@interface AWEFeedContainerViewController (DKInsTopBarSwipeRestrict)
- (BOOL)awe_slidingScrollViewShouldScrollWithPan:(id)pan reason:(void *)reason;
- (BOOL)p_canLeftSlideToUserWithPan:(id)pan reason:(void *)reason;
- (BOOL)transition_enableCustomSlideDirection:(unsigned long long)dir gestureRecognizer:(id)gr;
- (id)transition_destinatedViewControllerForSlideDirection:(unsigned long long)dir gestureRecognizer:(id)gr reason:(void *)reason;
- (id)transition_destinatedViewControllerForSlideDirection:(unsigned long long)dir gestureRecognizer:(id)gr;
@end

@interface AWEHPXTabChannelViewController : UIViewController
@end

@interface AWEFeedRootViewController : UIViewController
@end

static NSHashTable<AWEFeedTopBarContainer *> *gInsContainers;
static NSHashTable<UIViewController *> *gInsFriendContainers;
static __weak UIView *gInsActiveHost = nil;
static __weak UIScrollView *gInsTrackedScrollView = nil;
static __weak UIPanGestureRecognizer *gInsTrackedPan = nil;
static BOOL gInsRefreshDragging = NO;

// 顶栏 120Hz 显隐弹簧与翻页识别状态（微上拉/微下提不误显，仅回翻上一视频或左右横拉/微横拉显示）
static DKInsScrollNavState gInsScrollState = { 0, 0, 0, 0, 0.0, 0.0, -10.0 };
static DKInsFeedPagingNavState gInsPagingNavState = { 0, 0, 0.0, 0.0, 0.0 };
static DKInsTopNavTab gInsSelectedTopTab = DKInsTopNavTabReels;
static BOOL gInsTopHidden = NO;
static BOOL gInsTopFollowing = NO;
static double gInsHideProgress = 0.0;
static double gInsHideTarget = 0.0;
static double gInsHideVelocity = 0.0;
static double gInsSpringOmega = 15.0;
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

BOOL DKInstagramTopBarFreeLeftSwipeEnabled(void) {
    return !DKInstagramTopBarLayoutActive() || DKPrefBool(DKKeyInsTopBarFreeLeftSwipe);
}

static BOOL DKInsTopBarSwipeRestrictedActive(void) {
    return DKInstagramTopBarLayoutActive() && !DKInstagramHomeFeedIsVisible();
}

BOOL DKInstagramTopBarShouldBlockSideBarSwipe(void) {
    if (!DKInsTopBarSwipeRestrictedActive()) return NO;
    if (DKInsCurrentActiveTopNavTab() == DKInsTopNavTabFriends) return YES;
    return DKInsCurrentActiveBottomTab() == DKInsBottomTabReels && DKInsFeedIsOnReelsChannel();
}

BOOL DKInstagramMovesPublishToTopLeft(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsTopLeftPublish);
}

BOOL DKInstagramHidesTopSearch(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsHideTopSearch);
}

BOOL DKInstagramTopBarAutoHideActive(void) {
    if (DKTopBarHideUntilPausedEnabled()) return NO;
    if (!DKInstagramStyleEnabled() || DKPrefBool(DKKeyInsTopBarAutoHide)) return NO;
    // 若用户单独关掉 Instagram 顶栏布局而启用了原液态玻璃顶栏动态收缩，避免两套 CADisplayLink 争抢同一段 segmentControl。
    if (!DKInstagramTopBarLayoutActive() && DKTopBarGlassEnabled() && DKTopBarMotionIsActive()) return NO;
    return YES;
}

BOOL DKInstagramVideoFullscreenActive(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsVideoFullscreen);
}

BOOL DKInstagramBottomBlurMaskActive(void) {
    return DKInstagramStyleEnabled() && DKPrefBool(DKKeyInsBottomBlurMask);
}

DKInsDockBackdropMode DKInstagramDockBackdropMode(void) {
    if (!DKInstagramStyleEnabled()) return DKInsDockBackdropDefault;
    if ([NSUserDefaults.standardUserDefaults objectForKey:DKKeyInsDockNoBackdrop] == nil) {
        return DKInsDockBackdropFollowSystem;
    }
    NSInteger mode = DKPrefInteger(DKKeyInsDockNoBackdrop);
    if (mode == DKInsDockBackdropAlwaysClear) return DKInsDockBackdropAlwaysClear;
    if (mode == DKInsDockBackdropFollowSystem) return DKInsDockBackdropFollowSystem;
    return DKInsDockBackdropDefault;
}

BOOL DKInstagramDockNoBackdropActive(void) {
    return DKInstagramDockBackdropMode() == DKInsDockBackdropAlwaysClear;
}

BOOL DKInstagramShowsCommentGrabber(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsCommentGrabber);
}

BOOL DKInstagramRightIconsActive(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsRightIcons);
}

BOOL DKInstagramShowsRightLike(void) {
    return DKInstagramRightIconsActive() && !DKPrefBool(DKKeyInsBtnLike);
}

BOOL DKInstagramShowsRightComment(void) {
    return DKInstagramRightIconsActive() && !DKPrefBool(DKKeyInsBtnComment);
}

BOOL DKInstagramShowsRightRepost(void) {
    return DKInstagramRightIconsActive() && !DKPrefBool(DKKeyInsBtnRepost);
}

BOOL DKInstagramShowsRightShare(void) {
    return DKInstagramRightIconsActive() && !DKPrefBool(DKKeyInsBtnShare);
}

BOOL DKInstagramShowsRightFavorite(void) {
    return DKInstagramRightIconsActive() && !DKPrefBool(DKKeyInsBtnFavorite);
}

BOOL DKInstagramShowsRightMore(void) {
    return DKInstagramRightIconsActive() && !DKPrefBool(DKKeyInsBtnMore);
}

BOOL DKInstagramCleansRightAvatarMusic(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsRightCleanAvatarMusic);
}

BOOL DKInstagramAuthorOverlayActive(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsAuthorOverlay);
}

BOOL DKInstagramShowsAuthorAvatar(void) {
    return DKInstagramAuthorOverlayActive() && !DKPrefBool(DKKeyInsShowAuthorAvatar);
}

BOOL DKInstagramShowsFollowButton(void) {
    return DKInstagramAuthorOverlayActive() && !DKPrefBool(DKKeyInsShowFollowButton);
}

BOOL DKInstagramShowsRelatedBar(void) {
    return !DKInstagramStyleEnabled() || DKPrefBool(DKKeyInsShowRelatedBar);
}

BOOL DKInstagramBottomDockActive(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsBottomDock);
}

BOOL DKInstagramShowsDockTab(DKInsBottomTab tab) {
    if (!DKInstagramBottomDockActive()) return NO;
    switch (tab) {
        case DKInsBottomTabHome:    return !DKPrefBool(DKKeyInsDockHome);
        case DKInsBottomTabReels:   return !DKPrefBool(DKKeyInsDockReels);
        case DKInsBottomTabDirect:  return !DKPrefBool(DKKeyInsDockDirect);
        case DKInsBottomTabSearch:  return !DKPrefBool(DKKeyInsDockSearch);
        case DKInsBottomTabProfile: return !DKPrefBool(DKKeyInsDockProfile);
    }
    return NO;
}

NSUInteger DKInstagramDockVisibleTabMask(void) {
    if (!DKInstagramBottomDockActive()) return 0;
    NSUInteger mask = 0;
    if (!DKPrefBool(DKKeyInsDockHome))    mask |= (1U << DKInsBottomTabHome);
    if (!DKPrefBool(DKKeyInsDockReels))   mask |= (1U << DKInsBottomTabReels);
    if (!DKPrefBool(DKKeyInsDockDirect))  mask |= (1U << DKInsBottomTabDirect);
    if (!DKPrefBool(DKKeyInsDockSearch))  mask |= (1U << DKInsBottomTabSearch);
    if (!DKPrefBool(DKKeyInsDockProfile)) mask |= (1U << DKInsBottomTabProfile);
    return mask;
}

DKInsHomeTabTarget DKInstagramHomeTabTarget(void) {
    if (!DKInstagramStyleEnabled()) return DKInsHomeTabTargetDefault;
    NSInteger raw = DKPrefInteger(DKKeyInsHomeTabTarget);
    if (raw >= DKInsHomeTabTargetNearby && raw <= DKInsHomeTabTargetLive) {
        return (DKInsHomeTabTarget)raw;
    }
    return DKInsHomeTabTargetDefault;
}

BOOL DKInstagramHomeFeedActive(void) {
    if (DKInstagramHomeTabTarget() != DKInsHomeTabTargetDefault) return NO;
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsHomeFeed);
}

BOOL DKInstagramMessagesUIActive(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsMessagesUI);
}

BOOL DKInstagramProfileUIActive(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsProfileUI);
}

BOOL DKInstagramLikeAnimationActive(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsLikeAnimation);
}

BOOL DKInstagramPlayerControlsActive(void) {
    return DKInstagramStyleEnabled() && !DKPrefBool(DKKeyInsPlayerControls);
}

BOOL DKPlayerMuteButtonEnabled(void) {
    return !DKPrefBool(DKKeyPlayerMuteButtonEnabled);
}

BOOL DKPlayerMuteRememberEnabled(void) {
    return DKPrefBool(DKKeyPlayerMuteRemember);
}

BOOL DKLeftSwipeProfileDefaultWorksEnabled(void) {
    return DKPrefBool(DKKeyLeftSwipeProfileDefaultWorks);
}

#pragma mark - 左上角「+」按钮 & 屏幕居中 LTR「Reels · 好友」顶栏视图

@interface DKInsTopPlusButton : UIButton
@property (nonatomic, assign) BOOL lightTheme;
@property (nonatomic, assign) CGFloat hdrExposure;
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
        _plusLayer.lineWidth = 2.1;
        _plusLayer.lineCap = kCALineCapRound;
        _plusLayer.lineJoin = kCALineJoinRound;
        _plusLayer.shadowColor = UIColor.blackColor.CGColor;
        _plusLayer.shadowOffset = CGSizeMake(0.0, 1.0);
        _plusLayer.shadowRadius = 2.6;
        [self.layer addSublayer:_plusLayer];

        [self addTarget:self action:@selector(handleTouchDown)
       forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [self addTarget:self action:@selector(handleTouchCancel)
       forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        [self addTarget:self action:@selector(handleTouchUpInside)
       forControlEvents:UIControlEventTouchUpInside];

        _hdrExposure = 1.48;
        [self updateAppearance];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    CGFloat cx = CGRectGetMidX(b);
    CGFloat cy = CGRectGetMidY(b);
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

- (void)setHdrExposure:(CGFloat)hdrExposure {
    CGFloat clamped = isfinite(hdrExposure) ? fmax(1.0, fmin(2.0, hdrExposure)) : 1.0;
    if (fabs(_hdrExposure - clamped) < 0.02) return;
    _hdrExposure = clamped;
    [self updateAppearance];
}

- (void)updateAppearance {
    BOOL hdrOn = (!_lightTheme && _hdrExposure > 1.02);
    UIColor *ink = _lightTheme
        ? [UIColor colorWithRed:22.0 / 255.0 green:24.0 / 255.0 blue:35.0 / 255.0 alpha:1.0]
        : DKInsHDRWhiteColor(1.0, _hdrExposure);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKInsSetLayerHDR(self.layer, hdrOn);
    DKInsSetLayerHDR(_plusLayer, hdrOn);
    _plusLayer.strokeColor = ink.CGColor;
    _plusLayer.shadowOpacity = _lightTheme ? 0.0f : 0.40f;
    [CATransaction commit];
}

- (void)setPressedVisual:(BOOL)pressed {
    CGFloat scale = pressed ? 0.84 : 1.0;
    float opacity = pressed ? 0.72f : 1.0f;
    if (UIAccessibilityIsReduceMotionEnabled()) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [_plusLayer removeAnimationForKey:@"dk.insPlusScale"];
        [_plusLayer removeAnimationForKey:@"dk.insPlusOpacity"];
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
    DKRefreshRateConfigureAnimation(scaleAnim, nil);

    CABasicAnimation *opAnim = [CABasicAnimation animationWithKeyPath:@"opacity"];
    opAnim.fromValue = @(_plusLayer.presentationLayer ? _plusLayer.presentationLayer.opacity : _plusLayer.opacity);
    opAnim.toValue = @(opacity);
    opAnim.duration = pressed ? 0.08 : 0.18;
    DKRefreshRateConfigureAnimation(opAnim, nil);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _plusLayer.transform = targetT;
    _plusLayer.opacity = opacity;
    [CATransaction commit];

    [_plusLayer addAnimation:scaleAnim forKey:@"dk.insPlusScale"];
    [_plusLayer addAnimation:opAnim forKey:@"dk.insPlusOpacity"];
}

- (void)handleTouchDown { [self setPressedVisual:YES]; }
- (void)handleTouchCancel { [self setPressedVisual:NO]; }

- (void)handleTouchUpInside {
    [self setPressedVisual:NO];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    DKInsRouteTriggerPublish();
}

@end

@interface DKInsTopNotifyButton : UIButton
@property (nonatomic, assign) BOOL lightTheme;
@property (nonatomic, assign) BOOL hasUnread;
@end

@implementation DKInsTopNotifyButton {
    CAShapeLayer *_heartLayer;
    CALayer *_unreadDot;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.accessibilityLabel = @"通知";

        _heartLayer = [CAShapeLayer layer];
        _heartLayer.fillColor = UIColor.clearColor.CGColor;
        _heartLayer.lineWidth = 2.0;
        _heartLayer.lineCap = kCALineCapRound;
        _heartLayer.lineJoin = kCALineJoinRound;
        [self.layer addSublayer:_heartLayer];

        _unreadDot = [CALayer layer];
        _unreadDot.backgroundColor = [UIColor colorWithRed:1.0 green:(48.0 / 255.0) blue:(64.0 / 255.0) alpha:1.0].CGColor;
        _unreadDot.cornerRadius = 3.5;
        _unreadDot.hidden = YES;
        _unreadDot.actions = @{
            @"position": NSNull.null,
            @"bounds": NSNull.null,
            @"hidden": NSNull.null,
            @"opacity": NSNull.null,
        };
        [self.layer addSublayer:_unreadDot];

        [self updateThemeColors];
        [self addTarget:self action:@selector(handleDown)
      forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [self addTarget:self action:@selector(handleUp)
      forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        [self addTarget:self action:@selector(handleTap) forControlEvents:UIControlEventTouchUpInside];
    }
    return self;
}

- (void)setLightTheme:(BOOL)lightTheme {
    if (_lightTheme == lightTheme) return;
    _lightTheme = lightTheme;
    [self updateThemeColors];
}

- (void)setHasUnread:(BOOL)hasUnread {
    _hasUnread = hasUnread;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _unreadDot.hidden = !hasUnread;
    [CATransaction commit];
}

- (void)updateThemeColors {
    UIColor *ink = _lightTheme
        ? [UIColor colorWithRed:22.0 / 255.0 green:24.0 / 255.0 blue:35.0 / 255.0 alpha:1.0]
        : UIColor.whiteColor;
    _heartLayer.strokeColor = ink.CGColor;
    _heartLayer.shadowColor = UIColor.blackColor.CGColor;
    _heartLayer.shadowOpacity = _lightTheme ? 0.0f : 0.32f;
    _heartLayer.shadowOffset = CGSizeMake(0.0, 1.0);
    _heartLayer.shadowRadius = 2.2;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    CGFloat cx = w * 0.5;
    CGFloat cy = h * 0.5;
    // Instagram 风格通知心形线框（22x20pt）
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(cx, cy + 8.5)];
    [p addCurveToPoint:CGPointMake(cx - 9.8, cy - 1.5)
         controlPoint1:CGPointMake(cx - 5.5, cy + 4.4)
         controlPoint2:CGPointMake(cx - 9.8, cy + 1.8)];
    [p addCurveToPoint:CGPointMake(cx - 4.8, cy - 7.8)
         controlPoint1:CGPointMake(cx - 9.8, cy - 5.4)
         controlPoint2:CGPointMake(cx - 7.7, cy - 7.8)];
    [p addCurveToPoint:CGPointMake(cx, cy - 4.2)
         controlPoint1:CGPointMake(cx - 2.4, cy - 7.8)
         controlPoint2:CGPointMake(cx - 0.8, cy - 6.2)];
    [p addCurveToPoint:CGPointMake(cx + 4.8, cy - 7.8)
         controlPoint1:CGPointMake(cx + 0.8, cy - 6.2)
         controlPoint2:CGPointMake(cx + 2.4, cy - 7.8)];
    [p addCurveToPoint:CGPointMake(cx + 9.8, cy - 1.5)
         controlPoint1:CGPointMake(cx + 7.7, cy - 7.8)
         controlPoint2:CGPointMake(cx + 9.8, cy - 5.4)];
    [p addCurveToPoint:CGPointMake(cx, cy + 8.5)
         controlPoint1:CGPointMake(cx + 9.8, cy + 1.8)
         controlPoint2:CGPointMake(cx + 5.5, cy + 4.4)];
    [p closePath];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _heartLayer.frame = self.bounds;
    _heartLayer.path = p.CGPath;
    _unreadDot.frame = CGRectMake(cx + 6.5, cy - 9.5, 7.0, 7.0);
    [CATransaction commit];
}

- (void)handleDown {
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    [UIView animateWithDuration:0.10 delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                     animations:^{ self.transform = CGAffineTransformMakeScale(0.92, 0.92); } completion:nil];
}

- (void)handleUp {
    [UIView animateWithDuration:0.22 delay:0.0 usingSpringWithDamping:0.90 initialSpringVelocity:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ self.transform = CGAffineTransformIdentity; } completion:nil];
}

- (void)handleTap {
    [self handleUp];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    DKInsRouteToNotifications();
}

@end

@interface DKInsTopNavBarView : UIView
@property (nonatomic, strong, readonly) DKInsTopPlusButton *plusButton;
@property (nonatomic, strong, readonly) DKInsTopNotifyButton *notifyButton;
@property (nonatomic, strong, readonly) UIButton *reelsButton;
@property (nonatomic, strong, readonly) UIButton *friendsButton;
@property (nonatomic, strong, readonly) UIButton *homeDropdownButton;
@property (nonatomic, copy) NSString *homeTitle; // 非空时居中展示 Instagram Home 标题+下拉入口，为空时展示「Reels · 好友」
@property (nonatomic, assign) DKInsTopNavTab selectedTab;
@property (nonatomic, assign) BOOL lightTheme;
@property (nonatomic, assign) CGFloat hdrExposure;
@property (nonatomic, assign) BOOL showPlus;
@property (nonatomic, assign) BOOL showTabs;
@property (nonatomic, assign) BOOL showNotify;
@property (nonatomic, assign) BOOL hasUnreadNotify;
@property (nonatomic, assign) CGFloat refreshRetreatProgress;
- (void)setRefreshRetreatProgress:(CGFloat)progress animated:(BOOL)animated;
- (NSArray<UIButton *> *)orderedVisibleTabButtons;
@end

@implementation DKInsTopNavBarView {
    CAShapeLayer *_homeChevronLayer;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        // 强制 LTR 排列，严格不受系统语言或 RTL 布局影响
        self.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;

        _plusButton = [[DKInsTopPlusButton alloc] initWithFrame:CGRectMake(0.0, 0.0,
                                                                           kDKInsTopPlusButtonSize,
                                                                           kDKInsTopPlusButtonSize)];
        [self addSubview:_plusButton];

        _notifyButton = [[DKInsTopNotifyButton alloc] initWithFrame:CGRectMake(0.0, 0.0,
                                                                               kDKInsTopPlusButtonSize,
                                                                               kDKInsTopPlusButtonSize)];
        _notifyButton.hidden = YES;
        [self addSubview:_notifyButton];

        _reelsButton = [self makeTabButtonWithTitle:@"Reels" tag:DKInsTopNavTabReels];
        _friendsButton = [self makeTabButtonWithTitle:@"好友" tag:DKInsTopNavTabFriends];
        [self addSubview:_reelsButton];
        [self addSubview:_friendsButton];

        // Instagram Home 中央标题 + 下拉频道切换入口（真实功能：展开实时探测到的原生频道菜单）
        _homeDropdownButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _homeDropdownButton.backgroundColor = UIColor.clearColor;
        _homeDropdownButton.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
        _homeDropdownButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
        _homeDropdownButton.titleEdgeInsets = UIEdgeInsetsMake(0.0, 0.0, 0.0, 14.0);
        _homeDropdownButton.hidden = YES;
        _homeDropdownButton.titleLabel.layer.shadowColor = UIColor.blackColor.CGColor;
        _homeDropdownButton.titleLabel.layer.shadowOffset = CGSizeMake(0.0, 1.0);
        _homeDropdownButton.titleLabel.layer.shadowRadius = 2.6;
        [_homeDropdownButton addTarget:self action:@selector(handleHomeDropdownTap)
                      forControlEvents:UIControlEventTouchUpInside];
        [_homeDropdownButton addTarget:self action:@selector(handleTabDown:)
                      forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [_homeDropdownButton addTarget:self action:@selector(handleTabUp:)
                      forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        [self addSubview:_homeDropdownButton];

        _homeChevronLayer = [CAShapeLayer layer];
        _homeChevronLayer.fillColor = UIColor.clearColor.CGColor;
        _homeChevronLayer.lineWidth = 1.9;
        _homeChevronLayer.lineCap = kCALineCapRound;
        _homeChevronLayer.lineJoin = kCALineJoinRound;
        [_homeDropdownButton.layer addSublayer:_homeChevronLayer];

        _selectedTab = DKInsTopNavTabReels;
        _hdrExposure = 1.48;
        _showPlus = YES;
        _showTabs = YES;
        [self updateTabTypography];
    }
    return self;
}

- (UIButton *)makeTabButtonWithTitle:(NSString *)title tag:(NSInteger)tag {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.tag = tag;
    btn.backgroundColor = UIColor.clearColor;
    btn.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
    [btn setTitle:title forState:UIControlStateNormal];
    btn.accessibilityLabel = title;
    btn.titleLabel.layer.shadowColor = UIColor.blackColor.CGColor;
    btn.titleLabel.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    btn.titleLabel.layer.shadowRadius = 2.6;
    [btn addTarget:self action:@selector(handleTabTap:) forControlEvents:UIControlEventTouchUpInside];
    [btn addTarget:self action:@selector(handleTabDown:)
  forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [btn addTarget:self action:@selector(handleTabUp:)
  forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    return btn;
}

- (void)setSelectedTab:(DKInsTopNavTab)selectedTab {
    if (_selectedTab == selectedTab) return;
    _selectedTab = selectedTab;
    [self updateTabTypography];
    [self setNeedsLayout];
}

- (void)setLightTheme:(BOOL)lightTheme {
    if (_lightTheme == lightTheme) return;
    _lightTheme = lightTheme;
    _plusButton.lightTheme = lightTheme;
    _notifyButton.lightTheme = lightTheme;
    [self updateTabTypography];
}

- (void)setHdrExposure:(CGFloat)hdrExposure {
    CGFloat clamped = isfinite(hdrExposure) ? fmax(1.0, fmin(2.0, hdrExposure)) : 1.0;
    if (fabs(_hdrExposure - clamped) < 0.02) return;
    _hdrExposure = clamped;
    _plusButton.hdrExposure = clamped;
    [self updateTabTypography];
}

- (void)setShowPlus:(BOOL)showPlus {
    if (_showPlus == showPlus) return;
    _showPlus = showPlus;
    _plusButton.hidden = !showPlus;
}

- (void)setShowNotify:(BOOL)showNotify {
    if (_showNotify == showNotify) return;
    _showNotify = showNotify;
    [self syncModeVisibility];
}

- (void)setHasUnreadNotify:(BOOL)hasUnreadNotify {
    if (_hasUnreadNotify == hasUnreadNotify) return;
    _hasUnreadNotify = hasUnreadNotify;
    _notifyButton.hasUnread = hasUnreadNotify;
}

- (void)setHomeTitle:(NSString *)homeTitle {
    if (_homeTitle == homeTitle || [_homeTitle isEqualToString:homeTitle]) return;
    _homeTitle = [homeTitle copy];
    [_homeDropdownButton setTitle:_homeTitle forState:UIControlStateNormal];
    _homeDropdownButton.accessibilityLabel = _homeTitle.length ? [NSString stringWithFormat:@"%@ 切换频道", _homeTitle] : nil;
    [self syncModeVisibility];
    [self setNeedsLayout];
}

- (void)setShowTabs:(BOOL)showTabs {
    if (_showTabs == showTabs) return;
    _showTabs = showTabs;
    [self syncModeVisibility];
}

- (void)applyCenterTabsRefreshPose {
    CGFloat p = isfinite(_refreshRetreatProgress) ? fmax(0.0, fmin(1.0, _refreshRetreatProgress)) : 0.0;
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    // 在下拉提示「下拉刷新推荐频道」开始浮现前（p >= 0.42）让中央「Reels / 好友」完全消隐，零重叠；
    // 同时叠加轻量上浮 (-8.5pt)、微缩 (0.91) 与向心聚拢 (±3.5pt) 的连续跟手动画。
    CGFloat fadeNorm = fmin(1.0, p / 0.42);
    CGFloat tabAlpha = pow(1.0 - fadeNorm, 1.55);
    if (tabAlpha < 0.004) tabAlpha = 0.0;
    CGFloat t = p * p * (3.0 - 2.0 * p);
    CGFloat ty = reduceMotion ? 0.0 : (-8.5 * t);
    CGFloat scale = reduceMotion ? 1.0 : (1.0 - 0.09 * t);
    CGFloat converge = reduceMotion ? 0.0 : (3.5 * t);

    CGAffineTransform reelsXf = (p <= 0.001 || reduceMotion)
        ? CGAffineTransformIdentity
        : CGAffineTransformScale(CGAffineTransformMakeTranslation(converge, ty), scale, scale);
    CGAffineTransform friendsXf = (p <= 0.001 || reduceMotion)
        ? CGAffineTransformIdentity
        : CGAffineTransformScale(CGAffineTransformMakeTranslation(-converge, ty), scale, scale);
    CGAffineTransform homeXf = (p <= 0.001 || reduceMotion)
        ? CGAffineTransformIdentity
        : CGAffineTransformScale(CGAffineTransformMakeTranslation(0.0, ty), scale, scale);

    _reelsButton.alpha = tabAlpha;
    _friendsButton.alpha = tabAlpha;
    _homeDropdownButton.alpha = tabAlpha;
    _reelsButton.transform = reelsXf;
    _friendsButton.transform = friendsXf;
    _homeDropdownButton.transform = homeXf;
    BOOL tabsInteractive = (p < 0.10);
    _reelsButton.userInteractionEnabled = tabsInteractive;
    _friendsButton.userInteractionEnabled = tabsInteractive;
    _homeDropdownButton.userInteractionEnabled = tabsInteractive;
}

- (void)setRefreshRetreatProgress:(CGFloat)refreshRetreatProgress {
    [self setRefreshRetreatProgress:refreshRetreatProgress animated:NO];
}

- (void)setRefreshRetreatProgress:(CGFloat)progress animated:(BOOL)animated {
    CGFloat clamped = isfinite(progress) ? fmax(0.0, fmin(1.0, progress)) : 0.0;
    if (fabs(_refreshRetreatProgress - clamped) < 0.002 && !animated) return;
    _refreshRetreatProgress = clamped;
    void (^changes)(void) = ^{
        [self applyCenterTabsRefreshPose];
    };
    if (animated && self.window && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.36
                              delay:0.0
             usingSpringWithDamping:0.86
              initialSpringVelocity:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:changes
                         completion:nil];
    } else if (UIView.areAnimationsEnabled) {
        [UIView performWithoutAnimation:changes];
    } else {
        changes();
    }
}

- (void)syncModeVisibility {
    BOOL hasHomeTitle = (_showTabs && _homeTitle.length > 0);
    _homeDropdownButton.hidden = !hasHomeTitle;
    _notifyButton.hidden = !(_showNotify && hasHomeTitle);
    _reelsButton.hidden = (!_showTabs || hasHomeTitle);
    _friendsButton.hidden = (!_showTabs || hasHomeTitle);
}

- (void)updateTabTypography {
    UIFont *selectedFont = [UIFont systemFontOfSize:19.5 weight:UIFontWeightBold];
    UIFont *normalFont = [UIFont systemFontOfSize:19.5 weight:UIFontWeightSemibold];
    BOOL hdrOn = (!_lightTheme && _hdrExposure > 1.02);
    UIColor *activeColor = _lightTheme
        ? [UIColor colorWithRed:22.0 / 255.0 green:24.0 / 255.0 blue:35.0 / 255.0 alpha:1.0]
        : DKInsHDRWhiteColor(1.0, _hdrExposure);
    UIColor *mutedColor = _lightTheme
        ? [UIColor colorWithRed:22.0 / 255.0 green:24.0 / 255.0 blue:35.0 / 255.0 alpha:0.46]
        : DKInsHDRWhiteColor(0.58, fmax(1.0, _hdrExposure * 0.86));

    DKInsSetLayerHDR(self.layer, hdrOn);
    DKInsSetLayerHDR(_reelsButton.titleLabel.layer, hdrOn);
    DKInsSetLayerHDR(_friendsButton.titleLabel.layer, hdrOn);
    DKInsSetLayerHDR(_homeDropdownButton.titleLabel.layer, hdrOn);
    DKInsSetLayerHDR(_homeChevronLayer, hdrOn);

    BOOL reelsActive = (_selectedTab == DKInsTopNavTabReels);
    _reelsButton.titleLabel.font = reelsActive ? selectedFont : normalFont;
    [_reelsButton setTitleColor:(reelsActive ? activeColor : mutedColor) forState:UIControlStateNormal];
    _reelsButton.titleLabel.layer.shadowOpacity = _lightTheme ? 0.0f : (reelsActive ? 0.38f : 0.24f);

    _friendsButton.titleLabel.font = reelsActive ? normalFont : selectedFont;
    [_friendsButton setTitleColor:(reelsActive ? mutedColor : activeColor) forState:UIControlStateNormal];
    _friendsButton.titleLabel.layer.shadowOpacity = _lightTheme ? 0.0f : (reelsActive ? 0.24f : 0.38f);

    _homeDropdownButton.titleLabel.font = selectedFont;
    [_homeDropdownButton setTitleColor:activeColor forState:UIControlStateNormal];
    _homeDropdownButton.titleLabel.layer.shadowOpacity = _lightTheme ? 0.0f : 0.38f;
    _homeChevronLayer.strokeColor = activeColor.CGColor;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 1.0 || h <= 1.0) return;

    CGFloat midY = h * 0.5;
    _plusButton.bounds = CGRectMake(0.0, 0.0, kDKInsTopPlusButtonSize, kDKInsTopPlusButtonSize);
    _plusButton.center = CGPointMake(kDKInsTopPlusCenterX, midY);

    // 若调试扳手悬浮窗已开启，通知按钮向左避让 52pt，绝对不与右上角黑色扳手日志抓取工具重叠。
    CGFloat rightOffset = DKPrefBool(DKKeyDebugInspectorEnabled) ? (kDKInsTopPlusCenterX + 52.0) : kDKInsTopPlusCenterX;
    _notifyButton.bounds = CGRectMake(0.0, 0.0, kDKInsTopPlusButtonSize, kDKInsTopPlusButtonSize);
    _notifyButton.center = CGPointMake(w - rightOffset, midY);

    // 整组「Reels  好友」严格以屏幕（容器）水平中心为基准，绝不受左侧「+」影响。
    CGSize reelsSz = [_reelsButton sizeThatFits:CGSizeMake(140.0, h)];
    CGSize friendsSz = [_friendsButton sizeThatFits:CGSizeMake(140.0, h)];
    CGFloat rW = ceil(reelsSz.width) + 4.0;
    CGFloat fW = ceil(friendsSz.width) + 4.0;
    CGFloat groupW = rW + kDKInsTopNavGap + fW;
    CGFloat startX = floor((w - groupW) * 0.5);
    // 使用 transform 无关的 bounds + center 排布，确保下拉刷新退避缩放动画期间重排绝不破坏几何。
    _reelsButton.bounds = CGRectMake(0.0, 0.0, rW, h);
    _reelsButton.center = CGPointMake(startX + rW * 0.5, midY);
    _friendsButton.bounds = CGRectMake(0.0, 0.0, fW, h);
    _friendsButton.center = CGPointMake(startX + rW + kDKInsTopNavGap + fW * 0.5, midY);

    if (_homeTitle.length > 0) {
        CGSize hSz = [_homeDropdownButton sizeThatFits:CGSizeMake(MAX(90.0, w - 160.0), h)];
        CGFloat hW = ceil(hSz.width) + 22.0;
        CGFloat homeX = floor((w - hW) * 0.5);
        _homeDropdownButton.bounds = CGRectMake(0.0, 0.0, hW, h);
        _homeDropdownButton.center = CGPointMake(homeX + hW * 0.5, midY);
        CGFloat cx = hW - 9.0;
        CGFloat cy = h * 0.5 + 1.0;
        UIBezierPath *chev = [UIBezierPath bezierPath];
        [chev moveToPoint:CGPointMake(cx - 4.2, cy - 2.2)];
        [chev addLineToPoint:CGPointMake(cx, cy + 2.2)];
        [chev addLineToPoint:CGPointMake(cx + 4.2, cy - 2.2)];
        _homeChevronLayer.frame = _homeDropdownButton.bounds;
        _homeChevronLayer.path = chev.CGPath;
    }
    [self applyCenterTabsRefreshPose];
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.isHidden || self.alpha < 0.05 || !self.userInteractionEnabled) return nil;
    if (_showPlus && !_plusButton.isHidden && CGRectContainsPoint(CGRectInset(_plusButton.frame, -6.0, -6.0), point)) {
        return _plusButton;
    }
    BOOL centerInteractive = (_refreshRetreatProgress < 0.10);
    if (_showTabs && _homeTitle.length > 0) {
        if (centerInteractive && !_homeDropdownButton.isHidden
            && CGRectContainsPoint(CGRectInset(_homeDropdownButton.frame, -6.0, -4.0), point)) {
            return _homeDropdownButton;
        }
        if (!_notifyButton.isHidden && CGRectContainsPoint(CGRectInset(_notifyButton.frame, -6.0, -6.0), point)) {
            return _notifyButton;
        }
    }
    if (_showTabs && _homeTitle.length == 0 && centerInteractive) {
        if (CGRectContainsPoint(CGRectInset(_reelsButton.frame, -6.0, -4.0), point)) return _reelsButton;
        if (CGRectContainsPoint(CGRectInset(_friendsButton.frame, -6.0, -4.0), point)) return _friendsButton;
    }
    return nil;
}

- (void)handleHomeDropdownTap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    NSArray<NSDictionary<NSString *, NSString *> *> *entries = DKInsLiveHomeChannelEntries();
    if (entries.count == 0) {
        DKInsRouteToHome();
        return;
    }
    UIViewController *presenter = self.window.rootViewController;
    while (presenter.presentedViewController && !presenter.presentedViewController.isBeingDismissed) {
        presenter = presenter.presentedViewController;
    }
    if (!presenter) return;

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"切换信息流频道"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary<NSString *, NSString *> *entry in entries) {
        NSString *cid = entry[@"id"];
        NSString *title = entry[@"title"];
        if (!cid.length || !title.length) continue;
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            DKInsSwitchToHomeChannelID(cid);
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = _homeDropdownButton;
        sheet.popoverPresentationController.sourceRect = _homeDropdownButton.bounds;
    }
    [presenter presentViewController:sheet animated:YES completion:nil];
}

- (void)handleTabDown:(UIButton *)btn {
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    [UIView animateWithDuration:0.10 delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                     animations:^{ btn.transform = CGAffineTransformMakeScale(0.95, 0.95); } completion:nil];
}

- (void)handleTabUp:(UIButton *)btn {
    [UIView animateWithDuration:0.22 delay:0.0 usingSpringWithDamping:0.90 initialSpringVelocity:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        if (self->_refreshRetreatProgress > 0.001) {
            [self applyCenterTabsRefreshPose];
        } else {
            btn.transform = CGAffineTransformIdentity;
        }
    } completion:nil];
}

- (void)handleTabTap:(UIButton *)btn {
    if (!DKPrefBool(DKKeyTabBarDisableHaptic)) {
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    }
    DKInsTopNavTab target = (DKInsTopNavTab)btn.tag;
    if (target == DKInsTopNavTabReels) {
        DKInsRouteToReels(YES);
    } else {
        DKInsRouteToFriends(YES);
    }
}

- (NSArray<UIButton *> *)orderedVisibleTabButtons {
    if (!_showTabs || _homeTitle.length > 0) return @[];
    NSMutableArray<UIButton *> *buttons = [NSMutableArray array];
    NSArray<UIButton *> *candidates = @[ _reelsButton, _friendsButton ];
    for (UIButton *btn in candidates) {
        if (btn && !btn.isHidden && btn.superview == self) {
            [buttons addObject:btn];
        }
    }
    [buttons sortUsingComparator:^NSComparisonResult(UIButton *a, UIButton *b) {
        CGFloat ax = CGRectGetMidX(a.frame);
        CGFloat bx = CGRectGetMidX(b.frame);
        if (ax < bx - 0.5) return NSOrderedAscending;
        if (ax > bx + 0.5) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    return buttons;
}

@end

#pragma mark - 好友入口与横滑

static DKInsTopNavBarView *DKInsTopNavBarForWindow(UIWindow *window, BOOL preferFriends) {
    if (!window) return nil;
    if (preferFriends) {
        for (UIViewController *vc in gInsFriendContainers) {
            UIView *root = vc.viewIfLoaded;
            if (root.window != window) continue;
            DKInsTopNavBarView *nav = objc_getAssociatedObject(root, &kDKInsFriendNavOverlayKey);
            if (nav.showTabs && !nav.homeTitle.length) return nav;
        }
    }
    for (AWEFeedTopBarContainer *c in gInsContainers) {
        if (c.window != window) continue;
        DKInsTopNavBarView *nav = objc_getAssociatedObject(c, &kDKInsTopNavOverlayKey);
        if (nav.showTabs && !nav.homeTitle.length) return nav;
    }
    return nil;
}

void DKInstagramPlaceDailyBubble(UIView *bubble) {
    UIWindow *window = bubble.window;
    CGAffineTransform offset = CGAffineTransformIdentity;
    CGFloat width = CGRectGetWidth(bubble.bounds);
    if (window && width > 0 && DKInstagramTopBarLayoutActive()) {
        DKInsTopNavBarView *nav = DKInsTopNavBarForWindow(window, YES);
        // 用中心和 bounds 测量，避免胶囊的上一次位移或按钮按压缩放参与计算。
        CGPoint center = [bubble.superview convertPoint:bubble.center toView:window];
        UIButton *friends = nav.friendsButton;
        CGFloat right = CGRectGetWidth(friends.bounds) > 0
            ? [nav convertPoint:CGPointMake(CGRectGetMaxX(DKAdjustLayoutFrame(friends)), 0) toView:window].x
            : CGRectGetMidX(window.bounds) + 60.0;
        CGFloat available = CGRectGetWidth(window.bounds);
        if (DKPrefBool(DKKeyDebugInspectorEnabled)) available -= 52.0;
        CGFloat x = DKInsDailyBubbleLeft(available, right, width);
        if (x >= 0) offset.tx = x + width * 0.5 - center.x;
        else offset.ty = 24.0 + CGRectGetHeight(bubble.bounds) * 0.5;
    }
    DKAdjustTransform(bubble, offset);
}

static BOOL DKInsShouldRestrictFeedVC(UIViewController *vc) {
    if (!vc.viewIfLoaded.window || !DKInsTopBarSwipeRestrictedActive()) return NO;
    if (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) return NO;
    return DKInsFeedIsOnReelsChannel();
}

static BOOL DKInsShouldRestrictFriendsVC(UIViewController *vc) {
    return vc.viewIfLoaded.window && DKInsTopBarSwipeRestrictedActive()
        && (!vc.presentedViewController || vc.presentedViewController.isBeingDismissed);
}

// FeedContainer 是 FeedRoot 的子控制器，不能直接与 navigationController.top 比较。
static BOOL DKInsBlocksNativeTransition(UIViewController *vc, id gesture) {
    if (!DKInsTopBarSwipeRestrictedActive()) return NO;
    if (DKInstagramTopBarFreeLeftSwipeEnabled()) {
        CGPoint delta = CGPointZero;
        if ([gesture isKindOfClass:UIPanGestureRecognizer.class]) {
            UIPanGestureRecognizer *pan = gesture;
            delta = [pan translationInView:pan.view];
            if (fabs(delta.x) < 1.0) delta = [pan velocityInView:pan.view];
        }
        if (DKInsUseAuthorSwipe(YES, delta.x, delta.y)
            || (CGPointEqualToPoint(delta, CGPointZero) && DKProfileSwipeIsActiveFeedLeftSwipe())) return NO;
    }
    for (UIViewController *cur = vc; cur; cur = cur.parentViewController) {
        if ([cur isKindOfClass:%c(AFDContainerViewController)]) return DKInsShouldRestrictFriendsVC(cur);
        if ([cur isKindOfClass:%c(AWEFeedContainerViewController)] ||
            [cur isKindOfClass:%c(AWEFeedRootViewController)]) return DKInsShouldRestrictFeedVC(cur);
    }
    return NO;
}

static BOOL DKInsShouldRestrictSlidingScrollView(UIScrollView *sv) {
    if (!sv.window || !DKInsTopBarSwipeRestrictedActive()) return NO;
    for (UIResponder *r = sv.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:%c(AWEFeedContainerViewController)]) {
            return DKInsShouldRestrictFeedVC((UIViewController *)r);
        }
    }
    return NO;
}

static BOOL DKInsPointHitsExcludedSwipeControl(UIView *rootView, CGPoint pointInRoot, CGFloat velocityX) {
    if (!rootView) return YES;
    UIView *hit = [rootView hitTest:pointInRoot withEvent:nil];
    static Class slidingCls = Nil;
    static Class normalBarCls = Nil;
    static Class sliderCls = Nil;
    static Class progressCls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        slidingCls = NSClassFromString(@"AWEFeedSlidingScrollView");
        normalBarCls = NSClassFromString(@"AWENormalModeTabBar");
        sliderCls = NSClassFromString(@"AWEFeedProgressSlider");
        progressCls = NSClassFromString(@"AWEDPlayerProgressContainerView");
    });
    UIView *insDock = DKInstagramDockViewCurrent();
    for (UIView *v = hit; v && v != rootView; v = v.superview) {
        if ([v isKindOfClass:DKInsTopNavBarView.class]
            || (insDock && v == insDock)
            || (normalBarCls && [v isKindOfClass:normalBarCls])
            || [v isKindOfClass:UISlider.class]
            || (sliderCls && [v isKindOfClass:sliderCls])
            || (progressCls && [v isKindOfClass:progressCls])) {
            return YES;
        }
        const char *clsName = object_getClassName(v);
        if (clsName && (strstr(clsName, "Comment") != NULL || strstr(clsName, "Sheet") != NULL)) {
            return YES;
        }
        if ([v isKindOfClass:UIScrollView.class]
            && ![v isKindOfClass:UITableView.class]
            && !(slidingCls && [v isKindOfClass:slidingCls])) {
            UIScrollView *sv = (UIScrollView *)v;
            if (sv.scrollEnabled && sv.contentSize.width > CGRectGetWidth(sv.bounds) + 2.0) {
                CGFloat minX = -sv.adjustedContentInset.left;
                CGFloat maxX = MAX(minX, sv.contentSize.width - CGRectGetWidth(sv.bounds) + sv.adjustedContentInset.right);
                if (velocityX < 0.0 && sv.contentOffset.x < maxX - 2.0) return YES;
                if (velocityX > 0.0 && sv.contentOffset.x > minX + 2.0) return YES;
            }
        }
    }
    return NO;
}

@interface DKInsTopBarSwipeHandler : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIViewController *hostVC;
@property (nonatomic, assign) BOOL isFriendsHost;
@end

@implementation DKInsTopBarSwipeHandler {
    BOOL _committed;
    NSInteger _currentIndex;
    NSArray<UIButton *> *_buttons;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (![gestureRecognizer isKindOfClass:UIPanGestureRecognizer.class]) return NO;
    UIViewController *vc = self.hostVC;
    BOOL eligible = self.isFriendsHost ? DKInsShouldRestrictFriendsVC(vc) : DKInsShouldRestrictFeedVC(vc);
    if (!eligible) return NO;
    UIViewController *top = vc.navigationController.topViewController;
    if (top && top != vc && ![vc.viewIfLoaded isDescendantOfView:top.viewIfLoaded]) return NO;

    UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)gestureRecognizer;
    UIView *view = pan.view;
    if (!view || !view.window) return NO;
    CGPoint vel = [pan velocityInView:view];
    if (fabs(vel.x) < 12.0 || fabs(vel.x) < fabs(vel.y) * 1.25) return NO;

    if (DKInsUseAuthorSwipe(DKInstagramTopBarFreeLeftSwipeEnabled(), vel.x, vel.y)) return NO;
    CGPoint loc = [pan locationInView:view];
    if (DKInsPointHitsExcludedSwipeControl(view, loc, vel.x)) return NO;

    DKInsTopNavBarView *nav = DKInsTopNavBarForWindow(view.window, self.isFriendsHost);
    NSArray<UIButton *> *buttons = [nav orderedVisibleTabButtons];
    DKInsTopNavTab tab = self.isFriendsHost ? DKInsTopNavTabFriends : DKInsTopNavTabReels;
    for (NSInteger i = 0; i < (NSInteger)buttons.count; ++i) {
        if (buttons[i].tag != tab) continue;
        NSInteger next = i + (vel.x < 0 ? 1 : -1);
        if (next < 0 || next >= (NSInteger)buttons.count) return NO;
        _buttons = buttons;
        _currentIndex = i;
        return YES;
    }
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    (void)gestureRecognizer;
    static Class slidingCls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ slidingCls = NSClassFromString(@"AWEFeedSlidingScrollView"); });
    if (slidingCls && [otherGestureRecognizer.view isKindOfClass:slidingCls]) return NO;
    if ([otherGestureRecognizer.view isKindOfClass:UIWindow.class]) return YES;
    return NO;
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) {
        _committed = NO;
        return;
    }
    if (pan.state == UIGestureRecognizerStateCancelled || pan.state == UIGestureRecognizerStateFailed) {
        _buttons = nil;
        _committed = NO;
        return;
    }
    if (_committed || (pan.state != UIGestureRecognizerStateChanged && pan.state != UIGestureRecognizerStateEnded)) {
        return;
    }
    if (!pan.view.window) return;
    NSArray<UIButton *> *buttons = _buttons;
    NSInteger curIdx = _currentIndex;
    CGPoint tr = [pan translationInView:pan.view];
    CGPoint vel = [pan velocityInView:pan.view];
    BOOL ended = (pan.state == UIGestureRecognizerStateEnded);
    int targetIdx = DKInsTopBarSwipeTargetIndex((int)curIdx, (int)buttons.count,
                                                (double)tr.x, (double)tr.y, (double)vel.x,
                                                ended ? 1 : 0);
    if (targetIdx < 0 || targetIdx >= (int)buttons.count || targetIdx == (int)curIdx) return;

    UIButton *targetBtn = buttons[(NSUInteger)targetIdx];
    if (targetBtn.hidden || targetBtn.window != pan.view.window || !DKInsTopBarSwipeRestrictedActive()) return;
    if (DKInsUseAuthorSwipe(DKInstagramTopBarFreeLeftSwipeEnabled(), tr.x, tr.y)) return;
    _committed = YES;
    _buttons = nil;
    DKInsTopNavTab targetTab = (DKInsTopNavTab)targetBtn.tag;
    if (!DKPrefBool(DKKeyTabBarDisableHaptic)) {
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    }
    if (targetTab == DKInsTopNavTabReels) {
        DKInsRouteToReels(NO);
    } else if (targetTab == DKInsTopNavTabFriends) {
        DKInsRouteToFriends(NO);
    } else {
        [targetBtn sendActionsForControlEvents:UIControlEventTouchUpInside];
    }
}

@end

static void DKInsEnsureTopBarSwipeRecognizerForVC(UIViewController *vc, BOOL isFriendsHost) {
    if (!vc || !vc.isViewLoaded) return;
    UIView *root = vc.view;
    if (!root) return;
    UIPanGestureRecognizer *pan = objc_getAssociatedObject(vc, &kDKInsTopBarSwipePanKey);
    if (!DKInsTopBarSwipeRestrictedActive()) {
        if (pan) pan.enabled = NO;
        return;
    }
    if (!pan) {
        DKInsTopBarSwipeHandler *handler = [[DKInsTopBarSwipeHandler alloc] init];
        handler.hostVC = vc;
        handler.isFriendsHost = isFriendsHost;
        pan = [[UIPanGestureRecognizer alloc] initWithTarget:handler action:@selector(handlePan:)];
        pan.delegate = handler;
        pan.maximumNumberOfTouches = 1;
        pan.cancelsTouchesInView = NO;
        pan.delaysTouchesBegan = NO;
        pan.delaysTouchesEnded = NO;
        objc_setAssociatedObject(vc, &kDKInsTopBarSwipeHandlerKey, handler, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(vc, &kDKInsTopBarSwipePanKey, pan, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (pan.view != root) {
        [pan.view removeGestureRecognizer:pan];
        [root addGestureRecognizer:pan];
    }
    pan.enabled = YES;
}

#pragma mark - 120Hz 显隐姿态提交

static DKInsTopNavBarView *DKInsNavBarForHost(UIView *host) {
    if (!host) return nil;
    DKInsTopNavBarView *nav = objc_getAssociatedObject(host, &kDKInsTopNavOverlayKey);
    if (!nav) nav = objc_getAssociatedObject(host, &kDKInsFriendNavOverlayKey);
    return nav;
}

static void DKInsApplyPoseToHost(UIView *host, double progress, BOOL clearOnly) {
    if (!host) return;
    DKInsTopNavBarView *nav = DKInsNavBarForHost(host);
    UIView *segControl = [host isKindOfClass:%c(AWEFeedTopBarContainer)]
        ? ((AWEFeedTopBarContainer *)host).segmentControlView : nil;

    if (clearOnly || !DKInstagramTopBarAutoHideActive()) {
        gInsLastPose.alpha = 1.0;
        gInsLastPose.translationY = 0.0;
        gInsLastPose.scale = 1.0;
        gInsLastPose.interactive = 1;
        UIView *targets[2] = { nav, segControl };
        for (int i = 0; i < 2; i++) {
            UIView *v = targets[i];
            if (!v) continue;
            DKAdjustPresentationAlphaForOwner(v, kDKInsTopAlphaOwner, 1.0);
            DKAdjustTransform(v, CGAffineTransformIdentity);
            DKSmartCleanSetPassthroughForOwner(v, kDKInsTopAlphaOwner, NO);
        }
        if (nav) nav.userInteractionEnabled = YES;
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
        UIView *targets[2] = { nav, DKInstagramTopBarLayoutActive() ? nil : segControl };
        for (int i = 0; i < 2; i++) {
            UIView *v = targets[i];
            if (!v) continue;
            DKAdjustPresentationAlphaForOwner(v, kDKInsTopAlphaOwner, (CGFloat)pose.alpha);
            DKAdjustTransform(v, xform);
            DKSmartCleanSetPassthroughForOwner(v, kDKInsTopAlphaOwner, pose.interactive == 0);
        }
        if (nav) nav.userInteractionEnabled = (pose.interactive != 0);
    }];
    [CATransaction commit];
}

static void DKInsApplyPoseToAllMounted(double progress, BOOL clearOnly) {
    for (AWEFeedTopBarContainer *c in gInsContainers.allObjects) {
        if (c.window) DKInsApplyPoseToHost(c, progress, clearOnly);
    }
    for (UIViewController *vc in gInsFriendContainers.allObjects) {
        UIView *root = vc.viewIfLoaded;
        if (root.window) DKInsApplyPoseToHost(root, progress, clearOnly);
    }
}

static void DKInsPauseDisplayLink(void) {
    BOOL wasRunning = gInsDisplayLink && !gInsDisplayLink.paused;
    if (wasRunning) gInsDisplayLink.paused = YES;
    gInsLastFrameTime = 0.0;
    if (wasRunning) DKRefreshRateResetUIAnimationClock();
}

static void DKInsInvalidateDisplayLink(void) {
    DKInsPauseDisplayLink();
    if (gInsDisplayLink) {
        [gInsDisplayLink invalidate];
        gInsDisplayLink = nil;
    }
}

@interface DKInsTopBarDisplayTarget : NSObject
- (void)step:(CADisplayLink *)link;
@end

@implementation DKInsTopBarDisplayTarget
- (void)step:(CADisplayLink *)link {
    UIView *host = gInsActiveHost;
    if (link != gInsDisplayLink || !host.window || !DKInstagramTopBarAutoHideActive()) {
        DKInsPauseDisplayLink();
        return;
    }
    DKRefreshRateRecordUIAnimationTimestamp(link.timestamp,
        DKRefreshRateHardwareMaxFPS(host.window.windowScene.screen));
    double dt = DKDockFrameDelta(&gInsLastFrameTime, link.timestamp, link.targetTimestamp);

    double goal = gInsTopFollowing ? gInsHideTarget : (gInsTopHidden ? 1.0 : 0.0);
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    if (reduceMotion) {
        gInsHideProgress = goal;
        gInsHideVelocity = 0.0;
        DKInsApplyPoseToAllMounted(gInsHideProgress, NO);
        if (!gInsTopFollowing) DKInsPauseDisplayLink();
        return;
    }

    // 丝滑平滑的近临界阻尼弹簧（零弹性回弹抖动，跟手与释放自然衔接）
    DKFeedSpringConfig cfg;
    cfg.omega0 = gInsTopFollowing ? 22.0 : fmax(12.5, fmin(19.5, gInsSpringOmega));
    cfg.zeta = gInsTopFollowing ? 0.99 : 0.95;
    double next = DKFeedSpringStepConfigured(gInsHideProgress, goal, &gInsHideVelocity, dt, cfg);
    gInsHideProgress = fmax(0.0, fmin(1.0, next));
    DKInsApplyPoseToAllMounted(gInsHideProgress, NO);

    BOOL settled = fabs(gInsHideProgress - goal) <= 0.0005 && fabs(gInsHideVelocity) <= 0.008;
    if (settled) {
        gInsHideProgress = goal;
        gInsHideVelocity = 0.0;
        DKInsApplyPoseToAllMounted(gInsHideProgress, NO);
        DKInsPauseDisplayLink();
    }
}
@end

static void DKInsStartDisplayLink(void) {
    UIView *host = gInsActiveHost;
    if (!host.window || !DKInstagramTopBarAutoHideActive()) return;
    if (!gInsDisplayLink) {
        if (!gInsDisplayTarget) gInsDisplayTarget = [DKInsTopBarDisplayTarget new];
        gInsDisplayLink = [CADisplayLink displayLinkWithTarget:gInsDisplayTarget selector:@selector(step:)];
        gInsDisplayLink.paused = YES;
        DKRefreshRateConfigureDisplayLink(gInsDisplayLink, DKRefreshRateClientTopBar,
                                          host.window.windowScene.screen);
        [gInsDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    if (gInsDisplayLink.paused) {
        gInsLastFrameTime = 0.0;
        gInsDisplayLink.paused = NO;
    }
}

#pragma mark - 对外显隐、方向识别与手势接口

static BOOL DKInsHostVisiblyMountedInWindow(UIView *host, UIWindow *window) {
    if (!host || !host.window || (window && host.window != window) || gInsRefreshDragging) return NO;
    if (CGRectGetWidth(host.bounds) <= 1.0 || CGRectGetHeight(host.bounds) <= 1.0) return NO;
    for (UIView *v = host; v; v = v.superview) {
        if (v.isHidden || v.alpha <= 0.01) return NO;
    }
    return YES;
}

BOOL DKInstagramTopBarFeedReadyInWindow(UIWindow *window) {
    if (!DKInstagramTopBarAutoHideActive() || !window) return NO;
    return DKInsHostVisiblyMountedInWindow(gInsActiveHost, window);
}

BOOL DKInstagramTopBarIsHidden(void) {
    return gInsTopHidden;
}

BOOL DKInstagramTopBarCanHorizontalReveal(void) {
    if (DKTopBarHideUntilPausedEnabled()) return NO;
    if (!DKInstagramTopBarAutoHideActive()) return NO;
    if (!DKInsHostVisiblyMountedInWindow(gInsActiveHost, nil)) return NO;
    return gInsTopHidden || gInsHideProgress > 0.05;
}

CGFloat DKInstagramTopBarCurrentHideProgress(void) {
    return (CGFloat)fmax(0.0, fmin(1.0, gInsHideProgress));
}

UIView *DKInstagramTopBarContainerCurrent(void) {
    UIView *host = gInsActiveHost;
    if (!host) return nil;
    // 好友页宿主为整屏 afdVC.view，若直接返回整屏视图会导致横向唤醒误把整屏触摸都排除掉；
    // 返回实际 44pt 顶栏浮层视图，确保好友页与首页顶栏触控仲裁一致。
    if (![host isKindOfClass:%c(AWEFeedTopBarContainer)]) {
        DKInsTopNavBarView *friendNav = objc_getAssociatedObject(host, &kDKInsFriendNavOverlayKey);
        if (friendNav) return friendNav;
    }
    return host;
}

void DKInstagramTopBarBeginDrag(void) {
    if (!DKInstagramTopBarAutoHideActive() || !gInsActiveHost.window) return;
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
        double mapped = fmax(-3.6, fmin(3.6, -velocityY / 380.0));
        if ((hidden && mapped > gInsHideVelocity) || (!hidden && mapped < gInsHideVelocity)) {
            gInsHideVelocity = mapped;
        }
    }
    gInsScrollState.hidden = hidden ? 1 : 0;
    DKInstagramTopBarSetHiddenWithOmega(hidden, YES, 15.5);
}

void DKInstagramTopBarSetHiddenWithOmega(BOOL hidden, BOOL animated, CGFloat omega) {
    if (!DKInstagramTopBarAutoHideActive()) {
        gInsTopHidden = NO;
        gInsTopFollowing = NO;
        gInsHideProgress = 0.0;
        gInsHideTarget = 0.0;
        gInsHideVelocity = 0.0;
        DKInsScrollNavReset(&gInsScrollState, 0);
        DKInsPauseDisplayLink();
        DKInsApplyPoseToAllMounted(0.0, YES);
        return;
    }
    gInsTopHidden = hidden;
    gInsScrollState.hidden = hidden ? 1 : 0;
    gInsTopFollowing = NO;
    gInsHideTarget = hidden ? 1.0 : 0.0;
    gInsSpringOmega = (isfinite(omega) && omega > 6.0) ? omega : 15.0;

    UIView *host = gInsActiveHost;
    if (!animated || !host.window || UIAccessibilityIsReduceMotionEnabled()) {
        DKInsPauseDisplayLink();
        gInsHideProgress = gInsHideTarget;
        gInsHideVelocity = 0.0;
        DKInsApplyPoseToAllMounted(gInsHideProgress, NO);
        return;
    }
    if (fabs(gInsHideProgress - gInsHideTarget) <= 0.0005 && fabs(gInsHideVelocity) <= 0.008) {
        DKInsPauseDisplayLink();
        gInsHideProgress = gInsHideTarget;
        gInsHideVelocity = 0.0;
        DKInsApplyPoseToAllMounted(gInsHideProgress, NO);
        return;
    }
    DKInsStartDisplayLink();
}

void DKInstagramTopBarSetHidden(BOOL hidden, BOOL animated) {
    DKInstagramTopBarSetHiddenWithOmega(hidden, animated, 15.0);
}

static void DKInsApplyPauseVisibilityToView(UIView *v, BOOL hide, BOOL animated) {
    if (!v) return;
    CGFloat targetAlpha = hide ? 0.0 : 1.0;
    void (^apply)(void) = ^{
        DKAdjustPresentationAlphaForOwner(v, kDKInsTopPauseOwner, targetAlpha);
        DKSmartCleanSetPassthroughForOwner(v, kDKInsTopPauseOwner, hide);
        if ([v isKindOfClass:DKInsTopNavBarView.class]) {
            v.userInteractionEnabled = !hide;
        }
    };
    if (animated && v.window && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.20
                              delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:apply
                         completion:nil];
    } else {
        apply();
    }
}

void DKInstagramTopBarSyncPauseVisibility(BOOL paused, BOOL animated) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramTopBarSyncPauseVisibility(paused, animated); });
        return;
    }
    BOOL hide = DKTopBarHideUntilPausedEnabled() && !paused;
    for (AWEFeedTopBarContainer *c in gInsContainers.allObjects) {
        DKInsTopNavBarView *nav = objc_getAssociatedObject(c, &kDKInsTopNavOverlayKey);
        if (nav) DKInsApplyPauseVisibilityToView(nav, hide, animated);
    }
    for (UIViewController *afdVC in gInsFriendContainers.allObjects) {
        UIView *root = afdVC.viewIfLoaded;
        if (!root) continue;
        DKInsTopNavBarView *nav = objc_getAssociatedObject(root, &kDKInsFriendNavOverlayKey);
        if (nav) DKInsApplyPauseVisibilityToView(nav, hide, animated);
        if (!DKInstagramTopBarLayoutActive()) {
            UIView *nativeNav = nil;
            @try { nativeNav = [afdVC valueForKey:@"familiarNavView"]; } @catch (__unused NSException *e) {}
            if ([nativeNav isKindOfClass:UIView.class]) DKInsApplyPauseVisibilityToView(nativeNav, hide, animated);
            UIView *nativeSeg = nil;
            @try { nativeSeg = [afdVC valueForKey:@"familiarSegmentControl"]; } @catch (__unused NSException *e) {}
            if ([nativeSeg isKindOfClass:UIView.class]) DKInsApplyPauseVisibilityToView(nativeSeg, hide, animated);
        }
    }
}

void DKInstagramTopBarReconcileIdle(BOOL hasActivePan) {
    gInsLastFrameTime = 0.0;
    if (hasActivePan || !DKInstagramTopBarAutoHideActive()) return;
    if (gInsTopFollowing) {
        DKInstagramTopBarEndDrag(gInsTopHidden, 0.0, YES);
    }
}

static void DKInsSuppressNativeTopControl(UIView *view, BOOL suppress) {
    if (!view) return;
    if (suppress) {
        // 仅用 0 透明度 CALayer.mask + 独立透明度通道 + 触摸穿透：
        // 避免在 setAlpha: 中覆写原始基准 alpha 导致关闭 Instagram风 后恢复为 0.0。
        DKAdjustFade(view, 0.0, CGSizeMake(64.0, 24.0));
        DKAdjustPresentationAlphaForOwner(view, kDKInsTopFadeOwner, 0.0);
        DKSmartCleanSetPassthroughForOwner(view, kDKInsTopFadeOwner, YES);
    } else {
        DKAdjustFade(view, 1.0, CGSizeZero);
        DKAdjustPresentationAlphaForOwner(view, kDKInsTopFadeOwner, 1.0);
        DKSmartCleanSetPassthroughForOwner(view, kDKInsTopFadeOwner, NO);
        if (view.alpha < 0.01) view.alpha = 1.0;
    }
}

void DKInstagramTopBarSyncSelection(DKInsTopNavTab tab) {
    gInsSelectedTopTab = tab;
    BOOL onReelsChannel = DKInsFeedIsOnReelsChannel();
    NSString *homeTitle = onReelsChannel ? nil : DKInsCurrentHomeChannelTitle();
    BOOL unread = DKInsDirectUnreadBadgeValue() != nil;
    for (AWEFeedTopBarContainer *c in gInsContainers.allObjects) {
        DKInsTopNavBarView *nav = objc_getAssociatedObject(c, &kDKInsTopNavOverlayKey);
        nav.selectedTab = tab;
        nav.homeTitle = homeTitle;
        nav.showNotify = !onReelsChannel;
        nav.hasUnreadNotify = unread;
    }
    for (UIViewController *vc in gInsFriendContainers.allObjects) {
        DKInsTopNavBarView *nav = vc.isViewLoaded
            ? objc_getAssociatedObject(vc.view, &kDKInsFriendNavOverlayKey) : nil;
        nav.selectedTab = tab;
        nav.homeTitle = nil;
        nav.showNotify = NO;
    }
}

void DKInstagramTopBarSyncChannelState(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramTopBarSyncChannelState(); });
        return;
    }
    BOOL onReelsChannel = DKInsFeedIsOnReelsChannel();
    NSString *homeTitle = onReelsChannel ? nil : DKInsCurrentHomeChannelTitle();
    BOOL unread = DKInsDirectUnreadBadgeValue() != nil;
    for (AWEFeedTopBarContainer *c in gInsContainers.allObjects) {
        DKInsTopNavBarView *nav = objc_getAssociatedObject(c, &kDKInsTopNavOverlayKey);
        if (nav) {
            nav.homeTitle = homeTitle;
            nav.showNotify = !onReelsChannel;
            nav.hasUnreadNotify = unread;
            if (onReelsChannel) nav.selectedTab = DKInsTopNavTabReels;
        }
        if (DKInstagramTopBarLayoutActive()) {
            DKInsSuppressNativeTopControl(c.segmentControlView, YES);
        }
    }
}

#pragma mark - 滚动方向识别驱动（接入 AWEFeedTableView 真实 contentOffset）

static BOOL DKInsScrollViewEligible(UIScrollView *scrollView) {
    if (!DKInstagramTopBarAutoHideActive() || !scrollView || !scrollView.window || gInsRefreshDragging) return NO;
    if (![scrollView isKindOfClass:UITableView.class]) return NO;
    BOOL waiting = NO;
    if (DKVideoFeedTableIsSelectedRoot((UITableView *)scrollView, &waiting) || waiting) return YES;
    // 兼容好友流（AFDContainerViewController 内嵌视频表）
    for (UIViewController *afdVC in gInsFriendContainers.allObjects) {
        UIView *root = afdVC.viewIfLoaded;
        if (root && root.window == scrollView.window && [scrollView isDescendantOfView:root]) {
            return YES;
        }
    }
    return NO;
}

void DKInstagramTopBarHandleFeedPan(UIPanGestureRecognizer *pan, UITableView *table) {
    if (!pan || !table || gInsRefreshDragging || gInsTopFollowing) return;
    UIGestureRecognizerState state = pan.state;
    // Reuse eligibility only for this gesture on the same mounted table.
    if (state != UIGestureRecognizerStateBegan && pan == gInsTrackedPan
        && table == gInsTrackedScrollView) {
        if (!table.window || !DKInstagramTopBarAutoHideActive()) {
            gInsTrackedPan = nil;
            return;
        }
    } else if (!DKInsScrollViewEligible(table)) return;

    CGFloat pageH = CGRectGetHeight(table.bounds);
    if (state == UIGestureRecognizerStateBegan) {
        gInsTrackedPan = pan;
        gInsTrackedScrollView = table;
        DKInsFeedPagingNavBegin(&gInsPagingNavState, table.contentOffset.y, pageH);
        DKInsScrollNavBeginDrag(&gInsScrollState, table.contentOffset.y);
        return;
    }

    if (state == UIGestureRecognizerStateCancelled || state == UIGestureRecognizerStateFailed) {
        if (gInsTrackedPan == pan) {
            gInsTrackedPan = nil;
        }
        return;
    }

    if (state != UIGestureRecognizerStateChanged && state != UIGestureRecognizerStateEnded) return;
    if (gInsTrackedPan != pan) {
        gInsTrackedPan = pan;
        gInsTrackedScrollView = table;
        DKInsFeedPagingNavBegin(&gInsPagingNavState, table.contentOffset.y, pageH);
    }

    UIWindow *win = table.window;
    CGPoint tr = [pan translationInView:win ?: table];
    CGPoint vel = [pan velocityInView:win ?: table];
    BOOL ended = (state == UIGestureRecognizerStateEnded);

    DKInsScrollNavDecision dec = DKInsFeedPagingNavStep(
        &gInsPagingNavState,
        gInsTopHidden ? 1 : 0,
        tr.x, tr.y, vel.y,
        table.contentOffset.y,
        ended ? 1 : 0);

    if (dec.event == DKInsScrollNavEventHide) {
        gInsScrollState.hidden = 1;
        gInsScrollState.lastCommitTime = CACurrentMediaTime();
        gInsScrollState.accumulatedDelta = 0.0;
        gInsScrollState.lastDirection = 1;
        DKInstagramTopBarSetHiddenWithOmega(YES, YES, (CGFloat)dec.springOmega);
    } else if (dec.event == DKInsScrollNavEventShow) {
        gInsScrollState.hidden = 0;
        gInsScrollState.lastCommitTime = CACurrentMediaTime();
        gInsScrollState.accumulatedDelta = 0.0;
        gInsScrollState.lastDirection = -1;
        DKInstagramTopBarSetHiddenWithOmega(NO, YES, (CGFloat)dec.springOmega);
    }

    if (ended) {
        gInsTrackedPan = nil;
    }
}

void DKInstagramTopBarScrollWillBeginDragging(UIScrollView *scrollView) {
    if (!DKInsScrollViewEligible(scrollView)) return;
    gInsTrackedScrollView = scrollView;
    DKInsFeedPagingNavBegin(&gInsPagingNavState, scrollView.contentOffset.y, CGRectGetHeight(scrollView.bounds));
    DKInsScrollNavBeginDrag(&gInsScrollState, scrollView.contentOffset.y);
}

void DKInstagramTopBarScrollDidScroll(UIScrollView *scrollView) {
    if (gInsTopFollowing || gInsRefreshDragging) return;
    if (scrollView == gInsTrackedScrollView) {
        if (!gInsPagingNavState.active) return;
        UIGestureRecognizerState state = gInsTrackedPan.state;
        if (state == UIGestureRecognizerStateBegan || state == UIGestureRecognizerStateChanged) return;
        if (!DKInstagramTopBarAutoHideActive()) return;
    } else {
        if (!DKInsScrollViewEligible(scrollView)) return;
        gInsTrackedScrollView = scrollView;
    }
    CGFloat pageH = CGRectGetHeight(scrollView.bounds);
    if (pageH < 180.0) pageH = 844.0;
    CGFloat offsetY = scrollView.contentOffset.y;
    // 减速分页兜底：仅当列表真实向下一条视频或上一条视频翻过 >= 42% 页高时同步显隐，
    // 在当前视频微微上拉、微微下提回弹（偏移 < 25% 页高）一律不显示顶栏！
    if (gInsPagingNavState.active) {
        double deltaFromStart = offsetY - gInsPagingNavState.startOffsetY;
        if (!gInsTopHidden && deltaFromStart >= pageH * 0.42) {
            gInsScrollState.hidden = 1;
            DKInstagramTopBarSetHiddenWithOmega(YES, YES, 15.5);
        } else if (gInsTopHidden && gInsPagingNavState.startOffsetY >= pageH * 0.45
                   && (-deltaFromStart) >= pageH * 0.42) {
            gInsScrollState.hidden = 0;
            DKInstagramTopBarSetHiddenWithOmega(NO, YES, 15.5);
        }
    }
}

void DKInstagramTopBarScrollDidEndDragging(UIScrollView *scrollView, BOOL decelerate) {
    if (scrollView != gInsTrackedScrollView) return;
    if (!decelerate && !DKVideoSwitchSpeedIsAnimatingTable(scrollView)) {
        DKInsScrollNavEndDrag(&gInsScrollState);
        DKInsFeedPagingNavReset(&gInsPagingNavState);
    } else {
        gInsScrollState.tracking = 0;
    }
}

void DKInstagramTopBarScrollDidEndDecelerating(UIScrollView *scrollView) {
    if (scrollView != gInsTrackedScrollView || DKVideoSwitchSpeedIsAnimatingTable(scrollView)) return;
    CGFloat pageH = CGRectGetHeight(scrollView.bounds);
    if (pageH < 180.0) pageH = 844.0;
    if (gInsPagingNavState.active && gInsTopHidden && gInsPagingNavState.startOffsetY >= pageH * 0.45
        && (gInsPagingNavState.startOffsetY - scrollView.contentOffset.y) >= pageH * 0.48) {
        gInsScrollState.hidden = 0;
        DKInstagramTopBarSetHiddenWithOmega(NO, YES, 16.0);
    }
    DKInsScrollNavEndDrag(&gInsScrollState);
    DKInsFeedPagingNavReset(&gInsPagingNavState);
}

#pragma mark - 首页与好友页顶栏同步

static void DKInsSyncHomeTopBar(AWEFeedTopBarContainer *container) {
    if (!container) return;
    if ([objc_getAssociatedObject(container, &kDKInsTopSyncingKey) boolValue]) return;
    objc_setAssociatedObject(container, &kDKInsTopSyncingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (!gInsContainers) gInsContainers = [NSHashTable weakObjectsHashTable];
    [gInsContainers addObject:container];
    if (container.window) gInsActiveHost = container;

    AWEFeedMultiTabSegmentedControl *control = container.segmentControlView;
    BOOL wantLayout = DKInstagramTopBarLayoutActive();
    BOOL wantPlus = DKInstagramMovesPublishToTopLeft();
    BOOL wantAnyOverlay = wantLayout || wantPlus;
    BOOL wantAutoHide = DKInstagramTopBarAutoHideActive();

    if (wantLayout) {
        DKTopBarGlassTeardownIfNeeded(container);
        DKInsSuppressNativeTopControl(control, YES);
    } else if (control) {
        DKInsSuppressNativeTopControl(control, NO);
    }

    DKInsTopNavBarView *nav = objc_getAssociatedObject(container, &kDKInsTopNavOverlayKey);
    if (wantAnyOverlay) {
        if (!nav) {
            nav = [[DKInsTopNavBarView alloc] initWithFrame:container.bounds];
            objc_setAssociatedObject(container, &kDKInsTopNavOverlayKey, nav, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (nav.superview != container) [container addSubview:nav];
        else if (container.subviews.lastObject != nav) [container bringSubviewToFront:nav];

        CGRect targetBounds = container.bounds;
        CGPoint targetCenter = CGPointMake(CGRectGetMidX(targetBounds), CGRectGetMidY(targetBounds));
        if (!CGRectEqualToRect(nav.bounds, targetBounds)) nav.bounds = targetBounds;
        if (!CGPointEqualToPoint(nav.center, targetCenter)) nav.center = targetCenter;
        BOOL onReels = DKInsFeedIsOnReelsChannel();
        nav.showPlus = wantPlus;
        nav.showTabs = wantLayout;
        nav.selectedTab = DKInsTopNavTabReels;
        nav.homeTitle = onReels ? nil : DKInsCurrentHomeChannelTitle();
        nav.showNotify = !onReels;
        nav.hasUnreadNotify = (DKInsDirectUnreadBadgeValue() != nil);
        nav.lightTheme = control ? control.isLightTheme : NO;
        nav.hdrExposure = DKInstagramCurrentGlobalHDRExposure();
        nav.hidden = NO;
    } else if (nav) {
        DKAdjustPresentationAlphaForOwner(nav, kDKInsTopAlphaOwner, 1.0);
        DKAdjustTransform(nav, CGAffineTransformIdentity);
        DKSmartCleanSetPassthroughForOwner(nav, kDKInsTopAlphaOwner, NO);
        [nav removeFromSuperview];
        objc_setAssociatedObject(container, &kDKInsTopNavOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (!wantAutoHide) {
        if (container == gInsActiveHost) {
            DKInsInvalidateDisplayLink();
            gInsTopHidden = NO;
            gInsTopFollowing = NO;
            gInsHideProgress = 0.0;
            gInsHideTarget = 0.0;
            gInsHideVelocity = 0.0;
            DKInsScrollNavReset(&gInsScrollState, 0);
        }
        DKInsApplyPoseToHost(container, 0.0, YES);
    } else {
        DKInsApplyPoseToHost(container, gInsHideProgress, NO);
    }
    if (nav) {
        DKInsApplyPauseVisibilityToView(nav, DKTopBarHideUntilPausedEnabled() && !DKTopBarPauseVisibilityIsPaused(), NO);
    }

    // 同步绑定首页容器上的顶部按钮限定横滑手势
    static Class feedContainerCls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ feedContainerCls = NSClassFromString(@"AWEFeedContainerViewController"); });
    if (feedContainerCls) {
        for (UIResponder *r = container.nextResponder; r; r = r.nextResponder) {
            if ([r isKindOfClass:feedContainerCls]) {
                DKInsEnsureTopBarSwipeRecognizerForVC((UIViewController *)r, NO);
                break;
            }
        }
    }

    objc_setAssociatedObject(container, &kDKInsTopSyncingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKInsSyncFriendsTopBar(UIViewController *afdVC) {
    if (!afdVC || !afdVC.isViewLoaded) return;
    UIView *root = afdVC.view;
    if (!gInsFriendContainers) gInsFriendContainers = [NSHashTable weakObjectsHashTable];
    [gInsFriendContainers addObject:afdVC];
    if (root.window) gInsActiveHost = root;

    BOOL wantLayout = DKInstagramTopBarLayoutActive();
    BOOL wantPlus = DKInstagramMovesPublishToTopLeft();
    BOOL wantOverlay = wantLayout || wantPlus;

    UIView *nativeNav = nil;
    @try { nativeNav = [afdVC valueForKey:@"familiarNavView"]; } @catch (__unused NSException *e) {}
    if (![nativeNav isKindOfClass:UIView.class]) nativeNav = nil;
    UIView *nativeSeg = nil;
    @try { nativeSeg = [afdVC valueForKey:@"familiarSegmentControl"]; } @catch (__unused NSException *e) {}
    if (![nativeSeg isKindOfClass:UIView.class]) nativeSeg = nil;

    DKInsSuppressNativeTopControl(nativeNav, wantLayout);
    DKInsSuppressNativeTopControl(nativeSeg, wantLayout);

    DKInsTopNavBarView *nav = objc_getAssociatedObject(root, &kDKInsFriendNavOverlayKey);
    if (wantOverlay) {
        if (!nav) {
            nav = [[DKInsTopNavBarView alloc] initWithFrame:CGRectZero];
            objc_setAssociatedObject(root, &kDKInsFriendNavOverlayKey, nav, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (nav.superview != root) [root addSubview:nav];
        else if (root.subviews.lastObject != nav) [root bringSubviewToFront:nav];

        CGFloat topInset = root.safeAreaInsets.top;
        if (topInset < 20.0 && root.window) topInset = root.window.safeAreaInsets.top;
        CGFloat barY = MAX(topInset, 44.0);
        CGRect bounds = CGRectMake(0.0, 0.0, CGRectGetWidth(root.bounds), 44.0);
        CGPoint center = CGPointMake(CGRectGetWidth(root.bounds) * 0.5, barY + 22.0);
        if (!CGRectEqualToRect(nav.bounds, bounds)) nav.bounds = bounds;
        if (!CGPointEqualToPoint(nav.center, center)) nav.center = center;
        nav.showPlus = wantPlus;
        nav.showTabs = wantLayout;
        nav.selectedTab = DKInsTopNavTabFriends;
        nav.lightTheme = NO;
        nav.hdrExposure = DKInstagramCurrentGlobalHDRExposure();
        nav.hidden = NO;
        DKInsApplyPoseToHost(root, DKInstagramTopBarAutoHideActive() ? gInsHideProgress : 0.0,
                             !DKInstagramTopBarAutoHideActive());
        DKInsApplyPauseVisibilityToView(nav, DKTopBarHideUntilPausedEnabled() && !DKTopBarPauseVisibilityIsPaused(), NO);
    } else if (nav) {
        DKAdjustPresentationAlphaForOwner(nav, kDKInsTopAlphaOwner, 1.0);
        DKAdjustPresentationAlphaForOwner(nav, kDKInsTopPauseOwner, 1.0);
        DKAdjustTransform(nav, CGAffineTransformIdentity);
        DKSmartCleanSetPassthroughForOwner(nav, kDKInsTopAlphaOwner, NO);
        DKSmartCleanSetPassthroughForOwner(nav, kDKInsTopPauseOwner, NO);
        [nav removeFromSuperview];
        objc_setAssociatedObject(root, &kDKInsFriendNavOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!wantLayout) {
        BOOL hideNative = DKTopBarHideUntilPausedEnabled() && !DKTopBarPauseVisibilityIsPaused();
        DKInsApplyPauseVisibilityToView(nativeNav, hideNative, NO);
        DKInsApplyPauseVisibilityToView(nativeSeg, hideNative, NO);
    }
    DKInsEnsureTopBarSwipeRecognizerForVC(afdVC, YES);
}

void DKInstagramTopBarSyncHDR(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramTopBarSyncHDR(); });
        return;
    }
    CGFloat exposure = DKInstagramCurrentGlobalHDRExposure();
    for (AWEFeedTopBarContainer *container in gInsContainers.allObjects) {
        DKInsTopNavBarView *nav = objc_getAssociatedObject(container, &kDKInsTopNavOverlayKey);
        if (nav) nav.hdrExposure = exposure;
    }
    for (UIViewController *afdVC in gInsFriendContainers.allObjects) {
        UIView *root = afdVC.viewIfLoaded;
        DKInsTopNavBarView *nav = root ? objc_getAssociatedObject(root, &kDKInsFriendNavOverlayKey) : nil;
        if (nav) nav.hdrExposure = exposure;
    }
}

void DKInstagramStyleRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramStyleRefresh(); });
        return;
    }
    BOOL wantInsTop = DKInstagramTopBarLayoutActive();
    if (wantInsTop) {
        DKTopBarGlassRefresh();
        DKTopBarMotionRefresh();
    }
    for (AWEFeedTopBarContainer *container in gInsContainers.allObjects) {
        DKInsSyncHomeTopBar(container);
        [container setNeedsLayout];
        [container layoutIfNeeded];
    }
    for (UIViewController *afdVC in gInsFriendContainers.allObjects) {
        DKInsSyncFriendsTopBar(afdVC);
    }
    if (!wantInsTop) {
        DKTopBarGlassRefresh();
        DKTopBarMotionRefresh();
    }
    DKFriendCleanTopBarRefresh();
    DKTopBarEntranceRefresh();
    DKTabBarRemovalRefresh();
    if (DKInstagramBottomDockActive()) {
        DKGlassTabBarRefresh();
        DKInstagramDockRefresh();
    } else {
        DKInstagramDockRefresh();
        DKGlassTabBarRefresh();
    }
    DKVideoFullscreenSyncAfterChange();
    DKVideoFeedTableRefresh();
    DKVideoPageChromeRefresh();
    DKPlaybackCleanRefresh();
    DKInstagramVideoLayoutRefresh();
    DKInstagramPlayerControlsRefresh();
    DKDoubleColumnImmersionSetNeedsUpdate();
    DKInteractionAppearanceRefresh();
    DKInteractionIconsRefresh();
    DKInstagramRightRailRefresh();
    DKInstagramAuthorOverlayRefresh();
    DKInstagramShareSheetRefresh();
    DKInstagramHomeFeedRefresh();
    DKInstagramMessagesRefresh();
    DKInstagramProfileRefresh();
    DKCommentHeaderRefreshChrome();
    DKProgressOffsetRefreshDock();
}

NSString *DKInstagramStyleStatus(void) {
    return [NSString stringWithFormat:
        @"风格=%@ · 顶栏Reels/好友=%d 左滑进入作者主页=%d 左上角发布=%d 隐藏搜索=%d 顶栏方向显隐=%d(状态=%@ 进度=%.2f) · "
        @"全屏与横屏模糊=%d 底部模糊遮罩=%d · 右侧五键=%d 精简头像音乐=%d · 作者区=%d · 底部五栏Dock=%d(无底色=%d)\n%@",
        DKInstagramStyleEnabled() ? @"Instagram风" : @"原生",
        DKInstagramTopBarLayoutActive(),
        DKInstagramTopBarFreeLeftSwipeEnabled(),
        DKInstagramMovesPublishToTopLeft(),
        DKInstagramHidesTopSearch(),
        DKInstagramTopBarAutoHideActive(),
        gInsTopHidden ? @"隐藏" : @"显示",
        gInsHideProgress,
        DKInstagramVideoFullscreenActive(),
        DKInstagramBottomBlurMaskActive(),
        DKInstagramRightIconsActive(),
        DKInstagramCleansRightAvatarMusic(),
        DKInstagramAuthorOverlayActive(),
        DKInstagramBottomDockActive(),
        (int)DKInstagramDockBackdropMode(),
        DKInsBridgeDiagnostics()];
}

#pragma mark - Hooks

%hook AWEFeedTopBarContainer

- (void)layoutSubviews {
    %orig;
    DKInsSyncHomeTopBar(self);
}

- (void)didMoveToWindow {
    %orig;
    if (!self.window) {
        if (self == gInsActiveHost) {
            DKInsPauseDisplayLink();
            DKInsApplyPoseToHost(self, 0.0, YES);
            gInsActiveHost = nil;
        }
        return;
    }
    gInsActiveHost = self;
    gInsSelectedTopTab = DKInsTopNavTabReels;
    DKInsScrollNavReset(&gInsScrollState, 0);
    gInsTopHidden = NO;
    gInsHideProgress = 0.0;
    DKInsSyncHomeTopBar(self);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.isHidden || !self.userInteractionEnabled || self.alpha < 0.01) return nil;
    if (DKTopBarHideUntilPausedEnabled() && !DKTopBarPauseVisibilityIsPaused()) return nil;
    for (UIView *ancestor = self.superview; ancestor; ancestor = ancestor.superview) {
        if (ancestor.isHidden || ancestor.alpha < 0.01) return nil;
    }
    if (!DKSmartCleanChromeIsHidden(self)) {
        if (DKInstagramTopBarAutoHideActive() && !gInsLastPose.interactive) {
            return nil;
        }
        DKInsTopNavBarView *nav = objc_getAssociatedObject(self, &kDKInsTopNavOverlayKey);
        if (nav && !nav.isHidden && nav.userInteractionEnabled) {
            CGPoint p = [self convertPoint:point toView:nav];
            UIView *hit = [nav hitTest:p withEvent:event];
            if (hit) return hit;
        }
    }
    return %orig;
}

%end

%hook AWEFeedMultiTabSegmentedControl

- (void)setAlpha:(CGFloat)alpha {
    if (DKInstagramTopBarLayoutActive()) {
        // 保持 0 透明 mask 防叠字，但不把宿主自身 alpha 写死为 0.0 污染 DKViewAdjust 基准值。
        %orig;
        DKAdjustFade(self, 0.0, CGSizeMake(64.0, 24.0));
        DKAdjustPresentationAlphaForOwner(self, kDKInsTopFadeOwner, 0.0);
        return;
    }
    %orig;
}

- (void)layoutSubviews {
    %orig;
    if (DKInstagramTopBarLayoutActive()) {
        DKInsSuppressNativeTopControl(self, YES);
    }
}

- (void)didMoveToWindow {
    %orig;
    if (self.window && DKInstagramTopBarLayoutActive()) {
        DKInsSuppressNativeTopControl(self, YES);
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (DKInstagramTopBarLayoutActive()) return nil;
    return %orig;
}

- (void)setIsLightTheme:(BOOL)isLightTheme {
    BOOL changed = self.isLightTheme != isLightTheme;
    %orig;
    if (!changed) return;
    for (UIView *v = self.superview; v; v = v.superview) {
        if ([v isKindOfClass:%c(AWEFeedTopBarContainer)]) {
            DKInsTopNavBarView *nav = objc_getAssociatedObject(v, &kDKInsTopNavOverlayKey);
            nav.lightTheme = isLightTheme;
            break;
        }
    }
}

%end

%hook AWEFeedContainerViewController

- (void)hpSetSegmentControlAlpha:(double)alpha fromClass:(Class)cls selector:(SEL)sel {
    if (DKInstagramTopBarLayoutActive()) {
        %orig(0.0, cls, sel);
        DKInsSuppressNativeTopControl(self.topBarContainer.segmentControlView, YES);
        return;
    }
    %orig;
}

- (void)hpSwitchToTab:(id)tabId callerId:(id)callerId {
    %orig;
    if (DKInstagramStyleEnabled()) {
        DKInstagramTopBarSyncChannelState();
        DKInstagramDockSyncSelection();
    }
}

- (void)hpSwitchToTabWithIndex:(long long)index callerId:(id)callerId {
    %orig;
    if (DKInstagramStyleEnabled()) {
        DKInstagramTopBarSyncChannelState();
        DKInstagramDockSyncSelection();
    }
}

- (void)slidingViewController:(id)sliding didFinishTransitionFromPreviousIndex:(long long)prev currentIndex:(long long)cur {
    %orig;
    if (DKInstagramStyleEnabled()) {
        DKInstagramTopBarSyncChannelState();
        DKInstagramDockSyncSelection();
    }
}

- (void)slidingViewController:(id)sliding didScrollToIndex:(long long)index preIndex:(long long)preIndex {
    %orig;
    if (DKInstagramStyleEnabled()) {
        DKInstagramTopBarSyncChannelState();
        DKInstagramDockSyncSelection();
    }
}

- (void)handleFeedXTabControllerDidFinishSelectedTab:(id)arg0 {
    %orig;
    if (DKInstagramStyleEnabled()) {
        DKInstagramTopBarSyncChannelState();
        DKInstagramDockSyncSelection();
    }
}

static CGFloat gInsRefreshAlphaRetreat = 0.0;
static CGFloat gInsRefreshDragRetreat = 0.0;

static void DKInsSyncPullToRefreshRetreat(AWEFeedContainerViewController *feedVC, BOOL animated) {
    CGFloat combined = fmax(gInsRefreshAlphaRetreat, gInsRefreshDragRetreat);
    AWEFeedTopBarContainer *host = feedVC ? feedVC.topBarContainer : nil;
    if (host) {
        DKInsTopNavBarView *nav = objc_getAssociatedObject(host, &kDKInsTopNavOverlayKey);
        if (nav) [nav setRefreshRetreatProgress:combined animated:animated];
    }
    for (AWEFeedTopBarContainer *c in gInsContainers.allObjects) {
        if (c == host) continue;
        DKInsTopNavBarView *nav = objc_getAssociatedObject(c, &kDKInsTopNavOverlayKey);
        if (nav) [nav setRefreshRetreatProgress:combined animated:animated];
    }
}

- (void)hideFeedTopBarWithTransform:(CGAffineTransform)transform alpha:(double)alpha {
    double clampedAlpha = isfinite(alpha) ? fmax(0.0, fmin(1.0, alpha)) : 1.0;
    if (self.isRefreshDragging || gInsRefreshDragging || clampedAlpha < 0.999) {
        if (self.isRefreshDragging) {
            gInsRefreshDragging = YES;
            if (DKInstagramTopBarAutoHideActive() && (gInsTopHidden || gInsHideProgress > 0.001 || gInsTopFollowing)) {
                DKInstagramTopBarSetHidden(NO, NO);
            }
        }
        if (self.isRefreshDragging || gInsRefreshDragging) {
            gInsRefreshAlphaRetreat = (CGFloat)(1.0 - clampedAlpha);
            DKInsSyncPullToRefreshRetreat(self, NO);
        }
    }
    %orig;
}

- (void)dragWithProgress:(double)progress {
    %orig;
    double p = isfinite(progress) ? progress : 0.0;
    if (p > 0.001 || self.isRefreshDragging) {
        gInsRefreshDragging = YES;
        if (DKInstagramTopBarAutoHideActive() && (gInsTopHidden || gInsHideProgress > 0.001 || gInsTopFollowing)) {
            DKInstagramTopBarSetHidden(NO, NO);
        }
        gInsRefreshDragRetreat = (CGFloat)fmax(0.0, fmin(1.0, (p - 0.04) / 0.52));
        DKInsSyncPullToRefreshRetreat(self, NO);
    } else if (p <= 0.001) {
        BOOL wasRetreated = (gInsRefreshDragging || gInsRefreshDragRetreat > 0.001 || gInsRefreshAlphaRetreat > 0.001);
        gInsRefreshDragging = NO;
        gInsRefreshDragRetreat = 0.0;
        gInsRefreshAlphaRetreat = 0.0;
        if (wasRetreated) {
            DKInsSyncPullToRefreshRetreat(self, YES);
        }
    }
}

- (void)showFeedTopBar {
    gInsRefreshDragging = NO;
    gInsRefreshDragRetreat = 0.0;
    gInsRefreshAlphaRetreat = 0.0;
    %orig;
    DKInsSyncPullToRefreshRetreat(self, YES);
    if (DKInstagramTopBarAutoHideActive() && (gInsTopHidden || gInsHideProgress > 0.001)) {
        DKInstagramTopBarSetHidden(NO, YES);
    }
}

%end

// 好友视频流容器（AFDContainerViewController）：切入「好友」时同步显示同一套居中 LTR「Reels · 好友」顶栏。
%group DKInsFriendsTopBarHooks
%hook AFDContainerViewController

- (void)viewDidLayoutSubviews {
    %orig;
    DKInsSyncFriendsTopBar(self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    gInsSelectedTopTab = DKInsTopNavTabFriends;
    DKInsScrollNavReset(&gInsScrollState, 0);
    gInsTopHidden = NO;
    gInsHideProgress = 0.0;
    DKInsSyncFriendsTopBar(self);
    DKInstagramDockSyncSelection();
}

%end
%end

// 接入 AWEFeedTableViewController 的原生 UIScrollViewDelegate 滚动周期，驱动方向识别状态机（零定时器）。
%group DKInsFeedScrollHooks
%hook AWEFeedTableViewController

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    %orig;
    DKInstagramTopBarScrollWillBeginDragging(scrollView);
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    %orig;
    DKInstagramTopBarScrollDidScroll(scrollView);
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    %orig;
    DKInstagramTopBarScrollDidEndDragging(scrollView, decelerate);
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    %orig;
    DKInstagramTopBarScrollDidEndDecelerating(scrollView);
}

%end
%end

// 顶部「Reels · 好友」关闭自由左滑时，拦截首页隐藏频道横向滑出（热点/同城/关注等）与非顶栏左滑。
%group DKInsRestrictSlidingScrollPanHook
%hook AWEFeedSlidingScrollView
- (BOOL)slidingScrollViewShouldScrollWithPan:(id)pan reason:(void *)reason {
    if (DKInsShouldRestrictSlidingScrollView(self)) return NO;
    return %orig;
}
%end
%end

%group DKInsRestrictSlidingScrollPrivateBeginHook
%hook AWEFeedSlidingScrollView
- (BOOL)p_gestureRecognizerShouldBegin:(id)gr reason:(void *)reason {
    if (DKInsShouldRestrictSlidingScrollView(self)) return NO;
    return %orig;
}
%end
%end

%group DKInsRestrictSlidingScrollBeginHook
%hook AWEFeedSlidingScrollView
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gr {
    if (gr == self.panGestureRecognizer && DKInsShouldRestrictSlidingScrollView(self)) return NO;
    return %orig;
}
%end
%end

%group DKInsRestrictFeedContainerSlidingHook
%hook AWEFeedContainerViewController
- (BOOL)awe_slidingScrollViewShouldScrollWithPan:(id)pan reason:(void *)reason {
    if (DKInsShouldRestrictFeedVC(self)) return NO;
    return %orig;
}
%end
%end

%group DKInsRestrictFeedContainerLeftSlideHook
%hook AWEFeedContainerViewController
- (BOOL)p_canLeftSlideToUserWithPan:(id)pan reason:(void *)reason {
    if (!DKInstagramTopBarFreeLeftSwipeEnabled() && DKInsShouldRestrictFeedVC(self)) return NO;
    return %orig;
}
%end
%end

%group DKInsRestrictFeedContainerCustomSlideHook
%hook AWEFeedContainerViewController
- (BOOL)transition_enableCustomSlideDirection:(unsigned long long)dir gestureRecognizer:(id)gr {
    if (DKInsBlocksNativeTransition(self, gr)) return NO;
    return %orig;
}
%end
%end

%group DKInsRestrictFeedContainerDestReasonHook
%hook AWEFeedContainerViewController
- (id)transition_destinatedViewControllerForSlideDirection:(unsigned long long)dir gestureRecognizer:(id)gr reason:(void *)reason {
    if (DKInsBlocksNativeTransition(self, gr)) return nil;
    return %orig;
}
%end
%end

%group DKInsRestrictFeedContainerDestHook
%hook AWEFeedContainerViewController
- (id)transition_destinatedViewControllerForSlideDirection:(unsigned long long)dir gestureRecognizer:(id)gr {
    if (DKInsBlocksNativeTransition(self, gr)) return nil;
    return %orig;
}
%end
%end

%group DKInsRestrictTableCustomSlideHook
%hook AWEFeedTableViewController
- (BOOL)transition_enableCustomSlideDirection:(unsigned long long)dir gestureRecognizer:(id)gr {
    if (DKInsBlocksNativeTransition(self, gr)) return NO;
    return %orig;
}
%end
%end

%group DKInsRestrictXTabCustomSlideHook
%hook AWEHPXTabChannelViewController
- (BOOL)transition_enableCustomSlideDirection:(unsigned long long)dir gestureRecognizer:(id)gr {
    if (DKInsBlocksNativeTransition(self, gr)) return NO;
    return %orig;
}
%end
%end

%group DKInsRestrictFeedRootCustomSlideHook
%hook AWEFeedRootViewController
- (BOOL)transition_enableCustomSlideDirection:(unsigned long long)dir gestureRecognizer:(id)gr {
    if (DKInsBlocksNativeTransition(self, gr)) return NO;
    return %orig;
}
%end
%end

%group DKInsRestrictFriendsCustomSlideHook
%hook AFDContainerViewController
- (BOOL)transition_enableCustomSlideDirection:(unsigned long long)dir gestureRecognizer:(id)gr {
    if (DKInsBlocksNativeTransition(self, gr)) return NO;
    return %orig;
}
%end
%end

%ctor {
    %init;
    Class afdCls = NSClassFromString(@"AFDContainerViewController");
    if (afdCls) {
        %init(DKInsFriendsTopBarHooks);
        if (class_getInstanceMethod(afdCls, @selector(transition_enableCustomSlideDirection:gestureRecognizer:))) {
            %init(DKInsRestrictFriendsCustomSlideHook);
        }
    }
    Class tableCls = NSClassFromString(@"AWEFeedTableViewController");
    if (tableCls) {
        %init(DKInsFeedScrollHooks);
        if (class_getInstanceMethod(tableCls, @selector(transition_enableCustomSlideDirection:gestureRecognizer:))) {
            %init(DKInsRestrictTableCustomSlideHook);
        }
    }
    Class slidingCls = NSClassFromString(@"AWEFeedSlidingScrollView");
    if (slidingCls) {
        if (class_getInstanceMethod(slidingCls, @selector(slidingScrollViewShouldScrollWithPan:reason:))) {
            %init(DKInsRestrictSlidingScrollPanHook);
        }
        if (class_getInstanceMethod(slidingCls, @selector(p_gestureRecognizerShouldBegin:reason:))) {
            %init(DKInsRestrictSlidingScrollPrivateBeginHook);
        }
        if (class_getInstanceMethod(slidingCls, @selector(gestureRecognizerShouldBegin:))) {
            %init(DKInsRestrictSlidingScrollBeginHook);
        }
    }
    Class feedContainerCls = NSClassFromString(@"AWEFeedContainerViewController");
    if (feedContainerCls) {
        if (class_getInstanceMethod(feedContainerCls, @selector(awe_slidingScrollViewShouldScrollWithPan:reason:))) {
            %init(DKInsRestrictFeedContainerSlidingHook);
        }
        if (class_getInstanceMethod(feedContainerCls, @selector(p_canLeftSlideToUserWithPan:reason:))) {
            %init(DKInsRestrictFeedContainerLeftSlideHook);
        }
        if (class_getInstanceMethod(feedContainerCls, @selector(transition_enableCustomSlideDirection:gestureRecognizer:))) {
            %init(DKInsRestrictFeedContainerCustomSlideHook);
        }
        if (class_getInstanceMethod(feedContainerCls, @selector(transition_destinatedViewControllerForSlideDirection:gestureRecognizer:reason:))) {
            %init(DKInsRestrictFeedContainerDestReasonHook);
        }
        if (class_getInstanceMethod(feedContainerCls, @selector(transition_destinatedViewControllerForSlideDirection:gestureRecognizer:))) {
            %init(DKInsRestrictFeedContainerDestHook);
        }
    }
    Class xtabCls = NSClassFromString(@"AWEHPXTabChannelViewController");
    if (xtabCls && class_getInstanceMethod(xtabCls, @selector(transition_enableCustomSlideDirection:gestureRecognizer:))) {
        %init(DKInsRestrictXTabCustomSlideHook);
    }
    Class feedRootCls = NSClassFromString(@"AWEFeedRootViewController");
    if (feedRootCls && class_getInstanceMethod(feedRootCls, @selector(transition_enableCustomSlideDirection:gestureRecognizer:))) {
        %init(DKInsRestrictFeedRootCustomSlideHook);
    }
}
