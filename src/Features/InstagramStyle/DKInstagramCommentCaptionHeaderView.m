//
//  DKInstagramCommentCaptionHeaderView.m
//  DYKiller / Dye
//

#import "DKInstagramCommentCaptionHeaderView.h"
#import "DKInstagramAuthorView.h"

#import <QuartzCore/QuartzCore.h>

static const CGFloat kDKCapPadLeft = 16.0;
static const CGFloat kDKCapPadRight = 16.0;
static const CGFloat kDKCapPadTop = 12.0;
static const CGFloat kDKCapPadBottom = 12.0;
static const CGFloat kDKCapAvatarSide = 32.0;
static const CGFloat kDKCapAvatarGap = 10.0;
static const CGFloat kDKCapTextLeft = kDKCapPadLeft + kDKCapAvatarSide + kDKCapAvatarGap; // 58.0pt，与下方评论区正文列严格对齐

@implementation DKInstagramCommentCaptionHeaderView {
    UIButton *_authorHitArea;
    UIImageView *_avatarView;
    UILabel *_nameLabel;
    UILabel *_authorBadgeLabel;
    UIButton *_followButton;
    UILabel *_captionLabel;
    UILabel *_metaFooterLabel;
    UIView *_bottomSeparator;

    NSString *_loadedAvatarURL;
    NSArray<NSString *> *_avatarURLs;
    NSString *_authorUID;
    BOOL _hasRealAvatar;
    NSUInteger _avatarLoadToken;
    NSString *_authorName;
    NSString *_captionText;
    NSString *_publishDateText;
    NSAttributedString *_publishInfoText;
    NSInteger _followStatus;
    BOOL _isSelfAuthor;

    BOOL _captionDirty;
    CGFloat _cachedMeasureWidth;
    CGFloat _cachedPreferredHeight;
    CGFloat _cachedCaptionHeight;
}

+ (NSCache<NSString *, UIImage *> *)avatarCache {
    static NSCache<NSString *, UIImage *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 64;
    });
    return cache;
}

+ (NSRegularExpression *)topicAndMentionRegex {
    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = [NSRegularExpression regularExpressionWithPattern:@"[#@][^\\s#@]+"
                                                          options:0
                                                            error:NULL];
    });
    return regex;
}

+ (NSRegularExpression *)datePresenceRegex {
    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = [NSRegularExpression regularExpressionWithPattern:@"(\\d{1,4}[-/.年]\\d{1,2})|(\\d{1,2}月\\d{1,2}日)|(\\d{1,2}:\\d{2})|(刚刚|分钟前|小时前|昨天|前天|天前)"
                                                          options:0
                                                            error:NULL];
    });
    return regex;
}

