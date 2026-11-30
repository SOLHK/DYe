# 原画接口实测与验证边界

实测日期：2026-11-30，约北京时间 21:02–21:08。本文记录真实网络请求与本地媒体检查；不是对真机 Hook 行为的通过声明。

## 请求与真实响应结构

目标为用户指定的 `http://111.231.72.74/douyin-api/public/`。请求仅包含配置中的 `apikey` 与 URL 编码后的公开作品链接。没有发送 Cookie、Authorization、设备标识、抖音账号或登录态。参数值和媒体签名不写入本文或测试日志。

| 输入 | 实际 HTTP 状态 | 实际响应 code / msg | 端到端耗时 |
| --- | --- | --- | --- |
| 空 `url` | 400 | `400` / `请求参数错误` | 6.612 s |
| [作品 7533111941145840931](https://www.douyin.com/video/7533111941145840931) | 200 | `0` / `成功` | 6.834 s |
| [作品 7712752008243072291](https://www.douyin.com/video/7712752008243072291) | 200 | `0` / `成功` | 6.389 s |
| 全零无效作品 ID | 502 | `502` / `解析失败` | 10.064 s |

真实成功响应的主体结构如下。响应中的地址已经脱敏；完整的非敏感字段保存在 `tests/fixtures/original-interface-success.sanitized.json` 和第二个成功 fixture 中。

```json
{
  "code": 0,
  "msg": "成功",
  "data": {
    "video_id": "v0d00fg10000d25f7v7og65itv0df6ng",
    "play_count": 19925,
    "play_count_available": true,
    "media_type": "video",
    "video_list": [
      { "url": "https://t.me/DouYinHook", "level": "播放量: 19,925 · 1.99万" },
      {
        "url": "<脱敏的 douyinvod HTTPS 视频地址>",
        "level": "原画 3840x2160",
        "fps": "30",
        "video_size": "89.23 MB · H.265",
        "size": 89225940
      }
    ],
    "video_url": "<视频别名>",
    "video": "<视频别名>",
    "url": "<视频别名>",
    "videos": ["<视频别名>"],
    "cover": "<图片地址>",
    "pics": "<图片地址>",
    "images": [],
    "img": [],
    "image_list": []
  }
}
```

需要特别处理的实测事实：

- `video_list[0]` 是 Telegram 广告/播放量行，不能取数组第一项作为视频，也不能递归搜索任意 `url` 字段。
- `data.video_id` 是 `v0d...` 媒体 URI，**不是**数字作品 ID。解析器保留该 URI，供服务与原生视频模型交叉核对；不能直接与数字 `awemeID` 比较。该响应没有回显数字作品 ID。
- `fps` 是字符串；`size` 是字节数；`video_size` 是供显示使用的文件体积与编码标签。响应没有可靠的实际视频轨码率、音频轨码率、时长、HDR 或完整轨道证明。
- “原画”来自接口标签，不能证明作者未转码。解析器将候选标记为 `third_party`、`measured = NO`、`complete = NO`，随后必须测量真实媒体。
- 第一个成功响应包含 7 个视频候选和 1 个广告行；第二个包含 6 个视频候选和 1 个广告行。后者的 720p 和 576p 各有不同编码的两条独立媒体地址，不应误算成重复项。
- 已观察的视频入口是 `*.douyinvod.com` 的 HTTPS `/video/tos/` 地址，以及 `www.douyin.com/aweme/v1/play/` 的带签名跳转地址。后者的 `video_id` 与响应媒体 URI 一致。解析器只认可这些形态，拒绝私网/IP、非视频域、封面、缩略图、水印、播放列表和单轨分片入口。
- `video_url` / `video` / `url` / `videos` 等别名不用于绕过 `video_list` 校验；字段结构不认识时回退原生。

## 同一视频的实际新旧对比

样本为公开作品 `7533111941145840931`，两条路径使用同一媒体 URI。旧路径严格使用原项目 `DKVideoQualityOriginalPlayURLForVideoID` 的 `aweme.snssdk.com/aweme/v1/play/`、`ratio=default`、`line=0` 参数。

| 测量项 | 旧 `ratio=default` 路径 | 新接口首个有效视频候选 |
| --- | --- | --- |
| 实际画面尺寸 | 1280 × 720 | 3840 × 2160 |
| 实际帧率 | 30 fps | 30 fps |
| 视频编码 | H.264 / AVC | H.265 / HEVC Main |
| 实际视频轨码率 | 616,247 bps | 1,145,277 bps |
| 像素格式 | 8-bit YUV 4:2:0 | 8-bit YUV 4:2:0 |
| 色彩 / HDR | BT.709 / SDR | BT.709 / SDR |
| 实际视频时长 | 593.700 s | 593.700 s |
| 实际音频时长 | 593.734 s | 593.734 s |
| 音频轨 | AAC、44.1 kHz、双声道 | HE-AACv2、44.1 kHz、双声道 |
| 实际音频轨码率 | 128,012 bps | 50,428 bps |
| 完整文件大小 | HTTP Content-Range 声明 55,879,539 B | 实际下载 89,225,940 B，与 API/HTTP 一致 |
| 下载与验证范围 | 下载前 8 MiB，读取轨道元数据 | 下载全文件，完整包扫描，首尾解码 |

该样本证明：旧 `ratio=default` 并不保证原画，实际得到 720p；新接口提供了真实的 4K 视频轨候选。**它不能证明新接口总是比抖音原生最高档更好**，因为这里旧路径返回的是 default 档，并非真机正在持有的全部原生最高候选。运行时仍必须与当次原生模型交叉比较。

新候选的音频码率下降，必须在日志和结果中保留这个事实。AAC 与 HE-AACv2 的效率不同，不能只按码率比例推导主观音质；也不能声称整个文件“完全无损”。容器还带有 `encoder=Lavf58.76.100`，这可表示 FFmpeg 封装/处理痕迹，**不能单独证明重编码，也不能证明未重编码**。当前证据不支持“作者未经转码原文件”的宣传。

第二个作品标题含“60帧高清4K”，但接口首候选标签是 **1920 × 1380、30 fps、H.265、289,871,859 B**。其 Range 请求在 45 秒上限内只得到约 3.46 MB，未取得可读的 `moov` 元数据，所以这里只记录接口声明，不将该样本的实际媒体画质标记为通过。作品文案、标题和接口标签都不能代替轨道测量。

## 已完成的实际媒体验证

完整下载的首样本通过 `ffprobe -count_packets -show_streams -show_format`：

- 视频包计数 `17,811 / 17,811`，音频包计数 `12,789 / 12,789`，扫描到文件末尾，没有容器读取错误。
- 两条轨道时长相符，均从文件中真实读取；不是只根据 JSON 存在 URL 判定有音视频。
- `ffmpeg` 解码首 1 秒的音视频，以及从第 592 秒到结束的音视频，均退出 0，无解码错误。
- 未对全部 17,811 个视频帧逐帧解码；未在真实 iPhone 上验证原生播放器、连续滑动、HDR、60 fps、相册导入或 Hook 行为。

可审计的非敏感测量数据、文件 SHA-256 与验证范围保存在 `tests/fixtures/original-interface-media-measurements.json`。原始响应和媒体字节仅用于本次实测，签名 URL 没有进入仓库。成功协议 fixture 的媒体路径和签名替换成占位值，保持字段类型和已验证路由结构；它们不能用于网络下载。

## ATS 与请求隔离依据

Apple 的 `NSExceptionDomains` 文档说明，iOS 17 / iPadOS 17 / macOS 14 起支持单个 IP 地址或 CIDR 例外；可只为 `111.231.72.74` 允许 HTTP。该配置属于宿主 App 的 Info.plist，插件自己的 plist 不能当作宿主 ATS 已正确配置的证据。不要通过设置全局 `NSAllowsArbitraryLoads` 解决单一接口兼容性。

参考 Apple 官方材料：

- [NSExceptionDomains](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsexceptiondomains)
- [NSAllowsLocalNetworking](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking)
- [Preventing Insecure Network Connections](https://developer.apple.com/documentation/security/preventing-insecure-network-connections)
- [TN3151: Choosing the right networking API](https://developer.apple.com/documentation/technotes/tn3151-choosing-the-right-networking-api)

Apple 同时说明，Network / CFNetwork 等底层接口不由 URL Loading System 的 ATS 自动保护，使用者承担连接安全责任。本次实现使用 `DKOriginalVideoTransport.m` 中的限定 Network transport，只连接这个固定公开 HTTP 接口。接口重定向被拒绝，请求没有账号/设备信息，响应上限 1 MiB、请求上限 12 秒；其他 URLSession/媒体请求保持系统正常 TLS 验证。没有加入全局信任绕过或通用任意主机 HTTP 客户端。

## 协议回归测试

`tests/run-original-video-protocol-tests.sh` 在 macOS Foundation 上直接链接生产协议和生产模型实现，测试真实脱敏成功/失败 fixture、媒体 URI 与作品 ID 区别、分享身份与参数去除、广告/图片/水印/外部域/私网入口拒绝、未知结构、HTTP/application 错误、重复 URL、数值类型和边界。该脚本在缺少 Xcode/Foundation 时失败，不能把缺少执行环境当作测试通过。最终实际执行状态以本次构建日志为准。

`tests/run-original-video-transport-tests.sh` 直接测试生产 HTTP framing、响应体限制、chunked、重定向拒绝和并发取消。`tests/run-original-video-probe-tests.sh` 在 macOS 上使用真实 AVFoundation 读取 2 秒的 H.264/AAC 小样本，验证完整包扫描、元数据与完整验证的区别、实际文件字节数、截断文件、缺失音频、媒体来源拒绝、HEAD/Range 总长度与 HEVC `hvc1`/`hev1` subtype 识别。

这两个小媒体 fixture 是本次用 FFmpeg `testsrc2` 与 `sine` 合成的测试数据，128×72、30fps、2秒，分别有音轨和无音轨；以 Base64 文本保存，CI 不需要另行安装 FFmpeg。独立 `ffprobe` 元数据和 SHA-256 保存在相邻 `.metadata.json` 文件。它们用于验证真实的文件/轨道读取，不代表抖音真机已验收。
