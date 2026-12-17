#import "DKGeminiMessageTransition.h"
#import "DKGeminiTransitionMath.h"
#import "DKInteractionAnimations.h"
#import "DKInstagramStyle.h"
#import "DKInstagramSystemThemeSync.h"
#import "DKTabBarBackdrop.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <string.h>

static NSInteger gGeminiTransitionActiveCount = 0;
static NSInteger gGeminiBottomBarSuppressedCount = 0;
static char kDKGeminiInteractiveControllerKey;
static char kDKGeminiNavProxyKey;
static char kDKGeminiListDockSnapshotKey;
static char kDKGeminiListGroupHiddenKey;
static IMP gUIKitNavSetDelegateIMP = NULL;
static BOOL gAwemeTransitionSwizzledAtLoad = NO;

@class DKGeminiInteractivePopController;
@class DKGeminiDirectTransitionDriver;

static __weak DKGeminiInteractivePopController *gActiveGeminiInteractor = nil;
static __weak DKGeminiDirectTransitionDriver *gActiveGeminiDriver = nil;

#pragma mark - Scope & Controller Classification

static BOOL DKIsMessageListRootController(UIViewController *vc) {
    if (!vc) return NO;
    static Class rootCls = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        rootCls = NSClassFromString(@"AWEIMMessageTabRootViewController");
    });
    return rootCls && [vc isKindOfClass:rootCls];
}

static BOOL DKIsMessageTabNavigationController(UINavigationController *nav) {
    if (!nav) return NO;
    UIViewController *rootVC = nav.viewControllers.firstObject;
    return DKIsMessageListRootController(rootVC);
}

static BOOL DKIsMessageChatDetailController(UIViewController *vc) {
    if (!vc) return NO;
    static Class chatCls = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        chatCls = NSClassFromString(@"AWEIMMessageBaseViewController");
    });
    if (chatCls && [vc isKindOfClass:chatCls]) return YES;
    NSString *clsName = NSStringFromClass(vc.class);
    if (!clsName) return NO;
    if ([clsName hasPrefix:@"AWEIM"] || [clsName hasPrefix:@"IESIM"]) {
        if ([clsName containsString:@"Chat"] || [clsName containsString:@"Message"]
            || [clsName containsString:@"Notice"] || [clsName containsString:@"Stranger"]
            || [clsName containsString:@"Fold"] || [clsName containsString:@"Service"]
            || [clsName containsString:@"Group"] || [clsName containsString:@"Conversation"]) {
            return ![clsName containsString:@"TabRoot"];
        }
    }
    return NO;
}

static BOOL DKControllerExcludedFromGeminiTransition(UIViewController *vc) {
    if (!vc) return YES;
    NSString *cls = NSStringFromClass(vc.class);
    if (!cls) return YES;
    if ([cls containsString:@"Search"] || [cls containsString:@"Camera"]
        || [cls containsString:@"Recorder"] || [cls containsString:@"AwemeDetail"]
        || [cls containsString:@"FullPageFeed"] || [cls containsString:@"PhotoBrowser"]
        || [cls containsString:@"MediaDisplay"] || [cls containsString:@"ImageVideoDisplay"]
        || [cls containsString:@"LiveRoom"] || [cls containsString:@"SideBar"]
        || [cls containsString:@"Mall"]) {
        return YES;
    }
    return NO;
}

static BOOL DKShouldUseGeminiMessageTransition(UINavigationController *nav,
                                               UINavigationControllerOperation operation,
                                               UIViewController *fromVC,
                                               UIViewController *toVC) {
    if (!DKInteractionMotionEnabled() || !nav || !fromVC || !toVC) return NO;
    if (operation != UINavigationControllerOperationPush && operation != UINavigationControllerOperationPop) {
        return NO;
    }
    if (!DKIsMessageTabNavigationController(nav)) {
        return NO;
    }
    if (DKControllerExcludedFromGeminiTransition(fromVC) || DKControllerExcludedFromGeminiTransition(toVC)) {
        return NO;
    }
    BOOL onMessageTabStack = DKIsMessageListRootController(nav.viewControllers.firstObject)
        || DKIsMessageListRootController(fromVC)
        || DKIsMessageListRootController(toVC);
    BOOL involvesChatDetail = DKIsMessageChatDetailController(fromVC)
        || DKIsMessageChatDetailController(toVC);
    return onMessageTabStack || involvesChatDetail;
}

BOOL DKGeminiMessageTransitionInFlight(void) {
    return gGeminiTransitionActiveCount > 0;
}

BOOL DKGeminiMessageTransitionHandlesController(UIViewController *controller) {
    if (!DKInteractionMotionEnabled() || !controller) return NO;
    if (gGeminiTransitionActiveCount > 0) return YES;
    if (DKIsMessageListRootController(controller) || DKIsMessageChatDetailController(controller)) {
        UINavigationController *nav = controller.navigationController;
        if (nav && DKIsMessageTabNavigationController(nav)
            && (nav.viewControllers.count > 1 || nav.transitionCoordinator != nil)) {
            return YES;
        }
    }
    return NO;
}

static CGAffineTransform DKGeminiListRecessedTransform(double coverageU, CGFloat width) {
    CGFloat s = (CGFloat)DKGeminiListScale(coverageU);
    CGFloat tx = (CGFloat)DKGeminiListTranslationX(coverageU, (double)width);
    return CGAffineTransformConcat(CGAffineTransformMakeScale(s, s),
                                   CGAffineTransformMakeTranslation(tx, 0.0));
}

#pragma mark - Bottom Dock Discovery & Double-Bar Suppression

static UIView *DKFindFloatingTabBarGroupView(UITabBar *tabBar) {
    // On iOS 27 the fake tab bar is inside the group's touch passthrough view.
    for (UIView *view = tabBar.superview; view; view = view.superview) {
        if ([NSStringFromClass(view.class) isEqualToString:@"_UIBottomTabBarGroupView"]) return view;
    }
    return nil;
}

static UIView *DKFindDouyinNormalModeTabBar(UITabBarController *tbc) {
    if (!tbc) return nil;
    SEL aweBarSel = NSSelectorFromString(@"awe_tabBar");
    if ([tbc respondsToSelector:aweBarSel]) {
        id candidate = ((id (*)(id, SEL))objc_msgSend)(tbc, aweBarSel);
        if ([candidate isKindOfClass:UIView.class]) {
            return (UIView *)candidate;
        }
    }
    if (!tbc.isViewLoaded) return nil;
    Class normalBarCls = NSClassFromString(@"AWENormalModeTabBar");
    for (UIView *sub in tbc.view.subviews) {
        if ((normalBarCls && [sub isKindOfClass:normalBarCls])
            || [NSStringFromClass(sub.class) containsString:@"AWENormalModeTabBar"]) {
            return sub;
        }
        for (UIView *grand in sub.subviews) {
            if ((normalBarCls && [grand isKindOfClass:normalBarCls])
                || [NSStringFromClass(grand.class) containsString:@"AWENormalModeTabBar"]) {
                return grand;
            }
        }
    }
    return nil;
}

static BOOL DKListViewAlreadyContainsDockReplica(UIView *listView) {
    if (!listView) return NO;
    CGFloat listH = CGRectGetHeight(listView.bounds);
    if (listH < 200.0) return NO;
    Class fakeCls = NSClassFromString(@"AWEFakeTabBar");
    for (UIView *sub in listView.subviews) {
        if (sub.hidden || sub.alpha < 0.05) continue;
        if (fakeCls && [sub isKindOfClass:fakeCls]) return YES;
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"TransitionReplica"] || [cls containsString:@"TransitionSnapshot"]
            || [cls containsString:@"FakeTabBar"]) {
            return YES;
        }
        if (CGRectGetHeight(sub.bounds) >= 48.0 && CGRectGetHeight(sub.bounds) <= 116.0
            && CGRectGetMaxY(sub.frame) >= listH - 12.0) {
            for (UIView *grand in sub.subviews) {
                NSString *gCls = NSStringFromClass(grand.class);
                if ([gCls containsString:@"TransitionReplica"] || [gCls containsString:@"TransitionSnapshot"]) {
                    return YES;
                }
            }
        }
    }
    return NO;
}

