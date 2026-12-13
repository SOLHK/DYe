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
#import <objc/message.h>
#import <objc/runtime.h>

// All transient feedback is strictly additive on presentation layers.
// Never mutate a host view's model frame/transform or delay its native action.
static BOOL gMotionEnabled;
static __weak UITouch *gPressTouch;
static __weak UIView *gPressedView;
static __weak UIView *gPressedSecondaryIcon;
static CGPoint gPressOrigin;
static NSTimeInterval gPressStart;
static __weak CAGradientLayer *gPressLight;
static BOOL gPressInList;
static BOOL gPressSwitch;
static BOOL gPressDragged;

// Pending bottom-bar tab switch state (unifies INS 5-tab Dock and native 4-tab bar).
static NSInteger gPendingTabDirection = 0;
static CFTimeInterval gPendingTabTimestamp = 0.0;
static CFTimeInterval gLastTabAnimTimestamp = 0.0;

// Comment reply unfold (GlassAccordion staggered sub-reply reveal) state.
static __weak UICollectionView *gReplyUnfoldCollection;
static NSHashTable<UIView *> *gReplyPreExistingCells;
static CFTimeInterval gReplyUnfoldDeadline = 0.0;
static int gReplyUnfoldCount = 0;

static NSString *const DKPressKey = @"dye.interaction.press";
static NSString *const DKPageKey = @"dye.interaction.page";
static NSString *const DKPageFadeKey = @"dye.interaction.pageFade";
static NSString *const DKInputKey = @"dye.interaction.input";
static NSString *const DKTabSwitchKey = @"dye.interaction.tabSwitch";
static NSString *const DKReplyUnfoldKey = @"dye.interaction.replyUnfold";
static NSString *const DKIconAccentKey = @"dye.interaction.iconAccent";

static void DKMotionConfigureHighFPS(CAAnimation *animation) {
    if (!animation) return;
    if (@available(iOS 15.0, *)) {
        animation.preferredFrameRateRange = CAFrameRateRangeMake(80.0f, 120.0f, 120.0f);
    }
}

static CAMediaTimingFunction *DKLiquidDecelCurve(void) {
    return [CAMediaTimingFunction functionWithControlPoints:0.22f :1.0f :0.36f :1.0f];
}

static CAMediaTimingFunction *DKLiquidSoftCurve(void) {
    return [CAMediaTimingFunction functionWithControlPoints:0.25f :0.85f :0.30f :1.0f];
}

static NSValue *DKMotionPose(CGFloat scale, CGFloat y) {
    CATransform3D pose = CATransform3DMakeScale(scale, scale, 1.0);
    pose.m42 = y;
    return [NSValue valueWithCATransform3D:pose];
}

static CATransform3D DKMotionTransformXYScale(CGFloat tx, CGFloat ty, CGFloat sx, CGFloat sy) {
    CATransform3D pose = CATransform3DMakeScale(sx, sy, 1.0);
    pose.m41 = tx;
    pose.m42 = ty;
    return pose;
}

// DUXSettingSwitch wraps a UISwitch. Let UIKit move its own lens across
// the track and add only the temporary swell, never a second value change.
static UIView *DKSwitchLens(UIView *root, NSUInteger depth) {
    if (!depth || !root) return nil;
    for (UIView *child in root.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"_UILiquidLensView")]) return child;
        UIView *lens = DKSwitchLens(child, depth - 1);
        if (lens) return lens;
    }
    return nil;
}

static void DKMotionPlay(UIView *view, NSString *key, NSArray<NSValue *> *poses,
                         CFTimeInterval duration) {
    if (!view || !gMotionEnabled || poses.count < 2) return;
    CAKeyframeAnimation *animation = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
    animation.additive = YES;
    animation.values = poses;
    animation.duration = duration;
    NSMutableArray *curves = [NSMutableArray arrayWithCapacity:poses.count - 1];
    CAMediaTimingFunction *curve = DKLiquidSoftCurve();
    for (NSUInteger i = 1; i < poses.count; i++) {
        [curves addObject:(i + 1 == poses.count) ? DKLiquidDecelCurve() : curve];
    }
    animation.timingFunctions = curves;
    DKMotionConfigureHighFPS(animation);
    [view.layer addAnimation:animation forKey:key];
}

static void DKMotionSpringTransform(UIView *view, NSString *key,
                                    CATransform3D from, CATransform3D to,
                                    CGFloat omega, CGFloat dampingRatio,
                                    CFTimeInterval delay, BOOL hold) {
    if (!view || !gMotionEnabled) return;
    CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"transform"];
    spring.additive = YES;
    spring.fromValue = [NSValue valueWithCATransform3D:from];
    spring.toValue = [NSValue valueWithCATransform3D:to];
    spring.mass = 1.0;
    spring.stiffness = omega * omega;
    spring.damping = 2.0 * omega * dampingRatio;
    CFTimeInterval settle = spring.settlingDuration;
    spring.duration = (settle > 0.05 && settle < 0.75) ? settle : 0.42;
    if (delay > 0.0005) {
        spring.beginTime = [view.layer convertTime:CACurrentMediaTime() fromLayer:nil] + delay;
        spring.fillMode = hold ? kCAFillModeBoth : kCAFillModeBackwards;
    } else if (hold) {
        spring.fillMode = kCAFillModeForwards;
    }
    if (hold) {
        spring.removedOnCompletion = NO;
    }
    DKMotionConfigureHighFPS(spring);
    [view.layer addAnimation:spring forKey:key];
}

