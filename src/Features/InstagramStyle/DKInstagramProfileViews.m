//
//  DKInstagramProfileViews.m
//  DYKiller / Dye
//

#import "DKInstagramProfileViews.h"
#import "DKFeedHorizontalWake.h"
#import "DKInstagramNoteComposer.h"
#import "DKInstagramVariableBlurView.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>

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

#pragma mark - Instagram Profile 顶栏

@implementation DKInstagramProfileNavBarView {
    DKInstagramVariableBlurView *_blurView;
    UIButton *_leadingBtn;
    UIButton *_titleBtn;
    UIButton *_secTrailBtn;
    UIButton *_trailBtn;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;

        _blurView = [[DKInstagramVariableBlurView alloc] initWithFrame:CGRectZero];
        _blurView.direction = DKInstagramBlurDirectionTopToBottom;
        _blurView.blurRadius = 18.0;
        _blurView.rampSpan = 0.72;
        _blurView.curveExponent = 1.25;
        [self addSubview:_blurView];

        _leadingBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        _leadingBtn.titleLabel.font = [UIFont systemFontOfSize:24.0 weight:UIFontWeightLight];
        [_leadingBtn addTarget:self action:@selector(handleLeading) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_leadingBtn];

        _titleBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        _titleBtn.titleLabel.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightBold];
        _titleBtn.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [_titleBtn addTarget:self action:@selector(handleTitle) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_titleBtn];

        _secTrailBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        _secTrailBtn.titleLabel.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightRegular];
        [_secTrailBtn addTarget:self action:@selector(handleSecTrail) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_secTrailBtn];

        _trailBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        _trailBtn.titleLabel.font = [UIFont systemFontOfSize:22.0 weight:UIFontWeightRegular];
        [_trailBtn addTarget:self action:@selector(handleTrail) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_trailBtn];

        [self refreshTheme];
    }
    return self;
}

- (void)setIsSelfProfile:(BOOL)isSelfProfile {
    _isSelfProfile = isSelfProfile;
    [self refreshTheme];
}

- (void)setTitleText:(NSString *)titleText {
    _titleText = [titleText copy] ?: @"";
    NSString *shown = _isSelfProfile
        ? (_titleText.length ? [NSString stringWithFormat:@"%@ ▾", _titleText] : @"主页 ▾")
        : (_titleText.length ? _titleText : @"主页");
    [_titleBtn setTitle:shown forState:UIControlStateNormal];
}

- (void)refreshTheme {
    BOOL dark = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    UIColor *bg = dark ? UIColor.blackColor : UIColor.whiteColor;
    UIColor *ink = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.08 alpha:1.0];
    _blurView.tintColorOverride = bg;
    _blurView.tintMaxAlpha = dark ? 0.72 : 0.78;
    _leadingBtn.tintColor = ink;
    _titleBtn.tintColor = ink;
    _secTrailBtn.tintColor = ink;
    _trailBtn.tintColor = ink;

    [_leadingBtn setTitle:(_isSelfProfile ? @"＋" : @"‹") forState:UIControlStateNormal];
    _leadingBtn.titleLabel.font = [UIFont systemFontOfSize:(_isSelfProfile ? 25.0 : 30.0) weight:UIFontWeightLight];
    [_secTrailBtn setTitle:(_isSelfProfile ? @"⚙" : @"🔍") forState:UIControlStateNormal];
    [_trailBtn setTitle:(_isSelfProfile ? @"≡" : @"•••") forState:UIControlStateNormal];
    _trailBtn.titleLabel.font = [UIFont systemFontOfSize:(_isSelfProfile ? 24.0 : 15.0) weight:UIFontWeightMedium];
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
    _blurView.frame = CGRectMake(0.0, 0.0, w, h + 10.0);
    _leadingBtn.frame = CGRectMake(8.0, barY, 44.0, barH);
    _trailBtn.frame = CGRectMake(w - 50.0, barY, 44.0, barH);
    _secTrailBtn.frame = CGRectMake(w - 92.0, barY, 42.0, barH);
    _titleBtn.frame = CGRectMake(56.0, barY, MAX(80.0, w - 152.0), barH);
}

- (void)handleLeading { if (self.onTapLeading) self.onTapLeading(); }
- (void)handleTitle { if (self.onTapTitle) self.onTapTitle(); }
- (void)handleSecTrail { if (self.onTapSecondaryTrailing) self.onTapSecondaryTrailing(); }
- (void)handleTrail { if (self.onTapTrailing) self.onTapTrailing(); }

@end

#pragma mark - Instagram Profile 头部信息卡

