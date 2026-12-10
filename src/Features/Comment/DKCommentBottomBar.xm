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

@interface DKCommentFloatingInputHost : UIView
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

static BOOL DKCommentFloatingBarPrefEnabled(void) {
    return DKPrefBool(DKKeyCommentFloatingInputBar) && DKCommentBarMode() == DKDisplayModeShow;
}

static BOOL DKCommentControllerShouldFloat(AWECommentContainerViewController *controller) {
    if (!controller || !controller.isViewLoaded) return NO;
    if (!DKCommentFloatingBarPrefEnabled() || !DKCommentControllerIsStandard(controller)) return NO;
    // 不以 viewWillAppear 才置位的 kCommentVisibleKey 卡死首轮布局，防止首帧误挂 DKCommentBarGlassView 矩形底栏遮罩！
    if ([objc_getAssociatedObject(controller, &kCommentDismissedKey) boolValue]) return NO;
    if ([objc_getAssociatedObject(controller, &kCommentEditingKey) boolValue]) return NO;
    UIView *inputContainer = DKCommentInputContainer(controller);
    if (!inputContainer || inputContainer.hidden || inputContainer.alpha < 0.01) return NO;
    CGFloat h = CGRectGetHeight(inputContainer.bounds);
    if (h > 136.0) return NO;
    if (DKContainsVisibleEmoticonPanel(inputContainer, 0)) return NO;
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

static void DKApplyCommentListState(AWEListKitMagicCollectionView *collectionView, BOOL forgetState) {
    if (!collectionView) return;

    AWECommentContainerViewController *controller = DKCommentControllerForView(collectionView);
    BOOL fill = DKCommentControllerShouldFill(controller);
    BOOL floating = !fill && DKCommentControllerShouldFloat(controller);
    BOOL stretch = fill || floating;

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
        // 列表滚动与重排期间 UIKit 可能动态重建/重显 ScrollEdgeEffectView 与 BackdropView，在列表自身 layout 尾部实时压制。
        UIView *refContainer = collectionView.superview ?: controller.view;
        DKApplyCommentEdgeEffectsInView(collectionView, refContainer, YES);
        if (collectionView.superview) {
            for (UIView *sib in collectionView.superview.subviews) {
                if (sib != collectionView) DKApplyCommentEdgeEffectsInView(sib, refContainer, YES);
            }
        }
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
    NSMutableArray<NSNumber *> *depths = [NSMutableArray arrayWithObject:@0];
    while (queue.count > 0) {
        UIView *cur = queue.firstObject;
        NSUInteger d = depths.firstObject.unsignedIntegerValue;
        [queue removeObjectAtIndex:0];
        [depths removeObjectAtIndex:0];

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
        if (d < 4) {
            for (UIView *sub in cur.subviews) {
                [queue addObject:sub];
                [depths addObject:@(d + 1)];
            }
        }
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
            if (!DKPrefBool(DKKeyCommentGlass) && fieldState.backgroundColor) {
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
    NSMutableArray<NSNumber *> *depths = [NSMutableArray arrayWithObject:@0];
    while (queue.count > 0) {
        UIView *cur = queue.firstObject;
        NSUInteger d = depths.firstObject.unsignedIntegerValue;
        [queue removeObjectAtIndex:0];
        [depths removeObjectAtIndex:0];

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
            for (CALayer *sublayer in cur.layer.sublayers) {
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
        if (d < 5) {
            for (UIView *sub in cur.subviews) {
                [queue addObject:sub];
                [depths addObject:@(d + 1)];
            }
        }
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
    field.layer.cornerCurve = (fh >= 24.0 && fh <= 54.0) ? kCACornerCurveCircular : kCACornerCurveContinuous;

    if (DKGlassOSAvailable()) {
        // 原生 UIGlassEffect 自带光学高光折射边缘，不叠加人为白框或黑色阴影遮罩雾气，保持纯粹通透悬浮感
        field.layer.borderWidth = 0.0;
        field.layer.borderColor = nil;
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

#pragma mark - 评论控制器状态

static void DKApplyCommentControllerState(AWECommentContainerViewController *controller) {
    if (!controller || !controller.isViewLoaded) return;
    if (!gActiveCommentControllers) gActiveCommentControllers = [NSHashTable weakObjectsHashTable];
    [gActiveCommentControllers addObject:controller];

    BOOL standard = DKCommentControllerIsStandard(controller);
    DKDisplayMode mode = DKCommentBarMode();
    BOOL suppress = DKCommentControllerShouldSuppress(controller);
    BOOL trackEditing = standard && (mode != DKDisplayModeShow || DKPrefBool(DKKeyCommentFloatingInputBar));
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
    DKAdjustFade(inputView, DKCommentControllerShouldFade(controller) ? 0.0 : 1.0, CGSizeZero);
    DKCommentGlassSyncController(controller);
    DKApplyFloatingInputContainerAppearance(inputView, floating);
    DKCommentGlassRefreshInputCoverage(inputView);

    BOOL forgetListState = (!standard || (mode == DKDisplayModeShow && !DKPrefBool(DKKeyCommentFloatingInputBar)));
    DKRefreshCommentListsInView(controller.view, forgetListState);
    DKApplyCommentEdgeEffectState(controller, DKCommentControllerShouldStretchList(controller));
    DKRefreshDetailInputBackgrounds();
}

static void DKRestoreCommentControllerState(AWECommentContainerViewController *controller) {
    if (!controller || !controller.isViewLoaded) return;

    UIView *inputView = DKCommentInputContainer(controller);
    DKRestoreFloatingInputContainerAppearance(inputView);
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
    if (DKCommentBarMode() == DKDisplayModeShow && !DKPrefBool(DKKeyCommentFloatingInputBar)) return;

    objc_setAssociatedObject(controller, &kCommentEditingKey, @(editing), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKApplyCommentControllerState(controller);
}

%hook AWECommentContainerViewController

- (void)viewWillAppear:(BOOL)animated {
    objc_setAssociatedObject(self, &kCommentDismissedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &kCommentVisibleKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
    DKSmartCleanCommentDidChange(self, YES);
    DKApplyCommentControllerState(self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKSmartCleanCommentDidChange(self, YES);
}

- (void)viewDidLayoutSubviews {
    %orig;
    DKApplyCommentControllerState(self);
}

// 缩放到全屏是把**同一个**控制器从视频页搬进 AWECommentFullScreenContainerViewController
// （beta15 导出实证：半屏挂在 AFDContainerViewController 下，全屏挂在全屏容器下），搬家会走一遍
// 消失回调。此处若照常收摊，底栏就会在整个转场里显形，直到落到新父控制器上才压回去。
// 判据取「view 还在不在窗口里」：搬家时它立刻回到层级，真关闭时才为 nil。
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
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

%hook AWEListKitMagicCollectionView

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

- (void)layoutSubviews {
    %orig;
    UIView *container = (UIView *)self;
    if (DKCommentFloatingBarPrefEnabled()
        || objc_getAssociatedObject(container, &kFloatTrackedViewsKey)
        || objc_getAssociatedObject(container, &kFloatShadowCarrierKey)) {
        BOOL activeFloat = DKCommentFloatingInputBarActiveForContainer(container);
        if (activeFloat) {
            AWECommentContainerViewController *owner = DKCommentControllerForView(container);
            if (owner) DKCommentGlassSyncController(owner);
        }
        DKApplyFloatingInputContainerAppearance(container, activeFloat);
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = %orig;
    UIView *container = (UIView *)self;
    if (!hit || !DKCommentFloatingInputBarActiveForContainer(container)) return hit;
    UIView *field = DKFindFloatingInputField(container);
    if (!field) return hit;
    if ([hit isDescendantOfView:field] || [hit isKindOfClass:UIControl.class] || [hit isKindOfClass:UITextView.class]) {
        return hit;
    }
    CGRect activeCapsuleZone = CGRectInset([field convertRect:field.bounds toView:container], -8.0, -4.0);
    if (!CGRectContainsPoint(activeCapsuleZone, point)) {
        // 悬浮胶囊外围透明边距区域直接穿透给下方评论列表，允许贴底丝滑滚动与点赞评论。
        return nil;
    }
    return hit;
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

%ctor {
    gDetailInputBackgroundViews = [NSHashTable weakObjectsHashTable];
    gDetailBarFillAvailable =
        class_getInstanceMethod(NSClassFromString(@"AWEAwemeDetailTableViewController"), @selector(bottomBarCoordinator))
        && class_getInstanceMethod(NSClassFromString(@"AWEAwemeDetailBottomBarCoordinator"),
                                   @selector(awe_basicFrameFillBackgroundView));

    %init;
    Class inputHostCls = DKCommentInputContainerClass();
    if (inputHostCls) {
        %init(DKCommentFloatingInputContainerHooks, DKCommentFloatingInputHost = inputHostCls);
    }

    void (^refreshAllCommentBars)(void) = ^{
        void (^apply)(void) = ^{
            for (AWECommentContainerViewController *c in gActiveCommentControllers.allObjects) {
                if (c.isViewLoaded && c.view.window) DKApplyCommentControllerState(c);
            }
            DKCommentGlassRefreshActiveController();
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
                                                  @"常驻发评论框以独立悬浮胶囊显示，四周可滑动评论列表。开始输入时恢复完整编辑栏。");
        return DKSettingsOnChange(item, refreshAllCommentBars);
    });

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    gTextViewBeginEditingObserver = [center addObserverForName:UITextViewTextDidBeginEditingNotification
                                                       object:nil
                                                        queue:[NSOperationQueue mainQueue]
                                                   usingBlock:^(NSNotification *notification) {
        if (![notification.object isKindOfClass:[UIView class]]) return;
        UIView *textView = (UIView *)notification.object;
        AWECommentContainerViewController *controller = DKCommentControllerForTextView(textView);
        if (!controller) return;

        gEditingTextView = textView;
        gEditingController = controller;
        DKSetCommentEditing(controller, YES);
    }];
    gTextViewEndEditingObserver = [center addObserverForName:UITextViewTextDidEndEditingNotification
                                                     object:nil
                                                      queue:[NSOperationQueue mainQueue]
                                                 usingBlock:^(NSNotification *notification) {
        // 只认进入编辑时记下的那一个，别处的输入框不会误触发。
        if (notification.object != gEditingTextView) return;

        __weak AWECommentContainerViewController *weakController = gEditingController;
        gEditingTextView = nil;
        gEditingController = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            // 期间又开始了新一轮编辑（如在回复框之间切换）就不再退出编辑态。
            if (gEditingTextView) return;
            DKSetCommentEditing(weakController, NO);
        });
    }];
}
