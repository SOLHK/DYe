//
//  DKInstagramProfileViews.m
//  DYKiller / Dye
//
//  1:1 复刻 Instagram 个人主页（图五）顶栏、头像+黑底白加号角标+便签云朵、
//  三列数据（篇帖子 / 位粉丝 / 关注）、双圆角按钮+线框添加好友矢量图标、
//  以及纯矢量作品/Reels/标记/喜欢/收藏/私密标签栏图标。
//

#import "DKInstagramPalette.h"
#import "DKInstagramProfileViews.h"
#import "DKFeedHorizontalWake.h"
#import "DKInstagramLikeAnimation.h"
#import "DKInstagramNoteComposer.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>

// 2.0.7：「隐藏头像便签气泡」（与 DKKeys.h 的 DKKeyInsProfileHideNoteBubble 同值）。本文件也被 UI 测试单独编译，
// 不引入 DKKeys.h / DKUtils，直接读 NSUserDefaults。
static BOOL DKInsProfileHidesNoteBubble(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"DYKillerInsProfileHideNoteBubble"];
}

static BOOL DKInsProfileHidesHeaderName(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"DYKillerInsProfileHideHeaderName"];
}

static BOOL DKInsProfileHidesAddFriendButton(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"DYKillerInsProfileHideAddFriendBtn"];
}

// 0 = 原生（Instagram 蓝 #4150F7），1 = 红色（抖音红 #FE2C55）。
static NSInteger DKInsProfileFollowButtonColorMode(void) {
    NSInteger val = [[NSUserDefaults standardUserDefaults] integerForKey:@"DYKillerInsProfileFollowBtnColor"];
    return (val == 1) ? 1 : 0;
}

// 0 = 原生（实色卡片），1 = 液态玻璃（清透折射 UIGlassEffectStyleClear），2 = 模糊玻璃（UIGlassEffectStyleRegular / 毛玻璃）。
static NSInteger DKInsProfileInfoPopoverStyle(void) {
    NSInteger val = [[NSUserDefaults standardUserDefaults] integerForKey:@"DYKillerInsProfileInfoPopoverStyle"];
    return (val >= 1 && val <= 2) ? val : 0;
}

@implementation DKInsProfileSnapshot
@end

static NSCache<NSString *, UIImage *> *DKInsProfileAvatarCache(void) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 48;
    });
    return cache;
}

static NSString *DKInsFormatProfileStat(long long count) {
    if (count <= 0) return @"0";
    char buf[40] = {0};
    DKInsFormatCountC(count, buf, sizeof(buf));
    return buf[0] ? [NSString stringWithUTF8String:buf] : @"0";
}

#pragma mark - 1:1 Instagram Profile 矢量图标绘制（全部模板图像，绝不使用系统 Emoji）

static UIImage *DKInsProfileVectorImage(CGSize size, void (^draw)(CGContextRef c)) {
    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
    fmt.opaque = NO;
    UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGContextRef c = ctx.CGContext;
            CGContextSetStrokeColorWithColor(c, UIColor.whiteColor.CGColor);
            CGContextSetFillColorWithColor(c, UIColor.whiteColor.CGColor);
            CGContextSetLineCap(c, kCGLineCapRound);
            CGContextSetLineJoin(c, kCGLineJoinRound);
            if (draw) draw(c);
        }];
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

// 顶栏左上角「+」
static UIImage *DKInsProfPlusIcon(void) {
    return DKInsProfileVectorImage(CGSizeMake(22.0, 22.0), ^(CGContextRef c) {
        CGContextSetLineWidth(c, 1.9);
        CGContextMoveToPoint(c, 11.0, 2.5);
        CGContextAddLineToPoint(c, 11.0, 19.5);
        CGContextMoveToPoint(c, 2.5, 11.0);
        CGContextAddLineToPoint(c, 19.5, 11.0);
        CGContextStrokePath(c);
    });
}

// 作者主页返回「<」
static UIImage *DKInsProfBackIcon(void) {
    return DKInsProfileVectorImage(CGSizeMake(22.0, 22.0), ^(CGContextRef c) {
        CGContextSetLineWidth(c, 2.1);
        CGContextMoveToPoint(c, 14.5, 3.5);
        CGContextAddLineToPoint(c, 7.0, 11.0);
        CGContextAddLineToPoint(c, 14.5, 18.5);
        CGContextStrokePath(c);
    });
}

static UIImage *DKInsProfThreadsIcon(void) {
    return DKInsProfileVectorImage(CGSizeMake(22.0, 22.0), ^(CGContextRef c) {
        CGContextSetLineWidth(c, 1.85);
        // 外圈大弧（右下方微开口，1:1 复刻 Instagram 主页 Threads 图标）
        UIBezierPath *outer = [UIBezierPath bezierPath];
        [outer moveToPoint:CGPointMake(17.8, 15.6)];
        [outer addCurveToPoint:CGPointMake(11.1, 19.6)
                 controlPoint1:CGPointMake(16.2, 18.4)
                 controlPoint2:CGPointMake(13.8, 19.6)];
        [outer addCurveToPoint:CGPointMake(3.0, 11.1)
                 controlPoint1:CGPointMake(6.3, 19.6)
                 controlPoint2:CGPointMake(3.0, 16.0)];
        [outer addCurveToPoint:CGPointMake(11.3, 2.4)
                 controlPoint1:CGPointMake(3.0, 6.0)
                 controlPoint2:CGPointMake(6.4, 2.4)];
        [outer addCurveToPoint:CGPointMake(18.6, 8.6)
                 controlPoint1:CGPointMake(15.5, 2.4)
                 controlPoint2:CGPointMake(18.1, 4.9)];
        CGContextAddPath(c, outer.CGPath);
        CGContextStrokePath(c);

        // 内部螺旋环
        UIBezierPath *inner = [UIBezierPath bezierPath];
        [inner moveToPoint:CGPointMake(7.8, 8.4)];
        [inner addCurveToPoint:CGPointMake(11.2, 6.6)
                 controlPoint1:CGPointMake(8.5, 7.1)
                 controlPoint2:CGPointMake(9.7, 6.6)];
        [inner addCurveToPoint:CGPointMake(14.5, 10.6)
                 controlPoint1:CGPointMake(13.4, 6.6)
                 controlPoint2:CGPointMake(14.5, 8.2)];
        [inner addCurveToPoint:CGPointMake(11.1, 15.2)
                 controlPoint1:CGPointMake(14.5, 13.5)
                 controlPoint2:CGPointMake(13.1, 15.2)];
        [inner addCurveToPoint:CGPointMake(7.5, 12.8)
                 controlPoint1:CGPointMake(9.0, 15.2)
                 controlPoint2:CGPointMake(7.5, 14.2)];
        [inner addCurveToPoint:CGPointMake(11.8, 10.3)
                 controlPoint1:CGPointMake(7.5, 11.2)
                 controlPoint2:CGPointMake(9.3, 10.3)];
        [inner addCurveToPoint:CGPointMake(18.5, 13.6)
                 controlPoint1:CGPointMake(15.2, 10.3)
                 controlPoint2:CGPointMake(18.6, 11.4)];
        [inner addCurveToPoint:CGPointMake(17.8, 15.6)
                 controlPoint1:CGPointMake(18.5, 14.5)
                 controlPoint2:CGPointMake(18.2, 15.1)];
        CGContextAddPath(c, inner.CGPath);
        CGContextStrokePath(c);
    });
}

static UIImage *DKInsProfMenuIcon(void) {
    return DKInsProfileVectorImage(CGSizeMake(22.0, 22.0), ^(CGContextRef c) {
        CGContextSetLineWidth(c, 2.0);
        CGContextMoveToPoint(c, 2.5, 5.2);
        CGContextAddLineToPoint(c, 19.5, 5.2);
        CGContextMoveToPoint(c, 2.5, 11.0);
        CGContextAddLineToPoint(c, 19.5, 11.0);
        CGContextMoveToPoint(c, 2.5, 16.8);
        CGContextAddLineToPoint(c, 19.5, 16.8);
        CGContextStrokePath(c);
    });
}