@implementation DKInstagramProfileHeaderView {
    DKInsProfileSnapshot *_snap;
    UIView *_avatarRing;
    UIImageView *_avatarIV;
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

        _avatarRing = [[UIView alloc] init];
        _avatarRing.layer.cornerRadius = 44.0;
        _avatarRing.layer.borderWidth = 1.5;
        [self addSubview:_avatarRing];

        _avatarIV = [[UIImageView alloc] init];
        _avatarIV.contentMode = UIViewContentModeScaleAspectFill;
        _avatarIV.clipsToBounds = YES;
        _avatarIV.layer.cornerRadius = 40.0;
        [self addSubview:_avatarIV];

        _avatarBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        [_avatarBtn addTarget:self action:@selector(handleAvatarTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_avatarBtn];

        _noteBubble = [[DKInstagramNoteBubbleView alloc] initWithFrame:CGRectZero];
        _noteBubble.placeholderText = @"分享想法...";
        [_noteBubble addTarget:self action:@selector(handleNoteTap) forControlEvents:UIControlEventTouchUpInside];
        _noteBubble.hidden = YES;
        [self addSubview:_noteBubble];

        _nameLabel = [[UILabel alloc] init];
        _nameLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_nameLabel];

        _postStatBtn = [self makeStatButtonWithAction:nil];
        _followerStatBtn = [self makeStatButtonWithAction:@selector(handleFollowersTap)];
        _followingStatBtn = [self makeStatButtonWithAction:@selector(handleFollowingTap)];

        _bioLabel = [[UILabel alloc] init];
        _bioLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightRegular];
        _bioLabel.numberOfLines = 4;
        [self addSubview:_bioLabel];

        _metaLabel = [[UILabel alloc] init];
        _metaLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
        [self addSubview:_metaLabel];

        _primaryBtn = [self makePillButtonWithAction:@selector(handlePrimaryTap)];
        _secondaryBtn = [self makePillButtonWithAction:@selector(handleSecondaryTap)];
        _accessoryBtn = [self makePillButtonWithAction:@selector(handleAccessoryTap)];
        [_accessoryBtn setTitle:@"👤+" forState:UIControlStateNormal];
        _accessoryBtn.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];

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
    [self addSubview:btn];
    return btn;
}

- (UIButton *)makePillButtonWithAction:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.layer.cornerRadius = 9.0;
    if (@available(iOS 13.0, *)) {
        btn.layer.cornerCurve = kCACornerCurveContinuous;
    }
    btn.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:btn];
    return btn;
}

