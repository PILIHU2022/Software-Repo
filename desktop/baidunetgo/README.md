<p align="center"><img src="flutter/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="96" alt="BaiduNetGo 图标"></p>
<h1 align="center">BaiduNetGo</h1>
<p align="center">百度网盘客户端：Linux 桌面用 Flutter，Windows 桌面用 MyGo，Android 最终为 Kotlin + Jetpack Compose（Material 3 Expressive）；Go 无头核心通过薄 JNI 与本机 HTTP/JSON + SSE 提供能力，网盘协议层基于 BaiduPCS-Go 的 baidupcs。</p>
<p align="center"><strong>许可证 GPL-3.0</strong> · <a href="#构建与开发">构建与开发</a> · <a href="CHANGELOG.md">更新日志</a> · <a href="NOTICE">第三方声明</a></p>

![浅色模式下的模拟网盘，左侧为导航和容量，右侧为文件列表、搜索和上传入口](docs/screenshots/list.png)

| 自适应界面 | 网盘预览 | 断点续传 |
| --- | --- | --- |
| 宽屏用侧栏、窄屏用底部导航；列表和网格随时切换，支持深浅色和快捷键。 | 直接查看图片、文档和视频画面，按需读取内容。 | 分块下载、分片上传，断网后保留进度。 |

## 项目构成

`desktop/baidunetgo/` 是一个**完整源码**项目：Go 核心、Flutter Linux 桌面与 Android 对等参照、MyGo Windows 桌面、Kotlin/Compose Android 客户端、构建工具和文档都在本仓库内，不再依赖 `pengstem/baidunetgo` 上游仓库或补丁队列。

| 路径 | 内容 |
| --- | --- |
| `flutter/` | Flutter 界面：Linux 桌面（`flutter/linux/`）为正式桌面目标；`flutter/android/` 保留作 Android 功能对等参照，CI 不再构建。 |
| `app/`、`main.go`、`mygo.json`、`resources/`、`tools/release`、`tools/appicon` | MyGo Windows 桌面实现与打包资源。 |
| `internal/service`、`internal/webapi` | Go 无头核心与仅监听本机的 HTTP/JSON + SSE API。 |
| `cmd/bngcorelib` | 把 Go 核心编译成 `libbngcore.so`（`-buildmode=c-shared`），Flutter 通过 dart:ffi、Kotlin 通过薄 JNI 加载并启动，再通过本机 HTTP/JSON + SSE 与核心通信。 |
| `cmd/bngcore` | 独立运行的无头核心，用于调试和脚本调用。 |
| `internal/baidu` | 网盘协议层。以 `github.com/qjfoidnh/BaiduPCS-Go/baidupcs` 为底层，baidupcs 没有对应接口或语义不同的能力保留自研 Web API。 |
| `internal/pcsport` | 移植自 BaiduPCS-Go 的上传流程。 |
| `internal/backup`、`internal/pgp`、`internal/dedup`、`internal/stream`、`internal/pdf`、`internal/updates` | 备份与 OpenPGP（RFC 9580）加解密、查重、流式读取、PDF 渲染、更新检查等核心能力。 |
| `android/` | Kotlin/Compose Android 客户端，最终 Android 目标：通过 `goapi/`（`GoCore`、`BngApi`）、`GoCoreRuntime`、`GoSettingsStore`、`SettingsMapper` 接入 Go 核心；设置、备份、文件、传输、查重、分享与登录均走 Go 核心。`:core`、BouncyCastle、`material-icons-extended` 与 `material-icons-core` 已删除。界面图标为 61 个 Mage Icons（Apache-2.0，https://mageicons.com/）资源 drawable：`android/app/src/main/res/drawable/mage_*.xml`、`ui/icons/MageIcons.kt`，许可与逐图标来源在 `android/app/src/main/assets/licenses/mage-icons/`。WorkManager、前台服务、通知、Keystore、SAF、MediaStore、Media3、启动图标等平台能力保留。 |
| `tools/` | 单独构建 Go 核心（`build-bngcore-desktop.sh`、`build-bngcore-android.sh`）以及 MyGo 的 `release`、`appicon` 工具。 |
| 仓库根 `scripts/`、`.github/workflows/` | 构建、签名、打包与发布流程。 |

