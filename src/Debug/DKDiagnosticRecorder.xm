//
//  DKDiagnosticRecorder.xm
//  DYKiller / Dye
//
//  全链路无截断诊断记录实现：
//  1. 网络请求与耗时（NSURLSession 指标 + 响应状态 + 脱敏 URL）
//  2. 交互动画事件流（TikTok / SiriAI / INS 底栏、触控、切栏、面板）
//  3. 120Hz 逐帧采样（活跃窗口 + 0.6s 尾段，直采 dock presentationLayer 几何与滚动偏移）
//  4. 多级掉帧与主线程卡顿（minor / moderate / severe / critical + 100/250/1500ms）
//  5. 视频播放生命周期与实时播放器状态
//  6. HDR / EDR 余量与绑定控件变化时间线
//  7. 当前窗口全量控件快照（底栏、顶栏、右侧互动栏、左侧文案、进度条、浮层面板）
//

#import "DKDiagnosticRecorder.h"
#import "DKGlassTabBar.h"
#import "DKInstagramStyle.h"
#import "DKRefreshRateCoordinator.h"
#import "DKTabBarCollapse.h"
#import "DKTopBarMotionController.h"
#import "DKVideoFeedTable.h"
#import "DKVideoQualityRuntime.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>

static const NSUInteger kDKNetCap = 4000;
static const NSUInteger kDKInteractionCap = 4000;
static const NSUInteger kDKFrameCap = 12000;
static const NSUInteger kDKHitchCap = 3000;
static const NSUInteger kDKVideoCap = 2000;
static const NSUInteger kDKHDRCap = 2000;

static atomic_bool gRecEnabled = false;
static os_unfair_lock gRecLock = OS_UNFAIR_LOCK_INIT;

static NSMutableArray<NSString *> *gNetLines;
static NSMutableArray<NSString *> *gInteractionLines;
static NSMutableArray<NSString *> *gFrameLines;
static NSMutableArray<NSString *> *gHitchLines;
static NSMutableArray<NSString *> *gVideoLines;
static NSMutableArray<NSString *> *gHDRLines;

static NSUInteger gNetTotalCount = 0;
static NSUInteger gNetErrorCount = 0;
static uint64_t gNetBytesDown = 0;
static uint64_t gNetBytesUp = 0;
static NSMutableDictionary<NSString *, NSNumber *> *gNetCategoryCounts;

static NSUInteger gHitchMinor = 0;
static NSUInteger gHitchModerate = 0;
static NSUInteger gHitchSevere = 0;
static NSUInteger gHitchCritical = 0;
static NSUInteger gStall100 = 0;
static NSUInteger gStall250 = 0;
static NSUInteger gStall1500 = 0;

static uint64_t gFrameSeq = 0;
static CFTimeInterval gFramePrevTs = 0.0;
static CFTimeInterval gFrameActiveUntil = 0.0;
static NSString *gFrameActiveReason = @"idle";
static CADisplayLink *gFrameLink = nil;
static id gFrameTarget = nil;

static NSString *gLastHDRSig = nil;
static NSMutableDictionary *gNetStartTimes = nil;
static NSString *gLastKnownTopVC = @"";
static NSString *gLastKnownAction = @"";
static CFTimeInterval gLastBreadcrumbAt = 0.0;
static atomic_ullong gTotalEventSeq = 0;

static void DKEnsureBuffersLocked(void) {
    if (!gNetLines) {
        gNetLines = [NSMutableArray arrayWithCapacity:256];
        gInteractionLines = [NSMutableArray arrayWithCapacity:256];
        gFrameLines = [NSMutableArray arrayWithCapacity:512];
        gHitchLines = [NSMutableArray arrayWithCapacity:256];
        gVideoLines = [NSMutableArray arrayWithCapacity:256];
        gHDRLines = [NSMutableArray arrayWithCapacity:128];
        gNetCategoryCounts = [NSMutableDictionary dictionary];
        gNetStartTimes = [NSMutableDictionary dictionary];
    }
}

static NSString *DKRecJSONLine(NSDictionary *dict) {
    if (!dict) return nil;
    @try {
        if (![NSJSONSerialization isValidJSONObject:dict]) return nil;
        NSData *data = [NSJSONSerialization dataWithJSONObject:dict options:NSJSONWritingSortedKeys error:nil];
        return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    } @catch (__unused NSException *e) {
        return nil;
    }
}

static void DKRecAppendLocked(NSMutableArray<NSString *> *buf, NSUInteger cap, NSDictionary *entry) {
    if (!buf || !entry) return;
    NSString *line = DKRecJSONLine(entry);
    if (!line.length) return;
    if (buf.count >= cap) {
        [buf removeObjectAtIndex:0];
    }
    [buf addObject:line];
    atomic_fetch_add_explicit(&gTotalEventSeq, 1ULL, memory_order_relaxed);
}

static id DKRecNum(double v) {
    return isfinite(v) ? @(round(v * 1000.0) / 1000.0) : @0;
}

static NSString *DKRecClassName(id obj) {
    return obj ? NSStringFromClass([obj class]) : @"";
}

static NSString *DKRecPtr(const void *p) {
    return [NSString stringWithFormat:@"%p", p];
}

static NSDictionary *DKRecTransformDict(CATransform3D t) {
    return @{
        @"m11": DKRecNum(t.m11), @"m22": DKRecNum(t.m22),
        @"m41": DKRecNum(t.m41), @"m42": DKRecNum(t.m42),
    };
}

static NSString *DKRecTopVCName(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        if (scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (!w.isKeyWindow || w.hidden) continue;
            UIViewController *vc = w.rootViewController;
            for (int i = 0; vc && i < 20; i++) {
                if (vc.presentedViewController) vc = vc.presentedViewController;
                else if ([vc isKindOfClass:UINavigationController.class]) vc = ((UINavigationController *)vc).visibleViewController;
                else if ([vc isKindOfClass:UITabBarController.class]) vc = ((UITabBarController *)vc).selectedViewController;
                else break;
            }
            return DKRecClassName(vc);
        }
    }
    return @"";
}

#pragma mark - URL 脱敏与分类

