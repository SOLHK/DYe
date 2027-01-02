//
//  DKViewAdjust.h
//  DYKiller
//
//  可复位的视图调整：透明度乘系数、transform 叠加、mask 淡出、底色清除，以及元素栈的逐行缩放几何。
//  用关联对象记下基础值与写入值，只还原本模块改过的对象；宿主在下一轮写入的新值成为下一轮的基础值。
//

#ifndef DKViewAdjust_h
#define DKViewAdjust_h

#import <UIKit/UIKit.h>

/// 逐行缩放时各行贴住的水平边。
typedef NS_ENUM(NSInteger, DKStackEdge) {
    DKStackEdgeLeft = 0,
    DKStackEdgeRight = 1,
};

#ifdef __cplusplus
extern "C" {
#endif

/// 两个 transform 在显示精度内是否相同。
BOOL DKAdjustTransformEqual(CGAffineTransform lhs, CGAffineTransform rhs);

/// 不含 transform 的布局 frame（父视图坐标）。
CGRect DKAdjustLayoutFrame(UIView *view);

/// 透明度乘系数（0–1），乘在宿主当前 alpha 上；系数为 1 时还原宿主值。
void DKAdjustAlpha(UIView *view, CGFloat factor);

/// 只改变绘制和命中所见的透明度。布局测量通过 DKAdjustLayoutAlpha 读取这次淡出之前的值。
/// 多 owner 版本将所有活跃 owner 的透明度系数相乘，释放单个 owner 不会提前覆盖其他 owner。
void DKAdjustPresentationAlpha(UIView *view, CGFloat factor);
void DKAdjustPresentationAlphaForOwner(UIView *view, NSString *owner, CGFloat factor);
CGFloat DKAdjustLayoutAlpha(UIView *view);

/// A preset can keep a mixed row in the native layout while removing just a
/// leaf from the visible composition (e.g. the music cover below Share).
void DKAdjustHoldLeafHidden(UIView *view, BOOL hold);
BOOL DKAdjustLeafIsHeldHidden(UIView *view);

/// 标记由 SmartClean 主动收拢占位的独立辅助行；FeedDockTextLayout 不为其保留幽灵占位，
/// 但仍为宿主短暂隐藏或召回中的行保留基准排布。
void DKAdjustSetSmartCollapsed(UIView *view, BOOL collapsed);
BOOL DKAdjustIsSmartCollapsed(UIView *view);

/// 标记由元素栈显隐规则（如关闭「显示听抖音按钮」、播放页精简移除）永久收拢的行，避免保留幽灵占位把控件顶高。
void DKAdjustSetRowRemoved(UIView *view, BOOL removed);
BOOL DKAdjustIsRowRemoved(UIView *view);

/// delta 叠加在宿主当前 transform 之后；delta 为单位矩阵时还原宿主值。
void DKAdjustTransform(UIView *view, CGAffineTransform delta);

/// 姿态独立于宿主、外观和 Dock。传单位矩阵仅清除姿态。
void DKAdjustSetPose(UIView *view, CGAffineTransform pose);
/// 底栏布局、收放重新计算基础矩阵时，若已叠加重力姿态则一并提交并返回 YES。
BOOL DKAdjustApplyPosedGeometry(UIView *view, CGAffineTransform base);
/// 在原生与外观 transform 之后，沿父视图的 Y 轴平移。0 清除 Dock 位移。
void DKAdjustSetDockTranslation(UIView *view, CGFloat translationY);

/// 当前实际生效的 Dock 位移。宿主已覆盖 transform 时返回 0。
CGFloat DKAdjustDockTranslation(UIView *view);

/// 宿主在切页/复用/动画重置元素栈 transform 时，吸收宿主新基线并即时补回已登记的 Dock 位移。
void DKAdjustReassertDockTranslation(UIView *view);

/// 宿主执行临时位移动画（如长按倍速偏移/显隐）前后成对调用：
/// 调用前剥离本模块 Dock 位移，让宿主在纯净原坐标下计算；调用后分离记录宿主临时位移并补回 Dock 位移，
/// 绝不将倍速临时 yOffset 烧入 appearance 基线造成松手后文案永久偏移。
void DKAdjustBeginHostTransformWrite(UIView *view);
void DKAdjustEndHostTransformWrite(UIView *view, BOOL hostReturnedToRest);

/// 整个视图按系数（0–1）淡出：挂半透明 mask，不改 alpha / hidden，命中不受影响。
/// mask 向四周外扩 outset，覆盖超出 bounds 的子视图；系数为 1 时摘掉自己的 mask；宿主自带 mask 时不覆盖。
void DKAdjustFade(UIView *view, CGFloat factor, CGSize outset);

/// 视图上本模块 mask 的系数；没挂或已被宿主替换时返回 1。
CGFloat DKAdjustFadeFactor(UIView *view);

/// 清除或还原底色：宿主再次落色时更新还原基线；还原时若宿主已换成其他颜色，保留宿主的值。
void DKAdjustClearBackground(UIView *view, BOOL clear);

/// 底色当前是否由 DKAdjustClearBackground 接管。
BOOL DKAdjustBackgroundCleared(UIView *view);

/// 元素栈逐行缩放：每行按 scaleForRow 贴 edge 一侧缩放，自下而上累计各行缩掉的高度，上方各行依次收拢。
/// 最底可见行以 contentBottomForRow 返回的内容底边（行坐标）为锚，内容底边保持原位。隐藏行不参与并还原。
void DKAdjustStackRows(UIStackView *stack, DKStackEdge edge,
                       CGFloat (^scaleForRow)(UIView *row),
                       CGFloat (^contentBottomForRow)(UIView *row));

#ifdef __cplusplus
}
#endif

#endif /* DKViewAdjust_h */
