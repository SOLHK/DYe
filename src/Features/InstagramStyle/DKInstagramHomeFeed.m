//
//  DKInstagramHomeFeed.m
//  DYKiller / Dye
//
//  Instagram 风格首页信息流完整原创 UI 与真实抖音数据源接入实现。
//

#import "DKInstagramHomeFeed.h"
#import "DKInstagramIconView.h"
#import "DKInstagramLikeAnimation.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKInstagramStyle.h"
#import "DKInstagramVariableBlurView.h"
#import "DouyinHeaders.h"

#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

#pragma mark - 轻量数据模型与图片缓存

static NSCache<NSString *, UIImage *> *DKInsHomeImageCache(void) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 140;
    });
    return cache;
}

static void DKInsHomeLoadImage(NSString *urlString, UIImageView *imageView, NSString *token) {
    if (!imageView) return;
    objc_setAssociatedObject(imageView, @selector(accessibilityIdentifier), token, OBJC_ASSOCIATION_COPY_NONATOMIC);
    if (!urlString.length) {
        imageView.image = nil;
        return;
    }
    UIImage *cached = [DKInsHomeImageCache() objectForKey:urlString];
    if (cached) {
        imageView.image = cached;
        return;
    }
    imageView.image = nil;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) return;
    __weak UIImageView *weakIV = imageView;
    NSString *key = [urlString copy];
    NSString *expectedToken = [token copy];
    [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, __unused NSURLResponse *r, NSError *e) {
        if (e || data.length == 0) return;
        UIImage *img = [UIImage imageWithData:data];
        if (!img) return;
        [DKInsHomeImageCache() setObject:img forKey:key];
        dispatch_async(dispatch_get_main_queue(), ^{
            UIImageView *iv = weakIV;
            if (!iv) return;
            NSString *curToken = objc_getAssociatedObject(iv, @selector(accessibilityIdentifier));
            if (expectedToken.length && ![expectedToken isEqualToString:curToken]) return;
            iv.image = img;
        });
    }] resume];
}

static id DKInsHomeSafeVal(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

static NSString *DKInsHomeFirstURLFromModel(id urlModel) {
    if (!urlModel) return nil;
    for (NSString *k in @[ @"originURLList", @"URLList", @"urlList" ]) {
        id list = DKInsHomeSafeVal(urlModel, k);
        if ([list isKindOfClass:NSArray.class]) {
            for (id item in (NSArray *)list) {
                if ([item isKindOfClass:NSString.class] && [(NSString *)item hasPrefix:@"http"]) {
                    return (NSString *)item;
                }
            }
        }
    }
    return nil;
}

static NSString *DKInsHomeRelativeTime(NSTimeInterval createTime) {
    if (createTime <= 0) return @"刚刚";
    NSTimeInterval diff = MAX(0.0, [NSDate date].timeIntervalSince1970 - createTime);
    if (diff < 60.0) return @"刚刚";
    if (diff < 3600.0) return [NSString stringWithFormat:@"%ld 分钟前", (long)(diff / 60.0)];
    if (diff < 86400.0) return [NSString stringWithFormat:@"%ld 小时前", (long)(diff / 3600.0)];
    if (diff < 86400.0 * 30.0) return [NSString stringWithFormat:@"%ld 天前", (long)(diff / 86400.0)];
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"M 月 d 日";
    return [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:createTime]];
}

@interface DKInsHomeStoryItem : NSObject
@property (nonatomic, copy) NSString *uid;
@property (nonatomic, copy) NSString *secUid;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy, nullable) NSString *avatarURL;
@property (nonatomic, assign) BOOL isSelf;
@property (nonatomic, assign) BOOL hasRing;
@end

@implementation DKInsHomeStoryItem
@end

@interface DKInsHomePostItem : NSObject
@property (nonatomic, strong) id rawModel; // AWEAwemeModel
@property (nonatomic, copy) NSString *itemID;
@property (nonatomic, copy) NSString *authorUID;
@property (nonatomic, copy) NSString *authorSecUID;
@property (nonatomic, copy) NSString *authorName;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, copy, nullable) NSString *avatarURL;
@property (nonatomic, copy, nullable) NSString *coverURL;
@property (nonatomic, copy, nullable) NSString *videoURL;
@property (nonatomic, copy) NSArray<NSString *> *imageURLs;
@property (nonatomic, copy) NSString *caption;
@property (nonatomic, copy) NSString *timeText;
@property (nonatomic, assign) CGFloat aspectRatio; // width / height
@property (nonatomic, assign) BOOL liked;
@property (nonatomic, assign) BOOL favorited;
@property (nonatomic, assign) BOOL reposted;
@property (nonatomic, assign) BOOL followed;
@property (nonatomic, assign) BOOL expandedCaption;
@property (nonatomic, assign) long long likeCount;
@property (nonatomic, assign) long long commentCount;
@property (nonatomic, assign) long long shareCount;
@end

@implementation DKInsHomePostItem
@end

static DKInsHomePostItem *DKInsHomeParseAweme(id aweme) {
    if (!aweme) return nil;
    NSString *itemID = DKInsHomeSafeVal(aweme, @"itemID");
    if (![itemID isKindOfClass:NSString.class] || itemID.length == 0) return nil;

    DKInsHomePostItem *p = [DKInsHomePostItem new];
    p.rawModel = aweme;
    p.itemID = itemID;

    id author = DKInsHomeSafeVal(aweme, @"author");
    p.authorUID = [DKInsHomeSafeVal(author, @"userID") isKindOfClass:NSString.class] ? DKInsHomeSafeVal(author, @"userID") : @"";
    p.authorSecUID = [DKInsHomeSafeVal(author, @"secUserID") isKindOfClass:NSString.class] ? DKInsHomeSafeVal(author, @"secUserID") : @"";
    NSString *nick = DKInsHomeSafeVal(author, @"nickname");
    p.authorName = ([nick isKindOfClass:NSString.class] && nick.length) ? nick : @"抖音用户";
    id avModel = DKInsHomeSafeVal(author, @"avatarThumb") ?: DKInsHomeSafeVal(author, @"avatarMedium") ?: DKInsHomeSafeVal(author, @"avatarLarger");
    p.avatarURL = DKInsHomeFirstURLFromModel(avModel);

    id followVal = DKInsHomeSafeVal(author, @"followStatus");
    p.followed = ([followVal respondsToSelector:@selector(integerValue)] && [followVal integerValue] > 0);

    id music = DKInsHomeSafeVal(aweme, @"music");
    NSString *musicTitle = DKInsHomeSafeVal(music, @"musicName") ?: DKInsHomeSafeVal(music, @"title");
    if ([musicTitle isKindOfClass:NSString.class] && musicTitle.length) {
        p.subtitle = musicTitle;
    } else {
        p.subtitle = @"原创内容";
    }

    NSString *desc = DKInsHomeSafeVal(aweme, @"descriptionString") ?: DKInsHomeSafeVal(aweme, @"desc");
    p.caption = ([desc isKindOfClass:NSString.class]) ? desc : @"";

    id ct = DKInsHomeSafeVal(aweme, @"createTime");
    NSTimeInterval ts = [ct respondsToSelector:@selector(doubleValue)] ? [ct doubleValue] : 0.0;
    p.timeText = DKInsHomeRelativeTime(ts);

    id digged = DKInsHomeSafeVal(aweme, @"userDigged");
    p.liked = ([digged respondsToSelector:@selector(boolValue)] && [digged boolValue]);
    id fav = DKInsHomeSafeVal(aweme, @"userFavorited") ?: DKInsHomeSafeVal(aweme, @"isCollected");
    p.favorited = ([fav respondsToSelector:@selector(boolValue)] && [fav boolValue]);
    p.reposted = DKInstagramIsLocallyReposted(itemID);

    id stats = DKInsHomeSafeVal(aweme, @"statistics");
    p.likeCount = [DKInsHomeSafeVal(stats, @"diggCount") longLongValue];
    p.commentCount = [DKInsHomeSafeVal(stats, @"commentCount") longLongValue];
    p.shareCount = [DKInsHomeSafeVal(stats, @"shareCount") longLongValue];

    // 媒体提取：视频或图文轮播
    NSMutableArray<NSString *> *imgs = [NSMutableArray array];
    id awemeImages = DKInsHomeSafeVal(aweme, @"images");
    if ([awemeImages isKindOfClass:NSArray.class]) {
        for (id imgModel in (NSArray *)awemeImages) {
            NSString *u = DKInsHomeFirstURLFromModel(imgModel);
            if (u.length) [imgs addObject:u];
        }
    }
    p.imageURLs = imgs;

    id video = DKInsHomeSafeVal(aweme, @"video");
    CGFloat w = 0.0, h = 0.0;
    if (video) {
        w = [DKInsHomeSafeVal(video, @"width") doubleValue];
        h = [DKInsHomeSafeVal(video, @"height") doubleValue];
        id cover = DKInsHomeSafeVal(video, @"originCover") ?: DKInsHomeSafeVal(video, @"coverURL") ?: DKInsHomeSafeVal(video, @"cover");
        p.coverURL = DKInsHomeFirstURLFromModel(cover);
        id playAddr = DKInsHomeSafeVal(video, @"playURL") ?: DKInsHomeSafeVal(video, @"h264URL") ?: DKInsHomeSafeVal(video, @"downloadURL");
        p.videoURL = DKInsHomeFirstURLFromModel(playAddr);
    }
    if (!p.coverURL.length && imgs.count > 0) {
        p.coverURL = imgs.firstObject;
    }
    CGFloat ratio = (w > 1.0 && h > 1.0) ? (w / h) : 0.80;
    // Instagram 信息流比例钳制在 [4:5 .. 1.45:1]（避免超长竖屏霸占整屏）
    p.aspectRatio = fmax(0.80, fmin(1.45, ratio));
    return p;
}

