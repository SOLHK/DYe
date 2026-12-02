//
//  DKSmartFeedFilterModel.m
//  只读模型字段抽取：严格区分普通商品展示与明确商业推广，缺失字段显式标记未知。
//

#import "DKSmartFeedFilterModel.h"
#import "DKContentFilter.h"
#import "DKVideoQualityRuntime.h"
#import <limits.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *DKModelNonEmptyString(id value) {
    if ([value isKindOfClass:NSString.class]) {
        NSString *trimmed = [(NSString *)value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        return trimmed.length ? trimmed : nil;
    }
    if ([value isKindOfClass:NSNumber.class]) {
        NSString *s = [(NSNumber *)value stringValue];
        return s.length ? s : nil;
    }
    return nil;
}

static id DKModelSafeObject(id obj, NSArray<NSString *> *selectors) {
    if (!obj) return nil;
    for (NSString *name in selectors) {
        id val = DKFilterObject(obj, NSSelectorFromString(name));
        if (val && val != NSNull.null) return val;
    }
    return nil;
}

static BOOL DKModelSafeBool(id obj, NSArray<NSString *> *selectors) {
    if (!obj) return NO;
    for (NSString *name in selectors) {
        if (DKFilterBool(obj, NSSelectorFromString(name))) return YES;
    }
    return NO;
}

static BOOL DKModelSafeLongLong(id obj, NSArray<NSString *> *selectors, long long *outValue) {
    if (!obj) return NO;
    Class cls = object_getClass(obj);
    for (NSString *name in selectors) {
        SEL sel = NSSelectorFromString(name);
        id boxed = DKFilterObject(obj, sel);
        if (boxed && DKFilterLikeCount(boxed, outValue)) return YES;
        if (DKFilterMethod(cls, sel, "q", @[])) {
            @try {
                long long v = ((long long (*)(id, SEL))objc_msgSend)(obj, sel);
                if (outValue) *outValue = v;
                return YES;
            } @catch (__unused NSException *e) {}
        } else if (DKFilterMethod(cls, sel, "Q", @[])) {
            @try {
                unsigned long long v = ((unsigned long long (*)(id, SEL))objc_msgSend)(obj, sel);
                if (v <= (unsigned long long)LLONG_MAX) {
                    if (outValue) *outValue = (long long)v;
                    return YES;
                }
            } @catch (__unused NSException *e) {}
        } else if (DKFilterMethod(cls, sel, "i", @[])) {
            @try {
                int v = ((int (*)(id, SEL))objc_msgSend)(obj, sel);
                if (outValue) *outValue = (long long)v;
                return YES;
            } @catch (__unused NSException *e) {}
        } else if (DKFilterMethod(cls, sel, "d", @[])) {
            @try {
                double v = ((double (*)(id, SEL))objc_msgSend)(obj, sel);
                if (isfinite(v) && v >= 0.0 && v < 9e15) {
                    if (outValue) *outValue = (long long)llround(v);
                    return YES;
                }
            } @catch (__unused NSException *e) {}
        }
    }
    return NO;
}

void DKSmartFeedExtractAuthorIdentity(id aweme,
                                      NSString **uidOut,
                                      NSString **secUIDOut,
                                      NSString **nicknameOut) {
    NSString *uid = nil, *secUID = nil, *nickname = nil;
    id author = DKFilterObject(aweme, NSSelectorFromString(@"author"));
    if (author) {
        uid = DKModelNonEmptyString(DKModelSafeObject(author, @[@"userID", @"uid", @"userId"]));
        secUID = DKModelNonEmptyString(DKModelSafeObject(author, @[@"secUid", @"secUserID", @"sec_uid"]));
        nickname = DKModelNonEmptyString(DKModelSafeObject(author, @[@"nickname", @"nickName"]));
    }
    if (!uid.length) {
        uid = DKModelNonEmptyString(DKModelSafeObject(aweme, @[@"authorUserId", @"authorUserID"]));
    }
    if (uidOut) *uidOut = uid;
    if (secUIDOut) *secUIDOut = secUID;
    if (nicknameOut) *nicknameOut = nickname;
}

