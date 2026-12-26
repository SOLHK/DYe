// 悬浮玻璃底栏 / Instagram 底栏开启时，让推荐流的整页行高与分页原点同已延伸的表高严格一致；
// 连滑仅改变分页策略和松手落点，拖动与减速中的位移写入由宿主管理。

#import "DouyinHeaders.h"
#import "DKVideoFeedTable.h"
#import "DKVideoFullscreen.h"
#import "DKVideoSwitchSpeed.h"
#import "DKFeedImmersionGeometry.h"
#import "DKHDRControls.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <math.h>
#import <string.h>
#import <objc/message.h>
#import <objc/runtime.h>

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
static __weak UITableView *gDKActivePrivateScrollEndTable = nil;
static char kDKFeedSmoothStateKey;
static char kDKFeedFirstPageDragKey;
static NSUInteger gFirstPageReleases, gFirstPageRecovered;

@interface UIScrollView (DKPageSnapPrivate)
- (id)perf_pageSnapController;
- (void)setPerf_pageSnapController:(id)controller;
@end

@interface UITableView (DKScrollEndPrivate)
- (void)_scrollViewWillEndDraggingWithVelocity:(CGPoint)velocity targetContentOffset:(CGPoint *)targetContentOffset;
@end

@interface AWEFeedTableViewController (DKFeedSmoothPrefetch)
- (void)prefetchFeedListIfNeeded:(long long)index;
- (void)p_registerSmartSlideDecisionStrategyForPageSnapController:(id)snapController;
@end

@interface DKFeedSmoothScrollState : NSObject
@property (nonatomic, strong) id savedPageSnapController;
@property (nonatomic, assign) BOOL snapWasEnabled;
@property (nonatomic, assign) CGFloat coastingTargetY;
@property (nonatomic, assign) BOOL resolvingTarget;
@property (nonatomic, assign) NSInteger prefetchedRowCount;
@property (nonatomic, assign) BOOL isMultiRowCoast;
@property (nonatomic, assign) BOOL appliedNormalDeceleration;
@property (nonatomic, assign) BOOL appliedCustomSwitchBypass;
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
        objc_setAssociatedObject(table, &kDKFeedSmoothStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}

static BOOL DKFeedSmoothContinuousScrollEnabled(void) {
    return DKPrefBool(DKKeyFeedSmoothContinuousScroll) && !DKCustomVideoSwitchSpeedEnabled();
}

static BOOL DKFeedCustomSwitchShouldBypassSnap(UIScrollView *scroll) {
    if (!NSThread.isMainThread || !DKCustomVideoSwitchSpeedEnabled()) return NO;
    if (!scroll || ![scroll isKindOfClass:gDKFeedSafeTableBaseClass]) return NO;
    if (!CGAffineTransformIsIdentity(scroll.transform)) return NO;
    CGFloat h = CGRectGetHeight(scroll.bounds);
    CGFloat w = CGRectGetWidth(scroll.bounds);
    if ((h > 0.0 && h < 200.0) || (w > 0.0 && w < 120.0)) {
        BOOL waitingForMount = NO;
        if (!DKVideoFeedTableIsSelectedRoot((UITableView *)scroll, &waitingForMount)) return NO;
    }
    return DKVideoSwitchPagingController((UITableView *)scroll, scroll.delegate) != nil;
}

static BOOL DKFeedSmoothIsEligibleController(id delegate) {
    if (!delegate) return NO;
    if (gDKFeedControllerClass && [delegate isKindOfClass:gDKFeedControllerClass]) return YES;
    if (gDKDetailControllerClass && [delegate isKindOfClass:gDKDetailControllerClass]) return YES;
    return NO;
}

