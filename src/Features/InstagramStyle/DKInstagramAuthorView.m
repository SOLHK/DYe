//
//  DKInstagramAuthorView.m
//  DYKiller / Dye
//
//  Instagram Reels 风格左下角作者信息区实现（真实头像、真实关注、真实音乐、两行可折叠文案）。
//

#import "DKInstagramAuthorView.h"
#import "DKTabBarIconDraw.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>

static const CGFloat kDKInsAvatarSize = 34.0;
static const CGFloat kDKInsRowGap = 6.0;
static const CGFloat kDKInsCaptionCollapsedMaxLines = 2;
static const CGFloat kDKInsCaptionExpandedMaxHeight = 168.0;

static const char *const kDKInsMusicNotePath =
    "M9.2 18.2 A2.6 2.2 0 1 1 6.6 16.0 C7.5 16.0 8.3 16.3 8.8 16.8 V6.4 L19.0 4.4 V15.2 "
    "A2.6 2.2 0 1 1 16.4 13.0 C17.3 13.0 18.1 13.3 18.6 13.8 V7.7 L9.8 9.4 V18.2 Z";

static NSCache<NSString *, UIImage *> *DKInsAvatarImageCache(void) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 80;
    });
    return cache;
}

static void DKInsApplyTextShadow(CALayer *layer, float opacity) {
    layer.shadowColor = UIColor.blackColor.CGColor;
    layer.shadowOffset = CGSizeMake(0.0, 1.0);
    layer.shadowRadius = 2.4;
    layer.shadowOpacity = opacity;
}

@implementation DKInstagramAuthorView {
    UIButton *_avatarButton;
    UIImageView *_avatarImageView;
    UIButton *_nameButton;
    UILabel *_nameLabel;
    UIButton *_followButton;

    UIButton *_musicButton;
    CAShapeLayer *_musicNoteLayer;
    UILabel *_musicLabel;

    UIScrollView *_captionScrollView;
    UILabel *_captionLabel;
    UIButton *_captionToggleButton;
    UITapGestureRecognizer *_captionTap;

    NSString *_awemeID;
    NSString *_avatarURL;
    NSString *_authorName;
    NSString *_musicTitle;
    NSString *_captionText;
    NSInteger _followStatus;
    BOOL _isSelfAuthor;
    BOOL _expanded;
    BOOL _captionTruncated;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        self.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
        _showFollowButton = YES;

        // 1. 圆形头像
        _avatarButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _avatarButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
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

        // 3. 关注 / 已关注 按钮
        _followButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _followButton.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
        _followButton.layer.cornerRadius = 7.0;
        _followButton.layer.borderWidth = 1.0;
        _followButton.contentEdgeInsets = UIEdgeInsetsMake(0.0, 10.0, 0.0, 10.0);
        [_followButton addTarget:self action:@selector(handleFollowTap) forControlEvents:UIControlEventTouchUpInside];
        [_followButton addTarget:self action:@selector(handleControlPressDown:)
                forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [_followButton addTarget:self action:@selector(handleControlPressUp:)
                forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        [self addSubview:_followButton];

        // 4. 第二行：音乐音符 + 音乐名称
        _musicButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _musicButton.backgroundColor = UIColor.clearColor;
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

        // 5. 第三行：视频描述（最多两行折叠，支持点击展开和收起）
        _captionScrollView = [[UIScrollView alloc] init];
        _captionScrollView.backgroundColor = UIColor.clearColor;
        _captionScrollView.showsVerticalScrollIndicator = YES;
        _captionScrollView.showsHorizontalScrollIndicator = NO;
        _captionScrollView.scrollEnabled = NO;
        [self addSubview:_captionScrollView];

        _captionLabel = [[UILabel alloc] init];
        _captionLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightRegular];
        _captionLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.95];
        _captionLabel.numberOfLines = kDKInsCaptionCollapsedMaxLines;
        _captionLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _captionLabel.userInteractionEnabled = YES;
        DKInsApplyTextShadow(_captionLabel.layer, 0.38f);
        [_captionScrollView addSubview:_captionLabel];

        _captionTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleCaptionTap)];
        [_captionScrollView addGestureRecognizer:_captionTap];

        _captionToggleButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _captionToggleButton.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
        _captionToggleButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        [_captionToggleButton setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.78] forState:UIControlStateNormal];
        [_captionToggleButton addTarget:self action:@selector(handleCaptionTap) forControlEvents:UIControlEventTouchUpInside];
        _captionToggleButton.hidden = YES;
        [self addSubview:_captionToggleButton];

        [self rebuildMusicGlyph];
        [self updateFollowAppearance];
    }
    return self;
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
    BOOL modelChanged = awemeID.length && ![awemeID isEqualToString:_awemeID];
    if (modelChanged) {
        _awemeID = [awemeID copy];
        _expanded = NO;
        _captionScrollView.contentOffset = CGPointZero;
        _avatarImageView.image = nil;
    } else if (!_awemeID && awemeID.length) {
        _awemeID = [awemeID copy];
    }

    _authorName = authorName ?: @"";
    _nameLabel.text = _authorName;

    _musicTitle = musicTitle ?: @"";
    _musicLabel.text = _musicTitle;
    _musicButton.hidden = (_musicTitle.length == 0);

    _captionText = captionText ?: @"";
    _captionLabel.text = _captionText;
    _captionLabel.numberOfLines = _expanded ? 0 : kDKInsCaptionCollapsedMaxLines;
    _captionScrollView.hidden = (_captionText.length == 0);

    [self updateFollowStatus:followStatus isSelfAuthor:isSelfAuthor];

    if (avatarImage) {
        _avatarImageView.image = avatarImage;
    } else if (avatarURL.length) {
        UIImage *cached = [DKInsAvatarImageCache() objectForKey:avatarURL];
        if (cached) {
            _avatarImageView.image = cached;
        } else if (![avatarURL isEqualToString:_avatarURL] || !_avatarImageView.image) {
            _avatarURL = [avatarURL copy];
            NSString *expectedAweme = _awemeID;
            NSString *urlCopy = [avatarURL copy];
            NSURL *url = [NSURL URLWithString:urlCopy];
            if (url) {
                __weak typeof(self) weakSelf = self;
                [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, __unused NSURLResponse *resp, NSError *err) {
                    if (err || data.length == 0) return;
                    UIImage *decoded = [UIImage imageWithData:data];
                    if (!decoded) return;
                    [DKInsAvatarImageCache() setObject:decoded forKey:urlCopy];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        DKInstagramAuthorView *strongSelf = weakSelf;
                        if (!strongSelf || (expectedAweme.length && ![strongSelf->_awemeID isEqualToString:expectedAweme])) return;
                        if (!strongSelf->_avatarImageView.image) {
                            strongSelf->_avatarImageView.image = decoded;
                        }
                    });
                }] resume];
            }
        }
    }

    [self setNeedsLayout];
}