+ (NSRegularExpression *)secondsTrimRegex {
    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = [NSRegularExpression regularExpressionWithPattern:@"(\\b\\d{1,2}:\\d{2}):\\d{2}\\b"
                                                          options:0
                                                            error:NULL];
    });
    return regex;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        _showFollowButton = YES;
        _lightAppearance = NO;
        _captionDirty = YES;
        _cachedMeasureWidth = -1.0;

        _authorHitArea = [UIButton buttonWithType:UIButtonTypeCustom];
        _authorHitArea.backgroundColor = UIColor.clearColor;
        [_authorHitArea addTarget:self action:@selector(handleAuthorTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_authorHitArea];

        _avatarView = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, kDKCapAvatarSide, kDKCapAvatarSide)];
        _avatarView.contentMode = UIViewContentModeScaleAspectFill;
        _avatarView.clipsToBounds = YES;
        _avatarView.layer.cornerRadius = kDKCapAvatarSide * 0.5;
        _avatarView.layer.borderWidth = 0.5;
        _avatarView.userInteractionEnabled = NO;
        [_authorHitArea addSubview:_avatarView];

        _nameLabel = [[UILabel alloc] init];
        _nameLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
        _nameLabel.numberOfLines = 1;
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _nameLabel.userInteractionEnabled = NO;
        [_authorHitArea addSubview:_nameLabel];

        _authorBadgeLabel = [[UILabel alloc] init];
        _authorBadgeLabel.text = @"作者";
        _authorBadgeLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold];
        _authorBadgeLabel.textAlignment = NSTextAlignmentCenter;
        _authorBadgeLabel.layer.cornerRadius = 4.0;
        _authorBadgeLabel.layer.cornerCurve = kCACornerCurveContinuous;
        _authorBadgeLabel.layer.masksToBounds = YES;
        _authorBadgeLabel.userInteractionEnabled = NO;
        [_authorHitArea addSubview:_authorBadgeLabel];

        _followButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _followButton.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
        _followButton.layer.cornerRadius = 6.5;
        _followButton.layer.cornerCurve = kCACornerCurveContinuous;
        _followButton.layer.borderWidth = 0.8;
        [_followButton addTarget:self action:@selector(handleFollowTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_followButton];

        _captionLabel = [[UILabel alloc] init];
        _captionLabel.numberOfLines = 0;
        _captionLabel.lineBreakMode = NSLineBreakByWordWrapping;
        [self addSubview:_captionLabel];

        _metaFooterLabel = [[UILabel alloc] init];
        _metaFooterLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
        _metaFooterLabel.numberOfLines = 1;
        _metaFooterLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_metaFooterLabel];

        _bottomSeparator = [[UIView alloc] init];
        _bottomSeparator.userInteractionEnabled = NO;
        [self addSubview:_bottomSeparator];

        [self applyThemeColors];
    }
    return self;
}

- (NSString *)captionText { return _captionText; }
- (NSString *)publishDateText { return _publishDateText; }
- (NSInteger)followStatus { return _followStatus; }

- (void)invalidateMeasureCache {
    _cachedMeasureWidth = -1.0;
    _cachedPreferredHeight = 0.0;
    _cachedCaptionHeight = 0.0;
}

- (void)setLightAppearance:(BOOL)lightAppearance {
    if (_lightAppearance == lightAppearance) return;
    _lightAppearance = lightAppearance;
    _captionDirty = YES;
    [self applyThemeColors];
    [self setNeedsLayout];
}

- (void)setShowFollowButton:(BOOL)showFollowButton {
    if (_showFollowButton == showFollowButton) return;
    _showFollowButton = showFollowButton;
    [self refreshFollowPill];
    [self setNeedsLayout];
}

