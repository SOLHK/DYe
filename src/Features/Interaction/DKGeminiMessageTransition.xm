#import "DKGeminiMessageTransition.h"
#import "DKGeminiTransitionMath.h"
#import "DKInteractionAnimations.h"
#import "DKInstagramStyle.h"
#import "DKInstagramSystemThemeSync.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSInteger gGeminiTransitionActiveCount = 0;
static char kDKGeminiInteractiveControllerKey;
static char kDKGeminiFallbackDelegateInstalledKey;

@class DKGeminiInteractivePopController;

static void DKGeminiRunHighFPSViewBlock(dispatch_block_t animations) {
    if (!animations) return;
    if (@available(iOS 15.0, *)) {
        static SEL modifySel = NULL;
        static BOOL canModify = NO;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            modifySel = NSSelectorFromString(@"_modifyAnimationsWithPreferredFrameRateRange:updateReason:animations:");
            Method m = class_getClassMethod(UIView.class, modifySel);
            if (m && method_getNumberOfArguments(m) == 5) {
                canModify = YES;
            }
        });
        if (canModify) {
            CAFrameRateRange range = CAFrameRateRangeMake(80.0f, 120.0f, 120.0f);
            ((void (*)(id, SEL, CAFrameRateRange, unsigned int, dispatch_block_t))objc_msgSend)(
                UIView.class, modifySel, range, 1048613u, animations);
            return;
        }
    }
    animations();
}

