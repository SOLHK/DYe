//
//  DKInstagramSettings.xm
//  DYKiller / Dye
//
//  「Instagram风」设置项注册：原生 / Instagram风 切换与 6 个独立子功能开关。
//

#import "DKInstagramStyle.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"

static AWESettingItemModel *DKInsSubSwitch(NSString *key, NSString *title, NSString *info) {
    AWESettingItemModel *item = DKMakeInvertedSwitch(key, title, info);
    DKSettingsOnChange(item, ^{
        DKInstagramStyleRefresh();
    });
    return item;
}

%ctor {
    DKSettingsRegister(DKKeyFeedStyleMode, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyFeedStyleMode, @"刷视频界面风格",
                                                 @[ @"原生", @"Instagram风" ]);
        DKSettingsOnChange(item, ^{
            DKInstagramStyleRefresh();
        });
        return DKSettingsWithInfo(item,
            @"切换刷视频界面排版风格：「原生」保持抖音与既有外观设置；"
            @"「Instagram风」将顶栏排版、左上角发抖音入口、顶栏滑隐横拉显露及右侧点赞/评论/收藏/分享按钮切换为 Instagram Reels 同款风格，"
            @"各项均可在下方单独开启或关闭，切回「原生」立即无损还原。");
    });

    DKSettingsRegister(DKKeyInsTopBarLayout, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsTopBarLayout, @"顶部 Instagram 排版",
            @"去除首页顶栏液态玻璃胶囊、圆钮、选中底块与原生底部下划线，改为 Instagram Reels 风格的无框居中加粗频道排版（当前频道高亮纯白加粗，相邻频道柔和半透明）。");
    });

    DKSettingsRegister(DKKeyInsTopLeftPublish, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsTopLeftPublish, @"发抖音按钮移至左上角 (+)",
            @"将发抖音（拍摄）按钮从底部 Dock 栏移除并放到首页顶栏左上角，显示为 Instagram 同款简洁「+」图标，轻点即刻打开发布页。关闭后还原至底栏。");
    });

    DKSettingsRegister(DKKeyInsHideTopSearch, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsHideTopSearch, @"隐藏右上角搜索",
            @"隐藏首页顶栏右上角搜索入口，与 Instagram Reels 顶部留白布局保持一致；关闭后保留右上角搜索按钮。");
    });

    DKSettingsRegister(DKKeyInsTopBarAutoHide, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsTopBarAutoHide, @"上滑隐藏 / 下滑与横拉显示顶栏",
            @"在视频流中上滑切换到下一个视频时自动平滑隐藏顶栏「+」与频道文字；下滑回到上一个视频，或在当前视频左右横拉 / 左右微横拉时自动平滑显示顶栏（同时唤醒最小化的 TikTok / SiriAI 底栏）。");
    });

    DKSettingsRegister(DKKeyInsRightIcons, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsRightIcons, @"Instagram 右侧点赞评论收藏分享",
            @"将视频右侧点赞、评论、收藏、分享按钮替换为 1:1 Instagram Reels 线框矢量图标（点赞红心弹跳填充、评论右下尾空心气泡、收藏实心白书签弹跳、分享平顶折痕纸飞机）与紧凑清晰数字。关闭后还原为既有图标设置。");
    });

    DKSettingsRegister(DKKeyInsRightCleanAvatarMusic, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsRightCleanAvatarMusic, @"精简右侧头像与音乐唱片",
            @"移除右侧栏的作者头像与底部旋转音乐唱片，呈现与 Instagram Reels 一致的纯粹右侧图标列；关闭后按「互动按钮 › 显示方式」既有设置显示。");
    });
}
