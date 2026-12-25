#import "DKDockLabels.h"
//
//  DKInstagramDockView.m
//  DYKiller / Dye
//
//  Instagram Reels iOS 26/27 真实液态玻璃五栏导航栏（原生 _UILiquidLensView 点击透镜 + 统一双轴 120Hz 物理引擎）：
//   - iOS 26+ 内置原生 UITabBar + _UITabBarPlatterView(UIGlassEffectStyleClear) + _UILiquidLensView，
//     点击与横划切栏 100% 复刻 SiriAI / TikTok 同款 iOS 液态玻璃放大透镜交互动画（绝非生硬位移动画）；
//   - 统一双轴物理引擎（微拉/微压/快推/斜拉/边角倾斜）与 SiriAI / TikTok 宏展开收缩采用 C1 平滑交接，
//     彻底根除 0%→25%→50% 顶边反向跳动与突然变大感，缩放全程单调丝滑、图标 1:1 反向等比不压扁；
//   - iOS < 26 兜底视图同步升级液态水滴伸缩回弹胶囊，全系统一致流畅。
//

#import "DKRefreshRateCoordinator.h"
#import "DKInstagramDockView.h"
#import "DKDockMaterialGeometry.h"
#import "DKInstagramIconView.h"
#import "DKInstagramLikeAnimation.h"
#import "DKSiriaiDockMotion.h"
#import "DKTikTokDockLiquid.h"
#import "DKTikTokSpring.h"
#import "DKDiagnosticRecorder.h"
#import "DKHDRControls.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const kDKInsTikTokBarAnimKey = @"DYe.tt.bar";
static NSString *const kDKInsTikTokBtnAnimKey = @"DYe.tt.btn";
static NSString *const kDKInsTikTokCapOpAnimKey = @"DYe.tt.capOp";
static NSString *const kDKInsTikTokCapTfAnimKey = @"DYe.tt.capTf";
static NSString *const kDKInsTikTokBadgeTfAnimKey = @"DYe.tt.badgeTf";
static NSString *const kDKInsTikTokBadgeOpAnimKey = @"DYe.tt.badgeOp";

static CASpringAnimation *DKInsMakeTikTokSpring(NSString *keyPath, id fromValue, id toValue,
                                                double omega0, double zeta,
                                                double initialVelocity, double duration,
                                                double delaySec,
                                                UIScreen *screen) {
    CASpringAnimation *anim = [CASpringAnimation animationWithKeyPath:keyPath];
    anim.mass = 1.0;
    anim.stiffness = (CGFloat)(omega0 * omega0);
    anim.damping = (CGFloat)(2.0 * zeta * omega0);
    anim.initialVelocity = (CGFloat)DKTikTokClamp(initialVelocity, -14.0, 14.0);
    anim.fromValue = fromValue;
    anim.toValue = toValue;
    anim.duration = MAX(duration, anim.settlingDuration);
    if (delaySec > 0.0005) {
        anim.beginTime = CACurrentMediaTime() + delaySec;
    }
    anim.fillMode = kCAFillModeBackwards;
    anim.removedOnCompletion = YES;
    DKRefreshRateConfigureAnimation(anim, screen);
    return anim;
}

static const CGFloat kDKInsDockHeight = 56.0;
static const CGFloat kDKInsDockHorizontalInset = 18.0;
static const CGFloat kDKInsDockMaxWidth = 404.0;
static const CGFloat kDKInsDockPillInset = 4.0;
static const CGFloat kDKInsDockIconSide = 26.0;

static NSString *const kDKInsPlatterClassName = @"UIKit._UITabBarPlatterView";
static NSString *const kDKInsItemPlatterClassName = @"UIKit._UITabBarItemPlatterView";
static NSString *const kDKInsTabButtonClassName = @"_UITabButton";
static NSString *const kDKInsSelectionViewClassName = @"_UITabSelectionView";

typedef struct {
    __weak CALayer *layer;
    CATransform3D base;
    CATransform3D applied;
} DKInsDockLayerPose;

static void DKInsDockSetMaterialTransform(DKInsDockLayerPose *slot, CALayer *layer, CATransform3D delta) {
    CALayer *old = slot->layer;
    BOOL rest = CATransform3DIsIdentity(delta);
    if (old && (old != layer || rest)) {
        if (CATransform3DEqualToTransform(old.sublayerTransform, slot->applied)) {
            old.sublayerTransform = slot->base;
        }
        slot->layer = nil;
    }
    if (rest || !layer) return;
    CATransform3D current = layer.sublayerTransform;
    if (slot->layer != layer || !CATransform3DEqualToTransform(current, slot->applied)) {
        slot->base = current;
    }
    slot->layer = layer;
    CATransform3D composed = CATransform3DConcat(slot->base, delta);
    if (!CATransform3DEqualToTransform(current, composed)) {
        layer.sublayerTransform = composed;
    }
    slot->applied = layer.sublayerTransform;
}

static UIView *DKInsDockFindSubviewOfClass(UIView *root, Class cls, NSUInteger depth) {
    if (!root || !cls || depth > 5) return nil;
    for (UIView *sub in root.subviews) {
        if ([sub isKindOfClass:cls]) return sub;
        UIView *found = DKInsDockFindSubviewOfClass(sub, cls, depth + 1);
        if (found) return found;
    }
    return nil;
}

static BOOL DKInsIsCollapseShape(UIView *platter) {
    if (!platter) return NO;
    CGSize sz = platter.bounds.size;
    return sz.width > 1.0 && sz.height > 1.0 && fabs(sz.width - sz.height) < 1.0;
}

static UIView *DKInsFindMainPlatter(UIView *root) {
    Class platterCls = NSClassFromString(kDKInsPlatterClassName) ?: NSClassFromString(kDKInsItemPlatterClassName);
    UIView *first = platterCls ? DKInsDockFindSubviewOfClass(root, platterCls, 0) : nil;
    if (!first) {
        Class altCls = NSClassFromString(kDKInsItemPlatterClassName);
        if (altCls && altCls != platterCls) {
            platterCls = altCls;
            first = DKInsDockFindSubviewOfClass(root, altCls, 0);
        }
    }
    if (!first || !platterCls) return nil;
    for (UIView *sibling in first.superview.subviews) {
        if ([sibling isKindOfClass:platterCls] && !DKInsIsCollapseShape(sibling)) {
            return sibling;
        }
    }
    return first;
}

static UIView *DKInsFindCollapsePlatter(UIView *mainPlatter) {
    if (!mainPlatter || !mainPlatter.superview) return nil;
    Class platterCls = NSClassFromString(kDKInsPlatterClassName) ?: NSClassFromString(kDKInsItemPlatterClassName);
    if (!platterCls) return nil;
    for (UIView *sibling in mainPlatter.superview.subviews) {
        if (sibling != mainPlatter && [sibling isKindOfClass:platterCls] && DKInsIsCollapseShape(sibling)) {
            return sibling;
        }
    }
    return nil;
}

static UIView *DKInsDockFindSelectionView(UIView *root, NSUInteger depth) {
    if (!root || depth > 6) return nil;
    NSString *clsName = NSStringFromClass(root.class);
    if ([clsName containsString:kDKInsSelectionViewClassName]
        || [clsName containsString:@"_UILiquidLensView"]) return root;
    for (UIView *sub in root.subviews) {
        UIView *found = DKInsDockFindSelectionView(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

static void DKInsDockCollectHighlightViews(UIView *root, NSMutableArray<UIView *> *out, NSUInteger depth) {
    if (!root || depth > 6) return;
    NSString *clsName = NSStringFromClass(root.class);
    if ([clsName containsString:kDKInsSelectionViewClassName]
        || [clsName containsString:@"_UILiquidLensView"]
        || [clsName containsString:@"SelectedContentView"]
        || [clsName containsString:@"DestOutView"]) {
        [out addObject:root];
        return;
    }
    for (UIView *sub in root.subviews) {
        DKInsDockCollectHighlightViews(sub, out, depth + 1);
    }
}

static void DKInsDockCollectTabButtons(UIView *root, Class buttonCls, NSMutableArray<UIView *> *out) {
    if (!root || !buttonCls) return;
    for (UIView *sub in root.subviews) {
        if (sub.class == buttonCls) {
            [out addObject:sub];
        } else {
            DKInsDockCollectTabButtons(sub, buttonCls, out);
        }
    }
}

static char kDKInsPlatterAppliedSigKey;

static BOOL DKInsApplyClearGlassToPlatter(UIView *platter,
                                          BOOL clearPlatter,
                                          UIUserInterfaceStyle platterStyle,
                                          NSInteger sig,
                                          BOOL interactive,
                                          BOOL *outSupported) {
    if (!platter) return NO;
    if (@available(iOS 26.0, *)) {
        id current = nil;
        @try {
            current = [platter valueForKey:@"glassEffect"];
        } @catch (__unused NSException *e) {
            if (outSupported) *outSupported = NO;
            return NO;
        }
        if (outSupported) *outSupported = YES;

        NSNumber *appliedSig = objc_getAssociatedObject(platter, &kDKInsPlatterAppliedSigKey);
        if (appliedSig != nil && appliedSig.integerValue == sig
            && current != nil
            && platter.overrideUserInterfaceStyle == platterStyle) {
            return YES;
        }

        UIGlassEffect *glass = [UIGlassEffect effectWithStyle:UIGlassEffectStyleClear];
        if (clearPlatter) {
            glass.tintColor = nil;
        } else {
            glass.tintColor = [UIColor colorWithRed:10.0 / 255.0 green:10.0 / 255.0 blue:14.0 / 255.0 alpha:0.24];
        }
        glass.interactive = interactive
            ? ([current isKindOfClass:UIGlassEffect.class] ? ((UIGlassEffect *)current).interactive : YES)
            : NO;
        @try {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            if (platter.overrideUserInterfaceStyle != platterStyle) {
                platter.overrideUserInterfaceStyle = platterStyle;
            }
            [UIView performWithoutAnimation:^{
                [platter setValue:glass forKey:@"glassEffect"];
            }];
            objc_setAssociatedObject(platter, &kDKInsPlatterAppliedSigKey, @(sig), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [platter setNeedsLayout];
            [CATransaction commit];
            return YES;
        } @catch (__unused NSException *e) {
            [CATransaction commit];
            if (outSupported) *outSupported = NO;
            return NO;
        }
    }
    return NO;
}

@interface DKInsManagedTabBar : UITabBar
@property (nonatomic, copy) void (^onDidLayout)(void);
@end

@implementation DKInsManagedTabBar

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.onDidLayout) self.onDidLayout();
}

@end

// 独立单宿主转场容器（严格满足 replica.subviews.count == 1 几何契约）：
// 严禁在离屏/转场快照中新建第二只 UITabBar（iOS 26/27 离屏 UITabBar 无法激活 Clear 玻璃而退回 Regular 磨砂亮灰，
// 悬浮 VisualProvider 安全区压缩 platter 高度会触发 2.55x 纵向拉伸形变，且 _UILiquidLensView 的 DestOutView 会停在 {0,0} 裁掉首页上半截）。
// 改用非零尺寸直接挂载 Clear 玻璃的 UIVisualEffectView 外胶囊 + 独立原生 _UITabSelectionView(CABackdropLayer) 选中压暗透镜 +
// 1:1 实时等比转换的图标与角标，并在入窗/布局/外观变化时同步刷新 CABackdropLayer 色彩矩阵，实现转场全程零形变、零变色。
@interface DKInsTransitionReplicaHostView : UIView
@property (nonatomic, strong) UIVisualEffectView *capsuleEffectView;
@property (nonatomic, strong) UIVisualEffect *desiredEffect;
@property (nonatomic, strong) UIView *selectionBackdropView;
@property (nonatomic, assign) UIUserInterfaceStyle targetStyle;
- (void)syncBackdropNow;
@end

@implementation DKInsTransitionReplicaHostView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    (void)point;
    (void)event;
    return nil;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self syncBackdropNow];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self syncBackdropNow];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self syncBackdropNow];
}

- (void)syncBackdropNow {
    [UIView performWithoutAnimation:^{
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (self->_capsuleEffectView) {
            if (self->_capsuleEffectView.overrideUserInterfaceStyle != self->_targetStyle) {
                self->_capsuleEffectView.overrideUserInterfaceStyle = self->_targetStyle;
            }
            if (self->_desiredEffect && !self->_capsuleEffectView.effect
                && CGRectGetWidth(self->_capsuleEffectView.bounds) >= 4.0
                && CGRectGetHeight(self->_capsuleEffectView.bounds) >= 4.0) {
                self->_capsuleEffectView.effect = self->_desiredEffect;
            }
        }
        if (self->_selectionBackdropView) {
            if (self->_selectionBackdropView.overrideUserInterfaceStyle != self->_targetStyle) {
                self->_selectionBackdropView.overrideUserInterfaceStyle = self->_targetStyle;
            }
            CGFloat ph = CGRectGetHeight(self->_selectionBackdropView.bounds);
            if (ph >= 2.0) {
                self->_selectionBackdropView.layer.cornerRadius = ph * 0.5;
            }
            SEL updateBgSel = NSSelectorFromString(@"updateBackground");
            if ([self->_selectionBackdropView respondsToSelector:updateBgSel]) {
                ((void (*)(id, SEL))objc_msgSend)(self->_selectionBackdropView, updateBgSel);
            }
        }
        [CATransaction commit];
    }];
}

@end

@interface DKInstagramDockView () <UITabBarDelegate, UITabBarControllerDelegate>
@end

// Native feed and INS share DKTikTokDockShapeLiquid / DKSiriaiLiquidShape.
// Move only the visual contents; the buttons keep their original hit areas.
typedef struct {
    CGFloat iconY, captionY, scale, alpha;
} DKInsCaptionPose;
static char kInsCaption;

static BOOL gInsCachedReduceMotion = NO;
static BOOL gInsReduceMotionInitialized = NO;
static inline BOOL DKInsReduceMotionEnabled(void) {
    if (!gInsReduceMotionInitialized) {
        gInsReduceMotionInitialized = YES;
        gInsCachedReduceMotion = UIAccessibilityIsReduceMotionEnabled();
        [NSNotificationCenter.defaultCenter addObserverForName:UIAccessibilityReduceMotionStatusDidChangeNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
            gInsCachedReduceMotion = UIAccessibilityIsReduceMotionEnabled();
        }];
    }
    return gInsCachedReduceMotion;
}

// Pure CALayer hot-path update: avoids UIView transform/alpha setters inside iOS 26/27
// _UITabButton / _UILiquidLensView subtrees that trigger layout invalidation at 120Hz.
static void DKInsApplyButtonPose(UIView *button, UILabel *cachedCaption, CATransform3D t, CGFloat alpha,
                                 DKInsCaptionPose pose, BOOL showLabels) {
    CALayer *btnLayer = button.layer;
    float targetBtnOpacity = (float)alpha;
    if (targetBtnOpacity <= 0.001f && btnLayer.opacity <= 0.001f) return;
    UILabel *caption = showLabels ? cachedCaption : nil;
    if (caption) {
        CGFloat y = pose.captionY - pose.iconY;
        CGFloat halfText = CGRectGetHeight(caption.bounds) * pose.scale * .5;
        CGFloat top = pose.iconY - 11., bottom = pose.iconY + 11.;
        if (pose.alpha > .01) {
            top = MIN(top, pose.captionY - halfText);
            bottom = MAX(bottom, pose.captionY + halfText);
        }
        t.m42 = pose.iconY * t.m22 + DKDockClipContentLag(button.bounds.size.height,
                                                       top * t.m22, bottom * t.m22, t.m42);
        CALayer *capLayer = caption.layer;
        float capOp = (float)pose.alpha;
        // 收起后仅让图层透明，避免边界反复跨过阈值时切换 hidden、重新布局原生按钮。
        if (capOp <= 0.002f) capOp = 0.0f;
        if (capLayer.opacity != capOp) capLayer.opacity = capOp;
        if (capOp > 0.0f) {
            CATransform3D ct = CATransform3DIdentity;
            ct.m11 = pose.scale;
            ct.m22 = pose.scale;
            ct.m42 = y;
            CATransform3D curC = capLayer.transform;
            if (fabs(curC.m11 - ct.m11) > 1e-4 || fabs(curC.m22 - ct.m22) > 1e-4 ||
                fabs(curC.m42 - ct.m42) > 0.01) {
                capLayer.transform = ct;
            }
        }
    }
    CATransform3D cur = btnLayer.sublayerTransform;
    if (fabs(cur.m11 - t.m11) > 1e-4 || fabs(cur.m22 - t.m22) > 1e-4 ||
        fabs(cur.m41 - t.m41) > .01 || fabs(cur.m42 - t.m42) > .01 ||
        (CATransform3DIsIdentity(t) && !CATransform3DIsIdentity(cur))) btnLayer.sublayerTransform = t;
    if (fabsf(btnLayer.opacity - targetBtnOpacity) > 0.002f) btnLayer.opacity = targetBtnOpacity;
}

@implementation DKInstagramDockView {
    // iOS 26+ 原生 UITabBar 载体（提供 100% 系统级 _UILiquidLensView 液态玻璃点击放大透镜与跨栏滑选；
    // Apple 原生交互模式下由 _nativeTabHost(UITabBarController, OnScrollDown) 托管以驱动原生滚动收缩圆键）
    UITabBarController *_nativeTabHost;
    UITabBar *_nativeTabBar;
    NSArray<UITabBarItem *> *_nativeItems;
    __weak UIView *_nativePlatter;
    __weak UIView *_nativeCollapsePlatter;
    CGRect _nativeCollapseFrame;
    BOOL _appleNativeMinimize;
    BOOL _appleNativeMinimized;
    __weak UIView *_nativeSelectionView;
    __weak CALayer *_nativeLensCarrier;
    NSArray<UIView *> *_nativeTabButtons;
    __weak UILabel *_nativeButtonCaptions[16];
    __weak UILabel *_fallbackButtonCaptions[8];
    CGFloat _nativeButtonSlots[16];
    NSUInteger _nativeButtonSlotCount;
    NSArray<UIView *> *_nativeHighlightViews;
    CGRect _nativePlatterInBar;
    CGRect _cachedNativeSelRectInPlatter;
    DKInsBottomTab _cachedNativeSelRectTab;
    CGRect _lastLaidOutBounds;
    CGFloat _lastSafeBottom;
    CGFloat _nativeBaseScaleX;
    CGFloat _nativeBaseScaleY;
    CGPoint _nativeHostAtRest;
    BOOL _nativeTabBarReady;
    BOOL _syncingNativeLayout;
    BOOL _atRestApplied;
    BOOL _platterGlassProbed;
    BOOL _platterGlassSupported;
    NSInteger _appliedPlatterStyleSig;
    DKInsDockLayerPose _nativeShellPose;
    DKInsDockLayerPose _nativeLensPose;
    NSUInteger _searchRestoreTicket;
    UIImpactFeedbackGenerator *_tapFeedback;

    // iOS < 26 兜底或原生底板尚未建立时的液态胶囊载体
    UIView *_capsuleContainer;
    UIVisualEffectView *_glassView;
    UIView *_fallbackTintOverlay;
    CAGradientLayer *_topSheenLayer;
    UIView *_selectionPill;
    NSArray<UIButton *> *_buttons;

    UILabel *_directBadgeLabel;
    CALayer *_siriaiLineLayer;

    DKInsBottomTab _selectedTab;
    BOOL _showLabels, _selectedRed;
    NSInteger _labelLanguage;
    UIContentSizeCategory _labelCategory;
    NSUInteger _visibleTabMask;
    NSArray<NSNumber *> *_visibleTabs;
    NSString *_badgeValue;
    DKDockFrame _dockFrame;
    CGRect _macroCapsuleFrame;
    CGRect _layoutCapsuleFrame;
    BOOL _siriaiMode;
    BOOL _hideSiriaiLine;
    double _siriaiMaterialProgress;
    BOOL _usesLiquidGlass;
    BOOL _materialInitialized;
    double _motionAnchorProgress;
    BOOL _hasExplicitMotionAnchor;
    BOOL _tikTokSpringOwned;
    BOOL _tikTokCompactState;
    UIViewPropertyAnimator *_tikTokBarAnimator;
    NSUInteger _tikTokAnimGen;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        self.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
        self.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
        self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        _selectedTab = DKInsBottomTabReels;
        _visibleTabMask = 0x1FU;
        _visibleTabs = @[ @0, @1, @2, @3, @4 ];
        _dockScaleFactor = 1.0;
        _dockLengthFactor = 1.0;
        _dockHeightFactor = 1.0;
        _nativeBaseScaleX = 1.0;
        _nativeBaseScaleY = 1.0;
        _lastSafeBottom = -1.0;
        _appliedPlatterStyleSig = -1;
        _tapFeedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        _dockFrame.stretchX = 1.0;
        _dockFrame.originX = 0.5;
        _dockFrame.originY = 0.5;
        _dockFrame.highlightX = 0.5;
        _dockFrame.settled = 1;

        if (@available(iOS 26.0, *)) {
            _usesLiquidGlass = (NSClassFromString(@"UIGlassEffect") != nil);
        } else {
            _usesLiquidGlass = NO;
        }

        // 1. iOS 26+ 原生 UITabBar（真实 _UILiquidLensView 点击透镜交互，与 SiriAI / TikTok 100% 同源）
        if (_usesLiquidGlass) {
            NSArray<NSString *> *titles = @[ @"首页", @"Reels", @"消息", @"搜索", @"我" ];
            NSMutableArray<UITabBarItem *> *items = [NSMutableArray arrayWithCapacity:5];
            for (NSInteger i = 0; i < 5; i++) {
                UITabBarItem *item = [[UITabBarItem alloc] initWithTitle:nil image:nil tag:i];
                item.accessibilityLabel = titles[i];
                item.imageInsets = UIEdgeInsetsZero;
                [items addObject:item];
            }
            _nativeItems = [items copy];
            [self buildStandaloneNativeTabBar];
        }

        // 2. 兜底液态胶囊（iOS < 26 或原生 _UITabBarPlatterView 尚未就绪的首帧使用）
        _capsuleContainer = [[UIView alloc] init];
        _capsuleContainer.backgroundColor = UIColor.clearColor;
        _capsuleContainer.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
        _capsuleContainer.layer.masksToBounds = !_usesLiquidGlass;
        [self addSubview:_capsuleContainer];

        _glassView = [[UIVisualEffectView alloc] initWithEffect:nil];
        _glassView.userInteractionEnabled = NO;
        if (@available(iOS 26.0, *)) {
            if (_usesLiquidGlass) {
                _glassView.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
            }
        }
        [_capsuleContainer addSubview:_glassView];

        _fallbackTintOverlay = [[UIView alloc] init];
        _fallbackTintOverlay.userInteractionEnabled = NO;
        _fallbackTintOverlay.hidden = _usesLiquidGlass;
        [_capsuleContainer addSubview:_fallbackTintOverlay];

        _topSheenLayer = [CAGradientLayer layer];
        _topSheenLayer.startPoint = CGPointMake(0.5, 0.0);
        _topSheenLayer.endPoint = CGPointMake(0.5, 1.0);
        _topSheenLayer.hidden = _usesLiquidGlass;
        [_capsuleContainer.layer addSublayer:_topSheenLayer];

        _selectionPill = [[UIView alloc] init];
        _selectionPill.layer.borderWidth = 0.5;
        _selectionPill.userInteractionEnabled = NO;
        [_capsuleContainer addSubview:_selectionPill];

        NSArray<NSString *> *a11yTitles = @[ @"首页", @"Reels", @"消息", @"搜索", @"我" ];
        NSMutableArray<UIButton *> *btns = [NSMutableArray arrayWithCapacity:5];
        for (NSInteger i = 0; i < 5; i++) {
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
            btn.tag = i;
            btn.backgroundColor = UIColor.clearColor;
            btn.accessibilityLabel = a11yTitles[i];
            btn.adjustsImageWhenHighlighted = NO;
            btn.imageView.contentMode = UIViewContentModeScaleAspectFit;
            [btn addTarget:self action:@selector(handleTabTap:) forControlEvents:UIControlEventTouchUpInside];
            [btn addTarget:self action:@selector(handleTabDown:)
          forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
            [btn addTarget:self action:@selector(handleTabUp:)
          forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
            [_capsuleContainer addSubview:btn];
            [btns addObject:btn];
        }
        _buttons = [btns copy];

        // 3. Direct（消息）真实未读角标（挂在当前激活底栏载体上，随整体缩放与物理位移 1:1 同步）
        _directBadgeLabel = [[UILabel alloc] init];
        _directBadgeLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.5 weight:UIFontWeightBold];
        _directBadgeLabel.textColor = UIColor.whiteColor;
        _directBadgeLabel.backgroundColor = [UIColor colorWithRed:1.0 green:(48.0 / 255.0) blue:(64.0 / 255.0) alpha:1.0];
        _directBadgeLabel.textAlignment = NSTextAlignmentCenter;
        _directBadgeLabel.layer.masksToBounds = YES;
        _directBadgeLabel.hidden = YES;
        _directBadgeLabel.userInteractionEnabled = NO;
        [(_nativeTabBar ?: _capsuleContainer) addSubview:_directBadgeLabel];

        // 4. SiriAI 最小化通透短线指示条（仅在 SiriAI 收缩态显现）
        _siriaiLineLayer = [CALayer layer];
        _siriaiLineLayer.cornerCurve = kCACornerCurveCircular;
        _siriaiLineLayer.opacity = 0.0f;
        [self.layer addSublayer:_siriaiLineLayer];

        [self applyGlassMaterialAnimated:NO];
        [self refreshButtonImages];
    }
    return self;
}

