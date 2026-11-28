//
//  DKVideoQualityRuntime.m
//  Network.framework 非计费 Wi-Fi 监测、线程安全 Hook 绕过、video_id 提取与异步 302 原画预解析/熔断缓存。
//

#import "DKVideoQualityRuntime.h"
#import "DKKeys.h"
#import <Network/Network.h>
#import <QuartzCore/QuartzCore.h>
#import <float.h>
#import <stdatomic.h>
#import <string.h>

static _Atomic(bool) gDKUnmeteredWiFi = false;
static nw_path_monitor_t gDKPathMonitor = nil;
static dispatch_queue_t gDKPathQueue = nil;
static _Thread_local int gDKQualityBypassDepth = 0;

typedef NS_ENUM(NSInteger, DKVideoProbeState) {
    DKVideoProbePending = 1,
    DKVideoProbeReady = 2,
    DKVideoProbeFailed = 3,
};

@interface DKVideoOriginalProbeEntry : NSObject
@property (nonatomic, assign) DKVideoProbeState state;
@property (nonatomic, copy) NSString *resolvedURL;
@property (nonatomic, assign) long long totalBytes;
@property (nonatomic, assign) CFTimeInterval expiresAt;
@property (nonatomic, assign) CFTimeInterval touchedAt;
@end

@implementation DKVideoOriginalProbeEntry
@end

static NSLock *gDKProbeLock = nil;
static NSMutableDictionary<NSString *, DKVideoOriginalProbeEntry *> *gDKProbeCache = nil;
static NSURLSession *gDKProbeSession = nil;
static NSInteger gDKActiveProbeCount = 0;

static const NSUInteger kDKProbeMaxEntries = 256;
static const NSInteger kDKProbeMaxConcurrent = 4;
static const CFTimeInterval kDKProbeReadyTTL = 1200.0;   // 已解析 CDN 直链缓存 20 分钟
static const CFTimeInterval kDKProbeFailedTTL = 600.0;   // 失败或卡顿熔断 10 分钟
static const CFTimeInterval kDKProbePendingTTL = 5.0;    // 异常未回调兜底超时

static void DKVideoQualityInitProbeStore(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gDKProbeLock = [[NSLock alloc] init];
        gDKProbeCache = [NSMutableDictionary dictionaryWithCapacity:64];
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        config.timeoutIntervalForRequest = 1.8;
        config.timeoutIntervalForResource = 2.4;
        config.HTTPMaximumConnectionsPerHost = 4;
        config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        gDKProbeSession = [NSURLSession sessionWithConfiguration:config];
    });
}

