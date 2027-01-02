//
//  DKSettingsLayout.m
//  新增设置项：功能里 DKSettingsRegister 登记后，在下面对应分区加一行 DKRow；有前置开关再补进前置关系表
//  （DKSettingsLayoutRequires 为全部生效、DKSettingsLayoutRequiresAny 为任一生效）。
//  图标名取自抖音 IconSvgBundle.bundle（40.7.0 已核对存在）。
//

#import "DKInstagramPalette.h"
#import "DKSettingsLayout.h"
#import "DKKeys.h"
#import "DKDrawerClean.h"
#import "DKMediaWorkInfoExport.h"
#import "DKPlaybackCatalog.h"
#import "DKSmartCleanPolicy.h"
#import "DKSmartFeedFilter.h"
#import "DKSmartPlayback.h"
#import "DKGlassMotion.h"
#import "DKTabBarCollapse.h"
#import "DKTopBarMotion.h"
#import "DKVideoQualityLogic.h"

@implementation DKSettingsRow
- (instancetype)initWithKey:(NSString *)key icon:(NSString *)icon {
    if ((self = [super init])) { _key = [key copy]; _icon = [icon copy]; }
    return self;
}
@end

@implementation DKSettingsPage
- (instancetype)initWithTitle:(NSString *)title icon:(NSString *)icon
                   identifier:(NSString *)identifier sections:(NSArray *)sections {
    return [self initWithTitle:title icon:icon identifier:identifier note:nil sections:sections];
}

- (instancetype)initWithTitle:(NSString *)title icon:(NSString *)icon identifier:(NSString *)identifier
                         note:(NSString *)note sections:(NSArray *)sections {
    if ((self = [super init])) {
        _title = [title copy];
        _icon = [icon copy];
        _identifier = [(identifier ?: title) copy];
        _note = [note copy];
        _sections = [sections copy];
    }
    return self;
}
@end

@implementation DKSettingsLink
- (instancetype)initWithTitle:(NSString *)title icon:(NSString *)icon action:(DKSettingsLinkAction)action {
    if ((self = [super init])) { _title = [title copy]; _icon = [icon copy]; _action = action; }
    return self;
}
@end

@implementation DKSettingsBlocker
- (instancetype)initWithKey:(NSString *)key match:(DKSettingsBlockerMatch)match value:(NSInteger)value
                     reason:(NSString *)reason shownValue:(NSNumber *)shownValue {
    if ((self = [super init])) {
        _key = [key copy]; _match = match; _value = value; _reason = [reason copy]; _shownValue = shownValue;
    }
    return self;
}

- (instancetype)initWithKey:(NSString *)key match:(DKSettingsBlockerMatch)match value:(NSInteger)value
                     reason:(NSString *)reason {
    return [self initWithKey:key match:match value:value reason:reason shownValue:nil];
}
@end

@implementation DKSettingsSection
- (instancetype)initWithHeader:(NSString *)header footer:(NSString *)footer rows:(NSArray *)rows {
    if ((self = [super init])) { _header = [header copy]; _footer = [footer copy]; _rows = [rows copy]; }
    return self;
}
@end

static DKSettingsRow *DKRow(NSString *key, NSString *icon) {
    return [[DKSettingsRow alloc] initWithKey:key icon:icon];
}

static DKSettingsSection *DKSection(NSString *header, NSArray *rows) {
    return [[DKSettingsSection alloc] initWithHeader:header footer:nil rows:rows];
}

static DKSettingsSection *DKSectionWithFooter(NSString *header, NSString *footer, NSArray *rows) {
    return [[DKSettingsSection alloc] initWithHeader:header footer:footer rows:rows];
}

static DKSettingsPage *DKPage(NSString *title, NSString *icon, NSArray *sections) {
    return [[DKSettingsPage alloc] initWithTitle:title icon:icon identifier:nil sections:sections];
}

// 带顶部说明的子页；identifier 给前置关系表引用入口。
static DKSettingsPage *DKNotedPage(NSString *title, NSString *icon, NSString *identifier, NSString *note, NSArray *sections) {
    return [[DKSettingsPage alloc] initWithTitle:title icon:icon identifier:identifier note:note sections:sections];
}

// 与 README「免责声明」一致。
static NSString *const kDKDisclaimer =
    @"免责声明\n"
    @"本项目仅供学习、研究与测试使用，严禁用于任何商业用途或违法活动。使用者应自行遵守所在地法律法规及相关平台规则，"
    @"并自行承担因使用、修改或分发本项目所产生的一切风险与责任，包括但不限于账户异常、数据丢失、设备损坏及其他直接或间接损失。"
    @"项目作者及贡献者不对上述后果承担任何责任。下载或使用本项目即表示您已阅读并同意本声明。";

static DKSettingsPage *DKDrawerPage(BOOL profile) {
    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *title in DKDrawerTitles(profile)) {
        [rows addObject:DKRow(DKDrawerKey(profile, title), @"ic_eyeslash_outlined_20")];
    }
    return DKPage(profile ? @"个人主页右侧栏" : @"首页左侧栏", @"ic_hamburgernut_outlined_20", @[
        DKSectionWithFooter(@"入口显示", @"关闭对应开关即可隐藏入口。「仅保留设置」不会改动各项选择。", rows),
    ]);
}

