//
//  DKInstagramCommentCaptionHeaderView.m
//  DYKiller / Dye
//
//  Instagram 图四展开文案 + 发布日期评论列表头视图实现。
//

#import "DKInstagramCommentCaptionHeaderView.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>

@interface DKInsFallbackSheetPanHandler : NSObject
@property (nonatomic, weak) UIView *overlay;
@property (nonatomic, weak) UIView *sheet;
@property (nonatomic, copy) void (^onDismiss)(void);
- (void)handlePan:(UIPanGestureRecognizer *)pan;
@end

@implementation DKInsFallbackSheetPanHandler
- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *o = self.overlay;
    UIView *s = self.sheet;
    if (!o || !s) return;
    CGFloat ty = MAX(0.0, [pan translationInView:o].y);
    if (pan.state == UIGestureRecognizerStateChanged) {
        s.transform = CGAffineTransformMakeTranslation(0.0, ty);
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        CGFloat vy = [pan velocityInView:o].y;
        if (pan.state == UIGestureRecognizerStateEnded && (ty > 64.0 || vy > 420.0)) {
            if (self.onDismiss) self.onDismiss();
        } else {
            [UIView animateWithDuration:0.28 delay:0.0 usingSpringWithDamping:0.92 initialSpringVelocity:0.0
                                options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                             animations:^{ s.transform = CGAffineTransformIdentity; }
                             completion:nil];
        }
    }
}
@end

static char kDKInsFallbackPanHandlerKey;

static const CGFloat kDKInsHeaderPadX = 16.0;
static const CGFloat kDKInsHeaderPadTop = 10.0;
static const CGFloat kDKInsHeaderPadBottom = 14.0;
static const CGFloat kDKInsHeaderAvatarSize = 36.0;

static NSCache<NSString *, UIImage *> *DKInsCommentAvatarCache(void) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 48;
    });
    return cache;
}

static NSAttributedString *DKInsBuildCaptionAttributedString(NSString *text, BOOL light) {
    if (text.length == 0) return [[NSAttributedString alloc] initWithString:@""];
    UIFont *font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightRegular];
    UIColor *bodyColor = light
        ? [UIColor colorWithRed:14.0 / 255.0 green:16.0 / 255.0 blue:22.0 / 255.0 alpha:1.0]
        : [UIColor colorWithWhite:0.96 alpha:1.0];
    UIColor *tagColor = light
        ? [UIColor colorWithRed:32.0 / 255.0 green:36.0 / 255.0 blue:46.0 / 255.0 alpha:0.94]
        : [UIColor colorWithWhite:0.64 alpha:1.0];

    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineSpacing = 4.0;
    ps.lineBreakMode = NSLineBreakByWordWrapping;

    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: bodyColor,
        NSParagraphStyleAttributeName: ps,
    }];

    // 柔和区分 #话题 与 @提及，与 Instagram 图四完全一致
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"[#@][^\\s#@]+" options:0 error:nil];
    if (regex) {
        [regex enumerateMatchesInString:text options:0 range:NSMakeRange(0, text.length)
                             usingBlock:^(NSTextCheckingResult *res, __unused NSMatchingFlags flags, __unused BOOL *stop) {
            if (res && res.range.location != NSNotFound && NSMaxRange(res.range) <= attr.length) {
                [attr addAttribute:NSForegroundColorAttributeName value:tagColor range:res.range];
            }
        }];
    }
    return attr;
}

