// 注册设备本地调试开关。窗口观察由调试工具按需装卸。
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
        AWESettingItemModel *item = DKMakeSwitch(DKKeyDebugInspectorEnabled, @"调试工具",
            @"开启后用浮动扳手导出页面和最近会话的诊断 ZIP。");
        return DKSettingsWithoutBackup(DKSettingsOnChange(item, ^{
            DKDebugSessionSetEnabled(DKPrefBool(DKKeyDebugInspectorEnabled));
            DKAudioProbePreferenceDidChange();
            DKDebugInspectorRefreshOverlay();
        }));
    });
    DKSettingsRegister(DKKeyDebugAudioProbeEnabled, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyDebugAudioProbeEnabled, @"音频专项诊断",
            @"仅在需要导出音频专项 ZIP 时开启，同时开启调试工具并重启抖音。");
        return DKSettingsWithoutBackup(DKSettingsOnChange(item, ^{
            DKAudioProbePreferenceDidChange();
        }));
    });
    DKDebugInspectorRefreshOverlay();
}
