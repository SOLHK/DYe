// Scoped system appearance for the native views used by INS pages + global plugin appearance sync.
#import "DKInstagramSystemThemeSync.h"
#import "DKChatInput.h"
#import "DKGlassTabBar.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKInstagramStyle.h"
#import "DKKeys.h"
#import "DKListenGlass.h"
#import "DKNoteDetailGlassShared.h"
#import "DKPlaybackClean.h"
#import "DKPlaybackOverlay.h"
#import "DKSearchClean.h"
#import "DKSideBarMallDarkTheme.h"
#import "DKSettings.h"
#import "DKTopBarGlass.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

@interface UIView (DKInsNativeThemeSync)
- (void)awe_preferLightTheme;
- (void)awe_themeReloadShouldEnumerateSubviews:(BOOL)enumerate canOptimize:(BOOL)optimize;
@end

static char kSavedStyleKey;
static char kAppliedStyleKey;
static char kAppliedNativePreferenceKey;
static char kAppliedNativePreferenceStyleKey;
static BOOL sDKInsThemeSyncing = NO;
static NSHashTable<UIView *> *sDKInsPendingThemeReloadViews = nil;
static BOOL sDKInsThemeReloadScheduled = NO;

BOOL DKInsIsNativeSystemThemeSyncing(void) {
    return sDKInsThemeSyncing;
}

static void DKInsScheduleCoalescedNativeThemeSubtreeReload(UIView *view) {
    if (!view) return;
    if (!sDKInsPendingThemeReloadViews) {
        sDKInsPendingThemeReloadViews = [NSHashTable weakObjectsHashTable];
    }
    [sDKInsPendingThemeReloadViews addObject:view];
    if (sDKInsThemeReloadScheduled) return;
    sDKInsThemeReloadScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        sDKInsThemeReloadScheduled = NO;
        NSSet<UIView *> *candidates = sDKInsPendingThemeReloadViews.setRepresentation;
        [sDKInsPendingThemeReloadViews removeAllObjects];
        if (candidates.count == 0) return;

        NSMutableArray<UIView *> *roots = [NSMutableArray arrayWithCapacity:candidates.count];
        for (UIView *v in candidates) {
            if (!v.window || ![v respondsToSelector:@selector(awe_themeReloadShouldEnumerateSubviews:canOptimize:)]) {
                continue;
            }
            BOOL coveredByAncestor = NO;
            for (UIView *anc = v.superview; anc; anc = anc.superview) {
                if ([candidates containsObject:anc] && anc.window == v.window) {
                    coveredByAncestor = YES;
                    break;
                }
            }
            if (!coveredByAncestor) [roots addObject:v];
        }
        if (roots.count == 0) return;

        [UIView performWithoutAnimation:^{
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            BOOL prevSync = sDKInsThemeSyncing;
            sDKInsThemeSyncing = YES;
            @try {
                for (UIView *rootView in roots) {
                    [rootView awe_themeReloadShouldEnumerateSubviews:YES canOptimize:NO];
                }
            } @finally {
                sDKInsThemeSyncing = prevSync;
                [CATransaction commit];
            }
        }];
    });
}

