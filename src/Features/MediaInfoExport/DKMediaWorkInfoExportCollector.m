//
//  DKMediaWorkInfoExportCollector.m
//  只读采集器：复用 DKMediaResolver、DKVideoQualityRuntime、DKOriginalVideoService 与
//  DKSmartFeedFilterModel，严格避免重复实现原画解析或发起额外网络请求。
//

#import "DKMediaWorkInfoExportCollector.h"
#import "DKContentFilter.h"
#import "DKMediaResolver.h"
#import "DKMediaSelect.h"
#import "DKOriginalVideoService.h"
#import "DKSmartFeedFilterModel.h"
#import "DKVideoQualityRuntime.h"
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *DKCollectString(id obj, NSArray<NSString *> *selectors) {
    if (!obj) return nil;
    for (NSString *name in selectors) {
        id v = DKFilterObject(obj, NSSelectorFromString(name));
        if ([v isKindOfClass:NSString.class]) {
            NSString *trimmed = [(NSString *)v stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (trimmed.length) return trimmed;
        } else if ([v isKindOfClass:NSNumber.class]) {
            NSString *s = [(NSNumber *)v stringValue];
            if (s.length) return s;
        }
    }
    return nil;
}

static NSNumber *DKCollectCount(id obj, NSArray<NSString *> *selectors, BOOL positiveOnly) {
    if (!obj) return nil;
    for (NSString *name in selectors) {
        id v = DKFilterObject(obj, NSSelectorFromString(name));
        long long parsed = 0;
        if (DKFilterLikeCount(v, &parsed)) {
            if (positiveOnly && parsed <= 0) continue;
            return @(parsed);
        }
    }
    return nil;
}

static NSNumber *DKCollectCreateTimeSeconds(id aweme) {
    id raw = DKFilterObject(aweme, NSSelectorFromString(@"createTime"));
    if (![raw respondsToSelector:@selector(doubleValue)]) return nil;
    double seconds = [raw doubleValue];
    if (!isfinite(seconds) || seconds <= 0.0) return nil;
    if (seconds > 1e11) seconds /= 1000.0;
    return @((long long)llround(seconds));
}

DKWorkInfoRecord *DKMediaWorkInfoCollectWork(id aweme) {
    if (!aweme || !DKFilterIsClass(aweme, @"AWEAwemeModel")) return nil;
    DKWorkInfoRecord *rec = [DKWorkInfoRecord new];
    rec.awemeID = DKVideoQualityAwemeID(aweme);
    rec.shareURL = DKVideoQualityPublicShareURL(aweme);

    DKSmartFeedWorkSnapshot *snap = DKSmartFeedSnapshotFromAweme(aweme, DKSmartFeedSceneUnknown);
    rec.descriptionText = snap.descriptionText ?: snap.title ?: @"";
    rec.hashtags = snap.hashtags ?: @[];
    rec.authorUID = snap.authorUID;
    rec.authorSecUID = snap.authorSecUID;
    rec.authorNickname = snap.authorNickname;

    id author = DKFilterObject(aweme, NSSelectorFromString(@"author"));
    rec.authorUniqueID = DKCollectString(author, @[@"uniqueID", @"uniqueId", @"shortID", @"shortId"]);

    switch (snap.contentType) {
        case DKSmartFeedContentTypeVideo: rec.workType = @"video"; break;
        case DKSmartFeedContentTypePhoto: rec.workType = @"photo"; break;
        case DKSmartFeedContentTypeLive: rec.workType = @"live"; break;
        case DKSmartFeedContentTypeArticle: rec.workType = @"article"; break;
        case DKSmartFeedContentTypeAd: rec.workType = @"ad"; break;
        case DKSmartFeedContentTypePromotionVideo: rec.workType = @"promotion_video"; break;
        case DKSmartFeedContentTypeEcommerceCard: rec.workType = @"ecommerce_card"; break;
        case DKSmartFeedContentTypeSpecialCard: rec.workType = @"special_card"; break;
        case DKSmartFeedContentTypeMusicCard: rec.workType = @"music_card"; break;
        case DKSmartFeedContentTypeMerchantNote: rec.workType = @"merchant_note"; break;
        default: rec.workType = @"unknown"; break;
    }

    rec.createTimeUnix = DKCollectCreateTimeSeconds(aweme);
    if (snap.hasDurationMs && snap.durationMs > 0) rec.durationMs = @(snap.durationMs);

    id stats = DKFilterObject(aweme, NSSelectorFromString(@"statistics"));
    if (stats) {
        rec.playCount = DKCollectCount(stats, @[@"playCount"], YES);
        rec.diggCount = DKCollectCount(stats, @[@"diggCount"], NO);
        rec.commentCount = DKCollectCount(stats, @[@"commentCount"], NO);
        rec.collectCount = DKCollectCount(stats, @[@"collectCount", @"favoriteCount"], NO);
        rec.shareCount = DKCollectCount(stats, @[@"shareCount", @"forwardCount"], NO);
    }

    id music = DKFilterObject(aweme, NSSelectorFromString(@"music"));
    if (music) {
        rec.musicTitle = DKCollectString(music, @[@"musicName", @"title"]);
        rec.musicAuthor = DKCollectString(music, @[@"authorName", @"author"]);
    }

    id mixInfo = DKFilterObject(aweme, NSSelectorFromString(@"mixInfo"));
    if (mixInfo) {
        rec.mixID = DKCollectString(mixInfo, @[@"mixID", @"mixId"]);
        rec.mixName = DKCollectString(mixInfo, @[@"mixName", @"name"]);
        id statis = DKFilterObject(mixInfo, NSSelectorFromString(@"statis"));
        rec.mixCurrentEpisode = DKCollectCount(statis ?: mixInfo, @[@"currentEpisode"], YES);
        rec.mixTotalEpisode = DKCollectCount(statis ?: mixInfo, @[@"updatedToEpisode", @"totalEpisode", @"episodeCount"], YES);
    }

    return rec;
}

DKMediaInfoRecord *DKMediaWorkInfoCollectMedia(id aweme) {
    if (!aweme || !DKFilterIsClass(aweme, @"AWEAwemeModel")) return nil;
    DKMediaInfoRecord *rec = [DKMediaInfoRecord new];
    rec.awemeID = DKVideoQualityAwemeID(aweme);
    rec.collectedAt = NSDate.date.timeIntervalSince1970;

    // 1. 复用现有 DKResolveAweme + DKSelectNativeQualityCandidates 获取服务端声明层（自动绕过播放画质 Hook）。
    NSDictionary *resolved = DKResolveAweme(aweme);
    NSDictionary *videoDict = [resolved[@"video"] isKindOfClass:NSDictionary.class] ? resolved[@"video"] : nil;
    if ([videoDict[@"vid"] isKindOfClass:NSString.class]) rec.videoID = videoDict[@"vid"];

    NSArray<DKOriginalVideoCandidate *> *nativeCandidates = videoDict ? DKSelectNativeQualityCandidates(videoDict) : @[];
    DKOriginalVideoCandidate *bestNative = nativeCandidates.firstObject;
    if (bestNative) {
        DKVideoQualityProfile *declared = [bestNative.profile copy];
        declared.measured = NO; // 严格标记声明层未实测
        declared.complete = NO;
        // 补齐模型声明时长（如候选未含时长）
        if (declared.duration <= 0.0) {
            DKSmartFeedWorkSnapshot *snap = DKSmartFeedSnapshotFromAweme(aweme, DKSmartFeedSceneUnknown);
            if (snap.hasDurationMs && snap.durationMs > 0) declared.duration = (double)snap.durationMs / 1000.0;
        }
        rec.declaredProfile = declared;
        rec.declaredGearName = bestNative.gearName;
        rec.declaredSourceType = bestNative.separateTracks ? @"native_dash" : @"native";
        rec.declaredContainerFormat = bestNative.separateTracks ? @"dash" : @"mp4";
        if (!rec.videoID.length && bestNative.videoID.length) rec.videoID = bestNative.videoID;
    } else if (videoDict) {
        rec.declaredSourceType = [videoDict[@"dashModelPresent"] boolValue] ? @"native_dash" : @"native";
    }

    // 2. 只读复用已有实际播放器观测缓存（零额外请求）。
    if (rec.awemeID.length) {
        rec.playerObservation = DKVideoQualityLastPlayerObservation(rec.awemeID);
        // 3. 只读复用已有远端轨道实测缓存与完整下载文件实测缓存（严禁为复制触发下载或网络请求）。
        rec.remoteProbedCandidate = [[DKOriginalVideoService shared] cachedCandidateForAwemeID:rec.awemeID];
        rec.completeFileProbe = [[DKOriginalVideoService shared] cachedCompleteFileProbeForAwemeID:rec.awemeID];
    }

    return rec;
}
