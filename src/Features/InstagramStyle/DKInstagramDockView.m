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

#import "DKInstagramDockView.h"
#import "DKDockMaterialGeometry.h"
#import "DKInstagramIconView.h"
#import "DKInstagramLikeAnimation.h"
#import "DKSiriaiDockMotion.h"
#import "DKTikTokDockLiquid.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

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

static char kDKInsOwnedGlassEffectSigKey;

static UIView *DKInsDockFindSubviewByClassSubstring(UIView *root, NSString *substr, NSUInteger depth) {
    if (!root || substr.length == 0 || depth > 7) return nil;
    if ([NSStringFromClass(root.class) containsString:substr]) return root;
    for (UIView *sub in root.subviews) {
        UIView *found = DKInsDockFindSubviewByClassSubstring(sub, substr, depth + 1);
        if (found) return found;
    }
    return nil;
}

static void DKInsDockStripAnimationsRecursively(CALayer *layer, NSUInteger depth) {
    if (!layer || depth > 8) return;
    [layer removeAllAnimations];
    for (CALayer *sub in layer.sublayers) {
        DKInsDockStripAnimationsRecursively(sub, depth + 1);
    }
}

static UIView *DKInsLocatePlatterInTabBar(UITabBar *tabBar) {
    if (!tabBar) return nil;
    Class platterCls = NSClassFromString(kDKInsPlatterClassName) ?: NSClassFromString(kDKInsItemPlatterClassName);
    UIView *platter = platterCls ? DKInsDockFindSubviewOfClass(tabBar, platterCls, 0) : nil;
    if (!platter) {
        Class altCls = NSClassFromString(kDKInsItemPlatterClassName);
        if (altCls && altCls != platterCls) platter = DKInsDockFindSubviewOfClass(tabBar, altCls, 0);
    }
    return platter;
}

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

        NSNumber *ownedSig = current ? objc_getAssociatedObject(current, &kDKInsOwnedGlassEffectSigKey) : nil;
        if (ownedSig != nil && ownedSig.integerValue == sig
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
        objc_setAssociatedObject(glass, &kDKInsOwnedGlassEffectSigKey, @(sig), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        @try {
            if (platter.overrideUserInterfaceStyle != platterStyle) {
                platter.overrideUserInterfaceStyle = platterStyle;
            }
            [UIView performWithoutAnimation:^{
                [platter setValue:glass forKey:@"glassEffect"];
            }];
            id installed = [platter valueForKey:@"glassEffect"];
            if (installed && installed != glass) {
                objc_setAssociatedObject(installed, &kDKInsOwnedGlassEffectSigKey, @(sig), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            return YES;
        } @catch (__unused NSException *e) {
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

// 独立只读原生 UITabBar 转场副本：在左滑进入 / 右滑退出他人主页（hidesBottomBarWhenPushed）期间，
// 直接启用与实时底栏 100% 同源的 UIKit._UITabBarItemPlatterView + _UILiquidLensView + _UITabSelectionView(CABackdropLayer)，
// 锁定 safeAreaInsets 并在每次 layoutSubviews / didMoveToWindow / trait 变更时幂等重装 Clear 玻璃与静息透镜，
// 彻底根除手绘 UIVisualEffectView 缺少 CABackdropLayer 压暗造成的选中胶囊变亮灰、边缘变暗、图标微移与角标失真。
@interface DKInsReplicaTabBar : UITabBar
@property (nonatomic, assign) UIEdgeInsets lockedSafeAreaInsets;
@property (nonatomic, assign) BOOL hasLockedSafeAreaInsets;
@property (nonatomic, copy) void (^onNeedsSync)(void);
@end

@implementation DKInsReplicaTabBar

- (UIEdgeInsets)safeAreaInsets {
    return self.hasLockedSafeAreaInsets ? self.lockedSafeAreaInsets : [super safeAreaInsets];
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    (void)point;
    (void)event;
    return nil;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.onNeedsSync) self.onNeedsSync();
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.onNeedsSync) self.onNeedsSync();
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (self.onNeedsSync) self.onNeedsSync();
}

@end

@interface DKInsTransitionReplicaHostView : UIView
@property (nonatomic, strong) DKInsReplicaTabBar *replicaBar;
@property (nonatomic, strong) UIView *fallbackCapsuleView;
@property (nonatomic, assign) CGRect targetCapsuleFrame;
@property (nonatomic, assign) BOOL clearPlatter;
@property (nonatomic, assign) BOOL lightAppearance;
@property (nonatomic, assign) UIUserInterfaceStyle platterStyle;
@property (nonatomic, assign) NSInteger glassSignature;
@property (nonatomic, assign) CGFloat barAlpha;
@property (nonatomic, assign) CGFloat platterAlpha;
@property (nonatomic, assign) CGFloat lensAlpha;
@property (nonatomic, assign) CATransform3D platterSublayerTransform;
@property (nonatomic, assign) CATransform3D lensSublayerTransform;
@property (nonatomic, assign) BOOL hasLiveLensNormalizedRect;
@property (nonatomic, assign) CGRect liveLensNormalizedRect;
@property (nonatomic, copy) NSArray<NSValue *> *buttonSublayerTransforms;
@property (nonatomic, copy) NSArray<NSNumber *> *buttonAlphas;
- (void)syncReplicaNow;
@end

@implementation DKInsTransitionReplicaHostView {
    BOOL _syncingReplica;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    (void)point;
    (void)event;
    return nil;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self syncReplicaNow];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self syncReplicaNow];
}

- (void)syncReplicaNow {
    if (_syncingReplica) return;
    if (!_replicaBar) {
        _fallbackCapsuleView.hidden = NO;
        return;
    }
    _syncingReplica = YES;
    [UIView performWithoutAnimation:^{
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        @try {
            [self->_replicaBar layoutIfNeeded];
            UIView *platter = DKInsLocatePlatterInTabBar(self->_replicaBar);
            if (platter && CGRectGetWidth(platter.bounds) > 10.0 && CGRectGetHeight(platter.bounds) > 10.0
                && !CGRectIsEmpty(self->_targetCapsuleFrame)) {
                DKInsApplyClearGlassToPlatter(platter,
                                              self->_clearPlatter,
                                              self->_platterStyle,
                                              self->_glassSignature,
                                              NO,
                                              NULL);

                UIView *lens = DKInsDockFindSubviewByClassSubstring(platter, @"_UILiquidLensView", 0);
                if (lens) {
                    SEL setNoAnimTimerSel = NSSelectorFromString(@"setForceUnliftTimerWithoutAnimations:");
                    if ([lens respondsToSelector:setNoAnimTimerSel]) {
                        ((void (*)(id, SEL, BOOL))objc_msgSend)(lens, setNoAnimTimerSel, YES);
                    }
                    SEL unliftSel = NSSelectorFromString(@"forceUnliftWithoutAnimations");
                    if ([lens respondsToSelector:unliftSel]) {
                        ((void (*)(id, SEL))objc_msgSend)(lens, unliftSel);
                    }
                    SEL placementSel = NSSelectorFromString(@"updateGlassPlacementIfNeededWithAnimated:");
                    if ([lens respondsToSelector:placementSel]) {
                        ((void (*)(id, SEL, BOOL))objc_msgSend)(lens, placementSel, NO);
                    }
                    SEL restingBgSel = NSSelectorFromString(@"updateRestingBackgroundView");
                    if ([lens respondsToSelector:restingBgSel]) {
                        ((void (*)(id, SEL))objc_msgSend)(lens, restingBgSel);
                    }
                    if (self->_hasLiveLensNormalizedRect) {
                        CGFloat pw = CGRectGetWidth(platter.bounds);
                        CGFloat ph = CGRectGetHeight(platter.bounds);
                        CGRect wantLens = CGRectMake(pw * self->_liveLensNormalizedRect.origin.x,
                                                     ph * self->_liveLensNormalizedRect.origin.y,
                                                     pw * self->_liveLensNormalizedRect.size.width,
                                                     ph * self->_liveLensNormalizedRect.size.height);
                        if (CGRectIsEmpty(lens.frame)
                            || fabs(CGRectGetMidX(lens.frame) - CGRectGetMidX(wantLens)) > 0.5
                            || fabs(CGRectGetWidth(lens.frame) - CGRectGetWidth(wantLens)) > 0.5) {
                            lens.frame = wantLens;
                        }
                    }
                    [lens layoutIfNeeded];
                    if (self->_replicaBar.window) {
                        UIView *portal = DKInsDockFindSubviewByClassSubstring(lens, @"_UIPortalView", 0);
                        SEL updatePortalSel = NSSelectorFromString(@"_updateSourceLayer");
                        if (portal && [portal respondsToSelector:updatePortalSel]) {
                            ((void (*)(id, SEL))objc_msgSend)(portal, updatePortalSel);
                        }
                    }
                }

                UIView *selView = DKInsDockFindSubviewByClassSubstring(platter, kDKInsSelectionViewClassName, 0);
                if (selView) {
                    SEL updateBgSel = NSSelectorFromString(@"updateBackground");
                    if ([selView respondsToSelector:updateBgSel]) {
                        ((void (*)(id, SEL))objc_msgSend)(selView, updateBgSel);
                    }
                }

                CGRect platterInBar = [platter convertRect:platter.bounds toView:self->_replicaBar];
                if (CGRectGetWidth(platterInBar) > 10.0 && CGRectGetHeight(platterInBar) > 10.0) {
                    CGFloat sx = MAX(0.05, CGRectGetWidth(self->_targetCapsuleFrame) / CGRectGetWidth(platterInBar));
                    CGFloat sy = MAX(0.05, CGRectGetHeight(self->_targetCapsuleFrame) / CGRectGetHeight(platterInBar));
                    CGFloat barMidX = CGRectGetMidX(self->_replicaBar.bounds);
                    CGFloat barMidY = CGRectGetMidY(self->_replicaBar.bounds);
                    CGFloat platterMidX = CGRectGetMidX(platterInBar);
                    CGFloat platterMidY = CGRectGetMidY(platterInBar);
                    CGAffineTransform barT = (fabs(sx - 1.0) <= 1e-4 && fabs(sy - 1.0) <= 1e-4)
                        ? CGAffineTransformIdentity
                        : CGAffineTransformMakeScale(sx, sy);
                    if (!CGAffineTransformEqualToTransform(self->_replicaBar.transform, barT)) {
                        self->_replicaBar.transform = barT;
                    }
                    CGPoint targetCenter = CGPointMake(CGRectGetMidX(self->_targetCapsuleFrame) + (barMidX - platterMidX) * sx,
                                                       CGRectGetMidY(self->_targetCapsuleFrame) + (barMidY - platterMidY) * sy);
                    if (fabs(self->_replicaBar.center.x - targetCenter.x) > 0.0005
                        || fabs(self->_replicaBar.center.y - targetCenter.y) > 0.0005) {
                        self->_replicaBar.center = targetCenter;
                    }
                }

                if (fabs(self->_replicaBar.alpha - self->_barAlpha) > 0.002) {
                    self->_replicaBar.alpha = self->_barAlpha;
                }
                if (fabs(platter.alpha - self->_platterAlpha) > 0.002) {
                    platter.alpha = self->_platterAlpha;
                }
                if (!CATransform3DEqualToTransform(platter.layer.sublayerTransform, self->_platterSublayerTransform)) {
                    platter.layer.sublayerTransform = self->_platterSublayerTransform;
                }

                NSMutableArray<UIView *> *highlights = [NSMutableArray arrayWithCapacity:4];
                DKInsDockCollectHighlightViews(self->_replicaBar, highlights, 0);
                for (UIView *hv in highlights) {
                    if (fabs(hv.alpha - self->_lensAlpha) > 0.002) {
                        hv.alpha = self->_lensAlpha;
                    }
                }
                UIView *repSel = DKInsDockFindSelectionView(platter, 0);
                CALayer *repLensCarrier = (repSel.superview && repSel.superview.subviews.count == 1)
                    ? repSel.superview.layer : repSel.layer;
                if (repLensCarrier) {
                    if (fabsf(repLensCarrier.opacity - (float)self->_lensAlpha) > 0.002f) {
                        repLensCarrier.opacity = (float)self->_lensAlpha;
                    }
                    if (!CATransform3DEqualToTransform(repLensCarrier.sublayerTransform, self->_lensSublayerTransform)) {
                        repLensCarrier.sublayerTransform = self->_lensSublayerTransform;
                    }
                }

                Class btnCls = NSClassFromString(kDKInsTabButtonClassName);
                if (btnCls && self->_buttonSublayerTransforms.count > 0) {
                    NSMutableArray<UIView *> *repButtons = [NSMutableArray arrayWithCapacity:10];
                    DKInsDockCollectTabButtons(platter, btnCls, repButtons);
                    NSUInteger n = MIN(repButtons.count, self->_buttonSublayerTransforms.count);
                    for (NSUInteger i = 0; i < n; i++) {
                        UIView *btn = repButtons[i];
                        CATransform3D t = self->_buttonSublayerTransforms[i].CATransform3DValue;
                        if (!CATransform3DEqualToTransform(btn.layer.sublayerTransform, t)) {
                            btn.layer.sublayerTransform = t;
                        }
                        if (i < self->_buttonAlphas.count) {
                            CGFloat a = self->_buttonAlphas[i].doubleValue;
                            if (fabs(btn.alpha - a) > 0.002) btn.alpha = a;
                        }
                    }
                }

                DKInsDockStripAnimationsRecursively(platter.layer, 0);
                self->_replicaBar.hidden = NO;
                self->_fallbackCapsuleView.hidden = YES;
            } else {
                self->_replicaBar.hidden = YES;
                self->_fallbackCapsuleView.hidden = NO;
            }
        } @finally {
            [CATransaction commit];
        }
    }];
    _syncingReplica = NO;
}

@end

@interface DKInstagramDockView () <UITabBarDelegate>
@end

@implementation DKInstagramDockView {
    // iOS 26+ 原生 UITabBar 载体（提供 100% 系统级 _UILiquidLensView 液态玻璃点击放大透镜与跨栏滑选）
    DKInsManagedTabBar *_nativeTabBar;
    NSArray<UITabBarItem *> *_nativeItems;
    __weak UIView *_nativePlatter;
    __weak CALayer *_nativeLensCarrier;
    NSArray<UIView *> *_nativeTabButtons;
    CGFloat _nativeButtonSlots[16];
    NSUInteger _nativeButtonSlotCount;
    NSArray<UIView *> *_nativeHighlightViews;
    CGRect _nativePlatterInBar;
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
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        self.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
        self.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
        self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        _selectedTab = DKInsBottomTabReels;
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
            _nativeTabBar = [[DKInsManagedTabBar alloc] initWithFrame:CGRectZero];
            _nativeTabBar.delegate = self;
            _nativeTabBar.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
            _nativeTabBar.backgroundColor = UIColor.clearColor;
            _nativeTabBar.clipsToBounds = NO;
            _nativeTabBar.translucent = YES;
            _nativeTabBar.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
            _nativeTabBar.itemPositioning = UITabBarItemPositioningFill;
            _nativeTabBar.tintColor = UIColor.whiteColor;
            _nativeTabBar.unselectedItemTintColor = [UIColor colorWithWhite:1.0 alpha:0.96];

            NSArray<NSString *> *titles = @[ @"首页", @"Reels", @"消息", @"搜索", @"我" ];
            NSMutableArray<UITabBarItem *> *items = [NSMutableArray arrayWithCapacity:5];
            for (NSInteger i = 0; i < 5; i++) {
                UITabBarItem *item = [[UITabBarItem alloc] initWithTitle:nil image:nil tag:i];
                item.accessibilityLabel = titles[i];
                item.imageInsets = UIEdgeInsetsZero;
                [items addObject:item];
            }
            _nativeItems = [items copy];
            _nativeTabBar.items = _nativeItems;
            _nativeTabBar.selectedItem = _nativeItems[_selectedTab];

            __weak typeof(self) weakSelf = self;
            _nativeTabBar.onDidLayout = ^{
                DKInstagramDockView *strongSelf = weakSelf;
                if (!strongSelf || strongSelf->_syncingNativeLayout) return;
                // 仅在底板尚未建立或被系统重建时才重扫子树，彻底杜绝点击切栏 _UILiquidLensView 动画期间的 DFS 卡顿与动画打断！
                BOOL needsDiscovery = (!strongSelf->_nativeTabBarReady
                                       || !strongSelf->_nativePlatter
                                       || strongSelf->_nativePlatter.superview == nil
                                       || strongSelf->_nativeTabButtons.count == 0);
                if (needsDiscovery) {
                    BOOL wasReady = strongSelf->_nativeTabBarReady;
                    [strongSelf syncNativePlatterAndButtons];
                    if (strongSelf->_nativeTabBarReady && !wasReady) {
                        strongSelf->_atRestApplied = NO;
                        strongSelf->_lastLaidOutBounds = CGRectZero;
                        [strongSelf setNeedsLayout];
                    } else {
                        strongSelf->_atRestApplied = NO;
                        [strongSelf applyCurrentDockPose];
                    }
                } else {
                    // A theme reload can replace the effect without rebuilding the platter.
                    [strongSelf applyNativePlatterGlassIfNeeded];
                }
            };
            [self addSubview:_nativeTabBar];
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

#pragma mark - 原生 iOS 26+ UITabBar 液态玻璃与透镜接管

- (void)applyNativePlatterGlassIfNeeded {
    if (!_usesLiquidGlass || !_nativePlatter) return;
    if (_platterGlassProbed && !_platterGlassSupported) return;
    NSInteger sig = (_lightAppearance ? 1 : 0) | (_noBackdrop ? 2 : 0);
    BOOL clearPlatter = _noBackdrop || _lightAppearance;
    UIUserInterfaceStyle platterStyle = clearPlatter ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
    BOOL supported = _platterGlassSupported;
    BOOL applied = DKInsApplyClearGlassToPlatter(_nativePlatter, clearPlatter, platterStyle, sig, YES, &supported);
    _platterGlassProbed = YES;
    _platterGlassSupported = supported;
    if (applied) {
        _appliedPlatterStyleSig = sig;
    }
}

- (void)syncNativePlatterAndButtons {
    if (!_nativeTabBar) return;
    Class platterCls = NSClassFromString(kDKInsPlatterClassName) ?: NSClassFromString(kDKInsItemPlatterClassName);
    UIView *platter = platterCls ? DKInsDockFindSubviewOfClass(_nativeTabBar, platterCls, 0) : nil;
    if (!platter) {
        Class altCls = NSClassFromString(kDKInsItemPlatterClassName);
        if (altCls && altCls != platterCls) platter = DKInsDockFindSubviewOfClass(_nativeTabBar, altCls, 0);
    }
    if (platter != _nativePlatter) {
        _nativePlatter = platter;
        _platterGlassProbed = NO;
        _appliedPlatterStyleSig = -1;
        _atRestApplied = NO;
    }
    if (platter && CGRectGetWidth(platter.bounds) > 10.0 && CGRectGetHeight(platter.bounds) > 10.0) {
        _nativePlatterInBar = [platter convertRect:platter.bounds toView:_nativeTabBar];
        UIView *selView = DKInsDockFindSelectionView(platter, 0);
        _nativeLensCarrier = (selView.superview && selView.superview.subviews.count == 1)
            ? selView.superview.layer : selView.layer;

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
        if (_nativeTabBar.hidden) _nativeTabBar.hidden = NO;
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

    _glassView.frame = _capsuleContainer.bounds;
    if (!_usesLiquidGlass) {
        _glassView.layer.cornerRadius = rest.size.height * 0.5;
        _glassView.layer.masksToBounds = YES;
        _fallbackTintOverlay.frame = _capsuleContainer.bounds;
        _topSheenLayer.frame = CGRectMake(0.0, 0.0, rest.size.width, 16.0);
    }

    CGRect pill = [self pillFrameForTab:_selectedTab inCapsuleSize:rest.size];
    _selectionPill.transform = CGAffineTransformIdentity;
    _selectionPill.bounds = CGRectMake(0.0, 0.0, pill.size.width, pill.size.height);
    _selectionPill.center = CGPointMake(CGRectGetMidX(pill), CGRectGetMidY(pill));
    _selectionPill.layer.cornerRadius = pill.size.height * 0.5;

    CGFloat pillInset = MIN(kDKInsDockPillInset, MIN(rest.size.width * 0.06, rest.size.height * 0.14));
    CGFloat innerW = MAX(5.0, rest.size.width - pillInset * 2.0);
    CGFloat slotW = innerW / 5.0;
    CGFloat iconPadV = (rest.size.height < 34.0) ? MAX(1.0, rest.size.height * 0.15) : 0.0;
    CGFloat iconPadH = (slotW < 34.0) ? MAX(1.0, slotW * 0.15) : 0.0;
    for (NSInteger i = 0; i < (NSInteger)_buttons.count; i++) {
        UIButton *btn = _buttons[i];
        btn.transform = CGAffineTransformIdentity;
        btn.frame = CGRectMake(pillInset + slotW * i, 0.0, slotW, rest.size.height);
        btn.imageEdgeInsets = UIEdgeInsetsMake(iconPadV, iconPadH, iconPadV, iconPadH);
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
    if ([root isKindOfClass:btnCls] && !root.hidden && root.alpha > 0.01 && !CGRectIsEmpty(root.bounds)) {
        [outBtns addObject:root];
        return;
    }
    for (UIView *sub in root.subviews) {
        DKInsCollectNativeTabButtons(sub, btnCls, outBtns, depth + 1);
    }
}

static NSArray<NSNumber *> *DKInsLiveButtonCentersInCapsule(UIView *platter, CGRect capInSelf, UIView *selfView, NSUInteger expectedCount) {
    if (!platter || !platter.superview || expectedCount == 0) return nil;
    Class btnCls = NSClassFromString(@"_UITabButton");
    if (!btnCls) return nil;
    NSMutableArray<UIView *> *raw = [NSMutableArray array];
    DKInsCollectNativeTabButtons(platter, btnCls, raw, 0);
    if (raw.count < expectedCount) return nil;
    [raw sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ax = [selfView convertPoint:a.center fromView:a.superview].x;
        CGFloat bx = [selfView convertPoint:b.center fromView:b.superview].x;
        return ax < bx ? NSOrderedAscending : (ax > bx ? NSOrderedDescending : NSOrderedSame);
    }];
    NSMutableArray<NSNumber *> *xs = [NSMutableArray arrayWithCapacity:expectedCount];
    CGFloat lastX = -CGFLOAT_MAX;
    for (UIView *b in raw) {
        CGFloat x = [selfView convertPoint:b.center fromView:b.superview].x - CGRectGetMinX(capInSelf);
        if (fabs(x - lastX) > 1.0) {
            [xs addObject:@(x)];
            lastX = x;
        }
    }
    return xs.count == expectedCount ? xs : nil;
}

// 构建独立透明底液态玻璃转场副本：绝不截取 window（防止把二级主页灰白底截成实心灰条），也不改动实时 _nativeTabBar 层级；
// iOS 26+ 直接在单宿主容器内挂载只读 DKInsReplicaTabBar（真实 _UITabBarItemPlatterView + _UILiquidLensView + _UITabSelectionView），
// 严格保持 replica.subviews.count == 1 且选中胶囊、边缘高光、图标坐标与缩放未读角标 1:1 零变色对齐。
- (UIImageView *)makeLiveTransitionReplicaView {
    if (CGRectIsEmpty(self.bounds)) return nil;
    BOOL clearPlatter = _noBackdrop || _lightAppearance;
    UIUserInterfaceStyle targetStyle = clearPlatter ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
    NSInteger glassSig = (_lightAppearance ? 1 : 0) | (_noBackdrop ? 2 : 0);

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

    [self refreshButtonImages];

    CGRect cap = CGRectZero;
    if (_nativeTabBarReady && _nativePlatter && _nativePlatter.superview && !CGRectIsEmpty(_nativePlatter.bounds)) {
        cap = [_nativePlatter convertRect:_nativePlatter.bounds toView:self];
    }
    if (CGRectIsEmpty(cap) || cap.size.width <= 2.0 || cap.size.height <= 2.0) {
        cap = [self capsuleFrameInSelf];
    }
    if (CGRectIsEmpty(cap) || cap.size.width <= 2.0 || cap.size.height <= 2.0) {
        cap = [self restCapsuleFrame];
    }

    DKInsTransitionReplicaHostView *host = [[DKInsTransitionReplicaHostView alloc] initWithFrame:self.bounds];
    host.userInteractionEnabled = NO;
    host.backgroundColor = UIColor.clearColor;
    host.clipsToBounds = NO;
    host.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
    host.overrideUserInterfaceStyle = targetStyle;
    host.targetCapsuleFrame = cap;
    host.clearPlatter = clearPlatter;
    host.lightAppearance = _lightAppearance;
    host.platterStyle = targetStyle;
    host.glassSignature = glassSig;
    host.barAlpha = _nativeTabBar ? _nativeTabBar.alpha : 1.0;
    host.platterAlpha = _nativePlatter ? _nativePlatter.alpha : _capsuleContainer.alpha;
    host.lensAlpha = _nativeLensCarrier ? (CGFloat)_nativeLensCarrier.opacity : host.platterAlpha;
    host.platterSublayerTransform = _nativePlatter ? _nativePlatter.layer.sublayerTransform : CATransform3DIdentity;
    host.lensSublayerTransform = _nativeLensCarrier ? _nativeLensCarrier.sublayerTransform : CATransform3DIdentity;
    [replica addSubview:host];

    if (CGRectIsEmpty(cap)) return replica;

    // 1. 构造兜底胶囊视图（仅在 iOS < 26 或无原生 _UITabBarPlatterView 的离屏环境下显露；
    //    暗底清透玻璃模式下使用 Even-Odd 镂空遮罩挖除选中槽亮雾并覆以深色透镜底，同样杜绝亮灰块）
    UIView *fallbackWrap = [[UIView alloc] initWithFrame:self.bounds];
    fallbackWrap.userInteractionEnabled = NO;
    fallbackWrap.backgroundColor = UIColor.clearColor;
    fallbackWrap.clipsToBounds = NO;

    CGRect pill = CGRectZero;
    if (_nativeTabBarReady && _nativePlatter && _nativePlatter.superview) {
        UIView *liveSel = DKInsFindSelectionViewInPlatter(_nativePlatter, 0);
        if (liveSel && liveSel.superview && !CGRectIsEmpty(liveSel.bounds)) {
            CGRect selInSelf = [liveSel convertRect:liveSel.bounds toView:self];
            pill = CGRectOffset(selInSelf, -CGRectGetMinX(cap), -CGRectGetMinY(cap));
        }
    }
    if (CGRectIsEmpty(pill) || pill.size.width <= 2.0 || pill.size.height <= 2.0) {
        pill = [self pillFrameForTab:_selectedTab inCapsuleSize:cap.size];
    }

    CGFloat radius = cap.size.height * 0.5;
    UIVisualEffectView *fallbackEffectView = nil;
    if (@available(iOS 26.0, *)) {
        if (_usesLiquidGlass) {
            UIGlassEffect *glass = [UIGlassEffect effectWithStyle:UIGlassEffectStyleClear];
            if (clearPlatter) {
                glass.tintColor = nil;
            } else {
                glass.tintColor = [UIColor colorWithRed:10.0 / 255.0 green:10.0 / 255.0 blue:14.0 / 255.0 alpha:0.24];
            }
            glass.interactive = NO;
            UIVisualEffectView *glassCap = [[UIVisualEffectView alloc] initWithEffect:glass];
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
            [fallbackWrap addSubview:glassCap];
            fallbackEffectView = glassCap;
        }
    }
    if (!fallbackEffectView) {
        UIBlurEffectStyle blurStyle = clearPlatter
            ? UIBlurEffectStyleSystemUltraThinMaterialLight
            : UIBlurEffectStyleSystemUltraThinMaterialDark;
        UIVisualEffectView *blurCap = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:blurStyle]];
        blurCap.frame = cap;
        blurCap.userInteractionEnabled = NO;
        blurCap.overrideUserInterfaceStyle = targetStyle;
        blurCap.layer.cornerCurve = kCACornerCurveCircular;
        blurCap.layer.cornerRadius = radius;
        blurCap.clipsToBounds = YES;
        [fallbackWrap addSubview:blurCap];
        fallbackEffectView = blurCap;
    }

    BOOL punchOutDarkClearPill = (!_lightAppearance && clearPlatter);
    if (punchOutDarkClearPill && fallbackEffectView) {
        UIBezierPath *evenOdd = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.0, 0.0, cap.size.width, cap.size.height)
                                                           cornerRadius:radius];
        [evenOdd appendPath:[UIBezierPath bezierPathWithRoundedRect:pill cornerRadius:pill.size.height * 0.5]];
        evenOdd.usesEvenOddFillRule = YES;
        CAShapeLayer *cutoutMask = [CAShapeLayer layer];
        cutoutMask.frame = CGRectMake(0.0, 0.0, cap.size.width, cap.size.height);
        cutoutMask.fillRule = kCAFillRuleEvenOdd;
        cutoutMask.path = evenOdd.CGPath;
        fallbackEffectView.layer.mask = cutoutMask;
    }

    UIView *overlayHost = [[UIView alloc] initWithFrame:cap];
    overlayHost.userInteractionEnabled = NO;
    overlayHost.backgroundColor = UIColor.clearColor;
    overlayHost.clipsToBounds = NO;
    [fallbackWrap addSubview:overlayHost];

    UIView *pillView = [[UIView alloc] initWithFrame:pill];
    pillView.userInteractionEnabled = NO;
    pillView.layer.cornerCurve = kCACornerCurveCircular;
    pillView.layer.cornerRadius = pill.size.height * 0.5;
    pillView.backgroundColor = _lightAppearance
        ? [UIColor colorWithWhite:0.0 alpha:0.065]
        : (clearPlatter
            ? [UIColor colorWithWhite:0.0 alpha:0.28]
            : [UIColor colorWithRed:14.0 / 255.0 green:15.0 / 255.0 blue:19.0 / 255.0 alpha:0.22]);
    pillView.layer.borderWidth = 0.5;
    pillView.layer.borderColor = (_lightAppearance
        ? [UIColor colorWithWhite:0.0 alpha:0.04]
        : [UIColor colorWithWhite:1.0 alpha:(clearPlatter ? 0.03 : 0.055)]).CGColor;
    [overlayHost addSubview:pillView];

    NSUInteger count = _buttons.count;
    NSArray<NSNumber *> *liveCenters = (_nativeTabBarReady && _nativePlatter)
        ? DKInsLiveButtonCentersInCapsule(_nativePlatter, cap, self, count) : nil;
    CGFloat pillInset = MIN(kDKInsDockPillInset, MIN(cap.size.width * 0.06, cap.size.height * 0.14));
    CGFloat slotW = count > 0 ? (MAX(5.0, cap.size.width - pillInset * 2.0) / (CGFloat)count) : cap.size.width;
    UIColor *activeTint = _lightAppearance
        ? [UIColor colorWithRed:18.0 / 255.0 green:20.0 / 255.0 blue:26.0 / 255.0 alpha:1.0]
        : UIColor.whiteColor;
    UIColor *inactiveTint = _lightAppearance
        ? [UIColor colorWithRed:18.0 / 255.0 green:20.0 / 255.0 blue:26.0 / 255.0 alpha:0.88]
        : [UIColor colorWithWhite:1.0 alpha:0.96];

    for (NSUInteger i = 0; i < count; i++) {
        UIButton *srcBtn = _buttons[i];
        BOOL isSel = ((DKInsBottomTab)i == _selectedTab);
        UIImage *img = nil;
        if (_nativeTabBar && i < _nativeTabBar.items.count) {
            UITabBarItem *item = _nativeTabBar.items[i];
            img = isSel ? (item.selectedImage ?: item.image) : (item.image ?: item.selectedImage);
        }
        if (!img) img = [srcBtn imageForState:(isSel ? UIControlStateSelected : UIControlStateNormal)] ?: [srcBtn imageForState:UIControlStateNormal];
        if (!img) continue;
        UIImageView *iv = [[UIImageView alloc] initWithImage:img];
        iv.tintColor = isSel ? activeTint : inactiveTint;
        iv.contentMode = UIViewContentModeCenter;
        CGSize sz = img.size;
        CGFloat cx = liveCenters ? liveCenters[i].doubleValue : (pillInset + slotW * ((CGFloat)i + 0.5));
        CGFloat cy = cap.size.height * 0.5;
        iv.frame = CGRectMake(cx - sz.width * 0.5, cy - sz.height * 0.5, sz.width, sz.height);
        [overlayHost addSubview:iv];
    }

    if (_directBadgeLabel && !_directBadgeLabel.hidden && _directBadgeLabel.superview) {
        CGRect badgeInSelf = [_directBadgeLabel.superview convertRect:_directBadgeLabel.frame toView:self];
        CGFloat badgeScale = CGRectGetHeight(_directBadgeLabel.bounds) > 1.0
            ? (CGRectGetHeight(badgeInSelf) / CGRectGetHeight(_directBadgeLabel.bounds)) : 1.0;
        UILabel *badgeCopy = [[UILabel alloc] initWithFrame:CGRectOffset(badgeInSelf, -CGRectGetMinX(cap), -CGRectGetMinY(cap))];
        badgeCopy.font = [UIFont monospacedDigitSystemFontOfSize:(10.5 * badgeScale) weight:UIFontWeightBold];
        badgeCopy.text = _directBadgeLabel.text;
        badgeCopy.textColor = _directBadgeLabel.textColor;
        badgeCopy.backgroundColor = _directBadgeLabel.backgroundColor;
        badgeCopy.textAlignment = NSTextAlignmentCenter;
        badgeCopy.layer.cornerRadius = CGRectGetHeight(badgeInSelf) * 0.5;
        badgeCopy.layer.masksToBounds = YES;
        badgeCopy.alpha = _directBadgeLabel.alpha;
        [overlayHost addSubview:badgeCopy];
    }

    host.fallbackCapsuleView = fallbackWrap;
    [host addSubview:fallbackWrap];

    // 2. iOS 26+ 原生只读 DKInsReplicaTabBar：与实时 Dock 100% 共享系统 _UITabBarItemPlatterView + _UILiquidLensView 渲染管线
    if (_usesLiquidGlass && _nativeTabBar && _nativeItems.count == 5 && !CGRectIsEmpty(_nativeTabBar.bounds)) {
        [UIView performWithoutAnimation:^{
            [CATransaction begin];
            [CATransaction setDisableActions:YES];

            if (self->_nativePlatter && CGRectGetWidth(self->_nativePlatter.bounds) > 10.0
                && CGRectGetHeight(self->_nativePlatter.bounds) > 10.0) {
                UIView *liveLens = DKInsDockFindSubviewByClassSubstring(self->_nativePlatter, @"_UILiquidLensView", 0);
                if (liveLens && liveLens.superview && !CGRectIsEmpty(liveLens.bounds)) {
                    CGRect lensInPlatter = [liveLens convertRect:liveLens.bounds toView:self->_nativePlatter];
                    CGFloat pw = CGRectGetWidth(self->_nativePlatter.bounds);
                    CGFloat ph = CGRectGetHeight(self->_nativePlatter.bounds);
                    host.liveLensNormalizedRect = CGRectMake(lensInPlatter.origin.x / pw,
                                                             lensInPlatter.origin.y / ph,
                                                             lensInPlatter.size.width / pw,
                                                             lensInPlatter.size.height / ph);
                    host.hasLiveLensNormalizedRect = YES;
                }
            }

            if (self->_nativeTabButtons.count > 0) {
                NSMutableArray<NSValue *> *xforms = [NSMutableArray arrayWithCapacity:self->_nativeTabButtons.count];
                NSMutableArray<NSNumber *> *alphas = [NSMutableArray arrayWithCapacity:self->_nativeTabButtons.count];
                for (UIView *btn in self->_nativeTabButtons) {
                    [xforms addObject:[NSValue valueWithCATransform3D:btn.layer.sublayerTransform]];
                    [alphas addObject:@(btn.alpha)];
                }
                host.buttonSublayerTransforms = xforms;
                host.buttonAlphas = alphas;
            }

            DKInsReplicaTabBar *repBar = [[DKInsReplicaTabBar alloc] initWithFrame:CGRectZero];
            repBar.userInteractionEnabled = NO;
            repBar.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
            repBar.backgroundColor = UIColor.clearColor;
            repBar.clipsToBounds = NO;
            repBar.translucent = YES;
            repBar.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
            repBar.itemPositioning = UITabBarItemPositioningFill;
            repBar.overrideUserInterfaceStyle = targetStyle;
            repBar.tintColor = self->_nativeTabBar.tintColor;
            repBar.unselectedItemTintColor = self->_nativeTabBar.unselectedItemTintColor;
            repBar.lockedSafeAreaInsets = self->_nativeTabBar.window ? self->_nativeTabBar.safeAreaInsets : self.safeAreaInsets;
            repBar.hasLockedSafeAreaInsets = YES;

            NSMutableArray<UITabBarItem *> *clonedItems = [NSMutableArray arrayWithCapacity:self->_nativeItems.count];
            for (UITabBarItem *src in self->_nativeItems) {
                UITabBarItem *item = [[UITabBarItem alloc] initWithTitle:nil image:src.image tag:src.tag];
                item.selectedImage = src.selectedImage;
                item.accessibilityLabel = src.accessibilityLabel;
                item.imageInsets = src.imageInsets;
                [clonedItems addObject:item];
            }
            repBar.items = clonedItems;
            NSInteger selIdx = MAX(0, MIN((NSInteger)clonedItems.count - 1, (NSInteger)self->_selectedTab));
            repBar.selectedItem = clonedItems[(NSUInteger)selIdx];
            repBar.bounds = self->_nativeTabBar.bounds;
            repBar.center = self->_nativeTabBar.center;
            repBar.transform = self->_nativeTabBar.transform;

            if (self->_directBadgeLabel && !self->_directBadgeLabel.hidden
                && self->_directBadgeLabel.superview == self->_nativeTabBar) {
                UILabel *repBadge = [[UILabel alloc] initWithFrame:self->_directBadgeLabel.frame];
                repBadge.userInteractionEnabled = NO;
                repBadge.font = self->_directBadgeLabel.font;
                repBadge.text = self->_directBadgeLabel.text;
                repBadge.textColor = self->_directBadgeLabel.textColor;
                repBadge.backgroundColor = self->_directBadgeLabel.backgroundColor;
                repBadge.textAlignment = NSTextAlignmentCenter;
                repBadge.layer.cornerRadius = self->_directBadgeLabel.layer.cornerRadius;
                repBadge.layer.masksToBounds = YES;
                repBadge.alpha = self->_directBadgeLabel.alpha;
                [repBar addSubview:repBadge];
            }

            __weak DKInsTransitionReplicaHostView *weakHost = host;
            repBar.onNeedsSync = ^{
                [weakHost syncReplicaNow];
            };
            host.replicaBar = repBar;
            [host addSubview:repBar];
            [host syncReplicaNow];

            [CATransaction commit];
        }];
    }

    return replica;
}

