// 清屏按钮与长按倍速提示的玻璃外观，保留原生内容和触摸入口。
#import "DKPlaybackOverlay.h"
#import "DKGlassTabBar.h"
#import "DKGlassGuard.h"
#import "DKGlassFlexView.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DKVideoStyleSurface.h"
#import "DKViewAdjust.h"
#import "DouyinHeaders.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

@interface AWEPlayDanmakuInputContainView : UIView
@end

@interface DKPlaybackGlassState : NSObject
@property (nonatomic, strong) DKGlassFlexView *glass;
@property (nonatomic, strong) DKVideoMatteBackdropView *matteBackdrop;
@property (nonatomic, strong) DKVideoPinkMistGlassView *pinkMistOverlay;
@property (nonatomic) BOOL originalClips;
@property (nonatomic) NSInteger material;
@property (nonatomic) BOOL clear;
@property (nonatomic) BOOL matte;
@property (nonatomic) BOOL pinkMist;
@property (nonatomic) UIUserInterfaceStyle style;
@end
@implementation DKPlaybackGlassState
@end

static char kDKPlaybackGlassKey;
static char kDKFeedMatteBackdropKey;
static char kDKFeedMatteOrigClipsKey;
static NSHashTable<UIView *> *gDKPlaybackGlassHosts;
static NSHashTable<UIView *> *gDKFeedMatteButtons;
static NSHashTable<UIWindowScene *> *gDKPlaybackGlassScenes;

static BOOL DKPlaybackGlassEnabled(void) {
    return DKGlassOSAvailable() && DKGlassTabBarActive();
}

