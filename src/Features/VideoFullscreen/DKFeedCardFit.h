//
//  DKFeedCardFit.h
//  DYKiller
//
//  视频全屏下的非视频条目（特殊卡、音乐卡、长文章）：内容按视频表撑高前的高度排版，背景铺满。
//
//  特殊卡收短内容容器，音乐卡收短 Lynx 容器；背景条挂在仍为满高的宿主中。
//
#ifndef DKFeedCardFit_h
#define DKFeedCardFit_h

#import <UIKit/UIKit.h>

typedef NS_ENUM(NSUInteger, DKFeedCardType) {
    DKFeedCardTypeSpecial,
    DKFeedCardTypeMusic,
    DKFeedCardTypeArticle,
    DKFeedCardTypeLynxSpecial,
    DKFeedCardTypeCount
};

#ifdef __cplusplus
extern "C" {
#endif

/// 宿主实际越过当前行原生安全底边的高度；全屏关闭或不在已撑高的视频表中时为 0。
CGFloat DKFeedCardInset(UIView *view);

/// 当前条目超出原生安全底边的高度，包括只开启悬浮玻璃底栏而撑高的首页。
CGFloat DKFeedCardImmersionInset(UIView *view);

/// 收短容器的底边约束；Lynx 特殊卡也支持由 autoresizing 布局的根视图。inset 为 0 时还原。
BOOL DKFeedCardFitContainer(UIView *container, CGFloat inset, DKFeedCardType type);

/// 原生特殊卡面板的底边至少让出 inset；保留原生已有的底部预留，inset 为 0 时还原。
BOOL DKFeedCardFitNativePanel(UIView *panel, CGFloat inset);

/// 当前底边约束是否由本功能接管。
BOOL DKFeedCardContainerIsFitted(UIView *container);

/// 在 host 原内容后方补齐有效背景底边至宿主底部；创建或几何变化时取样，inset 为 0 时移除。
void DKFeedCardSyncBackdrop(UIView *host, CGFloat inset, DKFeedCardType type);

/// 条目内容可能变化后安排背景条取样：合并连续请求，并在稍后补一次，覆盖晚到的图片与 Lynx 渲染。
void DKFeedCardRequestBackdropSample(UIView *host);

/// 模式切换后还原失去沉浸条件的视口及背景。
void DKFeedCardRestore(void);

/// 各类条目的收短与背景条统计，供调试探针使用。
NSString *DKFeedCardStats(void);

#ifdef __cplusplus
}
#endif

#endif /* DKFeedCardFit_h */
