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
};

static inline BOOL DKTabBarCollapseUsesFeedMotion(DKTabBarCollapseSide side) {
    return side == DKTabBarCollapseSideFeed || side == DKTabBarCollapseSideSiriai;
}

#ifdef __cplusplus
extern "C" {
#endif

/// 当前档位。iPad 与低于 iOS 26 的系统恒为关闭。
DKTabBarCollapseSide DKTabBarCollapseCurrentSide(void);

/// 圆键档位在抖音 Tab 控制器的 view 上旁听上下滑。
void DKTabBarCollapseAttach(UIView *view);
void DKTabBarCollapseDetach(void);
void DKTabBarCollapseResetFeedGesture(void);

#ifdef __cplusplus
}
#endif

#endif /* DKTabBarCollapse_h */
