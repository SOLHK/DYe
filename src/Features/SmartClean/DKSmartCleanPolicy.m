#import "DKSmartCleanPolicy.h"
#import "DKKeys.h"

#import <math.h>
#import <os/lock.h>

NSString *const DKSmartCleanSettingsKey = @"DYKillerSmartCleanSettings";
NSString *const DKSmartCleanEnabledKey = @"DYKillerSmartClean.enabled";
NSString *const DKSmartCleanModeKey = @"DYKillerSmartClean.mode";
NSString *const DKSmartCleanLastActiveModeKey = @"DYKillerSmartClean.lastActiveMode";
NSString *const DKSmartCleanSelectionKey = @"DYKillerSmartClean.sceneSelection";
NSString *const DKSmartCleanManualSceneKey = @"DYKillerSmartClean.manualScene";

static NSString *const kSchemaKey = @"DYKillerSmartClean.schemaVersion";
static NSInteger const kSchemaVersionLegacy = 1;
static NSInteger const kSchemaVersionCurrent = 2;

// v2: 自定义配置独立存储，不再与轻量 / 沉浸预设共用同一覆盖字典。
static NSString *const kCustomVisibilityPrefix = @"DYKillerSmartClean.custom.visibility.";
static NSString *const kCustomOpacityPrefix = @"DYKillerSmartClean.custom.opacity.";
// v1 历史前缀：仅用于幂等迁移与兼容旧备份导入。
static NSString *const kLegacyVisibilityPrefix = @"DYKillerSmartClean.visibility.";
static NSString *const kLegacyOpacityPrefix = @"DYKillerSmartClean.opacity.";

static NSString *DKSmartCleanSceneID(DKSmartCleanScene scene) {
    switch (scene) {
        case DKSmartCleanSceneHome: return @"home";
        case DKSmartCleanSceneFollowing: return @"following";
        case DKSmartCleanScenePhoto: return @"photo";
        case DKSmartCleanSceneLivePreview: return @"live-preview";
        case DKSmartCleanSceneSearch: return @"search";
        case DKSmartCleanSceneProfile: return @"profile";
        case DKSmartCleanSceneDetail: return @"detail";
        case DKSmartCleanSceneComments: return @"comments";
        case DKSmartCleanSceneFriends: return @"friends";
        default: return nil;
    }
}

NSArray<NSNumber *> *DKSmartCleanSupportedScenes(void) {
    // The manual selector stores this list's one-based index. Append new entries only.
    return @[ @(DKSmartCleanSceneHome), @(DKSmartCleanScenePhoto), @(DKSmartCleanSceneLivePreview),
              @(DKSmartCleanSceneSearch), @(DKSmartCleanSceneProfile), @(DKSmartCleanSceneDetail),
              @(DKSmartCleanSceneComments), @(DKSmartCleanSceneFriends), @(DKSmartCleanSceneFollowing) ];
}

NSString *DKSmartCleanSceneTitle(DKSmartCleanScene scene) {
    switch (scene) {
        case DKSmartCleanSceneHome: return @"首页推荐";
        case DKSmartCleanSceneFollowing: return @"关注流";
        case DKSmartCleanScenePhoto: return @"图文";
        case DKSmartCleanSceneLivePreview: return @"直播预览";
        case DKSmartCleanSceneSearch: return @"搜索中间页";
        case DKSmartCleanSceneProfile: return @"自己的主页";
        case DKSmartCleanSceneDetail: return @"作品详情";
        case DKSmartCleanSceneComments: return @"评论展开";
        case DKSmartCleanSceneFriends: return @"朋友页";
        default: return @"未识别";
    }
}