- (NSString *)normalizedSingleLinePublishMeta {
    NSMutableArray<NSString *> *tokens = [NSMutableArray arrayWithCapacity:3];
    NSString *rawInfo = _publishInfoText.string ?: @"";
    if (rawInfo.length > 0) {
        // 将换行与多余空白规整为单行「时间 · 属地」，并去掉冗余秒数 :SS，贴合原生评论底部元信息风貌
        NSString *trimmed = [[self.class secondsTrimRegex]
            stringByReplacingMatchesInString:rawInfo
                                     options:0
                                       range:NSMakeRange(0, rawInfo.length)
                                withTemplate:@"$1"];
        NSArray<NSString *> *lines = [trimmed componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
        for (NSString *line in lines) {
            NSString *clean = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (clean.length == 0) continue;
            // 压缩连续双空格为单空格
            while ([clean containsString:@"  "]) {
                clean = [clean stringByReplacingOccurrencesOfString:@"  " withString:@" "];
            }
            [tokens addObject:clean];
        }
    }

    NSString *joinedInfo = [tokens componentsJoinedByString:@" · "];
    BOOL infoAlreadyHasDate = NO;
    if (joinedInfo.length > 0) {
        infoAlreadyHasDate = ([[self.class datePresenceRegex]
            numberOfMatchesInString:joinedInfo
                            options:0
                              range:NSMakeRange(0, joinedInfo.length)] > 0);
    }

    NSString *fallbackDate = [_publishDateText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    if (joinedInfo.length > 0 && infoAlreadyHasDate) {
        // publishInfoText 已包含精确发布时间（如 2026-12-05 13:49 · 河南 郑州），不再重复拼接「12月5日」
        return joinedInfo;
    }
    if (fallbackDate.length > 0 && joinedInfo.length > 0) {
        if ([joinedInfo containsString:fallbackDate]) return joinedInfo;
        return [NSString stringWithFormat:@"%@ · %@", fallbackDate, joinedInfo];
    }
    if (joinedInfo.length > 0) return joinedInfo;
    return fallbackDate;
}

- (void)syncMetaFooterText {
    NSString *meta = [self normalizedSingleLinePublishMeta];
    NSString *prev = _metaFooterLabel.text ?: @"";
    if (![prev isEqualToString:meta]) {
        _metaFooterLabel.text = meta;
        _metaFooterLabel.hidden = (meta.length == 0);
        [self invalidateMeasureCache];
        [self setNeedsLayout];
    } else {
        _metaFooterLabel.hidden = (meta.length == 0);
    }
}

- (void)setPublishInfoText:(NSAttributedString *)publishInfoText {
    NSString *oldStr = _publishInfoText.string ?: @"";
    NSString *newStr = publishInfoText.string ?: @"";
    if ([oldStr isEqualToString:newStr] && (_publishInfoText != nil) == (publishInfoText != nil)) {
        return;
    }
    _publishInfoText = [publishInfoText copy];
    [self syncMetaFooterText];
}

- (void)rebuildCaptionAttributedTextIfNeeded {
    if (!_captionDirty) return;
    _captionDirty = NO;
    if (_captionText.length == 0) {
        _captionLabel.attributedText = nil;
        _captionLabel.hidden = YES;
        return;
    }
    _captionLabel.hidden = NO;
    BOOL light = _lightAppearance;
    UIColor *bodyColor = light ? [UIColor colorWithRed:0.09 green:0.10 blue:0.13 alpha:0.96]
                               : [UIColor colorWithWhite:1.0 alpha:0.94];
    UIColor *tagColor = light
        ? [UIColor colorWithRed:0.02 green:0.26 blue:0.52 alpha:0.96]
        : [UIColor colorWithRed:0.58 green:0.77 blue:0.99 alpha:0.96];

    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineSpacing = 3.5;
    ps.lineBreakMode = NSLineBreakByWordWrapping;

    static UIFont *bodyFont = nil;
    static UIFont *tagFont = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        bodyFont = [UIFont systemFontOfSize:14.0 weight:UIFontWeightRegular];
        tagFont = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
    });

    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:_captionText attributes:@{
        NSFontAttributeName: bodyFont,
        NSForegroundColorAttributeName: bodyColor,
        NSParagraphStyleAttributeName: ps,
    }];

    NSRegularExpression *regex = [self.class topicAndMentionRegex];
    if (regex) {
        NSArray<NSTextCheckingResult *> *matches = [regex matchesInString:_captionText options:0 range:NSMakeRange(0, _captionText.length)];
        for (NSTextCheckingResult *m in matches) {
            if (m.range.location != NSNotFound && m.range.length > 1) {
                [attr addAttributes:@{
                    NSForegroundColorAttributeName: tagColor,
                    NSFontAttributeName: tagFont,
                } range:m.range];
            }
        }
    }
    _captionLabel.attributedText = attr;
}

