// 通过原生底部容器归属定位栏目，叠加 transform，命中区域随栏目移动。
#import "DKRelatedBarOffset.h"
#import "DKProgressOffset.h"
#import "DKPlaybackOverlay.h"
#import "DKAdjustRange.h"
#import "DKViewAdjust.h"
#import "DKSettings.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>
#import <math.h>

static NSHashTable<UIView *> *gDKRelatedBarStacks;
static char kDKRelatedBarOffsetOwnedKey;
static char kDKRelatedBarAutomaticLiftKey;
static char kDKRelatedBarContentBottomKey;

// 只量栏目自己的小子树；忽略 40pt 容器内的透明留白，不把外框当成文字底边。
static CGFloat DKRelatedBarMeasureContent(UIView *view, UIView *stack, NSUInteger depth) {
    if (!view || depth > 8 || view.hidden || view.alpha <= 0.01
        || CGRectIsEmpty(view.bounds) || DKAdjustFadeFactor(view) <= 0.01) return NAN;
    BOOL label = [view isKindOfClass:UILabel.class] || [view isKindOfClass:NSClassFromString(@"YYLabel")];
    if (label || ([view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image)) {
        return CGRectGetMaxY([view convertRect:view.bounds toView:stack]);
    }
    CGFloat bottom = NAN;
    for (UIView *child in view.subviews) {
        CGFloat value = DKRelatedBarMeasureContent(child, stack, depth + 1);
        if (isfinite(value)) bottom = isfinite(bottom) ? MAX(bottom, value) : value;
    }
    return bottom;
}

CGFloat DKRelatedBarOffsetContentBottom(UIView *stack) {
    if (!stack || stack.hidden || stack.alpha <= 0.01 || CGRectIsEmpty(stack.bounds)) return NAN;
    NSNumber *cached = objc_getAssociatedObject(stack, &kDKRelatedBarContentBottomKey);
    return cached ? cached.doubleValue : DKRelatedBarMeasureContent(stack, stack, 0);
}

CGFloat DKRelatedBarOffsetAutomaticLift(UIView *stack) {
    return [objc_getAssociatedObject(stack, &kDKRelatedBarAutomaticLiftKey) doubleValue];
}

static void DKRelatedBarApplyLift(UIView *stack) {
    CGFloat offset = DKAdjustValue(DKKeyRelatedBarOffset) + DKRelatedBarOffsetAutomaticLift(stack);
    BOOL owned = objc_getAssociatedObject(stack, &kDKRelatedBarOffsetOwnedKey) != nil;
    if (offset == 0 && !owned) return;
    DKAdjustTransform(stack, CGAffineTransformMakeTranslation(0, -offset));
    objc_setAssociatedObject(stack, &kDKRelatedBarOffsetOwnedKey, offset != 0 ? @YES : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void DKRelatedBarOffsetSetAutomaticLift(UIView *stack, CGFloat lift) {
    if (!stack || !isfinite(lift) || fabs(DKRelatedBarOffsetAutomaticLift(stack) - lift) < 0.001) return;
    objc_setAssociatedObject(stack, &kDKRelatedBarAutomaticLiftKey, lift != 0 ? @(lift) : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKRelatedBarApplyLift(stack);
}

void DKRelatedBarOffsetApplyStack(UIView *stack) {
    AWEPlayInteractionViewController *controller = (id)DKPlayInteractionControllerForView(stack);
    BOOL target = controller && controller.bottomContainerView == stack && !DKPlaybackOverlayIsPureControl(stack);
    BOOL owned = objc_getAssociatedObject(stack, &kDKRelatedBarOffsetOwnedKey) != nil;
    if (!target) {
        if (owned) {
            DKAdjustTransform(stack, CGAffineTransformIdentity);
            objc_setAssociatedObject(stack, &kDKRelatedBarOffsetOwnedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        objc_setAssociatedObject(stack, &kDKRelatedBarAutomaticLiftKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(stack, &kDKRelatedBarContentBottomKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!gDKRelatedBarStacks) gDKRelatedBarStacks = [NSHashTable weakObjectsHashTable];
    [gDKRelatedBarStacks addObject:stack];
    objc_setAssociatedObject(stack, &kDKRelatedBarContentBottomKey,
                             @(DKRelatedBarMeasureContent(stack, stack, 0)), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKRelatedBarApplyLift(stack);
    DKProgressOffsetRefreshDock();
}

static void DKRelatedBarOffsetRefresh(void) {
    for (UIView *stack in gDKRelatedBarStacks.allObjects) DKRelatedBarOffsetApplyStack(stack);
}

NSString *DKRelatedBarOffsetStatus(void) {
    NSMutableString *text = [NSMutableString stringWithFormat:@"底部相关栏目上移=%ldpt 已见容器=%lu\n",
        (long)DKAdjustValue(DKKeyRelatedBarOffset), (unsigned long)gDKRelatedBarStacks.allObjects.count];
    for (UIView *stack in gDKRelatedBarStacks.allObjects) {
        if (stack.window) [text appendFormat:@"  底部栏目 frame=%@ ty=%.1f 自动上移=%.2fpt\n",
            NSStringFromCGRect([stack convertRect:stack.bounds toView:nil]), stack.transform.ty,
            DKRelatedBarOffsetAutomaticLift(stack)];
    }
    return text;
}

%ctor {
    DKSettingsRegister(DKKeyRelatedBarOffset, ^{
        AWESettingItemModel *item = DKMakeAdjustSliderWithNote(DKKeyRelatedBarOffset, @"底部相关栏目上移",
            @"上移：0 pt 为抖音原位。", ^NSString *(NSInteger value) { return DKRelatedBarOffsetNote(value); },
            ^(__unused NSInteger value) { DKRelatedBarOffsetRefresh(); });
        return DKSettingsWithInfo(item,
            @"整体上移底部相关栏目，点击区域随之移动；昵称文案、互动区、进度条与图片指示器保持各自位置。");
    });
}
