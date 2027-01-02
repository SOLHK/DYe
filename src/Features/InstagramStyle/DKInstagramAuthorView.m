//
//  DKInstagramAuthorView.m
//  DYKiller / Dye
//
//  Instagram Reels 风格左下角作者信息区实现：
//   - 真实头像 + 作者名 + 关注/取消关注按钮；
//   - 与 Instagram 图三一致的严格单行文案，超长时行尾内联浅色「 ...」，无「展开」独立行；
//     点击文案触发 onTapExpandCaption，弹出完整文案 + 发布日期 + 真实评论面板（图四）；
//   - 音乐与拍同款统一由右侧「=」按钮进入，视频画面上不再显示音乐行。
//

#import "DKInstagramAuthorView.h"
#import "DKHDRControls.h"
#import "DKTabBarIconDraw.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

static const CGFloat kDKInsAvatarSize = 34.0;
static const CGFloat kDKInsRowGap = 7.0;

static const char *const kDKInsMusicNotePath =
    "M9.2 18.2 A2.6 2.2 0 1 1 6.6 16.0 C7.5 16.0 8.3 16.3 8.8 16.8 V6.4 L19.0 4.4 V15.2 "
    "A2.6 2.2 0 1 1 16.4 13.0 C17.3 13.0 18.1 13.3 18.6 13.8 V7.7 L9.8 9.4 V18.2 Z";

static NSCache<NSString *, UIImage *> *DKInsAvatarImageCache(void) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 480;
    });
    return cache;
}

static NSString *DKInsAvatarUIDCacheKey(NSString *authorUID) {
    return authorUID.length > 0 ? [@"uid:" stringByAppendingString:authorUID] : nil;
}

static UIImage *DKInsPrepareDecodedAvatarImage(UIImage *raw) {
    if (!raw) return nil;
    if (@available(iOS 15.0, *)) {
        UIImage *prepared = [raw imageByPreparingForDisplay];
        if (prepared) return prepared;
    }
    return raw;
}

UIImage *DKInsCachedAvatarImage(NSString *urlString) {
    if (urlString.length == 0) return nil;
    return [DKInsAvatarImageCache() objectForKey:urlString];
}

UIImage *DKInsCachedAvatarImageForCandidates(NSArray<NSString *> *urlStrings, NSString *authorUID) {
    NSCache<NSString *, UIImage *> *cache = DKInsAvatarImageCache();
    for (NSString *u in urlStrings) {
        if ([u isKindOfClass:NSString.class] && u.length > 0) {
            UIImage *hit = [cache objectForKey:u];
            if (hit) return hit;
        }
    }
    NSString *uidKey = DKInsAvatarUIDCacheKey(authorUID);
    if (uidKey) {
        UIImage *hit = [cache objectForKey:uidKey];
        if (hit) return hit;
    }
    return nil;
}

static char kDKInsAvatarBlankCheckKey;

