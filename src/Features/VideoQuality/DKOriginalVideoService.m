#import "DKOriginalVideoInternal.h"
#import "DKVideoQualityRuntime.h"

@interface DKOriginalSubscriber : NSObject
@property (nonatomic, strong) DKOriginalVideoRequest *token;
@property (nonatomic, copy) NSArray<DKOriginalVideoCandidate *> *native;
@property (nonatomic, copy) NSString *purpose;
@property (nonatomic, copy) NSString *awemeID;
@property (nonatomic, copy) void (^completion)(DKOriginalVideoResult *);
@property (nonatomic) NSTimeInterval started;
@property (nonatomic) BOOL cacheHit;
@property (nonatomic) BOOL delivered;
@property (nonatomic) NSUInteger generation;
@property (nonatomic, strong) DKOriginalParsedMedia *parsedMedia;
@end
@implementation DKOriginalSubscriber
@end

@interface DKOriginalWork : NSObject
@property (nonatomic, copy) NSString *awemeID;
@property (nonatomic, copy) NSString *shareURL;
@property (nonatomic, strong) NSMutableArray<DKOriginalSubscriber *> *subscribers;
@property (nonatomic, strong) NSMutableArray<DKOriginalVideoRequest *> *requests;
@property (nonatomic, strong) NSMutableArray<DKOriginalVideoCandidate *> *verified;
@property (nonatomic, strong) DKOriginalParsedMedia *parsedMedia;
@property (nonatomic) BOOL running;
@property (nonatomic) BOOL completed;
@property (nonatomic) NSUInteger remaining;
@property (nonatomic) NSUInteger generation;
@property (nonatomic) NSTimeInterval started;
@end
@implementation DKOriginalWork
- (instancetype)init { if ((self = [super init])) { _subscribers = [NSMutableArray array]; _requests = [NSMutableArray array]; _verified = [NSMutableArray array]; } return self; }
@end

@interface DKOriginalProbeFlight : NSObject
@property (nonatomic, strong) DKOriginalVideoRequest *underlying;
@property (nonatomic, copy) NSString *url;
@property (nonatomic) NSUInteger generation;
@property (nonatomic) BOOL started;
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *observers;
@end
@implementation DKOriginalProbeFlight
- (instancetype)init { if ((self = [super init])) _observers = [NSMutableDictionary dictionary]; return self; }
@end

@interface DKOriginalVideoService ()
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) NSMutableDictionary<NSString *, DKOriginalWork *> *works;
@property (nonatomic, strong) NSMutableArray<DKOriginalWork *> *pending;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *cache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *probeCache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, DKOriginalProbeFlight *> *probeFlights;
@property (nonatomic) NSUInteger active;
@property (nonatomic) NSUInteger activeProbes;
@property (nonatomic, strong) NSMutableArray<DKOriginalProbeFlight *> *pendingProbes;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *URLGenerations;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *awemeGenerations;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<NSString *> *> *awemeURLs;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *completeFileProbes;
@property (nonatomic, strong) NSMutableArray<NSString *> *completeFileProbeOrder;
@end

// The resolver queue owns the probe cache. Evict just the earliest expiry so
// crossing the limit cannot force every recently verified URL to be probed again.
static void DKMakeRoomForProbe(NSMutableDictionary<NSString *, NSDictionary *> *cache, NSString *url) {
    if (cache.count < 64 || cache[url]) return;
    NSString *oldest = nil;
    NSTimeInterval earliest = 0;
    for (NSString *key in cache) {
        NSTimeInterval expiry = [cache[key][@"expires"] doubleValue];
        if (!oldest || expiry < earliest) {
            earliest = expiry;
            oldest = key;
        }
    }
    [cache removeObjectForKey:oldest];
}

