#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 与现有调试开关同步。
void DKDebugSessionSetEnabled(BOOL enabled);

/// 仅计数，不读取界面、触摸坐标或评论内容。
void DKDebugCountCommentLayout(void);
void DKDebugCountCommentInputWrite(void);
void DKDebugCountCommentBackdropDismiss(void);

/// 为调试 ZIP 读取跨进程保留的会话、划掉后台生命周期轨迹与系统崩溃报告。
NSDictionary *DKDebugSessionSnapshot(void);

/// 读取跨重启持久保留的最近几次划掉后台/异常中断会话的完整诊断尾部快照。
NSDictionary *DKDebugPreviousSessionDiagnosticsSnapshot(void);

/// 读取跨重启持久保留的主线程卡死现场快照（含卡死期间后台抓取的主线程调用栈与面包屑）。
NSArray<NSDictionary *> *DKDebugFreezeSnapshotsHistory(void);

#ifdef __cplusplus
}
#endif