BOOL DKInsImageIsSolidOrBlankPlaceholder(UIImage *image) {
    if (!image) return YES;
    if (image.size.width < 2.0 || image.size.height < 2.0) return YES;
    NSNumber *cached = objc_getAssociatedObject(image, &kDKInsAvatarBlankCheckKey);
    if (cached) return cached.boolValue;

    CGImageRef cg = image.CGImage;
    if (!cg) {
        objc_setAssociatedObject(image, &kDKInsAvatarBlankCheckKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return NO;
    }

    const int dim = 8;
    uint8_t buf[dim * dim * 4];
    memset(buf, 0, sizeof(buf));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, dim, dim, 8, dim * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) {
        objc_setAssociatedObject(image, &kDKInsAvatarBlankCheckKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return NO;
    }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
    CGContextDrawImage(ctx, CGRectMake(0, 0, dim, dim), cg);
    CGContextRelease(ctx);

    int opaqueCount = 0;
    uint8_t minR = 255, maxR = 0, minG = 255, maxG = 0, minB = 255, maxB = 0;
    for (int i = 0; i < dim * dim; i++) {
        uint8_t a = buf[i * 4 + 3];
        if (a <= 16) continue;
        opaqueCount++;
        uint8_t r = (uint8_t)MIN(255, ((int)buf[i * 4 + 0] * 255) / (int)a);
        uint8_t g = (uint8_t)MIN(255, ((int)buf[i * 4 + 1] * 255) / (int)a);
        uint8_t b = (uint8_t)MIN(255, ((int)buf[i * 4 + 2] * 255) / (int)a);
        if (r < minR) minR = r;
        if (r > maxR) maxR = r;
        if (g < minG) minG = g;
        if (g > maxG) maxG = g;
        if (b < minB) minB = b;
        if (b > maxB) maxB = b;
    }

    int range = MAX((int)maxR - (int)minR, MAX((int)maxG - (int)minG, (int)maxB - (int)minB));
    BOOL isBlank = (opaqueCount < 8) || (range <= 6);
    objc_setAssociatedObject(image, &kDKInsAvatarBlankCheckKey, @(isBlank), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return isBlank;
}

void DKInsStoreAvatarImage(UIImage *image, NSString *urlString) {
    if (!image || urlString.length == 0 || DKInsImageIsSolidOrBlankPlaceholder(image)) return;
    [DKInsAvatarImageCache() setObject:image forKey:urlString];
}

void DKInsStoreAvatarImageForCandidates(UIImage *image, NSArray<NSString *> *urlStrings, NSString *authorUID) {
    if (!image || DKInsImageIsSolidOrBlankPlaceholder(image)) return;
    NSCache<NSString *, UIImage *> *cache = DKInsAvatarImageCache();
    for (NSString *u in urlStrings) {
        if ([u isKindOfClass:NSString.class] && u.length > 0) {
            [cache setObject:image forKey:u];
        }
    }
    NSString *uidKey = DKInsAvatarUIDCacheKey(authorUID);
    if (uidKey) [cache setObject:image forKey:uidKey];
}

void DKInsCancelHostImageRequestOnView(UIImageView *iv) {
    if (!iv) return;
    SEL bdCancel = NSSelectorFromString(@"bd_cancelImageLoad");
    if ([iv respondsToSelector:bdCancel]) {
        ((void (*)(id, SEL))objc_msgSend)(iv, bdCancel);
    }
    SEL tsCancel = NSSelectorFromString(@"ts_cancelImageRequest");
    if ([iv respondsToSelector:tsCancel]) {
        ((void (*)(id, SEL))objc_msgSend)(iv, tsCancel);
    }
}

// 通过抖音原生 BDWebImage 管线加载/预解码头像（原生支持 .avis / .awebp / .heic / .webp 字节自研格式，且内存缓存同步 0ms 命中）
BOOL DKInsLoadAvatarViaHostWebImage(UIImageView *targetView,
                                    NSArray<NSString *> *urlStrings,
                                    void (^onImage)(UIImage *img)) {
    if (!targetView || urlStrings.count == 0) return NO;
    NSMutableArray<NSURL *> *urls = [NSMutableArray arrayWithCapacity:urlStrings.count];
    for (NSString *s in urlStrings) {
        if (![s isKindOfClass:NSString.class] || s.length == 0) continue;
        NSURL *u = [NSURL URLWithString:s];
        if (u) [urls addObject:u];
    }
    if (urls.count == 0) return NO;

    SEL tsArrayCompSel = NSSelectorFromString(@"ts_setImageWithURLArray:placeholder:completion:");
    if ([targetView respondsToSelector:tsArrayCompSel]) {
        void (^comp)(UIImage *, NSURL *, NSError *) = ^(UIImage *img, __unused NSURL *fromURL, __unused NSError *err) {
            UIImage *resolved = img ?: targetView.image;
            if (resolved && !DKInsImageIsSolidOrBlankPlaceholder(resolved) && onImage) onImage(resolved);
        };
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            ((void (*)(id, SEL, id, id, id))objc_msgSend)(targetView, tsArrayCompSel, urls, nil, comp);
        }];
        [targetView.layer removeAnimationForKey:@"contents"];
        [CATransaction commit];
        if (targetView.image && !DKInsImageIsSolidOrBlankPlaceholder(targetView.image) && onImage) onImage(targetView.image);
        return YES;
    }

    SEL bdCompSel = NSSelectorFromString(@"bd_setImageWithURL:placeholder:options:completion:");
    if ([targetView respondsToSelector:bdCompSel]) {
        void (^comp)(UIImage *, NSURL *, long long, long long, NSError *) =
            ^(UIImage *img, __unused NSURL *u, __unused long long from, __unused long long stage, __unused NSError *e) {
            UIImage *resolved = img ?: targetView.image;
            if (resolved && !DKInsImageIsSolidOrBlankPlaceholder(resolved) && onImage) onImage(resolved);
        };
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            ((id (*)(id, SEL, id, id, long long, id))objc_msgSend)(targetView, bdCompSel, urls.firstObject, nil, 0, comp);
        }];
        [targetView.layer removeAnimationForKey:@"contents"];
        [CATransaction commit];
        if (targetView.image && !DKInsImageIsSolidOrBlankPlaceholder(targetView.image) && onImage) onImage(targetView.image);
        return YES;
    }

    SEL bdSimpleSel = NSSelectorFromString(@"bd_setImageWithURL:");
    if ([targetView respondsToSelector:bdSimpleSel]) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            ((id (*)(id, SEL, id))objc_msgSend)(targetView, bdSimpleSel, urls.firstObject);
        }];
        [targetView.layer removeAnimationForKey:@"contents"];
        [CATransaction commit];
        if (targetView.image && !DKInsImageIsSolidOrBlankPlaceholder(targetView.image) && onImage) onImage(targetView.image);
        return YES;
    }
    return NO;
}

void DKInsPrewarmAvatarURLs(NSArray<NSString *> *urlStrings, NSString *authorUID) {
    if (urlStrings.count == 0) return;
    if (DKInsCachedAvatarImageForCandidates(urlStrings, authorUID)) return;

    NSString *primary = urlStrings.firstObject;
    if (![primary isKindOfClass:NSString.class] || primary.length == 0) return;

    static NSMutableSet<NSString *> *inFlight;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        inFlight = [NSMutableSet set];
    });
    @synchronized (inFlight) {
        if ([inFlight containsObject:primary]) return;
        if (inFlight.count > 64) return;
        [inFlight addObject:primary];
    }

    NSArray<NSString *> *urlsCopy = [urlStrings copy];
    NSString *uidCopy = [authorUID copy];

    if (NSThread.isMainThread) {
        static NSMutableArray<UIImageView *> *sPrewarmPool;
        static NSUInteger sCursor = 0;
        if (!sPrewarmPool) {
            sPrewarmPool = [NSMutableArray arrayWithCapacity:12];
            for (NSUInteger i = 0; i < 12; i++) {
                UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, kDKInsAvatarSize, kDKInsAvatarSize)];
                iv.layer.actions = @{ @"contents": [NSNull null], @"opacity": [NSNull null] };
                [sPrewarmPool addObject:iv];
            }
        }
        UIImageView *slot = sPrewarmPool[sCursor % sPrewarmPool.count];
        sCursor++;
        DKInsCancelHostImageRequestOnView(slot);
        slot.image = nil;
        BOOL usedHost = DKInsLoadAvatarViaHostWebImage(slot, urlsCopy, ^(UIImage *img) {
            @synchronized (inFlight) { [inFlight removeObject:primary]; }
            if (img) {
                DKInsStoreAvatarImageForCandidates(img, urlsCopy, uidCopy);
            }
        });
        if (usedHost) {
            // 超时兜底回收 inFlight 标记，防止极端网络取消长期驻留
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                @synchronized (inFlight) { [inFlight removeObject:primary]; }
            });
            return;
        }
    }

    NSURL *url = [NSURL URLWithString:primary];
    if (!url) {
        @synchronized (inFlight) { [inFlight removeObject:primary]; }
        return;
    }
    NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithURL:url
                                                           completionHandler:^(NSData *data, __unused NSURLResponse *resp, NSError *err) {
        @synchronized (inFlight) { [inFlight removeObject:primary]; }
        if (err || data.length == 0) return;
        UIImage *raw = [UIImage imageWithData:data];
        UIImage *decoded = DKInsPrepareDecodedAvatarImage(raw);
        if (decoded) {
            DKInsStoreAvatarImageForCandidates(decoded, urlsCopy, uidCopy);
        }
    }];
    [task resume];
}

