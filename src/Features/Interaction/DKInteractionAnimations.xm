#import "DKInteractionAnimations.h"
#import "DKCommentGlass.h"
#import "DKKeys.h"
#import "DKFeedImmersionGeometry.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// All transient feedback is additive. Never replace a host transform or delay its action.
static BOOL gMotionEnabled;
static __weak UITouch *gPressTouch;
static __weak UIView *gPressedView;
static CGPoint gPressOrigin;
static NSString *const DKPressKey = @"dye.interaction.press";
static NSString *const DKPageKey = @"dye.interaction.page";
static NSString *const DKInputKey = @"dye.interaction.input";

static NSValue *DKMotionPose(CGFloat scale, CGFloat y) {
    CATransform3D pose = CATransform3DMakeScale(scale, scale, 1);
    pose.m42 = y;
    return [NSValue valueWithCATransform3D:pose];
}

static void DKMotionPlay(UIView *view, NSString *key, NSArray<NSValue *> *poses,
                         CFTimeInterval duration, BOOL hold) {
    if (!view || !gMotionEnabled) return;
    CAKeyframeAnimation *animation = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
    animation.additive = YES;
    animation.values = poses;
    animation.duration = duration;
    animation.calculationMode = kCAAnimationCubic;
    animation.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.24 :0.72 :0.26 :1.0];
    if (hold) {
        animation.fillMode = kCAFillModeForwards;
        animation.removedOnCompletion = NO;
    }
    [view.layer addAnimation:animation forKey:key];
}

static UIView *DKPressTarget(UIView *hit) {
    UIView *candidate = nil;
    static Class dock, notification;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dock = NSClassFromString(@"DKInstagramDockView");
        notification = NSClassFromString(@"AWEInnerPushCommonView");
    });
    for (UIView *v = hit; v && ![v isKindOfClass:UIWindow.class]; v = v.superview) {
        // Leave the Dock lens, continuous controls and text selection to their own tracking.
        if ([v isKindOfClass:UITabBar.class] || [v isKindOfClass:dock]
            || [v isKindOfClass:UISlider.class] || [v isKindOfClass:UISwitch.class]
            || [v isKindOfClass:UITextView.class] || [v isKindOfClass:UITextField.class]) return nil;
        if (candidate || CGRectIsEmpty(v.bounds) || CGRectGetHeight(v.bounds) > 156) continue;
        if ([v isKindOfClass:UIControl.class]) {
            if (!((UIControl *)v).enabled) return nil;
            candidate = v;
        } else if ([v isKindOfClass:notification] || [v isKindOfClass:UITableViewCell.class]
                   || [v isKindOfClass:UICollectionViewCell.class]) {
            candidate = v;
        } else if (![v isKindOfClass:UIScrollView.class]) {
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

static void DKReleasePress(BOOL cancelled) {
    UIView *view = gPressedView;
    gPressedView = nil;
    gPressTouch = nil;
    if (!view) return;
    CALayer *layer = view.layer;
    CALayer *presentation = layer.presentationLayer;
    CATransform3D base = layer.transform;
    CATransform3D visible = presentation ? presentation.transform : base;
    CGFloat scale = hypot(visible.m11, visible.m12) / MAX(0.01, hypot(base.m11, base.m12));
    scale = MAX(0.90, MIN(1.03, scale));
    [layer removeAnimationForKey:DKPressKey];
    if (!gMotionEnabled || !view.window) return;
    NSValue *end = DKMotionPose(1, 0);
    if (cancelled) {
        DKMotionPlay(view, DKPressKey, @[DKMotionPose(scale, 0), end], 0.11, NO);
    } else {
        CGFloat amount = MIN(0.065, 4.0 / MAX(1.0, CGRectGetWidth(view.bounds)));
        DKMotionPlay(view, DKPressKey, @[DKMotionPose(scale, 0), DKMotionPose(MIN(scale, 1 - amount), 0),
                     DKMotionPose(1 + 0.33 * amount, 0), end], 0.27, NO);
    }
}

void DKInteractionObserveTouches(UIWindow *window, UIEvent *event) {
    if (!gMotionEnabled || event.type != UIEventTypeTouches || window.windowLevel > UIWindowLevelAlert) return;
    NSSet<UITouch *> *touches = [event touchesForWindow:window];
    if (touches.count != 1) {
        if (gPressedView.window == window) DKReleasePress(YES);
        return;
    }
    UITouch *touch = touches.anyObject;
    if (touch.phase == UITouchPhaseBegan) {
        if (gPressedView) DKReleasePress(YES);
        UIView *target = DKPressTarget(touch.view);
        if (!target) return;
        gPressTouch = touch;
        gPressedView = target;
        gPressOrigin = [touch locationInView:window];
        CGFloat scale = 1 - MIN(0.065, 4.0 / MAX(1.0, CGRectGetWidth(target.bounds)));
        DKMotionPlay(target, DKPressKey, @[DKMotionPose(1, 0), DKMotionPose(scale, 0)], 0.095, YES);
    } else if (touch == gPressTouch) {
        CGPoint point = [touch locationInView:window];
        if (touch.phase == UITouchPhaseCancelled || hypot(point.x - gPressOrigin.x, point.y - gPressOrigin.y) > 10)
            DKReleasePress(YES);
        else if (touch.phase == UITouchPhaseEnded) DKReleasePress(NO);
    }
}

// Navigation owns frame, progress and cancellation. During an interactive pop only
// add the landing feedback once the user has actually committed the transition.
static void DKMotionPage(UIViewController *controller, BOOL entering, BOOL panel) {
    if (!gMotionEnabled) return;
    UIView *view = controller.viewIfLoaded;
    if (panel) {
        UIView *slot = DKCommentGlassCurrentSlot();
        if (slot && [slot isDescendantOfView:view]) view = slot;
    }
    if (!view) return;
    id<UIViewControllerTransitionCoordinator> transition = controller.transitionCoordinator;
    if (transition.isInteractive) {
        __weak UIView *weakView = view;
        [transition notifyWhenInteractionChangesUsingBlock:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            if (context.isCancelled || !gMotionEnabled) return;
            DKMotionPlay(weakView, DKPageKey, @[DKMotionPose(1, 0), DKMotionPose(0.992, 0), DKMotionPose(1, 0)],
                         0.18, NO);
        }];
        return;
    }
    double duration = transition.transitionDuration;
    duration = duration > 0 ? MIN(0.34, duration) : (entering ? 0.29 : 0.20);
    NSValue *rest = DKMotionPose(1, 0);
    NSArray *poses = entering ? @[DKMotionPose(panel ? 0.975 : 0.986, panel ? 13 : 4), rest]
                              : @[rest, DKMotionPose(0.987, panel ? 7 : 0), rest];
    DKMotionPlay(view, DKPageKey, poses, duration, NO);
}

static void DKMotionEditing(NSNotification *note, BOOL editing) {
    if (!gMotionEnabled || ![note.object isKindOfClass:UIView.class]) return;
    UIView *field = note.object;
    UIView *container = DKCommentGlassCurrentInputContainer();
    if (!container || ![field isDescendantOfView:container]) {
        container = nil;
        for (UIView *v = field; v; v = v.superview) {
            if ([v isKindOfClass:NSClassFromString(@"AWECommentInputViewSwiftImpl.CommentInputContainerView")]
                || [v isKindOfClass:NSClassFromString(@"IESIMGrowingTextView")]) {
                container = v;
                break;
            }
        }
    }
    if (!container) return;
    DKMotionPlay(container, DKInputKey, @[DKMotionPose(1, 0), DKMotionPose(editing ? 1.012 : 0.988, editing ? -3 : 2),
                 DKMotionPose(1, 0)], 0.26, NO);
}

%hook AWECommentContainerViewController
- (void)viewWillAppear:(BOOL)animated { %orig; DKMotionPage(self, YES, YES); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, YES); }
%end