static NSArray<DKSettingsSection *> *DKBuildMain(void) {
    DKSettingsPage *interface = DKPage(@"首页与侧栏", @"ic_eyeslash_outlined_20", @[
        DKSection(@"智能纯净", @[ DKRow(DKSmartCleanSettingsKey, @"ic_eyeslash_outlined_20") ]),
        DKSection(@"侧栏入口", @[ DKDrawerPage(NO), DKDrawerPage(YES) ]),
        DKSection(@"首页顶栏", @[
            DKRow(DKKeyTopBarSideBarMode, @"ic_hamburgernut_outlined_20"),
            DKRow(DKKeyBlockSideBarSwipe, @"ic_switch_outlined"),
            DKRow(DKKeyTopBarSearchMode, @"ic_videosearch_outlined_20"),
            DKRow(DKKeyTopChannels, @"ic_doublearrowup_outlined_20"),
            DKRow(DKKeyTopBarAlpha, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeyTopBarHideUntilPaused, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeyHideFollowLiveCapsule, @"ic_tv_outlined_20"),
        ]),
        DKSection(@"未读红点", @[
            DKRow(DKKeyTabBarRemoveBadge, @"ic_bellslash_outlined"),
            DKRow(DKKeyTopBarRemoveBadge, @"ic_bellslash_outlined"),
            DKRow(DKKeySideBarRemoveBadge, @"ic_bellslash_outlined"),
        ]),
        DKSectionWithFooter(@"iPad 底栏控制", @"单独隐藏 iPad 播放页底栏的自动连播、弹幕开关与倍速按钮，实时生效，仅 iPad 可用。", @[
            DKRow(DKKeyPadHideAutoPlay, @"ic_switch_outlined"),
            DKRow(DKKeyPadHideDanmaku, @"ic_comment_outlined_20"),
            DKRow(DKKeyPadHideSpeed, @"ic_playertime_outlined_20"),
        ]),
    ]);

    DKSettingsPage *insStyle = DKNotedPage(@"Instagram 风格", @"ic_magic_outlined_20", nil,
                        @"选择「Instagram风」即可将刷视频界面全面切换为 Instagram Reels 风格并接入真实原生功能；下方各项功能默认全部开启，可按需单独开启或关闭。切回「原生」后立即无损还原，不影响右上角日志抓取工具与原有功能。", @[
                DKSection(@"刷视频界面风格", @[
                    DKRow(DKKeyFeedStyleMode, @"ic_magic_outlined_20"),
                ]),
                DKSectionWithFooter(@"顶部导航与视频画面", @"顶部采用严格 LTR 居中的「Reels · 好友」真实切换导航与左上角「+」发布入口，支持按滚动方向平滑收起/滑入与横拉唤醒；视频全屏无留白，横屏自动配模糊背景并隐藏「全屏观看」。", @[
                    DKRow(DKKeyInsTopBarLayout, @"ic_squaresplit_outlined_20"),
                    DKRow(DKKeyInsTopBarFreeLeftSwipe, @"ic_switch_outlined"),
                    DKRow(DKKeyInsTopLeftPublish, @"ic_pluscircle_outlined_20"),
                    DKRow(DKKeyInsHideTopSearch, @"ic_videosearch_outlined_20"),
                    DKRow(DKKeyInsTopBarAutoHide, @"ic_doublearrowup_outlined_20"),
                    DKRow(DKKeyInsVideoFullscreen, @"ic_video_outlined_20"),
                    DKRow(DKKeyInsBottomBlurMask, @"ic_rectangleportraitwater_outlined_20"),
                ]),
                DKSectionWithFooter(@"右侧六键与作者信息区", @"右侧按 Instagram 顺序呈现 点赞 → 评论 → 转发 → 分享 → 收藏 → 更多(=)，六个按钮均可下方单独开关；左下角呈现真实作者头像、可原地取关的关注按钮与单行可展开文案，音乐与拍同款收口至右侧「=」按钮，底部相关搜索栏默认关闭可按需开启。", @[
                    DKRow(DKKeyInsRightIcons, @"ic_msgheart_outlined_20"),
                    DKRow(DKKeyInsBtnLike, @"ic_msgheart_outlined_20"),
                    DKRow(DKKeyInsBtnComment, @"ic_comment_outlined_20"),
                    DKRow(DKKeyInsBtnRepost, @"ic_switch_outlined"),
                    DKRow(DKKeyInsBtnShare, @"ic_airplane_outlined_20"),
                    DKRow(DKKeyInsBtnFavorite, @"ic_star_outlined_20"),
                    DKRow(DKKeyInsBtnMore, @"ic_hamburgernut_outlined_20"),
                    DKRow(DKKeyRightListenButton, @"ic_playbackquaver_outlined"),
                    DKRow(DKKeyInsMoreSheetStyle, @"ic_squaresplit_outlined_20"),
                    DKRow(DKKeyInsRightCleanAvatarMusic, @"ic_eyeslash_outlined_20"),
                    DKRow(DKKeyInsAuthorOverlay, @"ic_user_outlined_20"),
                    DKRow(DKKeyInsShowAuthorAvatar, @"ic_personcircleclean_outlined_20"),
                    DKRow(DKKeyInsShowFollowButton, @"ic_userplus_outlined_20"),
                    DKRow(DKKeyInsShowRelatedBar, @"ic_videosearch_outlined_20"),
                    DKRow(DKKeyInsCommentGrabber, @"ic_comment_outlined_20"),
                ]),
                DKSectionWithFooter(@"Instagram 全页风格（首页 / 消息 / 我的 / 点赞动效）", @"仅在上方选择「Instagram风」后生效，切回「原生」即刻无损恢复抖音原貌。", @[
                    DKRow(DKKeyInsDarkPalette, @"ic_magic_outlined_20"),
                    DKRow(DKKeyInsHomeFeed, @"ic_module_outlined_20"),
                    DKRow(DKKeyInsHomeFeedImageOnly, @"ic_image_outlined_20"),
                    DKRow(DKKeyInsMessagesUI, @"ic_msg_outlined_20"),
                    DKRow(DKKeyInsMessagesHideCompose, @"ic_eyeslash_outlined_20"),
                    DKRow(DKKeyInsMessagesHideSectionTitle, @"ic_eyeslash_outlined_20"),
                    DKRow(DKKeyInsMessagesHideStrangerEntry, @"ic_eyeslash_outlined_20"),
                    DKRow(DKKeyInsProfileUI, @"ic_personcircleclean_outlined_20"),
                    DKRow(DKKeyInsProfileHideAvatarPlus, @"ic_pluscircle_outlined_20"),
                    DKRow(DKKeyInsProfileHideNoteBubble, @"ic_eyeslash_outlined_20"),
                    DKRow(DKKeyInsProfileHideHeaderName, @"ic_user_outlined_20"),
                    DKRow(DKKeyInsProfileHideAddFriendBtn, @"ic_userplus_outlined_20"),
                    DKRow(DKKeyInsProfileFollowBtnColor, @"ic_userplus_outlined_20"),
                    DKRow(DKKeyInsProfileInfoPopoverStyle, @"ic_rectangleportraitmagic_outlined_20"),
                    DKRow(DKKeyInsLikeAnimation, @"ic_msgheart_outlined_20"),
                ]),
                DKSectionWithFooter(@"底部五栏导航", @"液态玻璃五栏纯图标导航（Home / Reels / Direct / 上下文搜索 / Profile），五个按钮均支持下方独立关闭并自动收窄胶囊。底栏首页按钮可自由选择默认 Instagram 首页或接入抖音原生同城/关注/好友/热点/经验/团购/直播；底栏无底色支持关闭、始终无底色与跟随系统三档切换。", @[
                    DKRow(DKKeyInsBottomDock, @"ic_module_outlined_20"),
                    DKRow(DKKeyInsDockRed, @"ic_msgheart_outlined_20"),
                    DKRow(DKKeyInsDockRedTarget, @"ic_module_outlined_20"),
                    DKRow(DKKeyInsDockHome, @"ic_module_outlined_20"),
                    DKRow(DKKeyInsDockReels, @"ic_video_outlined_20"),
                    DKRow(DKKeyInsDockDirect, @"ic_airplane_outlined_20"),
                    DKRow(DKKeyInsDockSearch, @"ic_videosearch_outlined_20"),
                    DKRow(DKKeyInsDockProfile, @"ic_personcircleclean_outlined_20"),
                    DKRow(DKKeyInsHomeTabTarget, @"ic_squaresplit_outlined_20"),
                    DKRow(DKKeyInsDockNoBackdrop, @"ic_magic_outlined_20"),
                ]),
                DKSectionWithFooter(@"播放控制与一键静音", @"中央半透明玻璃播放按钮与上方独立圆形静音按钮，严格同步真实播放器状态，不改动系统音量；记忆静音开启后跨视频与重启保持静音偏好。", @[
                    DKRow(DKKeyInsPlayerControls, @"ic_video_outlined_20"),
                    DKRow(DKKeyPlayerMuteButtonEnabled, @"ic_bellslash_outlined"),
                    DKRow(DKKeyPlayerMuteRemember, @"ic_clock_outlined_20"),
                ]),
            ]);

    DKSettingsPage *dock = DKPage(@"底栏与 Dock", @"ic_module_outlined_20", @[
        DKSectionWithFooter(@"Dock 栏尺寸与物理", @"控制底部 Dock 栏物理引擎以及整体大小、长度（宽）与高度（高）百分比调节（10%–250%），Instagram 风格、悬浮液态玻璃与抖音原生底栏均生效。", @[
            DKRow(DKKeyDockPhysicsDisabled, @"ic_switch_outlined"),
            DKRow(DKKeyDockScalePercent, @"ic_zoomout_outlined_20"),
            DKRow(DKKeyDockLengthPercent, @"ic_zoomoutrectangle_outlined"),
            DKRow(DKKeyDockHeightPercent, @"ic_doublearrowup_outlined_20"),
        ]),
        DKSection(@"底栏图标", @[
            DKRow(DKKeyBottomBar, @"ic_module_outlined_20"),
            DKRow(DKKeyTabBarStyle, @"ic_module_outlined_20"),
            DKRow(DKKeyDockShowText, @"ic_module_outlined_20"),
            DKRow(DKKeyDockLanguage, @"ic_squaresplit_outlined_20"),
            DKPage(@"底栏图标样式", @"ic_squaresplit_outlined_20", @[
                DKSectionWithFooter(@"各分页图标", @"切换底栏各分页显示的图标（单图标、图标+文字及动态收缩模式均生效），左侧实时预览当前选中样式。", @[
                    DKRow(DKKeyTabIconHome, @"ic_module_outlined_20"),
                    DKRow(DKKeyTabIconFriends, @"ic_user_outlined_20"),
                    DKRow(DKKeyTabIconNotification, @"ic_msg_outlined_20"),
                    DKRow(DKKeyTabIconProfile, @"ic_personcircleclean_outlined_20"),
                ]),
            ]),
            DKRow(DKKeyPlusStyle, @"ic_cameralogo_outlined_20"),
            DKRow(DKKeyPlusIcon, @"ic_pensketch_outlined_20"),
            DKPage(@"修改底栏文字", @"ic_text_outlined_20", @[
                DKSectionWithFooter(@"底栏文字", @"留空为抖音默认文字，最多 6 个汉字。", @[
                    DKRow(DKKeyTabTitleHome, @"ic_text_outlined_20"),
                    DKRow(DKKeyTabTitleFriends, @"ic_text_outlined_20"),
                    DKRow(DKKeyTabTitleMall, @"ic_text_outlined_20"),
                    DKRow(DKKeyTabTitleNotification, @"ic_text_outlined_20"),
                    DKRow(DKKeyTabTitleProfile, @"ic_text_outlined_20"),
                ]),
            ]),
            DKRow(DKKeyTabBarDisableHaptic, @"ic_bellslash_outlined"),
        ]),
    ]);

    DKSettingsPage *playbackLook = DKPage(@"画面与排版", @"ic_squaresplit_outlined_20", @[
        DKSectionWithFooter(@"弹幕与互动", @"弹幕颜色、右侧互动按钮与左下角昵称文案的透明度、缩放、位置与图标。", @[
            DKNotedPage(@"弹幕改色", @"ic_comment_outlined_20", nil,
                        @"调整视频滚动弹幕的文字颜色，保留原有内容、速度与显示开关。置灰的设置会保留存值，切回对应模式后继续使用。", @[
                DKSection(@"总开关", @[
                    DKRow(DKKeyDanmakuColorEnabled, @"ic_comment_outlined_20"),
                ]),
                DKSection(@"颜色模式", @[
                    DKRow(DKKeyDanmakuColorMode, @"ic_magic_outlined_20"),
                ]),
                DKSection(@"固定颜色", @[
                    DKRow(DKKeyDanmakuFixedColor, @"ic_pensketch_outlined_20"),
                    DKRow(DKKeyDanmakuHexColor, @"ic_text_outlined_20"),
                ]),
                DKSectionWithFooter(@"自定义渐变", @"关闭总开关时恢复抖音原生样式；开启后六种颜色模式互斥生效。随机颜色按每条弹幕生成，不按帧闪烁。固定色的两个入口共用一个值。透明度完全继承抖音，面板只读显示。", @[
                    DKRow(DKKeyDanmakuGradientColors, @"ic_magic_outlined_20"),
                ]),
            ]),
            DKPage(@"互动按钮", @"ic_squaresplit_outlined_20", @[
                DKSection(@"液态玻璃", @[
                    DKRow(DKKeyRightRailGlass, @"ic_module_outlined_20"),
                    DKRow(DKKeyRightRailSeparateGlass, @"ic_squaresplit_outlined_20"),
                ]),
                DKSection(@"透明度", @[
                    DKRow(DKKeyInteractionIconAlpha, @"ic_module_outlined_20"),
                    DKRow(DKKeyInteractionLabelAlpha, @"ic_text_outlined_20"),
                    DKRow(DKKeyAvatarAlpha, @"ic_user_outlined_20"),
                    DKRow(DKKeyMusicAlpha, @"ic_quaver_outlined_20"),
                ]),
                DKSection(@"缩放", @[
                    DKRow(DKKeyInteractionScale, @"ic_module_outlined_20"),
                    DKRow(DKKeyAvatarScale, @"ic_user_outlined_20"),
                    DKRow(DKKeyMusicScale, @"ic_quaver_outlined_20"),
                ]),
                DKSection(@"位置", @[
                    DKRow(DKKeyInteractionOffset, @"ic_doublearrowup_outlined_20"),
                ]),
                DKSection(@"显示方式", @[
                    DKRow(DKKeyInteractionDisplay, @"ic_module_outlined_20"),
                    DKRow(DKKeyAvatarDisplay, @"ic_user_outlined_20"),
                    DKRow(DKKeyMusicDisplay, @"ic_quaver_outlined_20"),
                    DKRow(DKKeyRightListenButton, @"ic_playbackquaver_outlined"),
                    DKRow(DKKeyFollowButtonDisplay, @"ic_userplus_outlined_20"),
                ]),
            ]),
            DKPage(@"互动按钮更换图标", @"ic_module_outlined_20", @[
                DKSectionWithFooter(@"图标", @"每个按钮可选：Naloia 专属动态图标（默认）/ 抖音原生 / 内置样式 / 自定义。首次选「自定义」时先选图。", @[
                    DKRow(DKKeyInteractionLikeStyle, @"ic_module_outlined_20"),
                    DKRow(DKKeyInteractionCommentStyle, @"ic_comment_outlined_20"),
                    DKRow(DKKeyInteractionFavoriteStyle, @"ic_module_outlined_20"),
                    DKRow(DKKeyInteractionShareStyle, @"ic_module_outlined_20"),
                ]),
                DKSectionWithFooter(@"自定义图片", @"支持 PNG 与 SVG。PNG 建议 108×108 像素、透明底；SVG 按画布等比显示。点赞、收藏的两种状态分别设置，未设置的状态保持抖音原样。", @[
                    DKRow(DKKeyInteractionLikeBeforeIcon, @"ic_module_outlined_20"),
                    DKRow(DKKeyInteractionLikeAfterIcon, @"ic_module_outlined_20"),
                    DKRow(DKKeyInteractionCommentIcon, @"ic_comment_outlined_20"),
                    DKRow(DKKeyInteractionFavoriteBeforeIcon, @"ic_module_outlined_20"),
                    DKRow(DKKeyInteractionFavoriteAfterIcon, @"ic_module_outlined_20"),
                    DKRow(DKKeyInteractionShareIcon, @"ic_module_outlined_20"),
                ]),
            ]),
            DKPage(@"昵称文案", @"ic_text_outlined_20", @[
                DKSection(@"透明度", @[
                    DKRow(DKKeyNicknameAlpha, @"ic_user_outlined_20"),
                    DKRow(DKKeyDescriptionAlpha, @"ic_text_outlined_20"),
                ]),
                DKSection(@"缩放", @[
                    DKRow(DKKeyNicknameScale, @"ic_user_outlined_20"),
                    DKRow(DKKeyDescriptionScale, @"ic_text_outlined_20"),
                ]),
                DKSection(@"位置", @[
                    DKRow(DKKeyInfoOffset, @"ic_doublearrowup_outlined_20"),
                ]),
            ]),
        ]),
        DKSectionWithFooter(@"位置微调", @"手动上移进度条、图片指示器与底部相关栏目，避免与 Dock 或文案重叠。", @[
            DKRow(DKKeyProgressOffset, @"ic_doublearrowup_outlined_20"),
            DKRow(DKKeyStoryIndicatorOffset, @"ic_doublearrowup_outlined_20"),
            DKRow(DKKeyRelatedBarOffset, @"ic_doublearrowup_outlined_20"),
        ]),
    ]);

    DKSettingsPage *glass = [[DKSettingsPage alloc] initWithTitle:@"液态玻璃 (iOS26+)"
                                                             icon:@"ic_rectangleonrectangleup_outlined_20"
                                                       identifier:DKKeySettingsPageGlass
                                                         sections:@[
        DKSection(@"设备姿态", @[
            DKRow(DKGlassMotionSettingsKey, @"ic_switch_outlined"),
        ]),
        DKSection(@"顶栏", @[
            DKRow(DKKeyTopBarGlass, @"ic_module_outlined_20"),
            DKRow(DKKeyTopBarSelectedStyle, @"ic_magic_outlined_20"),
            DKRow(DKKeyTopBarGlassHeight, @"ic_zoomout_outlined_20"),
            DKRow(DKKeyTopBarGlassLength, @"ic_zoomoutrectangle_outlined"),
            DKRow(DKKeyTopBarGlassCollapse, @"ic_squaresplit_outlined_20"),
            DKRow(DKKeyTopBarSiriaiHideLine, @"ic_squaresplit_outlined_20"),
        ]),
        DKSection(@"底栏", @[
            DKRow(DKKeyGlassTabBar, @"ic_module_outlined_20"),
            DKRow(DKKeyGlassTabBarSelectedStyle, @"ic_magic_outlined_20"),
            DKRow(DKKeyGlassTabBarSelectedInk, @"ic_magic_outlined_20"),
            DKRow(DKKeyGlassTabBarCapsuleHeight, @"ic_zoomout_outlined_20"),
            DKRow(DKKeyGlassTabBarCapsuleLength, @"ic_zoomoutrectangle_outlined"),
            DKRow(DKKeyGlassTabBarPlusSize, @"ic_camera_outlined"),
            DKRow(DKKeyGlassTabBarCollapse, @"ic_squaresplit_outlined_20"),
            DKRow(DKKeySiriaiHideLine, @"ic_squaresplit_outlined_20"),
            DKRow(DKKeyGlassTabBarCollapseHideDot, @"ic_bellslash_outlined"),
            DKRow(DKKeyDockVelocityAdaptiveSpeed, @"ic_playertime_outlined_20"),
            DKRow(DKKeyGlassTabBarPadPosition, @"ic_squaresplit_outlined_20"),
        ]),
        DKSection(@"清屏播放", @[
            DKRow(DKKeyPureControlsGlassStyle, @"ic_magic_outlined_20"),
        ]),
        DKSection(@"音频可视化", @[
            DKRow(DKKeyAudioVizPosition, @"ic_playbackquaver_outlined"),
            DKRow(DKKeyAudioVizStyle, @"ic_squaretriangle_outlined_20"),
        ]),
        DKSection(@"分享面板", @[
            DKRow(DKKeySharePanelGlass, @"ic_share_outlined"),
            DKRow(DKKeySharePanelFloatingSheet, @"ic_share_outlined"),
            DKRow(DKKeyHideShareSuccessTip, @"ic_share_outlined"),
        ]),
        DKSection(@"图文详情页", @[
            DKRow(DKKeyNoteDetailGlass, @"ic_image_outlined_20"),
        ]),
        DKSection(@"听抖音", @[
            DKRow(DKKeyListenFeedGlass, @"ic_playbackquaver_outlined"),
        ]),
        DKSection(@"长按菜单", @[
            DKRow(DKKeyFeedMenuGlass, @"ic_squaresplit_outlined_20"),
            DKRow(DKKeyFeedMenuFloatingSheet, @"ic_squaresplit_outlined_20"),
        ]),
        DKSection(@"应用内通知", @[
            DKRow(DKKeyInnerNotiGlass, @"ic_msg_outlined_20"),
            DKRow(DKKeyInnerNotiCorner, @"ic_circletop_outlined"),
            DKRow(DKKeyTipsGlass, @"ic_msg_outlined_20"),
            DKRow(DKKeyMediaSaveGlass, @"ic_boxarrowdown_outlined"),
        ]),
    ]];

    DKSettingsPage *enhance = DKPage(@"播放与画质", @"ic_video_outlined_20", @[
        DKSection(@"智能播放与信息", @[
            DKRow(DKSmartPlaybackSettingsKey, @"ic_playertime_outlined_20"),
            DKRow(DKKeyAutoPlay, @"ic_playerarrow_outlined"),
            DKRow(DKKeyAutoPlayLiveIdle, @"ic_clock_outlined_20"),
            DKRow(DKMediaInfoExportSettingsKey, @"ic_text_outlined_20"),
        ]),
        DKSection(@"一键清屏", @[
            DKRow(DKKeyPlaybackClearButton, @"ic_fullscreen_outlined_16"),
            DKRow(DKKeyPlaybackClearButtonSize, @"ic_doublearrowup_outlined_20"),
            DKRow(DKKeyPlaybackClearButtonIcon, @"ic_fullscreen_outlined_16"),
            DKRow(DKKeyPlaybackClearHideDanmaku, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeyPlaybackClearRemoveProgress, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeyPlaybackClearHideProgress, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeyPlaybackClearHideSlider, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeyPlaybackClearHideChapter, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeyPlaybackClearHideBottom, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeyPlaybackClearHideSpeed, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeyPlaybackClearHideButton, @"ic_eyeslash_outlined_20"),
        ]),
        DKSection(@"视频", @[
            DKRow(DKKeyVideoFullscreen, @"ic_fullscreen_outlined_16"),
            DKRow(DKKeyVideoDefaultQuality, @"ic_video_outlined_20"),
            DKPage(@"自适应 HDR 控件增强", @"ic_video_outlined_20", @[
                DKSectionWithFooter(@"自动亮度补偿", @"iOS 26 及以上，视频实际以 HDR 播放且屏幕有亮度余量时生效。关闭后保留下方选择。", @[
                    DKRow(DKKeyHDRMaster, @"ic_switch_outlined"),
                ]),
                DKSection(@"增强范围", @[
                    DKRow(DKKeyHDRActions, @"ic_msgheart_outlined_20"),
                    DKRow(DKKeyHDRCounts, @"ic_text_outlined_20"),
                    DKRow(DKKeyHDRInfo, @"ic_video_outlined_20"),
                    DKRow(DKKeyHDRFollow, @"ic_userplus_outlined_20"),
                    DKRow(DKKeyHDRProgress, @"ic_playertime_outlined_20"),
                    DKRow(DKKeyHDRTop, @"ic_magic_outlined_20"),
                    DKRow(DKKeyHDRDockIcons, @"ic_module_outlined_20"),
                    DKRow(DKKeyHDRDockText, @"ic_text_outlined_20"),
                ]),
            ]),
            DKRow(DKKeyVideoOriginalWifiOnly, @"ic_switch_outlined"),
            DKRow(DKKeyProgressAlwaysVisible, @"ic_playertime_outlined_20"),
            DKRow(DKKeyProgressPlayedOnly, @"ic_playerarrow_outlined"),
            DKRow(DKKeyProgressHideThumb, @"ic_playerarrow_outlined"),
            DKRow(DKKeyProgressTimeStyle, @"ic_clock_outlined_20"),
            DKRow(DKKeyBlockFeedNowPlaying, @"ic_playbackquaver_outlined"),
            DKPage(@"发布时间与地区", @"ic_clock_outlined_20", @[
                DKSection(@"显示内容", @[
                    DKRow(DKKeyPublishTimeEnabled, @"ic_clock_outlined_20"),
                    DKRow(DKKeyPublishLocationEnabled, @"ic_location_outlined_20"),
                        DKRow(DKKeyPublishInsPosition, @"ic_clock_outlined_20"),
                ]),
                DKSectionWithFooter(@"主页作品", @"主页三列封面在点赞上方显示时间与地区；双列卡片把时间与地区并成两行，与点赞数同一行。", @[
                    DKRow(DKKeyProfileHideRelativeTime, @"ic_clock_outlined_20"),
                    DKRow(DKKeyProfilePublishTime, @"ic_clock_outlined_20"),
                    DKRow(DKKeyProfilePublishLocation, @"ic_location_outlined_20"),
                ]),
                DKSection(@"文字颜色", @[
                    DKNotedPage(@"文字颜色", @"ic_magic_outlined_20", DKKeyPublishTextColors,
                                @"时间文字与地区文字使用独立的颜色配置。仅在「显示具体发布时间」或「显示发布地区」任一项开启时可用；颜色功能默认关闭。", @[
                        DKSection(@"时间文字", @[
                            DKRow(DKKeyPublishTimeColorEnabled, @"ic_text_outlined_20"),
                            DKRow(DKKeyPublishTimeColorMode, @"ic_magic_outlined_20"),
                        ]),
                        DKSection(@"时间固定颜色", @[
                            DKRow(DKKeyPublishTimeFixedColor, @"ic_pensketch_outlined_20"),
                            DKRow(DKKeyPublishTimeHexColor, @"ic_text_outlined_20"),
                        ]),
                        DKSection(@"时间自定义渐变", @[
                            DKRow(DKKeyPublishTimeGradientColors, @"ic_magic_outlined_20"),
                        ]),
                        DKSection(@"地区文字", @[
                            DKRow(DKKeyPublishLocationColorEnabled, @"ic_location_outlined_20"),
                            DKRow(DKKeyPublishLocationColorMode, @"ic_magic_outlined_20"),
                        ]),
                        DKSection(@"地区固定颜色", @[
                            DKRow(DKKeyPublishLocationFixedColor, @"ic_pensketch_outlined_20"),
                            DKRow(DKKeyPublishLocationHexColor, @"ic_text_outlined_20"),
                        ]),
                        DKSectionWithFooter(@"地区自定义渐变", @"时间文字与地区文字分别保存颜色配置，互不覆盖。置灰的设置保留存值，切回对应模式后继续使用。随机颜色按作品生成，不是逐帧动画。", @[
                            DKRow(DKKeyPublishLocationGradientColors, @"ic_magic_outlined_20"),
                        ]),
                    ]),
                ]),
                DKSectionWithFooter(@"国外地区解析", @"国外地区解析使用 GeoNames 地名服务：先注册免费账号，再在账户管理页面启用 Free Web Services，然后在「国外解析账号」中填写用户名，无需提供密码。", @[
                    DKRow(DKKeyGeoNamesUsername, @"ic_user_outlined_20"),
                    DKRow(DKKeyGeoNamesRegister, @"ic_userplus_outlined_20"),
                    DKRow(DKKeyGeoNamesWebServices, @"ic_switch_outlined"),
                ]),
            ]),
        ]),
    ]);

    DKSettingsPage *gestures = DKPage(@"手势与动效", @"ic_switch_outlined", @[
        DKSection(@"显示与流畅度", @[
            DKRow(DKKeyGlobalHighRefreshRate, @"ic_switch_outlined"),
            DKRow(DKKeyInteractionAnimations, @"ic_switch_outlined"),
            DKRow(DKKeyFeedSmoothContinuousScroll, @"ic_doublearrowup_outlined_20"),
            DKRow(DKKeyCustomVideoSwitchSpeedEnabled, @"ic_playertime_outlined_20"),
            DKRow(DKKeyCustomVideoSwitchSpeedCentiseconds, @"ic_clock_outlined_20"),
        ]),
        DKSection(@"手势", @[
            DKRow(DKKeyDoubleTapOpenComment, @"ic_comment_outlined_20"),
            DKRow(DKKeyLongPressCopyNickname, @"ic_user_outlined_20"),
            DKRow(DKKeyLongPressCopyDescription, @"ic_text_outlined_20"),
            DKRow(DKKeyLeftSwipeProfileDefaultWorks, @"ic_personcircleclean_outlined_20"),
        ]),
        DKSection(@"长按菜单", @[
            DKRow(DKKeyFeedMenuNoPanel, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeyFeedMenu, @"ic_video_outlined_20"),
        ]),
    ]);

    DKSettingsPage *media = DKPage(@"媒体保存", @"ic_boxarrowdown_outlined", @[
        DKSection(@"作品长按面板", @[
            DKRow(DKKeyMediaSaveVideo, @"ic_video_outlined_20"),
            DKRow(DKKeyMediaSaveVideoCodec, @"ic_gearsimplify_outlined_20"),
            DKRow(DKKeyMediaSaveCurrentImage, @"ic_image_outlined_20"),
            DKRow(DKKeyMediaSaveAllImages, @"ic_playsquarestack_outlined_20"),
            DKRow(DKKeyMediaSaveCover, @"ic_image_outlined"),
            DKRow(DKKeyMediaSaveMusic, @"ic_quaver_outlined_20"),
        ]),
        DKSection(@"评论区", @[
            DKRow(DKKeyMediaSaveComment, @"ic_comment_outlined_20"),
            DKRow(DKKeyMediaSaveCommentSticker, @"ic_emoji_outlined_20"),
            DKRow(DKKeyCommentImageNoWatermark, @"ic_removeimage_outlined_20"),
            DKRow(DKKeyCommentLivePhotoNoWatermark, @"ic_livephoto_outlined_20"),
        ]),
        DKSection(@"私信与表情面板", @[
            DKRow(DKKeyMediaSaveChatSticker, @"ic_msg_outlined_20"),
        ]),
        DKSection(@"反馈", @[
            DKRow(DKKeyMediaSaveHaptic, @"ic_bell_outlined_20"),
        ]),
    ]);

    DKSettingsPage *filter = DKPage(@"内容过滤", @"ic_funnel_outlined_20", @[
        DKSection(@"智能过滤", @[
            DKRow(DKSmartFeedSettingsKey, @"ic_funnel_outlined_20"),
        ]),
        DKSection(@"首页推荐", @[
            DKRow(DKKeyFilterLowLikes, @"ic_thumbsdown_outlined_20"),
            DKRow(DKKeyMinimumLikes, @"ic_thumbsup_outlined_20"),
            DKRow(DKKeyRemoveRecommendedLive, @"ic_tv_outlined_20"),
            DKRow(DKKeyFilterRecommendedMusic, @"ic_quaver_outlined_20"),
            DKRow(DKKeyFilterRecommendedArticle, @"ic_text_outlined_20"),
            DKRow(DKKeyFilterRecommendedMerchantNote, @"ic_location_outlined_20"),
        ]),
        DKSection(@"特殊卡片", @[
            DKRow(DKKeyFilterRecommendedSpecialCard, @"ic_squaresplit_outlined_20"),
            DKRow(DKKeyFilterRecommendedHotspot, @"ic_fire_outlined_20"),
            DKRow(DKKeyFilterRecommendedCreation, @"ic_cameralogo_outlined_20"),
            DKRow(DKKeyFilterRecommendedEcommerce, @"ic_bag_outlined_20"),
            DKRow(DKKeyFilterRecommendedGame, @"ic_squaretriangle_outlined_20"),
            DKRow(DKKeyFilterRecommendedSocial, @"ic_userplus_outlined_20"),
            DKRow(DKKeyFilterRecommendedInterest, @"ic_star_outlined_20"),
            DKRow(DKKeyFilterRecommendedMicroApp, @"ic_module_outlined_20"),
        ]),
        DKSection(@"广告", @[
            DKRow(DKKeyFilterAds, @"ic_ad_outlined_20"),
        ]),
    ]);

    DKSettingsPage *tools = DKPage(@"快捷入口与调试", @"ic_gearsimplify_outlined_20", @[
        DKSection(@"快捷入口", @[
            DKRow(DKKeyProfileSettingsEntry, @"ic_gearsimplify_outlined_20"),
            DKRow(DKKeyProfileSettingsEntryPosition, @"ic_location_outlined_20"),
            DKRow(DKKeyProfileSettingsEntryName, @"ic_text_outlined_20"),
        ]),
        DKSection(@"日志与调试", @[
            DKRow(DKKeyDebugInspectorEnabled, @"ic_text_outlined_20"),
            DKRow(DKKeyDebugExportLog, @"ic_phonearrowup_outlined_20"),
            DKRow(DKKeyDebugAudioProbeEnabled, @"ic_sound_outlined_20"),
        ]),
        DKSection(@"高级", @[
            DKRow(DKKeyAdjustRangeExtended, @"ic_fullscreen_outlined_16"),
        ]),
    ]);

    DKSettingsPage *backup = DKPage(@"备份与恢复", @"ic_memorycard_outlined_20", @[
        DKSectionWithFooter(@"备份与恢复",
            @"备份所有设置和自定义拍摄图标。卸载抖音后插件设置会一起清空，请把备份存到「文件」App 或其他设备。", @[
            DKRow(DKKeyBackupExport, @"ic_phonearrowup_outlined_20"),
            DKRow(DKKeyBackupRestore, @"ic_circlearrowin_outlined_20"),
            DKRow(DKKeyBackupUndo, @"ic_arrowcircleleft_outlined_16"),
        ]),
        DKSectionWithFooter(@"重置", @"所有设置回到默认，自定义图标一起清除；重置前会自动快照，可以撤销。", @[
            DKRow(DKKeyBackupReset, @"ic_trash_outlined_20"),
        ]),
    ]);

    DKSettingsPage *playback = DKPage(@"播放页", @"ic_eyeslash_outlined_20", @[
        DKSection(@"播放与显示", @[
            DKRow(DKKeyPlaybackHidePauseRecognition, @"ic_videosearch_outlined_20"),
            enhance, playbackLook,
        ]),
        DKSection(@"分享", @[
            DKRow(DKKeyShareMenu, @"ic_share_outlined"),
            DKRow(DKKeyInsShareHideClose, @"ic_eyeslash_outlined_20"),
        ]),
        DKSection(@"播放页元素", @[
            DKRow(DKKeyPlaybackFullscreenMode, @"ic_fullscreen_outlined_16"),
            DKRow(DKKeyPlaybackDanmakuMode, @"ic_comment_outlined_20"),
            DKRow(DKKeyPlaybackHideVideoAIEntrance, @"ic_magic_outlined_20"),
            DKRow(DKKeyPlaybackRemoveTopicSticker, @"ic_tag_outlined_20"),
            DKRow(DKKeyDoubleColumnRemoveCopilot, @"ic_magic_outlined_20"),
            DKRow(DKKeyHideFavoriteSuccessToast, @"ic_star_outlined_20"),
        ]),
        DKSection(@"作品详情页", @[
            DKRow(DKKeyDetailReturnMode, @"ic_arrowleft_outlined_20"),
            DKRow(DKKeyDetailSearchMode, @"ic_videosearch_outlined_20"),
            DKRow(DKKeyDetailHideBottomBar, @"ic_xmark_outlined_20"),
        ]),
        DKSection(@"昵称上方标签", @[
            DKRow(DKKeyPlaybackAnchorsPage, @"ic_tag_outlined_20"),
        ]),
        DKSection(@"文案上方", @[
            DKRow(DKKeyPlaybackOtherUserRecommendMode, @"ic_user_outlined_20"),
            DKRow(DKKeyPlaybackFriendRecommendMode, @"ic_user_outlined_20"),
            DKRow(DKKeyPlaybackFriendShareMode, @"ic_share_outlined"),
            DKRow(DKKeyPlaybackSelectedMode, @"ic_magic_outlined_20"),
            DKRow(DKKeyPlaybackStoreMode, @"ic_module_outlined_20"),
        ]),
        DKSection(@"昵称右侧", @[
            DKRow(DKKeyPlaybackChapterHighlightsMode, @"ic_text_outlined_20"),
            DKRow(DKKeyPlaybackCoCreatorMode, @"ic_personcircleclean_outlined_20"),
            DKRow(DKKeyPlaybackSlidesTagMode, @"ic_image_outlined_20"),
            DKRow(DKKeyPlaybackArticleTagMode, @"ic_text_outlined_20"),
        ]),
        DKSection(@"文案下方", @[
            DKRow(DKKeyPlaybackRiskNoticeMode, @"ic_text_outlined_20"),
            DKRow(DKKeyPlaybackMusicInfoMode, @"ic_quaver_outlined_20"),
            DKRow(DKKeyPlaybackQuickReplyMode, @"ic_msg_outlined_20"),
        ]),
        DKSection(@"底部相关栏目", @[
            DKRow(DKKeyPlaybackBottomBarsPage, @"ic_collection_outlined_20"),
        ]),
        DKSectionWithFooter(@"直播预览", @"刷到直播间预览画面时，控制「点击进入直播间」引导按钮及旁侧旋转按钮的显示或隐藏。", @[
            DKRow(DKKeyLiveHideEnterRoomButton, @"ic_tv_outlined_20"),
            DKRow(DKKeyLiveHideRotateButton, @"ic_fullscreen_outlined_16"),
        ]),
    ]);

    DKSettingsPage *comments = DKPage(@"评论区", @"ic_comment_outlined_20", @[
        DKSection(@"外观与输入框", @[
            DKRow(DKKeyCommentGlass, @"ic_comment_outlined_20"),
            DKRow(DKKeyCommentFloatingSheet, @"ic_comment_outlined_20"),
            DKRow(DKKeyCommentReplyBottomBarMode, @"ic_comment_outlined_20"),
            DKRow(DKKeyCommentFloatingInputBar, @"ic_comment_outlined_20"),
            DKRow(DKKeyCommentFloatingEditCard, @"ic_comment_outlined_20"),
            DKRow(DKKeyCommentInsRedSendButton, @"ic_comment_outlined_20"),
        ]),
        DKSection(@"长按与复制", @[
            DKRow(DKKeyCommentMenu, @"ic_comment_outlined_20"),
            DKRow(DKKeyCommentCopyWithoutName, @"ic_text_outlined_20"),
        ]),
        DKSection(@"评论区顶部标签", @[
            DKRow(DKKeyCommentDisableLunaAnchor, @"ic_quaver_outlined_20"),
            DKRow(DKKeyCommentDisableCountHeader, @"ic_comment_outlined_20"),
            DKRow(DKKeyCommentRemoveAllTopTags, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeyCommentSearchAnchorMode, @"ic_videosearch_outlined_20"),
            DKRow(DKKeyCommentLunaAnchorMode, @"ic_quaver_outlined_20"),
            DKRow(DKKeyCommentLocationMode, @"ic_location_outlined_20"),
            DKRow(DKKeyCommentGameAnchorMode, @"ic_tag_outlined_20"),
            DKRow(DKKeyCommentSeriesAnchorMode, @"ic_collection_outlined_20"),
            DKRow(DKKeyCommentDramaAnchorMode, @"ic_video_outlined_20"),
        ]),
        DKSection(@"评论区分页", @[
            DKRow(DKKeyCommentDisableAIParse, @"ic_magic_outlined_20"),
            DKRow(DKKeyCommentRemoveAllTabs, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeyCommentAIParseMode, @"ic_magic_outlined_20"),
            DKRow(DKKeyCommentPlayerDiscussionMode, @"ic_bubbletwo_outlined_20"),
            DKRow(DKKeyCommentStoreReviewMode, @"ic_star_outlined_20"),
            DKRow(DKKeyCommentDramaReviewMode, @"ic_star_outlined_20"),
        ]),
        DKSection(@"评论区元素", @[
            DKRow(DKKeyCommentHideFullScreenButton, @"ic_fullscreen_outlined_16"),
            DKRow(DKKeyCommentHideCloseButton, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeyRemoveCommentSurvey, @"ic_emoji_outlined_20"),
        ]),
        DKSection(@"评论区图片", @[
            DKRow(DKKeyCommentMediaCleanBottomBar, @"ic_image_outlined_20"),
        ]),
    ]);

    DKSettingsPage *messages = DKPage(@"消息与聊天", @"ic_msg_outlined_20", @[
        DKSection(@"自动续火花", @[
            DKRow(DKKeyFlameSettings, @"ic_fire_outlined_20"),
        ]),
        DKSection(@"聊天外观", @[
            DKRow(DKKeyChatInputGlass, @"ic_msg_outlined_20"),
            DKNotedPage(@"聊天页顶栏自定义", @"ic_rectangleportraitmagic_outlined_20", DKKeyChatTopCustomPage,
                        @"调整聊天页顶栏的模糊效果与头像信息排列，需先开启「聊天页液态玻璃」。", @[
                DKSection(@"模糊", @[
                    DKRow(DKKeyChatTopBlur, @"ic_rectangleportraitwater_outlined_20"),
                ]),
                DKSection(@"头像与信息", @[
                    DKRow(DKKeyChatTopCenter, @"ic_personcircle_outlined"),
                    DKRow(DKKeyChatTopStreakPosition, @"ic_fire_outlined_20"),
                    DKRow(DKKeyChatTopOnlinePosition, @"ic_user_outlined_20"),
                ]),
            ]),
        ]),
        DKSection(@"顶栏", @[
            DKRow(DKKeyMessageSideBarMode, @"ic_hamburgernut_outlined_20"),
            DKRow(DKKeyMessageSlotMode, @"ic_bag_outlined_20"),
            DKRow(DKKeyMessageSearchMode, @"ic_videosearch_outlined_20"),
            DKRow(DKKeyMessagePlusMode, @"ic_pluscircle_outlined_20"),
        ]),
        DKSection(@"列表顶部", @[
            DKRow(DKKeyMessageHideAvatarRow, @"ic_personcircleclean_outlined_20"),
            DKRow(DKKeyMessageDailyMode, @"ic_clock_outlined_20"),
            DKRow(DKKeyMessageFriendAvatarMode, @"ic_personcircleclean_outlined_20"),
            DKRow(DKKeyMessageInteractionMode, @"ic_msgheart_outlined_20"),
        ]),
        DKSection(@"聊天页", @[
            DKRow(DKKeyChatRemoveEmojiSuggestions, @"ic_emoji_outlined_20"),
            DKRow(DKKeyChatPlayEntryMode, @"ic_squaresplit_outlined_20"),
            DKRow(DKKeyChatRemovePlusPhotos, @"ic_removeimage_outlined_20"),
            DKRow(DKKeyChatRemoveBack, @"ic_arrowleft_outlined_20"),
            DKRow(DKKeyChatRemoveUnread, @"ic_msg_outlined_20"),
            DKRow(DKKeyChatRemoveOnline, @"ic_user_outlined_20"),
            DKRow(DKKeyChatRemoveCall, @"ic_phoneup_outlined"),
            DKRow(DKKeyChatRemoveMenu, @"ic_hamburgernut_outlined_20"),
            DKRow(DKKeyChatGroupZoneNoAutoExpand, @"ic_hamburgeruparrow_outlined_20"),
        ]),
    ]);

    DKSettingsPage *search = DKPage(@"搜索页", @"ic_videosearch_outlined_20", @[
        DKSection(@"搜索框与输入栏", @[
            DKRow(DKKeySearchBarGlassStyle, @"ic_videosearch_outlined_20"),
            DKRow(DKKeySearchVideoInputStyle, @"ic_comment_outlined_20"),
        ]),
        DKSection(@"搜索历史", @[
            DKRow(DKKeySearchRemoveHistory, @"ic_eyeslash_outlined_20"),
        ]),
        DKSection(@"推荐与榜单", @[
            DKRow(DKKeySearchRemoveGuess, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeySearchRemoveAllRanks, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeySearchRemoveRankFooter, @"ic_eyeslash_outlined_20"),
        ]),
        DKSection(@"输入入口", @[
            DKRow(DKKeySearchRemoveVoice, @"ic_eyeslash_outlined_20"),
            DKRow(DKKeySearchRemoveAIButton, @"ic_magic_outlined_20"),
            DKRow(DKKeySearchCameraMode, @"ic_cameralogo_outlined_20"),
        ]),
    ]);

    DKSettingsPage *friends = DKPage(@"好友页", @"ic_user_outlined_20", @[
        DKSection(@"顶栏", @[
            DKRow(DKKeyFriendAvatarEntryMode, @"ic_userplus_outlined_20"),
            DKRow(DKKeyFriendDailyMode, @"ic_clock_outlined_20"),
            DKRow(DKKeyFriendButtonMode, @"ic_userswitch_outlined_20"),
        ]),
        DKSection(@"作品", @[
            DKRow(DKKeyFriendRelationTagMode, @"ic_tag_outlined_20"),
            DKRow(DKKeyFriendStoryTagMode, @"ic_tag_outlined_20"),
            DKRow(DKKeyFriendFollowTagMode, @"ic_tag_outlined_20"),
            DKRow(DKKeyFriendFastReplyMode, @"ic_msg_outlined_20"),
            DKRow(DKKeyFriendSendMessageMode, @"ic_airplane_outlined_20"),
        ]),
        DKSection(@"内容", @[
            DKRow(DKKeyFriendRemoveRecommendCard, @"ic_user_outlined_20"),
        ]),
    ]);

    DKSettingsPage *profile = DKPage(@"个人主页", @"ic_personcircleclean_outlined_20", @[
        DKSection(@"顶栏", @[
            DKRow(DKKeyProfileAddFriendMode, @"ic_userplus_outlined_20"),
            DKRow(DKKeyProfileVisitorMode, @"ic_user_outlined_20"),
            DKRow(DKKeyProfileSearchMode, @"ic_videosearch_outlined_20"),
            DKRow(DKKeyProfileSideBarMode, @"ic_hamburgernut_outlined_20"),
        ]),
        DKSection(@"头像与昵称", @[
            DKRow(DKKeyProfileAvatarPlusMode, @"ic_pluscircle_outlined_20"),
            DKRow(DKKeyProfileSwitchAccountMode, @"ic_userswitch_outlined_20"),
            DKRow(DKKeyProfileCapsuleMode, @"ic_magic_outlined_20"),
        ]),
        DKSection(@"数据与按钮", @[
            DKRow(DKKeyProfileStatsMode, @"ic_module_outlined_20"),
            DKRow(DKKeyProfileEditMode, @"ic_pensketch_outlined_20"),
        ]),
        DKSection(@"功能区", @[
            DKRow(DKKeyProfileRemoveServiceArea, @"ic_squaresplit_outlined_20"),
            DKRow(DKKeyProfileHidePrivateWorks, @"ic_video_outlined_20"),
            DKRow(DKKeyProfileHideMixManager, @"ic_squaresplit_outlined_20"),
        ]),
        DKSection(@"内容", @[
            DKRow(DKKeyProfileGuideBannerMode, @"ic_cameralogo_outlined_20"),
            DKRow(DKKeyProfileHideUGCGuide, @"ic_user_outlined_20"),
        ]),
        DKSection(@"分页", @[
            DKRow(DKKeyProfileRemovePostTab, @"ic_video_outlined_20"),
            DKRow(DKKeyProfileRemoveDailyTab, @"ic_clock_outlined_20"),
            DKRow(DKKeyProfileRemoveFavoriteTab, @"ic_star_outlined_20"),
            DKRow(DKKeyProfileRemoveLikeTab, @"ic_msgheart_outlined_20"),
            DKRow(DKKeyProfileRemoveFootprintTab, @"ic_location_outlined_20"),
        ]),
    ]);

    DKSettingsLink *version = [[DKSettingsLink alloc] initWithTitle:@"版本信息"
                                                               icon:@"ic_magic_outlined_20"
                                                             action:DKSettingsLinkVersion];
    DKSettingsLink *author = [[DKSettingsLink alloc] initWithTitle:@"作者信息"
                                                               icon:@"ic_personcircleclean_outlined_20"
                                                             action:DKSettingsLinkAuthor];

    return @[
        // 首页首组由表头按页面排版，搜索索引和跳转仍使用这一份页面定义。
        DKSection(@"按页面", @[ playback, comments, messages, search, friends, profile ]),
        DKSection(@"外观与导航", @[
            DKRow(DKKeyAppearanceFollowMode, @"ic_magic_outlined_20"),
            insStyle, glass, dock, interface,
        ]),
        DKSection(@"内容与操作", @[ filter, gestures, media ]),
        DKSection(@"管理", @[ backup, tools ]),
        [[DKSettingsSection alloc] initWithHeader:@"关于" footer:kDKDisclaimer
                                             rows:@[ version, author ]],
    ];
}

