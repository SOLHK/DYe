#import "DKGeminiMessageTransition.h"
#import "DKGeminiTransitionMath.h"
#import "DKInteractionAnimations.h"
#import "DouyinHeaders.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// 在保留 2.6.5 原生导航栈与原生底栏快照通道（零代理接管、零手动隐藏底栏、零副本叠加）的前提下，
// 通过转场协调器（transitionCoordinator）与原生 _UINavigationInteractiveTransition 实现：
// 1. 聊天详情页全屏右滑 1:1 零延迟跟手返回（自动放行竖向滚动与左滑引用气泡）；
// 2. 120Hz Gemini iOS 连续圆角卡片阴影 + 底层消息列表景深压暗遮罩（严格不改底层容器 transform 以保底栏零畸变）。

static NSInteger gDKGeminiActiveTransitions = 0;
static char kDKGeminiFullPopPanKey;
static char kDKGeminiFullPopDelegateKey;
static char kDKGeminiCoordinatorAttachedKey;

static BOOL DKGeminiIsMessageStackChatController(UIViewController *vc) {
    if (!vc || ![vc isKindOfClass:UIViewController.class]) return NO;
    NSString *cls = NSStringFromClass(vc.class);
    if ([cls containsString:@"TabRoot"] || [cls containsString:@"ChatList"]
        || [cls containsString:@"ListTab"] || [cls containsString:@"Skeleton"]
        || [cls containsString:@"Setting"]) {
        return NO;
    }
    BOOL looksChat = [vc isKindOfClass:%c(AWEIMMessageBaseViewController)]
        || [cls containsString:@"AWEIMMessageBase"]
        || [cls containsString:@"IESIMMessage"];
    if (!looksChat) return NO;
    UINavigationController *nav = vc.navigationController;
    if (!nav) return YES;
    NSArray<UIViewController *> *stack = nav.viewControllers;
    if (stack.count < 2) return [vc isKindOfClass:%c(AWEIMMessageBaseViewController)];
    if (stack.firstObject == vc) return NO;
    for (UIViewController *item in stack) {
        NSString *itemCls = NSStringFromClass(item.class);
        if ([itemCls containsString:@"AWEIMMessageTab"] || [itemCls containsString:@"AWEIMChatList"]) {
            return YES;
        }
    }
    return [vc isKindOfClass:%c(AWEIMMessageBaseViewController)];
}

BOOL DKGeminiMessageTransitionInFlight(void) {
    return gDKGeminiActiveTransitions > 0;
}

BOOL DKGeminiMessageTransitionHandlesController(UIViewController *controller) {
    if (!DKInteractionMotionEnabled() || !controller) return NO;
    if (DKGeminiIsMessageStackChatController(controller)) return YES;
    NSString *cls = NSStringFromClass(controller.class);
    if (([cls containsString:@"AWEIMMessageTabRoot"] || [cls containsString:@"AWEIMChatList"])
        && gDKGeminiActiveTransitions > 0) {
        return YES;
    }
    return NO;
}

#pragma mark - Full-Width 1:1 Interactive Pop Bridge (Native _UINavigationInteractiveTransition)

@interface DKGeminiFullWidthPopDelegate : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIViewController *ownerController;
@property (nonatomic, assign) CGFloat touchStartX;
@end

@implementation DKGeminiFullWidthPopDelegate

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    (void)gestureRecognizer;
    UIViewController *vc = self.ownerController;
    if (!DKInteractionMotionEnabled() || !vc || !vc.isViewLoaded || !touch) return NO;
    UINavigationController *nav = vc.navigationController;
    if (!nav || nav.viewControllers.count < 2 || nav.topViewController != vc) return NO;
    if (nav.transitionCoordinator != nil) return NO;

    UIView *rootView = vc.view;
    CGPoint pt = [touch locationInView:rootView];
    self.touchStartX = pt.x;

    // Preserve left screen edge (<= 22pt) exclusively for UIKit's edge pop recognizer when enabled.
    if (nav.interactivePopGestureRecognizer.enabled && pt.x <= 22.0) return NO;

    for (UIView *v = touch.view; v && v != rootView; v = v.superview) {
        if ([v isKindOfClass:UISlider.class] || [v isKindOfClass:UISwitch.class]) return NO;
        if ([v isKindOfClass:UIScrollView.class] && ![v isKindOfClass:UITableView.class]) {
            UIScrollView *sv = (UIScrollView *)v;
            if (sv.scrollEnabled && sv.contentSize.width > CGRectGetWidth(sv.bounds) + 8.0) {
                return NO;
            }
        }
    }
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    UIViewController *vc = self.ownerController;
    if (!DKInteractionMotionEnabled() || !vc || !vc.isViewLoaded) return NO;
    if (![gestureRecognizer isKindOfClass:UIPanGestureRecognizer.class]) return NO;
    UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)gestureRecognizer;
    UIView *rootView = vc.view;
    CGPoint vel = [pan velocityInView:rootView];
    CGPoint trans = [pan translationInView:rootView];
    if (trans.x < -1.0 || vel.x < -1.0) return NO;
    if (DKGeminiPanShouldBegin(vel.x, vel.y, self.touchStartX, CGRectGetWidth(rootView.bounds))) {
        return YES;
    }
    return (trans.x >= 6.0 && fabs(trans.y) <= trans.x * 0.65);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    (void)gestureRecognizer;
    UIViewController *vc = self.ownerController;
    if (!vc || !vc.isViewLoaded) return NO;
    if ([otherGestureRecognizer isKindOfClass:UIPanGestureRecognizer.class]) {
        UIView *otherView = otherGestureRecognizer.view;
        if (otherView && [otherView isDescendantOfView:vc.view]) {
            if ([otherView isKindOfClass:UITableView.class] || [otherView isKindOfClass:UICollectionView.class]) {
                return YES;
            }
            if ([otherView isKindOfClass:UIScrollView.class]) {
                UIScrollView *sv = (UIScrollView *)otherView;
                if (sv.contentSize.width <= CGRectGetWidth(sv.bounds) + 8.0) {
                    return YES;
                }
            }
        }
    }
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    (void)gestureRecognizer;
    (void)otherGestureRecognizer;
    return NO;
}

