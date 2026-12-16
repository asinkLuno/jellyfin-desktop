# Jellyfin Vision（visionOS / Apple Vision Pro 客户端）

本目录是基于当前仓库（Jellyfin Desktop，Qt WebEngine + libmpv）整理出来的 **visionOS 原生 SwiftUI 客户端**。

原桌面客户端的核心思路是「Qt 壳 + Jellyfin Web 网页客户端 + mpv 播放」；visionOS 上 Qt WebEngine（Chromium）和 libmpv 都不可用，所以这里**不移植 C++ 代码**，而是用 Swift 原生实现同一套 Jellyfin 能力：REST API 直接对接服务器，SwiftUI 做界面，AVPlayer 做播放。

## 一、从原仓库拆解：Vision Pro 客户端要实现什么

| 原仓库模块 / 能力 | 原实现 | Vision Pro 实现 | 状态 |
| --- | --- | --- | --- |
| UI 容器 | `src/ui/WindowManager.cpp` + `src/ui/webview.qml` 加载 Jellyfin Web | 原生 SwiftUI（`WindowGroup` 主窗口 + 独立播放窗口，可调窗口尺寸预设） | ✅ |
| 服务器连接 | 网页端输入地址，Qt 持久化 WebEngine Profile | `GET /System/Info/Public`，自动尝试 `https://` / `http://`（5 秒探测超时），支持反向代理子路径 | ✅ |
| 登录与用户 | Jellyfin Web 登录，cookie / localStorage 持久化 | `GET /Users/Public` + `POST /Users/AuthenticateByName`，`Authorization: MediaBrowser ...` 头；本地保存 token 与用户，离线时回退到缓存会话 | ✅ |
| 媒体库 | Jellyfin Web 首页 / 媒体库页面 | `GET /UserViews`、`GET /Users/{userId}/Items`（按 CollectionType 映射 IncludeItemTypes，分页加载） | ✅ |
| 首页 | Jellyfin Web 推荐页 | 并发请求 `Items/Resume`（继续观看）、`Shows/NextUp`（接下来）、`Items/Latest`（最新添加） | ✅ |
| 搜索 | Jellyfin Web 搜索 | `GET /Items?SearchTerm=...`，新搜索取消旧请求 | ✅ |
| 详情页 | Jellyfin Web item 页 | `GET /Users/{userId}/Items/{itemId}`，剧集加载 `Shows/{seriesId}/Seasons`、`/Episodes` | ✅ |
| 播放器 | `src/player/PlayerComponent.cpp` + libmpv，前端桥接 `native/mpvVideoPlayer.js` / `mpvAudioPlayer.js` | `AVPlayer` + `AVPlayerViewController`（`PlayerSurface`），原生控件、画中画、AirPlay、Now Playing、后台音频；`POST /Items/{itemId}/PlaybackInfo` 协商直连/HLS 转码 | ✅ |
| 观影模式 | 桌面全屏 / 影院窗口 | `AVExperienceController`：窗口（embedded）、剧院（expanded）、多视图（multiview，系统可用时）、沉浸式（immersive，visionOS 26+），可自动恢复上次模式 | ✅ |
| 空间音频 | 系统音频栈 | `AVAudioSession.setIntendedSpatialExperience(.headTracked)` + `AVPlayerItem.allowedAudioSpatializationFormats`（可在设置中关闭） | ✅ |
| DeviceProfile | `native/nativeshell.js` 里 `getDeviceProfile()` | `DeviceProfileBuilder`：直连 mp4/mov/m4v（h264/hevc，aac/mp3/ac3/eac3/alac/flac）；其余走 HLS 转码（h264 + aac）；可关闭 HDR/杜比视界直连 | ✅ |
| 播放进度上报 | `mpvVideoPlayer.js` 调 `/Sessions/Playing`、`/Sessions/Playing/Progress`、`/Sessions/Playing/Stopped` | 同一套接口：开始 / 每 10 秒 / 结束与退出时上报 | ✅ |
| 音轨 / 字幕切换 | 播放器菜单设置 `AudioStreamIndex` / `SubtitleStreamIndex` | `PlaybackInfo` 带 `AudioStreamIndex` / `SubtitleStreamIndex` 重载流；选中字幕时强制转码，关闭字幕（`-1`）仍可直连 | ✅ |
| 离线下载 | `filedownload` 能力 | `URLSession` 下载原始文件（MP4/M4V/MOV 与常见音频），进度节流更新、取消/删除、本地续播进度持久化 | ✅ |
| 收藏 / 已播放 | Jellyfin Web 请求 | `POST/DELETE /Users/{userId}/FavoriteItems/{id}`、`/PlayedItems/{id}` | ✅ |
| 设置 | `src/settings/SettingsComponent.cpp`（`jellyfin-desktop.conf` 等） | `UserDefaults` + SwiftUI `Form`：直连开关、码率上限、HDR、空间音频、自动恢复观影模式/默认模式、窗口尺寸、服务器/账号信息 | ✅ |
| 图片加载 | Jellyfin Web / 本地缓存 | `/Items/{id}/Images/{Primary,Backdrop}`，带 `tag`、`maxWidth`、`api_key`；`ImageCache`（NSCache + 请求去重）与 64MB/256MB `URLCache` | ✅ |
| 多服务器 | `nativeshell.js` `multiserver` 能力 | 单服务器（切换服务器 = 退出后重新连接） | ⏳ |
| 本地文件导入 | `fileinput` 能力 | 暂不支持（visionOS 沙盒 + 系统文件选择器后续接入） | ⏳ |
| 外链打开 / 更新检查 | `openExternalUrl`、`updatePlugin.js` | 暂不支持（App Store 分发，后续可接 `openURL`） | ⏳ |
| 远程控制 | `remotecontrol`（Socket 接收遥控） | 暂不支持；系统级「媒体键 / Siri」后续接入 | ⏳ |
| 输入层 | `src/input/*`（SDL、键盘映射、Apple Remote、CEC、LIRC） | 不适用：visionOS 由系统处理眼动、捏合、虚拟键盘 | — |
| 全屏 / 显示管理 | `src/display/*`（X11/Win/OSX/RPI） | 不适用：visionOS 窗口/空间由系统管理 | — |
| 电源管理 | `src/power/*` | 不适用 | — |
| MPRIS / 托盘 / 任务栏 / CEF | `src/mpris`、`src/taskbar`、`src/ui` 窗口钩子 | 不适用 | — |
| 音频直通（passthrough） | libmpv + 系统音频栈 | AVPlayer 不支持 bitstream passthrough，由服务器转码 | — |
| 占位 / 字幕样式 | libmpv 能力 | 暂不支持，路线图见下 | ⏳ |

