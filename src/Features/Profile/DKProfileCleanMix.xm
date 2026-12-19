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
- (UICollectionView *)collectionView;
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

static char kDKMixHiddenPaths, kDKMixEmpty, kDKMixEmptyPath, kDKMixRelayoutPending, kDKMixCellCollapsed;
static NSHashTable<UICollectionView *> *gMixLists, *gCollapsedWorkLists;
static NSHashTable<AWEProfileMixCollectionViewCell *> *gMixCells;
static char kDKMixLayoutInstalled, kDKMixLayoutReading;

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
        mixCell.clipsToBounds = collapsed;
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

// 41.6 的作品瀑布流会复用分区高度，即使内层入口都已归零，外层仍可能保留原始占位。
// 只读原生 layout 的结果，复制受影响的属性。原生已收起时不再减第二次。
static UICollectionViewLayoutAttributes *DKMixCompactAttribute(UICollectionViewLayoutAttributes *attr,
                                                               NSIndexPath *path, CGRect slot) {
    if (!attr) return nil;
    CGRect frame = attr.frame;
    if (attr.representedElementCategory == UICollectionElementCategoryCell && [attr.indexPath isEqual:path]) {
        frame.size.height = 0;
    } else {
        CGFloat y = DKMixAdjustedY(frame.origin.y, slot.origin.y, slot.size.height);
        if (y == frame.origin.y) return attr;
        frame.origin.y = y;
    }
    UICollectionViewLayoutAttributes *copy = [attr copy];
    copy.frame = frame;
    return copy;
}

