#import "DKUtils.h"
//
//  DKTabBarAppearanceSettings.xm
//  功能：外观定制 —— 底栏样式、各分页图标样式（含行图标实时预览）、拍摄按钮与五项底栏文字的设置项。
//

#import "DKInstagramStyle.h"
#import "DKGlassTabBar.h"
#import "DKProgressOffset.h"
#import "DKTabBarAppearance.h"
#import "DKTabBarIcons.h"
#import "DKPlusIcon.h"
#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKSettings.h"

// 底栏文字的显示宽度上限：6 个汉字（12 个字母数字）。
static const NSUInteger kDKTitleMaxWidth = 12;

static void DKRegisterTitle(NSString *key, NSString *name) {
    DKSettingsRegister(key, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeTextInput(key, name, name, kDKTitleMaxWidth);
        DKSettingsOnChange(item, ^{ DKTabBarAppearanceRefresh(); });
        return DKSettingsWithInfo(item, [NSString stringWithFormat:
            @"修改底栏「%@」显示的文字，最多 6 个汉字；留空为抖音默认。「图标+文字」样式下同样显示修改后的文字。", name]);
    });
}

static void DKRegisterTabIconStyle(NSString *key, NSString *tabID, NSString *name, NSString *info) {
    DKSettingsRegister(key, ^AWESettingItemModel *{
        NSArray<NSString *> *options = DKTabBarIconStyleOptions(tabID) ?: @[ @"默认" ];
        AWESettingItemModel *item = DKMakeChoice(key, name, options);
        DKSettingsOnChange(item, ^{
            DKTabBarAppearanceRefresh();
            DKSettingsReloadCurrentPage();
        });
        return DKSettingsWithInfo(item, info);
    });
}

static NSString *DKTabIconSettingsTabID(AWESettingItemModel *item) {
    NSString *key = item.identifier;
    if (![key isKindOfClass:NSString.class] || ![key hasPrefix:DKKeyTabIconPrefix]) return nil;
    NSString *tabID = [key substringFromIndex:DKKeyTabIconPrefix.length];
    return DKTabBarIconStyleOptions(tabID).count > 0 ? tabID : nil;
}

static void DKTabIconSettingsCellApply(AWESettingsTableViewCell *cell) {
    NSString *tabID = DKTabIconSettingsTabID(cell.itemModel);
    if (!tabID.length) return;
    UIImageView *view = cell.iconImageView;
    CGSize size = view.bounds.size;
    if (size.width <= 0 || size.height <= 0) return;
    CGFloat side = MIN(size.width, size.height);
    view.tintColor = cell.titleLabel.textColor;
    UIImage *image = DKTabBarIconTemplate(tabID, YES, side);
    if (image && view.image != image) view.image = image;
}

%hook AWESettingsTableViewCell

- (void)setItemModel:(id)model {
    %orig;
    DKTabIconSettingsCellApply(self);
}

- (void)updateSubviewsColor {
    %orig;
    DKTabIconSettingsCellApply(self);
}

- (void)updateSubviewsAfterLayout {
    %orig;
    DKTabIconSettingsCellApply(self);
}

%end

