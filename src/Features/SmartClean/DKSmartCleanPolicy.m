#import "DKSmartCleanPolicy.h"

#import <math.h>

NSString *const DKSmartCleanSettingsKey = @"DYKillerSmartCleanSettings";
NSString *const DKSmartCleanEnabledKey = @"DYKillerSmartClean.enabled";
NSString *const DKSmartCleanModeKey = @"DYKillerSmartClean.mode";
NSString *const DKSmartCleanSelectionKey = @"DYKillerSmartClean.sceneSelection";
NSString *const DKSmartCleanManualSceneKey = @"DYKillerSmartClean.manualScene";

static NSString *const kSchemaKey = @"DYKillerSmartClean.schemaVersion";
static NSInteger const kSchemaVersion = 1;
static NSString *const kVisibilityPrefix = @"DYKillerSmartClean.visibility.";
static NSString *const kOpacityPrefix = @"DYKillerSmartClean.opacity.";

static NSString *DKSmartCleanSceneID(DKSmartCleanScene scene) {
    switch (scene) {
        case DKSmartCleanSceneHome: return @"home";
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
    // The manual selector stores this list's one-based index. Append new entries.
    return @[ @(DKSmartCleanSceneHome), @(DKSmartCleanScenePhoto), @(DKSmartCleanSceneLivePreview),
              @(DKSmartCleanSceneSearch), @(DKSmartCleanSceneProfile), @(DKSmartCleanSceneDetail),
              @(DKSmartCleanSceneComments), @(DKSmartCleanSceneFriends) ];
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
            @"feed.promotion", @"feed.related-search", @"feed.collection", @"feed.music-info",
            @"feed.like", @"feed.comment", @"feed.favorite", @"feed.share", @"feed.music", @"feed.danmaku",
        ];
        NSArray<NSString *> *detail = [@[@"detail.search"] arrayByAddingObjectsFromArray:feed];
        components = @{
            @(DKSmartCleanSceneHome): [@[@"feed.sidebar", @"feed.search"] arrayByAddingObjectsFromArray:feed],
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
            @"feed.promotion": @"已识别的商品与推广", @"feed.related-search": @"相关搜索", @"feed.collection": @"合集栏",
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

static NSString *DKSmartCleanComponentKey(NSString *prefix, DKSmartCleanScene scene, NSString *component) {
    return [NSString stringWithFormat:@"%@%@.%@", prefix, DKSmartCleanSceneID(scene), component];
}

NSString *DKSmartCleanVisibilityKey(DKSmartCleanScene scene, NSString *component) {
    return DKSmartCleanComponentKey(kVisibilityPrefix, scene, component);
}

NSString *DKSmartCleanOpacityKey(DKSmartCleanScene scene, NSString *component) {
    return DKSmartCleanComponentKey(kOpacityPrefix, scene, component);
}

NSArray<DKSettingsValue *> *DKSmartCleanBackupValues(void) {
    return @[
        [DKSettingsValue boolWithKey:DKSmartCleanEnabledKey],
        [DKSettingsValue integerWithKey:DKSmartCleanModeKey minimum:DKSmartCleanModeNative maximum:DKSmartCleanModeCustom],
        [DKSettingsValue integerWithKey:DKSmartCleanSelectionKey minimum:0 maximum:1],
        [DKSettingsValue integerWithKey:DKSmartCleanManualSceneKey minimum:0 maximum:DKSmartCleanSupportedScenes().count],
        [DKSettingsValue integerWithKey:kSchemaKey minimum:kSchemaVersion maximum:kSchemaVersion],
        [DKSettingsValue integerMapWithPrefix:kVisibilityPrefix minimum:DKSmartCleanVisibilityInherit maximum:DKSmartCleanVisibilityHide],
        [DKSettingsValue integerMapWithPrefix:kOpacityPrefix minimum:0 maximum:100],
    ];
}

static NSInteger DKSmartCleanInteger(id raw, NSInteger low, NSInteger high, NSInteger fallback) {
    if (![raw isKindOfClass:NSNumber.class]) return fallback;
    double value = [raw doubleValue];
    if (!isfinite(value) || value < low || value > high || floor(value) != value) return fallback;
    return (NSInteger)value;
}

@interface DKSmartCleanPolicy : NSObject
@property (nonatomic) BOOL enabled;
@property (nonatomic) BOOL automatic;
@property (nonatomic) DKSmartCleanMode mode;
@property (nonatomic) DKSmartCleanScene manualScene;
@property (nonatomic, copy) NSDictionary<NSNumber *, NSDictionary<NSString *, NSNumber *> *> *visibilityByScene;
@property (nonatomic, copy) NSDictionary<NSNumber *, NSDictionary<NSString *, NSNumber *> *> *opacityByScene;
@end

@implementation DKSmartCleanPolicy
@end

static DKSmartCleanPolicy *DKSmartCleanLoadPolicy(id<DKSettingsStore> store) {
    DKSmartCleanPolicy *policy = [[DKSmartCleanPolicy alloc] init];
    policy.automatic = YES;
    id version = [store objectForKey:kSchemaKey];
    if (version && DKSmartCleanInteger(version, kSchemaVersion, kSchemaVersion, 0) != kSchemaVersion) return policy;

    policy.enabled = DKSmartCleanInteger([store objectForKey:DKSmartCleanEnabledKey], 0, 1, 0) == 1;
    policy.mode = DKSmartCleanInteger([store objectForKey:DKSmartCleanModeKey], DKSmartCleanModeNative,
                                      DKSmartCleanModeCustom, DKSmartCleanModeNative);
    policy.automatic = DKSmartCleanInteger([store objectForKey:DKSmartCleanSelectionKey], 0, 1, 0) == 0;

    NSArray<NSNumber *> *scenes = DKSmartCleanSupportedScenes();
    NSInteger manual = DKSmartCleanInteger([store objectForKey:DKSmartCleanManualSceneKey], 0, scenes.count, 0);
    if (manual > 0) policy.manualScene = scenes[(NSUInteger)manual - 1].integerValue;
    if (!policy.enabled || policy.mode == DKSmartCleanModeNative) return policy;

    NSMutableDictionary<NSNumber *, NSDictionary<NSString *, NSNumber *> *> *visibilityByScene = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSDictionary<NSString *, NSNumber *> *> *opacityByScene = [NSMutableDictionary dictionary];
    for (NSNumber *item in scenes) {
        DKSmartCleanScene scene = item.integerValue;
        if (!policy.automatic && scene != policy.manualScene) continue;
        NSMutableDictionary<NSString *, NSNumber *> *visibilityRules = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, NSNumber *> *opacityRules = [NSMutableDictionary dictionary];
        for (NSString *component in DKSmartCleanComponentsForScene(scene)) {
            NSString *key = DKSmartCleanVisibilityKey(scene, component);
            NSInteger visibility = DKSmartCleanInteger([store objectForKey:key], DKSmartCleanVisibilityInherit,
                                                        DKSmartCleanVisibilityHide, DKSmartCleanVisibilityInherit);
            if (visibility != DKSmartCleanVisibilityInherit) visibilityRules[component] = @(visibility);
            if (DKSmartCleanComponentAllowsOpacity(component)) {
                key = DKSmartCleanOpacityKey(scene, component);
                NSInteger opacity = DKSmartCleanInteger([store objectForKey:key], 0, 100, 100);
                if (opacity < 100) opacityRules[component] = @(opacity);
            }
        }
        if (visibilityRules.count) visibilityByScene[item] = [visibilityRules copy];
        if (opacityRules.count) opacityByScene[item] = [opacityRules copy];
    }
    policy.visibilityByScene = visibilityByScene;
    policy.opacityByScene = opacityByScene;
    return policy;
}

static DKSmartCleanPolicy *sPolicy;

static DKSmartCleanPolicy *DKSmartCleanActivePolicy(void) {
    @synchronized (DKSmartCleanPolicy.class) {
        if (!sPolicy) sPolicy = DKSmartCleanLoadPolicy(NSUserDefaults.standardUserDefaults);
        return sPolicy;
    }
}

void DKSmartCleanPolicyInvalidate(void) {
    @synchronized (DKSmartCleanPolicy.class) {
        sPolicy = nil;
    }
}

void DKSmartCleanPolicyEnsureSchema(void) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    if (![store objectForKey:kSchemaKey]) [store setInteger:kSchemaVersion forKey:kSchemaKey];
}

BOOL DKSmartCleanEnabled(void) { return DKSmartCleanActivePolicy().enabled; }
BOOL DKSmartCleanAutomaticEnabled(void) { return DKSmartCleanActivePolicy().automatic; }
DKSmartCleanScene DKSmartCleanManualScene(void) { return DKSmartCleanActivePolicy().manualScene; }
DKSmartCleanMode DKSmartCleanCurrentMode(void) { return DKSmartCleanActivePolicy().mode; }

static BOOL DKSmartCleanPresetHides(DKSmartCleanMode mode, NSString *component) {
    if (mode != DKSmartCleanModeLight && mode != DKSmartCleanModeImmersive) return NO;
    static NSSet<NSString *> *light;
    static NSSet<NSString *> *immersive;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        light = [NSSet setWithArray:@[
            @"feed.promotion", @"feed.related-search", @"live.watermark", @"search.rank-footer",
            @"comments.search-tag", @"comments.music-tag",
        ]];
        immersive = [NSSet setWithArray:@[
            @"feed.sidebar", @"feed.author-tags", @"feed.timestamp", @"feed.music-info", @"feed.danmaku",
            @"profile.visitor", @"friends.daily", @"comments.location-tag", @"comments.game-tag",
            @"comments.series-tag", @"comments.drama-tag",
        ]];
    });
    return [light containsObject:component] || (mode == DKSmartCleanModeImmersive && [immersive containsObject:component]);
}

