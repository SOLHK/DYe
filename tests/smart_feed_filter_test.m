//
//  smart_feed_filter_test.m
//  智能内容过滤系统（Smart Feed Filter）纯 Foundation 自动化测试。
//

#import <Foundation/Foundation.h>
#import "DKSmartFeedFilter.h"
#import "DKSettingsValue.h"

@interface DKMemorySettingsStore : NSObject <DKSettingsStore>
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *storage;
@end

@implementation DKMemorySettingsStore
- (instancetype)init {
    if ((self = [super init])) _storage = [NSMutableDictionary dictionary];
    return self;
}
- (id)objectForKey:(NSString *)key { return _storage[key]; }
- (void)setObject:(id)value forKey:(NSString *)key {
    if (value) _storage[key] = value;
    else [_storage removeObjectForKey:key];
}
- (void)removeObjectForKey:(NSString *)key { [_storage removeObjectForKey:key]; }
- (NSArray<NSString *> *)dk_keysWithPrefix:(NSString *)prefix {
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (NSString *k in _storage) if ([k hasPrefix:prefix]) [keys addObject:k];
    return keys;
}
@end

static int gFailures = 0;

static void DKAssert(BOOL condition, NSString *label) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", label.UTF8String);
        gFailures++;
    }
}

static DKSmartFeedWorkSnapshot *MakeWork(NSString *awemeID, DKSmartFeedScene scene) {
    DKSmartFeedWorkSnapshot *s = [DKSmartFeedWorkSnapshot new];
    s.awemeID = awemeID;
    s.scene = scene;
    s.contentType = DKSmartFeedContentTypeVideo;
    s.authorUID = @"u_normal";
    s.authorSecUID = @"sec_normal";
    s.authorNickname = @"普通创作者";
    s.title = @"普通标题";
    s.descriptionText = @"普通作品描述";
    s.hashtags = @[@"日常"];
    return s;
}

