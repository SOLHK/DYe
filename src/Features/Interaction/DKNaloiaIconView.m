//
//  DKNaloiaIconView.m
//  DYKiller / Dye
//
//  严格还原 Naloia 附件四款 SVG 矢量路径，采用分层 CAShapeLayer / CAKeyframeAnimation / CASpringAnimation
//  与 even-odd 透明镂空路径实现独立开闭、心跳扫描与按压动画；与外层液态玻璃完全解耦。
//

#import "DKNaloiaIconView.h"
#import "DKNaloiaIconMotion.h"
#import "DKRefreshRateCoordinator.h"
#import "DKTabBarIconDraw.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>

// 附件原始 SVG 路径（原始 64×64 局部坐标系，经各自 SVG transform + 光学居中映射到 88×88 viewBox）。
static const char *const kDKNaloiaFavoriteMainPath =
    "M36 12C39 12 39 18 41 23Q45 32 56 35Q62 37 56 40Q45 43 41 52C39 58 39 63 36 63"
    "C33 63 33 57 31 52Q27 43 16 40Q10 37 16 35Q27 32 31 23C33 18 33 12 36 12Z";
static const char *const kDKNaloiaFavoriteCompanionPath =
    "M13 2Q15 10 23 12Q25 13 23 14Q15 16 13 24Q12 26 11 24Q9 16 1 14Q-1 13 1 12Q9 10 11 2Q12 0 13 2Z";
static const char *const kDKNaloiaCommentLeftPath =
    "M21 13C12 13 8 20 8 28C8 35 13 40 21 39C20 44 16 48 12 51Q10 54 15 53C28 49 31 36 31 25C31 17 27 13 21 13Z";
static const char *const kDKNaloiaCommentRightPath =
    "M46 13C37 13 33 20 33 28C33 35 38 40 46 39C45 44 41 48 37 51Q35 54 40 53C53 49 56 36 56 25C56 17 52 13 46 13Z";
static const char *const kDKNaloiaLikeOuterPath =
    "M10 18C19 9 29 18 32 25C35 18 45 9 54 18C66 32 43 50 32 57C21 50-2 32 10 18Z";
static const char *const kDKNaloiaLikeStaticCutoutPath =
    "M15 29Q12 29 12 33Q12 37 16 37H24L30 29L36 44L43 34H49Q53 34 53 30H39L37 33L32 21Q30 18 27 23L21 29Z";
static const char *const kDKNaloiaShareOuterPath =
    "M8 26Q5 22 11 23C28 25 40 17 53 9Q59 5 57 13L48 46Q46 53 41 48L32 37L19 49Q14 53 16 46L23 34Z";
static const char *const kDKNaloiaShareCutoutPath =
    "M25 28Q22 30 25 32Q26 33 28 32L48 20Q51 18 49 16Q48 15 46 16Z";

// 四款右侧交互图标的视觉体量统一缩放比：
// 点赞(50.8×42.8) / 评论(49.9×41.8 @1.04×) / 收藏繁星(主星高43.9、总宽50.7 @0.86×) / 分享(50.5×42.8)，四键列宽与视觉重心完全一致。
static const CGFloat kDKNaloiaFavoriteScale = 0.86;
static const CGFloat kDKNaloiaCommentScale  = 1.04;

// 各元素在 88×88 viewBox 下的几何锚点（44 + (rawCenter - 32) * scale + optical），使路径围绕自身视觉中心缩放与旋转。
static const CGPoint kDKNaloiaFavMainCenter      = { 44.0 + (36.0 - 32.0) * 0.86 + DKNaloiaFavoriteOpticalDX,
                                                     44.0 + (37.5 - 32.0) * 0.86 + DKNaloiaFavoriteOpticalDY };
static const CGPoint kDKNaloiaFavCompanionCenter = { 44.0 + (12.0 - 32.0) * 0.86 + DKNaloiaFavoriteOpticalDX,
                                                     44.0 + (13.0 - 32.0) * 0.86 + DKNaloiaFavoriteOpticalDY };
static const CGPoint kDKNaloiaFavDotCenter       = { 44.0 + (52.0 - 32.0) * 0.86 + DKNaloiaFavoriteOpticalDX,
                                                     44.0 + (9.0 - 32.0)  * 0.86 + DKNaloiaFavoriteOpticalDY };
static const CGPoint kDKNaloiaCommentLeftCenter  = { 44.0 + (19.5 - 32.0) * 1.04 + DKNaloiaCommentOpticalDX,
                                                     44.0 + (33.25 - 32.0) * 1.04 + DKNaloiaCommentOpticalDY };
static const CGPoint kDKNaloiaCommentRightCenter = { 44.0 + (44.5 - 32.0) * 1.04 + DKNaloiaCommentOpticalDX,
                                                     44.0 + (33.25 - 32.0) * 1.04 + DKNaloiaCommentOpticalDY };
static const CGPoint kDKNaloiaLikeHeartCenter    = { 44.0 + DKNaloiaLikeOpticalDX, 45.0 + DKNaloiaLikeOpticalDY };
static const CGPoint kDKNaloiaSharePlaneCenter   = { 44.2 + DKNaloiaShareOpticalDX, 41.0 + DKNaloiaShareOpticalDY };

#pragma mark - 共享静态路径缓存（88×88 viewBox 局部坐标，以元素视觉中心为原点）

static CGAffineTransform DKNaloiaSVGTransform(CGFloat svgScale, CGFloat opticalDX, CGFloat opticalDY, CGPoint pivot) {
    // SVG: translate(44 + opticalDX, 44 + opticalDY) scale(svgScale) translate(-32, -32)，再减去元素锚点 pivot。
    CGAffineTransform t = CGAffineTransformMakeTranslation(44.0 + opticalDX - pivot.x, 44.0 + opticalDY - pivot.y);
    t = CGAffineTransformScale(t, svgScale, svgScale);
    t = CGAffineTransformTranslate(t, -32.0, -32.0);
    return t;
}

static CGPathRef DKNaloiaTransformedSVGPath(const char *data, CGAffineTransform xform) {
    CGPathRef raw = DKSVGPathCreate(data);
    if (!raw) return NULL;
    CGPathRef out = CGPathCreateCopyByTransformingPath(raw, &xform);
    CGPathRelease(raw);
    return out;
}

