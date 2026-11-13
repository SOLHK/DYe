# DYe

基于 [HierarchThurs/DYKiller](https://github.com/HierarchThurs/DYKiller) 的抖音 UI 增强插件。
本次适配以其 `174d3aaf8b42b56092749178104541bec1c46b76`（0.7.1）为基础，保留上游代码与 MIT 许可。

## 抖音 41.1 悬浮底栏适配

版本为 `1.03`，适配抖音 `41.1.0`（build `411016`）。
开启「悬浮玻璃底栏」后，相关搜索、合集、社会榜使用 44 pt 高的液态玻璃按钮。
汽水入口采用居中音符圆钮，与同页相关搜索并排，间距 10 pt。圆钮沿用汽水入口的原生点击视图。
底部按钮距实际进度线保留 14 pt，文案和右侧操作区按需让位，进度条扩展触摸区避让按钮。
UIKit 模拟器回归覆盖按钮对齐、原生点击目标、进度线间距、页面复用和关闭后的还原，真机观感仍需安装确认。
根据该版本调试导出的布局修复；上游原先记录的测试版本为 40.8.0，41.1 的真机回归仍需安装后确认。

问题出现在开启「悬浮玻璃底栏」、关闭「视频全屏」时：玻璃已经创建，首页视频表却仍为底栏预留空间，
导致玻璃后方只剩页面的纯色背景。本次修复让主底栏根页面中的首页 / 朋友 feed 延伸至底部，
同时统一整页行高与智能翻页吸附高度，保持文案和进度条的原始安全区域。

- 玻璃沉浸与视频全屏分别控制，不自动修改视频全屏设置，不强制启用视频裁切或评论缩放冻结。
- 仅接管有主底栏的根 feed；搜索、聊天作品详情、导航推入页面和浮窗继续按原有逻辑运行。
- 特殊高度卡片与原生评论缩小布局保持原生尺寸；设置切换保留当前行及行内滚动位置。
- 关闭玻璃和全屏后恢复原高；仅关闭全屏时，仍为开启的玻璃保留底部内容。
- 横屏视频原生背景、图文底色与直播预览控件按已接管 feed 的几何同步。

### 构建与验证

GitHub Actions 使用项目原有的 `macos-26` / iOS 26+ SDK 构建流程，产出 rootful、rootless、roothide 三个 `.deb` 和 `DYe.dylib`。
推送 `main` 后在仓库 **Actions → build DYKiller packages** 查看构建结果和下载产物。

不依赖 UIKit 的几何回归可在本地运行：

```sh
cc -std=c11 -Wall -Wextra -Werror -pedantic tests/feed_immersion_geometry_test.c -lm -o /tmp/feed-immersion-test
/tmp/feed-immersion-test
```

真机验收应覆盖「玻璃开 / 全屏关」、两者均开、仅全屏开、两者均关四组设置，
以及横竖视频、上下翻页、评论开关、图文、直播预览和首页 / 朋友 / 消息 / 我之间切换。
在本次 440×956 pt 的布局中，玻璃开启时普通 feed 表和整页行应达到 956 pt，HUD 保持原生 873 pt 安全高度；
其它屏幕尺寸由运行时容器与底栏尺寸计算，不硬编码这两个高度。

调试导出新增「玻璃首页行高」三个入口的安装 / 调用 / 修正统计，可用于确认 41.1 是否命中兼容路径。
本仓库不包含用户调试包、截图或私人数据。

## 致谢

### 作者

- @huami1314
- @pxx917144686
- @Wtrwx
- @嘉嘉
- @VexCove

### 参考项目

- [github.com/Wtrwx/DYYY](https://github.com/Wtrwx/DYYY)
- [github.com/huami1314/DYYY](https://github.com/huami1314/DYYY)
- [github.com/VexCove/DYYY](https://github.com/VexCove/DYYY)
- pxx917144686 的 DYYY++ 项目
- pxx917144686 的 FLEX++ 项目
- DY图层
- DY优化

## 免责声明

本项目仅供学习、研究与测试使用，严禁用于任何商业用途或违法活动。使用者应自行遵守所在地法律法规及相关平台规则，并自行承担因使用、修改或分发本项目所产生的一切风险与责任，包括但不限于账户异常、数据丢失、设备损坏及其他直接或间接损失。项目作者及贡献者不对上述后果承担任何责任。下载或使用本项目即表示您已阅读并同意本声明。

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。

Copyright (c) 2026 Hierarch


> 发布频道 https://t.me/DYKiller


感谢赞助：[赞助入口](https://github.com/HierarchThurs/DYKiller/wiki/donate)