@implementation DKOriginalVideoService
+ (instancetype)shared {
    static DKOriginalVideoService *service; static dispatch_once_t once;
    dispatch_once(&once, ^{ service = [self new]; }); return service;
}
- (instancetype)init {
    if ((self = [super init])) {
        _queue = dispatch_queue_create("com.dye.original.resolver", DISPATCH_QUEUE_SERIAL);
        _works = [NSMutableDictionary dictionary]; _pending = [NSMutableArray array];
        _cache = [NSMutableDictionary dictionary]; _probeCache = [NSMutableDictionary dictionary];
        _probeFlights = [NSMutableDictionary dictionary];
        _pendingProbes = [NSMutableArray array]; _URLGenerations = [NSMutableDictionary dictionary]; _awemeGenerations = [NSMutableDictionary dictionary]; _awemeURLs = [NSMutableDictionary dictionary];
        _completeFileProbes = [NSMutableDictionary dictionary]; _completeFileProbeOrder = [NSMutableArray array];
    }
    return self;
}
- (DKOriginalVideoCandidate *)cachedCandidateForAwemeID:(NSString *)awemeID {
    @synchronized (self.cache) {
        NSDictionary *entry = self.cache[awemeID ?: @""];
        if ([entry[@"expires"] doubleValue] <= NSDate.date.timeIntervalSince1970 || [entry[@"generation"] unsignedIntegerValue] != [self.awemeGenerations[awemeID ?: @""] unsignedIntegerValue]) return nil;
        return [entry[@"candidates"] firstObject] ? [[entry[@"candidates"] firstObject] copy] : nil;
    }
}
- (void)recordCompleteFileProfile:(DKVideoQualityProfile *)profile
                       forAwemeID:(NSString *)awemeID
                           source:(NSString *)source
                         gearName:(NSString *)gearName {
    if (!awemeID.length || !profile || !profile.measured || !profile.complete) return;
    @synchronized (self.completeFileProbes) {
        if (!self.completeFileProbes[awemeID]) {
            [self.completeFileProbeOrder addObject:[awemeID copy]];
            if (self.completeFileProbeOrder.count > 64) {
                NSString *oldest = self.completeFileProbeOrder.firstObject;
                [self.completeFileProbeOrder removeObjectAtIndex:0];
                if (oldest) [self.completeFileProbes removeObjectForKey:oldest];
            }
        }
        self.completeFileProbes[awemeID] = @{
            @"profile": [profile copy],
            @"source": source.length ? [source copy] : @"unknown",
            @"gear_name": gearName.length ? [gearName copy] : @"unknown",
            @"recorded_at": @(NSDate.date.timeIntervalSince1970),
        };
    }
}
- (NSDictionary *)cachedCompleteFileProbeForAwemeID:(NSString *)awemeID {
    if (!awemeID.length) return nil;
    @synchronized (self.completeFileProbes) {
        NSDictionary *entry = self.completeFileProbes[awemeID];
        if (!entry) return nil;
        return @{
            @"profile": [entry[@"profile"] copy],
            @"source": entry[@"source"] ?: @"unknown",
            @"gear_name": entry[@"gear_name"] ?: @"unknown",
            @"recorded_at": entry[@"recorded_at"] ?: @(0),
        };
    }
}
- (void)invalidateAwemeID:(NSString *)awemeID {
    NSString *identifier = awemeID ?: @"";
    @synchronized (self.cache) {
        self.awemeGenerations[identifier] = @([self.awemeGenerations[identifier] unsignedIntegerValue] + 1);
        [self.cache removeObjectForKey:identifier];
    }
    dispatch_async(self.queue, ^{
        @synchronized (self.cache) { [self.cache removeObjectForKey:identifier]; }
        for (NSString *url in self.awemeURLs[identifier]) {
            [self.probeCache removeObjectForKey:url];
            self.URLGenerations[url] = @([self.URLGenerations[url] unsignedIntegerValue] + 1);
        }
        [self.awemeURLs removeObjectForKey:identifier];
        DKOriginalWork *work = self.works[identifier];
        if (work) {
            work.completed = YES;
            for (DKOriginalVideoRequest *request in work.requests) [request cancel];
            for (DKOriginalSubscriber *sub in work.subscribers) [self deliver:sub candidate:nil baseline:sub.native.firstObject reason:@"link_invalidated"];
            [self.works removeObjectForKey:identifier]; [self.pending removeObject:work];
            if (work.running && self.active) self.active--;
            [self drain];
        }
    });
}
- (BOOL)allowed {
    return !DKVideoQualityWifiOnlyEnabled() || DKVideoQualityIsUnmeteredWiFi();
}
- (void)deliver:(DKOriginalSubscriber *)sub candidate:(DKOriginalVideoCandidate *)candidate
        baseline:(DKOriginalVideoCandidate *)baseline reason:(NSString *)reason {
    if (sub.delivered || sub.token.isCancelled) return;
    @synchronized (self.cache) {
        if (candidate && sub.generation != [self.awemeGenerations[sub.awemeID] unsignedIntegerValue]) { candidate = nil; reason = @"link_invalidated"; }
    }
    sub.delivered = YES;
    DKOriginalVideoResult *result = [DKOriginalVideoResult new];
    result.candidate = [candidate copy]; result.nativeBaseline = [baseline copy]; result.parsedMedia = [sub.parsedMedia copy]; result.reason = reason ?: @"native_highest";
    result.cacheHit = sub.cacheHit; result.elapsed = NSDate.date.timeIntervalSince1970 - sub.started;
    [sub.token setCancellationHandler:^{}];
    DKVideoQualityLog(@"resolver_decision", sub.awemeID, @{@"purpose": sub.purpose,
        @"source": candidate ? @"third_party" : @"native", @"fallback": @(!candidate), @"reason": result.reason,
        @"elapsed_ms": @(result.elapsed * 1000), @"cache_hit": @(result.cacheHit),
        @"native": [baseline.profile diagnosticFields] ?: @{}, @"selected": [candidate.profile diagnosticFields] ?: @{},
        @"player_actual": @"unobserved"});
    dispatch_async(dispatch_get_main_queue(), ^{
        if (sub.token.isCancelled) return;
        @synchronized (self.cache) {
            if (result.candidate && sub.generation != [self.awemeGenerations[sub.awemeID] unsignedIntegerValue]) {
                result.candidate = nil; result.reason = @"link_invalidated";
                DKVideoQualityLog(@"resolver_result_invalidated", sub.awemeID, @{@"source": @"native", @"fallback": @YES, @"reason": result.reason});
            }
        }
        sub.completion(result);
    });
}
- (void)drainProbes {
    while (self.activeProbes < 4 && self.pendingProbes.count) {
        DKOriginalProbeFlight *flight = self.pendingProbes.firstObject;
        [self.pendingProbes removeObjectAtIndex:0];
        NSString *url = flight.url;
        if (self.probeFlights[url] != flight || !flight.observers.count) continue;
        flight.started = YES; self.activeProbes++;
        flight.underlying = DKOriginalProbeURL([NSURL URLWithString:url], NO, ^(DKVideoQualityProfile *profile, NSString *reason) {
            dispatch_async(self.queue, ^{
                if (self.probeFlights[url] != flight) return;
                [self.probeFlights removeObjectForKey:url];
                if (self.activeProbes) self.activeProbes--;
                BOOL validGeneration = flight.generation == [self.URLGenerations[url] unsignedIntegerValue];
                DKVideoQualityProfile *currentProfile = validGeneration ? profile : nil;
                NSString *currentReason = validGeneration ? reason : @"probe_invalidated";
                if (currentProfile.measured) {
                    DKMakeRoomForProbe(self.probeCache, url);
                    self.probeCache[url] = @{@"profile": [currentProfile copy], @"expires": @(NSDate.date.timeIntervalSince1970 + 45)};
                }
                NSArray *callbacks = flight.observers.allValues; [flight.observers removeAllObjects];
                for (void (^callback)(DKVideoQualityProfile *, NSString *) in callbacks) callback(currentProfile, currentReason);
                [self drainProbes];
            });
        });
    }
}
- (DKOriginalVideoRequest *)probe:(NSString *)url completion:(void (^)(DKVideoQualityProfile *, NSString *))completion {
    DKOriginalVideoRequest *consumer = [DKOriginalVideoRequest new];
    NSDictionary *cached = self.probeCache[url];
    if ([cached[@"expires"] doubleValue] > NSDate.date.timeIntervalSince1970) {
        NSUInteger generation = [self.URLGenerations[url] unsignedIntegerValue];
        dispatch_async(self.queue, ^{
            if (consumer.isCancelled) return;
            BOOL current = generation == [self.URLGenerations[url] unsignedIntegerValue];
            completion(current ? [cached[@"profile"] copy] : nil, current ? nil : @"probe_invalidated");
        }); return consumer;
    }
    NSString *identifier = NSUUID.UUID.UUIDString;
    DKOriginalProbeFlight *flight = self.probeFlights[url];
    if (!flight && self.pendingProbes.count >= 24) {
        dispatch_async(self.queue, ^{ if (!consumer.isCancelled) completion(nil, @"probe_queue_limit"); }); return consumer;
    }
    if (!flight) {
        flight = [DKOriginalProbeFlight new]; flight.url = url;
        flight.generation = [self.URLGenerations[url] unsignedIntegerValue];
        self.probeFlights[url] = flight; [self.pendingProbes addObject:flight];
    }
    flight.observers[identifier] = [^(DKVideoQualityProfile *profile, NSString *reason) {
        if (!consumer.isCancelled) completion([profile copy], reason);
        [consumer setCancellationHandler:^{}];
    } copy];
    __weak typeof(self) weakSelf = self;
    [consumer setCancellationHandler:^{
        DKOriginalVideoService *service = weakSelf;
        if (!service) return;
        dispatch_async(service.queue, ^{
            DKOriginalProbeFlight *current = service.probeFlights[url];
            if (current != flight) return;
            [current.observers removeObjectForKey:identifier];
            if (!current.observers.count) {
                [current.underlying cancel]; [service.probeFlights removeObjectForKey:url];
                [service.pendingProbes removeObject:current];
                if (current.started && service.activeProbes) service.activeProbes--;
                [service drainProbes];
            }
        });
    }];
    [self drainProbes];
    return consumer;
}
// Retry mirrors of the same native highest gear; never substitute a lower native tier.
- (DKOriginalVideoRequest *)probeNative:(DKOriginalVideoCandidate *)native index:(NSUInteger)index
                           completion:(void (^)(DKVideoQualityProfile *, NSString *))completion {
    DKOriginalVideoRequest *outer = [DKOriginalVideoRequest new];
    if (index >= MIN(native.urls.count, (NSUInteger)2)) {
        dispatch_async(self.queue, ^{ if (!outer.isCancelled) completion(nil, @"native_probe_unverified"); }); return outer;
    }
    DKOriginalVideoRequest *inner = [self probe:native.urls[index] completion:^(DKVideoQualityProfile *profile, NSString *reason) {
        if (outer.isCancelled) return;
        if (profile.measured || index + 1 >= MIN(native.urls.count, (NSUInteger)2)) {
            [outer setCancellationHandler:^{}]; completion(profile, reason); return;
        }
        DKOriginalVideoRequest *next = [self probeNative:native index:index + 1 completion:completion];
        [outer setCancellationHandler:^{ [next cancel]; }];
    }];
    [outer setCancellationHandler:^{ [inner cancel]; }];
    return outer;
}

