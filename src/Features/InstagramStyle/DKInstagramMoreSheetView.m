//
//  DKInstagramMoreSheetView.m
//  DYKiller / Dye
//
//  1:1 复刻 Instagram Reels 第六键「=」悬浮三段卡片底部操作面板。
//

#import "DKInstagramMoreSheetView.h"
#import "DKInstagramPalette.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

typedef void (^DKInsSheetActionBlock)(void);

typedef NS_ENUM(NSInteger, DKInsSheetGlyphKind) {
    DKInsSheetGlyphShootSame = 0,
    DKInsSheetGlyphDuet,
    DKInsSheetGlyphListen,
    DKInsSheetGlyphSave,
    DKInsSheetGlyphPlayback,
    DKInsSheetGlyphDislike,
    DKInsSheetGlyphReport,
    DKInsSheetGlyphMusicNote,
};

static UIColor *DKInsSheetDynamicColor(UIColor *light, UIColor *dark) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return tc.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light;
    }];
}

static UIImage *DKInsRenderSheetGlyph(DKInsSheetGlyphKind kind, UIColor *color, CGFloat side) {
    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
    fmt.opaque = NO;
    UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGContextRef c = ctx.CGContext;
            CGContextScaleCTM(c, side / 24.0, side / 24.0);
            CGContextSetStrokeColorWithColor(c, color.CGColor);
            CGContextSetFillColorWithColor(c, color.CGColor);
            CGContextSetLineCap(c, kCGLineCapRound);
            CGContextSetLineJoin(c, kCGLineJoinRound);
            CGContextSetLineWidth(c, 1.80);

            switch (kind) {
                case DKInsSheetGlyphShootSame: {
                    // Instagram「用作参考 / 拍同款」竖向圆角相机框 + 右上小镜头圆点
                    UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(5.5, 3.0, 13.0, 18.0)
                                                                    cornerRadius:3.2];
                    CGContextAddPath(c, body.CGPath);
                    CGContextStrokePath(c);
                    UIBezierPath *lens = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(11.6, 6.2, 3.8, 5.4)
                                                                    cornerRadius:1.6];
                    CGContextAddPath(c, lens.CGPath);
                    CGContextStrokePath(c);
                    break;
                }
                case DKInsSheetGlyphDuet: {
                    // Instagram「合拍和拼接」双循环折角 + 中央加号
                    UIBezierPath *top = [UIBezierPath bezierPath];
                    [top moveToPoint:CGPointMake(4.8, 12.2)];
                    [top addLineToPoint:CGPointMake(4.8, 7.6)];
                    [top addArcWithCenter:CGPointMake(7.6, 7.6) radius:2.8 startAngle:(CGFloat)M_PI endAngle:(CGFloat)(-M_PI_2) clockwise:YES];
                    [top addLineToPoint:CGPointMake(17.8, 4.8)];
                    [top moveToPoint:CGPointMake(15.2, 2.5)];
                    [top addLineToPoint:CGPointMake(17.9, 4.8)];
                    [top addLineToPoint:CGPointMake(15.2, 7.2)];
                    CGContextAddPath(c, top.CGPath);
                    CGContextStrokePath(c);

                    UIBezierPath *bot = [UIBezierPath bezierPath];
                    [bot moveToPoint:CGPointMake(19.2, 11.8)];
                    [bot addLineToPoint:CGPointMake(19.2, 16.4)];
                    [bot addArcWithCenter:CGPointMake(16.4, 16.4) radius:2.8 startAngle:0.0 endAngle:(CGFloat)M_PI_2 clockwise:YES];
                    [bot addLineToPoint:CGPointMake(6.2, 19.2)];
                    [bot moveToPoint:CGPointMake(8.8, 16.8)];
                    [bot addLineToPoint:CGPointMake(6.1, 19.2)];
                    [bot addLineToPoint:CGPointMake(8.8, 21.5)];
                    CGContextAddPath(c, bot.CGPath);
                    CGContextStrokePath(c);

                    CGContextMoveToPoint(c, 12.0, 9.2);
                    CGContextAddLineToPoint(c, 12.0, 14.8);
                    CGContextMoveToPoint(c, 9.2, 12.0);
                    CGContextAddLineToPoint(c, 14.8, 12.0);
                    CGContextStrokePath(c);
                    break;
                }
                case DKInsSheetGlyphListen: {
                    // 听抖音：简洁耳机轮廓
                    UIBezierPath *arch = [UIBezierPath bezierPathWithArcCenter:CGPointMake(12.0, 12.5)
                                                                        radius:7.4
                                                                    startAngle:(CGFloat)M_PI
                                                                      endAngle:0.0
                                                                     clockwise:YES];
                    CGContextAddPath(c, arch.CGPath);
                    CGContextStrokePath(c);
                    UIBezierPath *leftCup = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(3.6, 12.6, 3.8, 6.6)
                                                                       cornerRadius:1.8];
                    UIBezierPath *rightCup = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(16.6, 12.6, 3.8, 6.6)
                                                                        cornerRadius:1.8];
                    CGContextAddPath(c, leftCup.CGPath);
                    CGContextAddPath(c, rightCup.CGPath);
                    CGContextStrokePath(c);
                    break;
                }
                case DKInsSheetGlyphSave: {
                    // 保存视频：向下箭头 + 托盘
                    CGContextMoveToPoint(c, 12.0, 4.0);
                    CGContextAddLineToPoint(c, 12.0, 14.6);
                    CGContextMoveToPoint(c, 8.2, 11.2);
                    CGContextAddLineToPoint(c, 12.0, 15.0);
                    CGContextAddLineToPoint(c, 15.8, 11.2);
                    CGContextStrokePath(c);

                    UIBezierPath *tray = [UIBezierPath bezierPath];
                    [tray moveToPoint:CGPointMake(4.5, 15.4)];
                    [tray addLineToPoint:CGPointMake(4.5, 17.8)];
                    [tray addArcWithCenter:CGPointMake(6.7, 17.8) radius:2.2 startAngle:(CGFloat)M_PI endAngle:(CGFloat)M_PI_2 clockwise:NO];
                    [tray addLineToPoint:CGPointMake(17.3, 20.0)];
                    [tray addArcWithCenter:CGPointMake(17.3, 17.8) radius:2.2 startAngle:(CGFloat)M_PI_2 endAngle:0.0 clockwise:NO];
                    [tray addLineToPoint:CGPointMake(19.5, 15.4)];
                    CGContextAddPath(c, tray.CGPath);
                    CGContextStrokePath(c);
                    break;
                }
                case DKInsSheetGlyphPlayback: {
                    // Instagram「播放」外圆 + 居中播放三角
                    CGContextStrokeEllipseInRect(c, CGRectMake(3.2, 3.2, 17.6, 17.6));
                    UIBezierPath *tri = [UIBezierPath bezierPath];
                    [tri moveToPoint:CGPointMake(10.0, 8.6)];
                    [tri addLineToPoint:CGPointMake(15.6, 12.0)];
                    [tri addLineToPoint:CGPointMake(10.0, 15.4)];
                    [tri closePath];
                    CGContextAddPath(c, tri.CGPath);
                    CGContextStrokePath(c);
                    break;
                }
                case DKInsSheetGlyphDislike: {
                    // Instagram「不感兴趣」外圆 + X
                    CGContextStrokeEllipseInRect(c, CGRectMake(3.2, 3.2, 17.6, 17.6));
                    CGContextMoveToPoint(c, 9.0, 9.0);
                    CGContextAddLineToPoint(c, 15.0, 15.0);
                    CGContextMoveToPoint(c, 15.0, 9.0);
                    CGContextAddLineToPoint(c, 9.0, 15.0);
                    CGContextStrokePath(c);
                    break;
                }
                case DKInsSheetGlyphReport: {
                    // Instagram「举报」红色对话气泡 + 居中感叹号
                    UIBezierPath *bubble = [UIBezierPath bezierPath];
                    [bubble moveToPoint:CGPointMake(6.4, 4.2)];
                    [bubble addLineToPoint:CGPointMake(17.6, 4.2)];
                    [bubble addArcWithCenter:CGPointMake(17.6, 6.8) radius:2.6 startAngle:(CGFloat)(-M_PI_2) endAngle:0.0 clockwise:YES];
                    [bubble addLineToPoint:CGPointMake(20.2, 14.2)];
                    [bubble addArcWithCenter:CGPointMake(17.6, 14.2) radius:2.6 startAngle:0.0 endAngle:(CGFloat)M_PI_2 clockwise:YES];
                    [bubble addLineToPoint:CGPointMake(14.3, 16.8)];
                    [bubble addLineToPoint:CGPointMake(12.0, 20.1)];
                    [bubble addLineToPoint:CGPointMake(9.7, 16.8)];
                    [bubble addLineToPoint:CGPointMake(6.4, 16.8)];
                    [bubble addArcWithCenter:CGPointMake(6.4, 14.2) radius:2.6 startAngle:(CGFloat)M_PI_2 endAngle:(CGFloat)M_PI clockwise:YES];
                    [bubble addLineToPoint:CGPointMake(3.8, 6.8)];
                    [bubble addArcWithCenter:CGPointMake(6.4, 6.8) radius:2.6 startAngle:(CGFloat)M_PI endAngle:(CGFloat)(-M_PI_2) clockwise:YES];
                    [bubble closePath];
                    CGContextAddPath(c, bubble.CGPath);
                    CGContextStrokePath(c);

                    CGContextMoveToPoint(c, 12.0, 7.6);
                    CGContextAddLineToPoint(c, 12.0, 11.4);
                    CGContextStrokePath(c);
                    CGContextFillEllipseInRect(c, CGRectMake(11.0, 13.0, 2.0, 2.0));
                    break;
                }
                case DKInsSheetGlyphMusicNote: {
                    // 音频占位音符
                    CGContextMoveToPoint(c, 10.0, 16.4);
                    CGContextAddLineToPoint(c, 10.0, 7.2);
                    CGContextAddLineToPoint(c, 17.5, 5.5);
                    CGContextAddLineToPoint(c, 17.5, 14.8);
                    CGContextStrokePath(c);
                    CGContextFillEllipseInRect(c, CGRectMake(6.5, 14.6, 4.4, 3.6));
                    CGContextFillEllipseInRect(c, CGRectMake(14.0, 13.0, 4.4, 3.6));
                    break;
                }
            }
        }];
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static NSCache<NSString *, UIImage *> *DKInsSheetCoverCache(void) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 48; });
    return cache;
}