static BOOL DKFeedSmoothShouldBypassPageSnap(UIScrollView *scroll) {
    if (!NSThread.isMainThread || !DKFeedSmoothContinuousScrollEnabled()) return NO;
    if (!scroll || ![scroll isKindOfClass:gDKFeedSafeTableBaseClass]) return NO;
    id delegate = scroll.delegate;
    UIViewController *vc = [delegate isKindOfClass:UIViewController.class] ? (UIViewController *)delegate : nil;
    if (DKVideoUsesNativeSearchGeometry(scroll, vc)) return NO;
    if (!DKFeedSmoothIsEligibleController(delegate)
        && DKVideoSwitchPagingController((UITableView *)scroll, delegate) == nil) return NO;
    CGFloat h = CGRectGetHeight(scroll.bounds);
    CGFloat w = CGRectGetWidth(scroll.bounds);
    if ((h > 0.0 && h < 200.0) || (w > 0.0 && w < 120.0)) {
        BOOL waitingForMount = NO;
        if (!DKVideoFeedTableIsSelectedRoot((UITableView *)scroll, &waitingForMount)) return NO;
    }
    if (!CGAffineTransformIsIdentity(scroll.transform)) return NO;
    return YES;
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

static void DKFeedDetachSnap(DKFeedSmoothScrollState *state, id snap) {
    if (snap != state.savedPageSnapController) {
        state.savedPageSnapController = snap;
        SEL getter = [snap respondsToSelector:@selector(isEnabled)] ? @selector(isEnabled) : @selector(enabled);
        state.snapWasEnabled = [snap respondsToSelector:@selector(setEnabled:)]
            && (![snap respondsToSelector:getter] || ((BOOL (*)(id, SEL))objc_msgSend)(snap, getter));
    }
    if (state.snapWasEnabled) ((void (*)(id, SEL, BOOL))objc_msgSend)(snap, @selector(setEnabled:), NO);
}

static void DKSyncTableDecelerationMode(UITableView *table, BOOL smoothOn) {
    if (!NSThread.isMainThread || !table) return;
    if (!gDKSmoothManagedTables) gDKSmoothManagedTables = [NSHashTable weakObjectsHashTable];
    if (![gDKSmoothManagedTables containsObject:table]) [gDKSmoothManagedTables addObject:table];
    BOOL customSwitchOn = (!smoothOn && DKFeedCustomSwitchShouldBypassSnap(table));
    BOOL needDetachSnap = (smoothOn || customSwitchOn);
    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, needDetachSnap);
    if (!state) return;
    if (state.syncingProperties) return;
    state.syncingProperties = YES;

    if (smoothOn) {
        if (!state.appliedNormalDeceleration && !state.appliedCustomSwitchBypass) {
            state.originalPagingEnabled = table.pagingEnabled;
            state.originalDecelerationRate = table.decelerationRate;
        }
        if ([table respondsToSelector:@selector(perf_pageSnapController)]
            && [table respondsToSelector:@selector(setPerf_pageSnapController:)]) {
            id currentSnap = [table perf_pageSnapController];
            if (currentSnap) {
                DKFeedDetachSnap(state, currentSnap);
                [table setPerf_pageSnapController:nil];
            }
        }
        if (table.pagingEnabled) table.pagingEnabled = NO;
        if (fabs(table.decelerationRate - kDKFeedSteplessDecelerationRate) > 1e-5) {
            table.decelerationRate = kDKFeedSteplessDecelerationRate;
        }
        state.appliedNormalDeceleration = YES;
        state.appliedCustomSwitchBypass = NO;
    } else if (customSwitchOn) {
        if (!state.appliedNormalDeceleration && !state.appliedCustomSwitchBypass) {
            state.originalPagingEnabled = table.pagingEnabled;
            state.originalDecelerationRate = table.decelerationRate;
        }
        if ([table respondsToSelector:@selector(perf_pageSnapController)]
            && [table respondsToSelector:@selector(setPerf_pageSnapController:)]) {
            id currentSnap = [table perf_pageSnapController];
            if (currentSnap) {
                DKFeedDetachSnap(state, currentSnap);
                [table setPerf_pageSnapController:nil];
            }
        }
        if (table.pagingEnabled) table.pagingEnabled = NO;
        state.appliedNormalDeceleration = NO;
        state.appliedCustomSwitchBypass = YES;
    } else if (state.appliedNormalDeceleration || state.appliedCustomSwitchBypass) {
        state.appliedNormalDeceleration = NO;
        state.appliedCustomSwitchBypass = NO;
        if (state.savedPageSnapController) {
            [table setPerf_pageSnapController:state.savedPageSnapController];
            if (state.snapWasEnabled) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(state.savedPageSnapController, @selector(setEnabled:), YES);
            }
        }
        table.pagingEnabled = state.originalPagingEnabled;
        table.decelerationRate = state.originalDecelerationRate;
        objc_setAssociatedObject(table, &kDKFeedSmoothStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    state.syncingProperties = NO;
}

void DKVideoFeedSmoothScrollRefreshTables(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKVideoFeedSmoothScrollRefreshTables(); });
        return;
    }
    for (UITableView *table in gDKSmoothManagedTables.allObjects) {
        DKSyncTableDecelerationMode(table, DKFeedSmoothShouldBypassPageSnap(table));
    }
}

static BOOL DKFeedSmoothIsUserCoastProtected(UITableView *table) {
    if (!table) return NO;
    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, NO);
    return (state.appliedCustomSwitchBypass && (state.resolvingTarget || table.dragging))
        || (state.appliedNormalDeceleration && (state.resolvingTarget || table.dragging || table.decelerating));
}