typedef struct {
    CGPathRef favMain;
    CGPathRef favCompanion;
    CGPathRef favDot;
    CGPathRef commentLeft;
    CGPathRef commentRight;
    CGPathRef likeOuter;      // 仅外部爱心（以心中心为原点）
    CGPathRef likeStaticFull; // 外部爱心 + 原始静态心电镂空（even-odd）
    CGPathRef shareFull;      // 外部飞梭 + 折翼镂空（even-odd）
} DKNaloiaStaticPaths;

static const DKNaloiaStaticPaths *DKNaloiaGetStaticPaths(void) {
    static DKNaloiaStaticPaths paths;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // 收藏·繁星：按 0.86× 与点赞心弦、评论双语、分享飞梭统一视觉尺寸（避免原先 1.15× 偏大压字）。
        paths.favMain = DKNaloiaTransformedSVGPath(kDKNaloiaFavoriteMainPath,
            DKNaloiaSVGTransform(kDKNaloiaFavoriteScale, DKNaloiaFavoriteOpticalDX, DKNaloiaFavoriteOpticalDY, kDKNaloiaFavMainCenter));
        paths.favCompanion = DKNaloiaTransformedSVGPath(kDKNaloiaFavoriteCompanionPath,
            DKNaloiaSVGTransform(kDKNaloiaFavoriteScale, DKNaloiaFavoriteOpticalDX, DKNaloiaFavoriteOpticalDY, kDKNaloiaFavCompanionCenter));
        CGFloat dotR = 3.5 * kDKNaloiaFavoriteScale;
        paths.favDot = CGPathCreateWithEllipseInRect(CGRectMake(-dotR, -dotR, dotR * 2.0, dotR * 2.0), NULL);

        // 评论·双语引号：1.04× 光学微调补齐与心弦、飞梭的视觉宽度。
        paths.commentLeft = DKNaloiaTransformedSVGPath(kDKNaloiaCommentLeftPath,
            DKNaloiaSVGTransform(kDKNaloiaCommentScale, DKNaloiaCommentOpticalDX, DKNaloiaCommentOpticalDY, kDKNaloiaCommentLeftCenter));
        paths.commentRight = DKNaloiaTransformedSVGPath(kDKNaloiaCommentRightPath,
            DKNaloiaSVGTransform(kDKNaloiaCommentScale, DKNaloiaCommentOpticalDX, DKNaloiaCommentOpticalDY, kDKNaloiaCommentRightCenter));

        // 点赞·心弦
        CGAffineTransform likeXform = DKNaloiaSVGTransform(1.0, DKNaloiaLikeOpticalDX, DKNaloiaLikeOpticalDY, kDKNaloiaLikeHeartCenter);
        paths.likeOuter = DKNaloiaTransformedSVGPath(kDKNaloiaLikeOuterPath, likeXform);
        CGPathRef likeCut = DKNaloiaTransformedSVGPath(kDKNaloiaLikeStaticCutoutPath, likeXform);
        CGMutablePathRef likeCombined = CGPathCreateMutableCopy(paths.likeOuter);
        if (likeCut) {
            CGPathAddPath(likeCombined, NULL, likeCut);
            CGPathRelease(likeCut);
        }
        paths.likeStaticFull = likeCombined;

        // 分享·折翼飞梭
        CGAffineTransform shareXform = DKNaloiaSVGTransform(1.0, DKNaloiaShareOpticalDX, DKNaloiaShareOpticalDY, kDKNaloiaSharePlaneCenter);
        CGPathRef shareOuter = DKNaloiaTransformedSVGPath(kDKNaloiaShareOuterPath, shareXform);
        CGPathRef shareCut = DKNaloiaTransformedSVGPath(kDKNaloiaShareCutoutPath, shareXform);
        CGMutablePathRef shareCombined = CGPathCreateMutableCopy(shareOuter);
        if (shareOuter) CGPathRelease(shareOuter);
        if (shareCut) {
            CGPathAddPath(shareCombined, NULL, shareCut);
            CGPathRelease(shareCut);
        }
        paths.shareFull = shareCombined;
    });
    return &paths;
}

static UIColor *DKNaloiaWhiteColor(void) {
    return [UIColor colorWithRed:1.0 green:1.0 blue:1.0 alpha:1.0];
}

static UIColor *DKNaloiaFavoriteBlueColor(void) {
    return [UIColor colorWithRed:DKNaloiaFavoriteBlueR green:DKNaloiaFavoriteBlueG blue:DKNaloiaFavoriteBlueB alpha:1.0];
}

static UIColor *DKNaloiaLikeRedColor(void) {
    return [UIColor colorWithRed:DKNaloiaLikeRedR green:DKNaloiaLikeRedG blue:DKNaloiaLikeRedB alpha:1.0];
}

// 构造由外轮廓 + 动态心电波透明镂空组成的 even-odd CGPath（元素锚点局部坐标系）。
static CGPathRef DKNaloiaCreateDynamicLikePath(const DKNaloiaLikeFrame *frame) {
    const DKNaloiaStaticPaths *paths = DKNaloiaGetStaticPaths();
    if (!paths->likeOuter) return NULL;
    CGMutablePathRef combined = CGPathCreateMutableCopy(paths->likeOuter);

    // 原始 64 空间到心中心局部坐标的平移：44 + optical - pivot - 32 = 12 + optical - pivot。
    CGFloat ox = 12.0 + DKNaloiaLikeOpticalDX - kDKNaloiaLikeHeartCenter.x;
    CGFloat oy = 12.0 + DKNaloiaLikeOpticalDY - kDKNaloiaLikeHeartCenter.y;

    const int n = DKNaloiaECGSampleCount;
    CGFloat x0 = ox + frame->sampleX[0];
    CGFloat top0 = oy + frame->topY[0];
    CGFloat bot0 = oy + frame->bottomY[0];
    CGFloat mid0 = (top0 + bot0) * 0.5;
    CGFloat capL = MAX(1.2, (bot0 - top0) * 0.45);

    CGFloat xN = ox + frame->sampleX[n - 1];
    CGFloat topN = oy + frame->topY[n - 1];
    CGFloat botN = oy + frame->bottomY[n - 1];
    CGFloat midN = (topN + botN) * 0.5;
    CGFloat capR = MAX(1.2, (botN - topN) * 0.45);

    // 上缘左 -> 右
    CGPathMoveToPoint(combined, NULL, x0, top0);
    for (int i = 1; i < n; i++) {
        CGPathAddLineToPoint(combined, NULL, ox + frame->sampleX[i], oy + frame->topY[i]);
    }
    // 右端圆角帽
    CGPathAddQuadCurveToPoint(combined, NULL, xN + capR, midN, xN, botN);
    // 下缘右 -> 左
    for (int i = n - 2; i >= 0; i--) {
        CGPathAddLineToPoint(combined, NULL, ox + frame->sampleX[i], oy + frame->bottomY[i]);
    }
    // 左端圆角帽闭合
    CGPathAddQuadCurveToPoint(combined, NULL, x0 - capL, mid0, x0, top0);
    CGPathCloseSubpath(combined);
    return combined;
}

