#import "DKProfileClean.h"
#import "DKProfileMixGeometry.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import <objc/message.h>
#import <objc/runtime.h>

@interface AWEProfileMixCollectionView : UICollectionView @end
@interface AWEProfileMixViewController : UIViewController @end
@interface AWEProfileMixCollectionViewCell : UICollectionViewCell
@property (nonatomic, strong) AWEProfileMixViewController *mixViewController;
@end
@interface AWEProfileMixItemCollectionViewCell : UICollectionViewCell
@property (nonatomic, readonly) UILabel *titleLabel;
@end
@interface AWEProfileMixScrollTailView : UIView @end
@interface AWEBaseListViewController : UIViewController
- (NSArray *)sectionViewModels;
@end
@interface AWEDCFeedListViewController : AWEBaseListViewController
- (void)clearSectionViewModelsHeight;
@end
@interface AWEUserWorkViewController : UIViewController
- (void)updateLayout;
@end

@interface UIViewController (DKAWEListKitMixClean)
- (CGSize)awelistkit_sizeForItemAtSectionIndex:(NSInteger)sectionIndex itemIndex:(NSInteger)itemIndex;
- (UIEdgeInsets)awelistkit_insetAtSectionIndex:(NSInteger)sectionIndex;
- (CGFloat)awelistkit_minimumInteritemSpacingAtSectionIndex:(NSInteger)sectionIndex;
- (CGFloat)awelistkit_minimumColumnSpacingAtSectionIndex:(NSInteger)sectionIndex;
- (CGFloat)awelistkit_waterfallHeightForHeaderAtSectionIndex:(NSInteger)sectionIndex;
- (CGFloat)awelistkit_waterfallHeightForFooterAtSectionIndex:(NSInteger)sectionIndex;
@end

static char kDKMixOriginalClips, kDKMixHiddenPaths, kDKMixEmpty, kDKMixEmptyPath, kDKMixRelayoutPending, kDKMixCellCollapsed;
static NSHashTable<UICollectionView *> *gMixLists, *gCollapsedWorkLists;
static NSHashTable<AWEProfileMixCollectionViewCell *> *gMixCells;
// ListKit 在数据更新时会复用原 indexPath，必须核对当前分区的对象身份。
@interface DKMixSection : NSObject
@property(nonatomic, weak) UICollectionView *list;
@property(nonatomic, weak) id model;
@property(nonatomic, copy) NSIndexPath *path;
@end
@implementation DKMixSection
@end

static id DKMixSectionAt(AWEBaseListViewController *vc, NSInteger index) {
    NSArray *models = [vc respondsToSelector:@selector(sectionViewModels)] ? vc.sectionViewModels : nil;
    if (![models isKindOfClass:NSArray.class] || models.count == 0) {
        @try {
            id vmModels = [vc valueForKeyPath:@"viewModel.sectionViewModels"];
            if ([vmModels isKindOfClass:NSArray.class]) models = vmModels;
        } @catch (__unused NSException *e) {
        }
    }
    return [models isKindOfClass:NSArray.class] && (NSUInteger)index < models.count ? models[index] : nil;
}

static AWEProfileMixCollectionViewCell *DKMixParentCell(UIView *view) {
    Class cellCls = %c(AWEProfileMixCollectionViewCell);
    for (UIView *v = view; v; v = v.superview) {
        if (cellCls && [v isKindOfClass:cellCls]) return (AWEProfileMixCollectionViewCell *)v;
    }
    return nil;
}

static UICollectionView *DKMixParentList(UIView *mix) {
    UIView *start = (UIView *)DKMixParentCell(mix) ?: mix;
    for (UIView *v = start.superview; v; v = v.superview) {
        if ([v isKindOfClass:UICollectionView.class] && v != mix) return (UICollectionView *)v;
    }
    return nil;
}

static id DKMixEnclosingController(UIView *view, Class targetCls) {
    if (!view || !targetCls) return nil;
    for (UIResponder *r = view; r; r = r.nextResponder) {
        if ([r isKindOfClass:targetCls]) return r;
    }
    return nil;
}

