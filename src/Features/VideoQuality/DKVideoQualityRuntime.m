//
//  DKVideoQualityRuntime.m
//  Network.framework 非计费 Wi-Fi 监测、线程安全 Hook 绕过与 video_id 安全提取。
//

#import "DKVideoQualityRuntime.h"
#import "DKKeys.h"
#import "DKOriginalVideoService.h"
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>
#import <Network/Network.h>
#import <stdatomic.h>
#import <string.h>

static _Atomic(bool) gDKUnmeteredWiFi = false;
static atomic_int gDKPathStatus = -1;

NSString *DKVideoQualityPathStatus(void) {
    switch (atomic_load_explicit(&gDKPathStatus, memory_order_relaxed)) {
        case nw_path_status_satisfied: return @"satisfied";
        case nw_path_status_unsatisfied: return @"unsatisfied";
        case nw_path_status_satisfiable: return @"satisfiable";
        default: return @"unknown";
    }
}
static nw_path_monitor_t gDKPathMonitor = nil;
static dispatch_queue_t gDKPathQueue = nil;
static _Thread_local int gDKQualityBypassDepth = 0;
static _Atomic(int) gDKCachedQualityMode = -1;
static _Atomic(int) gDKCachedWifiOnly = -1;
static _Atomic(int) gDKCachedCodecMode = -1;

NSHashTable *DKVideoQualityCreateDeferredAwemeTable(void) {
    return [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPointerPersonality];
}

static void DKVideoQualityRefreshCachedPrefs(void) {
    NSUserDefaults *defs = NSUserDefaults.standardUserDefaults;
    DKVideoQualityMode qMode = DKVideoQualityNormalizeMode((long long)[defs integerForKey:DKKeyVideoDefaultQuality]);
    BOOL wifiOnly = [defs boolForKey:DKKeyVideoOriginalWifiOnly];
    DKDownloadVideoCodecMode cMode = DKDownloadVideoCodecNormalizeMode((long long)[defs integerForKey:DKKeyMediaSaveVideoCodec]);
    atomic_store_explicit(&gDKCachedQualityMode, (int)qMode, memory_order_relaxed);
    atomic_store_explicit(&gDKCachedWifiOnly, wifiOnly ? 1 : 0, memory_order_relaxed);
    atomic_store_explicit(&gDKCachedCodecMode, (int)cMode, memory_order_relaxed);
}

static void DKVideoQualityEnsurePrefObserver(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        DKVideoQualityRefreshCachedPrefs();
        [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification
                                                        object:NSUserDefaults.standardUserDefaults
                                                         queue:nil
                                                    usingBlock:^(__unused NSNotification *note) {
            DKVideoQualityRefreshCachedPrefs();
        }];
    });
}

void DKVideoQualityStartNetworkMonitor(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gDKPathQueue = dispatch_queue_create("com.dykiller.videoquality.netmonitor", DISPATCH_QUEUE_SERIAL);
        gDKPathMonitor = nw_path_monitor_create();
        if (!gDKPathMonitor) return;
        nw_path_monitor_set_queue(gDKPathMonitor, gDKPathQueue);
        nw_path_monitor_set_update_handler(gDKPathMonitor, ^(nw_path_t path) {
            bool unmeteredWiFi = false;
            int status = path ? (int)nw_path_get_status(path) : -1;
            atomic_store_explicit(&gDKPathStatus, status, memory_order_relaxed);
            if (status == nw_path_status_satisfied) {
                bool onWiFi = nw_path_uses_interface_type(path, nw_interface_type_wifi);
                bool expensive = nw_path_is_expensive(path);
                bool constrained = nw_path_is_constrained(path);
                unmeteredWiFi = onWiFi && !expensive && !constrained;
            }
            atomic_store_explicit(&gDKUnmeteredWiFi, unmeteredWiFi, memory_order_relaxed);
        });
        nw_path_monitor_start(gDKPathMonitor);
    });
}

BOOL DKVideoQualityIsUnmeteredWiFi(void) {
    DKVideoQualityStartNetworkMonitor();
    return atomic_load_explicit(&gDKUnmeteredWiFi, memory_order_relaxed) ? YES : NO;
}