static void DKMotionFadeIn(UIView *view, NSString *key, CGFloat fromOpacity,
                           CFTimeInterval duration, CFTimeInterval delay) {
    if (!view || !gMotionEnabled) return;
    CGFloat currentOpacity = view.layer.opacity;
    if (currentOpacity < 0.15f) return;
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @(MAX(0.0, MIN(currentOpacity, fromOpacity)));
    fade.toValue = @(currentOpacity);
    fade.duration = duration;
    fade.timingFunction = DKLiquidDecelCurve();
    if (delay > 0.0005) {
        fade.beginTime = [view.layer convertTime:CACurrentMediaTime() fromLayer:nil] + delay;
        fade.fillMode = kCAFillModeBackwards;
    }
    DKMotionConfigureHighFPS(fade);
    [view.layer addAnimation:fade forKey:key];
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
        CATransform3D stretch = CATransform3DMakeScale(opening ? 1.014 : 0.990, opening ? 1.068 : 0.958, 1);
        DKMotionPlay(surface, DKInputKey, @[rest, [NSValue valueWithCATransform3D:stretch], rest],
                     opening ? 0.30 : 0.22);
    }
    if (button && !button.hidden) {
        CATransform3D pinch = CATransform3DMakeScale(opening ? 0.68 : 0.86, 0.84, 1);
        pinch.m41 = (button.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? 1 : -1)
            * (opening ? 8 : 4);
        DKMotionSpringTransform(button, DKInputKey, pinch, CATransform3DIdentity,
                                opening ? 23.0 : 25.0, 0.80, 0.0, NO);
    }
    if (panel && !panel.hidden && panel.superview) {
        CATransform3D start = CATransform3DMakeScale(0.992, 0.972, 1);
        start.m42 = -MIN(12.0, CGRectGetHeight(panel.bounds) * 0.015);
        DKMotionSpringTransform(panel, DKPageKey, start, CATransform3DIdentity,
                                opening ? 23.5 : 25.0, 0.86, 0.0, NO);
    }
}

#pragma mark - Bottom Bar Tab Switch Choreography (GlassTabs Directional Flow)

static void DKPlayTabSwitchOnView(UIView *destView, NSInteger directionSign) {
    if (!gMotionEnabled || !destView || destView.hidden || !destView.window) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - gLastTabAnimTimestamp < 0.045) return;
    gLastTabAnimTimestamp = now;

    CGFloat w = CGRectGetWidth(destView.bounds);
    if (w < 120.0) w = CGRectGetWidth(destView.window.bounds);
    int sign = (directionSign >= 0) ? 1 : -1;
    CGFloat dx = (CGFloat)DKInteractionTabSwitchOffsetX(0, sign, w);
    [destView.layer removeAnimationForKey:DKTabSwitchKey];
    [destView.layer removeAnimationForKey:DKPageFadeKey];

    CATransform3D startPose = DKMotionTransformXYScale(dx, 0.0, 0.988, 0.988);
    DKMotionSpringTransform(destView, DKTabSwitchKey, startPose, CATransform3DIdentity,
                            24.5, 0.88, 0.0, NO);
    DKMotionFadeIn(destView, DKPageFadeKey, 0.86, 0.19, 0.0);
}

void DKInteractionNotifyBottomTabSwitch(NSInteger fromSlot, NSInteger toSlot) {
    if (!gMotionEnabled || fromSlot == toSlot) return;
    NSInteger dir = (toSlot > fromSlot) ? 1 : -1;
    gPendingTabDirection = dir;
    CFTimeInterval stamp = CACurrentMediaTime();
    gPendingTabTimestamp = stamp;

    // Also handle same-VC tab switches (e.g. INS Home <-> Reels inside tab index 0)
    // on the next main-queue turn if UITabBarController.setSelectedIndex: didn't consume it.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gMotionEnabled || fabs(gPendingTabTimestamp - stamp) > 1e-6) return;
        if (CACurrentMediaTime() - gLastTabAnimTimestamp < 0.06) return;
        UIWindow *keyWin = nil;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (w.isKeyWindow || (!keyWin && !w.hidden && w.windowLevel == UIWindowLevelNormal)) {
                    keyWin = w;
                }
            }
        }
        UIViewController *root = keyWin.rootViewController;
        UITabBarController *tbc = [root isKindOfClass:UITabBarController.class] ? (UITabBarController *)root : nil;
        if (!tbc) {
            for (UIViewController *child in root.childViewControllers) {
                if ([child isKindOfClass:UITabBarController.class]) { tbc = (UITabBarController *)child; break; }
            }
        }
        UIView *dest = tbc.selectedViewController.viewIfLoaded ?: root.viewIfLoaded;
        if (dest) DKPlayTabSwitchOnView(dest, dir);
    });
}

#pragma mark - Special Controls Detection & Micro-Interactions (图四 回复展开 / 点赞 / 点踩)

static UIImageView *DKFindFirstImageSubview(UIView *root, NSUInteger depth) {
    if (!root || depth == 0) return nil;
    if ([root isKindOfClass:UIImageView.class]) return (UIImageView *)root;
    for (UIView *sub in root.subviews) {
        UIImageView *found = DKFindFirstImageSubview(sub, depth - 1);
        if (found) return found;
    }
    return nil;
}

static UILabel *DKFindFirstLabelSubview(UIView *root, NSUInteger depth) {
    if (!root || depth == 0) return nil;
    if ([root isKindOfClass:UILabel.class]) return (UILabel *)root;
    for (UIView *sub in root.subviews) {
        UILabel *found = DKFindFirstLabelSubview(sub, depth - 1);
        if (found) return found;
    }
    return nil;
}

static UICollectionView *DKEnclosingCollectionView(UIView *view) {
    for (UIView *v = view.superview; v; v = v.superview) {
        if ([v isKindOfClass:UICollectionView.class]) return (UICollectionView *)v;
    }
    return nil;
}