static void DKInsHomeOpenRouterURL(NSString *urlStr) {
    if (!urlStr.length) return;
    Class routerCls = NSClassFromString(@"AWERouter");
    SEL transferSel = NSSelectorFromString(@"transferToURLString:");
    if (routerCls && [routerCls respondsToSelector:transferSel]) {
        @try {
            ((void (*)(id, SEL, NSString *))objc_msgSend)(routerCls, transferSel, urlStr);
            return;
        } @catch (__unused NSException *e) {}
    }
    SEL openSel = NSSelectorFromString(@"openURL:");
    NSURL *u = [NSURL URLWithString:urlStr];
    if (routerCls && u && [routerCls respondsToSelector:openSel]) {
        @try {
            ((void (*)(id, SEL, NSURL *))objc_msgSend)(routerCls, openSel, u);
        } @catch (__unused NSException *e) {}
    }
}

static void DKInsHomeToggleFollowForPost(DKInsHomePostItem *post) {
    if (!post || !post.authorUID.length) return;
    Class relCls = NSClassFromString(@"AWEConcernRelation");
    Class ctxCls = NSClassFromString(@"AWEUserRelationContext");
    if (!relCls || !ctxCls) return;
    @try {
        id ctx = [[ctxCls alloc] init];
        if ([ctx respondsToSelector:NSSelectorFromString(@"setUserID:")]) {
            [ctx setValue:post.authorUID forKey:@"userID"];
        }
        if (post.authorSecUID.length && [ctx respondsToSelector:NSSelectorFromString(@"setSecUserID:")]) {
            [ctx setValue:post.authorSecUID forKey:@"secUserID"];
        }
        SEL sel = post.followed
            ? NSSelectorFromString(@"unfollowWithContext:completion:")
            : NSSelectorFromString(@"followWithContext:completion:");
        if ([relCls respondsToSelector:sel]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(relCls, sel, ctx, ^(NSInteger status, NSError *err) {
                (void)status; (void)err;
            });
        }
    } @catch (__unused NSException *e) {}
}

#pragma mark - 共享 Story 头像单元格（Instagram 渐变环）

@interface DKInsHomeStoryCell : UICollectionViewCell
- (void)configureWithItem:(DKInsHomeStoryItem *)item dark:(BOOL)dark;
@end

@implementation DKInsHomeStoryCell {
    CAGradientLayer *_ringGrad;
    CAShapeLayer *_ringMask;
    UIView *_innerBorder;
    UIImageView *_avatarIV;
    UIView *_plusBadge;
    UILabel *_nameLabel;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.contentView.backgroundColor = UIColor.clearColor;

        _ringGrad = [CAGradientLayer layer];
        _ringGrad.colors = @[
            (id)[UIColor colorWithRed:0.99 green:0.85 blue:0.46 alpha:1.0].CGColor,
            (id)[UIColor colorWithRed:0.98 green:0.49 blue:0.12 alpha:1.0].CGColor,
            (id)[UIColor colorWithRed:0.84 green:0.16 blue:0.46 alpha:1.0].CGColor,
            (id)[UIColor colorWithRed:0.59 green:0.18 blue:0.75 alpha:1.0].CGColor,
        ];
        _ringGrad.startPoint = CGPointMake(0.0, 1.0);
        _ringGrad.endPoint = CGPointMake(1.0, 0.0);
        [self.contentView.layer addSublayer:_ringGrad];

        _ringMask = [CAShapeLayer layer];
        _ringMask.fillColor = UIColor.clearColor.CGColor;
        _ringMask.strokeColor = UIColor.whiteColor.CGColor;
        _ringMask.lineWidth = 2.6;
        _ringGrad.mask = _ringMask;

        _innerBorder = [[UIView alloc] init];
        _innerBorder.layer.cornerRadius = 31.0;
        [self.contentView addSubview:_innerBorder];

        _avatarIV = [[UIImageView alloc] init];
        _avatarIV.contentMode = UIViewContentModeScaleAspectFill;
        _avatarIV.clipsToBounds = YES;
        _avatarIV.layer.cornerRadius = 29.0;
        [self.contentView addSubview:_avatarIV];

        _plusBadge = [[UIView alloc] init];
        _plusBadge.backgroundColor = [UIColor colorWithRed:0.0 green:149.0 / 255.0 blue:246.0 / 255.0 alpha:1.0];
        _plusBadge.layer.cornerRadius = 11.0;
        _plusBadge.layer.borderWidth = 2.0;
        _plusBadge.hidden = YES;
        UILabel *plusLbl = [[UILabel alloc] initWithFrame:CGRectMake(0.0, -0.5, 22.0, 22.0)];
        plusLbl.text = @"+";
        plusLbl.textAlignment = NSTextAlignmentCenter;
        plusLbl.textColor = UIColor.whiteColor;
        plusLbl.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightBold];
        [_plusBadge addSubview:plusLbl];
        [self.contentView addSubview:_plusBadge];

        _nameLabel = [[UILabel alloc] init];
        _nameLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
        _nameLabel.textAlignment = NSTextAlignmentCenter;
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_nameLabel];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    CGFloat ringSide = 68.0;
    CGRect ringRect = CGRectMake((w - ringSide) * 0.5, 4.0, ringSide, ringSide);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _ringGrad.frame = ringRect;
    _ringMask.frame = _ringGrad.bounds;
    _ringMask.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(_ringGrad.bounds, 1.5, 1.5)].CGPath;
    [CATransaction commit];

    _innerBorder.frame = CGRectInset(ringRect, 3.0, 3.0);
    _innerBorder.layer.cornerRadius = CGRectGetWidth(_innerBorder.frame) * 0.5;
    _avatarIV.frame = CGRectInset(ringRect, 5.0, 5.0);
    _avatarIV.layer.cornerRadius = CGRectGetWidth(_avatarIV.frame) * 0.5;
    _plusBadge.frame = CGRectMake(CGRectGetMaxX(_avatarIV.frame) - 18.0, CGRectGetMaxY(_avatarIV.frame) - 18.0, 22.0, 22.0);
    _nameLabel.frame = CGRectMake(2.0, CGRectGetMaxY(ringRect) + 5.0, w - 4.0, 16.0);
}

- (void)configureWithItem:(DKInsHomeStoryItem *)item dark:(BOOL)dark {
    _nameLabel.text = item.isSelf ? @"你的快拍" : item.name;
    _nameLabel.textColor = dark ? [UIColor colorWithWhite:0.94 alpha:1.0] : [UIColor colorWithWhite:0.10 alpha:1.0];
    UIColor *bg = dark ? UIColor.blackColor : UIColor.whiteColor;
    _innerBorder.backgroundColor = bg;
    _avatarIV.backgroundColor = dark ? [UIColor colorWithWhite:0.16 alpha:1.0] : [UIColor colorWithWhite:0.93 alpha:1.0];
    _plusBadge.layer.borderColor = bg.CGColor;
    _plusBadge.hidden = !item.isSelf;
    _ringGrad.hidden = !item.hasRing;
    DKInsHomeLoadImage(item.avatarURL, _avatarIV, item.uid ?: @"story");
}