// 作者主页右上搜索放大镜
static UIImage *DKInsProfDotsIcon(void) {
    return DKInsProfileVectorImage(CGSizeMake(22.0, 22.0), ^(CGContextRef c) {
        CGContextAddEllipseInRect(c, CGRectMake(3.0, 9.5, 3.0, 3.0));
        CGContextAddEllipseInRect(c, CGRectMake(9.5, 9.5, 3.0, 3.0));
        CGContextAddEllipseInRect(c, CGRectMake(16.0, 9.5, 3.0, 3.0));
        CGContextFillPath(c);
    });
}

// 图五右侧「+👤」线框添加好友矢量图标（左侧细 +，右侧圆头+肩弧）
static UIImage *DKInsProfAddPersonIcon(void) {
    return DKInsProfileVectorImage(CGSizeMake(20.0, 18.0), ^(CGContextRef c) {
        CGContextSetLineWidth(c, 1.65);
        // 左侧小加号
        CGContextMoveToPoint(c, 4.2, 6.2);
        CGContextAddLineToPoint(c, 4.2, 11.4);
        CGContextMoveToPoint(c, 1.6, 8.8);
        CGContextAddLineToPoint(c, 6.8, 8.8);
        CGContextStrokePath(c);

        // 右侧人物头部
        CGContextAddEllipseInRect(c, CGRectMake(9.6, 2.4, 5.6, 5.6));
        CGContextStrokePath(c);

        // 右侧人物肩弧
        UIBezierPath *sh = [UIBezierPath bezierPath];
        [sh moveToPoint:CGPointMake(7.6, 15.6)];
        [sh addCurveToPoint:CGPointMake(12.4, 11.2)
              controlPoint1:CGPointMake(7.8, 12.8)
              controlPoint2:CGPointMake(9.8, 11.2)];
        [sh addCurveToPoint:CGPointMake(17.2, 15.6)
              controlPoint1:CGPointMake(15.0, 11.2)
              controlPoint2:CGPointMake(17.0, 12.8)];
        CGContextAddPath(c, sh.CGPath);
        CGContextStrokePath(c);
    });
}

#pragma mark - Instagram Profile 顶栏

@interface DKInstagramProfileInfoBackground : UIPopoverBackgroundView
@end

@implementation DKInstagramProfileInfoBackground {
    CGFloat _profileArrowOffset;
    UIPopoverArrowDirection _profileArrowDirection;
    UIVisualEffectView *_glassEffectView;
    CAShapeLayer *_glassRimLayer;
    NSInteger _appliedGlassMode;
    BOOL _appliedDark;
}

+ (Class)layerClass { return CAShapeLayer.class; }
+ (BOOL)wantsDefaultContentAppearance { return NO; }
+ (CGFloat)arrowBase { return 27.0; }
+ (CGFloat)arrowHeight { return 8.0; }
+ (UIEdgeInsets)contentViewInsets { return UIEdgeInsetsMake(4.0, 4.0, 4.0, 4.0); }

- (CGFloat)arrowOffset { return _profileArrowOffset; }
- (void)setArrowOffset:(CGFloat)offset {
    _profileArrowOffset = offset;
    [self setNeedsLayout];
}

- (UIPopoverArrowDirection)arrowDirection { return _profileArrowDirection; }
- (void)setArrowDirection:(UIPopoverArrowDirection)direction {
    _profileArrowDirection = direction;
    [self setNeedsLayout];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previous]) [self setNeedsLayout];
}

- (void)configureGlassCardInFrame:(CGRect)frame radius:(CGFloat)radius style:(NSInteger)styleMode dark:(BOOL)dark {
    if (!_glassEffectView) {
        _glassEffectView = [[UIVisualEffectView alloc] initWithEffect:nil];
        _glassEffectView.userInteractionEnabled = NO;
        _appliedGlassMode = -1;
        [self addSubview:_glassEffectView];
    }
    if (!_glassRimLayer) {
        _glassRimLayer = [CAShapeLayer layer];
        _glassRimLayer.fillColor = UIColor.clearColor.CGColor;
        _glassRimLayer.lineWidth = 0.75;
        [self.layer addSublayer:_glassRimLayer];
    }
    _glassEffectView.hidden = NO;
    _glassRimLayer.hidden = NO;
    _glassEffectView.frame = frame;

    BOOL hasNativeLiquidGlass = NO;
    if (@available(iOS 26.0, *)) {
        hasNativeLiquidGlass = (NSClassFromString(@"UIGlassEffect") != nil);
    }

    if (_appliedGlassMode != styleMode || _appliedDark != dark || !_glassEffectView.effect) {
        _appliedGlassMode = styleMode;
        _appliedDark = dark;
        if (@available(iOS 26.0, *)) {
            if (hasNativeLiquidGlass) {
                BOOL isClearLiquid = (styleMode == 1);
                UIGlassEffect *glass = [UIGlassEffect effectWithStyle:isClearLiquid
                    ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
                if (isClearLiquid) {
                    // 浅色模式严格使用无底色透明液态玻璃（tintColor = nil），暗色模式使用标准暗色液态玻璃染色
                    glass.tintColor = dark ? [UIColor colorWithWhite:0.0 alpha:0.30] : nil;
                } else {
                    glass.tintColor = nil;
                }
                _glassEffectView.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
                glass.interactive = YES;
                _glassEffectView.effect = glass;
            }
        }
        if (!hasNativeLiquidGlass) {
            UIBlurEffectStyle blurStyle = (styleMode == 1)
                ? (dark ? UIBlurEffectStyleSystemUltraThinMaterialDark : UIBlurEffectStyleSystemUltraThinMaterialLight)
                : (dark ? UIBlurEffectStyleSystemChromeMaterialDark : UIBlurEffectStyleSystemChromeMaterialLight);
            _glassEffectView.effect = [UIBlurEffect effectWithStyle:blurStyle];
            _glassEffectView.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
        }
    }

    if (@available(iOS 26.0, *)) {
        if (hasNativeLiquidGlass) {
            _glassEffectView.cornerConfiguration =
                [UICornerConfiguration configurationWithRadius:[UICornerRadius fixedRadius:radius]];
        } else {
            _glassEffectView.layer.cornerRadius = radius;
            _glassEffectView.layer.masksToBounds = YES;
        }
    } else {
        _glassEffectView.layer.cornerRadius = radius;
        _glassEffectView.layer.masksToBounds = YES;
    }

    _glassRimLayer.frame = self.bounds;
    _glassRimLayer.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(frame, 0.375, 0.375)
                                                     cornerRadius:radius].CGPath;
    CGFloat rimAlpha = (styleMode == 1) ? (dark ? 0.26 : 0.34) : (dark ? 0.18 : 0.14);
    _glassRimLayer.strokeColor = [UIColor colorWithWhite:(dark ? 1.0 : (styleMode == 1 ? 1.0 : 0.0))
                                                   alpha:rimAlpha].CGColor;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect frame = CGRectInset(self.bounds, 1.0, 1.0);
    BOOL up = self.arrowDirection == UIPopoverArrowDirectionUp;
    BOOL down = self.arrowDirection == UIPopoverArrowDirectionDown;
    CGFloat arrowHeight = [DKInstagramProfileInfoBackground arrowHeight];
    CGFloat halfBase = [DKInstagramProfileInfoBackground arrowBase] * 0.5;
    if (up) frame.origin.y += arrowHeight;
    if (up || down) frame.size.height -= arrowHeight;
    if (CGRectIsEmpty(frame)) return;

    CGFloat left = CGRectGetMinX(frame), right = CGRectGetMaxX(frame);
    CGFloat top = CGRectGetMinY(frame), bottom = CGRectGetMaxY(frame);
    CGFloat radius = MIN(28.0, MIN(CGRectGetHeight(frame) * 0.5, CGRectGetWidth(frame) * 0.25));
    BOOL dark = (DKInsResolvedViewInterfaceStyle(self) == UIUserInterfaceStyleDark);
    NSInteger styleMode = DKInsProfileInfoPopoverStyle();
    CAShapeLayer *shape = (CAShapeLayer *)self.layer;

    if (styleMode == 1 || styleMode == 2) {
        // 液态玻璃 / 模糊玻璃：严格清除父层 fill 与 shadowOpacity，防止破坏 iOS 26+ UIGlassEffect 实时背景折射采样。
        shape.path = NULL;
        shape.fillColor = UIColor.clearColor.CGColor;
        shape.strokeColor = UIColor.clearColor.CGColor;
        shape.shadowOpacity = 0.0f;
        shape.shadowPath = NULL;
        [self configureGlassCardInFrame:frame radius:radius style:styleMode dark:dark];
        return;
    }

    if (_glassEffectView) _glassEffectView.hidden = YES;
    if (_glassRimLayer) _glassRimLayer.hidden = YES;

    CGFloat curve = radius * 0.62;
    CGFloat arrowX = MIN(right - radius - halfBase,
                         MAX(left + radius + halfBase, CGRectGetMidX(frame) + self.arrowOffset));
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(left + radius, top)];
    if (up) {
        [path addLineToPoint:CGPointMake(arrowX - halfBase, top)];
        [path addCurveToPoint:CGPointMake(arrowX, top - arrowHeight)
               controlPoint1:CGPointMake(arrowX - halfBase * 0.45, top)
               controlPoint2:CGPointMake(arrowX - halfBase * 0.36, top - arrowHeight)];
        [path addCurveToPoint:CGPointMake(arrowX + halfBase, top)
               controlPoint1:CGPointMake(arrowX + halfBase * 0.36, top - arrowHeight)
               controlPoint2:CGPointMake(arrowX + halfBase * 0.45, top)];
    }
    [path addLineToPoint:CGPointMake(right - radius, top)];
    [path addCurveToPoint:CGPointMake(right, top + radius)
           controlPoint1:CGPointMake(right - radius + curve, top)
           controlPoint2:CGPointMake(right, top + radius - curve)];
    [path addLineToPoint:CGPointMake(right, bottom - radius)];
    [path addCurveToPoint:CGPointMake(right - radius, bottom)
           controlPoint1:CGPointMake(right, bottom - radius + curve)
           controlPoint2:CGPointMake(right - radius + curve, bottom)];
    if (down) {
        [path addLineToPoint:CGPointMake(arrowX + halfBase, bottom)];
        [path addCurveToPoint:CGPointMake(arrowX, bottom + arrowHeight)
               controlPoint1:CGPointMake(arrowX + halfBase * 0.45, bottom)
               controlPoint2:CGPointMake(arrowX + halfBase * 0.36, bottom + arrowHeight)];
        [path addCurveToPoint:CGPointMake(arrowX - halfBase, bottom)
               controlPoint1:CGPointMake(arrowX - halfBase * 0.36, bottom + arrowHeight)
               controlPoint2:CGPointMake(arrowX - halfBase * 0.45, bottom)];
    }
    [path addLineToPoint:CGPointMake(left + radius, bottom)];
    [path addCurveToPoint:CGPointMake(left, bottom - radius)
           controlPoint1:CGPointMake(left + radius - curve, bottom)
           controlPoint2:CGPointMake(left, bottom - radius + curve)];
    [path addLineToPoint:CGPointMake(left, top + radius)];
    [path addCurveToPoint:CGPointMake(left + radius, top)
           controlPoint1:CGPointMake(left, top + radius - curve)
           controlPoint2:CGPointMake(left + radius - curve, top)];
    [path closePath];

    shape.path = path.CGPath;
    shape.fillColor = (dark ? DKInsDarkControlColor() : DKInsRGBColor(0xFBFBFC)).CGColor;
    shape.strokeColor = [UIColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.20 : 0.14)].CGColor;
    shape.lineWidth = 1.0;
    shape.lineJoin = kCALineJoinRound;
    shape.shadowPath = path.CGPath;
    shape.shadowColor = UIColor.blackColor.CGColor;
    shape.shadowRadius = 11.0;
    shape.shadowOffset = CGSizeMake(0.0, 3.0);
    shape.shadowOpacity = dark ? 0.32f : 0.14f;
}
@end

