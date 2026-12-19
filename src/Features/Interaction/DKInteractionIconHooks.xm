//
//  DKInteractionIconHooks.xm
//  DYKiller / Dye
//
//  短视频右侧互动按钮图标替换与 Naloia 原生 CoreAnimation 交互接入：
//  - Naloia 模式在 buttonImageView 同级挂载独立矢量动画层，不破坏任何液态玻璃容器与原生点击热区；
//  - 自动同步点赞/收藏真实业务状态及网络回滚，区分 Cell 复用切换与真实交互；
//  - 绑定评论面板与分享面板的真实开启与关闭事件（含下滑手势关闭）。
//

#import "DKInteractionIcons.h"
#import "DKInstagramHDR.h"
#import "DKInstagramIconView.h"
#import "DKInstagramLikeAnimation.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKInstagramStyle.h"
#import "DKInteractionAppearance.h"
#import "DKInteractionIconAssets.h"
#import "DKNaloiaIconView.h"
#import "DKKeys.h"
#import "DKSVGImage.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

@interface DKInteractionIconState : NSObject
@property (nonatomic, weak) UIImageView *view;
@property (nonatomic, strong) UIImage *nativeImage;
@property (nonatomic, strong) UIImage *replacement;
@property (nonatomic, strong) DKNaloiaIconView *naloiaView;
@property (nonatomic, strong) DKInstagramIconView *insIconView;
@property (nonatomic, weak) UILabel *insStyledLabel;
@property (nonatomic, strong) UIFont *insOrigLabelFont;
@property (nonatomic, strong) UIColor *insOrigLabelColor;
@property (nonatomic, copy) NSString *insOrigLabelText;
@property (nonatomic, copy) NSString *insAppliedLabelText;
@property (nonatomic, assign) float insOrigLabelShadowOpacity;
@property (nonatomic, assign) CGFloat insOrigLabelShadowRadius;
@property (nonatomic, assign) CGSize insOrigLabelShadowOffset;
@property (nonatomic, strong) NSHashTable<UIView *> *suppressedLotties;
@property (nonatomic, copy) NSString *lastModelKey;
@property (nonatomic, assign) DKNaloiaIconKind lastKind;
@property (nonatomic, assign) BOOL lastActive;
@property (nonatomic, assign) BOOL hasSyncedState;
@property (nonatomic, assign) BOOL tapTargetAttached;
@property (nonatomic, strong) UITapGestureRecognizer *passiveTapGesture;
@property (nonatomic, assign) BOOL optimisticPending;
@property (nonatomic, assign) BOOL optimisticTarget;
@property (nonatomic, assign) CFTimeInterval optimisticStartTime;
@property (nonatomic, assign) CFTimeInterval optimisticDeadline;
@property (nonatomic, assign) CFTimeInterval lastTapTriggerTime;
@property (nonatomic, assign) CFTimeInterval lastAutoChangeTime;
@property (nonatomic, assign) CFTimeInterval lastMountTime;
@property (nonatomic, assign) NSUInteger depth;
@end

@implementation DKInteractionIconState
@end

@interface DKInteractionNaloiaTapHandler : NSObject <UIGestureRecognizerDelegate>
- (void)handleButtonTouchDown:(AWEFeedVideoButton *)button;
- (void)handleButtonTouchUpCancel:(AWEFeedVideoButton *)button;
- (void)handleButtonTouchUpInside:(AWEFeedVideoButton *)button;
- (void)handlePassiveTap:(UITapGestureRecognizer *)gesture;
@end

static char kDKInteractionIconState;
static char kDKPanelCloseNotifiedKey;
static NSHashTable<AWEFeedVideoButton *> *gDKIconButtons;
static DKInteractionNaloiaTapHandler *gDKTapHandler;
static __weak AWEFeedVideoButton *gDKLastCommentButton = nil;
static __weak AWEFeedVideoButton *gDKLastShareButton = nil;
static CFTimeInterval gDKLastCommentOpenTime = 0.0;
static CFTimeInterval gDKLastShareOpenTime = 0.0;

// 按原生图标原始点尺寸生成透明占位图并按尺寸缓存，保持 buttonImageView 的 intrinsicContentSize 与 AutoLayout 布局不变。
static UIImage *DKTransparentPlaceholderImageForSize(CGSize size) {
    CGFloat w = isfinite(size.width) && size.width >= 8.0 ? round(size.width * 2.0) * 0.5 : 36.0;
    CGFloat h = isfinite(size.height) && size.height >= 8.0 ? round(size.height * 2.0) * 0.5 : 36.0;
    static NSMutableDictionary<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    NSString *key = [NSString stringWithFormat:@"%.1fx%.1f", w, h];
    UIImage *placeholder = cache[key];
    if (!placeholder) {
        UIGraphicsImageRendererFormat *format = UIGraphicsImageRendererFormat.preferredFormat;
        format.opaque = NO;
        format.scale = 1.0;
        placeholder = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(w, h) format:format]
            imageWithActions:^(__unused UIGraphicsImageRendererContext *ctx) {}];
        placeholder = [placeholder imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
        if (placeholder) cache[key] = placeholder;
    }
    return placeholder;
}

static DKNaloiaIconKind DKNaloiaKindForSlot(DKInteractionIconSlot slot) {
    switch (slot) {
        case DKInteractionIconLikeBefore: case DKInteractionIconLikeAfter: return DKNaloiaIconKindLike;
        case DKInteractionIconComment: return DKNaloiaIconKindComment;
        case DKInteractionIconFavoriteBefore: case DKInteractionIconFavoriteAfter: return DKNaloiaIconKindFavorite;
        case DKInteractionIconShare: return DKNaloiaIconKindShare;
        default: return DKNaloiaIconKindNone;
    }
}

static DKInstagramIconKind DKInstagramKindForSlot(DKInteractionIconSlot slot) {
    switch (slot) {
        case DKInteractionIconLikeBefore: case DKInteractionIconLikeAfter: return DKInstagramIconKindLike;
        case DKInteractionIconComment: return DKInstagramIconKindComment;
        case DKInteractionIconFavoriteBefore: case DKInteractionIconFavoriteAfter: return DKInstagramIconKindFavorite;
        case DKInteractionIconShare: return DKInstagramIconKindShare;
        default: return DKInstagramIconKindNone;
    }
}

static DKNaloiaIconKind DKLogicalKindFromInstagramKind(DKInstagramIconKind kind) {
    switch (kind) {
        case DKInstagramIconKindLike: return DKNaloiaIconKindLike;
        case DKInstagramIconKindComment: return DKNaloiaIconKindComment;
        case DKInstagramIconKindFavorite: return DKNaloiaIconKindFavorite;
        case DKInstagramIconKindShare: return DKNaloiaIconKindShare;
        default: return DKNaloiaIconKindNone;
    }
}

