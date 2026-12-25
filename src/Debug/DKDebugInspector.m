#import "DKIMServiceProbe.h"
//
//  DKDebugInspector.m
//  DYKiller
//
//  统一在 Dye 设置内触发的诊断日志导出入口（已移除悬浮扳手窗口）：
//  复用 DKDebugCapture / DKDebugExport 生成完整诊断包、私信服务诊断或音频专项包。
//

#import "DKDebugInspector.h"
#import "DKCommentResponseProbe.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DKDebugCapture.h"
#import "DKDebugExport.h"
#import "DKDiagnosticRecorder.h"
#import "DKAudioProbe.h"
#import "DKAudioRuntime.h"
#import "DKTabBarProbe.h"

static BOOL DKDebugRefreshQueued;
static BOOL DKDebugExportBusy;

#pragma mark - UI 工具

static UIViewController *DKResolvePresenter(UIViewController *presenter) {
    if (presenter && presenter.viewIfLoaded.window) return presenter;
    return DKDebugTopPresenter(DKDebugTargetWindow());
}

static void DKConfigurePopover(UIViewController *controller, UIViewController *presenter, UIView *sourceView) {
    if (!controller.popoverPresentationController) return;
    UIView *anchor = (sourceView && sourceView.window) ? sourceView : presenter.view;
    controller.popoverPresentationController.sourceView = anchor;
    controller.popoverPresentationController.sourceRect = anchor
        ? CGRectMake(CGRectGetMidX(anchor.bounds), CGRectGetMidY(anchor.bounds), 1.0, 1.0)
        : CGRectZero;
}

static void DKPresentError(UIViewController *presenter, NSString *message) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *host = DKResolvePresenter(presenter);
        if (!host) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"导出失败"
                                                                       message:message ?: @"未知错误"
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleCancel handler:nil]];
        DKSettingsApplyAppearance(alert, host);
        [host presentViewController:alert animated:YES completion:nil];
    });
}

// 把 underlying 与保留下来的工作目录一并展开：只显示顶层描述的话，
// ZIP 的 -3/-4/-5 三种失败在界面上长得一模一样，等于没有诊断。
static NSString *DKExportErrorMessage(NSError *error, NSString *fallback) {
    if (!error) return fallback;
    NSMutableString *message = [NSMutableString stringWithString:error.localizedDescription ?: fallback];
    NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
    if (underlying) {
        [message appendFormat:@"\n\n[%@ %ld] %@", underlying.domain ?: @"",
         (long)underlying.code, underlying.localizedDescription ?: @""];
    }
    NSString *workingDirectory = error.userInfo[DKDebugExportWorkingDirectoryKey];
    if (workingDirectory.length) {
        [message appendFormat:@"\n\n工作目录已保留:\n%@", workingDirectory];
    }
    return message;
}

static void DKShareExport(DKDebugExportResult *result, UIViewController *presenter, UIView *sourceView) {
    if (!result.zipURL) {
        DKDebugCleanupExport(result);
        DKPresentError(presenter, @"ZIP 文件不存在");
        return;
    }
    UIViewController *host = DKResolvePresenter(presenter);
    if (!host) {
        DKDebugCleanupExport(result);
        return;
    }
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[result.zipURL]
                                                                          applicationActivities:nil];
    DKConfigurePopover(activity, host, sourceView);
    activity.completionWithItemsHandler = ^(__unused UIActivityType activityType,
                                            __unused BOOL completed,
                                            __unused NSArray *returnedItems,
                                            __unused NSError *activityError) {
        DKDebugCleanupExport(result);
    };
    [host presentViewController:activity animated:YES completion:nil];
}

static void DKSetProgress(UIAlertController *alert, NSString *text) {
    dispatch_async(dispatch_get_main_queue(), ^{
        alert.message = text ?: @"处理中...";
    });
}

static BOOL DKPrivateFlamePanelVisible(void) {
    UIViewController *vc = DKDebugTargetWindow().rootViewController;
    for (; vc; vc = vc.presentedViewController) {
        UIViewController *top = [vc isKindOfClass:UINavigationController.class]
            ? [(UINavigationController *)vc topViewController] : vc;
        if ([top isKindOfClass:NSClassFromString(@"DKFlamePanel")]) return YES;
    }
    return NO;
}