static void DKMixApplyCellCollapsed(AWEProfileMixCollectionViewCell *mixCell, UICollectionView *mix, BOOL collapsed) {
    if (mixCell && (collapsed || objc_getAssociatedObject(mixCell, &kDKMixCellCollapsed))) {
        [gMixCells addObject:mixCell];
        objc_setAssociatedObject(mixCell, &kDKMixCellCollapsed, collapsed ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NSNumber *clips = objc_getAssociatedObject(mixCell, &kDKMixOriginalClips);
        if (collapsed && !clips) objc_setAssociatedObject(mixCell, &kDKMixOriginalClips, @(mixCell.clipsToBounds), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        mixCell.clipsToBounds = collapsed || clips.boolValue;
        if (!collapsed) objc_setAssociatedObject(mixCell, &kDKMixOriginalClips, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKAdjustFade(mixCell.contentView, collapsed ? 0.0 : 1.0,
                     collapsed ? CGSizeZero : mixCell.contentView.bounds.size);
        AWEProfileMixViewController *mixVC = [mixCell respondsToSelector:@selector(mixViewController)] ? mixCell.mixViewController : nil;
        if (mixVC) {
            objc_setAssociatedObject(mixVC, &kDKMixEmpty, collapsed ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            @try {
                id ds = [mixVC valueForKey:@"dataSource"];
                if (ds) objc_setAssociatedObject(ds, &kDKMixEmpty, collapsed ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            } @catch (__unused NSException *e) {
            }
        }
    }
    Class tailCls = %c(AWEProfileMixScrollTailView);
    if (mix && tailCls) {
        for (UIView *sub in mix.subviews) {
            if ([sub isKindOfClass:tailCls]) DKAdjustAlpha(sub, collapsed ? 0.0 : 1.0);
        }
    }
}

// 41.6 also caches waterfall attributes above the ListKit size callback. Only
// compensate a verified leading mix cell still occupying space in that cache.
static char kDKMixMeasuring;
@interface DKWorkLayout : UICollectionViewLayout @end

static CGFloat DKMixReservedHeight(UICollectionViewLayout *layout) {
    UICollectionView *list = layout.collectionView;
    NSIndexPath *path = objc_getAssociatedObject(list, &kDKMixEmptyPath);
    if (!path || objc_getAssociatedObject(layout, &kDKMixMeasuring)) return 0;
    if (path.section >= list.numberOfSections || path.item >= [list numberOfItemsInSection:path.section]) return 0;
    objc_setAssociatedObject(layout, &kDKMixMeasuring, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UICollectionViewLayoutAttributes *item = [layout layoutAttributesForItemAtIndexPath:path];
    objc_setAssociatedObject(layout, &kDKMixMeasuring, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return item ? DKMixLeadingReservation(item.frame.origin.y, item.frame.size.height) : 0;
}

static UICollectionViewLayoutAttributes *DKMixAdjustedItem(UICollectionViewLayoutAttributes *item,
                                                           NSIndexPath *path, CGFloat delta) {
    if (!item || delta <= 0) return item;
    BOOL mix = item.representedElementCategory == UICollectionElementCategoryCell && [item.indexPath isEqual:path];
    CGRect frame = item.frame;
    if (!mix && CGRectGetMinY(frame) < delta - .5) return item;
    UICollectionViewLayoutAttributes *copy = [item copy];
    if (mix) frame.size.height = 0;
    else frame.origin.y -= delta;
    copy.frame = frame;
    return copy;
}

%group DKMixWorkLayout
%hook DKWorkLayout
- (NSArray *)layoutAttributesForElementsInRect:(CGRect)rect {
    CGFloat delta = DKMixReservedHeight(self);
    if (delta <= 0) return %orig;
    rect.size.height += delta;
    objc_setAssociatedObject(self, &kDKMixMeasuring, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSArray *native = %orig(rect);
    objc_setAssociatedObject(self, &kDKMixMeasuring, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSIndexPath *path = objc_getAssociatedObject(((UICollectionViewLayout *)self).collectionView, &kDKMixEmptyPath);
    NSMutableArray *items = [NSMutableArray arrayWithCapacity:native.count];
    for (UICollectionViewLayoutAttributes *item in native) [items addObject:DKMixAdjustedItem(item, path, delta)];
    return items;
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)indexPath {
    UICollectionViewLayoutAttributes *item = %orig;
    return DKMixAdjustedItem(item, objc_getAssociatedObject(((UICollectionViewLayout *)self).collectionView, &kDKMixEmptyPath), DKMixReservedHeight(self));
}
- (CGSize)collectionViewContentSize {
    CGSize size = %orig;
    size.height = MAX(0., size.height - DKMixReservedHeight(self));
    return size;
}
%end
%end

static void DKMixAttachWorkLayout(UICollectionView *list) {
    Class layout = list.collectionViewLayout.class;
    if (!layout || layout == UICollectionViewLayout.class) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        %init(DKMixWorkLayout, DKWorkLayout = layout);
    });
}

// 优先让 ListKit 重新测量，只有外层布局仍返回占位时才校正。
static void DKMixBindSection(UICollectionView *list, NSIndexPath *path) {
    if (path) DKMixAttachWorkLayout(list);
    AWEBaseListViewController *vc = DKMixEnclosingController(list, %c(AWEBaseListViewController));
    DKMixSection *binding = nil;
    if (path && vc) {
        binding = [DKMixSection new];
        binding.list = list;
        binding.path = path;
        binding.model = DKMixSectionAt(vc, path.section);
    }
    if (vc) objc_setAssociatedObject(vc, &kDKMixEmptyPath, binding, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(list, &kDKMixEmptyPath, path, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKMixScheduleOuterRelayout(UICollectionView *list) {
    if (!list || objc_getAssociatedObject(list, &kDKMixRelayoutPending)) return;
    NSObject *request = [NSObject new];
    objc_setAssociatedObject(list, &kDKMixRelayoutPending, request, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UICollectionView *weakList = list;
    dispatch_async(dispatch_get_main_queue(), ^{
        UICollectionView *current = weakList;
        if (!current || objc_getAssociatedObject(current, &kDKMixRelayoutPending) != request) return;
        [UIView performWithoutAnimation:^{
            AWEDCFeedListViewController *dcVC = DKMixEnclosingController(current, %c(AWEDCFeedListViewController));
            if (dcVC && [dcVC respondsToSelector:@selector(clearSectionViewModelsHeight)]) {
                // 双列列表已经负责分区高度。再调父级 updateLayout 会重建作品格，
                // 同时清掉刚绑定的折叠状态，下一轮布局又会请求刷新。
                [dcVC clearSectionViewModelsHeight];
            } else {
                AWEUserWorkViewController *workVC = DKMixEnclosingController(current, %c(AWEUserWorkViewController));
                if ([workVC respondsToSelector:@selector(updateLayout)]) [workVC updateLayout];
            }
            [current.collectionViewLayout invalidateLayout];
            [current setNeedsLayout];
        }];
        if (objc_getAssociatedObject(current, &kDKMixRelayoutPending) == request) {
            objc_setAssociatedObject(current, &kDKMixRelayoutPending, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    });
}

static void DKMixUpdateItemClassification(UICollectionView *mix,
                                          AWEProfileMixItemCollectionViewCell *cell,
                                          NSIndexPath *path,
                                          NSMutableSet *hidden,
                                          BOOL hidePrivate,
                                          BOOL hideManager) {
    if (!cell || !path || ![cell isKindOfClass:%c(AWEProfileMixItemCollectionViewCell)]) return;
    NSString *title = cell.titleLabel.text;
    if (!title.length) title = cell.accessibilityLabel;
    BOOL remove = (hidePrivate && [title isEqualToString:@"私密作品"])
               || (hideManager && [title isEqualToString:@"合集管理"]);
    if (remove) [hidden addObject:path];
    else [hidden removeObject:path];
    DKAdjustAlpha(cell, remove ? 0.0 : 1.0);
}

// 原生和 INS 共用作品分页。只识别两个管理入口，其他合集、日常等条目不参与折叠。
static void DKMixSync(UICollectionView *mix) {
    [gMixLists addObject:mix];
    BOOL hidePrivate = DKPrefBool(DKKeyProfileHidePrivateWorks);
    BOOL hideManager = DKPrefBool(DKKeyProfileHideMixManager);
    NSSet *previous = objc_getAssociatedObject(mix, &kDKMixHiddenPaths);
    if (!hidePrivate && !hideManager && !previous) return;
    NSMutableSet *hidden = previous.mutableCopy ?: [NSMutableSet set];
    NSInteger secCount = mix.numberOfSections;
    NSInteger itemCount = secCount == 1 ? [mix numberOfItemsInSection:0] : 0;
    for (NSIndexPath *p in previous) {
        if (secCount != 1 || p.section != 0 || p.item < 0 || p.item >= itemCount) {
            [hidden removeObject:p];
        }
    }
    for (UIView *sub in mix.subviews) {
        if (![sub isKindOfClass:%c(AWEProfileMixItemCollectionViewCell)]) continue;
        AWEProfileMixItemCollectionViewCell *cell = (AWEProfileMixItemCollectionViewCell *)sub;
        NSIndexPath *path = [mix indexPathForCell:cell];
        if (!path) continue;
        DKMixUpdateItemClassification(mix, cell, path, hidden, hidePrivate, hideManager);
    }
    if (![hidden isEqualToSet:previous] && (previous || hidden.count)) {
        objc_setAssociatedObject(mix, &kDKMixHiddenPaths, hidden.count ? hidden : nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        [mix.collectionViewLayout invalidateLayout];
    }
    AWEProfileMixCollectionViewCell *mixCell = DKMixParentCell(mix);
    UICollectionView *list = DKMixParentList(mix);
    BOOL empty = hidden.count && secCount == 1 && itemCount > 0 && itemCount == (NSInteger)hidden.count;
    DKMixApplyCellCollapsed(mixCell, mix, empty);
    if (list) {
        NSIndexPath *mixPath = mixCell ? [list indexPathForCell:mixCell] : nil;
        NSIndexPath *oldPath = objc_getAssociatedObject(list, &kDKMixEmptyPath);
        if (!mixPath || (!empty && ![oldPath isEqual:mixPath])) return;
        if (empty && [oldPath isEqual:mixPath]) {
            AWEBaseListViewController *vc = DKMixEnclosingController(list, %c(AWEBaseListViewController));
            DKMixSection *binding = objc_getAssociatedObject(vc, &kDKMixEmptyPath);
            if (binding && binding.list == list && (!binding.model || binding.model == DKMixSectionAt(vc, mixPath.section))) return;
        }
        DKMixBindSection(list, empty ? mixPath : nil);
        if (empty) [gCollapsedWorkLists addObject:list];
        else [gCollapsedWorkLists removeObject:list];
        // 重绑时若合集已经零高，保留新的分区身份即可，避免反复刷新首格封面。
        if (empty && CGRectGetHeight(mixCell.bounds) <= 0.5) return;
        DKMixScheduleOuterRelayout(list);
    }
}

void DKProfileMixRefresh(void) {
    // 行高归零时内层列表可能已离开父视图，单独恢复作品列表的高度。
    for (AWEProfileMixCollectionViewCell *mixCell in gMixCells.allObjects) {
        DKMixApplyCellCollapsed(mixCell, nil, NO);
    }
    for (UICollectionView *list in gCollapsedWorkLists.allObjects) {
        DKMixBindSection(list, nil);
        DKMixScheduleOuterRelayout(list);
    }
    [gCollapsedWorkLists removeAllObjects];
    for (UICollectionView *mix in gMixLists.allObjects) {
        objc_setAssociatedObject(mix, &kDKMixHiddenPaths, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        for (UIView *sub in mix.subviews) {
            if ([sub isKindOfClass:UICollectionViewCell.class]) DKAdjustAlpha(sub, 1.0);
        }
        DKMixApplyCellCollapsed(DKMixParentCell(mix), mix, NO);
        [mix.collectionViewLayout invalidateLayout];
        [mix setNeedsLayout];
    }
}

%hook AWEProfileMixCollectionView
- (void)layoutSubviews {
    %orig;
    DKMixSync(self);
}
- (void)reloadData {
    // 旧 cell 在 reloadData 返回时可能仍挂在列表上，等本批 cell 绑定后再分类。
    objc_setAssociatedObject(self, &kDKMixHiddenPaths, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
}
%end

%hook AWEProfileMixItemCollectionViewCell
- (void)prepareForReuse {
    DKAdjustAlpha(self, 1.0);
    %orig;
}
%end

%hook AWEProfileMixCollectionViewCell
+ (CGSize)itemSizeWithCollectionView:(UICollectionView *)list {
    CGSize size = %orig;
    if (list && objc_getAssociatedObject(list, &kDKMixEmptyPath)) size.height = 0;
    return size;
}
+ (CGSize)itemSizeWithCollectionView:(UICollectionView *)list mixDataSource:(id)source {
    CGSize size = %orig;
    if ((source && objc_getAssociatedObject(source, &kDKMixEmpty) != nil)
        || (list && objc_getAssociatedObject(list, &kDKMixEmptyPath) != nil)) {
        size.height = 0;
    }
    return size;
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if ([objc_getAssociatedObject(self, &kDKMixCellCollapsed) boolValue]) return nil;
    return %orig;
}
- (void)prepareForReuse {
    DKMixApplyCellCollapsed(self, nil, NO);
    %orig;
}
%end

%group DKMixItemSize
%hook AWEProfileMixViewController
- (CGSize)collectionView:(UICollectionView *)list layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)path {
    NSSet *hidden = objc_getAssociatedObject(list, &kDKMixHiddenPaths);
    if ([hidden containsObject:path]) return CGSizeZero;
    CGSize size = %orig;
    if (hidden.count == 1 && list.numberOfSections == 1 && [list numberOfItemsInSection:0] == 2)
        size.width = MAX(size.width, CGRectGetWidth(list.bounds) - 38.0);
    return size;
}
%end
%end

static BOOL DKMixIsCollapsedSectionInListVC(AWEBaseListViewController *vc, NSInteger section, NSInteger itemOrNegOne) {
    DKMixSection *binding = objc_getAssociatedObject(vc, &kDKMixEmptyPath);
    if (!binding || binding.path.section != section) return NO;
    UICollectionView *list = binding.list;
    id model = binding.model;
    if (!list || section >= list.numberOfSections) return NO;
    if (model) {
        if (model != DKMixSectionAt(vc, section)) return NO;
    } else {
        if (binding.path.item >= [list numberOfItemsInSection:section]) return NO;
        UICollectionViewCell *cell = [list cellForItemAtIndexPath:binding.path];
        if (cell && ![cell isKindOfClass:%c(AWEProfileMixCollectionViewCell)]) return NO;
    }
    return DKMixTargetsItem(binding.path.item, itemOrNegOne, [list numberOfItemsInSection:section]);
}

%group DKMixListKitSizing
%hook AWEBaseListViewController
- (CGSize)awelistkit_sizeForItemAtSectionIndex:(NSInteger)sectionIndex itemIndex:(NSInteger)itemIndex {
    CGSize size = %orig;
    if (DKMixIsCollapsedSectionInListVC(self, sectionIndex, itemIndex)) size.height = 0;
    return size;
}
- (CGFloat)awelistkit_minimumInteritemSpacingAtSectionIndex:(NSInteger)sectionIndex {
    if (DKMixIsCollapsedSectionInListVC(self, sectionIndex, -1)) return 0.0;
    return %orig;
}
- (CGFloat)awelistkit_minimumColumnSpacingAtSectionIndex:(NSInteger)sectionIndex {
    if (DKMixIsCollapsedSectionInListVC(self, sectionIndex, -1)) return 0.0;
    return %orig;
}
%end
%end

%group DKMixDCFeedReload
%hook AWEDCFeedListViewController
- (void)collectionView:(UICollectionView *)list willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)path {
    NSIndexPath *old = objc_getAssociatedObject(list, &kDKMixEmptyPath);
    if (old && [old isEqual:path] && ![cell isKindOfClass:%c(AWEProfileMixCollectionViewCell)]) {
        DKMixBindSection(list, nil);
        [gCollapsedWorkLists removeObject:list];
        DKMixScheduleOuterRelayout(list);
    }
    %orig;
}
- (void)listWillReloadDataWithCollectionView:(UICollectionView *)list {
    if (objc_getAssociatedObject(list, &kDKMixEmptyPath)) {
        DKMixBindSection(list, nil);
        objc_setAssociatedObject(list, &kDKMixRelayoutPending, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gCollapsedWorkLists removeObject:list];
    }
    %orig;
}
%end
%end

%group DKMixDCFeedInsetSizing
%hook AWEDCFeedListViewController
- (UIEdgeInsets)awelistkit_insetAtSectionIndex:(NSInteger)sectionIndex {
    if (DKMixIsCollapsedSectionInListVC(self, sectionIndex, -1)) return UIEdgeInsetsZero;
    return %orig;
}
%end
%end

%ctor {
    gMixLists = [NSHashTable weakObjectsHashTable];
    gCollapsedWorkLists = [NSHashTable weakObjectsHashTable];
    gMixCells = [NSHashTable weakObjectsHashTable];
    %init;
    Class cls = NSClassFromString(@"AWEProfileMixViewController");
    if ([cls instancesRespondToSelector:@selector(collectionView:layout:sizeForItemAtIndexPath:)]) {
        %init(DKMixItemSize);
    }
    Class baseListCls = NSClassFromString(@"AWEBaseListViewController");
    if ([baseListCls instancesRespondToSelector:@selector(awelistkit_sizeForItemAtSectionIndex:itemIndex:)]) {
        %init(DKMixListKitSizing);
    }
    Class dcFeedCls = NSClassFromString(@"AWEDCFeedListViewController");
    if ([dcFeedCls instancesRespondToSelector:@selector(listWillReloadDataWithCollectionView:)]) {
        %init(DKMixDCFeedReload);
    }
    if ([dcFeedCls instancesRespondToSelector:@selector(awelistkit_insetAtSectionIndex:)]) {
        %init(DKMixDCFeedInsetSizing);
    }
}
