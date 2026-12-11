// 悬浮玻璃底栏 / Instagram 底栏开启时，让推荐流的整页行高与分页原点同已延伸的表高严格一致；
// 同时提供「上下滑动顺畅（信息流连滑）」无极连续惯性滚动引擎，彻底解除抖音 41.5+ AWEPageSnapController 单视频锁页限制，
// 实现真正无极悬停、单次挥动顺滑连刷 2~5+ 条视频与原生 120Hz 自由惯性连滑及自动预取/起播。

#import "DouyinHeaders.h"
#import "DKVideoFeedTable.h"
#import "DKVideoFullscreen.h"
#import "DKFeedImmersionGeometry.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <string.h>
#import <objc/message.h>
#import <objc/runtime.h>

static const UIScrollViewDecelerationRate kDKFeedSteplessDecelerationRate = (UIScrollViewDecelerationRate)0.9990;

struct DKGlassFeedHeightStats {
    BOOL installed;
    NSUInteger runs;
    NSUInteger preparations;
    NSUInteger changes;
};

static DKGlassFeedHeightStats gDKGlassFeedCellStats = {};
static DKGlassFeedHeightStats gDKGlassFeedRowStats = {};
static DKGlassFeedHeightStats gDKGlassFeedSnapStats = {};
static DKGlassFeedHeightStats gDKGlassFeedOriginStats = {};

static NSHashTable<UITableView *> *gDKSmoothManagedTables = nil;
static Class gDKFeedSafeTableBaseClass = Nil;
static Class gDKFeedControllerClass = Nil;
static Class gDKDetailControllerClass = Nil;
static char kDKFeedSmoothStateKey;
static BOOL gDKSmoothUpdatingPageSnap = NO;

@interface UIScrollView (DKPageSnapPrivate)
- (id)perf_pageSnapController;
- (void)setPerf_pageSnapController:(id)controller;
- (BOOL)stopDeceleratingIfNecessaryWithTargetContentOffset:(CGPoint *)targetContentOffset;
- (void)scrollToTargetContentOffset:(CGPoint)offset behavior:(long long)behavior duration:(double)duration interval:(double)interval complete:(id)complete;
- (void)awe_page_setContentOffset_v2:(CGPoint)offset;
@end

@interface UITableView (DKScrollEndPrivate)
- (void)_scrollViewWillEndDraggingWithVelocity:(CGPoint)velocity targetContentOffset:(CGPoint *)targetContentOffset;
@end

@interface AWEFeedTableViewController (DKFeedSmoothPrefetch)
- (void)prefetchFeedListIfNeeded:(long long)index;
- (void)playVideoOnScrollDidEnd;
- (void)p_registerSmartSlideDecisionStrategyForPageSnapController:(id)snapController;
@end

@interface DKFeedSmoothScrollState : NSObject
@property (nonatomic, strong) id savedPageSnapController;
@property (nonatomic, assign) CGFloat coastingTargetY;
@property (nonatomic, assign) CFTimeInterval suppressHostSnapUntil;
@property (nonatomic, assign) NSInteger lastPrefetchedRow;
@property (nonatomic, assign) BOOL isMultiRowCoast;
@property (nonatomic, assign) BOOL appliedNormalDeceleration;
@property (nonatomic, assign) BOOL originalPagingEnabled;
@property (nonatomic, assign) UIScrollViewDecelerationRate originalDecelerationRate;
@property (nonatomic, assign) BOOL syncingProperties;
@end

@implementation DKFeedSmoothScrollState
@end