NSArray<DKSettingsSection *> *DKSettingsLayoutMain(void) {
    static NSArray<DKSettingsSection *> *main;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ main = DKBuildMain(); });
    return main;
}

static void DKCollectCategory(NSArray *sections, NSInteger category, NSMutableDictionary<NSString *, NSNumber *> *out,
                              NSUInteger depth) {
    if (depth > 8) return;
    for (DKSettingsSection *section in sections) {
        for (id row in section.rows) {
            NSString *identifier = nil;
            if ([row isKindOfClass:DKSettingsRow.class]) identifier = ((DKSettingsRow *)row).key;
            else if ([row isKindOfClass:DKSettingsPage.class]) identifier = ((DKSettingsPage *)row).identifier;
            else if ([row isKindOfClass:DKSettingsLink.class]) identifier = ((DKSettingsLink *)row).title;
            if (identifier.length && !out[identifier]) out[identifier] = @(category);
            if ([row isKindOfClass:DKSettingsPage.class]) {
                DKCollectCategory(((DKSettingsPage *)row).sections, category, out, depth + 1);
            }
        }
    }
}

NSInteger DKSettingsLayoutCategoryIndex(NSString *identifier) {
    static NSDictionary<NSString *, NSNumber *> *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary<NSString *, NSNumber *> *table = [NSMutableDictionary dictionary];
        NSInteger category = 0;
        // 一级页上每个入口（子页 / 动作）各算一个分类，子页里的全部行继承它的分类色。
        for (DKSettingsSection *section in DKSettingsLayoutMain()) {
            for (id row in section.rows) {
                NSString *identifier = nil;
                if ([row isKindOfClass:DKSettingsRow.class]) identifier = ((DKSettingsRow *)row).key;
                else if ([row isKindOfClass:DKSettingsPage.class]) identifier = ((DKSettingsPage *)row).identifier;
                else if ([row isKindOfClass:DKSettingsLink.class]) identifier = ((DKSettingsLink *)row).title;
                if (identifier.length) table[identifier] = @(category);
                if ([row isKindOfClass:DKSettingsPage.class]) {
                    DKCollectCategory(((DKSettingsPage *)row).sections, category, table, 0);
                }
                category++;
            }
        }
        map = [table copy];
    });
    NSNumber *value = identifier ? map[identifier] : nil;
    return value ? value.integerValue : -1;
}

