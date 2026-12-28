//
//  DKSmartPlaybackPolicy.m
//  智能播放控制与自动化纯核心实现（纯 Foundation，无 UIKit 依赖，可独立单测）。
//

#import "DKSmartPlayback.h"
#import <math.h>
#import <os/lock.h>

NSString *const DKSmartPlaybackSettingsKey = @"DYKillerSmartPlaybackSettings";
NSString *const DKSmartPlaybackEnabledKey = @"DYKillerSmartPlayback.enabled";
NSString *const DKSmartPlaybackAutoApplySpeedKey = @"DYKillerSmartPlayback.autoApplySavedSpeed";
NSString *const DKSmartPlaybackDefaultSpeedX100Key = @"DYKillerSmartPlayback.defaultSpeedX100";
NSString *const DKSmartPlaybackSpeedMemoryModeKey = @"DYKillerSmartPlayback.speedMemoryMode";
NSString *const DKSmartPlaybackLastSpeedX100Key = @"DYKillerSmartPlayback.lastSpeedX100";
NSString *const DKSmartPlaybackQuickSpeedMenuKey = @"DYKillerSmartPlayback.quickSpeedMenu";
NSString *const DKSmartPlaybackEndBehaviorKey = @"DYKillerSmartPlayback.endBehavior";
NSString *const DKSmartPlaybackAutoScrollDelayTenthsKey = @"DYKillerSmartPlayback.autoScrollDelayTenths";
NSString *const DKSmartPlaybackScenePrefix = @"DYKillerSmartPlayback.scene.";
NSString *const DKSmartPlaybackProgressEnabledKey = @"DYKillerSmartPlayback.progress.enabled";
NSString *const DKSmartPlaybackProgressCapacityKey = @"DYKillerSmartPlayback.progress.capacity";
NSString *const DKSmartPlaybackProgressStorageKey = @"DYKillerSmartPlayback.progress.records";

static NSString *const kDKSmartPlaybackSchemaKey = @"DYKillerSmartPlayback.schemaVersion";
static const NSInteger kDKSmartPlaybackSchemaVersion = 1;
static const NSUInteger kDKPerWorkSpeedCacheLimit = 500;

