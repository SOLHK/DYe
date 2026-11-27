//
//  DKGlassTabBar.xm
//  自建 UITabBar（4 个 tab 的玻璃胶囊）+ 右侧独立玻璃圆键（拍摄），顶替抖音自绘底栏。
//  内容全部镜像自抖音自己的按钮：标题、顺序、拍摄图标、未读角标，抖音改什么这里跟着变。
//
//  两条不可回退的结论：
//
//  · 不能复活抖音自带的 AWEFakeTabBar。它与自建 UITabBar 的 appearance、platter 子树、
//    layer 属性完全一致，却只有自建的渲染出玻璃——它自创建起即隐藏，UIKit 从未为它建过
//    玻璃背景层，事后改可见性不会补建。
//
//  · 两块玻璃都做成抖音底栏的【子视图】。父底栏的显隐、透明度、位置、生命周期沿视图树
//    继承。驱动点放在抖音底栏自己的 layoutSubviews，冷启动首帧即可挂上。
//    内容级的 customCoverView 接管另行让位；深浅色跟随见 DKGlassApplyStyle。
//

#import "DKGlassTabBar.h"
#import "DKGlassPadElements.h"
#import "DKDoubleColumnFeed.h"
#import "DKPlaybackClean.h"
#import "DKProgressOffset.h"
#import "DKPlaybackOverlay.h"
#import "DKVideoFullscreen.h"
#import "DKAudioVisualizer.h"
#import "DKPlusIcon.h"
#import "DKTabBarAppearance.h"
#import "DKTabBarBackdrop.h"
#import "DKTabBarCollapse.h"
#import "DKSiriaiDockMotion.h"
#import "DKTabBarPageImmersion.h"
#import "DKTabBarIcons.h"
#import "DKTabBarRemoval.h"
#import "DKTabBarNativeCover.h"
#import "DKFeedCardFit.h"
#import "DouyinHeaders.h"
#import "DKAdjustRange.h"
#import "DKGlassGuard.h"
#import "DKImageOpaque.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

// 依赖的抖音/UIKit 私有符号集中在此，抖音改名时只改这里。
static NSString *const kDKBadgeContainerClass = @"AWENormalModeTabBarBadgeContainerView";
static NSString *const kDKBadgeClass = @"DUXBadge";
// 悬浮胶囊底板：iOS 26 为该类本身，iOS 27 为其子类 _UITabBarItemPlatterView；底板内部的
// ContentView / BadgeContainerView 是嵌套类而非子类，按 isKindOfClass 判定不会误中。
static NSString *const kDKPlatterClass = @"UIKit._UITabBarPlatterView";
static NSString *const kDKTabButtonClass = @"_UITabButton";
static NSString *const kDKPlusClickSelector = @"plusTabBarButtonDidClick:";
static NSString *const kDKTabClickSelector = @"tabBarButtonDidTouchUpInside:gestureRecognizer:";

// 抖音按钮的 type：拍摄入口。它不是页面，不参与 selectedIndex，单独做成右侧圆键。
static const long long kDKPlusButtonType = 2;
// 标题字号。抖音原生底栏是 10pt——那是留给「图标在上、10pt 标签在下」的层叠布局的，
// 标题独占整个按钮后 10pt 会显得空落，故按纯文字胶囊的比例取值。
static const CGFloat kDKTitleFontSize = 15.0;
// 胶囊与拍摄键之间的间距。
static const CGFloat kDKPlusKeyGap = 12.0;
// 拍摄图标在圆键内的四周留白。
static const CGFloat kDKPlusIconInset = 14.0;
// 自定义图标本身就是一枚圆，只留一圈窄边把它嵌进圆键，不需要给字形留呼吸空间。
static const CGFloat kDKPlusIconCustomInset = 7.0;
// 照相机图标（新图标 / 新双色图标）在 62pt 圆键里画 32pt，网格四周已留白。
static const CGFloat kDKPlusIconCameraInset = 15.0;
// 底栏样式「单图标」的图标边长；「图标+文字」为 24pt 图标加 10pt 文字。
static const CGFloat kDKItemIconSide = 26.0;
static const CGFloat kDKItemIconTextSide = 24.0;
// 收缩后未读红点的直径（100% 时），随宿主视图一起缩放。
static const CGFloat kDKCollapseDotSide = 10.0;
// 按系统数字角标与图标的相对位置换算成 10pt 红点，偏移以图标边长为单位。
static const CGPoint kDKCollapseDotIconOffsetRatio = {12.0 / 26.0, -11.0 / 26.0};
static const CGFloat kDKItemIconTextGap = 2.0;
static const CGFloat kDKItemCaptionFontSize = 10.0;
// 标题图的最大宽度：相邻项间距只有 70pt，过宽会压到邻项，超出时缩字。
static const CGFloat kDKTitleMaxWidth = 64.0;
static const CGFloat kDKTitleMinFontSize = 11.0;
// platter 还没建起来时的兜底几何（beta7 实测值），量到真实值后即被取代。
static const CGFloat kDKPlatterFallbackHeight = 62.0;
static const CGFloat kDKPlatterFallbackInset = 21.0;
// 胶囊里每颗 _UITabButton 的宽与首颗距胶囊左缘的距离（0.6.1-beta1 实测值），用法同上。
static const CGFloat kDKTabButtonFallbackWidth = 94.0;
static const CGFloat kDKTabButtonFallbackPad = 4.0;
static const CGFloat kDKFeedCompactWidth = 0.81;
static const CGFloat kDKFeedCompactHeight = 0.80;
static const CGFloat kDKFeedLandingRange = 0.12;

#pragma mark - 状态

static UITabBar *gBar = nil;
static id gProxy = nil;
// 动态收缩开启时持有 gBar：系统的收缩形变只对控制器管理的 UITabBar 生效。关闭时为 nil。
// 控制器不进抖音的控制器层级，只把 view 挂进抖音底栏，几何改写到 view 上。
static UITabBarController *gBarHost = nil;
static DKTabBarCollapseSide gHostSide = DKTabBarCollapseSideOff;
static BOOL gCollapsed = NO;
static BOOL gFeedCompact = NO;
static __weak UIViewController *gFeedSelectedTab = nil;
static CGFloat gFeedProgress = 0.0;
static BOOL gFeedFollowing = NO;
static BOOL gSiriaiHidesLine = NO;
static BOOL gSiriaiFadingLine = NO;
static NSUInteger gSiriaiFadeGeneration = 0;
static CALayer *gSiriaiMinimumFill = nil;
static CGFloat gSiriaiOpeningMaterial = 1.0;
static CGFloat gFeedDragTarget = 0.0;
static BOOL gFeedDirectTracking = NO;
static CGFloat gFeedLastDragDelta = 0.0;
static NSInteger gFeedDragReversals = 0;
static CFTimeInterval gFeedLastDragTime = 0.0;
static CFTimeInterval gFeedPreviousInputInterval = 0.0;
static CFTimeInterval gFeedInputTimeLeft = 0.0;
static CGFloat gFeedSampleProgress = 0.0;
static DKFeedReleaseMotion gFeedReleaseMotion;
static CFTimeInterval gFeedReleaseElapsed = 0.0;
static CGFloat gFeedElasticExtent = 0.0;
static CFTimeInterval gFeedLastFrame = 0.0;
static CGFloat gFeedDragVelocity = 0.0;
static CGFloat gFeedOvertravel = 0.0;
static NSInteger gFeedLastEndpoint = 0;
static CGFloat gFeedLandingFrom = 0.0;
static CFTimeInterval gFeedLandingBegan = 0.0;
static CGFloat gSiriaiMaterialStart = 1.0;
static CFTimeInterval gSiriaiMaterialBegan = 0.0;
static CADisplayLink *gFeedDisplayLink = nil;
static CGRect gFeedCapsuleAtRest;
static CGRect gFeedCameraAtRest;
static CGPoint gFeedHostAtRest;
static CGFloat gFeedBaseScale;
static CGFloat gFeedCompactCapsuleWidth;
// 收缩底板及其在 UITabBar 内的位置，由 DKGlassPlaceCollapsePlatter 算出。
static __weak UIView *gCollapsePlatter = nil;
static CGRect gCollapseFrame = {{0.0, 0.0}, {0.0, 0.0}};
static UIView *gCollapseDot = nil;
// 每个 item 对应的 tab 序号（validIndex）。与 items 同序等长。
static NSArray<NSNumber *> *gItemKinds = nil;
// 每个 item 对应的抖音按钮，转发点击与读取角标都用它。与 items 同序等长。
static NSArray *gItemButtons = nil;
// 每个 item 的抖音 tabID（取不到为 NSNull），按样式出图用。与 items 同序等长。
static NSArray *gItemTabIDs = nil;
// 上次构建 items 用的签名，变了才重建，避免每次布局都换 items。
static NSString *gSignature = nil;
// 最近一次见到的抖音底栏，供开关变化时立即生效。
static __weak AWENormalModeTabBar *gDouyinBar = nil;
// 原生业务覆盖层接管底栏时，两块自建玻璃一起让位，不改原生按钮或覆盖层的状态。
static BOOL gNativeCoverActive = NO;
static __weak UIView *gCapsuleBar = nil;
static CGRect gCapsuleFrame;
// 已挂上深浅色监听的场景，避免重复注册。
static __weak UIWindowScene *gObservedScene = nil;

// 拍摄圆键及其内容。
static UIVisualEffectView *gPlusKey = nil;
static UIImageView *gPlusIcon = nil;
// 新双色图标的青红层，垫在 gPlusIcon 下面；其他样式隐藏。
static UIImageView *gPlusAccent = nil;
// 上次出图时的拍摄样式，样式变了要重新取图与着色。
static DKPlusStyle gPlusStyleApplied = DKPlusStyleDefault;
static UIButton *gPlusHit = nil;
// 抖音的拍摄按钮；被其他插件移除时为 nil，圆键随之隐藏。
static __weak UIView *gPlusButton = nil;
// 上次裁过的图标源图，按指针比对，变了才重裁。
static UIImage *gPlusSourceIcon = nil;

UITabBar *DKGlassTabBarCurrent(void) {
    return gBar;
}

static UIView *DKGlassHostView(void) {
    return gBarHost ? gBarHost.view : gBar;
}

UIView *DKGlassBarHostCurrent(void) {
    return DKGlassHostView();
}

UIVisualEffectView *DKGlassPlusKeyCurrent(void) {
    return gPlusKey;
}

// 每次布局由 DKGlassLayoutGlass 刷新。弱引用：UIKit 换掉 platter 时这里自动变 nil。
static __weak UIView *gPlatter = nil;

UIView *DKGlassPlatterCurrent(void) {
    return (gCollapsed || gNativeCoverActive || (gHostSide == DKTabBarCollapseSideSiriai && gBar.accessibilityElementsHidden)) ? nil : gPlatter;
}

#pragma mark - 小工具

static id DKGlassValue(id object, NSString *key) {
    if (!object || key.length == 0) return nil;
    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

// 原生 cover 的独立 UIKit helper 只处理自建视图的显隐与层级，不接管原生行为。
static void DKGlassSyncNativeCover(AWENormalModeTabBar *bar) {
    if (!gBar || bar != gDouyinBar) return;
    BOOL active = DKTabBarNativeCoverApply(bar, DKGlassHostView(), gPlusKey, gPlusButton != nil);
    BOOL changed = gNativeCoverActive != active;
    gNativeCoverActive = active;
    if (changed) {
        if (active && DKTabBarCollapseUsesFeedMotion(gHostSide)) {
            DKTabBarCollapseResetFeedGesture();
            DKGlassTabBarSetFeedCompact(NO, NO);
        }
        DKAudioVisualizerLayout(bar);
        // 栏目和进度条按可见主胶囊对齐，原生接管期间不再使用玻璃几何。
        dispatch_async(dispatch_get_main_queue(), ^{ DKProgressOffsetRefresh(); DKPlaybackCleanRefresh(); });
    }
}

static void DKGlassNativeCoverDidChange(AWENormalModeTabBar *bar) {
    if (!gBar || bar != gDouyinBar) return;
    DKGlassSyncNativeCover(bar);
    DKTabBarNativeCoverOrder(bar, DKGlassHostView(), gPlusKey);
    DKTabBarNativeCoverObserveTransitions(bar, ^(UIView *current) {
        DKGlassSyncNativeCover((AWENormalModeTabBar *)current);
    });
}

static NSString *DKGlassButtonTitle(id button) {
    id inner = DKGlassValue(button, @"innerView");
    NSString *text = DKGlassValue(DKGlassValue(inner, @"label"), @"text");
    if (text.length > 0) return text;

    NSString *current = DKGlassValue(inner, @"currentTitleText");
    if (current.length > 0) return current;

    NSString *label = [button isKindOfClass:UIView.class] ? [(UIView *)button accessibilityLabel] : nil;
    return label.length > 0 ? label : nil;
}

static UITabBarController *DKGlassControllerForView(UIView *view) {
    for (UIResponder *responder = view.nextResponder; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:UITabBarController.class]) return (UITabBarController *)responder;
    }
    return nil;
}

static CGRect DKGlassWindowFrame(UIViewController *page, CGRect localFrame) {
    UIView *bar = gCapsuleBar;
    UIWindow *window = page.viewIfLoaded.window;
    if (gNativeCoverActive || !window || window != bar.window || CGRectIsEmpty(localFrame)) return CGRectNull;
    for (UIView *view = bar; view && view != window; view = view.superview) {
        if (view.hidden || view.alpha <= 0.01) return CGRectNull;
    }
    UITabBarController *owner = DKGlassControllerForView(bar);
    for (UIViewController *child = page; child.parentViewController; child = child.parentViewController) {
        UIViewController *parent = child.parentViewController;
        if ([parent isKindOfClass:UINavigationController.class]
            && ((UINavigationController *)parent).viewControllers.firstObject != child) break;
        if (parent == owner) {
            if (child != owner.selectedViewController) break;
            CGRect frame = [window convertRect:localFrame fromView:bar];
            return CGRectIntersectsRect(frame, window.bounds) ? frame : CGRectNull;
        }
    }
    return CGRectNull;
}

CGRect DKGlassTabBarMainCapsuleFrame(UIViewController *page) {
    if (gHostSide == DKTabBarCollapseSideSiriai && gBar.accessibilityElementsHidden) return CGRectNull;
    return DKGlassWindowFrame(page, gCapsuleFrame);
}

CGRect DKGlassTabBarMainRestFrame(UIViewController *page) {
    if (!DKTabBarCollapseUsesFeedMotion(gHostSide) || CGRectIsEmpty(gFeedCapsuleAtRest)) return CGRectNull;
    CGRect rest = gFeedCapsuleAtRest;
    if (!CGRectIsEmpty(gFeedCameraAtRest)) rest = CGRectUnion(rest, gFeedCameraAtRest);
    return DKGlassWindowFrame(page, rest);
}

#pragma mark - 开关

static BOOL DKGlassTabBarEnabled(void) {
    return DKGlassOSAvailable() && DKPrefBool(DKKeyGlassTabBar);
}

BOOL DKGlassTabBarActive(void) {
    return DKGlassTabBarEnabled();
}

static BOOL DKGlassTabBarUsesClear(void) {
    return DKGlassOSAvailable() && DKPrefBool(DKKeyGlassTabBarClear);
}

// 尺寸设置的生效比例。扩展范围下限为 0，而缩放为 0 的变换不可逆，按 1% 计。
static CGFloat DKGlassSizeFactor(NSString *key) {
    return MAX(DKAdjustValue(key), 1) / 100.0;
}

#pragma mark - 材质

