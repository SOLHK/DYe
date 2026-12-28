#import "DKInstagramVariableBlurView.h"
#import "DKSheetGeometry.h"
//
//  DKCommentGlass.xm
//  用 iOS 26 系统液态玻璃替换评论面板与输入框的不透明底色。
//  默认使用自适应的 Regular，用户可切换为 Clear；两种材质都不接管文字渲染。
//
//  实现约束：
//
//  · 槽位判据是「子树里唯一不透明的背景色」——面板在 CommentContainerInnerViewController.view，
//    输入栏与输入框各一处。不写死 frame / 层级；其他形态找不到槽位时自动不生效。
//
//  · Regular 不叠加任何 tint，通过玻璃视图的 overrideUserInterfaceStyle 跟随真实场景外观。
//    Clear 浅色不染色，深色沿用 DKGlassTintForStyle 的黑色 30% 染色。
//
//  · 玻璃自身必须有有效圆角，宿主 masksToBounds 只是硬裁、不会给玻璃折射与高光。
//    顶部半径取槽位实时 layer.cornerRadius 作为同心圆角下限；输入框直接取槽位半径。
//
//  · 新建时 effect=nil 挂载，再在转场协调器或短动画中写入 effect，走系统 materialize；
//    禁止用 alpha 淡入（UIVisualEffectView 文档：alpha < 1 会失真甚至不显示）。
//
//  · 整个输入区共用一块玻璃，挂在 CommentInputContainerView 自己身上——容器才是「输入区」这个
//    语义单位，抖音在里面怎么挪槽位（拉起艾特面板时底色槽整体下移、腾出顶上 120pt）都不影响
//    覆盖范围。容器内的不透明底（底色槽、艾特面板、表情面板及其 tab 条）统一按满幅清扫清掉。
//
//  · 主面板玻璃让位到输入区顶边——两块上下拼接、互不重叠。回复态输入栏跳到面板中段、与评论
//    列表整段重叠，只清成透明会直接看见评论行；而玻璃叠玻璃是一整块肉眼可见的亮度台阶
//    （实测见 docs/comment-panel-liquid-glass.md）。让位只让「能证明被盖住」的那一段，
//    判据不成立一律回满幅，不会留洞；输入区盖到槽位顶边之上时主面板玻璃整块隐藏。
//    输入框保持独立一块，不使用 UIGlassContainerEffect（嵌套会被合并成同一形状）。
//
//  · 小表情栏住在 UITextEffectsWindow 里，够不着也不必够——它的矩形正好落在输入区玻璃之内，
//    只清掉自己的不透明底色，透出来的就是同一块玻璃。有两种形态：AWECommentMiniEmoticonPanelView，
//    以及零评论时的发布引导栏 AWECommentPublishGuidanceView（白底由输入区在键盘弹出 / 收起时写入）。
//
//  · 热更新的「不透明绘制优化」从抖音自己的 AB 网关关掉，等于把收到热更新的设备退回没收到的
//    那个状态。不碰文字颜色、字形、图层与 opaque。
//
//  · 深浅色从 UIWindowScene 的 trait 取：抖音把 window override 钉死为浅色。
//  · interactive 恒为 YES；玻璃不参与 hit-test，触摸源重定向到对应槽位及其子树。
//  · 主面板若已有其他插件的 effect view，整项让行，只移除自身创建的视图。
//

#import "DouyinHeaders.h"
#import "DKCommentGlass.h"
#import "DKDebugSession.h"
#import "DKMediaSaveRuntime.h"
#import "DKCommentPadBackdrop.h"
#import "DKGlassFlexView.h"
#import "DKGlassGuard.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKInstagramStyle.h"
#import "DKInstagramSystemThemeSync.h"
#import "DKKeys.h"
#import "DKNoteDetailGlassShared.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DKVideoFullscreen.h"
#import "DKViewAdjust.h"

#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

@interface DKCommentYYLabel : UIView
- (void)setTextLayout:(id)layout;
- (void)setAttributedText:(NSAttributedString *)attributedText;
- (void)setTextColor:(UIColor *)textColor;
@end

@interface DKCommentSegmentedControl : UIView
- (void)updateSelectedItemWithIndex:(NSInteger)index animated:(BOOL)animated;
- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath;
@end

// 依赖的抖音类名集中在此，抖音改名时只改这里。
static NSString *const kDKInnerControllerClass =
    @"AWECommentPanelContainerSwiftImpl.CommentContainerInnerViewController";
static NSString *const kDKInputContainerClass =
    @"AWECommentInputViewSwiftImpl.CommentInputContainerView";
static NSString *const kDKFoldDisplayClass =
    @"AWECommentPanelListSwiftImpl.CommentFoldDisplayView";

// 输入栏底色槽的尺寸比对容差。
static const CGFloat kDKSlotSizeTolerance = 0.5;
// 槽位尚未写入圆角时的顶部半径下限，保证玻璃有效半径 > 0。
static const CGFloat kDKTopRadiusFloor = 8.0;
// 没有可复用的页面转场时，材质更换使用这个短动画。
static const NSTimeInterval kDKGlassAnimationDuration = 0.25;
// 满幅底色清扫的深度上限：主面板要一路走到 Cell 里（第 12 层左右）；输入栏容器最深只到表情
// 面板的 tab 条（第 6 层），收窄一点也把表情面板展开时的遍历成本关住。判据见 DKIsCoverCandidate。
static const NSUInteger kDKPanelCoverWalkDepth = 14;
static const NSUInteger kDKInputCoverWalkDepth = 8;
static const CGFloat kDKCoverMinHeight = 8.0;

#pragma mark - 状态（全部挂在被改动的视图上，多个评论面板并存也互不干扰）

static char kSlotOriginalColorKey;     // 槽位：抖音写的底色
static char kSlotGlassKey;             // 槽位：我们插的玻璃层
static char kCoverOriginalColorKey;    // 遮盖层：抖音写的底色
static char kGlassClearModeKey;         // 玻璃：当前 effect 是否按 Clear 构造
static char kGlassMaterializingKey;     // 玻璃：已排入 materialize，防止重复排队
static char kFoldMaskedHiddenKey;       // 被折叠条盖住的兄弟：抖音原本的 hidden
static char kDarkInkOrigTextColorKey;   // 暗色反色：UILabel/UITextView 原 textColor
static char kDetailEditorInkKey, kDetailTypingColorKey;
static char kDarkInkOrigAttrTextKey;    // 暗色反色：UILabel/YYLabel 原 attributedText
static char kDarkInkOrigLayoutKey;      // 暗色反色：YYLabel 原 textLayout
static char kDarkInkAppliedLayoutKey;   // 暗色反色：YYLabel 已应用的反色 textLayout
static char kDarkInkOrigBgColorKey;     // 暗色反色：指示条/分隔线/右上角胶囊原底色
static char kDarkInkOrigImageKey;       // 暗色反色：UIImageView/UIButton 原图标
static char kDarkInkOrigTintKey;        // 暗色反色：UITextView 原 tintColor
static char kDarkInkOrigPlaceholderColorKey; // 暗色反色：AWEGrowingTextView 原 placeholderColor
static char kDarkInkImageAnalyzedKey;   // UIImage 单色暗图判定缓存（@(YES/NO)）
static char kDarkInkImageWhiteKey;      // UIImage 白色反色图缓存
static char kLightInkImageAnalyzedKey;  // UIImage 单色亮图判定缓存（@(YES/NO)）
static char kLightInkImageDarkKey;      // UIImage 深色反色图缓存

static char kDarkInkCellStampKey;
static char kPanelSweptSizeKey;
static NSUInteger gDarkInkGeneration = 1;
static BOOL gDarkInkActive = NO;
static NSInteger gCommentInkMode = 0;   // 0 = 原生，1 = 暗色玻璃反白字，2 = 浅色玻璃反深字
static BOOL gDarkInkWriting = NO;
static NSHashTable<UIView *> *gDarkInkViews = nil;

// 本次会话是否接管过槽位。开关一直关着的用户不必为每帧的查找与还原付出代价。
static BOOL gEverAttached = NO;
// 所有在场的玻璃层，供深浅色切换时统一更新。
static NSHashTable *gGlassCarriers = nil;
// 已清过底色的满幅遮盖层，关开关时还原。
static NSHashTable *gClearedCovers = nil;
// 被折叠提示条盖住、由我们代抖音藏起来的兄弟视图，关开关时还原。
static NSHashTable *gFoldMaskedViews = nil;
// 已挂上深浅色监听的场景，避免重复注册。
static __weak UIWindowScene *gObservedScene = nil;
// 拦下「不透明绘制优化」网关的次数，只给调试探针读。
static NSUInteger gRenderOptimizeBlocks = 0;
// 最近接管的面板槽位与输入框槽位，只给调试探针读。
static __weak UIView *gLastPanelSlot = nil;
static __weak UIView *gLastFieldSlot = nil;
// 最近接管的输入栏容器。主面板玻璃的让位判据、小表情栏的清色判据都以它那块玻璃为准。
static __weak UIView *gLastInputContainer = nil;
// 在场的输入区小控件栏：有评论时是小表情栏，零评论时是发布引导栏，两者同形、可同时在世。
// 只做弱引用登记，随键盘来去；玻璃可能比它们后到，同步时补清一次。
static NSHashTable<UIView *> *gEmoticonBars = nil;
// 最近同步过的评论控制器，供小表情栏那条补救路径回调同步（见 DKCommentEmoticonHook）。
static __weak UIViewController *gLastController = nil;

UIView *DKCommentGlassCurrentSlot(void) {
    return gLastPanelSlot;
}

UIView *DKCommentGlassCurrentField(void) {
    return gLastFieldSlot;
}

UIView *DKCommentGlassCurrentInputContainer(void) {
    return gLastInputContainer;
}

NSArray<UIView *> *DKCommentGlassCurrentEmoticonBars(void) {
    return gEmoticonBars.allObjects ?: @[];
}

NSUInteger DKCommentGlassRenderOptimizeBlocks(void) {
    return gRenderOptimizeBlocks;
}

#pragma mark - 小工具

static BOOL DKColorIsOpaque(UIColor *color) {
    return color && CGColorGetAlpha(color.CGColor) >= 0.99;
}

static BOOL DKViewIsVisible(UIView *view) {
    return view && !view.hidden && view.alpha >= 0.01;
}

// 输入栏隐藏使用透明 mask 保留点击；其后代玻璃也不再提供可见覆盖。
static BOOL DKViewChainVisible(UIView *view) {
    for (UIView *node = view; node; node = node.superview) {
        if (!DKViewIsVisible(node) || DKAdjustFadeFactor(node) < 0.01) return NO;
    }
    return YES;
}

#pragma mark - 材质与外观

// 抖音的 window override 恒为浅色，真实系统外观从 UIWindowScene 取。
static UIUserInterfaceStyle gGlassStyle = UIUserInterfaceStyleUnspecified;

static BOOL DKColorsEqual(UIColor *lhs, UIColor *rhs) {
    return lhs == rhs || [lhs isEqual:rhs];
}

static BOOL DKCommentGlassUsesClearMaterial(void);

// 评论区材质深浅色统一由全局「深浅色外观跟随」（跟随系统 / 跟随抖音）驱动，
// 清透玻璃与模糊玻璃均一致响应，不再将模糊玻璃硬锁为暗色。
static UIUserInterfaceStyle DKCommentResolvedStyle(UIUserInterfaceStyle sceneStyle) {
    return sceneStyle;
}

static UIUserInterfaceStyle DKGlassStyleForView(UIView *view) {
    UIUserInterfaceStyle style = DKPluginInterfaceStyle(view);
    if (style == UIUserInterfaceStyleUnspecified) style = gGlassStyle;
    return style == UIUserInterfaceStyleDark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
}

static BOOL DKCommentGlassEnabled(void) {
    return DKGlassOSAvailable() && DKPrefBool(DKKeyCommentGlass);
}

static BOOL DKCommentFloatingCapsuleGlassOnlyEnabled(void) {
    return DKGlassOSAvailable() && !DKPrefBool(DKKeyCommentGlass)
        && DKPrefBool(DKKeyCommentFloatingInputBar)
        && DKPrefDisplayMode(DKKeyCommentReplyBottomBarMode) == DKDisplayModeShow;
}

UIUserInterfaceStyle DKCommentGlassEffectiveStyle(void) {
    if (!DKCommentGlassEnabled()) return UIUserInterfaceStyleUnspecified;
    UIView *slot = gLastPanelSlot;
    if (slot) return DKGlassStyleForView(slot);
    return gGlassStyle;
}

BOOL DKCommentGlassIsActiveDarkStyle(void) {
    return DKCommentGlassEffectiveStyle() == UIUserInterfaceStyleDark;
}

static void DKSyncCommentDarkInkForActivePanel(void);
static void DKRestoreAllDarkInk(void);

static BOOL DKCommentGlassUsesClearMaterial(void) {
    return DKGlassOSAvailable() && DKPrefBool(DKKeyCommentGlassClear);
}

static UIUserInterfaceStyle DKGlassOverrideStyle(BOOL clear, UIUserInterfaceStyle style) {
    return clear ? UIUserInterfaceStyleUnspecified : style;
}

static UIColor *DKCommentGlassTint(BOOL clear, UIUserInterfaceStyle style) {
    return clear ? DKGlassTintForStyle(style) : nil;
}

static UIGlassEffect *DKMakeCommentGlassEffect(BOOL clear, UIUserInterfaceStyle style)
    API_AVAILABLE(ios(26.0)) {
    UIGlassEffect *effect = [UIGlassEffect effectWithStyle:
        clear ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
    effect.tintColor = DKCommentGlassTint(clear, style);
    effect.interactive = YES;
    return effect;
}

static void DKRunGlassAnimation(UIViewController *controller, BOOL animated, void (^changes)(void)) {
    if (!changes) return;
    if (!animated || UIAccessibilityIsReduceMotionEnabled()) {
        [UIView performWithoutAnimation:changes];
        return;
    }

    id<UIViewControllerTransitionCoordinator> coordinator = controller.transitionCoordinator;
    if (coordinator && coordinator.isAnimated) {
        BOOL accepted = [coordinator
            animateAlongsideTransition:^(__unused id<UIViewControllerTransitionCoordinatorContext> context) {
                changes();
            }
            completion:nil];
        if (accepted) return;
    }

    [UIView animateWithDuration:kDKGlassAnimationDuration
                          delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState
                              | UIViewAnimationOptionAllowUserInteraction
                              | UIViewAnimationOptionCurveEaseInOut
                     animations:changes
                     completion:nil];
}

static void DKInstallGlassEffect(UIVisualEffectView *glass, UIGlassEffect *effect, BOOL clear)
    API_AVAILABLE(ios(26.0)) {
    glass.effect = effect;
    objc_setAssociatedObject(glass, &kGlassClearModeKey, @(clear), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// 判据只看真正进入 effect 的三样：Regular/Clear 档位、tint、interactive。**场景外观不在其中**
// ——Regular 的 tint 恒为 nil，换外观时 DKMakeCommentGlassEffect 造出来的 effect 与在用的
// 逐字段相同，0.5.5 把外观也算进判据，于是每次切深浅色都拿一份一模一样的 effect 去换掉活着的
// 材质。外观现在只走 overrideUserInterfaceStyle。纯粹是省掉一次无谓的材质重建：
// 「换 effect 会打死材质」在 iOS 26.5 模拟器上没能复现（探针见
// debug/details/0.5.6/glass-restyle-probe/，swap / override / reparent 三条路径读数一致），
// 全屏切外观那条最后查明是全屏容器底色被重刷，与材质无关。
static BOOL DKGlassNeedsAppearance(UIVisualEffectView *glass, BOOL clear, UIUserInterfaceStyle style)
    API_AVAILABLE(ios(26.0)) {
    UIGlassEffect *current = [glass.effect isKindOfClass:UIGlassEffect.class]
        ? (UIGlassEffect *)glass.effect : nil;
    if (!current) return glass.effect != nil;

    NSNumber *installedClear = objc_getAssociatedObject(glass, &kGlassClearModeKey);
    if (!installedClear || installedClear.boolValue != clear) return YES;
    if (!current.interactive) return YES;
    return !DKColorsEqual(current.tintColor, DKCommentGlassTint(clear, style));
}

// 外观切换只改 overrideUserInterfaceStyle；只有 Regular/Clear 档位或 tint 真的变了才重建 effect。
static void DKApplyGlassStyle(UIUserInterfaceStyle style, BOOL refreshHeader) API_AVAILABLE(ios(26.0)) {
    if (style == UIUserInterfaceStyleUnspecified) return;
    style = DKCommentResolvedStyle(style);
    BOOL styleChanged = style != gGlassStyle;
    gGlassStyle = style;

    BOOL clear = DKCommentGlassUsesClearMaterial();
    NSArray<UIVisualEffectView *> *carriers = gGlassCarriers.allObjects;
    UIUserInterfaceStyle override = DKGlassOverrideStyle(clear, style);

    NSMutableArray<UIVisualEffectView *> *restyle = nil;
    for (UIVisualEffectView *glass in carriers) {
        if (glass.overrideUserInterfaceStyle != override) {
            glass.overrideUserInterfaceStyle = override;
        }
        if (glass.effect && DKGlassNeedsAppearance(glass, clear, style)) {
            if (!restyle) restyle = [NSMutableArray array];
            [restyle addObject:glass];
        }
    }
    if (restyle.count > 0) {
        DKRunGlassAnimation(nil, YES, ^{
            for (UIVisualEffectView *glass in restyle) {
                DKInstallGlassEffect(glass, DKMakeCommentGlassEffect(clear, style), clear);
            }
        });
    }
    DKSyncCommentDarkInkForActivePanel();
    // 拖动和键盘伸缩由评论控制器自身布局回调跟随，不能在每次布局重绑整个视频流的作者卡。
    if (refreshHeader || styleChanged) DKInstagramCommentAppearanceRefresh();
}

// 挂在场景上监听，系统一切深浅色即刻改；否则只能等抖音下次布局。
static void DKObserveGlassStyle(UIView *host) API_AVAILABLE(ios(26.0)) {
    UIWindowScene *scene = host.window.windowScene;
    if (!scene || scene == gObservedScene) return;
    gObservedScene = scene;
    [scene registerForTraitChanges:@[ UITraitUserInterfaceStyle.class ]
                       withHandler:^(__unused UIWindowScene *changed, __unused UITraitCollection *previous) {
        DKApplyGlassStyle(DKPluginInterfaceStyle(gLastPanelSlot), YES);
    }];
}

#pragma mark - 槽位

// 槽位候选：当前带不透明底色，或底色已被我们清掉但记忆还在。
static BOOL DKIsSlotCandidate(UIView *view) {
    return objc_getAssociatedObject(view, &kSlotOriginalColorKey) != nil
        || DKColorIsOpaque(view.backgroundColor);
}

// 整棵跳过 effect view：底色槽接管之后玻璃就挂在它里面，UIKit 那套内部视图里既有满幅的、
// 也有带圆角的，扫进来会被当成第二个槽位。别的插件的 effect 同理，也不该往里认。
static void DKCollectSlotCandidates(UIView *view, NSUInteger depth, NSMutableArray<UIView *> *candidates) {
    if (depth > 4) return;
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:UIVisualEffectView.class]) continue;
        if (DKIsSlotCandidate(subview)) [candidates addObject:subview];
        DKCollectSlotCandidates(subview, depth + 1, candidates);
    }
}