- (UIImage *)transitionImage {
    if (CGRectIsEmpty(self.bounds)) return nil;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.opaque = NO;
    CGFloat screenScale = self.window.windowScene.screen.scale;
    format.scale = screenScale > 0.0 ? screenScale : UIScreen.mainScreen.scale;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:self.bounds format:format];
    [self refreshButtonImages];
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
        CGRect cap = CGRectZero;
        if (self->_nativeTabBarReady && self->_nativePlatter && self->_nativePlatter.superview
            && !CGRectIsEmpty(self->_nativePlatter.bounds)) {
            cap = [self->_nativePlatter convertRect:self->_nativePlatter.bounds toView:self];
        }
        if (CGRectIsEmpty(cap) || cap.size.width <= 2.0 || cap.size.height <= 2.0) {
            cap = [self capsuleFrameInSelf];
        }
        if (CGRectIsEmpty(cap) || cap.size.width <= 2.0 || cap.size.height <= 2.0) {
            cap = [self restCapsuleFrame];
        }
        if (CGRectIsEmpty(cap)) return;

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
        if (self->_nativeTabBarReady && self->_nativePlatter && self->_nativePlatter.superview) {
            UIView *liveSel = DKInsFindSelectionViewInPlatter(self->_nativePlatter, 0);
            if (liveSel && liveSel.superview && !CGRectIsEmpty(liveSel.bounds)) {
                pill = [liveSel convertRect:liveSel.bounds toView:self];
            }
        }
        if (CGRectIsEmpty(pill) || pill.size.width <= 2.0 || pill.size.height <= 2.0) {
            CGRect pillLocal = [self pillFrameForTab:self->_selectedTab inCapsuleSize:cap.size];
            pill = CGRectOffset(pillLocal, CGRectGetMinX(cap), CGRectGetMinY(cap));
        }
        UIBezierPath *pillPath = [UIBezierPath bezierPathWithRoundedRect:pill cornerRadius:pill.size.height * 0.5];
        if (!self->_lightAppearance && clearPlatter) {
            // 挖除选中槽上方的 [32,32,32] 清透白雾并叠一层暗透镜底，使黑底视频上呈纯黑 RGB(0,0,0)，与实时 CABackdropLayer 完全一致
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

        NSUInteger count = self->_buttons.count;
        NSArray<NSNumber *> *liveCenters = (self->_nativeTabBarReady && self->_nativePlatter)
            ? DKInsLiveButtonCentersInCapsule(self->_nativePlatter, cap, self, count) : nil;
        CGFloat pillInset = MIN(kDKInsDockPillInset, MIN(cap.size.width * 0.06, cap.size.height * 0.14));
        CGFloat slotW = count > 0 ? (MAX(5.0, cap.size.width - pillInset * 2.0) / (CGFloat)count) : cap.size.width;
        UIColor *activeTint = self->_lightAppearance
            ? [UIColor colorWithRed:18.0 / 255.0 green:20.0 / 255.0 blue:26.0 / 255.0 alpha:1.0]
            : UIColor.whiteColor;
        UIColor *inactiveTint = self->_lightAppearance
            ? [UIColor colorWithRed:18.0 / 255.0 green:20.0 / 255.0 blue:26.0 / 255.0 alpha:0.88]
            : [UIColor colorWithWhite:1.0 alpha:0.96];
        for (NSUInteger i = 0; i < count; i++) {
            BOOL isSel = ((DKInsBottomTab)i == self->_selectedTab);
            UIImage *img = nil;
            if (self->_nativeTabBar && i < self->_nativeTabBar.items.count) {
                UITabBarItem *item = self->_nativeTabBar.items[i];
                img = isSel ? (item.selectedImage ?: item.image) : (item.image ?: item.selectedImage);
            }
            if (!img) {
                UIButton *srcBtn = self->_buttons[i];
                img = [srcBtn imageForState:(isSel ? UIControlStateSelected : UIControlStateNormal)]
                    ?: [srcBtn imageForState:UIControlStateNormal];
            }
            if (!img) continue;
            UIImage *drawImg = img;
            if (img.renderingMode == UIImageRenderingModeAlwaysTemplate) {
                drawImg = [img imageWithTintColor:(isSel ? activeTint : inactiveTint)
                                    renderingMode:UIImageRenderingModeAlwaysOriginal];
            }
            CGSize sz = drawImg.size;
            CGFloat localCX = liveCenters ? liveCenters[i].doubleValue : (pillInset + slotW * ((CGFloat)i + 0.5));
            CGFloat cx = CGRectGetMinX(cap) + localCX;
            CGFloat cy = CGRectGetMidY(cap);
            CGRect dst = CGRectMake(cx - sz.width * 0.5, cy - sz.height * 0.5, sz.width, sz.height);
            [drawImg drawInRect:dst blendMode:kCGBlendModeNormal alpha:(isSel ? 1.0 : 0.96)];
        }

        if (self->_directBadgeLabel && !self->_directBadgeLabel.hidden && self->_directBadgeLabel.superview
            && self->_directBadgeLabel.text.length > 0) {
            CGRect badgeRect = [self->_directBadgeLabel.superview convertRect:self->_directBadgeLabel.frame toView:self];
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
            BOOL styleChanged = (self->_nativeTabBar.overrideUserInterfaceStyle != targetStyle);
            self->_nativeTabBar.overrideUserInterfaceStyle = targetStyle;
            self->_nativeTabBar.tintColor = light
                ? [UIColor colorWithRed:18.0 / 255.0 green:20.0 / 255.0 blue:26.0 / 255.0 alpha:1.0]
                : UIColor.whiteColor;
            self->_nativeTabBar.unselectedItemTintColor = light
                ? [UIColor colorWithRed:18.0 / 255.0 green:20.0 / 255.0 blue:26.0 / 255.0 alpha:0.88]
                : [UIColor colorWithWhite:1.0 alpha:0.96];
            if (styleChanged) {
                self->_nativeTabBarReady = NO;
                [self->_nativeTabBar setNeedsLayout];
                [self setNeedsLayout];
            }
            [self applyNativePlatterGlassIfNeeded];
        }

        if (self->_nativeTabBarReady) return;

        [self applyFallbackGlassMaterial];
    };

    if (animated && _materialInitialized && !UIAccessibilityIsReduceMotionEnabled()) {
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

- (void)refreshButtonImages {
    BOOL lightInk = !_lightAppearance;
    for (NSInteger i = 0; i < (NSInteger)_buttons.count; i++) {
        BOOL sel = (i == (NSInteger)_selectedTab);
        UIImage *unselectedImg = [DKInstagramIconView dockIconImageForKind:(DKInstagramDockIconKind)i
                                                                  selected:NO
                                                                  lightInk:lightInk
                                                                      side:kDKInsDockIconSide];
        UIImage *selectedImg = [DKInstagramIconView dockIconImageForKind:(DKInstagramDockIconKind)i
                                                                selected:YES
                                                                lightInk:lightInk
                                                                    side:kDKInsDockIconSide];
        [_buttons[i] setImage:(sel ? selectedImg : unselectedImg) forState:UIControlStateNormal];
        if (i < (NSInteger)_nativeItems.count) {
            UITabBarItem *item = _nativeItems[i];
            // UIKit shows the base platter while its selected-content portal
            // is detached during push/pop. Both must carry the active glyph.
            UIImage *base = sel ? selectedImg : unselectedImg;
            if (item.image != base) item.image = base;
            if (item.selectedImage != selectedImg) item.selectedImage = selectedImg;
        }
    }
}

- (CGRect)restCapsuleFrame {
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 1.0 || h <= 1.0) return CGRectZero;
    CGFloat baseCapW = MIN(kDKInsDockMaxWidth, MAX(240.0, w - kDKInsDockHorizontalInset * 2.0));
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
    CGFloat innerW = MAX(1.0, capSize.width - kDKInsDockPillInset * 2.0);
    CGFloat slotW = innerW / 5.0;
    CGFloat pillH = MAX(1.0, capSize.height - kDKInsDockPillInset * 2.0);
    NSInteger idx = MAX(0, MIN(4, (NSInteger)tab));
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
    CGRect rest = [self restCapsuleFrame];
    if (CGRectIsEmpty(rest)) return;

    CGFloat safeBottom = self.safeAreaInsets.bottom;
    BOOL geometryChanged = (!CGRectEqualToRect(_lastLaidOutBounds, self.bounds)
                            || fabs(_lastSafeBottom - safeBottom) > 0.25);

    // 1. 仅在容器几何真正变化或底板未就绪时才执行原生 UITabBar 两遍实测，避免高频重排造成点击/滑动掉帧！
    if (_nativeTabBar && (geometryChanged || !_nativeTabBarReady || !_nativePlatter || _nativePlatter.superview == nil)) {
        _syncingNativeLayout = YES;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        @try {
            CGFloat barW = CGRectGetWidth(self.bounds);
            CGFloat barH = CGRectGetHeight(self.bounds);
            CGFloat baseCapW = MIN(kDKInsDockMaxWidth, MAX(240.0, barW - kDKInsDockHorizontalInset * 2.0));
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
                if (fabs(CGRectGetWidth(_nativeTabBar.bounds) - targetBarW) > 0.25
                    || fabs(CGRectGetHeight(_nativeTabBar.bounds) - barH) > 0.25) {
                    _nativeTabBar.bounds = desiredBounds;
                }
                [_nativeTabBar layoutIfNeeded];
                [self syncNativePlatterAndButtons];
                if (!_nativeTabBarReady) break;
            }

            if (_nativeTabBarReady && CGRectGetWidth(_nativePlatterInBar) > 10.0 && CGRectGetHeight(_nativePlatterInBar) > 10.0) {
                CGFloat platterW = CGRectGetWidth(_nativePlatterInBar);
                CGFloat platterH = CGRectGetHeight(_nativePlatterInBar);
                if (isDefaultSize) {
                    CGFloat baseScale = MIN(rest.size.height / platterH, rest.size.width / platterW);
                    baseScale = MAX(0.72, MIN(1.05, baseScale));
                    _nativeBaseScaleX = baseScale;
                    _nativeBaseScaleY = baseScale;
                } else {
                    _nativeBaseScaleX = MAX(0.05, MIN(5.0, rest.size.width / platterW));
                    _nativeBaseScaleY = MAX(0.05, MIN(5.0, rest.size.height / platterH));
                }

                CGFloat platterMidX = CGRectGetMidX(_nativePlatterInBar);
                CGFloat platterMidY = CGRectGetMidY(_nativePlatterInBar);
                CGFloat barMidX = CGRectGetMidX(_nativeTabBar.bounds);
                CGFloat barMidY = CGRectGetMidY(_nativeTabBar.bounds);
                _nativeHostAtRest = CGPointMake(CGRectGetMidX(rest) + (barMidX - platterMidX) * _nativeBaseScaleX,
                                                CGRectGetMidY(rest) + (barMidY - platterMidY) * _nativeBaseScaleY);
            }
        } @finally {
            [CATransaction commit];
            _syncingNativeLayout = NO;
        }
    }

    if (geometryChanged || !_nativeTabBarReady) {
        // 2. 布局兜底液态胶囊（iOS < 26、首帧过渡或左右滑进出主页转场）
        [self layoutFallbackCapsuleForRest:rest];
    }

    _lastLaidOutBounds = self.bounds;
    _lastSafeBottom = safeBottom;

    [self layoutDirectBadge];
    if (geometryChanged) {
        _atRestApplied = NO;
        _macroCapsuleFrame = rest;
        _layoutCapsuleFrame = rest;
    }
    [self applyCurrentDockPose];
}