@interface DKInsSheetRowButton : UIControl
@property (nonatomic, copy) void (^onTap)(void);
@end

@implementation DKInsSheetRowButton {
    UIColor *_highlightBg;
}

- (instancetype)initWithHighlightColor:(UIColor *)hl {
    if ((self = [super initWithFrame:CGRectZero])) {
        _highlightBg = hl;
        self.backgroundColor = UIColor.clearColor;
        [self addTarget:self action:@selector(handleTap) forControlEvents:UIControlEventTouchUpInside];
    }
    return self;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.backgroundColor = highlighted ? _highlightBg : UIColor.clearColor;
}

- (void)handleTap {
    if (self.onTap) self.onTap();
}

@end

static __weak DKInstagramMoreSheetView *gActiveMoreSheet = nil;

@implementation DKInstagramMoreSheetView {
    UIView *_backdropView;
    UIView *_sheetContainer;
    UIVisualEffectView *_materialView;
    UIView *_grabberView;
    UIImageView *_coverImageView;
    NSString *_audioTitle;
    NSString *_audioSubtitle;
    NSString *_coverURL;
    UIImage *_coverImage;
    BOOL _dismissing;
    CGFloat _sheetHeight;
}

@synthesize sheetContainer = _sheetContainer;
@synthesize audioTitle = _audioTitle;