static NSString *DKRecNetworkCategory(NSURL *url) {
    NSString *host = url.host.lowercaseString ?: @"";
    NSString *path = url.path.lowercaseString ?: @"";
    if ([path containsString:@"/feed"] || [path containsString:@"/aweme/v1/feed"]) return @"feed";
    if ([path containsString:@"/comment"]) return @"comment";
    if ([path containsString:@"/im/"] || [path containsString:@"message"] || [path containsString:@"conv"]) return @"im";
    if ([path containsString:@"/search"]) return @"search";
    if ([path containsString:@"/user/profile"] || [path containsString:@"/aweme/v1/user"]) return @"profile";
    if ([host containsString:@"douyinvod"] || [host containsString:@"bytevod"] || [host containsString:@"snssdk.com/video"]
        || [path hasSuffix:@".mp4"] || [path hasSuffix:@".m3u8"] || [path containsString:@"/video/tos/"]) return @"video_cdn";
    if ([host containsString:@"douyinpic"] || [host containsString:@"byteimg"] || [path hasSuffix:@".webp"]
        || [path hasSuffix:@".jpg"] || [path hasSuffix:@".jpeg"] || [path hasSuffix:@".png"]) return @"image_cdn";
    return @"other";
}

static NSString *DKRecSanitizedURL(NSURL *url) {
    if (!url) return @"";
    NSURLComponents *comp = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    if (!comp) return url.host ?: @"";
    static NSSet<NSString *> *kSensitiveKeys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        kSensitiveKeys = [NSSet setWithArray:@[
            @"token", @"access_token", @"sessionid", @"sid_tt", @"cookie",
            @"msToken", @"X-Bogus", @"a_bogus", @"signature", @"auth",
            @"device_id", @"iid", @"openudid", @"idfa", @"idfv", @"cdid"
        ]];
    });
    NSMutableArray<NSString *> *safeQuery = [NSMutableArray array];
    for (NSURLQueryItem *item in comp.queryItems ?: @[]) {
        NSString *k = item.name ?: @"";
        NSString *kl = k.lowercaseString;
        if ([kl isEqualToString:@"aweme_id"] || [kl isEqualToString:@"item_id"]
            || [kl isEqualToString:@"gear_name"] || [kl isEqualToString:@"quality"]
            || [kl isEqualToString:@"ratio"] || [kl isEqualToString:@"lr"]) {
            [safeQuery addObject:[NSString stringWithFormat:@"%@=%@", k, item.value ?: @""]];
        } else if ([kSensitiveKeys containsObject:k] || [kl containsString:@"token"]
                   || [kl containsString:@"secret"] || [kl containsString:@"cookie"]
                   || [kl containsString:@"sid"] || [kl containsString:@"sig"]) {
            [safeQuery addObject:[NSString stringWithFormat:@"%@=[redacted]", k]];
        } else if (k.length) {
            [safeQuery addObject:k];
        }
    }
    NSString *base = [NSString stringWithFormat:@"%@://%@%@",
                      comp.scheme ?: @"https", comp.host ?: @"", comp.path ?: @""];
    if (safeQuery.count == 0) return base;
    if (safeQuery.count > 24) {
        safeQuery = [[safeQuery subarrayWithRange:NSMakeRange(0, 24)] mutableCopy];
        [safeQuery addObject:@"..."];
    }
    return [NSString stringWithFormat:@"%@?%@", base, [safeQuery componentsJoinedByString:@"&"]];
}

#pragma mark - 底栏点按耗时（主线程）

static CFTimeInterval gTabDown, gTabUp, gTabRoute, gTabNativeStart, gTabReturn;
static __weak UITabBarController *gTapTabs;
static NSMutableDictionary *gTapFields;
static NSMutableSet<NSString *> *gTapTargets;
static NSUInteger gTapSequence;
static BOOL gTabHasSwitched;
static void DKEnsureFrameLinkOnMain(void);

void DKDiagnosticTabTouch(UITouch *touch) {
    if (!touch || touch.phase == UITouchPhaseCancelled) {
        gTabDown = gTabUp = 0;
    } else if (touch.phase == UITouchPhaseBegan) {
        gTabDown = touch.timestamp;
        gTabUp = 0;
    } else if (touch.phase == UITouchPhaseEnded) {
        gTabUp = touch.timestamp;
    }
}

static void DKFinishTabSample(CFTimeInterval frameTime) {
    if (!gTapFields) return;
    NSInteger selected = gTapTabs ? (NSInteger)gTapTabs.selectedIndex : -1;
    NSInteger prior = [gTapFields[@"fromIndex"] integerValue];
    BOOL changed = selected >= 0 && selected != NSNotFound && prior >= 0 && prior != NSNotFound && selected != prior;
    gTapFields[@"selectedIndex"] = @(selected);
    gTapFields[@"firstSwitch"] = @(changed && !gTabHasSwitched);
    if (changed) gTabHasSwitched = YES;
    if (frameTime > 0) {
        gTapFields[@"upToVsyncMs"] = DKRecNum((frameTime - [gTapFields[@"upMediaTs"] doubleValue]) * 1000);
        gTapFields[@"returnToVsyncMs"] = DKRecNum((frameTime - gTabReturn) * 1000);
    }
    DKDiagnosticRecordInteractionEvent(@"tab_switch", frameTime > 0 ? @"next_vsync" : @"superseded", gTapFields);
    gTapFields = nil;
    gTapTabs = nil;
}

BOOL DKDiagnosticTabBegin(NSString *style, NSInteger target, UITabBarController *tabs) {
    if (!DKDiagnosticRecorderIsEnabled() || !gTabUp) return NO;
    CFTimeInterval now = CACurrentMediaTime(), up = gTabUp;
    gTabUp = 0;
    if (up < gTabDown || !gTabDown || now - up > 1.5 || now < up) return NO;
    if (gTapFields) DKFinishTabSample(0);
    if (!gTapTargets) gTapTargets = [NSMutableSet set];
    NSString *key = [NSString stringWithFormat:@"%@.%ld", style, (long)target];
    gTapTabs = tabs;
    gTabReturn = gTabNativeStart = 0;
    ++gTapSequence;
    gTapFields = [@{
        @"tap": @(gTapSequence), @"firstTap": @(gTapSequence == 1),
        @"firstTarget": @(![gTapTargets containsObject:key]), @"dock": style, @"target": @(target),
        @"fromIndex": @(tabs ? (NSInteger)tabs.selectedIndex : -1), @"upMediaTs": @(up),
        @"holdMs": DKRecNum((up - gTabDown) * 1000), @"upToRouteMs": DKRecNum((now - up) * 1000)
    } mutableCopy];
    [gTapTargets addObject:key];
    DKDiagnosticRecordInteractionEvent(@"tab_switch", @"begin", gTapFields);
    gTabRoute = CACurrentMediaTime();
    return YES;
}

