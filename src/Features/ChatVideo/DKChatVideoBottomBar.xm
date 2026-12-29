//
//  DKChatVideoBottomBar.xm
//  功能：作品详情页底栏移除（好友页 / 搜索页 / 用户作品页统一），
//        以及全屏开启时底栏背景透明化，让视频与原生背景透出来。
//
//  好友页固定底栏走抖音自身的状态接口；搜索页 / 用户作品页的评论输入栏是另一套，
//  其显隐由 DKCommentBottomBar 统一接管（同一视图两处各记基线会互相污染），
//  本文件只负责背景和材质，保留原生输入框与按钮。
//

#import "DouyinHeaders.h"
#import "DKVideoFullscreen.h"
#import "DKVideoFeedTable.h"
#import "DKProgressOffset.h"
#import "DKChatGlassStore.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKViewAdjust.h"
#import "DKUtils.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import <objc/runtime.h>
#import <math.h>

static char kBarOrigBGKey;   // 底栏原始背景色缓存，便于关闭时还原
static char kBarOrigOpaqueKey;

// 结构签名容差：覆盖 @3x 像素对齐误差。
static const CGFloat kDKBarTolerance = 0.5;

static BOOL DKShouldHideDetailBottomBar(void) {
    return DKPrefBool(DKKeyDetailHideBottomBar);
}

static AWEAwemeIMDetailTableViewController *DKFindIMDetailController(UIViewController *vc) {
    static Class imDetailCls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        imDetailCls = NSClassFromString(@"AWEAwemeIMDetailTableViewController");
    });
    for (int i = 0; vc && i < 10; i++) {
        if (imDetailCls && [vc isKindOfClass:imDetailCls]) return (AWEAwemeIMDetailTableViewController *)vc;
        vc = vc.parentViewController;
    }
    return nil;
}

