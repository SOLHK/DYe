//
//  DKTopBarSettings.xm
//  功能：顶栏入口 —— 设置项注册：左侧栏入口、滑动展开屏蔽、搜索图标、顶栏透明度。
//

#import "DouyinHeaders.h"
#import "DKDoubleColumnFeed.h"
#import "DKInstagramStyle.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKTopBarAlpha.h"
#import "DKTopBarEntrance.h"
#import "DKTopBarGlass.h"
#import "DKTopBarMotionController.h"

static AWESettingItemModel *DKTopBarGlassSizeItem(NSString *key, NSString *title, NSString *message, NSString *info) {
    AWESettingItemModel *item = DKMakeAdjustSlider(key, title, message, ^(__unused NSInteger value) {
        DKTopBarGlassRefresh();
    });
    return DKSettingsWithInfo(item, info);
}

%ctor {
    DKSettingsRegister(DKKeyTopBarGlass, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeGlassChoiceWithMatte(
            DKKeyTopBarGlass, DKKeyTopBarGlassClear, DKKeyTopBarGlassMatte, DKKeyTopBarGlassPinkMist, @"顶栏外观", ^{
                DKTopBarGlassRefresh();
                DKDoubleColumnImmersionSetNeedsUpdate();
            });
        return DKSettingsWithInfo(item,
            @"首页顶栏的左侧栏与搜索入口改为圆形按钮，频道放进一条长胶囊：左右滑动浏览频道，点按切换；"
            @"按住选中的频道可拖动选择，松手切换；按住其它频道仍打开抖音的频道排序。"
            @"可选模糊玻璃、清透玻璃、视频同款「柔性粉雾」（非液态/非模糊玻璃，#F5F2F6 哑光雾白并自动适配深色文字图标），"
            @"以及「粉雾玻璃」（透明液态玻璃 + 视频同款樱粉微光与珍珠粉雾底色）。");
    });
    DKSettingsRegister(DKKeyTopBarSelectedStyle, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyTopBarSelectedStyle, @"顶栏选中色",
                                                 @[ @"默认", @"柔粉微光" ]);
        DKSettingsOnChange(item, ^{ DKTopBarGlassRefresh(); });
        return DKSettingsWithInfo(item,
            @"切换顶栏频道选中块颜色：「柔粉微光」完全还原视频同款左上角樱粉柔光渐隐至珍珠雾灰胶囊及细微光边；"
            @"模糊玻璃、清透玻璃、柔性粉雾与粉雾玻璃下均生效。需开启顶栏外观。");
    });
    DKSettingsRegister(DKKeyTopBarGlassHeight, ^AWESettingItemModel *{
        return DKTopBarGlassSizeItem(DKKeyTopBarGlassHeight, @"按钮高度", @"100% 为默认高度。",
            @"同时调整两个圆形按钮与频道胶囊的高度，按钮图标随之缩放。放大后超出顶栏的部分不接收点击。"
            @"需开启「顶栏液态玻璃」。");
    });
    DKSettingsRegister(DKKeyTopBarGlassLength, ^AWESettingItemModel *{
        return DKTopBarGlassSizeItem(DKKeyTopBarGlassLength, @"胶囊长度", @"100% 为默认长度。",
            @"在贴合频道内容的基础上缩短胶囊，放不下的频道可在胶囊内滑动查看；胶囊最长贴合全部频道。"
            @"需开启「顶栏液态玻璃」。");
    });
    DKSettingsRegister(DKKeyTopBarGlassCollapse, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyTopBarGlassCollapse, @"动态收缩顶栏",
                                                 @[ @"关闭", @"跟随底栏", @"tiktok交互", @"Siriai交互" ]);
        DKSettingsOnChange(item, ^{
            DKTopBarMotionRefresh();
            DKTopBarGlassRefresh();
            DKTopBarEntranceRefresh();
        });
        return DKSettingsWithInfo(item,
            @"为顶栏「左圆钮 + 中间频道胶囊 + 右圆钮」启用三体对称液态收缩物理引擎："
            @"「跟随底栏」自动同步底栏的 tiktok交互 或 Siriai交互；也可独立选择「tiktok交互」或「Siriai交互」，"
            @"与底栏自由混搭（例如顶栏 Siriai交互 + 底栏 tiktok交互），不依赖开启底栏；最小化时左右横拉或微横拉可平滑展开。"
            @"需开启「顶栏外观」，仅 iPhone 可用。");
    });
    DKSettingsRegister(DKKeyTopBarSiriaiHideLine, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyTopBarSiriaiHideLine, @"收缩后隐藏顶栏短线",
            @"顶栏 Siriai交互 收缩为顶部细条后，停留片刻自动淡隐，下拉视频流或点按顶部细条位置随时恢复。");
        DKSettingsOnChange(item, ^{
            DKTopBarMotionRefresh();
        });
        return item;
    });

    // 下标与 DKTopBarEntrance.xm 的显示模式一致：0 显示 / 1 隐藏 / 2 移除。
    NSArray<NSString *> *modes = @[ @"显示", @"隐藏", @"移除" ];
    DKSettingsRegister(DKKeyTopBarSideBarMode, ^AWESettingItemModel *{
        return DKSettingsWithInfo(DKMakeChoice(DKKeyTopBarSideBarMode, @"左侧栏入口", modes),
            @"首页顶栏左上角的侧边栏入口（≡）。隐藏：图标不显示，原位置仍可点击打开侧边栏；移除：不显示，点击也无反应。");
    });
    DKSettingsRegister(DKKeyBlockSideBarSwipe, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyBlockSideBarSwipe, @"屏蔽滑动展开左侧栏", @"在最左侧频道右滑不再拉出左侧栏");
    });
    DKSettingsRegister(DKKeyTopBarSearchMode, ^AWESettingItemModel *{
        return DKSettingsWithInfo(DKMakeChoice(DKKeyTopBarSearchMode, @"搜索图标", modes),
            @"首页顶栏右上角的搜索图标，打开评论区时右上角的搜索图标一并生效。隐藏：不显示，仍可点击进入搜索；移除：不显示，点击也无反应。");
    });
    DKSettingsRegister(DKKeyTopBarAlpha, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeRangeSlider(DKKeyTopBarAlpha, @"顶栏透明度",
                                                      @"透明度：0% 完全透明，100% 保持抖音原样。",
                                                      0, 100, 100, ^(__unused NSInteger value) {
            DKTopBarAlphaRefresh();
        });
        return DKSettingsWithInfo(item,
            @"同时调整首页顶栏左侧栏入口、全部频道与搜索图标的透明度；打开评论区时右上角的搜索图标一并生效。"
            @"透明后仍可点击。");
    });
    DKSettingsRegister(DKKeyTopBarHideUntilPaused, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyTopBarHideUntilPaused, @"默认隐藏顶部按钮（暂停时显示）",
            @"开启后视频播放期间默认隐藏顶部按钮与导航栏，仅点击暂停视频时自动显现，继续播放或切换视频后再次隐藏（原生模式、液态玻璃与 Instagram风均生效）。");
        DKSettingsOnChange(item, ^{
            DKTopBarPauseVisibilityRefresh();
            DKInstagramStyleRefresh();
            DKTopBarEntranceRefresh();
        });
        return item;
    });
}
