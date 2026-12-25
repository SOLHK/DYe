#import "DKIMServiceProbe.h"
//
//  DKDebugCapture.m
//  DYKiller
//
//  只读地遍历 UIKit/CoreAnimation 安全字段 + 收集本页类，产出 DKDebugExportContext。
//  不递归读任意对象的 ivar 值。
//

#import "DKDebugCapture.h"
#import "DKCommentResponseProbe.h"
#import "DKKeys.h"
#import "DKClassDump.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

@implementation DKDebugExportContext
@end

#pragma mark - 小型格式化工具

static NSString *DKStringFromPointer(const void *pointer) {
    return [NSString stringWithFormat:@"%p", pointer];
}

static NSString *DKClassName(id object) {
    return object ? NSStringFromClass([object class]) : @"";
}

static NSString *DKObjectDesc(id object) {
    if (!object) return @"";
    @try {
        return [object description] ?: @"";
    } @catch (__unused NSException *exception) {
        return @"<description threw>";
    }
}

static NSNumber *DKNum(double value) {
    return @(isfinite(value) ? value : 0);
}

static NSString *DKStringFromColor(UIColor *color) {
    if (!color) return @"";
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([color getRed:&r green:&g blue:&b alpha:&a]) {
        return [NSString stringWithFormat:@"rgba(%.4f, %.4f, %.4f, %.4f)", r, g, b, a];
    }
    return DKObjectDesc(color);
}

static NSDictionary *DKRectDict(CGRect rect) {
    return @{
        @"x": DKNum(rect.origin.x),
        @"y": DKNum(rect.origin.y),
        @"width": DKNum(rect.size.width),
        @"height": DKNum(rect.size.height),
        @"string": NSStringFromCGRect(rect)
    };
}

static NSDictionary *DKPointDict(CGPoint point) {
    return @{ @"x": DKNum(point.x), @"y": DKNum(point.y), @"string": NSStringFromCGPoint(point) };
}

static NSDictionary *DKAffineDict(CGAffineTransform t) {
    return @{
        @"a": DKNum(t.a), @"b": DKNum(t.b), @"c": DKNum(t.c),
        @"d": DKNum(t.d), @"tx": DKNum(t.tx), @"ty": DKNum(t.ty)
    };
}

static NSDictionary *DKTransform3DDict(CATransform3D t) {
    return @{
        @"m11": DKNum(t.m11), @"m12": DKNum(t.m12), @"m13": DKNum(t.m13), @"m14": DKNum(t.m14),
        @"m21": DKNum(t.m21), @"m22": DKNum(t.m22), @"m23": DKNum(t.m23), @"m24": DKNum(t.m24),
        @"m31": DKNum(t.m31), @"m32": DKNum(t.m32), @"m33": DKNum(t.m33), @"m34": DKNum(t.m34),
        @"m41": DKNum(t.m41), @"m42": DKNum(t.m42), @"m43": DKNum(t.m43), @"m44": DKNum(t.m44)
    };
}

#pragma mark - 窗口与控制器工具

static BOOL DKIsDebugWindow(UIWindow *window) {
    NSString *cls = DKClassName(window);
    return [cls hasPrefix:@"DKDebug"] || [cls hasPrefix:@"FLEX"];
}

NSArray<UIWindow *> *DKDebugActiveWindows(void) {
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            if (scene.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                if (!window || DKIsDebugWindow(window)) continue;
                if (window.hidden || window.alpha <= 0.01) continue;
                [windows addObject:window];
            }
        }
    }
    if (windows.count == 0) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        for (UIWindow *window in UIApplication.sharedApplication.windows) {
            if (!window || DKIsDebugWindow(window)) continue;
            if (window.hidden || window.alpha <= 0.01) continue;
            [windows addObject:window];
        }
#pragma clang diagnostic pop
    }
    return windows;
}

UIWindow *DKDebugTargetWindow(void) {
    NSArray<UIWindow *> *windows = DKDebugActiveWindows();
    for (UIWindow *window in windows) if (window.isKeyWindow) return window;
    return windows.firstObject;
}

