//
//  DKTabBarAppleNative.h
//  DYKiller / Dye
//
//  Apple 原生底栏滚动收缩交互协调器（严格仅使用 iOS 26+ 公开 API）：
//  - UITabBarController.tabBarMinimizeBehavior = UITabBarMinimizeBehaviorOnScrollDown
//  - UIViewController.setContentScrollView:forEdge: (NSDirectionalRectEdgeBottom)
//  严禁任何自研动画、自定义物理、CADisplayLink、手动 transform/frame 模拟或私有 API 强制收缩。
//

#ifndef DKTabBarAppleNative_h
#define DKTabBarAppleNative_h

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 系统是否支持 iOS 26+ UITabBarController.tabBarMinimizeBehavior 公开接口。
BOOL DKTabBarAppleNativeAvailable(void);

/// 当前是否处于「Apple 原生交互」模式且系统支持公开接口。
BOOL DKTabBarAppleNativeActive(void);

/// 同步指定 UITabBarController 的公开 tabBarMinimizeBehavior；
/// 切换离开 Apple 原生交互时自动无损恢复原始值。
void DKTabBarAppleNativeSyncController(UITabBarController *controller);

/// 将实际视频滚动容器通过公开 API setContentScrollView:forEdge: 关联至其所属控制器链。
void DKTabBarAppleNativeAssociateScrollView(UIScrollView *scrollView);

/// 模式切换或页面切换时统一刷新（进入时绑定，离开时完整还原）。
void DKTabBarAppleNativeRefresh(void);

/// 触发托管 iOS 26 UITabBarController 的原生滚动收缩或展开（INS 底栏与悬浮玻璃底栏通用）。
void DKTabBarAppleNativeSetMinimized(BOOL minimized);

/// 只读诊断信息（包含宿主架构与公开 API 生效/限制详情）。
NSString *DKTabBarAppleNativeStatus(void);

#ifdef __cplusplus
}
#endif

#endif /* DKTabBarAppleNative_h */