@implementation DKInstagramCommentCaptionHeaderView {
    UIButton *_avatarButton;
    UIImageView *_avatarImageView;
    UIButton *_nameButton;
    UILabel *_nameLabel;
    UILabel *_publishInfoLabel;
    UIButton *_followButton;
    UILabel *_captionLabel;
    UILabel *_dateLabel;
    UIView *_dividerView;

    NSString *_authorName;
    NSString *_avatarURL;
    NSString *_captionText;
    NSString *_publishDateText;
    NSInteger _followStatus;
    BOOL _isSelfAuthor;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        self.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
        _showFollowButton = YES;

        _avatarButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _avatarButton.layer.cornerRadius = kDKInsHeaderAvatarSize * 0.5;
        _avatarButton.clipsToBounds = YES;
        _avatarButton.layer.borderWidth = 0.5;
        [_avatarButton addTarget:self action:@selector(handleAuthorTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_avatarButton];

        _avatarImageView = [[UIImageView alloc] initWithFrame:CGRectMake(0.0, 0.0, kDKInsHeaderAvatarSize, kDKInsHeaderAvatarSize)];
        _avatarImageView.contentMode = UIViewContentModeScaleAspectFill;
        _avatarImageView.clipsToBounds = YES;
        _avatarImageView.userInteractionEnabled = NO;
        [_avatarButton addSubview:_avatarImageView];

        _nameButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _nameButton.backgroundColor = UIColor.clearColor;
        [_nameButton addTarget:self action:@selector(handleAuthorTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_nameButton];

        _nameLabel = [[UILabel alloc] init];
        _nameLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightBold];
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _nameLabel.userInteractionEnabled = NO;
        [_nameButton addSubview:_nameLabel];

        _publishInfoLabel = [UILabel new];
        _publishInfoLabel.numberOfLines = 2;
        _publishInfoLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _publishInfoLabel.userInteractionEnabled = NO;
        _publishInfoLabel.hidden = YES;
        [self addSubview:_publishInfoLabel];

        _followButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _followButton.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
        _followButton.layer.cornerRadius = 7.0;
        _followButton.layer.borderWidth = 1.0;
        _followButton.contentEdgeInsets = UIEdgeInsetsMake(0.0, 11.0, 0.0, 11.0);
        [_followButton addTarget:self action:@selector(handleFollowTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_followButton];

        _captionLabel = [[UILabel alloc] init];
        _captionLabel.numberOfLines = 0;
        _captionLabel.userInteractionEnabled = NO;
        [self addSubview:_captionLabel];

        _dateLabel = [[UILabel alloc] init];
        _dateLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightRegular];
        _dateLabel.numberOfLines = 1;
        _dateLabel.userInteractionEnabled = NO;
        [self addSubview:_dateLabel];

        _dividerView = [[UIView alloc] init];
        _dividerView.userInteractionEnabled = NO;
        [self addSubview:_dividerView];

        [self applyThemeColors];
    }
    return self;
}

- (void)setLightAppearance:(BOOL)lightAppearance {
    if (_lightAppearance == lightAppearance) return;
    _lightAppearance = lightAppearance;
    [self applyThemeColors];
}

- (void)setShowFollowButton:(BOOL)showFollowButton {
    if (_showFollowButton == showFollowButton) return;
    _showFollowButton = showFollowButton;
    [self updateFollowAppearance];
    [self setNeedsLayout];
}