static void DKApplyBarBackground(UIView *view, BOOL clear) {
    if (!view) return;
    id orig = objc_getAssociatedObject(view, &kBarOrigBGKey);

    if (clear) {
        if (!orig) {
            objc_setAssociatedObject(view, &kBarOrigBGKey,
                                     view.backgroundColor ?: (id)[NSNull null],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kBarOrigOpaqueKey,
                                     @(view.opaque),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (![view.backgroundColor isEqual:[UIColor clearColor]]) {
            view.backgroundColor = [UIColor clearColor];
        }
        if (view.opaque) view.opaque = NO;
        return;
    }

    if (orig) {
        view.backgroundColor = (orig == [NSNull null]) ? nil : (UIColor *)orig;
        NSNumber *opaque = objc_getAssociatedObject(view, &kBarOrigOpaqueKey);
        if (opaque) view.opaque = opaque.boolValue;
        objc_setAssociatedObject(view, &kBarOrigBGKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kBarOrigOpaqueKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

#pragma mark - 底栏移除

static void DKApplyDetailBarTransparency(AWECommentInputBackgroundView *bar);
static NSHashTable<AWECommentInputBackgroundView *> *gDetailInputs;

%hook AWEAwemeDetailTableViewController

- (void)viewIsAppearing:(BOOL)animated {
    %orig;
    // Search origin may not be on the navigation stack at didMoveToWindow.
    for (UIView *view in self.tableView.superview.subviews) {
        if ([view isKindOfClass:%c(AWECommentInputBackgroundView)])
            DKApplyDetailBarTransparency((AWECommentInputBackgroundView *)view);
    }
    for (AWECommentInputBackgroundView *bar in gDetailInputs.allObjects) {
        if (bar.window && [bar isDescendantOfView:self.viewIfLoaded]) {
            DKApplyDetailBarTransparency(bar);
        }
    }
}

- (BOOL)canShowFixedBottomBar {
    if (DKShouldHideDetailBottomBar()) return NO;
    return %orig;
}

- (void)setBottomBarHidden:(BOOL)hidden {
    if (DKShouldHideDetailBottomBar()) hidden = YES;
    %orig(hidden);
}

%end

%hook AWEAwemeIMDetailTableViewController

- (void)setBottomBarHidden:(BOOL)hidden {
    if (DKShouldHideDetailBottomBar()) hidden = YES;
    %orig(hidden);
}

%end

// 协调器挂载私信快捷回复栏时不经过 setBottomBarHidden:，更新完成后经同一入口隐藏；
// 之后的原生显隐请求由详情控制器的 setBottomBarHidden: 统一改写为隐藏。
%hook AWEAwemeDetailBottomBarCoordinator

- (void)updateBottomBarWithAweme:(id)aweme updateTiming:(long long)timing {
    %orig;
    if (DKShouldHideDetailBottomBar()
        && [self.activeBottomBarController isKindOfClass:%c(AWEImBottomInputViewBarController)]) {
        [self setBottomBarHidden:YES];
    }
}

%end

#pragma mark - 好友页快捷回复栏

%hook AWEIMFeedVideoQuickReplayInputViewController

- (void)viewDidLayoutSubviews {
    %orig;

    BOOL clear = DKVideoFullscreenOn() || DKShouldHideDetailBottomBar();
    DKApplyBarBackground(self.view, clear);

    if (DKShouldHideDetailBottomBar()) {
        AWEAwemeIMDetailTableViewController *detail = DKFindIMDetailController(self);
        if (detail) [detail setBottomBarHidden:YES];
    }
}

%end

#pragma mark - 搜索页评论输入栏（仅背景，显隐归 DKCommentBottomBar 统一接管）

static BOOL DKColorIsOpaque(UIColor *color) {
    return color && CGColorGetAlpha(color.CGColor) >= 0.98;
}

static BOOL DKViewFillsSuperview(UIView *view) {
    UIView *parent = view.superview;
    if (!parent) return NO;

    CGRect frame = view.frame;
    CGRect bounds = parent.bounds;
    return fabs(CGRectGetMinX(frame) - CGRectGetMinX(bounds)) <= kDKBarTolerance
        && fabs(CGRectGetMinY(frame) - CGRectGetMinY(bounds)) <= kDKBarTolerance
        && fabs(CGRectGetWidth(frame) - CGRectGetWidth(bounds)) <= kDKBarTolerance
        && fabs(CGRectGetHeight(frame) - CGRectGetHeight(bounds)) <= kDKBarTolerance;
}

// 不透明底色画在容器内层的普通 UIView 上，背景视图自身是透明的。
// 已接管的视图背景已被清空、认不出签名，故优先按标记复用。
static UIView *DKBarFillView(UIView *root, NSUInteger depth) {
    for (UIView *subview in root.subviews) {
        if (objc_getAssociatedObject(subview, &kBarOrigBGKey)) return subview;
        if (!subview.hidden
            && object_getClass(subview) == [UIView class]
            && DKViewFillsSuperview(subview)
            && DKColorIsOpaque(subview.backgroundColor)) {
            return subview;
        }
        if (depth > 0) {
            UIView *match = DKBarFillView(subview, depth - 1);
            if (match) return match;
        }
    }
    return nil;
}

// 协调器刷新主题时还会重新设置整行底板，搜索结果的透明模式同样需要清理。
static void DKSyncDetailBarSurface(AWEAwemeDetailBottomBarCoordinator *coordinator, BOOL clear) {
    if ([coordinator respondsToSelector:@selector(bottomBarBackgroundView)]) {
        DKApplyBarBackground(coordinator.bottomBarBackgroundView, clear);
    }
    if ([coordinator respondsToSelector:@selector(awe_basicFrameFillBackgroundView)]) {
        DKApplyBarBackground([coordinator awe_basicFrameFillBackgroundView], clear);
    }
}

static char kSearchInputGlassKey;
static char kDetailPlateKey;
static char kSearchInputFrameKey;
static const CGFloat kSearchGlassInset = 14.0;

// The Swift row spans the screen. Its placeholder and text view overlap,
// and the three trailing buttons share one stack. Keep the buttons full size.
static void DKLayoutSearchInputContents(UIView *middle, BOOL floating) {
    static Class textClass = NSClassFromString(@"AWECommentInputViewSwiftImpl.CommentInputTextView");
    CGFloat width = CGRectGetWidth(middle.bounds);
    CGFloat edge = kSearchGlassInset + 16.0;
    for (UIView *child in middle.subviews) {
        BOOL text = [child isKindOfClass:UILabel.class] || [child isKindOfClass:textClass];
        if (!text && ![child isKindOfClass:%c(AWEElementStackView)]) continue;
        NSArray<NSValue *> *saved = objc_getAssociatedObject(child, &kSearchInputFrameKey);
        CGRect current = child.frame;
        CGRect native = saved && CGRectEqualToRect(current, saved.lastObject.CGRectValue)
            ? saved.firstObject.CGRectValue : current;
        CGRect target = native;
        if (floating && !CGRectIsEmpty(native)) {
            if (text) {
                CGFloat shift = MAX(0, edge - CGRectGetMinX(native));
                if (CGRectGetWidth(native) > 2 * shift) target = CGRectInset(native, shift, 0);
            } else if (CGRectGetMidX(native) > width * 0.5) {
                target.origin.x -= MAX(0, CGRectGetMaxX(native) - (width - edge));
            }
        }
        if (CGRectEqualToRect(target, native)) {
            if (saved) objc_setAssociatedObject(child, &kSearchInputFrameKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else if (!CGRectEqualToRect(current, target)) {
            objc_setAssociatedObject(child, &kSearchInputFrameKey,
                @[[NSValue valueWithCGRect:native], [NSValue valueWithCGRect:target]], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!CGRectEqualToRect(current, target)) child.frame = target;
    }
}

static void DKApplyDetailBarTransparency(AWECommentInputBackgroundView *bar) {
    if (!bar.window) {
        UIView *glass = objc_getAssociatedObject(bar, &kSearchInputGlassKey);
        for (UIView *row in glass.superview.subviews) {
            if ([row isKindOfClass:NSClassFromString(@"AWECommentInputViewSwiftImpl.CommentInputViewMiddleContainer")])
                DKLayoutSearchInputContents(row, NO);
        }
        [glass removeFromSuperview];
        objc_setAssociatedObject(bar, &kSearchInputGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    AWEAwemeDetailTableViewController *owner = nil;
    for (UIResponder *r = bar.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:%c(AWEAwemeDetailTableViewController)]) {
            owner = (AWEAwemeDetailTableViewController *)r;
            break;
        }
    }
    UITableView *table = owner.tableView;
    BOOL searchViewport = table && DKVideoSearchViewportActive(table);
    BOOL search = searchViewport || (table && DKVideoUsesNativeSearchGeometry(table, owner));
    // The same Swift row also hosts direct replies outside search.
    NSInteger mode = search ? DKPrefInteger(DKKeySearchVideoInputStyle)
        : (table && DKPrefBool(DKKeyCommentGlass) ? 1 : 0);
    BOOL clear = DKVideoFullscreenOn() || searchViewport || mode != 0;
    UIView *fill = DKBarFillView(bar, 1);
    if (fill) DKApplyBarBackground(fill, clear);
    DKApplyBarBackground(bar, clear);
    if ([owner respondsToSelector:@selector(bottomBarCoordinator)]) {
        DKSyncDetailBarSurface(owner.bottomBarCoordinator, clear);
    }
    if (clear && search && table) {
        DKVideoPageChromeSyncSearchBackdrops(table);
    }
    // The editing composer and keyboard have a different layout.
    // On Douyin 40.4 the bar sits inside each cell's full-height root view (402x874)
    // rather than table.superview, so converting to table.superview shifts with contentOffset.
    UIView *tableHost = table.superview;
    UIView *barHost = bar.superview;
    CGFloat fullHostH = CGRectGetHeight(tableHost.bounds);
    BOOL cellHostedFullHeight = (barHost && tableHost && fullHostH > 200.0
        && fabs(CGRectGetHeight(barHost.bounds) - fullHostH) <= 1.5);
    CGRect rectInHost = CGRectZero;
    if (tableHost) {
        rectInHost = cellHostedFullHeight ? bar.frame : [bar convertRect:bar.bounds toView:tableHost];
    }
    BOOL resting = (search || mode != 0) && !DKShouldHideDetailBottomBar()
        && CGRectGetHeight(rectInHost) > 0 && CGRectGetHeight(rectInHost) < 120
        && fabs(CGRectGetMaxY(rectInHost) - fullHostH) < 1.5;
    if (resting && search) DKVideoPrepareSearchViewport(table, rectInHost);

    DKChatGlassView *glass = objc_getAssociatedObject(bar, &kSearchInputGlassKey);
    UIView *middle = nil;
    static Class middleClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        middleClass = NSClassFromString(@"AWECommentInputViewSwiftImpl.CommentInputViewMiddleContainer");
    });
    for (UIView *container in bar.subviews) {
        for (UIView *row in container.subviews) {
            if ([row isKindOfClass:middleClass]) { middle = row; break; }
        }
        if (middle) break;
    }
    // 40.4 在文字和工具按钮的下面还放有一块整宽底板和一根分隔线。
    // 只处理常驻栏的装饰，编辑态、按钮和键盘容器沿用原生布局。
    for (UIView *decoration in middle.subviews) {
        if (object_getClass(decoration) != UIView.class) continue;
        CGRect frame = decoration.frame;
        CGFloat height = CGRectGetHeight(frame);
        BOOL fullWidth = fabs(CGRectGetWidth(frame) - CGRectGetWidth(middle.bounds)) <= kDKBarTolerance
            && fabs(CGRectGetMinX(frame)) <= kDKBarTolerance;
        BOOL divider = height > 0 && height <= 1 && fabs(CGRectGetMaxY(frame) - CGRectGetHeight(middle.bounds)) <= 1;
        BOOL plate = height >= 24 && height <= CGRectGetHeight(middle.bounds)
            && fabs(CGRectGetMidY(frame) - CGRectGetMidY(middle.bounds)) <= kDKBarTolerance;
        BOOL managed = objc_getAssociatedObject(decoration, &kDetailPlateKey) != nil;
        // A theme reload can repaint the native 40pt plate after layout.
        // Suppress just its drawing, including translucent white and layer fills.
        BOOL decorationOnly = !decoration.subviews.count && (fullWidth ||
            (mode && CGRectGetWidth(frame) >= CGRectGetWidth(middle.bounds) * 0.8
             && fabs(CGRectGetMidX(frame) - CGRectGetMidX(middle.bounds)) <= 1));
        BOOL suppress = resting && decorationOnly && (divider || plate);
        if (suppress || managed) {
            DKApplyBarBackground(decoration, suppress);
            DKAdjustFade(decoration, suppress ? 0 : 1, decoration.bounds.size);
            if (suppress != managed) objc_setAssociatedObject(decoration, &kDetailPlateKey,
                suppress ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    BOOL visible = resting && (mode == 1 || mode == 2) && middle && !middle.hidden && CGRectGetWidth(middle.bounds) > 2 * kSearchGlassInset
        && CGRectGetHeight(middle.bounds) > 8 && CGRectGetHeight(middle.superview.bounds) < 120
        && CGRectGetMaxY(middle.frame) <= CGRectGetHeight(bar.bounds) + kDKBarTolerance;
    if (visible || glass) DKLayoutSearchInputContents(middle, visible);
    if (glass && (!visible || glass.tag != mode)) {
        [glass removeFromSuperview];
        objc_setAssociatedObject(bar, &kSearchInputGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        glass = nil;
        DKProgressOffsetScheduleDetailRefresh();
    }
    if (!visible) return;
    CGRect rect = CGRectInset(middle.frame, kSearchGlassInset, 4.0);
    BOOL glassChanged = NO;
    if (!glass) {
        glass = [[DKChatGlassView alloc] initWithFrame:rect];
        glass.tag = mode;
        glass.userInteractionEnabled = NO;
        glass.accessibilityElementsHidden = YES;
        glass.clipsToBounds = YES;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        objc_setAssociatedObject(bar, &kSearchInputGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        glassChanged = YES;
    }
    // Attach a sized view first. The host can reset effects during insertion
    // and theme reload. Only applyEffect: controls this view's material.
    if (!CGRectEqualToRect(glass.frame, rect)) {
        glass.frame = rect;
        glassChanged = YES;
    }
    CGFloat radius = CGRectGetHeight(rect) * 0.5;
    if (glass.layer.cornerRadius != radius) {
        glass.layer.cornerRadius = radius;
        if (@available(iOS 26.0, *)) {
            if (mode == 1) glass.cornerConfiguration = [UICornerConfiguration configurationWithUniformRadius:
                [UICornerRadius fixedRadius:radius]];
        }
    }
    UIView *host = middle.superview;
    if (glass.superview != host || [host.subviews indexOfObjectIdenticalTo:glass] + 1 != [host.subviews indexOfObjectIdenticalTo:middle]) {
        [host insertSubview:glass belowSubview:middle];
        glassChanged = YES;
    }
    if (glassChanged) DKProgressOffsetScheduleDetailRefresh();

    static char kSearchInputStyleSigKey;
    static NSHashTable<UIWindowScene *> *sObservedScenes;
    if (@available(iOS 17.0, *)) {
        UIWindowScene *scene = bar.window.windowScene;
        if (scene) {
            if (!sObservedScenes) sObservedScenes = [NSHashTable weakObjectsHashTable];
            if (![sObservedScenes containsObject:scene]) {
                [sObservedScenes addObject:scene];
                [scene registerForTraitChanges:@[ UITraitUserInterfaceStyle.class ]
                                   withHandler:^(__unused UIWindowScene *changed, __unused UITraitCollection *prev) {
                    for (AWECommentInputBackgroundView *b in gDetailInputs.allObjects) {
                        if (b.window.windowScene == changed) DKApplyDetailBarTransparency(b);
                    }
                }];
            }
        }
    }

    BOOL dark = (DKInsPageInterfaceStyle(bar) == UIUserInterfaceStyleDark);
    UIUserInterfaceStyle targetStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    if (glass.overrideUserInterfaceStyle != targetStyle) {
        glass.overrideUserInterfaceStyle = targetStyle;
    }
    NSInteger wantSig = (mode * 4) | (dark ? 1 : 0);
    NSNumber *appliedSig = objc_getAssociatedObject(glass, &kSearchInputStyleSigKey);
    if (!glass.effect || !appliedSig || appliedSig.integerValue != wantSig) {
        objc_setAssociatedObject(glass, &kSearchInputStyleSigKey, @(wantSig), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIVisualEffect *effect = nil;
        if (@available(iOS 26.0, *)) {
            if (mode == 1) {
                UIGlassEffect *liquid = [UIGlassEffect effectWithStyle:UIGlassEffectStyleClear];
                // 暗色模式下必须施加暗色玻璃染色，避免在高亮视频帧上泛白；浅色模式保持 nil（无底色通透液态玻璃）
                liquid.tintColor = dark ? DKGlassTintForStyle(UIUserInterfaceStyleDark) : nil;
                liquid.interactive = YES;
                effect = liquid;
            }
        }
        if (!effect) {
            effect = [UIBlurEffect effectWithStyle:dark
                ? UIBlurEffectStyleSystemThinMaterialDark
                : UIBlurEffectStyleSystemThinMaterialLight];
        }
        [UIView performWithoutAnimation:^{ [glass applyEffect:effect]; }];
    }
}

// The Swift row can acquire its final size after its background's layout.
@interface DKSearchInputMiddle : UIView
@end
%group DKSearchInputMiddleHooks
%hook DKSearchInputMiddle
- (void)layoutSubviews {
    %orig;
    UIView *row = (UIView *)self;
    UIView *bar = row.superview.superview;
    if (row.window && [bar isKindOfClass:%c(AWECommentInputBackgroundView)]) {
        DKApplyDetailBarTransparency((AWECommentInputBackgroundView *)bar);
    }
}
%end
%end

%hook AWECommentInputBackgroundView
- (void)didMoveToWindow {
    %orig;
    if (self.window) [gDetailInputs addObject:self];
    DKApplyDetailBarTransparency(self);
}

- (void)layoutSubviews {
    %orig;
    DKApplyDetailBarTransparency(self);
}
%end

#pragma mark - 协调器整块底色

%group DKDetailBarFillBackgroundHook

%hook AWEAwemeDetailBottomBarCoordinator

- (void)updateBottomBarBackgroundViewWithBottomBarView:(UIView *)bottomBarView {
    %orig;
    UITableView *table = (UITableView *)DKFeedTableForView(bottomBarView);
    BOOL search = [bottomBarView isKindOfClass:%c(AWECommentInputBackgroundView)]
        && DKVideoUsesNativeSearchGeometry(bottomBarView, nil);
    NSInteger searchMode = search ? DKPrefInteger(DKKeySearchVideoInputStyle) : 0;
    BOOL shouldClear = DKVideoFullscreenOn() || (table && DKVideoSearchViewportActive(table))
        || (search && searchMode != 0)
        || (!search && [bottomBarView isKindOfClass:%c(AWECommentInputBackgroundView)] && DKPrefBool(DKKeyCommentGlass));
    DKSyncDetailBarSurface(self, shouldClear);
    if (shouldClear && search && table) DKVideoPageChromeSyncSearchBackdrops(table);
    if ([bottomBarView isKindOfClass:%c(AWECommentInputBackgroundView)]) [bottomBarView setNeedsLayout];
}

%end

%end

#pragma mark - 设置项注册

%ctor {
    gDetailInputs = [NSHashTable weakObjectsHashTable];
    %init;
    Class middleClass = NSClassFromString(@"AWECommentInputViewSwiftImpl.CommentInputViewMiddleContainer");
    if (middleClass) {
        %init(DKSearchInputMiddleHooks, DKSearchInputMiddle = middleClass);
    }
    Class coordinatorClass = NSClassFromString(@"AWEAwemeDetailBottomBarCoordinator");
    if (class_getInstanceMethod(coordinatorClass, @selector(updateBottomBarBackgroundViewWithBottomBarView:))
        && class_getInstanceMethod(coordinatorClass, @selector(bottomBarBackgroundView))) {
        %init(DKDetailBarFillBackgroundHook);
    }

    DKSettingsRegister(DKKeySearchVideoInputStyle, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeySearchVideoInputStyle, @"搜索视频底部输入框",
            @[ @"透明", @"悬浮液态玻璃", @"悬浮模糊玻璃" ]);
        DKSettingsOnChange(item, ^{
            DKVideoFeedTableRefresh();
            for (AWECommentInputBackgroundView *bar in gDetailInputs.allObjects) [bar setNeedsLayout];
        });
        return DKSettingsWithInfo(item, @"仅用于从搜索结果打开的视频。悬浮模式下画面延伸到输入栏下方，无需开启视频全屏。默认透明，保留原生评论、图片、@ 和表情入口。iOS 26 以下液态玻璃使用模糊效果。");
    });
    DKSettingsRegister(DKKeyDetailHideBottomBar, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyDetailHideBottomBar, @"作品详情页底栏移除",
                            @"好友页、搜索页、用户作品页统一隐藏底部输入栏并禁止点击");
    });
}