#pragma mark - 弱引用 CADisplayLink 代理（防止循环引用内存泄漏）

@interface DKNaloiaDisplayLinkProxy : NSObject
@property (nonatomic, weak) DKNaloiaIconView *target;
- (void)tick:(CADisplayLink *)link;
@end

@interface DKNaloiaIconView ()
- (void)dk_stepLikeAnimation:(CADisplayLink *)link;
@end

@implementation DKNaloiaDisplayLinkProxy
- (void)tick:(CADisplayLink *)link {
    DKNaloiaIconView *view = self.target;
    if (!view) {
        [link invalidate];
        return;
    }
    [view dk_stepLikeAnimation:link];
}
@end

#pragma mark - 核心动画工具

static void DKNaloiaConfigureHighFPS(CAAnimation *anim, CALayer *targetLayer, CFTimeInterval delay) {
    if (!anim) return;
    if (@available(iOS 15.0, *)) {
        anim.preferredFrameRateRange = CAFrameRateRangeMake(80.0f, 120.0f, 120.0f);
    }
    if (delay > 0.0) {
        CFTimeInterval base = targetLayer
            ? [targetLayer convertTime:CACurrentMediaTime() fromLayer:nil]
            : CACurrentMediaTime();
        anim.beginTime = base + delay;
    }
}

static CAKeyframeAnimation *DKNaloiaKeyframe(CALayer *targetLayer, NSString *keyPath, NSArray *values,
                                             NSArray<NSNumber *> *times, CFTimeInterval duration, CFTimeInterval delay) {
    CAKeyframeAnimation *anim = [CAKeyframeAnimation animationWithKeyPath:keyPath];
    anim.values = values;
    anim.keyTimes = times;
    anim.duration = duration;
    anim.calculationMode = kCAAnimationCubic;
    anim.fillMode = kCAFillModeBackwards;
    anim.removedOnCompletion = YES;
    DKNaloiaConfigureHighFPS(anim, targetLayer, delay);
    return anim;
}

static NSValue *DKNaloiaTransformValue(CGFloat tx, CGFloat ty, CGFloat sx, CGFloat sy, CGFloat degrees) {
    CATransform3D t = CATransform3DIdentity;
    if (tx != 0.0 || ty != 0.0) t = CATransform3DTranslate(t, tx, ty, 0.0);
    if (degrees != 0.0) t = CATransform3DRotate(t, degrees * (CGFloat)M_PI / 180.0, 0.0, 0.0, 1.0);
    if (sx != 1.0 || sy != 1.0) t = CATransform3DScale(t, sx, sy, 1.0);
    return [NSValue valueWithCATransform3D:t];
}

#pragma mark - DKNaloiaIconView

@implementation DKNaloiaIconView {
    CALayer *_pressLayer;
    CALayer *_canvasLayer;

    // 收藏三独立层
    CAShapeLayer *_favMainLayer;
    CAShapeLayer *_favCompanionLayer;
    CAShapeLayer *_favDotLayer;

    // 评论双独立层
    CAShapeLayer *_commentLeftLayer;
    CAShapeLayer *_commentRightLayer;

    // 点赞心弦动态 even-odd 层
    CAShapeLayer *_likeHeartLayer;
    CADisplayLink *_likeDisplayLink;
    CFTimeInterval _likeStartTime;
    CFTimeInterval _likeDuration;
    BOOL _likeTargetActive;
    BOOL _likeAnchoredVSync;
    double _likeColorR, _likeColorG, _likeColorB;
    double _likeFromR, _likeFromG, _likeFromB;

    // 分享折翼飞梭层
    CAShapeLayer *_sharePlaneLayer;

    BOOL _pressed;
    BOOL _observingLifecycle;
}

- (instancetype)initWithKind:(DKNaloiaIconKind)kind {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.userInteractionEnabled = NO;
    self.backgroundColor = UIColor.clearColor;
    self.opaque = NO;
    self.clipsToBounds = NO;
    self.layer.masksToBounds = NO;

    _pressLayer = [CALayer layer];
    _pressLayer.masksToBounds = NO;
    [self.layer addSublayer:_pressLayer];

    _canvasLayer = [CALayer layer];
    _canvasLayer.masksToBounds = NO;
    _canvasLayer.bounds = CGRectMake(0.0, 0.0, DKNaloiaViewBoxSize, DKNaloiaViewBoxSize);
    [_pressLayer addSublayer:_canvasLayer];

    _likeColorR = _likeColorG = _likeColorB = 1.0;

    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(dk_didEnterBackground)
                                               name:UIApplicationDidEnterBackgroundNotification
                                             object:nil];
    _observingLifecycle = YES;

    [self configureKind:kind active:NO];
    return self;
}

- (void)dealloc {
    [_likeDisplayLink invalidate];
    _likeDisplayLink = nil;
    if (_observingLifecycle) {
        [NSNotificationCenter.defaultCenter removeObserver:self];
    }
}

- (void)dk_didEnterBackground {
    [self stopAnimationsAndRestoreStatic];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) {
        [self stopAnimationsAndRestoreStatic];
    }
}

// Feed 右侧图标有效画布基数：原 88×88 viewBox 四周自带约 27% 动画留白，在 36pt 槽位中按 60.0 映射
// （等比放大 1.467×，严格保留四款 SVG 造型与繁星 1.15× 相对比例），使视觉体量与上方 48pt 头像、下方 44pt 音乐圆盘统一协调。
static const CGFloat kDKNaloiaFeedEffectiveViewBox = 60.0;

- (void)dk_layoutCanvasLayers {
    CGSize size = self.bounds.size;
    if (!isfinite(size.width) || !isfinite(size.height) || size.width <= 0.0 || size.height <= 0.0) return;

    CGFloat side = MIN(size.width, size.height);
    CGFloat scale = side / kDKNaloiaFeedEffectiveViewBox;
    CGPoint center = CGPointMake(size.width * 0.5, size.height * 0.5);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _pressLayer.bounds = CGRectMake(0.0, 0.0, size.width, size.height);
    _pressLayer.position = center;
    _canvasLayer.position = center;
    _canvasLayer.transform = CATransform3DMakeScale(scale, scale, 1.0);
    [CATransaction commit];
}

