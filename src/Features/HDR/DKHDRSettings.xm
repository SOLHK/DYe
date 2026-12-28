#import "DKHDRControls.h"
#import "DKKeys.h"
#import "DKSettings.h"

%ctor {
    // 两个新选项各自继承旧开关，之后独立保存。
    NSNumber *dockDefault = [NSUserDefaults.standardUserDefaults objectForKey:@"DYKillerHDRDock"] ?: @YES;
    [NSUserDefaults.standardUserDefaults registerDefaults:@{
        DKKeyHDRMaster: @NO,
        DKKeyHDRActions: @YES,
        DKKeyHDRCounts: @YES,
        DKKeyHDRInfo: @YES,
        DKKeyHDRFollow: @YES,
        DKKeyHDRProgress: @YES,
        DKKeyHDRTop: @YES,
        DKKeyHDRDockIcons: dockDefault,
        DKKeyHDRDockText: dockDefault,
    }];
    for (NSArray<NSString *> *row in @[
        @[DKKeyHDRMaster, @"自适应 HDR 控件增强", @"适用于原生和自定义播放界面，不改变系统屏幕亮度。"],
        @[DKKeyHDRActions, @"互动按钮", @"点赞、评论、收藏、分享、转发、更多与听抖音图标。"],
        @[DKKeyHDRCounts, @"互动数量", @"互动按钮旁的统计文字与听抖音文字。"],
        @[DKKeyHDRInfo, @"视频信息", @"作者名称、发布信息与视频文案。"],
        @[DKKeyHDRFollow, @"关注按钮", @"仅增强按钮内的白色文字。"],
        @[DKKeyHDRProgress, @"视频进度条", @"仅增强已经播放的进度前景。"],
        @[DKKeyHDRTop, @"顶部导航", @"增强当前视频的顶部导航控件，保留选中和未选中的明暗差异。"],
        @[DKKeyHDRDockIcons, @"底栏图标", @"增强深色视频流底栏的图标，保留选中颜色。"],
        @[DKKeyHDRDockText, @"底栏文字", @"增强底栏标题和未读角标数字，保留选中颜色。"]
    ]) {
        DKSettingsRegister(row[0], ^AWESettingItemModel *{
            return DKSettingsOnChange(DKMakeSwitch(row[0], row[1], row[2]), ^{ DKHDROptionsChanged(); });
        });
    }
    dispatch_async(dispatch_get_main_queue(), ^{ DKHDROptionsChanged(); });
}
