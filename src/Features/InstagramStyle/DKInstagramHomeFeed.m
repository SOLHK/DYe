//
//  DKInstagramHomeFeed.m
//  DYKiller / Dye
//
//  Instagram 风格首页信息流完整原创 UI 与真实抖音数据源接入实现。
//

#import "DKContentFilter.h"
#import "DKInstagramPalette.h"
#import "DKInstagramHomeFeed.h"
#import "DKInstagramHomeStartup.h"
#import "DKInstagramIconView.h"
#import "DKInstagramLikeAnimation.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKInstagramStyle.h"
#import "DKInstagramVariableBlurView.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"

#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

@interface UIView (DKInsHomeNativeTheme)
- (void)awe_themeReload;
@end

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

static char kDKInsHomeImageURLKey;
static char kDKInsHomeImageTaskKey;

static void DKInsHomeLoadImage(NSString *urlString, UIImageView *imageView) {
    NSString *previous = objc_getAssociatedObject(imageView, &kDKInsHomeImageURLKey);
    if ([urlString isEqualToString:previous]) return;
    [objc_getAssociatedObject(imageView, &kDKInsHomeImageTaskKey) cancel];
    objc_setAssociatedObject(imageView, &kDKInsHomeImageTaskKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(imageView, &kDKInsHomeImageURLKey, urlString, OBJC_ASSOCIATION_COPY_NONATOMIC);
    UIImage *cached = urlString.length ? [DKInsHomeImageCache() objectForKey:urlString] : nil;
    imageView.image = cached;
    if (cached || !urlString.length) return;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) return;

    __weak UIImageView *weakIV = imageView;
    NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithURL:url
        completionHandler:^(NSData *data, __unused NSURLResponse *response, NSError *error) {
        UIImage *image = !error && data.length ? [UIImage imageWithData:data] : nil;
        if (image) [DKInsHomeImageCache() setObject:image forKey:urlString];
        dispatch_async(dispatch_get_main_queue(), ^{
            UIImageView *view = weakIV;
            if (!view || ![urlString isEqualToString:objc_getAssociatedObject(view, &kDKInsHomeImageURLKey)]) return;
            if (!image && error.code == NSURLErrorCancelled) return;
            objc_setAssociatedObject(view, &kDKInsHomeImageTaskKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            view.image = image;
        });
    }];
    objc_setAssociatedObject(imageView, &kDKInsHomeImageTaskKey, task, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [task resume];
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
    if (diff < 3600.0) return [NSString stringWithFormat:@"%ld分钟前", (long)(diff / 60.0)];
    if (diff < 86400.0) return [NSString stringWithFormat:@"%ld小时前", (long)(diff / 3600.0)];
    if (diff < 86400.0 * 30.0) return [NSString stringWithFormat:@"%ld天前", (long)(diff / 86400.0)];
    static NSDateFormatter *sFmt = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sFmt = [[NSDateFormatter alloc] init];
        sFmt.dateFormat = @"M月d日";
    });
    return [sFmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:createTime]];
}

static UIImage *DKInsHomeRenderPlusIcon(void) {
    static UIImage *cached = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
        fmt.opaque = NO;
        UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(22.0, 22.0) format:fmt]
            imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                CGContextRef c = ctx.CGContext;
                CGContextSetStrokeColorWithColor(c, UIColor.whiteColor.CGColor);
                CGContextSetLineWidth(c, 1.9);
                CGContextSetLineCap(c, kCGLineCapRound);
                CGContextMoveToPoint(c, 11.0, 2.8);
                CGContextAddLineToPoint(c, 11.0, 19.2);
                CGContextMoveToPoint(c, 2.8, 11.0);
                CGContextAddLineToPoint(c, 19.2, 11.0);
                CGContextStrokePath(c);
            }];
        cached = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    });
    return cached;
}

static UIImage *DKInsHomeRenderBadgePlusIcon(void) {
    static UIImage *cached = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
        fmt.opaque = NO;
        UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(12.0, 12.0) format:fmt]
            imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                CGContextRef c = ctx.CGContext;
                CGContextSetStrokeColorWithColor(c, UIColor.whiteColor.CGColor);
                CGContextSetLineWidth(c, 2.05);
                CGContextSetLineCap(c, kCGLineCapRound);
                CGContextMoveToPoint(c, 6.0, 1.8);
                CGContextAddLineToPoint(c, 6.0, 10.2);
                CGContextMoveToPoint(c, 1.8, 6.0);
                CGContextAddLineToPoint(c, 10.2, 6.0);
                CGContextStrokePath(c);
            }];
        cached = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    });
    return cached;
}

static UIImage *DKInsHomeActionIconImage(DKInstagramIconKind kind, BOOL active, CGFloat side) {
    static NSMutableDictionary<NSString *, UIImage *> *cache = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    NSString *key = [NSString stringWithFormat:@"%ld_%d_%.0f", (long)kind, active ? 1 : 0, side];
    UIImage *hit = cache[key];
    if (hit) return hit;

    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
    fmt.opaque = NO;
    UIImage *im = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [DKInstagramIconView drawStaticKind:kind active:active inContext:ctx.CGContext rect:CGRectMake(0.0, 0.0, side, side)];
        }];
    UIImageRenderingMode mode = (active && (kind == DKInstagramIconKindLike || kind == DKInstagramIconKindRepost))
        ? UIImageRenderingModeAlwaysOriginal
        : UIImageRenderingModeAlwaysTemplate;
    UIImage *out = [im imageWithRenderingMode:mode];
    if (out) cache[key] = out;
    return out;
}

static UIImage *DKInsHomeRenderTemplateIcon(DKInstagramIconKind kind, CGFloat side) {
    return DKInsHomeActionIconImage(kind, NO, side);
}

static UIImage *DKInsHomeRenderSpeakerIcon(BOOL muted) {
    static UIImage *cachedMuted = nil;
    static UIImage *cachedUnmuted = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIImage *(^render)(BOOL) = ^UIImage *(BOOL m) {
            UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
            fmt.opaque = NO;
            UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(15.0, 15.0) format:fmt]
                imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                    CGContextRef c = ctx.CGContext;
                    CGContextSetFillColorWithColor(c, UIColor.whiteColor.CGColor);
                    CGContextSetStrokeColorWithColor(c, UIColor.whiteColor.CGColor);
                    CGContextSetLineWidth(c, 1.45);
                    CGContextSetLineCap(c, kCGLineCapRound);
                    CGContextSetLineJoin(c, kCGLineJoinRound);
                    UIBezierPath *body = [UIBezierPath bezierPath];
                    [body moveToPoint:CGPointMake(2.0, 5.6)];
                    [body addLineToPoint:CGPointMake(4.6, 5.6)];
                    [body addLineToPoint:CGPointMake(8.0, 2.8)];
                    [body addLineToPoint:CGPointMake(8.0, 12.2)];
                    [body addLineToPoint:CGPointMake(4.6, 9.4)];
                    [body addLineToPoint:CGPointMake(2.0, 9.4)];
                    [body closePath];
                    CGContextAddPath(c, body.CGPath);
                    CGContextFillPath(c);

                    if (m) {
                        CGContextMoveToPoint(c, 10.2, 5.4);
                        CGContextAddLineToPoint(c, 13.4, 9.6);
                        CGContextMoveToPoint(c, 13.4, 5.4);
                        CGContextAddLineToPoint(c, 10.2, 9.6);
                        CGContextStrokePath(c);
                    } else {
                        CGContextAddArc(c, 8.6, 7.5, 2.5, -0.78, 0.78, 0);
                        CGContextStrokePath(c);
                        CGContextAddArc(c, 8.6, 7.5, 4.7, -0.82, 0.82, 0);
                        CGContextStrokePath(c);
                    }
                }];
            return [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
        };
        cachedMuted = render(YES);
        cachedUnmuted = render(NO);
    });
    return muted ? cachedMuted : cachedUnmuted;
}

