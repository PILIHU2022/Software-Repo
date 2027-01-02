# BaiduNetGo 迁移记录

2026-12：BaiduNetGo 从“`pengstem/baidunetgo` 上游补丁队列”迁移为本仓库内的完整源码项目。
当前迁移方向（2027-01 用户指令更新）：Android 为 Kotlin + Jetpack Compose Material 3 Expressive +
Go 核心；桌面端（Linux 与 Windows）统一用 Flutter 界面渲染并移除 MyGo，允许把 Android
Compose 的页面功能迁移到 Flutter，但布局改为桌面宽屏/多栏布局。

## 架构

- **Android（最终目标）**：`android/` 下的 Kotlin + Jetpack Compose Material 3 Expressive
  客户端。Go 核心以 `libbngcore.so`（`-buildmode=c-shared`）运行，Kotlin 通过薄 JNI
  （`goapi/GoCore`、`BngApi`）启动并通过本机 HTTP/JSON + SSE 通信。K3 完成后：
  `GoCoreRuntime`、`GoSettingsStore`、`SettingsMapper` 已接入；设置、备份、文件、传输、
  查重、分享与登录均通过 Go 核心完成。`:core`、BouncyCastle、`material-icons-extended`
  与 `material-icons-core` 已删除；界面图标全部为 61 个 Mage Icons（Apache-2.0，
  https://mageicons.com/）资源 drawable（`android/app/src/main/res/drawable/mage_*.xml`，
  `ui/icons/MageIcons.kt`），许可与逐图标来源在 `android/app/src/main/assets/licenses/mage-icons/`。
  平台能力（WorkManager、前台服务、通知、Keystore、SAF、MediaStore、Media3、启动图标）保留。
- **Flutter**：`flutter/` 为 Linux（`flutter/linux/`）与 Windows（`flutter/windows/`）桌面
  界面，并保留 Android 功能对等参照（`flutter/android/`，CI 不构建）。工具箱页面与文件类型
  筛选、新建文本文件、自动优化测速等能力从 Android 端功能设计迁移而来，布局采用宽屏侧栏、
  多列网格和主从面板。
- **Windows 桌面**：Flutter 桌面（`baidunetgo.exe` + `bngcore.dll`），由
  `scripts/build-baidunetgo-flutter.sh --windows-only` 在 Windows 构建机上打包为
  `BaiduNetGo-<version>-windows-amd64.zip`。原 MyGo 入口（`app/`、`main.go`、`mygo.json`、
  `capture.go`、`selftest.go`、`automation.go`、`tools/release` 与
  `scripts/build-baidunetgo-mygo.sh`）已删除，`go.mod` 移除 `egoist/mygo` 依赖，
  `go.sum` 同步清理 `egoist/mygo` 校验和，并移除仅由旧 MyGo `main.go` 引用的
  `internal/fontconfig` 包，核心网络代理由 `internal/netproxy` 提供。
- **Go 核心**：`internal/service` + `internal/webapi`，只监听本机，提供 HTTP/JSON + SSE。
  `cmd/bngcorelib` 编译为 `libbngcore.so`（Linux/Android）或 `bngcore.dll`（Windows），Flutter 通过 dart:ffi、Kotlin 通过薄 JNI 加载；
  `cmd/bngcore` 可独立运行，用于调试和脚本调用。`Config.Background` 会关闭核心自己的备份
  定时器，由 Android WorkManager/前台服务驱动；`BngStart`/`nativeStart` 与
  `BngStop`/`nativeStop` 使用引用计数，`/api/backup/run` 的 `background` 请求受网络/省电
  门控并在冲突时静默跳过。
- **协议层**：`internal/baidu` 以 `github.com/qjfoidnh/BaiduPCS-Go/baidupcs` 为底层；
  `internal/pcsport` 保留上传流程适配。Batch A/B 后回收站、分享（创建/列表/取消/密码）、
  离线下载、文件操作（Mkdir/Rename/MoveAs/CopyAs/Delete）、List、Search、Quota 已用
  baidupcs，fake 网盘补齐 PCS 端点；语义变化与风险见下。
- **构建**：仓库根 `scripts/` 与 `.github/workflows/baidunetgo.yml` 负责构建、签名、打包和
  发布：Linux 桌面 `build-baidunetgo-flutter.sh --linux-only`，Windows 桌面
  `build-baidunetgo-flutter.sh --windows-only`，Android `build-baidunetgo-kotlin.sh`；本目录 `tools/` 提供
  单独构建 Go 核心的脚本。旧 `build-baidunetgo.sh`、`build-baidunetgo-android.sh`、
  `build-baidunetgo-arch.sh` 已删除。CI 不构建 Flutter Android。

