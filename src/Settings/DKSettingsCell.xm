//
//  DKSettingsCell.xm
//  设置行的 ⓘ：带说明文案的 DYKiller 项在标题文字末尾挂一个按钮，点开说明气泡。
//  按钮挂在 contentView 上：卡片样式下标题在 containerView 里，灰显时抖音调暗的是那一层，
//  ⓘ 不随之变暗；行未被 disableCell，灰显时按钮仍可点。
//  破坏性项：标题由项上的 titleColor 着红色；图标在抖音配色之后换成红色版本。
//

#import "DKSettingsInternal.h"
#import "DKSettingsLayout.h"
#import <objc/runtime.h>

static char kDKInfoButtonKey;
static char kDKTintedIconKey;   // 已换成红色版本的图标，避免重复着色
static char kDKIconTileKey;     // 2.0.7：iOS 设置式彩色圆角图标底块
static char kDKTileGlyphKey;    // 已换成白色字形的图标（挂在 iconView 上）
static char kDKWhiteGlyphCacheKey; // 原图标 → 白色字形缓存（挂在原 UIImage 上）

static const CGFloat kDKInfoHitSide = 28.0;
// 热区比图标宽，左缘往回收，图标与标题文字间距约 4pt。
static const CGFloat kDKInfoLeading = -2.0;

@interface AWESettingsTableViewCell (DKInfo)
- (void)dk_infoTapped:(UIButton *)sender;
@end

static NSString *DKCellInfo(AWESettingsTableViewCell *cell) {
    AWESettingItemModel *item = [cell respondsToSelector:@selector(itemModel)] ? cell.itemModel : nil;
    return DKSettingsIsOwnItem(item) ? DKSettingsItemInfo(item) : nil;
}

// 只给有说明的行建按钮；复用到抖音自己的行时按钮留着但隐藏。
static UIButton *DKInfoButton(AWESettingsTableViewCell *cell, BOOL create) {
    UIButton *button = objc_getAssociatedObject(cell, &kDKInfoButtonKey);
    if (button || !create) return button;
    button = [UIButton buttonWithType:UIButtonTypeCustom];
    UIImageSymbolConfiguration *config =
        [UIImageSymbolConfiguration configurationWithPointSize:14.0 weight:UIImageSymbolWeightRegular];
    [button setImage:[UIImage systemImageNamed:@"info.circle" withConfiguration:config]
            forState:UIControlStateNormal];
    button.accessibilityLabel = @"说明";
    [button addTarget:cell action:@selector(dk_infoTapped:) forControlEvents:UIControlEventTouchUpInside];
    objc_setAssociatedObject(cell, &kDKInfoButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return button;
}

static void DKInfoButtonLayout(AWESettingsTableViewCell *cell) {
    NSString *info = DKCellInfo(cell);
    UILabel *title = [cell respondsToSelector:@selector(titleLabel)] ? cell.titleLabel : nil;
    UIButton *button = DKInfoButton(cell, info && title);
    if (!button) return;

    BOOL visible = info && title.superview && !title.hidden && title.text.length;
    button.hidden = !visible;
    if (!visible) return;

    UIView *host = cell.contentView;
    if (button.superview != host) [host addSubview:button];
    else if (host.subviews.lastObject != button) [host bringSubviewToFront:button];

    CGRect titleRect = [title convertRect:title.bounds toView:host];
    CGSize fit = [title sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGRectGetHeight(titleRect))];
    CGFloat textWidth = MIN(ceil(fit.width), CGRectGetWidth(titleRect));
    button.tintColor = [title.textColor colorWithAlphaComponent:0.45];
    button.frame = CGRectMake(CGRectGetMinX(titleRect) + textWidth + kDKInfoLeading,
                              CGRectGetMidY(titleRect) - kDKInfoHitSide / 2.0,
                              kDKInfoHitSide, kDKInfoHitSide);
}

