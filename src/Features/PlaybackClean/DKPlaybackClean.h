//
//  DKPlaybackClean.h
//  DYKiller
//
//  播放页精简：播放页元素、文案上方、昵称右侧与文案下方各元素的显示 / 隐藏 / 移除。
//

#ifndef DKPlaybackClean_h
#define DKPlaybackClean_h

#import <UIKit/UIKit.h>

@class AWEElementStackView;

#ifdef __cplusplus
extern "C" {
#endif

/// 元素栈布局前应用：行内容淡出、标签与子视图显隐、行显隐同步。由元素栈的统一布局入口调用。
void DKPlaybackCleanApplyStack(AWEElementStackView *stack);
void DKPlaybackCleanRowDidLayout(UIView *row);
void DKPlaybackCleanRowDidBind(UIView *row);
void DKPlaybackCleanRestoreSmartStack(AWEElementStackView *stack);
void DKPlaybackCleanRestoreStackKeepingBadges(AWEElementStackView *stack, BOOL keepBadges);

/// 行是否由播放页精简移除（整行项为「移除」，或标签行里只剩被移除的内容）。
BOOL DKPlaybackCleanRowRemoved(UIView *row);

/// 设置改变后立即刷新当前页面上的元素栈与全屏观看入口。
void DKPlaybackCleanRefresh(void);
void DKPlaybackInstallPauseTagHooks(void);
void DKPlaybackRecognitionSetPaused(UIViewController *page, BOOL paused);
void DKPlaybackRecognitionDidLayout(UIViewController *page);

/// 输出各项档位与可见元素栈的逐行状态，供调试探针使用。
NSString *DKPlaybackCleanStatus(void);
NSString *DKPlaybackTopicStickerStatus(void);

#ifdef __cplusplus
}
#endif

#endif /* DKPlaybackClean_h */
