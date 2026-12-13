#import "DKInteractionAnimations.h"
#import "DKInteractionMotion.h"
#import "DKChatGlassStore.h"
#import "DKSettingsInternal.h"
#import "DKCommentGlass.h"
#import "DKKeys.h"
#import "DKFeedImmersionGeometry.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// All transient feedback is additive. Never replace a host transform or delay its action.
static BOOL gMotionEnabled;
static __weak UITouch *gPressTouch;
static __weak UIView *gPressedView;
static CGPoint gPressOrigin;
static NSTimeInterval gPressStart;
static __weak CAGradientLayer *gPressLight;
static BOOL gPressInList;
static BOOL gPressSwitch;
static BOOL gPressDragged;
static NSString *const DKPressKey = @"dye.interaction.press";
static NSString *const DKPageKey = @"dye.interaction.page";
static NSString *const DKInputKey = @"dye.interaction.input";

static NSValue *DKMotionPose(CGFloat scale, CGFloat y) {
    CATransform3D pose = CATransform3DMakeScale(scale, scale, 1);
    pose.m42 = y;
    return [NSValue valueWithCATransform3D:pose];
}

// DUXSettingSwitch wraps a UISwitch. Let UIKit move its own lens across
// the track and add only the temporary swell, never a second value change.
static UIView *DKSwitchLens(UIView *root, NSUInteger depth) {
    if (!depth) return nil;
    for (UIView *child in root.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"_UILiquidLensView")]) return child;
        UIView *lens = DKSwitchLens(child, depth - 1);
        if (lens) return lens;
    }
    return nil;
}

static void DKMotionPlay(UIView *view, NSString *key, NSArray<NSValue *> *poses,
                         CFTimeInterval duration) {
    if (!view || !gMotionEnabled) return;
    CAKeyframeAnimation *animation = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
    animation.additive = YES;
    animation.values = poses;
    animation.duration = duration;
    // Ease each leg separately so the rebound is visible even on quick taps.
    NSMutableArray *curves = [NSMutableArray array];
    CAMediaTimingFunction *curve = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    for (NSUInteger i = 1; i < poses.count; i++) [curves addObject:curve];
    animation.timingFunctions = curves;
    [view.layer addAnimation:animation forKey:key];
}

BOOL DKInteractionMotionEnabled(void) {
    return gMotionEnabled;
}

// Search is driven by editing and empty/nonempty edges, never by each
// keystroke. Animate the material separately from the text/caret.
void DKInteractionSearchMotion(UIView *surface, UIView *button, UIView *panel, BOOL opening) {
    if (!gMotionEnabled) return;
    NSValue *rest = DKMotionPose(1, 0);
    if (surface && !surface.hidden) {
        CATransform3D stretch = CATransform3DMakeScale(opening ? 1.012 : 0.992, opening ? 1.075 : 0.954, 1);
        DKMotionPlay(surface, DKInputKey, @[rest, [NSValue valueWithCATransform3D:stretch], rest],
                     opening ? 0.30 : 0.20);
    }
    if (button && !button.hidden) {
        CATransform3D pinch = CATransform3DMakeScale(opening ? 0.62 : 0.84, 0.82, 1);
        pinch.m41 = (button.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? 1 : -1)
            * (opening ? 8 : 4);
        DKMotionPlay(button, DKInputKey, @[[NSValue valueWithCATransform3D:pinch], DKMotionPose(1.06, 0), rest],
                     opening ? 0.25 : 0.20);
    }
    if (panel && !panel.hidden && panel.superview) {
        // Keep the upper edge just under the field as the results unfold.
        CATransform3D start = CATransform3DMakeScale(0.995, 0.975, 1);
        start.m42 = -CGRectGetHeight(panel.bounds) * 0.0125;
        DKMotionPlay(panel, DKPageKey, @[[NSValue valueWithCATransform3D:start], rest], opening ? 0.25 : 0.20);
    }
}