- (NSAttributedString *)statAttrWithNumber:(NSString *)num label:(NSString *)lbl dark:(BOOL)dark {
    UIColor *ink = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.08 alpha:1.0];
    UIColor *sub = dark ? [UIColor colorWithWhite:0.78 alpha:1.0] : [UIColor colorWithWhite:0.25 alpha:1.0];
    NSMutableAttributedString *att = [[NSMutableAttributedString alloc] init];
    [att appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@\n", num]
                                                                attributes:@{
        NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:16.0 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: ink,
    }]];
    [att appendAttributedString:[[NSAttributedString alloc] initWithString:lbl
                                                                attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:12.5 weight:UIFontWeightRegular],
        NSForegroundColorAttributeName: sub,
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
    _noteBubble.hidden = !snapshot.isSelfProfile;

    if (snapshot.avatarImage) {
        _avatarIV.image = snapshot.avatarImage;
    } else if (snapshot.avatarURL.length) {
        UIImage *cached = [DKInsProfileAvatarCache() objectForKey:snapshot.avatarURL];
        if (cached) {
            _avatarIV.image = cached;
        } else {
            NSURL *u = [NSURL URLWithString:snapshot.avatarURL];
            NSString *urlKey = [snapshot.avatarURL copy];
            if (u) {
                __weak typeof(self) weakSelf = self;
                [[NSURLSession.sharedSession dataTaskWithURL:u completionHandler:^(NSData *d, __unused NSURLResponse *r, NSError *e) {
                    if (e || d.length == 0) return;
                    UIImage *im = [UIImage imageWithData:d];
                    if (!im) return;
                    [DKInsProfileAvatarCache() setObject:im forKey:urlKey];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        DKInstagramProfileHeaderView *s = weakSelf;
                        if (s && [s->_snap.avatarURL isEqualToString:urlKey]) {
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
    UIColor *bg = dark ? UIColor.blackColor : UIColor.whiteColor;
    UIColor *ink = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.08 alpha:1.0];
    UIColor *subInk = dark ? [UIColor colorWithWhite:0.64 alpha:1.0] : [UIColor colorWithWhite:0.46 alpha:1.0];
    UIColor *pillBg = dark
        ? [UIColor colorWithRed:38.0 / 255.0 green:38.0 / 255.0 blue:42.0 / 255.0 alpha:1.0]
        : [UIColor colorWithRed:239.0 / 255.0 green:239.0 / 255.0 blue:242.0 / 255.0 alpha:1.0];

    self.backgroundColor = bg;
    _avatarRing.layer.borderColor = (dark ? [UIColor colorWithWhite:1.0 alpha:0.22] : [UIColor colorWithWhite:0.0 alpha:0.12]).CGColor;
    _avatarIV.backgroundColor = pillBg;
    _nameLabel.textColor = ink;
    _bioLabel.textColor = ink;
    _metaLabel.textColor = subInk;

    _noteBubble.darkTheme = dark;
    _noteBubble.noteText = DKInstagramReadSelfNote();

    [_postStatBtn setAttributedTitle:[self statAttrWithNumber:DKInsFormatProfileStat(_snap.postCount) label:@"篇作品" dark:dark]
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
            _primaryBtn.backgroundColor = [UIColor colorWithRed:0.0 green:149.0 / 255.0 blue:246.0 / 255.0 alpha:1.0];
            [_primaryBtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        }
        [_secondaryBtn setTitle:@"发消息" forState:UIControlStateNormal];
        _secondaryBtn.backgroundColor = pillBg;
        [_secondaryBtn setTitleColor:ink forState:UIControlStateNormal];
    }
    _accessoryBtn.backgroundColor = pillBg;
    [_accessoryBtn setTitleColor:ink forState:UIControlStateNormal];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (previousTraitCollection.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
        [self refreshThemeAndNote];
    }
}

- (CGFloat)preferredHeightForWidth:(CGFloat)width {
    CGFloat w = MAX(300.0, width);
    CGFloat topPad = _snap.isSelfProfile ? 30.0 : 12.0;
    CGFloat y = topPad + 88.0 + 12.0;
    if (!_bioLabel.isHidden && _bioLabel.text.length > 0) {
        CGSize bs = [_bioLabel sizeThatFits:CGSizeMake(w - 32.0, 82.0)];
        y += ceil(bs.height) + 6.0;
    }
    if (!_metaLabel.isHidden && _metaLabel.text.length > 0) {
        y += 18.0 + 6.0;
    }
    y += 34.0 + 16.0; // 按钮行 + 底部留白
    return ceil(y);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    if (w <= 20.0) return;

    CGFloat topPad = _snap.isSelfProfile ? 30.0 : 12.0;
    CGFloat avX = 16.0;
    _avatarRing.frame = CGRectMake(avX, topPad, 88.0, 88.0);
    _avatarIV.frame = CGRectInset(_avatarRing.frame, 4.0, 4.0);
    _avatarBtn.frame = _avatarRing.frame;

    if (!_noteBubble.isHidden) {
        CGSize bsz = [_noteBubble preferredBubbleSizeWithMaxWidth:108.0];
        _noteBubble.frame = CGRectMake(avX + (88.0 - bsz.width) * 0.5, MAX(0.0, topPad - bsz.height + 12.0), bsz.width, bsz.height);
    }

    CGFloat rightX = CGRectGetMaxX(_avatarRing.frame) + 20.0;
    CGFloat rightW = MAX(140.0, w - rightX - 16.0);
    _nameLabel.frame = CGRectMake(rightX, topPad + 6.0, rightW, 22.0);

    CGFloat colW = rightW / 3.0;
    CGFloat statY = topPad + 34.0;
    _postStatBtn.frame = CGRectMake(rightX, statY, colW, 44.0);
    _followerStatBtn.frame = CGRectMake(rightX + colW, statY, colW, 44.0);
    _followingStatBtn.frame = CGRectMake(rightX + colW * 2.0, statY, colW, 44.0);

    CGFloat y = CGRectGetMaxY(_avatarRing.frame) + 12.0;
    if (!_bioLabel.isHidden) {
        CGSize bs = [_bioLabel sizeThatFits:CGSizeMake(w - 32.0, 82.0)];
        _bioLabel.frame = CGRectMake(16.0, y, w - 32.0, ceil(bs.height));
        y = CGRectGetMaxY(_bioLabel.frame) + 6.0;
    }
    if (!_metaLabel.isHidden) {
        _metaLabel.frame = CGRectMake(16.0, y, w - 32.0, 18.0);
        y = CGRectGetMaxY(_metaLabel.frame) + 6.0;
    }

    CGFloat gap = 6.0;
    CGFloat accW = 36.0;
    CGFloat btnW = (w - 32.0 - accW - gap * 2.0) * 0.5;
    _primaryBtn.frame = CGRectMake(16.0, y, btnW, 34.0);
    _secondaryBtn.frame = CGRectMake(CGRectGetMaxX(_primaryBtn.frame) + gap, y, btnW, 34.0);
    _accessoryBtn.frame = CGRectMake(CGRectGetMaxX(_secondaryBtn.frame) + gap, y, accW, 34.0);
}

- (void)handleAvatarTap { if (self.onTapAvatar) self.onTapAvatar(); }
- (void)handleNoteTap { if (self.onTapNote) self.onTapNote(); }
- (void)handleFollowersTap { if (self.onTapFollowers) self.onTapFollowers(); }
- (void)handleFollowingTap { if (self.onTapFollowing) self.onTapFollowing(); }
- (void)handlePrimaryTap { if (self.onTapPrimaryButton) self.onTapPrimaryButton(); }
- (void)handleSecondaryTap { if (self.onTapSecondaryButton) self.onTapSecondaryButton(); }
- (void)handleAccessoryTap { if (self.onTapAccessoryButton) self.onTapAccessoryButton(); }

@end

#pragma mark - Instagram Profile 图标标签栏矢量图标

UIImage *DKInstagramProfileTabIconForTitle(NSString *title, BOOL selected, BOOL darkTheme) {
    UIColor *ink = darkTheme
        ? [UIColor colorWithWhite:1.0 alpha:(selected ? 1.0 : 0.48)]
        : [UIColor colorWithWhite:0.08 alpha:(selected ? 1.0 : 0.42)];

    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
    fmt.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(24.0, 24.0) format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGContextRef c = ctx.CGContext;
            CGContextSetStrokeColorWithColor(c, ink.CGColor);
            CGContextSetFillColorWithColor(c, ink.CGColor);
            CGContextSetLineWidth(c, selected ? 2.0 : 1.75);
            CGContextSetLineCap(c, kCGLineCapRound);
            CGContextSetLineJoin(c, kCGLineJoinRound);

            if ([title containsString:@"喜欢"]) {
                // 红心轮廓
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
                CGContextStrokePath(c);
            } else if ([title containsString:@"收藏"]) {
                // 书签轮廓
                UIBezierPath *p = [UIBezierPath bezierPath];
                [p moveToPoint:CGPointMake(5.2, 4.2)];
                [p addLineToPoint:CGPointMake(18.8, 4.2)];
                [p addLineToPoint:CGPointMake(18.8, 20.0)];
                [p addLineToPoint:CGPointMake(12.0, 15.4)];
                [p addLineToPoint:CGPointMake(5.2, 20.0)];
                [p closePath];
                CGContextAddPath(c, p.CGPath);
                CGContextStrokePath(c);
            } else if ([title containsString:@"私密"] || [title containsString:@"锁"]) {
                // 挂锁
                UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(5.0, 10.5, 14.0, 9.5) cornerRadius:2.5];
                CGContextAddPath(c, body.CGPath);
                CGContextStrokePath(c);
                UIBezierPath *shackle = [UIBezierPath bezierPathWithArcCenter:CGPointMake(12.0, 10.5)
                                                                       radius:4.2
                                                                   startAngle:(CGFloat)M_PI
                                                                     endAngle:0.0
                                                                    clockwise:YES];
                CGContextAddPath(c, shackle.CGPath);
                CGContextStrokePath(c);
            } else if ([title containsString:@"推荐"] || [title containsString:@"日常"] || [title containsString:@"动态"]) {
                // Reels 圆角影片播放框
                UIBezierPath *box = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(3.5, 3.5, 17.0, 17.0) cornerRadius:4.5];
                CGContextAddPath(c, box.CGPath);
                CGContextStrokePath(c);
                UIBezierPath *tri = [UIBezierPath bezierPath];
                [tri moveToPoint:CGPointMake(10.0, 8.6)];
                [tri addLineToPoint:CGPointMake(16.0, 12.0)];
                [tri addLineToPoint:CGPointMake(10.0, 15.4)];
                [tri closePath];
                CGContextAddPath(c, tri.CGPath);
                CGContextFillPath(c);
            } else {
                // 默认：经典 3×3 作品网格
                CGRect outer = CGRectMake(3.5, 3.5, 17.0, 17.0);
                CGContextStrokeRect(c, outer);
                CGContextMoveToPoint(c, 9.16, 3.5);
                CGContextAddLineToPoint(c, 9.16, 20.5);
                CGContextMoveToPoint(c, 14.83, 3.5);
                CGContextAddLineToPoint(c, 14.83, 20.5);
                CGContextMoveToPoint(c, 3.5, 9.16);
                CGContextAddLineToPoint(c, 20.5, 9.16);
                CGContextMoveToPoint(c, 3.5, 14.83);
                CGContextAddLineToPoint(c, 20.5, 14.83);
                CGContextStrokePath(c);
            }
        }];
}