static DKVideoQualityProfile *DKKnownNativeFloor(DKVideoQualityProfile *actual, DKVideoQualityProfile *declared) {
    DKVideoQualityProfile *floor = [actual copy];
    if (declared.width > 0 && declared.height > 0) { floor.width = declared.width; floor.height = declared.height; }
    if (declared.fps > 0) floor.fps = MAX(floor.fps, declared.fps);
    if (declared.bitrate > 0) floor.bitrate = MAX(floor.bitrate, declared.bitrate);
    if (declared.hdr >= 0) floor.hdr = MAX(floor.hdr, declared.hdr);
    if (declared.duration > 0) floor.duration = declared.duration;
    return floor;
}

- (void)selectFor:(DKOriginalSubscriber *)sub candidates:(NSArray<DKOriginalVideoCandidate *> *)candidates reason:(NSString *)reason {
    if (sub.token.isCancelled || sub.delivered) return;
    DKOriginalVideoCandidate *native = nil;
    for (DKOriginalVideoCandidate *entry in sub.native) if (!entry.separateTracks && entry.urls.count) { native = entry; break; }
    if (![self allowed]) { [self deliver:sub candidate:nil baseline:native reason:@"wifi_only_policy"]; return; }
    if (!candidates.count || !native.urls.count) { [self deliver:sub candidate:nil baseline:native reason:reason ?: @"native_baseline_missing"]; return; }
    NSString *expectedID = nil;
    for (DKOriginalVideoCandidate *known in sub.native) {
        if (!known.videoID.length) continue;
        if (expectedID && ![expectedID isEqualToString:known.videoID]) { [self deliver:sub candidate:nil baseline:native reason:@"native_media_identity_conflict"]; return; }
        expectedID = known.videoID;
    }
    if (!expectedID.length) { [self deliver:sub candidate:nil baseline:native reason:@"media_identity_unverified"]; return; }
    DKOriginalVideoRequest *baselineRequest = [self probeNative:native index:0 completion:^(DKVideoQualityProfile *profile, NSString *probeReason) {
        if (sub.token.isCancelled) return;
        DKOriginalVideoCandidate *baseline = [native copy];
        if (profile) baseline.profile = profile;
        if (!profile.measured) { [self deliver:sub candidate:nil baseline:baseline reason:probeReason ?: @"native_probe_unverified"]; return; }
        NSString *rejection = @"no_non_regressing_candidate";
        for (DKOriginalVideoCandidate *candidate in candidates) {
            if (candidate.videoID.length > 0 && ![expectedID isEqualToString:candidate.videoID]) { rejection = @"media_identity_mismatch"; continue; }
            rejection = DKOriginalQualityRejection(candidate.profile, profile, NO);
            // Protect known higher native declarations even when their CDN redirects
            // to a lower stream, or when a higher native gear uses ByteVC2.
            if (!rejection) for (DKOriginalVideoCandidate *known in sub.native) {
                DKVideoQualityProfile *declared = known.profile;
                if (known.separateTracks && (declared.width <= 0 || declared.height <= 0 || !isfinite(declared.fps) || declared.fps <= 0 || declared.bitrate <= 0 || (declared.hdr != 0 && declared.hdr != 1))) {
                    rejection = @"native_separate_track_metadata_incomplete"; break;
                }
                rejection = DKOriginalQualityRejection(candidate.profile, DKKnownNativeFloor(profile, declared), NO);
                if (rejection) break;
            }
            DKVideoQualityLog(@"candidate_comparison", sub.awemeID, @{@"native": profile.diagnosticFields,
                @"third_party": candidate.profile.diagnosticFields, @"reason": rejection ?: @"verified_no_regression"});
            if (!rejection) {
                if (![self allowed]) { [self deliver:sub candidate:nil baseline:baseline reason:@"wifi_only_policy_changed"]; return; }
                DKOriginalVideoCandidate *accepted = [candidate copy];
                if (!accepted.videoID.length) {
                    accepted.videoID = expectedID;
                    @synchronized (self.cache) {
                        NSDictionary *cachedEntry = self.cache[sub.awemeID];
                        if (cachedEntry && [cachedEntry[@"generation"] unsignedIntegerValue] == sub.generation) {
                            NSMutableArray<DKOriginalVideoCandidate *> *updatedList = [NSMutableArray array];
                            for (DKOriginalVideoCandidate *entry in cachedEntry[@"candidates"]) {
                                DKOriginalVideoCandidate *cloned = [entry copy];
                                if (!cloned.videoID.length && [cloned.urls isEqual:accepted.urls]) cloned.videoID = expectedID;
                                [updatedList addObject:cloned];
                            }
                            NSMutableDictionary *mutEntry = [cachedEntry mutableCopy];
                            mutEntry[@"candidates"] = [updatedList copy];
                            self.cache[sub.awemeID] = [mutEntry copy];
                        }
                    }
                }
                [self deliver:sub candidate:accepted baseline:baseline reason:@"verified_no_regression"]; return;
            }
        }
        [self deliver:sub candidate:nil baseline:baseline reason:rejection];
    }];
    [sub.token setCancellationHandler:^{ [baselineRequest cancel]; }];
}