static long long DKPBReadInt(id<DKSettingsStore> store, NSString *key, long long fallback) {
    id raw = [store objectForKey:key];
    if ([raw isKindOfClass:NSNumber.class]) return [raw longLongValue];
    if ([raw isKindOfClass:NSString.class]) {
        NSScanner *sc = [NSScanner scannerWithString:[(NSString *)raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
        long long v = 0;
        if ([sc scanLongLong:&v] && sc.isAtEnd) return v;
    }
    return fallback;
}

static BOOL DKPBReadBool(id<DKSettingsStore> store, NSString *key, BOOL fallback) {
    id raw = [store objectForKey:key];
    if (!raw || raw == NSNull.null) return fallback;
    return [raw respondsToSelector:@selector(boolValue)] ? [raw boolValue] : fallback;
}

NSString *DKSmartPlaybackSceneKey(DKSmartFeedScene scene) {
    return [DKSmartPlaybackScenePrefix stringByAppendingString:DKSmartFeedSceneID(scene)];
}

NSString *DKSmartPlaybackEndBehaviorTitle(DKSmartPlaybackEndBehavior behavior) {
    switch (behavior) {
        case DKSmartPlaybackEndSingleLoop: return @"单条循环";
        case DKSmartPlaybackEndStopAtEnd: return @"播完停止";
        case DKSmartPlaybackEndAutoNext: return @"自动下一条";
        default: return @"跟随原生";
    }
}

NSArray<DKSettingsValue *> *DKSmartPlaybackBackupValues(void) {
    return @[
        [DKSettingsValue integerWithKey:kDKSmartPlaybackSchemaKey minimum:kDKSmartPlaybackSchemaVersion maximum:kDKSmartPlaybackSchemaVersion],
        [DKSettingsValue boolWithKey:DKSmartPlaybackEnabledKey],
        [DKSettingsValue integerWithKey:DKSmartPlaybackDefaultSpeedX100Key minimum:25 maximum:300],
        [DKSettingsValue integerWithKey:DKSmartPlaybackSpeedMemoryModeKey minimum:0 maximum:2],
        [DKSettingsValue integerWithKey:DKSmartPlaybackLastSpeedX100Key minimum:25 maximum:300],
        [DKSettingsValue boolWithKey:DKSmartPlaybackQuickSpeedMenuKey],
        [DKSettingsValue integerWithKey:DKSmartPlaybackEndBehaviorKey minimum:0 maximum:3],
        [DKSettingsValue integerWithKey:DKSmartPlaybackAutoScrollDelayTenthsKey minimum:0 maximum:100],
        [DKSettingsValue integerMapWithPrefix:DKSmartPlaybackScenePrefix minimum:0 maximum:1],
        [DKSettingsValue boolWithKey:DKSmartPlaybackProgressEnabledKey],
        [DKSettingsValue integerWithKey:DKSmartPlaybackProgressCapacityKey minimum:50 maximum:5000],
        [DKSettingsValue boolWithKey:DKSmartPlaybackAutoApplySpeedKey],
    ];
}

@implementation DKSmartPlaybackEndDecision
- (id)copyWithZone:(NSZone *)zone {
    DKSmartPlaybackEndDecision *c = [[[self class] allocWithZone:zone] init];
    c.action = self.action;
    c.pagingTicket = [self.pagingTicket copy];
    c.delaySeconds = self.delaySeconds;
    c.reason = self.reason;
    return c;
}
@end

#pragma mark - 播放进度记忆存储

static const void *kDKProgressPersistQueueKey = &kDKProgressPersistQueueKey;

@implementation DKSmartPlaybackProgressStore {
    os_unfair_lock _lock;
    id<DKSettingsStore> _store;
    NSMutableDictionary<NSString *, NSDictionary *> *_records; // awemeID -> {pos, dur, at}
    BOOL _loaded;
    dispatch_queue_t _persistQueue;
    uint64_t _revision;
    uint64_t _persistedRevision;
    BOOL _dirty;
    BOOL _persistScheduled;
    BOOL _immediateScheduled;
}

- (instancetype)initWithStore:(id<DKSettingsStore>)store {
    if ((self = [super init])) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _store = store ?: NSUserDefaults.standardUserDefaults;
        _capacity = 500;
        _persistCoalesceInterval = 1.5;
        _records = [NSMutableDictionary dictionary];
        _persistQueue = dispatch_queue_create("com.dye.smartplayback.progress", DISPATCH_QUEUE_SERIAL);
        dispatch_queue_set_specific(_persistQueue, kDKProgressPersistQueueKey, (__bridge void *)self, NULL);
    }
    return self;
}

- (uint64_t)revision {
    os_unfair_lock_lock(&_lock);
    uint64_t r = _revision;
    os_unfair_lock_unlock(&_lock);
    return r;
}

- (uint64_t)persistedRevision {
    os_unfair_lock_lock(&_lock);
    uint64_t r = _persistedRevision;
    os_unfair_lock_unlock(&_lock);
    return r;
}

- (void)ensureLoadedLocked {
    if (_loaded) return;
    _loaded = YES;
    id raw = [_store objectForKey:DKSmartPlaybackProgressStorageKey];
    if ([raw isKindOfClass:NSDictionary.class]) {
        for (id key in (NSDictionary *)raw) {
            id entry = ((NSDictionary *)raw)[key];
            if ([key isKindOfClass:NSString.class] && [(NSString *)key length] && [entry isKindOfClass:NSDictionary.class]) {
                _records[key] = entry;
            }
        }
    }
}

- (void)writeLatestSnapshotOnQueue {
    NSDictionary *snapshot = nil;
    uint64_t targetRev = 0;
    BOOL shouldRemove = NO;

    os_unfair_lock_lock(&_lock);
    _persistScheduled = NO;
    _immediateScheduled = NO;
    if (!_dirty || _revision == _persistedRevision) {
        os_unfair_lock_unlock(&_lock);
        return;
    }
    targetRev = _revision;
    if (_records.count == 0) {
        shouldRemove = YES;
    } else {
        snapshot = [_records copy];
    }
    os_unfair_lock_unlock(&_lock);

    if (shouldRemove) {
        [_store removeObjectForKey:DKSmartPlaybackProgressStorageKey];
    } else if (snapshot) {
        [_store setObject:snapshot forKey:DKSmartPlaybackProgressStorageKey];
    }

    os_unfair_lock_lock(&_lock);
    if (_persistedRevision < targetRev) _persistedRevision = targetRev;
    if (_revision == _persistedRevision) {
        _dirty = NO;
    } else if (!_persistScheduled) {
        [self enqueueWriteLocked];
    }
    os_unfair_lock_unlock(&_lock);
}

- (void)enqueueWriteLocked {
    if (!_dirty || _immediateScheduled) return;
    _immediateScheduled = YES;
    dispatch_async(_persistQueue, ^{ [self writeLatestSnapshotOnQueue]; });
}

- (void)requestFlush {
    os_unfair_lock_lock(&_lock);
    [self enqueueWriteLocked];
    os_unfair_lock_unlock(&_lock);
}

- (void)schedulePersistLockedImmediate:(BOOL)immediate {
    _revision++;
    _dirty = YES;
    if (immediate) {
        [self enqueueWriteLocked];
        return;
    }
    if (_persistScheduled || _immediateScheduled) return;
    _persistScheduled = YES;
    NSTimeInterval delay = (isfinite(_persistCoalesceInterval) && _persistCoalesceInterval >= 0.0)
        ? _persistCoalesceInterval : 1.5;
    __weak DKSmartPlaybackProgressStore *weakSelf = self;
    if (delay <= 0.001) {
        dispatch_async(_persistQueue, ^{
            [weakSelf writeLatestSnapshotOnQueue];
        });
    } else {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * (double)NSEC_PER_SEC)),
                       _persistQueue, ^{
            [weakSelf writeLatestSnapshotOnQueue];
        });
    }
}