@interface DKInstagramProfileInfoController : UIViewController <UIPopoverPresentationControllerDelegate>
@end

@implementation DKInstagramProfileInfoController
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(__unused UIPresentationController *)controller
                                                              traitCollection:(__unused UITraitCollection *)traitCollection {
    return UIModalPresentationNone;
}

- (BOOL)accessibilityPerformEscape {
    [self dismissViewControllerAnimated:YES completion:nil];
    return YES;
}
@end

@implementation DKInstagramProfileNavBarView {
    UIView *_solidBgView;
    UIButton *_leadingBtn;
    UIButton *_titleBtn;
    UILabel *_titleLabel;
    CAShapeLayer *_chevronLayer;
    UIButton *_secTrailBtn;
    UIButton *_trailBtn;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;

        // 纯净实底顶栏（延伸覆盖状态栏，彻底消除图一顶部抖音原横幅暗色透底）
        _solidBgView = [[UIView alloc] initWithFrame:CGRectZero];
        _solidBgView.userInteractionEnabled = NO;
        [self addSubview:_solidBgView];

        _leadingBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_leadingBtn addTarget:self action:@selector(handleLeading) forControlEvents:UIControlEventTouchUpInside];
        [DKInstagramLikeAnimation attachLiquidGlassPressMotionToButton:_leadingBtn];
        [self addSubview:_leadingBtn];

        _titleBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        [_titleBtn addTarget:self action:@selector(handleTitle) forControlEvents:UIControlEventTouchUpInside];
        [DKInstagramLikeAnimation attachLiquidGlassPressMotionToButton:_titleBtn];
        [self addSubview:_titleBtn];

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = [UIFont systemFontOfSize:20.5 weight:UIFontWeightBold];
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _titleLabel.userInteractionEnabled = NO;
        [_titleBtn addSubview:_titleLabel];

        _chevronLayer = [CAShapeLayer layer];
        _chevronLayer.fillColor = UIColor.clearColor.CGColor;
        _chevronLayer.lineWidth = 1.75;
        _chevronLayer.lineCap = kCALineCapRound;
        _chevronLayer.lineJoin = kCALineJoinRound;
        [_titleBtn.layer addSublayer:_chevronLayer];

        _secTrailBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_secTrailBtn addTarget:self action:@selector(handleSecTrail) forControlEvents:UIControlEventTouchUpInside];
        [DKInstagramLikeAnimation attachLiquidGlassPressMotionToButton:_secTrailBtn];
        [self addSubview:_secTrailBtn];

        _trailBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        UIEdgeInsets iconInsets = UIEdgeInsetsMake(2.0, 0.0, 0.0, 0.0);
        _leadingBtn.imageEdgeInsets = iconInsets;
        _secTrailBtn.imageEdgeInsets = iconInsets;
        _trailBtn.imageEdgeInsets = iconInsets;
        [_trailBtn addTarget:self action:@selector(handleTrail) forControlEvents:UIControlEventTouchUpInside];
        [DKInstagramLikeAnimation attachLiquidGlassPressMotionToButton:_trailBtn];
        [self addSubview:_trailBtn];

        [self refreshTheme];
    }
    return self;
}

- (void)setIsSelfProfile:(BOOL)isSelfProfile {
    if (_isSelfProfile == isSelfProfile) return;
    _isSelfProfile = isSelfProfile;
    [self refreshTheme];
    [self setNeedsLayout];
}

- (void)setTitleText:(NSString *)titleText {
    titleText = titleText ?: @"";
    if ([_titleText isEqualToString:titleText]) return;
    _titleText = [titleText copy];
    _titleLabel.text = _titleText.length ? _titleText : @"主页";
    _titleBtn.accessibilityLabel = _titleLabel.text;
    [self setNeedsLayout];
}