static void DKPlayHeartRippleOnView(UIView *host, UIView *iconView) {
    if (!host || !iconView) return;
    CGRect iconRect = [iconView convertRect:iconView.bounds toView:host];
    CGPoint center = CGPointMake(CGRectGetMidX(iconRect), CGRectGetMidY(iconRect));
    CGFloat radius = MAX(9.0, MAX(CGRectGetWidth(iconRect), CGRectGetHeight(iconRect)) * 0.62);

    CAShapeLayer *ring = [CAShapeLayer layer];
    ring.bounds = CGRectMake(0.0, 0.0, radius * 2.0, radius * 2.0);
    ring.position = center;
    ring.path = [UIBezierPath bezierPathWithOvalInRect:ring.bounds].CGPath;
    ring.fillColor = UIColor.clearColor.CGColor;
    ring.strokeColor = [UIColor colorWithRed:1.0 green:0.28 blue:0.42 alpha:0.62].CGColor;
    ring.lineWidth = 1.4;
    ring.opacity = 0.0f;
    [host.layer addSublayer:ring];

    CABasicAnimation *scale = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    scale.fromValue = @0.48;
    scale.toValue = @1.78;

    CAKeyframeAnimation *alpha = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    alpha.values = @[ @0.0, @0.58, @0.0 ];
    alpha.keyTimes = @[ @0.0, @0.22, @1.0 ];

    CAAnimationGroup *group = [CAAnimationGroup animation];
    group.animations = @[ scale, alpha ];
    group.duration = 0.36;
    group.timingFunction = DKLiquidDecelCurve();
    DKMotionConfigureHighFPS(group);

    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        [ring removeFromSuperlayer];
    }];
    [ring addAnimation:group forKey:@"dye.heartRipple"];
    [CATransaction commit];
}

static void DKArmReplyAccordionUnfold(UIView *footerButton) {
    UICollectionView *cv = DKEnclosingCollectionView(footerButton);
    if (!cv) return;
    gReplyUnfoldCollection = cv;
    if (!gReplyPreExistingCells) {
        gReplyPreExistingCells = [NSHashTable weakObjectsHashTable];
    } else {
        [gReplyPreExistingCells removeAllObjects];
    }
    for (UICollectionViewCell *cell in cv.visibleCells) {
        [gReplyPreExistingCells addObject:cell];
    }
    gReplyUnfoldCount = 0;
    gReplyUnfoldDeadline = CACurrentMediaTime() + 0.65;
}

static BOOL DKTriggerSpecialControlRelease(UIView *view) {
    if (!view || !gMotionEnabled) return NO;
    NSString *aid = view.accessibilityIdentifier ?: @"";

    // 1. 图四：评论右侧点赞按钮（心形绽放 + 柔光涟漪 + 计数跳滚）
    if ([aid isEqualToString:@"CommentCellLikeButton"]) {
        UIImageView *heart = DKFindFirstImageSubview(view, 3);
        UILabel *countLabel = DKFindFirstLabelSubview(view, 3);
        if (heart) {
            CATransform3D p0 = CATransform3DMakeScale(0.76, 0.76, 1.0);
            CATransform3D p1 = DKMotionTransformXYScale(0.0, -2.6, 1.28, 1.28);
            CATransform3D p2 = CATransform3DMakeScale(0.95, 0.95, 1.0);
            DKMotionPlay(heart, DKIconAccentKey, @[
                [NSValue valueWithCATransform3D:p0],
                [NSValue valueWithCATransform3D:p1],
                [NSValue valueWithCATransform3D:p2],
                [NSValue valueWithCATransform3D:CATransform3DIdentity],
            ], 0.38);
            DKPlayHeartRippleOnView(view, heart);
        }
        if (countLabel && !countLabel.hidden && CGRectGetWidth(countLabel.bounds) > 0.5) {
            CATransform3D cStart = DKMotionTransformXYScale(0.0, 4.5, 0.90, 0.90);
            DKMotionSpringTransform(countLabel, DKIconAccentKey, cStart, CATransform3DIdentity,
                                    25.0, 0.82, 0.015, NO);
        }
        return YES;
    }

    // 2. 图四：评论右侧点踩/碎心按钮（克制微倾回弹）
    if ([aid isEqualToString:@"CommentNewCellDislikeButton"]) {
        UIImageView *brokenHeart = DKFindFirstImageSubview(view, 3);
        UIView *target = brokenHeart ?: view;
        CATransform3D t0 = CATransform3DRotate(CATransform3DMakeScale(0.86, 0.86, 1.0), -0.20, 0, 0, 1);
        CATransform3D t1 = CATransform3DRotate(CATransform3DMakeScale(1.10, 1.10, 1.0), 0.09, 0, 0, 1);
        DKMotionPlay(target, DKIconAccentKey, @[
            [NSValue valueWithCATransform3D:t0],
            [NSValue valueWithCATransform3D:t1],
            [NSValue valueWithCATransform3D:CATransform3DIdentity],
        ], 0.32);
        return YES;
    }

    // 3. 图四：评论「展开N条回复」与「收起」按钮（箭头翻转 + 子回复层叠展开）
    BOOL isUnfold = [aid isEqualToString:@"CommentPanelCommentFooterUnfoldView"];
    BOOL isFold = !isUnfold && [aid isEqualToString:@"CommentPanelCommentFooterFoldView"];
    if (isUnfold || isFold) {
        UIImageView *chevron = DKFindFirstImageSubview(view, 3);
        if (chevron) {
            CGFloat angle = isUnfold ? -0.45 : 0.45;
            CGFloat nudgeY = isUnfold ? 1.8 : -1.8;
            CATransform3D start = CATransform3DRotate(DKMotionTransformXYScale(0.0, nudgeY, 0.88, 0.88), angle, 0, 0, 1);
            DKMotionSpringTransform(chevron, DKIconAccentKey, start, CATransform3DIdentity,
                                    23.0, 0.78, 0.0, NO);
        }
        if (isUnfold) {
            DKArmReplyAccordionUnfold(view);
        }
        return NO; // Also play the smooth pill release on the button itself.
    }
    return NO;
}