static UIViewController *DKViewControllerForView(UIView *view) {
    UIResponder *responder = view;
    for (NSUInteger i = 0; responder && i < 80; i++) {
        responder = responder.nextResponder;
        if ([responder isKindOfClass:[UIViewController class]]) return (UIViewController *)responder;
    }
    return nil;
}

static UIViewController *DKTopViewControllerFrom(UIViewController *vc) {
    for (NSUInteger i = 0; vc && i < 80; i++) {
        if (vc.presentedViewController) {
            vc = vc.presentedViewController;
        } else if ([vc isKindOfClass:[UINavigationController class]]) {
            UIViewController *visible = ((UINavigationController *)vc).visibleViewController;
            if (!visible || visible == vc) break;
            vc = visible;
        } else if ([vc isKindOfClass:[UITabBarController class]]) {
            UIViewController *selected = ((UITabBarController *)vc).selectedViewController;
            if (!selected || selected == vc) break;
            vc = selected;
        } else {
            break;
        }
    }
    return vc;
}

UIViewController *DKDebugTopPresenter(UIWindow *window) {
    return DKTopViewControllerFrom(window.rootViewController);
}

#pragma mark - 页面快照

static BOOL DKLayerIsNotable(CALayer *layer) {
    if (!layer) return NO;
    return YES;
}

static NSDictionary *DKLayerInfo(CALayer *layer) {
    if (!layer) return @{};
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithCapacity:20];
    d[@"class"] = DKClassName(layer);
    d[@"address"] = DKStringFromPointer((__bridge const void *)layer);
    d[@"bounds"] = NSStringFromCGRect(layer.bounds);
    d[@"position"] = NSStringFromCGPoint(layer.position);
    d[@"anchorPoint"] = NSStringFromCGPoint(layer.anchorPoint);
    d[@"zPosition"] = DKNum(layer.zPosition);
    d[@"opacity"] = DKNum(layer.opacity);
    d[@"hidden"] = @(layer.hidden);
    d[@"masksToBounds"] = @(layer.masksToBounds);
    d[@"cornerRadius"] = DKNum(layer.cornerRadius);
    d[@"sublayerCount"] = @(layer.sublayers.count);
    if (!CATransform3DIsIdentity(layer.transform)) {
        d[@"transform"] = DKTransform3DDict(layer.transform);
    }
    if (!CATransform3DIsIdentity(layer.sublayerTransform)) {
        d[@"sublayerTransform"] = DKTransform3DDict(layer.sublayerTransform);
    }
    if (layer.mask) {
        d[@"mask"] = @{
            @"class": DKClassName(layer.mask),
            @"address": DKStringFromPointer((__bridge const void *)layer.mask),
            @"bounds": NSStringFromCGRect(layer.mask.bounds)
        };
    }
    NSArray<NSString *> *animKeys = layer.animationKeys;
    if (animKeys.count > 0) {
        d[@"animationKeys"] = animKeys;
    }
    CALayer *pres = layer.presentationLayer;
    if (pres && pres != layer) {
        BOOL diff = !CGRectEqualToRect(pres.bounds, layer.bounds)
            || !CGPointEqualToPoint(pres.position, layer.position)
            || fabs(pres.opacity - layer.opacity) > 0.001f
            || !CATransform3DEqualToTransform(pres.transform, layer.transform);
        if (diff || animKeys.count > 0) {
            NSMutableDictionary *p = [NSMutableDictionary dictionaryWithCapacity:6];
            p[@"bounds"] = NSStringFromCGRect(pres.bounds);
            p[@"position"] = NSStringFromCGPoint(pres.position);
            p[@"opacity"] = DKNum(pres.opacity);
            if (!CATransform3DIsIdentity(pres.transform)) {
                p[@"transform"] = DKTransform3DDict(pres.transform);
            }
            d[@"presentationLayer"] = p;
        }
    }
    if (@available(iOS 26.0, *)) {
        NSString *dyn = layer.preferredDynamicRange;
        if (dyn.length) {
            d[@"preferredDynamicRange"] = dyn;
        }
    }
    return d;
}

