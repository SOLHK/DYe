# 更新日志

## 2.6.8

- 修复搜索结果点击进入视频详情页（`AWEAwemeDetailTableViewController` / `AWEAwemeDetailTableView`）后上下滑动切换下一条视频时每页少滑约 `83pt`、连续滑动后界面卡在两条视频各露一半的问题：在搜索视口撑高重排时同步清空详情页首轮按未撑高 `873pt` 建立的 `cellCachedInfoArray` 旧行高缓存与 `currentCellOriginY` 基准，并为详情控制器补齐 `cellHeight`、`contentOffsetYForCellAtIndex:`、`indexForContentOffsetY:`、`AWESmartSlidePageSnapDecisionStrategyDataSource`（`smartSlidePageSnapCellHeightForIndex:`、`smartSlidePageSnapGetPageOriginY:forIndex:`、起手/当前页索引校准）及 `handlePagingWithScrollView:withVelocity:targetContentOffset:` 与 `UITableView` 真实整页行矩形（`956pt`）的严格对齐，同时在注册分页吸附策略与起手拖拽时同步校准连滑物理态，确保单次与连续上下翻页均精准落位整屏且完整保留原生特殊高度卡片布局。

## 2.6.7

- 修复开启暗色模式时首页左侧抽屉菜单、个人主页右侧抽屉菜单（`AWELeftSideBarViewController` / `AWELeftSideBarNavigationController`）与顶部/底部「商城」频道（`AWEECNewMallViewController` / `IESECMallCoreViewController`）仍停留在亮白/浅粉浅色外观的问题：为侧边抽屉完整适配深色抽屉画布（`#161823`）、分组圆角卡片与顶部功能胶囊（`#222533`）、底部「更多功能」按钮、单色黑线图标与主次白/灰白文字（严格保护小程序彩色图标与橙色通知标）；为商城页接管并隐藏顶层浅粉皮肤背景图与搜索框浅色底图，重塑深色搜索胶囊、金刚区双色线框图标（提亮黑描边并无损保留蓝/红点缀与 3D 彩标）、SliceX 分类栏（`SLIYYLabel`）及双列商品瀑布流卡片底栏与 `LynxTextView` 异步字形（完整保留商品实拍图与红字促销价格），并联动商城与侧边栏顶栏状态栏为亮白文字。
- 统一原生模式与 Instagram 风格下半屏评论区顶部左右倒角为 `30pt` G2 连续曲率（`kCACornerCurveContinuous` + iOS 26 `UICornerConfiguration`）：彻底消除原生模式下 `8pt` 圆弧父层硬裁切同心液态玻璃折射边造成的生硬切角，同时补齐 Instagram 风格下液态玻璃层（`DKGlassFlexView`）、主面板容器（`CommentContainerInnerViewController`）与顶对齐内层裁切容器的双向连续曲率对齐，并将常驻发评胶囊同步升级为连续曲率圆角（全屏评论态自动平滑归零）。
- 修复并优化评论区退出发评框时整块评论面板异常下沉回弹及延迟跳动的问题：拦截键盘、评论输入框或表情面板处于展开/收起状态时点击上方遮罩误触发整块评论面板即时收拢动画（`DKPlayImmediateSheetCloseFold`）的缺陷；在 `UIKeyboardWillHideNotification` 的 `t = 0` 时刻于系统键盘动画事务内零延迟同步退出编辑态、柔顺收敛悬浮编辑卡片并衔接列表底部延展，同时消除键盘收完后 `UITextViewTextDidEndEditingNotification` 的延迟二次回弹与常驻胶囊反向弹跳。

## 2.6.6

- 修复暗色模式下（尤其是「跟随系统」暗色叠加抖音浅色主题时）搜索界面仅顶部返回圆钮与搜索框胶囊变暗、其余整页背景与热榜仍为浅色且键盘为浅色的问题：统一同步搜索主容器（`AWESearchViewController`）、中间页热榜与历史区（`AWESearchMiddleBaseViewController` / Lynx 模板）、联想词与搜索结果页的深色底板（`#161823`）、圆角热榜/历史胶囊与置顶浅蓝渐变条、细分割线、高对比白/灰白文字（含 `UILabel`、`YYLabel` 与 `LynxTextView` 异步字形图层）、单色小图标、亮白状态栏及深色系统键盘，同时完整保留照片封面与「热」「独家」及金银铜榜首彩色标识。
- 修复开启 TikTok 交互动画后快速连续上下滑动视频时的卡顿与不跟手问题，并深度优化 TikTok 交互动画丝滑度：消除视频流高速翻页时全屏画面大幅缩胀抽动与跨页槽位重置跳帧，引入速度自适应景深衰减与呈现层连续接管；统一 Instagram 风格 + TikTok 模式的纵向位移预算（消除三重纵向位移叠加抽动），锁定过冲回落期宏观目标锚点，并为连续快滑中途再次触屏引入在途速度平滑收敛，慢拖、微提微拉、快速换向与连刷多条视频全程满帧 120Hz 柔顺跟手。
- 全面打磨插件全局交互与过渡动画为近临界阻尼流体曲线：将搜索页进出升级为满幅无露边顶栏与榜单错峰纵向舒展，优化评论区与分享面板（含图标波浪涌现及下拉手势动量收束）、键盘悬浮/常驻输入框升降、搜索框编辑态切换、底栏横滑悬停、应用内通知横幅及列表/按钮触控按压的 120Hz iOS 流体弹簧过渡，消除回弹微颤与关键帧折角。
- 优化插件全局 120Hz 滑动流畅度与运行稳定性：在连续切页底栏顶边未变时跳过全表重排广播，以 `visibleCells` O(1) 快筛剔除离屏缓存 Cell 的每帧坐标矩阵转换，将空闲预排版观察者升级至 `kCFRunLoopCommonModes` 并在减速滑行期提前预热下一条视频文案测量，同时缓存底栏横滑命中几何与媒体图层负缓存，显著降低主线程帧耗时峰值。

## 2.6.5

- 修复私聊详情页在暗色模式下「小火人」AI 快捷回复等深色气泡（`AWEIMMessageBubbleGradientView` + `IESIMTextKitLabel`）内部文字仍为深黑墨色看不清的问题：同步消息列表子树的系统深浅外观，并对实色暗底气泡内的富文本与异步文本图层自动映射为高对比亮白文字，同时完整保留粉色/彩色皮肤气泡与常规蓝白气泡的原生配色。
- 修复图文详情页（`AWEFullPageFeedContainerViewController`）在深色模式下背景仍为纯白且正文白字隐形看不清的问题：将图文详情整页容器、列表背景、轮播与 KMP 正文卡片（`FullPageFeedAlbumCell` / `FullPageFeedKMPContentItemCell`）、分割线、评论计数、内嵌发评胶囊及下方评论列表统一同步为纯净深黑底色与高对比白/灰白文字图标，并联动状态栏为亮白文字。
- 移除个人主页作品网格底部的「暂时没有更多了」提示小字（`AWEFeedRefreshFooter`），保持主页作品区干净利落且不影响上拉加载更多动画。
- 重构底栏跨栏切换与进出消息聊天详情页的交互动画，消除生硬的左右「翻页」感：底栏切页移除整页横向平移，升级为符合 iOS 原生 `UITabBarController` 空间逻辑的原位微景深聚焦浮现；进出聊天详情页将外层全屏推拉完全交还系统导航栏（不缩小整页露边、不叠加二次横向位移），改为由聊天页内部的顶栏胶囊、消息气泡流与底部液态玻璃输入栏呈现柔和自然的纵向呼吸托举与收束。
- 修复构建与 Release 下载的 `.dylib` 文件名缺失版本号的问题：统一将自签动态库产物与发布附件命名为 `Dye_<版本号>_arm64.dylib` 与 `Dye_<版本号>_arm64e.dylib`，下载到本地后可直接直观区分版本。

## 2.6.4

- 修复原生布局下开启「跟随系统」暗色模式时个人主页顶部封面区出现灰色色块的问题：解耦横幅封面视图（`AWEProfileNormalBannerView`）在切换模式时的透明度恢复状态，并保持原生主页顶部容器与头部透明画布（`AWERLTabListTopView` / `AWEProfileHeaderCollectionView`）不涂刷实色背景，完整露出顶部动态封面图与视频。
- 修复抖音浅色模式叠加「跟随系统」暗色外观时，Instagram 风格与原生消息页会话列表文字仍为深色看不清的问题：针对抖音 41.x 会话行（`AWEIMChatListCommonCell`）采用的异步位图绘制视图（`IESIMAsyncDrawableView`）接入保持原始抗锯齿包络的色度感知像素重映射与图层实时拦截，将会话昵称、消息预览、右上角时间与「官方」等标签字无损转换为高对比白/灰白，同时完整保留行内彩色表情、红字提醒与深蓝 `@` 提及高亮。
- 全面重调并恢复高感知、有层次的 iOS 流体弹性交互动画：在严守液态玻璃容器不叠加半透明渐变（彻底杜绝离屏闪白）的前提下，为点进与退出消息聊天详情页（底层列表 3D 景深后退与顶栏、气泡流、底部液态玻璃输入栏三级错峰视差）、打开与关闭评论区及分享面板（饱满流体上浮、底部胶囊错峰托举、分享图标波浪涌现与零延迟缓冲收拢）、唤醒与收起输入框（随键盘舒展浮起与向下落位液滴缓冲）、底部跨栏切换、展开子回复以及全局按钮/卡片触控按压高光回弹注入鲜明自然的 120Hz iOS 弹簧手感。

## 2.6.3

- 修复原生布局下开启「深浅色外观跟随 → 跟随系统」且 iOS 系统为深色时，个人主页、消息页与底部四栏液态玻璃底栏仍停留在浅色的问题：打通 `AWEUIThemeManager` 跟随系统深浅色联动与原生个人主页、他人主页、消息会话列表及顶栏的暗色底板、卡片胶囊、文字与单色图标自适应，并锁定暗色清透/柔粉底栏胶囊的白字图标极性。
- 修复 Instagram 风格下开启「跟随系统」暗色模式时个人主页作品网格右侧出现大块白色色块的问题：接管并抑制 `AWEDCFeedListViewController._topGradientView` 与 `AWEPostWorkViewControllerV2._waterFallGradientView` 的浅色渐变层与容器底色，使作品区全幅保持纯净暗色背景。
- 修复 Instagram 风格与原生布局下暗色模式消息会话列表（`AWEIMChatListCommonCell`）昵称、消息预览、时间戳、`@` 提及与「官方」等标签文字仍为深色看不清的问题：补齐 `UILabel`、`YYLabel`（`YYTextLayout` / `attributedText`）、半透明标签胶囊与免打扰单色图标的高对比白/灰白反色与复用无损还原。
- 修复私聊详情页在暗色模式下壁纸/背景未压暗、顶栏与输入栏液态玻璃胶囊及圆钮仍显示浅色玻璃黑字的问题：统一聊天详情页外观跟随全局深浅色策略，在暗色下为自定义聊天壁纸自动叠加柔和压暗层，过滤中性白底圆钮误染色并同步将顶栏与底部液态玻璃胶囊内的文字、占位符与单色图标适配为通透白灰。
- 修复暗色模式评论区「展开 X 条回复 ▼」与「收起 ▲」（`CommentFooterView`）仍显示深灰黑色看不清的问题：放开 `AWEListKitMagicCollectionView` 补充视图扫描与 `CommentBaseFooterView` 实时钩子，将展开回复富文本按钮、箭头图标与前置短横线统一提亮为清晰白灰色。
- 修复关闭评论区悬浮输入框时的闪烁跳动，并按 iOS 原生流体曲线全面打磨全局交互过渡动画：常驻预热底部输入胶囊玻璃并在收起键盘时令悬浮编辑卡随系统键盘弹簧平滑收敛渐隐；移除全屏页面、半屏面板、底栏切页与输入框容器上的透明度离屏渐变闪烁及边缘缩放露底，将进出消息聊天页、开关评论区、开关输入框与触控高光升级为与 iOS 原生一致的自然临界阻尼丝滑过渡。

## 2.6.1

- 修复朋友页等信息流底部「私信/快捷回复」胶囊（`AFDNewFastReplyView`）偶发贴着或压住底栏的问题：补齐底部圆角胶囊壳采集与左侧文案栈底部间隙补偿，并在固定高度元素行异步插入快捷回复子视图时即时触发重排上移。
- 修复原生布局下左滑进入与右滑退出他人主页时底部液态玻璃底栏变色、选中块发白及角标偏移的问题：对齐 Instagram 风格的转场副本方案，升级为无遮罩清透液态玻璃外胶囊 + 实时 `_UITabSelectionView` 选中透镜与 `_UIBarBadgeView` 等比坐标映射，同时拦截并抑制原生 `AWEFakeTabBar` 底板露出与同栏推入期间的墨色抖动。
- 新增全局唯一的「深浅色外观跟随」（跟随系统 / 跟随抖音）设置项并覆盖全插件界面：统一接管评论区面板与悬浮输入框/快捷表情栏、顶栏、底栏、Instagram 风格全页面、分享面板、通知与提示横幅、图文详情、听抖音、长按菜单、搜索框、聊天输入与设置弹窗；选择「跟随抖音」时严格跟随抖音应用内深浅色（系统浅色+抖音深色显示暗色，反之亦然），选择「跟随系统」时严格跟随 iOS 系统深浅色（系统深色+抖音浅色仍显示暗色，反之亦然）。
- 修复交互动画偶发提前或延迟触发的问题并优化 120Hz/240Hz 全局流畅度：消除底栏横滑未切栏时的提前翻页动画、懒加载跨栏的双重动画、点击评论全屏按钮误触发收拢动画、点击遮罩空白区偶发漏触发即时收拢、评论弹层异步布局中途重置弹跳以及键盘高度二次更新重复回弹；同步将面板关闭时的右侧图标回收提前至零延迟触发，并为触控移动与评论滚动列表补齐节流与几何戳缓存。

## 2.6.0

- 修复左滑进入他人主页时部分作品封面未加载显示纯白块的问题：为作品网格（`AWEUserWorkCollectionViewComponentCell`）补齐不受滑动手势跟踪模式（`UITrackingRunLoopMode`）阻塞的即时封面解码与回退渲染链路，并在首帧提供柔和骨架底色与精确头部高度预估，左滑预览与入场全程不再出现空白白格。
- 修复开启「左滑进入主页默认作品页」后左滑进入带商品橱窗的他人主页仍落入橱窗页的问题：打通他人主页控制器（`AWEUserDetailViewControllerV2`）与分页列表容器（`AWERLTabListViewController`）的首屏及异步用户刷新默认索引重定向，精准区分轻点头像/商品与左滑手势并保留主页内手动切换橱窗自由。
- 修复左滑拉出或进出他人主页时作品视频列表底部出现白色色块的问题：消除他人主页分页容器与作品网格底部的安全区裁剪留白、空白垫片及转场底栏安全区跳变，使视频列表无缝延伸至屏幕底边。

## 2.5.9

- 新增「搜索页 → 搜索页精简 → 输入入口 → 移除AI按钮」开关：支持一键隐藏搜索结果页右下角的 AI 追问悬浮圆钮与底部追问输入条（`AWESearchGeneralMultiRoundInputView`），同步归零结果流底部多余留白并屏蔽气泡展开与点击，开关切换即时生效无需重启。
- 彻底根治左滑进入与右滑退出他人个人主页时底部五栏 Dock 栏变色及形变的问题：移除离屏新建 `UITabBar` 造成的磨砂发灰、纵向拉伸与首页图标裁切，升级为无遮罩 `UIVisualEffectView` 清透液态玻璃外胶囊 + 独立原生 `_UITabSelectionView` 背景压暗透镜 + 1:1 实时等比转换图标与未读角标，并补齐 `AWENormalModeTabBar` / `AWEFakeTabBar` 全量背景层抑制与快照入口拦截，深浅色全模式转场零变色、零形变。

## 2.5.8

- 修复一键清屏后遇到直播间预览仍闪现被隐藏元素的问题：切页交接期间保留同 Feed 的清屏持有状态不误恢复，递归隐藏预载容器内控件，并同步拦截直播预流元素与生命周期入口（`AWEFeedLiveStreamTableViewCell` / `AWELiveNewPreStreamViewController` / `AWELivePreStreamView`）。
- 移除详情页直评悬浮输入卡片下方快捷表情栏（`AWECommentMiniEmoticonPanelView` / `AWECommentPublishGuidanceView`）在浅色模式下的白色遮罩：打通 `UITextEffectsWindow` 同场景跨窗匹配并清透内部宽容器、分隔线与紧贴父容器遮罩。
- 键盘上方快捷表情栏新增左右滑动选择、松手填入输入框与上拉取消交互及液态玻璃动效：滑动时在栏内跟随展示液态玻璃滑块与波浪放大动画，并在窗口顶层悬浮无裁切液态玻璃放大预览气泡；停在对应表情上松手自动填入输入框并触发弹射确认动效，上拉进入取消态自动形变为「松手取消」玻璃胶囊、松手不填入。
- 修复浅色模式下底部五栏 Dock 栏仍出现黑色底色的问题，并将顶栏液态玻璃在浅色模式下同步升级为无底色清透液态玻璃：修正底栏未单独配置时默认跟随系统无底色逻辑与关注等全屏视频频道下的图标墨色，同时为顶栏外胶囊、两侧圆钮与选中块接入浅色无黑底清透玻璃及系统外观变化实时监听。

## 2.5.7

- 修复搜索视频详情页在灰底横屏/环境色视频下打开并关闭评论区后底部输入栏变纯黑的问题：将搜索撑高视口纳入播放器背景色延伸作用域，并在底栏透明化及页面重现时同步刷新环境灰底。
- 适配抖音 40.4 图文详情页底部栏（`FullPageFeedBottomBarView`）双胶囊悬浮液态玻璃（左侧评论输入胶囊 + 右侧四键互动胶囊），支持胶囊外缝隙与底部安全区滚动透传及按压动效。
- 修复抖音 40.4 搜索视频详情页上下滑动后丢失底部悬浮液态玻璃并出现暗色遮罩的问题：兼容 40.4 挂载于 Cell 内部的输入栏坐标判定与视口撑高识别，同步延伸图文/视频贴底压暗渐变。
- 根治抖音 41.x 每次打开与关闭评论区时底部 Dock 栏闪烁与跳动的问题：统一转场快照副本与实时原生底栏在暗底清透玻璃下的透镜透明度、材质档位、胶囊框及图标坐标，消除快照交接时的亮灰闪烁与位移脉冲。
- 修复进度条快进拖动时左下角标题与文案跑到底部输入栏下方的问题：补齐元素栈与进度条容器 `setBounds:` / `layoutSubviews` 溢出拦截、拓宽带章节/底栏锚点边距的溢出识别阈值，并在拖动全过程与异步寻帧完成后即时归位。
- 重调全局 Liquid Glass 丝滑交互动画：结合第二版柔顺手感与 `liquidglass.onemorethink.dev` 流体弹簧参数，放开柔和弹簧收束时长上限，升级错相液滴呼吸、高光渐隐与缓冲退场曲线，并补齐图文详情页进出与评论弹层首帧挂载动效。