- (void)refreshTheme {
    BOOL dark = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    UIColor *bg = DKInsPageBackground(dark);
    UIColor *ink = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.06 alpha:1.0];

    _solidBgView.backgroundColor = bg;
    _leadingBtn.tintColor = ink;
    _titleLabel.textColor = ink;
    _chevronLayer.strokeColor = ink.CGColor;
    _chevronLayer.hidden = !_isSelfProfile;
    _secTrailBtn.tintColor = ink;
    _trailBtn.tintColor = ink;

    [_leadingBtn setTitle:nil forState:UIControlStateNormal];
    [_leadingBtn setImage:(_isSelfProfile ? DKInsProfPlusIcon() : DKInsProfBackIcon()) forState:UIControlStateNormal];

    [_secTrailBtn setTitle:nil forState:UIControlStateNormal];
    _secTrailBtn.hidden = !_isSelfProfile;
    [_secTrailBtn setImage:(_isSelfProfile ? DKInsProfThreadsIcon() : nil) forState:UIControlStateNormal];
    _leadingBtn.accessibilityLabel = _isSelfProfile ? @"发布" : @"返回";
    _titleBtn.accessibilityHint = _isSelfProfile ? @"切换账号" : @"查看公开资料";
    _secTrailBtn.accessibilityLabel = @"DYe 设置";
    _trailBtn.accessibilityLabel = @"更多";

    [_trailBtn setTitle:nil forState:UIControlStateNormal];
    [_trailBtn setImage:(_isSelfProfile ? DKInsProfMenuIcon() : DKInsProfDotsIcon()) forState:UIControlStateNormal];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (previousTraitCollection.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
        [self refreshTheme];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 10.0 || h <= 10.0) return;

    CGFloat barH = 44.0;
    CGFloat barY = MAX(0.0, h - barH);
    CGFloat safeTop = self.window.safeAreaInsets.top;
    CGFloat originY = [self convertPoint:CGPointZero toView:self.window].y;
    CGFloat cover = MAX(0.0, MIN(safeTop, originY));
    _solidBgView.frame = CGRectMake(0.0, -cover, w, h + cover);
    // 44pt 触控热区内嵌 22pt 图标：x=5 与 w-49 使左右图标视觉外沿精确对齐下方头像与按钮的 16pt 页面边距。
    _leadingBtn.frame = CGRectMake(5.0, barY, 44.0, barH);
    _trailBtn.frame = CGRectMake(w - 49.0, barY, 44.0, barH);
    _secTrailBtn.frame = CGRectMake(w - 97.0, barY, 44.0, barH);

    CGFloat authorTitleX = CGRectGetMaxX(_leadingBtn.frame) + 6.0;
    CGFloat maxTitleW = _isSelfProfile ? MAX(0.0, w - 220.0)
                                     : MAX(0.0, CGRectGetMinX(_trailBtn.frame) - authorTitleX - 10.0);
    CGSize tsz = [_titleLabel sizeThatFits:CGSizeMake(maxTitleW, barH)];
    CGFloat textW = MIN(maxTitleW, ceil(tsz.width));
    CGFloat chevW = _isSelfProfile ? 10.0 : 0.0;
    CGFloat gap = _isSelfProfile ? 6.0 : 0.0;
    CGFloat groupW = textW + gap + chevW;
    CGFloat btnW = MAX(groupW + (_isSelfProfile ? 16.0 : 0.0), 44.0);
    CGFloat titleX = _isSelfProfile ? floor((w - btnW) * 0.5) : authorTitleX;
    _titleBtn.frame = CGRectMake(titleX, barY, btnW, barH);

    CGFloat contentStartX = _isSelfProfile ? floor((btnW - groupW) * 0.5) : 0.0;
    _titleLabel.frame = CGRectMake(contentStartX, 1.0, textW, barH);

    if (_isSelfProfile) {
        CGFloat cx = contentStartX + textW + gap + 5.0;
        CGFloat cy = barH * 0.5 + 1.5;
        UIBezierPath *chev = [UIBezierPath bezierPath];
        [chev moveToPoint:CGPointMake(cx - 4.4, cy - 2.3)];
        [chev addLineToPoint:CGPointMake(cx, cy + 2.3)];
        [chev addLineToPoint:CGPointMake(cx + 4.4, cy - 2.3)];
        _chevronLayer.frame = _titleBtn.bounds;
        _chevronLayer.path = chev.CGPath;
    } else {
        _chevronLayer.path = NULL;
    }
}

- (UIView *)titleAnchor { return _titleBtn; }

- (void)handleLeading { if (self.onTapLeading) self.onTapLeading(); }
- (void)handleTitle { if (self.onTapTitle) self.onTapTitle(); }
- (void)handleSecTrail { if (self.onTapSecondaryTrailing) self.onTapSecondaryTrailing(); }
- (void)handleTrail { if (self.onTapTrailing) self.onTapTrailing(); }

@end

@interface DKInstagramProfileInfoRowView : UIView
@property (nonatomic, copy) NSString *fieldTitle;
@property (nonatomic, copy) NSString *pasteboardText;
@property (nonatomic, assign) BOOL darkTheme;
@property (nonatomic, copy) void (^onCopied)(NSString *fieldTitle, NSString *copiedValue);
- (instancetype)initWithTitle:(NSString *)fieldTitle
                 displayValue:(NSString *)displayValue
               pasteboardText:(NSString *)pasteboardText
                        muted:(UIColor *)muted
                          ink:(UIColor *)ink
                         dark:(BOOL)dark;
@end

@implementation DKInstagramProfileInfoRowView {
    UILabel *_rowLabel;
}

- (instancetype)initWithTitle:(NSString *)fieldTitle
                 displayValue:(NSString *)displayValue
               pasteboardText:(NSString *)pasteboardText
                        muted:(UIColor *)muted
                          ink:(UIColor *)ink
                         dark:(BOOL)dark {
    if ((self = [super initWithFrame:CGRectZero])) {
        _fieldTitle = [fieldTitle copy] ?: @"";
        _pasteboardText = [pasteboardText copy] ?: @"";
        _darkTheme = dark;
        self.backgroundColor = UIColor.clearColor;
        self.layer.cornerRadius = 7.0;
        if (@available(iOS 13.0, *)) {
            self.layer.cornerCurve = kCACornerCurveContinuous;
        }
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = [NSString stringWithFormat:@"%@ %@", _fieldTitle, displayValue ?: @""];
        if (_pasteboardText.length > 0) {
            self.accessibilityHint = @"长按复制该项";
        }

        _rowLabel = [UILabel new];
        _rowLabel.numberOfLines = 0;
        _rowLabel.translatesAutoresizingMaskIntoConstraints = NO;
        UIFont *font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        NSMutableAttributedString *attr = [NSMutableAttributedString new];
        [attr appendAttributedString:[[NSAttributedString alloc]
            initWithString:[NSString stringWithFormat:@"%@  ", _fieldTitle]
                attributes:@{ NSFontAttributeName: font, NSForegroundColorAttributeName: muted }]];
        [attr appendAttributedString:[[NSAttributedString alloc]
            initWithString:(displayValue.length ? displayValue : @"未公开")
                attributes:@{ NSFontAttributeName: font, NSForegroundColorAttributeName: ink }]];
        _rowLabel.attributedText = attr;
        [self addSubview:_rowLabel];

        [NSLayoutConstraint activateConstraints:@[
            [_rowLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:6.0],
            [_rowLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6.0],
            [_rowLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:2.5],
            [_rowLabel.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-2.5],
        ]];

        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc]
            initWithTarget:self action:@selector(handleLongPress:)];
        lp.minimumPressDuration = 0.36;
        [self addGestureRecognizer:lp];
    }
    return self;
}