// 布局表里的每一行设置：键、所在子页标题、图标，按页面从上到下。
@interface DKSettingsLayoutEntry : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *pageTitle;
@property (nonatomic, copy) NSString *icon;
@end

@implementation DKSettingsLayoutEntry
@end

static void DKCollectEntries(NSArray<DKSettingsSection *> *sections, NSString *pageTitle,
                             NSMutableArray<DKSettingsLayoutEntry *> *entries) {
    for (DKSettingsSection *section in sections) {
        for (id row in section.rows) {
            if ([row isKindOfClass:DKSettingsRow.class]) {
                DKSettingsLayoutEntry *entry = [[DKSettingsLayoutEntry alloc] init];
                entry.key = ((DKSettingsRow *)row).key;
                entry.pageTitle = pageTitle;
                entry.icon = ((DKSettingsRow *)row).icon;
                [entries addObject:entry];
            } else if ([row isKindOfClass:DKSettingsPage.class]) {
                DKCollectEntries(((DKSettingsPage *)row).sections, ((DKSettingsPage *)row).title, entries);
            }
        }
    }
}

static NSArray<DKSettingsLayoutEntry *> *DKLayoutEntries(void) {
    static NSArray<DKSettingsLayoutEntry *> *entries;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray<DKSettingsLayoutEntry *> *list = [NSMutableArray array];
        DKCollectEntries(DKSettingsLayoutMain(), @"Dye", list);
        entries = [list copy];
    });
    return entries;
}