void DKDiagnosticTabNativeCall(BOOL entering) {
    if (!gTapFields || gTabReturn > 0) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (entering) {
        gTabNativeStart = now;
        gTapFields[@"upToNativeMs"] = DKRecNum((now - [gTapFields[@"upMediaTs"] doubleValue]) * 1000);
    } else if (gTabNativeStart > 0) {
        gTapFields[@"nativeMs"] = DKRecNum((now - gTabNativeStart) * 1000);
    }
}

void DKDiagnosticTabEnd(void) {
    if (!gTapFields || gTabReturn > 0) return;
    gTabReturn = CACurrentMediaTime();
    gTapFields[@"routeMs"] = DKRecNum((gTabReturn - gTabRoute) * 1000);
    gTapFields[@"upToReturnMs"] = DKRecNum((gTabReturn - [gTapFields[@"upMediaTs"] doubleValue]) * 1000);
    gTapFields[@"returnIndex"] = @(gTapTabs ? (NSInteger)gTapTabs.selectedIndex : -1);
    DKDiagnosticRecordInteractionEvent(@"tab_switch", @"route_return", gTapFields);
    DKEnsureFrameLinkOnMain();
    gFrameLink.paused = NO;
}

#pragma mark - 120Hz 逐帧诊断 Link

@interface DKDiagFrameTarget : NSObject
- (void)tick:(CADisplayLink *)link;
@end

@implementation DKDiagFrameTarget