static UIView *DKFindNearestNoteBottomIcon(UIView *noteBottomBar, UIWindow *window, CGPoint winPt) {
    Class inheritedCls = NSClassFromString(@"DanceUI._InheritedView");
    if (!noteBottomBar || !inheritedCls) return nil;
    UIView *best = nil;
    CGFloat bestDist = 42.0;
    for (UIView *sub in noteBottomBar.subviews) {
        for (UIView *lvl1 in sub.subviews) {
            for (UIView *lvl2 in lvl1.subviews) {
                for (UIView *render in lvl2.subviews) {
                    for (UIView *child in render.subviews) {
                        if (![child isKindOfClass:inheritedCls] || child.hidden) continue;
                        CGRect r = [child convertRect:child.bounds toView:window];
                        CGFloat d = hypot(CGRectGetMidX(r) - winPt.x, CGRectGetMidY(r) - winPt.y);
                        if (d < bestDist) {
                            bestDist = d;
                            best = child;
                        }
                    }
                }
            }
        }
    }
    return best;
}

static UIView *DKPressTarget(UIView *hit, UIWindow *window, CGPoint point) {
    gPressedSecondaryIcon = nil;
    UIView *candidate = nil;
    static Class dock, notification, settingSwitch, noteTop, noteBottom, input, inlineInputCell;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        settingSwitch = NSClassFromString(@"DUXSettingSwitch");
        noteTop = NSClassFromString(@"AWEUGCKMPImpl.FullPageFeedKMPTopBarView");
        noteBottom = NSClassFromString(@"AWEUGCKMPImpl.FullPageFeedKMPBottomBarView");
        input = NSClassFromString(@"AWECommentInputViewSwiftImpl.CommentInputContainerView");
        inlineInputCell = NSClassFromString(@"AWEKnowledgeRichContentImpl.FullPageFeedCommentInputCell");
        dock = NSClassFromString(@"DKInstagramDockView");
        notification = NSClassFromString(@"AWEInnerPushCommonView");
    });
    for (UIView *v = hit; v && ![v isKindOfClass:UIWindow.class]; v = v.superview) {
        if ([v isKindOfClass:%c(AWESettingsTableViewCell)] && [v respondsToSelector:@selector(itemModel)]
            && [((AWESettingsTableViewCell *)v).itemModel.identifier isEqualToString:DKKeyInteractionAnimations])
            return nil;

        // 图四内联「有爱评论，说点儿好听的」输入胶囊：精准作用于右侧胶囊框，不撼动左侧头像。
        if (inlineInputCell && [v isKindOfClass:inlineInputCell]) {
            for (UIView *sub in v.subviews) {
                if (sub.class == UIView.class && CGRectGetMinX(sub.frame) >= 44.0 && CGRectGetWidth(sub.frame) > 160.0) {
                    return sub;
                }
            }
            return v;
        }

        // The KMP hit is the entire Compose surface. Its glass is a sibling
        // below it, so a UIControl-only lookup never reaches the tapped capsule.
        if ([v isKindOfClass:noteTop] || [v isKindOfClass:noteBottom] || (!candidate && [v isKindOfClass:input])) {
            CGPoint local = [window convertPoint:point toView:v];
            for (UIView *child in v.subviews) {
                if ([child isKindOfClass:DKChatGlassView.class] && !child.hidden && CGRectContainsPoint(child.frame, local)) {
                    if ([v isKindOfClass:noteBottom]) {
                        gPressedSecondaryIcon = DKFindNearestNoteBottomIcon(v, window, point);
                    }
                    return child;
                }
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
        if (candidate || CGRectIsEmpty(v.bounds) || CGRectGetHeight(v.bounds) > 164) continue;
        if ([v isKindOfClass:UIControl.class]) {
            if (!((UIControl *)v).enabled) return nil;
            candidate = v;
        } else if ([v isKindOfClass:notification] || [v isKindOfClass:UITableViewCell.class]
                   || [v isKindOfClass:UICollectionViewCell.class]) {
            // 评论 cell 整行空白处轻触不误缩整条评论；仅当未命中内部点赞/回复/展开按钮时对消息会话等普通列表行给柔和按压。
            if ([NSStringFromClass(v.class) containsString:@"CommentNewCell"]) continue;
            candidate = v;
        } else if (![v isKindOfClass:UIScrollView.class]) {
            if ([v.accessibilityIdentifier isEqualToString:@"CommentNewCellReplyLabel"]) {
                candidate = v;
                continue;
            }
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

// Liquid Glass press physics: smooth buoyant swell on press (omega=18, zeta=0.74),
// critically damped 1:1 liquid pull while dragging, and graceful non-oscillating settle on release.
static void DKPressSpring(UIView *view, CATransform3D from, CATransform3D to,
                          CGFloat omega, CGFloat dampingRatio, BOOL hold) {
    DKMotionSpringTransform(view, DKPressKey, from, to, omega, dampingRatio, 0.0, hold);
}

static void DKTrackPress(UIView *view, UIWindow *window, CGPoint point, BOOL began) {
    CGRect frame = [view convertRect:view.bounds toView:window];
    CGFloat w = CGRectGetWidth(frame), h = CGRectGetHeight(frame), size = MAX(w, h);
    gPressDragged |= hypot(point.x - gPressOrigin.x, point.y - gPressOrigin.y) > 6;
    if (gPressSwitch) {
        if (began) DKPressSpring(view, DKPressPresentation(view), CATransform3DMakeScale(1.13, 1.13, 1), 22.0, 0.78, YES);
        return;
    }
    CGFloat dx = DKInteractionPull(size, point.x - gPressOrigin.x, point.x - MIN(MAX(point.x, CGRectGetMinX(frame)), CGRectGetMaxX(frame)));
    CGFloat dy = DKInteractionPull(size, point.y - gPressOrigin.y, point.y - MIN(MAX(point.y, CGRectGetMinY(frame)), CGRectGetMaxY(frame)));
    CGFloat sx = DKInteractionStretch(size, w, dx), sy = DKInteractionStretch(size, h, dy);
    CGFloat swell = DKInteractionSwell(w, h, gPressInList);
    // Conversation / list rows press gently inward (-1.4%), while buttons/glass capsules swell buoyantly (+swell).
    CGFloat baseScale = gPressInList ? (1.0 - 0.014) : (1.0 + swell);
    CATransform3D pose = CATransform3DMakeScale(baseScale * sx / sqrt(sy), baseScale * sy / sqrt(sx), 1);
    pose.m41 = gPressInList ? dx * 0.35 : dx;
    pose.m42 = gPressInList ? dy * 0.25 : dy;
    DKPressSpring(view, DKPressPresentation(view), pose,
                  began ? 18.0 : 2.0 * M_PI / (0.17 + size * 0.00045),
                  began ? 0.74 : 1.0, YES);

    if (![view isKindOfClass:DKChatGlassView.class]) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (began) {
        CAGradientLayer *light = [CAGradientLayer layer];
        light.type = kCAGradientLayerRadial;
        light.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.28].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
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
    if (row) {
        DKMotionPlay(view, DKPressKey, @[
            [NSValue valueWithCATransform3D:from],
            DKMotionPose(0.985, 0),
            DKMotionPose(1.0, 0),
        ], 0.26);
        return;
    }
    CGFloat swell = DKInteractionSwell(CGRectGetWidth(view.bounds), CGRectGetHeight(view.bounds), NO);
    DKMotionPlay(view, DKPressKey, @[
        [NSValue valueWithCATransform3D:from],
        DKMotionPose(1.0 + swell * 0.92, 0),
        DKMotionPose(1.0, 0),
    ], 0.32);
}

static void DKPulseSwitchLens(UIView *control) {
    UIView *lens = DKSwitchLens(control, 5);
    DKMotionPlay(lens, DKPressKey, @[DKMotionPose(1, 0), DKMotionPose(1.24, 0),
                 DKMotionPose(0.97, 0), DKMotionPose(1, 0)], 0.38);
}

static void DKReleasePress(BOOL cancelled) {
    UIView *view = gPressedView;
    UIView *secondaryIcon = gPressedSecondaryIcon;
    NSTimeInterval held = gPressTouch.timestamp - gPressStart;
    gPressedView = nil;
    gPressedSecondaryIcon = nil;
    gPressTouch = nil;
    [gPressLight removeFromSuperlayer];
    gPressLight = nil;
    if (!view) return;
    CATransform3D from = DKPressPresentation(view);
    [view.layer removeAnimationForKey:DKPressKey];
    if (!gMotionEnabled || !view.window) return;

    if (!cancelled) {
        if (secondaryIcon && secondaryIcon.window) {
            DKMotionPlay(secondaryIcon, DKIconAccentKey, @[
                DKMotionPose(0.86, 0),
                DKMotionPose(1.18, -1.5),
                DKMotionPose(1.0, 0),
            ], 0.32);
        }
        if (DKTriggerSpecialControlRelease(view)) {
            DKPressSpring(view, from, CATransform3DIdentity, 22.0, 0.84, NO);
            return;
        }
    }

    if (!cancelled && !gPressDragged && held < 0.16) {
        DKPressPulse(view, from);
    } else {
        DKPressSpring(view, from, CATransform3DIdentity, cancelled ? 30.0 : 18.5,
                      cancelled ? 1.0 : 0.78, NO);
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
            || (touch.phase == UITouchPhaseEnded && !CGRectContainsPoint(CGRectInset(frame, -8, -8), pt)))) {
            DKReleasePress(YES);
            return;
        }
        if (touch.phase == UITouchPhaseEnded) DKReleasePress(NO);
        else if (touch.phase == UITouchPhaseMoved) DKTrackPress(view, window, pt, NO);
    }
}

#pragma mark - Comment Panel, Chat Window & Profile Transitions

typedef NS_ENUM(NSInteger, DKMotionPageKind) {
    DKMotionPageKindStandard = 0,
    DKMotionPageKindCommentPanel = 1,
    DKMotionPageKindChatConversation = 2,
    DKMotionPageKindChatListRoot = 3,
};

static UIView *DKFindChatBottomInputBar(UIView *chatRoot, NSUInteger depth) {
    if (!chatRoot || depth == 0) return nil;
    for (UIView *sub in chatRoot.subviews) {
        if (sub.hidden || sub.alpha < 0.05) continue;
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"IESIMInput"] || [cls containsString:@"ChatInput"]
            || ([sub.nextResponder isKindOfClass:UIViewController.class]
                && [NSStringFromClass(sub.nextResponder.class) containsString:@"InputViewController"])) {
            return sub;
        }
        UIView *found = DKFindChatBottomInputBar(sub, depth - 1);
        if (found) return found;
    }
    return nil;
}