static DKFeedSmoothScrollState *DKFeedSmoothStateForTable(UITableView *table, BOOL create) {
    if (!table) return nil;
    DKFeedSmoothScrollState *state = objc_getAssociatedObject(table, &kDKFeedSmoothStateKey);
    if (!state && create) {
        state = [DKFeedSmoothScrollState new];
        state.lastPrefetchedRow = -1;
        objc_setAssociatedObject(table, &kDKFeedSmoothStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}

static BOOL DKFeedSmoothContinuousScrollEnabled(void) {
    return DKPrefBool(DKKeyFeedSmoothContinuousScroll);
}

static BOOL DKFeedSmoothIsEligibleController(id delegate) {
    if (!delegate) return NO;
    if (gDKFeedControllerClass && [delegate isKindOfClass:gDKFeedControllerClass]) return YES;
    if (gDKDetailControllerClass && [delegate isKindOfClass:gDKDetailControllerClass]) return YES;
    return NO;
}

static BOOL DKFeedSmoothIsManagedFeedTable(UIScrollView *scroll) {
    if (!scroll || ![scroll isKindOfClass:UITableView.class]) return NO;
    if ([gDKSmoothManagedTables containsObject:(UITableView *)scroll]) return YES;
    if (gDKFeedSafeTableBaseClass && [scroll isKindOfClass:gDKFeedSafeTableBaseClass]) return YES;
    id delegate = scroll.delegate;
    return DKFeedSmoothIsEligibleController(delegate)
        && [delegate respondsToSelector:@selector(tableView)] && [delegate tableView] == scroll;
}

static BOOL DKFeedSmoothShouldBypassPageSnapAllowUnlaidOut(UIScrollView *scroll, BOOL requireSizedBounds) {
    if (!NSThread.isMainThread || !DKFeedSmoothContinuousScrollEnabled()) return NO;
    if (!DKFeedSmoothIsManagedFeedTable(scroll)) return NO;
    id delegate = scroll.delegate;
    UIViewController *vc = [delegate isKindOfClass:UIViewController.class] ? (UIViewController *)delegate : nil;
    if (DKVideoUsesNativeSearchGeometry(scroll, vc)) return NO;
    if (CGRectGetHeight(scroll.bounds) < 200.0 || CGRectGetWidth(scroll.bounds) < 120.0) {
        BOOL waitingForMount = NO;
        if (requireSizedBounds || !DKVideoFeedTableIsSelectedRoot((UITableView *)scroll, &waitingForMount)) return NO;
    }
    if (!CGAffineTransformIsIdentity(scroll.transform)) return NO;
    return YES;
}

static BOOL DKFeedSmoothShouldBypassPageSnap(UIScrollView *scroll) {
    return DKFeedSmoothShouldBypassPageSnapAllowUnlaidOut(scroll, YES);
}

static BOOL DKFeedSmoothScrollActiveForController(UIViewController *controller, UIScrollView *scroll) {
    if (!NSThread.isMainThread || !DKFeedSmoothContinuousScrollEnabled() || !controller) return NO;
    if (![controller respondsToSelector:@selector(tableView)]) return NO;
    UITableView *table = [(AWEFeedTableViewController *)controller tableView];
    if (!table || (scroll && scroll != table) || ![table isKindOfClass:UITableView.class]) return NO;
    if (DKVideoUsesNativeSearchGeometry(table, controller)) return NO;
    if (CGRectGetHeight(table.bounds) < 200.0 || CGRectGetWidth(table.bounds) < 120.0) return NO;
    if (!CGAffineTransformIsIdentity(table.transform)) return NO;
    return YES;
}

static void DKFeedSetPageSnapInstanceEnabled(id snapController, BOOL enabled) {
    if (!snapController) return;
    SEL setEnabledSel = @selector(setEnabled:);
    if ([snapController respondsToSelector:setEnabledSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(snapController, setEnabledSel, enabled);
    }
}

static void DKSyncTableDecelerationMode(UITableView *table, BOOL smoothOn) {
    if (!NSThread.isMainThread || !table) return;
    id delegate = table.delegate;
    UIViewController *vc = [delegate isKindOfClass:UIViewController.class] ? (UIViewController *)delegate : nil;
    if (smoothOn && DKVideoUsesNativeSearchGeometry(table, vc)) smoothOn = NO;
    if (!gDKSmoothManagedTables) gDKSmoothManagedTables = [NSHashTable weakObjectsHashTable];
    [gDKSmoothManagedTables addObject:table];
    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, YES);
    if (state.syncingProperties) return;
    state.syncingProperties = YES;

    if (smoothOn) {
        if (!state.appliedNormalDeceleration) {
            state.originalPagingEnabled = table.pagingEnabled;
            state.originalDecelerationRate = table.decelerationRate;
        }
        if ([table respondsToSelector:@selector(perf_pageSnapController)]
            && [table respondsToSelector:@selector(setPerf_pageSnapController:)]) {
            gDKSmoothUpdatingPageSnap = YES;
            id currentSnap = [table perf_pageSnapController];
            if (currentSnap) {
                state.savedPageSnapController = currentSnap;
                DKFeedSetPageSnapInstanceEnabled(currentSnap, NO);
                [table setPerf_pageSnapController:nil];
            } else if (state.savedPageSnapController) {
                DKFeedSetPageSnapInstanceEnabled(state.savedPageSnapController, NO);
            }
            gDKSmoothUpdatingPageSnap = NO;
        }
        if (table.pagingEnabled) table.pagingEnabled = NO;
        if (fabs(table.decelerationRate - kDKFeedSteplessDecelerationRate) > 1e-5) {
            table.decelerationRate = kDKFeedSteplessDecelerationRate;
        }
        state.appliedNormalDeceleration = YES;
    } else if (state.appliedNormalDeceleration || state.savedPageSnapController) {
        if (state.appliedNormalDeceleration) {
            table.pagingEnabled = state.originalPagingEnabled;
            table.decelerationRate = state.originalDecelerationRate > 0.0
                ? state.originalDecelerationRate : UIScrollViewDecelerationRateFast;
        }
        state.appliedNormalDeceleration = NO;
        state.isMultiRowCoast = NO;
        state.suppressHostSnapUntil = 0.0;
        if (state.savedPageSnapController
            && [table respondsToSelector:@selector(setPerf_pageSnapController:)]) {
            gDKSmoothUpdatingPageSnap = YES;
            DKFeedSetPageSnapInstanceEnabled(state.savedPageSnapController, YES);
            [table setPerf_pageSnapController:state.savedPageSnapController];
            state.savedPageSnapController = nil;
            gDKSmoothUpdatingPageSnap = NO;
        }
    }

    state.syncingProperties = NO;
}

void DKVideoFeedSmoothScrollRefreshTables(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKVideoFeedSmoothScrollRefreshTables(); });
        return;
    }
    BOOL smoothOn = DKFeedSmoothContinuousScrollEnabled();
    for (UITableView *table in gDKSmoothManagedTables.allObjects) {
        DKSyncTableDecelerationMode(table, smoothOn);
    }
}