- (void)updateAvatarImage:(UIImage *)avatarImage {
    if (avatarImage && _avatarImageView.image != avatarImage) {
        _avatarImageView.image = avatarImage;
    }
}

- (void)updateFollowStatus:(NSInteger)followStatus isSelfAuthor:(BOOL)isSelfAuthor {
    _followStatus = followStatus;
    _isSelfAuthor = isSelfAuthor;
    [self updateFollowAppearance];
    [self setNeedsLayout];
}

- (void)setShowFollowButton:(BOOL)showFollowButton {
    if (_showFollowButton == showFollowButton) return;
    _showFollowButton = showFollowButton;
    [self updateFollowAppearance];
    [self setNeedsLayout];
}

- (void)updateFollowAppearance {
    _followButton.hidden = _isSelfAuthor || !_showFollowButton;
    BOOL followed = (_followStatus > 0);
    NSString *title = (_followStatus == 2) ? @"互相关注" : (followed ? @"已关注" : @"关注");
    [_followButton setTitle:title forState:UIControlStateNormal];
    [_followButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    if (followed) {
        _followButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.18];
        _followButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
    } else {
        _followButton.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.18];
        _followButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.72].CGColor;
    }
}

- (void)setExpanded:(BOOL)expanded animated:(BOOL)animated {
    if (_expanded == expanded) return;
    _expanded = expanded;
    _captionLabel.numberOfLines = expanded ? 0 : kDKInsCaptionCollapsedMaxLines;
    _captionScrollView.scrollEnabled = expanded;
    if (!expanded) _captionScrollView.contentOffset = CGPointZero;
    void (^apply)(void) = ^{
        [self setNeedsLayout];
        [self layoutIfNeeded];
        if (self.onToggleExpanded) self.onToggleExpanded(expanded);
    };
    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.24 delay:0.0 usingSpringWithDamping:0.88 initialSpringVelocity:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:apply completion:nil];
    } else {
        apply();
    }
}

- (CGSize)captionFullSizeForWidth:(CGFloat)width {
    if (_captionText.length == 0 || width <= 1.0) return CGSizeZero;
    CGRect r = [_captionText boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
                                          options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                       attributes:@{ NSFontAttributeName: _captionLabel.font }
                                          context:nil];
    return CGSizeMake(ceil(r.size.width), ceil(r.size.height));
}