## 2.5.6

- 根治上滑切换下一个视频时左下角头像闪烁与突兀切换的问题：直接接入抖音原生图片解码与内存缓存管线（原生支持字节自研编码格式并同步 0ms 命中），彻底封堵延迟绑定期间误读上一条复用头像与图层隐式交叉淡入闪烁。
- 优化 TikTok 快速连续上下滑动流畅度与 120Hz 高刷覆盖：解除高速拖拽与快速换向时的前馈速度截断，调校顺滑柔韧的跟手刚度与单次流体缓冲落位；补齐抖音 41.5 类方法高刷推进器适配，并修复未显式写时长的系统隐式/弹簧动画被跳过 120Hz 的问题。
- 修复全界面深浅色液态玻璃底色反转：暗色模式下为搜索视频悬浮评论框补齐暗色液态玻璃染色，浅色模式下恢复五栏底栏（含消息页与视频流）、中央圆形静音/播放按钮、清屏/倍速胶囊、主页信息弹层、搜索清理胶囊与听抖音透明玻璃的无底色通透液态玻璃质感，同时修复更多操作面板在暗色模式下的外观同步。
- 重构零延迟、高感知 Liquid Glass 流体交互动画：彻底移除评论区关闭后与手势返回完成后的延迟抖动；将评论区开合、输入框随键盘升降浮起与收拢、进出消息聊天窗口、分享视频面板（含图标阶梯涌现）、搜索视频点击放大进入详情、底栏点击与横向滑动跨栏切换（含图标波浪浮起）以及全局按钮/卡片按压拉伸升级为即时响应的 120Hz 液态弹性动效。

## 2.5.5

- Instagram 五栏底栏全程锁定原本的暗色通透液态玻璃与暗色选中胶囊：进出他人主页、消息页或任何页面均保持一致外观，压制 `AWEFakeTabBar` 底层幻影底板，并以独立透明底液态玻璃转场副本消除退出主页时的实心灰白条与闪烁。
- 修复深色模式下液态玻璃按钮变成近纯黑实色按钮的问题：移除图文详情页顶栏、底栏与悬浮评论编辑卡上的暗黑遮罩底色及重复染色，恢复真实暗色通透液态玻璃质感。
- 消除上滑切换下一个视频时左下角头像突兀切换的问题：兼容延迟交互绑定链路离屏提前同步当前作品作者信息，在后台预取并预解码后续视频头像，同时校验原生头像归属 UID 杜绝复用串图。
- 默认启用并打磨 Liquid Glass 流体交互动画：补齐打开与关闭评论区、唤醒与收起评论输入框、从消息页进出聊天窗口、点击底栏跨栏切换页面、展开与收起评论回复（层叠展开）及评论右侧点赞/点踩的丝滑过渡动效。
- 优化 TikTok 底栏物理阻尼参数：提高近临界收束阻尼并收敛微形变回弹幅度，消除过度 Q 弹果冻感，使跟手与落位更加丝滑优雅。

## 2.5.2

- 修正搜索视频快进后昵称、标题、右侧按钮和进度条落到输入栏下方的问题，处理评论输入栏偶发的白色底板。
- 调整冷启动第一页的上滑判定。上下往返时保留作者和文案的布局，清屏后开关评论不再主动恢复底下的控件。
- Instagram 深色底栏进出主页和消息页时保留原来的材质、图标与选中色。
- 键盘上方的快捷表情支持左右滑动。新增「液态玻璃 → 清屏播放 → 清屏播放控件」，可选跟随底栏、液态玻璃或模糊玻璃。
- 「交互动画」加入搜索框、输入和搜索结果动效。调整按钮、开关、评论与页面转场，滑动取消时收回按压反馈，翻页缩放只作用在画面上。

## 2.5.1

- 图文详情页顶部按钮和底部评论、互动胶囊跟随系统深浅色切换。深色时降低玻璃亮度，减轻正文透过玻璃干扰图标的问题。
- 搜索视频的悬浮输入栏不再依赖「视频全屏」。画面延伸到栏下方，去掉底部压暗渐变和黑线，缩短胶囊并增加文字和按钮两侧的留白。
- 「交互动画」开启时立即预览。按住按钮放大，拖动时沿手指方向拉伸，松开回弹。补上开关和图文玻璃的反馈，增强评论、输入框、页面切换和上下刷视频的动效。

## 2.5.0

- 搜索视频详情去掉播放器底部压暗渐变，透明和悬浮输入栏均生效。空白推荐行不再顶高昵称、文案和发布时间。
- Instagram 风格新增「隐藏头像加号」，可单独隐藏自己主页头像右下角的加号。
- 进出个人主页和消息页时，底栏沿用当前选中胶囊、图标与玻璃外观。关闭底栏物理引擎时清除弹性形变，保留正常收放和切换。
- 优化 Siri AI、TikTok 拖动和变帧率下的跟手表现，修正快速上滑时翻页落回原视频的情况。
- 新增「播放与画质 → 显示与流畅度 → 交互动画」，默认关闭。开启后为点按与关闭、点赞、评论和输入框、主页、消息、聊天、应用内通知和上下刷视频提供动效。

## 2.4.6

- Instagram 消息页在列表外为搜索框留出位置，显示或隐藏顶部头像行时均保留原生下拉。修正普通会话与互动消息内层的原生暗色底板，保留置顶标识。
- 搜索视频详情的悬浮输入栏在首轮布局应用玻璃，避免主题刷新清掉材质。图文详情的顶部按钮组跟随正文深浅色。
- 搜索视频全屏按实际底栏统一分页和控件高度，滑动期间不切换行高，移除叠加的 Instagram 遮罩。
- 一键清屏在翻页前隐藏新视频控件，支持信息流直播预览。新增「播放与画质 → 清屏时保留进度条」，默认关闭。

## 2.4.5

- 私聊输入框启用悬浮玻璃时，消息列表延伸到系统键盘上沿，去掉输入行背后的整条白底。
- 图集详情的分段进度条与触摸区跟随文案和评论栏之间的可用空间，隐藏相关搜索后不再保留空行。
- 搜索视频全屏时由同一播放器铺到屏幕底部，取消底部补画和悬浮液态玻璃的黑色染色，保留原生翻页和进度条位置。
- 调整视频详情页直接发评论时的悬浮输入框，让文字、工具栏和快捷表情共用一张玻璃卡片。
- 统一 Instagram 消息页普通会话及互动消息的深色底板。新增「界面精简 → 消息页精简 → 显示顶部头像行」，关闭后收起整行。
- 修正进出作者主页和消息页时，底栏选中图标短暂变为空心的问题。

## 2.4.3

- 优化 Instagram 风格冷启动的首次上滑，触摸跟踪期间暂停离屏预排版。
- 修正从搜索用户列表打开主页时头像和资料被导航栏截断的问题。图文详情页上下玻璃按钮跟随页面实际深浅色。
- 搜索视频底栏默认透明，可在「液态玻璃 → 搜索页 → 搜索视频底部输入框」选择悬浮液态玻璃或悬浮模糊玻璃。
- 修正搜索视频文案离进度条过远的问题，长按倍速时文案原位淡出。

## 2.4.2

- 信息流连滑默认关闭。关闭时保留抖音原生上下翻页和过渡动画，减少滑动时的停顿和闪跳。
- 开启连滑后，根据松手速度修正被限制在一页内的惯性距离，支持上下连续甩动和慢拖停留。搜索结果详情保留原生分页。
- 减少刷视频时重复的文案、进度条和 Reels 封面处理，精简顶栏跟随手势时的页面检查。

## 2.4.1

- 优化信息流连续滑动，保留连续甩动和反向滑动时的系统惯性落点，减少松手时的速度突变。
- 预加载改为按预计落点触发，快速滑过中间视频时延后重复的文字和进度条布局，接近落点后恢复。
- 优化 Instagram 风格 Reels，合并右侧互动按钮的重复布局，将视频封面亮度采样移到后台。

## 2.4.0

- 修复开启「上下滑动顺畅（信息流连滑）」后画面不跟手、松手突然跳页的问题。慢拖松手保留当前位置，快滑按惯性跨条浏览，搜索详情保留原生分页。
- 优化 Siri AI 和 TikTok 底栏跟手动画，平滑衔接慢拖和快划，减少变速时的顿挫。
- 减少信息流滚动时的重复页面检查、预加载和底栏设置读取，交由抖音在滚动结束时选择播放内容。

## 2.3.9

- 修复冷启动时 Instagram 底栏的原生底板测量与备用玻璃互相触发，导致主线程递归和开屏卡死。
- 一键清屏默认在右下角显示「隐藏 / 显示」小字，隐藏播放控件时保留底部菜单栏。可切换图标，长按锁定或解锁拖动位置。
- 修复从搜索结果打开视频详情页时左下角昵称、文案与发布时间被离屏预排版下移压入底部评论输入栏的问题。
- 修复多行文案展开/重排及开启「显示视频时长（上方）」时，发布时间属地、视频时长读数、右侧「听抖音」与底部图片进度条重叠的问题。
- 修复评论区弹出第三方或紧凑高度键盘时液态玻璃背板瞬跳及中部画面玻璃截断露黑的问题。
- 修复底部「相关搜索」等导流栏因原生坐标位于交互根视图底边下方而被误判为未重排悬垂、沉入悬浮底栏后方被遮挡的问题。
- 修复左滑进出个人主页及点进消息页退出后底栏液态玻璃材质被重置或切换为实色灰底的问题，转场与切页全程保持原始清透玻璃外观。
- 新增信息流直播预览页「显示点击进入直播间按钮」与「显示直播间旋转按钮」两个独立开关（位于「界面精简 → 播放页精简 → 直播预览」）。
- 深度优化 TikTok 底栏交互物理动画并清理冗余渲染路径：消除松手速度切换阶跃、双通道位移拍频与材质形变死区跳变，满帧 120Hz 更丝滑跟手。
- 全面重构适配「上下滑动顺畅（信息流连滑）」无极惯性引擎：修正 arm64 私有滚动落点签名匹配与冷启动分页吸附拦截，调优全屏长页自由滑行阻尼并拦截后置拉回，实现单次滑动顺畅连刷多条视频。

## 2.3.8

- 移除自动连播对全局偏好通知的同步监听，推荐流显示后再异步接入抖音连播服务，避免启动期间阻塞。
- 从搜索结果打开视频时保留抖音原生的视口、行高和分页，避免在导航首轮布局中改写播放页尺寸。
- 冷启动底栏高度推算仅用于已识别的首页或朋友页根信息流，避免把底栏预留量应用到详情页。

## 2.3.7

- 新增信息流「一键清屏按钮」，点击切换抖音原生清屏，浮钮可再次点击恢复。
- 跟进 DYKiller 0.7.7 的悬浮话题贴纸移除、原生自动连播和直播停留时长设置。DYe 智能播放开启时优先使用现有翻页策略。
- 视频时长让位与手动上移量叠加，恢复负值下移的调节效果；同步修正清屏页进度条底衬。

## 2.3.6

- 修复无后台冷启动刚打开抖音前几条预加载视频偶发左下角多行/带 Emoji 文案及右下角音乐转盘与底栏重叠的问题，补齐冷启动胶囊顶边确定性推算、双栈硬防撞净空守卫与 `YYLabel` 异步字形高度实时重对齐。
- 修复切换暗色模式时主线程递归遍历视图树导致的偶发卡顿，合并去重异步无动画主题刷新事务；并统一个人主页（含收藏夹及音乐/商品/地点/特效等子列表行）暗色背景与文字对比度，彻底消除暗色模式下的白底色块与白字隐形。
- 重构 TikTok 底栏物理引擎视觉重心分配：在底栏本体完整激活上微提悬浮拉伸、下微拉柔韧压缩、快速甩动速度耦合弹性形变与拍摄圆键协同跳动，同时在未确认微拉/微提与取消回弹期间锁定视频文案、昵称、头像和右侧栏不动，让物理交互真实聚焦于底栏本身。
- 深度优化全局 120Hz 流畅度：以 `CTLineGetBoundsWithOptions` O(1) 行级字形测量替代逐 glyph 图像扫描（消除 4ms 测量尖峰与彩色位图 Emoji 漏测），并移除顶栏静止态无限空跑动画唤醒。

## 2.3.5

- 修复原生风格悬浮液态玻璃底栏左滑进入作者主页时胶囊玻璃与拍摄圆键消失、「首页」被透镜挖空只剩残边及底部露黑条的问题，转场全程完整保留四栏胶囊与拍摄圆键。
- 修复原生风格刷视频时左下角作者文案、底部导流条与右侧互动栏偶发整体多上移约 82pt 错位重叠的竞态问题。
- 修复 Instagram 风格左滑进入作者主页时底栏胶囊发亮变灰、选中胶囊反转为浅白亮灰的问题，左滑转场全程保持与平时静息态完全一致的底栏外观。
- 彻底重构「上下滑动顺畅（信息流连滑）」无极滑动引擎：接管抖音 41.5+ `AWEPageSnapController` 单视频锁页钳制，实现真正随处可停的无极滑动与跨多视频原生 120Hz 自由惯性连滑。
- 深度优化 TikTok 交互动画丝滑度与全局 120Hz 流畅度：将微交互到宏观缩放升级为单调起手锚点 C2 五次平滑交接，消除近终点落位二次微颤；并为 120Hz 实时联动引入视口剔除与 O(1) 头像顶边缓存，大幅削减离屏缓存 Cell 的重复重算开销。

## 2.3.4

- 修复关闭评论区或半屏弹层时右侧互动栏、左下角作者文案区、进度条与底部五栏 Dock 闪跳一下的问题。
- 修复切换或复用视频页时进度条偶发多上移约 83pt 卡在左下角作者头像上方的竞态问题，并同步清除 Ins 底栏模式下的原生进度条深色垫层。
- 优化 TikTok 底栏的手势交接、亚像素形变和回弹，让进度条、作者区和右侧互动栏跟随底栏连续移动。
- 降低普通视图的几何拦截开销，减少作者区重复布局，并限制停止滑动后每批启动的原画预取数量。

## 2.3.3

- 修复第三方原画延迟预取在信息流中递归读取视频模型、耗尽主线程调用栈导致的闪退。

## 2.3.2

- 合并切页时重复的同步布局，避免在宿主布局过程中再次强制布局整个视频页。
- 调试 ZIP 附带前一次及最近几次会话的退出状态，以及系统已提供的崩溃报告。

## 2.3.1

- 调整视频切页时的控件定位与预热，减少右侧控件和作者区的位置跳变。
- 修复悬浮评论输入框的玻璃与编辑间距，新增可选的 Ins 红色发送键。
- 优化分享联系人头像尺寸、主页转场底栏、长按倍速提示与 SiriAI 顶底栏短线收起时序。
- 新增信息流连续惯性滑动开关，并调整滑动期间的画质预取及 UI 更新。

## 2.3.0

- 修复播放页右下角「=」更多按钮在评论区/弹层收起后或首次加载时偶发掉到底栏上方错位的问题，始终锁定不低于左下角圆形头像顶边。
- 修复 Ins 个人与作者主页五图标分段栏左右横滑切换页面时的指示横线与图标高亮延迟，实现 120Hz 实时跟手过渡。
- 修复 Ins 分享面板刚点开时联系人圆形头像先偏大再缩小及火花/在线副标题短暂出现在左上角的问题，首帧即按标准尺寸与居中布局落位。
- 修复暗黑模式选择「Ins 黑色」时消息页聊天行、外层骨架容器与天窗角标仍显示抖音原生黑灰（#161616）导致颜色不统一的问题。
- 重构评论区「悬浮发评论框」为无遮罩悬浮液态玻璃胶囊，彻底清除底部矩形玻璃底板、滚动边缘雾化遮罩与顶部分隔细线。
- 进一步优化 TikTok 与 SiriAI 底栏快速连续上下滑动时的帧率稳定性，消除高速翻页中途重型字形重测、重复作者快照反射与高频触摸树遍历造成的掉帧。

## 2.2.9

- 底栏处于 SiriAI / TikTok 最小化状态下滑切换直播与视频时，首帧直接锁定标题、文案与头像在底部最小化位置，彻底消除入屏后自动下跳与下坠。
- Ins 顶栏下拉出现「下拉刷新推荐频道」时，以连贯上浮微缩聚拢动画优雅隐藏中央「Reels · 好友」与频道标题，松手后丝滑弹性复位，消除文字重叠。
- 修复点击视频文案展开评论区后，下拉面板或列表再往回拉时顶部作者展开文案消失的问题。
- 修复首次从评论区点击进入他人 Ins 主页时作品/粉丝/关注显示为 0、关注按钮下方出现浅灰占位横条及作品加载延迟的问题。
- 评论区新增可选「悬浮发评论框」开关（界面精简 › 评论区精简 › 评论区元素），去除底部整块底座与顶部分隔线，保留独立悬浮胶囊发评论框并支持四周滚动穿透。
- 根除 Ins 分享面板每次打开时联系人头像先呈棱形再变圆形的问题，首帧即保持标准正圆。
- 原画解析接口全面替换为 `https://parse.lxin.us.ci/?url=`（HTTPS），支持视频、图集与实况图原画及多清晰度档位解析。

## 2.2.8

- 修复经典深色模式下 iOS 白天浅色外观导致长按二倍速胶囊与私聊顶栏/输入区玻璃变为白色模糊的问题，统一保持深色磨砂与通透玻璃。
- 修复首次进入 Ins 他人主页时作品列表未加载一直转圈、头像空白、统计数为 0 及头部下方出现深灰占位横条的问题。
- 大幅优化 TikTok 与 SiriAI 底栏快速连续上下滑动缩放的性能，将液态玻璃变形矩阵升级为纯 2D 仿射硬件合成快路径，消除运动中角标重建与跨视图重排掉帧。
- 重构 TikTok 底栏双向液态缩放编排与微交互平滑交接，消除起手纵向反向鼓包与往复抽搐，对齐 SiriAI 灵动丝滑手感。
- 移除玻璃与 Ins 评论区顶部抓手下方的横穿细分隔线；统一 SiriAI 顶栏与底栏交互细线的显影曲线与自动隐退时序，消除一快一慢。

## 2.2.7