@end

#pragma mark - 信息流帖子卡片 Cell

@interface DKInsHomePostCell : UITableViewCell
@property (nonatomic, strong, readonly) UIView *mediaHostView;
@property (nonatomic, strong, readonly) UIButton *mutePillButton;
@property (nonatomic, copy) void (^onTapAuthor)(DKInsHomePostItem *item);
@property (nonatomic, copy) void (^onTapFollow)(DKInsHomePostItem *item, UIButton *btn);
@property (nonatomic, copy) void (^onTapMore)(DKInsHomePostItem *item);
@property (nonatomic, copy) void (^onTapMedia)(DKInsHomePostItem *item);
@property (nonatomic, copy) void (^onDoubleTapMedia)(DKInsHomePostItem *item, CGPoint ptInCell);
@property (nonatomic, copy) void (^onTapLike)(DKInsHomePostItem *item);
@property (nonatomic, copy) void (^onTapComment)(DKInsHomePostItem *item);
@property (nonatomic, copy) void (^onTapRepost)(DKInsHomePostItem *item);
@property (nonatomic, copy) void (^onTapShare)(DKInsHomePostItem *item);
@property (nonatomic, copy) void (^onTapBookmark)(DKInsHomePostItem *item);
@property (nonatomic, copy) void (^onTapMute)(void);
@property (nonatomic, copy) void (^onToggleCaption)(DKInsHomePostItem *item);
- (void)configureWithPost:(DKInsHomePostItem *)post dark:(BOOL)dark muted:(BOOL)muted;
+ (CGFloat)estimatedHeightForPost:(DKInsHomePostItem *)post width:(CGFloat)width;
@end

@implementation DKInsHomePostCell {
    DKInsHomePostItem *_post;
    BOOL _dark;
    UIImageView *_avatarIV;
    UILabel *_authorLabel;
    UILabel *_subtitleLabel;
    UIButton *_authorTapBtn;
    UIButton *_followBtn;
    UIButton *_moreBtn;
    UIImageView *_coverIV;
    UIButton *_muteBtn;
    UILabel *_carouselBadge;
    UIButton *_likeBtn;
    DKInstagramIconView *_likeIcon;
    UILabel *_likeCountLbl;
    UIButton *_commentBtn;
    DKInstagramIconView *_commentIcon;
    UILabel *_commentCountLbl;
    UIButton *_repostBtn;
    DKInstagramIconView *_repostIcon;
    UIButton *_shareBtn;
    DKInstagramIconView *_shareIcon;
    UIButton *_saveBtn;
    DKInstagramIconView *_saveIcon;
    UILabel *_captionLabel;
    UILabel *_timeLabel;
    UIView *_bottomDivider;
}

+ (CGFloat)mediaHeightForPost:(DKInsHomePostItem *)post width:(CGFloat)width {
    CGFloat ratio = post ? fmax(0.80, fmin(1.45, post.aspectRatio)) : 0.80;
    return floor(width / ratio);
}

+ (CGFloat)estimatedHeightForPost:(DKInsHomePostItem *)post width:(CGFloat)width {
    CGFloat mediaH = [self mediaHeightForPost:post width:width];
    CGFloat headerH = 54.0;
    CGFloat actionsH = 44.0;
    CGFloat capH = 0.0;
    if (post.caption.length > 0) {
        capH = post.expandedCaption ? 74.0 : 38.0;
    }
    CGFloat timeH = 22.0;
    return headerH + mediaH + actionsH + capH + timeH + 14.0;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = UIColor.clearColor;
        self.contentView.backgroundColor = UIColor.clearColor;

        _avatarIV = [[UIImageView alloc] init];
        _avatarIV.contentMode = UIViewContentModeScaleAspectFill;
        _avatarIV.clipsToBounds = YES;
        _avatarIV.layer.cornerRadius = 17.0;
        [self.contentView addSubview:_avatarIV];

        _authorLabel = [[UILabel alloc] init];
        _authorLabel.font = [UIFont systemFontOfSize:13.8 weight:UIFontWeightSemibold];
        [self.contentView addSubview:_authorLabel];

        _subtitleLabel = [[UILabel alloc] init];
        _subtitleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
        [self.contentView addSubview:_subtitleLabel];

        _authorTapBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        [_authorTapBtn addTarget:self action:@selector(handleAuthorTap) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_authorTapBtn];

        _followBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        _followBtn.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
        _followBtn.layer.cornerRadius = 8.0;
        if (@available(iOS 13.0, *)) {
            _followBtn.layer.cornerCurve = kCACornerCurveContinuous;
        }
        [_followBtn addTarget:self action:@selector(handleFollowTap) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_followBtn];

        _moreBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        [_moreBtn setTitle:@"•••" forState:UIControlStateNormal];
        _moreBtn.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold];
        [_moreBtn addTarget:self action:@selector(handleMoreTap) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_moreBtn];

        _mediaHostView = [[UIView alloc] init];
        _mediaHostView.clipsToBounds = YES;
        _mediaHostView.backgroundColor = [UIColor colorWithWhite:0.08 alpha:1.0];
        [self.contentView addSubview:_mediaHostView];

        _coverIV = [[UIImageView alloc] init];
        _coverIV.contentMode = UIViewContentModeScaleAspectFill;
        _coverIV.clipsToBounds = YES;
        [_mediaHostView addSubview:_coverIV];

        UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleMediaDoubleTap:)];
        doubleTap.numberOfTapsRequired = 2;
        [_mediaHostView addGestureRecognizer:doubleTap];

        UITapGestureRecognizer *singleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleMediaSingleTap)];
        singleTap.numberOfTapsRequired = 1;
        [singleTap requireGestureRecognizerToFail:doubleTap];
        [_mediaHostView addGestureRecognizer:singleTap];

        _carouselBadge = [[UILabel alloc] init];
        _carouselBadge.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightSemibold];
        _carouselBadge.textColor = UIColor.whiteColor;
        _carouselBadge.textAlignment = NSTextAlignmentCenter;
        _carouselBadge.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.62];
        _carouselBadge.layer.cornerRadius = 11.0;
        _carouselBadge.clipsToBounds = YES;
        _carouselBadge.hidden = YES;
        [_mediaHostView addSubview:_carouselBadge];

        _muteBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        _muteBtn.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.56];
        _muteBtn.layer.cornerRadius = 14.0;
        _muteBtn.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
        [_muteBtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        [_muteBtn addTarget:self action:@selector(handleMuteTap) forControlEvents:UIControlEventTouchUpInside];
        [_mediaHostView addSubview:_muteBtn];

        // 互动行按钮
        _likeBtn = [self makeIconActionButtonWithKind:DKInstagramIconKindLike iconOut:&_likeIcon action:@selector(handleLikeTap)];
        _likeCountLbl = [self makeCountLabel];
        _commentBtn = [self makeIconActionButtonWithKind:DKInstagramIconKindComment iconOut:&_commentIcon action:@selector(handleCommentTap)];
        _commentCountLbl = [self makeCountLabel];
        _repostBtn = [self makeIconActionButtonWithKind:DKInstagramIconKindRepost iconOut:&_repostIcon action:@selector(handleRepostTap)];
        _shareBtn = [self makeIconActionButtonWithKind:DKInstagramIconKindShare iconOut:&_shareIcon action:@selector(handleShareTap)];
        _saveBtn = [self makeIconActionButtonWithKind:DKInstagramIconKindFavorite iconOut:&_saveIcon action:@selector(handleSaveTap)];

        _captionLabel = [[UILabel alloc] init];
        _captionLabel.numberOfLines = 2;
        _captionLabel.userInteractionEnabled = YES;
        [_captionLabel addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleCaptionTap)]];
        [self.contentView addSubview:_captionLabel];

        _timeLabel = [[UILabel alloc] init];
        _timeLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
        [self.contentView addSubview:_timeLabel];

        _bottomDivider = [[UIView alloc] init];
        [self.contentView addSubview:_bottomDivider];
    }
    return self;
}