- (void)flush {
    if (dispatch_get_specific(kDKProgressPersistQueueKey) == (__bridge void *)self) {
        [self writeLatestSnapshotOnQueue];
        return;
    }
    dispatch_sync(_persistQueue, ^{
        [self writeLatestSnapshotOnQueue];
    });
}

- (void)enforceCapacityLocked {
    NSUInteger cap = MAX((NSUInteger)50, MIN((NSUInteger)5000, _capacity));
    if (_records.count <= cap) return;
    // 通常只新增一条。降容量时才需要一次性排序淘汰多条。
    if (_records.count == cap + 1) {
        NSString *oldest = nil;
        double earliest = 0;
        for (NSString *key in _records) {
            double time = [_records[key][@"at"] doubleValue];
            if (!oldest || time < earliest) { oldest = key; earliest = time; }
        }
        [_records removeObjectForKey:oldest];
        return;
    }
    NSArray<NSString *> *sorted = [_records keysSortedByValueUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        double ta = [a[@"at"] doubleValue];
        double tb = [b[@"at"] doubleValue];
        if (ta < tb) return NSOrderedAscending;
        if (ta > tb) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    NSUInteger drop = _records.count - cap;
    for (NSUInteger i = 0; i < drop && i < sorted.count; i++) {
        [_records removeObjectForKey:sorted[i]];
    }
}

- (void)recordPosition:(double)positionSeconds
              duration:(double)durationSeconds
            forAwemeID:(NSString *)awemeID
                   now:(NSTimeInterval)now {
    if (!awemeID.length || !isfinite(positionSeconds) || !isfinite(durationSeconds)) return;
    if (durationSeconds < 8.0) return; // 极短视频不做进度跳转记忆

    os_unfair_lock_lock(&_lock);
    [self ensureLoadedLocked];
    // 接近完播（>= 95% 或距尾 <= 1.5s）自动清除记忆。
    if (positionSeconds >= durationSeconds * 0.95 || (durationSeconds - positionSeconds) <= 1.5) {
        if (_records[awemeID]) {
            [_records removeObjectForKey:awemeID];
            [self schedulePersistLockedImmediate:YES];
        }
        os_unfair_lock_unlock(&_lock);
        return;
    }
    if (positionSeconds < 1.5) {
        os_unfair_lock_unlock(&_lock);
        return;
    }
    NSDictionary *prev = _records[awemeID];
    if (prev && fabs([prev[@"pos"] doubleValue] - positionSeconds) < 1.5) {
        os_unfair_lock_unlock(&_lock);
        return;
    }
    _records[awemeID] = @{ @"pos": @(positionSeconds), @"dur": @(durationSeconds), @"at": @(now) };
    [self enforceCapacityLocked];
    [self schedulePersistLockedImmediate:NO];
    os_unfair_lock_unlock(&_lock);
}

- (double)resumePositionForAwemeID:(NSString *)awemeID duration:(double)durationSeconds {
    if (!awemeID.length) return 0.0;
    os_unfair_lock_lock(&_lock);
    [self ensureLoadedLocked];
    NSDictionary *entry = _records[awemeID];
    double pos = [entry[@"pos"] doubleValue];
    double storedDur = [entry[@"dur"] doubleValue];
    os_unfair_lock_unlock(&_lock);

    if (!entry || !isfinite(pos) || pos < 1.5) return 0.0;
    double dur = (isfinite(durationSeconds) && durationSeconds > 0.0) ? durationSeconds : storedDur;
    if (dur > 0.0 && pos >= dur - 2.0) return 0.0;
    return pos;
}

- (void)clearPositionForAwemeID:(NSString *)awemeID {
    if (!awemeID.length) return;
    os_unfair_lock_lock(&_lock);
    [self ensureLoadedLocked];
    if (_records[awemeID]) {
        [_records removeObjectForKey:awemeID];
        [self schedulePersistLockedImmediate:YES];
    }
    os_unfair_lock_unlock(&_lock);
}

- (NSUInteger)count {
    os_unfair_lock_lock(&_lock);
    [self ensureLoadedLocked];
    NSUInteger c = _records.count;
    os_unfair_lock_unlock(&_lock);
    return c;
}

- (void)clearAll {
    os_unfair_lock_lock(&_lock);
    _loaded = YES;
    [_records removeAllObjects];
    _revision++;
    _dirty = YES;
    os_unfair_lock_unlock(&_lock);
    [self flush];
}

@end

#pragma mark - 播放控制决策引擎

@implementation DKSmartPlaybackEngine {
    os_unfair_lock _lock;
    id<DKSettingsStore> _store;
    DKSmartPlaybackProgressStore *_progressStore;
    NSUInteger _configVersion;
    NSMutableDictionary<NSString *, NSNumber *> *_perWorkSpeeds;
    NSMutableArray<NSString *> *_perWorkSpeedOrder;
    NSUInteger _endEventCount;
    NSUInteger _autoNextScheduledCount;
    NSUInteger _stopAtEndCount;
    NSUInteger _guardSuppressedCount;
}

+ (instancetype)shared {
    static DKSmartPlaybackEngine *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[DKSmartPlaybackEngine alloc] initWithStore:NSUserDefaults.standardUserDefaults];
    });
    return instance;
}

