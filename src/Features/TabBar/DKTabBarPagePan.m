//
//  DKTabBarPagePan.m
//  底栏多页面手势分流：支持消息、个人主页、商城、双列流等所有底栏根页触发 TikTok / Siriai 交互，
//  同时与原生 AWEFeedTableView 手势严格互斥，并拦截推页、弹窗、评论覆盖层与横向条误触。
//

#import "DKTabBarPagePan.h"
#import "DKSiriaiDockMotion.h"
#import <UIKit/UIGestureRecognizerSubclass.h>

static const CGFloat kDKMinVerticalScrollHeight = 160.0;
static const CGFloat kDKMinShortListHeight = 260.0;
static const CGFloat kDKTopBarGuardHeight = 48.0;

@implementation DKTabBarTapDelivery {
    BOOL _nativeDelivered;
    NSMapTable<UITabBarItem *, NSMutableArray<NSNumber *> *> *_pending;
}

- (void)beginItem:(UITabBarItem *)item {
    _pressedItem = item;
    _nativeDelivered = NO;
}

- (NSMutableArray<NSNumber *> *)pendingFor:(UITabBarItem *)item atTime:(NSTimeInterval)time {
    NSMutableArray<NSNumber *> *times = [_pending objectForKey:item];
    while (times.count && times.firstObject.doubleValue < time) [times removeObjectAtIndex:0];
    return times;
}

- (BOOL)finishAtTime:(NSTimeInterval)time {
    UITabBarItem *item = _pressedItem;
    _pressedItem = nil;
    if (!item || _nativeDelivered) return NO;
    if (!_pending) _pending = [NSMapTable weakToStrongObjectsMapTable];
    NSMutableArray<NSNumber *> *times = [self pendingFor:item atTime:time];
    if (!times) {
        times = [NSMutableArray array];
        [_pending setObject:times forKey:item];
    }
    [times addObject:@(time + 0.48)];
    return YES;
}

- (BOOL)consumeNativeItem:(UITabBarItem *)item atTime:(NSTimeInterval)time {
    NSMutableArray<NSNumber *> *times = [self pendingFor:item atTime:time];
    if (times.count) {
        [times removeObjectAtIndex:0];
        return YES;
    }
    if (_pressedItem == item) {
        if (_nativeDelivered) return YES;
        _nativeDelivered = YES;
    }
    return NO;
}
@end

@implementation DKTabBarFastTapRecognizer {
    CGPoint _startInWindow;
    CFTimeInterval _startTime;
    DKTabBarTapDelivery *_delivery;
}

- (instancetype)init {
    if ((self = [super initWithTarget:nil action:NULL])) {
        self.cancelsTouchesInView = NO;
        self.delaysTouchesBegan = NO;
        self.delaysTouchesEnded = NO;
    }
    return self;
}

- (void)reset {
    [super reset];
    [_delivery beginItem:nil];
}

- (UITabBarItem *)itemAtTouch:(UITouch *)touch {
    UIView *platter = self.platter;
    UITabBar *bar = (UITabBar *)self.view;
    if (!platter || ![platter isDescendantOfView:bar]) return nil;
    NSArray<UITabBarItem *> *items = bar.items;
    CGFloat width = CGRectGetWidth(platter.bounds);
    CGPoint point = [touch locationInView:platter];
    if (!items.count || width <= 0 || !CGRectContainsPoint(CGRectInset(platter.bounds, -6, -10), point)) return nil;
    NSUInteger column = (NSUInteger)floor(MIN(0.9999, MAX(0.0, point.x / width)) * items.count);
    return items[bar.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft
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
    if (!item || !touch || touch.timestamp - _startTime > 0.38 ||
        ![self touchStayedWithinTap:touch] || item != [self itemAtTouch:touch]) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    BOOL forward = [_delivery finishAtTime:CACurrentMediaTime()];
    self.state = UIGestureRecognizerStateEnded;
    if (forward && self.onTap) self.onTap(item);
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    self.state = UIGestureRecognizerStateCancelled;
}

@end

UITabBarController *DKTabBarControllerForView(UIView *view) {
    for (UIResponder *responder = view; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:UITabBarController.class]) {
            return (UITabBarController *)responder;
        }
    }
    return nil;
}