static BOOL DKControllerIsActuallyDismissingOrPopping(UIViewController *controller) {
    for (UIViewController *cur = controller; cur; cur = cur.parentViewController) {
        if (cur.isBeingDismissed || cur.isMovingFromParentViewController) return YES;
    }
    if (controller.navigationController.isBeingDismissed) return YES;
    return NO;
}

static void DKMotionPage(UIViewController *controller, BOOL entering, DKMotionPageKind kind) {
    if (!gMotionEnabled || !controller) return;
    UIView *view = controller.viewIfLoaded;
    BOOL isPanel = (kind == DKMotionPageKindCommentPanel);
    if (isPanel) {
        UIView *slot = DKCommentGlassCurrentSlot();
        if (slot && [slot isDescendantOfView:view]) view = slot;
    }
    if (!view) return;

    id<UIViewControllerTransitionCoordinator> transition =
        controller.transitionCoordinator ?: controller.navigationController.transitionCoordinator;
    [view.layer removeAnimationForKey:DKPageKey];
    [view.layer removeAnimationForKey:DKPageFadeKey];

    // Interactive gesture (pull-down sheet or swipe-back pop): follow finger 1:1 during gesture,
    // and deliver a soft Liquid Glass settle only after the transition commits.
    if (transition.initiallyInteractive) {
        if (!entering) return;
        __weak UIView *weakView = view;
        [transition animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            UIView *landed = weakView;
            if (context.isCancelled || !landed.window || !gMotionEnabled) return;
            DKMotionSpringTransform(landed, DKPageKey,
                                    CATransform3DMakeScale(0.992, 0.992, 1.0),
                                    CATransform3DIdentity, 23.0, 0.88, 0.0, NO);
        }];
        return;
    }

    if (!entering) {
        // Non-interactive close / pop: smooth one-way Liquid Glass compression & glide
        // (never bounces back into view; cleaned up automatically on completion or re-entry).
        if (isPanel) {
            if (!DKControllerIsActuallyDismissingOrPopping(controller) && !transition) return;
            CABasicAnimation *closeAnim = [CABasicAnimation animationWithKeyPath:@"transform"];
            closeAnim.additive = YES;
            closeAnim.fromValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
            closeAnim.toValue = [NSValue valueWithCATransform3D:DKMotionTransformXYScale(0.0, 18.0, 0.968, 0.962)];
            closeAnim.duration = 0.23;
            closeAnim.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.32f :0.0f :0.67f :1.0f];
            DKMotionConfigureHighFPS(closeAnim);
            [view.layer addAnimation:closeAnim forKey:DKPageKey];
        } else if (kind == DKMotionPageKindChatConversation || kind == DKMotionPageKindStandard) {
            if (!DKControllerIsActuallyDismissingOrPopping(controller)) return;
            CABasicAnimation *popOut = [CABasicAnimation animationWithKeyPath:@"transform"];
            popOut.additive = YES;
            popOut.fromValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
            popOut.toValue = [NSValue valueWithCATransform3D:DKMotionTransformXYScale(12.0, 0.0, 0.978, 0.978)];
            popOut.duration = 0.22;
            popOut.timingFunction = DKLiquidSoftCurve();
            DKMotionConfigureHighFPS(popOut);
            [view.layer addAnimation:popOut forKey:DKPageKey];
        }
        return;
    }

    // Entering choreography tailored to surface role:
    if (isPanel) {
        CATransform3D start = DKMotionTransformXYScale(0.0, 22.0, 0.964, 0.958);
        DKMotionSpringTransform(view, DKPageKey, start, CATransform3DIdentity,
                                23.0, 0.85, 0.0, NO);
        UIView *inputBar = DKCommentGlassCurrentInputContainer();
        if (inputBar && !inputBar.hidden && [inputBar isDescendantOfView:controller.viewIfLoaded]) {
            CATransform3D barStart = DKMotionTransformXYScale(0.0, 12.0, 0.974, 0.960);
            DKMotionSpringTransform(inputBar, DKInputKey, barStart, CATransform3DIdentity,
                                    24.0, 0.86, 0.02, NO);
        }
    } else if (kind == DKMotionPageKindChatConversation) {
        CATransform3D chatStart = DKMotionTransformXYScale(18.0, 0.0, 0.972, 0.972);
        DKMotionSpringTransform(view, DKPageKey, chatStart, CATransform3DIdentity,
                                22.5, 0.86, 0.0, NO);
        DKMotionFadeIn(view, DKPageFadeKey, 0.88, 0.18, 0.0);
        UIView *chatInput = DKFindChatBottomInputBar(view, 5);
        if (chatInput) {
            CATransform3D inputStart = DKMotionTransformXYScale(0.0, 14.0, 0.968, 0.950);
            DKMotionSpringTransform(chatInput, DKInputKey, inputStart, CATransform3DIdentity,
                                    23.5, 0.84, 0.025, NO);
        }
    } else if (kind == DKMotionPageKindChatListRoot) {
        // Returning from a pushed chat window vs switching tabs:
        if (transition) {
            CATransform3D listStart = DKMotionTransformXYScale(-12.0, 0.0, 0.984, 0.984);
            DKMotionSpringTransform(view, DKPageKey, listStart, CATransform3DIdentity,
                                    23.0, 0.88, 0.0, NO);
        }
    } else {
        CATransform3D pageStart = DKMotionTransformXYScale(14.0, 0.0, 0.976, 0.976);
        DKMotionSpringTransform(view, DKPageKey, pageStart, CATransform3DIdentity,
                                22.5, 0.86, 0.0, NO);
    }
}

