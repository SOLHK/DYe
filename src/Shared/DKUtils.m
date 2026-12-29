//
//  DKUtils.m
//  作为普通 .m 编译一次、被各功能文件链接复用。
//

#import "DKUtils.h"
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DouyinHeaders.h"

#import <objc/message.h>
#import <objc/runtime.h>
#import <stdatomic.h>

NSString *const DKPluginAppearanceDidChangeNotification = @"DKPluginAppearanceDidChangeNotification";

// 布局、滚动和交互在一帧内反复读取同一批值。只缓存主线程实际使用的标量，
// BOOL 和整数仍走各自的系统转换，不复制宿主的偏好字典，也不拦截任何写入。
static atomic_ulong gDKPrefGeneration;
static unsigned long gDKPrefReadGeneration;
static NSMutableDictionary<NSString *, NSNumber *> *gDKBoolPrefs, *gDKIntegerPrefs;
static NSMutableDictionary<NSString *, id> *gDKFractionPrefs;

void DKInvalidatePreferences(void) {
    // NSUserDefaults 的通知可能在写入线程上发出，跨线程只传递失效标记。
    atomic_fetch_add_explicit(&gDKPrefGeneration, 1, memory_order_release);
}

static void DKPreparePreferenceReads(void) {
    if (!gDKBoolPrefs) {
        gDKBoolPrefs = [NSMutableDictionary dictionary];
        gDKIntegerPrefs = [NSMutableDictionary dictionary];
        gDKFractionPrefs = [NSMutableDictionary dictionary];
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        void (^invalidate)(NSNotification *) = ^(__unused NSNotification *note) {
            DKInvalidatePreferences();
        };
        [center addObserverForName:NSUserDefaultsDidChangeNotification
                           object:NSUserDefaults.standardUserDefaults queue:nil usingBlock:invalidate];
        [center addObserverForName:UIApplicationWillEnterForegroundNotification
                           object:nil queue:nil usingBlock:invalidate];
    }
    unsigned long generation = atomic_load_explicit(&gDKPrefGeneration, memory_order_acquire);
    if (generation == gDKPrefReadGeneration) return;
    [gDKBoolPrefs removeAllObjects];
    [gDKIntegerPrefs removeAllObjects];
    [gDKFractionPrefs removeAllObjects];
    gDKPrefReadGeneration = generation;
}

BOOL DKPrefBool(NSString *key) {
    if (!DKGlassOSAvailable() && DKGlassIsGatedKey(key)) return NO;
    if (!NSThread.isMainThread) return [NSUserDefaults.standardUserDefaults boolForKey:key];
    DKPreparePreferenceReads();
    NSNumber *cached = gDKBoolPrefs[key];
    if (cached) return cached.boolValue;
    BOOL value = [NSUserDefaults.standardUserDefaults boolForKey:key];
    gDKBoolPrefs[key] = @(value);
    return value;
}

NSInteger DKPrefInteger(NSString *key) {
    if (!DKGlassOSAvailable() && DKGlassIsGatedKey(key)) return 0;
    if (!NSThread.isMainThread) return [NSUserDefaults.standardUserDefaults integerForKey:key];
    DKPreparePreferenceReads();
    NSNumber *cached = gDKIntegerPrefs[key];
    if (cached) return cached.integerValue;
    NSInteger value = [NSUserDefaults.standardUserDefaults integerForKey:key];
    gDKIntegerPrefs[key] = @(value);
    return value;
}

DKDisplayMode DKPrefDisplayMode(NSString *key) {
    NSInteger value = DKPrefInteger(key);
    return (value == DKDisplayModeHide || value == DKDisplayModeRemove) ? (DKDisplayMode)value : DKDisplayModeShow;
}