static BOOL DKFeedSmoothIsUserCoastProtected(UITableView *table) {
    if (!table) return NO;
    if (table.dragging || table.tracking || table.decelerating) return YES;
    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, NO);
    return (state != nil && CACurrentMediaTime() < state.suppressHostSnapUntil);
}

BOOL DKVideoFeedSmoothScrollIsCoastingFlyBy(UITableView *table) {
    if (!table || !table.decelerating || table.dragging || !DKFeedSmoothContinuousScrollEnabled()) return NO;
    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, NO);
    if (!state || !state.isMultiRowCoast) return NO;
    CGFloat pageH = MAX(320.0, CGRectGetHeight(table.bounds));
    return fabs(state.coastingTargetY - table.contentOffset.y) > pageH * 1.15;
}

static NSInteger DKFeedRowCount(UITableView *table) {
    if (!table || [table numberOfSections] <= 0) return 0;
    return [table numberOfRowsInSection:0];
}

static NSInteger DKFeedNearestRowForOffsetY(UITableView *table, CGFloat offsetY) {
    NSInteger count = DKFeedRowCount(table);
    if (count <= 0) return 0;
    CGFloat pageH = MAX(1.0, CGRectGetHeight(table.bounds));
    CGFloat probeY = MAX(0.0, offsetY + pageH * 0.5);
    NSIndexPath *hit = [table indexPathForRowAtPoint:CGPointMake(CGRectGetMidX(table.bounds), probeY)];
    if (hit && hit.section == 0 && hit.row >= 0 && hit.row < count) {
        return hit.row;
    }
    NSInteger approx = (NSInteger)llround(offsetY / pageH);
    return MAX(0, MIN(count - 1, approx));
}

