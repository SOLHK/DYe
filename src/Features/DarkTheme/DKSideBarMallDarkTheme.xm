//
//  DKSideBarMallDarkTheme.xm
//  Dye
//
//  修复开启暗色模式时（含「跟随系统」暗色叠加抖音浅色，以及抖音深色下原生强制亮色的商城页）：
//   1. 个人主页右侧抽屉菜单与首页左侧抽屉菜单（AWELeftSideBarNavigationController / AWELeftSideBarViewController）仍为白底黑字；
//   2. 顶栏「商城」频道与底栏商城（AWEECNewMallViewController / AWEECMallBaseViewController / IESECMallCoreViewController）
//      顶部浅粉皮肤、搜索胶囊、快捷金刚区、SliceX 分类条与双列商品瀑布流卡片仍为亮白浅色且状态栏为黑字。
//

#import "DKSideBarMallDarkTheme.h"
#import "DKSearchClean.h"
#import "DKInstagramPalette.h"
#import "DKInstagramStyle.h"
#import "DKInstagramSystemThemeSync.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

typedef NS_ENUM(NSInteger, DKDarkSurfaceScope) {
    DKDarkSurfaceScopeNone = 0,
    DKDarkSurfaceScopeSideBar = 1,
    DKDarkSurfaceScopeMall = 2,
    DKDarkSurfaceScopeProfileSubpage = 3,
    DKDarkSurfaceScopeMessage = 4,
    DKDarkSurfaceScopeSettings = 5,
    DKDarkSurfaceScopeSearchLynx = 6,
};

static NSHashTable<UIViewController *> *gDKDarkActiveSideBarVCs = nil;
static NSHashTable<UIViewController *> *gDKDarkActiveMallVCs = nil;
static NSHashTable<UIViewController *> *gDKDarkActiveProfileSubpageVCs = nil;
static NSHashTable<UIViewController *> *gDKDarkActiveSettingsVCs = nil;
static NSHashTable<UIView *> *gDKDarkTrackedViews = nil;
static NSHashTable<CALayer *> *gDKDarkTrackedLayers = nil;
static char kDKDarkOrigSeparatorColKey;
static char kDKDarkOrigPlaceholderAttrKey;
static char kDKDarkAppliedPlaceholderAttrKey;

static BOOL gDKDarkMutating = NO;
static BOOL gDKDarkWritingLayerContents = NO;
static Class gDKLynxTextViewCls = Nil;

static char kDKDarkCoalescedPassKey;
static char kDKDarkOrigViewBgKey;
static char kDKDarkAppliedViewBgKey;
static char kDKDarkOrigViewAlphaKey;
static char kDKDarkAppliedViewAlphaKey;
static char kDKDarkOrigOverrideStyleKey;

static char kDKDarkOrigLayerBgKey;
static char kDKDarkAppliedLayerBgKey;
static char kDKDarkOrigLayerBorderColKey;
static char kDKDarkOrigLayerBorderWidthKey;
static char kDKDarkAppliedLayerBorderKey;
static char kDKDarkOrigLayerCornerRadiusKey;
static char kDKDarkOrigLayerCornerCurveKey;
static char kDKDarkAppliedCapsuleShapeKey;
static char kDKDarkOrigLayerContentsKey;
static char kDKDarkAppliedLayerContentsKey;
static char kDKDarkOrigGradColorsKey;
static char kDKDarkAppliedGradColorsKey;
static char kDKDarkOrigShapeFillKey;
static char kDKDarkAppliedShapeFillKey;

static char kDKDarkOrigTextColorKey;
static char kDKDarkAppliedTextColorKey;
static char kDKDarkOrigAttrTextKey;
static char kDKDarkAppliedAttrTextKey;
static char kDKDarkOrigYYLayoutKey;
static char kDKDarkAppliedYYLayoutKey;

static char kDKDarkOrigBtnTitleColKey;
static char kDKDarkAppliedBtnTitleColKey;
static char kDKDarkOrigBtnAttrTitleKey;
static char kDKDarkAppliedBtnAttrTitleKey;

static char kDKDarkOrigImageKey;
static char kDKDarkAppliedImageKey;
static char kDKDarkOrigTintKey;
static char kDKDarkCachedDualToneImageKey;
static char kDKDarkLynxSyncedKey;

#pragma mark - Palette & Color Utilities

static inline BOOL DKDarkUsesInsPalette(void) {
    return DKInstagramStyleEnabled() && !DKInsUsesNativeDarkPalette();
}

static UIColor *DKSideBarCanvasDarkColor(void) {
    if (DKDarkUsesInsPalette()) return DKInsPageBackground(YES);
    return [UIColor colorWithRed:0.086 green:0.094 blue:0.137 alpha:1.0]; // #161823
}

static UIColor *DKSideBarCardDarkColor(void) {
    if (DKDarkUsesInsPalette()) return DKInsRGBColor(0x161B22);
    return [UIColor colorWithRed:0.133 green:0.145 blue:0.200 alpha:1.0]; // #222533
}

static UIColor *DKSideBarButtonDarkColor(void) {
    if (DKDarkUsesInsPalette()) return DKInsRGBColor(0x21262E);
    return [UIColor colorWithRed:0.165 green:0.180 blue:0.247 alpha:1.0]; // #2A2E3F
}

static UIColor *DKMallCanvasDarkColor(void) {
    if (DKDarkUsesInsPalette()) return DKInsPageBackground(YES);
    return [UIColor colorWithRed:0.071 green:0.078 blue:0.118 alpha:1.0]; // #12141E
}

static UIColor *DKMallCardDarkColor(void) {
    if (DKDarkUsesInsPalette()) return DKInsRGBColor(0x161B22);
    return [UIColor colorWithRed:0.110 green:0.122 blue:0.173 alpha:1.0]; // #1C1F2C
}

static UIColor *DKMallSearchCapsuleDarkColor(void) {
    if (DKDarkUsesInsPalette()) return DKInsRGBColor(0x1D222A);
    return [UIColor colorWithRed:0.133 green:0.145 blue:0.204 alpha:1.0]; // #222534
}

static UIColor *DKMallWarmPromoCardDarkColor(void) {
    return [UIColor colorWithRed:0.157 green:0.118 blue:0.165 alpha:1.0]; // #281E2A
}

static UIColor *DKProfileSubpageCanvasDarkColor(void) {
    if (DKDarkUsesInsPalette()) return DKInsPageBackground(YES);
    return [UIColor colorWithRed:0.067 green:0.071 blue:0.090 alpha:1.0]; // #111217（对齐个人主页暗色底板）
}

static UIColor *DKSearchLynxCanvasDarkColor(void) {
    if (DKDarkUsesInsPalette()) return DKInsPageBackground(YES);
    return [UIColor colorWithWhite:31.0 / 255.0 alpha:1.0]; // #1F1F1F（对齐搜索结果页暗色底板）
}

static UIColor *DKSearchLynxCardDarkColor(void) {
    if (DKDarkUsesInsPalette()) return DKInsRGBColor(0x1C1C1E);
    return [UIColor colorWithWhite:40.0 / 255.0 alpha:1.0]; // #28282A（搜索卡片内部嵌套浅灰胶囊/输入框）
}

static UIColor *DKProfileSubpageCardDarkColor(void) {
    if (DKDarkUsesInsPalette()) return DKInsRGBColor(0x161B22);
    return [UIColor colorWithRed:0.125 green:0.133 blue:0.169 alpha:1.0]; // #20222B（足迹/商品收藏深色悬浮卡片）
}

static UIColor *DKSettingsCanvasDarkColor(void) {
    if (DKDarkUsesInsPalette()) return DKInsPageBackground(YES);
    return [UIColor colorWithRed:0.055 green:0.059 blue:0.078 alpha:1.0]; // #0E0F14（设置页分组底板）
}

static UIColor *DKSettingsCardDarkColor(void) {
    if (DKDarkUsesInsPalette()) return DKInsRGBColor(0x161B22);
    return [UIColor colorWithRed:0.110 green:0.118 blue:0.149 alpha:1.0]; // #1C1E26（设置页分组卡片与底部搜索框）
}

static BOOL DKDarkExtractRGBA(UIColor *color, UITraitCollection *traits,
                              CGFloat *r, CGFloat *g, CGFloat *b, CGFloat *a) {
    if (!color) return NO;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat rr = 0, gg = 0, bb = 0, aa = 0;
    if ([resolved getRed:&rr green:&gg blue:&bb alpha:&aa]) {
        if (r) *r = rr;
        if (g) *g = gg;
        if (b) *b = bb;
        if (a) *a = aa;
        return YES;
    }
    CGFloat white = 0;
    if ([resolved getWhite:&white alpha:&aa]) {
        if (r) *r = white;
        if (g) *g = white;
        if (b) *b = white;
        if (a) *a = aa;
        return YES;
    }
    CGColorRef cg = resolved.CGColor;
    if (!cg) return NO;
    size_t n = CGColorGetNumberOfComponents(cg);
    const CGFloat *comps = CGColorGetComponents(cg);
    if (!comps || n < 2) return NO;
    if (n == 2) {
        if (r) *r = comps[0];
        if (g) *g = comps[0];
        if (b) *b = comps[0];
        if (a) *a = comps[1];
        return YES;
    }
    if (r) *r = comps[0];
    if (g) *g = comps[1];
    if (b) *b = comps[2];
    if (a) *a = (n >= 4) ? comps[3] : CGColorGetAlpha(cg);
    return YES;
}

