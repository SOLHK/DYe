//
//  DKDiagnosticRecorder.h
//  DYKiller / Dye
//
//  全链路无截断诊断记录器：
//  - 网络请求与耗时（NSURLSession / TTHttpTask 指标，敏感凭证脱敏）
//  - 交互动画事件（TikTok / SiriAI / INS 底栏、触控跟手、切栏、面板、视频切速）
//  - 120Hz 逐帧记录（动画/滚动活跃期 + 收尾余量，记录 presentationLayer 实时变换）
//  - 多级卡顿与主线程停顿（minor/moderate/severe/critical 掉帧 + 100ms/250ms/1500ms 卡顿）
//  - 视频播放生命周期与画质状态
//  - HDR / EDR 余量与绑定控件变化时间线
//  - 当前窗口全量控件快照（底栏、顶栏、右侧互动栏、左侧文案、进度条、浮层面板）
//
//  关闭「日志记录」开关后通过 atomic_bool O(1) 短路，零后台开销。
//

#ifndef DKDiagnosticRecorder_h
#define DKDiagnosticRecorder_h

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 开启或关闭全部诊断记录器（随「日志记录」开关实时切换）。
void DKDiagnosticRecorderSetEnabled(BOOL enabled);
BOOL DKDiagnosticRecorderIsEnabled(void);

/// 记录一条交互动画事件（domain 如 "tiktok_dock" / "ins_dock" / "tab_switch" / "sheet" / "video_switch"）。
void DKDiagnosticRecordInteractionEvent(NSString * _Nonnull domain,
                                        NSString * _Nonnull event,
                                        NSDictionary * _Nullable fields);

/// 底栏点按阶段耗时，复用 interaction-animations.jsonl 与诊断刷新时钟。
void DKDiagnosticTabTouch(UITouch * _Nullable touch);
BOOL DKDiagnosticTabBegin(NSString * _Nonnull style, NSInteger target, UITabBarController * _Nullable tabs);
void DKDiagnosticTabNativeCall(BOOL entering);
void DKDiagnosticTabEnd(void);

/// 通知 120Hz 逐帧诊断 DisplayLink 进入活跃窗口（durationSeconds 内逐帧采集，自动休眠）。
void DKDiagnosticPulseFrameTrace(NSTimeInterval durationSeconds, NSString * _Nullable reason);

/// 记录一次 VSync 掉帧/卡顿（来自 DKRefreshRateCoordinator 或逐帧诊断器）。
void DKDiagnosticRecordHitch(double dtMs, double expectedMs, NSString * _Nullable source, NSString * _Nullable context);

/// 记录一次主线程心跳卡顿（来自 DKDebugSession，粒度覆盖 100ms/250ms/1500ms）。
void DKDiagnosticRecordMainThreadStall(double delayMs, BOOL recovered, NSDictionary * _Nullable counters);

/// 记录一条视频播放/画质事件。
void DKDiagnosticRecordVideoEvent(NSString * _Nonnull event, NSString * _Nullable awemeID, NSDictionary * _Nullable fields);

/// 记录一条 HDR 状态或余量变化事件。
void DKDiagnosticRecordHDREvent(NSString * _Nonnull event, NSDictionary * _Nullable fields);

/// 更新最近已知的主线程活跃页面与交互面包屑（允许看门狗队列在主线程卡死时无阻塞读取）。
void DKDiagnosticUpdateLiveBreadcrumb(NSString * _Nullable topVC, NSString * _Nullable action);
NSString * _Nonnull DKDiagnosticLastKnownTopVC(void);

/// 在任意队列（含主线程卡死时的后台看门狗队列）安全拷贝最近诊断尾部快照，不触碰 UIKit。
NSDictionary * _Nonnull DKDiagnosticCopyRecentContextSnapshot(NSUInteger maxLinesPerStream);
uint64_t DKDiagnosticTotalEventSequence(void);

/// 供导出器在打包时拉取完整无截断数据。
NSString * _Nonnull DKDiagnosticNetworkJSONL(void);
NSDictionary * _Nonnull DKDiagnosticNetworkSummary(void);
NSString * _Nonnull DKDiagnosticInteractionJSONL(void);
NSString * _Nonnull DKDiagnosticFrameTraceJSONL(void);
NSString * _Nonnull DKDiagnosticHitchesJSONL(void);
NSDictionary * _Nonnull DKDiagnosticHitchesSummary(void);
NSString * _Nonnull DKDiagnosticVideoJSONL(void);
NSDictionary * _Nonnull DKDiagnosticVideoCurrentSnapshot(UIWindow * _Nullable targetWindow);
NSString * _Nonnull DKDiagnosticHDRTimelineJSONL(void);
NSDictionary * _Nonnull DKDiagnosticControlsSnapshot(UIWindow * _Nullable targetWindow);

/// 从 HDR 模块拉取实时结构化快照（由 DKHDRPlayback.m 实现，无依赖时返回默认空快照）。
NSDictionary * _Nonnull DKHDRDiagnosticSnapshot(void);

#ifdef __cplusplus
}
#endif

#endif /* DKDiagnosticRecorder_h */