@end

static void DKGeminiInstallFullWidthPopIfNeeded(UIViewController *vc) {
    if (!DKInteractionMotionEnabled() || !vc || !vc.isViewLoaded) return;
    if (!DKGeminiIsMessageStackChatController(vc)) return;
    UINavigationController *nav = vc.navigationController;
    if (!nav || nav.viewControllers.count < 2) return;
    UIGestureRecognizer *edgePop = nav.interactivePopGestureRecognizer;
    if (!edgePop) return;
    if (!edgePop.enabled) edgePop.enabled = YES;
    id nativeTarget = edgePop.delegate;
    SEL nativeAction = NSSelectorFromString(@"handleNavigationTransition:");
    if (!nativeTarget || ![nativeTarget respondsToSelector:nativeAction]) return;

    UIPanGestureRecognizer *existing = objc_getAssociatedObject(vc, &kDKGeminiFullPopPanKey);
    if (existing) {
        if (existing.view != vc.view) {
            [existing.view removeGestureRecognizer:existing];
            [vc.view addGestureRecognizer:existing];
        }
        return;
    }

    DKGeminiFullWidthPopDelegate *del = [[DKGeminiFullWidthPopDelegate alloc] init];
    del.ownerController = vc;
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:nativeTarget action:nativeAction];
    pan.maximumNumberOfTouches = 1;
    pan.delaysTouchesBegan = NO;
    pan.delaysTouchesEnded = NO;
    pan.cancelsTouchesInView = YES;
    pan.delegate = del;
    objc_setAssociatedObject(vc, &kDKGeminiFullPopDelegateKey, del, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(vc, &kDKGeminiFullPopPanKey, pan, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [vc.view addGestureRecognizer:pan];
}

#pragma mark - 120Hz Gemini Coordinated Depth & Bezel Choreography

static UIScrollView *DKGeminiFindMessageScrollView(UIView *root, NSUInteger depth) {
    if (!root || depth == 0) return nil;
    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha < 0.05) continue;
        if ([sub isKindOfClass:UITableView.class] || [sub isKindOfClass:UICollectionView.class]) {
            if (CGRectGetHeight(sub.bounds) > 180.0) return (UIScrollView *)sub;
        }
        UIScrollView *found = DKGeminiFindMessageScrollView(sub, depth - 1);
        if (found) return found;
    }
    return nil;
}