void DKInsPrewarmAvatarURL(NSString *urlString) {
    if (urlString.length == 0) return;
    DKInsPrewarmAvatarURLs(@[ urlString ], nil);
}

static void DKInsApplyTextShadow(CALayer *layer, float opacity) {
    layer.shadowColor = UIColor.blackColor.CGColor;
    layer.shadowOffset = CGSizeMake(0.0, 1.0);
    layer.shadowRadius = 2.4;
    layer.shadowOpacity = opacity;
}

static NSString *DKInsSingleLineCaption(NSString *raw, BOOL *hadNewlineOut) {
    if (hadNewlineOut) *hadNewlineOut = NO;
    if (raw.length == 0) return @"";
    NSCharacterSet *nlSet = NSCharacterSet.newlineCharacterSet;
    BOOL hasNL = ([raw rangeOfCharacterFromSet:nlSet].location != NSNotFound);
    if (hadNewlineOut) *hadNewlineOut = hasNL;
    if (!hasNL) return raw;
    NSArray<NSString *> *parts = [raw componentsSeparatedByCharactersInSet:nlSet];
    NSMutableArray<NSString *> *clean = [NSMutableArray arrayWithCapacity:parts.count];
    for (NSString *p in parts) {
        NSString *t = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (t.length > 0) [clean addObject:t];
    }
    return [clean componentsJoinedByString:@" "];
}