+ (instancetype)presentInWindow:(UIWindow *)window
                          style:(NSInteger)style
                     audioTitle:(NSString *)audioTitle
                  audioSubtitle:(NSString *)audioSubtitle
                     coverImage:(UIImage *)coverImage
                       coverURL:(NSString *)coverURL
                      configure:(void (^)(DKInstagramMoreSheetView *sheet))configure {
    if (!window) return nil;
    if (gActiveMoreSheet) {
        [gActiveMoreSheet dismissAnimated:NO completion:nil];
    }
    DKInstagramMoreSheetView *sheet = [[DKInstagramMoreSheetView alloc] initWithFrame:window.bounds
                                                                                style:style
                                                                           audioTitle:audioTitle
                                                                        audioSubtitle:audioSubtitle
                                                                           coverImage:coverImage
                                                                             coverURL:coverURL];
    sheet.overrideUserInterfaceStyle = DKInsResolvedViewInterfaceStyle(window);
    if (configure) configure(sheet);
    [sheet buildGroupedCards];
    [sheet layoutSheetFrames];
    [sheet loadCoverImageIfNeeded];
    gActiveMoreSheet = sheet;
    [window addSubview:sheet];
    [sheet presentAnimated:YES];
    return sheet;
}

- (instancetype)initWithFrame:(CGRect)frame
                        style:(NSInteger)style
                   audioTitle:(NSString *)audioTitle
                audioSubtitle:(NSString *)audioSubtitle
                   coverImage:(UIImage *)coverImage
                     coverURL:(NSString *)coverURL {
    if ((self = [super initWithFrame:frame])) {
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.backgroundColor = UIColor.clearColor;
        _audioTitle = audioTitle.length ? [audioTitle copy] : @"原创音频";
        _audioSubtitle = audioSubtitle.length ? [audioSubtitle copy] : @"音频 · 去听音乐";
        _coverImage = coverImage;
        _coverURL = [coverURL copy];

        _backdropView = [[UIView alloc] initWithFrame:self.bounds];
        _backdropView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _backdropView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.44];
        _backdropView.alpha = 0.0;
        UITapGestureRecognizer *dismissTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleBackdropTap)];
        [_backdropView addGestureRecognizer:dismissTap];
        [self addSubview:_backdropView];

        _sheetContainer = [[UIView alloc] init];
        _sheetContainer.backgroundColor = DKInsSheetDynamicColor(
            UIColor.whiteColor,
            [UIColor colorWithRed:28.0 / 255.0 green:28.0 / 255.0 blue:30.0 / 255.0 alpha:1.0]);
        _sheetContainer.layer.cornerRadius = 28.0;
        if (@available(iOS 13.0, *)) {
            _sheetContainer.layer.cornerCurve = kCACornerCurveContinuous;
        }
        _sheetContainer.layer.masksToBounds = YES;
        if (style == 1 || style == 2) {
            UIVisualEffect *effect = nil;
            if (@available(iOS 26.0, *)) {
                if (style == 1) effect = [UIGlassEffect effectWithStyle:UIGlassEffectStyleClear];
            }
            if (!effect) effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial];
            _backdropView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.22];
            _sheetContainer.backgroundColor = UIColor.clearColor;
            _materialView = [[UIVisualEffectView alloc] initWithEffect:effect];
            _materialView.userInteractionEnabled = NO;
            _materialView.layer.cornerRadius = _sheetContainer.layer.cornerRadius;
            _materialView.layer.cornerCurve = kCACornerCurveContinuous;
            _materialView.clipsToBounds = YES;
            [_sheetContainer addSubview:_materialView];
        }
        [self addSubview:_sheetContainer];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleSheetPan:)];
        [_sheetContainer addGestureRecognizer:pan];

        _grabberView = [[UIView alloc] init];
        _grabberView.backgroundColor = DKInsSheetDynamicColor(
            [UIColor colorWithWhite:0.55 alpha:0.50],
            [UIColor colorWithWhite:0.85 alpha:0.35]);
        _grabberView.layer.cornerRadius = 2.0;
        [_sheetContainer addSubview:_grabberView];
    }
    return self;
}