static BOOL DKFeedGetRowMinY(UITableView *table, NSInteger row, CGFloat *outMinY) {
    NSInteger count = DKFeedRowCount(table);
    if (count <= 0 || row < 0 || row >= count) return NO;
    CGRect rect = [table rectForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    if (CGRectIsEmpty(rect) || !isfinite(CGRectGetMinY(rect))) return NO;
    if (outMinY) *outMinY = CGRectGetMinY(rect);
    return YES;
}

static CGFloat DKFeedClampTargetOffsetY(UITableView *table, CGFloat rawY) {
    UIEdgeInsets inset = table.adjustedContentInset;
    CGFloat minY = -inset.top;
    CGFloat contentH = table.contentSize.height;
    NSInteger rowCount = DKFeedRowCount(table);
    CGFloat pageH = CGRectGetHeight(table.bounds);
    if (rowCount > 0 && pageH > 200.0) {
        contentH = MAX(contentH, (CGFloat)rowCount * pageH);
    }
    CGFloat maxY = MAX(minY, contentH - pageH + inset.bottom);
    return MIN(MAX(rawY, minY), maxY);
}

static CGFloat DKFeedComputeSteplessInertialTargetY(UITableView *table, CGFloat velocityY, CGFloat uiKitEntryTargetY) {
    CGFloat currentY = table.contentOffset.y;
    if (!isfinite(velocityY) || fabs(velocityY) < 0.012) {
        return DKFeedClampTargetOffsetY(table, currentY);
    }
    const double lnRate = log((double)kDKFeedSteplessDecelerationRate);
    CGFloat projectedY = currentY + (CGFloat)((double)velocityY / (-lnRate));
    if (isfinite(uiKitEntryTargetY)) {
        if (velocityY > 0.0 && uiKitEntryTargetY > projectedY) projectedY = uiKitEntryTargetY;
        else if (velocityY < 0.0 && uiKitEntryTargetY < projectedY) projectedY = uiKitEntryTargetY;
    }
    return DKFeedClampTargetOffsetY(table, projectedY);
}

static void DKFeedApplySteplessTargetOnWillEndDragging(UITableView *table,
                                                       UIViewController *controller,
                                                       CGPoint velocity,
                                                       CGPoint *targetContentOffset,
                                                       CGFloat entryTargetY) {
    if (!table || !targetContentOffset) return;
    CGFloat freeTargetY = DKFeedComputeSteplessInertialTargetY(table, velocity.y, entryTargetY);
    targetContentOffset->y = freeTargetY;

    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, YES);
    CGFloat pageH = MAX(320.0, CGRectGetHeight(table.bounds));
    CGFloat travel = fabs(freeTargetY - table.contentOffset.y);
    state.coastingTargetY = freeTargetY;
    state.isMultiRowCoast = (travel > pageH * 1.15);
    double glideWindow = (fabs(velocity.y) >= 0.012) ? fmin(3.0, fmax(0.45, (double)travel / 900.0 + 0.55)) : 0.18;
    state.suppressHostSnapUntil = CACurrentMediaTime() + glideWindow;

    NSInteger rowCount = DKFeedRowCount(table);
    NSInteger projectedRow = DKFeedNearestRowForOffsetY(table, freeTargetY);
    if (controller && rowCount > 0 && projectedRow >= rowCount - 6
        && [controller respondsToSelector:@selector(prefetchFeedListIfNeeded:)]) {
        state.lastPrefetchedRow = projectedRow;
        [(AWEFeedTableViewController *)controller prefetchFeedListIfNeeded:(long long)projectedRow];
    }
}

static BOOL DKGlassFeedHeightActive(UITableView *table) {
    return NSThread.isMainThread && !DKVideoFullscreenOn() && table
        && CGAffineTransformIsIdentity(table.transform)
        && fabs(CGRectGetMinY(table.frame)) <= 0.5
        && DKVideoFeedTableImmersionActive(table);
}

static BOOL DKGlassFeedPrepareHeight(AWEFeedTableViewController *controller,
                                     UITableView *table,
                                     DKGlassFeedHeightStats *stats) {
    if (!DKGlassFeedHeightActive(table) || table != controller.tableView) return NO;
    stats->runs++;
    if (DKVideoFeedTablePrepareForController(controller, table)) stats->preparations++;
    return YES;
}

static double DKGlassFeedHeight(UITableView *table, double nativeHeight,
                                DKGlassFeedHeightStats *stats) {
    if (!DKGlassFeedHeightActive(table)) return nativeHeight;
    NSNumber *original = DKVideoFeedTableOriginalHeight(table);
    if (!original) return nativeHeight;
    double height = DKFeedImmersiveRowHeight(nativeHeight, original.doubleValue,
                                            CGRectGetHeight(table.bounds));
    if (fabs(height - nativeHeight) > 0.5) stats->changes++;
    return height;
}

NSString *DKGlassFeedRowHeightStats(void) {
    return [NSString stringWithFormat:
        @"玻璃首页行高 固定=%@ 跑=%lu 表准备=%lu 修正=%lu  "
         "表代理=%@ 跑=%lu 表准备=%lu 修正=%lu  "
         "分页=%@ 跑=%lu 表准备=%lu 修正=%lu  "
         "原点=%@ 跑=%lu 修正=%lu  顺滑无极连滑=%@",
        gDKGlassFeedCellStats.installed ? @"已安装" : @"入口缺失",
        (unsigned long)gDKGlassFeedCellStats.runs,
        (unsigned long)gDKGlassFeedCellStats.preparations,
        (unsigned long)gDKGlassFeedCellStats.changes,
        gDKGlassFeedRowStats.installed ? @"已安装" : @"入口缺失",
        (unsigned long)gDKGlassFeedRowStats.runs,
        (unsigned long)gDKGlassFeedRowStats.preparations,
        (unsigned long)gDKGlassFeedRowStats.changes,
        gDKGlassFeedSnapStats.installed ? @"已安装" : @"入口缺失",
        (unsigned long)gDKGlassFeedSnapStats.runs,
        (unsigned long)gDKGlassFeedSnapStats.preparations,
        (unsigned long)gDKGlassFeedSnapStats.changes,
        gDKGlassFeedOriginStats.installed ? @"已安装" : @"入口缺失",
        (unsigned long)gDKGlassFeedOriginStats.runs,
        (unsigned long)gDKGlassFeedOriginStats.changes,
        DKFeedSmoothContinuousScrollEnabled() ? @"开" : @"关"];
}