NSArray<NSString *> *DKSmartCleanComponentsForScene(DKSmartCleanScene scene) {
    static NSDictionary<NSNumber *, NSArray<NSString *> *> *components;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray<NSString *> *feed = @[
            @"feed.author", @"feed.caption", @"feed.timestamp", @"feed.author-tags",
            @"feed.promotion", @"feed.external-diversion", @"feed.related-search",
            @"feed.collection", @"feed.music-info", @"feed.featured-recommendation",
            @"feed.recommend-count", @"feed.location",
            @"feed.like", @"feed.comment", @"feed.favorite", @"feed.share", @"feed.music", @"feed.danmaku",
        ];
        NSArray<NSString *> *detail = [@[@"detail.search"] arrayByAddingObjectsFromArray:feed];
        components = @{
            @(DKSmartCleanSceneHome): [@[@"feed.sidebar", @"feed.search"] arrayByAddingObjectsFromArray:feed],
            @(DKSmartCleanSceneFollowing): [@[@"feed.sidebar", @"feed.search"] arrayByAddingObjectsFromArray:feed],
            @(DKSmartCleanScenePhoto): detail,
            @(DKSmartCleanSceneDetail): detail,
            @(DKSmartCleanSceneFriends): [@[@"friends.avatar", @"friends.daily", @"friends.request"] arrayByAddingObjectsFromArray:feed],
            @(DKSmartCleanSceneLivePreview): @[@"live.watermark"],
            @(DKSmartCleanSceneSearch): @[@"search.camera", @"search.rank-footer"],
            @(DKSmartCleanSceneProfile): @[@"profile.add-friend", @"profile.visitor", @"profile.search", @"profile.sidebar"],
            @(DKSmartCleanSceneComments): @[
                @"feed.search", @"detail.search", @"comments.search-tag", @"comments.music-tag",
                @"comments.location-tag", @"comments.game-tag", @"comments.series-tag", @"comments.drama-tag",
            ],
        };
    });
    return components[@(scene)] ?: @[];
}

NSString *DKSmartCleanComponentTitle(NSString *component) {
    static NSDictionary<NSString *, NSString *> *titles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        titles = @{
            @"feed.sidebar": @"侧栏入口", @"feed.search": @"首页搜索入口", @"feed.author": @"作者昵称",
            @"feed.caption": @"标题与简介", @"feed.timestamp": @"发布时间与地区", @"feed.author-tags": @"作者辅助标签",
            @"feed.promotion": @"已识别的商业推广与购物",
            @"feed.external-diversion": @"外部平台与小程序导流",
            @"feed.featured-recommendation": @"推荐抖音精选内容",
            @"feed.recommend-count": @"视频推荐人数入口", @"feed.location": @"视频地点及榜单入口",
            @"feed.related-search": @"相关搜索", @"feed.collection": @"合集栏",
            @"feed.music-info": @"文案下方的去汽水听", @"feed.like": @"点赞", @"feed.comment": @"评论",
            @"feed.favorite": @"收藏", @"feed.share": @"分享", @"feed.music": @"右侧音乐圆钮",
            @"feed.danmaku": @"弹幕按钮", @"detail.search": @"作品详情搜索入口",
            @"live.watermark": @"底部暗水印", @"search.camera": @"相机入口", @"search.rank-footer": @"查看完整榜单",
            @"profile.add-friend": @"添加好友入口", @"profile.visitor": @"访客入口", @"profile.search": @"主页搜索入口",
            @"profile.sidebar": @"主页侧栏入口", @"friends.avatar": @"日常相机入口", @"friends.daily": @"限时日常入口",
            @"friends.request": @"朋友申请入口", @"comments.search-tag": @"评论顶部搜索标签",
            @"comments.music-tag": @"评论顶部汽水音乐标签", @"comments.location-tag": @"评论顶部地点标签",
            @"comments.game-tag": @"评论顶部游戏标签", @"comments.series-tag": @"评论顶部合集标签",
            @"comments.drama-tag": @"评论顶部电视剧标签",
        };
    });
    return titles[component] ?: component;
}

BOOL DKSmartCleanComponentAllowsOpacity(NSString *component) {
    return [component isEqualToString:@"feed.timestamp"] || [component isEqualToString:@"live.watermark"];
}

BOOL DKSmartCleanComponentCollapsesLayout(NSString *component) {
    static NSSet<NSString *> *collapsible;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // 仅确认的独立辅助行允许收拢占位；作者行/文案行/混合行与右侧核心按钮不收拢父栈。
        collapsible = [NSSet setWithArray:@[
            @"feed.featured-recommendation", @"feed.recommend-count", @"feed.location",
            @"feed.promotion",
            @"feed.external-diversion",
            @"feed.related-search",
            @"feed.timestamp",
            @"feed.danmaku",
            @"feed.music-info",
        ]];
    });
    return component.length && [collapsible containsObject:component];
}