## 许可

- 组合作品按 **GPL-3.0** 分发，见 [`LICENSE`](../LICENSE)。
- 上游 BaiduNetGo（`pengstem/baidunetgo`）采用 Apache-2.0，版权归 pengstem。
- BaiduPCS-Go（`qjfoidnh/BaiduPCS-Go`）采用 Apache-2.0；其依赖 `baidu-tools` 与 `Baidu-Login` 采用 GPL-3.0，Go 核心链接了它们，因此整个组合作品按 GPL-3.0 分发。
- Mage Icons（https://mageicons.com/，Apache-2.0；Kotlin Android 客户端界面图标，61 个，来源与许可在 `android/app/src/main/assets/licenses/mage-icons/`）、Flutter/Dart（BSD-3-Clause）、package:ffi（BSD-3-Clause）等第三方声明见 [`NOTICE`](../NOTICE)。

## 迁移阶段

- **K1（完成）**：设置与核心接入——Kotlin 通过 `goapi/`、`GoCoreRuntime`、
  `GoSettingsStore`、`SettingsMapper` 使用 Go 核心与 `settings.json`。
- **K2（完成）**：备份、SAF、前台服务（FGS）与 WorkManager 接入 Go 核心；Go 核心后台模式
  配合平台调度，WorkManager 长任务使用前台通知，手动服务处理 Android 15 `onTimeout`。
- **K3（完成）**：文件、传输、查重、分享、登录已迁移到 Go 核心；`:core`、BouncyCastle、
  `material-icons-extended` 与 `material-icons-core` 已删除。Kotlin 侧界面图标随后改为
  61 个 Mage Icons 资源 drawable（`android/app/src/main/res/drawable/mage_*.xml`，
  `ui/icons/MageIcons.kt`），许可与逐图标来源在
  `android/app/src/main/assets/licenses/mage-icons/`（Apache-2.0）。
- **K4（完成）**：Kotlin 客户端补齐功能对等——WebView 手机号
  登录、应用内 APK 下载与 `PackageInstaller` 更新安装、文件写操作（重命名/移动/复制/删除/
  撤销/下载/分享/冲突策略/上传文件夹）、更多页（分享/回收站/离线下载/打开分享并转存）、传输页实时队列
  与备份暂停/继续/取消/逐文件控制、应用内预览（图片/音频/PDF/文本/视频/tooLarge）、设置页
  （传输/网络与省电/外观/下载位置与 SAF 复制/更新地址/强调色）与流量下最低画质，以及备份
  暂停不再被记为“已取消”。`:core`、BouncyCastle、`material-icons-extended` 与 `material-icons-core` 保持删除。
  K4 改动已随 `0.16.1.17.6`–`.9` 构建并纳入真机验证（最终 `.9` 复核分享修复与安全文案；未 live 验证项见下）。
- **K5（完成）**：收尾——Kotlin 客户端补齐网络/省电判断（`NetworkUi`/`AppUiState.network`、
  `backupAutoBlocked`，10 秒轮询，重新可见、打开视频与手动备份前刷新，设置页「当前网络」行，
  备份页自动备份被阻止提示）；消费 Go 核心 SSE `notice` 事件（显示「已继续 N 个未完成的传输，
  从断点接着传」等提示）；界面图标全部改为 Mage Icons，删除 `ui/icons/AppIcons.kt` 与
  `material-icons-core` 依赖。

## 遗留与待办

