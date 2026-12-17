#import "DKProfileClean.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import <objc/runtime.h>

@interface AWEProfileMixCollectionView : UICollectionView @end
@interface AWEProfileMixCollectionViewCell : UICollectionViewCell @end
@interface AWEProfileMixItemCollectionViewCell : UICollectionViewCell
@property (nonatomic, readonly) UILabel *titleLabel;
@end
@interface AWEProfileMixViewController : UIViewController @end

static char kDKMixHiddenPaths, kDKMixEmpty;
static NSHashTable<UICollectionView *> *gMixLists, *gCollapsedWorkLists;

static UICollectionView *DKMixParentList(UICollectionView *mix) {
    for (UIView *v = mix.superview; v; v = v.superview) {
        if ([v isKindOfClass:UICollectionView.class]) return (UICollectionView *)v;
    }
    return nil;
}

// 原生和 INS 共用作品分页。只识别两个管理入口，其他合集、日常等条目不参与折叠。
static void DKMixSync(UICollectionView *mix) {
    [gMixLists addObject:mix];
    BOOL hidePrivate = DKPrefBool(DKKeyProfileHidePrivateWorks);
    BOOL hideManager = DKPrefBool(DKKeyProfileHideMixManager);
    NSSet *previous = objc_getAssociatedObject(mix, &kDKMixHiddenPaths);
    if (!hidePrivate && !hideManager && !previous) return;
    NSMutableSet *hidden = previous.mutableCopy ?: [NSMutableSet set];
    for (AWEProfileMixItemCollectionViewCell *cell in mix.visibleCells) {
        if (![cell isKindOfClass:%c(AWEProfileMixItemCollectionViewCell)]) continue;
        NSIndexPath *path = [mix indexPathForCell:cell];
        if (!path) continue;
        NSString *title = cell.titleLabel.text ?: cell.accessibilityLabel;
        BOOL remove = (hidePrivate && [title isEqualToString:@"私密作品"])
                   || (hideManager && [title isEqualToString:@"合集管理"]);
        if (remove) [hidden addObject:path];
        else [hidden removeObject:path];
        DKAdjustAlpha(cell, remove ? 0.0 : 1.0);
    }
    if (![hidden isEqualToSet:previous] && (previous || hidden.count)) {
        objc_setAssociatedObject(mix, &kDKMixHiddenPaths, hidden.count ? hidden : nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        [mix.collectionViewLayout invalidateLayout];
    }
    UICollectionView *list = DKMixParentList(mix);
    BOOL empty = hidden.count && mix.numberOfSections == 1 && [mix numberOfItemsInSection:0] == (NSInteger)hidden.count;
    if (list && empty != [objc_getAssociatedObject(list, &kDKMixEmpty) boolValue]) {
        if (empty) [gCollapsedWorkLists addObject:list];
        objc_setAssociatedObject(list, &kDKMixEmpty, empty ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [list.collectionViewLayout invalidateLayout];
    }
}

void DKProfileMixRefresh(void) {
    // 行高归零时内层列表可能已离开父视图，单独恢复作品列表的高度。
    for (UICollectionView *list in gCollapsedWorkLists.allObjects) {
        objc_setAssociatedObject(list, &kDKMixEmpty, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [list.collectionViewLayout invalidateLayout];
    }
    [gCollapsedWorkLists removeAllObjects];
    for (UICollectionView *mix in gMixLists.allObjects) {
        objc_setAssociatedObject(mix, &kDKMixHiddenPaths, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        for (UICollectionViewCell *cell in mix.visibleCells) DKAdjustAlpha(cell, 1.0);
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
    if (objc_getAssociatedObject(self, &kDKMixHiddenPaths)) {
        objc_setAssociatedObject(self, &kDKMixHiddenPaths, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UICollectionView *list = DKMixParentList(self);
        objc_setAssociatedObject(list, &kDKMixEmpty, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [list.collectionViewLayout invalidateLayout];
    }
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
    if (objc_getAssociatedObject(list, &kDKMixEmpty)) size.height = 0;
    return size;
}
+ (CGSize)itemSizeWithCollectionView:(UICollectionView *)list mixDataSource:(id)source {
    CGSize size = %orig;
    if (objc_getAssociatedObject(list, &kDKMixEmpty)) size.height = 0;
    return size;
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

%ctor {
    gMixLists = [NSHashTable weakObjectsHashTable];
    gCollapsedWorkLists = [NSHashTable weakObjectsHashTable];
    %init;
    Class cls = NSClassFromString(@"AWEProfileMixViewController");
    if ([cls instancesRespondToSelector:@selector(collectionView:layout:sizeForItemAtIndexPath:)]) {
        %init(DKMixItemSize);
    }
}
