# Software-Repo 代理指南

本文件适用于整个工作区 `/home/Spark/Projects/GitHub_APPS`。用户的直接指令优先于本文件；
子目录中自带的 `AGENTS.md`（如 `mihon/AGENTS.md`、`desktop/baidunetgo-clone/AGENTS.md`）
在其目录内补充/覆盖技术约定，但涉及提交与推送时仍以本文件和用户当前指令为准。

> **BaiduNetGo 当前迁移约束（用户已确认，优先于下文历史描述）**
>
> - **Android 最终为 Kotlin + Jetpack Compose Material 3 Expressive + Go 核心**
>   （`libbngcore.so`，薄 JNI + 本机 HTTP/JSON + SSE），不再以 Flutter 作为 Android 目标。
> - **Flutter 当前保留 Linux 桌面与功能对等参照**；Flutter Android 最终移除，迁移完成前
>   不得删除其源码用于对等参考，但 CI 不应再构建 Flutter Android。
> - **Windows 桌面必须保持 Go/MyGo**；不得删除 `app/`、`main.go`、`mygo.json`、
>   `resources/`、`tools/release`、`tools/appicon` 等 MyGo 源码。
> - **Kotlin `:core`、BouncyCastle、material-icons-extended、material-icons-core 已删除**，
>   不得重新引入；界面图标全部使用 Mage Icons（`ui/icons/MageIcons.kt`，许可在
>   `android/app/src/main/assets/licenses/mage-icons/`）。Kotlin 平台能力
>   （WorkManager/前台服务/通知/Keystore/SAF/MediaStore/Media3/启动图标）必须保留。
> - **Go 文件格式优先**：`session.enc`、`settings.json`、`backup-state.json`、
>   `transfers.json` 必须兼容当前 Flutter APK；旧 Kotlin `*.json.enc` 不迁移。
> - **Go module path** 已改为 `github.com/PILIHU2022/Software-Repo/desktop/baidunetgo`。
> - 当前共享 WIP 已提交到私有 `sync` 分支（`main` 仍为 GitHub 基线；Kotlin 迁移代码已完成，
>   真实账号/设备回归验证待做）；默认禁止 `git commit/push`、发布或修改 `fdroid/`；仅允许按
>   “本机与 VPS 同步”一节在私有 `sync` 分支提交并推送 VPS，禁止推送 GitHub。
>   禁止顺手清理/还原 MyGo、Kotlin 或 Flutter Linux 源码。若你是并发写入者，看到本条后
>   不要再删除 MyGo 或继续把 Android 改回 Flutter；先与用户确认方向。

## 操作限制

除非用户在后续消息中明确说明，否则默认遵守：

- **构建、安装、测试不做阶段限制**（VPS 工作区除外，见“VPS 工作区判断”）：可以按任务需要
  运行 Gradle、`cmake`、`flutter`、`go build`、测试、lint、格式检查等。但只做与当前任务直接
  相关的最小验证，验证后向用户报告运行了什么、结果如何；不要顺手修复无关问题。需要下载
  SDK/依赖时，先确认它落在工作区内的可写目录（`.toolchain/`、`.cache/`、`.gradle-home/`
  等）且不会污染仓库。
- **默认不提交、不推送、不发布**：不要执行 `git commit`、`git push`、创建/更新远端分支、
  发布 Release、触发工作流或修改远端状态；只有用户明确要求时才做。**例外**：用户已确认的
  “本机与 VPS 同步”流程允许在私有 `sync` 分支提交并推送到 `vps` 远端；不得推送到 GitHub，
  也不得推送到其他分支。不修改 `fdroid/` 中已发布的 APK、签名索引和 build state，除非任务
  本身要求发布或用户明确允许。
- **不要写入真实密钥、token、证书口令或个人凭据**。仓库中的测试密钥见“安全边界”。
- **子智能体必须遵守本节全部限制**；委派消息中需重申“默认不提交/推送，验证仅限任务相关范围”。
- 当前工作区存在大量未提交/未跟踪内容（见“当前工作区状态”），不要顺手还原、清理或提交它们。

## VPS 工作区判断

开始任务前、尤其是执行任何构建或验证前，先判断当前工作区是否运行在 VPS 上：

- **显式标记优先**：用户明确说明是 VPS 工作区，或存在环境变量标记（如 `VPS=1`、`IS_VPS=1`、
  `DSH_ENV=vps`），或工作区根目录存在 `.vps-workspace` 文件时，按 VPS 工作区处理。
- **系统环境判断**：无本地桌面会话（`DISPLAY` 和 `WAYLAND_DISPLAY` 均未设置）、通过 SSH
  远程操作（`SSH_CONNECTION`/`SSH_CLIENT` 存在）、`systemd-detect-virt --vm` 返回虚拟机
  类型（kvm/qemu/xen/hyperv 等）、或 DMI/系统信息显示云厂商时，综合判断为 VPS 工作区。
- 不要仅因运行在容器中（如 `systemd-detect-virt` 返回 `container-*`）就判定为 VPS；本地开发
  容器不算。无法确定时先向用户确认，不要擅自编译。