%group DKFeedSmoothPageSnapBypassHooks
%hook UIScrollView

- (id)perf_pageSnapController {
    if (NSThread.isMainThread && !gDKSmoothUpdatingPageSnap
        && DKFeedSmoothShouldBypassPageSnapAllowUnlaidOut(self, NO)) {
        return nil;
    }
    return %orig;
}

- (void)setPerf_pageSnapController:(id)controller {
    if (NSThread.isMainThread && !gDKSmoothUpdatingPageSnap
        && DKFeedSmoothShouldBypassPageSnapAllowUnlaidOut(self, NO)) {
        DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable((UITableView *)self, YES);
        if (controller) {
            state.savedPageSnapController = controller;
            DKFeedSetPageSnapInstanceEnabled(controller, NO);
        }
        if (!gDKSmoothManagedTables) gDKSmoothManagedTables = [NSHashTable weakObjectsHashTable];
        [gDKSmoothManagedTables addObject:(UITableView *)self];
        %orig(nil);
        return;
    }
    %orig(controller);
}

%end
%end

%group DKFeedSmoothStopDecelHook
%hook UIScrollView
- (BOOL)stopDeceleratingIfNecessaryWithTargetContentOffset:(CGPoint *)targetContentOffset {
    if (NSThread.isMainThread && DKFeedSmoothShouldBypassPageSnap(self)) {
        return NO;
    }
    return %orig(targetContentOffset);
}
%end
%end

%group DKFeedSmoothScrollToTargetHook
%hook UIScrollView
- (void)scrollToTargetContentOffset:(CGPoint)offset behavior:(long long)behavior duration:(double)duration interval:(double)interval complete:(id)complete {
    if (NSThread.isMainThread && DKFeedSmoothShouldBypassPageSnap(self)
        && DKFeedSmoothIsUserCoastProtected((UITableView *)self)) {
        return;
    }
    %orig(offset, behavior, duration, interval, complete);
}
%end
%end

%group DKFeedSmoothAwePageOffsetHook
%hook UIScrollView
- (void)awe_page_setContentOffset_v2:(CGPoint)offset {
    if (NSThread.isMainThread && DKFeedSmoothShouldBypassPageSnap(self)
        && DKFeedSmoothIsUserCoastProtected((UITableView *)self)) {
        return;
    }
    %orig(offset);
}
%end
%end

%group DKFeedSmoothTablePhysicsHooks
%hook AWEFeedDataSafeTableView

- (void)didMoveToWindow {
    %orig;
    if (NSThread.isMainThread && [self window] && DKFeedSmoothIsManagedFeedTable(self)) {
        DKSyncTableDecelerationMode(self, DKFeedSmoothShouldBypassPageSnapAllowUnlaidOut(self, NO));
    }
}

- (void)setDelegate:(id<UITableViewDelegate>)delegate {
    %orig(delegate);
    if (NSThread.isMainThread && DKFeedSmoothIsEligibleController(delegate)) {
        DKSyncTableDecelerationMode(self, DKFeedSmoothShouldBypassPageSnapAllowUnlaidOut(self, NO));
    }
}

- (void)setPagingEnabled:(BOOL)pagingEnabled {
    DKFeedSmoothScrollState *state = NSThread.isMainThread ? DKFeedSmoothStateForTable(self, NO) : nil;
    if (state && !state.syncingProperties) {
        state.originalPagingEnabled = pagingEnabled;
    }
    if (state.appliedNormalDeceleration && !state.syncingProperties && pagingEnabled
        && DKFeedSmoothShouldBypassPageSnapAllowUnlaidOut(self, NO)) {
        %orig(NO);
        return;
    }
    %orig(pagingEnabled);
}

- (void)setDecelerationRate:(UIScrollViewDecelerationRate)decelerationRate {
    DKFeedSmoothScrollState *state = NSThread.isMainThread ? DKFeedSmoothStateForTable(self, NO) : nil;
    if (state && !state.syncingProperties && fabs(decelerationRate - kDKFeedSteplessDecelerationRate) > 1e-5) {
        state.originalDecelerationRate = decelerationRate;
    }
    if (state.appliedNormalDeceleration && !state.syncingProperties
        && fabs(decelerationRate - kDKFeedSteplessDecelerationRate) > 1e-5
        && DKFeedSmoothShouldBypassPageSnapAllowUnlaidOut(self, NO)) {
        %orig(kDKFeedSteplessDecelerationRate);
        return;
    }
    %orig(decelerationRate);
}