static BOOL DKIsMessageListRootController(UIViewController *vc) {
    if (!vc) return NO;
    static Class rootCls = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        rootCls = NSClassFromString(@"AWEIMMessageTabRootViewController");
    });
    return rootCls && [vc isKindOfClass:rootCls];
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
    if (DKControllerExcludedFromGeminiTransition(fromVC) || DKControllerExcludedFromGeminiTransition(toVC)) {
        return NO;
    }
    UIViewController *rootVC = nav.viewControllers.firstObject;
    BOOL onMessageTabStack = DKIsMessageListRootController(rootVC)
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
        if (nav && (nav.viewControllers.count > 1 || nav.transitionCoordinator != nil)) {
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

static UIView *DKFindFloatingTabBarGroupView(UIView *tabBarSuperview) {
    if (!tabBarSuperview) return nil;
    for (UIView *sub in tabBarSuperview.subviews) {
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"TabContainerView"] || [cls containsString:@"BottomTabBarGroupView"]) {
            return sub;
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

#pragma mark - Interactive Full-Width Horizontal Pop Controller

@interface DKGeminiInteractivePopController : UIPercentDrivenInteractiveTransition <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIViewController *attachedViewController;
@property (nonatomic, strong) UIPanGestureRecognizer *panGesture;
@property (nonatomic, assign) BOOL interactionInProgress;
@property (nonatomic, assign) CGPoint touchStartInWindow;
@end

static __weak DKGeminiInteractivePopController *gActiveGeminiInteractor = nil;

@implementation DKGeminiInteractivePopController

- (instancetype)initWithViewController:(UIViewController *)viewController {
    self = [super init];
    if (self) {
        _attachedViewController = viewController;
        _panGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        _panGesture.delegate = self;
        _panGesture.maximumNumberOfTouches = 1;
        if (@available(iOS 13.4, *)) {
            _panGesture.allowedScrollTypesMask = UIScrollTypeMaskAll;
        }
        [viewController.view addGestureRecognizer:_panGesture];
    }
    return self;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer != _panGesture || !DKInteractionMotionEnabled()) return NO;
    UIViewController *vc = _attachedViewController;
    UINavigationController *nav = vc.navigationController;
    if (!vc || !nav || nav.topViewController != vc || nav.viewControllers.count <= 1) return NO;
    if (vc.presentedViewController != nil) return NO;

    UIWindow *win = vc.view.window;
    CGPoint winPt = win ? [touch locationInView:win] : [touch locationInView:vc.view];
    _touchStartInWindow = winPt;

    // Left bezel edge (<= 30pt) always receives priority.
    if (winPt.x <= 30.0) return YES;

    // In interior area, yield to sliders, switches, voice-hold record bar, and horizontally-scrollable carousels.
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
    if (!vc || !nav || nav.topViewController != vc || nav.viewControllers.count <= 1) return NO;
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
    if (!vc || !nav || nav.topViewController != vc) return NO;
    // Supersede navigation-level edge/fullscreen pop gestures while on a Gemini-managed chat page so two pop transitions never race.
    if (otherGestureRecognizer == nav.interactivePopGestureRecognizer
        || otherGestureRecognizer.view == nav.view) {
        return YES;
    }
    // Also preempt vertical table scroll once a clear horizontal rightward swipe begins.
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
    CGFloat width = MAX(1.0, CGRectGetWidth(hostView.bounds));
    CGPoint trans = [pan translationInView:hostView];
    CGPoint vel = [pan velocityInView:hostView];
    CGFloat progress = (CGFloat)DKGeminiPanProgress((double)trans.x, (double)width);

    switch (pan.state) {
        case UIGestureRecognizerStateBegan: {
            UINavigationController *nav = vc.navigationController;
            if (!nav || nav.topViewController != vc || nav.viewControllers.count <= 1 || nav.transitionCoordinator) {
                return;
            }
            _interactionInProgress = YES;
            self.completionCurve = UIViewAnimationCurveLinear;
            gActiveGeminiInteractor = self;
            [nav popViewControllerAnimated:YES];
            [self updateInteractiveTransition:progress];
            break;
        }
        case UIGestureRecognizerStateChanged: {
            if (!_interactionInProgress) return;
            [self updateInteractiveTransition:progress];
            break;
        }
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled: {
            if (!_interactionInProgress) return;
            _interactionInProgress = NO;
            if (gActiveGeminiInteractor == self) gActiveGeminiInteractor = nil;

            BOOL cancelledBySystem = (pan.state == UIGestureRecognizerStateCancelled);
            BOOL shouldComplete = !cancelledBySystem
                && (DKGeminiPanShouldCompletePop((double)progress, (double)vel.x, (double)width) != 0);
            CGFloat vNorm = (CGFloat)DKGeminiPanReleaseInitialVelocity((double)progress,
                                                                       (double)vel.x,
                                                                       (double)width,
                                                                       shouldComplete ? 1 : 0);
            self.timingCurve = [[UISpringTimingParameters alloc]
                initWithMass:(CGFloat)DK_GEMINI_SPRING_MASS
                   stiffness:(CGFloat)DK_GEMINI_SPRING_STIFFNESS
                     damping:(CGFloat)DK_GEMINI_SPRING_DAMPING
             initialVelocity:CGVectorMake(vNorm, 0.0)];
            self.completionSpeed = 1.0;
            if (shouldComplete) {
                [self finishInteractiveTransition];
            } else {
                [self cancelInteractiveTransition];
            }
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
    if (!nav || nav.viewControllers.firstObject == vc) return;
    if (!DKIsMessageListRootController(nav.viewControllers.firstObject) && !DKIsMessageChatDetailController(vc)) {
        return;
    }
    DKGeminiInteractivePopController *existing = objc_getAssociatedObject(vc, &kDKGeminiInteractiveControllerKey);
    if (existing && existing.panGesture.view == vc.view) return;
    DKGeminiInteractivePopController *controller = [[DKGeminiInteractivePopController alloc] initWithViewController:vc];
    objc_setAssociatedObject(vc, &kDKGeminiInteractiveControllerKey, controller, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#pragma mark - Gemini iOS Transition Animator

@interface DKGeminiMessageTransitionAnimator : NSObject <UIViewControllerAnimatedTransitioning>
@property (nonatomic, assign) UINavigationControllerOperation operation;
@property (nonatomic, weak) UINavigationController *navigationController;
@property (nonatomic, strong, nullable) DKGeminiInteractivePopController *interactor;
@property (nonatomic, strong, nullable) UIViewPropertyAnimator *propertyAnimator;
@end

@implementation DKGeminiMessageTransitionAnimator

- (NSTimeInterval)transitionDuration:(__unused id<UIViewControllerContextTransitioning>)transitionContext {
    return DK_GEMINI_TRANSITION_DUR;
}

- (UIViewPropertyAnimator *)buildOrFetchAnimatorForContext:(id<UIViewControllerContextTransitioning>)transitionContext {
    if (_propertyAnimator) return _propertyAnimator;

    UIView *containerView = transitionContext.containerView;
    UIViewController *fromVC = [transitionContext viewControllerForKey:UITransitionContextFromViewControllerKey];
    UIViewController *toVC = [transitionContext viewControllerForKey:UITransitionContextToViewControllerKey];
    UIView *fromView = [transitionContext viewForKey:UITransitionContextFromViewKey] ?: fromVC.view;
    UIView *toView = [transitionContext viewForKey:UITransitionContextToViewKey] ?: toVC.view;

    if (!containerView || !fromVC || !toVC || !fromView || !toView) {
        [transitionContext completeTransition:![transitionContext transitionWasCancelled]];
        return nil;
    }

    BOOL isPush = (_operation == UINavigationControllerOperationPush);
    UIViewController *listVC = isPush ? fromVC : toVC;
    UIViewController *chatVC = isPush ? toVC : fromVC;
    UIView *listView = isPush ? fromView : toView;
    UIView *chatView = isPush ? toView : fromView;

    CGRect bounds = containerView.bounds;
    CGFloat width = MAX(1.0, CGRectGetWidth(bounds));
    CGRect toFinalFrame = [transitionContext finalFrameForViewController:toVC];
    if (CGRectIsEmpty(toFinalFrame)) toFinalFrame = bounds;

    CGFloat savedListRadius = listView.layer.cornerRadius;
    BOOL savedListMasks = listView.layer.masksToBounds;
    CALayerCornerCurve savedListCurve = listView.layer.cornerCurve;

    CGFloat savedChatRadius = chatView.layer.cornerRadius;
    BOOL savedChatMasks = chatView.layer.masksToBounds;
    CALayerCornerCurve savedChatCurve = chatView.layer.cornerCurve;

    UITabBarController *tbc = _navigationController.tabBarController ?: listVC.tabBarController;
    UITabBar *realTabBar = tbc.tabBar;
    UIView *tabGroupView = DKFindFloatingTabBarGroupView(realTabBar.superview);
    BOOL managesBottomBar = (!listVC.hidesBottomBarWhenPushed && chatVC.hidesBottomBarWhenPushed && realTabBar != nil);

    __block UIView *backdropView = nil;
    __block UIView *listScrimView = nil;
    __block UIView *chatShadowView = nil;
    __block UIView *dockReplica = nil;

    gGeminiTransitionActiveCount++;

    // Zero-flash Frame-0 preparation: lay out destination subtree & material theme synchronously with actions disabled.
    [UIView performWithoutAnimation:^{
        [CATransaction begin];
        [CATransaction setDisableActions:YES];

        if (!DKAppearanceFollowsDouyin()) {
            DKInsSyncNativeSystemTheme(toView, YES);
        }

        listView.transform = CGAffineTransformIdentity;
        chatView.transform = CGAffineTransformIdentity;

        if (isPush) {
            chatView.frame = toFinalFrame;
        } else {
            listView.frame = toFinalFrame;
        }

        // OLED hardware-bezel black backdrop behind the recessed list card & sliding chat card.
        backdropView = [[UIView alloc] initWithFrame:bounds];
        backdropView.userInteractionEnabled = NO;
        backdropView.backgroundColor = UIColor.blackColor;
        backdropView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [containerView insertSubview:backdropView atIndex:0];

        if (listView.superview != containerView) {
            [containerView insertSubview:listView aboveSubview:backdropView];
        } else {
            [containerView sendSubviewToBack:listView];
            [containerView sendSubviewToBack:backdropView];
        }

        // Anchor live Liquid Glass Dock replica inside listView so it scales & recedes cohesively with the Message list,
        // while suppressing UIKit's crossfadingOutTabBar/crossfadingInTabBar on top of chatView (preventing alpha<1 glass flash).
        if (managesBottomBar) {
            if (!DKListViewAlreadyContainsDockReplica(listView)) {
                UIView *snap = [realTabBar snapshotViewAfterScreenUpdates:NO];
                if (snap) {
                    CGFloat barH = CGRectGetHeight(realTabBar.bounds);
                    if (barH < 40.0) barH = 83.0;
                    CGRect barFrameInList = CGRectMake(0.0,
                                                       CGRectGetHeight(listView.bounds) - barH,
                                                       CGRectGetWidth(listView.bounds),
                                                       barH);
                    if (realTabBar.superview && listView.window && realTabBar.window == listView.window) {
                        CGRect converted = [listView convertRect:realTabBar.bounds fromView:realTabBar];
                        if (isfinite(converted.origin.y) && converted.size.width > 100.0
                            && converted.origin.y >= CGRectGetHeight(listView.bounds) - barH - 40.0
                            && converted.origin.y <= CGRectGetHeight(listView.bounds)) {
                            barFrameInList = CGRectMake(0.0, converted.origin.y, CGRectGetWidth(listView.bounds), barH);
                        }
                    }
                    snap.frame = barFrameInList;
                    snap.userInteractionEnabled = NO;
                    snap.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
                    [listView addSubview:snap];
                    dockReplica = snap;
                }
            }
            [realTabBar.layer removeAnimationForKey:@"opacity"];
            [realTabBar.layer removeAnimationForKey:@"position"];
            realTabBar.layer.hidden = YES;
            if (tabGroupView) {
                [tabGroupView.layer removeAnimationForKey:@"opacity"];
                [tabGroupView.layer removeAnimationForKey:@"position"];
                tabGroupView.layer.hidden = YES;
            }
        }

        // Independent non-glass dimming scrim sibling over listView (keeps listView.alpha == 1.0 at all times).
        listScrimView = [[UIView alloc] initWithFrame:listView.frame];
        listScrimView.userInteractionEnabled = NO;
        listScrimView.backgroundColor = UIColor.blackColor;
        listScrimView.layer.cornerCurve = kCACornerCurveContinuous;
        listScrimView.layer.masksToBounds = YES;
        [containerView insertSubview:listScrimView aboveSubview:listView];

        // GPU-accelerated explicit-shadowPath ambient left shadow carrier directly behind chatView.
        chatShadowView = [[UIView alloc] initWithFrame:chatView.frame];
        chatShadowView.userInteractionEnabled = NO;
        chatShadowView.backgroundColor = UIColor.clearColor;
        chatShadowView.layer.shadowColor = UIColor.blackColor.CGColor;
        chatShadowView.layer.shadowOffset = CGSizeMake(-8.0, 0.0);
        chatShadowView.layer.shadowRadius = 22.0;
        chatShadowView.layer.shadowOpacity = 0.20f;
        chatShadowView.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:chatShadowView.bounds
                                                                     cornerRadius:(CGFloat)DK_GEMINI_BEZEL_RADIUS].CGPath;
        [containerView insertSubview:chatShadowView aboveSubview:listScrimView];

        if (chatView.superview != containerView) {
            [containerView addSubview:chatView];
        } else {
            [containerView bringSubviewToFront:chatView];
        }

        // Force full layout pass before Frame 0 commits so no child bar/cell flies in from CGRectZero.
        [toView setNeedsLayout];
        [toView layoutIfNeeded];

        listView.layer.cornerCurve = kCACornerCurveContinuous;
        listView.layer.masksToBounds = YES;
        chatView.layer.cornerCurve = kCACornerCurveContinuous;
        chatView.layer.cornerRadius = (CGFloat)DK_GEMINI_BEZEL_RADIUS;
        chatView.layer.masksToBounds = YES;

        double startU = isPush ? 0.0 : 1.0;
        CGAffineTransform startListXf = DKGeminiListRecessedTransform(startU, width);
        CGFloat startListRad = (CGFloat)DKGeminiListCornerRadius(startU);
        CGFloat startChatTx = (CGFloat)DKGeminiChatTranslationX(startU, (double)width);

        listView.layer.cornerRadius = startListRad;
        listScrimView.layer.cornerRadius = startListRad;
        listView.transform = startListXf;
        listScrimView.transform = startListXf;
        listScrimView.alpha = (CGFloat)DKGeminiListScrimAlpha(startU);

        CGAffineTransform startChatXf = CGAffineTransformMakeTranslation(startChatTx, 0.0);
        chatView.transform = startChatXf;
        chatShadowView.transform = startChatXf;
        chatShadowView.alpha = isPush ? 0.0 : 1.0;

        [CATransaction commit];
    }];

    // Re-lock tabBar layer suppression at the end of the current runloop turn in case UIKit's
    // _startCoordinatedBottomBarUpdateForTransition: runs immediately after animateTransition: returns.
    if (managesBottomBar) {
        __weak UITabBar *weakBar = realTabBar;
        __weak UIView *weakGroup = tabGroupView;
        CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
            if (gGeminiTransitionActiveCount <= 0) return;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            UITabBar *strongBar = weakBar;
            UIView *strongGroup = weakGroup;
            if (strongBar) {
                [strongBar.layer removeAnimationForKey:@"opacity"];
                strongBar.layer.hidden = YES;
            }
            if (strongGroup) {
                [strongGroup.layer removeAnimationForKey:@"opacity"];
                strongGroup.layer.hidden = YES;
            }
            [CATransaction commit];
        });
        CFRunLoopWakeUp(CFRunLoopGetMain());
    }

    BOOL interactive = transitionContext.isInteractive;
    id<UITimingCurveProvider> timing = interactive
        ? (id<UITimingCurveProvider>)[[UICubicTimingParameters alloc] initWithAnimationCurve:UIViewAnimationCurveLinear]
        : (id<UITimingCurveProvider>)[[UISpringTimingParameters alloc]
              initWithMass:(CGFloat)DK_GEMINI_SPRING_MASS
                 stiffness:(CGFloat)DK_GEMINI_SPRING_STIFFNESS
                   damping:(CGFloat)DK_GEMINI_SPRING_DAMPING
           initialVelocity:CGVectorMake((CGFloat)DK_GEMINI_TAP_INIT_VEL, 0.0)];

    UIViewPropertyAnimator *animator = [[UIViewPropertyAnimator alloc] initWithDuration:DK_GEMINI_TRANSITION_DUR
                                                                       timingParameters:timing];
    animator.userInteractionEnabled = NO;

    double targetU = isPush ? 1.0 : 0.0;
    CGAffineTransform endListXf = DKGeminiListRecessedTransform(targetU, width);
    CGFloat endListRad = (CGFloat)DKGeminiListCornerRadius(targetU);
    CGFloat endScrimAlpha = (CGFloat)DKGeminiListScrimAlpha(targetU);
    CGFloat endChatTx = (CGFloat)DKGeminiChatTranslationX(targetU, (double)width);
    CGAffineTransform endChatXf = CGAffineTransformMakeTranslation(endChatTx, 0.0);
    CGFloat endShadowAlpha = isPush ? 1.0 : 0.0;

    [animator addAnimations:^{
        DKGeminiRunHighFPSViewBlock(^{
            listView.transform = endListXf;
            listView.layer.cornerRadius = endListRad;
            listScrimView.transform = endListXf;
            listScrimView.layer.cornerRadius = endListRad;
            listScrimView.alpha = endScrimAlpha;

            chatView.transform = endChatXf;
            chatShadowView.transform = endChatXf;
            chatShadowView.alpha = endShadowAlpha;
        });
    }];

    [animator addCompletion:^(__unused UIViewAnimatingPosition finalPosition) {
        if (gGeminiTransitionActiveCount > 0) gGeminiTransitionActiveCount--;
        BOOL cancelled = [transitionContext transitionWasCancelled];

        [UIView performWithoutAnimation:^{
            [CATransaction begin];
            [CATransaction setDisableActions:YES];

            [backdropView removeFromSuperview];
            [listScrimView removeFromSuperview];
            [chatShadowView removeFromSuperview];
            [dockReplica removeFromSuperview];

            listView.transform = CGAffineTransformIdentity;
            listView.layer.cornerRadius = savedListRadius;
            listView.layer.masksToBounds = savedListMasks;
            listView.layer.cornerCurve = savedListCurve;

            chatView.transform = CGAffineTransformIdentity;
            chatView.layer.cornerRadius = savedChatRadius;
            chatView.layer.masksToBounds = savedChatMasks;
            chatView.layer.cornerCurve = savedChatCurve;

            if (cancelled) {
                if (toView.superview == containerView && toView != fromView) {
                    [toView removeFromSuperview];
                }
                fromView.frame = bounds;
            } else {
                toView.frame = toFinalFrame;
            }

            [CATransaction commit];
        }];

        [transitionContext completeTransition:!cancelled];

        [UIView performWithoutAnimation:^{
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            if (realTabBar) {
                [realTabBar.layer removeAnimationForKey:@"opacity"];
                [realTabBar.layer removeAnimationForKey:@"position"];
                UIViewController *finalTop = (!cancelled ? toVC : fromVC);
                BOOL shouldShowBar = !finalTop.hidesBottomBarWhenPushed;
                if (managesBottomBar && shouldShowBar) {
                    realTabBar.hidden = NO;
                    realTabBar.alpha = 1.0;
                    realTabBar.layer.hidden = NO;
                    if (tabGroupView) tabGroupView.layer.hidden = tabGroupView.isHidden;
                    if (DKInstagramBottomDockActive()) {
                        DKInstagramDockSyncSelection();
                    }
                } else {
                    realTabBar.layer.hidden = realTabBar.isHidden;
                    if (tabGroupView) tabGroupView.layer.hidden = tabGroupView.isHidden;
                }
            }
            if (!cancelled && isPush) {
                DKAttachGeminiInteractivePopIfNeeded(toVC);
            }
            [CATransaction commit];
        }];
    }];

    _propertyAnimator = animator;
    return animator;
}

- (id<UIViewImplicitlyAnimating>)interruptibleAnimatorForTransition:(id<UIViewControllerContextTransitioning>)transitionContext {
    return [self buildOrFetchAnimatorForContext:transitionContext];
}

- (void)animateTransition:(id<UIViewControllerContextTransitioning>)transitionContext {
    UIViewPropertyAnimator *animator = [self buildOrFetchAnimatorForContext:transitionContext];
    if (!animator) return;
    [animator startAnimation];
}

- (void)animationEnded:(__unused BOOL)transitionCompleted {
    _propertyAnimator = nil;
    _interactor = nil;
}

@end

#pragma mark - Safe Runtime Navigation Delegate Integration

@interface DKGeminiFallbackNavDelegate : NSObject <UINavigationControllerDelegate>
+ (instancetype)sharedInstance;
@end

@implementation DKGeminiFallbackNavDelegate
+ (instancetype)sharedInstance {
    static DKGeminiFallbackNavDelegate *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ inst = [[DKGeminiFallbackNavDelegate alloc] init]; });
    return inst;
}
@end