static BOOL DKIconButtonInScope(AWEFeedVideoButton *button) {
    if (!DKPlayInteractionControllerForView(button)) return NO;
    Class stack = NSClassFromString(@"AWEElementStackView");
    for (UIView *parent = button.superview; parent; parent = parent.superview) {
        if ([parent isKindOfClass:stack]) return YES;
    }
    return NO;
}

static id DKIconSafeValue(id object, NSString *key) {
    if (!object || key.length == 0) return nil;
    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static UILabel *DKIconButtonCountLabel(AWEFeedVideoButton *button) {
    id label = DKIconSafeValue(button, @"label");
    if ([label isKindOfClass:UILabel.class]) return label;
    label = DKIconSafeValue(button, @"buttonLabel");
    if ([label isKindOfClass:UILabel.class]) return label;
    for (UIView *sub in button.subviews) {
        if ([sub isKindOfClass:UILabel.class]) return (UILabel *)sub;
    }
    return nil;
}

static id DKIconModelForButton(AWEFeedVideoButton *button) {
    UIViewController *vc = DKPlayInteractionControllerForView(button);
    if (!vc) return nil;
    return DKIconSafeValue(vc, @"model")
        ?: DKIconSafeValue(vc, @"awemeModel")
        ?: DKIconSafeValue(vc, @"currentModel");
}

// 读取抖音当前视频模型的真实点赞/收藏布尔态（-1 表示未知，0 未激活，1 已激活）。
// 抖音点赞会先播放约 0.9s 原生 Lottie 动画，结束后才改 button.imageNameString；
// 读取 model.userDigged 配合即时触控捕获，可在单击或双击屏幕的 0ms 首帧立即驱动 Naloia 动画。
static NSInteger DKIconModelActiveForKind(AWEFeedVideoButton *button, DKNaloiaIconKind kind) {
    if (kind != DKNaloiaIconKindLike && kind != DKNaloiaIconKindFavorite) return -1;
    id model = DKIconModelForButton(button);
    if (!model) return -1;
    NSArray<NSString *> *keys = (kind == DKNaloiaIconKindLike)
        ? @[ @"userDigged" ]
        : @[ @"userFavorited", @"isCollected" ];
    for (NSString *key in keys) {
        if (![model respondsToSelector:NSSelectorFromString(key)]) continue;
        id val = DKIconSafeValue(model, key);
        if ([val respondsToSelector:@selector(integerValue)]) {
            return [val integerValue] != 0 ? 1 : 0;
        }
    }
    return -1;
}

// 提取当前视频模型标识：切视频 / Cell 复用时瞬时切换静态造型，不误播交互动画；同视频状态变化才播动画（含网络失败回滚）。
static NSString *DKIconModelKeyForButton(AWEFeedVideoButton *button) {
    UIViewController *vc = DKPlayInteractionControllerForView(button);
    if (!vc) return nil;
    id model = DKIconModelForButton(button);
    if (!model) return [NSString stringWithFormat:@"vc:%p", vc];
    id itemID = DKIconSafeValue(model, @"itemID");
    if ([itemID isKindOfClass:NSString.class] && [itemID length] > 0) return itemID;
    return [NSString stringWithFormat:@"m:%p", model];
}

static DKInteractionIconState *DKIconState(AWEFeedVideoButton *button, BOOL create) {
    DKInteractionIconState *state = objc_getAssociatedObject(button, &kDKInteractionIconState);
    if (!state && create) {
        state = [[DKInteractionIconState alloc] init];
        objc_setAssociatedObject(button, &kDKInteractionIconState, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!gDKIconButtons) gDKIconButtons = [NSHashTable weakObjectsHashTable];
        [gDKIconButtons addObject:button];
    }
    return state;
}

static void DKIconRestoreSuppressedLotties(DKInteractionIconState *state) {
    if (!state.suppressedLotties) return;
    for (UIView *lottie in state.suppressedLotties.allObjects) {
        lottie.hidden = NO;
    }
    [state.suppressedLotties removeAllObjects];
}

// 仅抑制抖音在点赞/收藏按钮内叠放的原生 Lottie 视图，绝不触碰任何 UIVisualEffectView 液态玻璃容器。
static void DKIconSuppressNativeLotties(UIView *root, DKInteractionIconState *state) {
    if (!root || !state) return;
    for (UIView *sub in root.subviews) {
        if ([sub isKindOfClass:DKNaloiaIconView.class]
            || [sub isKindOfClass:DKInstagramIconView.class]
            || [sub isKindOfClass:UIVisualEffectView.class]) continue;
        NSString *name = NSStringFromClass(sub.class);
        if ([name rangeOfString:@"Lottie" options:NSCaseInsensitiveSearch].location != NSNotFound
            || [name rangeOfString:@"LOTAnimation" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            if (!sub.hidden) sub.hidden = YES;
            if (!state.suppressedLotties) state.suppressedLotties = [NSHashTable weakObjectsHashTable];
            [state.suppressedLotties addObject:sub];
            continue;
        }
        if (sub.subviews.count > 0 && ![sub isKindOfClass:UILabel.class]) {
            DKIconSuppressNativeLotties(sub, state);
        }
    }
}

static long long DKIconModelCountForKind(AWEFeedVideoButton *button, DKInstagramIconKind kind, BOOL *foundOut) {
    if (foundOut) *foundOut = NO;
    id model = DKIconModelForButton(button);
    id stats = DKIconSafeValue(model, @"statistics");
    if (!stats) return 0;
    NSArray<NSString *> *keys = nil;
    switch (kind) {
        case DKInstagramIconKindLike:     keys = @[ @"diggCount" ]; break;
        case DKInstagramIconKindComment:  keys = @[ @"commentCount" ]; break;
        case DKInstagramIconKindFavorite: keys = @[ @"collectCount", @"favoriteCount" ]; break;
        case DKInstagramIconKindShare:    keys = @[ @"shareCount" ]; break;
        default: return 0;
    }
    for (NSString *k in keys) {
        if (![stats respondsToSelector:NSSelectorFromString(k)]) continue;
        id val = DKIconSafeValue(stats, k);
        if ([val respondsToSelector:@selector(longLongValue)]) {
            if (foundOut) *foundOut = YES;
            return [val longLongValue];
        }
    }
    return 0;
}

static void DKIconRestoreInsLabel(DKInteractionIconState *state) {
    UILabel *label = state.insStyledLabel;
    if (label && state.insOrigLabelFont) {
        label.font = state.insOrigLabelFont;
        if (state.insOrigLabelColor) label.textColor = state.insOrigLabelColor;
        DKInsSetLayerHDR(label.layer, NO);
        label.layer.shadowOpacity = state.insOrigLabelShadowOpacity;
        label.layer.shadowRadius = state.insOrigLabelShadowRadius;
        label.layer.shadowOffset = state.insOrigLabelShadowOffset;
        if (state.insOrigLabelText && state.insAppliedLabelText
            && [label.text isEqualToString:state.insAppliedLabelText]) {
            label.text = state.insOrigLabelText;
        }
    }
    state.insStyledLabel = nil;
    state.insOrigLabelFont = nil;
    state.insOrigLabelColor = nil;
    state.insOrigLabelText = nil;
    state.insAppliedLabelText = nil;
}

static void DKIconDetachInstagram(AWEFeedVideoButton *button, DKInteractionIconState *state) {
    if (state.insIconView) {
        [state.insIconView stopAnimationsAndRestoreStatic];
        [state.insIconView removeFromSuperview];
        state.insIconView = nil;
    }
    DKIconRestoreInsLabel(state);
    if (!state.naloiaView) {
        if (state.passiveTapGesture) {
            [state.passiveTapGesture.view removeGestureRecognizer:state.passiveTapGesture];
            state.passiveTapGesture = nil;
        }
        if (state.tapTargetAttached && button && gDKTapHandler) {
            [button removeTarget:gDKTapHandler action:NULL forControlEvents:UIControlEventAllEvents];
            state.tapTargetAttached = NO;
        }
        DKIconRestoreSuppressedLotties(state);
        state.optimisticPending = NO;
        state.hasSyncedState = NO;
        state.lastKind = DKNaloiaIconKindNone;
    }
}

static void DKIconDetachNaloia(AWEFeedVideoButton *button, DKInteractionIconState *state) {
    if (state.naloiaView) {
        [state.naloiaView stopAnimationsAndRestoreStatic];
        [state.naloiaView removeFromSuperview];
        state.naloiaView = nil;
    }
    if (!state.insIconView) {
        if (state.passiveTapGesture) {
            [state.passiveTapGesture.view removeGestureRecognizer:state.passiveTapGesture];
            state.passiveTapGesture = nil;
        }
        if (state.tapTargetAttached && button && gDKTapHandler) {
            [button removeTarget:gDKTapHandler action:NULL forControlEvents:UIControlEventAllEvents];
            state.tapTargetAttached = NO;
        }
        DKIconRestoreSuppressedLotties(state);
        state.optimisticPending = NO;
        state.hasSyncedState = NO;
        state.lastKind = DKNaloiaIconKindNone;
    }
}

static void DKIconRestore(AWEFeedVideoButton *button, DKInteractionIconState *state) {
    DKIconDetachInstagram(button, state);
    DKIconDetachNaloia(button, state);
    if (state.replacement && state.view.image == state.replacement) state.view.image = state.nativeImage;
    state.replacement = nil;
}

static CGFloat DKIconDesiredAlpha(void) {
    return DKPrefDisplayMode(DKKeyInteractionDisplay) == DKDisplayModeShow
        ? DKPrefFraction(DKKeyInteractionIconAlpha, 100) : 0.0;
}

static void DKIconApplyNaloia(AWEFeedVideoButton *button, DKInteractionIconState *state,
                              UIImageView *view, DKInteractionIconSlot slot) {
    DKNaloiaIconKind kind = DKNaloiaKindForSlot(slot);
    BOOL isActive = DKInteractionIconIsActive(slot);
    if (kind == DKNaloiaIconKindNone || !view.superview) {
        DKIconRestore(button, state);
        return;
    }

    UIView *host = view.superview;
    CGSize hostSize = host.bounds.size;
    CGSize nativeSize = state.nativeImage ? state.nativeImage.size : CGSizeZero;
    CGSize placeholderSize = nativeSize;
    if (!isfinite(placeholderSize.width) || !isfinite(placeholderSize.height)
        || placeholderSize.width < 8.0 || placeholderSize.height < 8.0) {
        if (isfinite(hostSize.width) && isfinite(hostSize.height) && hostSize.width >= 8.0 && hostSize.height >= 8.0) {
            CGFloat side = MIN(hostSize.width, hostSize.height);
            placeholderSize = CGSizeMake(side, side);
        } else if (isfinite(view.bounds.size.width) && isfinite(view.bounds.size.height)
                   && view.bounds.size.width >= 8.0 && view.bounds.size.height >= 8.0) {
            placeholderSize = view.bounds.size;
        } else {
            placeholderSize = CGSizeMake(36.0, 36.0);
        }
    }

    UIImage *placeholder = DKTransparentPlaceholderImageForSize(placeholderSize);
    state.replacement = placeholder;
    if (view.image != placeholder) view.image = placeholder;

    if (!state.naloiaView) {
        state.naloiaView = [[DKNaloiaIconView alloc] initWithKind:kind];
    }
    DKNaloiaIconView *iconView = state.naloiaView;
    if (iconView.superview != host) {
        [host insertSubview:iconView aboveSubview:view];
    }
    CGRect targetFrame = view.frame;
    if (!isfinite(targetFrame.size.width) || !isfinite(targetFrame.size.height)
        || targetFrame.size.width < 12.0 || targetFrame.size.height < 12.0) {
        if (isfinite(hostSize.width) && isfinite(hostSize.height) && hostSize.width >= 12.0 && hostSize.height >= 12.0) {
            targetFrame = host.bounds;
        } else {
            targetFrame = CGRectMake(0.0, 0.0, placeholderSize.width, placeholderSize.height);
        }
    }
    if (!CGRectIsEmpty(targetFrame) && !CGRectEqualToRect(iconView.frame, targetFrame)) {
        iconView.frame = targetFrame;
    }
    CGFloat alpha = DKIconDesiredAlpha();
    if (fabs(iconView.alpha - alpha) > 0.001) iconView.alpha = alpha;

    if (kind == DKNaloiaIconKindLike || kind == DKNaloiaIconKindFavorite) {
        DKIconSuppressNativeLotties(button, state);
    } else {
        DKIconRestoreSuppressedLotties(state);
    }

    if (!state.tapTargetAttached) {
        if (!gDKTapHandler) gDKTapHandler = [DKInteractionNaloiaTapHandler new];
        [button addTarget:gDKTapHandler
                   action:@selector(handleButtonTouchDown:)
         forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [button addTarget:gDKTapHandler
                   action:@selector(handleButtonTouchUpCancel:)
         forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        [button addTarget:gDKTapHandler
                   action:@selector(handleButtonTouchUpInside:)
         forControlEvents:UIControlEventTouchUpInside];
        state.tapTargetAttached = YES;
    }
    if (!state.passiveTapGesture && (kind == DKNaloiaIconKindLike || kind == DKNaloiaIconKindFavorite)) {
        if (!gDKTapHandler) gDKTapHandler = [DKInteractionNaloiaTapHandler new];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:gDKTapHandler
                                                                              action:@selector(handlePassiveTap:)];
        tap.cancelsTouchesInView = NO;
        tap.delaysTouchesBegan = NO;
        tap.delaysTouchesEnded = NO;
        tap.delegate = gDKTapHandler;
        [button addGestureRecognizer:tap];
        state.passiveTapGesture = tap;
    }

    NSString *modelKey = DKIconModelKeyForButton(button);
    CFTimeInterval now = CACurrentMediaTime();
    BOOL sameKind = state.hasSyncedState && state.lastKind == kind;
    BOOL sameModel = modelKey && state.lastModelKey && [modelKey isEqualToString:state.lastModelKey];
    BOOL canAnimate = sameKind && sameModel && button.window != nil && (now - state.lastMountTime) > 0.08;
    NSInteger modelActive = DKIconModelActiveForKind(button, kind);

    BOOL effectiveActive = isActive;
    if (!sameModel || !sameKind) {
        // 切视频 / Cell 复用：清除任何乐观挂起，优先使用真实模型态并瞬时复位。
        state.optimisticPending = NO;
        effectiveActive = (modelActive >= 0) ? (modelActive != 0) : isActive;
    } else if (state.optimisticPending) {
        if (isActive == state.optimisticTarget) {
            // 原生 imageNameString 已追上，自然结束乐观保护窗口，避免重复播第二遍动画。
            state.optimisticPending = NO;
            effectiveActive = isActive;
        } else if (now >= state.optimisticDeadline) {
            // 超过保护窗仍未更新（如被登录拦截或网络失败静默回滚），平滑对齐真实态。
            state.optimisticPending = NO;
            effectiveActive = (modelActive >= 0) ? (modelActive != 0) : isActive;
        } else if (modelActive >= 0 && ((modelActive != 0) != state.optimisticTarget)
                   && (now - state.optimisticStartTime) > 0.30) {
            // 模型明确回滚（网络失败 / 未登录取消），即时跟手回退。
            state.optimisticPending = NO;
            effectiveActive = (modelActive != 0);
        } else {
            // 原生隐藏的 ~0.9s Lottie 尚未播完，保持已即时启动的乐观动画态，不被旧 imageNameString 打断。
            effectiveActive = state.optimisticTarget;
        }
    } else if (modelActive >= 0 && ((modelActive != 0) != state.lastActive)) {
        // 双击屏幕点赞等非按钮点击路径：model.userDigged 已在 0ms 变更为新态，无需等原生 Lottie 播完！
        effectiveActive = (modelActive != 0);
        state.optimisticPending = YES;
        state.optimisticTarget = effectiveActive;
        state.optimisticStartTime = now;
        state.optimisticDeadline = now + 1.8;
    }

    if (iconView.kind != kind) {
        [iconView configureKind:kind active:effectiveActive];
    } else if (!sameModel || !sameKind) {
        [iconView setActive:effectiveActive animated:NO];
    } else if (state.lastActive != effectiveActive) {
        if (canAnimate) state.lastAutoChangeTime = now;
        [iconView setActive:effectiveActive animated:canAnimate];
    }

    state.lastModelKey = modelKey;
    state.lastKind = kind;
    state.lastActive = effectiveActive;
    state.hasSyncedState = YES;
}

static void DKIconApplyInstagram(AWEFeedVideoButton *button, DKInteractionIconState *state,
                                 UIImageView *view, DKInteractionIconSlot slot) {
    DKInstagramIconKind insKind = DKInstagramKindForSlot(slot);
    DKNaloiaIconKind logicalKind = DKLogicalKindFromInstagramKind(insKind);
    BOOL isActive = DKInteractionIconIsActive(slot);
    if (insKind == DKInstagramIconKindNone || !view.superview) {
        DKIconRestore(button, state);
        return;
    }

    if (state.naloiaView) {
        [state.naloiaView stopAnimationsAndRestoreStatic];
        [state.naloiaView removeFromSuperview];
        state.naloiaView = nil;
        state.hasSyncedState = NO;
    }

    UIView *host = view.superview;
    CGSize hostSize = host.bounds.size;
    CGSize nativeSize = state.nativeImage ? state.nativeImage.size : CGSizeZero;
    CGSize placeholderSize = nativeSize;
    if (!isfinite(placeholderSize.width) || !isfinite(placeholderSize.height)
        || placeholderSize.width < 8.0 || placeholderSize.height < 8.0) {
        if (isfinite(hostSize.width) && isfinite(hostSize.height) && hostSize.width >= 8.0 && hostSize.height >= 8.0) {
            CGFloat side = MIN(hostSize.width, hostSize.height);
            placeholderSize = CGSizeMake(side, side);
        } else if (isfinite(view.bounds.size.width) && isfinite(view.bounds.size.height)
                   && view.bounds.size.width >= 8.0 && view.bounds.size.height >= 8.0) {
            placeholderSize = view.bounds.size;
        } else {
            placeholderSize = CGSizeMake(36.0, 36.0);
        }
    }

    UIImage *placeholder = DKTransparentPlaceholderImageForSize(placeholderSize);
    state.replacement = placeholder;
    if (view.image != placeholder) view.image = placeholder;

    if (!state.insIconView) {
        state.insIconView = [[DKInstagramIconView alloc] initWithKind:insKind];
    }
    DKInstagramIconView *iconView = state.insIconView;
    if (iconView.superview != host) {
        [host insertSubview:iconView aboveSubview:view];
    }
    CGRect targetFrame = view.frame;
    if (!isfinite(targetFrame.size.width) || !isfinite(targetFrame.size.height)
        || targetFrame.size.width < 12.0 || targetFrame.size.height < 12.0) {
        if (isfinite(hostSize.width) && isfinite(hostSize.height) && hostSize.width >= 12.0 && hostSize.height >= 12.0) {
            targetFrame = host.bounds;
        } else {
            targetFrame = CGRectMake(0.0, 0.0, placeholderSize.width, placeholderSize.height);
        }
    }
    if (!CGRectIsEmpty(targetFrame) && !CGRectEqualToRect(iconView.frame, targetFrame)) {
        iconView.frame = targetFrame;
    }
    CGFloat alpha = DKIconDesiredAlpha();
    if (fabs(iconView.alpha - alpha) > 0.001) iconView.alpha = alpha;

    CGFloat hdrExp = DKInstagramSceneHDRExposureForInteractionVC(DKPlayInteractionControllerForView(button));
    iconView.hdrExposure = hdrExp;

    UILabel *countLabel = DKIconButtonCountLabel(button);
    if (countLabel) {
        if (state.insStyledLabel != countLabel) {
            DKIconRestoreInsLabel(state);
            state.insStyledLabel = countLabel;
            state.insOrigLabelFont = countLabel.font;
            state.insOrigLabelColor = countLabel.textColor;
            state.insOrigLabelShadowOpacity = countLabel.layer.shadowOpacity;
            state.insOrigLabelShadowRadius = countLabel.layer.shadowRadius;
            state.insOrigLabelShadowOffset = countLabel.layer.shadowOffset;
        }
        UIFont *insNumFont = [UIFont monospacedDigitSystemFontOfSize:12.5 weight:UIFontWeightSemibold];
        if (![countLabel.font isEqual:insNumFont]) countLabel.font = insNumFont;
        DKInsSetLayerHDR(countLabel.layer, hdrExp > 1.02);
        countLabel.textColor = DKInsHDRWhiteColor(1.0, hdrExp);
        if (fabsf(countLabel.layer.shadowOpacity - 0.38f) > 0.005f) {
            countLabel.layer.shadowColor = UIColor.blackColor.CGColor;
            countLabel.layer.shadowOffset = CGSizeMake(0.0, 1.0);
            countLabel.layer.shadowRadius = 2.0;
            countLabel.layer.shadowOpacity = 0.38f;
        }
        // 使用真实模型计数格式化（196 / 2,555 / 1.2万 / 18.7万），避免纯文本提示被覆盖
        BOOL hasCount = NO;
        long long rawCount = DKIconModelCountForKind(button, insKind, &hasCount);
        if (!hasCount && countLabel.text.length >= 4) {
            // 若部分字段名（如分享统计）模型未暴露，对纯整数文本（如 "2879"）同样补齐千分位逗号
            NSString *rawText = [countLabel.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            NSCharacterSet *nonDigits = [NSCharacterSet.decimalDigitCharacterSet invertedSet];
            if (rawText.length >= 4 && [rawText rangeOfCharacterFromSet:nonDigits].location == NSNotFound) {
                long long parsed = rawText.longLongValue;
                if (parsed >= 1000) {
                    rawCount = parsed;
                    hasCount = YES;
                }
            }
        }
        if (hasCount && rawCount > 0) {
            NSString *formatted = DKInsFormatCountString(rawCount);
            if (formatted.length > 0 && ![countLabel.text isEqualToString:formatted]) {
                if (!state.insAppliedLabelText || ![countLabel.text isEqualToString:state.insAppliedLabelText]) {
                    state.insOrigLabelText = countLabel.text;
                }
                countLabel.text = formatted;
                state.insAppliedLabelText = formatted;
            }
        }
    }

    if (insKind == DKInstagramIconKindLike || insKind == DKInstagramIconKindFavorite) {
        DKIconSuppressNativeLotties(button, state);
    } else {
        DKIconRestoreSuppressedLotties(state);
    }

    if (!state.tapTargetAttached) {
        if (!gDKTapHandler) gDKTapHandler = [DKInteractionNaloiaTapHandler new];
        [button addTarget:gDKTapHandler
                   action:@selector(handleButtonTouchDown:)
         forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [button addTarget:gDKTapHandler
                   action:@selector(handleButtonTouchUpCancel:)
         forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        [button addTarget:gDKTapHandler
                   action:@selector(handleButtonTouchUpInside:)
         forControlEvents:UIControlEventTouchUpInside];
        state.tapTargetAttached = YES;
    }
    if (!state.passiveTapGesture && (insKind == DKInstagramIconKindLike || insKind == DKInstagramIconKindFavorite)) {
        if (!gDKTapHandler) gDKTapHandler = [DKInteractionNaloiaTapHandler new];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:gDKTapHandler
                                                                              action:@selector(handlePassiveTap:)];
        tap.cancelsTouchesInView = NO;
        tap.delaysTouchesBegan = NO;
        tap.delaysTouchesEnded = NO;
        tap.delegate = gDKTapHandler;
        [button addGestureRecognizer:tap];
        state.passiveTapGesture = tap;
    }

    NSString *modelKey = DKIconModelKeyForButton(button);
    CFTimeInterval now = CACurrentMediaTime();
    BOOL sameKind = state.hasSyncedState && state.lastKind == logicalKind;
    BOOL sameModel = modelKey && state.lastModelKey && [modelKey isEqualToString:state.lastModelKey];
    BOOL canAnimate = sameKind && sameModel && button.window != nil && (now - state.lastMountTime) > 0.08;
    NSInteger modelActive = DKIconModelActiveForKind(button, logicalKind);

    BOOL effectiveActive = isActive;
    if (!sameModel || !sameKind) {
        state.optimisticPending = NO;
        effectiveActive = (modelActive >= 0) ? (modelActive != 0) : isActive;
    } else if (state.optimisticPending) {
        if (isActive == state.optimisticTarget) {
            state.optimisticPending = NO;
            effectiveActive = isActive;
        } else if (now >= state.optimisticDeadline) {
            state.optimisticPending = NO;
            effectiveActive = (modelActive >= 0) ? (modelActive != 0) : isActive;
        } else if (modelActive >= 0 && ((modelActive != 0) != state.optimisticTarget)
                   && (now - state.optimisticStartTime) > 0.30) {
            state.optimisticPending = NO;
            effectiveActive = (modelActive != 0);
        } else {
            effectiveActive = state.optimisticTarget;
        }
    } else if (modelActive >= 0 && ((modelActive != 0) != state.lastActive)) {
        effectiveActive = (modelActive != 0);
        state.optimisticPending = YES;
        state.optimisticTarget = effectiveActive;
        state.optimisticStartTime = now;
        state.optimisticDeadline = now + 1.8;
    }

    if (iconView.kind != insKind) {
        [iconView configureKind:insKind active:effectiveActive];
    } else if (!sameModel || !sameKind) {
        [iconView setActive:effectiveActive animated:NO];
    } else if (state.lastActive != effectiveActive) {
        if (canAnimate) state.lastAutoChangeTime = now;
        [iconView setActive:effectiveActive animated:canAnimate];
        if (canAnimate && effectiveActive && insKind == DKInstagramIconKindLike
            && DKInstagramLikeAnimationActive() && button.window
            && ![DKInstagramLikeAnimation hasRecentDoubleTapWithin:0.65]) {
            CGPoint centerInWin = [iconView.superview convertPoint:iconView.center toView:button.window];
            [DKInstagramLikeAnimation playButtonLikeBurstInView:button.window atPoint:centerInWin];
        }
    }

    state.lastModelKey = modelKey;
    state.lastKind = logicalKind;
    state.lastActive = effectiveActive;
    state.hasSyncedState = YES;
}

static void DKIconApply(AWEFeedVideoButton *button) {
    if (!NSThread.isMainThread) return;
    DKInteractionAppearanceApplySmartButton(button);
    DKInteractionIconSlot slot = DKInteractionIconSlotForName(button.imageNameString);
    BOOL inScope = slot != DKInteractionIconUnknown && DKIconButtonInScope(button);
    DKInteractionIconState *state = DKIconState(button, inScope);
    if (!state || state.depth) return;
    if (!inScope) { DKIconRestore(button, state); return; }

    UIImageView *view = button.buttonImageView;
    if (!view) { DKIconRestore(button, state); return; }
    if (state.view != view) {
        DKIconRestore(button, state);
        state.view = view;
        state.nativeImage = view.image;
    } else if (!state.replacement || view.image != state.replacement) {
        state.nativeImage = view.image;
    }

    if (DKInstagramRightIconsActive()) {
        DKIconApplyInstagram(button, state, view, slot);
        return;
    }
    DKIconDetachInstagram(button, state);

    NSInteger style = DKPrefInteger(DKInteractionIconStyleKey(slot));
    if (style == DKInteractionIconStyleNaloia) {
        DKIconApplyNaloia(button, state, view, slot);
        return;
    }

    DKIconDetachNaloia(button, state);
    if (style == DKInteractionIconStyleNative) {
        DKIconRestore(button, state);
        return;
    }
    CGFloat scale = button.window.screen.scale ?: UIScreen.mainScreen.scale;
    UIImage *image = DKInteractionIconImage(slot, style, view.bounds.size, scale, [button.imageNameString containsString:@"_4_light"]);
    if (!image) { DKIconRestore(button, state); return; }
    state.replacement = image;
    if (view.image != image) view.image = image;
}

// 原生 setter 的嵌套调用结束后统一应用；原生方法始终看到自己的最新图片。
static DKInteractionIconState *DKIconBeginWrite(AWEFeedVideoButton *button) {
    if (!NSThread.isMainThread) return nil;
    DKInteractionIconState *state = DKIconState(button, DKIconButtonInScope(button));
    if (state && state.depth++ == 0) {
        if (state.replacement && state.view.image == state.replacement) {
            state.view.image = state.nativeImage;
        }
    }
    return state;
}

static void DKIconEndWrite(AWEFeedVideoButton *button, DKInteractionIconState *state) {
    if (state && state.depth) state.depth--;
    DKIconApply(button);
}

#pragma mark - 评论 / 分享面板开闭事件联动（含下滑手势关闭）

static BOOL DKIconButtonVisibleInWindow(AWEFeedVideoButton *button, UIWindow *window) {
    if (!button || !button.window || (window && button.window != window)) return NO;
    if (button.hidden || button.alpha < 0.01) return NO;
    CGRect rect = [button convertRect:button.bounds toView:button.window];
    return CGRectIntersectsRect(rect, button.window.bounds);
}

static DKNaloiaIconView *DKFindVisibleNaloiaIcon(DKNaloiaIconKind kind, UIWindow *window, AWEFeedVideoButton *preferred) {
    if (DKIconButtonVisibleInWindow(preferred, window)) {
        DKInteractionIconState *st = DKIconState(preferred, NO);
        if (st.naloiaView && st.naloiaView.kind == kind) return st.naloiaView;
    }
    for (AWEFeedVideoButton *button in gDKIconButtons.allObjects) {
        if (!DKIconButtonVisibleInWindow(button, window)) continue;
        DKInteractionIconState *st = DKIconState(button, NO);
        if (st.naloiaView && st.naloiaView.kind == kind) return st.naloiaView;
    }
    return nil;
}

static void DKIconTriggerInstantToggle(AWEFeedVideoButton *button) {
    if (!button || !button.window) return;
    DKInteractionIconState *state = DKIconState(button, NO);
    DKNaloiaIconView *naloiaView = state.naloiaView;
    DKInstagramIconView *insView = state.insIconView;
    if (!naloiaView && !insView) return;
    DKNaloiaIconKind kind = naloiaView ? naloiaView.kind : DKLogicalKindFromInstagramKind(insView.kind);
    if (kind != DKNaloiaIconKindLike && kind != DKNaloiaIconKindFavorite) return;

    CFTimeInterval now = CACurrentMediaTime();
    // 同一点击内 TouchUpInside、被动 Tap 手势与原生同步回调（addSubview/setSelected/setImageNameString）可能先后到达，防重反转。
    if ((now - state.lastTapTriggerTime) < 0.08 || (now - state.lastAutoChangeTime) < 0.14) return;
    state.lastTapTriggerTime = now;

    NSInteger modelActive = DKIconModelActiveForKind(button, kind);
    BOOL nextActive = (modelActive >= 0 && ((modelActive != 0) != state.lastActive))
        ? (modelActive != 0)
        : !state.lastActive;

    state.optimisticPending = YES;
    state.optimisticTarget = nextActive;
    state.optimisticStartTime = now;
    state.optimisticDeadline = now + 1.8;
    state.lastActive = nextActive;
    state.hasSyncedState = YES;
    if (!state.lastModelKey) state.lastModelKey = DKIconModelKeyForButton(button);

    if (naloiaView) {
        [naloiaView setPressed:NO];
        [naloiaView setActive:nextActive animated:YES];
    }
    if (insView) {
        [insView setPressed:NO];
        [insView setActive:nextActive animated:YES];
        if (insView.kind == DKInstagramIconKindLike && DKInstagramLikeAnimationActive()) {
            [DKInstagramLikeAnimation animateLikeButtonView:insView
                                                      liked:nextActive
                                                 inHostView:nextActive ? button.window : nil];
        }
    }
    DKIconSuppressNativeLotties(button, state);

    // 抖音原生 Lottie 可能在同一轮点击回调尾段或下一帧显示，短延迟补抑并核验模型是否回滚。
    __weak AWEFeedVideoButton *weakButton = button;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.03 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        AWEFeedVideoButton *b = weakButton;
        if (!b) return;
        DKInteractionIconState *st = DKIconState(b, NO);
        if (st.naloiaView || st.insIconView) DKIconSuppressNativeLotties(b, st);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        AWEFeedVideoButton *b = weakButton;
        if (!b || !b.window) return;
        DKInteractionIconState *st = DKIconState(b, NO);
        if (st && st.optimisticPending) DKIconApply(b);
    });
}

@implementation DKInteractionNaloiaTapHandler

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)handleButtonTouchDown:(AWEFeedVideoButton *)button {
    DKInteractionIconState *state = DKIconState(button, NO);
    if (state.naloiaView) [state.naloiaView setPressed:YES];
    if (state.insIconView) [state.insIconView setPressed:YES];
}

- (void)handleButtonTouchUpCancel:(AWEFeedVideoButton *)button {
    DKInteractionIconState *state = DKIconState(button, NO);
    if (state.naloiaView) [state.naloiaView setPressed:NO];
    if (state.insIconView) [state.insIconView setPressed:NO];
}

- (void)handleButtonTouchUpInside:(AWEFeedVideoButton *)button {
    DKInteractionIconState *state = DKIconState(button, NO);
    if (state.insIconView) {
        DKInstagramIconView *ins = state.insIconView;
        [ins setPressed:NO];
        if (ins.kind == DKInstagramIconKindLike || ins.kind == DKInstagramIconKindFavorite) {
            DKIconTriggerInstantToggle(button);
        }
        return;
    }
    DKNaloiaIconView *iconView = state.naloiaView;
    if (!iconView) return;
    [iconView setPressed:NO];
    CFTimeInterval now = CACurrentMediaTime();
    if (iconView.kind == DKNaloiaIconKindLike || iconView.kind == DKNaloiaIconKindFavorite) {
        DKIconTriggerInstantToggle(button);
    } else if (iconView.kind == DKNaloiaIconKindComment) {
        gDKLastCommentButton = button;
        gDKLastCommentOpenTime = now;
        [iconView playPanelOpenAnimation];
    } else if (iconView.kind == DKNaloiaIconKindShare) {
        gDKLastShareButton = button;
        gDKLastShareOpenTime = now;
        [iconView playPanelOpenAnimation];
    }
}

- (void)handlePassiveTap:(UITapGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateEnded) return;
    UIView *view = gesture.view;
    if ([view isKindOfClass:NSClassFromString(@"AWEFeedVideoButton")]) {
        DKIconTriggerInstantToggle((AWEFeedVideoButton *)view);
    }
}

@end

static void DKNotifyCommentPanelOpen(UIViewController *controller) {
    objc_setAssociatedObject(controller, &kDKPanelCloseNotifiedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CFTimeInterval now = CACurrentMediaTime();
    if (now - gDKLastCommentOpenTime < 0.35) return;
    gDKLastCommentOpenTime = now;
    DKNaloiaIconView *icon = DKFindVisibleNaloiaIcon(DKNaloiaIconKindComment, controller.viewIfLoaded.window, gDKLastCommentButton);
    [icon playPanelOpenAnimation];
}

static void DKNotifyCommentPanelClose(UIViewController *controller) {
    if ([objc_getAssociatedObject(controller, &kDKPanelCloseNotifiedKey) boolValue]) return;
    objc_setAssociatedObject(controller, &kDKPanelCloseNotifiedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKNaloiaIconView *icon = DKFindVisibleNaloiaIcon(DKNaloiaIconKindComment, nil, gDKLastCommentButton);
    [icon playPanelCloseAnimation];
}

static void DKNotifySharePanelOpen(UIViewController *controller) {
    objc_setAssociatedObject(controller, &kDKPanelCloseNotifiedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CFTimeInterval now = CACurrentMediaTime();
    if (now - gDKLastShareOpenTime < 0.35) return;
    gDKLastShareOpenTime = now;
    DKNaloiaIconView *icon = DKFindVisibleNaloiaIcon(DKNaloiaIconKindShare, controller.viewIfLoaded.window, gDKLastShareButton);
    [icon playPanelOpenAnimation];
}

static void DKNotifySharePanelClose(UIViewController *controller) {
    if ([objc_getAssociatedObject(controller, &kDKPanelCloseNotifiedKey) boolValue]) return;
    objc_setAssociatedObject(controller, &kDKPanelCloseNotifiedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKNaloiaIconView *icon = DKFindVisibleNaloiaIcon(DKNaloiaIconKindShare, nil, gDKLastShareButton);
    [icon playPanelCloseAnimation];
}

#pragma mark - 刷新与状态诊断

void DKInteractionIconsRefresh(void) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ DKInteractionIconsRefresh(); }); return; }
    DKInteractionIconAssetsReload();
    for (AWEFeedVideoButton *button in gDKIconButtons.allObjects) DKIconApply(button);
}

NSDictionary *DKInteractionIconsStatus(void) {
    NSMutableArray *assets = [NSMutableArray array];
    for (NSInteger slot = 0; slot < DKInteractionIconSlotCount; slot++) {
        [assets addObject:@{ @"slot": DKInteractionIconTitle((DKInteractionIconSlot)slot),
            @"style": @(DKPrefInteger(DKInteractionIconStyleKey((DKInteractionIconSlot)slot))),
            @"asset": DKInteractionIconDataDetail(DKInteractionIconData((DKInteractionIconSlot)slot)) }];
    }
    NSMutableArray *buttons = [NSMutableArray array];
    for (AWEFeedVideoButton *button in gDKIconButtons.allObjects) {
        if (!button.window) continue;
        DKInteractionIconState *state = DKIconState(button, NO);
        DKInteractionIconSlot slot = DKInteractionIconSlotForName(button.imageNameString);
        BOOL inScope = slot != DKInteractionIconUnknown && DKIconButtonInScope(button);
        NSInteger style = slot != DKInteractionIconUnknown ? DKPrefInteger(DKInteractionIconStyleKey(slot)) : DKInteractionIconStyleNative;
        UIImageView *view = button.buttonImageView;
        BOOL applied = state.replacement != nil && view.image == state.replacement;
        CGSize size = view.bounds.size;
        NSString *fallback = applied ? @"" : !inScope ? @"outside_scope" : style == DKInteractionIconStyleNative ? @"native"
            : size.width <= 0 || size.height <= 0 ? @"image_view_unsized"
            : style == DKInteractionIconStyleCustom ? @"custom_asset_missing_or_unrenderable" : @"render_unavailable";
        [buttons addObject:@{ @"name": button.imageNameString ?: @"", @"replaced": @(applied),
            @"naloia": @(state.naloiaView != nil), @"instagram": @(state.insIconView != nil), @"in_scope": @(inScope),
            @"fallback": fallback, @"view_size": NSStringFromCGSize(size),
            @"naloia_size": NSStringFromCGSize(state.naloiaView ? state.naloiaView.bounds.size : CGSizeZero),
            @"ins_size": NSStringFromCGSize(state.insIconView ? state.insIconView.bounds.size : CGSizeZero),
            @"host_size": NSStringFromCGSize(view.superview ? view.superview.bounds.size : CGSizeZero) }];
    }
    return @{ @"assets": assets, @"buttons": buttons, @"svg_renderer_available": @(DKSVGImageAvailable()) };
}

#pragma mark - Hooks

%hook AWEFeedVideoButton

- (void)didMoveToWindow {
    %orig;
    DKInteractionIconState *state = DKIconState(self, NO);
    if (state) {
        state.lastMountTime = CACurrentMediaTime();
        if (!self.window) {
            [state.naloiaView stopAnimationsAndRestoreStatic];
            [state.insIconView stopAnimationsAndRestoreStatic];
        }
    }
    DKIconApply(self);
    state = DKIconState(self, NO);
    if (state && self.window) state.lastMountTime = CACurrentMediaTime();
}

- (void)layoutSubviews {
    %orig;
    DKIconApply(self);
}

- (void)setHighlighted:(BOOL)highlighted {
    %orig;
    DKInteractionIconState *state = DKIconState(self, NO);
    if (state.naloiaView) [state.naloiaView setPressed:highlighted];
    if (state.insIconView) [state.insIconView setPressed:highlighted];
}

- (void)setSelected:(BOOL)selected {
    %orig;
    DKIconApply(self);
}

- (void)addSubview:(UIView *)view {
    %orig;
    if (!view || [view isKindOfClass:DKNaloiaIconView.class]
        || [view isKindOfClass:DKInstagramIconView.class]
        || [view isKindOfClass:UIVisualEffectView.class]) return;
    NSString *name = NSStringFromClass(view.class);
    if ([name rangeOfString:@"Lottie" options:NSCaseInsensitiveSearch].location != NSNotFound
        || [name rangeOfString:@"LOTAnimation" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        DKIconApply(self);
    }
}

- (void)setImage:(UIImage *)image {
    DKInteractionIconState *state = DKIconBeginWrite(self);
    %orig;
    DKIconEndWrite(self, state);
}

- (void)setImageNameString:(NSString *)name {
    DKInteractionIconState *state = DKIconBeginWrite(self);
    %orig;
    DKIconEndWrite(self, state);
}

%end

// 图片视图的尺寸在容器布局时才排出；新建按钮写图与按钮布局时它还没有尺寸，容器布局后再应用一次。
%hook AWEFeedVideoButtonContainerView

- (void)layoutSubviews {
    %orig;
    UIView *button = self.superview;
    if ([button isKindOfClass:%c(AWEFeedVideoButton)]) DKIconApply((AWEFeedVideoButton *)button);
}

- (void)addSubview:(UIView *)view {
    %orig;
    if (!view || [view isKindOfClass:DKNaloiaIconView.class]
        || [view isKindOfClass:DKInstagramIconView.class]
        || [view isKindOfClass:UIVisualEffectView.class]) return;
    NSString *name = NSStringFromClass(view.class);
    if ([name rangeOfString:@"Lottie" options:NSCaseInsensitiveSearch].location != NSNotFound
        || [name rangeOfString:@"LOTAnimation" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        UIView *button = self.superview;
        if ([button isKindOfClass:%c(AWEFeedVideoButton)]) DKIconApply((AWEFeedVideoButton *)button);
    }
}

%end

// 评论面板真实开启与关闭（含手势下滑关闭，排除半屏切全屏搬家）。
%hook AWECommentContainerViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKNotifyCommentPanelOpen(self);
}

- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    id<UIViewControllerTransitionCoordinator> coord = self.transitionCoordinator;
    if (coord && (coord.initiallyInteractive || coord.isInteractive)) {
        __weak UIViewController *weakSelf = self;
        [coord animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> ctx) {
            UIViewController *strongSelf = weakSelf;
            if (strongSelf && !ctx.isCancelled && !strongSelf.viewIfLoaded.window) {
                DKNotifyCommentPanelClose(strongSelf);
            }
        }];
    } else if (self.isBeingDismissed || self.isMovingFromParentViewController || self.navigationController.isBeingDismissed) {
        DKNotifyCommentPanelClose(self);
    }
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    if (self.viewIfLoaded.window) return;
    DKNotifyCommentPanelClose(self);
}