**判定为 VPS 工作区时：仅编写代码，不编译、不构建、不测试、不运行 lint、类型检查、格式检查或
其他验证命令。** 为完成编辑而读取、搜索代码是允许的；结束时说明因 VPS 工作区未做本地验证。
若用户当次明确要求在 VPS 上编译，以用户当次指令为准。

## 本机与 VPS 同步（用户已确认）

- 本机根仓库的 `vps` 远端指向 VPS 的根仓库：
  `<vps-remote>`。本机通过 `git fetch vps`、
  `git push vps` 与 VPS 同步；VPS 不需要添加本机远端，也不需要访问 GitHub 或执行 `git push`。
- 共享同步分支为 `sync`；`main` 继续对应 GitHub `origin/main`。`sync` 是私有集成分支，
  不推送到 GitHub。
- **VPS 只写代码**：在 `sync` 分支编辑并提交，不编译、不构建、不测试、不运行 lint、类型检查
  或格式检查；不拉取或推送 GitHub。VPS 只需检出 `sync` 并确保能接受本机推送：仓库已配置
  `receive.denyCurrentBranch=updateInstead`，工作树干净时，本机推送会直接更新 VPS 的工作树。
- **VPS 完成代码后的 Markdown 交接**：完成代码、配置或补丁修改后，在仓库内新增一个 Markdown
  文件说明本次修改，路径使用 `docs/changes/YYYY-MM-DD-<topic>.md`；内容至少包含变更目的、
  修改文件清单、主要行为变化、实际运行的验证及结果（VPS 未运行验证时明确写明），以及
  “本机 agent 下一步”操作清单。该文件随 `sync` 提交，供本机 agent 获取。
- **告知本机 agent 下一步**：VPS 无法直接连接本机，须把下一步写入上述 Markdown 的
  “本机 agent 下一步”一节，并在最终回复中同步说明：本机 agent 应执行 `git fetch vps`，将
  `vps/sync` 合并进本地 `sync`，复核 diff 与变更说明，按任务需要完成编译、测试或回归；
  确认通过后再执行 `git push vps sync` 同步回 VPS。不得使用 `git push --force`，不得推送
  GitHub。
- **本机负责集成与验证**：本机负责 `git fetch origin` 获取 GitHub 上游最新更改，并
  `git fetch vps` 获取 VPS 的 `sync` 提交；把 `origin/main` 与 `vps/sync` 合并进本地 `sync`，
  解决冲突，按任务需要编译、测试后提交，再执行 `git push vps sync`。本机只向 VPS 推送
  `sync`，不向 GitHub 推送。
- **本机 agent 自动处理 VPS 交接**：本机每次 `git fetch vps` 后、合并之前，先检查
  `vps/sync` 相对本地 `sync` 新增或修改的 `docs/changes/*.md`（例如
  `git diff --name-only sync..vps/sync -- docs/changes/`），用 `git show vps/sync:<path>`
  读取其中的“本机 agent 下一步”，把该清单纳入本次同步任务；随后按上面的流程合并
  `origin/main` 与 `vps/sync`，按清单完成编译、测试或回归等验证，再 `git push vps sync`。
  本次没有新增 changelog 时，按常规同步流程处理。
- “本机 agent 下一步”不得超出本文件的权限：涉及向 GitHub 推送、发布 Release、修改 `fdroid/`
  发布物、操作其他远端或需要用户决策的事项，本机 agent 必须先向用户确认，不得自行执行。
- `docs/changes/*.md` 属于同步协议文档，可以随同步提交；不得写入密钥、token、个人凭据。
  若 VPS 本次没有提交任何改动，则不需要生成 changelog。
- 推送前 VPS 必须已提交其工作树改动；若 VPS 有未提交改动或在同步窗口内继续写入，
  `updateInstead` 会拒绝推送。此时本机应重新 fetch/合并后再推送，**不得使用
  `git push --force`**。
- 同步提交只包含源码、配置、补丁和文档；不得包含 `.eta/`、`.dsh-*`、构建产物、测试截图、
  未跟踪克隆或 `fdroid/` 发布物。
- 初始化已完成：本机已把当前共享 WIP 作为 `sync` 基线提交并推送，VPS 已检出 `sync`。
  VPS 若未检出 `sync`，本机仍可向 VPS 的 `sync` 分支推送，但 VPS 工作树不会自动更新。

## 项目定位

这是一个个人多项目工作区，主体是 *patchwork overlay*（补丁叠加）单仓库：

- 补丁队列：`apps/<app>/patches/*.patch`（expenses、screentime、fcitx5、gadgetbridge）以及
  `desktop/bitwarden/patches/`。上游源码不进入仓库，CI 每次拉取上游最新提交后按顺序重放补丁。
- 构建/发布自动化：`scripts/` 与 `.github/workflows/`，产物发布到签名 F-Droid 仓库、GitHub
  Release 或作为 workflow artifact。