static NSDictionary *DKAudioStampedMediaSnapshot(double plannedSecond) {
    double started = DKAudioProbeCurrentCaptureSecond();
    NSMutableDictionary *snapshot = [DKAudioRuntimeMediaSnapshot() mutableCopy];
    snapshot[@"plannedSecond"] = @(plannedSecond);
    snapshot[@"actualStartSecond"] = @(started);
    snapshot[@"actualEndSecond"] = @(DKAudioProbeCurrentCaptureSecond());
    // 抖音的静音若是压系统输出音量，三个时刻的读数放在一起就能看出来。
    snapshot[@"outputVolume"] = DKAudioProbeSessionSnapshot()[@"outputVolume"] ?: @(-1);
    return snapshot;
}

#pragma mark - 导出流程

#if DK_ENABLE_DIAGNOSTICS
static void DKExportIMService(UIViewController *presenter, UIView *sourceView) {
    UIViewController *host = DKResolvePresenter(presenter);
    if (!host) return;
    NSData *data = [NSJSONSerialization dataWithJSONObject:DKIMServiceSnapshot()
                                                   options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                                     error:nil];
    NSURL *dir = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString
                                                                                 isDirectory:YES];
    NSURL *file = [dir URLByAppendingPathComponent:@"im-service.json"];
    if (!data
        || ![NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil]
        || ![data writeToURL:file atomically:YES]) {
        DKPresentError(host, @"无法生成私信服务诊断");
        return;
    }
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[file]
                                                                        applicationActivities:nil];
    DKConfigurePopover(share, host, sourceView);
    share.completionWithItemsHandler = ^(__unused UIActivityType type,
                                         __unused BOOL completed,
                                         __unused NSArray *items,
                                         __unused NSError *error) {
        [NSFileManager.defaultManager removeItemAtURL:dir error:nil];
    };
    [host presentViewController:share animated:YES completion:nil];
}
#endif

static void DKStartPageExport(UIViewController *presenter, UIView *sourceView) {
    UIViewController *host = DKResolvePresenter(presenter);
    if (!host) return;
    if (DKDebugExportBusy) {
        DKPresentError(host, @"已有调试采集或导出正在进行");
        return;
    }
    UIWindow *targetWindow = host.viewIfLoaded.window ?: DKDebugTargetWindow();
    if (!targetWindow) {
        DKPresentError(host, @"没有找到可导出的 App 窗口");
        return;
    }

    DKDebugExportBusy = YES;
    UIAlertController *progressAlert = [UIAlertController alertControllerWithTitle:@"导出诊断日志"
                                                                           message:@"正在采集完整现场..."
                                                                    preferredStyle:UIAlertControllerStyleAlert];
    DKSettingsApplyAppearance(progressAlert, host);
    __weak UIViewController *weakHost = host;
    __weak UIView *weakSource = sourceView;
    __weak UIWindow *weakWindow = targetWindow;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = weakWindow ?: DKDebugTargetWindow();
        if (!win) {
            DKDebugExportBusy = NO;
            DKPresentError(weakHost, @"没有找到可导出的 App 窗口");
            return;
        }
        DKDebugExportContext *context = nil;
        @autoreleasepool {
            context = DKDebugCaptureContext(win, CGPointZero, nil);
            context.probeText = DKTabBarProbeReport() ?: @"";
            context.controlsJSON = DKDiagnosticControlsSnapshot(win);
            context.videoCurrentJSON = DKDiagnosticVideoCurrentSnapshot(win);
            context.hdrJSON = DKHDRDiagnosticSnapshot();
        }
        UIViewController *presentHost = DKResolvePresenter(weakHost);
        if (!presentHost) {
            DKDebugExportBusy = NO;
            return;
        }
        progressAlert.message = @"正在无损打包完整诊断 ZIP...";
        [presentHost presentViewController:progressAlert animated:YES completion:^{
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                NSError *exportError = nil;
                DKDebugExportResult *result = nil;
                @autoreleasepool {
                    result = DKDebugCreateExport(context, DKDebugExportModePage, ^(NSString *text) {
                        DKSetProgress(progressAlert, text);
                    }, &exportError);
                }
                dispatch_async(dispatch_get_main_queue(), ^{
                    DKDebugExportBusy = NO;
                    UIViewController *strongHost = weakHost;
                    UIView *strongSource = weakSource;
                    void (^finish)(void) = ^{
                        if (!strongHost || !strongHost.viewIfLoaded.window) {
                            if (result) DKDebugCleanupExport(result);
                            return;
                        }
                        if (result) DKShareExport(result, strongHost, strongSource);
                        else DKPresentError(strongHost, DKExportErrorMessage(exportError, @"没有生成 ZIP 文件"));
                    };
                    if (progressAlert.presentingViewController) {
                        [progressAlert dismissViewControllerAnimated:YES completion:finish];
                    } else {
                        finish();
                    }
                });
            });
        }];
    });
}