BOOL DKTabBarHostIsVisibleOnScreen(UIView *host, UIView *bar) {
    if (!host || host.isHidden || !bar || !bar.window || bar.window.windowLevel != UIWindowLevelNormal) return NO;
    // SiriAI 收缩/隐藏短线期会将 host(gBar).alpha 设为 0，仅校验宿主底栏容器链（host.superview 起）的可见性。
    for (UIView *view = host.superview; view; view = view.superview) {
        if (view.isHidden || view.alpha <= 0.01) return NO;
    }
    if (bar.isHidden || bar.alpha <= 0.01) return NO;
    CGRect barFrame = [bar convertRect:bar.bounds toView:bar.window];
    CGFloat barW = CGRectGetWidth(barFrame);
    CGFloat barH = CGRectGetHeight(barFrame);
    if (barW <= 1.0 || barH <= 1.0) return NO;
    CGRect visible = CGRectIntersection(barFrame, bar.window.bounds);
    return !CGRectIsEmpty(visible)
        && CGRectGetWidth(visible) >= barW * 0.5
        && CGRectGetHeight(visible) >= barH * 0.5;
}

BOOL DKTabBarScrollViewIsVerticalCandidate(UIScrollView *scrollView) {
    if (!scrollView || !scrollView.isScrollEnabled || scrollView.isHidden || scrollView.alpha <= 0.01) {
        return NO;
    }
    CGFloat boundsW = CGRectGetWidth(scrollView.bounds);
    CGFloat boundsH = CGRectGetHeight(scrollView.bounds);
    if (boundsW <= 1.0 || boundsH < kDKMinVerticalScrollHeight) return NO;

    if ([scrollView isKindOfClass:UICollectionView.class]) {
        UICollectionViewLayout *layout = ((UICollectionView *)scrollView).collectionViewLayout;
        if ([layout isKindOfClass:UICollectionViewFlowLayout.class]
            && ((UICollectionViewFlowLayout *)layout).scrollDirection == UICollectionViewScrollDirectionHorizontal) {
            return NO;
        }
    }

    UIEdgeInsets inset = scrollView.adjustedContentInset;
    CGFloat totalW = scrollView.contentSize.width + inset.left + inset.right;
    CGFloat totalH = scrollView.contentSize.height + inset.top + inset.bottom;
    BOOL canScrollH = scrollView.alwaysBounceHorizontal || (totalW > boundsW + 1.0);
    BOOL canScrollV = scrollView.alwaysBounceVertical || (totalH > boundsH + 1.0);

    // 排除全屏横向分页容器（如个人主页 AWERLPageScrollView、首页频道 AWEFeedSlidingScrollView）。
    if (scrollView.isPagingEnabled && canScrollH && !scrollView.alwaysBounceVertical && totalH <= boundsH + 4.0) {
        return NO;
    }
    if (canScrollV) return YES;

    // 主列表条目较少时（例如个人主页只有 1 条作品、消息页只有几条会话），总内容高可能暂未超过屏幕高，
    // 仍应作为纵向页面列表承接上滑收起与下拉展开。
    if (boundsH >= kDKMinShortListHeight && !scrollView.isPagingEnabled && !canScrollH
        && ([scrollView isKindOfClass:UITableView.class]
            || [scrollView isKindOfClass:UICollectionView.class]
            || scrollView.bounces)
        && (totalH > 1.0 || scrollView.bounces)) {
        return YES;
    }
    return NO;
}

static BOOL DKTabBarViewIsInteractiveControl(UIView *view) {
    static Class topBarClass, progressSliderClass, progressContainerClass, storyProgressClass, insPlayerControlsClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        topBarClass = NSClassFromString(@"AWEFeedTopBarContainer");
        progressSliderClass = NSClassFromString(@"AWEFeedProgressSlider");
        progressContainerClass = NSClassFromString(@"AWEDPlayerProgressContainerView");
        storyProgressClass = NSClassFromString(@"AWEStoryProgressContainerView");
        insPlayerControlsClass = NSClassFromString(@"DKInstagramPlayerControlsView");
    });
    return (topBarClass && [view isKindOfClass:topBarClass])
        || (progressSliderClass && [view isKindOfClass:progressSliderClass])
        || (progressContainerClass && [view isKindOfClass:progressContainerClass])
        || (storyProgressClass && [view isKindOfClass:storyProgressClass])
        || (insPlayerControlsClass && [view isKindOfClass:insPlayerControlsClass])
        || [view isKindOfClass:UISlider.class]
        || [view isKindOfClass:UISwitch.class]
        || [view isKindOfClass:UITextField.class]
        || [view isKindOfClass:UITextView.class]
        || [view isKindOfClass:UIPickerView.class];
}

static BOOL DKTabBarResponderIsBlockedOverlay(UIView *touchView, UIViewController *stopController) {
    static Class commentContainerClass;
    static Class commentInnerClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        commentContainerClass = NSClassFromString(@"AWECommentContainerViewController");
        commentInnerClass = NSClassFromString(@"AWECommentPanelContainerSwiftImpl.CommentContainerInnerViewController");
    });
    if (!commentContainerClass && !commentInnerClass) return NO;
    for (UIResponder *responder = touchView; responder && responder != stopController; responder = responder.nextResponder) {
        if ((commentContainerClass && [responder isKindOfClass:commentContainerClass])
            || (commentInnerClass && [responder isKindOfClass:commentInnerClass])) {
            return YES;
        }
    }
    return NO;
}