- 完整源码项目：`dataark/`（Kotlin/Compose，独立 Gradle 工程）与 `desktop/baidunetgo/`（Go 无头
  核心 + Flutter Linux 桌面 + MyGo Windows 桌面 + Kotlin/Compose Android，GPL-3.0）。BaiduNetGo
  已迁移为完整源码，不再从上游拉取代码或重放补丁队列。工作区里还有 `quotadeck/`（Flutter）、
  `ReleaseDock/`（Kotlin/Compose）、`apps/stardew-companion-c/`（C + Python + pytauri）等独立应用，
  以及作为上游克隆存在的 `mihon/`。

README（`README.md` / `README.zh-CN.md`）中的计数、表格和 CI 描述可能滞后；**以目录、
`app.conf`、补丁队列和脚本的实际内容为准**（BaiduNetGo 以 `desktop/baidunetgo/` 的
`VERSION`/`REVISION`、`update.json` 与构建脚本为准）。

## 默认技术栈与设计

新项目、新模块和新前端默认采用以下技术栈；既有项目和上游补丁队列按各自现有栈维护，不因本约定
顺手迁移或重写：

- **默认语言**：C、Python、Kotlin。按场景选用：性能敏感/系统级用 C，脚本/工具/服务用 Python，
  Android 原生/服务端用 Kotlin。需要引入其他语言或框架时先询问用户。
- **前端**：使用 Flutter（新的桌面/移动/Web UI 项目默认 Flutter）；已有 Kotlin/Compose 等
  原生前端保持现状，除非用户明确要求迁移。
- **设计语言**：注重 Material 3 Expressive（MD3 Expressive）：Flutter 前端启用 Material 3，
  在配色、排版、形状、动效、组件状态和无障碍上遵循 Expressive 设计语言；不要退回 Material 2、
  旧式拟物风格或与整体不一致的自定义控件，也不要为此引入未经验证的重型 UI 框架。

## 当前工作区状态（截至本文件初始化时）

- 根目录 `AGENTS.md` 曾存在并被删除，本文件是按当前目录重新整理的版本。
- 工作区有未提交改动：`apps/basicsync/` 下的队列文件被删除（尚未提交），`dataark/` 有修改和新
  测试文件，`apps/expenses/patches/` 新增 0022–0027；`README.md`/`README.zh-CN.md`、工作流和
  `fdroid/metadata/` 仍提到 BasicSync。不要把这种不一致当作需要顺手“修复”的问题。
- 未跟踪但已存在于工作区的子项目：`quotadeck/`、`quotadeck_web_backup/`、`ReleaseDock/`、
  `mihon/`、`apps/stardew-companion-c/`。其中 `mihon/` 与 `ReleaseDock/` 是带嵌套 `.git` 的克隆
  （`ReleaseDock` 的 origin 为 `PILIHU2022/temp.git`，分支 `releasedock`）。
- 被 `.gitignore` 忽略的本地作者克隆：`apps/ScreenTime/`、`apps/RecurringExpenseTracker/`、
  `apps/fcitx5-android/`、`apps/BasicSync/`、`desktop/baidunetgo-clone/`。它们不是提交对象。
- BaiduNetGo 已迁移为完整源码项目：`desktop/baidunetgo/` 直接包含 Go 核心、Flutter Linux
  桌面与 Android 对等参照、Kotlin/Compose Android 客户端（最终 Android 目标，已接入 Go 核心，回归验证待做）、
  MyGo Windows 桌面、`VERSION`/`REVISION` 与 `update.json`；旧的
  `desktop/baidunetgo/patches/` 与 `app.conf` 已删除，旧的 `build-baidunetgo.sh`、
  `build-baidunetgo-android.sh`、`build-baidunetgo-arch.sh` 也已删除。
  `desktop/baidunetgo-clone/` 仍是被忽略的旧作者克隆，不再是工作流的一部分。
- `.cache/`、`dist/`、`.toolchain/`、`.dsh-tmp/`、`.scratch/`、`.research/`、`.gradle-home/`、
  `.gocache/`、`.gomodcache/`、`.gopath/` 等为本地生成物或工具链，不要提交。

## 目录与职责

