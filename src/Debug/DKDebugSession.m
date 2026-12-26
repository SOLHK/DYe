#import "DKDebugSession.h"
#import "DKDebugSessionLogic.h"
#import "DKDiagnosticRecorder.h"
#import <MetricKit/MetricKit.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <mach/mach.h>
#if defined(__arm64__) || defined(__aarch64__)
#import <mach/arm/thread_status.h>
#endif
#import <stdatomic.h>
#import <unistd.h>

static const NSUInteger DKSessionHistoryLimit = 32;
static const NSUInteger DKSessionStallHistoryLimit = 512;
static const NSUInteger DKLifecycleTrailLimit = 28;
static const NSUInteger DKPreservedDiagnosticsHistoryLimit = 6;
static const NSUInteger DKFreezeSnapshotHistoryLimit = 10;
static const NSUInteger DKCrashStackLimit = 16 * 1024 * 1024;

static NSURL *gSessionDirectory;
static NSDictionary *gCurrentSession;
static NSArray<NSDictionary *> *gPreviousSessions;
static NSArray<NSDictionary *> *gPreservedPreviousDiagnostics;
static NSArray<NSDictionary *> *gFreezeSnapshotsHistory;
static BOOL gSessionEnabled;
static BOOL gSessionSaved;
static mach_port_t gMainMachThread = MACH_PORT_NULL;
static uint64_t gLastCheckpointedEventSeq = 0;
static CFTimeInterval gLastCheckpointMediaTime = 0.0;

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
    if (!gSessionDirectory || !object) return NO;
    @try {
        if (![NSJSONSerialization isValidJSONObject:object]) return NO;
        NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL];
        if (!data.length) return NO;
        return [data writeToURL:[gSessionDirectory URLByAppendingPathComponent:name]
                        options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication
                          error:NULL];
    } @catch (__unused NSException *e) {
        return NO;
    }
}

