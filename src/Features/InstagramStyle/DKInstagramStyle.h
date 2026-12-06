//
//  DKInstagramStyle.h
//  DYKiller / Dye
//
//  Instagram Reels 风格排版（顶栏无框排版、左上角发抖音 + 按钮、顶栏上滑自动隐藏/下滑与横拉显示、
//  右侧 Instagram 线框点赞/评论/收藏/分享图标与可选精简头像音乐）的统一状态与运行时控制接口。
//

#ifndef DKInstagramStyle_h
#define DKInstagramStyle_h

#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, DKFeedStyleMode) {
    DKFeedStyleModeNative = 0,
    DKFeedStyleModeInstagram = 1,
};

#ifdef __cplusplus
extern "C" {
#endif

/// 当前刷视频风格档位：0 原生 / 1 Instagram风。
DKFeedStyleMode DKFeedStyleCurrentMode(void);

/// 是否开启「Instagram风」总开关。
BOOL DKInstagramStyleEnabled(void);

/// 顶部 Instagram 无框排版（去玻璃胶囊/圆钮/选中下划线、居中加粗清晰文字）。
BOOL DKInstagramTopBarLayoutActive(void);

/// 把发抖音按钮从底栏移到左上角（+ 按钮）。
BOOL DKInstagramMovesPublishToTopLeft(void);

/// 隐藏顶栏右上角搜索按钮。
BOOL DKInstagramHidesTopSearch(void);

/// 顶栏上滑切下一个视频自动隐藏、下滑回上一个视频与左右横拉/微横拉显示。
BOOL DKInstagramTopBarAutoHideActive(void);

/// 右侧点赞/评论/收藏/分享改为 1:1 Instagram 风格图标与紧凑数字排版。
BOOL DKInstagramRightIconsActive(void);

/// 精简右侧作者头像与底部听音乐唱片（还原纯图标右侧栏）。
BOOL DKInstagramCleansRightAvatarMusic(void);

#pragma mark - Instagram 顶栏显隐驱动（供视频流手势与横向唤醒调用）

/// Instagram 顶栏是否已挂载于指定窗口且具备响应手势条件。
BOOL DKInstagramTopBarFeedReadyInWindow(UIWindow *window);

/// Instagram 顶栏当前逻辑上是否处于隐藏态。
BOOL DKInstagramTopBarIsHidden(void);

/// Instagram 顶栏当前是否可被左右横拉 / 左右微横拉唤醒显示。
BOOL DKInstagramTopBarCanHorizontalReveal(void);

/// Instagram 顶栏当前呈现的隐藏进度 [0.0 = 完全显示, 1.0 = 完全隐藏]。
CGFloat DKInstagramTopBarCurrentHideProgress(void);

/// 当前挂载中的首页顶栏容器（用于触摸排除判定）。
UIView *DKInstagramTopBarContainerCurrent(void);

/// 视频流纵向或横向拖动期间驱动 Instagram 顶栏跟手显隐。
void DKInstagramTopBarBeginDrag(void);
void DKInstagramTopBarUpdateDragProgress(CGFloat hideProgress);
void DKInstagramTopBarEndDrag(BOOL hidden, CGFloat velocityY, BOOL cancelReturn);
void DKInstagramTopBarSetHidden(BOOL hidden, BOOL animated);
void DKInstagramTopBarReconcileIdle(BOOL hasActivePan);

/// 设置变更后立即同步刷新顶栏、底栏、右侧互动图标与布局（无需重启）。
void DKInstagramStyleRefresh(void);

/// 状态摘要（供调试诊断输出）。
NSString *DKInstagramStyleStatus(void);

#ifdef __cplusplus
}
#endif

#endif /* DKInstagramStyle_h */