+ (NSArray<NSNumber *> *)standardSpeedPresets {
    return @[ @0.5, @0.75, @1.0, @1.25, @1.5, @1.75, @2.0 ];
}

- (instancetype)initWithStore:(id<DKSettingsStore>)store {
    if ((self = [super init])) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _store = store ?: NSUserDefaults.standardUserDefaults;
        _progressStore = [[DKSmartPlaybackProgressStore alloc] initWithStore:_store];
        _configVersion = 1;
        _minSupportedSpeed = 0.5;
        _maxSupportedSpeed = 3.0;
        _verifiedSpeedSelector = @"unprobed";
        _verifiedSeekSelector = @"unprobed";
        _perWorkSpeeds = [NSMutableDictionary dictionary];
        _perWorkSpeedOrder = [NSMutableArray array];
    }
    return self;
}

- (id<DKSettingsStore>)store { return _store; }
- (DKSmartPlaybackProgressStore *)progressStore { return _progressStore; }

- (NSUInteger)configVersion {
    os_unfair_lock_lock(&_lock);
    NSUInteger v = _configVersion;
    os_unfair_lock_unlock(&_lock);
    return v;
}

- (BOOL)isEnabled {
    return DKPBReadBool(_store, DKSmartPlaybackEnabledKey, NO);
}

