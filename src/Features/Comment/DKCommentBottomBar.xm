#import "DKSheetGeometry.h"
//
//  DKCommentBottomBar.xm
//  功能：标准竖屏评论面板常驻输入栏的显示 / 隐藏 / 移除，回复编辑期间恢复原生输入界面。
//   - 隐藏：输入栏挂透明 mask，原位置可点击回复，评论流铺满面板。
//   - 移除：输入栏透明且不可交互，评论流铺满面板。
//
//  本文件同时是 AWECommentInputBackgroundView（作品详情页底栏本体）显隐的唯一 owner，
//  「作品详情页底栏移除」开关也在此取或；背景色归 DKChatVideoBottomBar，属性不相交。
//

#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKSmartClean.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import "DKCommentGlass.h"
#import "DKDebugSession.h"
#import "DKNoteDetailGlassShared.h"
#import "DKCommentPadBackdrop.h"
#import "DKCommentEmojiScrub.h"
#import "DKVideoFeedTable.h"
#import "DKGlassGuard.h"
#import "DKInstagramPalette.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKInstagramStyle.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

static char kViewManagedKey;
static char kViewSuppressedKey;
static char kViewOriginalAlphaKey;
static char kViewOriginalHiddenKey;
static char kViewOriginalInteractionKey;
static char kViewOriginalAccessibilityKey;

static char kCommentEditingKey;
static char kCommentVisibleKey;

static char kListNativeContentInsetKey;
static char kListNativeIndicatorInsetKey;
static char kListApplyingContentInsetKey;
static char kListApplyingIndicatorInsetKey;
static char kListStretchedKey;

static char kFloatPlateSavedBgKey;
static char kFloatHairlineSavedAlphaKey;
static char kFloatFieldSavedStateKey;
static char kFloatShadowCarrierKey;
static char kFloatTrackedViewsKey;
static char kFloatTrackedLayersKey;
static char kFloatScrollBottomEdgeSavedHiddenKey;
static char kCommentDismissedKey;
static char kFloatLastActiveStateKey;
static char kEditCardViewKey;
static char kEditCardLastActiveStateKey;
static char kEditCardTrackedViewsKey;
static char kEditCardSavedTransformKey;
static char kEditCardSavedBgKey;
static char kEditCardSavedClipsKey;
static char kEditCardEmoticonManagedKey;
static char kEditCardEmoticonTrackedViewsKey;
static char kEditCardEmoticonTrackedLayersKey;
static char kEditCardEmoticonSavedOpaqueKey;
static char kEditCardEmoticonSavedAlphaKey;

static const CGFloat kDKEditCardSideMargin = 12.0;
static const CGFloat kDKEditCardCornerRadius = 24.0;
static const CGFloat kDKEditCardKeyboardGap = 10.0;
static const CGFloat kDKEditCardFloatLift = 14.0;

static NSHashTable<UIView *> *gEditCardEmoticonBars;
static NSHashTable<UIView *> *gNoteDetailInputContainers;
static __weak UIView *gDetailEditContainer;

@interface DKCommentFloatingInputHost : UIView
@end

@interface DKCommentFloatingEditCardView : UIView
- (void)applyCardStyleDark:(BOOL)dark useLiquidGlass:(BOOL)useLiquidGlass clearGlass:(BOOL)clearGlass;
@end

@implementation DKCommentFloatingEditCardView {
    UIView *_shadowView;
    UIVisualEffectView *_effectView;
    UIView *_tintView;
    BOOL _configured;
    BOOL _lastDark;
    BOOL _lastLiquid;
    BOOL _lastClear;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;

        _shadowView = [[UIView alloc] initWithFrame:self.bounds];
        _shadowView.userInteractionEnabled = NO;
        _shadowView.backgroundColor = UIColor.clearColor;
        _shadowView.layer.cornerRadius = kDKEditCardCornerRadius;
        _shadowView.layer.cornerCurve = kCACornerCurveContinuous;
        _shadowView.layer.shadowColor = UIColor.blackColor.CGColor;
        _shadowView.layer.shadowOffset = CGSizeMake(0.0, 4.0);
        _shadowView.layer.shadowRadius = 14.0;
        [self addSubview:_shadowView];

        _effectView = [[UIVisualEffectView alloc] initWithEffect:nil];
        _effectView.userInteractionEnabled = NO;
        _effectView.frame = self.bounds;
        _effectView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _effectView.layer.cornerRadius = kDKEditCardCornerRadius;
        _effectView.layer.cornerCurve = kCACornerCurveContinuous;
        _effectView.layer.masksToBounds = YES;
        if (@available(iOS 26.0, *)) {
            _effectView.cornerConfiguration =
                [UICornerConfiguration configurationWithUniformRadius:[UICornerRadius fixedRadius:kDKEditCardCornerRadius]];
        }
        [self addSubview:_effectView];

        _tintView = [[UIView alloc] initWithFrame:self.bounds];
        _tintView.userInteractionEnabled = NO;
        _tintView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _tintView.layer.cornerRadius = kDKEditCardCornerRadius;
        _tintView.layer.cornerCurve = kCACornerCurveContinuous;
        _tintView.layer.masksToBounds = YES;
        [self addSubview:_tintView];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _shadowView.frame = self.bounds;
    _effectView.frame = self.bounds;
    _tintView.frame = self.bounds;
    _shadowView.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.bounds
                                                              cornerRadius:kDKEditCardCornerRadius].CGPath;
}

- (void)applyCardStyleDark:(BOOL)dark useLiquidGlass:(BOOL)useLiquidGlass clearGlass:(BOOL)clearGlass {
    if (_configured && _effectView.effect && _lastDark == dark && _lastLiquid == useLiquidGlass && _lastClear == clearGlass) return;
    _configured = YES;
    _lastDark = dark;
    _lastLiquid = useLiquidGlass;
    _lastClear = clearGlass;

    CGFloat scale = MAX(1.0, self.traitCollection.displayScale);
    _shadowView.layer.shadowOpacity = dark ? 0.30f : 0.12f;

    if (useLiquidGlass) {
        if (@available(iOS 26.0, *)) {
            UIGlassEffect *glass = [UIGlassEffect effectWithStyle:
                clearGlass ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
            glass.interactive = YES;
            glass.tintColor = clearGlass
                ? (dark ? DKGlassTintForStyle(UIUserInterfaceStyleDark) : nil)
                : nil;
            _effectView.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
            _effectView.effect = glass;
            _tintView.backgroundColor = UIColor.clearColor;
            _tintView.layer.borderWidth = 0.0;
            _tintView.layer.borderColor = nil;
            return;
        }
    }

    UIBlurEffectStyle blurStyle = dark
        ? UIBlurEffectStyleSystemThickMaterialDark
        : UIBlurEffectStyleSystemThickMaterialLight;
    _effectView.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    _effectView.effect = [UIBlurEffect effectWithStyle:blurStyle];
    _tintView.backgroundColor = dark
        ? [UIColor colorWithRed:0.15 green:0.16 blue:0.19 alpha:0.52]
        : [UIColor colorWithRed:0.95 green:0.955 blue:0.965 alpha:0.62];
    _tintView.layer.borderWidth = 0.75 / scale;
    _tintView.layer.borderColor = (dark
        ? [UIColor colorWithWhite:1.0 alpha:0.15]
        : [UIColor colorWithWhite:0.0 alpha:0.08]).CGColor;
}

@end

@interface DKFloatSavedFieldState : NSObject
@property (nonatomic) CGFloat cornerRadius;
@property (nonatomic, copy) CALayerCornerCurve cornerCurve;
@property (nonatomic) CGFloat borderWidth;
@property (nonatomic, strong) UIColor *borderColor;
@property (nonatomic, strong) UIColor *backgroundColor;
@end
@implementation DKFloatSavedFieldState
@end

@interface DKFloatSavedSublayerOpacity : NSObject
@property (nonatomic, weak) CALayer *layer;
@property (nonatomic) float opacity;
@end
@implementation DKFloatSavedSublayerOpacity
@end

static NSHashTable<AWECommentContainerViewController *> *gActiveCommentControllers;
static id gTextViewBeginEditingObserver;
static id gTextViewEndEditingObserver;
static id gKeyboardWillShowObserver;
static id gKeyboardWillHideObserver;
static id gKeyboardDidHideObserver;
static BOOL gCommentKeyboardIsHiding = NO;
static CFTimeInterval gCommentKeyboardHideTimestamp = 0.0;
static NSHashTable *gDetailInputBackgroundViews;
static BOOL gDetailBarFillAvailable;
// 底栏视图 → 输入控制器 → 详情根视图 → 详情控制器。
static const NSUInteger kDKDetailControllerResponderLimit = 4;

// 正在编辑的那一对。抖音的回复输入是独立输入页（评论容器下挂着 CommentInputPageLifeCycleDetector），
// textView 被搬进那一页之后就不再是评论面板的后代，结束编辑时按层级回查必然落空、编辑标记
// 永远停在 YES，底栏就再也不隐藏。开始编辑那一刻层级是完整的，记住即可，结束时按对象比对。
static __weak UIView *gEditingTextView;
static __weak AWECommentContainerViewController *gEditingController;

// 评论区的表情面板复用 IM 那一套，类名带 AWEIM 前缀。
static NSString *const kDKEmoticonPanelClass = @"AWEIMEmoticonPanelContainerView";

static DKDisplayMode DKCommentBarMode(void) {
    return DKPrefDisplayMode(DKKeyCommentReplyBottomBarMode);
}

static BOOL DKReadBoolSelector(id object, SEL selector) {
    if (!object || ![object respondsToSelector:selector]) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(object, selector);
}

static Class DKCommentInputContainerClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cls = NSClassFromString(@"AWECommentInputViewSwiftImpl.CommentInputContainerView");
    });
    return cls;
}

static BOOL DKCommentControllerIsStandard(AWECommentContainerViewController *controller) {
    if (!controller) return NO;
    if (DKReadBoolSelector(controller, NSSelectorFromString(@"isLandscape"))) return NO;
    if (DKReadBoolSelector(controller, NSSelectorFromString(@"isEmbeddedVC"))) return NO;
    if (DKReadBoolSelector(controller, NSSelectorFromString(@"isEmbeddedLandscape"))) return NO;
    return YES;
}

static AWECommentContainerViewController *DKCommentControllerForView(UIView *view) {
    if (!view) return nil;

    UIResponder *responder = view;
    for (NSUInteger i = 0; responder && i < 40; i++) {
        if ([responder isKindOfClass:[UIViewController class]]) {
            UIViewController *controller = (UIViewController *)responder;
            for (NSUInteger depth = 0; controller && depth < 12; depth++) {
                if ([controller isKindOfClass:%c(AWECommentContainerViewController)]) {
                    return (AWECommentContainerViewController *)controller;
                }
                controller = controller.parentViewController;
            }
        }
        responder = responder.nextResponder;
    }
    return nil;
}

static UIView *DKCommentInputContainer(AWECommentContainerViewController *controller) {
    Class inputClass = DKCommentInputContainerClass();
    if (!controller || !inputClass || !controller.isViewLoaded) return nil;

    for (UIView *subview in controller.view.subviews) {
        if ([subview isKindOfClass:inputClass]) return subview;
    }
    return nil;
}

static BOOL DKViewIsDescendantOfView(UIView *view, UIView *ancestor) {
    for (UIView *candidate = view; candidate; candidate = candidate.superview) {
        if (candidate == ancestor) return YES;
    }
    return NO;
}

// 表情面板挂在输入容器里。点「表情包」会让 textView 收起、照常发出结束编辑通知，但输入流程
// 并没有结束；此时若按「没在编辑」照常抑制，整个输入容器 alpha 归零，表情面板作为它的后代
// 一起看不见（beta20 导出实证：面板 428×433、hidden=NO、alpha=1，祖先容器 alpha=0）。
//
// 命中即停，面板在容器下第 3 层，扫不到几个视图，不会下探到它自己那几十个表情 cell。
// 不看容器自身的 alpha——被抑制时它本来就是 0。
static BOOL DKContainsVisibleEmoticonPanel(UIView *view, NSUInteger depth) {
    if (!view || depth > 5) return NO;
    for (UIView *subview in view.subviews) {
        if (subview.hidden || subview.alpha < 0.01 || CGRectIsEmpty(subview.bounds)) continue;
        if ([NSStringFromClass(subview.class) isEqualToString:kDKEmoticonPanelClass]) return YES;
        if (DKContainsVisibleEmoticonPanel(subview, depth + 1)) return YES;
    }
    return NO;
}

// 档位为 mode 且「输入界面没在用」时生效：正在编辑，或表情面板开着，都算在用。
static BOOL DKCommentBarModeActive(AWECommentContainerViewController *controller, DKDisplayMode mode) {
    if (DKCommentBarMode() != mode || !DKCommentControllerIsStandard(controller)) return NO;
    if (![objc_getAssociatedObject(controller, &kCommentVisibleKey) boolValue]) return NO;
    if ([objc_getAssociatedObject(controller, &kCommentEditingKey) boolValue]) return NO;
    return !DKContainsVisibleEmoticonPanel(DKCommentInputContainer(controller), 0);
}

// 移除：输入栏透明且不可交互，列表铺满。
static BOOL DKCommentControllerShouldSuppress(AWECommentContainerViewController *controller) {
    return DKCommentBarModeActive(controller, DKDisplayModeRemove);
}

// 隐藏：输入栏挂透明 mask，保留原生点击入口。
static BOOL DKCommentControllerShouldFade(AWECommentContainerViewController *controller) {
    return DKCommentBarModeActive(controller, DKDisplayModeHide);
}

// 隐藏与移除共用列表铺满和底部渐隐层处理，输入栏交互仍按各自档位处理。
static BOOL DKCommentControllerShouldFill(AWECommentContainerViewController *controller) {
    return DKCommentControllerShouldSuppress(controller) || DKCommentControllerShouldFade(controller);
}

static CGRect DKCommentUnshiftedFrame(UIView *view) {
    if (!view) return CGRectZero;
    CGSize sz = view.bounds.size;
    CGPoint c = view.center;
    return CGRectMake(c.x - sz.width * 0.5, c.y - sz.height * 0.5, sz.width, sz.height);
}

static UIView *DKCommentFindKeyboardLayoutSubview(UIView *container) {
    if (!container) return nil;
    for (UIView *sub in container.subviews) {
        if ([NSStringFromClass(sub.class) containsString:@"InputViewKeyboardLayoutView"]) {
            return sub;
        }
    }
    return nil;
}

static UIView *DKCommentFindMiddleContainerSubview(UIView *container) {
    if (!container) return nil;
    for (UIView *sub in container.subviews) {
        if ([NSStringFromClass(sub.class) containsString:@"CommentInputViewMiddleContainer"]) {
            return sub;
        }
    }
    return nil;
}

static BOOL DKCommentTreeContainsFirstResponder(UIView *root, NSUInteger depth) {
    if (!root || depth > 8) return NO;
    if (root.isFirstResponder) return YES;
    for (UIView *sub in root.subviews) {
        if (DKCommentTreeContainsFirstResponder(sub, depth + 1)) return YES;
    }
    return NO;
}

static BOOL DKCommentKeyboardIsActivelyHiding(void) {
    if (!gCommentKeyboardIsHiding) return NO;
    if ((CACurrentMediaTime() - gCommentKeyboardHideTimestamp) > 0.60) {
        gCommentKeyboardIsHiding = NO;
        return NO;
    }
    return YES;
}