DKTabBarPageTouchRoute DKTabBarClassifyPageTouch(
    UITabBarController *tabController,
    UIView *host,
    UIView *bar,
    UIView *plusKey,
    UIView *touchView,
    CGPoint locationInWindow,
    BOOL (^isNativeFeedTable)(UITableView *table),
    UIScrollView * __autoreleasing *outPrimary,
    UIScrollView * __autoreleasing *outOuter) {
    if (outPrimary) *outPrimary = nil;
    if (outOuter) *outOuter = nil;

    if (!tabController || !touchView || !DKTabBarHostIsVisibleOnScreen(host, bar)) {
        return DKTabBarPageTouchRouteIgnore;
    }
    if ([touchView isDescendantOfView:bar]) return DKTabBarPageTouchRouteIgnore;
    if (plusKey && [touchView isDescendantOfView:plusKey]) return DKTabBarPageTouchRouteIgnore;

    UIViewController *presented = tabController.presentedViewController;
    if (presented && !presented.isBeingDismissed) return DKTabBarPageTouchRouteIgnore;

    UIViewController *selected = tabController.selectedViewController;
    if (!selected || !selected.isViewLoaded) return DKTabBarPageTouchRouteIgnore;

    UIViewController *rootContent = selected;
    if ([selected isKindOfClass:UINavigationController.class]) {
        UINavigationController *nav = (UINavigationController *)selected;
        UIViewController *navPresented = nav.presentedViewController;
        if (navPresented && !navPresented.isBeingDismissed) return DKTabBarPageTouchRouteIgnore;
        UIViewController *root = nav.viewControllers.firstObject;
        if (!root || nav.topViewController != root) return DKTabBarPageTouchRouteIgnore;
        UIViewController *visible = nav.visibleViewController;
        if (visible && visible != root && !(visible == navPresented && visible.isBeingDismissed)) {
            return DKTabBarPageTouchRouteIgnore;
        }
        rootContent = root;
    }
    UIViewController *contentPresented = rootContent.presentedViewController;
    if (contentPresented && !contentPresented.isBeingDismissed) return DKTabBarPageTouchRouteIgnore;
    if (!rootContent.isViewLoaded || ![touchView isDescendantOfView:rootContent.view]) {
        return DKTabBarPageTouchRouteIgnore;
    }
    if (DKTabBarResponderIsBlockedOverlay(touchView, rootContent)) {
        return DKTabBarPageTouchRouteIgnore;
    }

    UIScrollView *primary = nil;
    UIScrollView *outer = nil;
    BOOL hitSmallScrollControl = NO;
    UIView *rootView = rootContent.view;
    for (UIView *view = touchView; view; view = view.superview) {
        if (DKTabBarViewIsInteractiveControl(view)) {
            return DKTabBarPageTouchRouteIgnore;
        }
        if ([view isKindOfClass:UITableView.class] && isNativeFeedTable
            && isNativeFeedTable((UITableView *)view)) {
            return DKTabBarPageTouchRouteNativeFeedTable;
        }
        if ([view isKindOfClass:UIScrollView.class]) {
            UIScrollView *scrollView = (UIScrollView *)view;
            if (DKTabBarScrollViewIsVerticalCandidate(scrollView)) {
                if (!primary) primary = scrollView;
                else if (!outer) outer = scrollView;
            } else if (scrollView.isScrollEnabled && CGRectGetHeight(scrollView.bounds) < kDKMinVerticalScrollHeight) {
                hitSmallScrollControl = YES;
            }
        }
        if (view == rootView) break;
    }

    if (primary) {
        if (outPrimary) *outPrimary = primary;
        if (outOuter) *outOuter = outer;
        return DKTabBarPageTouchRoutePageScroll;
    }

    // 兜底：商城 Lynx 自定义滚动容器或消息/主页空态正文区，无纵向 UIScrollView 祖先但位于正文区。
    if (hitSmallScrollControl) return DKTabBarPageTouchRouteIgnore;
    UIWindow *window = bar.window;
    CGFloat topGuard = window.safeAreaInsets.top + kDKTopBarGuardHeight;
    CGRect barFrame = [bar convertRect:bar.bounds toView:window];
    if (locationInWindow.y < topGuard || locationInWindow.y >= CGRectGetMinY(barFrame)) {
        return DKTabBarPageTouchRouteIgnore;
    }
    return DKTabBarPageTouchRoutePageBody;
}