static NSRegularExpression *DKInsHomeTagRegex(void) {
    static NSRegularExpression *rx;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        rx = [NSRegularExpression regularExpressionWithPattern:@"[#@][^\\s#@]+" options:0 error:nil];
    });
    return rx;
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
@property (nonatomic, copy) NSArray<NSURL *> *videoURLs;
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
@property (nonatomic, assign) long long repostCount;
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
    if ([musicTitle isKindOfClass:NSString.class] && musicTitle.length
        && ![musicTitle containsString:@"创作的原声"]
        && ![musicTitle containsString:@"的原声"]
        && ![musicTitle hasPrefix:@"@"]) {
        p.subtitle = musicTitle;
    } else {
        p.subtitle = @"为你推荐";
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
    id fwd = DKInsHomeSafeVal(stats, @"forwardCount") ?: DKInsHomeSafeVal(stats, @"recommendCount") ?: DKInsHomeSafeVal(stats, @"repostCount");
    p.repostCount = [fwd respondsToSelector:@selector(longLongValue)] ? [fwd longLongValue] : 0;
    if (p.reposted && p.repostCount == 0) p.repostCount = 1;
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
        // Resolve each variant before falling back. A non-nil model can have no URLs.
        p.coverURL = DKInsHomeFirstURLFromModel(DKInsHomeSafeVal(video, @"cover"))
            ?: DKInsHomeFirstURLFromModel(DKInsHomeSafeVal(video, @"coverURL"))
            ?: DKInsHomeFirstURLFromModel(DKInsHomeSafeVal(video, @"originCover"));
        id playAddr = DKInsHomeSafeVal(video, @"playURL") ?: DKInsHomeSafeVal(video, @"h264URL") ?: DKInsHomeSafeVal(video, @"downloadURL");
        NSMutableOrderedSet<NSURL *> *urls = [NSMutableOrderedSet orderedSet];
        for (NSString *key in @[ @"originURLList", @"URLList", @"urlList" ]) {
            id candidates = DKInsHomeSafeVal(playAddr, key);
            if (![candidates isKindOfClass:NSArray.class]) continue;
            for (id candidate in (NSArray *)candidates) {
                if (![candidate isKindOfClass:NSString.class]) continue;
                NSURL *url = [NSURL URLWithString:candidate];
                NSString *scheme = url.scheme.lowercaseString;
                if (url.host.length && ([scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"])) {
                    [urls addObject:url];
                }
                if (urls.count == 3) break;
            }
            if (urls.count == 3) break;
        }
        p.videoURLs = urls.array;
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

static void DKInsHomeCommitDigg(DKInsHomePostItem *post, BOOL liked) {
    if (!post || !post.itemID.length) return;
    @try {
        if (post.rawModel) {
            if ([post.rawModel respondsToSelector:NSSelectorFromString(@"setUserDigged:")]) {
                [post.rawModel setValue:@(liked ? 1 : 0) forKey:@"userDigged"];
            }
            id stats = DKInsHomeSafeVal(post.rawModel, @"statistics");
            if (stats && [stats respondsToSelector:NSSelectorFromString(@"setDiggCount:")]) {
                [stats setValue:@(post.likeCount) forKey:@"diggCount"];
            }
        }
    } @catch (__unused NSException *e) {}

    // 尝试触发真实抖音点赞接口（严格做类/方法探测与异常兜底，不崩溃不阻塞主线程）
    @try {
        Class netCls = NSClassFromString(@"AWENetwork");
        SEL getSel = NSSelectorFromString(@"getWithURLString:params:completion:");
        if (netCls && [netCls respondsToSelector:getSel]) {
            NSDictionary *params = @{
                @"aweme_id": post.itemID,
                @"type": liked ? @"1" : @"0",
                @"channel_id": @"0",
            };
            ((void (*)(id, SEL, id, id, id))objc_msgSend)(
                netCls, getSel,
                @"https://aweme.snssdk.com/aweme/v1/commit/item/digg/",
                params,
                ^(__unused id resp, __unused NSError *err) {});
        }
    } @catch (__unused NSException *e) {}
}

static void DKInsHomeCommitCollect(DKInsHomePostItem *post, BOOL favorited) {
    if (!post || !post.itemID.length) return;
    @try {
        if (post.rawModel) {
            if ([post.rawModel respondsToSelector:NSSelectorFromString(@"setUserFavorited:")]) {
                [post.rawModel setValue:@(favorited) forKey:@"userFavorited"];
            }
            if ([post.rawModel respondsToSelector:NSSelectorFromString(@"setIsCollected:")]) {
                [post.rawModel setValue:@(favorited) forKey:@"isCollected"];
            }
        }
    } @catch (__unused NSException *e) {}

    @try {
        Class netCls = NSClassFromString(@"AWENetwork");
        SEL getSel = NSSelectorFromString(@"getWithURLString:params:completion:");
        if (netCls && [netCls respondsToSelector:getSel]) {
            NSDictionary *params = @{
                @"aweme_id": post.itemID,
                @"action": favorited ? @"1" : @"0",
            };
            ((void (*)(id, SEL, id, id, id))objc_msgSend)(
                netCls, getSel,
                @"https://aweme.snssdk.com/aweme/v1/aweme/collect/",
                params,
                ^(__unused id resp, __unused NSError *err) {});
        }
    } @catch (__unused NSException *e) {}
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
    UIImageView *_plusBadgeIcon;
    UILabel *_nameLabel;
    BOOL _isSelf;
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
        _ringMask.lineWidth = 2.8;
        _ringGrad.mask = _ringMask;

        _innerBorder = [[UIView alloc] init];
        [self.contentView addSubview:_innerBorder];

        _avatarIV = [[UIImageView alloc] init];
        _avatarIV.contentMode = UIViewContentModeScaleAspectFill;
        _avatarIV.clipsToBounds = YES;
        [self.contentView addSubview:_avatarIV];

        _plusBadge = [[UIView alloc] init];
        _plusBadge.layer.cornerRadius = 13.0;
        _plusBadge.layer.borderWidth = 2.5;
        _plusBadge.hidden = YES;
        _plusBadgeIcon = [[UIImageView alloc] initWithImage:DKInsHomeRenderBadgePlusIcon()];
        _plusBadgeIcon.contentMode = UIViewContentModeCenter;
        [_plusBadge addSubview:_plusBadgeIcon];
        [self.contentView addSubview:_plusBadge];

        _nameLabel = [[UILabel alloc] init];
        _nameLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
        _nameLabel.textAlignment = NSTextAlignmentCenter;
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_nameLabel];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    CGFloat ringSide = 82.0;
    CGRect ringRect = CGRectMake((w - ringSide) * 0.5, 4.0, ringSide, ringSide);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _ringGrad.frame = ringRect;
    _ringMask.frame = _ringGrad.bounds;
    _ringMask.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(_ringGrad.bounds, 1.5, 1.5)].CGPath;
    [CATransaction commit];

    _innerBorder.frame = CGRectInset(ringRect, 3.0, 3.0);
    _innerBorder.layer.cornerRadius = CGRectGetWidth(_innerBorder.frame) * 0.5;
    CGFloat avInset = _isSelf ? 3.0 : 5.5;
    _avatarIV.frame = CGRectInset(ringRect, avInset, avInset);
    _avatarIV.layer.cornerRadius = CGRectGetWidth(_avatarIV.frame) * 0.5;
    _plusBadge.frame = CGRectMake(CGRectGetMaxX(_avatarIV.frame) - 23.0, CGRectGetMaxY(_avatarIV.frame) - 23.0, 26.0, 26.0);
    _plusBadgeIcon.frame = _plusBadge.bounds;
    _nameLabel.frame = CGRectMake(2.0, CGRectGetMaxY(ringRect) + 5.0, w - 4.0, 16.0);
}

- (void)configureWithItem:(DKInsHomeStoryItem *)item dark:(BOOL)dark {
    _isSelf = item.isSelf;
    _nameLabel.text = item.isSelf ? @"你的快拍" : item.name;
    _nameLabel.textColor = dark ? [UIColor colorWithWhite:0.94 alpha:1.0] : [UIColor colorWithWhite:0.12 alpha:1.0];
    UIColor *bg = DKInsPageBackground(dark);
    _innerBorder.backgroundColor = item.hasRing ? bg : UIColor.clearColor;
    _avatarIV.backgroundColor = dark ? DKInsDarkControlColor() : [UIColor colorWithWhite:0.93 alpha:1.0];
    // 1:1 复刻 Instagram 浅/深色自拍加号徽标（浅色黑底白加号，深色白底黑加号，外圈页面底色描边）
    _plusBadge.backgroundColor = dark
        ? [UIColor colorWithRed:242.0 / 255.0 green:242.0 / 255.0 blue:247.0 / 255.0 alpha:1.0]
        : [UIColor colorWithRed:28.0 / 255.0 green:28.0 / 255.0 blue:30.0 / 255.0 alpha:1.0];
    _plusBadgeIcon.tintColor = dark ? UIColor.blackColor : UIColor.whiteColor;
    _plusBadge.layer.borderColor = bg.CGColor;
    _plusBadge.hidden = !item.isSelf;
    _ringGrad.hidden = !item.hasRing;
    DKInsHomeLoadImage(item.avatarURL, _avatarIV);
    [self setNeedsLayout];
}

@end

#pragma mark - 信息流帖子卡片 Cell

@interface DKInsHomePostCell : UITableViewCell
@property (nonatomic, strong, readonly) UIView *mediaHostView;
@property (nonatomic, strong, readonly) UIButton *mutePillButton;
@property (nonatomic, strong, readonly) UIButton *likeButton;
@property (nonatomic, strong, readonly) UIButton *saveButton;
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
- (void)updateMutedState:(BOOL)muted;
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
    UIView *_dotsHost;
    NSMutableArray<UIView *> *_dots;
    UIButton *_likeBtn;
    DKInstagramIconView *_likeIcon;
    UILabel *_likeCountLbl;
    UIButton *_commentBtn;
    DKInstagramIconView *_commentIcon;
    UILabel *_commentCountLbl;
    UIButton *_repostBtn;
    DKInstagramIconView *_repostIcon;
    UILabel *_repostCountLbl;
    UIButton *_shareBtn;
    DKInstagramIconView *_shareIcon;
    UILabel *_shareCountLbl;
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
    CGFloat headerH = 52.0;
    CGFloat dotsH = (post.imageURLs.count > 1) ? 16.0 : 0.0;
    CGFloat actionsH = 44.0;
    CGFloat capH = 0.0;
    if (post.caption.length > 0) {
        capH = post.expandedCaption ? 74.0 : 38.0;
    }
    CGFloat timeH = 22.0;
    return headerH + mediaH + dotsH + actionsH + capH + timeH + 16.0;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = UIColor.clearColor;
        self.contentView.backgroundColor = UIColor.clearColor;

        _avatarIV = [[UIImageView alloc] init];
        _avatarIV.contentMode = UIViewContentModeScaleAspectFill;
        _avatarIV.clipsToBounds = YES;
        _avatarIV.layer.cornerRadius = 16.0;
        [self.contentView addSubview:_avatarIV];

        _authorLabel = [[UILabel alloc] init];
        _authorLabel.font = [UIFont systemFontOfSize:13.8 weight:UIFontWeightSemibold];
        [self.contentView addSubview:_authorLabel];

        _subtitleLabel = [[UILabel alloc] init];
        _subtitleLabel.font = [UIFont systemFontOfSize:11.8 weight:UIFontWeightRegular];
        [self.contentView addSubview:_subtitleLabel];

        _authorTapBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        [_authorTapBtn addTarget:self action:@selector(handleAuthorTap) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_authorTapBtn];

        _followBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        _followBtn.titleLabel.font = [UIFont systemFontOfSize:13.2 weight:UIFontWeightSemibold];
        _followBtn.layer.cornerRadius = 8.0;
        if (@available(iOS 13.0, *)) {
            _followBtn.layer.cornerCurve = kCACornerCurveContinuous;
        }
        [_followBtn addTarget:self action:@selector(handleFollowTap) forControlEvents:UIControlEventTouchUpInside];
        [DKInstagramLikeAnimation attachLiquidGlassPressMotionToButton:_followBtn];
        [self.contentView addSubview:_followBtn];

        _moreBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_moreBtn setImage:DKInsHomeRenderTemplateIcon(DKInstagramIconKindMore, 21.0) forState:UIControlStateNormal];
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
        _muteBtn.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.62];
        _muteBtn.layer.cornerRadius = 14.0;
        [_muteBtn addTarget:self action:@selector(handleMuteTap) forControlEvents:UIControlEventTouchUpInside];
        [_mediaHostView addSubview:_muteBtn];

        _dotsHost = [[UIView alloc] init];
        _dotsHost.userInteractionEnabled = NO;
        _dotsHost.hidden = YES;
        _dots = [NSMutableArray array];
        [self.contentView addSubview:_dotsHost];

        // 互动行按钮（1:1 复刻 Instagram：四项全部展示计数 + 右侧书签）
        _likeBtn = [self makeIconActionButtonWithKind:DKInstagramIconKindLike iconOut:&_likeIcon action:@selector(handleLikeTap)];
        _likeCountLbl = [self makeCountLabel];
        _commentBtn = [self makeIconActionButtonWithKind:DKInstagramIconKindComment iconOut:&_commentIcon action:@selector(handleCommentTap)];
        _commentCountLbl = [self makeCountLabel];
        _repostBtn = [self makeIconActionButtonWithKind:DKInstagramIconKindRepost iconOut:&_repostIcon action:@selector(handleRepostTap)];
        _repostCountLbl = [self makeCountLabel];
        _shareBtn = [self makeIconActionButtonWithKind:DKInstagramIconKindShare iconOut:&_shareIcon action:@selector(handleShareTap)];
        _shareCountLbl = [self makeCountLabel];
        _saveBtn = [self makeIconActionButtonWithKind:DKInstagramIconKindFavorite iconOut:&_saveIcon action:@selector(handleSaveTap)];

        _captionLabel = [[UILabel alloc] init];
        _captionLabel.numberOfLines = 2;
        _captionLabel.userInteractionEnabled = YES;
        [_captionLabel addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleCaptionTap)]];
        [self.contentView addSubview:_captionLabel];

        _timeLabel = [[UILabel alloc] init];
        _timeLabel.font = [UIFont systemFontOfSize:11.8 weight:UIFontWeightRegular];
        [self.contentView addSubview:_timeLabel];

        _bottomDivider = [[UIView alloc] init];
        _bottomDivider.hidden = YES;
        [self.contentView addSubview:_bottomDivider];
    }
    return self;
}

