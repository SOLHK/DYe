//
//  DKKeys.h
//  集中管理所有 NSUserDefaults 开关键与插件元信息。
//  开关键字符串用于 NSUserDefaults 持久化。
//

#ifndef DKKeys_h
#define DKKeys_h

#import <Foundation/Foundation.h>

#ifndef DK_VERSION
#error DK_VERSION must be injected by Makefile from control Version.
#endif

// 设置入口、页面与作者卡片共用构建版本标签。
static inline BOOL DKVersionIsTestingBuild(void) {
#if defined(DK_TEST_BUILD) && DK_TEST_BUILD
    return YES;
#else
    NSString *normalized = [DK_VERSION lowercaseString];
    return [normalized containsString:@"beta"] || [normalized containsString:@"test"];
#endif
}

static inline NSString *DKVersionDisplayText(void) {
    return [NSString stringWithFormat:@"%@ %@", DK_VERSION,
            DKVersionIsTestingBuild() ? @"测试版" : @"正式版"];
}

#pragma mark - 功能组：全局深浅色外观跟随

// 全局深浅色外观跟随（单选，整数，全插件唯一入口，作用于评论区、顶栏、底栏、Instagram风、通知、分享及所有插件界面）：
// 0 跟随系统（默认）/ 1 跟随抖音。
typedef NS_ENUM(NSInteger, DKAppearanceFollowMode) {
    DKAppearanceFollowSystem = 0,
    DKAppearanceFollowDouyin = 1,
};
static NSString *const DKKeyAppearanceFollowMode = @"DYKillerAppearanceFollowMode";

#pragma mark - 功能组：视频全屏

// 首页、朋友页、好友聊天页、搜索页、其他用户作品页统一由这一个开关控制。
static NSString *const DKKeyVideoFullscreen = @"DYKillerVideoFullscreen";
static NSString *const DKKeyBlockFeedNowPlaying = @"DYKillerBlockFeedNowPlaying";

#pragma mark - 功能组：画质与编码

// 默认播放画质（单选，整数）：0 跟随抖音 / 1 抖音最高档 / 2 原画直链。
static NSString *const DKKeyVideoDefaultQuality   = @"DYKillerVideoDefaultQuality";
// 原画仅 Wi-Fi（开关）：原画直链仅在非计费 Wi-Fi 下使用，移动/计费网络自动回退抖音最高档。
static NSString *const DKKeyVideoOriginalWifiOnly = @"DYKillerVideoOriginalWifiOnly";
// 下载视频编码格式（单选，整数）：0 默认 / 1 H264 / 2 H265 / 3 原画直链。
static NSString *const DKKeyMediaSaveVideoCodec   = @"DYKillerMediaSaveVideoCodec";

#pragma mark - 功能组：评论区

// 评论区回复底栏（单选，整数）：0 显示 / 1 隐藏（原位置可点击回复）/ 2 移除（点击交给列表）；后两档列表均铺满。
static NSString *const DKKeyCommentReplyBottomBarMode = @"DYKillerCommentReplyBottomBarMode";
// 评论区悬浮发评论框（开关，默认关闭）：常驻态去除满宽底座与顶部分隔线，保留独立悬浮胶囊发评论框，列表延伸至底部。
static NSString *const DKKeyCommentFloatingInputBar = @"DYKillerCommentFloatingInputBar";
// 评论区悬浮评论输入框（开关，默认关闭）：键盘弹起输入/回复评论时，将输入区与快捷表情栏整合为圆角悬浮卡片。
static NSString *const DKKeyCommentFloatingEditCard = @"DYKillerCommentFloatingEditCard";
// Ins 红色发送键：评论输入区发送/发布按钮改为 Instagram 风格红色胶囊白字
static NSString *const DKKeyCommentInsRedSendButton = @"DYKillerCommentInsRedSendButton";
static NSString *const DKKeyCommentAIParseMode = @"DYKillerCommentAIParseMode";
// 评论区 AI 解析独立总开关（正向存值，默认关闭=保留原样；开启关闭 AI 解析后同步隐藏「评论 xxx | AI 解析」顶部分页栏，保留下方评论列表）。
static NSString *const DKKeyCommentDisableAIParse = @"DYKillerCommentDisableAIParse";
// 评论区顶部「去汽水听」独立关闭开关（正向存值，默认关闭=保留原样；开启后直接移除并收拢顶部「去汽水听」栏位）。
static NSString *const DKKeyCommentDisableLunaAnchor = @"DYKillerCommentDisableLunaAnchor";
// 评论区顶部「xxx条评论」计数标题栏独立关闭开关（正向存值，默认关闭=保留原样；开启后隐藏并收拢单行评论数标题，自动采用 INS 顶部白条留白排版）。
static NSString *const DKKeyCommentDisableCountHeader = @"DYKillerCommentDisableCountHeader";
static NSString *const DKKeyCommentSearchAnchorMode = @"DYKillerCommentSearchAnchorMode";
static NSString *const DKKeyCommentLunaAnchorMode = @"DYKillerCommentLunaAnchorMode";
static NSString *const DKKeyCommentLocationMode = @"DYKillerCommentLocationMode";
static NSString *const DKKeyCommentGameAnchorMode = @"DYKillerCommentGameAnchorMode";
static NSString *const DKKeyCommentPlayerDiscussionMode = @"DYKillerCommentPlayerDiscussionMode";
static NSString *const DKKeyCommentStoreReviewMode = @"DYKillerCommentStoreReviewMode";
static NSString *const DKKeyCommentSeriesAnchorMode = @"DYKillerCommentSeriesAnchorMode";
static NSString *const DKKeyCommentDramaAnchorMode = @"DYKillerCommentDramaAnchorMode";
static NSString *const DKKeyCommentDramaReviewMode = @"DYKillerCommentDramaReviewMode";
static NSString *const DKKeyCommentRemoveAllTopTags = @"DYKillerCommentRemoveAllTopTags";
static NSString *const DKKeyCommentRemoveAllTabs = @"DYKillerCommentRemoveAllTabs";
// 评论区右上角两个操作按钮独立隐藏开关（放大/全屏按钮 与 关闭×按钮，开启即隐藏，无需重启生效）。
static NSString *const DKKeyCommentHideFullScreenButton = @"DYKillerCommentHideFullScreenButton";
static NSString *const DKKeyCommentHideCloseButton = @"DYKillerCommentHideCloseButton";
// 移除评论列表中的「评论氛围是否满意」评价卡片。
static NSString *const DKKeyRemoveCommentSurvey = @"DYKillerRemoveCommentSurvey";
static NSString *const DKKeyCommentMediaCleanBottomBar = @"DYKillerCommentMediaCleanBottomBar";
// 材质单选（DKMakeGlassChoice）：总开关 + 清透档两个 BOOL，清透档关即系统 Regular。
static NSString *const DKKeyCommentGlass         = @"DYKillerCommentGlass";
static NSString *const DKKeyCommentGlassClear    = @"DYKillerCommentGlassClear";
// 评论区悬浮边距（开关，默认关闭）：开启后半屏评论面板左右保留悬浮留白，四角采用连续曲率大圆角。
static NSString *const DKKeyCommentFloatingSheet = @"DYKillerCommentFloatingSheet";

#pragma mark - 功能组：分享

// 材质单选（DKMakeGlassChoice）：总开关 + 清透档两个 BOOL，清透档关即系统 Regular。
static NSString *const DKKeySharePanelGlass      = @"DYKillerSharePanelGlass";
static NSString *const DKKeySharePanelGlassClear = @"DYKillerSharePanelGlassClear";
static NSString *const DKKeyHideShareSuccessTip = @"DYKillerHideShareSuccessTip";
// 分享面板悬浮边距（开关，默认关闭）：开启后分享面板左右与底部保留与评论区一致的悬浮留白，四角采用连续曲率大圆角。
static NSString *const DKKeySharePanelFloatingSheet = @"DYKillerSharePanelFloatingSheet";
// 分享面板精简：入口、累计功能目录、前缀 + shareType 的独立移除开关。
static NSString *const DKKeyShareMenu            = @"DYKillerShareMenu";
static NSString *const DKKeyShareMenuCatalog     = @"DYKillerShareMenuCatalog";
static NSString *const DKKeyInsShareHideClose   = @"DYKillerInsShareHideClose";
static NSString *const DKKeyShareMenuHidePrefix  = @"DYKillerHideShareMenu.";

#pragma mark - 功能组：搜索页精简

