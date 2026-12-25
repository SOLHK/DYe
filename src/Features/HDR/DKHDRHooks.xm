//
//  DKHDRHooks.xm
//  DYKiller / Dye
//
//  HDR 渲染链路实时同步与位图提升钩子：
//  1. YYTextAsyncLayer setContents:：对已绑定 HDR 的 YYLabel 8-bit 异步位图自动提升为
//     16-bit half-float Extended Linear sRGB（彻底解决原生视频文案 8-bit 截断与 CoreText 黑字问题）；
//  2. AWEFeedProgressSlider：进度条显示/改色时即时重绑 HDR；
//  3. AWEPlayVideoViewController：播放/暂停/HDR 模式切换时即时刷新状态；
//  4. AWECommentContainerViewController：打开与关闭评论区时即时同步 HDR 状态。
//

#import "DKHDRTargets.h"
#import "DKMediaSaveRuntime.h"
#import "DouyinHeaders.h"
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>

@interface YYTextAsyncLayer : CALayer
@end

%group DKHDRYYLayerHooks

%hook YYTextAsyncLayer

- (void)setContents:(id)contents {
    if (contents && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID()) {
        CGImageRef promoted = DKHDRPromoteYYLayerContentsIfBound((CALayer *)self, (__bridge CGImageRef)contents);
        if (promoted) {
            %orig((__bridge id)promoted);
            CGImageRelease(promoted);
            return;
        }
    }
    %orig;
}

%end

%end

%group DKHDRSliderHooks

%hook AWEFeedProgressSlider

- (void)setMinimumTrackTintColor:(UIColor *)color {
    %orig;
    DKHDRRebind();
}

- (void)setAlpha:(CGFloat)alpha {
    CGFloat prev = self.alpha;
    %orig;
    if ((prev <= 0.01 && alpha > 0.01) || (prev > 0.01 && alpha <= 0.01)) {
        DKHDRRebind();
    }
}

%end

%end

%group DKHDRPlayerEnableHDRHooks

%hook AWEPlayVideoViewController

- (void)setEnableHDR:(BOOL)enableHDR {
    %orig;
    DKHDRRebind();
}

%end

%end

%group DKHDRPlayerModeHooks

%hook AWEPlayVideoViewController

- (void)setEnablePlayHDRMode {
    %orig;
    DKHDRRebind();
}

%end

%end

%group DKHDRPlayerStateHooks

%hook AWEPlayVideoViewController

- (void)setPlayState:(long long)playState {
    %orig;
    DKHDRRebind();
}

%end

%end

%group DKHDRCommentHooks

%hook AWECommentContainerViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKHDRRebind();
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    DKHDRRebind();
}

%end

%end

%ctor {
    if (NSClassFromString(@"YYTextAsyncLayer")) {
        %init(DKHDRYYLayerHooks);
    }
    Class sliderCls = NSClassFromString(@"AWEFeedProgressSlider");
    if (sliderCls && DKMediaMethod(sliderCls, @selector(setMinimumTrackTintColor:), "v@")) {
        %init(DKHDRSliderHooks);
    }
    Class playerCls = NSClassFromString(@"AWEPlayVideoViewController");
    if (playerCls) {
        if (DKMediaMethod(playerCls, NSSelectorFromString(@"setEnableHDR:"), "vB")
            || DKMediaMethod(playerCls, NSSelectorFromString(@"setEnableHDR:"), "vc")) {
            %init(DKHDRPlayerEnableHDRHooks);
        }
        if (DKMediaMethod(playerCls, NSSelectorFromString(@"setEnablePlayHDRMode"), "v")) {
            %init(DKHDRPlayerModeHooks);
        }
        if (DKMediaMethod(playerCls, NSSelectorFromString(@"setPlayState:"), "vq")) {
            %init(DKHDRPlayerStateHooks);
        }
    }
    if (NSClassFromString(@"AWECommentContainerViewController")) {
        %init(DKHDRCommentHooks);
    }
}
