# 更新日志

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
