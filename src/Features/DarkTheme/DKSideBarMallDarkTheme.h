//
//  DKSideBarMallDarkTheme.h
//  Dye
//
//  侧栏、设置、个人子页与搜索卡片的深色模式适配。
//

#ifndef DKSideBarMallDarkTheme_h
#define DKSideBarMallDarkTheme_h

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 全局深浅色外观切换时即时刷新在场的侧栏、设置与个人子页。
void DKSideBarMallDarkThemeRefresh(void);

/// 当前窗口是否存在处于暗色模式且在屏可见的全屏侧边抽屉、设置或消息子页（供宿主顶层控制器同步亮白状态栏）。
BOOL DKSideBarMallShouldForceLightStatusBarInWindow(UIWindow * _Nullable window);

/// 同步搜索结果页内嵌 Lynx 动态卡片（热点讨论、相关热点、社会榜等）的暗色背景与文字反色。
void DKSideBarMallDarkThemeSyncSearchLynxView(UIView * _Nullable lynxView);

#ifdef __cplusplus
}
#endif

#endif /* DKSideBarMallDarkTheme_h */