CGFloat DKPrefFraction(NSString *key, NSInteger defaultPercent) {
    // 缓存百分比本身，缺省值由每个调用方决定。未设置与显式 0 不能混用。
    BOOL main = NSThread.isMainThread;
    if (main) DKPreparePreferenceReads();
    id raw = main ? gDKFractionPrefs[key] : nil;
    if (!raw) {
        id stored = [NSUserDefaults.standardUserDefaults objectForKey:key];
        raw = [stored respondsToSelector:@selector(integerValue)] ? @([stored integerValue]) : NSNull.null;
        if (main) gDKFractionPrefs[key] = raw;
    }
    NSInteger percent = raw == NSNull.null ? defaultPercent : [raw integerValue];
    return MIN(100, MAX(0, percent)) / 100.0;
}

BOOL DKAudioSamplingWanted(void) {
    return DKPrefInteger(DKKeyAudioVizPosition) != 0
        || (DKPrefBool(DKKeyDebugInspectorEnabled) && DKPrefBool(DKKeyDebugAudioProbeEnabled));
}

#pragma mark - 全局深浅色外观解析

BOOL DKAppearanceFollowsDouyin(void) {
    return DKPrefInteger(DKKeyAppearanceFollowMode) == DKAppearanceFollowDouyin;
}

// Lynx、媒体等后台线程会读取外观。仅由主线程解析 UIKit 场景，后台只读最近的快照。
static atomic_int gDKSystemStyle = UIUserInterfaceStyleUnspecified;
static atomic_int gDKDouyinStyle = UIUserInterfaceStyleUnspecified;

UIUserInterfaceStyle DKSystemInterfaceStyle(UIView *refView) {
    if (!NSThread.isMainThread) return (UIUserInterfaceStyle)atomic_load(&gDKSystemStyle);
    UIWindowScene *scene = refView.window.windowScene;
    if (!scene) {
        UIWindowScene *inactiveFallback = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if (![s isKindOfClass:UIWindowScene.class]) continue;
            UIWindowScene *ws = (UIWindowScene *)s;
            if (ws.activationState == UISceneActivationStateForegroundActive) {
                scene = ws;
                break;
            }
            if (!inactiveFallback && ws.activationState == UISceneActivationStateForegroundInactive) {
                inactiveFallback = ws;
            }
        }
        if (!scene) scene = inactiveFallback;
    }
    UIUserInterfaceStyle style = scene ? scene.traitCollection.userInterfaceStyle : UIUserInterfaceStyleUnspecified;
    if (style == UIUserInterfaceStyleUnspecified) {
        style = UIScreen.mainScreen.traitCollection.userInterfaceStyle;
    }
    style = style == UIUserInterfaceStyleDark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    atomic_store(&gDKSystemStyle, (int)style);
    return style;
}

static __thread int sDKBypassDouyinThemeDepth = 0;

BOOL DKBypassDouyinThemeOverride(void) {
    return sDKBypassDouyinThemeDepth > 0;
}

void DKSetBypassDouyinThemeOverride(BOOL bypass) {
    if (bypass) {
        sDKBypassDouyinThemeDepth++;
    } else if (sDKBypassDouyinThemeDepth > 0) {
        sDKBypassDouyinThemeDepth--;
    }
}

static UIUserInterfaceStyle DKReadDouyinStyle(UIView *refView) {
    DKSetBypassDouyinThemeOverride(YES);
    @try {
        Class cls = NSClassFromString(@"AWEUIThemeManager");
        if (cls) {
            SEL sharedSel = NSSelectorFromString(@"sharedInstance");
            SEL lightSel = NSSelectorFromString(@"isLightTheme");
            if ([cls respondsToSelector:sharedSel]) {
                id mgr = ((id (*)(id, SEL))objc_msgSend)(cls, sharedSel);
                if (mgr && [mgr respondsToSelector:lightSel]) {
                    BOOL isLight = ((BOOL (*)(id, SEL))objc_msgSend)(mgr, lightSel);
                    return isLight ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
                }
            }
            if ([cls respondsToSelector:lightSel]) {
                BOOL isLight = ((BOOL (*)(id, SEL))objc_msgSend)(cls, lightSel);
                return isLight ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
            }
        }
    } @catch (__unused NSException *e) {
    } @finally {
        DKSetBypassDouyinThemeOverride(NO);
    }
    return DKSystemInterfaceStyle(refView);
}