@implementation DKInstagramAuthorView {
    UIButton *_avatarButton;
    UIImageView *_avatarImageView;
    UIButton *_nameButton;
    UILabel *_nameLabel;
    UILabel *_publishInfoLabel;
    UIButton *_followButton;

    UIButton *_musicButton;
    CAShapeLayer *_musicNoteLayer;
    UILabel *_musicLabel;

    UIButton *_captionButton;
    UILabel *_captionLabel;
    UILabel *_captionDotsLabel;

    NSString *_awemeID;
    NSString *_authorUID;
    NSString *_avatarURL;
    NSArray<NSString *> *_avatarURLs;
    NSURLSessionDataTask *_avatarTask;
    NSString *_authorName;
    NSString *_musicTitle;
    NSString *_captionText;
    NSInteger _followStatus;
    BOOL _isSelfAuthor;
    BOOL _expanded;
    BOOL _captionTruncated;
    CGFloat _captionPrefixWidth;
    CGFloat _captionDotsWidth;
    CGFloat _lastCaptionMeasuredWidth;
    NSString *_lastCaptionMeasuredSource;
    CGFloat _cachedPreferredWidth;
    CGFloat _cachedPreferredHeight;
    BOOL _hasCachedPreferredHeight;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        self.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
        _showAvatar = YES;
        _showFollowButton = YES;

        // 1. 圆形头像（禁用 CALayer 隐式 contents 交叉淡入，杜绝切视频时头像闪变）
        _avatarButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _avatarButton.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.22];
        _avatarButton.layer.cornerRadius = kDKInsAvatarSize * 0.5;
        _avatarButton.layer.borderWidth = 0.85;
        _avatarButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.32].CGColor;
        _avatarButton.clipsToBounds = YES;
        [_avatarButton addTarget:self action:@selector(handleAuthorTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_avatarButton];

        _avatarImageView = [[UIImageView alloc] initWithFrame:CGRectMake(0.0, 0.0, kDKInsAvatarSize, kDKInsAvatarSize)];
        _avatarImageView.contentMode = UIViewContentModeScaleAspectFill;
        _avatarImageView.clipsToBounds = YES;
        _avatarImageView.userInteractionEnabled = NO;
        _avatarImageView.layer.actions = @{
            @"contents": [NSNull null],
            @"opacity": [NSNull null],
            @"hidden": [NSNull null],
        };
        [_avatarButton addSubview:_avatarImageView];

        // 2. 作者名
        _nameButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _nameButton.backgroundColor = UIColor.clearColor;
        [_nameButton addTarget:self action:@selector(handleAuthorTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_nameButton];

        _nameLabel = [[UILabel alloc] init];
        _nameLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightBold];
        _nameLabel.textColor = UIColor.whiteColor;
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _nameLabel.userInteractionEnabled = NO;
        DKInsApplyTextShadow(_nameLabel.layer, 0.42f);
        [_nameButton addSubview:_nameLabel];

        _publishInfoLabel = [UILabel new];
        _publishInfoLabel.numberOfLines = 2;
        _publishInfoLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _publishInfoLabel.userInteractionEnabled = NO;
        _publishInfoLabel.hidden = YES;
        [self addSubview:_publishInfoLabel];

        // 3. 关注 / 已关注 按钮（1:1 复刻图六细边透明圆角描边按钮）
        _followButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _followButton.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        _followButton.layer.cornerRadius = 7.5;
        if (@available(iOS 13.0, *)) {
            _followButton.layer.cornerCurve = kCACornerCurveContinuous;
        }
        _followButton.layer.borderWidth = 1.0;
        _followButton.contentEdgeInsets = UIEdgeInsetsMake(0.0, 11.0, 0.0, 11.0);
        [_followButton addTarget:self action:@selector(handleFollowTap) forControlEvents:UIControlEventTouchUpInside];
        [_followButton addTarget:self action:@selector(handleControlPressDown:)
                forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [_followButton addTarget:self action:@selector(handleControlPressUp:)
                forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        [self addSubview:_followButton];

        // 4. 音乐行保留子视图以兼容旧接口，默认永久隐藏（音乐与拍同款已收口至右侧「=」菜单）
        _musicButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _musicButton.backgroundColor = UIColor.clearColor;
        _musicButton.hidden = YES;
        [_musicButton addTarget:self action:@selector(handleMusicTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_musicButton];

        _musicNoteLayer = [CAShapeLayer layer];
        _musicNoteLayer.fillColor = UIColor.whiteColor.CGColor;
        _musicNoteLayer.strokeColor = UIColor.clearColor.CGColor;
        DKInsApplyTextShadow(_musicNoteLayer, 0.36f);
        [_musicButton.layer addSublayer:_musicNoteLayer];

        _musicLabel = [[UILabel alloc] init];
        _musicLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
        _musicLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.92];
        _musicLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _musicLabel.userInteractionEnabled = NO;
        DKInsApplyTextShadow(_musicLabel.layer, 0.36f);
        [_musicButton addSubview:_musicLabel];

        // 5. 第三行：严格单行视频文案（超出单行在行尾内联显示浅色「 ...」，点击拉起完整文案 + 日期 + 评论区）
        _captionButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _captionButton.backgroundColor = UIColor.clearColor;
        [_captionButton addTarget:self action:@selector(handleCaptionTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_captionButton];

        _captionLabel = [[UILabel alloc] init];
        _captionLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightRegular];
        _captionLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.95];
        _captionLabel.backgroundColor = UIColor.clearColor;
        _captionLabel.opaque = NO;
        _captionLabel.numberOfLines = 1;
        _captionLabel.lineBreakMode = NSLineBreakByClipping;
        _captionLabel.userInteractionEnabled = NO;
        DKInsApplyTextShadow(_captionLabel.layer, 0.38f);
        [_captionButton addSubview:_captionLabel];

        _captionDotsLabel = [[UILabel alloc] init];
        _captionDotsLabel.font = _captionLabel.font;
        _captionDotsLabel.text = @" ...";
        _captionDotsLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.72];
        _captionDotsLabel.backgroundColor = UIColor.clearColor;
        _captionDotsLabel.opaque = NO;
        _captionDotsLabel.numberOfLines = 1;
        _captionDotsLabel.userInteractionEnabled = NO;
        _captionDotsLabel.hidden = YES;
        DKInsApplyTextShadow(_captionDotsLabel.layer, 0.34f);
        [_captionButton addSubview:_captionDotsLabel];

        [self rebuildMusicGlyph];
        [self updateFollowAppearance];
        [self applyBaseColors];
    }
    return self;
}

- (void)dk_visitHDRControls:(DKHDRVisitor)visit {
    visit(_nameLabel, nil, DKHDRInfo);
    if (_publishInfoLabel && !_publishInfoLabel.hidden) {
        visit(_publishInfoLabel, nil, DKHDRInfo);
    }
    visit(_captionLabel, nil, DKHDRInfo);
    visit(_captionDotsLabel, nil, DKHDRInfo);
    visit(_followButton, nil, DKHDRFollow);
}

