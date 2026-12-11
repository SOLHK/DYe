// 悬浮玻璃底栏 / Instagram 底栏开启时，让推荐流的整页行高与分页原点同已延伸的表高严格一致；
// 同时提供可选的「上下滑动顺畅（信息流连滑）」引擎，彻底消除大滑动边界卡壳并支持跨多视频丝滑惯性连滑。

#import "DouyinHeaders.h"
#import "DKVideoFeedTable.h"
#import "DKVideoFullscreen.h"
#import "DKFeedImmersionGeometry.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <math.h>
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
static char kDKFeedSmoothStateKey;

@interface DKFeedSmoothScrollState : NSObject
@property (nonatomic, assign) CGFloat dragStartOffsetY;
@property (nonatomic, assign) NSInteger dragStartRow;
@property (nonatomic, assign) CGFloat coastingTargetY;
@property (nonatomic, assign) BOOL isMultiRowCoast;
@property (nonatomic, assign) BOOL appliedNormalDeceleration;
@property (nonatomic, assign) BOOL originalPagingEnabled;
@property (nonatomic, assign) UIScrollViewDecelerationRate originalDecelerationRate;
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
    return DKPrefBool(DKKeyFeedSmoothContinuousScroll);
}

static BOOL DKFeedSmoothScrollActiveForController(AWEFeedTableViewController *controller, UIScrollView *scroll) {
    if (!NSThread.isMainThread || !DKFeedSmoothContinuousScrollEnabled() || !controller) return NO;
    UITableView *table = controller.tableView;
    if (!table || (scroll && scroll != table) || ![table isKindOfClass:UITableView.class]) return NO;
    if (CGRectGetHeight(table.bounds) < 200.0 || CGRectGetWidth(table.bounds) < 120.0) return NO;
    if (!CGAffineTransformIsIdentity(table.transform)) return NO;
    return YES;
}

static void DKSyncTableDecelerationMode(UITableView *table, BOOL smoothOn) {
    if (!table) return;
    if (!gDKSmoothManagedTables) gDKSmoothManagedTables = [NSHashTable weakObjectsHashTable];
    [gDKSmoothManagedTables addObject:table];
    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, smoothOn);
    if (smoothOn) {
        if (!state.appliedNormalDeceleration) {
            state.originalPagingEnabled = table.pagingEnabled;
            state.originalDecelerationRate = table.decelerationRate;
        }
        if (table.pagingEnabled) table.pagingEnabled = NO;
        if (fabs(table.decelerationRate - UIScrollViewDecelerationRateNormal) > 1e-5) {
            table.decelerationRate = UIScrollViewDecelerationRateNormal;
        }
        state.appliedNormalDeceleration = YES;
    } else if (state && state.appliedNormalDeceleration) {
        state.appliedNormalDeceleration = NO;
        state.isMultiRowCoast = NO;
        table.pagingEnabled = state.originalPagingEnabled;
        table.decelerationRate = state.originalDecelerationRate;
    }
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
    CGFloat maxY = MAX(minY, table.contentSize.height - CGRectGetHeight(table.bounds) + inset.bottom);
    return MIN(MAX(rawY, minY), maxY);
}

