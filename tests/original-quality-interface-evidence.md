# 抖音原画解析接口切换与实测说明（`https://parse.lxin.us.ci/`）

实测日期：2026-12-10。原画直链与无水印图集/实况图解析已全面切换至 `https://parse.lxin.us.ci/?url=` HTTPS 接口，移除旧明文 HTTP 解析地址。

## 接口协议与参数规范

- **请求地址**：`https://parse.lxin.us.ci/?url=<URL编码后的规范公开作品链接>`
- **支持类型**：视频（`/video/<id>`）、图集与实况图（`/note/<id>`、`/slides/<id>`）
- **画质参数**：
  - 默认不带 `quality`：返回常规画质
  - `&quality=origin`：原画直链（播放原画直链与下载原画直链默认使用）
  - 可选档位：`1080p` / `720p` / `540p` / `480p`
- **隐私与传输边界**：
  - 使用独立 `ephemeralSessionConfiguration` 的 `NSURLSession`，不携带任何 Cookie、Authorization、抖音账号信息或设备指纹参数，分享链接在发往接口前通过 `DKOriginalCanonicalShareURL` 剥离全部追踪查询参数与 fragment。
  - 严格校验证书与固定域名 `parse.lxin.us.ci`，拒绝任何 3xx 重定向，响应体上限 1 MiB，超时上限 12 秒，并遵循「原画仅 Wi-Fi」网络策略。

## 返回 JSON 字段映射

`code == 200` 表示解析成功，`data` 包含：
- `author`、`uid`、`sign`、`avatar`、`like`、`width`、`height`、`quality`、`size`、`time`、`title`、`cover`
- `url`：视频直链（如 `https://*.zjcdn.com/.../video/tos/...` 或 `*.douyinvod.com`），需经 `DKOriginalProbeURL` 实测真实音视频轨道、分辨率、帧率、时长与码率并与原生最高档交叉比对无退化后才接管播放或保存。
- `images`：图集图片与实况图列表（开启下载「原画直链」时自动优先拉取无水印原图与实况图视频流，失败自动无感回退原生源）。
- `music`：背景音乐标题、作者、封面与音频直链。