- (UIView *)nativeCarrierView {
    return _nativeTabHost ? _nativeTabHost.view : _nativeTabBar;
}

- (void)syncNativeTabHostViewControllers {
    if (!_nativeTabHost) return;
    NSMutableArray<UIViewController *> *vcs = [NSMutableArray arrayWithCapacity:_visibleTabs.count];
    NSUInteger selIdx = 0;
    for (NSUInteger i = 0; i < _visibleTabs.count; i++) {
        NSUInteger tabIdx = (NSUInteger)_visibleTabs[i].integerValue;
        if (tabIdx >= _nativeItems.count) continue;
        UIViewController *vc = [UIViewController new];
        vc.view.backgroundColor = UIColor.clearColor;
        vc.view.userInteractionEnabled = NO;
        vc.tabBarItem = _nativeItems[tabIdx];
        [vcs addObject:vc];
        if ((DKInsBottomTab)tabIdx == _selectedTab) selIdx = vcs.count - 1;
    }
    _nativeTabHost.viewControllers = vcs;
    if (vcs.count > 0 && _nativeTabHost.selectedIndex != selIdx) {
        _nativeTabHost.selectedIndex = selIdx;
    }
}

- (void)buildStandaloneNativeTabBar {
    DKInsManagedTabBar *managed = [[DKInsManagedTabBar alloc] initWithFrame:CGRectZero];
    managed.delegate = self;
    managed.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
    managed.backgroundColor = UIColor.clearColor;
    managed.clipsToBounds = NO;
    managed.translucent = YES;
    managed.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
    managed.itemPositioning = UITabBarItemPositioningFill;
    managed.tintColor = UIColor.whiteColor;
    managed.unselectedItemTintColor = [UIColor colorWithWhite:1.0 alpha:0.96];

    NSMutableArray<UITabBarItem *> *visItems = [NSMutableArray arrayWithCapacity:_visibleTabs.count];
    for (NSNumber *num in _visibleTabs) {
        NSUInteger idx = (NSUInteger)num.integerValue;
        if (idx < _nativeItems.count) [visItems addObject:_nativeItems[idx]];
    }
    managed.items = visItems;
    if ([self visibleSlotIndexForTab:_selectedTab] != NSNotFound
        && (NSUInteger)_selectedTab < _nativeItems.count) {
        managed.selectedItem = _nativeItems[_selectedTab];
    }

    __weak typeof(self) weakSelf = self;
    managed.onDidLayout = ^{
        DKInstagramDockView *strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_syncingNativeLayout) return;
        BOOL needsDiscovery = (!strongSelf->_nativeTabBarReady
                               || !strongSelf->_nativePlatter
                               || strongSelf->_nativePlatter.superview == nil
                               || !strongSelf->_nativeTabButtons.firstObject.superview
                               || !strongSelf->_nativeTabButtons.lastObject.superview);
        if (needsDiscovery) {
            BOOL wasReady = strongSelf->_nativeTabBarReady;
            [strongSelf syncNativePlatterAndButtons];
            if (strongSelf->_nativeTabBarReady && !wasReady) {
                strongSelf->_atRestApplied = NO;
                strongSelf->_lastLaidOutBounds = CGRectZero;
                [strongSelf setNeedsLayout];
            } else if (strongSelf->_tikTokSpringOwned) {
                [strongSelf applyTikTokContinuousPoseProgress:strongSelf->_dockFrame.progress
                                                     velocity:0.0
                                                       deform:0.0
                                                         flex:0.0];
            } else {
                strongSelf->_atRestApplied = NO;
                [strongSelf applyCurrentDockPose];
            }
        } else if (strongSelf->_tikTokSpringOwned) {
            BOOL running = (strongSelf->_tikTokBarAnimator != nil
                            && strongSelf->_tikTokBarAnimator.state == UIViewAnimatingStateActive)
                || ([strongSelf->_nativeTabBar.layer animationForKey:kDKInsTikTokBarAnimKey] != nil);
            if (!running || !strongSelf->_platterGlassProbed) {
                [strongSelf applyNativePlatterGlassIfNeeded];
            }
        } else if (strongSelf->_dockFrame.settled || !strongSelf->_platterGlassProbed) {
            [strongSelf applyNativePlatterGlassIfNeeded];
        }
    };
    _nativeTabBar = managed;
    if (_capsuleContainer && _capsuleContainer.superview == self) {
        [self insertSubview:managed belowSubview:_capsuleContainer];
    } else {
        [self addSubview:managed];
    }
}

- (void)rebuildNativeTabBarCarrier {
    if (_nativeTabHost) {
        _nativeTabHost.delegate = nil;
        [_nativeTabHost.view removeFromSuperview];
        _nativeTabHost = nil;
        _nativeTabBar = nil;
    } else if (_nativeTabBar) {
        _nativeTabBar.delegate = nil;
        [_nativeTabBar removeFromSuperview];
        _nativeTabBar = nil;
    }
    _nativePlatter = nil;
    _nativeCollapsePlatter = nil;
    _nativeCollapseFrame = CGRectZero;
    _appleNativeMinimized = NO;
    _nativeSelectionView = nil;
    _nativeLensCarrier = nil;
    _nativeTabButtons = nil;
    _nativeButtonSlotCount = 0;
    _nativeHighlightViews = nil;
    _nativeTabBarReady = NO;
    _platterGlassProbed = NO;
    _appliedPlatterStyleSig = -1;
    _lastLaidOutBounds = CGRectZero;
    _atRestApplied = NO;
    if (_directBadgeLabel) _directBadgeLabel.alpha = 1.0;

    if (!_usesLiquidGlass) return;
    if (_appleNativeMinimize) {
        if (@available(iOS 26.0, *)) {
            _nativeTabHost = [[UITabBarController alloc] init];
            _nativeTabHost.delegate = self;
            if ([_nativeTabHost respondsToSelector:@selector(setTabBarMinimizeBehavior:)]) {
                _nativeTabHost.tabBarMinimizeBehavior = UITabBarMinimizeBehaviorOnScrollDown;
            }
            _nativeTabHost.view.backgroundColor = UIColor.clearColor;
            _nativeTabHost.view.clipsToBounds = NO;
            _nativeTabHost.view.frame = self.bounds;
            _nativeTabBar = _nativeTabHost.tabBar;
            _nativeTabBar.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
            _nativeTabBar.backgroundColor = UIColor.clearColor;
            _nativeTabBar.clipsToBounds = NO;
            _nativeTabBar.translucent = YES;
            _nativeTabBar.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
            _nativeTabBar.tintColor = UIColor.whiteColor;
            _nativeTabBar.unselectedItemTintColor = [UIColor colorWithWhite:1.0 alpha:0.96];
            [self syncNativeTabHostViewControllers];
            if (_capsuleContainer && _capsuleContainer.superview == self) {
                [self insertSubview:_nativeTabHost.view belowSubview:_capsuleContainer];
            } else {
                [self addSubview:_nativeTabHost.view];
            }
            return;
        }
    }
    [self buildStandaloneNativeTabBar];
}

- (BOOL)appleNativeMinimize {
    return _appleNativeMinimize;
}

- (BOOL)appleNativeMinimized {
    return _appleNativeMinimized;
}

- (void)setAppleNativeMinimize:(BOOL)appleNativeMinimize {
    BOOL want = appleNativeMinimize && _usesLiquidGlass;
    if (_appleNativeMinimize == want) return;
    _appleNativeMinimize = want;
    if (_tikTokSpringOwned) [self clearTikTokSpringAnimations];
    [self rebuildNativeTabBarCarrier];
    [self applyGlassMaterialAnimated:NO];
    [self refreshButtonImages];
    [self setNeedsLayout];
    [self layoutIfNeeded];
}

- (void)setAppleNativeMinimized:(BOOL)minimized {
    if (!_appleNativeMinimize || !_nativeTabHost || !_nativeTabBar) return;
    if (!_nativeCollapsePlatter) [self syncNativePlatterAndButtons];
    if (minimized == _appleNativeMinimized || !_nativeCollapsePlatter) return;
    static Ivar providerIvar;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ providerIvar = class_getInstanceVariable(UITabBar.class, "_visualProvider"); });
    id provider = providerIvar ? object_getIvar(_nativeTabBar, providerIvar) : nil;
    SEL selector = NSSelectorFromString(@"setMinimized:");
    if (![provider respondsToSelector:selector]) return;
    _appleNativeMinimized = minimized;
    ((void (*)(id, SEL, BOOL))objc_msgSend)(provider, selector, minimized);
    [UIView animateWithDuration:0.22 delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self->_directBadgeLabel.alpha = minimized ? 0.0 : 1.0;
    } completion:nil];
}

- (UIView *)appleNativeCollapsePlatter {
    return _appleNativeMinimize ? _nativeCollapsePlatter : nil;
}

- (CGRect)appleNativeCollapseFrame {
    return _nativeCollapseFrame;
}

- (UIView *)appleNativeCollapsedHitView {
    return (_appleNativeMinimize && _appleNativeMinimized) ? _nativeCollapsePlatter : nil;
}

- (void)appleNativePlatterDidShow:(UIView *)platter {
    if (!_appleNativeMinimize || !_appleNativeMinimized || platter != _nativePlatter) return;
    _appleNativeMinimized = NO;
    [UIView animateWithDuration:0.22 delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self->_directBadgeLabel.alpha = 1.0;
    } completion:nil];
}

- (NSInteger)visibleSlotIndexForTab:(DKInsBottomTab)tab {
    for (NSUInteger i = 0; i < _visibleTabs.count; i++) {
        if ((DKInsBottomTab)_visibleTabs[i].integerValue == tab) return (NSInteger)i;
    }
    return NSNotFound;
}

- (CGFloat)baseCapsuleWidthForBarWidth:(CGFloat)barW {
    NSUInteger visCount = _visibleTabs.count;
    if (visCount == 0) return 0.0;
    CGFloat fullW = MIN(kDKInsDockMaxWidth, MAX(240.0, barW - kDKInsDockHorizontalInset * 2.0));
    if (visCount >= 5) return fullW;
    CGFloat slotW = fullW / 5.0;
    CGFloat compactW = MAX(kDKInsDockHeight + 10.0, slotW * (CGFloat)visCount + 12.0);
    return MIN(fullW, compactW);
}

- (void)setVisibleTabMask:(NSUInteger)visibleTabMask {
    NSUInteger masked = visibleTabMask & 0x1FU;
    if (_visibleTabMask == masked) return;
    _visibleTabMask = masked;
    NSMutableArray<NSNumber *> *tabs = [NSMutableArray arrayWithCapacity:5];
    for (NSInteger i = 0; i < 5; i++) {
        if (masked & (1U << i)) [tabs addObject:@(i)];
    }
    _visibleTabs = [tabs copy];

    BOOL hasAny = (_visibleTabs.count > 0);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        if (!hasAny) {
            [self nativeCarrierView].hidden = YES;
            self->_capsuleContainer.hidden = YES;
            self->_directBadgeLabel.hidden = YES;
            self->_siriaiLineLayer.opacity = 0.0f;
            self->_macroCapsuleFrame = CGRectZero;
            self->_layoutCapsuleFrame = CGRectZero;
        } else if (self->_nativeTabHost) {
            [self syncNativeTabHostViewControllers];
            self->_nativeTabHost.view.hidden = NO;
        } else if (self->_nativeTabBar) {
            NSMutableArray<UITabBarItem *> *visItems = [NSMutableArray arrayWithCapacity:self->_visibleTabs.count];
            for (NSNumber *num in self->_visibleTabs) {
                NSUInteger idx = (NSUInteger)num.integerValue;
                if (idx < self->_nativeItems.count) [visItems addObject:self->_nativeItems[idx]];
            }
            self->_nativeTabBar.items = visItems;
            if ([self visibleSlotIndexForTab:self->_selectedTab] != NSNotFound
                && (NSUInteger)self->_selectedTab < self->_nativeItems.count) {
                self->_nativeTabBar.selectedItem = self->_nativeItems[self->_selectedTab];
            } else {
                self->_nativeTabBar.selectedItem = nil;
            }
            self->_nativeTabBar.hidden = NO;
        }
        for (NSInteger i = 0; i < (NSInteger)self->_buttons.count; i++) {
            self->_buttons[i].hidden = ((masked & (1U << i)) == 0);
        }
    }];
    [CATransaction commit];

    _nativeTabBarReady = NO;
    _nativePlatter = nil;
    _nativeTabButtons = nil;
    _nativeButtonSlotCount = 0;
    _appliedPlatterStyleSig = -1;
    _lastLaidOutBounds = CGRectZero;
    _atRestApplied = NO;
    [self refreshButtonImages];
    [self setNeedsLayout];
}

#pragma mark - 原生 iOS 26+ UITabBar 液态玻璃与透镜接管

- (void)applyNativePlatterGlassIfNeeded {
    if (!_usesLiquidGlass || !_nativePlatter) return;
    if (_platterGlassProbed && !_platterGlassSupported) return;
    BOOL clearPlatter = _noBackdrop || _lightAppearance;
    NSInteger sig = clearPlatter ? 1 : 0;
    UIUserInterfaceStyle platterStyle = clearPlatter ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
    BOOL supported = _platterGlassSupported;
    BOOL applied = DKInsApplyClearGlassToPlatter(_nativePlatter, clearPlatter, platterStyle, sig, YES, &supported);
    if (_nativeCollapsePlatter) {
        DKInsApplyClearGlassToPlatter(_nativeCollapsePlatter, clearPlatter, platterStyle, sig, YES, NULL);
    }
    _platterGlassProbed = YES;
    _platterGlassSupported = supported;
    if (applied) {
        _appliedPlatterStyleSig = sig;
    }
}

- (void)syncNativePlatterAndButtons {
    if (!_nativeTabBar) return;
    UIView *carrier = [self nativeCarrierView];
    if (_visibleTabs.count == 0) {
        _nativeTabBarReady = NO;
        carrier.hidden = YES;
        _capsuleContainer.hidden = YES;
        _directBadgeLabel.hidden = YES;
        return;
    }
    UIView *platter = DKInsFindMainPlatter(_nativeTabBar);
    UIView *collapsePlatter = _nativeTabHost ? DKInsFindCollapsePlatter(platter) : nil;
    if (platter != _nativePlatter || collapsePlatter != _nativeCollapsePlatter) {
        _nativePlatter = platter;
        _nativeCollapsePlatter = collapsePlatter;
        _platterGlassProbed = NO;
        _appliedPlatterStyleSig = -1;
        _atRestApplied = NO;
    }
    if (platter && CGRectGetWidth(platter.bounds) > 10.0 && CGRectGetHeight(platter.bounds) > 10.0) {
        _nativePlatterInBar = [platter convertRect:platter.bounds toView:_nativeTabBar];
        if (_nativeTabHost && _nativeCollapsePlatter) {
            CGFloat side = CGRectGetHeight(_nativePlatterInBar);
            _nativeCollapseFrame = CGRectMake(CGRectGetMinX(_nativePlatterInBar),
                                              CGRectGetMinY(_nativePlatterInBar),
                                              side, side);
            if (!CGRectEqualToRect(_nativeCollapsePlatter.frame, _nativeCollapseFrame)) {
                _nativeCollapsePlatter.frame = _nativeCollapseFrame;
            }
        }
        UIView *selView = DKInsDockFindSelectionView(platter, 0);
        _nativeSelectionView = selView;
        _nativeLensCarrier = (selView.superview && selView.superview.subviews.count == 1)
            ? selView.superview.layer : selView.layer;
        _cachedNativeSelRectInPlatter = (selView && selView.superview && platter)
            ? [selView convertRect:selView.bounds toView:platter] : CGRectZero;
        _cachedNativeSelRectTab = _selectedTab;

        NSMutableArray<UIView *> *highlights = [NSMutableArray arrayWithCapacity:4];
        DKInsDockCollectHighlightViews(_nativeTabBar, highlights, 0);
        _nativeHighlightViews = [highlights copy];

        Class btnCls = NSClassFromString(kDKInsTabButtonClassName);
        NSMutableArray<UIView *> *collected = [NSMutableArray arrayWithCapacity:10];
        DKInsDockCollectTabButtons(platter, btnCls, collected);
        _nativeTabButtons = [collected copy];
        CGFloat platterW = MAX(1.0, CGRectGetWidth(_nativePlatterInBar));
        CGFloat platterMinX = CGRectGetMinX(_nativePlatterInBar);
        NSUInteger slotCount = MIN((NSUInteger)16, _nativeTabButtons.count);
        _nativeButtonSlotCount = slotCount;
        for (NSUInteger i = 0; i < slotCount; i++) {
            UIView *btn = _nativeTabButtons[i];
            CGPoint centerInBar = [btn.superview convertPoint:btn.center toView:_nativeTabBar];
            _nativeButtonSlots[i] = (CGFloat)DKDockLimit((centerInBar.x - platterMinX) / platterW, 0.0, 1.0);
        }
        [self syncCaptions];
        _atRestApplied = NO;
        [self applyNativePlatterGlassIfNeeded];
        _nativeTabBarReady = YES;
    } else {
        _nativeHighlightViews = nil;
        _nativeTabBarReady = NO;
        _nativeButtonSlotCount = 0;
    }

    if (_nativeTabBarReady) {
        _capsuleContainer.hidden = YES;
        if (_glassView.effect) _glassView.effect = nil;
        if (carrier.hidden) carrier.hidden = NO;
        if (_directBadgeLabel.superview != _nativeTabBar) {
            [_nativeTabBar addSubview:_directBadgeLabel];
        }
    } else {
        if (_capsuleContainer.hidden) _capsuleContainer.hidden = NO;
        if (!_glassView.effect) [self applyFallbackGlassMaterial];
        if (_directBadgeLabel.superview != _capsuleContainer) {
            [_capsuleContainer addSubview:_directBadgeLabel];
        }
    }
}

#pragma mark - 备用底栏布局

- (void)layoutFallbackCapsuleForRest:(CGRect)rest {
    if (CGRectIsEmpty(rest)) return;
    _capsuleContainer.bounds = CGRectMake(0.0, 0.0, rest.size.width, rest.size.height);
    _capsuleContainer.center = CGPointMake(CGRectGetMidX(rest), CGRectGetMidY(rest));
    _capsuleContainer.layer.cornerRadius = rest.size.height * 0.5;

    BOOL wasZeroGlass = (CGRectGetWidth(_glassView.bounds) < 4.0 || CGRectGetHeight(_glassView.bounds) < 4.0);
    _glassView.frame = _capsuleContainer.bounds;
    if (!_nativeTabBarReady && (wasZeroGlass || !_glassView.effect)
        && CGRectGetWidth(_glassView.bounds) >= 8.0 && CGRectGetHeight(_glassView.bounds) >= 8.0) {
        if (wasZeroGlass) _glassView.effect = nil;
        [self applyFallbackGlassMaterial];
    }
    if (!_usesLiquidGlass) {
        _glassView.layer.cornerRadius = rest.size.height * 0.5;
        _glassView.layer.masksToBounds = YES;
        _fallbackTintOverlay.frame = _capsuleContainer.bounds;
        _topSheenLayer.frame = CGRectMake(0.0, 0.0, rest.size.width, 16.0);
    }

    CGRect pill = [self pillFrameForTab:_selectedTab inCapsuleSize:rest.size];
    _selectionPill.hidden = CGRectIsEmpty(pill);
    if (!CGRectIsEmpty(pill)) {
        _selectionPill.transform = CGAffineTransformIdentity;
        _selectionPill.bounds = CGRectMake(0.0, 0.0, pill.size.width, pill.size.height);
        _selectionPill.center = CGPointMake(CGRectGetMidX(pill), CGRectGetMidY(pill));
        _selectionPill.layer.cornerRadius = pill.size.height * 0.5;
    }

    NSUInteger visCount = _visibleTabs.count;
    CGFloat pillInset = MIN(kDKInsDockPillInset, MIN(rest.size.width * 0.06, rest.size.height * 0.14));
    CGFloat innerW = MAX(5.0, rest.size.width - pillInset * 2.0);
    CGFloat slotW = visCount > 0 ? (innerW / (CGFloat)visCount) : innerW;
    CGFloat iconPadV = (rest.size.height < 34.0) ? MAX(1.0, rest.size.height * 0.15) : 0.0;
    CGFloat iconPadH = (slotW < 34.0) ? MAX(1.0, slotW * 0.15) : 0.0;
    for (NSInteger i = 0; i < (NSInteger)_buttons.count; i++) {
        UIButton *btn = _buttons[i];
        btn.transform = CGAffineTransformIdentity;
        NSInteger slotIdx = [self visibleSlotIndexForTab:(DKInsBottomTab)i];
        if (slotIdx == NSNotFound) {
            btn.hidden = YES;
            btn.frame = CGRectZero;
        } else {
            btn.hidden = NO;
            btn.frame = CGRectMake(pillInset + slotW * slotIdx, 0.0, slotW, rest.size.height);
            btn.imageEdgeInsets = UIEdgeInsetsMake(iconPadV, iconPadH, iconPadV, iconPadH);
        }
    }
}

static UIView *DKInsFindSelectionViewInPlatter(UIView *root, NSUInteger depth) {
    if (!root || depth > 5) return nil;
    if ([NSStringFromClass(root.class) containsString:@"_UITabSelectionView"]) return root;
    for (UIView *sub in root.subviews) {
        UIView *hit = DKInsFindSelectionViewInPlatter(sub, depth + 1);
        if (hit) return hit;
    }
    return nil;
}

static void DKInsCollectNativeTabButtons(UIView *root, Class btnCls, NSMutableArray<UIView *> *outBtns, NSUInteger depth) {
    if (!root || !btnCls || depth > 6) return;
    if ([root isKindOfClass:btnCls] && !root.hidden && root.alpha > 0.005 && !CGRectIsEmpty(root.bounds)) {
        [outBtns addObject:root];
        return;
    }
    for (UIView *sub in root.subviews) {
        DKInsCollectNativeTabButtons(sub, btnCls, outBtns, depth + 1);
    }
}