- (double)clampSpeed:(double)speed {
    if (!isfinite(speed) || speed <= 0.0) return 1.0;
    double lo = MAX(0.25, self.minSupportedSpeed);
    double hi = MIN(4.0, MAX(lo, self.maxSupportedSpeed));
    double clamped = fmax(lo, fmin(hi, speed));
    return round(clamped * 100.0) / 100.0;
}

- (BOOL)automaticallyAppliesSavedSpeed {
    // A saved value predates consent to automatically write into Douyin's player.
    return self.isEnabled && DKPBReadBool(_store, DKSmartPlaybackAutoApplySpeedKey, NO);
}

- (double)defaultSpeed {
    long long raw = DKPBReadInt(_store, DKSmartPlaybackDefaultSpeedX100Key, 100);
    return [self clampSpeed:(double)raw / 100.0];
}

- (DKSmartPlaybackSpeedMemoryMode)speedMemoryMode {
    long long raw = DKPBReadInt(_store, DKSmartPlaybackSpeedMemoryModeKey, DKSmartPlaybackSpeedMemoryDefaultOnly);
    if (raw < DKSmartPlaybackSpeedMemoryDefaultOnly || raw > DKSmartPlaybackSpeedMemoryPerWork) {
        return DKSmartPlaybackSpeedMemoryDefaultOnly;
    }
    return (DKSmartPlaybackSpeedMemoryMode)raw;
}

- (BOOL)isQuickSpeedMenuEnabled {
    return self.isEnabled && DKPBReadBool(_store, DKSmartPlaybackQuickSpeedMenuKey, NO);
}

- (DKSmartPlaybackEndBehavior)endBehavior {
    long long raw = DKPBReadInt(_store, DKSmartPlaybackEndBehaviorKey, DKSmartPlaybackEndFollowNative);
    if (raw < DKSmartPlaybackEndFollowNative || raw > DKSmartPlaybackEndAutoNext) {
        return DKSmartPlaybackEndFollowNative;
    }
    return (DKSmartPlaybackEndBehavior)raw;
}

- (BOOL)isAutoScrollSceneEnabled:(DKSmartFeedScene)scene {
    if (scene == DKSmartFeedSceneUnknown) return NO;
    return DKPBReadBool(_store, DKSmartPlaybackSceneKey(scene), NO);
}

- (NSTimeInterval)autoScrollDelaySeconds {
    long long tenths = DKPBReadInt(_store, DKSmartPlaybackAutoScrollDelayTenthsKey, 5);
    tenths = MAX(0LL, MIN(100LL, tenths));
    return (double)tenths / 10.0;
}

- (BOOL)isProgressMemoryEnabled {
    return self.isEnabled && DKPBReadBool(_store, DKSmartPlaybackProgressEnabledKey, NO);
}