#pragma mark - Comment Input Composer Open & Close (GlassPopover / GlassInput Morph)

static UIView *DKResolveEditingComposerSurface(UIView *field) {
    if (!field) return nil;
    UIView *floatingCard = nil;
    UIView *keyboardLayout = nil;
    UIView *middleContainer = nil;
    UIView *inputContainer = nil;
    UIView *chatGrow = nil;

    for (UIView *v = field; v && ![v isKindOfClass:UIWindow.class]; v = v.superview) {
        NSString *cls = NSStringFromClass(v.class);
        if ([cls isEqualToString:@"DKCommentFloatingEditCardView"]) {
            floatingCard = v;
            break;
        }
        if (!keyboardLayout && [cls containsString:@"InputViewKeyboardLayoutView"]) {
            keyboardLayout = v;
        }
        if (!middleContainer && [cls containsString:@"CommentInputViewMiddleContainer"]) {
            middleContainer = v;
        }
        if (!inputContainer && [cls containsString:@"CommentInputContainerView"]) {
            inputContainer = v;
            for (UIView *sub in v.subviews) {
                if ([NSStringFromClass(sub.class) isEqualToString:@"DKCommentFloatingEditCardView"] && !sub.hidden) {
                    floatingCard = sub;
                    break;
                }
            }
            break;
        }
        if (!chatGrow && ([cls containsString:@"IESIMGrowingTextView"] || [cls containsString:@"IESIMInput"])) {
            chatGrow = v;
        }
    }

    if (floatingCard && !floatingCard.hidden) return floatingCard;
    if (middleContainer && !middleContainer.hidden && CGRectGetHeight(middleContainer.bounds) <= 280.0) {
        for (UIView *sub in middleContainer.subviews) {
            if ([NSStringFromClass(sub.class) isEqualToString:@"DKCommentFloatingEditCardView"] && !sub.hidden) {
                return sub;
            }
        }
        return middleContainer;
    }
    if (keyboardLayout && !keyboardLayout.hidden && CGRectGetHeight(keyboardLayout.bounds) <= 280.0) {
        return keyboardLayout;
    }
    UIView *glassField = DKCommentGlassCurrentField();
    if (glassField && !glassField.hidden && (!inputContainer || [glassField isDescendantOfView:inputContainer])) {
        return glassField;
    }
    if (chatGrow) {
        return (chatGrow.superview && CGRectGetHeight(chatGrow.superview.bounds) <= 180.0)
            ? chatGrow.superview : chatGrow;
    }
    if (inputContainer) {
        return (field.superview && CGRectGetHeight(field.superview.bounds) <= 220.0) ? field.superview : nil;
    }
    return nil;
}