- (UIView *)makeGroupCard {
    UIView *card = [[UIView alloc] init];
    card.backgroundColor = DKInsSheetDynamicColor(
        [UIColor colorWithRed:244.0 / 255.0 green:245.0 / 255.0 blue:247.0 / 255.0 alpha:1.0],
        [UIColor colorWithRed:44.0 / 255.0 green:44.0 / 255.0 blue:46.0 / 255.0 alpha:1.0]);
    if (_materialView) {
        card.backgroundColor = DKInsSheetDynamicColor([UIColor colorWithWhite:1.0 alpha:0.54],
                                                      [UIColor colorWithWhite:0.08 alpha:0.50]);
    }
    card.layer.cornerRadius = 16.0;
    if (@available(iOS 13.0, *)) {
        card.layer.cornerCurve = kCACornerCurveContinuous;
    }
    card.layer.masksToBounds = YES;
    return card;
}

- (UIView *)makeHairlineDivider {
    UIView *line = [[UIView alloc] init];
    line.backgroundColor = DKInsSheetDynamicColor(
        [UIColor colorWithWhite:0.0 alpha:0.06],
        [UIColor colorWithWhite:1.0 alpha:0.08]);
    line.userInteractionEnabled = NO;
    return line;
}

- (DKInsSheetRowButton *)makeActionRowWithGlyph:(DKInsSheetGlyphKind)glyph
                                          title:(NSString *)title
                                    destructive:(BOOL)destructive
                                   actionGetter:(DKInsSheetActionBlock (^)(DKInstagramMoreSheetView *sheet))actionGetter {
    UIColor *hl = DKInsSheetDynamicColor(
        [UIColor colorWithWhite:0.0 alpha:0.06],
        [UIColor colorWithWhite:1.0 alpha:0.08]);
    UIColor *ink = destructive
        ? DKInsSheetDynamicColor(
            [UIColor colorWithRed:232.0 / 255.0 green:56.0 / 255.0 blue:68.0 / 255.0 alpha:1.0],
            [UIColor colorWithRed:1.0 green:69.0 / 255.0 blue:58.0 / 255.0 alpha:1.0])
        : DKInsSheetDynamicColor(
            [UIColor colorWithRed:18.0 / 255.0 green:18.0 / 255.0 blue:20.0 / 255.0 alpha:1.0],
            UIColor.whiteColor);

    DKInsSheetRowButton *row = [[DKInsSheetRowButton alloc] initWithHighlightColor:hl];
    row.accessibilityLabel = title;
    row.accessibilityTraits = UIAccessibilityTraitButton;

    UIImageView *iv = [[UIImageView alloc] initWithImage:DKInsRenderSheetGlyph(glyph, UIColor.whiteColor, 24.0)];
    iv.tintColor = ink;
    iv.contentMode = UIViewContentModeScaleAspectFit;
    iv.userInteractionEnabled = NO;
    iv.tag = 101;
    [row addSubview:iv];

    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = title;
    lbl.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightMedium];
    lbl.textColor = ink;
    lbl.userInteractionEnabled = NO;
    lbl.tag = 102;
    [row addSubview:lbl];

    __weak typeof(self) weakSelf = self;
    row.onTap = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        void (^cb)(void) = actionGetter ? actionGetter(s) : nil;
        [s dismissAnimated:YES completion:cb];
    };
    return row;
}