- (void)setContentOffset:(CGPoint)contentOffset animated:(BOOL)animated {
    if (animated && DKFeedSmoothShouldBypassPageSnap(self) && DKFeedSmoothIsUserCoastProtected(self)) {
        return;
    }
    %orig(contentOffset, animated);
}

- (void)scrollToRowAtIndexPath:(NSIndexPath *)indexPath atScrollPosition:(UITableViewScrollPosition)scrollPosition animated:(BOOL)animated {
    if (DKFeedSmoothShouldBypassPageSnap(self) && DKFeedSmoothIsUserCoastProtected(self)) {
        return;
    }
    %orig(indexPath, scrollPosition, animated);
}

%end
%end

%group DKFeedSmoothPrivateScrollEnd
%hook AWEFeedDataSafeTableView

- (void)_scrollViewWillEndDraggingWithVelocity:(CGPoint)velocity targetContentOffset:(CGPoint *)targetContentOffset {
    BOOL smoothActive = DKFeedSmoothShouldBypassPageSnap(self) && (targetContentOffset != NULL);
    if (smoothActive) {
        DKSyncTableDecelerationMode(self, YES);
    }
    CGFloat entryTargetY = targetContentOffset ? targetContentOffset->y : 0.0;
    %orig(velocity, targetContentOffset);
    if (!smoothActive) return;

    id delegate = ((UITableView *)self).delegate;
    UIViewController *vc = [delegate isKindOfClass:UIViewController.class] ? (UIViewController *)delegate : nil;
    DKFeedApplySteplessTargetOnWillEndDragging(self, vc, velocity, targetContentOffset, entryTargetY);
}

%end
%end

%group DKGlassFeedCellHeight
%hook AWEFeedTableViewController

- (double)cellHeight {
    if (!NSThread.isMainThread || DKVideoFullscreenOn()) return %orig;
    UITableView *table = self.tableView;
    if (!DKGlassFeedPrepareHeight(self, table, &gDKGlassFeedCellStats)) return %orig;
    double nativeHeight = %orig;
    return DKGlassFeedHeight(table, nativeHeight, &gDKGlassFeedCellStats);
}

%end
%end

%group DKGlassFeedTableRowHeight
%hook AWEFeedTableViewController

- (double)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!DKGlassFeedPrepareHeight(self, table, &gDKGlassFeedRowStats)) return %orig;
    double nativeHeight = %orig;
    return DKGlassFeedHeight(table, nativeHeight, &gDKGlassFeedRowStats);
}

%end
%end

%group DKGlassFeedSnapRowHeight
%hook AWEFeedTableViewController

- (double)smartSlidePageSnapCellHeightForIndex:(long long)index {
    if (!NSThread.isMainThread || DKVideoFullscreenOn()) return %orig;
    UITableView *table = self.tableView;
    if (!DKGlassFeedPrepareHeight(self, table, &gDKGlassFeedSnapStats)) return %orig;
    double nativeHeight = %orig;
    return DKGlassFeedHeight(table, nativeHeight, &gDKGlassFeedSnapStats);
}

%end
%end

%group DKGlassFeedSnapPageOrigin
%hook AWEFeedTableViewController

- (BOOL)smartSlidePageSnapGetPageOriginY:(double *)outOriginY forIndex:(long long)index {
    BOOL ok = %orig(outOriginY, index);
    if (!NSThread.isMainThread) return ok;
    UITableView *table = self.tableView;
    if (!table || !DKVideoFeedTableImmersionActive(table)
        || (!DKGlassFeedHeightActive(table) && !DKVideoFullscreenOn())) return ok;
    gDKGlassFeedOriginStats.runs++;
    CGFloat trueMinY = 0.0;
    if (index >= 0 && DKFeedGetRowMinY(table, (NSInteger)index, &trueMinY)) {
        if (outOriginY) {
            if (!ok || fabs(*outOriginY - (double)trueMinY) > 0.5) {
                gDKGlassFeedOriginStats.changes++;
            }
            *outOriginY = (double)trueMinY;
        }
        return YES;
    }
    return ok;
}

%end
%end

%group DKFeedSmoothSmartSlideSkip
%hook AWEFeedTableViewController

- (BOOL)smartSlidePageSnapShouldSkipWithScrollView:(UIScrollView *)scrollView velocity:(CGPoint)velocity {
    if (DKFeedSmoothScrollActiveForController(self, scrollView)) {
        return YES;
    }
    return %orig(scrollView, velocity);
}

