#import "DKProfileClean.h"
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
static NSMutableSet<Class> *gHookedOuterDelegateClasses;
static NSMutableDictionary<NSString *, NSValue *> *gOrigOuterSizeIMPs;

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
    if (mixCell) {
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

static CGSize (*DKOrigOuterSizeForItemIMP(Class cls))(id, SEL, UICollectionView *, UICollectionViewLayout *, NSIndexPath *) {
    if (!cls) return NULL;
    NSValue *val = gOrigOuterSizeIMPs[NSStringFromClass(cls)];
    return val ? (CGSize (*)(id, SEL, UICollectionView *, UICollectionViewLayout *, NSIndexPath *))[val pointerValue] : NULL;
}

static CGSize DKMixSwizzledOuterSizeForItem(id self, SEL _cmd, UICollectionView *cv,
                                            UICollectionViewLayout *layout, NSIndexPath *indexPath) {
    if (cv && [objc_getAssociatedObject(cv, &kDKMixEmpty) boolValue]) {
        NSIndexPath *emptyPath = objc_getAssociatedObject(cv, &kDKMixEmptyPath);
        if (emptyPath && indexPath && emptyPath.section == indexPath.section && emptyPath.item == indexPath.item) {
            return CGSizeMake(CGRectGetWidth(cv.bounds), 0.0);
        }
        if (indexPath && [cv cellForItemAtIndexPath:indexPath] &&
            [NSStringFromClass([cv cellForItemAtIndexPath:indexPath].class) isEqualToString:@"AWEProfileMixCollectionViewCell"]) {
            return CGSizeMake(CGRectGetWidth(cv.bounds), 0.0);
        }
    }
    CGSize (*orig)(id, SEL, UICollectionView *, UICollectionViewLayout *, NSIndexPath *) =
        DKOrigOuterSizeForItemIMP(object_getClass(self));
    if (orig) return orig(self, _cmd, cv, layout, indexPath);
    return CGSizeZero;
}

static void DKMixEnsureOuterDelegateHooked(UICollectionView *list) {
    id delegate = list.delegate;
    if (!delegate) return;
    SEL sel = @selector(collectionView:layout:sizeForItemAtIndexPath:);
    if (![delegate respondsToSelector:sel]) return;
    Class cls = object_getClass(delegate);
    if (!cls || [gHookedOuterDelegateClasses containsObject:cls]) return;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    [gHookedOuterDelegateClasses addObject:cls];
    IMP origIMP = method_getImplementation(m);
    if (origIMP == (IMP)DKMixSwizzledOuterSizeForItem) return;
    gOrigOuterSizeIMPs[NSStringFromClass(cls)] = [NSValue valueWithPointer:(void *)origIMP];
    class_replaceMethod(cls, sel, (IMP)DKMixSwizzledOuterSizeForItem, method_getTypeEncoding(m));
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
            @try {
                [current performBatchUpdates:nil completion:nil];
            } @catch (__unused NSException *e) {
                [current.collectionViewLayout invalidateLayout];
            }
            [current setNeedsLayout];
            [current layoutIfNeeded];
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
    NSString *title = cell.titleLabel.text ?: cell.accessibilityLabel;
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
        DKMixEnsureOuterDelegateHooked(list);
        NSIndexPath *mixPath = mixCell ? [list indexPathForCell:mixCell] : nil;
        if (mixPath) {
            objc_setAssociatedObject(list, &kDKMixEmptyPath, mixPath, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (empty != [objc_getAssociatedObject(list, &kDKMixEmpty) boolValue]) {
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
    if (emptyPath) {
        if (emptyPath.section != section) return NO;
        return itemOrNegOne < 0 ? ([list numberOfItemsInSection:section] <= 1) : (emptyPath.item == itemOrNegOne);
    }
    if (section < 0 || section >= list.numberOfSections || [list numberOfItemsInSection:section] != 1) return NO;
    NSInteger checkItem = (itemOrNegOne >= 0) ? itemOrNegOne : 0;
    if (checkItem >= 1) return NO;
    UICollectionViewCell *cell = [list cellForItemAtIndexPath:[NSIndexPath indexPathForItem:checkItem inSection:section]];
    return cell && [NSStringFromClass(cell.class) isEqualToString:@"AWEProfileMixCollectionViewCell"];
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
    gHookedOuterDelegateClasses = [NSMutableSet set];
    gOrigOuterSizeIMPs = [NSMutableDictionary dictionary];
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
    if ([dcFeedCls instancesRespondToSelector:@selector(awelistkit_insetAtSectionIndex:)]) {
        %init(DKMixDCFeedInsetSizing);
    }
}
