//
//  DKInstagramLikeHooks.xm
//  DYKiller / Dye
//
//  Instagram 风格双击渐变红心动画接入与原生抖音点赞 Lottie 屏蔽（仅开启 Instagram风 生效，原生模式零侵入）：
//   - 记录双击落点坐标（不阻断触摸流），在 AWEPlayInteractionViewController / AFDStoryPlayInteractionViewController
//     收到双击且未开启「双击打开评论区」时，于真实点击处弹出 Instagram 渐变红心并沿平滑抛物线飞入右侧心形按钮；
//   - 仅在 Instagram风 开启时静默抖音原生双击大心动画（AWEPlayInteractionLikeAnimationView / AFDStoryDiverseDiggAnimator），
//     关闭 Instagram风 后 100% 恢复抖音原生点赞动画。
//

#import "DKInstagramStyle.h"
#import "DKInstagramLikeAnimation.h"
#import "DKInstagramIconView.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"

#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

@interface AWEPlayInteractionLikeAnimationView : UIView
@end

@interface AFDStoryDiverseDiggAnimator : NSObject
@end

@interface AWEPlayInteractionLikeViewSubElement : NSObject
@end

static CGPoint gDKInsLastTapPointInWindow = { 0.0, 0.0 };
static CFTimeInterval gDKInsLastTapTime = 0.0;
static CFTimeInterval gDKInsLastHeartFireTime = 0.0;

static BOOL DKInsLikeAnimationEnabled(void) {
    return DKInstagramStyleEnabled() && DKInstagramLikeAnimationActive();
}

static CGPoint DKInsFindLikeButtonCenterInView(UIViewController *vc, UIView *targetView) {
    if (!vc || !targetView) return CGPointZero;
    UIView *rightStack = nil;
    @try { rightStack = [vc valueForKey:@"rightContainerView"]; } @catch (__unused NSException *e) {}
    if (![rightStack isKindOfClass:UIView.class]) return CGPointZero;

    // 递归寻找右侧栏中的 Like DKInstagramIconView 或原生 AWEFeedVideoButton
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:rightStack];
    UIView *fallbackBtn = nil;
    while (queue.count > 0) {
        UIView *cur = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (cur.isHidden || cur.alpha < 0.02) continue;
        if ([cur isKindOfClass:DKInstagramIconView.class]) {
            DKInstagramIconView *icon = (DKInstagramIconView *)cur;
            if (icon.kind == DKInstagramIconKindLike) {
                return [icon.superview convertPoint:icon.center toView:targetView];
            }
        }
        if (!fallbackBtn && [NSStringFromClass(cur.class) containsString:@"LikeElement"]) {
            fallbackBtn = cur;
        }
        if (cur.subviews.count > 0) [queue addObjectsFromArray:cur.subviews];
    }
    if (fallbackBtn && fallbackBtn.superview) {
        return [fallbackBtn.superview convertPoint:fallbackBtn.center toView:targetView];
    }
    return CGPointZero;
}

static DKInstagramIconView *DKInsFindLikeIconView(UIViewController *vc) {
    if (!vc) return nil;
    UIView *rightStack = nil;
    @try { rightStack = [vc valueForKey:@"rightContainerView"]; } @catch (__unused NSException *e) {}
    if (![rightStack isKindOfClass:UIView.class]) return nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:rightStack];
    while (queue.count > 0) {
        UIView *cur = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([cur isKindOfClass:DKInstagramIconView.class]
            && ((DKInstagramIconView *)cur).kind == DKInstagramIconKindLike) {
            return (DKInstagramIconView *)cur;
        }
        if (cur.subviews.count > 0) [queue addObjectsFromArray:cur.subviews];
    }
    return nil;
}