static DKSettingsLayoutEntry *DKLayoutEntry(NSString *key) {
    static NSDictionary<NSString *, DKSettingsLayoutEntry *> *byKey;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *map = [NSMutableDictionary dictionary];
        for (DKSettingsLayoutEntry *entry in DKLayoutEntries()) {
            if (!map[entry.key]) map[entry.key] = entry;
        }
        byKey = [map copy];
    });
    return key ? byKey[key] : nil;
}

NSArray<NSString *> *DKSettingsLayoutOrderedKeys(void) {
    static NSArray<NSString *> *ordered;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray<NSString *> *result = [NSMutableArray array];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        for (DKSettingsLayoutEntry *entry in DKLayoutEntries()) {
            if (entry.key.length && ![seen containsObject:entry.key]) {
                [seen addObject:entry.key];
                [result addObject:entry.key];
            }
        }
        ordered = [result copy];
    });
    return ordered;
}

NSSet<NSString *> *DKSettingsLayoutKeys(void) {
    static NSSet<NSString *> *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ keys = [NSSet setWithArray:DKSettingsLayoutOrderedKeys()]; });
    return keys;
}

NSString *DKSettingsLayoutPageTitle(NSString *key) {
    return DKLayoutEntry(key).pageTitle;
}

NSString *DKSettingsLayoutIcon(NSString *key) {
    return DKLayoutEntry(key).icon;
}

