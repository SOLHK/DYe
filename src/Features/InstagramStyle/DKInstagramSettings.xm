//
//  DKInstagramSettings.xm
//  DYKiller / Dye
//
//  「Instagram风」设置项注册：原生 / Instagram风 一键切换与 9 个独立子功能开关（无需重启即时生效）。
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
            @"「Instagram风」将顶部导航（+ / Reels / 好友）、全屏视频与横屏模糊背景、右侧五键互动栏（点赞/评论/转发/分享/收藏）、"
            @"底部作者信息区与五栏深色磨砂 Dock 全面切换为 Instagram Reels 风格并接入全部真实原生功能；"
            @"各项均可单独开关，关闭后实时无损还原且不影响日志抓取工具。");
    });

    DKSettingsRegister(DKKeyInsTopBarLayout, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsTopBarLayout, @"顶部 Reels / 好友 导航",
            @"去除顶栏胶囊、圆钮与下划线，改为严格 LTR 居中「Reels · 好友」切换导航：Reels 进入推荐视频流，好友进入原生朋友视频流。");
    });

    DKSettingsRegister(DKKeyInsTopLeftPublish, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsTopLeftPublish, @"发抖音按钮移至左上角 (+)",
            @"将发抖音（拍摄）入口从底部 Dock 移至首页顶栏左上角「+」，不影响中间导航居中，轻点直接打开发布页。");
    });

    DKSettingsRegister(DKKeyInsHideTopSearch, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsHideTopSearch, @"隐藏右上角搜索",
            @"隐藏首页顶栏右上角搜索入口（搜索功能已完整接入底部五栏 Dock 的放大镜按钮）。");
    });

    DKSettingsRegister(DKKeyInsTopBarAutoHide, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsTopBarAutoHide, @"顶栏方向识别显隐与横拉唤醒",
            @"向上滑动浏览下一个视频时顶栏平滑上滑淡出；向下滑动回看或回到列表顶部时平滑滑入恢复；左右横拉 / 微横拉同样唤醒顶栏与最小化的 TikTok / SiriAI 底栏。");
    });

    DKSettingsRegister(DKKeyInsVideoFullscreen, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsVideoFullscreen, @"视频全屏与横屏模糊背景",
            @"视频从顶部延伸至底部消除上下大面积留白，竖屏无黑边铺满，横屏保持原比例前景并自动叠加真实模糊背景，隐藏「全屏观看」按钮并叠加顶部/底部透明渐变。");
    });

    DKSettingsRegister(DKKeyInsRightIcons, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsRightIcons, @"右侧五键 Instagram 互动栏",
            @"按 Instagram 顺序排列为 点赞 → 评论 → 转发(推荐给朋友) → 分享 → 收藏，全部白色线框图标与等宽防抖数字格式（196 / 2,555 / 1.2万），全部接入真实原生交互。");
    });

    DKSettingsRegister(DKKeyInsRightCleanAvatarMusic, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsRightCleanAvatarMusic, @"精简右侧头像与音乐唱片",
            @"隐藏右侧栏原头像与底部音乐唱片，头像、关注按钮与音乐信息统一呈现于左下角作者信息区。");
    });

    DKSettingsRegister(DKKeyInsAuthorOverlay, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsAuthorOverlay, @"Instagram 作者、音乐与折叠文案",
            @"视频左下角呈现圆形真实作者头像、用户名与真实关注/取消关注按钮、当前视频真实音乐信息，以及最多两行可展开收起的视频描述。");
    });

    DKSettingsRegister(DKKeyInsBottomDock, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsBottomDock, @"底部五栏 Instagram 导航栏",
            @"深色磨砂玻璃五栏纯图标导航（Home / Reels / Direct / Search / Profile），灰半透明胶囊选中态、无红色高亮、同步消息未读角标，五个入口全部接入真实原生页面路由并兼容 TikTok / SiriAI 动态收缩。");
    });
}