%end

// 分享面板真实开启与关闭（含手势下滑关闭）。
%hook AWESharePanelContainerViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKNotifySharePanelOpen(self);
}

- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    id<UIViewControllerTransitionCoordinator> coord = self.transitionCoordinator;
    if (coord && (coord.initiallyInteractive || coord.isInteractive)) {
        __weak UIViewController *weakSelf = self;
        [coord animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> ctx) {
            UIViewController *strongSelf = weakSelf;
            if (strongSelf && !ctx.isCancelled && !strongSelf.viewIfLoaded.window) {
                DKNotifySharePanelClose(strongSelf);
            }
        }];
    } else if (self.isBeingDismissed || self.isMovingFromParentViewController || self.navigationController.isBeingDismissed) {
        DKNotifySharePanelClose(self);
    }
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    if (self.viewIfLoaded.window) return;
    DKNotifySharePanelClose(self);
}

%end

// 兜底：若部分版本抖音将 AWESharePanelViewController 挂在其他弹层容器内，同样可靠触发开闭动画。
%hook AWESharePanelViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKNotifySharePanelOpen(self);
}

- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    id<UIViewControllerTransitionCoordinator> coord = self.transitionCoordinator;
    if (coord && (coord.initiallyInteractive || coord.isInteractive)) {
        __weak UIViewController *weakSelf = self;
        [coord animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> ctx) {
            UIViewController *strongSelf = weakSelf;
            if (strongSelf && !ctx.isCancelled && !strongSelf.viewIfLoaded.window) {
                DKNotifySharePanelClose(strongSelf);
            }
        }];
    } else if (self.isBeingDismissed || self.isMovingFromParentViewController || self.navigationController.isBeingDismissed) {
        DKNotifySharePanelClose(self);
    }
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    if (self.viewIfLoaded.window) return;
    DKNotifySharePanelClose(self);
}

%end
