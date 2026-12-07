//
//  DKCommentHeaderClean.h
//  DYKiller
//
//  评论区顶部：业务标签行与评论分页的显示 / 隐藏 / 移除。
//

#ifndef DKCommentHeaderClean_h
#define DKCommentHeaderClean_h

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 输出各项档位、Hook 安装、当前顶部状态与守门计数，供调试探针使用。
NSString *DKCommentHeaderStatus(void);

/// 实时刷新评论区顶部 INS 留白偏移与右上角「放大 / 关闭」按钮显隐状态。
void DKCommentHeaderRefreshChrome(void);

#ifdef __cplusplus
}
#endif

#endif /* DKCommentHeaderClean_h */