- (NSUInteger)progressMemoryCapacity {
    long long cap = DKPBReadInt(_store, DKSmartPlaybackProgressCapacityKey, 500);
    return (NSUInteger)MAX(50LL, MIN(5000LL, cap));
}

- (double)targetSpeedForAwemeID:(NSString *)awemeID {
    if (!self.isEnabled) return 1.0;
    DKSmartPlaybackSpeedMemoryMode mode = self.speedMemoryMode;
    if (mode == DKSmartPlaybackSpeedMemoryPerWork && awemeID.length) {
        os_unfair_lock_lock(&_lock);
        NSNumber *saved = _perWorkSpeeds[awemeID];
        os_unfair_lock_unlock(&_lock);
        if (saved) return [self clampSpeed:saved.doubleValue];
    }
    if (mode == DKSmartPlaybackSpeedMemoryLastUsed) {
        long long last = DKPBReadInt(_store, DKSmartPlaybackLastSpeedX100Key, 0);
        if (last >= 25 && last <= 300) return [self clampSpeed:(double)last / 100.0];
    }
    return self.defaultSpeed;
}

- (double)applyUserSelectedSpeed:(double)requestedSpeed forAwemeID:(NSString *)awemeID {
    double speed = [self clampSpeed:requestedSpeed];
    long long x100 = (long long)llround(speed * 100.0);
    [_store setObject:@(kDKSmartPlaybackSchemaVersion) forKey:kDKSmartPlaybackSchemaKey];
    DKSmartPlaybackSpeedMemoryMode mode = self.speedMemoryMode;
    if (mode == DKSmartPlaybackSpeedMemoryLastUsed) {
        [_store setObject:@(x100) forKey:DKSmartPlaybackLastSpeedX100Key];
    } else if (mode == DKSmartPlaybackSpeedMemoryPerWork && awemeID.length) {
        os_unfair_lock_lock(&_lock);
        if (!_perWorkSpeeds[awemeID]) {
            [_perWorkSpeedOrder addObject:awemeID];
            if (_perWorkSpeedOrder.count > kDKPerWorkSpeedCacheLimit) {
                NSString *oldest = _perWorkSpeedOrder.firstObject;
                [_perWorkSpeedOrder removeObjectAtIndex:0];
                if (oldest) [_perWorkSpeeds removeObjectForKey:oldest];
            }
        }
        _perWorkSpeeds[awemeID] = @(speed);
        os_unfair_lock_unlock(&_lock);
    }
    return speed;
}

- (BOOL)shouldAllowAutoStartWithGuards:(DKSmartPlaybackGuardReason)guards {
    if (guards & (DKSmartPlaybackGuardManualPause | DKSmartPlaybackGuardAppBackgrounded | DKSmartPlaybackGuardAudioInterrupted)) {
        return NO;
    }
    return YES;
}