static NSMutableDictionary *DKBaseViewInfo(UIView *view, NSUInteger depth) {
    UIViewController *nearestVC = DKViewControllerForView(view);
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithCapacity:32];
    info[@"class"] = DKClassName(view);
    info[@"address"] = DKStringFromPointer((__bridge const void *)view);
    info[@"depth"] = @(depth);
    info[@"frame"] = NSStringFromCGRect(view.frame);
    info[@"bounds"] = NSStringFromCGRect(view.bounds);
    info[@"center"] = NSStringFromCGPoint(view.center);
    info[@"alpha"] = DKNum(view.alpha);
    info[@"hidden"] = @(view.hidden);
    info[@"opaque"] = @(view.opaque);
    info[@"clipsToBounds"] = @(view.clipsToBounds);
    info[@"userInteractionEnabled"] = @(view.userInteractionEnabled);
    info[@"multipleTouchEnabled"] = @(view.multipleTouchEnabled);
    info[@"contentMode"] = @(view.contentMode);
    info[@"tag"] = @(view.tag);
    info[@"autoresizingMask"] = @(view.autoresizingMask);
    info[@"autoresizesSubviews"] = @(view.autoresizesSubviews);
    if (!CGAffineTransformIsIdentity(view.transform)) {
        info[@"transform"] = DKAffineDict(view.transform);
    }
    NSString *bg = DKStringFromColor(view.backgroundColor);
    if (bg.length) info[@"backgroundColor"] = bg;
    NSString *tint = DKStringFromColor(view.tintColor);
    if (tint.length) info[@"tintColor"] = tint;
    if (view.accessibilityIdentifier.length) info[@"accessibilityIdentifier"] = view.accessibilityIdentifier;
    if (view.accessibilityLabel.length) info[@"accessibilityLabel"] = view.accessibilityLabel;
    if (nearestVC) {
        info[@"nearestViewController"] = @{
            @"class": DKClassName(nearestVC),
            @"address": DKStringFromPointer((__bridge const void *)nearestVC)
        };
    }
    info[@"layer"] = DKLayerInfo(view.layer);
    info[@"subviewCount"] = @(view.subviews.count);

    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *label = (UILabel *)view;
        NSMutableDictionary *l = [NSMutableDictionary dictionaryWithCapacity:6];
        if (label.text.length) l[@"text"] = label.text;
        else if (label.attributedText.length) l[@"attributedText"] = label.attributedText.string;
        NSString *tc = DKStringFromColor(label.textColor);
        if (tc.length) l[@"textColor"] = tc;
        if (label.font) l[@"font"] = [NSString stringWithFormat:@"%@ %.1f", label.font.fontName ?: @"", label.font.pointSize];
        l[@"numberOfLines"] = @(label.numberOfLines);
        l[@"textAlignment"] = @(label.textAlignment);
        info[@"label"] = l;
    }
    if ([view isKindOfClass:[UIControl class]]) {
        UIControl *control = (UIControl *)view;
        info[@"control"] = @{
            @"enabled": @(control.enabled),
            @"selected": @(control.selected),
            @"highlighted": @(control.highlighted),
            @"state": @(control.state),
        };
    }
    if ([view isKindOfClass:[UIButton class]]) {
        UIButton *button = (UIButton *)view;
        NSMutableDictionary *b = [NSMutableDictionary dictionaryWithCapacity:5];
        NSString *t = [button titleForState:UIControlStateNormal] ?: button.currentTitle;
        if (t.length) b[@"currentTitle"] = t;
        else if (button.currentAttributedTitle.length) b[@"currentAttributedTitle"] = button.currentAttributedTitle.string;
        b[@"enabled"] = @(button.enabled);
        b[@"selected"] = @(button.selected);
        b[@"highlighted"] = @(button.highlighted);
        info[@"button"] = b;
    }
    if ([view isKindOfClass:[UIImageView class]]) {
        UIImageView *imageView = (UIImageView *)view;
        if (imageView.image) {
            info[@"imageView"] = @{
                @"imageSize": NSStringFromCGSize(imageView.image.size),
                @"renderingMode": @(imageView.image.renderingMode),
            };
        }
    }
    if ([view isKindOfClass:[UIScrollView class]]) {
        UIScrollView *scroll = (UIScrollView *)view;
        info[@"scrollView"] = @{
            @"contentOffset": NSStringFromCGPoint(scroll.contentOffset),
            @"contentSize": NSStringFromCGSize(scroll.contentSize),
            @"contentInset": NSStringFromUIEdgeInsets(scroll.contentInset),
            @"adjustedContentInset": NSStringFromUIEdgeInsets(scroll.adjustedContentInset),
            @"pagingEnabled": @(scroll.pagingEnabled),
            @"scrollEnabled": @(scroll.scrollEnabled),
            @"dragging": @(scroll.dragging),
            @"decelerating": @(scroll.decelerating),
            @"bounces": @(scroll.bounces),
        };
    }
    if ([view isKindOfClass:[UIVisualEffectView class]]) {
        info[@"visualEffectView"] = @{ @"effect": DKObjectDesc(((UIVisualEffectView *)view).effect) };
    }
    if ([view isKindOfClass:[UITabBar class]]) {
        UITabBar *tabBar = (UITabBar *)view;
        NSMutableArray *items = [NSMutableArray arrayWithCapacity:tabBar.items.count];
        for (UITabBarItem *item in tabBar.items) {
            [items addObject:@{
                @"title": item.title ?: @"",
                @"tag": @(item.tag),
                @"badgeValue": item.badgeValue ?: @"",
                @"selected": @(item == tabBar.selectedItem),
            }];
        }
        info[@"tabBar"] = @{
            @"itemCount": @(tabBar.items.count),
            @"selectedIndex": @(tabBar.selectedItem ? [tabBar.items indexOfObject:tabBar.selectedItem] : NSNotFound),
            @"translucent": @(tabBar.translucent),
            @"items": items,
        };
    }
    return info;
}