- Ins 消息页新增独立隐藏列表上方「消息」标题与「陌生消息」入口的开关，同时隐藏时自动收拢上方留白。
- 修复抖音应用内暗黑模式与主页搜索下顶栏底色偏灰、液态玻璃胶囊误落浅色的问题，统一暗色搜索页全页背景与玻璃极性。
- 优化首次进入 Ins 作者主页的加载与布局链路，消除动态横幅闪现、重复头像请求与高度跳变卡顿；新增「主页关注按钮颜色」设置（支持「原生」与「红色」）。
- 恢复 TikTok 与 SiriAI 底栏鲜明的双轴物理弹性、液态折射形变与图标/透镜惯性滞后；平滑快速下滑展开与「交互动画速率跟随滑动速度」下的完整过渡，消除上下滚动掉帧与瞬间跳大。
- Ins 作者主页「公开资料」气泡新增读取抖音原生「抖音号」，并支持长按气泡内任意条目一键复制。
- 「显示收藏提示」开关关闭后同时屏蔽底部「收藏成功 · 去看看」与「取消收藏」提示。

## 2.2.6

- 修复顶栏与底栏同时开启 SiriAI 时底栏收起后无法唤回的问题。减少 TikTok 底栏在高刷新率下动画期间的绘制开销，柔化粉雾玻璃的描边。
- 评论区新增独立隐藏「去汽水听」和顶部评论数的开关。隐藏顶部内容后为评论列表留出抓手间距。
- 修复 Ins 分享面板弹出时部分联系人头像短暂呈棱形的问题。搜索返回键与搜索框新增原生、液态玻璃和模糊玻璃三种材质。
- Ins 新增隐藏消息页新建按钮、主页头像旁重复昵称和主页加好友按钮的开关，并重新排列剩余控件。

## 2.2.5

- 稳定上滑切换视频时的作者卡位置，调整右下角「=」按钮与作者头像的对齐。
- 直播预览标题跟随 SiriAI 底栏收缩下移，修复底栏收成短线时的黑块与过渡白闪。
- 恢复 SiriAI、TikTok 和 Ins 底栏上下拖动的轻微回弹。
- 统一暗色搜索页的顶栏与内容区背景。
- 修复 SiriAI 隐藏短线后切视频时的闪现，以及 TikTok 底栏收缩后仍显示未读角标的问题。
- 避免在同一视频轻微上下拖动时唤出 Ins 顶栏，保留横拉唤醒。平滑 TikTok 底栏的轻拖展开，新增「交互动画速率跟随滑动速度」开关。
- 顶栏收缩隐藏时同步隐藏评论区右上角的搜索入口。新增「关闭评论区 AI 解析」开关，关闭后收起分页栏并保留评论列表。
- Ins 主页公开资料弹窗新增原生、液态玻璃和模糊玻璃三种样式。

## 2.2.4

- Ins 公开资料气泡使用更圆润的边角和指向箭头，文字和阴影贴合主页配色。
- Ins 分享联系人头像在弹出时使用固定圆形裁切，避免棱形过渡。

## 2.2.3

- Ins 公开资料气泡增加可见轮廓、阴影和指向箭头，适配浅色和深色主页。
- 公开资料读取抖音原生主页标签，识别 `IP：` 格式和公开性别。

## 2.2.2

- 接管抖音 41.5.0 的普通与吸顶双容器，恢复 DYe 原有 Ins 主页顶栏与点击入口。
- 分享进场沿用原生面板动画。联系人网格只生成当前可见行，关闭按钮复用配置，减少重复布局与材质动画。

## 2.2.1

- 自己和他人的主页按宿主导航组件挂载 Ins 顶栏。作者主页名称靠左，自己主页名称居中。
- Ins 作者主页的顶部昵称与头像均可打开公开资料气泡。主页 IP 属地和可见作品的发布地分别标注。
- Ins 分享网格在联系人列表就绪后安装，适配功能区延后显示和列表重建。调整搜索图标与文字留白。

## 2.1.10

- 恢复调试扳手的页面日志和音频专项 ZIP 导出。按需启用音频探针，合并视图遍历并分块写入 ZIP。
- 恢复自己和他人主页的 Ins 顶栏。点他人昵称可在随主题变化的气泡中查看公开性别与 IP 属地。
- 调整 Ins 分享面板的胶囊搜索框与圆形群分享按钮，新增隐藏右上角关闭按钮开关。

## 2.1.9

- Ins 分享面板使用 34pt 连续圆角。评论区展开文案采用双列排版，保留半屏和全屏切换时的文案和滚动位置。
- 对齐播放页文案和右侧更多按钮。自己和他人主页将日常与作品对应到九宫格和视频分页。
- 平滑底栏和顶栏的微拖动与手势移交，改进收缩时横滑展开的跟手感，减少滚动和动画期间的重复测量与绘制。
- 提供独立的自签 dylib，调整高刷协调器在启动时解析系统原函数的方式。

## 2.1.8

- Ins 风格的发布时间和地区可以显示在播放页作者旁、展开文案作者旁或两处。视频与图文共用作品数据。
- Ins 作者卡按 Dock 布局预留固定轨道空间，避免作品起播时左下角二次位移。
- 关闭底栏物理引擎后，保留上滑收缩与下滑展开。
- Ins 分享面板增加三列联系人、搜索和群分享入口，继续使用原生分享操作。

## 2.1.7

- INS 首页、消息和个人主页跟随 iOS 系统深浅色，统一底栏与页面配色。
- 稳定视频流分页尺寸，延后滚动中的行高刷新，减少底栏运动触发的进度条重排。
- 正式构建移除常驻诊断探针并启用链接裁剪。在原生底栏接管后释放隐藏的兜底玻璃效果。

## 2.1.6

- 修复冷启动进入 INS 首页时常只显示首条作品、下方长时间留白的问题。接续已到达的原生推荐批次，直接使用请求返回的作品，并在首屏内容不足时提前加载下一页。

## 2.1.5

- 修复抖音切回浅色模式后，INS 首页、消息和个人主页仍套用暗黑配色的问题。
- 底栏图标按当前页面选择深浅，修复浅底上的白色图标。

## 2.1.4

- 修复即时切换暗黑配色时，个人主页的头像、简介和按钮区域偶尔保留上一套配色的问题。

## 2.1.3

- Instagram 风格新增「暗黑配色」，可选「INS 暗黑」或「原生暗黑」。首页、消息和主页统一使用所选深色配色。
- 统一个人主页头部、作品标签和作品区底色，消除上下分层。
- 底栏首页按钮设为「直播」时，移除顶栏直播频道后仍可打开抖音直播广场。

## 2.1.2

- INS 首页、消息和个人主页跟随抖音应用内深浅主题，补齐消息列表浅色底板，以及状态栏和底部导航的配色。
- 稳定刷视频时的文案底边。INS 首页续页保留当前卡片布局，减少重复图片请求，切片时取消过期的视频准备，并在媒体准备失败时尝试同作品的备用地址。
- 修正转发评论面板选中头像后的白雾遮罩，保留未选头像时操作行的玻璃材质。

## 2.1.1

- **新增「显示视频右侧 AI 按钮」开关**。在「界面精简 → 播放页精简 → 播放页元素」中关闭后，视频右侧头像上方的 AI 入口移除。默认开启，可以随时恢复显示。

## 2.1.0

- **修复 iPad 首页右上角搜索显示越界**。开启顶栏玻璃后，右上角显示圆钮和居中的放大镜，点击继续进入抖音原生搜索。关闭顶栏玻璃后恢复原生入口样式。

## 2.0.9

- **修复 Instagram 风格下「我的」页面下拉露出动态封面并卡住的问题**。收住原生动态封面的下拉展开，隔离封面播放器与 Reels 布局，保留作品列表滚动、下拉刷新和点开作品播放。

## 2.0.8

- **插件设置全面重排为 iOS 27 风格（`DKSettingsLayout.{h,m}`、`DKSettingsMenu.xm`、`DKSettingsCell.xm`、`DKSettingsPopup.m`、`DKChangelogData.{h,m}`、`tools/gen-changelog-data.py`）**：
  - 一级页按「风格与外观 / 播放与内容 / 保存与数据 / 关于」四大类重新归类：Instagram 风格、液态玻璃、底栏与 Dock、播放页外观、播放与画质、内容过滤、界面精简、手势与交互、媒体保存、备份工具、插件工具各自成页，原「外观定制 / 功能增强」里混放的项目按用途拆分归位，长按菜单与手势、评论区复制合并进「手势与交互」；
  - 一级页顶部新增大标题头图（渐变图标、Dye 标题与版本胶囊），每一行图标改为 iOS 设置式彩色圆角底块 + 白色字形，同一大类统一配色，进入任意子页也能一眼看出所在分类；
  - 版本信息卡片重做：第一次点版本号显示本次版本更新，再点一次版本号切换为全部版本更新日志（内置自 CHANGELOG 自动生成），再点切回本次；
- **新增「隐藏头像便签气泡」开关（Instagram 风格 › 全页风格）**：可关闭个人主页头像左上角「打造你的专属空间…」气泡；
- **新增「首页仅推荐图文作品」开关（Instagram 风格 › 全页风格）**：INS 首页只展示图文与图集，作品不足时自动加载下一页。切换频道后仅接收当前频道的加载结果。
- **修复直播预览「直播中 / 昵称 / 简介」被悬浮底栏挡住（`DKVideoPageChrome.xm`）**：新版抖音把预览容器换成 `AWELivePreStreamView`，旧钩子认不出新容器导致信息块停在底栏后面，现两代容器共用同一套抬升逻辑；
- **修复非 INS 风格「模糊玻璃」下底栏与评论区一片白雾、文字图标看不清（`DKGlassTabBar.xm`、`DKCommentGlass.xm`）**：模糊玻璃底栏改为跟随页面底色极性（视频页深色磨砂 + 白图标），评论面板固定深色磨砂并反色为白字白图标，恢复旧版 DYKiller 的黑色模糊观感；
- **修复图文详情页顶部返回 / 搜索按钮液态玻璃错位（`DKNoteNativeTopBarGlass.xm`）**：内容层晚于顶栏布局时读到未就位的图标框，导致按钮被平移出玻璃；改为先完成内容层布局、拒绝异常位移并在下一帧自动对账重排；
- **INS 底部模糊遮罩与 Instagram 统一（`DKInstagramVideoLayout.xm`）**：遮罩只在进度条以下起雾、不再盖过作者名与文案，模糊半径 26→15 减淡、过渡曲线更长更自然；
- **修复从作者主页滑回视频时 INS 底栏缺失（`DKInstagramDockView.{h,m}`、`DKInstagramDockHooks.xm`）**：宿主底栏被挂进导航转场视图时改用实色胶囊兜底渲染，回到原位立即恢复液态玻璃；
- **修复进度条偶发压在文案中间、上滑一下才恢复（`DKInstagramAuthorHooks.xm`）**：作者卡在进度条已就位时直接贴进度条，不再沿用其它 cell / 其它 Dock 姿态留下的全局稳态底边，并增加不与进度条重叠的几何兜底；
- **Dock 动画流畅度**：INS 底栏运动途中按 1/3 物理像素阈值发布位置，避免弹簧尾段每帧触发整页进度条与文案同步造成的掉帧；

## 2.0.7

- **1:1 像素级重构 Instagram 首页艺术体字标（`DKInstagramIconView.m`、`DKInstagramHomeFeed.m`）**：
  - 按新版真机 Instagram 艺术体字标精确重写全部矢量贝塞尔路径，还原标志性的 `n → s` 连续手写连笔、`r → a` 平顶横折连笔以及更饱满均匀的笔画粗细与紧凑字宽，并默认移除首页字标右侧多余的 `⌄` 下拉箭头（点击字标仍可切换内容源）；
- **INS 首页顶部滚动自然渐进模糊遮罩（`DKInstagramHomeFeed.m`）**：
  - 将首页顶部导航栏（`+`、`Instagram` 字标、`♡`）并入内容流头部，下滑浏览时导航栏随画面自然上滚并柔和淡出，不再悬浮遮挡作品画面；
  - 重调顶部 `DKInstagramVariableBlurView` 高度与纯光学参数（仅覆盖状态栏安全区及约 `18pt` 自然羽化尾段，`blurRadius = 11.0`，轻柔低不透明度 `tintMaxAlpha = 0.08 / 0.14`，随滚动位置平滑浮现），彻底去除大面积发白厚雾感；
- **参考 Liquid Glass UI（`liquidglass.onemorethink.dev`）全面精简优化 SiriAI / TikTok / INS 底栏交互动画（`DKDockMotion.h`、`DKGlassTabBar.xm`、`DKInstagramDockView.m`、`DKInstagramDockHooks.xm`、`DKInstagramLikeAnimation.m`）**：
  - 遵循「单一清晰语义、不堆叠多余动效」原则，去除底栏叠层果冻挤压形变、整栏倾斜旋转、人工透视/切变矩阵（`sublayerTransform` 透视扭曲）、图标与选中透镜漂移晃动、切栏白色斜扫光以及 SiriAI 短线静息态周期性呼吸闪烁；
  - 将 SiriAI、TikTok、INS 三套底栏物理弹簧统一提升至近临界阻尼（`ζ = 0.94–0.97`），实现干净利落、无多余 Q 弹回弹的收放体验；
  - 停止拦截底栏横向滑动去晃动整个胶囊，将横向滑动与轻点完整交还 iOS 26 原生 `_UILiquidLensView` 跨栏平滑滑选；同步将 `< iOS 26` 兜底切栏与按钮按压收束为克制、顺滑的高阻尼反馈。

## 2.0.6

- **全面升级 Reels 与 INS 首页信息流点赞渐变红心交互动画（`DKInstagramLikeAnimation.{h,m}`、`DKInstagramLikeHooks.xm`、`DKInteractionIconHooks.xm`、`DKInstagramHomeFeed.m`）**：
  - 扩展至 8 组非连续 Instagram 日落/珊瑚/绯红/品红/幻紫流光渐变色盘，优化圆润饱满矢量心形与连点双击瀑布错位体验；
  - 双击 Reels 或 INS 首页信息流作品时，多段渐变红心弹性跃出后沿平滑二次贝塞尔弧线精准飞入对应点赞心形按钮，落点自动触发柔光晕环与接心弹性回弹；
  - 修复 Reels 单击点赞按钮漏播迷你渐变红心星点动效的问题，并为 INS 首页信息流补齐单击点赞跃心光晕、六粒放射渐变微粒、取消点赞柔顺回弹及收藏回弹，同步接入真实抖音点赞/收藏状态写入；
- **INS 首页信息流艺术体字标与首次进页防卡死重构（`DKInstagramIconView.{h,m}`、`DKInstagramHomeFeed.{h,m}`、`DKInstagramHomeHooks.xm`、`DKInstagramDockHooks.xm`）**：
  - 纯矢量重绘 Instagram Sans Headline 艺术体 `Instagram ⌄` 顶部字标（模板图自动适配深浅模式，切换「已关注 / 朋友」平滑还原中文标题）；
  - 根除首次点击 INS 首页出现数秒卡死的问题：`AWEHotListDataController` 改用轻量异步 `refreshWithCompletion:` 避开冷启动同步磁盘锁，首帧零阻塞从内存推荐流瞬时预填卡片，将 `AVPlayer` 改为按需惰性初始化并用 `AVURLAsset loadValuesAsynchronouslyForKeys:` 异步探测可播放性，增加 4 秒加载超时保护并静态缓存互动图标与日期格式化器；
  - 顺带修复浅色模式下 INS 首页底部五栏 Dock 图标受底层暗色视频流误判导致白底白图标的问题；
- **新增「底栏首页按钮接入」自定义频道选择（`DKKeys.h`、`DKInstagramStyle.h`、`DKInstagramSettings.xm`、`DKSettingsLayout.m`、`DKInstagramTopBar.xm`、`DKInstagramRuntimeBridge.m`）**：
  - 在「外观定制 › Instagram风 › 底部五栏导航」新增「底栏首页按钮接入」单选项，支持自由选择接入「默认（Instagram首页）/ 同城 / 关注 / 好友 / 热点 / 经验 / 团购 / 直播」，未单独选择时默认保持 Instagram 首页信息流；
  - 兼容同城城市名目录还原（`DKTopChannelCatalog`）与独立好友 Tab 路由，并修正 `homepage_hotspot` 不被误判为推荐流；
- **修复 INS 个人主页顶部显示昵称并全量打通原生按钮接口（`DKInstagramProfileViews.{h,m}`、`DKInstagramProfileHooks.xm`）**：
  - 顶部标题由数字抖音号改为显示真实抖音昵称；
  - 基于抖音 41.2 实机视图树与接口全量打通「篇帖子」（定位切换作品分栏）、「位粉丝 / 关注」（直连 `AWEProfileSocialStatisticViewV2` / `handleClickWithItemId:` / `relationBtnClickedWithTag:`）、「编辑主页」（直连 `AWEProfileHeaderHomeShortcutView.editButton` / `editProfile:`）、「分享主页」（直连 `AWEProfileHeaderNameLabelContainerView.qrcodeIconTapped` 与原生分享）、「+👤 添加好友」（直连顶栏 `添加好友` / `addFriend:`）、切换账号与侧边栏入口；
- **复刻 Liquid Glass UI 交互动效至 INS 风格底栏与按钮（`DKInstagramLikeAnimation.{h,m}`、`DKInstagramDockView.m`、`DKInstagramProfileViews.m`、`DKInstagramHomeFeed.m`）**：
  - 借鉴 `liquidglass.onemorethink.dev` 的 `GlassLens` 旅行透镜膨胀（`ω=14 ζ=0.75`）、抵达镜面高光扫光与 `GlassButton` 果冻按压弹簧（`ω=16 ζ=0.60`），为 INS 底栏切栏（含 iOS 26+ 原生 `_UILiquidLensView` 协同高光与 `< iOS 26` 旅行放大胶囊）以及 INS 首页/个人主页核心按钮叠加细腻 120Hz 液态玻璃按压弹性与镜面高光扫光，全程遵循系统减少动态效果设置。

## 2.0.5