static void DKSaveSession(void) {
    if (!gCurrentSession) return;
    gSessionSaved = DKWriteSessionJSON(@"sessions.json", @{
        @"current": gCurrentSession,
        @"previous": gPreviousSessions ?: @[],
    });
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
static CFTimeInterval gLastEscalatedStallElapsed;
static int gFreezeSnapshotTierCaptured;
static NSArray<NSDictionary *> *gCurrentStallBacktrace;
static unsigned gLastLayouts, gLastWrites, gLastDismissals;

static void DKMarkResponsive(void) {
    gPing = 0;
    gStallRecorded = NO;
    gLastEscalatedStallElapsed = 0.0;
    gFreezeSnapshotTierCaptured = 0;
    gCurrentStallBacktrace = nil;
    gLastLayouts = gCommentLayouts;
    gLastWrites = gCommentInputWrites;
    gLastDismissals = gCommentDismissals;
}

#pragma mark - 主线程无阻塞调用栈采样（仅在主线程 >=1s 卡死时由后台看门狗队列触发）

static uintptr_t DKStripPacAddress(uintptr_t addr) {
#if defined(__LP64__) && __LP64__
    return addr & 0x0000007fffffffffULL;
#else
    return addr;
#endif
}

static NSDictionary *DKSymbolicateAddress(uintptr_t rawAddr, NSUInteger index) {
    uintptr_t addr = DKStripPacAddress(rawAddr);
    Dl_info info;
    memset(&info, 0, sizeof(info));
    if (addr != 0 && dladdr((const void *)addr, &info) != 0 && info.dli_fname != NULL) {
        NSString *fullPath = [NSString stringWithUTF8String:info.dli_fname] ?: @"unknown";
        NSString *imageName = fullPath.lastPathComponent ?: fullPath;
        uintptr_t base = (uintptr_t)info.dli_fbase;
        uintptr_t imageOff = (addr >= base) ? (addr - base) : 0;
        NSString *symName = (info.dli_sname != NULL) ? ([NSString stringWithUTF8String:info.dli_sname] ?: @"<redacted>") : @"<unnamed>";
        uintptr_t symBase = (uintptr_t)info.dli_saddr;
        uintptr_t symOff = (symBase != 0 && addr >= symBase) ? (addr - symBase) : 0;
        return @{
            @"frame": @(index),
            @"address": [NSString stringWithFormat:@"0x%llx", (unsigned long long)addr],
            @"image": imageName,
            @"imageOffset": [NSString stringWithFormat:@"0x%llx", (unsigned long long)imageOff],
            @"symbol": symName,
            @"symbolOffset": @(symOff),
        };
    }
    return @{
        @"frame": @(index),
        @"address": [NSString stringWithFormat:@"0x%llx", (unsigned long long)addr],
        @"image": @"unknown",
    };
}

static NSArray<NSDictionary *> *DKCaptureMainThreadBacktraceOnWatchdog(void) {
#if defined(__arm64__) || defined(__aarch64__)
    if (gMainMachThread == MACH_PORT_NULL || gMainMachThread == mach_thread_self()) {
        return @[];
    }
    uintptr_t rawAddrs[44];
    size_t count = 0;

    if (thread_suspend(gMainMachThread) != KERN_SUCCESS) {
        return @[];
    }
    arm_thread_state64_t state;
    __builtin_memset(&state, 0, sizeof(state));
    mach_msg_type_number_t stateCount = ARM_THREAD_STATE64_COUNT;
    mach_port_t taskPort = mach_task_self();
    kern_return_t kr = thread_get_state(gMainMachThread, ARM_THREAD_STATE64, (thread_state_t)&state, &stateCount);
    if (kr == KERN_SUCCESS && sizeof(state) >= sizeof(uint64_t) * 33) {
        // Read raw register slots (x0..x28, fp=29, lr=30, sp=31, pc=32) and strip PAC bits via bitmask
        // instead of autia/autib macros so arm64e pointer authentication differences can never trap.
        uint64_t regs[33];
        __builtin_memcpy(regs, &state, sizeof(regs));
        uintptr_t fp = DKStripPacAddress((uintptr_t)regs[29]);
        uintptr_t lr = DKStripPacAddress((uintptr_t)regs[30]);
        uintptr_t pc = DKStripPacAddress((uintptr_t)regs[32]);
        if (pc != 0) rawAddrs[count++] = pc;
        if (lr != 0 && lr != pc) rawAddrs[count++] = lr;

        for (size_t depth = 0; depth < 40 && count < 44; depth++) {
            if (fp < 0x1000 || (fp & 0x7) != 0) break;
            uintptr_t framePair[2] = {0, 0};
            vm_size_t outSize = 0;
            kern_return_t readKr = vm_read_overwrite(taskPort,
                                                     (vm_address_t)fp,
                                                     sizeof(framePair),
                                                     (vm_address_t)framePair,
                                                     &outSize);
            if (readKr != KERN_SUCCESS || outSize != sizeof(framePair)) break;
            uintptr_t nextFP = DKStripPacAddress(framePair[0]);
            uintptr_t retPC = DKStripPacAddress(framePair[1]);
            if (retPC == 0) break;
            if (count == 0 || rawAddrs[count - 1] != retPC) {
                rawAddrs[count++] = retPC;
            }
            if (nextFP <= fp || (nextFP - fp) > 0x100000) break;
            fp = nextFP;
        }
    }
    thread_resume(gMainMachThread);

    if (count == 0) return @[];
    NSMutableArray<NSDictionary *> *frames = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; i++) {
        [frames addObject:DKSymbolicateAddress(rawAddrs[i], i)];
    }
    return frames;
#else
    return @[];
#endif
}

#pragma mark - 跨会话诊断落盘与生命周期轨迹记录

