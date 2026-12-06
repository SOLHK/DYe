//
//  DKInstagramPlayerControls.h
//  DYKiller / Dye
//
//  INS 中央玻璃播放按钮 + 独立静音按钮 + 统一播放器静音状态管理中枢。
//  通过既有 DKSmartCleanRecall / DKSmartPlayback 生命周期事件驱动，零重复播放器 Hook。
//

#ifndef DKInstagramPlayerControls_h
#define DKInstagramPlayerControls_h

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

void DKInsPlayerNotifyPageAppear(UIViewController *interactionVC);
void DKInsPlayerNotifyPageDisappear(UIViewController *interactionVC);
void DKInsPlayerNotifyWorkSwitched(UIViewController *interactionVC, id model);
void DKInsPlayerNotifyPause(UIViewController *interactionVC, id player);
void DKInsPlayerNotifyPlay(UIViewController *interactionVC, id player, BOOL isPlaying);
void DKInsPlayerNotifyReady(UIViewController *interactionVC, id player);
void DKInsPlayerNotifyControllerChanged(UIViewController *playerOrMergeVC, BOOL paused);

/// 供 DKTabBarPagePan / 手势仲裁识别是否为播放/静音控制按钮，防止被 Dock 手势抢占。
BOOL DKInsPlayerControlsOwnsView(UIView *view);

/// 诊断摘要（供调试探针输出真实播放器静音探测与同步状态）。
NSString *DKInstagramPlayerControlsStatus(void);

#ifdef __cplusplus
}
#endif

#endif /* DKInstagramPlayerControls_h */
