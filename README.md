# Resonance

<p align="center">
  <strong>回响 · Resonance</strong><br />
  本地优先的跨平台 RSS 阅读器 · A local-first, cross-platform RSS reader.
</p>

<p align="center">
  <a href="#中文">中文</a> · <a href="#english">English</a> · <a href="https://github.com/CatalpaCute/Resonance/releases">下载 / Download</a>
</p>

<p align="center">
  <a href="https://github.com/CatalpaCute/Resonance/releases"><img src="https://img.shields.io/github/v/release/CatalpaCute/Resonance?display_name=tag" alt="Latest release" /></a>
  <a href="https://flutter.dev/"><img src="https://img.shields.io/badge/Flutter-3.41.9-02569B?logo=flutter&logoColor=white" alt="Flutter CI version" /></a>
  <img src="https://img.shields.io/badge/Release-Android%20%7C%20Windows%20%7C%20Linux-6C757D" alt="Automated release platforms" />
</p>

---

## 中文

### 项目简介

**Resonance（回响）** 是一款使用 Flutter 构建的本地优先 RSS / Atom 阅读器，面向桌面和移动端。它希望提供一个安静、可自定义的个人阅读工作台：集中管理订阅、获取更新、搜索文章、整理阅读状态，并以适合自己的排版阅读内容。

订阅、文章、阅读状态和偏好设置默认保存在设备本地，不注册账户也可以使用核心阅读功能。需要在设备之间迁移内容时，可以选择官方云或自托管 WebDAV 服务。云服务、自动云端上传及自动刷新默认关闭，由用户自行开启。

### 功能特性

#### 订阅与内容获取

- 添加、编辑、删除、重排订阅源；支持单独刷新及全部刷新。
- 支持 RSS / Atom 解析、订阅源图标、发布时间和作者信息。
- 支持网站 RSS / Atom 自动发现、OPML 选择性导入与导出；嵌套分组路径会保留在订阅数据中。
- 刷新请求具备并发上限、超时、响应大小上限和条件请求缓存。
- 处理常见字符编码、相对链接、懒加载图片，并将部分 iframe / 视频转换为可点击链接。
- 按时间浏览全部文章或指定订阅源；支持未读筛选。
- 本地全局搜索：匹配订阅名称、地址及文章标题、作者、摘要和已有正文，按相关性排序；桌面支持 `Ctrl + K` 聚焦搜索框。

#### 阅读与整理

- 已读 / 未读、收藏、稍后读及完成稍后读操作。
- 富文本与纯文本阅读，支持图片、代码块及打开原文链接。
- 阅读进度百分比及估算字符数；当前进度用于阅读时展示，并非跨会话书签。
- 多档字号、行距和桌面正文宽度设置。
- 桌面三栏工作区与聚焦阅读模式，可调整文章列表宽度、折叠侧栏。
- 移动端单栏 / 多栏布局及自适应、抽屉、Rail 导航模式。
- 多种主题（含 Material You 动态配色）、浅色 / 深色 / 跟随系统、列表密度、内容层次及模糊效果设置。
- 简体中文、繁体中文、English，支持跟随系统语言。

#### 自动刷新与通知

- 支持全部关闭、按订阅源开启、全部开启三种刷新模式；全部开启时使用全局间隔，按源开启时使用独立间隔。
- 提供 15 分钟至 7 天的预设间隔，新安装默认间隔为 3 小时（自动刷新仍需主动开启）。
- 按订阅源配置通知，支持按来源汇总、逐篇通知及精简通知；点击通知可进入对应内容。
- Android 使用 WorkManager 调度后台刷新，Windows 支持启用自动刷新后的托盘驻留，Linux 支持应用运行期间的定时刷新。

后台任务的实际执行时间取决于系统调度、网络、通知权限及电源管理策略，不保证精确到点执行。

#### 本地资料库与可选云服务

- SQLite/Drift 保存订阅、文章、阅读状态及设置；本地账户资料仍使用文件。
- 14 位身份码创建与登录、昵称、头像、退出登录，以及部分账户资料的离线补传。
- 官方云服务与私有 WebDAV 服务；可选择官方身份 + 私有内容，或在高级模式下将身份与内容均存放于私有服务。
- 手动上传 / 下载订阅、文章及相关阅读状态、头像；支持内容变更后的防抖自动上传及云端操作状态显示。

**当前同步边界：** 云端内容以集合快照上传，手动下载会替换本地订阅和文章，而非合并两台设备的修改。自动同步目前主要是自动上传，不是具备冲突解决的双向增量同步。恢复前请备份本地资料；妥善保管身份码与 WebDAV 凭据。退出登录不会清除本地资料库。

### 平台支持

| 平台 | 构建与发布 | 自动刷新 |
| --- | --- | --- |
| Android | Release APK（通用包及分 ABI 包） | 前台及 WorkManager 后台调度 |
| Windows | x64 Release ZIP | 应用运行及托盘驻留 |
| Linux | x64 Release ZIP | 应用运行期间 |
| HarmonyOS / OpenHarmony | HAP 工程骨架，需适配 SDK 手动构建 | 暂无专用刷新服务 |
| iOS / macOS / Web | 保留平台工程，未纳入正式发布流程 | 未承诺支持 |