// _UITabBarItemPlatterView 同时包含 ContentView 与 SelectedContentView 两套共 10 个 _UITabButton；
// 按转换到 self 后的中心 X 升序归并去重，优先保留带有效 UIImageView 的实例，得到与 5 个栏目严格对应的唯一按钮列。
static NSArray<UIView *> *DKInsCollectUniqueLiveButtonsInPlatter(UIView *platter, UIView *selfView, NSUInteger expectedCount) {
    if (!platter || !platter.superview || !selfView || expectedCount == 0) return nil;
    Class btnCls = NSClassFromString(kDKInsTabButtonClassName);
    if (!btnCls) return nil;
    NSMutableArray<UIView *> *raw = [NSMutableArray arrayWithCapacity:expectedCount * 2];
    DKInsCollectNativeTabButtons(platter, btnCls, raw, 0);
    if (raw.count < expectedCount) return nil;
    [raw sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ax = [selfView convertPoint:a.center fromView:a.superview].x;
        CGFloat bx = [selfView convertPoint:b.center fromView:b.superview].x;
        return ax < bx ? NSOrderedAscending : (ax > bx ? NSOrderedDescending : NSOrderedSame);
    }];
    NSMutableArray<UIView *> *unique = [NSMutableArray arrayWithCapacity:expectedCount];
    CGFloat lastX = -CGFLOAT_MAX;
    for (UIView *b in raw) {
        CGFloat x = [selfView convertPoint:b.center fromView:b.superview].x;
        if (fabs(x - lastX) > 1.0) {
            [unique addObject:b];
            lastX = x;
        } else if (unique.count > 0) {
            UIView *prev = unique.lastObject;
            UIView *prevIV = DKInsDockFindSubviewOfClass(prev, UIImageView.class, 0);
            UIView *curIV = DKInsDockFindSubviewOfClass(b, UIImageView.class, 0);
            if ((!prevIV || CGRectIsEmpty(prevIV.bounds)) && curIV && !CGRectIsEmpty(curIV.bounds)) {
                unique[unique.count - 1] = b;
            }
        }
    }
    return unique.count == expectedCount ? unique : nil;
}

static CGRect DKInsResolveTabIconFrameInSelf(UIView *selfView,
                                             CGRect cap,
                                             BOOL usesLiquidGlass,
                                             BOOL nativeReady,
                                             NSArray<UIView *> *uniqueButtons,
                                             UIButton *fallbackButton,
                                             NSUInteger idx,
                                             NSUInteger count,
                                             CGFloat *outAlpha) {
    if (outAlpha) *outAlpha = 1.0;
    if (uniqueButtons && idx < uniqueButtons.count) {
        UIView *liveBtn = uniqueButtons[idx];
        if (outAlpha) *outAlpha = liveBtn.alpha;
        UIImageView *liveIV = (UIImageView *)DKInsDockFindSubviewOfClass(liveBtn, UIImageView.class, 0);
        if (liveIV && liveIV.superview && !CGRectIsEmpty(liveIV.bounds)) {
            CGRect r = [liveIV convertRect:liveIV.bounds toView:selfView];
            if (CGRectGetWidth(r) >= 4.0 && CGRectGetHeight(r) >= 4.0) {
                return r;
            }
        }
    } else if (!nativeReady && fallbackButton) {
        if (outAlpha) *outAlpha = fallbackButton.alpha;
        if (fallbackButton.imageView && fallbackButton.imageView.superview && !CGRectIsEmpty(fallbackButton.imageView.bounds)) {
            CGRect r = [fallbackButton.imageView convertRect:fallbackButton.imageView.bounds toView:selfView];
            if (CGRectGetWidth(r) >= 4.0 && CGRectGetHeight(r) >= 4.0) {
                return r;
            }
        }
    }
    CGFloat pillInset = MIN(kDKInsDockPillInset, MIN(cap.size.width * 0.06, cap.size.height * 0.14));
    CGFloat slotW = count > 0 ? (MAX(5.0, cap.size.width - pillInset * 2.0) / (CGFloat)count) : cap.size.width;
    CGFloat refPlatterH = usesLiquidGlass ? 62.0 : kDKInsDockHeight;
    CGFloat iconScale = DKDockLimit(cap.size.height / MAX(1.0, refPlatterH), 0.45, 1.80);
    CGFloat side = kDKInsDockIconSide * iconScale;
    CGFloat cx = CGRectGetMinX(cap) + pillInset + slotW * ((CGFloat)idx + 0.5);
    if (uniqueButtons && idx < uniqueButtons.count) {
        UIView *liveBtn = uniqueButtons[idx];
        cx = [selfView convertPoint:liveBtn.center fromView:liveBtn.superview].x;
    }
    CGFloat cy = CGRectGetMidY(cap);
    return CGRectMake(cx - side * 0.5, cy - side * 0.5, side, side);
}

// 构建独立透明底液态玻璃转场副本：绝不截取 window（防止把二级主页灰白底截成实心灰条），也不改动实时 _nativeTabBar 层级；
// 单宿主容器内采用非零尺寸直装的 UIVisualEffectView(UIGlassEffectStyleClear) 外胶囊 + 独立原生 _UITabSelectionView(CABackdropLayer) 选中透镜 +
// 1:1 实时等比转换图标与未读角标，严格保持 replica.subviews.count == 1 且消除一切离屏 UITabBar 磨砂发灰、纵向拉伸形变与图标裁切。
- (UIImageView *)makeLiveTransitionReplicaView {
    if (CGRectIsEmpty(self.bounds)) return nil;
    BOOL clearPlatter = _noBackdrop || _lightAppearance;
    UIUserInterfaceStyle targetStyle = clearPlatter ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;

    UIImageView *replica = [[UIImageView alloc] initWithFrame:self.bounds];
    replica.userInteractionEnabled = NO;
    replica.backgroundColor = UIColor.clearColor;
    replica.clipsToBounds = NO;
    replica.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
    replica.overrideUserInterfaceStyle = targetStyle;

    if (_siriaiMode && _dockFrame.progress > 0.86) {
        UIView *lineWrap = [[UIView alloc] initWithFrame:self.bounds];
        lineWrap.userInteractionEnabled = NO;
        lineWrap.backgroundColor = UIColor.clearColor;
        if (!_siriaiLineLayer.hidden && _siriaiLineLayer.opacity > 0.01f) {
            UIView *line = [[UIView alloc] initWithFrame:_siriaiLineLayer.frame];
            line.userInteractionEnabled = NO;
            line.layer.cornerCurve = kCACornerCurveCircular;
            line.layer.cornerRadius = _siriaiLineLayer.cornerRadius;
            line.layer.backgroundColor = _siriaiLineLayer.backgroundColor;
            line.alpha = _siriaiLineLayer.opacity;
            [lineWrap addSubview:line];
        }
        [replica addSubview:lineWrap];
        return replica;
    }

    BOOL hasLivePlatter = (_nativePlatter && _nativePlatter.superview
                           && CGRectGetWidth(_nativePlatter.bounds) > 10.0
                           && CGRectGetHeight(_nativePlatter.bounds) > 10.0);
    CGRect cap = CGRectZero;
    if (hasLivePlatter) {
        cap = [_nativePlatter convertRect:_nativePlatter.bounds toView:self];
    }
    if (CGRectIsEmpty(cap) || cap.size.width <= 2.0 || cap.size.height <= 2.0) {
        cap = [self capsuleFrameInSelf];
    }
    if (CGRectIsEmpty(cap) || cap.size.width <= 2.0 || cap.size.height <= 2.0) {
        cap = [self restCapsuleFrame];
    }

    DKInsTransitionReplicaHostView *host = [[DKInsTransitionReplicaHostView alloc] initWithFrame:self.bounds];
    host.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    host.userInteractionEnabled = NO;
    host.backgroundColor = UIColor.clearColor;
    host.clipsToBounds = NO;
    host.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
    host.overrideUserInterfaceStyle = targetStyle;
    host.targetStyle = targetStyle;
    [replica addSubview:host];

    if (CGRectIsEmpty(cap) || _visibleTabs.count == 0) return replica;

    CGFloat barAlpha = _nativeTabBar ? _nativeTabBar.alpha : 1.0;
    CGFloat rawPlatterAlpha = _nativePlatter ? _nativePlatter.alpha : _capsuleContainer.alpha;
    CGFloat platterAlpha = rawPlatterAlpha * barAlpha;
    CGFloat rawLensAlpha = _nativeLensCarrier ? (CGFloat)_nativeLensCarrier.opacity : rawPlatterAlpha;
    CGFloat lensAlpha = MIN(platterAlpha, rawLensAlpha * barAlpha);

    NSUInteger count = _visibleTabs.count;
    NSArray<UIView *> *uniqueButtons = hasLivePlatter
        ? DKInsCollectUniqueLiveButtonsInPlatter(_nativePlatter, self, count) : nil;

    // 1. 外层胶囊液态玻璃底板（必须先赋非零 frame 再写 effect，且绝不挂 layer.mask 以完整保留 Clear 液态折射与镜面边缘）
    CGFloat radius = cap.size.height * 0.5;
    UIVisualEffectView *capsuleEffectView = nil;
    UIVisualEffect *desiredEffect = nil;
    if (@available(iOS 26.0, *)) {
        if (_usesLiquidGlass) {
            UIGlassEffect *glass = [UIGlassEffect effectWithStyle:UIGlassEffectStyleClear];
            if (clearPlatter) {
                glass.tintColor = nil;
            } else {
                glass.tintColor = [UIColor colorWithRed:10.0 / 255.0 green:10.0 / 255.0 blue:14.0 / 255.0 alpha:0.24];
            }
            glass.interactive = NO;
            desiredEffect = glass;

            UIVisualEffectView *glassCap = [[UIVisualEffectView alloc] initWithEffect:nil];
            glassCap.frame = cap;
            glassCap.userInteractionEnabled = NO;
            glassCap.overrideUserInterfaceStyle = targetStyle;
            if ([UICornerConfiguration respondsToSelector:@selector(capsuleConfiguration)]) {
                glassCap.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
            } else {
                glassCap.layer.cornerCurve = kCACornerCurveCircular;
                glassCap.layer.cornerRadius = radius;
                glassCap.clipsToBounds = YES;
            }
            glassCap.effect = glass;
            glassCap.alpha = platterAlpha;
            [host addSubview:glassCap];
            capsuleEffectView = glassCap;
        }
    }
    if (!capsuleEffectView) {
        UIBlurEffectStyle blurStyle = clearPlatter
            ? UIBlurEffectStyleSystemUltraThinMaterialLight
            : UIBlurEffectStyleSystemUltraThinMaterialDark;
        UIBlurEffect *blur = [UIBlurEffect effectWithStyle:blurStyle];
        desiredEffect = blur;

        UIVisualEffectView *blurCap = [[UIVisualEffectView alloc] initWithEffect:nil];
        blurCap.frame = cap;
        blurCap.userInteractionEnabled = NO;
        blurCap.overrideUserInterfaceStyle = targetStyle;
        blurCap.layer.cornerCurve = kCACornerCurveCircular;
        blurCap.layer.cornerRadius = radius;
        blurCap.clipsToBounds = YES;
        blurCap.effect = blur;
        blurCap.alpha = platterAlpha;
        [host addSubview:blurCap];
        capsuleEffectView = blurCap;
    }
    host.capsuleEffectView = capsuleEffectView;
    host.desiredEffect = desiredEffect;

    // 2. 选中槽位胶囊：优先读取实时 _UITabSelectionView 精确几何，并挂载独立原生 _UITabSelectionView(CABackdropLayer)
    //    直接采样外胶囊 Clear 玻璃施加系统级色彩矩阵压暗（黑底视频 RGB(32,32,32)->RGB(0,0,0)，灰底/白底 100% 同步）。
    CGRect pillInSelf = CGRectZero;
    NSInteger selIdx = [self visibleSlotIndexForTab:_selectedTab];
    if (selIdx != NSNotFound) {
        CGFloat expectedSlotMidX = CGRectGetMinX(cap)
            + CGRectGetWidth(cap) * (((CGFloat)selIdx + 0.5) / (CGFloat)MAX((NSUInteger)1, count));
        if (uniqueButtons && (NSUInteger)selIdx < uniqueButtons.count) {
            UIView *selBtn = uniqueButtons[(NSUInteger)selIdx];
            expectedSlotMidX = [self convertPoint:selBtn.center fromView:selBtn.superview].x;
        }
        if (hasLivePlatter) {
            UIView *liveSel = DKInsFindSelectionViewInPlatter(_nativePlatter, 0) ?: DKInsDockFindSelectionView(_nativePlatter, 0);
            if (liveSel && liveSel.superview && !CGRectIsEmpty(liveSel.bounds)) {
                CGRect livePill = [liveSel convertRect:liveSel.bounds toView:self];
                if (CGRectGetWidth(livePill) > 4.0 && CGRectGetHeight(livePill) > 4.0) {
                    if (fabs(CGRectGetMidX(livePill) - expectedSlotMidX) <= CGRectGetWidth(cap) * 0.12) {
                        pillInSelf = livePill;
                    } else {
                        pillInSelf = CGRectMake(expectedSlotMidX - CGRectGetWidth(livePill) * 0.5,
                                                CGRectGetMinY(livePill),
                                                CGRectGetWidth(livePill),
                                                CGRectGetHeight(livePill));
                    }
                }
            }
        }
        if (CGRectIsEmpty(pillInSelf) || pillInSelf.size.width <= 2.0 || pillInSelf.size.height <= 2.0) {
            CGRect pillLocal = [self pillFrameForTab:_selectedTab inCapsuleSize:cap.size];
            if (!CGRectIsEmpty(pillLocal)) {
                pillInSelf = CGRectOffset(pillLocal, CGRectGetMinX(cap), CGRectGetMinY(cap));
            }
        }
    }

    if (!CGRectIsEmpty(pillInSelf)) {
        BOOL installedNativeSelection = NO;
        if (@available(iOS 26.0, *)) {
            Class selCls = _usesLiquidGlass ? NSClassFromString(kDKInsSelectionViewClassName) : Nil;
            if (selCls) {
                UIView *selView = nil;
                @try {
                    selView = [[selCls alloc] initWithFrame:pillInSelf];
                } @catch (__unused NSException *e) {
                    selView = nil;
                }
                if (selView) {
                    selView.userInteractionEnabled = NO;
                    selView.overrideUserInterfaceStyle = targetStyle;
                    if ([selView respondsToSelector:@selector(setCornerConfiguration:)]
                        && [UICornerConfiguration respondsToSelector:@selector(capsuleConfiguration)]) {
                        selView.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
                    }
                    selView.layer.cornerCurve = kCACornerCurveCircular;
                    selView.layer.cornerRadius = pillInSelf.size.height * 0.5;
                    selView.layer.masksToBounds = YES;
                    selView.alpha = lensAlpha;
                    SEL updateBgSel = NSSelectorFromString(@"updateBackground");
                    if ([selView respondsToSelector:updateBgSel]) {
                        [UIView performWithoutAnimation:^{
                            ((void (*)(id, SEL))objc_msgSend)(selView, updateBgSel);
                        }];
                    }
                    BOOL isBackdrop = [NSStringFromClass(selView.layer.class) containsString:@"Backdrop"];
                    if (isBackdrop && (selView.layer.filters.count > 0 || selView.backgroundColor != nil)) {
                        [host addSubview:selView];
                        host.selectionBackdropView = selView;
                        installedNativeSelection = YES;
                    }
                }
            }
        }
        if (!installedNativeSelection) {
            UIView *pillView = [[UIView alloc] initWithFrame:pillInSelf];
            pillView.userInteractionEnabled = NO;
            pillView.layer.cornerCurve = kCACornerCurveCircular;
            pillView.layer.cornerRadius = pillInSelf.size.height * 0.5;
            pillView.backgroundColor = _lightAppearance
                ? [UIColor colorWithWhite:0.0 alpha:0.065]
                : (clearPlatter
                    ? [UIColor colorWithWhite:0.0 alpha:0.24]
                    : [UIColor colorWithRed:14.0 / 255.0 green:15.0 / 255.0 blue:19.0 / 255.0 alpha:0.22]);
            pillView.alpha = lensAlpha;
            [host addSubview:pillView];
        }

        UIView *pillRim = [[UIView alloc] initWithFrame:pillInSelf];
        pillRim.userInteractionEnabled = NO;
        pillRim.backgroundColor = UIColor.clearColor;
        pillRim.layer.cornerCurve = kCACornerCurveCircular;
        pillRim.layer.cornerRadius = pillInSelf.size.height * 0.5;
        pillRim.layer.borderWidth = 0.5;
        pillRim.layer.borderColor = (_lightAppearance
            ? [UIColor colorWithWhite:0.0 alpha:0.04]
            : [UIColor colorWithWhite:1.0 alpha:(clearPlatter ? 0.04 : 0.06)]).CGColor;
        pillRim.alpha = lensAlpha;
        [host addSubview:pillRim];
    }

    // 3. 可见栏目图标：直接转换实时 _UITabButton 内 UIImageView 的等比缩放框（23.48x23.48pt, 1:1 比例，ScaleAspectFit），零尺寸与位置跳变
    UIColor *activeTint = _lightAppearance
        ? [UIColor colorWithRed:18.0 / 255.0 green:20.0 / 255.0 blue:26.0 / 255.0 alpha:1.0]
        : UIColor.whiteColor;
    UIColor *inactiveTint = _lightAppearance
        ? [UIColor colorWithRed:18.0 / 255.0 green:20.0 / 255.0 blue:26.0 / 255.0 alpha:0.88]
        : [UIColor colorWithWhite:1.0 alpha:0.96];

    for (NSUInteger slot = 0; slot < count; slot++) {
        DKInsBottomTab tab = (DKInsBottomTab)_visibleTabs[slot].integerValue;
        UIButton *srcBtn = ((NSUInteger)tab < _buttons.count) ? _buttons[(NSUInteger)tab] : nil;
        BOOL isSel = (tab == _selectedTab);
        UIImage *img = nil;
        if (_nativeTabBar && slot < _nativeTabBar.items.count) {
            UITabBarItem *item = _nativeTabBar.items[slot];
            img = isSel ? (item.selectedImage ?: item.image) : (item.image ?: item.selectedImage);
        }
        if (!img && srcBtn) {
            img = [srcBtn imageForState:(isSel ? UIControlStateSelected : UIControlStateNormal)]
                ?: [srcBtn imageForState:UIControlStateNormal];
        }
        if (!img) continue;

        CGFloat btnAlpha = 1.0;
        CGRect iconInSelf = DKInsResolveTabIconFrameInSelf(self, cap, _usesLiquidGlass, _nativeTabBarReady,
                                                           uniqueButtons, srcBtn, slot, count, &btnAlpha);
        UIImageView *iv = [[UIImageView alloc] initWithImage:img];
        iv.userInteractionEnabled = NO;
        iv.tintColor = isSel ? activeTint : inactiveTint;
        iv.contentMode = UIViewContentModeScaleAspectFit;
        iv.frame = iconInSelf;
        iv.alpha = btnAlpha * barAlpha;
        [host addSubview:iv];
        UIView *button = slot < uniqueButtons.count ? uniqueButtons[slot] : srcBtn;
        UILabel *label = objc_getAssociatedObject(button, &kInsCaption);
        if (label.alpha > .001) {
            CGRect r = [label convertRect:label.bounds toView:self];
            UILabel *copy = [[UILabel alloc] initWithFrame:r];
            copy.textAlignment = NSTextAlignmentCenter;
            copy.font = [label.font fontWithSize:label.font.pointSize * r.size.height / MAX(1., label.bounds.size.height)];
            copy.text = label.text;
            copy.textColor = label.textColor;
            copy.alpha = label.alpha * iv.alpha;
            [host addSubview:copy];
        }
    }

    // 4. Direct（消息）未读角标：直接按 _directBadgeLabel.bounds 实时转换到 self（15.35x15.35pt 正圆，绝不竖向拉伸溢出）
    if (_directBadgeLabel && !_directBadgeLabel.hidden && _directBadgeLabel.superview) {
        CGRect badgeInSelf = [_directBadgeLabel convertRect:_directBadgeLabel.bounds toView:self];
        if (!CGRectIsEmpty(badgeInSelf) && CGRectGetHeight(badgeInSelf) >= 2.0) {
            CGFloat badgeScale = CGRectGetHeight(_directBadgeLabel.bounds) > 1.0
                ? (CGRectGetHeight(badgeInSelf) / CGRectGetHeight(_directBadgeLabel.bounds)) : 1.0;
            UILabel *badgeCopy = [[UILabel alloc] initWithFrame:badgeInSelf];
            badgeCopy.userInteractionEnabled = NO;
            badgeCopy.font = [UIFont monospacedDigitSystemFontOfSize:(10.5 * badgeScale) weight:UIFontWeightBold];
            badgeCopy.text = _directBadgeLabel.text;
            badgeCopy.textColor = _directBadgeLabel.textColor;
            badgeCopy.backgroundColor = _directBadgeLabel.backgroundColor;
            badgeCopy.textAlignment = NSTextAlignmentCenter;
            badgeCopy.layer.cornerCurve = kCACornerCurveCircular;
            badgeCopy.layer.cornerRadius = CGRectGetHeight(badgeInSelf) * 0.5;
            badgeCopy.layer.masksToBounds = YES;
            badgeCopy.alpha = _directBadgeLabel.alpha * barAlpha;
            [host addSubview:badgeCopy];
        }
    }

    [host syncBackdropNow];
    return replica;
}