- (DKSmartPlaybackEndDecision *)evaluatePlaybackEndedForAwemeID:(NSString *)awemeID
                                                          scene:(DKSmartFeedScene)scene
                                                         isLive:(BOOL)isLive
                                                        isPhoto:(BOOL)isPhoto
                                                  isSpecialCard:(BOOL)isSpecialCard
                                                   activeGuards:(DKSmartPlaybackGuardReason)guards
                                                        arbiter:(DKFeedPagingArbiter *)arbiter {
    DKSmartPlaybackEndDecision *decision = [DKSmartPlaybackEndDecision new];
    decision.action = DKSmartPlaybackEndActionFollowNative;
    decision.reason = @"disabled";

    os_unfair_lock_lock(&_lock);
    _endEventCount++;
    os_unfair_lock_unlock(&_lock);

    if (!self.isEnabled) return decision;

    // 直播、图文、特殊卡片不触发播放自动化。
    if (isLive || isPhoto || isSpecialCard) {
        decision.reason = isLive ? @"exempt_live" : (isPhoto ? @"exempt_photo" : @"exempt_special_card");
        return decision;
    }

    // 任意交互或系统中断守护生效时暂停播放自动翻页，并仅取消对应来源/作品的任务（绝不误取消新页或过滤跳过任务）。
    DKSmartPlaybackGuardReason effectiveGuards = guards;
    if (self.manualAutoScrollPaused) effectiveGuards |= DKSmartPlaybackGuardManualAutoPause;
    if (effectiveGuards != DKSmartPlaybackGuardNone) {
        [arbiter cancelPendingForSource:DKFeedPagingSourcePlaybackAutoNext
                                awemeID:awemeID
                                 reason:DKFeedPagingStopReasonGuardBlocked
                  resetConsecutiveSkips:NO];
        os_unfair_lock_lock(&_lock);
        _guardSuppressedCount++;
        os_unfair_lock_unlock(&_lock);
        decision.reason = [NSString stringWithFormat:@"guard_blocked_%lu", (unsigned long)effectiveGuards];
        return decision;
    }

    DKSmartPlaybackEndBehavior behavior = self.endBehavior;
    if (behavior == DKSmartPlaybackEndFollowNative) {
        decision.reason = @"follow_native";
        return decision;
    }
    if (behavior == DKSmartPlaybackEndSingleLoop) {
        // 单条循环仅取消播放自动下一条任务，绝不误取消智能过滤自动跳过任务。
        [arbiter cancelPendingForSource:DKFeedPagingSourcePlaybackAutoNext
                                awemeID:awemeID
                                 reason:DKFeedPagingStopReasonDisabled
                  resetConsecutiveSkips:NO];
        decision.action = DKSmartPlaybackEndActionKeepLooping;
        decision.reason = @"single_loop";
        return decision;
    }
    if (behavior == DKSmartPlaybackEndStopAtEnd) {
        // 播完停止仅取消播放自动下一条任务，绝不误取消智能过滤自动跳过任务。
        [arbiter cancelPendingForSource:DKFeedPagingSourcePlaybackAutoNext
                                awemeID:awemeID
                                 reason:DKFeedPagingStopReasonDisabled
                  resetConsecutiveSkips:NO];
        os_unfair_lock_lock(&_lock);
        _stopAtEndCount++;
        os_unfair_lock_unlock(&_lock);
        decision.action = DKSmartPlaybackEndActionPauseAtEnd;
        decision.reason = @"stop_at_end";
        return decision;
    }

    // DKSmartPlaybackEndAutoNext：需要该场景开启自动翻页。
    if (![self isAutoScrollSceneEnabled:scene]) {
        decision.reason = @"scene_auto_scroll_disabled";
        return decision;
    }
    if (!awemeID.length) {
        decision.reason = @"missing_aweme_id";
        return decision;
    }

    NSTimeInterval delay = self.autoScrollDelaySeconds;
    DKFeedPagingStopReason stopReason = DKFeedPagingStopReasonNone;
    DKFeedPagingTicket *ticket = [arbiter requestPagingForAwemeID:awemeID
                                                            scene:scene
                                                           source:DKFeedPagingSourcePlaybackAutoNext
                                                            delay:delay
                                                        outReason:&stopReason];
    if (!ticket) {
        decision.reason = DKFeedPagingStopReasonName(stopReason);
        return decision;
    }

    os_unfair_lock_lock(&_lock);
    _autoNextScheduledCount++;
    os_unfair_lock_unlock(&_lock);
    decision.action = DKSmartPlaybackEndActionScheduleAutoNext;
    decision.pagingTicket = ticket;
    decision.delaySeconds = delay;
    decision.reason = @"auto_next_scheduled";
    return decision;
}

- (void)observeProgressForAwemeID:(NSString *)awemeID
                   elapsedSeconds:(double)elapsed
                     totalSeconds:(double)total
                              now:(NSTimeInterval)now {
    if (!self.isProgressMemoryEnabled || !awemeID.length) return;
    _progressStore.capacity = self.progressMemoryCapacity;
    [_progressStore recordPosition:elapsed duration:total forAwemeID:awemeID now:now];
}