NSArray<NSString *> *DKSettingsLayoutRequires(NSString *key) {
    static NSDictionary<NSString *, NSArray<NSString *> *> *requires;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        requires = @{
            DKKeyRightRailSeparateGlass: @[ DKKeyRightRailGlass ],
            DKKeyTopBarSelectedStyle:    @[ DKKeyTopBarGlass ],
            DKKeyTopBarGlassHeight:      @[ DKKeyTopBarGlass ],
            DKKeyTopBarGlassLength:      @[ DKKeyTopBarGlass ],
            DKKeyTopBarGlassCollapse:    @[ DKKeyTopBarGlass ],
            DKKeyTopBarSiriaiHideLine:   @[ DKKeyTopBarGlassCollapse ],
            DKKeyGlassTabBarSelectedStyle: @[ DKKeyGlassTabBar ],
            DKKeyGlassTabBarSelectedInk: @[ DKKeyGlassTabBar ],
            DKKeyAudioVizPosition:       @[ DKKeyGlassTabBar ],
            DKKeyGlassTabBarPadPosition: @[ DKKeyGlassTabBar ],
            DKKeyGlassTabBarCapsuleHeight: @[ DKKeyGlassTabBar ],
            DKKeyGlassTabBarCapsuleLength: @[ DKKeyGlassTabBar ],
            DKKeyGlassTabBarPlusSize:    @[ DKKeyGlassTabBar ],
            DKKeyGlassTabBarCollapseHideDot: @[ DKKeyGlassTabBarCollapse ],
            DKKeySiriaiHideLine:        @[ DKKeyGlassTabBarCollapse ],
            DKKeyAudioVizStyle:          @[ DKKeyAudioVizPosition ],
            DKKeyInnerNotiCorner:        @[ DKKeyInnerNotiGlass ],
            DKKeyChatTopCustomPage:      @[ DKKeyChatInputGlass ],
            DKKeyChatTopBlur:            @[ DKKeyChatInputGlass ],
            DKKeyChatTopCenter:          @[ DKKeyChatInputGlass ],
            DKKeyChatTopStreakPosition:  @[ DKKeyChatTopCenter ],
            DKKeyChatTopOnlinePosition:  @[ DKKeyChatTopCenter ],
            DKKeyMinimumLikes:           @[ DKKeyFilterLowLikes ],
            DKKeyCustomVideoSwitchSpeedCentiseconds: @[ DKKeyCustomVideoSwitchSpeedEnabled ],
            DKKeyProfileSettingsEntryPosition: @[ DKKeyProfileSettingsEntry ],
            DKKeyProfileSettingsEntryName: @[ DKKeyProfileSettingsEntry ],
            DKKeyDanmakuColorMode: @[ DKKeyDanmakuColorEnabled ],
            DKKeyDanmakuFixedColor: @[ DKKeyDanmakuColorEnabled ],
            DKKeyDanmakuHexColor: @[ DKKeyDanmakuColorEnabled ],
            DKKeyDanmakuGradientColors: @[ DKKeyDanmakuColorEnabled ],
            DKKeyPublishTimeColorMode: @[ DKKeyPublishTimeColorEnabled ],
            DKKeyPublishTimeFixedColor: @[ DKKeyPublishTimeColorEnabled ],
            DKKeyPublishTimeHexColor: @[ DKKeyPublishTimeColorEnabled ],
            DKKeyPublishTimeGradientColors: @[ DKKeyPublishTimeColorEnabled ],
            DKKeyPublishLocationColorMode: @[ DKKeyPublishLocationColorEnabled ],
            DKKeyPublishLocationFixedColor: @[ DKKeyPublishLocationColorEnabled ],
            DKKeyPublishLocationHexColor: @[ DKKeyPublishLocationColorEnabled ],
            DKKeyPublishLocationGradientColors: @[ DKKeyPublishLocationColorEnabled ],
            DKKeyInsTopBarLayout: @[ DKKeyFeedStyleMode ],
            DKKeyInsTopBarFreeLeftSwipe: @[ DKKeyFeedStyleMode ],
            DKKeyInsTopLeftPublish: @[ DKKeyFeedStyleMode ],
            DKKeyInsHideTopSearch: @[ DKKeyFeedStyleMode ],
            DKKeyInsTopBarAutoHide: @[ DKKeyFeedStyleMode ],
            DKKeyInsVideoFullscreen: @[ DKKeyFeedStyleMode ],
            DKKeyInsBottomBlurMask: @[ DKKeyFeedStyleMode ],
            DKKeyInsRightIcons: @[ DKKeyFeedStyleMode ],
            DKKeyInsBtnLike: @[ DKKeyFeedStyleMode ],
            DKKeyInsBtnComment: @[ DKKeyFeedStyleMode ],
            DKKeyInsBtnRepost: @[ DKKeyFeedStyleMode ],
            DKKeyInsBtnShare: @[ DKKeyFeedStyleMode ],
            DKKeyInsBtnFavorite: @[ DKKeyFeedStyleMode ],
            DKKeyInsBtnMore: @[ DKKeyFeedStyleMode ],
            DKKeyInsMoreSheetStyle: @[ DKKeyFeedStyleMode ],
            DKKeyInsRightCleanAvatarMusic: @[ DKKeyFeedStyleMode ],
            DKKeyInsAuthorOverlay: @[ DKKeyFeedStyleMode ],
            DKKeyInsShowFollowButton: @[ DKKeyFeedStyleMode ],
            DKKeyInsShowRelatedBar: @[ DKKeyFeedStyleMode ],
            DKKeyInsCommentGrabber: @[ DKKeyFeedStyleMode ],
            DKKeyInsBottomDock: @[ DKKeyFeedStyleMode ],
            DKKeyInsDockRed: @[ DKKeyFeedStyleMode ],
            DKKeyInsDockRedTarget: @[ DKKeyFeedStyleMode, DKKeyInsDockRed ],
            DKKeyInsHomeTabTarget: @[ DKKeyFeedStyleMode ],
            DKKeyInsDockNoBackdrop: @[ DKKeyFeedStyleMode ],
            DKKeyInsPlayerControls: @[ DKKeyFeedStyleMode ],
            DKKeyInsHomeFeed: @[ DKKeyFeedStyleMode ],
            DKKeyInsMessagesUI: @[ DKKeyFeedStyleMode ],
            DKKeyInsProfileUI: @[ DKKeyFeedStyleMode ],
            DKKeyInsLikeAnimation: @[ DKKeyFeedStyleMode ],
            DKKeyInsDarkPalette: @[ DKKeyFeedStyleMode ],
            DKKeyInsHomeFeedImageOnly: @[ DKKeyFeedStyleMode ],
            DKKeyInsMessagesHideCompose: @[ DKKeyFeedStyleMode ],
            DKKeyInsMessagesHideSectionTitle: @[ DKKeyFeedStyleMode ],
            DKKeyInsMessagesHideStrangerEntry: @[ DKKeyFeedStyleMode ],
            DKKeyInsProfileHideAvatarPlus: @[ DKKeyFeedStyleMode ],
            DKKeyInsProfileHideNoteBubble: @[ DKKeyFeedStyleMode ],
            DKKeyInsProfileHideHeaderName: @[ DKKeyFeedStyleMode ],
            DKKeyInsProfileHideAddFriendBtn: @[ DKKeyFeedStyleMode ],
            DKKeyInsProfileFollowBtnColor: @[ DKKeyFeedStyleMode ],
            DKKeyInsProfileInfoPopoverStyle: @[ DKKeyFeedStyleMode ],
            DKKeyDebugExportLog:         @[ DKKeyDebugInspectorEnabled ],
            DKKeyDebugAudioProbeEnabled: @[ DKKeyDebugInspectorEnabled ],
        };
    });
    return (key ? requires[key] : nil) ?: @[];
}