- (void)performCopyNow {
    if (_pasteboardText.length == 0) return;
    UIPasteboard.generalPasteboard.string = _pasteboardText;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    if (self.onCopied) {
        self.onCopied(_fieldTitle, _pasteboardText);
    }
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gr {
    if (_pasteboardText.length == 0) return;
    if (gr.state == UIGestureRecognizerStateBegan) {
        UIColor *hl = _darkTheme
            ? [UIColor colorWithWhite:1.0 alpha:0.14]
            : [UIColor colorWithWhite:0.0 alpha:0.07];
        [UIView animateWithDuration:0.12 animations:^{
            self.backgroundColor = hl;
        }];
        [self performCopyNow];
    } else if (gr.state == UIGestureRecognizerStateEnded
               || gr.state == UIGestureRecognizerStateCancelled
               || gr.state == UIGestureRecognizerStateFailed) {
        [UIView animateWithDuration:0.22 animations:^{
            self.backgroundColor = UIColor.clearColor;
        }];
    }
}

@end

void DKInstagramPresentProfileInfo(UIView *anchor, UIViewController *presenter,
                                   NSString *douyinID, NSString *gender,
                                   NSString *location, NSString *workLocation) {
    if (!anchor.window || anchor.window != presenter.viewIfLoaded.window || presenter.presentedViewController) return;

    BOOL dark = anchor.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    DKInstagramProfileInfoController *details = [DKInstagramProfileInfoController new];
    details.modalPresentationStyle = UIModalPresentationPopover;
    details.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    details.view.backgroundColor = UIColor.clearColor;
    details.view.accessibilityViewIsModal = YES;

    UIColor *ink = dark ? UIColor.whiteColor : DKInsRGBColor(0x101418);
    UIColor *muted = dark ? DKInsDarkSecondaryInk() : DKInsRGBColor(0x626873);

    UILabel *title = [UILabel new];
    title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    title.textColor = ink;
    title.text = @"公开资料";
    title.accessibilityTraits = UIAccessibilityTraitHeader;
    [title setContentHuggingPriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];

    UILabel *copiedBadge = [UILabel new];
    copiedBadge.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    copiedBadge.textColor = dark
        ? [UIColor colorWithRed:0.42 green:0.86 blue:0.56 alpha:1.0]
        : [UIColor colorWithRed:0.11 green:0.62 blue:0.28 alpha:1.0];
    copiedBadge.textAlignment = NSTextAlignmentRight;
    copiedBadge.alpha = 0.0;
    copiedBadge.translatesAutoresizingMaskIntoConstraints = NO;

    UIView *headerRow = [UIView new];
    headerRow.translatesAutoresizingMaskIntoConstraints = NO;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [headerRow addSubview:title];
    [headerRow addSubview:copiedBadge];
    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:headerRow.leadingAnchor constant:6.0],
        [title.topAnchor constraintEqualToAnchor:headerRow.topAnchor],
        [title.bottomAnchor constraintEqualToAnchor:headerRow.bottomAnchor],
        [copiedBadge.leadingAnchor constraintGreaterThanOrEqualToAnchor:title.trailingAnchor constant:8.0],
        [copiedBadge.trailingAnchor constraintEqualToAnchor:headerRow.trailingAnchor constant:-6.0],
        [copiedBadge.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
    ]];

    NSString *cleanID = [douyinID stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *cleanGender = [gender stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *cleanLoc = [location stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *cleanWorkLoc = [workLocation stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];

    NSMutableArray<UIView *> *arranged = [NSMutableArray arrayWithObject:headerRow];
    __weak UILabel *weakBadge = copiedBadge;
    __block NSUInteger copyTicket = 0;
    void (^notifyCopied)(NSString *, NSString *) = ^(NSString *fieldName, __unused NSString *val) {
        UILabel *badge = weakBadge;
        if (!badge) return;
        NSUInteger ticket = ++copyTicket;
        badge.text = [NSString stringWithFormat:@"已复制%@", fieldName ?: @""];
        [UIView animateWithDuration:0.15 animations:^{
            badge.alpha = 1.0;
        }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (copyTicket != ticket || !weakBadge) return;
            [UIView animateWithDuration:0.25 animations:^{
                weakBadge.alpha = 0.0;
            }];
        });
    };

    void (^appendRow)(NSString *, NSString *, NSString *) = ^(NSString *lbl, NSString *disp, NSString *textToCopy) {
        DKInstagramProfileInfoRowView *row = [[DKInstagramProfileInfoRowView alloc]
            initWithTitle:lbl displayValue:disp pasteboardText:textToCopy muted:muted ink:ink dark:dark];
        row.onCopied = notifyCopied;
        [arranged addObject:row];
    };

    NSString *idDisplay = cleanID.length ? cleanID : @"未公开";
    appendRow(@"抖音号", idDisplay, cleanID.length ? cleanID : nil);
    NSString *genderDisplay = cleanGender.length ? cleanGender : @"未公开";
    appendRow(@"性别", genderDisplay, cleanGender.length ? cleanGender : genderDisplay);
    NSString *locDisplay = cleanLoc.length ? cleanLoc : @"未公开";
    appendRow(@"IP 属地", locDisplay, cleanLoc.length ? cleanLoc : locDisplay);
    if (cleanWorkLoc.length && ![cleanWorkLoc isEqualToString:cleanLoc]) {
        appendRow(@"可见作品发布地", cleanWorkLoc, cleanWorkLoc);
    }

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:arranged];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 2.0;
    [stack setCustomSpacing:6.0 afterView:headerRow];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [details.view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:details.view.leadingAnchor constant:12.0],
        [stack.trailingAnchor constraintEqualToAnchor:details.view.trailingAnchor constant:-12.0],
        [stack.topAnchor constraintEqualToAnchor:details.view.topAnchor constant:14.0],
        [stack.bottomAnchor constraintEqualToAnchor:details.view.bottomAnchor constant:-12.0],
    ]];
    CGFloat width = MIN(258.0, CGRectGetWidth(anchor.window.bounds) - 28.0);
    CGSize content = [stack systemLayoutSizeFittingSize:CGSizeMake(width - 24.0, UILayoutFittingCompressedSize.height)
                           withHorizontalFittingPriority:UILayoutPriorityRequired
                                 verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    details.preferredContentSize = CGSizeMake(width, ceil(content.height) + 26.0);

    UIPopoverPresentationController *popover = details.popoverPresentationController;
    popover.delegate = details;
    popover.sourceView = anchor;
    popover.sourceRect = anchor.bounds;
    popover.permittedArrowDirections = UIPopoverArrowDirectionUp | UIPopoverArrowDirectionDown;
    popover.popoverBackgroundViewClass = DKInstagramProfileInfoBackground.class;
    [presenter presentViewController:details animated:YES completion:nil];
}

#pragma mark - Instagram Profile 头部信息卡

@implementation DKInstagramProfileHeaderView {
    DKInsProfileSnapshot *_snap;
    NSString *_inflightAvatarURL;
    UIImageView *_avatarIV;
    UIView *_avatarPlusBadge;
    CAShapeLayer *_avatarPlusCross;
    UIButton *_avatarBtn;
    DKInstagramNoteBubbleView *_noteBubble;
    UILabel *_nameLabel;
    UIButton *_postStatBtn;
    UIButton *_followerStatBtn;
    UIButton *_followingStatBtn;
    UILabel *_bioLabel;
    UILabel *_metaLabel;
    UIButton *_primaryBtn;
    UIButton *_secondaryBtn;
    UIButton *_accessoryBtn;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.clipsToBounds = NO;

        _avatarIV = [[UIImageView alloc] init];
        _avatarIV.contentMode = UIViewContentModeScaleAspectFill;
        _avatarIV.clipsToBounds = YES;
        _avatarIV.layer.cornerRadius = 41.0;
        [self addSubview:_avatarIV];

        // 图五本人头像右下角黑底白加号圆标（深色模式反白底黑加号，带页面底色白环描边）
        _avatarPlusBadge = [[UIView alloc] init];
        _avatarPlusBadge.layer.cornerRadius = 13.0;
        _avatarPlusBadge.layer.borderWidth = 2.5;
        _avatarPlusBadge.userInteractionEnabled = NO;
        _avatarPlusBadge.hidden = YES;
        [self addSubview:_avatarPlusBadge];

        _avatarPlusCross = [CAShapeLayer layer];
        _avatarPlusCross.fillColor = UIColor.clearColor.CGColor;
        _avatarPlusCross.lineWidth = 2.05;
        _avatarPlusCross.lineCap = kCALineCapRound;
        [_avatarPlusBadge.layer addSublayer:_avatarPlusCross];

        _avatarBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        [_avatarBtn addTarget:self action:@selector(handleAvatarTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_avatarBtn];

        _noteBubble = [[DKInstagramNoteBubbleView alloc] initWithFrame:CGRectZero];
        _noteBubble.placeholderText = @"打造你的专属\n空间...";
        [_noteBubble addTarget:self action:@selector(handleNoteTap) forControlEvents:UIControlEventTouchUpInside];
        _noteBubble.hidden = YES;
        [self addSubview:_noteBubble];

        _nameLabel = [[UILabel alloc] init];
        _nameLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_nameLabel];

        _postStatBtn = [self makeStatButtonWithAction:@selector(handlePostsTap)];
        _followerStatBtn = [self makeStatButtonWithAction:@selector(handleFollowersTap)];
        _followingStatBtn = [self makeStatButtonWithAction:@selector(handleFollowingTap)];

        _bioLabel = [[UILabel alloc] init];
        _bioLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightRegular];
        _bioLabel.numberOfLines = 4;
        [self addSubview:_bioLabel];

        _metaLabel = [[UILabel alloc] init];
        _metaLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
        _metaLabel.hidden = YES;
        [self addSubview:_metaLabel];

        _primaryBtn = [self makePillButtonWithAction:@selector(handlePrimaryTap)];
        _secondaryBtn = [self makePillButtonWithAction:@selector(handleSecondaryTap)];
        _accessoryBtn = [self makePillButtonWithAction:@selector(handleAccessoryTap)];
        [_accessoryBtn setTitle:nil forState:UIControlStateNormal];
        [_accessoryBtn setImage:DKInsProfAddPersonIcon() forState:UIControlStateNormal];

        [self refreshThemeAndNote];
    }
    return self;
}