- (UIButton *)mutePillButton {
    return _muteBtn;
}

- (UIButton *)makeIconActionButtonWithKind:(DKInstagramIconKind)kind
                                   iconOut:(DKInstagramIconView * __strong *)iconOut
                                    action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    DKInstagramIconView *iv = [[DKInstagramIconView alloc] initWithKind:kind];
    iv.frame = CGRectMake(2.0, 2.0, 28.0, 28.0);
    iv.userInteractionEnabled = NO;
    [btn addSubview:iv];
    [self.contentView addSubview:btn];
    if (iconOut) *iconOut = iv;
    return btn;
}

- (UILabel *)makeCountLabel {
    UILabel *lbl = [[UILabel alloc] init];
    lbl.font = [UIFont monospacedDigitSystemFontOfSize:13.0 weight:UIFontWeightSemibold];
    [self.contentView addSubview:lbl];
    return lbl;
}

- (void)applyIconTintForTheme {
    // 浅色主题下对未激活图标采用深墨色滤镜/反转适配：使用系统模板图像保证清晰可读
    CGFloat alpha = _dark ? 1.0 : 0.92;
    _likeIcon.alpha = alpha;
    _commentIcon.alpha = alpha;
    _repostIcon.alpha = alpha;
    _shareIcon.alpha = alpha;
    _saveIcon.alpha = alpha;
    // DKInstagramIconView 绘制白色线框，浅色模式下用 UIButton 的 tint/color 或微暗背板？
    // 用 UIImageRenderingModeAlwaysTemplate 为浅色卡片提供深色矢量图标，暗色卡片用纯白矢量图标！
    UIImage *(^imgFor)(DKInstagramIconKind, BOOL) = ^UIImage *(DKInstagramIconKind k, BOOL active) {
        UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
        fmt.opaque = NO;
        UIImage *im = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(24.0, 24.0) format:fmt]
            imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                [DKInstagramIconView drawStaticKind:k active:active inContext:ctx.CGContext rect:CGRectMake(0.0, 0.0, 24.0, 24.0)];
            }];
        if (active && (k == DKInstagramIconKindLike || k == DKInstagramIconKindRepost)) {
            return [im imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
        }
        return [im imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    };

    UIColor *ink = _dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.08 alpha:1.0];
    _likeIcon.hidden = YES;
    _commentIcon.hidden = YES;
    _repostIcon.hidden = YES;
    _shareIcon.hidden = YES;
    _saveIcon.hidden = YES;

    _likeBtn.tintColor = ink;
    _commentBtn.tintColor = ink;
    _repostBtn.tintColor = ink;
    _shareBtn.tintColor = ink;
    _saveBtn.tintColor = ink;

    [_likeBtn setImage:imgFor(DKInstagramIconKindLike, _post.liked) forState:UIControlStateNormal];
    [_commentBtn setImage:imgFor(DKInstagramIconKindComment, NO) forState:UIControlStateNormal];
    [_repostBtn setImage:imgFor(DKInstagramIconKindRepost, _post.reposted) forState:UIControlStateNormal];
    [_shareBtn setImage:imgFor(DKInstagramIconKindShare, NO) forState:UIControlStateNormal];
    [_saveBtn setImage:imgFor(DKInstagramIconKindFavorite, _post.favorited) forState:UIControlStateNormal];
}

- (void)configureWithPost:(DKInsHomePostItem *)post dark:(BOOL)dark muted:(BOOL)muted {
    _post = post;
    _dark = dark;

    UIColor *ink = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.08 alpha:1.0];
    UIColor *subInk = dark ? [UIColor colorWithWhite:0.65 alpha:1.0] : [UIColor colorWithWhite:0.44 alpha:1.0];

    _authorLabel.text = post.authorName;
    _authorLabel.textColor = ink;
    _subtitleLabel.text = post.subtitle;
    _subtitleLabel.textColor = subInk;
    [_moreBtn setTitleColor:ink forState:UIControlStateNormal];

    [_followBtn setTitle:(post.followed ? @"已关注" : @"关注") forState:UIControlStateNormal];
    if (post.followed) {
        _followBtn.backgroundColor = dark ? [UIColor colorWithWhite:1.0 alpha:0.12] : [UIColor colorWithWhite:0.0 alpha:0.06];
        [_followBtn setTitleColor:ink forState:UIControlStateNormal];
    } else {
        _followBtn.backgroundColor = dark ? [UIColor colorWithWhite:1.0 alpha:0.16] : [UIColor colorWithWhite:0.0 alpha:0.07];
        [_followBtn setTitleColor:ink forState:UIControlStateNormal];
    }

    _avatarIV.backgroundColor = dark ? [UIColor colorWithWhite:0.16 alpha:1.0] : [UIColor colorWithWhite:0.92 alpha:1.0];
    DKInsHomeLoadImage(post.avatarURL, _avatarIV, [NSString stringWithFormat:@"av_%@", post.itemID]);
    DKInsHomeLoadImage(post.coverURL, _coverIV, [NSString stringWithFormat:@"cv_%@", post.itemID]);

    BOOL hasMultiImages = (post.imageURLs.count > 1);
    _carouselBadge.hidden = !hasMultiImages;
    if (hasMultiImages) {
        _carouselBadge.text = [NSString stringWithFormat:@"1/%lu", (unsigned long)post.imageURLs.count];
    }

    BOOL hasVideo = (post.videoURL.length > 0);
    _muteBtn.hidden = !hasVideo;
    [_muteBtn setTitle:(muted ? @"🔇" : @"🔊") forState:UIControlStateNormal];

    [self applyIconTintForTheme];
    _likeCountLbl.text = DKInsFormatCountString(post.likeCount);
    _likeCountLbl.textColor = ink;
    _commentCountLbl.text = DKInsFormatCountString(post.commentCount);
    _commentCountLbl.textColor = ink;

    if (post.caption.length > 0) {
        NSMutableAttributedString *att = [[NSMutableAttributedString alloc] init];
        [att appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@ ", post.authorName]
                                                                    attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold],
            NSForegroundColorAttributeName: ink,
        }]];
        [att appendAttributedString:[[NSAttributedString alloc] initWithString:post.caption
                                                                    attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:13.5 weight:UIFontWeightRegular],
            NSForegroundColorAttributeName: ink,
        }]];
        _captionLabel.attributedText = att;
        _captionLabel.numberOfLines = post.expandedCaption ? 0 : 2;
        _captionLabel.hidden = NO;
    } else {
        _captionLabel.attributedText = nil;
        _captionLabel.hidden = YES;
    }

    _timeLabel.text = post.timeText;
    _timeLabel.textColor = subInk;
    _bottomDivider.backgroundColor = dark ? [UIColor colorWithWhite:1.0 alpha:0.08] : [UIColor colorWithWhite:0.0 alpha:0.06];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    if (w <= 20.0) return;

    // 1. Header (54pt)
    _avatarIV.frame = CGRectMake(14.0, 10.0, 34.0, 34.0);
    _moreBtn.frame = CGRectMake(w - 42.0, 9.0, 34.0, 36.0);
    CGFloat followW = _post.followed ? 60.0 : 54.0;
    _followBtn.frame = CGRectMake(CGRectGetMinX(_moreBtn.frame) - followW - 6.0, 13.0, followW, 28.0);

    CGFloat textX = CGRectGetMaxX(_avatarIV.frame) + 10.0;
    CGFloat textW = MAX(60.0, CGRectGetMinX(_followBtn.frame) - textX - 8.0);
    _authorLabel.frame = CGRectMake(textX, 10.0, textW, 18.0);
    _subtitleLabel.frame = CGRectMake(textX, 29.0, textW, 15.0);
    _authorTapBtn.frame = CGRectMake(10.0, 4.0, CGRectGetMinX(_followBtn.frame) - 16.0, 46.0);

    // 2. Media Stage
    CGFloat mediaH = [DKInsHomePostCell mediaHeightForPost:_post width:w];
    _mediaHostView.frame = CGRectMake(0.0, 54.0, w, mediaH);
    _coverIV.frame = _mediaHostView.bounds;
    _carouselBadge.frame = CGRectMake(w - 50.0, 12.0, 38.0, 22.0);
    _muteBtn.frame = CGRectMake(w - 40.0, mediaH - 40.0, 28.0, 28.0);

    // 3. Action Bar (44pt)
    CGFloat ay = CGRectGetMaxY(_mediaHostView.frame) + 6.0;
    CGFloat x = 12.0;
    _likeBtn.frame = CGRectMake(x, ay, 34.0, 34.0);
    x += 34.0;
    if (_likeCountLbl.text.length > 0) {
        CGFloat lw = ceil([_likeCountLbl sizeThatFits:CGSizeMake(80.0, 34.0)].width);
        _likeCountLbl.frame = CGRectMake(x, ay, lw, 34.0);
        x += lw + 12.0;
    } else {
        _likeCountLbl.frame = CGRectZero;
        x += 6.0;
    }

    _commentBtn.frame = CGRectMake(x, ay, 34.0, 34.0);
    x += 34.0;
    if (_commentCountLbl.text.length > 0) {
        CGFloat cw = ceil([_commentCountLbl sizeThatFits:CGSizeMake(80.0, 34.0)].width);
        _commentCountLbl.frame = CGRectMake(x, ay, cw, 34.0);
        x += cw + 12.0;
    } else {
        _commentCountLbl.frame = CGRectZero;
        x += 6.0;
    }

    _repostBtn.frame = CGRectMake(x, ay, 34.0, 34.0);
    x += 38.0;
    _shareBtn.frame = CGRectMake(x, ay, 34.0, 34.0);
    _saveBtn.frame = CGRectMake(w - 46.0, ay, 34.0, 34.0);

    // 4. Caption & Timestamp
    CGFloat y = ay + 38.0;
    if (!_captionLabel.isHidden) {
        CGFloat capMaxH = _post.expandedCaption ? 74.0 : 38.0;
        CGSize csz = [_captionLabel sizeThatFits:CGSizeMake(w - 28.0, capMaxH)];
        _captionLabel.frame = CGRectMake(14.0, y, w - 28.0, MIN(capMaxH, ceil(csz.height) + 2.0));
        y = CGRectGetMaxY(_captionLabel.frame) + 4.0;
    }
    _timeLabel.frame = CGRectMake(14.0, y, w - 28.0, 16.0);
    _bottomDivider.frame = CGRectMake(0.0, CGRectGetHeight(self.contentView.bounds) - 0.5, w, 0.5);
}