- (void)setBounds:(CGRect)bounds {
    BOOL changed = !CGSizeEqualToSize(self.bounds.size, bounds.size);
    [super setBounds:bounds];
    if (changed) [self dk_layoutCanvasLayers];
}

- (void)setFrame:(CGRect)frame {
    BOOL changed = !CGSizeEqualToSize(self.frame.size, frame.size);
    [super setFrame:frame];
    if (changed) [self dk_layoutCanvasLayers];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self dk_layoutCanvasLayers];
}

#pragma mark - 图层构建

- (CAShapeLayer *)dk_makeShapeLayerWithPath:(CGPathRef)path position:(CGPoint)position evenOdd:(BOOL)evenOdd {
    CAShapeLayer *layer = [CAShapeLayer layer];
    layer.path = path;
    layer.position = position;
    layer.fillColor = DKNaloiaWhiteColor().CGColor;
    layer.strokeColor = NULL;
    layer.lineWidth = 0.0;
    layer.shadowOpacity = 0.0;
    layer.fillRule = evenOdd ? kCAFillRuleEvenOdd : kCAFillRuleNonZero;
    layer.contentsScale = UIScreen.mainScreen.scale;
    return layer;
}

- (void)dk_clearSublayers {
    [self dk_stopLikeDisplayLink];
    for (CALayer *sub in [_canvasLayer.sublayers copy]) {
        [sub removeAllAnimations];
        [sub removeFromSuperlayer];
    }
    _favMainLayer = nil;
    _favCompanionLayer = nil;
    _favDotLayer = nil;
    _commentLeftLayer = nil;
    _commentRightLayer = nil;
    _likeHeartLayer = nil;
    _sharePlaneLayer = nil;
}

- (void)configureKind:(DKNaloiaIconKind)kind active:(BOOL)active {
    if (_kind == kind) {
        [self setActive:active animated:NO];
        return;
    }
    _kind = kind;
    _active = active;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self dk_clearSublayers];
    const DKNaloiaStaticPaths *paths = DKNaloiaGetStaticPaths();
    switch (kind) {
        case DKNaloiaIconKindFavorite:
            _favMainLayer = [self dk_makeShapeLayerWithPath:paths->favMain position:kDKNaloiaFavMainCenter evenOdd:NO];
            _favCompanionLayer = [self dk_makeShapeLayerWithPath:paths->favCompanion position:kDKNaloiaFavCompanionCenter evenOdd:NO];
            _favDotLayer = [self dk_makeShapeLayerWithPath:paths->favDot position:kDKNaloiaFavDotCenter evenOdd:NO];
            [_canvasLayer addSublayer:_favMainLayer];
            [_canvasLayer addSublayer:_favCompanionLayer];
            [_canvasLayer addSublayer:_favDotLayer];
            break;
        case DKNaloiaIconKindComment:
            _commentLeftLayer = [self dk_makeShapeLayerWithPath:paths->commentLeft position:kDKNaloiaCommentLeftCenter evenOdd:NO];
            _commentRightLayer = [self dk_makeShapeLayerWithPath:paths->commentRight position:kDKNaloiaCommentRightCenter evenOdd:NO];
            [_canvasLayer addSublayer:_commentLeftLayer];
            [_canvasLayer addSublayer:_commentRightLayer];
            break;
        case DKNaloiaIconKindLike:
            _likeHeartLayer = [self dk_makeShapeLayerWithPath:paths->likeStaticFull position:kDKNaloiaLikeHeartCenter evenOdd:YES];
            [_canvasLayer addSublayer:_likeHeartLayer];
            break;
        case DKNaloiaIconKindShare:
            _sharePlaneLayer = [self dk_makeShapeLayerWithPath:paths->shareFull position:kDKNaloiaSharePlaneCenter evenOdd:YES];
            [_canvasLayer addSublayer:_sharePlaneLayer];
            break;
        case DKNaloiaIconKindNone:
            break;
    }
    [self dk_applyStaticAppearance];
    [CATransaction commit];
}

- (void)dk_applyStaticAppearance {
    const DKNaloiaStaticPaths *paths = DKNaloiaGetStaticPaths();
    if (_kind == DKNaloiaIconKindFavorite) {
        CGColorRef color = (_active ? DKNaloiaFavoriteBlueColor() : DKNaloiaWhiteColor()).CGColor;
        _favMainLayer.fillColor = color;
        _favCompanionLayer.fillColor = color;
        _favDotLayer.fillColor = color;
        _favMainLayer.transform = CATransform3DIdentity;
        _favCompanionLayer.transform = CATransform3DIdentity;
        _favDotLayer.transform = CATransform3DIdentity;
    } else if (_kind == DKNaloiaIconKindComment) {
        _commentLeftLayer.fillColor = DKNaloiaWhiteColor().CGColor;
        _commentRightLayer.fillColor = DKNaloiaWhiteColor().CGColor;
        _commentLeftLayer.transform = CATransform3DIdentity;
        _commentRightLayer.transform = CATransform3DIdentity;
    } else if (_kind == DKNaloiaIconKindLike) {
        _likeColorR = _active ? DKNaloiaLikeRedR : 1.0;
        _likeColorG = _active ? DKNaloiaLikeRedG : 1.0;
        _likeColorB = _active ? DKNaloiaLikeRedB : 1.0;
        _likeHeartLayer.path = paths->likeStaticFull;
        _likeHeartLayer.fillColor = [UIColor colorWithRed:_likeColorR green:_likeColorG blue:_likeColorB alpha:1.0].CGColor;
        _likeHeartLayer.transform = CATransform3DIdentity;
    } else if (_kind == DKNaloiaIconKindShare) {
        _sharePlaneLayer.fillColor = DKNaloiaWhiteColor().CGColor;
        _sharePlaneLayer.transform = CATransform3DIdentity;
    }
}

- (void)stopAnimationsAndRestoreStatic {
    [self dk_stopLikeDisplayLink];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_pressLayer removeAllAnimations];
    _pressLayer.transform = CATransform3DIdentity;
    _pressed = NO;
    for (CALayer *sub in _canvasLayer.sublayers) {
        [sub removeAllAnimations];
    }
    [self dk_applyStaticAppearance];
    [CATransaction commit];
}

#pragma mark - 按压交互反馈