DKVideoQualityMode DKVideoQualityConfiguredMode(void) {
    int cached = atomic_load_explicit(&gDKCachedQualityMode, memory_order_relaxed);
    if (cached < 0) {
        DKVideoQualityEnsurePrefObserver();
        cached = atomic_load_explicit(&gDKCachedQualityMode, memory_order_relaxed);
    }
    return (DKVideoQualityMode)cached;
}

BOOL DKVideoQualityWifiOnlyEnabled(void) {
    int cached = atomic_load_explicit(&gDKCachedWifiOnly, memory_order_relaxed);
    if (cached < 0) {
        DKVideoQualityEnsurePrefObserver();
        cached = atomic_load_explicit(&gDKCachedWifiOnly, memory_order_relaxed);
    }
    return cached != 0;
}

DKVideoQualityMode DKVideoQualityEffectiveMode(void) {
    DKVideoQualityMode configured = DKVideoQualityConfiguredMode();
    if (configured != DKVideoQualityOriginalDirect) return configured;
    BOOL wifiOnly = DKVideoQualityWifiOnlyEnabled();
    BOOL unmeteredWiFi = wifiOnly ? DKVideoQualityIsUnmeteredWiFi() : YES;
    return DKVideoQualityResolveEffective(configured, wifiOnly ? 1 : 0, unmeteredWiFi ? 1 : 0);
}

DKDownloadVideoCodecMode DKDownloadVideoCodecConfiguredMode(void) {
    int cached = atomic_load_explicit(&gDKCachedCodecMode, memory_order_relaxed);
    if (cached < 0) {
        DKVideoQualityEnsurePrefObserver();
        cached = atomic_load_explicit(&gDKCachedCodecMode, memory_order_relaxed);
    }
    return (DKDownloadVideoCodecMode)cached;
}

void DKVideoQualityBypassBegin(void) {
    gDKQualityBypassDepth++;
}

void DKVideoQualityBypassEnd(void) {
    if (gDKQualityBypassDepth > 0) gDKQualityBypassDepth--;
}

BOOL DKVideoQualityIsBypassed(void) {
    return gDKQualityBypassDepth > 0;
}

static BOOL DKVideoIDStringValid(NSString *vid) {
    if (![vid isKindOfClass:NSString.class] || vid.length < 12 || vid.length > 64) return NO;
    const char *utf8 = vid.UTF8String;
    if (!utf8) return NO;
    return DKVideoIDIsValid(utf8, strlen(utf8)) != 0;
}

static NSString *DKVideoIDFromURLString(NSString *urlString) {
    if (![urlString isKindOfClass:NSString.class] || !urlString.length) return nil;
    NSURLComponents *components = [NSURLComponents componentsWithString:urlString];
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"video_id"] && DKVideoIDStringValid(item.value)) {
            return item.value;
        }
    }
    return nil;
}

static NSString *DKVideoIDFromURLKey(NSString *urlKey) {
    if (![urlKey isKindOfClass:NSString.class] || urlKey.length < 16) return nil;
    NSRange sep = [urlKey rangeOfString:@"_"];
    NSString *prefix = (sep.location != NSNotFound) ? [urlKey substringToIndex:sep.location] : urlKey;
    return (prefix.length >= 16 && DKVideoIDStringValid(prefix)) ? prefix : nil;
}