- (UIImage *)transitionImage {
    if (CGRectIsEmpty(self.bounds)) return nil;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.opaque = NO;
    CGFloat screenScale = self.window.windowScene.screen.scale;
    format.scale = screenScale > 0.0 ? screenScale : UIScreen.mainScreen.scale;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:self.bounds format:format];
    return [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
        if (self->_siriaiMode && self->_dockFrame.progress > 0.86) {
            if (!self->_siriaiLineLayer.hidden && self->_siriaiLineLayer.opacity > 0.01f && self->_siriaiLineLayer.backgroundColor) {
                UIBezierPath *lp = [UIBezierPath bezierPathWithRoundedRect:self->_siriaiLineLayer.frame
                                                              cornerRadius:self->_siriaiLineLayer.cornerRadius];
                [[[UIColor colorWithCGColor:self->_siriaiLineLayer.backgroundColor]
                    colorWithAlphaComponent:CGColorGetAlpha(self->_siriaiLineLayer.backgroundColor) * self->_siriaiLineLayer.opacity] setFill];
                [lp fill];
            }
            return;
        }
        BOOL hasLivePlatter = (self->_nativePlatter && self->_nativePlatter.superview
                               && CGRectGetWidth(self->_nativePlatter.bounds) > 10.0
                               && CGRectGetHeight(self->_nativePlatter.bounds) > 10.0);
        CGRect cap = CGRectZero;
        if (hasLivePlatter) {
            cap = [self->_nativePlatter convertRect:self->_nativePlatter.bounds toView:self];
        }
        if (CGRectIsEmpty(cap) || cap.size.width <= 2.0 || cap.size.height <= 2.0) {
            cap = [self capsuleFrameInSelf];
        }
        if (CGRectIsEmpty(cap) || cap.size.width <= 2.0 || cap.size.height <= 2.0) {
            cap = [self restCapsuleFrame];
        }
        if (CGRectIsEmpty(cap) || self->_visibleTabs.count == 0) return;

        NSUInteger count = self->_visibleTabs.count;
        NSArray<UIView *> *uniqueButtons = hasLivePlatter
            ? DKInsCollectUniqueLiveButtonsInPlatter(self->_nativePlatter, self, count) : nil;

        BOOL clearPlatter = self->_noBackdrop || self->_lightAppearance;
        CGFloat radius = cap.size.height * 0.5;
        UIBezierPath *capPath = [UIBezierPath bezierPathWithRoundedRect:cap cornerRadius:radius];
        UIColor *capFill = self->_lightAppearance
            ? [UIColor colorWithWhite:1.0 alpha:0.46]
            : (clearPlatter
                ? [UIColor colorWithWhite:1.0 alpha:0.125]
                : [UIColor colorWithRed:20.0 / 255.0 green:21.0 / 255.0 blue:26.0 / 255.0 alpha:0.34]);
        [capFill setFill];
        [capPath fill];

        UIColor *rimStroke = self->_lightAppearance
            ? [UIColor colorWithWhite:0.0 alpha:0.07]
            : [UIColor colorWithWhite:1.0 alpha:(clearPlatter ? 0.22 : 0.12)];
        [rimStroke setStroke];
        capPath.lineWidth = clearPlatter && !self->_lightAppearance ? 0.75 : 0.6;
        [capPath stroke];

        CGRect pill = CGRectZero;
        NSInteger selIdx = [self visibleSlotIndexForTab:self->_selectedTab];
        if (selIdx != NSNotFound) {
            CGFloat expectedSlotMidX = CGRectGetMinX(cap)
                + CGRectGetWidth(cap) * (((CGFloat)selIdx + 0.5) / (CGFloat)MAX((NSUInteger)1, count));
            if (uniqueButtons && (NSUInteger)selIdx < uniqueButtons.count) {
                UIView *selBtn = uniqueButtons[(NSUInteger)selIdx];
                expectedSlotMidX = [self convertPoint:selBtn.center fromView:selBtn.superview].x;
            }
            if (hasLivePlatter) {
                UIView *liveSel = DKInsFindSelectionViewInPlatter(self->_nativePlatter, 0)
                    ?: DKInsDockFindSelectionView(self->_nativePlatter, 0);
                if (liveSel && liveSel.superview && !CGRectIsEmpty(liveSel.bounds)) {
                    CGRect livePill = [liveSel convertRect:liveSel.bounds toView:self];
                    if (CGRectGetWidth(livePill) > 4.0 && CGRectGetHeight(livePill) > 4.0) {
                        if (fabs(CGRectGetMidX(livePill) - expectedSlotMidX) <= CGRectGetWidth(cap) * 0.12) {
                            pill = livePill;
                        } else {
                            pill = CGRectMake(expectedSlotMidX - CGRectGetWidth(livePill) * 0.5,
                                              CGRectGetMinY(livePill),
                                              CGRectGetWidth(livePill),
                                              CGRectGetHeight(livePill));
                        }
                    }
                }
            }
            if (CGRectIsEmpty(pill) || pill.size.width <= 2.0 || pill.size.height <= 2.0) {
                CGRect pillLocal = [self pillFrameForTab:self->_selectedTab inCapsuleSize:cap.size];
                if (!CGRectIsEmpty(pillLocal)) {
                    pill = CGRectOffset(pillLocal, CGRectGetMinX(cap), CGRectGetMinY(cap));
                }
            }
        }
        if (!CGRectIsEmpty(pill)) {
            UIBezierPath *pillPath = [UIBezierPath bezierPathWithRoundedRect:pill cornerRadius:pill.size.height * 0.5];
            if (!self->_lightAppearance && clearPlatter) {
                // 挖除选中槽上方的清透白雾并叠一层暗透镜底，使黑底视频上呈纯黑 RGB(0,0,0)，与实时 CABackdropLayer 完全一致
                [pillPath fillWithBlendMode:kCGBlendModeDestinationOut alpha:1.0];
                [[UIColor colorWithWhite:0.0 alpha:0.28] setFill];
                [pillPath fill];
                [[UIColor colorWithWhite:1.0 alpha:0.03] setStroke];
                pillPath.lineWidth = 0.5;
                [pillPath stroke];
            } else {
                UIColor *pillFill = self->_lightAppearance
                    ? [UIColor colorWithWhite:0.0 alpha:0.065]
                    : [UIColor colorWithRed:14.0 / 255.0 green:15.0 / 255.0 blue:19.0 / 255.0 alpha:0.24];
                [pillFill setFill];
                [pillPath fill];
            }
        }

        CGFloat barAlpha = self->_nativeTabBar ? self->_nativeTabBar.alpha : 1.0;
        UIColor *activeTint = self->_lightAppearance
            ? [UIColor colorWithRed:18.0 / 255.0 green:20.0 / 255.0 blue:26.0 / 255.0 alpha:1.0]
            : UIColor.whiteColor;
        UIColor *inactiveTint = self->_lightAppearance
            ? [UIColor colorWithRed:18.0 / 255.0 green:20.0 / 255.0 blue:26.0 / 255.0 alpha:0.88]
            : [UIColor colorWithWhite:1.0 alpha:0.96];
        for (NSUInteger slot = 0; slot < count; slot++) {
            DKInsBottomTab tab = (DKInsBottomTab)self->_visibleTabs[slot].integerValue;
            UIButton *srcBtn = ((NSUInteger)tab < self->_buttons.count) ? self->_buttons[(NSUInteger)tab] : nil;
            BOOL isSel = (tab == self->_selectedTab);
            UIImage *img = nil;
            if (self->_nativeTabBar && slot < self->_nativeTabBar.items.count) {
                UITabBarItem *item = self->_nativeTabBar.items[slot];
                img = isSel ? (item.selectedImage ?: item.image) : (item.image ?: item.selectedImage);
            }
            if (!img && srcBtn) {
                img = [srcBtn imageForState:(isSel ? UIControlStateSelected : UIControlStateNormal)]
                    ?: [srcBtn imageForState:UIControlStateNormal];
            }
            if (!img) continue;
            UIImage *drawImg = img;
            if (img.renderingMode == UIImageRenderingModeAlwaysTemplate) {
                drawImg = [img imageWithTintColor:(isSel ? activeTint : inactiveTint)
                                    renderingMode:UIImageRenderingModeAlwaysOriginal];
            }
            CGFloat btnAlpha = 1.0;
            CGRect dst = DKInsResolveTabIconFrameInSelf(self, cap, self->_usesLiquidGlass, self->_nativeTabBarReady,
                                                        uniqueButtons, srcBtn, slot, count, &btnAlpha);
            [drawImg drawInRect:dst blendMode:kCGBlendModeNormal alpha:(btnAlpha * barAlpha)];
            UIView *button = slot < uniqueButtons.count ? uniqueButtons[slot] : srcBtn;
            UILabel *label = objc_getAssociatedObject(button, &kInsCaption);
            if (label.alpha > .001) {
                CGRect r = [label convertRect:label.bounds toView:self];
                CGContextSaveGState(context.CGContext);
                CGContextSetAlpha(context.CGContext, btnAlpha * barAlpha * label.alpha);
                CGContextTranslateCTM(context.CGContext, r.origin.x, r.origin.y);
                CGContextScaleCTM(context.CGContext, r.size.width / label.bounds.size.width,
                                  r.size.height / label.bounds.size.height);
                [label drawTextInRect:label.bounds];
                CGContextRestoreGState(context.CGContext);
            }
        }

        if (self->_directBadgeLabel && !self->_directBadgeLabel.hidden && self->_directBadgeLabel.superview
            && self->_directBadgeLabel.text.length > 0) {
            CGRect badgeRect = [self->_directBadgeLabel convertRect:self->_directBadgeLabel.bounds toView:self];
            CGFloat badgeScale = CGRectGetHeight(self->_directBadgeLabel.bounds) > 1.0
                ? (CGRectGetHeight(badgeRect) / CGRectGetHeight(self->_directBadgeLabel.bounds)) : 1.0;
            UIBezierPath *bp = [UIBezierPath bezierPathWithRoundedRect:badgeRect
                                                          cornerRadius:badgeRect.size.height * 0.5];
            [(self->_directBadgeLabel.backgroundColor ?: UIColor.systemRedColor) setFill];
            [bp fill];
            NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
            ps.alignment = NSTextAlignmentCenter;
            NSDictionary *attrs = @{
                NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:(10.5 * badgeScale) weight:UIFontWeightBold],
                NSForegroundColorAttributeName: self->_directBadgeLabel.textColor ?: UIColor.whiteColor,
                NSParagraphStyleAttributeName: ps,
            };
            CGSize tsz = [self->_directBadgeLabel.text sizeWithAttributes:attrs];
            CGRect textRect = CGRectMake(badgeRect.origin.x,
                                         badgeRect.origin.y + (badgeRect.size.height - tsz.height) * 0.5,
                                         badgeRect.size.width,
                                         tsz.height);
            [self->_directBadgeLabel.text drawInRect:textRect withAttributes:attrs];
        }
    }];
}

- (void)applyFallbackGlassMaterial {
    BOOL light = _lightAppearance;
    BOOL noBackdrop = _noBackdrop;
    BOOL clearPlatter = noBackdrop || light;
    UIUserInterfaceStyle platterStyle = clearPlatter ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
    if (@available(iOS 26.0, *)) {
        if (_usesLiquidGlass) {
            UIGlassEffect *glass = [UIGlassEffect effectWithStyle:UIGlassEffectStyleClear];
            if (clearPlatter) {
                glass.tintColor = nil;
            } else {
                glass.tintColor = [UIColor colorWithRed:10.0 / 255.0 green:10.0 / 255.0 blue:14.0 / 255.0 alpha:0.24];
            }
            glass.interactive = YES;
            _glassView.overrideUserInterfaceStyle = platterStyle;
            _glassView.effect = glass;
            _capsuleContainer.layer.borderWidth = 0.0;
            _capsuleContainer.layer.borderColor = nil;
            _fallbackTintOverlay.hidden = YES;
            _topSheenLayer.hidden = YES;
        }
    }
    if (!_usesLiquidGlass) {
        if (clearPlatter) {
            _glassView.effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialLight];
            _glassView.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
            _fallbackTintOverlay.hidden = YES;
            _capsuleContainer.layer.borderWidth = 0.5;
            _capsuleContainer.layer.borderColor = light
                ? [UIColor colorWithWhite:0.0 alpha:0.08].CGColor
                : [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
            _topSheenLayer.hidden = YES;
        } else {
            _glassView.effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
            _glassView.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
            _fallbackTintOverlay.hidden = NO;
            _fallbackTintOverlay.backgroundColor = [UIColor colorWithRed:12.0 / 255.0 green:12.0 / 255.0 blue:16.0 / 255.0 alpha:0.22];
            _capsuleContainer.layer.borderWidth = 0.75;
            _capsuleContainer.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
            _topSheenLayer.hidden = NO;
            _topSheenLayer.colors = @[
                (id)[UIColor colorWithWhite:1.0 alpha:0.16].CGColor,
                (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
            ];
        }
    }
}

- (void)applyGlassMaterialAnimated:(BOOL)animated {
    BOOL light = _lightAppearance;
    BOOL noBackdrop = _noBackdrop;
    BOOL clearPlatter = noBackdrop || light;
    UIUserInterfaceStyle targetStyle = clearPlatter ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
    if (self.overrideUserInterfaceStyle != targetStyle) {
        self.overrideUserInterfaceStyle = targetStyle;
    }
    void (^changes)(void) = ^{
        self->_selectionPill.backgroundColor = light
            ? [UIColor colorWithWhite:0.0 alpha:0.065]
            : (clearPlatter
                ? [UIColor colorWithWhite:0.0 alpha:0.42]
                : [UIColor colorWithRed:14.0 / 255.0 green:15.0 / 255.0 blue:19.0 / 255.0 alpha:0.22]);
        self->_selectionPill.layer.borderColor = light
            ? [UIColor colorWithWhite:0.0 alpha:0.04].CGColor
            : [UIColor colorWithWhite:1.0 alpha:(clearPlatter ? 0.03 : 0.05)].CGColor;

        self->_siriaiLineLayer.backgroundColor = light
            ? [UIColor colorWithWhite:0.14 alpha:0.46].CGColor
            : [UIColor colorWithWhite:1.0 alpha:0.78].CGColor;

        if (self->_nativeTabBar) {
            if (self->_nativeTabHost) {
                self->_nativeTabHost.view.overrideUserInterfaceStyle = targetStyle;
            }
            BOOL styleChanged = (self->_nativeTabBar.overrideUserInterfaceStyle != targetStyle);
            self->_nativeTabBar.overrideUserInterfaceStyle = targetStyle;
            self->_nativeTabBar.tintColor = light
                ? [UIColor colorWithRed:18.0 / 255.0 green:20.0 / 255.0 blue:26.0 / 255.0 alpha:1.0]
                : UIColor.whiteColor;
            self->_nativeTabBar.unselectedItemTintColor = light
                ? [UIColor colorWithRed:18.0 / 255.0 green:20.0 / 255.0 blue:26.0 / 255.0 alpha:0.88]
                : [UIColor colorWithWhite:1.0 alpha:0.96];
            if (styleChanged) {
                self->_appliedPlatterStyleSig = -1;
                if (!self->_nativePlatter || self->_nativePlatter.superview == nil) {
                    self->_nativeTabBarReady = NO;
                    [self->_nativeTabBar setNeedsLayout];
                    [self setNeedsLayout];
                }
            }
            [self applyNativePlatterGlassIfNeeded];
        }

        if (self->_nativeTabBarReady) return;

        [self applyFallbackGlassMaterial];
    };

    if (animated && _materialInitialized && !DKInsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.22 animations:changes];
    } else {
        changes();
    }
    _materialInitialized = YES;
}

- (void)setLightAppearance:(BOOL)lightAppearance {
    [self setLightAppearance:lightAppearance animated:NO];
}

- (void)setLightAppearance:(BOOL)lightAppearance animated:(BOOL)animated {
    if (_lightAppearance == lightAppearance && _materialInitialized) return;
    _lightAppearance = lightAppearance;
    [self applyGlassMaterialAnimated:animated];
    [self refreshButtonImages];
    if (self.window) DKHDRRebind();
}

- (void)setNoBackdrop:(BOOL)noBackdrop {
    [self setNoBackdrop:noBackdrop animated:NO];
}

- (void)setNoBackdrop:(BOOL)noBackdrop animated:(BOOL)animated {
    if (_noBackdrop == noBackdrop && _materialInitialized) return;
    _noBackdrop = noBackdrop;
    _appliedPlatterStyleSig = -1;
    [self applyGlassMaterialAnimated:animated];
}

- (void)setDockScaleFactor:(CGFloat)dockScaleFactor {
    CGFloat clamped = MAX(0.10, MIN(2.50, dockScaleFactor));
    if (fabs(_dockScaleFactor - clamped) <= 1e-4) return;
    _dockScaleFactor = clamped;
    _lastLaidOutBounds = CGRectZero;
    _atRestApplied = NO;
    [self setNeedsLayout];
}

- (void)setDockLengthFactor:(CGFloat)dockLengthFactor {
    CGFloat clamped = MAX(0.10, MIN(2.50, dockLengthFactor));
    if (fabs(_dockLengthFactor - clamped) <= 1e-4) return;
    _dockLengthFactor = clamped;
    _lastLaidOutBounds = CGRectZero;
    _atRestApplied = NO;
    [self setNeedsLayout];
}

- (void)setDockHeightFactor:(CGFloat)dockHeightFactor {
    CGFloat clamped = MAX(0.10, MIN(2.50, dockHeightFactor));
    if (fabs(_dockHeightFactor - clamped) <= 1e-4) return;
    _dockHeightFactor = clamped;
    _lastLaidOutBounds = CGRectZero;
    _atRestApplied = NO;
    [self setNeedsLayout];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (previousTraitCollection
        && previousTraitCollection.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
        if (self.onSystemAppearanceChange) self.onSystemAppearanceChange();
    }
}

- (void)configureLabels:(BOOL)show language:(NSInteger)language selectedRed:(BOOL)red {
    UIContentSizeCategory category = self.traitCollection.preferredContentSizeCategory;
    if (_showLabels == show && _labelLanguage == language && _selectedRed == red &&
        [_labelCategory isEqualToString:category]) return;
    _showLabels = show;
    _selectedRed = red;
    _labelLanguage = language;
    _labelCategory = category;
    [self refreshButtonImages];
    [self setNeedsLayout];
}