static NSString *const DKKeySearchRemoveHistory = @"DYKillerSearchRemoveHistory";
static NSString *const DKKeySearchRemoveGuess = @"DYKillerSearchRemoveGuess";
static NSString *const DKKeySearchRemoveAllRanks = @"DYKillerSearchRemoveAllRanks";
static NSString *const DKKeySearchRemoveRankFooter = @"DYKillerSearchRemoveRankFooter";
static NSString *const DKKeySearchRemoveVoice = @"DYKillerSearchRemoveVoice";
static NSString *const DKKeySearchRemoveAIButton = @"DYKillerSearchRemoveAIButton";
// 相机入口：0 显示 / 1 隐藏（保留位置与点击）/ 2 移除（原生布局收拢）。
static NSString *const DKKeySearchCameraMode = @"DYKillerSearchCameraMode";

#pragma mark - 功能组：应用内通知

// 材质单选（DKMakeGlassChoice）：总开关 + 清透档两个 BOOL，清透档关即系统 Regular。
static NSString *const DKKeyInnerNotiGlass      = @"DYKillerInnerNotiGlass";
static NSString *const DKKeyInnerNotiGlassClear = @"DYKillerInnerNotiGlassClear";
// 0–100：0 为抖音原圆角，100 为胶囊。未写入时按 100。
static NSString *const DKKeyInnerNotiCorner     = @"DYKillerInnerNotiCorner";
static NSString *const DKKeyTipsGlass          = @"DYKillerTipsGlass";
static NSString *const DKKeyTipsGlassClear     = @"DYKillerTipsGlassClear";

#pragma mark - 功能组：底栏

// 材质单选（DKMakeGlassChoiceWithMatte）：总开关 + 清透档 + 柔性粉雾 + 粉雾玻璃四个 BOOL，均为 NO 时关，仅总开关开为模糊玻璃。
static NSString *const DKKeyGlassTabBar              = @"DYKillerGlassTabBar";
static NSString *const DKKeyGlassTabBarClear         = @"DYKillerGlassTabBarClear";
static NSString *const DKKeyGlassTabBarMatte         = @"DYKillerGlassTabBarMatte";
static NSString *const DKKeyGlassTabBarPinkMist      = @"DYKillerGlassTabBarPinkMist";
// 底栏选中色：0 默认 / 1 柔粉微光（视频同款选中色）。
static NSString *const DKKeyGlassTabBarSelectedStyle = @"DYKillerGlassTabBarSelectedStyle";
static NSString *const DKKeyGlassTabBarSelectedInk = @"DYKillerGlassTabBarSelectedInk";
// iPad 玻璃底栏位置（单选）：0 默认居中 / 1 左端 / 2 右端；仅 iPad 生效（见 DKGlassPadElements.xm）。
static NSString *const DKKeyGlassTabBarPadPosition = @"DYKillerGlassTabBarPadPosition";
// iPad 底部控制项独立隐藏开关（连播 / 弹幕 / 倍速，仅 iPad 生效，开启即隐藏）。
static NSString *const DKKeyPadHideAutoPlay = @"DYKillerPadHideAutoPlay";
static NSString *const DKKeyPadHideDanmaku  = @"DYKillerPadHideDanmaku";
static NSString *const DKKeyPadHideSpeed    = @"DYKillerPadHideSpeed";
// 底栏动态收缩：0 关闭 / 1 左侧 / 2 右侧 / 3 中间 / 4 TikTok / 5 Siriai，仅 iPhone 生效。
static NSString *const DKKeyGlassTabBarCollapse = @"DYKillerGlassTabBarCollapse";
static NSString *const DKKeyGlassTabBarCollapseHideDot = @"DYKillerGlassTabBarCollapseHideDot";
static NSString *const DKKeySiriaiHideLine = @"DYKillerGlassTabBarSiriaiHideLine";
// TikTok / SiriAI 动态交互动画速率跟随手指滑动速度与幅度（正向存值，默认关闭）。
static NSString *const DKKeyDockVelocityAdaptiveSpeed = @"DYKillerDockVelocityAdaptiveSpeed";
// 悬浮玻璃底栏尺寸（百分比，100 为抖音默认效果）：胶囊等比缩放、胶囊长度、拍摄圆键直径，三者都以底边为锚。
// 常规范围见 DKAdjustRange.m，开启「扩展所有缩放与位移」后放宽。
static NSString *const DKKeyGlassTabBarCapsuleHeight = @"DYKillerGlassTabBarCapsuleHeight";
static NSString *const DKKeyGlassTabBarCapsuleLength = @"DYKillerGlassTabBarCapsuleLength";
static NSString *const DKKeyGlassTabBarPlusSize      = @"DYKillerGlassTabBarPlusSize";
// 底栏物理引擎开关（反向存值，未写入默认开启；关闭后彻底禁用 INS 底栏与悬浮玻璃底栏拖拽/果冻/滑动收缩物理引擎）。
static NSString *const DKKeyDockPhysicsDisabled      = @"DYKillerDockPhysicsDisabled";
// 全局 Dock 栏百分比尺寸（10–250，默认 100）：整体大小、长度（宽）、高度（高），INS 底栏、悬浮玻璃底栏与抖音原生底栏均生效。
static NSString *const DKKeyDockScalePercent         = @"DYKillerDockScalePercent";
static NSString *const DKKeyDockLengthPercent        = @"DYKillerDockLengthPercent";
static NSString *const DKKeyDockHeightPercent        = @"DYKillerDockHeightPercent";
// 自定义拍摄图标：图片本体存文件（见 DKPlusIcon.xm），这个键只作设置项 identifier，
// NSUserDefaults 里不写值。是否使用由「拍摄按钮」（DKKeyPlusStyle）选「自定义图片」决定。
static NSString *const DKKeyPlusIcon         = @"DYKillerPlusIcon";
// 底栏项目移除：每项一个 BOOL 键，前缀 + 抖音 tabID（见 DKTabBarRemoval.xm）。
static NSString *const DKKeyBottomBarHidePrefix = @"DYKillerHideBottomBar.";
static NSString *const DKKeyHidePlusButton      = @"DYKillerHideBottomBar.homepage_publish";
// 设置主页入口的 identifier，NSUserDefaults 里不写值。
static NSString *const DKKeyBottomBar           = @"DYKillerBottomBar";

#pragma mark - 功能组：外观定制

// 底栏样式（单选，整数）：0 默认 / 1 单图标 / 2 图标+文字，作用于首页、朋友或商城、消息、我。
static NSString *const DKKeyDockShowText = @"DYKillerDockShowText";
static NSString *const DKKeyDockLanguage = @"DYKillerDockLanguage";
static NSString *const DKKeyTabBarStyle = @"DYKillerTabBarStyle";
// 底栏分页图标样式：每项一个整数键，前缀 + 抖音 tabID；0 为 Dye 默认图标，其余为可选图标样式。
static NSString *const DKKeyTabIconPrefix       = @"DYKillerTabBarIconStyle.";
static NSString *const DKKeyTabIconHome         = @"DYKillerTabBarIconStyle.homepage_home";
static NSString *const DKKeyTabIconFriends      = @"DYKillerTabBarIconStyle.homepage_familiar";
static NSString *const DKKeyTabIconNotification = @"DYKillerTabBarIconStyle.homepage_notification";
static NSString *const DKKeyTabIconProfile      = @"DYKillerTabBarIconStyle.homepage_profile";
// 拍摄按钮（单选，整数）：0 默认 / 1 新图标 / 2 新双色图标 / 3 自定义图片（图片本体见 DKKeyPlusIcon）。
static NSString *const DKKeyPlusStyle   = @"DYKillerPlusStyle";
// 底栏文字：每项一个字符串键，前缀 + 抖音 tabID；未设置即抖音默认文字。
static NSString *const DKKeyTabTitlePrefix       = @"DYKillerTabBarTitle.";
static NSString *const DKKeyTabTitleHome         = @"DYKillerTabBarTitle.homepage_home";
static NSString *const DKKeyTabTitleFriends      = @"DYKillerTabBarTitle.homepage_familiar";
static NSString *const DKKeyTabTitleMall         = @"DYKillerTabBarTitle.homepage_mall";
static NSString *const DKKeyTabTitleNotification = @"DYKillerTabBarTitle.homepage_notification";
static NSString *const DKKeyTabTitleProfile      = @"DYKillerTabBarTitle.homepage_profile";
// 关闭底栏点击震动反馈（BOOL，默认 NO；作用于 Instagram 风格底栏、悬浮液态玻璃底栏与抖音原生底栏）。
static NSString *const DKKeyTabBarDisableHaptic  = @"DYKillerTabBarDisableHaptic";