static void DKCollectClassAndSupers(Class cls, NSMutableDictionary<NSString *, Class> *names);

static NSDictionary *DKViewTreeJSON(UIView *view, NSUInteger depth, NSMutableArray *layers,
                                    NSMutableString *text, NSMutableDictionary<NSString *, Class> *classes) {
    @autoreleasepool {
        NSMutableDictionary *info = DKBaseViewInfo(view, depth);
        if (info[@"layer"]) {
            NSMutableDictionary *layerEntry = [NSMutableDictionary dictionaryWithCapacity:4];
            layerEntry[@"viewClass"] = info[@"class"];
            layerEntry[@"viewAddress"] = info[@"address"];
            if (info[@"nearestViewController"]) layerEntry[@"nearestViewController"] = info[@"nearestViewController"];
            layerEntry[@"layer"] = info[@"layer"];
            [layers addObject:layerEntry];
        }

        NSDictionary *controller = info[@"nearestViewController"];
        for (NSUInteger i = 0; i < depth; i++) [text appendString:@"  "];
        [text appendFormat:@"%@ %@ frame=%@ bounds=%@ vc=%@ %@ hidden=%d alpha=%.3f clips=%d user=%d layer=%@\n",
         info[@"class"], info[@"address"], NSStringFromCGRect(view.frame), NSStringFromCGRect(view.bounds),
         controller[@"class"] ?: @"", controller[@"address"] ?: @"", view.hidden, view.alpha,
         view.clipsToBounds, view.userInteractionEnabled, DKClassName(view.layer)];

        DKCollectClassAndSupers(object_getClass(view), classes);
        DKCollectClassAndSupers(object_getClass(view.layer), classes);
        NSArray<UIView *> *subviews = view.subviews;
        if (subviews.count > 0) {
            NSMutableArray *children = [NSMutableArray arrayWithCapacity:subviews.count];
            for (UIView *subview in subviews) {
                [children addObject:DKViewTreeJSON(subview, depth + 1, layers, text, classes)];
            }
            info[@"children"] = children;
        }
        return info;
    }
}

static NSDictionary *DKWindowJSON(UIWindow *window) {
    return @{
        @"class": DKClassName(window),
        @"address": DKStringFromPointer((__bridge const void *)window),
        @"frame": DKRectDict(window.frame),
        @"bounds": DKRectDict(window.bounds),
        @"windowLevel": DKNum(window.windowLevel),
        @"hidden": @(window.hidden),
        @"alpha": DKNum(window.alpha),
        @"keyWindow": @(window.isKeyWindow),
        @"rootViewController": window.rootViewController ? @{
            @"class": DKClassName(window.rootViewController),
            @"address": DKStringFromPointer((__bridge const void *)window.rootViewController)
        } : @{}
    };
}

