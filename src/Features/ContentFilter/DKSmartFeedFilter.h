//
//  DKSmartFeedFilter.h
//  智能内容过滤系统（Smart Feed Filter）：纯 Foundation 规则引擎、作者黑白名单、
//  多模式低成本关键词规则、数据阈值、已观看记录、多场景独立策略、缓存与本地诊断。
//

#ifndef DKSmartFeedFilter_h
#define DKSmartFeedFilter_h

#import <Foundation/Foundation.h>
#import "DKFeedPagingArbiter.h"
#import "DKSettingsValue.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, DKSmartFeedContentType) {
    DKSmartFeedContentTypeUnknown = 0,
    DKSmartFeedContentTypeVideo = 1,             // 普通视频
    DKSmartFeedContentTypePhoto = 2,             // 图文 (awemeType == 68 / albumImages)
    DKSmartFeedContentTypeLive = 3,              // 直播及直播预览
    DKSmartFeedContentTypeAd = 4,                // 广告作品 / 广告卡片
    DKSmartFeedContentTypePromotionVideo = 5,    // 明确商业推广视频（不含普通商品展示）
    DKSmartFeedContentTypeEcommerceCard = 6,     // 商品推广卡 / POI 团购动态卡
    DKSmartFeedContentTypeSpecialCard = 7,       // 特殊卡片（热点/创作/游戏/社交/兴趣/小程序等）
    DKSmartFeedContentTypeMusicCard = 8,         // 音乐卡片
    DKSmartFeedContentTypeArticle = 9,           // 长文 / 文章作品
    DKSmartFeedContentTypeMerchantNote = 10,     // 商家笔记
    DKSmartFeedContentTypeFriendRecommend = 11,  // 朋友推荐卡片
};

typedef NS_ENUM(NSInteger, DKSmartFeedExecutionMode) {
    DKSmartFeedExecutionModeHide = 0,       // 隐藏模式（不删宿主活数组，可点击恢复/还原）
    DKSmartFeedExecutionModeAutoSkip = 1,   // 自动跳过模式（经原生翻页机制，受连续跳过上限保护）
};

typedef NS_ENUM(NSInteger, DKSmartFeedKeywordMatchMode) {
    DKSmartFeedKeywordMatchAny = 0,         // 任意包含即命中
    DKSmartFeedKeywordMatchAll = 1,         // 全部包含才命中
    DKSmartFeedKeywordMatchExclude = 2,     // 排除规则（命中时豁免后续关键词过滤）
};

typedef NS_OPTIONS(NSUInteger, DKSmartFeedKeywordTarget) {
    DKSmartFeedKeywordTargetTitle = 1 << 0,
    DKSmartFeedKeywordTargetDescription = 1 << 1,
    DKSmartFeedKeywordTargetHashtags = 1 << 2,
    DKSmartFeedKeywordTargetAll = DKSmartFeedKeywordTargetTitle | DKSmartFeedKeywordTargetDescription | DKSmartFeedKeywordTargetHashtags,
};

@interface DKSmartFeedKeywordRule : NSObject <NSCopying>
@property (nonatomic, copy) NSString *ruleID;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) DKSmartFeedKeywordMatchMode matchMode;
@property (nonatomic, assign) DKSmartFeedKeywordTarget targetMask;
@property (nonatomic, copy) NSArray<NSString *> *keywords;
@property (nonatomic, copy) NSArray<NSString *> *excludeKeywords; // 命中任一排除词则本规则不触发
- (NSString *)serializedString;
+ (nullable instancetype)ruleFromSerializedString:(NSString *)raw ruleID:(NSString *)ruleID;
@end

@interface DKSmartFeedWorkSnapshot : NSObject <NSCopying>
@property (nonatomic, copy, nullable) NSString *awemeID;
@property (nonatomic, assign) DKSmartFeedScene scene;
@property (nonatomic, assign) DKSmartFeedContentType contentType;
@property (nonatomic, copy, nullable) NSString *authorUID;
@property (nonatomic, copy, nullable) NSString *authorSecUID;
@property (nonatomic, copy, nullable) NSString *authorNickname;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *descriptionText;
@property (nonatomic, copy) NSArray<NSString *> *hashtags;
@property (nonatomic, assign) BOOL hasPlayCount;
@property (nonatomic, assign) long long playCount;
@property (nonatomic, assign) BOOL hasDiggCount;
@property (nonatomic, assign) long long diggCount;
@property (nonatomic, assign) BOOL hasDurationMs;
@property (nonatomic, assign) long long durationMs;
@property (nonatomic, assign) BOOL isAd;
@property (nonatomic, assign) BOOL isCommercialPromotion;
@end