// 纯几何目标行求解：轻滑零卡壳顺切相邻视频，猛滑按真实惯性投影跨多条视频并精准吸附到目标视频顶边。
static NSInteger DKSolveSmoothTargetRow(NSInteger rowCount,
                                        NSInteger startRow,
                                        NSInteger currentNearestRow,
                                        CGFloat startOffsetY,
                                        CGFloat currentOffsetY,
                                        CGFloat uiKitNaturalTargetY,
                                        CGFloat velocityY,
                                        CGFloat pageHeight,
                                        UITableView *table) {
    if (rowCount <= 1) return 0;
    CGFloat pageH = MAX(200.0, pageHeight);
    CGFloat absVel = fabs(velocityY);

    // 1. 快速猛滑（|v| >= 1.12 pt/ms，约 1120 pt/s）：释放信息流连续惯性，按速度自然滑过 1~7+ 条视频后平顺停稳。
    if (absVel >= 1.12) {
        // UIScrollViewDecelerationRateNormal (0.998/ms) 的理论自然滑行距离约为 v / (1 - 0.998) = 500 * v。
        CGFloat theoreticalTargetY = currentOffsetY + velocityY * 490.0;
        CGFloat projectedY = uiKitNaturalTargetY;
        if (velocityY > 0.0) {
            projectedY = MAX(uiKitNaturalTargetY, theoreticalTargetY);
        } else {
            projectedY = MIN(uiKitNaturalTargetY, theoreticalTargetY);
        }
        NSInteger projectedRow = DKFeedNearestRowForOffsetY(table, projectedY);
        if (velocityY > 0.0 && projectedRow <= currentNearestRow) {
            projectedRow = currentNearestRow + 1;
        } else if (velocityY < 0.0 && projectedRow >= currentNearestRow) {
            projectedRow = currentNearestRow - 1;
        }
        return MAX(0, MIN(rowCount - 1, projectedRow));
    }

    // 2. 连滑途中手指接住后轻轻松手（当前位置已跨离起手行）：按当前所在位置就近顺势对齐，绝不倒退拉回起手视频。
    if (labs(currentNearestRow - startRow) >= 1 && fabs(currentOffsetY - startOffsetY) > pageH * 0.85) {
        CGFloat curRowMinY = currentNearestRow * pageH;
        DKFeedGetRowMinY(table, currentNearestRow, &curRowMinY);
        CGFloat rem = currentOffsetY - curRowMinY;
        NSInteger row = currentNearestRow;
        if (velocityY > 0.16) {
            row = (rem > -pageH * 0.35) ? (currentNearestRow + (rem > pageH * 0.08 ? 1 : 0)) : currentNearestRow;
        } else if (velocityY < -0.16) {
            row = (rem < pageH * 0.35) ? (currentNearestRow - (rem < -pageH * 0.08 ? 1 : 0)) : currentNearestRow;
        }
        return MAX(0, MIN(rowCount - 1, row));
    }

    // 3. 常规单页轻滑 / 大位移慢滑：降低边界死区至 14% 屏高或 0.16 pt/ms，彻底消除滑出半截时的边线卡壳感。
    CGFloat dragDelta = currentOffsetY - startOffsetY;
    NSInteger targetRow = startRow;
    if (velocityY > 0.16 || (velocityY >= -0.05 && dragDelta > pageH * 0.14)) {
        targetRow = startRow + 1;
    } else if (velocityY < -0.16 || (velocityY <= 0.05 && dragDelta < -pageH * 0.14)) {
        targetRow = startRow - 1;
    }
    return MAX(0, MIN(rowCount - 1, targetRow));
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

// 原生入口可能互相调用。每次只按保存的原高与当前表高归一，已经归一的结果不会再次累加。
// 未接管、评论变换、特殊卡片行高和非有限尺寸均沿用原生结果。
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
         "原点=%@ 跑=%lu 修正=%lu  顺滑连滑=%@",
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

// 修复大滑动跨出当前视频边线时的分页坐标错位卡壳：确保 smartSlide 读取的细胞 Y 原点与撑高后真实行高（956pt）严格对齐。
%group DKGlassFeedSnapPageOrigin
%hook AWEFeedTableViewController

- (BOOL)smartSlidePageSnapGetPageOriginY:(double *)outOriginY forIndex:(long long)index {
    BOOL ok = %orig(outOriginY, index);
    if (!NSThread.isMainThread) return ok;
    UITableView *table = self.tableView;
    if (!table || (!DKGlassFeedHeightActive(table) && !DKVideoFullscreenOn())) return ok;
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

@interface AWEFeedTableViewController (DKFeedSmoothPrefetch)
- (void)prefetchFeedListIfNeeded:(long long)index;
- (void)playVideoOnScrollDidEnd;
@end

%group DKFeedSmoothContinuousScrollHooks
%hook AWEFeedTableViewController

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    UITableView *table = self.tableView;
    if (scrollView && scrollView == table) {
        BOOL smoothOn = DKFeedSmoothScrollActiveForController(self, scrollView);
        DKSyncTableDecelerationMode(table, smoothOn);
        if (smoothOn) {
            DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, YES);
            state.dragStartOffsetY = scrollView.contentOffset.y;
            state.dragStartRow = DKFeedNearestRowForOffsetY(table, state.dragStartOffsetY);
            state.isMultiRowCoast = NO;
        }
    }
    %orig;
}

- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(CGPoint *)targetContentOffset {
    BOOL smoothActive = DKFeedSmoothScrollActiveForController(self, scrollView) && (targetContentOffset != NULL);
    UITableView *table = self.tableView;
    if (smoothActive && table) {
        DKSyncTableDecelerationMode(table, YES);
    }
    CGPoint uiKitNaturalTarget = (targetContentOffset != NULL) ? *targetContentOffset : scrollView.contentOffset;
    %orig(scrollView, velocity, targetContentOffset);
    if (!smoothActive || !table) return;

    NSInteger rowCount = DKFeedRowCount(table);
    if (rowCount <= 0) return;

    DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, YES);
    CGFloat currentY = scrollView.contentOffset.y;
    CGFloat pageH = CGRectGetHeight(table.bounds);
    NSInteger currentNearest = DKFeedNearestRowForOffsetY(table, currentY);
    NSInteger startRow = MAX(0, MIN(rowCount - 1, state.dragStartRow));

    NSInteger targetRow = DKSolveSmoothTargetRow(rowCount, startRow, currentNearest,
                                                 state.dragStartOffsetY, currentY,
                                                 uiKitNaturalTarget.y, velocity.y,
                                                 pageH, table);
    CGFloat targetMinY = 0.0;
    if (!DKFeedGetRowMinY(table, targetRow, &targetMinY)) {
        targetMinY = (CGFloat)targetRow * pageH;
    }
    CGFloat clampedY = DKFeedClampTargetOffsetY(table, targetMinY);
    targetContentOffset->y = clampedY;
    state.coastingTargetY = clampedY;
    state.isMultiRowCoast = (fabs(clampedY - currentY) > pageH * 1.35);

    if (targetRow >= rowCount - 3 && [self respondsToSelector:@selector(prefetchFeedListIfNeeded:)]) {
        [self prefetchFeedListIfNeeded:(long long)targetRow];
    }
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    UITableView *table = self.tableView;
    if (!decelerate && scrollView == table) {
        DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, NO);
        if (state) state.isMultiRowCoast = NO;
    }
    %orig;
    if (!decelerate && DKFeedSmoothScrollActiveForController(self, scrollView) && table) {
        NSInteger nearest = DKFeedNearestRowForOffsetY(table, scrollView.contentOffset.y);
        CGFloat rowMinY = 0.0;
        if (DKFeedGetRowMinY(table, nearest, &rowMinY)) {
            CGFloat alignedY = DKFeedClampTargetOffsetY(table, rowMinY);
            if (fabs(scrollView.contentOffset.y - alignedY) > 1.0) {
                [scrollView setContentOffset:CGPointMake(scrollView.contentOffset.x, alignedY) animated:YES];
            }
        }
    }
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    UITableView *table = self.tableView;
    BOOL wasMultiCoast = NO;
    if (scrollView == table) {
        DKFeedSmoothScrollState *state = DKFeedSmoothStateForTable(table, NO);
        if (state) {
            wasMultiCoast = state.isMultiRowCoast;
            state.isMultiRowCoast = NO;
        }
    }
    %orig;
    if (DKFeedSmoothScrollActiveForController(self, scrollView) && table) {
        NSInteger nearest = DKFeedNearestRowForOffsetY(table, scrollView.contentOffset.y);
        CGFloat rowMinY = 0.0;
        if (DKFeedGetRowMinY(table, nearest, &rowMinY)) {
            CGFloat alignedY = DKFeedClampTargetOffsetY(table, rowMinY);
            if (fabs(scrollView.contentOffset.y - alignedY) > 1.0) {
                [scrollView setContentOffset:CGPointMake(scrollView.contentOffset.x, alignedY) animated:YES];
                return;
            }
        }
        if (wasMultiCoast && [self respondsToSelector:@selector(playVideoOnScrollDidEnd)]) {
            [self playVideoOnScrollDidEnd];
        }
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
            @"解除视频边界单页卡壳限制并启用信息流自然惯性阻尼：轻滑平顺切至下一视频，往上或往下猛划松手可连续顺滑滑过多个视频并自动对齐停稳播放。");
        return DKSettingsOnChange(item, ^{ DKVideoFeedSmoothScrollRefreshTables(); });
    });

    Class controllerClass = NSClassFromString(@"AWEFeedTableViewController");
    if (![controllerClass isSubclassOfClass:UIViewController.class]
        || !class_getInstanceMethod(controllerClass, @selector(tableView))) return;

    // 各入口独立探测：旧版没有智能分页方法时，仍能安装其余路径。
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