- (UIButton *)mutePillButton {
    return _muteBtn;
}

- (UIButton *)likeButton {
    return _likeBtn;
}

- (UIButton *)saveButton {
    return _saveBtn;
}

- (void)updateMutedState:(BOOL)muted {
    [_muteBtn setImage:DKInsHomeRenderSpeakerIcon(muted) forState:UIControlStateNormal];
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

    [_likeBtn setImage:DKInsHomeActionIconImage(DKInstagramIconKindLike, _post.liked, 24.0) forState:UIControlStateNormal];
    [_commentBtn setImage:DKInsHomeActionIconImage(DKInstagramIconKindComment, NO, 24.0) forState:UIControlStateNormal];
    [_repostBtn setImage:DKInsHomeActionIconImage(DKInstagramIconKindRepost, _post.reposted, 24.0) forState:UIControlStateNormal];
    [_shareBtn setImage:DKInsHomeActionIconImage(DKInstagramIconKindShare, NO, 24.0) forState:UIControlStateNormal];
    [_saveBtn setImage:DKInsHomeActionIconImage(DKInstagramIconKindFavorite, _post.favorited, 24.0) forState:UIControlStateNormal];
}

- (void)configureWithPost:(DKInsHomePostItem *)post dark:(BOOL)dark muted:(BOOL)muted {
    _post = post;
    _dark = dark;

    UIColor *ink = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.08 alpha:1.0];
    UIColor *subInk = dark ? DKInsDarkSecondaryInk() : [UIColor colorWithWhite:0.44 alpha:1.0];

    _authorLabel.text = post.authorName;
    _authorLabel.textColor = ink;
    _subtitleLabel.text = post.subtitle;
    _subtitleLabel.textColor = subInk;
    _moreBtn.tintColor = ink;

    [_followBtn setTitle:(post.followed ? @"已关注" : @"关注") forState:UIControlStateNormal];
    _followBtn.backgroundColor = dark
        ? DKInsDarkControlColor()
        : [UIColor colorWithRed:240.0 / 255.0 green:242.0 / 255.0 blue:245.0 / 255.0 alpha:1.0];
    [_followBtn setTitleColor:ink forState:UIControlStateNormal];

    _avatarIV.backgroundColor = dark ? DKInsDarkControlColor() : [UIColor colorWithWhite:0.92 alpha:1.0];
    DKInsHomeLoadImage(post.avatarURL, _avatarIV);
    DKInsHomeLoadImage(post.coverURL, _coverIV);

    BOOL hasMultiImages = (post.imageURLs.count > 1);
    _carouselBadge.hidden = (post.imageURLs.count <= 2);
    if (post.imageURLs.count > 2) {
        _carouselBadge.text = [NSString stringWithFormat:@"1/%lu", (unsigned long)post.imageURLs.count];
    }
    _dotsHost.hidden = !hasMultiImages;
    if (hasMultiImages) {
        NSUInteger dotCount = MIN((NSUInteger)5, post.imageURLs.count);
        while (_dots.count < dotCount) {
            UIView *d = [[UIView alloc] init];
            [_dotsHost addSubview:d];
            [_dots addObject:d];
        }
        UIColor *activeBlue = [UIColor colorWithRed:56.0 / 255.0 green:81.0 / 255.0 blue:246.0 / 255.0 alpha:1.0];
        UIColor *inactiveDot = dark ? [UIColor colorWithWhite:0.35 alpha:1.0] : [UIColor colorWithWhite:0.82 alpha:1.0];
        for (NSUInteger i = 0; i < _dots.count; i++) {
            UIView *d = _dots[i];
            d.hidden = (i >= dotCount);
            d.backgroundColor = (i == 0) ? activeBlue : inactiveDot;
        }
    }

    BOOL hasVideo = (post.videoURLs.count > 0);
    _muteBtn.hidden = !hasVideo;
    [self updateMutedState:muted];

    [self applyIconTintForTheme];
    _likeCountLbl.text = DKInsFormatCountString(post.likeCount);
    _likeCountLbl.textColor = ink;
    _commentCountLbl.text = DKInsFormatCountString(post.commentCount);
    _commentCountLbl.textColor = ink;
    _repostCountLbl.text = DKInsFormatCountString(post.repostCount);
    _repostCountLbl.textColor = ink;
    _shareCountLbl.text = DKInsFormatCountString(post.shareCount);
    _shareCountLbl.textColor = ink;

    if (post.caption.length > 0) {
        UIColor *tagBlue = dark
            ? [UIColor colorWithRed:155.0 / 255.0 green:184.0 / 255.0 blue:1.0 alpha:1.0]
            : [UIColor colorWithRed:56.0 / 255.0 green:88.0 / 255.0 blue:152.0 / 255.0 alpha:1.0];
        NSMutableAttributedString *att = [[NSMutableAttributedString alloc] init];
        [att appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@ ", post.authorName]
                                                                    attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:13.8 weight:UIFontWeightSemibold],
            NSForegroundColorAttributeName: ink,
        }]];
        NSMutableAttributedString *bodyAtt = [[NSMutableAttributedString alloc] initWithString:post.caption
                                                                                    attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:13.8 weight:UIFontWeightRegular],
            NSForegroundColorAttributeName: ink,
        }];
        NSArray<NSTextCheckingResult *> *matches = [DKInsHomeTagRegex() matchesInString:post.caption
                                                                                options:0
                                                                                  range:NSMakeRange(0, post.caption.length)];
        for (NSTextCheckingResult *m in matches) {
            [bodyAtt addAttribute:NSForegroundColorAttributeName value:tagBlue range:m.range];
        }
        [att appendAttributedString:bodyAtt];
        _captionLabel.attributedText = att;
        _captionLabel.numberOfLines = post.expandedCaption ? 0 : 2;
        _captionLabel.hidden = NO;
    } else {
        _captionLabel.attributedText = nil;
        _captionLabel.hidden = YES;
    }

    _timeLabel.text = post.timeText;
    _timeLabel.textColor = subInk;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    if (w <= 20.0) return;

    // 1. Header (52pt)
    _avatarIV.frame = CGRectMake(14.0, 10.0, 32.0, 32.0);
    _moreBtn.frame = CGRectMake(w - 42.0, 9.0, 34.0, 34.0);
    CGFloat followW = _post.followed ? 72.0 : 66.0;
    _followBtn.frame = CGRectMake(CGRectGetMinX(_moreBtn.frame) - followW - 8.0, 11.0, followW, 30.0);

    CGFloat textX = CGRectGetMaxX(_avatarIV.frame) + 10.0;
    CGFloat textW = MAX(60.0, CGRectGetMinX(_followBtn.frame) - textX - 8.0);
    _authorLabel.frame = CGRectMake(textX, 9.0, textW, 18.0);
    _subtitleLabel.frame = CGRectMake(textX, 27.0, textW, 15.0);
    _authorTapBtn.frame = CGRectMake(10.0, 4.0, CGRectGetMinX(_followBtn.frame) - 16.0, 44.0);

    // 2. Media Stage
    CGFloat mediaH = [DKInsHomePostCell mediaHeightForPost:_post width:w];
    _mediaHostView.frame = CGRectMake(0.0, 52.0, w, mediaH);
    _coverIV.frame = _mediaHostView.bounds;
    _carouselBadge.frame = CGRectMake(w - 50.0, 12.0, 38.0, 22.0);
    _muteBtn.frame = CGRectMake(w - 40.0, mediaH - 40.0, 28.0, 28.0);

    // 2.5 Optional Carousel Pagination Dots (16pt)
    CGFloat belowMediaY = CGRectGetMaxY(_mediaHostView.frame);
    if (!_dotsHost.isHidden) {
        _dotsHost.frame = CGRectMake(0.0, belowMediaY, w, 16.0);
        NSUInteger visibleDots = MIN((NSUInteger)5, _post.imageURLs.count);
        CGFloat gap = 5.0;
        CGFloat totalDotsW = 6.0 + (visibleDots > 1 ? (visibleDots - 1) * (5.0 + gap) : 0.0);
        CGFloat dx = round((w - totalDotsW) * 0.5);
        for (NSUInteger i = 0; i < visibleDots && i < _dots.count; i++) {
            CGFloat s = (i == 0) ? 6.0 : 5.0;
            UIView *d = _dots[i];
            d.frame = CGRectMake(dx, round((16.0 - s) * 0.5) + 2.0, s, s);
            d.layer.cornerRadius = s * 0.5;
            dx += s + gap;
        }
        belowMediaY += 16.0;
    }

    // 3. Action Bar (44pt)
    CGFloat ay = belowMediaY + 5.0;
    CGFloat x = 10.0;
    _likeBtn.frame = CGRectMake(x, ay, 34.0, 34.0);
    x += 33.0;
    if (_likeCountLbl.text.length > 0) {
        CGFloat lw = ceil([_likeCountLbl sizeThatFits:CGSizeMake(80.0, 34.0)].width);
        _likeCountLbl.frame = CGRectMake(x, ay, lw, 34.0);
        x += lw + 12.0;
    } else {
        _likeCountLbl.frame = CGRectZero;
        x += 6.0;
    }

    _commentBtn.frame = CGRectMake(x, ay, 34.0, 34.0);
    x += 33.0;
    if (_commentCountLbl.text.length > 0) {
        CGFloat cw = ceil([_commentCountLbl sizeThatFits:CGSizeMake(80.0, 34.0)].width);
        _commentCountLbl.frame = CGRectMake(x, ay, cw, 34.0);
        x += cw + 12.0;
    } else {
        _commentCountLbl.frame = CGRectZero;
        x += 6.0;
    }

    _repostBtn.frame = CGRectMake(x, ay, 34.0, 34.0);
    x += 33.0;
    if (_repostCountLbl.text.length > 0) {
        CGFloat rw = ceil([_repostCountLbl sizeThatFits:CGSizeMake(80.0, 34.0)].width);
        _repostCountLbl.frame = CGRectMake(x, ay, rw, 34.0);
        x += rw + 12.0;
    } else {
        _repostCountLbl.frame = CGRectZero;
        x += 6.0;
    }

    _shareBtn.frame = CGRectMake(x, ay, 34.0, 34.0);
    x += 33.0;
    if (_shareCountLbl.text.length > 0) {
        CGFloat sw = ceil([_shareCountLbl sizeThatFits:CGSizeMake(80.0, 34.0)].width);
        _shareCountLbl.frame = CGRectMake(x, ay, sw, 34.0);
    } else {
        _shareCountLbl.frame = CGRectZero;
    }

    _saveBtn.frame = CGRectMake(w - 44.0, ay, 34.0, 34.0);

    // 4. Caption & Timestamp
    CGFloat y = ay + 38.0;
    if (!_captionLabel.isHidden) {
        CGFloat capMaxH = _post.expandedCaption ? 74.0 : 38.0;
        CGSize csz = [_captionLabel sizeThatFits:CGSizeMake(w - 28.0, capMaxH)];
        _captionLabel.frame = CGRectMake(14.0, y, w - 28.0, MIN(capMaxH, ceil(csz.height) + 2.0));
        y = CGRectGetMaxY(_captionLabel.frame) + 5.0;
    }
    _timeLabel.frame = CGRectMake(14.0, y, w - 28.0, 16.0);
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
    UIActivityIndicatorView *_nextPageSpinner;

    id _dataControllers[3];
    NSMutableArray<DKInsHomePostItem *> *_posts;
    NSMutableArray<DKInsHomeStoryItem *> *_stories;
    BOOL _loading;
    BOOL _hasLoadedOnce;
    BOOL _muted;
    NSUInteger _loadTicket;
    AVURLAsset *_loadingAsset;
    UIUserInterfaceStyle _renderedStyle;
    BOOL _renderedNativeDarkPalette;

    // 共享单路行内视频播放器（按需惰性创建 + 异步 AVURLAsset 预载，彻底消除首次进页主线程阻塞卡顿）
    AVPlayer *_sharedPlayer;
    AVPlayerLayer *_sharedPlayerLayer;
    NSString *_playingItemID;
    __weak DKInsHomePostCell *_playingCell;
    id _loopObserver;
    id _filterObserver;
    NSUInteger _startupAutoLoads;
    BOOL _acceptsNativeSeed;
}

