#import "DKChatGlassStore.h"
#import "DKGlassGuard.h"
#import "DKImageOpaque.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKKeys.h"
#import "DKNoteBottomBarGeometry.h"
#import "DKNoteDetailGlassShared.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"

#import <math.h>
#import <objc/runtime.h>

@interface DKNoteNativeTopBar : UIView @end
@interface DKNoteNativeBottomBar : UIView @end

@interface DKNoteRelationButton : UIButton
@property (nonatomic, strong) id relationItem;
@end

static Class gDKNoteNativeTopBarClass;
static Class gDKNoteAuthorClass;
static Class gDKNoteRecommendClass;
static Class gDKNoteSegmentedClass;
static Class gDKNoteSegmentedCellClass;
static Class gDKNoteIndicatorClass;
static Class gDKNoteRelationClass;
static Class gDKNoteNativeBottomBarClass;
static Class gDKNoteNativeInputClass;
static NSHashTable<UIView *> *gDKNoteNativeTopBars;
static NSHashTable<UIView *> *gDKNoteNativeBottomBars;
static char kDKNoteNativeGlassStateKey;
static char kDKNoteNativeBottomGlassStateKey;

@interface DKNoteNativeParts : NSObject
@property (nonatomic, weak) UIImageView *back;
@property (nonatomic, weak) UIImageView *search;
@property (nonatomic, weak) UIView *author;
@property (nonatomic, weak) UIImageView *avatar;
@property (nonatomic, weak) UILabel *name;
@property (nonatomic, weak) DKNoteRelationButton *follow;
@property (nonatomic, weak) UIView *recommend;
@property (nonatomic, weak) UILabel *title;
@property (nonatomic, weak) UIView *segmented;
@property (nonatomic, weak) UIView *indicator;
@property (nonatomic, weak) UIView *separator;
- (UIView *)visibleMiddle;
@end

@implementation DKNoteNativeParts
- (UIView *)visibleMiddle {
    UIView *visible = nil;
    CGFloat alpha = 0.01;
    UIView *candidates[] = {self.author, self.recommend, self.segmented};
    for (UIView *candidate : candidates) {
        if (candidate.hidden || candidate.alpha <= alpha) continue;
        visible = candidate;
        alpha = candidate.alpha;
    }
    return visible;
}
@end

@interface DKNoteNativeGlassItem : NSObject
@property (nonatomic, weak) UIView *source;
@property (nonatomic) CGRect frame;
@end
@implementation DKNoteNativeGlassItem
@end

@interface DKNoteNativeGlassState : NSObject
@property (nonatomic, strong) DKNoteNativeParts *parts;
@property (nonatomic, weak) UIView *middle;
@property (nonatomic, weak) UIView *listHeader;
@property (nonatomic, strong) UIVisualEffectView *glassContainer;
@property (nonatomic, copy) NSArray<DKNoteNativeGlassItem *> *middleItems;
@property (nonatomic, strong) DKNoteNativeGlassItem *primaryItem;
@property (nonatomic) BOOL syncing;
@property (nonatomic) BOOL followBorderCleared;
// 2.0.7：上一次居中时返回/搜索图标的 identity 框（顶栏坐标），用于发现内容层晚一拍布局。
@property (nonatomic) CGRect appliedBackFrame;
@property (nonatomic) CGRect appliedSearchFrame;
@property (nonatomic) CGRect appliedAvatarFrame;
@property (nonatomic) BOOL resyncPending;
@end
@implementation DKNoteNativeGlassState
- (void)dealloc {
    DKAdjustFade(_listHeader, 1.0, CGSizeZero);
}
@end

static DKNoteNativeGlassState *DKNoteNativeState(UIView *bar) {
    return bar ? objc_getAssociatedObject(bar, &kDKNoteNativeGlassStateKey) : nil;
}

static UIView *DKNoteNativeBarForView(UIView *view) {
    for (UIView *node = view.superview; node; node = node.superview) {
        if ([node isKindOfClass:gDKNoteNativeTopBarClass]) return node;
    }
    return nil;
}

static DKNoteNativeParts *DKNoteReadNativeParts(UIView *bar, UIView *glassContainer) {
    DKNoteNativeParts *parts = [DKNoteNativeParts new];
    UIView *content = nil;
    for (UIView *child in bar.subviews) {
        if (child == glassContainer) continue;
        UIImageView *left = nil;
        UIImageView *right = nil;
        for (UIView *item in child.subviews) {
            if (![item isKindOfClass:UIImageView.class]) continue;
            UIImageView *image = (UIImageView *)item;
            CGFloat x = CGRectGetMidX(DKAdjustLayoutFrame(image));
            if (!left || x < CGRectGetMidX(DKAdjustLayoutFrame(left))) left = image;
            if (!right || x > CGRectGetMidX(DKAdjustLayoutFrame(right))) right = image;
        }
        if (left && right && left != right) {
            content = child;
            parts.back = left;
            parts.search = right;
            break;
        }
    }
    if (!content) return nil;

    for (UIView *child in bar.subviews) {
        if (child == content || child.class != UIView.class) continue;
        CGRect frame = DKAdjustLayoutFrame(child);
        if (CGRectGetHeight(frame) > 0.0 && CGRectGetHeight(frame) <= 1.0
            && CGRectGetWidth(frame) >= CGRectGetWidth(bar.bounds)
            && CGRectGetMaxY(frame) >= CGRectGetMaxY(bar.bounds) - 1.0) {
            parts.separator = child;
            break;
        }
    }

    // 内容容器下的中部容器承载三个相互淡化的状态视图。
    for (UIView *container in content.subviews) {
        for (UIView *item in container.subviews) {
            if ([item isKindOfClass:gDKNoteAuthorClass]) parts.author = item;
            else if ([item isKindOfClass:gDKNoteRecommendClass]) parts.recommend = item;
            else if ([item isKindOfClass:gDKNoteSegmentedClass]) parts.segmented = item;
        }
    }
    for (UIView *item in parts.author.subviews) {
        if ([item isKindOfClass:UIImageView.class]) parts.avatar = (UIImageView *)item;
        else if ([item isKindOfClass:UILabel.class]) parts.name = (UILabel *)item;
        else if ([item isKindOfClass:gDKNoteRelationClass]) parts.follow = (DKNoteRelationButton *)item;
    }
    for (UIView *item in parts.recommend.subviews) {
        if ([item isKindOfClass:UILabel.class]) parts.title = (UILabel *)item;
    }
    for (UIView *container in parts.segmented.subviews) {
        if (![container isKindOfClass:UICollectionView.class]) continue;
        for (UIView *item in container.subviews) {
            if ([item isKindOfClass:gDKNoteIndicatorClass]) parts.indicator = item;
        }
    }
    return parts;
}