- (void)setPressed:(BOOL)pressed {
    if (_pressed == pressed) return;
    _pressed = pressed;
    if (UIAccessibilityIsReduceMotionEnabled() || !self.window) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _pressLayer.transform = pressed ? CATransform3DMakeScale(0.92, 0.92, 1.0) : CATransform3DIdentity;
        [CATransaction commit];
        return;
    }
    CATransform3D current = _pressLayer.presentationLayer ? _pressLayer.presentationLayer.transform : _pressLayer.transform;
    CATransform3D target = pressed ? CATransform3DMakeScale(0.88, 0.88, 1.0) : CATransform3DIdentity;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _pressLayer.transform = target;
    [CATransaction commit];

    if (pressed) {
        CASpringAnimation *down = [CASpringAnimation animationWithKeyPath:@"transform"];
        down.fromValue = [NSValue valueWithCATransform3D:current];
        down.toValue = [NSValue valueWithCATransform3D:target];
        down.mass = 1.0;
        down.stiffness = 28.0 * 28.0;
        down.damping = 2.0 * 28.0 * 0.88;
        CFTimeInterval settle = down.settlingDuration;
        down.duration = (settle > 0.05 && settle < 0.40) ? settle : 0.18;
        DKNaloiaConfigureHighFPS(down, _pressLayer, 0.0);
        [_pressLayer addAnimation:down forKey:@"dk.naloia.press"];
    } else {
        CASpringAnimation *up = [CASpringAnimation animationWithKeyPath:@"transform"];
        up.fromValue = [NSValue valueWithCATransform3D:current];
        up.toValue = [NSValue valueWithCATransform3D:target];
        up.mass = 1.0;
        up.stiffness = 21.5 * 21.5;
        up.damping = 2.0 * 21.5 * 0.74;
        CFTimeInterval settle = up.settlingDuration;
        up.duration = (settle > 0.08 && settle < 0.60) ? settle : 0.28;
        DKNaloiaConfigureHighFPS(up, _pressLayer, 0.0);
        [_pressLayer addAnimation:up forKey:@"dk.naloia.press"];
    }
}

#pragma mark - 业务状态同步与独立动画分发

- (void)setActive:(BOOL)active animated:(BOOL)animated {
    BOOL changed = (_active != active);
    _active = active;

    if (!animated || !self.window || !changed) {
        if (!animated || !self.window) {
            [self stopAnimationsAndRestoreStatic];
        }
        return;
    }

    if (UIAccessibilityIsReduceMotionEnabled()) {
        [self dk_stopLikeDisplayLink];
        [self dk_applyReduceMotionColorTransition];
        return;
    }

    if (_kind == DKNaloiaIconKindFavorite) {
        [self dk_playFavoriteAnimation:active];
    } else if (_kind == DKNaloiaIconKindLike) {
        [self dk_playLikeAnimation:active];
    }
}

- (void)dk_applyReduceMotionColorTransition {
    if (_kind == DKNaloiaIconKindFavorite) {
        CGColorRef target = (_active ? DKNaloiaFavoriteBlueColor() : DKNaloiaWhiteColor()).CGColor;
        for (CAShapeLayer *layer in @[ _favMainLayer, _favCompanionLayer, _favDotLayer ]) {
            CGColorRef from = layer.presentationLayer ? ((CAShapeLayer *)layer.presentationLayer).fillColor : layer.fillColor;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            layer.fillColor = target;
            [CATransaction commit];
            CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"fillColor"];
            fade.fromValue = (__bridge id)from;
            fade.toValue = (__bridge id)target;
            fade.duration = 0.18;
            [layer addAnimation:fade forKey:@"dk.naloia.color"];
        }
    } else if (_kind == DKNaloiaIconKindLike && _likeHeartLayer) {
        CGColorRef from = _likeHeartLayer.presentationLayer ? ((CAShapeLayer *)_likeHeartLayer.presentationLayer).fillColor : _likeHeartLayer.fillColor;
        CGColorRef target = (_active ? DKNaloiaLikeRedColor() : DKNaloiaWhiteColor()).CGColor;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self dk_applyStaticAppearance];
        [CATransaction commit];
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"fillColor"];
        fade.fromValue = (__bridge id)from;
        fade.toValue = (__bridge id)target;
        fade.duration = 0.18;
        [_likeHeartLayer addAnimation:fade forKey:@"dk.naloia.color"];
    }
}

#pragma mark - 收藏·大繁星动画（三元素独立分层）

- (void)dk_animateLayerColor:(CAShapeLayer *)layer toColor:(CGColorRef)toColor duration:(CFTimeInterval)duration delay:(CFTimeInterval)delay {
    if (!layer || !toColor) return;
    CAShapeLayer *pres = (CAShapeLayer *)layer.presentationLayer;
    CGColorRef fromColor = (pres && pres.fillColor) ? pres.fillColor : layer.fillColor;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.fillColor = toColor;
    [CATransaction commit];

    CABasicAnimation *color = [CABasicAnimation animationWithKeyPath:@"fillColor"];
    color.fromValue = (__bridge id)fromColor;
    color.toValue = (__bridge id)toColor;
    color.duration = duration;
    color.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    color.fillMode = kCAFillModeBackwards;
    DKNaloiaConfigureHighFPS(color, layer, delay);
    [layer addAnimation:color forKey:@"dk.naloia.color"];
}