BOOL DKSmartCleanIsPersistentFeedBadge(NSString *component) {
    return [component isEqualToString:@"feed.featured-recommendation"]
        || [component isEqualToString:@"feed.recommend-count"] || [component isEqualToString:@"feed.location"];
}

BOOL DKSmartCleanComponentIsImmersiveCore(DKSmartCleanScene scene, NSString *component) {
    if (!component.length) return NO;
    // 图文场景采用保守静态精简，不把正文/互动按视频自动收起。
    if (scene != DKSmartCleanSceneHome && scene != DKSmartCleanSceneFollowing
        && scene != DKSmartCleanSceneDetail && scene != DKSmartCleanSceneFriends) {
        return NO;
    }
    static NSSet<NSString *> *core;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        core = [NSSet setWithArray:@[
            @"feed.author", @"feed.caption",
            @"feed.like", @"feed.comment", @"feed.favorite", @"feed.share",
            @"feed.search", @"detail.search",
        ]];
    });
    return [core containsObject:component];
}

NSString *DKSmartCleanCategoryForCatalogIdentifier(NSString *identifier) {
    if (![identifier isKindOfClass:NSString.class] || !identifier.length) return nil;
    if ([identifier isEqualToString:@"poi_poi"]) return @"feed.location";
    if ([identifier isEqualToString:@"AWEPlayInteractionLearnMoreLynxTopElement"]
        || [identifier isEqualToString:@"ec_shop"]
        || [identifier isEqualToString:@"enterprise_egame"]
        || [identifier isEqualToString:@"entertainment_product"]) {
        return @"feed.promotion";
    }
    if ([identifier isEqualToString:@"microapp_anchor"]
        || [identifier hasPrefix:@"microapp_anchor:"]
        || [identifier isEqualToString:@"openplatform_anchor"]
        || [identifier hasPrefix:@"openplatform_anchor:"]
        || [identifier isEqualToString:@"music_star"]
        || [identifier isEqualToString:@"game_microgame"]
        || [identifier isEqualToString:@"game_pad"]
        || [identifier isEqualToString:@"kesong_point"]) {
        return @"feed.external-diversion";
    }
    if ([identifier isEqualToString:@"related_search_anchor"]) return @"feed.related-search";
    if ([identifier isEqualToString:@"playlet_bar"]
        || [identifier isEqualToString:@"mix_bar"]
        || [identifier isEqualToString:@"compilation_detail"]) {
        return @"feed.collection";
    }
    return nil;
}

static NSString *DKSmartCleanComponentKey(NSString *prefix, DKSmartCleanScene scene, NSString *component) {
    NSString *sceneID = DKSmartCleanSceneID(scene);
    if (!sceneID.length || !component.length) return @"";
    return [NSString stringWithFormat:@"%@%@.%@", prefix, sceneID, component];
}

NSString *DKSmartCleanVisibilityKey(DKSmartCleanScene scene, NSString *component) {
    return DKSmartCleanComponentKey(kCustomVisibilityPrefix, scene, component);
}

NSString *DKSmartCleanOpacityKey(DKSmartCleanScene scene, NSString *component) {
    return DKSmartCleanComponentKey(kCustomOpacityPrefix, scene, component);
}

NSString *DKSmartCleanLegacyVisibilityKey(DKSmartCleanScene scene, NSString *component) {
    return DKSmartCleanComponentKey(kLegacyVisibilityPrefix, scene, component);
}

NSString *DKSmartCleanLegacyOpacityKey(DKSmartCleanScene scene, NSString *component) {
    return DKSmartCleanComponentKey(kLegacyOpacityPrefix, scene, component);
}

