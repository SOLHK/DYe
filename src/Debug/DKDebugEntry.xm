// 注册设备本地调试开关。窗口观察由调试工具按需装卸。
#import "DKDebugInspector.h"
#import "DKAudioProbe.h"
#import "DKKeys.h"
#import "DKSettings.h"

%ctor {
    DKAudioProbeInstallIfEnabled(YES);
    DKSettingsRegister(DKKeyDebugInspectorEnabled, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyDebugInspectorEnabled, @"调试工具",
            @"开启后用浮动扳手导出当前页面的日志 ZIP。");
        return DKSettingsWithoutBackup(DKSettingsOnChange(item, ^{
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
