//
//  DKProfileSwipeWorks.h
//  DYKiller / Dye
//
//  独立开关「左滑进入主页默认作品页」（默认关闭）：
//   - 仅当用户在视频页通过左滑手势进入他人主页时，在默认 Tab 确定阶段定位至「作品」(profileTabType == 0)
//   - 绝不全局强制修改个人主页默认 Tab，不影响点击头像/昵称/商品链接及用户主动打开商品橱窗
//

#ifndef DKProfileSwipeWorks_h
#define DKProfileSwipeWorks_h

#import <UIKit/UIKit.h>
#import "DKProfileSwipeWorksPolicy.h"

#ifdef __cplusplus
extern "C" {
#endif

/// 由既有 UIWindow -sendEvent: 钩子转发触摸事件，识别根视频流上的左滑进入作者主页手势（零重复窗口 Hook）。
void DKProfileSwipeObserveWindowEvent(UIWindow *window, NSSet<UITouch *> *all);

/// 显式标记非左滑进入来源（头像点击、昵称点击、商品链接、手动切换 Tab）。
void DKProfileSwipeMarkNonSwipeEntry(DKProfileEntrySource source);

/// 供手势仲裁查询：当前触摸是否正处于视频左滑进入作者主页的水平手势过程中。
BOOL DKProfileSwipeIsActiveFeedLeftSwipe(void);

/// 诊断摘要（供调试探针输出）。
NSString *DKProfileSwipeWorksStatus(void);

#ifdef __cplusplus
}
#endif

#endif /* DKProfileSwipeWorks_h */