- (void)applyBaseColors {
    if (!DKHDRColorIsWhiteInk(_nameLabel.textColor)) _nameLabel.textColor = UIColor.whiteColor;
    _musicLabel.textColor = [UIColor colorWithWhite:1 alpha:0.92];
    _musicNoteLayer.fillColor = UIColor.whiteColor.CGColor;
    _captionLabel.textColor = [UIColor colorWithWhite:1 alpha:0.95];
    _captionDotsLabel.textColor = [UIColor colorWithWhite:1 alpha:0.72];
    if (!DKHDRColorIsWhiteInk([_followButton titleColorForState:UIControlStateNormal])) {
        [_followButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    }
    if (self.window) DKHDRRebind();
}

- (NSString *)renderedCaptionText {
    NSString *base = _captionLabel.text ?: @"";
    if (_captionTruncated && !_captionDotsLabel.isHidden) {
        return [base stringByAppendingString:(_captionDotsLabel.text ?: @" ...")];
    }
    return base;
}

- (void)rebuildMusicGlyph {
    CGPathRef raw = DKSVGPathCreate(kDKInsMusicNotePath);
    if (!raw) return;
    CGAffineTransform t = CGAffineTransformMakeScale(13.0 / 24.0, 13.0 / 24.0);
    CGPathRef scaled = CGPathCreateCopyByTransformingPath(raw, &t);
    CGPathRelease(raw);
    _musicNoteLayer.path = scaled;
    if (scaled) CGPathRelease(scaled);
}

- (void)configureWithAwemeID:(NSString *)awemeID
                  authorName:(NSString *)authorName
                 avatarImage:(UIImage *)avatarImage
                   avatarURL:(NSString *)avatarURL
                followStatus:(NSInteger)followStatus
                isSelfAuthor:(BOOL)isSelfAuthor
                  musicTitle:(NSString *)musicTitle
                 captionText:(NSString *)captionText {
    NSArray<NSString *> *urls = avatarURL.length ? @[ avatarURL ] : nil;
    [self configureWithAwemeID:awemeID
                    authorName:authorName
                   avatarImage:avatarImage
                     avatarURL:avatarURL
                    avatarURLs:urls
                     authorUID:nil
                  followStatus:followStatus
                  isSelfAuthor:isSelfAuthor
                    musicTitle:musicTitle
                   captionText:captionText];
}

- (void)configureWithAwemeID:(NSString *)awemeID
                  authorName:(NSString *)authorName
                 avatarImage:(UIImage *)avatarImage
                   avatarURL:(NSString *)avatarURL
                  avatarURLs:(NSArray<NSString *> *)avatarURLs
                   authorUID:(NSString *)authorUID
                followStatus:(NSInteger)followStatus
                isSelfAuthor:(BOOL)isSelfAuthor
                  musicTitle:(NSString *)musicTitle
                 captionText:(NSString *)captionText {
    NSMutableArray<NSString *> *candidates = [NSMutableArray arrayWithCapacity:avatarURLs.count + 1];
    if (avatarURL.length > 0) [candidates addObject:avatarURL];
    for (NSString *u in avatarURLs) {
        if ([u isKindOfClass:NSString.class] && u.length > 0 && ![candidates containsObject:u]) {
            [candidates addObject:u];
        }
    }
    NSString *primaryURL = candidates.firstObject ?: avatarURL;
    UIImage *validInput = (avatarImage && !DKInsImageIsSolidOrBlankPlaceholder(avatarImage)) ? avatarImage : nil;
    UIImage *cachedHit = validInput ?: DKInsCachedAvatarImageForCandidates(candidates, authorUID);

    BOOL modelChanged = awemeID.length && ![awemeID isEqualToString:_awemeID];
    BOOL authorChanged = authorUID.length && _authorUID.length && ![authorUID isEqualToString:_authorUID];
    if (modelChanged || authorChanged) {
        if (awemeID.length) _awemeID = [awemeID copy];
        _authorUID = [authorUID copy];
        [_avatarTask cancel];
        _avatarTask = nil;
        DKInsCancelHostImageRequestOnView(_avatarImageView);
        _avatarURL = nil;
        _avatarURLs = nil;
        _expanded = NO;
        _lastCaptionMeasuredSource = nil;
        _lastCaptionMeasuredWidth = 0.0;
        _hasCachedPreferredHeight = NO;
        if (!cachedHit && !authorChanged && authorUID.length && [_authorUID isEqualToString:authorUID]) {
            // 同作者切不同作品保持原头像零闪烁
        } else if (!cachedHit) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [_avatarImageView.layer removeAnimationForKey:@"contents"];
            _avatarImageView.image = nil;
            [CATransaction commit];
        }
    } else {
        if (!_awemeID && awemeID.length) _awemeID = [awemeID copy];
        if (!_authorUID && authorUID.length) _authorUID = [authorUID copy];
    }

    // A partial same-item refresh must not blink the name or collapse the
    // caption row while the controller is rebuilding its native elements.
    if (modelChanged || authorName.length) _authorName = authorName ?: @"";
    if (![_nameLabel.text isEqualToString:_authorName]) {
        _nameLabel.text = _authorName;
    }

    // 视频画面不再显示音乐/汽水音乐/跟拍条，统一由右侧「=」菜单进入音乐详情与拍同款。
    (void)musicTitle;
    _musicTitle = @"";
    if (_musicLabel.text.length > 0) {
        _musicLabel.text = @"";
    }
    _musicButton.hidden = YES;

    NSString *newCap = (!modelChanged && !captionText.length && !authorName.length)
        ? (_captionText ?: @"") : (captionText ?: @"");
    if (![_captionText isEqualToString:newCap]) {
        _captionText = [newCap copy];
        _lastCaptionMeasuredSource = nil;
        _hasCachedPreferredHeight = NO;
    }
    BOOL hideCap = (_captionText.length == 0);
    if (_captionButton.hidden != hideCap) {
        _captionButton.hidden = hideCap;
        _hasCachedPreferredHeight = NO;
    }

    [self updateFollowStatus:followStatus isSelfAuthor:isSelfAuthor];

    if (cachedHit) {
        [_avatarTask cancel];
        _avatarTask = nil;
        DKInsCancelHostImageRequestOnView(_avatarImageView);
        _avatarURL = [primaryURL copy];
        _avatarURLs = [candidates copy];
        DKInsStoreAvatarImageForCandidates(cachedHit, candidates, authorUID);
        if (_avatarImageView.image != cachedHit) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [_avatarImageView.layer removeAnimationForKey:@"contents"];
            _avatarImageView.image = cachedHit;
            [CATransaction commit];
        }
    } else if (candidates.count > 0 && (![primaryURL isEqualToString:_avatarURL] || !_avatarImageView.image)) {
        [_avatarTask cancel];
        _avatarTask = nil;
        DKInsCancelHostImageRequestOnView(_avatarImageView);
        _avatarURL = [primaryURL copy];
        _avatarURLs = [candidates copy];
        NSString *expectedAweme = [_awemeID copy];
        NSString *expectedUID = [_authorUID copy];
        NSArray<NSString *> *urlsCopy = [candidates copy];
        __weak typeof(self) weakSelf = self;

        // 优先走抖音原生 BDWebImage（同步命中内存/磁盘缓存并原生解码 .avis/.awebp/.webp，零延迟无闪烁）
        BOOL handledByHost = DKInsLoadAvatarViaHostWebImage(_avatarImageView, urlsCopy, ^(UIImage *img) {
            if (!img) return;
            DKInsStoreAvatarImageForCandidates(img, urlsCopy, expectedUID);
            DKInstagramAuthorView *strongSelf = weakSelf;
            if (!strongSelf) return;
            if ((expectedAweme.length && ![strongSelf->_awemeID isEqualToString:expectedAweme])
                || (expectedUID.length && strongSelf->_authorUID.length && ![strongSelf->_authorUID isEqualToString:expectedUID])) {
                return;
            }
            if (strongSelf->_avatarImageView.image != img) {
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                [strongSelf->_avatarImageView.layer removeAnimationForKey:@"contents"];
                strongSelf->_avatarImageView.image = img;
                [CATransaction commit];
            }
        });

        if (!handledByHost && primaryURL.length > 0) {
            NSString *urlCopy = [primaryURL copy];
            NSURL *url = [NSURL URLWithString:urlCopy];
            if (url) {
                _avatarTask = [NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, __unused NSURLResponse *resp, NSError *err) {
                    if (err || data.length == 0) return;
                    UIImage *decoded = DKInsPrepareDecodedAvatarImage([UIImage imageWithData:data]);
                    if (!decoded) return;
                    DKInsStoreAvatarImageForCandidates(decoded, urlsCopy, expectedUID);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        DKInstagramAuthorView *strongSelf = weakSelf;
                        if (!strongSelf || (expectedAweme.length && ![strongSelf->_awemeID isEqualToString:expectedAweme])
                            || ![strongSelf->_avatarURL isEqualToString:urlCopy]) return;
                        strongSelf->_avatarTask = nil;
                        if (!strongSelf->_avatarImageView.image) {
                            [CATransaction begin];
                            [CATransaction setDisableActions:YES];
                            [strongSelf->_avatarImageView.layer removeAnimationForKey:@"contents"];
                            strongSelf->_avatarImageView.image = decoded;
                            [CATransaction commit];
                        }
                    });
                }];
                [_avatarTask resume];
            }
        }
    }

    [self setNeedsLayout];
}