static BOOL DKIsFakeTabBarView(UIView *view) {
    if (!view) return NO;
    static Class fakeCls = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        fakeCls = NSClassFromString(@"AWEFakeTabBar");
    });
    if (fakeCls && [view isKindOfClass:fakeCls]) return YES;
    NSString *cls = NSStringFromClass(view.class);
    return cls && [cls containsString:@"FakeTabBar"];
}

static UIView *DKBuildDockReplicaForListView(UITabBar *realTabBar,
                                             UIView *aweTabBar,
                                             UIView *listView) {
    if (!listView) return nil;
    BOOL realIsFake = DKIsFakeTabBarView(realTabBar)
        || (aweTabBar != nil && (UIView *)realTabBar != aweTabBar);
    UIView *snap = nil;
    SEL aweSnapSel = NSSelectorFromString(@"awe_snapshotImageViewAfterScreenUpdates:");
    if (aweTabBar && [aweTabBar respondsToSelector:aweSnapSel]) {
        snap = ((id (*)(id, SEL, BOOL))objc_msgSend)(aweTabBar, aweSnapSel, NO);
    }
    if (!snap && realTabBar && !realIsFake && [realTabBar respondsToSelector:aweSnapSel]) {
        snap = ((id (*)(id, SEL, BOOL))objc_msgSend)(realTabBar, aweSnapSel, NO);
    }
    if (!snap && aweTabBar) {
        BOOL wasLayerHidden = aweTabBar.layer.isHidden;
        BOOL wasViewHidden = aweTabBar.isHidden;
        if (wasLayerHidden) aweTabBar.layer.hidden = NO;
        if (wasViewHidden) aweTabBar.hidden = NO;
        snap = [aweTabBar snapshotViewAfterScreenUpdates:NO];
        if (wasViewHidden) aweTabBar.hidden = YES;
        if (wasLayerHidden) aweTabBar.layer.hidden = YES;
    }
    if (!snap && realTabBar && !realIsFake) {
        BOOL wasLayerHidden = realTabBar.layer.isHidden;
        if (wasLayerHidden) realTabBar.layer.hidden = NO;
        snap = [realTabBar snapshotViewAfterScreenUpdates:NO];
        if (wasLayerHidden) realTabBar.layer.hidden = YES;
    }
    if (!snap) return nil;

    UIView *metricBar = (aweTabBar && CGRectGetHeight(aweTabBar.bounds) >= 40.0) ? aweTabBar : realTabBar;
    CGFloat barH = metricBar ? CGRectGetHeight(metricBar.bounds) : 83.0;
    if (barH < 40.0) barH = 83.0;
    CGFloat listW = CGRectGetWidth(listView.bounds);
    CGFloat listH = CGRectGetHeight(listView.bounds);
    CGRect barFrameInList = CGRectMake(0.0, listH - barH, listW, barH);
    if (metricBar && metricBar.superview && listView.window && metricBar.window == listView.window) {
        CGRect converted = [listView convertRect:metricBar.bounds fromView:metricBar];
        if (isfinite(converted.origin.y) && converted.size.width > 100.0
            && converted.origin.y >= listH - barH - 40.0
            && converted.origin.y <= listH) {
            barFrameInList = CGRectMake(0.0, converted.origin.y, listW, barH);
        }
    }
    snap.frame = barFrameInList;
    snap.userInteractionEnabled = NO;
    snap.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    return snap;
}

static void DKSuppressLiveTabBarsNow(UITabBar *realTabBar, UIView *aweTabBar, UIView *tabGroupView) {
    if (realTabBar && !realTabBar.layer.hidden) {
        [realTabBar.layer removeAnimationForKey:@"opacity"];
        [realTabBar.layer removeAnimationForKey:@"position"];
        realTabBar.layer.hidden = YES;
    }
    if (aweTabBar && !aweTabBar.layer.hidden) {
        [aweTabBar.layer removeAnimationForKey:@"opacity"];
        [aweTabBar.layer removeAnimationForKey:@"position"];
        aweTabBar.layer.hidden = YES;
    }
    if (tabGroupView && !tabGroupView.layer.hidden) {
        [tabGroupView.layer removeAnimationForKey:@"opacity"];
        [tabGroupView.layer removeAnimationForKey:@"position"];
        tabGroupView.layer.hidden = YES;
    }
}

#pragma mark - Instant Mid-Flight Catch Pan Gesture Recognizer

@interface DKGeminiDirectTransitionDriver : NSObject <UIViewControllerAnimatedTransitioning, UIViewControllerInteractiveTransitioning, UIGestureRecognizerDelegate>
@property (nonatomic, assign) UINavigationControllerOperation operation;
@property (nonatomic, weak) UINavigationController *navigationController;
@property (nonatomic, weak, nullable) DKGeminiInteractivePopController *interactor;
@property (nonatomic, assign, readonly) BOOL isSettling;
@property (nonatomic, assign, readonly) BOOL isFinished;
- (void)updateInitialPopDragWithDeltaX:(CGFloat)dxSinceStart;
- (void)endInitialPopDragWithVelocityX:(CGFloat)velX cancelled:(BOOL)cancelled;
- (BOOL)canCatchTouchInFlight:(UITouch *)touch;
@end

@interface DKGeminiCatchPanGestureRecognizer : UIPanGestureRecognizer
@property (nonatomic, weak) DKGeminiDirectTransitionDriver *driver;
@end

@implementation DKGeminiCatchPanGestureRecognizer

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    DKGeminiDirectTransitionDriver *drv = self.driver;
    if (drv && drv.isSettling && !drv.isFinished && self.state == UIGestureRecognizerStatePossible) {
        UITouch *touch = touches.anyObject;
        if ([drv canCatchTouchInFlight:touch]) {
            // Zero-movement instant catch: touching the screen mid-transition stops the card dead under the finger!
            self.state = UIGestureRecognizerStateBegan;
        }
    }
}

@end

#pragma mark - Interactive Full-Width Horizontal Pop Controller

@interface DKGeminiInteractivePopController : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIViewController *attachedViewController;
@property (nonatomic, strong) UIPanGestureRecognizer *panGesture;
@property (nonatomic, assign) BOOL interactionInProgress;
@property (nonatomic, assign) CGPoint touchStartInWindow;
@end

@implementation DKGeminiInteractivePopController