- **1:1 像素级复刻 Instagram 四大界面（个人主页 / Reels / 消息页 / 首页信息流，保持底栏外观不变）**：
  - **个人主页（`DKInstagramProfileViews.m`、`DKInstagramProfileHooks.xm`）**：顶栏切换为纯白/纯黑自适应不透明背景（根除上方横幅渗透与状态栏配色错乱），全矢量重绘 `+`、居中加粗用户名与细下拉箭头 `⌄`、Threads `@`（直达 Dye 设置）与三横线 `≡`；头像换为无外环 `82pt` 圆形加右下角反色圆形 `+` 徽标与「打造你的专属空间...」便签气泡；数据文案对齐「篇帖子 / 位粉丝 / 关注」并移除「抖音号：...」；修复作品标签栏（`AWERLSegmentView`）浅色模式下深灰底条并补齐底部细线与纯色激活下划线、3×3 实心圆角方格 / Reels / 标记人像矢量图标；
  - **Reels 视频流（`DKInstagramIconView.m`、`DKInstagramAuthorView.m`）**：按最新版 Instagram 方向重绘转发双箭头（左上向上 + 右下向下）、平顶圆尾 Direct 分享纸飞机与 `=` 更多按钮，微调关注描边胶囊比例与间距；
  - **消息页 Direct（`DKInstagramMessagesHooks.xm`、`DKInstagramNoteComposer.m`）**：顶栏升级为居中加粗用户名 + 极细下拉矢量箭头 + 矢量新建消息图标，紧接顶栏下方置顶全宽圆角搜索胶囊（灰阶矢量放大镜 +「搜索」，位于便签头像行之上）；Skylight 头像行仅在本人首格挂载「痴迷于...」便签气泡、文案改为「你的便签」并隐藏绿色 `+` 角标，同时隐藏「状态设置」齿轮格；列表分段头更新为「消息 / 陌生消息」；
  - **首页信息流（`DKInstagramHomeFeed.m`、`DKInstagramHomeHooks.xm`）**：修复浅色模式下状态栏文字白色不可见；顶栏改用矢量 `+`、无下拉箭头的 Instagram Sans 圆角几何字标（点击仍可切换内容源）及带描边红点的矢量心形；放大 Stories 头像并改用反色圆形 `+` 徽标、去掉多余分隔线；帖子卡片升级「为你推荐」副标题、`=` 更多按钮、矢量静音扬声器图标、多图居中圆点指示器、全部四项互动计数展示、蓝紫色 `#话题` / `@提及` 高亮及紧凑中文日期；
- **新增「底栏物理引擎」总开关（`DKTabBarAppearance.{h,xm}`、`DKTabBarAppearanceSettings.xm`、`DKInstagramDockHooks.xm`、`DKGlassTabBar.xm`、`DKTabBarCollapse.xm`）**：
  - 在「外观定制 › Dock 栏尺寸与物理」新增开关（默认开启），关闭后立即归位并彻底停用底栏拖拽弹性、液态果冻形变与滑动收缩物理引擎（Instagram 风格底栏与悬浮液态玻璃底栏均生效）；
- **新增 Dock 栏长宽高百分比尺寸调节（`DKTabBarAppearance.{h,xm}`、`DKInstagramDockView.{h,m}`、`DKInstagramDockHooks.xm`、`DKGlassTabBar.xm`、`DKSettingsLayout.m`）**：
  - 在「外观定制 › Dock 栏尺寸与物理」新增「Dock 整体大小」「Dock 长度（宽）」「Dock 高度（高）」三项 `10%–250%` 百分比滑条（最小可调极小，最大可调极大，默认 `100%`），同时支持 Instagram 风格底栏、悬浮液态玻璃底栏与抖音原生底栏；
- **新增「默认隐藏顶部按钮（暂停时显示）」开关（`DKTopBarAlpha.{h,xm}`、`DKTopBarSettings.xm`、`DKInstagramTopBar.xm`、`DKInstagramPlayerControls.xm`、`DKSettingsLayout.m`）**：
  - 在「界面精简 › 首页顶栏」新增开关（默认关闭），开启后视频播放期间默认隐藏顶部按钮与导航栏，仅点击暂停视频时自动显现，继续播放或切换视频后再次隐藏（原生模式、液态玻璃与 Instagram风均生效）。

## 2.0.4beta1

- **Instagram 风格全页升级（第一栏首页、第三栏消息、第五栏个人/作者主页，仅开启「Instagram风」生效，原生模式零影响）**：
  - **Instagram 首页信息流（`DKInstagramHomeFeed.{h,m}`、`DKInstagramHomeHooks.xm`）**：开启「Instagram风」后点击底部第一栏进入 Instagram 风格主页（顶部渐进模糊导航 `+` / `Instagram ▾` 频道切换 / 通知红心、Stories 真实作者渐变环、4:5 信息流卡片、共享单路 `AVPlayer` 居中自动播放与静音切换、双击渐变红心、转发与点击直达详情），离开或关闭「Instagram风」后立即停止播放并无损恢复原生界面；
  - **Instagram 消息页风格（`DKInstagramMessagesHooks.xm`、`DKInstagramNoteComposer.{h,m}`）**：在消息页启用顶部纯光学渐进模糊导航、用户名下拉标题与新建聊天矢量入口、圆角搜索胶囊与「消息 / 请求」分段栏、本人好友动态思考便签气泡（与个人主页实时同步）及极简列表外观，关闭即刻无损还原；
  - **Instagram 个人与作者主页（`DKInstagramProfileViews.{h,m}`、`DKInstagramProfileHooks.xm`）**：为个人主页与作者主页提供清洁顶栏（保留 Dye 设置快捷入口）、头像与共享状态便签、三列作品/粉丝/关注数据、圆角双按钮与纯图标作品标签栏，全部桥接真实抖音原生操作，关闭即刻无损还原；
- **新增 Instagram 渐变红心点赞动画与真实转发接入（`DKInstagramLikeAnimation.{h,m}`、`DKInstagramLikeHooks.xm`、`DKInstagramRepostHooks.xm`、`DKInstagramRuntimeBridge.m`）**：
  - 双击视频在点击坐标弹出多段渐变红心并沿平滑弧线飞入右侧点赞图标（兼容「双击打开评论区」互斥，并在「Instagram风」下静默抖音原生双击动画）；单击点赞按钮伴随轻盈红心星点动效；
  - 接入真实抖音转发通道（优先直调推荐给朋友服务，自动兜底静默调度原生分享面板命中「推荐给朋友 / 取消推荐 / 转发到日常」），并弹出 Instagram 风格「已转发给朋友 · 撤销」悬浮提示条；
- **全面优化交互动画丝滑度、顶栏显隐手势与底部渐进模糊无缝过渡（`DKInstagramVariableBlurView.{h,m}`、`DKInstagramVideoLayout.xm`、`DKFeedHorizontalWake.h`、`DKInstagramTopBar.xm`、`DKTabBarCollapse.xm`、`DKDockMotion.h`）**：
  - 底部模糊遮罩改为 `CAPortalLayer` 120Hz 实时垂直镜像视频底缘 + 顶层无色偏 `CAFilter("variableBlur")` 五次 C2 羽化滤镜 + 9 段平滑单调暗角，彻底消除静态封面叠加造成的底栏硬切分层；
  - 顶栏文字按钮显隐接入原生视频表 `UIPanGestureRecognizer` 速度投影与折返直驱状态机并收紧斜滑横向唤醒门槛，解决分页快滑上滑/下滑偶尔不出现或误弹出的问题；
  - 统一将三套 Dock 物理与全项目按键/面板/胶囊弹簧收敛至高阻尼丝滑流畅曲线，消除多段生硬 Q 弹与衔接顿挫。
- **彻底修复 INS「底部模糊遮罩（不裁切视频）」视频与底栏分层硬切及暗背景底部文案变黑看不清（`DKInstagramVideoLayout.xm`、`DKInstagramAuthorView.m`）**：
  - 修复 iOS 26/27 下截断带「` ...`」的多段 `NSMutableAttributedString` 携带 `linearExposure` HDR 白字在 CoreText 中退化为纯黑文字的问题，改为双纯文本 `UILabel` 拼接方案，暗/黑背景下底部单行文案与「` ...`」始终通透纯白清晰可读；
  - 递归深度 6 层静默抖音贴底 `AWEGradientView` 暗线，修正 `DKInsScrimOverlayView` 底部渐变严格单调平滑过渡；
  - 重写底部遮罩采样与羽化架构：非触底（横屏/带上下留白）与纯黑底边视频直接 1:1 延续播放器真实底色（零灰底泛白、零分层）；触底彩色竖屏视频仅采样最底端 `8%` 像素并用 `68pt` 三次平滑羽化跨越视频底边，实现视频与底栏零接缝自然衔接。
- **修复抖音 41.2+ 已开启「隐藏评论区放大按钮 / 隐藏评论区关闭按钮」仍显示右上角两键（`DKCommentHeaderClean.xm`、`DKInstagramAuthorHooks.xm`）**：
  - 适配抖音 41.2+ 将放大/缩小/关闭按钮（`AWECommentSwiftBizUI.CommentInteractionBaseButton`）直挂于 `CommentContainerInnerViewController.view` 顶层的新布局，补齐容器同步与写入点守门，彻底隐藏两键并支持开关即时无损还原。
- **修复评论区液态玻璃在系统暗色模式下文字与图标未反色成白色导致看不清（`DKCommentGlass.{h,xm}`、`DKInstagramAuthorHooks.xm`）**：
  - 新增暗色玻璃无损反色引擎：当系统为深色模式且抖音评论区原底为浅色时，实时将评论正文（`YYLabel` / `BaseCellCommentLabel`）、作者名/日期/回复/分页标题（`UILabel` / `IESSegmentedControl`）、底部输入框占位文字与输入文字、深蓝歌名/链接、分页指示条及单色小图标反色为高对比通透白色/浅蓝色（自动跳过彩色头像、表情包与红心），并在切回浅色模式或关闭玻璃时 100% 原样还原；
  - 同步对齐 INS 展开文案头与评论区液态玻璃的明暗外观。
- **1:1 像素级重绘 Instagram 风格底部五栏图标全十态（`DKInstagramIconView.m`、`DKInstagramDockView.m`、`tests/instagram_reels_ui_test.m`）**：
  - 按最新 Instagram 底栏图标逐像素 1:1 重绘全部 5 栏（`Home` / `Reels` / `Direct` / `Search` / `Profile`）的未选中与选中全部十种状态，包括圆顶大拱门房屋、竖向大圆角 Reels 播放框与镂空三角、平顶圆尾 Direct 纸飞机与镂空折痕、选中加粗 Search 放大镜及实心镂空人像 Profile，并微调未选中纯白透明度与视觉尺寸。

## 2.0.3beta10

- **彻底修复刷到直播间预览画面与控件剧烈抖动（`DKVideoPageChrome.xm`、`DKRefreshRatePolicy.h`、`DouyinHeaders.h`、`tests/refresh_rate_policy_test.c`）**：
  - 直播预播控制层 `controlContainer`（`HTSEventForwardingView`）由 `transform.ty` 改为 `bounds.origin.y` 坐标系抬升并加装 `setBounds:` 锚定，保持 `frame` 与 `transform` 始终为原生零冲突状态，彻底消除与宿主 AutoLayout / Masonry 及复用瞬态互相打架引发的 ±83pt 剧烈抖动；
  - 将 `IESLiveCommonTaskScheduler` / `IESLiveStream` / `AWELivePreStream` 纳入媒体帧率保护名单，避免高刷劫持 30/60fps 直播流调度器导致高频掉帧与卡顿。
- **修复部分账号点击 INS 底栏最左 Home 按钮提示「当前账号未开放原生双列图文频道」（`DKInstagramRuntimeBridge.m`）**：
  - 扩展 `AWEHPXTabChannelManager` 子频道探测以优先切换真实原生双列图文频道；当该账号确实未灰度开放原生双列频道时，不再弹出阻断提示，自动平滑回退至关注页 / 首频道或刷新当前首页。
- **修复右侧互动按钮缩放后 INS 转发键错位偏大（`DKInteractionAppearance.xm`、`DKInstagramRightRail.xm`）**：
  - 将 `DKInsRepostRowView` 与 `DKInsMoreRowView` 完整纳入「互动按钮缩放」「透明度」与「显示模式」管理，并按原生 `AWEBaseElementView` 几何尺寸对齐，彻底消除转发按钮尺寸偏大与横向错位。
- **新增全局「显示收藏成功提示」开关（`DKFavoriteToastBlock.xm`、`DKKeys.h`、`DKSettingsLayout.m`）**：
  - 在「界面精简 › 视频播放 › 播放页精简 › 播放页元素」新增开关（默认开启），关闭后在原生与 Instagram 风格下均不再弹出底部「收藏成功 · 去看看」提示条，不影响收藏写入与取消收藏提示。
- **新增「显示评论区顶部小白条」独立开关（`DKInstagramAuthorHooks.xm`、`DKCommentHeaderClean.xm`、`DKInstagramTopBar.xm`、`DKInstagramSettings.xm`、`DKInstagramStyle.h`、`DKKeys.h`、`DKSettingsLayout.m`）**：
  - 在「Instagram风 › 右侧六键与作者信息区」新增开关（默认开启），关闭后隐藏评论区顶部居中下拉小白条并自动收回顶部 `16pt` 额外留白。
- **新增「隐藏关注页直播胶囊」独立开关（`DKFollowLiveCapsule.xm`、`DKKeys.h`、`DKSettingsLayout.m`）**：
  - 在「界面精简 › 首页顶栏」新增独立开关，可单独隐藏关注页顶部的「N 个直播 ▾」悬浮胶囊（`AWEConcernSkylightCapsuleView`），开关即时生效。
- **INS 无底色底栏新增「跟随系统」模式（`DKInstagramDockHooks.xm`、`DKInstagramDockView.{h,m}`、`DKInstagramSettings.xm`、`DKInstagramTopBar.xm`、`DKInstagramStyle.h`、`DKKeys.h`、`DKSettingsLayout.m`）**：
  - 在「Instagram风 › 底部五栏导航」将「底栏无底色」升级为三档可选（`关闭 / 始终无底色 / 跟随系统`）：选择「跟随系统」后，系统深色模式自动呈现暗黑玻璃底色，系统浅色模式呈现默认无底色清透液态玻璃，并实时响应系统明暗切换。

## 2.0.3beta9

- **重绘 Instagram 底栏同款斜角纸飞机图标（`DKInstagramIconView.m`、`DKTabBarIconDraw.m`、`DKInteractionIconDraw.m`）**：
  - 将原平顶偏直的纸飞机图标重绘为与 Instagram 底栏一致的 40° 轴向右上倾斜柔角纸飞机，同步更新底栏 Direct 图标（含选中态实心与对角折痕镂空）、右侧分享纸飞机及底栏/互动按钮自定义纸飞机样式。
- **移除视频画面左下角音乐/原声条（`DKInstagramAuthorView.{h,m}`、`DKInstagramAuthorHooks.xm`、`DKInstagramSettings.xm`、`DKSettingsLayout.m`）**：
  - Instagram 风格左下角作者区精简为「头像 + 昵称 + 关注按钮」与单行可展开文案，视频画面不再显示音乐/汽水音乐/跟拍条，音乐详情与拍同款继续统一由右侧「`=`」菜单进入。
- **新增「关闭底栏点击震动」开关（`DKTabBarHaptic.xm`、`DKInstagramDockView.{h,m}`、`DKInstagramDockHooks.xm`、`DKTabBarAppearanceSettings.xm`、`DKKeys.h`、`DKSettingsLayout.m`）**：
  - 在「外观定制 › 底栏图标」新增独立开关，开启后静默底部导航栏点击与切栏触觉反馈（全面覆盖 Instagram 风格五栏底栏、悬浮液态玻璃底栏、抖音原生底栏及 iOS 26/27 原生液态透镜系统反馈），且不影响点赞、关注等页面其他按钮震动。

## 2.0.3beta8

- **彻底消除底部模糊遮罩“上下分层/两个界面”割裂感，升级实时 GPU 渐进模糊（`DKInstagramVideoLayout.xm`）**：
  - 改为使用 QuartzCore `CAPortalLayer` 在 GPU 侧 120Hz 零拷贝实时镜像 `TTPlayerView` 近底栏画面（严格保持视频原生未裁切比例，告别静态封面与实时视频色差/错图）；
  - 跨越视频底边叠加系统原生渐进高斯模糊（`effectWithVariableBlurRadius:imageMask:` + 标准梯度 `UIVisualEffectView` 兜底），彻底融化视频底边与底栏遮罩之间的接缝；
  - 开启底部模糊遮罩时同步静默抖音原生截断在视频底边的 `AWEGradientView`，并将 `DKInsScrimOverlayView` 铺满整屏改为柔和连续过渡，同时横屏 16:9 视频保持原生 Instagram Reels 纯黑上下留白，完全消除明暗断层。
- **重塑 INS 底栏左右横拉交互与物理引擎，并根治底栏点击与交互概率卡顿掉帧（`DKDockMotion.h`、`DKInstagramDockView.m`、`DKInstagramDockHooks.xm`、`DKTabBarCollapse.xm`）**：
  - 移除会中断慢速微横拉的误退让逻辑，并修复横向拖拽释放时因纵向未提交被强制标记 `cancelReturn=YES` 砍掉 72% 横向速度的缺陷；
  - 无论微微左/右横拉还是大力左右横推，均实时输出体积守恒液态果冻水平延展、轻微纵向收窄、方向微倾角、选中透镜与图标惯性滞后以及 Q 弹惯性回弹；
  - 彻底根治底栏点击/拖动概率掉帧：将直接拖拽死区从 `0.8pt` 提升至 `2.8pt`（避开普通轻点手指微抖误唤 120Hz 物理循环打断 `_UILiquidLensView` 动画）、缓存原生底板与图标槽位跳过高频 DFS 遍历与同步两遍 `layoutIfNeeded`、原生栏就绪时跳过隐藏按钮的 5 次 CoreGraphics 图标重绘、复用预热触觉反馈引擎。
- **新增暗景/低光 HDR 高亮清晰白字与图标增强（`DKInstagramHDR.h`、`DKInstagramVideoLayout.xm`、`DKInstagramTopBar.xm`、`DKInstagramAuthorView.{h,m}`、`DKInstagramIconView.{h,m}`、`DKInstagramRightRail.xm`、`DKInteractionIconHooks.xm`）**：
  - O(1) 缓存估算当前视频画面亮度，在暗夜视频与横屏黑底场景自动启用 iOS 26 原生 `UIColor linearExposure` 与 `CALayer CADynamicRangeConstrainedHigh`（兼容 iOS 17–25 `wantsExtendedDynamicRangeContent`），让顶栏、右侧互动图标与计数、左下角作者名/音乐/文案在暗背景下通透锐利，亮景自动收敛避免过曝。
- **优化评论区/展开文案「大家都在搜」顶部位置，并新增右上角放大与关闭按钮独立关闭开关（`DKCommentHeaderClean.{h,xm}`、`DKInstagramAuthorHooks.xm`、`DKKeys.h`、`DKSettingsLayout.m`）**：
  - INS 半屏大圆角评论区与点开文案面板自动为顶部白条预留 `16pt` 呼吸区，同步顺滑下移「大家都在搜」与右上角按钮并微调内缩，消除与大倒角/白条的突兀碰撞及下方「评论 / AI 解析」挤压；
  - 在「界面精简 › 评论区精简 › 评论区元素」新增「隐藏评论区放大按钮」与「隐藏评论区关闭按钮」两个独立开关（即时生效，仅隐藏关闭按钮时放大按钮自动右移补齐边距，且下拉顶部白条仍可正常关闭评论区）。