// 2.0.7：「首页仅推荐图文作品」。只保留带图集的作品（images 非空），普通视频与直播一律跳过。
static BOOL DKInsHomeImageOnly(void) {
    return DKPrefBool(DKKeyInsHomeFeedImageOnly);
}

static BOOL DKInsHomeAcceptsPost(DKInsHomePostItem *post) {
    if (!post) return NO;
    if (!DKInsHomeImageOnly()) return YES;
    return post.imageURLs.count > 0;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _posts = [NSMutableArray array];
        _stories = [NSMutableArray array];
        _currentSource = DKInsHomeFeedSourceRecommend;
        _acceptsNativeSeed = YES;
        _muted = YES;
        __weak typeof(self) weakFilterSelf = self;
        _filterObserver = [NSNotificationCenter.defaultCenter addObserverForName:@"DKInstagramHomeFeedFilterDidChange"
                                                                          object:nil
                                                                           queue:NSOperationQueue.mainQueue
                                                                      usingBlock:^(__unused NSNotification *note) {
            DKInstagramHomeOverlayView *s = weakFilterSelf;
            if (!s) return;
            [s stopInlinePlayback];
            s->_loadTicket++;
            s->_loading = NO;
            [s->_posts removeAllObjects];
            [s->_tableView reloadData];
            [s loadIfNeededOrRefresh:YES];
        }];

        _tableView = [[UITableView alloc] initWithFrame:self.bounds style:UITableViewStylePlain];
        _tableView.dataSource = self;
        _tableView.delegate = self;
        _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
        _tableView.showsVerticalScrollIndicator = NO;
        _tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        [_tableView registerClass:DKInsHomePostCell.class forCellReuseIdentifier:@"DKInsHomePostCell"];
        _nextPageSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        _nextPageSpinner.frame = CGRectMake(0.0, 0.0, CGRectGetWidth(frame), 44.0);
        _nextPageSpinner.hidesWhenStopped = YES;
        [self addSubview:_tableView];

        _refreshControl = [[UIRefreshControl alloc] init];
        [_refreshControl addTarget:self action:@selector(handlePullRefresh) forControlEvents:UIControlEventValueChanged];
        _tableView.refreshControl = _refreshControl;

        // 顶部随内容滚动的 Header 区域（导航栏 + Stories 大头像，下滑时自然滚出屏幕，绝不悬浮遮挡画面）
        _headerWrapper = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, CGRectGetWidth(frame), 158.0)];

        _navBarView = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, CGRectGetWidth(frame), 44.0)];
        _navBarView.backgroundColor = UIColor.clearColor;
        [_headerWrapper addSubview:_navBarView];

        _plusBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_plusBtn setImage:DKInsHomeRenderPlusIcon() forState:UIControlStateNormal];
        [_plusBtn addTarget:self action:@selector(handlePlusTap) forControlEvents:UIControlEventTouchUpInside];
        [DKInstagramLikeAnimation attachLiquidGlassPressMotionToButton:_plusBtn];
        [_navBarView addSubview:_plusBtn];

        _titleBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_titleBtn addTarget:self action:@selector(handleSourceMenuTap) forControlEvents:UIControlEventTouchUpInside];
        [DKInstagramLikeAnimation attachLiquidGlassPressMotionToButton:_titleBtn];
        [_navBarView addSubview:_titleBtn];

        _notifyBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_notifyBtn setImage:DKInsHomeRenderTemplateIcon(DKInstagramIconKindLike, 24.0) forState:UIControlStateNormal];
        [_notifyBtn addTarget:self action:@selector(handleNotifyTap) forControlEvents:UIControlEventTouchUpInside];
        [DKInstagramLikeAnimation attachLiquidGlassPressMotionToButton:_notifyBtn];
        [_navBarView addSubview:_notifyBtn];

        _notifyDot = [[UIView alloc] init];
        _notifyDot.backgroundColor = [UIColor colorWithRed:1.0 green:48.0 / 255.0 blue:64.0 / 255.0 alpha:1.0];
        _notifyDot.layer.cornerRadius = 4.25;
        _notifyDot.layer.borderWidth = 1.6;
        _notifyDot.userInteractionEnabled = NO;
        _notifyDot.hidden = YES;
        [_notifyBtn addSubview:_notifyDot];

        UICollectionViewFlowLayout *fl = [[UICollectionViewFlowLayout alloc] init];
        fl.scrollDirection = UICollectionViewScrollDirectionHorizontal;
        fl.itemSize = CGSizeMake(88.0, 110.0);
        fl.minimumLineSpacing = 8.0;
        fl.sectionInset = UIEdgeInsetsMake(2.0, 12.0, 4.0, 12.0);
        _storiesView = [[UICollectionView alloc] initWithFrame:CGRectMake(0.0, 44.0, CGRectGetWidth(frame), 114.0) collectionViewLayout:fl];
        _storiesView.backgroundColor = UIColor.clearColor;
        _storiesView.showsHorizontalScrollIndicator = NO;
        _storiesView.dataSource = self;
        _storiesView.delegate = self;
        [_storiesView registerClass:DKInsHomeStoryCell.class forCellWithReuseIdentifier:@"DKInsHomeStoryCell"];
        [_headerWrapper addSubview:_storiesView];

        _storiesSep = [[UIView alloc] init];
        _storiesSep.hidden = YES;
        [_headerWrapper addSubview:_storiesSep];
        _tableView.tableHeaderView = _headerWrapper;

        // 顶部状态栏微柔渐进光学模糊遮罩（1:1 复刻真机 INS 下滑顶部自然过渡，无悬浮按钮/文字与白雾感）
        _topBlurView = [[DKInstagramVariableBlurView alloc] initWithFrame:CGRectZero];
        _topBlurView.direction = DKInstagramBlurDirectionTopToBottom;
        _topBlurView.blurRadius = 11.0;
        _topBlurView.rampSpan = 0.86;
        _topBlurView.curveExponent = 1.50;
        _topBlurView.alpha = 0.0;
        [self addSubview:_topBlurView];

        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        _spinner.hidesWhenStopped = YES;
        [self addSubview:_spinner];

        [self updateNavTitle];
        [self rebuildSelfStory];
        [self refreshAppearanceAndLayout];
    }
    return self;
}