#pragma mark - 功能组：互动按钮

// 图标单选：0 默认 / 1 第一款内置 / 2 第二款内置 / 3 自定义；图片项标识只用于文件与备份。
static NSString *const DKKeyInteractionLikeStyle = @"DYKillerInteractionLikeStyle";
static NSString *const DKKeyInteractionCommentStyle = @"DYKillerInteractionCommentStyle";
static NSString *const DKKeyInteractionFavoriteStyle = @"DYKillerInteractionFavoriteStyle";
static NSString *const DKKeyInteractionShareStyle = @"DYKillerInteractionShareStyle";
static NSString *const DKKeyInteractionLikeBeforeIcon = @"DYKillerInteractionLikeBeforeIcon";
static NSString *const DKKeyInteractionLikeAfterIcon = @"DYKillerInteractionLikeAfterIcon";
static NSString *const DKKeyInteractionCommentIcon = @"DYKillerInteractionCommentIcon";
static NSString *const DKKeyInteractionFavoriteBeforeIcon = @"DYKillerInteractionFavoriteBeforeIcon";
static NSString *const DKKeyInteractionFavoriteAfterIcon = @"DYKillerInteractionFavoriteAfterIcon";
static NSString *const DKKeyInteractionShareIcon = @"DYKillerInteractionShareIcon";

// 透明度：0–100，默认 100；缩放：常规 50–100，默认 100；
// 显示方式：0 显示 / 1 隐藏（不显示、仍可点击）/ 2 移除（不显示、不可点击，所在行收拢）。
// 缩放与上移的范围登记在 DKAdjustRange.m，开启「扩展所有缩放与位移」后放宽。
static NSString *const DKKeyRightRailSeparateGlass = @"DYKillerRightRailSeparateGlass";
static NSString *const DKKeyRightRailGlass = @"DYKillerRightRailGlass";
static NSString *const DKKeyInteractionIconAlpha  = @"DYKillerInteractionIconAlpha";
static NSString *const DKKeyInteractionLabelAlpha = @"DYKillerInteractionLabelAlpha";
static NSString *const DKKeyAvatarAlpha           = @"DYKillerAvatarAlpha";
static NSString *const DKKeyMusicAlpha            = @"DYKillerMusicAlpha";
static NSString *const DKKeyFlameSettings = @"DYKillerFlameSettings";
static NSString *const DKKeyInteractionScale      = @"DYKillerInteractionScale";
static NSString *const DKKeyAvatarScale            = @"DYKillerAvatarScale";
static NSString *const DKKeyMusicScale             = @"DYKillerMusicScale";
static NSString *const DKKeyInteractionDisplay    = @"DYKillerInteractionDisplay";
static NSString *const DKKeyAvatarDisplay         = @"DYKillerAvatarDisplay";
static NSString *const DKKeyMusicDisplay          = @"DYKillerMusicDisplay";
// 视频右侧互动栏「听抖音」按钮开关（反向存值，默认开启=显示；关闭后隐藏并收拢占位，原生与 Instagram 风格均生效）。
static NSString *const DKKeyRightListenButton     = @"DYKillerDisableRightListenButton";
// 头像下方关注入口：0 显示 / 1 隐藏（仍可点击）/ 2 移除（与已关注作者时一致）。
static NSString *const DKKeyFollowButtonDisplay   = @"DYKillerFollowButtonDisplayMode";
// 互动区域上移：0–100 pt，默认 0（抖音原位）；头像、互动按钮、音乐整体上移。
static NSString *const DKKeyInteractionOffset     = @"DYKillerInteractionOffset";

#pragma mark - 功能组：昵称文案

// 视频左下昵称一行与文案及其余信息行。透明度：0–100，默认 100；缩放：常规 25–100，默认 100；
// 上移：常规 0–100 pt，默认 0。缩放与上移的范围登记在 DKAdjustRange.m。
static NSString *const DKKeyNicknameAlpha    = @"DYKillerNicknameAlpha";
static NSString *const DKKeyDescriptionAlpha = @"DYKillerDescriptionAlpha";
static NSString *const DKKeyNicknameScale    = @"DYKillerNicknameScale";
static NSString *const DKKeyDescriptionScale = @"DYKillerDescriptionScale";
static NSString *const DKKeyInfoOffset       = @"DYKillerInfoOffset";

#pragma mark - 功能组：进度条与图片指示器位置

// 视频进度条上移、图文图片指示器上移：常规 0–100 pt，默认 0。范围登记在 DKAdjustRange.m。
static NSString *const DKKeyProgressOffset       = @"DYKillerProgressOffset";
static NSString *const DKKeyStoryIndicatorOffset = @"DYKillerStoryIndicatorOffset";
static NSString *const DKKeyRelatedBarOffset = @"DYKillerRelatedBarOffset";
// 本机实测缓存（不进备份）：进度条底边、图片指示器底边到交互层底边的原生距离（pt，不含本插件的上移），
// 供「位置同图片指示器」提示使用。
static NSString *const DKKeyProgressBaseBottom       = @"DYKillerProgressBaseBottom";
static NSString *const DKKeyStoryIndicatorBaseBottom = @"DYKillerStoryIndicatorBaseBottom";

#pragma mark - 功能组：弹幕改色

// 颜色模式：0 固定颜色 / 1 随机纯色 / 2 随机渐变 / 3 固定彩虹 / 4 自定义渐变 / 5 旋转彩虹。
static NSString *const DKKeyDanmakuColorEnabled = @"DYKillerEnableDanmakuColor";
static NSString *const DKKeyDanmakuColorMode = @"DYKillerDanmakuColorMode";
// 固定颜色的唯一规范存值；十六进制入口是同一值的另一个编辑入口。
static NSString *const DKKeyDanmakuFixedColor = @"DYKillerDanmakuFixedColor";
static NSString *const DKKeyDanmakuHexColor = @"DYKillerDanmakuHexColor";
static NSString *const DKKeyDanmakuGradientColors = @"DYKillerDanmakuGradientColors";

#pragma mark - 功能组：发布时间与地区

// 独立于外观和交互风格的 HDR 控件补偿
static NSString *const DKKeyHDRMaster = @"DYKillerHDRMaster";
static NSString *const DKKeyHDRActions = @"DYKillerHDRActions";
static NSString *const DKKeyHDRCounts = @"DYKillerHDRCounts";
static NSString *const DKKeyHDRInfo = @"DYKillerHDRInfo";
static NSString *const DKKeyHDRFollow = @"DYKillerHDRFollow";
static NSString *const DKKeyHDRProgress = @"DYKillerHDRProgress";
static NSString *const DKKeyHDRTop = @"DYKillerHDRTop";
static NSString *const DKKeyHDRDockIcons = @"DYKillerHDRDockIcons";
static NSString *const DKKeyHDRDockText = @"DYKillerHDRDockText";

// 主页作品信息，与播放页的开关独立。
static NSString *const DKKeyProfileHideRelativeTime = @"DYKillerProfileHideRelativeTime";
static NSString *const DKKeyProfilePublishTime = @"DYKillerProfileShowPublishTime";
static NSString *const DKKeyProfilePublishLocation = @"DYKillerProfileShowPublishLocation";
// 播放页文案下方一行：具体发布时间（作品创建时间，按设备时区）与发布地区（作品城市代码与国家地区码，不含作者自选地点）。
static NSString *const DKKeyPublishTimeEnabled = @"DYKillerShowPublishTime";
static NSString *const DKKeyPublishInsPosition = @"DYKillerPublishInsPosition";
static NSString *const DKKeyPublishLocationEnabled = @"DYKillerShowPublishLocation";
// 国外地名解析用的 GeoNames 用户名；空串为未填写。两个网页入口只作行标识，不存值。
static NSString *const DKKeyGeoNamesUsername = @"DYKillerGeoNamesUsername";
static NSString *const DKKeyGeoNamesRegister = @"DYKillerGeoNamesRegister";
static NSString *const DKKeyGeoNamesWebServices = @"DYKillerGeoNamesWebServices";
// 「文字颜色」子页入口标识，不存值。
static NSString *const DKKeyPublishTextColors = @"DYKillerPublishTextColors";
// 时间、地区两段文字各一套颜色：改色开关 / 颜色模式（同弹幕改色六种）/ 固定颜色 / 十六进制入口 / 渐变颜色。
static NSString *const DKKeyPublishTimeColorEnabled = @"DYKillerPublishTimeColor";
static NSString *const DKKeyPublishTimeColorMode = @"DYKillerPublishTimeColorMode";
static NSString *const DKKeyPublishTimeFixedColor = @"DYKillerPublishTimeFixedColor";
static NSString *const DKKeyPublishTimeHexColor = @"DYKillerPublishTimeHexColor";
static NSString *const DKKeyPublishTimeGradientColors = @"DYKillerPublishTimeGradientColors";
static NSString *const DKKeyPublishLocationColorEnabled = @"DYKillerPublishLocationColor";
static NSString *const DKKeyPublishLocationColorMode = @"DYKillerPublishLocationColorMode";
static NSString *const DKKeyPublishLocationFixedColor = @"DYKillerPublishLocationFixedColor";
static NSString *const DKKeyPublishLocationHexColor = @"DYKillerPublishLocationHexColor";
static NSString *const DKKeyPublishLocationGradientColors = @"DYKillerPublishLocationGradientColors";