- (void)dealloc {
    [_avatarTask cancel];
    DKInsCancelHostImageRequestOnView(_avatarImageView);
}

- (BOOL)hasAvatarImage {
    return _avatarImageView.image != nil;
}

- (void)updateAvatarImage:(UIImage *)avatarImage {
    if (avatarImage && !DKInsImageIsSolidOrBlankPlaceholder(avatarImage) && _avatarImageView.image != avatarImage) {
        DKInsStoreAvatarImageForCandidates(avatarImage,
                                           _avatarURLs ?: (_avatarURL.length ? @[ _avatarURL ] : nil),
                                           _authorUID);
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [_avatarImageView.layer removeAnimationForKey:@"contents"];
        _avatarImageView.image = avatarImage;
        [CATransaction commit];
    }
}

- (void)updateFollowStatus:(NSInteger)followStatus isSelfAuthor:(BOOL)isSelfAuthor {
    if (_followStatus == followStatus && _isSelfAuthor == isSelfAuthor && _followButton.currentTitle.length > 0) {
        return;
    }
    _followStatus = followStatus;
    _isSelfAuthor = isSelfAuthor;
    [self updateFollowAppearance];
    [self setNeedsLayout];
}

- (void)setShowAvatar:(BOOL)showAvatar {
    if (_showAvatar == showAvatar) return;
    _showAvatar = showAvatar;
    _avatarButton.hidden = !showAvatar;
    _hasCachedPreferredHeight = NO;
    [self setNeedsLayout];
}

- (void)setShowFollowButton:(BOOL)showFollowButton {
    if (_showFollowButton == showFollowButton) return;
    _showFollowButton = showFollowButton;
    [self updateFollowAppearance];
    [self setNeedsLayout];
}

- (CGFloat)firstRowHeight {
    if (_showAvatar) return kDKInsAvatarSize;
    CGFloat nameH = MAX(20.0, ceil(_nameLabel.font.lineHeight) + 2.0);
    return _followButton.isHidden ? nameH : MAX(26.0, nameH);
}

- (void)updateFollowAppearance {
    BOOL nextHidden = _isSelfAuthor || !_showFollowButton;
    if (_followButton.hidden != nextHidden) {
        _followButton.hidden = nextHidden;
        _hasCachedPreferredHeight = NO;
    }
    BOOL followed = (_followStatus > 0);
    NSString *title = (_followStatus == 2) ? @"互相关注" : (followed ? @"已关注" : @"关注");
    [_followButton setTitle:title forState:UIControlStateNormal];
    if (!DKHDRColorIsWhiteInk([_followButton titleColorForState:UIControlStateNormal])) {
        [_followButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    }
    if (followed) {
        _followButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.16];
        _followButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.38].CGColor;
    } else {
        _followButton.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.12];
        _followButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.62].CGColor;
    }
    if (self.window) DKHDRRebind();
}

- (void)setExpanded:(BOOL)expanded animated:(BOOL)animated {
    (void)animated;
    _expanded = expanded;
    if (self.onToggleExpanded) self.onToggleExpanded(expanded);
}