static BOOL DKCommentInputContainerIsActivelyEditing(AWECommentContainerViewController *controller, UIView *inputContainer) {
    if (!controller || !inputContainer) return NO;
    if (DKContainsVisibleEmoticonPanel(inputContainer, 0)) return YES;
    if (DKCommentKeyboardIsActivelyHiding()) {
        objc_setAssociatedObject(controller, &kCommentEditingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return NO;
    }
    UIView *kbView = DKCommentFindKeyboardLayoutSubview(inputContainer);
    CGFloat kbH = kbView ? CGRectGetHeight(kbView.bounds) : 0.0;
    CGFloat containerH = CGRectGetHeight(inputContainer.bounds);
    if (kbH >= 80.0 || containerH > 136.0) return YES;
    if ([objc_getAssociatedObject(controller, &kCommentEditingKey) boolValue]) {
        if (DKCommentTreeContainsFirstResponder(inputContainer, 0)
            || (controller.isViewLoaded && DKCommentTreeContainsFirstResponder(controller.view, 0))) {
            return YES;
        }
        // 自愈清理：抖音在常驻框与独立回复页切换或列表上下滑动收起键盘时可能替换内部 AWETextViewInternal，
        // 若容器已回到 <=136pt 常驻高度且无任何第一响应者，立即清除滞留的编辑标记，根除悬浮发评框退回有遮罩底栏（图四）。
        objc_setAssociatedObject(controller, &kCommentEditingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return NO;
}

static BOOL DKCommentInputContainerIsExpandedEditing(UIView *container) {
    return DKCommentInputContainerIsActivelyEditing(DKCommentControllerForView(container), container);
}

static BOOL DKCommentFloatingBarPrefEnabled(void) {
    return DKPrefBool(DKKeyCommentFloatingInputBar) && DKCommentBarMode() == DKDisplayModeShow;
}

static BOOL DKCommentFloatingEditCardPrefEnabled(void) {
    return DKPrefBool(DKKeyCommentFloatingEditCard);
}

static BOOL DKCommentInsRedSendButtonPrefEnabled(void) {
    return DKPrefBool(DKKeyCommentInsRedSendButton);
}

static BOOL DKCommentControllerShouldFloat(AWECommentContainerViewController *controller) {
    if (!controller || !controller.isViewLoaded) return NO;
    if (!DKCommentFloatingBarPrefEnabled() || !DKCommentControllerIsStandard(controller)) return NO;
    if (controller.view.window) {
        if ([objc_getAssociatedObject(controller, &kCommentDismissedKey) boolValue]) {
            objc_setAssociatedObject(controller, &kCommentDismissedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if ([objc_getAssociatedObject(controller, &kCommentDismissedKey) boolValue]) {
        return NO;
    }
    UIView *inputContainer = DKCommentInputContainer(controller);
    if (!inputContainer || inputContainer.hidden || inputContainer.alpha < 0.01) return NO;
    if (DKCommentInputContainerIsActivelyEditing(controller, inputContainer)) return NO;
    return YES;
}

static BOOL DKCommentControllerShouldStretchList(AWECommentContainerViewController *controller) {
    return DKCommentControllerShouldFill(controller) || DKCommentControllerShouldFloat(controller);
}

static CGFloat DKCommentFloatingBottomInset(AWECommentContainerViewController *controller, CGFloat nativeBottom) {
    UIView *inputContainer = DKCommentInputContainer(controller);
    CGFloat h = inputContainer ? CGRectGetHeight(inputContainer.bounds) : 0.0;
    if (h <= 10.0 || h > 136.0) h = 82.0;
    return MAX(nativeBottom, h + 6.0);
}

BOOL DKCommentFloatingInputBarActiveForContainer(UIView *container) {
    if (!container || !DKCommentFloatingBarPrefEnabled()) return NO;
    AWECommentContainerViewController *controller = DKCommentControllerForView(container);
    return DKCommentControllerShouldFloat(controller);
}

static BOOL DKCommentIsNoteDetailContainer(UIView *container) {
    if (!container) return NO;
    static Class sFullPageCls = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sFullPageCls = NSClassFromString(@"AWEFullPageFeedContainerViewController");
    });
    return sFullPageCls && [container.superview.nextResponder isKindOfClass:sFullPageCls];
}

// Direct replies can be hosted by the detail input controller or note detail
// container without ever presenting AWECommentContainerViewController.
static BOOL DKDetailEditCardEnabled(UIView *container) {
    if (!container || !container.window) return NO;
    if (DKCommentIsNoteDetailContainer(container)) {
        return DKCommentFloatingEditCardPrefEnabled() || DKCommentFloatingBarPrefEnabled();
    }
    if (![container.superview isKindOfClass:%c(AWECommentInputBackgroundView)]) return NO;
    return DKCommentFloatingEditCardPrefEnabled() || DKCommentFloatingBarPrefEnabled()
        || (DKGlassOSAvailable() && DKPrefBool(DKKeyCommentGlass))
        || (DKPrefInteger(DKKeySearchVideoInputStyle) == 1 && DKVideoUsesNativeSearchGeometry(container, nil));
}

BOOL DKCommentFloatingEditCardActiveForContainer(UIView *container) {
    if (!container || container.hidden || container.alpha < 0.01) return NO;
    AWECommentContainerViewController *controller = DKCommentControllerForView(container);
    if (controller) {
        if (!DKCommentFloatingEditCardPrefEnabled() || !DKCommentControllerIsStandard(controller)) return NO;
    } else if (!DKDetailEditCardEnabled(container)) return NO;
    if (DKContainsVisibleEmoticonPanel(container, 0)) return NO;
    if (DKCommentKeyboardIsActivelyHiding()) return NO;
    UIView *kbView = DKCommentFindKeyboardLayoutSubview(container);
    CGFloat kbH = kbView ? CGRectGetHeight(kbView.bounds) : 0.0;
    CGFloat containerH = CGRectGetHeight(container.bounds);
    if (kbH >= 90.0 && containerH >= 170.0) return YES;
    // A detached keyboard can leave just the editor and its tool rows.
    if ((containerH >= 220.0 || (!controller && containerH > 100.0))
        && DKCommentTreeContainsFirstResponder(container, 0)) return YES;
    return NO;
}

static BOOL DKCommentWindowsShareScene(UIWindow *a, UIWindow *b);

// 快捷表情在 UITextEffectsWindow，不能直接比较两个窗口的局部坐标。
static CGRect DKCommentAccessoryRect(UIView *bar, UIView *container) {
    CGRect frame = [bar convertRect:bar.bounds toView:bar.window];
    frame = [container.window convertRect:frame fromWindow:bar.window];
    return [container convertRect:frame fromView:container.window];
}

static BOOL DKCommentSolveEditCardSpanInContainer(UIView *container, CGFloat *rawTopOut, CGFloat *rawBottomOut,
                                                   CGFloat *liftOut) {
    if (!container) return NO;
    CGFloat containerW = CGRectGetWidth(container.bounds);
    CGFloat containerH = CGRectGetHeight(container.bounds);
    if (containerW <= 80.0 || containerH <= 100.0) return NO;

    UIView *middle = DKCommentFindMiddleContainerSubview(container);
    UIView *kbView = DKCommentFindKeyboardLayoutSubview(container);
    if (!middle || middle.hidden || middle.alpha <= 0.01 || CGRectIsEmpty(middle.bounds)) return NO;

    CGRect middleRest = DKCommentUnshiftedFrame(middle);
    CGFloat rawTop = CGRectGetMinY(middleRest);
    CGFloat rawBottom = CGRectGetMaxY(middleRest);

    for (UIView *sub in container.subviews) {
        if (sub == middle || sub == kbView || sub.hidden || sub.alpha <= 0.01) continue;
        if ([sub isKindOfClass:DKCommentFloatingEditCardView.class] || [sub isKindOfClass:UIVisualEffectView.class]) continue;
        CGRect r = DKCommentUnshiftedFrame(sub);
        if (CGRectIsEmpty(r) || CGRectGetHeight(r) >= containerH - 6.0 || CGRectGetHeight(r) <= 3.0) continue;
        if (CGRectGetMaxY(r) <= CGRectGetMaxY(middleRest) + 6.0 && CGRectGetMinY(r) >= -260.0) {
            rawTop = MIN(rawTop, CGRectGetMinY(r));
        }
    }

    if (kbView && !CGRectIsEmpty(kbView.bounds)) {
        CGRect kbRest = DKCommentUnshiftedFrame(kbView);
        CGFloat kbTop = CGRectGetMinY(kbRest);
        if (kbTop > rawBottom + 0.5 && kbTop <= rawBottom + 72.0) {
            rawBottom = MAX(rawBottom, kbTop);
        }
    }

    CGFloat lift = kDKEditCardFloatLift;
    for (UIView *bar in gEditCardEmoticonBars.allObjects) {
        if (!DKCommentWindowsShareScene(bar.window, container.window) || bar.hidden || bar.alpha <= 0.01) continue;
        CGRect rect = DKCommentAccessoryRect(bar, container);
        CGFloat height = CGRectGetHeight(rect), top = CGRectGetMinY(rect);
        if (height < 24.0 || height > 68.0 || top < rawBottom - height - 1.0
            || top > containerH || CGRectGetMaxY(rect) > containerH + 1.) continue;
        // 键盘窗口和输入区各自保持原生事件坐标。卡片截止于附件上沿之前。
        rawBottom = top;
        lift = DKEditorLift(CGRectGetMaxY(middleRest), top);
        break;
    }
    if (liftOut) *liftOut = lift;

    if (rawBottom - (rawTop - lift) < 52.0) return NO;
    if (rawTopOut) *rawTopOut = rawTop;
    if (rawBottomOut) *rawBottomOut = rawBottom;
    return YES;
}

static CGRect DKCommentEditCardGeometry(UIView *container, CGFloat *liftOut, CGFloat *topOut, CGFloat *bottomOut) {
    if (!DKCommentFloatingEditCardActiveForContainer(container)) return CGRectNull;
    CGFloat rawTop = 0.0, rawBottom = 0.0;
    CGFloat lift;
    if (!DKCommentSolveEditCardSpanInContainer(container, &rawTop, &rawBottom, &lift)) return CGRectNull;
    CGFloat w = CGRectGetWidth(container.bounds);
    CGFloat cardX = kDKEditCardSideMargin;
    CGFloat cardW = MAX(120.0, w - kDKEditCardSideMargin * 2.0);
    if (liftOut) *liftOut = lift;
    if (topOut) *topOut = rawTop;
    if (bottomOut) *bottomOut = rawBottom;
    CGFloat cardTop = (rawTop - lift) - 6.0;
    CGFloat cardBottom = rawBottom - kDKEditCardKeyboardGap;
    if (cardBottom - cardTop < 48.0) return CGRectNull;
    return CGRectMake(cardX, cardTop, cardW, cardBottom - cardTop);
}

CGRect DKCommentFloatingEditCardFrameInContainer(UIView *container) {
    return DKCommentEditCardGeometry(container, nullptr, nullptr, nullptr);
}

#pragma mark - 通用视图状态

static void DKRememberViewState(UIView *view) {
    if (!view || [objc_getAssociatedObject(view, &kViewManagedKey) boolValue]) return;

    objc_setAssociatedObject(view, &kViewOriginalAlphaKey, @(view.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kViewOriginalHiddenKey, @(view.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kViewOriginalInteractionKey, @(view.userInteractionEnabled), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kViewOriginalAccessibilityKey, @(view.accessibilityElementsHidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kViewManagedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKSuppressView(UIView *view, BOOL setHidden) {
    if (!view) return;
    DKRememberViewState(view);

    if (view.alpha != 0.0) view.alpha = 0.0;
    if (setHidden && !view.hidden) view.hidden = YES;
    if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
    if (!view.accessibilityElementsHidden) view.accessibilityElementsHidden = YES;
    objc_setAssociatedObject(view, &kViewSuppressedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKRestoreView(UIView *view) {
    if (!view || ![objc_getAssociatedObject(view, &kViewManagedKey) boolValue]) return;

    if ([objc_getAssociatedObject(view, &kViewSuppressedKey) boolValue]) {
        NSNumber *alpha = objc_getAssociatedObject(view, &kViewOriginalAlphaKey);
        NSNumber *hidden = objc_getAssociatedObject(view, &kViewOriginalHiddenKey);
        NSNumber *interaction = objc_getAssociatedObject(view, &kViewOriginalInteractionKey);
        NSNumber *accessibility = objc_getAssociatedObject(view, &kViewOriginalAccessibilityKey);
        if (alpha) view.alpha = alpha.doubleValue;
        if (hidden) view.hidden = hidden.boolValue;
        if (interaction) view.userInteractionEnabled = interaction.boolValue;
        if (accessibility) view.accessibilityElementsHidden = accessibility.boolValue;
    }

    objc_setAssociatedObject(view, &kViewOriginalAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kViewOriginalHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kViewOriginalInteractionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kViewOriginalAccessibilityKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kViewSuppressedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kViewManagedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#pragma mark - 评论列表 inset

static void DKSetListContentInset(AWEListKitMagicCollectionView *collectionView, UIEdgeInsets inset) {
    objc_setAssociatedObject(collectionView, &kListApplyingContentInsetKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    collectionView.contentInset = inset;
    objc_setAssociatedObject(collectionView, &kListApplyingContentInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKSetListIndicatorInset(AWEListKitMagicCollectionView *collectionView, UIEdgeInsets inset) {
    objc_setAssociatedObject(collectionView, &kListApplyingIndicatorInsetKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    collectionView.scrollIndicatorInsets = inset;
    objc_setAssociatedObject(collectionView, &kListApplyingIndicatorInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// 抑制态下列表应铺满父视图：抖音按「底部留输入栏」把高度算矮 ~83pt。
// setFrame: 写入时改；退出回复后若抖音不再写 frame，必须在状态重入时主动撑一次。
static BOOL DKStretchCommentListFrame(AWEListKitMagicCollectionView *collectionView, CGRect *frame) {
    if (!collectionView || !frame) return NO;
    if (!DKCommentControllerShouldStretchList(DKCommentControllerForView(collectionView))) return NO;

    UIView *parent = collectionView.superview;
    CGFloat parentHeight = parent ? CGRectGetHeight(parent.bounds) : 0.0;
    if (parentHeight <= 0.0) return NO;

    CGFloat wanted = parentHeight - CGRectGetMinY(*frame);
    if (wanted <= CGRectGetHeight(*frame) + 0.5) return NO;

    frame->size.height = wanted;
    objc_setAssociatedObject(collectionView, &kListStretchedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

static void DKSyncScrollBottomEdgeEffectAPI(UIScrollView *scrollView, BOOL suppress);
static void DKApplyCommentEdgeEffectsInView(UIView *view, UIView *containerView, BOOL suppress);
static void DKApplyCommentEdgeEffectState(AWECommentContainerViewController *controller, BOOL suppress);

static void DKApplyCommentListState(AWEListKitMagicCollectionView *collectionView, BOOL forgetState) {
    if (!collectionView) return;

    AWECommentContainerViewController *controller = DKCommentControllerForView(collectionView);
    BOOL fill = DKCommentControllerShouldFill(controller);
    BOOL floating = !fill && DKCommentControllerShouldFloat(controller);
    BOOL stretch = fill || floating;
    DKCommentSyncListClipping(collectionView, controller);

    NSValue *nativeContentValue = objc_getAssociatedObject(collectionView, &kListNativeContentInsetKey);
    NSValue *nativeIndicatorValue = objc_getAssociatedObject(collectionView, &kListNativeIndicatorInsetKey);
    if (!nativeContentValue && controller) {
        nativeContentValue = [NSValue valueWithUIEdgeInsets:collectionView.contentInset];
        objc_setAssociatedObject(collectionView, &kListNativeContentInsetKey, nativeContentValue, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!nativeIndicatorValue && controller) {
        nativeIndicatorValue = [NSValue valueWithUIEdgeInsets:collectionView.scrollIndicatorInsets];
        objc_setAssociatedObject(collectionView, &kListNativeIndicatorInsetKey, nativeIndicatorValue, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (fill) {
        UIEdgeInsets contentInset = collectionView.contentInset;
        UIEdgeInsets indicatorInset = collectionView.scrollIndicatorInsets;
        if (fabs(contentInset.bottom) > 0.01) {
            contentInset.bottom = 0.0;
            DKSetListContentInset(collectionView, contentInset);
        }
        if (fabs(indicatorInset.bottom) > 0.01) {
            indicatorInset.bottom = 0.0;
            DKSetListIndicatorInset(collectionView, indicatorInset);
        }

        // 回复面板关闭后抖音往往不再重写 frame，这里把矮掉的列表主动撑回满高。
        CGRect frame = collectionView.frame;
        if (DKStretchCommentListFrame(collectionView, &frame)
            && !CGRectEqualToRect(collectionView.frame, frame)) {
            collectionView.frame = frame;
        }
    } else if (floating) {
        CGFloat nativeBottom = nativeContentValue ? nativeContentValue.UIEdgeInsetsValue.bottom : 0.0;
        CGFloat wantedBottom = DKCommentFloatingBottomInset(controller, nativeBottom);
        UIEdgeInsets contentInset = collectionView.contentInset;
        UIEdgeInsets indicatorInset = collectionView.scrollIndicatorInsets;
        if (fabs(contentInset.bottom - wantedBottom) > 0.25) {
            contentInset.bottom = wantedBottom;
            DKSetListContentInset(collectionView, contentInset);
        }
        if (fabs(indicatorInset.bottom - wantedBottom) > 0.25) {
            indicatorInset.bottom = wantedBottom;
            DKSetListIndicatorInset(collectionView, indicatorInset);
        }
        CGRect frame = collectionView.frame;
        if (DKStretchCommentListFrame(collectionView, &frame)
            && !CGRectEqualToRect(collectionView.frame, frame)) {
            collectionView.frame = frame;
        }
    } else {
        // 仅还原底栏所属的 bottom inset，严禁覆盖顶部展开文案（DKInstagramCommentCaptionHeaderView）注入的 contentInset.top
        if (nativeContentValue) {
            UIEdgeInsets targetContent = collectionView.contentInset;
            CGFloat nativeBottom = nativeContentValue.UIEdgeInsetsValue.bottom;
            if (fabs(targetContent.bottom - nativeBottom) > 0.01) {
                targetContent.bottom = nativeBottom;
                DKSetListContentInset(collectionView, targetContent);
            }
        }
        if (nativeIndicatorValue) {
            UIEdgeInsets targetIndicator = collectionView.scrollIndicatorInsets;
            CGFloat nativeIndBottom = nativeIndicatorValue.UIEdgeInsetsValue.bottom;
            if (fabs(targetIndicator.bottom - nativeIndBottom) > 0.01) {
                targetIndicator.bottom = nativeIndBottom;
                DKSetListIndicatorInset(collectionView, targetIndicator);
            }
        }
    }

    // 恢复列表高度不反向写 frame（会和布局引擎打架），只请父视图重排让抖音自己算回去。
    DKSyncScrollBottomEdgeEffectAPI(collectionView, stretch);
    if (stretch && controller) {
        // 列表上下滑动重排期间 UIKit 会在外层分页 UICollectionView 与 CommentContainerInnerViewController.view 上动态重显
        // ScrollEdgeEffectView 及 BackdropView（440x133 雾化底板），在此同步全层级压制，杜绝滑动后重现遮罩（图四）。
        UIView *refContainer = collectionView.superview ?: controller.view;
        DKApplyCommentEdgeEffectsInView(collectionView, refContainer, YES);
        DKApplyCommentEdgeEffectState(controller, YES);
    }

    if (!stretch && objc_getAssociatedObject(collectionView, &kListStretchedKey)) {
        objc_setAssociatedObject(collectionView, &kListStretchedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [collectionView.superview setNeedsLayout];
    }

    if (forgetState) {
        objc_setAssociatedObject(collectionView, &kListNativeContentInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(collectionView, &kListNativeIndicatorInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKRefreshCommentListsInView(UIView *view, BOOL forgetState) {
    if (!view) return;
    if ([view isKindOfClass:%c(AWEListKitMagicCollectionView)]) {
        DKApplyCommentListState((AWEListKitMagicCollectionView *)view, forgetState);
    }
    for (UIView *subview in view.subviews) {
        DKRefreshCommentListsInView(subview, forgetState);
    }
}

#pragma mark - 评论底部渐隐层

// iOS 26+ 底部雾化由两层组成：UIKit.ScrollEdgeEffectView 本体 + 其 BackdropView 兄弟层。
// 只压本体时 Backdrop 仍以 alpha=1 贴在面板底边，回复面板开关一次就会复现「底栏蒙版」。
static BOOL DKIsScrollEdgeEffectLayer(UIView *view) {
    if (!view) return NO;
    NSString *name = NSStringFromClass(view.class);
    if ([name isEqualToString:@"UIKit.ScrollEdgeEffectView"]) return YES;
    // _TtCC5UIKit20ScrollEdgeEffectView12BackdropView
    return [name containsString:@"ScrollEdgeEffectView"] && [name containsString:@"BackdropView"];
}

static void DKSyncScrollBottomEdgeEffectAPI(UIScrollView *scrollView, BOOL suppress) {
    if (!scrollView) return;
    SEL edgeSel = NSSelectorFromString(@"bottomEdgeEffect");
    if (![scrollView respondsToSelector:edgeSel]) return;
    id effect = ((id (*)(id, SEL))objc_msgSend)(scrollView, edgeSel);
    if (!effect || ![effect respondsToSelector:@selector(isHidden)] || ![effect respondsToSelector:@selector(setHidden:)]) return;
    if (suppress) {
        if (!objc_getAssociatedObject(scrollView, &kFloatScrollBottomEdgeSavedHiddenKey)) {
            BOOL wasHidden = ((BOOL (*)(id, SEL))objc_msgSend)(effect, @selector(isHidden));
            objc_setAssociatedObject(scrollView, &kFloatScrollBottomEdgeSavedHiddenKey, @(wasHidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!((BOOL (*)(id, SEL))objc_msgSend)(effect, @selector(isHidden))) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, @selector(setHidden:), YES);
        }
    } else {
        NSNumber *saved = objc_getAssociatedObject(scrollView, &kFloatScrollBottomEdgeSavedHiddenKey);
        if (saved) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, @selector(setHidden:), saved.boolValue);
            objc_setAssociatedObject(scrollView, &kFloatScrollBottomEdgeSavedHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

static BOOL DKIsBottomCommentEdgeEffect(UIView *view, UIView *containerView) {
    if (!view || !containerView || !DKIsScrollEdgeEffectLayer(view)) return NO;

    CGRect bounds = containerView.bounds;
    if (CGRectGetWidth(bounds) <= 40.0 || CGRectGetHeight(bounds) <= 80.0) return NO;
    CGRect frame = [view convertRect:view.bounds toView:containerView];
    // 兼容半屏面板 650.08pt 亚像素高度与列表拉伸前 568pt / 拉伸后 650pt 两种底边位置，彻底清除底部矩形雾化遮罩！
    BOOL wideEnough = CGRectGetWidth(frame) >= CGRectGetWidth(bounds) * 0.75;
    BOOL inBottomZone = CGRectGetMidY(frame) >= CGRectGetHeight(bounds) * 0.45
        && CGRectGetMaxY(frame) >= CGRectGetHeight(bounds) - 140.0;
    return wideEnough && inBottomZone;
}

static void DKApplyCommentEdgeEffectsInView(UIView *view, UIView *containerView, BOOL suppress) {
    if (!view) return;
    if ([view isKindOfClass:UIScrollView.class]) {
        DKSyncScrollBottomEdgeEffectAPI((UIScrollView *)view, suppress);
    }
    if (DKIsBottomCommentEdgeEffect(view, containerView)) {
        if (suppress) {
            DKSuppressView(view, YES);
        } else {
            DKRestoreView(view);
        }
    }
    for (UIView *subview in view.subviews) {
        DKApplyCommentEdgeEffectsInView(subview, containerView, suppress);
    }
}

static void DKApplyCommentEdgeEffectState(AWECommentContainerViewController *controller, BOOL suppress) {
    if (!controller || !controller.isViewLoaded) return;
    UIViewController *innerController = DKChildControllerNamed(
        controller,
        @"AWECommentPanelContainerSwiftImpl.CommentContainerInnerViewController"
    );
    if (innerController.isViewLoaded) {
        DKApplyCommentEdgeEffectsInView(innerController.view, innerController.view, suppress);
    }
    DKApplyCommentEdgeEffectsInView(controller.view, controller.view, suppress);
}

#pragma mark - 详情页底层输入栏

static AWECommentContainerViewController *DKFindActiveCommentController(UIViewController *controller, UIWindow *window) {
    if (!controller) return nil;

    if ([controller isKindOfClass:%c(AWECommentContainerViewController)]
        && [objc_getAssociatedObject(controller, &kCommentVisibleKey) boolValue]
        && controller.isViewLoaded
        && controller.view.window == window
        && DKCommentControllerIsStandard((AWECommentContainerViewController *)controller)) {
        return (AWECommentContainerViewController *)controller;
    }

    UIViewController *presentedMatch = DKFindActiveCommentController(controller.presentedViewController, window);
    if (presentedMatch) return (AWECommentContainerViewController *)presentedMatch;
    for (UIViewController *child in controller.childViewControllers) {
        AWECommentContainerViewController *match = DKFindActiveCommentController(child, window);
        if (match) return match;
    }
    return nil;
}

static AWECommentContainerViewController *DKActiveCommentControllerInWindow(UIWindow *window) {
    if (!window) return nil;
    return DKFindActiveCommentController(window.rootViewController, window);
}

// 两个功能都要让这条底栏消失：评论面板打开时的临时抑制（隐藏档下评论输入栏透明，
// 这条叠在下面的底栏同样会透出来），以及「作品详情页底栏移除」。
static BOOL DKShouldSuppressDetailInputBackground(AWECommentInputBackgroundView *backgroundView) {
    if (DKPrefBool(DKKeyDetailHideBottomBar)) return YES;
    AWECommentContainerViewController *controller = DKActiveCommentControllerInWindow(backgroundView.window);
    return DKCommentControllerShouldStretchList(controller);
}

// 协调器垫在底栏下方的整块底色只在配置底色与滚动时跟随底栏 alpha；
// 改写底栏 alpha 后按同一规则同步，首帧即与底栏一致。
static void DKSyncDetailBarFillAlpha(AWECommentInputBackgroundView *backgroundView) {
    if (!gDetailBarFillAvailable) return;
    UIResponder *responder = backgroundView.nextResponder;
    for (NSUInteger i = 0; responder && i < kDKDetailControllerResponderLimit; i++) {
        if ([responder isKindOfClass:%c(AWEAwemeDetailTableViewController)]) {
            AWEAwemeDetailBottomBarCoordinator *coordinator =
                [(AWEAwemeDetailTableViewController *)responder bottomBarCoordinator];
            if ([coordinator.activeBottomBarController bottomBarView] != backgroundView) return;
            UIView *fill = [coordinator awe_basicFrameFillBackgroundView];
            if (fill && fill.alpha != backgroundView.alpha) fill.alpha = backgroundView.alpha;
            return;
        }
        responder = responder.nextResponder;
    }
}

static void DKApplyDetailInputBackgroundState(AWECommentInputBackgroundView *backgroundView) {
    if (!backgroundView) return;
    if (DKShouldSuppressDetailInputBackground(backgroundView)) {
        DKSuppressView(backgroundView, NO);
    } else if ([objc_getAssociatedObject(backgroundView, &kViewManagedKey) boolValue]) {
        DKRestoreView(backgroundView);
    } else {
        return;
    }
    DKSyncDetailBarFillAlpha(backgroundView);
}

// 不按窗口过滤：每条底栏本来就各自按自己的 window 判定，而收摊时评论面板的 view 已经离开层级、
// 取不到窗口。在场的底栏只有个位数，全遍历一遍反而更准。
static void DKRefreshDetailInputBackgrounds(void) {
    for (AWECommentInputBackgroundView *backgroundView in gDetailInputBackgroundViews.allObjects) {
        DKApplyDetailInputBackgroundState(backgroundView);
    }
}

#pragma mark - 悬浮发评论框外观与穿透

static UIView *DKFindFloatingInputField(UIView *container) {
    if (!container) return nil;
    UIView *cachedField = DKCommentGlassCurrentField();
    if (cachedField && [cachedField isDescendantOfView:container] && !cachedField.hidden) {
        return cachedField;
    }
    CGFloat containerW = CGRectGetWidth(container.bounds);
    if (containerW <= 40.0) return nil;

    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:container];
    NSUInteger d = 0, levelEnd = queue.count;
    for (NSUInteger cursor = 0; cursor < queue.count; ++cursor) {
        if (cursor == levelEnd) {
            ++d;
            levelEnd = queue.count;
        }
        UIView *cur = queue[cursor];

        if ([cur isKindOfClass:DKCommentFloatingEditCardView.class]) continue;
        if (cur != container && !cur.hidden && cur.alpha > 0.01
            && ![cur isKindOfClass:UIVisualEffectView.class]
            && ![cur isKindOfClass:UIControl.class]
            && ![cur isKindOfClass:UILabel.class]
            && ![cur isKindOfClass:UIImageView.class]) {
            CGSize sz = cur.bounds.size;
            if (sz.width >= containerW * 0.50 && sz.width <= containerW - 6.0
                && sz.height >= 28.0 && sz.height <= 128.0
                && cur.layer.cornerRadius > 4.0) {
                return cur;
            }
        }
        if (d < 4) [queue addObjectsFromArray:cur.subviews];
    }
    return nil;
}

static void DKRestoreFloatingInputContainerAppearance(UIView *container) {
    if (!container) return;
    UIView *shadowCarrier = objc_getAssociatedObject(container, &kFloatShadowCarrierKey);
    if (shadowCarrier) {
        [shadowCarrier removeFromSuperview];
        objc_setAssociatedObject(container, &kFloatShadowCarrierKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSHashTable<UIView *> *tracked = objc_getAssociatedObject(container, &kFloatTrackedViewsKey);
    for (UIView *v in tracked.allObjects) {
        id savedBg = objc_getAssociatedObject(v, &kFloatPlateSavedBgKey);
        if (savedBg) {
            v.backgroundColor = (savedBg == NSNull.null) ? nil : (UIColor *)savedBg;
            objc_setAssociatedObject(v, &kFloatPlateSavedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSNumber *savedAlpha = objc_getAssociatedObject(v, &kFloatHairlineSavedAlphaKey);
        if (savedAlpha) {
            v.alpha = savedAlpha.doubleValue;
            objc_setAssociatedObject(v, &kFloatHairlineSavedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKFloatSavedFieldState *fieldState = objc_getAssociatedObject(v, &kFloatFieldSavedStateKey);
        if (fieldState) {
            v.layer.cornerRadius = fieldState.cornerRadius;
            v.layer.cornerCurve = fieldState.cornerCurve ?: kCACornerCurveCircular;
            v.layer.borderWidth = fieldState.borderWidth;
            v.layer.borderColor = fieldState.borderColor.CGColor;
            BOOL hasGlassChild = NO;
            for (UIView *sub in v.subviews) {
                if ([sub isKindOfClass:UIVisualEffectView.class] && ((UIVisualEffectView *)sub).effect != nil) {
                    hasGlassChild = YES;
                    break;
                }
            }
            if (!hasGlassChild && fieldState.backgroundColor
                && CGColorGetAlpha(fieldState.backgroundColor.CGColor) > 0.005) {
                v.backgroundColor = fieldState.backgroundColor;
            }
            objc_setAssociatedObject(v, &kFloatFieldSavedStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    objc_setAssociatedObject(container, &kFloatTrackedViewsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    NSArray<DKFloatSavedSublayerOpacity *> *layers = objc_getAssociatedObject(container, &kFloatTrackedLayersKey);
    for (DKFloatSavedSublayerOpacity *entry in layers) {
        if (entry.layer) entry.layer.opacity = entry.opacity;
    }
    objc_setAssociatedObject(container, &kFloatTrackedLayersKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKApplyFloatingInputContainerAppearance(UIView *container, BOOL floating) {
    if (!container) return;
    if (!floating) {
        if (objc_getAssociatedObject(container, &kFloatTrackedViewsKey)
            || objc_getAssociatedObject(container, &kFloatShadowCarrierKey)) {
            DKRestoreFloatingInputContainerAppearance(container);
        }
        return;
    }
    CGFloat containerW = CGRectGetWidth(container.bounds);
    if (containerW <= 40.0) return;
    UIView *field = DKFindFloatingInputField(container);
    if (!field) return;

    NSHashTable<UIView *> *tracked = objc_getAssociatedObject(container, &kFloatTrackedViewsKey);
    if (!tracked) {
        tracked = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(container, &kFloatTrackedViewsKey, tracked, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSMutableArray<DKFloatSavedSublayerOpacity *> *trackedLayers =
        [objc_getAssociatedObject(container, &kFloatTrackedLayersKey) mutableCopy] ?: [NSMutableArray array];

    // 1. 彻底清除输入栏容器与主面板底部的整块遮罩底板、满宽毛玻璃层、渐变层以及顶部分隔细线（严禁触碰胶囊 field 及其内部子视图）。
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:container];
    NSUInteger d = 0, levelEnd = queue.count;
    for (NSUInteger cursor = 0; cursor < queue.count; ++cursor) {
        if (cursor == levelEnd) {
            ++d;
            levelEnd = queue.count;
        }
        UIView *cur = queue[cursor];

        if (cur == field) continue;
        UIView *shadowCarrier = objc_getAssociatedObject(container, &kFloatShadowCarrierKey);
        if (cur == shadowCarrier) continue;

        BOOL containsField = [field isDescendantOfView:cur];
        if ([cur isKindOfClass:UIVisualEffectView.class] && !containsField) {
            // 压制任何残留在容器上的满宽模糊/玻璃背景层（如原生毛玻璃或未及时摘除的底栏玻璃），彻底去除底部遮罩
            if (!objc_getAssociatedObject(cur, &kFloatHairlineSavedAlphaKey)) {
                objc_setAssociatedObject(cur, &kFloatHairlineSavedAlphaKey, @(cur.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [tracked addObject:cur];
            }
            if (cur.alpha > 0.001) cur.alpha = 0.0;
            continue;
        }

        CGSize sz = cur.bounds.size;
        BOOL widePlate = (cur == container) || containsField || (sz.width >= containerW * 0.70);
        if (widePlate && ![cur isKindOfClass:UIControl.class]
            && ![cur isKindOfClass:UILabel.class] && ![cur isKindOfClass:UIImageView.class]) {
            if (!containsField && cur != container && sz.height > 0.0 && sz.height <= 3.0) {
                if (!objc_getAssociatedObject(cur, &kFloatHairlineSavedAlphaKey)) {
                    objc_setAssociatedObject(cur, &kFloatHairlineSavedAlphaKey, @(cur.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    [tracked addObject:cur];
                }
                if (cur.alpha > 0.001) cur.alpha = 0.0;
                continue;
            }
            if (cur.backgroundColor && ![cur.backgroundColor isEqual:UIColor.clearColor]) {
                if (!objc_getAssociatedObject(cur, &kFloatPlateSavedBgKey)) {
                    objc_setAssociatedObject(cur, &kFloatPlateSavedBgKey, cur.backgroundColor ?: NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    [tracked addObject:cur];
                }
                cur.backgroundColor = UIColor.clearColor;
            }
            for (CALayer *sublayer in [cur.layer.sublayers copy]) {
                if (sublayer.delegate != nil) continue;
                CGRect lf = sublayer.frame;
                BOOL isHairlineOrBackdrop = [sublayer isKindOfClass:CAGradientLayer.class]
                    || (CGRectGetWidth(lf) >= containerW * 0.70
                        && ((CGRectGetHeight(lf) > 0.0 && CGRectGetHeight(lf) <= 3.0)
                            || (CGRectGetHeight(lf) >= 36.0 && sublayer.backgroundColor != NULL)));
                if (isHairlineOrBackdrop && sublayer.opacity > 0.001f) {
                    BOOL alreadyTracked = NO;
                    for (DKFloatSavedSublayerOpacity *e in trackedLayers) {
                        if (e.layer == sublayer) { alreadyTracked = YES; break; }
                    }
                    if (!alreadyTracked) {
                        DKFloatSavedSublayerOpacity *rec = [DKFloatSavedSublayerOpacity new];
                        rec.layer = sublayer;
                        rec.opacity = sublayer.opacity;
                        [trackedLayers addObject:rec];
                    }
                    sublayer.opacity = 0.0f;
                }
            }
        }
        if (d < 5) [queue addObjectsFromArray:cur.subviews];
    }

    // 同时扫描宿主评论控制器与内层面板底边 116pt 区域内的全宽水平细线（部分版本分隔线挂在主面板而非输入容器内）
    AWECommentContainerViewController *ownerController = DKCommentControllerForView(container);
    if (ownerController.isViewLoaded) {
        UIViewController *innerVC = DKChildControllerNamed(
            ownerController, @"AWECommentPanelContainerSwiftImpl.CommentContainerInnerViewController");
        NSArray<UIView *> *roots = innerVC.isViewLoaded ? @[ ownerController.view, innerVC.view ] : @[ ownerController.view ];
        for (UIView *panelRoot in roots) {
            CGFloat prW = CGRectGetWidth(panelRoot.bounds), prH = CGRectGetHeight(panelRoot.bounds);
            if (prW <= 40.0 || prH <= 120.0) continue;
            for (UIView *sub in panelRoot.subviews) {
                if (sub == container || [sub isKindOfClass:UIScrollView.class] || [sub isKindOfClass:UIVisualEffectView.class]) continue;
                if (sub.subviews.count == 0 && CGRectGetWidth(sub.bounds) >= prW * 0.70
                    && CGRectGetHeight(sub.bounds) > 0.0 && CGRectGetHeight(sub.bounds) <= 3.0
                    && CGRectGetMinY(sub.frame) >= prH - 116.0) {
                    if (!objc_getAssociatedObject(sub, &kFloatHairlineSavedAlphaKey)) {
                        objc_setAssociatedObject(sub, &kFloatHairlineSavedAlphaKey, @(sub.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        [tracked addObject:sub];
                    }
                    if (sub.alpha > 0.001) sub.alpha = 0.0;
                }
            }
        }
    }
    if (trackedLayers.count > 0) {
        objc_setAssociatedObject(container, &kFloatTrackedLayersKey, trackedLayers, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    // 2. 输入框自身化为纯净无遮罩悬浮液态玻璃胶囊（iOS 26+ 由 DKCommentGlass 在 field 内挂载原生交互式 UIGlassEffect）。
    UIView *existingShadow = objc_getAssociatedObject(container, &kFloatShadowCarrierKey);
    if (existingShadow) {
        [existingShadow removeFromSuperview];
        objc_setAssociatedObject(container, &kFloatShadowCarrierKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    DKFloatSavedFieldState *fieldState = objc_getAssociatedObject(field, &kFloatFieldSavedStateKey);
    if (!fieldState) {
        fieldState = [DKFloatSavedFieldState new];
        fieldState.cornerRadius = field.layer.cornerRadius;
        fieldState.cornerCurve = field.layer.cornerCurve ?: kCACornerCurveCircular;
        fieldState.borderWidth = field.layer.borderWidth;
        fieldState.borderColor = field.layer.borderColor ? [UIColor colorWithCGColor:field.layer.borderColor] : nil;
        fieldState.backgroundColor = field.backgroundColor;
        objc_setAssociatedObject(field, &kFloatFieldSavedStateKey, fieldState, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [tracked addObject:field];
    }
    CGFloat fh = CGRectGetHeight(field.bounds);
    CGFloat pillRadius = (fh >= 24.0 && fh <= 54.0) ? (fh * 0.5) : MAX(18.0, fieldState.cornerRadius);
    field.layer.cornerRadius = pillRadius;
    field.layer.cornerCurve = kCACornerCurveContinuous;

    if (DKGlassOSAvailable()) {
        // 确保输入框胶囊真实挂上了有效的 UIGlassEffect 玻璃视图；若刚从悬浮编辑卡片退回尚未重挂，立即触发同步并兜底可见半透明材质，绝不允许出现图三全透明隐形状态。
        BOOL hasActiveFieldGlass = NO;
        for (UIView *fSub in field.subviews) {
            if ([fSub isKindOfClass:UIVisualEffectView.class] && !fSub.hidden && fSub.alpha > 0.01
                && ((UIVisualEffectView *)fSub).effect != nil) {
                hasActiveFieldGlass = YES;
                break;
            }
        }
        if (!hasActiveFieldGlass) {
            AWECommentContainerViewController *ownerVC = DKCommentControllerForView(container);
            if (ownerVC) DKCommentGlassSyncController(ownerVC);
            for (UIView *fSub in field.subviews) {
                if ([fSub isKindOfClass:UIVisualEffectView.class] && !fSub.hidden && fSub.alpha > 0.01
                    && ((UIVisualEffectView *)fSub).effect != nil) {
                    hasActiveFieldGlass = YES;
                    break;
                }
            }
        }
        if (hasActiveFieldGlass) {
            // 原生 UIGlassEffect 自带光学高光折射边缘，不叠加人为白框或黑色阴影遮罩雾气，保持纯粹通透悬浮感
            field.layer.borderWidth = 0.0;
            field.layer.borderColor = nil;
        } else {
            BOOL dark = DKCommentGlassIsActiveDarkStyle()
                || (DKInsPageInterfaceStyle(container) == UIUserInterfaceStyleDark);
            CGFloat scale = MAX(1.0, container.traitCollection.displayScale);
            field.layer.borderWidth = 0.6 / scale;
            field.layer.borderColor = (dark ? [UIColor colorWithWhite:1.0 alpha:0.18]
                                            : [UIColor colorWithWhite:0.0 alpha:0.10]).CGColor;
            if (!field.backgroundColor || CGColorGetAlpha(field.backgroundColor.CGColor) < 0.06) {
                field.backgroundColor = dark
                    ? [UIColor colorWithWhite:1.0 alpha:0.14]
                    : [UIColor colorWithWhite:0.0 alpha:0.07];
            }
        }
    } else {
        BOOL dark = DKCommentGlassIsActiveDarkStyle()
            || (DKInsPageInterfaceStyle(container) == UIUserInterfaceStyleDark);
        CGFloat scale = MAX(1.0, container.traitCollection.displayScale);
        field.layer.borderWidth = 0.6 / scale;
        field.layer.borderColor = (dark ? [UIColor colorWithWhite:1.0 alpha:0.16]
                                        : [UIColor colorWithWhite:0.0 alpha:0.08]).CGColor;
        if (!field.backgroundColor || CGColorGetAlpha(field.backgroundColor.CGColor) < 0.35) {
            field.backgroundColor = dark
                ? [UIColor colorWithRed:0.16 green:0.17 blue:0.20 alpha:0.88]
                : [UIColor colorWithRed:0.95 green:0.95 blue:0.97 alpha:0.88];
        }
    }
}

#pragma mark - 悬浮评论输入框（键盘弹起圆角卡片，图五形态）

static BOOL DKCommentEditCardShouldUseDarkStyle(UIView *container, AWECommentContainerViewController *controller) {
    if (controller && DKGlassOSAvailable() && DKPrefBool(DKKeyCommentGlass)) {
        UIUserInterfaceStyle gs = DKCommentGlassEffectiveStyle();
        if (gs != UIUserInterfaceStyleUnspecified) return (gs == UIUserInterfaceStyleDark);
    }
    if (DKCommentIsNoteDetailContainer(container)) {
        return DKNotePageStyle(container) == UIUserInterfaceStyleDark;
    }
    return DKPluginInterfaceStyle(container) == UIUserInterfaceStyleDark;
}

static BOOL DKCommentWindowsShareScene(UIWindow *a, UIWindow *b) {
    if (!a || !b) return NO;
    if (a == b) return YES;
    return a.windowScene != nil && a.windowScene == b.windowScene;
}

static UIView *DKFindDetailInputContainerInBackground(UIView *bg) {
    Class inputCls = DKCommentInputContainerClass();
    if (!bg || !inputCls) return nil;
    for (UIView *sub in bg.subviews) {
        if ([sub isKindOfClass:inputCls]) return sub;
    }
    return nil;
}

UIView *DKCommentActiveDetailEditContainer(void) {
    UIView *detail = gDetailEditContainer;
    if (detail && detail.window && DKCommentFloatingEditCardActiveForContainer(detail)) {
        return detail;
    }
    for (UIView *bg in gDetailInputBackgroundViews.allObjects) {
        if (!bg.window || bg.hidden || bg.alpha <= 0.01) continue;
        UIView *c = DKFindDetailInputContainerInBackground(bg);
        if (c && DKCommentFloatingEditCardActiveForContainer(c)) return c;
    }
    for (UIView *c in gNoteDetailInputContainers.allObjects) {
        if (c.window && DKCommentFloatingEditCardActiveForContainer(c)) return c;
    }
    return nil;
}

static void DKTrackEmoticonBackdropView(UIView *bar, UIView *target, NSHashTable<UIView *> *tracked) {
    if (!target || DKCommentEmojiScrubOwnsView(target)) return;
    [tracked addObject:target];
    (void)bar;
}

static void DKClearEmoticonBarLayerBackdrops(UIView *host,
                                             CGFloat minWidth,
                                             NSMutableArray<DKFloatSavedSublayerOpacity *> *trackedLayers) {
    for (CALayer *sublayer in [host.layer.sublayers copy]) {
        if (sublayer.delegate != nil) continue;
        CGRect lf = sublayer.frame;
        BOOL isHairline = CGRectGetWidth(lf) >= minWidth * 0.50 && CGRectGetHeight(lf) > 0.0 && CGRectGetHeight(lf) <= 3.0;
        BOOL isBackdrop = CGRectGetWidth(lf) >= minWidth * 0.65 && CGRectGetHeight(lf) >= 20.0
            && (sublayer.backgroundColor != NULL || [sublayer isKindOfClass:CAGradientLayer.class]);
        if ((isHairline || isBackdrop) && sublayer.opacity > 0.001f) {
            BOOL exists = NO;
            for (DKFloatSavedSublayerOpacity *e in trackedLayers) {
                if (e.layer == sublayer) { exists = YES; break; }
            }
            if (!exists) {
                DKFloatSavedSublayerOpacity *rec = [DKFloatSavedSublayerOpacity new];
                rec.layer = sublayer;
                rec.opacity = sublayer.opacity;
                [trackedLayers addObject:rec];
            }
            sublayer.opacity = 0.0f;
        }
    }
}

static void DKClearEmoticonBarMask(UIView *bar) {
    if (!bar) return;
    CGFloat barW = CGRectGetWidth(bar.bounds);
    CGFloat barH = CGRectGetHeight(bar.bounds);

    if (!objc_getAssociatedObject(bar, &kEditCardSavedBgKey)) {
        objc_setAssociatedObject(bar, &kEditCardSavedBgKey,
                                 bar.backgroundColor ?: NSNull.null,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!objc_getAssociatedObject(bar, &kEditCardEmoticonSavedOpaqueKey)) {
        objc_setAssociatedObject(bar, &kEditCardEmoticonSavedOpaqueKey, @(bar.opaque), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(bar, &kEditCardEmoticonManagedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (bar.backgroundColor && ![bar.backgroundColor isEqual:UIColor.clearColor]) {
        bar.backgroundColor = UIColor.clearColor;
    }
    if (bar.opaque) bar.opaque = NO;

    NSHashTable<UIView *> *tracked = objc_getAssociatedObject(bar, &kEditCardEmoticonTrackedViewsKey);
    if (!tracked) {
        tracked = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(bar, &kEditCardEmoticonTrackedViewsKey, tracked, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSMutableArray<DKFloatSavedSublayerOpacity *> *trackedLayers = objc_getAssociatedObject(bar, &kEditCardEmoticonTrackedLayersKey);
    if (!trackedLayers) {
        trackedLayers = [NSMutableArray array];
        objc_setAssociatedObject(bar, &kEditCardEmoticonTrackedLayersKey, trackedLayers, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    DKClearEmoticonBarLayerBackdrops(bar, barW, trackedLayers);

    // Clear opaque white masks/hairlines/backdrops on wide container descendants (e.g., UICollectionView, wrapper UIView)
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithArray:bar.subviews];
    NSMutableArray<NSNumber *> *depths = [NSMutableArray arrayWithCapacity:queue.count];
    for (NSUInteger i = 0; i < queue.count; i++) [depths addObject:@(1)];
    for (NSUInteger idx = 0; idx < queue.count; idx++) {
        UIView *sub = queue[idx];
        NSUInteger d = depths[idx].unsignedIntegerValue;
        if (DKCommentEmojiScrubOwnsView(sub) || [sub isKindOfClass:DKCommentFloatingEditCardView.class]) continue;
        if ([sub isKindOfClass:UIVisualEffectView.class]) {
            if (!objc_getAssociatedObject(sub, &kEditCardEmoticonSavedAlphaKey)) {
                objc_setAssociatedObject(sub, &kEditCardEmoticonSavedAlphaKey, @(sub.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKTrackEmoticonBackdropView(bar, sub, tracked);
            }
            if (sub.alpha > 0.001) sub.alpha = 0.0;
            continue;
        }
        if ([sub isKindOfClass:UIControl.class] || [sub isKindOfClass:UILabel.class]
            || [sub isKindOfClass:UIImageView.class]) {
            continue;
        }
        CGSize sz = sub.bounds.size;
        if (sz.height > 0.0 && sz.height <= 3.0 && sz.width >= barW * 0.50) {
            if (!objc_getAssociatedObject(sub, &kEditCardEmoticonSavedAlphaKey)) {
                objc_setAssociatedObject(sub, &kEditCardEmoticonSavedAlphaKey, @(sub.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKTrackEmoticonBackdropView(bar, sub, tracked);
            }
            if (sub.alpha > 0.001) sub.alpha = 0.0;
            continue;
        }
        if (sz.width >= barW * 0.65) {
            if (sub.backgroundColor && CGColorGetAlpha(sub.backgroundColor.CGColor) > 0.005) {
                if (!objc_getAssociatedObject(sub, &kEditCardSavedBgKey)) {
                    objc_setAssociatedObject(sub, &kEditCardSavedBgKey, sub.backgroundColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    DKTrackEmoticonBackdropView(bar, sub, tracked);
                }
                sub.backgroundColor = UIColor.clearColor;
            }
            if (sub.opaque) {
                if (!objc_getAssociatedObject(sub, &kEditCardEmoticonSavedOpaqueKey)) {
                    objc_setAssociatedObject(sub, &kEditCardEmoticonSavedOpaqueKey, @(sub.opaque), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    DKTrackEmoticonBackdropView(bar, sub, tracked);
                }
                sub.opaque = NO;
            }
            DKClearEmoticonBarLayerBackdrops(sub, barW, trackedLayers);
        }
        if (d < 3) {
            for (UIView *child in sub.subviews) {
                [queue addObject:child];
                [depths addObject:@(d + 1)];
            }
        }
    }

    // Also clear tight-height accessory wrapper superview/sibling backdrops in UITextEffectsWindow
    // Only the app-owned accessory is styled. Its keyboard host and siblings belong to UIKit.
}

static void DKRestoreFloatingEditEmoticonBar(UIView *bar) {
    if (!bar || ![objc_getAssociatedObject(bar, &kEditCardEmoticonManagedKey) boolValue]) return;
    objc_setAssociatedObject(bar, &kEditCardEmoticonManagedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSHashTable<UIView *> *tracked = objc_getAssociatedObject(bar, &kEditCardEmoticonTrackedViewsKey);
    for (UIView *v in tracked.allObjects) {
        UIColor *original = objc_getAssociatedObject(v, &kEditCardSavedBgKey);
        if (original) {
            if ([v.backgroundColor isEqual:UIColor.clearColor]) v.backgroundColor = original;
            objc_setAssociatedObject(v, &kEditCardSavedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSNumber *origOpaque = objc_getAssociatedObject(v, &kEditCardEmoticonSavedOpaqueKey);
        if (origOpaque) {
            v.opaque = origOpaque.boolValue;
            objc_setAssociatedObject(v, &kEditCardEmoticonSavedOpaqueKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSNumber *origAlpha = objc_getAssociatedObject(v, &kEditCardEmoticonSavedAlphaKey);
        if (origAlpha) {
            v.alpha = origAlpha.doubleValue;
            objc_setAssociatedObject(v, &kEditCardEmoticonSavedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    objc_setAssociatedObject(bar, &kEditCardEmoticonTrackedViewsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    NSArray<DKFloatSavedSublayerOpacity *> *trackedLayers = objc_getAssociatedObject(bar, &kEditCardEmoticonTrackedLayersKey);
    for (DKFloatSavedSublayerOpacity *entry in trackedLayers) {
        if (entry.layer) entry.layer.opacity = entry.opacity;
    }
    objc_setAssociatedObject(bar, &kEditCardEmoticonTrackedLayersKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    NSNumber *savedOpaque = objc_getAssociatedObject(bar, &kEditCardEmoticonSavedOpaqueKey);
    if (savedOpaque) {
        bar.opaque = savedOpaque.boolValue;
        objc_setAssociatedObject(bar, &kEditCardEmoticonSavedOpaqueKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    id savedBg = objc_getAssociatedObject(bar, &kEditCardSavedBgKey);
    if (savedBg) {
        bar.backgroundColor = (savedBg == NSNull.null) ? nil : (UIColor *)savedBg;
        objc_setAssociatedObject(bar, &kEditCardSavedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKSyncFloatingEditEmoticonBarsForContainer(UIView *container, BOOL active, CGFloat bottom) {
    for (UIView *bar in gEditCardEmoticonBars.allObjects) {
        if (bar.window && container.window && !DKCommentWindowsShareScene(bar.window, container.window)) continue;
        if (!active || !bar.window || !bar.superview || bar.hidden || bar.alpha <= 0.01 || CGRectIsEmpty(bar.bounds)) {
            DKRestoreFloatingEditEmoticonBar(bar);
            continue;
        }
        CGRect rect = DKCommentAccessoryRect(bar, container);
        CGFloat delta = CGRectGetMinY(rect) - bottom;
        if (delta < -1 || delta > 60 || CGRectGetHeight(rect) < 24 || CGRectGetHeight(rect) > 68) {
            DKRestoreFloatingEditEmoticonBar(bar);
            continue;
        }
        DKClearEmoticonBarMask(bar);
    }
}

static char kEditCardDismissTokenKey;

static void DKRestoreFloatingEditCardAppearance(UIView *container) {
    if (!container) return;
    DKCommentFloatingEditCardView *cardView = objc_getAssociatedObject(container, &kEditCardViewKey);
    BOOL animateCardMorphOut = (cardView != nil
                                && cardView.superview == container
                                && !cardView.hidden
                                && cardView.alpha > 0.05
                                && container.window != nil
                                && [UIView inheritedAnimationDuration] > 0.01
                                && !UIAccessibilityIsReduceMotionEnabled());
    if (cardView && !animateCardMorphOut) {
        [cardView removeFromSuperview];
        objc_setAssociatedObject(container, &kEditCardViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSNumber *savedContainerClips = objc_getAssociatedObject(container, &kEditCardSavedClipsKey);
    if (savedContainerClips && !animateCardMorphOut) {
        container.clipsToBounds = savedContainerClips.boolValue;
        objc_setAssociatedObject(container, &kEditCardSavedClipsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSHashTable<UIView *> *tracked = objc_getAssociatedObject(container, &kEditCardTrackedViewsKey);
    for (UIView *v in tracked.allObjects) {
        NSValue *savedT = objc_getAssociatedObject(v, &kEditCardSavedTransformKey);
        if (savedT) {
            v.transform = savedT.CGAffineTransformValue;
            objc_setAssociatedObject(v, &kEditCardSavedTransformKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id savedBg = objc_getAssociatedObject(v, &kEditCardSavedBgKey);
        if (savedBg) {
            if (!DKPrefBool(DKKeyCommentGlass) || container == gDetailEditContainer) {
                v.backgroundColor = (savedBg == NSNull.null) ? nil : (UIColor *)savedBg;
            }
            objc_setAssociatedObject(v, &kEditCardSavedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSNumber *savedAlpha = objc_getAssociatedObject(v, &kFloatHairlineSavedAlphaKey);
        if (savedAlpha) {
            v.alpha = savedAlpha.doubleValue;
            objc_setAssociatedObject(v, &kFloatHairlineSavedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKFloatSavedFieldState *fieldState = objc_getAssociatedObject(v, &kFloatFieldSavedStateKey);
        if (fieldState) {
            v.layer.cornerRadius = fieldState.cornerRadius;
            v.layer.cornerCurve = fieldState.cornerCurve ?: kCACornerCurveCircular;
            v.layer.borderWidth = fieldState.borderWidth;
            v.layer.borderColor = fieldState.borderColor.CGColor;
            BOOL hasGlassChild = NO;
            for (UIView *sub in v.subviews) {
                if ([sub isKindOfClass:UIVisualEffectView.class] && ((UIVisualEffectView *)sub).effect != nil) {
                    hasGlassChild = YES;
                    break;
                }
            }
            if (!hasGlassChild && fieldState.backgroundColor
                && CGColorGetAlpha(fieldState.backgroundColor.CGColor) > 0.005) {
                v.backgroundColor = fieldState.backgroundColor;
            }
            objc_setAssociatedObject(v, &kFloatFieldSavedStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    objc_setAssociatedObject(container, &kEditCardTrackedViewsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKSyncFloatingEditEmoticonBarsForContainer(container, NO, 0);

    if (animateCardMorphOut && cardView) {
        // 关闭输入框时禁止在第 0 帧瞬时拔除悬浮卡片造成白灰闪烁；
        // 让悬浮卡片在 t = 0 立即跟随系统键盘退场时长与曲线（无弹簧过冲回弹）平滑收敛至常驻胶囊位置并柔顺渐隐。
        UIView *field = DKFindFloatingInputField(container);
        CGRect targetFrame = (field && field.superview)
            ? [field convertRect:field.bounds toView:container]
            : CGRectMake(kDKEditCardSideMargin, 6.0,
                         MAX(120.0, CGRectGetWidth(container.bounds) - kDKEditCardSideMargin * 2.0), 38.0);
        NSUInteger nextToken = [objc_getAssociatedObject(cardView, &kEditCardDismissTokenKey) unsignedIntegerValue] + 1;
        objc_setAssociatedObject(cardView, &kEditCardDismissTokenKey, @(nextToken), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIView *weakContainer = container;
        __weak DKCommentFloatingEditCardView *weakCard = cardView;
        NSTimeInterval inheritedDur = [UIView inheritedAnimationDuration];
        NSTimeInterval morphDur = (inheritedDur > 0.05 && inheritedDur <= 0.45) ? inheritedDur : 0.24;
        [UIView animateWithDuration:morphDur
                              delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState
                                  | UIViewAnimationOptionAllowUserInteraction
                                  | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            weakCard.frame = targetFrame;
            weakCard.alpha = 0.0;
        } completion:^(__unused BOOL finished) {
            DKCommentFloatingEditCardView *strongCard = weakCard;
            UIView *strongContainer = weakContainer;
            if (!strongCard) return;
            NSUInteger curToken = [objc_getAssociatedObject(strongCard, &kEditCardDismissTokenKey) unsignedIntegerValue];
            if (curToken != nextToken) return;
            [strongCard removeFromSuperview];
            strongCard.alpha = 1.0;
            if (strongContainer) {
                if (objc_getAssociatedObject(strongContainer, &kEditCardViewKey) == strongCard) {
                    objc_setAssociatedObject(strongContainer, &kEditCardViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                NSNumber *clipsAfter = objc_getAssociatedObject(strongContainer, &kEditCardSavedClipsKey);
                if (clipsAfter) {
                    strongContainer.clipsToBounds = clipsAfter.boolValue;
                    objc_setAssociatedObject(strongContainer, &kEditCardSavedClipsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
            }
        }];
    }

    if (gDetailEditContainer == container) {
        BOOL keepNoteDark = DKCommentIsNoteDetailContainer(container)
            && (DKNotePageStyle(container) == UIUserInterfaceStyleDark);
        DKCommentSyncDetailEditorInk(DKCommentFindMiddleContainerSubview(container), keepNoteDark);
        gDetailEditContainer = nil;
        // The editing card just restored its cached native field background.
        // Reconcile the stationary capsule in this layout transaction.
        [container.superview setNeedsLayout];
    }
}

static char kNonFloatFieldTrackedViewsKey;
static char kNonFloatSavedTransformKey;
static char kNonFloatSavedCornerKey;
static char kEditCardSubShiftDeltaKey;
static char kInsRedSendBtnSavedStateKey;
static NSHashTable<UIButton *> *gStyledSendButtons = nil;

@interface DKSavedSendButtonStyle : NSObject
@property (nonatomic, strong) UIColor *backgroundColor;
@property (nonatomic, assign) BOOL hadBackgroundColor;
@property (nonatomic, assign) CGFloat cornerRadius;
@property (nonatomic, copy) CALayerCornerCurve cornerCurve;
@property (nonatomic, assign) CGFloat borderWidth;
@property (nonatomic, strong) UIColor *borderColor;
@property (nonatomic, assign) BOOL clipsToBounds;
@property (nonatomic, strong) UIColor *normalTitleColor;
@property (nonatomic, strong) UIColor *highlightedTitleColor;
@property (nonatomic, strong) UIColor *disabledTitleColor;
@property (nonatomic, strong) UIColor *selectedTitleColor;
@end

@implementation DKSavedSendButtonStyle
@end

static BOOL DKIsCommentSendButtonCandidate(UIView *view) {
    if (![view isKindOfClass:UIButton.class]) return NO;
    NSString *aid = view.accessibilityIdentifier;
    if ([aid isEqualToString:@"CommentInputViewSendButton"]) return YES;
    UIButton *btn = (UIButton *)view;
    NSString *title = [btn titleForState:UIControlStateNormal] ?: btn.currentTitle ?: btn.titleLabel.text;
    if ([title isEqualToString:@"发送"] || [title isEqualToString:@"发布"]) {
        CGFloat w = CGRectGetWidth(btn.bounds);
        CGFloat h = CGRectGetHeight(btn.bounds);
        return (w >= 32.0 && w <= 110.0 && h >= 20.0 && h <= 48.0);
    }
    return NO;
}

static void DKCollectCommentSendButtons(UIView *root, NSUInteger depth, NSMutableArray<UIButton *> *outBtns) {
    if (!root || depth > 7 || !outBtns) return;
    if (DKIsCommentSendButtonCandidate(root)) {
        [outBtns addObject:(UIButton *)root];
        return;
    }
    for (UIView *sub in root.subviews) {
        DKCollectCommentSendButtons(sub, depth + 1, outBtns);
    }
}

static void DKRestoreInsRedSendButton(UIButton *btn) {
    if (!btn) return;
    DKSavedSendButtonStyle *saved = objc_getAssociatedObject(btn, &kInsRedSendBtnSavedStateKey);
    if (!saved) return;
    btn.backgroundColor = saved.hadBackgroundColor ? saved.backgroundColor : nil;
    btn.layer.cornerRadius = saved.cornerRadius;
    btn.layer.cornerCurve = saved.cornerCurve ?: kCACornerCurveCircular;
    btn.layer.borderWidth = saved.borderWidth;
    btn.layer.borderColor = saved.borderColor.CGColor;
    btn.clipsToBounds = saved.clipsToBounds;
    [btn setTitleColor:saved.normalTitleColor forState:UIControlStateNormal];
    [btn setTitleColor:saved.highlightedTitleColor forState:UIControlStateHighlighted];
    [btn setTitleColor:saved.disabledTitleColor forState:UIControlStateDisabled];
    [btn setTitleColor:saved.selectedTitleColor forState:UIControlStateSelected];
    if (btn.titleLabel && saved.normalTitleColor) {
        btn.titleLabel.textColor = saved.normalTitleColor;
    }
    objc_setAssociatedObject(btn, &kInsRedSendBtnSavedStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKStyleSingleInsRedSendButton(UIButton *btn, BOOL enabled) {
    if (!btn) return;
    if (!enabled) {
        DKRestoreInsRedSendButton(btn);
        return;
    }
    DKSavedSendButtonStyle *saved = objc_getAssociatedObject(btn, &kInsRedSendBtnSavedStateKey);
    if (!saved) {
        saved = [DKSavedSendButtonStyle new];
        saved.hadBackgroundColor = (btn.backgroundColor != nil);
        saved.backgroundColor = btn.backgroundColor;
        saved.cornerRadius = btn.layer.cornerRadius;
        saved.cornerCurve = btn.layer.cornerCurve ?: kCACornerCurveCircular;
        saved.borderWidth = btn.layer.borderWidth;
        saved.borderColor = btn.layer.borderColor ? [UIColor colorWithCGColor:btn.layer.borderColor] : nil;
        saved.clipsToBounds = btn.clipsToBounds;
        saved.normalTitleColor = [btn titleColorForState:UIControlStateNormal] ?: btn.titleLabel.textColor;
        saved.highlightedTitleColor = [btn titleColorForState:UIControlStateHighlighted];
        saved.disabledTitleColor = [btn titleColorForState:UIControlStateDisabled];
        saved.selectedTitleColor = [btn titleColorForState:UIControlStateSelected];
        objc_setAssociatedObject(btn, &kInsRedSendBtnSavedStateKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!gStyledSendButtons) gStyledSendButtons = [NSHashTable weakObjectsHashTable];
        [gStyledSendButtons addObject:btn];
    }
    UIColor *insRed = [UIColor colorWithRed:1.0 green:(48.0 / 255.0) blue:(64.0 / 255.0) alpha:1.0];
    CGFloat h = CGRectGetHeight(btn.bounds);
    CGFloat pillR = (h >= 16.0) ? (h * 0.5) : 16.0;
    if (![btn.backgroundColor isEqual:insRed]) btn.backgroundColor = insRed;
    if (fabs(btn.layer.cornerRadius - pillR) > 0.2) btn.layer.cornerRadius = pillR;
    btn.layer.cornerCurve = kCACornerCurveContinuous;
    if (btn.layer.borderWidth != 0.0) btn.layer.borderWidth = 0.0;
    if (!btn.clipsToBounds) btn.clipsToBounds = YES;
    UIColor *white = UIColor.whiteColor;
    UIColor *dimWhite = [UIColor colorWithWhite:1.0 alpha:0.88];
    [btn setTitleColor:white forState:UIControlStateNormal];
    [btn setTitleColor:dimWhite forState:UIControlStateHighlighted];
    [btn setTitleColor:dimWhite forState:UIControlStateDisabled];
    [btn setTitleColor:white forState:UIControlStateSelected];
    if (btn.titleLabel && ![btn.titleLabel.textColor isEqual:white]) {
        btn.titleLabel.textColor = white;
    }
}

static void DKSyncInsRedSendButtonsInContainer(UIView *container) {
    BOOL redOn = DKCommentInsRedSendButtonPrefEnabled();
    if (!redOn) {
        if (gStyledSendButtons.count > 0) {
            for (UIButton *b in gStyledSendButtons.allObjects) {
                DKRestoreInsRedSendButton(b);
            }
            [gStyledSendButtons removeAllObjects];
        }
        return;
    }
    if (!container) return;
    NSMutableArray<UIButton *> *buttons = [NSMutableArray arrayWithCapacity:2];
    DKCollectCommentSendButtons(container, 0, buttons);
    for (UIButton *btn in buttons) {
        DKStyleSingleInsRedSendButton(btn, YES);
    }
}

static void DKFindCommentTextAndPlaceholderInTree(UIView *root, NSUInteger depth,
                                                  UIView **textContainerOut, UILabel **placeholderOut) {
    if (!root || depth > 5) return;
    NSString *aid = root.accessibilityIdentifier;
    if (textContainerOut && !*textContainerOut) {
        if ([aid isEqualToString:@"CommentInputViewTextView"]
            || [NSStringFromClass(root.class) hasSuffix:@"CommentInputTextView"]) {
            *textContainerOut = root;
            return;
        }
    }
    if (placeholderOut && !*placeholderOut && [root isKindOfClass:UILabel.class]) {
        if ([aid isEqualToString:@"CommentInputViewTextViewPlaceHolderLabel"]
            || (((UILabel *)root).text.length > 0
                && ([((UILabel *)root).text containsString:@"评论"]
                    || [((UILabel *)root).text containsString:@"回复"]
                    || [((UILabel *)root).text containsString:@"说说"]))) {
            *placeholderOut = (UILabel *)root;
            return;
        }
    }
    for (UIView *sub in root.subviews) {
        DKFindCommentTextAndPlaceholderInTree(sub, depth + 1, textContainerOut, placeholderOut);
    }
}

static CGRect DKUntransformedRectInView(UIView *target, UIView *ancestor) {
    if (!target || !ancestor || !target.superview) return CGRectNull;
    CGRect raw = CGRectMake(target.center.x - CGRectGetWidth(target.bounds) * 0.5,
                            target.center.y - CGRectGetHeight(target.bounds) * 0.5,
                            CGRectGetWidth(target.bounds),
                            CGRectGetHeight(target.bounds));
    return [target.superview convertRect:raw toView:ancestor];
}

// 修复图一：未开启悬浮评论输入框时，键盘弹起多行编辑态下输入框圆角收敛为 18pt 并平衡文字与占位语左上间距。
static void DKRestoreNonFloatingEditingFieldSpacing(UIView *container) {
    if (!container) return;
    NSHashTable<UIView *> *tracked = objc_getAssociatedObject(container, &kNonFloatFieldTrackedViewsKey);
    if (!tracked) return;
    for (UIView *v in tracked.allObjects) {
        NSValue *savedT = objc_getAssociatedObject(v, &kNonFloatSavedTransformKey);
        if (savedT) {
            v.transform = savedT.CGAffineTransformValue;
            objc_setAssociatedObject(v, &kNonFloatSavedTransformKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSNumber *savedR = objc_getAssociatedObject(v, &kNonFloatSavedCornerKey);
        if (savedR) {
            v.layer.cornerRadius = savedR.doubleValue;
            objc_setAssociatedObject(v, &kNonFloatSavedCornerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    objc_setAssociatedObject(container, &kNonFloatFieldTrackedViewsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKApplyNonFloatingEditingFieldSpacing(UIView *container, BOOL activeNonFloatEditing) {
    if (!container) return;
    if (!activeNonFloatEditing) {
        if (objc_getAssociatedObject(container, &kNonFloatFieldTrackedViewsKey)) {
            DKRestoreNonFloatingEditingFieldSpacing(container);
        }
        return;
    }
    UIView *field = DKFindFloatingInputField(container);
    if (!field || CGRectGetHeight(field.bounds) <= 46.0) {
        if (objc_getAssociatedObject(container, &kNonFloatFieldTrackedViewsKey)) {
            DKRestoreNonFloatingEditingFieldSpacing(container);
        }
        return;
    }
    NSHashTable<UIView *> *tracked = objc_getAssociatedObject(container, &kNonFloatFieldTrackedViewsKey);
    if (!tracked) {
        tracked = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(container, &kNonFloatFieldTrackedViewsKey, tracked, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (field.layer.cornerRadius > 20.0) {
        if (!objc_getAssociatedObject(field, &kNonFloatSavedCornerKey)) {
            objc_setAssociatedObject(field, &kNonFloatSavedCornerKey, @(field.layer.cornerRadius), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [tracked addObject:field];
        }
        field.layer.cornerRadius = 18.0;
        field.layer.cornerCurve = kCACornerCurveContinuous;
    }
    if (@available(iOS 26.0, *)) {
        for (UIView *fSub in field.subviews) {
            if ([fSub isKindOfClass:UIVisualEffectView.class]) {
                fSub.cornerConfiguration =
                    [UICornerConfiguration configurationWithUniformRadius:[UICornerRadius fixedRadius:18.0]];
            }
        }
    }
    UIView *middle = DKCommentFindMiddleContainerSubview(container) ?: container;
    UIView *textWrap = nil;
    UILabel *placeholder = nil;
    DKFindCommentTextAndPlaceholderInTree(middle, 0, &textWrap, &placeholder);
    UIView *anchorView = textWrap ?: placeholder;
    if (!anchorView) return;
    CGRect fieldRect = DKUntransformedRectInView(field, middle);
    CGRect textRect = DKUntransformedRectInView(anchorView, middle);
    if (CGRectIsNull(fieldRect) || CGRectIsNull(textRect) || CGRectIsEmpty(fieldRect)) return;
    CGFloat desiredMinX = CGRectGetMinX(fieldRect) + 16.0;
    CGFloat desiredMinY = CGRectGetMinY(fieldRect) + 12.0;
    CGFloat dx = MAX(0.0, MIN(12.0, desiredMinX - CGRectGetMinX(textRect)));
    CGFloat maxDy = MAX(0.0, CGRectGetMaxY(fieldRect) - 10.0 - CGRectGetMaxY(textRect));
    CGFloat dy = MAX(0.0, MIN(maxDy, MIN(10.0, desiredMinY - CGRectGetMinY(textRect))));
    CGAffineTransform shiftT = (dx > 0.2 || dy > 0.2) ? CGAffineTransformMakeTranslation(dx, dy) : CGAffineTransformIdentity;
    NSArray<UIView *> *pair = textWrap && placeholder ? @[ textWrap, placeholder ]
                            : (textWrap ? @[ textWrap ] : @[ placeholder ]);
    for (UIView *tv in pair) {
        if ([tv isDescendantOfView:anchorView] && tv != anchorView) continue;
        if (!objc_getAssociatedObject(tv, &kNonFloatSavedTransformKey)) {
            objc_setAssociatedObject(tv, &kNonFloatSavedTransformKey,
                                     [NSValue valueWithCGAffineTransform:tv.transform],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [tracked addObject:tv];
        }
        if (!CGAffineTransformEqualToTransform(tv.transform, shiftT)) {
            tv.transform = shiftT;
        }
    }
}

static void DKApplyFloatingEditCardAppearance(UIView *container, BOOL activeCard) {
    if (!container) return;
    if (!activeCard) {
        if (objc_getAssociatedObject(container, &kEditCardViewKey)
            || objc_getAssociatedObject(container, &kEditCardTrackedViewsKey)) {
            DKRestoreFloatingEditCardAppearance(container);
        }
        return;
    }

    CGFloat lift, rawTop, rawBottom;
    CGRect cardFrame = DKCommentEditCardGeometry(container, &lift, &rawTop, &rawBottom);
    if (CGRectIsNull(cardFrame) || CGRectIsEmpty(cardFrame)) {
        if (objc_getAssociatedObject(container, &kEditCardViewKey)) DKRestoreFloatingEditCardAppearance(container);
        return;
    }

    if (!objc_getAssociatedObject(container, &kEditCardSavedClipsKey)) {
        objc_setAssociatedObject(container, &kEditCardSavedClipsKey, @(container.clipsToBounds), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (container.clipsToBounds) container.clipsToBounds = NO;

    NSHashTable<UIView *> *tracked = objc_getAssociatedObject(container, &kEditCardTrackedViewsKey);
    if (!tracked) {
        tracked = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(container, &kEditCardTrackedViewsKey, tracked, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    AWECommentContainerViewController *owner = DKCommentControllerForView(container);
    DKCommentFloatingEditCardView *cardView = objc_getAssociatedObject(container, &kEditCardViewKey);
    if (!cardView) {
        cardView = [[DKCommentFloatingEditCardView alloc] initWithFrame:cardFrame];
        objc_setAssociatedObject(container, &kEditCardViewKey, cardView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        NSUInteger cancelToken = [objc_getAssociatedObject(cardView, &kEditCardDismissTokenKey) unsignedIntegerValue] + 1;
        objc_setAssociatedObject(cardView, &kEditCardDismissTokenKey, @(cancelToken), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (cardView.alpha < .999) [cardView.layer removeAllAnimations];
    }
    cardView.userInteractionEnabled = NO;
    if (cardView.hidden) cardView.hidden = NO;
    if (cardView.alpha < 0.999) cardView.alpha = 1.0;
    if (cardView.superview != container) {
        [container insertSubview:cardView atIndex:0];
    } else if (container.subviews.firstObject != cardView) {
        [container sendSubviewToBack:cardView];
    }
    if (!CGRectEqualToRect(cardView.frame, cardFrame)) {
        cardView.frame = cardFrame;
    }
    BOOL dark = DKCommentEditCardShouldUseDarkStyle(container, owner);
    BOOL useLiquid = DKGlassOSAvailable();
    if (!owner) gDetailEditContainer = container;
    BOOL clearGlass = DKCommentIsNoteDetailContainer(container)
        ? (DKNoteGlassEnabled() ? DKPrefBool(DKKeyNoteDetailGlassClear)
                                : (DKPrefBool(DKKeyCommentGlass) && DKPrefBool(DKKeyCommentGlassClear)))
        : (!owner || (DKPrefBool(DKKeyCommentGlass) && DKPrefBool(DKKeyCommentGlassClear)));
    [cardView applyCardStyleDark:dark useLiquidGlass:useLiquid clearGlass:clearGlass];

    // 1. 清透容器背景、满宽底板与分隔细线，并将输入区主体（middleContainer 及上方附件条）上移 kDKEditCardFloatLift 嵌入圆角卡片。
    CGFloat containerW = CGRectGetWidth(container.bounds);
    CGFloat containerH = CGRectGetHeight(container.bounds);
    UIView *middle = DKCommentFindMiddleContainerSubview(container);
    if (!owner) DKCommentSyncDetailEditorInk(middle, dark);
    UIView *kbView = DKCommentFindKeyboardLayoutSubview(container);
    UIView *field = DKFindFloatingInputField(container);

    if (container.backgroundColor && ![container.backgroundColor isEqual:UIColor.clearColor]) {
        if (!objc_getAssociatedObject(container, &kEditCardSavedBgKey)) {
            objc_setAssociatedObject(container, &kEditCardSavedBgKey, container.backgroundColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [tracked addObject:container];
        }
        container.backgroundColor = UIColor.clearColor;
    }

    CGRect middleRest = middle ? DKCommentUnshiftedFrame(middle) : CGRectZero;
    CGAffineTransform liftT = CGAffineTransformMakeTranslation(0.0, -lift);

    for (UIView *sub in container.subviews) {
        if (sub == cardView || sub == kbView || [gEditCardEmoticonBars containsObject:sub]) continue;
        if ([sub isKindOfClass:UIVisualEffectView.class]) {
            if (!objc_getAssociatedObject(sub, &kFloatHairlineSavedAlphaKey)) {
                objc_setAssociatedObject(sub, &kFloatHairlineSavedAlphaKey, @(sub.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [tracked addObject:sub];
            }
            if (sub.alpha > 0.001) sub.alpha = 0.0;
            continue;
        }
        CGRect r = DKCommentUnshiftedFrame(sub);
        BOOL isFullCover = (CGRectGetWidth(r) >= containerW * 0.70 && CGRectGetHeight(r) >= containerH - 6.0);
        BOOL isHairline = (sub.subviews.count == 0 && CGRectGetWidth(r) >= containerW * 0.70
                           && CGRectGetHeight(r) > 0.0 && CGRectGetHeight(r) <= 3.0);
        if (isHairline) {
            if (!objc_getAssociatedObject(sub, &kFloatHairlineSavedAlphaKey)) {
                objc_setAssociatedObject(sub, &kFloatHairlineSavedAlphaKey, @(sub.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [tracked addObject:sub];
            }
            if (sub.alpha > 0.001) sub.alpha = 0.0;
            continue;
        }
        if (sub.backgroundColor && ![sub.backgroundColor isEqual:UIColor.clearColor]
            && (isFullCover || sub == middle || CGRectGetWidth(r) >= containerW * 0.70)) {
            if (!objc_getAssociatedObject(sub, &kEditCardSavedBgKey)) {
                objc_setAssociatedObject(sub, &kEditCardSavedBgKey, sub.backgroundColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [tracked addObject:sub];
            }
            sub.backgroundColor = UIColor.clearColor;
        }
        if (sub == middle || (!isFullCover && !sub.hidden && !CGRectIsEmpty(r)
                              && CGRectGetMaxY(r) <= CGRectGetMaxY(middleRest) + 6.0)) {
            if (!objc_getAssociatedObject(sub, &kEditCardSavedTransformKey)) {
                objc_setAssociatedObject(sub, &kEditCardSavedTransformKey,
                                         [NSValue valueWithCGAffineTransform:sub.transform],
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [tracked addObject:sub];
            }
            if (!CGAffineTransformEqualToTransform(sub.transform, liftT)) {
                sub.transform = liftT;
            }
        }
    }

    if (middle) {
        for (UIView *mSub in middle.subviews) {
            if (mSub == field) continue;
            if (mSub.subviews.count == 0 && CGRectGetWidth(mSub.bounds) >= containerW * 0.70
                && CGRectGetHeight(mSub.bounds) > 0.0 && CGRectGetHeight(mSub.bounds) <= 3.0) {
                if (!objc_getAssociatedObject(mSub, &kFloatHairlineSavedAlphaKey)) {
                    objc_setAssociatedObject(mSub, &kFloatHairlineSavedAlphaKey, @(mSub.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    [tracked addObject:mSub];
                }
                if (mSub.alpha > 0.001) mSub.alpha = 0.0;
            } else if (![mSub isKindOfClass:UIControl.class] && ![mSub isKindOfClass:UILabel.class]
                       && ![mSub isKindOfClass:UIImageView.class]
                       && CGRectGetWidth(mSub.bounds) >= containerW * 0.70
                       && mSub.backgroundColor && ![mSub.backgroundColor isEqual:UIColor.clearColor]) {
                if (!objc_getAssociatedObject(mSub, &kEditCardSavedBgKey)) {
                    objc_setAssociatedObject(mSub, &kEditCardSavedBgKey, mSub.backgroundColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    [tracked addObject:mSub];
                }
                mSub.backgroundColor = UIColor.clearColor;
            }
        }
    }

    // 2. 去除内部输入框嵌套胶囊框线与底色，输入文字和工具栏共用主卡，快捷表情独立。
    if (field) {
        DKFloatSavedFieldState *fieldState = objc_getAssociatedObject(field, &kFloatFieldSavedStateKey);
        if (!fieldState) {
            fieldState = [DKFloatSavedFieldState new];
            fieldState.cornerRadius = field.layer.cornerRadius;
            fieldState.cornerCurve = field.layer.cornerCurve ?: kCACornerCurveCircular;
            fieldState.borderWidth = field.layer.borderWidth;
            fieldState.borderColor = field.layer.borderColor ? [UIColor colorWithCGColor:field.layer.borderColor] : nil;
            fieldState.backgroundColor = field.backgroundColor;
            objc_setAssociatedObject(field, &kFloatFieldSavedStateKey, fieldState, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [tracked addObject:field];
        }
        field.layer.borderWidth = 0.0;
        field.layer.borderColor = nil;
        if (field.backgroundColor && ![field.backgroundColor isEqual:UIColor.clearColor]) {
            field.backgroundColor = UIColor.clearColor;
        }
    }

    // 3. 修复图二：悬浮卡片宽 416pt (x=12..428)，抖音原生发送胶囊右边缘位于 x=428 与卡片右边框 0pt 贴边；
    //    将发送按钮左收 14pt 留出均衡内边距，同时微调左侧工具栏与顶部输入文字留白。
    UIView *layoutScope = middle ?: container;
    CGFloat cardMinXInScope = [container convertPoint:CGPointMake(CGRectGetMinX(cardFrame), 0.0) toView:layoutScope].x;
    CGFloat cardMaxXInScope = [container convertPoint:CGPointMake(CGRectGetMaxX(cardFrame), 0.0) toView:layoutScope].x;
    NSMutableArray<UIButton *> *sendBtns = [NSMutableArray arrayWithCapacity:2];
    DKCollectCommentSendButtons(layoutScope, 0, sendBtns);
    UIButton *primarySendBtn = sendBtns.firstObject;
    CGFloat sendShiftedMinX = cardMaxXInScope;
    if (primarySendBtn) {
        UIView *sendMover = primarySendBtn;
        for (UIView *anc = primarySendBtn.superview; anc && anc != layoutScope && anc != container; anc = anc.superview) {
            if (CGRectGetWidth(anc.bounds) <= 130.0 && CGRectGetHeight(anc.bounds) <= 56.0) {
                sendMover = anc;
            } else {
                break;
            }
        }
        CGRect rawBtnInScope = DKUntransformedRectInView(primarySendBtn, layoutScope);
        if (sendMover != primarySendBtn && !CGAffineTransformIsIdentity(sendMover.transform)) {
            NSValue *origMoverT = objc_getAssociatedObject(sendMover, &kEditCardSavedTransformKey);
            CGAffineTransform curT = sendMover.transform;
            CGFloat appliedDx = curT.tx - (origMoverT ? origMoverT.CGAffineTransformValue.tx : 0.0);
            rawBtnInScope.origin.x -= appliedDx;
        }
        if (!CGRectIsNull(rawBtnInScope) && !CGRectIsEmpty(rawBtnInScope)) {
            CGFloat targetMaxX = cardMaxXInScope - 14.0;
            CGFloat dx = MIN(0.0, targetMaxX - CGRectGetMaxX(rawBtnInScope));
            if (!objc_getAssociatedObject(sendMover, &kEditCardSavedTransformKey)) {
                objc_setAssociatedObject(sendMover, &kEditCardSavedTransformKey,
                                         [NSValue valueWithCGAffineTransform:sendMover.transform],
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [tracked addObject:sendMover];
            }
            CGAffineTransform baseT = [objc_getAssociatedObject(sendMover, &kEditCardSavedTransformKey) CGAffineTransformValue];
            CGAffineTransform targetT = CGAffineTransformTranslate(baseT, dx, 0.0);
            if (!CGAffineTransformEqualToTransform(sendMover.transform, targetT)) {
                sendMover.transform = targetT;
            }
            sendShiftedMinX = CGRectGetMinX(rawBtnInScope) + dx;
        }
    }

    // 同步微调卡片内输入框与占位语左上内边距（距卡片左缘 16pt）
    UIView *textWrap = nil;
    UILabel *placeholder = nil;
    DKFindCommentTextAndPlaceholderInTree(layoutScope, 0, &textWrap, &placeholder);
    UIView *anchorText = textWrap ?: placeholder;
    if (anchorText) {
        CGRect rawText = DKUntransformedRectInView(anchorText, layoutScope);
        if (!CGRectIsNull(rawText) && !CGRectIsEmpty(rawText)) {
            CGFloat textDx = MAX(0.0, MIN(10.0, (cardMinXInScope + 16.0) - CGRectGetMinX(rawText)));
            NSArray<UIView *> *pair = (textWrap && placeholder) ? @[ textWrap, placeholder ]
                                    : (textWrap ? @[ textWrap ] : @[ placeholder ]);
            for (UIView *tv in pair) {
                if ([tv isDescendantOfView:anchorText] && tv != anchorText) continue;
                if (!objc_getAssociatedObject(tv, &kEditCardSavedTransformKey)) {
                    objc_setAssociatedObject(tv, &kEditCardSavedTransformKey,
                                             [NSValue valueWithCGAffineTransform:tv.transform],
                                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    [tracked addObject:tv];
                }
                CGAffineTransform baseT = [objc_getAssociatedObject(tv, &kEditCardSavedTransformKey) CGAffineTransformValue];
                CGAffineTransform targetT = CGAffineTransformTranslate(baseT, textDx, 0.0);
                if (!CGAffineTransformEqualToTransform(tv.transform, targetT)) {
                    tv.transform = targetT;
                }
            }
        }
    }
    (void)sendShiftedMinX;

    DKSyncFloatingEditEmoticonBarsForContainer(container, YES, rawBottom);
}

#pragma mark - 评论控制器状态

static void DKApplyCommentControllerState(AWECommentContainerViewController *controller) {
    if (!controller || !controller.isViewLoaded) return;
    if (!gActiveCommentControllers) gActiveCommentControllers = [NSHashTable weakObjectsHashTable];
    [gActiveCommentControllers addObject:controller];
    if (!DKGlassOSAvailable()) DKCommentSyncPanelContinuousTopCorners(controller);

    BOOL standard = DKCommentControllerIsStandard(controller);
    DKDisplayMode mode = DKCommentBarMode();
    BOOL suppress = mode == DKDisplayModeRemove && DKCommentControllerShouldSuppress(controller);
    BOOL trackEditing = standard && (mode != DKDisplayModeShow
        || DKPrefBool(DKKeyCommentFloatingInputBar)
        || DKPrefBool(DKKeyCommentFloatingEditCard));
    if (!trackEditing) {
        objc_setAssociatedObject(controller, &kCommentEditingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    UIView *inputView = DKCommentInputContainer(controller);
    if (suppress) {
        DKSuppressView(inputView, NO);
    } else {
        DKRestoreView(inputView);
    }
    BOOL floating = DKCommentControllerShouldFloat(controller);
    BOOL editCard = !floating && DKCommentFloatingEditCardActiveForContainer(inputView);
    BOOL fade = mode == DKDisplayModeHide && DKCommentControllerShouldFade(controller);
    DKAdjustFade(inputView, fade ? 0.0 : 1.0, CGSizeZero);
    BOOL nonFloatEditing = !floating && !editCard && DKCommentInputContainerIsExpandedEditing(inputView);
    if (editCard) {
        DKApplyFloatingInputContainerAppearance(inputView, NO);
        DKApplyNonFloatingEditingFieldSpacing(inputView, NO);
    } else {
        DKApplyFloatingEditCardAppearance(inputView, NO);
    }
    DKCommentGlassSyncController(controller);
    if (editCard) {
        DKApplyFloatingEditCardAppearance(inputView, YES);
    } else {
        DKApplyFloatingInputContainerAppearance(inputView, floating);
        DKApplyNonFloatingEditingFieldSpacing(inputView, nonFloatEditing);
    }
    DKSyncInsRedSendButtonsInContainer(inputView);
    DKCommentGlassRefreshInputCoverage(inputView);

    BOOL forgetListState = (!standard || (mode == DKDisplayModeShow && !DKPrefBool(DKKeyCommentFloatingInputBar)));
    DKRefreshCommentListsInView(controller.view, forgetListState);
    DKApplyCommentEdgeEffectState(controller, suppress || fade || floating);
    DKRefreshDetailInputBackgrounds();
}

static void DKRestoreCommentControllerState(AWECommentContainerViewController *controller) {
    if (!controller || !controller.isViewLoaded) return;

    UIView *inputView = DKCommentInputContainer(controller);
    DKRestoreFloatingEditCardAppearance(inputView);
    DKRestoreFloatingInputContainerAppearance(inputView);
    DKRestoreNonFloatingEditingFieldSpacing(inputView);
    DKRestoreView(inputView);
    DKAdjustFade(inputView, 1.0, CGSizeZero);
    DKCommentGlassSyncController(controller);
    DKCommentGlassRefreshInputCoverage(inputView);
    DKRefreshCommentListsInView(controller.view, YES);
    DKApplyCommentEdgeEffectState(controller, NO);
}

static AWECommentContainerViewController *DKCommentControllerForTextView(UIView *textView) {
    AWECommentContainerViewController *controller = DKCommentControllerForView(textView);
    UIView *inputView = DKCommentInputContainer(controller);
    if (!controller || !inputView || !DKViewIsDescendantOfView(textView, inputView)) return nil;
    return controller;
}

static void DKSetCommentEditing(AWECommentContainerViewController *controller, BOOL editing) {
    if (!controller || !DKCommentControllerIsStandard(controller)) return;
    objc_setAssociatedObject(controller, &kCommentEditingKey, @(editing), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKApplyCommentControllerState(controller);
}

static char kCommentBackdropPanKey;

@interface DKCommentBackdropPan : UIPanGestureRecognizer <UIGestureRecognizerDelegate>
@property (nonatomic, weak) AWECommentContainerViewController *commentController;
@property (nonatomic) BOOL sideGap;
- (instancetype)initWithCommentController:(AWECommentContainerViewController *)controller;
@end

@implementation DKCommentBackdropPan

- (instancetype)initWithCommentController:(AWECommentContainerViewController *)controller {
    if ((self = [super initWithTarget:nil action:NULL])) {
        self.commentController = controller;
        self.maximumNumberOfTouches = 1;
        self.cancelsTouchesInView = NO;
        self.delegate = self;
        [self addTarget:self action:@selector(dismissComment)];
    }
    return self;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    AWECommentContainerViewController *controller = self.commentController;
    UIView *root = controller.viewIfLoaded;
    if (root.window != self.view || root.hidden || root.alpha < .01 || controller.presentedViewController) return NO;
    UIView *panel = DKChildControllerNamed(controller,
        @"AWECommentPanelContainerSwiftImpl.CommentContainerInnerViewController").viewIfLoaded;
    if (!panel.window || panel.hidden || panel.alpha < .01) return NO;
    // 只看按下那一刻的真实边界。缝隙可能命中底下的视频，滑动后手指也会进入评论列表。
    CGPoint start = [touch locationInView:panel];
    self.sideGap = DKPrefBool(DKKeyCommentFloatingSheet) && panel.bounds.size.width < root.bounds.size.width &&
        CGRectContainsPoint(root.bounds, [touch locationInView:root]) &&
        DKCommentSideGap(start.x - CGRectGetMinX(panel.bounds), start.y - CGRectGetMinY(panel.bounds),
                         panel.bounds.size.width, panel.bounds.size.height, panel.layer.cornerRadius);
    BOOL above = start.y < CGRectGetMinY(panel.bounds) && DKViewIsDescendantOfView(touch.view, root);
    if (!self.sideGap && !above) return NO;
    UIView *input = DKCommentInputContainer(controller);
    return !DKViewIsDescendantOfView(touch.view, input) && !DKCommentInputContainerIsExpandedEditing(input);
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    CGPoint delta = [self translationInView:self.view];
    return (self.sideGap ? fabs(delta.x) : delta.x) > fabs(delta.y) * 1.5;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
        shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

- (void)dismissComment {
    if (self.state != UIGestureRecognizerStateEnded) return;
    AWECommentContainerViewController *controller = self.commentController;
    CGPoint delta = [self translationInView:self.view];
    if (DKCommentDismissPan(delta.x, delta.y, self.sideGap) &&
        controller.viewIfLoaded.window == self.view && !controller.isBeingDismissed) {
        DKDebugCountCommentBackdropDismiss();
        [controller dismissWithAnimated:YES];
    }
}
@end

%hook AWECommentContainerViewController

- (void)viewWillAppear:(BOOL)animated {
    objc_setAssociatedObject(self, &kCommentDismissedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &kCommentVisibleKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
    DKSmartCleanCommentDidChange(self, YES);
    DKCommentPadBackdropSync(self);
    DKApplyCommentControllerState(self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    UIWindow *window = self.viewIfLoaded.window;
    if (window && [self respondsToSelector:@selector(dismissWithAnimated:)]) {
        DKCommentBackdropPan *pan = objc_getAssociatedObject(self, &kCommentBackdropPanKey);
        if (!pan) {
            pan = [[DKCommentBackdropPan alloc] initWithCommentController:self];
            objc_setAssociatedObject(self, &kCommentBackdropPanKey, pan, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (pan.view != window) [window addGestureRecognizer:pan];
    }
    DKSmartCleanCommentDidChange(self, YES);
    DKCommentPadBackdropSync(self);
}

- (void)viewDidLayoutSubviews {
    DKDebugCountCommentLayout();
    %orig;
    DKCommentPadBackdropSync(self);
    DKApplyCommentControllerState(self);
}

// 缩放到全屏是把**同一个**控制器从视频页搬进 AWECommentFullScreenContainerViewController
// （beta15 导出实证：半屏挂在 AFDContainerViewController 下，全屏挂在全屏容器下），搬家会走一遍
// 消失回调。此处若照常收摊，底栏就会在整个转场里显形，直到落到新父控制器上才压回去。
// 判据取「view 还在不在窗口里」：搬家时它立刻回到层级，真关闭时才为 nil。
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    DKCommentBackdropPan *pan = objc_getAssociatedObject(self, &kCommentBackdropPanKey);
    [pan.view removeGestureRecognizer:pan];
    UIWindow *window = self.viewIfLoaded.window;
    if (window) {
        if (!DKSmartCleanCommentIsActiveInWindow(window)) DKSmartCleanCommentDidChange(self, NO);
        return;
    }
    DKSmartCleanCommentDidChange(self, NO);

    objc_setAssociatedObject(self, &kCommentDismissedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &kCommentVisibleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &kCommentEditingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKRestoreCommentControllerState(self);
    DKRefreshDetailInputBackgrounds();
}

%end


%group DKCommentContainerScrollHook
%hook AWECommentContainerViewController
- (void)containerScrollViewDidScroll:(id)scrollView {
    %orig;
    if (DKPrefBool(DKKeyCommentFloatingSheet)) {
        DKCommentSyncPanelContinuousTopCorners((UIViewController *)self);
    }
}
%end
%end

%hook AWEListKitMagicCollectionView

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (DKPrefBool(DKKeyCommentFloatingSheet) && !DKCommentSheetAcceptsPoint(self, point)) return NO;
    return %orig;
}

// 抖音按「底部要留出输入栏」把列表高度算矮了一个底栏，contentInset 改不到 frame。
// 在尺寸落地的汇聚点补回：改传入值不会和父视图互相追赶，也不触发布局环。
- (void)setFrame:(CGRect)frame {
    DKStretchCommentListFrame(self, &frame);
    %orig(frame);
}

- (void)setContentInset:(UIEdgeInsets)contentInset {
    if ([objc_getAssociatedObject(self, &kListApplyingContentInsetKey) boolValue]) {
        %orig(contentInset);
        return;
    }

    AWECommentContainerViewController *controller = DKCommentControllerForView(self);
    if (controller) {
        objc_setAssociatedObject(self, &kListNativeContentInsetKey,
                                 [NSValue valueWithUIEdgeInsets:contentInset],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (DKCommentControllerShouldFill(controller)) {
            contentInset.bottom = 0.0;
        } else if (DKCommentControllerShouldFloat(controller)) {
            contentInset.bottom = DKCommentFloatingBottomInset(controller, contentInset.bottom);
        }
    }
    %orig(contentInset);
}

- (void)setScrollIndicatorInsets:(UIEdgeInsets)scrollIndicatorInsets {
    if ([objc_getAssociatedObject(self, &kListApplyingIndicatorInsetKey) boolValue]) {
        %orig(scrollIndicatorInsets);
        return;
    }

    AWECommentContainerViewController *controller = DKCommentControllerForView(self);
    if (controller) {
        objc_setAssociatedObject(self, &kListNativeIndicatorInsetKey,
                                 [NSValue valueWithUIEdgeInsets:scrollIndicatorInsets],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (DKCommentControllerShouldFill(controller)) {
            scrollIndicatorInsets.bottom = 0.0;
        } else if (DKCommentControllerShouldFloat(controller)) {
            scrollIndicatorInsets.bottom = DKCommentFloatingBottomInset(controller, scrollIndicatorInsets.bottom);
        }
    }
    %orig(scrollIndicatorInsets);
}

- (void)layoutSubviews {
    %orig;
    AWECommentContainerViewController *controller = DKCommentControllerForView(self);
    BOOL forgetState = controller && (!DKCommentControllerIsStandard(controller)
        || (DKCommentBarMode() == DKDisplayModeShow && !DKPrefBool(DKKeyCommentFloatingInputBar)));
    DKApplyCommentListState(self, forgetState);
}

%end

// 表情面板出现/移除时立刻重评输入与列表状态，不必等下一次布局。
// 这里只提供触发点。面板在 IM 聊天里也用，但那边取不到评论控制器，DKApplyCommentControllerState
// 收到 nil 直接返回，不会误伤。
%hook AWEIMEmoticonPanelContainerView

- (void)didMoveToWindow {
    %orig;
    DKApplyCommentControllerState(DKCommentControllerForView(self));
}

%end

%group DKCommentFloatingInputContainerHooks
%hook DKCommentFloatingInputHost

- (void)didMoveToWindow {
    %orig;
    if (!((UIView *)self).window && self == gDetailEditContainer) DKRestoreFloatingEditCardAppearance(self);
}

- (void)layoutSubviews {
    %orig;
    UIView *container = (UIView *)self;
    if (DKCommentSheetSizingInput(container)) return;
    if (DKPrefBool(DKKeyCommentFloatingSheet)) {
        AWECommentContainerViewController *owner = DKCommentControllerForView(container);
        if (owner && DKCommentInputContainer(owner) == container) DKCommentSyncPanelContinuousTopCorners(owner);
    }
    BOOL isNoteDetail = DKCommentIsNoteDetailContainer(container);
    if (isNoteDetail) {
        if (gNoteDetailInputContainers) [gNoteDetailInputContainers addObject:container];
    } else {
        DKCommentGlassSyncInk(container);
    }
    BOOL floatPref = DKCommentFloatingBarPrefEnabled();
    BOOL cardPref = DKCommentFloatingEditCardPrefEnabled() || DKDetailEditCardEnabled(container);
    BOOL nonFloatEditing = !cardPref && DKCommentInputContainerIsExpandedEditing(container);
    if (floatPref || cardPref || nonFloatEditing
        || objc_getAssociatedObject(container, &kFloatTrackedViewsKey)
        || objc_getAssociatedObject(container, &kFloatShadowCarrierKey)
        || objc_getAssociatedObject(container, &kEditCardViewKey)
        || objc_getAssociatedObject(container, &kEditCardTrackedViewsKey)
        || objc_getAssociatedObject(container, &kNonFloatFieldTrackedViewsKey)) {
        BOOL activeFloat = DKCommentFloatingInputBarActiveForContainer(container);
        BOOL activeCard = !activeFloat && DKCommentFloatingEditCardActiveForContainer(container);
        NSNumber *prevFloatNum = objc_getAssociatedObject(container, &kFloatLastActiveStateKey);
        NSNumber *prevCardNum = objc_getAssociatedObject(container, &kEditCardLastActiveStateKey);
        BOOL stateChanged = (!prevFloatNum || prevFloatNum.boolValue != activeFloat
                             || !prevCardNum || prevCardNum.boolValue != activeCard);
        if (stateChanged) {
            objc_setAssociatedObject(container, &kFloatLastActiveStateKey, @(activeFloat), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(container, &kEditCardLastActiveStateKey, @(activeCard), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        AWECommentContainerViewController *owner = DKCommentControllerForView(container);
        if (stateChanged && owner && DKCommentInputContainer(owner) == container) {
            // 输入容器在键盘弹起与收起（含上下滑动收键盘）切换瞬间立即全量同步面板玻璃、列表铺满与边缘雾化压制，杜绝残留遮罩。
            DKApplyCommentControllerState(owner);
            return;
        }
        if (activeCard) {
            DKApplyFloatingInputContainerAppearance(container, NO);
            DKApplyNonFloatingEditingFieldSpacing(container, NO);
            if (owner) DKCommentGlassSyncController(owner);
            DKApplyFloatingEditCardAppearance(container, YES);
            DKCommentGlassRefreshInputCoverage(container);
        } else {
            DKApplyFloatingEditCardAppearance(container, NO);
            if (activeFloat && owner) {
                DKCommentGlassSyncController(owner);
            }
            DKApplyFloatingInputContainerAppearance(container, activeFloat);
            DKApplyNonFloatingEditingFieldSpacing(container, !activeFloat && DKCommentInputContainerIsExpandedEditing(container));
        }
    }
    if (isNoteDetail) {
        DKNoteSyncEditor(container, DKNotePageStyle(container) == UIUserInterfaceStyleDark);
    }
    if (DKCommentInsRedSendButtonPrefEnabled() || gStyledSendButtons.count > 0) {
        DKSyncInsRedSendButtonsInContainer(container);
    }
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *container = (UIView *)self;
    if (DKPrefBool(DKKeyCommentFloatingSheet) && !DKCommentSheetAcceptsPoint(container, point)) return NO;
    if (DKCommentFloatingEditCardActiveForContainer(container)) {
        CGRect cardRect = DKCommentFloatingEditCardFrameInContainer(container);
        if (!CGRectIsNull(cardRect) && CGRectContainsPoint(CGRectInset(cardRect, -4.0, -4.0), point)) {
            return YES;
        }
    }
    return %orig;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *container = (UIView *)self;
    if (DKCommentIsNoteDetailContainer(container) && (container.hidden || container.alpha <= 0.01)) {
        return nil;
    }
    UIView *hit = %orig;
    BOOL floating = DKCommentFloatingInputBarActiveForContainer(container);
    BOOL activeCard = !floating && DKCommentFloatingEditCardActiveForContainer(container);
    if ((!floating && !activeCard)
        || container.hidden || container.alpha <= 0.01 || !container.userInteractionEnabled) return hit;
    // 工具按钮、编辑器及任何挂有原生手势的命中节点一律交还宿主，避免劫持常驻胶囊的展开手势或误触发 UITextView 编辑菜单。
    for (UIView *node = hit; node && node != container; node = node.superview) {
        if ([node isKindOfClass:UIControl.class]
            || [node isKindOfClass:UITextView.class]
            || node.gestureRecognizers.count > 0) {
            return hit;
        }
    }
    UIView *field = DKFindFloatingInputField(container);
    if (!field) return hit;
    CGRect capsule = CGRectInset([field convertRect:field.bounds toView:container], -8.0, -4.0);
    if (!CGRectContainsPoint(capsule, point)) return floating ? nil : hit;

    // 常驻收起态下命中胶囊内部（或原生命中有效子视图）直接返回 hit，保留宿主原生点击展开与二次打开链路；
    // 仅当原生未命中（命中边缘扩展区或空白底板）时先交还给 field，绝不强行重定向到已持有 First Responder 的 UITextView。
    if (floating) {
        if (hit && hit != container && [hit isDescendantOfView:field]) return hit;
        CGPoint inField = [field convertPoint:point fromView:container];
        if (CGRectContainsPoint(field.bounds, inField)) {
            UIView *fieldHit = [field hitTest:inField withEvent:event];
            if (fieldHit) return fieldHit;
        }
        return hit ?: field;
    }

    // 展开编辑卡片态：点在胶囊空白区域时，仅在编辑器未处于编辑菜单态且未直接命中时转发给原生输入框定位光标。
    UIView *text = nil;
    DKFindCommentTextAndPlaceholderInTree(DKCommentFindMiddleContainerSubview(container), 0, &text, nullptr);
    if (!text || text.hidden || !text.userInteractionEnabled || CGRectIsEmpty(text.bounds) || [hit isDescendantOfView:text]) return hit;
    if (text.isFirstResponder) return hit;
    CGPoint local = [text convertPoint:point fromView:container];
    if (!CGRectContainsPoint(text.bounds, local)) {
        local = CGPointMake(CGRectGetMidX(text.bounds), CGRectGetMidY(text.bounds));
    }
    return [text hitTest:local withEvent:event] ?: hit;
}

%end
%end

%hook AWECommentInputBackgroundView

- (void)didMoveToWindow {
    %orig;
    if (self.window) [gDetailInputBackgroundViews addObject:self];
    DKApplyDetailInputBackgroundState(self);
}

- (void)layoutSubviews {
    %orig;
    DKApplyDetailInputBackgroundState(self);
}

%end

#pragma mark - 设置与编辑状态

static void DKCommentNoteFloatingEditEmoticonBar(UIView *bar) {
    if (!bar) return;
    if (!gEditCardEmoticonBars) gEditCardEmoticonBars = [NSHashTable weakObjectsHashTable];
    if (!bar.window) {
        DKRestoreFloatingEditEmoticonBar(bar);
        [gEditCardEmoticonBars removeObject:bar];
        return;
    }
    [gEditCardEmoticonBars addObject:bar];
    UIColor *background = DKNoteEmojiBackground(bar, bar.backgroundColor);
    if (background != bar.backgroundColor) bar.backgroundColor = background;
    UIView *detail = DKCommentActiveDetailEditContainer();
    if (detail && DKCommentWindowsShareScene(detail.window, bar.window)) {
        DKApplyFloatingEditCardAppearance(detail, YES);
        return;
    }
    if (!DKCommentFloatingEditCardPrefEnabled() && ![objc_getAssociatedObject(bar, &kEditCardEmoticonManagedKey) boolValue]) {
        return;
    }
    for (AWECommentContainerViewController *c in gActiveCommentControllers.allObjects) {
        if (!c.isViewLoaded || !c.view.window) continue;
        UIView *container = DKCommentInputContainer(c);
        if (container && DKCommentWindowsShareScene(container.window, bar.window)
            && DKCommentFloatingEditCardActiveForContainer(container)) {
            DKApplyFloatingEditCardAppearance(container, YES);
            return;
        }
    }
    DKRestoreFloatingEditEmoticonBar(bar);
}

%group DKCommentEditCardMiniEmoticonHook
%hook AWECommentMiniEmoticonPanelView
- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        DKCommentNoteFloatingEditEmoticonBar(self);
        DKCommentEmojiScrubAttach(self);
    } else {
        UIColor *background = DKNoteEmojiBackground(self, self.backgroundColor);
        if (background != self.backgroundColor) self.backgroundColor = background;
        DKCommentNoteFloatingEditEmoticonBar(self);
        DKCommentEmojiScrubDetach(self);
    }
}
- (void)layoutSubviews {
    %orig;
    DKCommentNoteFloatingEditEmoticonBar(self);
    DKCommentGlassTrackAccessory(self);
    DKCommentEmojiScrubAttach(self);
}
- (void)setBackgroundColor:(UIColor *)color {
    if ([objc_getAssociatedObject(self, &kEditCardEmoticonManagedKey) boolValue]
        && color && ![color isEqual:UIColor.clearColor]) {
        objc_setAssociatedObject(self, &kEditCardSavedBgKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        %orig(UIColor.clearColor);
        return;
    }
    %orig(DKNoteEmojiBackground(self, color));
}
%end
%end

%group DKCommentSendButtonStyleHook
%hook DUXButton
- (void)layoutSubviews {
    %orig;
    UIButton *button = (UIButton *)self;
    if ([button.accessibilityIdentifier isEqualToString:@"CommentInputViewSendButton"]
        || objc_getAssociatedObject(button, &kInsRedSendBtnSavedStateKey)) {
        DKStyleSingleInsRedSendButton(button, DKCommentInsRedSendButtonPrefEnabled());
    }
}
%end
%end

%group DKCommentEditCardGuidanceHook
%hook AWECommentPublishGuidanceView
- (void)didMoveToWindow {
    %orig;
    DKCommentNoteFloatingEditEmoticonBar(self);
}
- (void)layoutSubviews {
    %orig;
    DKCommentNoteFloatingEditEmoticonBar(self);
}
- (void)setBackgroundColor:(UIColor *)color {
    if ([objc_getAssociatedObject(self, &kEditCardEmoticonManagedKey) boolValue]
        && color && ![color isEqual:UIColor.clearColor]) {
        objc_setAssociatedObject(self, &kEditCardSavedBgKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        %orig(UIColor.clearColor);
        return;
    }
    %orig;
}
%end
%end

%ctor {
    if (class_getInstanceMethod(NSClassFromString(@"AWECommentContainerViewController"), @selector(containerScrollViewDidScroll:))) {
        %init(DKCommentContainerScrollHook);
    }
    gDetailInputBackgroundViews = [NSHashTable weakObjectsHashTable];
    gEditCardEmoticonBars = [NSHashTable weakObjectsHashTable];
    gNoteDetailInputContainers = [NSHashTable weakObjectsHashTable];
    gDetailBarFillAvailable =
        class_getInstanceMethod(NSClassFromString(@"AWEAwemeDetailTableViewController"), @selector(bottomBarCoordinator))
        && class_getInstanceMethod(NSClassFromString(@"AWEAwemeDetailBottomBarCoordinator"),
                                   @selector(awe_basicFrameFillBackgroundView));

    %init;
    Class inputHostCls = DKCommentInputContainerClass();
    if (inputHostCls) {
        %init(DKCommentFloatingInputContainerHooks, DKCommentFloatingInputHost = inputHostCls);
    }
    if (NSClassFromString(@"AWECommentMiniEmoticonPanelView")) {
        %init(DKCommentEditCardMiniEmoticonHook);
    }
    if (NSClassFromString(@"AWECommentPublishGuidanceView")) {
        %init(DKCommentEditCardGuidanceHook);
    }
    if (NSClassFromString(@"DUXButton")) {
        %init(DKCommentSendButtonStyleHook);
    }

    void (^refreshAllCommentBars)(void) = ^{
        void (^apply)(void) = ^{
            for (AWECommentContainerViewController *c in gActiveCommentControllers.allObjects) {
                if (c.isViewLoaded && c.view.window) DKApplyCommentControllerState(c);
            }
            for (UIView *c in gNoteDetailInputContainers.allObjects) {
                if (c.window) [c setNeedsLayout];
            }
            if (gDetailEditContainer && gDetailEditContainer.window) {
                [gDetailEditContainer setNeedsLayout];
            }
        };
        if (NSThread.isMainThread) apply();
        else dispatch_async(dispatch_get_main_queue(), apply);
    };

    DKSettingsRegister(DKKeyCommentReplyBottomBarMode, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyCommentReplyBottomBarMode, @"评论区回复底栏", @[ @"显示", @"隐藏", @"移除" ]);
        DKSettingsWithInfo(item, @"隐藏和移除均让评论列表铺满底部。隐藏时原输入栏位置仍可点击回复；移除时点击该区域由评论列表处理。回复编辑期间恢复原生输入界面。");
        return DKSettingsOnChange(item, refreshAllCommentBars);
    });

    DKSettingsRegister(DKKeyCommentFloatingInputBar, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyCommentFloatingInputBar, @"悬浮发评论框",
                                                  @"常驻发评论框以独立悬浮胶囊显示，四周可滑动评论列表。");
        return DKSettingsOnChange(item, refreshAllCommentBars);
    });

    DKSettingsRegister(DKKeyCommentFloatingEditCard, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyCommentFloatingEditCard, @"悬浮评论输入框",
                                                  @"键盘弹起输入或回复评论时，输入框和工具栏组成悬浮卡片，快捷表情栏独立显示。");
        return DKSettingsOnChange(item, refreshAllCommentBars);
    });

    DKSettingsRegister(DKKeyCommentInsRedSendButton, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyCommentInsRedSendButton, @"Ins 红色发送键",
                                                  @"将评论输入区的发送/发布按钮改为 Instagram 风格鲜红胶囊白字。");
        return DKSettingsOnChange(item, ^{
            DKSyncInsRedSendButtonsInContainer(nil);
            refreshAllCommentBars();
        });
    });

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    gTextViewBeginEditingObserver = [center addObserverForName:UITextViewTextDidBeginEditingNotification
                                                       object:nil
                                                        queue:[NSOperationQueue mainQueue]
                                                   usingBlock:^(NSNotification *notification) {
        if (![notification.object isKindOfClass:[UIView class]]) return;
        UIView *textView = (UIView *)notification.object;
        AWECommentContainerViewController *controller = DKCommentControllerForTextView(textView);
        if (!controller) {
            AWECommentContainerViewController *fallback = DKCommentControllerForView(textView);
            if (fallback && DKCommentControllerIsStandard(fallback)) controller = fallback;
        }
        if (!controller) {
            Class inputCls = DKCommentInputContainerClass();
            for (UIView *p = textView.superview; p && inputCls; p = p.superview) {
                if ([p isKindOfClass:inputCls]) {
                    if (DKDetailEditCardEnabled(p)) {
                        gCommentKeyboardIsHiding = NO;
                        [p setNeedsLayout];
                    }
                    break;
                }
            }
            return;
        }

        gEditingTextView = textView;
        gEditingController = controller;
        gCommentKeyboardIsHiding = NO;
        DKSetCommentEditing(controller, YES);
    }];
    gKeyboardWillShowObserver = [center addObserverForName:UIKeyboardWillShowNotification
                                                    object:nil
                                                     queue:[NSOperationQueue mainQueue]
                                                usingBlock:^(__unused NSNotification *notification) {
        gCommentKeyboardIsHiding = NO;
    }];
    gKeyboardWillHideObserver = [center addObserverForName:UIKeyboardWillHideNotification
                                                    object:nil
                                                     queue:[NSOperationQueue mainQueue]
                                                usingBlock:^(NSNotification *notification) {
        // 切换至表情面板时系统键盘会收起但输入仍处于活跃编辑态，不可清空编辑态标记或触发收拢。
        BOOL switchingToEmoticon = NO;
        for (AWECommentContainerViewController *c in gActiveCommentControllers.allObjects) {
            if (!c.isViewLoaded || !c.view.window) continue;
            UIView *ic = DKCommentInputContainer(c);
            if (ic && DKContainsVisibleEmoticonPanel(ic, 0)) {
                switchingToEmoticon = YES;
                break;
            }
        }
        if (switchingToEmoticon) return;

        // 键盘开始收起的 t = 0 时刻同步切换出编辑态并置于系统键盘动画事务内，
        // 使悬浮编辑卡片收敛、常驻胶囊显形与评论列表底部延展全程与键盘下滑零延迟同步，彻底消除键盘收完后 0.3s 的延迟弹跳。
        gCommentKeyboardIsHiding = YES;
        gCommentKeyboardHideTimestamp = CACurrentMediaTime();
        gEditingTextView = nil;
        gEditingController = nil;

        NSTimeInterval dur = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
        NSUInteger curve = [notification.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue];
        if (dur <= 0.01 || dur > 0.60) dur = 0.25;

        void (^syncExitState)(void) = ^{
            for (AWECommentContainerViewController *c in gActiveCommentControllers.allObjects) {
                if (!c.isViewLoaded || !c.view.window) continue;
                UIView *ic = DKCommentInputContainer(c);
                if (ic && DKContainsVisibleEmoticonPanel(ic, 0)) continue;
                objc_setAssociatedObject(c, &kCommentEditingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKApplyCommentControllerState(c);
            }
            if (gDetailEditContainer && gDetailEditContainer.window) {
                UIView *detail = gDetailEditContainer;
                DKApplyFloatingEditCardAppearance(detail, NO);
                if (DKCommentIsNoteDetailContainer(detail)) {
                    DKNoteSyncEditor(detail, DKNotePageStyle(detail) == UIUserInterfaceStyleDark);
                }
            }
        };

        if ([UIView inheritedAnimationDuration] > 0.01) {
            syncExitState();
        } else {
            UIViewAnimationOptions opts = ((UIViewAnimationOptions)(curve & 0x7) << 16)
                                        | UIViewAnimationOptionBeginFromCurrentState
                                        | UIViewAnimationOptionAllowUserInteraction;
            [UIView animateWithDuration:dur delay:0.0 options:opts animations:syncExitState completion:nil];
        }
    }];
    gKeyboardDidHideObserver = [center addObserverForName:UIKeyboardDidHideNotification
                                                   object:nil
                                                    queue:[NSOperationQueue mainQueue]
                                               usingBlock:^(__unused NSNotification *notification) {
        BOOL wasHiding = gCommentKeyboardIsHiding;
        gCommentKeyboardIsHiding = NO;
        for (AWECommentContainerViewController *controller in gActiveCommentControllers.allObjects) {
            if (!controller.viewIfLoaded.window) continue;
            UIView *ic = DKCommentInputContainer(controller);
            // 键盘完全收起且已退回常驻态（无表情面板展开、容器高度 <= 136pt）时，若内部 UITextView 仍残留
            // First Responder，及时释放以避免下次点击被系统误判为已聚焦而仅弹出「粘贴/自动填充」菜单。
            if (ic && !DKContainsVisibleEmoticonPanel(ic, 0) && CGRectGetHeight(ic.bounds) <= 136.0) {
                UIView *text = nil;
                DKFindCommentTextAndPlaceholderInTree(DKCommentFindMiddleContainerSubview(ic), 0, &text, nullptr);
                if (text && text.isFirstResponder) {
                    [text resignFirstResponder];
                }
            }
            if (wasHiding) DKApplyCommentControllerState(controller);
        }
    }];
    gTextViewEndEditingObserver = [center addObserverForName:UITextViewTextDidEndEditingNotification
                                                     object:nil
                                                      queue:[NSOperationQueue mainQueue]
                                                 usingBlock:^(NSNotification *notification) {
        UIView *endedView = [notification.object isKindOfClass:UIView.class] ? (UIView *)notification.object : nil;
        AWECommentContainerViewController *matchedController = nil;
        if (endedView && endedView == gEditingTextView) {
            matchedController = gEditingController;
            gEditingTextView = nil;
            gEditingController = nil;
        } else if (endedView) {
            AWECommentContainerViewController *cand = DKCommentControllerForView(endedView);
            if (cand && (cand == gEditingController || [objc_getAssociatedObject(cand, &kCommentEditingKey) boolValue])) {
                matchedController = cand;
                if (cand == gEditingController) {
                    gEditingTextView = nil;
                    gEditingController = nil;
                }
            }
        }
        if (!matchedController) return;

        __weak AWECommentContainerViewController *weakController = matchedController;
        dispatch_async(dispatch_get_main_queue(), ^{
            AWECommentContainerViewController *strongCtrl = weakController;
            if (!strongCtrl) return;
            if (gEditingTextView && gEditingTextView.isFirstResponder && gEditingController == strongCtrl) return;
            UIView *inputContainer = DKCommentInputContainer(strongCtrl);
            if (inputContainer && (DKCommentTreeContainsFirstResponder(inputContainer, 0)
                                   || DKContainsVisibleEmoticonPanel(inputContainer, 0)
                                   || CGRectGetHeight(inputContainer.bounds) > 136.0)) return;
            DKSetCommentEditing(strongCtrl, NO);
        });
    }];
}
