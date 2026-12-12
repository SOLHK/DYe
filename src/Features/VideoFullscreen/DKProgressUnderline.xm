//
//  DKProgressUnderline.xm
//  视频全屏或玻璃底栏开启时，清除进度线下方的原生深色垫层。
//

#import "DKVideoFullscreen.h"
#import "DKVideoFeedTable.h"
#import "DKUtils.h"
#import "DKPlaybackOverlay.h"
#import "DKInstagramStyle.h"
#import "DouyinHeaders.h"
#import "DKViewAdjust.h"

static NSHashTable<AWEDProgressStateChangeContainer *> *gDKUnderlineStates;
static NSHashTable<AWEDProgressFeedContainer *> *gDKUnderlineFeeds;
static NSHashTable<UIView *> *gDKUnderlineViews;

// Adapted from HierarchThurs/DYKiller 90c2900 (MIT).
static NSMapTable<UIView *, UIView *> *gDKPureUnderlines;

static UIView *DKPureProgressUnderline(UIView *container) {
    Class sliderClass = NSClassFromString(@"AWEFeedProgressSlider");
    Class coreClass = NSClassFromString(@"AWEDProgressCoreContainer");
    for (UIView *view in container.subviews) {
        if (![view isKindOfClass:sliderClass]) continue;
        AWEDProgressCoreContainer *core = (id)[(AWEFeedProgressSlider *)view progressSliderDelegate];
        if (![core isKindOfClass:coreClass] || ![core respondsToSelector:@selector(stateChangeContainer)]) continue;
        AWEDProgressStateChangeContainer *state = [core stateChangeContainer];
        if (![state respondsToSelector:@selector(progressSliderUnderView)]) continue;
        UIView *underline = [state progressSliderUnderView];
        if (underline.superview == container) return underline;
    }
    return nil;
}

void DKProgressUnderlineLayoutPureContainer(UIView *container) {
    if (!NSThread.isMainThread) return;
    UIView *previous = [gDKPureUnderlines objectForKey:container];
    BOOL search = DKVideoSearchViewportActive(DKFeedTableForView(container));
    UIView *underline = DKPlaybackOverlayIsPureControl(container) ? DKPureProgressUnderline(container) : nil;
    // In search the stationary HUD can have only a 2pt backing, without a slider.
    if (search && !underline) {
        for (UIView *child in container.subviews) {
            CGRect f = child.frame;
            if ([child isMemberOfClass:UIView.class] && CGRectGetHeight(f) > 0 && CGRectGetHeight(f) <= 2
                && fabs(CGRectGetMaxY(f) - CGRectGetHeight(container.bounds)) < 0.5
                && fabs(CGRectGetWidth(f) - CGRectGetWidth(container.bounds)) < 0.5
                && (child == previous || DKColorIsOpaqueBlack(child.backgroundColor))) {
                underline = child;
                break;
            }
        }
    }
    if (previous != underline) {
        DKAdjustClearBackground(previous, NO);
        if (underline) [gDKPureUnderlines setObject:underline forKey:container];
        else [gDKPureUnderlines removeObjectForKey:container];
    }
    DKAdjustClearBackground(underline, search || DKVideoFullscreenOn());
}

static BOOL DKProgressUnderlineShouldHide(void) {
    return DKPlaybackOverlayActive() || DKVideoFullscreenOn() || DKInstagramBottomDockActive();
}

void DKProgressUnderlineRefresh(void) {
    BOOL hide = DKProgressUnderlineShouldHide();
    for (AWEDProgressFeedContainer *feed in gDKUnderlineFeeds.allObjects) {
        [feed progressSliderUnderView];
    }
    for (UIView *view in gDKUnderlineViews.allObjects) {
        DKAdjustFade(view, hide ? 0 : 1, CGSizeZero);
    }
    for (AWEDProgressStateChangeContainer *state in gDKUnderlineStates.allObjects) {
        [state updateProgressSliderUnderView];
    }
    for (UIView *container in gDKPureUnderlines.keyEnumerator.allObjects) {
        DKProgressUnderlineLayoutPureContainer(container);
    }
}

%group DKProgressUnderlineStateHooks
%hook AWEDProgressStateChangeContainer

- (void)updateProgressSliderUnderView {
    [gDKUnderlineStates addObject:self];
    %orig;
    if (DKProgressUnderlineShouldHide()) [self progressSliderUnderView].hidden = YES;
}

%end
%end

%group DKProgressUnderlineFeedHooks
%hook AWEDProgressFeedContainer

- (UIView *)progressSliderUnderView {
    UIView *view = %orig;
    [gDKUnderlineFeeds addObject:self];
    if (view) {
        [gDKUnderlineViews addObject:view];
        // 背景创建后即遮掉绘制，原生后续改色和显隐仍可照常执行。
        DKAdjustFade(view, DKProgressUnderlineShouldHide() ? 0 : 1, CGSizeZero);
    }
    return view;
}

%end
%end

%ctor {
    gDKPureUnderlines = [NSMapTable weakToWeakObjectsMapTable];
    Class feed = NSClassFromString(@"AWEDProgressFeedContainer");
    if ([feed instancesRespondToSelector:@selector(progressSliderUnderView)]) {
        gDKUnderlineFeeds = [NSHashTable weakObjectsHashTable];
        gDKUnderlineViews = [NSHashTable weakObjectsHashTable];
        %init(DKProgressUnderlineFeedHooks);
    }
    Class state = NSClassFromString(@"AWEDProgressStateChangeContainer");
    if ([state instancesRespondToSelector:@selector(updateProgressSliderUnderView)]
        && [state instancesRespondToSelector:@selector(progressSliderUnderView)]) {
        gDKUnderlineStates = [NSHashTable weakObjectsHashTable];
        %init(DKProgressUnderlineStateHooks);
    }
}