#pragma mark - 功能组：音频可视化

// 两项都是单选，用对话框选，故存整数而非 BOOL。
// 位置：0 关闭 / 1 胶囊上方水平 / 2 胶囊整栏环绕 / 3 拍摄圆键环绕
static NSString *const DKKeyAudioVizPosition = @"DYKillerAudioVizPosition";
// 形态：0 离散条 / 1 连续流体
static NSString *const DKKeyAudioVizStyle = @"DYKillerAudioVizStyle";

#pragma mark - 功能组：播放体验

static NSString *const DKKeyDoubleTapOpenComment = @"DYKillerDoubleTapOpenComment";
// 播放页长按左下昵称复制「@昵称」、长按文案复制作品完整文案。
static NSString *const DKKeyLongPressCopyNickname = @"DYKillerLongPressCopyNickname";
static NSString *const DKKeyLongPressCopyDescription = @"DYKillerLongPressCopyDescription";
// 清屏播放工具条：0 跟随底栏，1 液态玻璃，2 模糊玻璃。
static NSString *const DKKeyPureControlsGlassStyle = @"DYKillerPureControlsGlassStyle";
static NSString *const DKKeySearchVideoInputStyle = @"DYKillerSearchVideoInputStyle";
static NSString *const DKKeyDetailHideBottomBar = @"DYKillerHideChatVideoBottomBar";
static NSString *const DKKeyDetailReturnMode = @"DYKillerDetailReturnMode";
static NSString *const DKKeyDetailSearchMode = @"DYKillerDetailSearchMode";
// 所有视频常态下都显示底部进度条。
static NSString *const DKKeyProgressAlwaysVisible = @"DYKillerProgressAlwaysVisible";
// 进度条只显示已播部分：隐藏未播放的那段轨道，显隐仍按抖音原逻辑。
static NSString *const DKKeyProgressPlayedOnly = @"DYKillerProgressPlayedOnly";
static NSString *const DKKeyProgressHideThumb = @"DYKillerProgressHideThumb";
// 进度条旁的已播 / 总时长：0 关闭 / 1 两端（与进度条同一行）/ 2 右端 · 上方 / 3 右端 · 下方 / 4 两端 · 上方 / 5 两端 · 下方
static NSString *const DKKeyProgressTimeStyle = @"DYKillerProgressTimeStyle";

#pragma mark - 功能组：播放页精简

// 每项单选，存整数：0 显示 / 1 隐藏（不显示、仍可点击，位置保留）/ 2 移除（不显示、不可点击，按抖音原生排布收拢）。
static NSString *const DKKeyPlaybackFullscreenMode         = @"DYKillerPlaybackFullscreenMode";
static NSString *const DKKeyPlaybackDanmakuMode            = @"DYKillerPlaybackDanmakuMode";
static NSString *const DKKeyPlaybackClearButton = @"DYKillerPlaybackClearButton";
static NSString *const DKKeyPlaybackClearButtonSize = @"DYKillerPlaybackClearButtonSize";
static NSString *const DKKeyPlaybackClearHideDanmaku = @"DYKillerPlaybackClearHideDanmaku";
static NSString *const DKKeyPlaybackClearRemoveProgress = @"DYKillerPlaybackClearRemoveProgress";
static NSString *const DKKeyPlaybackClearHideProgress = @"DYKillerPlaybackClearHideProgress";
static NSString *const DKKeyPlaybackClearHideSlider = @"DYKillerPlaybackClearHideSlider";
static NSString *const DKKeyPlaybackClearHideChapter = @"DYKillerPlaybackClearHideChapter";
static NSString *const DKKeyPlaybackClearHideBottom = @"DYKillerPlaybackClearHideBottom";
static NSString *const DKKeyPlaybackClearHideSpeed = @"DYKillerPlaybackClearHideSpeed";
static NSString *const DKKeyPlaybackClearHideButton = @"DYKillerPlaybackClearHideButton";
// 旧版合并开关，仅用于读取原有选择。
static NSString *const DKKeyPlaybackClearKeepProgress = @"DYKillerPlaybackClearKeepProgress";
static NSString *const DKKeyPlaybackClearButtonIcon = @"DYKillerPlaybackClearButtonIcon";
static NSString *const DKKeyPlaybackRemoveTopicSticker = @"DYKillerPlaybackRemoveTopicSticker";
static NSString *const DKKeyAutoPlay = @"DYKillerAutoPlay";
static NSString *const DKKeyAutoPlayLiveIdle = @"DYKillerAutoPlayLiveIdle";
static NSString *const DKKeyAutoPlayOwned = @"DYKillerAutoPlayOwned";

static NSString *const DKKeyPlaybackHideVideoAIEntrance    = @"DYKillerPlaybackHideVideoAIEntrance";
static NSString *const DKKeyPlaybackHidePauseRecognition   = @"DYKillerPlaybackHidePauseRecognition";
// 开关：移除首页双列作品流右下角的 AI 按钮。
static NSString *const DKKeyDoubleColumnRemoveCopilot      = @"DYKillerDoubleColumnRemoveCopilot";
// 锚点标签：同一种锚点元素，按锚点业务号区分。
// 旧 BOOL 键迁移为统一三档；目录只记录实际遇到的类型，独立档位沿用既有键或动态前缀。
static NSString *const DKKeyPlaybackRemoveAllAnchors       = @"DYKillerPlaybackRemoveAllAnchors";
static NSString *const DKKeyPlaybackAllAnchorsMode         = @"DYKillerPlaybackAllAnchorsMode";
static NSString *const DKKeyPlaybackAnchorsPage            = @"DYKillerPlaybackAnchorsPage";
static NSString *const DKKeyPlaybackAnchorCatalog          = @"DYKillerPlaybackAnchorCatalog";
static NSString *const DKKeyPlaybackAnchorModePrefix       = @"DYKillerPlaybackAnchorMode.";
// 自定义名称：前缀 + 编码后的身份 → 单行文字；进备份，目录本身不进。
static NSString *const DKKeyPlaybackAnchorNamePrefix       = @"DYKillerPlaybackAnchorName.";
static NSString *const DKKeyPlaybackAnchorRenamePage       = @"DYKillerPlaybackAnchorRenamePage";
static NSString *const DKKeyPlaybackGameTagMode            = @"DYKillerPlaybackGameTagMode";
static NSString *const DKKeyPlaybackMusicAnchorMode        = @"DYKillerPlaybackMusicAnchorMode";
static NSString *const DKKeyPlaybackPropEffectMode         = @"DYKillerPlaybackPropEffectMode";
static NSString *const DKKeyPlaybackJianyingMode           = @"DYKillerPlaybackJianyingMode";
static NSString *const DKKeyPlaybackPaidContentMode        = @"DYKillerPlaybackPaidContentMode";
static NSString *const DKKeyPlaybackLocationMode           = @"DYKillerPlaybackLocationMode";
// 文案上方
static NSString *const DKKeyPlaybackOtherUserRecommendMode = @"DYKillerPlaybackOtherUserRecommendMode";
static NSString *const DKKeyPlaybackFriendRecommendMode    = @"DYKillerPlaybackFriendRecommendMode";
static NSString *const DKKeyPlaybackFriendShareMode        = @"DYKillerPlaybackFriendShareMode";
static NSString *const DKKeyPlaybackSelectedMode           = @"DYKillerPlaybackSelectedMode";
static NSString *const DKKeyPlaybackStoreMode              = @"DYKillerPlaybackStoreMode";
// 昵称右侧
static NSString *const DKKeyPlaybackChapterHighlightsMode  = @"DYKillerPlaybackChapterHighlightsMode";
static NSString *const DKKeyPlaybackCoCreatorMode          = @"DYKillerPlaybackCoCreatorMode";
static NSString *const DKKeyPlaybackSlidesTagMode          = @"DYKillerPlaybackSlidesTagMode";
static NSString *const DKKeyPlaybackArticleTagMode         = @"DYKillerPlaybackArticleTagMode";
// 文案下方
static NSString *const DKKeyPlaybackRiskNoticeMode         = @"DYKillerPlaybackRiskNoticeMode";
static NSString *const DKKeyPlaybackMusicInfoMode          = @"DYKillerPlaybackMusicInfoMode";
static NSString *const DKKeyPlaybackQuickReplyMode         = @"DYKillerPlaybackQuickReplyMode";
// 底部栏目：统一三档覆盖原生底部容器中的全部业务行，独立档位保持不变。
static NSString *const DKKeyPlaybackRemoveAllBottomBars    = @"DYKillerPlaybackRemoveAllBottomBars";
static NSString *const DKKeyPlaybackAllBottomBarsMode      = @"DYKillerPlaybackAllBottomBarsMode";
static NSString *const DKKeyPlaybackBottomBarsPage         = @"DYKillerPlaybackBottomBarsPage";
static NSString *const DKKeyPlaybackBottomBarCatalog       = @"DYKillerPlaybackBottomBarCatalog";
static NSString *const DKKeyPlaybackBottomBarModePrefix    = @"DYKillerPlaybackBottomBarMode.";
static NSString *const DKKeyPlaybackBottomBarNamePrefix    = @"DYKillerPlaybackBottomBarName.";
// 底部栏目背景透明：覆盖原生底部容器中的全部业务行。
static NSString *const DKKeyPlaybackBottomBarTransparent   = @"DYKillerPlaybackBottomBarTransparent";
static NSString *const DKKeyPlaybackBottomBarRenamePage    = @"DYKillerPlaybackBottomBarRenamePage";
static NSString *const DKKeyPlaybackRelatedSearchMode      = @"DYKillerPlaybackRelatedSearchMode";
static NSString *const DKKeyPlaybackRelatedVideoMode       = @"DYKillerPlaybackRelatedVideoMode";
static NSString *const DKKeyPlaybackVideoCollectionMode    = @"DYKillerPlaybackVideoCollectionMode";
static NSString *const DKKeyPlaybackHotspotMode            = @"DYKillerPlaybackHotspotMode";
static NSString *const DKKeyPlaybackAppDownloadMode        = @"DYKillerPlaybackAppDownloadMode";
// 直播预览控制按钮（反向存值，未写入默认显示；开启开关=显示，关闭开关=隐藏）：点击进入直播间按钮、旁侧旋转/横屏按钮。
static NSString *const DKKeyLiveHideEnterRoomButton        = @"DYKillerLiveHideEnterRoomButton";
static NSString *const DKKeyLiveHideRotateButton           = @"DYKillerLiveHideRotateButton";