static void DKInsTriggerDoubleTapHeartForVC(UIViewController *vc, id eventObj) {
    if (!DKInsLikeAnimationEnabled()) return;
    if (DKPrefBool(DKKeyDoubleTapOpenComment)) return;
    if (!vc || !vc.isViewLoaded) return;

    UIView *hostView = vc.view.window ?: vc.view;
    if (!hostView || CGRectIsEmpty(hostView.bounds)) return;

    // 同一双击可能同时回调 onPlayer:didDoubleClick: 与 onVideoPlayerViewDoubleClicked:（间隔 <5ms），
    // 用 55ms 窄窗口去重，同时完整放行连点双击的渐变红心连发瀑布效果。
    CFTimeInterval now = CACurrentMediaTime();
    if (now - gDKInsLastHeartFireTime < 0.055) return;
    gDKInsLastHeartFireTime = now;

    CGPoint tapPt = CGPointZero;
    if ([eventObj isKindOfClass:UIGestureRecognizer.class]) {
        tapPt = [(UIGestureRecognizer *)eventObj locationInView:hostView];
    } else if ([eventObj isKindOfClass:NSValue.class]) {
        CGPoint p = [(NSValue *)eventObj CGPointValue];
        if (isfinite(p.x) && isfinite(p.y) && (fabs(p.x) > 1.0 || fabs(p.y) > 1.0)) {
            tapPt = [vc.view convertPoint:p toView:hostView];
        }
    }
    if (fabs(tapPt.x) < 1.0 && fabs(tapPt.y) < 1.0) {
        if (now - gDKInsLastTapTime < 0.60) {
            tapPt = gDKInsLastTapPointInWindow;
        } else {
            tapPt = CGPointMake(CGRectGetMidX(hostView.bounds), CGRectGetMidY(hostView.bounds));
        }
    }

    CGPoint likeTarget = DKInsFindLikeButtonCenterInView(vc, hostView);
    __weak UIViewController *weakVC = vc;
    [DKInstagramLikeAnimation playDoubleTapHeartInView:hostView
                                               atPoint:tapPt
                                           targetPoint:likeTarget
                                                onLand:^{
        UIViewController *sVC = weakVC;
        if (!sVC) return;
        DKInstagramIconView *likeIcon = DKInsFindLikeIconView(sVC);
        if (likeIcon) {
            [likeIcon setActive:YES animated:YES];
            [DKInstagramLikeAnimation pulseLandingButtonView:likeIcon];
        }
    }];
}

#pragma mark - 触控坐标轻量采集（绝不干扰原生手势与事件分发）

%hook UIWindow

- (void)sendEvent:(UIEvent *)event {
    if (event.type == UIEventTypeTouches && DKInsLikeAnimationEnabled() && self.windowLevel == UIWindowLevelNormal) {
        for (UITouch *t in [event touchesForWindow:self]) {
            if (t.phase == UITouchPhaseBegan || t.phase == UITouchPhaseEnded) {
                gDKInsLastTapPointInWindow = [t locationInView:self];
                gDKInsLastTapTime = CACurrentMediaTime();
                break;
            }
        }
    }
    %orig;
}

%end

#pragma mark - 双击点赞触发（严格在 Instagram风 开启且非“双击评论”时生效）

%group DKInsDoubleTapFeedHooks
%hook AWEPlayInteractionViewController

- (void)onPlayer:(id)player didDoubleClick:(id)event {
    %orig;
    DKInsTriggerDoubleTapHeartForVC(self, event);
}

- (void)onVideoPlayerViewDoubleClicked:(id)event {
    %orig;
    DKInsTriggerDoubleTapHeartForVC(self, event);
}

%end
%end

%group DKInsDoubleTapStoryHooks
%hook AFDStoryPlayInteractionViewController

- (void)onPlayer:(id)player didDoubleClick:(id)event {
    %orig;
    DKInsTriggerDoubleTapHeartForVC(self, event);
}

%end
%end

#pragma mark - 屏蔽抖音原生双击红心动画（仅 Instagram风 开启时静默，关闭零影响）

%group DKInsSuppressNativeLikeViewHooks
%hook AWEPlayInteractionLikeAnimationView

- (void)playDiggAnimationInView:(id)view location:(CGPoint)location image:(id)image {
    if (DKInsLikeAnimationEnabled()) return;
    %orig;
}

- (void)didMoveToSuperview {
    %orig;
    if (DKInsLikeAnimationEnabled() && self.superview) {
        self.hidden = YES;
        self.alpha = 0.0;
    }
}

%end
%end

%group DKInsSuppressStoryDiggHooks
%hook AFDStoryDiverseDiggAnimator

- (void)playDiggAnimationAtLocation:(CGPoint)location inView:(id)view {
    if (DKInsLikeAnimationEnabled()) return;
    %orig;
}

%end
%end

%group DKInsSuppressDiggAnimElementHooks
%hook AWEPlayInteractionLikeViewSubElement

- (void)playDiggAnimationAtLocation:(CGPoint)location {
    if (DKInsLikeAnimationEnabled()) return;
    %orig;
}

%end
%end

%ctor {
    %init;
    if (NSClassFromString(@"AWEPlayInteractionViewController")) {
        %init(DKInsDoubleTapFeedHooks);
    }
    if (NSClassFromString(@"AFDStoryPlayInteractionViewController")) {
        %init(DKInsDoubleTapStoryHooks);
    }
    if (NSClassFromString(@"AWEPlayInteractionLikeAnimationView")) {
        %init(DKInsSuppressNativeLikeViewHooks);
    }
    if (NSClassFromString(@"AFDStoryDiverseDiggAnimator")) {
        %init(DKInsSuppressStoryDiggHooks);
    }
    if (NSClassFromString(@"AWEPlayInteractionLikeViewSubElement")) {
        %init(DKInsSuppressDiggAnimElementHooks);
    }
}
