// 底部栏目保留原生内容与手势，玻璃和前景共用底栏的横向范围。
#import "DKRelatedBarBackground.h"
#import "DKPlaybackCatalog.h"
#import "DKPlaybackCleanRules.h"
#import "DKPlaybackOverlay.h"
#import "DKGlassFlexView.h"
#import "DKGlassTabBar.h"
#import "DKMusicEntryGlass.h"
#import "DKPlaybackButtonContent.h"
#import "DKInfoAppearance.h"
#import "DKInteractionAppearance.h"
#import "DKProgressOffset.h"
#import "DKViewAdjust.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DKVideoStyleSurface.h"
#import "DouyinHeaders.h"
#import <math.h>
#import <objc/runtime.h>

@interface DKRelatedBarGlass : DKGlassFlexView
@property (nonatomic) BOOL usesClearGlass;
@property (nonatomic) BOOL usesMatteBackdrop;
@property (nonatomic) BOOL usesPinkMistGlass;
@property (nonatomic, strong) DKVideoMatteBackdropView *matteBackdrop;
@property (nonatomic, strong) DKVideoPinkMistGlassView *pinkMistOverlay;
@end
@implementation DKRelatedBarGlass
@end

static char kDKRelatedBarGlassKey;
static char kDKRelatedBarContentKey;
static char kDKRelatedBarContentFadeKey;
static BOOL gDKRelatedBarBackgroundUsed;
static BOOL gDKRelatedBarGlassUsed;
static char kDKRelatedRowKey;
static char kDKRelatedControllerKey;
static char kDKRelatedStackClipsKey;
static char kDKRelatedStackLiftKey;

@interface DKRelatedRowState : NSObject
@property (nonatomic) CGRect frame;
@property (nonatomic) BOOL music;
@property (nonatomic) BOOL originalClips;
@property (nonatomic, strong) DKPlaybackButtonContent *contentView;
@property (nonatomic, copy) NSString *contentKey;
@end
@implementation DKRelatedRowState
@end

@interface DKRelatedControllerState : NSObject
@property (nonatomic) BOOL layingOut;
@property (nonatomic, strong) NSHashTable<UIView *> *rows;
@end
@implementation DKRelatedControllerState
@end

static const CGFloat DKPlaybackButtonHeight = 32.0;
static const CGFloat DKPlaybackButtonGap = 8.0;
static const CGFloat DKPlaybackProgressGap = 14.0;
static const CGFloat DKPlaybackContentGap = 8.0;
static const CGFloat DKPlaybackDetailWidth = 280.0;
static const CGFloat DKPlaybackMinimumPairedPillWidth = 92.0;

static NSString *DKRelatedBarLayoutKey(UIView *row) {
    NSString *key = DKCleanKeyForRow(row);
    if (key) return key;
    // mix_bar 的合集视图挂在行的原生内容容器中。只共用合集外观，目录保留独立的显隐设置。
    Class compilation = NSClassFromString(@"AWETemplateCompilationView");
    for (UIView *container in row.subviews) {
        if (container.hidden || container.alpha <= 0.01) continue;
        for (UIView *content in container.subviews) {
            if ([content isKindOfClass:compilation] && !content.hidden && content.alpha > 0.01) {
                return DKKeyPlaybackVideoCollectionMode;
            }
        }
    }
    return nil;
}

static BOOL DKRelatedBarColorVisible(UIColor *color) {
    return color && CGColorGetAlpha(color.CGColor) > 0;
}

// 底色衬在其他内容下面才算背景：容器、带底色的文字（标签胶囊）、盖住同级内容的空白视图。
// 不遮挡内容的小色块（分隔圆点）本身就是内容。
static BOOL DKRelatedBarViewIsBackdrop(UIView *view) {
    if (!DKRelatedBarColorVisible(view.backgroundColor)) return NO;
    if (view.subviews.count || [view respondsToSelector:@selector(attributedText)]) return YES;
    for (UIView *sibling in view.superview.subviews) {
        if (sibling == view || [sibling isKindOfClass:DKRelatedBarGlass.class]
            || [sibling isKindOfClass:DKPlaybackButtonContent.class]
            || sibling.hidden || CGRectIsEmpty(sibling.bounds)) continue;
        if (CGRectContainsPoint(view.frame, sibling.center)) return YES;
    }
    return NO;
}