- (CGFloat)preferredHeightForWidth:(CGFloat)maxWidth {
    CGFloat y = kDKInsAvatarSize; // 第一行高度固定为头像 34pt
    if (!_musicButton.isHidden) {
        y += kDKInsRowGap + 18.0;
    }
    if (!_captionScrollView.isHidden) {
        CGFloat lineH = ceil(_captionLabel.font.lineHeight);
        CGFloat twoLineH = lineH * kDKInsCaptionCollapsedMaxLines + 2.0;
        CGFloat fullH = [self captionFullSizeForWidth:maxWidth].height;
        _captionTruncated = (fullH > twoLineH + 2.0);
        _captionTap.enabled = (_captionTruncated || _expanded);
        CGFloat shownH = _expanded ? MIN(fullH, kDKInsCaptionExpandedMaxHeight) : MIN(fullH, twoLineH);
        y += kDKInsRowGap + MAX(lineH, shownH);
        if (_captionTruncated) {
            y += 20.0;
        }
    } else {
        _captionTruncated = NO;
    }
    return ceil(y);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    if (w <= 1.0) return;

    // 第一行：[34pt 圆形头像] + 8pt + [作者名] + 8pt + [关注按钮]
    _avatarButton.frame = CGRectMake(0.0, 0.0, kDKInsAvatarSize, kDKInsAvatarSize);
    _avatarImageView.frame = _avatarButton.bounds;

    CGFloat followW = 0.0;
    CGFloat followH = 26.0;
    if (!_followButton.isHidden) {
        CGSize fSize = [_followButton sizeThatFits:CGSizeMake(120.0, followH)];
        followW = MAX(52.0, ceil(fSize.width));
    }
    CGFloat nameX = CGRectGetMaxX(_avatarButton.frame) + 9.0;
    CGFloat availNameW = MAX(40.0, w - nameX - (followW > 0.0 ? (followW + 10.0) : 0.0));
    CGSize nameSize = [_nameLabel sizeThatFits:CGSizeMake(availNameW, 24.0)];
    CGFloat nameW = MIN(availNameW, ceil(nameSize.width));
    _nameButton.frame = CGRectMake(nameX, (kDKInsAvatarSize - 24.0) * 0.5, nameW, 24.0);
    _nameLabel.frame = _nameButton.bounds;

    if (!_followButton.isHidden) {
        _followButton.frame = CGRectMake(CGRectGetMaxX(_nameButton.frame) + 8.0,
                                         (kDKInsAvatarSize - followH) * 0.5,
                                         followW, followH);
    }

    CGFloat y = kDKInsAvatarSize;

    // 第二行：[♪] + 音乐名称
    if (!_musicButton.isHidden) {
        y += kDKInsRowGap;
        CGFloat musicH = 18.0;
        _musicButton.frame = CGRectMake(0.0, y, w, musicH);
        _musicNoteLayer.frame = CGRectMake(0.0, (musicH - 13.0) * 0.5, 13.0, 13.0);
        _musicLabel.frame = CGRectMake(18.0, 0.0, MAX(0.0, w - 18.0), musicH);
        y += musicH;
    }

    // 第三行：视频描述（两行折叠 / 展开滚动）
    if (!_captionScrollView.isHidden) {
        y += kDKInsRowGap;
        CGFloat lineH = ceil(_captionLabel.font.lineHeight);
        CGFloat twoLineH = lineH * kDKInsCaptionCollapsedMaxLines + 2.0;
        CGFloat fullH = MAX(lineH, [self captionFullSizeForWidth:w].height);
        _captionTruncated = (fullH > twoLineH + 2.0);
        _captionTap.enabled = (_captionTruncated || _expanded);
        CGFloat shownH = _expanded ? MIN(fullH, kDKInsCaptionExpandedMaxHeight) : MIN(fullH, twoLineH);

        _captionScrollView.frame = CGRectMake(0.0, y, w, shownH);
        _captionScrollView.scrollEnabled = (_expanded && fullH > kDKInsCaptionExpandedMaxHeight + 1.0);
        _captionScrollView.contentSize = CGSizeMake(w, _expanded ? fullH : shownH);
        _captionLabel.frame = CGRectMake(0.0, 0.0, w, _expanded ? fullH : shownH);
        y += shownH;

        _captionToggleButton.hidden = !_captionTruncated;
        if (_captionTruncated) {
            [_captionToggleButton setTitle:(_expanded ? @"收起" : @"展开") forState:UIControlStateNormal];
            _captionToggleButton.frame = CGRectMake(0.0, y + 2.0, 44.0, 18.0);
        }
    } else {
        _captionToggleButton.hidden = YES;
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
    return [super hitTest:point withEvent:event];
}

#pragma mark - 交互回调

- (void)handleControlPressDown:(UIButton *)btn {
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    [UIView animateWithDuration:0.10 animations:^{ btn.transform = CGAffineTransformMakeScale(0.92, 0.92); }];
}

- (void)handleControlPressUp:(UIButton *)btn {
    [UIView animateWithDuration:0.20 delay:0.0 usingSpringWithDamping:0.75 initialSpringVelocity:0.0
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
    if (!_captionTruncated && !_expanded) return;
    [self setExpanded:!_expanded animated:YES];
}

@end
