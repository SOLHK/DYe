#import "DKTopBarGlassPadSearch.h"
#import "DKViewAdjust.h"
#import <objc/runtime.h>

static char kPadSearchEntranceKey;
static char kPadSearchIconKey;

void DKTopBarGlassUpdatePadSearch(UIView *iconHost, UIView *nativeEntrance, UIColor *ink) {
    UIView *previous = objc_getAssociatedObject(iconHost, &kPadSearchEntranceKey);
    if (previous != nativeEntrance) {
        DKAdjustFade(previous, 1.0, CGSizeZero);
        objc_setAssociatedObject(iconHost, &kPadSearchEntranceKey, nativeEntrance, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    UIImageView *icon = objc_getAssociatedObject(iconHost, &kPadSearchIconKey);
    if (!nativeEntrance) {
        [icon removeFromSuperview];
        objc_setAssociatedObject(iconHost, &kPadSearchIconKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    // alpha 和 hidden 会让原生入口丢失触摸。绘制遮罩保留它的手势与命中。
    DKAdjustFade(nativeEntrance, 0.0, nativeEntrance.bounds.size);
    if (!icon) {
        UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:22.0 weight:UIImageSymbolWeightRegular];
        UIImage *image = [[UIImage systemImageNamed:@"magnifyingglass" withConfiguration:config]
            imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        icon = [[UIImageView alloc] initWithImage:image];
        icon.contentMode = UIViewContentModeScaleAspectFit;
        icon.userInteractionEnabled = NO;
        [iconHost addSubview:icon];
        objc_setAssociatedObject(iconHost, &kPadSearchIconKey, icon, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGRect hostBounds = iconHost.bounds;
    CGFloat size = MIN(CGRectGetWidth(hostBounds), CGRectGetHeight(hostBounds)) * 0.5;
    icon.frame = CGRectMake(CGRectGetMidX(hostBounds) - size * 0.5,
                            CGRectGetMidY(hostBounds) - size * 0.5, size, size);
    icon.tintColor = ink;
}