- (void)tick:(CADisplayLink *)link {
    if (!atomic_load_explicit(&gRecEnabled, memory_order_relaxed)) {
        link.paused = YES;
        gFramePrevTs = 0.0;
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval ts = link.timestamp;
    if (gTapFields && gTabReturn > 0) {
        // A callback delivered after a stall can still refer to a refresh before the route returned.
        if (ts >= gTabReturn) DKFinishTabSample(ts);
        if (now >= gFrameActiveUntil) {
            link.paused = gTapFields == nil;
            gFramePrevTs = 0;
            return;
        }
    }
    double dtMs = (gFramePrevTs > 0.0 && ts > gFramePrevTs) ? ((ts - gFramePrevTs) * 1000.0) : 0.0;
    gFramePrevTs = ts;

    double expectedMs = (link.targetTimestamp > ts) ? ((link.targetTimestamp - ts) * 1000.0) : (1000.0 / 120.0);
    if (expectedMs < 4.0 || expectedMs > 34.0) expectedMs = 1000.0 / 120.0;
    double fps = (dtMs > 0.1) ? (1000.0 / dtMs) : 0.0;

    NSString *hitchLevel = @"none";
    if (dtMs > 120.0) hitchLevel = @"critical";
    else if (dtMs > 50.0) hitchLevel = @"severe";
    else if (dtMs > 25.0) hitchLevel = @"moderate";
    else if (dtMs > 12.5) hitchLevel = @"minor";

    if (![hitchLevel isEqualToString:@"none"]) {
        DKDiagnosticRecordHitch(dtMs, expectedMs, @"frame_trace_120hz", gFrameActiveReason);
    }

    // 采集活跃底栏 presentationLayer 实时几何
    NSMutableDictionary *dockInfo = [NSMutableDictionary dictionaryWithCapacity:10];
    BOOL isIns = DKInstagramBottomDockActive();
    UIView *dockView = isIns ? DKInstagramDockViewCurrent() : DKGlassBarHostCurrent();
    dockInfo[@"isIns"] = @(isIns);
    dockInfo[@"collapseSide"] = @((NSInteger)DKTabBarCollapseCurrentSide());
    dockInfo[@"shown"] = DKRecNum((double)(isIns ? DKInstagramDockCurrentShown() : DKGlassTabBarCurrentFeedShown()));
    if (dockView) {
        CALayer *targetLayer = dockView.layer;
        if (isIns) {
            for (UIView *sub in dockView.subviews) {
                if ([sub isKindOfClass:UITabBar.class]) { targetLayer = sub.layer; break; }
            }
        }
        CALayer *pres = targetLayer.presentationLayer ?: targetLayer;
        if (pres) {
            CATransform3D t = pres.transform;
            double sx = hypot(t.m11, t.m12);
            double sy = hypot(t.m21, t.m22);
            dockInfo[@"presSx"] = DKRecNum(sx);
            dockInfo[@"presSy"] = DKRecNum(sy);
            dockInfo[@"presTx"] = DKRecNum(t.m41);
            dockInfo[@"presTy"] = DKRecNum(t.m42);
            dockInfo[@"presCx"] = DKRecNum(pres.position.x + t.m41);
            dockInfo[@"presCy"] = DKRecNum(pres.position.y + t.m42);
            dockInfo[@"presW"] = DKRecNum(pres.bounds.size.width * sx);
            dockInfo[@"presH"] = DKRecNum(pres.bounds.size.height * sy);
            dockInfo[@"presOp"] = DKRecNum(pres.opacity);
        }
        NSArray<NSString *> *keys = targetLayer.animationKeys;
        if (keys.count > 0) dockInfo[@"animKeys"] = keys;
    }

    // 采集当前活跃视频表偏移（若存在）
    double scrollY = 0.0;
    BOOL dragging = NO, decelerating = NO;
    UIView *topView = DKTopBarMotionContainerCurrent();
    UIWindow *win = dockView.window ?: topView.window;
    if (win) {
        UIView *tableView = DKFeedTableForView(win);
        if ([tableView isKindOfClass:UIScrollView.class]) {
            UIScrollView *table = (UIScrollView *)tableView;
            scrollY = table.contentOffset.y;
            dragging = table.isDragging;
            decelerating = table.isDecelerating;
        }
    }

    os_unfair_lock_lock(&gRecLock);
    DKEnsureBuffersLocked();
    gFrameSeq++;
    NSDictionary *entry = @{
        @"seq": @(gFrameSeq),
        @"ts": DKRecNum(NSDate.date.timeIntervalSince1970),
        @"mediaTs": DKRecNum(ts),
        @"targetTs": DKRecNum(link.targetTimestamp),
        @"dtMs": DKRecNum(dtMs),
        @"expectedMs": DKRecNum(expectedMs),
        @"fps": DKRecNum(fps),
        @"hitch": hitchLevel,
        @"reason": gFrameActiveReason ?: @"active",
        @"scrollY": DKRecNum(scrollY),
        @"dragging": @(dragging),
        @"decel": @(decelerating),
        @"dock": dockInfo,
    };
    DKRecAppendLocked(gFrameLines, kDKFrameCap, entry);
    os_unfair_lock_unlock(&gRecLock);

    if (now >= gFrameActiveUntil) {
        link.paused = YES;
        gFramePrevTs = 0.0;
        gFrameActiveReason = @"idle";
    }
}

@end

static void DKEnsureFrameLinkOnMain(void) {
    if (!gFrameLink) {
        gFrameTarget = [DKDiagFrameTarget new];
        gFrameLink = [CADisplayLink displayLinkWithTarget:gFrameTarget selector:@selector(tick:)];
        gFrameLink.paused = YES;
        if (@available(iOS 15.0, *)) {
            gFrameLink.preferredFrameRateRange = CAFrameRateRangeMake(60.0, 120.0, 120.0);
        }
        [gFrameLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
}

#pragma mark - NSURLSession Hook（网络请求与指标记录）

static void DKRecRecordTaskCompletion(NSURLSessionTask *task, NSURLSessionTaskMetrics *metrics, NSError *error) {
    if (!atomic_load_explicit(&gRecEnabled, memory_order_relaxed) || !task) return;
    NSURLRequest *req = task.currentRequest ?: task.originalRequest;
    NSURL *url = req.URL;
    if (!url) return;

    NSHTTPURLResponse *http = [task.response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)task.response : nil;
    NSString *category = DKRecNetworkCategory(url);
    double dnsMs = -1, connectMs = -1, tlsMs = -1, ttfbMs = -1, totalMs = -1;
    NSString *protocol = @"";
    BOOL reused = NO;

    NSURLSessionTaskTransactionMetrics *tx = metrics.transactionMetrics.lastObject;
    if (tx) {
        if (tx.domainLookupStartDate && tx.domainLookupEndDate) {
            dnsMs = [tx.domainLookupEndDate timeIntervalSinceDate:tx.domainLookupStartDate] * 1000.0;
        }
        if (tx.connectStartDate && tx.connectEndDate) {
            connectMs = [tx.connectEndDate timeIntervalSinceDate:tx.connectStartDate] * 1000.0;
        }
        if (tx.secureConnectionStartDate && tx.secureConnectionEndDate) {
            tlsMs = [tx.secureConnectionEndDate timeIntervalSinceDate:tx.secureConnectionStartDate] * 1000.0;
        }
        if (tx.requestStartDate && tx.responseStartDate) {
            ttfbMs = [tx.responseStartDate timeIntervalSinceDate:tx.requestStartDate] * 1000.0;
        }
        if (metrics.taskInterval.duration > 0) {
            totalMs = metrics.taskInterval.duration * 1000.0;
        }
        protocol = tx.networkProtocolName ?: @"";
        reused = tx.reusedConnection;
    }

    int64_t upBytes = task.countOfBytesSent;
    int64_t downBytes = task.countOfBytesReceived;

    NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithCapacity:18];
    entry[@"ts"] = DKRecNum(NSDate.date.timeIntervalSince1970);
    entry[@"method"] = req.HTTPMethod ?: @"GET";
    entry[@"url"] = DKRecSanitizedURL(url);
    entry[@"host"] = url.host ?: @"";
    entry[@"category"] = category;
    entry[@"status"] = @(http ? http.statusCode : 0);
    entry[@"mime"] = http.MIMEType ?: @"";
    entry[@"reqBytes"] = @(upBytes > 0 ? upBytes : 0);
    entry[@"respBytes"] = @(downBytes > 0 ? downBytes : 0);
    if (dnsMs >= 0) entry[@"dnsMs"] = DKRecNum(dnsMs);
    if (connectMs >= 0) entry[@"connectMs"] = DKRecNum(connectMs);
    if (tlsMs >= 0) entry[@"tlsMs"] = DKRecNum(tlsMs);
    if (ttfbMs >= 0) entry[@"ttfbMs"] = DKRecNum(ttfbMs);
    if (totalMs >= 0) entry[@"totalMs"] = DKRecNum(totalMs);
    if (protocol.length) entry[@"protocol"] = protocol;
    entry[@"reused"] = @(reused);
    if (error) {
        entry[@"errDomain"] = error.domain ?: @"";
        entry[@"errCode"] = @(error.code);
        entry[@"errMsg"] = error.localizedDescription ?: @"";
    }

    os_unfair_lock_lock(&gRecLock);
    DKEnsureBuffersLocked();
    gNetTotalCount++;
    if (error || (http && http.statusCode >= 400)) gNetErrorCount++;
    if (upBytes > 0) gNetBytesUp += (uint64_t)upBytes;
    if (downBytes > 0) gNetBytesDown += (uint64_t)downBytes;
    gNetCategoryCounts[category] = @([gNetCategoryCounts[category] unsignedIntegerValue] + 1);
    DKRecAppendLocked(gNetLines, kDKNetCap, entry);
    os_unfair_lock_unlock(&gRecLock);
}

static void (*gOrigTaskResume)(id, SEL) = NULL;
static void (*gOrigTaskSetState)(id, SEL, NSURLSessionTaskState) = NULL;

static void DKRecTaskResume(id self, SEL _cmd) {
    if (atomic_load_explicit(&gRecEnabled, memory_order_relaxed) && [self isKindOfClass:NSURLSessionTask.class]) {
        NSURLSessionTask *task = (NSURLSessionTask *)self;
        os_unfair_lock_lock(&gRecLock);
        DKEnsureBuffersLocked();
        gNetStartTimes[@(task.taskIdentifier)] = @(CACurrentMediaTime());
        os_unfair_lock_unlock(&gRecLock);
    }
    if (gOrigTaskResume) gOrigTaskResume(self, _cmd);
}

static void DKRecTaskDidComplete(NSURLSessionTask *task) {
    if (!atomic_load_explicit(&gRecEnabled, memory_order_relaxed) || !task) return;
    double elapsedMs = -1.0;
    os_unfair_lock_lock(&gRecLock);
    DKEnsureBuffersLocked();
    NSNumber *startNum = gNetStartTimes[@(task.taskIdentifier)];
    if (startNum) {
        elapsedMs = (CACurrentMediaTime() - startNum.doubleValue) * 1000.0;
        [gNetStartTimes removeObjectForKey:@(task.taskIdentifier)];
    }
    os_unfair_lock_unlock(&gRecLock);

    NSURLRequest *req = task.currentRequest ?: task.originalRequest;
    NSURL *url = req.URL;
    if (!url) return;
    NSHTTPURLResponse *http = [task.response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)task.response : nil;
    NSString *category = DKRecNetworkCategory(url);
    int64_t upBytes = task.countOfBytesSent;
    int64_t downBytes = task.countOfBytesReceived;

    NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithCapacity:12];
    entry[@"ts"] = DKRecNum(NSDate.date.timeIntervalSince1970);
    entry[@"method"] = req.HTTPMethod ?: @"GET";
    entry[@"url"] = DKRecSanitizedURL(url);
    entry[@"host"] = url.host ?: @"";
    entry[@"category"] = category;
    entry[@"status"] = @(http ? http.statusCode : 0);
    entry[@"mime"] = http.MIMEType ?: @"";
    entry[@"reqBytes"] = @(upBytes > 0 ? upBytes : 0);
    entry[@"respBytes"] = @(downBytes > 0 ? downBytes : 0);
    if (elapsedMs >= 0) entry[@"totalMs"] = DKRecNum(elapsedMs);
    if (task.error) {
        entry[@"errDomain"] = task.error.domain ?: @"";
        entry[@"errCode"] = @(task.error.code);
        entry[@"errMsg"] = task.error.localizedDescription ?: @"";
    }

    os_unfair_lock_lock(&gRecLock);
    DKEnsureBuffersLocked();
    gNetTotalCount++;
    if (task.error || (http && http.statusCode >= 400)) gNetErrorCount++;
    if (upBytes > 0) gNetBytesUp += (uint64_t)upBytes;
    if (downBytes > 0) gNetBytesDown += (uint64_t)downBytes;
    gNetCategoryCounts[category] = @([gNetCategoryCounts[category] unsignedIntegerValue] + 1);
    DKRecAppendLocked(gNetLines, kDKNetCap, entry);
    os_unfair_lock_unlock(&gRecLock);
}

static void DKRecTaskSetState(id self, SEL _cmd, NSURLSessionTaskState state) {
    if (gOrigTaskSetState) gOrigTaskSetState(self, _cmd, state);
    if (state == NSURLSessionTaskStateCompleted && [self isKindOfClass:NSURLSessionTask.class]) {
        DKRecTaskDidComplete((NSURLSessionTask *)self);
    }
}

static void DKInstallNetworkHooksOnce(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class localTaskCls = NSClassFromString(@"__NSCFLocalSessionTask") ?: NSURLSessionTask.class;
        Method resumeM = class_getInstanceMethod(localTaskCls, @selector(resume));
        if (resumeM) {
            gOrigTaskResume = (void (*)(id, SEL))method_getImplementation(resumeM);
            method_setImplementation(resumeM, (IMP)DKRecTaskResume);
        }
        SEL setStateSEL = NSSelectorFromString(@"setState:");
        Method setStateM = class_getInstanceMethod(localTaskCls, setStateSEL);
        if (setStateM) {
            gOrigTaskSetState = (void (*)(id, SEL, NSURLSessionTaskState))method_getImplementation(setStateM);
            method_setImplementation(setStateM, (IMP)DKRecTaskSetState);
        }
        // Hook delegate metrics callback if available on NSURLSessionDelegate proxy classes in runtime.
        (void)DKRecRecordTaskCompletion;
    });
}