- (instancetype)initWithViewController:(UIViewController *)viewController {
    self = [super init];
    if (self) {
        _attachedViewController = viewController;
        _panGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        _panGesture.delegate = self;
        _panGesture.maximumNumberOfTouches = 1;
        _panGesture.delaysTouchesBegan = NO;
        if (@available(iOS 13.4, *)) {
            _panGesture.allowedScrollTypesMask = UIScrollTypeMaskAll;
        }
        [viewController.view addGestureRecognizer:_panGesture];
    }
    return self;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer != _panGesture || !DKInteractionMotionEnabled()) return NO;
    if (gGeminiTransitionActiveCount > 0) return NO;
    UIViewController *vc = _attachedViewController;
    UINavigationController *nav = vc.navigationController;
    if (!vc || !nav || !DKIsMessageTabNavigationController(nav)) return NO;
    if (nav.topViewController != vc || nav.viewControllers.count <= 1) return NO;
    if (vc.presentedViewController != nil) return NO;

    UIWindow *win = vc.view.window;
    CGPoint winPt = win ? [touch locationInView:win] : [touch locationInView:vc.view];
    _touchStartInWindow = winPt;

    if (winPt.x <= 32.0) return YES;

    for (UIView *v = touch.view; v && v != vc.view; v = v.superview) {
        if ([v isKindOfClass:UISlider.class] || [v isKindOfClass:UISwitch.class]) return NO;
        NSString *cls = NSStringFromClass(v.class);
        if ([cls containsString:@"AudioInput"] || [cls containsString:@"VoiceRecord"]
            || [cls containsString:@"GroupZoneEntryBar"]) {
            return NO;
        }
        if ([v isKindOfClass:UIScrollView.class]) {
            UIScrollView *sv = (UIScrollView *)v;
            if (sv.scrollEnabled && (sv.contentSize.width > CGRectGetWidth(sv.bounds) + 4.0)
                && sv.contentOffset.x > 0.5) {
                return NO;
            }
        }
    }
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer != _panGesture || !DKInteractionMotionEnabled()) return NO;
    UIViewController *vc = _attachedViewController;
    UINavigationController *nav = vc.navigationController;
    if (!vc || !nav || !DKIsMessageTabNavigationController(nav)) return NO;
    if (nav.topViewController != vc || nav.viewControllers.count <= 1) return NO;
    if (nav.transitionCoordinator != nil || gGeminiTransitionActiveCount > 0) return NO;

    NSArray<UIViewController *> *stack = nav.viewControllers;
    UIViewController *underVC = stack.count >= 2 ? stack[stack.count - 2] : nil;
    if (!DKShouldUseGeminiMessageTransition(nav, UINavigationControllerOperationPop, vc, underVC)) {
        return NO;
    }

    UIView *refView = vc.view.window ?: vc.view;
    CGPoint vel = [_panGesture velocityInView:refView];
    CGFloat width = CGRectGetWidth(refView.bounds);
    return DKGeminiPanShouldBegin((double)vel.x, (double)vel.y, (double)_touchStartInWindow.x, (double)width) != 0;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if (gestureRecognizer != _panGesture || !DKInteractionMotionEnabled()) return NO;
    UIViewController *vc = _attachedViewController;
    UINavigationController *nav = vc.navigationController;
    if (!vc || !nav || !DKIsMessageTabNavigationController(nav) || nav.topViewController != vc) return NO;
    if (otherGestureRecognizer == nav.interactivePopGestureRecognizer
        || otherGestureRecognizer.view == nav.view) {
        return YES;
    }
    if ([otherGestureRecognizer.view isKindOfClass:UIScrollView.class]
        && [otherGestureRecognizer isKindOfClass:UIPanGestureRecognizer.class]) {
        UIScrollView *sv = (UIScrollView *)otherGestureRecognizer.view;
        if (sv.contentSize.width <= CGRectGetWidth(sv.bounds) + 4.0) {
            return YES;
        }
    }
    return NO;
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIViewController *vc = _attachedViewController;
    UIView *hostView = vc.view.window ?: vc.view;
    if (!hostView) return;
    CGPoint trans = [pan translationInView:hostView];
    CGPoint vel = [pan velocityInView:hostView];

    switch (pan.state) {
        case UIGestureRecognizerStateBegan: {
            UINavigationController *nav = vc.navigationController;
            if (!nav || nav.topViewController != vc || nav.viewControllers.count <= 1
                || nav.transitionCoordinator || gGeminiTransitionActiveCount > 0) {
                return;
            }
            _interactionInProgress = YES;
            gActiveGeminiInteractor = self;
            [nav popViewControllerAnimated:YES];
            [gActiveGeminiDriver updateInitialPopDragWithDeltaX:trans.x];
            break;
        }
        case UIGestureRecognizerStateChanged: {
            if (!_interactionInProgress) return;
            [gActiveGeminiDriver updateInitialPopDragWithDeltaX:trans.x];
            break;
        }
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled: {
            if (!_interactionInProgress) return;
            _interactionInProgress = NO;
            if (gActiveGeminiInteractor == self) gActiveGeminiInteractor = nil;
            BOOL cancelled = (pan.state == UIGestureRecognizerStateCancelled);
            [gActiveGeminiDriver endInitialPopDragWithVelocityX:vel.x cancelled:cancelled];
            break;
        }
        default:
            break;
    }
}

@end