static NSArray *DKAncestorChain(UIView *view) {
    NSMutableArray *chain = [NSMutableArray array];
    UIView *v = view;
    for (NSUInteger depth = 0; v && depth < 120; depth++, v = v.superview) {
        [chain addObject:DKBaseViewInfo(v, depth)];
    }
    return chain;
}

static void DKAppendVCText(UIViewController *vc, NSUInteger depth, NSMutableString *out, NSHashTable *seen) {
    if (!vc || [seen containsObject:vc]) return;
    [seen addObject:vc];
    NSMutableString *indent = [NSMutableString string];
    for (NSUInteger i = 0; i < depth; i++) [indent appendString:@"  "];
    BOOL loaded = vc.isViewLoaded;
    UIView *view = loaded ? vc.view : nil;
    [out appendFormat:@"%@%@ %@ viewLoaded=%@ view=%@ %@ frame=%@\n",
     indent,
     DKClassName(vc),
     DKStringFromPointer((__bridge const void *)vc),
     loaded ? @"YES" : @"NO",
     DKClassName(view),
     view ? DKStringFromPointer((__bridge const void *)view) : @"",
     view ? NSStringFromCGRect(view.frame) : @"null"];

    if ([vc isKindOfClass:[UINavigationController class]]) {
        UINavigationController *nav = (UINavigationController *)vc;
        [out appendFormat:@"%@  nav.top=%@ nav.visible=%@\n", indent, DKClassName(nav.topViewController), DKClassName(nav.visibleViewController)];
    }
    if ([vc isKindOfClass:[UITabBarController class]]) {
        UITabBarController *tab = (UITabBarController *)vc;
        [out appendFormat:@"%@  tab.selected=%@\n", indent, DKClassName(tab.selectedViewController)];
    }
    for (UIViewController *child in vc.childViewControllers) DKAppendVCText(child, depth + 1, out, seen);
    if (vc.presentedViewController) {
        [out appendFormat:@"%@  presented:\n", indent];
        DKAppendVCText(vc.presentedViewController, depth + 1, out, seen);
    }
}

// 按 windowLevel 从低到高逐个画，截图才等于用户真正看到的画面。
// 只画 key 窗口会漏掉浮层：抖音的内嵌画中画 AWEDPlayerPiPWindow 在 windowLevel 2000，
// 它铺满全屏时导出截图却一切正常，排查会整整绕一轮。
static BOOL DKImageIsMostlyBlack(UIImage *image) {
    CGImageRef cg = image.CGImage;
    if (!cg) return YES;
    size_t w = CGImageGetWidth(cg);
    size_t h = CGImageGetHeight(cg);
    if (w == 0 || h == 0) return YES;
    const size_t grid = 16;
    uint8_t pixels[grid * grid * 4];
    memset(pixels, 0, sizeof(pixels));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixels, grid, grid, 8, grid * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return NO;
    CGContextDrawImage(ctx, CGRectMake(0, 0, grid, grid), cg);
    CGContextRelease(ctx);
    unsigned long long sum = 0;
    for (size_t i = 0; i < grid * grid; i++) {
        sum += pixels[i * 4] + pixels[i * 4 + 1] + pixels[i * 4 + 2];
    }
    return sum == 0;
}

static UIImage *DKRenderWindows(NSArray<UIWindow *> *windows, CGSize size, CGFloat scale, BOOL afterScreenUpdates, BOOL forceLayerRender) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    format.opaque = YES;
    format.scale = scale;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        for (UIWindow *window in windows) {
            if (forceLayerRender) {
                CALayer *layer = window.layer.presentationLayer ?: window.layer;
                [layer renderInContext:context.CGContext];
            } else {
                BOOL drew = [window drawViewHierarchyInRect:window.bounds afterScreenUpdates:afterScreenUpdates];
                if (!drew) {
                    CALayer *layer = window.layer.presentationLayer ?: window.layer;
                    [layer renderInContext:context.CGContext];
                }
            }
        }
    }];
}