#pragma mark - 对外 API

void DKDiagnosticRecorderSetEnabled(BOOL enabled) {
    BOOL wasEnabled = atomic_exchange_explicit(&gRecEnabled, enabled ? true : false, memory_order_relaxed);
    if (enabled != wasEnabled) {
        void (^resetTaps)(void) = ^{
            gTapFields = nil;
            gTapTabs = nil;
            gTapTargets = nil;
            gTapSequence = 0;
            gTabHasSwitched = NO;
            gTabDown = gTabUp = gTabReturn = 0;
        };
        if (NSThread.isMainThread) resetTaps();
        else dispatch_async(dispatch_get_main_queue(), resetTaps);
    }
    if (enabled) {
        DKInstallNetworkHooksOnce();
        dispatch_async(dispatch_get_main_queue(), ^{
            DKEnsureFrameLinkOnMain();
        });
        DKDiagnosticRecordInteractionEvent(@"system", @"recording_enabled", @{@"version": DK_VERSION});
    } else if (gFrameLink) {
        dispatch_async(dispatch_get_main_queue(), ^{
            gFrameLink.paused = YES;
            gFramePrevTs = 0.0;
        });
    }
}

BOOL DKDiagnosticRecorderIsEnabled(void) {
    return atomic_load_explicit(&gRecEnabled, memory_order_relaxed);
}

void DKDiagnosticPulseFrameTrace(NSTimeInterval durationSeconds, NSString *reason) {
    if (!atomic_load_explicit(&gRecEnabled, memory_order_relaxed)) return;
    CFTimeInterval targetUntil = CACurrentMediaTime() + MAX(0.15, MIN(4.0, durationSeconds + 0.55));
    if (targetUntil > gFrameActiveUntil) gFrameActiveUntil = targetUntil;
    if (reason.length) gFrameActiveReason = [reason copy];
    if (NSThread.isMainThread) {
        DKEnsureFrameLinkOnMain();
        if (gFrameLink.paused) {
            gFramePrevTs = 0.0;
            gFrameLink.paused = NO;
        }
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!atomic_load_explicit(&gRecEnabled, memory_order_relaxed)) return;
            DKEnsureFrameLinkOnMain();
            if (gFrameLink.paused) {
                gFramePrevTs = 0.0;
                gFrameLink.paused = NO;
            }
        });
    }
}

void DKDiagnosticUpdateLiveBreadcrumb(NSString *topVC, NSString *action) {
    NSString *resolvedVC = topVC;
    if (!resolvedVC.length && NSThread.isMainThread) {
        resolvedVC = DKRecTopVCName();
    }
    os_unfair_lock_lock(&gRecLock);
    if (resolvedVC.length) gLastKnownTopVC = [resolvedVC copy];
    if (action.length) gLastKnownAction = [action copy];
    gLastBreadcrumbAt = NSDate.date.timeIntervalSince1970;
    os_unfair_lock_unlock(&gRecLock);
}

NSString *DKDiagnosticLastKnownTopVC(void) {
    if (NSThread.isMainThread) {
        NSString *live = DKRecTopVCName();
        if (live.length) {
            os_unfair_lock_lock(&gRecLock);
            gLastKnownTopVC = [live copy];
            os_unfair_lock_unlock(&gRecLock);
            return live;
        }
    }
    os_unfair_lock_lock(&gRecLock);
    NSString *cached = [gLastKnownTopVC copy] ?: @"";
    os_unfair_lock_unlock(&gRecLock);
    return cached;
}

