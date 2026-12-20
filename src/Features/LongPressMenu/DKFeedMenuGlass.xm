#import "DKSheetGeometry.h"
//
//  DKFeedMenuGlass.xm
//  长按菜单：作品长按菜单液态玻璃 —— 面板外壳的模糊换成一层 Regular / Clear 玻璃。
//
//  实现：
//   - 面板外壳是 DUX 弹层的 DUXVisualEffectView（20pt 顶圆角、UIBlurEffect）；只处理装着
//     作品长按菜单或弹幕设置的外壳。
//   - 外壳 effect 记下后清空，contentView 最底层挂一块玻璃，满幅的面板底色视图隐藏；原生行的卡片常态底色去掉，
//     与玻璃融为一体，按下态保持原生高亮。
//   - 抖音给弹层与外壳 contentView 设了深色主题偏好；接管时取消偏好、之后的深色偏好也拦下，
//     菜单跟随抖音全局主题：浅色时文字与图标为黑色，深色时为白色。
//   - 玻璃深浅按菜单文字色判定：浅色文字（深色菜单）用深色玻璃。
//   - 抖音主题刷新会给 contentView 里的 effect view 重写一个 Regular 玻璃，玻璃上的 effect 写入一律换回当前材质；
//     外壳后续再写 effect 时也拦下。关闭开关后还原 effect、底色视图与深色偏好，并拿掉玻璃。
//

#import "DouyinHeaders.h"
#import "DKGlassFlexView.h"
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DKLongPressMenu.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const kDKFeedShellClass = @"DUXVisualEffectView";
static const CGFloat kDKFeedShellContinuousRadius = 30.0;


static char kDKShellEffectKey;     // 外壳原 effect（NSNull 表示原本就是 nil）
static char kDKShellGlassKey;      // 外壳上挂的玻璃
static char kDKShellPlateKey;      // 外壳里被隐藏的面板底色视图
static char kDKGlassStateKey;      // 玻璃当前材质「清透|外观」
static char kDKGlassEffectKey;     // 玻璃当前 effect；其它写入换回它
static char kDKThemeFollowKey;     // 目标主题偏好：@(UIUserInterfaceStyleDark / Light)
static char kDKThemeOrigPrefKey;   // 接管前原 awe_hasPreferredTheme
static char kDKThemeOrigOverrideKey; // 接管前原 overrideUserInterfaceStyle
static char kDKShellFloatingManagedKey; // 标记为长按/弹幕外壳，支持悬浮边距与 连续曲率圆角
static char kDKShellFloatingAppliedKey; // 标记外壳当前已被悬浮缩进
static char kDKFeedInkOrigColorKey;     // 暗色文字修正：UILabel 原 textColor
static char kDKFeedInkOrigAttrKey;      // 暗色文字修正：UILabel 原 attributedText
static char kDKFeedInkOrigImageKey;     // 暗色图标修正：UIImageView/UIButton 原图
static char kDKFeedInkOrigTintKey;      // 暗色图标修正：UIImageView/UIButton 原 tintColor
static char kDKFeedInkOrigBtnTitleKey;  // 暗色文字修正：UIButton 原 titleColor
static char kDKFeedInkImgMonoDarkKey;   // UIImage 暗色单色图标判定缓存
static char kDKContentBackgroundKey;
static char kDKCardFillKey;
static char kDKShellCardsKey;
static char kDKSettingsThemeKey;

static NSHashTable<UIVisualEffectView *> *gShells;
static NSHashTable<UIVisualEffectView *> *gManagedShells;
static NSString *gLastStatus = @"未接管";

static BOOL DKFeedGlassEnabled(void) {
    return DKGlassOSAvailable() && DKPrefBool(DKKeyFeedMenuGlass);
}

static BOOL DKFeedFloatingSheetEnabled(void) {
    return DKPrefBool(DKKeyFeedMenuFloatingSheet);
}

static UIVisualEffectView *DKFeedShell(UIView *view) {
    Class cls = NSClassFromString(kDKFeedShellClass);
    for (UIView *current = view.superview; cls && current; current = current.superview) {
        if ([current isKindOfClass:cls]) return (UIVisualEffectView *)current;
    }
    return nil;
}

