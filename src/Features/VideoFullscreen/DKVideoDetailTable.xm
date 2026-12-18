//
//  DKVideoDetailTable.xm
//  详情页在建行和分页计算前准备视频表，让原生行位置与 Cell 使用相同高度。
//

#import "DouyinHeaders.h"
#import "DKFeedImmersionGeometry.h"
#import "DKVideoFeedTable.h"
#import "DKVideoFullscreen.h"
#import <math.h>
#import <string.h>
#import <objc/runtime.h>

static BOOL gDKDetailHooksInstalled;
static BOOL gDKDetailListHookInstalled;
static BOOL gDKDetailSnapOriginHookInstalled;
static BOOL gDKDetailSnapHeightHookInstalled;
static const CGFloat kDKDetailHeightTolerance = 0.5;
static NSUInteger gDKDetailPrepareRuns;
static NSUInteger gDKDetailPrepareChanges;
struct DKDetailHeightStats {
    NSUInteger runs;
    NSUInteger changes;
};
static DKDetailHeightStats gDKDetailCellStats = {};
static DKDetailHeightStats gDKDetailFixedStats = {};
static DKDetailHeightStats gDKDetailIndexStats = {};
static DKDetailHeightStats gDKDetailRowStats = {};
static DKDetailHeightStats gDKDetailListStats = {};
static DKDetailHeightStats gDKDetailOffsetStats = {};
static DKDetailHeightStats gDKDetailSnapHeightStats = {};
static DKDetailHeightStats gDKDetailSnapOriginStats = {};
static NSUInteger gDKDetailPagingTargetFixes = 0;

static char kDKDetailDragStartBoundsKey;
static BOOL gDKDetailIndexModeProbed = NO;
static BOOL gDKDetailIndexIsFractional = YES;
static BOOL gDKDetailIndexRoundsNearest = NO;
static BOOL gDKDetailIndexProbing = NO;

@interface DKDetailTableReference : NSObject
@property (nonatomic, weak) UITableView *table;
@end

@implementation DKDetailTableReference
@end

static Class gDKLiveCardDataLayerClass;
static char kDKLiveCardTableKey;
static char kDKDetailLiveCardBoundKey;