%hook AWECommentFullScreenContainerViewController
- (void)viewWillAppear:(BOOL)animated { %orig; DKMotionPage(self, YES, YES); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, YES); }
%end

@interface AWEUserDetailViewControllerV2 : UIViewController @end
@interface AWEUserHomeViewControllerV2 : UIViewController @end
@interface AWEIMMessageTabRootViewController : UIViewController @end

%hook AWEUserDetailViewControllerV2
- (void)viewWillAppear:(BOOL)animated { %orig; DKMotionPage(self, YES, NO); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, NO); }
%end

%hook AWEUserHomeViewControllerV2
- (void)viewWillAppear:(BOOL)animated { %orig; DKMotionPage(self, YES, NO); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, NO); }
%end

%hook AWEIMMessageTabRootViewController
- (void)viewWillAppear:(BOOL)animated { %orig; DKMotionPage(self, YES, NO); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, NO); }
%end

%hook AWEIMMessageBaseViewController
- (void)viewWillAppear:(BOOL)animated { %orig; DKMotionPage(self, YES, NO); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, NO); }
%end

%hook AWEInnerPushCommonView
- (void)didMoveToWindow {
    %orig;
    if (self.window && gMotionEnabled)
        DKMotionPlay(self, DKPageKey, @[DKMotionPose(0.965, -9), DKMotionPose(1.004, 0), DKMotionPose(1, 0)], 0.32, NO);
}
%end

// Follow the existing table offset, without a second pan recognizer, timer or scroll command.
// Only full-page cells are eligible. Leave any host-owned sublayer transform intact.
static __weak UITableView *gMovingTable;
static __weak CALayer *gPageLayers[2];
static CGFloat gPageScale[2];