// 菜单文字色是浅色时菜单是深色外观。
static UIUserInterfaceStyle DKFeedPanelStyle(UIView *view) {
    if (!DKAppearanceFollowsDouyin()) {
        return DKPluginInterfaceStyle(view);
    }
    UITraitCollection *traits = view.traitCollection ?: UITraitCollection.currentTraitCollection;
    Class config = NSClassFromString(@"AWEModernLongPressPanelUIConfig");
    id color = [config respondsToSelector:@selector(itemTitleColor)]
        ? ((id (*)(id, SEL))objc_msgSend)(config, @selector(itemTitleColor)) : nil;
    if ([color isKindOfClass:UIColor.class]) {
        UIColor *resolved = [(UIColor *)color resolvedColorWithTraitCollection:traits];
        CGFloat red = 0, green = 0, blue = 0, alpha = 0;
        if ([resolved getRed:&red green:&green blue:&blue alpha:&alpha]) {
            CGFloat luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722;
            return luminance > 0.5 ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
        }
    }
    UIUserInterfaceStyle style = traits.userInterfaceStyle;
    return style == UIUserInterfaceStyleUnspecified ? UIUserInterfaceStyleDark : style;
}

// 面板底色视图：contentView 里与它等大、没有子视图的普通 UIView（深色主题白 3%，浅色主题不透明浅灰）。
static UIView *DKFeedPlate(UIView *host, UIView *glass) {
    for (UIView *subview in host.subviews) {
        if (subview == glass || subview.subviews.count || ![subview isMemberOfClass:UIView.class]) continue;
        if (CGSizeEqualToSize(subview.bounds.size, host.bounds.size)) return subview;
    }
    return nil;
}

static BOOL DKFeedCanFollowTheme(UIView *view) {
    return [view respondsToSelector:@selector(awe_cancelPreferredTheme)]
        && [view respondsToSelector:@selector(awe_hasPreferredTheme)]
        && [view respondsToSelector:@selector(awe_preferDarkTheme)];
}