static void DKAttachGeminiInteractivePopIfNeeded(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    if (DKIsMessageListRootController(vc) || DKControllerExcludedFromGeminiTransition(vc)) return;
    UINavigationController *nav = vc.navigationController;
    if (!nav || !DKIsMessageTabNavigationController(nav) || nav.viewControllers.firstObject == vc) return;
    DKGeminiInteractivePopController *existing = objc_getAssociatedObject(vc, &kDKGeminiInteractiveControllerKey);
    if (existing && existing.panGesture.view == vc.view) return;
    DKGeminiInteractivePopController *controller = [[DKGeminiInteractivePopController alloc] initWithViewController:vc];
    objc_setAssociatedObject(vc, &kDKGeminiInteractiveControllerKey, controller, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#pragma mark - 120Hz Direct Finger-Locked & Mid-Flight Catchable Transition Driver

@implementation DKGeminiDirectTransitionDriver {
    id<UIViewControllerContextTransitioning> _transitionContext;
    BOOL _isPush;
    BOOL _started;
    BOOL _isFinished;
    BOOL _isDragging;
    BOOL _isSettling;
    BOOL _managesBottomBar;

    CGFloat _width;
    CGRect _bounds;
    CGRect _toFinalFrame;

    UIViewController *_fromVC;
    UIViewController *_toVC;
    UIView *_fromView;
    UIView *_toView;
    UIView *_listView;
    UIView *_chatView;
    UIView *_backdropView;
    UIView *_listScrimView;
    UIView *_chatShadowView;
    UIView *_dockReplica;
    CGPoint _dockAnchorInList;

    UITabBar *_realTabBar;
    UIView *_aweTabBar;
    UIView *_tabGroupView;
    BOOL _realTabBarIsFake;
    BOOL _savedRealTabBarLayerHidden;
    BOOL _savedTabGroupLayerHidden;

    CGFloat _savedListRadius;
    BOOL _savedListMasks;
    CALayerCornerCurve _savedListCurve;
    CGFloat _savedChatRadius;
    BOOL _savedChatMasks;
    CALayerCornerCurve _savedChatCurve;

    double _currentU;
    double _velU;
    double _targetU;
    double _uAtGrab;
    CGFloat _catchAnchorX;

    CADisplayLink *_displayLink;
    CFTimeInterval _lastTickTime;
    DKGeminiCatchPanGestureRecognizer *_catchPan;
    id _resignObserver;
}

- (BOOL)isSettling {
    return _isSettling;
}

- (BOOL)isFinished {
    return _isFinished;
}

- (NSTimeInterval)transitionDuration:(__unused id<UIViewControllerContextTransitioning>)transitionContext {
    return DK_GEMINI_TRANSITION_DUR;
}

- (BOOL)wantsInteractiveStart {
    return _interactor != nil && _interactor.interactionInProgress;
}

- (void)animateTransition:(id<UIViewControllerContextTransitioning>)transitionContext {
    [self beginTransitionWithContext:transitionContext interactiveMode:NO];
}

- (void)startInteractiveTransition:(id<UIViewControllerContextTransitioning>)transitionContext {
    [self beginTransitionWithContext:transitionContext interactiveMode:YES];
}

- (void)beginTransitionWithContext:(id<UIViewControllerContextTransitioning>)transitionContext
                   interactiveMode:(BOOL)interactiveMode {
    if (_started) return;
    _started = YES;
    _transitionContext = transitionContext;

    UIView *containerView = transitionContext.containerView;
    _fromVC = [transitionContext viewControllerForKey:UITransitionContextFromViewControllerKey];
    _toVC = [transitionContext viewControllerForKey:UITransitionContextToViewControllerKey];
    _fromView = [transitionContext viewForKey:UITransitionContextFromViewKey] ?: _fromVC.view;
    _toView = [transitionContext viewForKey:UITransitionContextToViewKey] ?: _toVC.view;

    if (!containerView || !_fromVC || !_toVC || !_fromView || !_toView) {
        _isFinished = YES;
        [transitionContext completeTransition:![transitionContext transitionWasCancelled]];
        return;
    }

    _isPush = (_operation == UINavigationControllerOperationPush);
    UIViewController *listVC = _isPush ? _fromVC : _toVC;
    UIViewController *chatVC = _isPush ? _toVC : _fromVC;
    _listView = _isPush ? _fromView : _toView;
    _chatView = _isPush ? _toView : _fromView;

    _bounds = containerView.bounds;
    _width = MAX(1.0, CGRectGetWidth(_bounds));
    _toFinalFrame = [transitionContext finalFrameForViewController:_toVC];
    if (CGRectIsEmpty(_toFinalFrame)) _toFinalFrame = _bounds;

    _savedListRadius = _listView.layer.cornerRadius;
    _savedListMasks = _listView.layer.masksToBounds;
    _savedListCurve = _listView.layer.cornerCurve;

    _savedChatRadius = _chatView.layer.cornerRadius;
    _savedChatMasks = _chatView.layer.masksToBounds;
    _savedChatCurve = _chatView.layer.cornerCurve;

    UITabBarController *tbc = _navigationController.tabBarController ?: listVC.tabBarController;
    _realTabBar = tbc.tabBar;
    _aweTabBar = DKFindDouyinNormalModeTabBar(tbc);
    _tabGroupView = DKFindFloatingTabBarGroupView(_realTabBar);
    _realTabBarIsFake = DKIsFakeTabBarView(_realTabBar)
        || (_aweTabBar != nil && (UIView *)_realTabBar != _aweTabBar);
    _savedRealTabBarLayerHidden = _realTabBar ? _realTabBar.layer.isHidden : YES;
    NSNumber *groupHidden = objc_getAssociatedObject(listVC, &kDKGeminiListGroupHiddenKey);
    _savedTabGroupLayerHidden = groupHidden ? groupHidden.boolValue : _tabGroupView.layer.hidden;
    _managesBottomBar = (!listVC.hidesBottomBarWhenPushed
                         && chatVC.hidesBottomBarWhenPushed
                         && (_realTabBar != nil || _aweTabBar != nil));

    gGeminiTransitionActiveCount++;
    if (_managesBottomBar) {
        gGeminiBottomBarSuppressedCount++;
    }
    gActiveGeminiDriver = self;

    [UIView performWithoutAnimation:^{
        [CATransaction begin];
        [CATransaction setDisableActions:YES];

        if (!DKAppearanceFollowsDouyin() && _isPush) {
            DKInsSyncNativeSystemTheme(_toView, YES);
        }

        _listView.transform = CGAffineTransformIdentity;
        _chatView.transform = CGAffineTransformIdentity;

        if (_isPush) {
            _chatView.frame = _toFinalFrame;
        } else {
            _listView.frame = _toFinalFrame;
        }

        _backdropView = [[UIView alloc] initWithFrame:_bounds];
        _backdropView.userInteractionEnabled = NO;
        _backdropView.backgroundColor = UIColor.blackColor;
        _backdropView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [containerView insertSubview:_backdropView atIndex:0];

        if (_listView.superview != containerView) {
            [containerView insertSubview:_listView aboveSubview:_backdropView];
        } else {
            [containerView sendSubviewToBack:_listView];
            [containerView sendSubviewToBack:_backdropView];
        }

        if (_managesBottomBar) {
            if (!DKListViewAlreadyContainsDockReplica(_listView)) {
                UIView *snap = objc_getAssociatedObject(listVC, &kDKGeminiListDockSnapshotKey);
                if (!snap) snap = DKBuildDockReplicaForListView(_realTabBar, _aweTabBar, _listView);
                if (snap) {
                    // Rounded clipping on the list changes the glass compositor's
                    // backdrop. Keep the dock above the list, under the same scrim.
                    _dockAnchorInList = snap.center;
                    snap.center = [_listView convertPoint:_dockAnchorInList toView:containerView];
                    [containerView insertSubview:snap aboveSubview:_listView];
                    _dockReplica = snap;
                }
            }
            DKSuppressLiveTabBarsNow(_realTabBar, _aweTabBar, _tabGroupView);
        }

        _listScrimView = [[UIView alloc] initWithFrame:_listView.frame];
        _listScrimView.userInteractionEnabled = NO;
        _listScrimView.backgroundColor = UIColor.blackColor;
        _listScrimView.layer.cornerCurve = kCACornerCurveContinuous;
        _listScrimView.layer.masksToBounds = YES;
        [containerView insertSubview:_listScrimView aboveSubview:_dockReplica ?: _listView];

        _chatShadowView = [[UIView alloc] initWithFrame:_chatView.frame];
        _chatShadowView.userInteractionEnabled = NO;
        _chatShadowView.backgroundColor = UIColor.clearColor;
        _chatShadowView.layer.shadowColor = UIColor.blackColor.CGColor;
        _chatShadowView.layer.shadowOffset = CGSizeMake(-8.0, 0.0);
        _chatShadowView.layer.shadowRadius = 22.0;
        _chatShadowView.layer.shadowOpacity = 0.20f;
        _chatShadowView.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_chatShadowView.bounds
                                                                      cornerRadius:(CGFloat)DK_GEMINI_BEZEL_RADIUS].CGPath;
        [containerView insertSubview:_chatShadowView aboveSubview:_listScrimView];

        if (_chatView.superview != containerView) {
            [containerView addSubview:_chatView];
        } else {
            [containerView bringSubviewToFront:_chatView];
        }

        [_toView setNeedsLayout];
        [_toView layoutIfNeeded];

        _listView.layer.cornerCurve = kCACornerCurveContinuous;
        _listView.layer.masksToBounds = YES;
        _chatView.layer.cornerCurve = kCACornerCurveContinuous;
        _chatView.layer.cornerRadius = (CGFloat)DK_GEMINI_BEZEL_RADIUS;
        _chatView.layer.masksToBounds = YES;

        _currentU = _isPush ? 0.0 : 1.0;
        [self applyPoseForCoverage:_currentU updateContext:NO];

        [CATransaction commit];
    }];

    if (_managesBottomBar) {
        __weak UITabBar *weakReal = _realTabBar;
        __weak UIView *weakAwe = _aweTabBar;
        __weak UIView *weakGroup = _tabGroupView;
        CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
            if (gGeminiBottomBarSuppressedCount <= 0) return;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            DKSuppressLiveTabBarsNow(weakReal, weakAwe, weakGroup);
            [CATransaction commit];
        });
        CFRunLoopWakeUp(CFRunLoopGetMain());
    }

    // Attach instant catch/stop/scrub gesture onto containerView so the transition can be caught,
    // frozen, reversed, sped up, or slowed down at ANY millisecond mid-flight!
    if (interactiveMode) {
        _catchPan = [[DKGeminiCatchPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleCatchPan:)];
        _catchPan.driver = self;
        _catchPan.delegate = self;
        _catchPan.maximumNumberOfTouches = 1;
        _catchPan.delaysTouchesBegan = NO;
        _catchPan.cancelsTouchesInView = YES;
        if (@available(iOS 13.4, *)) {
            _catchPan.allowedScrollTypesMask = UIScrollTypeMaskAll;
        }
        [containerView addGestureRecognizer:_catchPan];
    }

    __weak typeof(self) weakSelf = self;
    _resignObserver = [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification
                                                                      object:nil
                                                                       queue:NSOperationQueue.mainQueue
                                                                  usingBlock:^(__unused NSNotification *note) {
        [weakSelf forceImmediateSettlement];
    }];

    BOOL gestureInitiatedPop = (!_isPush && _interactor != nil && _interactor.interactionInProgress);
    if (gestureInitiatedPop) {
        _isDragging = YES;
        _isSettling = NO;
        _uAtGrab = 1.0;
        CGFloat dx = [_interactor.panGesture translationInView:containerView.window ?: containerView].x;
        [self updateInitialPopDragWithDeltaX:dx];
        _velU = 0.0;
        _targetU = 0.0;
    } else {
        _isDragging = NO;
        _isSettling = YES;
        _targetU = _isPush ? 1.0 : 0.0;
        _velU = _isPush ? DK_GEMINI_TAP_INIT_VEL : -DK_GEMINI_TAP_INIT_VEL;
        [self ensureDisplayLinkRunning];
    }
}

