#import "DKSmartCleanChrome.h"
#import "DKInstagramStyle.h"
#import "DKSmartClean.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DKSmartCleanPolicy.h"
#import "DKDebugInspector.h"
#import "DKDockMotion.h"
#import "DKTabBarPagePan.h"
#import "DKTopBarMotionController.h"
#import "DKViewAdjust.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>

// Only register the feed's chrome roots. The player, sticker/subtitle views and
// scrolling danmaku are siblings of these roots in the playback hierarchy.
static NSHashTable<UIView *> *sMounted;
static char sHostAlpha;
static __weak UIView *sWritingAlpha;

// One cached link per window. The top bar itself can be rebuilt between
// frames, so read the owner's current property when committing the pose.
@interface DKTopChromeBinding : NSObject
@property (nonatomic, weak) UIViewController *page;
@property (nonatomic, weak) AWEFeedContainerViewController *owner;
@property (nonatomic, weak) UITabBarController *tabs;
@property (nonatomic, weak) UIViewController *selected;
@property (nonatomic, weak) UIView *moved;
@end
@implementation DKTopChromeBinding
@end
static char sTopBinding;

void DKFeedTopChromeApplyDockPose(UIWindow *window, UIView *container, CGFloat progress, CGFloat shellY) {
    if (!window) return;
    DKTopChromeBinding *binding = objc_getAssociatedObject(window, &sTopBinding);
    if (!container || container.window != window) {
        if (binding.moved) DKAdjustSetDockTranslation(binding.moved, 0);
        if (binding) objc_setAssociatedObject(window, &sTopBinding, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    // O(1) 120Hz 快路径：当顶栏独立动态交互或 INS 自动显隐已接管时直接短路，彻底省去每帧控制器树递归扫描。
    if (UIAccessibilityIsReduceMotionEnabled()
        || DKTopBarMotionIsActive()
        || DKInstagramTopBarAutoHideActive()) {
        if (binding.moved) {
            DKAdjustSetDockTranslation(binding.moved, 0);
            binding.moved = nil;
        }
        return;
    }
    AWEFeedContainerViewController *owner = binding.owner;
    BOOL reusable = (binding && binding.page && owner
                     && owner.topBarContainer.window == window
                     && binding.tabs
                     && binding.tabs.selectedViewController == binding.selected);
    if (!reusable) {
        UIViewController *page = DKSmartCleanPlaybackPageInWindow(window);
        if (!binding) {
            if (!page) return;
            binding = [DKTopChromeBinding new];
            objc_setAssociatedObject(window, &sTopBinding, binding, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (page && binding.page != page) {
            binding.page = page;
            binding.owner = nil;
            for (UIViewController *vc = page; vc; vc = vc.parentViewController) {
                if (![vc isKindOfClass:%c(AWEFeedContainerViewController)]) continue;
                UITabBarController *tabs = DKTabBarControllerForView(container);
                if (tabs && ![vc.viewIfLoaded isDescendantOfView:tabs.selectedViewController.viewIfLoaded]) break;
                binding.owner = (AWEFeedContainerViewController *)vc;
                binding.tabs = tabs;
                binding.selected = tabs.selectedViewController;
                break;
            }
        }
        owner = binding.owner;
    }
    UIView *top = owner.topBarContainer;
    if (top.window != window || binding.tabs.selectedViewController != binding.selected
        || owner.isRefreshDragging
        || DKSmartCleanCommentIsActiveInWindow(window)) top = nil;
    if (binding.moved != top) {
        if (binding.moved) DKAdjustSetDockTranslation(binding.moved, 0);
        binding.moved = top;
    }
    if (top) DKAdjustSetDockTranslation(top, DKDockTopBarTranslation(progress, shellY));
}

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

BOOL DKSmartCleanInheritsChromeFade(UIView *view, DKSmartCleanRule rule, NSString *component) {
    if (rule.source != DKSmartCleanRuleSourcePresetImmersiveCore
        && rule.source != DKSmartCleanRuleSourcePresetImmersiveBase) return NO;
    AWEPlayInteractionViewController *page = (id)DKSmartCleanPlaybackPageInWindow(view.window);
    if (!DKSmartCleanIsImmersiveCoreActiveForPage(page) || DKSmartCleanIsPersistentFeedBadge(component)) return NO;
    for (UIView *parent = view.superview; parent; parent = parent.superview) {
        if ([sMounted containsObject:parent] && DKChromeBelongsToPage(parent, page)) return YES;
    }
    return NO;
}

static void DKChromeReconcile(UIView *view, BOOL mounting) {
    // Mounted roots transition together on the queued refresh. A native layout
    // in between must not preempt that fade. New roots sync immediately below.
    if (!mounting && DKSmartCleanChromeTransitionPending()) return;
    AWEPlayInteractionViewController *page = (id)DKSmartCleanPlaybackPageInWindow(view.window);
    BOOL hide = DKSmartCleanIsImmersiveCoreActiveForPage(page) && DKChromeBelongsToPage(view, page);
    if (DKSmartCleanIsQuickClearActiveForPage(page) && DKChromeBelongsToPage(view, page)) {
        if ([view isKindOfClass:%c(AWENormalModeTabBar)]) hide = DKPrefBool(DKKeyPlaybackClearHideBottom);
        // 进度由清屏逻辑分别接管，沉浸模式不能把可拖动的透明进度条置为 alpha=0。
        if ([view isKindOfClass:%c(AWEDPlayerProgressContainerView)]
            || [view isKindOfClass:%c(AWEStoryProgressContainerView)]) hide = NO;
    }
    DKChromeSetHidden(view, hide);
}

static void DKChromeMount(UIView *view) {
    if (!view.window) {
        [sMounted removeObject:view];
        [UIView performWithoutAnimation:^{ DKChromeSetHidden(view, NO); }];
        return;
    }
    if (!sMounted) sMounted = [NSHashTable weakObjectsHashTable];
    [sMounted addObject:view];
    [UIView performWithoutAnimation:^{ DKChromeReconcile(view, YES); }];
}

%hook AWEElementStackView
- (void)setHidden:(BOOL)hidden {
    if (!hidden && DKSmartCleanQuickClearShouldClaimControl(self)) return;
    %orig;
}
- (void)didMoveToWindow {
    %orig;
    if (self.window && !self.hidden && DKSmartCleanQuickClearShouldClaimControl(self)) self.hidden = YES;
    DKChromeMount(self);
}
- (void)layoutSubviews {
    %orig;
    if (self.window && !self.hidden && DKSmartCleanQuickClearShouldClaimControl(self)) self.hidden = YES;
    DKChromeReconcile(self, NO);
}
- (void)setAlpha:(CGFloat)value { %orig(DKChromeAlpha(self, value)); }
%end

%hook AWEFeedTopBarContainer
- (void)setHidden:(BOOL)hidden {
    if (!hidden && DKSmartCleanQuickClearOwns(self)) return;
    %orig;
}
- (void)didMoveToWindow {
    %orig;
    DKChromeMount(self);
    if (self.window) {
        DKTopChromeBinding *binding = objc_getAssociatedObject(self.window, &sTopBinding);
        binding.page = nil;
    } else {
        DKAdjustSetDockTranslation(self, 0);
    }
}
- (void)layoutSubviews { %orig; DKChromeReconcile(self, NO); }
- (void)setAlpha:(CGFloat)value { %orig(DKChromeAlpha(self, value)); }
%end

%hook AWENormalModeTabBar
- (void)didMoveToWindow { %orig; DKChromeMount(self); }
- (void)layoutSubviews { %orig; DKChromeReconcile(self, NO); }
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (DKSmartCleanChromeIsHidden(self)) return nil;
    return %orig;
}
%end

%hook AWEDPlayerProgressContainerView
- (void)didMoveToWindow { %orig; DKChromeMount(self); }
- (void)layoutSubviews { %orig; DKChromeReconcile(self, NO); }
- (void)setAlpha:(CGFloat)value { %orig(DKChromeAlpha(self, value)); }
%end

%hook AWEStoryProgressContainerView
- (void)didMoveToWindow { %orig; DKChromeMount(self); }
- (void)layoutSubviews { %orig; DKChromeReconcile(self, NO); }
- (void)setAlpha:(CGFloat)value { %orig(DKChromeAlpha(self, value)); }
%end

%hook AWELandscapeFeedEntryView
- (void)didMoveToWindow { %orig; DKChromeMount(self); }
- (void)layoutSubviews { %orig; DKChromeReconcile(self, NO); }
- (void)setAlpha:(CGFloat)value { %orig(DKChromeAlpha(self, value)); }
%end

// 长按倍速提示在清屏之后才挂载，不会出现在首次清屏的控件树里。
%group DKQuickClearSpeed
%hook AFDFastSpeedView
- (void)didMoveToWindow {
    %orig;
    UIView *view = (UIView *)self;
    if (view.window && !view.hidden && DKSmartCleanQuickClearShouldClaimControl(view)) view.hidden = YES;
}
- (void)setHidden:(BOOL)hidden {
    if (!hidden && DKSmartCleanQuickClearShouldClaimControl((UIView *)self)) { %orig(YES); return; }
    %orig;
}
%end
%end

%group DKQuickClearBaseElement
%hook AWEBaseElementView
- (void)setHidden:(BOOL)hidden {
    if (!hidden && DKSmartCleanQuickClearShouldClaimControl(self)) return;
    %orig;
}
- (void)didMoveToWindow {
    %orig;
    if (self.window && !self.hidden && DKSmartCleanQuickClearShouldClaimControl(self)) self.hidden = YES;
}
%end
%end

%group DKQuickClearLiveGuideView
%hook AWELivePrestreamGuideView
- (void)setHidden:(BOOL)hidden {
    if (!hidden && DKSmartCleanQuickClearShouldClaimControl(self)) return;
    %orig;
}
- (void)didMoveToWindow {
    %orig;
    if (self.window && !self.hidden && DKSmartCleanQuickClearShouldClaimControl(self)) self.hidden = YES;
}
%end
%end

%group DKQuickClearLiveTagView
%hook AWELiveFeedLabelTagView
- (void)setHidden:(BOOL)hidden {
    if (!hidden && DKSmartCleanQuickClearShouldClaimControl(self)) return;
    %orig;
}
- (void)didMoveToWindow {
    %orig;
    if (self.window && !self.hidden && DKSmartCleanQuickClearShouldClaimControl(self)) self.hidden = YES;
}
%end
%end

%group DKQuickClearLivingTagView
%hook AWELivingTagView
- (void)setHidden:(BOOL)hidden {
    if (!hidden && DKSmartCleanQuickClearShouldClaimControl(self)) return;
    %orig;
}
- (void)didMoveToWindow {
    %orig;
    if (self.window && !self.hidden && DKSmartCleanQuickClearShouldClaimControl(self)) self.hidden = YES;
}
%end
%end

%ctor {
    %init;
    if (NSClassFromString(@"AFDFastSpeedView")) %init(DKQuickClearSpeed);
    if (NSClassFromString(@"AWEBaseElementView")) %init(DKQuickClearBaseElement);
    if (NSClassFromString(@"AWELivePrestreamGuideView")) %init(DKQuickClearLiveGuideView);
    if (NSClassFromString(@"AWELiveFeedLabelTagView")) %init(DKQuickClearLiveTagView);
    if (NSClassFromString(@"AWELivingTagView")) %init(DKQuickClearLivingTagView);
    DKSmartCleanRegisterRefresh(@"feed.immersive-chrome", ^{
        for (UIView *view in sMounted.allObjects) DKChromeReconcile(view, NO);
        DKDebugInspectorUpdateWrench();
    });
}