int main(void) {
    @autoreleasepool {
        DKMemorySettingsStore *store = [DKMemorySettingsStore new];
        DKSmartFeedFilterEngine *engine = [[DKSmartFeedFilterEngine alloc] initWithStore:store];

        // 1. 总开关关闭时必须完全恢复原生行为（即使配置了黑名单/类型/关键词/数据/已看）。
        [store setObject:@NO forKey:DKSmartFeedEnabledKey];
        [store setObject:@YES forKey:DKSmartFeedFilterAdKey];
        [engine addBlacklistUID:@"u_bad" nickname:@"坏作者"];
        DKSmartFeedWorkSnapshot *adWork = MakeWork(@"7001", DKSmartFeedSceneRecommend);
        adWork.authorUID = @"u_bad";
        adWork.isAd = YES;
        adWork.contentType = DKSmartFeedContentTypeAd;
        DKSmartFeedDecision *d = [engine evaluateSnapshot:adWork now:1000.0];
        DKAssert(!d.filtered, @"Master OFF restores native behavior even for blacklisted ad");

        // 2. 开启总开关 + 诊断，验证作者白名单最高优先级（覆盖黑名单、广告、内容类型、关键词、数据、已观看）。
        [store setObject:@YES forKey:DKSmartFeedEnabledKey];
        [store setObject:@YES forKey:DKSmartFeedDiagnosticsEnabledKey];
        [store setObject:@YES forKey:DKSmartFeedWatchedEnabledKey];
        [store setObject:@(10000) forKey:DKSmartFeedMinLikesKey];
        [engine addWhitelistUID:@"u_vip" nickname:@"白名单作者"];
        [engine addBlacklistUID:@"u_vip" nickname:@"同时在黑名单"];
        [engine.watchedStore markWatchedAwemeID:@"7002" now:1000.0];
        [engine invalidateConfiguration];

        DKSmartFeedWorkSnapshot *vipAd = MakeWork(@"7002", DKSmartFeedSceneRecommend);
        vipAd.authorUID = @"u_vip";
        vipAd.isAd = YES;
        vipAd.contentType = DKSmartFeedContentTypeAd;
        vipAd.hasDiggCount = YES;
        vipAd.diggCount = 1;
        d = [engine evaluateSnapshot:vipAd now:1001.0];
        DKAssert(!d.filtered && d.whitelisted && [d.ruleID isEqualToString:@"author.whitelist"],
                 @"Whitelist overrides blacklist, ad, low likes, and watched");

        // 3. 作者黑名单严格按稳定 UID / secUID 匹配，同名昵称绝不误杀。
        [store setObject:@NO forKey:DKSmartFeedWatchedEnabledKey];
        [store removeObjectForKey:DKSmartFeedMinLikesKey];
        [engine invalidateConfiguration];

        DKSmartFeedWorkSnapshot *blHit = MakeWork(@"7003", DKSmartFeedSceneRecommend);
        blHit.authorUID = @"u_bad";
        blHit.authorNickname = @"完全不同的昵称";
        d = [engine evaluateSnapshot:blHit now:1002.0];
        DKAssert(d.filtered && [d.ruleID isEqualToString:@"author.blacklist"], @"Blacklist matches by stable UID");

        DKSmartFeedWorkSnapshot *sameNickDifferentUID = MakeWork(@"7004", DKSmartFeedSceneRecommend);
        sameNickDifferentUID.authorUID = @"u_innocent";
        sameNickDifferentUID.authorSecUID = @"sec_innocent";
        sameNickDifferentUID.authorNickname = @"坏作者";
        d = [engine evaluateSnapshot:sameNickDifferentUID now:1003.0];
        DKAssert(!d.filtered, @"Nickname collision with different UID must NOT trigger blacklist");

        // 4. 内容类型过滤：明确商业推广 vs 普通商品展示，未知类型默认保留。
        [store setObject:@YES forKey:DKSmartFeedFilterPromotionVideoKey];
        [store setObject:@YES forKey:DKSmartFeedFilterLiveKey];
        [store setObject:@YES forKey:DKSmartFeedFilterPhotoKey];
        [engine invalidateConfiguration];

        DKSmartFeedWorkSnapshot *promo = MakeWork(@"7005", DKSmartFeedSceneRecommend);
        promo.isCommercialPromotion = YES;
        promo.contentType = DKSmartFeedContentTypePromotionVideo;
        d = [engine evaluateSnapshot:promo now:1004.0];
        DKAssert(d.filtered && [d.ruleID isEqualToString:@"type.promotion_video"], @"Commercial promotion video filtered");

        DKSmartFeedWorkSnapshot *plainProductShowcase = MakeWork(@"7006", DKSmartFeedSceneRecommend);
        plainProductShowcase.isCommercialPromotion = NO;
        plainProductShowcase.contentType = DKSmartFeedContentTypeVideo;
        plainProductShowcase.descriptionText = @"开箱分享我买的新键盘";
        d = [engine evaluateSnapshot:plainProductShowcase now:1005.0];
        DKAssert(!d.filtered, @"Ordinary product showcase video must NOT be misclassified as commercial promotion");

        DKSmartFeedWorkSnapshot *unknownType = MakeWork(@"7007", DKSmartFeedSceneRecommend);
        unknownType.contentType = DKSmartFeedContentTypeUnknown;
        d = [engine evaluateSnapshot:unknownType now:1006.0];
        DKAssert(!d.filtered, @"Unknown content type must be preserved by default");

        // 5. 关键词规则：ANY / ALL / EXCLUDE（中英文数字、大小写无关、单规则排除词、停用不生效）。
        DKSmartFeedKeywordRule *anyRule = [DKSmartFeedKeywordRule new];
        anyRule.ruleID = @"r_any";
        anyRule.name = @"营销词";
        anyRule.enabled = YES;
        anyRule.matchMode = DKSmartFeedKeywordMatchAny;
        anyRule.targetMask = DKSmartFeedKeywordTargetAll;
        anyRule.keywords = @[@"PromoCode", @"福利2026"];
        anyRule.excludeKeywords = @[@"测评"];
        DKAssert([engine saveKeywordRule:anyRule], @"Save ANY keyword rule");

        DKSmartFeedKeywordRule *allRule = [DKSmartFeedKeywordRule new];
        allRule.ruleID = @"r_all";
        allRule.name = @"组合词";
        allRule.enabled = YES;
        allRule.matchMode = DKSmartFeedKeywordMatchAll;
        allRule.targetMask = DKSmartFeedKeywordTargetTitle | DKSmartFeedKeywordTargetHashtags;
        allRule.keywords = @[@"AI", @"课"];
        DKAssert([engine saveKeywordRule:allRule], @"Save ALL keyword rule");

        DKSmartFeedKeywordRule *exRule = [DKSmartFeedKeywordRule new];
        exRule.ruleID = @"r_ex";
        exRule.name = @"官方豁免";
        exRule.enabled = YES;
        exRule.matchMode = DKSmartFeedKeywordMatchExclude;
        exRule.targetMask = DKSmartFeedKeywordTargetAll;
        exRule.keywords = @[@"官方公告"];
        DKAssert([engine saveKeywordRule:exRule], @"Save EXCLUDE keyword rule");

        DKSmartFeedWorkSnapshot *kwHit = MakeWork(@"7008", DKSmartFeedSceneRecommend);
        kwHit.descriptionText = @"限时领取 promocode 优惠";
        d = [engine evaluateSnapshot:kwHit now:1007.0];
        DKAssert(d.filtered && [d.ruleID isEqualToString:@"keyword.r_any"], @"Case-insensitive ANY keyword hit");

        DKSmartFeedWorkSnapshot *kwPerRuleEx = MakeWork(@"7009", DKSmartFeedSceneRecommend);
        kwPerRuleEx.descriptionText = @"真实测评 promocode 到底值不值";
        d = [engine evaluateSnapshot:kwPerRuleEx now:1008.0];
        DKAssert(!d.filtered, @"Per-rule excludeKeyword suppresses ANY rule");

        DKSmartFeedWorkSnapshot *kwAllMiss = MakeWork(@"7010", DKSmartFeedSceneRecommend);
        kwAllMiss.title = @"ai 新闻";
        kwAllMiss.descriptionText = @"这里有课程但不在标题和话题里";
        d = [engine evaluateSnapshot:kwAllMiss now:1009.0];
        DKAssert(!d.filtered, @"ALL rule requires all keywords within targetMask");

        DKSmartFeedWorkSnapshot *kwAllHit = MakeWork(@"7011", DKSmartFeedSceneRecommend);
        kwAllHit.title = @"ai 入门";
        kwAllHit.hashtags = @[@"免费课"];
        d = [engine evaluateSnapshot:kwAllHit now:1010.0];
        DKAssert(d.filtered && [d.ruleID isEqualToString:@"keyword.r_all"], @"ALL rule hits across title + hashtags");

        DKSmartFeedWorkSnapshot *kwGlobalEx = MakeWork(@"7012", DKSmartFeedSceneRecommend);
        kwGlobalEx.title = @"官方公告：ai 免费课";
        d = [engine evaluateSnapshot:kwGlobalEx now:1011.0];
        DKAssert(!d.filtered, @"Global EXCLUDE rule exempts work from ALL/ANY keyword rules");

        // 停用规则不再命中
        anyRule.enabled = NO;
        [engine saveKeywordRule:anyRule];
        d = [engine evaluateSnapshot:kwHit now:1012.0];
        DKAssert(!d.filtered, @"Disabled keyword rule no longer filters");

        // 6. 数据规则：严格验证「未知不等于零」。
        [store setObject:@(1000) forKey:DKSmartFeedMinPlaysKey];
        [store setObject:@(50000) forKey:DKSmartFeedMaxPlaysKey];
        [store setObject:@(100) forKey:DKSmartFeedMinLikesKey];
        [store setObject:@(10000) forKey:DKSmartFeedMaxLikesKey];
        [store setObject:@(10) forKey:DKSmartFeedMinDurationSecKey];
        [store setObject:@(60) forKey:DKSmartFeedMaxDurationSecKey];
        [engine invalidateConfiguration];

        DKSmartFeedWorkSnapshot *unknownStats = MakeWork(@"7013", DKSmartFeedSceneRecommend);
        unknownStats.hasPlayCount = NO; unknownStats.playCount = 0;
        unknownStats.hasDiggCount = NO; unknownStats.diggCount = 0;
        unknownStats.hasDurationMs = NO; unknownStats.durationMs = 0;
        d = [engine evaluateSnapshot:unknownStats now:1013.0];
        DKAssert(!d.filtered, @"Missing playCount/diggCount/durationMs MUST NOT trigger data rules (unknown != 0)");

        DKSmartFeedWorkSnapshot *lowPlays = MakeWork(@"7014", DKSmartFeedSceneRecommend);
        lowPlays.hasPlayCount = YES; lowPlays.playCount = 500;
        d = [engine evaluateSnapshot:lowPlays now:1014.0];
        DKAssert(d.filtered && [d.ruleID isEqualToString:@"data.min_plays"], @"Known playCount below minPlays triggers");

        DKSmartFeedWorkSnapshot *tooLong = MakeWork(@"7015", DKSmartFeedSceneRecommend);
        tooLong.hasDurationMs = YES; tooLong.durationMs = 95000;
        d = [engine evaluateSnapshot:tooLong now:1015.0];
        DKAssert(d.filtered && [d.ruleID isEqualToString:@"data.max_duration"], @"Known duration above maxDuration triggers");

        DKSmartFeedWorkSnapshot *inRange = MakeWork(@"7016", DKSmartFeedSceneRecommend);
        inRange.hasPlayCount = YES; inRange.playCount = 5000;
        inRange.hasDiggCount = YES; inRange.diggCount = 500;
        inRange.hasDurationMs = YES; inRange.durationMs = 30000;
        d = [engine evaluateSnapshot:inRange now:1016.0];
        DKAssert(!d.filtered, @"Work within all data thresholds passes");

        // 7. 分场景独立生效与缓存失效。
        DKSmartFeedWorkSnapshot *followingLow = MakeWork(@"7017", DKSmartFeedSceneFollowing);
        followingLow.hasDiggCount = YES; followingLow.diggCount = 5;
        d = [engine evaluateSnapshot:followingLow now:1017.0];
        DKAssert(!d.filtered, @"Following scene disabled by default preserves work");

        NSUInteger vBefore = engine.configVersion;
        [store setObject:@YES forKey:DKSmartFeedSceneEnabledKey(DKSmartFeedSceneFollowing)];
        [engine invalidateConfiguration];
        DKAssert(engine.configVersion == vBefore + 1, @"invalidateConfiguration increments configVersion");
        d = [engine evaluateSnapshot:followingLow now:1018.0];
        DKAssert(d.filtered && d.scene == DKSmartFeedSceneFollowing, @"Enabling Following scene immediately filters");

        // 8. 已观看记录：观看比例、完播、容量上限淘汰、TTL 过期与清除。
        [store setObject:@YES forKey:DKSmartFeedWatchedEnabledKey];
        [store setObject:@(80) forKey:DKSmartFeedWatchedRatioPercentKey];
        [store setObject:@(100) forKey:DKSmartFeedWatchedCapacityKey];
        [store setObject:@(7) forKey:DKSmartFeedWatchedRetentionDaysKey];
        [engine invalidateConfiguration];
        [engine.watchedStore clearAll];

        [engine observePlaybackAwemeID:@"w_partial" elapsedSeconds:6.0 totalSeconds:10.0 completed:NO now:2000.0];
        DKAssert(![engine.watchedStore isWatchedAwemeID:@"w_partial" now:2001.0], @"60% below 80% ratio does not mark watched");
        [engine observePlaybackAwemeID:@"w_partial" elapsedSeconds:8.2 totalSeconds:10.0 completed:NO now:2002.0];
        DKAssert([engine.watchedStore isWatchedAwemeID:@"w_partial" now:2003.0], @"82% meets 80% ratio marks watched");
        [engine observePlaybackAwemeID:@"w_done" elapsedSeconds:0 totalSeconds:0 completed:YES now:2004.0];
        DKAssert([engine.watchedStore isWatchedAwemeID:@"w_done" now:2005.0], @"Completion marks watched");

        DKSmartFeedWorkSnapshot *seenWork = MakeWork(@"w_done", DKSmartFeedSceneRecommend);
        d = [engine evaluateSnapshot:seenWork now:2006.0];
        DKAssert(d.filtered && [d.ruleID isEqualToString:@"watched.seen"], @"Watched work filtered by aweme_id");

        // 容量上限 100 淘汰测试
        [engine.watchedStore clearAll];
        for (NSInteger i = 0; i < 125; i++) {
            [engine.watchedStore markWatchedAwemeID:[NSString stringWithFormat:@"cap_%ld", (long)i] now:5000.0 + i * 20.0];
        }
        DKAssert(engine.watchedStore.count == 100, @"Watched store enforces 100-item capacity cap");
        DKAssert(![engine.watchedStore isWatchedAwemeID:@"cap_0" now:9000.0], @"Oldest watched item evicted");
        DKAssert([engine.watchedStore isWatchedAwemeID:@"cap_124" now:9000.0], @"Newest watched item retained");

        // 7 天 TTL 过期测试
        NSTimeInterval eightDaysLater = 5000.0 + 124 * 20.0 + 8.0 * 86400.0;
        [engine.watchedStore pruneExpiredWithNow:eightDaysLater];
        DKAssert(engine.watchedStore.count == 0, @"Expired watched items pruned after retentionDays");

        // 9. 诊断日志与备份值规范化测试。
        DKAssert(engine.recentDiagnostics.count > 0, @"Local diagnostics captured hits when enabled");
        for (DKSettingsValue *val in DKSmartFeedBackupValues()) {
            id current = [val currentValueInStore:store];
            NSString *reason = nil;
            id normalized = [val normalize:current reason:&reason];
            DKAssert(normalized != nil, [NSString stringWithFormat:@"Backup value %@ normalizes cleanly (%@)", val.key, reason ?: @"ok"]);
        }

        [engine resetAllSettings];
        DKAssert(!engine.isEnabled && engine.whitelistAuthors.count == 0 && engine.keywordRules.count == 0,
                 @"resetAllSettings clears all smart feed rules and disables master switch");

        if (gFailures > 0) {
            fprintf(stderr, "FAILED smart_feed_filter_test with %d error(s)\n", gFailures);
            return 1;
        }
        printf("PASS smart_feed_filter_test\n");
        return 0;
    }
}