%end
%end

%group DKFeedSmoothSmartSlideStrategyGuard
%hook AWEFeedTableViewController

- (void)p_registerSmartSlideDecisionStrategyForPageSnapController:(id)snapController {
    %orig(snapController);
    if (!NSThread.isMainThread || !self.isViewLoaded) return;
    UITableView *table = self.tableView;
    if (DKVideoUsesNativeSearchGeometry(table, self)
        || !DKFeedSmoothShouldBypassPageSnapAllowUnlaidOut(table, NO)) return;
    DKSyncTableDecelerationMode(table, YES);
}

%end
%end

%group DKFeedSmoothDecelerationGuard
%hook AWEFeedTableViewController

- (void)bizDowngradeDecelerationRate {
    if (DKFeedSmoothScrollActiveForController(self, self.tableView)) {
        DKSyncTableDecelerationMode(self.tableView, YES);
        return;
    }
    %orig;
}

%end
%end

%group DKFeedSmoothContinuousScrollHooks
%hook AWEFeedTableViewController

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    UITableView *table = self.tableView;
    if (scrollView && scrollView == table) {
        BOOL smoothOn = DKFeedSmoothScrollActiveForController(self, scrollView);
        DKSyncTableDecelerationMode(table, smoothOn);
        if (smoothOn) {
            DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, YES);
            state.isMultiRowCoast = NO;
            state.suppressHostSnapUntil = 0.0;
        }
    }
    %orig;
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    %orig;
    UITableView *table = self.tableView;
    if (!table || scrollView != table || !DKFeedSmoothScrollActiveForController(self, scrollView)) return;
    NSInteger rowCount = DKFeedRowCount(table);
    if (rowCount <= 0) return;
    NSInteger nearest = DKFeedNearestRowForOffsetY(table, scrollView.contentOffset.y);
    if (nearest >= rowCount - 6 && [self respondsToSelector:@selector(prefetchFeedListIfNeeded:)]) {
        DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, YES);
        if (state.lastPrefetchedRow != nearest) {
            state.lastPrefetchedRow = nearest;
            [self prefetchFeedListIfNeeded:(long long)nearest];
        }
    }
}

- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(CGPoint *)targetContentOffset {
    BOOL smoothActive = DKFeedSmoothScrollActiveForController(self, scrollView) && (targetContentOffset != NULL);
    UITableView *table = self.tableView;
    if (smoothActive && table) {
        DKSyncTableDecelerationMode(table, YES);
    }
    CGFloat entryTargetY = (targetContentOffset != NULL) ? targetContentOffset->y : scrollView.contentOffset.y;
    %orig(scrollView, velocity, targetContentOffset);
    if (!smoothActive || !table) return;

    DKFeedApplySteplessTargetOnWillEndDragging(table, self, velocity, targetContentOffset, entryTargetY);
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    UITableView *table = self.tableView;
    if (!decelerate && scrollView == table) {
        DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, NO);
        if (state) {
            state.isMultiRowCoast = NO;
            state.suppressHostSnapUntil = 0.0;
        }
    }
    %orig;
    if (!decelerate && DKFeedSmoothScrollActiveForController(self, scrollView)
        && [self respondsToSelector:@selector(playVideoOnScrollDidEnd)]) {
        [self playVideoOnScrollDidEnd];
    }
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    UITableView *table = self.tableView;
    if (scrollView == table) {
        DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, NO);
        if (state) {
            state.isMultiRowCoast = NO;
            state.suppressHostSnapUntil = 0.0;
        }
    }
    %orig;
    if (DKFeedSmoothScrollActiveForController(self, scrollView)
        && [self respondsToSelector:@selector(playVideoOnScrollDidEnd)]) {
        [self playVideoOnScrollDidEnd];
    }
}

- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView {
    UITableView *table = self.tableView;
    if (scrollView == table) {
        DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, NO);
        if (state) state.isMultiRowCoast = NO;
    }
    %orig;
}

%end
%end

