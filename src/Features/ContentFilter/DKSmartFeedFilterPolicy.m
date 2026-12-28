//
//  DKSmartFeedFilterPolicy.m
//  智能内容过滤纯规则引擎、缓存、已观看记录与本地诊断（纯 Foundation，无 UIKit 依赖）。
//

#import "DKSmartFeedFilter.h"
#import <limits.h>
#import <math.h>
#import <os/lock.h>

NSString *const DKSmartFeedSettingsKey = @"DYKillerSmartFeedFilterSettings";
NSString *const DKSmartFeedEnabledKey = @"DYKillerSmartFeed.enabled";
NSString *const DKSmartFeedExecutionModeKey = @"DYKillerSmartFeed.executionMode";
NSString *const DKSmartFeedMaxConsecutiveSkipsKey = @"DYKillerSmartFeed.maxConsecutiveSkips";
NSString *const DKSmartFeedDiagnosticsEnabledKey = @"DYKillerSmartFeed.diagnosticsEnabled";

NSString *const DKSmartFeedFilterVideoKey = @"DYKillerSmartFeed.type.video";
NSString *const DKSmartFeedFilterPhotoKey = @"DYKillerSmartFeed.type.photo";
NSString *const DKSmartFeedFilterLiveKey = @"DYKillerSmartFeed.type.live";
NSString *const DKSmartFeedFilterAdKey = @"DYKillerSmartFeed.type.ad";
NSString *const DKSmartFeedFilterPromotionVideoKey = @"DYKillerSmartFeed.type.promotionVideo";
NSString *const DKSmartFeedFilterEcommerceCardKey = @"DYKillerSmartFeed.type.ecommerceCard";
NSString *const DKSmartFeedFilterSpecialCardKey = @"DYKillerSmartFeed.type.specialCard";
NSString *const DKSmartFeedFilterMusicCardKey = @"DYKillerSmartFeed.type.musicCard";
NSString *const DKSmartFeedFilterArticleKey = @"DYKillerSmartFeed.type.article";
NSString *const DKSmartFeedFilterMerchantNoteKey = @"DYKillerSmartFeed.type.merchantNote";
NSString *const DKSmartFeedFilterFriendRecommendKey = @"DYKillerSmartFeed.type.friendRecommend";

NSString *const DKSmartFeedWhitelistPrefix = @"DYKillerSmartFeed.whitelist.";
NSString *const DKSmartFeedBlacklistPrefix = @"DYKillerSmartFeed.blacklist.";
NSString *const DKSmartFeedKeywordRulePrefix = @"DYKillerSmartFeed.keyword.";

NSString *const DKSmartFeedMinPlaysKey = @"DYKillerSmartFeed.data.minPlays";
NSString *const DKSmartFeedMaxPlaysKey = @"DYKillerSmartFeed.data.maxPlays";
NSString *const DKSmartFeedMinLikesKey = @"DYKillerSmartFeed.data.minLikes";
NSString *const DKSmartFeedMaxLikesKey = @"DYKillerSmartFeed.data.maxLikes";
NSString *const DKSmartFeedMinDurationSecKey = @"DYKillerSmartFeed.data.minDurationSec";
NSString *const DKSmartFeedMaxDurationSecKey = @"DYKillerSmartFeed.data.maxDurationSec";

NSString *const DKSmartFeedWatchedEnabledKey = @"DYKillerSmartFeed.watched.enabled";
NSString *const DKSmartFeedWatchedRatioPercentKey = @"DYKillerSmartFeed.watched.ratioPercent";
NSString *const DKSmartFeedWatchedCapacityKey = @"DYKillerSmartFeed.watched.capacity";
NSString *const DKSmartFeedWatchedRetentionDaysKey = @"DYKillerSmartFeed.watched.retentionDays";
NSString *const DKSmartFeedWatchedStorageKey = @"DYKillerSmartFeed.watched.records";

NSString *const DKSmartFeedSceneEnabledPrefix = @"DYKillerSmartFeed.scene.";

static NSString *const kDKSmartFeedSchemaKey = @"DYKillerSmartFeed.schemaVersion";
static const NSInteger kDKSmartFeedSchemaVersion = 1;
static const NSUInteger kDKSmartFeedDecisionCacheLimit = 512;
static const NSUInteger kDKSmartFeedDiagnosticLimit = 200;