static void DKGeminiAttachTransitionChoreography(UIViewController *chatVC, BOOL entering) {
    if (!DKInteractionMotionEnabled() || !chatVC) return;
    if (!DKGeminiIsMessageStackChatController(chatVC)) return;
    id<UIViewControllerTransitionCoordinator> tc =
        chatVC.transitionCoordinator ?: chatVC.navigationController.transitionCoordinator;
    if (!tc) return;
    if (objc_getAssociatedObject(tc, &kDKGeminiCoordinatorAttachedKey)) return;

    UIViewController *fromVC = [tc viewControllerForKey:UITransitionContextFromViewControllerKey];
    UIViewController *toVC = [tc viewControllerForKey:UITransitionContextToViewControllerKey];
    UIView *fromView = [tc viewForKey:UITransitionContextFromViewKey] ?: fromVC.viewIfLoaded;
    UIView *toView = [tc viewForKey:UITransitionContextToViewKey] ?: toVC.viewIfLoaded;
    UIView *chatView = entering ? toView : fromView;
    UIView *underView = entering ? fromView : toView;
    if (!chatView || !underView || chatView == underView) return;

    objc_setAssociatedObject(tc, &kDKGeminiCoordinatorAttachedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    gDKGeminiActiveTransitions++;

    // Ambient depth scrim over receding message list (never scale/translate underView so native tabBar snapshot stays exact).
    UIView *scrim = [[UIView alloc] initWithFrame:underView.bounds];
    scrim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    scrim.userInteractionEnabled = NO;
    scrim.backgroundColor = UIColor.blackColor;
    scrim.alpha = entering ? 0.0 : 0.18;
    [underView addSubview:scrim];

    // Save chatView layer corner & shadow state cleanly and restore upon transition completion.
    CALayer *chatLayer = chatView.layer;
    CGFloat origRadius = chatLayer.cornerRadius;
    CALayerCornerCurve origCurve = chatLayer.cornerCurve;
    CACornerMask origMasked = chatLayer.maskedCorners;
    float origShadowOpacity = chatLayer.shadowOpacity;
    CGFloat origShadowRadius = chatLayer.shadowRadius;
    CGSize origShadowOffset = chatLayer.shadowOffset;
    CGPathRef rawShadowPath = chatLayer.shadowPath;
    id origShadowPathCopy = rawShadowPath ? (__bridge_transfer id)CGPathCreateCopy(rawShadowPath) : nil;

    CGFloat bezelR = (CGFloat)DK_GEMINI_RECESSED_RADIUS;
    chatLayer.cornerRadius = bezelR;
    chatLayer.cornerCurve = kCACornerCurveContinuous;
    chatLayer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner;
    chatLayer.shadowColor = UIColor.blackColor.CGColor;
    chatLayer.shadowOffset = CGSizeMake(-6.0, 0.0);
    chatLayer.shadowRadius = 18.0;
    UIBezierPath *shadowBez = [UIBezierPath bezierPathWithRoundedRect:chatView.bounds cornerRadius:bezelR];
    chatLayer.shadowPath = shadowBez.CGPath;
    chatLayer.shadowOpacity = entering ? 0.16f : 0.14f;

    if (entering && !tc.initiallyInteractive) {
        UIScrollView *msgList = DKGeminiFindMessageScrollView(chatView, 6);
        if (msgList && !msgList.hidden) {
            [msgList.layer removeAnimationForKey:@"dk.geminiChatArrival"];
            CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"transform"];
            spring.additive = YES;
            spring.fromValue = [NSValue valueWithCATransform3D:CATransform3DMakeTranslation(14.0, 0.0, 0.0)];
            spring.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
            spring.mass = DK_GEMINI_SPRING_MASS;
            spring.stiffness = DK_GEMINI_SPRING_STIFFNESS;
            spring.damping = DK_GEMINI_SPRING_DAMPING;
            spring.initialVelocity = DK_GEMINI_TAP_INIT_VEL;
            CFTimeInterval settle = spring.settlingDuration;
            spring.duration = (settle > 0.10 && settle < 0.80) ? settle : DK_GEMINI_TRANSITION_DUR;
            if (@available(iOS 15.0, *)) {
                spring.preferredFrameRateRange = CAFrameRateRangeMake(80.0f, 120.0f, 120.0f);
            }
            [msgList.layer addAnimation:spring forKey:@"dk.geminiChatArrival"];
        }
    }

    __weak UIView *weakChatView = chatView;
    [tc animateAlongsideTransition:^(__unused id<UIViewControllerTransitionCoordinatorContext> ctx) {
        scrim.alpha = entering ? 0.18 : 0.0;
        weakChatView.layer.shadowOpacity = entering ? 0.04f : 0.0f;
    } completion:^(__unused id<UIViewControllerTransitionCoordinatorContext> ctx) {
        [scrim removeFromSuperview];
        UIView *strongChat = weakChatView;
        if (strongChat) {
            CALayer *l = strongChat.layer;
            l.cornerRadius = origRadius;
            if (origCurve) l.cornerCurve = origCurve;
            l.maskedCorners = origMasked;
            l.shadowOpacity = origShadowOpacity;
            l.shadowRadius = origShadowRadius;
            l.shadowOffset = origShadowOffset;
            l.shadowPath = origShadowPathCopy ? (__bridge CGPathRef)origShadowPathCopy : NULL;
        }
        if (gDKGeminiActiveTransitions > 0) gDKGeminiActiveTransitions--;
    }];
}

%hook AWEIMMessageBaseViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (self.isMovingToParentViewController || self.isBeingPresented) {
        DKGeminiAttachTransitionChoreography(self, YES);
    }
    DKGeminiInstallFullWidthPopIfNeeded(self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKGeminiInstallFullWidthPopIfNeeded(self);
}

- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    if (self.isMovingFromParentViewController || self.isBeingDismissed) {
        DKGeminiAttachTransitionChoreography(self, NO);
    }
}

%end
