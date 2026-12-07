//
//  DKTopBarAlpha.xm
//  功能：顶栏入口 —— 首页顶栏透明度，一处作用于左侧栏入口、全部频道与搜索图标。
//
//  实现：
//   - 三类元素同在 AWEFeedTopBarContainer 内，在容器上挂半透明 mask 整体淡出。
//   - 不写 alpha：槽位的 hitTest 在内容近乎透明时返回 nil；抖音打开评论区时对容器写 hidden，与 mask 互不干扰。
//     0% 时仍可点击。
//   - 评论区打开时右上角的搜索图标副本不在容器内，由 DKTopBarEntrance.xm 按 DKTopBarAlphaFactor 处理。
//

#import "DKTopBarAlpha.h"
#import "DKInstagramStyle.h"
#import "DKSmartCleanChrome.h"
#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"

static NSString *const kDKTopBarPauseOwner = @"topbar.pauseonly";

static NSHashTable<UIView *> *gDKTopBars;
static BOOL gDKTopBarUserPaused = NO;

CGFloat DKTopBarAlphaFactor(void) {
    return DKPrefFraction(DKKeyTopBarAlpha, 100);
}

BOOL DKTopBarHideUntilPausedEnabled(void) {
    return DKPrefBool(DKKeyTopBarHideUntilPaused);
}

BOOL DKTopBarPauseVisibilityIsPaused(void) {
    return gDKTopBarUserPaused;
}

static void DKTopBarPauseApplyToContainer(UIView *container, BOOL animated) {
    if (!container) return;
    BOOL hideUntilPaused = DKTopBarHideUntilPausedEnabled();
    BOOL shouldHide = hideUntilPaused && !gDKTopBarUserPaused;
    CGFloat targetAlpha = shouldHide ? 0.0 : 1.0;

    void (^apply)(void) = ^{
        DKAdjustPresentationAlphaForOwner(container, kDKTopBarPauseOwner, targetAlpha);
        DKSmartCleanSetPassthroughForOwner(container, kDKTopBarPauseOwner, shouldHide);
    };

    if (animated && container.window && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.20
                              delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:apply
                         completion:nil];
    } else {
        apply();
    }
}

static void DKTopBarAlphaApply(UIView *container) {
    if (!gDKTopBars) gDKTopBars = [NSHashTable weakObjectsHashTable];
    [gDKTopBars addObject:container];
    // mask 外扩容器尺寸，覆盖越出容器的槽位内层与红点。
    DKAdjustFade(container, DKTopBarAlphaFactor(), container.bounds.size);
    DKTopBarPauseApplyToContainer(container, NO);
}

void DKTopBarPauseVisibilitySetPaused(BOOL paused, BOOL animated) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKTopBarPauseVisibilitySetPaused(paused, animated); });
        return;
    }
    BOOL changed = (gDKTopBarUserPaused != paused);
    gDKTopBarUserPaused = paused;
    if (!DKTopBarHideUntilPausedEnabled()) return;
    for (UIView *container in gDKTopBars.allObjects) {
        DKTopBarPauseApplyToContainer(container, animated && changed);
    }
    DKInstagramTopBarSyncPauseVisibility(paused, animated && changed);
}

void DKTopBarPauseVisibilityRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKTopBarPauseVisibilityRefresh(); });
        return;
    }
    if (!DKTopBarHideUntilPausedEnabled()) {
        gDKTopBarUserPaused = NO;
    }
    for (UIView *container in gDKTopBars.allObjects) {
        DKTopBarPauseApplyToContainer(container, YES);
    }
    DKInstagramTopBarSyncPauseVisibility(gDKTopBarUserPaused, YES);
}

void DKTopBarAlphaRefresh(void) {
    for (UIView *container in gDKTopBars.allObjects) DKTopBarAlphaApply(container);
}

NSString *DKTopBarAlphaStatus(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"顶栏透明度=%.0f%%  暂停显隐=%d(暂停=%d)  已见顶栏容器=%lu\n",
        DKTopBarAlphaFactor() * 100.0, DKTopBarHideUntilPausedEnabled(), gDKTopBarUserPaused,
        (unsigned long)gDKTopBars.allObjects.count];
    for (UIView *container in gDKTopBars.allObjects) {
        [out appendFormat:@"  %@ frame=%@ hidden=%d alpha=%.2f 淡出=%.2f 在窗口=%@\n",
            NSStringFromClass(container.class), NSStringFromCGRect(container.frame), container.isHidden,
            container.alpha, DKAdjustFadeFactor(container), container.window ? @"是" : @"否"];
    }
    return out;
}

%hook AWEFeedTopBarContainer

- (void)layoutSubviews {
    %orig;
    DKTopBarAlphaApply(self);
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) DKTopBarAlphaApply(self);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (DKTopBarHideUntilPausedEnabled() && !gDKTopBarUserPaused) return nil;
    return %orig;
}

%end