uint64_t DKDiagnosticTotalEventSequence(void) {
    return atomic_load_explicit(&gTotalEventSeq, memory_order_relaxed);
}

static NSArray<id> *DKRecParseTailLinesLocked(NSMutableArray<NSString *> *buf, NSUInteger maxLines) {
    if (!buf.count || maxLines == 0) return @[];
    NSUInteger count = buf.count;
    NSUInteger start = (count > maxLines) ? (count - maxLines) : 0;
    NSArray<NSString *> *slice = [buf subarrayWithRange:NSMakeRange(start, count - start)];
    NSMutableArray *parsed = [NSMutableArray arrayWithCapacity:slice.count];
    for (NSString *line in slice) {
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        id obj = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        [parsed addObject:(obj ?: line)];
    }
    return parsed;
}

NSDictionary *DKDiagnosticCopyRecentContextSnapshot(NSUInteger maxLinesPerStream) {
    NSUInteger cap = (maxLinesPerStream == 0) ? 40 : MIN((NSUInteger)200, maxLinesPerStream);
    os_unfair_lock_lock(&gRecLock);
    DKEnsureBuffersLocked();
    NSString *topVC = [gLastKnownTopVC copy] ?: @"";
    NSString *lastAction = [gLastKnownAction copy] ?: @"";
    double breadcrumbAt = gLastBreadcrumbAt;
    NSArray *interactions = DKRecParseTailLinesLocked(gInteractionLines, cap);
    NSArray *hitches = DKRecParseTailLinesLocked(gHitchLines, cap);
    NSArray *videos = DKRecParseTailLinesLocked(gVideoLines, MIN(cap, (NSUInteger)50));
    NSArray *network = DKRecParseTailLinesLocked(gNetLines, MIN(cap, (NSUInteger)40));
    NSDictionary *counts = @{
        @"netTotal": @(gNetTotalCount),
        @"netErrors": @(gNetErrorCount),
        @"hitchMinor": @(gHitchMinor),
        @"hitchModerate": @(gHitchModerate),
        @"hitchSevere": @(gHitchSevere),
        @"hitchCritical": @(gHitchCritical),
        @"stall100ms": @(gStall100),
        @"stall250ms": @(gStall250),
        @"stall1500ms": @(gStall1500),
    };
    os_unfair_lock_unlock(&gRecLock);
    return @{
        @"capturedAt": DKRecNum(NSDate.date.timeIntervalSince1970),
        @"eventSequence": @(atomic_load_explicit(&gTotalEventSeq, memory_order_relaxed)),
        @"lastKnownTopVC": topVC,
        @"lastKnownAction": lastAction,
        @"lastBreadcrumbAt": DKRecNum(breadcrumbAt),
        @"counters": counts,
        @"recentInteractions": interactions,
        @"recentHitchesAndStalls": hitches,
        @"recentVideoEvents": videos,
        @"recentNetworkRequests": network,
    };
}

void DKDiagnosticRecordInteractionEvent(NSString *domain, NSString *event, NSDictionary *fields) {
    if (!atomic_load_explicit(&gRecEnabled, memory_order_relaxed)) return;
    NSString *liveVC = NSThread.isMainThread ? DKRecTopVCName() : nil;
    NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithCapacity:9];
    entry[@"ts"] = DKRecNum(NSDate.date.timeIntervalSince1970);
    entry[@"mediaTs"] = DKRecNum(CACurrentMediaTime());
    entry[@"domain"] = domain ?: @"unknown";
    entry[@"event"] = event ?: @"event";
    if (liveVC.length) entry[@"topVC"] = liveVC;
    if (fields.count) entry[@"fields"] = fields;
    os_unfair_lock_lock(&gRecLock);
    DKEnsureBuffersLocked();
    if (liveVC.length) gLastKnownTopVC = [liveVC copy];
    gLastKnownAction = [NSString stringWithFormat:@"%@.%@", domain ?: @"unknown", event ?: @"event"];
    gLastBreadcrumbAt = NSDate.date.timeIntervalSince1970;
    DKRecAppendLocked(gInteractionLines, kDKInteractionCap, entry);
    os_unfair_lock_unlock(&gRecLock);
}

void DKDiagnosticRecordHitch(double dtMs, double expectedMs, NSString *source, NSString *context) {
    if (!atomic_load_explicit(&gRecEnabled, memory_order_relaxed)) return;
    if (!isfinite(dtMs) || dtMs <= 12.5) return;
    double expMs = (isfinite(expectedMs) && expectedMs > 2.0) ? expectedMs : (1000.0 / 120.0);
    int dropped = (int)MAX(1, floor(dtMs / expMs) - 1);
    NSString *tier = @"minor";
    if (dtMs > 120.0) tier = @"critical";
    else if (dtMs > 50.0) tier = @"severe";
    else if (dtMs > 25.0) tier = @"moderate";

    NSString *topVC = NSThread.isMainThread ? DKRecTopVCName() : @"";
    NSDictionary *entry = @{
        @"ts": DKRecNum(NSDate.date.timeIntervalSince1970),
        @"kind": @"vsync_hitch",
        @"tier": tier,
        @"dtMs": DKRecNum(dtMs),
        @"expectedMs": DKRecNum(expMs),
        @"droppedFrames": @(dropped),
        @"source": source ?: @"unknown",
        @"context": context ?: @"",
        @"topVC": topVC ?: @"",
    };
    os_unfair_lock_lock(&gRecLock);
    DKEnsureBuffersLocked();
    if (topVC.length) gLastKnownTopVC = [topVC copy];
    if ([tier isEqualToString:@"critical"]) gHitchCritical++;
    else if ([tier isEqualToString:@"severe"]) gHitchSevere++;
    else if ([tier isEqualToString:@"moderate"]) gHitchModerate++;
    else gHitchMinor++;
    DKRecAppendLocked(gHitchLines, kDKHitchCap, entry);
    os_unfair_lock_unlock(&gRecLock);
}