- (void)handleAuthorTap { if (self.onTapAuthor && _post) self.onTapAuthor(_post); }
- (void)handleFollowTap { if (self.onTapFollow && _post) self.onTapFollow(_post, _followBtn); }
- (void)handleMoreTap { if (self.onTapMore && _post) self.onTapMore(_post); }
- (void)handleMediaSingleTap { if (self.onTapMedia && _post) self.onTapMedia(_post); }
- (void)handleMediaDoubleTap:(UITapGestureRecognizer *)gr {
    if (self.onDoubleTapMedia && _post) {
        self.onDoubleTapMedia(_post, [gr locationInView:self.contentView]);
    }
}
- (void)handleLikeTap { if (self.onTapLike && _post) self.onTapLike(_post); }
- (void)handleCommentTap { if (self.onTapComment && _post) self.onTapComment(_post); }
- (void)handleRepostTap { if (self.onTapRepost && _post) self.onTapRepost(_post); }
- (void)handleShareTap { if (self.onTapShare && _post) self.onTapShare(_post); }
- (void)handleSaveTap { if (self.onTapBookmark && _post) self.onTapBookmark(_post); }
- (void)handleMuteTap { if (self.onTapMute) self.onTapMute(); }
- (void)handleCaptionTap { if (self.onToggleCaption && _post) self.onToggleCaption(_post); }

@end

#pragma mark - Instagram Home 主视图容器

@interface DKInstagramHomeOverlayView () <UITableViewDataSource, UITableViewDelegate, UICollectionViewDataSource, UICollectionViewDelegate>
@end

@implementation DKInstagramHomeOverlayView {
    UITableView *_tableView;
    UIRefreshControl *_refreshControl;
    UIView *_headerWrapper;
    UICollectionView *_storiesView;
    UIView *_storiesSep;
    DKInstagramVariableBlurView *_topBlurView;
    UIView *_navBarView;
    UIButton *_plusBtn;
    UIButton *_titleBtn;
    UIButton *_notifyBtn;
    UIView *_notifyDot;
    UIActivityIndicatorView *_spinner;

    id _dataControllers[3];
    NSMutableArray<DKInsHomePostItem *> *_posts;
    NSMutableArray<DKInsHomeStoryItem *> *_stories;
    BOOL _loading;
    BOOL _hasLoadedOnce;
    BOOL _muted;

    // 共享单路行内视频播放器（平滑自动播放居中卡片，离开即暂停释放）
    AVPlayer *_sharedPlayer;
    AVPlayerLayer *_sharedPlayerLayer;
    NSString *_playingItemID;
    __weak DKInsHomePostCell *_playingCell;
    id _loopObserver;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _posts = [NSMutableArray array];
        _stories = [NSMutableArray array];
        _currentSource = DKInsHomeFeedSourceRecommend;
        _muted = YES;

        _tableView = [[UITableView alloc] initWithFrame:self.bounds style:UITableViewStylePlain];
        _tableView.dataSource = self;
        _tableView.delegate = self;
        _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
        _tableView.showsVerticalScrollIndicator = NO;
        _tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        [_tableView registerClass:DKInsHomePostCell.class forCellReuseIdentifier:@"DKInsHomePostCell"];
        [self addSubview:_tableView];

        _refreshControl = [[UIRefreshControl alloc] init];
        [_refreshControl addTarget:self action:@selector(handlePullRefresh) forControlEvents:UIControlEventValueChanged];
        _tableView.refreshControl = _refreshControl;

        // Stories 头部区域
        _headerWrapper = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, CGRectGetWidth(frame), 104.0)];
        UICollectionViewFlowLayout *fl = [[UICollectionViewFlowLayout alloc] init];
        fl.scrollDirection = UICollectionViewScrollDirectionHorizontal;
        fl.itemSize = CGSizeMake(78.0, 94.0);
        fl.minimumLineSpacing = 8.0;
        fl.sectionInset = UIEdgeInsetsMake(4.0, 12.0, 4.0, 12.0);
        _storiesView = [[UICollectionView alloc] initWithFrame:CGRectMake(0.0, 0.0, CGRectGetWidth(frame), 102.0) collectionViewLayout:fl];
        _storiesView.backgroundColor = UIColor.clearColor;
        _storiesView.showsHorizontalScrollIndicator = NO;
        _storiesView.dataSource = self;
        _storiesView.delegate = self;
        [_storiesView registerClass:DKInsHomeStoryCell.class forCellWithReuseIdentifier:@"DKInsHomeStoryCell"];
        [_headerWrapper addSubview:_storiesView];

        _storiesSep = [[UIView alloc] init];
        [_headerWrapper addSubview:_storiesSep];
        _tableView.tableHeaderView = _headerWrapper;

        // 顶部渐进模糊 + Instagram 导航栏（+ / Instagram ▾ / ♡）
        _topBlurView = [[DKInstagramVariableBlurView alloc] initWithFrame:CGRectZero];
        _topBlurView.direction = DKInstagramBlurDirectionTopToBottom;
        _topBlurView.blurRadius = 20.0;
        _topBlurView.rampSpan = 0.72;
        _topBlurView.curveExponent = 1.25;
        [self addSubview:_topBlurView];

        _navBarView = [[UIView alloc] init];
        _navBarView.backgroundColor = UIColor.clearColor;
        [self addSubview:_navBarView];

        _plusBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_plusBtn setTitle:@"＋" forState:UIControlStateNormal];
        _plusBtn.titleLabel.font = [UIFont systemFontOfSize:26.0 weight:UIFontWeightLight];
        [_plusBtn addTarget:self action:@selector(handlePlusTap) forControlEvents:UIControlEventTouchUpInside];
        [_navBarView addSubview:_plusBtn];

        _titleBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        _titleBtn.titleLabel.font = [UIFont systemFontOfSize:22.0 weight:UIFontWeightBold];
        [_titleBtn addTarget:self action:@selector(handleSourceMenuTap) forControlEvents:UIControlEventTouchUpInside];
        [_navBarView addSubview:_titleBtn];

        _notifyBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_notifyBtn setTitle:@"♡" forState:UIControlStateNormal];
        _notifyBtn.titleLabel.font = [UIFont systemFontOfSize:24.0 weight:UIFontWeightRegular];
        [_notifyBtn addTarget:self action:@selector(handleNotifyTap) forControlEvents:UIControlEventTouchUpInside];
        [_navBarView addSubview:_notifyBtn];

        _notifyDot = [[UIView alloc] init];
        _notifyDot.backgroundColor = [UIColor colorWithRed:1.0 green:48.0 / 255.0 blue:64.0 / 255.0 alpha:1.0];
        _notifyDot.layer.cornerRadius = 3.5;
        _notifyDot.hidden = YES;
        [_notifyBtn addSubview:_notifyDot];

        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        _spinner.hidesWhenStopped = YES;
        [self addSubview:_spinner];

        _sharedPlayer = [[AVPlayer alloc] init];
        _sharedPlayer.muted = _muted;
        _sharedPlayer.actionAtItemEnd = AVPlayerActionAtItemEndNone;
        _sharedPlayerLayer = [AVPlayerLayer playerLayerWithPlayer:_sharedPlayer];
        _sharedPlayerLayer.videoGravity = AVLayerVideoGravityResizeAspectFill;

        __weak typeof(self) weakSelf = self;
        _loopObserver = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification
                                                                        object:nil
                                                                         queue:NSOperationQueue.mainQueue
                                                                    usingBlock:^(NSNotification *note) {
            DKInstagramHomeOverlayView *s = weakSelf;
            if (s && s->_sharedPlayer.currentItem == note.object && s.feedActive) {
                [s->_sharedPlayer seekToTime:kCMTimeZero];
                [s->_sharedPlayer play];
            }
        }];

        [self updateNavTitle];
        [self rebuildSelfStory];
        [self refreshAppearanceAndLayout];
    }
    return self;
}

