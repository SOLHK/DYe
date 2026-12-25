// 注册设备本地日志记录与导出入口。关闭日志记录后完全停止后台记录与探针，不再显示悬浮扳手。
#import "DKDebugInspector.h"
#import "DKDebugSession.h"
#import "DKAudioProbe.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"

%ctor {
    DKAudioProbeInstallIfEnabled(YES);
    if (DKPrefBool(DKKeyDebugInspectorEnabled)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            DKDebugSessionSetEnabled(DKPrefBool(DKKeyDebugInspectorEnabled));
        });
    }
    DKSettingsRegister(DKKeyDebugInspectorEnabled, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyDebugInspectorEnabled, @"日志记录",
            @"开启后在后台记录会话、卡顿、崩溃、评论与私信诊断日志，并可在下方统一导出；关闭后完全停止记录日志，不再显示悬浮扳手。");
        return DKSettingsWithoutBackup(DKSettingsOnChange(item, ^{
            DKDebugSessionSetEnabled(DKPrefBool(DKKeyDebugInspectorEnabled));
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
            @"统一在 Dye 设置内导出完整诊断日志 ZIP、私信诊断或音频专项 ZIP。"));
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