BOOL DKVideoFeedSmoothScrollIsCoastingFlyBy(UITableView *table) {
    if (!table || !table.decelerating || table.dragging) return NO;
    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, NO);
    if (!state || !state.isMultiRowCoast) return NO;
    CGFloat pageH = MAX(320.0, CGRectGetHeight(table.bounds));
    return fabs(state.coastingTargetY - table.contentOffset.y) > pageH * 1.15;
}

static NSInteger DKFeedRowCount(UITableView *table) {
    if (!table || [table numberOfSections] <= 0) return 0;
    return [table numberOfRowsInSection:0];
}

static NSInteger DKFeedNearestRowForOffsetY(UITableView *table, CGFloat offsetY, NSInteger count) {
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

typedef struct {
    CFTimeInterval releasedAt;
    CGPoint travel;
    CGFloat fingerY;
    CGFloat offset;
    BOOL active;
} DKFeedRelease;

// Native callbacks may reset translation/velocity before returning.
static DKFeedRelease DKFeedReadRelease(UITableView *table) {
    UIPanGestureRecognizer *pan = table.panGestureRecognizer;
    return { CACurrentMediaTime(), [pan translationInView:table.window], [pan velocityInView:table.window].y, table.contentOffset.y,
             (BOOL)(pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateChanged) };
}

static void DKFeedRecoverNativeFlick(UITableView *table, UIViewController *owner, DKFeedRelease release,
                                     CGPoint velocity, CGPoint *target) {
    if (!target || !release.active || !NSThread.isMainThread || !table.window || !table.scrollEnabled
        || !CGAffineTransformIsIdentity(table.transform) || !DKFeedSmoothIsEligibleController(owner)) return;
    CGPoint travel = release.travel;
    CGFloat page = CGRectGetHeight(table.bounds);
    CGFloat inset = table.adjustedContentInset.top;
    BOOL first = objc_getAssociatedObject(table, &kDKFeedFirstPageDragKey) != nil
        && DKFeedFirstPageStalled(page, release.offset + inset, target->y + inset, travel.x, travel.y,
                                  release.fingerY, velocity.y);
    if (!first && !DKFeedStalledUpwardFlick(page, release.offset, target->y, travel.x, travel.y,
                                           release.fingerY, velocity.y)) return;
    BOOL waiting = NO;
    if (owner.transitionCoordinator || owner.presentedViewController || DKCommentFullPanelOnScreen()
        || (!DKVideoFeedTableIsSelectedRoot(table, &waiting) && !DKVideoUsesNativeSearchGeometry(table, owner))) return;
    // Respect custom cards, partial pages, end of list, and native inset changes.
    NSInteger row = DKFeedNearestRowForOffsetY(table, target->y + inset, DKFeedRowCount(table));
    CGFloat start, next;
    if (!DKFeedGetRowMinY(table, row, &start) || !DKFeedGetRowMinY(table, row + 1, &next)
        || fabs(target->y + inset - start) > 1.0 || fabs(next - start - page) > 1.0
        || next - inset > table.contentSize.height - page + table.adjustedContentInset.bottom + 0.5) return;
    if (first && row == 0) gFirstPageRecovered++;
    target->y = next - inset;
}

static void DKFeedApplySteplessTargetOnWillEndDragging(UITableView *table,
                                                       UIViewController *controller,
                                                       CGPoint velocity, CGFloat proposalY,
                                                       CGPoint *targetContentOffset) {
    UIEdgeInsets inset = table.adjustedContentInset;
    CGFloat pageH = CGRectGetHeight(table.bounds);
    CGFloat maxY = table.contentSize.height - pageH + inset.bottom;
    CGFloat offset = table.contentOffset.y;
    CGFloat fingerY = [table.panGestureRecognizer velocityInView:table].y;
    CGFloat speed = DKFeedReleaseVelocity(velocity.y, fingerY, pageH);
    CGFloat target = DKFeedReleaseTargetY(offset, speed, proposalY, pageH, -inset.top, maxY);
    if (targetContentOffset->y != target) targetContentOffset->y = target;

    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, YES);
    state.coastingTargetY = target;
    state.isMultiRowCoast = fabs(target - offset) > pageH * 1.15;

    // Let the host load visible rows. Only anticipate forward landings near
    // the end, outside the drag-end callback and once per batch per gesture.
    if (target <= offset || maxY - target > 6.0 * pageH
        || ![controller respondsToSelector:@selector(prefetchFeedListIfNeeded:)]) return;
    NSInteger count = DKFeedRowCount(table);
    if (count <= 0 || state.prefetchedRowCount == count) return;
    NSInteger row = DKFeedNearestRowForOffsetY(table, target, count);
    if (row < count - 6) return;
    state.prefetchedRowCount = count;
    __weak AWEFeedTableViewController *owner = (AWEFeedTableViewController *)controller;
    dispatch_async(dispatch_get_main_queue(), ^{
        AWEFeedTableViewController *vc = owner;
        if (!vc || !table.window || table.delegate != vc || !state.appliedNormalDeceleration
            || state.prefetchedRowCount != count || state.coastingTargetY != target
            || DKFeedRowCount(table) != count) return;
        [vc prefetchFeedListIfNeeded:(long long)row];
    });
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
         "原点=%@ 跑=%lu 修正=%lu  顺滑无极连滑=%@ 首屏松手=%lu 修正=%lu",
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
        DKFeedSmoothContinuousScrollEnabled() ? @"开" : @"关",
        (unsigned long)gFirstPageReleases, (unsigned long)gFirstPageRecovered];
}