- (UIButton *)makeStatButtonWithAction:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.titleLabel.numberOfLines = 2;
    btn.titleLabel.textAlignment = NSTextAlignmentLeft;
    btn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    if (action) [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [DKInstagramLikeAnimation attachLiquidGlassPressMotionToButton:btn];
    [self addSubview:btn];
    return btn;
}

- (UIButton *)makePillButtonWithAction:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.layer.cornerRadius = 8.0;
    if (@available(iOS 13.0, *)) {
        btn.layer.cornerCurve = kCACornerCurveContinuous;
    }
    btn.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [DKInstagramLikeAnimation attachLiquidGlassPressMotionToButton:btn];
    [self addSubview:btn];
    return btn;
}

- (NSAttributedString *)statAttrWithNumber:(NSString *)num label:(NSString *)lbl dark:(BOOL)dark {
    UIColor *ink = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.06 alpha:1.0];
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineSpacing = 1.5;
    NSMutableAttributedString *att = [[NSMutableAttributedString alloc] init];
    [att appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@\n", num]
                                                                attributes:@{
        NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:16.5 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: ink,
        NSParagraphStyleAttributeName: ps,
    }]];
    [att appendAttributedString:[[NSAttributedString alloc] initWithString:lbl
                                                                attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular],
        NSForegroundColorAttributeName: ink,
        NSParagraphStyleAttributeName: ps,
    }]];
    return att;
}

- (void)applySnapshot:(DKInsProfileSnapshot *)snapshot {
    _snap = snapshot;
    _nameLabel.text = snapshot.displayName.length ? snapshot.displayName : @"用户";
    _bioLabel.text = snapshot.bioText;
    _bioLabel.hidden = (snapshot.bioText.length == 0);
    _metaLabel.text = snapshot.metaPillText;
    _metaLabel.hidden = (snapshot.metaPillText.length == 0);
    _noteBubble.hidden = !snapshot.isSelfProfile || DKInsProfileHidesNoteBubble();
    _avatarPlusBadge.hidden = !snapshot.isSelfProfile
        || [NSUserDefaults.standardUserDefaults boolForKey:@"DYKillerInsProfileHideAvatarPlus"];

    if (snapshot.avatarImage) {
        _inflightAvatarURL = nil;
        _avatarIV.image = snapshot.avatarImage;
    } else if (snapshot.avatarURL.length) {
        UIImage *cached = [DKInsProfileAvatarCache() objectForKey:snapshot.avatarURL];
        if (cached) {
            _inflightAvatarURL = nil;
            _avatarIV.image = cached;
        } else if (![_inflightAvatarURL isEqualToString:snapshot.avatarURL]) {
            NSURL *u = [NSURL URLWithString:snapshot.avatarURL];
            NSString *urlKey = [snapshot.avatarURL copy];
            if (u) {
                _inflightAvatarURL = urlKey;
                __weak typeof(self) weakSelf = self;
                [[NSURLSession.sharedSession dataTaskWithURL:u completionHandler:^(NSData *d, __unused NSURLResponse *r, NSError *e) {
                    UIImage *im = nil;
                    if (!e && d.length > 0) {
                        im = [UIImage imageWithData:d];
                        if (im) {
                            if (@available(iOS 15.0, *)) {
                                UIImage *prepared = [im imageByPreparingForDisplay];
                                if (prepared) im = prepared;
                            }
                            [DKInsProfileAvatarCache() setObject:im forKey:urlKey];
                        }
                    }
                    dispatch_async(dispatch_get_main_queue(), ^{
                        DKInstagramProfileHeaderView *s = weakSelf;
                        if (!s) return;
                        if ([s->_inflightAvatarURL isEqualToString:urlKey]) {
                            s->_inflightAvatarURL = nil;
                        }
                        if (im && [s->_snap.avatarURL isEqualToString:urlKey]) {
                            s->_avatarIV.image = im;
                        }
                    });
                }] resume];
            }
        }
    }

    [self refreshThemeAndNote];
    [self setNeedsLayout];
}

- (void)refreshThemeAndNote {
    BOOL dark = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    UIColor *bg = DKInsPageBackground(dark);
    UIColor *ink = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.06 alpha:1.0];
    UIColor *subInk = dark ? DKInsDarkSecondaryInk() : [UIColor colorWithWhite:0.46 alpha:1.0];
    UIColor *pillBg = dark
        ? DKInsDarkControlColor()
        : [UIColor colorWithRed:240.0 / 255.0 green:242.0 / 255.0 blue:245.0 / 255.0 alpha:1.0];

    self.backgroundColor = bg;
    _avatarIV.backgroundColor = pillBg;
    _avatarPlusBadge.backgroundColor = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.12 alpha:1.0];
    _avatarPlusBadge.layer.borderColor = bg.CGColor;
    _avatarPlusCross.strokeColor = dark ? UIColor.blackColor.CGColor : UIColor.whiteColor.CGColor;

    _nameLabel.textColor = ink;
    _bioLabel.textColor = ink;
    _metaLabel.textColor = subInk;

    _noteBubble.darkTheme = dark;
    _noteBubble.noteText = DKInstagramReadSelfNote();
    BOOL wantNoteHidden = !_snap.isSelfProfile || DKInsProfileHidesNoteBubble();
    if (_noteBubble.hidden != wantNoteHidden) {
        _noteBubble.hidden = wantNoteHidden;
        [self setNeedsLayout];
    }
    BOOL wantNameHidden = DKInsProfileHidesHeaderName();
    if (_nameLabel.hidden != wantNameHidden) {
        _nameLabel.hidden = wantNameHidden;
        [self setNeedsLayout];
    }
    BOOL wantAccHidden = DKInsProfileHidesAddFriendButton();
    if (_accessoryBtn.hidden != wantAccHidden) {
        _accessoryBtn.hidden = wantAccHidden;
        _accessoryBtn.userInteractionEnabled = !wantAccHidden;
        [self setNeedsLayout];
    }

    // 1:1 复刻图五：篇帖子 / 位粉丝 / 关注
    [_postStatBtn setAttributedTitle:[self statAttrWithNumber:DKInsFormatProfileStat(_snap.postCount) label:@"篇帖子" dark:dark]
                            forState:UIControlStateNormal];
    [_followerStatBtn setAttributedTitle:[self statAttrWithNumber:DKInsFormatProfileStat(_snap.followerCount) label:@"位粉丝" dark:dark]
                                forState:UIControlStateNormal];
    [_followingStatBtn setAttributedTitle:[self statAttrWithNumber:DKInsFormatProfileStat(_snap.followingCount) label:@"关注" dark:dark]
                                 forState:UIControlStateNormal];

    if (_snap.isSelfProfile) {
        [_primaryBtn setTitle:@"编辑主页" forState:UIControlStateNormal];
        _primaryBtn.backgroundColor = pillBg;
        [_primaryBtn setTitleColor:ink forState:UIControlStateNormal];

        [_secondaryBtn setTitle:@"分享主页" forState:UIControlStateNormal];
        _secondaryBtn.backgroundColor = pillBg;
        [_secondaryBtn setTitleColor:ink forState:UIControlStateNormal];
    } else {
        BOOL followed = (_snap.followStatus > 0);
        NSString *fTitle = (_snap.followStatus == 2) ? @"互相关注" : (followed ? @"已关注" : @"关注");
        [_primaryBtn setTitle:fTitle forState:UIControlStateNormal];
        if (followed) {
            _primaryBtn.backgroundColor = pillBg;
            [_primaryBtn setTitleColor:ink forState:UIControlStateNormal];
        } else {
            BOOL useRed = (DKInsProfileFollowButtonColorMode() == 1);
            _primaryBtn.backgroundColor = useRed
                ? [UIColor colorWithRed:254.0 / 255.0 green:44.0 / 255.0 blue:85.0 / 255.0 alpha:1.0]
                : [UIColor colorWithRed:65.0 / 255.0 green:80.0 / 255.0 blue:247.0 / 255.0 alpha:1.0];
            [_primaryBtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        }
        [_secondaryBtn setTitle:@"发消息" forState:UIControlStateNormal];
        _secondaryBtn.backgroundColor = pillBg;
        [_secondaryBtn setTitleColor:ink forState:UIControlStateNormal];
    }
    _accessoryBtn.backgroundColor = pillBg;
    _accessoryBtn.tintColor = ink;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (previousTraitCollection.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
        [self refreshThemeAndNote];
    }
}