- (void)syncCaptionForButton:(UIView *)button tab:(NSInteger)tab pitch:(CGFloat)pitch {
    UILabel *label = objc_getAssociatedObject(button, &kInsCaption);
    if (!_showLabels || tab == NSNotFound) {
        if (label) {
            [label removeFromSuperview];
            objc_setAssociatedObject(button, &kInsCaption, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (!label) {
        label = [UILabel new];
        label.textAlignment = NSTextAlignmentCenter;
        label.userInteractionEnabled = NO;
        label.isAccessibilityElement = NO;
        label.accessibilityIdentifier = @"DYe.InsDock.Caption";
        label.adjustsFontSizeToFitWidth = YES;
        label.minimumScaleFactor = .68;
        objc_setAssociatedObject(button, &kInsCaption, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (label.superview != button) [button addSubview:label];
    CGFloat limit = MAX(24., MIN(72., MIN(pitch, button.bounds.size.width) - 6.));
    label.text = [NSString stringWithUTF8String:DKDockCaption(_labelLanguage, tab)];
    label.font = DKDockCaptionFont(label.text, limit);
    label.textColor = _selectedRed && tab == _selectedTab
        ? [UIColor colorWithRed:1. green:44./255. blue:85./255. alpha:1.]
        : (_lightAppearance ? [UIColor colorWithWhite:.08 alpha:.96] : UIColor.whiteColor);
    label.bounds = CGRectMake(0, 0, limit, ceil(label.font.lineHeight));
    label.center = CGPointMake(CGRectGetMidX(button.bounds), CGRectGetMidY(button.bounds));
}

- (void)syncCaptions {
    // Both the selected and unselected native mirrors use the visible column,
    // not the original five-tab index. Do all label measurement outside vsync.
    for (NSUInteger i = 0; i < 16; i++) _nativeButtonCaptions[i] = nil;
    for (NSUInteger i = 0; i < 8; i++) _fallbackButtonCaptions[i] = nil;
    NSUInteger count = _visibleTabs.count;
    if (!count) return;
    CGFloat pitch = CGRectGetWidth(_nativePlatterInBar) / count;
    for (NSUInteger i = 0; i < _nativeButtonSlotCount && i < 16; i++) {
        NSUInteger slot = MIN(count - 1, (NSUInteger)floor(_nativeButtonSlots[i] * count));
        UIView *btn = _nativeTabButtons[i];
        [self syncCaptionForButton:btn tab:_visibleTabs[slot].integerValue pitch:pitch];
        _nativeButtonCaptions[i] = _showLabels ? objc_getAssociatedObject(btn, &kInsCaption) : nil;
    }
    for (NSUInteger i = 0; i < _buttons.count && i < 8; i++) {
        UIButton *button = _buttons[i];
        [self syncCaptionForButton:button tab:button.hidden ? NSNotFound : (NSInteger)i pitch:button.bounds.size.width];
        _fallbackButtonCaptions[i] = (_showLabels && !button.hidden) ? objc_getAssociatedObject(button, &kInsCaption) : nil;
    }
}

- (void)refreshButtonImages {
    BOOL lightInk = !_lightAppearance;
    CGFloat side = _showLabels ? 22. : kDKInsDockIconSide;
    for (NSInteger i = 0; i < (NSInteger)_buttons.count; i++) {
        BOOL sel = (i == (NSInteger)_selectedTab);
        UIImage *unselectedImg = [DKInstagramIconView dockIconImageForKind:(DKInstagramDockIconKind)i
                                                                  selected:NO
                                                                  lightInk:lightInk
                                                                      side:side];
        UIImage *selectedImg = [DKInstagramIconView dockIconImageForKind:(DKInstagramDockIconKind)i
                                                                selected:YES
                                                                lightInk:lightInk
                                                                    side:side];
        if (_selectedRed) {
            UIColor *red = [UIColor colorWithRed:1. green:44./255. blue:85./255. alpha:1.];
            selectedImg = [selectedImg imageWithTintColor:red renderingMode:UIImageRenderingModeAlwaysOriginal];
        }
        NSString *label = [NSString stringWithUTF8String:DKDockCaption(_showLabels ? _labelLanguage : 0, i)];
        if (!_showLabels && i == DKInsBottomTabReels) label = @"Reels";
        _buttons[i].accessibilityLabel = label;
        [_buttons[i] setImage:(sel ? selectedImg : unselectedImg) forState:UIControlStateNormal];
        if (i < (NSInteger)_nativeItems.count) {
            UITabBarItem *item = _nativeItems[i];
            item.accessibilityLabel = label;
            // UIKit shows the base platter while its selected-content portal
            // is detached during push/pop. Both must carry the active glyph.
            UIImage *base = sel ? selectedImg : unselectedImg;
            if (item.image != base) item.image = base;
            if (item.selectedImage != selectedImg) item.selectedImage = selectedImg;
        }
    }
    [self syncCaptions];
    _atRestApplied = NO;
    if (_tikTokSpringOwned) {
        CALayer *hostLayer = _nativeTabBarReady ? _nativeTabBar.layer : _capsuleContainer.layer;
        BOOL running = (_tikTokBarAnimator != nil && _tikTokBarAnimator.state == UIViewAnimatingStateActive)
            || ([hostLayer animationForKey:kDKInsTikTokBarAnimKey] != nil);
        if (!CGRectIsEmpty(_lastLaidOutBounds) && !running) {
            [self applyTikTokContinuousPoseProgress:_dockFrame.progress velocity:0.0 deform:0.0 flex:0.0];
        }
        if (self.window) DKHDRRebind();
        return;
    }
    if (!CGRectIsEmpty(_lastLaidOutBounds)) [self applyCurrentDockPose];
    if (self.window) DKHDRRebind();
}

- (BOOL)isTikTokPropertyAnimating {
    return _tikTokBarAnimator != nil && _tikTokBarAnimator.state == UIViewAnimatingStateActive;
}

- (void)dk_visitHDRControls:(DKHDRVisitor)visit {
    if (!visit || _lightAppearance || _visibleTabs.count == 0) return;
    if (_nativeTabBarReady && _nativeTabBar && !_nativeTabBar.hidden) {
        for (NSUInteger i = 0; i < _nativeTabButtons.count; i++) {
            UIView *btn = _nativeTabButtons[i];
            if (!btn || btn.hidden || btn.alpha <= 0.01) continue;
            UIView *iv = DKInsDockFindSubviewOfClass(btn, UIImageView.class, 0);
            if (iv && !iv.hidden) visit(iv, nil, DKHDRDock);
            if (_showLabels && i < 16 && _nativeButtonCaptions[i] && !_nativeButtonCaptions[i].hidden) {
                visit(_nativeButtonCaptions[i], nil, DKHDRDock);
            }
        }
    } else {
        for (NSUInteger i = 0; i < _buttons.count; i++) {
            UIButton *btn = _buttons[i];
            if (!btn || btn.hidden || btn.alpha <= 0.01) continue;
            if (btn.imageView && !btn.imageView.hidden) visit(btn.imageView, nil, DKHDRDock);
            if (_showLabels && i < 8 && _fallbackButtonCaptions[i] && !_fallbackButtonCaptions[i].hidden) {
                visit(_fallbackButtonCaptions[i], nil, DKHDRDock);
            }
        }
    }
    if (_directBadgeLabel && !_directBadgeLabel.hidden && _directBadgeLabel.alpha > 0.01
        && _directBadgeLabel.text.length > 0) {
        visit(_directBadgeLabel, nil, DKHDRDock);
    }
}

- (CGRect)restCapsuleFrame {
    if (_visibleTabs.count == 0) return CGRectZero;
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 1.0 || h <= 1.0) return CGRectZero;
    CGFloat baseCapW = [self baseCapsuleWidthForBarWidth:w];
    CGFloat baseCapH = kDKInsDockHeight;
    CGFloat safeBottom = self.safeAreaInsets.bottom;
    CGFloat baseCapY = (h > baseCapH + safeBottom + 4.0)
        ? (h - safeBottom - baseCapH - 4.0)
        : MAX(0.0, (h - baseCapH) * 0.5 - (safeBottom > 0.0 ? 8.0 : 0.0));
    CGFloat scale = MAX(0.10, MIN(2.50, _dockScaleFactor));
    CGFloat lenF = MAX(0.10, MIN(2.50, _dockLengthFactor));
    CGFloat hgtF = MAX(0.10, MIN(2.50, _dockHeightFactor));
    if (fabs(scale - 1.0) <= 1e-4 && fabs(lenF - 1.0) <= 1e-4 && fabs(hgtF - 1.0) <= 1e-4) {
        return CGRectMake((w - baseCapW) * 0.5, baseCapY, baseCapW, baseCapH);
    }
    CGFloat baseBottom = baseCapY + baseCapH;
    CGFloat capW = MAX(24.0, baseCapW * scale * lenF);
    CGFloat capH = MAX(6.0, baseCapH * scale * hgtF);
    return CGRectMake((w - capW) * 0.5, baseBottom - capH, capW, capH);
}

- (CGRect)pillFrameForTab:(DKInsBottomTab)tab inCapsuleSize:(CGSize)capSize {
    NSUInteger visCount = _visibleTabs.count;
    NSInteger idx = [self visibleSlotIndexForTab:tab];
    if (visCount == 0 || idx == NSNotFound) return CGRectZero;
    CGFloat innerW = MAX(1.0, capSize.width - kDKInsDockPillInset * 2.0);
    CGFloat slotW = innerW / (CGFloat)visCount;
    CGFloat pillH = MAX(1.0, capSize.height - kDKInsDockPillInset * 2.0);
    return CGRectMake(kDKInsDockPillInset + slotW * idx, kDKInsDockPillInset, slotW, pillH);
}

- (CGRect)capsuleFrameInSelf {
    if (!CGRectIsEmpty(_macroCapsuleFrame)) {
        return _macroCapsuleFrame;
    }
    return [self restCapsuleFrame];
}

- (BOOL)readPresentedCapsuleWidth:(CGFloat *)widthOut center:(CGPoint *)centerOut {
    BOOL useNative = (_nativeTabBarReady);
    UIView *active = useNative ? _nativeTabBar : _capsuleContainer;
    CALayer *pres = active.layer.presentationLayer ?: active.layer;
    if (!pres) return NO;
    CGFloat sx = hypot(pres.transform.m11, pres.transform.m12);
    CGFloat sy = hypot(pres.transform.m21, pres.transform.m22);
    if (sx <= 1e-4) sx = 1.0;
    if (sy <= 1e-4) sy = 1.0;
    if (useNative && !CGRectIsEmpty(_nativePlatterInBar)) {
        if (widthOut) *widthOut = CGRectGetWidth(_nativePlatterInBar) * sx;
        if (centerOut) {
            CGFloat dx = CGRectGetMidX(_nativePlatterInBar) - CGRectGetMidX(pres.bounds);
            CGFloat dy = CGRectGetMidY(_nativePlatterInBar) - CGRectGetMidY(pres.bounds);
            *centerOut = CGPointMake(pres.position.x + pres.transform.m41 + dx * sx,
                                     pres.position.y + pres.transform.m42 + dy * sy);
        }
        return YES;
    }
    if (widthOut) *widthOut = CGRectGetWidth(pres.bounds) * sx;
    if (centerOut) {
        *centerOut = CGPointMake(pres.position.x + pres.transform.m41,
                                 pres.position.y + pres.transform.m42);
    }
    return YES;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (_visibleTabs.count == 0) {
        [self nativeCarrierView].hidden = YES;
        _capsuleContainer.hidden = YES;
        _directBadgeLabel.hidden = YES;
        _siriaiLineLayer.opacity = 0.0f;
        _macroCapsuleFrame = CGRectZero;
        _layoutCapsuleFrame = CGRectZero;
        return;
    }
    CGRect rest = [self restCapsuleFrame];
    if (CGRectIsEmpty(rest)) return;

    CGFloat safeBottom = self.safeAreaInsets.bottom;
    BOOL geometryChanged = (!CGRectEqualToRect(_lastLaidOutBounds, self.bounds)
                            || fabs(_lastSafeBottom - safeBottom) > 0.25);

    // 1. 仅在容器几何真正变化或底板未就绪时才执行原生 UITabBar 两遍实测，避免高频重排造成点击/滑动掉帧！
    UIView *nativeCarrier = [self nativeCarrierView];
    if (_nativeTabBar && (geometryChanged || !_nativeTabBarReady || !_nativePlatter || _nativePlatter.superview == nil
                          || (_nativeTabHost && !_nativeCollapsePlatter))) {
        _syncingNativeLayout = YES;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        @try {
            CGFloat barW = CGRectGetWidth(self.bounds);
            CGFloat barH = CGRectGetHeight(self.bounds);
            CGFloat baseCapW = [self baseCapsuleWidthForBarWidth:barW];
            BOOL isDefaultSize = (fabs(_dockScaleFactor - 1.0) <= 1e-4
                                  && fabs(_dockLengthFactor - 1.0) <= 1e-4
                                  && fabs(_dockHeightFactor - 1.0) <= 1e-4);
            // 两遍实测原生 _UITabBarPlatterView 宽度与内缩（与 DKGlassTabBar 同口径），让五栏液态玻璃精确铺满 restCapsuleFrame。
            for (NSUInteger pass = 0; pass < 2; pass++) {
                CGFloat targetBarW = barW;
                if (pass == 1 && _nativeTabBarReady && CGRectGetHeight(_nativePlatterInBar) > 10.0) {
                    CGFloat platterH = CGRectGetHeight(_nativePlatterInBar);
                    CGFloat refScale = MAX(0.72, MIN(1.05, kDKInsDockHeight / platterH));
                    CGFloat curInset = MAX(0.0, (CGRectGetWidth(_nativeTabBar.bounds) - CGRectGetWidth(_nativePlatterInBar)) * 0.5);
                    targetBarW = baseCapW / refScale + 2.0 * curInset;
                }
                CGRect desiredBounds = CGRectMake(0.0, 0.0, targetBarW, barH);
                if (fabs(CGRectGetWidth(nativeCarrier.bounds) - targetBarW) > 0.25
                    || fabs(CGRectGetHeight(nativeCarrier.bounds) - barH) > 0.25) {
                    nativeCarrier.bounds = desiredBounds;
                }
                [nativeCarrier layoutIfNeeded];
                if (_nativeTabHost) [_nativeTabBar layoutIfNeeded];
                [self syncNativePlatterAndButtons];
                if (!_nativeTabBarReady) break;
            }

            if (_nativeTabBarReady && CGRectGetWidth(_nativePlatterInBar) > 10.0 && CGRectGetHeight(_nativePlatterInBar) > 10.0) {
                CGRect platterInHost = _nativeTabHost
                    ? [_nativePlatter convertRect:_nativePlatter.bounds toView:nativeCarrier]
                    : _nativePlatterInBar;
                CGFloat platterW = CGRectGetWidth(platterInHost);
                CGFloat platterH = CGRectGetHeight(platterInHost);
                if (isDefaultSize) {
                    CGFloat baseScale = MIN(rest.size.height / platterH, rest.size.width / platterW);
                    baseScale = MAX(0.72, MIN(1.05, baseScale));
                    _nativeBaseScaleX = baseScale;
                    _nativeBaseScaleY = baseScale;
                } else {
                    _nativeBaseScaleX = MAX(0.05, MIN(5.0, rest.size.width / platterW));
                    _nativeBaseScaleY = MAX(0.05, MIN(5.0, rest.size.height / platterH));
                }

                CGFloat platterMidX = CGRectGetMidX(platterInHost);
                CGFloat platterMidY = CGRectGetMidY(platterInHost);
                CGFloat barMidX = CGRectGetMidX(nativeCarrier.bounds);
                CGFloat barMidY = CGRectGetMidY(nativeCarrier.bounds);
                _nativeHostAtRest = CGPointMake(CGRectGetMidX(rest) + (barMidX - platterMidX) * _nativeBaseScaleX,
                                                CGRectGetMidY(rest) + (barMidY - platterMidY) * _nativeBaseScaleY);
                nativeCarrier.center = _nativeHostAtRest;
                if (_nativeTabHost) {
                    CGAffineTransform baseT = (fabs(_nativeBaseScaleX - 1.0) <= 1e-4 && fabs(_nativeBaseScaleY - 1.0) <= 1e-4)
                        ? CGAffineTransformIdentity
                        : CGAffineTransformMakeScale(_nativeBaseScaleX, _nativeBaseScaleY);
                    if (!CGAffineTransformEqualToTransform(nativeCarrier.transform, baseT)) {
                        nativeCarrier.transform = baseT;
                    }
                    if (!_nativeCollapsePlatter) {
                        __weak typeof(self) weakSelf = self;
                        dispatch_async(dispatch_get_main_queue(), ^{
                            DKInstagramDockView *s = weakSelf;
                            if (s && s->_nativeTabHost && !s->_nativeCollapsePlatter) {
                                [s syncNativePlatterAndButtons];
                            }
                        });
                    }
                }
            }
        } @finally {
            [CATransaction commit];
            _syncingNativeLayout = NO;
        }
    }

    if (geometryChanged || !_nativeTabBarReady) {
        // 2. 布局兜底液态胶囊（iOS < 26、首帧过渡或左右滑进出主页转场）
        [self layoutFallbackCapsuleForRest:rest];
        if (!_nativeTabBarReady) [self syncCaptions];
    }

    _lastLaidOutBounds = self.bounds;
    _lastSafeBottom = safeBottom;

    BOOL tikTokRunning = (_tikTokBarAnimator != nil && _tikTokBarAnimator.state == UIViewAnimatingStateActive)
        || ([(_nativeTabBarReady ? _nativeTabBar.layer : _capsuleContainer.layer) animationForKey:kDKInsTikTokBarAnimKey] != nil);
    if (_tikTokSpringOwned && !geometryChanged && tikTokRunning) {
        return;
    }

    [self layoutDirectBadge];
    if (geometryChanged) {
        _atRestApplied = NO;
        _macroCapsuleFrame = rest;
        _layoutCapsuleFrame = rest;
    }
    if (_tikTokSpringOwned) {
        if (geometryChanged || !tikTokRunning) {
            [self applyTikTokContinuousPoseProgress:_dockFrame.progress velocity:0.0 deform:0.0 flex:0.0];
        }
        return;
    }
    [self applyCurrentDockPose];
}

- (void)layoutDirectBadge {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        NSInteger directSlot = [self visibleSlotIndexForTab:DKInsBottomTabDirect];
        if (!self->_badgeValue || directSlot == NSNotFound || self->_visibleTabs.count == 0) {
            self->_directBadgeLabel.hidden = YES;
            return;
        }
        self->_directBadgeLabel.hidden = NO;

        CGPoint directCenter = CGPointZero;
        if (self->_nativeTabBarReady && !CGRectIsEmpty(self->_nativePlatterInBar)) {
            CGFloat visCount = (CGFloat)self->_visibleTabs.count;
            CGFloat expectedSlot01 = ((CGFloat)directSlot + 0.5) / visCount;
            CGFloat tol = 0.55 / visCount;
            UIView *matchedBtn = nil;
            CGFloat bestDist = tol;
            NSUInteger btnCount = MIN(self->_nativeButtonSlotCount, self->_nativeTabButtons.count);
            for (NSUInteger i = 0; i < btnCount; i++) {
                UIView *cand = self->_nativeTabButtons[i];
                if (!cand.superview || CGRectIsEmpty(cand.bounds)) continue;
                CGFloat dist = fabs(self->_nativeButtonSlots[i] - expectedSlot01);
                if (dist <= bestDist) {
                    bestDist = dist;
                    matchedBtn = cand;
                }
            }
            if (matchedBtn) {
                directCenter = [matchedBtn.superview convertPoint:matchedBtn.center toView:self->_nativeTabBar];
            } else {
                directCenter = CGPointMake(CGRectGetMinX(self->_nativePlatterInBar) + CGRectGetWidth(self->_nativePlatterInBar) * expectedSlot01,
                                           CGRectGetMidY(self->_nativePlatterInBar));
            }
            if (self->_directBadgeLabel.superview != self->_nativeTabBar) {
                [self->_nativeTabBar addSubview:self->_directBadgeLabel];
            }
            [self->_nativeTabBar bringSubviewToFront:self->_directBadgeLabel];
        } else {
            CGRect directFrame = self->_buttons[DKInsBottomTabDirect].frame;
            directCenter = CGPointMake(CGRectGetMidX(directFrame), CGRectGetMidY(directFrame));
            if (self->_directBadgeLabel.superview != self->_capsuleContainer) {
                [self->_capsuleContainer addSubview:self->_directBadgeLabel];
            }
            [self->_capsuleContainer bringSubviewToFront:self->_directBadgeLabel];
        }

        [self->_directBadgeLabel.layer removeAnimationForKey:@"position"];
        [self->_directBadgeLabel.layer removeAnimationForKey:@"bounds"];
        if (self->_badgeValue.length == 0) {
            CGFloat dot = 8.0;
            self->_directBadgeLabel.text = @"";
            self->_directBadgeLabel.bounds = CGRectMake(0.0, 0.0, dot, dot);
            self->_directBadgeLabel.center = CGPointMake(directCenter.x + 7.0 + dot * 0.5,
                                                         directCenter.y - 14.0 + dot * 0.5);
            self->_directBadgeLabel.layer.cornerRadius = dot * 0.5;
        } else {
            self->_directBadgeLabel.text = self->_badgeValue;
            CGSize sz = [self->_directBadgeLabel sizeThatFits:CGSizeMake(40.0, 17.0)];
            CGFloat bh = 17.0;
            CGFloat bw = MAX(bh, ceil(sz.width) + 8.0);
            self->_directBadgeLabel.bounds = CGRectMake(0.0, 0.0, bw, bh);
            self->_directBadgeLabel.center = CGPointMake(directCenter.x + 5.0 + bw * 0.5,
                                                         directCenter.y - 16.0 + bh * 0.5);
            self->_directBadgeLabel.layer.cornerRadius = bh * 0.5;
        }
    }];
    [CATransaction commit];
}

- (void)setSelectedTab:(DKInsBottomTab)selectedTab animated:(BOOL)animated {
    if (selectedTab < DKInsBottomTabHome || selectedTab > DKInsBottomTabProfile) return;
    DKInsBottomTab prevTab = _selectedTab;
    BOOL changed = (prevTab != selectedTab);
    _selectedTab = selectedTab;

    if (_nativeTabHost) {
        NSInteger slot = [self visibleSlotIndexForTab:selectedTab];
        if (slot != NSNotFound && (NSUInteger)slot < _nativeTabHost.viewControllers.count
            && _nativeTabHost.selectedIndex != (NSUInteger)slot) {
            _nativeTabHost.selectedIndex = (NSUInteger)slot;
        }
    } else if (_nativeTabBar && (NSUInteger)selectedTab < _nativeItems.count) {
        UITabBarItem *targetItem = ([self visibleSlotIndexForTab:selectedTab] != NSNotFound)
            ? _nativeItems[selectedTab] : nil;
        if (_nativeTabBar.selectedItem != targetItem) {
            _nativeTabBar.selectedItem = targetItem;
        }
    }

    if (changed) [self refreshButtonImages];

    if (!changed || (_nativeTabBarReady)) return;

    CGRect targetPill = [self pillFrameForTab:selectedTab inCapsuleSize:_capsuleContainer.bounds.size];
    if (CGRectIsEmpty(targetPill)) {
        _selectionPill.hidden = YES;
        return;
    }
    _selectionPill.hidden = NO;

    if (animated && !DKInsReduceMotionEnabled()) {
        // 参考 Liquid Glass (GlassLens) 单一语义切栏：仅透镜高阻尼顺滑滑移并伴随克制光学微胀，去除多余扫光与图标回弹。
        CGPoint targetCenter = CGPointMake(CGRectGetMidX(targetPill), CGRectGetMidY(targetPill));

        UIViewAnimationOptions options = UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction;
        void (^move)(void) = ^{
            self->_selectionPill.transform = CGAffineTransformIdentity;
            self->_selectionPill.bounds = CGRectMake(0.0, 0.0, targetPill.size.width, targetPill.size.height);
            self->_selectionPill.center = targetCenter;
            self->_selectionPill.layer.cornerRadius = targetPill.size.height * 0.5;
        };
        if (_dockFrame.physicsDisabled) {
            [UIView animateWithDuration:0.28 delay:0 options:options | UIViewAnimationOptionCurveEaseOut
                             animations:move completion:nil];
            return;
        }
        CAKeyframeAnimation *swell = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
        swell.values = @[ @1.00, @1.045, @1.00 ];
        swell.keyTimes = @[ @0.00, @0.38, @1.00 ];
        swell.duration = 0.28;
        swell.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.18f :0.94f :0.30f :1.0f];
        DKRefreshRateConfigureAnimation(swell, nil);
        [_selectionPill.layer removeAnimationForKey:@"dk.insGlassLensSwell"];
        [_selectionPill.layer addAnimation:swell forKey:@"dk.insGlassLensSwell"];

        [UIView animateWithDuration:0.30 delay:0.0 usingSpringWithDamping:0.92 initialSpringVelocity:0.26
                            options:options animations:move completion:nil];
    } else {
        _selectionPill.transform = CGAffineTransformIdentity;
        _selectionPill.bounds = CGRectMake(0.0, 0.0, targetPill.size.width, targetPill.size.height);
        _selectionPill.center = CGPointMake(CGRectGetMidX(targetPill), CGRectGetMidY(targetPill));
        _selectionPill.layer.cornerRadius = targetPill.size.height * 0.5;
    }
}

- (void)syncDirectBadgeForTikTokState {
    if (!_directBadgeLabel || _directBadgeLabel.hidden) return;
    CGRect rest = [self restCapsuleFrame];
    if (CGRectIsEmpty(rest)) return;
    double p = _tikTokCompactState ? 1.0 : 0.0;
    DKTikTokNativePose pose = DKTikTokSolveNativePose(
        p, rest.size.width, rest.size.height, rest.size.width * kDKTikTokCompactScaleX,
        0.0, 0.0, _showLabels ? 1 : 0, _hideBadgeWhenCompact ? 1 : 0);
    CALayer *badgeLayer = _directBadgeLabel.layer;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (![badgeLayer animationForKey:kDKInsTikTokBadgeTfAnimKey]) {
        CATransform3D badgeT = CATransform3DMakeScale((CGFloat)pose.iconCounterX, (CGFloat)pose.iconCounterY, 1.0);
        badgeLayer.transform = badgeT;
    }
    if (![badgeLayer animationForKey:kDKInsTikTokBadgeOpAnimKey]) {
        badgeLayer.opacity = (float)pose.badgeAlpha;
    }
    [CATransaction commit];
}

- (void)setHideBadgeWhenCompact:(BOOL)hideBadgeWhenCompact {
    if (_hideBadgeWhenCompact == hideBadgeWhenCompact) return;
    _hideBadgeWhenCompact = hideBadgeWhenCompact;
    _atRestApplied = NO;
    if (_tikTokSpringOwned) {
        [self syncDirectBadgeForTikTokState];
        return;
    }
    [self applyCurrentDockPose];
}

- (void)setDirectBadgeValue:(NSString *)badgeValue {
    if (_badgeValue == badgeValue || [_badgeValue isEqualToString:badgeValue]) return;
    _badgeValue = [badgeValue copy];
    [self layoutDirectBadge];
    _atRestApplied = NO;
    if (_tikTokSpringOwned) {
        [self syncDirectBadgeForTikTokState];
        return;
    }
    [self applyCurrentDockPose];
}

- (void)stopTikTokPropertyAnimator {
    _tikTokAnimGen++;
    if (_tikTokBarAnimator) {
        UIViewPropertyAnimator *anim = _tikTokBarAnimator;
        _tikTokBarAnimator = nil;
        if (anim.state != UIViewAnimatingStateInactive) {
            [anim stopAnimation:YES];
            if (anim.state == UIViewAnimatingStateStopped) {
                [anim finishAnimationAtPosition:UIViewAnimatingPositionCurrent];
            }
        }
    }
}

- (void)clearTikTokSpringAnimations {
    _tikTokSpringOwned = NO;
    [self stopTikTokPropertyAnimator];
    [_nativeTabBar.layer removeAnimationForKey:kDKInsTikTokBarAnimKey];
    [_capsuleContainer.layer removeAnimationForKey:kDKInsTikTokBarAnimKey];
    for (NSUInteger i = 0; i < _nativeTabButtons.count; i++) {
        [_nativeTabButtons[i].layer removeAnimationForKey:kDKInsTikTokBtnAnimKey];
        if (i < 16 && _nativeButtonCaptions[i]) {
            [_nativeButtonCaptions[i].layer removeAnimationForKey:kDKInsTikTokCapOpAnimKey];
            [_nativeButtonCaptions[i].layer removeAnimationForKey:kDKInsTikTokCapTfAnimKey];
        }
    }
    for (NSUInteger i = 0; i < _buttons.count; i++) {
        [_buttons[i].layer removeAnimationForKey:kDKInsTikTokBtnAnimKey];
        if (i < 8 && _fallbackButtonCaptions[i]) {
            [_fallbackButtonCaptions[i].layer removeAnimationForKey:kDKInsTikTokCapOpAnimKey];
            [_fallbackButtonCaptions[i].layer removeAnimationForKey:kDKInsTikTokCapTfAnimKey];
        }
    }
    if (_directBadgeLabel) {
        [_directBadgeLabel.layer removeAnimationForKey:kDKInsTikTokBadgeTfAnimKey];
        [_directBadgeLabel.layer removeAnimationForKey:kDKInsTikTokBadgeOpAnimKey];
    }
}

- (void)applyTikTokSpringCompact:(BOOL)compact
                    fromProgress:(double)fromProgress
                 initialVelocity:(double)initialVelocity
                          omega0:(double)omega0
                            zeta:(double)zeta
                        duration:(double)duration
                        animated:(BOOL)animated {
    DKTikTokSpringState synth;
    DKTikTokSpringReset(&synth, compact ? 1 : 0);
    synth.x0 = isfinite(fromProgress) ? DKTikTokClamp(fromProgress, -0.10, 1.10) : (compact ? 1.0 : 0.0);
    synth.goal = compact ? 1.0 : 0.0;
    synth.v0 = initialVelocity * (synth.goal - synth.x0);
    synth.omega0 = (isfinite(omega0) && omega0 > 1.0) ? omega0 : kDKTikTokSpringOmega0;
    synth.zeta = isfinite(zeta) ? DKTikTokClamp(zeta, 0.35, 1.0) : kDKTikTokSpringZeta;
    synth.settlingDuration = duration;
    synth.animating = animated ? 1 : 0;
    [self applyTikTokSpringState:&synth duration:duration animated:animated];
}

- (double)normalizedCenterDistForSlot:(NSUInteger)index count:(NSUInteger)count {
    if (count <= 1) return 0.0;
    double mid = 0.5 * (double)(count - 1);
    return mid > 1e-4 ? DKTikTokClamp(fabs((double)index - mid) / mid, 0.0, 1.0) : 0.0;
}

- (void)applyTikTokContinuousPoseProgress:(double)progress
                                 velocity:(double)velocity
                                   deform:(double)deform
                                     flex:(double)flex {
    CGRect rest = [self restCapsuleFrame];
    if (CGRectIsEmpty(rest)) return;

    BOOL useNative = _nativeTabBarReady && !_appleNativeMinimize;
    DKTikTokNativePose pose = DKTikTokSolveContinuousPose(
        progress, velocity, deform, flex,
        rest.size.width, rest.size.height, rest.size.width * kDKTikTokCompactScaleX,
        0.0, 0.0, _showLabels ? 1 : 0, _hideBadgeWhenCompact ? 1 : 0);

    CGFloat restVisW = (useNative && CGRectGetWidth(_nativePlatterInBar) > 10.0)
        ? (CGRectGetWidth(_nativePlatterInBar) * _nativeBaseScaleX) : rest.size.width;
    CGFloat restVisH = (useNative && CGRectGetHeight(_nativePlatterInBar) > 10.0)
        ? (CGRectGetHeight(_nativePlatterInBar) * _nativeBaseScaleY) : rest.size.height;
    CGFloat curW = restVisW * (CGFloat)pose.scaleX;
    CGFloat curH = restVisH * (CGFloat)pose.scaleY;
    CGFloat midX = CGRectGetMidX(rest);
    CGFloat midY = CGRectGetMidY(rest);
    CGRect layoutCap = CGRectMake(midX - curW * 0.5, midY - curH * 0.5, curW, curH);
    CGRect curCap = CGRectMake(midX - curW * 0.5, midY + (CGFloat)pose.liftY - curH * 0.5, curW, curH);

    _layoutCapsuleFrame = layoutCap;
    _macroCapsuleFrame = curCap;
    _siriaiMode = NO;
    _tikTokCompactState = (progress >= 0.5);
    _atRestApplied = NO;
    _dockFrame.progress = DKTikTokClamp(progress, -0.08, 1.08);
    _dockFrame.settled = (fabs(velocity) < 1e-4 && fabs(deform) < 1e-4 && fabs(flex) < 1e-4) ? 1 : 0;

    if (_tikTokBarAnimator != nil
        || [(_nativeTabBarReady ? _nativeTabBar.layer : _capsuleContainer.layer) animationForKey:kDKInsTikTokBarAnimKey] != nil) {
        [self clearTikTokSpringAnimations];
    }
    _tikTokSpringOwned = YES;

    CATransform3D btnT = CATransform3DMakeScale((CGFloat)pose.iconCounterX, (CGFloat)pose.iconCounterY, 1.0);
    btnT.m42 = (CGFloat)pose.iconOffsetY;
    CATransform3D capT = CATransform3DMakeScale((CGFloat)pose.captionScale, (CGFloat)pose.captionScale, 1.0);
    capT.m42 = (CGFloat)pose.captionLocalY;
    float capOp = (float)pose.captionAlpha;
    if (capOp <= 0.002f) capOp = 0.0f;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    if (_siriaiLineLayer.opacity != 0.0f) _siriaiLineLayer.opacity = 0.0f;

    if (useNative) {
        CALayer *barLayer = _nativeTabBar.layer;
        if (!_nativeTabBar.userInteractionEnabled) _nativeTabBar.userInteractionEnabled = YES;
        if (barLayer.opacity != 1.0f) barLayer.opacity = 1.0f;
        if (_nativePlatter && _nativePlatter.layer.opacity != 1.0f) _nativePlatter.layer.opacity = 1.0f;
        for (UIView *hv in _nativeHighlightViews) {
            if (hv.layer.opacity != 1.0f) hv.layer.opacity = 1.0f;
        }
        if (_nativeLensCarrier && _nativeLensCarrier.opacity != 1.0f) _nativeLensCarrier.opacity = 1.0f;
        DKInsDockSetMaterialTransform(&_nativeShellPose, nil, CATransform3DIdentity);
        DKInsDockSetMaterialTransform(&_nativeLensPose, nil, CATransform3DIdentity);
        CGPoint pos = barLayer.position;
        if (fabs(pos.x - _nativeHostAtRest.x) > 0.005 || fabs(pos.y - _nativeHostAtRest.y) > 0.005) {
            barLayer.position = _nativeHostAtRest;
            pos = _nativeHostAtRest;
        }
        CGFloat barMidX = CGRectGetMidX(_nativeTabBar.bounds);
        CGFloat barMidY = CGRectGetMidY(_nativeTabBar.bounds);
        CGFloat platterMidX = CGRectGetMidX(_nativePlatterInBar);
        CGFloat platterMidY = CGRectGetMidY(_nativePlatterInBar);
        CGFloat sx = _nativeBaseScaleX * (CGFloat)pose.scaleX;
        CGFloat sy = _nativeBaseScaleY * (CGFloat)pose.scaleY;
        CGPoint barC = CGPointMake(midX + (barMidX - platterMidX) * sx,
                                   midY + (CGFloat)pose.liftY + (barMidY - platterMidY) * sy);
        barLayer.transform = CATransform3DMakeAffineTransform(
            CGAffineTransformMake(sx, 0.0, 0.0, sy, barC.x - pos.x, barC.y - pos.y));
        for (NSUInteger i = 0; i < _nativeTabButtons.count; i++) {
            CALayer *btnLayer = _nativeTabButtons[i].layer;
            if (btnLayer.opacity != 1.0f) btnLayer.opacity = 1.0f;
            btnLayer.sublayerTransform = btnT;
            UILabel *cap = (_showLabels && i < 16) ? _nativeButtonCaptions[i] : nil;
            if (cap) {
                if (cap.hidden) cap.hidden = NO;
                cap.layer.opacity = capOp;
                cap.layer.transform = capT;
            }
        }
    } else {
        CALayer *capLayerHost = _capsuleContainer.layer;
        if (!_capsuleContainer.userInteractionEnabled) _capsuleContainer.userInteractionEnabled = YES;
        if (capLayerHost.opacity != 1.0f) capLayerHost.opacity = 1.0f;
        CGPoint restCenter = CGPointMake(midX, midY);
        if (fabs(capLayerHost.position.x - restCenter.x) > 0.005 || fabs(capLayerHost.position.y - restCenter.y) > 0.005) {
            capLayerHost.position = restCenter;
        }
        CATransform3D hostT = CATransform3DMakeScale((CGFloat)pose.scaleX, (CGFloat)pose.scaleY, 1.0);
        hostT.m42 = (CGFloat)pose.liftY;
        capLayerHost.transform = hostT;
        for (NSUInteger i = 0; i < _buttons.count; i++) {
            CALayer *btnLayer = _buttons[i].layer;
            if (btnLayer.opacity != 1.0f) btnLayer.opacity = 1.0f;
            btnLayer.sublayerTransform = btnT;
            UILabel *cap = (_showLabels && i < 8) ? _fallbackButtonCaptions[i] : nil;
            if (cap) {
                if (cap.hidden) cap.hidden = NO;
                cap.layer.opacity = capOp;
                cap.layer.transform = capT;
            }
        }
    }
    if (_directBadgeLabel && !_directBadgeLabel.hidden) {
        _directBadgeLabel.layer.transform = CATransform3DMakeScale((CGFloat)pose.iconCounterX, (CGFloat)pose.iconCounterY, 1.0);
        _directBadgeLabel.layer.opacity = (float)pose.badgeAlpha;
    }
    [CATransaction commit];
}

- (void)applyTikTokLivePoseProgress:(double)progress
                             deform:(double)deform
                          expanding:(BOOL)expanding {
    CGRect rest = [self restCapsuleFrame];
    if (CGRectIsEmpty(rest)) return;

    BOOL useNative = _nativeTabBarReady;
    DKTikTokNativePose pose = DKTikTokSolveLiquidPose(
        progress, 0.0, deform, expanding ? 1 : 0,
        rest.size.width, rest.size.height, rest.size.width * kDKTikTokCompactScaleX,
        0.0, 0.0, _showLabels ? 1 : 0, _hideBadgeWhenCompact ? 1 : 0);

    CGFloat restVisW = (useNative && CGRectGetWidth(_nativePlatterInBar) > 10.0)
        ? (CGRectGetWidth(_nativePlatterInBar) * _nativeBaseScaleX) : rest.size.width;
    CGFloat restVisH = (useNative && CGRectGetHeight(_nativePlatterInBar) > 10.0)
        ? (CGRectGetHeight(_nativePlatterInBar) * _nativeBaseScaleY) : rest.size.height;
    CGFloat curW = restVisW * (CGFloat)pose.scaleX;
    CGFloat curH = restVisH * (CGFloat)pose.scaleY;
    CGFloat midX = CGRectGetMidX(rest);
    CGFloat midY = CGRectGetMidY(rest);
    CGRect curCap = CGRectMake(midX - curW * 0.5, midY + (CGFloat)pose.liftY - curH * 0.5, curW, curH);

    _layoutCapsuleFrame = curCap;
    _macroCapsuleFrame = curCap;
    _siriaiMode = NO;
    _tikTokSpringOwned = YES;
    _atRestApplied = NO;
    _dockFrame.progress = DKTikTokClamp(progress, -0.10, 1.10);
    _dockFrame.settled = 0;

    CATransform3D btnT = CATransform3DMakeScale((CGFloat)pose.iconCounterX, (CGFloat)pose.iconCounterY, 1.0);
    btnT.m42 = (CGFloat)pose.iconOffsetY;
    CATransform3D capT = CATransform3DMakeScale((CGFloat)pose.captionScale, (CGFloat)pose.captionScale, 1.0);
    capT.m42 = (CGFloat)pose.captionLocalY;
    float capOp = (float)pose.captionAlpha;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self clearTikTokSpringAnimations];
    _tikTokSpringOwned = YES;

    if (_siriaiLineLayer.opacity != 0.0f) _siriaiLineLayer.opacity = 0.0f;

    if (useNative) {
        CALayer *barLayer = _nativeTabBar.layer;
        if (!_nativeTabBar.userInteractionEnabled) _nativeTabBar.userInteractionEnabled = YES;
        if (barLayer.opacity != 1.0f) barLayer.opacity = 1.0f;
        DKInsDockSetMaterialTransform(&_nativeShellPose, nil, CATransform3DIdentity);
        DKInsDockSetMaterialTransform(&_nativeLensPose, nil, CATransform3DIdentity);
        CGPoint pos = barLayer.position;
        if (fabs(pos.x - _nativeHostAtRest.x) > 0.005 || fabs(pos.y - _nativeHostAtRest.y) > 0.005) {
            barLayer.position = _nativeHostAtRest;
            pos = _nativeHostAtRest;
        }
        CGFloat barMidX = CGRectGetMidX(_nativeTabBar.bounds);
        CGFloat barMidY = CGRectGetMidY(_nativeTabBar.bounds);
        CGFloat platterMidX = CGRectGetMidX(_nativePlatterInBar);
        CGFloat platterMidY = CGRectGetMidY(_nativePlatterInBar);
        CGFloat sx = _nativeBaseScaleX * (CGFloat)pose.scaleX;
        CGFloat sy = _nativeBaseScaleY * (CGFloat)pose.scaleY;
        CGPoint barC = CGPointMake(midX + (barMidX - platterMidX) * sx,
                                   midY + (CGFloat)pose.liftY + (barMidY - platterMidY) * sy);
        barLayer.transform = CATransform3DMakeAffineTransform(
            CGAffineTransformMake(sx, 0.0, 0.0, sy, barC.x - pos.x, barC.y - pos.y));
        for (NSUInteger i = 0; i < _nativeTabButtons.count; i++) {
            CALayer *btnLayer = _nativeTabButtons[i].layer;
            btnLayer.sublayerTransform = btnT;
            UILabel *cap = (_showLabels && i < 16) ? _nativeButtonCaptions[i] : nil;
            if (cap) {
                cap.layer.opacity = capOp;
                cap.layer.transform = capT;
            }
        }
    } else {
        CALayer *capLayerHost = _capsuleContainer.layer;
        if (!_capsuleContainer.userInteractionEnabled) _capsuleContainer.userInteractionEnabled = YES;
        if (capLayerHost.opacity != 1.0f) capLayerHost.opacity = 1.0f;
        CGPoint restCenter = CGPointMake(midX, midY);
        if (fabs(capLayerHost.position.x - restCenter.x) > 0.005 || fabs(capLayerHost.position.y - restCenter.y) > 0.005) {
            capLayerHost.position = restCenter;
        }
        CATransform3D hostT = CATransform3DMakeScale((CGFloat)pose.scaleX, (CGFloat)pose.scaleY, 1.0);
        hostT.m42 = (CGFloat)pose.liftY;
        capLayerHost.transform = hostT;
        for (NSUInteger i = 0; i < _buttons.count; i++) {
            CALayer *btnLayer = _buttons[i].layer;
            btnLayer.sublayerTransform = btnT;
            UILabel *cap = (_showLabels && i < 8) ? _fallbackButtonCaptions[i] : nil;
            if (cap) {
                cap.layer.opacity = capOp;
                cap.layer.transform = capT;
            }
        }
    }
    if (_directBadgeLabel && !_directBadgeLabel.hidden) {
        _directBadgeLabel.layer.transform = CATransform3DMakeScale((CGFloat)pose.iconCounterX, (CGFloat)pose.iconCounterY, 1.0);
        _directBadgeLabel.layer.opacity = (float)pose.badgeAlpha;
    }
    [CATransaction commit];
    DKDiagnosticPulseFrameTrace(0.25, @"ins_dock_live_deform");
}