// 用图标的 alpha 作蒙版填红色；抖音换了图标后按新图标重新着色。
static void DKDestructiveIconLayout(AWESettingsTableViewCell *cell) {
    AWESettingItemModel *item = [cell respondsToSelector:@selector(itemModel)] ? cell.itemModel : nil;
    if (!DKSettingsIsOwnItem(item) || !DKSettingsItemIsDestructive(item)) return;
    UIImageView *iconView = [cell respondsToSelector:@selector(iconImageView)] ? cell.iconImageView : nil;
    UIImage *icon = iconView.image;
    if (!icon || objc_getAssociatedObject(iconView, &kDKTintedIconKey) == icon) return;

    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat formatForTraitCollection:icon.traitCollection];
    format.scale = icon.scale;
    format.opaque = NO;
    CGRect bounds = (CGRect){ CGPointZero, icon.size };
    UIImage *red = [[[UIGraphicsImageRenderer alloc] initWithSize:icon.size format:format]
        imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [icon drawInRect:bounds];
            [UIColor.systemRedColor setFill];
            UIRectFillUsingBlendMode(bounds, kCGBlendModeSourceIn);
        }];
    red = [red imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    iconView.image = red;
    objc_setAssociatedObject(iconView, &kDKTintedIconKey, red, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#pragma mark - Dye 星芒与分类图标

// 深蓝到紫罗兰的星空，三颗曲边星芒按 48pt 画布绘制，缩至原生设置行依然清楚。
UIImage *DKSettingsStarIcon(void) {
    static UIImage *icon;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(48, 48)];
        icon = [[renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            CGContextRef ctx = context.CGContext;
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 48, 48) cornerRadius:13] addClip];
            CGFloat stops[] = {0.13, 0.15, 0.46, 1, 0.32, 0.29, 0.88, 1, 0.55, 0.50, 1, 1};
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            CGGradientRef gradient = CGGradientCreateWithColorComponents(space, stops, NULL, 3);
            CGContextDrawLinearGradient(ctx, gradient, CGPointMake(0, 0), CGPointMake(48, 48), 0);
            CGGradientRelease(gradient);
            CGColorSpaceRelease(space);
            void (^star)(CGFloat, CGFloat, CGFloat, UIColor *) = ^(CGFloat x, CGFloat y, CGFloat r, UIColor *color) {
                CGContextSaveGState(ctx);
                CGContextTranslateCTM(ctx, x, y);
                CGContextScaleCTM(ctx, r * 0.90, r);
                CGContextMoveToPoint(ctx, 0, -1);
                for (int i = 0; i < 4; i++) {
                    CGContextAddCurveToPoint(ctx, 0.16, -0.26, 0.26, -0.16, 1, 0);
                    CGContextRotateCTM(ctx, M_PI_2);
                }
                [color setFill];
                CGContextFillPath(ctx);
                CGContextRestoreGState(ctx);
            };
            star(20, 26, 17, UIColor.whiteColor);
            star(34, 13, 7, [UIColor colorWithRed:0.68 green:0.96 blue:1 alpha:1]);
            star(35, 34, 4.5, UIColor.whiteColor);
        }] imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    });
    return icon;
}

// 同一页面内沿用入口的色系。
static UIColor *DKCategoryTint(NSInteger index) {
    static NSArray<UIColor *> *palette;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        uint32_t hexes[] = {
            0x5954CF, 0x147F80, 0x3B6BB3, 0x7A55BB, 0xB25563, 0x416687,
            0x5651C7, 0x694FC0, 0x4360B4, 0x3E6EAE, 0x426996,
            0x147F80, 0x247477, 0x187882, 0x55627D, 0x55627D, 0x5651C7, 0x55627D,
        };
        NSMutableArray<UIColor *> *colors = [NSMutableArray array];
        for (size_t i = 0; i < sizeof(hexes) / sizeof(hexes[0]); i++) {
            uint32_t hex = hexes[i];
            [colors addObject:[UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0 green:((hex >> 8) & 0xFF) / 255.0
                                               blue:(hex & 0xFF) / 255.0 alpha:1.0]];
        }
        palette = [colors copy];
    });
    if (index < 0) return palette[10];
    return palette[(NSUInteger)index % palette.count];
}