- (DKInsSheetRowButton *)makeAudioHeaderRow {
    UIColor *hl = DKInsSheetDynamicColor(
        [UIColor colorWithWhite:0.0 alpha:0.06],
        [UIColor colorWithWhite:1.0 alpha:0.08]);
    UIColor *ink = DKInsSheetDynamicColor(
        [UIColor colorWithRed:18.0 / 255.0 green:18.0 / 255.0 blue:20.0 / 255.0 alpha:1.0],
        UIColor.whiteColor);
    UIColor *subInk = DKInsSheetDynamicColor(
        [UIColor colorWithWhite:0.42 alpha:1.0],
        [UIColor colorWithWhite:0.65 alpha:1.0]);

    DKInsSheetRowButton *row = [[DKInsSheetRowButton alloc] initWithHighlightColor:hl];
    row.accessibilityLabel = [NSString stringWithFormat:@"去听音乐 %@", _audioTitle];
    row.accessibilityTraits = UIAccessibilityTraitButton;

    _coverImageView = [[UIImageView alloc] init];
    _coverImageView.contentMode = UIViewContentModeScaleAspectFill;
    _coverImageView.clipsToBounds = YES;
    _coverImageView.layer.cornerRadius = 9.0;
    _coverImageView.layer.borderWidth = 0.5;
    _coverImageView.layer.borderColor = DKInsSheetDynamicColor(
        [UIColor colorWithWhite:0.0 alpha:0.08],
        [UIColor colorWithWhite:1.0 alpha:0.12]).CGColor;
    _coverImageView.backgroundColor = DKInsSheetDynamicColor(
        [UIColor colorWithWhite:0.88 alpha:1.0],
        [UIColor colorWithWhite:0.24 alpha:1.0]);
    _coverImageView.tintColor = subInk;
    _coverImageView.image = _coverImage ?: DKInsRenderSheetGlyph(DKInsSheetGlyphMusicNote, UIColor.whiteColor, 22.0);
    if (!_coverImage) _coverImageView.contentMode = UIViewContentModeCenter;
    _coverImageView.userInteractionEnabled = NO;
    _coverImageView.tag = 201;
    [row addSubview:_coverImageView];

    UILabel *titleLbl = [[UILabel alloc] init];
    titleLbl.text = _audioTitle;
    titleLbl.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    titleLbl.textColor = ink;
    titleLbl.lineBreakMode = NSLineBreakByTruncatingTail;
    titleLbl.userInteractionEnabled = NO;
    titleLbl.tag = 202;
    [row addSubview:titleLbl];

    UILabel *subLbl = [[UILabel alloc] init];
    subLbl.text = _audioSubtitle;
    subLbl.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightRegular];
    subLbl.textColor = subInk;
    subLbl.lineBreakMode = NSLineBreakByTruncatingTail;
    subLbl.userInteractionEnabled = NO;
    subLbl.tag = 203;
    [row addSubview:subLbl];

    __weak typeof(self) weakSelf = self;
    row.onTap = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        __strong typeof(weakSelf) s = weakSelf;
        void (^cb)(void) = s.onTapMusic;
        [s dismissAnimated:YES completion:cb];
    };
    return row;
}