## 2.0.3beta7

- **修复 INS 第六键（`=`）底部操作面板全部功能失效（`DKInstagramRuntimeBridge.m`、`DKInstagramRightRail.xm`、`DKFeedMenuNoPanel.xm`、`DKFeedMenuClean.xm`）**：
  - 修复原声音频头「去听音乐」因抖音 41.x 空桩 `enterMusicDetail:nil` 导致点击无反应的问题，改为优先命中真实 `AWEMusicCoverButton` / 音乐视图 / 音乐元素控制器及 `AWERouter` 音频路由；
  - 「拍同款」接入 `AWERouter` 原生同款拍摄路由并无缝回落真实音乐详情页；
  - 「合拍和拼接」「听抖音」「不感兴趣」「举报」与右侧转发按钮全部升级为**无痕原生面板业务 VM 分发**（临时放行「长按不弹出面板」并在精简过滤前捕获真实 `duet` / `bg_play` / `dislike` / `report` / `familiar_recommend` VM 静默执行，配合 `AWELongPressPanelManager` 零动画回调透传），彻底解决点击无反应；
  - 「播放与更多选项」改由原生 `[interactionVC showDislikeOnVideo]` 驱动并放行禁弹限制，确保任何设置下都能拉起完整原生菜单。
- **修复磨砂/浅色评论区 INS 展开文案头白字看不清，升级评论区大弧度倒角与下拉关闭小白条（`DKInstagramAuthorHooks.xm`、`DKInstagramCommentCaptionHeaderView.m`、`DKCommentGlass.xm`）**：
  - 评论区明暗判定改为优先采样原生评论文字真实墨色（不再被透明玻璃底色和系统深色 `windowScene` 误导），浅色/液态玻璃评论区下作者名、文案、`#话题`与发布日期全部以清晰深黑色呈现；
  - INS 风格半屏评论区升级为 Instagram 同款 `30pt` 连续大弧度顶部倒角（同步适配液态玻璃圆角），顶部居中新增可下拉拖动关闭评论区的小白条（联动原生关闭按钮无痕退场与复原）。
- **新增 iPad 底栏三项独立隐藏开关（`DKGlassPadElements.xm`、`DKSettingsLock.m`、`DKSettingsLayout.m`）**：
  - 在「界面精简 › iPad 底栏控制」新增「隐藏 iPad 自动连播按钮」「隐藏 iPad 弹幕开关按钮」「隐藏 iPad 倍速按钮」三个独立开关，兼容液态玻璃与原生 iPad 底栏，开关即时生效自动重排。
- **彻底根治点击暂停与继续播放时原生抖音暂停图标一闪而过（`DKInstagramPlayerControls.xm`）**：
  - 为 `AWEAwemePlayVideoPauseIcon` 加装模型层 `0×0` 零透明 `CALayer.mask`（免疫宿主 `removeAllAnimations`）并在暂停/恢复/显隐方法 `%orig` 前后双端锚定，消除暂停与取消暂停瞬间的原生白三角闪烁。
- **新增可选「底部模糊遮罩（不裁切视频）」与「底栏无底色（清透无灰底）」（`DKInstagramVideoLayout.xm`、`DKVideoGeometry.xm`、`DKVideoPageChrome.xm`、`DKInstagramDockView.{h,m}`、`DKInstagramDockHooks.xm`）**：
  - 在「Instagram风」新增「底部模糊遮罩（不裁切视频）」开关：开启后保持原生未裁切视频比例（不再拉长放大到底栏背后，无额外黑边），在底栏区域基于 Accelerate vImage 渲染与当前视频底缘自然衔接的柔和同色模糊遮罩；
  - 在「Instagram风 › 底部五栏导航」新增「底栏无底色（清透无灰底）」开关：可在现行 Instagram 灰黑底液态玻璃与 TikTok / SiriAI 同款无底色清透液态玻璃之间实时切换。

## 2.0.3beta6

- **视频右侧转发按钮完整接入抖音原生转发链路（`DKInstagramRuntimeBridge.m`）**：
  - 保留原生推荐入口与标签回调的同时，新增 `AWELongPressPanelBaseViewModel` 推荐/转发业务 VM 发现、`HTSServiceCenter` + 运行时推荐/转发服务动态发现（支持推荐与取消推荐），并在未暴露直调服务时无缝接入抖音原生转发/分享面板，彻底解决带转发数的视频提示「暂不支持原生推荐转发」的问题。
- **INS 底栏升级 iOS 26/27 原生 `_UILiquidLensView` 液态透镜点击交互与丝滑单调缩放物理（`DKInstagramDockView.m`、`DKInstagramDockHooks.xm`）**：
  - iOS 26+ INS 底栏内置真实系统 `UITabBar` + `_UITabBarPlatterView(UIGlassEffectStyleClear)` + `_UILiquidLensView`，点击和横滑切栏获得与 SiriAI / TikTok 完全一致的系统液态玻璃放大透镜交互动效，告别单调位移；
  - 根治 `0%→25%→50%` 微微上拉/下拉时的顶边反向跳动与突然变大感，引入端点微交互到宏缩放的 C1 平滑交接与图标 1:1 反向等比防压扁编排，最大化与最小化缩放全程单调如原生 iOS 动画。
- **单行文案内联 `...` 与 Instagram 统一展开文案 + 发布日期 + 原生评论区面板（`DKInstagramAuthorView.{h,m}`、`DKInstagramCommentCaptionHeaderView.{h,m}`、`DKInstagramAuthorHooks.xm`、`DKInstagramRuntimeBridge.{h,m}`）**：
  - 左下角视频文案改为严格单行展示，超长或含换行时行尾内联柔和浅色「`...`」，移除原独立「展开」行；
  - 点击文案自动缩小顶部视频并拉起抖音真实原生评论区，同时在评论列表顶部自然嵌入作者头像 + 昵称 + 关注按钮 + 完整多行文案（`#话题`区分色）+ 真实发布日期（如 `11月27日`）+ 分隔线，与下方真实评论及底部评论输入框统一滚动，关闭无痕清理（关闭评论的视频自动兜底暗色半屏浮层）。
- **彻底修复上下划视频整屏闪一下与打开/关闭评论区底栏闪一下（`DKInstagramDockHooks.xm`、`DKInstagramAuthorHooks.xm`、`DKInstagramVideoLayout.xm`、`DKInstagramRightRail.xm`）**：
  - INS 底栏为被抑制的原生抖音底栏按钮补齐 `DKAdjustFade` 0×0 零透明遮罩，评论面板在屏期间冻结非必要外观刷新且展开态不再重复重置弹簧，消除评论区开合时底栏闪烁；
  - 视频渐变遮罩、横屏模糊背景、右侧六键重排与左栈遮罩全部前移至 `setModel:` / `willDisplay` 之前同步就位，并缓存同屏作者区稳态底边基准，彻底消除上下切视频时的整体画面闪烁。
- **全量软件包名统一附带版本号（`Makefile`、`.github/scripts/verify-assets.sh`、`.github/scripts/release-notes.sh`）**：
  - 除三个 `.deb` 安装包外，独立动态库同步命名为 `Dye_2.0.3beta6.dylib`。

## 2.0.3beta5

- **彻底根治关闭评论区原生抖音与 INS 布局重叠一闪而过（`DKInstagramAuthorHooks.xm`）**：
  - 为原生左栈（`leftContainerView`）加装模型层 `0×0` 零透明 `CALayer.mask` + 合成层加法抑制双保险，即使抖音在评论区关闭转场截帧或清空动画时也严格 0% 可见，并挂载 `commentVCDidDismiss` / `hideLeftContainer:animated:` / `animateLeftBottomByXOffset:yOffset:alpha:` / `rebuildLeftContainer` / `viewDidAppear:` 全生命周期护航。
- **修复一键静音播放中残留、切视频复现及滑多个视频后自动解除静音（`DKPlayerMutePolicy.h`、`DKInstagramPlayerControls.xm`）**：
  - 静音按钮严格仅在真实暂停态随中央播放按钮显现，播放态及切换视频时绝不弹出或滞留画面；
  - 新增播放器静音写入全链路强制同步（覆盖 `AWEDPlayerViewController_Merge` 与 `AWEPlayVideoViewController` 的 `setMute:` / `setMuted:` / `setMuteWithInactiveAudio:` / `play` / `prepareForDisplay` / `playerDidReadyForDisplay:`），彻底拦截抖音跨视频静音重置，静音状态跨任意数量视频持久稳定。
- **支持原地取消关注 + 新增底部相关搜索栏开关（默认关闭）（`DKInstagramRuntimeBridge.m`、`DKInstagramAuthorHooks.xm`、`DKInstagramSettings.xm`、`DKSettingsLayout.m`）**：
  - 引入 `HTSServiceCenter` 协议服务查询 + 运行时关系服务与上下文类动态发现，点击已关注按钮可直接原地发起真实原生取消关注并即时回写状态，绝不跳转作者主页；
  - 在「Instagram风」设置中新增「显示底部相关搜索栏」开关（默认关闭，开启后恢复显示原生相关搜索栏，关闭时完全收拢且无残留空白）。
- **新增 Instagram 右侧第六键（`=`）、三段式悬浮操作面板与六键独立开关（`DKInstagramIconView.{h,m}`、`DKInstagramMoreSheetView.{h,m}`、`DKInstagramRightRail.xm`、`DKInstagramRuntimeBridge.m`）**：
  - 在收藏按钮下方新增 Instagram Reels 同款上长下短双白横杠「=」第六键，并将右侧六键（点赞 / 评论 / 转发 / 分享 / 收藏 / 更多）全部接入「Instagram风」设置页独立开关；
  - 点击第六键弹出 1:1 复刻 Instagram Reels 风格的三段分组悬浮圆角卡片面板（支持下拉手势回弹收起），内置真实音频头（去听音乐）、拍同款、合拍和拼接、听抖音、无水印保存视频、播放与更多原生选项、不感兴趣、举报（红字），全部接入真实原生交互。
- **消除底栏物理交互白线与全界面文字按钮闪烁，升级 Q 弹丝滑物理手感（`DKInstagramDockView.m`、`DKGlassTabBar.xm`、`DKInstagramAuthorHooks.xm`、`DKDockMotion.h`）**：
  - 彻底关闭 INS 底栏与原生液态玻璃底栏物理交互时的外圈白色描边细线；
  - 修复横滑倾斜 `tiltAngle` 导致 `capsuleFrameInSelf` 顶边跳动与作者卡每帧 `floor(y)` 重排引起的全屏文字按钮闪烁，全面改为纯 GPU 亚像素同帧平移；
  - 优化 `INS / TikTok / SiriAI` 三套物理引擎阻尼与弹性参数，让底栏与全界面交互更 Q 弹、流畅、一体。

## 2.0.3beta4

- **重塑底栏全轴物理引擎与 Q 弹液态交互手感（`DKDockMotion.h`、`DKGlassTabBar.xm`、`DKInstagramDockView.m`、`DKInstagramDockHooks.xm`）**：
  - 恢复并重新调校 `DKDockMotion` 的 Q 弹单峰回弹阻尼、C2 五次平滑交接曲线与连续速度保持（消除微微上提/下拉时的生硬顿挫），并为原生悬浮玻璃底栏回接 `DKTikTokEvaluateLiquidOptics` 实时液态光学与呼吸挤压形变；
  - INS 底栏在开启 TikTok 交互 / SiriAI 交互时接入真实 `DKTikTokDockShapeLiquid` / `DKSiriaiLiquidShape` 液态形变核并锚定原位（取代生硬线性 11pt 掉落），补齐 `readPresentedCapsuleWidth:center:` 呈现层平移读取、120Hz 帧间 `DKProgressOffsetRefreshDock` 节流与物理样式精准绑定。
- **彻底修复 INS 播放中误显暂停/静音按钮及暂停时双暂停图标叠显（`DKInstagramPlayerControls.xm`）**：
  - 直接 Hook `AWEAwemePlayVideoPauseIcon`（合成层加法透明抑制 `DYe.insPauseIconHold`，绝不破坏宿主 alpha 且支持无损还原）与 `AWEDPlayerViewController_Merge` 的显隐与单击暂停回调；
  - 改为严格同 cell 真实用户手动暂停态判定并校验视口可见性，彻底消除播放过程中误显暂停/静音按钮以及手动暂停时抖音原生图标与 INS 玻璃按钮同时出现的问题。
- **修复二级页面（私信聊天等）底部按钮误触隐藏底栏（`DKInstagramDockHooks.xm`、`DKTabBarCollapse.xm`、`DKInstagramTopBar.xm`）**：
  - 在 `AWENormalModeTabBar` 与 `AWEFeedTopBarContainer` 的 `hitTest:withEvent:` 入口增加自身及祖先链 `hidden` / `alpha` / `userInteractionEnabled` 守卫，彻底杜绝隐藏态底栏截获聊天输入栏或二级页底部点击。
- **修复二倍速文案叠字、评论区开合原生字一闪而过与进度条上下对称间距（`DKInstagramAuthorHooks.xm`、`DKProgressDockGeometry.h`、`DKFeedDockTextLayout.m`、`DKProgressOffset.xm`）**：
  - 原生左栈改用合成层加法透明抑制（`DYe.insAuthorLeftHold`）并拦截 `AWEElementStackView` 的 `setAlpha:` / `setHidden:`，将宿主淡入淡出精确镜像给 INS 作者卡，彻底消除二倍速叠字与评论区开合闪现原生昵称文案；
  - 统一降低进度条基准间距 `DKProgressDockGap` 至 `8.0pt`，新增左列与右列不对称高度补偿（修复右栏更低时左侧文案偏高 20pt vs 12pt 的问题），并使 INS 界面与原生界面（无论是否开启动态收缩）进度条上下保持完全一致的 `8.0pt` 对称间距且位置自然不偏高。
- **修复 INS 作者区关注按钮功能并新增「显示关注按钮」开关（`DKInstagramRuntimeBridge.m`、`DKInstagramAuthorView.{h,m}`、`DKInstagramSettings.xm`、`DKSettingsLayout.m`）**：
  - 修复合成点击手势 `locationInView:` 落在 `(0,0)` 误触发头像主页的问题，改用 `+` 图标中心锚点与纯关注选择器过滤，并接入 `AWERelationActionManager` / `AWEUserActionManager` 真实关注/取消关注接口，绝不跳转到作者主页；
  - 在「Instagram风 › 右侧五键与作者信息区」新增「显示关注按钮」独立开关（默认开启，即时生效）。
- **修复 INS 底部 Home 按钮接入原生双列图文首页（`DKInstagramRuntimeBridge.m`、`DKInstagramTopBar.xm`）**：
  - 打通抖音 41.x「推荐」XTab（`AWEHPXTabChannelViewController`）下的原生双列瀑布流（`AWEFeedNewDoubleColumnViewController` / `handleTabBarDidSingleClick`），点击 INS 底部 Home 按钮直接进入与原生抖音一致的双列图文界面，不再误报「当前账号未开放原生双列图文频道」，点击 Reels 即可平滑切回单列视频流。
- **更新作者信息卡片（`DKSettingsPopup.m`）**：更新为 `SOLHK`、`https://github.com/SOLHK/DYe` 与 Telegram 频道 `https://t.me/Naloiafeed`。

## 2.0.3beta3

- **INS 首页重构为原生双列图文/经验信息流（`DKInstagramRuntimeBridge.m`、`DKInstagramTopBar.xm`、`DKDoubleColumnImmersion.xm`）**：
  - 彻底废弃原 Home 映射至「关注」流的做法；按「经验/图文原生频道 → 原生双列广场 `homepage_square`（`AWEFeedNewDoubleColumnViewController` / `AWEDCFeedListViewController`）→ 原生双列精选（`AWENewMVChannelViewController`）」顺序接入真实原生双列控制器与数据源，账号未开放时诚实提示且绝不用关注流或单列视频冒充。
  - 重构 Instagram Home 顶栏：左侧 `+` 发布、中间互动式标题 + 下拉箭头（展开真实原生频道切换菜单）、右侧通知心形入口（镜像实时未读红点并自动避让调试扳手）。
  - Home 与 Reels 状态完全隔离：进入双列 Home 时暂停单列推荐视频避免后台双路发声，切换往返完整保留双列滚动偏移与 Reels 播放进度；双列瀑布流自动铺满顶栏与底栏。
- **全局上下文搜索路由器（`DKContextSearchPolicy.h`、`DKContextSearchRouter.{h,m}`）**：
  - 综合最上层可见控制器、有效子控制器、导航栈、业务类型、Modal 与转场状态识别真实页面上下文（双列 Home / Reels / 关注 / 消息 / 自己主页 / 他人主页 / 商品橱窗商城 / 其他页）。
  - 严格按「页面原生搜索入口（`AWEProfileNavSearchItemController` / `AWEIMMessageTabSearchComponent` / `AWEHPDiscoverFeedEntranceView` / `UISearchBar`）→ 业务模块搜索 selector → 全局搜索兜底」三级路由触发，零坐标模拟点击，内置防重入防抖与返回后滚动位置/底栏选中态无损恢复。
- **INS 中央玻璃播放按钮、独立静音按钮与统一播放器静音管理（`DKPlayerMutePolicy.h`、`DKInstagramPlayerControlsView.{h,m}`、`DKInstagramPlayerControls.xm`）**：
  - 新增居中 66pt 圆形半透明玻璃播放按钮与上方 40pt 独立圆形静音按钮（完全隔离点击区与动画、不修改系统音量、播放中不常驻遮挡、抑制原生暂停图标防叠显）。
  - 新增设置项「INS 中央玻璃播放按钮」「显示一键静音按钮（默认开）」「记忆静音状态（默认关）」，基于 ABI 校验的播放器实例静音/音量读写，区分会话静音、持久化记忆、作品/实例切换、直播隔离、广告/图文配乐/合集与后台恢复同步。
- **新增独立开关「左滑进入主页默认作品页」（默认关闭，`DKProfileSwipeWorksPolicy.h`、`DKProfileSwipeWorks.{h,m}`）**：
  - 精准识别视频页左滑进入他人主页的路由来源，在着陆默认分页阶段定位至作品页（`profileTabType == 0`），绝不影响点击头像/昵称/商品链接或手动打开商品橱窗购物。