static inline CGFloat DKDarkLuminance(CGFloat r, CGFloat g, CGFloat b) {
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

static inline CGFloat DKDarkChroma(CGFloat r, CGFloat g, CGFloat b) {
    CGFloat mx = MAX(r, MAX(g, b));
    CGFloat mn = MIN(r, MIN(g, b));
    return mx - mn;
}

static BOOL DKDarkEffectiveForView(UIView *refView) {
    return DKPluginInterfaceStyle(refView) == UIUserInterfaceStyleDark;
}

static id DKDarkSafeObjGetter(id target, NSString *selName) {
    if (!target || !selName.length) return nil;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return nil;
    NSMethodSignature *sig = [target methodSignatureForSelector:sel];
    if (!sig || sig.numberOfArguments != 2 || sig.methodReturnType[0] != '@') return nil;
    return ((id (*)(id, SEL))objc_msgSend)(target, sel);
}

#pragma mark - Scope Resolution & Exclusions

static BOOL DKDarkIsSideBarController(UIViewController *vc) {
    if (!vc) return NO;
    NSString *cls = NSStringFromClass(vc.class);
    return [cls isEqualToString:@"AWELeftSideBarViewController"]
        || [cls containsString:@"LeftSideBarViewController"];
}

static BOOL DKDarkIsMallController(UIViewController *vc) {
    if (!vc) return NO;
    Class mallBase = NSClassFromString(@"AWEECMallBaseViewController");
    if (mallBase && [vc isKindOfClass:mallBase]) return YES;
    NSString *cls = NSStringFromClass(vc.class);
    return [cls isEqualToString:@"IESECMallCoreViewController"]
        || [cls isEqualToString:@"AWEECNewMallViewController"]
        || [cls isEqualToString:@"AWEECNewBottomMallViewController"];
}

static BOOL DKDarkIsProfileSubpageController(UIViewController *vc) {
    if (!vc) return NO;
    NSString *cls = NSStringFromClass(vc.class);
    if (!cls) return NO;
    // 排除作品流、播放器与设置页（设置页由 DKDarkSurfaceScopeSettings 接管）
    if ([cls containsString:@"AwemeViewController"]
        || [cls containsString:@"PostWork"]
        || [cls containsString:@"PlayerViewController"]
        || [cls containsString:@"PlayVideoViewController"]
        || [cls containsString:@"Setting"]) {
        return NO;
    }
    // 个人主页「足迹/本地生活」（AWEProfileLynxViewController）、「收藏」（AWEFavorite*）与「主页访客」（*Visitor*）
    if ([cls isEqualToString:@"AWEProfileLynxViewController"]
        || [cls containsString:@"ProfileLynxViewController"]
        || [cls isEqualToString:@"AWEFavoriteV2ViewController_New"]
        || [cls hasPrefix:@"AWEFavorite"]
        || (([cls hasPrefix:@"AWE"] || [cls hasPrefix:@"BD"] || [cls hasPrefix:@"IES"])
            && ([cls containsString:@"Visitor"] || [cls containsString:@"ProfileGuest"]))) {
        return YES;
    }
    NSString *title = vc.navigationItem.title ?: vc.title;
    if (title.length > 0 && ([title isEqualToString:@"主页访客"]
                             || [title isEqualToString:@"最近访客"]
                             || [title isEqualToString:@"访客"])) {
        return YES;
    }
    return NO;
}

static BOOL DKDarkIsSettingsController(UIViewController *vc) {
    if (!vc) return NO;
    Class settingBase = NSClassFromString(@"AWESettingBaseViewController");
    if (settingBase && [vc isKindOfClass:settingBase]) return YES;
    NSString *cls = NSStringFromClass(vc.class);
    if (!cls) return NO;
    if (([cls hasPrefix:@"AWE"] || [cls hasPrefix:@"BD"] || [cls hasPrefix:@"IES"])
        && [cls containsString:@"Setting"]
        && [cls hasSuffix:@"ViewController"]) {
        if ([cls containsString:@"Publish"]
            || [cls containsString:@"Record"]
            || [cls containsString:@"Camera"]
            || [cls containsString:@"Live"]
            || [cls containsString:@"Studio"]
            || [cls containsString:@"Editor"]
            || [cls containsString:@"Beauty"]
            || [cls containsString:@"Filter"]
            || [cls containsString:@"Danmaku"]) {
            return NO;
        }
        return YES;
    }
    return NO;
}

static BOOL DKDarkIsInsideSearchLynxView(UIView *view) {
    if (!view) return NO;
    BOOL foundLynx = NO;
    UIView *cur = view;
    for (int i = 0; i < 16 && cur; i++, cur = cur.superview) {
        UIResponder *nr = cur.nextResponder;
        if ([nr isKindOfClass:UIViewController.class]) {
            NSString *vcCls = NSStringFromClass(nr.class);
            if ([vcCls containsString:@"PlayerViewController"] || [vcCls containsString:@"PlayVideoViewController"]) {
                return NO;
            }
        }
        NSString *c = NSStringFromClass(cur.class);
        if ([c containsString:@"VideoPlayer"] || [c containsString:@"TTVideoEngine"]) {
            return NO;
        }
        if ([c containsString:@"LynxView"]
            || [c containsString:@"LynxText"]
            || [c containsString:@"BDXLynx"]
            || [c containsString:@"SearchDynamicContainerView"]
            || [c containsString:@"AnnieXContainerCardView"]) {
            foundLynx = YES;
        }
    }
    return foundLynx;
}

static DKDarkSurfaceScope DKDarkScopeForView(UIView *view, UIViewController **ownerOut, BOOL *searchCell = NULL) {
    if (!view) return DKDarkSurfaceScopeNone;
    for (UIResponder *resp = view; resp; resp = resp.nextResponder) {
        if (![resp isKindOfClass:UIViewController.class]) continue;
        UIViewController *vc = (UIViewController *)resp;
        NSString *cls = NSStringFromClass(vc.class);
        if ([cls hasPrefix:@"AWESearch"] || [cls hasPrefix:@"AWEGeneralSearch"]) {
            // 挂载时直接交给搜索页处理。其余布局仍按 Lynx 归属与播放器边界判定。
            if (searchCell) {
                *searchCell = YES;
                return DKDarkSurfaceScopeNone;
            }
            if (DKDarkIsInsideSearchLynxView(view)) {
                if (ownerOut) *ownerOut = vc;
                return DKDarkSurfaceScopeSearchLynx;
            }
            return DKDarkSurfaceScopeNone;
        }
        if ([cls isEqualToString:@"AWEAwemeDetailTableViewController"]
            || [cls isEqualToString:@"AWEFeedTableViewController"]
            || [cls containsString:@"AWESearch"]
            || [cls containsString:@"AWEPostWorkViewController"]
            || [cls containsString:@"AWEUserWork"]
            || [cls containsString:@"AWEProfileHeader"]
            || [cls containsString:@"PlayerViewController"]
            || [cls containsString:@"PlayVideoViewController"]
            || [cls containsString:@"FavoriteAweme"]) {
            return DKDarkSurfaceScopeNone;
        }
        if (DKMessageSecondaryController(vc)) {
            if (ownerOut) *ownerOut = vc;
            return DKDarkSurfaceScopeMessage;
        }
        if (DKDarkIsSideBarController(vc)) {
            if (ownerOut) *ownerOut = vc;
            return DKDarkSurfaceScopeSideBar;
        }
        if (DKDarkIsMallController(vc)) {
            if (ownerOut) *ownerOut = vc;
            return DKDarkSurfaceScopeMall;
        }
        if (DKDarkIsProfileSubpageController(vc)) {
            if (ownerOut) *ownerOut = vc;
            return DKDarkSurfaceScopeProfileSubpage;
        }
        if (DKDarkIsSettingsController(vc)) {
            if (ownerOut) *ownerOut = vc;
            return DKDarkSurfaceScopeSettings;
        }
        // 子组件控制器（例如侧栏通知模块、商城瀑布流、收藏子容器 AWEProfileBaseContainerViewController）继续向上查父控制器
    }
    return DKDarkSurfaceScopeNone;
}

static BOOL DKDarkShouldSkipViewSubtree(UIView *view) {
    if (!view) return YES;
    NSString *cls = NSStringFromClass(view.class);
    // 严格跳过插件自建的转场底栏快照副本、液态玻璃层、调试悬浮球与顶/底栏原生容器
    if ([cls hasPrefix:@"DK"]) return YES;
    if ([view isKindOfClass:UITabBar.class]) return YES;
    if ([cls containsString:@"AWENormalModeTabBar"]
        || [cls containsString:@"AWEFakeTabBar"]
        || [cls containsString:@"AWEHPTopBar"]) {
        return YES;
    }
    return NO;
}

static void DKDarkTrackView(UIView *v) {
    if (!v) return;
    if (!gDKDarkTrackedViews) gDKDarkTrackedViews = [NSHashTable weakObjectsHashTable];
    [gDKDarkTrackedViews addObject:v];
}

static void DKDarkTrackLayer(CALayer *l) {
    if (!l) return;
    if (!gDKDarkTrackedLayers) gDKDarkTrackedLayers = [NSHashTable weakObjectsHashTable];
    [gDKDarkTrackedLayers addObject:l];
}

#pragma mark - Tracked Setters & Lossless Light Restoration

static void DKDarkSetViewBg(UIView *view, UIColor *target) {
    if (!view || !target) return;
    UIColor *applied = objc_getAssociatedObject(view, &kDKDarkAppliedViewBgKey);
    if (applied && [view.backgroundColor isEqual:target]) return;
    if (!objc_getAssociatedObject(view, &kDKDarkOrigViewBgKey)) {
        objc_setAssociatedObject(view, &kDKDarkOrigViewBgKey,
                                 view.backgroundColor ?: NSNull.null,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(view, &kDKDarkAppliedViewBgKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKDarkTrackView(view);
    view.backgroundColor = target;
}

static void DKDarkSetViewAlpha(UIView *view, CGFloat targetAlpha) {
    if (!view) return;
    NSNumber *applied = objc_getAssociatedObject(view, &kDKDarkAppliedViewAlphaKey);
    if (applied && fabs(view.alpha - targetAlpha) < 0.005) return;
    if (!objc_getAssociatedObject(view, &kDKDarkOrigViewAlphaKey)) {
        objc_setAssociatedObject(view, &kDKDarkOrigViewAlphaKey, @(view.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(view, &kDKDarkAppliedViewAlphaKey, @(targetAlpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKDarkTrackView(view);
    view.alpha = targetAlpha;
}

static void DKDarkSetLayerBg(CALayer *layer, UIColor *target) {
    if (!layer || !target) return;
    UIColor *applied = objc_getAssociatedObject(layer, &kDKDarkAppliedLayerBgKey);
    if (applied && layer.backgroundColor && CGColorEqualToColor(layer.backgroundColor, target.CGColor)) return;
    if (!objc_getAssociatedObject(layer, &kDKDarkOrigLayerBgKey)) {
        id orig = layer.backgroundColor ? [UIColor colorWithCGColor:layer.backgroundColor] : NSNull.null;
        objc_setAssociatedObject(layer, &kDKDarkOrigLayerBgKey, orig, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(layer, &kDKDarkAppliedLayerBgKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKDarkTrackLayer(layer);
    layer.backgroundColor = target.CGColor;
}

static void DKDarkSetLayerBorder(CALayer *layer, UIColor *borderColor, CGFloat borderWidth) {
    if (!layer || !borderColor) return;
    if (!objc_getAssociatedObject(layer, &kDKDarkAppliedLayerBorderKey)) {
        id origCol = layer.borderColor ? [UIColor colorWithCGColor:layer.borderColor] : NSNull.null;
        objc_setAssociatedObject(layer, &kDKDarkOrigLayerBorderColKey, origCol, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(layer, &kDKDarkOrigLayerBorderWidthKey, @(layer.borderWidth), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(layer, &kDKDarkAppliedLayerBorderKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKDarkTrackLayer(layer);
    layer.borderWidth = borderWidth;
    layer.borderColor = borderColor.CGColor;
}

static void DKDarkSetLynxThemeIfPossible(UIView *lynxView, BOOL dark) {
    if (!lynxView) return;
    SEL updateSel = NSSelectorFromString(@"updateGlobalPropsWithDictionary:");
    if (![lynxView respondsToSelector:updateSel]) return;
    NSNumber *prev = objc_getAssociatedObject(lynxView, &kDKDarkLynxSyncedKey);
    if (prev && prev.boolValue == dark) return;
    objc_setAssociatedObject(lynxView, &kDKDarkLynxSyncedKey, @(dark), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKDarkTrackView(lynxView);

    NSString *themeStr = dark ? @"dark" : @"light";
    NSNumber *darkNum = dark ? @1 : @0;
    NSMutableDictionary *merged = [NSMutableDictionary dictionary];
    id existing = DKDarkSafeObjGetter(lynxView, @"globalProps");
    if ([existing isKindOfClass:NSDictionary.class]) {
        [merged addEntriesFromDictionary:(NSDictionary *)existing];
    }
    merged[@"appTheme"] = themeStr;
    merged[@"theme"] = themeStr;
    merged[@"ui_theme"] = themeStr;
    merged[@"uiTheme"] = themeStr;
    merged[@"awe_theme"] = themeStr;
    merged[@"isDarkMode"] = darkNum;
    merged[@"enable_dark_mode"] = darkNum;
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(lynxView, updateSel, merged);
    } @catch (__unused NSException *e) {
    }
}

static void DKDarkRestoreAllTrackedArtifacts(void) {
    if (gDKDarkMutating) return;
    gDKDarkMutating = YES;

    for (UIView *v in gDKDarkTrackedViews.allObjects) {
        if (!v) continue;
        id origBg = objc_getAssociatedObject(v, &kDKDarkOrigViewBgKey);
        if (origBg) {
            v.backgroundColor = (origBg == NSNull.null) ? nil : (UIColor *)origBg;
            objc_setAssociatedObject(v, &kDKDarkOrigViewBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(v, &kDKDarkAppliedViewBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSNumber *origAlpha = objc_getAssociatedObject(v, &kDKDarkOrigViewAlphaKey);
        if (origAlpha) {
            v.alpha = origAlpha.doubleValue;
            objc_setAssociatedObject(v, &kDKDarkOrigViewAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(v, &kDKDarkAppliedViewAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSNumber *origStyle = objc_getAssociatedObject(v, &kDKDarkOrigOverrideStyleKey);
        if (origStyle) {
            v.overrideUserInterfaceStyle = (UIUserInterfaceStyle)origStyle.integerValue;
            objc_setAssociatedObject(v, &kDKDarkOrigOverrideStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origYYLayout = objc_getAssociatedObject(v, &kDKDarkOrigYYLayoutKey);
        if (origYYLayout) {
            SEL setLayoutSel = NSSelectorFromString(@"setTextLayout:");
            if ([v respondsToSelector:setLayoutSel]) {
                ((void (*)(id, SEL, id))objc_msgSend)(v, setLayoutSel, origYYLayout);
            }
            objc_setAssociatedObject(v, &kDKDarkOrigYYLayoutKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(v, &kDKDarkAppliedYYLayoutKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origAttr = objc_getAssociatedObject(v, &kDKDarkOrigAttrTextKey);
        if ([origAttr isKindOfClass:NSAttributedString.class]) {
            SEL setAttrSel = NSSelectorFromString(@"setAttributedText:");
            if ([v respondsToSelector:setAttrSel]) {
                ((void (*)(id, SEL, id))objc_msgSend)(v, setAttrSel, origAttr);
            }
            objc_setAssociatedObject(v, &kDKDarkOrigAttrTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(v, &kDKDarkAppliedAttrTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origTC = objc_getAssociatedObject(v, &kDKDarkOrigTextColorKey);
        if (origTC) {
            SEL setColSel = NSSelectorFromString(@"setTextColor:");
            if ([v respondsToSelector:setColSel]) {
                ((void (*)(id, SEL, id))objc_msgSend)(v, setColSel, (origTC == NSNull.null) ? nil : origTC);
            }
            objc_setAssociatedObject(v, &kDKDarkOrigTextColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(v, &kDKDarkAppliedTextColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if ([v isKindOfClass:UIButton.class]) {
            UIButton *btn = (UIButton *)v;
            id origBtnAttr = objc_getAssociatedObject(btn, &kDKDarkOrigBtnAttrTitleKey);
            if ([origBtnAttr isKindOfClass:NSAttributedString.class]) {
                [btn setAttributedTitle:origBtnAttr forState:UIControlStateNormal];
            }
            id origBtnCol = objc_getAssociatedObject(btn, &kDKDarkOrigBtnTitleColKey);
            if ([origBtnCol isKindOfClass:UIColor.class]) {
                [btn setTitleColor:origBtnCol forState:UIControlStateNormal];
            }
            objc_setAssociatedObject(btn, &kDKDarkOrigBtnAttrTitleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(btn, &kDKDarkAppliedBtnAttrTitleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(btn, &kDKDarkOrigBtnTitleColKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(btn, &kDKDarkAppliedBtnTitleColKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if ([v isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)v;
            id origImg = objc_getAssociatedObject(iv, &kDKDarkOrigImageKey);
            if ([origImg isKindOfClass:UIImage.class]) {
                iv.image = (UIImage *)origImg;
            }
            id origTint = objc_getAssociatedObject(iv, &kDKDarkOrigTintKey);
            if (origTint) {
                iv.tintColor = (origTint == NSNull.null) ? nil : (UIColor *)origTint;
            }
            objc_setAssociatedObject(iv, &kDKDarkOrigImageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(iv, &kDKDarkAppliedImageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(iv, &kDKDarkOrigTintKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (objc_getAssociatedObject(v, &kDKDarkLynxSyncedKey)) {
            if (DKDarkScopeForView(v, NULL) != DKDarkSurfaceScopeSearchLynx) {
                DKDarkSetLynxThemeIfPossible(v, NO);
            }
            objc_setAssociatedObject(v, &kDKDarkLynxSyncedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origSep = objc_getAssociatedObject(v, &kDKDarkOrigSeparatorColKey);
        if (origSep && [v isKindOfClass:UITableView.class]) {
            ((UITableView *)v).separatorColor = (origSep == NSNull.null) ? nil : (UIColor *)origSep;
            objc_setAssociatedObject(v, &kDKDarkOrigSeparatorColKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origPh = objc_getAssociatedObject(v, &kDKDarkOrigPlaceholderAttrKey);
        if (origPh && [v isKindOfClass:UITextField.class]) {
            ((UITextField *)v).attributedPlaceholder = (origPh == NSNull.null) ? nil : (NSAttributedString *)origPh;
            objc_setAssociatedObject(v, &kDKDarkOrigPlaceholderAttrKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(v, &kDKDarkAppliedPlaceholderAttrKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    [gDKDarkTrackedViews removeAllObjects];

    for (CALayer *layer in gDKDarkTrackedLayers.allObjects) {
        if (!layer) continue;
        id origLBg = objc_getAssociatedObject(layer, &kDKDarkOrigLayerBgKey);
        if (origLBg) {
            layer.backgroundColor = (origLBg == NSNull.null) ? NULL : ((UIColor *)origLBg).CGColor;
            objc_setAssociatedObject(layer, &kDKDarkOrigLayerBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(layer, &kDKDarkAppliedLayerBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (objc_getAssociatedObject(layer, &kDKDarkAppliedLayerBorderKey)) {
            id origBCol = objc_getAssociatedObject(layer, &kDKDarkOrigLayerBorderColKey);
            NSNumber *origBW = objc_getAssociatedObject(layer, &kDKDarkOrigLayerBorderWidthKey);
            layer.borderColor = (!origBCol || origBCol == NSNull.null) ? NULL : ((UIColor *)origBCol).CGColor;
            if (origBW) layer.borderWidth = origBW.doubleValue;
            objc_setAssociatedObject(layer, &kDKDarkOrigLayerBorderColKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(layer, &kDKDarkOrigLayerBorderWidthKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(layer, &kDKDarkAppliedLayerBorderKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (objc_getAssociatedObject(layer, &kDKDarkAppliedCapsuleShapeKey)) {
            NSNumber *origCR = objc_getAssociatedObject(layer, &kDKDarkOrigLayerCornerRadiusKey);
            CALayerCornerCurve origCurve = objc_getAssociatedObject(layer, &kDKDarkOrigLayerCornerCurveKey);
            if (origCR) layer.cornerRadius = origCR.doubleValue;
            if (origCurve) layer.cornerCurve = origCurve;
            objc_setAssociatedObject(layer, &kDKDarkOrigLayerCornerRadiusKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(layer, &kDKDarkOrigLayerCornerCurveKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(layer, &kDKDarkAppliedCapsuleShapeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origContents = objc_getAssociatedObject(layer, &kDKDarkOrigLayerContentsKey);
        if (origContents) {
            gDKDarkWritingLayerContents = YES;
            layer.contents = (origContents == NSNull.null) ? nil : origContents;
            gDKDarkWritingLayerContents = NO;
            objc_setAssociatedObject(layer, &kDKDarkOrigLayerContentsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(layer, &kDKDarkAppliedLayerContentsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origGrad = objc_getAssociatedObject(layer, &kDKDarkOrigGradColorsKey);
        if ([origGrad isKindOfClass:NSArray.class] && [layer isKindOfClass:CAGradientLayer.class]) {
            ((CAGradientLayer *)layer).colors = (NSArray *)origGrad;
            objc_setAssociatedObject(layer, &kDKDarkOrigGradColorsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(layer, &kDKDarkAppliedGradColorsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origShape = objc_getAssociatedObject(layer, &kDKDarkOrigShapeFillKey);
        if ([origShape isKindOfClass:UIColor.class] && [layer isKindOfClass:CAShapeLayer.class]) {
            ((CAShapeLayer *)layer).fillColor = ((UIColor *)origShape).CGColor;
            objc_setAssociatedObject(layer, &kDKDarkOrigShapeFillKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(layer, &kDKDarkAppliedShapeFillKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    [gDKDarkTrackedLayers removeAllObjects];
    gDKDarkMutating = NO;
}

#pragma mark - Text, Rich Text & Bitmap Glyph Dark Remapping

static UIColor *DKDarkRemapInkColor(UIColor *src, UITraitCollection *traits) {
    if (!src) return nil;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!DKDarkExtractRGBA(src, traits, &r, &g, &b, &a) || a < 0.04) return nil;
    CGFloat lum = DKDarkLuminance(r, g, b);
    CGFloat chroma = DKDarkChroma(r, g, b);
    // 保留所有高饱和度彩色文字（价格 ¥959、6.2万充值金、热标、红点提示等）及原本已亮的文字
    if (chroma > 0.18 || lum >= 0.66) return nil;
    if (lum < 0.28) {
        return [UIColor colorWithWhite:0.95 alpha:MAX(a, 0.92)];
    }
    return [UIColor colorWithWhite:0.66 alpha:MAX(a, 0.86)];
}

static NSAttributedString *DKDarkRemapAttributedString(NSAttributedString *attr, UITraitCollection *traits, BOOL *didChangeOut) {
    if (![attr isKindOfClass:NSAttributedString.class] || attr.length == 0) return nil;
    __block NSMutableAttributedString *mut = nil;
    NSRange full = NSMakeRange(0, attr.length);
    for (NSString *attrName in @[ NSForegroundColorAttributeName, @"CTForegroundColor" ]) {
        [attr enumerateAttribute:attrName inRange:full options:0 usingBlock:^(id val, NSRange range, __unused BOOL *stop) {
            UIColor *col = nil;
            BOOL isCG = NO;
            if ([val isKindOfClass:UIColor.class]) {
                col = (UIColor *)val;
            } else if (val && CFGetTypeID((__bridge CFTypeRef)val) == CGColorGetTypeID()) {
                col = [UIColor colorWithCGColor:(__bridge CGColorRef)val];
                isCG = YES;
            }
            if (!col) return;
            UIColor *mapped = DKDarkRemapInkColor(col, traits);
            if (mapped) {
                if (!mut) mut = [attr mutableCopy];
                [mut addAttribute:attrName value:(isCG ? (id)mapped.CGColor : (id)mapped) range:range];
            }
        }];
    }
    if (!mut) {
        // 若富文本整段未显式携带 foregroundColor 属性，则默认按主白墨色补齐，防止 YYLabel / UILabel 退回纯黑默认色
        __block BOOL hasAnyFg = NO;
        [attr enumerateAttribute:NSForegroundColorAttributeName inRange:full options:0 usingBlock:^(id val, __unused NSRange range, BOOL *stop) {
            if (val) { hasAnyFg = YES; *stop = YES; }
        }];
        if (!hasAnyFg) {
            mut = [attr mutableCopy];
            [mut addAttribute:NSForegroundColorAttributeName value:[UIColor colorWithWhite:0.94 alpha:0.95] range:full];
        }
    }
    if (didChangeOut) *didChangeOut = (mut != nil);
    return mut;
}

static void DKDarkApplyToTextViewOrLabel(UIView *view) {
    UITraitCollection *traits = view.traitCollection;
    // 1. YYLabel / SLIYYLabel（商城 SliceX 顶部分类栏「推荐 / 直播精选 / 新品...」采用 YYTextLayout 绘制）
    SEL getLayoutSel = NSSelectorFromString(@"textLayout");
    SEL setLayoutSel = NSSelectorFromString(@"setTextLayout:");
    if ([view respondsToSelector:getLayoutSel] && [view respondsToSelector:setLayoutSel]) {
        id curLayout = ((id (*)(id, SEL))objc_msgSend)(view, getLayoutSel);
        id appliedLayout = objc_getAssociatedObject(view, &kDKDarkAppliedYYLayoutKey);
        if (curLayout && curLayout != appliedLayout) {
            NSAttributedString *layoutText = DKDarkSafeObjGetter(curLayout, @"text");
            id container = DKDarkSafeObjGetter(curLayout, @"container");
            Class layoutCls = NSClassFromString(@"YYTextLayout");
            SEL buildSel = NSSelectorFromString(@"layoutWithContainer:text:");
            BOOL changed = NO;
            NSAttributedString *mappedText = DKDarkRemapAttributedString(layoutText, traits, &changed);
            if (changed && mappedText && container && layoutCls && [layoutCls respondsToSelector:buildSel]) {
                id newLayout = ((id (*)(id, SEL, id, id))objc_msgSend)(layoutCls, buildSel, container, mappedText);
                if (newLayout) {
                    if (!objc_getAssociatedObject(view, &kDKDarkOrigYYLayoutKey)) {
                        objc_setAssociatedObject(view, &kDKDarkOrigYYLayoutKey, curLayout, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    objc_setAssociatedObject(view, &kDKDarkAppliedYYLayoutKey, newLayout, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    DKDarkTrackView(view);
                    ((void (*)(id, SEL, id))objc_msgSend)(view, setLayoutSel, newLayout);
                }
            }
        }
    }

    // 2. textColor（先于 attributedText 处理，避免将纯文本 UILabel 转为 attributedText 模式）
    SEL getColSel = @selector(textColor);
    SEL setColSel = @selector(setTextColor:);
    if ([view respondsToSelector:getColSel] && [view respondsToSelector:setColSel]) {
        UIColor *curCol = ((id (*)(id, SEL))objc_msgSend)(view, getColSel);
        UIColor *appliedCol = objc_getAssociatedObject(view, &kDKDarkAppliedTextColorKey);
        if (curCol && (!appliedCol || ![curCol isEqual:appliedCol])) {
            UIColor *mapped = DKDarkRemapInkColor(curCol, traits);
            if (mapped) {
                if (!objc_getAssociatedObject(view, &kDKDarkOrigTextColorKey)) {
                    objc_setAssociatedObject(view, &kDKDarkOrigTextColorKey, curCol, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                objc_setAssociatedObject(view, &kDKDarkAppliedTextColorKey, mapped, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(view, &kDKDarkAppliedAttrTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKDarkTrackView(view);
                ((void (*)(id, SEL, id))objc_msgSend)(view, setColSel, mapped);
            }
        }
    }

    // 3. attributedText（仅当存在显式深色富文本属性时重映射）
    SEL getAttrSel = @selector(attributedText);
    SEL setAttrSel = @selector(setAttributedText:);
    if ([view respondsToSelector:getAttrSel] && [view respondsToSelector:setAttrSel]) {
        NSAttributedString *curAttr = ((id (*)(id, SEL))objc_msgSend)(view, getAttrSel);
        NSAttributedString *appliedAttr = objc_getAssociatedObject(view, &kDKDarkAppliedAttrTextKey);
        if ([curAttr isKindOfClass:NSAttributedString.class] && curAttr.length > 0
            && (!appliedAttr || ![curAttr isEqualToAttributedString:appliedAttr])) {
            BOOL changed = NO;
            NSAttributedString *mapped = DKDarkRemapAttributedString(curAttr, traits, &changed);
            if (changed && mapped) {
                if (!objc_getAssociatedObject(view, &kDKDarkOrigAttrTextKey)) {
                    objc_setAssociatedObject(view, &kDKDarkOrigAttrTextKey, [curAttr copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                objc_setAssociatedObject(view, &kDKDarkAppliedAttrTextKey, [mapped copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKDarkTrackView(view);
                ((void (*)(id, SEL, id))objc_msgSend)(view, setAttrSel, mapped);
            }
        }
    }
}

static void DKDarkApplyToButton(UIButton *btn, DKDarkSurfaceScope scope) {
    if (!btn) return;
    UITraitCollection *traits = btn.traitCollection;
    NSAttributedString *curAttr = [btn attributedTitleForState:UIControlStateNormal];
    NSAttributedString *appliedAttr = objc_getAssociatedObject(btn, &kDKDarkAppliedBtnAttrTitleKey);
    if (curAttr.length > 0 && (!appliedAttr || ![curAttr isEqualToAttributedString:appliedAttr])) {
        BOOL changed = NO;
        NSAttributedString *mapped = DKDarkRemapAttributedString(curAttr, traits, &changed);
        if (changed && mapped) {
            if (!objc_getAssociatedObject(btn, &kDKDarkOrigBtnAttrTitleKey)) {
                objc_setAssociatedObject(btn, &kDKDarkOrigBtnAttrTitleKey, [curAttr copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            objc_setAssociatedObject(btn, &kDKDarkAppliedBtnAttrTitleKey, [mapped copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKDarkTrackView(btn);
            [btn setAttributedTitle:mapped forState:UIControlStateNormal];
        }
    }
    UIColor *curCol = [btn titleColorForState:UIControlStateNormal];
    UIColor *appliedCol = objc_getAssociatedObject(btn, &kDKDarkAppliedBtnTitleColKey);
    if (curCol && (!appliedCol || ![curCol isEqual:appliedCol])) {
        UIColor *mapped = DKDarkRemapInkColor(curCol, traits);
        if (mapped) {
            if (!objc_getAssociatedObject(btn, &kDKDarkOrigBtnTitleColKey)) {
                objc_setAssociatedObject(btn, &kDKDarkOrigBtnTitleColKey, curCol, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            objc_setAssociatedObject(btn, &kDKDarkAppliedBtnTitleColKey, mapped, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKDarkTrackView(btn);
            [btn setTitleColor:mapped forState:UIControlStateNormal];
        }
    }
    if (btn.titleLabel) {
        DKDarkApplyToTextViewOrLabel(btn.titleLabel);
    }
    // 侧边抽屉底部「更多功能」按钮（DUXButton 295x36 cr=8）
    if (scope == DKDarkSurfaceScopeSideBar
        && CGRectGetWidth(btn.bounds) >= 180.0
        && CGRectGetHeight(btn.bounds) >= 28.0 && CGRectGetHeight(btn.bounds) <= 56.0
        && btn.layer.cornerRadius >= 4.0) {
        DKDarkSetViewBg(btn, DKSideBarButtonDarkColor());
        CGFloat scale = MAX(1.0, traits.displayScale);
        DKDarkSetLayerBorder(btn.layer, [UIColor colorWithWhite:1.0 alpha:0.12], 0.6 / scale);
    }
}

// LynxTextView（LynxLayer）异步字形位图色度感知反色：仅提亮黑/深灰字形，完整保留红字价格（¥959）、促销标签与火焰/表情色块
static CGImageRef DKDarkCreateRemappedGlyphCGImage(CGImageRef src) CF_RETURNS_RETAINED {
    if (!src) return NULL;
    size_t w = CGImageGetWidth(src);
    size_t h = CGImageGetHeight(src);
    if (w == 0 || h == 0 || w > 2400 || h > 900) return NULL;

    size_t bpr = w * 4;
    uint8_t *buf = (uint8_t *)calloc(h, bpr);
    if (!buf) return NULL;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGBitmapInfo info = (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big;
    CGContextRef ctx = CGBitmapContextCreate(buf, w, h, 8, bpr, cs, info);
    if (!ctx) {
        CGColorSpaceRelease(cs);
        free(buf);
        return NULL;
    }
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), src);

    size_t total = w * h;
    size_t darkNeutralCount = 0;
    size_t opaqueBgCount = 0;
    for (size_t i = 0; i < total; i += 2) {
        uint8_t a = buf[i * 4 + 3];
        if (a > 245) opaqueBgCount++;
        if (a < 20) continue;
        CGFloat invA = 1.0 / (CGFloat)a;
        CGFloat r = (CGFloat)buf[i * 4 + 0] * invA;
        CGFloat g = (CGFloat)buf[i * 4 + 1] * invA;
        CGFloat b = (CGFloat)buf[i * 4 + 2] * invA;
        if (DKDarkChroma(r, g, b) <= 0.17 && DKDarkLuminance(r, g, b) < 0.60) {
            darkNeutralCount++;
        }
    }
    // 排除满幅不透明照片位图（文字图层必含大量透明背景像素）
    if (darkNeutralCount == 0 || opaqueBgCount > (total / 2) * 0.82) {
        CGContextRelease(ctx);
        CGColorSpaceRelease(cs);
        free(buf);
        return NULL;
    }

    for (size_t i = 0; i < total; i++) {
        uint8_t a = buf[i * 4 + 3];
        if (a < 8) continue;
        CGFloat invA = 1.0 / (CGFloat)a;
        CGFloat r = MIN(1.0, (CGFloat)buf[i * 4 + 0] * invA);
        CGFloat g = MIN(1.0, (CGFloat)buf[i * 4 + 1] * invA);
        CGFloat b = MIN(1.0, (CGFloat)buf[i * 4 + 2] * invA);
        CGFloat chroma = DKDarkChroma(r, g, b);
        CGFloat lum = DKDarkLuminance(r, g, b);
        if (chroma <= 0.17 && lum < 0.62) {
            CGFloat targetLum = (lum < 0.34) ? (0.95 - lum * 0.25) : 0.68;
            uint8_t outC = (uint8_t)llround(MIN(255.0, MAX(0.0, targetLum * (CGFloat)a)));
            buf[i * 4 + 0] = outC;
            buf[i * 4 + 1] = outC;
            buf[i * 4 + 2] = outC;
        }
    }

    CGImageRef outImg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    free(buf);
    return outImg;
}

// 商城金刚区第一排双色线框图标（我的订单、充值中心、购物消息、券红包、评价中心）与搜索/购物车线框图标：
// 严格校验「四角全透明 + 透明像素占比 >= 42% + 细黑描边占比 2.5%..34%」，仅将无彩色黑描边提亮为亮白，
// 100% 保留图标内蓝/红点缀色块，且绝不误触第二排 3D 彩标或黑羽绒服/可乐等商品照片。
static UIImage *DKDarkRemapOutlineIconIfEligible(UIImage *img, BOOL allowDualToneMediumIcon) {
    if (!img) return nil;
    UIImage *cached = objc_getAssociatedObject(img, &kDKDarkCachedDualToneImageKey);
    if (cached) return ((id)cached == NSNull.null) ? nil : cached;

    CGImageRef cg = img.CGImage;
    if (!cg) return nil;
    size_t w = CGImageGetWidth(cg);
    size_t h = CGImageGetHeight(cg);
    if (w < 6 || h < 6 || w > 240 || h > 240) {
        objc_setAssociatedObject(img, &kDKDarkCachedDualToneImageKey, NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return nil;
    }

    size_t bpr = w * 4;
    uint8_t *buf = (uint8_t *)calloc(h, bpr);
    if (!buf) return nil;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGBitmapInfo info = (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big;
    CGContextRef ctx = CGBitmapContextCreate(buf, w, h, 8, bpr, cs, info);
    if (!ctx) {
        CGColorSpaceRelease(cs);
        free(buf);
        return nil;
    }
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), cg);

    // 四角必须透明（排除圆角方形徽标或实底贴图）
    size_t corners[4][2] = { {0, 0}, {w - 1, 0}, {0, h - 1}, {w - 1, h - 1} };
    BOOL cornersTransparent = YES;
    for (int c = 0; c < 4; c++) {
        uint8_t ca = buf[(corners[c][1] * w + corners[c][0]) * 4 + 3];
        if (ca > 24) {
            cornersTransparent = NO;
            break;
        }
    }

    size_t total = w * h;
    size_t transparentCount = 0;
    size_t darkStrokeCount = 0;
    size_t coloredCount = 0;
    CGFloat maxNeutralLum = allowDualToneMediumIcon ? 0.44 : 0.64;
    if (cornersTransparent) {
        for (size_t i = 0; i < total; i++) {
            uint8_t a = buf[i * 4 + 3];
            if (a < 24) {
                transparentCount++;
                continue;
            }
            CGFloat invA = 1.0 / (CGFloat)a;
            CGFloat r = MIN(1.0, (CGFloat)buf[i * 4 + 0] * invA);
            CGFloat g = MIN(1.0, (CGFloat)buf[i * 4 + 1] * invA);
            CGFloat b = MIN(1.0, (CGFloat)buf[i * 4 + 2] * invA);
            CGFloat ch = DKDarkChroma(r, g, b);
            CGFloat lum = DKDarkLuminance(r, g, b);
            if (ch > 0.18) {
                coloredCount++;
            } else if (lum < maxNeutralLum) {
                darkStrokeCount++;
            }
        }
    }

    CGFloat transRatio = (CGFloat)transparentCount / (CGFloat)total;
    CGFloat darkRatio = (CGFloat)darkStrokeCount / (CGFloat)total;
    CGFloat minTrans = allowDualToneMediumIcon ? 0.42 : 0.25;
    CGFloat maxDark = allowDualToneMediumIcon ? 0.34 : 0.62;
    BOOL rejectForColor = (!allowDualToneMediumIcon && coloredCount > 4);
    if (!cornersTransparent || rejectForColor || transRatio < minTrans || darkRatio < 0.015 || darkRatio > maxDark) {
        CGContextRelease(ctx);
        CGColorSpaceRelease(cs);
        free(buf);
        objc_setAssociatedObject(img, &kDKDarkCachedDualToneImageKey, NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return nil;
    }

    for (size_t i = 0; i < total; i++) {
        uint8_t a = buf[i * 4 + 3];
        if (a < 8) continue;
        CGFloat invA = 1.0 / (CGFloat)a;
        CGFloat r = MIN(1.0, (CGFloat)buf[i * 4 + 0] * invA);
        CGFloat g = MIN(1.0, (CGFloat)buf[i * 4 + 1] * invA);
        CGFloat b = MIN(1.0, (CGFloat)buf[i * 4 + 2] * invA);
        CGFloat chroma = DKDarkChroma(r, g, b);
        CGFloat lum = DKDarkLuminance(r, g, b);
        if (chroma <= 0.17 && lum < maxNeutralLum) {
            CGFloat targetLum = (lum < 0.38) ? (0.94 - lum * 0.20) : 0.68;
            uint8_t outC = (uint8_t)llround(MIN(255.0, MAX(0.0, targetLum * (CGFloat)a)));
            buf[i * 4 + 0] = outC;
            buf[i * 4 + 1] = outC;
            buf[i * 4 + 2] = outC;
        }
    }

    CGImageRef outCG = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    free(buf);
    if (!outCG) return nil;

    UIImage *mapped = [UIImage imageWithCGImage:outCG scale:img.scale orientation:img.imageOrientation];
    CGImageRelease(outCG);
    objc_setAssociatedObject(img, &kDKDarkCachedDualToneImageKey,
                             mapped ?: (UIImage *)NSNull.null,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return mapped;
}

#pragma mark - Subtree Dark Pass (SideBar & Mall)

static BOOL DKDarkIsInsideMallSearchCard(UIView *view) {
    for (UIView *cur = view; cur && ![cur isKindOfClass:UIWindow.class]; cur = cur.superview) {
        if ([NSStringFromClass(cur.class) containsString:@"IESECMallCoreSearchCardNode"]) {
            return YES;
        }
    }
    return NO;
}

static BOOL DKDarkIsInsideMallFoldHeaderQuickIcons(UIView *view) {
    BOOL inFoldHeader = NO;
    for (UIView *cur = view; cur && ![cur isKindOfClass:UIWindow.class]; cur = cur.superview) {
        NSString *cls = NSStringFromClass(cur.class);
        if ([cls containsString:@"IESECMitaFoldHeaderContainer"]) {
            CGRect inHeader = [view convertRect:view.bounds toView:cur];
            // 金刚区图标位于顶部折叠头部上方 245pt 内，下方「年终狂欢季」大促卡片商品缩略图位于 y >= 245pt，严格隔离不触碰商品图
            if (CGRectGetMaxY(inHeader) <= 245.0) {
                inFoldHeader = YES;
            }
            break;
        }
    }
    return inFoldHeader;
}

static BOOL DKDarkIsOpaqueLightNeutralGradientBitmap(CGImageRef cg) {
    if (!cg) return NO;
    size_t srcW = CGImageGetWidth(cg);
    size_t srcH = CGImageGetHeight(cg);
    if (srcW == 0 || srcH == 0) return NO;
    uint8_t px[8 * 8 * 4];
    memset(px, 0, sizeof(px));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (!cs) return NO;
    CGContextRef ctx = CGBitmapContextCreate(px, 8, 8, 8, 8 * 4, cs,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return NO;
    CGContextDrawImage(ctx, CGRectMake(0, 0, 8, 8), cg);
    CGContextRelease(ctx);
    for (int i = 0; i < 64; i++) {
        uint8_t a = px[i * 4 + 3];
        if (a < 215) return NO;
        CGFloat invA = 1.0 / (CGFloat)a;
        CGFloat r = (CGFloat)px[i * 4 + 0] * invA;
        CGFloat g = (CGFloat)px[i * 4 + 1] * invA;
        CGFloat b = (CGFloat)px[i * 4 + 2] * invA;
        if (DKDarkLuminance(r, g, b) < 0.76 || DKDarkChroma(r, g, b) > 0.14) {
            return NO;
        }
    }
    return YES;
}

// 41.6 热榜的 432×384 圆角底板包着横向视频列表，深色渐变绘制在底板自身，
// 与视频、封面和字幕分层。仅处理这一级，保留横滑内容和视频上的蒙层。
static void DKDarkSyncSearchVideoListBackdrop(UIView *video, CGFloat containerW) {
    UIView *card = video.superview;
    BOOL inList = NO;
    for (int i = 0; card && i < 8; i++, card = card.superview) {
        NSString *name = NSStringFromClass(card.class);
        if ([name isEqualToString:@"LynxListContainerView"]) inList = YES;
        if (!inList) continue;
        if (containerW <= 0 || CGRectGetWidth(card.bounds) < containerW * 0.9) return;
        if (card.layer.cornerRadius <= 0 || ![name isEqualToString:@"UILynxView"]) continue;
        CALayer *layer = card.layer;
        DKDarkSetViewBg(card, DKSearchLynxCanvasDarkColor());
        id contents = layer.contents;
        if (contents && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID()) {
            objc_setAssociatedObject(layer, &kDKDarkOrigLayerContentsKey, contents, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(layer, &kDKDarkAppliedLayerContentsKey, NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKDarkTrackLayer(layer);
            layer.contents = nil;
        }
        return;
    }
}

static void DKDarkThemeLayerBackdrops(UIView *ownerView, CALayer *layer, DKDarkSurfaceScope scope,
                                      CGFloat containerW, NSUInteger depth) {
    if (!layer || depth > 4) return;
    UITraitCollection *traits = ownerView.traitCollection;
    NSString *ownerCls = ownerView ? NSStringFromClass(ownerView.class) : @"";
    BOOL isLynxTextOwner = (gDKLynxTextViewCls && [ownerView isKindOfClass:gDKLynxTextViewCls])
        || [ownerCls containsString:@"LynxText"];

    if ([layer isKindOfClass:CAGradientLayer.class]) {
        CAGradientLayer *grad = (CAGradientLayer *)layer;
        NSArray *colors = grad.colors;
        NSArray *applied = objc_getAssociatedObject(grad, &kDKDarkAppliedGradColorsKey);
        if (colors.count > 0 && (!applied || ![colors isEqualToArray:applied])) {
            BOOL allLightOrSoftPastel = YES;
            BOOL anyWarmPastel = NO;
            for (id cgObj in colors) {
                if (!cgObj || CFGetTypeID((__bridge CFTypeRef)cgObj) != CGColorGetTypeID()) continue;
                UIColor *c = [UIColor colorWithCGColor:(__bridge CGColorRef)cgObj];
                CGFloat r = 0, g = 0, b = 0, a = 0;
                if (!DKDarkExtractRGBA(c, traits, &r, &g, &b, &a) || a < 0.15) continue;
                CGFloat lum = DKDarkLuminance(r, g, b);
                CGFloat ch = DKDarkChroma(r, g, b);
                if (lum < 0.75 || ch > 0.26) {
                    allLightOrSoftPastel = NO;
                    break;
                }
                if (ch >= 0.04) anyWarmPastel = YES;
            }
            if (allLightOrSoftPastel) {
                UIColor *c0 = nil;
                UIColor *c1 = nil;
                if (scope == DKDarkSurfaceScopeMall) {
                    c0 = anyWarmPastel ? DKMallWarmPromoCardDarkColor() : DKMallCardDarkColor();
                    c1 = anyWarmPastel ? DKMallCardDarkColor() : DKMallCanvasDarkColor();
                } else if (scope == DKDarkSurfaceScopeProfileSubpage) {
                    c0 = DKProfileSubpageCardDarkColor();
                    c1 = DKProfileSubpageCardDarkColor();
                } else if (scope == DKDarkSurfaceScopeSettings) {
                    c0 = DKSettingsCardDarkColor();
                    c1 = DKSettingsCanvasDarkColor();
                } else {
                    c0 = DKSideBarCanvasDarkColor();
                    c1 = DKSideBarCanvasDarkColor();
                }
                NSMutableArray *darkCols = [NSMutableArray arrayWithCapacity:colors.count];
                for (NSUInteger i = 0; i < colors.count; i++) {
                    [darkCols addObject:(id)((i == 0 ? c0 : c1).CGColor)];
                }
                if (!objc_getAssociatedObject(grad, &kDKDarkOrigGradColorsKey)) {
                    objc_setAssociatedObject(grad, &kDKDarkOrigGradColorsKey, [colors copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                objc_setAssociatedObject(grad, &kDKDarkAppliedGradColorsKey, [darkCols copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKDarkTrackLayer(grad);
                grad.colors = darkCols;
            }
        }
    } else if ([layer isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *shape = (CAShapeLayer *)layer;
        if (shape.fillColor) {
            UIColor *fc = [UIColor colorWithCGColor:shape.fillColor];
            UIColor *applied = objc_getAssociatedObject(shape, &kDKDarkAppliedShapeFillKey);
            if (!applied || ![fc isEqual:applied]) {
                CGFloat r = 0, g = 0, b = 0, a = 0;
                if (DKDarkExtractRGBA(fc, traits, &r, &g, &b, &a) && a >= 0.65
                    && DKDarkLuminance(r, g, b) > 0.78 && DKDarkChroma(r, g, b) <= 0.18) {
                    UIColor *target = (scope == DKDarkSurfaceScopeMall) ? DKMallCardDarkColor()
                        : ((scope == DKDarkSurfaceScopeProfileSubpage) ? DKProfileSubpageCardDarkColor()
                           : ((scope == DKDarkSurfaceScopeSettings) ? DKSettingsCardDarkColor()
                                                                    : DKSideBarCardDarkColor()));
                    if (!objc_getAssociatedObject(shape, &kDKDarkOrigShapeFillKey)) {
                        objc_setAssociatedObject(shape, &kDKDarkOrigShapeFillKey, fc, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    objc_setAssociatedObject(shape, &kDKDarkAppliedShapeFillKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    DKDarkTrackLayer(shape);
                    shape.fillColor = target.CGColor;
                }
            }
        }
    } else if ((layer != ownerView.layer || !ownerView.backgroundColor) && layer.backgroundColor) {
        // 兼容 Lynx UILynxView 直接将 CSS background-color:#fff 写入 view.layer.backgroundColor（此时 view.backgroundColor 为 nil）
        UIColor *lCol = [UIColor colorWithCGColor:layer.backgroundColor];
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (DKDarkExtractRGBA(lCol, traits, &r, &g, &b, &a)) {
            CGFloat lum = DKDarkLuminance(r, g, b);
            CGFloat ch = DKDarkChroma(r, g, b);
            BOOL isLightSurface = (a >= 0.68 && lum > 0.76 && ch <= 0.24);
            BOOL isNativeDarkIns = (DKDarkUsesInsPalette() && a >= 0.85 && lum < 0.22 && ch <= 0.12);
            if (isLightSurface || isNativeDarkIns) {
                BOOL isFullCanvas = (CGRectGetWidth(layer.bounds) >= containerW - 6.0 && layer.cornerRadius < 3.5 && ch < 0.14);
                UIColor *target = nil;
                if (scope == DKDarkSurfaceScopeSideBar) {
                    target = isFullCanvas ? DKSideBarCanvasDarkColor() : DKSideBarCardDarkColor();
                } else if (scope == DKDarkSurfaceScopeProfileSubpage) {
                    target = isFullCanvas ? DKProfileSubpageCanvasDarkColor() : DKProfileSubpageCardDarkColor();
                } else if (scope == DKDarkSurfaceScopeSettings) {
                    target = isFullCanvas ? DKSettingsCanvasDarkColor() : DKSettingsCardDarkColor();
                } else if (scope == DKDarkSurfaceScopeSearchLynx) {
                    BOOL isInnerPill = (layer.cornerRadius >= 4.0 && CGRectGetWidth(layer.bounds) < containerW - 24.0);
                    target = isInnerPill ? DKSearchLynxCardDarkColor() : DKSearchLynxCanvasDarkColor();
                } else {
                    target = (isLightSurface && ch >= 0.05) ? DKMallWarmPromoCardDarkColor()
                           : (isFullCanvas ? DKMallCanvasDarkColor() : DKMallCardDarkColor());
                }
                DKDarkSetLayerBg(layer, target);
            }
        }
    }

    if (isLynxTextOwner && layer.contents) {
        id curContents = layer.contents;
        id appliedContents = objc_getAssociatedObject(layer, &kDKDarkAppliedLayerContentsKey);
        if (curContents != appliedContents && CFGetTypeID((__bridge CFTypeRef)curContents) == CGImageGetTypeID()) {
            CGImageRef mapped = DKDarkCreateRemappedGlyphCGImage((__bridge CGImageRef)curContents);
            if (mapped) {
                id boxed = (__bridge_transfer id)mapped;
                if (!objc_getAssociatedObject(layer, &kDKDarkOrigLayerContentsKey)) {
                    objc_setAssociatedObject(layer, &kDKDarkOrigLayerContentsKey, curContents, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                objc_setAssociatedObject(layer, &kDKDarkAppliedLayerContentsKey, boxed, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKDarkTrackLayer(layer);
                gDKDarkWritingLayerContents = YES;
                layer.contents = boxed;
                gDKDarkWritingLayerContents = NO;
            }
        }
    } else if (!isLynxTextOwner
               && (scope == DKDarkSurfaceScopeProfileSubpage || scope == DKDarkSurfaceScopeSearchLynx)
               && layer.contents
               && ![ownerView isKindOfClass:UIImageView.class]
               && ([ownerCls containsString:@"Lynx"] || [NSStringFromClass(layer.class) containsString:@"Lynx"])
               && CGRectGetWidth(layer.bounds) >= 160.0
               && CGRectGetHeight(layer.bounds) >= 22.0
               && CGRectGetHeight(layer.bounds) <= 180.0) {
        // 足迹页与搜索 Lynx 卡片中的 <view> 线性浅白渐变位图背景（非 <image> 照片、非文字图层）压暗为深色卡片
        id curContents = layer.contents;
        id appliedContents = objc_getAssociatedObject(layer, &kDKDarkAppliedLayerContentsKey);
        if (curContents != appliedContents && CFGetTypeID((__bridge CFTypeRef)curContents) == CGImageGetTypeID()) {
            if (DKDarkIsOpaqueLightNeutralGradientBitmap((__bridge CGImageRef)curContents)) {
                if (!objc_getAssociatedObject(layer, &kDKDarkOrigLayerContentsKey)) {
                    objc_setAssociatedObject(layer, &kDKDarkOrigLayerContentsKey, curContents, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                objc_setAssociatedObject(layer, &kDKDarkAppliedLayerContentsKey, NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKDarkTrackLayer(layer);
                gDKDarkWritingLayerContents = YES;
                layer.contents = nil;
                gDKDarkWritingLayerContents = NO;
                BOOL isFull = (CGRectGetWidth(layer.bounds) >= containerW - 6.0 && layer.cornerRadius < 3.5);
                if (scope == DKDarkSurfaceScopeSearchLynx) {
                    DKDarkSetLayerBg(layer, isFull ? DKSearchLynxCanvasDarkColor() : DKSearchLynxCardDarkColor());
                } else {
                    DKDarkSetLayerBg(layer, isFull ? DKProfileSubpageCanvasDarkColor() : DKProfileSubpageCardDarkColor());
                }
            }
        }
    }

    for (CALayer *sub in [layer.sublayers copy]) {
        if (sub.delegate && [sub.delegate isKindOfClass:UIView.class] && sub.delegate != ownerView) continue;
        DKDarkThemeLayerBackdrops(ownerView, sub, scope, containerW, depth + 1);
    }
}

static void DKDarkApplySubtree(UIView *view, DKDarkSurfaceScope scope, CGFloat containerW, NSUInteger depth) {
    if (!view || depth > 24 || DKDarkShouldSkipViewSubtree(view)) return;
    if (scope == DKDarkSurfaceScopeProfileSubpage &&
        [view isKindOfClass:NSClassFromString(@"AWEProfileBaseHeaderCell")]) return;
    if (scope == DKDarkSurfaceScopeSearchLynx) {
        UIResponder *nr = view.nextResponder;
        if ([nr isKindOfClass:UIViewController.class]) {
            NSString *vcCls = NSStringFromClass(nr.class);
            if ([vcCls containsString:@"PlayerViewController"] || [vcCls containsString:@"PlayVideoViewController"]) {
                return;
            }
        }
    }

    NSString *cls = NSStringFromClass(view.class);
    CGSize sz = view.bounds.size;
    UITraitCollection *traits = view.traitCollection;

    // iOS 26/27 ScrollEdgeEffectView 顶部边缘雾化层：同步暗色 trait 防止侧栏/商城列表顶边泛白雾
    if ([view isKindOfClass:UIScrollView.class] || [cls containsString:@"ScrollEdgeEffect"]) {
        if (view.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) {
            if (!objc_getAssociatedObject(view, &kDKDarkOrigOverrideStyleKey)) {
                objc_setAssociatedObject(view, &kDKDarkOrigOverrideStyleKey,
                                         @(view.overrideUserInterfaceStyle),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKDarkTrackView(view);
            }
            view.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        }
    }

    // 搜索卡片正在并行构建 Lynx 模板。只在 BDX 参数读取阶段提供主题，
    // 布局、挂载和列表复用期间不能向已启动的渲染器回写全量 globalProps。
    if (scope != DKDarkSurfaceScopeSearchLynx &&
        ([cls isEqualToString:@"LynxView"] || [cls containsString:@"BDXLynxView"] || [cls isEqualToString:@"UILynxView"])) {
        DKDarkSetLynxThemeIfPossible(view, YES);
    }

    if (scope == DKDarkSurfaceScopeSearchLynx && [cls isEqualToString:@"AWESearchVideoView"]) {
        DKDarkSyncSearchVideoListBackdrop(view, containerW);
        return;
    }

    // 1. 商城页顶层亮粉皮肤背景（IESECMallBackgroundView / IESECMallGradientBackgroundView）
    if (scope == DKDarkSurfaceScopeMall
        && ([cls containsString:@"IESECMallBackgroundView"] || [cls containsString:@"IESECMallGradientBackgroundView"])) {
        DKDarkSetViewBg(view, DKMallCanvasDarkColor());
        for (UIView *sub in view.subviews) {
            if ([sub isKindOfClass:UIImageView.class]) {
                DKDarkSetViewAlpha(sub, 0.0);
            }
        }
    }

    // 2. 商城顶部搜索胶囊（IESECMallCoreSearchCardNode -> 373.67x40 UILynxView + 内部浅色皮肤背景图 IESECBDImageView）
    if (scope == DKDarkSurfaceScopeMall && sz.width >= 200.0 && sz.height >= 28.0 && sz.height <= 54.0
        && DKDarkIsInsideMallSearchCard(view)) {
        if ([view isKindOfClass:UIImageView.class]) {
            DKDarkSetViewAlpha(view, 0.0);
            return;
        }
        if ([cls containsString:@"UILynxView"] && sz.width <= containerW - 44.0) {
            DKDarkSetViewBg(view, DKMallSearchCapsuleDarkColor());
            if (!objc_getAssociatedObject(view.layer, &kDKDarkAppliedCapsuleShapeKey)) {
                objc_setAssociatedObject(view.layer, &kDKDarkOrigLayerCornerRadiusKey,
                                         @(view.layer.cornerRadius),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(view.layer, &kDKDarkOrigLayerCornerCurveKey,
                                         view.layer.cornerCurve ?: kCACornerCurveCircular,
                                         OBJC_ASSOCIATION_COPY_NONATOMIC);
                objc_setAssociatedObject(view.layer, &kDKDarkAppliedCapsuleShapeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKDarkTrackLayer(view.layer);
            }
            view.layer.cornerRadius = sz.height * 0.5;
            view.layer.cornerCurve = kCACornerCurveContinuous;
            CGFloat scale = MAX(1.0, traits.displayScale);
            DKDarkSetLayerBorder(view.layer, [UIColor colorWithWhite:1.0 alpha:0.14], 0.6 / scale);
        }
    }

    // 3. 图片与图标处理（严格保护商品实拍图、活动横幅、小程序彩标与头像，仅反色单色黑标与金刚区线框黑边）
    if ([view isKindOfClass:UIImageView.class]) {
        UIImageView *iv = (UIImageView *)view;
        UIImage *curImg = iv.image;
        UIImage *appliedImg = objc_getAssociatedObject(iv, &kDKDarkAppliedImageKey);
        if (curImg && curImg != appliedImg) {
            CGFloat maxDim = MAX(sz.width, sz.height);
            if (maxDim <= 1.0) maxDim = MAX(curImg.size.width, curImg.size.height);
            BOOL isSmallIcon = (maxDim > 0.0 && maxDim <= 34.0 && iv.layer.cornerRadius < 8.0);
            BOOL isMallQuickOutlineIcon = (scope == DKDarkSurfaceScopeMall
                                           && maxDim > 34.0 && maxDim <= 64.0
                                           && fabs(sz.width - sz.height) <= 5.0
                                           && DKDarkIsInsideMallFoldHeaderQuickIcons(iv));
            if (isSmallIcon || isMallQuickOutlineIcon) {
                if (curImg.renderingMode == UIImageRenderingModeAlwaysTemplate) {
                    UIColor *mappedTint = DKDarkRemapInkColor(iv.tintColor, traits);
                    if (mappedTint) {
                        if (!objc_getAssociatedObject(iv, &kDKDarkOrigTintKey)) {
                            objc_setAssociatedObject(iv, &kDKDarkOrigTintKey,
                                                     iv.tintColor ?: NSNull.null,
                                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        }
                        DKDarkTrackView(iv);
                        iv.tintColor = mappedTint;
                    }
                } else {
                    UIImage *mapped = DKDarkRemapOutlineIconIfEligible(curImg, scope == DKDarkSurfaceScopeMall);
                    if (mapped) {
                        if (!objc_getAssociatedObject(iv, &kDKDarkOrigImageKey)) {
                            objc_setAssociatedObject(iv, &kDKDarkOrigImageKey, curImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        }
                        objc_setAssociatedObject(iv, &kDKDarkAppliedImageKey, mapped, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        DKDarkTrackView(iv);
                        iv.image = mapped;
                    }
                }
            }
        }
        return;
    }

    // 4. 背景色与细分割线重映射
    if (view.backgroundColor) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (DKDarkExtractRGBA(view.backgroundColor, traits, &r, &g, &b, &a) && a > 0.01) {
            CGFloat lum = DKDarkLuminance(r, g, b);
            CGFloat ch = DKDarkChroma(r, g, b);
            BOOL isHairline = (sz.height > 0.0 && sz.height <= 2.2 && sz.width >= 24.0 && view.subviews.count == 0);
            BOOL isLightSurface = (a >= 0.70 && lum > 0.76 && ch <= 0.25);
            BOOL isNativeDarkIns = (DKDarkUsesInsPalette() && a >= 0.85 && lum < 0.22 && ch <= 0.12);
            if (isHairline && ch <= 0.15 && ((a < 0.45 && lum < 0.45) || (a >= 0.45 && lum > 0.72))) {
                DKDarkSetViewBg(view, [UIColor colorWithWhite:1.0 alpha:0.08]);
            } else if (isLightSurface || isNativeDarkIns) {
                CGFloat cr = view.layer.cornerRadius;
                if (scope == DKDarkSurfaceScopeSideBar) {
                    if (ch <= 0.16) {
                        BOOL isElevatedCard = (cr >= 4.0)
                            || (containerW > 200.0 && sz.width > 50.0 && sz.width <= containerW - 14.0 && sz.height <= 360.0)
                            || [cls containsString:@"CollectionReusableView"]
                            || [cls containsString:@"CapsuleView"]
                            || [cls containsString:@"BottomItemView"]
                            || [cls containsString:@"RecentVisitApp"]
                            || [cls containsString:@"CustomModule"];
                        DKDarkSetViewBg(view, isElevatedCard ? DKSideBarCardDarkColor() : DKSideBarCanvasDarkColor());
                    }
                } else if (scope == DKDarkSurfaceScopeMall) {
                    if (isLightSurface && ch >= 0.05) {
                        // 轻粉高亮度优惠券底块（如「870元 消费券」）压暗为暖暗紫底，消除刺眼亮块并突出红字金额
                        DKDarkSetViewBg(view, DKMallWarmPromoCardDarkColor());
                    } else {
                        BOOL isFullBleedCanvas = (containerW > 200.0 && sz.width >= containerW - 6.0 && cr < 3.5)
                            || [cls containsString:@"SliceXContainerView"]
                            || [cls containsString:@"SliceXViewElementView"]
                            || [view isKindOfClass:UIScrollView.class];
                        DKDarkSetViewBg(view, isFullBleedCanvas ? DKMallCanvasDarkColor() : DKMallCardDarkColor());
                    }
                } else if (scope == DKDarkSurfaceScopeProfileSubpage) {
                    BOOL isFullBleedCanvas = (containerW > 200.0 && sz.width >= containerW - 8.0 && cr < 3.5)
                        || [view isKindOfClass:UIScrollView.class]
                        || [view isKindOfClass:UITableViewCell.class]
                        || [cls isEqualToString:@"UITableViewCellContentView"]
                        || ([view isKindOfClass:UICollectionViewCell.class] && cr < 3.5 && sz.width >= containerW - 8.0);
                    DKDarkSetViewBg(view, isFullBleedCanvas ? DKProfileSubpageCanvasDarkColor() : DKProfileSubpageCardDarkColor());
                } else if (scope == DKDarkSurfaceScopeSettings) {
                    BOOL isElevatedCard = (cr >= 4.0)
                        || [view isKindOfClass:UITableViewCell.class]
                        || [cls isEqualToString:@"UITableViewCellContentView"]
                        || [cls containsString:@"SearchBar"]
                        || [cls containsString:@"SearchView"]
                        || (containerW > 200.0 && sz.width > 50.0 && sz.width <= containerW - 12.0 && sz.height >= 28.0 && sz.height <= 420.0);
                    BOOL isFullBleedCanvas = !isElevatedCard
                        || [view isKindOfClass:UITableView.class]
                        || [view isKindOfClass:UIScrollView.class]
                        || [view isKindOfClass:UITableViewHeaderFooterView.class]
                        || [cls containsString:@"NavigationBar"]
                        || [cls containsString:@"NavBar"];
                    if (isFullBleedCanvas && ([view isKindOfClass:UITableViewCell.class] || [cls isEqualToString:@"UITableViewCellContentView"])) {
                        isFullBleedCanvas = NO;
                    }
                    DKDarkSetViewBg(view, isFullBleedCanvas ? DKSettingsCanvasDarkColor() : DKSettingsCardDarkColor());
                } else if (scope == DKDarkSurfaceScopeSearchLynx) {
                    BOOL isInnerPill = (cr >= 4.0 && containerW > 200.0 && sz.width > 24.0 && sz.width < containerW - 24.0 && sz.height <= 120.0);
                    DKDarkSetViewBg(view, isInnerPill ? DKSearchLynxCardDarkColor() : DKSearchLynxCanvasDarkColor());
                }
            }
        }
    }

    if ((scope == DKDarkSurfaceScopeProfileSubpage || scope == DKDarkSurfaceScopeSettings) && [view isKindOfClass:UITableView.class]) {
        UITableView *tv = (UITableView *)view;
        UIColor *canvas = (scope == DKDarkSurfaceScopeSettings) ? DKSettingsCanvasDarkColor() : DKProfileSubpageCanvasDarkColor();
        if (tv.backgroundView) {
            DKDarkSetViewBg(tv.backgroundView, canvas);
        }
        if (scope == DKDarkSurfaceScopeSettings) {
            if (!objc_getAssociatedObject(tv, &kDKDarkOrigSeparatorColKey)) {
                objc_setAssociatedObject(tv, &kDKDarkOrigSeparatorColKey,
                                         tv.separatorColor ?: NSNull.null,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKDarkTrackView(tv);
            }
            tv.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.08];
        }
    }

    // 5. 浅色描边（如胶囊边线、卡片浅灰描边）提亮为暗色微透白边
    if (view.layer.borderWidth > 0.0 && view.layer.borderColor
        && !objc_getAssociatedObject(view.layer, &kDKDarkAppliedLayerBorderKey)) {
        UIColor *bCol = [UIColor colorWithCGColor:view.layer.borderColor];
        CGFloat br = 0, bg = 0, bb = 0, ba = 0;
        if (DKDarkExtractRGBA(bCol, traits, &br, &bg, &bb, &ba) && ba > 0.02
            && DKDarkChroma(br, bg, bb) <= 0.16
            && ((ba >= 0.5 && DKDarkLuminance(br, bg, bb) > 0.72)
                || (ba < 0.35 && DKDarkLuminance(br, bg, bb) < 0.35))) {
            DKDarkSetLayerBorder(view.layer, [UIColor colorWithWhite:1.0 alpha:0.12], view.layer.borderWidth);
        }
    }

    DKDarkThemeLayerBackdrops(view, view.layer, scope, containerW, 0);

    // 6. 按钮与文本控件
    if ([view isKindOfClass:UIButton.class]) {
        DKDarkApplyToButton((UIButton *)view, scope);
    } else if ([view isKindOfClass:UITextField.class]) {
        UITextField *tf = (UITextField *)view;
        if (tf.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) {
            if (!objc_getAssociatedObject(tf, &kDKDarkOrigOverrideStyleKey)) {
                objc_setAssociatedObject(tf, &kDKDarkOrigOverrideStyleKey,
                                         @(tf.overrideUserInterfaceStyle),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKDarkTrackView(tf);
            }
            tf.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        }
        DKDarkApplyToTextViewOrLabel(tf);
        NSAttributedString *curPh = tf.attributedPlaceholder;
        NSAttributedString *appliedPh = objc_getAssociatedObject(tf, &kDKDarkAppliedPlaceholderAttrKey);
        if (curPh.length > 0 && (!appliedPh || ![curPh isEqualToAttributedString:appliedPh])) {
            BOOL phChanged = NO;
            NSAttributedString *mappedPh = DKDarkRemapAttributedString(curPh, traits, &phChanged);
            if (phChanged && mappedPh) {
                if (!objc_getAssociatedObject(tf, &kDKDarkOrigPlaceholderAttrKey)) {
                    objc_setAssociatedObject(tf, &kDKDarkOrigPlaceholderAttrKey, [curPh copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                objc_setAssociatedObject(tf, &kDKDarkAppliedPlaceholderAttrKey, [mappedPh copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKDarkTrackView(tf);
                tf.attributedPlaceholder = mappedPh;
            }
        } else if (!curPh.length && tf.placeholder.length > 0 && !appliedPh) {
            NSAttributedString *mappedPh = [[NSAttributedString alloc] initWithString:tf.placeholder
                                                                           attributes:@{ NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.48] }];
            if (!objc_getAssociatedObject(tf, &kDKDarkOrigPlaceholderAttrKey)) {
                objc_setAssociatedObject(tf, &kDKDarkOrigPlaceholderAttrKey, NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            objc_setAssociatedObject(tf, &kDKDarkAppliedPlaceholderAttrKey, mappedPh, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKDarkTrackView(tf);
            tf.attributedPlaceholder = mappedPh;
        }
    } else if ([view isKindOfClass:UILabel.class]
               || [view isKindOfClass:UITextView.class]
               || [cls containsString:@"YYLabel"]
               || [cls containsString:@"LynxLabel"]) {
        DKDarkApplyToTextViewOrLabel(view);
    }

    for (UIView *sub in view.subviews) {
        DKDarkApplySubtree(sub, scope, containerW, depth + 1);
    }
}

#pragma mark - Controller Synchronization & Coalescing

static CGFloat DKDarkResolveDrawerContainerWidth(UIView *root) {
    if (!root) return 343.0;
    for (UIView *sub in root.subviews) {
        if (DKDarkShouldSkipViewSubtree(sub)) continue;
        CGFloat w = CGRectGetWidth(sub.bounds);
        CGFloat h = CGRectGetHeight(sub.bounds);
        if (w >= 240.0 && w <= 410.0 && h >= 400.0) {
            return w;
        }
    }
    return MIN(360.0, CGRectGetWidth(root.bounds));
}

static void DKDarkSyncSideBarVC(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    if (!gDKDarkActiveSideBarVCs) gDKDarkActiveSideBarVCs = [NSHashTable weakObjectsHashTable];
    [gDKDarkActiveSideBarVCs addObject:vc];

    UIView *root = vc.view;
    BOOL followSystem = !DKAppearanceFollowsDouyin();
    DKInsSyncNativeSystemThemeWithOptions(root, followSystem, YES);

    if (!DKDarkEffectiveForView(root)) {
        if (gDKDarkTrackedViews.count > 0 || gDKDarkTrackedLayers.count > 0) {
            DKDarkRestoreAllTrackedArtifacts();
        }
        [vc setNeedsStatusBarAppearanceUpdate];
        [vc.navigationController setNeedsStatusBarAppearanceUpdate];
        return;
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat drawerW = DKDarkResolveDrawerContainerWidth(root);
    UIView *contentView = DKDarkSafeObjGetter(vc, @"contentView");
    if ([contentView isKindOfClass:UIView.class]) {
        if (CGRectGetWidth(contentView.bounds) > 200.0) drawerW = CGRectGetWidth(contentView.bounds);
        DKDarkSetViewBg(contentView, DKSideBarCanvasDarkColor());
    }
    DKDarkApplySubtree(root, DKDarkSurfaceScopeSideBar, drawerW, 0);
    [CATransaction commit];

    [vc setNeedsStatusBarAppearanceUpdate];
    [vc.navigationController setNeedsStatusBarAppearanceUpdate];
}

static void DKDarkSyncMallVC(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    if (!gDKDarkActiveMallVCs) gDKDarkActiveMallVCs = [NSHashTable weakObjectsHashTable];
    [gDKDarkActiveMallVCs addObject:vc];

    UIView *root = vc.view;
    BOOL followSystem = !DKAppearanceFollowsDouyin();
    DKInsSyncNativeSystemThemeWithOptions(root, followSystem, YES);

    UIViewController *mallMain = DKDarkSafeObjGetter(vc, @"mallMainVC");
    if ([mallMain isKindOfClass:UIViewController.class] && mallMain.isViewLoaded) {
        [gDKDarkActiveMallVCs addObject:mallMain];
        DKInsSyncNativeSystemThemeWithOptions(mallMain.view, followSystem, YES);
    }

    if (!DKDarkEffectiveForView(root)) {
        if (gDKDarkTrackedViews.count > 0 || gDKDarkTrackedLayers.count > 0) {
            DKDarkRestoreAllTrackedArtifacts();
        }
        [vc setNeedsStatusBarAppearanceUpdate];
        [vc.parentViewController setNeedsStatusBarAppearanceUpdate];
        [root.window.rootViewController setNeedsStatusBarAppearanceUpdate];
        return;
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat pageW = CGRectGetWidth(root.bounds);
    if (pageW < 200.0 && root.window) pageW = CGRectGetWidth(root.window.bounds);
    if (pageW < 200.0) pageW = 390.0;

    DKDarkSetViewBg(root, DKMallCanvasDarkColor());
    DKDarkApplySubtree(root, DKDarkSurfaceScopeMall, pageW, 0);
    if ([mallMain isKindOfClass:UIViewController.class] && mallMain.isViewLoaded
        && ![mallMain.view isDescendantOfView:root]) {
        DKDarkSetViewBg(mallMain.view, DKMallCanvasDarkColor());
        DKDarkApplySubtree(mallMain.view, DKDarkSurfaceScopeMall, pageW, 0);
    }
    [CATransaction commit];

    [vc setNeedsStatusBarAppearanceUpdate];
    [vc.parentViewController setNeedsStatusBarAppearanceUpdate];
    [root.window.rootViewController setNeedsStatusBarAppearanceUpdate];
}

static void DKDarkSyncProfileSubpageVC(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    if (!gDKDarkActiveProfileSubpageVCs) gDKDarkActiveProfileSubpageVCs = [NSHashTable weakObjectsHashTable];
    [gDKDarkActiveProfileSubpageVCs addObject:vc];

    UIView *root = vc.view;
    BOOL followSystem = !DKAppearanceFollowsDouyin();
    DKInsSyncNativeSystemThemeWithOptions(root, followSystem, YES);
    for (UIViewController *child in vc.childViewControllers) {
        if (child.isViewLoaded) {
            DKInsSyncNativeSystemThemeWithOptions(child.view, followSystem, YES);
        }
    }

    if (!DKDarkEffectiveForView(root)) {
        if (gDKDarkTrackedViews.count > 0 || gDKDarkTrackedLayers.count > 0) {
            DKDarkRestoreAllTrackedArtifacts();
        }
        return;
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat pageW = CGRectGetWidth(root.bounds);
    if (pageW < 200.0 && root.window) pageW = CGRectGetWidth(root.window.bounds);
    if (pageW < 200.0) pageW = 390.0;

    DKDarkSetViewBg(root, DKProfileSubpageCanvasDarkColor());
    DKDarkApplySubtree(root, DKDarkSurfaceScopeProfileSubpage, pageW, 0);
    for (UIViewController *child in vc.childViewControllers) {
        if (child.isViewLoaded && ![child.view isDescendantOfView:root]) {
            NSString *cCls = NSStringFromClass(child.class);
            if (![cCls containsString:@"FavoriteAweme"] && ![cCls containsString:@"PostWork"]) {
                DKDarkSetViewBg(child.view, DKProfileSubpageCanvasDarkColor());
                DKDarkApplySubtree(child.view, DKDarkSurfaceScopeProfileSubpage, pageW, 0);
            }
        }
    }
    UINavigationBar *navBar = vc.navigationController.navigationBar;
    if (navBar && !navBar.hidden && vc.navigationController.topViewController == vc) {
        if (navBar.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) {
            if (!objc_getAssociatedObject(navBar, &kDKDarkOrigOverrideStyleKey)) {
                objc_setAssociatedObject(navBar, &kDKDarkOrigOverrideStyleKey,
                                         @(navBar.overrideUserInterfaceStyle),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKDarkTrackView(navBar);
            }
            navBar.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        }
        DKDarkApplySubtree(navBar, DKDarkSurfaceScopeProfileSubpage, pageW, 1);
    }
    [CATransaction commit];

    [vc setNeedsStatusBarAppearanceUpdate];
    [vc.navigationController setNeedsStatusBarAppearanceUpdate];
}

extern "C" void DKSideBarMallDarkThemeSyncSearchLynxView(UIView *lynxView) {
    if (!lynxView || !NSThread.isMainThread || !DKDarkEffectiveForView(lynxView)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat w = lynxView.window ? CGRectGetWidth(lynxView.window.bounds) : CGRectGetWidth(lynxView.bounds);
    if (w < 200.0) w = 390.0;
    DKDarkApplySubtree(lynxView, DKDarkSurfaceScopeSearchLynx, w, 1);
    [CATransaction commit];
}

static void DKDarkSyncSettingsVC(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    if (!gDKDarkActiveSettingsVCs) gDKDarkActiveSettingsVCs = [NSHashTable weakObjectsHashTable];
    [gDKDarkActiveSettingsVCs addObject:vc];

    UIView *root = vc.view;
    BOOL followSystem = !DKAppearanceFollowsDouyin();
    DKInsSyncNativeSystemThemeWithOptions(root, followSystem, YES);

    if (!DKDarkEffectiveForView(root)) {
        if (gDKDarkTrackedViews.count > 0 || gDKDarkTrackedLayers.count > 0) {
            DKDarkRestoreAllTrackedArtifacts();
        }
        [vc setNeedsStatusBarAppearanceUpdate];
        [vc.navigationController setNeedsStatusBarAppearanceUpdate];
        return;
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat pageW = CGRectGetWidth(root.bounds);
    if (pageW < 200.0 && root.window) pageW = CGRectGetWidth(root.window.bounds);
    if (pageW < 200.0) pageW = 390.0;

    DKDarkSetViewBg(root, DKSettingsCanvasDarkColor());
    DKDarkApplySubtree(root, DKDarkSurfaceScopeSettings, pageW, 0);
    UINavigationBar *navBar = vc.navigationController.navigationBar;
    if (navBar && !navBar.hidden && vc.navigationController.topViewController == vc) {
        if (navBar.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) {
            if (!objc_getAssociatedObject(navBar, &kDKDarkOrigOverrideStyleKey)) {
                objc_setAssociatedObject(navBar, &kDKDarkOrigOverrideStyleKey,
                                         @(navBar.overrideUserInterfaceStyle),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKDarkTrackView(navBar);
            }
            navBar.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        }
        DKDarkApplySubtree(navBar, DKDarkSurfaceScopeSettings, pageW, 1);
    }
    [CATransaction commit];

    [vc setNeedsStatusBarAppearanceUpdate];
    [vc.navigationController setNeedsStatusBarAppearanceUpdate];
}

static void DKDarkScheduleCoalescedSync(UIViewController *vc, DKDarkSurfaceScope scope) {
    if (!vc || [objc_getAssociatedObject(vc, &kDKDarkCoalescedPassKey) boolValue]) return;
    objc_setAssociatedObject(vc, &kDKDarkCoalescedPassKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIViewController *weakVC = vc;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *strongVC = weakVC;
        if (!strongVC) return;
        objc_setAssociatedObject(strongVC, &kDKDarkCoalescedPassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!strongVC.isViewLoaded || !strongVC.view.window) return;
        if (scope == DKDarkSurfaceScopeSideBar) {
            DKDarkSyncSideBarVC(strongVC);
        } else if (scope == DKDarkSurfaceScopeMall) {
            DKDarkSyncMallVC(strongVC);
        } else if (scope == DKDarkSurfaceScopeProfileSubpage) {
            DKDarkSyncProfileSubpageVC(strongVC);
        } else if (scope == DKDarkSurfaceScopeSettings) {
            DKDarkSyncSettingsVC(strongVC);
        }
    });
}

static BOOL DKDarkViewIsVisiblyOnScreenInWindow(UIView *view, UIWindow *window) {
    if (!view || !window || view.window != window || view.hidden || view.alpha < 0.05) return NO;
    for (UIView *cur = view; cur && cur != window; cur = cur.superview) {
        if (cur.hidden || cur.alpha < 0.05) return NO;
    }
    CGRect inWin = [view convertRect:view.bounds toView:window];
    CGRect hit = CGRectIntersection(inWin, window.bounds);
    return !CGRectIsNull(hit) && CGRectGetWidth(hit) >= 160.0 && CGRectGetHeight(hit) >= 240.0;
}

BOOL DKSideBarMallShouldForceLightStatusBarInWindow(UIWindow *window) {
    UIWindow *win = window;
    if (!win) {
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if (![s isKindOfClass:UIWindowScene.class] || s.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *w in ((UIWindowScene *)s).windows) {
                if (w.isKeyWindow) { win = w; break; }
            }
            if (win) break;
        }
    }
    if (!win || !DKDarkEffectiveForView(win)) return NO;
    if (DKMessageSecondaryLightStatus(win)) return YES;

    for (UIViewController *mallVC in gDKDarkActiveMallVCs.allObjects) {
        if (mallVC.isViewLoaded && DKDarkViewIsVisiblyOnScreenInWindow(mallVC.view, win)) {
            return YES;
        }
    }
    for (UIViewController *sideVC in gDKDarkActiveSideBarVCs.allObjects) {
        if (!sideVC.isViewLoaded) continue;
        UIView *drawer = DKDarkSafeObjGetter(sideVC, @"contentView");
        UIView *probe = [drawer isKindOfClass:UIView.class] ? drawer : sideVC.view;
        if (DKDarkViewIsVisiblyOnScreenInWindow(probe, win)) {
            return YES;
        }
    }
    for (UIViewController *settingsVC in gDKDarkActiveSettingsVCs.allObjects) {
        if (settingsVC.isViewLoaded && DKDarkViewIsVisiblyOnScreenInWindow(settingsVC.view, win)) {
            return YES;
        }
    }
    return NO;
}

static void DKDarkCollectActiveControllersFromVC(UIViewController *vc) {
    if (!vc) return;
    if (DKDarkIsSideBarController(vc)) {
        if (!gDKDarkActiveSideBarVCs) gDKDarkActiveSideBarVCs = [NSHashTable weakObjectsHashTable];
        [gDKDarkActiveSideBarVCs addObject:vc];
    } else if (DKDarkIsMallController(vc)) {
        if (!gDKDarkActiveMallVCs) gDKDarkActiveMallVCs = [NSHashTable weakObjectsHashTable];
        [gDKDarkActiveMallVCs addObject:vc];
    } else if (DKDarkIsProfileSubpageController(vc)) {
        if (!gDKDarkActiveProfileSubpageVCs) gDKDarkActiveProfileSubpageVCs = [NSHashTable weakObjectsHashTable];
        [gDKDarkActiveProfileSubpageVCs addObject:vc];
    } else if (DKDarkIsSettingsController(vc)) {
        if (!gDKDarkActiveSettingsVCs) gDKDarkActiveSettingsVCs = [NSHashTable weakObjectsHashTable];
        [gDKDarkActiveSettingsVCs addObject:vc];
    }
    if (vc.presentedViewController && vc.presentedViewController.presentingViewController == vc) {
        DKDarkCollectActiveControllersFromVC(vc.presentedViewController);
    }
    for (UIViewController *child in vc.childViewControllers) {
        DKDarkCollectActiveControllersFromVC(child);
    }
}

void DKSideBarMallDarkThemeRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKSideBarMallDarkThemeRefresh(); });
        return;
    }
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) {
            DKDarkCollectActiveControllersFromVC(w.rootViewController);
        }
    }
    if (!DKDarkEffectiveForView(nil)) {
        DKDarkRestoreAllTrackedArtifacts();
    }
    for (UIViewController *sideVC in gDKDarkActiveSideBarVCs.allObjects) {
        if (sideVC.isViewLoaded) DKDarkSyncSideBarVC(sideVC);
    }
    for (UIViewController *mallVC in gDKDarkActiveMallVCs.allObjects) {
        if (mallVC.isViewLoaded) DKDarkSyncMallVC(mallVC);
    }
    for (UIViewController *profSubVC in gDKDarkActiveProfileSubpageVCs.allObjects) {
        if (profSubVC.isViewLoaded) DKDarkSyncProfileSubpageVC(profSubVC);
    }
    for (UIViewController *settingsVC in gDKDarkActiveSettingsVCs.allObjects) {
        if (settingsVC.isViewLoaded) DKDarkSyncSettingsVC(settingsVC);
    }
}

#pragma mark - Logos Hooks

@interface DKSideBarVCHookTarget : UIViewController
@end

@interface DKSideBarNavHookTarget : UINavigationController
@end

@interface DKSideBarThemeMethodTarget : UIViewController
- (void)themeStyleDidChange:(long long)style;
@end

@interface DKMallCoreVCHookTarget : UIViewController
@end

@interface DKMallBgViewHookTarget : UIView
@end

@interface DKMallSearchCardHookTarget : UIView
@end

@interface DKMallSliceXViewHookTarget : UIView
@end

@interface DKDarkLiveLynxViewTarget : UIView
@end

@interface DKDarkLiveLynxLayerTarget : CALayer
@end

@interface DKProfileFavVCHookTarget : UIViewController
@end

@interface DKProfileLynxVCHookTarget : UIViewController
@end

@interface DKSettingsBaseVCHookTarget : UIViewController
@end

@interface DKSettingsThemeReloadTarget : UIViewController
- (void)awe_themeReload;
@end

@interface DKSettingsCellHookTarget : UITableViewCell
- (void)setItemModel:(id)model;
- (void)updateSubviewsColor;
- (void)updateSubviewsAfterLayout;
@end

@interface DKSettingsCellThemeReloadTarget : UITableViewCell
- (void)awe_themeReload;
@end

%group DKSideBarDarkVCHooks
%hook DKSideBarVCHookTarget
- (UIStatusBarStyle)preferredStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (DKDarkEffectiveForView(vc.viewIfLoaded)) return UIStatusBarStyleLightContent;
    return %orig;
}
- (void)viewDidLoad {
    %orig;
    DKDarkSyncSideBarVC((UIViewController *)self);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKDarkSyncSideBarVC((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKDarkSyncSideBarVC(vc);
    DKDarkScheduleCoalescedSync(vc, DKDarkSurfaceScopeSideBar);
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (DKDarkEffectiveForView(vc.viewIfLoaded)) {
        DKDarkSyncSideBarVC(vc);
    }
}
%end
%end

%group DKSideBarDarkThemeCallbackHooks
%hook DKSideBarThemeMethodTarget
- (void)themeStyleDidChange:(long long)style {
    %orig(style);
    DKDarkSyncSideBarVC((UIViewController *)self);
}
%end
%end

%group DKSideBarDarkNavHooks
%hook DKSideBarNavHookTarget
- (UIStatusBarStyle)preferredStatusBarStyle {
    UINavigationController *nav = (UINavigationController *)self;
    if (DKDarkIsSideBarController(nav.topViewController) && DKDarkEffectiveForView(nav.viewIfLoaded)) {
        return UIStatusBarStyleLightContent;
    }
    return %orig;
}
- (UIViewController *)childViewControllerForStatusBarStyle {
    UINavigationController *nav = (UINavigationController *)self;
    if (DKDarkIsSideBarController(nav.topViewController) && DKDarkEffectiveForView(nav.viewIfLoaded)) {
        return nil;
    }
    return %orig;
}
%end
%end

%group DKMallDarkBaseVCHooks
%hook AWEECMallBaseViewController
- (UIStatusBarStyle)preferredStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (DKDarkEffectiveForView(vc.viewIfLoaded)) return UIStatusBarStyleLightContent;
    return %orig;
}
- (UIViewController *)childViewControllerForStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (DKDarkEffectiveForView(vc.viewIfLoaded)) return nil;
    return %orig;
}
- (void)viewDidLoad {
    %orig;
    DKDarkSyncMallVC((UIViewController *)self);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKDarkSyncMallVC((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKDarkSyncMallVC(vc);
    DKDarkScheduleCoalescedSync(vc, DKDarkSurfaceScopeMall);
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (DKDarkEffectiveForView(vc.viewIfLoaded)) {
        DKDarkScheduleCoalescedSync(vc, DKDarkSurfaceScopeMall);
    }
}
%end

%hook AWEECNewMallViewController
- (void)buildUI {
    %orig;
    DKDarkSyncMallVC((UIViewController *)self);
}
%end

%hook AWEECNewBottomMallViewController
- (void)buildUI {
    %orig;
    DKDarkSyncMallVC((UIViewController *)self);
}
%end
%end

%group DKMallDarkCoreVCHooks
%hook DKMallCoreVCHookTarget
- (UIStatusBarStyle)preferredStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (DKDarkEffectiveForView(vc.viewIfLoaded)) return UIStatusBarStyleLightContent;
    return %orig;
}
- (void)viewDidLoad {
    %orig;
    DKDarkSyncMallVC((UIViewController *)self);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKDarkSyncMallVC((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKDarkSyncMallVC(vc);
    DKDarkScheduleCoalescedSync(vc, DKDarkSurfaceScopeMall);
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (DKDarkEffectiveForView(vc.viewIfLoaded)) {
        DKDarkScheduleCoalescedSync(vc, DKDarkSurfaceScopeMall);
    }
}
%end
%end

%group DKMallBgViewDarkHooks
%hook DKMallBgViewHookTarget
- (void)layoutSubviews {
    %orig;
    UIView *v = (UIView *)self;
    if (!v.window || !DKDarkEffectiveForView(v)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKDarkApplySubtree(v, DKDarkSurfaceScopeMall, CGRectGetWidth(v.bounds), 1);
    [CATransaction commit];
}
%end
%end

%group DKMallSearchCardDarkHooks
%hook DKMallSearchCardHookTarget
- (void)layoutSubviews {
    %orig;
    UIView *v = (UIView *)self;
    if (!v.window || !DKDarkEffectiveForView(v)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat w = CGRectGetWidth(v.bounds);
    if (w < 200.0 && v.window) w = CGRectGetWidth(v.window.bounds);
    DKDarkApplySubtree(v, DKDarkSurfaceScopeMall, w, 1);
    [CATransaction commit];
}
%end
%end

%group DKMallSliceXDarkHooks
%hook DKMallSliceXViewHookTarget
- (void)layoutSubviews {
    %orig;
    UIView *v = (UIView *)self;
    if (!v.window || !DKDarkEffectiveForView(v)) return;
    if (DKDarkScopeForView(v, NULL) != DKDarkSurfaceScopeMall) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat w = CGRectGetWidth(v.window.bounds);
    DKDarkApplySubtree(v, DKDarkSurfaceScopeMall, w > 200.0 ? w : 390.0, 1);
    [CATransaction commit];
}
%end
%end

// 每个复用视图只走一次响应链。搜索列表只在挂载时处理新增内容，
// 其他三个页面继续在布局后跟进原生样式。普通视频流不查主题、不扫描子树。
static void DKDarkApplyReusableView(UIView *view, BOOL mounted) {
    if (!view.window) return;
    UIViewController *owner = nil;
    BOOL search = NO;
    DKDarkSurfaceScope scope = DKDarkScopeForView(view, &owner, mounted ? &search : NULL);
    if (search) {
        DKSearchApplyMountedCellTheme(view);
        return;
    }
    if (scope == DKDarkSurfaceScopeMessage) {
        DKMessageSecondaryRow(view);
        return;
    }
    if (scope == DKDarkSurfaceScopeNone || !DKDarkEffectiveForView(view)) return;
    if (scope == DKDarkSurfaceScopeSettings && owner) {
        if (!gDKDarkActiveSettingsVCs) gDKDarkActiveSettingsVCs = [NSHashTable weakObjectsHashTable];
        if (![gDKDarkActiveSettingsVCs containsObject:owner]) {
            [gDKDarkActiveSettingsVCs addObject:owner];
            DKDarkScheduleCoalescedSync(owner, DKDarkSurfaceScopeSettings);
        }
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat w = (scope == DKDarkSurfaceScopeSideBar && owner.isViewLoaded)
        ? DKDarkResolveDrawerContainerWidth(owner.view)
        : CGRectGetWidth(view.window.bounds);
    DKDarkApplySubtree(view, scope, w, 2);
    [CATransaction commit];
}

%group DKDarkSharedCellAndStatusBarHooks
%hook UICollectionViewCell
- (void)didMoveToWindow {
    %orig;
    DKDarkApplyReusableView(self, YES);
}
- (void)layoutSubviews {
    %orig;
    DKDarkApplyReusableView(self, NO);
}
%end

%hook UITableViewCell
- (void)didMoveToWindow {
    %orig;
    DKDarkApplyReusableView(self, YES);
}
- (void)layoutSubviews {
    %orig;
    DKDarkApplyReusableView(self, NO);
}
%end

%hook UITableViewHeaderFooterView
- (void)didMoveToWindow {
    %orig;
    DKDarkApplyReusableView(self, YES);
}
- (void)layoutSubviews {
    %orig;
    DKDarkApplyReusableView(self, NO);
}
%end

%hook UICollectionReusableView
- (void)didMoveToWindow {
    %orig;
    if (![self isKindOfClass:UICollectionViewCell.class]) DKDarkApplyReusableView(self, YES);
}
- (void)layoutSubviews {
    %orig;
    if (![self isKindOfClass:UICollectionViewCell.class]) DKDarkApplyReusableView(self, NO);
}
%end

%hook UIScrollView
- (void)didMoveToWindow {
    %orig;
    UIView *sv = (UIView *)self;
    if (!sv.window || !DKDarkEffectiveForView(sv)) return;
    UIViewController *owner = nil;
    DKDarkSurfaceScope scope = DKDarkScopeForView(sv, &owner);
    if (scope != DKDarkSurfaceScopeProfileSubpage) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat w = CGRectGetWidth(sv.window.bounds);
    UIView *targetRoot = (sv.superview && DKDarkScopeForView(sv.superview, NULL) == DKDarkSurfaceScopeProfileSubpage)
        ? sv.superview : sv;
    DKDarkApplySubtree(targetRoot, scope, w > 200.0 ? w : 390.0, 1);
    [CATransaction commit];
}
%end

%hook AWEFeedRootViewController
- (UIStatusBarStyle)preferredStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (DKSideBarMallShouldForceLightStatusBarInWindow(vc.viewIfLoaded.window)) {
        return UIStatusBarStyleLightContent;
    }
    return %orig;
}
- (UIViewController *)childViewControllerForStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (DKSideBarMallShouldForceLightStatusBarInWindow(vc.viewIfLoaded.window)) {
        return nil;
    }
    return %orig;
}
%end

%hook AWENormalModeTabBarController
- (UIStatusBarStyle)preferredStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (DKSideBarMallShouldForceLightStatusBarInWindow(vc.viewIfLoaded.window)) {
        return UIStatusBarStyleLightContent;
    }
    return %orig;
}
- (UIViewController *)childViewControllerForStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (DKSideBarMallShouldForceLightStatusBarInWindow(vc.viewIfLoaded.window)) {
        return nil;
    }
    return %orig;
}
%end

%hook UIViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (DKDarkIsProfileSubpageController(vc)) {
        DKDarkSyncProfileSubpageVC(vc);
    }
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (DKDarkIsProfileSubpageController(vc)) {
        DKDarkSyncProfileSubpageVC(vc);
        DKDarkScheduleCoalescedSync(vc, DKDarkSurfaceScopeProfileSubpage);
    }
}
- (UIStatusBarStyle)preferredStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (DKDarkIsProfileSubpageController(vc) && DKDarkEffectiveForView(vc.viewIfLoaded)) {
        return UIStatusBarStyleLightContent;
    }
    return %orig;
}
%end

%end

%group DKDarkLynxViewLiveHooks
%hook DKDarkLiveLynxViewTarget
- (void)layoutSubviews {
    %orig;
    UIView *lv = (UIView *)self;
    if (!NSThread.isMainThread || !lv.window) return;
    UIViewController *owner = nil;
    DKDarkSurfaceScope scope = DKDarkScopeForView(lv, &owner);
    if (scope == DKDarkSurfaceScopeNone || !DKDarkEffectiveForView(lv)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat w = (scope == DKDarkSurfaceScopeSideBar && owner.isViewLoaded)
        ? DKDarkResolveDrawerContainerWidth(owner.view)
        : CGRectGetWidth(lv.window.bounds);
    DKDarkApplySubtree(lv, scope, w, 2);
    [CATransaction commit];
}
- (void)didAddSubview:(UIView *)subview {
    %orig(subview);
    UIView *lv = (UIView *)self;
    if (!NSThread.isMainThread || !subview || !lv.window) return;
    UIViewController *owner = nil;
    DKDarkSurfaceScope scope = DKDarkScopeForView(lv, &owner);
    if (scope == DKDarkSurfaceScopeNone || !DKDarkEffectiveForView(lv)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat w = (scope == DKDarkSurfaceScopeSideBar && owner.isViewLoaded)
        ? DKDarkResolveDrawerContainerWidth(owner.view)
        : CGRectGetWidth(lv.window.bounds);
    DKDarkApplySubtree(subview, scope, w, 3);
    [CATransaction commit];
}
%end
%end

%group DKDarkLynxLayerLiveHooks
%hook DKDarkLiveLynxLayerTarget
- (void)setContents:(id)contents {
    if (NSThread.isMainThread && !gDKDarkWritingLayerContents && contents) {
        CALayer *layer = (CALayer *)self;
        id del = layer.delegate;
        if (del && ((!gDKLynxTextViewCls || [del isKindOfClass:gDKLynxTextViewCls])
                    || [NSStringFromClass([del class]) containsString:@"LynxText"])) {
            UIView *view = [del isKindOfClass:UIView.class] ? (UIView *)del : nil;
            if (view.window && DKDarkScopeForView(view, NULL) != DKDarkSurfaceScopeNone
                && DKDarkEffectiveForView(view)
                && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID()) {
                id prevOrig = objc_getAssociatedObject(layer, &kDKDarkOrigLayerContentsKey);
                id prevMapped = objc_getAssociatedObject(layer, &kDKDarkAppliedLayerContentsKey);
                if (prevOrig && prevMapped && prevOrig == contents) {
                    %orig(prevMapped);
                    return;
                }
                CGImageRef mapped = DKDarkCreateRemappedGlyphCGImage((__bridge CGImageRef)contents);
                if (mapped) {
                    id boxed = (__bridge_transfer id)mapped;
                    objc_setAssociatedObject(layer, &kDKDarkOrigLayerContentsKey, contents, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(layer, &kDKDarkAppliedLayerContentsKey, boxed, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    DKDarkTrackLayer(layer);
                    %orig(boxed);
                    return;
                }
            }
        }
    }
    %orig(contents);
}
%end
%end

%group DKProfileSubpageDarkFavVCHooks
%hook DKProfileFavVCHookTarget
- (void)viewDidLoad {
    %orig;
    DKDarkSyncProfileSubpageVC((UIViewController *)self);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKDarkSyncProfileSubpageVC((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKDarkSyncProfileSubpageVC(vc);
    DKDarkScheduleCoalescedSync(vc, DKDarkSurfaceScopeProfileSubpage);
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (DKDarkEffectiveForView(vc.viewIfLoaded)) {
        DKDarkScheduleCoalescedSync(vc, DKDarkSurfaceScopeProfileSubpage);
    }
}
%end
%end

%group DKProfileSubpageDarkLynxVCHooks
%hook DKProfileLynxVCHookTarget
- (void)viewDidLoad {
    %orig;
    DKDarkSyncProfileSubpageVC((UIViewController *)self);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKDarkSyncProfileSubpageVC((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKDarkSyncProfileSubpageVC(vc);
    DKDarkScheduleCoalescedSync(vc, DKDarkSurfaceScopeProfileSubpage);
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (DKDarkEffectiveForView(vc.viewIfLoaded)) {
        DKDarkScheduleCoalescedSync(vc, DKDarkSurfaceScopeProfileSubpage);
    }
}
%end
%end

%group DKSettingsDarkVCHooks
%hook DKSettingsBaseVCHookTarget
- (UIStatusBarStyle)preferredStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (DKDarkEffectiveForView(vc.viewIfLoaded)) return UIStatusBarStyleLightContent;
    return %orig;
}
- (UIViewController *)childViewControllerForStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (DKDarkEffectiveForView(vc.viewIfLoaded)) return nil;
    return %orig;
}
- (void)viewDidLoad {
    %orig;
    DKDarkSyncSettingsVC((UIViewController *)self);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKDarkSyncSettingsVC((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKDarkSyncSettingsVC(vc);
    DKDarkScheduleCoalescedSync(vc, DKDarkSurfaceScopeSettings);
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (DKDarkEffectiveForView(vc.viewIfLoaded)) {
        DKDarkScheduleCoalescedSync(vc, DKDarkSurfaceScopeSettings);
    }
}
%end
%end

%group DKSettingsThemeReloadHooks
%hook DKSettingsThemeReloadTarget
- (void)awe_themeReload {
    %orig;
    DKDarkSyncSettingsVC((UIViewController *)self);
}
%end
%end

static void DKDarkApplySettingsCell(UIView *cell) {
    if (!cell || !DKDarkEffectiveForView(cell)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat w = cell.window ? CGRectGetWidth(cell.window.bounds) : CGRectGetWidth(UIScreen.mainScreen.bounds);
    DKDarkApplySubtree(cell, DKDarkSurfaceScopeSettings, w > 200.0 ? w : 390.0, 2);
    [CATransaction commit];
}

%group DKSettingsCellDarkHooks
%hook DKSettingsCellHookTarget
- (void)setItemModel:(id)model {
    %orig;
    DKDarkApplySettingsCell((UIView *)self);
}
- (void)updateSubviewsColor {
    %orig;
    DKDarkApplySettingsCell((UIView *)self);
}
- (void)updateSubviewsAfterLayout {
    %orig;
    DKDarkApplySettingsCell((UIView *)self);
}
%end
%end

%group DKSettingsCellThemeReloadHooks
%hook DKSettingsCellThemeReloadTarget
- (void)awe_themeReload {
    %orig;
    DKDarkApplySettingsCell((UIView *)self);
}
%end
%end

%ctor {
    Class sideBarVCCls = NSClassFromString(@"AWELeftSideBarViewController");
    if (sideBarVCCls) {
        %init(DKSideBarDarkVCHooks, DKSideBarVCHookTarget = sideBarVCCls);
        if (class_getInstanceMethod(sideBarVCCls, @selector(themeStyleDidChange:))) {
            %init(DKSideBarDarkThemeCallbackHooks, DKSideBarThemeMethodTarget = sideBarVCCls);
        }
    }
    Class sideBarNavCls = NSClassFromString(@"AWELeftSideBarNavigationController");
    if (sideBarNavCls) {
        %init(DKSideBarDarkNavHooks, DKSideBarNavHookTarget = sideBarNavCls);
    }
    if (NSClassFromString(@"AWEECMallBaseViewController")) {
        %init(DKMallDarkBaseVCHooks);
    }
    Class mallCoreCls = NSClassFromString(@"IESECMallCoreViewController");
    if (mallCoreCls) {
        %init(DKMallDarkCoreVCHooks, DKMallCoreVCHookTarget = mallCoreCls);
    }
    Class mallBgCls = NSClassFromString(@"IESECMallBackgroundView") ?: NSClassFromString(@"IESECMallGradientBackgroundView");
    if (mallBgCls) {
        %init(DKMallBgViewDarkHooks, DKMallBgViewHookTarget = mallBgCls);
    }
    Class mallSearchCardCls = NSClassFromString(@"IESECMallCoreSearchCardNode");
    if (mallSearchCardCls) {
        %init(DKMallSearchCardDarkHooks, DKMallSearchCardHookTarget = mallSearchCardCls);
    }
    Class sliceXCls = NSClassFromString(@"IESECSliceXContainerView");
    if (sliceXCls) {
        %init(DKMallSliceXDarkHooks, DKMallSliceXViewHookTarget = sliceXCls);
    }
    %init(DKDarkSharedCellAndStatusBarHooks);

    Class lynxViewCls = NSClassFromString(@"LynxView");
    if (lynxViewCls) {
        %init(DKDarkLynxViewLiveHooks, DKDarkLiveLynxViewTarget = lynxViewCls);
    }
    gDKLynxTextViewCls = NSClassFromString(@"LynxTextView");
    Class targetLynxLayerCls = NSClassFromString(@"LynxLayer");
    if (!targetLynxLayerCls && gDKLynxTextViewCls && [gDKLynxTextViewCls respondsToSelector:@selector(layerClass)]) {
        Class candidate = [gDKLynxTextViewCls layerClass];
        if (candidate && candidate != CALayer.class) {
            targetLynxLayerCls = candidate;
        }
    }
    if (targetLynxLayerCls) {
        %init(DKDarkLynxLayerLiveHooks, DKDarkLiveLynxLayerTarget = targetLynxLayerCls);
    }

    Class profileFavCls = NSClassFromString(@"AWEFavoriteV2ViewController_New")
        ?: NSClassFromString(@"AWEFavoriteV2ViewController");
    if (profileFavCls) {
        %init(DKProfileSubpageDarkFavVCHooks, DKProfileFavVCHookTarget = profileFavCls);
    }
    Class profileLynxCls = NSClassFromString(@"AWEProfileLynxViewController");
    if (profileLynxCls) {
        %init(DKProfileSubpageDarkLynxVCHooks, DKProfileLynxVCHookTarget = profileLynxCls);
    }
    Class settingsBaseCls = NSClassFromString(@"AWESettingBaseViewController");
    if (settingsBaseCls) {
        %init(DKSettingsDarkVCHooks, DKSettingsBaseVCHookTarget = settingsBaseCls);
        if (class_getInstanceMethod(settingsBaseCls, @selector(awe_themeReload))) {
            %init(DKSettingsThemeReloadHooks, DKSettingsThemeReloadTarget = settingsBaseCls);
        }
    }
    Class settingsCellCls = NSClassFromString(@"AWESettingsTableViewCell");
    if (settingsCellCls) {
        %init(DKSettingsCellDarkHooks, DKSettingsCellHookTarget = settingsCellCls);
        if (class_getInstanceMethod(settingsCellCls, @selector(awe_themeReload))) {
            %init(DKSettingsCellThemeReloadHooks, DKSettingsCellThemeReloadTarget = settingsCellCls);
        }
    }
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillEnterForegroundNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *note) {
        DKSideBarMallDarkThemeRefresh();
    }];
}