// 挂在作品列表实际使用的自定义 layout 上，不替换共享 delegate 的方法。
// 使用原 IMP 取未调整的占位，避免布局回调再向 collectionView 索取 cell。
static void DKMixInstallLayout(UICollectionViewLayout *layout) {
    Class cls = object_getClass(layout);
    if (!cls || [NSBundle bundleForClass:cls] == [NSBundle bundleForClass:UICollectionViewLayout.class]) return;
    for (Class c = cls; c; c = class_getSuperclass(c)) {
        if (objc_getAssociatedObject(c, &kDKMixLayoutInstalled)) return;
    }
    SEL item = @selector(layoutAttributesForItemAtIndexPath:);
    SEL elements = @selector(layoutAttributesForElementsInRect:);
    SEL size = @selector(collectionViewContentSize);
    Method im = class_getInstanceMethod(cls, item);
    Method em = class_getInstanceMethod(cls, elements);
    Method sm = class_getInstanceMethod(cls, size);
    UICollectionViewLayoutAttributes *(*rawItem)(id, SEL, NSIndexPath *) =
        (UICollectionViewLayoutAttributes *(*)(id, SEL, NSIndexPath *))method_getImplementation(im);
    NSArray *(*rawElements)(id, SEL, CGRect) = (NSArray *(*)(id, SEL, CGRect))method_getImplementation(em);
    CGSize (*rawSize)(id, SEL) = (CGSize (*)(id, SEL))method_getImplementation(sm);

    CGRect (^slotForLayout)(UICollectionViewLayout *, NSIndexPath *) = ^CGRect(UICollectionViewLayout *l, NSIndexPath *path) {
        UICollectionView *cv = l.collectionView;
        if (!path || path.section >= cv.numberOfSections || path.item >= [cv numberOfItemsInSection:path.section]) return CGRectZero;
        CGRect frame = [rawItem(l, item, path) frame];
        frame.size.height = DKMixRemainingHeight(CGRectGetWidth(cv.bounds), frame.size.width, frame.size.height);
        return frame;
    };
    class_replaceMethod(cls, item, imp_implementationWithBlock(^UICollectionViewLayoutAttributes *(UICollectionViewLayout *l, NSIndexPath *ip) {
        NSIndexPath *path = objc_getAssociatedObject(l, &kDKMixEmptyPath);
        if (!path || objc_getAssociatedObject(l, &kDKMixLayoutReading)) return rawItem(l, item, ip);
        objc_setAssociatedObject(l, &kDKMixLayoutReading, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGRect slot = slotForLayout(l, path);
        UICollectionViewLayoutAttributes *attr = rawItem(l, item, ip);
        objc_setAssociatedObject(l, &kDKMixLayoutReading, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return slot.size.height > 0 ? DKMixCompactAttribute(attr, path, slot) : attr;
    }), method_getTypeEncoding(im));
    class_replaceMethod(cls, elements, imp_implementationWithBlock(^NSArray *(UICollectionViewLayout *l, CGRect rect) {
        NSIndexPath *path = objc_getAssociatedObject(l, &kDKMixEmptyPath);
        if (!path || objc_getAssociatedObject(l, &kDKMixLayoutReading)) return rawElements(l, elements, rect);
        objc_setAssociatedObject(l, &kDKMixLayoutReading, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGRect slot = slotForLayout(l, path);
        CGRect query = CGRectUnion(rect, CGRectOffset(rect, 0, slot.size.height));
        NSArray *attrs = rawElements(l, elements, query);
        objc_setAssociatedObject(l, &kDKMixLayoutReading, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (slot.size.height <= 0) return attrs;
        NSMutableArray *result = [NSMutableArray arrayWithCapacity:attrs.count];
        for (UICollectionViewLayoutAttributes *attr in attrs) {
            [result addObject:DKMixCompactAttribute(attr, path, slot)];
        }
        return result;
    }), method_getTypeEncoding(em));
    class_replaceMethod(cls, size, imp_implementationWithBlock(^CGSize(UICollectionViewLayout *l) {
        NSIndexPath *path = objc_getAssociatedObject(l, &kDKMixEmptyPath);
        if (!path || objc_getAssociatedObject(l, &kDKMixLayoutReading)) return rawSize(l, size);
        objc_setAssociatedObject(l, &kDKMixLayoutReading, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGSize value = rawSize(l, size);
        CGRect slot = slotForLayout(l, path);
        objc_setAssociatedObject(l, &kDKMixLayoutReading, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        value.height = MAX(0, value.height - slot.size.height);
        return value;
    }), method_getTypeEncoding(sm));
    objc_setAssociatedObject(cls, &kDKMixLayoutInstalled, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKMixScheduleOuterRelayout(UICollectionView *list) {
    if (!list || objc_getAssociatedObject(list, &kDKMixRelayoutPending)) return;
    objc_setAssociatedObject(list, &kDKMixRelayoutPending, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UICollectionView *weakList = list;
    dispatch_async(dispatch_get_main_queue(), ^{
        UICollectionView *current = weakList;
        if (!current) return;
        objc_setAssociatedObject(current, &kDKMixRelayoutPending, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [UIView performWithoutAnimation:^{
            AWEDCFeedListViewController *dcVC = DKMixEnclosingController(current, %c(AWEDCFeedListViewController));
            if (dcVC && [dcVC respondsToSelector:@selector(clearSectionViewModelsHeight)]) {
                [dcVC clearSectionViewModelsHeight];
            }
            AWEUserWorkViewController *workVC = DKMixEnclosingController(current, %c(AWEUserWorkViewController));
            if (workVC && [workVC respondsToSelector:@selector(updateLayout)]) {
                [workVC updateLayout];
            }
            [current.collectionViewLayout invalidateLayout];
            [current setNeedsLayout];
        }];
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
        if (empty && !mixPath) return; // 外层刚开始构建，待 layoutSubviews 绑定真实 indexPath。
        if (empty != (oldPath != nil) || (empty && (![oldPath isEqual:mixPath] ||
            !objc_getAssociatedObject(list.collectionViewLayout, &kDKMixEmptyPath)))) {
            if (empty) DKMixInstallLayout(list.collectionViewLayout);
            objc_setAssociatedObject(list, &kDKMixEmptyPath, empty ? mixPath : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(list.collectionViewLayout, &kDKMixEmptyPath, empty ? mixPath : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (empty) [gCollapsedWorkLists addObject:list];
            objc_setAssociatedObject(list, &kDKMixEmpty, empty ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [list.collectionViewLayout invalidateLayout];
            DKMixScheduleOuterRelayout(list);
        }
    }
}

void DKProfileMixRefresh(void) {
    // 行高归零时内层列表可能已离开父视图，单独恢复作品列表的高度。
    for (AWEProfileMixCollectionViewCell *mixCell in gMixCells.allObjects) {
        DKMixApplyCellCollapsed(mixCell, nil, NO);
    }
    for (UICollectionView *list in gCollapsedWorkLists.allObjects) {
        objc_setAssociatedObject(list, &kDKMixEmpty, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(list, &kDKMixEmptyPath, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(list.collectionViewLayout, &kDKMixEmptyPath, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [list.collectionViewLayout invalidateLayout];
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
    %orig;
    DKMixSync(self);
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
    if (list && objc_getAssociatedObject(list, &kDKMixEmpty)) size.height = 0;
    return size;
}
+ (CGSize)itemSizeWithCollectionView:(UICollectionView *)list mixDataSource:(id)source {
    CGSize size = %orig;
    if ((list && objc_getAssociatedObject(list, &kDKMixEmpty))
        || (source && objc_getAssociatedObject(source, &kDKMixEmpty))) {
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

%group DKMixDataSource
%hook AWEProfileMixViewController
- (UICollectionViewCell *)collectionView:(UICollectionView *)mix cellForItemAtIndexPath:(NSIndexPath *)path {
    UICollectionViewCell *cell = %orig;
    if ([cell isKindOfClass:%c(AWEProfileMixItemCollectionViewCell)]) {
        BOOL hidePrivate = DKPrefBool(DKKeyProfileHidePrivateWorks);
        BOOL hideManager = DKPrefBool(DKKeyProfileHideMixManager);
        if (hidePrivate || hideManager) {
            NSSet *previous = objc_getAssociatedObject(mix, &kDKMixHiddenPaths);
            NSMutableSet *hidden = previous.mutableCopy ?: [NSMutableSet set];
            DKMixUpdateItemClassification(mix, (AWEProfileMixItemCollectionViewCell *)cell, path, hidden, hidePrivate, hideManager);
            if (![hidden isEqualToSet:previous] && (previous || hidden.count)) {
                objc_setAssociatedObject(mix, &kDKMixHiddenPaths, hidden.count ? hidden : nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
                [mix.collectionViewLayout invalidateLayout];
            }
        }
    }
    return cell;
}
%end
%end

static BOOL DKMixIsCollapsedSectionInListVC(AWEBaseListViewController *vc, NSInteger section, NSInteger itemOrNegOne) {
    UICollectionView *list = [vc respondsToSelector:@selector(collectionView)] ? vc.collectionView : nil;
    if (!list || ![objc_getAssociatedObject(list, &kDKMixEmpty) boolValue]) return NO;
    NSIndexPath *emptyPath = objc_getAssociatedObject(list, &kDKMixEmptyPath);
    if (!emptyPath || emptyPath.section != section || section >= list.numberOfSections) return NO;
    return itemOrNegOne < 0 ? ([list numberOfItemsInSection:section] == 1) : (emptyPath.item == itemOrNegOne);
}

%group DKMixListKitSizing
%hook AWEBaseListViewController
- (CGSize)awelistkit_sizeForItemAtSectionIndex:(NSInteger)sectionIndex itemIndex:(NSInteger)itemIndex {
    if (DKMixIsCollapsedSectionInListVC(self, sectionIndex, itemIndex)) {
        return CGSizeMake(CGRectGetWidth(self.collectionView.bounds), 0.0);
    }
    return %orig;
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
- (void)listWillReloadDataWithCollectionView:(UICollectionView *)list {
    if (objc_getAssociatedObject(list, &kDKMixEmptyPath)) {
        objc_setAssociatedObject(list, &kDKMixEmpty, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(list, &kDKMixEmptyPath, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(list.collectionViewLayout, &kDKMixEmptyPath, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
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
    if ([cls instancesRespondToSelector:@selector(collectionView:cellForItemAtIndexPath:)]) {
        %init(DKMixDataSource);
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
