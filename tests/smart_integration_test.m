//
//  smart_integration_test.m
//  三模块联调集成测试：Smart Feed Filter + Smart Playback + Media/Work Info Export + 共享翻页仲裁 + 统一备份 Schema。
//

#import <Foundation/Foundation.h>
#import <math.h>
#import "DKFeedPagingArbiter.h"
#import "DKSmartFeedFilter.h"
#import "DKSmartPlayback.h"
#import "DKMediaWorkInfoExport.h"
#import "DKSettingsValue.h"

@interface DKIntegrationStore : NSObject <DKSettingsStore>
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *storage;
@end

@implementation DKIntegrationStore
- (instancetype)init {
    if ((self = [super init])) _storage = [NSMutableDictionary dictionary];
    return self;
}
- (id)objectForKey:(NSString *)key { @synchronized (self) { return _storage[key]; } }
- (void)setObject:(id)value forKey:(NSString *)key {
    @synchronized (self) {
        if (value) _storage[key] = value;
        else [_storage removeObjectForKey:key];
    }
}
- (void)removeObjectForKey:(NSString *)key { @synchronized (self) { [_storage removeObjectForKey:key]; } }
- (NSArray<NSString *> *)dk_keysWithPrefix:(NSString *)prefix {
    @synchronized (self) {
        NSMutableArray<NSString *> *keys = [NSMutableArray array];
        for (NSString *k in _storage) if ([k hasPrefix:prefix]) [keys addObject:k];
        return keys;
    }
}
@end

static int gFailures = 0;

static void DKAssert(BOOL condition, NSString *label) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", label.UTF8String);
        gFailures++;
    }
}