NSArray<DKSettingsValue *> *DKSmartCleanBackupValues(void) {
    return @[
        [DKSettingsValue boolWithKey:DKSmartCleanEnabledKey],
        [DKSettingsValue integerWithKey:DKSmartCleanModeKey minimum:DKSmartCleanModeNative maximum:DKSmartCleanModeCustom],
        [DKSettingsValue integerWithKey:DKSmartCleanSelectionKey minimum:0 maximum:1],
        [DKSettingsValue integerWithKey:DKSmartCleanManualSceneKey minimum:0 maximum:DKSmartCleanSupportedScenes().count],
        [DKSettingsValue integerWithKey:kSchemaKey minimum:kSchemaVersionLegacy maximum:kSchemaVersionCurrent],
        [DKSettingsValue integerMapWithPrefix:kCustomVisibilityPrefix minimum:DKSmartCleanVisibilityInherit maximum:DKSmartCleanVisibilityHide],
        [DKSettingsValue integerMapWithPrefix:kCustomOpacityPrefix minimum:0 maximum:100],
        [DKSettingsValue integerMapWithPrefix:kLegacyVisibilityPrefix minimum:DKSmartCleanVisibilityInherit maximum:DKSmartCleanVisibilityHide],
        [DKSettingsValue integerMapWithPrefix:kLegacyOpacityPrefix minimum:0 maximum:100],
        [DKSettingsValue integerWithKey:DKSmartCleanLastActiveModeKey minimum:DKSmartCleanModeLight maximum:DKSmartCleanModeCustom],
    ];
}

static NSInteger DKSmartCleanInteger(id raw, NSInteger low, NSInteger high, NSInteger fallback) {
    if (![raw isKindOfClass:NSNumber.class]) return fallback;
    double value = [raw doubleValue];
    if (!isfinite(value) || value < low || value > high || floor(value) != value) return fallback;
    return (NSInteger)value;
}

BOOL DKSmartCleanMigrateStoreIfNeeded(id<DKSettingsStore> store) {
    if (!store) return NO;
    id rawVersion = [store objectForKey:kSchemaKey];
    NSInteger version = rawVersion ? DKSmartCleanInteger(rawVersion, 0, 10000, -1) : 0;
    if (version > kSchemaVersionCurrent || version < 0) return NO;

    BOOL migrated = NO;
    NSArray<NSString *> *legacyVis = [store dk_keysWithPrefix:kLegacyVisibilityPrefix];
    for (NSString *oldKey in legacyVis) {
        NSString *suffix = [oldKey substringFromIndex:kLegacyVisibilityPrefix.length];
        if (!suffix.length) continue;
        NSString *newKey = [kCustomVisibilityPrefix stringByAppendingString:suffix];
        if (![store objectForKey:newKey]) {
            id raw = [store objectForKey:oldKey];
            NSInteger val = DKSmartCleanInteger(raw, DKSmartCleanVisibilityInherit, DKSmartCleanVisibilityHide, -1);
            if (val >= DKSmartCleanVisibilityInherit) {
                [store setObject:@(val) forKey:newKey];
                migrated = YES;
            }
        }
        [store removeObjectForKey:oldKey];
        migrated = YES;
    }

    NSArray<NSString *> *legacyOp = [store dk_keysWithPrefix:kLegacyOpacityPrefix];
    for (NSString *oldKey in legacyOp) {
        NSString *suffix = [oldKey substringFromIndex:kLegacyOpacityPrefix.length];
        if (!suffix.length) continue;
        NSString *newKey = [kCustomOpacityPrefix stringByAppendingString:suffix];
        if (![store objectForKey:newKey]) {
            id raw = [store objectForKey:oldKey];
            NSInteger val = DKSmartCleanInteger(raw, 0, 100, -1);
            if (val >= 0) {
                [store setObject:@(val) forKey:newKey];
                migrated = YES;
            }
        }
        [store removeObjectForKey:oldKey];
        migrated = YES;
    }

    NSInteger mode = DKSmartCleanInteger([store objectForKey:DKSmartCleanModeKey],
                                         DKSmartCleanModeNative, DKSmartCleanModeCustom, DKSmartCleanModeNative);
    if (mode != DKSmartCleanModeNative && ![store objectForKey:DKSmartCleanLastActiveModeKey]) {
        [store setObject:@(mode) forKey:DKSmartCleanLastActiveModeKey];
        migrated = YES;
    }

    if (version == kSchemaVersionLegacy || migrated) {
        [store setObject:@(kSchemaVersionCurrent) forKey:kSchemaKey];
        return YES;
    }
    return NO;
}

