#ifndef DKTabBarPagePan_h
#define DKTabBarPagePan_h

#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, DKTabBarPageTouchRoute) {
    DKTabBarPageTouchRouteIgnore = 0,
    DKTabBarPageTouchRouteNativeFeedTable = 1,
    DKTabBarPageTouchRoutePageScroll = 2,
    DKTabBarPageTouchRoutePageBody = 3,
};

/// Merges native tab selections and the Dock's touch-up shortcut in either delivery order.
@interface DKTabBarTapDelivery : NSObject
@property (nonatomic, weak, readonly) UITabBarItem *pressedItem;
- (void)beginItem:(UITabBarItem *)item;
- (BOOL)finishAtTime:(NSTimeInterval)time;
- (BOOL)consumeNativeItem:(UITabBarItem *)item atTime:(NSTimeInterval)time;
@end

/// 与系统透镜同时识别。仅在同一栏内轻点松手时提前交付，正常滑选仍由 UITabBar 处理。
@interface DKTabBarFastTapRecognizer : UIGestureRecognizer
@property (nonatomic, weak) UIView *platter;
@property (nonatomic, copy) void (^onTap)(UITabBarItem *item);
- (BOOL)consumeNativeSelection:(UITabBarItem *)item;
@end

#ifdef __cplusplus
extern "C" {
#endif

/// 查找视图所属的 UITabBarController。
UITabBarController *DKTabBarControllerForView(UIView *view);

/// 玻璃底栏及其宿主是否真正处于正常窗口内且可见（排除隐藏、透明、侧栏/推页滑出屏幕）。
BOOL DKTabBarHostIsVisibleOnScreen(UIView *host, UIView *bar);

/// 判断 UIScrollView 是否为可驱动底栏动态收缩的纵向页面滚动容器（包含 adjustedContentInset 与短列表）。
BOOL DKTabBarScrollViewIsVerticalCandidate(UIScrollView *scrollView);

/// 对 TabBar 根页上的一次触摸做分流：
/// - 原生根 AWEFeedTableView 交给原生表 pan，避免双触发；
/// - 其他根页（消息、个人主页、商城、双列流等）优先锁定纵向 UIScrollView（含双层嵌套滚动）；
/// - 处于非视频流根页正文区但无纵向 UIScrollView（如 Lynx 自定义容器或空态页）时兜底按正文手势处理；
/// - 推页、弹窗、评论覆盖层、顶栏、底栏、滑块等一律忽略。
DKTabBarPageTouchRoute DKTabBarClassifyPageTouch(
    UITabBarController *tabController,
    UIView *host,
    UIView *bar,
    UIView *plusKey,
    UIView *touchView,
    CGPoint locationInWindow,
    BOOL (^isNativeFeedTable)(UITableView *table),
    UIScrollView * __autoreleasing *outPrimary,
    UIScrollView * __autoreleasing *outOuter);

#ifdef __cplusplus
}
#endif

#endif /* DKTabBarPagePan_h */
