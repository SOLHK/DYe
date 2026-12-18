#import "DKDrawerClean.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import <objc/runtime.h>

@interface AWELeftSideBarViewController : UIViewController
@property (nonatomic, readonly) UICollectionView *collectionView;
@property (nonatomic, readonly) UIView *contentView;
@property (nonatomic, readonly) UIView *closeView;
@end

@interface AWELeftSideBarBaseCollectionViewCell : UICollectionViewCell @end
@interface AWELeftSideBarCollectionReusableView : UICollectionReusableView @end

@interface AWELeftSideBarFunctionContainerView : UIView
@property (nonatomic, readonly) UICollectionView *collectionView;
@property (nonatomic, readonly) UIView *footerView;
@property (nonatomic, readonly) UIView *gradientFooterView;
@end

static NSHashTable<AWELeftSideBarViewController *> *gDrawers;
static NSHashTable<AWELeftSideBarFunctionContainerView *> *gFunctionLists;
static char kDrawerHidden, kDrawerItems, kDrawerReloadPending, kDrawerSettingsOnly;
static char kDrawerSections, kDrawerSettingsAlignment, kDrawerProfile;
static char kDrawerCellRemoved, kDrawerCellOrigClips, kDrawerReusableHidden;

static void DKDrawerResetList(UICollectionView *list) {
    if (!list || (!objc_getAssociatedObject(list, &kDrawerItems) && !objc_getAssociatedObject(list, &kDrawerSections))) return;
    objc_setAssociatedObject(list, &kDrawerSections, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(list, &kDrawerItems, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [list.collectionViewLayout invalidateLayout];
}

// 两个方向复用同一控制器。使用抽屉本身的布局位置，避免开合动画的 transform 改变判断。
static void DKDrawerConfigure(AWELeftSideBarViewController *vc, BOOL refresh) {
    UIView *content = vc.contentView;
    if (CGRectIsEmpty(content.bounds)) return;
    CGFloat mid = CGRectGetMidX(vc.view.bounds);
    UIView *close = vc.closeView;
    BOOL profile = close.superview == vc.view && !CGRectIsEmpty(close.bounds)
        ? CGRectGetMidX(DKAdjustLayoutFrame(close)) < mid
        : CGRectGetMidX(DKAdjustLayoutFrame(content)) > mid;
    NSNumber *previous = objc_getAssociatedObject(vc, &kDrawerProfile);
    if (!refresh && previous && previous.boolValue == profile) return;
    objc_setAssociatedObject(vc, &kDrawerProfile, @(profile), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSArray *titles = DKDrawerTitles(profile);
    NSMutableSet *hidden = [NSMutableSet set];
    for (NSString *title in titles) {
        if (DKPrefBool(DKDrawerKey(profile, title))) [hidden addObject:title];
    }
    BOOL only = [hidden containsObject:@"仅保留设置"];
    if (!only) {
        only = YES;
        BOOL inFunctions = NO;
        for (NSString *title in titles) {
            if ([title isEqualToString:@"仅保留设置"]) continue;
            if ([title isEqualToString:@"常用功能"]) { inFunctions = YES; continue; }
            if (inFunctions && [hidden containsObject:@"常用功能"]) break;
            if (![hidden containsObject:title]) { only = NO; break; }
        }
    }
    objc_setAssociatedObject(vc, &kDrawerHidden, hidden, OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(vc, &kDrawerSettingsOnly, @(only), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKDrawerResetList(vc.collectionView);
    if (previous && previous.boolValue != profile) [vc.collectionView reloadData];
}

static AWELeftSideBarViewController *DKDrawerOwner(UIView *view) {
    for (UIResponder *r = view.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:%c(AWELeftSideBarViewController)]) return (AWELeftSideBarViewController *)r;
    }
    return nil;
}

static BOOL DKDrawerOnlySettings(AWELeftSideBarViewController *vc) {
    return [objc_getAssociatedObject(vc, &kDrawerSettingsOnly) boolValue];
}

// 只在侧栏构建条目时匹配标题。嵌套列表自行处理，不能因为某一行命中就移除整张卡片。
static NSString *DKDrawerMatch(UIView *view, NSSet *hidden) {
    if ([view isKindOfClass:UICollectionView.class]) return nil;
    if ([view isKindOfClass:UIControl.class] && [view.accessibilityLabel isEqualToString:@"设置"]) return @"设置";
    if ([view isKindOfClass:%c(AWELeftSideBarFunctionContainerView)]) {
        return [hidden containsObject:@"常用功能"] ? @"常用功能" : nil;
    }
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        NSString *text = label.text ?: label.attributedText.string;
        if ([text isEqualToString:@"设置"] || [hidden containsObject:text]) return text;
        if ([hidden containsObject:@"天气和城市"] &&
            ([text containsString:@"°"] || [text containsString:@"℃"])) return @"天气和城市";
    }
    if ([hidden containsObject:@"天气和城市"] &&
        [NSStringFromClass(view.class) containsString:@"Weather"]) return @"天气和城市";
    for (UIView *child in view.subviews) {
        NSString *match = DKDrawerMatch(child, hidden);
        if (match) return match;
    }
    return nil;
}

static void DKDrawerInvalidate(UICollectionView *list) {
    // 等一批 cell 配置完再让原生布局重算尺寸，保留原始 indexPath 与点击回调。
    if (objc_getAssociatedObject(list, &kDrawerReloadPending)) return;
    objc_setAssociatedObject(list, &kDrawerReloadPending, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UICollectionView *weakList = list;
    dispatch_async(dispatch_get_main_queue(), ^{
        UICollectionView *current = weakList;
        if (!current) return;
        objc_setAssociatedObject(current, &kDrawerReloadPending, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [current.collectionViewLayout invalidateLayout];
    });
}

static void DKDrawerHeader(AWELeftSideBarViewController *vc, UICollectionView *list,
                           UICollectionReusableView *header, NSIndexPath *path) {
    NSSet *hidden = objc_getAssociatedObject(vc, &kDrawerHidden);
    NSString *title = hidden.count ? DKDrawerMatch(header, hidden) : nil;
    BOOL remove = [title isEqualToString:@"通知消息"] || [title isEqualToString:@"常用小程序"]
               || [title isEqualToString:@"常用功能"];
    DKAdjustAlpha(header, remove ? 0.0 : 1.0);
    if (!remove) return;
    NSMutableIndexSet *sections = objc_getAssociatedObject(list, &kDrawerSections);
    if (!sections) {
        sections = [NSMutableIndexSet indexSet];
        objc_setAssociatedObject(list, &kDrawerSections, sections, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (![sections containsIndex:path.section]) {
        [sections addIndex:path.section];
        DKDrawerInvalidate(list);
    }
}

// 原生 capsule 左边含间距。按可见按钮中心排版，保留原手势及无障碍入口。
static void DKDrawerAlignSettings(UICollectionViewCell *cell) {
    NSNumber *centered = objc_getAssociatedObject(cell, &kDrawerSettingsAlignment);
    if (!centered || !cell.superview) return;
    UIView *capsule = cell.contentView.subviews.firstObject;
    UIView *button = [NSStringFromClass(capsule.class) containsString:@"Capsule"] ? capsule.subviews.firstObject : nil;
    CGRect frame = DKAdjustLayoutFrame(cell);
    CGFloat center = button ? CGRectGetMinX(frame) + CGRectGetMidX(button.frame) : CGRectGetMidX(frame);
    CGFloat width = CGRectGetWidth(cell.superview.bounds);
    CGFloat x = centered.boolValue ? width * 0.5 - center : width - 12.0 - CGRectGetMaxX(frame);
    DKAdjustTransform(cell, CGAffineTransformMakeTranslation(x, centered.boolValue ? 12.0 : 0.0));
}

static void DKDrawerSetCellRemoved(UICollectionViewCell *cell, BOOL removed) {
    if (!cell) return;
    if (removed) {
        if (!objc_getAssociatedObject(cell, &kDrawerCellOrigClips)) {
            objc_setAssociatedObject(cell, &kDrawerCellOrigClips, @(cell.clipsToBounds), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        objc_setAssociatedObject(cell, &kDrawerCellRemoved, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        cell.clipsToBounds = YES;
        cell.contentView.hidden = YES;
        DKAdjustFade(cell.contentView, 0.0, CGSizeZero);
        DKAdjustAlpha(cell, 0.0);
    } else {
        if (objc_getAssociatedObject(cell, &kDrawerCellRemoved)) {
            NSNumber *origClips = objc_getAssociatedObject(cell, &kDrawerCellOrigClips);
            cell.clipsToBounds = origClips ? origClips.boolValue : NO;
            objc_setAssociatedObject(cell, &kDrawerCellOrigClips, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(cell, &kDrawerCellRemoved, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        cell.contentView.hidden = NO;
        if (DKAdjustFadeFactor(cell.contentView) < 1.0) {
            DKAdjustFade(cell.contentView, 1.0, cell.contentView.bounds.size);
        }
        DKAdjustAlpha(cell, 1.0);
    }
}

static void DKDrawerBind(AWELeftSideBarViewController *vc, UICollectionView *list,
                         UICollectionViewCell *cell, NSIndexPath *path) {
    NSSet *hidden = objc_getAssociatedObject(vc, &kDrawerHidden);
    if (!cell || !path) return;
    if (!hidden.count) {
        DKDrawerSetCellRemoved(cell, NO);
        objc_setAssociatedObject(cell, &kDrawerSettingsAlignment, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKAdjustTransform(cell, CGAffineTransformIdentity);
        return;
    }
    NSString *title = DKDrawerMatch(cell.contentView, hidden);
    BOOL settings = [title isEqualToString:@"设置"];
    BOOL only = DKDrawerOnlySettings(vc);
    BOOL remove = !settings && (only || title != nil);
    DKDrawerSetCellRemoved(cell, remove);
    BOOL profile = [objc_getAssociatedObject(vc, &kDrawerProfile) boolValue];
    BOOL topPartnerHidden = profile ? [hidden containsObject:@"扫一扫"] : [hidden containsObject:@"天气和城市"];
    if (settings && (only || topPartnerHidden)) {
        objc_setAssociatedObject(cell, &kDrawerSettingsAlignment, @(only), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKDrawerAlignSettings(cell);
    } else {
        objc_setAssociatedObject(cell, &kDrawerSettingsAlignment, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKAdjustTransform(cell, CGAffineTransformIdentity);
    }

    NSMutableSet *items = objc_getAssociatedObject(list, &kDrawerItems);
    if (remove == [items containsObject:path]) return;
    if (!items) {
        items = [NSMutableSet set];
        objc_setAssociatedObject(list, &kDrawerItems, items, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (remove) [items addObject:path];
    else [items removeObject:path];
    DKDrawerInvalidate(list);
}

static BOOL DKDrawerEmptySection(UICollectionView *list, NSInteger section) {
    if ([objc_getAssociatedObject(list, &kDrawerSections) containsIndex:section]) return YES;
    NSSet *items = objc_getAssociatedObject(list, &kDrawerItems);
    if (!items.count) return NO;
    NSInteger count = [list numberOfItemsInSection:section];
    if (!count || count > (NSInteger)items.count) return NO;
    for (NSInteger i = 0; i < count; ++i) {
        if (![items containsObject:[NSIndexPath indexPathForItem:i inSection:section]]) return NO;
    }
    return YES;
}

%hook AWELeftSideBarViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    [gDrawers addObject:self];
    DKDrawerConfigure(self, YES);
    if ([objc_getAssociatedObject(self, &kDrawerHidden) count]) [self.view setNeedsLayout];
}
- (void)viewDidLayoutSubviews {
    %orig;
    DKDrawerConfigure(self, NO);
    NSSet *hidden = objc_getAssociatedObject(self, &kDrawerHidden);
    if (!hidden.count) return;
    UICollectionView *list = self.collectionView;
    for (UIView *sub in list.subviews) {
        if (![sub isKindOfClass:UICollectionViewCell.class]) continue;
        UICollectionViewCell *cell = (UICollectionViewCell *)sub;
        DKDrawerBind(self, list, cell, [list indexPathForCell:cell]);
    }
}
- (void)updateLeftSideBarModel:(id)model {
    DKDrawerResetList(self.collectionView);
    %orig;
}
- (void)updateLeftSideBarModelForDynamicModule:(id)model withAnimation:(BOOL)animated {
    DKDrawerResetList(self.collectionView);
    %orig;
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)list cellForItemAtIndexPath:(NSIndexPath *)path {
    UICollectionViewCell *cell = %orig;
    DKDrawerBind(self, list, cell, path);
    return cell;
}
- (UICollectionReusableView *)collectionView:(UICollectionView *)list viewForSupplementaryElementOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)path {
    UICollectionReusableView *view = %orig;
    DKDrawerHeader(self, list, view, path);
    return view;
}
- (CGSize)collectionView:(UICollectionView *)list layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)path {
    if ([objc_getAssociatedObject(list, &kDrawerItems) containsObject:path]
        || [objc_getAssociatedObject(list, &kDrawerSections) containsIndex:path.section]) return CGSizeZero;
    return %orig;
}
- (UIEdgeInsets)collectionView:(UICollectionView *)list layout:(UICollectionViewLayout *)layout insetForSectionAtIndex:(NSInteger)section {
    if (DKDrawerEmptySection(list, section)) return UIEdgeInsetsZero;
    return %orig;
}
- (CGSize)collectionView:(UICollectionView *)list layout:(UICollectionViewLayout *)layout referenceSizeForHeaderInSection:(NSInteger)section {
    if (DKDrawerEmptySection(list, section)) return CGSizeZero;
    return %orig;
}
- (UIEdgeInsets)collectionView:(UICollectionView *)list layout:(UICollectionViewLayout *)layout borderEdgeInsertsForSection:(NSInteger)section {
    if (DKDrawerEmptySection(list, section)) return UIEdgeInsetsZero;
    return %orig;
}
- (BOOL)collectionView:(UICollectionView *)list hasBorderForSection:(NSInteger)section {
    if (DKDrawerEmptySection(list, section)) return NO;
    return %orig;
}
- (BOOL)ifCellHeightVisibleForSectionAtIndex:(NSInteger)section {
    if (DKDrawerEmptySection(self.collectionView, section)) return NO;
    return %orig;
}
- (CGFloat)collectionView:(UICollectionView *)list layout:(UICollectionViewLayout *)layout minimumLineSpacingForSectionAtIndex:(NSInteger)section {
    if (DKDrawerEmptySection(list, section)) return 0.0;
    return %orig;
}
- (CGFloat)collectionView:(UICollectionView *)list layout:(UICollectionViewLayout *)layout minimumInteritemSpacingForSectionAtIndex:(NSInteger)section {
    if (DKDrawerEmptySection(list, section)) return 0.0;
    return %orig;
}
%end

%hook AWELeftSideBarFunctionContainerView
- (void)updateModules:(id)modules {
    DKDrawerResetList(self.collectionView);
    %orig;
}
- (void)layoutSubviews {
    %orig;
    [gFunctionLists addObject:self];
    AWELeftSideBarViewController *vc = DKDrawerOwner(self);
    NSSet *hidden = objc_getAssociatedObject(vc, &kDrawerHidden);
    BOOL noFooter = DKDrawerOnlySettings(vc) || [hidden containsObject:@"更多功能"];
    DKAdjustAlpha(self.footerView, noFooter ? 0.0 : 1.0);
    DKAdjustAlpha(self.gradientFooterView, noFooter ? 0.0 : 1.0);
    if (!hidden.count) return;
    UICollectionView *list = self.collectionView;
    for (UIView *sub in list.subviews) {
        if (![sub isKindOfClass:UICollectionViewCell.class]) continue;
        UICollectionViewCell *cell = (UICollectionViewCell *)sub;
        DKDrawerBind(vc, list, cell, [list indexPathForCell:cell]);
    }
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)list cellForItemAtIndexPath:(NSIndexPath *)path {
    UICollectionViewCell *cell = %orig;
    DKDrawerBind(DKDrawerOwner(self), list, cell, path);
    return cell;
}
- (UICollectionReusableView *)collectionView:(UICollectionView *)list viewForSupplementaryElementOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)path {
    UICollectionReusableView *view = %orig;
    DKDrawerHeader(DKDrawerOwner(self), list, view, path);
    return view;
}
- (CGSize)collectionView:(UICollectionView *)list layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)path {
    if ([objc_getAssociatedObject(list, &kDrawerItems) containsObject:path]
        || [objc_getAssociatedObject(list, &kDrawerSections) containsIndex:path.section]) return CGSizeZero;
    return %orig;
}
- (UIEdgeInsets)collectionView:(UICollectionView *)list layout:(UICollectionViewLayout *)layout insetForSectionAtIndex:(NSInteger)section {
    if (DKDrawerEmptySection(list, section)) return UIEdgeInsetsZero;
    return %orig;
}
- (CGSize)collectionView:(UICollectionView *)list layout:(UICollectionViewLayout *)layout referenceSizeForHeaderInSection:(NSInteger)section {
    if (DKDrawerEmptySection(list, section)) return CGSizeZero;
    return %orig;
}
- (UIEdgeInsets)collectionView:(UICollectionView *)list layout:(UICollectionViewLayout *)layout borderEdgeInsertsForSection:(NSInteger)section {
    if (DKDrawerEmptySection(list, section)) return UIEdgeInsetsZero;
    return %orig;
}
- (CGFloat)collectionView:(UICollectionView *)list layout:(UICollectionViewLayout *)layout minimumLineSpacingForSectionAtIndex:(NSInteger)section {
    if (DKDrawerEmptySection(list, section)) return 0.0;
    return %orig;
}
- (CGFloat)collectionView:(UICollectionView *)list layout:(UICollectionViewLayout *)layout minimumInteritemSpacingForSectionAtIndex:(NSInteger)section {
    if (DKDrawerEmptySection(list, section)) return 0.0;
    return %orig;
}
%end

%hook AWELeftSideBarBaseCollectionViewCell
- (void)applyLayoutAttributes:(UICollectionViewLayoutAttributes *)layoutAttributes {
    %orig;
    if ([objc_getAssociatedObject(self, &kDrawerCellRemoved) boolValue]) {
        DKDrawerSetCellRemoved(self, YES);
    } else {
        DKDrawerAlignSettings(self);
    }
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if ([objc_getAssociatedObject(self, &kDrawerCellRemoved) boolValue]) return nil;
    return %orig;
}
- (void)layoutSubviews {
    %orig;
    if ([objc_getAssociatedObject(self, &kDrawerCellRemoved) boolValue]) {
        DKDrawerSetCellRemoved(self, YES);
    } else {
        DKDrawerAlignSettings(self);
    }
}
- (void)prepareForReuse {
    DKDrawerSetCellRemoved(self, NO);
    objc_setAssociatedObject(self, &kDrawerSettingsAlignment, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKAdjustTransform(self, CGAffineTransformIdentity);
    %orig;
}
%end

%group DKDrawerReusableHooks
%hook AWELeftSideBarCollectionReusableView
- (void)applyLayoutAttributes:(UICollectionViewLayoutAttributes *)attr {
    %orig;
    UICollectionView *list = [self.superview isKindOfClass:UICollectionView.class]
        ? (UICollectionView *)self.superview : nil;
    BOOL hasRemovals = list && (objc_getAssociatedObject(list, &kDrawerItems) != nil
                             || objc_getAssociatedObject(list, &kDrawerSections) != nil);
    BOOL emptySec = (list && attr.indexPath) ? DKDrawerEmptySection(list, attr.indexPath.section) : NO;
    BOOL emptyDecorSliver = hasRemovals
        && attr.representedElementCategory == UICollectionElementCategoryDecorationView
        && CGRectGetHeight(attr.frame) <= 10.5;
    if (emptySec || emptyDecorSliver) {
        objc_setAssociatedObject(self, &kDrawerReusableHidden, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        self.hidden = YES;
        DKAdjustAlpha(self, 0.0);
    } else if (objc_getAssociatedObject(self, &kDrawerReusableHidden)) {
        objc_setAssociatedObject(self, &kDrawerReusableHidden, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        self.hidden = NO;
        DKAdjustAlpha(self, 1.0);
    }
}
- (void)prepareForReuse {
    if (objc_getAssociatedObject(self, &kDrawerReusableHidden)) {
        objc_setAssociatedObject(self, &kDrawerReusableHidden, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        self.hidden = NO;
        DKAdjustAlpha(self, 1.0);
    }
    %orig;
}
%end
%end

static void DKDrawerRefresh(void) {
    for (AWELeftSideBarViewController *vc in gDrawers.allObjects) {
        DKDrawerConfigure(vc, YES);
        for (AWELeftSideBarFunctionContainerView *container in gFunctionLists.allObjects) {
            if (DKDrawerOwner(container) != vc) continue;
            DKDrawerResetList(container.collectionView);
            [container.collectionView reloadData];
            [container setNeedsLayout];
        }
        [vc.collectionView reloadData];
        [vc.view setNeedsLayout];
    }
}

%ctor {
    gDrawers = [NSHashTable weakObjectsHashTable];
    gFunctionLists = [NSHashTable weakObjectsHashTable];
    for (int side = 0; side < 2; ++side) {
        for (NSString *title in DKDrawerTitles(side)) {
            NSString *key = DKDrawerKey(side, title);
            DKSettingsRegister(key, ^AWESettingItemModel *{
                AWESettingItemModel *item = [title isEqualToString:@"仅保留设置"]
                    ? DKMakeSwitch(key, title, @"隐藏其他内容，设置入口在顶端居中。再关闭可恢复之前的选择。")
                    : DKMakeInvertedSwitch(key, title, nil);
                return DKSettingsOnChange(item, ^{ DKDrawerRefresh(); });
            });
        }
    }
    %init;
    if (NSClassFromString(@"AWELeftSideBarCollectionReusableView")) {
        %init(DKDrawerReusableHooks);
    }
}