- (void)dealloc {
    if (_loopObserver) [NSNotificationCenter.defaultCenter removeObserver:_loopObserver];
    [_sharedPlayer pause];
}

- (BOOL)isDarkMode {
    return self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (previousTraitCollection.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
        [self refreshAppearanceAndLayout];
        [_storiesView reloadData];
        [_tableView reloadData];
    }
}

- (void)updateNavTitle {
    NSString *title = @"Instagram ▾";
    if (_currentSource == DKInsHomeFeedSourceFollowing) title = @"已关注 ▾";
    else if (_currentSource == DKInsHomeFeedSourceFriends) title = @"朋友 ▾";
    [_titleBtn setTitle:title forState:UIControlStateNormal];
}

- (void)refreshAppearanceAndLayout {
    BOOL dark = [self isDarkMode];
    UIColor *bg = dark ? UIColor.blackColor : UIColor.whiteColor;
    UIColor *ink = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.08 alpha:1.0];
    self.backgroundColor = bg;
    _tableView.backgroundColor = bg;
    _topBlurView.tintColorOverride = bg;
    _topBlurView.tintMaxAlpha = dark ? 0.72 : 0.78;
    [_plusBtn setTitleColor:ink forState:UIControlStateNormal];
    [_titleBtn setTitleColor:ink forState:UIControlStateNormal];
    [_notifyBtn setTitleColor:ink forState:UIControlStateNormal];
    _storiesSep.backgroundColor = dark ? [UIColor colorWithWhite:1.0 alpha:0.09] : [UIColor colorWithWhite:0.0 alpha:0.07];
    _notifyDot.hidden = (DKInsDirectUnreadBadgeValue() == nil);
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 10.0 || h <= 10.0) return;

    CGFloat topSafe = self.safeAreaInsets.top;
    if (topSafe < 20.0 && self.window) topSafe = self.window.safeAreaInsets.top;
    CGFloat botSafe = self.safeAreaInsets.bottom;
    if (botSafe < 1.0 && self.window) botSafe = self.window.safeAreaInsets.bottom;

    CGFloat navH = 44.0;
    CGFloat topInset = topSafe + navH;
    CGFloat botInset = botSafe + 82.0;

    _tableView.frame = self.bounds;
    UIEdgeInsets desiredInsets = UIEdgeInsetsMake(topInset, 0.0, botInset, 0.0);
    if (!UIEdgeInsetsEqualToEdgeInsets(_tableView.contentInset, desiredInsets)) {
        BOOL atTop = (_tableView.contentOffset.y <= -_tableView.contentInset.top + 2.0);
        _tableView.contentInset = desiredInsets;
        if (atTop) {
            _tableView.contentOffset = CGPointMake(0.0, -topInset);
        }
    }

    if (fabs(CGRectGetWidth(_headerWrapper.frame) - w) > 0.5) {
        _headerWrapper.frame = CGRectMake(0.0, 0.0, w, 104.0);
        _tableView.tableHeaderView = _headerWrapper;
    }
    _storiesView.frame = CGRectMake(0.0, 0.0, w, 102.0);
    _storiesSep.frame = CGRectMake(0.0, 103.5, w, 0.5);

    _topBlurView.frame = CGRectMake(0.0, 0.0, w, topInset + 14.0);
    _navBarView.frame = CGRectMake(0.0, topSafe, w, navH);
    _plusBtn.frame = CGRectMake(10.0, 0.0, 44.0, navH);
    _titleBtn.frame = CGRectMake(64.0, 0.0, w - 128.0, navH);
    _notifyBtn.frame = CGRectMake(w - 54.0, 0.0, 44.0, navH);
    _notifyDot.frame = CGRectMake(28.0, 10.0, 7.0, 7.0);
    _spinner.center = CGPointMake(w * 0.5, topInset + 180.0);
}

#pragma mark - 真实抖音数据源接入

- (id)ensureDataControllerForSource:(DKInsHomeFeedSource)source {
    if (_dataControllers[source]) return _dataControllers[source];
    id dc = nil;
    @try {
        if (source == DKInsHomeFeedSourceRecommend) {
            Class hotCls = NSClassFromString(@"AWEHotListDataController");
            if (hotCls) {
                SEL initType = NSSelectorFromString(@"initWithType:");
                if ([hotCls instancesRespondToSelector:initType]) {
                    dc = ((id (*)(id, SEL, NSInteger))objc_msgSend)([hotCls alloc], initType, 0);
                } else {
                    dc = [[hotCls alloc] init];
                }
            }
            if (!dc) {
                Class dcCls = NSClassFromString(@"AWEFeedDoubleColumnListDataController");
                if (dcCls) dc = [[dcCls alloc] init];
            }
        } else if (source == DKInsHomeFeedSourceFollowing) {
            Class cCls = NSClassFromString(@"AWEConcernFeedDataController");
            if (cCls) dc = [[cCls alloc] init];
        } else {
            Class fCls = NSClassFromString(@"AWEFamiliarDataController");
            if (fCls) dc = [[fCls alloc] init];
        }
    } @catch (__unused NSException *e) {
        dc = nil;
    }
    _dataControllers[source] = dc;
    return dc;
}

- (void)rebuildSelfStory {
    DKInsHomeStoryItem *me = [DKInsHomeStoryItem new];
    me.uid = @"self";
    me.name = @"你的快拍";
    me.isSelf = YES;
    me.hasRing = NO;
    @try {
        Class svcCls = NSClassFromString(@"AWEUserService");
        if (svcCls && [svcCls respondsToSelector:NSSelectorFromString(@"sharedService")]) {
            id svc = ((id (*)(id, SEL))objc_msgSend)(svcCls, NSSelectorFromString(@"sharedService"));
            id imp = DKInsHomeSafeVal(svc, @"serviceImp") ?: svc;
            id curUser = DKInsHomeSafeVal(imp, @"currentLoginUser") ?: DKInsHomeSafeVal(imp, @"currentUser");
            if (curUser) {
                id av = DKInsHomeSafeVal(curUser, @"avatarThumb") ?: DKInsHomeSafeVal(curUser, @"avatarMedium");
                me.avatarURL = DKInsHomeFirstURLFromModel(av);
            }
        }
    } @catch (__unused NSException *e) {}

    NSMutableArray<DKInsHomeStoryItem *> *list = [NSMutableArray arrayWithObject:me];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (DKInsHomePostItem *p in _posts) {
        if (!p.authorUID.length || [seen containsObject:p.authorUID]) continue;
        [seen addObject:p.authorUID];
        DKInsHomeStoryItem *s = [DKInsHomeStoryItem new];
        s.uid = p.authorUID;
        s.secUid = p.authorSecUID;
        s.name = p.authorName;
        s.avatarURL = p.avatarURL;
        s.isSelf = NO;
        s.hasRing = YES;
        [list addObject:s];
        if (list.count >= 18) break;
    }
    _stories = list;
    [_storiesView reloadData];
}