static void DKRelatedBarSyncBackdrops(UIView *view, BOOL transparent) {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:DKRelatedBarGlass.class] || [subview isKindOfClass:DKPlaybackButtonContent.class]) continue;
        if (!transparent || DKAdjustBackgroundCleared(subview) || DKRelatedBarViewIsBackdrop(subview)) {
            DKAdjustClearBackground(subview, transparent);
        }
        DKRelatedBarSyncBackdrops(subview, transparent);
    }
}

void DKRelatedBarSyncGlass(UIView *host, CGRect frame) {
    DKRelatedBarGlass *glass = objc_getAssociatedObject(host, &kDKRelatedBarGlassKey);
    if (CGRectIsEmpty(frame)) {
        if (glass) {
            [glass removeFromSuperview];
            objc_setAssociatedObject(host, &kDKRelatedBarGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    if (@available(iOS 26.0, *)) {
        BOOL fresh = glass == nil;
        if (!glass) {
            glass = [[DKRelatedBarGlass alloc] initWithFrame:frame];
            glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
            glass.userInteractionEnabled = NO;
            glass.accessibilityElementsHidden = YES;
            glass.flexSourceView = host;
            objc_setAssociatedObject(host, &kDKRelatedBarGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        BOOL matte = DKGlassTabBarUsesMatte();
        BOOL pinkMist = DKGlassTabBarUsesPinkMistGlass();
        BOOL clear = DKPrefBool(DKKeyGlassTabBarClear) && !matte && !pinkMist;
        UIUserInterfaceStyle style = host.window.windowScene.traitCollection.userInterfaceStyle;
        if (matte) {
            UIView *content = glass.contentView;
            if (glass.pinkMistOverlay) {
                [glass.pinkMistOverlay removeFromSuperview];
                glass.pinkMistOverlay = nil;
            }
            if (fresh || !glass.usesMatteBackdrop || glass.usesPinkMistGlass || glass.effect != nil) {
                glass.usesMatteBackdrop = YES;
                glass.usesPinkMistGlass = NO;
                glass.usesClearGlass = NO;
                glass.effect = nil;
                if (!glass.matteBackdrop) {
                    glass.matteBackdrop = [[DKVideoMatteBackdropView alloc] initWithFrame:content.bounds];
                    glass.matteBackdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                }
                if (glass.matteBackdrop.superview != content) [content insertSubview:glass.matteBackdrop atIndex:0];
            }
            if (!CGRectEqualToRect(glass.matteBackdrop.frame, content.bounds)) glass.matteBackdrop.frame = content.bounds;
        } else {
            if (glass.matteBackdrop) {
                [glass.matteBackdrop removeFromSuperview];
                glass.matteBackdrop = nil;
            }
            if (fresh || glass.usesMatteBackdrop || glass.usesPinkMistGlass != pinkMist || glass.effect == nil
                || glass.usesClearGlass != clear || glass.overrideUserInterfaceStyle != style) {
                glass.usesMatteBackdrop = NO;
                glass.usesPinkMistGlass = pinkMist;
                glass.usesClearGlass = clear;
                glass.overrideUserInterfaceStyle = style;
                glass.effect = DKGlassTabBarMakeEffect(style, YES);
            }
            UIView *content = glass.contentView;
            if (pinkMist) {
                if (!glass.pinkMistOverlay) {
                    glass.pinkMistOverlay = [[DKVideoPinkMistGlassView alloc] initWithFrame:content.bounds];
                    glass.pinkMistOverlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                }
                glass.pinkMistOverlay.lightBackdrop = NO;
                if (glass.pinkMistOverlay.superview != content) [content insertSubview:glass.pinkMistOverlay atIndex:0];
                if (!CGRectEqualToRect(glass.pinkMistOverlay.frame, content.bounds)) glass.pinkMistOverlay.frame = content.bounds;
            } else if (glass.pinkMistOverlay) {
                [glass.pinkMistOverlay removeFromSuperview];
                glass.pinkMistOverlay = nil;
            }
        }
        if (!CGRectEqualToRect(glass.frame, frame)) glass.frame = frame;
        if (host.subviews.firstObject != glass) [host insertSubview:glass atIndex:0];
    }
}

static BOOL DKRelatedBarRestoreTransform(UIView *content) {
    if (!objc_getAssociatedObject(content, &kDKRelatedBarContentKey)) return NO;
    DKAdjustTransform(content, CGAffineTransformIdentity);
    objc_setAssociatedObject(content, &kDKRelatedBarContentKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

static void DKRelatedBarRestoreFade(UIView *content) {
    NSNumber *original = objc_getAssociatedObject(content, &kDKRelatedBarContentFadeKey);
    if (!original) return;
    DKDisplayMode mode = DKDisplayModeShow;
    DKPlaybackCatalogRowMode(content.superview, &mode);
    DKAdjustFade(content, mode == DKDisplayModeHide ? 0.0 : original.doubleValue, CGSizeZero);
    objc_setAssociatedObject(content, &kDKRelatedBarContentFadeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void DKRelatedBarRestoreContent(UIView *content) {
    DKRelatedBarRestoreFade(content);
    if (!DKRelatedBarRestoreTransform(content)) return;
    DKAdjustClearBackground(content, NO);
    DKRelatedBarSyncBackdrops(content, NO);
}

BOOL DKRelatedBarOwnsRow(UIView *row) {
    return objc_getAssociatedObject(row, &kDKRelatedRowKey) != nil;
}

void DKRelatedBarPrepareRow(UIView *row) {
    if (!DKRelatedBarOwnsRow(row)) return;
    DKMusicEntryGlassPrepareRow(row);
    for (UIView *content in row.subviews) DKRelatedBarRestoreTransform(content);
}

static void DKRelatedBarFitContent(UIView *row, CGRect frame) {
    CGFloat scale = CGRectGetWidth(frame) / CGRectGetWidth(row.bounds);
    CGFloat shiftY = CGRectGetMidY(frame) - CGRectGetMidY(row.bounds);
    for (UIView *content in row.subviews) {
        if ([content isKindOfClass:DKRelatedBarGlass.class] || [content isKindOfClass:DKPlaybackButtonContent.class]) continue;
        CGFloat center = content.center.x;
        CGFloat target = CGRectGetMinX(frame) + (center - CGRectGetMinX(row.bounds)) * scale;
        DKAdjustTransform(content, CGAffineTransformMake(scale, 0, 0, 1, target - center, shiftY));
        objc_setAssociatedObject(content, &kDKRelatedBarContentKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!objc_getAssociatedObject(content, &kDKRelatedBarContentFadeKey)) {
            objc_setAssociatedObject(content, &kDKRelatedBarContentFadeKey, @(DKAdjustFadeFactor(content)),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKAdjustFade(content, 0.0, CGSizeZero);
    }
}

void DKRelatedBarRemoveRow(UIView *row) {
    DKRelatedRowState *state = objc_getAssociatedObject(row, &kDKRelatedRowKey);
    if (!state) return;
    DKRelatedBarPrepareRow(row);
    for (UIView *content in row.subviews) DKRelatedBarRestoreFade(content);
    [state.contentView removeFromSuperview];
    DKMusicEntryGlassSync(row, nil, CGRectNull);
    DKRelatedBarSyncGlass(row, CGRectNull);
    DKAdjustClearBackground(row, NO);
    DKRelatedBarSyncBackdrops(row, NO);
    if (!row.clipsToBounds) row.clipsToBounds = state.originalClips;
    objc_setAssociatedObject(row, &kDKRelatedRowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKRelatedBarPlaceRow(UIView *row, CGRect frame, UIView *musicTarget) {
    DKRelatedRowState *state = objc_getAssociatedObject(row, &kDKRelatedRowKey);
    if (state && state.music != (musicTarget != nil)) {
        DKRelatedBarRemoveRow(row);
        state = nil;
    }
    if (!state) {
        state = [DKRelatedRowState new];
        state.originalClips = row.clipsToBounds;
        objc_setAssociatedObject(row, &kDKRelatedRowKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    state.frame = frame;
    state.music = musicTarget != nil;
    row.clipsToBounds = NO;
    DKAdjustClearBackground(row, YES);
    if (musicTarget) {
        DKMusicEntryGlassSync(row, musicTarget, frame);
    } else {
        NSString *key = DKRelatedBarLayoutKey(row);
        NSString *symbol = [key isEqualToString:DKKeyPlaybackRelatedSearchMode] ? @"magnifyingglass"
            : [key isEqualToString:DKKeyPlaybackHotspotMode] ? @"flame.fill" : @"square.stack";
        if (![state.contentKey isEqualToString:key]) {
            [state.contentView removeFromSuperview];
            state.contentView = [[DKPlaybackButtonContent alloc] initWithSymbol:symbol];
            state.contentKey = key;
        }
        state.contentView.darkInk = DKGlassTabBarUsesMatte();
        [state.contentView setTitle:DKPlaybackButtonTitle(row)];
        DKRelatedBarSyncBackdrops(row, YES);
        DKRelatedBarFitContent(row, frame);
        if (!CGRectEqualToRect(state.contentView.frame, frame)) {
            state.contentView.frame = frame;
            [state.contentView layoutIfNeeded];
        }
        if (state.contentView.superview != row) [row addSubview:state.contentView];
    }
    DKRelatedBarSyncGlass(row, frame);
    gDKRelatedBarGlassUsed = YES;
}

static void DKRelatedBarOverflow(UIView *stack, BOOL enabled) {
    if (!stack) return;
    NSNumber *original = objc_getAssociatedObject(stack, &kDKRelatedStackClipsKey);
    if (enabled) {
        if (!original) objc_setAssociatedObject(stack, &kDKRelatedStackClipsKey, @(stack.clipsToBounds),
                                               OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        stack.clipsToBounds = NO;
    } else if (original) {
        if (!stack.clipsToBounds) stack.clipsToBounds = original.boolValue;
        objc_setAssociatedObject(stack, &kDKRelatedStackClipsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

CGFloat DKRelatedBarStackLift(UIView *stack) {
    return [objc_getAssociatedObject(stack, &kDKRelatedStackLiftKey) doubleValue];
}

static void DKRelatedBarSetLift(UIStackView *stack, UIView *root, UIView *musicRow, CGFloat top, CGFloat minimumLift, BOOL useRowPadding) {
    if (!stack) return;
    CGFloat lift = minimumLift;
    if (isfinite(top)) {
        CGFloat contentBottom = CGRectGetMinY(stack.bounds);
        for (UIView *row in stack.arrangedSubviews) {
            if (row == musicRow || row.hidden || row.alpha <= 0.01 || CGRectIsEmpty(row.bounds)) continue;
            CGFloat rowBottom = CGRectGetMaxY(row.frame);
            CGFloat clearance = rowBottom + (useRowPadding ? DKPlaybackContentGap : 0.0);
            // 发布时间等单标签行自身留有底部空白。仍保留整行命中区域，只补实际缺少的文字间距。
            if (useRowPadding && row.subviews.count == 1) {
                UIView *label = row.subviews.firstObject;
                if ([label isKindOfClass:UILabel.class] && !label.userInteractionEnabled && !label.hidden) {
                    CGFloat inkBottom = CGRectGetMaxY([stack convertRect:label.bounds fromView:label]);
                    clearance = MAX(rowBottom, inkBottom + DKPlaybackContentGap);
                }
            }
            contentBottom = MAX(contentBottom, clearance);
        }
        // 排除本模块此前给整栈加的平移，避免每次布局继续累加。
        CGFloat baseY = stack.center.y - stack.bounds.size.height / 2.0;
        CGPoint bottom = [root convertPoint:CGPointMake(stack.center.x, baseY + contentBottom)
                                  fromView:stack.superview];
        lift = MAX(lift, bottom.y - top + (useRowPadding ? 0.0 : DKPlaybackContentGap));
    }
    CGFloat previousLift = DKRelatedBarStackLift(stack);
    if (fabs(previousLift - lift) > 0.1) {
        objc_setAssociatedObject(stack, &kDKRelatedStackLiftKey, @(lift), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // 在摆放按钮前完成本轮避让，宿主重新写布局后也立即补回。
    if (lift > 0.0 || previousLift > 0.0) {
        DKInfoAppearanceApplyStack((AWEElementStackView *)stack);
        DKInteractionAppearanceApplyStack((AWEElementStackView *)stack);
    }
}

static CGFloat DKRelatedBarProgressTop(UIView *root, CGFloat restingDockBottom, BOOL compactFeed) {
    CGFloat bottom = INFINITY;
    CGFloat trackHeight = 0.0;
    Class progressClass = NSClassFromString(@"AWEDPlayerProgressContainerView");
    Class sliderClass = NSClassFromString(@"AWEFeedProgressSlider");
    Class storyClass = NSClassFromString(@"AWEStoryProgressContainerView");
    for (UIView *view in root.subviews) {
        if (view.hidden || view.alpha <= 0.01) continue;
        if ([view isKindOfClass:progressClass]) {
            for (UIView *slider in view.subviews) {
                if (![slider isKindOfClass:sliderClass] || slider.hidden || slider.alpha <= 0.01
                    || CGRectIsEmpty(slider.bounds)) continue;
                CGRect line = [root convertRect:slider.bounds fromView:slider];
                CGFloat lineTop = CGRectGetMinY(line);
                if (isfinite(restingDockBottom)) {
                    // 靠左栏目使用完整底栏的预留空间，先扣掉实时底栏已经加给进度条的上移。
                    CGFloat lift = DKProgressOffsetAutomaticLift(view);
                    if (lift > 0.0) {
                        CGPoint native = [root convertPoint:CGPointMake(0.0, lift) fromView:view];
                        lineTop += native.y - [root convertPoint:CGPointZero fromView:view].y;
                    }
                }
                bottom = MIN(bottom, lineTop);
                trackHeight = MAX(trackHeight, CGRectGetHeight(line));
            }
        } else if ([view isKindOfClass:storyClass]
                   && [view respondsToSelector:@selector(currentProgressViewFrame)]) {
            CGRect line = [(AWEStoryProgressContainerView *)view currentProgressViewFrame];
            if (!CGRectIsEmpty(line)) {
                CGRect track = [root convertRect:line fromView:view];
                bottom = MIN(bottom, CGRectGetMinY(track));
                trackHeight = MAX(trackHeight, CGRectGetHeight(track));
            }
        }
    }
    if (isfinite(restingDockBottom)) {
        // 没有可见轨道时只避开 Dock 本体；18pt 拖动热区仅由真实进度线占用。
        if (trackHeight == 0.0) return restingDockBottom + DKProgressDockGap;
        return MIN(bottom, restingDockBottom - trackHeight);
    }
    if (trackHeight == 0.0 && !compactFeed) {
        CGFloat dockBottom = DKProgressOffsetDockBottom(DKPlayInteractionControllerForView(root));
        if (isfinite(dockBottom)) bottom = MIN(bottom, dockBottom - 2.0);
    }
    return bottom;
}

static CGFloat DKRelatedBarClearanceTop(UIView *stack, UIView *root, CGRect buttons, CGFloat lineTop) {
    if (!stack || CGRectIsNull(buttons)) return lineTop;
    CGRect column = [root convertRect:stack.bounds fromView:stack];
    if (CGRectGetMinX(column) >= CGRectGetMaxX(buttons) || CGRectGetMaxX(column) <= CGRectGetMinX(buttons)) return lineTop;
    return MIN(lineTop, CGRectGetMinY(buttons));
}

static void DKRelatedBarCollectTextMinX(UIView *view, UIView *root, NSUInteger depth, CGFloat *minX) {
    if (!view || depth > 5 || view.hidden || view.alpha <= 0.01 || CGRectIsEmpty(view.bounds)) return;
    if ([view isKindOfClass:DKRelatedBarGlass.class] || [view isKindOfClass:DKPlaybackButtonContent.class]) return;
    BOOL isTextLeaf = [view isKindOfClass:UILabel.class]
        || ([view respondsToSelector:@selector(attributedText)] && view.subviews.count == 0);
    if (isTextLeaf) {
        NSString *text = [view respondsToSelector:@selector(text)] ? [(id)view text] : nil;
        NSAttributedString *attr = [view respondsToSelector:@selector(attributedText)] ? [(id)view attributedText] : nil;
        if (text.length > 0 || attr.length > 0) {
            CGFloat x = CGRectGetMinX([root convertRect:view.bounds fromView:view]);
            if (isfinite(x)) *minX = MIN(*minX, x);
        }
        return;
    }
    for (UIView *sub in view.subviews) {
        DKRelatedBarCollectTextMinX(sub, root, depth + 1, minX);
    }
}

// 底部相关搜索 / 热点 / 合集 / 音乐统一与左侧作者名与文案列左缘对齐。
static CGFloat DKRelatedBarAuthorLeading(UIStackView *left, UIView *root, UIView *musicRow) {
    CGFloat minRoot = CGRectGetMinX(root.bounds);
    CGFloat fallback = minRoot + 12.0;
    if (!left || !left.superview || CGRectGetWidth(left.bounds) <= 0.0) return fallback;

    CGFloat textMinX = INFINITY;
    for (UIView *row in left.arrangedSubviews) {
        if (row == musicRow || row.hidden || row.alpha <= 0.01 || CGRectIsEmpty(row.bounds)) continue;
        DKRelatedBarCollectTextMinX(row, root, 0, &textMinX);
    }
    if (isfinite(textMinX) && textMinX >= minRoot + 6.0 && textMinX <= minRoot + 48.0) {
        return textMinX;
    }
    CGFloat stackMinX = CGRectGetMinX([root convertRect:left.bounds fromView:left]);
    if (isfinite(stackMinX) && stackMinX >= minRoot + 6.0 && stackMinX <= minRoot + 48.0) {
        return stackMinX;
    }
    return fallback;
}

static BOOL DKRelatedBarSupported(UIView *row) {
    if (row.hidden || row.alpha <= 0.01 || CGRectIsEmpty(row.bounds)) return NO;
    NSString *key = DKRelatedBarLayoutKey(row);
    if (![key isEqualToString:DKKeyPlaybackRelatedSearchMode]
        && ![key isEqualToString:DKKeyPlaybackHotspotMode]
        && ![key isEqualToString:DKKeyPlaybackVideoCollectionMode]) return NO;
    DKDisplayMode mode;
    return DKPlaybackCatalogRowMode(row, &mode) && mode == DKDisplayModeShow;
}

void DKRelatedBarLayoutController(UIViewController *controller) {
    if (![controller isKindOfClass:NSClassFromString(@"AWEPlayInteractionViewController")]) return;
    AWEPlayInteractionViewController *page = (id)controller;
    UIView *root = page.viewIfLoaded;
    if (!root) return;
    BOOL enabled = DKGlassTabBarActive() && !DKPlaybackOverlayIsPureControl(root);
    BOOL transparent = DKPrefBool(DKKeyPlaybackBottomBarTransparent);
    if (!enabled && !transparent && !gDKRelatedBarGlassUsed && !gDKRelatedBarBackgroundUsed) return;
    DKRelatedControllerState *state = objc_getAssociatedObject(page, &kDKRelatedControllerKey);
    if (state.layingOut) return;
    if (!state) {
        state = [DKRelatedControllerState new];
        state.rows = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(page, &kDKRelatedControllerKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    state.layingOut = YES;
    UIStackView *bottom = [page.bottomContainerView isKindOfClass:UIStackView.class] ? (id)page.bottomContainerView : nil;
    UIStackView *left = [page.leftContainerView isKindOfClass:UIStackView.class] ? (id)page.leftContainerView : nil;
    UIStackView *right = [page.rightContainerView isKindOfClass:UIStackView.class] ? (id)page.rightContainerView : nil;
    NSMutableArray<UIView *> *rows = [NSMutableArray array];
    BOOL hasNativeRow = NO;
    if (enabled) {
        for (UIView *row in bottom.arrangedSubviews) {
            if (DKRelatedBarSupported(row)) [rows addObject:row];
            else if (!row.hidden && row.alpha > 0.01 && !CGRectIsEmpty(row.bounds)) hasNativeRow = YES;
        }
    }
    CGFloat managedHeight = rows.count && !hasNativeRow ? CGRectGetHeight(bottom.bounds) : 0.0;
    CGFloat progressLift = 0.0;
    Class progressClass = NSClassFromString(@"AWEDPlayerProgressContainerView");
    Class storyClass = NSClassFromString(@"AWEStoryProgressContainerView");
    for (UIView *view in root.subviews) {
        if ([view isKindOfClass:progressClass]) {
            DKProgressOffsetLayoutContainer(view);
            if (enabled) progressLift = MAX(progressLift, DKProgressOffsetAutomaticLift(view));
        } else if ([view isKindOfClass:storyClass]) {
            DKStoryIndicatorAlignRows(view, page, managedHeight);
        }
    }
    UIView *musicRow = nil, *musicTarget = nil;
    if (enabled && DKPrefDisplayMode(DKKeyPlaybackMusicInfoMode) == DKDisplayModeShow) {
        for (UIView *row in left.arrangedSubviews) {
            if (row.hidden || row.alpha <= 0.01 || CGRectIsEmpty(row.bounds)
                || ![DKCleanKeyForRow(row) isEqualToString:DKKeyPlaybackMusicInfoMode]) continue;
            musicTarget = DKMusicEntryTarget(row);
            if (musicTarget) { musicRow = row; break; }
        }
    }
    NSMutableArray<UIView *> *active = [rows mutableCopy];
    if (musicRow) [active addObject:musicRow];
    for (UIView *old in state.rows.allObjects) {
        if (![active containsObject:old]) DKRelatedBarRemoveRow(old);
    }
    [state.rows removeAllObjects];
    for (UIView *row in active) [state.rows addObject:row];
    DKRelatedBarOverflow(bottom, rows.count > 0);
    DKRelatedBarOverflow(left, musicRow != nil);

    CGFloat top = INFINITY;
    CGFloat restingDockBottom = enabled ? DKProgressOffsetRestingDockBottom(page) : NAN;
    BOOL followsFeed = isfinite(restingDockBottom);
    BOOL compactFeed = followsFeed && DKGlassTabBarFeedCompact();
    CGFloat lineTop = (active.count || followsFeed)
        ? DKRelatedBarProgressTop(root, compactFeed ? NAN : restingDockBottom, compactFeed) : INFINITY;
    CGRect buttonBand = CGRectNull;
    NSMutableArray<NSValue *> *frames = [NSMutableArray array];
    CGRect musicFrame = CGRectNull;
    if (active.count) {
        CGFloat leftLeading = DKRelatedBarAuthorLeading(left, root, musicRow);
        CGFloat trailing = CGRectGetMaxX(root.bounds) - 20.0;
        if (right.superview && CGRectGetWidth(right.bounds) > 0.0) {
            trailing = MIN(trailing, CGRectGetMinX([root convertRect:right.bounds fromView:right]) - 12.0);
        }
        CGFloat leftWidth = MIN(DKPlaybackDetailWidth, MAX(60.0, trailing - leftLeading));
        // 相关搜索、热点、合集与音乐统一左缘对齐左侧作者名与文案列，不随 Dock 居中偏移。
        CGFloat leading = leftLeading, width = leftWidth;
        CGFloat nativeBottom = bottom ? CGRectGetMaxY([root convertRect:bottom.bounds fromView:bottom])
                                      : CGRectGetMaxY(root.bounds);
        CGFloat cursor = MIN(nativeBottom, lineTop) - (followsFeed ? DKPlaybackContentGap : DKPlaybackProgressGap);
        UIView *paired = nil;
        CGFloat circleSpace = DKPlaybackButtonHeight + DKPlaybackButtonGap;
        if (musicRow) {
            paired = rows.lastObject;
            for (UIView *row in rows.reverseObjectEnumerator) {
                NSString *key = DKRelatedBarLayoutKey(row);
                if ([key isEqualToString:DKKeyPlaybackVideoCollectionMode]) {
                    paired = row;
                    break;
                }
                if ([key isEqualToString:DKKeyPlaybackRelatedSearchMode]) paired = row;
            }
            if (width - circleSpace < DKPlaybackMinimumPairedPillWidth) paired = nil;
        }
        for (UIView *row in rows.reverseObjectEnumerator) {
            CGRect frame = CGRectMake(leading, cursor - DKPlaybackButtonHeight, width, DKPlaybackButtonHeight);
            if (row == paired) {
                musicFrame = CGRectMake(CGRectGetMaxX(frame) - DKPlaybackButtonHeight, frame.origin.y,
                                        DKPlaybackButtonHeight, DKPlaybackButtonHeight);
                frame.size.width -= circleSpace;
            }
            [frames insertObject:[NSValue valueWithCGRect:frame] atIndex:0];
            top = frame.origin.y;
            cursor = top - DKPlaybackContentGap;
        }
        if (musicRow && !paired) {
            musicFrame = CGRectMake(leading, cursor - DKPlaybackButtonHeight, width, DKPlaybackButtonHeight);
            top = musicFrame.origin.y;
        }
        if (followsFeed) buttonBand = CGRectMake(leading, top, width, DKPlaybackButtonHeight);
    }
    // 左边的入口只占用自己的列；右侧按钮只为实际相交的栏目或进度线让位。
    CGFloat leftTop = followsFeed ? DKRelatedBarClearanceTop(left, root, buttonBand, lineTop) : top;
    CGFloat rightTop = followsFeed ? DKRelatedBarClearanceTop(right, root, buttonBand, lineTop) : top;
    DKRelatedBarSetLift(left, root, musicRow, leftTop, followsFeed ? 0.0 : progressLift, followsFeed);
    DKRelatedBarSetLift(right, root, nil, rightTop, followsFeed ? 0.0 : progressLift, followsFeed);
    for (NSUInteger i = 0; i < rows.count; i++) {
        UIView *row = rows[i];
        DKRelatedBarPlaceRow(row, [row convertRect:frames[i].CGRectValue fromView:root], nil);
    }
    if (musicRow) DKRelatedBarPlaceRow(musicRow, [musicRow convertRect:musicFrame fromView:root], musicTarget);
    if (transparent) gDKRelatedBarBackgroundUsed = YES;
    for (UIView *row in bottom.arrangedSubviews) {
        if (!DKRelatedBarOwnsRow(row) && DKCleanRowElement(row)
            && (transparent || gDKRelatedBarBackgroundUsed)) DKRelatedBarSyncBackdrops(row, transparent);
    }
    state.layingOut = NO;
}

void DKRelatedBarBackgroundApplyStack(UIView *stack) {
    DKRelatedBarLayoutController(DKPlayInteractionControllerForView(stack));
}

UIView *DKRelatedBarHitTestRow(UIView *row, CGPoint point, UIEvent *event) {
    DKRelatedRowState *state = objc_getAssociatedObject(row, &kDKRelatedRowKey);
    if (!state || row.hidden || row.alpha <= 0.01 || !row.userInteractionEnabled) return nil;
    UIBezierPath *shape = [UIBezierPath bezierPathWithRoundedRect:state.frame
                                                 cornerRadius:CGRectGetHeight(state.frame) / 2.0];
    if (![shape containsPoint:point]) return nil;
    if (state.music) return DKMusicEntryGlassHitTest(row, point, event);
    for (UIView *content in row.subviews.reverseObjectEnumerator) {
        if ([content isKindOfClass:DKRelatedBarGlass.class] || [content isKindOfClass:DKPlaybackButtonContent.class]) continue;
        UIView *hit = [content hitTest:[content convertPoint:point fromView:row] withEvent:event];
        if (hit) return hit;
    }
    return row;
}

UIView *DKRelatedBarHitTestStack(UIView *stack, CGPoint point, UIEvent *event) {
    if (stack.hidden || stack.alpha <= 0.01 || !stack.userInteractionEnabled) return nil;
    for (UIView *row in ((UIStackView *)stack).arrangedSubviews.reverseObjectEnumerator) {
        if (!DKRelatedBarOwnsRow(row)) continue;
        UIView *hit = DKRelatedBarHitTestRow(row, [row convertPoint:point fromView:stack], event);
        if (hit) return hit;
    }
    return nil;
}

BOOL DKRelatedBarStackOwnsRows(UIView *stack) {
    for (UIView *row in ((UIStackView *)stack).arrangedSubviews) {
        if (DKRelatedBarOwnsRow(row)) return YES;
    }
    return NO;
}

BOOL DKRelatedBarClaimsProgressPoint(UIView *container, CGPoint point, UIEvent *event) {
    NSArray<UIView *> *siblings = container.superview.subviews;
    NSUInteger index = [siblings indexOfObjectIdenticalTo:container];
    if (index == NSNotFound) return NO;
    while (index > 0) {
        UIView *sibling = siblings[--index];
        UIView *hit = [sibling hitTest:[sibling convertPoint:point fromView:container] withEvent:event];
        if (!hit) continue;
        for (UIView *view = hit; view && view != container.superview; view = view.superview) {
            if (DKRelatedBarOwnsRow(view)) return YES;
        }
        return NO;
    }
    return NO;
}

static void DKRelatedBarCollectColors(UIView *view, NSMutableArray<NSString *> *cleared, NSMutableArray<NSString *> *remaining) {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:DKRelatedBarGlass.class] || [subview isKindOfClass:DKPlaybackButtonContent.class]) continue;
        NSString *name = [NSString stringWithFormat:@"%@(%.0fx%.0f)", NSStringFromClass(subview.class),
            CGRectGetWidth(subview.bounds), CGRectGetHeight(subview.bounds)];
        if (DKAdjustBackgroundCleared(subview)) [cleared addObject:name];
        else if (DKRelatedBarColorVisible(subview.backgroundColor)) [remaining addObject:name];
        DKRelatedBarCollectColors(subview, cleared, remaining);
    }
}

NSString *DKRelatedBarBackgroundRowStatus(UIView *row) {
    NSMutableArray<NSString *> *cleared = [NSMutableArray array];
    NSMutableArray<NSString *> *remaining = [NSMutableArray array];
    DKRelatedBarCollectColors(row, cleared, remaining);
    DKRelatedBarGlass *glass = objc_getAssociatedObject(row, &kDKRelatedBarGlassKey);
    return [NSString stringWithFormat:@"      背景透明=%d 已清底色=[%@] 保留底色=[%@] 栏目玻璃=%@\n",
        DKPrefBool(DKKeyPlaybackBottomBarTransparent),
        [cleared componentsJoinedByString:@" "], [remaining componentsJoinedByString:@" "],
        glass.superview == row ? NSStringFromCGRect(glass.frame) : @"无"];
}