- (void)applyTikTokSpringState:(const void *)springStatePtr
                      duration:(double)duration
                      animated:(BOOL)animated {
    if (!springStatePtr) return;
    const DKTikTokSpringState *state = (const DKTikTokSpringState *)springStatePtr;
    CGRect rest = [self restCapsuleFrame];
    if (CGRectIsEmpty(rest)) return;

    BOOL compact = (state->compact != 0);
    double toP = state->goal;
    double fromP = isfinite(state->x0) ? DKTikTokClamp(state->x0, -0.10, 1.10) : toP;
    double fromDeform = isfinite(state->deform0) ? DKTikTokClamp(state->deform0, -1.0, 1.0) : 0.0;
    double omega0 = (isfinite(state->omega0) && state->omega0 > 1.0) ? state->omega0 : kDKTikTokSpringOmega0;
    double zeta = isfinite(state->zeta) ? DKTikTokClamp(state->zeta, 0.35, 1.0) : kDKTikTokSpringZeta;
    double initVel = DKTikTokResolveSpringInitialVelocity(state, 0.0);
    BOOL useNative = _nativeTabBarReady;
    BOOL doAnim = animated && !DKInsReduceMotionEnabled() && self.window != nil && omega0 > 1.0 && duration > 0.01;

    DKTikTokNativePose fromPose = DKTikTokSolveLiquidPose(
        fromP, state->v0, fromDeform, state->expanding,
        rest.size.width, rest.size.height, rest.size.width * kDKTikTokCompactScaleX,
        0.0, 0.0, _showLabels ? 1 : 0, _hideBadgeWhenCompact ? 1 : 0);
    DKTikTokNativePose toPose = DKTikTokSolveLiquidPose(
        toP, 0.0, 0.0, state->expanding,
        rest.size.width, rest.size.height, rest.size.width * kDKTikTokCompactScaleX,
        0.0, 0.0, _showLabels ? 1 : 0, _hideBadgeWhenCompact ? 1 : 0);

    CGFloat restVisW = (useNative && CGRectGetWidth(_nativePlatterInBar) > 10.0)
        ? (CGRectGetWidth(_nativePlatterInBar) * _nativeBaseScaleX) : rest.size.width;
    CGFloat restVisH = (useNative && CGRectGetHeight(_nativePlatterInBar) > 10.0)
        ? (CGRectGetHeight(_nativePlatterInBar) * _nativeBaseScaleY) : rest.size.height;
    CGFloat targetW = restVisW * (CGFloat)toPose.scaleX;
    CGFloat targetH = restVisH * (CGFloat)toPose.scaleY;
    CGFloat midX = CGRectGetMidX(rest);
    CGFloat midY = CGRectGetMidY(rest);
    CGRect targetCap = CGRectMake(midX - targetW * 0.5, midY - targetH * 0.5, targetW, targetH);

    _layoutCapsuleFrame = targetCap;
    _macroCapsuleFrame = targetCap;
    _siriaiMode = NO;
    _tikTokCompactState = compact;
    _atRestApplied = NO;
    _dockFrame.progress = toP;
    _dockFrame.settled = 1;
    _dockFrame.shellX = 0.0;
    _dockFrame.shellY = 0.0;

    // 驱动权严格互斥：进入原生 UIViewPropertyAnimator + CASpringAnimation 前彻底停止旧动画器与图层动画。
    [self clearTikTokSpringAnimations];
    _tikTokSpringOwned = YES;

    UIScreen *screen = self.window.windowScene.screen;
    NSUInteger btnCount = useNative ? _nativeTabButtons.count : _buttons.count;
    if (btnCount > 16) btnCount = 16;
    NSUInteger visibleSlotCount = _visibleTabs.count > 0 ? _visibleTabs.count : MAX((NSUInteger)1, btnCount);
    double slotDist[16] = {0};
    for (NSUInteger i = 0; i < btnCount; i++) {
        if (useNative && i < _nativeButtonSlotCount) {
            slotDist[i] = DKTikTokClamp(fabs((double)_nativeButtonSlots[i] - 0.5) * 2.0, 0.0, 1.0);
        } else {
            slotDist[i] = [self normalizedCenterDistForSlot:i count:visibleSlotCount];
        }
    }

    BOOL hasBadge = (_directBadgeLabel && !_directBadgeLabel.hidden);
    CGFloat barMidX = useNative ? CGRectGetMidX(_nativeTabBar.bounds) : 0.0;
    CGFloat barMidY = useNative ? CGRectGetMidY(_nativeTabBar.bounds) : 0.0;
    CGFloat platterMidX = useNative ? CGRectGetMidX(_nativePlatterInBar) : 0.0;
    CGFloat platterMidY = useNative ? CGRectGetMidY(_nativePlatterInBar) : 0.0;

    CGAffineTransform fromHostAffine = CGAffineTransformIdentity;
    CGAffineTransform toHostAffine = CGAffineTransformIdentity;
    if (useNative) {
        CGPoint barPos = _nativeTabBar.layer.position;
        if (fabs(barPos.x - _nativeHostAtRest.x) > 0.005 || fabs(barPos.y - _nativeHostAtRest.y) > 0.005) {
            barPos = _nativeHostAtRest;
        }
        CGFloat fromSx = _nativeBaseScaleX * (CGFloat)fromPose.scaleX;
        CGFloat fromSy = _nativeBaseScaleY * (CGFloat)fromPose.scaleY;
        CGPoint fromBarC = CGPointMake(midX + (barMidX - platterMidX) * fromSx,
                                       midY + (CGFloat)fromPose.liftY + (barMidY - platterMidY) * fromSy);
        fromHostAffine = CGAffineTransformMake(fromSx, 0.0, 0.0, fromSy,
                                               fromBarC.x - barPos.x, fromBarC.y - barPos.y);

        CGFloat toSx = _nativeBaseScaleX * (CGFloat)toPose.scaleX;
        CGFloat toSy = _nativeBaseScaleY * (CGFloat)toPose.scaleY;
        CGPoint toBarC = CGPointMake(midX + (barMidX - platterMidX) * toSx,
                                     midY + (barMidY - platterMidY) * toSy);
        toHostAffine = CGAffineTransformMake(toSx, 0.0, 0.0, toSy,
                                             toBarC.x - barPos.x, toBarC.y - barPos.y);
    } else {
        fromHostAffine = CGAffineTransformMake((CGFloat)fromPose.scaleX, 0.0, 0.0, (CGFloat)fromPose.scaleY,
                                               0.0, (CGFloat)fromPose.liftY);
        toHostAffine = CGAffineTransformMake((CGFloat)toPose.scaleX, 0.0, 0.0, (CGFloat)toPose.scaleY,
                                             0.0, 0.0);
    }

    CATransform3D fromBtnT = CATransform3DMakeScale((CGFloat)fromPose.iconCounterX, (CGFloat)fromPose.iconCounterY, 1.0);
    fromBtnT.m42 = (CGFloat)fromPose.iconOffsetY;
    CATransform3D toBtnT = CATransform3DMakeScale((CGFloat)toPose.iconCounterX, (CGFloat)toPose.iconCounterY, 1.0);
    toBtnT.m42 = (CGFloat)toPose.iconOffsetY;

    CGAffineTransform fromCapAffine = CGAffineTransformMake((CGFloat)fromPose.captionScale, 0.0, 0.0,
                                                            (CGFloat)fromPose.captionScale, 0.0, (CGFloat)fromPose.captionLocalY);
    CGAffineTransform toCapAffine = CGAffineTransformMake((CGFloat)toPose.captionScale, 0.0, 0.0,
                                                          (CGFloat)toPose.captionScale, 0.0, (CGFloat)toPose.captionLocalY);
    CGFloat fromCapAlpha = (CGFloat)fromPose.captionAlpha;
    CGFloat toCapAlpha = (CGFloat)toPose.captionAlpha;

    CGAffineTransform fromBadgeAffine = CGAffineTransformMakeScale((CGFloat)fromPose.iconCounterX, (CGFloat)fromPose.iconCounterY);
    CGAffineTransform toBadgeAffine = CGAffineTransformMakeScale((CGFloat)toPose.iconCounterX, (CGFloat)toPose.iconCounterY);
    CGFloat fromBadgeAlpha = (CGFloat)fromPose.badgeAlpha;
    CGFloat toBadgeAlpha = (CGFloat)toPose.badgeAlpha;

    // 1. 在禁动画事务内建立精确起手帧（若 doAnim=NO 则直接写入终态）
    UIView *hostView = useNative ? (UIView *)_nativeTabBar : _capsuleContainer;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        if (self->_siriaiLineLayer.opacity != 0.0f) self->_siriaiLineLayer.opacity = 0.0f;
        if (useNative) {
            if (!self->_nativeTabBar.userInteractionEnabled) self->_nativeTabBar.userInteractionEnabled = YES;
            if (self->_nativeTabBar.layer.opacity != 1.0f) self->_nativeTabBar.layer.opacity = 1.0f;
            if (self->_nativePlatter && self->_nativePlatter.layer.opacity != 1.0f) self->_nativePlatter.layer.opacity = 1.0f;
            for (UIView *hv in self->_nativeHighlightViews) {
                if (hv.layer.opacity != 1.0f) hv.layer.opacity = 1.0f;
            }
            if (self->_nativeLensCarrier && self->_nativeLensCarrier.opacity != 1.0f) self->_nativeLensCarrier.opacity = 1.0f;
            DKInsDockSetMaterialTransform(&self->_nativeShellPose, nil, CATransform3DIdentity);
            DKInsDockSetMaterialTransform(&self->_nativeLensPose, nil, CATransform3DIdentity);
            if (fabs(self->_nativeTabBar.layer.position.x - self->_nativeHostAtRest.x) > 0.005
                || fabs(self->_nativeTabBar.layer.position.y - self->_nativeHostAtRest.y) > 0.005) {
                self->_nativeTabBar.layer.position = self->_nativeHostAtRest;
            }
        } else {
            if (!self->_capsuleContainer.userInteractionEnabled) self->_capsuleContainer.userInteractionEnabled = YES;
            if (self->_capsuleContainer.layer.opacity != 1.0f) self->_capsuleContainer.layer.opacity = 1.0f;
            if (!CATransform3DIsIdentity(self->_glassView.layer.sublayerTransform)) {
                self->_glassView.layer.sublayerTransform = CATransform3DIdentity;
            }
            if (!CATransform3DIsIdentity(self->_selectionPill.layer.sublayerTransform)) {
                self->_selectionPill.layer.sublayerTransform = CATransform3DIdentity;
            }
            CGPoint restCenter = CGPointMake(midX, midY);
            if (fabs(self->_capsuleContainer.layer.position.x - restCenter.x) > 0.005
                || fabs(self->_capsuleContainer.layer.position.y - restCenter.y) > 0.005) {
                self->_capsuleContainer.layer.position = restCenter;
            }
        }

        hostView.transform = doAnim ? fromHostAffine : toHostAffine;

        for (NSUInteger i = 0; i < btnCount; i++) {
            CALayer *btnLayer = useNative ? self->_nativeTabButtons[i].layer : self->_buttons[i].layer;
            if (btnLayer.opacity != 1.0f) btnLayer.opacity = 1.0f;
            btnLayer.sublayerTransform = toBtnT;
            UILabel *cap = self->_showLabels
                ? (useNative ? (i < 16 ? self->_nativeButtonCaptions[i] : nil)
                             : (i < 8 ? self->_fallbackButtonCaptions[i] : nil))
                : nil;
            if (cap) {
                cap.alpha = doAnim ? fromCapAlpha : toCapAlpha;
                cap.transform = doAnim ? fromCapAffine : toCapAffine;
            }
        }
        if (hasBadge) {
            self->_directBadgeLabel.transform = doAnim ? fromBadgeAffine : toBadgeAffine;
            self->_directBadgeLabel.alpha = doAnim ? fromBadgeAlpha : toBadgeAlpha;
        }
    }];

    // 2. 图层独占属性（按钮 sublayerTransform 1:1 图标反补偿 + 中心向外相位错落）由 CASpringAnimation 驱动，
    //    与 UIViewPropertyAnimator 操控的宿主/标题/角标 UIView 属性严格零重叠。
    if (doAnim) {
        BOOL allowStagger = (fabs(state->v0) < 1.5 && fabs(fromDeform) < 0.05);
        for (NSUInteger i = 0; i < btnCount; i++) {
            CALayer *btnLayer = useNative ? _nativeTabButtons[i].layer : _buttons[i].layer;
            double delay = allowStagger ? (kDKTikTokSlotStaggerMaxSec * slotDist[i]) : 0.0;
            CASpringAnimation *btnAnim = DKInsMakeTikTokSpring(
                @"sublayerTransform", [NSValue valueWithCATransform3D:fromBtnT], [NSValue valueWithCATransform3D:toBtnT],
                omega0, zeta, initVel, duration, delay, screen);
            [btnLayer addAnimation:btnAnim forKey:kDKInsTikTokBtnAnimKey];
        }
    }
    [CATransaction commit];

    // 3. 视图级属性（胶囊宿主 transform、标题 alpha/transform、角标 transform/alpha）由原生
    //    UIViewPropertyAnimator + UISpringTimingParameters 驱动，支持无缝打断与速度连续交接。
    if (doAnim) {
        CGFloat stiffness = (CGFloat)(omega0 * omega0);
        CGFloat damping = (CGFloat)(2.0 * zeta * omega0);
        CGFloat vel = (CGFloat)DKTikTokClamp(initVel, -14.0, 14.0);
        UISpringTimingParameters *timing = [[UISpringTimingParameters alloc] initWithMass:1.0
                                                                                stiffness:stiffness
                                                                                  damping:damping
                                                                          initialVelocity:CGVectorMake(vel, vel)];
        UIViewPropertyAnimator *animator = [[UIViewPropertyAnimator alloc] initWithDuration:0.0 timingParameters:timing];
        animator.interruptible = YES;
        animator.userInteractionEnabled = YES;
        NSUInteger gen = ++_tikTokAnimGen;
        __weak typeof(self) weakSelf = self;
        [animator addAnimations:^{
            DKInstagramDockView *s = weakSelf;
            if (!s) return;
            UIView *hv = useNative ? (UIView *)s->_nativeTabBar : s->_capsuleContainer;
            hv.transform = toHostAffine;
            for (NSUInteger i = 0; i < btnCount; i++) {
                UILabel *cap = s->_showLabels
                    ? (useNative ? (i < 16 ? s->_nativeButtonCaptions[i] : nil)
                                 : (i < 8 ? s->_fallbackButtonCaptions[i] : nil))
                    : nil;
                if (cap) {
                    cap.alpha = toCapAlpha;
                    cap.transform = toCapAffine;
                }
            }
            if (hasBadge && s->_directBadgeLabel && !s->_directBadgeLabel.hidden) {
                s->_directBadgeLabel.transform = toBadgeAffine;
                s->_directBadgeLabel.alpha = toBadgeAlpha;
            }
        }];
        [animator addCompletion:^(__unused UIViewAnimatingPosition finalPosition) {
            DKInstagramDockView *s = weakSelf;
            if (s && s->_tikTokAnimGen == gen) {
                s->_tikTokBarAnimator = nil;
            }
        }];
        _tikTokBarAnimator = animator;
        [animator startAnimation];
        DKDiagnosticPulseFrameTrace(DKTikTokClamp(duration, 0.16, 0.96) + 0.12,
                                    compact ? @"ins_dock_collapse_native_spring" : @"ins_dock_expand_native_spring");
    }
}