static void DKNoteClearFollowBorder(DKNoteNativeGlassState *state) {
    CALayer *layer = state.parts.follow.layer;
    if (layer.borderWidth == 0.0) return;
    layer.borderWidth = 0.0;
    state.followBorderCleared = YES;
}

static void DKNoteRestoreNativeParts(DKNoteNativeGlassState *state, DKNoteNativeParts *current) {
    DKNoteNativeParts *old = state.parts;
    if (old.back != current.back) DKAdjustTransform(old.back, CGAffineTransformIdentity);
    if (old.search != current.search) DKAdjustTransform(old.search, CGAffineTransformIdentity);
    if (old.avatar != current.avatar) DKAdjustTransform(old.avatar, CGAffineTransformIdentity);
    if (old.name != current.name) DKAdjustTransform(old.name, CGAffineTransformIdentity);
    if (old.title != current.title) DKAdjustTransform(old.title, CGAffineTransformIdentity);
    if (old.follow != current.follow) {
        DKNoteRelationButton *follow = old.follow;
        DKAdjustTransform(follow, CGAffineTransformIdentity);
        if (state.followBorderCleared) {
            state.followBorderCleared = NO;
            follow.relationItem = follow.relationItem;
        }
    }
    if (old.separator != current.separator) DKAdjustFade(old.separator, 1.0, CGSizeZero);
    if (old.indicator != current.indicator) DKAdjustFade(old.indicator, 1.0, CGSizeZero);
}

static CGRect DKNoteNativeFrame(UIView *view, UIView *bar) {
    return view ? [view.superview convertRect:DKAdjustLayoutFrame(view) toView:bar] : CGRectZero;
}

static void DKNoteCenterNativeElement(UIView *view, CGRect glass, UIView *bar) {
    if (!view || !view.superview) return;
    CGRect frame = DKAdjustLayoutFrame(view);
    if (CGRectIsEmpty(frame)) {
        DKAdjustTransform(view, CGAffineTransformIdentity);
        return;
    }
    CGPoint center = CGPointMake(CGRectGetMidX(glass), CGRectGetMidY(glass));
    center = [view.superview convertPoint:center fromView:bar];
    DKAdjustTransform(view, CGAffineTransformMakeTranslation(center.x - CGRectGetMidX(frame), center.y - CGRectGetMidY(frame)));
}

// 图标按实际画出的像素居中：返回图片里的箭头不在 24pt 画布中间。没有位图时按图片框。
// 2.0.7：导出 1796716390 实证返回图标被平移了 tx=405、搜索图标 tx=28——内容层的子视图在顶栏
// layoutSubviews 之后才排布，读到的是未就位的框。正常居中只有十几 pt，超过阈值就是脱靶：
// 保持原位并返回 NO，由调用方延后重排。
static const CGFloat kDKNoteIconMaxShift = 64.0;

static BOOL DKNoteCenterNativeIcon(UIImageView *icon, CGRect glass, UIView *bar) {
    if (!icon) return YES;
    CGRect frame = DKAdjustLayoutFrame(icon);
    if (CGRectIsEmpty(frame) || !icon.superview) {
        DKAdjustTransform(icon, CGAffineTransformIdentity);
        return NO;
    }
    CGRect visible = DKImageOpaqueVisibleRect(icon);
    if (CGRectIsNull(visible) || CGRectIsEmpty(visible)
        || !CGRectContainsRect(CGRectInset(icon.bounds, -1.0, -1.0), visible)) {
        visible = icon.bounds;
    }
    CGPoint center = [icon.superview convertPoint:CGPointMake(CGRectGetMidX(glass), CGRectGetMidY(glass)) fromView:bar];
    CGFloat dx = center.x - CGRectGetMinX(frame) - CGRectGetMidX(visible);
    CGFloat dy = center.y - CGRectGetMinY(frame) - CGRectGetMidY(visible);
    if (!isfinite(dx) || !isfinite(dy) || fabs(dx) > kDKNoteIconMaxShift || fabs(dy) > kDKNoteIconMaxShift) {
        DKAdjustTransform(icon, CGAffineTransformIdentity);
        return NO;
    }
    CGAffineTransform want = CGAffineTransformMakeTranslation(dx, dy);
    DKAdjustTransform(icon, want);
    // 组合基线若曾被宿主或旧的脱靶结果污染，叠上去的仍会偏出玻璃：按实际落点核对，偏了就清基线重写。
    CGRect actual = [icon.superview convertRect:icon.frame toView:bar];
    if (fabs(CGRectGetMidX(actual) - CGRectGetMidX(glass)) > CGRectGetWidth(glass)
        || fabs(CGRectGetMidY(actual) - CGRectGetMidY(glass)) > CGRectGetHeight(glass)) {
        DKAdjustTransform(icon, CGAffineTransformIdentity);
        icon.transform = CGAffineTransformIdentity;
        DKAdjustTransform(icon, want);
    }
    return YES;
}

static CGRect DKNoteNativeCapsule(CGFloat x, CGFloat width, CGFloat centerY) {
    return CGRectMake(x, centerY - kDKNoteTopHeight * 0.5, width, kDKNoteTopHeight);
}

static CGFloat DKNoteTextWidth(UILabel *label) {
    if (!label) return 0.0;
    CGSize size = label.bounds.size;
    return MIN(size.width, [label sizeThatFits:CGSizeMake(CGFLOAT_MAX, size.height)].width);
}

static DKNoteNativeGlassItem *DKNoteNativeItem(UIView *source, CGRect frame) {
    DKNoteNativeGlassItem *item = [DKNoteNativeGlassItem new];
    item.source = source;
    item.frame = frame;
    return item;
}