void DKInsSyncNativeSystemThemeWithOptions(UIView *view, BOOL active, BOOL enumerateSubtree) {
    if (!NSThread.isMainThread || !view || sDKInsThemeSyncing) return;
    NSNumber *applied = objc_getAssociatedObject(view, &kAppliedStyleKey);
    if (!active && !applied) return;

    BOOL ownsPreference = [objc_getAssociatedObject(view, &kAppliedNativePreferenceKey) boolValue];
    NSNumber *appliedPrefStyle = objc_getAssociatedObject(view, &kAppliedNativePreferenceStyleKey);

    UIUserInterfaceStyle style;
    if (active) {
        style = DKInsPageInterfaceStyle(view);
        BOOL styleUnchanged = (applied && applied.integerValue == style && view.overrideUserInterfaceStyle == style);
        BOOL prefUnchanged = (!ownsPreference || (appliedPrefStyle && appliedPrefStyle.integerValue == style));
        if (styleUnchanged && prefUnchanged) return;
        if (!applied) {
            objc_setAssociatedObject(view, &kSavedStyleKey, @(view.overrideUserInterfaceStyle),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        objc_setAssociatedObject(view, &kAppliedStyleKey, @(style), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        style = (UIUserInterfaceStyle)[objc_getAssociatedObject(view, &kSavedStyleKey) integerValue];
        objc_setAssociatedObject(view, &kSavedStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kAppliedStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (view.overrideUserInterfaceStyle != applied.integerValue) style = view.overrideUserInterfaceStyle;
    }

    BOOL didMutateTheme = NO;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    sDKInsThemeSyncing = YES;
    @try {
        if (view.overrideUserInterfaceStyle != style) {
            view.overrideUserInterfaceStyle = style;
            didMutateTheme = YES;
        }

        // Only take ownership of a native preference that can be removed on disable.
        if (active && (ownsPreference
            || ([view respondsToSelector:@selector(awe_hasPreferredTheme)]
                && [view respondsToSelector:@selector(awe_preferLightTheme)]
                && [view respondsToSelector:@selector(awe_preferDarkTheme)]
                && [view respondsToSelector:@selector(awe_cancelPreferredTheme)]
                && ![view awe_hasPreferredTheme]))) {
            if (!ownsPreference || !appliedPrefStyle || appliedPrefStyle.integerValue != style) {
                objc_setAssociatedObject(view, &kAppliedNativePreferenceKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(view, &kAppliedNativePreferenceStyleKey, @(style), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (style == UIUserInterfaceStyleDark) [view awe_preferDarkTheme];
                else [view awe_preferLightTheme];
                didMutateTheme = YES;
            }
        } else if (!active && ownsPreference) {
            objc_setAssociatedObject(view, &kAppliedNativePreferenceKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kAppliedNativePreferenceStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [view awe_cancelPreferredTheme];
            didMutateTheme = YES;
        }

        if (view.overrideUserInterfaceStyle != style) {
            view.overrideUserInterfaceStyle = style;
            didMutateTheme = YES;
        }
    } @finally {
        sDKInsThemeSyncing = NO;
        [CATransaction commit];
    }

    if (enumerateSubtree && didMutateTheme
        && [view respondsToSelector:@selector(awe_themeReloadShouldEnumerateSubviews:canOptimize:)]) {
        if (view.window) {
            DKInsScheduleCoalescedNativeThemeSubtreeReload(view);
        } else {
            // 仅在首次尚未完成同色系子树枚举的新页面推入时同步刷完，避免已入栈的底层搜索页在详情页 pop 返回（view.window 暂为空）时阻塞首帧
            static char kDKInsLastOfflineEnumeratedStyleKey;
            NSNumber *lastOffline = objc_getAssociatedObject(view, &kDKInsLastOfflineEnumeratedStyleKey);
            if (!lastOffline || lastOffline.integerValue != style) {
                objc_setAssociatedObject(view, &kDKInsLastOfflineEnumeratedStyleKey, @(style), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [UIView performWithoutAnimation:^{
                    [CATransaction begin];
                    [CATransaction setDisableActions:YES];
                    BOOL prevSync = sDKInsThemeSyncing;
                    sDKInsThemeSyncing = YES;
                    @try {
                        [view awe_themeReloadShouldEnumerateSubviews:YES canOptimize:NO];
                    } @finally {
                        sDKInsThemeSyncing = prevSync;
                        [CATransaction commit];
                    }
                }];
            }
        }
    }
}

void DKInsSyncNativeSystemTheme(UIView *view, BOOL active) {
    DKInsSyncNativeSystemThemeWithOptions(view, active, YES);
}

static NSHashTable<UIWindowScene *> *sDKGlobalObservedScenes = nil;
static BOOL sDKPostingSynthesizedThemeNote = NO;

static void DKObserveGlobalAppearanceScene(UIWindowScene *scene) {
    if (!scene) return;
    DKPluginInterfaceStyle(nil);
    if (@available(iOS 17.0, *)) {
        if (!sDKGlobalObservedScenes) sDKGlobalObservedScenes = [NSHashTable weakObjectsHashTable];
        if ([sDKGlobalObservedScenes containsObject:scene]) return;
        [sDKGlobalObservedScenes addObject:scene];
        [scene registerForTraitChanges:@[ UITraitUserInterfaceStyle.class ]
                           withHandler:^(__unused UIWindowScene *changed, __unused UITraitCollection *previous) {
            DKNotifyPluginAppearanceDidChange();
        }];
    }
}

static void DKRefreshAllPluginSurfacesForAppearanceChange(void) {
    [UIView performWithoutAnimation:^{
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (!sDKPostingSynthesizedThemeNote) {
            sDKPostingSynthesizedThemeNote = YES;
            @try {
                [NSNotificationCenter.defaultCenter postNotificationName:@"AWEUIThemeChangeNotification"
                                                                  object:nil];
            } @catch (__unused NSException *e) {
            } @finally {
                sDKPostingSynthesizedThemeNote = NO;
            }
        }
        DKTopBarGlassRefresh();
        DKGlassTabBarRefresh();
        // 评论玻璃由 DKCommentGlass 的外观观察者统一刷新。
        DKPlaybackOverlayRefresh();
        DKPlaybackCleanRefresh();
        DKChatInputRefresh();
        DKNoteRefresh();
        DKSearchAppearanceRefresh();
        DKSideBarMallDarkThemeRefresh();
        DKListenControlGlassRefresh();
        DKListenPlayerGlassRefresh();
        DKListenFilterListGlassRefresh();
        DKInstagramMessagesRefreshAppearance();
        DKInstagramProfileRefresh();
        if (DKInstagramStyleEnabled()) {
            DKInstagramHomeFeedRefreshAppearance();
            DKInstagramPlayerControlsRefresh();
            DKInstagramDockRefresh();
            DKInstagramAuthorOverlayRefresh();
        }
        [CATransaction commit];
    }];
}

@interface DKThemeManagerHookTarget : NSObject
- (BOOL)isLightTheme;
+ (BOOL)isLightTheme;
@end

%group DKThemeManagerInstanceFollowHooks
%hook DKThemeManagerHookTarget
- (BOOL)isLightTheme {
    if (!DKBypassDouyinThemeOverride() && !DKAppearanceFollowsDouyin()) {
        UIUserInterfaceStyle style = DKSystemInterfaceStyle(nil);
        if (style != UIUserInterfaceStyleUnspecified) return style == UIUserInterfaceStyleLight;
    }
    return %orig;
}
%end
%end

%group DKThemeManagerClassFollowHooks
%hook DKThemeManagerHookTarget
+ (BOOL)isLightTheme {
    if (!DKBypassDouyinThemeOverride() && !DKAppearanceFollowsDouyin()) {
        UIUserInterfaceStyle style = DKSystemInterfaceStyle(nil);
        if (style != UIUserInterfaceStyleUnspecified) return style == UIUserInterfaceStyleLight;
    }
    return %orig;
}
%end
%end

%group DKGlobalAppearanceSyncHooks

%hook UIWindow
- (void)didMoveToWindowScene {
    %orig;
    DKObserveGlobalAppearanceScene(self.windowScene);
}
- (void)makeKeyAndVisible {
    %orig;
    DKObserveGlobalAppearanceScene(self.windowScene);
}
%end

%hook AWENormalModeTabBarController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKObserveGlobalAppearanceScene(self.viewIfLoaded.window.windowScene);
}
- (void)awe_themeReload {
    %orig;
    if (!sDKPostingSynthesizedThemeNote) DKNotifyPluginAppearanceDidChange();
}
%end

%end

%ctor {
    DKSettingsRegister(DKKeyAppearanceFollowMode, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyAppearanceFollowMode, @"深浅色外观跟随",
                                                 @[ @"跟随系统", @"跟随抖音" ]);
        DKSettingsOnChange(item, ^{
            DKNotifyPluginAppearanceDidChange();
        });
        return DKSettingsWithInfo(item,
            @"全局统一控制整个插件（评论区、顶栏、底栏、Instagram 风格、分享面板、通知横幅、图文详情、聊天页与弹窗等全部界面）的深浅色外观来源：\n"
            @"• 跟随系统：始终与 iOS 系统深浅色保持一致（即使抖音应用内设为浅色，系统深色时插件顶栏、底栏与评论区等仍显示暗色，反之亦然）；\n"
            @"• 跟随抖音：始终与抖音应用内深浅色保持一致（即使 iOS 系统为浅色，抖音设为深色时插件全部界面跟随显示暗色，反之亦然）。切换即时生效，无需重启。");
    });

    [NSNotificationCenter.defaultCenter addObserverForName:DKPluginAppearanceDidChangeNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *note) {
        DKRefreshAllPluginSurfacesForAppearanceChange();
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *note) {
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if ([s isKindOfClass:UIWindowScene.class]) {
                DKObserveGlobalAppearanceScene((UIWindowScene *)s);
            }
        }
    }];
    for (NSString *themeNote in @[ @"AWEUIThemeChangeNotification", @"AWEThemeDidChangeNotification", @"kAWEThemeDidChangeNotification" ]) {
        [NSNotificationCenter.defaultCenter addObserverForName:themeNote
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
            if (sDKPostingSynthesizedThemeNote) return;
            DKNotifyPluginAppearanceDidChange();
        }];
    }
    Class themeMgrCls = NSClassFromString(@"AWEUIThemeManager");
    if (themeMgrCls) {
        if ([themeMgrCls instancesRespondToSelector:@selector(isLightTheme)]) {
            %init(DKThemeManagerInstanceFollowHooks, DKThemeManagerHookTarget = themeMgrCls);
        }
        if ([themeMgrCls respondsToSelector:@selector(isLightTheme)]) {
            %init(DKThemeManagerClassFollowHooks, DKThemeManagerHookTarget = themeMgrCls);
        }
    }
    %init(DKGlobalAppearanceSyncHooks);
}