void DKSmartCleanApplyModeSelection(id<DKSettingsStore> store, DKSmartCleanMode mode) {
    if (!store) return;
    if (mode < DKSmartCleanModeNative || mode > DKSmartCleanModeCustom) mode = DKSmartCleanModeNative;
    DKSmartCleanMigrateStoreIfNeeded(store);
    [store setObject:@(kSchemaVersionCurrent) forKey:kSchemaKey];
    [store setObject:@(mode) forKey:DKSmartCleanModeKey];
    if (mode != DKSmartCleanModeNative) {
        [store setObject:@(YES) forKey:DKSmartCleanEnabledKey];
        [store setObject:@(mode) forKey:DKSmartCleanLastActiveModeKey];
    }
    if (store == (id)NSUserDefaults.standardUserDefaults) DKSmartCleanConfigurationDidChange();
}

void DKSmartCleanApplyMasterEnabled(id<DKSettingsStore> store, BOOL enabled) {
    if (!store) return;
    DKSmartCleanMigrateStoreIfNeeded(store);
    [store setObject:@(kSchemaVersionCurrent) forKey:kSchemaKey];
    [store setObject:@(enabled) forKey:DKSmartCleanEnabledKey];
    if (enabled) {
        NSInteger mode = DKSmartCleanInteger([store objectForKey:DKSmartCleanModeKey],
                                             DKSmartCleanModeNative, DKSmartCleanModeCustom, DKSmartCleanModeNative);
        if (mode == DKSmartCleanModeNative) {
            NSInteger last = DKSmartCleanInteger([store objectForKey:DKSmartCleanLastActiveModeKey],
                                                 DKSmartCleanModeLight, DKSmartCleanModeCustom, DKSmartCleanModeLight);
            [store setObject:@(last) forKey:DKSmartCleanModeKey];
        }
    }
    if (store == (id)NSUserDefaults.standardUserDefaults) DKSmartCleanConfigurationDidChange();
}

@interface DKSmartCleanPolicy : NSObject
@property (nonatomic) BOOL enabled;
@property (nonatomic) BOOL automatic;
@property (nonatomic) BOOL showPhotoPublishInfo;
@property (nonatomic) DKSmartCleanMode mode;
@property (nonatomic) DKSmartCleanMode lastActiveMode;
@property (nonatomic) DKSmartCleanScene manualScene;
@property (nonatomic, copy) NSDictionary<NSNumber *, NSDictionary<NSString *, NSNumber *> *> *customVisibilityByScene;
@property (nonatomic, copy) NSDictionary<NSNumber *, NSDictionary<NSString *, NSNumber *> *> *customOpacityByScene;
@end

@implementation DKSmartCleanPolicy
@end

static id DKReadCustomOrLegacy(id<DKSettingsStore> store, NSString *customKey, NSString *legacyKey) {
    id val = [store objectForKey:customKey];
    if (val != nil) return val;
    return [store objectForKey:legacyKey];
}