static void DKStartAudioExport(UIViewController *presenter, UIView *sourceView, NSString *declaredState) {
    UIViewController *host = DKResolvePresenter(presenter);
    if (!host) return;
    if (DKDebugExportBusy || DKAudioProbeIsCaptureActive()) {
        DKPresentError(host, @"已有调试采集或导出正在进行");
        return;
    }
    UIWindow *targetWindow = host.viewIfLoaded.window ?: DKDebugTargetWindow();
    if (!targetWindow) {
        DKPresentError(host, @"没有找到可导出的 App 窗口");
        return;
    }
    if (!DKAudioProbeStartCapture(declaredState)) {
        DKPresentError(host, @"音频探针未就绪，无法开始五秒采样");
        return;
    }

    DKDebugExportBusy = YES;
    NSMutableArray<NSDictionary *> *snapshots = [NSMutableArray arrayWithCapacity:3];
    [snapshots addObject:DKAudioStampedMediaSnapshot(0)];

    UIAlertController *progressAlert = [UIAlertController alertControllerWithTitle:@"Dye 音频探针"
                                                                           message:@"0/5 秒：稳定期，请保持当前播放状态"
                                                                    preferredStyle:UIAlertControllerStyleAlert];
    DKSettingsApplyAppearance(progressAlert, host);
    __weak UIViewController *weakHost = host;
    __weak UIView *weakSource = sourceView;
    [host presentViewController:progressAlert animated:YES completion:nil];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DKSetProgress(progressAlert, @"1/5 秒：正在记录三秒 PCM 与后端事件");
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [snapshots addObject:DKAudioStampedMediaSnapshot(2.5)];
        DKSetProgress(progressAlert, @"2.5/5 秒：PCM 记录中，请保持当前状态");
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DKSetProgress(progressAlert, @"4/5 秒：收尾期，请继续保持当前状态");
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DKAudioProbeStopCapture();
        [snapshots addObject:DKAudioStampedMediaSnapshot(5)];
        DKSetProgress(progressAlert, @"采样完成：冻结底栏几何与截图...");

        NSDictionary *glassTarget = DKAudioRuntimeGlassTarget();
        if (DKPrivateFlamePanelVisible()) {
            DKDebugExportBusy = NO;
            [progressAlert dismissViewControllerAnimated:YES completion:nil];
            return;
        }
        UIViewController *strongHost = weakHost;
        UIView *strongSource = weakSource;
        UIWindow *win = strongHost.viewIfLoaded.window ?: targetWindow;
        DKDebugExportContext *context = DKDebugCaptureMetadataContext(win);
        context.presenter = strongHost;
        context.sourceView = strongSource;
        context.probeText = DKTabBarProbeReport() ?: @"";

        NSArray *frozenSnapshots = [snapshots copy];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            DKSetProgress(progressAlert, @"计算 RMS、频谱并生成 WAV...");
            context.audioCapture = DKAudioProbeBuildCapture(frozenSnapshots, glassTarget);
            if (!context.audioCapture) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    DKDebugExportBusy = NO;
                    void (^onFail)(void) = ^{
                        DKPresentError(weakHost, @"音频采集结果生成失败");
                    };
                    if (progressAlert.presentingViewController) {
                        [progressAlert dismissViewControllerAnimated:YES completion:onFail];
                    } else {
                        onFail();
                    }
                });
                return;
            }

            NSError *exportError = nil;
            DKDebugExportResult *result = DKDebugCreateExport(context, DKDebugExportModeAudio, ^(NSString *text) {
                DKSetProgress(progressAlert, text);
            }, &exportError);
            dispatch_async(dispatch_get_main_queue(), ^{
                DKDebugExportBusy = NO;
                void (^finish)(void) = ^{
                    UIViewController *finalHost = weakHost;
                    if (!finalHost || !finalHost.viewIfLoaded.window) {
                        if (result) DKDebugCleanupExport(result);
                        return;
                    }
                    if (result) DKShareExport(result, finalHost, weakSource);
                    else DKPresentError(finalHost, DKExportErrorMessage(exportError, @"没有生成音频专项 ZIP 文件"));
                };
                if (progressAlert.presentingViewController) {
                    [progressAlert dismissViewControllerAnimated:YES completion:finish];
                } else {
                    finish();
                }
            });
        });
    });
}