- (void)applyThemeColors {
    BOOL light = _lightAppearance;
    // 与抖音原生评论 Cell（昵称灰阶 + 正文主色 + 底部次级时间属地）风格完全浑然一体
    _nameLabel.textColor = light
        ? [UIColor colorWithRed:0.24 green:0.25 blue:0.30 alpha:0.92]
        : [UIColor colorWithWhite:1.0 alpha:0.74];
    _authorBadgeLabel.backgroundColor = light
        ? [UIColor colorWithRed:0.99 green:0.17 blue:0.33 alpha:0.11]
        : [UIColor colorWithRed:1.0 green:0.24 blue:0.38 alpha:0.22];
    _authorBadgeLabel.textColor = light
        ? [UIColor colorWithRed:0.93 green:0.15 blue:0.31 alpha:0.96]
        : [UIColor colorWithRed:1.0 green:0.42 blue:0.52 alpha:0.98];
    _metaFooterLabel.textColor = light
        ? [UIColor colorWithRed:0.38 green:0.40 blue:0.45 alpha:0.78]
        : [UIColor colorWithWhite:1.0 alpha:0.48];
    _bottomSeparator.backgroundColor = light
        ? [UIColor colorWithWhite:0.0 alpha:0.065]
        : [UIColor colorWithWhite:1.0 alpha:0.09];
    _avatarView.backgroundColor = light
        ? [UIColor colorWithWhite:0.0 alpha:0.05]
        : [UIColor colorWithWhite:1.0 alpha:0.12];
    _avatarView.layer.borderColor = light
        ? [UIColor colorWithWhite:0.0 alpha:0.08].CGColor
        : [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;

    [self rebuildCaptionAttributedTextIfNeeded];
    [self refreshFollowPill];
}

+ (UIImage *)defaultAvatarPlaceholder {
    static UIImage *img = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
        fmt.opaque = NO;
        img = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(32.0, 32.0) format:fmt]
            imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                CGContextRef c = ctx.CGContext;
                [[UIColor colorWithWhite:0.5 alpha:0.24] setFill];
                CGContextFillEllipseInRect(c, CGRectMake(0, 0, 32, 32));
                [[UIColor colorWithWhite:0.85 alpha:0.85] setFill];
                CGContextFillEllipseInRect(c, CGRectMake(11.0, 7.2, 10.0, 10.0));
                CGContextFillEllipseInRect(c, CGRectMake(6.2, 19.5, 19.6, 12.0));
            }];
    });
    return img;
}

- (BOOL)hasRealAvatar {
    return _hasRealAvatar;
}

- (void)updateAvatarImage:(UIImage *)avatarImage {
    if (!avatarImage || DKInsImageIsSolidOrBlankPlaceholder(avatarImage)) return;
    _avatarView.image = avatarImage;
    _hasRealAvatar = YES;
    DKInsStoreAvatarImageForCandidates(avatarImage, _avatarURLs, _authorUID);
    if (_loadedAvatarURL.length > 0) {
        [[self.class avatarCache] setObject:avatarImage forKey:_loadedAvatarURL];
    }
}

- (void)configureWithAuthorName:(NSString *)authorName
                    avatarImage:(UIImage *)avatarImage
                      avatarURL:(NSString *)avatarURL
                   followStatus:(NSInteger)followStatus
                   isSelfAuthor:(BOOL)isSelfAuthor
                    captionText:(NSString *)captionText
                publishDateText:(NSString *)publishDateText {
    [self configureWithAuthorName:authorName
                      avatarImage:avatarImage
                        avatarURL:avatarURL
                       avatarURLs:(avatarURL.length > 0 ? @[ avatarURL ] : nil)
                        authorUID:nil
                     followStatus:followStatus
                     isSelfAuthor:isSelfAuthor
                      captionText:captionText
                  publishDateText:publishDateText];
}