- **回归验证**：2026-12-26 最终验证（Kotlin APK `0.16.1.17.6`–`.9`，最终安装 `0.16.1.17.9`，`versionCode=161170009`）：
  `go vet`/`go test ./internal/... ./cmd/...`/`go build ./...`、`flutter test`（203 项）、Kotlin `:app:testDebugUnitTest`（162 项，0 失败，1 跳过）、版本脚本（75 项）与桌面/Android feed 脚本（5/4 项）、Flutter Linux / Kotlin APK 构建均通过（历史记录）；Kotlin 静态检查与 XML/JSON 校验通过。
  OnePlus PJF110（Android 15，无线 ADB）真机用真实账号合计覆盖：文件浏览/搜索、上传文件夹、预览（文本/图片缩放/PDF 两页/音频播放）、重命名、下载、复制到根目录、移到回收站、还原、创建分享（自动生成 4 位提取码并拼入链接）、打开分享链接并显示内容、取消分享、传输页、备份/查重页加载、设置页与关于/帮助安全文案；未执行完整备份运行、保存到网盘（转存）、离线下载任务与应用内 APK 更新，也未做自动化真机 UI 端到端测试。
  验证中发现并修复：创建分享时百度拒绝空提取码（`pwd length param error`）→ 空密码自动生成 4 位提取码并拼入返回链接，`OpenShare` 兼容 `?pwd=`；分享列表把 `expiredTime` 当绝对时间导致到期日错误并误标“已失效”→ 按剩余秒数换算并识别 `expiredType=-1`；关于/登录/帮助页的 Keystore 文案改为 Go `session.enc` + JSON 实际实现；清理设置页两处编译警告。
  已知限制：彻底删除回收站测试项被百度安全验证拦截（errno 132），测试文件夹与测试图片留在回收站待手动清理；从“更多”还原后文件页需手动刷新（Flutter 的 `restoreRecycle` 也只重读回收站）；分享列表“复制链接”不带提取码（创建弹窗链接带提取码，Flutter 列表同样只复制短链）。
- **Flutter Android 参照**：源码暂留用于功能对等参考，CI 不构建；迁移完成后移除。
- **旧数据不迁移**：旧 Kotlin 的 `*.json.enc`（settings/session/passphrase/pgp-keys 等）不迁移，用户接受升级后重新登录/重设；旧 `settings.json.enc` 已不再读写，文件与 Keystore alias 暂留作回退参考。Go 数据文件 `session.enc`、`settings.json`、`backup-state.json`、`transfers.json` 必须兼容当前 Flutter APK。
- **协议语义风险**：文件操作改为同步（不再等待异步任务，批量部分失败未解析）；Search 单次请求、无分页且只返回文件（无目录）；List 走 `/api/list`，可能缺缩略图/分类；Quota 数值可能与 web 不同；真实账号已在真机验证浏览/列表/回收站/查重，以及上传、重命名、下载、复制、删除、还原、创建/取消分享等写入类操作；完整备份运行、转存、离线下载任务与应用内 APK 更新尚未 live 验证。仍自研 Web API：User/LoginInfo、视频清晰度、扫码登录、分享打开与转存、Fetch/ProbeUpload、流式传输等（上传与下载直链由 baidupcs/pcsport 适配；以源码实际为准）。
- **Windows / MyGo 退役**：桌面端已由 MyGo 统一替换为 Flutter 渲染；旧 MyGo 自更新器随 `mygo.json` 和 `main.go` 一并移除，不再连接上游签名更新源。Windows 更新统一走桌面 `update.json` feed 的 `windows-amd64` zip：应用内下载后由用户解压覆盖安装目录。
- **Go module path**：已改为 `github.com/PILIHU2022/Software-Repo/desktop/baidunetgo`（Go 导入与 `-X` 路径同步）；Android applicationId 仍保留 `com.pengstem.baidunetgo`，避免破坏覆盖升级。Kotlin 关于页的 `settings_github_url` 指向 BaiduPCS-Go（`https://github.com/qjfoidnh/BaiduPCS-Go`），`settings_patch_note` 与 `settings_build_base_desc` 声明基于 BaiduPCS-Go（Apache-2.0）并写明 GPL-3.0，不再声称是上游补丁版；版本号与 Build 号分两行显示（`VersionTag`），避免在窄处折行。
- **更新 feed 暂为旧队列发布内容**：`desktop/baidunetgo/update.json`（桌面 `0.10.0.97`）与 `fdroid/baidunetgo/update.json`（Android `100097055`）仍是迁移前最后一次发布的版本与「含 97 个补丁 / 基于上游 3a45260」的说明；下一次 CI 发布由 `scripts/baidunetgo-feed.py`、`scripts/baidunetgo-android-feed.py` 依据构建信息重新生成并提交，不要手工改写成新版本号。旧版本号低于当前 `VERSION.REVISION`（`0.16.1.17`），不影响应用内「已是最新」的判断。
- **文档**：`docs/development.md` 已更新为当前 Flutter 桌面 / Kotlin Android + Go 核心的开发/发版说明；`docs/course/` 是历史课程材料，保留作历史参考。