static void DKShowAudioStateMenu(UIViewController *presenter, UIView *sourceView) {
    UIViewController *host = DKResolvePresenter(presenter);
    if (!host) return;
    if (DKDebugExportBusy || DKAudioProbeIsCaptureActive()) {
        DKPresentError(host, @"已有调试采集或导出正在进行");
        return;
    }
    if (!DKAudioProbeHasLaunchCoverage()) {
        DKPresentError(host, @"本进程没有启动期音频覆盖。请开启“日志记录”和“音频专项诊断”，彻底退出并重新启动抖音后再导出。");
        return;
    }

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"音频专项导出"
                                                                   message:@"选择采样期间保持不变的当前状态"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [alert addAction:[UIAlertAction actionWithTitle:@"播放中"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        DKStartAudioExport(host, sourceView, @"playing");
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"已暂停"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        DKStartAudioExport(host, sourceView, @"paused");
    }]];
    // 与「播放中」那份对照，才能判定可视化要不要额外的静音闸门。
    [alert addAction:[UIAlertAction actionWithTitle:@"静音播放中"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        DKStartAudioExport(host, sourceView, @"muted-playing");
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    DKConfigurePopover(alert, host, sourceView);
    DKSettingsApplyAppearance(alert, host);
    [host presentViewController:alert animated:YES completion:nil];
}

#pragma mark - 对外入口

void DKDebugInspectorUpdateWrench(void) {
    // 已移除悬浮扳手窗口，保留兼容空实现供外部调用。
}

void DKDebugInspectorRefreshOverlay(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKDebugInspectorRefreshOverlay(); });
        return;
    }
    if (DKDebugRefreshQueued) return;
    DKDebugRefreshQueued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        DKDebugRefreshQueued = NO;
#if DK_ENABLE_DIAGNOSTICS
        BOOL enabled = DKPrefBool(DKKeyDebugInspectorEnabled);
        DKCommentProbeSetEnabled(enabled);
        DKIMProbeSetEnabled(enabled);
#endif
    });
}

void DKDebugInspectorPresentExportMenu(UIViewController *presenter, UIView *sourceView) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            DKDebugInspectorPresentExportMenu(presenter, sourceView);
        });
        return;
    }
    UIViewController *host = DKResolvePresenter(presenter);
    if (!host) return;
    if (!DKPrefBool(DKKeyDebugInspectorEnabled)) {
        DKPresentError(host, @"请先开启「日志记录」开关后再导出诊断日志。");
        return;
    }

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"导出诊断日志"
                                                                   message:@"仅使用无损 ZIP DEFLATE 压缩，完整保留网络、交互动画、120Hz 逐帧轨迹、多级卡顿、视频、HDR、控件快照、会话崩溃与界面树，不做体积裁剪"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    if (!DKPrivateFlamePanelVisible()) {
        [alert addAction:[UIAlertAction actionWithTitle:@"导出完整诊断日志 ZIP"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *action) {
            DKStartPageExport(host, sourceView);
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"导出音频专项 ZIP"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *action) {
            DKShowAudioStateMenu(host, sourceView);
        }]];
    }
#if DK_ENABLE_DIAGNOSTICS
    [alert addAction:[UIAlertAction actionWithTitle:@"导出私信服务诊断"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        DKExportIMService(host, sourceView);
    }]];
#endif
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    DKConfigurePopover(alert, host, sourceView);
    DKSettingsApplyAppearance(alert, host);
    [host presentViewController:alert animated:YES completion:nil];
}