- (void)dk_playFavoriteAnimation:(BOOL)favorited {
    if (!_favMainLayer || !_favCompanionLayer || !_favDotLayer) return;
    CGColorRef targetColor = (favorited ? DKNaloiaFavoriteBlueColor() : DKNaloiaWhiteColor()).CGColor;

    if (favorited) {
        // 开启（520ms）：主星先微旋并弹性放大 -> 左上伴星延迟 55ms 弹跳 -> 右上星点延迟 115ms 弹跳；白 -> 蓝平滑过渡。
        [self dk_animateLayerColor:_favMainLayer toColor:targetColor duration:0.24 delay:0.0];
        [self dk_animateLayerColor:_favCompanionLayer toColor:targetColor duration:0.24 delay:0.055];
        [self dk_animateLayerColor:_favDotLayer toColor:targetColor duration:0.22 delay:0.115];

        CAKeyframeAnimation *mainAnim = DKNaloiaKeyframe(_favMainLayer, @"transform",
            @[
                DKNaloiaTransformValue(0.0, 0.0, 1.00, 1.00,   0.0),
                DKNaloiaTransformValue(0.0, 0.0, 0.86, 0.86, -10.0),
                DKNaloiaTransformValue(0.0, 0.0, 1.24, 1.24,  15.0),
                DKNaloiaTransformValue(0.0, 0.0, 0.95, 0.95,  -4.0),
                DKNaloiaTransformValue(0.0, 0.0, 1.03, 1.03,   1.5),
                DKNaloiaTransformValue(0.0, 0.0, 1.00, 1.00,   0.0),
            ],
            @[ @0.0, @0.13, @0.44, @0.72, @0.88, @1.0 ],
            DKNaloiaFavoriteOnDuration, 0.0);
        [_favMainLayer addAnimation:mainAnim forKey:@"dk.naloia.fav.main"];

        CAKeyframeAnimation *compAnim = DKNaloiaKeyframe(_favCompanionLayer, @"transform",
            @[
                DKNaloiaTransformValue( 0.0,  0.0, 1.00, 1.00,   0.0),
                DKNaloiaTransformValue( 1.2,  1.2, 0.68, 0.68,   8.0),
                DKNaloiaTransformValue(-3.0, -3.2, 1.38, 1.38, -22.0),
                DKNaloiaTransformValue( 0.7,  0.8, 0.92, 0.92,   6.0),
                DKNaloiaTransformValue(-0.4, -0.4, 1.05, 1.05,  -2.0),
                DKNaloiaTransformValue( 0.0,  0.0, 1.00, 1.00,   0.0),
            ],
            @[ @0.0, @0.14, @0.46, @0.74, @0.90, @1.0 ],
            DKNaloiaFavoriteOnDuration - 0.055, 0.055);
        [_favCompanionLayer addAnimation:compAnim forKey:@"dk.naloia.fav.comp"];

        CAKeyframeAnimation *dotAnim = DKNaloiaKeyframe(_favDotLayer, @"transform",
            @[
                DKNaloiaTransformValue( 0.0,  0.0, 1.00, 1.00, 0.0),
                DKNaloiaTransformValue(-1.0,  1.2, 0.60, 0.60, 0.0),
                DKNaloiaTransformValue( 2.8, -3.6, 1.48, 1.48, 0.0),
                DKNaloiaTransformValue(-0.6,  0.8, 0.88, 0.88, 0.0),
                DKNaloiaTransformValue( 0.3, -0.4, 1.06, 1.06, 0.0),
                DKNaloiaTransformValue( 0.0,  0.0, 1.00, 1.00, 0.0),
            ],
            @[ @0.0, @0.15, @0.47, @0.75, @0.90, @1.0 ],
            DKNaloiaFavoriteOnDuration - 0.115, 0.115);
        [_favDotLayer addAnimation:dotAnim forKey:@"dk.naloia.fav.dot"];
    } else {
        // 关闭（360ms）：主星轻微反向旋转收缩 -> 伴星与星点依次回收 -> 蓝回白 -> 轻微回弹。
        [self dk_animateLayerColor:_favMainLayer toColor:targetColor duration:0.20 delay:0.0];
        [self dk_animateLayerColor:_favCompanionLayer toColor:targetColor duration:0.20 delay:0.035];
        [self dk_animateLayerColor:_favDotLayer toColor:targetColor duration:0.18 delay:0.070];

        CAKeyframeAnimation *mainAnim = DKNaloiaKeyframe(_favMainLayer, @"transform",
            @[
                DKNaloiaTransformValue(0.0, 0.0, 1.00, 1.00,   0.0),
                DKNaloiaTransformValue(0.0, 0.0, 0.82, 0.82, -13.0),
                DKNaloiaTransformValue(0.0, 0.0, 1.05, 1.05,   3.0),
                DKNaloiaTransformValue(0.0, 0.0, 1.00, 1.00,   0.0),
            ],
            @[ @0.0, @0.38, @0.76, @1.0 ],
            DKNaloiaFavoriteOffDuration, 0.0);
        [_favMainLayer addAnimation:mainAnim forKey:@"dk.naloia.fav.main"];

        CAKeyframeAnimation *compAnim = DKNaloiaKeyframe(_favCompanionLayer, @"transform",
            @[
                DKNaloiaTransformValue(0.0, 0.0, 1.00, 1.00,  0.0),
                DKNaloiaTransformValue(2.0, 2.2, 0.72, 0.72, 14.0),
                DKNaloiaTransformValue(-0.5, -0.5, 1.05, 1.05, -3.0),
                DKNaloiaTransformValue(0.0, 0.0, 1.00, 1.00,  0.0),
            ],
            @[ @0.0, @0.40, @0.78, @1.0 ],
            DKNaloiaFavoriteOffDuration - 0.035, 0.035);
        [_favCompanionLayer addAnimation:compAnim forKey:@"dk.naloia.fav.comp"];

        CAKeyframeAnimation *dotAnim = DKNaloiaKeyframe(_favDotLayer, @"transform",
            @[
                DKNaloiaTransformValue(0.0, 0.0, 1.00, 1.00, 0.0),
                DKNaloiaTransformValue(-1.8, 2.0, 0.68, 0.68, 0.0),
                DKNaloiaTransformValue(0.4, -0.5, 1.06, 1.06, 0.0),
                DKNaloiaTransformValue(0.0, 0.0, 1.00, 1.00, 0.0),
            ],
            @[ @0.0, @0.42, @0.80, @1.0 ],
            DKNaloiaFavoriteOffDuration - 0.070, 0.070);
        [_favDotLayer addAnimation:dotAnim forKey:@"dk.naloia.fav.dot"];
    }
}

#pragma mark - 评论·双语引号 & 分享·折翼飞梭 开闭动画