UIUserInterfaceStyle DKDouyinInterfaceStyle(UIView *refView) {
    if (!NSThread.isMainThread) return (UIUserInterfaceStyle)atomic_load(&gDKDouyinStyle);
    UIUserInterfaceStyle style = DKReadDouyinStyle(refView);
    atomic_store(&gDKDouyinStyle, (int)style);
    return style;
}

UIUserInterfaceStyle DKPluginInterfaceStyle(UIView *refView) {
    return DKAppearanceFollowsDouyin() ? DKDouyinInterfaceStyle(refView) : DKSystemInterfaceStyle(refView);
}

static BOOL gDKAppearanceBroadcastPending = NO;

void DKNotifyPluginAppearanceDidChange(void) {
    void (^schedule)(void) = ^{
        if (gDKAppearanceBroadcastPending) return;
        gDKAppearanceBroadcastPending = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            // 同步观察者触发的 awe_themeReload 属于同一次外观更新，不能再排下一轮。
            @try {
                DKSystemInterfaceStyle(nil);
                if (DKAppearanceFollowsDouyin()) DKDouyinInterfaceStyle(nil);
                [NSNotificationCenter.defaultCenter postNotificationName:DKPluginAppearanceDidChangeNotification
                                                                  object:nil];
            } @finally {
                gDKAppearanceBroadcastPending = NO;
            }
        });
    };
    if (NSThread.isMainThread) schedule();
    else dispatch_async(dispatch_get_main_queue(), schedule);
}

#pragma mark - 控制器查找

UIViewController *DKPlayInteractionControllerForView(UIView *view) {
    static Class interactionClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ interactionClass = NSClassFromString(@"AWEPlayInteractionViewController"); });
    if (!interactionClass) return nil;
    for (UIResponder *responder = view.nextResponder; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:interactionClass]) return (UIViewController *)responder;
    }
    return nil;
}

static UIViewController *DKSearchChildController(UIViewController *controller, NSString *className, NSUInteger depth) {
    if (!controller || depth > 12) return nil;
    for (UIViewController *child in controller.childViewControllers) {
        if ([NSStringFromClass(child.class) isEqualToString:className]) return child;
        UIViewController *match = DKSearchChildController(child, className, depth + 1);
        if (match) return match;
    }
    return nil;
}

UIViewController *DKChildControllerNamed(UIViewController *controller, NSString *className) {
    return DKSearchChildController(controller, className, 0);
}

#pragma mark - 颜色

BOOL DKColorIsOpaqueBlack(UIColor *color) {
    if (!color) return NO;

    CGFloat red = 0.0;
    CGFloat green = 0.0;
    CGFloat blue = 0.0;
    CGFloat alpha = 0.0;
    if ([color getRed:&red green:&green blue:&blue alpha:&alpha]) {
        return red <= 0.02 && green <= 0.02 && blue <= 0.02 && alpha >= 0.98;
    }

    CGFloat white = 0.0;
    if ([color getWhite:&white alpha:&alpha]) {
        return white <= 0.02 && alpha >= 0.98;
    }
    return NO;
}

#pragma mark - 液态玻璃染色

// 深色档的黑色染色强度：实测评论面板亮度比 0.90、底栏 platter 中位亮度 136.6 → 99.8，
// 两处都明确是深色玻璃且背后细节完整。
static const CGFloat kDKGlassDarkTintAlpha = 0.30;

UIColor *DKGlassTintForStyle(UIUserInterfaceStyle style) {
    if (style != UIUserInterfaceStyleDark) return nil;
    return [UIColor colorWithWhite:0.0 alpha:kDKGlassDarkTintAlpha];
}

#pragma mark - 玻璃上的文字

// 黑系判据的两个阈值：抖音标题色 #161823 明度 0.137、饱和度 0.37；
// 同处的蓝色 #04498D 明度 0.553、粉色 #FE2C55 明度 0.996，按明度就能分开。
static const CGFloat kDKGlassInkBrightness = 0.35;
static const CGFloat kDKGlassInkSaturation = 0.50;