static void DKMotionEditing(NSNotification *note, BOOL editing) {
    if (!gMotionEnabled || ![note.object isKindOfClass:UIView.class]) return;
    __weak UIView *weakField = (UIView *)note.object;
    // Dispatch onto next runloop tick when opening so Douyin finishes mounting
    // the floating keyboard edit card / middle container before the glass spring plays.
    void (^run)(void) = ^{
        if (!gMotionEnabled) return;
        UIView *field = weakField;
        UIView *surface = DKResolveEditingComposerSurface(field);
        if (!surface && !editing) {
            surface = DKCommentGlassCurrentField();
        }
        if (!surface || surface.hidden || !surface.window) return;
        [surface.layer removeAnimationForKey:DKInputKey];
        if (editing) {
            CATransform3D openStart = DKMotionTransformXYScale(0.0, 12.0, 0.956, 0.910);
            DKMotionSpringTransform(surface, DKInputKey, openStart, CATransform3DIdentity,
                                    23.5, 0.83, 0.0, NO);
            DKMotionFadeIn(surface, @"dye.interaction.inputFade", 0.78, 0.16, 0.0);
        } else {
            CATransform3D closeSettle = DKMotionTransformXYScale(0.0, -4.0, 0.984, 0.968);
            DKMotionSpringTransform(surface, DKInputKey, closeSettle, CATransform3DIdentity,
                                    23.0, 0.86, 0.0, NO);
        }
    };
    if (editing) {
        dispatch_async(dispatch_get_main_queue(), run);
    } else {
        run();
    }
}

#pragma mark - ViewController & TabBar Hooks

%hook AWECommentContainerViewController
- (void)viewWillAppear:(BOOL)animated { %orig; DKMotionPage(self, YES, DKMotionPageKindCommentPanel); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, DKMotionPageKindCommentPanel); }
%end

%hook AWECommentFullScreenContainerViewController
- (void)viewWillAppear:(BOOL)animated { %orig; DKMotionPage(self, YES, DKMotionPageKindCommentPanel); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, DKMotionPageKindCommentPanel); }
%end

@interface AWEUserDetailViewControllerV2 : UIViewController @end
@interface AWEUserHomeViewControllerV2 : UIViewController @end
@interface AWEIMMessageTabRootViewController : UIViewController @end

%hook AWEUserDetailViewControllerV2
- (void)viewWillAppear:(BOOL)animated { %orig; DKMotionPage(self, YES, DKMotionPageKindStandard); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, DKMotionPageKindStandard); }
%end

%hook AWEUserHomeViewControllerV2
- (void)viewWillAppear:(BOOL)animated { %orig; DKMotionPage(self, YES, DKMotionPageKindStandard); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, DKMotionPageKindStandard); }
%end

%hook AWEIMMessageTabRootViewController
- (void)viewWillAppear:(BOOL)animated { %orig; DKMotionPage(self, YES, DKMotionPageKindChatListRoot); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, DKMotionPageKindChatListRoot); }
%end

%hook AWEIMMessageBaseViewController
- (void)viewWillAppear:(BOOL)animated { %orig; DKMotionPage(self, YES, DKMotionPageKindChatConversation); }
- (void)viewWillDisappear:(BOOL)animated { %orig; DKMotionPage(self, NO, DKMotionPageKindChatConversation); }
%end

%group DKMotionCommentDismissSettleHooks
%hook AWEPlayInteractionViewController
- (void)commentVCDidDismiss {
    %orig;
    if (!gMotionEnabled || !self.isViewLoaded || !self.view.window) return;
    DKMotionSpringTransform(self.view, DKPageKey,
                            CATransform3DMakeScale(0.992, 0.992, 1.0),
                            CATransform3DIdentity, 22.5, 0.88, 0.0, NO);
}
%end
%end

