//
//  smart_playback_test.m
//  智能播放控制与自动化（Smart Playback）+ 共享翻页仲裁（DKFeedPagingArbiter）自动化测试。
//

#import <Foundation/Foundation.h>
#import <math.h>
#import "DKSmartPlayback.h"
#import "DKFeedPagingArbiter.h"
#import "DKSettingsValue.h"

@interface DKPBMemoryStore : NSObject <DKSettingsStore>
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *storage;
@property (nonatomic, assign) NSUInteger writeCount;
@end

@implementation DKPBMemoryStore
- (instancetype)init {
    if ((self = [super init])) _storage = [NSMutableDictionary dictionary];
    return self;
}
- (id)objectForKey:(NSString *)key {
    @synchronized (self) { return _storage[key]; }
}
- (void)setObject:(id)value forKey:(NSString *)key {
    @synchronized (self) {
        _writeCount++;
        if (value) _storage[key] = value;
        else [_storage removeObjectForKey:key];
    }
}
- (void)removeObjectForKey:(NSString *)key {
    @synchronized (self) {
        _writeCount++;
        [_storage removeObjectForKey:key];
    }
}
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
        DKPBMemoryStore *store = [DKPBMemoryStore new];
        DKSmartPlaybackEngine *engine = [[DKSmartPlaybackEngine alloc] initWithStore:store];
        DKFeedPagingArbiter *arbiter = [DKFeedPagingArbiter new];

        // 1. 默认关闭，绝不自动开启新增自动化。
        DKAssert(!engine.isEnabled, @"Smart Playback default OFF");
        DKAssert(engine.endBehavior == DKSmartPlaybackEndFollowNative, @"Default endBehavior is FollowNative");
        DKAssert(fabs([engine targetSpeedForAwemeID:@"v1"] - 1.0) < 0.001, @"Target speed is 1.0x when OFF");
        for (NSNumber *s in DKSmartFeedSupportedScenes()) {
            DKAssert(![engine isAutoScrollSceneEnabled:(DKSmartFeedScene)s.integerValue],
                     @"Every auto-scroll scene defaults to OFF");
        }
        DKSmartPlaybackEndDecision *dec = [engine evaluatePlaybackEndedForAwemeID:@"v1"
                                                                            scene:DKSmartFeedSceneRecommend
                                                                           isLive:NO isPhoto:NO isSpecialCard:NO
                                                                     activeGuards:DKSmartPlaybackGuardNone
                                                                          arbiter:arbiter];
        DKAssert(dec.action == DKSmartPlaybackEndActionFollowNative, @"OFF engine returns FollowNative");

        // 2. 倍速预设、区间钳制与三种记忆模式（DefaultOnly / LastUsed / PerWork）。
        NSArray<NSNumber *> *presets = [DKSmartPlaybackEngine standardSpeedPresets];
        DKAssert(presets.count == 24, @"24 presets");
        for (NSUInteger i = 0; i < presets.count; i++) {
            double expected = i < 8 ? (i + 1) * 0.25 : 2.5 + (i - 8) * 0.5;
            DKAssert(presets[i].doubleValue == expected, @"No missing or duplicated speed");
        }
        DKAssert([engine clampSpeed:0.1] == .25 && [engine clampSpeed:11] == 10, @"0.25–10 configuration");
        DKAssert([DKPBRateText(3.25) isEqual:@"3.25"] && [DKPBRateText(6.8) isEqual:@"6.8"] &&
                 [DKPBRateText(1.35) isEqual:@"1.35"] && [DKPBRateText(10) isEqual:@"10"], @"No significant digit loss");
        DKAssert(isnan(DKPBParseSpeed(@"0.24")) && isnan(DKPBParseSpeed(@"10.01")) &&
                 isnan(DKPBParseSpeed(@"2foo")) && isnan(DKPBParseSpeed(@"4.555")) &&
                 DKPBParseSpeed(@"6,8") == 6.8 && DKPBParseSpeed(@"0.25") == 0.25 && DKPBParseSpeed(@"10") == 10, @"Strict decimal parsing");
        DKAssert(DKPBParseTime(@"01:03.125") == 63.125 && DKPBParseTime(@"0") == 0 &&
                 isnan(DKPBParseTime(@"1:60")) && isnan(DKPBParseTime(@"-1")) && isnan(DKPBParseTime(@"3.3:12")), @"Segment time validation");
        DKPBMemoryStore *old = [DKPBMemoryStore new];
        [old setObject:@1 forKey:@"DYKillerSmartPlayback.schemaVersion"];
        [old setObject:@YES forKey:DKSmartPlaybackEnabledKey];
        [old setObject:@300 forKey:DKSmartPlaybackDefaultSpeedX100Key];
        DKSmartPlaybackEngine *upgraded = [[DKSmartPlaybackEngine alloc] initWithStore:old];
        DKAssert(!upgraded.automaticallyAppliesSavedSpeed && [upgraded pressSpeedForAwemeID:@"42" manualRate:0] == 3,
            @"3.4.9 stored 3x with auto application off still drives long press");
        DKAssert([upgraded pressSpeedForAwemeID:@"42" manualRate:3.25] == 3.25, @"Quick speed wins for this work");
        [old setObject:@1 forKey:DKPBPressModeKey];
        [old setObject:@1000 forKey:DKPBPressRateKey];
        DKAssert([upgraded pressSpeedForAwemeID:@"42" manualRate:1.35] == 10, @"Independent 10x press");
        [old setObject:@2 forKey:DKPBPressModeKey];
        DKAssert([upgraded pressSpeedForAwemeID:@"42" manualRate:5] == 0, @"Native mode bypasses overrides");
        [old setObject:@1 forKey:DKSmartPlaybackSpeedMemoryModeKey];
        [upgraded applyUserSelectedSpeed:10 forAwemeID:@"42"];
        DKAssert([upgraded targetSpeedForAwemeID:@"43"] == 10, @"Last used 10x");
        [old setObject:@2 forKey:DKSmartPlaybackSpeedMemoryModeKey];
        [upgraded applyUserSelectedSpeed:6.8 forAwemeID:@"42"];
        [old setObject:@YES forKey:DKPBSegmentsKey];
        [old setObject:@YES forKey:DKPBRememberSegmentsKey];
        [upgraded saveSegmentFrom:0 to:12.375 work:@"42"];
        [old setObject:@YES forKey:DKPBKeepPausedKey];
        DKPBMemoryStore *copy = [DKPBMemoryStore new];
        for (DKSettingsValue *item in DKSmartPlaybackBackupValues()) {
            id raw = [item currentValueInStore:old];
            id valid = [item normalize:raw reason:NULL];
            DKAssert(valid != nil, @"New backup values normalize");
            [item writeValue:valid toStore:copy];
            if ([item.key isEqual:DKPBPressRateKey])
                DKAssert([item normalize:@1000 reason:NULL] && ![item normalize:@1001 reason:NULL], @"Upper backup limit");
        }
        DKSmartPlaybackEngine *restored = [[DKSmartPlaybackEngine alloc] initWithStore:copy];
        DKAssert([restored targetSpeedForAwemeID:@"42"] == 6.8 && [restored targetSpeedForAwemeID:@"43"] == 3, @"Per-work speed round trip");
        DKAssert([[restored segmentForWork:@"42"] isEqual:@[@0, @12.375]] && ![restored segmentForWork:@"43"] &&
                 restored.keepsPausedOnReturn, @"Segment and foreground preferences round trip");
        [restored resetAllSettings];
        DKAssert(!restored.keepsPausedOnReturn && !restored.allowsSegments && ![restored segmentForWork:@"42"], @"Reset all extensions");
        engine.minSupportedSpeed = 0.5;
        engine.maxSupportedSpeed = 2.0;
        DKAssert(fabs([engine clampSpeed:3.5] - 2.0) < 0.001, @"Speed clamped to maxSupportedSpeed");
        DKAssert(fabs([engine clampSpeed:0.1] - 0.5) < 0.001, @"Speed clamped to minSupportedSpeed");
        DKAssert(fabs([engine clampSpeed:NAN] - 1.0) < 0.001, @"Invalid NaN speed safely falls back to 1.0x");

        [store setObject:@YES forKey:DKSmartPlaybackEnabledKey];
        [store setObject:@200 forKey:DKSmartPlaybackDefaultSpeedX100Key];
        DKAssert(engine.isEnabled && !engine.automaticallyAppliesSavedSpeed && fabs(engine.defaultSpeed - 2.0) < 0.001,
                 @"An upgraded enabled store preserves 2x but does not acquire playback speed");
        [store setObject:@YES forKey:DKSmartPlaybackAutoApplySpeedKey];
        DKAssert(engine.automaticallyAppliesSavedSpeed, @"Explicit opt-in enables automatic writes");
        [store setObject:@NO forKey:DKSmartPlaybackAutoApplySpeedKey];
        DKAssert(!engine.automaticallyAppliesSavedSpeed && [[store objectForKey:DKSmartPlaybackDefaultSpeedX100Key] integerValue] == 200,
                 @"Following native speed leaves the user's saved default intact");
        [store setObject:@(125) forKey:DKSmartPlaybackDefaultSpeedX100Key];
        [store setObject:@(DKSmartPlaybackSpeedMemoryDefaultOnly) forKey:DKSmartPlaybackSpeedMemoryModeKey];
        DKAssert(fabs([engine targetSpeedForAwemeID:@"v1"] - 1.25) < 0.001, @"DefaultOnly uses defaultSpeed");

        [store setObject:@(DKSmartPlaybackSpeedMemoryLastUsed) forKey:DKSmartPlaybackSpeedMemoryModeKey];
        [engine applyUserSelectedSpeed:1.75 forAwemeID:@"v1"];
        DKAssert(fabs([engine targetSpeedForAwemeID:@"v2"] - 1.75) < 0.001, @"LastUsed applies last speed across works");

        [store setObject:@(DKSmartPlaybackSpeedMemoryPerWork) forKey:DKSmartPlaybackSpeedMemoryModeKey];
        [engine applyUserSelectedSpeed:1.5 forAwemeID:@"v_a"];
        [engine applyUserSelectedSpeed:0.75 forAwemeID:@"v_b"];
        DKAssert(fabs([engine targetSpeedForAwemeID:@"v_a"] - 1.5) < 0.001, @"PerWork remembers speed for v_a");
        DKAssert(fabs([engine targetSpeedForAwemeID:@"v_b"] - 0.75) < 0.001, @"PerWork remembers speed for v_b");
        DKAssert(fabs([engine targetSpeedForAwemeID:@"v_c"] - 1.25) < 0.001, @"PerWork falls back to defaultSpeed for unseen work");

        // 关闭总开关立即恢复 1.0x
        [store setObject:@NO forKey:DKSmartPlaybackEnabledKey];
        DKAssert(fabs([engine targetSpeedForAwemeID:@"v_a"] - 1.0) < 0.001, @"Turning OFF restores 1.0x native speed");
        [store setObject:@YES forKey:DKSmartPlaybackEnabledKey];

        // 3. 循环控制三态严格互斥（单条循环 / 播完停止 / 自动下一条）。
        [arbiter beginWorkSessionWithAwemeID:@"v_loop" scene:DKSmartFeedSceneRecommend kept:YES];
        [store setObject:@(DKSmartPlaybackEndSingleLoop) forKey:DKSmartPlaybackEndBehaviorKey];
        dec = [engine evaluatePlaybackEndedForAwemeID:@"v_loop" scene:DKSmartFeedSceneRecommend
                                               isLive:NO isPhoto:NO isSpecialCard:NO
                                         activeGuards:DKSmartPlaybackGuardNone arbiter:arbiter];
        DKAssert(dec.action == DKSmartPlaybackEndActionKeepLooping && dec.pagingTicket == nil,
                 @"SingleLoop returns KeepLooping with no paging ticket");

        [store setObject:@(DKSmartPlaybackEndStopAtEnd) forKey:DKSmartPlaybackEndBehaviorKey];
        dec = [engine evaluatePlaybackEndedForAwemeID:@"v_loop" scene:DKSmartFeedSceneRecommend
                                               isLive:NO isPhoto:NO isSpecialCard:NO
                                         activeGuards:DKSmartPlaybackGuardNone arbiter:arbiter];
        DKAssert(dec.action == DKSmartPlaybackEndActionPauseAtEnd && dec.pagingTicket == nil,
                 @"StopAtEnd returns PauseAtEnd with no paging ticket");

        [store setObject:@(DKSmartPlaybackEndAutoNext) forKey:DKSmartPlaybackEndBehaviorKey];
        [store setObject:@(12) forKey:DKSmartPlaybackAutoScrollDelayTenthsKey]; // 1.2s
        // 场景未开启时不触发自动下一条
        dec = [engine evaluatePlaybackEndedForAwemeID:@"v_loop" scene:DKSmartFeedSceneRecommend
                                               isLive:NO isPhoto:NO isSpecialCard:NO
                                         activeGuards:DKSmartPlaybackGuardNone arbiter:arbiter];
        DKAssert(dec.action == DKSmartPlaybackEndActionFollowNative && [dec.reason isEqualToString:@"scene_auto_scroll_disabled"],
                 @"AutoNext stays inactive when scene is disabled");

        [store setObject:@YES forKey:DKSmartPlaybackSceneKey(DKSmartFeedSceneRecommend)];
        dec = [engine evaluatePlaybackEndedForAwemeID:@"v_loop" scene:DKSmartFeedSceneRecommend
                                               isLive:NO isPhoto:NO isSpecialCard:NO
                                         activeGuards:DKSmartPlaybackGuardNone arbiter:arbiter];
        DKAssert(dec.action == DKSmartPlaybackEndActionScheduleAutoNext && dec.pagingTicket != nil
                 && fabs(dec.delaySeconds - 1.2) < 0.001,
                 @"AutoNext schedules single paging ticket with configured delay when scene enabled");

        // 4. 直播、图文、特殊卡片豁免。
        [arbiter beginWorkSessionWithAwemeID:@"v_live" scene:DKSmartFeedSceneRecommend kept:YES];
        dec = [engine evaluatePlaybackEndedForAwemeID:@"v_live" scene:DKSmartFeedSceneRecommend
                                               isLive:YES isPhoto:NO isSpecialCard:NO
                                         activeGuards:DKSmartPlaybackGuardNone arbiter:arbiter];
        DKAssert(dec.action == DKSmartPlaybackEndActionFollowNative, @"Live content exempt from playback automation");

        dec = [engine evaluatePlaybackEndedForAwemeID:@"v_live" scene:DKSmartFeedSceneRecommend
                                               isLive:NO isPhoto:YES isSpecialCard:NO
                                         activeGuards:DKSmartPlaybackGuardNone arbiter:arbiter];
        DKAssert(dec.action == DKSmartPlaybackEndActionFollowNative, @"Photo content exempt from playback automation");

        dec = [engine evaluatePlaybackEndedForAwemeID:@"v_live" scene:DKSmartFeedSceneRecommend
                                               isLive:NO isPhoto:NO isSpecialCard:YES
                                         activeGuards:DKSmartPlaybackGuardNone arbiter:arbiter];
        DKAssert(dec.action == DKSmartPlaybackEndActionFollowNative, @"Special card exempt from playback automation");

        // 5. 全部 9 种守护状态均可靠阻断自动翻页。
        DKSmartPlaybackGuardReason allGuards[] = {
            DKSmartPlaybackGuardManualPause, DKSmartPlaybackGuardUserDragging,
            DKSmartPlaybackGuardCommentOpen, DKSmartPlaybackGuardSheetOpen,
            DKSmartPlaybackGuardProgressSliding, DKSmartPlaybackGuardAudioInterrupted,
            DKSmartPlaybackGuardAppBackgrounded, DKSmartPlaybackGuardManualAutoPause,
            DKSmartPlaybackGuardPageDisappeared,
        };
        for (size_t i = 0; i < sizeof(allGuards) / sizeof(allGuards[0]); i++) {
            NSString *wid = [NSString stringWithFormat:@"v_guard_%zu", i];
            [arbiter beginWorkSessionWithAwemeID:wid scene:DKSmartFeedSceneRecommend kept:YES];
            dec = [engine evaluatePlaybackEndedForAwemeID:wid scene:DKSmartFeedSceneRecommend
                                                   isLive:NO isPhoto:NO isSpecialCard:NO
                                             activeGuards:allGuards[i] arbiter:arbiter];
            DKAssert(dec.action == DKSmartPlaybackEndActionFollowNative && dec.pagingTicket == nil,
                     [NSString stringWithFormat:@"Guard bit %lu suppresses auto-next", (unsigned long)allGuards[i]]);
        }
        DKAssert(![engine shouldAllowAutoStartWithGuards:DKSmartPlaybackGuardManualPause],
                 @"ManualPause blocks auto-start");
        DKAssert(![engine shouldAllowAutoStartWithGuards:DKSmartPlaybackGuardAppBackgrounded],
                 @"Background blocks auto-start");

        // 6. DKFeedPagingArbiter 完整并发/上限/末尾/过期/互斥校验。
        [arbiter reset];
        arbiter.maxConsecutiveSkips = 3;
        [arbiter beginWorkSessionWithAwemeID:@"a1" scene:DKSmartFeedSceneRecommend kept:NO];
        DKFeedPagingStopReason stopReason = DKFeedPagingStopReasonNone;
        DKFeedPagingTicket *pbTicket = [arbiter requestPagingForAwemeID:@"a1" scene:DKSmartFeedSceneRecommend
                                                                 source:DKFeedPagingSourcePlaybackAutoNext
                                                                  delay:0.5 outReason:&stopReason];
        DKAssert(pbTicket != nil, @"Playback ticket granted");
        // Filter Auto-Skip 覆盖 Playback Auto-Next，旧票据失效
        DKFeedPagingTicket *sfTicket = [arbiter requestPagingForAwemeID:@"a1" scene:DKSmartFeedSceneRecommend
                                                                 source:DKFeedPagingSourceFilterAutoSkip
                                                                  delay:0.08 outReason:&stopReason];
        DKAssert(sfTicket != nil && sfTicket.generation > pbTicket.generation, @"Filter Auto-Skip supersedes Playback Auto-Next");
        DKAssert(![arbiter beginExecutionForTicket:pbTicket currentRow:0 totalRows:10 outReason:&stopReason]
                 && stopReason == DKFeedPagingStopReasonStaleGeneration,
                 @"Superseded playback ticket rejected with StaleGeneration");
        // 当 FilterAutoSkip 待执行时，PlaybackAutoNext 被拒
        DKFeedPagingTicket *pbRejected = [arbiter requestPagingForAwemeID:@"a1" scene:DKSmartFeedSceneRecommend
                                                                   source:DKFeedPagingSourcePlaybackAutoNext
                                                                    delay:0.5 outReason:&stopReason];
        DKAssert(pbRejected == nil && stopReason == DKFeedPagingStopReasonSupersededByFilter,
                 @"PlaybackAutoNext rejected while FilterAutoSkip pending");
        // 正常执行 + 防重入 + 防重复
        DKAssert([arbiter beginExecutionForTicket:sfTicket currentRow:0 totalRows:10 outReason:&stopReason],
                 @"Filter ticket begins execution");
        DKAssert(arbiter.inFlight, @"Arbiter marks inFlight during execution");
        DKFeedPagingTicket *duringFlight = [arbiter requestPagingForAwemeID:@"a1" scene:DKSmartFeedSceneRecommend
                                                                     source:DKFeedPagingSourceFilterAutoSkip
                                                                      delay:0.0 outReason:&stopReason];
        DKAssert(duringFlight == nil && stopReason == DKFeedPagingStopReasonInFlight, @"Prevents recursive paging while inFlight");
        [arbiter finishExecutionSuccess:YES];
        DKFeedPagingTicket *dupSameSession = [arbiter requestPagingForAwemeID:@"a1" scene:DKSmartFeedSceneRecommend
                                                                       source:DKFeedPagingSourceFilterAutoSkip
                                                                        delay:0.0 outReason:&stopReason];
        DKAssert(dupSameSession == nil && stopReason == DKFeedPagingStopReasonDuplicate, @"Prevents duplicate paging in same session");

        // 连续跳过上限 3 次触发保护
        [arbiter beginWorkSessionWithAwemeID:@"a2" scene:DKSmartFeedSceneRecommend kept:NO];
        DKFeedPagingTicket *t2 = [arbiter requestPagingForAwemeID:@"a2" scene:DKSmartFeedSceneRecommend source:DKFeedPagingSourceFilterAutoSkip delay:0 outReason:NULL];
        DKAssert([arbiter beginExecutionForTicket:t2 currentRow:1 totalRows:10 outReason:NULL], @"Skip 2 allowed");
        [arbiter finishExecutionSuccess:YES];

        [arbiter beginWorkSessionWithAwemeID:@"a3" scene:DKSmartFeedSceneRecommend kept:NO];
        DKFeedPagingTicket *t3 = [arbiter requestPagingForAwemeID:@"a3" scene:DKSmartFeedSceneRecommend source:DKFeedPagingSourceFilterAutoSkip delay:0 outReason:NULL];
        DKAssert([arbiter beginExecutionForTicket:t3 currentRow:2 totalRows:10 outReason:NULL], @"Skip 3 allowed");
        [arbiter finishExecutionSuccess:YES];

        [arbiter beginWorkSessionWithAwemeID:@"a4" scene:DKSmartFeedSceneRecommend kept:NO];
        DKFeedPagingTicket *t4 = [arbiter requestPagingForAwemeID:@"a4" scene:DKSmartFeedSceneRecommend source:DKFeedPagingSourceFilterAutoSkip delay:0 outReason:&stopReason];
        DKAssert(t4 == nil && stopReason == DKFeedPagingStopReasonMaxConsecutiveSkips,
                 @"4th consecutive skip stopped by MaxConsecutiveSkips=3");

        // 遇到保留作品重置连续跳过计数，并校验列表末尾安全停止
        [arbiter beginWorkSessionWithAwemeID:@"a5_kept" scene:DKSmartFeedSceneRecommend kept:YES];
        DKAssert(arbiter.consecutiveSkipCount == 0, @"Kept work resets consecutiveSkipCount");
        [arbiter beginWorkSessionWithAwemeID:@"a6_last" scene:DKSmartFeedSceneRecommend kept:NO];
        DKFeedPagingTicket *tLast = [arbiter requestPagingForAwemeID:@"a6_last" scene:DKSmartFeedSceneRecommend source:DKFeedPagingSourceFilterAutoSkip delay:0 outReason:NULL];
        DKAssert(![arbiter beginExecutionForTicket:tLast currentRow:9 totalRows:10 outReason:&stopReason]
                 && stopReason == DKFeedPagingStopReasonEndOfFeed,
                 @"Last row safely stops with EndOfFeed");

        // 页面消失作废旧票据
        [arbiter beginWorkSessionWithAwemeID:@"a7" scene:DKSmartFeedSceneRecommend kept:YES];
        DKFeedPagingTicket *t7 = [arbiter requestPagingForAwemeID:@"a7" scene:DKSmartFeedSceneRecommend source:DKFeedPagingSourcePlaybackAutoNext delay:0.5 outReason:NULL];
        [arbiter notifyPageDisappeared];
        DKAssert(![arbiter beginExecutionForTicket:t7 currentRow:1 totalRows:10 outReason:&stopReason]
                 && stopReason == DKFeedPagingStopReasonStaleSession,
                 @"Page disappear invalidates pending ticket");

        // 7. 播放进度记忆 + 合并异步写盘 + flush + seek 能力未验证时安全停用。
        [store setObject:@YES forKey:DKSmartPlaybackProgressEnabledKey];
        [store setObject:@(50) forKey:DKSmartPlaybackProgressCapacityKey];
        [engine invalidateConfiguration];
        engine.progressStore.persistCoalesceInterval = 0.08;
        engine.seekCapabilityVerified = NO;
        [engine observeProgressForAwemeID:@"vid_prog" elapsedSeconds:25.0 totalSeconds:60.0 now:1000.0];
        DKAssert(fabs([engine safeResumePositionForAwemeID:@"vid_prog" duration:60.0]) < 0.001,
                 @"Progress resume returns 0 when seekCapabilityVerified == NO");
        engine.seekCapabilityVerified = YES;
        DKAssert(fabs([engine safeResumePositionForAwemeID:@"vid_prog" duration:60.0] - 25.0) < 0.001,
                 @"Progress resume returns saved position immediately from memory when seekCapabilityVerified == YES");
        // 连续高频写入（50 次）立即更新内存并合并写盘，避免主线程每次同步全量落盘，且旧快照绝不覆盖新位置。
        NSUInteger writesBeforeBurst = store.writeCount;
        for (int step = 0; step < 30; step++) {
            double pos = 5.0 + step * 1.6;
            [engine observeProgressForAwemeID:@"vid_burst" elapsedSeconds:pos totalSeconds:120.0 now:2000.0 + step];
        }
        DKAssert(fabs([engine safeResumePositionForAwemeID:@"vid_burst" duration:120.0] - (5.0 + 29 * 1.6)) < 0.001,
                 @"Memory immediately reflects latest burst position");
        uint64_t beforeExit = engine.progressStore.revision;
        [engine.progressStore requestFlush];
        [engine.progressStore requestFlush];
        DKAssert(engine.progressStore.revision == beforeExit, @"Exiting a page must not advance the progress revision");
        [engine flushProgressStore];
        NSUInteger writesAfterFlush = store.writeCount - writesBeforeBurst;
        DKAssert(writesAfterFlush <= 3 && engine.progressStore.persistedRevision == engine.progressStore.revision,
                 @"Burst progress writes coalesce to bounded serial background writes and converge on flush");
        // 独立重新加载新 ProgressStore，验证持久化数据准确且跨作品严格隔离。
        DKSmartPlaybackProgressStore *reloaded = [[DKSmartPlaybackProgressStore alloc] initWithStore:store];
        DKAssert(fabs([reloaded resumePositionForAwemeID:@"vid_burst" duration:120.0] - (5.0 + 29 * 1.6)) < 0.001
                 && fabs([reloaded resumePositionForAwemeID:@"vid_prog" duration:60.0] - 25.0) < 0.001
                 && fabs([reloaded resumePositionForAwemeID:@"vid_other" duration:60.0]) < 0.001,
                 @"Flushed progress persists cleanly and isolates across distinct awemeIDs");

        // 完播自动清除
        [engine markCompletedAwemeID:@"vid_prog"];
        [engine flushProgressStore];
        DKAssert(fabs([engine safeResumePositionForAwemeID:@"vid_prog" duration:60.0]) < 0.001,
                 @"Completion clears saved progress");
        // 接近尾声 (>=95%) 自动清除
        [engine observeProgressForAwemeID:@"vid_tail" elapsedSeconds:20.0 totalSeconds:60.0 now:1000.0];
        [engine observeProgressForAwemeID:@"vid_tail" elapsedSeconds:58.0 totalSeconds:60.0 now:1010.0];
        [engine flushProgressStore];
        DKAssert(fabs([engine safeResumePositionForAwemeID:@"vid_tail" duration:60.0]) < 0.001,
                 @"Near-end progress auto-clears");
        for (int i = 0; i < 52; i++) {
            [engine.progressStore recordPosition:8 duration:60 forAwemeID:[NSString stringWithFormat:@"cap%d", i] now:3000 + i];
        }
        DKAssert(engine.progressStore.count == 50 &&
                 [engine.progressStore resumePositionForAwemeID:@"cap1" duration:60] == 0 &&
                 [engine.progressStore resumePositionForAwemeID:@"cap2" duration:60] == 8,
                 @"Capacity evicts oldest positions only");
        [engine.progressStore requestFlush];
        [engine.progressStore clearAll];
        DKSmartPlaybackProgressStore *afterClear = [[DKSmartPlaybackProgressStore alloc] initWithStore:store];
        DKAssert(afterClear.count == 0, @"clearAll flushes empty state to backing store");

        // 7.5. 9.1 过期翻页票据隔离与跨源取消保护测试。
        [arbiter reset];
        [arbiter beginWorkSessionWithAwemeID:@"page_A" scene:DKSmartFeedSceneRecommend kept:YES];
        DKFeedPagingTicket *ticketA = [arbiter requestPagingForAwemeID:@"page_A" scene:DKSmartFeedSceneRecommend
                                                                source:DKFeedPagingSourcePlaybackAutoNext
                                                                 delay:0.5 outReason:&stopReason];
        DKAssert(ticketA != nil, @"Page A schedules ticketA");
        // 切到页面 B 并排队新任务 ticketB
        [arbiter beginWorkSessionWithAwemeID:@"page_B" scene:DKSmartFeedSceneRecommend kept:NO];
        DKFeedPagingTicket *ticketB = [arbiter requestPagingForAwemeID:@"page_B" scene:DKSmartFeedSceneRecommend
                                                                source:DKFeedPagingSourceFilterAutoSkip
                                                                 delay:0.2 outReason:&stopReason];
        DKAssert(ticketB != nil, @"Page B schedules ticketB");
        // A 的旧延迟回调尝试取消，必须返回 NO 且绝不破坏 B 的待执行票据！
        BOOL cancelledStale = [arbiter cancelTicketIfMatching:ticketA
                                                       reason:DKFeedPagingStopReasonGuardBlocked
                                        resetConsecutiveSkips:NO];
        DKAssert(!cancelledStale && arbiter.pendingTicket != nil
                 && arbiter.pendingTicket.generation == ticketB.generation
                 && [arbiter.pendingTicket.awemeID isEqualToString:@"page_B"],
                 @"Stale callback from page A never cancels newly queued ticket on page B");
        // SingleLoop / StopAtEnd 只能取消 PlaybackAutoNext，绝不取消 FilterAutoSkip！
        [store setObject:@(DKSmartPlaybackEndSingleLoop) forKey:DKSmartPlaybackEndBehaviorKey];
        [engine evaluatePlaybackEndedForAwemeID:@"page_B" scene:DKSmartFeedSceneRecommend
                                         isLive:NO isPhoto:NO isSpecialCard:NO
                                   activeGuards:DKSmartPlaybackGuardNone arbiter:arbiter];
        DKAssert(arbiter.pendingTicket != nil && arbiter.pendingTicket.source == DKFeedPagingSourceFilterAutoSkip,
                 @"SingleLoop never cancels pending FilterAutoSkip ticket");
        [store setObject:@(DKSmartPlaybackEndStopAtEnd) forKey:DKSmartPlaybackEndBehaviorKey];
        [engine evaluatePlaybackEndedForAwemeID:@"page_B" scene:DKSmartFeedSceneRecommend
                                         isLive:NO isPhoto:NO isSpecialCard:NO
                                   activeGuards:DKSmartPlaybackGuardNone arbiter:arbiter];
        DKAssert(arbiter.pendingTicket != nil && arbiter.pendingTicket.source == DKFeedPagingSourceFilterAutoSkip,
                 @"StopAtEnd never cancels pending FilterAutoSkip ticket");
        // 但匹配来源的 PlaybackAutoNext 票据会被 SingleLoop/StopAtEnd 正常取消；用户交互在 B 上也照常取消 B。
        DKAssert([arbiter beginExecutionForTicket:ticketB currentRow:1 totalRows:10 outReason:&stopReason],
                 @"Intact ticketB executes cleanly");
        [arbiter finishExecutionSuccess:YES];

        [arbiter beginWorkSessionWithAwemeID:@"page_C" scene:DKSmartFeedSceneRecommend kept:YES];
        DKFeedPagingTicket *ticketC = [arbiter requestPagingForAwemeID:@"page_C" scene:DKSmartFeedSceneRecommend
                                                                source:DKFeedPagingSourcePlaybackAutoNext
                                                                 delay:0.5 outReason:&stopReason];
        DKAssert(ticketC != nil, @"Page C schedules PlaybackAutoNext ticketC");
        [arbiter notifyUserInteraction];
        DKAssert(arbiter.pendingTicket == nil
                 && ![arbiter beginExecutionForTicket:ticketC currentRow:2 totalRows:10 outReason:&stopReason],
                 @"User interaction on active page still cancels its pending ticket immediately");

        // 8. 备份值规范化 + 重置测试。
        for (DKSettingsValue *val in DKSmartPlaybackBackupValues()) {
            id current = [val currentValueInStore:store];
            NSString *reason = nil;
            DKAssert([val normalize:current reason:&reason] != nil,
                     [NSString stringWithFormat:@"Playback backup value %@ normalizes cleanly", val.key]);
        }
        [engine resetAllSettings];
        DKAssert(!engine.isEnabled && engine.endBehavior == DKSmartPlaybackEndFollowNative,
                 @"resetAllSettings restores playback defaults");

        if (gFailures > 0) {
            fprintf(stderr, "FAILED smart_playback_test with %d error(s)\n", gFailures);
            return 1;
        }
        printf("PASS smart_playback_test\n");
        return 0;
    }
}