| 路径 | 职责 |
| --- | --- |
| `apps/expenses/` | RecurringExpenseTracker 补丁队列（27 个补丁）与 `app.conf` |
| `apps/screentime/` | ScreenTime 补丁队列（11 个补丁）与 `app.conf` |
| `apps/fcitx5/` | Fcitx5 for Android 补丁队列（20 个补丁）与 `app.conf` |
| `apps/gadgetbridge/` | Gadgetbridge 补丁队列（9 个补丁）与 `app.conf` |
| `apps/basicsync/` | 工作区中已删除（未提交）；仓库历史与 CI 中仍有对应配置 |
| `desktop/baidunetgo/` | BaiduNetGo 完整源码（Go 核心 + Flutter Linux 桌面/Android 参照 + MyGo Windows 桌面 + Kotlin/Compose Android + `VERSION`/`REVISION` + `update.json`），GPL-3.0 |
| `desktop/bitwarden/` | Bitwarden 浏览器扩展/桌面端补丁队列（2 个补丁）、`app.conf`、`README.md` |
| `desktop/baidunetgo-clone/` | BaiduNetGo 旧作者克隆（嵌套 git，自带 `AGENTS.md`，被忽略；不再是工作流的一部分） |
| `dataark/` | 独立 Gradle 工程的完整应用源码（`dev.dataark.backup`），CI 刻意休眠 |
| `quotadeck/` | Flutter 原生客户端（Dart 包名 `quotadeck_flutter`），`scripts/`、`test/`、`dist/` |
| `quotadeck_web_backup/` | 已冻结的旧 Web/PWA 版备份，只用于对照或回退 |
| `ReleaseDock/` | Kotlin/Compose Android 应用（`dev.releasedock.app`），自带 Gradle wrapper、`keystore/`、`dist/` |
| `apps/stardew-companion-c/` | Stardew Valley 存档/Mod 管理器的 C 核心 + Python/pytauri 桌面端 |
| `mihon/` | Mihon 上游克隆（嵌套 git，自带 `AGENTS.md`/`CLAUDE.md`）；其规则在目录内适用 |
| `fdroid/` | F-Droid 仓库配置、元数据、签名索引与已发布 APK；不要手工伪造索引或发布物 |
| `scripts/` | 拉取上游、重放队列、构建、发布、feed 生成与回归测试脚本 |
| `signing/patchwork-test.jks` | 故意公开的测试签名密钥，不是秘密 |
| `docs/design/` | Expenses 的设计快照（历史资料，不是当前代码事实） |
| `.github/workflows/` | 各应用的独立流水线与共享的 `app-build.yml` |

`apps/<app>/app.conf` 是被 shell `source` 的配置文件，不是可执行脚本。修改时保持现有键名和
语义（`APP_ID`、`PROJECT_NAME`、`UPSTREAM_URL`、`UPSTREAM_BRANCH`、`PACKAGE`、`GRADLE_TASK`、
`VERSION_STYLE`、`SIGNING_STYLE`、`KEEP_ABIS`、`BUILD_ABI`、`SUBMODULES`、`STATE_FILE` 等）。

## 构建与验证

只在任务需要时运行；使用工作区内的工具链，避免污染系统或 `$HOME`（本环境 `$HOME` 可能只读）。
若判断为 VPS 工作区，按“VPS 工作区判断”只写代码，不运行任何构建或验证。

- **编译并行度固定为 12 线程**：凡支持并行度设置的编译/构建命令都显式使用 12 线程/worker，例如
  `make -j12`、`cmake --build ... --parallel 12`、`ninja -j12`、Gradle `--max-workers=12`、
  `MAKEFLAGS=-j12`、`CMAKE_BUILD_PARALLEL_LEVEL=12`；不要使用默认 CPU 核数或不设上限的并行。
  工具不支持并行度参数时保持其默认行为，不要为了凑数额外引入工具。
- **补丁队列 Android 应用**：`./scripts/build-app.sh <app> [--no-build]`；`--no-build` 只拉取、
  重放补丁并改写版本号。`ANDROID_HOME`、`ANDROID_USER_HOME`、`GRADLE_USER_HOME` 默认指向
  `<repo>/.toolchain/`。各应用的 SDK/NDK/系统包要求见 `app.conf` 与 README。
- **BaiduNetGo**：Linux 桌面 `./scripts/build-baidunetgo-flutter.sh --linux-only`（Flutter；
  默认模式仍可在本地构建 Flutter Android APK 作对等参照）；Windows 桌面
  `./scripts/build-baidunetgo-mygo.sh [--installer]`（MyGo）；Android
  `./scripts/build-baidunetgo-kotlin.sh`（Kotlin/Compose，脚本内先构建 Go 核心
  `libbngcore.so` 再签名）。`build-baidunetgo-flutter.sh` 另有 `--linux`、`--version-only`、
  `--out DIR`。旧的 `build-baidunetgo.sh`、`build-baidunetgo-android.sh`、
  `build-baidunetgo-arch.sh` 已删除。回归脚本：`scripts/test-baidunetgo-*.sh`（版本、桌面
  feed、Android feed）。桌面构建可用 `BNG_DESKTOP_FEED_URL` 内置默认 feed：MyGo 脚本自动
  追加 `-X` 到 `MYGO_LDFLAGS` 并在构建后 grep 校验，CI 另做独立校验；MyGo 与 Flutter Linux
  会拒绝不高于 `0.10.0.97` 的桌面版本。
- **Bitwarden**：`./scripts/build-bitwarden.sh`；Wayland 回归 `scripts/test-bitwarden-wayland.sh`。
- **发布/仓库**：`scripts/publish-fdroid.sh`、`scripts/check-upstream.sh`、`scripts/rebase-queue.sh`、
  `scripts/sync-patches.sh`、`scripts/update-readme.sh`。CI 通过 `app-build.yml` 复用。