static void DKPersistLiveDiagnosticsCheckpointLocked(NSString *trigger, BOOL forceWrite) {
    if (!gSessionEnabled || !gCurrentSession) return;
    uint64_t seq = DKDiagnosticTotalEventSequence();
    CFTimeInterval nowMedia = CACurrentMediaTime();
    if (!forceWrite && seq == gLastCheckpointedEventSeq && (nowMedia - gLastCheckpointMediaTime) < 15.0) {
        return;
    }
    gLastCheckpointedEventSeq = seq;
    gLastCheckpointMediaTime = nowMedia;

    NSDictionary *diag = DKDiagnosticCopyRecentContextSnapshot(64);
    NSDictionary *payload = @{
        @"sessionID": gCurrentSession[@"sessionID"] ?: @"",
        @"pid": gCurrentSession[@"pid"] ?: @(getpid()),
        @"pluginVersion": gCurrentSession[@"pluginVersion"] ?: DK_VERSION,
        @"appVersion": gCurrentSession[@"appVersion"] ?: @"",
        @"startedAt": gCurrentSession[@"startedAt"] ?: @0,
        @"checkpointAt": @(NSDate.date.timeIntervalSince1970),
        @"checkpointTrigger": trigger ?: @"periodic",
        @"phase": gCurrentSession[@"phase"] ?: @"unknown",
        @"lifecycleTrail": gCurrentSession[@"lifecycleTrail"] ?: @[],
        @"diagnostics": diag ?: @{},
    };
    DKWriteSessionJSON(@"live-session-diagnostics.json", payload);
}

static void DKRecordFreezeSnapshotLocked(CFTimeInterval elapsed, int tier) {
    NSArray<NSDictionary *> *bt = DKCaptureMainThreadBacktraceOnWatchdog();
    if (bt.count > 0) {
        gCurrentStallBacktrace = bt;
    }
    NSDictionary *diag = DKDiagnosticCopyRecentContextSnapshot(80);
    NSDictionary *snapshot = @{
        @"sessionID": gCurrentSession[@"sessionID"] ?: @"",
        @"pid": gCurrentSession[@"pid"] ?: @(getpid()),
        @"pluginVersion": gCurrentSession[@"pluginVersion"] ?: DK_VERSION,
        @"appVersion": gCurrentSession[@"appVersion"] ?: @"",
        @"capturedAt": @(NSDate.date.timeIntervalSince1970),
        @"pingStartedAt": @(NSDate.date.timeIntervalSince1970 - elapsed),
        @"stallDelayMs": @(llround(elapsed * 1000.0)),
        @"freezeTier": @(tier),
        @"tierName": @(DKDebugStallTierName(elapsed * 1000.0)),
        @"phase": gCurrentSession[@"phase"] ?: @"foreground",
        @"lastKnownTopVC": diag[@"lastKnownTopVC"] ?: @"",
        @"lastKnownAction": diag[@"lastKnownAction"] ?: @"",
        @"mainThreadBacktrace": gCurrentStallBacktrace ?: @[],
        @"lifecycleTrail": gCurrentSession[@"lifecycleTrail"] ?: @[],
        @"recentDiagnostics": diag ?: @{},
    };

    NSMutableArray<NSDictionary *> *history = [gFreezeSnapshotsHistory mutableCopy] ?: [NSMutableArray array];
    NSString *curSessionID = gCurrentSession[@"sessionID"] ?: @"";
    long long pingEpochMs = llround((NSDate.date.timeIntervalSince1970 - elapsed) * 10.0);
    // Replace earlier tier of the same freeze episode so a 20s freeze updates in place rather than duplicating 3 times.
    NSDictionary *lastEntry = history.lastObject;
    if (lastEntry && [lastEntry[@"sessionID"] isEqual:curSessionID]) {
        double prevPing = [lastEntry[@"pingStartedAt"] doubleValue];
        if (fabs((NSDate.date.timeIntervalSince1970 - elapsed) - prevPing) < 1.0) {
            [history removeLastObject];
        }
    }
    (void)pingEpochMs;
    [history addObject:snapshot];
    while (history.count > DKFreezeSnapshotHistoryLimit) {
        [history removeObjectAtIndex:0];
    }
    gFreezeSnapshotsHistory = [history copy];
    DKWriteSessionJSON(@"freeze-snapshots.json", gFreezeSnapshotsHistory);
    DKPersistLiveDiagnosticsCheckpointLocked(@"main_thread_freeze_escalation", YES);
}