- (void)buildGroupedCards {
    // 分组 1：音频头（去听音乐）+ 拍同款 + 合拍和拼接（与图三/图四第一段卡片一致）
    UIView *card1 = [self makeGroupCard];
    card1.tag = 301;
    DKInsSheetRowButton *audioRow = [self makeAudioHeaderRow];
    audioRow.tag = 401;
    DKInsSheetRowButton *duetRow = [self makeActionRowWithGlyph:DKInsSheetGlyphDuet title:@"合拍和拼接" destructive:NO
        actionGetter:^DKInsSheetActionBlock(DKInstagramMoreSheetView *s) { return s.onTapDuet; }];
    duetRow.tag = 403;
    [card1 addSubview:audioRow];
    [card1 addSubview:[self makeHairlineDivider]];
    if (self.onTapShootSame) {
        DKInsSheetRowButton *shootRow = [self makeActionRowWithGlyph:DKInsSheetGlyphShootSame title:@"拍同款" destructive:NO
            actionGetter:^DKInsSheetActionBlock(DKInstagramMoreSheetView *s) { return s.onTapShootSame; }];
        shootRow.tag = 402;
        [card1 addSubview:shootRow];
        [card1 addSubview:[self makeHairlineDivider]];
    }
    [card1 addSubview:duetRow];
    [_sheetContainer addSubview:card1];

    // 分组 2：听抖音 + 保存视频 + 播放与更多选项（与图三/图四中段卡片一致）
    UIView *card2 = [self makeGroupCard];
    card2.tag = 302;
    DKInsSheetRowButton *listenRow = [self makeActionRowWithGlyph:DKInsSheetGlyphListen title:@"听抖音" destructive:NO
        actionGetter:^DKInsSheetActionBlock(DKInstagramMoreSheetView *s) { return s.onTapListenDouyin; }];
    listenRow.tag = 404;
    DKInsSheetRowButton *saveRow = [self makeActionRowWithGlyph:DKInsSheetGlyphSave title:@"保存视频" destructive:NO
        actionGetter:^DKInsSheetActionBlock(DKInstagramMoreSheetView *s) { return s.onTapSaveMedia; }];
    saveRow.tag = 405;
    DKInsSheetRowButton *playRow = [self makeActionRowWithGlyph:DKInsSheetGlyphPlayback title:@"播放与更多选项" destructive:NO
        actionGetter:^DKInsSheetActionBlock(DKInstagramMoreSheetView *s) { return s.onTapMoreNative; }];
    playRow.tag = 406;
    if (self.onTapListenDouyin) {
        [card2 addSubview:listenRow];
        [card2 addSubview:[self makeHairlineDivider]];
    }
    [card2 addSubview:saveRow];
    [card2 addSubview:[self makeHairlineDivider]];
    [card2 addSubview:playRow];
    [_sheetContainer addSubview:card2];

    // 分组 3：不感兴趣 + 举报（红字，与图三/图四末段卡片一致）
    UIView *card3 = [self makeGroupCard];
    card3.tag = 303;
    DKInsSheetRowButton *dislikeRow = [self makeActionRowWithGlyph:DKInsSheetGlyphDislike title:@"不感兴趣" destructive:NO
        actionGetter:^DKInsSheetActionBlock(DKInstagramMoreSheetView *s) { return s.onTapDislike; }];
    dislikeRow.tag = 407;
    DKInsSheetRowButton *reportRow = [self makeActionRowWithGlyph:DKInsSheetGlyphReport title:@"举报" destructive:YES
        actionGetter:^DKInsSheetActionBlock(DKInstagramMoreSheetView *s) { return s.onTapReport; }];
    reportRow.tag = 408;
    [card3 addSubview:dislikeRow];
    [card3 addSubview:[self makeHairlineDivider]];
    [card3 addSubview:reportRow];
    [_sheetContainer addSubview:card3];
}