static void DKNoteLayoutNativeAuthor(UIView *bar, DKNoteNativeParts *parts, CGFloat centerY,
                                     CGFloat cursor, CGFloat limit, NSMutableArray<DKNoteNativeGlassItem *> *items,
                                     BOOL *maskName) {
    UIImageView *avatar = parts.avatar;
    if (avatar && !avatar.hidden) {
        CGRect glass = DKNoteNativeCapsule(cursor, kDKNoteTopHeight, centerY);
        DKNoteCenterNativeElement(avatar, glass, bar);
        if (items) [items addObject:DKNoteNativeItem(avatar, glass)];
        cursor = CGRectGetMaxX(glass) + kDKNoteClusterGap;
    }

    DKNoteRelationButton *follow = parts.follow;
    CGRect followFrame = DKNoteNativeFrame(follow, bar);
    DKNoteNativeGlassItem *followItem = nil;
    if (follow && !follow.hidden && follow.alpha > 0.01 && !CGRectIsEmpty(followFrame)) {
        CGRect glass = DKNoteNativeCapsule(CGRectGetMinX(followFrame), CGRectGetWidth(followFrame), centerY);
        DKNoteCenterNativeElement(follow, glass, bar);
        if (items) followItem = DKNoteNativeItem(follow, glass);
        limit = MIN(limit, CGRectGetMinX(glass) - kDKNoteEdge);
    }

    UILabel *name = parts.name;
    CGFloat textWidth = DKNoteTextWidth(name);
    CGFloat wantedWidth = textWidth + 2.0 * kDKNoteNamePadding;
    CGFloat width = MIN(wantedWidth, limit - cursor);
    if (textWidth <= 0.0 || width <= 0.0 || name.hidden) {
        DKAdjustTransform(name, CGAffineTransformIdentity);
    } else {
        CGRect glass = DKNoteNativeCapsule(cursor, width, centerY);
        CGRect frame = DKNoteNativeFrame(name, bar);
        CGRect destination = CGRectMake(cursor + kDKNoteNamePadding, CGRectGetMinY(glass),
                                        CGRectGetWidth(frame), CGRectGetHeight(glass));
        DKNoteCenterNativeElement(name, destination, bar);
        if (items) [items addObject:DKNoteNativeItem(name, glass)];
        *maskName = width < wantedWidth;
    }
    if (followItem) [items addObject:followItem];
}

static UILabel *DKNoteFirstLabel(UIView *view) {
    for (UIView *child in view.subviews) {
        if (child.hidden) continue;
        if ([child isKindOfClass:UILabel.class]) return (UILabel *)child;
        UILabel *label = DKNoteFirstLabel(child);
        if (label) return label;
    }
    return nil;
}

static NSArray<DKNoteNativeGlassItem *> *DKNoteSegmentItems(UIView *bar, UIView *segmented, CGFloat centerY) {
    NSMutableArray<DKNoteNativeGlassItem *> *items = [NSMutableArray array];
    for (UIView *container in segmented.subviews) {
        if (![container isKindOfClass:UICollectionView.class]) continue;
        for (UIView *cell in container.subviews) {
            if (![cell isKindOfClass:gDKNoteSegmentedCellClass] || cell.hidden) continue;
            UILabel *label = DKNoteFirstLabel(cell);
            CGFloat textWidth = DKNoteTextWidth(label);
            if (textWidth <= 0.0) continue;
            CGRect cellFrame = DKNoteNativeFrame(cell, bar);
            CGRect text = [label textRectForBounds:label.bounds limitedToNumberOfLines:label.numberOfLines];
            CGFloat centerX = [label convertPoint:CGPointMake(CGRectGetMidX(text), CGRectGetMidY(text)) toView:bar].x;
            // 两侧以文字为中心收边，相邻胶囊至少留出一份簇间距。
            CGRect inset = CGRectInset(cellFrame, kDKNoteClusterGap * 0.5, 0.0);
            CGFloat limit = MIN(centerX - CGRectGetMinX(inset), CGRectGetMaxX(inset) - centerX);
            CGFloat halfWidth = MIN(textWidth * 0.5 + kDKNoteNamePadding, limit);
            if (halfWidth <= 0.0) continue;
            [items addObject:DKNoteNativeItem(cell, DKNoteNativeCapsule(centerX - halfWidth, 2.0 * halfWidth, centerY))];
        }
    }
    [items sortUsingComparator:^NSComparisonResult(DKNoteNativeGlassItem *lhs, DKNoteNativeGlassItem *rhs) {
        CGFloat a = CGRectGetMidX(lhs.frame), b = CGRectGetMidX(rhs.frame);
        return a < b ? NSOrderedAscending : a > b ? NSOrderedDescending : NSOrderedSame;
    }];
    return items;
}

static DKNoteNativeGlassItem *DKNoteNearestItem(DKNoteNativeGlassItem *item, NSArray<DKNoteNativeGlassItem *> *items) {
    DKNoteNativeGlassItem *nearest = nil;
    CGFloat best = CGFLOAT_MAX;
    for (DKNoteNativeGlassItem *candidate in items) {
        if (candidate == item) continue;
        CGFloat dx = CGRectGetMidX(candidate.frame) - CGRectGetMidX(item.frame);
        CGFloat dy = CGRectGetMidY(candidate.frame) - CGRectGetMidY(item.frame);
        CGFloat distance = dx * dx + dy * dy;
        if (distance >= best) continue;
        nearest = candidate;
        best = distance;
    }
    return nearest;
}

API_AVAILABLE(ios(26.0))
static void DKNotePairNativeGlass(DKChatGlassStore *store, UIView *carrier, DKNoteNativeGlassState *state,
                                  NSArray<DKNoteNativeGlassItem *> *middle, DKNoteNativeGlassItem *primary,
                                  NSArray<DKNoteNativeGlassItem *> *layout) {
    NSArray<DKNoteNativeGlassItem *> *old = state.middleItems;
    NSMutableArray<DKNoteNativeGlassItem *> *exits = [old mutableCopy];
    NSMutableArray<DKNoteNativeGlassItem *> *entries = [middle mutableCopy];
    if (state.primaryItem && primary) {
        NSInteger from = [old indexOfObjectIdenticalTo:state.primaryItem];
        NSInteger to = [middle indexOfObjectIdenticalTo:primary];
        NSInteger last = MIN((NSInteger)old.count - from, (NSInteger)middle.count - to);
        // 相同的相对下标表示主玻璃同侧、距主玻璃同序的槽位。
        for (NSInteger offset = -MIN(from, to); offset < last; offset++) {
            DKNoteNativeGlassItem *outgoing = old[from + offset];
            DKNoteNativeGlassItem *incoming = middle[to + offset];
            if ([store moveSlotFromSource:outgoing.source toSource:incoming.source]) {
                [exits removeObjectIdenticalTo:outgoing];
                [entries removeObjectIdenticalTo:incoming];
            }
        }
    }
    for (DKNoteNativeGlassItem *item in exits) {
        DKNoteNativeGlassItem *nearest = DKNoteNearestItem(item, layout);
        if (nearest) [store retireGlassFor:item.source toFrame:nearest.frame];
    }
    for (DKNoteNativeGlassItem *item in entries) {
        DKNoteNativeGlassItem *nearest = DKNoteNearestItem(item, layout);
        if (nearest) [store prepareGlassFor:item.source in:carrier fromFrame:nearest.frame];
    }
}