// 胶囊与拍摄圆键共用。档位跟「清透玻璃」开关走：关＝系统默认磨砂，开＝Clear。
//
// 深色档两种材质认的不是同一条：Clear 对 overrideUserInterfaceStyle 不敏感、只认染色
// （实测中位亮度 136.6 → 99.8；改用 override 是 157.9，等于没压暗），Regular 归 override 管，
// 再叠一层染色会压暗两次。所以染色只给 Clear。
static UIGlassEffect *DKGlassMakeGlassEffect(UIUserInterfaceStyle style, BOOL interactive)
    API_AVAILABLE(ios(26.0)) {
    BOOL clear = DKGlassTabBarUsesClear();
    UIGlassEffect *effect = [UIGlassEffect effectWithStyle:
        clear ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
    if (clear) effect.tintColor = DKGlassTintForStyle(style);
    effect.interactive = interactive;
    return effect;
}

UIGlassEffect *DKGlassTabBarMakeEffect(UIUserInterfaceStyle style, BOOL interactive) {
    return DKGlassMakeGlassEffect(style, interactive);
}

// 悬浮胶囊的材质由底板（platter）自己持有的 glassEffect 决定——
// UITabBarAppearance.backgroundEffect 是悬浮布局之前的旧 API，floating provider 根本不读它
// （实测出厂态 / Regular / Clear 三者渲染逐像素相同，均为 9.x% 细节保留）。改写这个属性才
// 拿得到清透，且原生透镜、长按拖动、角标完全不受影响：细节保留 5.9% → 26.8%，
// 与自建 Clear（31.4%）、Apple 的 clearGlassButtonConfiguration（29.8%）同档。
//
// 两条纪律：
// · glassEffect 是 UIKit 内部属性，iOS 大版本可能改名。首次读不到就永久放弃，此后整段不进入
//   （逐帧路径上反复 @try/@catch 既慢又吵），底栏保持系统默认磨砂，功能不受影响。
// · 只还原自己改过的：首次接管前把原厂那只存在 platter 上，关开关时原样放回。
//
// 接管状态记在 platter 自己身上，不比较材质对象：glassEffect 是 copy 属性，回读的副本既不是
// 同一只、也不携带档位（实测副本之间 isEqual 为指针比较；写入 Clear 后回读 style 仍为 0）。
// 读回值只用来取 interactive 和留作还原快照，「装过没有」由已装档位这条记录回答。
static NSString *const kDKPlatterGlassKey = @"glassEffect";
static char kDKPlatterOriginalGlassKey;     // 首次接管前的原厂材质（可能 NSNull）
static char kDKPlatterAppliedStyleKey;      // 已装上的深浅档位；存在即本进程接管过这只 platter
static BOOL gPlatterGlassProbed = NO;
static BOOL gPlatterGlassSupported = NO;

static BOOL DKGlassApplyPlatterGlass(UIView *platter, UIUserInterfaceStyle style)
    API_AVAILABLE(ios(26.0)) {
    if (!platter) return NO;
    NSNumber *applied = objc_getAssociatedObject(platter, &kDKPlatterAppliedStyleKey);

    if (!DKGlassTabBarUsesClear()) {
        if (!applied) return NO;                    // 没接管过，无需还原
        id original = objc_getAssociatedObject(platter, &kDKPlatterOriginalGlassKey);
        @try {
            [platter setValue:(original == NSNull.null ? nil : original)
                       forKey:kDKPlatterGlassKey];
        } @catch (__unused NSException *exception) {}
        objc_setAssociatedObject(platter, &kDKPlatterAppliedStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(platter, &kDKPlatterOriginalGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [platter setNeedsLayout];
        return YES;
    }

    // 同一只 platter 上已装同档就不再写：每写一次系统都要重建一次材质。
    if (applied && applied.integerValue == (NSInteger)style) return NO;
    if (gPlatterGlassProbed && !gPlatterGlassSupported) return NO;

    id current = nil;
    @try {
        current = [platter valueForKey:kDKPlatterGlassKey];
    } @catch (__unused NSException *exception) {
        gPlatterGlassProbed = YES;      // 属性不在，永久放弃
        gPlatterGlassSupported = NO;
        return NO;
    }
    gPlatterGlassProbed = YES;
    gPlatterGlassSupported = YES;

    if (!objc_getAssociatedObject(platter, &kDKPlatterOriginalGlassKey)) {
        objc_setAssociatedObject(platter, &kDKPlatterOriginalGlassKey, current ?: NSNull.null,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    // interactive 照抄现有那只。UIKit 给 platter 的原厂配置就是 interactive=YES，整块胶囊的
    // 按压/触摸/高亮动效全从它来；写死 NO 会把这些动效一并抹掉（beta23 踩过）。
    BOOL interactive = [current isKindOfClass:UIGlassEffect.class]
        ? ((UIGlassEffect *)current).interactive : YES;
    @try {
        [platter setValue:DKGlassMakeGlassEffect(style, interactive) forKey:kDKPlatterGlassKey];
    } @catch (__unused NSException *exception) {
        gPlatterGlassSupported = NO;
        return NO;
    }
    objc_setAssociatedObject(platter, &kDKPlatterAppliedStyleKey, @(style), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [platter setNeedsLayout];
    return YES;
}

NSString *DKGlassPlatterGlassStatus(void) {
    UIView *platter = gPlatter;
    if (!platter) return @"未尝试（platter 尚未建立）";
    if (gPlatterGlassProbed && !gPlatterGlassSupported) return @"属性不存在，已放弃——保持系统默认磨砂";
    NSNumber *applied = objc_getAssociatedObject(platter, &kDKPlatterAppliedStyleKey);
    if (!applied) {
        return DKGlassTabBarUsesClear() ? @"清透开关开启但尚未装上，下一次布局补"
                                        : @"清透开关关闭 · 系统默认磨砂";
    }
    UIUserInterfaceStyle style = (UIUserInterfaceStyle)applied.integerValue;
    UIColor *tint = DKGlassTintForStyle(style);
    return [NSString stringWithFormat:@"已改写 · Clear · %@档 · 染色 %@",
            style == UIUserInterfaceStyleDark ? @"深色" : @"浅色",
            tint ? tint.description : @"(nil，浅色档)"];
}

#pragma mark - 深浅色

// 深浅色是唯一不能靠继承拿到的东西：抖音把 window.overrideUserInterfaceStyle 钉死为浅色
// （beta3 探针逐级实证），它的深色模式是自己换肤画出来的，压根不进 UIKit 的 trait，
// 所以沿视图树继承到的永远是浅色。
//
// UIWindowScene 的 trait 由系统直接下发，而 overrideUserInterfaceStyle 只存在于
// UIView / UIViewController / UIWindow 上——抖音没有 API 能盖住场景那一层，取它即得真值。
//
// 评论面板的玻璃同源，见 DKCommentGlass.xm 的 DKApplyGlassStyle。
//
// override 与染色分工明确：override 只管内容着色（标题模板图、拍摄图标靠 trait 取色），
// 玻璃材质归染色管——Clear 对 override 不敏感，实测给 platter 加 override 深色后中位亮度
// 157.9，等于没压暗；换成染色黑 30% 才是 99.8。
static UIUserInterfaceStyle gGlassStyle = UIUserInterfaceStyleUnspecified;

static void DKGlassApplyStyle(UIUserInterfaceStyle style) API_AVAILABLE(ios(26.0)) {
    if (style == UIUserInterfaceStyleUnspecified || style == gGlassStyle) return;
    gGlassStyle = style;

    if (gBar) gBar.overrideUserInterfaceStyle = style;
    if (gPlusKey) {
        gPlusKey.overrideUserInterfaceStyle = style;
        gPlusKey.effect = DKGlassMakeGlassEffect(style, YES);
    }
    // platter 的玻璃在下一次布局里跟着重写；trait 变化未必伴随布局，主动踢一次。
    [gDouyinBar setNeedsLayout];
}

// 挂在场景上监听，系统一切深浅色即刻改；否则只能等抖音下次布局，就是 beta3 那种「切一下页才变」。
static void DKGlassObserveStyle(UIView *host) API_AVAILABLE(ios(26.0)) {
    UIWindowScene *scene = host.window.windowScene;
    if (!scene || scene == gObservedScene) return;
    gObservedScene = scene;
    [scene registerForTraitChanges:@[ UITraitUserInterfaceStyle.class ]
                       withHandler:^(UIWindowScene *changed, __unused UITraitCollection *previous) {
        if (gBar) {
            DKGlassApplyStyle(changed.traitCollection.userInterfaceStyle);
            DKPlaybackCleanRefresh();
        }
    }];
}

#pragma mark - 内容取色

// 内容的黑白极性跟【底色】走，不跟深浅色模式走：抖音首页在浅色模式下也是黑视频，消息页在
// 深色模式下是黑底——模式说不清底色。选中/未选中的区别交给浓度（100% / 60%），这样两种极性
// 下都保留切换指示，而不像出厂那样把「选中/未选中」当成「白/黑」两极用。
//
// 出厂两个色的来源（0.5.7-beta2 导出实证，见 docs/tab-bar-liquid-glass.md）：
// · SelectedContentView 里那份 _UITabButton 的 tintColor 是白——UIKit 没写它，沿视图树继承
//   到了 AWENormalModeTabBar.tintColor（抖音设的白），所以选中恒白、与深浅色无关。
// · ContentView 里那份是纯黑——UIKit 按我们下发的 override trait 取。
// 于是浅色模式下同一块玻璃上同时出现两种极性，深色模式下两者塌成同一个色。
//
// 选中透镜（_UITabSelectionView，CABackdropLayer）只取样背后内容（黑底页实测 #000000、
// 白底页浅灰），不提供任何对比度保证，指望它兜底是错的。
//
// 两个色最终由标题图自己携带（见 DKGlassTitleImage）：beta3 实测 tint 那条路走不通。
// 只管内容色。材质档（override 与 Clear 染色）仍归 DKGlassApplyStyle 按场景 trait 管。
static UIImage *DKGlassTitleImage(NSString *title, UIColor *color);

static UIUserInterfaceStyle gInkStyle = UIUserInterfaceStyleUnspecified;
// 上一次分类过的宿主文字色，按指针比对做缓存——这是逐帧路径，指针没变就不必再解析一次。
static UIColor *gInkHostColor = nil;
static BOOL gInkHostIsLight = NO;
// 判定用到的宿主色描述，只给探针看。
static NSString *gInkSource = nil;
// 事件计数，只给探针看。beta3 就是因为只有快照没有事件，才要交叉比对两行才看出样本是过期的。
static NSUInteger gInkResolveCount = 0;    // 真正重新解析过宿主色的次数
static NSUInteger gInkApplyCount = 0;      // 档位真的变了、重渲染过标题图的次数
static NSUInteger gInkColorHits = 0;       // textColorChangedWithSelectedStatus: 命中次数
static NSUInteger gInkStatusHits = 0;      // tabbarStatusDidChanged:animated: 命中次数
// 已经写给拍摄图标的档位。按档位比对而不是按颜色比对：那是逐帧路径，UIColor 的相等性
// 一旦对不上就会每帧重写 tintColor，白白触发 tintColorDidChange。
static UIUserInterfaceStyle gPlusIconInkStyle = UIUserInterfaceStyleUnspecified;

// 未选中的浓度。实测：50% 在亮底只有 3.94:1 不达 AA、55% 是 4.68:1 卡线，
// 60% 两侧分别 6.69 / 5.59。不用系统 secondaryLabel——它浅色档是 #3C3C43 而非纯黑，
// 压在白页上只有 3.4:1。保留 alpha、底色取纯黑白，与 DKGlassInkTextColor 同一口径。
static const CGFloat kDKInkSecondaryAlpha = 0.60;

static UIColor *DKGlassInkColor(BOOL selected) {
    CGFloat white = (gInkStyle == UIUserInterfaceStyleDark) ? 1.0 : 0.0;
    return [UIColor colorWithWhite:white alpha:(selected ? 1.0 : kDKInkSecondaryAlpha)];
}

// 颜色改档与图标换样式共用；自定义图片保留原色。
static void DKGlassSyncPlusInk(void) {
    if (!gPlusIcon || DKPlusCurrentStyle() == DKPlusStyleCustom
        || gPlusIconInkStyle == gInkStyle) return;
    gPlusIconInkStyle = gInkStyle;
    gPlusIcon.tintColor = DKGlassInkColor(YES);
}

static UIImage *DKGlassItemImage(NSString *tabID, NSString *title, BOOL selected, UIColor *color);
static UIImage *DKGlassCircleImage(NSString *tabID);

// 按当前极性与底栏样式重渲染每个 item 的两张图。就地改 image / selectedImage，不重建 items——
// 极性变化和切页是同一时刻，重建 items 会打断系统正在跑的透镜位移动画。
static void DKGlassApplyItemImages(void) {
    if (!gBar) return;
    UIColor *selected = DKGlassInkColor(YES);
    UIColor *normal = DKGlassInkColor(NO);
    [gBar.items enumerateObjectsUsingBlock:^(UITabBarItem *item, NSUInteger index, __unused BOOL *stop) {
        // 标题不另存一份：建 item 时就写进 accessibilityLabel 了，跟着 item 走不会失配。
        NSString *title = item.accessibilityLabel;
        if (title.length == 0) return;
        id tabID = index < gItemTabIDs.count ? gItemTabIDs[index] : nil;
        if (![tabID isKindOfClass:NSString.class]) tabID = nil;
        // 圆键显示选中项的图：文字样式也要换成图标。其余项不动，胶囊形变时保持原样。
        if (gCollapsed && item == gBar.selectedItem && DKTabBarHasIcon(tabID)) {
            item.image = item.selectedImage = DKGlassCircleImage(tabID);
            return;
        }
        item.image = DKGlassItemImage(tabID, title, NO, normal);
        item.selectedImage = DKGlassItemImage(tabID, title, YES, selected);
    }];
}

// 底色明暗只有抖音自己知道：它每页都重算自绘按钮的文字色（首页白、浅色消息 #161823、
// 深色消息白），那就是「这一页底色是什么」的现成答案，而且是抖音自己保证读得清的答案。
// 这条判据还能修一个 trait 修不了的偏差：抖音把 window 的 override 钉死为浅色、深色模式是
// 自己换肤画的、不进 UIKit trait，跟场景 trait 等于跟系统，抖音单独锁深色时会取错。
//
// 只取【选中】那颗按钮：未选中那颗可能是中灰或半透明，按明度分类会判错。
// 直接从抖音的按钮数组里找，不依赖 gItemButtons——那样取色就得排在 DKGlassSyncItems 之后，
// 而标题图要按极性渲染，必须先定极性。拍摄按钮的 validIndex 同样是 0，按 type 排除掉。
static UIColor *DKGlassHostTitleColor(NSArray *buttons, NSInteger selectedIndex) {
    for (id button in buttons) {
        UIView *view = [button isKindOfClass:UIView.class] ? button : nil;
        if (!view || view.isHidden || !view.superview) continue;
        if ([DKGlassValue(button, @"type") longLongValue] == kDKPlusButtonType) continue;
        if ([DKGlassValue(button, @"validIndex") integerValue] != selectedIndex) continue;
        id inner = DKGlassValue(button, @"innerView");
        return DKGlassValue(DKGlassValue(inner, @"label"), @"textColor");
    }
    return nil;
}

static UIUserInterfaceStyle DKGlassInkStyleFor(NSArray *buttons, NSInteger selectedIndex,
                                               UIUserInterfaceStyle fallback) {
    UIColor *host = DKGlassHostTitleColor(buttons, selectedIndex);
    if (!host) {
        gInkSource = @"宿主文字色取不到，回落场景 trait";
        return gInkStyle != UIUserInterfaceStyleUnspecified ? gInkStyle : fallback;
    }
    if (host == gInkHostColor) return gInkHostIsLight ? UIUserInterfaceStyleLight
                                                      : UIUserInterfaceStyleDark;

    // 宿主给的可能是动态色，按当前场景解析后才是真值。
    UIColor *resolved = [host resolvedColorWithTraitCollection:
        [UITraitCollection traitCollectionWithUserInterfaceStyle:fallback]];
    // 切页过渡里抖音会把文字整体淡出，那一帧的色不能用来判极性，保持上一次的结论。
    if (CGColorGetAlpha(resolved.CGColor) < 0.5) {
        gInkSource = [NSString stringWithFormat:@"样本 alpha 过低（%@），保持上次结论", resolved];
        return gInkStyle != UIUserInterfaceStyleUnspecified ? gInkStyle : fallback;
    }

    // 宿主用黑系文字 → 这一页底色偏亮 → 我们也用黑系。
    gInkHostColor = host;
    gInkHostIsLight = DKGlassColorIsInk(resolved);
    gInkSource = [NSString stringWithFormat:@"宿主文字色 %@", resolved];
    gInkResolveCount++;
    return gInkHostIsLight ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
}

// 与 DKGlassApplyStyle 同样的纪律：档位没变就什么都不做。
// 不写 tintColor / unselectedItemTintColor：0.5.7-beta4 导出实证前者对 AlwaysOriginal 的
// 标题图无效（浅色模式首页那份里未选中副本的 tintColor 是 trait 推出的黑，字却按我们烤进
// 图里的白 60% 渲染，实测 RGB 166 = 0.6×255 + 0.4×32），后者根本不被悬浮 provider 采纳。
static void DKGlassApplyInk(UIUserInterfaceStyle style) {
    // gBar 的判定放在记录档位之前：没底栏可写就不能把档位记下来，否则下次同档会被跳过。
    if (style == UIUserInterfaceStyleUnspecified || !gBar || style == gInkStyle) return;
    gInkStyle = style;
    gInkApplyCount++;
    DKGlassApplyItemImages();
    DKGlassSyncPlusInk();
}

NSString *DKGlassInkStatus(void) {
    if (gInkStyle == UIUserInterfaceStyleUnspecified) return @"未判定（功能关闭或尚未布局）";
    return [NSString stringWithFormat:
            @"底色%@ · 选中 %@ · 未选中 %@\n"
            @"                       依据：%@\n"
            @"                       事件：写色 %lu · 状态变 %lu · 重新解析 %lu · 改档 %lu",
            gInkStyle == UIUserInterfaceStyleDark ? @"偏暗（内容用白）" : @"偏亮（内容用黑）",
            DKGlassInkColor(YES), DKGlassInkColor(NO), gInkSource ?: @"(无)",
            (unsigned long)gInkColorHits, (unsigned long)gInkStatusHits,
            (unsigned long)gInkResolveCount, (unsigned long)gInkApplyCount];
}

#pragma mark - 标题图

// iOS 26 悬浮底栏按「图标在上、标签在下」排版，只给标题时图标槽空着、标题落到按钮底部；
// titlePositionAdjustment 属于旧版层叠布局，悬浮 provider 完全忽略（实测给到 -168 仍纹丝
// 不动）。故把标题渲染成模板图当图标用、标题置空，由系统把它当图标居中。
// 颜色直接烤进图里、走 AlwaysOriginal，不留给任何 tint API 决定：0.5.7-beta3 实测
// `unselectedItemTintColor` 不被悬浮 provider 采纳（截图逐像素量到未选中字仍是纯白
// L=0.965，而白 60% 压在 L=0.019 的胶囊上应为 L≈0.32），选中与未选中因此毫无区别。
// 两张图字形与字号完全相同，只有颜色和浓度不同，所以尺寸一致、胶囊宽度不会跳。
// 字重取 Semibold：玻璃胶囊上压着的内容要够重，太细在半透明底上会发糊。
static UIImage *DKGlassTitleImage(NSString *title, UIColor *color) {
    UIFont *font = [UIFont systemFontOfSize:kDKTitleFontSize weight:UIFontWeightSemibold];
    CGFloat width = [title sizeWithAttributes:@{ NSFontAttributeName: font }].width;
    if (width > kDKTitleMaxWidth) {
        CGFloat fontSize = MAX(kDKTitleMinFontSize, floor(kDKTitleFontSize * kDKTitleMaxWidth / width));
        font = [UIFont systemFontOfSize:fontSize weight:UIFontWeightSemibold];
    }
    NSDictionary *attributes = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: color
    };
    CGSize size = [title sizeWithAttributes:attributes];
    size.width = ceil(size.width);
    size.height = ceil(size.height);

    UIGraphicsImageRendererFormat *format = UIGraphicsImageRendererFormat.preferredFormat;
    format.opaque = NO;
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format]
        imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
            [title drawAtPoint:CGPointZero withAttributes:attributes];
        }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

// 「图标+文字」：图标在上、10pt 文字在下合成一张图，交给系统当图标居中；文字宽度同样受邻项间距限制。
static UIImage *DKGlassIconCaptionImage(UIImage *icon, NSString *title, UIColor *color) {
    NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
    paragraph.alignment = NSTextAlignmentCenter;
    paragraph.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attributes = @{
        NSFontAttributeName: [UIFont systemFontOfSize:kDKItemCaptionFontSize weight:UIFontWeightSemibold],
        NSForegroundColorAttributeName: color,
        NSParagraphStyleAttributeName: paragraph
    };
    CGSize textSize = [title sizeWithAttributes:attributes];
    CGFloat side = kDKItemIconTextSide;
    CGFloat width = ceil(MAX(side, MIN(textSize.width, kDKTitleMaxWidth)));
    CGFloat textHeight = ceil(textSize.height);
    CGSize size = CGSizeMake(width, side + kDKItemIconTextGap + textHeight);

    UIGraphicsImageRendererFormat *format = UIGraphicsImageRendererFormat.preferredFormat;
    format.opaque = NO;
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format]
        imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
            [icon drawInRect:CGRectMake((width - side) / 2.0, 0, side, side)];
            [title drawWithRect:CGRectMake(0, side + kDKItemIconTextGap, width, textHeight)
                        options:NSStringDrawingUsesLineFragmentOrigin attributes:attributes context:nil];
        }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

// 按底栏样式出一张 item 图，颜色烤进图里（悬浮 provider 不采纳 tint）。表外 tabID 回落标题图。
static UIImage *DKGlassCircleImage(NSString *tabID) {
    CGFloat side = DKTabBarCurrentStyle() == DKTabBarStyleIconText ? kDKItemIconTextSide : kDKItemIconSide;
    return [DKTabBarIconTemplate(tabID, YES, side)
        imageWithTintColor:DKGlassInkColor(YES) renderingMode:UIImageRenderingModeAlwaysOriginal];
}

static UIImage *DKGlassItemImage(NSString *tabID, NSString *title, BOOL selected, UIColor *color) {
    DKTabBarStyle style = DKTabBarCurrentStyle();
    if (DKTabBarCollapseUsesFeedMotion(gHostSide) && style == DKTabBarStyleDefault) style = DKTabBarStyleIconText;
    if (style != DKTabBarStyleDefault && DKTabBarHasIcon(tabID)) {
        CGFloat side = style == DKTabBarStyleIcon ? kDKItemIconSide : kDKItemIconTextSide;
        UIImage *icon = [DKTabBarIconTemplate(tabID, selected, side)
            imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
        return style == DKTabBarStyleIcon || DKTabBarCollapseUsesFeedMotion(gHostSide)
            ? icon : DKGlassIconCaptionImage(icon, title, color);
    }
    return DKGlassTitleImage(title, color);
}

#pragma mark - 拍摄图标

// 取抖音当前真实显示的拍摄图标。别的插件替换图标改的正是这个 image view，故天然跟随
//（UIButton 自己的 state image 也经 imageView 渲染，同样命中）。
static UIImage *DKGlassPlusSourceIcon(UIView *button) {
    for (UIView *subview in button.subviews) {
        if (![subview isKindOfClass:UIImageView.class]) continue;
        UIImage *image = ((UIImageView *)subview).image;
        if (image) return image;
    }
    return nil;
}

// 按 alpha 裁掉四周透明留白。抖音给的图是 75×49 而字形只有约 33×30，直接缩进圆键会小到看不清；
// 裁完再排版，换了图标也自适应，不必写死内缩。
static UIImage *DKGlassTrimTransparent(UIImage *image) {
    CGRect opaque = DKImageOpaquePixelRect(image);
    if (CGRectIsNull(opaque)) return image;   // 无位图或整张全透明，原样返回

    CGImageRef cropped = CGImageCreateWithImageInRect(image.CGImage, opaque);
    if (!cropped) return image;

    UIImage *result = [UIImage imageWithCGImage:cropped
                                          scale:image.scale
                                    orientation:image.imageOrientation];
    CGImageRelease(cropped);
    return result;
}

// 图标同样走模板图：抖音会随页面在白/黑两版图标间切换，只取 alpha 则两版形状一致，
// 着色跟内容极性走（见「内容取色」），黑视频上不会出现看不见的黑图标。
// 各档内缩按默认直径调定，「拍摄键大小」缩放圆键时同比例缩放。
CGFloat DKGlassPlusIconInset(void) {
    CGFloat inset = kDKPlusIconInset;
    switch (DKPlusCurrentStyle()) {
        case DKPlusStyleCustom: inset = kDKPlusIconCustomInset; break;
        case DKPlusStyleCamera:
        case DKPlusStyleBrand: inset = kDKPlusIconCameraInset; break;
        case DKPlusStyleDefault: break;
    }
    return inset * DKGlassSizeFactor(DKKeyGlassTabBarPlusSize);
}

// 拍摄圆键的图按「拍摄按钮」选项出：默认镜像抖音原图；新图标 / 新双色图标为照相机，
// 双色在机身下垫一层青红；自定义图片用用户的圆形图。
static void DKGlassSyncPlusIcon(UIView *button) {
    DKPlusStyle style = DKPlusCurrentStyle();
    if (style != gPlusStyleApplied) {
        gPlusStyleApplied = style;
        gPlusSourceIcon = nil;
        gPlusIconInkStyle = UIUserInterfaceStyleUnspecified;
    }
    BOOL brand = style == DKPlusStyleBrand;
    if (gPlusAccent.isHidden == brand) gPlusAccent.hidden = !brand;

    // 自定义图标是用户选的照片，两道加工都要跳过：模板化只取 alpha，会把彩色抹成单色块；
    // 圆形 alpha 已在裁剪时烘进图内，再裁一次透明包围盒会毁掉 3pt 均匀留边的前提。
    if (style == DKPlusStyleCustom) {
        UIImage *custom = DKPlusIconCustom();
        if (custom == gPlusSourceIcon) return;
        gPlusSourceIcon = custom;
        gPlusIcon.image = custom;
        return;
    }

    DKGlassSyncPlusInk();

    if (style == DKPlusStyleCamera || brand) {
        CGFloat side = CGRectGetWidth(gPlusIcon.bounds);
        UIImage *body = DKTabBarCameraTemplate(side);
        if (gPlusIcon.image != body) gPlusIcon.image = body;
        UIImage *accent = brand ? DKTabBarCameraAccent(side) : nil;
        if (gPlusAccent.image != accent) gPlusAccent.image = accent;
        gPlusSourceIcon = nil;
        return;
    }

    UIImage *source = DKGlassPlusSourceIcon(button);
    if (!source || source == gPlusSourceIcon) return;
    gPlusSourceIcon = source;
    gPlusIcon.image = [DKGlassTrimTransparent(source)
        imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

#pragma mark - 点击转发

@interface DKGlassTabBarProxy : NSObject <UITabBarDelegate, UITabBarControllerDelegate>
- (void)plusKeyDidTap;
@end

@implementation DKGlassTabBarProxy

// 拍摄不是页面，走抖音自己的拍摄回调，传它自己的按钮。
- (void)plusKeyDidTap {
    UITabBarController *controller = DKGlassControllerForView(gPlusKey);
    SEL selector = NSSelectorFromString(kDKPlusClickSelector);
    if (controller && gPlusButton && [controller respondsToSelector:selector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, selector, gPlusButton);
    }
}

- (void)tabBar:(UITabBar *)tabBar didSelectItem:(UITabBarItem *)item {
    [self forwardSelectionAtIndex:[tabBar.items indexOfObjectIdenticalTo:item]];
}

- (void)tabBarController:(UITabBarController *)tabBarController
 didSelectViewController:(UIViewController *)viewController {
    [self forwardSelectionAtIndex:[tabBarController.viewControllers indexOfObjectIdenticalTo:viewController]];
}

// 从抖音底栏取控制器：玻璃底栏向上会先遇到 gBarHost。
- (void)forwardSelectionAtIndex:(NSUInteger)index {
    UITabBarController *controller = gDouyinBar ? DKGlassControllerForView(gDouyinBar) : nil;
    if (!controller || index == NSNotFound || index >= gItemButtons.count) return;

    id button = gItemButtons[index];
    // 切页必须走抖音自己的按钮点击回调。直接写 selectedIndex 会被它的 override 吞掉——
    // 实测底栏选中态变了、抖音的 selectedIndex 仍是 0、页面也没换，只是「看着切了」。
    // 连手势一并原样回传，抖音据此构造点击上下文，与真实点按走完全相同的路径。
    SEL selector = NSSelectorFromString(kDKTabClickSelector);
    if ([controller respondsToSelector:selector]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(controller, selector, button,
                                                  DKGlassValue(button, @"singleTapGes"));
    }
}

@end

#pragma mark - 未读角标镜像

// 读抖音按钮当前的角标。走子视图扫描而不是 badge / badgeContainerView 属性：那两个 getter
// 可能懒建对象，而这里是逐帧路径，只读不建才安全。
static NSString *DKGlassBadgeValue(id button) {
    if (![button isKindOfClass:UIView.class]) return nil;

    UIView *badge = nil;
    for (UIView *container in ((UIView *)button).subviews) {
        if (![NSStringFromClass(container.class) isEqualToString:kDKBadgeContainerClass]
            || container.isHidden || container.alpha < 0.01) {
            continue;
        }
        for (UIView *candidate in container.subviews) {
            // 尺寸也要判：抖音会把角标留在树里收成零尺寸，那不算「有角标」。
            if ([NSStringFromClass(candidate.class) isEqualToString:kDKBadgeClass]
                && !candidate.isHidden && candidate.alpha >= 0.01
                && !CGRectIsEmpty(candidate.bounds)) {
                badge = candidate;
                break;
            }
        }
        if (badge) break;
    }
    if (!badge) return nil;

    NSString *text = DKGlassValue(badge, @"badgeText");
    if (text.length > 0) return text;                      // 抖音自己给的文案，如 "99+"
    unsigned long long count = [DKGlassValue(badge, @"badgeNumber") unsignedLongLongValue];
    if (count > 0) return @(count).stringValue;
    return @"";                                            // 有角标但无数字 → 纯红点
}

// badgeValue 交给系统渲染即得 iOS 26 悬浮胶囊里的原生红点，badgeColor 留 nil 用系统默认色。
// 圆键上的系统角标始终隐藏（见 DKGlassPlaceCollapsePlatter），未读红点按设置显示。
static void DKGlassSyncBadges(void) {
    NSUInteger count = MIN(gItemButtons.count, gBar.items.count);
    BOOL unread = NO;
    BOOL hideCompactBadge = (gFeedCompact || gCollapseDot) && DKPrefBool(DKKeyGlassTabBarCollapseHideDot);
    for (NSUInteger i = 0; i < count; i++) {
        UITabBarItem *item = gBar.items[i];
        NSString *value = DKGlassBadgeValue(gItemButtons[i]);
        unread = unread || value != nil;
        if (gFeedCompact && hideCompactBadge) value = nil;
        NSString *current = item.badgeValue;
        if (current != value && ![current isEqualToString:value]) item.badgeValue = value;
    }
    gCollapseDot.backgroundColor = [UIColor.systemRedColor resolvedColorWithTraitCollection:gBar.traitCollection];
    gCollapseDot.hidden = !unread || hideCompactBadge;
}

#pragma mark - 内容镜像

// 控制器管理的 UITabBar 不允许直接写 items，走占位页面；占位页不显示内容、不接收触摸。
static void DKGlassInstallItems(NSArray<UITabBarItem *> *items) {
    if (!gBarHost) {
        gBar.items = items;
        return;
    }
    NSMutableArray<UIViewController *> *pages = [NSMutableArray arrayWithCapacity:items.count];
    for (UITabBarItem *item in items) {
        UIViewController *page = [[UIViewController alloc] init];
        page.tabBarItem = item;
        page.view.userInteractionEnabled = NO;
        [pages addObject:page];
    }
    gBarHost.viewControllers = pages;
}

// 抖音的按钮数组本身就是视觉顺序，直接照抄；拍摄入口按 type 认出来单独交给圆键，
// 其余按 validIndex 映射到 tab。
//
// 分两段走：先用一轮廉价循环算出内容签名，签名没变就不碰 items。渲染标题图并不便宜，
// 而这个函数每次底栏布局都会跑一遍。返回值表示 items 是否真的重建过。
static BOOL DKGlassSyncItems(UITabBarController *controller, NSArray *buttons) {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *kinds = [NSMutableArray array];
    NSMutableArray *mirrored = [NSMutableArray array];
    NSMutableArray *tabIDs = [NSMutableArray array];
    // 底栏样式进签名：换样式即重建 items、重新出图。
    NSMutableString *signature = [NSMutableString stringWithFormat:@"style%ld|", (long)DKTabBarCurrentStyle()];
    UIView *plus = nil;

    for (id button in buttons) {
        UIView *view = [button isKindOfClass:UIView.class] ? button : nil;
        // 源按钮的 opacity 会被本功能置零，不能作为存在性信号；显隐与父视图关系保留原始语义。
        if (!view || view.isHidden || !view.superview) continue;

        if ([DKGlassValue(button, @"type") longLongValue] == kDKPlusButtonType) {
            plus = view;
            continue;                  // 拍摄不进胶囊，见 DKGlassMakePlusKey
        }

        NSString *title = DKGlassButtonTitle(button);
        if (title.length == 0) continue;

        NSInteger kind = [DKGlassValue(button, @"validIndex") integerValue];
        NSString *tabID = DKTabBarButtonTabID(button);
        [titles addObject:title];
        [kinds addObject:@(kind)];
        [mirrored addObject:button];
        [tabIDs addObject:tabID ?: (id)NSNull.null];
        // tabID 取没取到也进签名：映射表晚于首轮布局就绪时，取到后要补出图标。
        [signature appendFormat:@"%@:%ld:%@|", title, (long)kind, tabID ?: @"-"];
    }

    gPlusButton = plus;

    if (mirrored.count == 0) return NO;
    // 按钮引用每次都刷新：抖音可能重建出标题相同的新按钮，签名察觉不到，
    // 拿着旧对象转发点击就会落空。items 与它同序等长，只在签名变化时才重建。
    gItemButtons = mirrored;

    BOOL rebuilt = ![signature isEqualToString:gSignature];
    if (rebuilt) {
        NSMutableArray<UITabBarItem *> *items = [NSMutableArray arrayWithCapacity:titles.count];
        [titles enumerateObjectsUsingBlock:^(NSString *title, NSUInteger index, __unused BOOL *stop) {
            // 标题走 image 槽（见 DKGlassTitleImage），title 置空，否则系统还会再排一行标签。
            // 图交给 DKGlassApplyItemImages 按极性统一渲染，选中与未选中各一张。
            UITabBarItem *item = [[UITabBarItem alloc] initWithTitle:nil image:nil
                                                                 tag:(NSInteger)index];
            item.accessibilityLabel = title;   // 标题不再是文字，旁白与探针都靠它认人
            [items addObject:item];
        }];
        DKGlassInstallItems(items);
        gItemKinds = kinds;
        gItemTabIDs = tabIDs;
        gSignature = [signature copy];
        DKGlassApplyItemImages();
    }

    NSUInteger current = [gItemKinds indexOfObject:@((NSInteger)controller.selectedIndex)];
    if (current != NSNotFound && current < gBar.items.count) {
        if (gBarHost) {
            if (gBarHost.selectedIndex != current) {
                gBarHost.selectedIndex = current;
                if (gCollapsed) DKGlassApplyItemImages();
            }
        } else {
            UITabBarItem *item = gBar.items[current];
            if (gBar.selectedItem != item) gBar.selectedItem = item;
        }
    }

    DKGlassSyncBadges();
    return rebuilt;
}

// 其他插件（DYYY 等）改标题、隐红点都发生在按钮的子视图里，而 UIKit 的布局遍历是父先子后，
// 抖音底栏那一轮读到的必然是它们改写前的旧值；改标题本身又不会让底栏重新布局，不补这一次
// 就会一直停在旧内容。
//
// 延到主队列再读，而不是在子视图的 hook 里直接读：谁的 hook 在外层取决于插件加载顺序，
// 只有等整轮布局结束才保证读到最终值。gPendingMirror 让一轮布局最多排一次。
static BOOL gPendingMirror = NO;

static void DKGlassScheduleMirror(void) {
    if (gPendingMirror || !gBar) return;
    gPendingMirror = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gPendingMirror = NO;
        AWENormalModeTabBar *bar = gDouyinBar;
        UITabBarController *controller = bar ? DKGlassControllerForView(bar) : nil;
        if (!gBar || !controller) return;
        // 内容没变时纯空转；变了才重建 items，并要求底栏重排一次几何——胶囊宽度归 UIKit 算，
        // 圆键位置得跟着它走。签名收敛后不再标脏，不会形成布局环。
        // 取色排在同步之前：标题图要按极性渲染，极性得先定下来。
        NSArray *buttons = DKGlassValue(bar, @"tabBarButtons");
        DKGlassApplyInk(DKGlassInkStyleFor(buttons, (NSInteger)controller.selectedIndex,
                                           gGlassStyle));
        if (DKGlassSyncItems(controller, buttons)) [bar setNeedsLayout];
    });
}

#pragma mark - 拍摄圆键

// interactive 是 iOS 26 玻璃自带的触摸反馈（按压形变），不需要我们画任何东西；
// capsuleConfiguration 作用在正方形 frame 上即为正圆。
// 触发用铺满的透明 UIButton：touchUpInside 同时满足「轻点触发」与「长按后松手仍触发」。
// 材质与胶囊同为 Clear（见 DKGlassMakeGlassEffect）——胶囊清透了圆键必须跟上，
// 否则又是「胶囊清透、圆键磨砂」的割裂。
static UIVisualEffectView *DKGlassMakePlusKey(id target) API_AVAILABLE(ios(26.0)) {
    UIVisualEffectView *key =
        [[UIVisualEffectView alloc] initWithEffect:DKGlassMakeGlassEffect(gGlassStyle, YES)];
    key.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];

    gPlusAccent = [[UIImageView alloc] init];
    gPlusAccent.contentMode = UIViewContentModeScaleAspectFit;
    gPlusAccent.hidden = YES;
    [key.contentView addSubview:gPlusAccent];

    gPlusIcon = [[UIImageView alloc] init];
    gPlusIcon.contentMode = UIViewContentModeScaleAspectFit;
    [key.contentView addSubview:gPlusIcon];

    gPlusHit = [UIButton buttonWithType:UIButtonTypeCustom];
    [gPlusHit addTarget:target action:@selector(plusKeyDidTap)
       forControlEvents:UIControlEventTouchUpInside];
    [key.contentView addSubview:gPlusHit];
    return key;
}

static UIView *DKGlassFindKind(UIView *root, Class cls) {
    for (UIView *subview in root.subviews) {
        if ([subview isKindOfClass:cls]) return subview;
        UIView *found = DKGlassFindKind(subview, cls);
        if (found) return found;
    }
    return nil;
}

@interface DKFeedDockItemView : NSObject
@property (nonatomic, weak) CALayer *buttonLayer;
@property (nonatomic, weak) UIImageView *icon;
@property (nonatomic, strong) UILabel *caption;
@end

@implementation DKFeedDockItemView
@end

static NSArray<DKFeedDockItemView *> *gFeedDockItems = nil;
static char kDKFeedDockItemKey;

static Class DKGlassPlatterClass(void) {
    static Class platterClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ platterClass = NSClassFromString(kDKPlatterClass); });
    return platterClass;
}

// 控制器管理的 UITabBar 有胶囊与收缩两块底板，都是底板类。收缩底板恒为正方形；
// 胶囊在控制器还没有页面时宽度为 0，不能按宽度区分。
static BOOL DKGlassIsCollapseShape(UIView *platter) {
    CGSize size = platter.bounds.size;
    return size.width == size.height;
}

static UIView *DKGlassFindPlatter(UIView *root) {
    Class platterClass = DKGlassPlatterClass();
    if (!platterClass) return nil;
    UIView *first = DKGlassFindKind(root, platterClass);
    for (UIView *sibling in first.superview.subviews) {
        if ([sibling isKindOfClass:platterClass] && !DKGlassIsCollapseShape(sibling)) return sibling;
    }
    return first;
}

static UIView *DKGlassFindCollapsePlatter(void) {
    if (gCollapsePlatter) return gCollapsePlatter;
    Class platterClass = DKGlassPlatterClass();
    if (!platterClass || !gBarHost || !gPlatter) return nil;
    for (UIView *sibling in gPlatter.superview.subviews) {
        if (sibling != gPlatter && [sibling isKindOfClass:platterClass] && DKGlassIsCollapseShape(sibling)) {
            return sibling;
        }
    }
    return nil;
}

#pragma mark - 几何

// 悬浮胶囊的几何口径（40.7.0 / iOS 27 实测，见 docs/tab-bar-removal.md）：
// · 胶囊宽 = min(自然宽, UITabBar 宽 − 2×内缩)，在 UITabBar 内居中。内缩是 UIKit 内部常量，没有 API。
// · 每颗 _UITabButton 宽 b、首颗距胶囊左缘 pad；自然排布时相邻间距为 b − 2·pad，压缩时间距线性收窄。
// 这些量都从实物上量，量到之前用兜底值。
typedef struct {
    CGFloat buttonWidth;   // b
    CGFloat buttonPad;     // pad
    CGFloat height;        // 胶囊高（缩放前），即圆键的默认直径
    CGFloat top;           // 胶囊在 UITabBar 内的 y
    CGFloat inset;         // UITabBar 左右到胶囊的内缩
} DKGlassMetrics;

static const DKGlassMetrics kDKGlassFallbackMetrics = {
    kDKTabButtonFallbackWidth, kDKTabButtonFallbackPad, kDKPlatterFallbackHeight, 0.0, kDKPlatterFallbackInset
};
static DKGlassMetrics gMetrics = kDKGlassFallbackMetrics;
// 量这些值时抖音底栏的宽度；宽度变了全部作废，重新量。
static CGFloat gMetricsBarWidth = 0.0;
// 最近一次布局的读数，只给探针看。
static NSUInteger gGeometryCount = 0;
static NSUInteger gGeometryReference = 0;
static CGFloat gGeometryTarget = 0.0;
static CGFloat gGeometryMeasured = 0.0;
static BOOL gInsetMeasured = NO;

static void DKGlassCollectTabButtons(UIView *root, Class buttonClass, NSMutableArray<UIView *> *result) {
    for (UIView *subview in root.subviews) {
        if (subview.class == buttonClass) [result addObject:subview];
        else DKGlassCollectTabButtons(subview, buttonClass, result);
    }
}

static BOOL DKGlassMetricChanged(CGFloat a, CGFloat b) {
    return fabs(a - b) > 0.5;
}

// 从 platter 实物量出各项；返回 YES 表示有量变了，需要按新值重算一轮。
// 胶囊里每颗按钮画两份（选中 / 未选中），frame 相同，取 minX 最小与次小的两个不同值即可。
// 内缩只在压缩态量：此时胶囊两侧各让出一个内缩；自然态胶囊比可用宽度窄，读数偏大不可信。
static BOOL DKGlassMeasure(UIView *platter, NSArray<UIView *> *buttons, NSUInteger count, CGFloat length) {
    if (!platter || CGRectGetHeight(platter.bounds) <= 0.0) return NO;
    CGRect frame = [platter convertRect:platter.bounds toView:gBar];
    DKGlassMetrics metrics = gMetrics;
    metrics.height = CGRectGetHeight(frame);
    metrics.top = CGRectGetMinY(frame);

    CGFloat first = CGFLOAT_MAX, second = CGFLOAT_MAX, width = 0.0;
    for (UIView *button in buttons) {
        CGRect rect = [button convertRect:button.bounds toView:platter];
        CGFloat x = CGRectGetMinX(rect);
        if (x < first - 0.5) {
            if (first < CGFLOAT_MAX) second = first;
            first = x;
            width = CGRectGetWidth(rect);
        } else if (x > first + 0.5 && x < second - 0.5) {
            second = x;
        }
    }
    // 胶囊长度低于 100% 时 UIKit 会压缩按钮，读数不是自然宽度，沿用已有值。
    if (first < CGFLOAT_MAX && width > 0.0 && length >= 1.0) {
        metrics.buttonPad = first;
        metrics.buttonWidth = width;
    }
    CGFloat naturalPitch = metrics.buttonWidth - 2.0 * metrics.buttonPad;
    if (count >= 2 && second < CGFLOAT_MAX && second - first < naturalPitch - 0.5) {
        metrics.inset = (CGRectGetWidth(gBar.bounds) - CGRectGetWidth(frame)) / 2.0;
        gInsetMeasured = YES;
    }

    BOOL changed = DKGlassMetricChanged(metrics.buttonWidth, gMetrics.buttonWidth) ||
                   DKGlassMetricChanged(metrics.buttonPad, gMetrics.buttonPad) ||
                   DKGlassMetricChanged(metrics.height, gMetrics.height) ||
                   DKGlassMetricChanged(metrics.inset, gMetrics.inset);
    gMetrics = metrics;
    return changed;
}

// 胶囊宽度跟着 4+1 参考态走：参考态是 reference 个项目、右侧有拍摄圆键、整组占满底栏两侧内缩之间。
// 由参考态得出相邻间距，少几项就少几个间距——每项的大小与位置间隔都与参考态相同，不拉长。
// 「胶囊长度」按比例缩放参考态宽度，间距随之等比变化，由 UIKit 等距排布；间距最大到自然间距，
// 放大到自然宽后不再变长。
static CGFloat DKGlassCapsuleWidth(NSUInteger count, NSUInteger reference, CGFloat barWidth, CGFloat length) {
    CGFloat single = gMetrics.buttonWidth + 2.0 * gMetrics.buttonPad;
    CGFloat naturalPitch = MAX(gMetrics.buttonWidth - 2.0 * gMetrics.buttonPad, 0.0);
    reference = MAX(reference, count);
    if (count <= 1 || reference <= 1) return single;

    CGFloat available = barWidth - gMetrics.height - kDKPlusKeyGap - 2.0 * gMetrics.inset;
    CGFloat referenceWidth = MIN(available, single + (reference - 1) * naturalPitch) * length;
    CGFloat pitch = MIN(MAX((referenceWidth - single) / (reference - 1), 0.0), naturalPitch);
    return single + (count - 1) * pitch;
}

NSString *DKGlassGeometryStatus(void) {
    if (!gBar) return @"未建立（功能关闭或尚未布局）";
    return [NSString stringWithFormat:
            @"项目 %lu / 参考 %lu · 胶囊目标 %.1f 实测 %.1f · 按钮宽 %.1f 首距 %.1f 高 %.1f · 内缩 %.1f（%@）"
            @" · 尺寸 高 %ld%% 长 %ld%% 拍摄 %ld%% · 胶囊显示 %@ 圆键 %@ · 动态收缩 档位 %ld 状态 %@ · 原生覆盖 %@",
            (unsigned long)gGeometryCount, (unsigned long)gGeometryReference, gGeometryTarget, gGeometryMeasured,
            gMetrics.buttonWidth, gMetrics.buttonPad, gMetrics.height, gMetrics.inset,
            gInsetMeasured ? @"实测" : @"兜底",
            (long)DKAdjustValue(DKKeyGlassTabBarCapsuleHeight), (long)DKAdjustValue(DKKeyGlassTabBarCapsuleLength),
            (long)DKAdjustValue(DKKeyGlassTabBarPlusSize),
            gPlatter ? NSStringFromCGRect([gPlatter convertRect:gPlatter.bounds toView:gBar.superview]) : @"-",
            gPlusKey.isHidden ? @"隐藏" : NSStringFromCGRect(gPlusKey.frame),
            (long)gHostSide, (gCollapsed || gFeedCompact) ? @"收缩" : @"展开", gNativeCoverActive ? @"让位" : @"无"];
}

// 圆键内容与角标是底板的嵌套类，按类名后缀区分。系统角标隐藏，未读由内容层里的红点表示：
// 它随底板进入形变，直径由宿主变换带上底栏缩放。
static void DKGlassPrepareCollapseContent(UIView *collapse) {
    UIView *content = nil;
    for (UIView *subview in collapse.subviews) {
        NSString *name = NSStringFromClass(subview.class);
        if ([name hasSuffix:@"BadgeContainerView"]) {
            if (!subview.isHidden) subview.hidden = YES;
        } else if ([name hasSuffix:@"ContentView"]) {
            content = subview;
        }
    }
    if (!content) return;
    if (gCollapseDot.superview != content) [content addSubview:gCollapseDot];

    CGRect iconFrame = CGRectZero;
    for (UIView *button in content.subviews) {
        if (![NSStringFromClass(button.class) isEqualToString:kDKTabButtonClass]) continue;
        for (UIView *icon in button.subviews) {
            if (![icon isKindOfClass:UIImageView.class] || CGRectIsEmpty(icon.bounds)) continue;
            iconFrame = [icon convertRect:icon.bounds toView:content];
            break;
        }
        if (!CGRectIsEmpty(iconFrame)) break;
    }
    if (CGRectIsEmpty(iconFrame)) {
        CGRect circle = [collapse convertRect:collapse.bounds toView:content];
        iconFrame = CGRectMake(CGRectGetMidX(circle) - kDKItemIconSide / 2.0,
                               CGRectGetMidY(circle) - kDKItemIconSide / 2.0,
                               kDKItemIconSide, kDKItemIconSide);
    }
    CGFloat iconSide = CGRectGetWidth(iconFrame);
    CGRect dotFrame = CGRectMake(CGRectGetMidX(iconFrame) + kDKCollapseDotIconOffsetRatio.x * iconSide - kDKCollapseDotSide / 2.0,
                                 CGRectGetMidY(iconFrame) + kDKCollapseDotIconOffsetRatio.y * iconSide - kDKCollapseDotSide / 2.0,
                                 kDKCollapseDotSide, kDKCollapseDotSide);
    if (!CGRectEqualToRect(gCollapseDot.frame, dotFrame)) gCollapseDot.frame = dotFrame;
}

// 圆键直径等于胶囊高度。按档位确定圆键左缘在抖音底栏内的 x，再换算到 UITabBar 坐标，作为系统形变终点。
// capsuleLeft 是胶囊左缘在抖音底栏内的 x，capsuleX 是胶囊左缘在 UITabBar 内的 x。
static void DKGlassPlaceCollapsePlatter(UIView *collapse, CGFloat barWidth, CGFloat capsuleLeft,
                                        CGFloat capsuleX, CGFloat scale) {
    if (!collapse) return;
    CGFloat side = gMetrics.height;
    CGFloat diameter = side * scale;
    CGFloat targetX = gMetrics.inset;
    switch (gHostSide) {
        case DKTabBarCollapseSideRight:
            targetX = barWidth - gMetrics.inset - diameter;
            break;
        case DKTabBarCollapseSideCenter:
            targetX = (barWidth - diameter) / 2.0;
            break;
        case DKTabBarCollapseSideOff:
        case DKTabBarCollapseSideLeft:
        case DKTabBarCollapseSideFeed:
        case DKTabBarCollapseSideSiriai:
            break;
    }
    gCollapseFrame = CGRectMake(capsuleX + (targetX - capsuleLeft) / scale, gMetrics.top, side, side);
    gCollapsePlatter = collapse;
    if (!CGRectEqualToRect(collapse.frame, gCollapseFrame)) collapse.frame = gCollapseFrame;
    DKGlassPrepareCollapseContent(collapse);
}

// UIKit 在选中透镜内外各画一套按钮。按物理位置合并重复项，让两套标题对应同一个 tab。
static void DKGlassPrepareFeedItems(UIView *platter, NSMutableArray<UIView *> *buttons) {
    [buttons sortUsingComparator:^NSComparisonResult(UIView *left, UIView *right) {
        CGFloat ax = [platter convertPoint:left.center fromView:left.superview].x;
        CGFloat bx = [platter convertPoint:right.center fromView:right.superview].x;
        return ax < bx ? NSOrderedAscending : (ax > bx ? NSOrderedDescending : NSOrderedSame);
    }];

    NSArray<UITabBarItem *> *items = gBar.items;
    BOOL rtl = gBar.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    BOOL showCaption = DKTabBarCurrentStyle() != DKTabBarStyleIcon;
    NSMutableArray<DKFeedDockItemView *> *views = [NSMutableArray array];
    NSInteger column = -1;
    CGFloat lastX = -CGFLOAT_MAX;
    for (UIView *button in buttons) {
        CGFloat x = [platter convertPoint:button.center fromView:button.superview].x;
        if (fabs(x - lastX) > 0.5) column++;
        lastX = x;
        if ((NSUInteger)column >= items.count) continue;

        UIImageView *icon = (UIImageView *)DKGlassFindKind(button, UIImageView.class);
        if (!icon) continue;
        NSUInteger index = rtl ? items.count - 1 - (NSUInteger)column : (NSUInteger)column;
        UITabBarItem *item = items[index];
        id tabID = index < gItemTabIDs.count ? gItemTabIDs[index] : NSNull.null;
        BOOL captionWanted = showCaption && [tabID isKindOfClass:NSString.class] && DKTabBarHasIcon(tabID);

        DKFeedDockItemView *part = objc_getAssociatedObject(button, &kDKFeedDockItemKey);
        if (!part) {
            part = [DKFeedDockItemView new];
            part.buttonLayer = button.layer;
            objc_setAssociatedObject(button, &kDKFeedDockItemKey, part, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (part.icon != icon) part.icon = icon;
        if (captionWanted && !part.caption) {
            UILabel *caption = [[UILabel alloc] initWithFrame:CGRectZero];
            caption.font = [UIFont systemFontOfSize:kDKItemCaptionFontSize weight:UIFontWeightSemibold];
            caption.textAlignment = NSTextAlignmentCenter;
            caption.adjustsFontSizeToFitWidth = YES;
            caption.minimumScaleFactor = 0.78;
            caption.userInteractionEnabled = NO;
            caption.isAccessibilityElement = NO;
            [button addSubview:caption];
            part.caption = caption;
        }
        UILabel *caption = part.caption;
        if (caption) {
            if (caption.hidden == captionWanted) caption.hidden = !captionWanted;
            if (![caption.text isEqualToString:item.accessibilityLabel]) caption.text = item.accessibilityLabel;
            UIColor *ink = DKGlassInkColor(item == gBar.selectedItem);
            if (![caption.textColor isEqual:ink]) caption.textColor = ink;
            CGRect bounds = CGRectMake(0, 0, MAX(0.0, MIN(kDKTitleMaxWidth, CGRectGetWidth(button.bounds) - 4.0)),
                                       ceil(caption.font.lineHeight));
            CGPoint center = CGPointMake(CGRectGetMidX(button.bounds), CGRectGetMidY(button.bounds));
            if (!CGRectEqualToRect(caption.bounds, bounds)) caption.bounds = bounds;
            if (!CGPointEqualToPoint(caption.center, center)) caption.center = center;
        }
        [views addObject:part];
    }
    gFeedDockItems = views;
}

static void DKGlassApplyFeedItems(CGFloat sx, CGFloat sy, CGFloat glyphScale, CGFloat captionAmount, CGFloat contentAlpha) {
    // UIKit 会在布局时重新写图标的 frame。只变换按钮子层，两个副本的原生图标都能保留自己的布局。
    CATransform3D iconOnly = CATransform3DMakeScale(glyphScale / sx, glyphScale / sy, 1.0);
    CATransform3D withCaption = iconOnly;
    withCaption.m42 = -7.0 * captionAmount / sy;
    // 标题以按钮中心为原点，抵消图标的缩放和上移，使文字保持原字号、基线随胶囊收拢。
    CGAffineTransform text = CGAffineTransformIdentity;
    if (captionAmount > 0.0) {
        text = CGAffineTransformMake(1.0 / glyphScale, 0, 0, 1.0 / glyphScale,
                                     0, (13.0 - withCaption.m42) / withCaption.m22);
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (DKFeedDockItemView *part in gFeedDockItems) {
        UILabel *caption = part.caption;
        BOOL hasCaption = caption && !caption.hidden;
        CATransform3D contents = hasCaption ? withCaption : iconOnly;
        CALayer *layer = part.buttonLayer;
        if (layer && !CATransform3DEqualToTransform(layer.sublayerTransform, contents)) layer.sublayerTransform = contents;
        if (part.icon.alpha != contentAlpha) part.icon.alpha = contentAlpha;
        if (hasCaption) {
            if (caption.alpha != captionAmount) caption.alpha = captionAmount;
            if (captionAmount > 0.0 && !CGAffineTransformEqualToTransform(caption.transform, text)) caption.transform = text;
        }
    }
    [CATransaction commit];
}

static void DKGlassSetViewGeometry(UIView *view, CGAffineTransform transform, CGPoint center) {
    if (!CGAffineTransformEqualToTransform(view.transform, transform)) view.transform = transform;
    if (!CGPointEqualToPoint(view.center, center)) view.center = center;
}

static CGFloat DKGlassFeedRestTarget(BOOL compact) {
    if (!compact) return 0.0;
    if (gHostSide != DKTabBarCollapseSideSiriai) return 1.0;
    return gSiriaiFadingLine ? DKSiriaiHiddenProgress : DKSiriaiWhiteProgress;
}

static void DKGlassStartFeedDisplayLink(void);

static void DKGlassScheduleSiriaiFade(void) {
    NSUInteger ticket = ++gSiriaiFadeGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (ticket != gSiriaiFadeGeneration || gFeedFollowing || !gSiriaiHidesLine || !gFeedCompact) return;
        gSiriaiFadingLine = YES;
        gSiriaiMaterialBegan = 0.0;
        DKGlassStartFeedDisplayLink();
    });
}

static void DKGlassApplySiriaiSurface(DKSiriaiDockGeometry shape) {
    // 白色从原玻璃上连续淡入，到纯白时隐藏下方透镜和角标。
    CGFloat glassAlpha = shape.whiteAmount == 1.0 ? 0.0 : shape.surfaceAlpha;
    if (gPlatter.alpha != glassAlpha) gPlatter.alpha = glassAlpha;

    float fillAlpha = (float)(shape.whiteAmount * shape.surfaceAlpha);
    if (fillAlpha == 0.0f && gSiriaiMinimumFill.opacity == 0.0f) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (fillAlpha > 0.0f) {
        if (!gSiriaiMinimumFill) {
            gSiriaiMinimumFill = [CALayer layer];
            gSiriaiMinimumFill.backgroundColor = UIColor.whiteColor.CGColor;
            gSiriaiMinimumFill.zPosition = 1.0;
            [gBar.layer addSublayer:gSiriaiMinimumFill];
        }
        // 用压缩后的尺寸绘制原胶囊的轮廓，抵消宿主缩放以保留圆形端帽。
        CGPoint center = CGPointMake(CGRectGetMidX(gCapsuleFrame), CGRectGetMidY(gCapsuleFrame));
        gSiriaiMinimumFill.position = [gBar convertPoint:center fromView:gDouyinBar];
        gSiriaiMinimumFill.bounds = CGRectMake(0.0, 0.0, shape.width, shape.height);
        gSiriaiMinimumFill.cornerRadius = shape.height * 0.5;
        [gSiriaiMinimumFill setAffineTransform:CGAffineTransformInvert(gBar.transform)];
    }
    gSiriaiMinimumFill.opacity = fillAlpha;
    [CATransaction commit];
}

static void DKGlassApplySiriaiMotion(CGFloat progress) {
    CGRect group = gFeedCapsuleAtRest;
    BOOL hasCamera = !CGRectIsEmpty(gFeedCameraAtRest);
    if (hasCamera) group = CGRectUnion(group, gFeedCameraAtRest);
    CGFloat width = CGRectGetWidth(gFeedCapsuleAtRest), height = CGRectGetHeight(gFeedCapsuleAtRest);
    if (width <= 0.0 || height <= 0.0) return;
    CGFloat x = CGRectGetMinX(group), y = CGRectGetMinY(group);
    DKSiriaiDockGeometry shape = DKSiriaiDockShape(width, height, hasCamera ? CGRectGetWidth(gFeedCameraAtRest) : 0.0,
        hasCamera ? kDKPlusKeyGap : 0.0, CGRectGetMaxY(gDouyinBar.bounds) - y, progress);
    DKSiriaiApplyRebound(&shape, gFeedOvertravel, CGRectGetWidth(group),
        CGRectGetWidth(gFeedCameraAtRest), CGRectGetMaxY(gDouyinBar.bounds) - y);
    if (gSiriaiOpeningMaterial > 1.0) DKSiriaiSetDockMaterial(&shape, gSiriaiOpeningMaterial);
    CGPoint pivot = CGPointMake(CGRectGetMidX(gFeedCapsuleAtRest), CGRectGetMidY(gFeedCapsuleAtRest));
    CGPoint target = CGPointMake(x + shape.centerX, y + shape.centerY);
    CGFloat sx = shape.width / width, sy = shape.height / height;
    CGPoint center = CGPointMake(target.x + (gFeedHostAtRest.x - pivot.x) * sx,
                                 target.y + (gFeedHostAtRest.y - pivot.y) * sy);
    DKGlassSetViewGeometry(gBar, CGAffineTransformMakeScale(gFeedBaseScale * sx, gFeedBaseScale * sy), center);
    gCapsuleFrame = CGRectMake(target.x - shape.width * 0.5, target.y - shape.height * 0.5, shape.width, shape.height);
    DKGlassApplySiriaiSurface(shape);
    BOOL controlsHidden = shape.contentAlpha < 0.10;
    if (gBar.accessibilityElementsHidden != controlsHidden) gBar.accessibilityElementsHidden = controlsHidden;
    CGFloat glyphScale = MAX(0.001, shape.glyphScale);
    DKGlassApplyFeedItems(sx, sy, glyphScale, shape.captionAmount, shape.contentAlpha);
    if (hasCamera) {
        CGFloat cameraScale = MAX(0.001, shape.cameraScale);
        center = CGPointMake(x + shape.cameraX, y + shape.cameraY);
        DKGlassSetViewGeometry(gPlusKey, CGAffineTransformMakeScale(cameraScale, cameraScale), center);
        CGAffineTransform cameraGlyph = CGAffineTransformMakeScale(glyphScale / cameraScale, glyphScale / cameraScale);
        if (!CGAffineTransformEqualToTransform(gPlusIcon.transform, cameraGlyph)) gPlusIcon.transform = cameraGlyph;
        if (!CGAffineTransformEqualToTransform(gPlusAccent.transform, cameraGlyph)) gPlusAccent.transform = cameraGlyph;
        if (gPlusKey.alpha != shape.contentAlpha) gPlusKey.alpha = shape.contentAlpha;
        if (gPlusKey.accessibilityElementsHidden != controlsHidden) gPlusKey.accessibilityElementsHidden = controlsHidden;
    }
}

// 拖动和回弹只更新现有视图的变换与透明度。UITabBar 的布局、图标和选中透镜都留在稳定的坐标系里。
static void DKGlassApplyFeedMotion(CGFloat progress) {
    CGFloat width = CGRectGetWidth(gFeedCapsuleAtRest);
    if (width <= 0.0) return;
    if (gSiriaiOpeningMaterial > 1.0) {
        gSiriaiOpeningMaterial = DKSiriaiMaterialAfterTravel(gSiriaiOpeningMaterial, gFeedProgress, progress);
    }
    gFeedProgress = progress;
    if (gHostSide == DKTabBarCollapseSideSiriai) {
        DKGlassApplySiriaiMotion(progress);
        return;
    }
    progress += gFeedOvertravel;
    CGFloat sx = 1.0 + (gFeedCompactCapsuleWidth / width - 1.0) * progress;
    CGFloat sy = 1.0 - (1.0 - kDKFeedCompactHeight) * progress;
    CGFloat height = CGRectGetHeight(gFeedCapsuleAtRest);
    BOOL hasCamera = !CGRectIsEmpty(gFeedCameraAtRest);
    CGFloat camera = hasCamera ? CGRectGetWidth(gFeedCameraAtRest) : 0.0;
    CGFloat gap = hasCamera ? kDKPlusKeyGap : 0.0;
    CGFloat groupCenterX = CGRectGetMinX(gFeedCapsuleAtRest) + (width + gap + camera) / 2.0;
    CGFloat left = groupCenterX - (width * sx + gap + camera * sy) / 2.0;
    CGPoint baseCenter = CGPointMake(CGRectGetMidX(gFeedCapsuleAtRest), CGRectGetMidY(gFeedCapsuleAtRest));
    CGPoint capsuleCenter = CGPointMake(left + width * sx / 2.0, baseCenter.y);
    CGPoint center = CGPointMake(capsuleCenter.x + (gFeedHostAtRest.x - baseCenter.x) * sx,
                                 capsuleCenter.y + (gFeedHostAtRest.y - baseCenter.y) * sy);
    DKGlassSetViewGeometry(gBar, CGAffineTransformMakeScale(gFeedBaseScale * sx, gFeedBaseScale * sy), center);
    gCapsuleFrame = CGRectMake(left, capsuleCenter.y - height * sy / 2.0, width * sx, height * sy);

    CGFloat compact = MIN(1.0, MAX(0.0, progress));
    CGFloat alpha = 1.0 - DKSiriaiSmoothstep(0.0, 0.80, compact);
    CGFloat glyphScale = 1.0 - 0.09 * compact;
    DKGlassApplyFeedItems(sx, sy, glyphScale, alpha, 1.0);
    if (hasCamera) {
        CGPoint cameraCenter = CGPointMake(left + width * sx + gap + camera * sy / 2.0,
                                           CGRectGetMidY(gFeedCameraAtRest));
        DKGlassSetViewGeometry(gPlusKey, CGAffineTransformMakeScale(sy, sy), cameraCenter);
        CGAffineTransform cameraGlyph = CGAffineTransformMakeScale(glyphScale / sy, glyphScale / sy);
        if (!CGAffineTransformEqualToTransform(gPlusIcon.transform, cameraGlyph)) gPlusIcon.transform = cameraGlyph;
        if (!CGAffineTransformEqualToTransform(gPlusAccent.transform, cameraGlyph)) gPlusAccent.transform = cameraGlyph;
    }
}

// 胶囊与拍摄圆键作为一组在抖音底栏内水平居中，项目少了只缩短胶囊、不拉长。
// UITabBar 宽度按目标胶囊宽 + 两侧内缩写入后立即布局再量；量到的值变了就按新值再来一轮，首帧也一次到位。
//
// 尺寸设置：胶囊高 62pt 由 UIKit 内部决定，改 platter 或 UITabBar 的 frame 都会被写回，
// 「胶囊高度」只能对整个 UITabBar 等比缩放，图标、文字、选中透镜随之缩放；拍摄圆键是自建视图，直接改直径。
// 两者都以默认几何的底边为锚，离屏幕底边的距离不变。
//
// UITabBar 带变换后 frame 没有定义，宽度写 bounds、位置写 center。定位用实测胶囊宽，
// 平移与缩放都不改 bounds，不会再触发重排。写入先比较，不会形成布局环。
static void DKGlassLayoutGlass(AWENormalModeTabBar *douyinBar, NSUInteger reference) API_AVAILABLE(ios(26.0)) {
    CGSize size = douyinBar.bounds.size;
    if (DKGlassMetricChanged(size.width, gMetricsBarWidth)) {
        gMetrics = kDKGlassFallbackMetrics;
        gMetricsBarWidth = size.width;
        gInsetMeasured = NO;
    }

    // 拍摄按钮被移除时圆键一并隐藏。
    BOOL available = gPlusButton != nil;
    BOOL hidePlus = !available || gNativeCoverActive;
    if (gPlusKey.isHidden != hidePlus) gPlusKey.hidden = hidePlus;

    CGFloat capsuleScale = DKGlassSizeFactor(DKKeyGlassTabBarCapsuleHeight);
    CGFloat plusScale = DKGlassSizeFactor(DKKeyGlassTabBarPlusSize);
    CGFloat length = DKGlassSizeFactor(DKKeyGlassTabBarCapsuleLength);
    NSUInteger count = gBar.items.count;
    UIView *host = DKGlassHostView();
    UIView *platterView = nil;
    Class buttonClass = NSClassFromString(kDKTabButtonClass);
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    for (NSUInteger pass = 0; pass < 2; pass++) {
        gGeometryTarget = DKGlassCapsuleWidth(count, reference, size.width, length);
        CGFloat barWidth = gGeometryTarget + 2.0 * gMetrics.inset;
        CGRect barBounds = host.bounds;
        if (fabs(CGRectGetWidth(barBounds) - barWidth) > 0.01 || CGRectGetHeight(barBounds) != size.height) {
            host.bounds = CGRectMake(0.0, 0.0, barWidth, size.height);
        }
        [host layoutIfNeeded];
        platterView = DKGlassFindPlatter(gBar);
        [buttons removeAllObjects];
        DKGlassCollectTabButtons(platterView, buttonClass, buttons);
        if (!DKGlassMeasure(platterView, buttons, count, length)) break;
    }
    gGeometryCount = count;
    gGeometryReference = reference;
    gPlatter = platterView;
    // 找到 platter 就顺手把它的玻璃换成 Clear。放在所有提前 return 之前：
    // 拍摄按钮被移除时下面会早退，但胶囊材质照样要生效。
    BOOL changedGlass = DKGlassApplyPlatterGlass(platterView, gGlassStyle);
    UIView *collapsePlatter = DKGlassFindCollapsePlatter();
    DKGlassApplyPlatterGlass(collapsePlatter, gGlassStyle);

    // 实测量都在 UITabBar 自身坐标里，不受它的缩放影响。
    CGRect platter = platterView ? [platterView convertRect:platterView.bounds toView:gBar] : CGRectZero;
    BOOL measured = CGRectGetWidth(platter) > 0.0;
    CGFloat capsule = measured ? CGRectGetWidth(platter) : gGeometryTarget;
    CGFloat capsuleX = measured ? CGRectGetMinX(platter) : gMetrics.inset;
    // 默认几何下胶囊的底边；UITabBar 不缩放时 y 为 0，两套坐标同值。
    CGFloat bottom = gMetrics.top + gMetrics.height;
    CGFloat capsuleWidth = capsule * capsuleScale;
    CGFloat diameter = gMetrics.height * plusScale;
    gGeometryMeasured = capsule;

    // 纵向取默认胶囊带：iPad 两侧元素按钮按它排高度，不随尺寸设置变化。
    CGFloat group = capsuleWidth + (available ? kDKPlusKeyGap + diameter : 0.0);
    CGRect groupFrame = CGRectMake((size.width - group) / 2.0, gMetrics.top, group, gMetrics.height);
    // iPad 可把玻璃组靠到左端 / 右端，两侧元素按钮随之重排（见 DKGlassPadElements.xm）。
    groupFrame.origin.x = DKGlassPadGroupLeft(douyinBar, groupFrame);
    CGFloat left = CGRectGetMinX(groupFrame);
    CGFloat capsuleHeight = gMetrics.height * capsuleScale;
    CGRect capsuleFrame = CGRectMake(left, bottom - capsuleHeight, capsuleWidth, capsuleHeight);
    BOOL followsFeed = DKTabBarCollapseUsesFeedMotion(gHostSide);
    CGRect previousCapsule = followsFeed ? gFeedCapsuleAtRest : gCapsuleFrame;
    if (gCapsuleBar != douyinBar || !CGRectEqualToRect(previousCapsule, capsuleFrame)) {
        gCapsuleBar = douyinBar;
        // 底栏可能比作品行晚布局。完成本轮底栏布局后，用新边缘刷新栏目。
        dispatch_async(dispatch_get_main_queue(), ^{ DKProgressOffsetRefresh(); DKPlaybackCleanRefresh(); });
    }
    CGRect barBounds = host.bounds;
    CGPoint center = CGPointMake(left - capsuleScale * (capsuleX - CGRectGetMidX(barBounds)),
                                bottom - capsuleScale * (bottom - CGRectGetMidY(barBounds)));
    CGRect keyFrame = CGRectMake(left + capsuleWidth + kDKPlusKeyGap, bottom - diameter, diameter, diameter);
    if (followsFeed) {
        gFeedBaseScale = capsuleScale;
        gFeedCapsuleAtRest = capsuleFrame;
        gFeedHostAtRest = center;
        gFeedCameraAtRest = available ? keyFrame : CGRectZero;
        CGFloat accessory = available ? kDKPlusKeyGap + diameter * kDKFeedCompactHeight : 0.0;
        gFeedCompactCapsuleWidth = MAX(MIN(capsuleWidth, count * 44.0), group * kDKFeedCompactWidth - accessory);
        if (gHostSide == DKTabBarCollapseSideSiriai) {
            BOOL hideLine = DKPrefBool(DKKeySiriaiHideLine);
            if (hideLine != gSiriaiHidesLine) {
                BOOL wasFading = gSiriaiFadingLine;
                gSiriaiHidesLine = hideLine;
                gSiriaiFadingLine = NO;
                gSiriaiFadeGeneration++;
                if (wasFading && !hideLine && !gFeedFollowing && gFeedCompact) {
                    gSiriaiMaterialBegan = 0.0;
                    DKGlassStartFeedDisplayLink();
                }
                if (!gFeedFollowing && !gFeedDisplayLink && gFeedCompact && hideLine) DKGlassScheduleSiriaiFade();
            }
            if (!gFeedFollowing && !gFeedDisplayLink) gFeedProgress = DKGlassFeedRestTarget(gFeedCompact);
        }
        // 只复用本轮最终量过的按钮；材质切换可能替换内容，需重新读取。
        if (changedGlass) {
            [buttons removeAllObjects];
            DKGlassCollectTabButtons(platterView, buttonClass, buttons);
        }
        DKGlassPrepareFeedItems(platterView, buttons);
        if (available) {
            CGRect bounds = CGRectMake(0.0, 0.0, diameter, diameter);
            if (!CGRectEqualToRect(gPlusKey.bounds, bounds)) gPlusKey.bounds = bounds;
        }
        DKGlassApplyFeedMotion(gFeedProgress);
    } else {
        gCapsuleFrame = capsuleFrame;
        DKGlassSetViewGeometry(host, CGAffineTransformMakeScale(capsuleScale, capsuleScale), center);
        DKGlassPlaceCollapsePlatter(collapsePlatter, size.width, left, capsuleX, capsuleScale);
        DKGlassPadElementsLayout(douyinBar, groupFrame);
        if (available && !CGRectEqualToRect(gPlusKey.frame, keyFrame)) gPlusKey.frame = keyFrame;
    }
    if (!available) return;

    CGFloat plusAlpha = gCollapsed ? 0.0 : 1.0;
    if (gHostSide != DKTabBarCollapseSideSiriai && gPlusKey.alpha != plusAlpha) gPlusKey.alpha = plusAlpha;

    CGRect bounds = gPlusKey.bounds;
    CGFloat iconInset = DKGlassPlusIconInset();
    CGRect iconFrame = CGRectInset(bounds, iconInset, iconInset);
    CGRect iconBounds = (CGRect){ CGPointZero, iconFrame.size };
    CGPoint iconCenter = CGPointMake(CGRectGetMidX(iconFrame), CGRectGetMidY(iconFrame));
    if (!CGRectEqualToRect(gPlusIcon.bounds, iconBounds)) gPlusIcon.bounds = iconBounds;
    if (!CGRectEqualToRect(gPlusAccent.bounds, iconBounds)) gPlusAccent.bounds = iconBounds;
    if (!CGPointEqualToPoint(gPlusIcon.center, iconCenter)) gPlusIcon.center = iconCenter;
    if (!CGPointEqualToPoint(gPlusAccent.center, iconCenter)) gPlusAccent.center = iconCenter;
    if (!CGRectEqualToRect(gPlusHit.frame, bounds)) gPlusHit.frame = bounds;

    DKGlassSyncPlusIcon(gPlusButton);
}

// 抖音自绘底栏的内容隐去：背景层与按钮都不可见、不接收触摸，交互交给覆盖其上的玻璃底栏。
// 只动内容，不动底栏自身的 hidden/alpha——那是抖音的显隐状态，玻璃底栏靠继承跟随它。
//
// 驱动点是抖音底栏的 layoutSubviews，每帧都会走到这里，因此所有写入都必须先比较：
// 值没变还照写会让 UITabBar 反复重新布局，把系统的选中状态与长按拖动手势冲掉。
static void DKGlassSetDouyinContentVisible(AWENormalModeTabBar *douyinBar, NSArray *buttons, BOOL visible) {
    float opacity = visible ? 1.0f : 0.0f;
    NSArray *backdrops = @[ DKGlassValue(douyinBar, @"backgroundView") ?: NSNull.null,
                            DKGlassValue(douyinBar, @"awe_blurView") ?: NSNull.null,
                            DKGlassValue(douyinBar, @"separatorLine") ?: NSNull.null,
                            DKGlassValue(douyinBar, @"skinContainerView") ?: NSNull.null ];
    for (id backdrop in backdrops) {
        if (![backdrop isKindOfClass:UIView.class]) continue;
        CALayer *layer = ((UIView *)backdrop).layer;
        if (layer.opacity != opacity) layer.opacity = opacity;
    }
    // iPad 紧凑底板沿用可复位遮罩，保留宿主的透明度与取色更新。
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        UIView *compactBackground = DKGlassValue(douyinBar, @"compactModeBackgroundView");
        DKAdjustFade(compactBackground, visible ? 1.0 : 0.0, compactBackground.bounds.size);
    }
    for (id button in buttons) {
        if (![button isKindOfClass:UIView.class]) continue;
        UIView *view = button;
        if (view.layer.opacity != opacity) view.layer.opacity = opacity;
        // 抖音切换首页键内容时对整颗按钮做 alpha 0→1 动画（fillMode both），写回 model 值盖不住
        // presentation；全透明 mask 不随动画变化。宿主自带 mask 时 DKAdjustFade 不覆盖。
        if (DKAdjustFadeFactor(view) != opacity) DKAdjustFade(view, opacity, CGSizeZero);
        if (view.userInteractionEnabled != visible) view.userInteractionEnabled = visible;
    }
}

// 4+1 参考态里胶囊的项目数：当前在镜像的项目，加上被「移除底栏项目」隐藏的。
// 抖音或其他插件自己藏起的按钮不算，那不是参考态的一部分。
static NSUInteger DKGlassReferenceCount(NSArray *buttons) {
    NSUInteger count = 0;
    for (id button in buttons) {
        UIView *view = [button isKindOfClass:UIView.class] ? button : nil;
        if (!view.superview) continue;
        if ([DKGlassValue(button, @"type") longLongValue] == kDKPlusButtonType) continue;
        if (!view.isHidden || DKTabBarRemovalHides(view)) count++;
    }
    return count;
}

#pragma mark - 挂载与拆除

static void DKGlassTeardown(AWENormalModeTabBar *douyinBar, NSArray *buttons) {
    DKGlassSetDouyinContentVisible(douyinBar, buttons, YES);
    DKTabBarCollapseDetach();
    [gFeedDisplayLink invalidate];
    gFeedDisplayLink = nil;
    gFeedProgress = 0.0;
    gFeedFollowing = NO;
    gFeedReleaseMotion.duration = 0.0;
    gFeedOvertravel = 0.0;
    gFeedElasticExtent = 0.0;
    gFeedLastEndpoint = 0;
    gFeedLandingBegan = 0.0;
    gSiriaiMaterialBegan = 0.0;
    [gSiriaiMinimumFill removeFromSuperlayer];
    gSiriaiMinimumFill = nil;
    gSiriaiOpeningMaterial = 1.0;
    gSiriaiHidesLine = NO;
    gSiriaiFadingLine = NO;
    gSiriaiFadeGeneration++;
    gFeedCapsuleAtRest = CGRectZero;
    gFeedCameraAtRest = CGRectZero;
    gFeedDockItems = nil;
    [DKGlassHostView() removeFromSuperview];
    [gPlusKey removeFromSuperview];
    gBarHost.delegate = nil;
    gBarHost = nil;
    gHostSide = DKTabBarCollapseSideOff;
    gCollapsed = NO;
    gFeedCompact = NO;
    gFeedSelectedTab = nil;
    gCollapsePlatter = nil;
    gCollapseDot = nil;
    gBar = nil;
    gNativeCoverActive = NO;
    gCapsuleBar = nil;
    gCapsuleFrame = CGRectZero;
    gPlatter = nil;
    gPlusKey = nil;
    gPlusIcon = nil;
    gPlusAccent = nil;
    gPlusStyleApplied = DKPlusStyleDefault;
    gPlusHit = nil;
    gPlusButton = nil;
    gPlusSourceIcon = nil;
    gProxy = nil;
    gItemKinds = nil;
    gItemButtons = nil;
    gItemTabIDs = nil;
    gSignature = nil;
    // 重新开启时材质要能重新装上；platter 玻璃的记录挂在 platter 上，随新底栏一起重建。
    // 探测结果不复位，那是设备能力，一次为准。
    gGlassStyle = UIUserInterfaceStyleUnspecified;
    gInkStyle = UIUserInterfaceStyleUnspecified;
    gInkHostColor = nil;
    gPlusIconInkStyle = UIUserInterfaceStyleUnspecified;
    // 玻璃底栏是可视化的落位基准，它一撤可视化必须跟着撤，否则会留下一层孤儿视图。
    DKAudioVisualizerLayout(douyinBar);
    DKGlassPadElementsLayout(douyinBar, CGRectNull);
}

// 不写 UITabBar 的 delegate / items：控制器管理的底栏写入会抛异常。
static void DKGlassMakeBar(DKTabBarCollapseSide side, CGRect frame) API_AVAILABLE(ios(26.0)) {
    gHostSide = side;
    if (side == DKTabBarCollapseSideOff || DKTabBarCollapseUsesFeedMotion(side)) {
        gBar = [[UITabBar alloc] initWithFrame:frame];
        gBar.delegate = gProxy;
        return;
    }
    gBarHost = [[UITabBarController alloc] init];
    gBarHost.delegate = gProxy;
    gBarHost.tabBarMinimizeBehavior = UITabBarMinimizeBehaviorOnScrollDown;
    gBarHost.view.backgroundColor = UIColor.clearColor;
    gBarHost.view.frame = frame;
    gBar = gBarHost.tabBar;
    gCollapseDot = [[UIView alloc] init];
    gCollapseDot.layer.cornerRadius = kDKCollapseDotSide / 2.0;
    gCollapseDot.userInteractionEnabled = NO;
    gCollapseDot.hidden = YES;
}

// 整个功能只在 iOS 26 及以上成立——低版本没有 UIGlassEffect，装上去只是一条没有玻璃的
// UITabBar 盖住抖音底栏，比原生还差。故在此一处挡住，各 helper 用 API_AVAILABLE 标注。
static void DKGlassUpdate(AWENormalModeTabBar *douyinBar) API_AVAILABLE(ios(26.0)) {
    // 抖音换过底栏实例时，先把旧那条的内容还原——玻璃底栏只会跟着新实例走，
    // 旧实例的按钮若停在 opacity=0，它再次出现时就是一条空底栏。
    AWENormalModeTabBar *previousBar = gDouyinBar;
    if (previousBar && previousBar != douyinBar && gBar) {
        DKGlassSetDouyinContentVisible(
            previousBar, DKGlassValue(previousBar, @"tabBarButtons"), YES);
        DKGlassPadElementsLayout(previousBar, CGRectNull);
    }
    gDouyinBar = douyinBar;

    NSArray *buttons = DKGlassValue(douyinBar, @"tabBarButtons");
    if (!DKGlassTabBarEnabled()) {
        if (!gBar) return;
        DKGlassTeardown(douyinBar, buttons);
        return;
    }
    // 动态收缩档位决定底栏由谁持有，档位变了拆掉重建。
    DKTabBarCollapseSide side = DKTabBarCollapseCurrentSide();
    if (gBar && side != gHostSide) DKGlassTeardown(douyinBar, buttons);
    // 场景监听不撤：handler 只在 gBar 存在时才动手，重新开启开关后照旧生效。

    UITabBarController *controller = DKGlassControllerForView(douyinBar);
    if (!controller) return;

    if (!gBar) {
        gProxy = [[DKGlassTabBarProxy alloc] init];
        // 不碰 appearance：实测出厂态与装了 Regular backgroundEffect 渲染逐像素相同，
        // 悬浮 provider 不读这个旧 API。材质统一由 DKGlassApplyPlatterGlass 决定。
        DKGlassMakeBar(side, douyinBar.bounds);
        gPlusKey = DKGlassMakePlusKey(gProxy);
    }
    if (gBarHost || DKTabBarCollapseUsesFeedMotion(side)) DKTabBarCollapseAttach(controller.view);
    if (DKTabBarCollapseUsesFeedMotion(side)
        && (previousBar != douyinBar || gFeedSelectedTab != controller.selectedViewController)) {
        // 首次挂载可能晚于原生视频表的手势开始。换表或切 tab 才丢弃已有手势。
        if (gFeedSelectedTab || (previousBar && previousBar != douyinBar)) DKTabBarCollapseResetFeedGesture();
        gFeedSelectedTab = controller.selectedViewController;
        DKGlassTabBarSetFeedCompact(NO, NO);
    }

    // 作为子视图挂在抖音底栏内：显隐/透明度/位置全部随父视图继承。
    UIView *host = DKGlassHostView();
    if (host.superview != douyinBar) [douyinBar addSubview:host];
    if (gPlusKey.superview != douyinBar) [douyinBar addSubview:gPlusKey];
    // 只在没有原生业务覆盖层时置顶；原生接管底栏时两块玻璃一起让位。
    DKTabBarNativeCoverOrder(douyinBar, host, gPlusKey);

    DKGlassObserveStyle(douyinBar);
    // 监听之外再逐帧比对一次：冷启动首帧与刚挂上时都没有 trait 变化事件可等。
    DKGlassApplyStyle(douyinBar.window.windowScene.traitCollection.userInterfaceStyle);
    // 取色排在最前：标题图按极性渲染，拍摄图标着色也要用这一步定下的极性。
    DKGlassApplyInk(DKGlassInkStyleFor(buttons, (NSInteger)controller.selectedIndex, gGlassStyle));
    DKGlassSyncItems(controller, buttons);
    DKGlassSyncNativeCover(douyinBar);
    DKGlassLayoutGlass(douyinBar, DKGlassReferenceCount(buttons));
    DKGlassSetDouyinContentVisible(douyinBar, buttons, NO);
    // 放在最后：可视化的环绕轮廓要用 DKGlassLayoutGlass 刚算完的胶囊与圆键几何。
    DKAudioVisualizerLayout(douyinBar);
}

void DKGlassTabBarRefresh(void) {
    AWENormalModeTabBar *bar = gDouyinBar;
    if (!bar) return;
    if (@available(iOS 26.0, *)) DKGlassUpdate(bar);
}

#pragma mark - 动态收缩

BOOL DKGlassTabBarFeedCompact(void) {
    return gFeedCompact;
}

static CGFloat DKGlassTabBarFeedProgress(void) {
    return MIN(1.0, MAX(0.0, gFeedProgress)) + gFeedOvertravel;
}

static void DKGlassPickUpSiriaiMaterial(void) {
    if (gHostSide == DKTabBarCollapseSideSiriai && gFeedProgress > 1.0) {
        gSiriaiOpeningMaterial = gFeedProgress;
        gFeedProgress = 1.0;
    }
}

static void DKGlassFinishFeedMotion(void) {
    [gFeedDisplayLink invalidate];
    gFeedDisplayLink = nil;
    gFeedLastFrame = 0.0;
    gFeedDragVelocity = 0.0;
    gFeedReleaseMotion.duration = 0.0;
    gFeedLandingBegan = 0.0;
    gFeedLastEndpoint = gFeedCompact ? 1 : 0;
    gFeedOvertravel = 0.0;
    gFeedElasticExtent = 0.0;
    gSiriaiMaterialBegan = 0.0;
    gSiriaiOpeningMaterial = 1.0;
    DKGlassApplyFeedMotion(DKGlassFeedRestTarget(gFeedCompact));
    if (gSiriaiHidesLine && gFeedCompact && !gSiriaiFadingLine) DKGlassScheduleSiriaiFade();
    DKGlassSyncBadges();
    DKAudioVisualizerLayout(gDouyinBar);
    // 进度条避让取当前胶囊尺寸；作品信息栈只在底栏基准布局改变时重排。
    dispatch_async(dispatch_get_main_queue(), ^{ DKProgressOffsetRefresh(); });
}

@interface DKFeedDockSpring : NSObject
- (void)advance:(CADisplayLink *)link;
@end

@implementation DKFeedDockSpring
- (void)advance:(CADisplayLink *)link {
    CFTimeInterval now = link.targetTimestamp;
    CFTimeInterval last = gFeedLastFrame > 0.0 ? gFeedLastFrame : link.timestamp;
    double dt = MIN(1.0 / 30.0, MAX(0.0, now - last));
    gFeedLastFrame = now;
    double goal = gFeedFollowing ? gFeedDragTarget : (gFeedCompact ? 1.0 : 0.0);
    double shown = DKGlassTabBarFeedProgress();

    if (gFeedLandingBegan == 0.0 && shown != goal) {
        // 离开一小段后才允许同一端再回弹。到位后不动或直接松手均不会重播。
        if (fabs(shown - gFeedLastEndpoint) > kDKFeedLandingRange) gFeedLastEndpoint = -1;
        BOOL endpoint = goal == 0.0 || goal == 1.0;
        BOOL approaching = gFeedReleaseMotion.duration == 0.0 ||
            (gFeedReleaseElapsed >= 1.0 / 30.0 && (goal - shown) * gFeedDragVelocity > 0.0);
        if (approaching && endpoint && goal != gFeedLastEndpoint && shown >= 0.0 && shown <= 1.0
            && fabs(goal - shown) <= kDKFeedLandingRange && !UIAccessibilityIsReduceMotionEnabled()) {
            gFeedLastEndpoint = (NSInteger)goal;
            gFeedLandingFrom = shown;
            gFeedLandingBegan = now - dt;
            gFeedElasticExtent = 0.0;
            gFeedReleaseMotion.duration = 0.0;
        }
    }

    if (gFeedLandingBegan > 0.0 || gFeedReleaseMotion.duration > 0.0 || shown != goal) {
        if (gFeedLandingBegan > 0.0) {
            double elapsed = now - gFeedLandingBegan;
            shown = DKFeedLandingSample(gFeedLandingFrom, goal, gFeedDragVelocity, elapsed);
            if (elapsed >= DKFeedLandingDuration) {
                gFeedLandingBegan = 0.0;
                gFeedDragVelocity = 0.0;
                gFeedDirectTracking = gFeedFollowing;
                gFeedSampleProgress = goal;
                gFeedInputTimeLeft = 0.0;
                gFeedElasticExtent = 0.0;
            }
        } else if (gFeedReleaseMotion.duration > 0.0) {
            gFeedReleaseElapsed += dt;
            double next = DKFeedReleaseSample(gFeedReleaseMotion, goal, gFeedReleaseElapsed);
            if (dt > 0.0) gFeedDragVelocity = (next - shown) / dt;
            shown = next;
            if (gFeedReleaseElapsed >= gFeedReleaseMotion.duration) {
                gFeedReleaseMotion.duration = 0.0;
                gFeedDragVelocity = 0.0;
            }
        } else if (gFeedFollowing && gFeedDirectTracking) {
            gFeedSampleProgress = DKFeedSampleInput(gFeedSampleProgress, goal, dt, &gFeedInputTimeLeft);
            shown = DKFeedDirectStep(shown, gFeedSampleProgress, &gFeedDragVelocity, dt);
        } else {
            shown = DKFeedFollowStep(shown, goal, &gFeedDragVelocity, dt, gFeedFollowing);
        }
        // 越过端点的量只用于视图几何；Siriai 的 1 以上进度单独留给材质。
        double geometry = MIN(1.0, MAX(0.0, shown));
        gFeedOvertravel = shown - geometry;
        // 允许手指在本次已显示的回弹幅度内往返；离开该端的收尾区后便用正常边界。
        if (gFeedOvertravel > 0.0) gFeedElasticExtent = MAX(gFeedElasticExtent, gFeedOvertravel);
        else if (gFeedOvertravel < 0.0) gFeedElasticExtent = MIN(gFeedElasticExtent, gFeedOvertravel);
        else if ((gFeedElasticExtent > 0.0 && geometry < 1.0 - kDKFeedLandingRange)
                 || (gFeedElasticExtent < 0.0 && geometry > kDKFeedLandingRange)) gFeedElasticExtent = 0.0;
        DKGlassApplyFeedMotion(geometry);
        if (gFeedLandingBegan > 0.0 || gFeedReleaseMotion.duration > 0.0 || shown != goal) return;
    }

    if (gFeedFollowing) {
        // 连续手势事件之间保持刷新时钟。没有新位置时上面不会更新图层，手指停住后暂停。
        if (!gFeedDirectTracking || link.timestamp - gFeedLastDragTime >= 0.05) link.paused = YES;
        return;
    }
    CGFloat materialTarget = DKGlassFeedRestTarget(gFeedCompact);
    if (materialTarget > 1.0) {
        // 最小尺寸回稳的这一帧保持玻璃，从此帧起计时。中途重新拖动可接过当前颜色。
        if (gSiriaiMaterialBegan == 0.0) {
            gFeedElasticExtent = 0.0;
            gSiriaiMaterialStart = MAX(1.0, MAX(gFeedProgress, gSiriaiOpeningMaterial));
            gSiriaiOpeningMaterial = 1.0;
            gSiriaiMaterialBegan = now;
        }
        double t = (now - gSiriaiMaterialBegan) / (gSiriaiFadingLine ? 0.18 : 0.14);
        if (t < 1.0 && gSiriaiMaterialStart != materialTarget) {
            DKGlassApplyFeedMotion(gSiriaiMaterialStart + (materialTarget - gSiriaiMaterialStart) * t);
            return;
        }
    }
    DKGlassFinishFeedMotion();
}
@end

static void DKGlassStartFeedDisplayLink(void) {
    if (gFeedDisplayLink) {
        if (gFeedDisplayLink.paused) gFeedDisplayLink.paused = NO;
        return;
    }
    gFeedDisplayLink = [CADisplayLink displayLinkWithTarget:[DKFeedDockSpring new] selector:@selector(advance:)];
    if (@available(iOS 15.0, *)) {
        gFeedDisplayLink.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
    }
    [gFeedDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

BOOL DKGlassTabBarBeginFeedDrag(void) {
    if (!DKTabBarCollapseUsesFeedMotion(gHostSide) || !gBar.window || gNativeCoverActive) return NO;
    gFeedDirectTracking = gFeedDisplayLink && !gFeedDisplayLink.paused;
    DKGlassPickUpSiriaiMaterial();
    gFeedDisplayLink.paused = YES;
    gFeedLastFrame = 0.0;
    gFeedDragVelocity = 0.0;
    gFeedLandingBegan = 0.0;
    gSiriaiMaterialBegan = 0.0;
    gSiriaiFadingLine = NO;
    gSiriaiFadeGeneration++;
    gFeedFollowing = YES;
    gFeedReleaseMotion.duration = 0.0;
    gFeedLastDragDelta = 0.0;
    gFeedDragReversals = 0;
    gFeedPreviousInputInterval = 0.0;
    gFeedInputTimeLeft = 0.0;
    gFeedDragTarget = DKGlassTabBarFeedProgress();
    gFeedSampleProgress = gFeedDragTarget;
    return gFeedDirectTracking;
}

void DKGlassTabBarMoveFeedDrag(CGFloat delta) {
    if (!gFeedFollowing || delta == 0.0) return;
    CGFloat shown = DKGlassTabBarFeedProgress();
    BOOL turned = delta * gFeedLastDragDelta < 0.0;
    BOOL reversed = turned || delta * (gFeedDragTarget - shown) < 0.0;
    gFeedLastDragDelta = delta;
    if (gFeedLandingBegan > 0.0) {
        // 手指继续向端点推时保留回弹；第一笔反向位移直接以当前轮廓为原点。
        if ((gFeedLastEndpoint == 1 ? delta : -delta) > 0.0) return;
        gFeedLandingBegan = 0.0;
        reversed = YES;
    }
    // 同帧同向位移累加；换向时丢弃尚未显示的旧位移与速度。
    if (reversed) {
        gFeedDragVelocity = 0.0;
        gFeedDirectTracking = YES;
        gFeedDragTarget = shown;
        gFeedSampleProgress = shown;
    }
    CGFloat lower = MIN(0.0, gFeedElasticExtent), upper = 1.0 + MAX(0.0, gFeedElasticExtent);
    CFTimeInterval now = CACurrentMediaTime();
    double interval = now - gFeedLastDragTime;
    if (!gFeedDirectTracking || reversed) {
        gFeedPreviousInputInterval = 0.0;
        gFeedInputTimeLeft = 0.0;
    } else if (interval > 0.001) {
        // 连续两次同向采样慢于刷新时钟，才将这笔已收到的位移分帧显示。
        double frame = gFeedDisplayLink.targetTimestamp - gFeedDisplayLink.timestamp;
        BOOL sparse = frame > 0.0 && interval >= 1.5 * frame && interval <= 0.04
            && fabs(interval - gFeedPreviousInputInterval) <= 0.5 * frame;
        gFeedInputTimeLeft = sparse ? interval : 0.0;
        gFeedPreviousInputInterval = interval;
    }
    if (interval >= 0.08) {
        gFeedDragReversals = 0;
        turned = NO;
    }
    gFeedLastDragTime = now;
    gFeedDragTarget = MIN(upper, MAX(lower, gFeedDragTarget + delta));
    if (gFeedDragTarget != shown) {
        if (turned && gFeedDragReversals < 2) gFeedDragReversals++;
        if (gFeedDisplayLink.paused && now - gFeedLastFrame >= 0.08) {
            gFeedLastFrame = 0.0;
            gFeedDragVelocity = 0.0;
        }
        DKGlassStartFeedDisplayLink();
    }
}

void DKGlassTabBarEndFeedDrag(BOOL compact, CGFloat velocity) {
    if (!gFeedFollowing) return;
    if (gFeedDirectTracking && gFeedLandingBegan == 0.0 && gFeedLastDragDelta != 0.0
        && CACurrentMediaTime() - gFeedLastDragTime < 0.08) {
        double shown = DKGlassTabBarFeedProgress();
        double pending = gFeedDragTarget - gFeedSampleProgress;
        double speed = gFeedDragVelocity;
        if (pending * gFeedLastDragDelta > 0.0) {
            // 刚换向就松手，最后一笔位移可能还没有显示。用它估算速度，保持起点不动。
            double frame = gFeedDisplayLink.targetTimestamp - gFeedDisplayLink.timestamp;
            speed = pending / MAX(gFeedInputTimeLeft, frame > 0.0 ? frame : 1.0 / 60.0);
        }
        if (speed * gFeedLastDragDelta <= 0.0) speed = 0.0;
        if (speed == 0.0 && velocity * gFeedLastDragDelta > 0.0) speed = velocity;
        // 连续换向时用最后一次被接受的运动选择收尾端点。停留、取消及普通刷页沿用原来的端点判定。
        if (gFeedDragReversals >= 2 && speed != 0.0) compact = speed > 0.0;
        gFeedReleaseMotion = DKFeedMakeReleaseMotion(shown, compact ? 1.0 : 0.0, speed, gFeedElasticExtent);
        gFeedReleaseElapsed = 0.0;
    }
    DKGlassTabBarSetFeedCompact(compact, YES);
}

void DKGlassTabBarSetFeedCompact(BOOL compact, BOOL animated) {
    if (!DKTabBarCollapseUsesFeedMotion(gHostSide) || !gBar || (compact && gNativeCoverActive)) return;
    if (!compact) {
        DKGlassPickUpSiriaiMaterial();
    }
    if (gFeedFollowing || !compact) {
        gSiriaiFadingLine = compact && gSiriaiHidesLine && gFeedProgress >= 1.0
            && MAX(gFeedProgress, gSiriaiOpeningMaterial) > DKSiriaiWhiteProgress;
        gSiriaiFadeGeneration++;
    }
    CGFloat target = DKGlassFeedRestTarget(compact);
    if (gFeedCompact == compact && !gFeedFollowing && animated
        && (gFeedDisplayLink || target == gFeedProgress)) return;
    gFeedCompact = compact;
    gFeedFollowing = NO;

    if (gFeedLandingBegan > 0.0 && gFeedLastEndpoint != (compact ? 1 : 0)) {
        gFeedLandingBegan = 0.0;
        gFeedDragVelocity = 0.0;
    }
    if (!animated || !gBar.window || UIAccessibilityIsReduceMotionEnabled()
        || (gFeedReleaseMotion.duration == 0.0 && gFeedLandingBegan == 0.0 && gFeedOvertravel == 0.0 && target == gFeedProgress)) {
        DKGlassFinishFeedMotion();
        return;
    }
    gSiriaiMaterialBegan = 0.0;
    if (gFeedLandingBegan == 0.0 && CACurrentMediaTime() - gFeedLastFrame >= 0.08) {
        gFeedDragVelocity = 0.0;
        gFeedLastFrame = 0.0;
    }
    DKGlassStartFeedDisplayLink();
}

BOOL DKGlassTabBarFeedAllowsHit(UIView *bar, CGPoint point) {
    if (gFeedProgress <= 0.005 || gNativeCoverActive || bar != gCapsuleBar) return YES;
    if (gHostSide == DKTabBarCollapseSideSiriai && gBar.accessibilityElementsHidden) return NO;
    return CGRectContainsPoint(gCapsuleFrame, point)
        || (gPlusKey && !gPlusKey.isHidden && CGRectContainsPoint([gPlusKey convertRect:gPlusKey.bounds toView:bar], point));
}

// 拍摄键与系统形变同时淡入淡出；形变本身由 UIKit 完成。
static void DKGlassAnimatePlusKey(void) {
    [UIView animateWithDuration:0.4 delay:0.0 usingSpringWithDamping:0.86 initialSpringVelocity:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ gPlusKey.alpha = gCollapsed ? 0.0 : 1.0; } completion:nil];
    DKAudioVisualizerLayout(gDouyinBar);
}

// 系统没有公开手动收缩的方法，入口在 visual provider。系统改名时不收缩，底栏保持展开。
void DKGlassTabBarSetCollapsed(BOOL collapsed) {
    if (collapsed == gCollapsed || !gCollapsePlatter) return;
    static Ivar providerIvar;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ providerIvar = class_getInstanceVariable(UITabBar.class, "_visualProvider"); });
    id provider = providerIvar ? object_getIvar(gBar, providerIvar) : nil;
    SEL selector = NSSelectorFromString(@"setMinimized:");
    if (![provider respondsToSelector:selector]) return;

    // 图片先换好：圆键沿用选中项的图。
    gCollapsed = collapsed;
    DKGlassApplyItemImages();
    ((void (*)(id, SEL, BOOL))objc_msgSend)(provider, selector, collapsed);
    DKGlassAnimatePlusKey();
}