%ctor {
    DKSettingsRegister(DKKeyFeedSmoothContinuousScroll, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyFeedSmoothContinuousScroll,
            @"上下滑动顺畅（信息流连滑）",
            @"彻底解除抖音单视频锁页限制并启用无极自由惯性滑动：手指随处可停，轻拨丝滑推进，一滑到底可按原生惯性连续刷过多个视频并自动预加载与播放。");
        return DKSettingsOnChange(item, ^{ DKVideoFeedSmoothScrollRefreshTables(); });
    });

    gDKFeedControllerClass = NSClassFromString(@"AWEFeedTableViewController");
    gDKDetailControllerClass = NSClassFromString(@"AWEAwemeDetailTableViewController");
    gDKFeedSafeTableBaseClass = NSClassFromString(@"AWEFeedDataSafeTableView")
        ?: NSClassFromString(@"AWEFeedTableView");

    if ([UIScrollView instancesRespondToSelector:@selector(perf_pageSnapController)]
        && [UIScrollView instancesRespondToSelector:@selector(setPerf_pageSnapController:)]) {
        %init(DKFeedSmoothPageSnapBypassHooks);
    }
    if ([UIScrollView instancesRespondToSelector:@selector(stopDeceleratingIfNecessaryWithTargetContentOffset:)]) {
        %init(DKFeedSmoothStopDecelHook);
    }
    if ([UIScrollView instancesRespondToSelector:@selector(scrollToTargetContentOffset:behavior:duration:interval:complete:)]) {
        %init(DKFeedSmoothScrollToTargetHook);
    }
    if ([UIScrollView instancesRespondToSelector:@selector(awe_page_setContentOffset_v2:)]) {
        %init(DKFeedSmoothAwePageOffsetHook);
    }

    if (gDKFeedSafeTableBaseClass && [gDKFeedSafeTableBaseClass isSubclassOfClass:UITableView.class]) {
        %init(DKFeedSmoothTablePhysicsHooks, AWEFeedDataSafeTableView = gDKFeedSafeTableBaseClass);
        Method scrollEnd = class_getInstanceMethod(gDKFeedSafeTableBaseClass,
            @selector(_scrollViewWillEndDraggingWithVelocity:targetContentOffset:));
        if (scrollEnd) {
            NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(scrollEnd)];
            const char *arg2 = sig.numberOfArguments > 2 ? [sig getArgumentTypeAtIndex:2] : NULL;
            const char *arg3 = sig.numberOfArguments > 3 ? [sig getArgumentTypeAtIndex:3] : NULL;
            if (sig.numberOfArguments == 4 && strcmp(sig.methodReturnType, @encode(void)) == 0
                && arg2 && strncmp(arg2, "{CGPoint", 8) == 0 && arg3 && arg3[0] == '^') {
                %init(DKFeedSmoothPrivateScrollEnd, AWEFeedDataSafeTableView = gDKFeedSafeTableBaseClass);
            }
        }
    }

    Class controllerClass = gDKFeedControllerClass;
    if (![controllerClass isSubclassOfClass:UIViewController.class]
        || !class_getInstanceMethod(controllerClass, @selector(tableView))) return;

    if (class_getInstanceMethod(controllerClass, @selector(cellHeight))) {
        %init(DKGlassFeedCellHeight);
        gDKGlassFeedCellStats.installed = YES;
    }
    if (class_getInstanceMethod(controllerClass, @selector(tableView:heightForRowAtIndexPath:))) {
        %init(DKGlassFeedTableRowHeight);
        gDKGlassFeedRowStats.installed = YES;
    }
    if (class_getInstanceMethod(controllerClass, @selector(smartSlidePageSnapCellHeightForIndex:))) {
        %init(DKGlassFeedSnapRowHeight);
        gDKGlassFeedSnapStats.installed = YES;
    }
    if (class_getInstanceMethod(controllerClass, @selector(smartSlidePageSnapGetPageOriginY:forIndex:))) {
        %init(DKGlassFeedSnapPageOrigin);
        gDKGlassFeedOriginStats.installed = YES;
    }
    if (class_getInstanceMethod(controllerClass, @selector(smartSlidePageSnapShouldSkipWithScrollView:velocity:))) {
        %init(DKFeedSmoothSmartSlideSkip);
    }
    if (class_getInstanceMethod(controllerClass, @selector(p_registerSmartSlideDecisionStrategyForPageSnapController:))) {
        %init(DKFeedSmoothSmartSlideStrategyGuard);
    }
    if (class_getInstanceMethod(controllerClass, @selector(bizDowngradeDecelerationRate))) {
        %init(DKFeedSmoothDecelerationGuard);
    }
    if (class_getInstanceMethod(controllerClass, @selector(scrollViewWillBeginDragging:))
        && class_getInstanceMethod(controllerClass, @selector(scrollViewWillEndDragging:withVelocity:targetContentOffset:))
        && class_getInstanceMethod(controllerClass, @selector(scrollViewDidEndDragging:willDecelerate:))
        && class_getInstanceMethod(controllerClass, @selector(scrollViewDidEndDecelerating:))
        && class_getInstanceMethod(controllerClass, @selector(scrollViewDidEndScrollingAnimation:))) {
        %init(DKFeedSmoothContinuousScrollHooks);
    }
}
