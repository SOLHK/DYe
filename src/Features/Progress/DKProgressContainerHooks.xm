//
//  DKProgressContainerHooks.xm
//  DYKiller
//
//  进度条容器 AWEDPlayerProgressContainerView 的统一布局入口：播放控件定位、显示视频时长与进度条上移共用一处
//  layoutSubviews。新增作用于进度条容器布局的功能在这里追加一行。
//

#import "DouyinHeaders.h"
#import "DKProgressOffset.h"
#import "DKProgressTime.h"
#import "DKPlaybackOverlay.h"
#import "DKVideoFullscreen.h"

%hook AWEDPlayerProgressContainerView

- (void)setFrame:(CGRect)frame {
    frame.origin.y -= DKProgressHUDOverflow(self, CGRectGetMaxY(frame));
    %orig(frame);
}

- (void)setCenter:(CGPoint)center {
    CGFloat bottom = center.y + (1 - self.layer.anchorPoint.y) * CGRectGetHeight(self.bounds);
    center.y -= DKProgressHUDOverflow(self, bottom);
    %orig(center);
}

- (void)setBounds:(CGRect)bounds {
    %orig(bounds);
    CGFloat bottom = self.center.y + (1.0 - self.layer.anchorPoint.y) * CGRectGetHeight(self.bounds);
    CGFloat overflow = DKProgressHUDOverflow(self, bottom);
    if (overflow > 0.0) {
        self.center = CGPointMake(self.center.x, self.center.y - overflow);
    }
}

- (void)didMoveToWindow {
    %orig;
    DKProgressOffsetLayoutContainer(self);
}

- (void)layoutSubviews {
    %orig;
    CGFloat overflow = DKProgressHUDOverflow(self, CGRectGetMaxY(self.frame));
    if (overflow > 0.0) {
        [UIView performWithoutAnimation:^{
            self.center = CGPointMake(self.center.x, self.center.y - overflow);
        }];
    }
    DKPlaybackOverlayLayoutProgress(self);
    DKProgressUnderlineLayoutPureContainer(self);
    DKProgressTimeLayoutContainer(self);
    DKProgressOffsetLayoutContainer(self);
}

%end