// 点圆键由系统直接展开，胶囊一显示就同步状态，拍摄键与系统形变同时开始。
void DKGlassTabBarPlatterDidShow(UIView *platter) {
    if (!gCollapsed || platter != gPlatter) return;
    gCollapsed = NO;
    DKGlassApplyItemImages();
    DKGlassAnimatePlusKey();
}

UIView *DKGlassTabBarCollapsePlatter(void) {
    return gCollapsePlatter;
}

CGRect DKGlassTabBarCollapseFrame(void) {
    return gCollapseFrame;
}

UIView *DKGlassTabBarCollapsedHitView(void) {
    return (gCollapsed && !gNativeCoverActive) ? gCollapsePlatter : nil;
}

#pragma mark - Hook

%group DKGlassTabBarHooks

%hook AWENormalModeTabBar

- (void)layoutSubviews {
    %orig;
    if (@available(iOS 26.0, *)) DKGlassUpdate(self);
}

%end

// 角标变化不一定伴随底栏重新布局（收到推送时就不会），故在抖音写入角标的两个入口上
// 立即重跑一次同步。逐帧同步只兜稳态。
%hook AWENormalModeTabBarGeneralButton

- (id)p_showBadgeWithStyle:(unsigned long long)style count:(long long)count text:(id)text config:(id)config {
    id result = %orig;
    if (gBar) DKGlassSyncBadges();
    return result;
}