- (void)layoutDirectBadge {
    if (!_badgeValue) {
        _directBadgeLabel.hidden = YES;
        return;
    }
    _directBadgeLabel.hidden = NO;

    CGPoint directCenter = CGPointZero;
    if (_nativeTabBarReady && !CGRectIsEmpty(_nativePlatterInBar)) {
        CGFloat slotW = CGRectGetWidth(_nativePlatterInBar) / 5.0;
        directCenter = CGPointMake(CGRectGetMinX(_nativePlatterInBar) + slotW * 2.5,
                                   CGRectGetMidY(_nativePlatterInBar));
        if (_directBadgeLabel.superview != _nativeTabBar) {
            [_nativeTabBar addSubview:_directBadgeLabel];
        }
        [_nativeTabBar bringSubviewToFront:_directBadgeLabel];
    } else {
        CGRect directFrame = _buttons[DKInsBottomTabDirect].frame;
        directCenter = CGPointMake(CGRectGetMidX(directFrame), CGRectGetMidY(directFrame));
        if (_directBadgeLabel.superview != _capsuleContainer) {
            [_capsuleContainer addSubview:_directBadgeLabel];
        }
        [_capsuleContainer bringSubviewToFront:_directBadgeLabel];
    }

    if (_badgeValue.length == 0) {
        CGFloat dot = 8.0;
        _directBadgeLabel.text = @"";
        _directBadgeLabel.frame = CGRectMake(directCenter.x + 7.0, directCenter.y - 14.0, dot, dot);
        _directBadgeLabel.layer.cornerRadius = dot * 0.5;
    } else {
        _directBadgeLabel.text = _badgeValue;
        CGSize sz = [_directBadgeLabel sizeThatFits:CGSizeMake(40.0, 17.0)];
        CGFloat bh = 17.0;
        CGFloat bw = MAX(bh, ceil(sz.width) + 8.0);
        _directBadgeLabel.frame = CGRectMake(directCenter.x + 5.0, directCenter.y - 16.0, bw, bh);
        _directBadgeLabel.layer.cornerRadius = bh * 0.5;
    }
}