- (void)consumeDataSourceFromController:(id)dc replace:(BOOL)replace {
    id arr = DKInsHomeSafeVal(dc, @"filteredDataSource") ?: DKInsHomeSafeVal(dc, @"dataSource");
    if (![arr isKindOfClass:NSArray.class]) return;
    if (replace) [_posts removeAllObjects];

    NSMutableSet<NSString *> *existing = [NSMutableSet set];
    for (DKInsHomePostItem *it in _posts) {
        if (it.itemID.length) [existing addObject:it.itemID];
    }
    for (id raw in (NSArray *)arr) {
        // 兼容 Concern 包装卡片（aweme 属性）
        id aweme = raw;
        if (!DKInsHomeSafeVal(aweme, @"itemID")) {
            id inner = DKInsHomeSafeVal(raw, @"aweme") ?: DKInsHomeSafeVal(raw, @"awemeModel");
            if (inner) aweme = inner;
        }
        DKInsHomePostItem *parsed = DKInsHomeParseAweme(aweme);
        if (!parsed || [existing containsObject:parsed.itemID]) continue;
        [existing addObject:parsed.itemID];
        [_posts addObject:parsed];
    }
    [self rebuildSelfStory];
    [_tableView reloadData];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateCenteredAutoplay];
    });
}

- (void)loadIfNeededOrRefresh:(BOOL)forceRefresh {
    if (_loading) return;
    if (_hasLoadedOnce && !forceRefresh && _posts.count > 0) {
        [self resumeInlinePlaybackIfVisible];
        return;
    }
    id dc = [self ensureDataControllerForSource:_currentSource];
    if (!dc) return;

    _loading = YES;
    if (_posts.count == 0) [_spinner startAnimating];

    __weak typeof(self) weakSelf = self;
    void (^done)(NSArray *, NSError *) = ^(NSArray *list, NSError *err) {
        (void)list; (void)err;
        dispatch_async(dispatch_get_main_queue(), ^{
            DKInstagramHomeOverlayView *s = weakSelf;
            if (!s) return;
            s->_loading = NO;
            s->_hasLoadedOnce = YES;
            [s->_spinner stopAnimating];
            [s->_refreshControl endRefreshing];
            [s consumeDataSourceFromController:dc replace:YES];
        });
    };

    SEL sel = forceRefresh ? NSSelectorFromString(@"refreshWithCompletion:") : NSSelectorFromString(@"initFetchWithCompletion:");
    if (![dc respondsToSelector:sel]) sel = NSSelectorFromString(@"refreshWithCompletion:");
    if (![dc respondsToSelector:sel]) sel = NSSelectorFromString(@"loadMoreWithCompletion:");

    if ([dc respondsToSelector:sel]) {
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(dc, sel, done);
            return;
        } @catch (__unused NSException *e) {}
    }
    _loading = NO;
    [_spinner stopAnimating];
    [_refreshControl endRefreshing];
}

- (void)loadMoreIfNeeded {
    if (_loading) return;
    id dc = [self ensureDataControllerForSource:_currentSource];
    SEL sel = NSSelectorFromString(@"loadMoreWithCompletion:");
    if (!dc || ![dc respondsToSelector:sel]) return;
    _loading = YES;
    __weak typeof(self) weakSelf = self;
    void (^done)(NSArray *, NSError *) = ^(NSArray *list, NSError *err) {
        (void)list; (void)err;
        dispatch_async(dispatch_get_main_queue(), ^{
            DKInstagramHomeOverlayView *s = weakSelf;
            if (!s) return;
            s->_loading = NO;
            [s consumeDataSourceFromController:dc replace:NO];
        });
    };
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(dc, sel, done);
    } @catch (__unused NSException *e) {
        _loading = NO;
    }
}

- (void)handlePullRefresh {
    [self loadIfNeededOrRefresh:YES];
}

- (void)scrollToTopOrRefresh {
    CGFloat topY = -_tableView.contentInset.top;
    if (_tableView.contentOffset.y > topY + 24.0) {
        [_tableView setContentOffset:CGPointMake(0.0, topY) animated:YES];
    } else {
        [self loadIfNeededOrRefresh:YES];
    }
}

#pragma mark - 共享单路 AVPlayer 行内平滑播放

- (void)pauseInlinePlayback {
    [_sharedPlayer pause];
}

- (void)resumeInlinePlaybackIfVisible {
    if (!_feedActive || self.isHidden || !self.window) return;
    [self updateCenteredAutoplay];
}

- (void)updateCenteredAutoplay {
    if (!_feedActive || self.isHidden || !self.window) {
        [_sharedPlayer pause];
        return;
    }
    CGFloat midY = _tableView.contentOffset.y + CGRectGetHeight(_tableView.bounds) * 0.48;
    DKInsHomePostCell *bestCell = nil;
    DKInsHomePostItem *bestPost = nil;
    CGFloat bestDist = CGFLOAT_MAX;

    for (UITableViewCell *c in _tableView.visibleCells) {
        if (![c isKindOfClass:DKInsHomePostCell.class]) continue;
        NSIndexPath *ip = [_tableView indexPathForCell:c];
        if (!ip || (NSUInteger)ip.row >= _posts.count) continue;
        DKInsHomePostItem *post = _posts[ip.row];
        if (!post.videoURL.length) continue;
        CGFloat dist = fabs(CGRectGetMidY(c.frame) - midY);
        if (dist < bestDist) {
            bestDist = dist;
            bestCell = (DKInsHomePostCell *)c;
            bestPost = post;
        }
    }

    if (!bestCell || !bestPost) {
        [_sharedPlayer pause];
        return;
    }

    if ([_playingItemID isEqualToString:bestPost.itemID] && _playingCell == bestCell) {
        if (_sharedPlayerLayer.superlayer != bestCell.mediaHostView.layer) {
            [_sharedPlayerLayer removeFromSuperlayer];
            _sharedPlayerLayer.frame = bestCell.mediaHostView.bounds;
            [bestCell.mediaHostView.layer insertSublayer:_sharedPlayerLayer atIndex:1];
        }
        _sharedPlayer.muted = _muted;
        [_sharedPlayer play];
        return;
    }

    _playingItemID = [bestPost.itemID copy];
    _playingCell = bestCell;
    NSURL *url = [NSURL URLWithString:bestPost.videoURL];
    if (!url) return;

    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:url];
    [_sharedPlayer replaceCurrentItemWithPlayerItem:item];
    _sharedPlayer.muted = _muted;
    [_sharedPlayerLayer removeFromSuperlayer];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _sharedPlayerLayer.frame = bestCell.mediaHostView.bounds;
    [bestCell.mediaHostView.layer insertSublayer:_sharedPlayerLayer atIndex:1];
    [CATransaction commit];
    [_sharedPlayer play];
}

#pragma mark - 顶部交互

- (void)handlePlusTap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    DKInsRouteTriggerPublish();
}

- (void)handleNotifyTap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    DKInsRouteToNotifications();
}