- (void)playPanelOpenAnimation {
    if (!self.window || UIAccessibilityIsReduceMotionEnabled()) return;
    if (_kind == DKNaloiaIconKindComment && _commentLeftLayer && _commentRightLayer) {
        // 开启（400ms）：左引号率先弹起，右引号延迟 48ms（40~55ms）跟随，轻微位移+弹性形变回弹。
        CAKeyframeAnimation *leftAnim = DKNaloiaKeyframe(_commentLeftLayer, @"transform",
            @[
                DKNaloiaTransformValue(0.0,  0.0, 1.00, 1.00,  0.0),
                DKNaloiaTransformValue(0.0,  2.0, 1.08, 0.90,  2.5),
                DKNaloiaTransformValue(0.0, -5.8, 0.93, 1.13, -6.0),
                DKNaloiaTransformValue(0.0,  1.2, 1.03, 0.97,  1.8),
                DKNaloiaTransformValue(0.0, -0.5, 0.99, 1.01, -0.6),
                DKNaloiaTransformValue(0.0,  0.0, 1.00, 1.00,  0.0),
            ],
            @[ @0.0, @0.14, @0.45, @0.74, @0.90, @1.0 ],
            DKNaloiaCommentOpenDuration - 0.048, 0.0);
        [_commentLeftLayer addAnimation:leftAnim forKey:@"dk.naloia.comment.left"];

        CAKeyframeAnimation *rightAnim = DKNaloiaKeyframe(_commentRightLayer, @"transform",
            @[
                DKNaloiaTransformValue(0.0,  0.0, 1.00, 1.00,  0.0),
                DKNaloiaTransformValue(0.0,  2.0, 1.08, 0.90, -2.5),
                DKNaloiaTransformValue(0.0, -5.8, 0.93, 1.13,  6.0),
                DKNaloiaTransformValue(0.0,  1.2, 1.03, 0.97, -1.8),
                DKNaloiaTransformValue(0.0, -0.5, 0.99, 1.01,  0.6),
                DKNaloiaTransformValue(0.0,  0.0, 1.00, 1.00,  0.0),
            ],
            @[ @0.0, @0.14, @0.45, @0.74, @0.90, @1.0 ],
            DKNaloiaCommentOpenDuration - 0.048, 0.048);
        [_commentRightLayer addAnimation:rightAnim forKey:@"dk.naloia.comment.right"];
    } else if (_kind == DKNaloiaIconKindShare && _sharePlaneLayer) {
        // 开启（450ms）：向左下方蓄力 -> 右上方短距离加速位移 + 轻微旋转与弹性形变 -> 自然回弹原位。
        CAKeyframeAnimation *openAnim = DKNaloiaKeyframe(_sharePlaneLayer, @"transform",
            @[
                DKNaloiaTransformValue( 0.0,  0.0, 1.00, 1.00,  0.0),
                DKNaloiaTransformValue(-3.4,  3.0, 0.93, 0.91, -7.5),
                DKNaloiaTransformValue( 5.6, -5.0, 1.11, 0.96,  6.5),
                DKNaloiaTransformValue(-1.1,  1.0, 0.98, 1.02, -1.8),
                DKNaloiaTransformValue( 0.4, -0.4, 1.01, 0.99,  0.6),
                DKNaloiaTransformValue( 0.0,  0.0, 1.00, 1.00,  0.0),
            ],
            @[ @0.0, @0.22, @0.55, @0.79, @0.92, @1.0 ],
            DKNaloiaShareOpenDuration, 0.0);
        [_sharePlaneLayer addAnimation:openAnim forKey:@"dk.naloia.share.motion"];
    }
}

- (void)playPanelCloseAnimation {
    if (!self.window || UIAccessibilityIsReduceMotionEnabled()) return;
    if (_kind == DKNaloiaIconKindComment && _commentLeftLayer && _commentRightLayer) {
        // 关闭（300ms）：两引号依次向下轻微收缩并弹性回弹（绑定真实关闭与手势关闭事件）。
        CAKeyframeAnimation *leftAnim = DKNaloiaKeyframe(_commentLeftLayer, @"transform",
            @[
                DKNaloiaTransformValue(0.0,  0.0, 1.00, 1.00,  0.0),
                DKNaloiaTransformValue(0.0,  4.0, 1.06, 0.89,  3.5),
                DKNaloiaTransformValue(0.0, -1.1, 0.98, 1.03, -1.2),
                DKNaloiaTransformValue(0.0,  0.0, 1.00, 1.00,  0.0),
            ],
            @[ @0.0, @0.38, @0.76, @1.0 ],
            DKNaloiaCommentCloseDuration - 0.044, 0.0);
        [_commentLeftLayer addAnimation:leftAnim forKey:@"dk.naloia.comment.left"];

        CAKeyframeAnimation *rightAnim = DKNaloiaKeyframe(_commentRightLayer, @"transform",
            @[
                DKNaloiaTransformValue(0.0,  0.0, 1.00, 1.00,  0.0),
                DKNaloiaTransformValue(0.0,  4.0, 1.06, 0.89, -3.5),
                DKNaloiaTransformValue(0.0, -1.1, 0.98, 1.03,  1.2),
                DKNaloiaTransformValue(0.0,  0.0, 1.00, 1.00,  0.0),
            ],
            @[ @0.0, @0.38, @0.76, @1.0 ],
            DKNaloiaCommentCloseDuration - 0.044, 0.044);
        [_commentRightLayer addAnimation:rightAnim forKey:@"dk.naloia.comment.right"];
    } else if (_kind == DKNaloiaIconKindShare && _sharePlaneLayer) {
        // 关闭（350ms）：向左下方轻微回收 -> 反向回弹恢复原位（绑定分享面板真实关闭事件）。
        CAKeyframeAnimation *closeAnim = DKNaloiaKeyframe(_sharePlaneLayer, @"transform",
            @[
                DKNaloiaTransformValue( 0.0,  0.0, 1.00, 1.00,  0.0),
                DKNaloiaTransformValue(-3.6,  3.2, 0.91, 0.91, -6.5),
                DKNaloiaTransformValue( 1.2, -1.1, 1.03, 1.02,  2.0),
                DKNaloiaTransformValue(-0.3,  0.3, 0.99, 1.00, -0.5),
                DKNaloiaTransformValue( 0.0,  0.0, 1.00, 1.00,  0.0),
            ],
            @[ @0.0, @0.36, @0.72, @0.89, @1.0 ],
            DKNaloiaShareCloseDuration, 0.0);
        [_sharePlaneLayer addAnimation:closeAnim forKey:@"dk.naloia.share.motion"];
    }
}

#pragma mark - 点赞·心弦动态透明镂空心电图动画（120Hz 原生 CAShapeLayer even-odd）

- (void)dk_stopLikeDisplayLink {
    if (_likeDisplayLink) {
        [_likeDisplayLink invalidate];
        _likeDisplayLink = nil;
    }
    _likeAnchoredVSync = NO;
}