- (void)drain {
    while (self.active < 2 && self.pending.count) {
        DKOriginalWork *work = self.pending.firstObject; [self.pending removeObjectAtIndex:0];
        if (self.works[work.awemeID] != work || !work.subscribers.count) continue;
        work.running = YES; self.active++;
        if (![self allowed]) { [self finishWork:work reason:@"wifi_only_policy"]; continue; }
        work.started = NSDate.date.timeIntervalSince1970;
        DKVideoQualityLog(@"api_request", work.awemeID, @{@"source": @"third_party", @"cache_hit": @NO});
        DKOriginalVideoRequest *request = DKOriginalFetchPublicLink(work.shareURL, ^(NSData *body, NSInteger status, NSString *transportReason) {
            dispatch_async(self.queue, ^{
                if (self.works[work.awemeID] != work || work.completed) return;
                NSString *parseReason = transportReason;
                DKOriginalParsedMedia *parsedMedia = body ? DKOriginalParseMediaResponse(body, status, work.awemeID, &parseReason) : nil;
                work.parsedMedia = parsedMedia;
                for (DKOriginalSubscriber *s in work.subscribers) s.parsedMedia = parsedMedia;
                NSArray *parsed = parsedMedia ? parsedMedia.videoCandidates : @[];
                if (parsedMedia && !parsed.count && !parseReason) parseReason = @"interface_not_video";
                id envelope = body ? [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL] : nil;
                id apiCode = [envelope isKindOfClass:NSDictionary.class] ? envelope[@"code"] : nil;
                if (![apiCode isKindOfClass:NSNumber.class]) apiCode = @"unknown";
                DKVideoQualityLog(@"api_response", work.awemeID, @{@"http_status": @(status), @"interface_code": apiCode,
                    @"elapsed_ms": @((NSDate.date.timeIntervalSince1970 - work.started) * 1000), @"candidate_count": @(parsed.count),
                    @"reason": parseReason ?: @"schema_valid"});
                if (!parsed.count) { [self finishWork:work reason:parseReason ?: @"api_no_video"]; return; }
                if (![self allowed]) { [self finishWork:work reason:@"wifi_only_policy_changed"]; return; }
                // Bounded metadata probes of the three best declared candidates. Labels
                // only schedule probes; they can never approve a candidate.
                NSArray<DKOriginalVideoCandidate *> *top = [parsed subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)3, parsed.count))];
                work.remaining = top.count;
                for (DKOriginalVideoCandidate *candidate in top) {
                    DKOriginalVideoRequest *probe = [self probe:candidate.urls.firstObject completion:^(DKVideoQualityProfile *profile, NSString *probeReason) {
                        if (self.works[work.awemeID] != work || work.completed) return;
                        if (profile.measured) {
                            DKOriginalVideoCandidate *verified = [candidate copy]; verified.profile = profile;
                            [work.verified addObject:verified];
                        }
                        DKVideoQualityLog(@"third_party_probe", work.awemeID, @{@"declared": candidate.profile.diagnosticFields,
                            @"actual": profile.diagnosticFields ?: @{}, @"reason": probeReason ?: @"metadata_measured"});
                        if (--work.remaining == 0) [self finishWork:work reason:work.verified.count ? nil : @"third_party_probe_failed"];
                    }];
                    [work.requests addObject:probe];
                }
            });
        });
        [work.requests addObject:request];
    }
}
- (void)finishWork:(DKOriginalWork *)work reason:(NSString *)reason {
    if (work.completed || self.works[work.awemeID] != work) return;
    work.completed = YES;
    [self.works removeObjectForKey:work.awemeID];
    if (work.running && self.active) self.active--;
    [work.verified sortUsingComparator:^NSComparisonResult(DKOriginalVideoCandidate *a, DKOriginalVideoCandidate *b) {
        DKVideoQualityProfile *x = a.profile, *y = b.profile;
        if (x.width * x.height != y.width * y.height) return x.width * x.height > y.width * y.height ? NSOrderedAscending : NSOrderedDescending;
        if (fabs(x.fps - y.fps) > 0.1) return x.fps > y.fps ? NSOrderedAscending : NSOrderedDescending;
        if (x.hdr != y.hdr) return x.hdr > y.hdr ? NSOrderedAscending : NSOrderedDescending;
        if (x.bitrate != y.bitrate) return x.bitrate > y.bitrate ? NSOrderedAscending : NSOrderedDescending;
        return NSOrderedSame;
    }];
    NSTimeInterval now = NSDate.date.timeIntervalSince1970, expires = now + (work.verified.count ? 90 : 10);
    for (DKOriginalVideoCandidate *candidate in work.verified) for (NSString *url in candidate.urls) {
        NSURLComponents *components = [NSURLComponents componentsWithString:url];
        for (NSURLQueryItem *item in components.queryItems) {
            NSString *key = item.name.lowercaseString;
            if ([@[@"expire", @"expires", @"x-expires", @"expiration"] containsObject:key]) {
                double stamp = item.value.doubleValue;
                if (stamp > 1000000000000.0) stamp /= 1000.0;
                if (stamp > 1000000000.0) expires = MIN(expires, stamp - 10);
            }
        }
    }
    NSMutableArray *resolvedURLs = [NSMutableArray array];
    for (DKOriginalVideoCandidate *candidate in work.verified) [resolvedURLs addObjectsFromArray:candidate.urls];
    for (DKOriginalSubscriber *sub in work.subscribers) for (DKOriginalVideoCandidate *native in sub.native) [resolvedURLs addObjectsFromArray:native.urls];
    if (self.awemeURLs.count >= 64) [self.awemeURLs removeObjectForKey:self.awemeURLs.allKeys.firstObject];
    self.awemeURLs[work.awemeID] = resolvedURLs;
    if (expires <= now) { [work.verified removeAllObjects]; reason = @"signed_link_expired"; }
    @synchronized (self.cache) {
        if (self.cache.count >= 64) {
            for (NSString *key in self.cache.allKeys) if ([self.cache[key][@"expires"] doubleValue] <= now) [self.cache removeObjectForKey:key];
            if (self.cache.count >= 64) [self.cache removeObjectForKey:self.cache.allKeys.firstObject];
        }
        if (expires > now && work.generation == [self.awemeGenerations[work.awemeID] unsignedIntegerValue]) {
            NSMutableDictionary *entry = [@{@"candidates": [work.verified copy], @"expires": @(expires), @"generation": @(work.generation), @"reason": reason ?: @"verified"} mutableCopy];
            if (work.parsedMedia) entry[@"parsed_media"] = [work.parsedMedia copy];
            self.cache[work.awemeID] = [entry copy];
        }
    }
    for (DKOriginalSubscriber *sub in [work.subscribers copy]) [self selectFor:sub candidates:work.verified reason:reason];
    [work.subscribers removeAllObjects]; [work.requests removeAllObjects];
    [self drain];
}