static NSArray<NSString *> *DKExtractHashtags(id aweme, NSString *descriptionText) {
    NSMutableArray<NSString *> *tags = [NSMutableArray array];
    void (^appendTag)(NSString *) = ^(NSString *raw) {
        NSString *t = DKModelNonEmptyString(raw);
        if (!t.length) return;
        if ([t hasPrefix:@"#"]) t = [t substringFromIndex:1];
        t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length && ![tags containsObject:t]) [tags addObject:t];
    };

    id textExtra = DKModelSafeObject(aweme, @[@"textExtra", @"textExtras"]);
    if ([textExtra isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)textExtra) {
            appendTag(DKModelSafeObject(item, @[@"hashtagName", @"hashTagName"]));
        }
    }
    id chaList = DKModelSafeObject(aweme, @[@"challengeList", @"chaList"]);
    if ([chaList isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)chaList) {
            appendTag(DKModelSafeObject(item, @[@"challengeName", @"chaName"]));
        }
    }
    // 若模型未提供结构化数组，仅按 # 分段补充（不误造词）。
    if (!tags.count && descriptionText.length) {
        NSUInteger len = descriptionText.length;
        NSUInteger i = 0;
        NSCharacterSet *stops = [NSCharacterSet characterSetWithCharactersInString:@" \t\r\n#@"];
        while (i < len) {
            NSRange hash = [descriptionText rangeOfString:@"#" options:0 range:NSMakeRange(i, len - i)];
            if (hash.location == NSNotFound) break;
            NSUInteger start = hash.location + 1;
            if (start >= len) break;
            NSRange end = [descriptionText rangeOfCharacterFromSet:stops options:0 range:NSMakeRange(start, len - start)];
            NSUInteger endPos = (end.location == NSNotFound) ? len : end.location;
            if (endPos > start) {
                appendTag([descriptionText substringWithRange:NSMakeRange(start, endPos - start)]);
            }
            i = endPos;
        }
    }
    return tags;
}

// 仅在模型具备明确商业推广/电商推广载荷时判定为商业推广视频；普通展示/普通带货描述绝不误判。
static BOOL DKIsCommercialPromotionVideo(id aweme) {
    if (!DKFilterIsClass(aweme, @"AWEAwemeModel")) return NO;
    if (DKModelSafeBool(aweme, @[@"isCommerce", @"isCommerceVideo", @"isDouPlus", @"isStarAtlas", @"isRelieve"])) {
        return YES;
    }
    id starAtlas = DKModelSafeObject(aweme, @[@"starAtlasInfo", @"starAtlasModel"]);
    if (starAtlas) return YES;
    id rawAd = DKModelSafeObject(aweme, @[@"adModel", @"awemeRawAd", @"rawAdData"]);
    if (rawAd) return YES;
    // 明确带商业购物挂车标记（而非普通文案提到商品）。
    if (DKModelSafeBool(aweme, @[@"withFusionShopEntry", @"hasPromotion", @"isProductCard"])
        && DKModelSafeObject(aweme, @[@"simplePromotions", @"promotions", @"goodsInfo", @"promotionOtherInfo"]) != nil) {
        return YES;
    }
    return NO;
}

static DKSmartFeedContentType DKClassifyContentType(id aweme, BOOL isAd, BOOL isCommercial) {
    if (!DKFilterIsClass(aweme, @"AWEAwemeModel")) return DKSmartFeedContentTypeUnknown;
    if (isAd) return DKSmartFeedContentTypeAd;
    if (DKFilterIsLive(aweme)) return DKSmartFeedContentTypeLive;
    if (DKFilterObject(aweme, NSSelectorFromString(@"friendRecommendCard")) != nil) return DKSmartFeedContentTypeFriendRecommend;
    if (DKFilterObject(aweme, NSSelectorFromString(@"musicCard")) != nil) return DKSmartFeedContentTypeMusicCard;
    if (DKFilterIsMerchantNote(aweme)) return DKSmartFeedContentTypeMerchantNote;
    if (DKFilterIsArticle(aweme)) return DKSmartFeedContentTypeArticle;

    DKFilterCardKind cardKind = DKFilterCardOther;
    if (DKFilterSpecialCard(aweme, &cardKind)) {
        return cardKind == DKFilterCardEcommerce ? DKSmartFeedContentTypeEcommerceCard : DKSmartFeedContentTypeSpecialCard;
    }
    if (isCommercial) return DKSmartFeedContentTypePromotionVideo;

    long long awemeType = -1;
    BOOL hasType = DKModelSafeLongLong(aweme, @[@"awemeType"], &awemeType);
    if (hasType && awemeType == 68) return DKSmartFeedContentTypePhoto;
    id albumImages = DKModelSafeObject(aweme, @[@"albumImages"]);
    if ([albumImages isKindOfClass:NSArray.class] && [(NSArray *)albumImages count] > 0) {
        return DKSmartFeedContentTypePhoto;
    }

    // 仅在确认为常见普通视频 awemeType（如 0、4、51、55、58、61 等）或具备视频对象时标为普通视频；未知类型保持 Unknown。
    DKVideoQualityBypassBegin();
    id video = DKFilterObject(aweme, NSSelectorFromString(@"video"));
    DKVideoQualityBypassEnd();
    if (video && (!hasType || awemeType == 0 || awemeType == 4 || awemeType == 51 || awemeType == 55 || awemeType == 58 || awemeType == 61)) {
        return DKSmartFeedContentTypeVideo;
    }
    return DKSmartFeedContentTypeUnknown;
}

