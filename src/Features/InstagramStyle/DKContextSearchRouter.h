//
//  DKContextSearchRouter.h
//  DYKiller / Dye
//
//  全局上下文搜索路由器：
//   - 根据当前最上层可见控制器、有效子控制器、导航栈、页面业务类型、Modal 与转场状态识别真实上下文
//   - 严格按「页面原生搜索入口 → 业务模块搜索路由 → 全局搜索」三级优先级触发
//   - 严禁模拟屏幕坐标点击，不破坏原页面滚动位置、播放器状态与底栏选中态
//

#ifndef DKContextSearchRouter_h
#define DKContextSearchRouter_h

#import <UIKit/UIKit.h>
#import "DKContextSearchPolicy.h"

#ifdef __cplusplus
extern "C" {
#endif

/// 注册已观测到的原生主页搜索按钮视图（由既有 AWEProfileNavSearchItemController Hook 弱引用登记，零重复 Hook）。
void DKContextSearchRegisterProfileSearchView(UIView *view, BOOL isCurrentUser);

/// 注册已观测到的原生消息页搜索组件（由既有 AWEIMMessageTabSearchComponent Hook 弱引用登记，零重复 Hook）。
void DKContextSearchRegisterMessageSearchComponent(id component);

/// 实时推导当前屏幕最前景有效页面的搜索上下文。
DKSearchPageContext DKContextSearchCurrentContext(void);

/// 触发全局上下文搜索（带防重入、转场保护与返回状态恢复）。
BOOL DKContextSearchTrigger(void);

/// 在搜索页退场时调用，校准原页面滚动位置与 Dock 选中态（绝不误回 Home）。
void DKContextSearchDidDismissSearch(void);

/// 上下文搜索路由器诊断摘要（供调试探针输出）。
NSString *DKContextSearchDiagnostics(void);

#ifdef __cplusplus
}
#endif

#endif /* DKContextSearchRouter_h */