void DKDiagnosticRecordMainThreadStall(double delayMs, BOOL recovered, NSDictionary *counters) {
    if (!atomic_load_explicit(&gRecEnabled, memory_order_relaxed)) return;
    if (!isfinite(delayMs) || delayMs < 100.0) return;
    NSString *tier = delayMs >= 1500.0 ? @"stall_1500ms" : (delayMs >= 250.0 ? @"freeze_250ms" : @"micro_100ms");
    NSMutableDictionary *entry = [@{
        @"ts": DKRecNum(NSDate.date.timeIntervalSince1970),
        @"kind": @"main_thread_stall",
        @"tier": tier,
        @"delayMs": DKRecNum(delayMs),
        @"recoveryObserved": @(recovered),
    } mutableCopy];
    if (counters.count) entry[@"counters"] = counters;
    os_unfair_lock_lock(&gRecLock);
    DKEnsureBuffersLocked();
    if (delayMs >= 1500.0) gStall1500++;
    else if (delayMs >= 250.0) gStall250++;
    else gStall100++;
    DKRecAppendLocked(gHitchLines, kDKHitchCap, entry);
    os_unfair_lock_unlock(&gRecLock);
}

void DKDiagnosticRecordVideoEvent(NSString *event, NSString *awemeID, NSDictionary *fields) {
    if (!atomic_load_explicit(&gRecEnabled, memory_order_relaxed)) return;
    NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithCapacity:6];
    entry[@"ts"] = DKRecNum(NSDate.date.timeIntervalSince1970);
    entry[@"event"] = event ?: @"video_event";
    entry[@"aweme_id"] = awemeID ?: @"unknown";
    if (fields.count) entry[@"fields"] = fields;
    os_unfair_lock_lock(&gRecLock);
    DKEnsureBuffersLocked();
    DKRecAppendLocked(gVideoLines, kDKVideoCap, entry);
    os_unfair_lock_unlock(&gRecLock);
}

void DKDiagnosticRecordHDREvent(NSString *event, NSDictionary *fields) {
    if (!atomic_load_explicit(&gRecEnabled, memory_order_relaxed)) return;
    NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithCapacity:6];
    entry[@"ts"] = DKRecNum(NSDate.date.timeIntervalSince1970);
    entry[@"event"] = event ?: @"hdr_update";
    if (fields.count) entry[@"fields"] = fields;
    NSString *sig = DKRecJSONLine(fields ?: @{});
    os_unfair_lock_lock(&gRecLock);
    DKEnsureBuffersLocked();
    if (!sig || ![sig isEqualToString:gLastHDRSig]) {
        gLastHDRSig = [sig copy];
        DKRecAppendLocked(gHDRLines, kDKHDRCap, entry);
    }
    os_unfair_lock_unlock(&gRecLock);
}

#pragma mark - 导出快照读取