- **dataark**：`dataark/gradlew`（独立工程）；CI `dataark.yml` 刻意休眠，见下。
- **quotadeck**：先 `source .toolchain/flutter-env.sh`（vendored Flutter 3.50.0，位于
  `.toolchain/flutter`），测试 `flutter test`；Android 构建 `./scripts/build_android.sh`，
  Windows 构建 `PowerShell ./scripts/build_windows.ps1`。CI 为
  `.github/workflows/quotadeck-flutter.yml`（当前未跟踪）。
- **ReleaseDock**：JDK 17+、Android SDK Platform 37.1、Build-Tools 37.0.0、Gradle wrapper 9.5.0；
  `./gradlew :app:assembleRelease :app:testDebugUnitTest :app:lintDebug`，APK 在
  `app/build/outputs/apk/release/app-release.apk`。
- **stardew-companion-c**：`bash scripts/run-tauri.sh`（开发运行）、
  `bash scripts/build-runnable.sh`（组装 `dist/stardew-companion-tauri/`）、
  `packaging/arch/build-pkg.sh`；环境与首次 venv 构建见 `docs/building.md`。
- **mihon**：其目录内 `AGENTS.md` 要求提交前运行 `./gradlew check`（Spotless、ktlint、lint、
  单元测试、数据库迁移检查）；不要跳过或禁用检查。它还有 AI 披露、提交格式、不代人发评论/
  开 PR 等规则，进入该目录工作前先读它。
- **验证范围**：允许运行测试和检查，但不要为了“顺手”跑全仓库构建；完成后报告实际运行的命令
  与结果（VPS 工作区按“VPS 工作区判断”不运行验证）。若无法运行必要验证，要向用户说明，
  不要假装通过。

## 页面测试与窗口关闭

测试软件页面/窗口时，关闭窗口必须按当前桌面/窗口管理器的匹配规则精确匹配目标窗口，不得使用
激进的关闭窗口方案：

- **禁止**：`pkill`/`killall`/按进程组杀应用、注销或重启桌面会话、`hyprctl dispatch
  killactive` 或不带匹配条件的 `kill`、`wmctrl -c` 按模糊标题关闭、`xdotool key Alt+F4` 或
  模拟全局快捷键关闭当前焦点窗口等可能误关其他窗口的方式。
- **先精确识别目标**：按桌面规则枚举窗口并确认唯一，记录窗口 ID/address、class/WM_CLASS、标题
  或 PID；例如 X11 用 `wmctrl -lx`、`xdotool search --class --name`，Hyprland 用
  `hyprctl clients -j` 及其窗口匹配规则（class/title/address/pid），Sway 用
  `swaymsg -t get_tree` 及其 criteria。
- **只关闭目标窗口**：使用该桌面支持的精确关闭方式，如 X11 `wmctrl -ic <id>`、Hyprland
  `hyprctl dispatch closewindow <match>`、Sway `swaymsg [criteria] kill`；优先使用窗口
  ID/address/唯一 PID 或唯一匹配，不要用标题子串或模糊匹配，也不要关闭用户已打开的其他窗口。
- 测试结束后核对窗口列表，确认只关闭了测试自己打开的窗口；无法唯一匹配时不要关闭，先向用户
  确认。

## 编辑约定

- 先读相关 `README`（含 `README.zh-CN.md`、子项目 README）、`app.conf`、现有补丁和脚本，再做
  最小、局部的修改。
- 保持现有文件风格、命名、注释密度和补丁提交信息风格；不要引入与当前任务无关的重构、重命名、
  格式化、依赖升级或目录整理。
- 不要提交上游源码、作者工作副本、构建产物、工具链目录或本地缓存。
- **补丁队列**：保持 `NNNN-description.patch` 的顺序和现有文件名；不要无故重新编号；遵循现有
  导出格式（`git format-patch` 生成：mail header、`From`/`Subject`/`Date`、diffstat、`-- `
  签名尾部完整）。Android 补丁应能从上游分支用 `git am -3` 应用。
  `upstream.txt` 由 CI 在重新锚定时更新，不要手工改动（`desktop/.build-state.json` 等同理）。
  版本修订位上限为 99：`scripts/build-app.sh` 检查的是 `PATCHWORK_REVISION`（默认是
  `apps/<app>` 的提交数，不是补丁文件数），超过 99 会拒绝构建；Bitwarden 没有 99 上限，但补丁
  数会写进版本名。
- **文档**：改 `README.md` 时同步考虑 `README.zh-CN.md`（两边都维护），避免只改一边造成漂移；
  `docs/design/` 是历史设计快照，不当作当前代码事实。
- **嵌套仓库**：不要把 `mihon/`、`ReleaseDock/` 等带 `.git` 的目录或本地克隆加入索引形成 gitlink；
  它们不是普通子目录。修改这些目录前确认用户意图，并遵守其自带规则。
- **不要顺手修复不一致**：如 README 计数、CI 描述或旧工作流与本目录现状不符，除非用户要求，
  否则只完成当前任务。