各平台的通知、后台运行及插件能力可能不同。平台工程存在并不代表已通过完整的兼容性验证。

### 安装与使用

前往 [GitHub Releases](https://github.com/CatalpaCute/Resonance/releases) 下载对应平台的产物：Android 优先选择匹配设备架构的 APK，不确定时选择 universal；Windows 和 Linux 解压 ZIP 后运行应用（Linux 需要系统 GTK 等运行库）。

首次使用可直接添加 RSS / Atom 订阅地址并刷新文章，无需登录。在设置中调整阅读排版、主题、自动刷新、通知及云服务。

### 开发与构建

推荐使用与当前发布工作流一致的 Flutter **3.41.9**；Dart 随 Flutter SDK 提供，具体依赖约束以 [`pubspec.yaml`](pubspec.yaml) 和 `pubspec.lock` 为准。

```bash
git clone https://github.com/CatalpaCute/Resonance.git
cd Resonance
flutter pub get
flutter run
```

本地运行可不配置官方云。如需接入自己的官方云兼容服务：

```bash
flutter run --dart-define=OFFICIAL_CLOUD_BASE_URL=https://your-worker.example.com
```

检查与测试：

```bash
flutter analyze
flutter test
```

在相应的平台开发环境中构建：

```bash
flutter build apk --release
flutter build windows --release
flutter build linux --release
```

HarmonyOS / OpenHarmony 需要适配版 Flutter SDK：

```bash
flutter build hap --release --target-platform ohos-arm64
```

发布工作流由 `release.published` 触发，自动构建 Android（universal、arm64-v8a、armeabi-v7a、x86_64）、Linux x64 和 Windows x64 产物并上传至 Release；Android 构建包含测试步骤。正式发布需要配置 Android 签名 Secrets 和 `OFFICIAL_CLOUD_BASE_URL` 仓库变量。

相关文档：[自动发布](docs/github-actions-release.md) · [官方云配置](docs/official-cloud-release-variable.md) · [HarmonyOS 打包](docs/harmony-os-build.md)。

### 工程结构

```text
lib/
├── main.dart                 # 应用入口与平台服务初始化
└── src/
    ├── localization/         # 多语言与界面文案
    ├── models/               # 订阅、文章、设置、账户等模型
    ├── services/             # RSS、JSON 存储、刷新、通知及云服务
    ├── state/                # ReaderController 与应用状态
    ├── theme/                # 主题与视觉系统
    ├── ui/                   # 响应式工作区、页面及组件
    └── utils/                # 全局搜索、阅读进度计算
test/                        # 单元及 Widget 测试
docs/                        # 构建与发布文档
.github/workflows/           # GitHub Release 构建
```

技术栈：Flutter / Dart、`http`、`xml`、`flutter_widget_from_html_core`、`path_provider`、`url_launcher`、`dynamic_color`、`window_manager`、`tray_manager`、`workmanager`、`flutter_local_notifications`、`file_selector`、`image`。

### 后续方向

以下是尚未完成的能力或建议继续完善的方向，不代表已确定的发布日期：

- 更完善的新手引导和内容管理。
- 全文内容提取（当前阅读器主要展示订阅源提供的内容）。
- 本地存储可靠性、历史文章管理和大规模资料库性能。
- 云端双向增量同步、冲突处理及凭据安全存储。
- 更多实机兼容性验证与发布质量保障。

欢迎通过 [Issues](https://github.com/CatalpaCute/Resonance/issues) 提交问题和建议。

---

## English

### Overview

**Resonance** is a local-first RSS / Atom reader built with Flutter for desktop and mobile. It is designed as a quiet, customizable personal reading workspace: manage subscriptions, fetch updates, search articles, organize reading states, and read with your preferred typography.

Subscriptions, articles, reading states, and preferences are stored on the device by default. Core reading features do not require an account. Official cloud and self-hosted WebDAV services are optional for transferring content between devices. Cloud services, automatic cloud uploads, and automatic feed refresh are disabled by default.

### Features

#### Subscriptions and discovery

- Add, edit, remove, reorder, and refresh individual feeds or all feeds.
- RSS / Atom parsing, source icons, publication dates, and authors.
- Website RSS / Atom discovery, selective OPML import/export, and preservation of nested OPML group paths.
- Bounded concurrent refreshes, request timeouts, response-size limits, and conditional request caching.
- Common character encodings, relative links, lazy-loaded images, and clickable placeholders for some iframe / video embeds.
- Chronological article lists, source-specific views, and unread filtering.
- Local global search across source names and addresses, article titles, authors, summaries, and available body text, with relevance ranking. Press `Ctrl + K` to focus desktop search.

#### Reading and organization

- Read / unread states, starred articles, read-later lists, and a read-later completion action.
- Rich-text and text-only reading, images, code blocks, and original article links.
- Reading percentage and estimated character counts; progress is displayed during reading rather than stored as a cross-session bookmark.
- Adjustable font size, line height, and desktop content width.
- Desktop three-pane workspace and focused reader, resizable article list, and collapsible sidebar.
- Mobile single-pane / multi-pane layouts, adaptive navigation, drawer, and rail modes.
- Multiple themes (including Material You dynamic color), light / dark / system appearance, list density, content surface, and blur settings.
- Simplified Chinese, Traditional Chinese, English, and system language selection.

#### Automatic refresh and notifications

- All-off, per-source, and all-on refresh modes, with global intervals in all-on mode and individual intervals in per-source mode.
- Preset refresh intervals from 15 minutes to 7 days, with a 3-hour default on new installations (refresh remains opt-in).
- Per-source notifications, source summaries, per-article notifications, and minimal notifications, with navigation to the corresponding content.
- Android WorkManager background scheduling, Windows tray operation when automatic refresh is enabled, and Linux refresh while the app is running.

Actual background execution depends on OS scheduling, network access, notification permissions, and power management; exact timing is not guaranteed.

#### Local library and optional cloud services

- SQLite/Drift persistence for feeds, articles, reading states, and settings; account profiles remain file-based.
- 14-character identity codes, profile names, avatars, sign-out, and deferred synchronization of some account changes made offline.
- Official cloud or private WebDAV; official identity with private content, or private identity and content in advanced mode.
- Manual upload and download of feeds, articles with reading states, and avatars; debounced automatic content uploads and cloud operation status.

**Current synchronization limits:** Cloud content is uploaded as collection snapshots. Manual downloads replace local feeds and articles rather than merging independent changes from multiple devices. Automatic synchronization is primarily automatic upload, not conflict-aware bidirectional incremental sync. Back up local data before restoring, protect your identity code and WebDAV credentials, and note that signing out does not erase the local library.

### Platform support

| Platform | Build and distribution | Automatic refresh |
| --- | --- | --- |
| Android | Release APKs (universal and ABI-specific) | Foreground and WorkManager background scheduling |
| Windows | x64 release ZIP | While running, including tray mode |
| Linux | x64 release ZIP | While the app is running |
| HarmonyOS / OpenHarmony | HAP scaffold; manual build with adapted SDK | No dedicated refresh service |
| iOS / macOS / Web | Project scaffolds; not in the formal release workflow | Not guaranteed |

Notification, background execution, and plugin capabilities differ by platform. A platform scaffold does not imply complete compatibility testing.

### Installation and usage

Download the appropriate artifact from [GitHub Releases](https://github.com/CatalpaCute/Resonance/releases). On Android, select the matching ABI or the universal APK. On Windows and Linux, extract the ZIP and run the application (Linux requires system runtime libraries such as GTK).

Add an RSS / Atom feed URL and refresh articles to get started without signing in. Use Settings to configure typography, themes, refresh, notifications, and optional cloud services.

### Development and builds

Use Flutter **3.41.9** to match the current release workflow. Dart is included in Flutter; see [`pubspec.yaml`](pubspec.yaml) and `pubspec.lock` for dependency constraints.

```bash
git clone https://github.com/CatalpaCute/Resonance.git
cd Resonance
flutter pub get
flutter run
```

Local development does not require official cloud configuration. To use a compatible official cloud endpoint:

```bash
flutter run --dart-define=OFFICIAL_CLOUD_BASE_URL=https://your-worker.example.com
```

Checks and tests:

```bash
flutter analyze
flutter test
```

Build on the appropriate host environment:

```bash
flutter build apk --release
flutter build windows --release
flutter build linux --release
```

HarmonyOS / OpenHarmony requires an adapted Flutter SDK:

```bash
flutter build hap --release --target-platform ohos-arm64
```

The `release.published` workflow builds Android APKs (universal, arm64-v8a, armeabi-v7a, x86_64), Linux x64 and Windows x64 archives, and uploads them to the Release. The Android build includes a test step. Formal releases require Android signing secrets and the `OFFICIAL_CLOUD_BASE_URL` repository variable.

Documentation: [Release automation](docs/github-actions-release.md) · [Official cloud configuration](docs/official-cloud-release-variable.md) · [HarmonyOS packaging](docs/harmony-os-build.md).

### Project structure and technology

See the project tree in the Chinese section above. The app uses Flutter / Dart with `http`, `xml`, `flutter_widget_from_html_core`, `path_provider`, `url_launcher`, `dynamic_color`, `window_manager`, `tray_manager`, `workmanager`, `flutter_local_notifications`, `file_selector`, and `image`.

### Future directions

These capabilities are not complete or are areas for further improvement; they do not imply a committed release date.

- Improved onboarding and content management.
- Full-text extraction (the current reader primarily displays feed-provided content).
- Local storage reliability, article retention, and performance with large libraries.
- Bidirectional incremental cloud synchronization, conflict resolution, and secure credential storage.
- Further device compatibility testing and release quality assurance.

Feedback and bug reports are welcome via [Issues](https://github.com/CatalpaCute/Resonance/issues).