API_AVAILABLE(ios(26.0))
static UIView *DKNoteGlassCarrier(UIView *bar, DKNoteNativeGlassState *state) {
    UIVisualEffectView *container = state.glassContainer;
    if (!container) {
        [UIView performWithoutAnimation:^{
            UIVisualEffectView *view = [[UIVisualEffectView alloc] initWithFrame:bar.bounds];
            view.userInteractionEnabled = NO;
            [bar insertSubview:view atIndex:0];
            state.glassContainer = view;
        }];
        container = state.glassContainer;
    }
    // The glass group otherwise inherits the search shell's light traits,
    // including when the actual note and its controls use dark appearance.
    container.overrideUserInterfaceStyle = DKNotePageStyle(bar);
    container.frame = bar.bounds;
    if (!container.effect && !CGRectIsEmpty(container.bounds)) {
        UIGlassContainerEffect *effect = [UIGlassContainerEffect new];
        effect.spacing = kDKNoteGlassMergeSpacing;
        [UIView performWithoutAnimation:^{ container.effect = effect; }];
    }
    return container.contentView;
}

static void DKNoteSyncListHeader(UIView *bar, DKNoteNativeGlassState *state, BOOL segmented) {
    UIView *header = nil;
    if (segmented) {
        for (UIView *child in DKNoteScrollerForBar(bar).subviews) {
            if ([child isKindOfClass:gDKNoteSegmentedClass]) {
                header = child;
                break;
            }
        }
    }
    if (header != state.listHeader) {
        DKAdjustFade(state.listHeader, 1.0, CGSizeZero);
        state.listHeader = header;
    }
    DKAdjustFade(header, 0.0, CGSizeZero);
}

API_AVAILABLE(ios(26.0))
static void DKNoteApplyNativeGlass(UIView *bar, DKNoteNativeGlassState *state, DKNoteNativeParts *parts,
                                     UIView *middle, BOOL animate) {
    state.syncing = YES;
    DKNoteRestoreNativeParts(state, parts);
    state.parts = parts;
    state.middle = middle;

    DKChatGlassStore *store = [DKChatGlassStore storeForOwner:bar create:YES];
    [store beginWithClear:DKPrefBool(DKKeyNoteDetailGlassClear) style:DKNotePageStyle(bar)
       animateSlotChanges:animate];
    [store clearBackingOfView:bar];
    DKAdjustFade(parts.separator, 0.0, CGSizeZero);
    DKAdjustFade(parts.indicator, 0.0, CGSizeZero);
    DKNoteClearFollowBorder(state);

    CGFloat centerY = CGRectGetMidY(DKNoteNativeFrame(parts.back, bar));
    CGRect back = DKNoteNativeCapsule(CGRectGetMinX(bar.bounds) + kDKNoteEdge, kDKNoteTopHeight, centerY);
    CGRect search = DKNoteNativeCapsule(CGRectGetMaxX(bar.bounds) - kDKNoteEdge - kDKNoteTopHeight, kDKNoteTopHeight, centerY);
    BOOL backOK = DKNoteCenterNativeIcon(parts.back, back, bar);
    BOOL searchOK = DKNoteCenterNativeIcon(parts.search, search, bar);
    state.appliedBackFrame = DKNoteNativeFrame(parts.back, bar);
    state.appliedSearchFrame = DKNoteNativeFrame(parts.search, bar);
    state.appliedAvatarFrame = DKNoteNativeFrame(parts.avatar, bar);
    if (!backOK || !searchOK) state.appliedBackFrame = CGRectNull;
    DKNoteNativeGlassItem *backItem = DKNoteNativeItem(parts.back, back);
    DKNoteNativeGlassItem *searchItem = !parts.search.hidden && parts.search.alpha > 0.01
        ? DKNoteNativeItem(parts.search, search) : nil;

    BOOL author = middle && middle == parts.author;
    BOOL segmented = middle && middle == parts.segmented;
    BOOL maskName = NO;
    NSMutableArray<DKNoteNativeGlassItem *> *authorItems = author ? [NSMutableArray arrayWithCapacity:3] : nil;
    DKNoteLayoutNativeAuthor(bar, parts, centerY, CGRectGetMaxX(back) + kDKNoteClusterGap,
                             CGRectGetMinX(search) - kDKNoteEdge, authorItems, &maskName);
    NSArray<DKNoteNativeGlassItem *> *middleItems = @[];
    DKNoteNativeGlassItem *primary = nil;

    if (author) {
        middleItems = authorItems;
        for (DKNoteNativeGlassItem *item in middleItems) if (item.source == parts.name) primary = item;
    } else if (middle && middle == parts.recommend) {
        CGRect frame = DKNoteNativeFrame(parts.title, bar);
        CGFloat textWidth = DKNoteTextWidth(parts.title);
        if (textWidth > 0.0) {
            CGFloat width = textWidth + 2.0 * kDKNoteNamePadding;
            CGRect glass = DKNoteNativeCapsule(CGRectGetMidX(frame) - width * 0.5, width, centerY);
            DKNoteCenterNativeElement(parts.title, glass, bar);
            primary = DKNoteNativeItem(parts.title, glass);
            middleItems = @[primary];
        }
    } else if (segmented) {
        middleItems = DKNoteSegmentItems(bar, parts.segmented, centerY);
        primary = middleItems.firstObject;
    }

    NSMutableArray<DKNoteNativeGlassItem *> *layout = [NSMutableArray arrayWithObject:backItem];
    [layout addObjectsFromArray:middleItems];
    if (searchItem) [layout addObject:searchItem];
    UIView *carrier = DKNoteGlassCarrier(bar, state);
    if (animate) DKNotePairNativeGlass(store, carrier, state, middleItems, primary, layout);
    NSMutableArray<DKNoteGlassHit *> *hits = [NSMutableArray arrayWithCapacity:layout.count];
    for (DKNoteNativeGlassItem *item in layout) {
        UIView *source = item.source;
        UIVisualEffectView *glass = [store placeGlassFor:source in:carrier frame:item.frame shape:DKChatGlassShapeRounded
                                                  radius:kDKNoteTopHeight * 0.5 interactive:YES tint:nil];
        if (!glass) continue;
        DKNoteStyleGlass(glass, bar, kDKNoteTopHeight * 0.5);
        if (author || item == backItem || item == searchItem) {
            [hits addObject:[DKNoteGlassHit hitWithRect:item.frame target:source]];
        }
        if (author && maskName && item == primary) [store maskView:source toGlass:glass];
    }
    state.middleItems = middleItems;
    state.primaryItem = primary;
    DKNoteSetGlassHits(bar, hits);
    DKNoteSetContentOverflow(bar, YES);
    [store end];
    DKNoteSyncListHeader(bar, state, segmented);
    DKNoteSetSegmentedOverflow(bar, segmented);
    state.syncing = NO;
}

