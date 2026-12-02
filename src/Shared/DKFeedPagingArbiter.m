//
//  DKFeedPagingArbiter.m
//  跨模块作品流场景识别与翻页会话仲裁实现。
//

#import "DKFeedPagingArbiter.h"
#import <os/lock.h>

@interface DKFeedPagingTicket ()
@property (nonatomic, readwrite) NSUInteger sessionID;
@property (nonatomic, readwrite) NSUInteger generation;
@property (nonatomic, copy, readwrite) NSString *awemeID;
@property (nonatomic, readwrite) DKFeedPagingSource source;
@property (nonatomic, readwrite) DKSmartFeedScene scene;
@property (nonatomic, readwrite) NSTimeInterval delaySeconds;
@property (nonatomic, readwrite) NSTimeInterval scheduledAt;
@end

@implementation DKFeedPagingTicket

- (id)copyWithZone:(NSZone *)zone {
    DKFeedPagingTicket *copy = [[[self class] allocWithZone:zone] init];
    copy.sessionID = self.sessionID;
    copy.generation = self.generation;
    copy.awemeID = self.awemeID;
    copy.source = self.source;
    copy.scene = self.scene;
    copy.delaySeconds = self.delaySeconds;
    copy.scheduledAt = self.scheduledAt;
    return copy;
}

@end

@implementation DKFeedPagingArbiter {
    os_unfair_lock _lock;
    NSUInteger _currentSessionID;
    NSUInteger _currentGeneration;
    NSString *_currentAwemeID;
    DKSmartFeedScene _currentScene;
    NSUInteger _consecutiveSkipCount;
    NSUInteger _maxConsecutiveSkips;
    BOOL _inFlight;
    DKFeedPagingTicket *_pendingTicket;
    NSUInteger _lastExecutedSessionID;
    NSString *_lastExecutedAwemeID;
    DKFeedPagingStopReason _lastStopReason;
}

+ (instancetype)shared {
    static DKFeedPagingArbiter *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[DKFeedPagingArbiter alloc] init];
    });
    return instance;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _currentSessionID = 1;
        _currentGeneration = 1;
        _maxConsecutiveSkips = 5;
    }
    return self;
}

- (NSUInteger)currentSessionID {
    os_unfair_lock_lock(&_lock);
    NSUInteger value = _currentSessionID;
    os_unfair_lock_unlock(&_lock);
    return value;
}

- (NSUInteger)currentGeneration {
    os_unfair_lock_lock(&_lock);
    NSUInteger value = _currentGeneration;
    os_unfair_lock_unlock(&_lock);
    return value;
}

- (NSString *)currentAwemeID {
    os_unfair_lock_lock(&_lock);
    NSString *value = [_currentAwemeID copy];
    os_unfair_lock_unlock(&_lock);
    return value;
}

- (DKSmartFeedScene)currentScene {
    os_unfair_lock_lock(&_lock);
    DKSmartFeedScene value = _currentScene;
    os_unfair_lock_unlock(&_lock);
    return value;
}

- (NSUInteger)consecutiveSkipCount {
    os_unfair_lock_lock(&_lock);
    NSUInteger value = _consecutiveSkipCount;
    os_unfair_lock_unlock(&_lock);
    return value;
}

- (NSUInteger)maxConsecutiveSkips {
    os_unfair_lock_lock(&_lock);
    NSUInteger value = _maxConsecutiveSkips;
    os_unfair_lock_unlock(&_lock);
    return value;
}

- (void)setMaxConsecutiveSkips:(NSUInteger)maxConsecutiveSkips {
    NSUInteger clamped = MAX((NSUInteger)1, MIN((NSUInteger)20, maxConsecutiveSkips));
    os_unfair_lock_lock(&_lock);
    _maxConsecutiveSkips = clamped;
    os_unfair_lock_unlock(&_lock);
}

- (BOOL)inFlight {
    os_unfair_lock_lock(&_lock);
    BOOL value = _inFlight;
    os_unfair_lock_unlock(&_lock);
    return value;
}

- (DKFeedPagingTicket *)pendingTicket {
    os_unfair_lock_lock(&_lock);
    DKFeedPagingTicket *value = [_pendingTicket copy];
    os_unfair_lock_unlock(&_lock);
    return value;
}

- (DKFeedPagingStopReason)lastStopReason {
    os_unfair_lock_lock(&_lock);
    DKFeedPagingStopReason value = _lastStopReason;
    os_unfair_lock_unlock(&_lock);
    return value;
}