- (void)ensureSharedPlayerIfNeeded {
    if (_sharedPlayer) return;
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
        if (s && s->_sharedPlayer && s->_sharedPlayer.currentItem == note.object && s.feedActive) {
            [s->_sharedPlayer seekToTime:kCMTimeZero];
            [s->_sharedPlayer play];
        }
    }];
}

- (void)dealloc {
    if (_loopObserver) [NSNotificationCenter.defaultCenter removeObserver:_loopObserver];
    if (_filterObserver) [NSNotificationCenter.defaultCenter removeObserver:_filterObserver];
    [_loadingAsset cancelLoading];
    [_sharedPlayer pause];
}

- (BOOL)isDarkMode {
    return DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self refreshAppearanceAndLayout];
}

- (void)awe_themeReload {
    [super awe_themeReload];
    [self refreshAppearanceAndLayout];
}

- (void)updateNavTitle {
    BOOL dark = [self isDarkMode];
    UIColor *ink = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.06 alpha:1.0];
    _titleBtn.tintColor = ink;
    if (_currentSource == DKInsHomeFeedSourceRecommend) {
        // 1:1 复刻新版 Instagram 艺术体字标（无下拉箭头，点击仍可切换推荐/关注/朋友）
        [_titleBtn setAttributedTitle:nil forState:UIControlStateNormal];
        [_titleBtn setImage:[DKInstagramIconView instagramWordmarkImageWithChevron:NO] forState:UIControlStateNormal];
        _titleBtn.imageView.contentMode = UIViewContentModeScaleAspectFit;
    } else {
        [_titleBtn setImage:nil forState:UIControlStateNormal];
        NSString *title = (_currentSource == DKInsHomeFeedSourceFollowing) ? @"已关注 ⌄" : @"朋友 ⌄";
        NSAttributedString *att = [[NSAttributedString alloc] initWithString:title attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:20.0 weight:UIFontWeightBold],
            NSForegroundColorAttributeName: ink,
        }];
        [_titleBtn setAttributedTitle:att forState:UIControlStateNormal];
    }
}