static CAPropertyAnimation *DKNoteOpacityAnimation(UIView *view) {
    for (NSString *key in view.layer.animationKeys) {
        CAAnimation *animation = [view.layer animationForKey:key];
        if ([animation isKindOfClass:CAPropertyAnimation.class]
            && [((CAPropertyAnimation *)animation).keyPath isEqualToString:@"opacity"]
            && animation.duration > 0.0) return (CAPropertyAnimation *)animation;
    }
    return nil;
}

API_AVAILABLE(ios(26.0))
static void DKNoteSyncNativeTopBar(UIView *bar);

// 内容层（返回/搜索/作者信息）在顶栏 layoutSubviews 之后才完成自己的布局，同一拍里读到的可能是
// 上一帧或未就位的框。每次应用后下一个 runloop 对账一次：图标框变了或上次脱靶就重排。
// 每次最多挂一个待办，对账一致即停，不会形成循环。
API_AVAILABLE(ios(26.0))
static void DKNoteScheduleResync(UIView *bar, DKNoteNativeGlassState *state) {
    if (!bar || !state || state.resyncPending) return;
    state.resyncPending = YES;
    __weak UIView *weakBar = bar;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *strongBar = weakBar;
        DKNoteNativeGlassState *current = DKNoteNativeState(strongBar);
        if (!strongBar || !current) return;
        current.resyncPending = NO;
        DKNoteNativeParts *parts = current.parts;
        if (!parts || !strongBar.window) return;
        CGRect backNow = DKNoteNativeFrame(parts.back, strongBar);
        CGRect searchNow = DKNoteNativeFrame(parts.search, strongBar);
        CGRect avatarNow = DKNoteNativeFrame(parts.avatar, strongBar);
        BOOL stale = current.glassContainer.overrideUserInterfaceStyle != DKNotePageStyle(strongBar)
            || CGRectIsNull(current.appliedBackFrame)
            || fabs(CGRectGetMidX(avatarNow) - CGRectGetMidX(current.appliedAvatarFrame)) > 0.5
            || fabs(CGRectGetMidY(avatarNow) - CGRectGetMidY(current.appliedAvatarFrame)) > 0.5
            || fabs(CGRectGetMidX(backNow) - CGRectGetMidX(current.appliedBackFrame)) > 0.5
            || fabs(CGRectGetMidY(backNow) - CGRectGetMidY(current.appliedBackFrame)) > 0.5
            || fabs(CGRectGetMidX(searchNow) - CGRectGetMidX(current.appliedSearchFrame)) > 0.5
            || fabs(CGRectGetMidY(searchNow) - CGRectGetMidY(current.appliedSearchFrame)) > 0.5;
        if (!stale || CGRectIsEmpty(backNow)) return;
        DKNoteSyncNativeTopBar(strongBar);
    });
}