// 短视频 / 短剧界面的原生独立按钮（如「全屏观看」「弹幕」）：在柔性粉雾下统一为视频同款 #F5F2F6 哑光雾白。
static void DKFeedButtonMatteSync(UIView *host) {
    if (!host) return;
    [gDKFeedMatteButtons addObject:host];
    BOOL enabled = DKPlaybackGlassEnabled() && DKGlassTabBarUsesMatte()
        && !host.hidden && host.alpha > 0.01 && !CGRectIsEmpty(host.bounds);
    DKVideoMatteBackdropView *matte = objc_getAssociatedObject(host, &kDKFeedMatteBackdropKey);
    if (!enabled) {
        if (matte) {
            [matte removeFromSuperview];
            objc_setAssociatedObject(host, &kDKFeedMatteBackdropKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKAdjustClearBackground(host, NO);
            for (UIView *sub in host.subviews) {
                if (sub.class == UIView.class && sub.subviews.count == 0) DKAdjustClearBackground(sub, NO);
            }
            DKVideoStyleApplyDarkInk(host, NO);
            NSNumber *origClips = objc_getAssociatedObject(host, &kDKFeedMatteOrigClipsKey);
            if (origClips) {
                host.clipsToBounds = origClips.boolValue;
                objc_setAssociatedObject(host, &kDKFeedMatteOrigClipsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
        return;
    }
    if (!matte) {
        objc_setAssociatedObject(host, &kDKFeedMatteOrigClipsKey, @(host.clipsToBounds), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        matte = [[DKVideoMatteBackdropView alloc] initWithFrame:host.bounds];
        matte.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(host, &kDKFeedMatteBackdropKey, matte, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    host.clipsToBounds = NO;
    DKAdjustClearBackground(host, YES);
    for (UIView *sub in host.subviews) {
        if (sub != matte && sub.class == UIView.class && sub.subviews.count == 0) {
            DKAdjustClearBackground(sub, YES);
        }
    }
    if (matte.superview != host) [host insertSubview:matte atIndex:0];
    if (!CGRectEqualToRect(matte.frame, host.bounds)) matte.frame = host.bounds;
    DKVideoStyleApplyDarkInk(host, YES);
}

static void DKPlaybackGlassSync(UIView *host, CGRect frame, BOOL enabled, BOOL interactive, NSInteger material)
    API_AVAILABLE(ios(26.0)) {
    [gDKPlaybackGlassHosts addObject:host];
    DKPlaybackGlassState *state = objc_getAssociatedObject(host, &kDKPlaybackGlassKey);
    if (!enabled || CGRectIsEmpty(frame) || CGRectIsNull(frame)
        || !isfinite(frame.origin.x) || !isfinite(frame.origin.y)
        || !isfinite(frame.size.width) || !isfinite(frame.size.height)) {
        if (state) {
            if (state.matte) DKVideoStyleApplyDarkInk(host, NO);
            [state.matteBackdrop removeFromSuperview];
            [state.pinkMistOverlay removeFromSuperview];
            [state.glass removeFromSuperview];
            if (!host.clipsToBounds) host.clipsToBounds = state.originalClips;
            objc_setAssociatedObject(host, &kDKPlaybackGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    UIWindowScene *scene = host.window.windowScene;
    if (scene && ![gDKPlaybackGlassScenes containsObject:scene]) {
        [gDKPlaybackGlassScenes addObject:scene];
        [scene registerForTraitChanges:@[ UITraitUserInterfaceStyle.class ]
                          withHandler:^(__unused UIWindowScene *changed, __unused UITraitCollection *previous) {
            DKPlaybackOverlayGlassRefresh();
        }];
    }
    BOOL matte = !material && DKGlassTabBarUsesMatte();
    BOOL pinkMist = !material && DKGlassTabBarUsesPinkMistGlass();
    BOOL clear = material == 1 || (!material && DKPrefBool(DKKeyGlassTabBarClear) && !matte && !pinkMist);
    // 抖音「经典模式」将窗口固定在 iOS Light 外观但内部处于深色主题（!isLightTheme），
    // 且二倍速胶囊与清屏播放控件始终悬浮于深色视频画面、前景固定纯白字与白图标：
    // 1. 常规模糊玻璃锁定 Dark，彻底消除白天系统浅色模式下长按二倍速胶囊变成刺眼白雾玻璃；
    // 2. 透明/粉雾玻璃优先读取抖音内部 AWEUIThemeManager 深浅主题，经典模式白天同样保持深色通透玻璃。
    BOOL douyinDarkTheme = YES;
    Class themeMgrCls = NSClassFromString(@"AWEUIThemeManager");
    if (themeMgrCls) {
        SEL sharedSel = NSSelectorFromString(@"sharedInstance");
        SEL lightSel = NSSelectorFromString(@"isLightTheme");
        if ([themeMgrCls respondsToSelector:sharedSel]) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)(themeMgrCls, sharedSel);
            if (mgr && [mgr respondsToSelector:lightSel]) {
                douyinDarkTheme = !((BOOL (*)(id, SEL))objc_msgSend)(mgr, lightSel);
            }
        } else if ([themeMgrCls respondsToSelector:lightSel]) {
            douyinDarkTheme = !((BOOL (*)(id, SEL))objc_msgSend)(themeMgrCls, lightSel);
        }
    }
    UIUserInterfaceStyle style = UIUserInterfaceStyleDark;
    if (matte) {
        style = UIUserInterfaceStyleLight;
    } else if (clear || pinkMist) {
        if (douyinDarkTheme) {
            style = UIUserInterfaceStyleDark;
        } else {
            UIUserInterfaceStyle sceneStyle = scene.traitCollection.userInterfaceStyle;
            style = (sceneStyle == UIUserInterfaceStyleLight) ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
        }
    }
    BOOL fresh = state == nil;
    if (fresh) {
        state = [DKPlaybackGlassState new];
        state.originalClips = host.clipsToBounds;
        state.glass = [[DKGlassFlexView alloc] initWithFrame:frame];
        state.glass.userInteractionEnabled = NO;
        state.glass.flexSourceView = interactive ? host : nil;
        state.glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
        objc_setAssociatedObject(host, &kDKPlaybackGlassKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // 宿主重建子视图时可能连同玻璃一起移除，始终挂回原生内容下方。
    if (state.glass.superview != host) [host insertSubview:state.glass atIndex:0];
    host.clipsToBounds = NO;
    if (!CGRectEqualToRect(state.glass.frame, frame)) state.glass.frame = frame;
    if (matte) {
        UIView *content = state.glass.contentView;
        if (state.pinkMistOverlay) {
            [state.pinkMistOverlay removeFromSuperview];
            state.pinkMistOverlay = nil;
        }
        if (fresh || !state.matte || state.pinkMist || state.glass.effect != nil) {
            state.matte = YES;
            state.pinkMist = NO;
            state.clear = NO;
            state.style = style;
            state.glass.effect = nil;
            if (!state.matteBackdrop) {
                state.matteBackdrop = [[DKVideoMatteBackdropView alloc] initWithFrame:content.bounds];
                state.matteBackdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            }
            if (state.matteBackdrop.superview != content) [content insertSubview:state.matteBackdrop atIndex:0];
        }
        if (!CGRectEqualToRect(state.matteBackdrop.frame, content.bounds)) state.matteBackdrop.frame = content.bounds;
        DKVideoStyleApplyDarkInk(host, YES);
    } else {
        if (state.matte) {
            DKVideoStyleApplyDarkInk(host, NO);
            [state.matteBackdrop removeFromSuperview];
            state.matteBackdrop = nil;
        }
        if (fresh || state.material != material || state.matte || state.pinkMist != pinkMist || state.clear != clear
            || state.style != style || state.glass.effect == nil) {
            state.matte = NO;
            state.pinkMist = pinkMist;
            state.clear = clear;
            state.style = style;
            state.glass.overrideUserInterfaceStyle = style;
            state.material = material;
            state.glass.clipsToBounds = material == 2;
            if (material == 1) {
                UIGlassEffect *liquid = [UIGlassEffect effectWithStyle:UIGlassEffectStyleClear];
                liquid.interactive = interactive;
                state.glass.effect = liquid;
            } else if (material == 2) {
                state.glass.effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
            } else {
                state.glass.effect = DKGlassTabBarMakeEffect(style, interactive);
            }
        }
        UIView *content = state.glass.contentView;
        if (pinkMist) {
            if (!state.pinkMistOverlay) {
                state.pinkMistOverlay = [[DKVideoPinkMistGlassView alloc] initWithFrame:content.bounds];
                state.pinkMistOverlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            }
            state.pinkMistOverlay.lightBackdrop = NO;
            if (state.pinkMistOverlay.superview != content) [content insertSubview:state.pinkMistOverlay atIndex:0];
            if (!CGRectEqualToRect(state.pinkMistOverlay.frame, content.bounds)) state.pinkMistOverlay.frame = content.bounds;
        } else if (state.pinkMistOverlay) {
            [state.pinkMistOverlay removeFromSuperview];
            state.pinkMistOverlay = nil;
        }
    }
}

static void DKPureGlassSync(AFDRoundRectangleBoxView *box) API_AVAILABLE(ios(26.0)) {
    NSInteger mode = DKPrefInteger(DKKeyPureControlsGlassStyle);
    BOOL enabled = (mode || DKPlaybackGlassEnabled()) && DKPlaybackOverlayIsPureControl(box);
    // 原生盒子分别为退出单键与暂停 / 倍速双键，正方形自然形成圆形。
    DKPlaybackGlassSync(box, box.bounds, enabled, YES, mode);
}

static void DKPureTransportGlassSync(UIView *toolbar) API_AVAILABLE(ios(26.0)) {
    NSInteger mode = DKPrefInteger(DKKeyPureControlsGlassStyle);
    BOOL enabled = (mode || DKPlaybackGlassEnabled()) && DKPlaybackOverlayIsPureControl(toolbar)
        && !toolbar.hidden && toolbar.alpha > 0.01;
    CGRect content = CGRectNull;
    CGFloat height = 0.0;
    if (enabled) {
        Class buttonClass = NSClassFromString(@"AFDRoundRectangleButton");
        Class boxClass = NSClassFromString(@"AFDRoundRectangleBoxView");
        // 原生盒子内的退出 / 倍速单独保留；直属按钮构成中间播放控制组。
        for (UIView *item in toolbar.subviews) {
            if (item.hidden || item.alpha <= 0.01 || CGRectIsEmpty(item.bounds)) continue;
            if ([item isKindOfClass:boxClass]) height = MAX(height, CGRectGetHeight(item.bounds));
            if ([item isKindOfClass:buttonClass]) {
                content = CGRectUnion(content, [item convertRect:item.bounds toView:toolbar]);
            }
        }
    }
    CGRect frame = CGRectNull;
    if (!CGRectIsNull(content)) {
        height = MAX(height, CGRectGetHeight(content));
        frame = CGRectIntersection(toolbar.bounds,
            CGRectInset(content, -height / 2.0, -(height - CGRectGetHeight(content)) / 2.0));
    }
    // 胶囊只提供材质，三个按钮沿用各自的原生按压反馈和触摸路径。
    DKPlaybackGlassSync(toolbar, frame, enabled, NO, mode);
}

// 清屏工具条是清屏页根视图的直属子视图；按钮直接挂在工具条上，或在工具条的原生盒子里。
static UIView *DKPureToolbarForButton(UIView *button) {
    UIView *toolbar = button.superview;
    if ([toolbar isKindOfClass:NSClassFromString(@"AFDRoundRectangleBoxView")]) toolbar = toolbar.superview;
    UIResponder *page = toolbar.superview.nextResponder;
    return [page isKindOfClass:NSClassFromString(@"AFDPureModePageContainerViewController")] ? toolbar : nil;
}

static void DKPureGlassLayoutPage(UIViewController *page) API_AVAILABLE(ios(26.0)) {
    Class boxClass = NSClassFromString(@"AFDRoundRectangleBoxView");
    for (UIView *toolbar in page.viewIfLoaded.subviews) {
        for (UIView *item in toolbar.subviews) {
            if (![item isKindOfClass:boxClass]) continue;
            DKPureTransportGlassSync(toolbar);
            break;
        }
    }
}

static CGRect DKSpeedHintFrame(AFDFastSpeedView *view) {
    CGRect content = CGRectNull;
    for (UIView *item in @[ view.bottomTextView ?: NSNull.null,
                            view.bottomSpeedTextView ?: NSNull.null,
                            view.drageToPureModeTextView ?: NSNull.null,
                            view.bottomArrowView ?: NSNull.null,
                            view.downLockArrowView ?: NSNull.null ]) {
        if (![item isKindOfClass:UIView.class] || item.hidden || item.alpha <= 0.01
            || item.superview != view || CGRectIsEmpty(item.bounds)) continue;
        content = CGRectUnion(content, [item convertRect:item.bounds toView:view]);
    }
    if (CGRectIsNull(content)) return CGRectNull;
    CGFloat height = CGRectGetHeight(content);
    // 留白按实际文字 / 箭头高度计算，胶囊始终包住可见内容。
    return CGRectIntersection(view.bounds, CGRectInset(content, -height * 0.55, -height * 0.35));
}

static void DKSpeedGlassSync(AFDFastSpeedView *view) API_AVAILABLE(ios(26.0)) {
    BOOL enabled = DKPlaybackGlassEnabled();
    DKPlaybackGlassSync(view, enabled ? DKSpeedHintFrame(view) : CGRectNull, enabled, NO, 0);
}

void DKPlaybackOverlayGlassRefresh(void) {
    if (!DKGlassOSAvailable()) return;
    if (@available(iOS 26.0, *)) {
        Class speedClass = NSClassFromString(@"AFDFastSpeedView");
        Class boxClass = NSClassFromString(@"AFDRoundRectangleBoxView");
        for (UIView *host in gDKPlaybackGlassHosts.allObjects) {
            if ([host isKindOfClass:speedClass]) DKSpeedGlassSync((AFDFastSpeedView *)host);
            else if ([host isKindOfClass:boxClass]) DKPureGlassSync((AFDRoundRectangleBoxView *)host);
            else DKPureTransportGlassSync(host);
        }
        for (UIView *button in gDKFeedMatteButtons.allObjects) {
            DKFeedButtonMatteSync(button);
        }
    }
}

%group DKPlaybackGlass
%hook AFDPureModePageContainerViewController
- (void)viewDidLayoutSubviews {
    %orig;
    if (@available(iOS 26.0, *)) DKPureGlassLayoutPage(self);
}
%end

%hook AFDRoundRectangleBoxView
- (void)layoutSubviews {
    %orig;
    if (@available(iOS 26.0, *)) DKPureGlassSync(self);
}
- (void)didMoveToWindow {
    %orig;
    if (@available(iOS 26.0, *)) DKPureGlassSync(self);
}
%end

%hook AFDRoundRectangleButton
// 换作品重建工具条时，清屏页布局早于工具条为新按钮落位；按钮布局时按最终位置重算胶囊。
- (void)layoutSubviews {
    %orig;
    if (@available(iOS 26.0, *)) {
        UIView *toolbar = DKPureToolbarForButton(self);
        if (toolbar) DKPureTransportGlassSync(toolbar);
    }
}
%end

%hook AFDFastSpeedView
- (void)layoutSubviews {
    %orig;
    if (@available(iOS 26.0, *)) DKSpeedGlassSync(self);
}
- (void)didMoveToWindow {
    %orig;
    if (@available(iOS 26.0, *)) DKSpeedGlassSync(self);
}
- (void)awe_themeReload {
    %orig;
    if (@available(iOS 26.0, *)) DKSpeedGlassSync(self);
}
%end

%hook AWELandscapeFeedEntryView
- (void)layoutSubviews {
    %orig;
    if (@available(iOS 26.0, *)) DKFeedButtonMatteSync(self);
}
- (void)didMoveToWindow {
    %orig;
    if (@available(iOS 26.0, *)) DKFeedButtonMatteSync(self);
}
%end

%hook AWEPlayDanmakuInputContainView
- (void)layoutSubviews {
    %orig;
    if (@available(iOS 26.0, *)) DKFeedButtonMatteSync(self);
}
- (void)didMoveToWindow {
    %orig;
    if (@available(iOS 26.0, *)) DKFeedButtonMatteSync(self);
}
%end
%end

%ctor {
    gDKPlaybackGlassHosts = [NSHashTable weakObjectsHashTable];
    gDKFeedMatteButtons = [NSHashTable weakObjectsHashTable];
    gDKPlaybackGlassScenes = [NSHashTable weakObjectsHashTable];
    DKSettingsRegister(DKKeyPureControlsGlassStyle, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyPureControlsGlassStyle, @"清屏播放控件",
            @[ @"跟随底栏", @"液态玻璃", @"模糊玻璃" ]);
        DKSettingsOnChange(item, ^{ DKPlaybackOverlayRefresh(); });
        return DKSettingsWithInfo(item, @"调整清屏页的退出、播放、暂停和倍速按钮。单独选择材质时无需开启玻璃底栏。");
    });
    if (DKGlassOSAvailable()) { %init(DKPlaybackGlass); }
}