- **全域双轴 Dock 物理引擎、三套风格独立调校、液态玻璃同步与手势仲裁升级（`DKDockMotion.h`、`DKDockMaterialGeometry.h`、`DKInstagramDockView.m`、`DKInstagramDockHooks.xm`、`DKGlassTabBar.xm`、`DKVideoStyleSurface.m`、`DKTabBarCollapse.xm`、`DKTabBarPagePan.m`、`DKProgressOffset.xm`、`DKRefreshRatePolicy.h`）**：
  - 将 `DKDockMotion` 升级为统一 X/Y 双轴连续物理核：C1 非线性橡皮筋、显式弹簧阻尼 `F = -k(x - x₀) - cv`、左右微拉与快速横推差异化惯性、左/右/中/四角连续受力形变与严格镜像对称、动画中断 2D 呈现层无瞬移接管（`DKDockReadPresentation2D`）、视觉与点击热区分离的双轴图标/选中胶囊滞后，60Hz/120Hz 释放轨迹零误差且单帧耗时 `~0.50 µs`。
  - 分别调校 `INS`（轻盈克制）、`TikTok`（灵敏跟手）、`SiriAI`（浮动呼吸）三套独立参数；修复 INS Dock `gPan` 挂载在 `UIWindow`、`DKGlassTabBarFeedMotionBusy` 漏判、原生覆盖层回调抢占、`CADisplayLink` 未释放、粉雾/选中胶囊离屏 `.mask`、Plus 键高光不跟随、边缘阴影未同步形变矩阵、非 `UIControl` 进度条手势冲突、好友页横向唤醒被整屏排除及 `DKInsDock`/`DKInsTopBar` 刷新率分类漏配问题。

## 2.0.3beta2

- **修复 Instagram风 顶部叠字、作者卡消失与 Reels/Home 路由映射错误**：
  - **消除顶栏叠字（`DKInstagramTopBar.xm`、`DKTopBarMotionController.m`）**：对原生 `AWEFeedMultiTabSegmentedControl` 施加三重屏蔽（0 透明度 `CALayer.mask` + 独立透明度通道 + 触摸穿透），并拦截 `setAlpha:` 与 `AWEFeedContainerViewController` 的 `hpSetSegmentControlAlpha:fromClass:selector:`，彻底杜绝原生「关注 商城 热点 推荐」与下划线叠在「Reels 好友」背后。
  - **修复左下角作者信息区不显示（`DKInstagramAuthorHooks.xm`、`DKInstagramRuntimeBridge.m`）**：将左栈隐藏判定由误读被自身置零的原始 `leftStack.alpha` 修正为 `DKAdjustLayoutAlpha(leftStack)`，新增作者昵称原生标签兜底读取，并注册至动态 Dock 同步观察者，确保作者头像、昵称、关注按钮、音乐与两行可展开文案稳定显示并随动态 Dock 同步跟帧。
  - **修正 Reels / Home / 底部五栏真实路由映射（`DKInstagramRuntimeBridge.m`、`DKInstagramTopBar.xm`、`DKInstagramDockHooks.xm`）**：明确将 Instagram 第二按钮 `Reels` 与顶部 `Reels` 严格映射至抖音单列「推荐」视频流（兼容抖音 41.x `homepage_hot_container` 与 `homepage_hot` 频道 ID，移除会导致翻成双列瀑布流的 `handleTabBarDidSingleClick` 调用），打开抖音停在推荐流时默认高亮底部第二个按钮 `Reels`；第一按钮 `Home` 映射至「关注」流并在顶栏显示频道标题「关注」；顶部「好友」切至 `homepage_familiar` 并保持底部第二按钮 `Reels` 选中。
- **升级 Instagram风 底栏为真 iOS 26 液态玻璃（`DKInstagramDockView.m`、`DKInstagramIconView.m`、`DKInstagramDockHooks.xm`）**：
  - 改为原生 iOS 26 `UIGlassEffect(UIGlassEffectStyleClear)` + `UICornerConfiguration.capsuleConfiguration`，深色视频流使用通透轻烟黑染色（`alpha 0.22`，不死黑、保留真实液态折射镜面边），浅色页面（消息/浅色主页）自动切换浅色液态玻璃与深墨色图标，并接入动态 Dock 几何同步与紧凑态触摸转发。
- **彻底修复刷视频刷到直播预览卡片残留微抖（`DKVideoPageChrome.xm`）**：
  - 移除会与 IESLive 约束重排互搏的 `kDKLiveSettledBottomKey` / `DKLiveControlChromeIdentityBottom` 动态反馈闭环、`IESLiveStackView` 拦截钩子以及 `layoutSubviews` 前置变换写入，回归 DYKiller 零抖动基线——仅在布局后以关闭隐式动画的恒定 `-lift` 平移 `controlContainer` 与暗水印。
- **彻底修复刷视频与图文作品文案抖动（`DKProgressOffset.xm`、`DKVideoFeedTable.xm`）**：
  - 移除未预热页滑入时先按保守外框多抬 14–28pt、停滑后再骤降回精确字形的保守回退路径，改为入屏首帧直接走精确字形测量；在 `willDisplay` / `viewWillAppear:` 后同步对齐动态 Dock 轨道与文案，并在首帧主动扫描已挂载的 `AWEStoryProgressContainerView`（图文进度条）与 `AWEDPlayerProgressContainerView`（视频进度条），配合栈高变更/复用页同步刷新与 `@3x` 像素死区（`0.35pt`），消除滑动切换与停滑落定时的文案跳动。

## 2.0.3beta1

- **Instagram Reels 风格深度重构与全按钮真实原生功能接入（`外观定制 › 界面风格 › Instagram风`，共 9 项独立子开关，无需重启实时生效与无损还原）**：
  - **顶部导航（`+ / Reels / 好友`）**：强制 LTR 严格按屏幕中心居中排版（左侧 `+` 不偏移中心），`Reels` 默认白粗选中、`好友` 半透明灰白；`+` 复用真实原生发布入口，`Reels` 真实切回推荐视频流（再次轻点触发刷新/回顶），`好友` 真实切换至原生朋友视频流（`AFDContainerViewController`）并同步顶部导航状态。
  - **方向识别顶部导航显隐状态机（`DKFeedHorizontalWake.h`、`DKInstagramTopBar.xm`）**：接入 `AWEFeedTableViewController` 真实滚动生命周期，严格区分手指运动方向与 `contentOffset.y` 滚动方向——手指上滑/内容上移平滑上移淡出无占位留白，手指下滑/内容下移自然滑入恢复；覆盖初次进入默认显示、顶部安全边界（`<= 8pt`）强制显示、微动防抖阈值、速度自适应弹簧频率、停滑保态与连续快速切视频防闪烁，零定时器，并与视频分页、TikTok/SiriAI 动态底栏及左右横拉唤醒零冲突。
  - **视频全屏与横屏模糊环境背景（`DKInstagramVideoLayout.xm`、`DKVideoGeometry.xm`、`DKPlaybackClean.xm`）**：消除顶部/底部大面积留白，竖屏无黑边满屏铺满，横屏保持原比例前景不拉伸并复位 `-31pt` 偏移同时叠加真实封面驱动的模糊背景填充，自动隐藏「全屏观看」入口，顶部与底部叠加透明至深色可读性渐变。
  - **右侧五键互动栏与真实 Repost 转发（`DKInstagramRightRail.xm`、`DKInteractionIconHooks.xm`、`DKInstagramIconView.m`）**：按 Instagram 顺序排列为 `点赞 → 评论 → 转发 → 分享 → 收藏`，全部白色线框图标与等宽防抖数字格式（`196` / `2,555` / `1.2万` / `18.7万`）；新增的 `Repost` 真实复用抖音原生「推荐给朋友」入口（`AFDRecommendToFriendEntranceLabel` / `AFDFriendRecommendTagView`），绝不拿分享面板冒充，也不伪造假状态；关闭后瞬时复原抖音原生顺序。
  - **左下角作者信息区（`DKInstagramAuthorView.m`、`DKInstagramAuthorHooks.xm`）**：第一行真实圆形作者头像 + 作者名 + 真实关注/取消关注按钮（调用原生关注链路与取消关注回调并实时同步状态）；第二行音乐音符 + 当前视频真实音乐名称（点击跳转真实音乐详情页）；第三行最多两行折叠描述（支持展开/收起并在切换视频时自动复位折叠）。
  - **底部五栏深色磨砂玻璃 Dock（`DKInstagramDockView.m`、`DKInstagramDockHooks.xm`、`DKTabBarCollapse.xm`）**：严格 LTR 均匀分布纯白色线性图标（无中文标签、无红色高亮、灰色半透明滑动胶囊），依次为 `Home`（真实关注/首页流）、`Reels`（默认选中、真实推荐流）、`Direct`（真实消息页并镜像实时未读红点/数字角标）、`Search`（真实原生搜索页）、`Profile`（真实个人主页）；完整兼容 TikTok / SiriAI 动态收缩、SiriAI 短线点按展开与左右横拉/微横拉唤醒。
  - **独立性与兼容性保障**：完全保留右上角黑色扳手日志抓取工具（`DKDebugInspector`），零修改、零耦合；关闭「Instagram风」后实时彻底拆除所有覆盖层并无损恢复原生界面、悬浮玻璃底栏、原画质、智能纯净与全局 120Hz。
  - **自动化回归测试**：扩充 C11 滚动方向状态机（全部 10 项边界用例）与数字格式测试，新增 iOS 26 UIKit 模拟器布局与视觉截图测试 `tests/run-instagram-reels-tests.sh`。

## 2.0.2beta23

- **新增「Instagram风」刷视频界面风格（`外观定制 › 界面风格 › Instagram风`）**：
  - 支持在「原生」与「Instagram风」间一键切换，且 6 项子功能均支持单独开启/关闭，切回「原生」立即无损还原。
  - **Instagram Reels 无框顶栏与左上角发抖音入口**：去除顶栏液态玻璃胶囊、圆钮、选中块与底部下划线，改为无框居中加粗频道排版（当前频道高亮纯白加粗，相邻频道柔和半透明）；将发抖音（拍摄）按钮从底部 Dock 栏移至首页左上角简洁「+」按钮，并默认隐藏右上角搜索入口。
  - **顶栏智能滑隐与横拉唤醒**：视频流上滑切换下一个视频时平滑隐藏顶栏「+」与频道文字；下滑回上一个视频，或在当前视频左右横拉 / 左右微横拉时自动平滑显示顶栏，并同步将最小化的 TikTok / SiriAI 底栏展开至最大化。
  - **1:1 Instagram Reels 右侧互动按钮**：点赞（白线框爱心 → `#FF3040` 红心弹跳填充）、评论（右下尾空心圆形气泡）、收藏（竖向书签线框 → 纯白实心弹跳）、分享（平顶对角折痕空心纸飞机）及紧凑清晰的白色数字排版，并可选精简右侧作者头像与音乐唱片。
- **新增 TikTok 与 SiriAI 交互左右横拉 / 左右微横拉展开动画（`DKFeedHorizontalWake.h`、`DKTabBarCollapse.xm`）**：
  - 底栏与顶栏的 TikTok 交互、SiriAI 交互在最小化状态下，均支持在当前视频左右横拉或左右微横拉跟手平滑展开至最大化，保持与 Instagram风 一致的丝滑唤醒体验，且不干扰上下刷视频与已最大化态。

## 2.0.2beta22

- 同步 DYKiller `0.7.4` 的四项修复。评论大图保持整窗布局，避免原生重设导致分页回卷。
- 修复作品详情页私信快捷回复栏的隐藏，以及评论展开和视频全屏时的底栏底色同步。
- 作品详情列表在全屏模式下按整页高度分页，原生特殊行继续使用宿主尺寸。

## 2.0.2beta21

- **修复 ProMotion 真机「全局 120Hz」未突破 60Hz 门限的问题（`DKRefreshRateCoordinator.m`）**：
  - 针对抖音宿主磁盘 `Info.plist` 未声明 `CADisableMinimumFrameDurationOnPhone` 时 QuartzCore 在 iPhone 上将 `CADisplayLink` / `CAAnimation` 硬限在 60Hz 的根因，新增经 ABI 校验的 QuartzCore `highFrameRateReason` 协调（写入 UIKit ProMotion reason `0x0010002B` 并在关闭时精确恢复宿主原值）、iOS 18+ `UIUpdateLink` 前台更新周期协同、`NSBundle.mainBundle.infoDictionary` 不可变浅拷贝作用域补齐及启动期早期放行时序修复（60Hz 设备首次对账立即清零，不伪装能力）；诊断导出新增 `highFrameRateReason`、`UIUpdateLink` 及宿主 `AWEProMotionFPSBooster` 选择器采样，便于真机直接复核。
- **修复 TikTok 动态底栏从最大化向最小化中段收起时的卡顿感（`DKSiriaiDockMotion.h`、`DKDockMotion.h`、`DKGlassTabBar.xm`）**：
  - 平滑中段宽/高/纵向收束与早期弹性鼓胀曲线，消除中段（25% 行程处）底栏顶边向上倒冲 1.9pt 后再骤降的视觉顿挫，同时放宽 `shellY` 移交窗口、保留中段松手速度连续性并收紧逐帧阴影/描边无效重绘阈值。
- **新增顶栏三体对称 TikTok / SiriAI 动态交互（`DKTopBarMotion.h`、`DKTopBarMotionController.m`、`DKTopBarGlass.xm`、`DKTabBarCollapse.xm`）**：
  - 在「液态玻璃 (iOS26+) › 顶栏」新增「动态收缩顶栏」（关闭 / 跟随底栏 / tiktok交互 / Siriai交互）与「收缩后隐藏顶栏短线」，支持跟随底栏同步，也可与底栏任意独立混搭（如顶栏 Siriai交互 + 底栏 tiktok交互，或关闭底栏单独开启顶栏动态收缩）。
  - 专为顶栏「左圆钮 + 中间频道胶囊 + 右圆钮」三体对称结构设计的独立物理引擎：全程保持严格水平镜像对称、1:1 正圆、零频道文字压扁与零圆钮-胶囊碰撞；TikTok 档紧凑上贴安全区且全程可点击，SiriAI 档两侧圆钮先沿镜像弧线向心融隐、中间胶囊收敛为顶部通透细条（支持点按/下拉恢复与自动隐藏），兼容下拉刷新提示、频道横向滚动、长按拖选与智能纯净。

## 2.0.2beta20

- TikTok 与 SiriAI 动态 Dock 在快速拖动期间按目标速度前馈参与制动包络，区分正常高速连续拖动、稀疏触控包与异常大跨度输入，并消除直接拖底栏与视频流拖动的速度重复滤波。
- 持指态方向编排改为由实际消耗的反向位移连续推进，修复反向轻拉后停指时胶囊主体继续自行展开一段的问题；保留松手弹性与两种模式的展开/收缩差异。
- 区分「物理继续积分」「本帧可见变化」「延后布局维护」三类状态：端点上不可见的方向混合不再触发整套姿态提交，可见主体落定后立即解除布局延后并正确处理显示时钟暂停/恢复时间戳；音频可视化轮廓在同一事务内消费同帧 Dock 姿态。
- 降低新作品进入视口时的布局峰值：复用主线程 TextKit 对象并加入有界标签缓存，按变化栈局部失效；空闲时预热相邻离屏作品页，未预热新页在滑动期间采用基于本页布局框的保守定位并在停稳后升级精确字形测量。
- 新增独立开关「全局 120Hz（强制高刷）」（功能增强 › 显示与流畅度，默认关闭，不依赖悬浮玻璃底栏，纳入搜索、备份、恢复、撤销与重置）：在支持高刷的设备前台统一协调 `CADisplayLink`、`CALayer` 动画、主包 `CADisableMinimumFrameDurationOnPhone` 作用域读取、经 ABI 校验的宿主降帧入口以及 DYe 自有动画；60Hz 设备自动锁止；关闭后恢复宿主最新意图并保留 DYe 原有高刷策略；音视频解码、播放帧率、倍速、画质仲裁、录屏与推流编码均保持排除。另附离线预签名脚本 `tools/patch-promotion-plist.sh`（用于签名 IPA 前可选静态写入宿主 `Info.plist`），详细运行与分口径实测指标写入调试导出。

## 2.0.2beta19

- 顶部频道点按直接跟随抖音选中的频道。横向翻页仍跟随原生选中线，按住已选频道可拖选。顶部栏布局按 UIKit 的布局周期更新。
- TikTok 和 SiriAI 底栏按实际触点合并轻点与系统切页回调。轻点期间正在进行的回弹继续运行，点按展开时将重复测量合并到落定后，进度条和文案跟随同一条底栏边缘。
- 快速上下翻页和反向滑动按触摸采样时间驱动。显示回调迟到时限制单帧补算，进度条合并同帧布局刷新，翻页期间暂停写入本机间距设置。
- 修复保存视频报 `resolution_regression`。原画不可用时，按画质顺序验证每个原生文件的分辨率、编码、音视频轨和完整性，成功后显示实际保存尺寸。

## 2.0.2beta18

- TikTok 与 SiriAI 在首次布局时准备暂停的显示时钟和隐藏的高光轮廓。轻拖视频表面时，玻璃随手指先产生小幅形变；原生滚动识别后沿用同一次接触的起点、速度和弹簧。
- 小幅上提、下拉和反向现在按触点的位移与速度受力。拖动画面时记录数值，逐行格式化诊断移至导出时执行。
- 视频进度条按原生播放器最终画出的轨道边缘对齐。文字间距按正文及「展开」的实际字形计算，轻量模式隐藏的音乐按钮不再撑大空白。展开、收起和中途拖动共用 12 pt 的默认上下净空。

## 2.0.2beta17

- TikTok、SiriAI 按触摸时间和屏幕刷新时间对齐拖动轨迹。中途反向时保留已经走过的行程，连续上滑再下拉时，胶囊、图标和文字可以从当前位置接回。
- 图文页在切换分段时，从同一作品仍然可见的分段读取实际轨道。最后一行正文和「展开」保留与轨道之间的 12 pt 默认间距。翻页时，相邻两页在同一帧共享底栏轮廓测量。
- 智能播放新增「自动应用保存的倍速」，升级后默认跟随抖音。已保存的首选和倍速记忆保留。开启自动应用后会核对当前作品及播放器，快捷菜单也可以单独设置当前视频的倍速。

## 2.0.2beta16

- 调整 TikTok 与 SiriAI 的拖动行程和反向制动。快速滑动被拆成多次触摸回调时，两套 Dock 仍沿连续轨迹变化。SiriAI 的短线白色随线条厚度退去，重新展开时玻璃与图标逐步接回。
- 翻页时，进入屏幕的作品按自己的进度轨定位作者、文案、右侧按钮和相关栏。顶部频道、搜索与 Dock 同帧轻微跟随，落定后回到原位。沉浸切换时，由所在容器带动这些控件一起淡入淡出。
- 轻量模式在视频正式切换前应用新作品的净化规则，并在旧作品离场期间保留隐藏效果。复用标签和异步填入的推荐文案也会重新识别。