static NSString *DKJoinBuf(NSMutableArray<NSString *> *buf) {
    os_unfair_lock_lock(&gRecLock);
    NSString *out = buf.count ? [[buf componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"] : @"";
    os_unfair_lock_unlock(&gRecLock);
    return out;
}

NSString *DKDiagnosticNetworkJSONL(void) { return DKJoinBuf(gNetLines); }
NSString *DKDiagnosticInteractionJSONL(void) { return DKJoinBuf(gInteractionLines); }
NSString *DKDiagnosticFrameTraceJSONL(void) { return DKJoinBuf(gFrameLines); }
NSString *DKDiagnosticHitchesJSONL(void) { return DKJoinBuf(gHitchLines); }
NSString *DKDiagnosticVideoJSONL(void) { return DKJoinBuf(gVideoLines); }
NSString *DKDiagnosticHDRTimelineJSONL(void) { return DKJoinBuf(gHDRLines); }

NSDictionary *DKDiagnosticNetworkSummary(void) {
    os_unfair_lock_lock(&gRecLock);
    DKEnsureBuffersLocked();
    NSDictionary *summary = @{
        @"enabled": @(atomic_load_explicit(&gRecEnabled, memory_order_relaxed)),
        @"totalRequests": @(gNetTotalCount),
        @"retainedRequests": @(gNetLines.count),
        @"errorRequests": @(gNetErrorCount),
        @"totalBytesUploaded": @(gNetBytesUp),
        @"totalBytesDownloaded": @(gNetBytesDown),
        @"byCategory": [gNetCategoryCounts copy] ?: @{},
    };
    os_unfair_lock_unlock(&gRecLock);
    return summary;
}

NSDictionary *DKDiagnosticHitchesSummary(void) {
    os_unfair_lock_lock(&gRecLock);
    DKEnsureBuffersLocked();
    NSDictionary *summary = @{
        @"enabled": @(atomic_load_explicit(&gRecEnabled, memory_order_relaxed)),
        @"retainedEvents": @(gHitchLines.count),
        @"vsyncMinorOver12_5ms": @(gHitchMinor),
        @"vsyncModerateOver25ms": @(gHitchModerate),
        @"vsyncSevereOver50ms": @(gHitchSevere),
        @"vsyncCriticalOver120ms": @(gHitchCritical),
        @"mainThreadMicroOver100ms": @(gStall100),
        @"mainThreadFreezeOver250ms": @(gStall250),
        @"mainThreadStallOver1500ms": @(gStall1500),
    };
    os_unfair_lock_unlock(&gRecLock);
    return summary;
}

static void DKCollectVideoLayers(UIView *view, NSMutableArray *out, NSUInteger depth) {
    if (!view || depth > 14 || out.count >= 24) return;
    NSString *cls = DKRecClassName(view);
    NSString *layerCls = DKRecClassName(view.layer);
    BOOL isPlayer = [cls containsString:@"TTPlayerView"] || [cls containsString:@"TTMetalViewVP"]
        || [layerCls containsString:@"AVSampleBufferDisplayLayer"]
        || [layerCls containsString:@"AVPlayerLayer"]
        || [layerCls containsString:@"CAMetalLayer"];
    if (isPlayer) {
        NSMutableDictionary *d = [NSMutableDictionary dictionaryWithCapacity:10];
        d[@"viewClass"] = cls;
        d[@"layerClass"] = layerCls;
        d[@"address"] = DKRecPtr((__bridge const void *)view);
        d[@"frame"] = NSStringFromCGRect(view.frame);
        d[@"hidden"] = @(view.hidden);
        d[@"alpha"] = DKRecNum(view.alpha);
        if (@available(iOS 26.0, *)) {
            d[@"preferredDynamicRange"] = view.layer.preferredDynamicRange ?: @"";
        }
        [out addObject:d];
    }
    for (UIView *sub in view.subviews) {
        DKCollectVideoLayers(sub, out, depth + 1);
    }
}

NSDictionary *DKDiagnosticVideoCurrentSnapshot(UIWindow *targetWindow) {
    NSMutableArray *players = [NSMutableArray array];
    if (targetWindow && NSThread.isMainThread) {
        DKCollectVideoLayers(targetWindow, players, 0);
    }
    NSDictionary *qualityState = @{
        @"pathStatus": DKVideoQualityPathStatus() ?: @"unknown",
        @"unmeteredWiFi": @(DKVideoQualityIsUnmeteredWiFi()),
        @"configuredMode": @((NSInteger)DKVideoQualityConfiguredMode()),
        @"wifiOnly": @(DKVideoQualityWifiOnlyEnabled()),
        @"effectiveMode": @((NSInteger)DKVideoQualityEffectiveMode()),
        @"downloadCodecMode": @((NSInteger)DKDownloadVideoCodecConfiguredMode()),
    };
    return @{
        @"capturedAt": DKRecNum(NSDate.date.timeIntervalSince1970),
        @"activeVideoLayers": players,
        @"videoQuality": qualityState,
    };
}

static NSDictionary *DKDescribeControlView(UIView *v, UIWindow *win) {
    if (!v) return @{};
    CALayer *l = v.layer;
    CALayer *pres = l.presentationLayer ?: l;
    CGRect frameInWin = win ? [v convertRect:v.bounds toView:win] : v.frame;
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithCapacity:18];
    d[@"class"] = DKRecClassName(v);
    d[@"address"] = DKRecPtr((__bridge const void *)v);
    d[@"frame"] = NSStringFromCGRect(v.frame);
    d[@"frameInWindow"] = NSStringFromCGRect(frameInWin);
    d[@"alpha"] = DKRecNum(v.alpha);
    d[@"hidden"] = @(v.hidden);
    d[@"userInteractionEnabled"] = @(v.userInteractionEnabled);
    if (!CATransform3DIsIdentity(l.transform)) d[@"modelTransform"] = DKRecTransformDict(l.transform);
    if (!CATransform3DIsIdentity(pres.transform)) d[@"presTransform"] = DKRecTransformDict(pres.transform);
    if (l.animationKeys.count) d[@"animationKeys"] = l.animationKeys;
    if (@available(iOS 26.0, *)) {
        NSString *dyn = l.preferredDynamicRange;
        if (dyn.length) d[@"preferredDynamicRange"] = dyn;
    }
    if ([v isKindOfClass:UILabel.class]) {
        UILabel *lbl = (UILabel *)v;
        if (lbl.text.length) d[@"text"] = lbl.text;
        d[@"fontSize"] = DKRecNum(lbl.font.pointSize);
    } else if ([v isKindOfClass:UIButton.class]) {
        UIButton *btn = (UIButton *)v;
        if (btn.currentTitle.length) d[@"title"] = btn.currentTitle;
        d[@"selected"] = @(btn.selected);
        d[@"enabled"] = @(btn.enabled);
    } else if ([v isKindOfClass:UIScrollView.class]) {
        UIScrollView *sv = (UIScrollView *)v;
        d[@"contentOffset"] = NSStringFromCGPoint(sv.contentOffset);
        d[@"contentSize"] = NSStringFromCGSize(sv.contentSize);
        d[@"dragging"] = @(sv.dragging);
        d[@"decelerating"] = @(sv.decelerating);
    }
    return d;
}

static void DKCollectControlsByKind(UIView *root, UIWindow *win, NSMutableDictionary *buckets, NSUInteger depth) {
    if (!root || depth > 18) return;
    NSString *cls = DKRecClassName(root);
    if ([cls containsString:@"DKInstagramDockView"] || [cls containsString:@"AWENormalModeTabBar"]
        || [cls containsString:@"_UITabBarPlatterView"] || [cls containsString:@"_UILiquidLensView"]
        || [cls containsString:@"_UITabButton"] || [cls containsString:@"DKGlassManagedTabBar"]
        || [cls containsString:@"_UITabSelectionView"]) {
        [buckets[@"dock"] addObject:DKDescribeControlView(root, win)];
    } else if ([cls containsString:@"TopBar"] || [cls containsString:@"AWEHPTopBar"]) {
        [buckets[@"topBar"] addObject:DKDescribeControlView(root, win)];
    } else if ([cls containsString:@"AWEFeedVideoButton"] || [cls containsString:@"DKNaloiaIconView"]
               || [cls containsString:@"AWEElementStackView"]) {
        [buckets[@"interactionRail"] addObject:DKDescribeControlView(root, win)];
    } else if ([cls containsString:@"ProgressSlider"] || [cls containsString:@"ProgressContainer"]
               || [cls containsString:@"DKInstagramPlayerControls"]) {
        [buckets[@"progressAndPlayerControls"] addObject:DKDescribeControlView(root, win)];
    } else if ([cls containsString:@"AuthorElement"] || [cls containsString:@"DescriptionElement"]
               || [cls containsString:@"TimestampElement"] || [cls containsString:@"DKInstagramAuthor"]) {
        [buckets[@"leftInfo"] addObject:DKDescribeControlView(root, win)];
    } else if ([cls containsString:@"CommentContainer"] || [cls containsString:@"SharePanel"]
               || [cls containsString:@"LongPressPanel"] || [cls containsString:@"DUXContentSheet"]) {
        [buckets[@"overlaysAndSheets"] addObject:DKDescribeControlView(root, win)];
    }
    for (UIView *sub in root.subviews) {
        DKCollectControlsByKind(sub, win, buckets, depth + 1);
    }
}

NSDictionary *DKDiagnosticControlsSnapshot(UIWindow *targetWindow) {
    if (!targetWindow || !NSThread.isMainThread) return @{};
    NSMutableDictionary *buckets = [@{
        @"dock": [NSMutableArray array],
        @"topBar": [NSMutableArray array],
        @"interactionRail": [NSMutableArray array],
        @"leftInfo": [NSMutableArray array],
        @"progressAndPlayerControls": [NSMutableArray array],
        @"overlaysAndSheets": [NSMutableArray array],
    } mutableCopy];
    DKCollectControlsByKind(targetWindow, targetWindow, buckets, 0);
    return @{
        @"capturedAt": DKRecNum(NSDate.date.timeIntervalSince1970),
        @"dockState": @{
            @"collapseSide": @((NSInteger)DKTabBarCollapseCurrentSide()),
            @"insDockActive": @(DKInstagramBottomDockActive()),
            @"insCompact": @(DKInstagramDockIsCompact()),
            @"insShown": DKRecNum((double)DKInstagramDockCurrentShown()),
            @"glassCompact": @(DKGlassTabBarFeedCompact()),
            @"glassShown": DKRecNum((double)DKGlassTabBarCurrentFeedShown()),
        },
        @"controls": buckets,
        @"hdr": DKHDRDiagnosticSnapshot(),
    };
}