- (void)refreshAppearanceAndLayout {
    UIUserInterfaceStyle style = DKInsPageInterfaceStyle(self);
    BOOL dark = style == UIUserInterfaceStyleDark;
    BOOL nativeDark = dark && DKInsUsesNativeDarkPalette();
    BOOL changed = _renderedStyle != style || _renderedNativeDarkPalette != nativeDark;
    _renderedStyle = style;
    _renderedNativeDarkPalette = nativeDark;
    UIColor *bg = DKInsPageBackground(dark);
    UIColor *ink = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.06 alpha:1.0];
    self.backgroundColor = bg;
    _tableView.backgroundColor = bg;
    _topBlurView.tintColorOverride = bg;
    _topBlurView.tintMaxAlpha = dark ? 0.14 : 0.08;
    _spinner.color = dark ? DKInsDarkSecondaryInk() : UIColor.grayColor;
    _nextPageSpinner.color = _spinner.color;
    _plusBtn.tintColor = ink;
    _notifyBtn.tintColor = ink;
    _notifyDot.layer.borderColor = bg.CGColor;
    _notifyDot.hidden = (DKInsDirectUnreadBadgeValue() == nil);
    if (changed) {
        [self updateNavTitle];
        [self.window.rootViewController setNeedsStatusBarAppearanceUpdate];
        if (self.window && self.feedActive && !self.hidden) DKInstagramDockRefresh();
        for (UICollectionViewCell *cell in _storiesView.visibleCells) {
            NSIndexPath *indexPath = [_storiesView indexPathForCell:cell];
            if (indexPath && (NSUInteger)indexPath.item < _stories.count) {
                [(DKInsHomeStoryCell *)cell configureWithItem:_stories[indexPath.item] dark:dark];
            }
        }
        for (DKInsHomePostCell *cell in _tableView.visibleCells) {
            NSIndexPath *indexPath = [_tableView indexPathForCell:cell];
            if (indexPath && (NSUInteger)indexPath.row < _posts.count) {
                [cell configureWithPost:_posts[indexPath.row] dark:dark muted:_muted];
            }
        }
    }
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
    CGFloat headerH = navH + 114.0;
    CGFloat topInset = topSafe;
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

    if (fabs(CGRectGetWidth(_headerWrapper.frame) - w) > 0.5 ||
        fabs(CGRectGetHeight(_headerWrapper.frame) - headerH) > 0.5) {
        _headerWrapper.frame = CGRectMake(0.0, 0.0, w, headerH);
        _tableView.tableHeaderView = _headerWrapper;
    }
    _navBarView.frame = CGRectMake(0.0, 0.0, w, navH);
    _storiesView.frame = CGRectMake(0.0, navH, w, 114.0);

    _topBlurView.frame = CGRectMake(0.0, 0.0, w, topSafe + 18.0);
    _plusBtn.frame = CGRectMake(10.0, 0.0, 44.0, navH);
    _titleBtn.frame = CGRectMake(64.0, 0.0, w - 128.0, navH);
    CGFloat rightEdge = DKPrefBool(DKKeyDebugInspectorEnabled) ? (w - 98.0) : (w - 54.0);
    _notifyBtn.frame = CGRectMake(rightEdge, 0.0, 44.0, navH);
    _notifyDot.frame = CGRectMake(27.5, 9.5, 8.5, 8.5);
    _spinner.center = CGPointMake(w * 0.5, topSafe + navH + 180.0);
    [self syncTopScrollMask];
}

