#import "DKVideoFullscreen.h"

BOOL DKVideoIsProfileCoverPreview(UIView *view) {
    static Class previewClass;
    static Class bannerClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        previewClass = NSClassFromString(@"AWEProfileVideoPreviewViewController");
        bannerClass = NSClassFromString(@"AWEProfileNormalBannerView");
    });

    for (UIResponder *owner = view.nextResponder; [owner isKindOfClass:UIViewController.class];
         owner = ((UIViewController *)owner).parentViewController) {
        if ([owner isKindOfClass:previewClass]) return YES;
    }

    // 封面装载过程中视图可能先入树，再挂载子控制器。
    for (UIView *ancestor = view.superview; ancestor; ancestor = ancestor.superview) {
        if ([ancestor isKindOfClass:bannerClass]) return YES;
    }
    return NO;
}