// Limit snap interception to the feed table. The original scroll accessor
// stays intact for every scroll view, including native paging and search.
%group DKFeedSmoothPageSnapBypassHooks
%hook AWEFeedDataSafeTableView

- (void)setPerf_pageSnapController:(id)controller {
    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(self, NO);
    if ((!state.appliedNormalDeceleration && !state.appliedCustomSwitchBypass) || state.syncingProperties) {
        %orig(controller);
        return;
    }
    state.syncingProperties = YES;
    DKFeedDetachSnap(state, controller);
    %orig(nil);
    state.syncingProperties = NO;
}

%end
%end

// awe_page_setContentOffset_v2: is part of the host's offset setter chain.
// Filtering it while dragging also drops real scroll updates. Only suppress
// competing programmatic page jumps, never the per-frame offset setter.
%group DKFeedSmoothTablePhysicsHooks
%hook AWEFeedDataSafeTableView

- (void)didMoveToWindow {
    %orig;
    if (!NSThread.isMainThread) return;
    if ([self window]) {
        DKSyncTableDecelerationMode(self, DKFeedSmoothShouldBypassPageSnap(self));
    } else {
        DKVideoSwitchSpeedHandleTableDetached(self);
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat deltaY = 0.0;
    if (DKVideoSwitchSpeedHandleTableTouchDown(self, event, &deltaY)) {
        point.y += deltaY;
    }
    return %orig(point, event);
}

- (void)setDelegate:(id<UITableViewDelegate>)delegate {
    %orig(delegate);
    if (NSThread.isMainThread && DKFeedSmoothIsEligibleController(delegate)) {
        DKSyncTableDecelerationMode(self, DKFeedSmoothShouldBypassPageSnap(self));
    }
}

- (void)setPagingEnabled:(BOOL)pagingEnabled {
    DKFeedSmoothScrollState *state = NSThread.isMainThread ? DKFeedSmoothStateForTable(self, NO) : nil;
    if (state && !state.syncingProperties) {
        state.originalPagingEnabled = pagingEnabled;
    }
    if ((state.appliedNormalDeceleration || state.appliedCustomSwitchBypass) && !state.syncingProperties && pagingEnabled) {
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
        && fabs(decelerationRate - kDKFeedSteplessDecelerationRate) > 1e-5) {
        %orig(kDKFeedSteplessDecelerationRate);
        return;
    }
    %orig(decelerationRate);
}

- (void)setContentOffset:(CGPoint)contentOffset {
    DKFeedSmoothScrollState *state = NSThread.isMainThread ? DKFeedSmoothStateForTable(self, NO) : nil;
    // The host may use either setter to snap while resolving the release target.
    if (state.resolvingTarget && (state.appliedCustomSwitchBypass
        || (state.appliedNormalDeceleration && !((UITableView *)self).dragging))
        && fabs(contentOffset.y - ((UITableView *)self).contentOffset.y) > 0.5) {
        return;
    }
    if (DKVideoSwitchSpeedInterceptOffset(self, contentOffset, NO)) return;
    %orig(contentOffset);
}

- (void)setContentOffset:(CGPoint)contentOffset animated:(BOOL)animated {
    // During the end callbacks the host may align immediately (animated:NO).
    // Outside those callbacks never filter non-animated tracking updates.
    if (animated && DKFeedSmoothIsUserCoastProtected(self)) return;
    if (!animated && DKFeedSmoothStateForTable(self, NO).resolvingTarget
        && fabs(contentOffset.y - ((UITableView *)self).contentOffset.y) > 0.5) {
        return;
    }
    if (DKVideoSwitchSpeedInterceptOffset(self, contentOffset, animated)) return;
    %orig(contentOffset, animated);
}

- (void)scrollToRowAtIndexPath:(NSIndexPath *)indexPath atScrollPosition:(UITableViewScrollPosition)scrollPosition animated:(BOOL)animated {
    if (DKFeedSmoothIsUserCoastProtected(self)) {
        return;
    }
    if (animated && DKVideoSwitchSpeedInterceptRow(self, indexPath)) return;
    %orig(indexPath, scrollPosition, animated);
}

%end
%end

%group DKFeedTableTouchInterruptHooks
%hook AWEFeedTableView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat deltaY = 0.0;
    if (DKVideoSwitchSpeedHandleTableTouchDown(self, event, &deltaY)) {
        point.y += deltaY;
    }
    return %orig(point, event);
}

