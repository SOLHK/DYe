// 悬浮玻璃底栏单独开启时，让推荐流的整页行高与已延伸的表高一致。
// 不改原生底部预留 getter：表撑高前的原高仍供 HUD 定位与关闭恢复使用。

#import "DouyinHeaders.h"
#import "DKVideoFeedTable.h"
#import "DKVideoFullscreen.h"
#import "DKFeedImmersionGeometry.h"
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
         "分页=%@ 跑=%lu 表准备=%lu 修正=%lu",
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
        (unsigned long)gDKGlassFeedSnapStats.changes];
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

%ctor {
    Class controllerClass = NSClassFromString(@"AWEFeedTableViewController");
    if (![controllerClass isSubclassOfClass:UIViewController.class]
        || !class_getInstanceMethod(controllerClass, @selector(tableView))) return;

    // 各入口独立探测：旧版没有智能分页方法时，仍能安装其余两条路径。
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
}
