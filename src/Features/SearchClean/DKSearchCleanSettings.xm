// 搜索页精简与搜索顶栏液态玻璃设置项。
#import "DKSearchClean.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"

%ctor {
    // 老版两个不同入口同名。未单独设置搜索页时沿用双列页的选择，显式选择始终优先。
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults registerDefaults:@{DKKeySearchRemoveAIButton: @([defaults boolForKey:DKKeyDoubleColumnRemoveCopilot])}];
    DKSettingsRegister(DKKeySearchRemoveHistory, ^{
        return DKSettingsNeedsRestart(DKMakeSwitch(DKKeySearchRemoveHistory, @"移除历史搜索区域",
            @"移除搜索页的历史记录区域，保留已存储的搜索历史。重启抖音后生效。"));
    });

    DKSettingsRegister(DKKeySearchRemoveGuess, ^{
        return DKSettingsNeedsRestart(DKMakeSwitch(DKKeySearchRemoveGuess, @"移除猜你想搜区域",
            @"移除搜索页的「猜你想搜」区域及其占位。重启抖音后生效。"));
    });
    DKSettingsRegister(DKKeySearchRemoveAllRanks, ^{
        return DKSettingsNeedsRestart(DKMakeSwitch(DKKeySearchRemoveAllRanks, @"移除全部榜单",
            @"移除搜索页整块榜单区域，包括全部榜单标签、榜单内容与查看完整榜单按钮。开启时「移除查看完整榜单按钮」灰显，原选择保留。重启抖音后生效。"));
    });
    DKSettingsRegister(DKKeySearchRemoveRankFooter, ^{
        return DKSettingsNeedsRestart(DKMakeSwitch(DKKeySearchRemoveRankFooter, @"移除查看完整榜单按钮",
            @"统一移除搜索页各榜单底部的「查看完整…」按钮并阻止点击。重启抖音后生效。"));
    });
    DKSettingsRegister(DKKeySearchRemoveVoice, ^{
        return DKSettingsNeedsRestart(DKMakeSwitch(DKKeySearchRemoveVoice, @"移除语音输入",
            @"移除搜索页右下角的语音入口，以及展开键盘后居中放大的语音入口。重启抖音后生效。"));
    });
    DKSettingsRegister(DKKeySearchRemoveAIButton, ^{
        AWESettingItemModel *item = DKMakeInvertedSwitch(DKKeySearchRemoveAIButton, @"显示搜索 AI 追问按钮",
            @"关闭后隐藏右下角「继续追问」、悬浮圆钮和输入条，保留搜索结果中的 AI 内容。");
        return DKSettingsOnChange(item, ^{ DKSearchMultiRoundAIRefresh(); });
    });
    DKSettingsRegister(DKKeySearchCameraMode, ^{
        AWESettingItemModel *item = DKMakeChoice(DKKeySearchCameraMode, @"相机入口", @[ @"显示", @"隐藏", @"移除" ]);
        return DKSettingsNeedsRestart(DKSettingsWithInfo(item,
            @"搜索框右侧的相机 / 扫一扫入口。显示：保持抖音原样；隐藏：图标不可见，保留位置与点击；移除：不显示、不可点击，按原生布局收拢。重启抖音后生效。"));
    });
    DKSettingsRegister(DKKeySearchBarGlassStyle, ^{
        AWESettingItemModel *item = DKMakeChoice(DKKeySearchBarGlassStyle, @"搜索返回键与搜索框材质",
                                                 @[ @"原生", @"液态玻璃", @"模糊玻璃" ]);
        DKSettingsOnChange(item, ^{ DKSearchTopBarGlassRefresh(); });
        return DKSettingsWithInfo(item,
            @"将搜索页左上角返回按钮（<）与顶部搜索框胶囊切换为 iOS 26+ 清透折射「液态玻璃」或磨砂「模糊玻璃」，切回「原生」即时无损恢复。");
    });
}