- (void)configureWithAuthorName:(NSString *)authorName
                    avatarImage:(UIImage *)avatarImage
                      avatarURL:(NSString *)avatarURL
                     avatarURLs:(NSArray<NSString *> *)avatarURLs
                      authorUID:(NSString *)authorUID
                   followStatus:(NSInteger)followStatus
                   isSelfAuthor:(BOOL)isSelfAuthor
                    captionText:(NSString *)captionText
                publishDateText:(NSString *)publishDateText {
    _authorName = [authorName copy] ?: @"";
    _authorUID = [authorUID copy];
    _followStatus = followStatus;
    _isSelfAuthor = isSelfAuthor;

    NSMutableArray<NSString *> *candidates = [NSMutableArray arrayWithCapacity:avatarURLs.count + 1];
    if (avatarURL.length > 0) [candidates addObject:avatarURL];
    for (NSString *u in avatarURLs) {
        if ([u isKindOfClass:NSString.class] && u.length > 0 && ![candidates containsObject:u]) {
            [candidates addObject:u];
        }
    }
    _avatarURLs = [candidates copy];
    NSString *primaryURL = candidates.firstObject ?: avatarURL;

    NSString *newCaption = [captionText copy] ?: @"";
    if (![_captionText isEqualToString:newCaption]) {
        _captionText = newCaption;
        _captionDirty = YES;
        [self invalidateMeasureCache];
    }
    NSString *newDate = [publishDateText copy] ?: @"";
    if (![_publishDateText isEqualToString:newDate]) {
        _publishDateText = newDate;
        [self invalidateMeasureCache];
    }

    _nameLabel.text = _authorName;

    UIImage *validAvatar = (avatarImage && !DKInsImageIsSolidOrBlankPlaceholder(avatarImage)) ? avatarImage : nil;
    if (!validAvatar) {
        validAvatar = DKInsCachedAvatarImageForCandidates(candidates, authorUID);
    }
    if (!validAvatar && primaryURL.length > 0) {
        UIImage *localHit = [[self.class avatarCache] objectForKey:primaryURL];
        if (localHit && !DKInsImageIsSolidOrBlankPlaceholder(localHit)) {
            validAvatar = localHit;
        }
    }

    _avatarLoadToken++;
    DKInsCancelHostImageRequestOnView(_avatarView);
    if (validAvatar) {
        _avatarView.image = validAvatar;
        _hasRealAvatar = YES;
        DKInsStoreAvatarImageForCandidates(validAvatar, candidates, authorUID);
        if (primaryURL.length > 0) {
            [[self.class avatarCache] setObject:validAvatar forKey:primaryURL];
            _loadedAvatarURL = [primaryURL copy];
        }
    } else if (candidates.count > 0) {
        _hasRealAvatar = NO;
        _avatarView.image = [self.class defaultAvatarPlaceholder];
        _loadedAvatarURL = [primaryURL copy];
        NSUInteger token = _avatarLoadToken;
        NSArray<NSString *> *urlsCopy = [candidates copy];
        NSString *uidCopy = [authorUID copy];
        __weak typeof(self) weakSelf = self;

        BOOL handledByHost = DKInsLoadAvatarViaHostWebImage(_avatarView, urlsCopy, ^(UIImage *img) {
            if (!img || DKInsImageIsSolidOrBlankPlaceholder(img)) return;
            DKInsStoreAvatarImageForCandidates(img, urlsCopy, uidCopy);
            if (primaryURL.length > 0) [[DKInstagramCommentCaptionHeaderView avatarCache] setObject:img forKey:primaryURL];
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf || strongSelf->_avatarLoadToken != token) return;
                strongSelf->_avatarView.image = img;
                strongSelf->_hasRealAvatar = YES;
            });
        });
        if (!handledByHost) {
            [self loadAvatarFallbackFromCandidates:urlsCopy index:0 token:token authorUID:uidCopy];
        } else {
            // 若 BDWebImage 异步失败未回填，在短延迟后走 NSURLSession 候选回退兜底。
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf || strongSelf->_avatarLoadToken != token || strongSelf->_hasRealAvatar) return;
                [strongSelf loadAvatarFallbackFromCandidates:urlsCopy index:0 token:token authorUID:uidCopy];
            });
        }
    } else {
        _hasRealAvatar = NO;
        _avatarView.image = [self.class defaultAvatarPlaceholder];
    }

    [self rebuildCaptionAttributedTextIfNeeded];
    [self syncMetaFooterText];
    [self refreshFollowPill];
    [self setNeedsLayout];
}

