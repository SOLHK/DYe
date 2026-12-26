#import "DKDebugSession.h"
#import "DKDiagnosticRecorder.h"
#import <MetricKit/MetricKit.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <stdatomic.h>
#import <unistd.h>

static const NSUInteger DKSessionHistoryLimit = 32;
static const NSUInteger DKSessionStallHistoryLimit = 512;
static const NSUInteger DKCrashStackLimit = 16 * 1024 * 1024;
static NSURL *gSessionDirectory;
static NSDictionary *gCurrentSession;
static NSArray<NSDictionary *> *gPreviousSessions;
static BOOL gSessionEnabled;
static BOOL gSessionSaved;
@class DKCrashDiagnosticSubscriber;
static DKCrashDiagnosticSubscriber *gCrashSubscriber;

static dispatch_queue_t DKSessionQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("com.dykiller.debug-session", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

static id DKReadSessionJSON(NSString *name) {
    if (!gSessionDirectory) return nil;
    NSData *data = [NSData dataWithContentsOfURL:[gSessionDirectory URLByAppendingPathComponent:name]];
    return data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
}

static BOOL DKWriteSessionJSON(NSString *name, id object) {
    if (!gSessionDirectory) return NO;
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL];
    return [data writeToURL:[gSessionDirectory URLByAppendingPathComponent:name]
                   options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:NULL];
}

static void DKSaveSession(void) {
    gSessionSaved = DKWriteSessionJSON(@"sessions.json", @{
        @"current": gCurrentSession,
        @"previous": gPreviousSessions ?: @[],
    });
}

static void DKRecordSessionPhase(NSString *phase) {
    NSMutableDictionary *record = [gCurrentSession mutableCopy];
    record[@"phase"] = phase;
    record[@"lastSeenAt"] = @(NSDate.date.timeIntervalSince1970);
    gCurrentSession = [record copy];
    DKSaveSession();
}

// 只有三个计数器跨队列读取。主线程阻塞期间不向它追加探测任务，也不等待它返回才落盘。
static atomic_bool gMonitoring;
static atomic_uint gCommentLayouts, gCommentInputWrites, gCommentDismissals;
void DKDebugCountCommentLayout(void) { if (gMonitoring) gCommentLayouts++; }
void DKDebugCountCommentInputWrite(void) { if (gMonitoring) gCommentInputWrites++; }
void DKDebugCountCommentBackdropDismiss(void) { if (gMonitoring) gCommentDismissals++; }

static dispatch_source_t gHeartbeat;
static CFTimeInterval gPing;
static const CFTimeInterval DKMicroStallThreshold = 0.10;
static const CFTimeInterval DKStallThreshold = 0.25;
static BOOL gStallRecorded;
static unsigned gLastLayouts, gLastWrites, gLastDismissals;

static void DKMarkResponsive(void) {
    gPing = 0;
    gStallRecorded = NO;
    gLastLayouts = gCommentLayouts;
    gLastWrites = gCommentInputWrites;
    gLastDismissals = gCommentDismissals;
}

static void DKRecordStall(CFTimeInterval elapsed, BOOL recovered) {
    NSDictionary *counters = @{
        @"commentLayouts": @(gCommentLayouts - gLastLayouts),
        @"commentInputFrameWrites": @(gCommentInputWrites - gLastWrites),
        @"commentBackdropDismissals": @(gCommentDismissals - gLastDismissals),
    };
    DKDiagnosticRecordMainThreadStall(elapsed * 1000.0, recovered, counters);
    if (elapsed < DKStallThreshold) return;
    NSMutableArray *stalls = [gCurrentSession[@"mainThreadStalls"] mutableCopy] ?: [NSMutableArray array];
    NSDictionary *event = @{
        @"pingAt": @(NSDate.date.timeIntervalSince1970 - elapsed),
        @"delayMs": @(llround(elapsed * 1000.)),
        @"recoveryObserved": @(recovered),
        @"commentLayouts": counters[@"commentLayouts"],
        @"commentInputFrameWrites": counters[@"commentInputFrameWrites"],
        @"commentBackdropDismissals": counters[@"commentBackdropDismissals"],
    };
    if (gStallRecorded) [stalls removeLastObject];
    [stalls addObject:event];
    if (stalls.count > DKSessionStallHistoryLimit) [stalls removeObjectAtIndex:0];
    NSMutableDictionary *session = [gCurrentSession mutableCopy];
    session[@"mainThreadStalls"] = stalls;
    gCurrentSession = [session copy];
    DKSaveSession();
    gStallRecorded = YES;
}