static DKSmartCleanPolicy *DKSmartCleanLoadPolicy(id<DKSettingsStore> store) {
    DKSmartCleanPolicy *policy = [[DKSmartCleanPolicy alloc] init];
    policy.automatic = YES;
    policy.lastActiveMode = DKSmartCleanModeLight;
    id version = [store objectForKey:kSchemaKey];
    if (version) {
        NSInteger parsed = DKSmartCleanInteger(version, kSchemaVersionLegacy, kSchemaVersionCurrent, 0);
        if (parsed != kSchemaVersionLegacy && parsed != kSchemaVersionCurrent) return policy;
    }

    policy.enabled = DKSmartCleanInteger([store objectForKey:DKSmartCleanEnabledKey], 0, 1, 0) == 1;
    policy.mode = DKSmartCleanInteger([store objectForKey:DKSmartCleanModeKey], DKSmartCleanModeNative,
                                      DKSmartCleanModeCustom, DKSmartCleanModeNative);
    policy.lastActiveMode = DKSmartCleanInteger([store objectForKey:DKSmartCleanLastActiveModeKey],
                                                DKSmartCleanModeLight, DKSmartCleanModeCustom,
                                                (policy.mode != DKSmartCleanModeNative) ? policy.mode : DKSmartCleanModeLight);
    policy.automatic = DKSmartCleanInteger([store objectForKey:DKSmartCleanSelectionKey], 0, 1, 0) == 0;

    NSArray<NSNumber *> *scenes = DKSmartCleanSupportedScenes();
    NSInteger manual = DKSmartCleanInteger([store objectForKey:DKSmartCleanManualSceneKey], 0, scenes.count, 0);
    if (manual > 0) policy.manualScene = scenes[(NSUInteger)manual - 1].integerValue;
    if (!policy.enabled || policy.mode == DKSmartCleanModeNative) return policy;

    // 仅 Custom 模式读取逐场景/逐组件自定义配置；Light / Immersive 使用独立版本化预设，互不污染。
    if (policy.mode != DKSmartCleanModeCustom) {
        policy.showPhotoPublishInfo = DKSmartCleanInteger([store objectForKey:DKKeyPublishTimeEnabled], 0, 1, 0)
            || DKSmartCleanInteger([store objectForKey:DKKeyPublishLocationEnabled], 0, 1, 0);
        return policy;
    }

    NSMutableDictionary<NSNumber *, NSDictionary<NSString *, NSNumber *> *> *visibilityByScene = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSDictionary<NSString *, NSNumber *> *> *opacityByScene = [NSMutableDictionary dictionary];
    for (NSNumber *item in scenes) {
        DKSmartCleanScene scene = item.integerValue;
        if (!policy.automatic && scene != policy.manualScene) continue;
        NSMutableDictionary<NSString *, NSNumber *> *visibilityRules = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, NSNumber *> *opacityRules = [NSMutableDictionary dictionary];
        for (NSString *component in DKSmartCleanComponentsForScene(scene)) {
            id rawVis = DKReadCustomOrLegacy(store, DKSmartCleanVisibilityKey(scene, component),
                                             DKSmartCleanLegacyVisibilityKey(scene, component));
            NSInteger visibility = DKSmartCleanInteger(rawVis, DKSmartCleanVisibilityInherit,
                                                       DKSmartCleanVisibilityHide, DKSmartCleanVisibilityInherit);
            if (visibility != DKSmartCleanVisibilityInherit) visibilityRules[component] = @(visibility);
            if (DKSmartCleanComponentAllowsOpacity(component)) {
                id rawOp = DKReadCustomOrLegacy(store, DKSmartCleanOpacityKey(scene, component),
                                                DKSmartCleanLegacyOpacityKey(scene, component));
                NSInteger opacity = DKSmartCleanInteger(rawOp, 0, 100, 100);
                if (opacity < 100) opacityRules[component] = @(opacity);
            }
        }
        if (visibilityRules.count) visibilityByScene[item] = [visibilityRules copy];
        if (opacityRules.count) opacityByScene[item] = [opacityRules copy];
    }
    policy.customVisibilityByScene = visibilityByScene;
    policy.customOpacityByScene = opacityByScene;
    return policy;
}

static os_unfair_lock gPolicyLock = OS_UNFAIR_LOCK_INIT;
static DKSmartCleanPolicy *sPolicy;
static NSUInteger gPolicyConfigVersion = 1;

static DKSmartCleanPolicy *DKSmartCleanActivePolicy(void) {
    // A playback hook may be the first reader, before any settings page exists.
    static dispatch_once_t once;
    dispatch_once(&once, ^{ DKSmartCleanPolicyEnsureSchema(); });
    os_unfair_lock_lock(&gPolicyLock);
    if (!sPolicy) sPolicy = DKSmartCleanLoadPolicy(NSUserDefaults.standardUserDefaults);
    DKSmartCleanPolicy *result = sPolicy;
    os_unfair_lock_unlock(&gPolicyLock);
    return result;
}

NSUInteger DKSmartCleanConfigVersion(void) {
    os_unfair_lock_lock(&gPolicyLock);
    NSUInteger v = gPolicyConfigVersion;
    os_unfair_lock_unlock(&gPolicyLock);
    return v;
}

void DKSmartCleanPolicyInvalidate(void) {
    os_unfair_lock_lock(&gPolicyLock);
    sPolicy = nil;
    gPolicyConfigVersion++;
    os_unfair_lock_unlock(&gPolicyLock);
}