static UIImage *DKScreenshot(UIWindow *targetWindow) {
    if (!targetWindow) return nil;

    NSArray<UIWindow *> *windows =
        [DKDebugActiveWindows() sortedArrayUsingComparator:^NSComparisonResult(UIWindow *a, UIWindow *b) {
            if (a.windowLevel == b.windowLevel) return NSOrderedSame;
            return a.windowLevel < b.windowLevel ? NSOrderedAscending : NSOrderedDescending;
        }];
    if (windows.count == 0) windows = @[ targetWindow ];

    CGSize size = targetWindow.bounds.size;
    if (size.width <= 0.0 || size.height <= 0.0) return nil;
    CGFloat screenScale = targetWindow.traitCollection.displayScale;
    CGFloat scale = MIN(2.0, MAX(1.0, screenScale > 0.0 ? screenScale : 1.0));

    UIImage *shot = DKRenderWindows(windows, size, scale, NO, NO);
    if (DKImageIsMostlyBlack(shot)) {
        UIImage *updated = DKRenderWindows(windows, size, scale, YES, NO);
        if (!DKImageIsMostlyBlack(updated)) return updated;
        UIImage *layered = DKRenderWindows(windows, size, scale, NO, YES);
        if (!DKImageIsMostlyBlack(layered)) return layered;
        return updated ?: shot;
    }
    return shot;
}

#pragma mark - 页面类收集

static BOOL DKClassIsSystemImage(Class cls) {
    const char *image = class_getImageName(cls);
    if (!image) return NO;
    return strncmp(image, "/System/Library/", 16) == 0 || strncmp(image, "/usr/lib/", 9) == 0;
}

// 收集宿主/插件类及其业务继承链：过滤 Apple 系统公开基类（UIView/NSObject/CALayer 等动辄十几 MB 噪声），
// 仅保留直接出现在本页的 UIKit 私有类（如 _UITabBarPlatterView / _UILiquidLensView）及全部抖音/插件类。
static void DKCollectClassAndSupers(Class cls, NSMutableDictionary<NSString *, Class> *names) {
    for (int i = 0; cls && i < 50; i++) {
        if (!DKClassIsSafe(cls)) break;
        NSString *name = NSStringFromClass(cls);
        if (!name.length) break;
        if (names[name]) break;
        if (DKClassIsSystemImage(cls)) {
            if (i == 0 && !DKClassNameIsRuntimeGenerated(name)
                && ([name hasPrefix:@"_UI"] || [name hasPrefix:@"_TtC5UIKit"])) {
                names[name] = cls;
            }
            break;
        }
        if (!DKClassNameIsRuntimeGenerated(name)) names[name] = cls;
        cls = class_getSuperclass(cls);
    }
}

// 递归收集 VC 树（child + presented）里每个 VC 及其已加载 view 的类（含继承链）。
static void DKCollectPageClassesFromVC(UIViewController *vc, NSMutableDictionary<NSString *, Class> *names, NSHashTable *seen) {
    if (!vc || [seen containsObject:vc]) return;
    [seen addObject:vc];
    DKCollectClassAndSupers(object_getClass(vc), names);
    if (vc.isViewLoaded) DKCollectClassAndSupers(object_getClass(vc.view), names);
    for (UIViewController *child in vc.childViewControllers) DKCollectPageClassesFromVC(child, names, seen);
    if (vc.presentedViewController) DKCollectPageClassesFromVC(vc.presentedViewController, names, seen);
}

static NSDictionary *DKDebugMetadata(UIWindow *targetWindow, CGPoint point) {
    return @{
        @"generatedAt": DKObjectDesc(NSDate.date),
        @"pluginName": @"Dye",
        @"dykillerVersion": DK_VERSION,
        @"bundleIdentifier": NSBundle.mainBundle.bundleIdentifier ?: @"",
        @"bundleName": NSBundle.mainBundle.infoDictionary[@"CFBundleName"] ?: @"",
        @"appVersion": NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"",
        @"buildVersion": NSBundle.mainBundle.infoDictionary[(NSString *)kCFBundleVersionKey] ?: @"",
        @"systemName": UIDevice.currentDevice.systemName ?: @"",
        @"systemVersion": UIDevice.currentDevice.systemVersion ?: @"",
        @"deviceModel": UIDevice.currentDevice.model ?: @"",
        @"screenBounds": DKRectDict(UIScreen.mainScreen.bounds),
        @"tapPointInTargetWindow": DKPointDict(point),
        @"targetWindow": targetWindow ? DKWindowJSON(targetWindow) : @{}
    };
}