// 仅在前台且开启调试时运行。所有探测状态及会话写入都在 DKSessionQueue 上串行处理。
static void DKSetHeartbeat(BOOL active) {
    if (active == (gHeartbeat != nil)) return;
    gMonitoring = active;
    DKMarkResponsive();
    if (!active) {
        dispatch_source_cancel(gHeartbeat);
        gHeartbeat = nil;
        return;
    }
    gHeartbeat = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, DKSessionQueue());
    dispatch_source_set_timer(gHeartbeat, DISPATCH_TIME_NOW, NSEC_PER_SEC / 5, NSEC_PER_SEC / 40);
    dispatch_source_set_event_handler(gHeartbeat, ^{
        CFTimeInterval now = CACurrentMediaTime();
        if (gPing) {
            if (!gStallRecorded && now - gPing >= DKStallThreshold) DKRecordStall(now - gPing, NO);
            return;
        }
        gPing = now;
        dispatch_async(dispatch_get_main_queue(), ^{
            CFTimeInterval elapsed = CACurrentMediaTime() - now;
            dispatch_async(DKSessionQueue(), ^{
                if (gPing != now) return;
                if (elapsed >= DKMicroStallThreshold) DKRecordStall(elapsed, YES);
                DKMarkResponsive();
            });
        });
    });
    dispatch_resume(gHeartbeat);
}

@interface DKCrashDiagnosticSubscriber : NSObject <MXMetricManagerSubscriber>
@end

@implementation DKCrashDiagnosticSubscriber

- (void)didReceiveDiagnosticPayloads:(NSArray<MXDiagnosticPayload *> *)payloads {
    if (!payloads.count) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSArray<MXDiagnosticPayload *> *newest = [payloads sortedArrayUsingDescriptors:
            @[[NSSortDescriptor sortDescriptorWithKey:@"timeStampEnd" ascending:NO]]];
        NSMutableArray<NSDictionary *> *incoming = [NSMutableArray array];
        for (MXDiagnosticPayload *payload in newest) {
            for (MXCrashDiagnostic *crash in payload.crashDiagnostics) {
                NSMutableDictionary *report = [@{
                    @"periodBegin": @(payload.timeStampBegin.timeIntervalSince1970),
                    @"periodEnd": @(payload.timeStampEnd.timeIntervalSince1970),
                    @"signal": crash.signal ?: NSNull.null,
                    @"exceptionType": crash.exceptionType ?: NSNull.null,
                    @"exceptionCode": crash.exceptionCode ?: NSNull.null,
                } mutableCopy];
                NSData *stack = [crash.callStackTree JSONRepresentation];
                if (stack.length > 0 && stack.length <= DKCrashStackLimit) {
                    report[@"callStackTree"] = [NSJSONSerialization JSONObjectWithData:stack options:0 error:NULL];
                } else if (stack.length > DKCrashStackLimit) {
                    report[@"callStackTruncated"] = @YES;
                }
                if (![incoming containsObject:report]) [incoming addObject:report];
                if (incoming.count == DKSessionHistoryLimit) break;
            }
            if (incoming.count == DKSessionHistoryLimit) break;
        }
        if (!incoming.count) return;
        dispatch_async(DKSessionQueue(), ^{
            if (!gSessionEnabled) return;
            id saved = DKReadSessionJSON(@"crashes.json");
            NSMutableArray<NSDictionary *> *reports = [saved isKindOfClass:NSArray.class] ? [saved mutableCopy] : [NSMutableArray array];
            NSUInteger previousCount = reports.count;
            for (NSDictionary *report in incoming) {
                if (![reports containsObject:report]) [reports addObject:report];
            }
            if (reports.count == previousCount) return;
            [reports sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"periodEnd" ascending:NO]]];
            if (reports.count > DKSessionHistoryLimit) {
                [reports removeObjectsInRange:NSMakeRange(DKSessionHistoryLimit, reports.count - DKSessionHistoryLimit)];
            }
            DKWriteSessionJSON(@"crashes.json", reports);
        });
    });
}

@end