void DKSmartCleanPolicyEnsureSchema(void) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    BOOL changed = DKSmartCleanMigrateStoreIfNeeded(store);
    if (![store objectForKey:kSchemaKey]) {
        [store setInteger:kSchemaVersionCurrent forKey:kSchemaKey];
        changed = YES;
    }
    if (changed) DKSmartCleanPolicyInvalidate();
}

BOOL DKSmartCleanEnabled(void) { return DKSmartCleanActivePolicy().enabled; }
BOOL DKSmartCleanAutomaticEnabled(void) { return DKSmartCleanActivePolicy().automatic; }
DKSmartCleanScene DKSmartCleanManualScene(void) { return DKSmartCleanActivePolicy().manualScene; }
DKSmartCleanMode DKSmartCleanCurrentMode(void) { return DKSmartCleanActivePolicy().mode; }
DKSmartCleanMode DKSmartCleanLastActiveMode(void) { return DKSmartCleanActivePolicy().lastActiveMode; }

// 轻量预设矩阵：精简已确认的商业推广、外部导流、相关搜索、作者辅助标签、发布时间与地区、
// 右侧纯装饰音乐圆盘、弹幕入口及额外音乐导流；保留作者昵称、主要文案、四大互动、全屏与合集。
static BOOL DKSmartCleanLightPresetHides(DKSmartCleanScene scene, NSString *component) {
    static NSSet<NSString *> *feedLight;
    static NSSet<NSString *> *otherLight;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        feedLight = [NSSet setWithArray:@[
            @"feed.featured-recommendation", @"feed.recommend-count", @"feed.location",
            @"feed.promotion",
            @"feed.external-diversion",
            @"feed.related-search",
            @"feed.author-tags",
            @"feed.timestamp",
            @"feed.music",
            @"feed.danmaku",
            @"feed.music-info",
        ]];
        otherLight = [NSSet setWithArray:@[
            @"live.watermark",
            @"search.rank-footer",
            @"profile.visitor",
            @"comments.search-tag",
            @"comments.music-tag",
        ]];
    });
    if (scene == DKSmartCleanSceneHome || scene == DKSmartCleanSceneFollowing || scene == DKSmartCleanScenePhoto
        || scene == DKSmartCleanSceneDetail || scene == DKSmartCleanSceneFriends) {
        return [feedLight containsObject:component];
    }
    return [otherLight containsObject:component];
}

// 沉浸基础层（在轻量基础上额外常驻精简的非核心外围入口）。
static BOOL DKSmartCleanImmersiveBaseHides(DKSmartCleanScene scene, NSString *component) {
    if (DKSmartCleanLightPresetHides(scene, component)) return YES;
    static NSSet<NSString *> *immersiveBase;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        immersiveBase = [NSSet setWithArray:@[
            @"feed.sidebar",
            @"friends.daily",
            @"comments.location-tag",
            @"comments.game-tag",
            @"comments.series-tag",
            @"comments.drama-tag",
        ]];
    });
    return [immersiveBase containsObject:component];
}