- (void)syncTopScrollMask {
    CGFloat topSafe = _tableView.contentInset.top;
    CGFloat scrolled = _tableView.contentOffset.y + topSafe;
    CGFloat blurP = fmax(0.0, fmin(1.0, scrolled / 20.0));
    _topBlurView.alpha = blurP * blurP * (3.0 - 2.0 * blurP);
    CGFloat navFade = fmax(0.0, fmin(1.0, scrolled / 28.0));
    _navBarView.alpha = 1.0 - navFade * navFade * (3.0 - 2.0 * navFade);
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

- (void)consumeModels:(NSArray *)models replace:(BOOL)replace limit:(NSUInteger)limit {
    if (![models isKindOfClass:NSArray.class] || models.count == 0) return;
    NSUInteger previousCount = _posts.count;
    NSMutableArray<DKInsHomePostItem *> *posts = replace ? [NSMutableArray array] : _posts;
    NSMutableSet<NSString *> *seen = [NSMutableSet setWithCapacity:posts.count];
    for (DKInsHomePostItem *post in posts) [seen addObject:post.itemID];
    for (id raw in models) {
        id aweme = DKInsHomeSafeVal(raw, @"itemID") ? raw :
            (DKInsHomeSafeVal(raw, @"aweme") ?: DKInsHomeSafeVal(raw, @"awemeModel"));
        id itemID = DKInsHomeSafeVal(aweme, @"itemID");
        if (![itemID isKindOfClass:NSString.class] || [seen containsObject:itemID]) continue;
        DKInsHomePostItem *post = DKInsHomeParseAweme(aweme);
        if (!DKInsHomeAcceptsPost(post)) continue;
        [seen addObject:post.itemID];
        [posts addObject:post];
        if (posts.count >= limit) break;
    }
    if (!posts.count || (!replace && posts.count == previousCount)) return;

    if (replace || previousCount == 0) {
        if (replace) [self stopInlinePlayback];
        _posts = posts;
        [self rebuildSelfStory];
        [_tableView reloadData];
        dispatch_async(dispatch_get_main_queue(), ^{ [self resumeInlinePlaybackIfVisible]; });
    } else {
        NSMutableArray<NSIndexPath *> *inserted = [NSMutableArray array];
        for (NSUInteger row = previousCount; row < posts.count; row++) {
            [inserted addObject:[NSIndexPath indexPathForRow:row inSection:0]];
        }
        [UIView performWithoutAnimation:^{
            [self->_tableView insertRowsAtIndexPaths:inserted withRowAnimation:UITableViewRowAnimationNone];
        }];
        if (previousCount < DKInsHomeStartupRowCount(DKInsHomeImageOnly())) [self rebuildSelfStory];
    }
}

- (void)seedFromLiveFeedModels:(NSArray *)models {
    if (!_acceptsNativeSeed || !_feedActive || _currentSource != DKInsHomeFeedSourceRecommend
        || _posts.count >= DKInsHomeStartupRowCount(DKInsHomeImageOnly())) return;
    [self consumeModels:models replace:NO limit:12];
}

- (void)loadMoreForShortFirstPage {
    BOOL imageOnly = DKInsHomeImageOnly();
    if (!DKInsHomeShouldLoadStartupPage(_feedActive, _loading, imageOnly, _posts.count, _startupAutoLoads)) return;
    _startupAutoLoads++;
    [self loadMoreIfNeeded];
}

- (void)finishLoading {
    _loading = NO;
    [_spinner stopAnimating];
    [_nextPageSpinner stopAnimating];
    if (_tableView.tableFooterView == _nextPageSpinner) _tableView.tableFooterView = nil;
    [_refreshControl endRefreshing];
}

- (void)requestPageFromController:(id)controller selector:(SEL)selector replace:(BOOL)replace {
    if (![controller respondsToSelector:selector]) {
        [self finishLoading];
        return;
    }
    _loading = YES;
    NSUInteger ticket = ++_loadTicket;
    if (_posts.count == 0) {
        [_spinner startAnimating];
    } else if (!_refreshControl.isRefreshing) {
        _tableView.tableFooterView = _nextPageSpinner;
        [_nextPageSpinner startAnimating];
    }

    __weak typeof(self) weakSelf = self;
    void (^done)(NSArray *, NSError *) = ^(NSArray *list, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            DKInstagramHomeOverlayView *s = weakSelf;
            if (!s || s->_loadTicket != ticket) return;
            NSArray *models = list;
            if (![models isKindOfClass:NSArray.class] || models.count == 0) {
                models = DKInsHomeSafeVal(controller, @"filteredDataSource") ?: DKInsHomeSafeVal(controller, @"dataSource");
            } else {
                DKFilterSource source = s->_currentSource == DKInsHomeFeedSourceRecommend ? DKFilterSourceRecommended : DKFilterSourceOther;
                models = DKFilterApplyArray(models, DKFilterCurrentConfig(), source, DKFilterStageAll, NULL);
            }

            [s consumeModels:models replace:replace && !error limit:NSUIntegerMax];
            [s finishLoading];
            if (error) return;
            s->_hasLoadedOnce = YES;
            [s loadMoreForShortFirstPage];
        });
    };

    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, selector, done);
    } @catch (__unused NSException *e) {
        [self finishLoading];
        return;
    }
    // Never use this timeout as the first opportunity to append a batch. It
    // only clears a missing callback, retaining any items already on screen.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DKInstagramHomeOverlayView *s = weakSelf;
        if (!s || s->_loadTicket != ticket || !s->_loading) return;
        NSArray *stored = DKInsHomeSafeVal(controller, @"filteredDataSource") ?: DKInsHomeSafeVal(controller, @"dataSource");
        [s consumeModels:stored replace:NO limit:NSUIntegerMax];
        [s finishLoading];
    });
}

- (void)loadIfNeededOrRefresh:(BOOL)forceRefresh {
    if (_loading) return;
    if (_hasLoadedOnce && !forceRefresh && _posts.count > 0) {
        [self resumeInlinePlaybackIfVisible];
        [self loadMoreForShortFirstPage];
        return;
    }
    if (forceRefresh) {
        _startupAutoLoads = 0;
        _acceptsNativeSeed = NO;
    }

    id dc = [self ensureDataControllerForSource:_currentSource];
    // HotList's initFetch can synchronously block the cold main thread.
    SEL sel = NSSelectorFromString(@"refreshWithCompletion:");
    if (![dc respondsToSelector:sel]) sel = NSSelectorFromString(@"loadMoreWithCompletion:");
    if (![dc respondsToSelector:sel] && _currentSource != DKInsHomeFeedSourceRecommend) {
        sel = NSSelectorFromString(@"initFetchWithCompletion:");
    }
    [self requestPageFromController:dc selector:sel replace:forceRefresh];
}

- (void)loadMoreIfNeeded {
    if (_loading || !_feedActive) return;
    id dc = [self ensureDataControllerForSource:_currentSource];
    [self requestPageFromController:dc selector:NSSelectorFromString(@"loadMoreWithCompletion:") replace:NO];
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
    AVURLAsset *pending = _loadingAsset;
    _loadingAsset = nil;
    [pending cancelLoading];
    [_sharedPlayer pause];
}

- (void)stopInlinePlayback {
    [self pauseInlinePlayback];
    [_sharedPlayerLayer removeFromSuperlayer];
    if (_sharedPlayer.currentItem) [_sharedPlayer replaceCurrentItemWithPlayerItem:nil];
    _playingItemID = nil;
    _playingCell = nil;
}

- (void)resumeInlinePlaybackIfVisible {
    if (!_feedActive || self.isHidden || !self.window || _tableView.dragging || _tableView.decelerating) return;
    [self updateCenteredAutoplay];
}

