//
//  DKTopChannelCapsule.m
//  DYKiller
//
//  选中块的位置统一由「锚点」决定：频道内容坐标里的一个 x，选中块宽度按锚点两侧频道的宽度插值。
//  点按使用原生提交的频道，分页滑动使用选中线，长按拖选使用手指位置。
//

#import "DKTopChannelCapsule.h"

#import "DKGlassFlexView.h"
#import "DKUtils.h"
#import "DKVideoStyleSurface.h"
#import "DKViewAdjust.h"
#import "DouyinHeaders.h"

#import <math.h>
#import <objc/runtime.h>

// 须短于原生长按的 0.4 s：拖选先开始，原生排序面板由 Hook 拦下。
static const NSTimeInterval kDKDragPressDuration = 0.3;
static const CGFloat kDKDragEdgeZone = 40.0;
static const CGFloat kDKPillMinVisibleWidth = 12.0;
// 选中块比胶囊暗：底栏透镜在玻璃上挖空、露出背后原始画面，这两档黑色染色在深色页与浅色页最接近其观感。
static const CGFloat kDKPillTintOnDark = 0.5;
static const CGFloat kDKPillTintOnLight = 0.1;
static const CGFloat kDKArrowIconSize = 13.0;
static const CGFloat kDKArrowIconInkWhite = 0.09;
static const NSTimeInterval kDKMaterialAnimation = 0.2;

typedef NS_ENUM(NSInteger, DKTopChannelTouchMode) {
    DKTopChannelTouchIdle = 0,
    DKTopChannelTouchDragging,
};

static BOOL gDKTopChannelDragging = NO;
static char kDKGlassMaterialKey;
static char kDKGlassMatteBackdropKey;
static char kDKGlassPinkMistOverlayKey;
static char kDKGlassSakuraPillKey;
static char kDKArrowCircleKey;
static char kDKTabOrigColorKey;
static char kDKTabDarkAppliedKey;

BOOL DKTopChannelArrowContainsPoint(UIView *arrow, CGPoint point, BOOL *handled) {
    UIView *circle = objc_getAssociatedObject(arrow, &kDKArrowCircleKey);
    *handled = circle != nil;
    return CGRectContainsPoint(circle.frame, point);
}