static void DKRecordSessionLifecycleTransitionLocked(NSString *phase,
                                                     NSString *trigger,
                                                     NSString *topVC,
                                                     NSString *appStateName) {
    if (!gCurrentSession) return;
    NSTimeInterval wallNow = NSDate.date.timeIntervalSince1970;
    CFTimeInterval mediaNow = CACurrentMediaTime();
    long long activeStallMs = (gPing > 0.0 && mediaNow > gPing) ? llround((mediaNow - gPing) * 1000.0) : 0;

    NSMutableDictionary *record = [gCurrentSession mutableCopy];
    record[@"phase"] = phase ?: @"unknown";
    record[@"lastLifecycleTrigger"] = trigger ?: @"unknown";
    record[@"lastSeenAt"] = @(wallNow);
    if (topVC.length) record[@"lastKnownTopVC"] = topVC;
    if ([trigger containsString:@"WillResignActive"] || [trigger containsString:@"SceneWillDeactivate"]) {
        record[@"sawAppSwitcherOrInactive"] = @YES;
        record[@"lastInactiveAt"] = @(wallNow);
    }
    if ([trigger containsString:@"DidEnterBackground"] || [trigger containsString:@"SceneDidEnterBackground"]) {
        record[@"sawDidEnterBackground"] = @YES;
        record[@"lastBackgroundAt"] = @(wallNow);
    }
    if ([trigger containsString:@"SceneDidDisconnect"]) {
        record[@"sawSceneDisconnect"] = @YES;
        record[@"sceneDisconnectedAt"] = @(wallNow);
    }
    if ([trigger containsString:@"WillTerminate"]) {
        record[@"sawWillTerminate"] = @YES;
        record[@"terminatedAt"] = @(wallNow);
    }

    NSMutableArray *trail = [record[@"lifecycleTrail"] isKindOfClass:NSArray.class]
        ? [record[@"lifecycleTrail"] mutableCopy] : [NSMutableArray array];
    NSMutableDictionary *step = [@{
        @"ts": @(round(wallNow * 1000.0) / 1000.0),
        @"phase": phase ?: @"unknown",
        @"trigger": trigger ?: @"unknown",
    } mutableCopy];
    if (appStateName.length) step[@"appState"] = appStateName;
    if (topVC.length) step[@"topVC"] = topVC;
    if (activeStallMs >= 100) step[@"ongoingStallMs"] = @(activeStallMs);
    [trail addObject:step];
    while (trail.count > DKLifecycleTrailLimit) {
        [trail removeObjectAtIndex:0];
    }
    record[@"lifecycleTrail"] = trail;
    gCurrentSession = [record copy];
    DKSaveSession();
}