#pragma mark - 功能组：内容过滤

static NSString *const DKKeyFilterLowLikes = @"DYKillerFilterLowLikes";
static NSString *const DKKeyMinimumLikes = @"DYKillerMinimumLikes";
static NSString *const DKKeyRemoveRecommendedLive = @"DYKillerRemoveRecommendedLive";
static NSString *const DKKeyFilterRecommendedMusic = @"DYKillerFilterRecommendedMusic";
static NSString *const DKKeyFilterRecommendedArticle = @"DYKillerFilterRecommendedArticle";
// 商家笔记：图文作品上的 POI 富内容卡片（店铺/团购笔记）。
static NSString *const DKKeyFilterRecommendedMerchantNote = @"DYKillerFilterRecommendedMerchantNote";
// 特殊卡片：总开关开启时全部类别（含未单独分类的业务）过滤，各类别开关锁定显示为开启，存值不动。
static NSString *const DKKeyFilterRecommendedSpecialCard = @"DYKillerFilterRecommendedSpecialCard";
static NSString *const DKKeyFilterRecommendedHotspot = @"DYKillerFilterRecommendedHotspot";
static NSString *const DKKeyFilterRecommendedCreation = @"DYKillerFilterRecommendedCreation";
static NSString *const DKKeyFilterRecommendedEcommerce = @"DYKillerFilterRecommendedEcommerce";
static NSString *const DKKeyFilterRecommendedGame = @"DYKillerFilterRecommendedGame";
static NSString *const DKKeyFilterRecommendedSocial = @"DYKillerFilterRecommendedSocial";
static NSString *const DKKeyFilterRecommendedInterest = @"DYKillerFilterRecommendedInterest";
static NSString *const DKKeyFilterRecommendedMicroApp = @"DYKillerFilterRecommendedMicroApp";
static NSString *const DKKeyFilterAds = @"DYKillerFilterAds";

#pragma mark - 功能组：顶部频道

// 每个频道一个 BOOL 键：前缀 + channelID。
static NSString *const DKKeyTopChannelHidePrefix = @"DYKillerHideTopChannel.";
// 扫描到的频道目录：NSArray<NSDictionary>，每项含 id/name/title/locked/present。
static NSString *const DKKeyTopChannelCatalog = @"DYKillerTopChannelCatalog";
// 设置主页入口的 identifier，NSUserDefaults 里不写值。
static NSString *const DKKeyTopChannels = @"DYKillerTopChannels";

#pragma mark - 功能组：顶栏入口

// 单选，存整数：0 显示 / 1 隐藏（不显示、仍可点击）/ 2 移除（不显示、不可点击）。
static NSString *const DKKeyTopBarSideBarMode = @"DYKillerTopBarSideBarMode";
static NSString *const DKKeyTopBarSearchMode  = @"DYKillerTopBarSearchMode";
// 屏蔽在最左侧频道右滑展开左侧栏。
static NSString *const DKKeyBlockSideBarSwipe = @"DYKillerBlockSideBarSwipe";
// 顶栏透明度：0–100，默认 100；作用于左侧栏入口、全部频道与搜索图标。
static NSString *const DKKeyTopBarAlpha       = @"DYKillerTopBarAlpha";
// 顶栏液态玻璃的材质单选（DKMakeGlassChoiceWithMatte）：总开关 + 清透档 + 柔性粉雾 + 粉雾玻璃四个 BOOL。
static NSString *const DKKeyTopBarGlass         = @"DYKillerTopBarGlass";
static NSString *const DKKeyTopBarGlassClear    = @"DYKillerTopBarGlassClear";
static NSString *const DKKeyTopBarGlassMatte    = @"DYKillerTopBarGlassMatte";
static NSString *const DKKeyTopBarGlassPinkMist = @"DYKillerTopBarGlassPinkMist";
// 顶栏选中色：0 默认 / 1 柔粉微光（视频同款选中色）。
static NSString *const DKKeyTopBarSelectedStyle = @"DYKillerTopBarSelectedStyle";
// 顶栏液态玻璃尺寸：圆钮与胶囊的统一高度（百分比）、胶囊长度（百分比）。
static NSString *const DKKeyTopBarGlassHeight  = @"DYKillerTopBarGlassHeight";
static NSString *const DKKeyTopBarGlassLength  = @"DYKillerTopBarGlassLength";
// 顶栏动态收缩（单选，整数）：0 关闭 / 1 跟随底栏 / 2 tiktok交互 / 3 Siriai交互；仅 iPhone 生效。
static NSString *const DKKeyTopBarGlassCollapse = @"DYKillerTopBarGlassCollapse";
// 顶栏 Siriai 收缩为顶部细条后自动隐藏短线（独立开关，跟随底栏时与底栏隐藏短线任一开启即生效）。
static NSString *const DKKeyTopBarSiriaiHideLine = @"DYKillerTopBarSiriaiHideLine";
// 默认隐藏顶部按钮（暂停时显示）：默认关闭；开启后播放期间自动隐藏顶部按钮，仅点击暂停视频时显现（原生与 Instagram风均生效）。
static NSString *const DKKeyTopBarHideUntilPaused = @"DYKillerTopBarHideUntilPaused";

#pragma mark - 功能组：未读红点

// 移除未读红点（点状 / 数字 / 文字）：底栏按钮、首页顶栏频道、左侧栏（≡ 入口与侧边栏面板）三处各一个开关。
static NSString *const DKKeyTabBarRemoveBadge  = @"DYKillerTabBarRemoveBadge";
static NSString *const DKKeyTopBarRemoveBadge  = @"DYKillerTopBarRemoveBadge";
static NSString *const DKKeySideBarRemoveBadge = @"DYKillerSideBarRemoveBadge";