- **只跟踪补丁与配置，不跟踪源仓库**：当前仓库的 Git 跟踪内容中不得出现上游源仓库、上游完整
  源码克隆或嵌套 `.git`（包括 submodule/gitlink）。要改动上游应用，只能把格式化的 patch 提交
  到 `apps/<app>/patches/` 或 `desktop/<app>/patches/`（以及对应的 `app.conf`、脚本、文档）；
  上游仓库由 GitHub Actions 在工作流中按 `app.conf` 的 `UPSTREAM_URL`/`UPSTREAM_BRANCH`
  克隆最新 commit，rebase/重放补丁后再构建。本地作者克隆只放在被忽略或未跟踪的目录，或仓库
  之外；不要把完整上游源码 `git add` 进来。**例外**：`dataark/` 与 `desktop/baidunetgo/` 是
  已获用户确认的完整源码项目，可以继续以完整源码形式跟踪；除此之外不要再提交其他完整源码。

## 补丁生成与 GitHub Actions 自动化

所有针对补丁队列的新增/修改都必须满足“可复用补丁 + CI 自动 rebase 后构建”：

- **生成可复用补丁**：补丁必须从上游对应分支的完整历史导出，保持 `git format-patch` 风格
  （mail header、`From`/`Subject`/`Date`、diffstat、`-- ` 签名尾部完整），按
  `NNNN-description.patch` 顺序排列、每个补丁只做一件事；不要手工拼 diff，不要依赖本地作者
  克隆、未提交文件、绝对路径、工具链或二进制产物。导出前在最新上游上验证可 `git am -3`，
  冲突修复后重新导出整个队列并更新锚点。
- **由 CI 重放到最新上游**：补丁必须能直接交给 GitHub Actions 自动处理：拉取上游分支最新提交，
  先由 `scripts/rebase-queue.sh`（内部调用 `scripts/build-app.sh <app> --no-build`）重新锚定并
  导出队列，再基于最新上游构建、签名、校验和发布。工作流需 checkout 完整历史
  （`fetch-depth: 0`）以保证三方合并正确。
- **只从最新上游构建**：禁止绕过 rebase 直接在旧锚点上构建或发布；队列无法应用到最新上游时，
  CI 必须失败并开/评论 issue，保留旧发布物和旧状态，**不得静默回退到旧锚点或发布过期代码**。
  `upstream.txt`、`fdroid/.build-state.json`、`desktop/.build-state.json` 等锚点由脚本/CI 更新，
  不要手工写死上游 SHA。
- **工作流约定**：每个补丁队列应用使用自己的薄工作流（仅覆盖该应用目录的 `push` 路径过滤、
  定时任务和 `workflow_dispatch`），共享逻辑放在可复用的 `app-build.yml`（Android 补丁队列）
  或对应桌面工作流中；新增补丁队列应用时沿用 `app.conf` + `scripts/build-app.sh` +
  `app-build.yml` 的模式，不要另造一套构建/发布流程。只有构建和发布成功后才推进 10 天窗口并
  提交 `[skip ci]` 的队列/状态更新；失败时不得推进窗口。
- **新建 app 工作目录必须配套 Actions**：每次新建一个 app 工作目录，必须同时生成该应用的
  GitHub Actions 文件，至少包含以下两个职责：
  - **检查更新 action**：每 10 天轮询上游分支的 commit（GitHub cron 无法直接表达 10 天窗口，
    可用每日 cron + `.watch-state.json` 时间戳门控实现）；若上游有新 commit，则自动 rebase/合并
    补丁队列，随后触发该应用的构建 action（`workflow_dispatch`/`repository_dispatch` 或直接
    调用构建 workflow）；若上游没有变化，则保持静默：不提交、不触发构建、不创建通知或 issue。
  - **构建 action**：允许被检查更新 action 触发，同时在该应用对应工作目录有 commit 时自动
    触发（`push` 用 `paths` 限定到该目录及自身 workflow 文件），并支持手动
    `workflow_dispatch`；只有构建成功后才推进状态和发布物，失败不推进。
  - 独立源码应用（非补丁队列）若有上游，也按上面拆分为检查更新与构建两个 action；没有上游时
    仍需按目录 commit 自动触发的构建 action。
  - 现有 expenses、screentime、fcitx5、gadgetbridge 在 `app-build.yml` 中把 watch 与 build
    合并为一次运行，这是既有实现；新建应用按上述拆分执行，除非用户明确要求统一改造旧流程。
- **现有自动化**：expenses、screentime、fcitx5、gadgetbridge 走 `app-build.yml`；
  BaiduNetGo 走 `baidunetgo.yml`（完整源码，直接构建，不拉上游、不重放补丁）：push 到
  `desktop/baidunetgo/**`、Flutter/MyGo/Kotlin 构建脚本、feed 脚本或工作流自身时触发，另有
  `workflow_dispatch`；`test` 任务跑版本/feed 回归、`go vet`/`go test`/`go build ./...`、
  `flutter test` 与 Kotlin 单元测试，`desktop` 任务构建 Linux 桌面包（Flutter）与 Windows
  桌面包（MyGo），`android` 任务构建并签名 Kotlin APK；CI 不再构建 Flutter Android。
  Bitwarden 走 `bitwarden.yml`。
  `quotadeck/`、`ReleaseDock/`、`apps/stardew-companion-c/`、`mihon/` 是完整源码项目，当前
  不经过补丁队列；若用户要求把其中改动做成补丁，也按本节要求生成并接入对应自动化。