static NSMutableSet<Class> *gPatchedNavDelegateClasses = nil;

static id<UIViewControllerAnimatedTransitioning> DKGeminiMakeAnimatorIfEligible(
    UINavigationController *nav,
    UINavigationControllerOperation operation,
    UIViewController *fromVC,
    UIViewController *toVC) {
    if (!DKShouldUseGeminiMessageTransition(nav, operation, fromVC, toVC)) {
        return nil;
    }
    DKGeminiMessageTransitionAnimator *animator = [[DKGeminiMessageTransitionAnimator alloc] init];
    animator.operation = operation;
    animator.navigationController = nav;
    if (operation == UINavigationControllerOperationPop
        && gActiveGeminiInteractor != nil
        && gActiveGeminiInteractor.interactionInProgress
        && gActiveGeminiInteractor.attachedViewController == fromVC) {
        animator.interactor = gActiveGeminiInteractor;
    }
    return animator;
}

static void DKPatchNavDelegateClassIfNeeded(Class delCls, UINavigationController *nav) {
    if (!delCls) return;
    if (!gPatchedNavDelegateClasses) gPatchedNavDelegateClasses = [NSMutableSet set];
    if ([gPatchedNavDelegateClasses containsObject:delCls]) return;
    [gPatchedNavDelegateClasses addObject:delCls];

    SEL animSel = @selector(navigationController:animationControllerForOperation:fromViewController:toViewController:);
    SEL interSel = @selector(navigationController:interactionControllerForAnimationController:);

    BOOL addedNewSelector = NO;

    Method origAnimMethod = class_getInstanceMethod(delCls, animSel);
    if (origAnimMethod) {
        __block IMP origAnimIMP = NULL;
        id (^animBlock)(id, UINavigationController *, UINavigationControllerOperation, UIViewController *, UIViewController *) =
            ^id(id slf, UINavigationController *navCtrl, UINavigationControllerOperation op, UIViewController *fromVC, UIViewController *toVC) {
                id<UIViewControllerAnimatedTransitioning> gemini = DKGeminiMakeAnimatorIfEligible(navCtrl, op, fromVC, toVC);
                if (gemini) return gemini;
                if (origAnimIMP) {
                    return ((id (*)(id, SEL, UINavigationController *, UINavigationControllerOperation, UIViewController *, UIViewController *))origAnimIMP)(
                        slf, animSel, navCtrl, op, fromVC, toVC);
                }
                return nil;
            };
        IMP newIMP = imp_implementationWithBlock(animBlock);
        const char *types = method_getTypeEncoding(origAnimMethod);
        if (!class_addMethod(delCls, animSel, newIMP, types)) {
            origAnimIMP = method_setImplementation(origAnimMethod, newIMP);
        } else {
            origAnimIMP = method_getImplementation(origAnimMethod);
        }
    } else {
        id (^animBlock)(id, UINavigationController *, UINavigationControllerOperation, UIViewController *, UIViewController *) =
            ^id(__unused id slf, UINavigationController *navCtrl, UINavigationControllerOperation op, UIViewController *fromVC, UIViewController *toVC) {
                return DKGeminiMakeAnimatorIfEligible(navCtrl, op, fromVC, toVC);
            };
        IMP newIMP = imp_implementationWithBlock(animBlock);
        class_addMethod(delCls, animSel, newIMP, "@@:@@q@@");
        addedNewSelector = YES;
    }

    Method origInterMethod = class_getInstanceMethod(delCls, interSel);
    if (origInterMethod) {
        __block IMP origInterIMP = NULL;
        id (^interBlock)(id, UINavigationController *, id<UIViewControllerAnimatedTransitioning>) =
            ^id(id slf, UINavigationController *navCtrl, id<UIViewControllerAnimatedTransitioning> animCtrl) {
                if ([animCtrl isKindOfClass:DKGeminiMessageTransitionAnimator.class]) {
                    return ((DKGeminiMessageTransitionAnimator *)animCtrl).interactor;
                }
                if (origInterIMP) {
                    return ((id (*)(id, SEL, UINavigationController *, id<UIViewControllerAnimatedTransitioning>))origInterIMP)(
                        slf, interSel, navCtrl, animCtrl);
                }
                return nil;
            };
        IMP newIMP = imp_implementationWithBlock(interBlock);
        const char *types = method_getTypeEncoding(origInterMethod);
        if (!class_addMethod(delCls, interSel, newIMP, types)) {
            origInterIMP = method_setImplementation(origInterMethod, newIMP);
        } else {
            origInterIMP = method_getImplementation(origInterMethod);
        }
    } else {
        id (^interBlock)(id, UINavigationController *, id<UIViewControllerAnimatedTransitioning>) =
            ^id(__unused id slf, __unused UINavigationController *navCtrl, id<UIViewControllerAnimatedTransitioning> animCtrl) {
                if ([animCtrl isKindOfClass:DKGeminiMessageTransitionAnimator.class]) {
                    return ((DKGeminiMessageTransitionAnimator *)animCtrl).interactor;
                }
                return nil;
            };
        IMP newIMP = imp_implementationWithBlock(interBlock);
        class_addMethod(delCls, interSel, newIMP, "@@:@@@");
        addedNewSelector = YES;
    }

    if (addedNewSelector && nav && nav.delegate) {
        id cur = nav.delegate;
        nav.delegate = nil;
        nav.delegate = cur;
    }
}