%end
%end

static BOOL DKFeedPrewarmAndResolveCustomRelease(UITableView *table,
                                                 id delegate,
                                                 DKFeedRelease release,
                                                 CGPoint velocity,
                                                 CGPoint *targetContentOffset,
                                                 CGFloat *outVelPtsPerSec) {
    if (!table || !targetContentOffset) return NO;
    DKFeedRecoverNativeFlick(table, delegate, release, velocity, targetContentOffset);
    CGFloat velPtsPerSec = (release.active && fabs(release.fingerY) > 1.0)
        ? (-release.fingerY)
        : (velocity.y * 1000.0);
    if (outVelPtsPerSec) *outVelPtsPerSec = velPtsPerSec;
    CGFloat destY = 0.0;
    if (DKVideoSwitchSpeedPreviewReleaseTargetY(table, delegate, velPtsPerSec, targetContentOffset->y, &destY)) {
        targetContentOffset->y = destY;
        return YES;
    }
    return NO;
}

%group DKFeedSmoothPrivateScrollEnd
%hook AWEFeedDataSafeTableView

- (void)_scrollViewWillEndDraggingWithVelocity:(CGPoint)velocity targetContentOffset:(CGPoint *)targetContentOffset {
    UITableView *table = (UITableView *)self;
    if (DKFeedSmoothShouldBypassPageSnap(table) || DKFeedCustomSwitchShouldBypassSnap(table)) {
        DKSyncTableDecelerationMode(table, DKFeedSmoothShouldBypassPageSnap(table));
    }
    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, NO);
    UITableView *prevActive = gDKActivePrivateScrollEndTable;
    gDKActivePrivateScrollEndTable = table;
    if (!targetContentOffset || !state.appliedNormalDeceleration || state.resolvingTarget
        || !DKFeedSmoothShouldBypassPageSnap(table)) {
        DKFeedRelease release = DKFeedReadRelease(table);
        id del = (id)table.delegate;
        BOOL canCustom = !state.appliedNormalDeceleration && !state.resolvingTarget && targetContentOffset != NULL;
        CGFloat velPtsPerSec = velocity.y * 1000.0;
        BOOL prewarmed = NO;
        if (canCustom && DKCustomVideoSwitchSpeedEnabled()) {
            prewarmed = DKFeedPrewarmAndResolveCustomRelease(table, del, release, velocity, targetContentOffset, &velPtsPerSec);
        }
        BOOL resolveCustom = targetContentOffset && state.appliedCustomSwitchBypass && !state.resolvingTarget;
        if (resolveCustom) state.resolvingTarget = YES;
        %orig;
        if (resolveCustom) state.resolvingTarget = NO;
        gDKActivePrivateScrollEndTable = prevActive;
        if (canCustom) {
            if (objc_getAssociatedObject(table, &kDKFeedFirstPageDragKey)) gFirstPageReleases++;
            if (!prewarmed) {
                DKFeedRecoverNativeFlick(table, del, release, velocity, targetContentOffset);
                velPtsPerSec = (release.active && fabs(release.fingerY) > 1.0)
                    ? (-release.fingerY)
                    : (velocity.y * 1000.0);
            }
            DKVideoSwitchSpeedInterceptRelease(table, del, release.releasedAt, velPtsPerSec, targetContentOffset);
        }
        return;
    }
    CGFloat proposalY = targetContentOffset->y;
    state.resolvingTarget = YES;
    %orig;
    state.resolvingTarget = NO;
    gDKActivePrivateScrollEndTable = prevActive;
    // The delegate callback can run inside %orig. Resolve once, after the
    // table has finished applying its own page limit.
    id delegate = table.delegate;
    UIViewController *vc = [delegate isKindOfClass:UIViewController.class] ? (UIViewController *)delegate : nil;
    DKFeedApplySteplessTargetOnWillEndDragging(table, vc, velocity, proposalY, targetContentOffset);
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
    // Never turn a declined snap into a forced page change. Only a glass
    // layout with a resized native row needs an origin correction.
    if (!ok || !outOriginY || !NSThread.isMainThread || DKVideoFullscreenOn()) return ok;
    UITableView *table = self.tableView;
    if (!DKGlassFeedHeightActive(table) || !DKVideoFeedTableOriginalHeight(table)) return ok;
    gDKGlassFeedOriginStats.runs++;
    CGFloat trueMinY = 0.0;
    if (index >= 0 && DKFeedGetRowMinY(table, (NSInteger)index, &trueMinY)) {
        if (fabs(*outOriginY - (double)trueMinY) > 0.5) {
            gDKGlassFeedOriginStats.changes++;
            *outOriginY = (double)trueMinY;
        }
    }
    return ok;
}

