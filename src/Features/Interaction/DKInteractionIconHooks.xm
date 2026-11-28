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
@property (nonatomic, strong) NSHashTable<UIView *> *suppressedLotties;
@property (nonatomic, copy) NSString *lastModelKey;
@property (nonatomic, assign) DKNaloiaIconKind lastKind;
@property (nonatomic, assign) BOOL lastActive;
@property (nonatomic, assign) BOOL hasSyncedState;
@property (nonatomic, assign) BOOL tapTargetAttached;
@property (nonatomic, assign) CFTimeInterval lastMountTime;
@property (nonatomic, assign) NSUInteger depth;
@end

@implementation DKInteractionIconState
@end

@interface DKInteractionNaloiaTapHandler : NSObject
- (void)handleButtonTouchUpInside:(AWEFeedVideoButton *)button;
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

// 提取当前视频模型标识：切视频 / Cell 复用时瞬时切换静态造型，不误播交互动画；同视频状态变化才播动画（含网络失败回滚）。
static NSString *DKIconModelKeyForButton(AWEFeedVideoButton *button) {
    UIViewController *vc = DKPlayInteractionControllerForView(button);
    if (!vc) return nil;
    id model = DKIconSafeValue(vc, @"model")
        ?: DKIconSafeValue(vc, @"awemeModel")
        ?: DKIconSafeValue(vc, @"currentModel");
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
        if ([sub isKindOfClass:DKNaloiaIconView.class] || [sub isKindOfClass:UIVisualEffectView.class]) continue;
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

static void DKIconDetachNaloia(DKInteractionIconState *state) {
    if (state.naloiaView) {
        [state.naloiaView stopAnimationsAndRestoreStatic];
        [state.naloiaView removeFromSuperview];
        state.naloiaView = nil;
    }
    DKIconRestoreSuppressedLotties(state);
    state.hasSyncedState = NO;
    state.lastKind = DKNaloiaIconKindNone;
}

static void DKIconRestore(DKInteractionIconState *state) {
    DKIconDetachNaloia(state);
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
        DKIconRestore(state);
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

    if (!state.tapTargetAttached && (kind == DKNaloiaIconKindComment || kind == DKNaloiaIconKindShare)) {
        if (!gDKTapHandler) gDKTapHandler = [DKInteractionNaloiaTapHandler new];
        [button addTarget:gDKTapHandler
                   action:@selector(handleButtonTouchUpInside:)
         forControlEvents:UIControlEventTouchUpInside];
        state.tapTargetAttached = YES;
    }

    NSString *modelKey = DKIconModelKeyForButton(button);
    CFTimeInterval now = CACurrentMediaTime();
    BOOL sameKind = state.hasSyncedState && state.lastKind == kind;
    BOOL sameModel = modelKey && state.lastModelKey && [modelKey isEqualToString:state.lastModelKey];
    BOOL canAnimate = sameKind && sameModel && button.window != nil && (now - state.lastMountTime) > 0.08;

    if (iconView.kind != kind) {
        [iconView configureKind:kind active:isActive];
    } else if (!sameModel || !sameKind) {
        [iconView setActive:isActive animated:NO];
    } else if (state.lastActive != isActive) {
        [iconView setActive:isActive animated:canAnimate];
    }

    state.lastModelKey = modelKey;
    state.lastKind = kind;
    state.lastActive = isActive;
    state.hasSyncedState = YES;
}

static void DKIconApply(AWEFeedVideoButton *button) {
    if (!NSThread.isMainThread) return;
    DKInteractionIconSlot slot = DKInteractionIconSlotForName(button.imageNameString);
    BOOL inScope = slot != DKInteractionIconUnknown && DKIconButtonInScope(button);
    DKInteractionIconState *state = DKIconState(button, inScope);
    if (!state || state.depth) return;
    if (!inScope) { DKIconRestore(state); return; }

    UIImageView *view = button.buttonImageView;
    if (!view) { DKIconRestore(state); return; }
    if (state.view != view) {
        DKIconRestore(state);
        state.view = view;
        state.nativeImage = view.image;
    } else if (!state.replacement || view.image != state.replacement) {
        state.nativeImage = view.image;
    }

    NSInteger style = DKPrefInteger(DKInteractionIconStyleKey(slot));
    if (style == DKInteractionIconStyleNaloia) {
        DKIconApplyNaloia(button, state, view, slot);
        return;
    }

    DKIconDetachNaloia(state);
    if (style == DKInteractionIconStyleNative) {
        DKIconRestore(state);
        return;
    }
    CGFloat scale = button.window.screen.scale ?: UIScreen.mainScreen.scale;
    UIImage *image = DKInteractionIconImage(slot, style, view.bounds.size, scale, [button.imageNameString containsString:@"_4_light"]);
    if (!image) { DKIconRestore(state); return; }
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

@implementation DKInteractionNaloiaTapHandler

- (void)handleButtonTouchUpInside:(AWEFeedVideoButton *)button {
    DKInteractionIconState *state = DKIconState(button, NO);
    DKNaloiaIconView *iconView = state.naloiaView;
    if (!iconView) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (iconView.kind == DKNaloiaIconKindComment) {
        gDKLastCommentButton = button;
        gDKLastCommentOpenTime = now;
        [iconView playPanelOpenAnimation];
    } else if (iconView.kind == DKNaloiaIconKindShare) {
        gDKLastShareButton = button;
        gDKLastShareOpenTime = now;
        [iconView playPanelOpenAnimation];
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
            @"naloia": @(state.naloiaView != nil), @"in_scope": @(inScope),
            @"fallback": fallback, @"view_size": NSStringFromCGSize(size),
            @"naloia_size": NSStringFromCGSize(state.naloiaView ? state.naloiaView.bounds.size : CGSizeZero),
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
        if (!self.window) [state.naloiaView stopAnimationsAndRestoreStatic];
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
    if (coord) {
        __weak UIViewController *weakSelf = self;
        [coord animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> ctx) {
            UIViewController *strongSelf = weakSelf;
            if (strongSelf && !ctx.isCancelled && !strongSelf.viewIfLoaded.window) {
                DKNotifyCommentPanelClose(strongSelf);
            }
        }];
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
    if (coord) {
        __weak UIViewController *weakSelf = self;
        [coord animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> ctx) {
            UIViewController *strongSelf = weakSelf;
            if (strongSelf && !ctx.isCancelled && !strongSelf.viewIfLoaded.window) {
                DKNotifySharePanelClose(strongSelf);
            }
        }];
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
    if (coord) {
        __weak UIViewController *weakSelf = self;
        [coord animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> ctx) {
            UIViewController *strongSelf = weakSelf;
            if (strongSelf && !ctx.isCancelled && !strongSelf.viewIfLoaded.window) {
                DKNotifySharePanelClose(strongSelf);
            }
        }];
    }
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    if (self.viewIfLoaded.window) return;
    DKNotifySharePanelClose(self);
}

%end
