//
//  DKElementStackHooks.xm
//  DYKiller
//
//  播放交互层元素栈的统一布局入口：右侧互动区、左侧昵称文案、长按复制与播放页精简共用一处 layoutSubviews，
//  各自判定是不是自己的栈。新增作用于元素栈的功能在这里追加一行。
//  行内新增子视图时让所在栈重排一次，入口按行的新内容重新应用。
//

#import "DouyinHeaders.h"
#import "DKElementRowHiding.h"
#import "DKInfoAppearance.h"
#import "DKInfoLongPressCopy.h"
#import "DKInteractionAppearance.h"
#import "DKKeys.h"
#import "DKPlaybackClean.h"
#import "DKProgressOffset.h"
#import "DKPublishInfo.h"
#import "DKRelatedBarBackground.h"
#import "DKRelatedBarOffset.h"
#import "DKSmartClean.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"

static NSHashTable<AWEElementStackView *> *gDKActiveLayoutStacks = nil;

%hook AWEElementStackView

- (void)setFrame:(CGRect)frame {
    frame.origin.y -= DKProgressHUDOverflow(self, CGRectGetMaxY(frame));
    %orig(frame);
}

- (void)setCenter:(CGPoint)center {
    CGFloat bottom = center.y + (1 - self.layer.anchorPoint.y) * CGRectGetHeight(self.bounds);
    center.y -= DKProgressHUDOverflow(self, bottom);
    %orig(center);
}

- (void)setBounds:(CGRect)bounds {
    %orig(bounds);
    CGFloat bottom = self.center.y + (1.0 - self.layer.anchorPoint.y) * CGRectGetHeight(self.bounds);
    CGFloat overflow = DKProgressHUDOverflow(self, bottom);
    if (overflow > 0.0) {
        self.center = CGPointMake(self.center.x, self.center.y - overflow);
    }
}

- (void)setTransform:(CGAffineTransform)transform {
    %orig(transform);
    DKAdjustReassertDockTranslation(self);
}

- (void)layoutSubviews {
    if (!gDKActiveLayoutStacks) gDKActiveLayoutStacks = [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPointerPersonality];
    [gDKActiveLayoutStacks addObject:self];
    @try {
        // 行的显隐在布局前落定，栈按最终的可见行排布一次。
        DKSmartCleanPerformLayoutPass(self, ^{
            DKPlaybackCleanApplyStack(self);
            DKInteractionAppearancePrepareStack(self);
        });
        %orig;
        CGFloat overflow = DKProgressHUDOverflow(self, CGRectGetMaxY(DKAdjustLayoutFrame(self)));
        if (overflow > 0.0) {
            [UIView performWithoutAnimation:^{
                self.center = CGPointMake(self.center.x, self.center.y - overflow);
            }];
        }
        DKSmartCleanPerformLayoutPass(self, ^{
            DKInteractionAppearanceApplyStack(self);
            DKInfoAppearanceApplyStack(self);
        });
        DKInfoLongPressCopyApplyStack(self);
        DKPublishInfoApplyStack(self);
        DKRelatedBarOffsetApplyStack(self);
        DKRelatedBarBackgroundApplyStack(self);
        DKProgressOffsetStackDidLayout(self);
    } @finally {
        [gDKActiveLayoutStacks removeObject:self];
    }
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        AWEPlayInteractionViewController *page = (id)DKPlayInteractionControllerForView(self);
        if (page && page.isDisplaying && !page.isPreload
            && (self == page.leftContainerView || self == page.rightContainerView || self == page.bottomContainerView)) {
            DKSmartCleanPlaybackDidChange(page, YES);
        }
        if (DKSmartCleanEnabled()) [self setNeedsLayout];
    } else {
        DKPlaybackCleanRestoreSmartStack(self);
        DKInfoAppearanceRestoreSmartStack(self);
        DKInteractionAppearanceRestoreSmartStack(self);
    }
    DKProgressOffsetStackDidLayout(self);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = %orig;
    return DKSmartCleanSuppressesFallbackHit(self, hit, point) ? nil : hit;
}

%end

%hook AWEBaseElementView

- (void)didMoveToWindow {
    %orig;
    if (!self.window || DKSmartCleanEnabled()) DKPlaybackCleanRowDidBind(self);
}

// 原生元素可以独立重排文字而不重排所在栈。
- (void)layoutSubviews {
    %orig;
    UIView *stack = self.superview;
    if ([stack isKindOfClass:%c(AWEElementStackView)]) {
        BOOL parentLayingOut = [gDKActiveLayoutStacks containsObject:(AWEElementStackView *)stack];
        DKPlaybackCleanRowDidLayout(self);
        if (DKPrefBool(DKKeyRightListenButton) && !parentLayingOut) {
            BOOL wasHidden = self.isHidden;
            DKElementRowSync(self);
            if (self.isHidden != wasHidden) [stack setNeedsLayout];
        }
        if (!parentLayingOut) DKProgressOffsetRowDidLayout(stack);
    }
}

// 元素在已有行内换内容时（如解除静音后「取消静音」换成音乐组件、异步挂载「私信 xxx」快捷回复胶囊）行尺寸不变，抖音不重排栈。
- (void)didAddSubview:(UIView *)subview {
    %orig;
    UIView *stack = self.superview;
    if ([stack isKindOfClass:%c(AWEElementStackView)]) {
        DKPlaybackCleanRowDidLayout(self);
        [stack setNeedsLayout];
        if (![gDKActiveLayoutStacks containsObject:(AWEElementStackView *)stack])
            DKProgressOffsetRowDidLayout(stack);
    }
}

- (void)setHidden:(BOOL)hidden {
    BOOL changed = (self.isHidden != hidden);
    %orig;
    if (!changed) return;
    UIView *stack = self.superview;
    if ([stack isKindOfClass:%c(AWEElementStackView)]) {
        if (![gDKActiveLayoutStacks containsObject:(AWEElementStackView *)stack])
            DKProgressOffsetRowDidLayout(stack);
    }
}

- (void)setAlpha:(CGFloat)alpha {
    BOOL wasVisible = (self.alpha > 0.01);
    %orig;
    BOOL nowVisible = (self.alpha > 0.01);
    if (wasVisible == nowVisible) return;
    UIView *stack = self.superview;
    if ([stack isKindOfClass:%c(AWEElementStackView)]) {
        if (![gDKActiveLayoutStacks containsObject:(AWEElementStackView *)stack])
            DKProgressOffsetRowDidLayout(stack);
    }
}

%end
