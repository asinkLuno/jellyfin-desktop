# Jellyfin Vision（visionOS / Apple Vision Pro 客户端）

本目录是基于当前仓库（Jellyfin Desktop，Qt WebEngine + libmpv）整理出来的 **visionOS 原生 SwiftUI 客户端**。

原桌面客户端的核心思路是「Qt 壳 + Jellyfin Web 网页客户端 + mpv 播放」；visionOS 上 Qt WebEngine（Chromium）和 libmpv 都不可用，所以这里**不移植 C++ 代码**，而是用 Swift 原生实现同一套 Jellyfin 能力：REST API 直接对接服务器，SwiftUI 做界面，AVPlayer 做播放。

## 一、从原仓库拆解：Vision Pro 客户端要实现什么

| 原仓库模块 / 能力 | 原实现 | Vision Pro 实现 | 状态 |
| --- | --- | --- | --- |
| UI 容器 | `src/ui/WindowManager.cpp` + `src/ui/webview.qml` 加载 Jellyfin Web | 原生 SwiftUI（`WindowGroup` 主窗口 + 独立播放窗口） | ✅ |
| 服务器连接 | 网页端输入地址，Qt 持久化 WebEngine Profile | `GET /System/Info/Public`，自动尝试 `https://` / `http://`，支持反向代理子路径 | ✅ |
| 登录与用户 | Jellyfin Web 登录，cookie / localStorage 持久化 | `GET /Users/Public` + `POST /Users/AuthenticateByName`，`Authorization: MediaBrowser ...` 头；本地保存 token 与用户 | ✅ |
| 媒体库 | Jellyfin Web 首页 / 媒体库页面 | `GET /UserViews`、`GET /Users/{userId}/Items`（按 CollectionType 映射 IncludeItemTypes） | ✅ |
| 首页 | Jellyfin Web 推荐页 | `Items/Resume`（继续观看）、`Shows/NextUp`（接下来）、`Items/Latest`（最新添加） | ✅ |
| 搜索 | Jellyfin Web 搜索 | `GET /Items?SearchTerm=...` | ✅ |
| 详情页 | Jellyfin Web item 页 | `GET /Users/{userId}/Items/{itemId}`，剧集加载 `Shows/{seriesId}/Seasons`、`/Episodes` | ✅ |
| 播放器 | `src/player/PlayerComponent.cpp` + libmpv，前端桥接 `native/mpvVideoPlayer.js` / `mpvAudioPlayer.js` | `AVPlayer` + 原生 `VideoPlayer` 控件；`POST /Items/{itemId}/PlaybackInfo` 协商直连/HLS 转码 | ✅ |
| DeviceProfile | `native/nativeshell.js` 里 `getDeviceProfile()` | `DeviceProfileBuilder`：直连 mp4/mov/m4v（h264/hevc，aac/mp3/ac3/eac3/alac/flac）；其余走 HLS 转码（h264 + aac） | ✅ |
| 播放进度上报 | `mpvVideoPlayer.js` 调 `/Sessions/Playing`、`/Sessions/Playing/Progress`、`/Sessions/Playing/Stopped` | 同一套接口：开始 / 每 10 秒 / 结束与退出时上报 | ✅ |
| 音轨 / 字幕切换 | 播放器菜单设置 `AudioStreamIndex` / `SubtitleStreamIndex` | `PlaybackInfo` 带 `AudioStreamIndex` / `SubtitleStreamIndex` 重载流；选字幕时强制转码 | ✅ |
| 收藏 / 已播放 | Jellyfin Web 请求 | `POST/DELETE /Users/{userId}/FavoriteItems/{id}`、`/PlayedItems/{id}` | ✅ |
| 设置 | `src/settings/SettingsComponent.cpp`（`jellyfin-desktop.conf` 等） | `UserDefaults` + SwiftUI `Form`：直连开关、码率上限、服务器/账号信息 | ✅（精简） |
| 图片加载 | Jellyfin Web / 本地缓存 | `/Items/{id}/Images/{Primary,Backdrop}`，带 `tag`、`maxWidth`、`api_key` | ✅ |
| 多服务器 | `nativeshell.js` `multiserver` 能力 | 单服务器（切换服务器 = 退出后重新连接） | ⏳ |
| 本地文件播放 / 下载 | `fileinput`、`filedownload` 能力 | 暂不支持（visionOS 沙盒 + 系统文件选择器后续接入） | ⏳ |
| 外链打开 / 更新检查 | `openExternalUrl`、`updatePlugin.js` | 暂不支持（App Store 分发，后续可接 `openURL`） | ⏳ |
| 远程控制 | `remotecontrol`（Socket 接收遥控） | 暂不支持；系统级「媒体键 / Siri」后续接入 | ⏳ |
| 输入层 | `src/input/*`（SDL、键盘映射、Apple Remote、CEC、LIRC） | 不适用：visionOS 由系统处理眼动、捏合、虚拟键盘 | — |
| 全屏 / 显示管理 | `src/display/*`（X11/Win/OSX/RPI） | 不适用：visionOS 窗口/空间由系统管理 | — |
| 电源管理 | `src/power/*` | 不适用 | — |
| MPRIS / 托盘 / 任务栏 / CEF | `src/mpris`、`src/taskbar`、`src/ui` 窗口钩子 | 不适用 | — |
| 音频直通（passthrough） | libmpv + 系统音频栈 | AVPlayer 不支持 bitstream passthrough，由服务器转码 | — |
| 占位 / 下载缓存 / 字幕样式 | libmpv 能力 | 暂不支持，路线图见下 | ⏳ |

### 核心数据流