- (void)markCompletedAwemeID:(NSString *)awemeID {
    if (!awemeID.length) return;
    [_progressStore clearPositionForAwemeID:awemeID];
}

- (void)flushProgressStore {
    [_progressStore flush];
}

- (double)safeResumePositionForAwemeID:(NSString *)awemeID duration:(double)durationSeconds {
    if (!self.isProgressMemoryEnabled || !self.seekCapabilityVerified || !awemeID.length) return 0.0;
    return [_progressStore resumePositionForAwemeID:awemeID duration:durationSeconds];
}

- (void)invalidateConfiguration {
    os_unfair_lock_lock(&_lock);
    _configVersion++;
    os_unfair_lock_unlock(&_lock);
    _progressStore.capacity = self.progressMemoryCapacity;
}

- (void)resetAllSettings {
    for (DKSettingsValue *value in DKSmartPlaybackBackupValues()) {
        if (value.kind == DKSettingsValueKindIntegerMap || value.kind == DKSettingsValueKindStringMap) {
            [value writeValue:@{} toStore:_store];
        } else {
            [_store removeObjectForKey:value.key];
        }
    }
    self.manualAutoScrollPaused = NO;
    os_unfair_lock_lock(&_lock);
    [_perWorkSpeeds removeAllObjects];
    [_perWorkSpeedOrder removeAllObjects];
    os_unfair_lock_unlock(&_lock);
    [self invalidateConfiguration];
}

- (NSString *)diagnosticsSummary {
    os_unfair_lock_lock(&_lock);
    NSUInteger ends = _endEventCount, autoNext = _autoNextScheduledCount, stops = _stopAtEndCount, guards = _guardSuppressedCount;
    NSUInteger perWork = _perWorkSpeeds.count;
    os_unfair_lock_unlock(&_lock);

    NSMutableArray<NSString *> *scenes = [NSMutableArray array];
    for (NSNumber *num in DKSmartFeedSupportedScenes()) {
        DKSmartFeedScene s = (DKSmartFeedScene)num.integerValue;
        if ([self isAutoScrollSceneEnabled:s]) [scenes addObject:DKSmartFeedSceneTitle(s)];
    }
    return [NSString stringWithFormat:
        @"智能播放总开关=%@ 自动应用保存的倍速=%@ 已存默认值=%.2fx 记忆模式=%ld 按作品缓存=%lu\n"
        @"循环行为=%@ 自动翻页场景=%@ 延迟=%.1fs 手动暂停自动翻页=%@\n"
        @"进度记忆=%@（已存 %lu 条，seek能力=%@:%@）倍速接口=%@:%@\n"
        @"播完事件=%lu 调度自动下一条=%lu 播完停止=%lu 守护阻断=%lu\n",
        self.isEnabled ? @"开启" : @"关闭",
        self.automaticallyAppliesSavedSpeed ? @"开启" : @"关闭（跟随抖音）", self.defaultSpeed, (long)self.speedMemoryMode, (unsigned long)perWork,
        DKSmartPlaybackEndBehaviorTitle(self.endBehavior),
        scenes.count ? [scenes componentsJoinedByString:@"、"] : @"无",
        self.autoScrollDelaySeconds,
        self.manualAutoScrollPaused ? @"是" : @"否",
        self.isProgressMemoryEnabled ? @"开启" : @"关闭",
        (unsigned long)_progressStore.count,
        self.seekCapabilityVerified ? @"已验证" : @"未验证/停用",
        self.verifiedSeekSelector ?: @"none",
        self.speedControlVerified ? @"已验证" : @"未验证",
        self.verifiedSpeedSelector ?: @"none",
        (unsigned long)ends, (unsigned long)autoNext, (unsigned long)stops, (unsigned long)guards];
}

@end