@interface DKSmartFeedDecision : NSObject <NSCopying>
@property (nonatomic, assign) BOOL filtered;
@property (nonatomic, assign) BOOL whitelisted;
@property (nonatomic, copy, nullable) NSString *ruleID;
@property (nonatomic, copy, nullable) NSString *reason;
@property (nonatomic, assign) DKSmartFeedExecutionMode executionMode;
@property (nonatomic, assign) DKSmartFeedScene scene;
@property (nonatomic, assign) NSUInteger configVersion;
@end

@interface DKSmartFeedDiagnosticRecord : NSObject <NSCopying>
@property (nonatomic, copy) NSString *awemeID;
@property (nonatomic, copy) NSString *ruleID;
@property (nonatomic, copy) NSString *reason;
@property (nonatomic, assign) NSTimeInterval timestamp;
@property (nonatomic, assign) DKSmartFeedScene scene;
@end

@interface DKSmartFeedWatchedStore : NSObject
- (instancetype)initWithStore:(id<DKSettingsStore>)store;
@property (nonatomic, assign) NSUInteger capacity;       // 默认 2000，范围 100..10000
@property (nonatomic, assign) NSInteger retentionDays;   // 默认 30，0 表示不过期
- (BOOL)isWatchedAwemeID:(nullable NSString *)awemeID now:(NSTimeInterval)now;
- (void)markWatchedAwemeID:(NSString *)awemeID now:(NSTimeInterval)now;
- (NSUInteger)count;
- (void)pruneExpiredWithNow:(NSTimeInterval)now;
- (void)clearAll;
@end

@interface DKSmartFeedFilterEngine : NSObject

+ (instancetype)shared;
- (instancetype)initWithStore:(id<DKSettingsStore>)store;

@property (nonatomic, readonly) id<DKSettingsStore> store;
@property (nonatomic, readonly) DKSmartFeedWatchedStore *watchedStore;
@property (nonatomic, readonly) NSUInteger configVersion;

- (BOOL)isEnabled;
- (DKSmartFeedExecutionMode)executionMode;
- (NSUInteger)maxConsecutiveSkips;
- (BOOL)isLocalDiagnosticsEnabled;
- (BOOL)isWatchedFilterEnabled;
- (NSInteger)watchedRatioPercent; // 100 = 完播，50..95 = 观看比例百分比

- (BOOL)isSceneEnabled:(DKSmartFeedScene)scene;
- (BOOL)isAuthorWhitelistedUID:(nullable NSString *)uid secUID:(nullable NSString *)secUID;
- (BOOL)isAuthorBlacklistedUID:(nullable NSString *)uid secUID:(nullable NSString *)secUID;

/// 白名单/黑名单管理（键必须为非空稳定 UID，昵称仅作展示辅助）。
- (BOOL)addWhitelistUID:(NSString *)uid nickname:(nullable NSString *)nickname;
- (void)removeWhitelistUID:(NSString *)uid;
- (NSDictionary<NSString *, NSString *> *)whitelistAuthors;

- (BOOL)addBlacklistUID:(NSString *)uid nickname:(nullable NSString *)nickname;
- (void)removeBlacklistUID:(NSString *)uid;
- (NSDictionary<NSString *, NSString *> *)blacklistAuthors;

/// 关键词规则管理。
- (NSArray<DKSmartFeedKeywordRule *> *)keywordRules;
- (BOOL)saveKeywordRule:(DKSmartFeedKeywordRule *)rule;
- (void)removeKeywordRuleID:(NSString *)ruleID;

/// 核心评估入口（内置按 awemeID + scene + configVersion 缓存，不逐帧重算）。
- (DKSmartFeedDecision *)evaluateSnapshot:(DKSmartFeedWorkSnapshot *)snapshot;
- (DKSmartFeedDecision *)evaluateSnapshot:(DKSmartFeedWorkSnapshot *)snapshot now:(NSTimeInterval)now;