static UIView *DKPressTarget(UIView *hit, UIWindow *window, CGPoint point) {
    UIView *candidate = nil;
    static Class dock, notification, settingSwitch, noteTop, noteBottom, input;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        settingSwitch = NSClassFromString(@"DUXSettingSwitch");
        noteTop = NSClassFromString(@"AWEUGCKMPImpl.FullPageFeedKMPTopBarView");
        noteBottom = NSClassFromString(@"AWEUGCKMPImpl.FullPageFeedKMPBottomBarView");
        input = NSClassFromString(@"AWECommentInputViewSwiftImpl.CommentInputContainerView");
        dock = NSClassFromString(@"DKInstagramDockView");
        notification = NSClassFromString(@"AWEInnerPushCommonView");
    });
    for (UIView *v = hit; v && ![v isKindOfClass:UIWindow.class]; v = v.superview) {
        // This switch previews the committed ON state in its change callback.
        // Don't play an identical release pulse while switching it OFF.
        if ([v isKindOfClass:%c(AWESettingsTableViewCell)] && [v respondsToSelector:@selector(itemModel)]
            && [((AWESettingsTableViewCell *)v).itemModel.identifier isEqualToString:DKKeyInteractionAnimations])
            return nil;
        // The KMP hit is the entire Compose surface. Its glass is a sibling
        // below it, so a UIControl-only lookup never reaches the tapped capsule.
        if ([v isKindOfClass:noteTop] || [v isKindOfClass:noteBottom] || (!candidate && [v isKindOfClass:input])) {
            CGPoint local = [window convertPoint:point toView:v];
            for (UIView *child in v.subviews) {
                if ([child isKindOfClass:DKChatGlassView.class] && !child.hidden && CGRectContainsPoint(child.frame, local))
                    return child;
            }
        }
        if ([v isKindOfClass:settingSwitch] || [v isKindOfClass:UISwitch.class]) {
            if ([v isKindOfClass:UIControl.class] && !((UIControl *)v).enabled) return nil;
            candidate = v;
        }
        // Leave the Dock lens, sliders and text selection to their own tracking.
        if ([v isKindOfClass:UITabBar.class] || [v isKindOfClass:dock]
            || [v isKindOfClass:UISlider.class] || [v isKindOfClass:%c(AWEFeedProgressSlider)]
            || [v isKindOfClass:%c(AWEDPlayerProgressContainerView)]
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

static CATransform3D DKPressPresentation(UIView *view) {
    CALayer *layer = view.layer;
    CALayer *visible = layer.presentationLayer;
    if (!visible || ![layer animationForKey:DKPressKey]) return CATransform3DIdentity;
    return CATransform3DConcat(visible.transform, CATransform3DInvert(layer.transform));
}

// Match the reference's press (omega 16, damping ratio .60), critically
// damped tracking and half-second release. No timer runs while held still.
static void DKPressSpring(UIView *view, CATransform3D from, CATransform3D to,
                          CGFloat omega, CGFloat dampingRatio, BOOL hold) {
    CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"transform"];
    spring.additive = YES;
    spring.fromValue = [NSValue valueWithCATransform3D:from];
    spring.toValue = [NSValue valueWithCATransform3D:to];
    spring.mass = 1;
    spring.stiffness = omega * omega;
    spring.damping = 2 * omega * dampingRatio;
    spring.duration = spring.settlingDuration;
    if (hold) {
        spring.fillMode = kCAFillModeForwards;
        spring.removedOnCompletion = NO;
    }
    [view.layer addAnimation:spring forKey:DKPressKey];
}

static void DKTrackPress(UIView *view, UIWindow *window, CGPoint point, BOOL began) {
    CGRect frame = [view convertRect:view.bounds toView:window];
    CGFloat w = CGRectGetWidth(frame), h = CGRectGetHeight(frame), size = MAX(w, h);
    gPressDragged |= hypot(point.x - gPressOrigin.x, point.y - gPressOrigin.y) > 6;
    if (gPressSwitch) {
        // UIKit owns the switch track and value. Touch only the knob.
        if (began) DKPressSpring(view, DKPressPresentation(view), CATransform3DMakeScale(1.14, 1.14, 1), 22, 0.74, YES);
        return;
    }
    CGFloat dx = DKInteractionPull(size, point.x - gPressOrigin.x, point.x - MIN(MAX(point.x, CGRectGetMinX(frame)), CGRectGetMaxX(frame)));
    CGFloat dy = DKInteractionPull(size, point.y - gPressOrigin.y, point.y - MIN(MAX(point.y, CGRectGetMinY(frame)), CGRectGetMaxY(frame)));
    CGFloat sx = DKInteractionStretch(size, w, dx), sy = DKInteractionStretch(size, h, dy);
    CGFloat swell = DKInteractionSwell(w, h, gPressInList);
    CATransform3D pose = CATransform3DMakeScale((1 + swell) * sx / sqrt(sy), (1 + swell) * sy / sqrt(sx), 1);
    pose.m41 = dx;
    pose.m42 = dy;
    DKPressSpring(view, DKPressPresentation(view), pose, began ? 16 : 2 * M_PI / (0.18 + size * 0.0005),
                  began ? 0.60 : 1, YES);

    if (![view isKindOfClass:DKChatGlassView.class]) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (began) {
        CAGradientLayer *light = [CAGradientLayer layer];
        light.type = kCAGradientLayerRadial;
        light.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.30].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
        light.frame = view.bounds;
        light.cornerRadius = CGRectGetHeight(view.bounds) * 0.5;
        [((DKChatGlassView *)view).contentView.layer addSublayer:light];
        gPressLight = light;
    }
    CGFloat x = MIN(1, MAX(0, (point.x - CGRectGetMinX(frame)) / MAX(1, w)));
    CGFloat y = MIN(1, MAX(0, (point.y - CGRectGetMinY(frame)) / MAX(1, h)));
    gPressLight.startPoint = CGPointMake(x, y);
    gPressLight.endPoint = CGPointMake(x + h / MAX(1, w), y + 1);
    [CATransaction commit];
}

