//
//  DKInstagramPlayerControlsView.h
//  DYKiller / Dye
//
//  Instagram Reels 风格中央半透明玻璃播放按钮 + 上方独立圆形静音按钮视图。
//  严格解耦播放与静音点击区域，绝不拦截视频其余区域手势。
//

#ifndef DKInstagramPlayerControlsView_h
#define DKInstagramPlayerControlsView_h

#import <UIKit/UIKit.h>

@interface DKInstagramPlayerControlsView : UIView

/// 居中圆形半透明玻璃播放按钮（暂停显示、播放自然缩放淡出隐藏）。
@property (nonatomic, strong, readonly) UIControl *playButton;

/// 上方较小独立圆形静音按钮（独立触摸区、独立动画与触觉反馈）。
@property (nonatomic, strong, readonly) UIControl *muteButton;

@property (nonatomic, assign, readonly) BOOL showingPlayButton;
@property (nonatomic, assign, readonly) BOOL showingMuteButton;
@property (nonatomic, assign, readonly) BOOL mutedState;

@property (nonatomic, copy) void (^onTapPlay)(void);
@property (nonatomic, copy) void (^onTapMute)(void);

/// 更新中心播放按钮与静音按钮显隐及真实静音图标态。
- (void)applyShowPlay:(BOOL)showPlay
             showMute:(BOOL)showMute
                muted:(BOOL)muted
             animated:(BOOL)animated;

/// 指定视觉居中区域（适配竖屏、横屏及非标准比例视频画面）。
- (void)setVideoPresentationRect:(CGRect)rect;

/// 同步当前系统深浅色外观（浅色模式为无底色通透液态玻璃，深色模式为暗色液态玻璃）。
- (void)refreshAppearance;

@end

#endif /* DKInstagramPlayerControlsView_h */