- (void)applyCollapseProgress:(CGFloat)progress siriai:(BOOL)siriai shellY:(CGFloat)shellY {
    DKDockFrame f = {0};
    f.progress = fmax(-0.08, fmin(1.08, (double)progress));
    f.shellY = (double)shellY;
    f.stretchX = 1.0;
    f.originX = f.originY = f.highlightX = 0.5;
    [self applyDockFrame:f siriai:siriai hideLine:NO];
}

- (void)applyDockFrame:(DKDockFrame)frame siriai:(BOOL)siriai hideLine:(BOOL)hideLine {
    _dockFrame = frame;
    _siriaiMode = siriai;
    _hideSiriaiLine = hideLine;
    _siriaiMaterialProgress = (siriai && frame.progress >= 0.99)
        ? (hideLine ? DKSiriaiHiddenProgress : DKSiriaiWhiteProgress) : 1.0;
    [self applyCurrentDockPose];
}

- (void)beginMotionWithAnchorProgress:(double)anchorProgress {
    double clamped = isfinite(anchorProgress) ? fmax(0.0, fmin(1.0, anchorProgress)) : 0.0;
    _motionAnchorProgress = clamped;
    _hasExplicitMotionAnchor = YES;
}

- (void)applyDockFrame:(DKDockFrame)frame siriai:(BOOL)siriai materialProgress:(double)materialProgress {
    if (frame.physicsDisabled && !_dockFrame.physicsDisabled) {
        [_selectionPill.layer removeAnimationForKey:@"dk.insGlassLensSwell"];
    }
    BOOL lineOnly = siriai && _siriaiMode && !_hideSiriaiLine &&
        frame.settled && _dockFrame.settled && frame.progress == 1. && _dockFrame.progress == 1. &&
        _siriaiMaterialProgress >= DKSiriaiWhiteProgress && materialProgress >= DKSiriaiWhiteProgress;
    _dockFrame = frame;
    _siriaiMode = siriai;
    _hideSiriaiLine = NO;
    _siriaiMaterialProgress = isfinite(materialProgress)
        ? fmax(1.0, fmin(DKSiriaiHiddenProgress, materialProgress)) : 1.0;
    if (lineOnly) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _siriaiLineLayer.opacity = 1. - DKSiriaiSmoothstep(DKSiriaiWhiteProgress, DKSiriaiHiddenProgress, _siriaiMaterialProgress);
        [CATransaction commit];
        return;
    }
    [self applyCurrentDockPose];
}

- (CGRect)layoutCapsuleFrameInSelf {
    return CGRectIsEmpty(_layoutCapsuleFrame) ? [self capsuleFrameInSelf] : _layoutCapsuleFrame;
}

- (void)applyIconChoreographySX:(CGFloat)sx
                             sy:(CGFloat)sy
                      iconScale:(CGFloat)iconScale
                      iconAlpha:(CGFloat)iconAlpha
                        caption:(DKInsCaptionPose)caption
                   reduceMotion:(BOOL)reduceMotion
                          frame:(DKDockFrame)f {
    CGFloat safeSx = MAX(0.05, sx);
    CGFloat safeSy = MAX(0.05, sy);
    CGFloat safeGlyph = MAX(0.05, iconScale);
    CGFloat counterX = safeGlyph / safeSx;
    CGFloat counterY = safeGlyph / safeSy;
    if (_nativeTabBarReady && _nativeTabButtons.count > 0) {
        NSUInteger count = _nativeTabButtons.count;
        CGFloat invSx = 1.0 / MAX(0.05, safeSx * _nativeBaseScaleX);
        CGFloat invSy = 1.0 / MAX(0.05, safeSy * _nativeBaseScaleY);
        for (NSUInteger i = 0; i < count; i++) {
            UIView *btn = _nativeTabButtons[i];
            CATransform3D t = CATransform3DMakeScale(counterX, counterY, 1.0);
            if (!reduceMotion) {
                double slot01 = (i < _nativeButtonSlotCount)
                    ? (double)_nativeButtonSlots[i]
                    : ((count > 1) ? ((double)i / (double)(count - 1)) : 0.5);
                double distWeight = 1.0 - 0.42 * fabs(slot01 - f.originX);
                CGFloat ix = (CGFloat)(f.iconLagX * distWeight * invSx);
                CGFloat iy = (CGFloat)(f.iconLagY * distWeight * invSy);
                t.m41 = MAX(-5.5, MIN(5.5, ix));
                t.m42 = MAX(-4.5, MIN(4.5, iy));
            }
            DKInsApplyButtonPose(btn, i < 16 ? _nativeButtonCaptions[i] : nil, t, iconAlpha, caption, _showLabels);
        }
        NSInteger directSlot = [self visibleSlotIndexForTab:DKInsBottomTabDirect];
        if (_directBadgeLabel && !_directBadgeLabel.hidden && directSlot != NSNotFound && _visibleTabs.count > 0) {
            CATransform3D badgeT = CATransform3DMakeScale(counterX, counterY, 1.0);
            if (!reduceMotion) {
                double slot01 = ((double)directSlot + 0.5) / (double)_visibleTabs.count;
                double distWeight = 1.0 - 0.42 * fabs(slot01 - f.originX);
                CGFloat bx = (CGFloat)(f.iconLagX * distWeight * invSx);
                CGFloat by = (CGFloat)(f.iconLagY * distWeight * invSy);
                badgeT.m41 = MAX(-5.5, MIN(5.5, bx));
                badgeT.m42 = MAX(-4.5, MIN(4.5, by));
            }
            if (!CATransform3DEqualToTransform(_directBadgeLabel.layer.transform, badgeT)) {
                _directBadgeLabel.layer.transform = badgeT;
            }
        }
        return;
    }

    NSUInteger btnCount = _buttons.count;
    for (NSUInteger i = 0; i < btnCount; i++) {
        UIButton *btn = _buttons[i];
        CATransform3D iconT = CATransform3DMakeScale(counterX, counterY, 1.0);
        if (!reduceMotion) {
            double slot01 = (btnCount > 1) ? ((double)i / (double)(btnCount - 1)) : 0.5;
            double distWeight = 1.0 - 0.42 * fabs(slot01 - f.originX);
            CGFloat ix = (CGFloat)(f.iconLagX * distWeight / MAX(0.25, safeSx));
            CGFloat iy = (CGFloat)(f.iconLagY * distWeight / MAX(0.25, safeSy));
            iconT.m41 = MAX(-5.5, MIN(5.5, ix));
            iconT.m42 = MAX(-4.5, MIN(4.5, iy));
        }
        DKInsApplyButtonPose(btn, i < 8 ? _fallbackButtonCaptions[i] : nil, iconT, iconAlpha, caption, _showLabels);
    }
    NSInteger directSlot = [self visibleSlotIndexForTab:DKInsBottomTabDirect];
    if (_directBadgeLabel && !_directBadgeLabel.hidden && directSlot != NSNotFound && _visibleTabs.count > 0) {
        CATransform3D badgeT = CATransform3DMakeScale(counterX, counterY, 1.0);
        if (!reduceMotion) {
            double slot01 = ((double)directSlot + 0.5) / (double)_visibleTabs.count;
            double distWeight = 1.0 - 0.42 * fabs(slot01 - f.originX);
            CGFloat bx = (CGFloat)(f.iconLagX * distWeight / MAX(0.25, safeSx));
            CGFloat by = (CGFloat)(f.iconLagY * distWeight / MAX(0.25, safeSy));
            badgeT.m41 = MAX(-5.5, MIN(5.5, bx));
            badgeT.m42 = MAX(-4.5, MIN(4.5, by));
        }
        if (!CATransform3DEqualToTransform(_directBadgeLabel.layer.transform, badgeT)) {
            _directBadgeLabel.layer.transform = badgeT;
        }
    }
}