/// 记录观看进度（用于已观看过滤）：仅在启用已看记录且达到设定比例/完播时记录本地 aweme_id。
- (void)observePlaybackAwemeID:(nullable NSString *)awemeID
                elapsedSeconds:(double)elapsed
                  totalSeconds:(double)total
                     completed:(BOOL)completed
                           now:(NSTimeInterval)now;

/// 记录执行动作统计（隐藏 / 自动跳过）。
- (void)recordExecutionAction:(DKSmartFeedExecutionMode)mode;

/// 当前生效规则列表摘要（供设置页展示）。
- (NSArray<NSString *> *)activeRuleDescriptions;
- (NSString *)statisticsSummary;
- (NSArray<DKSmartFeedDiagnosticRecord *> *)recentDiagnostics;
- (void)clearDiagnostics;
- (void)resetStatistics;

/// 配置变更时失效缓存并递增版本号；重置所有智能过滤设置。
- (void)invalidateConfiguration;
- (void)resetAllSettings;

@end

#ifdef __cplusplus
extern "C" {
#endif

extern NSString *const DKSmartFeedSettingsKey;
extern NSString *const DKSmartFeedEnabledKey;
extern NSString *const DKSmartFeedExecutionModeKey;
extern NSString *const DKSmartFeedMaxConsecutiveSkipsKey;
extern NSString *const DKSmartFeedDiagnosticsEnabledKey;

// 内容类型过滤键
extern NSString *const DKSmartFeedFilterVideoKey;
extern NSString *const DKSmartFeedFilterPhotoKey;
extern NSString *const DKSmartFeedFilterLiveKey;
extern NSString *const DKSmartFeedFilterAdKey;
extern NSString *const DKSmartFeedFilterPromotionVideoKey;
extern NSString *const DKSmartFeedFilterEcommerceCardKey;
extern NSString *const DKSmartFeedFilterSpecialCardKey;
extern NSString *const DKSmartFeedFilterMusicCardKey;
extern NSString *const DKSmartFeedFilterArticleKey;
extern NSString *const DKSmartFeedFilterMerchantNoteKey;
extern NSString *const DKSmartFeedFilterFriendRecommendKey;

// 作者与关键词前缀
extern NSString *const DKSmartFeedWhitelistPrefix;
extern NSString *const DKSmartFeedBlacklistPrefix;
extern NSString *const DKSmartFeedKeywordRulePrefix;

// 数据阈值键（0 表示未启用该项限制）
extern NSString *const DKSmartFeedMinPlaysKey;
extern NSString *const DKSmartFeedMaxPlaysKey;
extern NSString *const DKSmartFeedMinLikesKey;
extern NSString *const DKSmartFeedMaxLikesKey;
extern NSString *const DKSmartFeedMinDurationSecKey;
extern NSString *const DKSmartFeedMaxDurationSecKey;

// 已观看过滤键
extern NSString *const DKSmartFeedWatchedEnabledKey;
extern NSString *const DKSmartFeedWatchedRatioPercentKey;
extern NSString *const DKSmartFeedWatchedCapacityKey;
extern NSString *const DKSmartFeedWatchedRetentionDaysKey;
extern NSString *const DKSmartFeedWatchedStorageKey; // 纯本地运行记录，不随备份上传

// 场景开关前缀（值：0 关闭 / 1 开启；推荐流默认 1，其余默认按用户选择）
extern NSString *const DKSmartFeedSceneEnabledPrefix;

NSArray<DKSettingsValue *> *DKSmartFeedBackupValues(void);
NSString *DKSmartFeedSceneEnabledKey(DKSmartFeedScene scene);
NSString *DKSmartFeedContentTypeTitle(DKSmartFeedContentType type);
NSString *DKSmartFeedFilterDiagnostics(void);

/// 供现有批次过滤（DKContentFilterRules.m）协调白名单用：纯只读检查。
BOOL DKSmartFeedIsWhitelistedAuthor(NSString * _Nullable uid, NSString * _Nullable secUID);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END

#endif /* DKSmartFeedFilter_h */