- (void)layoutRowSubviews:(UIView *)row width:(CGFloat)w height:(CGFloat)h {
    if (row.tag == 401) {
        UIView *cover = [row viewWithTag:201];
        UIView *title = [row viewWithTag:202];
        UIView *sub = [row viewWithTag:203];
        CGFloat coverSide = 40.0;
        cover.frame = CGRectMake(16.0, (h - coverSide) * 0.5, coverSide, coverSide);
        CGFloat textX = CGRectGetMaxX(cover.frame) + 12.0;
        CGFloat textW = MAX(60.0, w - textX - 16.0);
        title.frame = CGRectMake(textX, 13.0, textW, 20.0);
        sub.frame = CGRectMake(textX, 34.0, textW, 17.0);
    } else {
        UIView *iv = [row viewWithTag:101];
        UIView *lbl = [row viewWithTag:102];
        iv.frame = CGRectMake(18.0, (h - 24.0) * 0.5, 24.0, 24.0);
        CGFloat textX = CGRectGetMaxX(iv.frame) + 14.0;
        lbl.frame = CGRectMake(textX, 0.0, MAX(60.0, w - textX - 16.0), h);
    }
}

- (void)layoutCard:(UIView *)card width:(CGFloat)w rowHeights:(NSArray<NSNumber *> *)heights {
    CGFloat y = 0.0;
    NSUInteger rowIdx = 0;
    for (UIView *sub in card.subviews) {
        if ([sub isKindOfClass:DKInsSheetRowButton.class]) {
            CGFloat rh = (rowIdx < heights.count) ? heights[rowIdx].doubleValue : 50.0;
            sub.frame = CGRectMake(0.0, y, w, rh);
            [self layoutRowSubviews:sub width:w height:rh];
            y += rh;
            rowIdx++;
        } else {
            // 分割线
            sub.frame = CGRectMake(54.0, y, MAX(0.0, w - 54.0), 0.5);
            y += 0.5;
        }
    }
}

- (void)layoutSheetFrames {
    CGFloat boundsW = CGRectGetWidth(self.bounds);
    CGFloat boundsH = CGRectGetHeight(self.bounds);
    if (boundsW <= 1.0 || boundsH <= 1.0) return;

    CGFloat sideInset = 10.0;
    CGFloat sheetW = MIN(420.0, boundsW - sideInset * 2.0);
    CGFloat innerPad = 14.0;
    CGFloat cardW = sheetW - innerPad * 2.0;

    CGFloat y = 10.0;
    _grabberView.frame = CGRectMake((sheetW - 38.0) * 0.5, y, 38.0, 4.0);
    y += 18.0;

    UIView *card1 = [_sheetContainer viewWithTag:301];
    NSArray<NSNumber *> *h1 = [card1 viewWithTag:402] ? @[ @64.0, @50.0, @50.0 ] : @[ @64.0, @50.0 ];
    CGFloat c1H = 64.0 + (h1.count - 1) * 50.5;
    card1.frame = CGRectMake(innerPad, y, cardW, c1H);
    [self layoutCard:card1 width:cardW rowHeights:h1];
    y += c1H + 12.0;

    UIView *card2 = [_sheetContainer viewWithTag:302];
    NSArray<NSNumber *> *h2 = self.onTapListenDouyin ? @[ @50.0, @50.0, @50.0 ] : @[ @50.0, @50.0 ];
    CGFloat c2H = h2.count * 50.5 - .5;
    card2.frame = CGRectMake(innerPad, y, cardW, c2H);
    [self layoutCard:card2 width:cardW rowHeights:h2];
    y += c2H + 12.0;

    UIView *card3 = [_sheetContainer viewWithTag:303];
    NSArray<NSNumber *> *h3 = @[ @50.0, @50.0 ];
    CGFloat c3H = 50.0 + 0.5 + 50.0;
    card3.frame = CGRectMake(innerPad, y, cardW, c3H);
    [self layoutCard:card3 width:cardW rowHeights:h3];
    y += c3H + 16.0;

    _sheetHeight = y;
    CGFloat safeBot = self.safeAreaInsets.bottom;
    if (safeBot < 1.0 && self.window) safeBot = self.window.safeAreaInsets.bottom;
    CGFloat bottomMargin = MAX(12.0, safeBot);
    CGFloat sheetX = (boundsW - sheetW) * 0.5;
    CGFloat sheetY = boundsH - bottomMargin - _sheetHeight;
    _sheetContainer.bounds = CGRectMake(0.0, 0.0, sheetW, _sheetHeight);
    _materialView.frame = _sheetContainer.bounds;
    _sheetContainer.center = CGPointMake(sheetX + sheetW * 0.5, sheetY + _sheetHeight * 0.5);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!_dismissing && CGAffineTransformIsIdentity(_sheetContainer.transform)) {
        [self layoutSheetFrames];
    }
}