API_AVAILABLE(ios(26.0))
static void DKNoteSyncNativeTopBar(UIView *bar) {
    DKNoteNativeGlassState *state = DKNoteNativeState(bar);
    if (state.syncing) return;
    if (DKNoteGlassEnabled() && CGRectGetWidth(bar.bounds) > 0.0) {
        // 先让内容层把自己的子视图排好，再读框；否则首帧拿到的是未就位的图标位置。
        for (UIView *child in bar.subviews) {
            if (child == state.glassContainer) continue;
            [child layoutIfNeeded];
        }
    }
    DKNoteNativeParts *parts = DKNoteGlassEnabled() ? DKNoteReadNativeParts(bar, state.glassContainer) : nil;
    if (!parts) {
        if (!state) return;
        [UIView performWithoutAnimation:^{
            state.syncing = YES;
            [DKChatGlassStore removeStoreForOwner:bar];
            [state.glassContainer removeFromSuperview];
            DKNoteRestoreNativeParts(state, nil);
            DKNoteSyncListHeader(bar, state, NO);
            DKNoteSetSegmentedOverflow(bar, NO);
            DKNoteSetGlassHits(bar, nil);
            DKNoteSetContentOverflow(bar, NO);
            objc_setAssociatedObject(bar, &kDKNoteNativeGlassStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }];
        return;
    }
    if (!state) {
        state = [DKNoteNativeGlassState new];
        objc_setAssociatedObject(bar, &kDKNoteNativeGlassStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    UIView *middle = parts.visibleMiddle;
    BOOL changed = state.parts && middle != state.middle;
    BOOL inherited = UIView.inheritedAnimationDuration > 0.0;
    if (changed && !inherited) {
        CAPropertyAnimation *opacity = DKNoteOpacityAnimation(middle) ?: DKNoteOpacityAnimation(state.middle);
        if (opacity) {
            CAMediaTimingFunction *curve = opacity.timingFunction ?: [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionDefault];
            float first[2], second[2];
            [curve getControlPointAtIndex:1 values:first];
            [curve getControlPointAtIndex:2 values:second];
            UICubicTimingParameters *timing = [[UICubicTimingParameters alloc]
                initWithControlPoint1:CGPointMake(first[0], first[1]) controlPoint2:CGPointMake(second[0], second[1])];
            UIViewPropertyAnimator *animator = [[UIViewPropertyAnimator alloc] initWithDuration:opacity.duration timingParameters:timing];
            [animator addAnimations:^{ DKNoteApplyNativeGlass(bar, state, parts, middle, YES); }];
            [animator startAnimation];
            DKNoteScheduleResync(bar, state);
            return;
        }
    }
    DKNoteApplyNativeGlass(bar, state, parts, middle, changed && inherited);
    DKNoteScheduleResync(bar, state);
}

void DKNoteRefreshNativeTopBars(void) {
    if (@available(iOS 26.0, *)) {
        for (UIView *bar in gDKNoteNativeTopBars.allObjects) DKNoteSyncNativeTopBar(bar);
    }
}

#pragma mark - 40.4 原生图文详情底栏（AWEKnowledgeRichContentImpl.FullPageFeedBottomBarView）

@interface DKNoteNativeBottomGlassState : NSObject
@property (nonatomic, strong) UIVisualEffectView *glassContainer;
@property (nonatomic, weak) UIView *separator;
@property (nonatomic, weak) UIView *content;
@property (nonatomic, weak) UIView *inputView;
@property (nonatomic, strong) UIControl *inputHit;
@property (nonatomic, weak) UIView *inputActionView;
@property (nonatomic, weak) UIStackView *actionsStack;
@property (nonatomic) CGRect inputGlassFrame;
@property (nonatomic) CGRect actionsGlassFrame;
@property (nonatomic) CGRect appliedInputFrame;
@property (nonatomic) CGRect appliedStackFrame;
@property (nonatomic) BOOL syncing;
@property (nonatomic) BOOL resyncPending;
@end

@implementation DKNoteNativeBottomGlassState

- (void)openComment:(UIControl *)sender {
    UIView *input = self.inputView;
    UIView *target = self.inputActionView;
    if (!input.window || input.window != sender.window || input.hidden || input.alpha <= 0.01
        || !input.userInteractionEnabled || ![target isDescendantOfView:input]) return;
    DKInsInvokeNativeTapOnView(target);
}
@end

// FullPageFeedCommentInputView 只负责展示，真正的编辑器是详情根视图的兄弟层。
// 用胶囊的完整点击区触发输入入口自身的单击动作，手指移出时由 UIControl 取消。
static BOOL DKNoteHasInputTap(UIView *view) {
    for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
        if (gesture.enabled && [gesture isKindOfClass:UITapGestureRecognizer.class]
            && ((UITapGestureRecognizer *)gesture).numberOfTapsRequired == 1) return YES;
    }
    return NO;
}

static DKNoteNativeBottomGlassState *DKNoteNativeBottomState(UIView *bar) {
    return bar ? objc_getAssociatedObject(bar, &kDKNoteNativeBottomGlassStateKey) : nil;
}

API_AVAILABLE(ios(26.0))
static UIView *DKNoteBottomGlassCarrier(UIView *bar, DKNoteNativeBottomGlassState *state) {
    UIVisualEffectView *container = state.glassContainer;
    if (!container || container.superview != bar) {
        [container removeFromSuperview];
        [UIView performWithoutAnimation:^{
            UIVisualEffectView *view = [[UIVisualEffectView alloc] initWithEffect:nil];
            view.frame = bar.bounds;
            view.userInteractionEnabled = NO;
            [bar insertSubview:view atIndex:0];
            state.glassContainer = view;
        }];
        container = state.glassContainer;
    }
    container.overrideUserInterfaceStyle = DKNotePageStyle(bar);
    container.frame = bar.bounds;
    if (!container.effect && !CGRectIsEmpty(container.bounds)) {
        UIGlassContainerEffect *effect = [UIGlassContainerEffect new];
        effect.spacing = kDKNoteGlassMergeSpacing;
        [UIView performWithoutAnimation:^{ container.effect = effect; }];
    }
    return container.contentView;
}

static void DKNoteFindNativeBottomParts(UIView *bar, UIView *glassContainer,
                                        UIView **outSeparator, UIView **outContent,
                                        UIView **outInput, UIStackView **outStack) {
    UIView *separator = nil;
    UIView *content = nil;
    UIView *inputView = nil;
    UIStackView *stackView = nil;
    for (UIView *child in bar.subviews) {
        if (child == glassContainer) continue;
        CGRect frame = DKAdjustLayoutFrame(child);
        if (!separator && child.subviews.count == 0 && CGRectGetHeight(frame) > 0.0 && CGRectGetHeight(frame) <= 1.2
            && CGRectGetWidth(frame) >= CGRectGetWidth(bar.bounds) * 0.8) {
            separator = child;
            continue;
        }
        UIView *foundInput = nil;
        UIStackView *foundStack = nil;
        for (UIView *sub in child.subviews) {
            if (!foundInput && ((gDKNoteNativeInputClass && [sub isKindOfClass:gDKNoteNativeInputClass])
                || [NSStringFromClass(sub.class) hasSuffix:@"FullPageFeedCommentInputView"])) {
                foundInput = sub;
            } else if (!foundStack && [sub isKindOfClass:UIStackView.class]) {
                foundStack = (UIStackView *)sub;
            }
        }
        if (foundInput && foundStack) {
            content = child;
            inputView = foundInput;
            stackView = foundStack;
        }
    }
    if (outSeparator) *outSeparator = separator;
    if (outContent) *outContent = content;
    if (outInput) *outInput = inputView;
    if (outStack) *outStack = stackView;
}

API_AVAILABLE(ios(26.0))
static void DKNoteSyncNativeBottomBar(UIView *bar);

API_AVAILABLE(ios(26.0))
static void DKNoteScheduleBottomResync(UIView *bar, DKNoteNativeBottomGlassState *state) {
    if (!bar || !state || state.resyncPending) return;
    state.resyncPending = YES;
    __weak UIView *weakBar = bar;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *strongBar = weakBar;
        DKNoteNativeBottomGlassState *current = DKNoteNativeBottomState(strongBar);
        if (!strongBar || !current) return;
        current.resyncPending = NO;
        if (!strongBar.window || !current.inputView || !current.actionsStack) return;
        CGRect inNow = DKNoteNativeFrame(current.inputView, strongBar);
        CGRect stNow = DKNoteNativeFrame(current.actionsStack, strongBar);
        BOOL stale = current.glassContainer.overrideUserInterfaceStyle != DKNotePageStyle(strongBar)
            || fabs(CGRectGetMidX(inNow) - CGRectGetMidX(current.appliedInputFrame)) > 0.5
            || fabs(CGRectGetMidY(inNow) - CGRectGetMidY(current.appliedInputFrame)) > 0.5
            || fabs(CGRectGetWidth(inNow) - CGRectGetWidth(current.appliedInputFrame)) > 0.5
            || fabs(CGRectGetMidX(stNow) - CGRectGetMidX(current.appliedStackFrame)) > 0.5
            || fabs(CGRectGetMidY(stNow) - CGRectGetMidY(current.appliedStackFrame)) > 0.5
            || fabs(CGRectGetWidth(stNow) - CGRectGetWidth(current.appliedStackFrame)) > 0.5;
        if (stale && !CGRectIsEmpty(inNow) && !CGRectIsEmpty(stNow)) {
            DKNoteSyncNativeBottomBar(strongBar);
        }
    });
}