DKSmartFeedWorkSnapshot *DKSmartFeedSnapshotFromAweme(id aweme, DKSmartFeedScene scene) {
    if (!aweme || !DKFilterIsClass(aweme, @"AWEAwemeModel")) return nil;
    DKSmartFeedWorkSnapshot *snapshot = [DKSmartFeedWorkSnapshot new];
    snapshot.awemeID = DKVideoQualityAwemeID(aweme);
    snapshot.scene = scene;

    NSString *uid = nil, *secUID = nil, *nickname = nil;
    DKSmartFeedExtractAuthorIdentity(aweme, &uid, &secUID, &nickname);
    snapshot.authorUID = uid;
    snapshot.authorSecUID = secUID;
    snapshot.authorNickname = nickname;

    snapshot.isAd = DKFilterAdModel(aweme) != DKFilterAdNone;
    snapshot.isCommercialPromotion = DKIsCommercialPromotionVideo(aweme);
    snapshot.contentType = DKClassifyContentType(aweme, snapshot.isAd, snapshot.isCommercialPromotion);

    snapshot.title = DKModelNonEmptyString(DKModelSafeObject(aweme, @[@"itemTitle", @"previewTitle", @"title"]));
    snapshot.descriptionText = DKModelNonEmptyString(DKModelSafeObject(aweme, @[@"descriptionString", @"desc"]));
    snapshot.hashtags = DKExtractHashtags(aweme, snapshot.descriptionText);

    id stats = DKFilterObject(aweme, NSSelectorFromString(@"statistics"));
    if (stats) {
        long long digg = 0;
        if (DKFilterLikeCount(DKFilterObject(stats, NSSelectorFromString(@"diggCount")), &digg)) {
            snapshot.hasDiggCount = YES;
            snapshot.diggCount = digg;
        }
        // 抖音多数信息流下发 playCount 为 0 或缺失以隐藏播放量；仅正值视为可信播放量，未知不等于零。
        long long plays = 0;
        if (DKFilterLikeCount(DKFilterObject(stats, NSSelectorFromString(@"playCount")), &plays) && plays > 0) {
            snapshot.hasPlayCount = YES;
            snapshot.playCount = plays;
        }
    }

    // 直播与纯图文不按视频时长过滤。
    if (snapshot.contentType != DKSmartFeedContentTypeLive && snapshot.contentType != DKSmartFeedContentTypePhoto) {
        long long durationMs = 0;
        BOOL hasDur = DKModelSafeLongLong(aweme, @[@"duration"], &durationMs);
        if (!hasDur || durationMs <= 0) {
            DKVideoQualityBypassBegin();
            id video = DKFilterObject(aweme, NSSelectorFromString(@"video"));
            if (video) hasDur = DKModelSafeLongLong(video, @[@"duration"], &durationMs);
            DKVideoQualityBypassEnd();
        }
        if (hasDur && durationMs > 0) {
            // 若个别字段以秒返回（极小值且无毫秒级），保持原样仅接受合理毫秒值；抖音 AWEAwemeModel.duration 规范为毫秒。
            snapshot.hasDurationMs = YES;
            snapshot.durationMs = durationMs;
        }
    }
    return snapshot;
}