static void DKMotionSetPageScale(NSUInteger slot, CALayer *layer, CGFloat scale) {
    CALayer *previous = gPageLayers[slot];
    if (previous && CATransform3DEqualToTransform(previous.sublayerTransform,
            CATransform3DMakeScale(gPageScale[slot], gPageScale[slot], 1))) {
        if (previous == layer && fabs(scale - gPageScale[slot]) < 0.00002 && scale != 1) return;
        if (previous != layer || scale == 1) previous.sublayerTransform = CATransform3DIdentity;
    } else {
        previous = nil;
    }
    gPageLayers[slot] = nil;
    if (!layer || scale == 1 || (layer != previous && !CATransform3DIsIdentity(layer.sublayerTransform))) return;
    layer.sublayerTransform = CATransform3DMakeScale(scale, scale, 1);
    gPageLayers[slot] = layer;
    gPageScale[slot] = scale;
}

static void DKMotionFinishFeed(void) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKMotionSetPageScale(0, nil, 1);
    DKMotionSetPageScale(1, nil, 1);
    [CATransaction commit];
    gMovingTable = nil;
}

static void DKMotionScroll(UITableView *table) {
    if (!table.window || (!table.dragging && !table.decelerating)) {
        if (table == gMovingTable) DKMotionFinishFeed();
        return;
    }
    if (table != gMovingTable) {
        if (gMovingTable) DKMotionFinishFeed();
        gMovingTable = table;
    }
    CGFloat height = CGRectGetHeight(table.bounds);
    if (height < 200) {
        DKMotionFinishFeed();
        return;
    }
    CGFloat top = table.contentOffset.y + table.adjustedContentInset.top;
    CALayer *layers[2] = {};
    CGFloat scales[2] = {1, 1};
    for (UITableViewCell *cell in table.visibleCells) {
        CGRect frame = cell.frame;
        if (fabs(CGRectGetHeight(frame) - height) > 1) continue;
        CGFloat delta = CGRectGetMinY(frame) - top;
        NSUInteger slot = delta > 0 ? 1 : 0;
        layers[slot] = cell.contentView.layer;
        scales[slot] = DKFeedInteractionScale(delta, height);
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (gPageLayers[0] && gPageLayers[0] == layers[1]) DKMotionSetPageScale(0, nil, 1);
    if (gPageLayers[1] && gPageLayers[1] == layers[0]) DKMotionSetPageScale(1, nil, 1);
    DKMotionSetPageScale(0, layers[0], scales[0]);
    DKMotionSetPageScale(1, layers[1], scales[1]);
    [CATransaction commit];
}

%hook AWEFeedTableViewController
- (void)scrollViewDidScroll:(UIScrollView *)scroll {
    %orig;
    if (gMotionEnabled && scroll == self.tableView) DKMotionScroll(self.tableView);
}
- (void)scrollViewDidEndDragging:(UIScrollView *)scroll willDecelerate:(BOOL)coast {
    %orig;
    if (!coast && scroll == gMovingTable) DKMotionFinishFeed();
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scroll {
    %orig;
    if (scroll == gMovingTable) DKMotionFinishFeed();
}
%end

%hook AWEAwemeDetailTableViewController
- (void)scrollViewDidScroll:(UIScrollView *)scroll {
    %orig;
    if (gMotionEnabled && scroll == self.tableView) DKMotionScroll(self.tableView);
}
- (void)scrollViewDidEndDragging:(UIScrollView *)scroll willDecelerate:(BOOL)coast {
    %orig;
    if (!coast && scroll == gMovingTable) DKMotionFinishFeed();
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scroll {
    %orig;
    if (scroll == gMovingTable) DKMotionFinishFeed();
}
%end

%hook AWEFeedDataSafeTableView
- (void)didMoveToWindow {
    %orig;
    if (self == gMovingTable && !self.window) DKMotionFinishFeed();
}
%end

static void DKMotionRefresh(void) {
    gMotionEnabled = DKPrefBool(DKKeyInteractionAnimations) && !UIAccessibilityIsReduceMotionEnabled();
    if (!gMotionEnabled) {
        if (gPressedView) DKReleasePress(YES);
        if (gMovingTable) DKMotionFinishFeed();
    }
}

%ctor {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ DKKeyInteractionAnimations: @NO }];
    DKSettingsRegister(DKKeyInteractionAnimations, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyInteractionAnimations, @"交互动画",
            @"为按钮、点赞、评论和输入框、个人主页、消息、聊天、通知与上下刷视频添加动画。默认关闭，独立于底栏物理引擎和信息流连滑。");
        return DKSettingsOnChange(item, ^{ DKMotionRefresh(); });
    });
    DKMotionRefresh();
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil
                         queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) { DKMotionRefresh(); }];
    [center addObserverForName:UIApplicationWillResignActiveNotification object:nil
                         queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
        if (gPressedView) DKReleasePress(YES);
        if (gMovingTable) DKMotionFinishFeed();
    }];
    [center addObserverForName:UITextViewTextDidBeginEditingNotification object:nil
                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { DKMotionEditing(note, YES); }];
    [center addObserverForName:UITextViewTextDidEndEditingNotification object:nil
                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { DKMotionEditing(note, NO); }];
    %init;
}