- (void)dk_playLikeAnimation:(BOOL)liked {
    if (!_likeHeartLayer) return;
    [self dk_stopLikeDisplayLink];

    _likeTargetActive = liked;
    _likeFromR = _likeColorR;
    _likeFromG = _likeColorG;
    _likeFromB = _likeColorB;
    _likeDuration = liked ? DKNaloiaLikeOnDuration : DKNaloiaLikeOffDuration;
    _likeStartTime = CACurrentMediaTime();
    _likeAnchoredVSync = NO;

    DKNaloiaDisplayLinkProxy *proxy = [DKNaloiaDisplayLinkProxy new];
    proxy.target = self;
    _likeDisplayLink = [CADisplayLink displayLinkWithTarget:proxy selector:@selector(tick:)];
    DKRefreshRateConfigureDisplayLink(_likeDisplayLink, DKRefreshRateClientNaloia,
                                      self.window.windowScene.screen);
    [_likeDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    [self dk_stepLikeAnimation:_likeDisplayLink];
}

- (void)dk_stepLikeAnimation:(CADisplayLink *)link {
    if (!self.window || !_likeHeartLayer || _kind != DKNaloiaIconKindLike) {
        [self stopAnimationsAndRestoreStatic];
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    if (link.timestamp > 0.0) {
        double maxFPS = fmax(60.0, (double)DKRefreshRateHardwareMaxFPS(self.window.windowScene.screen));
        DKRefreshRateRecordUIAnimationTimestamp(link.timestamp, (int)maxFPS);
        CFTimeInterval vsyncTime = (link.targetTimestamp > link.timestamp) ? link.targetTimestamp : link.timestamp;
        if (!_likeAnchoredVSync) {
            _likeStartTime = vsyncTime - (1.0 / maxFPS);
            _likeAnchoredVSync = YES;
        }
        now = vsyncTime;
    }
    double progress = _likeDuration > 0.0 ? fmax(0.0, (now - _likeStartTime) / _likeDuration) : 1.0;
    if (progress >= 1.0) {
        [self dk_stopLikeDisplayLink];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self dk_applyStaticAppearance];
        [CATransaction commit];
        return;
    }

    DKNaloiaLikeFrame frame = DKNaloiaEvalLikeFrame(progress, _likeTargetActive ? 1 : 0,
                                                    _likeFromR, _likeFromG, _likeFromB);
    _likeColorR = frame.r;
    _likeColorG = frame.g;
    _likeColorB = frame.b;

    CGPathRef dynamicPath = DKNaloiaCreateDynamicLikePath(&frame);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (dynamicPath) {
        _likeHeartLayer.path = dynamicPath;
        CGPathRelease(dynamicPath);
    }
    _likeHeartLayer.fillColor = [UIColor colorWithRed:frame.r green:frame.g blue:frame.b alpha:1.0].CGColor;
    _likeHeartLayer.transform = CATransform3DMakeScale(frame.heartScaleX, frame.heartScaleY, 1.0);
    [CATransaction commit];
}

#pragma mark - 静态矢量绘制（供设置页图标预览与静态位图使用，严格无描边/阴影/高光）

+ (void)drawStaticKind:(DKNaloiaIconKind)kind active:(BOOL)active inContext:(CGContextRef)context rect:(CGRect)rect {
    if (!context || kind == DKNaloiaIconKindNone || CGRectIsEmpty(rect)) return;
    const DKNaloiaStaticPaths *paths = DKNaloiaGetStaticPaths();
    CGFloat side = MIN(CGRectGetWidth(rect), CGRectGetHeight(rect));
    if (side <= 0.0) return;
    // 设置页预览略微收敛留白（66.0），四款统一尺度图标清晰饱满且完整不裁切。
    CGFloat scale = side / 66.0;
    CGFloat offset = (DKNaloiaViewBoxSize - 66.0) * 0.5 * scale;

    CGContextSaveGState(context);
    CGContextTranslateCTM(context, CGRectGetMidX(rect) - side * 0.5 - offset,
                          CGRectGetMidY(rect) - side * 0.5 - offset);
    CGContextScaleCTM(context, scale, scale);

    UIColor *fill = DKNaloiaWhiteColor();
    if (active && kind == DKNaloiaIconKindFavorite) fill = DKNaloiaFavoriteBlueColor();
    else if (active && kind == DKNaloiaIconKindLike) fill = DKNaloiaLikeRedColor();
    CGContextSetFillColorWithColor(context, fill.CGColor);

    switch (kind) {
        case DKNaloiaIconKindFavorite: {
            CGContextSaveGState(context);
            CGContextTranslateCTM(context, kDKNaloiaFavMainCenter.x, kDKNaloiaFavMainCenter.y);
            CGContextAddPath(context, paths->favMain);
            CGContextFillPath(context);
            CGContextRestoreGState(context);

            CGContextSaveGState(context);
            CGContextTranslateCTM(context, kDKNaloiaFavCompanionCenter.x, kDKNaloiaFavCompanionCenter.y);
            CGContextAddPath(context, paths->favCompanion);
            CGContextFillPath(context);
            CGContextRestoreGState(context);

            CGContextSaveGState(context);
            CGContextTranslateCTM(context, kDKNaloiaFavDotCenter.x, kDKNaloiaFavDotCenter.y);
            CGContextAddPath(context, paths->favDot);
            CGContextFillPath(context);
            CGContextRestoreGState(context);
            break;
        }
        case DKNaloiaIconKindComment: {
            CGContextSaveGState(context);
            CGContextTranslateCTM(context, kDKNaloiaCommentLeftCenter.x, kDKNaloiaCommentLeftCenter.y);
            CGContextAddPath(context, paths->commentLeft);
            CGContextFillPath(context);
            CGContextRestoreGState(context);

            CGContextSaveGState(context);
            CGContextTranslateCTM(context, kDKNaloiaCommentRightCenter.x, kDKNaloiaCommentRightCenter.y);
            CGContextAddPath(context, paths->commentRight);
            CGContextFillPath(context);
            CGContextRestoreGState(context);
            break;
        }
        case DKNaloiaIconKindLike: {
            CGContextSaveGState(context);
            CGContextTranslateCTM(context, kDKNaloiaLikeHeartCenter.x, kDKNaloiaLikeHeartCenter.y);
            CGContextAddPath(context, paths->likeStaticFull);
            CGContextEOFillPath(context);
            CGContextRestoreGState(context);
            break;
        }
        case DKNaloiaIconKindShare: {
            CGContextSaveGState(context);
            CGContextTranslateCTM(context, kDKNaloiaSharePlaneCenter.x, kDKNaloiaSharePlaneCenter.y);
            CGContextAddPath(context, paths->shareFull);
            CGContextEOFillPath(context);
            CGContextRestoreGState(context);
            break;
        }
        case DKNaloiaIconKindNone:
            break;
    }
    CGContextRestoreGState(context);
}

@end
