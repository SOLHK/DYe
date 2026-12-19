#import "DKOriginalVideoInternal.h"
#import <os/lock.h>

@implementation DKVideoQualityProfile
- (instancetype)init {
    if ((self = [super init])) {
        _codec = -1; _hdr = -1; _hasVideo = -1; _hasAudio = -1;
        _codecName = @"unknown"; _audioCodecName = @"unknown"; _transcodeEvidence = @"unknown";
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    DKVideoQualityProfile *p = [[[self class] allocWithZone:zone] init];
    p.width = self.width; p.height = self.height; p.fps = self.fps; p.bitrate = self.bitrate;
    p.codec = self.codec; p.hdr = self.hdr; p.duration = self.duration; p.bytes = self.bytes;
    p.hasVideo = self.hasVideo; p.hasAudio = self.hasAudio; p.measured = self.measured; p.complete = self.complete;
    p.codecName = self.codecName; p.transcodeEvidence = self.transcodeEvidence;
    p.audioBitrate = self.audioBitrate; p.audioCodecName = self.audioCodecName;
    p.audioSampleRate = self.audioSampleRate; p.audioChannels = self.audioChannels; p.audioDuration = self.audioDuration;
    p.colorPrimaries = self.colorPrimaries; p.transferFunction = self.transferFunction;
    p.ycbcrMatrix = self.ycbcrMatrix; p.colorSpace = self.colorSpace;
    p.pixelFormat = self.pixelFormat; p.containerFormat = self.containerFormat; p.probedAt = self.probedAt;
    return p;
}
- (NSDictionary *)diagnosticFields {
    return @{@"width": @(self.width), @"height": @(self.height), @"fps": @(self.fps),
             @"video_bps": @(self.bitrate), @"codec": self.codecName ?: @"unknown", @"hdr": @(self.hdr),
             @"duration": @(self.duration), @"bytes": @(self.bytes), @"has_video": @(self.hasVideo),
             @"has_audio": @(self.hasAudio), @"measured": @(self.measured), @"file_complete": @(self.complete),
             @"audio_bps": @(self.audioBitrate), @"audio_codec": self.audioCodecName ?: @"unknown",
             @"transcode_evidence": self.transcodeEvidence ?: @"unknown", @"author_original_proven": @NO};
}
@end

@implementation DKOriginalVideoCandidate
- (instancetype)init {
    if ((self = [super init])) { _urls = @[]; _source = @"native"; _gearName = @"unknown"; _videoID = @""; _profile = [DKVideoQualityProfile new]; }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    DKOriginalVideoCandidate *c = [[[self class] allocWithZone:zone] init];
    c.urls = self.urls; c.source = self.source; c.gearName = self.gearName; c.videoID = self.videoID; c.profile = [self.profile copy]; c.separateTracks = self.separateTracks;
    return c;
}
@end
@implementation DKOriginalParsedMedia
- (instancetype)init {
    if ((self = [super init])) {
        _author = @"";
        _uid = @"";
        _signatureText = @"";
        _quality = @"";
        _publishTime = @"";
        _title = @"";
        _imageURLs = @[];
        _liveVideoURLs = @[];
        _videoCandidates = @[];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    DKOriginalParsedMedia *m = [[[self class] allocWithZone:zone] init];
    m.author = self.author;
    m.uid = self.uid;
    m.signatureText = self.signatureText;
    m.avatarURL = self.avatarURL;
    m.likeCount = self.likeCount;
    m.width = self.width;
    m.height = self.height;
    m.quality = self.quality;
    m.sizeBytes = self.sizeBytes;
    m.publishTime = self.publishTime;
    m.title = self.title;
    m.coverURL = self.coverURL;
    m.videoURL = self.videoURL;
    m.imageURLs = self.imageURLs;
    m.liveVideoURLs = self.liveVideoURLs;
    m.musicTitle = self.musicTitle;
    m.musicAuthor = self.musicAuthor;
    m.musicAvatarURL = self.musicAvatarURL;
    m.musicURL = self.musicURL;
    NSMutableArray<DKOriginalVideoCandidate *> *copiedCandidates = [NSMutableArray arrayWithCapacity:self.videoCandidates.count];
    for (DKOriginalVideoCandidate *c in self.videoCandidates) [copiedCandidates addObject:[c copy]];
    m.videoCandidates = copiedCandidates;
    return m;
}
- (BOOL)isGallery {
    return self.imageURLs.count > 0;
}
- (BOOL)hasLivePhotos {
    for (NSString *live in self.liveVideoURLs) {
        if (live.length > 0) return YES;
    }
    return NO;
}
@end

@implementation DKOriginalVideoResult
- (instancetype)init { if ((self = [super init])) _reason = @"pending"; return self; }
@end

@interface DKOriginalVideoRequest ()
@property (nonatomic, copy) dispatch_block_t cancellationHandler;
@property (nonatomic) BOOL cancelled;
@end
@implementation DKOriginalVideoRequest
- (void)setCancellationHandler:(dispatch_block_t)handler {
    BOOL invoke = NO;
    @synchronized (self) { if (_cancelled) invoke = YES; else _cancellationHandler = [handler copy]; }
    if (invoke && handler) handler();
}
- (void)cancel {
    dispatch_block_t block = nil;
    @synchronized (self) { if (_cancelled) return; _cancelled = YES; block = _cancellationHandler; _cancellationHandler = nil; }
    if (block) block();
}
- (BOOL)isCancelled { @synchronized (self) { return _cancelled; } }
@end

static DKVideoQualityEvidence DKEvidence(DKVideoQualityProfile *p) {
    return (DKVideoQualityEvidence){ (int)p.width, (int)p.height, p.fps, p.bitrate, (int)p.codec,
        (int)p.hdr, p.duration, p.bytes, (int)p.hasVideo, (int)p.hasAudio, p.measured, p.complete };
}
NSString *DKOriginalQualityRejection(DKVideoQualityProfile *candidate, DKVideoQualityProfile *baseline, BOOL requireComplete) {
    DKVideoQualityDecision decision = DKVideoQualityEvaluate(DKEvidence(candidate), DKEvidence(baseline), requireComplete);
    return decision == DKQualityAccept ? nil : @(DKVideoQualityDecisionReason(decision));
}

static os_unfair_lock gQualityLogLock = OS_UNFAIR_LOCK_INIT;
static NSMutableArray<NSDictionary *> *gQualityEvents;

static id DKQualityRedact(id value, NSUInteger depth) {
    if (depth > 5) return @"[depth_limit]";
    if ([value isKindOfClass:NSString.class]) {
        NSString *s = value;
        NSString *lower = s.lowercaseString;
        if ([lower containsString:@"http:"] || [lower containsString:@"https:"] || [lower containsString:@"apikey"] ||
            [lower containsString:@"token="] || [lower containsString:@"signature="] || [lower containsString:@"cookie"]) return @"[redacted]";
        return s.length > 180 ? [s substringToIndex:180] : s;
    }
    if ([value isKindOfClass:NSNumber.class]) return isfinite([value doubleValue]) ? value : @"unknown_nonfinite";
    if ([value isKindOfClass:NSArray.class]) {
        NSMutableArray *out = [NSMutableArray array];
        for (id child in value) { if (out.count >= 16) break; [out addObject:DKQualityRedact(child, depth + 1)]; }
        return out;
    }
    if ([value isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        for (id key in value) {
            if (![key isKindOfClass:NSString.class]) continue;
            NSString *lower = [key lowercaseString];
            if ([lower containsString:@"url"] || [lower containsString:@"token"] || [lower containsString:@"cookie"] ||
                [lower containsString:@"authorization"] || [lower containsString:@"apikey"] || [lower containsString:@"signature"]) continue;
            out[key] = DKQualityRedact(value[key], depth + 1);
        }
        return out;
    }
    return @"unknown";
}

void DKVideoQualityLog(NSString *event, NSString *awemeID, NSDictionary *fields) {
    NSDictionary *entry = @{@"time": @(NSDate.date.timeIntervalSince1970), @"event": DKQualityRedact(event ?: @"unknown", 0),
                            @"aweme_id": DKQualityRedact(awemeID ?: @"unknown", 0), @"fields": DKQualityRedact(fields ?: @{}, 0)};
    os_unfair_lock_lock(&gQualityLogLock);
    if (!gQualityEvents) gQualityEvents = [NSMutableArray array];
    [gQualityEvents addObject:entry];
    if (gQualityEvents.count > 512) [gQualityEvents removeObjectsInRange:NSMakeRange(0, gQualityEvents.count - 512)];
    os_unfair_lock_unlock(&gQualityLogLock);
}
NSString *DKVideoQualityDiagnostics(void) {
    os_unfair_lock_lock(&gQualityLogLock);
    NSArray *events = [gQualityEvents copy] ?: @[];
    os_unfair_lock_unlock(&gQualityLogLock);
    NSData *data = [NSJSONSerialization dataWithJSONObject:events options:NSJSONWritingPrettyPrinted error:NULL];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"[]";
}

static os_unfair_lock gPlayerObservationLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, NSDictionary *> *gPlayerObservations;
static NSMutableArray<NSString *> *gPlayerObservationOrder;

void DKVideoQualityRecordPlayerObservation(NSString *awemeID, NSDictionary *observation) {
    if (![awemeID isKindOfClass:NSString.class] || !awemeID.length || ![observation isKindOfClass:NSDictionary.class]) return;
    NSDictionary *sanitized = DKQualityRedact(observation, 0);
    if (![sanitized isKindOfClass:NSDictionary.class]) return;
    os_unfair_lock_lock(&gPlayerObservationLock);
    if (!gPlayerObservations) {
        gPlayerObservations = [NSMutableDictionary dictionary];
        gPlayerObservationOrder = [NSMutableArray array];
    }
    if (!gPlayerObservations[awemeID]) {
        [gPlayerObservationOrder addObject:[awemeID copy]];
        if (gPlayerObservationOrder.count > 64) {
            NSString *oldest = gPlayerObservationOrder.firstObject;
            [gPlayerObservationOrder removeObjectAtIndex:0];
            if (oldest) [gPlayerObservations removeObjectForKey:oldest];
        }
    }
    gPlayerObservations[awemeID] = [sanitized copy];
    os_unfair_lock_unlock(&gPlayerObservationLock);
}

NSDictionary *DKVideoQualityLastPlayerObservation(NSString *awemeID) {
    if (![awemeID isKindOfClass:NSString.class] || !awemeID.length) return nil;
    os_unfair_lock_lock(&gPlayerObservationLock);
    NSDictionary *copy = [gPlayerObservations[awemeID] copy];
    os_unfair_lock_unlock(&gPlayerObservationLock);
    return copy;
}