- (void)setSelectedTab:(DKInsBottomTab)selectedTab animated:(BOOL)animated {
    if (selectedTab < DKInsBottomTabHome || selectedTab > DKInsBottomTabProfile) return;
    DKInsBottomTab prevTab = _selectedTab;
    BOOL changed = (prevTab != selectedTab);
    _selectedTab = selectedTab;

    if (_nativeTabBar && (NSUInteger)selectedTab < _nativeItems.count) {
        UITabBarItem *targetItem = _nativeItems[selectedTab];
        if (_nativeTabBar.selectedItem != targetItem) {
            _nativeTabBar.selectedItem = targetItem;
        }
    }

    if (changed) [self refreshButtonImages];

    if (!changed || (_nativeTabBarReady)) return;

    CGRect targetPill = [self pillFrameForTab:selectedTab inCapsuleSize:_capsuleContainer.bounds.size];
    if (CGRectIsEmpty(targetPill)) return;

    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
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
        swell.values = @[ @1.00, @1.06, @1.00 ];
        swell.keyTimes = @[ @0.00, @0.42, @1.00 ];
        swell.duration = 0.26;
        swell.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.22f :0.94f :0.32f :1.0f];
        if (@available(iOS 15.0, *)) {
            swell.preferredFrameRateRange = CAFrameRateRangeMake(80.0f, 120.0f, 120.0f);
        }
        [_selectionPill.layer removeAnimationForKey:@"dk.insGlassLensSwell"];
        [_selectionPill.layer addAnimation:swell forKey:@"dk.insGlassLensSwell"];

        [UIView animateWithDuration:0.28 delay:0.0 usingSpringWithDamping:0.90 initialSpringVelocity:0.20
                            options:options animations:move completion:nil];
    } else {
        _selectionPill.transform = CGAffineTransformIdentity;
        _selectionPill.bounds = CGRectMake(0.0, 0.0, targetPill.size.width, targetPill.size.height);
        _selectionPill.center = CGPointMake(CGRectGetMidX(targetPill), CGRectGetMidY(targetPill));
        _selectionPill.layer.cornerRadius = targetPill.size.height * 0.5;
    }
}