- (void)prepareInlinePost:(DKInsHomePostItem *)post cell:(DKInsHomePostCell *)cell endpoint:(NSUInteger)endpoint {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:post.videoURLs[endpoint]
                                            options:@{ AVURLAssetPreferPreciseDurationAndTimingKey: @NO }];
    _loadingAsset = asset;
    __weak typeof(self) weakSelf = self;
    __weak DKInsHomePostCell *weakCell = cell;
    [asset loadValuesAsynchronouslyForKeys:@[ @"playable" ] completionHandler:^{
        BOOL playable = [asset statusOfValueForKey:@"playable" error:NULL] == AVKeyValueStatusLoaded && asset.playable;
        dispatch_async(dispatch_get_main_queue(), ^{
            DKInstagramHomeOverlayView *s = weakSelf;
            DKInsHomePostCell *target = weakCell;
            if (!s || s->_loadingAsset != asset) return;
            s->_loadingAsset = nil;
            NSIndexPath *indexPath = target ? [s->_tableView indexPathForCell:target] : nil;
            if (!s.feedActive || s.hidden || !s.window || !indexPath || (NSUInteger)indexPath.row >= s->_posts.count
                || s->_posts[indexPath.row] != post) return;
            if (!playable) {
                if (endpoint + 1 < post.videoURLs.count) [s prepareInlinePost:post cell:target endpoint:endpoint + 1];
                return;
            }

            [s ensureSharedPlayerIfNeeded];
            [s->_sharedPlayer replaceCurrentItemWithPlayerItem:[AVPlayerItem playerItemWithAsset:asset]];
            s->_sharedPlayer.muted = s->_muted;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            s->_sharedPlayerLayer.frame = target.mediaHostView.bounds;
            [target.mediaHostView.layer insertSublayer:s->_sharedPlayerLayer atIndex:1];
            [CATransaction commit];
            [s->_sharedPlayer play];
        });
    }];
}

- (void)updateCenteredAutoplay {
    if (!_feedActive || self.isHidden || !self.window) {
        [self pauseInlinePlayback];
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
        if (!post.videoURLs.count) continue;
        CGFloat dist = fabs(CGRectGetMidY(c.frame) - midY);
        if (dist < bestDist) {
            bestDist = dist;
            bestCell = (DKInsHomePostCell *)c;
            bestPost = post;
        }
    }

    if (!bestCell || !bestPost) {
        [self stopInlinePlayback];
        return;
    }

    if ([_playingItemID isEqualToString:bestPost.itemID] && _playingCell == bestCell) {
        if (_loadingAsset) return;
        if (_sharedPlayer.currentItem && _sharedPlayer.currentItem.status != AVPlayerItemStatusFailed) {
            _sharedPlayer.muted = _muted;
            [_sharedPlayer play];
            return;
        }
    }

    [self stopInlinePlayback];
    _playingItemID = [bestPost.itemID copy];
    _playingCell = bestCell;
    [self prepareInlinePost:bestPost cell:bestCell endpoint:0];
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
            self->_loadTicket++;
            self->_loading = NO;
            self->_hasLoadedOnce = NO;
            [self stopInlinePlayback];
            [self->_posts removeAllObjects];
            [self rebuildSelfStory];
            [self->_tableView reloadData];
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
        UIView *hostView = s.window ?: sc.contentView;
        CGPoint tapPt = [sc.contentView convertPoint:ptInCell toView:hostView];
        CGPoint targetPt = sc.likeButton.superview
            ? [sc.likeButton.superview convertPoint:sc.likeButton.center toView:hostView]
            : CGPointZero;
        if (!item.liked) {
            item.liked = YES;
            item.likeCount += 1;
            DKInsHomeCommitDigg(item, YES);
            [sc configureWithPost:item dark:[s isDarkMode] muted:s ? s->_muted : YES];
        }
        [DKInstagramLikeAnimation playDoubleTapHeartInView:hostView
                                                   atPoint:tapPt
                                               targetPoint:targetPt
                                                    onLand:^{
            DKInsHomePostCell *c2 = weakCell;
            if (c2 && c2.likeButton) {
                [DKInstagramLikeAnimation pulseLandingButtonView:c2.likeButton];
            }
        }];
    };
    cell.onTapLike = ^(DKInsHomePostItem *item) {
        DKInstagramHomeOverlayView *s = weakSelf;
        DKInsHomePostCell *sc = weakCell;
        if (!sc) return;
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        item.liked = !item.liked;
        item.likeCount = MAX(0, item.likeCount + (item.liked ? 1 : -1));
        DKInsHomeCommitDigg(item, item.liked);
        [sc configureWithPost:item dark:[s isDarkMode] muted:s ? s->_muted : YES];
        [DKInstagramLikeAnimation animateLikeButtonView:sc.likeButton
                                                  liked:item.liked
                                             inHostView:(s.window ?: sc.contentView)];
    };
    cell.onTapComment = ^(DKInsHomePostItem *item) {
        [weakSelf pauseInlinePlayback];
        DKInsHomeOpenRouterURL([NSString stringWithFormat:@"snssdk1128://aweme/detail/%@", item.itemID]);
    };
    cell.onTapRepost = ^(DKInsHomePostItem *item) {
        DKInstagramHomeOverlayView *s = weakSelf;
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        item.reposted = !item.reposted;
        item.repostCount = MAX(0, item.repostCount + (item.reposted ? 1 : -1));
        DKInstagramSetLocallyReposted(item.itemID, item.reposted);
        [weakCell configureWithPost:item dark:[s isDarkMode] muted:s ? s->_muted : YES];
        if (s.window) {
            [DKInstagramLikeAnimation showRepostToastInWindow:s.window
                                                     reposted:item.reposted
                                                  bottomInset:0.0
                                                       onUndo:item.reposted ? ^{
                DKInstagramHomeOverlayView *s2 = weakSelf;
                item.reposted = NO;
                item.repostCount = MAX(0, item.repostCount - 1);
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
        DKInsHomePostCell *sc = weakCell;
        if (!sc) return;
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        item.favorited = !item.favorited;
        DKInsHomeCommitCollect(item, item.favorited);
        [sc configureWithPost:item dark:[s isDarkMode] muted:s ? s->_muted : YES];
        [DKInstagramLikeAnimation pulseLandingButtonView:sc.saveButton];
    };
    cell.onTapMute = ^{
        DKInstagramHomeOverlayView *s = weakSelf;
        if (!s) return;
        s->_muted = !s->_muted;
        s->_sharedPlayer.muted = s->_muted;
        for (UITableViewCell *vc in s->_tableView.visibleCells) {
            if ([vc isKindOfClass:DKInsHomePostCell.class]) {
                [(DKInsHomePostCell *)vc updateMutedState:s->_muted];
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

    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!_hasLoadedOnce || !_feedActive || (NSUInteger)indexPath.row + 3 < _posts.count) return;
    NSUInteger ticket = _loadTicket;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_feedActive && self->_loadTicket == ticket && [tableView indexPathForCell:cell]) {
            [self loadMoreIfNeeded];
        }
    });
}

- (void)tableView:(UITableView *)tableView didEndDisplayingCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (cell == _playingCell) {
        [self stopInlinePlayback];
        dispatch_async(dispatch_get_main_queue(), ^{ [self resumeInlinePlaybackIfVisible]; });
    }
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    if (scrollView == _tableView && _loadingAsset) [self pauseInlinePlayback];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView == _tableView) {
        [self syncTopScrollMask];
    }
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    if (scrollView == _tableView) [self resumeInlinePlaybackIfVisible];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if (scrollView == _tableView && !decelerate) [self resumeInlinePlaybackIfVisible];
}

@end
