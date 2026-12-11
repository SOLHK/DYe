#import "DKDebugSession.h"
#import <MetricKit/MetricKit.h>
#import <UIKit/UIKit.h>
#import <unistd.h>

static const NSUInteger DKSessionHistoryLimit = 4;
static const NSUInteger DKCrashStackLimit = 128 * 1024;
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

static void DKRecordSessionPhase(NSString *phase) {
    NSMutableDictionary *record = [gCurrentSession mutableCopy];
    record[@"phase"] = phase;
    record[@"lastSeenAt"] = @(NSDate.date.timeIntervalSince1970);
    gCurrentSession = [record copy];
    gSessionSaved = DKWriteSessionJSON(@"sessions.json", @{
        @"current": gCurrentSession,
        @"previous": gPreviousSessions ?: @[],
    });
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
    UIApplicationState state = UIApplication.sharedApplication.applicationState;
    dispatch_sync(DKSessionQueue(), ^{
        if (gSessionEnabled == enabled) return;
        gSessionEnabled = enabled;
        if (!enabled) {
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
            UIApplicationDidEnterBackgroundNotification: @"background",
            UIApplicationWillTerminateNotification: @"terminated",
        };
        for (NSString *notification in phases) {
            NSString *phase = phases[notification];
            [NSNotificationCenter.defaultCenter addObserverForName:notification object:nil queue:nil usingBlock:^(__unused NSNotification *event) {
                dispatch_sync(DKSessionQueue(), ^{
                    if (gSessionEnabled && ![gCurrentSession[@"phase"] isEqual:phase]) DKRecordSessionPhase(phase);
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