NSArray<NSString *> *DKSettingsLayoutRequiresAny(NSString *key) {
    static NSDictionary<NSString *, NSArray<NSString *> *> *requires;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        requires = @{
            DKKeyGlassTabBarCollapse: @[ DKKeyGlassTabBar, DKKeyFeedStyleMode ],
            DKKeyDockVelocityAdaptiveSpeed: @[ DKKeyGlassTabBarCollapse, DKKeyTopBarGlassCollapse ],
            DKKeyPublishTextColors: @[ DKKeyPublishTimeEnabled, DKKeyPublishLocationEnabled ],
            DKKeyPublishInsPosition: @[ DKKeyPublishTimeEnabled, DKKeyPublishLocationEnabled ],
            DKKeyGeoNamesUsername: @[ DKKeyPublishLocationEnabled, DKKeyProfilePublishLocation ],
        };
    });
    return (key ? requires[key] : nil) ?: @[];
}

static DKSettingsBlocker *DKBlockOn(NSString *key, NSString *reason) {
    return [[DKSettingsBlocker alloc] initWithKey:key match:DKSettingsBlockerWhenOn value:0 reason:reason];
}

static DKSettingsBlocker *DKBlockEqual(NSString *key, NSInteger value, NSString *reason) {
    return [[DKSettingsBlocker alloc] initWithKey:key match:DKSettingsBlockerWhenEqual value:value reason:reason];
}

static DKSettingsBlocker *DKBlockNotEqual(NSString *key, NSInteger value, NSString *reason) {
    return [[DKSettingsBlocker alloc] initWithKey:key match:DKSettingsBlockerWhenNotEqual value:value reason:reason];
}

// 总开关：开启时子项锁定并按 shown 显示（子项的生效值由功能按总开关计算）。
static DKSettingsBlocker *DKBlockOnShowing(NSString *key, NSInteger shown, NSString *reason) {
    return [[DKSettingsBlocker alloc] initWithKey:key match:DKSettingsBlockerWhenOn value:0
                                           reason:reason shownValue:@(shown)];
}