// 半屏与全屏复用同一个评论控制器；槽位按结构解析，认不出时不接管。
static UIView *DKPanelSlot(UIViewController *controller) {
    UIViewController *inner = DKChildControllerNamed(controller, kDKInnerControllerClass);
    return inner.isViewLoaded ? inner.view : nil;
}

static UIView *DKInputContainer(UIViewController *controller) {
    Class containerClass = NSClassFromString(kDKInputContainerClass);
    if (!containerClass || !controller.isViewLoaded) return nil;
    for (UIView *subview in controller.view.subviews) {
        if ([subview isKindOfClass:containerClass]) return subview;
    }
    return nil;
}

static BOOL DKColorHasVisibleFill(UIColor *color) {
    return color && CGColorGetAlpha(color.CGColor) > 0.005;
}

// 输入栏里只剩一个要单独接管的槽位：输入框那枚圆角胶囊。
// 暗色模式下抖音给输入框胶囊写入半透明底色（如 rgba(1,1,1,0.08)，alpha < 0.99），不能仅凭不透明底色过滤，
// 否则暗色模式下输入框胶囊漏挂 UIGlassEffect、退化为平面色块。
static BOOL DKViewContainsTextOrPlaceholder(UIView *root, NSUInteger depth) {
    if (!root || depth > 4) return NO;
    if ([root isKindOfClass:UITextView.class]) return YES;
    if ([root isKindOfClass:UILabel.class]) {
        NSString *aid = root.accessibilityIdentifier;
        NSString *txt = ((UILabel *)root).text;
        if ([aid containsString:@"PlaceHolder"] || txt.length > 0) return YES;
    }
    for (UIView *sub in root.subviews) {
        if (DKViewContainsTextOrPlaceholder(sub, depth + 1)) return YES;
    }
    return NO;
}

static UIView *DKInputFieldSlot(UIView *container) {
    if (!container) return nil;

    NSMutableArray<UIView *> *candidates = [NSMutableArray array];
    DKCollectSlotCandidates(container, 0, candidates);

    CGSize size = container.bounds.size;
    for (UIView *candidate in candidates) {
        CGSize candidateSize = candidate.bounds.size;
        if (fabs(candidateSize.width - size.width) <= kDKSlotSizeTolerance) continue;
        if ([candidate isKindOfClass:UIControl.class]) continue;
        if (candidate.layer.cornerRadius > 0.0) return candidate;
    }

    if (size.width <= 40.0) return nil;

    // 退出悬浮编辑卡片回到常驻悬浮发评胶囊时，槽位底色可能已被清为 clearColor：优先校验缓存槽位。
    UIView *cachedField = gLastFieldSlot;
    if (cachedField && cachedField != container && !cachedField.hidden && cachedField.alpha > 0.01
        && [cachedField isDescendantOfView:container]) {
        CGSize fsz = cachedField.bounds.size;
        if (fsz.width >= size.width * 0.45 && fabs(fsz.width - size.width) > kDKSlotSizeTolerance
            && fsz.height >= 26.0 && fsz.height <= 132.0 && cachedField.layer.cornerRadius > 4.0) {
            return cachedField;
        }
    }

    UIView *geometryFallback = nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:container];
    NSUInteger d = 0, levelEnd = queue.count;
    for (NSUInteger cursor = 0; cursor < queue.count; ++cursor) {
        if (cursor == levelEnd) {
            ++d;
            levelEnd = queue.count;
        }
        UIView *cur = queue[cursor];
        if (cur != container && !cur.hidden && cur.alpha > 0.01
            && ![cur isKindOfClass:UIVisualEffectView.class]
            && ![cur isKindOfClass:UIControl.class]
            && ![cur isKindOfClass:UILabel.class]
            && ![cur isKindOfClass:UIImageView.class]
            && ![NSStringFromClass(cur.class) containsString:@"FloatingEditCard"]) {
            CGSize csz = cur.bounds.size;
            BOOL validCapsuleSize = csz.width >= size.width * 0.45
                && fabs(csz.width - size.width) > kDKSlotSizeTolerance
                && csz.height >= 26.0 && csz.height <= 132.0
                && cur.layer.cornerRadius > 4.0;
            if (validCapsuleSize) {
                BOOL hasFillOrManaged = objc_getAssociatedObject(cur, &kSlotOriginalColorKey) != nil
                    || DKColorHasVisibleFill(cur.backgroundColor);
                if (hasFillOrManaged) {
                    return cur;
                }
                if (!geometryFallback && (cur.layer.cornerRadius >= 12.0 || DKViewContainsTextOrPlaceholder(cur, 0))) {
                    geometryFallback = cur;
                }
            }
        }
        if (d < 4) [queue addObjectsFromArray:cur.subviews];
    }
    return geometryFallback;
}

#pragma mark - 玻璃层

// 玻璃要垫在抖音内容之下。其他插件遍历子视图后可能改动层级，每轮校验一次，顺序对就不动。
static void DKEnsureBackmost(UIView *slot, UIView *glass) {
    if (slot.subviews.firstObject == glass) return;
    [slot insertSubview:glass atIndex:0];
}

typedef NS_ENUM(NSUInteger, DKGlassShape) {
    // 上圆下方：主面板；顶部半径跟槽位实时 cornerRadius。
    DKGlassShapeTopRounded = 0,
    // 跟随槽位实时 cornerRadius：输入框那枚控件。常驻态它的半径正好是半高，本来就是胶囊。
    DKGlassShapeField,
    // 输入栏容器，平角：它与主面板玻璃上下拼接，顶边给圆角会在两角露出原始视频。
    DKGlassShapeBarFlat,
    // 输入栏容器，上圆下方：艾特 / 表情面板把输入区顶出主面板之后，顶边成了露在视频上的自由边，
    // 原生那条盖条就是 8pt 圆角。
    DKGlassShapeBarRounded,
};

static BOOL DKGlassShapeIsBar(DKGlassShape shape) {
    return shape == DKGlassShapeBarFlat || shape == DKGlassShapeBarRounded;
}

static void DKSyncPanelGlassHeight(void);
static void DKClearCoverLayers(UIView *slot, NSUInteger maxDepth);
static void DKApplyDarkInkToViewTree(UIView *root, NSUInteger depth);
static void DKApplyGlassShape(UIVisualEffectView *glass, UIView *slot, DKGlassShape shape) API_AVAILABLE(ios(26.0));

// 输入栏那块玻璃。它带 FlexibleWidth|FlexibleHeight，输入栏容器在常驻态与回复态之间
// 改尺寸（82 ↔ 545）时 UIKit 会跟着改它的 bounds，于是本回调必然被调用一次。
// 主面板玻璃的让位高度就在这里重算：改输入栏几何的那次布局与重算主面板的那次是同一次，
// 结构上无法失步——这正是「主面板截到输入栏顶边」这条路以前会留洞的原因。
// 这里改的是另一棵子树里的视图（主面板玻璃），不改自身 frame，不会形成布局环。
@interface DKCommentBarGlassView : DKGlassFlexView {
    CGSize _dkSweptSize;   // 上次补扫时的容器尺寸，只在形态真的变了时再扫
}
@end

@implementation DKCommentBarGlassView

- (void)layoutSubviews {
    [super layoutSubviews];
    DKSyncPanelGlassHeight();

    // 尺寸变了 = 输入区换了形态（艾特面板 / 表情面板出现或收起）。新露出来的那一块若在玻璃
    // 出现**之前**就被抖音画过底色，取色口那道拦截赶不上，按形态变化补扫一次。
    // 只认尺寸变化：layoutSubviews 本身可能被调很多次，而形态切换一共就那么几次。
    CGSize size = self.bounds.size;
    if (!CGSizeEqualToSize(size, _dkSweptSize)) {
        _dkSweptSize = size;
        DKClearCoverLayers(self.superview, kDKInputCoverWalkDepth);
    }
    if (gDarkInkActive && self.superview) {
        DKApplyDarkInkToViewTree(self.superview, 0);
    }
}

@end

// 先以 nil effect 建好视图；挂上视图树并完成几何后再走系统 materialize。
// 用 DKGlassFlexView 而不是裸 UIVisualEffectView：它多一条触摸源重定向，除此之外行为一致。
// 输入框那块玻璃：常驻 36pt 高为胶囊，键盘弹起多行编辑涨到 68pt+ 时必须在同一次 layoutSubviews
// 立即切回 18pt 固定圆角矩形，避免 34pt 半圆弧线切进左上角输入文字与占位语（修复图一）。
@interface DKCommentFieldGlassView : DKGlassFlexView {
    CGSize _dkFieldShapeSize;
}
@end

@implementation DKCommentFieldGlassView

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    if (self.superview && (fabs(size.width - _dkFieldShapeSize.width) > 0.5
                           || fabs(size.height - _dkFieldShapeSize.height) > 0.5)) {
        _dkFieldShapeSize = size;
        if (@available(iOS 26.0, *)) {
            DKApplyGlassShape(self, self.superview, DKGlassShapeField);
        }
    }
}

@end

static UIVisualEffectView *DKMakeGlassShell(DKGlassShape shape) API_AVAILABLE(ios(26.0)) {
    Class shellClass = DKGlassShapeIsBar(shape)
        ? DKCommentBarGlassView.class
        : (shape == DKGlassShapeField ? DKCommentFieldGlassView.class : DKGlassFlexView.class);
    DKGlassFlexView *glass = [[shellClass alloc] initWithEffect:nil];
    glass.userInteractionEnabled = NO;
    glass.alpha = 1.0;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    // 输入框与输入栏都会在常驻态与回复态之间改变尺寸；交给 UIKit 按槽位 bounds 自动跟随。
    glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    return glass;
}

static const CGFloat kDKCommentUnifiedContinuousTopRadius = 30.0;
static char kDKCommentUnifiedCornerAppliedKey;
static char kDKCommentInputFloatingAppliedKey;

static void DKApplyContinuousCornersToClipView(UIView *view, CGFloat radius, BOOL allCorners) {
    if (!view) return;
    CACornerMask mask = allCorners
        ? (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner)
        : (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);
    if (fabs(view.layer.cornerRadius - radius) > 0.05) {
        view.layer.cornerRadius = radius;
    }
    if (view.layer.cornerCurve != kCACornerCurveContinuous) {
        view.layer.cornerCurve = kCACornerCurveContinuous;
    }
    if (view.layer.maskedCorners != mask) {
        view.layer.maskedCorners = mask;
    }
    if (@available(iOS 26.0, *)) {
        UICornerRadius *r = [UICornerRadius fixedRadius:radius];
        UICornerRadius *flat = [UICornerRadius fixedRadius:0.0];
        if (radius <= 0.0) {
            view.cornerConfiguration = [UICornerConfiguration configurationWithUniformRadius:flat];
        } else if (allCorners) {
            view.cornerConfiguration = [UICornerConfiguration configurationWithUniformRadius:r];
        } else {
            view.cornerConfiguration = [UICornerConfiguration configurationWithUniformTopRadius:r
                                                                               bottomLeftRadius:flat
                                                                              bottomRightRadius:flat];
        }
    }
}

static void DKApplyContinuousBottomCornersToView(UIView *view, CGFloat radius) {
    if (!view) return;
    CACornerMask botMask = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    view.layer.masksToBounds = (radius > 0.0);
    if (fabs(view.layer.cornerRadius - radius) > 0.05) {
        view.layer.cornerRadius = radius;
    }
    if (view.layer.cornerCurve != kCACornerCurveContinuous) {
        view.layer.cornerCurve = kCACornerCurveContinuous;
    }
    if (view.layer.maskedCorners != botMask) {
        view.layer.maskedCorners = botMask;
    }
    if (@available(iOS 26.0, *)) {
        UICornerRadius *r = [UICornerRadius fixedRadius:radius];
        UICornerRadius *flat = [UICornerRadius fixedRadius:0.0];
        view.cornerConfiguration = (radius > 0.0)
            ? [UICornerConfiguration configurationWithUniformTopRadius:flat
                                                      bottomLeftRadius:r
                                                     bottomRightRadius:r]
            : [UICornerConfiguration configurationWithUniformRadius:flat];
    }
}

// Keep UIKit's unmodified geometry separate from the last frame we applied.
// The host measures the next page from the previous panel width on scroll.
static char kDKSheetFrames, kDKSheetClips, kDKSheetBusy, kDKSheetManagedPanelKey;
BOOL DKCommentSheetSizingInput(UIView *container) {
    return objc_getAssociatedObject(container, &kDKSheetBusy) != nil;
}

static CGRect DKSheetSource(UIView *view) {
    NSArray *pair = objc_getAssociatedObject(view, &kDKSheetFrames);
    return pair && CGRectEqualToRect([pair[1] CGRectValue], view.frame) ? [pair[0] CGRectValue] : view.frame;
}