- (DKOriginalVideoRequest *)resolveAwemeID:(NSString *)awemeID shareURL:(NSString *)shareURL
                        nativeCandidates:(NSArray<DKOriginalVideoCandidate *> *)nativeCandidates
                                 purpose:(NSString *)purpose completion:(void (^)(DKOriginalVideoResult *))completion {
    DKOriginalSubscriber *sub = [DKOriginalSubscriber new]; sub.token = [DKOriginalVideoRequest new];
    NSMutableArray *snapshots = [NSMutableArray array]; for (DKOriginalVideoCandidate *c in nativeCandidates) [snapshots addObject:[c copy]];
    sub.native = snapshots; sub.purpose = purpose ?: @"unknown"; sub.awemeID = awemeID ?: @"";
    sub.started = NSDate.date.timeIntervalSince1970; sub.completion = completion;
    NSString *canonical = DKOriginalCanonicalShareURL(shareURL, sub.awemeID);
    dispatch_async(self.queue, ^{
        if (sub.token.isCancelled) return;
        @synchronized (self.cache) { sub.generation = [self.awemeGenerations[sub.awemeID] unsignedIntegerValue]; }
        if (!canonical.length) { [self deliver:sub candidate:nil baseline:sub.native.firstObject reason:@"public_share_link_missing"]; return; }
        if (![self allowed]) { [self deliver:sub candidate:nil baseline:sub.native.firstObject reason:@"wifi_only_policy"]; return; }
        NSDictionary *cached;
        @synchronized (self.cache) { cached = self.cache[sub.awemeID]; }
        if ([cached[@"expires"] doubleValue] > NSDate.date.timeIntervalSince1970 && [cached[@"generation"] unsignedIntegerValue] == sub.generation) {
            sub.cacheHit = YES; sub.parsedMedia = cached[@"parsed_media"]; [self selectFor:sub candidates:cached[@"candidates"] reason:cached[@"reason"]]; return;
        }
        DKOriginalWork *work = self.works[sub.awemeID];
        if (!work) {
            if (self.pending.count >= 8) { [self deliver:sub candidate:nil baseline:sub.native.firstObject reason:@"prefetch_queue_limit"]; return; }
            work = [DKOriginalWork new]; work.awemeID = sub.awemeID; work.shareURL = canonical; work.generation = sub.generation;
            self.works[sub.awemeID] = work;
            if ([sub.purpose containsString:@"download"]) [self.pending insertObject:work atIndex:0]; else [self.pending addObject:work];
        } else DKVideoQualityLog(@"request_coalesced", sub.awemeID, @{@"purpose": sub.purpose});
        sub.parsedMedia = work.parsedMedia;
        [work.subscribers addObject:sub];
        __weak DKOriginalSubscriber *weakSubscriber = sub;
        __weak DKOriginalWork *weakWork = work;
        __weak DKOriginalVideoService *weakService = self;
        [sub.token setCancellationHandler:^{
            DKOriginalVideoService *service = weakService;
            if (!service) return;
            dispatch_async(service.queue, ^{
                DKOriginalSubscriber *subscriber = weakSubscriber;
                DKOriginalWork *currentWork = weakWork;
                if (!subscriber || !currentWork || service.works[subscriber.awemeID] != currentWork) return;
                [currentWork.subscribers removeObject:subscriber];
                if (!currentWork.subscribers.count) {
                    currentWork.completed = YES;
                    for (DKOriginalVideoRequest *request in currentWork.requests) [request cancel];
                    [service.works removeObjectForKey:currentWork.awemeID]; [service.pending removeObject:currentWork];
                    if (currentWork.running && service.active) service.active--;
                    DKVideoQualityLog(@"request_cancelled", currentWork.awemeID, @{@"reason": @"no_active_consumers"});
                    [service drain];
                }
            });
        }];
        [self drain];
    });
    return sub.token;
}