- (void)applyCurrentDockPose {
    if (_appleNativeMinimize) {
        CGRect rest = [self restCapsuleFrame];
        if (!CGRectIsEmpty(rest)) {
            _siriaiLineLayer.opacity = 0.0f;
            CGFloat restVisW = (_nativeTabBarReady && CGRectGetWidth(_nativePlatterInBar) > 10.0)
                ? (CGRectGetWidth(_nativePlatterInBar) * _nativeBaseScaleX) : rest.size.width;
            CGFloat restVisH = (_nativeTabBarReady && CGRectGetHeight(_nativePlatterInBar) > 10.0)
                ? (CGRectGetHeight(_nativePlatterInBar) * _nativeBaseScaleY) : rest.size.height;
            _macroCapsuleFrame = CGRectMake(CGRectGetMidX(rest) - restVisW * 0.5,
                                            CGRectGetMidY(rest) - restVisH * 0.5,
                                            restVisW, restVisH);
            _layoutCapsuleFrame = _macroCapsuleFrame;
        }
        return;
    }
    if (_tikTokSpringOwned) {
        [self clearTikTokSpringAnimations];
    }
    CGRect rest = [self restCapsuleFrame];
    if (CGRectIsEmpty(rest)) return;

    DKDockFrame f = _dockFrame;
    double rawP = fmax(-0.08, fmin(1.08, f.progress));
    double p = fmax(0.0, fmin(1.0, rawP));
    double overtravel = rawP - p;

    BOOL atRest = (f.settled != 0
                   && fabs(rawP) <= 0.0004 && fabs(f.shellY) < 0.03 && fabs(f.shellX) < 0.03
                   && fabs(f.strain) < 0.003 && fabs(f.strainX) < 0.003
                   && fabs((f.stretchX > 0.5 ? f.stretchX : 1.0) - 1.0) < 0.001
                   && fabs(f.tiltAngle) < 0.0004
                   && fabs(f.iconLagX) < 0.03 && fabs(f.iconLagY) < 0.03
                   && fabs(f.pillLagX) < 0.03 && fabs(f.pillLagY) < 0.03
                   && f.highlight < 0.003);

    if (atRest && _atRestApplied) {
        return;
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    BOOL useNative = (_nativeTabBarReady);
    DKInsCaptionPose caption = {-6.8, 13.2, 1., 1.};
    if (atRest) {
        if (useNative) {
            CGAffineTransform baseT = (fabs(_nativeBaseScaleX - 1.0) <= 1e-4 && fabs(_nativeBaseScaleY - 1.0) <= 1e-4)
                ? CGAffineTransformIdentity
                : CGAffineTransformMakeScale(_nativeBaseScaleX, _nativeBaseScaleY);
            if (!CGAffineTransformEqualToTransform(_nativeTabBar.transform, baseT)) {
                _nativeTabBar.transform = baseT;
            }
            if (fabs(_nativeTabBar.center.x - _nativeHostAtRest.x) > 0.005
                || fabs(_nativeTabBar.center.y - _nativeHostAtRest.y) > 0.005) {
                _nativeTabBar.center = _nativeHostAtRest;
            }
            if (_nativeTabBar.layer.opacity != 1.0f) _nativeTabBar.layer.opacity = 1.0f;
            if (!_nativeTabBar.userInteractionEnabled) _nativeTabBar.userInteractionEnabled = YES;
            if (_nativePlatter && _nativePlatter.layer.opacity != 1.0f) _nativePlatter.layer.opacity = 1.0f;
            for (UIView *hv in _nativeHighlightViews) {
                if (hv.layer.opacity != 1.0f) hv.layer.opacity = 1.0f;
            }
            if (_nativeLensCarrier && _nativeLensCarrier.opacity != 1.0f) _nativeLensCarrier.opacity = 1.0f;
            if (_directBadgeLabel.layer.opacity != 1.0f) _directBadgeLabel.layer.opacity = 1.0f;
            if (!CATransform3DIsIdentity(_directBadgeLabel.layer.transform)) {
                _directBadgeLabel.layer.transform = CATransform3DIdentity;
            }
            DKInsDockSetMaterialTransform(&_nativeShellPose, nil, CATransform3DIdentity);
            DKInsDockSetMaterialTransform(&_nativeLensPose, nil, CATransform3DIdentity);
            for (NSUInteger i = 0; i < _nativeTabButtons.count; i++)
                DKInsApplyButtonPose(_nativeTabButtons[i], i < 16 ? _nativeButtonCaptions[i] : nil, CATransform3DIdentity, 1., caption, _showLabels);
        } else {
            _capsuleContainer.transform = CGAffineTransformIdentity;
            _capsuleContainer.layer.opacity = 1.0f;
            _capsuleContainer.userInteractionEnabled = YES;
            _glassView.layer.sublayerTransform = CATransform3DIdentity;
            _selectionPill.layer.sublayerTransform = CATransform3DIdentity;
            if (_directBadgeLabel.layer.opacity != 1.0f) _directBadgeLabel.layer.opacity = 1.0f;
            if (!CATransform3DIsIdentity(_directBadgeLabel.layer.transform)) {
                _directBadgeLabel.layer.transform = CATransform3DIdentity;
            }
            for (NSUInteger i = 0; i < _buttons.count; i++)
                DKInsApplyButtonPose(_buttons[i], i < 8 ? _fallbackButtonCaptions[i] : nil, CATransform3DIdentity, 1., caption, _showLabels);
        }
        _siriaiLineLayer.opacity = 0.0f;
        CGFloat restVisW = (useNative && CGRectGetWidth(_nativePlatterInBar) > 10.0)
            ? (CGRectGetWidth(_nativePlatterInBar) * _nativeBaseScaleX) : rest.size.width;
        CGFloat restVisH = (useNative && CGRectGetHeight(_nativePlatterInBar) > 10.0)
            ? (CGRectGetHeight(_nativePlatterInBar) * _nativeBaseScaleY) : rest.size.height;
        _macroCapsuleFrame = CGRectMake(CGRectGetMidX(rest) - restVisW * 0.5,
                                        CGRectGetMidY(rest) - restVisH * 0.5,
                                        restVisW, restVisH);
        _layoutCapsuleFrame = _macroCapsuleFrame;
        _motionAnchorProgress = 0.0;
        _hasExplicitMotionAnchor = NO;
        _atRestApplied = YES;
        [CATransaction commit];
        return;
    }
    if (!_hasExplicitMotionAnchor && (_atRestApplied || f.phase == DKDockContact || f.phase == DKDockRest)) {
        _motionAnchorProgress = (p >= 0.5) ? 1.0 : 0.0;
    }
    if (f.settled) {
        _hasExplicitMotionAnchor = NO;
        _motionAnchorProgress = (p >= 0.5) ? 1.0 : 0.0;
    }
    _atRestApplied = NO;

    // 1. 单调起手锚点微交互→宏观过渡交接：微幅原地拉扯（travel < 0.03）保持 100% Q 弹，跨态行程单调平滑收敛至 0，彻底消除近终点 0.78->1.0 / 0.22->0.0 二次脉冲微颤！
    BOOL reduceMotion = DKInsReduceMotionEnabled() || f.physicsDisabled;
    double travelFromAnchor = fabs(p - _motionAnchorProgress);
    double handoffU = DKDockLimit((travelFromAnchor - 0.025) / 0.22, 0.0, 1.0);
    double microHandoff = 1.0 - handoffU * handoffU * handoffU * (handoffU * (handoffU * 6.0 - 15.0) + 10.0);

    CGFloat bottomLimit = MAX(rest.size.height + 10.0, CGRectGetHeight(self.bounds) - CGRectGetMinY(rest));
    CGFloat glassAlpha = 1.0;
    CGFloat iconAlpha = 1.0;
    CGFloat iconScale = 1.0;
    CGFloat sx = 1.0, sy = 1.0, dx = 0.0, dy = 0.0;
    CGFloat layoutSx = 1.0, layoutSy = 1.0, layoutDy = 0.0;
    BOOL dockInteractive = YES;

    if (_siriaiMode) {
        double matP = isfinite(_siriaiMaterialProgress) ? _siriaiMaterialProgress : 1.0;
        DKSiriaiLiquidGeometry layoutShape = DKSiriaiLiquidShape(
            rest.size.width, rest.size.height, 0.0, 0.0, bottomLimit,
            p, matP, f.directionBlend, 0.0);
        layoutSx = (CGFloat)fmax(0.14, layoutShape.width / MAX(1.0, rest.size.width));
        layoutSy = (CGFloat)fmax(0.06, layoutShape.height / MAX(1.0, rest.size.height));
        layoutDy = (CGFloat)(layoutShape.centerY - rest.size.height * 0.5);

        double siriQ = reduceMotion ? 0.0 : DKDockLimit(f.strain * 0.048 * microHandoff, -0.054, 0.054);
        CGFloat siriQScaleY = (CGFloat)(1.0 + siriQ);
        CGFloat siriQScaleX = (CGFloat)(1.0 - siriQ * 0.52);

        // Tension changes only luminousSheen, which INS does not draw.
        DKSiriaiLiquidGeometry sShape = layoutShape;
        DKSiriaiLiquidApplyRebound(&sShape, reduceMotion ? 0.0 : overtravel, rest.size.width, 0.0, bottomLimit);
        sx = (CGFloat)fmax(0.14, (sShape.width / MAX(1.0, rest.size.width)) * siriQScaleX);
        sy = (CGFloat)fmax(0.06, (sShape.height / MAX(1.0, rest.size.height)) * siriQScaleY);
        CGFloat lateralWeight = (CGFloat)fmax(0.0, 1.0 - p * 0.85);
        CGFloat glassFrac = (CGFloat)fmax(0.0, fmin(1.0, (sShape.height - 4.0) / 16.0));
        dx = (CGFloat)(f.shellX * lateralWeight);
        dy = (CGFloat)((sShape.centerY - rest.size.height * 0.5) + f.shellY * glassFrac * microHandoff);
        glassAlpha = (CGFloat)fmax(0.0, fmin(1.0, sShape.glassAlpha));
        iconAlpha = (CGFloat)fmax(0.0, fmin(1.0, sShape.iconAlpha));
        iconScale = (CGFloat)fmax(0.55, fmin(1.10, sShape.iconScale));
        caption = (DKInsCaptionPose){sShape.iconOffsetY, sShape.captionOffsetY, sShape.captionScale, sShape.captionAlpha};
        dockInteractive = (p < 0.55);

        CGFloat lineW = (CGFloat)fmax(64.0, sShape.width);
        CGFloat lineH = (CGFloat)fmax(3.5, fmin(5.0, sShape.height));
        float lineOp = _hideSiriaiLine ? 0.f : (float)(sShape.whiteAmount * sShape.surfaceAlpha);
        if (lineOp > 0.f || f.settled) {
            CGRect bounds = CGRectMake(0., 0., lineW, lineH);
            CGPoint center = CGPointMake(CGRectGetMidX(rest) + dx * .35, CGRectGetMinY(rest) + sShape.centerY);
            if (!CGRectEqualToRect(_siriaiLineLayer.bounds, bounds)) _siriaiLineLayer.bounds = bounds;
            if (!CGPointEqualToPoint(_siriaiLineLayer.position, center)) _siriaiLineLayer.position = center;
            if (_siriaiLineLayer.cornerRadius != lineH * .5) _siriaiLineLayer.cornerRadius = lineH * .5;
        }
        if (_siriaiLineLayer.opacity != lineOp) _siriaiLineLayer.opacity = lineOp;
    } else {
        int isHeld = (f.phase == DKDockContact || f.phase == DKDockTracking || f.phase == DKDockReversing) ? 1 : 0;
        double explicitGoal = isfinite(_motionMacroGoal) ? fmax(0.0, fmin(1.0, _motionMacroGoal))
            : ((fabs(f.velocity) > 0.08) ? (f.velocity > 0.0 ? 1.0 : 0.0) : (p >= 0.5 ? 1.0 : 0.0));
        double hudP = f.settled ? p
            : DKTikTokResolveCalmHUDProgress(p, _motionAnchorProgress, explicitGoal, isHeld,
                                             _feedTableActivelyScrolling ? 1 : 0);
        DKTikTokDockGeometry layoutShape = DKTikTokDockShape(
            rest.size.width, rest.size.height, rest.size.width * 0.81, 0.0, 0.0, 1.0, hudP, 0.0);
        layoutSx = (CGFloat)fmax(0.72, layoutShape.scaleX);
        layoutSy = (CGFloat)fmax(0.72, layoutShape.scaleY);
        layoutDy = (CGFloat)(layoutShape.capsuleCenterY - rest.size.height * 0.5);

        double liveMicro = reduceMotion ? 0.0
            : DKTikTokResolveBodyMicroDrive(f.strain, f.velocity, f.fingerVelocity, travelFromAnchor, isHeld);
        double liveTension = reduceMotion ? 0.0
            : DKDockLimit((f.velocity * 0.14 + f.strain * 0.48) * (0.28 + 0.72 * microHandoff), -1.0, 1.0);
        DKTikTokLiquidOptics optics = {0};
        // 统一纵向物理预算：避免 optics.liftY + f.shellY + warp.offsetY 三重纵向位移叠加导致快速上下连滑视频时底栏抽动
        DKTikTokDockGeometry shape = DKTikTokDockShapeLiquid(
            rest.size.width, rest.size.height, rest.size.width * 0.81, 0.0, 0.0, 1.0, bottomLimit,
            rawP, liveTension, liveMicro * 0.36, f.directionBlend,
            _lightAppearance ? 1 : 0, reduceMotion ? 1 : 0, &optics);
        sx = (CGFloat)fmax(0.72, shape.scaleX);
        sy = (CGFloat)fmax(0.72, shape.scaleY);
        iconScale = (CGFloat)fmax(0.76, fmin(1.08, shape.iconScale));
        caption = (DKInsCaptionPose){shape.iconOffsetY, shape.captionOffsetY, shape.captionScale, shape.captionAlpha};
        dx = (CGFloat)f.shellX;
        CGFloat macroDy = (CGFloat)(shape.capsuleCenterY - rest.size.height * 0.5);
        CGFloat microDy = (CGFloat)(f.shellY * 0.58 * (0.35 + 0.65 * microHandoff));
        dy = macroDy + microDy;
        glassAlpha = 1.0;
        iconAlpha = 1.0;
        dockInteractive = YES;
        if (_siriaiLineLayer.opacity != 0.f) _siriaiLineLayer.opacity = 0.f;
    }

    // 1b. 横向推动面积守恒液态弹性（仅作用于实际渲染层 renderSx/renderSy，不抖动胶囊基准顶边）
    CGFloat renderSx = sx;
    CGFloat renderSy = sy;
    if (!reduceMotion && p < 0.78) {
        double latWeight = fmax(0.0, 1.0 - p * 1.15);
        double stretchDelta = (f.stretchX > 0.5 ? (f.stretchX - 1.0) : 0.0);
        double latMag = fmax(fabs(f.strainX) * 0.048, stretchDelta * 0.68);
        if (latMag > 1e-4) {
            double latStretch = 1.0 + DKDockLimit(latMag * 0.65 * latWeight, 0.0, 0.045);
            double latSquashY = 1.0 / sqrt(latStretch);
            renderSx *= (CGFloat)latStretch;
            renderSy *= (CGFloat)latSquashY;
        }
    }

    // 2. 分离视觉包围盒与纯宏观布局包围盒（排除横向微收窄以锁定水平拉扯时的胶囊顶边，布局锚点严格单调无抖动）
    CGFloat restVisW = (useNative && CGRectGetWidth(_nativePlatterInBar) > 10.0)
        ? (CGRectGetWidth(_nativePlatterInBar) * _nativeBaseScaleX) : rest.size.width;
    CGFloat restVisH = (useNative && CGRectGetHeight(_nativePlatterInBar) > 10.0)
        ? (CGRectGetHeight(_nativePlatterInBar) * _nativeBaseScaleY) : rest.size.height;
    CGFloat visH = restVisH * sy;
    CGFloat capMidX = CGRectGetMidX(rest) + dx;
    CGFloat capMidY = CGRectGetMidY(rest) + dy;

    CGFloat layW = restVisW * layoutSx;
    CGFloat layH = restVisH * layoutSy;
    CGFloat layMidX = CGRectGetMidX(rest);
    CGFloat layMidY = CGRectGetMidY(rest) + layoutDy;
    _layoutCapsuleFrame = CGRectMake(layMidX - layW * 0.5, layMidY - layH * 0.5, layW, layH);

    // 3. 单管线纯 GPU 2D 弹性合成：
    //    将弹性拉伸与微折射位移合入顶层宿主的仿射变换，
    //    彻底避免在 120Hz 动画期间改写 iOS 26/27 _UITabBarPlatterView.layer.sublayerTransform
    //    触发 UIGlassEffect/CABackdropLayer 重投影掉帧，同时完整保留物理引擎全部弹性、压扁反补偿与透镜滞后。
    CGFloat visibleGlass = (CGFloat)DKDockLimit((visH - 8.0) / 18.0, 0.0, 1.0);
    double warpSx = 1.0;
    double warpSy = 1.0;
    double warpTx = 0.0;
    double warpTy = 0.0;
    if (!reduceMotion && visibleGlass > 1e-4) {
        DKDockGlassWarp warp = DKDockGlassProject(f, rest.size.width, visH, MAX(0.05, renderSy));
        double dSx = DKDockLimit((warp.scaleX - 1.0) * 0.78, -0.045, 0.045);
        double dSy = DKDockLimit((warp.scaleY - 1.0) * (_siriaiMode ? 1.10 : 0.80), -0.055, 0.055);
        warpSx = 1.0 + dSx * (double)visibleGlass;
        warpSy = 1.0 + dSy * (double)visibleGlass;
        warpTx = DKDockAffinePlatterShiftX(f, rest.size.width, visH) * (double)visibleGlass;
        warpTy = DKDockLimit(warp.offsetY * (_siriaiMode ? 0.95 : 0.26) * (double)renderSy, -2.2, 2.2) * (double)visibleGlass;
    }

    CGFloat finalRenderSx = (CGFloat)fmax(0.12, (double)renderSx * warpSx);
    CGFloat finalRenderSy = (CGFloat)fmax(0.05, (double)renderSy * warpSy);
    // 与 readPresentedCapsuleWidth:center: 采用相同的形变后坐标，连续快滑时可以直接插值。
    CGFloat renderedWidth = restVisW * finalRenderSx;
    CGFloat renderedHeight = restVisH * finalRenderSy;
    _macroCapsuleFrame = CGRectMake(capMidX + warpTx - renderedWidth * 0.5,
                                    capMidY + warpTy - renderedHeight * 0.5, renderedWidth, renderedHeight);

    if (useNative) {
        CGFloat barMidX = CGRectGetMidX(_nativeTabBar.bounds);
        CGFloat barMidY = CGRectGetMidY(_nativeTabBar.bounds);
        CGFloat platterMidX = CGRectGetMidX(_nativePlatterInBar);
        CGFloat platterMidY = CGRectGetMidY(_nativePlatterInBar);
        CGFloat scaleX = _nativeBaseScaleX * finalRenderSx;
        CGFloat scaleY = _nativeBaseScaleY * finalRenderSy;
        CGPoint barCenter = CGPointMake(capMidX + (CGFloat)warpTx + (barMidX - platterMidX) * scaleX,
                                        capMidY + (CGFloat)warpTy + (barMidY - platterMidY) * scaleY);
        // 保持原生 UITabBar 的布局中心固定。位移和缩放同一次提交，接管时读回同一组变换。
        CALayer *barLayer = _nativeTabBar.layer;
        CGPoint position = barLayer.position;
        CGAffineTransform barT = CGAffineTransformMake(scaleX, 0, 0, scaleY,
                                                       barCenter.x - position.x, barCenter.y - position.y);
        CGAffineTransform curBarT = barLayer.affineTransform;
        if (fabs(curBarT.a - barT.a) > 1e-4 || fabs(curBarT.d - barT.d) > 1e-4
            || fabs(curBarT.b) > 1e-4 || fabs(curBarT.c) > 1e-4
            || fabs(curBarT.tx - barT.tx) > 0.005 || fabs(curBarT.ty - barT.ty) > 0.005) {
            barLayer.affineTransform = barT;
        }
        if (_nativeTabBar.userInteractionEnabled != dockInteractive) _nativeTabBar.userInteractionEnabled = dockInteractive;
        // 同步隐藏原生选区透镜与 DestOutView，并在玻璃完全收成细短线后彻底隐去 _nativeTabBar，消除小横条残余黑块。
        float barOp = (glassAlpha <= 0.004) ? 0.0f : 1.0f;
        if (fabsf(barLayer.opacity - barOp) > 0.002f) {
            barLayer.opacity = barOp;
        }
        float platterOp = (float)glassAlpha;
        if (_nativePlatter && fabsf(_nativePlatter.layer.opacity - platterOp) > 0.002f) {
            _nativePlatter.layer.opacity = platterOp;
        }
        float lensOp = (float)MIN(glassAlpha, iconAlpha);
        for (UIView *hv in _nativeHighlightViews) {
            if (fabsf(hv.layer.opacity - lensOp) > 0.002f) hv.layer.opacity = lensOp;
        }
        if (_nativeLensCarrier && fabsf(_nativeLensCarrier.opacity - lensOp) > 0.002f) {
            _nativeLensCarrier.opacity = lensOp;
        }
        float badgeOp = (float)(iconAlpha * (_hideBadgeWhenCompact ? (CGFloat)(1.0 - DKSiriaiSmoothstep(0.12, 0.48, p)) : 1.0));
        if (fabsf(_directBadgeLabel.layer.opacity - badgeOp) > 0.002f) {
            _directBadgeLabel.layer.opacity = badgeOp;
        }

        // 保持 _nativePlatter.layer.sublayerTransform 为恒等矩阵，非 SiriAI 模式下同样不改写 _nativeLensCarrier.sublayerTransform，彻底消除 UIGlassEffect 重投影卡顿
        DKInsDockSetMaterialTransform(&_nativeShellPose, nil, CATransform3DIdentity);
        CATransform3D lens3D = CATransform3DIdentity;
        if (_siriaiMode && !reduceMotion && visibleGlass > 1e-4 && _nativeLensCarrier) {
            CGFloat invX = 1.0 / MAX(0.05, scaleX);
            CGFloat invY = 1.0 / MAX(0.05, scaleY);
            if ((CGRectIsEmpty(_cachedNativeSelRectInPlatter) || _cachedNativeSelRectTab != _selectedTab)
                && _nativeSelectionView && _nativeSelectionView.superview && _nativePlatter) {
                _cachedNativeSelRectInPlatter = [_nativeSelectionView convertRect:_nativeSelectionView.bounds toView:_nativePlatter];
                _cachedNativeSelRectTab = _selectedTab;
            }
            CGRect selRect = _cachedNativeSelRectInPlatter;
            double rawLx = visibleGlass * f.pillLagX * 1.16 * invX;
            CGFloat lx = (CGFloat)DKDockClampPillOffsetX(rawLx, 0.0,
                                                         CGRectGetMinX(selRect), CGRectGetMaxX(selRect),
                                                         CGRectGetWidth(_nativePlatter.bounds), 0.65, 4.5);
            CGFloat ly = MAX(-2.4, MIN(2.4, visibleGlass * (CGFloat)f.pillLagY * invY));
            if (fabs(lx) > 0.01 || fabs(ly) > 0.01) {
                lens3D = CATransform3DMakeTranslation(lx, ly, 0.0);
            }
        }
        DKInsDockSetMaterialTransform(&_nativeLensPose, _siriaiMode ? _nativeLensCarrier : nil, lens3D);
    } else {
        CGAffineTransform xform = CGAffineTransformScale(
            CGAffineTransformMakeTranslation(dx + (CGFloat)warpTx, dy + (CGFloat)warpTy),
            finalRenderSx, finalRenderSy);
        _capsuleContainer.layer.affineTransform = xform;
        if (fabsf(_capsuleContainer.layer.opacity - (float)glassAlpha) > 0.002f) {
            _capsuleContainer.layer.opacity = (float)glassAlpha;
        }
        if (_capsuleContainer.userInteractionEnabled != dockInteractive) {
            _capsuleContainer.userInteractionEnabled = dockInteractive;
        }
        float badgeOp = (float)(iconAlpha * (_hideBadgeWhenCompact ? (CGFloat)(1.0 - DKSiriaiSmoothstep(0.12, 0.48, p)) : 1.0));
        if (fabsf(_directBadgeLabel.layer.opacity - badgeOp) > 0.002f) {
            _directBadgeLabel.layer.opacity = badgeOp;
        }
        if (!CATransform3DIsIdentity(_glassView.layer.sublayerTransform)) {
            _glassView.layer.sublayerTransform = CATransform3DIdentity;
        }
        CATransform3D pill3D = CATransform3DIdentity;
        if (!reduceMotion && visibleGlass > 1e-4) {
            CGRect pillRect = _selectionPill.frame;
            double rawLx = visibleGlass * f.pillLagX * 1.16 / MAX(0.25, finalRenderSx);
            CGFloat lx = (CGFloat)DKDockClampPillOffsetX(rawLx, 0.0,
                                                         CGRectGetMinX(pillRect), CGRectGetMaxX(pillRect),
                                                         CGRectGetWidth(_capsuleContainer.bounds), 0.65, 4.5);
            CGFloat ly = MAX(-2.4, MIN(2.4, visibleGlass * (CGFloat)f.pillLagY / MAX(0.25, finalRenderSy)));
            if (fabs(lx) > 0.01 || fabs(ly) > 0.01) {
                pill3D = CATransform3DMakeTranslation(lx, ly, 0.0);
            }
        }
        if (!CATransform3DEqualToTransform(_selectionPill.layer.sublayerTransform, pill3D)) {
            _selectionPill.layer.sublayerTransform = pill3D;
        }
    }

    // 4. 图标 1:1 反向等比防压扁与双轴惯性滞后
    [self applyIconChoreographySX:finalRenderSx sy:finalRenderSy iconScale:iconScale iconAlpha:iconAlpha
                         caption:caption reduceMotion:reduceMotion frame:f];

    [CATransaction commit];
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.isHidden || self.alpha < 0.01 || _visibleTabs.count == 0) return nil;
    if (_appleNativeMinimize && _appleNativeMinimized) {
        if (_nativeCollapsePlatter) {
            CGPoint inCircle = [self convertPoint:point toView:_nativeCollapsePlatter];
            if (CGRectContainsPoint(CGRectInset(_nativeCollapsePlatter.bounds, -6.0, -6.0), inCircle)) {
                UIView *hit = [_nativeCollapsePlatter hitTest:inCircle withEvent:event];
                return hit ?: _nativeCollapsePlatter;
            }
        }
        return nil;
    }
    // SiriAI 短线态下允许点击短线直接丝滑展开 Dock
    if (_siriaiMode && _dockFrame.progress > 0.55) {
        CGRect hitRect = CGRectInset(_siriaiLineLayer.frame, -28.0, -18.0);
        if (CGRectContainsPoint(hitRect, point)) {
            return self;
        }
        return nil;
    }
    if (_nativeTabBarReady && _nativeTabBar.userInteractionEnabled) {
        CGRect cap = [self capsuleFrameInSelf];
        if (CGRectContainsPoint(CGRectInset(cap, -6.0, -6.0), point)) {
            CGPoint inBar = [self convertPoint:point toView:_nativeTabBar];
            UIView *hit = [_nativeTabBar hitTest:inBar withEvent:event];
            return hit ?: _nativeTabBar;
        }
        return nil;
    }
    CGPoint inCap = [self convertPoint:point toView:_capsuleContainer];
    if (CGRectContainsPoint(CGRectInset(_capsuleContainer.bounds, -6.0, -6.0), inCap)) {
        UIView *hit = [_capsuleContainer hitTest:inCap withEvent:event];
        return hit ?: _capsuleContainer;
    }
    return nil;
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    if (_siriaiMode && _dockFrame.progress > 0.55) {
        DKInstagramDockSetCompact(NO, YES);
    }
}

#pragma mark - UITabBarDelegate（iOS 26+ 原生液态玻璃透镜点击触发）

- (void)pulseNativeTabGlyphAtSlot:(DKInsBottomTab)tab {
    if (DKInsReduceMotionEnabled() || _dockFrame.physicsDisabled || _nativeTabButtons.count == 0) return;
    NSInteger slotIdx = [self visibleSlotIndexForTab:tab];
    if (slotIdx == NSNotFound || _visibleTabs.count == 0) return;
    CGFloat visCount = (CGFloat)_visibleTabs.count;
    CGFloat expectedX = ((CGFloat)slotIdx + 0.5) / visCount;
    CGFloat tol = 0.55 / visCount;
    NSUInteger count = MIN(_nativeButtonSlotCount, _nativeTabButtons.count);
    for (NSUInteger i = 0; i < count; i++) {
        if (fabs(_nativeButtonSlots[i] - expectedX) > tol) continue;
        UIView *btn = _nativeTabButtons[i];
        UIView *glyph = nil;
        for (UIView *sub in btn.subviews) {
            if ([sub isKindOfClass:UIImageView.class]) { glyph = sub; break; }
        }
        UIView *target = glyph ?: btn;
        CALayer *layer = target.layer;
        CALayer *pres = layer.presentationLayer;
        CATransform3D live = CATransform3DIdentity;
        if (pres && ([layer animationForKey:@"dye.interaction.dockHover"]
                     || [layer animationForKey:@"dk.insTabGlyphPulse"])) {
            live = CATransform3DConcat(pres.transform, CATransform3DInvert(layer.transform));
        }
        [layer removeAnimationForKey:@"dye.interaction.dockHover"];
        [layer removeAnimationForKey:@"dk.insTabGlyphPulse"];
        CATransform3D p0 = CATransform3DIsIdentity(live)
            ? CATransform3DMakeScale(0.95, 0.94, 1.0)
            : live;
        CATransform3D p1 = CATransform3DMakeScale(1.16, 1.18, 1.0);
        p1.m42 = -2.5;
        CATransform3D p2 = CATransform3DMakeScale(0.988, 0.986, 1.0);
        p2.m42 = 0.18;
        CAKeyframeAnimation *drop = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
        drop.additive = YES;
        drop.values = @[
            [NSValue valueWithCATransform3D:p0],
            [NSValue valueWithCATransform3D:p1],
            [NSValue valueWithCATransform3D:p2],
            [NSValue valueWithCATransform3D:CATransform3DIdentity],
        ];
        drop.keyTimes = @[ @0.0, @0.32, @0.74, @1.0 ];
        drop.duration = 0.34;
        CAMediaTimingFunction *rise = [CAMediaTimingFunction functionWithControlPoints:0.20f :0.90f :0.28f :1.0f];
        CAMediaTimingFunction *settle = [CAMediaTimingFunction functionWithControlPoints:0.22f :0.96f :0.34f :1.0f];
        CAMediaTimingFunction *decel = [CAMediaTimingFunction functionWithControlPoints:0.16f :1.0f :0.30f :1.0f];
        drop.timingFunctions = @[ rise, settle, decel ];
        DKRefreshRateConfigureAnimation(drop, nil);
        [layer addAnimation:drop forKey:@"dk.insTabGlyphPulse"];
    }
}

- (void)tabBar:(UITabBar *)tabBar didSelectItem:(UITabBarItem *)item {
    if (tabBar != _nativeTabBar) return;
    DKInsBottomTab tab = (DKInsBottomTab)item.tag;
    if (!_tapHapticDisabled) {
        [_tapFeedback impactOccurred];
    }
    [self pulseNativeTabGlyphAtSlot:tab];

    if (tab == DKInsBottomTabSearch) {
        // Search 触发上下文搜索并播放一次透镜按压弹跳，随后柔和恢复到当前驻留栏目（Reels/Home 等）
        NSUInteger ticket = ++_searchRestoreTicket;

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (self->_searchRestoreTicket != ticket) return;
            if ((NSUInteger)self->_selectedTab < self->_nativeItems.count
                && [self visibleSlotIndexForTab:self->_selectedTab] != NSNotFound) {
                self->_nativeTabBar.selectedItem = self->_nativeItems[self->_selectedTab];
            } else {
                self->_nativeTabBar.selectedItem = nil;
            }
        });
        if (self.onSelectTab) self.onSelectTab(DKInsBottomTabSearch);
        return;
    }

    _searchRestoreTicket++;
    [self setSelectedTab:tab animated:YES];
    // 充分尊重 iOS 26+ 原生 _UILiquidLensView 切栏折射，不额外叠加斜向扫光层。
    if (self.onSelectTab) self.onSelectTab(tab);
}

#pragma mark - UITabBarControllerDelegate（iOS 26+ Apple 原生滚动收缩宿主切栏）

- (void)tabBarController:(UITabBarController *)tabBarController didSelectViewController:(UIViewController *)viewController {
    if (tabBarController != _nativeTabHost) return;
    UITabBarItem *item = viewController.tabBarItem;
    if (!item) return;
    DKInsBottomTab tab = (DKInsBottomTab)item.tag;
    if (!_tapHapticDisabled) {
        [_tapFeedback impactOccurred];
    }
    [self pulseNativeTabGlyphAtSlot:tab];

    if (tab == DKInsBottomTabSearch) {
        NSUInteger ticket = ++_searchRestoreTicket;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (self->_searchRestoreTicket != ticket) return;
            NSInteger slot = [self visibleSlotIndexForTab:self->_selectedTab];
            if (slot != NSNotFound && (NSUInteger)slot < self->_nativeTabHost.viewControllers.count) {
                self->_nativeTabHost.selectedIndex = (NSUInteger)slot;
            }
        });
        if (self.onSelectTab) self.onSelectTab(DKInsBottomTabSearch);
        return;
    }

    _searchRestoreTicket++;
    [self setSelectedTab:tab animated:YES];
    if (self.onSelectTab) self.onSelectTab(tab);
}

#pragma mark - 兜底按钮克制触感按压反馈（iOS < 26）

- (void)handleTabDown:(UIButton *)btn {
    if (DKInsReduceMotionEnabled() || _dockFrame.physicsDisabled) return;
    [UIView animateWithDuration:0.12 delay:0.0 usingSpringWithDamping:0.94 initialSpringVelocity:0.18
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        btn.transform = CGAffineTransformMakeScale(0.96, 0.96);
        if (btn.tag == (NSInteger)self->_selectedTab) {
            self->_selectionPill.transform = CGAffineTransformMakeScale(1.03, 1.04);
        }
    } completion:nil];
}

- (void)handleTabUp:(UIButton *)btn {
    if (_dockFrame.physicsDisabled) {
        btn.transform = _selectionPill.transform = CGAffineTransformIdentity;
        return;
    }
    [UIView animateWithDuration:0.22 delay:0.0 usingSpringWithDamping:0.94 initialSpringVelocity:0.12
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        btn.transform = CGAffineTransformIdentity;
        self->_selectionPill.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)handleTabTap:(UIButton *)btn {
    DKInsBottomTab tab = (DKInsBottomTab)btn.tag;
    if (!_tapHapticDisabled) {
        [_tapFeedback impactOccurred];
    }
    if (tab != DKInsBottomTabSearch) {
        [self setSelectedTab:tab animated:YES];
    }
    if (self.onSelectTab) self.onSelectTab(tab);
}

@end