- (NSUInteger)beginWorkSessionWithAwemeID:(NSString *)awemeID
                                    scene:(DKSmartFeedScene)scene
                                     kept:(BOOL)kept {
    os_unfair_lock_lock(&_lock);
    BOOL sameWork = awemeID.length > 0 && _currentAwemeID.length > 0
        && [_currentAwemeID isEqualToString:awemeID] && _currentScene == scene;
    if (!sameWork) {
        _currentSessionID++;
        _currentGeneration++;
        _currentAwemeID = [awemeID copy];
        _currentScene = scene;
        _pendingTicket = nil;
        _inFlight = NO;
    }
    if (kept) {
        _consecutiveSkipCount = 0;
    }
    NSUInteger sid = _currentSessionID;
    os_unfair_lock_unlock(&_lock);
    return sid;
}

- (void)markCurrentWorkKept {
    os_unfair_lock_lock(&_lock);
    _consecutiveSkipCount = 0;
    os_unfair_lock_unlock(&_lock);
}

- (void)cancelPendingWithReason:(DKFeedPagingStopReason)reason resetConsecutiveSkips:(BOOL)reset {
    os_unfair_lock_lock(&_lock);
    _currentGeneration++;
    _pendingTicket = nil;
    _lastStopReason = reason;
    if (reset) _consecutiveSkipCount = 0;
    os_unfair_lock_unlock(&_lock);
}

- (BOOL)cancelTicketIfMatching:(DKFeedPagingTicket *)ticket
                        reason:(DKFeedPagingStopReason)reason
         resetConsecutiveSkips:(BOOL)reset {
    if (!ticket) return NO;
    BOOL matched = NO;
    os_unfair_lock_lock(&_lock);
    if (_pendingTicket
        && _pendingTicket.sessionID == ticket.sessionID
        && _pendingTicket.generation == ticket.generation
        && _pendingTicket.source == ticket.source
        && [_pendingTicket.awemeID isEqualToString:ticket.awemeID]) {
        _currentGeneration++;
        _pendingTicket = nil;
        _lastStopReason = reason;
        if (reset) _consecutiveSkipCount = 0;
        matched = YES;
    }
    os_unfair_lock_unlock(&_lock);
    return matched;
}

- (BOOL)cancelPendingForSource:(DKFeedPagingSource)source
                       awemeID:(NSString *)awemeID
                        reason:(DKFeedPagingStopReason)reason
         resetConsecutiveSkips:(BOOL)reset {
    if (source == DKFeedPagingSourceNone) return NO;
    BOOL matched = NO;
    os_unfair_lock_lock(&_lock);
    if (_pendingTicket
        && _pendingTicket.source == source
        && (!awemeID.length || [_pendingTicket.awemeID isEqualToString:awemeID])) {
        _currentGeneration++;
        _pendingTicket = nil;
        _lastStopReason = reason;
        if (reset) _consecutiveSkipCount = 0;
        matched = YES;
    }
    os_unfair_lock_unlock(&_lock);
    return matched;
}

- (void)notifyUserInteraction {
    [self cancelPendingWithReason:DKFeedPagingStopReasonUserCancelled resetConsecutiveSkips:YES];
}

- (void)notifyPageDisappeared {
    os_unfair_lock_lock(&_lock);
    _currentSessionID++;
    _currentGeneration++;
    _pendingTicket = nil;
    _inFlight = NO;
    _consecutiveSkipCount = 0;
    _lastStopReason = DKFeedPagingStopReasonStaleSession;
    os_unfair_lock_unlock(&_lock);
}