API_AVAILABLE(ios(26.0))
static UIGlassEffect *DKTopBarGlassMakeEffect(DKTopBarGlassMaterial material, UIColor *tint, BOOL interactive) {
    BOOL useClear = material.clear || material.pinkMist || material.tintlessLight;
    UIGlassEffect *effect = [UIGlassEffect effectWithStyle:
        useClear ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
    effect.tintColor = tint;
    effect.interactive = interactive;
    return effect;
}

static void DKTopBarSyncMatteBackdrop(UIVisualEffectView *glass, BOOL enabled) {
    if (!glass) return;
    UIView *content = glass.contentView;
    DKVideoMatteBackdropView *matte = objc_getAssociatedObject(glass, &kDKGlassMatteBackdropKey);
    if (enabled) {
        if (!matte) {
            matte = [[DKVideoMatteBackdropView alloc] initWithFrame:content.bounds];
            matte.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            objc_setAssociatedObject(glass, &kDKGlassMatteBackdropKey, matte, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (matte.superview != content) [content insertSubview:matte atIndex:0];
        if (!CGRectEqualToRect(matte.frame, content.bounds)) matte.frame = content.bounds;
    } else if (matte) {
        [matte removeFromSuperview];
        objc_setAssociatedObject(glass, &kDKGlassMatteBackdropKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKTopBarSyncPinkMistOverlay(UIVisualEffectView *glass, BOOL enabled, BOOL lightBackdrop) {
    if (!glass) return;
    UIView *content = glass.contentView;
    DKVideoPinkMistGlassView *overlay = objc_getAssociatedObject(glass, &kDKGlassPinkMistOverlayKey);
    if (enabled) {
        if (!overlay) {
            overlay = [[DKVideoPinkMistGlassView alloc] initWithFrame:content.bounds];
            overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            objc_setAssociatedObject(glass, &kDKGlassPinkMistOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        overlay.lightBackdrop = lightBackdrop;
        if (overlay.superview != content) [content insertSubview:overlay atIndex:0];
        if (!CGRectEqualToRect(overlay.frame, content.bounds)) overlay.frame = content.bounds;
    } else if (overlay) {
        [overlay removeFromSuperview];
        objc_setAssociatedObject(glass, &kDKGlassPinkMistOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKTopBarSyncSakuraPill(UIVisualEffectView *pill, BOOL enabled, BOOL lightBackdrop, BOOL translucentGlass) {
    if (!pill) return;
    UIView *content = pill.contentView;
    DKVideoSelectedPillView *sakura = objc_getAssociatedObject(pill, &kDKGlassSakuraPillKey);
    if (enabled) {
        if (!sakura) {
            sakura = [[DKVideoSelectedPillView alloc] initWithFrame:content.bounds];
            sakura.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            objc_setAssociatedObject(pill, &kDKGlassSakuraPillKey, sakura, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        sakura.lightBackdrop = lightBackdrop;
        sakura.translucentGlass = translucentGlass;
        if (sakura.superview != content) [content insertSubview:sakura atIndex:0];
        if (!CGRectEqualToRect(sakura.frame, content.bounds)) sakura.frame = content.bounds;
    } else if (sakura) {
        [sakura removeFromSuperview];
        objc_setAssociatedObject(pill, &kDKGlassSakuraPillKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

void DKTopBarGlassApplyMaterial(UIVisualEffectView *glass, DKTopBarGlassMaterial material, UIColor *tint,
                                BOOL interactive) {
    BOOL wantPinkOverlay = material.pinkMist && (tint == nil);
    NSInteger signature = (material.clear ? 1 : 0)
        | (material.lightContent ? 2 : 0)
        | (material.matte ? 4 : 0)
        | (material.pinkMist ? 8 : 0)
        | (tint != nil ? 16 : 0)
        | (material.sakuraPill ? 32 : 0)
        | (material.tintlessLight ? 64 : 0)
        | (material.forceDarkInk ? 128 : 0)
        | (material.forceLightInk ? 256 : 0);
    NSNumber *installed = objc_getAssociatedObject(glass, &kDKGlassMaterialKey);
    if (installed && installed.integerValue == signature) {
        if (material.matte) DKTopBarSyncMatteBackdrop(glass, YES);
        else if (wantPinkOverlay) DKTopBarSyncPinkMistOverlay(glass, YES, material.lightContent);
        return;
    }
    objc_setAssociatedObject(glass, &kDKGlassMaterialKey, @(signature), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (material.matte) {
        glass.effect = nil;
        DKTopBarSyncPinkMistOverlay(glass, NO, NO);
        DKTopBarSyncMatteBackdrop(glass, YES);
        return;
    }
    DKTopBarSyncMatteBackdrop(glass, NO);
    DKTopBarSyncPinkMistOverlay(glass, wantPinkOverlay, material.lightContent);

    // Clear 与粉雾玻璃对 overrideUserInterfaceStyle 不敏感，靠染色；Regular 靠外观。
    // 系统浅色模式下无底色清透液态玻璃始终不叠加黑色染色并采用 Light 外观。
    UIColor *resolved = tint;
    if (!resolved) {
        if (material.pinkMist) {
            resolved = DKVideoPinkMistGlassTintColor(material.lightContent);
        } else if (material.tintlessLight) {
            resolved = nil;
        } else if (material.clear && !material.lightContent) {
            resolved = DKGlassTintForStyle(UIUserInterfaceStyleDark);
        }
    }
    UIUserInterfaceStyle targetStyle = (material.lightContent || material.tintlessLight)
        ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
    void (^changes)(void) = ^{
        glass.overrideUserInterfaceStyle = targetStyle;
        glass.effect = DKTopBarGlassMakeEffect(material, resolved, interactive);
    };
    if (installed) {
        [UIView animateWithDuration:kDKMaterialAnimation animations:changes];
    } else {
        changes();
    }
}

UIVisualEffectView *DKTopBarGlassMakeView(UIView *touchSource) {
    DKGlassFlexView *glass = [[DKGlassFlexView alloc] initWithEffect:nil];
    glass.flexSourceView = touchSource;
    glass.userInteractionEnabled = NO;
    glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
    return glass;
}

@interface DKTopChannelCapsule () <UIGestureRecognizerDelegate>
@end

@implementation DKTopChannelCapsule {
    __weak AWEFeedMultiTabSegmentedControl *_control;
    UIVisualEffectView *_capsule;
    UIVisualEffectView *_pill;
    UIVisualEffectView *_arrowCircle;
    UIImageView *_arrowIcon;
    UILongPressGestureRecognizer *_dragGesture;
    BOOL _originalDelaysContentTouches;
    BOOL _appliedMatteInk;
    NSInteger _selectedAnchorIndex;
    UISelectionFeedbackGenerator *_dragFeedback;
    DKTopChannelTouchMode _mode;
    CGFloat _pillHeight;
    CGFloat _anchorX;
    NSInteger _hoverIndex;
    DKTopBarGlassMaterial _material;
    CGRect _capsuleBaseFrame;
    CGFloat _refreshTipProgress;
    CGFloat _refreshTipWidth;
}

+ (BOOL)dragging {
    return gDKTopChannelDragging;
}

- (instancetype)initWithControl:(AWEFeedMultiTabSegmentedControl *)control {
    if ((self = [super init])) {
        _control = control;
        _hoverIndex = NSNotFound;
        _selectedAnchorIndex = NSNotFound;
        _capsule = DKTopBarGlassMakeView(nil);
        _pill = DKTopBarGlassMakeView(control.multiTabSegmentedControlScollWrapperView);
        [control insertSubview:_capsule atIndex:0];
        [control insertSubview:_pill atIndex:1];

        _dragGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleDrag:)];
        _dragGesture.minimumPressDuration = kDKDragPressDuration;
        _dragGesture.cancelsTouchesInView = NO;
        _dragGesture.delaysTouchesBegan = NO;
        _dragGesture.delaysTouchesEnded = NO;
        _dragGesture.delegate = self;
        UIScrollView *scrollView = control.multiTabSegmentedControlScollWrapperView;
        _originalDelaysContentTouches = scrollView.delaysContentTouches;
        scrollView.delaysContentTouches = NO;
        [scrollView addGestureRecognizer:_dragGesture];
    }
    return self;
}

- (UIView *)capsuleView {
    return _capsule;
}

- (UIView *)pillView {
    return _pill;
}

- (CGFloat)refreshTipProgress {
    return _refreshTipProgress;
}

- (void)syncChannelLabelInk {
    NSInteger wantMode = (_material.matte || _material.forceDarkInk) ? 1 : (_material.forceLightInk ? 2 : 0);
    if (wantMode == 0 && !_appliedMatteInk) return;
    _appliedMatteInk = (wantMode != 0);
    NSArray<UIView *> *items = [self items];
    NSInteger activeIdx = _mode == DKTopChannelTouchIdle ? (NSInteger)_control.selectedIndex : _hoverIndex;
    [items enumerateObjectsUsingBlock:^(UIView *item, NSUInteger idx, __unused BOOL *stop) {
        BOOL selected = ((NSInteger)idx == activeIdx);
        NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:item];
        while (stack.count > 0) {
            UIView *v = stack.lastObject;
            [stack removeLastObject];
            if ([v isKindOfClass:UILabel.class]) {
                UILabel *label = (UILabel *)v;
                BOOL applied = [objc_getAssociatedObject(label, &kDKTabDarkAppliedKey) boolValue];
                if (wantMode != 0) {
                    if (!applied) {
                        objc_setAssociatedObject(label, &kDKTabOrigColorKey, label.textColor ?: NSNull.null,
                                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        objc_setAssociatedObject(label, &kDKTabDarkAppliedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    UIColor *ink = (wantMode == 1)
                        ? DKVideoMatteInkColor(selected)
                        : [UIColor colorWithWhite:1.0 alpha:(selected ? 1.0 : 0.65)];
                    if (![label.textColor isEqual:ink]) label.textColor = ink;
                } else if (applied) {
                    id orig = objc_getAssociatedObject(label, &kDKTabOrigColorKey);
                    if ([orig isKindOfClass:UIColor.class]) label.textColor = orig;
                    objc_setAssociatedObject(label, &kDKTabOrigColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(label, &kDKTabDarkAppliedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
            } else {
                for (UIView *sub in v.subviews) [stack addObject:sub];
            }
        }
    }];
}

- (void)invalidate {
    AWEFeedMultiTabSegmentedControl *control = _control;
    _material.matte = NO;
    _material.forceDarkInk = NO;
    _material.forceLightInk = NO;
    [self syncChannelLabelInk];
    ((UIScrollView *)_dragGesture.view).delaysContentTouches = _originalDelaysContentTouches;
    [_dragGesture.view removeGestureRecognizer:_dragGesture];
    [_capsule removeFromSuperview];
    [_pill removeFromSuperview];
    [_arrowCircle removeFromSuperview];
    [_arrowIcon removeFromSuperview];
    control.multiTabSegmentedControlScollWrapperView.superview.alpha = 1.0;
    AWEMultiTabNavigationArrowView *arrow = control.rightNavigationArrowView;
    if (arrow) objc_setAssociatedObject(arrow, &kDKArrowCircleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKAdjustFade(arrow.arrowImageView, 1.0, CGSizeZero);
    if (_mode == DKTopChannelTouchDragging) {
        control.multiTabSegmentedControlScollWrapperView.panGestureRecognizer.enabled = YES;
        gDKTopChannelDragging = NO;
    }
    _mode = DKTopChannelTouchIdle;
    DKAdjustFade(control.selectedLineContainerView, 1.0, CGSizeZero);
}

#pragma mark - 布局

- (void)layoutCapsuleFrame:(CGRect)capsuleFrame pillHeight:(CGFloat)pillHeight {
    AWEFeedMultiTabSegmentedControl *control = _control;
    _capsuleBaseFrame = capsuleFrame;
    [self placeCapsule];
    _pillHeight = pillHeight;
    // 原生选中线（含活动样式图）由选中块取代，只取位置。
    UIView *line = control.selectedLineContainerView;
    DKAdjustFade(line, 0.0, line.bounds.size);
    if (_mode == DKTopChannelTouchIdle) {
        NSArray<UIView *> *items = [self items];
        if ((NSUInteger)_selectedAnchorIndex < items.count) _anchorX = CGRectGetMidX(items[_selectedAnchorIndex].frame);
        else [self updateAnchorFromLine];
    }
    [self placePillAnimated:NO];
    [self layoutArrow];
    [self syncChannelLabelInk];
}

// 下拉提示期间胶囊以频道内容的中心向两端加宽；写 bounds + center 兼容非单位 transform（顶栏动态收缩）。
- (void)placeCapsule {
    CGFloat baseWidth = CGRectGetWidth(_capsuleBaseFrame);
    CGFloat width = baseWidth + fmax(0.0, _refreshTipWidth - baseWidth) * _refreshTipProgress;
    CGRect bounds = CGRectMake(0.0, 0.0, width, CGRectGetHeight(_capsuleBaseFrame));
    CGPoint center = CGPointMake(CGRectGetMidX(_capsuleBaseFrame), CGRectGetMidY(_capsuleBaseFrame));
    if (!CGRectEqualToRect(_capsule.bounds, bounds)) _capsule.bounds = bounds;
    if (!CGPointEqualToPoint(_capsule.center, center)) _capsule.center = center;
}

- (void)setRefreshTipProgress:(CGFloat)progress tipWidth:(CGFloat)tipWidth {
    if (progress == _refreshTipProgress && (progress == 0.0 || tipWidth == _refreshTipWidth)) return;
    _refreshTipProgress = progress;
    if (progress > 0.0) _refreshTipWidth = tipWidth;
    [self placeCapsule];
    // 胶囊留在频道条内，淡出只作用到胶囊以外的内容。
    CGFloat contentAlpha = 1.0 - progress;
    _control.multiTabSegmentedControlScollWrapperView.superview.alpha = contentAlpha;
    _pill.alpha = contentAlpha;
    _arrowCircle.alpha = contentAlpha;
    _arrowIcon.alpha = contentAlpha;
}

// 「返回推荐」箭头：原生图换成与胶囊右端同心的玻璃圆钮，显隐与点击沿用原生。
- (void)layoutArrow {
    AWEFeedMultiTabSegmentedControl *control = _control;
    AWEMultiTabNavigationArrowView *arrow = control.rightNavigationArrowView;
    if (!arrow) return;
    if (!_arrowCircle) {
        _arrowCircle = DKTopBarGlassMakeView(arrow);
        [arrow insertSubview:_arrowCircle atIndex:0];
        UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:kDKArrowIconSize
                                                                                             weight:UIImageSymbolWeightSemibold];
        _arrowIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right" withConfiguration:config]];
        _arrowIcon.contentMode = UIViewContentModeCenter;
        [arrow addSubview:_arrowIcon];
        objc_setAssociatedObject(arrow, &kDKArrowCircleKey, _arrowCircle, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self applyArrowMaterial];
    }
    DKAdjustFade(arrow.arrowImageView, 0.0, arrow.arrowImageView.bounds.size);
    CGRect strip = [control.multiTabSegmentedControlScollWrapperView.superview
        convertRect:control.multiTabSegmentedControlScollWrapperView.frame toView:control];
    CGRect inControl = CGRectMake(CGRectGetMaxX(strip) - _pillHeight, CGRectGetMidY(strip) - _pillHeight / 2.0,
                                  _pillHeight, _pillHeight);
    CGRect frame = [control convertRect:inControl toView:arrow];
    if (!CGRectEqualToRect(_arrowCircle.frame, frame)) {
        _arrowCircle.frame = frame;
        _arrowIcon.frame = frame;
    }
}

- (void)applyArrowMaterial {
    if (!_arrowCircle) return;
    // 粉雾玻璃沿用视频同款粉雾液态玻璃叠层；普通玻璃不加深色染色以区别于选中块；柔性粉雾下使用深色箭头。
    DKTopBarGlassApplyMaterial(_arrowCircle, _material, _material.pinkMist ? nil : UIColor.clearColor, YES);
    BOOL darkArrow = (_material.matte || _material.forceDarkInk || (_material.lightContent && !_material.forceLightInk));
    _arrowIcon.tintColor = darkArrow
        ? [UIColor colorWithWhite:kDKArrowIconInkWhite alpha:1.0] : UIColor.whiteColor;
}

- (void)applyMaterial:(DKTopBarGlassMaterial)material {
    _material = material;
    DKTopBarGlassApplyMaterial(_capsule, material, nil, NO);
    if (material.sakuraPill) {
        _pill.contentView.backgroundColor = UIColor.clearColor;
        if (material.matte) {
            // 柔性粉雾下：视频同款 1:1 实感樱粉微光选中胶囊
            _pill.effect = nil;
            DKTopBarSyncMatteBackdrop(_pill, NO);
            DKTopBarSyncPinkMistOverlay(_pill, NO, NO);
            objc_setAssociatedObject(_pill, &kDKGlassMaterialKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKTopBarSyncSakuraPill(_pill, YES, YES, NO);
        } else {
            // 液态玻璃（模糊 / 清透 / 粉雾玻璃）下：与底栏 _UITabSelectionView 保持 1:1 一致——
            // 底层仅用无染色清透玻璃（UIColor.clearColor）避免整块糊粉，再叠加完全相同的 DKVideoSelectedPillView。
            DKTopBarGlassMaterial pillMat = material;
            pillMat.clear = YES;
            DKTopBarGlassApplyMaterial(_pill, pillMat, UIColor.clearColor, YES);
            DKTopBarSyncSakuraPill(_pill, YES, material.lightContent, YES);
        }
    } else if (material.matte) {
        // 柔性粉雾 + 默认选中：使用柔和珍珠雾灰选中块，避免深黑斑块
        _pill.effect = nil;
        DKTopBarSyncSakuraPill(_pill, NO, YES, NO);
        DKTopBarSyncPinkMistOverlay(_pill, NO, NO);
        objc_setAssociatedObject(_pill, &kDKGlassMaterialKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKTopBarSyncMatteBackdrop(_pill, NO);
        _pill.contentView.backgroundColor = [UIColor colorWithRed:228.0 / 255.0 green:226.0 / 255.0 blue:232.0 / 255.0 alpha:0.92];
    } else if (material.pinkMist) {
        // 粉雾玻璃 + 默认选中：使用同色系透明樱粉液态玻璃选中块，与粉雾玻璃无缝呼应
        _pill.contentView.backgroundColor = UIColor.clearColor;
        DKTopBarSyncSakuraPill(_pill, NO, NO, NO);
        DKTopBarGlassApplyMaterial(_pill, material, DKVideoPinkMistSelectedTintColor(material.lightContent), YES);
    } else {
        _pill.contentView.backgroundColor = UIColor.clearColor;
        DKTopBarSyncSakuraPill(_pill, NO, NO, NO);
        UIColor *pillTint = material.tintlessLight
            ? (material.lightContent
                ? [UIColor colorWithWhite:0.0 alpha:0.06]
                : [UIColor colorWithWhite:1.0 alpha:0.16])
            : [UIColor colorWithWhite:0.0 alpha:material.lightContent ? kDKPillTintOnLight : kDKPillTintOnDark];
        DKTopBarGlassApplyMaterial(_pill, material, pillTint, YES);
    }
    [self applyArrowMaterial];
}

#pragma mark - 选中块

- (NSArray<UIView *> *)items {
    return _control.itemViews;
}

- (void)updateAnchorFromLine {
    UIView *line = _control.selectedLineContainerView;
    UIView *content = [self items].firstObject.superview;
    if (line.superview && content) _anchorX = [line.superview convertPoint:line.center toView:content].x;
}

// 锚点两侧频道的宽度按距离插值，频道宽度不同（如城市名）时选中块平滑过渡。
- (CGFloat)pillWidthAtAnchor:(CGFloat)anchor {
    NSArray<UIView *> *items = [self items];
    UIView *previous = nil;
    for (UIView *item in items) {
        CGFloat center = CGRectGetMidX(item.frame);
        if (anchor <= center) {
            if (!previous) return CGRectGetWidth(item.frame);
            CGFloat from = CGRectGetMidX(previous.frame);
            CGFloat progress = center > from ? (anchor - from) / (center - from) : 1.0;
            return CGRectGetWidth(previous.frame)
                + (CGRectGetWidth(item.frame) - CGRectGetWidth(previous.frame)) * progress;
        }
        previous = item;
    }
    return previous ? CGRectGetWidth(previous.frame) : 0.0;
}

// 选中块不在滚动内容内（祖先的渐变 mask 会让玻璃失真），按频道条可见范围裁到胶囊内，滚出后隐藏。
- (void)placePillAnimated:(BOOL)animated {
    AWEFeedMultiTabSegmentedControl *control = _control;
    UIScrollView *scrollView = control.multiTabSegmentedControlScollWrapperView;
    UIView *content = [self items].firstObject.superview;
    if (!content) {
        _pill.hidden = YES;
        return;
    }
    CGFloat width = [self pillWidthAtAnchor:_anchorX];
    CGRect inContent = CGRectMake(_anchorX - width / 2.0, 0.0, width, CGRectGetHeight(content.bounds));
    CGRect rect = [content convertRect:inContent toView:control];
    CGRect visible = [scrollView.superview convertRect:scrollView.frame toView:control];
    CGFloat minX = fmax(CGRectGetMinX(rect), CGRectGetMinX(visible));
    CGFloat maxX = fmin(CGRectGetMaxX(rect), CGRectGetMaxX(visible));
    CGRect target = CGRectMake(minX, CGRectGetMidY(visible) - _pillHeight / 2.0, fmax(0.0, maxX - minX), _pillHeight);

    BOOL hidden = CGRectGetWidth(target) < kDKPillMinVisibleWidth;
    if (_pill.hidden != hidden) _pill.hidden = hidden;
    if (hidden || CGRectEqualToRect(_pill.frame, target)) return;
    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.36
                              delay:0.0
             usingSpringWithDamping:0.90
              initialSpringVelocity:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState
                                  | UIViewAnimationOptionAllowUserInteraction
                         animations:^{ self->_pill.frame = target; }
                         completion:nil];
    } else {
        _pill.frame = target;
    }
}

- (void)selectionDidChangeToIndex:(NSInteger)index {
    NSArray<UIView *> *items = [self items];
    if ((NSUInteger)index >= items.count) return;
    _selectedAnchorIndex = index;
    if (_mode != DKTopChannelTouchIdle) return;
    _anchorX = CGRectGetMidX(items[index].frame);
    [self placePillAnimated:YES];
    [self syncChannelLabelInk];
}

- (void)selectionLineDidMove {
    if (_mode != DKTopChannelTouchIdle) return;
    _selectedAnchorIndex = NSNotFound;
    // During interactive paging the host moves the line through constraints.
    [_control.selectedLineContainerView.superview layoutIfNeeded];
    [self updateAnchorFromLine];
    [self placePillAnimated:NO];
}

- (void)channelsDidScroll {
    if (_mode == DKTopChannelTouchDragging) [self updateDragTarget];
    [self placePillAnimated:NO];
}

#pragma mark - 手势

- (NSInteger)itemIndexAtContentX:(CGFloat)x {
    NSArray<UIView *> *items = [self items];
    NSInteger nearest = NSNotFound;
    CGFloat distance = CGFLOAT_MAX;
    for (NSInteger index = 0; index < (NSInteger)items.count; index++) {
        CGRect frame = items[index].frame;
        if (x >= CGRectGetMinX(frame) && x <= CGRectGetMaxX(frame)) return index;
        CGFloat current = fabs(x - CGRectGetMidX(frame));
        if (current < distance) {
            distance = current;
            nearest = index;
        }
    }
    return nearest;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

// 按住选中频道才进入拖选，按住其它频道仍走原生的频道排序面板。
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer != _dragGesture) return YES;
    AWEFeedMultiTabSegmentedControl *control = _control;
    UIView *content = [self items].firstObject.superview;
    if (!content || control.multiTabSegmentedControlScollWrapperView.isDragging) return NO;
    CGFloat x = [gestureRecognizer locationInView:content].x;
    return [self itemIndexAtContentX:x] == control.selectedIndex;
}

// 手指所指的频道；接近两端时把该频道滚进可见范围，滚动回调再次进入此处，持续按住即可一路滚到头。
- (void)updateDragTarget {
    AWEFeedMultiTabSegmentedControl *control = _control;
    NSArray<UIView *> *items = [self items];
    UIView *content = items.firstObject.superview;
    if (!content) return;
    CGFloat x = [_dragGesture locationInView:content].x;
    _anchorX = fmin(fmax(x, CGRectGetMidX(items.firstObject.frame)), CGRectGetMidX(items.lastObject.frame));

    NSInteger index = [self itemIndexAtContentX:_anchorX];
    if (index == NSNotFound || index == _hoverIndex) return;
    _hoverIndex = index;
    [_dragFeedback selectionChanged];
    [self syncChannelLabelInk];

    UIScrollView *scrollView = control.multiTabSegmentedControlScollWrapperView;
    CGFloat inScroll = [_dragGesture locationInView:scrollView].x - scrollView.contentOffset.x;
    if (inScroll < kDKDragEdgeZone || inScroll > CGRectGetWidth(scrollView.bounds) - kDKDragEdgeZone) {
        [control scrollSegmentedControlItemViewToIndex:(unsigned long long)index animated:YES];
    }
}

- (void)handleDrag:(UILongPressGestureRecognizer *)gesture {
    AWEFeedMultiTabSegmentedControl *control = _control;
    UIScrollView *scrollView = control.multiTabSegmentedControlScollWrapperView;
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan: {
            _mode = DKTopChannelTouchDragging;
            gDKTopChannelDragging = YES;
            if (!_dragFeedback) _dragFeedback = [UISelectionFeedbackGenerator new];
            [_dragFeedback prepare];
            _hoverIndex = control.selectedIndex;
            scrollView.panGestureRecognizer.enabled = NO;
            // 手指还压在选中频道上，撤掉它的点按，避免松手触发原生的重复点击刷新。
            AWEHPTopTabItemView *selected = (AWEHPTopTabItemView *)[self items][control.selectedIndex];
            selected.singleTap.enabled = NO;
            selected.singleTap.enabled = YES;
            [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
            [self updateDragTarget];
            [self placePillAnimated:YES];
            break;
        }
        case UIGestureRecognizerStateChanged:
            [self updateDragTarget];
            [self placePillAnimated:NO];
            break;
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: {
            if (_mode != DKTopChannelTouchDragging) return;
            _mode = DKTopChannelTouchIdle;
            scrollView.panGestureRecognizer.enabled = YES;
            NSInteger target = _hoverIndex;
            _hoverIndex = NSNotFound;
            if (gesture.state == UIGestureRecognizerStateEnded && target != NSNotFound && target != control.selectedIndex) {
                [control segmentedControlTapped:target];
            } else {
                [self selectionDidChangeToIndex:(NSInteger)control.selectedIndex];
            }
            // 原生长按的结束回调可能晚于这里，下一轮再放开拦截。
            dispatch_async(dispatch_get_main_queue(), ^{ gDKTopChannelDragging = NO; });
            break;
        }
        default:
            break;
    }
}

@end