- (void)applyPoseForCoverage:(double)u updateContext:(BOOL)updateContext {
    double clamped = DKGeminiClamp01(u);
    _currentU = clamped;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    if (_managesBottomBar) {
        DKSuppressLiveTabBarsNow(_realTabBar, _aweTabBar, _tabGroupView);
    }

    CGAffineTransform listXf = DKGeminiListRecessedTransform(clamped, _width);
    CGFloat listRad = (CGFloat)DKGeminiListCornerRadius(clamped);
    CGFloat scrimAlpha = (CGFloat)DKGeminiListScrimAlpha(clamped);
    CGFloat chatTx = (CGFloat)DKGeminiChatTranslationX(clamped, (double)_width);
    CGAffineTransform chatXf = CGAffineTransformMakeTranslation(chatTx, 0.0);
    CGFloat shadowAlpha = (CGFloat)(clamped <= 0.002 ? 0.0 : (clamped < 0.12 ? (clamped / 0.12) : 1.0));

    _listView.transform = listXf;
    _listView.layer.cornerRadius = listRad;
    if (_dockReplica) {
        _dockReplica.transform = CGAffineTransformMakeScale(listXf.a, listXf.d);
        _dockReplica.center = [_listView convertPoint:_dockAnchorInList toView:_dockReplica.superview];
    }
    _listScrimView.transform = listXf;
    _listScrimView.layer.cornerRadius = listRad;
    _listScrimView.alpha = scrimAlpha;

    _chatView.transform = chatXf;
    _chatShadowView.transform = chatXf;
    _chatShadowView.alpha = shadowAlpha;

    [CATransaction commit];

    if (updateContext && _transitionContext.isInteractive) {
        CGFloat pct = (CGFloat)(_isPush ? clamped : (1.0 - clamped));
        if (pct < 0.0005) pct = 0.0005;
        if (pct > 0.9995) pct = 0.9995;
        [_transitionContext updateInteractiveTransition:pct];
    }
}

#pragma mark - Initial Gesture Pop Input

- (void)updateInitialPopDragWithDeltaX:(CGFloat)dxSinceStart {
    if (_isFinished || !_isDragging) return;
    double nextU = DKGeminiDragCoverage(_uAtGrab, (double)dxSinceStart, (double)_width);
    [self applyPoseForCoverage:nextU updateContext:YES];
}

- (void)endInitialPopDragWithVelocityX:(CGFloat)velX cancelled:(BOOL)cancelled {
    if (_isFinished || !_isDragging) return;
    _isDragging = NO;
    int finishToChat = cancelled ? 1 : DKGeminiShouldFinishToChat(_currentU, (double)velX, (double)_width);
    _targetU = finishToChat ? 1.0 : 0.0;
    _velU = DKGeminiVelocityUFromPanVelocityX((double)velX, (double)_width);
    _isSettling = YES;
    [self ensureDisplayLinkRunning];
}

#pragma mark - Mid-Flight Catch, Stop, Reverse & Speed Control

- (BOOL)canCatchTouchInFlight:(UITouch *)touch {
    if (!_isSettling || _isFinished || !touch) return NO;
    // Allow catching at any in-flight pose so the user can freeze, scrub, reverse, speed up, or slow down freely.
    return (_currentU > 0.008 && _currentU < 0.992);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer != _catchPan) return YES;
    return [self canCatchTouchInFlight:touch];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer != _catchPan) return YES;
    return (_isSettling && !_isFinished);
}

- (void)handleCatchPan:(DKGeminiCatchPanGestureRecognizer *)pan {
    if (_isFinished) return;
    UIView *host = _transitionContext.containerView.window ?: _transitionContext.containerView;
    if (!host) return;
    CGPoint trans = [pan translationInView:host];
    CGPoint vel = [pan velocityInView:host];

    switch (pan.state) {
        case UIGestureRecognizerStateBegan: {
            // Stop spring dead in its tracks at the exact current subpixel pose!
            _isSettling = NO;
            _isDragging = YES;
            _velU = 0.0;
            _uAtGrab = _currentU;
            _catchAnchorX = trans.x;
            [self stopDisplayLink];
            [self applyPoseForCoverage:_currentU updateContext:YES];
            break;
        }
        case UIGestureRecognizerStateChanged: {
            if (!_isDragging) return;
            double nextU = DKGeminiDragCoverage(_uAtGrab, (double)(trans.x - _catchAnchorX), (double)_width);
            [self applyPoseForCoverage:nextU updateContext:YES];
            break;
        }
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled: {
            if (!_isDragging) return;
            _isDragging = NO;
            BOOL sysCancel = (pan.state == UIGestureRecognizerStateCancelled);
            int finishToChat = sysCancel ? (_isPush ? 0 : 1)
                                         : DKGeminiShouldFinishToChat(_currentU, (double)vel.x, (double)_width);
            _targetU = finishToChat ? 1.0 : 0.0;
            _velU = DKGeminiVelocityUFromPanVelocityX((double)vel.x, (double)_width);
            _isSettling = YES;
            [self ensureDisplayLinkRunning];
            break;
        }
        default:
            break;
    }
}

#pragma mark - 120Hz ProMotion Spring Driver & Clean Completion

- (void)ensureDisplayLinkRunning {
    if (_isFinished) return;
    _lastTickTime = CACurrentMediaTime();
    if (!_displayLink) {
        _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(onDisplayLinkTick:)];
        if (@available(iOS 15.0, *)) {
            _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(80.0f, 120.0f, 120.0f);
        }
        [_displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    } else {
        _displayLink.paused = NO;
    }
}

- (void)stopDisplayLink {
    if (_displayLink) {
        [_displayLink invalidate];
        _displayLink = nil;
    }
    _lastTickTime = 0.0;
}

- (void)onDisplayLinkTick:(CADisplayLink *)link {
    if (_isFinished || _isDragging || !_isSettling) return;
    if (!_transitionContext.containerView.window) {
        [self forceImmediateSettlement];
        return;
    }
    CFTimeInterval now = link.targetTimestamp;
    CFTimeInterval dt = (_lastTickTime > 0.0) ? (now - _lastTickTime) : (1.0 / 120.0);
    _lastTickTime = now;

    int settled = DKGeminiStepCriticallyDampedSpring(&_currentU, &_velU, _targetU, DK_GEMINI_SPRING_OMEGA, (double)dt);
    [self applyPoseForCoverage:_currentU updateContext:YES];
    if (settled) {
        [self finalizeTransitionAtTarget:_targetU];
    }
}

- (void)forceImmediateSettlement {
    if (_isFinished) return;
    double goal = _isDragging ? (DKGeminiShouldFinishToChat(_currentU, 0.0, (double)_width) ? 1.0 : 0.0) : _targetU;
    _isDragging = NO;
    [self finalizeTransitionAtTarget:goal];
}

