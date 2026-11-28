#import "DKMusicEntryGlass.h"
#import "DKGlassFlexView.h"
#import "DKGlassTabBar.h"
#import "DKViewAdjust.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DKPlaybackButtonContent.h"
#import <objc/runtime.h>

@interface DKMusicEntryState : NSObject
@property (nonatomic, weak) UIView *target;
@property (nonatomic, strong) DKPlaybackButtonContent *contentView;
@property (nonatomic, strong) NSHashTable<UIView *> *hiddenContent;
@property (nonatomic, copy) NSArray *originalAccessibilityElements;
@property (nonatomic, copy) NSArray *buttonAccessibilityElements;
@end
@implementation DKMusicEntryState
@end

static char kDKMusicEntryStateKey;
static char kDKMusicEntryFadeKey;

static BOOL DKMusicEntryCanTap(UIView *view) {
    if (!view.userInteractionEnabled || view.hidden || view.alpha <= 0.01 || CGRectIsEmpty(view.bounds)) return NO;
    if ([view isKindOfClass:UIControl.class]) {
        UIControl *control = (UIControl *)view;
        if (control.enabled && control.allControlEvents) return YES;
    }
    for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
        if ([gesture isKindOfClass:UITapGestureRecognizer.class] && gesture.enabled
            && ((UITapGestureRecognizer *)gesture).numberOfTapsRequired == 1) return YES;
    }
    return NO;
}

static UIView *DKMusicEntryLabel(UIView *view) {
    if (view.hidden || view.alpha <= 0.01 || [view isKindOfClass:DKGlassFlexView.class]) return nil;
    NSString *text = view.accessibilityLabel;
    if ([view respondsToSelector:@selector(text)]) text = [(id)view text];
    if ([text isKindOfClass:NSString.class] && [text containsString:@"去汽水听"]) return view;
    for (UIView *child in view.subviews) {
        UIView *label = DKMusicEntryLabel(child);
        if (label) return label;
    }
    return nil;
}

static UIView *DKMusicEntryFirstTarget(UIView *view) {
    if (view.hidden || view.alpha <= 0.01 || [view isKindOfClass:DKGlassFlexView.class]) return nil;
    if (DKMusicEntryCanTap(view)) return view;
    for (UIView *child in view.subviews) {
        UIView *target = DKMusicEntryFirstTarget(child);
        if (target) return target;
    }
    return nil;
}

UIView *DKMusicEntryTarget(UIView *row) {
    UIView *label = DKMusicEntryLabel(row);
    for (UIView *view = label; view && view != row; view = view.superview) {
        if (DKMusicEntryCanTap(view)) return view;
    }
    for (UIView *child in row.subviews) {
        UIView *target = DKMusicEntryFirstTarget(child);
        if (target) return target;
    }
    return nil;
}

static void DKMusicEntryRestoreFade(UIView *view) {
    NSNumber *original = objc_getAssociatedObject(view, &kDKMusicEntryFadeKey);
    if (!original) return;
    CGFloat restored = DKPrefDisplayMode(DKKeyPlaybackMusicInfoMode) == DKDisplayModeHide ? 0.0 : original.doubleValue;
    DKAdjustFade(view, restored, CGSizeZero);
    objc_setAssociatedObject(view, &kDKMusicEntryFadeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void DKMusicEntryGlassPrepareRow(UIView *row) {
    DKMusicEntryState *state = objc_getAssociatedObject(row, &kDKMusicEntryStateKey);
    if (state.target) DKAdjustTransform(state.target, CGAffineTransformIdentity);
}

void DKMusicEntryGlassRestoreContent(UIView *content) {
    UIView *row = content.superview;
    DKMusicEntryState *state = objc_getAssociatedObject(row, &kDKMusicEntryStateKey);
    if (state.target == content || [state.target isDescendantOfView:content]) {
        DKMusicEntryGlassPrepareRow(row);
        state.target = nil;
    }
    DKMusicEntryRestoreFade(content);
    [state.hiddenContent removeObject:content];
}

void DKMusicEntryGlassSync(UIView *row, UIView *target, CGRect frame) {
    DKMusicEntryState *state = objc_getAssociatedObject(row, &kDKMusicEntryStateKey);
    if (!target || CGRectIsEmpty(frame)) {
        if (!state) return;
        DKMusicEntryGlassPrepareRow(row);
        for (UIView *content in state.hiddenContent.allObjects) DKMusicEntryRestoreFade(content);
        if (row.accessibilityElements == state.buttonAccessibilityElements) {
            row.accessibilityElements = state.originalAccessibilityElements;
        }
        [state.contentView removeFromSuperview];
        objc_setAssociatedObject(row, &kDKMusicEntryStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!state) {
        state = [DKMusicEntryState new];
        state.hiddenContent = [NSHashTable weakObjectsHashTable];
        state.originalAccessibilityElements = row.accessibilityElements;
        state.contentView = [[DKPlaybackButtonContent alloc] initWithSymbol:@"music.note"];
        objc_setAssociatedObject(row, &kDKMusicEntryStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (state.target != target) {
        DKMusicEntryGlassPrepareRow(row);
        state.buttonAccessibilityElements = @[target];
        row.accessibilityElements = state.buttonAccessibilityElements;
    }
    state.target = target;
    state.contentView.darkInk = DKGlassTabBarUsesMatte();
    [state.contentView setTitle:DKPlaybackButtonTitle(row)];
    for (UIView *content in row.subviews) {
        if (content == state.contentView || [content isKindOfClass:DKGlassFlexView.class]) continue;
        if (!objc_getAssociatedObject(content, &kDKMusicEntryFadeKey)) {
            objc_setAssociatedObject(content, &kDKMusicEntryFadeKey, @(DKAdjustFadeFactor(content)),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKAdjustFade(content, 0.0, CGSizeZero);
        [state.hiddenContent addObject:content];
    }
    // 真实点击视图映射到圆钮，UIKit 按当前位置接收触摸并执行原生 target / 手势。
    CGRect destination = [target.superview convertRect:frame fromView:row];
    CGSize size = target.bounds.size;
    DKAdjustTransform(target, CGAffineTransformMake(
        destination.size.width / size.width, 0, 0, destination.size.height / size.height,
        CGRectGetMidX(destination) - target.center.x, CGRectGetMidY(destination) - target.center.y));
    if (!CGRectEqualToRect(state.contentView.frame, frame)) {
        state.contentView.frame = frame;
        [state.contentView layoutIfNeeded];
    }
    if (state.contentView.superview != row) [row addSubview:state.contentView];
    if (row.subviews.lastObject != state.contentView) [row bringSubviewToFront:state.contentView];
}

UIView *DKMusicEntryGlassHitTest(UIView *row, CGPoint point, UIEvent *event) {
    DKMusicEntryState *state = objc_getAssociatedObject(row, &kDKMusicEntryStateKey);
    UIView *target = state.target;
    return [target hitTest:[target convertPoint:point fromView:row] withEvent:event];
}