static DKSmartCleanRule DKSmartCleanResolvePolicy(DKSmartCleanPolicy *policy, DKSmartCleanScene scene,
                                                  NSString *component) {
    DKSmartCleanRule rule = { DKSmartCleanVisibilityInherit, 1 };
    if (!policy.enabled || policy.mode == DKSmartCleanModeNative || !component.length
        || (!policy.automatic && scene != policy.manualScene)
        || ![DKSmartCleanComponentsForScene(scene) containsObject:component]) return rule;

    NSNumber *sceneKey = @(scene);
    NSNumber *visibility = policy.visibilityByScene[sceneKey][component];
    NSNumber *opacity = policy.opacityByScene[sceneKey][component];
    if (visibility) rule.visibility = visibility.integerValue;
    else if (DKSmartCleanPresetHides(policy.mode, component)) rule.visibility = DKSmartCleanVisibilityHide;
    if (opacity) rule.opacity = opacity.doubleValue / 100;
    return rule;
}

DKSmartCleanRule DKSmartCleanResolve(DKSmartCleanScene scene, NSString *component) {
    return DKSmartCleanResolvePolicy(DKSmartCleanActivePolicy(), scene, component);
}

DKSmartCleanRule DKSmartCleanResolveWithStore(id<DKSettingsStore> store, DKSmartCleanScene scene, NSString *component) {
    return DKSmartCleanResolvePolicy(DKSmartCleanLoadPolicy(store), scene, component);
}

void DKSmartCleanPolicyResetScene(DKSmartCleanScene scene) {
    NSString *identifier = DKSmartCleanSceneID(scene);
    if (!identifier) return;
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    for (NSString *prefix in @[kVisibilityPrefix, kOpacityPrefix]) {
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