- (void)finalizeTransitionAtTarget:(double)finalU {
    if (_isFinished) return;
    _isFinished = YES;
    _isSettling = NO;
    _isDragging = NO;
    [self stopDisplayLink];

    if (_resignObserver) {
        [NSNotificationCenter.defaultCenter removeObserver:_resignObserver];
        _resignObserver = nil;
    }
    if (_catchPan) {
        [_catchPan.view removeGestureRecognizer:_catchPan];
        _catchPan = nil;
    }
    if (gActiveGeminiDriver == self) {
        gActiveGeminiDriver = nil;
    }

    BOOL landedOnChat = (finalU >= 0.5);
    BOOL didCancel = _isPush ? !landedOnChat : landedOnChat;

    // Crucial exit-flash prevention: when the chat view is going away (!landedOnChat),
    // hide its layer and remove it from the container BEFORE resetting its transform back to
    // identity; otherwise CoreAnimation renders one full-screen frame of the chat view on top
    // of the message list before UIKit removes _fromView inside completeTransition:.
    BOOL savedChatHidden = _chatView.isHidden;
    BOOL savedChatLayerHidden = _chatView.layer.isHidden;
    BOOL hideOutgoingChatBeforeReset = !landedOnChat && (_chatView != nil);

    if (_transitionContext.isInteractive) {
        if (didCancel) {
            [_transitionContext cancelInteractiveTransition];
        } else {
            [_transitionContext finishInteractiveTransition];
        }
    }


    [UIView performWithoutAnimation:^{
        [CATransaction begin];
        [CATransaction setDisableActions:YES];

        [_backdropView removeFromSuperview];
        [_listScrimView removeFromSuperview];
        [_chatShadowView removeFromSuperview];

        _listView.transform = CGAffineTransformIdentity;
        _listView.layer.cornerRadius = _savedListRadius;
        _listView.layer.masksToBounds = _savedListMasks;
        _listView.layer.cornerCurve = _savedListCurve;

        if (hideOutgoingChatBeforeReset) {
            _chatView.hidden = YES;
            _chatView.layer.hidden = YES;
            if (_chatView.superview == _transitionContext.containerView && _chatView != _listView) {
                [_chatView removeFromSuperview];
            }
        } else {
            _chatView.transform = CGAffineTransformIdentity;
            _chatView.layer.cornerRadius = _savedChatRadius;
            _chatView.layer.masksToBounds = _savedChatMasks;
            _chatView.layer.cornerCurve = _savedChatCurve;
        }

        if (didCancel) {
            if (_toView.superview == _transitionContext.containerView && _toView != _fromView) {
                [_toView removeFromSuperview];
            }
            _fromView.frame = _bounds;
        } else {
            _toView.frame = _toFinalFrame;
        }

        [CATransaction commit];
    }];

    [_transitionContext completeTransition:!didCancel];

    if (hideOutgoingChatBeforeReset) {
        [UIView performWithoutAnimation:^{
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            _chatView.transform = CGAffineTransformIdentity;
            _chatView.layer.cornerRadius = _savedChatRadius;
            _chatView.layer.masksToBounds = _savedChatMasks;
            _chatView.layer.cornerCurve = _savedChatCurve;
            _chatView.hidden = savedChatHidden;
            _chatView.layer.hidden = savedChatLayerHidden;
            [CATransaction commit];
        }];
    }

    [UIView performWithoutAnimation:^{
        [CATransaction begin];
        [CATransaction setDisableActions:YES];

        if (gGeminiTransitionActiveCount > 0) gGeminiTransitionActiveCount--;
        if (_managesBottomBar && gGeminiBottomBarSuppressedCount > 0) gGeminiBottomBarSuppressedCount--;
        UIViewController *finalTop = (!didCancel ? _toVC : _fromVC);
        BOOL shouldShowBar = !finalTop.hidesBottomBarWhenPushed;
        if (_managesBottomBar) {
            if (shouldShowBar) {
                if (_realTabBar) {
                    [_realTabBar.layer removeAnimationForKey:@"opacity"];
                    [_realTabBar.layer removeAnimationForKey:@"position"];
                    if (_realTabBarIsFake) {
                        // AWEFakeTabBar is created hidden on iOS 26/27 and has no Liquid Glass platter backdrop;
                        // unhiding its layer permanently leaks a misaligned black _UILiquidLensView pill behind AWENormalModeTabBar!
                        _realTabBar.layer.hidden = YES;
                    } else {
                        _realTabBar.hidden = NO;
                        _realTabBar.alpha = 1.0;
                        _realTabBar.layer.hidden = _savedRealTabBarLayerHidden;
                    }
                }
                if (_aweTabBar) {
                    [_aweTabBar.layer removeAnimationForKey:@"opacity"];
                    [_aweTabBar.layer removeAnimationForKey:@"position"];
                    _aweTabBar.hidden = NO;
                    _aweTabBar.alpha = 1.0;
                    _aweTabBar.layer.hidden = NO;
                }
                if (_tabGroupView) {
                    _tabGroupView.layer.hidden = _savedTabGroupLayerHidden;
                }
                if (DKInstagramBottomDockActive()) {
                    DKInstagramDockSyncSelection();
                }
                DKTabBarBackdropSetNeedsUpdate();
            } else {
                if (_realTabBar) {
                    if (!_realTabBarIsFake) {
                        _realTabBar.hidden = YES;
                    }
                    _realTabBar.layer.hidden = YES;
                }
                if (_aweTabBar) {
                    _aweTabBar.hidden = YES;
                    _aweTabBar.layer.hidden = YES;
                }
                if (_tabGroupView) {
                    _tabGroupView.layer.hidden = YES;
                }
            }
        }
        // Exchange the already-composited list dock for the live bar in the same transaction.
        [_dockReplica removeFromSuperview];
        if (!landedOnChat) {
            UIViewController *listVC = _isPush ? _fromVC : _toVC;
            objc_setAssociatedObject(listVC, &kDKGeminiListDockSnapshotKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(listVC, &kDKGeminiListGroupHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (landedOnChat) {
            UIViewController *chatDest = _isPush ? _toVC : _fromVC;
            DKAttachGeminiInteractivePopIfNeeded(chatDest);
        }

        [CATransaction commit];
    }];
}

- (void)animationEnded:(__unused BOOL)transitionCompleted {
    [self stopDisplayLink];
    _transitionContext = nil;
}

- (void)dealloc {
    [self stopDisplayLink];
    if (_resignObserver) {
        [NSNotificationCenter.defaultCenter removeObserver:_resignObserver];
        _resignObserver = nil;
    }
}

@end

#pragma mark - Per-Instance Message-Only Navigation Delegate Proxy (Zero Global Class Mutation)

static BOOL DKIMPBelongsToImageSubstring(IMP imp, const char *substr) {
    if (!imp || !substr) return NO;
    Dl_info info;
    if (!dladdr((const void *)imp, &info) || !info.dli_fname) return NO;
    return strstr(info.dli_fname, substr) != NULL;
}

static void DKCallUIKitDirectSetDelegate(UINavigationController *nav,
                                         id<UINavigationControllerDelegate> delegate) {
    if (!nav || !gUIKitNavSetDelegateIMP) return;
    ((void (*)(id, SEL, id))gUIKitNavSetDelegateIMP)(nav, @selector(setDelegate:), delegate);
}

@interface DKGeminiNavDelegateProxy : NSObject <UINavigationControllerDelegate>
@property (nonatomic, weak, nullable) id<UINavigationControllerDelegate> targetDelegate;
@property (nonatomic, weak) UINavigationController *ownerNavigationController;
@end

@implementation DKGeminiNavDelegateProxy {
    BOOL _inRespondsQuery;
    BOOL _inConformsQuery;
    BOOL _inForwardingTarget;
    BOOL _inMethodSignature;
    BOOL _inForwardInvocation;
    BOOL _inTransitionQuery;
}

- (void)setTargetDelegate:(id<UINavigationControllerDelegate>)targetDelegate {
    id candidate = targetDelegate;
    int hops = 0;
    while (candidate && [candidate isKindOfClass:DKGeminiNavDelegateProxy.class] && hops < 8) {
        candidate = ((DKGeminiNavDelegateProxy *)candidate).targetDelegate;
        hops++;
    }
    if (candidate == self || [candidate isKindOfClass:DKGeminiNavDelegateProxy.class]) {
        _targetDelegate = nil;
        return;
    }
    _targetDelegate = candidate;
}

- (BOOL)respondsToSelector:(SEL)aSelector {
    if ([super respondsToSelector:aSelector]) return YES;
    if (_inRespondsQuery) return NO;
    id target = _targetDelegate;
    if (!target || target == self) return NO;
    _inRespondsQuery = YES;
    BOOL result = [target respondsToSelector:aSelector];
    _inRespondsQuery = NO;
    return result;
}

- (BOOL)conformsToProtocol:(Protocol *)aProtocol {
    if ([super conformsToProtocol:aProtocol]) return YES;
    if (_inConformsQuery) return NO;
    id target = _targetDelegate;
    if (!target || target == self) return NO;
    _inConformsQuery = YES;
    BOOL result = [target conformsToProtocol:aProtocol];
    _inConformsQuery = NO;
    return result;
}

- (id)forwardingTargetForSelector:(SEL)aSelector {
    if (_inForwardingTarget) return nil;
    id target = _targetDelegate;
    if (target && target != self) {
        _inForwardingTarget = YES;
        BOOL responds = [target respondsToSelector:aSelector];
        _inForwardingTarget = NO;
        if (responds) {
            return target;
        }
    }
    return [super forwardingTargetForSelector:aSelector];
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector {
    NSMethodSignature *sig = [super methodSignatureForSelector:aSelector];
    if (!sig && !_inMethodSignature) {
        id target = _targetDelegate;
        if (target && target != self) {
            _inMethodSignature = YES;
            sig = [target methodSignatureForSelector:aSelector];
            _inMethodSignature = NO;
        }
    }
    if (!sig) {
        sig = [NSMethodSignature signatureWithObjCTypes:"v@:"];
    }
    return sig;
}

- (void)forwardInvocation:(NSInvocation *)anInvocation {
    if (_inForwardInvocation) return;
    id target = _targetDelegate;
    if (target && target != self) {
        _inForwardInvocation = YES;
        if ([target respondsToSelector:anInvocation.selector]) {
            [anInvocation invokeWithTarget:target];
        }
        _inForwardInvocation = NO;
    }
}

- (nullable id<UIViewControllerAnimatedTransitioning>)navigationController:(UINavigationController *)navigationController
                                           animationControllerForOperation:(UINavigationControllerOperation)operation
                                                        fromViewController:(UIViewController *)fromVC
                                                          toViewController:(UIViewController *)toVC {
    if (DKShouldUseGeminiMessageTransition(navigationController, operation, fromVC, toVC)) {
        DKGeminiDirectTransitionDriver *driver = [[DKGeminiDirectTransitionDriver alloc] init];
        driver.operation = operation;
        driver.navigationController = navigationController;
        if (operation == UINavigationControllerOperationPop
            && gActiveGeminiInteractor != nil
            && gActiveGeminiInteractor.interactionInProgress
            && gActiveGeminiInteractor.attachedViewController == fromVC) {
            driver.interactor = gActiveGeminiInteractor;
        }
        return driver;
    }
    if (_inTransitionQuery) return nil;
    id<UINavigationControllerDelegate> target = _targetDelegate;
    SEL sel = @selector(navigationController:animationControllerForOperation:fromViewController:toViewController:);
    if (target && target != self) {
        _inTransitionQuery = YES;
        id<UIViewControllerAnimatedTransitioning> result = nil;
        if ([target respondsToSelector:sel]) {
            result = [target navigationController:navigationController
                  animationControllerForOperation:operation
                               fromViewController:fromVC
                                 toViewController:toVC];
        }
        _inTransitionQuery = NO;
        return result;
    }
    return nil;
}

- (nullable id<UIViewControllerInteractiveTransitioning>)navigationController:(UINavigationController *)navigationController
                                  interactionControllerForAnimationController:(id<UIViewControllerAnimatedTransitioning>)animationController {
    if ([animationController isKindOfClass:DKGeminiDirectTransitionDriver.class]) {
        return (id<UIViewControllerInteractiveTransitioning>)animationController;
    }
    if (_inTransitionQuery) return nil;
    id<UINavigationControllerDelegate> target = _targetDelegate;
    SEL sel = @selector(navigationController:interactionControllerForAnimationController:);
    if (target && target != self) {
        _inTransitionQuery = YES;
        id<UIViewControllerInteractiveTransitioning> result = nil;
        if ([target respondsToSelector:sel]) {
            result = [target navigationController:navigationController
      interactionControllerForAnimationController:animationController];
        }
        _inTransitionQuery = NO;
        return result;
    }
    return nil;
}

@end

static void DKEnsureGeminiNavDelegateForNavigationController(UINavigationController *nav) {
    if (!nav || !NSThread.isMainThread || !DKInteractionMotionEnabled()) return;
    // Strictly isolate to the Message tab's dedicated UINavigationController ONLY;
    // NEVER touch Home/Search, Friends, or Profile navigation controllers or shared proxy classes!
    if (!DKIsMessageTabNavigationController(nav)) return;

    id current = nav.delegate;
    if ([current isKindOfClass:DKGeminiNavDelegateProxy.class]) {
        return;
    }
    if (!current) {
        SEL proxySel = NSSelectorFromString(@"transition_navigationProxyDelegate");
        if ([nav respondsToSelector:proxySel]) {
            id candidate = ((id (*)(id, SEL))objc_msgSend)(nav, proxySel);
            if (candidate && ![candidate isKindOfClass:DKGeminiNavDelegateProxy.class]) {
                current = candidate;
            }
        }
    }
    DKGeminiNavDelegateProxy *proxy = objc_getAssociatedObject(nav, &kDKGeminiNavProxyKey);
    if (!proxy) {
        proxy = [[DKGeminiNavDelegateProxy alloc] init];
        proxy.ownerNavigationController = nav;
        objc_setAssociatedObject(nav, &kDKGeminiNavProxyKey, proxy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (current != proxy) {
        proxy.targetDelegate = current;
        // Write directly to UIKitCore's real -[UINavigationController setDelegate:], completely bypassing
        // AwemeCore's swizzled transition_setDelegate: so AWETransitionManager NEVER wraps our proxy in a cycle.
        DKCallUIKitDirectSetDelegate(nav, proxy);
    }
}

#pragma mark - Navigation, TabBar Suppression & Message Controller Hooks

@interface UINavigationController (DKGeminiAwemeTransition)
- (void)transition_setDelegate:(id<UINavigationControllerDelegate>)delegate;
@end

%group DKGeminiNavHooks

%hook UINavigationController

- (void)setDelegate:(id<UINavigationControllerDelegate>)delegate {
    if (!DKIsMessageTabNavigationController(self)) {
        %orig(delegate);
        return;
    }
    if (gAwemeTransitionSwizzledAtLoad) {
        // Load Order 2: %orig is AwemeCore's transition_setDelegate:.
        // NEVER forward DKGeminiNavDelegateProxy into AwemeCore, or AWETransitionManager will form a cycle!
        if ([delegate isKindOfClass:DKGeminiNavDelegateProxy.class]) {
            DKCallUIKitDirectSetDelegate(self, delegate);
            return;
        }
        %orig(delegate);
        DKGeminiNavDelegateProxy *proxy = objc_getAssociatedObject(self, &kDKGeminiNavProxyKey);
        if (proxy && DKInteractionMotionEnabled()) {
            id installed = self.delegate;
            if (installed && installed != proxy) {
                proxy.targetDelegate = installed;
                DKCallUIKitDirectSetDelegate(self, proxy);
            }
        }
        return;
    }
    // Load Order 1: %orig is UIKitCore's real -[UINavigationController setDelegate:].
    if (delegate && ![delegate isKindOfClass:DKGeminiNavDelegateProxy.class]) {
        DKGeminiNavDelegateProxy *proxy = objc_getAssociatedObject(self, &kDKGeminiNavProxyKey);
        if (proxy && DKInteractionMotionEnabled()) {
            proxy.targetDelegate = delegate;
            %orig(proxy);
            return;
        }
    }
    %orig(delegate);
}

- (void)pushViewController:(UIViewController *)viewController animated:(BOOL)animated {
    if (animated && DKInteractionMotionEnabled() && DKIsMessageTabNavigationController(self)) {
        UIViewController *list = self.topViewController;
        if (DKIsMessageListRootController(list) && list.viewIfLoaded.window
            && DKShouldUseGeminiMessageTransition(self, UINavigationControllerOperationPush, list, viewController)) {
            UITabBar *real = self.tabBarController.tabBar;
            UIView *bar = DKFindDouyinNormalModeTabBar(self.tabBarController);
            UIView *group = DKFindFloatingTabBarGroupView(real);
            // Capture the visible list before the host hides its dock for the chat.
            UIView *snap = DKBuildDockReplicaForListView(real, bar, list.view);
            objc_setAssociatedObject(list, &kDKGeminiListDockSnapshotKey, snap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(list, &kDKGeminiListGroupHiddenKey, group ? @(group.layer.hidden) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKEnsureGeminiNavDelegateForNavigationController(self);
    }
    %orig(viewController, animated);
    if (viewController && viewController.isViewLoaded && DKIsMessageTabNavigationController(self)) {
        DKAttachGeminiInteractivePopIfNeeded(viewController);
    }
}

- (UIViewController *)popViewControllerAnimated:(BOOL)animated {
    if (animated && DKInteractionMotionEnabled() && DKIsMessageTabNavigationController(self)) {
        DKEnsureGeminiNavDelegateForNavigationController(self);
    }
    return %orig(animated);
}

- (NSArray<__kindof UIViewController *> *)popToViewController:(UIViewController *)viewController animated:(BOOL)animated {
    if (animated && DKInteractionMotionEnabled() && DKIsMessageTabNavigationController(self)) {
        DKEnsureGeminiNavDelegateForNavigationController(self);
    }
    return %orig(viewController, animated);
}

- (NSArray<__kindof UIViewController *> *)popToRootViewControllerAnimated:(BOOL)animated {
    if (animated && DKInteractionMotionEnabled() && DKIsMessageTabNavigationController(self)) {
        DKEnsureGeminiNavDelegateForNavigationController(self);
    }
    return %orig(animated);
}

%end

%end

%group DKGeminiTransitionSetDelegateHooks

%hook UINavigationController

- (void)transition_setDelegate:(id<UINavigationControllerDelegate>)delegate {
    if (!DKIsMessageTabNavigationController(self)) {
        %orig(delegate);
        return;
    }
    if (!gAwemeTransitionSwizzledAtLoad) {
        // Load Order 1: once AwemeCore's +awetransition_install swaps setDelegate: <-> transition_setDelegate:,
        // this hook becomes the live setDelegate: sitting in front of AwemeCore's transition_setDelegate:.
        // Intercept DKGeminiNavDelegateProxy BEFORE AwemeCore can ever wrap it inside AWETransitionManager.
        if ([delegate isKindOfClass:DKGeminiNavDelegateProxy.class]) {
            DKCallUIKitDirectSetDelegate(self, delegate);
            return;
        }
        %orig(delegate);
        DKGeminiNavDelegateProxy *proxy = objc_getAssociatedObject(self, &kDKGeminiNavProxyKey);
        if (proxy && DKInteractionMotionEnabled()) {
            id installed = self.delegate;
            if (installed && installed != proxy) {
                proxy.targetDelegate = installed;
                DKCallUIKitDirectSetDelegate(self, proxy);
            }
        }
        return;
    }
    // Load Order 2: %orig is UIKitCore's real -[UINavigationController setDelegate:].
    if (delegate && ![delegate isKindOfClass:DKGeminiNavDelegateProxy.class]) {
        DKGeminiNavDelegateProxy *proxy = objc_getAssociatedObject(self, &kDKGeminiNavProxyKey);
        if (proxy && DKInteractionMotionEnabled()) {
            proxy.targetDelegate = delegate;
            %orig(proxy);
            return;
        }
    }
    %orig(delegate);
}

%end

%end

@interface DKGeminiNormalTabBarGuardTarget : UIView
@end

%group DKGeminiTabBarGuardHooks

%hook DKGeminiNormalTabBarGuardTarget

- (void)setHidden:(BOOL)hidden {
    %orig(hidden);
    if (!hidden && gGeminiBottomBarSuppressedCount > 0) {
        UIView *bar = (UIView *)self;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [bar.layer removeAnimationForKey:@"opacity"];
        bar.layer.hidden = YES;
        [CATransaction commit];
    }
}

- (void)setAlpha:(CGFloat)alpha {
    %orig(alpha);
    if (alpha > 0.01 && gGeminiBottomBarSuppressedCount > 0) {
        UIView *bar = (UIView *)self;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [bar.layer removeAnimationForKey:@"opacity"];
        bar.layer.hidden = YES;
        [CATransaction commit];
    }
}

%end

%end

@interface AWEIMMessageTabRootViewController : UIViewController
@end

%group DKGeminiMessageLifecycleHooks

%hook AWEIMMessageTabRootViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (self.navigationController) {
        DKEnsureGeminiNavDelegateForNavigationController(self.navigationController);
    }
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (gGeminiBottomBarSuppressedCount > 0) return;
    NSNumber *hidden = objc_getAssociatedObject(self, &kDKGeminiListGroupHiddenKey);
    if (!hidden) return;
    UIView *group = DKFindFloatingTabBarGroupView(self.tabBarController.tabBar);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    group.layer.hidden = hidden.boolValue;
    [CATransaction commit];
    objc_setAssociatedObject(self, &kDKGeminiListGroupHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &kDKGeminiListDockSnapshotKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%end

%hook AWEIMMessageBaseViewController

- (void)viewDidLoad {
    %orig;
    if (self.navigationController) {
        DKEnsureGeminiNavDelegateForNavigationController(self.navigationController);
    }
    DKAttachGeminiInteractivePopIfNeeded(self);
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (self.navigationController) {
        DKEnsureGeminiNavDelegateForNavigationController(self.navigationController);
    }
    DKAttachGeminiInteractivePopIfNeeded(self);
}

%end

%end

%ctor {
    Class navCls = UINavigationController.class;
    SEL setDelSel = @selector(setDelegate:);
    SEL transSetDelSel = NSSelectorFromString(@"transition_setDelegate:");
    Method setDelMethod = class_getInstanceMethod(navCls, setDelSel);
    Method transSetDelMethod = transSetDelSel ? class_getInstanceMethod(navCls, transSetDelSel) : NULL;
    IMP setDelIMP = setDelMethod ? method_getImplementation(setDelMethod) : NULL;
    IMP transSetDelIMP = transSetDelMethod ? method_getImplementation(transSetDelMethod) : NULL;

    if (DKIMPBelongsToImageSubstring(setDelIMP, "UIKit")) {
        gUIKitNavSetDelegateIMP = setDelIMP;
        gAwemeTransitionSwizzledAtLoad = NO;
    } else if (DKIMPBelongsToImageSubstring(transSetDelIMP, "UIKit")) {
        gUIKitNavSetDelegateIMP = transSetDelIMP;
        gAwemeTransitionSwizzledAtLoad = YES;
    } else if (transSetDelIMP && DKIMPBelongsToImageSubstring(setDelIMP, "Aweme")) {
        gUIKitNavSetDelegateIMP = transSetDelIMP;
        gAwemeTransitionSwizzledAtLoad = YES;
    } else {
        gUIKitNavSetDelegateIMP = setDelIMP;
        gAwemeTransitionSwizzledAtLoad = NO;
    }

    %init(DKGeminiNavHooks);
    if (transSetDelMethod) {
        %init(DKGeminiTransitionSetDelegateHooks);
    }
    Class normalBarCls = NSClassFromString(@"AWENormalModeTabBar");
    if (normalBarCls) {
        %init(DKGeminiTabBarGuardHooks, DKGeminiNormalTabBarGuardTarget = normalBarCls);
    }
    if (NSClassFromString(@"AWEIMMessageTabRootViewController") || NSClassFromString(@"AWEIMMessageBaseViewController")) {
        %init(DKGeminiMessageLifecycleHooks);
    }
}