## 2.0.2beta15

- TikTok 和 SiriAI 在快速翻页收到跨度很大的手势采样时，用同一个显示时钟补齐可见过渡。常规连续拖动沿用直接跟随，玻璃高光变化时只更新相关图层。
- SiriAI 图文页按当前作品的实际分段线计算作者、正文与 Dock 的间距，保留原生分段触摸区域。默认偏移下，文字下沿至分段线、分段线至 Dock 各留 12pt。
- 翻页时合并元素栈的布局工作。原始字号无需重测文字底边，重复的标签行布局复用排版结果，同一轮净化布局复用该播放页的场景判定。

## 2.0.2beta14

- TikTok 和 SiriAI Dock 从真实触点接收手势。按触点距左右边缘的距离分配形变、高光与图标跟随，松手后从当前位移和速度进入回弹。SiriAI 沿用独立的短线与呼吸过渡。
- 智能纯净在换片、返回播放页和播放器重建后重新核对当前视频。已挂载的相邻预加载页面不能取得当前作品的计时器。
- 轻量和沉浸的配置写入后刷新现有视图。新挂载的导航、进度条和底栏在布局时复核当前模式；复用后的标签和地点行重新识别业务用途。

## 2.0.2beta13

- 轻量和沉浸模式收起作品上的精选推荐、推荐人数和地点榜单标签。原生模式继续使用宿主界面和用户的独立设置。
- 沉浸模式在当前视频稳定播放且连续 2.5 秒无操作后收起播放界面。触屏、暂停和切换作品会恢复操作控件。
- 调整 TikTok 与 SiriAI 的微幅拖动、反向跟随和松手回弹。恢复底栏选中图标与文字配色，以及独立的进度条小白点开关。

## 2.0.2beta12

### TikTok & SiriAI 动态 Dock 画面抖动专项修复与交互性能重构

- **根治清透液态玻璃拖动黑闪与离屏遮罩开销（`DKGlassTabBar.xm`）**：
  - 实机录屏与 `view-tree.txt` 实证定位：在 iOS 26/27 `UIGlassEffect`（`CABackdropLayer` / `CASDFLayer`）祖先层 `gBar.layer` / `gPlusKey.layer` 上写入 `shadowOpacity` / `shadowPath` 会破坏清透液态玻璃背景采样，导致拖动/回弹期间整块胶囊闪黑；同时带 `.mask` 的 `CAGradientLayer` 会在 `platter.layer` 内触发逐帧离屏遮罩合成。
  - 修复：液态玻璃档严禁在 `gBar.layer` / `gPlusKey.layer` 上设置任何阴影（仅在柔性粉雾档安全调制既有 `DKVideoMatteBackdropLayer` 阴影）；将带 `.mask` 的渐变描边替换为无遮罩纯双弧 `CAShapeLayer`（`fillColor = NULL`，零离屏合成、零 `CGColor` 数组重建，每帧仅更新 2 个 GPU 浮点 `opacity`，静息 `hidden = YES`）。
- **彻底消除 TikTok 宏/微通道纵向反向打架与松手 5pt 骤降（`DKTikTokDockLiquid.h` / `DKGlassTabBar.xm`）**：
  - 真机 `probe/tabbar.txt` 实证定位：`2.0.2beta11` 中微上提通道（`-5.4pt`）在宏收缩至 100% 时仍未退出，导致 `dockTop` 在 `75%→100%` 倒涨 `-1.50pt`（`877.93 → 876.44`），松手后又骤降 `+5.16pt` 至 `881.60pt` 并连带整套视频 HUD 剧烈上下抖动。
  - 修复：引入过零严格 C1 连续的 `DKTikTokMicroTargetForDrag` 宏/微交接模型，起手微幅区保持完整细腻上提悬浮/下拉压缩反馈，进入宏展开/收缩行程（`travel ∈ [0.04, 0.36]`，耦合实时跟手目标）平滑移交控制权至宏曲线，确保 `0%→100%` 与 `100%→0%` 全程单调推进、零折返、零松手骤降。
- **彻底根治 120Hz 进度条布局风暴、1pt 阶梯跳动与 0.50pt 像素量化反馈环（`DKProgressOffset.xm` / `DKGlassTabBar.h`）**：
  - 真机 `probe/tabbar.txt` 实证定位：TikTok 与 SiriAI 滑动期间，每帧调用 `[state reapplyCurrentStateAppearance]` 既导致抖音对 `slider.frame` 执行整数像素取整（引发 1pt 阶梯跳动与 `0.50pt` 原生底边回流震荡），又触发 `AWEPlayInteractionViewController viewDidLayoutSubviews` 级联将 `needsTextMeasurement` 置脏，在 120Hz 主线程反复执行全树 `NSLayoutManager` 文本测量。
  - 修复：按稳定 `(container, itemID, rootBounds, containerBottom)` 单次锚定 `record.nativeTrackBottom`，阻断像素取整反馈循环；在 `DKGlassTabBarFeedMotionBusy()` 期间通过 `DKAdjustSetDockTranslation(container, ...)` 纯 GPU 浮点平移进度条容器（与 Dock、左右/底部文案在同一 `CATransaction` 原子提交，零 `reapplyCurrentStateAppearance`、零 `viewDidLayoutSubviews` 布局重算、零 1pt 阶梯跳动），落定或进度拖动接管时一次性回写原生 `slider.frame` 并执行延后文本测量。
- **消除 SiriAI & TikTok 方向编排颤动、27 倍矩阵求逆震颤、ProMotion 帧时间毛刺与静息亚像素残留（`DKSiriaiDockMotion.h` / `DKGlassTabBar.xm`）**：
  - 新增 `DKFeedResolveExpandingIntent` 方向编排迟滞带（`±0.018`），防止拇指停顿或微小颤动触发 `expandBlend` 0↔1 反复翻转（彻底消除 SiriAI 中段 `±10pt` 宽度震颤与 TikTok 宽度微抖）。
  - 新增 `DKFeedSanitizeFrameDelta` 单调归一化 ProMotion（60/80/120Hz）与软暂停唤醒的帧时间间隔，并按 `UIScreen.mainScreen.maximumFramesPerSecond` 自适应配置 `preferredFrameRateRange`（不假设设备恒为 120Hz）。
  - SiriAI `gSiriaiMinimumFill` 改为基于静止胶囊锚点解析计算本地圆心与逆缩放，彻底消除对 `0.037` 极小矩阵做 `[gBar convertPoint:fromView:]` 求逆产生的 27 倍子像素震颤；`DKGlassManagedTabBar.layoutSubviews` 在动效期间仅轻量复核按钮子层变换，不再越过 `CADisplayLink` 重复刷帧；`DKGlassFinishFeedMotion` 启用精确等值落位（`exact = YES`），彻底消除静息态 `1.0000388 / -0.00288pt` 非单位矩阵残留。
- **回归测试与兼容**：
  - 在 `tests/dock_refinement_test.c` 新增 TikTok 0%→100%/100%→0% 单调无折返、SiriAI/TikTok 微颤方向迟滞、过零 C1 连续性与 ProMotion 混频/掉帧/时间戳回退归一化 C11 回归测试。
  - 在 `tests/playback_glass_test.m` 新增 `runDynamicDockAntiJitterTests`，在 iOS 26 模拟器中复现整数像素取整与 120Hz 滑动，验证 60 帧拖动期零 `reapplyCurrentStateAppearance`、连续亚像素 12pt 间距及落定后 20 轮重复布局零 `0.50pt` 反馈震荡。
  - 完整保留既有 Dock 高度、12pt 间距、图标、选中胶囊、4 档玻璃/粉雾材质、SiriAI / TikTok 独立风格与全部 beta11 功能；更新版本号为 `2.0.2beta12`。

验证边界：本版本所有修复均基于用户提交的 `2.0.2beta11` 真机录屏与真机调试导出（`probe/tabbar.txt`、`page/view-tree.txt`、`page/layers.json`）定位根因，并通过 GitHub Actions 执行 C11 物理/抗抖动回归、macOS Foundation 测试、iOS 26 模拟器 UIKit 抗抖动测试及三方案（rootful / rootless / roothide）打包；真机 120Hz ProMotion 实际帧时、视频播放同屏合成连续性与 Instruments Core Animation 指标仍需安装 `2.0.2beta12` 后在真机验证。

## 2.0.2beta11

### TikTok 动态 Dock 液态交互高级质感专项升级

- **微幅手势连续响应与非对称物理映射（`DKTikTokDockLiquid.h`）**：
  - 新增纯 C11 帧率无关的真实手指位移追踪器（`DKTikTokMicroTracker`，`±42pt` 区间 1:1 跟随、大行程限幅杜绝换向历史债）与过零 C1 连续非对称映射（`DKTikTokMicroResponseFromPull`），彻底消除原平滑步进与二次越界曲线在 2–10pt 低幅拖动时的零斜率静滞感。
  - **微幅上提**：起手即刻响应轻盈悬浮上移（`-0.32pt` 起、非线性饱和至 `-5.4pt`）、轻微纵向拉伸（`+3.6%`）与体积联动横向微敛（`-1.8%`）、顶部玻璃边缘高光优先亮起、单层悬浮阴影自然发散拉开。
  - **微幅下拉**：独立非对称物理响应沉稳下沉缓冲（`+0.30pt` 起、非线性饱和至 `+2.72pt`，严守安全区 `bottomLimit`）、明显纵向柔性压缩（`-4.4%`）与横向柔展（`+2.5%`）、底部压缩边缘折光亮起、阴影收紧贴地。
- **液态玻璃动态边缘高光与单层悬浮阴影（`DKGlassTabBar.xm`）**：
  - 在 `gPlatter.layer` 与 `gPlusKey.layer` 局部坐标系中按需挂载轻量纯 `CAGradientLayer` + `CAShapeLayer` 描边高光层（无白色填充、静息透明度精确为 `0.0`），高光随 Dock 自身形变 1:1 GPU 同步移动且永不固定屏幕坐标、不发白、不反复创建 `UIVisualEffectView`。
  - 液态玻璃档静息 `shadowOpacity = 0.0` 杜绝双重阴影，拖动期使用显式 `shadowPath` 单层柔和调制悬浮/贴地阴影；柔性粉雾档直接调制既有 `DKVideoMatteBackdropLayer` 自身阴影；`Reduce Motion` 自动归零静态。
- **直接纵向微拖 Dock 与图标/胶囊/圆键联动**：
  - 新增挂在 `gDouyinBar` 的轻量纵向直接拖动手势（`DKGlassDirectDockPanTarget` + `DKTikTokDirectPanShouldEngage`），直接上提/下拉 TikTok Dock 本体即可触发连续液态响应，同时严格门控横纵比以完整保留 iOS 26 原生横向选中胶囊拖选与快速轻点，并与视频流/根页手势互斥。
  - `DKGlassApplyFeedItemsExplicit` 为单图标与图标+文字模式统一接入克制同步微跟随（`±1.15pt`）与 1:1 等比微呼吸，消除图标独立漂移、模糊或与标题重叠；选中胶囊随 `gPlatter` 零延迟同步形变；拍摄圆键严格 1:1 正圆底齐无偏位。
- **三档速度松手惯性、方向编排与零二次弹跳回弹**：
  - 新增 `DKTikTokMicroSpringStep`（双向单次微过冲临界阻尼拦截）、`DKTikTokApplyMicroReleaseImpulse`、`DKTikTokApplyReleaseImpulse` 与 `DKTikTokDirectionBlendStep`：低速松手柔和收束，中速松手携带自然惯性，高速快拨按速度合理提交并以单次克制微过冲稳健落位（30/60/120Hz 一致，零橡皮筋弹跳），展开与收起形成独立方向编排并在静息端点精确重合。
- **回归与兼容**：
  - 在 `tests/dock_refinement_test.c` 新增覆盖验收场景 A–J 的 C11 回归测试（静息微幅上提/下拉、连续过零反拖、三档速度 60/120Hz 回弹、直接拖动纵横门控、5 组尺寸基线居中/圆键底齐/图文防重叠、Reduce Motion 及 SiriAI 零回归验证）。
  - 完整保留既有 SiriAI 交互、4 档玻璃/粉雾材质、选中态液态过渡、12 pt 进度条间距、智能纯净模式 v2 及全部独立 DYe 设置；更新版本号为 `2.0.2beta11`。

验证边界：C11 物理/几何与场景 A–J 回归测试、macOS Foundation 测试、iOS 26 模拟器 UIKit 回归及三方案（rootful / rootless / roothide）打包均以本次提交的 GitHub Actions 为准；真机 120Hz ProMotion 实际手感、液态玻璃光学折射观感及直接轻拖与横向滑选协同仍需安装后真机实测确认。

## 2.0.2beta10

### 智能纯净模式重构与升级

- **Schema v2 预设与自定义彻底隔离**：迁移旧版 `DYKillerSmartClean.visibility.* / opacity.*` 键到独立自定义区（幂等保留全部 Show / Hide / Inherit 与透明度数值）；切换「原生 / 轻量 / 沉浸」预设不再读取或被自定义区静默抵消，四种模式形成明确可感知的递进层级。
- **模式选择与总开关状态联动**：选择「轻量 / 沉浸 / 自定义」时自动开启总开关并记录上次有效模式；关闭总开关时明确显示「未启用（上次：…）」，再次开启若处于原生模式自动恢复上次模式；保留所有 DYe 独立设置。
- **打通动态目录身份与外部平台导流精简**：根据抖音 `41.2.0` 真机调试导出（`probe/tabbar.txt` 与 `page/view-tree.json`）实证确认「优酷 | 点击观看完整版」结构化身份为 `AWEPlayInteractionAnchorElement` / `AWEFeedTemplateAnchorViewV2` / `templateAnchorInfo.name = "microapp_anchor"`；新增用户可控语义类 `feed.external-diversion`（外部平台与小程序导流，涵盖 `microapp_anchor`、`openplatform_anchor:*`、`music_star`、`game_microgame`、`game_pad`、`kesong_point` 等，不伪称为商业广告），并与 `feed.promotion`、`feed.related-search`、`feed.collection` 统一衔接动态目录；未知锚点默认保留，严禁按显示文本硬编码匹配。
- **状态感知沉浸与双路径即时召回**：引入按 `(window, controller, workID, configVersion)` 隔离的播放页交互状态协调器（正常观看 / 用户交互 / 弹层覆盖 / 进度拖动 / 暂停与阅读文案 / 临时召回 / 离开页面 / 应用非活跃）。沉浸模式在轻量基础层之上，仅于已验证视频场景安全观看 2.5 秒后自动收起核心层（昵称、文案、四大互动、搜索入口），图文场景保持保守静态；任何交互、暂停、弹窗、拖动或切作品均立即取消延迟任务并恢复核心层，且严禁操控播放器或读写动态 Dock。提供不依赖 Dock 可见性的右上安全区低干扰「显示界面」小浮标与作品长按菜单「暂时显示界面 / 返回沉浸」双路径召回，召回仅恢复核心层、轻量基础层保持精简。
- **真实布局占位收拢、多 Owner 透明合成与真实生效反馈**：独立辅助行（推广、外部导流、相关搜索、发布时间等）由 SmartClean 隐藏时经 `DKElementRowHiding` 与 `DKAdjustSetSmartCollapsed` 真实收拢占位，混合父行绝不误删，短暂淡出与召回保持基准布局不抖动；全部适配器升级为多 Owner `DKAdjustPresentationAlphaForOwner` 并补齐 `DKInteractionAppearance` 缺失的 SmartClean 刷新注册及冷启动「取消静音」保护；设置页与 `DKTabBarProbe` 明确拆分「当前页面实际结果（含本次新增隐藏 / 原已隐藏 / 交互暂缓 / 未适配）」与「规则策略预览」。

### TikTok / SiriAI 动态 Dock 细节打磨

- **SiriAI 短线呼吸中断连续接管**：打断短线呼吸时读取 `presentationLayer.opacity` 锁定当前亮度并在原 `advance:` 循环内平滑衰减归位（淡出路径保持中断比例单调淡出至 0），消除移除 `CABasicAnimation` 瞬间的亮跳或永久偏暗。
- **跟手静止软暂停**：手指按住不动且跟手弹簧/材质已收敛时仅暂停 `CADisplayLink` 并清零帧时间戳，绝不调用 `DKGlassFinishFeedMotion` 破坏跟手会话与锚点，移动、反向或松手时瞬时唤醒且不产生超大 `dt`。
- **SiriAI 端点切线一阶连续**：在 `DKSiriaiLiquidShape` 与 `DKSiriaiLiquidApplyRebound` 中对齐 `p = 0` 与 `p = 1` 处宽、高、纵向位置与圆键尺度的一阶导数（覆盖收缩、混合、展开状态），并将 `bottomLimit` 安全区限幅独立于端点切线计算。
- **快滑跟手优化、迟滞触摸交接与离屏按需同步**：在保留慢滑柔顺与 TikTok / SiriAI 性格差异及单次柔和回弹的前提下，适度提升高速拖动跟手响应；引入带迟滞的控件可交互判定（`DKFeedDockControlAcceptsTouchWithHysteresis`），在缩成不可辨识小点前提前让出触摸并消除反向轻拖临界抖动；`DKProgressOffsetRefreshDock` 在 120Hz 动效帧中仅同步在屏/临近视口交互页，离屏页标记延迟刷新。

### 翻页仲裁与进度持久化稳定性修复

- **过期翻页票据隔离与跨源取消保护**：`DKFeedPagingArbiter` 新增 `cancelTicketIfMatching:reason:resetConsecutiveSkips:` 与 `cancelPendingForSource:awemeID:reason:resetConsecutiveSkips:`；旧页延迟回调仅能取消匹配自身 `(sessionID, generation, awemeID, source)` 的票据，绝不误取消已切到新页排队的任务；单条循环 / 播完停止仅取消 `PlaybackAutoNext`，绝不误取消 `FilterAutoSkip`。
- **播放进度合并异步落盘**：`DKSmartPlaybackProgressStore` 立即更新内存并维护单调递增 `revision`，经专用串行后台队列合并写盘（防止旧快照覆盖新状态与队列无限堆积），并在切作品、完播、`clearAll` 及应用失活/退后台/终止时同步 `flush` 落盘。

### 保留与兼容

- 完整保留原画质解析/探测/下载仲裁链、选中态液态过渡、4 档现有玻璃/粉雾材质、进度条 12 pt 动态间距与全部独立 DYe 设置。
- 更新版本号为 `2.0.2beta10`。