- (void)applyThemeColors {
    BOOL light = _lightAppearance;
    _avatarButton.backgroundColor = light
        ? [UIColor colorWithWhite:0.0 alpha:0.06]
        : [UIColor colorWithWhite:1.0 alpha:0.12];
    _avatarButton.layer.borderColor = light
        ? [UIColor colorWithWhite:0.0 alpha:0.10].CGColor
        : [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    _nameLabel.textColor = light
        ? [UIColor colorWithRed:14.0 / 255.0 green:16.0 / 255.0 blue:22.0 / 255.0 alpha:1.0]
        : UIColor.whiteColor;
    _dateLabel.textColor = light
        ? [UIColor colorWithRed:44.0 / 255.0 green:48.0 / 255.0 blue:58.0 / 255.0 alpha:0.90]
        : [UIColor colorWithWhite:0.58 alpha:1.0];
    _dividerView.backgroundColor = light
        ? [UIColor colorWithWhite:0.0 alpha:0.12]
        : [UIColor colorWithWhite:1.0 alpha:0.10];
    _captionLabel.attributedText = DKInsBuildCaptionAttributedString(_captionText, light);
    [self updateFollowAppearance];
}

- (void)updateFollowAppearance {
    _followButton.hidden = _isSelfAuthor || !_showFollowButton;
    BOOL followed = (_followStatus > 0);
    BOOL light = _lightAppearance;
    NSString *title = (_followStatus == 2) ? @"互相关注" : (followed ? @"已关注" : @"关注");
    [_followButton setTitle:title forState:UIControlStateNormal];
    if (light) {
        [_followButton setTitleColor:[UIColor colorWithRed:14.0 / 255.0 green:16.0 / 255.0 blue:22.0 / 255.0 alpha:1.0]
                            forState:UIControlStateNormal];
        _followButton.backgroundColor = followed
            ? [UIColor colorWithWhite:0.0 alpha:0.08]
            : UIColor.clearColor;
        _followButton.layer.borderColor = [UIColor colorWithWhite:0.0 alpha:(followed ? 0.22 : 0.36)].CGColor;
    } else {
        [_followButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        _followButton.backgroundColor = followed
            ? [UIColor colorWithWhite:1.0 alpha:0.14]
            : UIColor.clearColor;
        _followButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:(followed ? 0.28 : 0.48)].CGColor;
    }
}

- (void)configureWithAuthorName:(NSString *)authorName
                    avatarImage:(UIImage *)avatarImage
                      avatarURL:(NSString *)avatarURL
                   followStatus:(NSInteger)followStatus
                   isSelfAuthor:(BOOL)isSelfAuthor
                    captionText:(NSString *)captionText
                publishDateText:(NSString *)publishDateText {
    _authorName = [authorName ?: @"" copy];
    _nameLabel.text = _authorName;

    _captionText = [captionText ?: @"" copy];
    _captionLabel.attributedText = DKInsBuildCaptionAttributedString(_captionText, _lightAppearance);
    _captionLabel.hidden = (_captionText.length == 0);

    _publishDateText = [publishDateText ?: @"" copy];
    _dateLabel.text = _publishDateText;
    _dateLabel.hidden = (_publishDateText.length == 0);

    [self updateFollowStatus:followStatus isSelfAuthor:isSelfAuthor];

    if (avatarImage) {
        _avatarImageView.image = avatarImage;
    } else if (avatarURL.length) {
        UIImage *cached = [DKInsCommentAvatarCache() objectForKey:avatarURL];
        if (cached) {
            _avatarImageView.image = cached;
        } else {
            _avatarURL = [avatarURL copy];
            NSString *urlCopy = [avatarURL copy];
            NSURL *url = [NSURL URLWithString:urlCopy];
            if (url) {
                __weak typeof(self) weakSelf = self;
                [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, __unused NSURLResponse *r, NSError *e) {
                    if (e || data.length == 0) return;
                    UIImage *decoded = [UIImage imageWithData:data];
                    if (!decoded) return;
                    [DKInsCommentAvatarCache() setObject:decoded forKey:urlCopy];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        DKInstagramCommentCaptionHeaderView *s = weakSelf;
                        if (s && [s->_avatarURL isEqualToString:urlCopy]) {
                            s->_avatarImageView.image = decoded;
                        }
                    });
                }] resume];
            }
        }
    }
    [self setNeedsLayout];
}

- (void)updateFollowStatus:(NSInteger)followStatus isSelfAuthor:(BOOL)isSelfAuthor {
    _followStatus = followStatus;
    _isSelfAuthor = isSelfAuthor;
    [self updateFollowAppearance];
    [self setNeedsLayout];
}