#pragma mark - 功能组：朋友页精简

// 每项单选，存整数：0 显示 / 1 隐藏（不显示、仍可点击，位置保留）/ 2 移除（不显示、不可点击，按抖音原生排布收拢）。
// 顶栏：左上角头像和加号（日常相机）、中间「限时日常」胶囊（移除时天窗也不再展开）、右上角朋友按钮。
static NSString *const DKKeyFriendAvatarEntryMode   = @"DYKillerFriendAvatarEntryMode";
static NSString *const DKKeyFriendDailyMode         = @"DYKillerFriendDailyMode";
static NSString *const DKKeyFriendButtonMode        = @"DYKillerFriendButtonMode";
// 作品：文案上方「朋友」标记、文案下方「私信 xxx」面板、头像下方「私信」图标；凡出现处都生效。
static NSString *const DKKeyFriendRelationTagMode   = @"DYKillerFriendRelationTagMode";
static NSString *const DKKeyFriendFastReplyMode     = @"DYKillerFriendFastReplyMode";
static NSString *const DKKeyFriendSendMessageMode   = @"DYKillerFriendSendMessageMode";
// 作品：昵称右侧「日常」标签、文案上方关注标签（你的关注 / 互相关注等关系文案）。
static NSString *const DKKeyFriendStoryTagMode      = @"DYKillerFriendStoryTagMode";
static NSString *const DKKeyFriendFollowTagMode     = @"DYKillerFriendFollowTagMode";
// 内容：移除朋友页内容流里的「看看朋友推荐的作品」卡片（开关）。
static NSString *const DKKeyFriendRemoveRecommendCard = @"DYKillerFriendRemoveRecommendCard";

#pragma mark - 功能组：消息页精简

// 每项单选，存整数：0 显示 / 1 隐藏（不显示、仍可点击，位置保留）/ 2 移除（不显示、不可点击，按抖音原生排布收拢）。
// 顶栏
static NSString *const DKKeyMessageSideBarMode      = @"DYKillerMessageSideBarMode";
static NSString *const DKKeyMessageSlotMode         = @"DYKillerMessageSlotMode";
static NSString *const DKKeyMessageSearchMode       = @"DYKillerMessageSearchMode";
static NSString *const DKKeyMessagePlusMode         = @"DYKillerMessagePlusMode";
// 列表顶部：头像行开头的业务入口、头像行里的好友头像、互动消息会话。
static NSString *const DKKeyMessageHideAvatarRow    = @"DYKillerMessageHideAvatarRow";
static NSString *const DKKeyMessageDailyMode        = @"DYKillerMessageDailyMode";
static NSString *const DKKeyMessageFriendAvatarMode = @"DYKillerMessageFriendAvatarMode";
static NSString *const DKKeyMessageInteractionMode  = @"DYKillerMessageInteractionMode";

#pragma mark - 功能组：聊天页输入区

static NSString *const DKKeyChatRemoveEmojiSuggestions = @"DYKillerChatRemoveEmojiSuggestions";
static NSString *const DKKeyChatPlayEntryMode           = @"DYKillerChatPlayEntryMode";
static NSString *const DKKeyChatRemovePlusPhotos        = @"DYKillerChatRemovePlusPhotos";
static NSString *const DKKeyChatInputGlass              = @"DYKillerChatInputGlass";
static NSString *const DKKeyChatInputGlassClear         = @"DYKillerChatInputGlassClear";
// 图文详情页液态玻璃的材质单选（DKMakeGlassChoice）：总开关 + 清透档两个 BOOL，清透档关即系统 Regular。
static NSString *const DKKeyNoteDetailGlass      = @"DYKillerNoteDetailGlass";
static NSString *const DKKeyNoteDetailGlassClear = @"DYKillerNoteDetailGlassClear";
// 搜索页左上角返回键 (<) 与顶部搜索框胶囊外观（单选，整数）：0 原生 / 1 液态玻璃 / 2 模糊玻璃（默认 0）。
static NSString *const DKKeySearchBarGlassStyle = @"DYKillerSearchBarGlassStyle";
// 听抖音页液态玻璃
static NSString *const DKKeyListenFeedGlass      = @"DYKillerListenFeedGlass";
static NSString *const DKKeyListenFeedGlassClear = @"DYKillerListenFeedGlassClear";
static NSString *const DKKeyChatRemoveBack              = @"DYKillerChatRemoveBack";
static NSString *const DKKeyChatRemoveUnread            = @"DYKillerChatRemoveUnread";
static NSString *const DKKeyChatRemoveOnline            = @"DYKillerChatRemoveOnline";
static NSString *const DKKeyChatRemoveCall              = @"DYKillerChatRemoveCall";
static NSString *const DKKeyChatRemoveMenu              = @"DYKillerChatRemoveMenu";
static NSString *const DKKeyChatGroupZoneNoAutoExpand   = @"DYKillerChatGroupZoneNoAutoExpand";
// 聊天页顶栏自定义：子页面入口、顶部渐变模糊、居中头像（0 默认 / 1 居中）、火花与在线位置（0 居中 / 1 左侧 / 2 右侧）。
static NSString *const DKKeyChatTopCustomPage           = @"DYKillerChatTopCustomPage";
static NSString *const DKKeyChatTopBlur                 = @"DYKillerChatTopBlur";
static NSString *const DKKeyChatTopCenter               = @"DYKillerChatTopCenter";
static NSString *const DKKeyChatTopStreakPosition       = @"DYKillerChatTopStreakPosition";
static NSString *const DKKeyChatTopOnlinePosition       = @"DYKillerChatTopOnlinePosition";

#pragma mark - 功能组：长按菜单

// 作品长按菜单：每个原生菜单项一个 BOOL 键，前缀 + 抖音菜单项标识（panelBizVMIdentifier）。
static NSString *const DKKeyFeedMenuHidePrefix    = @"DYKillerHideFeedMenu.";
// 打开过的作品长按菜单里出现的原生菜单项：NSArray<NSDictionary>，每项含 id/title。
static NSString *const DKKeyFeedMenuCatalog       = @"DYKillerFeedMenuCatalog";
// 宫格排列（单选，整数）：0 每行 1 个（抖音原生列表）/ 1 每行 2 个 / 2 每行 3 个 / 3 每行 4 个。
static NSString *const DKKeyFeedMenuColumns       = @"DYKillerFeedMenuColumns";
// 设置子页入口的 identifier，NSUserDefaults 里不写值。
static NSString *const DKKeyFeedMenu              = @"DYKillerFeedMenu";
// 长按作品不弹出长按面板（BOOL）。
static NSString *const DKKeyFeedMenuNoPanel       = @"DYKillerFeedMenuNoPanel";
// 评论长按菜单：每项一个 BOOL 键，前缀 + 菜单项标识（元素 elementType 数字，或分享行 share）。
static NSString *const DKKeyCommentMenuHidePrefix = @"DYKillerHideCommentMenu.";
static NSString *const DKKeyCommentMenuCatalog    = @"DYKillerCommentMenuCatalog";
static NSString *const DKKeyCommentMenuColumns    = @"DYKillerCommentMenuColumns";
static NSString *const DKKeyCommentMenu           = @"DYKillerCommentMenu";
// 作品长按菜单的材质单选（DKMakeGlassChoice）：总开关 + 清透档两个 BOOL，清透档关即系统 Regular。
static NSString *const DKKeyFeedMenuGlass         = @"DYKillerFeedMenuGlass";
static NSString *const DKKeyFeedMenuGlassClear    = @"DYKillerFeedMenuGlassClear";
// 作品长按菜单悬浮边距（开关，默认关闭）：开启后长按面板左右保留悬浮留白，四角采用连续曲率大圆角。
static NSString *const DKKeyFeedMenuFloatingSheet = @"DYKillerFeedMenuFloatingSheet";
// 复制评论时去掉开头的「@用户名: 」，只复制评论内容。
static NSString *const DKKeyCommentCopyWithoutName = @"DYKillerCommentCopyWithoutName";

#pragma mark - 功能组：个人主页

static NSString *const DKKeyProfileHideUGCGuide = @"DYKillerHideProfileUGCGuide";

