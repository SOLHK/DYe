//
//  DKAudioVisualizer.h
//  DYKiller
//
//  悬浮玻璃底栏的音频可视化。三个位置三选一，两种形态二选一。
//

#ifndef DKAudioVisualizer_h
#define DKAudioVisualizer_h

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 由 DKGlassUpdate 末尾调用（此时胶囊与圆键的几何刚算完）。
/// 不另开 %hook AWENormalModeTabBar：靠 Logos 的 hook 链顺序拿不到已完成布局的几何。
///
/// 每次都重读设置，位置或形态变了即整套重建——设置项因此不需要额外的即时刷新通路。
void DKAudioVisualizerLayout(UIView *douyinBar);

/// 在动态 Dock 逐帧形变提交的同一 CATransaction 内同步可见轮廓几何，零分配、零重建图层。
void DKAudioVisualizerSyncDockPose(UIView *douyinBar, CGRect capsule, CGRect plus,
                                   CGFloat capsuleAlpha, CGFloat plusAlpha);

/// 判断底栏子视图是否为音频可视化宿主层（供原生内容压制白名单识别）。
BOOL DKAudioVisualizerOwnsView(UIView *view);

#ifdef __cplusplus
}
#endif

#endif /* DKAudioVisualizer_h */
