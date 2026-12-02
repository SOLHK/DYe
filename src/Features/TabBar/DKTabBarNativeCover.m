#import "DKTabBarNativeCover.h"

#import <objc/message.h>
#import <objc/runtime.h>

static char kDKNativeCoverCompletionKey;
static char kDKNativeContentStateKey;

@interface DKTabBarNativeContentState : NSObject
@property (nonatomic) float opacity;
@property (nonatomic) BOOL interactive;
@property (nonatomic) BOOL blocksInteraction;
@end

@implementation DKTabBarNativeContentState
@end

void DKTabBarNativeContentSetSuppressed(UIView *view, BOOL suppressed, BOOL blocksInteraction) {
    if (!view) return;
    DKTabBarNativeContentState *state = objc_getAssociatedObject(view, &kDKNativeContentStateKey);
    if (!suppressed) {
        if (!state) return;
        if (view.layer.opacity == 0 && state.opacity != 0) view.layer.opacity = state.opacity;
        if (state.blocksInteraction && state.interactive && !view.userInteractionEnabled) {
            view.userInteractionEnabled = YES;
        }
        objc_setAssociatedObject(view, &kDKNativeContentStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    if (!state) {
        state = [DKTabBarNativeContentState new];
        state.opacity = view.layer.opacity;
        objc_setAssociatedObject(view, &kDKNativeContentStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (view.layer.opacity != 0) {
        state.opacity = view.layer.opacity;
        view.layer.opacity = 0;
    }
    if (!blocksInteraction) return;
    if (!state.blocksInteraction) state.interactive = view.userInteractionEnabled;
    state.blocksInteraction = YES;
    if (view.userInteractionEnabled) {
        state.interactive = YES;
        view.userInteractionEnabled = NO;
    }
}

static id DKNativeCoverValue(id object, NSString *key) {
    // 这里仅访问类转储确认的对象属性；旧版本没有 getter 时直接跳过，避免逐帧 KVC 异常。
    SEL getter = NSSelectorFromString(key);
    return [object respondsToSelector:getter] ? ((id (*)(id, SEL))objc_msgSend)(object, getter) : nil;
}

// 41.1 的 AWENormalModeTabBar 有专门的 customCoverView / isDisplayingCustomCoverView。
// 只认这个原生接管入口，不按「存在任意弹层」猜测，也不遍历商品页的私有类。
static UIView *DKNativeCoverView(UIView *bar) {
    id cover = DKNativeCoverValue(bar, @"customCoverView");
    return [cover isKindOfClass:UIView.class] && cover != bar ? cover : nil;
}

static BOOL DKNativeCoverIsActive(UIView *bar) {
    SEL selector = NSSelectorFromString(@"isDisplayingCustomCoverView");
    if ([bar respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(bar, selector)) return YES;

    // 原生状态或 cover 属性先清除、退场动画后结束时，等动画完成后再恢复玻璃。
    for (NSString *key in @[ @"showCustomCoverViewAnimator", @"hideCustomCoverViewAnimator" ]) {
        id animator = DKNativeCoverValue(bar, key);
        if ([animator isKindOfClass:UIViewPropertyAnimator.class]
            && ((UIViewPropertyAnimator *)animator).state == UIViewAnimatingStateActive) return YES;
    }
    UIView *cover = DKNativeCoverView(bar);
    if (!cover || ![cover isDescendantOfView:bar]) return NO;
    for (UIView *view = cover; view && view != bar; view = view.superview) {
        if (view.hidden || view.alpha <= 0.01) return NO;
    }
    // 原生也可能把覆盖层停放到底栏之外而不移除；此时不应继续占有底栏。
    CGRect frame = [cover convertRect:cover.bounds toView:bar];
    return !CGRectIsEmpty(frame) && CGRectIntersectsRect(frame, bar.bounds);
}

BOOL DKTabBarNativeCoverApply(UIView *bar, UIView *glassHost, UIView *plusKey, BOOL hasPlus) {
    BOOL active = DKNativeCoverIsActive(bar);
    if (glassHost.hidden != active) glassHost.hidden = active;
    BOOL hidePlus = active || !hasPlus;
    if (plusKey.hidden != hidePlus) plusKey.hidden = hidePlus;
    return active;
}

void DKTabBarNativeCoverOrder(UIView *bar, UIView *glassHost, UIView *plusKey) {
    if (!bar || glassHost.superview != bar || plusKey.superview != bar) return;
    UIView *cover = DKNativeCoverView(bar);
    while (cover.superview && cover.superview != bar) cover = cover.superview;
    if (cover.superview == bar && cover != glassHost && cover != plusKey) {
        NSUInteger coverIndex = [bar.subviews indexOfObjectIdenticalTo:cover];
        if ([bar.subviews indexOfObjectIdenticalTo:glassHost] > coverIndex) {
            [bar insertSubview:glassHost belowSubview:cover];
        }
        coverIndex = [bar.subviews indexOfObjectIdenticalTo:cover];
        if ([bar.subviews indexOfObjectIdenticalTo:plusKey] > coverIndex) {
            [bar insertSubview:plusKey belowSubview:cover];
        }
    } else if (bar.subviews.lastObject != plusKey) {
        [bar bringSubviewToFront:glassHost];
        [bar bringSubviewToFront:plusKey];
    }
}

void DKTabBarNativeCoverObserveTransitions(UIView *bar, void (^refresh)(UIView *)) {
    if (!bar || !refresh) return;
    // 仅追加补读，不替换、暂停或驱动原生动画。弱引用避免延长底栏生命周期。
    for (NSString *key in @[ @"showCustomCoverViewAnimator", @"hideCustomCoverViewAnimator" ]) {
        id value = DKNativeCoverValue(bar, key);
        if (![value isKindOfClass:UIViewPropertyAnimator.class]) continue;
        UIViewPropertyAnimator *animator = value;
        if (animator.state != UIViewAnimatingStateActive
            || objc_getAssociatedObject(animator, &kDKNativeCoverCompletionKey)) continue;
        objc_setAssociatedObject(animator, &kDKNativeCoverCompletionKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIView *weakBar = bar;
        __weak UIViewPropertyAnimator *weakAnimator = animator;
        [animator addCompletion:^(__unused UIViewAnimatingPosition position) {
            UIViewPropertyAnimator *finished = weakAnimator;
            if (finished) objc_setAssociatedObject(finished, &kDKNativeCoverCompletionKey, nil,
                                                   OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            // 原生 completion 也可能在本轮移除覆盖层，下一轮读取最终状态。
            dispatch_async(dispatch_get_main_queue(), ^{
                UIView *current = weakBar;
                if (current) refresh(current);
            });
        }];
    }
    // 无动画的挂载/移除同样补读，覆盖 getter 在业务回调后才更新的情况。
    __weak UIView *weakBar = bar;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *current = weakBar;
        if (current) refresh(current);
    });
}