/// 将任意长度文案精确排版为单行：未超宽且无换行则整行直出；超出单行或含多行时，
/// 二分查找最大可容纳字符边界并由独立纯文本标签拼接柔和浅色「 ...」（规避 iOS 26/27 多段
/// attributedText 携带 linearExposure HDR 颜色在 CoreText 中退化为纯黑文字的系统缺陷）。
- (void)rebuildSingleLineCaptionForWidth:(CGFloat)width {
    if (_captionText.length == 0 || width <= 16.0) {
        _captionLabel.text = nil;
        _captionDotsLabel.hidden = YES;
        _captionTruncated = NO;
        _captionPrefixWidth = 0.0;
        _captionDotsWidth = 0.0;
        return;
    }
    if ([_lastCaptionMeasuredSource isEqualToString:_captionText]
        && fabs(_lastCaptionMeasuredWidth - width) < 0.5) {
        return;
    }
    _lastCaptionMeasuredSource = [_captionText copy];
    _lastCaptionMeasuredWidth = width;

    UIFont *font = _captionLabel.font;
    NSDictionary *fontAttrs = @{ NSFontAttributeName: font };

    BOOL hadNewline = NO;
    NSString *singleLine = DKInsSingleLineCaption(_captionText, &hadNewline);
    CGFloat fullW = ceil([singleLine sizeWithAttributes:fontAttrs].width);
    if (!hadNewline && fullW <= width) {
        _captionTruncated = NO;
        _captionLabel.text = singleLine;
        _captionDotsLabel.hidden = YES;
        _captionPrefixWidth = MIN(width, fullW);
        _captionDotsWidth = 0.0;
        return;
    }

    _captionTruncated = YES;
    NSString *suffix = @" ...";
    CGFloat suffixW = ceil([suffix sizeWithAttributes:fontAttrs].width);
    CGFloat budget = MAX(0.0, width - suffixW - 1.0);

    // 二分查找单行最大前缀长度（按 composed character sequence 对齐，避免撕裂 Emoji）
    NSUInteger lo = 0;
    NSUInteger hi = singleLine.length;
    while (lo < hi) {
        NSUInteger mid = (lo + hi + 1) / 2;
        NSRange seq = [singleLine rangeOfComposedCharacterSequenceAtIndex:(mid - 1)];
        NSUInteger safeEnd = NSMaxRange(seq);
        if (safeEnd > singleLine.length) safeEnd = singleLine.length;
        NSString *cand = [singleLine substringToIndex:safeEnd];
        CGFloat w = ceil([cand sizeWithAttributes:fontAttrs].width);
        if (w <= budget) {
            lo = safeEnd;
            if (safeEnd == hi) break;
        } else {
            hi = (seq.location < mid) ? seq.location : (mid - 1);
        }
    }

    NSString *prefix = (lo > 0)
        ? [[singleLine substringToIndex:lo] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]
        : @"";
    CGFloat prefixW = (prefix.length > 0)
        ? MIN(budget, ceil([prefix sizeWithAttributes:fontAttrs].width))
        : 0.0;
    _captionLabel.text = prefix;
    _captionDotsLabel.text = suffix;
    _captionDotsLabel.hidden = NO;
    _captionPrefixWidth = prefixW;
    _captionDotsWidth = suffixW;
}

- (CGFloat)preferredHeightForWidth:(CGFloat)maxWidth {
    if (_hasCachedPreferredHeight && fabs(_cachedPreferredWidth - maxWidth) <= 0.5) {
        return _cachedPreferredHeight;
    }
    CGFloat rowGap = _showAvatar ? kDKInsRowGap : 5.0;
    CGFloat y = [self firstRowHeight];
    if (!_musicButton.isHidden) {
        y += rowGap + 18.0;
    }
    if (!_captionButton.isHidden) {
        CGFloat lineH = ceil(_captionLabel.font.lineHeight);
        if (_lastCaptionMeasuredSource != _captionText
            || !([_lastCaptionMeasuredSource isEqualToString:_captionText])
            || fabs(_lastCaptionMeasuredWidth - maxWidth) > 0.5) {
            [self rebuildSingleLineCaptionForWidth:maxWidth];
        }
        y += rowGap + lineH;
    } else {
        _captionTruncated = NO;
    }
    CGFloat result = ceil(y);
    _cachedPreferredWidth = maxWidth;
    _cachedPreferredHeight = result;
    _hasCachedPreferredHeight = YES;
    return result;
}

- (void)setPublishInfoText:(NSAttributedString *)text {
    if (_publishInfoLabel.attributedText == text || [_publishInfoLabel.attributedText isEqualToAttributedString:text]) return;
    _publishInfoLabel.attributedText = text;
    _publishInfoLabel.hidden = text.length == 0;
    [self setNeedsLayout];
}

