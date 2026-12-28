//
//  DKInstagramSettings.xm
//  DYKiller / Dye
//
//  「Instagram风」设置项注册：原生 / Instagram风 一键切换与 9 个独立子功能开关（无需重启即时生效）。
//

#import "DKInstagramPalette.h"
#import "DKHDRControls.h"
#import "DKInstagramStyle.h"
#import "DKInteractionAppearance.h"
#import "DKSearchClean.h"
#import "DKSideBarMallDarkTheme.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKCommentHeaderClean.h"
#import "DKProgressOffset.h"
#import "DKUtils.h"

// 单项改动只刷新拥有该视图的模块。整体切换风格和视频/底栏几何仍需联动。
static AWESettingItemModel *DKInsSubSwitch(NSString *key, NSString *title, NSString *info,
                                          void (*refresh)(void) = DKInstagramStyleRefresh) {
    AWESettingItemModel *item = DKMakeInvertedSwitch(key, title, info);
    return DKSettingsOnChange(item, ^{
        DKHDRRestoreColors();
        refresh();
        DKHDRRebind();
    });
}

static void DKInsRefreshRail(void) {
    DKInstagramRightRailRefresh();
    DKProgressOffsetRefreshDock();
}

static void DKInsRefreshAuthor(void) {
    DKInstagramAuthorOverlayRefresh();
    DKProgressOffsetRefreshDock();
}