## 版本与发布不变量

没有明确任务时不要改动这些约定：

- **常规 Android 版本**：`versionCode = 上游 versionCode × 100 + PATCHWORK_REVISION`，
  `versionName = "<upstream>-patchwork"`。`PATCHWORK_REVISION` 默认是该 app 目录下的提交数
  （上限 99，可用环境变量覆盖），这样即使上游不变、仅修改本仓库配置也会产生新的可安装版本。
- **Fcitx5**：`VERSION_STYLE="build-logic"`，由 `build-logic/.../Versions.kt` 计算版本，
  `build-app.sh` 导出 `PATCHWORK_REVISION`/`BUILD_VERSION_NAME`（不直接改写 Gradle 文件）；
  上游 code 公式为 `(baseVersionCode × 10 + abiId) × 100 + PATCHWORK_REVISION`。
- **BasicSync**（脚本中仍有 `SIGNING_STYLE="basicsync"` / `VERSION_STYLE="pinned"` 分支）：
  上游从 `git describe` 推导版本，因此 `pinned` 方式固定版本，避免 5 位提交计数溢出；当前
  工作区队列已删除，恢复前先与用户确认。
- **BaiduNetGo**：完整源码版本方案，`desktop/baidunetgo/VERSION` 为 `MAJOR.MINOR.PATCH`，
  `REVISION` 为十进制修订号，两者手工递增。桌面（Linux Flutter、Windows MyGo）版本为 4 段
  `MAJOR.MINOR.PATCH.REVISION`（当前 `0.16.1.17`）；Android（Kotlin，Flutter Android 对等
  构建同公式）为 5 段：
  `VERSION_PART = MAJOR*1000 + MINOR*10 + PATCH`，
  `BASE = VERSION_PART*100 + REVISION`，
  `versionCode = BASE*10000 + BUILD_SEQ`，
  `versionName = MAJOR.MINOR.PATCH.REVISION.BUILD_SEQ`。
  当前 `0.16.1`/`17`、`BUILD_SEQ=1` 时为 `versionCode=161170001`、
  `versionName=0.16.1.17.1`；不再有补丁数或 99 上限。`BUILD_SEQ` 来自 `BNG_BUILD_NUMBER`
  （CI 用 `github.run_number`，本地用计数器），保证同签名下每次重建严格递增、支持无损覆盖安装；
  applicationId 仍为 `com.pengstem.baidunetgo`。已发布旧版 Android `100097055`
  （0.10.0-patchwork.55）、桌面 `0.10.0.97`，新版本必须更大。构建脚本为
  `build-baidunetgo-flutter.sh --linux-only`（Linux 桌面）、`build-baidunetgo-mygo.sh`
  （Windows 桌面，可加 `--installer`）、`build-baidunetgo-kotlin.sh`（Android）；不再构建
  Arch。许可证 GPL-3.0；更新 feed 为 `desktop/baidunetgo/update.json`（桌面，当前工作流列出
  `linux-amd64` 与 `windows-amd64`）与 `fdroid/baidunetgo/update.json`（Android），构建时通过
  `-X` 内置默认 feed，设置中可覆盖。
- **Bitwarden**：浏览器扩展与 Windows/Linux/macOS 桌面包只作为 workflow artifact；不发布到
  F-Droid。
- **F-Droid 仓库**：APK、签名索引和 build state 由 CI 生成并提交；每个包最多保留 3 个 APK，按
  `(package, versionCode)` 去重；每个已发布应用的源图标在 `fdroid/icons-src/`。不要手工伪造
  `fdroid/repo` 索引或 APK。
- **独立应用**：`quotadeck/`、`ReleaseDock/`、`apps/stardew-companion-c/`、`mihon/` 目前不经过
  patchwork 补丁队列和 F-Droid 发布流水线（除非明确接入）；它们各自的构建/签名说明以本目录
  文档为准。
- **`dataark.yml` 刻意休眠**（Feb-30 cron、不可达分支过滤、`if: false` 守卫）：除非用户明确
  要求，不要“修复”触发条件、启用 CI 或添加 `workflow_dispatch`。
- `.watch-state.json`、`fdroid/.build-state.json`、`desktop/.build-state.json` 由 CI 维护，
  不要手工修改，除非任务本身涉及发布或用户明确要求。

## 安全边界

- `signing/patchwork-test.jks` 及默认口令是**故意公开的测试凭据**，可用于个人构建，但不构成
  安全边界；任何人都能用它签名更新。不要写入新的真实密钥、token、证书口令或个人凭据。
- `ReleaseDock/keystore/releasedock-debug.jks` 是公开的 debug 密钥（store/key 口令 `android`，
  别名 `releasedock`），只用于测试分发，不能用于正式发布；正式发布应使用私有 release keystore
  并通过 CI secret 提供。