- (DKFeedPagingTicket *)requestPagingForAwemeID:(NSString *)awemeID
                                          scene:(DKSmartFeedScene)scene
                                         source:(DKFeedPagingSource)source
                                          delay:(NSTimeInterval)delay
                                      outReason:(DKFeedPagingStopReason *)outReason {
    DKFeedPagingStopReason reason = DKFeedPagingStopReasonNone;
    DKFeedPagingTicket *ticket = nil;
    os_unfair_lock_lock(&_lock);
    if (!awemeID.length || source == DKFeedPagingSourceNone) {
        reason = DKFeedPagingStopReasonDisabled;
    } else if (_inFlight) {
        reason = DKFeedPagingStopReasonInFlight;
    } else if (_currentAwemeID.length && ![_currentAwemeID isEqualToString:awemeID]) {
        reason = DKFeedPagingStopReasonStaleSession;
    } else if (_lastExecutedSessionID == _currentSessionID && [_lastExecutedAwemeID isEqualToString:awemeID]) {
        reason = DKFeedPagingStopReasonDuplicate;
    } else if (source == DKFeedPagingSourceFilterAutoSkip && _consecutiveSkipCount >= _maxConsecutiveSkips) {
        reason = DKFeedPagingStopReasonMaxConsecutiveSkips;
    } else if (_pendingTicket) {
        if (_pendingTicket.source == DKFeedPagingSourceFilterAutoSkip && source == DKFeedPagingSourcePlaybackAutoNext) {
            reason = DKFeedPagingStopReasonSupersededByFilter;
        } else if (_pendingTicket.source == source && [_pendingTicket.awemeID isEqualToString:awemeID]) {
            reason = DKFeedPagingStopReasonDuplicate;
        } else if (source == DKFeedPagingSourceFilterAutoSkip && _pendingTicket.source == DKFeedPagingSourcePlaybackAutoNext) {
            // 过滤自动跳过优先级高于播完自动下一条：作废旧播放任务，颁布新 generation。
            _currentGeneration++;
            _pendingTicket = nil;
        }
    }

    if (reason == DKFeedPagingStopReasonNone) {
        if (!_currentAwemeID.length) {
            _currentAwemeID = [awemeID copy];
            _currentScene = scene;
        }
        _currentGeneration++;
        ticket = [DKFeedPagingTicket new];
        ticket.sessionID = _currentSessionID;
        ticket.generation = _currentGeneration;
        ticket.awemeID = awemeID;
        ticket.source = source;
        ticket.scene = scene;
        ticket.delaySeconds = MAX(0.0, delay);
        ticket.scheduledAt = NSDate.date.timeIntervalSince1970;
        _pendingTicket = ticket;
    } else {
        _lastStopReason = reason;
    }
    DKFeedPagingTicket *result = [ticket copy];
    os_unfair_lock_unlock(&_lock);
    if (outReason) *outReason = reason;
    return result;
}

- (BOOL)beginExecutionForTicket:(DKFeedPagingTicket *)ticket
                     currentRow:(NSInteger)currentRow
                      totalRows:(NSInteger)totalRows
                      outReason:(DKFeedPagingStopReason *)outReason {
    DKFeedPagingStopReason reason = DKFeedPagingStopReasonNone;
    BOOL allowed = NO;
    os_unfair_lock_lock(&_lock);
    if (!ticket) {
        reason = DKFeedPagingStopReasonDisabled;
    } else if (_inFlight) {
        reason = DKFeedPagingStopReasonInFlight;
    } else if (ticket.sessionID != _currentSessionID || ![ticket.awemeID isEqualToString:_currentAwemeID]) {
        reason = DKFeedPagingStopReasonStaleSession;
    } else if (ticket.generation != _currentGeneration || !_pendingTicket || _pendingTicket.generation != ticket.generation) {
        reason = DKFeedPagingStopReasonStaleGeneration;
    } else if (_lastExecutedSessionID == ticket.sessionID && [_lastExecutedAwemeID isEqualToString:ticket.awemeID]) {
        reason = DKFeedPagingStopReasonDuplicate;
    } else if (ticket.source == DKFeedPagingSourceFilterAutoSkip && _consecutiveSkipCount >= _maxConsecutiveSkips) {
        reason = DKFeedPagingStopReasonMaxConsecutiveSkips;
        _pendingTicket = nil;
    } else if (totalRows >= 0 && currentRow >= 0 && currentRow + 1 >= totalRows) {
        reason = DKFeedPagingStopReasonEndOfFeed;
        _pendingTicket = nil;
    } else {
        _inFlight = YES;
        _pendingTicket = nil;
        _lastExecutedSessionID = ticket.sessionID;
        _lastExecutedAwemeID = [ticket.awemeID copy];
        if (ticket.source == DKFeedPagingSourceFilterAutoSkip) {
            _consecutiveSkipCount++;
        } else {
            _consecutiveSkipCount = 0;
        }
        allowed = YES;
    }
    if (!allowed) _lastStopReason = reason;
    os_unfair_lock_unlock(&_lock);
    if (outReason) *outReason = reason;
    return allowed;
}

- (void)finishExecutionSuccess:(BOOL)success {
    os_unfair_lock_lock(&_lock);
    _inFlight = NO;
    if (!success) {
        _lastStopReason = DKFeedPagingStopReasonNoNextTarget;
    }
    os_unfair_lock_unlock(&_lock);
}

- (void)reset {
    os_unfair_lock_lock(&_lock);
    _currentSessionID++;
    _currentGeneration++;
    _currentAwemeID = nil;
    _currentScene = DKSmartFeedSceneUnknown;
    _consecutiveSkipCount = 0;
    _inFlight = NO;
    _pendingTicket = nil;
    _lastExecutedSessionID = 0;
    _lastExecutedAwemeID = nil;
    _lastStopReason = DKFeedPagingStopReasonNone;
    os_unfair_lock_unlock(&_lock);
}