static void DKFeedFollowTheme(UIView *view, UIUserInterfaceStyle style) {
    if (!view) return;
    if (!objc_getAssociatedObject(view, &kDKThemeOrigOverrideKey)) {
        objc_setAssociatedObject(view, &kDKThemeOrigOverrideKey, @(view.overrideUserInterfaceStyle), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(view, &kDKThemeFollowKey, @(style), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (view.overrideUserInterfaceStyle != style) {
        view.overrideUserInterfaceStyle = style;
    }
    if (!DKFeedCanFollowTheme(view)) return;
    if (!objc_getAssociatedObject(view, &kDKThemeOrigPrefKey)) {
        objc_setAssociatedObject(view, &kDKThemeOrigPrefKey, @([view awe_hasPreferredTheme]), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (style == UIUserInterfaceStyleDark) {
        if (![view awe_hasPreferredTheme]) [view awe_preferDarkTheme];
    } else {
        if ([view awe_hasPreferredTheme]) [view awe_cancelPreferredTheme];
    }
}

// 恢复接管前已有的深色偏好与 overrideUserInterfaceStyle。
static void DKFeedRestoreTheme(UIView *view) {
    if (!view) return;
    NSNumber *origOverride = objc_getAssociatedObject(view, &kDKThemeOrigOverrideKey);
    if (origOverride) {
        view.overrideUserInterfaceStyle = (UIUserInterfaceStyle)origOverride.integerValue;
        objc_setAssociatedObject(view, &kDKThemeOrigOverrideKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(view, &kDKThemeFollowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSNumber *preferred = objc_getAssociatedObject(view, &kDKThemeOrigPrefKey);
    if (!preferred) return;
    objc_setAssociatedObject(view, &kDKThemeOrigPrefKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (DKFeedCanFollowTheme(view)) {
        if (preferred.boolValue) [view awe_preferDarkTheme];
        else if ([view awe_hasPreferredTheme]) [view awe_cancelPreferredTheme];
    }
}

static BOOL DKFeedColorIsDarkNeutral(UIColor *color, UITraitCollection *traits, CGFloat *outAlpha) {
    if (!color) return NO;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![resolved getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 0;
        if (![resolved getWhite:&w alpha:&a]) return NO;
        r = g = b = w;
    }
    if (outAlpha) *outAlpha = a;
    if (a <= 0.05) return NO;
    CGFloat maxC = MAX(r, MAX(g, b));
    CGFloat minC = MIN(r, MIN(g, b));
    CGFloat chroma = maxC - minC;
    CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    return chroma < 0.16 && lum < 0.55;
}

static BOOL DKFeedImageIsDarkMonochrome(UIImage *image) {
    if (!image) return NO;
    if (image.renderingMode == UIImageRenderingModeAlwaysTemplate) return YES;
    NSNumber *cached = objc_getAssociatedObject(image, &kDKFeedInkImgMonoDarkKey);
    if (cached) return cached.boolValue;
    CGImageRef cg = image.CGImage;
    if (!cg) {
        objc_setAssociatedObject(image, &kDKFeedInkImgMonoDarkKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return NO;
    }
    const int dim = 8;
    uint8_t buf[dim * dim * 4];
    memset(buf, 0, sizeof(buf));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, dim, dim, 8, dim * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return NO;
    CGContextDrawImage(ctx, CGRectMake(0, 0, dim, dim), cg);
    CGContextRelease(ctx);

    int sampled = 0;
    double sumLum = 0.0;
    double maxChroma = 0.0;
    for (int i = 0; i < dim * dim; i++) {
        uint8_t a = buf[i * 4 + 3];
        if (a < 28) continue;
        double r = MIN(1.0, (double)buf[i * 4 + 0] / (double)a);
        double g = MIN(1.0, (double)buf[i * 4 + 1] / (double)a);
        double b = MIN(1.0, (double)buf[i * 4 + 2] / (double)a);
        double c = MAX(r, MAX(g, b)) - MIN(r, MIN(g, b));
        if (c > maxChroma) maxChroma = c;
        sumLum += 0.2126 * r + 0.7152 * g + 0.0722 * b;
        sampled++;
    }
    BOOL isDarkMono = (sampled >= 2 && maxChroma < 0.18 && (sumLum / (double)sampled) < 0.52);
    objc_setAssociatedObject(image, &kDKFeedInkImgMonoDarkKey, @(isDarkMono), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return isDarkMono;
}

static void DKFeedSyncDarkInk(UIView *root, BOOL dark) {
    if (!root) return;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    for (NSUInteger i = 0; i < queue.count && i < 600; ++i) {
        UIView *v = queue[i];
        if ([v isKindOfClass:UISwitch.class] || [v isKindOfClass:UISlider.class]
            || [v isKindOfClass:DKGlassFlexView.class]) {
            continue;
        }
        if ([v isKindOfClass:UILabel.class]) {
            UILabel *lbl = (UILabel *)v;
            if (dark) {
                UITraitCollection *traits = lbl.traitCollection ?: UITraitCollection.currentTraitCollection;
                NSAttributedString *attr = lbl.attributedText;
                if (attr.length > 0) {
                    __block BOOL needsAttrFix = NO;
                    NSMutableAttributedString *mut = [attr mutableCopy];
                    [attr enumerateAttribute:NSForegroundColorAttributeName
                                     inRange:NSMakeRange(0, attr.length)
                                     options:0
                                  usingBlock:^(id val, NSRange range, __unused BOOL *stop) {
                        CGFloat a = 1.0;
                        if ([val isKindOfClass:UIColor.class] && DKFeedColorIsDarkNeutral((UIColor *)val, traits, &a)) {
                            UIColor *white = [UIColor colorWithWhite:1.0 alpha:(a >= 0.85 ? 0.94 : MAX(0.68, a))];
                            [mut addAttribute:NSForegroundColorAttributeName value:white range:range];
                            needsAttrFix = YES;
                        }
                    }];
                    if (needsAttrFix) {
                        if (!objc_getAssociatedObject(lbl, &kDKFeedInkOrigAttrKey)) {
                            objc_setAssociatedObject(lbl, &kDKFeedInkOrigAttrKey, attr, OBJC_ASSOCIATION_COPY_NONATOMIC);
                        }
                        lbl.attributedText = mut;
                    }
                }
                CGFloat a = 1.0;
                if (DKFeedColorIsDarkNeutral(lbl.textColor, traits, &a)) {
                    if (!objc_getAssociatedObject(lbl, &kDKFeedInkOrigColorKey)) {
                        objc_setAssociatedObject(lbl, &kDKFeedInkOrigColorKey, lbl.textColor ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    lbl.textColor = [UIColor colorWithWhite:1.0 alpha:(a >= 0.85 ? 0.94 : MAX(0.68, a))];
                }
            } else {
                NSAttributedString *origAttr = objc_getAssociatedObject(lbl, &kDKFeedInkOrigAttrKey);
                if (origAttr) {
                    lbl.attributedText = origAttr;
                    objc_setAssociatedObject(lbl, &kDKFeedInkOrigAttrKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                id origColor = objc_getAssociatedObject(lbl, &kDKFeedInkOrigColorKey);
                if (origColor) {
                    lbl.textColor = (origColor == NSNull.null) ? nil : (UIColor *)origColor;
                    objc_setAssociatedObject(lbl, &kDKFeedInkOrigColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
            }
        } else if ([v isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)v;
            CGSize sz = iv.bounds.size;
            BOOL isIconSize = (sz.width >= 8.0 && sz.width <= 38.0 && sz.height >= 8.0 && sz.height <= 38.0);
            if (dark) {
                UIImage *img = iv.image;
                if (isIconSize && img && DKFeedImageIsDarkMonochrome(img)) {
                    if (!objc_getAssociatedObject(iv, &kDKFeedInkOrigImageKey)) {
                        objc_setAssociatedObject(iv, &kDKFeedInkOrigImageKey, img, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        objc_setAssociatedObject(iv, &kDKFeedInkOrigTintKey, iv.tintColor ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    if (img.renderingMode != UIImageRenderingModeAlwaysTemplate) {
                        iv.image = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
                    }
                    iv.tintColor = [UIColor colorWithWhite:1.0 alpha:0.92];
                }
            } else {
                UIImage *origImg = objc_getAssociatedObject(iv, &kDKFeedInkOrigImageKey);
                if (origImg) {
                    iv.image = origImg;
                    objc_setAssociatedObject(iv, &kDKFeedInkOrigImageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                id origTint = objc_getAssociatedObject(iv, &kDKFeedInkOrigTintKey);
                if (origTint) {
                    iv.tintColor = (origTint == NSNull.null) ? nil : (UIColor *)origTint;
                    objc_setAssociatedObject(iv, &kDKFeedInkOrigTintKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
            }
        } else if ([v isKindOfClass:UIButton.class]) {
            UIButton *btn = (UIButton *)v;
            if (dark) {
                UIColor *tc = [btn titleColorForState:UIControlStateNormal];
                CGFloat a = 1.0;
                if (DKFeedColorIsDarkNeutral(tc, btn.traitCollection, &a)) {
                    if (!objc_getAssociatedObject(btn, &kDKFeedInkOrigBtnTitleKey)) {
                        objc_setAssociatedObject(btn, &kDKFeedInkOrigBtnTitleKey, tc ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    [btn setTitleColor:[UIColor colorWithWhite:1.0 alpha:(a >= 0.85 ? 0.94 : MAX(0.68, a))]
                              forState:UIControlStateNormal];
                }
            } else {
                id origTC = objc_getAssociatedObject(btn, &kDKFeedInkOrigBtnTitleKey);
                if (origTC) {
                    [btn setTitleColor:(origTC == NSNull.null ? nil : (UIColor *)origTC) forState:UIControlStateNormal];
                    objc_setAssociatedObject(btn, &kDKFeedInkOrigBtnTitleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
            }
        }
        if (v.subviews.count > 0) [queue addObjectsFromArray:v.subviews];
    }
}

static void DKFeedApplyShellCorners(UIVisualEffectView *shell, BOOL floating) {
    if (!shell) return;
    CGFloat radius = floating ? DKSheetRadius(shell.bounds.size.width, shell.bounds.size.height,
        DKSheetSide(shell.superview.bounds.size.width), shell.window.safeAreaInsets.bottom) : kDKFeedShellContinuousRadius;
    CACornerMask mask = floating
        ? (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner)
        : (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    shell.layer.masksToBounds = YES;
    shell.layer.cornerRadius = radius;
    shell.layer.cornerCurve = kCACornerCurveContinuous;
    shell.layer.maskedCorners = mask;

    shell.contentView.layer.masksToBounds = YES;
    shell.contentView.layer.cornerRadius = radius;
    shell.contentView.layer.cornerCurve = kCACornerCurveContinuous;
    shell.contentView.layer.maskedCorners = mask;

    if (@available(iOS 26.0, *)) {
        UICornerRadius *r = [UICornerRadius fixedRadius:radius];
        UICornerRadius *flat = [UICornerRadius fixedRadius:0.0];
        UICornerConfiguration *cfg = floating
            ? [UICornerConfiguration configurationWithUniformRadius:r]
            : [UICornerConfiguration configurationWithUniformTopRadius:r
                                                      bottomLeftRadius:flat
                                                     bottomRightRadius:flat];
        shell.cornerConfiguration = cfg;
        UIVisualEffectView *glass = objc_getAssociatedObject(shell, &kDKShellGlassKey);
        if ([glass isKindOfClass:UIVisualEffectView.class]) {
            glass.layer.cornerRadius = radius;
            glass.layer.cornerCurve = kCACornerCurveContinuous;
            glass.layer.maskedCorners = mask;
            glass.cornerConfiguration = cfg;
        }
    }
    [CATransaction commit];
}

static CGRect DKFeedAdjustedShellFrame(UIVisualEffectView *shell, CGRect rawFrame) {
    if (!shell || !DKFeedFloatingSheetEnabled()) return rawFrame;
    if (!objc_getAssociatedObject(shell, &kDKShellFloatingManagedKey)) return rawFrame;
    UIView *sv = shell.superview;
    if (!sv) return rawFrame;
    CGFloat width = sv.bounds.size.width, height = sv.bounds.size.height;
    if (width < 280 || rawFrame.size.height <= 80) return rawFrame;
    CGFloat side = DKSheetSide(width);
    UIEdgeInsets safe = sv.window.safeAreaInsets;
    CGRect adjusted = rawFrame;
    adjusted.origin.x = CGRectGetMinX(sv.bounds) + side;
    adjusted.size.width = width - 2 * side;
    CGFloat bottom = CGRectGetMaxY(sv.bounds);
    if (fabs(CGRectGetMaxY(rawFrame) - bottom) <= 2.0 && rawFrame.size.height < height - safe.top) {
        adjusted.origin.y = CGRectGetMinY(sv.bounds) + DKMenuRestY(height, rawFrame.size.height, safe.bottom, safe.top);
    }
    return adjusted;
}

static void DKFeedSyncShellGeometry(UIVisualEffectView *shell) {
    if (!shell) return;
    objc_setAssociatedObject(shell, &kDKShellFloatingManagedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [gManagedShells addObject:shell];

    BOOL floating = DKFeedFloatingSheetEnabled();
    UIView *sv = shell.superview;
    if (!sv || sv.bounds.size.width < 280.) return;
    NSValue *native = objc_getAssociatedObject(shell, &kDKShellFloatingAppliedKey);
    if (floating) {
        CGRect raw = native ? native.CGRectValue : shell.frame;
        if (!native || fabs(raw.size.width - sv.bounds.size.width) > 1) raw = shell.frame;
        CGRect want = DKFeedAdjustedShellFrame(shell, raw);
        if (!CGRectEqualToRect(want, shell.frame)) shell.frame = raw;
    } else if (native) {
        objc_setAssociatedObject(shell, &kDKShellFloatingAppliedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        shell.frame = native.CGRectValue;
    }
    DKFeedApplyShellCorners(shell, floating);
}

static BOOL DKFeedInGlassShell(UIView *view) {
    UIVisualEffectView *shell = DKFeedShell(view);
    return shell && objc_getAssociatedObject(shell, &kDKShellGlassKey) != nil;
}

// 只清除行背景中覆盖卡片面积的填充；分隔线、描边和控件内部图层保持原生。
static void DKFeedClearCardFill(UIView *background, UIVisualEffectView *shell) {
    if (!background || CGRectIsEmpty(background.bounds) || !shell || !objc_getAssociatedObject(shell, &kDKShellGlassKey)) return;
    for (CALayer *layer in background.layer.sublayers) {
        if (![layer isKindOfClass:CAShapeLayer.class]) continue;
        CAShapeLayer *shape = (CAShapeLayer *)layer;
        if (!shape.path || !shape.fillColor || CGColorGetAlpha(shape.fillColor) == 0) continue;
        CGSize size = CGPathGetPathBoundingBox(shape.path).size;
        if (size.width < background.bounds.size.width / 2 || size.height < background.bounds.size.height / 2) continue;
        objc_setAssociatedObject(shape, &kDKCardFillKey, [UIColor colorWithCGColor:shape.fillColor], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NSHashTable *cards = objc_getAssociatedObject(shell, &kDKShellCardsKey);
        if (!cards) {
            cards = NSHashTable.weakObjectsHashTable;
            objc_setAssociatedObject(shell, &kDKShellCardsKey, cards, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [cards addObject:shape];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        shape.fillColor = UIColor.clearColor.CGColor;
        [CATransaction commit];
    }
}

static void DKFeedContentBackground(UIView *view, BOOL clear) {
    id original = objc_getAssociatedObject(view, &kDKContentBackgroundKey);
    if (clear) {
        if (!original) objc_setAssociatedObject(view, &kDKContentBackgroundKey, view.backgroundColor ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.backgroundColor = UIColor.clearColor;
    } else if (original) {
        if (view.backgroundColor && CGColorGetAlpha(view.backgroundColor.CGColor) == 0) view.backgroundColor = original == NSNull.null ? nil : original;
        objc_setAssociatedObject(view, &kDKContentBackgroundKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// 卡片在接管前就可能取过底色：对面板里可见的原生行按当前状态重取一次。
static void DKFeedRefreshCards(UIView *root) {
    Class cellClass = NSClassFromString(@"AWELongPressPanelSettingCell");
    if (!root) return;
    UIVisualEffectView *shell = DKFeedShell(root);
    BOOL darkInk = DKFeedGlassEnabled() && shell && objc_getAssociatedObject(shell, &kDKShellGlassKey)
        && (DKFeedPanelStyle(root) == UIUserInterfaceStyleDark);
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    for (NSUInteger cursor = 0; cursor < queue.count; ++cursor) {
        UIView *view = queue[cursor];
        if (![view isKindOfClass:UITableView.class]) {
            [queue addObjectsFromArray:view.subviews];
            continue;
        }
        for (UITableViewCell *cell in ((UITableView *)view).visibleCells) {
            DKFeedClearCardFill(cell.backgroundView, shell);
            if (darkInk) DKFeedSyncDarkInk(cell, YES);
            if (![cell isKindOfClass:cellClass]) continue;
            AWELongPressPanelSettingCell *row = (AWELongPressPanelSettingCell *)cell;
            UIView *card = row.sectionBackgroundView;
            UIColor *color = [row sectionBackgroundColorForHighlighted:row.isHighlighted];
            if ([card isKindOfClass:UIView.class] && color && ![card.backgroundColor isEqual:color]) card.backgroundColor = color;
        }
    }
}

static void DKFeedRestoreShell(UIVisualEffectView *shell) {
    id original = objc_getAssociatedObject(shell, &kDKShellEffectKey);
    if (!original) return;
    DKFeedSyncDarkInk(shell.contentView, NO);
    UIView *glass = objc_getAssociatedObject(shell, &kDKShellGlassKey);
    [glass removeFromSuperview];
    objc_setAssociatedObject(shell, &kDKShellGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(shell, &kDKShellEffectKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSHashTable *cards = objc_getAssociatedObject(shell, &kDKShellCardsKey);
    for (CAShapeLayer *shape in cards) {
        UIColor *fill = objc_getAssociatedObject(shape, &kDKCardFillKey);
        if (shape.fillColor && CGColorGetAlpha(shape.fillColor) == 0) shape.fillColor = fill.CGColor;
        objc_setAssociatedObject(shape, &kDKCardFillKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(shell, &kDKShellCardsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *plate = objc_getAssociatedObject(shell, &kDKShellPlateKey);
    plate.hidden = NO;
    objc_setAssociatedObject(shell, &kDKShellPlateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKFeedRestoreTheme(shell.contentView);
    DKFeedRestoreTheme(shell);
    DKFeedRestoreTheme(shell.superview);
    shell.effect = original == NSNull.null ? nil : original;
    DKFeedRefreshCards(shell.contentView);
    [gShells removeObject:shell];
    gLastStatus = @"已还原";
}

static void DKFeedApplyGlass(UIVisualEffectView *shell, UIView *anchor, BOOL followTheme) API_AVAILABLE(ios(26.0)) {
    UIView *host = shell.contentView;
    if (CGRectGetWidth(host.bounds) < 8.0 || CGRectGetHeight(host.bounds) < 8.0) return;

    if (!objc_getAssociatedObject(shell, &kDKShellEffectKey)) {
        objc_setAssociatedObject(shell, &kDKShellEffectKey, shell.effect ?: (id)NSNull.null,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gShells addObject:shell];
    }
    if (shell.effect) shell.effect = nil;

    BOOL clear = DKPrefBool(DKKeyFeedMenuGlassClear);
    UIUserInterfaceStyle style = DKFeedPanelStyle(anchor);
    DKGlassFlexView *glass = objc_getAssociatedObject(shell, &kDKShellGlassKey);
    BOOL fresh = glass == nil;
    if (fresh) {
        glass = [[DKGlassFlexView alloc] initWithEffect:nil];
        glass.userInteractionEnabled = NO;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        glass.flexSourceView = host;
        objc_setAssociatedObject(shell, &kDKShellGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    DKFeedApplyShellCorners(shell, DKFeedFloatingSheetEnabled());
    if (!CGRectEqualToRect(glass.frame, host.bounds)) glass.frame = host.bounds;
    if (host.subviews.firstObject != glass) [host insertSubview:glass atIndex:0];

    UIView *plate = objc_getAssociatedObject(shell, &kDKShellPlateKey) ?: DKFeedPlate(host, glass);
    if (plate) {
        objc_setAssociatedObject(shell, &kDKShellPlateKey, plate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!plate.hidden) plate.hidden = YES;
    }
    if (followTheme) {
        DKFeedFollowTheme(shell.superview, style);
        DKFeedFollowTheme(shell, style);
        DKFeedFollowTheme(host, style);
        DKFeedFollowTheme(anchor, style);
    }
    DKFeedContentBackground(anchor, YES);
    DKFeedRefreshCards(anchor);
    DKFeedSyncDarkInk(anchor, style == UIUserInterfaceStyleDark);

    UIUserInterfaceStyle override = clear ? UIUserInterfaceStyleUnspecified : style;
    if (glass.overrideUserInterfaceStyle != override) glass.overrideUserInterfaceStyle = override;
    UIGlassEffect *current = [glass.effect isKindOfClass:UIGlassEffect.class] ? (UIGlassEffect *)glass.effect : nil;
    NSString *want = [NSString stringWithFormat:@"%d|%ld", clear, (long)style];
    if (!current || ![objc_getAssociatedObject(glass, &kDKGlassStateKey) isEqualToString:want]) {
        UIGlassEffect *effect = [UIGlassEffect effectWithStyle:clear ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
        effect.tintColor = clear ? DKGlassTintForStyle(style) : nil;
        effect.interactive = YES;
        void (^install)(void) = ^{
            objc_setAssociatedObject(glass, &kDKGlassEffectKey, effect, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            glass.effect = effect;
        };
        if (fresh) [UIView animateWithDuration:0.25 animations:install];
        else install();
        objc_setAssociatedObject(glass, &kDKGlassStateKey, want, OBJC_ASSOCIATION_COPY_NONATOMIC);
    }
    BOOL themed = DKFeedCanFollowTheme(host) && ![host awe_hasPreferredTheme];
    gLastStatus = [NSString stringWithFormat:@"已接管  %@  %@  外壳 %@  底色%@  主题%@", clear ? @"清透" : @"模糊",
                   style == UIUserInterfaceStyleDark ? @"深色" : @"浅色", NSStringFromCGRect(shell.frame),
                   plate ? @"已隐藏" : @"未找到", themed ? @"跟随全局" : @"未跟随"];
}

static void DKFeedSyncGlass(UIViewController *panel) {
    if (!panel.isViewLoaded) return;
    UIVisualEffectView *shell = DKFeedShell(panel.view);
    if (!shell) return;
    DKFeedSyncShellGeometry(shell);
    if (!DKFeedGlassEnabled()) {
        DKFeedContentBackground(panel.view, NO);
        DKFeedRestoreShell(shell);
        return;
    }
    BOOL followTheme = [panel isKindOfClass:NSClassFromString(@"AWEVideoLongPressPanelViewController")];
    if (@available(iOS 26.0, *)) DKFeedApplyGlass(shell, panel.view, followTheme);
}

NSString *DKFeedMenuGlassStatus(void) {
    if (!DKGlassOSAvailable()) return @"系统低于 iOS 26，不安装";
    NSString *setting = !DKPrefBool(DKKeyFeedMenuGlass) ? @"关闭"
                      : (DKPrefBool(DKKeyFeedMenuGlassClear) ? @"清透玻璃" : @"模糊玻璃");
    return [NSString stringWithFormat:@"设置 %@  在场外壳 %lu  %@", setting,
            (unsigned long)gShells.allObjects.count, gLastStatus];
}

%group DKFeedMenuGlassHooks

%hook AWEVideoLongPressPanelViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKFeedSyncGlass(self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    DKFeedSyncGlass(self);
}

%end

%hook AWEDanmakuSettingsPanelViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKFeedSyncGlass(self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    DKFeedSyncGlass(self);
}

%end

%hook AWEDanmakuSettingsPanelView

// 原生标题与行模型在初始化时读取同一个主题，保留原生文字层级和控件颜色。
- (instancetype)initWithDanmakuScene:(unsigned long long)scene config:(AWEDanmakuSettingsPanelConfig *)config delegate:(id)delegate {
    if (DKFeedGlassEnabled()) objc_setAssociatedObject(config, &kDKSettingsThemeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return %orig;
}

- (void)setSectionCornerRadiusAndLines:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    %orig;
    if (DKFeedGlassEnabled()) DKFeedClearCardFill(cell.backgroundView, DKFeedShell(self));
}

%end

%hook AWEDanmakuSettingsPanelConfig

- (unsigned long long)themeColorType {
    if (DKFeedGlassEnabled() && objc_getAssociatedObject(self, &kDKSettingsThemeKey)) {
        return DKFeedPanelStyle(nil) == UIUserInterfaceStyleDark ? 1 : 0;
    }
    return %orig;
}

%end

%hook AWELongPressPanelSettingCell

// 接管中的菜单里，卡片的常态底色去掉；按下态保持原生。
- (UIColor *)sectionBackgroundColorForHighlighted:(BOOL)highlighted {
    UIColor *color = %orig;
    if (highlighted || !DKFeedGlassEnabled() || !DKFeedInGlassShell(self)) return color;
    return UIColor.clearColor;
}

- (void)layoutSubviews {
    %orig;
    if (DKFeedGlassEnabled() && DKFeedInGlassShell(self)) {
        DKFeedSyncDarkInk(self, DKFeedPanelStyle(self) == UIUserInterfaceStyleDark);
    }
}

%end

%hook UIVisualEffectView

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (objc_getAssociatedObject(self, &kDKShellFloatingManagedKey) && DKFeedFloatingSheetEnabled() &&
        !DKSheetHit(point.x, point.y, self.bounds.size.width, self.bounds.size.height, self.layer.cornerRadius)) return NO;
    return %orig;
}

- (void)setFrame:(CGRect)frame {
    if (objc_getAssociatedObject(self, &kDKShellFloatingManagedKey) && DKFeedFloatingSheetEnabled()) {
        NSValue *stored = objc_getAssociatedObject(self, &kDKShellFloatingAppliedKey);
        if (stored && CGRectEqualToRect(frame, self.frame)) frame = stored.CGRectValue;
        else objc_setAssociatedObject(self, &kDKShellFloatingAppliedKey, [NSValue valueWithCGRect:frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        frame = DKFeedAdjustedShellFrame(self, frame);
    }
    %orig(frame);
}

// 玻璃上的其它 effect 写入换回当前材质；接管中的外壳再被写回模糊时，记为新的原 effect，外壳保持无 effect。
- (void)setEffect:(UIVisualEffect *)effect {
    if (DKFeedGlassEnabled()) {
        UIVisualEffect *locked = objc_getAssociatedObject(self, &kDKGlassEffectKey);
        if (locked && effect != locked) {
            %orig(locked);
            return;
        }
        if (effect && objc_getAssociatedObject(self, &kDKShellEffectKey)) {
            objc_setAssociatedObject(self, &kDKShellEffectKey, effect, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            %orig(nil);
            return;
        }
    }
    %orig;
}

%end

%end

%group DKFeedMenuThemeHooks

%hook UIView

// 仅在需要浅色模式时拦截深色偏好；深色模式下允许原生保持深色偏好，确保文字与图标为白色。
- (void)awe_preferDarkTheme {
    NSNumber *targetStyle = objc_getAssociatedObject(self, &kDKThemeFollowKey);
    if (targetStyle && targetStyle.integerValue == UIUserInterfaceStyleLight && DKFeedGlassEnabled()) {
        if ([self awe_hasPreferredTheme]) [self awe_cancelPreferredTheme];
        return;
    }
    %orig;
}

%end

%end

%ctor {
    gShells = [NSHashTable weakObjectsHashTable];
    gManagedShells = [NSHashTable weakObjectsHashTable];
    DKSettingsRegister(DKKeyFeedMenuGlass, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeGlassChoice(DKKeyFeedMenuGlass, DKKeyFeedMenuGlassClear, @"长按菜单液态玻璃", nil);
        return DKSettingsWithInfo(item,
            @"视频与图文长按菜单及弹幕设置的材质：关闭时保持抖音原生样式；模糊玻璃使用系统 Regular；清透玻璃显示更多背后视频细节。"
            @"开启后菜单文字与图标跟随当前深浅色：浅色模式为黑色，深色模式为白色。"
            @"下次打开长按菜单时生效。评论的长按菜单跟随「分享面板液态玻璃」。");
    });
    DKSettingsRegister(DKKeyFeedMenuFloatingSheet, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyFeedMenuFloatingSheet, @"长按菜单悬浮边距",
            @"开启后，长按菜单左右保留与 INS 更多菜单一致的悬浮留白，并采用四角连续曲率大圆角。");
        return DKSettingsOnChange(item, ^{
            for (UIVisualEffectView *shell in gManagedShells.allObjects) {
                DKFeedSyncShellGeometry(shell);
            }
        });
    });
    %init(DKFeedMenuGlassHooks);
    if (DKGlassOSAvailable()
        && [UIView instancesRespondToSelector:@selector(awe_preferDarkTheme)]
        && [UIView instancesRespondToSelector:@selector(awe_cancelPreferredTheme)]
        && [UIView instancesRespondToSelector:@selector(awe_hasPreferredTheme)]) {
        %init(DKFeedMenuThemeHooks);
    }
}
