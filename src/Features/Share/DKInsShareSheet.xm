#import <CoreText/CoreText.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "DouyinHeaders.h"
#import "DKInstagramStyle.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKKeys.h"
#import "DKShareMenu.h"
#import "DKUtils.h"
#import "DKSheetGeometry.h"

@interface AWESharePanelViewController (DKInsShareLayout)
@property (nonatomic, readonly) UIStackView *containerStackView;
- (double)getTotalHeight;
@end

@interface AWESharePanelContainerViewController (DKInsShareLayout)
@property (nonatomic, readonly) double currentKeyboardHeight;
- (BOOL)updateContentHeight:(double)height keyboardHeight:(double)keyboardHeight
               layoutIfNeed:(BOOL)layout animateSheetHeight:(BOOL)animate;
@end

@interface AWESharePanelFunctionCell (DKInsShareLayout)
@property (nonatomic, readonly) UILabel *titleLabel;
@end

@interface DKInsShareContacts : UIView
@end

@interface DKInsShareRecipientCellTarget : UICollectionViewCell
@end

@interface DKInsShareRecentCellTarget : UICollectionViewCell
@end

static void DKShareInsSyncDarkInkInView(UIView *view, BOOL dark, NSUInteger depth);

static const CGFloat kShareSearchHeight = 56.0;
static const CGFloat kShareSide = 18.0;
static const CGFloat kShareControlSide = 44.0;
static const CGFloat kShareContactHeight = 114.0;
static const CGFloat kDKInsShareTopCornerRadius = 34.0;
static char kShareStateKey, kShareContactOwnerKey, kShareContainerKey, kShareContactGeometryKey, kShareSyncQueuedKey;
static char kShareCornerSavedKey, kShareAppearedKey, kShareBoundsWatchersKey, kShareRestylingCellKey;

@interface DKInsSavedLayerCorner : NSObject
@property (nonatomic, weak) UIView *view;
@property (nonatomic) CGFloat cornerRadius;
@property (nonatomic, copy) CALayerCornerCurve cornerCurve;
@property (nonatomic) CACornerMask maskedCorners;
@property (nonatomic) BOOL masksToBounds;
@end
@implementation DKInsSavedLayerCorner
@end

