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

/// 为调试 ZIP 读取跨进程保留的会话与系统崩溃报告。
NSDictionary *DKDebugSessionSnapshot(void);

#ifdef __cplusplus
}
#endif