- (void)loadCoverImageIfNeeded {
    if (_coverImage || !_coverURL.length) return;
    UIImage *cached = [DKInsSheetCoverCache() objectForKey:_coverURL];
    if (cached) {
        _coverImageView.contentMode = UIViewContentModeScaleAspectFill;
        _coverImageView.image = cached;
        return;
    }
    NSURL *url = [NSURL URLWithString:_coverURL];
    if (!url) return;
    NSString *key = [_coverURL copy];
    __weak typeof(self) weakSelf = self;
    [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, __unused NSURLResponse *r, NSError *e) {
        if (e || data.length == 0) return;
        UIImage *img = [UIImage imageWithData:data];
        if (!img) return;
        [DKInsSheetCoverCache() setObject:img forKey:key];
        dispatch_async(dispatch_get_main_queue(), ^{
            DKInstagramMoreSheetView *s = weakSelf;
            if (!s || !s->_coverImageView) return;
            s->_coverImageView.contentMode = UIViewContentModeScaleAspectFill;
            s->_coverImageView.image = img;
        });
    }] resume];
}

- (void)presentAnimated:(BOOL)animated {
    [self layoutSheetFrames];
    CGFloat offY = MAX(180.0, _sheetHeight * 0.42);
    if (!animated || UIAccessibilityIsReduceMotionEnabled()) {
        _backdropView.alpha = 1.0;
        _sheetContainer.transform = CGAffineTransformIdentity;
        return;
    }
    _backdropView.alpha = 0.0;
    _sheetContainer.transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(0.0, offY), 0.935, 0.915);
    [UIView animateWithDuration:0.34
                          delay:0.0
         usingSpringWithDamping:0.76
          initialSpringVelocity:0.35
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        self->_backdropView.alpha = 1.0;
        self->_sheetContainer.transform = CGAffineTransformIdentity;
    } completion:nil];

    for (NSInteger idx = 0; idx < 3; idx++) {
        UIView *card = [_sheetContainer viewWithTag:(301 + idx)];
        if (!card) continue;
        card.alpha = 0.0;
        card.transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(0.0, 16.0), 0.94, 0.94);
        [UIView animateWithDuration:0.32
                              delay:0.022 * (double)idx
             usingSpringWithDamping:0.78
              initialSpringVelocity:0.2
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            card.alpha = 1.0;
            card.transform = CGAffineTransformIdentity;
        } completion:nil];
    }
}

- (void)dismissAnimated:(BOOL)animated completion:(void (^)(void))completion {
    if (_dismissing) return;
    _dismissing = YES;
    if (gActiveMoreSheet == self) gActiveMoreSheet = nil;
    CGFloat offY = _sheetHeight + 48.0;
    if (!animated || UIAccessibilityIsReduceMotionEnabled()) {
        [self removeFromSuperview];
        if (completion) completion();
        return;
    }
    [UIView animateWithDuration:0.20
                          delay:0.0
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        self->_backdropView.alpha = 0.0;
        self->_sheetContainer.transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(0.0, offY), 0.94, 0.92);
    } completion:^(__unused BOOL finished) {
        [self removeFromSuperview];
        if (completion) completion();
    }];
}

- (void)handleBackdropTap {
    [self dismissAnimated:YES completion:nil];
}

- (void)handleSheetPan:(UIPanGestureRecognizer *)pan {
    CGPoint trans = [pan translationInView:self];
    CGPoint vel = [pan velocityInView:self];
    if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat ty = trans.y >= 0.0 ? trans.y : (trans.y * 0.16);
        _sheetContainer.transform = CGAffineTransformMakeTranslation(0.0, ty);
        CGFloat frac = MAX(0.0, MIN(1.0, ty / MAX(120.0, _sheetHeight)));
        _backdropView.alpha = 1.0 - frac * 0.75;
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        if (trans.y > 76.0 || vel.y > 540.0) {
            [self dismissAnimated:YES completion:nil];
        } else {
            [UIView animateWithDuration:0.28
                                  delay:0.0
                 usingSpringWithDamping:0.92
                  initialSpringVelocity:0.0
                                options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                             animations:^{
                self->_backdropView.alpha = 1.0;
                self->_sheetContainer.transform = CGAffineTransformIdentity;
            } completion:nil];
        }
    }
}

@end
