//
//  DKVideoFeedTable.h
//  DYKiller
//
//  「视频表被底栏压缩」这一类裁剪源头的对外接口：表查找（供页面修饰层排除这类结构）、
//  撑高原高（供调试探针判断表有没有被撑高），以及 HUD 钉位的命中统计。
//

#ifndef DKVideoFeedTable_h
#define DKVideoFeedTable_h

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 视频表的基类 `AWEFeedDataSafeTableView`；取不到返回 nil。
Class DKVideoFeedTableClass(void);

/// 该视图所在的视频表；不在表内返回 nil。
UIView *DKFeedTableForView(UIView *view);

/// 首页或朋友页当前选中的根视频表。仅在页面归属尚未挂好时允许同一次拖动稍后重查。
BOOL DKVideoFeedTableIsSelectedRoot(UITableView *table, BOOL *waitingForMount);

/// 该表撑高前的高度；没被撑高过返回 nil。
NSNumber *DKVideoFeedTableOriginalHeight(UIView *table);

/// 视频全屏、根页面玻璃底栏，或已按常驻输入栏确定尺寸的搜索详情表。
BOOL DKVideoFeedTableImmersionActive(UIView *table);

/// 只有确认了搜索来源和底栏实际占位且已停止翻页后才为真。
BOOL DKVideoSearchViewportActive(UIView *table);

/// 底栏挂载后按当前行锚点扩展搜索详情的真实视口，保留原生翻页策略。
void DKVideoPrepareSearchViewport(UITableView *table, CGRect barFrame);

/// 是否来自搜索结果，导航初始布局及连滑策略仍归宿主管理。
BOOL DKVideoUsesNativeSearchGeometry(UIView *view, UIViewController *owner);

/// 背景是否需要铺到 Cell 底部；仅开玻璃时必须是已经撑高的根 feed 表。
BOOL DKVideoFeedBackdropActive(UIView *view);

/// 两个开关变化时重排已见的表，保留当前行位置；不再需要沉浸的表恢复原高。
void DKVideoFeedTableRefresh(void);

/// 在详情页的原生行高或分页计算之前准备子表尺寸；未入树时取已加载控制器的高度。
BOOL DKVideoFeedTablePrepareForController(UIViewController *controller, UITableView *table);

/// 提前将交互层根视图钉回原生 HUD 高度（如 873pt），避免离屏预排按 956pt 测量后入屏下坠。
BOOL DKVideoFeedTablePinHUDViewIfNeeded(UIView *view);

/// 信息流连续顺滑模式是否正处于跨多条视频高速惯性飞掠中段（距目标落位 > 1.15 屏）。
BOOL DKVideoFeedSmoothScrollIsCoastingFlyBy(UITableView *table);
/// 同步已见视频表的顺畅连滑阻尼参数。
void DKVideoFeedSmoothScrollRefreshTables(void);

/// 详情页建行与分页前准备、三个行高入口的调用及修正统计。
NSString *DKVideoDetailTableStats(void);

/// iPad 首页建行前的表准备与整页行高修正统计。
NSString *DKVideoPadFeedTableStats(void);

/// 41.1 玻璃底栏独立开启时的首页行高与分页吸附修正统计。
NSString *DKGlassFeedRowHeightStats(void);

/// HUD 钉位与视频表修正的会话累计统计；首页和详情控制器布局分别报告调用与补正次数。
NSString *DKVideoFeedTableStats(void);

#ifdef __cplusplus
}
#endif

#endif /* DKVideoFeedTable_h */