- (CGFloat)preferredHeightForWidth:(CGFloat)width {
    CGFloat contentW = MAX(120.0, width - kDKInsHeaderPadX * 2.0);
    CGFloat y = kDKInsHeaderPadTop + kDKInsHeaderAvatarSize;
    if (!_captionLabel.isHidden && _captionLabel.attributedText.length > 0) {
        CGRect r = [_captionLabel.attributedText boundingRectWithSize:CGSizeMake(contentW, CGFLOAT_MAX)
                                                              options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                                              context:nil];
        y += 12.0 + ceil(r.size.height);
    }
    if (!_dateLabel.isHidden && _publishDateText.length > 0) {
        y += 10.0 + ceil(_dateLabel.font.lineHeight);
    }
    y += kDKInsHeaderPadBottom + 0.5;
    return ceil(y);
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
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 20.0) return;
    CGFloat contentW = MAX(80.0, w - kDKInsHeaderPadX * 2.0);

    _avatarButton.frame = CGRectMake(kDKInsHeaderPadX, kDKInsHeaderPadTop, kDKInsHeaderAvatarSize, kDKInsHeaderAvatarSize);
    _avatarImageView.frame = _avatarButton.bounds;

    CGFloat followW = 0.0;
    CGFloat followH = 27.0;
    if (!_followButton.isHidden) {
        CGSize fs = [_followButton sizeThatFits:CGSizeMake(120.0, followH)];
        followW = MAX(54.0, ceil(fs.width));
    }
    CGFloat nameX = CGRectGetMaxX(_avatarButton.frame) + 10.0;
    CGFloat availNameW = MAX(40.0, w - kDKInsHeaderPadX - nameX - (followW > 0.0 ? (followW + 10.0) : 0.0));
    CGFloat infoW = 0.0;
    if (self.publishInfoText.length && availNameW >= 92.0) {
        CGFloat desiredW = ceil([_publishInfoLabel sizeThatFits:CGSizeMake(CGFLOAT_MAX, 34.0)].width);
        infoW = MIN(desiredW, availNameW - 52.0);
        availNameW -= infoW + 8.0;
    }
    CGSize ns = [_nameLabel sizeThatFits:CGSizeMake(availNameW, 24.0)];
    CGFloat nameW = MIN(availNameW, ceil(ns.width));
    _nameButton.frame = CGRectMake(nameX, kDKInsHeaderPadTop + (kDKInsHeaderAvatarSize - 24.0) * 0.5, nameW, 24.0);
    _nameLabel.frame = _nameButton.bounds;
    _publishInfoLabel.hidden = infoW <= 0.0;
    _publishInfoLabel.frame = CGRectMake(CGRectGetMaxX(_nameButton.frame) + 8.0,
                                         CGRectGetMidY(_nameButton.frame) - 15.0, infoW, 30.0);

    if (!_followButton.isHidden) {
        _followButton.frame = CGRectMake(CGRectGetMaxX(_nameButton.frame) + (infoW > 0.0 ? infoW + 8.0 : 0.0) + 10.0,
                                         kDKInsHeaderPadTop + (kDKInsHeaderAvatarSize - followH) * 0.5,
                                         followW, followH);
    }

    CGFloat y = kDKInsHeaderPadTop + kDKInsHeaderAvatarSize;
    if (!_captionLabel.isHidden && _captionLabel.attributedText.length > 0) {
        y += 12.0;
        CGRect r = [_captionLabel.attributedText boundingRectWithSize:CGSizeMake(contentW, CGFLOAT_MAX)
                                                              options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                                              context:nil];
        CGFloat capH = ceil(r.size.height);
        _captionLabel.frame = CGRectMake(kDKInsHeaderPadX, y, contentW, capH);
        y += capH;
    }
    if (!_dateLabel.isHidden && _publishDateText.length > 0) {
        y += 10.0;
        CGFloat dateH = ceil(_dateLabel.font.lineHeight);
        _dateLabel.frame = CGRectMake(kDKInsHeaderPadX, y, contentW, dateH);
    }

    CGFloat px = 1.0 / MAX(1.0, UIScreen.mainScreen.scale);
    _dividerView.frame = CGRectMake(0.0, MAX(0.0, h - px), w, px);
}

- (void)handleAuthorTap {
    if (self.onTapAuthor) self.onTapAuthor();
}

- (void)handleFollowTap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    if (self.onTapFollow) self.onTapFollow(_followStatus > 0);
}

#pragma mark - 兜底暗色弹窗（评论区关闭或无法挂载时依然可看完整文案与日期）