static void DKPressPulse(UIView *view, CATransform3D from) {
    BOOL row = [view isKindOfClass:UITableViewCell.class] || [view isKindOfClass:UICollectionViewCell.class];
    CGFloat swell = DKInteractionSwell(CGRectGetWidth(view.bounds), CGRectGetHeight(view.bounds), row);
    DKMotionPlay(view, DKPressKey, @[[NSValue valueWithCATransform3D:from], DKMotionPose(1 + swell, 0),
        DKMotionPose(1 - 0.24 * swell, 0), DKMotionPose(1, 0)], 0.42);
}

static void DKPulseSwitchLens(UIView *control) {
    UIView *lens = DKSwitchLens(control, 5);
    DKMotionPlay(lens, DKPressKey, @[DKMotionPose(1, 0), DKMotionPose(1.30, 0),
                 DKMotionPose(0.94, 0), DKMotionPose(1, 0)], 0.46);
}

static void DKReleasePress(BOOL cancelled) {
    UIView *view = gPressedView;
    NSTimeInterval held = gPressTouch.timestamp - gPressStart;
    gPressedView = nil;
    gPressTouch = nil;
    [gPressLight removeFromSuperlayer];
    gPressLight = nil;
    if (!view) return;
    CATransform3D from = DKPressPresentation(view);
    [view.layer removeAnimationForKey:DKPressKey];
    if (!gMotionEnabled || !view.window) return;
    if (!cancelled && !gPressDragged && held < 0.14) {
        DKPressPulse(view, from);
    } else {
        DKPressSpring(view, from, CATransform3DIdentity, cancelled ? 32 : 2 * M_PI / 0.5,
                      cancelled ? 1 : 0.58, NO);
    }
}