static void DKEnsureGeminiNavDelegateForNavigationController(UINavigationController *nav) {
    if (!nav || !NSThread.isMainThread) return;
    if (!nav.delegate) {
        if (!objc_getAssociatedObject(nav, &kDKGeminiFallbackDelegateInstalledKey)) {
            objc_setAssociatedObject(nav, &kDKGeminiFallbackDelegateInstalledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            nav.delegate = [DKGeminiFallbackNavDelegate sharedInstance];
        }
    }
    id currentDelegate = nav.delegate;
    if (currentDelegate) {
        DKPatchNavDelegateClassIfNeeded(object_getClass(currentDelegate), nav);
    }
}

#pragma mark - Navigation & Message Controller Hooks

%group DKGeminiNavHooks

%hook UINavigationController

- (void)pushViewController:(UIViewController *)viewController animated:(BOOL)animated {
    if (animated && DKInteractionMotionEnabled()
        && (DKIsMessageListRootController(self.viewControllers.firstObject)
            || DKIsMessageListRootController(self.topViewController)
            || DKIsMessageChatDetailController(viewController))) {
        DKEnsureGeminiNavDelegateForNavigationController(self);
    }
    %orig(viewController, animated);
    if (viewController && viewController.isViewLoaded) {
        DKAttachGeminiInteractivePopIfNeeded(viewController);
    }
}

- (UIViewController *)popViewControllerAnimated:(BOOL)animated {
    if (animated && DKInteractionMotionEnabled()
        && (DKIsMessageListRootController(self.viewControllers.firstObject)
            || DKIsMessageChatDetailController(self.topViewController))) {
        DKEnsureGeminiNavDelegateForNavigationController(self);
    }
    return %orig(animated);
}

- (NSArray<__kindof UIViewController *> *)popToViewController:(UIViewController *)viewController animated:(BOOL)animated {
    if (animated && DKInteractionMotionEnabled()
        && (DKIsMessageListRootController(self.viewControllers.firstObject)
            || DKIsMessageListRootController(viewController)
            || DKIsMessageChatDetailController(self.topViewController))) {
        DKEnsureGeminiNavDelegateForNavigationController(self);
    }
    return %orig(viewController, animated);
}

- (NSArray<__kindof UIViewController *> *)popToRootViewControllerAnimated:(BOOL)animated {
    if (animated && DKInteractionMotionEnabled()
        && (DKIsMessageListRootController(self.viewControllers.firstObject)
            || DKIsMessageChatDetailController(self.topViewController))) {
        DKEnsureGeminiNavDelegateForNavigationController(self);
    }
    return %orig(animated);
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
    %init(DKGeminiNavHooks);
    if (NSClassFromString(@"AWEIMMessageTabRootViewController") || NSClassFromString(@"AWEIMMessageBaseViewController")) {
        %init(DKGeminiMessageLifecycleHooks);
    }
}
