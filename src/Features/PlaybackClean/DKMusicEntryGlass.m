#import "DKMusicEntryGlass.h"
#import "DKPlaybackCleanRules.h"
#import "DKPlaybackOverlay.h"
#import "DKRelatedBarBackground.h"
#import "DKGlassTabBar.h"
#import "DKGlassFlexView.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>

@interface DKMusicEntryGlassState : NSObject
@property (nonatomic, strong) NSMutableArray<UIView *> *content;
@property (nonatomic, weak) UIView *badge;
@end

@implementation DKMusicEntryGlassState
@end

static char kDKMusicEntryGlassStateKey;
static BOOL gDKMusicEntryGlassUsed;

void DKMusicEntryGlassRestoreContent(UIView *content) {
    DKMusicEntryGlassState *state = objc_getAssociatedObject(content.superview, &kDKMusicEntryGlassStateKey);
    if (![state.content containsObject:content]) return;
    DKAdjustTransform(content, CGAffineTransformIdentity);
    UIView *badge = state.badge;
    if (badge == content || [badge isDescendantOfView:content]) {
        DKAdjustClearBackground(badge, NO);
        state.badge = nil;
    }
    [state.content removeObjectIdenticalTo:content];
}

// 只清除已识别的汽水入口底色，歌曲文案和其他图层继续由抖音绘制。
static UIView *DKMusicEntryBadge(UIView *view) {
    if (view.hidden) return nil;
    if ([view isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)view;
        if ([button.currentTitle hasPrefix:@"去汽水听"]
            || [button.accessibilityLabel hasPrefix:@"去汽水听"]) return button;
    }
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        if ([label.text hasPrefix:@"去汽水听"] || [label.accessibilityLabel hasPrefix:@"去汽水听"]) {
            return [label.superview isKindOfClass:UIButton.class] ? label.superview : label;
        }
    }
    for (UIView *child in view.subviews) {
        UIView *badge = DKMusicEntryBadge(child);
        if (badge) return badge;
    }
    return nil;
}

static void DKMusicEntrySyncRow(UIView *row, CGRect frame) {
    DKMusicEntryGlassState *state = objc_getAssociatedObject(row, &kDKMusicEntryGlassStateKey);
    if (CGRectIsEmpty(frame)) {
        if (!state) return;
        for (UIView *content in state.content) DKAdjustTransform(content, CGAffineTransformIdentity);
        DKAdjustClearBackground(state.badge, NO);
        DKAdjustClearBackground(row, NO);
        DKRelatedBarSyncGlass(row, CGRectNull);
        objc_setAssociatedObject(row, &kDKMusicEntryGlassStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    NSMutableArray<UIView *> *content = [NSMutableArray array];
    CGRect original = CGRectNull;
    UIView *badge = nil;
    for (UIView *child in row.subviews) {
        if ([child isKindOfClass:DKGlassFlexView.class] || child.hidden
            || child.alpha <= 0.01 || CGRectIsEmpty(child.bounds)) continue;
        [content addObject:child];
        // 用 center 和 bounds 还原原生位置，避免读到上一次收窄后的 frame。
        CGSize size = child.bounds.size;
        CGRect rect = CGRectMake(child.center.x - size.width / 2.0, child.center.y - size.height / 2.0,
                                 size.width, size.height);
        original = CGRectUnion(original, rect);
        if (!badge) badge = DKMusicEntryBadge(child);
    }
    if (CGRectIsEmpty(original)) {
        if (state) DKMusicEntrySyncRow(row, CGRectNull);
        return;
    }

    for (UIView *previous in state.content) {
        if (![content containsObject:previous]) DKAdjustTransform(previous, CGAffineTransformIdentity);
    }
    if (state.badge != badge) DKAdjustClearBackground(state.badge, NO);
    if (!state) {
        state = [DKMusicEntryGlassState new];
        objc_setAssociatedObject(row, &kDKMusicEntryGlassStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        gDKMusicEntryGlassUsed = YES;
    }
    state.content = content;
    state.badge = badge;
    DKAdjustClearBackground(row, YES);
    DKAdjustClearBackground(badge, YES);

    // 两端给文字留出余量。原生内容够短时只平移，长歌名按可用空间收窄。
    CGRect interior = CGRectInset(frame, 10.0, 0.0);
    CGFloat scale = MIN(1.0, CGRectGetWidth(interior) / CGRectGetWidth(original));
    for (UIView *child in content) {
        CGFloat relative = child.center.x - CGRectGetMinX(original);
        CGFloat x = CGRectGetMinX(interior) + relative * scale - child.center.x;
        DKAdjustTransform(child, CGAffineTransformMake(scale, 0, 0, 1, x, 0));
    }
    DKRelatedBarSyncGlass(row, frame);
}

void DKMusicEntryGlassApplyStack(UIView *stack) {
    BOOL enabled = DKGlassTabBarActive();
    if (!enabled && !gDKMusicEntryGlassUsed) return;
    if (![stack isKindOfClass:UIStackView.class]) return;
    AWEPlayInteractionViewController *controller = (id)DKPlayInteractionControllerForView(stack);
    if (![controller respondsToSelector:@selector(leftContainerView)] || controller.leftContainerView != stack) return;
    enabled = enabled && !DKPlaybackOverlayIsPureControl(stack)
        && DKPrefDisplayMode(DKKeyPlaybackMusicInfoMode) == DKDisplayModeShow;

    for (UIView *row in ((UIStackView *)stack).arrangedSubviews) {
        CGRect frame = CGRectNull;
        if (enabled && !row.hidden && row.alpha > 0.01
            && [DKCleanKeyForRow(row) isEqualToString:DKKeyPlaybackMusicInfoMode]) {
            CGRect bounds = CGRectInset(row.bounds, 0, 2.0);
            CGRect group = DKGlassTabBarGroupFrame(row);
            if (CGRectIsEmpty(group)) {
                frame = CGRectInset(bounds, 5.0, 0);
            } else {
                group.origin.y = CGRectGetMinY(bounds);
                group.size.height = CGRectGetHeight(bounds);
                frame = CGRectIntersection(bounds, group);
            }
            if (CGRectGetWidth(frame) <= 20.0) frame = CGRectNull;
        }
        DKMusicEntrySyncRow(row, frame);
    }
}