- (CGFloat)preferredHeightForWidth:(CGFloat)width {
    CGFloat w = MAX(300.0, width);
    CGFloat topPad = _snap.isSelfProfile ? 38.0 : 12.0;
    CGFloat y = topPad + 82.0 + 18.0;
    if (!_bioLabel.isHidden && _bioLabel.text.length > 0) {
        CGSize bs = [_bioLabel sizeThatFits:CGSizeMake(w - 32.0, 82.0)];
        y += ceil(bs.height) + 10.0;
    }
    if (!_metaLabel.isHidden && _metaLabel.text.length > 0) {
        y += 18.0 + 6.0;
    }
    y += 33.0 + 12.0; // 按钮行 + 底部留白
    return ceil(y);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    if (w <= 20.0) return;

    CGFloat topPad = _snap.isSelfProfile ? 38.0 : 12.0;
    CGFloat avX = 16.0;
    CGFloat avSize = 82.0;
    _avatarIV.frame = CGRectMake(avX, topPad, avSize, avSize);
    _avatarIV.layer.cornerRadius = avSize * 0.5;
    _avatarBtn.frame = _avatarIV.frame;

    CGFloat badgeSide = 26.0;
    _avatarPlusBadge.frame = CGRectMake(avX + avSize - badgeSide + 3.0,
                                        topPad + avSize - badgeSide + 2.0,
                                        badgeSide, badgeSide);
    _avatarPlusBadge.layer.cornerRadius = badgeSide * 0.5;
    {
        CGFloat cx = badgeSide * 0.5;
        CGFloat cy = badgeSide * 0.5;
        CGFloat arm = 4.6;
        UIBezierPath *cross = [UIBezierPath bezierPath];
        [cross moveToPoint:CGPointMake(cx, cy - arm)];
        [cross addLineToPoint:CGPointMake(cx, cy + arm)];
        [cross moveToPoint:CGPointMake(cx - arm, cy)];
        [cross addLineToPoint:CGPointMake(cx + arm, cy)];
        _avatarPlusCross.frame = _avatarPlusBadge.bounds;
        _avatarPlusCross.path = cross.CGPath;
    }

    if (!_noteBubble.isHidden) {
        CGSize bsz = [_noteBubble preferredBubbleSizeWithMaxWidth:100.0];
        _noteBubble.frame = CGRectMake(avX - 2.0,
                                       MAX(0.0, topPad - bsz.height + 16.0),
                                       bsz.width, bsz.height);
    }

    CGFloat rightX = avX + avSize + 20.0;
    CGFloat rightW = MAX(140.0, w - rightX - 16.0);
    BOOL hideName = DKInsProfileHidesHeaderName();
    _nameLabel.hidden = hideName;
    _nameLabel.frame = CGRectMake(rightX, topPad + 2.0, rightW, 20.0);

    CGFloat colW = rightW / 3.0;
    // 隐藏头像旁重复名字时，三列帖子/粉丝/关注数据自动相对头像垂直居中对齐，版式紧凑协调。
    CGFloat statY = hideName ? (topPad + floor((avSize - 44.0) * 0.5)) : (topPad + 28.0);
    _postStatBtn.frame = CGRectMake(rightX, statY, colW, 44.0);
    _followerStatBtn.frame = CGRectMake(rightX + colW, statY, colW, 44.0);
    _followingStatBtn.frame = CGRectMake(rightX + colW * 2.0, statY, colW, 44.0);

    CGFloat y = CGRectGetMaxY(_avatarIV.frame) + 18.0;
    if (!_bioLabel.isHidden) {
        CGSize bs = [_bioLabel sizeThatFits:CGSizeMake(w - 32.0, 82.0)];
        _bioLabel.frame = CGRectMake(16.0, y, w - 32.0, ceil(bs.height));
        y = CGRectGetMaxY(_bioLabel.frame) + 10.0;
    }
    if (!_metaLabel.isHidden) {
        _metaLabel.frame = CGRectMake(16.0, y, w - 32.0, 18.0);
        y = CGRectGetMaxY(_metaLabel.frame) + 6.0;
    }

    CGFloat gap = 6.0;
    BOOL hideAcc = DKInsProfileHidesAddFriendButton();
    _accessoryBtn.hidden = hideAcc;
    _accessoryBtn.userInteractionEnabled = !hideAcc;
    if (hideAcc) {
        CGFloat btnW = (w - 32.0 - gap) * 0.5;
        _primaryBtn.frame = CGRectMake(16.0, y, btnW, 33.0);
        _secondaryBtn.frame = CGRectMake(CGRectGetMaxX(_primaryBtn.frame) + gap, y, btnW, 33.0);
        _accessoryBtn.frame = CGRectZero;
    } else {
        CGFloat accW = 34.0;
        CGFloat btnW = (w - 32.0 - accW - gap * 2.0) * 0.5;
        _primaryBtn.frame = CGRectMake(16.0, y, btnW, 33.0);
        _secondaryBtn.frame = CGRectMake(CGRectGetMaxX(_primaryBtn.frame) + gap, y, btnW, 33.0);
        _accessoryBtn.frame = CGRectMake(CGRectGetMaxX(_secondaryBtn.frame) + gap, y, accW, 33.0);
    }
}

- (UIView *)avatarAnchor { return _avatarBtn; }
- (void)handleAvatarTap { if (self.onTapAvatar) self.onTapAvatar(); }
- (void)handleNoteTap { if (self.onTapNote) self.onTapNote(); }
- (void)handlePostsTap { if (self.onTapPosts) self.onTapPosts(); }
- (void)handleFollowersTap { if (self.onTapFollowers) self.onTapFollowers(); }
- (void)handleFollowingTap { if (self.onTapFollowing) self.onTapFollowing(); }
- (void)handlePrimaryTap { if (self.onTapPrimaryButton) self.onTapPrimaryButton(); }
- (void)handleSecondaryTap { if (self.onTapSecondaryButton) self.onTapSecondaryButton(); }
- (void)handleAccessoryTap { if (self.onTapAccessoryButton) self.onTapAccessoryButton(); }

@end

#pragma mark - Instagram Profile 图标标签栏矢量图标（1:1 复刻图五）

typedef NS_ENUM(NSInteger, DKInsProfileTabIconKind) {
    DKInsProfileTabIconKindGrid = 0,
    DKInsProfileTabIconKindReels = 1,
    DKInsProfileTabIconKindSaved = 2,
    DKInsProfileTabIconKindLiked = 3,
    DKInsProfileTabIconKindTagged = 4,
    DKInsProfileTabIconKindPrivate = 5,
    DKInsProfileTabIconKindCount = 6,
};

static DKInsProfileTabIconKind DKInsProfileClassifyTabTitle(NSString *title) {
    if ([title containsString:@"喜欢"]) return DKInsProfileTabIconKindLiked;
    if ([title containsString:@"收藏"]) return DKInsProfileTabIconKindSaved;
    if ([title containsString:@"私密"] || [title containsString:@"锁"]) return DKInsProfileTabIconKindPrivate;
    // 图五/图六修复：「作品 / 视频 / 合集 / 短剧」映射至 Reels 视频播放框 [▶]，
    // 「日常 / 动态 / 图文 / 帖子 / 推荐」映射至左一 3×3 九宫格 [▦]，配合分页排序使视频始终位于 [▶] 栏！
    if ([title containsString:@"作品"] || [title containsString:@"视频"]
        || [title containsString:@"短剧"] || [title containsString:@"合集"]) {
        return DKInsProfileTabIconKindReels;
    }
    if ([title containsString:@"足迹"] || [title containsString:@"标记"] || [title containsString:@"商品"] || [title containsString:@"橱窗"]) {
        return DKInsProfileTabIconKindTagged;
    }
    return DKInsProfileTabIconKindGrid;
}