### 核心数据流

```
连接：用户输入地址 → GET /System/Info/Public → GET /Users/Public
登录：POST /Users/AuthenticateByName → { AccessToken, User }
浏览：GET /UserViews → GET /Users/{userId}/Items?ParentId=...
播放：POST /Items/{itemId}/PlaybackInfo
        ├─ 返回 TranscodingUrl → AVPlayer 播放 HLS (master.m3u8...)
        └─ 无 TranscodingUrl 且 SupportsDirectPlay → /Videos/{id}/stream.{ext}?Static=true
      AVPlayer 播放 → 周期上报 /Sessions/Playing/Progress → 退出 /Sessions/Playing/Stopped
离线：DownloadsView → DownloadStore 本地文件 → AVPlayer 直接播放
      （离线时进度写入本地 positions，联网时同步上报服务器）
```

### 接口与请求头

- 所有请求带 `Authorization: MediaBrowser Client="Jellyfin Vision", Device="Apple Vision Pro", DeviceId="<持久 UUID>", Version="1.0.0", Token="<token>"`
- 图片与流地址使用 `api_key=<token>` 查询参数
- 登录失败（HTTP 401/403）时清除本地会话并回到登录页；服务器不可达时保留缓存会话并进入离线模式

## 二、已实现的功能

1. 服务器地址连接（自动补 `http://` / 优先探测 `https://`，支持子路径）
2. 用户名密码登录、公开用户列表快捷选择、会话持久化与自动恢复、离线缓存会话、退出登录
3. 首页：继续观看 / 接下来 / 各媒体库最新添加（并发加载，失败/离线有明确提示）
4. 媒体库网格浏览 + 增量加载
5. 搜索（取消过期请求，避免结果乱序）
6. 详情页：海报、背景图、简介、评分、年份、时长；剧集 → 季 → 单集导航；收藏 / 标记已看；继续播放
7. 播放器独立窗口：HLS 转码或直连、续播定位、系统播放控件（画中画 / AirPlay / Now Playing）、音轨 / 字幕切换、进度上报、播完/退出上报
8. 观影模式与空间音频：窗口 / 剧院 / 沉浸式（visionOS 26+）/ 多视图（系统可用时），可自动恢复上次模式；头部追踪空间音频
9. 离线下载：详情页下载 MP4/M4V/MOV 或音频，下载管理（进度 / 取消 / 删除 / 离线播放），离线续播进度本地保存
10. 设置：服务器与账号信息、直连开关、最大码率、HDR 直连、空间音频、观影模式、播放窗口尺寸、退出登录
11. 图片缓存与首页并发请求等性能优化

## 三、后续路线图