static void DKSheetFrame(UIView *view, CGRect frame, BOOL apply) {
    if (!view) return;
    NSArray *saved = objc_getAssociatedObject(view, &kDKSheetFrames);
    CGRect current = view.frame;
    BOOL ours = saved && CGRectEqualToRect([saved[1] CGRectValue], current);
    if (apply) {
        if (ours && CGRectEqualToRect(frame, current)) return;
        NSValue *native = ours ? saved[0] : [NSValue valueWithCGRect:current];
        objc_setAssociatedObject(view, &kDKSheetFrames, @[native, [NSValue valueWithCGRect:frame]], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        if (!saved) return;
        objc_setAssociatedObject(view, &kDKSheetFrames, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!ours) return;
        frame = [saved[0] CGRectValue];
    }
    if (!CGRectEqualToRect(current, frame)) view.frame = frame;
}

static CGRect DKCommentClampedFloatingPanelFrame(UIView *panel, CGRect rawFrame) {
    UIView *sv = panel.superview;
    if (!sv || rawFrame.size.height <= 0.0) return rawFrame;
    CGFloat width = sv.bounds.size.width;
    if (width < 280.0 || DKCommentFullPanelOnScreen()) return rawFrame;
    if (rawFrame.origin.y <= 1.0 && rawFrame.size.height >= sv.bounds.size.height - 2.0) return rawFrame;
    CGFloat side = DKSheetSide(width);
    CGFloat safe = sv.window.safeAreaInsets.bottom;
    CGRect adjusted = rawFrame;
    adjusted.origin.x = CGRectGetMinX(sv.bounds) + side;
    adjusted.size.width = width - 2.0 * side;
    adjusted.size.height = DKCommentFloatingHeight(CGRectGetMinY(sv.bounds), sv.bounds.size.height, safe,
                                                   rawFrame.origin.y, rawFrame.size.height,
                                                   rawFrame.size.width >= width - 2.0);
    return adjusted;
}

// Swift's resting composer uses screen-width slots even when its parent is narrower.
static void DKSheetRestingControls(UIView *input, BOOL active) {
    for (UIView *middle in input.subviews) {
        if (![NSStringFromClass(middle.class) hasSuffix:@"CommentInputViewMiddleContainer"]) continue;
        CGFloat width = input.bounds.size.width;
        UIView *field = nil, *actions = nil, *editor = nil;
        Class wrapper = NSClassFromString(@"AWECommentInputViewSwiftImpl.CommentInputTextView");
        for (UIView *part in middle.subviews) {
            CGRect r = DKSheetSource(part);
            if (!active) { DKSheetFrame(part, r, NO); continue; }
            if (CGRectIsEmpty(r) || part.hidden) continue;
            if ([part isKindOfClass:wrapper] || [part isKindOfClass:UITextView.class]) editor = part;
            else if ([part isKindOfClass:NSClassFromString(@"AWEElementStackView")] && CGRectGetMidX(r) > width * .5)
                actions = part;
            else if (part.class == UIView.class && r.size.width > width * .75 && r.origin.x > 0)
                field = part;
        }
        if (field) {
            CGRect r = DKSheetSource(field);
            r.size.width = DKSheetFieldWidth(width, r.origin.x);
            DKSheetFrame(field, r, YES);
        }
        CGFloat textInset = editor ? CGRectGetMinX(DKSheetSource(editor)) : 0.;
        if (actions && textInset > 0.) {
            CGRect r = DKSheetSource(actions);
            r.origin.x = DKSheetActionX(width, textInset, r.size.width);
            DKSheetFrame(actions, r, YES);
            for (UIView *part in middle.subviews) {
                if (part != editor && ![part isKindOfClass:UILabel.class]) continue;
                CGRect text = DKSheetSource(part);
                if (CGRectIsEmpty(text)) continue;
                text.size.width = MAX(0., r.origin.x - 8. - text.origin.x);
                DKSheetFrame(part, text, YES);
            }
        }
        CGRect f = middle.frame;
        f.origin.x = 0;
        f.size.width = width;
        DKSheetFrame(middle, f, active);
    }
}

BOOL DKCommentSheetAcceptsPoint(UIView *view, CGPoint point) {
    UIView *panel = DKPanelSlot(gLastController);
    if (!panel || !objc_getAssociatedObject(panel, &kDKSheetFrames)) return YES;
    UIView *input = DKInputContainer(gLastController);
    if (view != input && ![view isDescendantOfView:panel]) return YES;
    CGPoint local = [view convertPoint:point toView:panel];
    if (view == input && !objc_getAssociatedObject(input, &kDKCommentInputFloatingAppliedKey)) return YES;
    if (view != input && objc_getAssociatedObject(input, &kDKCommentInputFloatingAppliedKey) &&
        !input.hidden && input.alpha > .01 && local.y >= [input convertPoint:CGPointZero toView:panel].y) return NO;
    return DKSheetHit(local.x, local.y, panel.bounds.size.width, panel.bounds.size.height, panel.layer.cornerRadius);
}

// The nested pager starts below the 22pt grabber in 41.6. Let rows scroll
// behind it and the composer. The outer sheet still clips its rounded edges.
void DKCommentSyncListClipping(UIView *list, UIViewController *controller) {
    if (!controller) return;
    UIView *panel = DKPanelSlot(controller);
    if (!panel || ![list isDescendantOfView:panel]) return;
    BOOL floating = objc_getAssociatedObject(panel, &kDKSheetFrames) != nil;
    for (UIView *v = list; v && v != panel && v.superview != panel; v = v.superview) {
        if (v != list && ![v isKindOfClass:NSClassFromString(@"AWEListKitTabContentCollectionView")]) continue;
        BOOL managed = objc_getAssociatedObject(v, &kDKSheetClips) != nil;
        if (floating && fabs(v.bounds.size.width - panel.bounds.size.width) < 1.) {
            if (v.clipsToBounds) {
                objc_setAssociatedObject(v, &kDKSheetClips, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                v.clipsToBounds = NO;
            }
        } else if (managed) {
            v.clipsToBounds = YES;
            objc_setAssociatedObject(v, &kDKSheetClips, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

// Keep the grabber above the transition. No color wash or second glass.
static void DKSheetTopTransition(UIView *panel, BOOL active) {
    static char key;
    DKInstagramVariableBlurView *blur = objc_getAssociatedObject(panel, &key);
    if (!active) {
        [blur removeFromSuperview];
        if (blur) objc_setAssociatedObject(panel, &key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    for (UIView *list in panel.subviews) {
        if (![list isKindOfClass:UICollectionView.class]) continue;
        if (!blur) {
            blur = [[DKInstagramVariableBlurView alloc] initWithFrame:CGRectZero];
            blur.direction = DKInstagramBlurDirectionTopToBottom;
            blur.blurRadius = 24. * .05;
            blur.rampSpan = 1.;
            blur.accessibilityElementsHidden = YES;
            objc_setAssociatedObject(panel, &key, blur, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        CGRect frame = CGRectMake(0., 0., panel.bounds.size.width, 26.);
        if (!CGRectEqualToRect(blur.frame, frame)) blur.frame = frame;
        if (blur.superview != panel || [panel.subviews indexOfObject:blur] < [panel.subviews indexOfObject:list])
            [panel insertSubview:blur aboveSubview:list];
        break;
    }
}

static CGRect DKSheetDockedBar(CGRect panel, CGFloat height) {
    return CGRectMake(panel.origin.x, CGRectGetMaxY(panel) - height, panel.size.width, height);
}

void DKCommentSyncPanelContinuousTopCorners(UIViewController *controller) {
    if (!controller || !controller.isViewLoaded) return;
    UIView *panel = DKPanelSlot(controller);
    if (!panel) return;

    BOOL fullscreen = DKCommentFullPanelOnScreen();
    UIView *sv = panel.superview;
    if (!sv || objc_getAssociatedObject(panel, &kDKSheetBusy)) return;
    UIView *input = DKInputContainer(controller);
    CGFloat width = sv.bounds.size.width;
    BOOL floating = DKPrefBool(DKKeyCommentFloatingSheet) && !fullscreen && width >= 280 && panel.bounds.size.height > 0;
    BOOL wasFloating = objc_getAssociatedObject(panel, &kDKSheetFrames) != nil;
    // 关闭动画会先把模型层放到屏幕外，再同步 layoutIfNeeded。不要把退场目标拉回静止位置。
    if (floating && wasFloating) {
        CGFloat bottom = CGRectGetMaxY(sv.bounds);
        if (controller.isBeingDismissed || controller.isMovingFromParentViewController ||
            !CGAffineTransformIsIdentity(panel.transform) || CGRectGetMinY(panel.frame) >= bottom) return;
        if (objc_getAssociatedObject(input, &kDKCommentInputFloatingAppliedKey) &&
            (!CGAffineTransformIsIdentity(input.transform) || CGRectGetMinY(input.frame) >= bottom)) return;
    }
    objc_setAssociatedObject(panel, &kDKSheetManagedPanelKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(panel, &kDKSheetBusy, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    gLastController = controller;
    gLastPanelSlot = panel;
    CGFloat side = DKSheetSide(width);
    CGFloat safe = sv.window.safeAreaInsets.bottom;
    CGRect frame = DKSheetSource(panel);
    // 展开时跟随原生顶边；关闭/下拉时保持悬浮高度，绝不把底边钉在屏幕上造成黏滞。
    frame.size.height = DKCommentFloatingHeight(CGRectGetMinY(sv.bounds), sv.bounds.size.height, safe,
                                                frame.origin.y, frame.size.height,
                                                frame.size.width >= width - 2.0);
    frame.origin.x = CGRectGetMinX(sv.bounds) + side;
    frame.size.width = width - 2. * side;
    DKSheetFrame(panel, frame, floating);
    if (wasFloating && !floating && fabs(panel.frame.size.width - frame.size.width) < .5) {
        // Width-dependent host measurements made while floating cannot be restored verbatim.
        CGRect raw = panel.frame;
        raw.origin.x = CGRectGetMinX(sv.bounds);
        raw.size.width = width;
        raw.size.height = MAX(0., CGRectGetMaxY(sv.bounds) - raw.origin.y);
        panel.frame = raw;
    }
    CGFloat targetRadius = fullscreen ? 0. : floating
        ? DKSheetRadius(frame.size.width, frame.size.height, side, safe) : kDKCommentUnifiedContinuousTopRadius;
    BOOL editing = input && (input.bounds.size.height > 136 || DKCommentFloatingEditCardActiveForContainer(input));
    BOOL docked = floating && input && input.superview == sv && !editing;
    if (input && input.superview == sv && (floating || objc_getAssociatedObject(input, &kDKSheetFrames))) {
        // setFrame: 可同步进入输入容器及中间层 layoutSubviews，外层统一完成一次子控件排版。
        objc_setAssociatedObject(input, &kDKSheetBusy, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGRect bar = input.frame;
        if (docked) {
            bar = DKSheetDockedBar(frame, bar.size.height);
        } else if (floating) {
            bar.origin.x = CGRectGetMinX(sv.bounds);
            bar.size.width = width;
            bar.origin.y = CGRectGetMaxY(sv.bounds) - bar.size.height;
        }
        if (floating && !CGRectEqualToRect(input.frame, bar)) DKDebugCountCommentInputWrite();
        DKSheetFrame(input, bar, floating);
        if (wasFloating && !floating) {
            CGRect native = input.frame;
            native.origin.x = CGRectGetMinX(sv.bounds);
            native.size.width = width;
            native.origin.y = CGRectGetMaxY(sv.bounds) - native.size.height;
            if (!CGRectEqualToRect(native, input.frame)) input.frame = native;
        }
        DKSheetRestingControls(input, docked);
        if (docked) {
            if (!objc_getAssociatedObject(input, &kDKCommentInputFloatingAppliedKey))
                objc_setAssociatedObject(input, &kDKCommentInputFloatingAppliedKey, @(input.clipsToBounds), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKApplyContinuousBottomCornersToView(input, targetRadius);
        } else {
            NSNumber *clips = objc_getAssociatedObject(input, &kDKCommentInputFloatingAppliedKey);
            if (clips) {
                DKApplyContinuousBottomCornersToView(input, 0.);
                input.clipsToBounds = clips.boolValue;
            }
            objc_setAssociatedObject(input, &kDKCommentInputFloatingAppliedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        objc_setAssociatedObject(input, &kDKSheetBusy, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKSheetTopTransition(panel, floating);
    objc_setAssociatedObject(panel, &kDKSheetBusy, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(panel, &kDKCommentUnifiedCornerAppliedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    panel.layer.masksToBounds = YES;
    DKApplyContinuousCornersToClipView(panel, targetRadius, floating);

    // 同步紧贴面板顶边（y <= 1pt）的满宽裁切子容器（如顶部包装容器或顶对齐 UICollectionView），
    // 确保子层不会以 0pt 直角或 8pt 圆弧切穿 30pt G2 连续曲率玻璃高光边。
    CGFloat panelW = CGRectGetWidth(panel.bounds);
    if (panelW > 120.0) {
        for (UIView *sub in panel.subviews) {
            if ([sub isKindOfClass:UIVisualEffectView.class]) continue;
            if (!sub.clipsToBounds && !sub.layer.masksToBounds
                && ![objc_getAssociatedObject(sub, &kDKCommentUnifiedCornerAppliedKey) boolValue]) {
                continue;
            }
            if (CGRectGetMinY(sub.frame) <= 1.0 && CGRectGetWidth(sub.bounds) >= panelW - 2.0
                && CGRectGetHeight(sub.bounds) >= 44.0) {
                objc_setAssociatedObject(sub, &kDKCommentUnifiedCornerAppliedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKApplyContinuousCornersToClipView(sub, targetRadius, floating);
            }
        }
    }

    if (@available(iOS 26.0, *)) {
        UIVisualEffectView *panelGlass = objc_getAssociatedObject(panel, &kSlotGlassKey);
        if ([panelGlass isKindOfClass:UIVisualEffectView.class]) {
            DKApplyGlassShape(panelGlass, panel, DKGlassShapeTopRounded);
        }
    }
    [CATransaction commit];
}

// 顶部：半屏评论区（原生模式与 Instagram 风格）统一采用 30pt G2 连续曲率（kCACornerCurveContinuous + UICornerConfiguration），
// 消除原生模式下 8pt 圆弧宿主硬裁切同心玻璃折射边造成的直角切边，并补齐 INS 模式下玻璃层自身的连续曲率。
// 胶囊：系统 capsuleConfiguration + 连续曲率，多行展开态为 18pt 连续曲率圆角矩形。
static void DKApplyGlassShape(UIVisualEffectView *glass, UIView *slot, DKGlassShape shape)
    API_AVAILABLE(ios(26.0)) {
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    // cornerConfiguration 是 nonnull，且形状会在 BarFlat / BarRounded 之间来回切，
    // 必须显式写回 0 半径，不能留着上一次的圆角。
    if (shape == DKGlassShapeBarFlat) {
        glass.layer.cornerRadius = 0.0;
        glass.cornerConfiguration =
            [UICornerConfiguration configurationWithUniformRadius:[UICornerRadius fixedRadius:0.0]];
        return;
    }
    // 输入框：跟随抖音写在槽位上的圆角，不写死 capsule。抖音恒写 18——常驻 36pt 高时它等于半高、
    // 观感就是胶囊；加图或多行涨到 124pt 时它是圆角矩形。而文字与图片缩略图是槽位的**兄弟视图**，
    // 画在玻璃上面、不受槽位裁剪，写死 capsule 会把两侧收进 62pt，把它们甩到玻璃外面。
    if (shape == DKGlassShapeField) {
        CGFloat h = CGRectGetHeight(slot.bounds);
        if (h <= 1.0) h = CGRectGetHeight(glass.bounds);
        CGFloat radius = slot.layer.cornerRadius;
        glass.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner
                                  | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        if (h >= 24.0 && h <= 46.0) {
            glass.layer.cornerRadius = h * 0.5;
            glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
        } else {
            // Swift 输入框槽位 UIView 默认 layer.cornerRadius == 0，多行展开态 (h=68pt+) 严禁退回 capsuleConfiguration
            CGFloat multiLineRadius = (radius >= 8.0 && radius <= 22.0) ? radius : 18.0;
            glass.layer.cornerRadius = multiLineRadius;
            glass.cornerConfiguration =
                [UICornerConfiguration configurationWithUniformRadius:[UICornerRadius fixedRadius:multiLineRadius]];
        }
        return;
    }

    if (shape == DKGlassShapeTopRounded) {
        BOOL fullscreen = DKCommentFullPanelOnScreen();
        BOOL floating = DKPrefBool(DKKeyCommentFloatingSheet) && !fullscreen;
        CGFloat topR = fullscreen ? 0.0 : floating ? slot.layer.cornerRadius : kDKCommentUnifiedContinuousTopRadius;
        UICornerRadius *top = [UICornerRadius fixedRadius:topR];
        UICornerRadius *flat = [UICornerRadius fixedRadius:0.0];
        glass.layer.cornerRadius = topR;
        glass.layer.maskedCorners = floating
            ? (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner)
            : (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);
        if (fullscreen) {
            glass.cornerConfiguration = [UICornerConfiguration configurationWithUniformRadius:flat];
        } else if (floating) {
            glass.cornerConfiguration = [UICornerConfiguration configurationWithUniformRadius:top];
        } else {
            glass.cornerConfiguration = [UICornerConfiguration configurationWithUniformTopRadius:top
                                                                                bottomLeftRadius:flat
                                                                               bottomRightRadius:flat];
        }
        return;
    }

    CGFloat floor = slot.layer.cornerRadius;
    if (floor <= 0.0) floor = kDKTopRadiusFloor;
    UICornerRadius *top = [UICornerRadius fixedRadius:floor];
    UICornerRadius *flat = [UICornerRadius fixedRadius:0.0];
    glass.layer.cornerRadius = floor;
    glass.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    glass.cornerConfiguration =
        [UICornerConfiguration configurationWithUniformTopRadius:top
                                                bottomLeftRadius:flat
                                               bottomRightRadius:flat];
}

// 仅在 effect 仍为 nil 时同步无动画写入材质，首帧即具备完整液态玻璃折射，彻底消除评论区打开与输入框切换时的空白闪烁。
static void DKMaterializeGlass(UIVisualEffectView *glass, __unused UIViewController *controller)
    API_AVAILABLE(ios(26.0)) {
    if (!glass || glass.effect || [objc_getAssociatedObject(glass, &kGlassMaterializingKey) boolValue]) return;
    objc_setAssociatedObject(glass, &kGlassMaterializingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    [UIView performWithoutAnimation:^{
        if (!glass.superview || (!DKCommentGlassEnabled() && !DKCommentFloatingCapsuleGlassOnlyEnabled())) {
            objc_setAssociatedObject(glass, &kGlassMaterializingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }

        UIUserInterfaceStyle style = gGlassStyle;
        if (style == UIUserInterfaceStyleUnspecified) style = DKGlassStyleForView(glass);
        BOOL clear = DKCommentGlassUsesClearMaterial();
        glass.overrideUserInterfaceStyle = DKGlassOverrideStyle(clear, style);
        DKInstallGlassEffect(glass, DKMakeCommentGlassEffect(clear, style), clear);
        objc_setAssociatedObject(glass, &kGlassMaterializingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKSyncPanelGlassHeight();
    }];
}

// 记下并清掉槽位的底色。输入框胶囊在暗色/浅色下常带半透明灰白填充（alpha 0.05~0.12），允许一并清透以露出纯净液态玻璃。
static BOOL DKClearSlotColorWithMode(UIView *slot, BOOL allowTranslucent) {
    if (objc_getAssociatedObject(slot, &kSlotOriginalColorKey)) {
        BOOL shouldClear = allowTranslucent ? DKColorHasVisibleFill(slot.backgroundColor)
                                            : DKColorIsOpaque(slot.backgroundColor);
        if (shouldClear) slot.backgroundColor = UIColor.clearColor;
        return YES;
    }
    UIColor *current = slot.backgroundColor;
    BOOL matches = allowTranslucent ? DKColorHasVisibleFill(current) : DKColorIsOpaque(current);
    if (!matches) return NO;
    objc_setAssociatedObject(slot, &kSlotOriginalColorKey, current, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    slot.backgroundColor = UIColor.clearColor;
    gEverAttached = YES;
    return YES;
}

// 铺满槽位的不透明容器会盖住垫在最底层的玻璃。只动满幅容器，不动文字/按钮/图片。
//
// 热更新那一套「不透明绘制优化」刷出来的底色**不归这里管**，由 AB 网关在源头关掉
// （见文件末尾 DKCommentRenderOptimizeHook）。beta1 曾在这里加过一整套按面板底色匹配、
// 连 UILabel 一起清的逻辑，热更设备 8 份导出实测**一次都没触发过**（网关挡住了绘制，
// 列表与 label 根本没被刷色），已整层删除。
//
// 这条结构判据仍然要留：未热更设备上抖音会在列表内容底边放一块满幅不透明垫底块
// （实测 428×200 纯黑、无子视图，挂在 clipsToBounds 的 tab 内容列表里），
// 不清的话往下拉过头会露出一条黑带，与热更新无关，网关管不到。
static Class DKFoldDisplayClass(void) {
    static Class cls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cls = NSClassFromString(kDKFoldDisplayClass); });
    return cls;
}

static BOOL DKIsCoverCandidate(UIView *view, UIView *slot) {
    if (!view || view == slot) return NO;
    if (view.hidden || view.alpha < 0.01) return NO;
    if ([view isKindOfClass:UILabel.class]
        || [view isKindOfClass:UIControl.class]
        || [view isKindOfClass:UIImageView.class]) {
        return NO;
    }
    if (!DKColorIsOpaque(view.backgroundColor)) return NO;
    if (fabs(CGRectGetWidth(view.bounds) - CGRectGetWidth(slot.bounds)) > 1.0) return NO;
    return CGRectGetHeight(view.bounds) >= kDKCoverMinHeight;
}

static void DKClearCoverColor(UIView *view, BOOL includeTranslucent = NO) {
    BOOL clear = includeTranslucent ? DKColorHasVisibleFill(view.backgroundColor) : DKColorIsOpaque(view.backgroundColor);
    if (!clear) return;
    if (objc_getAssociatedObject(view, &kCoverOriginalColorKey)) {
        view.backgroundColor = UIColor.clearColor;
        return;
    }
    objc_setAssociatedObject(view, &kCoverOriginalColorKey,
                             view.backgroundColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [gClearedCovers addObject:view];
    view.backgroundColor = UIColor.clearColor;
}

static void DKWalkClearCovers(UIView *view, UIView *slot, NSUInteger depth, NSUInteger maxDepth) {
    if (depth > maxDepth) return;
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:UIVisualEffectView.class]
            || [NSStringFromClass(sub.class) isEqualToString:@"DKCommentFloatingEditCardView"]) continue;
        if (DKIsCoverCandidate(sub, slot)) DKClearCoverColor(sub);
        if ([sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIImageView.class]) continue;
        DKWalkClearCovers(sub, slot, depth + 1, maxDepth);
    }
}

static void DKClearCoverLayers(UIView *slot, NSUInteger maxDepth) {
    if (!slot) return;
    DKWalkClearCovers(slot, slot, 0, maxDepth);
}

static void DKRestoreCoverColor(UIView *view) {
    UIColor *original = objc_getAssociatedObject(view, &kCoverOriginalColorKey);
    if (!original) return;
    objc_setAssociatedObject(view, &kCoverOriginalColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    view.backgroundColor = original;
}

static void DKRestoreAllCovers(void) {
    NSArray<UIView *> *views = gClearedCovers.allObjects;
    [gClearedCovers removeAllObjects];
    for (UIView *view in views) DKRestoreCoverColor(view);
}

// 接管一个槽位：清掉它的不透明底色，在最底层插一层玻璃壳。
// requireOpaque：输入框胶囊必须本来有底色；主面板槽位按类名认定，底色透明也要挂。
// 返回 nil 表示这个槽位不该接管——已被别的插件插了玻璃，或（输入框）没有底色。
static UIView *DKAttachGlass(UIView *slot, DKGlassShape shape, BOOL requireOpaque)
    API_AVAILABLE(ios(26.0)) {
    UIView *glass = objc_getAssociatedObject(slot, &kSlotGlassKey);
    // 退让只在尚未接管时判定；接管之后层级由 DKEnsureBackmost 维持，不能再据此退出。
    if (!glass && [slot.subviews.firstObject isKindOfClass:UIVisualEffectView.class]) return nil;

    BOOL cleared = DKClearSlotColorWithMode(slot, shape == DKGlassShapeField);
    if (requireOpaque && !cleared) return nil;

    if (!glass) {
        glass = DKMakeGlassShell(shape);
        objc_setAssociatedObject(slot, &kSlotGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gGlassCarriers addObject:glass];
        gEverAttached = YES;
    }

    // 槽位作为触摸源时包含它的整棵子树，面板列表与输入控件都不必单独枚举。
    ((DKGlassFlexView *)glass).flexSourceView = slot;
    DKApplyGlassShape((UIVisualEffectView *)glass, slot, shape);
    return glass;
}

static void DKDetachGlass(UIView *slot) {
    UIView *glass = objc_getAssociatedObject(slot, &kSlotGlassKey);
    UIColor *original = objc_getAssociatedObject(slot, &kSlotOriginalColorKey);
    if (!glass && !original) return;

    [glass removeFromSuperview];
    if (original) slot.backgroundColor = original;

    objc_setAssociatedObject(slot, &kSlotOriginalColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(slot, &kSlotGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#pragma mark - 让位

// 输入栏那块玻璃在不在场、是不是真的在渲染。effect 是几何之后才写的，所以没写入就还不算数。
static UIVisualEffectView *DKUsableInputGlass(void) {
    UIVisualEffectView *glass = objc_getAssociatedObject(gLastInputContainer, &kSlotGlassKey);
    if (!glass || !glass.effect || !glass.window || !DKViewChainVisible(glass)) return nil;
    return glass;
}

// 输入栏那块玻璃是否**确实**盖住了槽位某条横线以下的整段。除了「在渲染」，还要与槽位同属一个
// 评论控制器、同窗口、满宽、底边到槽位底边。任一条不成立就当没盖住。
// gLastInputContainer 是「最近一个」，同源判定挡住另一个面板的残留。
static BOOL DKInputGlassCoverage(UIView *slot, CGFloat *coverTop) {
    UIVisualEffectView *glass = DKUsableInputGlass();
    if (!glass || !slot.window || glass.window != slot.window) return NO;
    if (!slot.superview || ![gLastInputContainer isDescendantOfView:slot.superview]) return NO;

    CGRect cover = [glass convertRect:glass.bounds toView:slot];
    CGSize size = slot.bounds.size;
    // iOS 26/27 @3x 半屏弹层槽位高度常带亚像素（如 650.1pt vs 输入栏底边 650.0pt），放宽至 1.5pt 消除双层玻璃叠加台阶与 GPU 过绘
    if (CGRectGetMinX(cover) > 1.5 || CGRectGetMaxX(cover) < size.width - 1.5) return NO;
    if (CGRectGetMaxY(cover) < size.height - 1.5) return NO;

    // 可以是负的：艾特 / 表情面板把输入区顶出主面板之后，容器顶边高过槽位顶边，
    // 等于整个槽位都被盖住。调用方据此把主面板玻璃整块收起来。
    *coverTop = CGRectGetMinY(cover);
    return YES;
}

// 主面板玻璃的几何：槽位满幅，减去输入栏玻璃能证明盖住的那一段。两块上下拼接、互不重叠。
// 判据不成立一律回满幅——重叠只是一块亮度台阶，留空却是面板中间一条原始视频。
//
// 调用点有两个：DKCommentGlassSync（包在 CATransaction 里，瞬时生效），以及输入栏玻璃自己的
// layoutSubviews（不包，让高度变化继承键盘动画的环境上下文，与输入栏一起动）。
static void DKSyncPanelGlassHeight(void) {
    UIView *slot = gLastPanelSlot;
    UIVisualEffectView *glass = objc_getAssociatedObject(slot, &kSlotGlassKey);
    if (!glass || !DKCommentGlassEnabled()) return;

    CGFloat coverTop = 0.0;
    BOOL floatingSurface = gLastInputContainer
        && (DKCommentFloatingInputBarActiveForContainer(gLastInputContainer)
            || DKCommentFloatingEditCardActiveForContainer(gLastInputContainer));
    BOOL covered = !DKPrefBool(DKKeyCommentFloatingSheet) && !floatingSurface && DKInputGlassCoverage(slot, &coverTop);
    // 输入区盖到了槽位顶边之上（艾特 / 表情面板那种形态）：整块收起来。用 hidden 而不是把高度
    // 压成 0——零尺寸的 UIGlassEffect 建不出材质层，之后再撑大也补不回来
    // （见 docs/share-panel-liquid-glass.md 的 beta4 一节）。
    BOOL entirelyCovered = covered && coverTop <= 0.5;
    if (glass.hidden != entirelyCovered) glass.hidden = entirelyCovered;
    if (entirelyCovered) return;

    CGRect target = slot.bounds;
    if (covered) target.size.height = coverTop;
    if (!CGRectEqualToRect(glass.frame, target)) glass.frame = target;
}

void DKCommentGlassRefreshInputCoverage(UIView *container) {
    if (container && (container == gLastInputContainer || gLastPanelSlot)) DKSyncPanelGlassHeight();
}

#pragma mark - 暗色模式浅色评论区反色（系统深色 + 抖音浅色面板）

static BOOL DKColorExtractRGBA(UIColor *color, CGFloat *rOut, CGFloat *gOut, CGFloat *bOut, CGFloat *aOut) {
    if (!color) return NO;
    UITraitCollection *lightTraits = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight];
    UIColor *resolved = [color resolvedColorWithTraitCollection:lightTraits] ?: color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([resolved getRed:&r green:&g blue:&b alpha:&a]) {
        if (rOut) *rOut = r;
        if (gOut) *gOut = g;
        if (bOut) *bOut = b;
        if (aOut) *aOut = a;
        return YES;
    }
    CGFloat w = 0;
    if ([resolved getWhite:&w alpha:&a]) {
        if (rOut) *rOut = w;
        if (gOut) *gOut = w;
        if (bOut) *bOut = w;
        if (aOut) *aOut = a;
        return YES;
    }
    return NO;
}

static NSInteger DKCommentTargetInkMode(UIView *panelSlot) {
    if (!DKCommentGlassEnabled() || !panelSlot) return 0;
    // 同一面板中，宿主会同时下发浅、深两套文字色。以实际玻璃外观为准。
    return DKGlassStyleForView(panelSlot) == UIUserInterfaceStyleDark ? 1 : 2;
}

static UIColor *DKInvertColorForDarkGlass(UIColor *color) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (gCommentInkMode == 2 && gLastPanelSlot) {
        color = [color resolvedColorWithTraitCollection:gLastPanelSlot.traitCollection];
    }
    if (!DKColorExtractRGBA(color, &r, &g, &b, &a) || a < 0.04) return nil;
    CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    CGFloat mx = MAX(r, MAX(g, b));
    CGFloat mn = MIN(r, MIN(g, b));
    CGFloat chroma = mx - mn;
    CGFloat sat = (mx > 1e-4) ? (chroma / mx) : 0.0;

    if (gCommentInkMode == 2) {
        // 只校正白色和浅灰文字，保留原本的黑字、彩色标记和富文本链接。
        if (lum > 0.56 && (chroma < 0.12 || sat < 0.26)) {
            return UIColor.blackColor;
        }
        if (lum > 0.52 && b > r + 0.10 && b > g + 0.05) {
            return [UIColor colorWithRed:0.016 green:0.286 blue:0.553 alpha:MAX(0.88, a)];
        }
        return nil;
    }

    // 1. 中性暗色文字（涵盖抖音浅色主色 #161823、次色、展开N条回复、弱色，chroma≈0.05）：反色为高对比通透白/白灰字
    if (lum < 0.50 && (chroma < 0.12 || sat < 0.42)) {
        CGFloat outAlpha = 0.95;
        if (a >= 0.85) outAlpha = 0.95;
        else if (a >= 0.50) outAlpha = 0.86;
        else if (a >= 0.25) outAlpha = 0.68;
        else outAlpha = MIN(0.56, a + 0.18);
        return [UIColor colorWithWhite:1.0 alpha:outAlpha];
    }
    // 2. 深蓝链接色（如「去汽水听」歌名 #04498D、@提及、#话题）：暗色玻璃上提亮为清透浅蓝
    if (lum < 0.46 && b > r + 0.12 && b > g + 0.08) {
        return [UIColor colorWithRed:0.46 green:0.75 blue:1.0 alpha:MAX(0.88, a)];
    }
    return nil;
}

// 昵称、时间、回复、计数和输入提示使用动态色。即使当前解析为低透明度深灰，
// 宿主在视频上绘制时仍可解析为白色。将这些中性前景固定到面板配色。
static UIColor *DKCommentLabelInk(UIColor *color, BOOL metadata) {
    if (metadata) {
        CGFloat r, g, b, a;
        if (DKColorExtractRGBA(color, &r, &g, &b, &a) && a > 0.01
            && MAX(r, MAX(g, b)) - MIN(r, MIN(g, b)) < 0.12) {
            UIColor *target = gCommentInkMode == 2 ? UIColor.blackColor : UIColor.whiteColor;
            return [color isEqual:target] ? nil : target;
        }
    }
    return DKInvertColorForDarkGlass(color);
}

static NSAttributedString *DKInvertAttributedStringForDarkGlass(NSAttributedString *attr, BOOL treatMissingAsDark,
                                                               BOOL metadata = NO) {
    if (!attr || attr.length == 0) return nil;
    __block NSMutableAttributedString *mut = nil;
    NSRange full = NSMakeRange(0, attr.length);
    NSString *ctColorKey = (__bridge NSString *)kCTForegroundColorAttributeName;

    [attr enumerateAttributesInRange:full options:0
                          usingBlock:^(NSDictionary<NSAttributedStringKey, id> *attrs, NSRange range, __unused BOOL *stop) {
        UIColor *background = attrs[NSBackgroundColorAttributeName];
        if (attrs[@"YYTextBackgroundBorder"] || attrs[NSAttachmentAttributeName]
            || ([background isKindOfClass:UIColor.class] && CGColorGetAlpha(background.CGColor) > 0.01)) return;
        UIColor *srcColor = nil;
        id nsCol = attrs[NSForegroundColorAttributeName];
        if ([nsCol isKindOfClass:UIColor.class]) {
            srcColor = (UIColor *)nsCol;
        } else {
            id ctCol = attrs[ctColorKey];
            if (ctCol && CFGetTypeID((__bridge CFTypeRef)ctCol) == CGColorGetTypeID()) {
                srcColor = [UIColor colorWithCGColor:(__bridge CGColorRef)ctCol];
            }
        }
        UIColor *inv = nil;
        if (srcColor) {
            inv = DKCommentLabelInk(srcColor, metadata);
            id ct = attrs[ctColorKey];
            if (!inv && metadata && ct && CFGetTypeID((__bridge CFTypeRef)ct) == CGColorGetTypeID()
                && !CGColorEqualToColor((__bridge CGColorRef)ct, srcColor.CGColor)) {
                inv = DKCommentLabelInk([UIColor colorWithCGColor:(__bridge CGColorRef)ct], YES);
            }
        } else if (treatMissingAsDark) {
            inv = (gCommentInkMode == 2)
                ? UIColor.blackColor
                : [UIColor colorWithWhite:1.0 alpha:0.95];
        }
        if (inv) {
            if (!mut) mut = [attr mutableCopy];
            [mut addAttribute:NSForegroundColorAttributeName value:inv range:range];
            [mut addAttribute:ctColorKey value:(__bridge id)inv.CGColor range:range];
        }
    }];
    return mut ? [mut copy] : nil;
}

static BOOL DKImageIsMonochromeDarkIcon(UIImage *image) {
    if (!image || !image.CGImage) return NO;
    NSNumber *cached = objc_getAssociatedObject(image, &kDarkInkImageAnalyzedKey);
    if (cached) return cached.boolValue;

    const size_t side = 16;
    uint8_t rgba[16 * 16 * 4];
    memset(rgba, 0, sizeof(rgba));
    BOOL isDarkMono = NO;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (cs) {
        CGBitmapInfo bi = (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGContextRef ctx = CGBitmapContextCreate(rgba, side, side, 8, side * 4, cs, bi);
        if (ctx) {
            CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
            CGContextDrawImage(ctx, CGRectMake(0, 0, side, side), image.CGImage);
            CGContextRelease(ctx);

            NSUInteger visible = 0;
            NSUInteger darkMono = 0;
            for (size_t i = 0; i < side * side; i++) {
                double a = rgba[i * 4 + 3] / 255.0;
                if (a < 0.16) continue;
                visible++;
                double r = fmin(1.0, (rgba[i * 4 + 0] / 255.0) / a);
                double g = fmin(1.0, (rgba[i * 4 + 1] / 255.0) / a);
                double b = fmin(1.0, (rgba[i * 4 + 2] / 255.0) / a);
                double lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
                double mx = fmax(r, fmax(g, b));
                double mn = fmin(r, fmin(g, b));
                double chroma = mx - mn;
                double sat = (mx > 1e-4) ? (chroma / mx) : 0.0;
                if (lum < 0.48 && (chroma < 0.14 || sat < 0.42)) {
                    darkMono++;
                }
            }
            if (visible >= 4 && ((double)darkMono / (double)visible) >= 0.78) {
                isDarkMono = YES;
            }
        }
        CGColorSpaceRelease(cs);
    }
    objc_setAssociatedObject(image, &kDarkInkImageAnalyzedKey, @(isDarkMono), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return isDarkMono;
}

static UIImage *DKWhiteInvertedIconImage(UIImage *orig) {
    if (!orig) return nil;
    UIImage *cached = objc_getAssociatedObject(orig, &kDarkInkImageWhiteKey);
    if (cached) return cached;

    CGSize sz = orig.size;
    if (sz.width <= 0.5 || sz.height <= 0.5) return nil;
    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
    fmt.opaque = NO;
    fmt.scale = orig.scale > 0.0 ? orig.scale : UIScreen.mainScreen.scale;
    UIImage *tmpl = [orig imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIImage *whiteImg = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt]
        imageWithActions:^(__unused UIGraphicsImageRendererContext *ctx) {
            [[UIColor colorWithWhite:1.0 alpha:0.86] set];
            [tmpl drawInRect:CGRectMake(0.0, 0.0, sz.width, sz.height)];
        }];
    whiteImg = [whiteImg imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    if (whiteImg) {
        // 标记为非暗色，避免后续遍历反复误判
        objc_setAssociatedObject(whiteImg, &kDarkInkImageAnalyzedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(orig, &kDarkInkImageWhiteKey, whiteImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return whiteImg;
}

static Class DKYYLabelClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cls = NSClassFromString(@"YYLabel"); });
    return cls;
}

static Class DKYYTextLayoutClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cls = NSClassFromString(@"YYTextLayout"); });
    return cls;
}

static void DKApplyDarkInkToYYLabel(UIView *view) {
    if (!view || gDarkInkWriting) return;
    SEL getLayoutSel = NSSelectorFromString(@"textLayout");
    SEL setLayoutSel = NSSelectorFromString(@"setTextLayout:");
    if ([view respondsToSelector:getLayoutSel] && [view respondsToSelector:setLayoutSel]) {
        id layout = ((id (*)(id, SEL))objc_msgSend)(view, getLayoutSel);
        if (layout) {
            id applied = objc_getAssociatedObject(view, &kDarkInkAppliedLayoutKey);
            if (layout == applied) return;
            @try {
                id srcText = [layout valueForKey:@"text"];
                id container = [layout valueForKey:@"container"];
                if ([srcText isKindOfClass:NSAttributedString.class] && container) {
                    NSAttributedString *invAttr = DKInvertAttributedStringForDarkGlass((NSAttributedString *)srcText, YES);
                    Class layoutCls = DKYYTextLayoutClass();
                    SEL factorySel = NSSelectorFromString(@"layoutWithContainer:text:");
                    if (invAttr && layoutCls && [layoutCls respondsToSelector:factorySel]) {
                        id newLayout = ((id (*)(id, SEL, id, id))objc_msgSend)(layoutCls, factorySel, container, invAttr);
                        if (newLayout) {
                            objc_setAssociatedObject(view, &kDarkInkOrigLayoutKey, layout, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            objc_setAssociatedObject(view, &kDarkInkAppliedLayoutKey, newLayout, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            [gDarkInkViews addObject:view];
                            gDarkInkWriting = YES;
                            ((void (*)(id, SEL, id))objc_msgSend)(view, setLayoutSel, newLayout);
                            gDarkInkWriting = NO;
                            return;
                        }
                    }
                }
            } @catch (__unused NSException *e) {
                gDarkInkWriting = NO;
            }
        }
    }

    SEL getAttrSel = NSSelectorFromString(@"attributedText");
    SEL setAttrSel = NSSelectorFromString(@"setAttributedText:");
    if ([view respondsToSelector:getAttrSel] && [view respondsToSelector:setAttrSel]) {
        id rawAttr = ((id (*)(id, SEL))objc_msgSend)(view, getAttrSel);
        if ([rawAttr isKindOfClass:NSAttributedString.class] && [(NSAttributedString *)rawAttr length] > 0) {
            NSAttributedString *invAttr = DKInvertAttributedStringForDarkGlass((NSAttributedString *)rawAttr, YES);
            if (invAttr) {
                objc_setAssociatedObject(view, &kDarkInkOrigAttrTextKey, rawAttr, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [gDarkInkViews addObject:view];
                gDarkInkWriting = YES;
                ((void (*)(id, SEL, id))objc_msgSend)(view, setAttrSel, invAttr);
                gDarkInkWriting = NO;
                return;
            }
        }
    }

    SEL getColSel = NSSelectorFromString(@"textColor");
    SEL setColSel = NSSelectorFromString(@"setTextColor:");
    if ([view respondsToSelector:getColSel] && [view respondsToSelector:setColSel]) {
        id rawCol = ((id (*)(id, SEL))objc_msgSend)(view, getColSel);
        if ([rawCol isKindOfClass:UIColor.class]) {
            UIColor *inv = DKInvertColorForDarkGlass((UIColor *)rawCol);
            if (inv) {
                objc_setAssociatedObject(view, &kDarkInkOrigTextColorKey, rawCol, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [gDarkInkViews addObject:view];
                gDarkInkWriting = YES;
                ((void (*)(id, SEL, id))objc_msgSend)(view, setColSel, inv);
                gDarkInkWriting = NO;
            }
        }
    }
}

static BOOL DKViewHasColoredPillBackground(UIView *view) {
    for (NSUInteger i = 0; i < 2 && view; i++, view = view.superview) {
        if (i == 1 && (CGRectGetWidth(view.bounds) > 96.0 || CGRectGetHeight(view.bounds) > 40.0)) break;
        UIColor *bg = view.backgroundColor;
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (bg && DKColorExtractRGBA(bg, &r, &g, &b, &a) && a >= 0.50) {
            CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
            CGFloat chroma = MAX(r, MAX(g, b)) - MIN(r, MIN(g, b));
            if (chroma > 0.18 || lum < 0.55) return YES;
        }
    }
    return NO;
}

static BOOL DKImageIsMonochromeLightIcon(UIImage *image) {
    if (!image || !image.CGImage) return NO;
    NSNumber *cached = objc_getAssociatedObject(image, &kLightInkImageAnalyzedKey);
    if (cached) return cached.boolValue;

    const size_t side = 16;
    uint8_t rgba[16 * 16 * 4];
    memset(rgba, 0, sizeof(rgba));
    BOOL isLightMono = NO;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (cs) {
        CGBitmapInfo bi = (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGContextRef ctx = CGBitmapContextCreate(rgba, side, side, 8, side * 4, cs, bi);
        if (ctx) {
            CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
            CGContextDrawImage(ctx, CGRectMake(0, 0, side, side), image.CGImage);
            CGContextRelease(ctx);

            NSUInteger visible = 0;
            NSUInteger lightMono = 0;
            for (size_t i = 0; i < side * side; i++) {
                double a = rgba[i * 4 + 3] / 255.0;
                if (a < 0.16) continue;
                visible++;
                double r = fmin(1.0, (rgba[i * 4 + 0] / 255.0) / a);
                double g = fmin(1.0, (rgba[i * 4 + 1] / 255.0) / a);
                double b = fmin(1.0, (rgba[i * 4 + 2] / 255.0) / a);
                double lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
                double mx = fmax(r, fmax(g, b));
                double mn = fmin(r, fmin(g, b));
                double chroma = mx - mn;
                if (lum > 0.62 && chroma < 0.14) {
                    lightMono++;
                }
            }
            if (visible >= 4 && ((double)lightMono / (double)visible) >= 0.78) {
                isLightMono = YES;
            }
        }
        CGColorSpaceRelease(cs);
    }
    objc_setAssociatedObject(image, &kLightInkImageAnalyzedKey, @(isLightMono), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return isLightMono;
}

static UIImage *DKDarkInvertedIconImage(UIImage *orig) {
    if (!orig) return nil;
    UIImage *cached = objc_getAssociatedObject(orig, &kLightInkImageDarkKey);
    if (cached) return cached;

    CGSize sz = orig.size;
    if (sz.width <= 0.5 || sz.height <= 0.5) return nil;
    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
    fmt.opaque = NO;
    fmt.scale = orig.scale > 0.0 ? orig.scale : UIScreen.mainScreen.scale;
    UIImage *tmpl = [orig imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIImage *darkImg = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt]
        imageWithActions:^(__unused UIGraphicsImageRendererContext *ctx) {
            [[UIColor colorWithRed:0.086 green:0.094 blue:0.137 alpha:0.86] set];
            [tmpl drawInRect:CGRectMake(0.0, 0.0, sz.width, sz.height)];
        }];
    darkImg = [darkImg imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    if (darkImg) {
        objc_setAssociatedObject(darkImg, &kLightInkImageAnalyzedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(orig, &kLightInkImageDarkKey, darkImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return darkImg;
}

// 回复页脚按钮的动态色在导出时解析为深灰，在播放器上绘制却可变白。
static BOOL DKCommentReplyFooterButton(UIView *button) {
    return [button isKindOfClass:UIButton.class] &&
        [button.superview isKindOfClass:NSClassFromString(@"AWECommentPanelListSwiftImpl.CommentBaseFooterView")];
}

static void DKApplyDarkInkToLabel(UILabel *label) {
    if (!label || gDarkInkWriting) return;
    if (gCommentInkMode == 2 && DKViewHasColoredPillBackground(label)) return;
    NSString *identifier = label.accessibilityIdentifier;
    BOOL metadata = DKCommentReplyFooterButton(label.superview)
        || [identifier isEqualToString:@"CommentNewCellUserNameView"]
        || [identifier isEqualToString:@"CommentNewCellReplyUserNameView"]
        || [identifier isEqualToString:@"CommentNewCellTimeView"]
        || [identifier isEqualToString:@"CommentNewCellReplyLabel"]
        || [identifier isEqualToString:@"CommentInputViewTextViewPlaceHolderLabel"]
        || [identifier isEqualToString:@"CommentInputViewTextViewIntentLabel"]
        || [label.superview isKindOfClass:NSClassFromString(@"AWECommentPanelListSwiftImpl.ActionView")];
    UIColor *tc = label.textColor;
    UIColor *invTC = DKCommentLabelInk(tc, metadata);
    NSAttributedString *attr = label.attributedText;
    NSAttributedString *invAttr = DKInvertAttributedStringForDarkGlass(attr, metadata && invTC != nil, metadata);
    // 先写 textColor 再写 attributedText，避免后写 textColor 覆盖多段富文本中的浅蓝链接色（如「去汽水听：歌名」）。
    if (invTC) {
        if (!objc_getAssociatedObject(label, &kDarkInkOrigTextColorKey)) {
            objc_setAssociatedObject(label, &kDarkInkOrigTextColorKey, tc, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [gDarkInkViews addObject:label];
        gDarkInkWriting = YES;
        label.textColor = invTC;
        gDarkInkWriting = NO;
    }
    if (invAttr) {
        objc_setAssociatedObject(label, &kDarkInkOrigAttrTextKey, attr, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gDarkInkViews addObject:label];
        gDarkInkWriting = YES;
        label.attributedText = invAttr;
        gDarkInkWriting = NO;
    }
}

// 两条波形的 mask、游标位置、状态图切换和播放时钟均由宿主管理。
@interface DKAudioShape : UIView
@property(nonatomic, strong) UIColor *fillColor, *strokeColor;
@end
@interface DKAudioState : UIView
@property(nonatomic, readonly) UIImageView *imageView;
@end
@interface DKCommentAudio : UIView
@property(nonatomic, readonly) DKAudioShape *backPathView, *forePathView;
@property(nonatomic, readonly) DKAudioState *stateView;
@property(nonatomic, readonly) UILabel *timeLabel;
@property(nonatomic, readonly) CAGradientLayer *cursorLayer;
@end
static Class gAudioClass;
static char kAudioBase, kAudioTinted, kAudioTint;
static void DKAudioWave(DKAudioShape *path, UIColor *ink) {
    CAShapeLayer *layer = [path.layer isKindOfClass:CAShapeLayer.class] ? (CAShapeLayer *)path.layer : nil;
    if ([path respondsToSelector:@selector(fillColor)] && [path respondsToSelector:@selector(setFillColor:)]) {
        CGColorRef fill = layer.fillColor ?: path.fillColor.CGColor;
        if (fill && CGColorGetAlpha(fill) > 0 && !CGColorEqualToColor(fill, ink.CGColor)) path.fillColor = ink;
    }
    if ([path respondsToSelector:@selector(strokeColor)] && [path respondsToSelector:@selector(setStrokeColor:)]) {
        CGColorRef stroke = layer.strokeColor ?: path.strokeColor.CGColor;
        if (stroke && CGColorGetAlpha(stroke) > 0 && !CGColorEqualToColor(stroke, ink.CGColor)) path.strokeColor = ink;
    }
}

static void DKAudioAppearance(DKCommentAudio *audio) {
    if (!audio.window) return;
    UIView *row = audio.superview;
    while (row && ![row isKindOfClass:UICollectionViewCell.class] && ![row isKindOfClass:UITableViewCell.class]) row = row.superview;
    if (!row) return;
    BOOL glass = gLastPanelSlot && [audio isDescendantOfView:gLastPanelSlot] && DKCommentGlassEnabled();
    UIUserInterfaceStyle style = glass ? DKGlassStyleForView(gLastPanelSlot) : DKNotePageStyle(audio);
    if (style == UIUserInterfaceStyleUnspecified) return;
    BOOL dark = style == UIUserInterfaceStyleDark;
    UIColor *base = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.08 alpha:1];
    UIColor *bg = [base colorWithAlphaComponent:dark ? 0.12 : 0.07];
    UIColor *idle = [base colorWithAlphaComponent:dark ? 0.62 : 0.65];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (![audio.backgroundColor isEqual:bg]) audio.backgroundColor = bg;
    if (![audio.timeLabel.textColor isEqual:base]) audio.timeLabel.textColor = base;
    DKAudioWave(audio.backPathView, idle);
    DKAudioWave(audio.forePathView, base);
    if ([audio respondsToSelector:@selector(cursorLayer)]) {
        CAGradientLayer *cursor = audio.cursorLayer;
        if ([cursor isKindOfClass:CAGradientLayer.class] && cursor.colors.count > 0) {
            NSMutableArray *colors = [NSMutableArray arrayWithCapacity:cursor.colors.count];
            for (id value in cursor.colors) {
                CGFloat a = CGColorGetAlpha((__bridge CGColorRef)value);
                [colors addObject:(__bridge id)[base colorWithAlphaComponent:a].CGColor];
            }
            if (![colors isEqual:cursor.colors]) cursor.colors = colors;
        }
    }
    UIImageView *icon = [audio.stateView respondsToSelector:@selector(imageView)] ? audio.stateView.imageView : nil;
    UIImage *current = icon.image;
    if (current && !current.images.count && !icon.isAnimating) {
        UIImage *last = objc_getAssociatedObject(icon, &kAudioTinted);
        if (last != current || ![base isEqual:objc_getAssociatedObject(icon, &kAudioTint)]) {
            UIImage *source = last == current ? objc_getAssociatedObject(icon, &kAudioBase) : current;
            UIImage *colored = [source imageWithTintColor:base renderingMode:UIImageRenderingModeAlwaysOriginal];
            objc_setAssociatedObject(icon, &kAudioBase, source, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(icon, &kAudioTinted, colored, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(icon, &kAudioTint, base, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            icon.image = colored;
        }
    }
    [CATransaction commit];
}

%group DKCommentAudioHooks
%hook DKCommentAudio
- (void)layoutSubviews {
    %orig;
    DKAudioAppearance(self);
}
- (void)updateCommentAudioContentViewState:(unsigned long long)state {
    %orig;
    DKAudioAppearance(self);
}
- (void)onCommentUIThemeChange {
    %orig;
    DKAudioAppearance(self);
}
%end
%end

static void DKApplyDarkInkToViewTree(UIView *root, NSUInteger depth) {
    if (!root || depth > 14) return;
    if (gAudioClass && [root isKindOfClass:gAudioClass]) {
        DKAudioAppearance((DKCommentAudio *)root);
        return;
    }
    if ([root isKindOfClass:UIVisualEffectView.class]) return;
    NSString *clsName = NSStringFromClass(root.class);
    // 跳过 INS 自身管理的评论头/下拉白条（它们按外观独立配色）
    if ([clsName isEqualToString:@"DKInstagramCommentCaptionHeaderView"]
        || [clsName isEqualToString:@"DKInsCommentGrabberView"]
        || [clsName isEqualToString:@"DKCommentFloatingEditCardView"]) {
        return;
    }

    Class yyCls = DKYYLabelClass();
    if ([root isKindOfClass:UILabel.class]) {
        DKApplyDarkInkToLabel((UILabel *)root);
    } else if (yyCls && [root isKindOfClass:yyCls]) {
        DKApplyDarkInkToYYLabel(root);
    } else if ([root isKindOfClass:UITextView.class]) {
        UITextView *tv = (UITextView *)root;
        UIColor *fallbackTC = (gCommentInkMode == 2) ? UIColor.whiteColor : UIColor.blackColor;
        UIColor *invTC = DKInvertColorForDarkGlass(tv.textColor ?: fallbackTC);
        if (invTC) {
            objc_setAssociatedObject(tv, &kDarkInkOrigTextColorKey, tv.textColor ?: fallbackTC, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (!objc_getAssociatedObject(tv, &kDetailTypingColorKey)) {
                objc_setAssociatedObject(tv, &kDetailTypingColorKey, tv.typingAttributes[NSForegroundColorAttributeName] ?: NSNull.null,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            [gDarkInkViews addObject:tv];
            tv.textColor = invTC;
            NSMutableDictionary *typing = [tv.typingAttributes mutableCopy] ?: [NSMutableDictionary dictionary];
            typing[NSForegroundColorAttributeName] = invTC;
            tv.typingAttributes = typing;
        }
        if (DKInvertColorForDarkGlass(tv.tintColor)) {
            objc_setAssociatedObject(tv, &kDarkInkOrigTintKey, tv.tintColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [gDarkInkViews addObject:tv];
            tv.tintColor = (gCommentInkMode == 2)
                ? [UIColor colorWithRed:0.086 green:0.094 blue:0.137 alpha:0.92]
                : UIColor.whiteColor;
        }
    } else if ([root isKindOfClass:UIButton.class]) {
        UIButton *btn = (UIButton *)root;
        BOOL coloredPill = (gCommentInkMode == 2 && DKViewHasColoredPillBackground(btn));
        UIImage *img = [btn imageForState:UIControlStateNormal];
        CGSize bsz = btn.bounds.size;
        if (!coloredPill && img && MAX(img.size.width, img.size.height) <= 30.0 && MIN(bsz.width, bsz.height) <= 52.0) {
            if (img.renderingMode == UIImageRenderingModeAlwaysTemplate) {
                if (DKInvertColorForDarkGlass(btn.tintColor)) {
                    if (!objc_getAssociatedObject(btn, &kDarkInkOrigTintKey)) {
                        objc_setAssociatedObject(btn, &kDarkInkOrigTintKey, btn.tintColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    [gDarkInkViews addObject:btn];
                    btn.tintColor = (gCommentInkMode == 2)
                        ? [UIColor colorWithRed:0.086 green:0.094 blue:0.137 alpha:0.86]
                        : [UIColor colorWithWhite:1.0 alpha:0.88];
                }
            } else if (gCommentInkMode == 2 ? DKImageIsMonochromeLightIcon(img) : DKImageIsMonochromeDarkIcon(img)) {
                UIImage *invImg = (gCommentInkMode == 2) ? DKDarkInvertedIconImage(img) : DKWhiteInvertedIconImage(img);
                if (invImg) {
                    if (!objc_getAssociatedObject(btn, &kDarkInkOrigImageKey)) {
                        objc_setAssociatedObject(btn, &kDarkInkOrigImageKey, img, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    [gDarkInkViews addObject:btn];
                    [btn setImage:invImg forState:UIControlStateNormal];
                }
            }
        }
        UIColor *titleCol = coloredPill ? nil : [btn titleColorForState:UIControlStateNormal];
        BOOL footer = DKCommentReplyFooterButton(btn);
        UIColor *invTitle = DKCommentLabelInk(titleCol, footer);
        if (invTitle) {
            if (!objc_getAssociatedObject(btn, &kDarkInkOrigTextColorKey)) {
                objc_setAssociatedObject(btn, &kDarkInkOrigTextColorKey, titleCol, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            [gDarkInkViews addObject:btn];
            [btn setTitleColor:invTitle forState:UIControlStateNormal];
        }
        NSAttributedString *btnAttr = coloredPill ? nil : [btn attributedTitleForState:UIControlStateNormal];
        NSAttributedString *invBtnAttr = (btnAttr.length > 0) ? DKInvertAttributedStringForDarkGlass(btnAttr, footer, footer) : nil;
        if (invBtnAttr) {
            NSAttributedString *saved = objc_getAssociatedObject(btn, &kDarkInkOrigAttrTextKey);
            if (!saved || ![saved.string isEqualToString:btnAttr.string]) {
                objc_setAssociatedObject(btn, &kDarkInkOrigAttrTextKey, btnAttr, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            [gDarkInkViews addObject:btn];
            gDarkInkWriting = YES;
            [btn setAttributedTitle:invBtnAttr forState:UIControlStateNormal];
            gDarkInkWriting = NO;
        }
        // 右上角放大/关闭胶囊按钮浅暗底色提亮为暗色玻璃微亮底
        if (gCommentInkMode == 1 && [clsName containsString:@"CommentInteractionBaseButton"] && btn.backgroundColor) {
            CGFloat r = 0, g = 0, b = 0, a = 0;
            if (DKColorExtractRGBA(btn.backgroundColor, &r, &g, &b, &a) && a > 0.01 && a < 0.30
                && (0.2126 * r + 0.7152 * g + 0.0722 * b) < 0.35) {
                objc_setAssociatedObject(btn, &kDarkInkOrigBgColorKey, btn.backgroundColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [gDarkInkViews addObject:btn];
                btn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
            }
        }
    } else if ([root isKindOfClass:UIImageView.class]) {
        UIImageView *iv = (UIImageView *)root;
        CGSize sz = iv.bounds.size;
        BOOL looksLikeAvatar = (iv.layer.cornerRadius >= 6.0 || MAX(sz.width, sz.height) > 28.0);
        BOOL managedByParentButton = ([iv.superview isKindOfClass:UIButton.class]
                                      && [(UIButton *)iv.superview imageForState:UIControlStateNormal] != nil);
        if (!looksLikeAvatar && !managedByParentButton && iv.image
            && MAX(iv.image.size.width, iv.image.size.height) <= 30.0) {
            if (iv.image.renderingMode == UIImageRenderingModeAlwaysTemplate) {
                if (DKInvertColorForDarkGlass(iv.tintColor)) {
                    if (!objc_getAssociatedObject(iv, &kDarkInkOrigTintKey)) {
                        objc_setAssociatedObject(iv, &kDarkInkOrigTintKey, iv.tintColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    [gDarkInkViews addObject:iv];
                    iv.tintColor = (gCommentInkMode == 2)
                        ? [UIColor colorWithRed:0.086 green:0.094 blue:0.137 alpha:0.86]
                        : [UIColor colorWithWhite:1.0 alpha:0.86];
                }
            } else if (gCommentInkMode == 2 ? DKImageIsMonochromeLightIcon(iv.image) : DKImageIsMonochromeDarkIcon(iv.image)) {
                UIImage *invImg = (gCommentInkMode == 2) ? DKDarkInvertedIconImage(iv.image) : DKWhiteInvertedIconImage(iv.image);
                if (invImg) {
                    objc_setAssociatedObject(iv, &kDarkInkOrigImageKey, iv.image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    [gDarkInkViews addObject:iv];
                    iv.image = invImg;
                }
            }
        }
    } else {
        // 1. AWEGrowingTextView 占位文字色
        SEL phGet = NSSelectorFromString(@"placeholderColor");
        SEL phSet = NSSelectorFromString(@"setPlaceholderColor:");
        if ([root respondsToSelector:phGet] && [root respondsToSelector:phSet]) {
            id rawPh = ((id (*)(id, SEL))objc_msgSend)(root, phGet);
            if ([rawPh isKindOfClass:UIColor.class]) {
                UIColor *invPh = DKInvertColorForDarkGlass((UIColor *)rawPh);
                if (invPh) {
                    objc_setAssociatedObject(root, &kDarkInkOrigPlaceholderColorKey, rawPh, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    [gDarkInkViews addObject:root];
                    ((void (*)(id, SEL, id))objc_msgSend)(root, phSet, invPh);
                }
            }
        }
        // 2. 分页下划线指示条（IESSegmentedIndicator）与细分隔线
        if ([clsName isEqualToString:@"IESSegmentedIndicator"] && root.backgroundColor) {
            UIColor *invInd = DKInvertColorForDarkGlass(root.backgroundColor);
            if (invInd) {
                objc_setAssociatedObject(root, &kDarkInkOrigBgColorKey, root.backgroundColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [gDarkInkViews addObject:root];
                root.backgroundColor = invInd;
            }
        } else if (root.backgroundColor && CGRectGetHeight(root.bounds) > 0.1 && CGRectGetHeight(root.bounds) <= 2.2
                   && CGRectGetWidth(root.bounds) >= 14.0) {
            // 评论面板顶部抓手下方的全宽横穿细线（depth<=4, width>=180, y<=76）在液态玻璃下直接隐藏不提亮，保持抓手区通透干净
            BOOL isTopHeaderDivider = (depth <= 4 && root.subviews.count == 0
                                       && CGRectGetWidth(root.bounds) >= 180.0
                                       && CGRectGetMinY(root.frame) >= -2.0
                                       && CGRectGetMinY(root.frame) <= 76.0);
            BOOL isFloatingBottomDivider = NO;
            if (!isTopHeaderDivider && root.subviews.count == 0 && CGRectGetWidth(root.bounds) >= 180.0
                && gLastInputContainer
                && (DKCommentFloatingInputBarActiveForContainer(gLastInputContainer)
                    || DKCommentFloatingEditCardActiveForContainer(gLastInputContainer))) {
                if ([root isDescendantOfView:gLastInputContainer]) {
                    isFloatingBottomDivider = YES;
                } else if (gLastPanelSlot && [root isDescendantOfView:gLastPanelSlot]) {
                    CGRect inPanel = [root convertRect:root.bounds toView:gLastPanelSlot];
                    if (CGRectGetMinY(inPanel) >= CGRectGetHeight(gLastPanelSlot.bounds) - 116.0) {
                        isFloatingBottomDivider = YES;
                    }
                }
            }
            CGFloat r = 0, g = 0, b = 0, a = 0;
            if (isTopHeaderDivider || isFloatingBottomDivider) {
                objc_setAssociatedObject(root, &kDarkInkOrigBgColorKey, root.backgroundColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [gDarkInkViews addObject:root];
                root.backgroundColor = UIColor.clearColor;
            } else if (gCommentInkMode == 1 && DKAdjustFadeFactor(root) > 0.01
                       && DKColorExtractRGBA(root.backgroundColor, &r, &g, &b, &a) && a > 0.02 && a < 0.45
                       && (0.2126 * r + 0.7152 * g + 0.0722 * b) < 0.35) {
                if (!objc_getAssociatedObject(root, &kDarkInkOrigBgColorKey)) {
                    objc_setAssociatedObject(root, &kDarkInkOrigBgColorKey, root.backgroundColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                [gDarkInkViews addObject:root];
                root.backgroundColor = [UIColor colorWithWhite:1.0 alpha:(CGRectGetWidth(root.bounds) <= 40.0 ? 0.30 : 0.16)];
            }
        }
    }

    for (UIView *sub in root.subviews) {
        DKApplyDarkInkToViewTree(sub, depth + 1);
    }
}

// 单元格复用和点赞、回复更新不一定改变高度，布局后只刷新刚被宿主重配的局部。
void DKCommentGlassSyncInk(UIView *view) {
    if (!gDarkInkActive || gDarkInkWriting || !view.window) return;
    if ((gLastInputContainer && [view isDescendantOfView:gLastInputContainer])
        || (gLastPanelSlot && [view isDescendantOfView:gLastPanelSlot])) {
        DKApplyDarkInkToViewTree(view, 0);
    }
}

static void DKRestoreDarkInkForView(UIView *view) {
    if (!view) return;
    gDarkInkWriting = YES;
    id origLayout = objc_getAssociatedObject(view, &kDarkInkOrigLayoutKey);
    if (origLayout) {
        SEL setLayoutSel = NSSelectorFromString(@"setTextLayout:");
        if ([view respondsToSelector:setLayoutSel] && [view respondsToSelector:@selector(textLayout)]
            && ((id (*)(id, SEL))objc_msgSend)(view, @selector(textLayout)) == objc_getAssociatedObject(view, &kDarkInkAppliedLayoutKey)) {
            ((void (*)(id, SEL, id))objc_msgSend)(view, setLayoutSel, origLayout);
        }
        objc_setAssociatedObject(view, &kDarkInkOrigLayoutKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kDarkInkAppliedLayoutKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIColor *origTC = objc_getAssociatedObject(view, &kDarkInkOrigTextColorKey);
    if (origTC) {
        if ([view isKindOfClass:UILabel.class]) ((UILabel *)view).textColor = origTC;
        else if ([view isKindOfClass:UITextView.class]) {
            UITextView *tv = (UITextView *)view;
            tv.textColor = origTC;
            id color = objc_getAssociatedObject(tv, &kDetailTypingColorKey);
            if (color) {
                NSMutableDictionary *typing = [tv.typingAttributes mutableCopy];
                typing[NSForegroundColorAttributeName] = color == NSNull.null ? nil : color;
                tv.typingAttributes = typing;
                objc_setAssociatedObject(tv, &kDetailTypingColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
        else if ([view isKindOfClass:UIButton.class]) [(UIButton *)view setTitleColor:origTC forState:UIControlStateNormal];
        else if ([view respondsToSelector:@selector(setTextColor:)]) {
            ((void (*)(id, SEL, id))objc_msgSend)(view, @selector(setTextColor:), origTC);
        }
        objc_setAssociatedObject(view, &kDarkInkOrigTextColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSAttributedString *origAttr = objc_getAssociatedObject(view, &kDarkInkOrigAttrTextKey);
    if (origAttr) {
        if ([view isKindOfClass:UIButton.class]) {
            UIButton *btn = (UIButton *)view;
            NSString *curTitle = [btn attributedTitleForState:UIControlStateNormal].string ?: [btn titleForState:UIControlStateNormal] ?: @"";
            if ([origAttr.string isEqualToString:curTitle]) {
                [btn setAttributedTitle:origAttr forState:UIControlStateNormal];
            }
        } else if ([view isKindOfClass:UILabel.class]) {
            UILabel *lbl = (UILabel *)view;
            if ([origAttr.string isEqualToString:(lbl.text ?: @"")]) {
                lbl.attributedText = origAttr;
            }
        } else if ([view respondsToSelector:@selector(setAttributedText:)]) {
            ((void (*)(id, SEL, id))objc_msgSend)(view, @selector(setAttributedText:), origAttr);
        }
        objc_setAssociatedObject(view, &kDarkInkOrigAttrTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIColor *origTint = objc_getAssociatedObject(view, &kDarkInkOrigTintKey);
    if (origTint) {
        view.tintColor = origTint;
        objc_setAssociatedObject(view, &kDarkInkOrigTintKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIColor *origPh = objc_getAssociatedObject(view, &kDarkInkOrigPlaceholderColorKey);
    if (origPh) {
        SEL phSet = NSSelectorFromString(@"setPlaceholderColor:");
        if ([view respondsToSelector:phSet]) {
            ((void (*)(id, SEL, id))objc_msgSend)(view, phSet, origPh);
        }
        objc_setAssociatedObject(view, &kDarkInkOrigPlaceholderColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIColor *origBg = objc_getAssociatedObject(view, &kDarkInkOrigBgColorKey);
    if (origBg) {
        view.backgroundColor = origBg;
        objc_setAssociatedObject(view, &kDarkInkOrigBgColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIImage *origImg = objc_getAssociatedObject(view, &kDarkInkOrigImageKey);
    if (origImg) {
        if ([view isKindOfClass:UIButton.class]) [(UIButton *)view setImage:origImg forState:UIControlStateNormal];
        else if ([view isKindOfClass:UIImageView.class]) ((UIImageView *)view).image = origImg;
        objc_setAssociatedObject(view, &kDarkInkOrigImageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    gDarkInkWriting = NO;
}

void DKCommentSyncDetailEditorInk(UIView *middle, BOOL dark) {
    if (!middle || gDarkInkWriting) return;
    NSHashTable<UIView *> *editor = objc_getAssociatedObject(middle, &kDetailEditorInkKey);
    if (!dark) {
        for (UIView *item in editor.allObjects) DKRestoreDarkInkForView(item);
        objc_setAssociatedObject(middle, &kDetailEditorInkKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!editor) {
        editor = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(middle, &kDetailEditorInkKey, editor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // 复用面板的单色图标和富文本处理，但独立保存快捷评论的颜色，面板关闭不能清掉当前编辑态。
    NSHashTable<UIView *> *panel = gDarkInkViews;
    NSInteger mode = gCommentInkMode;
    gDarkInkViews = editor;
    gCommentInkMode = 1;
    DKApplyDarkInkToViewTree(middle, 0);
    gCommentInkMode = mode;
    gDarkInkViews = panel;
}

static void DKRestoreAllDarkInk(void) {
    gDarkInkActive = NO;
    gCommentInkMode = 0;
    NSArray<UIView *> *views = gDarkInkViews.allObjects;
    [gDarkInkViews removeAllObjects];
    for (UIView *view in views) {
        DKRestoreDarkInkForView(view);
    }
}

static void DKSyncCommentDarkInkForActivePanel(void) {
    UIView *panel = gLastPanelSlot;
    UIView *input = gLastInputContainer;
    NSInteger wantMode = DKCommentTargetInkMode(panel);
    if (wantMode == 0) {
        if (gDarkInkActive || gCommentInkMode != 0 || gDarkInkViews.count > 0) {
            gDarkInkGeneration++;
            DKRestoreAllDarkInk();
        }
        return;
    }
    if (gCommentInkMode != 0 && gCommentInkMode != wantMode) {
        DKRestoreAllDarkInk();
    }
    BOOL toggled = (!gDarkInkActive || gCommentInkMode != wantMode);
    if (toggled) gDarkInkGeneration++;
    gCommentInkMode = wantMode;
    gDarkInkActive = YES;
    if (panel) DKApplyDarkInkToViewTree(panel, 0);
    // 只清理评论控制器或底栏内贴底的提示底板。列表、关闭按钮和评论内容保留原交互。
    if (panel.window && input && DKCommentFloatingInputBarActiveForContainer(input)) {
        for (UIView *host in @[gLastController.viewIfLoaded ?: panel, panel, input]) {
            for (UIView *bar in host.subviews) {
                if (bar == input || bar == panel || bar.hidden || [bar isKindOfClass:UIScrollView.class]
                    || [bar isKindOfClass:UIControl.class] || [bar isKindOfClass:UIImageView.class]) continue;
                CGFloat h = CGRectGetHeight(bar.bounds);
                if (h < 24 || h > 68 || CGRectGetWidth(bar.bounds) < CGRectGetWidth(panel.bounds) - 1) continue;
                CGRect frame = [bar convertRect:bar.bounds toView:panel.window];
                if (fabs(CGRectGetMaxY(frame) - CGRectGetHeight(panel.window.bounds)) > 1) continue;
                DKClearCoverColor(bar, YES);
                if (host == gLastController.viewIfLoaded) DKApplyDarkInkToViewTree(bar, 0);
            }
        }
    }
    if (input) DKApplyDarkInkToViewTree(input, 0);
}

#pragma mark - 折叠提示条

// 对某条评论点「不喜欢」后，抖音把这条 Cell 压矮并亮出「① 该评论被折叠」提示条。
//
// **那块不透明底不是同色隐形块，是抖音的功能性遮罩**：折叠时它并不隐藏旧的时间 / 回复 label，
// 而是拿提示条这块不透明色盖住它们（实测提示条 {60,30,276.05,18} 正好罩住时间 {60,31,93,16}
// 与回复 {169,31,26,16}）。所以只清底色会让两层文字叠在一起，必须同时替抖音把被罩住的那几个
// 兄弟藏起来——0.5.6-beta4 只清不藏，就是「缩放后折叠评论很错乱」。
//
// 提示条在每个 Cell 里都预先存在（alpha=0、底色 clear），折叠时抖音只改 alpha 与底色，
// **没有任何视图新增**，所以挂在「Cell 上屏」上的钩子对原地折叠永远不响。
// 判据全部现取现算、不存状态机：每次收敛都按提示条此刻的状态决定藏还是放。
static const NSUInteger kDKFoldWalkDepth = 3;

static BOOL DKFoldRowActive(UIView *fold) {
    if (!DKViewIsVisible(fold)) return NO;
    // 底色被我们清过之后就只剩记忆可认，两者取其一。
    return DKColorIsOpaque(fold.backgroundColor)
        || objc_getAssociatedObject(fold, &kCoverOriginalColorKey) != nil;
}

static void DKUnmaskFoldSibling(UIView *view) {
    NSNumber *original = objc_getAssociatedObject(view, &kFoldMaskedHiddenKey);
    if (!original) return;
    objc_setAssociatedObject(view, &kFoldMaskedHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [gFoldMaskedViews removeObject:view];
    view.hidden = original.boolValue;
}

static void DKRestoreAllFoldMasks(void) {
    NSArray<UIView *> *views = gFoldMaskedViews.allObjects;
    for (UIView *view in views) DKUnmaskFoldSibling(view);
    [gFoldMaskedViews removeAllObjects];
}

// 收敛一条折叠提示条：亮着就清底色 + 藏被它完整罩住的可见兄弟，灭了就原样放回去。
// 「完整罩住」而不是「相交」——头像在左、点赞与不喜欢在右、昵称在上、正文比它宽，都不会命中。
static void DKSyncFoldRow(UIView *fold) {
    UIView *parent = fold.superview;
    if (!parent) return;

    if (!DKFoldRowActive(fold)) {
        // 只放兄弟，**不把底色还回去**。取消不喜欢时抖音是用动画把提示条 alpha 收到 0 的，
        // 而 view.alpha 读的是 model 值——动画一开始它就是 0 了，presentation 还整整齐齐在屏上。
        // 这时候写回不透明白色，就是那一下「展开前闪一块折叠底色」。
        // 也不存在「没还原」的问题：抖音自己的未折叠态本来就是 alpha 0 + 底色 clear
        // （原始评论导出实测），留着 clear 正是它该有的样子；记忆留着还能顺带挡住抖音在
        // 这段动画里的回写，下次再折叠时也不会先闪一下白。关开关走 DKRestoreAllCovers() 还原。
        for (UIView *sibling in parent.subviews) DKUnmaskFoldSibling(sibling);
        return;
    }

    DKClearCoverColor(fold);
    CGRect covered = fold.frame;
    for (UIView *sibling in parent.subviews) {
        if (sibling == fold) continue;
        if (objc_getAssociatedObject(sibling, &kFoldMaskedHiddenKey)) continue;
        if (sibling.hidden || !CGRectContainsRect(covered, sibling.frame)) continue;
        objc_setAssociatedObject(sibling, &kFoldMaskedHiddenKey, @(sibling.hidden),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gFoldMaskedViews addObject:sibling];
        sibling.hidden = YES;
    }
}

static void DKSyncFoldRowsIn(UIView *view, Class foldClass, NSUInteger depth) {
    if (depth > kDKFoldWalkDepth) return;
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:foldClass]) {
            DKSyncFoldRow(sub);
            continue;
        }
        if ([sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIImageView.class]) continue;
        DKSyncFoldRowsIn(sub, foldClass, depth + 1);
    }
}

#pragma mark - 输入区小控件栏

// 小表情栏与发布引导栏都是键盘的输入附件，住在 UITextEffectsWindow 里，不在评论控制器的
// 视图树内。它们上面那条窗口链（UITextEffectsWindow / UITrackingWindowView /
// UIKeyboardItemContainerView）底色全为 nil，只有它们自己是不透明的；而它们的矩形恒落在输入栏
// 容器之内（容器高 = 输入栏高 + 键盘高）。所以清掉这一块底色，透出来的就是输入栏那块玻璃本身
// ——同一块玻璃，天生同档、不叠加。
//
// 两种形态同形、可同时在世（有评论时小表情栏在，零评论时发布引导栏在），所以按「在场全部」处理，
// 不取最后一个。只在能证明「输入栏玻璃就在它背后」时才清，证明不了就保留抖音原样，不留一条
// 没有玻璃的横条。
static void DKApplyEmoticonBars(void) {
    if (!DKCommentGlassEnabled()) return;
    UIView *activeCardContainer = nil;
    if (gLastInputContainer && gLastInputContainer.window
        && DKCommentFloatingEditCardActiveForContainer(gLastInputContainer)) {
        activeCardContainer = gLastInputContainer;
    } else {
        activeCardContainer = DKCommentActiveDetailEditContainer();
    }
    // 编辑时快捷表情栏由 DKCommentBottomBar 清底，不添加材质。
    if (activeCardContainer.window) return;
    // 收键盘后悬浮胶囊已摘掉满宽玻璃，底部提示的背板是评论面板本身。
    if (DKCommentFloatingInputBarActiveForContainer(gLastInputContainer) && gLastPanelSlot.window) {
        UIWindow *window = gLastPanelSlot.window;
        for (UIView *bar in gEmoticonBars.allObjects) {
            if (!bar.window || bar.window.windowScene != window.windowScene) continue;
            CGRect rect = [window convertRect:[bar convertRect:bar.bounds toView:bar.window] fromWindow:bar.window];
            if (CGRectGetMaxY(rect) >= CGRectGetHeight(window.bounds) - 1 &&
                CGRectGetMinY(rect) >= CGRectGetHeight(window.bounds) - 68) {
                DKClearCoverColor(bar, YES);
                DKApplyDarkInkToViewTree(bar, 0);
            }
        }
        return;
    }
    UIVisualEffectView *glass = DKUsableInputGlass();
    if (!glass) return;

    // 两个窗口都是满屏同原点，各自的窗口坐标可以直接比。
    CGRect glassRect = [glass convertRect:glass.bounds toView:nil];
    for (UIView *bar in gEmoticonBars.allObjects) {
        if (!bar.window) continue;
        CGRect barRect = [bar convertRect:bar.bounds toView:nil];
        if (!CGRectContainsRect(CGRectInset(glassRect, -0.5, -0.5), barRect)) continue;
        DKClearCoverColor(bar);
    }
}

#pragma mark - 同步

// 输入栏在「移除评论区底栏」开启时被压成 alpha 0，此时整段不做；它的显隐 owner 是
// DKCommentBottomBar，这里只读不写。只挂壳与几何，effect 由调用方在 CATransaction 外 materialize。
//
// 玻璃挂在**容器**上而不是里面的底色槽上：容器才是「整个输入区」这个语义单位。拉起艾特面板时
// 抖音把底色槽整体下移、腾出顶上 120pt 给艾特面板，玻璃跟着底色槽走就够不到那一块；
// 挂在容器上则不管抖音在里面怎么挪槽位，覆盖范围都等于输入区本身。
// 容器里各种不透明底（底色槽、艾特面板、表情面板及其 tab 条）统一交给满幅清扫。
static void DKSyncInputGlass(UIView *container) API_AVAILABLE(ios(26.0)) {
    if (!DKViewIsVisible(container)) return;

    // 顶边露在主面板槽位之上时它是压在视频上的自由边，按原生那条盖条给 8pt 圆角；
    // 贴着主面板玻璃时必须平角——给了圆角会在两角露出原始视频。
    UIView *panel = gLastPanelSlot;
    BOOL freeTopEdge = (panel != nil && panel.window != nil && panel.window == container.window)
        && [container convertPoint:CGPointZero toView:panel].y < -0.5;
    BOOL floatingCapsule = DKCommentFloatingInputBarActiveForContainer(container);
    BOOL floatingEditCard = !floatingCapsule && DKCommentFloatingEditCardActiveForContainer(container);

    BOOL unifiedSheet = objc_getAssociatedObject(container, &kDKCommentInputFloatingAppliedKey) != nil;
    if (floatingCapsule || floatingEditCard || unifiedSheet) {
        // 悬浮发评论框 / 悬浮评论输入框：摘除满宽底栏玻璃 DKCommentBarGlassView 并清透容器底色，保留完整主面板背板。
        DKDetachGlass(container);
        DKClearSlotColorWithMode(container, YES);
        DKClearCoverLayers(container, kDKInputCoverWalkDepth);
        gLastInputContainer = container;
    } else {
        DKGlassShape shape = freeTopEdge ? DKGlassShapeBarRounded : DKGlassShapeBarFlat;
        UIVisualEffectView *barGlass = (UIVisualEffectView *)DKAttachGlass(container, shape, NO);
        if (barGlass) {
            gLastInputContainer = container;
            // 触摸源取容器自己：工具栏按钮、发送键、艾特头像都在它的子树里。
            ((DKGlassFlexView *)barGlass).flexSourceView = container;
            if (!CGRectEqualToRect(barGlass.frame, container.bounds)) {
                barGlass.frame = container.bounds;
            }
            DKEnsureBackmost(container, barGlass);
            DKClearCoverLayers(container, kDKInputCoverWalkDepth);
        }
    }

    UIView *field = DKInputFieldSlot(container);
    if (!field) return;
    // 始终保持输入框胶囊玻璃常驻预热：展开悬浮编辑卡时仅置 alpha=0 避免嵌套折射，
    // 键盘收起瞬间零重建、零闪烁平滑显形（修复图七关闭输入框时的材质闪烁）。
    UIVisualEffectView *glass = (UIVisualEffectView *)DKAttachGlass(field, DKGlassShapeField, NO);
    if (!glass) return;
    gLastFieldSlot = field;
    if (!CGRectEqualToRect(glass.frame, field.bounds)) glass.frame = field.bounds;
    DKEnsureBackmost(field, glass);
    CGFloat wantFieldGlassAlpha = floatingEditCard ? 0.0 : 1.0;
    if (fabs(glass.alpha - wantFieldGlassAlpha) > 0.005) {
        glass.alpha = wantFieldGlassAlpha;
    }
    if (floatingEditCard) {
        DKClearSlotColorWithMode(field, YES);
    }
}

static void DKMaterializeSlotGlass(UIView *slot, UIViewController *controller) API_AVAILABLE(ios(26.0)) {
    if (!slot) return;
    UIVisualEffectView *glass = objc_getAssociatedObject(slot, &kSlotGlassKey);
    if (glass) DKMaterializeGlass(glass, controller);
}

static void DKCommentGlassSync(UIViewController *controller) API_AVAILABLE(ios(26.0)) {
    if (controller.isViewLoaded) {
        DKInsSyncNativeSystemTheme(controller.view, !DKAppearanceFollowsDouyin());
    }
    DKCommentSyncPanelContinuousTopCorners(controller);
    BOOL enabled = DKCommentGlassEnabled();
    BOOL capsuleOnly = !enabled && DKCommentFloatingCapsuleGlassOnlyEnabled();
    if (!enabled && !capsuleOnly && !gEverAttached) return;

    UIView *panel = DKPanelSlot(controller);
    if (!panel) return;

    UIView *inputContainer = DKInputContainer(controller);

    if (!enabled && !capsuleOnly) {
        // 还原一次即收敛：槽位记忆清空后，后续布局只剩几次空查找。
        // 玻璃可能正处在「整块被盖住」的隐藏态，DKDetachGlass 直接把它摘掉，不必先复位。
        DKRestoreAllDarkInk();
        DKDetachGlass(panel);
        DKDetachGlass(inputContainer);
        DKDetachGlass(DKInputFieldSlot(inputContainer));
        DKRestoreAllCovers();
        DKRestoreAllFoldMasks();
        return;
    }

    if (capsuleOnly) {
        // 用户未开整块评论面板玻璃、但开启了「悬浮发评论框」：主面板保持原生，发评胶囊单独挂载真正的 iOS 26 液态玻璃。
        DKRestoreAllDarkInk();
        DKDetachGlass(panel);
        DKDetachGlass(inputContainer);
        DKObserveGlassStyle(panel);
        UIUserInterfaceStyle capStyle = DKPluginInterfaceStyle(panel);
        gLastPanelSlot = panel;
        gLastController = controller;
        gLastInputContainer = inputContainer;
        UIView *field = DKCommentFloatingInputBarActiveForContainer(inputContainer)
            ? DKInputFieldSlot(inputContainer) : nil;
        if (field && DKViewIsVisible(inputContainer)) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            UIVisualEffectView *fieldGlass = (UIVisualEffectView *)DKAttachGlass(field, DKGlassShapeField, NO);
            if (fieldGlass) {
                gLastFieldSlot = field;
                if (!CGRectEqualToRect(fieldGlass.frame, field.bounds)) fieldGlass.frame = field.bounds;
                DKEnsureBackmost(field, fieldGlass);
            }
            [CATransaction commit];
            gGlassStyle = (capStyle == UIUserInterfaceStyleUnspecified) ? UIUserInterfaceStyleDark : capStyle;
            DKMaterializeSlotGlass(field, controller);
        } else {
            DKDetachGlass(DKInputFieldSlot(inputContainer));
        }
        return;
    }

    DKObserveGlassStyle(panel);
    UIUserInterfaceStyle style = DKGlassStyleForView(panel);

    // 已挂载的主面板玻璃在键盘弹出/收起动画事务内必须继承 UIView 键盘动画曲线同步伸缩高度，
    // 禁止被 setDisableActions:YES 瞬时截断成 130pt 导致「弹出键盘跳一下」；首次挂载仍禁隐式动画防初帧拖影。
    UIView *priorGlass = objc_getAssociatedObject(panel, &kSlotGlassKey);
    BOOL panelGlassAlreadyMounted = (priorGlass != nil && priorGlass.superview == panel
                                     && CGRectGetHeight(priorGlass.bounds) > 1.0);
    BOOL inInheritedAnim = ([UIView inheritedAnimationDuration] > 0.001);
    BOOL animatePanelHeight = (panelGlassAlreadyMounted && inInheritedAnim);

    UIVisualEffectView *panelGlass = nil;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    NSValue *lastSweptVal = objc_getAssociatedObject(panel, &kPanelSweptSizeKey);
    CGSize curPanelSize = panel.bounds.size;
    BOOL panelGeomChanged = (!lastSweptVal || !CGSizeEqualToSize(lastSweptVal.CGSizeValue, curPanelSize));

    panelGlass = (UIVisualEffectView *)DKAttachGlass(panel, DKGlassShapeTopRounded, NO);
    if (panelGlass) {
        gLastPanelSlot = panel;
        gLastController = controller;

        DKEnsureBackmost(panel, panelGlass);
        if (panelGeomChanged) {
            objc_setAssociatedObject(panel, &kPanelSweptSizeKey, [NSValue valueWithCGSize:curPanelSize], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKClearCoverLayers(panel, kDKPanelCoverWalkDepth);
        }

        // 先摆输入栏；若当前不在键盘过渡动画内则同步定高，否则提交事务后随键盘动画曲线平滑定高。
        DKSyncInputGlass(inputContainer);
        if (!animatePanelHeight) {
            DKSyncPanelGlassHeight();
        }
    }

    [CATransaction commit];
    if (panelGlass && animatePanelHeight) {
        DKSyncPanelGlassHeight();
    }

    // 几何就位后统一更新已存在的材质，再让新玻璃从 nil → effect materialize。
    if (panelGlass) {
        DKApplyGlassStyle(style, !panelGlassAlreadyMounted);
        DKMaterializeGlass(panelGlass, controller);
        if (DKViewIsVisible(inputContainer)) {
            DKMaterializeSlotGlass(inputContainer, controller);
            DKMaterializeSlotGlass(DKInputFieldSlot(inputContainer), controller);
        }
        DKApplyEmoticonBars();
    }
}

void DKCommentGlassSyncController(UIViewController *controller) {
    if (!controller) return;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKCommentGlassSyncController(controller); });
        return;
    }
    if (!controller.isViewLoaded) return;
    if (@available(iOS 26.0, *)) {
        DKCommentGlassSync(controller);
    }
}

void DKCommentGlassRefreshActiveController(void) {
    DKCommentGlassSyncController(gLastController);
}

#pragma mark - Hook

%group DKCommentFloatingSheetHooks

%hook UIView

- (void)setFrame:(CGRect)frame {
    if (objc_getAssociatedObject(self, &kDKSheetManagedPanelKey)
        && !objc_getAssociatedObject(self, &kDKSheetBusy)
        && DKPrefBool(DKKeyCommentFloatingSheet)
        && CGAffineTransformIsIdentity(self.transform)) {
        CGRect clamped = DKCommentClampedFloatingPanelFrame(self, frame);
        if (!CGRectEqualToRect(clamped, frame)) {
            // 原生每次移动都产生新的源坐标。保留旧值会让下一次布局撤销这次移动。
            objc_setAssociatedObject(self, &kDKSheetFrames,
                                     @[[NSValue valueWithCGRect:frame], [NSValue valueWithCGRect:clamped]],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            frame = clamped;
        }
    }
    %orig(frame);
}

- (void)setCenter:(CGPoint)center {
    if (objc_getAssociatedObject(self, &kDKSheetManagedPanelKey)
        && !objc_getAssociatedObject(self, &kDKSheetBusy)
        && DKPrefBool(DKKeyCommentFloatingSheet)
        && !DKCommentFullPanelOnScreen()) {
        UIView *sv = self.superview;
        CGFloat width = sv.bounds.size.width;
        if (sv && width >= 280.0 && self.bounds.size.height > 0.0
            && !(self.bounds.size.height >= sv.bounds.size.height - 2.0
                 && center.y <= sv.bounds.size.height * 0.5 + 2.0)) {
            center.x = CGRectGetMidX(sv.bounds);
        }
    }
    %orig(center);
}

%end

%end

// 面板生命周期由 DKCommentBottomBar 统一驱动，玻璃在处理输入栏状态后同步一次。
%group DKCommentGlassHooks

%hook UIView

- (void)setBackgroundColor:(UIColor *)color {
    if (objc_getAssociatedObject(self, &kSlotOriginalColorKey) && DKColorHasVisibleFill(color)) {
        %orig(UIColor.clearColor);
        return;
    }
    if (objc_getAssociatedObject(self, &kCoverOriginalColorKey) && DKColorIsOpaque(color)) {
        %orig(UIColor.clearColor);
        return;
    }
    %orig;
}

%end

%end

// 小表情栏与发布引导栏都随键盘来去，且不在评论控制器的视图树里——遍历找不到它们，只能按类名
// 挂钩。玻璃可能比它们后到，所以 DKCommentGlassSync 末尾也补一次（弱集合记住在场的每一块）。
//
// 只在功能开启时处理：关闭时的还原会把底色写回，发布引导栏的写入钩子不能再触发同步。
void DKCommentGlassTrackAccessory(UIView *bar) {
    if (!DKCommentGlassEnabled()) return;
    [gEmoticonBars addObject:bar];
    DKApplyEmoticonBars();
    // 小表情栏在屏 = 回复输入区已就位。此时若还没有可用的输入栏玻璃，说明抖音把输入栏从
    // 常驻态挪上来那一下没走评论控制器的布局回调（「移除评论区底栏」开着时常驻态整条被压成
    // alpha 0，那之前也没机会挂）。这是回复态确定会走到的时机，补一次同步；
    // 玻璃就位后本判据即不成立，不会反复进来。
    if (@available(iOS 26.0, *)) {
        if (!DKUsableInputGlass() && gLastController && !DKCommentFloatingEditCardActiveForContainer(gLastInputContainer))
            DKCommentGlassSync(gLastController);
    }
}

%group DKCommentFoldHook

static inline void DKCommentKeepFloatingPanelCentered(void) {
    if (!DKPrefBool(DKKeyCommentFloatingSheet) || !gLastController || !gLastPanelSlot) return;
    UIView *sv = gLastPanelSlot.superview;
    if (!sv || objc_getAssociatedObject(gLastPanelSlot, &kDKSheetBusy)) return;
    CGFloat width = sv.bounds.size.width;
    if (width < 280.0 || DKCommentFullPanelOnScreen()) return;
    CGFloat wantX = CGRectGetMinX(sv.bounds) + DKSheetSide(width);
    CGFloat wantW = width - 2.0 * DKSheetSide(width);
    if (fabs(gLastPanelSlot.frame.origin.x - wantX) > 0.25 || fabs(gLastPanelSlot.frame.size.width - wantW) > 0.5) {
        DKCommentSyncPanelContinuousTopCorners(gLastController);
    }
}

%hook AWEListKitMagicCollectionView

- (void)setContentOffset:(CGPoint)contentOffset {
    %orig(contentOffset);
    DKCommentKeepFloatingPanelCentered();
}

- (void)layoutSubviews {
    %orig;
    DKCommentKeepFloatingPanelCentered();
    if (!DKCommentGlassEnabled()) return;
    static char kDKFoldCellGeomStampKey;
    Class foldClass = DKFoldDisplayClass();
    BOOL checkInk = (gDarkInkActive && gLastPanelSlot && [self isDescendantOfView:gLastPanelSlot]);
    for (UICollectionViewCell *cell in self.visibleCells) {
        NSInteger hQuant = (NSInteger)llround(CGRectGetHeight(cell.bounds) * 10.0);
        if (foldClass) {
            NSInteger foldStamp = (hQuant << 6) | (NSInteger)(cell.contentView.subviews.count & 0x3F);
            NSNumber *prevFold = objc_getAssociatedObject(cell, &kDKFoldCellGeomStampKey);
            if (!prevFold || prevFold.integerValue != foldStamp) {
                objc_setAssociatedObject(cell, &kDKFoldCellGeomStampKey, @(foldStamp), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKSyncFoldRowsIn(cell, foldClass, 0);
            }
        }
        if (checkInk) {
            NSInteger wantStamp = (NSInteger)(gDarkInkGeneration * 100000 + hQuant);
            NSNumber *curStamp = objc_getAssociatedObject(cell, &kDarkInkCellStampKey);
            if (!curStamp || curStamp.integerValue != wantStamp) {
                objc_setAssociatedObject(cell, &kDarkInkCellStampKey, @(wantStamp), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKApplyDarkInkToViewTree(cell, 0);
            }
        }
    }
    if (checkInk) {
        // 同步扫描可见 Section Footer / Header（如「展开29条回复 ▼」所在的 CommentFooterView SupplementaryView）
        for (UIView *sub in self.subviews) {
            if ([sub isKindOfClass:UICollectionViewCell.class] || sub.hidden || sub.alpha < 0.01) continue;
            if ([sub isKindOfClass:UICollectionReusableView.class]) {
                DKApplyDarkInkToViewTree(sub, 0);
            }
        }
    }
}

%end

%end

@interface DKCommentFooterHookTarget : UICollectionReusableView
@end

%group DKCommentFooterDarkInkHook
%hook DKCommentFooterHookTarget
- (void)layoutSubviews {
    %orig;
    if (gDarkInkActive && gLastPanelSlot && [self isDescendantOfView:gLastPanelSlot]) {
        DKApplyDarkInkToViewTree(self, 0);
    }
}
- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window && gDarkInkActive && gLastPanelSlot && [(UIView *)self isDescendantOfView:gLastPanelSlot]) {
        DKApplyDarkInkToViewTree((UIView *)self, 0);
    }
}
%end
%end

// 主题刷新和异步点赞可单独重设标签，外层列表的高度和单元格都不会变。
@interface DKCommentMetadataLabel : UILabel @end
@interface DKCommentActionView : UIView @end
@interface DKCommentMiddleView : UIView @end

static void DKSyncCommentMetadata(UIView *view) {
    if (gDarkInkWriting || !NSThread.isMainThread || !view.window) return;
    if (gDarkInkActive && gLastPanelSlot && [view isDescendantOfView:gLastPanelSlot]) {
        DKApplyDarkInkToViewTree(view, 0);
    } else {
        DKNoteSyncCommentRow(view);
    }
}

%group DKCommentMetadataHook
%hook DKCommentMetadataLabel
- (void)setText:(NSString *)text {
    %orig;
    DKSyncCommentMetadata(self);
}
- (void)setTextColor:(UIColor *)color {
    %orig;
    DKSyncCommentMetadata(self);
}
- (void)setAttributedText:(NSAttributedString *)text {
    %orig;
    DKSyncCommentMetadata(self);
}
%end
%end

%group DKCommentActionHook
%hook DKCommentActionView
- (void)layoutSubviews {
    %orig;
    DKSyncCommentMetadata(self);
}
%end
%end

%group DKCommentMiddleHook
%hook DKCommentMiddleView
- (void)layoutSubviews {
    %orig;
    UIView *container = ((UIView *)self).superview;
    // Swift lays its children out again after the input container's layout.
    if (objc_getAssociatedObject(container, &kDKCommentInputFloatingAppliedKey) &&
        !DKCommentSheetSizingInput(container) && container.bounds.size.height <= 136. &&
        !DKCommentFloatingEditCardActiveForContainer(container)) {
        DKSheetRestingControls(container, YES);
    }
    if ([container.superview.nextResponder isKindOfClass:NSClassFromString(@"AWEFullPageFeedContainerViewController")]) {
        DKCommentSyncDetailEditorInk(self, DKNotePageStyle(container) == UIUserInterfaceStyleDark);
    } else {
        DKCommentGlassSyncInk(self);
    }
}
%end
%end

// 滚动和复用过程中异步写入的 YYLabel / BaseCellCommentLabel 布局与富文本。
%group DKCommentDarkInkYYHook

%hook DKCommentYYLabel

- (void)setTextLayout:(id)layout {
    %orig;
    if (gDarkInkActive && !gDarkInkWriting && layout && gLastPanelSlot && [self isDescendantOfView:gLastPanelSlot]) {
        DKApplyDarkInkToYYLabel(self);
    }
}

- (void)setAttributedText:(NSAttributedString *)attributedText {
    %orig;
    if (gDarkInkActive && !gDarkInkWriting && attributedText.length > 0 && gLastPanelSlot && [self isDescendantOfView:gLastPanelSlot]) {
        DKApplyDarkInkToYYLabel(self);
    }
}

- (void)setTextColor:(UIColor *)textColor {
    %orig;
    if (gDarkInkActive && !gDarkInkWriting && textColor && gLastPanelSlot && [self isDescendantOfView:gLastPanelSlot]) {
        DKApplyDarkInkToYYLabel(self);
    }
}

%end

%end

%group DKCommentDarkInkSegHook

%hook DKCommentSegmentedControl

- (void)layoutSubviews {
    %orig;
    if (gDarkInkActive && gLastPanelSlot && [self isDescendantOfView:gLastPanelSlot]) {
        DKApplyDarkInkToViewTree(self, 0);
    }
}

- (void)updateSelectedItemWithIndex:(NSInteger)index animated:(BOOL)animated {
    %orig;
    if (gDarkInkActive && gLastPanelSlot && [self isDescendantOfView:gLastPanelSlot]) {
        DKApplyDarkInkToViewTree(self, 0);
    }
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    UICollectionViewCell *cell = %orig;
    if (cell && gDarkInkActive && gLastPanelSlot && [self isDescendantOfView:gLastPanelSlot]) {
        DKApplyDarkInkToViewTree(cell, 0);
    }
    return cell;
}

%end

%end

// 悬浮编辑卡和一体式悬浮面板会摘下整条输入栏玻璃。@ 列表首次取色时还没有 window。
static BOOL DKCommentSearchUsesGlass(void) {
    return DKCommentGlassEnabled() || DKPrefBool(DKKeyCommentFloatingEditCard);
}

%group DKCommentSearchPanelHook

%hook AWECommentSearchViewController

- (id)obtainPanelColor {
    return DKCommentSearchUsesGlass() ? UIColor.clearColor : %orig;
}
%end
%end

%group DKCommentSearchLayoutHook
%hook AWECommentSearchViewController

- (void)viewDidLayoutSubviews {
    %orig;
    UIView *panel = self.viewIfLoaded;
    if (!panel || !DKCommentSearchUsesGlass()) return;
    // 横排头像列表可比悬浮编辑卡更宽，按 @ 面板自身宽度处理复用后的满幅底板。
    DKClearCoverColor(panel, YES);
    DKClearCoverLayers(panel, kDKInputCoverWalkDepth);
    if (gDarkInkActive) {
        DKApplyDarkInkToViewTree(panel, 0);
    } else {
        DKGlassApplyInkText(panel, DKCommentGlassUsesClearMaterial(), DKGlassStyleForView(panel));
    }
}

%end

%end

// 热更新（AB 实验位 AWERenderingOptimize4）打开的评论区「不透明绘制优化」：抖音把面板底色写进
// 列表容器与每一个 UIKit 文字视图的 backgroundColor。原版不透明面板上它们与面板同色、完全
// 看不见，玻璃一挂就是「文字带底色块 + 整块面板变色」。从这个网关关掉，等于把收到热更新的设备
// 退回没收到的那个状态——那个状态的渲染已由未热更设备的四份导出验证正确。
//
// 这是热更设备唯一的防线：beta1 曾同时上过一套按面板底色的清扫，8 份导出实测一次都没触发过
// （网关挡在绘制之前），已删。抖音改名或删掉这个方法时本组不安装，观感退回热更原样——
// 探针的「残留面板底色」会立刻从 0 变正数，据此判断要不要把那一层捡回来。
%group DKCommentRenderOptimizeHook

%hook AWECommentABTestSettings

+ (BOOL)enableCommentRenderingOptimize:(id)context {
    if (DKCommentGlassEnabled()) {
        gRenderOptimizeBlocks++;
        return NO;
    }
    return %orig;
}

%end

%end

@interface DKCommentInputContainerHookTarget : UIView
@end

static void DKCommentNotifyInputContainerGeometryChanged(UIView *view) {
    if (!NSThread.isMainThread || !view || !gLastPanelSlot || !gLastPanelSlot.window) return;
    if (view != gLastInputContainer && view.superview != gLastController.viewIfLoaded) return;
    if (view != gLastInputContainer) gLastInputContainer = view;
    if (@available(iOS 26.0, *)) {
        DKSyncPanelGlassHeight();
        DKApplyEmoticonBars();
    }
}

%group DKCommentInputGeometryHook
%hook DKCommentInputContainerHookTarget
- (void)setFrame:(CGRect)frame {
    UIView *selfView = (UIView *)self;
    CGRect prev = selfView.frame;
    // 在宿主写回满宽常驻栏时直接换算，避免先撑到满宽、再由父布局缩回的循环。
    if (objc_getAssociatedObject(selfView, &kDKCommentInputFloatingAppliedKey) && !DKCommentSheetSizingInput(selfView)) {
        UIView *root = selfView.superview;
        UIView *panel = gLastPanelSlot;
        CGRect bounds = root.bounds;
        if (panel && panel.superview == root && CGAffineTransformIsIdentity(selfView.transform) &&
            CGAffineTransformIsIdentity(panel.transform) && CGRectGetMinY(panel.frame) < CGRectGetMaxY(bounds) &&
            DKCommentRestingBarRequest(bounds.size.width, CGRectGetMaxY(bounds), frame.size.width,
                                        frame.size.height, CGRectGetMaxY(frame)) &&
            fabs(CGRectGetMinX(frame) - CGRectGetMinX(bounds)) < .5 &&
            DKPrefBool(DKKeyCommentFloatingSheet) && !DKCommentFullPanelOnScreen()) {
            frame = DKSheetDockedBar(panel.frame, frame.size.height);
        }
    }
    %orig(frame);
    if (!CGRectEqualToRect(prev, selfView.frame)) {
        DKCommentNotifyInputContainerGeometryChanged(self);
    }
}
- (void)setCenter:(CGPoint)center {
    CGPoint prev = ((UIView *)self).center;
    %orig;
    if (!CGPointEqualToPoint(prev, ((UIView *)self).center)) {
        DKCommentNotifyInputContainerGeometryChanged(self);
    }
}
- (void)setBounds:(CGRect)bounds {
    CGRect prev = ((UIView *)self).bounds;
    %orig;
    if (!CGRectEqualToRect(prev, ((UIView *)self).bounds)) {
        DKCommentNotifyInputContainerGeometryChanged(self);
    }
}
- (void)setTransform:(CGAffineTransform)transform {
    CGAffineTransform prev = ((UIView *)self).transform;
    %orig;
    if (!CGAffineTransformEqualToTransform(prev, ((UIView *)self).transform)) {
        DKCommentNotifyInputContainerGeometryChanged(self);
    }
}
- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window) DKCommentNotifyInputContainerGeometryChanged(self);
}
%end
%end

#pragma mark - 设置项注册

%ctor {
    gGlassCarriers = [NSHashTable weakObjectsHashTable];
    gClearedCovers = [NSHashTable weakObjectsHashTable];
    gFoldMaskedViews = [NSHashTable weakObjectsHashTable];
    gEmoticonBars = [NSHashTable weakObjectsHashTable];
    gDarkInkViews = [NSHashTable weakObjectsHashTable];

    Class audio = NSClassFromString(@"AWECommentAudioContentView");
    if ([audio isSubclassOfClass:UIView.class] && DKMediaMethod(audio, @selector(backPathView), "@")
        && DKMediaMethod(audio, @selector(forePathView), "@") && DKMediaMethod(audio, @selector(stateView), "@")
        && DKMediaMethod(audio, @selector(timeLabel), "@")
        && DKMediaMethod(audio, @selector(updateCommentAudioContentViewState:), "vQ")
        && DKMediaMethod(audio, @selector(onCommentUIThemeChange), "v")) {
        gAudioClass = audio;
        %init(DKCommentAudioHooks, DKCommentAudio=audio);
    }

    Class labelClass = NSClassFromString(@"AWECommentSwiftBizUI.CommentInteractionBaseLabel");
    if ([labelClass isSubclassOfClass:UILabel.class]) {
        %init(DKCommentMetadataHook, DKCommentMetadataLabel=labelClass);
    }
    Class actionClass = NSClassFromString(@"AWECommentPanelListSwiftImpl.ActionView");
    if (actionClass) {
        %init(DKCommentActionHook, DKCommentActionView=actionClass);
    }
    Class middleClass = NSClassFromString(@"AWECommentInputViewSwiftImpl.CommentInputViewMiddleContainer");
    if (middleClass) {
        %init(DKCommentMiddleHook, DKCommentMiddleView=middleClass);
    }

    DKSettingsRegister(DKKeyCommentGlass, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeGlassChoice(DKKeyCommentGlass, DKKeyCommentGlassClear, @"评论区液态玻璃", ^{
            void (^refresh)(void) = ^{
                DKCommentPadBackdropRefresh();
                UIView *slot = gLastPanelSlot;
                UIUserInterfaceStyle current = gGlassStyle;
                if (slot.window.windowScene) current = DKGlassStyleForView(slot);
                else if (current == UIUserInterfaceStyleUnspecified && slot) current = DKGlassStyleForView(slot);
                if (@available(iOS 26.0, *)) DKApplyGlassStyle(current, YES);
            };
            if ([NSThread isMainThread]) refresh();
            else dispatch_async(dispatch_get_main_queue(), refresh);
        });
        return DKSettingsWithInfo(item,
            @"评论面板与输入框的材质：关闭时保持抖音原生样式；模糊玻璃使用系统 Regular；清透玻璃显示更多背后视频细节。");
    });

    DKSettingsRegister(DKKeyCommentFloatingSheet, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyCommentFloatingSheet, @"评论区悬浮边距",
            @"开启后，半屏评论区左右保留与 INS 更多菜单一致的悬浮留白，四角采用连续曲率大圆角（全屏展开时自动恢复满宽）。");
        return DKSettingsOnChange(item, ^{
            if (gLastController) {
                DKCommentSyncPanelContinuousTopCorners(gLastController);
            }
            DKCommentGlassRefreshActiveController();
        });
    });

    %init(DKCommentFloatingSheetHooks);

    if (DKGlassOSAvailable()) {
        %init(DKCommentGlassHooks);

        if (NSClassFromString(@"AWEListKitMagicCollectionView")) {
            %init(DKCommentFoldHook);
        }

        Class footerCls = NSClassFromString(@"AWECommentPanelListSwiftImpl.CommentBaseFooterView")
            ?: NSClassFromString(@"AWECommentPanelListSwiftImpl.CommentFooterView");
        if (footerCls) {
            %init(DKCommentFooterDarkInkHook, DKCommentFooterHookTarget = footerCls);
        }

        Class yyLabelCls = NSClassFromString(@"YYLabel");
        if (yyLabelCls && [yyLabelCls instancesRespondToSelector:@selector(setTextLayout:)]
            && [yyLabelCls instancesRespondToSelector:@selector(setAttributedText:)]) {
            %init(DKCommentDarkInkYYHook, DKCommentYYLabel=yyLabelCls);
        }

        Class segCls = NSClassFromString(@"IESSegmentedControl");
        if (segCls && [segCls instancesRespondToSelector:@selector(updateSelectedItemWithIndex:animated:)]) {
            %init(DKCommentDarkInkSegHook, DKCommentSegmentedControl=segCls);
        }

        Class searchPanel = NSClassFromString(@"AWECommentSearchViewController");
        if (searchPanel) {
            %init(DKCommentSearchLayoutHook);
        }
        if ([searchPanel instancesRespondToSelector:@selector(obtainPanelColor)]) {
            %init(DKCommentSearchPanelHook);
        }

        // 类或方法任一不在就不装：内部 generator 对不存在的方法会「新增」而不是「钩住」，
        // 那样 %orig 会调进空实现。
        Class abTest = NSClassFromString(@"AWECommentABTestSettings");
        if ([abTest respondsToSelector:@selector(enableCommentRenderingOptimize:)]) {
            %init(DKCommentRenderOptimizeHook);
        }

        Class inputContainerCls = NSClassFromString(@"AWECommentInputViewSwiftImpl.CommentInputContainerView")
            ?: NSClassFromString(@"AWECommentInputContainerView");
        if (inputContainerCls && [inputContainerCls isSubclassOfClass:UIView.class]) {
            %init(DKCommentInputGeometryHook, DKCommentInputContainerHookTarget = inputContainerCls);
        }

        void (^syncOnKeyboardFrame)(NSNotification *) = ^(__unused NSNotification *note) {
            if (!NSThread.isMainThread || !gLastPanelSlot || !gLastPanelSlot.window) return;
            if (@available(iOS 26.0, *)) {
                DKSyncPanelGlassHeight();
                DKApplyEmoticonBars();
            }
        };
        [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillChangeFrameNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:syncOnKeyboardFrame];
        [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardDidChangeFrameNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:syncOnKeyboardFrame];
        [NSNotificationCenter.defaultCenter addObserverForName:DKPluginAppearanceDidChangeNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
            if (@available(iOS 26.0, *)) {
                if (gLastController.isViewLoaded) {
                    DKInsSyncNativeSystemTheme(gLastController.view, !DKAppearanceFollowsDouyin());
                }
                DKApplyGlassStyle(DKPluginInterfaceStyle(gLastPanelSlot), YES);
                DKCommentGlassRefreshActiveController();
                [DKCommentActiveDetailEditContainer() setNeedsLayout];
            }
        }];
    }
}