UIImage *DKInstagramProfileTabIconForTitle(NSString *title, BOOL selected, BOOL darkTheme) {
    DKInsProfileTabIconKind kind = DKInsProfileClassifyTabTitle(title ?: @"");
    int selIdx = selected ? 1 : 0;
    int darkIdx = darkTheme ? 1 : 0;
    static UIImage *sIconCache[DKInsProfileTabIconKindCount][2][2];
    UIImage *cached = sIconCache[kind][selIdx][darkIdx];
    if (cached) return cached;

    UIColor *ink = darkTheme
        ? [UIColor colorWithWhite:1.0 alpha:(selected ? 1.0 : 0.45)]
        : [UIColor colorWithWhite:0.06 alpha:(selected ? 1.0 : 0.44)];

    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
    fmt.opaque = NO;
    UIImage *rendered = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(24.0, 24.0) format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGContextRef c = ctx.CGContext;
            CGContextSetStrokeColorWithColor(c, ink.CGColor);
            CGContextSetFillColorWithColor(c, ink.CGColor);
            CGContextSetLineWidth(c, selected ? 2.0 : 1.8);
            CGContextSetLineCap(c, kCGLineCapRound);
            CGContextSetLineJoin(c, kCGLineJoinRound);

            if (kind == DKInsProfileTabIconKindLiked) {
                UIBezierPath *p = [UIBezierPath bezierPath];
                [p moveToPoint:CGPointMake(12.0, 20.0)];
                [p addCurveToPoint:CGPointMake(3.2, 9.2) controlPoint1:CGPointMake(6.8, 16.5) controlPoint2:CGPointMake(3.2, 13.0)];
                [p addCurveToPoint:CGPointMake(7.8, 4.4) controlPoint1:CGPointMake(3.2, 6.2) controlPoint2:CGPointMake(5.2, 4.4)];
                [p addCurveToPoint:CGPointMake(12.0, 7.2) controlPoint1:CGPointMake(9.7, 4.4) controlPoint2:CGPointMake(11.2, 5.6)];
                [p addCurveToPoint:CGPointMake(16.2, 4.4) controlPoint1:CGPointMake(12.8, 5.6) controlPoint2:CGPointMake(14.3, 4.4)];
                [p addCurveToPoint:CGPointMake(20.8, 9.2) controlPoint1:CGPointMake(18.8, 4.4) controlPoint2:CGPointMake(20.8, 6.2)];
                [p addCurveToPoint:CGPointMake(12.0, 20.0) controlPoint1:CGPointMake(20.8, 13.0) controlPoint2:CGPointMake(17.2, 16.5)];
                [p closePath];
                CGContextAddPath(c, p.CGPath);
                CGContextDrawPath(c, selected ? kCGPathFillStroke : kCGPathStroke);
            } else if (kind == DKInsProfileTabIconKindSaved) {
                UIBezierPath *p = [UIBezierPath bezierPath];
                [p moveToPoint:CGPointMake(5.4, 3.8)];
                [p addLineToPoint:CGPointMake(18.6, 3.8)];
                [p addLineToPoint:CGPointMake(18.6, 20.2)];
                [p addLineToPoint:CGPointMake(12.0, 15.2)];
                [p addLineToPoint:CGPointMake(5.4, 20.2)];
                [p closePath];
                CGContextAddPath(c, p.CGPath);
                CGContextDrawPath(c, selected ? kCGPathFillStroke : kCGPathStroke);
            } else if (kind == DKInsProfileTabIconKindPrivate) {
                UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(5.0, 10.5, 14.0, 9.5) cornerRadius:2.6];
                CGContextAddPath(c, body.CGPath);
                CGContextStrokePath(c);
                UIBezierPath *shackle = [UIBezierPath bezierPathWithArcCenter:CGPointMake(12.0, 10.5)
                                                                       radius:4.2
                                                                   startAngle:(CGFloat)M_PI
                                                                     endAngle:0.0
                                                                    clockwise:YES];
                CGContextAddPath(c, shackle.CGPath);
                CGContextStrokePath(c);
            } else if (kind == DKInsProfileTabIconKindReels) {
                // 图五中栏：Instagram 竖向圆角 Reels 播放框
                UIBezierPath *box = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(4.2, 2.6, 15.6, 18.8) cornerRadius:5.0];
                CGContextAddPath(c, box.CGPath);
                CGContextStrokePath(c);
                UIBezierPath *tri = [UIBezierPath bezierPath];
                [tri moveToPoint:CGPointMake(9.8, 8.6)];
                [tri addLineToPoint:CGPointMake(15.6, 12.0)];
                [tri addLineToPoint:CGPointMake(9.8, 15.4)];
                [tri closePath];
                CGContextAddPath(c, tri.CGPath);
                if (selected) CGContextFillPath(c);
                else CGContextStrokePath(c);
            } else if (kind == DKInsProfileTabIconKindTagged) {
                // 图五右栏：Instagram 标记人物方框（带顶部小尖角 + 人物头肩）
                UIBezierPath *frame = [UIBezierPath bezierPath];
                [frame moveToPoint:CGPointMake(9.2, 5.2)];
                [frame addLineToPoint:CGPointMake(12.0, 2.6)];
                [frame addLineToPoint:CGPointMake(14.8, 5.2)];
                [frame addLineToPoint:CGPointMake(18.2, 5.2)];
                [frame addQuadCurveToPoint:CGPointMake(20.6, 7.6) controlPoint:CGPointMake(20.6, 5.2)];
                [frame addLineToPoint:CGPointMake(20.6, 18.2)];
                [frame addQuadCurveToPoint:CGPointMake(18.2, 20.6) controlPoint:CGPointMake(20.6, 20.6)];
                [frame addLineToPoint:CGPointMake(5.8, 20.6)];
                [frame addQuadCurveToPoint:CGPointMake(3.4, 18.2) controlPoint:CGPointMake(3.4, 20.6)];
                [frame addLineToPoint:CGPointMake(3.4, 7.6)];
                [frame addQuadCurveToPoint:CGPointMake(5.8, 5.2) controlPoint:CGPointMake(3.4, 5.2)];
                [frame closePath];
                CGContextAddPath(c, frame.CGPath);
                CGContextStrokePath(c);
                CGContextAddEllipseInRect(c, CGRectMake(9.3, 8.2, 5.4, 5.4));
                CGContextStrokePath(c);
                UIBezierPath *sh = [UIBezierPath bezierPath];
                [sh moveToPoint:CGPointMake(7.2, 20.2)];
                [sh addCurveToPoint:CGPointMake(12.0, 15.6) controlPoint1:CGPointMake(7.4, 17.2) controlPoint2:CGPointMake(9.4, 15.6)];
                [sh addCurveToPoint:CGPointMake(16.8, 20.2) controlPoint1:CGPointMake(14.6, 15.6) controlPoint2:CGPointMake(16.6, 17.2)];
                CGContextAddPath(c, sh.CGPath);
                CGContextStrokePath(c);
            } else {
                // 图五左栏：1:1 Instagram 九宫格（3×3 圆角小方块阵列）
                CGFloat cellW = 4.4;
                CGFloat cellH = 5.4;
                CGFloat gapX = 2.0;
                CGFloat gapY = 1.8;
                CGFloat startX = (24.0 - (cellW * 3.0 + gapX * 2.0)) * 0.5;
                CGFloat startY = (24.0 - (cellH * 3.0 + gapY * 2.0)) * 0.5;
                for (NSInteger r = 0; r < 3; r++) {
                    for (NSInteger col = 0; col < 3; col++) {
                        CGRect sq = CGRectMake(startX + col * (cellW + gapX),
                                               startY + r * (cellH + gapY),
                                               cellW, cellH);
                        UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:sq cornerRadius:1.0];
                        CGContextAddPath(c, p.CGPath);
                        if (selected) CGContextFillPath(c);
                        else {
                            CGContextSetLineWidth(c, 1.35);
                            CGContextStrokePath(c);
                        }
                    }
                }
            }
        }];
    if (rendered) {
        sIconCache[kind][selIdx][darkIdx] = rendered;
    }
    return rendered;
}