@end

NSArray<NSNumber *> *DKSmartFeedSupportedScenes(void) {
    return @[
        @(DKSmartFeedSceneRecommend),
        @(DKSmartFeedSceneFollowing),
        @(DKSmartFeedSceneSearch),
        @(DKSmartFeedSceneProfile),
        @(DKSmartFeedSceneFriends),
        @(DKSmartFeedSceneDetail),
    ];
}

NSString *DKSmartFeedSceneID(DKSmartFeedScene scene) {
    switch (scene) {
        case DKSmartFeedSceneRecommend: return @"recommend";
        case DKSmartFeedSceneFollowing: return @"following";
        case DKSmartFeedSceneSearch: return @"search";
        case DKSmartFeedSceneProfile: return @"profile";
        case DKSmartFeedSceneFriends: return @"friends";
        case DKSmartFeedSceneDetail: return @"detail";
        default: return @"unknown";
    }
}

NSString *DKSmartFeedSceneTitle(DKSmartFeedScene scene) {
    switch (scene) {
        case DKSmartFeedSceneRecommend: return @"推荐流";
        case DKSmartFeedSceneFollowing: return @"关注流";
        case DKSmartFeedSceneSearch: return @"搜索结果";
        case DKSmartFeedSceneProfile: return @"个人主页";
        case DKSmartFeedSceneFriends: return @"朋友页";
        case DKSmartFeedSceneDetail: return @"作品详情";
        default: return @"未知场景";
    }
}

NSString *DKFeedPagingStopReasonName(DKFeedPagingStopReason reason) {
    switch (reason) {
        case DKFeedPagingStopReasonNone: return @"none";
        case DKFeedPagingStopReasonDisabled: return @"disabled";
        case DKFeedPagingStopReasonUserCancelled: return @"user_cancelled";
        case DKFeedPagingStopReasonInFlight: return @"in_flight";
        case DKFeedPagingStopReasonDuplicate: return @"duplicate";
        case DKFeedPagingStopReasonMaxConsecutiveSkips: return @"max_consecutive_skips";
        case DKFeedPagingStopReasonStaleSession: return @"stale_session";
        case DKFeedPagingStopReasonStaleGeneration: return @"stale_generation";
        case DKFeedPagingStopReasonEndOfFeed: return @"end_of_feed";
        case DKFeedPagingStopReasonGuardBlocked: return @"guard_blocked";
        case DKFeedPagingStopReasonSupersededByFilter: return @"superseded_by_filter";
        case DKFeedPagingStopReasonNoNextTarget: return @"no_next_target";
    }
    return @"unknown";
}

DKSmartFeedScene DKSmartFeedSceneClassify(NSString *referString,
                                          NSString *controllerClassName,
                                          BOOL isFamiliarAncestor,
                                          BOOL isDetailAncestor,
                                          BOOL isProfileContext) {
    NSString *refer = [referString isKindOfClass:NSString.class] ? referString.lowercaseString : @"";
    NSString *cls = [controllerClassName isKindOfClass:NSString.class] ? controllerClassName : @"";

    if ([refer isEqualToString:@"homepage_hot"]) return DKSmartFeedSceneRecommend;
    if ([refer isEqualToString:@"homepage_follow"]) return DKSmartFeedSceneFollowing;
    if ([refer isEqualToString:@"homepage_familiar"] || isFamiliarAncestor) return DKSmartFeedSceneFriends;
    if ([refer isEqualToString:@"general_search"] || [refer isEqualToString:@"search_result"]
        || [refer isEqualToString:@"search_video"] || [refer hasPrefix:@"search_"]
        || [cls containsString:@"Search"]) {
        return DKSmartFeedSceneSearch;
    }
    if ([refer isEqualToString:@"personal_homepage"] || [refer isEqualToString:@"others_homepage"]
        || [refer isEqualToString:@"user_homepage"] || isProfileContext
        || [cls isEqualToString:@"AWEUserPostsDataManager"]
        || [cls containsString:@"Profile"]) {
        return DKSmartFeedSceneProfile;
    }
    if (isDetailAncestor || [cls isEqualToString:@"AWEAwemeDetailTableViewController"]
        || [cls isEqualToString:@"AWEAwemeIMDetailTableViewController"]) {
        return DKSmartFeedSceneDetail;
    }
    return DKSmartFeedSceneUnknown;
}