- (void)handleSourceMenuTap {
    UIViewController *presenter = self.window.rootViewController;
    while (presenter.presentedViewController) presenter = presenter.presentedViewController;
    if (!presenter) return;

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"切换首页内容源"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSString *> *titles = @[ @"为你推荐（Instagram）", @"已关注", @"朋友" ];
    for (NSInteger i = 0; i < 3; i++) {
        NSString *t = (i == (NSInteger)_currentSource) ? [NSString stringWithFormat:@"✓ %@", titles[i]] : titles[i];
        [sheet addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            if (self->_currentSource == (DKInsHomeFeedSource)i) return;
            self->_currentSource = (DKInsHomeFeedSource)i;
            self->_hasLoadedOnce = NO;
            [self pauseInlinePlayback];
            self->_playingItemID = nil;
            [self updateNavTitle];
            [self loadIfNeededOrRefresh:YES];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = _titleBtn;
        sheet.popoverPresentationController.sourceRect = _titleBtn.bounds;
    }
    [presenter presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Stories DataSource / Delegate

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    (void)collectionView; (void)section;
    return (NSInteger)_stories.count;
}

- (__kindof UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    DKInsHomeStoryCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"DKInsHomeStoryCell" forIndexPath:indexPath];
    if ((NSUInteger)indexPath.item < _stories.count) {
        [cell configureWithItem:_stories[indexPath.item] dark:[self isDarkMode]];
    }
    return cell;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    (void)collectionView;
    if ((NSUInteger)indexPath.item >= _stories.count) return;
    DKInsHomeStoryItem *item = _stories[indexPath.item];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    if (item.isSelf) {
        DKInsRouteTriggerPublish();
    } else if (item.uid.length) {
        [self pauseInlinePlayback];
        DKInsHomeOpenRouterURL([NSString stringWithFormat:@"snssdk1128://user/profile/%@", item.uid]);
    }
}

#pragma mark - Feed TableView DataSource / Delegate

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView; (void)section;
    return (NSInteger)_posts.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if ((NSUInteger)indexPath.row >= _posts.count) return 480.0;
    return [DKInsHomePostCell estimatedHeightForPost:_posts[indexPath.row] width:CGRectGetWidth(tableView.bounds)];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DKInsHomePostCell *cell = [tableView dequeueReusableCellWithIdentifier:@"DKInsHomePostCell" forIndexPath:indexPath];
    if ((NSUInteger)indexPath.row >= _posts.count) return cell;
    DKInsHomePostItem *post = _posts[indexPath.row];
    [cell configureWithPost:post dark:[self isDarkMode] muted:_muted];

    __weak typeof(self) weakSelf = self;
    __weak DKInsHomePostCell *weakCell = cell;
    cell.onTapAuthor = ^(DKInsHomePostItem *item) {
        [weakSelf pauseInlinePlayback];
        if (item.authorUID.length) {
            DKInsHomeOpenRouterURL([NSString stringWithFormat:@"snssdk1128://user/profile/%@", item.authorUID]);
        }
    };
    cell.onTapFollow = ^(DKInsHomePostItem *item, UIButton *btn) {
        (void)btn;
        DKInstagramHomeOverlayView *s = weakSelf;
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        DKInsHomeToggleFollowForPost(item);
        item.followed = !item.followed;
        [weakCell configureWithPost:item dark:[s isDarkMode] muted:s ? s->_muted : YES];
    };
    cell.onTapMore = ^(DKInsHomePostItem *item) {
        Class mgrCls = NSClassFromString(@"AWELongPressPanelManager");
        if (mgrCls && item.rawModel && [mgrCls respondsToSelector:NSSelectorFromString(@"shareInstance")]) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)(mgrCls, NSSelectorFromString(@"shareInstance"));
            SEL showSel = NSSelectorFromString(@"showLongPressPanelWithModel:configuration:");
            if (mgr && [mgr respondsToSelector:showSel]) {
                @try {
                    ((void (*)(id, SEL, id, id))objc_msgSend)(mgr, showSel, item.rawModel, nil);
                    return;
                } @catch (__unused NSException *e) {}
            }
        }
        DKInsHomeOpenRouterURL([NSString stringWithFormat:@"snssdk1128://aweme/detail/%@", item.itemID]);
    };
    cell.onTapMedia = ^(DKInsHomePostItem *item) {
        [weakSelf pauseInlinePlayback];
        DKInsHomeOpenRouterURL([NSString stringWithFormat:@"snssdk1128://aweme/detail/%@", item.itemID]);
    };
    cell.onDoubleTapMedia = ^(DKInsHomePostItem *item, CGPoint ptInCell) {
        DKInstagramHomeOverlayView *s = weakSelf;
        DKInsHomePostCell *sc = weakCell;
        if (!sc) return;
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        [DKInstagramLikeAnimation playDoubleTapHeartInView:sc.contentView
                                                   atPoint:ptInCell
                                               targetPoint:CGPointZero
                                                    onLand:nil];
        if (!item.liked) {
            item.liked = YES;
            item.likeCount += 1;
            [sc configureWithPost:item dark:[s isDarkMode] muted:s ? s->_muted : YES];
        }
    };
    cell.onTapLike = ^(DKInsHomePostItem *item) {
        DKInstagramHomeOverlayView *s = weakSelf;
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        item.liked = !item.liked;
        item.likeCount = MAX(0, item.likeCount + (item.liked ? 1 : -1));
        [weakCell configureWithPost:item dark:[s isDarkMode] muted:s ? s->_muted : YES];
    };
    cell.onTapComment = ^(DKInsHomePostItem *item) {
        [weakSelf pauseInlinePlayback];
        DKInsHomeOpenRouterURL([NSString stringWithFormat:@"snssdk1128://aweme/detail/%@", item.itemID]);
    };
    cell.onTapRepost = ^(DKInsHomePostItem *item) {
        DKInstagramHomeOverlayView *s = weakSelf;
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        item.reposted = !item.reposted;
        DKInstagramSetLocallyReposted(item.itemID, item.reposted);
        [weakCell configureWithPost:item dark:[s isDarkMode] muted:s ? s->_muted : YES];
        if (s.window) {
            [DKInstagramLikeAnimation showRepostToastInWindow:s.window
                                                     reposted:item.reposted
                                                  bottomInset:0.0
                                                       onUndo:item.reposted ? ^{
                DKInstagramHomeOverlayView *s2 = weakSelf;
                item.reposted = NO;
                DKInstagramSetLocallyReposted(item.itemID, NO);
                [weakCell configureWithPost:item dark:[s2 isDarkMode] muted:s2 ? s2->_muted : YES];
            } : nil];
        }
    };
    cell.onTapShare = ^(DKInsHomePostItem *item) {
        Class shareSvc = NSClassFromString(@"AWEShareService");
        if (shareSvc && item.rawModel && [shareSvc respondsToSelector:NSSelectorFromString(@"sharedInstance")]) {
            id svc = ((id (*)(id, SEL))objc_msgSend)(shareSvc, NSSelectorFromString(@"sharedInstance"));
            SEL sel = NSSelectorFromString(@"showPanelWithAweme:extraLogInfo:onViewController:");
            UIViewController *root = weakSelf.window.rootViewController;
            if (svc && [svc respondsToSelector:sel]) {
                @try {
                    ((void (*)(id, SEL, id, id, id))objc_msgSend)(svc, sel, item.rawModel, nil, root);
                    return;
                } @catch (__unused NSException *e) {}
            }
        }
        DKInsHomeOpenRouterURL([NSString stringWithFormat:@"snssdk1128://aweme/detail/%@", item.itemID]);
    };
    cell.onTapBookmark = ^(DKInsHomePostItem *item) {
        DKInstagramHomeOverlayView *s = weakSelf;
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        item.favorited = !item.favorited;
        [weakCell configureWithPost:item dark:[s isDarkMode] muted:s ? s->_muted : YES];
    };
    cell.onTapMute = ^{
        DKInstagramHomeOverlayView *s = weakSelf;
        if (!s) return;
        s->_muted = !s->_muted;
        s->_sharedPlayer.muted = s->_muted;
        for (UITableViewCell *vc in s->_tableView.visibleCells) {
            if ([vc isKindOfClass:DKInsHomePostCell.class]) {
                [((DKInsHomePostCell *)vc).mutePillButton setTitle:(s->_muted ? @"🔇" : @"🔊") forState:UIControlStateNormal];
            }
        }
    };
    cell.onToggleCaption = ^(DKInsHomePostItem *item) {
        DKInstagramHomeOverlayView *s = weakSelf;
        if (!s) return;
        item.expandedCaption = !item.expandedCaption;
        [s->_tableView beginUpdates];
        [weakCell configureWithPost:item dark:[s isDarkMode] muted:s->_muted];
        [s->_tableView endUpdates];
    };

    if ((NSUInteger)indexPath.row + 3 >= _posts.count) {
        [self loadMoreIfNeeded];
    }
    return cell;
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    (void)scrollView;
    [self updateCenteredAutoplay];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    (void)scrollView;
    if (!decelerate) [self updateCenteredAutoplay];
}

@end
