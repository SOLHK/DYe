//
//  DKRefreshRateCoordinator.h
//  DYKiller / Dye
//
//  全局 120Hz（强制高刷）统一刷新率协调器：
//  - 独立于悬浮玻璃底栏与 iOS 26 玻璃能力门；
//  - 协调 CADisplayLink、CALayer 动画、ProMotion Info.plist 作用域读取、宿主降帧入口与 DYe 自有动画；
//  - 严格排除音视频解码/渲染/同步/录制/编码与性能监控链路。
//

#ifndef DKRefreshRateCoordinator_h
#define DKRefreshRateCoordinator_h

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "DKRefreshRatePolicy.h"

#ifdef __cplusplus
extern "C" {
#endif

/// 设备真实屏幕是否支持高于 60Hz（ProMotion 等）。
BOOL DKRefreshRateDeviceSupportsHighRefresh(void);

/// 当前关联屏幕真实硬件最大刷新率（如 60 / 120），仅代表屏幕能力，不代表当前实时渲染帧率。
NSInteger DKRefreshRateHardwareMaxFPS(UIScreen * _Nullable screen);

/// 全局 120Hz 开关当前是否处于生效态（用户开启 && 前台活跃 && 屏幕支持 >60Hz）。
BOOL DKRefreshRateIsActive(void);

/// 统一对账入口：设置变更、备份恢复/撤销/重置、前后台切换、屏幕变化后统一收敛运行时状态。
void DKRefreshRateReconcile(void);

/// 供 DYe 自有动画（Dock、Naloia 点赞、音频可视化）统一配置 CADisplayLink 合法刷新率范围。
/// 会自动登记到弱引用表，在开关或屏幕变化时统一重新对账；关闭全局 120Hz 时保留各自原生高刷策略。
void DKRefreshRateConfigureDisplayLink(CADisplayLink * _Nullable link,
                                       DKRefreshRateClient client,
                                       UIScreen * _Nullable screen);

/// 供 DYe 自有 CoreAnimation 动画配置 120Hz 刷新率范围与高刷门限解锁（兼容关闭全局 120Hz 场景）。
void DKRefreshRateConfigureAnimation(CAAnimation * _Nullable animation, UIScreen * _Nullable screen);

/// 供 DYe 真实 UI 动画回调上报实际帧间隔（与 appRequestLink 严格分口径统计）。
void DKRefreshRateRecordUIAnimationTimestamp(CFTimeInterval timestamp, NSInteger expectedFPS);

/// 供 DYe 真实 UI 动画在暂停/重启时重置时钟基线，避免恢复首帧误计为卡顿。
void DKRefreshRateResetUIAnimationClock(void);

/// 懒格式化多行诊断报告，供调试导出 DKTabBarProbeReport 附带，不产生逐帧日志或浮窗。
NSString * _Nonnull DKRefreshRateDiagnostics(void);

/// 测试专用能力覆盖（0 = 真实硬件屏幕；-1 = 真实前台态）。生产环境保持默认 0 / -1。
void DKRefreshRateSetTestingOverrides(NSInteger hardwareMaxFPS, NSInteger foregroundState);

/// 测试专用：立即执行一次宿主类 ABI 探测与协调（验证延迟加载类场景）。
void DKRefreshRateProbeHostAdaptersNow(void);

#ifdef __cplusplus
}
#endif

#endif /* DKRefreshRateCoordinator_h */