// 原图标的 alpha 当蒙版填白色；按原 UIImage 缓存，抖音每次重配色都不会重复绘制。
static UIImage *DKWhiteGlyph(UIImage *icon) {
    if (!icon) return nil;
    UIImage *cached = objc_getAssociatedObject(icon, &kDKWhiteGlyphCacheKey);
    if (cached) return cached;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat formatForTraitCollection:icon.traitCollection];
    format.scale = icon.scale;
    format.opaque = NO;
    CGRect bounds = (CGRect){ CGPointZero, icon.size };
    UIImage *white = [[[UIGraphicsImageRenderer alloc] initWithSize:icon.size format:format]
        imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
            [icon drawInRect:bounds];
            [UIColor.whiteColor setFill];
            UIRectFillUsingBlendMode(bounds, kCGBlendModeSourceIn);
        }];
    white = [white imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    objc_setAssociatedObject(icon, &kDKWhiteGlyphCacheKey, white, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(white, &kDKWhiteGlyphCacheKey, white, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return white;
}

// 返回是否已按底块样式处理；未处理（非本插件行、没有图标）时由调用方走旧的红色图标逻辑。
static BOOL DKIconTileLayout(AWESettingsTableViewCell *cell) {
    UIView *tile = objc_getAssociatedObject(cell, &kDKIconTileKey);
    AWESettingItemModel *item = [cell respondsToSelector:@selector(itemModel)] ? cell.itemModel : nil;
    UIImageView *iconView = [cell respondsToSelector:@selector(iconImageView)] ? cell.iconImageView : nil;
    BOOL eligible = DKSettingsIsOwnItem(item) && iconView.superview && !iconView.hidden && iconView.image
        && CGRectGetWidth(iconView.bounds) > 4.0 && CGRectGetHeight(iconView.bounds) > 4.0;
    if (!eligible) {
        if (tile && !tile.hidden) tile.hidden = YES;
        return NO;
    }

    if (!tile) {
        tile = [[UIView alloc] init];
        tile.userInteractionEnabled = NO;
        tile.layer.cornerRadius = 7.5;
        if (@available(iOS 13.0, *)) tile.layer.cornerCurve = kCACornerCurveContinuous;
        objc_setAssociatedObject(cell, &kDKIconTileKey, tile, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *host = iconView.superview;
    if (tile.superview != host) {
        [host insertSubview:tile belowSubview:iconView];
    } else {
        NSUInteger tileIndex = [host.subviews indexOfObjectIdenticalTo:tile];
        NSUInteger iconIndex = [host.subviews indexOfObjectIdenticalTo:iconView];
        if (tileIndex != NSNotFound && iconIndex != NSNotFound && tileIndex > iconIndex) {
            [host insertSubview:tile belowSubview:iconView];
        }
    }

    BOOL destructive = DKSettingsItemIsDestructive(item);
    UIColor *color = destructive ? UIColor.systemRedColor : DKCategoryTint(DKSettingsLayoutCategoryIndex(item.identifier));
    if (![tile.backgroundColor isEqual:color]) tile.backgroundColor = color;

    CGFloat side = MAX(29.0, MIN(32.0, MAX(CGRectGetWidth(iconView.bounds), CGRectGetHeight(iconView.bounds)) + 9.0));
    CGRect frame = CGRectMake(iconView.center.x - side * 0.5, iconView.center.y - side * 0.5, side, side);
    if (!CGRectEqualToRect(tile.frame, frame)) tile.frame = frame;
    tile.alpha = item.isEnable ? 1.0 : 0.45;
    if (tile.hidden) tile.hidden = NO;

    UIImage *current = iconView.image;
    if (objc_getAssociatedObject(iconView, &kDKTileGlyphKey) != current) {
        UIImage *white = DKWhiteGlyph(current);
        if (white) {
            iconView.image = white;
            objc_setAssociatedObject(iconView, &kDKTileGlyphKey, white, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    return YES;
}

static void DKIconAppearanceLayout(AWESettingsTableViewCell *cell) {
    static char nativeIconKey;
    AWESettingItemModel *item = [cell respondsToSelector:@selector(itemModel)] ? cell.itemModel : nil;
    UIImageView *image = [cell respondsToSelector:@selector(iconImageView)] ? cell.iconImageView : nil;
    if ([item.identifier isEqualToString:@"DYKiller"] && [item.title isEqualToString:@"Dye"]) {
        UIView *tile = objc_getAssociatedObject(cell, &kDKIconTileKey);
        tile.hidden = YES;
        if (image.image && image.image != DKSettingsStarIcon()) {
            objc_setAssociatedObject(image, &nativeIconKey, image.image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            image.image = DKSettingsStarIcon();
        }
        return;
    }
    UIImage *native = objc_getAssociatedObject(image, &nativeIconKey);
    if (native) {
        if (image.image == DKSettingsStarIcon()) image.image = native;
        objc_setAssociatedObject(image, &nativeIconKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!DKIconTileLayout(cell)) DKDestructiveIconLayout(cell);
}

%hook AWESettingsTableViewCell

- (void)setItemModel:(id)model {
    %orig;
    DKInfoButtonLayout(self);
    DKIconAppearanceLayout(self);
}

// 抖音在这里按深浅色重配标题与图标颜色，红色图标要在它之后补上。
- (void)updateSubviewsColor {
    %orig;
    DKIconAppearanceLayout(self);
}

// 抖音在这里强制完成 containerView 布局，标题 frame 此时已是最终值。
- (void)updateSubviewsAfterLayout {
    %orig;
    DKInfoButtonLayout(self);
    DKIconAppearanceLayout(self);
}

- (void)layoutSubviews {
    %orig;
    DKInfoButtonLayout(self);
    DKIconAppearanceLayout(self);
}

%new
- (void)dk_infoTapped:(UIButton *)sender {
    NSString *info = DKCellInfo(self);
    if (!info) return;
    AWESettingItemModel *item = self.itemModel;
    NSString *reason = item.isEnable ? nil : DKSettingsLockReason(item);
    DKSettingsShowTip(sender, reason ? [NSString stringWithFormat:@"%@\n%@", info, reason] : info);
}

%end