验证边界：C11 物理/几何与端点切线连续性测试、macOS Foundation 单元与联调测试、iOS 26 模拟器 UIKit 回归（含 SmartClean v2 迁移、状态感知沉浸/召回、布局收拢、多 Owner 透明度与真实结果采集）及产物构建均以本次提交的 GitHub Actions 为准；抖音 `41.2` 真机上 120Hz 帧时、同帧同 Dock 对照截图观感、状态感知沉浸的实际长按/浮标手感以及 `microapp_anchor` 是否存在细分子字段区分公益与视频导流等事项，仍需安装后真机实测确认，不以模拟器或自动化测试替代真机验证。

## 2.0.2beta9

### 新增

- **智能内容过滤系统（`内容过滤 → 智能过滤`）**：升级现有内容过滤体系，新增按稳定 UID / `secUid` 匹配的作者白名单（最高优先保留，并同步协调原有批次过滤）与作者黑名单、多模式低成本关键词规则（任意包含 / 全部包含 / 排除豁免，支持单规则排除词、中英文数字与大小写无关匹配）、内容类型细分规则（普通视频 / 图文 / 直播 / 广告 / 明确商业推广视频 / 商品卡 / 特殊卡 / 音乐卡 / 文章 / 商家笔记 / 朋友推荐，未知类型默认保留）、数据规则（播放量 / 点赞数 / 时长上下限，严格遵循「未知不等于零」）、基于本地 `aweme_id` 的已观看过滤（支持观看比例/完播判定、容量上限淘汰与过期清理），以及推荐流、关注流、搜索结果、个人主页、朋友页与作品详情分场景独立配置。
- **双执行模式与共享翻页仲裁（`DKFeedPagingArbiter` / `DKFeedPagingBridge`）**：支持可逆隐藏遮罩模式（不删除宿主活数组、可查看原作品或下一条、复用即清理）与自动跳过模式（通过 ABI 探测的原生翻页接口或合法 `UITableView` 滚行，绝不模拟触摸），内置最大连续跳过次数上限、防重入、防重复、单会话单任务、列表末尾安全停止与用户操作最高优先取消，并在长按面板提供作者快捷拉黑/加白入口；支持当前生效规则摘要、过滤统计与可选本地诊断日志。
- **智能播放控制与自动化（`功能增强 → 智能播放与信息 → 智能播放控制`）**：所有新增自动化默认关闭；支持 `0.5x–2.0x` 标准倍速与播放器支持范围内的自定义倍速、默认/上次/按作品三种倍速记忆模式（离开页面或关闭开关自动恢复 `1.0x`）、长按面板快捷倍速与自动翻页手动暂停/继续入口（零修改现有动态 Dock）；提供严格互斥的「跟随原生 / 单条循环 / 播完停止 / 自动下一条」循环控制与分场景自动翻页（支持播完延迟设置），以及在验证真实 seek 能力后才启用的有界播放进度记忆（完播自动清除）。直播、图文与特殊卡片自动豁免，手动暂停、拖动、评论区（含全屏评论）、弹窗、进度条拖动、音频中断、退后台与页面销毁均立即暂停并作废旧任务；不包含任何自动点赞/关注/评论/私信或后台音频/画中画功能。
- **复制视频信息与作品数据（`功能增强 → 智能播放与信息 → 复制视频信息与作品数据`）**：复用现有作品长按面板（自动兼容宫格排列与液态玻璃），提供「复制视频信息」「复制作品数据」两个独立入口及可选「复制完整信息」入口，支持可读纯文本与合法 JSON（`schema_version: 1`, `source: "DYe"`，字符串 `aweme_id`，缺失字段输出 `null`）。严格区分「服务端模型声明」「实际播放器轨道观测」「远端轨道实测」「完整下载文件实测」四级证据来源，仅只读复用已有模型与原画探测缓存，绝不为复制触发下载或网络请求；严格脱敏剔除 Cookie、Authorization、Token、设备标识、私密数据、沙盒路径与带签名播放 URL，仅保留规范化公开分享链接；异步写入剪贴板前二次校验作品 ID 防止快速切页串作品。
- **设置备份、诊断与自动化回归**：三套新模块设置全部纳入 DYe 统一备份与恢复体系（纯本地观看记录与进度缓存不随备份上传），智能过滤、智能播放与翻页仲裁诊断同步接入调试探针；新增四套 macOS Foundation / AVFoundation 自动化测试套件（`run-smart-feed-filter-tests.sh`、`run-smart-playback-tests.sh`、`run-media-work-info-export-tests.sh`、`run-smart-integration-tests.sh`）并接入 CI 必过门禁。

### 保留与兼容

- 完整保留既有 TikTok 动态 Dock、SiriAI 三阶段/六阶段动态 Dock、全部 4 档材质、进度条 12 pt 动态间距、智能纯净模式与原画质播放/下载仲裁链路，未修改原有动画物理参数或原画比较规则。
- 更新版本号为 `2.0.2beta9`。

验证边界：C11 几何/物理测试、原画质协议/探测/下载测试、新增四套 Foundation/AVFoundation 单元与联调测试（含真实 MP4 轨道探测样本）、iOS 26 模拟器 UIKit 回归及构建产物均以本次提交的 GitHub Actions 为准；抖音 `41.2` 真机上的私有播放器倍速与 seek 选择器命中率、自动跳过/自动翻页在真实信息流中的滑动手感、长按面板实测交互及各机型内存/功耗表现仍需安装后真机实测确认，不以自动化或模拟器测试替代真机验证。

## 2.0.2beta8

- 新增「界面精简 → 智能纯净模式」，提供原生、轻量、沉浸和自定义四种模式。按已识别的页面应用独立规则，支持组件显隐、装饰透明度、配置备份和恢复。
- 复用首页、图文、直播预览、搜索中间页、自己的主页、作品详情、评论区和朋友页的组件入口。关闭模式或页面复用时恢复原生组件的绘制和触摸状态，保留已有独立设置。
- 隐藏文案和互动项时保留文字占位，继续使用原有动态 Dock 几何、原生玻璃及进度条 12 pt 间距。补充场景切换、配置持久化、视图复用与触摸回归。

## 2.0.2beta7

### 第二阶段

- TikTok 调整起手拉伸、胶囊收束与触边阻尼。圆键和胶囊共用底边，保留圆形比例，改进长标题淡出和反向拖动时的回弹衔接。
- SiriAI 保留三阶段收缩与六阶段展开。细化短线与玻璃的交接、圆键贴合和标题恢复，短线淡出与唤醒继续使用原有驱动器。
- 两种模式共用 Dock 几何提交及圆键命中判定。切页和模式更换时清理旧手势，退出时恢复宿主透明度与触摸状态。保留四档材质、选中态液态过渡和进度条上下 12 pt。
- 增加全进度及 60 Hz／120 Hz 几何回归、四档材质的浅深色 UIKit 样例和原生视图恢复检查。

### 第一阶段

- 动态 Dock 第一阶段修复合集、下一集与视频文案及互动文字相交的问题，按原生文字绘制区域和实际文本行计算让位。
- TikTok 与 SiriAI 的视频文字复用同一帧的 Dock 几何，从静止基准应用绝对位移。SiriAI 短线淡出沿用收缩时的文字位置、字形高度和行距。
- 保留进度条的 12 pt 动态间距及独立手动偏移。补充 C11 回归与 UIKit 截图、基线和几何诊断。

## 2.0.2beta6

### 新增

- 新增 SiriAI 液态形态进化几何解算器（`DKSiriaiLiquidShape` / `DKSiriaiLiquidApplyRebound`）与方向连续混合器（`DKSiriaiDirectionBlendStep`）：统一以单一连续进度驱动三阶段收缩（初始收束 → 液态内聚 → 精致通透短线）与独立六阶段反向展开（短线横向延展 → 胶囊轮廓恢复 → 玻璃材质叠回 → 拍摄圆键自然出现 → 图标恢复 → 文字最后恢复），正反向中途切换平滑无断层。
- 新增 SiriAI 专属方向感知弹簧配置（`DKSiriaiResolveSpringConfig`）、克制初速耦合（`DKSiriaiApplySwipeImpulse`）、速度光感张力滤波（`DKSiriaiTensionStep`）、越界平滑阻尼（`DKSiriaiSoftOvertravel`）及统一材质/淡出连续步进（`DKSiriaiMaterialStep`），与 TikTok 物理参数完全独立。
- 新增稳定短线态的极轻微材质呼吸反馈（`DKSiriaiBreathEligible` / `DKGlassSyncSiriaiBreath`）：采用 CoreAnimation Render Server 驱动的 4.4s 慢周期微幅透明度呼吸（向下仅 10%，无缩放、无闪烁、零高频 CPU 占用），用户开始拖动、切页、进入淡出或原生覆盖时立即取消。
- 新增延迟任务 generation + session 双重校验（`DKSiriaiCanAcceptFadeTicket`），彻底阻断旧淡出任务与延迟队列更新覆盖新交互或切页后的状态。
- 新增 SiriAI 专项自动化回归测试（覆盖 0%–100% 连续形变、三阶段收缩与六阶段反向展开编排、短线淡出与重新唤醒、呼吸与手势互斥、快速正反向连续拖动、中断恢复、多次切页、1000+ 采样、透明视图触摸穿透、60Hz/120Hz 一致性、12 pt 进度条动态间距与旧任务丢弃），并纳入 C11 单元测试与 iOS 26 模拟器 UIKit 回归套件。

### 优化

- 优化 SiriAI 胶囊与原生玻璃折射及光感过渡：在不新增假玻璃层、大范围模糊或额外遮罩的前提下，保留系统原生 `UIGlassEffect` 与全部 4 档现有材质（模糊 / 清透 / 柔性粉雾 / 粉雾玻璃），通过重叠交叉过渡与 0.5pt 柔光描边随形变连续呈现通透光感与折射收敛，不支持能力安全降级。
- 优化 SiriAI 短线态及淡出态触摸穿透与交互响应：同步收紧 `gBar` 与淡出拍摄圆键的 `userInteractionEnabled` 及 `DKGlassTabBarFeedAllowsHit` 透明判定，确保短线与淡出态零透明遮挡、不影响原生视频操作与进度条/相关入口命中，同时保留整屏及短线区域下拉立即唤醒交互。
- 修复 SiriAI 处于短线淡出首帧继续上滑时偶发闪回短线的边界状态，以及短线完成态延后会话编号递增顺序可能误拒 1.4s 自动淡出计时的问题。
- 严格保留 beta4 的 12 pt 进度条动态上下间距（展开、收缩中、短线态、反向拖动及短线淡出全程连续无跳位，按真实屏幕与安全区计算无设备硬编码），并完整保留第一阶段 TikTok 动态交互与原生选中态液态过渡。
- 更新版本号为 `2.0.2beta6`。

验证边界：C11 物理/几何自动化测试与 iOS 26 模拟器 UIKit 回归及构建产物以当前提交的 GitHub Actions 为准；真机手势跟手观感、原生液态玻璃折射细节、短线呼吸观感及各机型真实页面表现仍需安装后实测确认，不以自动化或模拟器测试替代真机验证。

## 2.0.2beta5

### 新增

- 新增 TikTok 动态 Dock 独立液态几何解算器（`DKTikTokDockShape`）与速度张力平滑滤波器（`DKTikTokStretchStep`）：在不引入额外遮罩、假玻璃层或逐帧重排的前提下，计算胶囊宽/高/圆角、拍摄圆键、独立图标与基线锁定文字的连续协调形变。
- 新增 TikTok 模式越界跟手渐增阻尼映射（`DKTikTokDragTargetWithBoundary`）与越界饱和保护（`DKTikTokSoftOvertravel`）：在展开态下拉或紧凑态继续上滑时提供柔和渐增阻尼缓冲，松手后平稳归位。
- 新增覆盖 0%–100% 连续液态形变、2000+ 几何采样、多速度释放与回弹、反向拖动保速、60Hz/120Hz 步进一致性、拍摄键同步、长短标题防重叠、重复布局幂等性及动画中断/切页恢复的 C11 单元测试与 iOS 26 模拟器 UIKit 回归测试。

### 优化

- 优化 TikTok 模式胶囊收缩与展开形变：上滑起手呈现轻微纵向拉伸反馈，收缩过程中左右边缘自然向内收聚，宽度、高度、等效圆角与纵向沉降连续协同，全程视觉居中且与进度条 12 pt 动态上下间距无缝联动。
- 优化图标与文字独立动画节奏：图标与父容器缩放解耦并保持 1:1 视觉等比及独立弹性缩放；文字比图标更早淡出（2%–46% 行程）并在展开时待图标率先恢复后再自然淡入；反解锁定文字屏幕基线消除淡出/淡入期间的上跳或下沉；按相邻列真实间距约束标题最大宽度，避免不同标题长度或缩短胶囊时发生图标与文字重叠。
- 优化拍摄圆键联动体验：与胶囊共享同一连续进度与液态张力，同步计算正圆缩放、水平/垂直位置与协调间距，兼顾胶囊与圆键不同尺寸设置下的底边对齐，同时确保自定义拍摄图标无二次缩放。
- 优化手势速度惯性与弹簧回弹：完善慢速柔和跟手、中高速顺向惯性、反向拖动速度连续性及冷启动首滑接续；在原有二阶弹簧基础上加入越界外冲渐增阻尼与回程临界阻尼无缝衔接，消除突兀二次反弹，确保动画结束后精确归位；切页或取消动画时彻底清理遗留动量与拉伸状态，恢复原始 `frame`、`transform` 与 `alpha`。
- 完整保留原有选中态液态过渡、现有玻璃材质档位（模糊 / 清透 / 柔性粉雾 / 粉雾玻璃）、SiriAI 动态交互与 beta4 进度条 12 pt 动态布局策略。
- 更新版本号为 `2.0.2beta5`。

验证边界：C11 物理/几何单元测试与 iOS 26 模拟器 UIKit 回归及打包产物以当前提交的 GitHub Actions 为准；真机手势跟手观感、120Hz ProMotion 流畅度与实际页面切换表现仍需安装后实测确认，不以自动化或模拟器测试替代真机验证。

## 2.0.2beta4

- 适配抖音深色模式：修复抖音设置主页 Dye 入口行在深色模式下呈现异常深蓝底色的问题（继承原生卡片配色风格）；同步适配设置页说明气泡、作者/版本卡片、搜索弹层、渐变色编辑页与各类确认/输入弹窗在应用内深色模式下的显示效果。
- 修复无底部相关栏目视频在 TikTok 交互 / SiriAI 交互展开与收起时进度条上下间距不一致的问题：左侧昵称/文案/时间栈与右侧互动/音乐栈现在随动态底栏与进度条同步协调，展开、收起及短线态均保持上、下 12 pt 一致留白，并保留手动偏移独立微调及短线态穿透点击。
- 修复上下滑切回直播预览页时文案（「直播中」/昵称/简介）短暂上偏后再下跳闪动的问题：按控制层内可见文案的稳态底边实时补偿 `controlContainer.transform`，开播落定前后保持原位无跳动。
- 修复上下滑动时 TikTok / SiriAI 动态底栏与页面偶发闪烁的问题：忙碌态提前跳过布局时仍保持原生底栏隐藏与遮罩顺序；SiriAI 短线已淡出时继续上滑不再闪回短线；平滑过渡 SiriAI 玻璃底板透明临界点；动态底栏与进度条联动更新统一包裹无动画事务并拦截内部 `UITabBar` 重排回跳。
- 更新版本号为 `2.0.2beta4`，补充无底部栏目动态间距与低位命中 UIKit 回归测试。

验证边界：自动化几何、物理与 UIKit 回归及打包结果以当前提交的 Actions 为准；深色模式、直播页滑入与 TikTok / SiriAI 交互真机观感仍需安装后实测确认。

## 2.0.2beta3

- 统一 TikTok、SiriAI 动态底栏的进度条间距计算，默认上、下均为 12 pt，让上方栏目、进度条与底栏在展开、收起和回弹时同步协调留白，保留用户独立手动微调。
- SiriAI 收为底部短线时，将 HUD 范围外的点击和拖动转给原生控件；进度拖动期间锁定位置，松手后重新对齐。
- 修复底栏展开后进度条过于贴近胶囊、收起后上下间距失衡的问题。
- 更新安装包和设置页版本为 `2.0.2beta3`，beta 构建的设置入口与作者卡片统一显示“测试版”。

验证边界：自动化检查与构建结果以当前提交的 Actions 为准；TikTok、SiriAI 两种交互的真机观感和拖动体验仍需安装后确认。

## 2.0.2R1

- 原画播放与原画下载统一接入新的公开作品解析接口，优先解析第三方候选，再与抖音原生最高档比较。删除旧 `ratio=default` 原画直链拼接。
- 保留原生 DASH 分离流的高分辨率/高帧率声明作为质量下限；没有等质完整候选时保留宿主原生播放链，不强行换成较低 MP4 档。分离流不冒充完整音视频下载。
- 基于实际视频轨道核对分辨率、帧率、视频码率、编码、HDR、时长和音视频完整性；原画标签、文件体积或接口成功状态均不构成原画证明。保持更高的原生画质，拒绝明确降档；码率使用严格整数比较，不放行小幅下降。
- 解析异步执行，加入同作品请求合并、短期有效缓存、异常负缓存、镜像重试、取消和并发上限；首帧不等待第三方接口。新源只在安全准备边界采用，移除卡顿后的强制重播。
- 为新播放源创建独立模型和缓存标识，不能验证私有模型字段时保留原生档位。第三方 HDR 播放缺少宿主 HDRType/位深映射证据时保留原生 HDR，不猜测私有枚举；HDR 原文件下载仍按实际轨道验证。实际播放器观测与请求/选择日志分开记录，未知状态明确标记。
- 原画下载完成后扫描完整容器及音视频数据包，复核实际画质与时长。相册失败仅尝试无损重封装，仍不兼容则保留原文件并提供导出；不默认有损压缩。
- 保留 H.264、H.265 下载设置和原画仅 Wi-Fi 语义。HTTP 解析请求限定固定接口，不修改宿主全局 ATS，不发送 Cookie、Token、设备或账号信息。
- 新增接口实测脱敏样本、质量比较、协议、防错作品、并发取消、缓存、HTTP 帧解析、实际媒体探测及下载回退测试，并纳入 macOS CI。

验证边界：接口成功/错误响应和一个 4K 样本的完整媒体包、首尾解码已实测。自动化测试与构建结果以当前提交的 CI 为准。私有播放器的真机回调覆盖、快速滑动观感、首帧命中率和真实相册写入仍需安装测试；不将模拟模型测试当成抖音真机通过。