// 个人主页精简，只作用于自己的主页。
// 每项单选，存整数：0 显示 / 1 隐藏（不显示、仍可点击，位置保留）/ 2 移除（不显示、不可点击，按抖音原生排布收拢）。
// 顶栏：添加好友、访客、搜索图标、侧栏图标。
static NSString *const DKKeyProfileAddFriendMode     = @"DYKillerProfileAddFriendMode";
static NSString *const DKKeyProfileVisitorMode       = @"DYKillerProfileVisitorMode";
static NSString *const DKKeyProfileSearchMode        = @"DYKillerProfileSearchMode";
static NSString *const DKKeyProfileSideBarMode       = @"DYKillerProfileSideBarMode";
// 头像与昵称：头像右下角加号、昵称后的切换账号箭头、抖音号下方的胶囊行。
static NSString *const DKKeyProfileAvatarPlusMode    = @"DYKillerProfileAvatarPlusMode";
static NSString *const DKKeyProfileSwitchAccountMode = @"DYKillerProfileSwitchAccountMode";
static NSString *const DKKeyProfileCapsuleMode       = @"DYKillerProfileCapsuleMode";
// 数据与按钮：获赞 / 互关 / 关注 / 粉丝整行、编辑主页；两者共用一行。
static NSString *const DKKeyProfileStatsMode         = @"DYKillerProfileStatsMode";
static NSString *const DKKeyProfileEditMode          = @"DYKillerProfileEditMode";
// 内容：「记录下幸福瞬间」等发布引导横幅（按所在分区识别）。
static NSString *const DKKeyProfileGuideBannerMode   = @"DYKillerProfileGuideBannerMode";
// 功能区（开关）：移除观看历史、全部功能等入口所在的整行，不占位。
static NSString *const DKKeyHomeDrawerHidePrefix    = @"DYKillerHomeDrawerHide.";
static NSString *const DKKeyProfileDrawerHidePrefix = @"DYKillerProfileDrawerHide.";
static NSString *const DKKeyProfileHidePrivateWorks = @"DYKillerProfileHidePrivateWorks";
static NSString *const DKKeyProfileHideMixManager   = @"DYKillerProfileHideMixManager";
static NSString *const DKKeyProfileRemoveServiceArea = @"DYKillerProfileRemoveServiceArea";
// 分页（开关）：开启即移除对应分页。
static NSString *const DKKeyProfileRemovePostTab      = @"DYKillerProfileRemovePostTab";
static NSString *const DKKeyProfileRemoveDailyTab     = @"DYKillerProfileRemoveDailyTab";
static NSString *const DKKeyProfileRemoveFavoriteTab  = @"DYKillerProfileRemoveFavoriteTab";
static NSString *const DKKeyProfileRemoveLikeTab      = @"DYKillerProfileRemoveLikeTab";
static NSString *const DKKeyProfileRemoveFootprintTab = @"DYKillerProfileRemoveFootprintTab";

#pragma mark - 功能组：媒体保存

// 作品长按面板里的保存项；保存视频 / 保存当前图片开启时移除原生「保存至相册」。
static NSString *const DKKeyMediaSaveVideo         = @"DYKillerMediaSaveVideo";
static NSString *const DKKeyMediaSaveCurrentImage  = @"DYKillerMediaSaveCurrentImage";
static NSString *const DKKeyMediaSaveAllImages     = @"DYKillerMediaSaveAllImages";
static NSString *const DKKeyMediaSaveCover         = @"DYKillerMediaSaveCover";
static NSString *const DKKeyMediaSaveMusic         = @"DYKillerMediaSaveMusic";
// 评论长按「保存到相册」改由插件保存图片、实况与视频评论。
static NSString *const DKKeyMediaSaveComment       = @"DYKillerMediaSaveComment";
// 评论表情：长按菜单与单击后的表情页增加「保存表情包」。
static NSString *const DKKeyMediaSaveCommentSticker = @"DYKillerMediaSaveCommentSticker";
// 抖音原生的评论图片 / 实况保存不带水印。
static NSString *const DKKeyCommentImageNoWatermark     = @"DYKillerCommentImageNoWatermark";
static NSString *const DKKeyCommentLivePhotoNoWatermark = @"DYKillerCommentLivePhotoNoWatermark";
// 私信表情消息长按菜单、单击后的表情页、表情面板长按预览增加「保存表情包」。
static NSString *const DKKeyMediaSaveChatSticker   = @"DYKillerMediaSaveChatSticker";
static NSString *const DKKeyMediaSaveHaptic        = @"DYKillerMediaSaveHaptic";
// 通用提示面板的材质单选：总开关关时为系统模糊，开时按清透档取 Regular / Clear。
static NSString *const DKKeyMediaSaveGlass         = @"DYKillerMediaSaveGlass";
static NSString *const DKKeyMediaSaveGlassClear    = @"DYKillerMediaSaveGlassClear";

#pragma mark - 功能组：备份工具

// 备份工具页的四个动作行，只作设置项 identifier，NSUserDefaults 里不写值。
static NSString *const DKKeyBackupExport  = @"DYKillerBackupExport";
static NSString *const DKKeyBackupRestore = @"DYKillerBackupRestore";
static NSString *const DKKeyBackupUndo    = @"DYKillerBackupUndo";
static NSString *const DKKeyBackupReset   = @"DYKillerBackupReset";
// 上次导出备份的时间（NSDate）。不属于任何设置项：不进备份，恢复默认也不清。
static NSString *const DKKeyBackupLastExportDate = @"DYKillerBackupLastExportDate";

#pragma mark - 设置页

// 「液态玻璃 (iOS26+)」子页入口的 identifier，供玻璃守卫在低系统灰显整个入口；不写值。
static NSString *const DKKeySettingsPageGlass = @"DYKillerPageLiquidGlass";

#pragma mark - 功能组：调整范围

// 扩展所有缩放与位移：开启后 DKAdjustRange 登记的各项按扩展范围生效。开启前须确认，不进备份。
static NSString *const DKKeyAdjustRangeExtended = @"DYKillerAdjustRangeExtended";

#pragma mark - 功能组：快捷入口

// 个人主页 DYKiller 设置入口总开关（只作用于自己的主页）。
static NSString *const DKKeyProfileSettingsEntry     = @"DYKillerProfileSettingsEntry";
// 入口位置（单选，整数）：0「功能区」/ 1「顶部」/ 2「顶部+功能区」。
static NSString *const DKKeyProfileSettingsEntryPosition = @"DYKillerProfileSettingsEntryPosition";
// 入口文字（单选，整数）：0「DYKiller」/ 1「插件设置」。
static NSString *const DKKeyProfileSettingsEntryName = @"DYKillerProfileSettingsEntryName";

#pragma mark - 功能组：刷新率与流畅度

// 全局 120Hz（强制高刷）：默认关闭，独立于悬浮玻璃底栏与 iOS 26 玻璃能力门。
static NSString *const DKKeyGlobalHighRefreshRate = @"DYKillerGlobalHighRefreshRate";
// 视频上下滑动顺畅（信息流连续惯性滑）：默认关闭；开启后解除单页卡壳限制，猛滑松手可连续顺滑滑过多个视频并自动对齐落位播放。
static NSString *const DKKeyFeedSmoothContinuousScroll = @"DYKillerFeedSmoothContinuousScroll";
static NSString *const DKKeyInteractionAnimations     = @"DYKillerInteractionAnimations";
// 自定义切换视频交互动画速度：默认关闭；开启后支持 0.00~3.00 秒（0.01 秒步进，以百分之一秒整数 0..300 存储）自定义上下切视频过渡耗时。
static NSString *const DKKeyCustomVideoSwitchSpeedEnabled      = @"DYKillerCustomVideoSwitchSpeedEnabled";
static NSString *const DKKeyCustomVideoSwitchSpeedCentiseconds = @"DYKillerCustomVideoSwitchSpeedCentiseconds";

#pragma mark - 功能组：Instagram风