static void DKShareApplyLargeTopCorner(UIView *view, NSMutableArray<DKInsSavedLayerCorner *> *savedList) {
    if (!view) return;
    DKInsSavedLayerCorner *snap = objc_getAssociatedObject(view, &kShareCornerSavedKey);
    if (!snap) {
        snap = [DKInsSavedLayerCorner new];
        snap.view = view;
        snap.cornerRadius = view.layer.cornerRadius;
        snap.cornerCurve = view.layer.cornerCurve ?: kCACornerCurveCircular;
        snap.maskedCorners = view.layer.maskedCorners;
        snap.masksToBounds = view.layer.masksToBounds;
        objc_setAssociatedObject(view, &kShareCornerSavedKey, snap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (![savedList containsObject:snap]) [savedList addObject:snap];
    BOOL floating = DKPrefBool(DKKeySharePanelFloatingSheet);
    CGFloat radius = floating
        ? DKSheetRadius(view.bounds.size.width > 0 ? view.bounds.size.width : 420.0,
                        view.bounds.size.height > 0 ? view.bounds.size.height : 560.0,
                        DKSheetSide(view.window ? view.window.bounds.size.width : 440.0),
                        view.window ? view.window.safeAreaInsets.bottom : 34.0)
        : kDKInsShareTopCornerRadius;
    if (fabs(view.layer.cornerRadius - radius) > 0.25) {
        view.layer.cornerRadius = radius;
    }
    view.layer.cornerCurve = kCACornerCurveContinuous;
    view.layer.maskedCorners = floating
        ? (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner)
        : (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);
    view.layer.masksToBounds = YES;
}

static void DKShareRestoreSavedCorners(NSArray<DKInsSavedLayerCorner *> *savedList) {
    for (DKInsSavedLayerCorner *snap in savedList) {
        UIView *v = snap.view;
        if (!v) continue;
        v.layer.cornerRadius = snap.cornerRadius;
        v.layer.cornerCurve = snap.cornerCurve ?: kCACornerCurveCircular;
        v.layer.maskedCorners = snap.maskedCorners;
        v.layer.masksToBounds = snap.masksToBounds;
        objc_setAssociatedObject(v, &kShareCornerSavedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
static NSHashTable<AWESharePanelViewController *> *gSharePanels;
static Class gShareContactWrapperClass, gShareRecipientCellClass, gShareRecentCellClass;

@interface DKInsShareGrid : UICollectionViewLayout
@property (nonatomic, copy) NSString *query;
@property (nonatomic, copy) NSDictionary<NSIndexPath *, NSString *> *names;
@property (nonatomic, readonly) NSInteger visibleCount;
@end

@implementation DKInsShareGrid {
    NSArray<NSNumber *> *_sectionEnds;
    NSArray<NSIndexPath *> *_filteredPaths;
    NSDictionary<NSIndexPath *, NSNumber *> *_filteredIndexes;
    CGFloat _columnWidth;
    NSInteger _visibleCount;
}

- (void)prepareLayout {
    [super prepareLayout];
    UICollectionView *list = self.collectionView;
    _columnWidth = MAX(0.0, (CGRectGetWidth(list.bounds) - 2 * kShareSide) / 3.0);
    BOOL filtering = self.query.length != 0;
    NSInteger sectionCount = list.numberOfSections;
    NSMutableArray<NSNumber *> *ends = [NSMutableArray arrayWithCapacity:sectionCount];
    NSMutableArray<NSIndexPath *> *paths = filtering ? [NSMutableArray array] : nil;
    NSMutableDictionary<NSIndexPath *, NSNumber *> *indexes = filtering ? [NSMutableDictionary dictionary] : nil;
    NSInteger total = 0;
    for (NSInteger section = 0; section < sectionCount; section++) {
        NSInteger count = [list numberOfItemsInSection:section];
        total += count;
        [ends addObject:@(total)];
        if (!filtering) continue;
        for (NSInteger item = 0; item < count; item++) {
            NSIndexPath *path = [NSIndexPath indexPathForItem:item inSection:section];
            if (![self.names[path] localizedStandardContainsString:self.query]) continue;
            indexes[path] = @(paths.count);
            [paths addObject:path];
        }
    }
    _sectionEnds = ends;
    _filteredPaths = paths;
    _filteredIndexes = indexes;
    _visibleCount = filtering ? (NSInteger)paths.count : total;
}

- (NSInteger)visibleCount {
    return _visibleCount;
}

- (CGSize)collectionViewContentSize {
    NSInteger rows = (_visibleCount + 2) / 3;
    return CGSizeMake(CGRectGetWidth(self.collectionView.bounds), rows ? rows * kShareContactHeight + 12.0 : 0.0);
}

- (UICollectionViewLayoutAttributes *)attributesForPath:(NSIndexPath *)path gridIndex:(NSInteger)index {
    UICollectionViewLayoutAttributes *attributes = [UICollectionViewLayoutAttributes layoutAttributesForCellWithIndexPath:path];
    if (index < 0) attributes.hidden = YES;
    else attributes.frame = CGRectMake(kShareSide + _columnWidth * (index % 3), 6.0 + kShareContactHeight * (index / 3),
                                       _columnWidth, kShareContactHeight);
    return attributes;
}

- (NSArray<UICollectionViewLayoutAttributes *> *)layoutAttributesForElementsInRect:(CGRect)rect {
    NSInteger rowCount = (_visibleCount + 2) / 3;
    CGFloat firstRow = floor((CGRectGetMinY(rect) - 6.0) / kShareContactHeight);
    CGFloat lastRow = ceil((CGRectGetMaxY(rect) - 6.0) / kShareContactHeight);
    NSInteger first = (NSInteger)MIN(rowCount, MAX(0.0, firstRow)) * 3;
    NSInteger end = MIN(_visibleCount, (NSInteger)MIN(rowCount, MAX(0.0, lastRow)) * 3);
    if (first >= end) return @[];

    NSMutableArray<UICollectionViewLayoutAttributes *> *visible = [NSMutableArray arrayWithCapacity:end - first];
    NSUInteger section = 0;
    NSInteger sectionStart = 0;
    for (NSInteger index = first; index < end; index++) {
        NSIndexPath *path;
        if (_filteredPaths) {
            path = _filteredPaths[index];
        } else {
            while (index >= _sectionEnds[section].integerValue) {
                sectionStart = _sectionEnds[section++].integerValue;
            }
            path = [NSIndexPath indexPathForItem:index - sectionStart inSection:section];
        }
        UICollectionViewLayoutAttributes *attrs = [self attributesForPath:path gridIndex:index];
        if (CGRectIntersectsRect(attrs.frame, rect)) [visible addObject:attrs];
    }
    return visible;
}

- (UICollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)path {
    NSInteger index = -1;
    if (_filteredIndexes) {
        NSNumber *value = _filteredIndexes[path];
        if (value) index = value.integerValue;
    } else if (path.section >= 0 && path.section < (NSInteger)_sectionEnds.count) {
        NSInteger start = path.section ? _sectionEnds[path.section - 1].integerValue : 0;
        NSInteger end = _sectionEnds[path.section].integerValue;
        if (path.item >= 0 && path.item < end - start) index = start + path.item;
    }
    return [self attributesForPath:path gridIndex:index];
}

- (BOOL)shouldInvalidateLayoutForBoundsChange:(CGRect)bounds {
    return fabs(CGRectGetWidth(bounds) - CGRectGetWidth(self.collectionView.bounds)) > 0.5;
}
@end

static UILabel *DKShareContactName(UICollectionViewCell *cell) {
    for (UIView *view in cell.contentView.subviews) {
        if ([view isKindOfClass:UILabel.class]) return (UILabel *)view;
    }
    return nil;
}

static NSIndexPath *DKShareGroupPath(UICollectionView *actions) {
    NSIndexPath *direct = nil;
    for (UICollectionViewCell *candidate in actions.visibleCells) {
        if (![candidate isKindOfClass:NSClassFromString(@"AWESharePanelFunctionCell")]) continue;
        AWESharePanelFunctionCell *cell = (AWESharePanelFunctionCell *)candidate;
        NSString *title = cell.titleLabel.text;
        if ([title isEqualToString:@"分享至群"] || [title isEqualToString:@"分享给群"]) {
            return [actions indexPathForCell:cell];
        }
        if ([title isEqualToString:@"私信"] || [title isEqualToString:@"更多好友"]) {
            direct = [actions indexPathForCell:cell];
        }
    }
    return direct;
}

@interface DKInsShareState : NSObject <UITextFieldDelegate>
@property (nonatomic, weak) UIView *wrapper;
@property (nonatomic, weak) UIView *slot;
@property (nonatomic, weak) UIView *actionSlot;
@property (nonatomic, weak) UICollectionView *contacts;
@property (nonatomic, weak) UICollectionView *actions;
@property (nonatomic, weak) UIStackView *actionStack;
@property (nonatomic) UIEdgeInsets originalMargins;
@property (nonatomic) BOOL originalRelativeMargins;
@property (nonatomic) CGFloat originalSpacing;
@property (nonatomic, strong) DKInsShareGrid *grid;
@property (nonatomic, strong) UICollectionViewLayout *nativeLayout;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *nativeHeights;
@property (nonatomic, strong) NSLayoutConstraint *slotHeight;
@property (nonatomic, strong) UITextField *search;
@property (nonatomic, strong) UIButton *group;
@property (nonatomic, weak) UIButton *hiddenCloseButton;
@property (nonatomic) BOOL closeWasHidden;
@property (nonatomic) BOOL heightReconciled;
@property (nonatomic) UIUserInterfaceStyle controlsStyle;
@property (nonatomic, strong) UIView *grabber;
@property (nonatomic, strong) UIView *divider;
@property (nonatomic, strong) UIView *tint;
@property (nonatomic, strong) UILabel *empty;
@property (nonatomic, strong) NSMutableArray<DKInsSavedLayerCorner *> *savedCorners;
@property (nonatomic) UIEdgeInsets nativeInsets;
@property (nonatomic) UIScrollViewContentInsetAdjustmentBehavior nativeInsetAdjustment;
@property (nonatomic) UIScrollViewKeyboardDismissMode nativeKeyboardDismiss;
@property (nonatomic) CGRect nativeListFrame, nativeWrapperFrame;
@property (nonatomic) CGPoint nativeOffset;
@property (nonatomic) BOOL nativeVertical, nativeHorizontal, nativeIndicators;
- (void)layoutContacts;
- (void)syncCloseButtonIn:(AWESharePanelViewController *)panel;
- (void)invalidateNames;
- (void)restoreActions;
- (void)restore;
@end

static void DKShareRestoreInsContact(UICollectionViewCell *cell);
static void DKShareStyleInsContact(UICollectionViewCell *cell);

@implementation DKInsShareState
- (void)layoutContacts {
    CGFloat width = CGRectGetWidth(self.wrapper.bounds);
    CGFloat height = CGRectGetHeight(self.wrapper.bounds);
    if (width <= 0.0 || height <= 0.0) return;
    UIUserInterfaceStyle style = DKInsPageInterfaceStyle(self.wrapper);
    if (self.controlsStyle != style) {
        self.controlsStyle = style;
        BOOL light = style == UIUserInterfaceStyleLight;
        UIColor *ink = [UIColor colorWithWhite:light ? 0.10 : 1.0 alpha:1.0];
        UIColor *fill = [UIColor colorWithWhite:light ? 0.0 : 1.0 alpha:light ? 0.08 : 0.13];
        self.search.backgroundColor = fill;
        self.search.textColor = ink;
        self.search.leftView.tintColor = [ink colorWithAlphaComponent:0.70];
        self.search.keyboardAppearance = light ? UIKeyboardAppearanceLight : UIKeyboardAppearanceDark;
        self.search.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"搜索联系人"
            attributes:@{NSForegroundColorAttributeName: [ink colorWithAlphaComponent:0.65]}];
        self.group.backgroundColor = fill;
        self.group.tintColor = ink;
        self.grabber.backgroundColor = [ink colorWithAlphaComponent:0.46];
        self.divider.backgroundColor = [ink colorWithAlphaComponent:0.16];
        self.empty.textColor = [ink colorWithAlphaComponent:0.72];
        self.tint.backgroundColor = light ? [UIColor colorWithWhite:0.96 alpha:0.54]
                                         : [UIColor colorWithRed:0.10 green:0.12 blue:0.16 alpha:0.62];
    }
    NSIndexPath *groupPath = DKShareGroupPath(self.actions);
    self.group.enabled = groupPath != nil;
    self.group.alpha = groupPath ? 1.0 : 0.45;

    CGRect listFrame = CGRectMake(0.0, kShareSearchHeight, width, MAX(0.0, height - kShareSearchHeight));
    if (!CGRectEqualToRect(self.contacts.frame, listFrame)) {
        self.contacts.frame = listFrame;
        [self.grid invalidateLayout];
        [self.contacts layoutIfNeeded];
    }
    for (UICollectionViewCell *visibleCell in self.contacts.visibleCells) {
        DKShareRestoreInsContact(visibleCell);
        [visibleCell setNeedsLayout];
        [visibleCell layoutIfNeeded];
        DKShareStyleInsContact(visibleCell);
    }
    const CGFloat inset = kShareSide, gap = 8.0;
    CGFloat y = (kShareSearchHeight - kShareControlSide) * 0.5;
    CGFloat groupX = width - inset - kShareControlSide;
    CGRect searchFrame = CGRectMake(inset, y, MAX(0.0, groupX - gap - inset), kShareControlSide);
    CGRect groupFrame = CGRectMake(groupX, y, kShareControlSide, kShareControlSide);
    if (!CGRectEqualToRect(self.search.frame, searchFrame)) self.search.frame = searchFrame;
    if (!CGRectEqualToRect(self.group.frame, groupFrame)) self.group.frame = groupFrame;
    self.empty.frame = CGRectMake(inset, kShareSearchHeight + 16.0, MAX(0.0, width - 2 * inset), 30.0);
}

- (void)syncCloseButtonIn:(AWESharePanelViewController *)panel {
    BOOL hide = panel && DKPrefBool(DKKeyInsShareHideClose);
    UIButton *button = self.hiddenCloseButton;
    if (button && (!hide || ![button isDescendantOfView:panel.viewIfLoaded])) {
        button.hidden = self.closeWasHidden;
        self.hiddenCloseButton = nil;
        button = nil;
    }
    if (!hide) return;
    if (!button) {
        button = DKShareCloseButton(panel);
        self.closeWasHidden = button.hidden;
        self.hiddenCloseButton = button;
    }
    if (!button.hidden) button.hidden = YES;
}

- (void)searchChanged {
    UICollectionView *list = self.contacts;
    DKInsShareGrid *grid = self.grid;
    NSString *query = [self.search.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (query.length && !grid.names) {
        // Let UIKit request the host's configured cells at their original index paths.
        // The size change is synchronous and stays inside the current layout transaction.
        grid.query = nil;
        [grid invalidateLayout];
        [list setContentOffset:CGPointZero animated:NO];
        [list layoutIfNeeded];
        CGRect frame = list.frame;
        NSMutableDictionary *names = [NSMutableDictionary dictionary];
        [UIView performWithoutAnimation:^{
            CGRect indexFrame = frame;
            indexFrame.size.height = MAX(frame.size.height, grid.collectionViewContentSize.height);
            list.frame = indexFrame;
            [list layoutIfNeeded];
            for (UICollectionViewCell *cell in list.visibleCells) {
                NSIndexPath *path = [list indexPathForCell:cell];
                NSString *name = DKShareContactName(cell).text;
                if (path && name.length) names[path] = name;
            }
            list.frame = frame;
        }];
        grid.names = names;
    }
    grid.query = query;
    [grid invalidateLayout];
    [list setContentOffset:CGPointZero animated:NO];
    [list layoutIfNeeded];
    self.empty.hidden = !query.length || grid.visibleCount != 0;
}

- (void)invalidateNames {
    self.grid.names = nil;
    if (self.search.text.length) [self searchChanged];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)openGroup {
    UICollectionView *list = self.actions;
    NSIndexPath *path = DKShareGroupPath(list);
    id<UICollectionViewDelegate> delegate = list.delegate;
    if (!path || ![delegate respondsToSelector:@selector(collectionView:didSelectItemAtIndexPath:)]) return;
    if ([delegate respondsToSelector:@selector(collectionView:shouldSelectItemAtIndexPath:)]
        && ![delegate collectionView:list shouldSelectItemAtIndexPath:path]) return;
    [self.search resignFirstResponder];
    [delegate collectionView:list didSelectItemAtIndexPath:path];
}

- (void)restoreActions {
    UIStackView *stack = self.actionStack;
    if (!stack) return;
    stack.layoutMarginsRelativeArrangement = self.originalRelativeMargins;
    stack.layoutMargins = self.originalMargins;
    UICollectionViewLayout *layout = self.actions.collectionViewLayout;
    if ([layout isKindOfClass:UICollectionViewFlowLayout.class]) {
        ((UICollectionViewFlowLayout *)layout).minimumLineSpacing = self.originalSpacing;
    }
    self.actionStack = nil;
}

- (void)restore {
    [self restoreActions];
    [self syncCloseButtonIn:nil];
    [self.search resignFirstResponder];
    [self.search removeFromSuperview];
    [self.group removeFromSuperview];
    [self.grabber removeFromSuperview];
    [self.divider removeFromSuperview];
    [self.empty removeFromSuperview];
    [self.tint removeFromSuperview];
    DKShareRestoreSavedCorners(self.savedCorners);
    [self.savedCorners removeAllObjects];
    objc_setAssociatedObject(self.wrapper, &kShareContactOwnerKey, nil, OBJC_ASSOCIATION_ASSIGN);
    self.slotHeight.active = NO;
    [NSLayoutConstraint activateConstraints:self.nativeHeights];
    UICollectionView *list = self.contacts;
    BOOL hasGrid = list.collectionViewLayout == self.grid;
    for (UICollectionViewCell *cell in list.visibleCells) DKShareRestoreInsContact(cell);
    if (hasGrid) list.collectionViewLayout = self.nativeLayout;
    list.contentInsetAdjustmentBehavior = self.nativeInsetAdjustment;
    list.contentInset = self.nativeInsets;
    list.alwaysBounceVertical = self.nativeVertical;
    list.alwaysBounceHorizontal = self.nativeHorizontal;
    list.showsVerticalScrollIndicator = self.nativeIndicators;
    list.keyboardDismissMode = self.nativeKeyboardDismiss;
    list.frame = self.nativeListFrame;
    list.contentOffset = self.nativeOffset;
    if (hasGrid) [list reloadData];
    self.wrapper.frame = self.nativeWrapperFrame;
    [self.wrapper setNeedsLayout];
}
@end

static UICollectionView *DKShareFindList(UIView *view) {
    if ([view isKindOfClass:UICollectionView.class]) return (UICollectionView *)view;
    for (UIView *child in view.subviews) {
        UICollectionView *list = DKShareFindList(child);
        if (list) return list;
    }
    return nil;
}

static UICollectionView *DKShareFindContacts(UIView *view) {
    if ([view isKindOfClass:gShareContactWrapperClass]) return DKShareFindList(view);
    if ([view isKindOfClass:UICollectionView.class]) {
        // The contacts list may be nested inside another carrier in the native sheet.
        UICollectionView *list = (UICollectionView *)view;
        for (UICollectionViewCell *cell in list.visibleCells) {
            if ([cell isKindOfClass:gShareRecipientCellClass] || [cell isKindOfClass:gShareRecentCellClass]) return list;
        }
        return nil;
    }
    for (UIView *child in view.subviews) {
        UICollectionView *list = DKShareFindContacts(child);
        if (list) return list;
    }
    return nil;
}

static void DKShareBindActions(DKInsShareState *state, UIStackView *stack) {
    if ([state.actions isDescendantOfView:stack] && !state.actionSlot.hidden) return;
    [state restoreActions];
    state.actions = nil;
    state.actionSlot = nil;
    [state.divider removeFromSuperview];
    for (UIView *slot in stack.arrangedSubviews) {
        if (slot == state.slot || slot.hidden) continue;
        UICollectionView *list = DKShareFindList(slot);
        for (UICollectionViewCell *cell in list.visibleCells) {
            if (![cell isKindOfClass:%c(AWESharePanelFunctionCell)]) continue;
            state.actions = list;
            state.actionSlot = slot;
            [slot addSubview:state.divider];
            return;
        }
    }
}

// 功能栏是内层 UIStackView 的 arrangedSubview，直接改列表 frame 会被下一次布局覆盖。
static void DKShareAlignInsActions(DKInsShareState *state) {
    UICollectionView *list = state.actions;
    UIStackView *stack = (UIStackView *)list.superview;
    if (state.actionStack != stack) [state restoreActions];
    if (![stack isKindOfClass:UIStackView.class] || ![stack.arrangedSubviews containsObject:list]) return;
    AWESharePanelFunctionCell *cell = (AWESharePanelFunctionCell *)list.visibleCells.firstObject;
    if (![cell isKindOfClass:%c(AWESharePanelFunctionCell)] || !cell.imageView.superview) return;
    CGFloat item = CGRectGetWidth(cell.bounds);
    CGFloat icon = CGRectGetWidth(cell.imageView.bounds);
    CGFloat width = CGRectGetWidth(stack.bounds);
    if (icon <= 0 || item < icon || width < 2 * item) return;
    UICollectionViewFlowLayout *flow = [list.collectionViewLayout isKindOfClass:UICollectionViewFlowLayout.class]
        ? (UICollectionViewFlowLayout *)list.collectionViewLayout : nil;
    if (!state.actionStack) {
        state.actionStack = stack;
        state.originalMargins = stack.layoutMargins;
        state.originalRelativeMargins = stack.layoutMarginsRelativeArrangement;
        state.originalSpacing = flow.minimumLineSpacing;
    }
    CGFloat leading = CGRectGetMinX([state.search convertRect:state.search.bounds toView:stack]);
    CGFloat iconInset = CGRectGetMinX([cell.imageView convertRect:cell.imageView.bounds toView:cell]);
    DKShareRowLayout row = DKShareActionRow(width, item, leading, iconInset);
    UIEdgeInsets margins = state.originalRelativeMargins ? state.originalMargins : UIEdgeInsetsZero;
    margins.left = margins.right = row.frameX;
    if (!UIEdgeInsetsEqualToEdgeInsets(stack.layoutMargins, margins)) stack.layoutMargins = margins;
    if (!stack.layoutMarginsRelativeArrangement) stack.layoutMarginsRelativeArrangement = YES;
    if (flow && fabs(flow.minimumLineSpacing - row.spacing) > .01) {
        flow.minimumLineSpacing = row.spacing;
    }
}

static AWESharePanelContainerViewController *DKShareInsContainer(AWESharePanelViewController *panel) {
    Class container = %c(AWESharePanelContainerViewController);
    for (UIViewController *parent = panel.parentViewController; parent; parent = parent.parentViewController) {
        if ([parent isKindOfClass:container]) return (AWESharePanelContainerViewController *)parent;
    }
    return nil;
}

static CGFloat DKShareInsHeight(UIView *view) {
    CGFloat height = CGRectGetHeight(view.window.bounds);
    if (height <= 0.0) height = CGRectGetHeight(UIScreen.mainScreen.bounds);
    return round(height * 0.55);
}

static DKInsShareState *DKShareInstallGrid(AWESharePanelViewController *panel, UIStackView *stack) {
    UICollectionView *contacts = nil;
    UIView *contactSlot = nil;
    for (UIView *slot in stack.arrangedSubviews) {
        if (slot.hidden) continue;
        contacts = DKShareFindContacts(slot);
        if (contacts) {
            contactSlot = slot;
            break;
        }
    }
    if (!contacts || CGRectGetWidth(contacts.superview.bounds) <= 0.0) return nil;

    DKInsShareState *state = [DKInsShareState new];
    UIView *wrapper = contacts.superview;
    state.wrapper = wrapper;
    state.slot = contactSlot;
    state.contacts = contacts;
    state.nativeLayout = contacts.collectionViewLayout;
    state.nativeInsets = contacts.contentInset;
    state.nativeInsetAdjustment = contacts.contentInsetAdjustmentBehavior;
    state.nativeKeyboardDismiss = contacts.keyboardDismissMode;
    state.nativeListFrame = contacts.frame;
    state.nativeWrapperFrame = wrapper.frame;
    state.nativeOffset = contacts.contentOffset;
    state.nativeVertical = contacts.alwaysBounceVertical;
    state.nativeHorizontal = contacts.alwaysBounceHorizontal;
    state.nativeIndicators = contacts.showsVerticalScrollIndicator;

    NSMutableArray *fixedHeights = [NSMutableArray array];
    for (NSLayoutConstraint *constraint in [contactSlot.constraints arrayByAddingObjectsFromArray:stack.constraints]) {
        if (constraint.active && constraint.firstItem == contactSlot && constraint.firstAttribute == NSLayoutAttributeHeight
            && !constraint.secondItem && constraint.relation == NSLayoutRelationEqual) [fixedHeights addObject:constraint];
    }
    state.nativeHeights = fixedHeights;
    [NSLayoutConstraint deactivateConstraints:fixedHeights];
    state.slotHeight = [contactSlot.heightAnchor constraintEqualToConstant:CGRectGetHeight(contactSlot.bounds)];
    state.slotHeight.priority = UILayoutPriorityRequired - 1;
    state.slotHeight.active = YES;

    state.grid = [DKInsShareGrid new];
    contacts.collectionViewLayout = state.grid;
    contacts.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    contacts.contentInset = UIEdgeInsetsZero;
    contacts.alwaysBounceVertical = YES;
    contacts.alwaysBounceHorizontal = NO;
    contacts.showsVerticalScrollIndicator = YES;
    contacts.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    contacts.contentOffset = CGPointZero;

    state.search = [UITextField new];
    state.search.font = [UIFont systemFontOfSize:15.0];
    state.search.returnKeyType = UIReturnKeySearch;
    state.search.accessibilityLabel = @"搜索联系人";
    state.search.clearButtonMode = UITextFieldViewModeWhileEditing;
    state.search.layer.cornerRadius = kShareControlSide * 0.5;
    state.search.layer.cornerCurve = kCACornerCurveCircular;
    state.search.delegate = state;
    UIView *searchAccessory = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, 44.0, kShareControlSide)];
    searchAccessory.userInteractionEnabled = NO;
    UIImageView *magnifier = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"magnifyingglass"
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17.0 weight:UIImageSymbolWeightMedium]]];
    magnifier.frame = CGRectMake(15.0, (kShareControlSide - 19.0) * 0.5, 19.0, 19.0);
    magnifier.contentMode = UIViewContentModeScaleAspectFit;
    [searchAccessory addSubview:magnifier];
    state.search.leftView = searchAccessory;
    state.search.leftViewMode = UITextFieldViewModeAlways;
    [state.search addTarget:state action:@selector(searchChanged) forControlEvents:UIControlEventEditingChanged];
    [wrapper addSubview:state.search];

    state.group = [UIButton buttonWithType:UIButtonTypeSystem];
    state.group.layer.cornerRadius = kShareControlSide * 0.5;
    state.group.layer.cornerCurve = kCACornerCurveCircular;
    state.group.accessibilityLabel = @"分享至群或更多好友";
    UIImage *groupIcon = [UIImage systemImageNamed:@"person.2.badge.plus"] ?: [UIImage systemImageNamed:@"person.2"];
    [state.group setImage:groupIcon forState:UIControlStateNormal];
    [state.group addTarget:state action:@selector(openGroup) forControlEvents:UIControlEventTouchUpInside];
    [wrapper addSubview:state.group];

    state.empty = [UILabel new];
    state.empty.text = @"无匹配联系人";
    state.empty.textAlignment = NSTextAlignmentCenter;
    state.empty.font = [UIFont systemFontOfSize:14.0];
    state.empty.hidden = YES;
    [wrapper addSubview:state.empty];

    state.grabber = [UIView new];
    state.grabber.layer.cornerRadius = 2.0;
    state.grabber.userInteractionEnabled = NO;
    [stack.arrangedSubviews.firstObject addSubview:state.grabber];
    state.savedCorners = [NSMutableArray arrayWithCapacity:4];
    state.tint = [[UIView alloc] initWithFrame:panel.view.bounds];
    state.tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    state.tint.userInteractionEnabled = NO;
    state.tint.layer.cornerRadius = kDKInsShareTopCornerRadius;
    state.tint.layer.cornerCurve = kCACornerCurveContinuous;
    state.tint.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    state.tint.layer.masksToBounds = YES;
    if (stack.superview == panel.view) [panel.view insertSubview:state.tint belowSubview:stack];

    state.divider = [UIView new];
    state.divider.userInteractionEnabled = NO;
    DKShareBindActions(state, stack);

    objc_setAssociatedObject(panel, &kShareStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(wrapper, &kShareContactOwnerKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return state;
}

static void DKShareSyncInsPanel(AWESharePanelViewController *panel) {
    if (!panel.isViewLoaded) return;
    DKInsShareState *state = objc_getAssociatedObject(panel, &kShareStateKey);
    AWESharePanelContainerViewController *container = DKShareInsContainer(panel);
    if (!gSharePanels) gSharePanels = [NSHashTable weakObjectsHashTable];
    [gSharePanels addObject:panel];
    if (!DKInstagramStyleEnabled()) {
        if (container) objc_setAssociatedObject(container, &kShareContainerKey, nil, OBJC_ASSOCIATION_ASSIGN);
        if (state) {
            [state restore];
            objc_setAssociatedObject(panel, &kShareStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (![panel respondsToSelector:@selector(containerStackView)]) return;
    UIStackView *stack = panel.containerStackView;
    if (state && (!state.slot || ![stack.arrangedSubviews containsObject:state.slot]
        || ![state.contacts isDescendantOfView:state.slot] || state.contacts.collectionViewLayout != state.grid)) {
        if (container) objc_setAssociatedObject(container, &kShareContainerKey, nil, OBJC_ASSOCIATION_ASSIGN);
        [state restore];
        objc_setAssociatedObject(panel, &kShareStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        state = nil;
    }
    BOOL firstLayout = !state;
    if (firstLayout) state = DKShareInstallGrid(panel, stack);
    if (!state) return;
    [state syncCloseButtonIn:panel];
    DKShareBindActions(state, stack);
    if (container) objc_setAssociatedObject(container, &kShareContainerKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // 图一 1:1 大弧度连续平滑倒角（34pt）：统一约束面板与宿主 DUXVisualEffectView 顶边载体
    DKShareApplyLargeTopCorner(panel.view, state.savedCorners);
    if (state.tint) {
        BOOL floating = DKPrefBool(DKKeySharePanelFloatingSheet);
        state.tint.layer.cornerRadius = panel.view.layer.cornerRadius;
        state.tint.layer.maskedCorners = floating
            ? (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner)
            : (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);
    }
    UIView *containerRoot = container.viewIfLoaded;
    for (UIView *cur = panel.view.superview; containerRoot && cur && cur != containerRoot; cur = cur.superview) {
        if ([cur isKindOfClass:UIVisualEffectView.class] || cur.layer.cornerRadius > 0.5 || cur.superview == containerRoot) {
            DKShareApplyLargeTopCorner(cur, state.savedCorners);
        }
    }
    if (state.wrapper.superview == state.slot && !CGRectEqualToRect(state.wrapper.frame, state.slot.bounds)) {
        state.wrapper.frame = state.slot.bounds;
    }

    // 先把面板容器高度同步撑至目标 55% 屏高并完成容器布局，再在最终三列网格尺寸下排版联系人 Cell，
    // 彻底避免首帧先在紧凑横条尺寸（48pt）按 70/48=1.458x 放大、随后内部头像扩成 64pt 导致首帧出现 93pt 巨大圆形头像再缩回 70pt。
    if (!state.heightReconciled && container
        && [container respondsToSelector:@selector(currentKeyboardHeight)] && container.currentKeyboardHeight <= 1.0
        && [container respondsToSelector:@selector(updateContentHeight:keyboardHeight:layoutIfNeed:animateSheetHeight:)]) {
        CGFloat expectedHeight = DKShareInsHeight(panel.view);
        if (CGRectGetHeight(panel.view.bounds) >= expectedHeight - 1.0) {
            state.heightReconciled = YES;
        } else {
            state.heightReconciled = YES;
            [UIView performWithoutAnimation:^{
                [container updateContentHeight:expectedHeight keyboardHeight:0.0 layoutIfNeed:YES animateSheetHeight:NO];
            }];
            if (!panel.view.window && CGRectGetHeight(panel.view.bounds) < expectedHeight - 1.0) {
                state.heightReconciled = NO;
            }
        }
    }

    CGFloat otherRows = 0.0;
    for (UIView *slot in stack.arrangedSubviews) {
        if (!slot.hidden && slot != state.slot) otherRows += CGRectGetHeight(slot.bounds) + stack.spacing;
    }
    CGFloat height = CGRectGetHeight(panel.view.bounds) - panel.view.safeAreaInsets.bottom - otherRows;
    CGFloat target = MAX(kShareSearchHeight + 40.0, height);
    if (fabs(state.slotHeight.constant - target) > 0.5) {
        state.slotHeight.constant = target;
        [panel.view layoutIfNeeded];
    }
    if (state.wrapper.superview == state.slot && !CGRectEqualToRect(state.wrapper.frame, state.slot.bounds)) {
        state.wrapper.frame = state.slot.bounds;
    }
    CGFloat titleWidth = CGRectGetWidth(state.grabber.superview.bounds);
    state.grabber.frame = CGRectMake(round((titleWidth - 32.0) * 0.5), 7.0, 32.0, 4.0);
    CGFloat lineWidth = CGRectGetWidth(state.actionSlot.bounds);
    state.divider.frame = CGRectMake(kShareSide, 3.0, MAX(0.0, lineWidth - 2 * kShareSide), 1.0 / MAX(1.0, panel.view.traitCollection.displayScale));
    if (firstLayout) {
        [state.grid invalidateLayout];
        [state.contacts layoutIfNeeded];
    }
    [state layoutContacts];
    DKShareAlignInsActions(state);
    DKShareInsSyncDarkInkInView(container.viewIfLoaded ?: panel.view,
                                DKInsPageInterfaceStyle(panel.view) == UIUserInterfaceStyleDark, 0);
}

static void DKShareScheduleSync(AWESharePanelViewController *panel) {
    if (!DKInstagramStyleEnabled() || objc_getAssociatedObject(panel, &kShareSyncQueuedKey)) return;
    objc_setAssociatedObject(panel, &kShareSyncQueuedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak AWESharePanelViewController *weakPanel = panel;
    dispatch_async(dispatch_get_main_queue(), ^{
        AWESharePanelViewController *visible = weakPanel;
        if (!visible) return;
        objc_setAssociatedObject(visible, &kShareSyncQueuedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (visible.viewIfLoaded.window) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [UIView performWithoutAnimation:^{
                DKShareSyncInsPanel(visible);
            }];
            [CATransaction commit];
        }
    });
}

void DKInstagramShareSheetRefresh(void) {
    for (AWESharePanelViewController *panel in gSharePanels.allObjects) {
        if (!panel.viewIfLoaded.window) continue;
        BOOL hadGrid = objc_getAssociatedObject(panel, &kShareStateKey) != nil;
        DKShareSyncInsPanel(panel);
        if (!hadGrid) continue;
        AWESharePanelContainerViewController *container = DKShareInsContainer(panel);
        if ([panel respondsToSelector:@selector(getTotalHeight)]
            && [container respondsToSelector:@selector(currentKeyboardHeight)]
            && [container respondsToSelector:@selector(updateContentHeight:keyboardHeight:layoutIfNeed:animateSheetHeight:)]) {
            [container updateContentHeight:panel.getTotalHeight keyboardHeight:container.currentKeyboardHeight
                               layoutIfNeed:YES animateSheetHeight:YES];
        }
    }
}

@interface DKInsContactGeometry : NSObject
@property (nonatomic, weak) UIView *view;
@property (nonatomic) CGRect bounds;
@property (nonatomic) CGPoint center;
@property (nonatomic) CGAffineTransform transform;
@property (nonatomic) CGFloat radius;
@property (nonatomic) NSTextAlignment alignment;
@property (nonatomic) UIViewContentMode contentMode;
@property (nonatomic) BOOL clipsToBounds;
@property (nonatomic) BOOL mutatedBounds;
@property (nonatomic) BOOL mutatedCenter;
@property (nonatomic) BOOL mutatedTransform;
@property (nonatomic) BOOL mutatedContentMode;
@property (nonatomic) BOOL mutatedClipsToBounds;
@property (nonatomic) BOOL replacedAvatarClip;
@property (nonatomic) BOOL masksToBounds;
@property (nonatomic, copy) CALayerCornerCurve cornerCurve;
@property (nonatomic) CACornerMask maskedCorners;
@property (nonatomic, strong) CALayer *mask;
- (void)setAvatarClipRadius:(CGFloat)radius;
@end
@implementation DKInsContactGeometry
- (void)setAvatarClipRadius:(CGFloat)radius {
    CALayer *layer = self.view.layer;
    self.replacedAvatarClip = YES;
    self.masksToBounds = layer.masksToBounds;
    self.cornerCurve = layer.cornerCurve;
    self.maskedCorners = layer.maskedCorners;
    self.mask = layer.mask;
    // An avatar has one clipping boundary, sized with the photo in the same frame.
    layer.mask = nil;
    layer.cornerCurve = kCACornerCurveCircular;
    layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    layer.cornerRadius = radius;
    layer.masksToBounds = YES;
    static NSArray<NSString *> *animKeys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        animKeys = @[ @"bounds", @"bounds.size", @"bounds.origin", @"position",
                      @"transform", @"cornerRadius", @"mask", @"path", @"sublayerTransform" ];
    });
    for (NSString *k in animKeys) {
        [layer removeAnimationForKey:k];
    }
}
@end

static void DKShareStripAvatarAnimationsRecursively(UIView *root, NSUInteger depth) {
    if (!root || depth > 5) return;
    CALayer *layer = root.layer;
    [layer removeAnimationForKey:@"bounds"];
    [layer removeAnimationForKey:@"bounds.size"];
    [layer removeAnimationForKey:@"bounds.origin"];
    [layer removeAnimationForKey:@"position"];
    [layer removeAnimationForKey:@"transform"];
    [layer removeAnimationForKey:@"cornerRadius"];
    [layer removeAnimationForKey:@"mask"];
    for (UIView *sub in root.subviews) {
        DKShareStripAvatarAnimationsRecursively(sub, depth + 1);
    }
}

static void DKShareCollectAvatarImageViews(UIView *root, NSUInteger depth, NSMutableArray<UIImageView *> *out) {
    if (!root || depth > 5) return;
    for (UIView *sub in root.subviews) {
        CGFloat sw = CGRectGetWidth(sub.bounds);
        CGFloat sh = CGRectGetHeight(sub.bounds);
        // 跳过右下角 12~26pt 的在线绿点/火花小角标，仅收集主头像图片层
        if (sw > 0.0 && sw <= 26.0 && sh > 0.0 && sh <= 26.0) continue;
        if ([sub isKindOfClass:UIImageView.class]) {
            [out addObject:(UIImageView *)sub];
        }
        if (sub.subviews.count > 0) {
            DKShareCollectAvatarImageViews(sub, depth + 1, out);
        }
    }
}

static BOOL DKShareViewHasCornerBadgeOutsideCircle(UIView *root) {
    CGFloat rw = CGRectGetWidth(root.bounds);
    CGFloat rh = CGRectGetHeight(root.bounds);
    if (rw <= 26.0 || rh <= 26.0) return NO;
    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha <= 0.01) continue;
        CGFloat sw = CGRectGetWidth(sub.bounds);
        CGFloat sh = CGRectGetHeight(sub.bounds);
        if (sw > 2.0 && sw <= 26.0 && sh > 2.0 && sh <= 26.0) return YES;
    }
    return NO;
}

static BOOL DKShareViewContainsLabel(UIView *root, NSUInteger depth) {
    if (!root || depth > 4) return NO;
    if ([root isKindOfClass:UILabel.class]) return YES;
    for (UIView *sub in root.subviews) {
        if (!sub.hidden && sub.alpha > 0.01 && DKShareViewContainsLabel(sub, depth + 1)) return YES;
    }
    return NO;
}

static char kShareCellDeferredRestyleKey;
static BOOL DKShareCellInInsGrid(UICollectionViewCell *cell);
static void DKShareScheduleCellRestyle(UICollectionViewCell *cell);

static CGFloat DKShareClampAvatarScale(CGFloat avatarSize, CGFloat sourceSide) {
    if (!isfinite(avatarSize) || !isfinite(sourceSide) || avatarSize <= 0.0 || sourceSide < 24.0 || sourceSide > 180.0) {
        return 1.0;
    }
    CGFloat raw = avatarSize / sourceSide;
    return MIN(2.20, MAX(0.45, raw));
}

@interface DKInsShareBoundsSnapshot : NSObject
@property (nonatomic, weak) UIView *observedView;
@property (nonatomic) CGSize postStyleSize;
@property (nonatomic) CGPoint postStyleCenter;
@end

@implementation DKInsShareBoundsSnapshot
@end

static void DKShareDetachBoundsWatchers(UICollectionViewCell *cell) {
    if (!cell) return;
    objc_setAssociatedObject(cell, &kShareBoundsWatchersKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKShareWatchAvatarViewBounds(UIView *view, UICollectionViewCell *cell, NSMutableArray<DKInsShareBoundsSnapshot *> *list) {
    if (!view || !cell || !list) return;
    for (DKInsShareBoundsSnapshot *existing in list) {
        if (existing.observedView == view) return;
    }
    DKInsShareBoundsSnapshot *snap = [DKInsShareBoundsSnapshot new];
    snap.observedView = view;
    snap.postStyleSize = view.bounds.size;
    snap.postStyleCenter = view.center;
    [list addObject:snap];
}

static DKInsContactGeometry *DKShareRememberContactGeometry(UIView *view) {
    DKInsContactGeometry *geometry = [DKInsContactGeometry new];
    geometry.view = view;
    geometry.bounds = view.bounds;
    geometry.center = view.center;
    geometry.transform = view.transform;
    geometry.radius = view.layer.cornerRadius;
    geometry.contentMode = view.contentMode;
    geometry.clipsToBounds = view.clipsToBounds;
    if ([view isKindOfClass:UILabel.class]) geometry.alignment = ((UILabel *)view).textAlignment;
    return geometry;
}

static char kShareInsInkOrigColorKey;
static char kShareInsInkAppliedColorKey;
static char kShareInsInkOrigAttrKey;
static char kShareInsInkAppliedAttrKey;

static UIColor *DKShareInsRemapDarkInk(UIColor *cur, UITraitCollection *traits) {
    if (!cur) return nil;
    UIColor *resolved = traits ? [cur resolvedColorWithTraitCollection:traits] : cur;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    BOOL ok = [resolved getRed:&r green:&g blue:&b alpha:&a];
    if (!ok) {
        CGFloat w = 0;
        ok = [resolved getWhite:&w alpha:&a];
        r = g = b = w;
    }
    if (!ok || a <= 0.05) return nil;
    CGFloat chroma = MAX(r, MAX(g, b)) - MIN(r, MIN(g, b));
    CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    // 严格保留彩色副标题（如火花 1236 橙色），仅提亮深色中性文字
    if (chroma > 0.16 || lum >= 0.58) return nil;
    if (lum < 0.30) return [UIColor colorWithWhite:1.0 alpha:MAX(a, 0.94)];
    return [UIColor colorWithWhite:1.0 alpha:MAX(a * 0.85, 0.70)];
}

static NSAttributedString *DKShareInsRemapDarkAttr(NSAttributedString *attr, UITraitCollection *traits, BOOL *changedOut) {
    if (![attr isKindOfClass:NSAttributedString.class] || attr.length == 0) return nil;
    __block NSMutableAttributedString *mut = nil;
    NSRange full = NSMakeRange(0, attr.length);
    [attr enumerateAttribute:NSForegroundColorAttributeName inRange:full options:0
                  usingBlock:^(id val, NSRange range, __unused BOOL *stop) {
        UIColor *col = [val isKindOfClass:UIColor.class] ? (UIColor *)val : nil;
        if (!col) return;
        UIColor *mapped = DKShareInsRemapDarkInk(col, traits);
        if (mapped) {
            if (!mut) mut = [attr mutableCopy];
            [mut addAttribute:NSForegroundColorAttributeName value:mapped range:range];
        }
    }];
    NSString *ctFgKey = (__bridge NSString *)kCTForegroundColorAttributeName;
    [attr enumerateAttribute:ctFgKey inRange:full options:0
                  usingBlock:^(id val, NSRange range, __unused BOOL *stop) {
        if (!val) return;
        UIColor *col = nil;
        if ([val isKindOfClass:UIColor.class]) {
            col = (UIColor *)val;
        } else if (CFGetTypeID((__bridge CFTypeRef)val) == CGColorGetTypeID()) {
            col = [UIColor colorWithCGColor:(__bridge CGColorRef)val];
        }
        if (!col) return;
        UIColor *mapped = DKShareInsRemapDarkInk(col, traits);
        if (mapped) {
            if (!mut) mut = [attr mutableCopy];
            [mut addAttribute:ctFgKey value:(__bridge id)mapped.CGColor range:range];
            [mut addAttribute:NSForegroundColorAttributeName value:mapped range:range];
        }
    }];
    if (changedOut) *changedOut = (mut != nil);
    return mut;
}

static void DKShareInsSyncDarkInkInView(UIView *view, BOOL dark, NSUInteger depth) {
    if (!view || depth > 14) return;
    NSString *cls = NSStringFromClass(view.class);
    if ([cls isEqualToString:@"DKGlassFlexView"]) return;
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        if (!dark) {
            UIColor *orig = objc_getAssociatedObject(label, &kShareInsInkOrigColorKey);
            if (orig) {
                label.textColor = orig;
                objc_setAssociatedObject(label, &kShareInsInkOrigColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(label, &kShareInsInkAppliedColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            NSAttributedString *origAttr = objc_getAssociatedObject(label, &kShareInsInkOrigAttrKey);
            if (origAttr) {
                label.attributedText = origAttr;
                objc_setAssociatedObject(label, &kShareInsInkOrigAttrKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(label, &kShareInsInkAppliedAttrKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            return;
        }
        UITraitCollection *traits = label.traitCollection;
        UIColor *cur = label.textColor;
        UIColor *applied = objc_getAssociatedObject(label, &kShareInsInkAppliedColorKey);
        if (cur && (!applied || ![cur isEqual:applied])) {
            UIColor *mapped = DKShareInsRemapDarkInk(cur, traits);
            if (mapped) {
                if (!objc_getAssociatedObject(label, &kShareInsInkOrigColorKey)) {
                    objc_setAssociatedObject(label, &kShareInsInkOrigColorKey, cur, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                objc_setAssociatedObject(label, &kShareInsInkAppliedColorKey, mapped, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(label, &kShareInsInkAppliedAttrKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                label.textColor = mapped;
            }
        }
        NSAttributedString *curAttr = label.attributedText;
        NSAttributedString *appliedAttr = objc_getAssociatedObject(label, &kShareInsInkAppliedAttrKey);
        if (curAttr.length > 0 && (!appliedAttr || ![curAttr isEqualToAttributedString:appliedAttr])) {
            BOOL changed = NO;
            NSAttributedString *mappedAttr = DKShareInsRemapDarkAttr(curAttr, traits, &changed);
            if (changed && mappedAttr) {
                if (!objc_getAssociatedObject(label, &kShareInsInkOrigAttrKey)) {
                    objc_setAssociatedObject(label, &kShareInsInkOrigAttrKey, [curAttr copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                objc_setAssociatedObject(label, &kShareInsInkAppliedAttrKey, [mappedAttr copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                label.attributedText = mappedAttr;
            }
        }
        return;
    }
    if ([cls containsString:@"YYLabel"]
        && [view respondsToSelector:@selector(attributedText)]
        && [view respondsToSelector:@selector(setAttributedText:)]) {
        if (!dark) {
            UIColor *orig = objc_getAssociatedObject(view, &kShareInsInkOrigColorKey);
            if (orig && [view respondsToSelector:@selector(setTextColor:)]) {
                ((void (*)(id, SEL, id))objc_msgSend)(view, @selector(setTextColor:), orig);
                objc_setAssociatedObject(view, &kShareInsInkOrigColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(view, &kShareInsInkAppliedColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            NSAttributedString *origAttr = objc_getAssociatedObject(view, &kShareInsInkOrigAttrKey);
            if (origAttr) {
                ((void (*)(id, SEL, id))objc_msgSend)(view, @selector(setAttributedText:), origAttr);
                objc_setAssociatedObject(view, &kShareInsInkOrigAttrKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(view, &kShareInsInkAppliedAttrKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            return;
        }
        UITraitCollection *traits = view.traitCollection;
        if ([view respondsToSelector:@selector(textColor)] && [view respondsToSelector:@selector(setTextColor:)]) {
            UIColor *cur = ((id (*)(id, SEL))objc_msgSend)(view, @selector(textColor));
            UIColor *applied = objc_getAssociatedObject(view, &kShareInsInkAppliedColorKey);
            if ([cur isKindOfClass:UIColor.class] && (!applied || ![cur isEqual:applied])) {
                UIColor *mapped = DKShareInsRemapDarkInk(cur, traits);
                if (mapped) {
                    if (!objc_getAssociatedObject(view, &kShareInsInkOrigColorKey)) {
                        objc_setAssociatedObject(view, &kShareInsInkOrigColorKey, cur, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    objc_setAssociatedObject(view, &kShareInsInkAppliedColorKey, mapped, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    ((void (*)(id, SEL, id))objc_msgSend)(view, @selector(setTextColor:), mapped);
                }
            }
        }
        NSAttributedString *curAttr = ((id (*)(id, SEL))objc_msgSend)(view, @selector(attributedText));
        NSAttributedString *appliedAttr = objc_getAssociatedObject(view, &kShareInsInkAppliedAttrKey);
        if ([curAttr isKindOfClass:NSAttributedString.class] && curAttr.length > 0
            && (!appliedAttr || ![curAttr isEqualToAttributedString:appliedAttr])) {
            BOOL changed = NO;
            NSAttributedString *mappedAttr = DKShareInsRemapDarkAttr(curAttr, traits, &changed);
            if (changed && mappedAttr) {
                if (!objc_getAssociatedObject(view, &kShareInsInkOrigAttrKey)) {
                    objc_setAssociatedObject(view, &kShareInsInkOrigAttrKey, [curAttr copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                objc_setAssociatedObject(view, &kShareInsInkAppliedAttrKey, [mappedAttr copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                ((void (*)(id, SEL, id))objc_msgSend)(view, @selector(setAttributedText:), mappedAttr);
            }
        }
        return;
    }
    for (UIView *sub in view.subviews) DKShareInsSyncDarkInkInView(sub, dark, depth + 1);
}

static void DKShareRestoreInsContact(UICollectionViewCell *cell) {
    if (!cell) return;
    DKShareInsSyncDarkInkInView(cell.contentView, NO, 0);
    DKShareDetachBoundsWatchers(cell);
    NSArray<DKInsContactGeometry *> *saved = objc_getAssociatedObject(cell, &kShareContactGeometryKey);
    if (!saved) return;
    objc_setAssociatedObject(cell, &kShareRestylingCellKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [UIView performWithoutAnimation:^{
        for (DKInsContactGeometry *geometry in saved) {
            UIView *view = geometry.view;
            if (!view) continue;
            if (geometry.mutatedTransform) view.transform = geometry.transform;
            if (geometry.mutatedBounds) view.bounds = geometry.bounds;
            if (geometry.mutatedCenter) view.center = geometry.center;
            if (geometry.mutatedContentMode) view.contentMode = geometry.contentMode;
            if (geometry.mutatedClipsToBounds) view.clipsToBounds = geometry.clipsToBounds;
            if (geometry.replacedAvatarClip) {
                view.layer.cornerRadius = geometry.radius;
                view.layer.mask = geometry.mask;
                view.layer.cornerCurve = geometry.cornerCurve;
                view.layer.maskedCorners = geometry.maskedCorners;
                view.layer.masksToBounds = geometry.masksToBounds;
            }
            if ([view isKindOfClass:UILabel.class]) ((UILabel *)view).textAlignment = geometry.alignment;
        }
    }];
    objc_setAssociatedObject(cell, &kShareRestylingCellKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(cell, &kShareContactGeometryKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKShareStyleInsContact(UICollectionViewCell *cell) {
    if (!cell || [objc_getAssociatedObject(cell, &kShareRestylingCellKey) boolValue]) return;
    // 严格幂等保护：无论外部从 layoutContacts、layoutSubviews 还是 KVO 进入，先还原至未缩放基线再单次计算，
    // 彻底根除 1.458^N 指数叠乘把头像放大数百倍铺满面板。
    if (objc_getAssociatedObject(cell, &kShareContactGeometryKey)) {
        DKShareRestoreInsContact(cell);
    }
    if (!DKShareCellInInsGrid(cell)) return;
    CGFloat width = CGRectGetWidth(cell.bounds);
    // 修复图三：统一全部联系人头像为红框标准 56x56pt 正圆（原生 bounds=56x56 保持 1:1 Identity 零放大零裁切，彻底杜绝一大一小与顶边截断）
    CGFloat avatarSize = MIN(56.0, width - 16.0);
    if (avatarSize < 24.0) return;
    CGRect avatar = CGRectMake(round((width - avatarSize) * 0.5), 4.0, avatarSize, avatarSize);
    UILabel *name = DKShareContactName(cell);
    Class doubleAvatar = NSClassFromString(@"AWEShareDoubleAvatarViewV2");
    NSMutableArray<DKInsContactGeometry *> *saved = [NSMutableArray array];
    NSMutableArray<DKInsShareBoundsSnapshot *> *watchers = [NSMutableArray array];
    CGRect nameTargetFrame = CGRectMake(4.0, CGRectGetMaxY(avatar) + 5.0, width - 8.0, 18.0);
    CGFloat subtitleTopY = CGRectGetMaxY(nameTargetFrame) + 1.0;
    objc_setAssociatedObject(cell, &kShareRestylingCellKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        DKInsContactGeometry *cellGeo = DKShareRememberContactGeometry(cell);
        cellGeo.mutatedClipsToBounds = YES;
        [saved addObject:cellGeo];
        cell.clipsToBounds = YES;

        DKInsContactGeometry *contentGeo = DKShareRememberContactGeometry(cell.contentView);
        contentGeo.mutatedClipsToBounds = YES;
        [saved addObject:contentGeo];
        cell.contentView.clipsToBounds = YES;

        [cell.contentView layoutIfNeeded];
        for (UIView *child in cell.contentView.subviews) {
            DKInsContactGeometry *geometry = DKShareRememberContactGeometry(child);
            [saved addObject:geometry];
            if (!CGAffineTransformIsIdentity(child.transform)) {
                geometry.mutatedTransform = YES;
                child.transform = CGAffineTransformIdentity;
            }
            if (child != name && ![child isKindOfClass:UILabel.class]) {
                [child setNeedsLayout];
                [child layoutIfNeeded];
            }
            CGFloat childWidth = CGRectGetWidth(child.bounds);
            CGFloat childHeight = CGRectGetHeight(child.bounds);
            if (doubleAvatar && [child isKindOfClass:doubleAvatar]) {
                CGFloat sourceSide = MIN(childWidth, childHeight);
                if (sourceSide < 24.0) sourceSide = MAX(childWidth, childHeight);
                if (sourceSide >= 24.0 && sourceSide <= 180.0) {
                    CGFloat scale = DKShareClampAvatarScale(avatarSize, sourceSide);
                    geometry.mutatedTransform = YES;
                    geometry.mutatedCenter = YES;
                    child.transform = CGAffineTransformMakeScale(scale, scale);
                    child.center = CGPointMake(CGRectGetMidX(avatar), CGRectGetMidY(avatar));
                }
                DKShareWatchAvatarViewBounds(child, cell, watchers);
                DKShareStripAvatarAnimationsRecursively(child, 0);
            } else if (child == name) {
                geometry.mutatedBounds = YES;
                geometry.mutatedCenter = YES;
                name.frame = nameTargetFrame;
                name.textAlignment = NSTextAlignmentCenter;
            } else if (childWidth >= 28.0 && childHeight >= 28.0 && [child isKindOfClass:UIImageView.class]) {
                UIImageView *iv = (UIImageView *)child;
                geometry.mutatedContentMode = YES;
                geometry.mutatedClipsToBounds = YES;
                iv.contentMode = UIViewContentModeScaleAspectFill;
                iv.clipsToBounds = YES;
                CGFloat side = MIN(childWidth, childHeight);
                if (side >= 24.0 && side <= 180.0 && fabs(childWidth - childHeight) <= 4.0) {
                    [geometry setAvatarClipRadius:side * 0.5];
                    CGFloat scale = (fabs(side - avatarSize) <= 1.0) ? 1.0 : DKShareClampAvatarScale(avatarSize, side);
                    geometry.mutatedTransform = YES;
                    geometry.mutatedCenter = YES;
                    child.transform = (fabs(scale - 1.0) <= 1e-4) ? CGAffineTransformIdentity : CGAffineTransformMakeScale(scale, scale);
                    child.center = CGPointMake(CGRectGetMidX(avatar), CGRectGetMidY(avatar));
                } else {
                    geometry.mutatedBounds = YES;
                    geometry.mutatedCenter = YES;
                    child.bounds = CGRectMake(0.0, 0.0, avatarSize, avatarSize);
                    child.center = CGPointMake(CGRectGetMidX(avatar), CGRectGetMidY(avatar));
                    [geometry setAvatarClipRadius:avatarSize * 0.5];
                }
                DKShareWatchAvatarViewBounds(child, cell, watchers);
                DKShareStripAvatarAnimationsRecursively(child, 0);
            } else if (childWidth >= 28.0 && childHeight >= 28.0) {
                NSMutableArray<UIImageView *> *innerPhotos = [NSMutableArray arrayWithCapacity:2];
                DKShareCollectAvatarImageViews(child, 0, innerPhotos);
                if (innerPhotos.count > 0) {
                    for (UIImageView *iv in innerPhotos) {
                        [iv.superview layoutIfNeeded];
                        CGFloat iw = CGRectGetWidth(iv.bounds);
                        CGFloat ih = CGRectGetHeight(iv.bounds);
                        if (iw >= 24.0 && ih >= 24.0) {
                            DKInsContactGeometry *photoGeometry = DKShareRememberContactGeometry(iv);
                            photoGeometry.mutatedContentMode = YES;
                            photoGeometry.mutatedClipsToBounds = YES;
                            [saved addObject:photoGeometry];
                            iv.contentMode = UIViewContentModeScaleAspectFill;
                            iv.clipsToBounds = YES;
                            [photoGeometry setAvatarClipRadius:MIN(iw, ih) * 0.5];
                            DKShareWatchAvatarViewBounds(iv, cell, watchers);
                        }
                        for (UIView *anc = iv.superview; anc && anc != child; anc = anc.superview) {
                            CGFloat aw = CGRectGetWidth(anc.bounds);
                            CGFloat ah = CGRectGetHeight(anc.bounds);
                            if (aw >= 24.0 && ah >= 24.0 && fabs(aw - ah) <= 4.0
                                && !DKShareViewHasCornerBadgeOutsideCircle(anc)) {
                                DKInsContactGeometry *wrapGeometry = DKShareRememberContactGeometry(anc);
                                [saved addObject:wrapGeometry];
                                [wrapGeometry setAvatarClipRadius:MIN(aw, ah) * 0.5];
                            }
                        }
                    }

                    if (fabs(childWidth - childHeight) <= 4.0 && childHeight >= 28.0 && childHeight <= 180.0) {
                        CGFloat side = MIN(childWidth, childHeight);
                        if (!DKShareViewHasCornerBadgeOutsideCircle(child)) {
                            [geometry setAvatarClipRadius:side * 0.5];
                        }
                        CGFloat scale = (fabs(side - avatarSize) <= 1.0) ? 1.0 : DKShareClampAvatarScale(avatarSize, side);
                        geometry.mutatedTransform = YES;
                        geometry.mutatedCenter = YES;
                        child.transform = (fabs(scale - 1.0) <= 1e-4) ? CGAffineTransformIdentity : CGAffineTransformMakeScale(scale, scale);
                        child.center = CGPointMake(CGRectGetMidX(avatar), CGRectGetMidY(avatar));
                    } else {
                        UIImageView *primaryPhoto = innerPhotos.firstObject;
                        CGFloat photoSide = MIN(CGRectGetWidth(primaryPhoto.bounds), CGRectGetHeight(primaryPhoto.bounds));
                        if (photoSide >= 24.0 && photoSide <= 180.0) {
                            CGPoint photoCenterInChild = [primaryPhoto.superview convertPoint:primaryPhoto.center toView:child];
                            CGPoint childBoundsMid = CGPointMake(CGRectGetMidX(child.bounds), CGRectGetMidY(child.bounds));
                            CGFloat scale = DKShareClampAvatarScale(avatarSize, photoSide);
                            geometry.mutatedTransform = YES;
                            geometry.mutatedCenter = YES;
                            child.transform = CGAffineTransformMakeScale(scale, scale);
                            child.center = CGPointMake(CGRectGetMidX(avatar) - (photoCenterInChild.x - childBoundsMid.x) * scale,
                                                       CGRectGetMidY(avatar) - (photoCenterInChild.y - childBoundsMid.y) * scale);
                        }
                    }
                    DKShareWatchAvatarViewBounds(child, cell, watchers);
                    DKShareStripAvatarAnimationsRecursively(child, 0);
                } else if (childHeight > 0.0 && childHeight <= 28.0) {
                    geometry.mutatedCenter = YES;
                    child.center = CGPointMake(round(width * 0.5), round(subtitleTopY + childHeight * 0.5));
                    DKShareStripAvatarAnimationsRecursively(child, 0);
                } else {
                    DKShareWatchAvatarViewBounds(child, cell, watchers);
                }
            } else if (childWidth >= 10.0 && childWidth <= 26.0 && childHeight >= 10.0 && childHeight <= 26.0
                       && fabs(childWidth - childHeight) <= 4.0 && !DKShareViewContainsLabel(child, 0)) {
                // 右下角纯图形在线绿点角标
                geometry.mutatedCenter = YES;
                child.center = CGPointMake(CGRectGetMaxX(avatar) - 7.0, CGRectGetMaxY(avatar) - 7.0);
                DKShareStripAvatarAnimationsRecursively(child, 0);
            } else if ([child isKindOfClass:UILabel.class]) {
                UILabel *subLabel = (UILabel *)child;
                CGFloat subH = (childHeight >= 10.0 && childHeight <= 22.0) ? childHeight : 16.0;
                geometry.mutatedBounds = YES;
                geometry.mutatedCenter = YES;
                subLabel.frame = CGRectMake(4.0, subtitleTopY, width - 8.0, subH);
                subLabel.textAlignment = NSTextAlignmentCenter;
                DKShareStripAvatarAnimationsRecursively(child, 0);
            } else if (childHeight > 0.0 && childHeight <= 28.0 && childWidth > 0.0) {
                // 火花连聊天数（🔥1226 / 💧675 / 待重燃）与「在线」副标题容器首帧直接水平居中于昵称正下方，消除首帧滞留左上角跳变
                geometry.mutatedCenter = YES;
                child.center = CGPointMake(round(width * 0.5), round(subtitleTopY + childHeight * 0.5));
                DKShareStripAvatarAnimationsRecursively(child, 0);
            } else if (child != name && ![child isKindOfClass:UILabel.class]) {
                DKShareWatchAvatarViewBounds(child, cell, watchers);
            }
        }
    }];
    [CATransaction commit];
    DKShareInsSyncDarkInkInView(cell.contentView, DKInsPageInterfaceStyle(cell) == UIUserInterfaceStyleDark, 0);
    objc_setAssociatedObject(cell, &kShareRestylingCellKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(cell, &kShareContactGeometryKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (watchers.count > 0) {
        for (DKInsShareBoundsSnapshot *snap in watchers) {
            UIView *v = snap.observedView;
            if (v) {
                snap.postStyleSize = v.bounds.size;
                snap.postStyleCenter = v.center;
            }
        }
        objc_setAssociatedObject(cell, &kShareBoundsWatchersKey, watchers, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UICollectionViewCell *weakCell = cell;
        NSArray<DKInsShareBoundsSnapshot *> *captured = [watchers copy];
        dispatch_async(dispatch_get_main_queue(), ^{
            UICollectionViewCell *strongCell = weakCell;
            if (!strongCell || !strongCell.window) return;
            if (objc_getAssociatedObject(strongCell, &kShareBoundsWatchersKey) != watchers) return;
            BOOL mutatedByHost = NO;
            for (DKInsShareBoundsSnapshot *snap in captured) {
                UIView *v = snap.observedView;
                if (!v || ![v isDescendantOfView:strongCell]) continue;
                if (fabs(v.bounds.size.width - snap.postStyleSize.width) > 0.5
                    || fabs(v.bounds.size.height - snap.postStyleSize.height) > 0.5
                    || fabs(v.center.x - snap.postStyleCenter.x) > 0.5
                    || fabs(v.center.y - snap.postStyleCenter.y) > 0.5) {
                    mutatedByHost = YES;
                    break;
                }
            }
            if (mutatedByHost) {
                objc_setAssociatedObject(strongCell, &kShareBoundsWatchersKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKShareScheduleCellRestyle(strongCell);
            }
        });
    }
}

static void DKShareScheduleCellRestyle(UICollectionViewCell *cell) {
    if (!cell || [objc_getAssociatedObject(cell, &kShareCellDeferredRestyleKey) boolValue]) return;
    objc_setAssociatedObject(cell, &kShareCellDeferredRestyleKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [cell setNeedsLayout];
    __weak UICollectionViewCell *weakCell = cell;
    dispatch_async(dispatch_get_main_queue(), ^{
        UICollectionViewCell *strongCell = weakCell;
        if (!strongCell) return;
        objc_setAssociatedObject(strongCell, &kShareCellDeferredRestyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!strongCell.window || !DKShareCellInInsGrid(strongCell)) return;
        if ([objc_getAssociatedObject(strongCell, &kShareRestylingCellKey) boolValue]) return;
        BOOL prevAnim = [UIView areAnimationsEnabled];
        [UIView setAnimationsEnabled:NO];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [strongCell setNeedsLayout];
        [strongCell layoutIfNeeded];
        [CATransaction commit];
        [UIView setAnimationsEnabled:prevAnim];
    });
}

%group DKInsShareSheet
%hook AWESharePanelViewController

- (double)getTotalHeight {
    double native = %orig;
    if (!DKInstagramStyleEnabled() || !self.isViewLoaded) return native;
    if (!objc_getAssociatedObject(self, &kShareStateKey)) {
        UIStackView *stack = [self respondsToSelector:@selector(containerStackView)] ? self.containerStackView : nil;
        if (!DKShareFindContacts(stack)) return native;
    }
    return MAX(native, DKShareInsHeight(self.viewIfLoaded));
}

- (void)viewDidLayoutSubviews {
    %orig;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        DKShareSyncInsPanel(self);
    }];
    [CATransaction commit];
}

- (void)contactDidFinishRender:(BOOL)rendered {
    %orig;
    DKInsShareState *state = objc_getAssociatedObject(self, &kShareStateKey);
    [state invalidateNames];
    DKShareScheduleSync(self);
}

- (void)functionDidFinishRender {
    %orig;
    DKShareScheduleSync(self);
}

- (void)viewWillAppear:(BOOL)animated {
    objc_setAssociatedObject(self, &kShareAppearedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
    if (DKInstagramStyleEnabled()) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            DKShareSyncInsPanel(self);
        }];
        [CATransaction commit];
    }
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    objc_setAssociatedObject(self, &kShareAppearedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKShareScheduleSync(self);
}

- (NSArray *)dux_sheetShouldRecognizeAsynchronousScrollViewArray {
    NSArray *native = %orig;
    DKInsShareState *state = objc_getAssociatedObject(self, &kShareStateKey);
    UICollectionView *list = state.contacts;
    if (!list || !DKInstagramStyleEnabled() || [native containsObject:list]) return native;
    return [(native ?: @[]) arrayByAddingObject:list];
}
%end

%hook AWESharePanelContainerViewController
- (BOOL)updateContentHeight:(double)height keyboardHeight:(double)keyboardHeight
               layoutIfNeed:(BOOL)layout animateSheetHeight:(BOOL)animate {
    if (height > 0.0 && keyboardHeight <= 1.0 && DKInstagramStyleEnabled()
        && objc_getAssociatedObject(self, &kShareContainerKey)) {
        height = MAX(height, DKShareInsHeight(self.viewIfLoaded));
    }
    return %orig(height, keyboardHeight, layout, animate);
}
%end
%end

%group DKInsShareWrapper
%hook DKInsShareContacts
- (void)layoutSubviews {
    %orig;
    DKInsShareState *state = objc_getAssociatedObject(self, &kShareContactOwnerKey);
    [state layoutContacts];
}
%end
%end

static BOOL DKShareCellInInsGrid(UICollectionViewCell *cell) {
    UIView *v = cell.superview;
    while (v && ![v isKindOfClass:UICollectionView.class]) v = v.superview;
    return v && [((UICollectionView *)v).collectionViewLayout isKindOfClass:DKInsShareGrid.class];
}

%group DKInsShareRecipientCell
%hook DKInsShareRecipientCellTarget
- (void)applyLayoutAttributes:(UICollectionViewLayoutAttributes *)layoutAttributes {
    %orig;
    if (DKShareCellInInsGrid((UICollectionViewCell *)self)) [(UICollectionViewCell *)self setNeedsLayout];
}
- (void)layoutSubviews {
    if (DKShareCellInInsGrid((UICollectionViewCell *)self)) {
        BOOL prevAnim = [UIView areAnimationsEnabled];
        [UIView setAnimationsEnabled:NO];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        DKShareRestoreInsContact((UICollectionViewCell *)self);
        %orig;
        DKShareStyleInsContact((UICollectionViewCell *)self);
        [CATransaction commit];
        [UIView setAnimationsEnabled:prevAnim];
        return;
    }
    DKShareRestoreInsContact((UICollectionViewCell *)self);
    %orig;
}
- (void)prepareForReuse {
    DKShareRestoreInsContact((UICollectionViewCell *)self);
    %orig;
}
%end
%end

%group DKInsShareRecentCell
%hook DKInsShareRecentCellTarget
- (void)applyLayoutAttributes:(UICollectionViewLayoutAttributes *)layoutAttributes {
    %orig;
    if (DKShareCellInInsGrid((UICollectionViewCell *)self)) [(UICollectionViewCell *)self setNeedsLayout];
}
- (void)layoutSubviews {
    if (DKShareCellInInsGrid((UICollectionViewCell *)self)) {
        BOOL prevAnim = [UIView areAnimationsEnabled];
        [UIView setAnimationsEnabled:NO];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        DKShareRestoreInsContact((UICollectionViewCell *)self);
        %orig;
        DKShareStyleInsContact((UICollectionViewCell *)self);
        [CATransaction commit];
        [UIView setAnimationsEnabled:prevAnim];
        return;
    }
    DKShareRestoreInsContact((UICollectionViewCell *)self);
    %orig;
}
- (void)prepareForReuse {
    DKShareRestoreInsContact((UICollectionViewCell *)self);
    %orig;
}
%end
%end

%ctor {
    gShareContactWrapperClass = NSClassFromString(@"AWEIMShareImpl.ShareContactListView");
    gShareRecipientCellClass = NSClassFromString(@"AWEIMShareImpl.ShareContactListTargetCell");
    gShareRecentCellClass = NSClassFromString(@"AWEIMShareImpl.ShareContactListRecentShareCell");
    %init(DKInsShareSheet);
    if (gShareContactWrapperClass) { %init(DKInsShareWrapper, DKInsShareContacts = gShareContactWrapperClass); }
    if (gShareRecipientCellClass) { %init(DKInsShareRecipientCell, DKInsShareRecipientCellTarget = gShareRecipientCellClass); }
    if (gShareRecentCellClass) { %init(DKInsShareRecentCell, DKInsShareRecentCellTarget = gShareRecentCellClass); }
}
