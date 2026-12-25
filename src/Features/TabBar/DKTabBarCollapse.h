//
//  DKTabBarCollapse.h
//  DYKiller
//
//  底栏动态收缩：系统圆键和视频流交互共用设置入口。
//

#ifndef DKTabBarCollapse_h
#define DKTabBarCollapse_h

#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, DKTabBarCollapseSide) {
    DKTabBarCollapseSideOff = 0,
    DKTabBarCollapseSideLeft = 1,
    DKTabBarCollapseSideRight = 2,
    DKTabBarCollapseSideCenter = 3,
    DKTabBarCollapseSideFeed = 4,
    DKTabBarCollapseSideSiriai = 5,
    DKTabBarCollapseSideAppleNative = 6,
};

static inline BOOL DKTabBarCollapseUsesFeedMotion(DKTabBarCollapseSide side) {
    return side == DKTabBarCollapseSideFeed || side == DKTabBarCollapseSideSiriai;
}

static inline BOOL DKTabBarCollapseUsesCircleMinimize(DKTabBarCollapseSide side) {
    return side >= DKTabBarCollapseSideLeft && side <= DKTabBarCollapseSideCenter;
}

static inline BOOL DKTabBarCollapseUsesAppleNative(DKTabBarCollapseSide side) {
    return side == DKTabBarCollapseSideAppleNative;
}

static inline BOOL DKTabBarCollapseUsesNativeHostMinimize(DKTabBarCollapseSide side) {
    return DKTabBarCollapseUsesCircleMinimize(side) || DKTabBarCollapseUsesAppleNative(side);
}

#ifdef __cplusplus
extern "C" {
#endif

/// 当前档位。iPad 与低于 iOS 26 的系统恒为关闭。
DKTabBarCollapseSide DKTabBarCollapseCurrentSide(void);

/// 在抖音 Tab 控制器的 view 上旁听上下滑（圆键档位与非视频流根页的 TikTok / Siriai 交互共用）。
void DKTabBarCollapseAttach(UIView *view);
void DKTabBarCollapseDetach(void);
void DKTabBarCollapseResetFeedGesture(void);
BOOL DKTabBarCollapseHasActiveFeedPan(void);
NSString *DKFeedFirstDragStats(void);
/// Feed-body contact can load the glass before UIKit recognizes scrolling.
/// Called after the host receives its unmodified window event.
void DKTabBarCollapseObserveContact(UIWindow *window, NSSet<UITouch *> *windowTouches);

#ifdef __cplusplus
}
#endif

#endif /* DKTabBarCollapse_h */
