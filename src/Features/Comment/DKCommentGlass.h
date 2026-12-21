//
//  DKCommentGlass.h
//  DYKiller
//
//  评论区液态玻璃提供槽位状态查询和输入栏覆盖刷新入口。
//  玻璃层挂在槽位的最底层，探针从槽位自己推出来即可。
//

#ifndef DKCommentGlass_h
#define DKCommentGlass_h

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 最近接管的评论面板槽位；从未接管过时为 nil。
UIView *DKCommentGlassCurrentSlot(void);

/// 最近接管的输入框槽位（那枚圆角胶囊）；从未接管过时为 nil。
/// 它的尺寸由抖音在常驻态与回复态之间来回改，探针据此核对玻璃有没有跟上。
UIView *DKCommentGlassCurrentField(void);

/// 最近接管的输入栏容器；从未接管过时为 nil。
/// 整个输入区（底色槽、艾特面板、表情面板）共用挂在它身上的那一块玻璃，与主面板玻璃上下拼接。
/// 探针据此核对主面板有没有正确让位、容器里的不透明底清干净没有。
UIView *DKCommentGlassCurrentInputContainer(void);

/// 在场的输入区小控件栏快照（有评论时是小表情栏，零评论时是发布引导栏；住在
/// UITextEffectsWindow 里），离屏的也在其中，按 window 自行过滤。
/// 它们靠透出输入栏那块玻璃取得同档观感，探针据此核对底色清了没有、玻璃在不在它们背后。
NSArray<UIView *> *DKCommentGlassCurrentEmoticonBars(void);
void DKCommentGlassTrackAccessory(UIView *bar);

/// 本次会话拦下「不透明绘制优化」网关的次数。恒为 0 说明抖音没走这个网关——
/// 那就要靠探针的「残留面板底色」判断面板有没有被刷上底色。
NSUInteger DKCommentGlassRenderOptimizeBlocks(void);

/// 输入栏显隐改变后，按当前实际覆盖重新同步主面板玻璃。
void DKCommentGlassSyncInk(UIView * _Nullable view);
void DKCommentGlassRefreshInputCoverage(UIView *container);

/// 当前输入栏容器是否处于「悬浮发评论框」常驻悬浮胶囊形态（实现位于 DKCommentBottomBar.xm）。
BOOL DKCommentFloatingInputBarActiveForContainer(UIView * _Nullable container);

/// 当前输入栏容器是否处于「悬浮评论输入框」（键盘弹起编辑态圆角悬浮卡片，实现位于 DKCommentBottomBar.xm）。
BOOL DKCommentFloatingEditCardActiveForContainer(UIView * _Nullable container);

/// 返回当前处于详情页直评悬浮编辑态的 CommentInputContainerView（无时返回 nil）。
UIView * _Nullable DKCommentActiveDetailEditContainer(void);

/// 详情页快捷评论的文字和工具栏位于玻璃的同级容器，退出编辑时单独复原。
void DKCommentSyncDetailEditorInk(UIView * _Nullable middle, BOOL dark);

/// 计算「悬浮评论输入框」在 CommentInputContainerView 自身坐标系中的圆角卡片矩形（未激活时返回 CGRectNull）。
CGRect DKCommentFloatingEditCardFrameInContainer(UIView * _Nullable container);

/// 悬浮发评论框开关或编辑态切换时，立即重同步当前在场评论面板玻璃。
void DKCommentGlassRefreshActiveController(void);

/// 指定评论控制器立即同步评论面板与悬浮发评框液态玻璃（避免首次进场 gLastController 尚未登记的空窗口期）。
void DKCommentGlassSyncController(UIViewController * _Nullable controller);

/// 统一同步主面板、内容与玻璃层的连续曲率圆角，全屏恢复满宽。
void DKCommentSyncPanelContinuousTopCorners(UIViewController * _Nullable controller);
BOOL DKCommentSheetSizingInput(UIView *container);
void DKCommentSyncListClipping(UIView *list, UIViewController *controller);
BOOL DKCommentSheetAcceptsPoint(UIView *view, CGPoint point);

/// 评论区液态玻璃当前生效的外观样式；未开启玻璃时返回 UIUserInterfaceStyleUnspecified。
UIUserInterfaceStyle DKCommentGlassEffectiveStyle(void);

/// 评论区液态玻璃当前是否开启并处于暗色外观（供 INS 展开文案头同步反色）。
BOOL DKCommentGlassIsActiveDarkStyle(void);

#ifdef __cplusplus
}
#endif

#endif /* DKCommentGlass_h */