static NSString *DKTrimmedSingleLine(NSString *text) {
    if (![text isKindOfClass:NSString.class]) return @"";
    NSString *clean = [text stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
    clean = [clean stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    return [clean stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static BOOL DKValidStoreID(NSString *identifier) {
    if (![identifier isKindOfClass:NSString.class] || !identifier.length || identifier.length > 128) return NO;
    static NSCharacterSet *invalid;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableCharacterSet *set = [NSCharacterSet.controlCharacterSet mutableCopy];
        [set formUnionWithCharacterSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        invalid = [set copy];
    });
    return [identifier rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

static long long DKReadLongLong(id<DKSettingsStore> store, NSString *key, long long fallback) {
    id raw = [store objectForKey:key];
    if ([raw isKindOfClass:NSNumber.class]) return [raw longLongValue];
    if ([raw isKindOfClass:NSString.class]) {
        NSString *trimmed = [(NSString *)raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!trimmed.length) return fallback;
        NSScanner *scanner = [NSScanner scannerWithString:trimmed];
        long long parsed = 0;
        if ([scanner scanLongLong:&parsed] && scanner.isAtEnd) return parsed;
    }
    return fallback;
}

static BOOL DKReadBool(id<DKSettingsStore> store, NSString *key, BOOL fallback) {
    id raw = [store objectForKey:key];
    if (!raw || raw == NSNull.null) return fallback;
    if ([raw respondsToSelector:@selector(boolValue)]) return [raw boolValue];
    return fallback;
}

NSString *DKSmartFeedSceneEnabledKey(DKSmartFeedScene scene) {
    return [DKSmartFeedSceneEnabledPrefix stringByAppendingString:DKSmartFeedSceneID(scene)];
}

NSString *DKSmartFeedContentTypeTitle(DKSmartFeedContentType type) {
    switch (type) {
        case DKSmartFeedContentTypeVideo: return @"普通视频";
        case DKSmartFeedContentTypePhoto: return @"图文作品";
        case DKSmartFeedContentTypeLive: return @"直播与直播预览";
        case DKSmartFeedContentTypeAd: return @"广告卡片与广告视频";
        case DKSmartFeedContentTypePromotionVideo: return @"商业推广视频";
        case DKSmartFeedContentTypeEcommerceCard: return @"商品推广卡片";
        case DKSmartFeedContentTypeSpecialCard: return @"特殊卡片";
        case DKSmartFeedContentTypeMusicCard: return @"音乐卡片";
        case DKSmartFeedContentTypeArticle: return @"文章作品";
        case DKSmartFeedContentTypeMerchantNote: return @"商家笔记";
        case DKSmartFeedContentTypeFriendRecommend: return @"朋友推荐卡片";
        default: return @"未知类型";
    }
}

NSArray<DKSettingsValue *> *DKSmartFeedBackupValues(void) {
    return @[
        [DKSettingsValue integerWithKey:kDKSmartFeedSchemaKey minimum:kDKSmartFeedSchemaVersion maximum:kDKSmartFeedSchemaVersion],
        [DKSettingsValue boolWithKey:DKSmartFeedEnabledKey],
        [DKSettingsValue integerWithKey:DKSmartFeedExecutionModeKey minimum:0 maximum:1],
        [DKSettingsValue integerWithKey:DKSmartFeedMaxConsecutiveSkipsKey minimum:1 maximum:20],
        [DKSettingsValue boolWithKey:DKSmartFeedDiagnosticsEnabledKey],
        [DKSettingsValue boolWithKey:DKSmartFeedFilterVideoKey],
        [DKSettingsValue boolWithKey:DKSmartFeedFilterPhotoKey],
        [DKSettingsValue boolWithKey:DKSmartFeedFilterLiveKey],
        [DKSettingsValue boolWithKey:DKSmartFeedFilterAdKey],
        [DKSettingsValue boolWithKey:DKSmartFeedFilterPromotionVideoKey],
        [DKSettingsValue boolWithKey:DKSmartFeedFilterEcommerceCardKey],
        [DKSettingsValue boolWithKey:DKSmartFeedFilterSpecialCardKey],
        [DKSettingsValue boolWithKey:DKSmartFeedFilterMusicCardKey],
        [DKSettingsValue boolWithKey:DKSmartFeedFilterArticleKey],
        [DKSettingsValue boolWithKey:DKSmartFeedFilterMerchantNoteKey],
        [DKSettingsValue boolWithKey:DKSmartFeedFilterFriendRecommendKey],
        [DKSettingsValue integerWithKey:DKSmartFeedMinPlaysKey minimum:0 maximum:LLONG_MAX],
        [DKSettingsValue integerWithKey:DKSmartFeedMaxPlaysKey minimum:0 maximum:LLONG_MAX],
        [DKSettingsValue integerWithKey:DKSmartFeedMinLikesKey minimum:0 maximum:LLONG_MAX],
        [DKSettingsValue integerWithKey:DKSmartFeedMaxLikesKey minimum:0 maximum:LLONG_MAX],
        [DKSettingsValue integerWithKey:DKSmartFeedMinDurationSecKey minimum:0 maximum:86400],
        [DKSettingsValue integerWithKey:DKSmartFeedMaxDurationSecKey minimum:0 maximum:86400],
        [DKSettingsValue boolWithKey:DKSmartFeedWatchedEnabledKey],
        [DKSettingsValue integerWithKey:DKSmartFeedWatchedRatioPercentKey minimum:10 maximum:100],
        [DKSettingsValue integerWithKey:DKSmartFeedWatchedCapacityKey minimum:100 maximum:10000],
        [DKSettingsValue integerWithKey:DKSmartFeedWatchedRetentionDaysKey minimum:0 maximum:365],
        [DKSettingsValue integerMapWithPrefix:DKSmartFeedSceneEnabledPrefix minimum:0 maximum:1],
        [DKSettingsValue stringMapWithPrefix:DKSmartFeedWhitelistPrefix maxWidth:160],
        [DKSettingsValue stringMapWithPrefix:DKSmartFeedBlacklistPrefix maxWidth:160],
        [DKSettingsValue stringMapWithPrefix:DKSmartFeedKeywordRulePrefix maxWidth:1024],
    ];
}

#pragma mark - 关键词规则模型

@implementation DKSmartFeedKeywordRule

- (instancetype)init {
    if ((self = [super init])) {
        _ruleID = @"";
        _name = @"";
        _enabled = YES;
        _matchMode = DKSmartFeedKeywordMatchAny;
        _targetMask = DKSmartFeedKeywordTargetAll;
        _keywords = @[];
        _excludeKeywords = @[];
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    DKSmartFeedKeywordRule *copy = [[[self class] allocWithZone:zone] init];
    copy.ruleID = self.ruleID;
    copy.name = self.name;
    copy.enabled = self.enabled;
    copy.matchMode = self.matchMode;
    copy.targetMask = self.targetMask;
    copy.keywords = [self.keywords copy];
    copy.excludeKeywords = [self.excludeKeywords copy];
    return copy;
}

static NSArray<NSString *> *DKCleanKeywords(NSArray *raw) {
    if (![raw isKindOfClass:NSArray.class]) return @[];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (id item in raw) {
        if (![item isKindOfClass:NSString.class]) continue;
        NSString *clean = DKTrimmedSingleLine(item);
        if (clean.length && ![out containsObject:clean]) [out addObject:clean];
    }
    return out;
}

- (NSString *)serializedString {
    NSDictionary *payload = @{
        @"n": DKTrimmedSingleLine(self.name ?: @""),
        @"e": @(self.enabled ? 1 : 0),
        @"m": @(self.matchMode),
        @"t": @(self.targetMask ? self.targetMask : DKSmartFeedKeywordTargetAll),
        @"k": DKCleanKeywords(self.keywords),
        @"x": DKCleanKeywords(self.excludeKeywords),
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingSortedKeys error:NULL];
    if (!data) return @"";
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return DKTrimmedSingleLine(json ?: @"");
}

+ (instancetype)ruleFromSerializedString:(NSString *)raw ruleID:(NSString *)ruleID {
    if (![raw isKindOfClass:NSString.class] || !raw.length || !DKValidStoreID(ruleID)) return nil;
    NSData *data = [raw dataUsingEncoding:NSUTF8StringEncoding];
    id obj = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![obj isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *dict = obj;
    DKSmartFeedKeywordRule *rule = [DKSmartFeedKeywordRule new];
    rule.ruleID = ruleID;
    rule.name = [dict[@"n"] isKindOfClass:NSString.class] ? dict[@"n"] : ruleID;
    rule.enabled = dict[@"e"] ? [dict[@"e"] boolValue] : YES;
    NSInteger mode = [dict[@"m"] respondsToSelector:@selector(integerValue)] ? [dict[@"m"] integerValue] : 0;
    if (mode < DKSmartFeedKeywordMatchAny || mode > DKSmartFeedKeywordMatchExclude) mode = DKSmartFeedKeywordMatchAny;
    rule.matchMode = (DKSmartFeedKeywordMatchMode)mode;
    NSUInteger mask = [dict[@"t"] respondsToSelector:@selector(unsignedIntegerValue)] ? [dict[@"t"] unsignedIntegerValue] : DKSmartFeedKeywordTargetAll;
    rule.targetMask = (mask & DKSmartFeedKeywordTargetAll) ?: DKSmartFeedKeywordTargetAll;
    rule.keywords = DKCleanKeywords(dict[@"k"]);
    rule.excludeKeywords = DKCleanKeywords(dict[@"x"]);
    if (!rule.keywords.count) return nil;
    return rule;
}

@end

@implementation DKSmartFeedWorkSnapshot
- (instancetype)init {
    if ((self = [super init])) {
        _hashtags = @[];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    DKSmartFeedWorkSnapshot *c = [[[self class] allocWithZone:zone] init];
    c.awemeID = self.awemeID;
    c.scene = self.scene;
    c.contentType = self.contentType;
    c.authorUID = self.authorUID;
    c.authorSecUID = self.authorSecUID;
    c.authorNickname = self.authorNickname;
    c.title = self.title;
    c.descriptionText = self.descriptionText;
    c.hashtags = [self.hashtags copy];
    c.hasPlayCount = self.hasPlayCount;
    c.playCount = self.playCount;
    c.hasDiggCount = self.hasDiggCount;
    c.diggCount = self.diggCount;
    c.hasDurationMs = self.hasDurationMs;
    c.durationMs = self.durationMs;
    c.isAd = self.isAd;
    c.isCommercialPromotion = self.isCommercialPromotion;
    return c;
}
@end

@implementation DKSmartFeedDecision
- (id)copyWithZone:(NSZone *)zone {
    DKSmartFeedDecision *c = [[[self class] allocWithZone:zone] init];
    c.filtered = self.filtered;
    c.whitelisted = self.whitelisted;
    c.ruleID = self.ruleID;
    c.reason = self.reason;
    c.executionMode = self.executionMode;
    c.scene = self.scene;
    c.configVersion = self.configVersion;
    return c;
}
@end

@implementation DKSmartFeedDiagnosticRecord
- (id)copyWithZone:(NSZone *)zone {
    DKSmartFeedDiagnosticRecord *c = [[[self class] allocWithZone:zone] init];
    c.awemeID = self.awemeID;
    c.ruleID = self.ruleID;
    c.reason = self.reason;
    c.timestamp = self.timestamp;
    c.scene = self.scene;
    return c;
}
@end

#pragma mark - 已观看存储

@implementation DKSmartFeedWatchedStore {
    os_unfair_lock _lock;
    id<DKSettingsStore> _store;
    NSMutableDictionary<NSString *, NSNumber *> *_records; // awemeID -> watchedAt (unix sec)
    BOOL _loaded;
}

- (instancetype)initWithStore:(id<DKSettingsStore>)store {
    if ((self = [super init])) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _store = store ?: NSUserDefaults.standardUserDefaults;
        _capacity = 2000;
        _retentionDays = 30;
        _records = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)ensureLoadedLocked {
    if (_loaded) return;
    _loaded = YES;
    id raw = [_store objectForKey:DKSmartFeedWatchedStorageKey];
    if ([raw isKindOfClass:NSDictionary.class]) {
        for (id key in (NSDictionary *)raw) {
            id val = ((NSDictionary *)raw)[key];
            if ([key isKindOfClass:NSString.class] && [(NSString *)key length] && [val isKindOfClass:NSNumber.class]) {
                _records[key] = val;
            }
        }
    }
}

- (void)persistLocked {
    [_store setObject:[_records copy] forKey:DKSmartFeedWatchedStorageKey];
}

- (BOOL)pruneLockedWithNow:(NSTimeInterval)now {
    BOOL changed = NO;
    NSUInteger cap = MAX((NSUInteger)100, MIN((NSUInteger)10000, _capacity));
    if (_retentionDays <= 0 && _records.count <= cap) return NO;
    NSTimeInterval cutoff = now - (NSTimeInterval)_retentionDays * 86400.0;
    NSMutableArray *expired = nil;
    NSString *oldest = nil;
    double earliest = 0;
    for (NSString *key in _records) {
        double time = _records[key].doubleValue;
        if (_retentionDays > 0 && time < cutoff) {
            if (!expired) expired = [NSMutableArray array];
            [expired addObject:key];
        } else if (!oldest || time < earliest) {
            oldest = key;
            earliest = time;
        }
    }
    if (expired) {
        [_records removeObjectsForKeys:expired];
        changed = YES;
    }
    if (_records.count == cap + 1) {
        [_records removeObjectForKey:oldest];
        return YES;
    }
    if (_records.count > cap) {
        NSArray<NSString *> *sorted = [_records keysSortedByValueUsingSelector:@selector(compare:)];
        NSUInteger drop = _records.count - cap;
        for (NSUInteger i = 0; i < drop && i < sorted.count; i++) {
            [_records removeObjectForKey:sorted[i]];
            changed = YES;
        }
    }
    return changed;
}

- (BOOL)isWatchedAwemeID:(NSString *)awemeID now:(NSTimeInterval)now {
    if (!awemeID.length) return NO;
    os_unfair_lock_lock(&_lock);
    [self ensureLoadedLocked];
    NSNumber *stamp = _records[awemeID];
    BOOL watched = NO;
    if (stamp) {
        if (_retentionDays > 0 && stamp.doubleValue < now - (NSTimeInterval)_retentionDays * 86400.0) {
            [_records removeObjectForKey:awemeID];
            [self persistLocked];
        } else {
            watched = YES;
        }
    }
    os_unfair_lock_unlock(&_lock);
    return watched;
}

- (void)markWatchedAwemeID:(NSString *)awemeID now:(NSTimeInterval)now {
    if (!awemeID.length) return;
    os_unfair_lock_lock(&_lock);
    [self ensureLoadedLocked];
    NSNumber *existing = _records[awemeID];
    if (existing && fabs(now - existing.doubleValue) < 10.0) {
        os_unfair_lock_unlock(&_lock);
        return;
    }
    _records[awemeID] = @(now);
    [self pruneLockedWithNow:now];
    [self persistLocked];
    os_unfair_lock_unlock(&_lock);
}

- (NSUInteger)count {
    os_unfair_lock_lock(&_lock);
    [self ensureLoadedLocked];
    NSUInteger c = _records.count;
    os_unfair_lock_unlock(&_lock);
    return c;
}

- (void)pruneExpiredWithNow:(NSTimeInterval)now {
    os_unfair_lock_lock(&_lock);
    [self ensureLoadedLocked];
    if ([self pruneLockedWithNow:now]) [self persistLocked];
    os_unfair_lock_unlock(&_lock);
}

- (void)clearAll {
    os_unfair_lock_lock(&_lock);
    _loaded = YES;
    [_records removeAllObjects];
    [_store removeObjectForKey:DKSmartFeedWatchedStorageKey];
    os_unfair_lock_unlock(&_lock);
}

@end

#pragma mark - 快照与引擎

@interface DKSmartFeedConfigSnapshot : NSObject
@property (nonatomic) NSUInteger version;
@property (nonatomic) BOOL enabled;
@property (nonatomic) DKSmartFeedExecutionMode executionMode;
@property (nonatomic) NSUInteger maxConsecutiveSkips;
@property (nonatomic) BOOL diagnosticsEnabled;
@property (nonatomic) NSSet<NSNumber *> *filteredTypes;
@property (nonatomic) NSDictionary<NSString *, NSString *> *whitelist;
@property (nonatomic) NSDictionary<NSString *, NSString *> *blacklist;
@property (nonatomic) NSArray<DKSmartFeedKeywordRule *> *keywordRules;
@property (nonatomic) long long minPlays, maxPlays, minLikes, maxLikes;
@property (nonatomic) long long minDurationSec, maxDurationSec;
@property (nonatomic) BOOL watchedEnabled;
@property (nonatomic) NSInteger watchedRatioPercent;
@property (nonatomic) NSUInteger watchedCapacity;
@property (nonatomic) NSInteger watchedRetentionDays;
@property (nonatomic) NSDictionary<NSNumber *, NSNumber *> *sceneEnabled;
@end

@implementation DKSmartFeedConfigSnapshot
@end

@implementation DKSmartFeedFilterEngine {
    os_unfair_lock _lock;
    id<DKSettingsStore> _store;
    DKSmartFeedWatchedStore *_watchedStore;
    NSUInteger _configVersion;
    DKSmartFeedConfigSnapshot *_config;
    NSMutableDictionary<NSString *, DKSmartFeedDecision *> *_decisionCache;
    NSMutableArray<NSString *> *_decisionCacheOrder;
    // 统计与本地诊断
    NSUInteger _evaluatedCount;
    NSUInteger _filteredCount;
    NSUInteger _whitelistedCount;
    NSUInteger _hiddenCount;
    NSUInteger _autoSkippedCount;
    NSMutableDictionary<NSString *, NSNumber *> *_ruleHitCounts;
    NSMutableDictionary<NSNumber *, NSNumber *> *_sceneHitCounts;
    NSMutableArray<DKSmartFeedDiagnosticRecord *> *_diagnostics;
}

+ (instancetype)shared {
    static DKSmartFeedFilterEngine *engine;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        engine = [[DKSmartFeedFilterEngine alloc] initWithStore:NSUserDefaults.standardUserDefaults];
    });
    return engine;
}

- (instancetype)initWithStore:(id<DKSettingsStore>)store {
    if ((self = [super init])) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _store = store ?: NSUserDefaults.standardUserDefaults;
        _watchedStore = [[DKSmartFeedWatchedStore alloc] initWithStore:_store];
        _configVersion = 1;
        _decisionCache = [NSMutableDictionary dictionary];
        _decisionCacheOrder = [NSMutableArray array];
        _ruleHitCounts = [NSMutableDictionary dictionary];
        _sceneHitCounts = [NSMutableDictionary dictionary];
        _diagnostics = [NSMutableArray array];
    }
    return self;
}

- (id<DKSettingsStore>)store { return _store; }
- (DKSmartFeedWatchedStore *)watchedStore { return _watchedStore; }

- (NSUInteger)configVersion {
    os_unfair_lock_lock(&_lock);
    NSUInteger v = _configVersion;
    os_unfair_lock_unlock(&_lock);
    return v;
}

- (DKSmartFeedConfigSnapshot *)loadConfigLocked {
    if (_config && _config.version == _configVersion) return _config;
    DKSmartFeedConfigSnapshot *cfg = [DKSmartFeedConfigSnapshot new];
    cfg.version = _configVersion;
    cfg.enabled = DKReadBool(_store, DKSmartFeedEnabledKey, NO);
    NSInteger mode = (NSInteger)DKReadLongLong(_store, DKSmartFeedExecutionModeKey, DKSmartFeedExecutionModeHide);
    cfg.executionMode = (mode == DKSmartFeedExecutionModeAutoSkip) ? DKSmartFeedExecutionModeAutoSkip : DKSmartFeedExecutionModeHide;
    long long skips = DKReadLongLong(_store, DKSmartFeedMaxConsecutiveSkipsKey, 5);
    cfg.maxConsecutiveSkips = (NSUInteger)MAX(1LL, MIN(20LL, skips));
    cfg.diagnosticsEnabled = DKReadBool(_store, DKSmartFeedDiagnosticsEnabledKey, NO);

    NSMutableSet<NSNumber *> *types = [NSMutableSet set];
    NSDictionary<NSString *, NSNumber *> *typeMap = @{
        DKSmartFeedFilterVideoKey: @(DKSmartFeedContentTypeVideo),
        DKSmartFeedFilterPhotoKey: @(DKSmartFeedContentTypePhoto),
        DKSmartFeedFilterLiveKey: @(DKSmartFeedContentTypeLive),
        DKSmartFeedFilterAdKey: @(DKSmartFeedContentTypeAd),
        DKSmartFeedFilterPromotionVideoKey: @(DKSmartFeedContentTypePromotionVideo),
        DKSmartFeedFilterEcommerceCardKey: @(DKSmartFeedContentTypeEcommerceCard),
        DKSmartFeedFilterSpecialCardKey: @(DKSmartFeedContentTypeSpecialCard),
        DKSmartFeedFilterMusicCardKey: @(DKSmartFeedContentTypeMusicCard),
        DKSmartFeedFilterArticleKey: @(DKSmartFeedContentTypeArticle),
        DKSmartFeedFilterMerchantNoteKey: @(DKSmartFeedContentTypeMerchantNote),
        DKSmartFeedFilterFriendRecommendKey: @(DKSmartFeedContentTypeFriendRecommend),
    };
    for (NSString *key in typeMap) {
        if (DKReadBool(_store, key, NO)) [types addObject:typeMap[key]];
    }
    cfg.filteredTypes = [types copy];

    NSMutableDictionary<NSString *, NSString *> *whitelist = [NSMutableDictionary dictionary];
    for (NSString *fullKey in [_store dk_keysWithPrefix:DKSmartFeedWhitelistPrefix]) {
        NSString *uid = [fullKey substringFromIndex:DKSmartFeedWhitelistPrefix.length];
        if (!uid.length) continue;
        id val = [_store objectForKey:fullKey];
        whitelist[uid] = [val isKindOfClass:NSString.class] ? (NSString *)val : @"";
    }
    cfg.whitelist = [whitelist copy];

    NSMutableDictionary<NSString *, NSString *> *blacklist = [NSMutableDictionary dictionary];
    for (NSString *fullKey in [_store dk_keysWithPrefix:DKSmartFeedBlacklistPrefix]) {
        NSString *uid = [fullKey substringFromIndex:DKSmartFeedBlacklistPrefix.length];
        if (!uid.length) continue;
        id val = [_store objectForKey:fullKey];
        blacklist[uid] = [val isKindOfClass:NSString.class] ? (NSString *)val : @"";
    }
    cfg.blacklist = [blacklist copy];

    NSMutableArray<DKSmartFeedKeywordRule *> *rules = [NSMutableArray array];
    NSArray<NSString *> *ruleKeys = [[_store dk_keysWithPrefix:DKSmartFeedKeywordRulePrefix] sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *fullKey in ruleKeys) {
        NSString *ruleID = [fullKey substringFromIndex:DKSmartFeedKeywordRulePrefix.length];
        id raw = [_store objectForKey:fullKey];
        if (![raw isKindOfClass:NSString.class]) continue;
        DKSmartFeedKeywordRule *rule = [DKSmartFeedKeywordRule ruleFromSerializedString:raw ruleID:ruleID];
        if (rule) [rules addObject:rule];
    }
    cfg.keywordRules = [rules copy];

    cfg.minPlays = MAX(0LL, DKReadLongLong(_store, DKSmartFeedMinPlaysKey, 0));
    cfg.maxPlays = MAX(0LL, DKReadLongLong(_store, DKSmartFeedMaxPlaysKey, 0));
    cfg.minLikes = MAX(0LL, DKReadLongLong(_store, DKSmartFeedMinLikesKey, 0));
    cfg.maxLikes = MAX(0LL, DKReadLongLong(_store, DKSmartFeedMaxLikesKey, 0));
    cfg.minDurationSec = MAX(0LL, MIN(86400LL, DKReadLongLong(_store, DKSmartFeedMinDurationSecKey, 0)));
    cfg.maxDurationSec = MAX(0LL, MIN(86400LL, DKReadLongLong(_store, DKSmartFeedMaxDurationSecKey, 0)));

    cfg.watchedEnabled = DKReadBool(_store, DKSmartFeedWatchedEnabledKey, NO);
    cfg.watchedRatioPercent = (NSInteger)MAX(10LL, MIN(100LL, DKReadLongLong(_store, DKSmartFeedWatchedRatioPercentKey, 100)));
    cfg.watchedCapacity = (NSUInteger)MAX(100LL, MIN(10000LL, DKReadLongLong(_store, DKSmartFeedWatchedCapacityKey, 2000)));
    cfg.watchedRetentionDays = (NSInteger)MAX(0LL, MIN(365LL, DKReadLongLong(_store, DKSmartFeedWatchedRetentionDaysKey, 30)));
    _watchedStore.capacity = cfg.watchedCapacity;
    _watchedStore.retentionDays = cfg.watchedRetentionDays;

    NSMutableDictionary<NSNumber *, NSNumber *> *scenes = [NSMutableDictionary dictionary];
    for (NSNumber *num in DKSmartFeedSupportedScenes()) {
        DKSmartFeedScene scene = (DKSmartFeedScene)num.integerValue;
        // 推荐流默认开启；关注/搜索/主页/朋友/详情默认关闭，用户按需开启。
        BOOL defaultOn = (scene == DKSmartFeedSceneRecommend);
        scenes[num] = @(DKReadBool(_store, DKSmartFeedSceneEnabledKey(scene), defaultOn));
    }
    cfg.sceneEnabled = [scenes copy];
    _config = cfg;
    return cfg;
}

- (DKSmartFeedConfigSnapshot *)currentConfig {
    os_unfair_lock_lock(&_lock);
    DKSmartFeedConfigSnapshot *cfg = [self loadConfigLocked];
    os_unfair_lock_unlock(&_lock);
    return cfg;
}

- (BOOL)isEnabled { return self.currentConfig.enabled; }
- (DKSmartFeedExecutionMode)executionMode { return self.currentConfig.executionMode; }
- (NSUInteger)maxConsecutiveSkips { return self.currentConfig.maxConsecutiveSkips; }
- (BOOL)isLocalDiagnosticsEnabled { return self.currentConfig.diagnosticsEnabled; }
- (BOOL)isWatchedFilterEnabled { return self.currentConfig.watchedEnabled; }
- (NSInteger)watchedRatioPercent { return self.currentConfig.watchedRatioPercent; }

- (BOOL)isSceneEnabled:(DKSmartFeedScene)scene {
    return [self.currentConfig.sceneEnabled[@(scene)] boolValue];
}

static BOOL DKConfigMatchesAuthorMap(NSDictionary<NSString *, NSString *> *map, NSString *uid, NSString *secUID) {
    if (!map.count) return NO;
    if (uid.length && map[uid] != nil) return YES;
    if (secUID.length && map[secUID] != nil) return YES;
    return NO;
}

- (BOOL)isAuthorWhitelistedUID:(NSString *)uid secUID:(NSString *)secUID {
    DKSmartFeedConfigSnapshot *cfg = self.currentConfig;
    return cfg.enabled && DKConfigMatchesAuthorMap(cfg.whitelist, uid, secUID);
}

- (BOOL)isAuthorBlacklistedUID:(NSString *)uid secUID:(NSString *)secUID {
    DKSmartFeedConfigSnapshot *cfg = self.currentConfig;
    return cfg.enabled && DKConfigMatchesAuthorMap(cfg.blacklist, uid, secUID);
}

- (BOOL)addWhitelistUID:(NSString *)uid nickname:(NSString *)nickname {
    NSString *cleanUID = DKTrimmedSingleLine(uid);
    if (!DKValidStoreID(cleanUID)) return NO;
    NSString *display = DKTrimmedSingleLine(nickname ?: @"");
    [_store setObject:@(kDKSmartFeedSchemaVersion) forKey:kDKSmartFeedSchemaKey];
    [_store setObject:display.length ? display : cleanUID forKey:[DKSmartFeedWhitelistPrefix stringByAppendingString:cleanUID]];
    [self invalidateConfiguration];
    return YES;
}

- (void)removeWhitelistUID:(NSString *)uid {
    NSString *cleanUID = DKTrimmedSingleLine(uid);
    if (!cleanUID.length) return;
    [_store removeObjectForKey:[DKSmartFeedWhitelistPrefix stringByAppendingString:cleanUID]];
    [self invalidateConfiguration];
}

- (NSDictionary<NSString *, NSString *> *)whitelistAuthors {
    return self.currentConfig.whitelist;
}

- (BOOL)addBlacklistUID:(NSString *)uid nickname:(NSString *)nickname {
    NSString *cleanUID = DKTrimmedSingleLine(uid);
    if (!DKValidStoreID(cleanUID)) return NO;
    NSString *display = DKTrimmedSingleLine(nickname ?: @"");
    [_store setObject:@(kDKSmartFeedSchemaVersion) forKey:kDKSmartFeedSchemaKey];
    [_store setObject:display.length ? display : cleanUID forKey:[DKSmartFeedBlacklistPrefix stringByAppendingString:cleanUID]];
    [self invalidateConfiguration];
    return YES;
}

- (void)removeBlacklistUID:(NSString *)uid {
    NSString *cleanUID = DKTrimmedSingleLine(uid);
    if (!cleanUID.length) return;
    [_store removeObjectForKey:[DKSmartFeedBlacklistPrefix stringByAppendingString:cleanUID]];
    [self invalidateConfiguration];
}

- (NSDictionary<NSString *, NSString *> *)blacklistAuthors {
    return self.currentConfig.blacklist;
}

- (NSArray<DKSmartFeedKeywordRule *> *)keywordRules {
    return self.currentConfig.keywordRules;
}

- (BOOL)saveKeywordRule:(DKSmartFeedKeywordRule *)rule {
    if (!rule || !DKValidStoreID(rule.ruleID) || !rule.keywords.count) return NO;
    NSString *encoded = [rule serializedString];
    if (!encoded.length) return NO;
    [_store setObject:@(kDKSmartFeedSchemaVersion) forKey:kDKSmartFeedSchemaKey];
    [_store setObject:encoded forKey:[DKSmartFeedKeywordRulePrefix stringByAppendingString:rule.ruleID]];
    [self invalidateConfiguration];
    return YES;
}

- (void)removeKeywordRuleID:(NSString *)ruleID {
    if (!ruleID.length) return;
    [_store removeObjectForKey:[DKSmartFeedKeywordRulePrefix stringByAppendingString:ruleID]];
    [self invalidateConfiguration];
}

#pragma mark - 关键词低成本匹配

static NSString *DKKeywordCorpusForSnapshot(DKSmartFeedWorkSnapshot *snapshot, DKSmartFeedKeywordTarget targetMask) {
    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:3];
    if ((targetMask & DKSmartFeedKeywordTargetTitle) && snapshot.title.length) {
        [parts addObject:snapshot.title];
    }
    if ((targetMask & DKSmartFeedKeywordTargetDescription) && snapshot.descriptionText.length) {
        [parts addObject:snapshot.descriptionText];
    }
    if ((targetMask & DKSmartFeedKeywordTargetHashtags) && snapshot.hashtags.count) {
        [parts addObject:[snapshot.hashtags componentsJoinedByString:@" "]];
    }
    return parts.count ? [parts componentsJoinedByString:@"\n"] : @"";
}

static BOOL DKTextContainsCaseInsensitive(NSString *haystack, NSString *needle) {
    if (!haystack.length || !needle.length) return NO;
    return [haystack rangeOfString:needle options:NSCaseInsensitiveSearch].location != NSNotFound;
}

static BOOL DKKeywordRuleMatchesText(DKSmartFeedKeywordRule *rule, NSString *corpus) {
    if (!corpus.length || !rule.keywords.count) return NO;
    // 若规则自带排除词且命中，则该规则不触发。
    for (NSString *excluded in rule.excludeKeywords) {
        if (DKTextContainsCaseInsensitive(corpus, excluded)) return NO;
    }
    if (rule.matchMode == DKSmartFeedKeywordMatchAll) {
        for (NSString *kw in rule.keywords) {
            if (!DKTextContainsCaseInsensitive(corpus, kw)) return NO;
        }
        return YES;
    }
    // Any 或 Exclude 规则本身：命中任一关键词即视为匹配该规则。
    for (NSString *kw in rule.keywords) {
        if (DKTextContainsCaseInsensitive(corpus, kw)) return YES;
    }
    return NO;
}

#pragma mark - 评估核心

- (DKSmartFeedDecision *)evaluateSnapshot:(DKSmartFeedWorkSnapshot *)snapshot {
    return [self evaluateSnapshot:snapshot now:NSDate.date.timeIntervalSince1970];
}

- (DKSmartFeedDecision *)evaluateSnapshot:(DKSmartFeedWorkSnapshot *)snapshot now:(NSTimeInterval)now {
    DKSmartFeedConfigSnapshot *cfg = self.currentConfig;
    DKSmartFeedDecision *decision = [DKSmartFeedDecision new];
    decision.executionMode = cfg.executionMode;
    decision.scene = snapshot ? snapshot.scene : DKSmartFeedSceneUnknown;
    decision.configVersion = cfg.version;

    // 优先级 1：总开关关闭直接恢复原生。
    if (!cfg.enabled || !snapshot) return decision;

    // 检查缓存（仅在未开启已观看过滤时直接命中；开启已看过滤时若已看记录新增也立即重算）。
    NSString *cacheKey = !cfg.watchedEnabled && snapshot.awemeID.length
        ? [NSString stringWithFormat:@"%lu|%ld|%@", (unsigned long)cfg.version, (long)snapshot.scene, snapshot.awemeID]
        : nil;
    if (cacheKey) {
        os_unfair_lock_lock(&_lock);
        DKSmartFeedDecision *cached = _decisionCache[cacheKey];
        os_unfair_lock_unlock(&_lock);
        if (cached) return [cached copy];
    }

    // 优先级 2：作者白名单最高优先（覆盖黑名单、场景与全部规则）。
    if (DKConfigMatchesAuthorMap(cfg.whitelist, snapshot.authorUID, snapshot.authorSecUID)) {
        decision.filtered = NO;
        decision.whitelisted = YES;
        decision.ruleID = @"author.whitelist";
        decision.reason = @"命中作者白名单（优先保留）";
        [self recordEvaluation:decision awemeID:snapshot.awemeID now:now diagnostics:cfg.diagnosticsEnabled cacheKey:cacheKey];
        return decision;
    }

    // 优先级 3：场景配置；未知场景或未启用场景默认保留。
    if (snapshot.scene == DKSmartFeedSceneUnknown || ![cfg.sceneEnabled[@(snapshot.scene)] boolValue]) {
        [self recordEvaluation:decision awemeID:snapshot.awemeID now:now diagnostics:NO cacheKey:cacheKey];
        return decision;
    }

    // 优先级 4a：作者黑名单（仅凭稳定 UID / secUID，绝不按昵称模糊匹配）。
    if (DKConfigMatchesAuthorMap(cfg.blacklist, snapshot.authorUID, snapshot.authorSecUID)) {
        decision.filtered = YES;
        decision.ruleID = @"author.blacklist";
        decision.reason = @"命中作者黑名单（UID）";
        [self recordEvaluation:decision awemeID:snapshot.awemeID now:now diagnostics:cfg.diagnosticsEnabled cacheKey:cacheKey];
        return decision;
    }

    // 优先级 4b：内容类型规则（未知类型默认保留）。
    if (snapshot.isAd && [cfg.filteredTypes containsObject:@(DKSmartFeedContentTypeAd)]) {
        decision.filtered = YES;
        decision.ruleID = @"type.ad";
        decision.reason = @"命中广告类型过滤";
        [self recordEvaluation:decision awemeID:snapshot.awemeID now:now diagnostics:cfg.diagnosticsEnabled cacheKey:cacheKey];
        return decision;
    }
    if (snapshot.isCommercialPromotion && [cfg.filteredTypes containsObject:@(DKSmartFeedContentTypePromotionVideo)]) {
        decision.filtered = YES;
        decision.ruleID = @"type.promotion_video";
        decision.reason = @"命中商业推广视频过滤";
        [self recordEvaluation:decision awemeID:snapshot.awemeID now:now diagnostics:cfg.diagnosticsEnabled cacheKey:cacheKey];
        return decision;
    }
    if (snapshot.contentType != DKSmartFeedContentTypeUnknown
        && [cfg.filteredTypes containsObject:@(snapshot.contentType)]) {
        decision.filtered = YES;
        decision.ruleID = [NSString stringWithFormat:@"type.%ld", (long)snapshot.contentType];
        decision.reason = [NSString stringWithFormat:@"命中内容类型过滤：%@", DKSmartFeedContentTypeTitle(snapshot.contentType)];
        [self recordEvaluation:decision awemeID:snapshot.awemeID now:now diagnostics:cfg.diagnosticsEnabled cacheKey:cacheKey];
        return decision;
    }

    // 优先级 4c：关键词规则（排除规则优先于包含规则；低成本大小写无关子串匹配）。
    BOOL keywordExempt = NO;
    for (DKSmartFeedKeywordRule *rule in cfg.keywordRules) {
        if (!rule.enabled || rule.matchMode != DKSmartFeedKeywordMatchExclude) continue;
        NSString *corpus = DKKeywordCorpusForSnapshot(snapshot, rule.targetMask);
        if (DKKeywordRuleMatchesText(rule, corpus)) {
            keywordExempt = YES;
            break;
        }
    }
    if (!keywordExempt) {
        for (DKSmartFeedKeywordRule *rule in cfg.keywordRules) {
            if (!rule.enabled || rule.matchMode == DKSmartFeedKeywordMatchExclude) continue;
            NSString *corpus = DKKeywordCorpusForSnapshot(snapshot, rule.targetMask);
            if (DKKeywordRuleMatchesText(rule, corpus)) {
                decision.filtered = YES;
                decision.ruleID = [NSString stringWithFormat:@"keyword.%@", rule.ruleID];
                decision.reason = [NSString stringWithFormat:@"命中关键词规则：%@", rule.name.length ? rule.name : rule.ruleID];
                [self recordEvaluation:decision awemeID:snapshot.awemeID now:now diagnostics:cfg.diagnosticsEnabled cacheKey:cacheKey];
                return decision;
            }
        }
    }

    // 优先级 4d：数据规则（严格遵循「未知不等于零」，缺失字段绝不触发）。
    if (snapshot.hasPlayCount) {
        if (cfg.minPlays > 0 && snapshot.playCount < cfg.minPlays) {
            decision.filtered = YES;
            decision.ruleID = @"data.min_plays";
            decision.reason = [NSString stringWithFormat:@"播放量(%lld)低于下限(%lld)", snapshot.playCount, cfg.minPlays];
            [self recordEvaluation:decision awemeID:snapshot.awemeID now:now diagnostics:cfg.diagnosticsEnabled cacheKey:cacheKey];
            return decision;
        }
        if (cfg.maxPlays > 0 && snapshot.playCount > cfg.maxPlays) {
            decision.filtered = YES;
            decision.ruleID = @"data.max_plays";
            decision.reason = [NSString stringWithFormat:@"播放量(%lld)高于上限(%lld)", snapshot.playCount, cfg.maxPlays];
            [self recordEvaluation:decision awemeID:snapshot.awemeID now:now diagnostics:cfg.diagnosticsEnabled cacheKey:cacheKey];
            return decision;
        }
    }
    if (snapshot.hasDiggCount) {
        if (cfg.minLikes > 0 && snapshot.diggCount < cfg.minLikes) {
            decision.filtered = YES;
            decision.ruleID = @"data.min_likes";
            decision.reason = [NSString stringWithFormat:@"点赞数(%lld)低于下限(%lld)", snapshot.diggCount, cfg.minLikes];
            [self recordEvaluation:decision awemeID:snapshot.awemeID now:now diagnostics:cfg.diagnosticsEnabled cacheKey:cacheKey];
            return decision;
        }
        if (cfg.maxLikes > 0 && snapshot.diggCount > cfg.maxLikes) {
            decision.filtered = YES;
            decision.ruleID = @"data.max_likes";
            decision.reason = [NSString stringWithFormat:@"点赞数(%lld)高于上限(%lld)", snapshot.diggCount, cfg.maxLikes];
            [self recordEvaluation:decision awemeID:snapshot.awemeID now:now diagnostics:cfg.diagnosticsEnabled cacheKey:cacheKey];
            return decision;
        }
    }
    if (snapshot.hasDurationMs && snapshot.durationMs > 0) {
        long long minMs = cfg.minDurationSec * 1000LL;
        long long maxMs = cfg.maxDurationSec * 1000LL;
        if (minMs > 0 && snapshot.durationMs < minMs) {
            decision.filtered = YES;
            decision.ruleID = @"data.min_duration";
            decision.reason = [NSString stringWithFormat:@"时长(%.1fs)短于下限(%llds)", snapshot.durationMs / 1000.0, cfg.minDurationSec];
            [self recordEvaluation:decision awemeID:snapshot.awemeID now:now diagnostics:cfg.diagnosticsEnabled cacheKey:cacheKey];
            return decision;
        }
        if (maxMs > 0 && snapshot.durationMs > maxMs) {
            decision.filtered = YES;
            decision.ruleID = @"data.max_duration";
            decision.reason = [NSString stringWithFormat:@"时长(%.1fs)长于上限(%llds)", snapshot.durationMs / 1000.0, cfg.maxDurationSec];
            [self recordEvaluation:decision awemeID:snapshot.awemeID now:now diagnostics:cfg.diagnosticsEnabled cacheKey:cacheKey];
            return decision;
        }
    }

    // 优先级 4e：已观看过滤（按 aweme_id）。
    if (cfg.watchedEnabled && snapshot.awemeID.length && [_watchedStore isWatchedAwemeID:snapshot.awemeID now:now]) {
        decision.filtered = YES;
        decision.ruleID = @"watched.seen";
        decision.reason = @"命中已观看作品过滤";
        [self recordEvaluation:decision awemeID:snapshot.awemeID now:now diagnostics:cfg.diagnosticsEnabled cacheKey:nil];
        return decision;
    }

    // 优先级 5：未命中或未知内容默认保留。
    [self recordEvaluation:decision awemeID:snapshot.awemeID now:now diagnostics:NO cacheKey:cacheKey];
    return decision;
}

- (void)recordEvaluation:(DKSmartFeedDecision *)decision
                 awemeID:(NSString *)awemeID
                     now:(NSTimeInterval)now
             diagnostics:(BOOL)diagnostics
                cacheKey:(NSString *)cacheKey {
    os_unfair_lock_lock(&_lock);
    _evaluatedCount++;
    if (decision.whitelisted) {
        _whitelistedCount++;
    } else if (decision.filtered) {
        _filteredCount++;
        if (decision.ruleID.length) {
            _ruleHitCounts[decision.ruleID] = @(_ruleHitCounts[decision.ruleID].unsignedIntegerValue + 1);
        }
        _sceneHitCounts[@(decision.scene)] = @(_sceneHitCounts[@(decision.scene)].unsignedIntegerValue + 1);
    }
    if (diagnostics && (decision.filtered || decision.whitelisted)) {
        DKSmartFeedDiagnosticRecord *rec = [DKSmartFeedDiagnosticRecord new];
        rec.awemeID = awemeID ?: @"unknown";
        rec.ruleID = decision.ruleID ?: @"none";
        rec.reason = decision.reason ?: @"";
        rec.timestamp = now;
        rec.scene = decision.scene;
        [_diagnostics addObject:rec];
        if (_diagnostics.count > kDKSmartFeedDiagnosticLimit) {
            [_diagnostics removeObjectsInRange:NSMakeRange(0, _diagnostics.count - kDKSmartFeedDiagnosticLimit)];
        }
    }
    if (cacheKey.length && decision.configVersion == _configVersion) {
        if (!_decisionCache[cacheKey]) {
            [_decisionCacheOrder addObject:cacheKey];
            if (_decisionCacheOrder.count > kDKSmartFeedDecisionCacheLimit) {
                NSString *oldest = _decisionCacheOrder.firstObject;
                [_decisionCacheOrder removeObjectAtIndex:0];
                if (oldest) [_decisionCache removeObjectForKey:oldest];
            }
        }
        _decisionCache[cacheKey] = [decision copy];
    }
    os_unfair_lock_unlock(&_lock);
}

- (void)observePlaybackAwemeID:(NSString *)awemeID
                elapsedSeconds:(double)elapsed
                  totalSeconds:(double)total
                     completed:(BOOL)completed
                           now:(NSTimeInterval)now {
    if (!awemeID.length) return;
    DKSmartFeedConfigSnapshot *cfg = self.currentConfig;
    if (!cfg.enabled || !cfg.watchedEnabled) return;
    BOOL shouldMark = completed;
    if (!shouldMark && isfinite(elapsed) && isfinite(total) && total > 0.5) {
        double ratio = (elapsed / total) * 100.0;
        if (ratio >= (double)cfg.watchedRatioPercent) shouldMark = YES;
    }
    if (shouldMark) {
        [_watchedStore markWatchedAwemeID:awemeID now:now];
    }
}

- (void)recordExecutionAction:(DKSmartFeedExecutionMode)mode {
    os_unfair_lock_lock(&_lock);
    if (mode == DKSmartFeedExecutionModeAutoSkip) _autoSkippedCount++;
    else _hiddenCount++;
    os_unfair_lock_unlock(&_lock);
}

#pragma mark - 摘要、诊断与重置

- (NSArray<NSString *> *)activeRuleDescriptions {
    DKSmartFeedConfigSnapshot *cfg = self.currentConfig;
    if (!cfg.enabled) return @[@"智能内容过滤总开关已关闭（恢复原生行为）"];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"执行方式：%@（最大连续跳过 %lu 次）",
                      cfg.executionMode == DKSmartFeedExecutionModeAutoSkip ? @"自动跳过" : @"隐藏模式",
                      (unsigned long)cfg.maxConsecutiveSkips]];
    NSMutableArray<NSString *> *scenes = [NSMutableArray array];
    for (NSNumber *num in DKSmartFeedSupportedScenes()) {
        if ([cfg.sceneEnabled[num] boolValue]) [scenes addObject:DKSmartFeedSceneTitle((DKSmartFeedScene)num.integerValue)];
    }
    [lines addObject:[NSString stringWithFormat:@"生效场景：%@", scenes.count ? [scenes componentsJoinedByString:@"、"] : @"无"]];
    if (cfg.whitelist.count) [lines addObject:[NSString stringWithFormat:@"作者白名单：%lu 人（最高优先）", (unsigned long)cfg.whitelist.count]];
    if (cfg.blacklist.count) [lines addObject:[NSString stringWithFormat:@"作者黑名单：%lu 人", (unsigned long)cfg.blacklist.count]];
    if (cfg.filteredTypes.count) {
        NSMutableArray<NSString *> *typeNames = [NSMutableArray array];
        for (NSNumber *num in [cfg.filteredTypes.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
            [typeNames addObject:DKSmartFeedContentTypeTitle((DKSmartFeedContentType)num.integerValue)];
        }
        [lines addObject:[NSString stringWithFormat:@"内容类型：%@", [typeNames componentsJoinedByString:@"、"]]];
    }
    NSUInteger activeKW = 0;
    for (DKSmartFeedKeywordRule *r in cfg.keywordRules) if (r.enabled) activeKW++;
    if (activeKW) [lines addObject:[NSString stringWithFormat:@"关键词规则：%lu 条已启用（共 %lu 条）", (unsigned long)activeKW, (unsigned long)cfg.keywordRules.count]];
    if (cfg.minPlays || cfg.maxPlays) [lines addObject:[NSString stringWithFormat:@"播放量范围：%lld ~ %@", cfg.minPlays, cfg.maxPlays ? @(cfg.maxPlays).stringValue : @"不限"]];
    if (cfg.minLikes || cfg.maxLikes) [lines addObject:[NSString stringWithFormat:@"点赞数范围：%lld ~ %@", cfg.minLikes, cfg.maxLikes ? @(cfg.maxLikes).stringValue : @"不限"]];
    if (cfg.minDurationSec || cfg.maxDurationSec) [lines addObject:[NSString stringWithFormat:@"时长范围：%llds ~ %@", cfg.minDurationSec, cfg.maxDurationSec ? [NSString stringWithFormat:@"%llds", cfg.maxDurationSec] : @"不限"]];
    if (cfg.watchedEnabled) [lines addObject:[NSString stringWithFormat:@"已观看过滤：开启（阈值 %ld%% · 已记录 %lu 条）", (long)cfg.watchedRatioPercent, (unsigned long)_watchedStore.count]];
    return lines;
}

- (NSString *)statisticsSummary {
    os_unfair_lock_lock(&_lock);
    NSUInteger eval = _evaluatedCount, filt = _filteredCount, wl = _whitelistedCount;
    NSUInteger hid = _hiddenCount, skipped = _autoSkippedCount;
    NSDictionary<NSString *, NSNumber *> *rules = [_ruleHitCounts copy];
    NSDictionary<NSNumber *, NSNumber *> *scenes = [_sceneHitCounts copy];
    os_unfair_lock_unlock(&_lock);

    NSMutableString *out = [NSMutableString stringWithFormat:
        @"累计评估=%lu 过滤命中=%lu 白名单放行=%lu 隐藏=%lu 自动跳过=%lu 已看记录=%lu\n",
        (unsigned long)eval, (unsigned long)filt, (unsigned long)wl,
        (unsigned long)hid, (unsigned long)skipped, (unsigned long)_watchedStore.count];
    if (rules.count) {
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        for (NSString *rid in [rules.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            [parts addObject:[NSString stringWithFormat:@"%@=%@", rid, rules[rid]]];
        }
        [out appendFormat:@"规则命中：%@\n", [parts componentsJoinedByString:@" "]];
    }
    if (scenes.count) {
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        for (NSNumber *s in [scenes.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            [parts addObject:[NSString stringWithFormat:@"%@=%@", DKSmartFeedSceneTitle((DKSmartFeedScene)s.integerValue), scenes[s]]];
        }
        [out appendFormat:@"场景命中：%@\n", [parts componentsJoinedByString:@" "]];
    }
    return out;
}

- (NSArray<DKSmartFeedDiagnosticRecord *> *)recentDiagnostics {
    os_unfair_lock_lock(&_lock);
    NSArray *copy = [_diagnostics copy];
    os_unfair_lock_unlock(&_lock);
    return copy;
}

- (void)clearDiagnostics {
    os_unfair_lock_lock(&_lock);
    [_diagnostics removeAllObjects];
    os_unfair_lock_unlock(&_lock);
}

- (void)resetStatistics {
    os_unfair_lock_lock(&_lock);
    _evaluatedCount = _filteredCount = _whitelistedCount = _hiddenCount = _autoSkippedCount = 0;
    [_ruleHitCounts removeAllObjects];
    [_sceneHitCounts removeAllObjects];
    os_unfair_lock_unlock(&_lock);
}

- (void)invalidateConfiguration {
    os_unfair_lock_lock(&_lock);
    _configVersion++;
    _config = nil;
    [_decisionCache removeAllObjects];
    [_decisionCacheOrder removeAllObjects];
    os_unfair_lock_unlock(&_lock);
}

- (void)resetAllSettings {
    for (DKSettingsValue *value in DKSmartFeedBackupValues()) {
        if (value.kind == DKSettingsValueKindIntegerMap || value.kind == DKSettingsValueKindStringMap) {
            [value writeValue:@{} toStore:_store];
        } else if (value.kind == DKSettingsValueKindIDSet) {
            [value writeValue:@[] toStore:_store];
        } else {
            [_store removeObjectForKey:value.key];
        }
    }
    [self invalidateConfiguration];
}

@end

NSString *DKSmartFeedFilterDiagnostics(void) {
    DKSmartFeedFilterEngine *engine = [DKSmartFeedFilterEngine shared];
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"智能过滤总开关=%@ 诊断=%@ 版本=%lu\n",
     engine.isEnabled ? @"开启" : @"关闭",
     engine.isLocalDiagnosticsEnabled ? @"开启" : @"关闭",
     (unsigned long)engine.configVersion];
    [out appendString:[engine statisticsSummary]];
    NSArray<DKSmartFeedDiagnosticRecord *> *recs = [engine recentDiagnostics];
    if (recs.count) {
        NSUInteger start = recs.count > 10 ? recs.count - 10 : 0;
        [out appendFormat:@"最近命中记录（%lu/%lu）：\n", (unsigned long)(recs.count - start), (unsigned long)recs.count];
        for (NSUInteger i = start; i < recs.count; i++) {
            DKSmartFeedDiagnosticRecord *r = recs[i];
            [out appendFormat:@"  [%.0f] 场景=%@ 作品=%@ 规则=%@ 原因=%@\n",
             r.timestamp, DKSmartFeedSceneTitle(r.scene), r.awemeID, r.ruleID, r.reason];
        }
    }
    return out;
}

BOOL DKSmartFeedIsWhitelistedAuthor(NSString *uid, NSString *secUID) {
    return [[DKSmartFeedFilterEngine shared] isAuthorWhitelistedUID:uid secUID:secUID];
}