%end
%end

%group DKFeedSmoothSmartSlideSkip
%hook AWEFeedTableViewController

- (BOOL)smartSlidePageSnapShouldSkipWithScrollView:(UIScrollView *)scrollView velocity:(CGPoint)velocity {
    if (DKFeedSmoothScrollActiveForController(self, scrollView)
        || DKFeedCustomSwitchShouldBypassSnap(scrollView)) {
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
    DKSyncTableDecelerationMode(table, DKFeedSmoothShouldBypassPageSnap(table));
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

// 详情页也可能直接分发给代理。已向前翻页的落点不会再被修正。
// 同时在注册分页策略与起手拖拽时重新校准连滑物理态，防止入栈前 referString 未就绪时误摘除搜索详情原生分页吸附器。
%group DKDetailSmartSlideStrategyGuard
%hook AWEAwemeDetailTableViewController
- (void)p_registerSmartSlideDecisionStrategyForPageSnapController:(id)snapController {
    %orig(snapController);
    if (!NSThread.isMainThread || !self.isViewLoaded) return;
    UITableView *table = self.tableView;
    DKSyncTableDecelerationMode(table, DKFeedSmoothShouldBypassPageSnap(table));
}
%end
%end

%group DKDetailSmartSlideSkip
%hook AWEAwemeDetailTableViewController
- (BOOL)smartSlidePageSnapShouldSkipWithScrollView:(UIScrollView *)scrollView velocity:(CGPoint)velocity {
    if (DKFeedSmoothScrollActiveForController(self, scrollView)
        || DKFeedCustomSwitchShouldBypassSnap(scrollView)) {
        return YES;
    }
    return %orig(scrollView, velocity);
}
%end
%end

%group DKDetailDecelerationGuard
%hook AWEAwemeDetailTableViewController
- (void)bizDowngradeDecelerationRate {
    if (DKFeedSmoothScrollActiveForController(self, self.tableView)) {
        DKSyncTableDecelerationMode(self.tableView, YES);
        return;
    }
    %orig;
}
%end
%end

%group DKDetailScrollBeginSync
%hook AWEAwemeDetailTableViewController
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    UITableView *table = self.tableView;
    if (scrollView && scrollView == table) {
        BOOL smoothOn = DKFeedSmoothShouldBypassPageSnap(table);
        if (smoothOn || DKCustomVideoSwitchSpeedEnabled() || DKFeedSmoothStateForTable(table, NO)) {
            DKSyncTableDecelerationMode(table, smoothOn);
            if (smoothOn) {
                DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, YES);
                state.isMultiRowCoast = NO;
                state.prefetchedRowCount = 0;
            }
        }
    }
    %orig(scrollView);
}
%end
%end

%group DKDetailNativeRelease
%hook AWEAwemeDetailTableViewController
- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(CGPoint *)targetContentOffset {
    UITableView *table = self.tableView;
    if (scrollView == table && gDKActivePrivateScrollEndTable == table) {
        %orig;
        return;
    }
    if (scrollView == table && (DKFeedSmoothShouldBypassPageSnap(table) || DKFeedCustomSwitchShouldBypassSnap(table))) {
        DKSyncTableDecelerationMode(table, DKFeedSmoothShouldBypassPageSnap(table));
    }
    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, NO);
    if (targetContentOffset && scrollView == table && state.appliedNormalDeceleration
        && !state.resolvingTarget && DKFeedSmoothScrollActiveForController(self, scrollView)) {
        CGFloat proposalY = targetContentOffset->y;
        state.resolvingTarget = YES;
        %orig;
        state.resolvingTarget = NO;
        DKFeedApplySteplessTargetOnWillEndDragging(table, self, velocity, proposalY, targetContentOffset);
        return;
    }
    DKFeedRelease release = DKFeedReadRelease(table);
    BOOL canCustom = (scrollView == table) && !state.appliedNormalDeceleration && !state.resolvingTarget && targetContentOffset != NULL;
    CGFloat velPtsPerSec = velocity.y * 1000.0;
    BOOL prewarmed = NO;
    if (canCustom && DKCustomVideoSwitchSpeedEnabled()) {
        prewarmed = DKFeedPrewarmAndResolveCustomRelease(table, self, release, velocity, targetContentOffset, &velPtsPerSec);
    }
    BOOL resolveCustom = (scrollView == table) && targetContentOffset && state.appliedCustomSwitchBypass && !state.resolvingTarget;
    if (resolveCustom) state.resolvingTarget = YES;
    %orig;
    if (resolveCustom) state.resolvingTarget = NO;
    if (canCustom) {
        if (!prewarmed) {
            DKFeedRecoverNativeFlick(table, self, release, velocity, targetContentOffset);
            velPtsPerSec = (release.active && fabs(release.fingerY) > 1.0)
                ? (-release.fingerY)
                : (velocity.y * 1000.0);
        }
        DKVideoSwitchSpeedInterceptRelease(table, self, release.releasedAt, velPtsPerSec, targetContentOffset);
    }
}
%end
%end