// 音频专项导出只用得上元信息和截图。整棵 view tree 有几 MB，
// 采到再丢等于让主线程白跑一趟，所以单开这条轻量路径。
DKDebugExportContext *DKDebugCaptureMetadataContext(UIWindow *targetWindow) {
    DKDebugExportContext *context = [DKDebugExportContext new];
    context.metadata = DKDebugMetadata(targetWindow, CGPointZero);
    context.screenshot = DKScreenshot(targetWindow);
    context.sourceView = targetWindow;
    context.presenter = DKDebugTopPresenter(targetWindow);
    return context;
}

DKDebugExportContext *DKDebugCaptureContext(UIWindow *targetWindow, CGPoint point, UIView *selectedView) {
    DKDebugExportContext *context = [DKDebugExportContext new];
    NSArray<UIWindow *> *windows = DKDebugActiveWindows();
    NSMutableArray *windowsJSON = [NSMutableArray array];
    NSMutableArray *treeJSON = [NSMutableArray array];
    NSMutableArray *layersJSON = [NSMutableArray array];
    NSMutableString *treeText = [NSMutableString string];
    NSMutableString *vcText = [NSMutableString string];
    NSHashTable *seenVCs = [NSHashTable weakObjectsHashTable];
    NSMutableDictionary<NSString *, Class> *pageClasses = [NSMutableDictionary dictionary];
    NSHashTable *seenClassVCs = [NSHashTable weakObjectsHashTable];

    for (UIWindow *window in windows) {
        [windowsJSON addObject:DKWindowJSON(window)];
        [treeJSON addObject:DKViewTreeJSON(window, 0, layersJSON, treeText, pageClasses)];
        DKCollectPageClassesFromVC(window.rootViewController, pageClasses, seenClassVCs);
        if (window.rootViewController) {
            [vcText appendFormat:@"Window %@ %@\n", DKClassName(window), DKStringFromPointer((__bridge const void *)window)];
            DKAppendVCText(window.rootViewController, 1, vcText, seenVCs);
        }
    }

    UIViewController *nearestVC = DKViewControllerForView(selectedView);
    NSDictionary *selected = @{
        @"tapPointInWindow": DKPointDict(point),
        @"hitView": DKBaseViewInfo(selectedView ?: targetWindow, 0),
        @"nearestViewController": nearestVC ? @{
            @"class": DKClassName(nearestVC),
            @"address": DKStringFromPointer((__bridge const void *)nearestVC)
        } : @{},
        @"ancestorChain": selectedView ? DKAncestorChain(selectedView) : @[]
    };

    NSString *summary = [NSString stringWithFormat:
                         @"Hit: %@ %@\nFrame: %@\nBounds: %@\nNearest VC: %@ %@\nWindows: %lu\nSubviews: %lu",
                         DKClassName(selectedView),
                         DKStringFromPointer((__bridge const void *)selectedView),
                         selectedView ? NSStringFromCGRect(selectedView.frame) : @"",
                         selectedView ? NSStringFromCGRect(selectedView.bounds) : @"",
                         nearestVC ? DKClassName(nearestVC) : @"",
                         nearestVC ? DKStringFromPointer((__bridge const void *)nearestVC) : @"",
                         (unsigned long)windows.count,
                         (unsigned long)selectedView.subviews.count];

    context.metadata = DKDebugMetadata(targetWindow, point);
    context.windowsJSON = windowsJSON;
    context.viewTreeJSON = treeJSON;
    context.viewTreeText = treeText;
    context.selectedViewJSON = selected;
    context.viewControllersText = vcText;
    context.layersJSON = layersJSON;
    context.screenshot = DKScreenshot(targetWindow);
    context.summary = summary;
    context.pageClasses = pageClasses;
#if DK_ENABLE_DIAGNOSTICS
    context.commentResponse = DKCommentProbeSnapshot(targetWindow);
    context.imService = DKIMServiceSnapshot();
#endif
    context.sourceView = targetWindow;
    context.presenter = DKDebugTopPresenter(targetWindow);
    return context;
}