static void DKInsRefreshGrabber(void) {
    DKInstagramAuthorOverlayRefresh();
    DKCommentHeaderRefreshChrome();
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

    DKSettingsRegister(DKKeyInsTopBarFreeLeftSwipe, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyInsTopBarFreeLeftSwipe, @"好友页左滑进入作者主页",
            @"Reels 左滑进入作者主页，轻点顶部「好友」切换频道。开启此项后，在好友页也能左滑进入作者主页。好友页右滑返回 Reels，图集优先翻图。");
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
            @"向上滑动浏览下一个视频时顶栏平滑上滑淡出；微微上拉或下提不误显，仅下滑翻回上一条视频或在本视频左右横拉 / 微横拉时平滑唤醒。");
    });

    DKSettingsRegister(DKKeyInsVideoFullscreen, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsVideoFullscreen, @"视频全屏与横屏模糊背景",
            @"视频从顶部延伸至底部消除上下大面积留白，竖屏无黑边铺满，横屏保持原比例前景并自动叠加真实模糊背景，隐藏「全屏观看」按钮并叠加顶部/底部透明渐变。");
    });

    DKSettingsRegister(DKKeyInsBottomBlurMask, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyInsBottomBlurMask, @"底部模糊遮罩（不裁切视频）",
            @"复刻 Instagram Reels 底部同色系柔和模糊遮罩：开启后视频保持原生比例不放大裁切到底栏背后（无额外黑边），底栏下方以当前视频底缘自然模糊衔接。");
        DKSettingsOnChange(item, ^{
            DKInstagramStyleRefresh();
        });
        return item;
    });

    DKSettingsRegister(DKKeyInsRightIcons, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsRightIcons, @"右侧六键 Instagram 互动栏",
            @"按 Instagram 顺序排列为 点赞 → 评论 → 转发(推荐给朋友) → 分享 → 收藏 → 更多(=)，全部白色线框图标与等宽防抖数字格式，全部接入真实原生交互。");
    });

    DKSettingsRegister(DKKeyInsBtnLike, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsBtnLike, @"显示点赞按钮",
            @"在 Instagram 风格右侧互动栏显示点赞按钮，关闭后隐藏该按钮。", DKInsRefreshRail);
    });

    DKSettingsRegister(DKKeyInsBtnComment, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsBtnComment, @"显示评论按钮",
            @"在 Instagram 风格右侧互动栏显示评论按钮，关闭后隐藏该按钮。", DKInsRefreshRail);
    });

    DKSettingsRegister(DKKeyInsBtnRepost, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsBtnRepost, @"显示转发按钮",
            @"在 Instagram 风格右侧互动栏显示转发（推荐给朋友）按钮，关闭后隐藏该按钮。", DKInsRefreshRail);
    });

    DKSettingsRegister(DKKeyInsBtnShare, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsBtnShare, @"显示分享按钮",
            @"在 Instagram 风格右侧互动栏显示分享纸飞机按钮，关闭后隐藏该按钮。", DKInsRefreshRail);
    });

    DKSettingsRegister(DKKeyInsBtnFavorite, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsBtnFavorite, @"显示收藏按钮",
            @"在 Instagram 风格右侧互动栏显示收藏书签按钮，关闭后隐藏该按钮。", DKInsRefreshRail);
    });

    DKSettingsRegister(DKKeyInsBtnMore, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsBtnMore, @"显示更多按钮 (=)",
            @"在收藏按钮下方显示 Instagram 风格第六键「=」，点击弹出 Instagram 风格底部菜单（去听音乐 / 拍同款 / 合拍和拼接 / 听抖音 / 保存视频 / 不感兴趣 / 举报）。", DKInsRefreshRail);
    });

    DKSettingsRegister(DKKeyRightListenButton, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeInvertedSwitch(DKKeyRightListenButton, @"显示听抖音按钮",
            @"在视频右侧互动栏显示「听抖音」按钮；关闭后隐藏该按钮并自动收拢占位（原生风格与 Instagram 风格均生效，不影响更多菜单内的听抖音入口）。");
        return DKSettingsOnChange(item, ^{
            DKInteractionAppearanceRefresh();
            DKProgressOffsetRefreshDock();
        });
    });

    DKSettingsRegister(DKKeyInsMoreSheetStyle, ^AWESettingItemModel *{
        return DKSettingsWithInfo(DKMakeChoice(DKKeyInsMoreSheetStyle, @"更多菜单样式",
                                               @[ @"原生", @"液态玻璃", @"模糊玻璃" ]),
            @"控制右侧「=」打开的菜单。下次打开时生效。系统不支持液态玻璃时使用模糊玻璃。");
    });

    DKSettingsRegister(DKKeyInsRightCleanAvatarMusic, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsRightCleanAvatarMusic, @"精简右侧头像与音乐唱片",
            @"隐藏右侧栏原头像与底部音乐唱片，头像与关注按钮呈现于左下角作者区，音乐与拍同款入口统一收口于右侧「=」菜单。");
    });

    DKSettingsRegister(DKKeyInsAuthorOverlay, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsAuthorOverlay, @"Instagram 作者与折叠文案",
            @"视频左下角呈现圆形真实作者头像、用户名与真实关注/取消关注按钮，以及严格单行可点击展开的视频描述（不显示音乐条，音乐与拍同款可从右侧「=」按钮进入）。");
    });

    DKSettingsRegister(DKKeyInsShowAuthorAvatar, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsShowAuthorAvatar, @"显示作者头像",
            @"在 Instagram 风格左下角作者信息区显示圆形作者头像；关闭后隐藏头像，同时作者名自动与下方文案左齐并收紧行高排版。", DKInsRefreshAuthor);
    });

    DKSettingsRegister(DKKeyInsShowFollowButton, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsShowFollowButton, @"显示关注按钮",
            @"在 Instagram 风格左下角作者信息区昵称右侧显示「关注 / 已关注」按钮（支持原地关注与取消关注），关闭后隐藏该按钮。", DKInsRefreshAuthor);
    });

    DKSettingsRegister(DKKeyInsShowRelatedBar, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyInsShowRelatedBar, @"显示底部相关搜索栏",
            @"在 Instagram 风格下显示视频底部的抖音「相关搜索」等原生栏位；默认关闭以保持极简画面，开启后立即恢复显示。");
        DKSettingsOnChange(item, ^{
            DKInstagramStyleRefresh();
        });
        return item;
    });

    DKSettingsRegister(DKKeyInsCommentGrabber, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsCommentGrabber, @"显示评论区顶部小白条",
            @"在 Instagram 风格半屏评论区顶部居中显示可下拉关闭的白色短条；关闭后立即隐藏该短条并收紧顶部留白。", DKInsRefreshGrabber);
    });

    DKSettingsRegister(DKKeyInsBottomDock, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsBottomDock, @"底部五栏 Instagram 导航栏",
            @"液态玻璃五栏纯图标导航（Home 原生双列图文 / Reels 推荐视频流 / Direct 消息 / 全局上下文 Search / Profile 个人主页），支持全轴物理引擎、灰半透明选中胶囊与消息角标同步。");
    });

    DKSettingsRegister(DKKeyInsDockRed, ^AWESettingItemModel *{
        return DKSettingsOnChange(DKMakeSwitch(DKKeyInsDockRed, @"红色选中",
            @"选中的栏目使用抖音红，未选中的栏目沿用页面配色。"), ^{ DKInstagramDockRefresh(); });
    });
    DKSettingsRegister(DKKeyInsDockRedTarget, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyInsDockRedTarget, @"选中变红范围",
            @[@"图标和文字", @"仅图标", @"仅文字"]);
        DKSettingsOnChange(item, ^{ DKInstagramDockRefresh(); });
        return DKSettingsWithInfo(item, @"默认图标和文字一起变红。选择「仅文字」时，需开启「显示底栏文字」才能看到效果。");
    });
    DKSettingsRegister(DKKeyInsDockHome, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsDockHome, @"显示首页按钮",
            @"在 Instagram 底部导航栏显示首页按钮，关闭后隐藏该按钮并自动收窄底栏胶囊。", DKInstagramDockRefresh);
    });

    DKSettingsRegister(DKKeyInsDockReels, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsDockReels, @"显示 Reels 按钮",
            @"在 Instagram 底部导航栏显示 Reels 推荐视频按钮，关闭后隐藏该按钮并自动收窄底栏胶囊。", DKInstagramDockRefresh);
    });

    DKSettingsRegister(DKKeyInsDockDirect, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsDockDirect, @"显示消息按钮",
            @"在 Instagram 底部导航栏显示消息（纸飞机）按钮，关闭后隐藏该按钮并自动收窄底栏胶囊。", DKInstagramDockRefresh);
    });

    DKSettingsRegister(DKKeyInsDockSearch, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsDockSearch, @"显示搜索按钮",
            @"在 Instagram 底部导航栏显示搜索放大镜按钮，关闭后隐藏该按钮并自动收窄底栏胶囊。", DKInstagramDockRefresh);
    });

    DKSettingsRegister(DKKeyInsDockProfile, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsDockProfile, @"显示我的按钮",
            @"在 Instagram 底部导航栏显示个人主页按钮，关闭后隐藏该按钮并自动收窄底栏胶囊。", DKInstagramDockRefresh);
    });

    DKSettingsRegister(DKKeyInsDockNoBackdrop, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyInsDockNoBackdrop, @"底栏无底色",
                                                 @[ @"关闭", @"始终无底色", @"跟随系统" ]);
        DKSettingsOnChange(item, ^{
            DKInstagramDockRefresh();
        });
        return DKSettingsWithInfo(item,
            @"配置 Instagram 底部五栏液态玻璃的底色材质：「关闭」使用 INS 默认灰黑底色液态玻璃；"
            @"「始终无底色」移除底栏灰黑底色，始终呈现清透无底色液态玻璃；"
            @"「跟随系统」在系统深色模式下自动跟随暗黑玻璃底色，在系统浅色模式下保持默认无底色清透液态玻璃，切换系统外观实时生效。");
    });

    DKSettingsRegister(DKKeyInsPlayerControls, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsPlayerControls, @"INS 中央玻璃播放按钮",
            @"将视频暂停提示重构为 Instagram 风格居中圆形半透明玻璃播放按钮，严格跟随真实播放器状态自动显现与缩放淡出，适配横竖屏且不与原生暂停图标叠显。", DKInstagramPlayerControlsRefresh);
    });

    DKSettingsRegister(DKKeyInsDarkPalette, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyInsDarkPalette, @"暗黑配色",
                                                 @[ @"INS 暗黑", @"原生暗黑" ]);
        DKSettingsOnChange(item, ^{
            DKInstagramHomeFeedRefreshAppearance();
            DKInstagramMessagesRefreshAppearance();
            DKInstagramProfileRefresh();
            DKSearchAppearanceRefresh();
            DKSideBarMallDarkThemeRefresh();
        });
        return DKSettingsWithInfo(item,
            @"抖音开启深色模式时应用到 Instagram 风格的首页、消息、个人主页、搜索、侧栏与设置页。默认使用 INS 暗黑，可切回抖音原生暗黑。");
    });

    DKSettingsRegister(DKKeyInsHomeFeed, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsHomeFeed, @"Instagram 首页信息流（第一栏）",
            @"在开启 Instagram风 时，将底部第一栏切换为 Instagram 风格主页（顶部导航、真实好友动态头像栏与卡片信息流，点击即平滑进入全屏 Reels），关闭 Instagram风 后零影响。");
    });

    DKSettingsRegister(DKKeyInsHomeTabTarget, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyInsHomeTabTarget, @"底栏首页按钮接入",
                                                 @[ @"默认（Instagram首页）", @"同城", @"关注", @"好友", @"热点", @"经验", @"团购", @"直播" ]);
        DKSettingsOnChange(item, ^{
            DKInstagramStyleRefresh();
        });
        return DKSettingsWithInfo(item,
            @"自定义 Instagram 底栏最左侧首页（Home）按钮接入的页面："
            @"未单独选择时默认进入 Instagram 首页信息流；也可自行选择直接接入抖音原生同城、关注、好友、热点、经验、团购或直播频道，无需重启即时生效。");
    });

    DKSettingsRegister(DKKeyInsHomeFeedImageOnly, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyInsHomeFeedImageOnly, @"首页仅推荐图文作品",
            @"开启后 Instagram 首页信息流只展示图文 / 图集作品，自动跳过普通视频与直播；关闭后恢复图文与视频混排。");
        DKSettingsOnChange(item, ^{
            DKInstagramHomeFeedRefresh();
            [NSNotificationCenter.defaultCenter postNotificationName:@"DKInstagramHomeFeedFilterDidChange" object:nil];
        });
        return item;
    });

    DKSettingsRegister(DKKeyInsProfileHideAvatarPlus, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyInsProfileHideAvatarPlus, @"隐藏头像加号",
            @"只隐藏自己主页头像右下角的加号。头像、左上角发布和便签气泡保持原样。");
        DKSettingsOnChange(item, ^{ DKInstagramProfileRefresh(); });
        return item;
    });

    DKSettingsRegister(DKKeyInsProfileHideNoteBubble, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyInsProfileHideNoteBubble, @"隐藏头像便签气泡",
            @"隐藏 Instagram 风格个人主页头像左上角的「打造你的专属空间…」便签气泡，头像与其余信息保持不变。");
        DKSettingsOnChange(item, ^{
            DKInstagramProfileRefresh();
        });
        return item;
    });

    DKSettingsRegister(DKKeyInsProfileHideHeaderName, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyInsProfileHideHeaderName, @"隐藏主页头像旁名字",
            @"隐藏 Instagram 风格主页头像右侧上方的昵称（顶部导航栏已展示名字），三列作品/粉丝/关注数据自动相对头像垂直居中。");
        DKSettingsOnChange(item, ^{
            DKInstagramProfileRefresh();
        });
        return item;
    });

    DKSettingsRegister(DKKeyInsProfileHideAddFriendBtn, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyInsProfileHideAddFriendBtn, @"隐藏主页右侧加好友按钮",
            @"隐藏 Instagram 风格主页「关注 / 发消息」右侧的方形推荐加好友按钮，双主按钮自动等宽铺满。");
        DKSettingsOnChange(item, ^{
            DKInstagramProfileRefresh();
        });
        return item;
    });

    DKSettingsRegister(DKKeyInsProfileFollowBtnColor, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyInsProfileFollowBtnColor, @"主页关注按钮颜色",
                                                 @[ @"原生", @"红色" ]);
        DKSettingsOnChange(item, ^{
            DKInstagramProfileRefresh();
        });
        return DKSettingsWithInfo(item,
            @"自定义 Instagram 风格作者主页未关注时「关注」按钮的配色：「原生」保持 Instagram 蓝色；"
            @"「红色」使用醒目红色，无需重启即时生效。");
    });

    DKSettingsRegister(DKKeyInsProfileInfoPopoverStyle, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyInsProfileInfoPopoverStyle, @"主页名字资料弹窗样式",
                                                 @[ @"原生", @"液态玻璃", @"模糊玻璃" ]);
        DKSettingsOnChange(item, ^{
            DKInstagramProfileRefresh();
        });
        return DKSettingsWithInfo(item,
            @"自定义主页点击顶部名字弹出的「公开资料」卡片外观：「原生」为实色圆角气泡卡片；"
            @"「液态玻璃」为 iOS 26+ 清透折射液态玻璃；「模糊玻璃」为柔和磨砂毛玻璃，无需重启点击即生效。");
    });

    DKSettingsRegister(DKKeyInsMessagesUI, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsMessagesUI, @"Instagram 消息页风格（第三栏）",
            @"在开启 Instagram风 时，将消息页改造为 Instagram Direct 风格（顶部渐进模糊、用户名下拉标题、圆角搜索胶囊、好友动态便签与极简会话列表），关闭后即时还原原生界面。", DKInstagramMessagesRefresh);
    });

    DKSettingsRegister(DKKeyInsMessagesHideCompose, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyInsMessagesHideCompose, @"隐藏消息页右上角新建按钮",
            @"在 Instagram 消息页风格下隐藏顶栏右上角的新建会话/发起聊天按钮，无需重启即时生效。");
        DKSettingsOnChange(item, ^{
            DKInstagramMessagesRefreshAppearance();
        });
        return item;
    });

    DKSettingsRegister(DKKeyInsMessagesHideSectionTitle, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyInsMessagesHideSectionTitle, @"隐藏消息页「消息」标题",
            @"在 Instagram 消息页风格下隐藏会话列表左上方「消息」文字标题，无需重启即时生效。");
        DKSettingsOnChange(item, ^{
            DKInstagramMessagesRefresh();
        });
        return item;
    });

    DKSettingsRegister(DKKeyInsMessagesHideStrangerEntry, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyInsMessagesHideStrangerEntry, @"隐藏消息页「陌生消息」入口",
            @"在 Instagram 消息页风格下隐藏会话列表右上方「陌生消息」按钮（与「消息」标题同时隐藏时自动收拢上方留白），无需重启即时生效。");
        DKSettingsOnChange(item, ^{
            DKInstagramMessagesRefresh();
        });
        return item;
    });

    DKSettingsRegister(DKKeyInsProfileUI, ^AWESettingItemModel *{
        return DKInsSubSwitch(DKKeyInsProfileUI, @"Instagram 主页风格（我的与作者）",
            @"在开启 Instagram风 时，将个人主页与作者主页改造为 Instagram 风格（清洁顶栏、头像与状态便签、三列作品/粉丝/关注数据、双圆角按钮与纯图标作品栏），关闭后即时还原原生界面。", DKInstagramProfileRefresh);
    });

    DKSettingsRegister(DKKeyInsLikeAnimation, ^AWESettingItemModel *{
        return DKMakeInvertedSwitch(DKKeyInsLikeAnimation, @"Instagram 渐变红心点赞动画",
            @"双击视频在点击处弹出 Instagram 多段渐变红心并沿丝滑弧线飞入右侧点赞按钮，单击点赞伴随轻盈红心星点动效；仅在开启 Instagram风 时生效。");
    });

    DKSettingsRegister(DKKeyPlayerMuteButtonEnabled, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeInvertedSwitch(DKKeyPlayerMuteButtonEnabled, @"显示一键静音按钮",
            @"在中央播放按钮上方提供独立圆形静音控制按钮，仅控制当前播放器音频输出，不修改系统音量、不触发播放暂停也不影响其他应用声音；播放中不长期遮挡画面。");
        DKSettingsOnChange(item, ^{
            DKInstagramPlayerControlsRefresh();
        });
        return item;
    });

    DKSettingsRegister(DKKeyPlayerMuteRemember, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyPlayerMuteRemember, @"记忆静音状态",
            @"关闭时仅在当前播放会话维持静音操作；开启后在切换视频、切换频道及重新启动抖音后自动恢复用户选择的静音偏好。");
        DKSettingsOnChange(item, ^{
            DKInstagramPlayerControlsRefresh();
        });
        return item;
    });
}
