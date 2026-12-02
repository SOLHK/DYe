#import <UIKit/UIKit.h>
#import "DKTabBarNativeCover.h"
#import <math.h>

// Only the native cover contract is modeled. The production UIKit helper is linked unchanged.
@interface FixtureBar : UIView
@property (nonatomic, strong) UIView *customCoverView;
@property (nonatomic, strong) UIViewPropertyAnimator *showCustomCoverViewAnimator;
@property (nonatomic, strong) UIViewPropertyAnimator *hideCustomCoverViewAnimator;
@property (nonatomic) BOOL displayingCover;
- (BOOL)isDisplayingCustomCoverView;
@end
@implementation FixtureBar
- (BOOL)isDisplayingCustomCoverView { return self.displayingCover; }
@end

@interface PurchaseTarget : NSObject
@property (nonatomic) NSUInteger purchases;
- (void)buy:(id)sender;
@end
@implementation PurchaseTarget
- (void)buy:(id)sender { self.purchases++; }
@end

static NSUInteger checks;
static void expect(BOOL condition, NSString *message) {
    checks++;
    if (!condition) @throw [NSException exceptionWithName:@"Regression" reason:message userInfo:nil];
}
static void waitFor(BOOL (^condition)(void), NSString *message) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1.0];
    while (!condition() && deadline.timeIntervalSinceNow > 0) {
        [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    expect(condition(), message);
}

static void runTests(UIView *root) {
    FixtureBar *bar = [[FixtureBar alloc] initWithFrame:CGRectMake(0, 400, 400, 100)];
    [root addSubview:bar];
    UIButton *nativeItem = [[UIButton alloc] initWithFrame:CGRectMake(4, 5, 46, 50)];
    nativeItem.transform = CGAffineTransformMakeTranslation(2, -1);
    CGPoint originalCenter = nativeItem.center;
    CGRect originalBounds = nativeItem.bounds;
    nativeItem.alpha = 0.43;
    nativeItem.userInteractionEnabled = NO;
    DKTabBarNativeContentSetSuppressed(nativeItem, YES, YES);
    DKTabBarNativeContentSetSuppressed(nativeItem, YES, YES);
    expect(nativeItem.layer.opacity == 0 && !nativeItem.userInteractionEnabled,
           @"native item stays suppressed during replacement");
    DKTabBarNativeContentSetSuppressed(nativeItem, NO, YES);
    expect(fabs(nativeItem.alpha - 0.43) < 0.001 && !nativeItem.userInteractionEnabled,
           @"restoration recovers native opacity and pre-disabled hit state");
    expect(CGPointEqualToPoint(nativeItem.center, originalCenter)
           && CGRectEqualToRect(nativeItem.bounds, originalBounds)
           && CGAffineTransformEqualToTransform(nativeItem.transform, CGAffineTransformMakeTranslation(2, -1)),
           @"the native item keeps its exact geometry and transform");
    nativeItem.userInteractionEnabled = YES;
    DKTabBarNativeContentSetSuppressed(nativeItem, YES, YES);
    nativeItem.alpha = 0.26;
    DKTabBarNativeContentSetSuppressed(nativeItem, YES, YES);
    DKTabBarNativeContentSetSuppressed(nativeItem, NO, YES);
    expect(fabs(nativeItem.alpha - 0.26) < 0.001 && nativeItem.userInteractionEnabled,
           @"a native alpha update during replacement becomes the restored value");

    UIView *glass = [[UIView alloc] initWithFrame:CGRectMake(12, 0, 300, 62)];
    UIButton *camera = [[UIButton alloc] initWithFrame:CGRectMake(326, 0, 62, 62)];
    [bar addSubview:glass];
    [bar addSubview:camera];
    expect(!DKTabBarNativeCoverApply(bar, glass, camera, YES), @"normal feed has no native cover");
    expect(!glass.hidden && !camera.hidden, @"normal glass and camera stay visible");

    UIView *unrelated = [[UIView alloc] initWithFrame:bar.bounds];
    [bar addSubview:unrelated];
    expect(!DKTabBarNativeCoverApply(bar, glass, camera, YES), @"an unrelated overlay does not hide the dock");
    [unrelated removeFromSuperview];

    UIButton *purchase = [[UIButton alloc] initWithFrame:bar.bounds];
    PurchaseTarget *target = [PurchaseTarget new];
    [purchase addTarget:target action:@selector(buy:) forControlEvents:UIControlEventTouchUpInside];
    bar.customCoverView = purchase;
    [bar insertSubview:purchase atIndex:0];
    bar.displayingCover = YES;
    CGRect nativeFrame = purchase.frame;
    BOOL nativeInteraction = purchase.userInteractionEnabled;
    expect(DKTabBarNativeCoverApply(bar, glass, camera, YES), @"native business cover takes over the dock");
    DKTabBarNativeCoverOrder(bar, glass, camera);
    expect(glass.hidden && camera.hidden, @"both pieces of glass yield together");
    expect(!bar.hidden && bar.alpha == 1, @"parent tab bar visibility stays native");
    expect(!purchase.hidden && purchase.alpha == 1 && purchase.userInteractionEnabled == nativeInteraction,
           @"native cover visibility and interaction stay untouched");
    expect(CGRectEqualToRect(nativeFrame, purchase.frame), @"native purchase geometry stays untouched");
    expect(bar.subviews.lastObject == purchase, @"native cover stays above both glass pieces");
    UIView *hit = [bar hitTest:CGPointMake(180, 30) withEvent:nil];
    expect(hit == purchase, @"purchase control receives touches in the dock region");
    [(UIControl *)hit sendActionsForControlEvents:UIControlEventTouchUpInside];
    expect(target.purchases == 1, @"purchase retains its original action");
    for (NSUInteger i = 0; i < 30; i++) {
        [bar bringSubviewToFront:glass];
        [bar bringSubviewToFront:camera];
        DKTabBarNativeCoverOrder(bar, glass, camera);
        DKTabBarNativeCoverApply(bar, glass, camera, YES);
    }
    expect(bar.subviews.lastObject == purchase && glass.hidden && camera.hidden,
           @"repeated native/plugin reordering never puts the dock over the cover");

    bar.displayingCover = NO;
    expect(DKTabBarNativeCoverApply(bar, glass, camera, YES), @"visible native cover keeps ownership after state flag clears");
    purchase.transform = CGAffineTransformMakeTranslation(0, CGRectGetHeight(bar.bounds) + 1);
    expect(!DKTabBarNativeCoverApply(bar, glass, camera, YES), @"attached cover parked below the bar releases ownership");
    expect(!glass.hidden && !camera.hidden, @"offscreen parked cover restores both glass pieces");
    purchase.transform = CGAffineTransformIdentity;
    purchase.alpha = 0;
    expect(!DKTabBarNativeCoverApply(bar, glass, camera, NO), @"invisible completed cover releases the dock");
    expect(!glass.hidden && camera.hidden, @"a removed camera button is not resurrected after cover dismissal");
    [purchase removeFromSuperview];
    purchase.alpha = 1;
    expect(!DKTabBarNativeCoverApply(bar, glass, camera, YES), @"cached but detached cover does not hide the dock");

    UIView *wrapper = [[UIView alloc] initWithFrame:bar.bounds];
    [wrapper addSubview:purchase];
    [bar insertSubview:wrapper atIndex:0];
    DKTabBarNativeCoverOrder(bar, glass, camera);
    expect(bar.subviews.lastObject == wrapper && purchase.superview == wrapper,
           @"nested native cover preserves its wrapper and stays above the dock");
    wrapper.hidden = YES;
    expect(!DKTabBarNativeCoverApply(bar, glass, camera, YES), @"hidden cover ancestor releases ownership");
    wrapper.hidden = NO;
    expect(DKTabBarNativeCoverApply(bar, glass, camera, YES), @"visible nested cover resumes ownership");
    [purchase removeFromSuperview];
    [wrapper removeFromSuperview];
    [bar addSubview:purchase];

    // UIKit model alpha reaches zero at animation start. The actual transition must retain ownership.
    __block NSUInteger originalCompletions = 0;
    UIViewPropertyAnimator *animator = [[UIViewPropertyAnimator alloc] initWithDuration:1
        curve:UIViewAnimationCurveLinear animations:^{ purchase.alpha = 0; }];
    [animator addCompletion:^(__unused UIViewAnimatingPosition position) { originalCompletions++; }];
    bar.hideCustomCoverViewAnimator = animator;
    [animator startAnimation];
    [animator pauseAnimation];
    expect(animator.state == UIViewAnimatingStateActive && purchase.alpha == 0, @"fixture uses a real active UIKit fade");
    expect(DKTabBarNativeCoverApply(bar, glass, camera, YES), @"dock stays hidden through an active native fade");
    __block NSUInteger refreshes = 0;
    __block BOOL lastActive = YES;
    void (^refresh)(UIView *) = ^(UIView *current) {
        refreshes++;
        lastActive = DKTabBarNativeCoverApply(current, glass, camera, YES);
    };
    DKTabBarNativeCoverObserveTransitions(bar, refresh);
    DKTabBarNativeCoverObserveTransitions(bar, refresh);
    waitFor(^BOOL { return refreshes >= 2; }, @"cover changes are re-read after the native callback");
    bar.customCoverView = nil;
    expect(DKTabBarNativeCoverApply(bar, glass, camera, YES), @"clearing native cover storage cannot reveal the dock mid-animation");
    NSUInteger immediateReads = refreshes;
    [animator stopAnimation:NO];
    [animator finishAnimationAtPosition:UIViewAnimatingPositionEnd];
    waitFor(^BOOL { return refreshes > immediateReads; }, @"native animation completion restores without a layout pass");
    expect(refreshes == immediateReads + 1, @"repeated observation installs one completion per animator");
    expect(originalCompletions == 1, @"original native completion is retained");
    expect(!lastActive && !glass.hidden && !camera.hidden, @"completed cover restores both pieces of glass");

    // An old animation may finish after a new product cover is installed. Its completion re-reads current state.
    purchase.alpha = 1;
    bar.customCoverView = purchase;
    UIViewPropertyAnimator *oldAnimator = [[UIViewPropertyAnimator alloc] initWithDuration:1
        curve:UIViewAnimationCurveLinear animations:^{ purchase.alpha = 0; }];
    bar.hideCustomCoverViewAnimator = oldAnimator;
    [oldAnimator startAnimation];
    [oldAnimator pauseAnimation];
    DKTabBarNativeCoverObserveTransitions(bar, refresh);
    NSUInteger beforeImmediate = refreshes;
    waitFor(^BOOL { return refreshes > beforeImmediate; }, @"replacement test has registered native completion");
    UIButton *replacement = [[UIButton alloc] initWithFrame:bar.bounds];
    [purchase removeFromSuperview];
    [bar addSubview:replacement];
    bar.customCoverView = replacement;
    bar.displayingCover = YES;
    NSUInteger beforeFinish = refreshes;
    [oldAnimator stopAnimation:NO];
    [oldAnimator finishAnimationAtPosition:UIViewAnimatingPositionEnd];
    waitFor(^BOOL { return refreshes > beforeFinish; }, @"old animation completion is processed after replacement");
    expect(lastActive && glass.hidden && camera.hidden, @"old completion never reveals glass over a newer cover");
    expect([bar hitTest:CGPointMake(180, 30) withEvent:nil] == replacement, @"new native cover remains tappable");
    bar.displayingCover = NO;
    [replacement removeFromSuperview];
    bar.customCoverView = nil;
    expect(!DKTabBarNativeCoverApply(bar, glass, camera, YES), @"replacement dismissal restores the dock");

    __weak UIView *releasedBar;
    __block NSUInteger releasedCallbacks = 0;
    @autoreleasepool {
        UIView *temporary = [UIView new];
        releasedBar = temporary;
        DKTabBarNativeCoverObserveTransitions(temporary, ^(__unused UIView *current) { releasedCallbacks++; });
    }
    expect(releasedBar == nil, @"queued refresh does not retain a detached native tab bar");
    __block BOOL drained = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ drained = YES; });
    waitFor(^BOOL { return drained; }, @"weak callback queue drains");
    expect(releasedCallbacks == 0, @"destroyed native tab bar never receives a stale refresh");
    UIView *plain = [UIView new];
    expect(!DKTabBarNativeCoverApply(plain, glass, camera, YES), @"older native classes without cover selectors are safe");
}

@interface TestDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation TestDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *host = [UIViewController new];
    self.window.rootViewController = host;
    [self.window makeKeyAndVisible];
    // Run from a run-loop callback, not a main dispatch-queue block: waitFor pumps the
    // main run loop so the production helper's asynchronous main-queue reads can drain.
    // A main-queue block cannot reenter its own serial queue while it is still running.
    [NSTimer scheduledTimerWithTimeInterval:0.01 repeats:NO block:^(__unused NSTimer *timer) {
        NSString *result;
        @try {
            runTests(host.view);
            result = [NSString stringWithFormat:@"PASS %lu native cover UIKit regression checks\n", (unsigned long)checks];
        } @catch (NSException *exception) {
            result = [NSString stringWithFormat:@"FAIL after %lu checks: %@\n", (unsigned long)checks, exception.reason];
        }
        NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        [result writeToURL:[documents URLByAppendingPathComponent:@"native-cover-result.txt"]
               atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }];
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(TestDelegate.class)); }
}