%ctor {
    // 老版本只要有自定义图片就显示它；首次升级时按「自定义图片」接上，外观不变。
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![defaults objectForKey:DKKeyPlusStyle] && DKPlusIconCustom()) {
        [defaults setInteger:DKPlusStyleCustom forKey:DKKeyPlusStyle];
    }

    void (^refreshCaptions)(void) = ^{
        DKTabBarAppearanceRefresh();
        DKInstagramDockRefresh();
    };
    DKSettingsRegister(DKKeyDockShowText, ^AWESettingItemModel *{
        return DKSettingsOnChange(DKMakeSwitch(DKKeyDockShowText, @"显示底栏文字",
            @"在图标下显示对应的名称，适用于普通、玻璃和 Instagram 底栏。"), refreshCaptions);
    });
    DKSettingsRegister(DKKeyDockLanguage, ^AWESettingItemModel *{
        return DKSettingsOnChange(DKMakeChoice(DKKeyDockLanguage, @"底栏文字语言",
            @[@"简体中文", @"English", @"Français", @"Deutsch", @"Русский", @"日本語"]), refreshCaptions);
    });
    [NSNotificationCenter.defaultCenter addObserverForName:UIContentSizeCategoryDidChangeNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) { refreshCaptions(); }];

    DKSettingsRegister(DKKeyTabBarStyle, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoiceConfirm(DKKeyTabBarStyle, @"底栏样式",
            @[ @"默认", @"单图标", @"图标 + 文字" ],
            ^(__unused NSInteger index, __unused UIViewController *presenter, dispatch_block_t commit) {
                // Only an explicit style selection should override the new switch, never a backup restore.
                [NSUserDefaults.standardUserDefaults removeObjectForKey:DKKeyDockShowText];
                DKInvalidatePreferences();
                commit();
                DKSettingsReloadCurrentPage();
            });
        DKSettingsOnChange(item, refreshCaptions);
        return DKSettingsWithInfo(item,
            @"首页、朋友或商城、消息、我四项的显示方式：默认为抖音原样文字；单图标只显示图标；图标 + 文字在图标下方显示一行小字。"
            @"悬浮玻璃底栏与抖音原生底栏都生效。");
    });

    DKRegisterTabIconStyle(DKKeyTabIconHome, @"homepage_home", @"首页图标",
        @"选择底栏「首页」图标样式：默认（圆角拱门）、IG 房屋（开放底拱）、竖屏播放（竖向圆角播放卡）、横屏播放（横向圆角屏幕）、TikTok 房屋（竖槽小屋）。");
    DKRegisterTabIconStyle(DKKeyTabIconFriends, @"homepage_familiar", @"朋友图标",
        @"选择底栏「朋友」图标样式：默认、双人剪影（左小右大动态双人）、TikTok 双人（左大右小平底双人）。");
    DKRegisterTabIconStyle(DKKeyTabIconNotification, @"homepage_notification", @"消息图标",
        @"选择底栏「消息」图标样式：默认（三点气泡）、纸飞机（IG 折纸飞机）、TikTok 气泡（圆角方气泡横线）。");
    DKRegisterTabIconStyle(DKKeyTabIconProfile, @"homepage_profile", @"我的图标",
        @"选择底栏「我」图标样式：默认、圆框人像（圆形人像剪影）、TikTok 人像（平底圆肩人像）。");

    DKSettingsRegister(DKKeyPlusStyle, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoiceConfirm(DKKeyPlusStyle, @"拍摄按钮",
            @[ @"默认", @"新图标", @"新双色图标", @"自定义图片" ],
            ^(NSInteger index, UIViewController *presenter, dispatch_block_t commit) {
                // 还没有自定义图片时先选图，写盘成功才切过去；取消则保持原选项。
                if (index != DKPlusStyleCustom || DKPlusIconCustom()) {
                    commit();
                    return;
                }
                DKPlusIconPick(presenter, ^(BOOL picked) {
                    if (picked) commit();
                });
            });
        DKSettingsOnChange(item, ^{ DKTabBarAppearanceRefresh(); });
        return DKSettingsWithInfo(item,
            @"底栏中间拍摄按钮的图标：默认为抖音原样；新图标为实心照相机；新双色图标带抖音青红描边；"
            @"自定义图片使用「更换拍摄图标」里的图片，首次选择时会先打开相册。悬浮玻璃底栏与抖音原生底栏都生效。");
    });

    DKRegisterTitle(DKKeyTabTitleHome, @"首页");
    DKRegisterTitle(DKKeyTabTitleFriends, @"朋友");
    DKRegisterTitle(DKKeyTabTitleMall, @"商城");
    DKRegisterTitle(DKKeyTabTitleNotification, @"消息");
    DKRegisterTitle(DKKeyTabTitleProfile, @"我");

    DKSettingsRegister(DKKeyTabBarDisableHaptic, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyTabBarDisableHaptic, @"关闭底栏点击震动",
            @"开启后关闭底部导航栏点击与切栏时的震动反馈（Instagram 风格五栏底栏、悬浮液态玻璃底栏与抖音原生底栏均生效），不影响点赞、关注等其他按钮震动。");
        DKSettingsOnChange(item, ^{ DKInstagramDockRefresh(); });
        return item;
    });

    dispatch_block_t refreshAllDocks = ^{
        DKInstagramDockRefresh();
        DKGlassTabBarRefresh();
        DKTabBarAppearanceRefresh();
        DKProgressOffsetRefreshDock();
    };

    DKSettingsRegister(DKKeyDockPhysicsDisabled, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeInvertedSwitch(DKKeyDockPhysicsDisabled, @"底栏物理引擎",
            @"控制底部 Dock 的拖拽弹性、液态形变和回弹。关闭后保留上滑收缩与下滑展开，适用于 Instagram 风格与悬浮玻璃底栏。");
        DKSettingsOnChange(item, refreshAllDocks);
        return item;
    });

    DKSettingsRegister(DKKeyDockScalePercent, ^AWESettingItemModel *{
        return DKMakeRangeSlider(DKKeyDockScalePercent, @"Dock 整体大小",
            @"按百分比整体缩放底部 Dock 栏（10% 极小 – 250% 极大，默认 100%）。Instagram 风格、悬浮液态玻璃与抖音原生底栏均生效。",
            10, 250, 100, ^(__unused NSInteger value) {
                refreshAllDocks();
            });
    });

    DKSettingsRegister(DKKeyDockLengthPercent, ^AWESettingItemModel *{
        return DKMakeRangeSlider(DKKeyDockLengthPercent, @"Dock 长度（宽）",
            @"按百分比独立调节底部 Dock 栏水平宽度（10% – 250%，默认 100%）。Instagram 风格、悬浮液态玻璃与抖音原生底栏均生效。",
            10, 250, 100, ^(__unused NSInteger value) {
                refreshAllDocks();
            });
    });

    DKSettingsRegister(DKKeyDockHeightPercent, ^AWESettingItemModel *{
        return DKMakeRangeSlider(DKKeyDockHeightPercent, @"Dock 高度（高）",
            @"按百分比独立调节底部 Dock 栏垂直高度（10% – 250%，默认 100%）。Instagram 风格、悬浮液态玻璃与抖音原生底栏均生效。",
            10, 250, 100, ^(__unused NSInteger value) {
                refreshAllDocks();
            });
    });

    %init;
}