- (DKOriginalVideoRequest *)resolveParsedMediaForAwemeID:(NSString *)awemeID
                                                shareURL:(NSString *)shareURL
                                                 quality:(NSString *)quality
                                              completion:(void (^)(DKOriginalParsedMedia *, NSString *))completion {
    BOOL qualityValid = NO;
    NSString *normalizedQuality = DKOriginalNormalizeQualityParam(quality, &qualityValid);
    if (!qualityValid) {
        DKOriginalVideoRequest *invalidToken = [DKOriginalVideoRequest new];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!invalidToken.isCancelled) completion(nil, @"invalid_quality_parameter");
        });
        return invalidToken;
    }
    if ([normalizedQuality isEqualToString:@"origin"]) {
        // Reuse shared work deduplication and 90s cache for origin media (galleries, LivePhotos, audio & metadata).
        return [self resolveAwemeID:awemeID shareURL:shareURL nativeCandidates:@[] purpose:@"media_parse"
                         completion:^(DKOriginalVideoResult *result) {
            completion(result.parsedMedia, result.parsedMedia ? nil : result.reason);
        }];
    }
    NSString *canonical = DKOriginalCanonicalShareURL(shareURL, awemeID);
    DKOriginalVideoRequest *outer = [DKOriginalVideoRequest new];
    if (!canonical.length || ![self allowed]) {
        NSString *err = !canonical.length ? @"public_share_link_missing" : @"wifi_only_policy";
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!outer.isCancelled) completion(nil, err);
        });
        return outer;
    }
    DKOriginalVideoRequest *inner = DKOriginalFetchPublicLinkWithQuality(canonical, normalizedQuality, ^(NSData *body, NSInteger status, NSString *transportReason) {
        if (outer.isCancelled) return;
        NSString *parseReason = transportReason;
        DKOriginalParsedMedia *parsed = body ? DKOriginalParseMediaResponse(body, status, awemeID, &parseReason) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!outer.isCancelled) completion(parsed, parsed ? nil : (parseReason ?: @"api_no_media"));
        });
    });
    [outer setCancellationHandler:^{ [inner cancel]; }];
    return outer;
}

@end

DKOriginalVideoRequest *DKOriginalResolveParsedMedia(
    NSString *awemeID,
    NSString *shareURL,
    NSString *quality,
    void (^completion)(DKOriginalParsedMedia * _Nullable media, NSString * _Nullable reason)
) {
    return [[DKOriginalVideoService shared] resolveParsedMediaForAwemeID:awemeID
                                                                shareURL:shareURL
                                                                 quality:quality
                                                              completion:completion];
}