void DKDebugSessionSetEnabled(BOOL enabled) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKDebugSessionSetEnabled(enabled); });
        return;
    }
    DKDiagnosticRecorderSetEnabled(enabled);
    UIApplicationState state = UIApplication.sharedApplication.applicationState;
    dispatch_sync(DKSessionQueue(), ^{
        if (gSessionEnabled == enabled) return;
        gSessionEnabled = enabled;
        if (!enabled) {
            DKSetHeartbeat(NO);
            DKRecordSessionPhase(@"recording_disabled");
            return;
        }
        if (!gCurrentSession) {
            NSFileManager *files = NSFileManager.defaultManager;
            NSURL *support = [files URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
            gSessionDirectory = [support URLByAppendingPathComponent:@"DYe/DebugSession" isDirectory:YES];
            if (gSessionDirectory) {
                [files createDirectoryAtURL:gSessionDirectory withIntermediateDirectories:YES attributes:nil error:NULL];
            }
            id stored = DKReadSessionJSON(@"sessions.json");
            NSDictionary *old = [stored isKindOfClass:NSDictionary.class] ? stored : @{};
            NSMutableArray *previous = [NSMutableArray array];
            if ([old[@"current"] isKindOfClass:NSDictionary.class]) {
                NSMutableDictionary *last = [old[@"current"] mutableCopy];
                NSString *phase = last[@"phase"];
                BOOL foreground = [phase isEqualToString:@"foreground"] || [phase isEqualToString:@"starting"];
                last[@"outcome"] = foreground ? @"interrupted_without_exit_callback"
                    : ([phase isEqualToString:@"terminated"] ? @"termination_observed" : @"exit_reason_unknown");
                [previous addObject:last];
            }
            if ([old[@"previous"] isKindOfClass:NSArray.class]) {
                for (id entry in old[@"previous"]) {
                    if (previous.count == DKSessionHistoryLimit) break;
                    if ([entry isKindOfClass:NSDictionary.class]) [previous addObject:entry];
                }
            }
            gPreviousSessions = [previous copy];
            gCurrentSession = @{
                @"sessionID": NSUUID.UUID.UUIDString,
                @"pid": @(getpid()),
                @"pluginVersion": DK_VERSION,
                @"appVersion": [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"",
                @"startedAt": @(NSDate.date.timeIntervalSince1970),
            };
        }
        DKRecordSessionPhase(state == UIApplicationStateActive ? @"foreground" :
            (state == UIApplicationStateBackground ? @"background" : @"starting"));
        DKSetHeartbeat(state == UIApplicationStateActive);
    });
    if (!enabled) {
        if (gCrashSubscriber) [MXMetricManager.sharedManager removeSubscriber:gCrashSubscriber];
        gCrashSubscriber = nil;
        return;
    }
    if (!gCrashSubscriber) {
        gCrashSubscriber = [DKCrashDiagnosticSubscriber new];
        MXMetricManager *manager = MXMetricManager.sharedManager;
        [manager addSubscriber:gCrashSubscriber];
        DKCrashDiagnosticSubscriber *subscriber = gCrashSubscriber;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            [subscriber didReceiveDiagnosticPayloads:manager.pastDiagnosticPayloads];
        });
    }
    static dispatch_once_t observers;
    dispatch_once(&observers, ^{
        NSDictionary<NSString *, NSString *> *phases = @{
            UIApplicationWillEnterForegroundNotification: @"foreground",
            UIApplicationDidBecomeActiveNotification: @"foreground",
            UIApplicationWillResignActiveNotification: @"inactive",
            UIApplicationDidEnterBackgroundNotification: @"background",
            UIApplicationWillTerminateNotification: @"terminated",
        };
        for (NSString *notification in phases) {
            NSString *phase = phases[notification];
            [NSNotificationCenter.defaultCenter addObserverForName:notification object:nil queue:nil usingBlock:^(__unused NSNotification *event) {
                dispatch_sync(DKSessionQueue(), ^{
                    if (!gSessionEnabled) return;
                    DKSetHeartbeat([notification isEqualToString:UIApplicationDidBecomeActiveNotification]);
                    if (![gCurrentSession[@"phase"] isEqual:phase]) DKRecordSessionPhase(phase);
                });
            }];
        }
    });
}

NSDictionary *DKDebugSessionSnapshot(void) {
    __block NSDictionary *result;
    dispatch_sync(DKSessionQueue(), ^{
        id saved = DKReadSessionJSON(@"crashes.json");
        result = @{
            @"schemaVersion": @"dykiller.debug-session.v1",
            @"journalStatus": !gSessionEnabled ? @"disabled" : (gSessionSaved ? @"recording" : @"write_failed"),
            @"currentSession": gCurrentSession ?: @{},
            @"previousSessions": gPreviousSessions ?: @[],
            @"metricKitCrashes": [saved isKindOfClass:NSArray.class] ? saved : @[],
        };
    });
    return result;
}