- Quick Connect 登录（`/QuickConnect/Initiate`、`/QuickConnect/Connect`）
- 外挂字幕（`DeliveryUrl` + `AVPlayerItem` 外部字幕）与字幕外观设置
- 多服务器管理、Keychain 存储 token（当前存 `UserDefaults`）
- 本地文件导入（系统文件选择器）、直播电视（Live TV）
- 后台下载（`URLSession` background configuration）
- 音乐播放队列、随机/循环
- 远程控制接收（`/Sessions/Capabilities/Full` + WebSocket）
- Siri / 系统媒体键（App Intents + `MPRemoteCommandCenter`）

## 四、目录结构

```
visionos/
├── README.md
├── JellyfinVision.xcodeproj/project.pbxproj
├── Config/
│   └── Info.plist                  # ATS 允许局域网 HTTP、本地网络用途说明、后台音频
└── JellyfinVision/
    ├── JellyfinVisionApp.swift     # @main，主窗口 + player 窗口，配置 URLCache
    ├── API/
    │   ├── JellyfinClient.swift    # REST API 客户端、URL 拼接与错误类型
    │   └── DeviceProfileBuilder.swift
    ├── Models/
    │   ├── JellyfinModels.swift    # BaseItemDto / MediaSourceInfo 等
    │   ├── PlaybackFormats.swift   # 直连 / 离线下载共用的支持容器列表
    │   └── PlayerPreferences.swift # 观影模式与播放窗口尺寸预设
    ├── Playback/
    │   └── PlaybackController.swift # 播放、转码协商、音轨/字幕、进度上报、观影模式、空间音频
    ├── State/
    │   ├── AppModel.swift          # 会话、设置、媒体库状态
    │   └── DownloadStore.swift     # 离线下载、下载索引、本地续播进度
    ├── Utilities/
    │   ├── Formatters.swift
    │   ├── ImageURL.swift
    │   └── ImageCache.swift        # 图片内存缓存 + 请求去重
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
        ├── DownloadsView.swift
        └── Components/
            ├── PlayerSurface.swift # AVPlayerViewController 封装
            ├── RemoteImage.swift   # 缓存图片视图 + PosterCard
            └── PosterGrid.swift    # PosterLink / PosterGrid
```

## 五、构建与运行

前置条件：

- macOS + **Xcode 16 或更新版本**（含 visionOS SDK）
- Apple Vision Pro 真机，或 Xcode 自带的 visionOS Simulator

```bash
open visionos/JellyfinVision.xcodeproj
```

1. 选择 `JellyfinVision` target → Signing & Capabilities → 选择你的 Team（真机需要，模拟器可跳过签名）
2. 选择 `Apple Vision Pro` 模拟器或已配对真机，⌘R 运行
3. 首次进入输入 Jellyfin 服务器地址（例如 `http://192.168.1.10:8096`），选择/输入用户名与密码登录

命令行：

```bash
xcodebuild -project visionos/JellyfinVision.xcodeproj \
  -scheme JellyfinVision \
  -destination 'generic/platform=visionOS Simulator' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

若 Xcode 版本对 SDK 名有差异（`xros` / `visionos`），在工程 Build Settings 中把
`SUPPORTED_PLATFORMS` 调整为 Xcode 提示的平台名即可（当前写的是 `xros xros-simulator`）。
工程使用 `PBXFileSystemSynchronizedRootGroup`，`JellyfinVision/` 下新增 Swift 文件会自动加入编译，无需手动改 `project.pbxproj`。

## 六、已知限制

- 已在 Xcode 27.3 / visionOS SDK 27.3（部署目标 visionOS 2.0）下通过 `xcodebuild` 模拟器目标编译验证；**尚未在 Apple Vision Pro 真机或模拟器上做运行时验证**（需要可用的 Jellyfin 服务器）
- 明文 HTTP 服务器依赖 `NSAppTransportSecurity.NSAllowsArbitraryLoads`（已写入 `Config/Info.plist`）；上架 App Store 时建议启用 HTTPS 或改为 `NSAllowsLocalNetworking`
- 直连仅覆盖 AVPlayer 原生支持的容器/编码（mp4/mov/m4v + h264/hevc）；MKV、DTS、PGS 字幕等由服务器转码为 HLS（h264 + aac）
- 字幕切换走「选中字幕即强制转码、关闭字幕（`-1`）可直连」策略，未实现独立外挂 VTT 字幕轨道
- 离线下载只支持 MP4/M4V/MOV 与常见音频容器；使用默认 `URLSession` 配置，应用挂起后不保证继续下载
- 多视图（multiview）仅透传系统能力，未实现自定义多窗口布局
- 离线时首页仅显示离线提示并可从下载页播放本地文件，暂不支持离线浏览详情页
- token 存在 `UserDefaults`，后续应迁移到 Keychain
- 许可证遵循仓库的 GPL-2.0