static DKSmartCleanRule DKSmartCleanResolvePolicyForState(DKSmartCleanPolicy *policy,
                                                          DKSmartCleanScene scene,
                                                          NSString *component,
                                                          BOOL immersiveCoreActive) {
    DKSmartCleanRule rule = { DKSmartCleanVisibilityInherit, 1.0, DKSmartCleanRuleSourceNone, NO };
    if (!policy.enabled || policy.mode == DKSmartCleanModeNative || !component.length
        || (!policy.automatic && scene != policy.manualScene)
        || ![DKSmartCleanComponentsForScene(scene) containsObject:component]) {
        return rule;
    }

    // 图文没有视频的临时显示阶段。预设应保留用户主动开启的发布行，单独定制的隐藏与透明度仍生效。
    if (scene == DKSmartCleanScenePhoto && policy.showPhotoPublishInfo
        && [component isEqualToString:@"feed.timestamp"]) return rule;

    if (policy.mode == DKSmartCleanModeLight) {
        if (DKSmartCleanLightPresetHides(scene, component)) {
            rule.visibility = DKSmartCleanVisibilityHide;
            rule.source = DKSmartCleanRuleSourcePresetLight;
            rule.collapsesLayout = DKSmartCleanComponentCollapsesLayout(component);
        }
        return rule;
    }

    if (policy.mode == DKSmartCleanModeImmersive) {
        // 播放页临时显示时恢复普通控件；三种已识别的推荐/地点入口在两种净化预设中常驻收拢。
        BOOL videoScene = scene == DKSmartCleanSceneHome || scene == DKSmartCleanSceneFollowing
            || scene == DKSmartCleanSceneDetail || scene == DKSmartCleanSceneFriends;
        BOOL persistentBadge = DKSmartCleanIsPersistentFeedBadge(component);
        if (videoScene && !immersiveCoreActive && !persistentBadge) return rule;
        if (DKSmartCleanImmersiveBaseHides(scene, component)) {
            rule.visibility = DKSmartCleanVisibilityHide;
            rule.source = DKSmartCleanRuleSourcePresetImmersiveBase;
            rule.collapsesLayout = (!videoScene || persistentBadge) && DKSmartCleanComponentCollapsesLayout(component);
            return rule;
        }
        if (immersiveCoreActive && DKSmartCleanComponentIsImmersiveCore(scene, component)) {
            rule.visibility = DKSmartCleanVisibilityHide;
            rule.source = DKSmartCleanRuleSourcePresetImmersiveCore;
            // 沉浸核心层（作者/文案/互动）支持即时召回，保留布局基线避免召回时信息区跳位。
            rule.collapsesLayout = NO;
            return rule;
        }
        return rule;
    }

    // DKSmartCleanModeCustom：严格只应用自定义配置，不暗中叠加轻量或沉浸预设。
    NSNumber *sceneKey = @(scene);
    NSNumber *visibility = policy.customVisibilityByScene[sceneKey][component];
    NSNumber *opacity = policy.customOpacityByScene[sceneKey][component];
    if (visibility) {
        rule.visibility = visibility.integerValue;
        rule.source = DKSmartCleanRuleSourceCustom;
        if (rule.visibility == DKSmartCleanVisibilityHide) {
            rule.collapsesLayout = DKSmartCleanComponentCollapsesLayout(component);
        }
    }
    if (opacity) {
        rule.opacity = opacity.doubleValue / 100.0;
        if (rule.source == DKSmartCleanRuleSourceNone) rule.source = DKSmartCleanRuleSourceCustom;
    }
    return rule;
}

DKSmartCleanRule DKSmartCleanResolveForState(DKSmartCleanScene scene, NSString *component, BOOL immersiveCoreActive) {
    return DKSmartCleanResolvePolicyForState(DKSmartCleanActivePolicy(), scene, component, immersiveCoreActive);
}

DKSmartCleanRule DKSmartCleanResolve(DKSmartCleanScene scene, NSString *component) {
    return DKSmartCleanResolvePolicyForState(DKSmartCleanActivePolicy(), scene, component, NO);
}

DKSmartCleanRule DKSmartCleanResolveWithStoreForState(id<DKSettingsStore> store, DKSmartCleanScene scene,
                                                      NSString *component, BOOL immersiveCoreActive) {
    return DKSmartCleanResolvePolicyForState(DKSmartCleanLoadPolicy(store), scene, component, immersiveCoreActive);
}

DKSmartCleanRule DKSmartCleanResolveWithStore(id<DKSettingsStore> store, DKSmartCleanScene scene, NSString *component) {
    return DKSmartCleanResolvePolicyForState(DKSmartCleanLoadPolicy(store), scene, component, NO);
}

void DKSmartCleanPolicyResetScene(DKSmartCleanScene scene) {
    NSString *identifier = DKSmartCleanSceneID(scene);
    if (!identifier) return;
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    for (NSString *prefix in @[kCustomVisibilityPrefix, kCustomOpacityPrefix, kLegacyVisibilityPrefix, kLegacyOpacityPrefix]) {
        NSString *scope = [NSString stringWithFormat:@"%@%@.", prefix, identifier];
        for (NSString *key in [store dk_keysWithPrefix:scope]) [store removeObjectForKey:key];
    }
}

void DKSmartCleanPolicyResetAll(void) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    for (DKSettingsValue *value in DKSmartCleanBackupValues()) {
        if (value.kind == DKSettingsValueKindIntegerMap) [value writeValue:@{} toStore:store];
        else [store removeObjectForKey:value.key];
    }
}
