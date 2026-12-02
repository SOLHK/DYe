//
//  DKSmartFeedFilterExecution.h
//  智能内容过滤运行时桥接接口（供设置页刷新与播放完播通知调用）。
//

#ifndef DKSmartFeedFilterExecution_h
#define DKSmartFeedFilterExecution_h

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 配置变化或关闭总开关时立即刷新/撤除在屏隐藏遮罩。
void DKSmartFeedFilterRefreshVisibleViews(void);

/// 供播放循环回调通知作品已完成一次播放，更新本地已观看记录。
void DKSmartFeedNotifyWorkCompleted(id aweme);

#ifdef __cplusplus
}
#endif

#endif /* DKSmartFeedFilterExecution_h */