static void DKRecordStall(CFTimeInterval elapsed, BOOL recovered) {
    NSDictionary *counters = @{
        @"commentLayouts": @(gCommentLayouts - gLastLayouts),
        @"commentInputFrameWrites": @(gCommentInputWrites - gLastWrites),
        @"commentBackdropDismissals": @(gCommentDismissals - gLastDismissals),
    };
    DKDiagnosticRecordMainThreadStall(elapsed * 1000.0, recovered, counters);
    if (elapsed < DKStallThreshold) return;

    int nextTier = recovered ? 0 : DKDebugNextFreezeSnapshotTier(elapsed, gFreezeSnapshotTierCaptured);
    if (nextTier > 0) {
        gFreezeSnapshotTierCaptured = nextTier;
        DKRecordFreezeSnapshotLocked(elapsed, nextTier);
    }

    NSDictionary *diagHint = DKDiagnosticCopyRecentContextSnapshot(0);
    NSMutableArray *stalls = [gCurrentSession[@"mainThreadStalls"] mutableCopy] ?: [NSMutableArray array];
    NSTimeInterval nowWall = NSDate.date.timeIntervalSince1970;
    NSMutableDictionary *event = [@{
        @"pingAt": @(nowWall - elapsed),
        @"lastObservedAt": @(nowWall),
        @"delayMs": @(llround(elapsed * 1000.0)),
        @"tier": @(DKDebugStallTierName(elapsed * 1000.0)),
        @"recoveryObserved": @(recovered),
        @"commentLayouts": counters[@"commentLayouts"],
        @"commentInputFrameWrites": counters[@"commentInputFrameWrites"],
        @"commentBackdropDismissals": counters[@"commentBackdropDismissals"],
    } mutableCopy];
    NSString *topVC = diagHint[@"lastKnownTopVC"];
    NSString *lastAction = diagHint[@"lastKnownAction"];
    if ([topVC isKindOfClass:NSString.class] && topVC.length) event[@"topVC"] = topVC;
    if ([lastAction isKindOfClass:NSString.class] && lastAction.length) event[@"lastAction"] = lastAction;
    if (gCurrentStallBacktrace.count > 0) {
        NSUInteger btCap = MIN((NSUInteger)20, gCurrentStallBacktrace.count);
        event[@"mainThreadBacktrace"] = [gCurrentStallBacktrace subarrayWithRange:NSMakeRange(0, btCap)];
    }

    if (gStallRecorded && stalls.count > 0) [stalls removeLastObject];
    [stalls addObject:event];
    if (stalls.count > DKSessionStallHistoryLimit) [stalls removeObjectAtIndex:0];

    NSMutableDictionary *session = [gCurrentSession mutableCopy];
    session[@"mainThreadStalls"] = stalls;
    session[@"lastSeenAt"] = @(nowWall);
    session[@"hasUnrecoveredStall"] = @(!recovered);
    gCurrentSession = [session copy];
    DKSaveSession();
    if (!gStallRecorded) {
        DKPersistLiveDiagnosticsCheckpointLocked(@"stall_detected_250ms", YES);
    }
    gStallRecorded = YES;
    gLastEscalatedStallElapsed = elapsed;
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
        if (now - gLastCheckpointMediaTime >= 6.0) {
            DKPersistLiveDiagnosticsCheckpointLocked(@"foreground_heartbeat_checkpoint", NO);
        }
        if (gPing) {
            CFTimeInterval stalledSec = now - gPing;
            if (DKDebugShouldEscalateOngoingStall(stalledSec, gStallRecorded ? gLastEscalatedStallElapsed : 0.0)) {
                DKRecordStall(stalledSec, NO);
            }
            return;
        }
        gPing = now;
        dispatch_async(dispatch_get_main_queue(), ^{
            CFTimeInterval elapsed = CACurrentMediaTime() - now;
            dispatch_async(DKSessionQueue(), ^{
                if (gPing != now) return;
                if (elapsed >= DKMicroStallThreshold || gStallRecorded) {
                    DKRecordStall(elapsed, YES);
                }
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

static NSString *DKAppStateName(UIApplicationState state) {
    switch (state) {
        case UIApplicationStateActive: return @"active";
        case UIApplicationStateInactive: return @"inactive";
        case UIApplicationStateBackground: return @"background";
    }
    return @"unknown";
}

static void DKFinalizePreviousSessionRecord(NSMutableDictionary *last, NSArray *crashes) {
    if (!last) return;
    NSString *phase = [last[@"phase"] isKindOfClass:NSString.class] ? last[@"phase"] : @"";
    BOOL sawSceneDisconnect = [last[@"sawSceneDisconnect"] boolValue];
    BOOL sawWillTerminate = [last[@"sawWillTerminate"] boolValue];
    BOOL hasUnrecoveredStall = NO;
    double lastStallDelayMs = 0.0;
    NSArray *stalls = [last[@"mainThreadStalls"] isKindOfClass:NSArray.class] ? last[@"mainThreadStalls"] : nil;
    NSDictionary *tailStall = [stalls.lastObject isKindOfClass:NSDictionary.class] ? stalls.lastObject : nil;
    if (tailStall) {
        lastStallDelayMs = [tailStall[@"delayMs"] doubleValue];
        if (tailStall[@"recoveryObserved"] != nil && ![tailStall[@"recoveryObserved"] boolValue]) {
            hasUnrecoveredStall = YES;
        }
    }
    if ([last[@"hasUnrecoveredStall"] boolValue]) {
        hasUnrecoveredStall = YES;
    }

    double startedAt = [last[@"startedAt"] doubleValue];
    double lastSeenAt = [last[@"lastSeenAt"] doubleValue];
    BOOL matchedCrash = NO;
    if ([crashes isKindOfClass:NSArray.class] && startedAt > 0.0) {
        for (id item in crashes) {
            if (![item isKindOfClass:NSDictionary.class]) continue;
            double pEnd = [item[@"periodEnd"] doubleValue];
            double pBegin = [item[@"periodBegin"] doubleValue];
            if (pEnd >= startedAt && (lastSeenAt <= 0.0 || pBegin <= lastSeenAt + 3600.0)) {
                if (item[@"signal"] != NSNull.null || item[@"exceptionType"] != NSNull.null) {
                    // MetricKit batches 24h windows; only mark as crash if no explicit clean termination callback ran.
                    if (!sawWillTerminate && !sawSceneDisconnect && !hasUnrecoveredStall
                        && ([phase isEqualToString:@"foreground"] || [phase isEqualToString:@"starting"])) {
                        matchedCrash = YES;
                        break;
                    }
                }
            }
        }
    }

    DKDebugSessionOutcomeKind kind = DKDebugClassifyPreviousSessionOutcome(
        phase.UTF8String,
        hasUnrecoveredStall ? 1 : 0,
        lastStallDelayMs,
        sawSceneDisconnect ? 1 : 0,
        sawWillTerminate ? 1 : 0,
        matchedCrash ? 1 : 0);

    last[@"outcome"] = @(DKDebugSessionOutcomeName(kind));
    last[@"swipeKillLikely"] = @(DKDebugSessionIsSwipeKillLikely(kind) != 0);
    last[@"freezeUnrecoveredAtExit"] = @(hasUnrecoveredStall);
    if (lastStallDelayMs > 0.0) {
        last[@"lastStallDelayMs"] = @(llround(lastStallDelayMs));
    }
}

static void DKHandleLifecycleNotificationOnMain(NSString *phase,
                                                NSString *trigger,
                                                BOOL heartbeatActive,
                                                BOOL flushDiagnostics,
                                                BOOL synchronousFlush) {
    UIApplicationState state = UIApplication.sharedApplication.applicationState;
    NSString *appState = DKAppStateName(state);
    NSString *topVC = DKDiagnosticLastKnownTopVC();
    DKDiagnosticUpdateLiveBreadcrumb(topVC, trigger);
    DKDiagnosticRecordInteractionEvent(@"app_lifecycle", trigger, @{
        @"phase": phase ?: @"unknown",
        @"appState": appState,
        @"topVC": topVC ?: @"",
    });

    dispatch_block_t work = ^{
        if (!gSessionEnabled) return;
        DKSetHeartbeat(heartbeatActive);
        DKRecordSessionLifecycleTransitionLocked(phase, trigger, topVC, appState);
        if (flushDiagnostics) {
            DKPersistLiveDiagnosticsCheckpointLocked(trigger, YES);
        }
    };
    if (synchronousFlush) {
        // 仅在进程即将进入后台挂起、场景在多任务卡片被划掉断开、或即将终止时同步落盘，确保被 SIGKILL 前 100% 落入闪存；
        // 日常前台激活/拉出控制中心绝不在主线程同步等待磁盘原子写，彻底消除主线程 I/O 阻塞。
        dispatch_sync(DKSessionQueue(), work);
    } else {
        dispatch_async(DKSessionQueue(), work);
    }
}

void DKDebugSessionSetEnabled(BOOL enabled) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKDebugSessionSetEnabled(enabled); });
        return;
    }
    if (gMainMachThread == MACH_PORT_NULL) {
        gMainMachThread = mach_thread_self();
    }
    DKDiagnosticRecorderSetEnabled(enabled);
    UIApplicationState state = UIApplication.sharedApplication.applicationState;
    NSString *initialAppState = DKAppStateName(state);
    NSString *initialTopVC = DKDiagnosticLastKnownTopVC();

    dispatch_sync(DKSessionQueue(), ^{
        if (gSessionEnabled == enabled) return;
        gSessionEnabled = enabled;
        if (!enabled) {
            DKSetHeartbeat(NO);
            DKRecordSessionLifecycleTransitionLocked(@"recording_disabled", @"toggle_off", initialTopVC, initialAppState);
            return;
        }
        if (!gCurrentSession) {
            NSFileManager *files = NSFileManager.defaultManager;
            NSURL *support = [files URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
            gSessionDirectory = [support URLByAppendingPathComponent:@"DYe/DebugSession" isDirectory:YES];
            if (gSessionDirectory) {
                [files createDirectoryAtURL:gSessionDirectory withIntermediateDirectories:YES attributes:nil error:NULL];
            }

            id storedFreeze = DKReadSessionJSON(@"freeze-snapshots.json");
            gFreezeSnapshotsHistory = [storedFreeze isKindOfClass:NSArray.class] ? storedFreeze : @[];

            id storedPreservedDiag = DKReadSessionJSON(@"previous-sessions-diagnostics.json");
            NSMutableArray<NSDictionary *> *preservedList = [storedPreservedDiag isKindOfClass:NSArray.class]
                ? [storedPreservedDiag mutableCopy] : [NSMutableArray array];

            id savedCrashes = DKReadSessionJSON(@"crashes.json");
            NSArray *crashes = [savedCrashes isKindOfClass:NSArray.class] ? savedCrashes : @[];

            id stored = DKReadSessionJSON(@"sessions.json");
            NSDictionary *old = [stored isKindOfClass:NSDictionary.class] ? stored : @{};
            NSMutableArray *previous = [NSMutableArray array];
            NSDictionary *classifiedLast = nil;
            if ([old[@"current"] isKindOfClass:NSDictionary.class]) {
                NSMutableDictionary *last = [old[@"current"] mutableCopy];
                DKFinalizePreviousSessionRecord(last, crashes);
                classifiedLast = [last copy];
                [previous addObject:classifiedLast];
            }
            if ([old[@"previous"] isKindOfClass:NSArray.class]) {
                for (id entry in old[@"previous"]) {
                    if (previous.count == DKSessionHistoryLimit) break;
                    if ([entry isKindOfClass:NSDictionary.class]) [previous addObject:entry];
                }
            }
            gPreviousSessions = [previous copy];

            // 将上一轮被划掉后台 / 卡死强杀会话的实时诊断快照归档至持久历史列表，重开多次也不会被新会话冲掉！
            id liveLastDiag = DKReadSessionJSON(@"live-session-diagnostics.json");
            if ([liveLastDiag isKindOfClass:NSDictionary.class] && [liveLastDiag[@"sessionID"] length] > 0) {
                NSMutableDictionary *archived = [liveLastDiag mutableCopy];
                if (classifiedLast && [archived[@"sessionID"] isEqual:classifiedLast[@"sessionID"]]) {
                    archived[@"finalOutcome"] = classifiedLast[@"outcome"] ?: @"unknown";
                    archived[@"swipeKillLikely"] = classifiedLast[@"swipeKillLikely"] ?: @NO;
                    archived[@"freezeUnrecoveredAtExit"] = classifiedLast[@"freezeUnrecoveredAtExit"] ?: @NO;
                    if (classifiedLast[@"lastStallDelayMs"]) {
                        archived[@"lastStallDelayMs"] = classifiedLast[@"lastStallDelayMs"];
                    }
                    if (classifiedLast[@"lifecycleTrail"]) {
                        archived[@"lifecycleTrail"] = classifiedLast[@"lifecycleTrail"];
                    }
                }
                [preservedList insertObject:[archived copy] atIndex:0];
                while (preservedList.count > DKPreservedDiagnosticsHistoryLimit) {
                    [preservedList removeLastObject];
                }
                DKWriteSessionJSON(@"previous-sessions-diagnostics.json", preservedList);
            }
            gPreservedPreviousDiagnostics = [preservedList copy];

            gCurrentSession = @{
                @"sessionID": NSUUID.UUID.UUIDString,
                @"pid": @(getpid()),
                @"pluginVersion": DK_VERSION,
                @"appVersion": [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"",
                @"startedAt": @(NSDate.date.timeIntervalSince1970),
                @"lifecycleTrail": @[],
            };
        }
        NSString *initPhase = (state == UIApplicationStateActive) ? @"foreground"
            : ((state == UIApplicationStateBackground) ? @"background" : @"starting");
        DKRecordSessionLifecycleTransitionLocked(initPhase, @"session_start", initialTopVC, initialAppState);
        DKPersistLiveDiagnosticsCheckpointLocked(@"session_start", YES);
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
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        [nc addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n) {
            DKHandleLifecycleNotificationOnMain(@"foreground", @"UIApplicationWillEnterForeground", NO, NO, NO);
        }];
        [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n) {
            DKHandleLifecycleNotificationOnMain(@"foreground", @"UIApplicationDidBecomeActive", YES, NO, NO);
        }];
        [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n) {
            // 用户上滑调出多任务切换器准备划掉后台时必然最先触发 WillResignActive：立即停止看门狗误报并异步刷盘当前现场。
            DKHandleLifecycleNotificationOnMain(@"inactive", @"UIApplicationWillResignActive(AppSwitcherOrInterrupt)", NO, YES, NO);
        }];
        [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n) {
            // 进入后台挂起前同步落盘，确保后台被用户划掉或被系统回收时保留完整日志与轨迹。
            DKHandleLifecycleNotificationOnMain(@"background", @"UIApplicationDidEnterBackground", NO, YES, YES);
        }];
        [nc addObserverForName:UIApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n) {
            // 用户在多任务卡片划掉应用时触发：同步落盘明确标记 terminated (swiped_away_from_app_switcher)。
            DKHandleLifecycleNotificationOnMain(@"terminated", @"UIApplicationWillTerminate(SwipedFromAppSwitcher)", NO, YES, YES);
        }];
        [nc addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n) {
            NSString *curPhase = (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) ? @"foreground" : @"background";
            DKHandleLifecycleNotificationOnMain(curPhase, @"UIApplicationDidReceiveMemoryWarning",
                                                UIApplication.sharedApplication.applicationState == UIApplicationStateActive,
                                                YES, NO);
        }];
        if (@available(iOS 13.0, *)) {
            [nc addObserverForName:UISceneWillDeactivateNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n) {
                DKHandleLifecycleNotificationOnMain(@"inactive", @"UISceneWillDeactivate", NO, YES, NO);
            }];
            [nc addObserverForName:UISceneDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n) {
                DKHandleLifecycleNotificationOnMain(@"background", @"UISceneDidEnterBackground", NO, YES, NO);
            }];
            [nc addObserverForName:UISceneDidDisconnectNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n) {
                // iOS 13–27 多场景下用户在后台切换器划掉卡片会触发 SceneDidDisconnect：同步落盘记录划掉后台！
                DKHandleLifecycleNotificationOnMain(@"scene_disconnected", @"UISceneDidDisconnect(SwipedFromAppSwitcher)", NO, YES, YES);
            }];
        }
    });
}

