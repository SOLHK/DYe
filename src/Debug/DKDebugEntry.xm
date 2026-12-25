// 注册设备本地日志记录与导出入口。关闭日志记录后完全停止后台记录与探针，不再显示悬浮扳手。
#import "DKDebugInspector.h"
#import "DKDebugSession.h"
#import "DKDiagnosticRecorder.h"
#import "DKAudioProbe.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"

%ctor {
    DKAudioProbeInstallIfEnabled(YES);
    if (DKPrefBool(DKKeyDebugInspectorEnabled)) {
        DKDiagnosticRecorderSetEnabled(YES);
        dispatch_async(dispatch_get_main_queue(), ^{
            DKDebugSessionSetEnabled(DKPrefBool(DKKeyDebugInspectorEnabled));
        });
    }
    DKSettingsRegister(DKKeyDebugInspectorEnabled, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyDebugInspectorEnabled, @"日志记录",
            @"开启后完整记录网络请求、交互动画、120Hz 逐帧轨迹、多级掉帧与卡顿、视频播放、HDR 余量、控件快照、会话崩溃与评论/私信诊断，不做体积裁剪；关闭后完全停止记录。");
        return DKSettingsWithoutBackup(DKSettingsOnChange(item, ^{
            BOOL enabled = DKPrefBool(DKKeyDebugInspectorEnabled);
            DKDiagnosticRecorderSetEnabled(enabled);
            DKDebugSessionSetEnabled(enabled);
            DKAudioProbePreferenceDidChange();
            DKDebugInspectorRefreshOverlay();
            DKSettingsReloadCurrentPage();
        }));
    });
    DKSettingsRegister(DKKeyDebugExportLog, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeAction(DKKeyDebugExportLog, @"导出诊断日志", @"ZIP",
            ^(__unused AWESettingItemModel *model, UIViewController *presenter) {
            DKDebugInspectorPresentExportMenu(presenter, presenter.view);
        });
        return DKSettingsWithoutBackup(DKSettingsWithInfo(item,
            @"导出无截断完整诊断 ZIP（含网络、交互动画、逐帧轨迹、卡顿、视频、HDR、控件与界面树）、私信诊断或音频专项 ZIP。"));
    });
    DKSettingsRegister(DKKeyDebugAudioProbeEnabled, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyDebugAudioProbeEnabled, @"音频专项诊断",
            @"仅在需要导出音频专项 ZIP 时开启，需同时开启「日志记录」并重启抖音，再从上方「导出诊断日志」导出。");
        return DKSettingsWithoutBackup(DKSettingsOnChange(item, ^{
            DKAudioProbePreferenceDidChange();
        }));
    });
    DKDebugInspectorRefreshOverlay();
}