%group DKMotionTabBarSwitchHooks
%hook AWENormalModeTabBarController
- (void)setSelectedIndex:(NSUInteger)selectedIndex {
    NSUInteger prevIndex = self.selectedIndex;
    %orig;
    if (!gMotionEnabled || !self.isViewLoaded || !self.view.window) return;
    NSUInteger curIndex = self.selectedIndex;
    if (curIndex == prevIndex || curIndex == NSNotFound || prevIndex == NSNotFound) return;
    NSInteger dir = (curIndex > prevIndex) ? 1 : -1;
    if (CACurrentMediaTime() - gPendingTabTimestamp < 0.25 && gPendingTabDirection != 0) {
        dir = gPendingTabDirection;
        gPendingTabTimestamp = 0.0;
    }
    UIView *dest = self.selectedViewController.viewIfLoaded;
    if (dest) DKPlayTabSwitchOnView(dest, dir);
}
- (void)setSelectedViewController:(UIViewController *)selectedViewController {
    UIViewController *prevVC = self.selectedViewController;
    NSUInteger prevIndex = prevVC ? [self.viewControllers indexOfObjectIdenticalTo:prevVC] : NSNotFound;
    %orig;
    if (!gMotionEnabled || !self.isViewLoaded || !self.view.window) return;
    UIViewController *curVC = self.selectedViewController;
    if (!curVC || curVC == prevVC) return;
    NSUInteger curIndex = [self.viewControllers indexOfObjectIdenticalTo:curVC];
    NSInteger dir = (curIndex != NSNotFound && prevIndex != NSNotFound && curIndex < prevIndex) ? -1 : 1;
    if (CACurrentMediaTime() - gPendingTabTimestamp < 0.25 && gPendingTabDirection != 0) {
        dir = gPendingTabDirection;
        gPendingTabTimestamp = 0.0;
    }
    if (curVC.viewIfLoaded) DKPlayTabSwitchOnView(curVC.viewIfLoaded, dir);
}
%end
%end

#pragma mark - Comment Sub-Reply Staggered Unfold Hook (图四 展开回复)

static char kDKReplyCellAnimatedStampKey;

static BOOL DKCommentCellIsSubReply(UIView *cell) {
    for (UIView *l1 in cell.subviews) {
        for (UIView *sub in l1.subviews) {
            if ([sub.accessibilityIdentifier isEqualToString:@"CommentNewCellAvatarView"]) {
                return CGRectGetMinX(sub.frame) >= 40.0 || (CGRectGetWidth(sub.frame) > 1.0 && CGRectGetWidth(sub.frame) <= 26.0);
            }
        }
    }
    return NO;
}

static void DKMaybeAnimateUnfoldedReplyCell(UICollectionViewCell *cell) {
    if (!gMotionEnabled || !cell || !cell.window) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now > gReplyUnfoldDeadline || !gReplyUnfoldCollection) return;
    if (DKEnclosingCollectionView(cell) != gReplyUnfoldCollection) return;
    if ([gReplyPreExistingCells containsObject:cell]) return;
    if (!DKCommentCellIsSubReply(cell)) return;

    NSNumber *lastStamp = objc_getAssociatedObject(cell, &kDKReplyCellAnimatedStampKey);
    if (lastStamp && fabs(lastStamp.doubleValue - gReplyUnfoldDeadline) < 1e-4) return;
    objc_setAssociatedObject(cell, &kDKReplyCellAnimatedStampKey, @(gReplyUnfoldDeadline), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [gReplyPreExistingCells addObject:cell];

    CFTimeInterval delay = DKInteractionReplyUnfoldDelay(gReplyUnfoldCount++);
    UIView *target = cell.contentView ?: cell;
    CATransform3D start = DKMotionTransformXYScale(0.0, -9.0, 0.978, 0.968);
    DKMotionSpringTransform(target, DKReplyUnfoldKey, start, CATransform3DIdentity,
                            24.5, 0.85, delay, NO);
    DKMotionFadeIn(target, @"dye.interaction.replyFade", 0.16, 0.20, delay);
}

@interface DKCommentReplyCellTarget : UICollectionViewCell @end
%group DKMotionCommentReplyCellHooks
%hook DKCommentReplyCellTarget
- (void)layoutSubviews {
    %orig;
    DKMaybeAnimateUnfoldedReplyCell((UICollectionViewCell *)self);
}
- (void)didMoveToWindow {
    %orig;
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    if (cell.window) DKMaybeAnimateUnfoldedReplyCell(cell);
}
%end
%end

%hook AWEInnerPushCommonView
- (void)didMoveToWindow {
    %orig;
    if (self.window && gMotionEnabled) {
        CATransform3D start = DKMotionTransformXYScale(0.0, -20.0, 0.90, 0.90);
        DKMotionSpringTransform(self, DKPageKey, start, CATransform3DIdentity, 21.0, 0.78, 0.0, NO);
    }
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
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ DKKeyInteractionAnimations: @YES }];
    DKSettingsRegister(DKKeyInteractionAnimations, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyInteractionAnimations, @"交互动画",
            @"参考 Liquid Glass 弹性流体动效：为按钮按压与跟手拉伸、评论区开合与输入框浮起、评论点赞/点踩与展开收起回复、消息进入聊天窗口、底栏切换页面与上下刷视频提供丝滑过渡动画。系统开启「减弱动态效果」时自动暂停。");
        return DKSettingsOnChange(item, ^{
            DKMotionRefresh();
            if (!gMotionEnabled) return;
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
    Class interCls = NSClassFromString(@"AWEPlayInteractionViewController");
    if (interCls && class_getInstanceMethod(interCls, NSSelectorFromString(@"commentVCDidDismiss"))) {
        %init(DKMotionCommentDismissSettleHooks);
    }
    if (NSClassFromString(@"AWENormalModeTabBarController")) {
        %init(DKMotionTabBarSwitchHooks);
    }
    Class commentCellCls = NSClassFromString(@"AWECommentPanelListSwiftImpl.CommentNewCell");
    if (commentCellCls) {
        %init(DKMotionCommentReplyCellHooks, DKCommentReplyCellTarget = commentCellCls);
    }
}