- (void)setHideBadgeWhenCompact:(BOOL)hideBadgeWhenCompact {
    if (_hideBadgeWhenCompact == hideBadgeWhenCompact) return;
    _hideBadgeWhenCompact = hideBadgeWhenCompact;
    _atRestApplied = NO;
    [self applyCurrentDockPose];
}

- (void)setDirectBadgeValue:(NSString *)badgeValue {
    if (_badgeValue == badgeValue || [_badgeValue isEqualToString:badgeValue]) return;
    _badgeValue = [badgeValue copy];
    [self layoutDirectBadge];
    _atRestApplied = NO;
    [self applyCurrentDockPose];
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

- (void)applyDockFrame:(DKDockFrame)frame siriai:(BOOL)siriai materialProgress:(double)materialProgress {
    if (frame.physicsDisabled && !_dockFrame.physicsDisabled) {
        [_selectionPill.layer removeAnimationForKey:@"dk.insGlassLensSwell"];
    }
    _dockFrame = frame;
    _siriaiMode = siriai;
    _hideSiriaiLine = NO;
    _siriaiMaterialProgress = isfinite(materialProgress)
        ? fmax(1.0, fmin(DKSiriaiHiddenProgress, materialProgress)) : 1.0;
    [self applyCurrentDockPose];
}

- (CGRect)layoutCapsuleFrameInSelf {
    return CGRectIsEmpty(_layoutCapsuleFrame) ? [self capsuleFrameInSelf] : _layoutCapsuleFrame;
}

- (void)applyIconChoreographySX:(CGFloat)sx
                             sy:(CGFloat)sy
                      iconScale:(CGFloat)iconScale
                      iconAlpha:(CGFloat)iconAlpha
                          frame:(DKDockFrame)f {
    CGFloat safeSx = MAX(0.05, sx);
    CGFloat safeSy = MAX(0.05, sy);
    CGFloat safeGlyph = MAX(0.05, iconScale);
    CGFloat counterX = safeGlyph / safeSx;
    CGFloat counterY = safeGlyph / safeSy;
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled() || f.physicsDisabled;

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
            if (!CATransform3DEqualToTransform(btn.layer.sublayerTransform, t)) {
                btn.layer.sublayerTransform = t;
            }
            if (fabs(btn.alpha - iconAlpha) > 0.002) {
                btn.alpha = iconAlpha;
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
        if (!CATransform3DEqualToTransform(btn.imageView.layer.sublayerTransform, iconT)) {
            btn.imageView.layer.sublayerTransform = iconT;
        }
        if (fabs(btn.alpha - iconAlpha) > 0.002) {
            btn.alpha = iconAlpha;
        }
    }
}

- (void)applyCurrentDockPose {
    CGRect rest = [self restCapsuleFrame];
    if (CGRectIsEmpty(rest)) return;

    DKDockFrame f = _dockFrame;
    double rawP = fmax(-0.08, fmin(1.08, f.progress));
    double p = fmax(0.0, fmin(1.0, rawP));
    double overtravel = rawP - p;

    BOOL atRest = (fabs(rawP) <= 0.0004 && fabs(f.shellY) < 0.03 && fabs(f.shellX) < 0.03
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
            if (_nativeTabBar.alpha != 1.0) _nativeTabBar.alpha = 1.0;
            if (!_nativeTabBar.userInteractionEnabled) _nativeTabBar.userInteractionEnabled = YES;
            if (_nativePlatter && _nativePlatter.alpha != 1.0) _nativePlatter.alpha = 1.0;
            for (UIView *hv in _nativeHighlightViews) {
                if (hv.alpha != 1.0) hv.alpha = 1.0;
            }
            if (_nativeLensCarrier && _nativeLensCarrier.opacity != 1.0f) _nativeLensCarrier.opacity = 1.0f;
            if (_directBadgeLabel.alpha != 1.0) _directBadgeLabel.alpha = 1.0;
            DKInsDockSetMaterialTransform(&_nativeShellPose, nil, CATransform3DIdentity);
            DKInsDockSetMaterialTransform(&_nativeLensPose, nil, CATransform3DIdentity);
            for (UIView *btn in _nativeTabButtons) {
                if (!CATransform3DIsIdentity(btn.layer.sublayerTransform)) {
                    btn.layer.sublayerTransform = CATransform3DIdentity;
                }
                if (btn.alpha != 1.0) btn.alpha = 1.0;
            }
        } else {
            _capsuleContainer.transform = CGAffineTransformIdentity;
            _capsuleContainer.alpha = 1.0;
            _capsuleContainer.userInteractionEnabled = YES;
            _glassView.layer.sublayerTransform = CATransform3DIdentity;
            _selectionPill.layer.sublayerTransform = CATransform3DIdentity;
            if (_directBadgeLabel.alpha != 1.0) _directBadgeLabel.alpha = 1.0;
            for (UIButton *btn in _buttons) {
                btn.imageView.layer.sublayerTransform = CATransform3DIdentity;
                if (btn.alpha != 1.0) btn.alpha = 1.0;
            }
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
        _atRestApplied = YES;
        [CATransaction commit];
        return;
    }
    if (_atRestApplied || f.phase == DKDockContact || f.phase == DKDockRest) {
        _motionAnchorProgress = (p >= 0.5) ? 1.0 : 0.0;
    }
    _atRestApplied = NO;

    // 1. 单调起手锚点微交互→宏观过渡交接：微幅原地拉扯（travel < 0.03）保持 100% Q 弹，跨态行程单调平滑收敛至 0，彻底消除近终点 0.78->1.0 / 0.22->0.0 二次脉冲微颤！
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled() || f.physicsDisabled;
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

        DKSiriaiLiquidGeometry sShape = DKSiriaiLiquidShape(
            rest.size.width, rest.size.height, 0.0, 0.0, bottomLimit,
            p, matP, f.directionBlend, reduceMotion ? 0.0 : (f.strain * 0.88 * microHandoff));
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
        dockInteractive = (p < 0.55);

        CGFloat lineW = (CGFloat)fmax(64.0, sShape.width);
        CGFloat lineH = (CGFloat)fmax(3.5, fmin(5.0, sShape.height));
        _siriaiLineLayer.bounds = CGRectMake(0.0, 0.0, lineW, lineH);
        _siriaiLineLayer.position = CGPointMake(CGRectGetMidX(rest) + dx * 0.35,
                                                CGRectGetMinY(rest) + (CGFloat)sShape.centerY);
        _siriaiLineLayer.cornerRadius = lineH * 0.5;
        float lineOp = _hideSiriaiLine ? 0.0f : (float)fmax(0.0, fmin(1.0, sShape.whiteAmount * sShape.surfaceAlpha));
        _siriaiLineLayer.opacity = lineOp;
    } else {
        int isHeld = (f.phase == DKDockContact || f.phase == DKDockTracking || f.phase == DKDockReversing) ? 1 : 0;
        double inferredGoal = (fabs(f.velocity) > 0.08) ? (f.velocity > 0.0 ? 1.0 : 0.0) : (p >= 0.5 ? 1.0 : 0.0);
        double hudP = f.settled ? p : DKTikTokResolveCalmHUDProgress(p, _motionAnchorProgress, inferredGoal, isHeld, 0);
        DKTikTokLiquidOptics layoutOptics = {0};
        DKTikTokDockGeometry layoutShape = DKTikTokDockShapeLiquid(
            rest.size.width, rest.size.height, rest.size.width * 0.81, 0.0, 0.0, 1.0, bottomLimit,
            hudP, 0.0, 0.0, f.directionBlend, _lightAppearance ? 1 : 0, 1, &layoutOptics);
        layoutSx = (CGFloat)fmax(0.72, layoutShape.scaleX);
        layoutSy = (CGFloat)fmax(0.72, layoutShape.scaleY);
        layoutDy = (CGFloat)(layoutShape.capsuleCenterY - rest.size.height * 0.5);

        double liveMicro = reduceMotion ? 0.0
            : DKTikTokResolveBodyMicroDrive(f.strain, f.velocity, f.fingerVelocity, travelFromAnchor, isHeld);
        double liveTension = reduceMotion ? 0.0
            : DKDockLimit((f.velocity * 0.16 + f.strain * 0.52) * (0.28 + 0.72 * microHandoff), -1.0, 1.0);
        DKTikTokLiquidOptics optics = {0};
        DKTikTokDockGeometry shape = DKTikTokDockShapeLiquid(
            rest.size.width, rest.size.height, rest.size.width * 0.81, 0.0, 0.0, 1.0, bottomLimit,
            rawP, liveTension, liveMicro, f.directionBlend,
            _lightAppearance ? 1 : 0, reduceMotion ? 1 : 0, &optics);
        sx = (CGFloat)fmax(0.72, shape.scaleX);
        sy = (CGFloat)fmax(0.72, shape.scaleY);
        iconScale = (CGFloat)fmax(0.76, fmin(1.08, shape.iconScale));
        dx = (CGFloat)f.shellX;
        CGFloat macroDy = (CGFloat)(shape.capsuleCenterY - rest.size.height * 0.5);
        CGFloat microDy = (CGFloat)(f.shellY * (0.30 + 0.70 * microHandoff));
        dy = macroDy + microDy;
        glassAlpha = 1.0;
        iconAlpha = 1.0;
        dockInteractive = YES;
        _siriaiLineLayer.opacity = 0.0f;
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
    CGFloat visW = restVisW * sx;
    CGFloat visH = restVisH * sy;
    CGFloat capMidX = CGRectGetMidX(rest) + dx;
    CGFloat capMidY = CGRectGetMidY(rest) + dy;
    _macroCapsuleFrame = CGRectMake(capMidX - visW * 0.5, capMidY - visH * 0.5, visW, visH);

    CGFloat layW = restVisW * layoutSx;
    CGFloat layH = restVisH * layoutSy;
    CGFloat layMidX = CGRectGetMidX(rest);
    CGFloat layMidY = CGRectGetMidY(rest) + layoutDy;
    _layoutCapsuleFrame = CGRectMake(layMidX - layW * 0.5, layMidY - layH * 0.5, layW, layH);

    // 3. 液态玻璃纯 2D 仿射连续亚像素弹性变形（去除 m14 非仿射透视与 m12/m21 斜切以保持硬件 2D 合成快路径，
    //    同时彻底废除原先 0.05pt / 0.001 阶梯取整与 0.08pt 硬死区跳变，以 C1 平滑斜坡实现 120Hz 零锯齿丝滑形变）
    CATransform3D glass3D = CATransform3DIdentity;
    CGFloat visibleGlass = (CGFloat)DKDockLimit((visH - 8.0) / 18.0, 0.0, 1.0);
    if (!reduceMotion && visibleGlass > 1e-4) {
        DKDockGlassWarp warp = DKDockGlassProject(f, rest.size.width, visH, MAX(0.05, renderSy));
        double dSx = (warp.scaleX - 1.0) * 0.78;
        double dSy = (warp.scaleY - 1.0) * 1.15;
        double tx2D = warp.offsetX * 0.58;
        double ty2D = warp.offsetY * 1.10;
        double warpMag = fmax(fmax(fabs(dSx), fabs(dSy)) / 0.0012,
                              fmax(fabs(tx2D), fabs(ty2D)) / 0.045);
        if (warpMag > 0.15) {
            double ramp = DKSiriaiSmoothstep(0.15, 1.0, fmin(1.0, warpMag));
            glass3D.m11 = (CGFloat)(1.0 + dSx * ramp);
            glass3D.m22 = (CGFloat)(1.0 + dSy * ramp);
            glass3D.m41 = (CGFloat)(tx2D * ramp);
            glass3D.m42 = (CGFloat)(ty2D * ramp);
        }
    }

    if (useNative) {
        CGFloat barMidX = CGRectGetMidX(_nativeTabBar.bounds);
        CGFloat barMidY = CGRectGetMidY(_nativeTabBar.bounds);
        CGFloat platterMidX = CGRectGetMidX(_nativePlatterInBar);
        CGFloat platterMidY = CGRectGetMidY(_nativePlatterInBar);
        CGFloat scaleX = _nativeBaseScaleX * renderSx;
        CGFloat scaleY = _nativeBaseScaleY * renderSy;
        CGPoint barCenter = CGPointMake(capMidX + (barMidX - platterMidX) * scaleX,
                                        capMidY + (barMidY - platterMidY) * scaleY);
        CGAffineTransform barT = CGAffineTransformMakeScale(scaleX, scaleY);
        if (!CGAffineTransformEqualToTransform(_nativeTabBar.transform, barT)) {
            _nativeTabBar.transform = barT;
        }
        if (fabs(_nativeTabBar.center.x - barCenter.x) > 0.0005
            || fabs(_nativeTabBar.center.y - barCenter.y) > 0.0005) {
            _nativeTabBar.center = barCenter;
        }
        _nativeTabBar.userInteractionEnabled = dockInteractive;
        // 同步隐藏原生选区透镜与 DestOutView，并在玻璃完全收成细短线后彻底隐去 _nativeTabBar，消除小横条残余黑块。
        CGFloat barAlpha = (glassAlpha <= 0.004) ? 0.0 : 1.0;
        if (fabs(_nativeTabBar.alpha - barAlpha) > 0.002) {
            _nativeTabBar.alpha = barAlpha;
        }
        if (_nativePlatter && fabs(_nativePlatter.alpha - glassAlpha) > 0.002) {
            _nativePlatter.alpha = glassAlpha;
        }
        CGFloat lensAlpha = MIN(glassAlpha, iconAlpha);
        for (UIView *hv in _nativeHighlightViews) {
            if (fabs(hv.alpha - lensAlpha) > 0.002) hv.alpha = lensAlpha;
        }
        if (_nativeLensCarrier && fabsf(_nativeLensCarrier.opacity - (float)lensAlpha) > 0.002f) {
            _nativeLensCarrier.opacity = (float)lensAlpha;
        }
        CGFloat badgeAlpha = iconAlpha * (_hideBadgeWhenCompact ? (CGFloat)(1.0 - DKSiriaiSmoothstep(0.12, 0.48, p)) : 1.0);
        if (fabs(_directBadgeLabel.alpha - badgeAlpha) > 0.002) {
            _directBadgeLabel.alpha = badgeAlpha;
        }

        DKInsDockSetMaterialTransform(&_nativeShellPose, _nativePlatter.layer, glass3D);
        CATransform3D lens3D = CATransform3DIdentity;
        if (!reduceMotion && visibleGlass > 1e-4 && _nativeLensCarrier) {
            CGFloat invX = 1.0 / MAX(0.05, scaleX);
            CGFloat invY = 1.0 / MAX(0.05, scaleY);
            CGFloat lx = MAX(-4.5, MIN(4.5, visibleGlass * (CGFloat)f.pillLagX * invX));
            CGFloat ly = MAX(-2.4, MIN(2.4, visibleGlass * (CGFloat)f.pillLagY * invY));
            if (fabs(lx) > 0.01 || fabs(ly) > 0.01) {
                lens3D = CATransform3DMakeTranslation(lx, ly, 0.0);
            }
        }
        DKInsDockSetMaterialTransform(&_nativeLensPose, _nativeLensCarrier, lens3D);
    } else {
        CGAffineTransform xform = CGAffineTransformScale(CGAffineTransformMakeTranslation(dx, dy), renderSx, renderSy);
        _capsuleContainer.transform = xform;
        _capsuleContainer.alpha = glassAlpha;
        _capsuleContainer.userInteractionEnabled = dockInteractive;
        CGFloat badgeAlpha = iconAlpha * (_hideBadgeWhenCompact ? (CGFloat)(1.0 - DKSiriaiSmoothstep(0.12, 0.48, p)) : 1.0);
        if (fabs(_directBadgeLabel.alpha - badgeAlpha) > 0.002) {
            _directBadgeLabel.alpha = badgeAlpha;
        }
        if (!CATransform3DEqualToTransform(_glassView.layer.sublayerTransform, glass3D)) {
            _glassView.layer.sublayerTransform = glass3D;
        }
        CATransform3D pill3D = CATransform3DIdentity;
        if (!reduceMotion && visibleGlass > 1e-4) {
            CGFloat lx = MAX(-4.5, MIN(4.5, visibleGlass * (CGFloat)f.pillLagX / MAX(0.25, renderSx)));
            CGFloat ly = MAX(-2.4, MIN(2.4, visibleGlass * (CGFloat)f.pillLagY / MAX(0.25, renderSy)));
            if (fabs(lx) > 0.01 || fabs(ly) > 0.01) {
                pill3D = CATransform3DMakeTranslation(lx, ly, 0.0);
            }
        }
        if (!CATransform3DEqualToTransform(_selectionPill.layer.sublayerTransform, pill3D)) {
            _selectionPill.layer.sublayerTransform = pill3D;
        }
    }

    // 4. 图标 1:1 反向等比防压扁与双轴惯性滞后
    [self applyIconChoreographySX:renderSx sy:renderSy iconScale:iconScale iconAlpha:iconAlpha frame:f];

    [CATransaction commit];
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.isHidden || self.alpha < 0.01) return nil;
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
    if (UIAccessibilityIsReduceMotionEnabled() || _dockFrame.physicsDisabled || _nativeTabButtons.count == 0) return;
    CGFloat expectedX = ((CGFloat)MAX(0, MIN(4, (NSInteger)tab)) + 0.5) / 5.0;
    NSUInteger count = MIN(_nativeButtonSlotCount, _nativeTabButtons.count);
    for (NSUInteger i = 0; i < count; i++) {
        if (fabs(_nativeButtonSlots[i] - expectedX) > 0.11) continue;
        UIView *btn = _nativeTabButtons[i];
        UIView *glyph = nil;
        for (UIView *sub in btn.subviews) {
            if ([sub isKindOfClass:UIImageView.class]) { glyph = sub; break; }
        }
        UIView *target = glyph ?: btn;
        [target.layer removeAnimationForKey:@"dye.interaction.dockHover"];
        CATransform3D p0 = CATransform3DMakeScale(0.80, 0.80, 1.0);
        p0.m42 = 1.0;
        CATransform3D p1 = CATransform3DMakeScale(1.24, 1.24, 1.0);
        p1.m42 = -3.4;
        CATransform3D p2 = CATransform3DMakeScale(0.96, 0.96, 1.0);
        p2.m42 = 0.4;
        CAKeyframeAnimation *drop = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
        drop.additive = YES;
        drop.values = @[
            [NSValue valueWithCATransform3D:p0],
            [NSValue valueWithCATransform3D:p1],
            [NSValue valueWithCATransform3D:p2],
            [NSValue valueWithCATransform3D:CATransform3DIdentity],
        ];
        drop.duration = 0.36;
        CAMediaTimingFunction *soft = [CAMediaTimingFunction functionWithControlPoints:0.25f :0.85f :0.30f :1.0f];
        CAMediaTimingFunction *decel = [CAMediaTimingFunction functionWithControlPoints:0.22f :1.0f :0.36f :1.0f];
        drop.timingFunctions = @[ soft, soft, decel ];
        if (@available(iOS 15.0, *)) {
            drop.preferredFrameRateRange = CAFrameRateRangeMake(80.0f, 120.0f, 120.0f);
        }
        [target.layer addAnimation:drop forKey:@"dk.insTabGlyphPulse"];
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
            if ((NSUInteger)self->_selectedTab < self->_nativeItems.count) {
                self->_nativeTabBar.selectedItem = self->_nativeItems[self->_selectedTab];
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

#pragma mark - 兜底按钮克制触感按压反馈（iOS < 26）

- (void)handleTabDown:(UIButton *)btn {
    if (UIAccessibilityIsReduceMotionEnabled() || _dockFrame.physicsDisabled) return;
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