%group DKDetailSmoothEndGuards
%hook AWEAwemeDetailTableViewController
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable((UITableView *)scrollView, NO);
    if (!decelerate) state.isMultiRowCoast = NO;
    state.resolvingTarget = YES;
    %orig;
    state.resolvingTarget = NO;
    if (!decelerate && scrollView == self.tableView) DKHDRRebind();
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable((UITableView *)scrollView, NO);
    state.isMultiRowCoast = NO;
    state.resolvingTarget = YES;
    %orig;
    state.resolvingTarget = NO;
    if (scrollView == self.tableView) DKHDRRebind();
}

- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView {
    UITableView *table = self.tableView;
    if (scrollView == table) {
        DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, NO);
        if (state) state.isMultiRowCoast = NO;
    }
    %orig;
    if (scrollView == table) DKHDRRebind();
}
%end
%end

%group DKFeedSmoothContinuousScrollHooks
%hook AWEFeedTableViewController

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    UITableView *table = self.tableView;
    if (scrollView && scrollView == table) {
        BOOL smoothOn = DKFeedSmoothScrollActiveForController(self, scrollView);
        BOOL waiting = NO;
        BOOL first = !smoothOn && fabs(table.contentOffset.y + table.adjustedContentInset.top) <= 18
            && ![self isKindOfClass:gDKDetailControllerClass] && DKVideoFeedTableIsSelectedRoot(table, &waiting);
        objc_setAssociatedObject(table, &kDKFeedFirstPageDragKey, first ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (first && DKFeedRowCount(table) == 1 && [self respondsToSelector:@selector(prefetchFeedListIfNeeded:)]) {
            [self prefetchFeedListIfNeeded:0];
        }
        if (!smoothOn && !DKCustomVideoSwitchSpeedEnabled() && !DKFeedSmoothStateForTable(table, NO)) {
            %orig;
            return;
        }
        DKSyncTableDecelerationMode(table, smoothOn);
        if (smoothOn) {
            DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, YES);
            state.isMultiRowCoast = NO;
            state.prefetchedRowCount = 0;
        }
    }
    %orig;
}

- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(CGPoint *)targetContentOffset {
    UITableView *table = self.tableView;
    if (scrollView == table && gDKActivePrivateScrollEndTable == table) {
        %orig;
        return;
    }
    if (scrollView == table && (DKFeedSmoothShouldBypassPageSnap(table) || DKFeedCustomSwitchShouldBypassSnap(table))) {
        DKSyncTableDecelerationMode(table, DKFeedSmoothShouldBypassPageSnap(table));
    }
    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, NO);
    if (!targetContentOffset || scrollView != table || !state.appliedNormalDeceleration
        || state.resolvingTarget || !DKFeedSmoothScrollActiveForController(self, scrollView)) {
        DKFeedRelease release = DKFeedReadRelease(table);
        BOOL canCustom = (scrollView == table) && !state.appliedNormalDeceleration && !state.resolvingTarget && targetContentOffset != NULL;
        CGFloat velPtsPerSec = velocity.y * 1000.0;
        BOOL prewarmed = NO;
        if (canCustom && DKCustomVideoSwitchSpeedEnabled()) {
            prewarmed = DKFeedPrewarmAndResolveCustomRelease(table, self, release, velocity, targetContentOffset, &velPtsPerSec);
        }
        BOOL resolveCustom = (scrollView == table) && targetContentOffset && state.appliedCustomSwitchBypass && !state.resolvingTarget;
        if (resolveCustom) state.resolvingTarget = YES;
        %orig;
        if (resolveCustom) state.resolvingTarget = NO;
        if (canCustom) {
            if (objc_getAssociatedObject(table, &kDKFeedFirstPageDragKey)) gFirstPageReleases++;
            if (!prewarmed) {
                DKFeedRecoverNativeFlick(table, self, release, velocity, targetContentOffset);
                velPtsPerSec = (release.active && fabs(release.fingerY) > 1.0)
                    ? (-release.fingerY)
                    : (velocity.y * 1000.0);
            }
            DKVideoSwitchSpeedInterceptRelease(table, self, release.releasedAt, velPtsPerSec, targetContentOffset);
        }
        return;
    }
    // Direct delegate dispatch on hosts without the table-level callback.
    CGFloat proposalY = targetContentOffset->y;
    state.resolvingTarget = YES;
    %orig;
    state.resolvingTarget = NO;
    DKFeedApplySteplessTargetOnWillEndDragging(table, self, velocity, proposalY, targetContentOffset);
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable((UITableView *)scrollView, NO);
    if (!decelerate) state.isMultiRowCoast = NO;
    state.resolvingTarget = YES;
    %orig;
    state.resolvingTarget = NO;
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    // Keep the playback callback, without letting it re-snap a free landing.
    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable((UITableView *)scrollView, NO);
    state.isMultiRowCoast = NO;
    state.resolvingTarget = YES;
    %orig;
    state.resolvingTarget = NO;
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
    [NSUserDefaults.standardUserDefaults registerDefaults:@{DKKeyFeedSmoothContinuousScroll: @NO}];
    DKSettingsRegister(DKKeyFeedSmoothContinuousScroll, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyFeedSmoothContinuousScroll,
            @"上下滑动顺畅（信息流连滑）",
            @"默认关闭，使用抖音原生翻页。开启后慢拖松手可停在当前位置，快速滑动可连续浏览多条视频。搜索结果详情保留原生分页。");
        return DKSettingsOnChange(item, ^{ DKVideoFeedSmoothScrollRefreshTables(); });
    });

    gDKFeedControllerClass = NSClassFromString(@"AWEFeedTableViewController");
    gDKDetailControllerClass = NSClassFromString(@"AWEAwemeDetailTableViewController");
    gDKFeedSafeTableBaseClass = NSClassFromString(@"AWEFeedDataSafeTableView")
        ?: NSClassFromString(@"AWEFeedTableView");

    if (gDKFeedSafeTableBaseClass && [gDKFeedSafeTableBaseClass isSubclassOfClass:UITableView.class]) {
        if ([gDKFeedSafeTableBaseClass instancesRespondToSelector:@selector(perf_pageSnapController)]
            && [gDKFeedSafeTableBaseClass instancesRespondToSelector:@selector(setPerf_pageSnapController:)]) {
            %init(DKFeedSmoothPageSnapBypassHooks, AWEFeedDataSafeTableView = gDKFeedSafeTableBaseClass);
        }
        %init(DKFeedSmoothTablePhysicsHooks, AWEFeedDataSafeTableView = gDKFeedSafeTableBaseClass);
        Class feedTableCls = NSClassFromString(@"AWEFeedTableView");
        if (feedTableCls && feedTableCls != gDKFeedSafeTableBaseClass
            && [feedTableCls isSubclassOfClass:UITableView.class]) {
            %init(DKFeedTableTouchInterruptHooks);
        }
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

    if (class_getInstanceMethod(gDKDetailControllerClass, @selector(p_registerSmartSlideDecisionStrategyForPageSnapController:))) {
        %init(DKDetailSmartSlideStrategyGuard);
    }
    if (class_getInstanceMethod(gDKDetailControllerClass, @selector(smartSlidePageSnapShouldSkipWithScrollView:velocity:))) {
        %init(DKDetailSmartSlideSkip);
    }
    if (class_getInstanceMethod(gDKDetailControllerClass, @selector(bizDowngradeDecelerationRate))) {
        %init(DKDetailDecelerationGuard);
    }
    if (class_getInstanceMethod(gDKDetailControllerClass, @selector(scrollViewWillBeginDragging:))) {
        %init(DKDetailScrollBeginSync);
    }
    if ([gDKDetailControllerClass instancesRespondToSelector:@selector(scrollViewWillEndDragging:withVelocity:targetContentOffset:)]) {
        %init(DKDetailNativeRelease);
    }
    if (class_getInstanceMethod(gDKDetailControllerClass, @selector(scrollViewDidEndDragging:willDecelerate:))
        && class_getInstanceMethod(gDKDetailControllerClass, @selector(scrollViewDidEndDecelerating:))
        && class_getInstanceMethod(gDKDetailControllerClass, @selector(scrollViewDidEndScrollingAnimation:))) {
        %init(DKDetailSmoothEndGuards);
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