- (NSAttributedString *)publishInfoText {
    return _publishInfoLabel.attributedText;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    if (w <= 1.0) return;

    // 第一行：
    //  - 显示头像：[34pt 圆形头像] + 9pt + [作者名] + [发布信息] + 8pt + [关注按钮]
    //  - 隐藏头像：[作者名紧贴 x=0 与下方文案左齐] + [发布信息] + 8pt + [关注按钮]，同步收紧行高与行距
    CGFloat firstRowH = [self firstRowHeight];
    CGFloat rowGap = _showAvatar ? kDKInsRowGap : 5.0;
    _avatarButton.hidden = !_showAvatar;
    if (_showAvatar) {
        _avatarButton.frame = CGRectMake(0.0, 0.0, kDKInsAvatarSize, kDKInsAvatarSize);
        _avatarImageView.frame = _avatarButton.bounds;
    } else {
        _avatarButton.frame = CGRectZero;
    }

    CGFloat followW = 0.0;
    CGFloat followH = 26.0;
    if (!_followButton.isHidden) {
        CGSize fSize = [_followButton sizeThatFits:CGSizeMake(120.0, followH)];
        followW = MAX(52.0, ceil(fSize.width));
    }
    CGFloat nameX = _showAvatar ? (kDKInsAvatarSize + 9.0) : 0.0;
    CGFloat availNameW = MAX(40.0, w - nameX - (followW > 0.0 ? (followW + 10.0) : 0.0));
    CGFloat infoW = 0.0;
    if (self.publishInfoText.length && availNameW >= 92.0) {
        CGFloat desiredW = ceil([_publishInfoLabel sizeThatFits:CGSizeMake(CGFLOAT_MAX, firstRowH)].width);
        infoW = MIN(desiredW, availNameW - 52.0);
        availNameW -= infoW + 8.0;
    }
    CGFloat nameH = _showAvatar ? 24.0 : MAX(20.0, ceil(_nameLabel.font.lineHeight) + 2.0);
    CGSize nameSize = [_nameLabel sizeThatFits:CGSizeMake(availNameW, nameH)];
    CGFloat nameW = MIN(availNameW, ceil(nameSize.width));
    _nameButton.frame = CGRectMake(nameX, (firstRowH - nameH) * 0.5, nameW, nameH);
    _nameLabel.frame = _nameButton.bounds;
    _publishInfoLabel.hidden = infoW <= 0.0;
    CGFloat infoH = _showAvatar ? 30.0 : MIN(firstRowH, 24.0);
    _publishInfoLabel.frame = CGRectMake(CGRectGetMaxX(_nameButton.frame) + 8.0,
                                         CGRectGetMidY(_nameButton.frame) - infoH * 0.5, infoW, infoH);

    if (!_followButton.isHidden) {
        _followButton.frame = CGRectMake(CGRectGetMaxX(_nameButton.frame) + (infoW > 0.0 ? infoW + 8.0 : 0.0) + 8.0,
                                         (firstRowH - followH) * 0.5,
                                         followW, followH);
    }

    CGFloat y = firstRowH;

    // 第二行：[♪] + 音乐名称
    if (!_musicButton.isHidden) {
        y += rowGap;
        CGFloat musicH = 18.0;
        _musicButton.frame = CGRectMake(0.0, y, w, musicH);
        _musicNoteLayer.frame = CGRectMake(0.0, (musicH - 13.0) * 0.5, 13.0, 13.0);
        _musicLabel.frame = CGRectMake(18.0, 0.0, MAX(0.0, w - 18.0), musicH);
        y += musicH;
    }

    // 第三行：严格单行视频文案（超宽行尾由独立纯文本标签显示浅色「 ...」，点击展开完整文案 + 日期 + 评论区）
    if (!_captionButton.isHidden) {
        y += rowGap;
        CGFloat lineH = ceil(_captionLabel.font.lineHeight);
        [self rebuildSingleLineCaptionForWidth:w];
        _captionButton.frame = CGRectMake(0.0, y, w, lineH);
        if (_captionTruncated && !_captionDotsLabel.isHidden) {
            CGFloat dotsW = MIN(w, _captionDotsWidth);
            CGFloat prefixW = MIN(MAX(0.0, w - dotsW), _captionPrefixWidth);
            _captionLabel.frame = CGRectMake(0.0, 0.0, prefixW, lineH);
            _captionDotsLabel.frame = CGRectMake(prefixW, 0.0, dotsW, lineH);
        } else {
            _captionLabel.frame = _captionButton.bounds;
            _captionDotsLabel.frame = CGRectZero;
        }
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.isHidden || !self.userInteractionEnabled || self.alpha < 0.01) return nil;
    // 温和扩展关注按钮纵向热区，避免手指偏上下 4~6pt 时误落入昵称按钮跳进作者主页。
    if (!_followButton.isHidden && _followButton.userInteractionEnabled && _followButton.alpha > 0.01
        && !CGRectIsEmpty(_followButton.frame)) {
        CGRect followHit = CGRectInset(_followButton.frame, -3.0, -7.0);
        if (!CGRectIsEmpty(_nameButton.frame)) {
            CGFloat minX = CGRectGetMaxX(_nameButton.frame) + 2.0;
            if (followHit.origin.x < minX) {
                CGFloat delta = minX - followHit.origin.x;
                followHit.origin.x = minX;
                followHit.size.width = MAX(0.0, followHit.size.width - delta);
            }
        }
        if (CGRectContainsPoint(followHit, point)) {
            return _followButton;
        }
    }
    // 扩展单行文案点击热区（上下各 +6pt），让点按「...」极其顺手。
    if (!_captionButton.isHidden && !CGRectIsEmpty(_captionButton.frame)) {
        CGRect capHit = CGRectInset(_captionButton.frame, -4.0, -6.0);
        if (CGRectContainsPoint(capHit, point)) {
            return _captionButton;
        }
    }
    return [super hitTest:point withEvent:event];
}

#pragma mark - 交互回调

- (void)handleControlPressDown:(UIButton *)btn {
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    [UIView animateWithDuration:0.10 delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                     animations:^{ btn.transform = CGAffineTransformMakeScale(0.95, 0.95); } completion:nil];
}

- (void)handleControlPressUp:(UIButton *)btn {
    [UIView animateWithDuration:0.20 delay:0.0 usingSpringWithDamping:0.91 initialSpringVelocity:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ btn.transform = CGAffineTransformIdentity; } completion:nil];
}

- (void)handleAuthorTap {
    if (self.onTapAuthor) self.onTapAuthor();
}

- (void)handleFollowTap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    if (self.onTapFollow) self.onTapFollow(_followStatus > 0);
}

- (void)handleMusicTap {
    if (self.onTapMusic) self.onTapMusic();
}

- (void)handleCaptionTap {
    if (_captionText.length == 0) return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    if (self.onTapExpandCaption) {
        self.onTapExpandCaption();
    } else if (self.onToggleExpanded) {
        _expanded = !_expanded;
        self.onToggleExpanded(_expanded);
    }
}

- (NSInteger)motionGroupForSubview:(UIView *)view {
    if (view == _avatarButton) return 4;
    if (view == _publishInfoLabel) return 6;
    if (view == _nameButton || view == _captionButton || view == _followButton || view == _musicButton) return 5;
    return NSNotFound;
}
@end