void DKInteractionObserveTouches(UIWindow *window, UIEvent *event) {
    if (!gMotionEnabled || event.type != UIEventTypeTouches || window.windowLevel > UIWindowLevelAlert) return;
    NSSet<UITouch *> *touches = [event touchesForWindow:window];
    if (touches.count != 1) {
        if (gPressTouch.window == window) DKReleasePress(YES);
        return;
    }
    UITouch *touch = touches.anyObject;
    if (touch.phase == UITouchPhaseBegan) {
        if (gPressTouch) DKReleasePress(YES);
        CGPoint point = [touch locationInView:window];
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
    } else if (touch == gPressTouch) {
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
            || (touch.phase == UITouchPhaseEnded && !CGRectContainsPoint(CGRectInset(frame, -6, -6), pt)))) {
            DKReleasePress(YES);
            return;
        }
        if (touch.phase == UITouchPhaseEnded) DKReleasePress(NO);
        else if (touch.phase == UITouchPhaseMoved) DKTrackPress(view, window, pt, NO);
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
    [view.layer removeAnimationForKey:DKPageKey];
    if (transition.initiallyInteractive) {
        if (!entering) return;
        __weak UIView *weakView = view;
        [transition animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            UIView *landed = weakView;
            if (context.isCancelled || !landed.window || !gMotionEnabled) return;
            DKMotionPlay(landed, DKPageKey, @[DKMotionPose(1, 0), DKMotionPose(1.007, 0), DKMotionPose(1, 0)], 0.22);
        }];
        return;
    }
    // The host animates the leaving page. A second shrink-and-return on
    // departure makes the departing surface bounce back into view.
    if (!entering) return;
    NSValue *rest = DKMotionPose(1, 0);
    DKMotionPlay(view, DKPageKey, @[DKMotionPose(panel ? 0.968 : 0.986, panel ? 10 : 0),
        DKMotionPose(panel ? 1.004 : 1.002, 0), rest], panel ? 0.34 : 0.29);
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
    UIView *surface = DKCommentGlassCurrentField();
    if (!surface || ![surface isDescendantOfView:container]) surface = field.superview;
    if (!surface || CGRectGetHeight(surface.bounds) > 180) return;
    DKMotionPlay(surface, DKInputKey, @[DKMotionPose(1, 0), DKMotionPose(editing ? 1.013 : 0.991, 0),
                 DKMotionPose(1, 0)], editing ? 0.28 : 0.20);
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
        DKMotionPlay(self, DKPageKey, @[DKMotionPose(0.89, -22), DKMotionPose(1.026, 3), DKMotionPose(1, 0)], 0.46);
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

// The HUD and video are siblings. Scaling their common ancestor changes
// convertRect: while the Dock is measuring the author and progress track.
static CALayer *DKMotionMediaLayer(UITableViewCell *cell) {
    for (UIView *root in cell.contentView.subviews) {
        for (UIView *view in root.subviews) {
            if ([view.nextResponder isKindOfClass:%c(AWEDPlayerViewController_Merge)]) return view.layer;
            if (![view.nextResponder isKindOfClass:%c(RichContentContainerViewController)]) continue;
            for (UIView *content in view.subviews)
                for (UIView *strip in content.subviews)
                    if ([strip isKindOfClass:%c(AWEStoryContainerCollectionView)]) return strip.layer;
        }
    }
    return nil;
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
        layers[slot] = DKMotionMediaLayer(cell);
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
        if (gPressTouch || gPressedView) DKReleasePress(YES);
        if (gMovingTable) DKMotionFinishFeed();
    }
}

%ctor {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ DKKeyInteractionAnimations: @NO }];
    DKSettingsRegister(DKKeyInteractionAnimations, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyInteractionAnimations, @"交互动画",
            @"按住按钮会放大，拖动时跟手拉伸，松开回弹。为开关、点赞、评论、搜索输入与结果、主页、消息、聊天、通知与上下刷视频添加动画。默认关闭，系统开启「减弱动态效果」时暂停。");
        return DKSettingsOnChange(item, ^{
            DKMotionRefresh();
            if (!gMotionEnabled) return;
            // The enabling tap started with motion off. Preview it on the
            // live row, including when the change came from an accessible tap.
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
        if (gMovingTable) DKMotionFinishFeed();
    }];
    [center addObserverForName:UITextViewTextDidBeginEditingNotification object:nil
                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { DKMotionEditing(note, YES); }];
    [center addObserverForName:UITextViewTextDidEndEditingNotification object:nil
                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { DKMotionEditing(note, NO); }];
    %init;
}