+ (UIView *)presentFallbackSheetInWindow:(UIWindow *)window
                              authorName:(NSString *)authorName
                             avatarImage:(UIImage *)avatarImage
                               avatarURL:(NSString *)avatarURL
                            followStatus:(NSInteger)followStatus
                            isSelfAuthor:(BOOL)isSelfAuthor
                        showFollowButton:(BOOL)showFollowButton
                             captionText:(NSString *)captionText
                         publishDateText:(NSString *)publishDateText
                             onTapAuthor:(void (^)(void))onTapAuthor
                             onTapFollow:(void (^)(BOOL currentlyFollowed))onTapFollow {
    if (!window) return nil;
    UIView *overlay = [[UIView alloc] initWithFrame:window.bounds];
    overlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.0];
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    UIButton *dim = [UIButton buttonWithType:UIButtonTypeCustom];
    dim.frame = overlay.bounds;
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [overlay addSubview:dim];

    CGFloat w = CGRectGetWidth(window.bounds);
    CGFloat h = CGRectGetHeight(window.bounds);
    CGFloat safeBot = window.safeAreaInsets.bottom;

    DKInstagramCommentCaptionHeaderView *header = [[DKInstagramCommentCaptionHeaderView alloc] initWithFrame:CGRectZero];
    header.lightAppearance = NO;
    header.showFollowButton = showFollowButton;
    header.onTapAuthor = onTapAuthor;
    header.onTapFollow = onTapFollow;
    [header configureWithAuthorName:authorName
                        avatarImage:avatarImage
                          avatarURL:avatarURL
                       followStatus:followStatus
                       isSelfAuthor:isSelfAuthor
                        captionText:captionText
                    publishDateText:publishDateText];

    CGFloat headerH = [header preferredHeightForWidth:w];
    CGFloat sheetH = MIN(h * 0.62, MAX(180.0, headerH + 26.0 + safeBot));
    UIView *sheet = [[UIView alloc] initWithFrame:CGRectMake(0.0, h - sheetH, w, sheetH)];
    sheet.backgroundColor = [UIColor colorWithRed:28.0 / 255.0 green:28.0 / 255.0 blue:30.0 / 255.0 alpha:0.98];
    sheet.layer.cornerRadius = 30.0;
    sheet.layer.cornerCurve = kCACornerCurveContinuous;
    sheet.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    sheet.clipsToBounds = YES;
    [overlay addSubview:sheet];

    UIView *grabberZone = [[UIView alloc] initWithFrame:CGRectMake((w - 120.0) * 0.5, 0.0, 120.0, 26.0)];
    grabberZone.backgroundColor = UIColor.clearColor;
    [sheet addSubview:grabberZone];

    UIView *grabber = [[UIView alloc] initWithFrame:CGRectMake((120.0 - 38.0) * 0.5, 10.0, 38.0, 4.0)];
    grabber.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.86];
    grabber.layer.cornerRadius = 2.0;
    grabber.userInteractionEnabled = NO;
    [grabberZone addSubview:grabber];

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0.0, 24.0, w, sheetH - 24.0 - safeBot)];
    scroll.alwaysBounceVertical = YES;
    header.frame = CGRectMake(0.0, 0.0, w, headerH);
    scroll.contentSize = CGSizeMake(w, headerH);
    [scroll addSubview:header];
    [sheet addSubview:scroll];

    __weak UIView *weakOverlay = overlay;
    __weak UIView *weakSheet = sheet;
    void (^dismissSheet)(void) = ^{
        UIView *o = weakOverlay;
        UIView *s = weakSheet;
        if (!o) return;
        [UIView animateWithDuration:0.20 animations:^{
            o.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.0];
            s.transform = CGAffineTransformMakeTranslation(0.0, CGRectGetHeight(s.bounds) + 24.0);
        } completion:^(__unused BOOL f) {
            [o removeFromSuperview];
        }];
    };
    [dim addAction:[UIAction actionWithHandler:^(__unused UIAction *a) {
        dismissSheet();
    }] forControlEvents:UIControlEventTouchUpInside];

    DKInsFallbackSheetPanHandler *panHandler = [DKInsFallbackSheetPanHandler new];
    panHandler.overlay = overlay;
    panHandler.sheet = sheet;
    panHandler.onDismiss = dismissSheet;
    objc_setAssociatedObject(overlay, &kDKInsFallbackPanHandlerKey, panHandler, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:panHandler action:@selector(handlePan:)];
    [grabberZone addGestureRecognizer:pan];

    [window addSubview:overlay];
    sheet.transform = CGAffineTransformMakeTranslation(0.0, sheetH + 24.0);
    [UIView animateWithDuration:0.32 delay:0.0 usingSpringWithDamping:0.92 initialSpringVelocity:0.1
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        overlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.42];
        sheet.transform = CGAffineTransformIdentity;
    } completion:nil];
    return overlay;
}

@end