static id DKQualitySafeValue(id object, NSString *key) {
    if (!object || !key.length) return nil;
    @try {
        id value = [object valueForKey:key];
        return value == NSNull.null ? nil : value;
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

NSString *DKVideoQualityExtractVideoIDFromURLModel(id urlModel) {
    if (!urlModel) return nil;
    DKVideoQualityBypassBegin();
    NSString *result = nil;
    id uri = DKQualitySafeValue(urlModel, @"URI");
    if (DKVideoIDStringValid(uri)) {
        result = uri;
    }
    if (!result) {
        id urls = DKQualitySafeValue(urlModel, @"originURLList");
        if ([urls isKindOfClass:NSArray.class]) {
            for (id item in urls) {
                NSString *found = DKVideoIDFromURLString(item);
                if (found) { result = found; break; }
            }
        }
    }
    if (!result) {
        result = DKVideoIDFromURLKey(DKQualitySafeValue(urlModel, @"URLKey"));
    }
    DKVideoQualityBypassEnd();
    return result;
}

NSString *DKVideoQualityExtractVideoIDFromAddrDict(NSDictionary *addr) {
    if (![addr isKindOfClass:NSDictionary.class]) return nil;
    if (DKVideoIDStringValid(addr[@"uri"])) return addr[@"uri"];
    id urls = addr[@"urls"];
    if ([urls isKindOfClass:NSArray.class]) {
        for (id item in urls) {
            NSString *found = DKVideoIDFromURLString(item);
            if (found) return found;
        }
    }
    return DKVideoIDFromURLKey(addr[@"key"]);
}


NSString *DKVideoQualityAwemeID(id aweme) {
    id value = DKQualitySafeValue(aweme, @"itemID");
    if (![value isKindOfClass:NSString.class] || [value length] == 0 || [value length] > 32) return nil;
    NSCharacterSet *asciiDigits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"];
    if ([value rangeOfCharacterFromSet:asciiDigits.invertedSet].location != NSNotFound) return nil;
    return value;
}

NSString *DKVideoQualityPublicShareURL(id aweme) {
    NSString *awemeID = DKVideoQualityAwemeID(aweme);
    if (!awemeID.length) return nil;
    id shareInfo = DKQualitySafeValue(aweme, @"shareInfo");
    for (id owner in @[aweme ?: NSNull.null, shareInfo ?: NSNull.null]) {
        for (NSString *key in @[@"shareURL", @"shareUrl", @"share_url"]) {
            id value = DKQualitySafeValue(owner, key);
            if ([value isKindOfClass:NSURL.class]) value = [value absoluteString];
            if (![value isKindOfClass:NSString.class]) continue;
            NSString *canonical = DKOriginalCanonicalShareURL(value, awemeID);
            if (canonical.length) return canonical;
        }
    }
    return nil;
}

static BOOL DKQualitySetValue(id object, NSString *key, id value, BOOL required) {
    NSString *setter = [NSString stringWithFormat:@"set%@%@:", [[key substringToIndex:1] uppercaseString], [key substringFromIndex:1]];
    if (![object respondsToSelector:NSSelectorFromString(setter)]) return !required;
    @try { [object setValue:value forKey:key]; return YES; }
    @catch (__unused NSException *exception) { return NO; }
}

static BOOL DKQualityHasIntegralGetter(id object, NSString *key) {
    Method method = class_getInstanceMethod([object class], NSSelectorFromString(key));
    if (!method) return NO;
    char type[8] = {0};
    method_getReturnType(method, type, sizeof(type));
    return type[0] && strchr("cCsSiIlLqQB", type[0]) != NULL;
}

static NSNumber *DKQualityHostFPSValue(id object, NSString *key, double fps) {
    return DKQualityHasIntegralGetter(object, key) ? @(llround(fps)) : @(fps);
}

NSDictionary *DKVideoQualityCreatePlaybackBundle(DKOriginalVideoCandidate *candidate, id nativeGear,
                                                 NSString *awemeID, NSString **reason) {
    if (reason) *reason = nil;
    DKVideoQualityProfile *p = candidate.profile;
    if (!p.measured || p.width <= 0 || p.height <= 0 || !isfinite(p.fps) || p.fps <= 0 || p.bitrate <= 0
        || !isfinite(p.duration) || p.duration <= 0 || p.hasVideo != 1 || p.hasAudio != 1 || (p.hdr != 0 && p.hdr != 1)
        || (p.codec != 0 && p.codec != 1) || !candidate.urls.count || !DKVideoIDStringValid(candidate.videoID)) {
        if (reason) *reason = @"playback_candidate_not_verified";
        return nil;
    }
    // AVAsset's HDR evidence does not establish Douyin's private HDRType enum,
    // transfer-function mapping or bit depth. Preserve the native HDR bundle until
    // that host contract is independently verified; downloads retain the original file.
    if (p.hdr == 1) {
        if (reason) *reason = @"playback_hdr_mapping_unverified";
        return nil;
    }
    id nativeAddr = DKQualitySafeValue(nativeGear, @"playAddr");
    if (!nativeAddr) { if (reason) *reason = @"playback_native_model_unavailable"; return nil; }
    NSData *identity = [[candidate.urls componentsJoinedByString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(identity.bytes, (CC_LONG)identity.length, digest);
    NSMutableString *key = [NSMutableString stringWithString:@"dye_verified_"];
    for (NSUInteger i = 0; i < sizeof(digest); i++) [key appendFormat:@"%02x", digest[i]];
    NSString *codec = p.codec == 1 ? @"bytevc1" : @"h264";
    [key appendFormat:@"_%@_%ld_%ld", codec, (long)p.width, (long)p.height];
    NSString *gearName = [NSString stringWithFormat:@"dye_verified_%ld_%ld", (long)MIN(p.width, p.height), (long)p.codec];
    id addr = nil, gear = nil;
    @try {
        addr = [[[nativeAddr class] alloc] init];
        gear = [[[nativeGear class] alloc] init];
    } @catch (__unused NSException *exception) {}
    if (!addr || !gear) { if (reason) *reason = @"playback_model_init_failed"; return nil; }
    // Fresh models only. Reusing a native URLKey/fileCs can make MDL serve a different stream.
    BOOL valid = DKQualitySetValue(addr, @"originURLList", candidate.urls, YES)
        && DKQualitySetValue(addr, @"URLKey", key, YES)
        && DKQualitySetValue(addr, @"URI", candidate.videoID, YES)
        && DKQualitySetValue(addr, @"imageWidth", @(p.width), YES)
        && DKQualitySetValue(addr, @"imageHeight", @(p.height), YES)
        && DKQualitySetValue(addr, @"sizeByte", @(p.bytes), NO)
        && DKQualitySetValue(addr, @"dataSize", @(p.bytes), NO)
        && DKQualitySetValue(addr, @"fileCs", nil, NO)
        && DKQualitySetValue(gear, @"playAddr", addr, YES)
        && DKQualitySetValue(gear, @"gearName", gearName, YES)
        && DKQualitySetValue(gear, @"bitrate", @(p.bitrate), YES)
        && DKQualitySetValue(gear, @"isH265", @(p.codec), YES)
        && DKQualitySetValue(gear, @"qualityType", @0, NO)
        && DKQualitySetValue(gear, @"FPS", DKQualityHostFPSValue(gear, @"FPS", p.fps), NO)
        && DKQualitySetValue(gear, @"fps", DKQualityHostFPSValue(gear, @"fps", p.fps), NO)
        && DKQualitySetValue(gear, @"HDRType", [DKQualitySafeValue(nativeGear, @"HDRType") isKindOfClass:NSString.class] ? @"0" : @0, NO)
        && DKQualitySetValue(gear, @"format", @"mp4", NO);
    valid = valid && [DKQualitySafeValue(addr, @"originURLList") isEqual:candidate.urls]
        && [DKQualitySafeValue(addr, @"URLKey") isEqual:key]
        && [DKQualitySafeValue(addr, @"URI") isEqual:candidate.videoID]
        && [DKQualitySafeValue(addr, @"imageWidth") integerValue] == p.width
        && [DKQualitySafeValue(addr, @"imageHeight") integerValue] == p.height
        && DKQualitySafeValue(gear, @"playAddr") == addr
        && [DKQualitySafeValue(gear, @"gearName") isEqual:gearName]
        && [DKQualitySafeValue(gear, @"bitrate") longLongValue] == p.bitrate
        && [DKQualitySafeValue(gear, @"isH265") integerValue] == p.codec;
    for (NSString *fpsKey in @[@"FPS", @"fps"]) {
        id value = DKQualitySafeValue(gear, fpsKey);
        double tolerance = DKQualityHasIntegralGetter(gear, fpsKey) ? 0.501 : 0.06;
        if (value && (![value respondsToSelector:@selector(doubleValue)] || fabs([value doubleValue] - p.fps) > tolerance)) valid = NO;
    }
    id checksum = DKQualitySafeValue(addr, @"fileCs");
    if ([checksum respondsToSelector:@selector(length)] && [checksum length] > 0) valid = NO;
    if (!valid) { if (reason) *reason = @"playback_model_roundtrip_failed"; return nil; }
    NSDictionary *rawAddr = @{@"url_list": candidate.urls, @"url_key": key, @"uri": candidate.videoID,
                              @"width": @(p.width), @"height": @(p.height), @"data_size": @(p.bytes)};
    NSDictionary *raw = @{@"play_addr": rawAddr, @"gear_name": gearName, @"bit_rate": @(p.bitrate),
                          @"is_h265": @(p.codec), @"is_bytevc1": @(p.codec == 1), @"quality_type": @0,
                          @"FPS": @(p.fps), @"HDR_type": @0,
                          @"format": @"mp4"};
    return @{@"gear": gear, @"addr": addr, @"raw": raw, @"key": key};
}