协议层直接复用 baidupcs 的客户端构造、下载直链、上传、分享签名、MD5 解密和贴吧 uid 等能力。Batch A/B 之后，回收站、分享（创建/列表/取消/密码）、离线下载、文件操作（Mkdir/Rename/MoveAs/CopyAs/Delete）、List、Search、Quota 已改用 baidupcs，fake 网盘补齐了 PCS 端点。语义变化与风险：文件操作改为同步（不再等待异步任务，批量部分失败未解析）；Search 单次请求、无分页且只返回文件（无目录）；List 走 `/api/list`，可能缺缩略图/分类；Quota 数值可能与 web 不同；真实账号已在真机验证读取类操作与主要写入类操作（上传、重命名、下载、复制、删除、还原、创建/取消分享）；完整备份运行、打开分享后转存、离线下载任务与应用内 APK 更新尚未 live 验证。仍由 `internal/baidu` 的自研 Web API 实现：User/LoginInfo、视频清晰度、扫码登录、分享打开与转存、Fetch/ProbeUpload、流式传输等（上传与下载直链由 baidupcs/pcsport 适配；以源码实际为准）。

## 功能

- **登录**：扫码登录、手机号登录（应用内 WebView 打开百度官方登录页并保存 Cookie）和粘贴 Cookie；开发时可用内置模拟网盘。
- **文件**：浏览、整盘搜索、列表/网格切换、排序、缩略图、上传、下载、新建文件夹、重命名、移动、复制、删除、撤销、多选和拖拽框选。
- **预览**：图片、文本/Markdown/代码、PDF、视频和音频按需读取；PDF 支持缩放和页码跳转；桌面端没有内嵌播放器时把视频/音频交给系统播放器（mpv、VLC 等），Android 使用内置播放器。
- **传输**：分块下载、分片上传、断点续传、暂停/继续/取消、速度和进度显示。
- **备份**：把本地文件夹与 Android 相册按计划备份到网盘；冲突时可选择覆盖或跳过，支持按文件暂停/继续/取消。可用密码或收件人公钥把每个文件加密成 `.gpg`（OpenPGP，RFC 9580），并支持导入、生成密钥和签名；加密由 Go 核心内置的 `openpgp/v2` 完成，不再依赖 gpg 命令行，默认生成 PQC v6 密钥，可选 RSA-3072 或 Ed25519 兼容档。新文件可用 `sq` 或兼容 RFC 9580 的工具解密，旧 `.gpg` 仍兼容；详见[备份加密说明](docs/development.md#备份加密openpgp--sq)。
- **查重**：按文件大小和 MD5 分组，扫描后选择要删除的副本。
- **分享、回收站与离线下载**：创建/取消分享并复制链接，打开别人的分享链接并转存，回收站还原/彻底删除/清空，新建和管理离线下载任务。
- **设置与更新**：账号管理、外观与强调色、传输与网络/省电（Android）、备份概览、更新 feed 和版本信息。
- **平台差异**：Android 支持相册备份、下载到系统目录（SAF）、WorkManager/前台服务后台备份、通知、Keystore、MediaStore/Media3 与 APK 更新；桌面端支持快捷键、拖拽框选和系统播放器。

## 平台与安装

- **Android**：Kotlin/Compose 客户端（最终 Android 目标，已接入 Go 核心；主要流程已完成真机回归验证，未覆盖项见 [docs/MIGRATION.md](docs/MIGRATION.md)），包名 `com.pengstem.baidunetgo`。安装包由仓库根 `scripts/build-baidunetgo-kotlin.sh` 构建并签名；Flutter Android 源码保留作功能对等参照，CI 不再构建。
- **Linux 桌面**：Flutter 桌面包，运行目录内带 `libbngcore.so`，解压后运行其中的 `baidunetgo`；由 `scripts/build-baidunetgo-flutter.sh --linux-only` 构建，需要 Flutter Linux 的运行依赖（GTK 3 等）。
- **Windows 桌面**：MyGo 桌面包，由 `scripts/build-baidunetgo-mygo.sh` 构建；需要 `zip` 生成便携压缩包，加 `--installer` 时同时生成 NSIS 安装包，另需 `makensis`。
- **更新**：Linux 桌面（Flutter）在「设置 → 更新」里读取并可覆盖构建时内置的默认更新 feed；Android 端使用构建时写入 `BuildConfig.UPDATE_FEED_URL` 的 feed，也可在「设置 → 更新 → 更新地址」填一个 Android 格式的 feed（`versionCode`/`versionName`/`notes`/`apk`/`fdroid`）覆盖它，留空恢复默认；Android 可下载后交给系统安装，同包名同签名才能覆盖安装并保留数据。Windows 桌面（MyGo）的「关于 → 检查更新…」走 MyGo 自带 updater；当前 `mygo.json` 未配置 `updates`（避免指向上游签名版本），因此该功能不可用，Windows 更新请手动下载 Release 或 `update.json` 里的 `windows-amd64` zip。
- **发布渠道**：Android 安装包、Linux 桌面包与更新 feed 由仓库根的构建/发布流程产出，具体发布方式与版本说明以[仓库根 README](../../README.zh-CN.md)为准。

## 构建与开发

在仓库根目录运行：

```bash
# 构建 Linux 桌面 bundle（Flutter + Go 核心）
./scripts/build-baidunetgo-flutter.sh --linux-only

# 构建 Windows 桌面（MyGo；--installer 生成 NSIS 安装包）
./scripts/build-baidunetgo-mygo.sh --installer

# 构建 Android APK（Kotlin/Compose + Go 核心）
./scripts/build-baidunetgo-kotlin.sh

# 仅本地对等参考：Flutter 构建脚本仍可构建 Flutter Android APK
./scripts/build-baidunetgo-flutter.sh
```

脚本会读取本目录的完整源码：Flutter Linux 构建把 Go 核心交叉编译成 `libbngcore.so` 再交给 Flutter；Kotlin 构建同样先构建 Go 核心再运行 Gradle；MyGo 直接构建 Windows 桌面。具体参数和环境变量见脚本头部注释。只需要单独构建核心时，可以用 `tools/build-bngcore-android.sh` 或 `tools/build-bngcore-desktop.sh`。

桌面构建可用 `BNG_DESKTOP_FEED_URL` 设置默认更新 feed：Flutter Linux 与 MyGo 脚本都会把 `-X github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/updates.defaultFeed=<url>` 写入产物，MyGo 还会在构建后 grep 校验 Windows/Linux 二进制，CI 另做独立 grep 校验。该 feed 由 Flutter Linux 端经 Go 核心 API 读取；Windows MyGo 界面不消费它（见「平台与安装」的更新说明）。MyGo 与 Flutter Linux 都会拒绝不高于 `0.10.0.97` 的桌面版本。

本地调试核心：

```bash
BAIDUNETGO_FAKE=1 go run ./cmd/bngcore   # 启动无头核心和内置模拟网盘
go test ./...                            # Go 核心测试
cd flutter && flutter test               # Flutter 界面测试
cd android && ./gradlew :app:testDebugUnitTest --max-workers=12  # Kotlin 测试
```

Android 后台由 WorkManager/前台服务驱动：`Config.Background` 关闭 Go 核心自己的定时器，`BngStart`/`nativeStart` 与 `BngStop`/`nativeStop` 使用引用计数，`/api/backup/run` 的 `background` 请求受网络/省电门控并在冲突时静默跳过。

需要 Go 1.27.3 或更新版本；Linux 桌面构建需要 Flutter SDK（仓库根 `.toolchain/flutter` 是 vendored SDK）与 Flutter Linux 工具链（clang、cmake、ninja、pkg-config、GTK 3 开发包）；Windows 桌面构建需要 `zip`，`--installer` 需要 NSIS（`makensis`）；Android 构建需要 JDK 21、Android SDK/NDK。

开发与发版说明见 [docs/development.md](docs/development.md)；迁移记录见 [docs/MIGRATION.md](docs/MIGRATION.md)。

## 许可证

BaiduNetGo 组合作品按 **GPL-3.0** 分发，见 [LICENSE](LICENSE)。上游 BaiduNetGo 采用 Apache-2.0；BaiduPCS-Go 采用 Apache-2.0，其依赖 `baidu-tools` 与 `Baidu-Login` 采用 GPL-3.0，因此整个组合作品按 GPL-3.0 分发。第三方组件、版权声明与 GPL 传递依赖说明见 [NOTICE](NOTICE)。