- `quotadeck/` 当前 release 构建沿用 Flutter 默认 debug 签名（见 `quotadeck/README.md`），
  正式分发前需配置自己的 keystore；不要把该签名当作安全凭据。
- 不要声称签名后的应用可与上游官方构建互相覆盖安装：包名相同但签名不同，Android 会拒绝更新，
  用户必须先卸载（会删除数据）。
- `fdroid/` 中的已发布物与签名索引不是可随意重新生成的普通文件；不要手工篡改。
- 不要将本地克隆、未跟踪子项目、构建产物或工具链误提交；不要创建嵌套仓库或修改仓库外文件
  （除非用户明确要求或任务需要，且需说明）。

## 子智能体规则

- **大型、复杂任务定义**：满足任一条件即应视为大型或复杂任务：跨多个子项目/目录或涉及
  三个及以上文件的实现与重构；需要跨模块排查、长链路验证或综合多来源信息的调研；包含
  可并行拆分的独立子任务，或预计需要多轮探索与迭代；涉及上游/补丁队列、构建发布、跨项目
  约定等高风险变更。此类任务主代理应先评估拆分方案，再积极使用子智能体并行处理可独立
  开展的子任务；简单单文件修改、单点查询或串行依赖极强的任务可由主代理直接完成。
- 可以委派大范围阅读、代码库盘点、独立文件修改、调研等任务。
- 委派消息必须包含当前限制：**默认不 `git commit`/不 `git push`/不改远端；验证仅限任务相关
  范围；不要顺手改动无关文件**。若为 VPS 工作区，还需说明不编译、不检查。
- 子智能体以本工作区为唯一工作区；不要让其创建嵌套仓库或修改仓库外文件。
- 主代理负责汇总结果、检查最终一致性、审查 diff 并运行相关验证（用户允许时，VPS 工作区
  除外），对最终交付负责。

## ChatGPT/GPT 作为 Leader 时的模型分工

当主代理（leader）是 ChatGPT/GPT 模型时，按“GPT 出方案与审核、子智能体写代码”的方式组织
工作，避免 GPT 亲自写实现拖慢整体进度。**不得把 ChatGPT/GPT 模型自身作为子智能体**，包括
写代码、测试、评审等任何子代理任务；这些任务一律交给更快的 DeepSeek 系模型。

- **主代理只出方案、不直接写代码**：先给出可执行的实现方案（目标、改动范围、涉及文件、
  实现要点、验收标准和验证命令），然后**明确要求子智能体编写代码和测试**。除非用户明确要求
  或任务极小，不要自己动手写实现。
- **委派消息显式写清分工**：在给子智能体的消息里写明“由你编写代码和测试，主代理只做方案和
  审核”，并附上方案与验收标准；不要让子智能体猜需求。
- **所有子智能体任务交给 DeepSeek 系模型**：写代码、测试、评审等一律派给更快的 DeepSeek
  子智能体；不得拉起 ChatGPT/GPT 子智能体，也不得用 GPT 子智能体做评审或测试。若当前没有
  可用的 DeepSeek 子智能体，不要改用 GPT 子智能体，先向用户说明。
- **多派子智能体、形成工作流**：把任务拆成多个独立子任务，并行派给多个子智能体；某个子智能体
  完成后立即派发下一批任务，不要等较慢的还在写，也不要原地空转；某个执行者太慢时，尽早把
  剩余任务改派给更快的子智能体。
- **GPT 主代理负责最终审核**：由主代理自身（不是 GPT 子智能体）汇总子智能体结果，审查 diff、
  核对一致性并运行相关验证（VPS 工作区只做静态审查，不运行验证），对最终交付负责。

## DeepSeek 作为 Leader 时的模型分工

当主代理（leader）是 DeepSeek 系模型时，主智能体与子智能体都可以编写代码；主要实现工作
由子智能体完成，主智能体除出方案、审核和汇总外，也应直接参与关键代码、集成修复与验证，
不得将“主代理不写代码”作为限制。

当 ChatGPT/GPT 作为 Leader 时，可直接用于委派的提示：

> 你是实现子智能体。请按以下方案编写代码和测试，主代理只负责方案和审核。默认不提交、不推送，
> 不修改无关文件；完成后报告改动文件、运行的验证命令及结果。若需继续拆分任务，只能委派给更快的
> DeepSeek 系子智能体，不得使用 ChatGPT/GPT 子代理。方案与验收标准：<在此粘贴主代理给出的
> 方案>。

## 与用户交互

- 任务需要的约束不清时直接询问，不要自行假设（尤其是提交/推送、发布、跨子项目改动）。
- 完成代码编写后，先按“本机与 VPS 同步”一节输出 Markdown 变更说明，再在最终回复中明确
  告诉本机 agent 下一步操作；不能只在对话中口头总结而省略 Markdown 文件。
- 完成时简要说明改了什么、实际运行了哪些验证及结果、哪些没验证或不确定；不要把“编译通过”
  当作行为正确。
- 用户在本工作区给出的直接指令（包括临时解除限制）优先于本文件；临时授权只覆盖当次请求，
  不要推定后续任务也获得授权。
