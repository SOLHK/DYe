//
//  DKVideoQualityRuntime.m
//  使用 Network.framework NWPathMonitor 实时判定非计费 Wi-Fi，并提供线程安全的 Hook 绕过与 video_id 解析。
//

#import "DKVideoQualityRuntime.h"
#import "DKKeys.h"
#import <Network/Network.h>
#import <stdatomic.h>
#import <string.h>

static _Atomic(bool) gDKUnmeteredWiFi = false;
static nw_path_monitor_t gDKPathMonitor = nil;
static dispatch_queue_t gDKPathQueue = nil;
static _Thread_local int gDKQualityBypassDepth = 0;

void DKVideoQualityStartNetworkMonitor(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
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