- (void)loadAvatarFallbackFromCandidates:(NSArray<NSString *> *)urls
                                   index:(NSUInteger)idx
                                   token:(NSUInteger)token
                               authorUID:(NSString *)authorUID {
    if (idx >= urls.count || _avatarLoadToken != token || _hasRealAvatar) return;
    NSString *urlString = urls[idx];
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        [self loadAvatarFallbackFromCandidates:urls index:(idx + 1) token:token authorUID:authorUID];
        return;
    }

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithURL:url
                                                           completionHandler:^(NSData *data, __unused NSURLResponse *resp, NSError *err) {
        UIImage *decoded = (!err && data.length > 0) ? [UIImage imageWithData:data] : nil;
        if (decoded && !DKInsImageIsSolidOrBlankPlaceholder(decoded)) {
            DKInsStoreAvatarImageForCandidates(decoded, urls, authorUID);
            [[DKInstagramCommentCaptionHeaderView avatarCache] setObject:decoded forKey:urlString];
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf || strongSelf->_avatarLoadToken != token) return;
                strongSelf->_avatarView.image = decoded;
                strongSelf->_hasRealAvatar = YES;
            });
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf || strongSelf->_avatarLoadToken != token || strongSelf->_hasRealAvatar) return;
                [strongSelf loadAvatarFallbackFromCandidates:urls index:(idx + 1) token:token authorUID:authorUID];
            });
        }
    }];
    [task resume];
}

- (void)updateFollowStatus:(NSInteger)followStatus isSelfAuthor:(BOOL)isSelfAuthor {
    _followStatus = followStatus;
    _isSelfAuthor = isSelfAuthor;
    [self refreshFollowPill];
    [self setNeedsLayout];
}