// 遍历深度：通知横幅最深处是白槽 → 栈 → CommonView → 容器 → 栈 → 栈 → 标题项 → 文字，
// 展开态还会更深，留出余量。
static const NSUInteger kDKGlassInkDepth = 10;

static char kDKInkOriginalKey;
static char kDKInkAppliedKey;

BOOL DKGlassColorIsInk(UIColor *color) {
    if (!color) return NO;

    CGFloat hue = 0.0;
    CGFloat saturation = 0.0;
    CGFloat brightness = 0.0;
    CGFloat alpha = 0.0;
    if (![color getHue:&hue saturation:&saturation brightness:&brightness alpha:&alpha]) {
        CGFloat white = 0.0;
        if (![color getWhite:&white alpha:&alpha]) return NO;
        saturation = 0.0;
        brightness = white;
    }
    return alpha >= 0.5
        && brightness <= kDKGlassInkBrightness
        && saturation <= kDKGlassInkSaturation;
}

// 先按目标外观解析再判定：宿主那个色是静态还是动态都能得到正确结果。
UIColor *DKGlassInkTextColor(UIColor *original, BOOL clear, UIUserInterfaceStyle style) {
    if (!original) return nil;
    UITraitCollection *traits = [UITraitCollection traitCollectionWithUserInterfaceStyle:style];
    UIColor *resolved = [original resolvedColorWithTraitCollection:traits];
    if (!DKGlassColorIsInk(resolved)) return original;
    if (!clear && style != UIUserInterfaceStyleDark) return original;
    return [UIColor colorWithWhite:1.0 alpha:CGColorGetAlpha(resolved.CGColor)];
}

static void DKGlassWalkLabels(UIView *view, NSUInteger depth, void (^block)(UILabel *label)) {
    if (!view || depth > kDKGlassInkDepth) return;
    if ([view isKindOfClass:[UIControl class]]) return;
    if ([view isKindOfClass:[UILabel class]]) block((UILabel *)view);
    for (UIView *child in view.subviews) DKGlassWalkLabels(child, depth + 1, block);
}

void DKGlassApplyInkText(UIView *root, BOOL clear, UIUserInterfaceStyle style) {
    DKGlassWalkLabels(root, 0, ^(UILabel *label) {
        UIColor *current = label.textColor;
        UIColor *original = objc_getAssociatedObject(label, &kDKInkOriginalKey);
        UIColor *applied = objc_getAssociatedObject(label, &kDKInkAppliedKey);
        // 当前色既不是原色也不是我们写进去的，说明宿主改写过，重新记原色。
        if (!original || (![current isEqual:original] && ![current isEqual:applied])) {
            original = current;
            objc_setAssociatedObject(label, &kDKInkOriginalKey,
                                     original, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIColor *want = DKGlassInkTextColor(original, clear, style);
        if (want && ![current isEqual:want]) label.textColor = want;
        objc_setAssociatedObject(label, &kDKInkAppliedKey, want, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    });
}

void DKGlassRestoreInkText(UIView *root) {
    DKGlassWalkLabels(root, 0, ^(UILabel *label) {
        UIColor *original = objc_getAssociatedObject(label, &kDKInkOriginalKey);
        if (!original) return;
        label.textColor = original;
        objc_setAssociatedObject(label, &kDKInkOriginalKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(label, &kDKInkAppliedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    });
}

#pragma mark - Cell 几何

UIView *DKCellContentView(UIView *view) {
    static Class contentCls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ contentCls = NSClassFromString(@"UITableViewCellContentView"); });
    if (!contentCls) return nil;

    for (NSUInteger i = 0; view && i < 12; i++) {
        if ([view isKindOfClass:contentCls]) return view;
        view = view.superview;
    }
    return nil;
}

CGFloat DKFullCellHeight(UIView *view) {
    UIView *contentView = DKCellContentView(view.superview);
    return contentView ? CGRectGetHeight(contentView.bounds) : 0.0;
}