NSDictionary *DKDebugSessionSnapshot(void) {
    __block NSDictionary *result;
    dispatch_sync(DKSessionQueue(), ^{
        id saved = DKReadSessionJSON(@"crashes.json");
        result = @{
            @"schemaVersion": @"dykiller.debug-session.v2",
            @"journalStatus": !gSessionEnabled ? @"disabled" : (gSessionSaved ? @"recording" : @"write_failed"),
            @"currentSession": gCurrentSession ?: @{},
            @"previousSessions": gPreviousSessions ?: @[],
            @"preservedFreezeSnapshotCount": @(gFreezeSnapshotsHistory.count),
            @"preservedPreviousDiagnosticsCount": @(gPreservedPreviousDiagnostics.count),
            @"metricKitCrashes": [saved isKindOfClass:NSArray.class] ? saved : @[],
        };
    });
    return result;
}

NSDictionary *DKDebugPreviousSessionDiagnosticsSnapshot(void) {
    __block NSDictionary *result;
    dispatch_sync(DKSessionQueue(), ^{
        result = @{
            @"schemaVersion": @"dykiller.previous-session-diagnostics.v1",
            @"retainedSessions": @(gPreservedPreviousDiagnostics.count),
            @"sessions": gPreservedPreviousDiagnostics ?: @[],
        };
    });
    return result;
}

NSArray<NSDictionary *> *DKDebugFreezeSnapshotsHistory(void) {
    __block NSArray<NSDictionary *> *result;
    dispatch_sync(DKSessionQueue(), ^{
        result = [gFreezeSnapshotsHistory copy] ?: @[];
    });
    return result;
}