- (void)refreshFollowPill {
    if (!_showFollowButton || _isSelfAuthor) {
        _followButton.hidden = YES;
        return;
    }
    _followButton.hidden = NO;
    BOOL followed = (_followStatus >= 1);
    NSString *title = (_followStatus == 2) ? @"互相关注" : (followed ? @"已关注" : @"关注");
    [_followButton setTitle:title forState:UIControlStateNormal];

    BOOL light = _lightAppearance;
    if (followed) {
        _followButton.backgroundColor = light
            ? [UIColor colorWithWhite:0.0 alpha:0.05]
            : [UIColor colorWithWhite:1.0 alpha:0.10];
        _followButton.layer.borderColor = light
            ? [UIColor colorWithWhite:0.0 alpha:0.12].CGColor
            : [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
        [_followButton setTitleColor:(light ? [UIColor colorWithWhite:0.25 alpha:0.88]
                                            : [UIColor colorWithWhite:1.0 alpha:0.80])
                            forState:UIControlStateNormal];
    } else {
        _followButton.backgroundColor = light
            ? [UIColor colorWithRed:0.99 green:0.17 blue:0.33 alpha:0.92]
            : [UIColor colorWithWhite:1.0 alpha:0.16];
        _followButton.layer.borderColor = light
            ? UIColor.clearColor.CGColor
            : [UIColor colorWithWhite:1.0 alpha:0.34].CGColor;
        [_followButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    }
}

- (CGFloat)captionHeightForTextColumnWidth:(CGFloat)textW {
    [self rebuildCaptionAttributedTextIfNeeded];
    if (_captionText.length == 0 || !_captionLabel.attributedText || textW <= 40.0) return 0.0;
    CGRect rect = [_captionLabel.attributedText boundingRectWithSize:CGSizeMake(textW, 4000.0)
                                                             options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                                             context:nil];
    return ceil(CGRectGetHeight(rect)) + 2.0;
}

- (CGFloat)preferredHeightForWidth:(CGFloat)width {
    CGFloat w = MAX(120.0, width);
    [self rebuildCaptionAttributedTextIfNeeded];
    if (fabs(w - _cachedMeasureWidth) < 0.25 && _cachedPreferredHeight > 0.0) {
        return _cachedPreferredHeight;
    }

    CGFloat textW = w - kDKCapTextLeft - kDKCapPadRight;
    CGFloat capH = [self captionHeightForTextColumnWidth:textW];
    _cachedCaptionHeight = capH;

    // 右列高度：作者昵称行 (20pt) + 正文间距/正文 + 单行时间属地行 (16pt)
    CGFloat rightColY = kDKCapPadTop + 20.0;
    if (capH > 0.0) {
        rightColY += 5.0 + capH;
    }
    if (!_metaFooterLabel.hidden && _metaFooterLabel.text.length > 0) {
        rightColY += 7.0 + 16.0;
    }
    CGFloat minAvatarBottom = kDKCapPadTop + kDKCapAvatarSide;
    CGFloat totalH = ceil(MAX(minAvatarBottom, rightColY) + kDKCapPadBottom);

    _cachedMeasureWidth = w;
    _cachedPreferredHeight = totalH;
    return totalH;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w < 120.0 || h < 28.0) return;

    // 确保缓存与当前宽度一致，零重复 boundingRect 计算
    [self preferredHeightForWidth:w];

    CGFloat followW = 0.0;
    CGFloat followH = 24.0;
    if (!_followButton.isHidden) {
        NSString *t = [_followButton titleForState:UIControlStateNormal] ?: @"关注";
        CGSize tsz = [t sizeWithAttributes:@{ NSFontAttributeName: _followButton.titleLabel.font }];
        followW = ceil(tsz.width) + 20.0;
        _followButton.frame = CGRectMake(w - kDKCapPadRight - followW,
                                         kDKCapPadTop + 2.0,
                                         followW,
                                         followH);
    }

    CGFloat hitRightEdge = (followW > 0.0) ? (CGRectGetMinX(_followButton.frame) - 10.0) : (w - kDKCapPadRight);
    CGFloat hitW = MAX(88.0, hitRightEdge - kDKCapPadLeft);
    _authorHitArea.frame = CGRectMake(kDKCapPadLeft, kDKCapPadTop, hitW, kDKCapAvatarSide);
    _avatarView.frame = CGRectMake(0.0, 0.0, kDKCapAvatarSide, kDKCapAvatarSide);

    CGFloat nameStart = kDKCapAvatarSide + kDKCapAvatarGap;
    CGFloat badgeW = 28.0;
    CGFloat badgeH = 15.0;
    CGFloat badgeGap = 6.0;
    CGFloat maxNameW = MAX(40.0, hitW - nameStart - badgeW - badgeGap);
    CGSize idealName = [_nameLabel sizeThatFits:CGSizeMake(maxNameW, 20.0)];
    CGFloat nameW = MIN(maxNameW, ceil(idealName.width));
    _nameLabel.frame = CGRectMake(nameStart, 1.0, nameW, 19.0);
    _authorBadgeLabel.frame = CGRectMake(CGRectGetMaxX(_nameLabel.frame) + badgeGap,
                                         1.0 + round((19.0 - badgeH) * 0.5),
                                         badgeW,
                                         badgeH);

    CGFloat textW = w - kDKCapTextLeft - kDKCapPadRight;
    CGFloat y = kDKCapPadTop + 20.0;
    if (_cachedCaptionHeight > 0.0 && !_captionLabel.hidden) {
        y += 5.0;
        _captionLabel.frame = CGRectMake(kDKCapTextLeft, y, textW, _cachedCaptionHeight);
        y += _cachedCaptionHeight;
    } else {
        _captionLabel.frame = CGRectZero;
    }

    if (!_metaFooterLabel.hidden && _metaFooterLabel.text.length > 0) {
        y += 7.0;
        _metaFooterLabel.frame = CGRectMake(kDKCapTextLeft, y, textW, 16.0);
    } else {
        _metaFooterLabel.frame = CGRectZero;
    }

    CGFloat sepH = 1.0 / MAX(1.0, UIScreen.mainScreen.scale);
    // 底部分隔细线左对齐正文列（x = 58pt），与下方原生评论流融为一体，绝不突兀截断整屏
    _bottomSeparator.frame = CGRectMake(kDKCapTextLeft, h - sepH, MAX(0.0, w - kDKCapTextLeft - kDKCapPadRight), sepH);
}

- (void)handleAuthorTap {
    if (self.onTapAuthor) self.onTapAuthor();
}

- (void)handleFollowTap {
    if (self.onTapFollow) self.onTapFollow(_followStatus >= 1);
}

#pragma mark - 兜底暗色半屏展开弹窗（评论区关闭或无法唤起时使用）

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
    CGRect bounds = window.bounds;
    UIButton *backdrop = [UIButton buttonWithType:UIButtonTypeCustom];
    backdrop.frame = bounds;
    backdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.0];
    backdrop.accessibilityLabel = @"关闭展开文案";

    CGFloat maxSheetH = floor(CGRectGetHeight(bounds) * 0.68);
    UIView *sheet = [[UIView alloc] initWithFrame:CGRectMake(0, CGRectGetHeight(bounds), CGRectGetWidth(bounds), maxSheetH)];
    sheet.backgroundColor = [UIColor colorWithRed:0.11 green:0.11 blue:0.13 alpha:0.98];
    sheet.layer.cornerRadius = 30.0;
    sheet.layer.cornerCurve = kCACornerCurveContinuous;
    sheet.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    sheet.clipsToBounds = YES;

    UIView *grabber = [[UIView alloc] initWithFrame:CGRectMake((CGRectGetWidth(bounds) - 38.0) * 0.5, 9.0, 38.0, 4.5)];
    grabber.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.32];
    grabber.layer.cornerRadius = 2.25;
    [sheet addSubview:grabber];

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 22.0, CGRectGetWidth(bounds), maxSheetH - 22.0)];
    scroll.showsVerticalScrollIndicator = YES;
    scroll.alwaysBounceVertical = YES;
    [sheet addSubview:scroll];

    DKInstagramCommentCaptionHeaderView *header = [[DKInstagramCommentCaptionHeaderView alloc] initWithFrame:CGRectZero];
    header.lightAppearance = NO;
    header.showFollowButton = showFollowButton;
    [header configureWithAuthorName:authorName
                        avatarImage:avatarImage
                          avatarURL:avatarURL
                       followStatus:followStatus
                       isSelfAuthor:isSelfAuthor
                        captionText:captionText
                    publishDateText:publishDateText];
    CGFloat headerH = [header preferredHeightForWidth:CGRectGetWidth(bounds)];
    header.frame = CGRectMake(0, 0, CGRectGetWidth(bounds), headerH);
    scroll.contentSize = CGSizeMake(CGRectGetWidth(bounds), headerH + window.safeAreaInsets.bottom + 20.0);
    [scroll addSubview:header];

    CGFloat fittedSheetH = MIN(maxSheetH, MAX(220.0, 22.0 + headerH + window.safeAreaInsets.bottom + 24.0));
    sheet.frame = CGRectMake(0, CGRectGetHeight(bounds), CGRectGetWidth(bounds), fittedSheetH);
    scroll.frame = CGRectMake(0, 22.0, CGRectGetWidth(bounds), fittedSheetH - 22.0);

    __weak UIButton *weakBackdrop = backdrop;
    __weak UIView *weakSheet = sheet;
    void (^dismissBlock)(void) = ^{
        UIButton *b = weakBackdrop;
        UIView *s = weakSheet;
        if (!b) return;
        [UIView animateWithDuration:0.24 delay:0.0 options:UIViewAnimationOptionCurveEaseIn animations:^{
            b.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.0];
            if (s) {
                CGRect f = s.frame;
                f.origin.y = CGRectGetHeight(bounds);
                s.frame = f;
            }
        } completion:^(__unused BOOL finished) {
            [b removeFromSuperview];
        }];
    };

    header.onTapAuthor = ^{
        dismissBlock();
        if (onTapAuthor) onTapAuthor();
    };
    header.onTapFollow = ^(BOOL currentlyFollowed) {
        if (onTapFollow) onTapFollow(currentlyFollowed);
    };

    [backdrop addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
        dismissBlock();
    }] forControlEvents:UIControlEventTouchUpInside];

    [backdrop addSubview:sheet];
    [window addSubview:backdrop];

    [UIView animateWithDuration:0.32
                          delay:0.0
         usingSpringWithDamping:0.90
          initialSpringVelocity:0.4
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
        backdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.48];
        CGRect f = sheet.frame;
        f.origin.y = CGRectGetHeight(bounds) - fittedSheetH;
        sheet.frame = f;
    } completion:nil];
    return backdrop;
}

@end