- (void)hideBadge {
    %orig;
    if (gBar) DKGlassSyncBadges();
}

%end

// 这两个子视图是其他插件改底栏内容的落点：DYYY 在 TextView 里写 label.text 改标题，
// 在 BadgeContainerView 里把 DUXBadge 隐掉。见 DKGlassScheduleMirror。
%hook AWENormalModeTabBarTextView

- (void)layoutSubviews {
    %orig;
    DKGlassScheduleMirror();
}

// 抖音写文字色的两个入口（类信息实证；首页那颗的 AWENormalModeTabBarFeedView 继承本类、
// 不重写这两个方法，所以一处覆盖全部四颗）。挂布局读到的必然是写入之前的旧值——写色本身
// 不触发布局，beta3 首页因此一直停在上一页的样本上。%orig 之后排一次补读，合并调度保证
// 一轮最多跑一趟。两处各自记数：若某一个长期为 0，说明它是多余的，可以删。
- (void)textColorChangedWithSelectedStatus:(BOOL)selected {
    %orig;
    gInkColorHits++;
    DKGlassScheduleMirror();
}

- (void)tabbarStatusDidChanged:(long long)status animated:(BOOL)animated {
    %orig;
    gInkStatusHits++;
    DKGlassScheduleMirror();
}

%end