// 刷视频界面风格（单选，整数）：0 原生 / 1 Instagram风。
static NSString *const DKKeyFeedStyleMode            = @"DYKillerFeedStyleMode";
// Instagram风子功能开关（反向存值，未写入默认开启，可在「Instagram风」设置页逐项单独开关）。
static NSString *const DKKeyInsTopBarLayout          = @"DYKillerInsDisableTopBarLayout";
// 左滑进入作者主页（正向存值，默认关闭）。
static NSString *const DKKeyInsTopBarFreeLeftSwipe   = @"DYKillerInsTopBarFreeLeftSwipe";
static NSString *const DKKeyInsTopLeftPublish        = @"DYKillerInsDisableTopLeftPublish";
static NSString *const DKKeyInsHideTopSearch         = @"DYKillerInsDisableHideTopSearch";
static NSString *const DKKeyInsTopBarAutoHide        = @"DYKillerInsDisableTopBarAutoHide";
static NSString *const DKKeyInsVideoFullscreen       = @"DYKillerInsDisableVideoFullscreen";
static NSString *const DKKeyInsRightIcons            = @"DYKillerInsDisableRightIcons";
static NSString *const DKKeyInsRightCleanAvatarMusic = @"DYKillerInsDisableRightCleanAvatarMusic";
static NSString *const DKKeyInsAuthorOverlay         = @"DYKillerInsDisableAuthorOverlay";
static NSString *const DKKeyInsShowAuthorAvatar      = @"DYKillerInsDisableAuthorAvatar";
static NSString *const DKKeyInsShowFollowButton      = @"DYKillerInsDisableShowFollowButton";
// Instagram风底部相关搜索栏（正向存值，默认关闭，开启后显示抖音原生「相关搜索」栏）。
static NSString *const DKKeyInsShowRelatedBar        = @"DYKillerInsShowRelatedBar";
// Instagram风半屏评论区顶部居中白色下拉短条（反向存值，未写入默认显示，关闭后隐藏并收紧顶部间距）。
static NSString *const DKKeyInsCommentGrabber        = @"DYKillerInsDisableCommentGrabber";
// 全局收藏提示开关（反向存值，未写入默认显示；关闭后原生与 Instagram风均不再弹出「收藏成功 · 去看看」与「取消收藏」提示）。
static NSString *const DKKeyHideFavoriteSuccessToast = @"DYKillerHideFavoriteSuccessToast";
// 关注页顶部「N 个直播 ▾」悬浮胶囊开关（正向存值，默认关闭；开启后隐藏该胶囊）。
static NSString *const DKKeyHideFollowLiveCapsule    = @"DYKillerHideFollowLiveCapsule";
// Instagram风右侧六键独立开关（反向存值，未写入默认开启）：点赞 / 评论 / 转发 / 分享 / 收藏 / 更多(=)。
static NSString *const DKKeyInsBtnLike               = @"DYKillerInsDisableBtnLike";
static NSString *const DKKeyInsBtnComment            = @"DYKillerInsDisableBtnComment";
static NSString *const DKKeyInsBtnRepost             = @"DYKillerInsDisableBtnRepost";
static NSString *const DKKeyInsBtnShare              = @"DYKillerInsDisableBtnShare";
static NSString *const DKKeyInsBtnFavorite           = @"DYKillerInsDisableBtnFavorite";
static NSString *const DKKeyInsMoreSheetStyle        = @"DYKillerInsMoreSheetStyle";
static NSString *const DKKeyInsBtnMore               = @"DYKillerInsDisableBtnMore";
static NSString *const DKKeyInsDockRed = @"DYKillerInsDockRed";
static NSString *const DKKeyInsDockRedTarget = @"DYKillerInsDockRedTarget"; // 0 图标和文字，1 仅图标，2 仅文字
static NSString *const DKKeyInsBottomDock            = @"DYKillerInsDisableBottomDock";
// Instagram风底部五栏导航各按钮独立开关（反向存值，未写入默认开启）：首页 / Reels / 消息 / 搜索 / 我的。
static NSString *const DKKeyInsDockHome              = @"DYKillerInsDisableDockHome";
static NSString *const DKKeyInsDockReels             = @"DYKillerInsDisableDockReels";
static NSString *const DKKeyInsDockDirect            = @"DYKillerInsDisableDockDirect";
static NSString *const DKKeyInsDockSearch            = @"DYKillerInsDisableDockSearch";
static NSString *const DKKeyInsDockProfile           = @"DYKillerInsDisableDockProfile";
// Instagram风可选底部模糊遮罩（正向存值，默认关闭；开启后保持原生未裁切视频比例，底部叠加视频色模糊遮罩）。
static NSString *const DKKeyInsBottomBlurMask        = @"DYKillerInsBottomBlurMask";
// Instagram风底栏无底色（单选，整数）：0 关闭（INS 灰黑底）/ 1 始终无底色（清透）/ 2 跟随系统（深色暗黑底 / 浅色无底色）。
static NSString *const DKKeyInsDockNoBackdrop        = @"DYKillerInsDockNoBackdrop";
static NSString *const DKKeyInsPlayerControls        = @"DYKillerInsDisablePlayerControls";
// Instagram风 首页 / 消息 / 我的 / 点赞动画 子开关（反向存值，开启 Instagram风 时默认全部启用，关闭 Instagram风 后零影响）。
static NSString *const DKKeyInsHomeFeed              = @"DYKillerInsDisableHomeFeed";
// Instagram风底栏最左首页（Home）按钮自定义接入页面（单选，整数）：
// 0 默认（Instagram首页）/ 1 同城 / 2 关注 / 3 好友 / 4 热点 / 5 经验 / 6 团购 / 7 直播。
static NSString *const DKKeyInsHomeTabTarget         = @"DYKillerInsHomeTabTarget";
// 2.0.7：Instagram风首页信息流「仅推荐图文作品」（正向存值，默认关闭；开启后首页只填充图文/图集作品，过滤视频与直播）。
static NSString *const DKKeyInsHomeFeedImageOnly     = @"DYKillerInsHomeFeedImageOnly";
// 2.0.7：Instagram风个人主页隐藏头像左上角「打造你的专属空间…」便签气泡（正向存值，默认关闭）。
static NSString *const DKKeyInsProfileHideNoteBubble = @"DYKillerInsProfileHideNoteBubble";
// Instagram风个人主页点击名字「公开资料」弹窗外观（单选，整数）：0 原生 / 1 液态玻璃 / 2 模糊玻璃（默认 0）。
static NSString *const DKKeyInsProfileInfoPopoverStyle = @"DYKillerInsProfileInfoPopoverStyle";
// Instagram风消息页隐藏右上角新建消息按钮（正向存值，默认关闭）。
static NSString *const DKKeyInsMessagesHideCompose     = @"DYKillerInsMessagesHideCompose";
// Instagram风消息页隐藏列表上方左侧「消息」标题（正向存值，默认关闭）。
static NSString *const DKKeyInsMessagesHideSectionTitle  = @"DYKillerInsMessagesHideSectionTitle";
// Instagram风消息页隐藏列表上方右侧「陌生消息」按钮（正向存值，默认关闭）。
static NSString *const DKKeyInsMessagesHideStrangerEntry = @"DYKillerInsMessagesHideStrangerEntry";
// Instagram风个人主页隐藏头像旁重复名字（正向存值，默认关闭）。
static NSString *const DKKeyInsProfileHideHeaderName   = @"DYKillerInsProfileHideHeaderName";
static NSString *const DKKeyInsProfileHideAvatarPlus   = @"DYKillerInsProfileHideAvatarPlus";
// Instagram风个人主页隐藏关注/发消息右侧推荐加好友按钮 (+👤)（正向存值，默认关闭）。
static NSString *const DKKeyInsProfileHideAddFriendBtn = @"DYKillerInsProfileHideAddFriendBtn";
// Instagram风作者主页未关注时「关注」按钮颜色（单选，整数）：0 原生（INS 蓝）/ 1 红色（抖音红 #FE2C55）。
static NSString *const DKKeyInsProfileFollowBtnColor   = @"DYKillerInsProfileFollowBtnColor";
static NSString *const DKKeyInsMessagesUI            = @"DYKillerInsDisableMessagesUI";
static NSString *const DKKeyInsProfileUI             = @"DYKillerInsDisableProfileUI";
static NSString *const DKKeyInsLikeAnimation         = @"DYKillerInsDisableLikeAnimation";

// 播放器一键静音与记忆偏好（显示静音按钮默认开启，记忆静音状态默认关闭）。
static NSString *const DKKeyPlayerMuteButtonEnabled  = @"DYKillerDisablePlayerMuteButton";
static NSString *const DKKeyPlayerMuteRemember       = @"DYKillerPlayerMuteRemember";
static NSString *const DKKeyPlayerMuteSavedState     = @"DYKillerPlayerMuteSavedState";

// 作者主页：视频左滑进入作者主页时默认定位至作品页（而非商品橱窗），默认关闭。
static NSString *const DKKeyLeftSwipeProfileDefaultWorks = @"DYKillerLeftSwipeProfileDefaultWorks";

#pragma mark - 功能组：调试工具

static NSString *const DKKeyDebugInspectorEnabled = @"DYKillerDebugInspectorEnabled";
static NSString *const DKKeyDebugExportLog = @"DYKillerDebugExportLog";
static NSString *const DKKeyDebugAudioProbeEnabled = @"DYKillerDebugAudioProbeEnabled";

#endif /* DKKeys_h */