static void DKAddMasterBlockers(NSMutableDictionary *table, NSString *master, NSArray<NSString *> *children,
                                NSInteger shown, NSString *reason) {
    for (NSString *child in children) {
        NSArray *existing = table[child] ?: @[];
        table[child] = [existing arrayByAddingObject:DKBlockOnShowing(master, shown, reason)];
    }
}

// 底栏文字：「单图标」不显示文字；该项被「移除底栏项目」移除时也无处显示。
static NSArray<DKSettingsBlocker *> *DKTitleBlockers(NSString *removalKey) {
    NSMutableArray<DKSettingsBlocker *> *list = [NSMutableArray arrayWithObject:
        DKBlockEqual(DKKeyTabBarStyle, 1, @"「单图标」样式不显示文字")];
    if (removalKey) [list addObject:DKBlockOn(removalKey, @"该项已在「移除底栏项目」中移除")];
    return list;
}

NSArray<DKSettingsBlocker *> *DKSettingsLayoutBlockers(NSString *key) {
    NSString *master = ([key hasPrefix:DKKeyPlaybackAnchorModePrefix]
        || [DKPlaybackCatalogLegacyKeys(DKPlaybackCatalogAnchors) containsObject:key]) ? DKKeyPlaybackAllAnchorsMode
        : ([key hasPrefix:DKKeyPlaybackBottomBarModePrefix]
        || [DKPlaybackCatalogLegacyKeys(DKPlaybackCatalogBottomBars) containsObject:key]) ? DKKeyPlaybackAllBottomBarsMode : nil;
    if (master) {
        NSString *title = [master isEqualToString:DKKeyPlaybackAllAnchorsMode] ? @"全部昵称上方标签" : @"全部底栏相关";
        return @[
            [[DKSettingsBlocker alloc] initWithKey:master match:DKSettingsBlockerWhenEqual value:1
                reason:[NSString stringWithFormat:@"已由「%@」统一隐藏", title] shownValue:@1],
            [[DKSettingsBlocker alloc] initWithKey:master match:DKSettingsBlockerWhenEqual value:2
                reason:[NSString stringWithFormat:@"已由「%@」统一移除", title] shownValue:@2],
        ];
    }

    static NSDictionary<NSString *, NSArray<DKSettingsBlocker *> *> *blockers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *removedPlus = @"拍摄按钮已在「移除底栏项目」中移除";
        NSMutableDictionary *table = [NSMutableDictionary dictionary];
        [table addEntriesFromDictionary:@{
            DKKeyPlaybackClearHideProgress: @[ DKBlockOn(DKKeyPlaybackClearRemoveProgress, @"已开启「清屏移除进度」，关闭后可保留拖动") ],
            DKKeySearchRemoveRankFooter: @[ DKBlockOn(DKKeySearchRemoveAllRanks, @"已移除全部榜单") ],
            DKKeyFeedSmoothContinuousScroll: @[ DKBlockOn(DKKeyCustomVideoSwitchSpeedEnabled, @"已开启「自定义切换视频动画速度」") ],
            DKKeyCommentFloatingInputBar: @[ DKBlockNotEqual(DKKeyCommentReplyBottomBarMode, 0, @"需先将「评论区回复底栏」设为「显示」") ],
            DKKeyPlaybackBottomBarTransparent: @[ DKBlockNotEqual(DKKeyPlaybackAllBottomBarsMode, 0, @"已由「全部底栏相关」统一隐藏或移除") ],
            DKKeyFeedMenu: @[ DKBlockOn(DKKeyFeedMenuNoPanel, @"已开启「长按不弹出长按面板」") ],
            DKKeyPlusStyle: @[ DKBlockOn(DKKeyHidePlusButton, removedPlus) ],
            DKKeyPlusIcon: @[ DKBlockNotEqual(DKKeyPlusStyle, 3, @"需先在「拍摄按钮」中选择「自定义图片」"),
                              DKBlockOn(DKKeyHidePlusButton, removedPlus) ],
            DKKeyGlassTabBarPlusSize: @[ DKBlockOn(DKKeyHidePlusButton, removedPlus) ],
            DKKeyTopBarSiriaiHideLine: @[ DKBlockEqual(DKKeyTopBarGlassCollapse, DKTopBarCollapseModeTikTok, @"「tiktok交互」下无短线可隐藏") ],
            DKKeySiriaiHideLine: @[ DKBlockNotEqual(DKKeyGlassTabBarCollapse, DKTabBarCollapseSideSiriai, @"需先选择「Siriai交互」") ],
            DKKeyVideoOriginalWifiOnly: @[ DKBlockNotEqual(DKKeyVideoDefaultQuality, DKVideoQualityOriginalDirect, @"需先在「默认播放画质」中选择「原画直链」") ],
            DKKeyTabTitleHome: DKTitleBlockers(nil),
            DKKeyTabTitleFriends: DKTitleBlockers([DKKeyBottomBarHidePrefix stringByAppendingString:@"homepage_familiar"]),
            DKKeyTabTitleMall: DKTitleBlockers([DKKeyBottomBarHidePrefix stringByAppendingString:@"homepage_mall"]),
            DKKeyTabTitleNotification: DKTitleBlockers([DKKeyBottomBarHidePrefix stringByAppendingString:@"homepage_notification"]),
            DKKeyTabTitleProfile: DKTitleBlockers([DKKeyBottomBarHidePrefix stringByAppendingString:@"homepage_profile"]),
            DKKeyTabIconFriends: @[ DKBlockOn([DKKeyBottomBarHidePrefix stringByAppendingString:@"homepage_familiar"], @"该项已在「移除底栏项目」中移除") ],
            DKKeyTabIconNotification: @[ DKBlockOn([DKKeyBottomBarHidePrefix stringByAppendingString:@"homepage_notification"], @"该项已在「移除底栏项目」中移除") ],
            DKKeyTabIconProfile: @[ DKBlockOn([DKKeyBottomBarHidePrefix stringByAppendingString:@"homepage_profile"], @"该项已在「移除底栏项目」中移除") ],
            DKKeyChatTopOnlinePosition: @[ DKBlockOn(DKKeyChatRemoveOnline, @"在线状态已在「消息页精简」中移除") ],
            DKKeyChatGroupZoneNoAutoExpand: @[ DKBlockOn(DKKeyChatRemoveMenu, @"群功能栏已在「移除菜单按钮」中移除") ],
            DKKeyDanmakuFixedColor: @[ DKBlockNotEqual(DKKeyDanmakuColorMode, 0, @"当前颜色模式不是「固定颜色」") ],
            DKKeyDanmakuHexColor: @[ DKBlockNotEqual(DKKeyDanmakuColorMode, 0, @"当前颜色模式不是「固定颜色」") ],
            DKKeyDanmakuGradientColors: @[ DKBlockNotEqual(DKKeyDanmakuColorMode, 4, @"当前颜色模式不是「自定义渐变」") ],
            DKKeyPublishInsPosition: @[ DKBlockNotEqual(DKKeyFeedStyleMode, 1, @"请先开启 Instagram 风格") ],
            DKKeyPublishTimeFixedColor: @[ DKBlockNotEqual(DKKeyPublishTimeColorMode, 0, @"当前颜色模式不是「固定颜色」") ],
            DKKeyPublishTimeHexColor: @[ DKBlockNotEqual(DKKeyPublishTimeColorMode, 0, @"当前颜色模式不是「固定颜色」") ],
            DKKeyPublishTimeGradientColors: @[ DKBlockNotEqual(DKKeyPublishTimeColorMode, 4, @"当前颜色模式不是「自定义渐变」") ],
            DKKeyPublishLocationFixedColor: @[ DKBlockNotEqual(DKKeyPublishLocationColorMode, 0, @"当前颜色模式不是「固定颜色」") ],
            DKKeyPublishLocationHexColor: @[ DKBlockNotEqual(DKKeyPublishLocationColorMode, 0, @"当前颜色模式不是「固定颜色」") ],
            DKKeyPublishLocationGradientColors: @[ DKBlockNotEqual(DKKeyPublishLocationColorMode, 4, @"当前颜色模式不是「自定义渐变」") ],
        }];
        DKAddMasterBlockers(table, DKKeyFilterRecommendedSpecialCard, @[
            DKKeyFilterRecommendedHotspot, DKKeyFilterRecommendedCreation, DKKeyFilterRecommendedEcommerce,
            DKKeyFilterRecommendedGame, DKKeyFilterRecommendedSocial, DKKeyFilterRecommendedInterest,
            DKKeyFilterRecommendedMicroApp,
        ], 1, @"已由「推荐过滤特殊卡片」统一开启");
        DKAddMasterBlockers(table, DKKeyCommentDisableLunaAnchor, @[
            DKKeyCommentLunaAnchorMode,
        ], 2, @"已由「关闭评论区去汽水听」关闭并收拢");
        DKAddMasterBlockers(table, DKKeyCommentRemoveAllTopTags, @[
            DKKeyCommentSearchAnchorMode, DKKeyCommentLunaAnchorMode, DKKeyCommentLocationMode,
            DKKeyCommentGameAnchorMode, DKKeyCommentSeriesAnchorMode, DKKeyCommentDramaAnchorMode,
        ], 2, @"已由「移除全部评论区顶部标签」统一移除");
        DKAddMasterBlockers(table, DKKeyCommentDisableAIParse, @[
            DKKeyCommentAIParseMode,
        ], 2, @"已由「关闭评论区 AI 解析」关闭并隐藏分页栏");
        DKAddMasterBlockers(table, DKKeyCommentRemoveAllTabs, @[
            DKKeyCommentAIParseMode, DKKeyCommentPlayerDiscussionMode, DKKeyCommentStoreReviewMode,
            DKKeyCommentDramaReviewMode,
        ], 2, @"已由「移除全部评论区分页」统一移除");
        blockers = [table copy];
    });
    return (key ? blockers[key] : nil) ?: @[];
}