API_AVAILABLE(ios(26.0))
static void DKNoteRestoreNativeBottomBar(UIView *bar, DKNoteNativeBottomGlassState *state) {
    if (!state) return;
    [UIView performWithoutAnimation:^{
        state.syncing = YES;
        [DKChatGlassStore removeStoreForOwner:bar];
        [state.glassContainer removeFromSuperview];
        [state.inputHit removeFromSuperview];
        if (state.separator) DKAdjustFade(state.separator, 1.0, CGSizeZero);
        if (state.inputView) DKAdjustTransform(state.inputView, CGAffineTransformIdentity);
        if (state.actionsStack) DKAdjustTransform(state.actionsStack, CGAffineTransformIdentity);
        DKNoteSetGlassHits(bar, nil);
        DKNoteSetContentOverflow(bar, NO);
        objc_setAssociatedObject(bar, &kDKNoteNativeBottomGlassStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }];
}

API_AVAILABLE(ios(26.0))
static void DKNoteSyncNativeBottomBar(UIView *bar) {
    DKNoteNativeBottomGlassState *state = DKNoteNativeBottomState(bar);
    if (state.syncing) return;
    if (!DKNoteGlassEnabled() || CGRectGetWidth(bar.bounds) <= 0.0) {
        DKNoteRestoreNativeBottomBar(bar, state);
        return;
    }
    for (UIView *child in bar.subviews) {
        if (child == state.glassContainer) continue;
        [child layoutIfNeeded];
    }
    UIView *separator = nil;
    UIView *content = nil;
    UIView *inputView = nil;
    UIStackView *actionsStack = nil;
    DKNoteFindNativeBottomParts(bar, state.glassContainer, &separator, &content, &inputView, &actionsStack);
    if (!content || !inputView || !actionsStack) {
        DKNoteRestoreNativeBottomBar(bar, state);
        return;
    }
    CGRect rawInput = DKNoteNativeFrame(inputView, bar);
    CGRect rawStack = DKNoteNativeFrame(actionsStack, bar);
    DKNoteBottomCapsuleLayout layout = DKNoteComputeBottomCapsules(
        CGRectGetWidth(bar.bounds),
        CGRectGetMinX(rawInput), CGRectGetMinY(rawInput), CGRectGetWidth(rawInput), CGRectGetHeight(rawInput),
        CGRectGetMinX(rawStack), CGRectGetMinY(rawStack), CGRectGetWidth(rawStack), CGRectGetHeight(rawStack));
    if (!layout.valid) {
        DKNoteScheduleBottomResync(bar, state);
        return;
    }
    if (!state) {
        state = [DKNoteNativeBottomGlassState new];
        objc_setAssociatedObject(bar, &kDKNoteNativeBottomGlassStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    state.syncing = YES;
    if (state.separator && state.separator != separator) DKAdjustFade(state.separator, 1.0, CGSizeZero);
    if (state.inputView && state.inputView != inputView) DKAdjustTransform(state.inputView, CGAffineTransformIdentity);
    if (state.actionsStack && state.actionsStack != actionsStack) DKAdjustTransform(state.actionsStack, CGAffineTransformIdentity);

    state.separator = separator;
    state.content = content;
    state.inputView = inputView;
    state.actionsStack = actionsStack;
    state.appliedInputFrame = rawInput;
    state.appliedStackFrame = rawStack;

    CGRect inputRect = CGRectMake(layout.inputX, layout.inputY, layout.inputWidth, layout.inputHeight);
    CGRect actionsRect = CGRectMake(layout.actionsX, layout.actionsY, layout.actionsWidth, layout.actionsHeight);
    state.inputGlassFrame = inputRect;
    state.actionsGlassFrame = actionsRect;
    if (!state.inputHit) {
        UIControl *hit = [UIControl new];
        hit.isAccessibilityElement = NO;
        [hit addTarget:state action:@selector(openComment:) forControlEvents:UIControlEventTouchUpInside];
        [bar insertSubview:hit belowSubview:content];
        state.inputHit = hit;
    }
    state.inputHit.frame = inputRect;

    DKChatGlassStore *store = [DKChatGlassStore storeForOwner:bar create:YES];
    [store beginWithClear:DKPrefBool(DKKeyNoteDetailGlassClear) style:DKNotePageStyle(bar)];
    [store clearBackingOfView:bar];
    [store clearBackingOfView:content];
    [store clearBackingOfView:inputView];
    if (separator) DKAdjustFade(separator, 0.0, CGSizeZero);

    CGFloat inDx = (CGRectGetMinX(inputRect) + 6.0) - CGRectGetMinX(rawInput);
    CGFloat inDy = CGRectGetMidY(inputRect) - CGRectGetMidY(rawInput);
    DKAdjustTransform(inputView, CGAffineTransformMakeTranslation(inDx, inDy));

    CGAffineTransform stackTransform = CGAffineTransformConcat(
        CGAffineTransformMakeScale(layout.stackScale, layout.stackScale),
        CGAffineTransformMakeTranslation(layout.stackTx, layout.stackTy));
    DKAdjustTransform(actionsStack, stackTransform);

    UIView *carrier = DKNoteBottomGlassCarrier(bar, state);
    CGFloat radius = layout.inputHeight * 0.5;
    UIVisualEffectView *inGlass = [store placeGlassFor:inputView in:carrier frame:inputRect
                                                 shape:DKChatGlassShapeRounded radius:radius interactive:YES tint:nil];
    DKNoteStyleGlass(inGlass, bar, radius);
    UIVisualEffectView *actGlass = [store placeGlassFor:actionsStack in:carrier frame:actionsRect
                                                  shape:DKChatGlassShapeRounded radius:radius interactive:YES tint:nil];
    DKNoteStyleGlass(actGlass, bar, radius);

    NSMutableArray<DKNoteGlassHit *> *hits = [NSMutableArray arrayWithObject:
        [DKNoteGlassHit hitWithRect:inputRect target:inputView]];
    NSArray<UIView *> *items = actionsStack.arrangedSubviews.count > 0 ? actionsStack.arrangedSubviews : actionsStack.subviews;
    NSMutableArray<UIView *> *visibleItems = [NSMutableArray arrayWithCapacity:items.count];
    for (UIView *item in items) {
        if (!item.hidden && item.alpha > 0.01) [visibleItems addObject:item];
    }
    if (visibleItems.count > 0) {
        CGFloat segW = CGRectGetWidth(actionsRect) / (CGFloat)visibleItems.count;
        for (NSUInteger i = 0; i < visibleItems.count; i++) {
            CGRect seg = CGRectMake(CGRectGetMinX(actionsRect) + segW * (CGFloat)i,
                                    CGRectGetMinY(actionsRect), segW, CGRectGetHeight(actionsRect));
            [hits addObject:[DKNoteGlassHit hitWithRect:seg target:visibleItems[i]]];
        }
    }
    DKNoteSetGlassHits(bar, hits);
    DKNoteSetContentOverflow(bar, YES);
    [store end];
    state.syncing = NO;
    DKNoteScheduleBottomResync(bar, state);
}

void DKNoteRefreshNativeBottomBars(void) {
    if (@available(iOS 26.0, *)) {
        for (UIView *bar in gDKNoteNativeBottomBars.allObjects) DKNoteSyncNativeBottomBar(bar);
    }
}

%group DKNoteNativeBottomBarHooks
%hook DKNoteNativeBottomBar
- (void)layoutSubviews {
    %orig;
    if (!NSThread.isMainThread) return;
    if (@available(iOS 26.0, *)) {
        [gDKNoteNativeBottomBars addObject:self];
        DKNoteSyncNativeBottomBar(self);
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *result = %orig;
    if (!NSThread.isMainThread || !DKNoteGlassEnabled()) return result;
    DKNoteNativeBottomGlassState *state = DKNoteNativeBottomState(self);
    if (!state || CGRectIsEmpty(state.inputGlassFrame)) return result;
    if (CGRectContainsPoint(state.inputGlassFrame, point)) {
        UIView *input = DKNoteGlassTargetAtPoint(self, point);
        if (!input) return result;
        if ([input isKindOfClass:UIControl.class] && ((UIControl *)input).allTargets.count) return input;
        UIView *target = DKNoteHasInputTap(input) ? input : nil;
        if (!target) {
            for (UIView *child in input.subviews) {
                if (child.hidden || child.alpha <= 0.01 || !DKNoteHasInputTap(child)) continue;
                target = child;
                break;
            }
        }
        if (!target) return [result isDescendantOfView:input] ? result : input;
        state.inputActionView = target;
        return state.inputHit;
    }
    if (!CGRectContainsPoint(state.actionsGlassFrame, point)) {
        // 胶囊外空白缝隙与底部安全区直接透传给底层评论列表滚动
        return nil;
    }
    if (result && result != self && result != state.content) return result;
    return DKNoteGlassTargetAtPoint(self, point) ?: result;
}
%end
%end

%group DKNoteNativeTopBarHooks
%hook DKNoteNativeTopBar
- (void)layoutSubviews {
    %orig;
    if (!NSThread.isMainThread) return;
    if (@available(iOS 26.0, *)) {
        [gDKNoteNativeTopBars addObject:self];
        DKNoteSyncNativeTopBar(self);
    }
}

- (void)animatedChange:(NSInteger)type {
    %orig;
    if (!NSThread.isMainThread || !DKNoteGlassEnabled()) return;
    if (@available(iOS 26.0, *)) {
        DKNoteNativeGlassState *state = DKNoteNativeState(self);
        if (state.parts.visibleMiddle != state.middle) DKNoteSyncNativeTopBar(self);
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *result = %orig;
    return result && NSThread.isMainThread ? DKNoteGlassTargetAtPoint(self, point) ?: result : result;
}
%end
%end

%group DKNoteRelationButtonHooks
%hook DKNoteRelationButton
- (void)setRelationItem:(id)item {
    %orig;
    if (!NSThread.isMainThread || !DKNoteGlassEnabled()) return;
    UIView *bar = DKNoteNativeBarForView(self);
    DKNoteNativeGlassState *state = DKNoteNativeState(bar);
    if (state.syncing) return;
    if (state.parts.follow == self) DKNoteClearFollowBorder(state);
    [bar setNeedsLayout];
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (%orig) return YES;
    if (!NSThread.isMainThread) return NO;
    // UIButton 松手时再次判断是否在按钮内，沿用顶栏的玻璃命中范围。
    UIView *bar = DKNoteNativeBarForView(self);
    return bar && DKNoteGlassTargetAtPoint(bar, [self convertPoint:point toView:bar]) == self;
}
%end
%end

%ctor {
    if (!DKGlassOSAvailable()) return;
    gDKNoteNativeTopBarClass = objc_getClass("AWEKnowledgeRichContentImpl.FullPageFeedTopBarView");
    gDKNoteNativeBottomBarClass = objc_getClass("AWEKnowledgeRichContentImpl.FullPageFeedBottomBarView");
    gDKNoteNativeInputClass = objc_getClass("AWEKnowledgeRichContentImpl.FullPageFeedCommentInputView");
    if (gDKNoteNativeTopBarClass) {
        gDKNoteAuthorClass = objc_getClass("_TtCC27AWEKnowledgeRichContentImpl22FullPageFeedTopBarView19AuthorContainerView");
        gDKNoteRecommendClass = objc_getClass("_TtCC27AWEKnowledgeRichContentImpl22FullPageFeedTopBarView22RecommendContainerView");
        gDKNoteSegmentedClass = objc_getClass("IESSegmentedControl");
        gDKNoteSegmentedCellClass = objc_getClass("IESSegmentedItemCell");
        gDKNoteIndicatorClass = objc_getClass("IESSegmentedIndicator");
        Class relationClass = objc_getClass("AWEKnowledgeRichContentImpl.FullPageFeedRelationButton");
        if (class_getInstanceMethod(relationClass, @selector(setRelationItem:))
            && class_getInstanceMethod(relationClass, @selector(relationItem))) gDKNoteRelationClass = relationClass;
        gDKNoteNativeTopBars = [NSHashTable weakObjectsHashTable];
        %init(DKNoteNativeTopBarHooks, DKNoteNativeTopBar=gDKNoteNativeTopBarClass);
        DKNoteInstallSegmentedOverflowHooks();
        if (gDKNoteRelationClass) %init(DKNoteRelationButtonHooks, DKNoteRelationButton=gDKNoteRelationClass);
    }
    if (gDKNoteNativeBottomBarClass) {
        gDKNoteNativeBottomBars = [NSHashTable weakObjectsHashTable];
        %init(DKNoteNativeBottomBarHooks, DKNoteNativeBottomBar=gDKNoteNativeBottomBarClass);
    }
}