int main(void) {
    @autoreleasepool {
        DKIntegrationStore *store = [DKIntegrationStore new];
        DKSmartFeedFilterEngine *filter = [[DKSmartFeedFilterEngine alloc] initWithStore:store];
        DKSmartPlaybackEngine *playback = [[DKSmartPlaybackEngine alloc] initWithStore:store];
        DKFeedPagingArbiter *arbiter = [DKFeedPagingArbiter new];

        // 1. 场景分类全覆盖校验。
        DKAssert(DKSmartFeedSceneClassify(@"homepage_hot", @"AWEFeedTableViewController", NO, NO, NO) == DKSmartFeedSceneRecommend, @"Scene classify recommend");
        DKAssert(DKSmartFeedSceneClassify(@"homepage_follow", @"AWEFeedTableViewController", NO, NO, NO) == DKSmartFeedSceneFollowing, @"Scene classify following");
        DKAssert(DKSmartFeedSceneClassify(@"general_search", @"AWESearchFeedViewController", NO, NO, NO) == DKSmartFeedSceneSearch, @"Scene classify search");
        DKAssert(DKSmartFeedSceneClassify(@"personal_homepage", @"AWEAwemeDetailTableViewController", NO, YES, YES) == DKSmartFeedSceneProfile, @"Scene classify profile");
        DKAssert(DKSmartFeedSceneClassify(@"homepage_familiar", @"AFDFamiliarViewController", YES, NO, NO) == DKSmartFeedSceneFriends, @"Scene classify friends");
        DKAssert(DKSmartFeedSceneClassify(@"chat_detail", @"AWEAwemeDetailTableViewController", NO, YES, NO) == DKSmartFeedSceneDetail, @"Scene classify detail");
        DKAssert(DKSmartFeedSceneClassify(nil, @"UnknownController", NO, NO, NO) == DKSmartFeedSceneUnknown, @"Scene classify unknown");

        // 2. 三模块同时开启：同会话翻页仲裁互斥 + 信息导出互不干扰。
        [store setObject:@YES forKey:DKSmartFeedEnabledKey];
        [store setObject:@(DKSmartFeedExecutionModeAutoSkip) forKey:DKSmartFeedExecutionModeKey];
        [store setObject:@YES forKey:DKSmartFeedFilterAdKey];
        [filter invalidateConfiguration];

        [store setObject:@YES forKey:DKSmartPlaybackEnabledKey];
        [store setObject:@(150) forKey:DKSmartPlaybackDefaultSpeedX100Key];
        [store setObject:@(DKSmartPlaybackEndAutoNext) forKey:DKSmartPlaybackEndBehaviorKey];
        [store setObject:@YES forKey:DKSmartPlaybackSceneKey(DKSmartFeedSceneRecommend)];
        [playback invalidateConfiguration];

        [store setObject:@(DKMediaWorkInfoFormatJSON) forKey:DKMediaInfoExportFormatKey];
        [store setObject:@YES forKey:DKMediaInfoExportVideoEntryKey];
        [store setObject:@YES forKey:DKMediaInfoExportWorkEntryKey];

        // 作品 1：广告命中过滤自动跳过；此时即使播放器同时回调完播自动下一条，也不得产生双翻页！
        DKSmartFeedWorkSnapshot *adSnap = [DKSmartFeedWorkSnapshot new];
        adSnap.awemeID = @"9001";
        adSnap.scene = DKSmartFeedSceneRecommend;
        adSnap.isAd = YES;
        adSnap.contentType = DKSmartFeedContentTypeAd;
        DKSmartFeedDecision *fDec = [filter evaluateSnapshot:adSnap now:1000.0];
        DKAssert(fDec.filtered && fDec.executionMode == DKSmartFeedExecutionModeAutoSkip, @"Ad hits filter auto-skip");

        [arbiter beginWorkSessionWithAwemeID:@"9001" scene:DKSmartFeedSceneRecommend kept:NO];
        DKFeedPagingStopReason reason = DKFeedPagingStopReasonNone;
        DKFeedPagingTicket *filterTicket = [arbiter requestPagingForAwemeID:@"9001" scene:DKSmartFeedSceneRecommend
                                                                     source:DKFeedPagingSourceFilterAutoSkip
                                                                      delay:0.08 outReason:&reason];
        DKAssert(filterTicket != nil, @"Filter auto-skip acquires arbiter ticket");

        DKSmartPlaybackEndDecision *pbDec = [playback evaluatePlaybackEndedForAwemeID:@"9001"
                                                                                scene:DKSmartFeedSceneRecommend
                                                                               isLive:NO isPhoto:NO isSpecialCard:NO
                                                                         activeGuards:DKSmartPlaybackGuardNone
                                                                              arbiter:arbiter];
        DKAssert(pbDec.action == DKSmartPlaybackEndActionFollowNative && pbDec.pagingTicket == nil
                 && [pbDec.reason isEqualToString:@"superseded_by_filter"],
                 @"Playback auto-next cleanly yields to pending Filter auto-skip without double paging");

        // 快速切到作品 2（正常视频）：作品 1 的旧票据立即作废，作品 2 可独立使用 1.5x 倍速 + 自动下一条 + 导出信息。
        [arbiter beginWorkSessionWithAwemeID:@"9002" scene:DKSmartFeedSceneRecommend kept:YES];
        DKAssert(![arbiter beginExecutionForTicket:filterTicket currentRow:0 totalRows:10 outReason:&reason]
                 && reason == DKFeedPagingStopReasonStaleSession,
                 @"Rapid page switch invalidates stale Filter ticket from previous work");

        DKAssert(fabs([playback targetSpeedForAwemeID:@"9002"] - 1.5) < 0.001, @"Work 9002 gets 1.5x speed");
        DKSmartPlaybackEndDecision *pbDec2 = [playback evaluatePlaybackEndedForAwemeID:@"9002"
                                                                                 scene:DKSmartFeedSceneRecommend
                                                                                isLive:NO isPhoto:NO isSpecialCard:NO
                                                                          activeGuards:DKSmartPlaybackGuardNone
                                                                               arbiter:arbiter];
        DKAssert(pbDec2.action == DKSmartPlaybackEndActionScheduleAutoNext && pbDec2.pagingTicket != nil,
                 @"Work 9002 schedules playback auto-next cleanly");

        DKWorkInfoRecord *wRec = [DKWorkInfoRecord new];
        wRec.awemeID = @"9002";
        wRec.workType = @"video";
        wRec.shareURL = @"https://www.douyin.com/video/9002";
        NSString *exported = DKMediaWorkInfoRender(wRec, nil, DKMediaWorkInfoScopeWorkDataOnly, DKMediaInfoExportConfiguredFormat(store));
        DKAssert(exported.length > 0 && !DKMediaWorkInfoContainsSensitiveLeak(exported),
                 @"Info export works cleanly alongside active Filter and Playback");

        // 3. 统一备份值零键冲突与全量规范化检查。
        NSMutableSet<NSString *> *seenKeys = [NSMutableSet set];
        NSMutableArray<DKSettingsValue *> *allBackup = [NSMutableArray array];
        [allBackup addObjectsFromArray:DKSmartFeedBackupValues()];
        [allBackup addObjectsFromArray:DKSmartPlaybackBackupValues()];
        [allBackup addObjectsFromArray:DKMediaInfoExportBackupValues()];
        for (DKSettingsValue *v in allBackup) {
            DKAssert(![seenKeys containsObject:v.key], [NSString stringWithFormat:@"Backup key %@ is unique across all 3 modules", v.key]);
            [seenKeys addObject:v.key];
            id cur = [v currentValueInStore:store];
            NSString *normErr = nil;
            id norm = [v normalize:cur reason:&normErr];
            DKAssert(norm != nil, [NSString stringWithFormat:@"Unified backup key %@ normalizes cleanly (%@)", v.key, normErr ?: @"ok"]);
        }

        // 4. 全量重置与关闭恢复原生行为。
        [filter resetAllSettings];
        [playback resetAllSettings];
        [arbiter reset];
        DKAssert(!filter.isEnabled && !playback.isEnabled && fabs([playback targetSpeedForAwemeID:@"9002"] - 1.0) < 0.001,
                 @"Full reset restores native behavior across all modules");
        DKAssert(![filter evaluateSnapshot:adSnap now:2000.0].filtered, @"After reset, filter passes ad through natively");

        if (gFailures > 0) {
            fprintf(stderr, "FAILED smart_integration_test with %d error(s)\n", gFailures);
            return 1;
        }
        printf("PASS smart_integration_test\n");
        return 0;
    }
}