void DKVideoQualityStartNetworkMonitor(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        DKVideoQualityInitProbeStore();
        gDKPathQueue = dispatch_queue_create("com.dykiller.videoquality.netmonitor", DISPATCH_QUEUE_SERIAL);
        gDKPathMonitor = nw_path_monitor_create();
        if (!gDKPathMonitor) return;
        nw_path_monitor_set_queue(gDKPathMonitor, gDKPathQueue);
        nw_path_monitor_set_update_handler(gDKPathMonitor, ^(nw_path_t path) {
            bool unmeteredWiFi = false;
            if (path && nw_path_get_status(path) == nw_path_status_satisfied) {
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
    NSInteger raw = [NSUserDefaults.standardUserDefaults integerForKey:DKKeyVideoDefaultQuality];
    return DKVideoQualityNormalizeMode((long long)raw);
}

BOOL DKVideoQualityWifiOnlyEnabled(void) {
    return [NSUserDefaults.standardUserDefaults boolForKey:DKKeyVideoOriginalWifiOnly];
}

DKVideoQualityMode DKVideoQualityEffectiveMode(void) {
    DKVideoQualityMode configured = DKVideoQualityConfiguredMode();
    if (configured != DKVideoQualityOriginalDirect) return configured;
    BOOL wifiOnly = DKVideoQualityWifiOnlyEnabled();
    BOOL unmeteredWiFi = wifiOnly ? DKVideoQualityIsUnmeteredWiFi() : YES;
    return DKVideoQualityResolveEffective(configured, wifiOnly ? 1 : 0, unmeteredWiFi ? 1 : 0);
}

DKDownloadVideoCodecMode DKDownloadVideoCodecConfiguredMode(void) {
    NSInteger raw = [NSUserDefaults.standardUserDefaults integerForKey:DKKeyMediaSaveVideoCodec];
    return DKDownloadVideoCodecNormalizeMode((long long)raw);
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

NSString *DKVideoQualityOriginalPlayURLForVideoID(NSString *videoID) {
    if (!DKVideoIDStringValid(videoID)) return nil;
    return [NSString stringWithFormat:@"https://aweme.snssdk.com/aweme/v1/play/?video_id=%@&ratio=default&line=0", videoID];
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

#pragma mark - 异步 302 预解析与熔断缓存

static void DKVideoQualityTrimCacheLocked(void) {
    if (gDKProbeCache.count < kDKProbeMaxEntries) return;
    NSString *oldestKey = nil;
    CFTimeInterval oldestTime = DBL_MAX;
    for (NSString *key in gDKProbeCache) {
        DKVideoOriginalProbeEntry *entry = gDKProbeCache[key];
        if (entry.touchedAt < oldestTime) {
            oldestTime = entry.touchedAt;
            oldestKey = key;
        }
    }
    if (oldestKey) [gDKProbeCache removeObjectForKey:oldestKey];
}

static long long DKParseTotalBytesFromResponse(NSHTTPURLResponse *http) {
    if (![http isKindOfClass:NSHTTPURLResponse.class]) return 0;
    NSString *contentRange = [http valueForHTTPHeaderField:@"Content-Range"];
    if ([contentRange isKindOfClass:NSString.class]) {
        NSRange slash = [contentRange rangeOfString:@"/" options:NSBackwardsSearch];
        if (slash.location != NSNotFound && slash.location + 1 < contentRange.length) {
            long long total = [[contentRange substringFromIndex:slash.location + 1] longLongValue];
            if (total > 0) return total;
        }
    }
    if (http.statusCode == 200) {
        NSString *cl = [http valueForHTTPHeaderField:@"Content-Length"];
        long long total = [cl longLongValue];
        if (total > 0) return total;
    }
    return 0;
}

static void DKVideoQualityFinishProbe(NSString *vid, NSString *resolvedURL, long long totalBytes, BOOL ok) {
    CFTimeInterval now = CACurrentMediaTime();
    [gDKProbeLock lock];
    if (gDKActiveProbeCount > 0) gDKActiveProbeCount--;
    DKVideoOriginalProbeEntry *existing = gDKProbeCache[vid];
    // 若在探测期间已被播放器标记为失败熔断，不覆盖熔断状态。
    if (!(existing && existing.state == DKVideoProbeFailed && existing.expiresAt > now)) {
        DKVideoOriginalProbeEntry *entry = [[DKVideoOriginalProbeEntry alloc] init];
        entry.touchedAt = now;
        if (ok && resolvedURL.length > 0) {
            entry.state = DKVideoProbeReady;
            entry.resolvedURL = resolvedURL;
            entry.totalBytes = totalBytes;
            entry.expiresAt = now + kDKProbeReadyTTL;
        } else {
            entry.state = DKVideoProbeFailed;
            entry.expiresAt = now + kDKProbeFailedTTL;
        }
        DKVideoQualityTrimCacheLocked();
        gDKProbeCache[vid] = entry;
    }
    [gDKProbeLock unlock];
}

NSString *DKVideoQualityCachedOriginalURL(NSString *videoID, long long *outTotalBytes) {
    if (outTotalBytes) *outTotalBytes = 0;
    if (!DKVideoIDStringValid(videoID)) return nil;
    DKVideoQualityInitProbeStore();
    CFTimeInterval now = CACurrentMediaTime();
    NSString *result = nil;
    long long bytes = 0;
    [gDKProbeLock lock];
    DKVideoOriginalProbeEntry *entry = gDKProbeCache[videoID];
    if (entry && entry.state == DKVideoProbeReady && entry.expiresAt > now && entry.resolvedURL.length > 0) {
        entry.touchedAt = now;
        result = entry.resolvedURL;
        bytes = entry.totalBytes;
    }
    [gDKProbeLock unlock];
    if (outTotalBytes) *outTotalBytes = bytes;
    return result;
}

NSString *DKVideoQualityLookupOrProbeOriginalURL(NSString *videoID, long long bestGearBytes, long long *outTotalBytes) {
    if (outTotalBytes) *outTotalBytes = 0;
    if (!DKVideoIDStringValid(videoID)) return nil;
    DKVideoQualityInitProbeStore();
    CFTimeInterval now = CACurrentMediaTime();
    BOOL shouldStartProbe = NO;
    NSString *readyURL = nil;
    long long readyBytes = 0;

    [gDKProbeLock lock];
    DKVideoOriginalProbeEntry *entry = gDKProbeCache[videoID];
    if (entry && entry.expiresAt > now) {
        entry.touchedAt = now;
        if (entry.state == DKVideoProbeReady && entry.resolvedURL.length > 0) {
            readyURL = entry.resolvedURL;
            readyBytes = entry.totalBytes;
        }
    } else if (gDKActiveProbeCount < kDKProbeMaxConcurrent) {
        DKVideoOriginalProbeEntry *pending = [[DKVideoOriginalProbeEntry alloc] init];
        pending.state = DKVideoProbePending;
        pending.touchedAt = now;
        pending.expiresAt = now + kDKProbePendingTTL;
        DKVideoQualityTrimCacheLocked();
        gDKProbeCache[videoID] = pending;
        gDKActiveProbeCount++;
        shouldStartProbe = YES;
    }
    [gDKProbeLock unlock];

    if (readyURL) {
        if (outTotalBytes) *outTotalBytes = readyBytes;
        return readyURL;
    }
    if (!shouldStartProbe) return nil;

    NSString *playAPI = DKVideoQualityOriginalPlayURLForVideoID(videoID);
    NSURL *url = playAPI.length ? [NSURL URLWithString:playAPI] : nil;
    if (!url) {
        DKVideoQualityFinishProbe(videoID, nil, 0, NO);
        return nil;
    }

    // 仅拉取 4KB Range 验证 302 跳转速度、最终直链、MP4 ftyp 头与文件总大小，超时 1.8s 即放弃。
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    [request setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
   forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"bytes=0-4095" forHTTPHeaderField:@"Range"];

    NSString *vidCopy = [videoID copy];
    NSURLSessionDataTask *task = [gDKProbeSession dataTaskWithRequest:request
                                                    completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
        NSString *finalURL = http.URL.absoluteString;
        BOOL statusOK = (!error && http && (http.statusCode == 200 || http.statusCode == 206));
        BOOL urlOK = ([finalURL hasPrefix:@"http://"] || [finalURL hasPrefix:@"https://"])
            && ![finalURL containsString:@"watermark=1"];
        BOOL mp4OK = (data.length >= 12)
            && (DKVideoIsValidMP4Header((const unsigned char *)data.bytes, data.length) != 0);
        long long totalBytes = statusOK ? DKParseTotalBytesFromResponse(http) : 0;
        BOOL sizeOK = DKVideoOriginalSizeAcceptable(totalBytes, bestGearBytes) != 0;
        BOOL ok = statusOK && urlOK && mp4OK && sizeOK;
        DKVideoQualityFinishProbe(vidCopy, ok ? finalURL : nil, totalBytes, ok);
    }];
    [task resume];
    return nil;
}

void DKVideoQualityMarkOriginalFailed(NSString *videoID) {
    if (!DKVideoIDStringValid(videoID)) return;
    DKVideoQualityInitProbeStore();
    CFTimeInterval now = CACurrentMediaTime();
    [gDKProbeLock lock];
    DKVideoOriginalProbeEntry *entry = [[DKVideoOriginalProbeEntry alloc] init];
    entry.state = DKVideoProbeFailed;
    entry.touchedAt = now;
    entry.expiresAt = now + kDKProbeFailedTTL;
    DKVideoQualityTrimCacheLocked();
    gDKProbeCache[videoID] = entry;
    [gDKProbeLock unlock];
}