static void DKBindLiveCardTable(AWEAwemeDetailTableViewController *controller, UITableView *table) {
    if (!gDKLiveCardDataLayerClass || !table || !NSThread.isMainThread
        || ![controller respondsToSelector:@selector(liveCardLayoutController)]) return;
    AWELivePostWorkLiveCardLayoutController *layout = [controller liveCardLayoutController];
    if (![layout respondsToSelector:@selector(dataLayer)]) return;
    id dataLayer = [layout dataLayer];
    if (![dataLayer isKindOfClass:gDKLiveCardDataLayerClass]) return;
    DKDetailTableReference *reference = objc_getAssociatedObject(dataLayer, &kDKLiveCardTableKey);
    if (!reference) {
        reference = [DKDetailTableReference new];
        objc_setAssociatedObject(dataLayer, &kDKLiveCardTableKey, reference, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    reference.table = table;
}

static void DKPrepareDetailTable(AWEAwemeDetailTableViewController *controller,
                                 UITableView *table) {
    if (!DKVideoFullscreenOn() || !table) return;
    if (controller && !objc_getAssociatedObject(controller, &kDKDetailLiveCardBoundKey)) {
        DKBindLiveCardTable(controller, table);
        objc_setAssociatedObject(controller, &kDKDetailLiveCardBoundKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Fast-path: table is already stretched to superview height with original height latched.
    if (table.superview
        && fabs(CGRectGetHeight(table.bounds) - CGRectGetHeight(table.superview.bounds)) <= kDKDetailHeightTolerance
        && DKVideoFeedTableOriginalHeight(table) != nil) {
        return;
    }
    gDKDetailPrepareRuns++;
    if (DKVideoFeedTablePrepareForController(controller, table)) {
        gDKDetailPrepareChanges++;
    }
}

// 仅统一已接管表中的整页行高；原生特殊行、自动尺寸和未就绪尺寸继续使用原返回值。
static double DKDetailFullPageHeight(UITableView *table, double nativeHeight, BOOL alignTarget) {
    if (!DKVideoFeedTableImmersionActive(table)) return nativeHeight;
    NSNumber *original = DKVideoFeedTableOriginalHeight(table);
    CGFloat target = CGRectGetHeight(table.bounds);
    if (!original || !isfinite(nativeHeight) || !isfinite(target)
        || nativeHeight <= 0.0 || target <= original.doubleValue + kDKDetailHeightTolerance) {
        return nativeHeight;
    }
    if (fabs(nativeHeight - original.doubleValue) > kDKDetailHeightTolerance
        && (!alignTarget || fabs(nativeHeight - target) > kDKDetailHeightTolerance)) {
        return nativeHeight;
    }
    return target;
}

static double DKDetailRowHeight(UITableView *table, double nativeHeight,
                                DKDetailHeightStats *stats) {
    if (!NSThread.isMainThread) return nativeHeight;
    stats->runs++;
    double height = DKDetailFullPageHeight(table, nativeHeight, YES);
    if (fabs(nativeHeight - height) > kDKDetailHeightTolerance) stats->changes++;
    return height;
}

static BOOL DKDetailTableImmersionReady(UITableView *table) {
    if (!NSThread.isMainThread || !table) return NO;
    if (!DKVideoFeedTableImmersionActive(table)) return NO;
    NSNumber *original = DKVideoFeedTableOriginalHeight(table);
    CGFloat target = CGRectGetHeight(table.bounds);
    return original && isfinite(target) && target > original.doubleValue + kDKDetailHeightTolerance;
}

static NSInteger DKDetailTableRowCount(UITableView *table) {
    if (!table || [table numberOfSections] <= 0) return 0;
    return [table numberOfRowsInSection:0];
}

// Fast O(1) uniform full-page check: eliminates re-entrant rectForRowAtIndexPath: -> fixedCellHeight
// / cellHeightAtIndex: / heightForRowAtIndexPath: storms during profile detail scrolling while
// automatically falling back to UIKit row geometry whenever heterogeneous cards or headers exist.
static BOOL DKDetailTableHasUniformFullPageRows(UITableView *table, NSInteger count, CGFloat *outPageH) {
    if (!table || count <= 0 || [table numberOfSections] != 1) return NO;
    CGFloat pageH = CGRectGetHeight(table.bounds);
    if (!isfinite(pageH) || pageH <= 80.0) return NO;
    if (table.tableHeaderView && CGRectGetHeight(table.tableHeaderView.frame) > kDKDetailHeightTolerance) return NO;
    if (table.tableFooterView && CGRectGetHeight(table.tableFooterView.frame) > kDKDetailHeightTolerance) return NO;
    CGFloat contentH = table.contentSize.height;
    if (!isfinite(contentH) || fabs(contentH - (CGFloat)count * pageH) > 1.5) return NO;
    if (outPageH) *outPageH = pageH;
    return YES;
}

static BOOL DKDetailTableGetRowRect(UITableView *table, NSInteger row, CGRect *outRect) {
    NSInteger count = DKDetailTableRowCount(table);
    if (count <= 0 || row < 0 || row >= count) return NO;
    CGFloat pageH = 0.0;
    if (DKDetailTableHasUniformFullPageRows(table, count, &pageH)) {
        if (outRect) {
            *outRect = CGRectMake(0.0, (CGFloat)row * pageH, CGRectGetWidth(table.bounds), pageH);
        }
        return YES;
    }
    CGRect rect = [table rectForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    if (CGRectIsEmpty(rect) || !isfinite(CGRectGetMinY(rect)) || !isfinite(CGRectGetHeight(rect))
        || CGRectGetHeight(rect) <= kDKDetailHeightTolerance) {
        return NO;
    }
    if (outRect) *outRect = rect;
    return YES;
}

static NSInteger DKDetailNearestRowForOffsetY(UITableView *table, CGFloat offsetY) {
    NSInteger count = DKDetailTableRowCount(table);
    if (count <= 0) return 0;
    CGFloat pageH = 0.0;
    if (DKDetailTableHasUniformFullPageRows(table, count, &pageH)) {
        NSInteger approx = (NSInteger)llround(offsetY / pageH);
        return MAX(0, MIN(count - 1, approx));
    }
    pageH = MAX(1.0, CGRectGetHeight(table.bounds));
    CGFloat probeY = MAX(0.0, offsetY + pageH * 0.5);
    NSIndexPath *hit = [table indexPathForRowAtPoint:CGPointMake(CGRectGetMidX(table.bounds), probeY)];
    if (hit && hit.section == 0 && hit.row >= 0 && hit.row < count) {
        return hit.row;
    }
    NSInteger approx = (NSInteger)llround(offsetY / pageH);
    return MAX(0, MIN(count - 1, approx));
}

NSString *DKVideoDetailTableStats(void) {
    return [NSString stringWithFormat:
        @"详情行高 Hook=%@  详情建行前准备 跑=%lu 补正=%lu  单元格行高 跑=%lu 修正=%lu  固定行高 跑=%lu 修正=%lu  "
         "索引行高 跑=%lu 修正=%lu  表代理行高 跑=%lu 修正=%lu  行偏移 跑=%lu 修正=%lu  "
         "分页行高=%@ 跑=%lu 修正=%lu  分页原点=%@ 跑=%lu 修正=%lu  分页落点修正=%lu  "
         "列表容器行高 Hook=%@ 跑=%lu 修正=%lu",
        gDKDetailHooksInstalled ? @"已安装" : @"入口缺失",
        (unsigned long)gDKDetailPrepareRuns, (unsigned long)gDKDetailPrepareChanges,
        (unsigned long)gDKDetailCellStats.runs, (unsigned long)gDKDetailCellStats.changes,
        (unsigned long)gDKDetailFixedStats.runs, (unsigned long)gDKDetailFixedStats.changes,
        (unsigned long)gDKDetailIndexStats.runs, (unsigned long)gDKDetailIndexStats.changes,
        (unsigned long)gDKDetailRowStats.runs, (unsigned long)gDKDetailRowStats.changes,
        (unsigned long)gDKDetailOffsetStats.runs, (unsigned long)gDKDetailOffsetStats.changes,
        gDKDetailSnapHeightHookInstalled ? @"已安装" : @"入口缺失",
        (unsigned long)gDKDetailSnapHeightStats.runs, (unsigned long)gDKDetailSnapHeightStats.changes,
        gDKDetailSnapOriginHookInstalled ? @"已安装" : @"入口缺失",
        (unsigned long)gDKDetailSnapOriginStats.runs, (unsigned long)gDKDetailSnapOriginStats.changes,
        (unsigned long)gDKDetailPagingTargetFixes,
        gDKDetailListHookInstalled ? @"已安装" : @"入口缺失",
        (unsigned long)gDKDetailListStats.runs, (unsigned long)gDKDetailListStats.changes];
}

%group DKVideoDetailTableHooks

%hook AWEAwemeDetailTableViewController

- (void)setupDetailTableView {
    %orig;
    if (DKVideoFullscreenOn()) DKPrepareDetailTable(self, self.tableView);
}

- (void)viewWillLayoutSubviews {
    if (DKVideoFullscreenOn()) DKPrepareDetailTable(self, self.tableView);
    %orig;
    if (DKVideoFullscreenOn()) DKPrepareDetailTable(self, self.tableView);
}

- (double)fixedCellHeight {
    if (!DKVideoFullscreenOn() && !DKVideoSearchViewportActive(self.tableView)) return %orig;
    UITableView *table = self.tableView;
    DKPrepareDetailTable(self, table);
    double nativeHeight = %orig;
    return DKDetailRowHeight(table, nativeHeight, &gDKDetailFixedStats);
}

- (double)cellHeightAtIndex:(long long)index {
    if (!DKVideoFullscreenOn() && !DKVideoSearchViewportActive(self.tableView)) return %orig;
    UITableView *table = self.tableView;
    DKPrepareDetailTable(self, table);
    double nativeHeight = %orig;
    return DKDetailRowHeight(table, nativeHeight, &gDKDetailIndexStats);
}

- (double)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!DKVideoFullscreenOn() && !DKVideoSearchViewportActive(table)) return %orig;
    DKPrepareDetailTable(self, table);
    double nativeHeight = %orig;
    return DKDetailRowHeight(table, nativeHeight, &gDKDetailRowStats);
}

- (double)contentOffsetYForCellAtIndex:(long long)index {
    UITableView *table = self.tableView;
    if (DKVideoFullscreenOn()) DKPrepareDetailTable(self, table);
    double nativeOffsetY = %orig(index);
    if (!DKDetailTableImmersionReady(table) || index < 0) return nativeOffsetY;
    CGRect rowRect = CGRectZero;
    if (DKDetailTableGetRowRect(table, (NSInteger)index, &rowRect)) {
        gDKDetailOffsetStats.runs++;
        double trueMinY = (double)CGRectGetMinY(rowRect);
        if (fabs(nativeOffsetY - trueMinY) > kDKDetailHeightTolerance) {
            gDKDetailOffsetStats.changes++;
        }
        return trueMinY;
    }
    return nativeOffsetY;
}

- (void)adjustTableViewHeightForTargetIndex:(long long)index {
    if (DKVideoFullscreenOn()) DKPrepareDetailTable(self, self.tableView);
    %orig;
    if (DKVideoFullscreenOn()) DKPrepareDetailTable(self, self.tableView);
}

%end

%end

// 抖音 41.x 详情页（尤其是搜索视频详情）在首轮建行缓存后再撑高表视口，且通过
// AWESmartSlidePageSnapDecisionStrategyDataSource 驱动单页吸附：必须将 cellHeight、
// 偏移转索引、smartSlide 分页行高与页面 Y 原点及内置 handlePaging 落点全部对齐至
// UITableView 真实行矩形（956pt），杜绝每滑一条累积少走 83pt 导致滑一半卡在半屏。
%group DKDetailCellHeightHook
%hook AWEAwemeDetailTableViewController

- (double)cellHeight {
    if (!DKVideoFullscreenOn() && !DKVideoSearchViewportActive(self.tableView)) return %orig;
    UITableView *table = self.tableView;
    DKPrepareDetailTable(self, table);
    double nativeHeight = %orig;
    return DKDetailRowHeight(table, nativeHeight, &gDKDetailCellStats);
}

%end
%end

%group DKDetailIndexForOffsetHook
%hook AWEAwemeDetailTableViewController

- (double)indexForContentOffsetY:(double)offsetY {
    if (gDKDetailIndexProbing) return %orig(offsetY);
    UITableView *table = self.tableView;
    if (DKVideoFullscreenOn()) DKPrepareDetailTable(self, table);
    double nativeIndex = %orig(offsetY);
    if (!DKDetailTableImmersionReady(table) || !isfinite(offsetY)) return nativeIndex;
    NSInteger count = DKDetailTableRowCount(table);
    CGRect firstRect = CGRectZero, lastRect = CGRectZero;
    if (count <= 0
        || !DKDetailTableGetRowRect(table, 0, &firstRect)
        || !DKDetailTableGetRowRect(table, count - 1, &lastRect)) {
        return nativeIndex;
    }

    if (!gDKDetailIndexModeProbed) {
        gDKDetailIndexProbing = YES;
        double p1 = [self indexForContentOffsetY:CGRectGetMinY(firstRect) + 1.0];
        if (isfinite(p1) && fabs(p1 - round(p1)) > 1e-5) {
            gDKDetailIndexIsFractional = YES;
        } else {
            double mid = CGRectGetMinY(firstRect) + CGRectGetHeight(firstRect) * 0.7;
            double pMid = [self indexForContentOffsetY:mid];
            gDKDetailIndexIsFractional = (isfinite(pMid) && fabs(pMid - round(pMid)) > 1e-5);
            gDKDetailIndexRoundsNearest = (!gDKDetailIndexIsFractional && isfinite(pMid) && pMid >= 0.5);
        }
        gDKDetailIndexProbing = NO;
        gDKDetailIndexModeProbed = YES;
    }

    CGFloat clampedProbeY = MIN(MAX((CGFloat)offsetY, CGRectGetMinY(firstRect) + 0.5),
                                CGRectGetMaxY(lastRect) - 0.5);
    NSInteger hitRow = 0;
    CGFloat uniformPageH = 0.0;
    if (DKDetailTableHasUniformFullPageRows(table, count, &uniformPageH)) {
        hitRow = (NSInteger)floor(clampedProbeY / uniformPageH);
        hitRow = MAX(0, MIN(count - 1, hitRow));
    } else {
        NSIndexPath *hit = [table indexPathForRowAtPoint:
            CGPointMake(CGRectGetMidX(table.bounds), clampedProbeY)];
        hitRow = (hit && hit.section == 0 && hit.row >= 0 && hit.row < count)
            ? hit.row : DKDetailNearestRowForOffsetY(table, (CGFloat)offsetY);
    }
    CGRect hitRect = CGRectZero;
    if (!DKDetailTableGetRowRect(table, hitRow, &hitRect)) return nativeIndex;

    BOOL clampBounds = (offsetY < CGRectGetMinY(firstRect) && nativeIndex >= 0.0)
        || (offsetY > CGRectGetMaxY(lastRect) && nativeIndex <= (double)(count - 1));
    double continuous = DKDetailContinuousIndexForOffsetY(
        offsetY, (int)count, (int)hitRow,
        CGRectGetMinY(hitRect), CGRectGetHeight(hitRect),
        CGRectGetMinY(firstRect), CGRectGetHeight(firstRect),
        CGRectGetMinY(lastRect), CGRectGetHeight(lastRect),
        clampBounds ? 1 : 0);

    if (gDKDetailIndexIsFractional) return continuous;
    return gDKDetailIndexRoundsNearest ? round(continuous) : floor(continuous);
}

%end
%end

%group DKDetailSmartSlideSnapHeightHook
%hook AWEAwemeDetailTableViewController

- (double)smartSlidePageSnapCellHeightForIndex:(long long)index {
    if (!DKVideoFullscreenOn() && !DKVideoSearchViewportActive(self.tableView)) return %orig(index);
    UITableView *table = self.tableView;
    DKPrepareDetailTable(self, table);
    double nativeHeight = %orig(index);
    if (!DKDetailTableImmersionReady(table)) return nativeHeight;
    gDKDetailSnapHeightStats.runs++;
    CGRect rowRect = CGRectZero;
    if (index >= 0 && DKDetailTableGetRowRect(table, (NSInteger)index, &rowRect)) {
        double trueHeight = (double)CGRectGetHeight(rowRect);
        if (fabs(nativeHeight - trueHeight) > kDKDetailHeightTolerance) {
            gDKDetailSnapHeightStats.changes++;
        }
        return trueHeight;
    }
    double adjusted = DKDetailFullPageHeight(table, nativeHeight, YES);
    if (fabs(nativeHeight - adjusted) > kDKDetailHeightTolerance) {
        gDKDetailSnapHeightStats.changes++;
    }
    return adjusted;
}

%end
%end

%group DKDetailSmartSlideSnapOriginHook
%hook AWEAwemeDetailTableViewController

- (BOOL)smartSlidePageSnapGetPageOriginY:(double *)outOriginY forIndex:(long long)index {
    UITableView *table = self.tableView;
    if (DKVideoFullscreenOn()) DKPrepareDetailTable(self, table);
    BOOL ok = %orig(outOriginY, index);
    if (!ok || !outOriginY || !DKDetailTableImmersionReady(table) || index < 0) return ok;
    gDKDetailSnapOriginStats.runs++;
    CGRect rowRect = CGRectZero;
    if (DKDetailTableGetRowRect(table, (NSInteger)index, &rowRect)) {
        double trueMinY = (double)CGRectGetMinY(rowRect);
        if (fabs(*outOriginY - trueMinY) > kDKDetailHeightTolerance) {
            gDKDetailSnapOriginStats.changes++;
            *outOriginY = trueMinY;
        }
    }
    return ok;
}

%end
%end

%group DKDetailSmartSlideIndexGuardHooks
%hook AWEAwemeDetailTableViewController

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    UITableView *table = self.tableView;
    NSInteger trueStartRow = -1;
    if (scrollView && scrollView == table && DKDetailTableImmersionReady(table)) {
        objc_setAssociatedObject(table, &kDKDetailDragStartBoundsKey,
                                 [NSValue valueWithCGRect:table.bounds],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        trueStartRow = DKDetailNearestRowForOffsetY(table, table.contentOffset.y + table.adjustedContentInset.top);
    }
    %orig(scrollView);
    if (trueStartRow >= 0
        && [self respondsToSelector:@selector(indexWhenStartDraggingDetail)]
        && [self respondsToSelector:@selector(setIndexWhenStartDraggingDetail:)]) {
        long long nativeStart = [self indexWhenStartDraggingDetail];
        CGRect nativeRect = CGRectZero;
        if (!DKDetailTableGetRowRect(table, (NSInteger)nativeStart, &nativeRect)
            || !CGRectIntersectsRect(CGRectInset(table.bounds, 0.0, 1.0), nativeRect)) {
            [self setIndexWhenStartDraggingDetail:(long long)trueStartRow];
        }
    }
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    %orig(scrollView, decelerate);
    UITableView *table = self.tableView;
    if (scrollView && scrollView == table) {
        objc_setAssociatedObject(table, &kDKDetailDragStartBoundsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

- (long long)smartSlidePageSnapSourceIndexAtDragBegin {
    long long nativeIdx = %orig;
    UITableView *table = self.tableView;
    if (!DKDetailTableImmersionReady(table)) return nativeIdx;
    NSValue *savedBounds = objc_getAssociatedObject(table, &kDKDetailDragStartBoundsKey);
    CGRect refBounds = savedBounds ? savedBounds.CGRectValue : table.bounds;
    CGRect nativeRect = CGRectZero;
    if (nativeIdx >= 0 && DKDetailTableGetRowRect(table, (NSInteger)nativeIdx, &nativeRect)
        && CGRectIntersectsRect(CGRectInset(refBounds, 0.0, 1.0), nativeRect)) {
        return nativeIdx;
    }
    return (long long)DKDetailNearestRowForOffsetY(table, CGRectGetMinY(refBounds) + table.adjustedContentInset.top);
}

- (long long)smartSlidePageSnapCurrentIndex {
    long long nativeIdx = %orig;
    UITableView *table = self.tableView;
    if (!DKDetailTableImmersionReady(table)) return nativeIdx;
    CGRect nativeRect = CGRectZero;
    if (nativeIdx >= 0 && DKDetailTableGetRowRect(table, (NSInteger)nativeIdx, &nativeRect)
        && CGRectIntersectsRect(CGRectInset(table.bounds, 0.0, 1.0), nativeRect)) {
        return nativeIdx;
    }
    return (long long)DKDetailNearestRowForOffsetY(table, table.contentOffset.y + table.adjustedContentInset.top);
}

%end
%end

%group DKDetailHandlePagingHook
%hook AWEAwemeDetailTableViewController

- (long long)handlePagingWithScrollView:(UIScrollView *)scrollView
                           withVelocity:(CGPoint)velocity
                    targetContentOffset:(CGPoint *)targetContentOffset {
    UITableView *table = self.tableView;
    if (DKVideoFullscreenOn()) DKPrepareDetailTable(self, table);
    long long targetIndex = %orig(scrollView, velocity, targetContentOffset);
    if (scrollView == table && targetContentOffset && targetIndex >= 0 && DKDetailTableImmersionReady(table)) {
        CGRect rowRect = CGRectZero;
        if (DKDetailTableGetRowRect(table, (NSInteger)targetIndex, &rowRect)) {
            CGFloat trueY = CGRectGetMinY(rowRect) - table.adjustedContentInset.top;
            if (fabs(targetContentOffset->y - trueY) > kDKDetailHeightTolerance) {
                targetContentOffset->y = trueY;
                gDKDetailPagingTargetFixes++;
            }
        }
    }
    return targetIndex;
}

%end
%end

// 列表容器作为详情表数据源时由它提供行高，首轮建行时表仍是原高；先准备表再统一整页行高。
%group DKDetailListContainerHooks

%hook AWEDetailFeedListContainer

- (double)heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!DKVideoFullscreenOn() && !DKVideoSearchViewportActive(self.tableView)) return %orig;
    UITableView *table = self.tableView;
    DKPrepareDetailTable(self.pageInfo.tmp_containerVC, table);
    double nativeHeight = %orig;
    return DKDetailRowHeight(table, nativeHeight, &gDKDetailListStats);
}

%end

%end

%group DKLiveCardNormalHeightHook

%hook AWELivePostWorkLiveCardLayoutDataLayer

- (double)normalHeight {
    double height = %orig;
    if (!DKVideoFullscreenOn() || !NSThread.isMainThread) return height;
    DKDetailTableReference *reference = objc_getAssociatedObject(self, &kDKLiveCardTableKey);
    return DKDetailFullPageHeight(reference.table, height, NO);
}

%end

%end

%ctor {
    Class dataLayerClass = NSClassFromString(@"AWELivePostWorkLiveCardLayoutDataLayer");
    if (class_getInstanceMethod(dataLayerClass, @selector(normalHeight))) {
        gDKLiveCardDataLayerClass = dataLayerClass;
        %init(DKLiveCardNormalHeightHook);
    }

    Class listClass = NSClassFromString(@"AWEDetailFeedListContainer");
    if (class_getInstanceMethod(listClass, @selector(heightForRowAtIndexPath:))
        && class_getInstanceMethod(listClass, @selector(tableView))
        && class_getInstanceMethod(listClass, @selector(pageInfo))
        && class_getInstanceMethod(NSClassFromString(@"AWEDetailFeedPageInfoData"),
                                   @selector(tmp_containerVC))) {
        %init(DKDetailListContainerHooks);
        gDKDetailListHookInstalled = YES;
    }

    Class controllerClass = NSClassFromString(@"AWEAwemeDetailTableViewController");
    SEL selectors[] = {
        @selector(setupDetailTableView), @selector(viewWillLayoutSubviews),
        @selector(fixedCellHeight), @selector(cellHeightAtIndex:),
        @selector(tableView:heightForRowAtIndexPath:),
        @selector(contentOffsetYForCellAtIndex:),
        @selector(adjustTableViewHeightForTargetIndex:)
    };
    for (SEL selector : selectors) {
        if (!class_getInstanceMethod(controllerClass, selector)) return;
    }
    %init(DKVideoDetailTableHooks);
    gDKDetailHooksInstalled = YES;

    if (class_getInstanceMethod(controllerClass, @selector(cellHeight))) {
        %init(DKDetailCellHeightHook);
    }
    if (class_getInstanceMethod(controllerClass, @selector(indexForContentOffsetY:))) {
        %init(DKDetailIndexForOffsetHook);
    }
    if (class_getInstanceMethod(controllerClass, @selector(smartSlidePageSnapCellHeightForIndex:))) {
        %init(DKDetailSmartSlideSnapHeightHook);
        gDKDetailSnapHeightHookInstalled = YES;
    }
    if (class_getInstanceMethod(controllerClass, @selector(smartSlidePageSnapGetPageOriginY:forIndex:))) {
        %init(DKDetailSmartSlideSnapOriginHook);
        gDKDetailSnapOriginHookInstalled = YES;
    }
    if (class_getInstanceMethod(controllerClass, @selector(scrollViewWillBeginDragging:))
        && class_getInstanceMethod(controllerClass, @selector(scrollViewDidEndDragging:willDecelerate:))
        && class_getInstanceMethod(controllerClass, @selector(smartSlidePageSnapSourceIndexAtDragBegin))
        && class_getInstanceMethod(controllerClass, @selector(smartSlidePageSnapCurrentIndex))) {
        %init(DKDetailSmartSlideIndexGuardHooks);
    }
    Method pagingMethod = class_getInstanceMethod(controllerClass,
        @selector(handlePagingWithScrollView:withVelocity:targetContentOffset:));
    if (pagingMethod) {
        NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(pagingMethod)];
        const char *arg2 = sig.numberOfArguments > 2 ? [sig getArgumentTypeAtIndex:2] : NULL;
        const char *arg3 = sig.numberOfArguments > 3 ? [sig getArgumentTypeAtIndex:3] : NULL;
        const char *arg4 = sig.numberOfArguments > 4 ? [sig getArgumentTypeAtIndex:4] : NULL;
        if (sig.numberOfArguments == 5
            && strcmp(sig.methodReturnType, @encode(long long)) == 0
            && arg2 && arg2[0] == '@'
            && arg3 && strncmp(arg3, "{CGPoint", 8) == 0
            && arg4 && arg4[0] == '^') {
            %init(DKDetailHandlePagingHook);
        }
    }
}