```
连接：用户输入地址 → GET /System/Info/Public → GET /Users/Public
登录：POST /Users/AuthenticateByName → { AccessToken, User }
浏览：GET /UserViews → GET /Users/{userId}/Items?ParentId=...
播放：POST /Items/{itemId}/PlaybackInfo
        ├─ 返回 TranscodingUrl → AVPlayer 播放 HLS (master.m3u8...)
        └─ 无 TranscodingUrl 且 SupportsDirectPlay → /Videos/{id}/stream.{ext}?Static=true
      AVPlayer 播放 → 周期上报 /Sessions/Playing/Progress → 退出 /Sessions/Playing/Stopped
```

### 接口与请求头

- 所有请求带 `Authorization: MediaBrowser Client="Jellyfin Vision", Device="Apple Vision Pro", DeviceId="<持久 UUID>", Version="1.0.0", Token="<token>"`
- 图片与流地址使用 `api_key=<token>` 查询参数
- 登录失败（HTTP 401/403）时清除本地会话并回到登录页

## 二、已实现的 v1 功能

1. 服务器地址连接（自动补 `http://` / 优先探测 `https://`，支持子路径）
2. 用户名密码登录、公开用户列表快捷选择、会话持久化与自动恢复、退出登录
3. 首页：继续观看 / 接下来 / 各媒体库最新添加
4. 媒体库网格浏览 + 增量加载
5. 搜索
6. 详情页：海报、背景图、简介、评分、年份、时长；剧集 → 季 → 单集导航；收藏 / 标记已看；继续播放
7. 播放器独立窗口：HLS 转码或直连、续播定位、系统播放控件、音轨 / 字幕切换、进度上报、播完/退出上报
8. 设置：服务器与账号信息、直连开关、最大码率、退出登录

## 三、后续路线图

- Quick Connect 登录（`/QuickConnect/Initiate`、`/QuickConnect/Connect`）
- 外挂字幕（`DeliveryUrl` + `AVPlayerItem` 外部字幕）与字幕外观设置
- 多服务器管理、Keychain 存储 token（当前存 `UserDefaults`）
- 沉浸式空间 / 影院模式（`ImmersiveSpace` + `AVPlayer` 空间视频）
- 离线下载、本地文件、直播电视（Live TV）
- 音乐播放队列、随机/循环、后台播放（Now Playing / 控制中心）
- 远程控制接收（`/Sessions/Capabilities/Full` + WebSocket）
- Siri / 系统媒体键（App Intents + `MPRemoteCommandCenter`）

## 四、目录结构

```
visionos/
├── README.md
├── JellyfinVision.xcodeproj/project.pbxproj
├── Config/
│   └── Info.plist                  # ATS 允许局域网 HTTP、本地网络用途说明
└── JellyfinVision/
    ├── JellyfinVisionApp.swift     # @main，主窗口 + player 窗口
    ├── API/
    │   ├── JellyfinClient.swift    # REST API 客户端与错误类型
    │   └── DeviceProfileBuilder.swift
    ├── Models/
    │   └── JellyfinModels.swift    # BaseItemDto / MediaSourceInfo 等
    ├── State/
    │   └── AppModel.swift          # 会话、设置、媒体库状态
    ├── Utilities/
    │   ├── Formatters.swift
    │   └── ImageURL.swift
    └── Views/
        ├── RootView.swift
        ├── OnboardingView.swift
        ├── MainView.swift
        ├── HomeView.swift
        ├── LibraryView.swift
        ├── ItemDetailView.swift
        ├── SearchView.swift
        ├── SettingsView.swift
        ├── PlayerView.swift
        └── Components/PosterCard.swift
```

## 五、构建与运行

前置条件：

- macOS + **Xcode 16 或更新版本**（含 visionOS SDK）
- Apple Vision Pro 真机，或 Xcode 自带的 visionOS Simulator
- 本机当前只有 CommandLineTools，无法在命令行编译本工程；请用 Xcode 打开工程

```bash
open visionos/JellyfinVision.xcodeproj
```

1. 选择 `JellyfinVision` target → Signing & Capabilities → 选择你的 Team（真机需要，模拟器可跳过签名）
2. 选择 `Apple Vision Pro` 模拟器或已配对真机，⌘R 运行
3. 首次进入输入 Jellyfin 服务器地址（例如 `http://192.168.1.10:8096`），选择/输入用户名与密码登录

命令行（需要完整 Xcode）：

```bash
xcodebuild -project visionos/JellyfinVision.xcodeproj \
  -scheme JellyfinVision \
  -destination 'platform=visionOS Simulator,name=Apple Vision Pro' \
  build
```

若 Xcode 版本对 SDK 名有差异（`xros` / `visionos`），在工程 Build Settings 中把
`SUPPORTED_PLATFORMS` 调整为 Xcode 提示的平台名即可（当前写的是 `xros xros-simulator`）。

## 六、已知限制

- 本机没有 Xcode / visionOS SDK，**代码未在 visionOS 上编译验证**，仅做了 Swift 语法解析检查（`swiftc -parse`）
- 明文 HTTP 服务器依赖 `NSAppTransportSecurity.NSAllowsArbitraryLoads`（已写入 `Config/Info.plist`）；上架 App Store 时建议启用 HTTPS 或改为 `NSAllowsLocalNetworking`
- 直连仅覆盖 AVPlayer 原生支持的容器/编码（mp4/mov/m4v + h264/hevc）；MKV、DTS、PGS 字幕等由服务器转码为 HLS（h264 + aac）
- 字幕切换在直连与转码之间走「选字幕即强制转码」策略，未实现独立外挂 VTT 字幕轨道
- token 存在 `UserDefaults`，后续应迁移到 Keychain
- 许可证遵循仓库的 GPL-2.0