%hook AWENormalModeTabBarBadgeContainerView

- (void)layoutSubviews {
    %orig;
    DKGlassScheduleMirror();
}

%end

%end

// 方法名与参数来自 41.1 的本机类转储；整组仅在这些入口实际存在时安装。
// 覆盖层自身显隐不要求底栏布局，因此同步在业务入口与原生动画完成时执行。
%group DKGlassNativeCoverHooks
%hook AWENormalModeTabBar

- (void)updateCustomCoverViewWithModel:(id)model {
    %orig;
    DKGlassNativeCoverDidChange(self);
}

- (void)p_showCustomCoverView:(id)model {
    %orig;
    DKGlassNativeCoverDidChange(self);
}

- (void)p_hideCustomCoverView {
    %orig;
    DKGlassNativeCoverDidChange(self);
}

- (void)setCustomCoverView:(UIView *)cover {
    %orig;
    DKGlassNativeCoverDidChange(self);
}

%end
%end

#pragma mark - 设置项注册

%ctor {
    DKSettingsRegister(DKKeyGlassTabBar, ^AWESettingItemModel *{
        // 选定后立刻生效，不必等抖音下一次布局。
        AWESettingItemModel *item = DKMakeGlassChoice(DKKeyGlassTabBar, DKKeyGlassTabBarClear, @"悬浮玻璃底栏", ^{
            // 玻璃接管与否决定抖音底栏背景归谁管，背景让位与底栏页面沉浸跟着重判。
            DKTabBarBackdropSetNeedsUpdate();
            DKTabBarPageImmersionSetNeedsUpdate();
            DKDoubleColumnImmersionSetNeedsUpdate();
            if (!DKGlassTabBarActive() && !DKVideoFullscreenOn()) DKFeedCardRestore();
            DKPlaybackOverlayRefresh();
            DKProgressUnderlineRefresh();
            DKProgressOffsetRefresh();
            DKPlaybackCleanRefresh();
            AWENormalModeTabBar *bar = gDouyinBar;
            if (@available(iOS 26.0, *)) {
                if (!bar) return;
                // 材质变了但深浅色没变，DKGlassApplyStyle 会因档位相同而空转；
                // 复位它，让拍摄圆键的 effect 也跟着重建。
                gGlassStyle = UIUserInterfaceStyleUnspecified;
                DKGlassUpdate(bar);
            }
        });
        return DKSettingsWithInfo(item,
            @"悬浮底栏、相关搜索、合集、社会榜、去汽水听、清屏按钮与长按倍速提示共用此材质。"
            @"底部长条对齐底栏主胶囊。汽水与合集等入口同时出现时，长条在左，汽水圆钮在右。"
            @"清屏按钮按原生分组悬浮，长视频的后退、暂停与前进共用胶囊。"
            @"首页与朋友页内容延伸至底栏后方，进度条与相关入口自动避让底栏，无需开启视频全屏。"
            @"模糊玻璃使用系统 Regular；清透玻璃显示更多背后视频细节。");
    });

    DKSettingsRegister(DKKeyGlassTabBarCollapseHideDot, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyGlassTabBarCollapseHideDot, @"收缩后不显示未读红点",
            @"开启后，底栏缩小时隐藏未读角标。底栏展开后恢复显示。");
        return DKSettingsOnChange(item, ^{ DKGlassSyncBadges(); });
    });

    if (DKGlassOSAvailable()) {
        %init(DKGlassTabBarHooks);
        Class barClass = NSClassFromString(@"AWENormalModeTabBar");
        if (class_getInstanceMethod(barClass, NSSelectorFromString(@"isDisplayingCustomCoverView"))
            && class_getInstanceMethod(barClass, NSSelectorFromString(@"updateCustomCoverViewWithModel:"))
            && class_getInstanceMethod(barClass, NSSelectorFromString(@"p_showCustomCoverView:"))
            && class_getInstanceMethod(barClass, NSSelectorFromString(@"p_hideCustomCoverView"))
            && class_getInstanceMethod(barClass, NSSelectorFromString(@"setCustomCoverView:"))) {
            %init(DKGlassNativeCoverHooks);
        }
    }
}
