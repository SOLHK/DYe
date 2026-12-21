//
//  DKSideBarMallDarkTheme.h
//  Dye
//
//  侧边抽屉栏（首页左抽屉 / 个人主页右抽屉 AWELeftSideBarViewController）与
//  商城页（顶栏商城 / 底栏商城 AWEECMallBaseViewController / IESECMallCoreViewController）
//  暗色模式完整适配与浅色无损还原。
//

#ifndef DKSideBarMallDarkTheme_h
#define DKSideBarMallDarkTheme_h

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 全局深浅色外观切换时即时刷新在场的侧边抽屉与商城页。
void DKSideBarMallDarkThemeRefresh(void);

/// 当前窗口是否存在处于暗色模式且在屏可见的商城页或全屏侧边抽屉（供宿主顶层控制器同步亮白状态栏）。
BOOL DKSideBarMallShouldForceLightStatusBarInWindow(UIWindow * _Nullable window);

/// 同步搜索结果页内嵌 Lynx 动态卡片（热点讨论、相关热点、社会榜等）的暗色背景与文字反色。
void DKSideBarMallDarkThemeSyncSearchLynxView(UIView * _Nullable lynxView);

#ifdef __cplusplus
}
#endif

#endif /* DKSideBarMallDarkTheme_h */
