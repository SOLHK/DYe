#import "DKSmartCleanChrome.h"
#import "DKSmartClean.h"
#import "DKDebugInspector.h"
#import "DKTabBarPagePan.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>

// Only register the feed's chrome roots. The player, sticker/subtitle views and
// scrolling danmaku are siblings of these roots in the playback hierarchy.
static NSHashTable<UIView *> *sMounted;
static char sHostAlpha;
static __weak UIView *sWritingAlpha;

BOOL DKSmartCleanChromeIsHidden(UIView *view) {
    return objc_getAssociatedObject(view, &sHostAlpha) != nil;
}

static CGFloat DKChromeAlpha(UIView *view, CGFloat requested) {
    if (sWritingAlpha != view && DKSmartCleanChromeIsHidden(view)) {
        objc_setAssociatedObject(view, &sHostAlpha, @(requested), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return 0;
    }
    return requested;
}

static void DKChromeSetHidden(UIView *view, BOOL hide) {
    NSNumber *baseline = objc_getAssociatedObject(view, &sHostAlpha);
    if (!hide && !baseline) return;
    BOOL dock = [view isKindOfClass:%c(AWENormalModeTabBar)];
    if (hide && baseline) {
        if (dock ? [view.layer animationForKey:@"DYe.immersiveDockOpacity"] != nil : view.alpha == 0) return;
    }
    if (!hide || !baseline || !dock) {
        objc_setAssociatedObject(view, &sHostAlpha, hide ? @(view.alpha) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (dock) {
        // Progress and author layout read this bar's model alpha to choose their
        // geometry. Fade only its presentation; retain native opacity and Dock state.
        CALayer *layer = view.layer;
        CALayer *shown = layer.presentationLayer;
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.additive = YES;
        fade.fromValue = @(shown ? shown.opacity - layer.opacity : (hide ? 0.0 : -layer.opacity));
        fade.toValue = hide ? @(-1.0) : @0.0;
        fade.duration = UIView.inheritedAnimationDuration;
        if (hide && fade.duration == 0) fade.fromValue = fade.toValue;
        fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        fade.fillMode = kCAFillModeForwards;
        fade.removedOnCompletion = !hide;
        if (!hide && (!view.window || fade.duration == 0)) [layer removeAnimationForKey:@"DYe.immersiveDockOpacity"];
        else [layer addAnimation:fade forKey:@"DYe.immersiveDockOpacity"];
        return;
    }
    UIView *previous = sWritingAlpha;
    sWritingAlpha = view;
    view.alpha = hide ? 0.0 : baseline.doubleValue;
    sWritingAlpha = previous;
}

static BOOL DKChromeBelongsToPage(UIView *view, AWEPlayInteractionViewController *page) {
    UIView *root = page.viewIfLoaded;
    if (!root.window || root.window != view.window) return NO;
    if ([view isKindOfClass:%c(AWENormalModeTabBar)]) {
        UITabBarController *owner = DKTabBarControllerForView(view);
        return owner && owner == DKTabBarControllerForView(root);
    }
    if ([view isKindOfClass:%c(AWEFeedTopBarContainer)]) {
        for (UIViewController *owner = page; owner; owner = owner.parentViewController) {
            if ([owner respondsToSelector:@selector(topBarContainer)]
                && ((AWEFeedContainerViewController *)owner).topBarContainer == view) return YES;
        }
        return NO;
    }
    if ([view isKindOfClass:%c(AWEElementStackView)]) {
        return view == page.leftContainerView || view == page.rightContainerView || view == page.bottomContainerView;
    }
    return [view isDescendantOfView:root];
}

static void DKChromeReconcile(UIView *view) {
    AWEPlayInteractionViewController *page = (id)DKSmartCleanPlaybackPageInWindow(view.window);
    BOOL hide = DKSmartCleanIsImmersiveCoreActiveForPage(page) && DKChromeBelongsToPage(view, page);
    DKChromeSetHidden(view, hide);
}

static void DKChromeMount(UIView *view) {
    if (!view.window) {
        [sMounted removeObject:view];
        DKChromeSetHidden(view, NO);
        return;
    }
    if (!sMounted) sMounted = [NSHashTable weakObjectsHashTable];
    [sMounted addObject:view];
    DKChromeReconcile(view);
}

%hook AWEElementStackView
- (void)didMoveToWindow { %orig; DKChromeMount(self); }
- (void)layoutSubviews { %orig; DKChromeReconcile(self); }
- (void)setAlpha:(CGFloat)value { %orig(DKChromeAlpha(self, value)); }
%end

%hook AWEFeedTopBarContainer
- (void)didMoveToWindow { %orig; DKChromeMount(self); }
- (void)layoutSubviews { %orig; DKChromeReconcile(self); }
- (void)setAlpha:(CGFloat)value { %orig(DKChromeAlpha(self, value)); }
%end

%hook AWENormalModeTabBar
- (void)didMoveToWindow { %orig; DKChromeMount(self); }
- (void)layoutSubviews { %orig; DKChromeReconcile(self); }
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (DKSmartCleanChromeIsHidden(self)) return nil;
    return %orig;
}
%end

%hook AWEDPlayerProgressContainerView
- (void)didMoveToWindow { %orig; DKChromeMount(self); }
- (void)layoutSubviews { %orig; DKChromeReconcile(self); }
- (void)setAlpha:(CGFloat)value { %orig(DKChromeAlpha(self, value)); }
%end

%hook AWEStoryProgressContainerView
- (void)didMoveToWindow { %orig; DKChromeMount(self); }
- (void)layoutSubviews { %orig; DKChromeReconcile(self); }
- (void)setAlpha:(CGFloat)value { %orig(DKChromeAlpha(self, value)); }
%end

%hook AWELandscapeFeedEntryView
- (void)didMoveToWindow { %orig; DKChromeMount(self); }
- (void)layoutSubviews { %orig; DKChromeReconcile(self); }
- (void)setAlpha:(CGFloat)value { %orig(DKChromeAlpha(self, value)); }
%end

%ctor {
    %init;
    DKSmartCleanRegisterRefresh(@"feed.immersive-chrome", ^{
        for (UIView *view in sMounted.allObjects) DKChromeReconcile(view);
        DKDebugInspectorUpdateWrench();
    });
}
