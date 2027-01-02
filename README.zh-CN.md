[English](README.md) | **简体中文**

[![Gadgetbridge](https://github.com/PILIHU2022/Software-Repo/actions/workflows/gadgetbridge.yml/badge.svg)](https://github.com/PILIHU2022/Software-Repo/actions/workflows/gadgetbridge.yml)
[![Tailscale](https://github.com/PILIHU2022/Software-Repo/actions/workflows/tailscale-build.yml/badge.svg)](https://github.com/PILIHU2022/Software-Repo/actions/workflows/tailscale-build.yml)
[![Fcitx5 for Android](https://github.com/PILIHU2022/Software-Repo/actions/workflows/fcitx5.yml/badge.svg)](https://github.com/PILIHU2022/Software-Repo/actions/workflows/fcitx5.yml)
[![Bitwarden](https://github.com/PILIHU2022/Software-Repo/actions/workflows/bitwarden.yml/badge.svg)](https://github.com/PILIHU2022/Software-Repo/actions/workflows/bitwarden.yml)
[![Deploy Pages](https://github.com/PILIHU2022/Software-Repo/actions/workflows/deploy-pages.yml/badge.svg)](https://github.com/PILIHU2022/Software-Repo/actions/workflows/deploy-pages.yml)
[![License: GPL-3.0-only](https://img.shields.io/badge/license-GPL--3.0--only-blue.svg)](LICENSE)

# Software-Repo —— Patchwork 构建叠加仓库

这是一个个人多项目构建仓库：六个 Android 应用——**ScreenTime**、
**RecurringExpenseTracker**、**Fcitx5 for Android**、**BasicSync**、
**Gadgetbridge**、**Tailscale**——与 **Bitwarden** 浏览器插件/桌面客户端走补丁队列；**DataArk**
与 **BaiduNetGo** 是直接提交在本仓库内的完整源码项目。DataArk 是原创 Kotlin/Compose
应用数据备份工具（支持 Root / Shizuku / Dhizuku 三种特权来源，GPL-3.0-or-later，
图标来自 Android-DataBackup），其 CI（[.github/workflows/dataark.yml](.github/workflows/dataark.yml)）
默认**永久休眠**：2 月 30 日的 cron、不可达的分支过滤、再加 `if: false` 三重保险，
不会自动或手动触发。BaiduNetGo 由 Go 无头核心 + Flutter Linux / Windows
桌面 + Kotlin/Compose Android 组成（GPL-3.0），不再从 `pengstem/baidunetgo` 上游拉取
代码或重放补丁；其 Linux/Windows 桌面包与 Android APK 发布为带 tag 的 GitHub Release
并附更新 feed，Android 同时发布到 F-Droid。Bitwarden 只在这里构建，**不属于** Android / F-Droid 应用，构建浏览器
插件和 Windows/Linux/macOS 桌面安装包并上传为 workflow artifact。

> 个人项目，与上游作者（Dennis Bauer、Atharok、Fcitx5 for Android 贡献者、
> Andrew Gunnerson、Tailscale Inc.、
> pengstem）无关，也未获其背书。

## 这是什么

一个 *patchwork overlay*（补丁叠加）单仓库，另有完整源码项目直接提交在仓库内：

1. **补丁队列** —— Android 应用在 `apps/<app>/patches/*.patch`，桌面应用在
   `desktop/bitwarden/patches/*.patch`，都能按顺序用 `git am -3` 应用到上游分支
   之上。监控的分支分别是：expenses `main`、screentime `main`、fcitx5 `master`
   （GitHub 上 fcitx5-android 的真实默认分支，不是 `main`；URL 不受影响）、
   tailscale `release-branch/1.106` 与 bitwarden/clients `main`；
2. **构建与发布自动化** —— CI 拉取上游当前 `main`，应用补丁队列，改写版本号，
   构建签名 APK，并更新签名后的 F-Droid 仓库；`baidunetgo.yml` 直接从
   `desktop/baidunetgo/` 的完整源码构建 Flutter Linux 与 Windows 桌面包及
   Kotlin Android APK，发布带 tag 的 Release 并提交桌面/Android 更新 feed；`bitwarden.yml` 构建浏览器插件
   和 Windows、Linux、macOS 桌面客户端。
3. **完整源码项目** —— `dataark/`（原创 Kotlin/Compose 备份应用）与
   `desktop/baidunetgo/`（Go 无头核心 + Flutter Linux / Windows 桌面 +
   Kotlin/Compose Android），不经过上游拉取或补丁队列。

对走补丁队列的应用，每次构建都把补丁重新应用到最新的上游提交上，因此上游的修复
和新功能会自动进入构建，而不需要长期维护一个已经分叉的 fork。补丁一旦无法应用，
流水线会失败并开 issue，而不是继续发布过期代码。

## 应用

| 应用 | 上游（分支） | 上游提交 | 补丁数 | 构建版本 |
| --- | --- | --- | --- | --- |
| RecurringExpenseTracker | [DennisBauer/RecurringExpenseTracker](https://github.com/DennisBauer/RecurringExpenseTracker)（`main`） | `39c3c0c` | 28 | `0.22.0-patchwork` (70019) |
| ScreenTime | [Atharok/ScreenTime](https://gitlab.com/Atharok/ScreenTime)（`main`） | `ec95b22` | 11 | `1.4.2-patchwork`（1405，arm64-v8a） |
| Fcitx5 for Android | [fcitx5-android/fcitx5-android](https://github.com/fcitx5-android/fcitx5-android)（`master`） | `a2734138` | 20 | `0.1.3-patchwork`（11217，arm64-v8a） |
| BasicSync | [chenxiaolong/BasicSync](https://github.com/chenxiaolong/BasicSync)（`master`） | `73e4b6f` | 4 | `3.31-patchwork`（26012808，arm64-v8a） |
| Gadgetbridge | [Freeyourgadget/Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge)（`master`） | `7ecb66f` | 9 | `2026.12.0-patchwork`（25822，arm64-v8a） |
| Tailscale | [tailscale/tailscale-android](https://github.com/tailscale/tailscale-android)（`release-branch/1.106`） | `bf0e20f` | 4 | `1.106.8-t0b1472be1-gb3a643b92`（299795372，arm64-v8a） |
| BaiduNetGo（桌面） | *仓库内* —— 源码在 [`desktop/baidunetgo/`](desktop/baidunetgo/)（无上游；GPL-3.0；Go 核心 + Flutter Linux / Windows） | — | — | `0.16.1` / REVISION `17` —— 桌面版本 `0.16.1.17`；Linux 与 Windows 桌面（均为 Flutter） |
| BaiduNetGo（Android） | *仓库内* —— 同一源码树，Kotlin/Compose 界面（`com.pengstem.baidunetgo`；Flutter Android 保留作对等参照） | — | — | `0.16.1` / REVISION `17` —— 初始 `versionCode` 161170001，`versionName` `0.16.1.17.<seq>`；Kotlin APK（已接入 Go 核心；真机已验证读取与主要写入类操作，完整备份运行 / 转存 / 离线下载 / 应用内更新尚未 live 验证） |
| Bitwarden | [bitwarden/clients](https://github.com/bitwarden/clients)（`main`） | *首次 CI 构建* | 2 | workflow artifact —— Chrome/Firefox/Edge、Linux/Windows/macOS |

Android 应用发布在 F-Droid（包括 BaiduNetGo 的 Kotlin/Compose Android 客户端）。
**BaiduNetGo 桌面版与 Bitwarden 不发布到 F-Droid**：BaiduNetGo 桌面版由完整源码构建，
以 Linux `.tar.gz`（Flutter）与 Windows 便携 zip（Flutter）发布到带 tag 的
GitHub Release `baidunetgo-desktop-<version>-<short_sha>`（不标 `latest`），并保留
`baidunetgo-linux-<sha>` / `baidunetgo-windows-<sha>` artifact。每次构建还会提交桌面更新 feed
`desktop/baidunetgo/update.json`（地址
<https://raw.githubusercontent.com/PILIHU2022/Software-Repo/main/desktop/baidunetgo/update.json>，
构建时内置，列出 `linux-amd64` 与 `windows-amd64`），永远不会变成 APK。

**Bitwarden** —— 浏览器插件与 Electron 客户端由 `bitwarden/clients` 加两个补丁构建。
第一个补丁在扩展弹窗和桌面窗口中加入离线的**安全检测**：弱口令、重复口令、已泄露
口令，以及没有保存 TOTP 的登录。HIBP 查询只发送 SHA-1 哈希的前 5 位，密码和完整
哈希不会离开本机；页面不依赖 NodeWarden 服务端。第二个补丁在 Electron ready 之前
设置 `ozone-platform-hint=auto`，在 Wayland 会话启用原生窗口装饰，同时保留 X11
回退和 `ELECTRON_OZONE_PLATFORM_HINT=x11` 逃生口。CI 在 Linux 上构建 Chrome、
Firefox、Edge 插件，并在 Ubuntu、Windows、macOS 原生 runner 上分别打包桌面客户端；
Linux job 还会在 headless Weston 下启动打包后的程序做冒烟测试。详见
[`desktop/bitwarden/README.md`](desktop/bitwarden/README.md)。

**ScreenTime** —— 每日使用记录持久化到本地 SQLite 数据库，新增基于该历史的分析页
（时长表格从 0 递增、星期进度条与柱图从 0 生长；新增独立的「分析」设置分类和本地
历史说明）；主界面与应用详情的 Canvas 图表也改为从基线生长；用 Compose `Canvas`
图表替换 Vico；缓存已栅格化的应用图标；启动时不再有主线程阻塞工作。

**RecurringExpenseTracker（Expenses）** —— **已迁移为仓库内完整 Flutter 源码
[`apps/expenses/flutter/`](apps/expenses/flutter/)**（Material 3 Expressive +
仿 Tilla 设计：品牌色磁贴卡片、来自 Tilla 的 593 个品牌图标目录、月历、统计分析图表、
归档、设置中心、本地提醒通知与桌面小组件）。CI 通过
`.github/workflows/expenses.yml` 和 `apps/expenses/flutter/scripts/build_android.sh`
构建签名，保持包名 `de.dbauer.expensetracker` 不变，原地升级旧版 `recurring-expenses`
SQLite 数据库（官方 v13 / patchwork v14 → v15），并兼容官方 `.rexp` ZIP 备份格式。
上游轮询在 `expenses-check.yml` 中独立执行。`apps/expenses/patches/` 下的 Compose 补丁
队列保留作历史参考，不再在 CI 中重放。

*以下为 Flutter 迁移前的 Compose 补丁队列历史描述：*

**RecurringExpenseTracker（Expenses）** —— Tilla 风格界面（服务品牌色磁贴、内置
92 个服务图标目录、编辑页图标选择器、按名称推荐图标）、普通 `LazyColumn` 列表、
备份/恢复修复（重启数据库进程并按名称推断图标），以及全新的 Tilla 风格**日历**
tab：月历卡片使用 7 列 1:1 日格和按 locale 推断的每周首日；日格显示日期、18dp
着色服务图标、同一天多笔付款的 `+N` 徽标和已付款对勾；月卡下方是当日详情卡片；
支持箭头与横向滑动换月；整月投影在主线程之外计算；提供英文、简体中文、繁体中文
文案。后续补丁还加入了 Tilla 风格主界面顶部栏（排序/筛选/菜单）、分析页、
存档页、暂停/恢复（数据库 v13）、拆分后的设置中心（7 套预设主题、含 Catppuccin）
以及可自定义的卡片布局。底部栏保留原有的点按切换（周 → 月 → 年，并显示该周期
的支出），每条订阅卡片底部则各有自己的 Material 3 Expressive **波浪**续费进度条：
显示本计费周期已用占比、已用/总天数与距下次扣费的剩余天数。规格见
[`docs/design/tilla-calendar.md`](docs/design/tilla-calendar.md)。

**Fcitx5 for Android** —— Fcitx5 输入法框架及其引擎的 Android 移植，从上游
`master` 加四个补丁构建：新增 `MANAGE_EXTERNAL_STORAGE` 权限，让 librime 能写入
共享存储里的 `sync_dir`（例如 `Download/Rime-Sync`）；内置 Rime/Fcitx5 配置文件
管理器与 UTF-8 编辑器，并在启动时清理残留的 `.temp.userdb`；文件管理器的返回
箭头改为水平方向；以及一个 Syncthing 桥接。Android 不允许其他应用写 Rime 的
应用私有目录，因此应用会在需要时把 `Download/Rime-Sync/Rime-Arch` 复制进去、
删除 `build/` 并重启 Fcitx 触发重新部署；入口是「高级」→「从 Syncthing 应用
Rime 配置」，也可用
`adb shell am broadcast -a org.fcitx.fcitx5.android.action.RIME_IMPORT
-n org.fcitx.fcitx5.android/.receiver.RimeImportReceiver`（没有变化时不重建）。
另一个补丁让 `build-logic` 读取下游的 `PATCHWORK_REVISION` 环境变量；该变量未
设置时行为与上游完全一致，官方/F-Droid 构建不受影响。只发布 `arm64-v8a`
（上游按 ABI 拆包、没有 universal APK），APK 约 52 MB。

**Tailscale** —— Tailscale 网状 VPN 的 Android 客户端，从
`release-branch/1.106` 加三个补丁构建：回移上游 #1001，让预测性返回改为滑动+淡出，
不再向中心缩小到 70%；让预测性动画跟随 `swipeEdge`（左缘右滑与右缘左滑方向相反）；
规避 Navigation Compose 2.10.2 在刚打开设备详情页就立即侧滑返回时误用前进转场的
问题。上游的 release APK 没有签名；流水线用 gomobile 构建 Go 的 `libtailscale` AAR，
再用 patchwork 密钥给 arm64 APK 签名。包名与官方相同但签名不同，必须先卸载官方版。
CI 拆成两个工作流：`tailscale-check.yml`（每日 cron + 10 天窗口，只有上游有新提交且
窗口到期时才触发构建）和 `tailscale-build.yml`（push/workflow_dispatch，交给
`app-build.yml`）。

**Gadgetbridge** —— 不用厂商应用也能用手环/手表。补丁队列在上游之上加九个补丁：

* **界面迁移到 Jetpack Compose + Material 3 Expressive**：设置树（首页、每个子页面、
  搜索）、首次运行引导、关于页与睡眠评分面板都是 Compose 渲染，其余仍走 XML 的
  页面则通过统一的 Expressive 圆角叠加获得同样的观感，改主题/强调色时两套界面一致。
  设备特定设置页现在也由 Compose 渲染，包括运行时生成的设置项、分区卡片和内联的
  Material 3 Expressive 滑块；对话框、意图和自定义控件仍保留原有的
  `Preference.performClick` 行为；
* **首次运行权限页支持一次点击依次申请全部权限**：先批量申请运行时权限，再打开
  “不限制后台用电”，随后继续通知访问、自启动等特殊权限；每个系统权限仍需逐项确认，
  如果直接请求电池豁免不可用，会回退到系统的电池优化列表；
* **基于年龄的睡眠评分**：设备自己不上报评分时，用已记录的睡眠阶段对照该年龄建议的
  睡眠时长打分（含深睡占比、REM 占比与睡眠效率），显示在日/周图表与仪表板小组件里，
  **点圆环可展开评分构成**，并可在图表设置里关闭。睡眠按醒来日归属：21 日
  23:00 至 22 日 07:00 的一夜计入 22 日；
* **日/周图表的睡眠阶段占比**：每个阶段卡片同时显示时长及其占总睡眠的比例，直接由
  已记录的睡眠会话自动计算并取整；清醒按卧床时间计算，不拿排除清醒后的总睡眠当分母；
* **每次打开应用都备份**——那是进程一定还活着、一定允许写的时刻——有独立的设置
  分类、保留天数、可更改的备份文件夹与「恢复默认目录」，不再只依赖被国产 ROM
  经常跳过的 WorkManager；
* **数据库导出先写临时文件**、校验 SQLite 头，通过后才写入目标，因此授权失效、
  文档被移动等失败不会再截断上一份备份，导出位置为空时也会明确报错；
* **小米协议的音乐与校时不再自相矛盾**：播放状态或元数据变化时下发完整快照
  （播放状态、标题、歌手、进度、时长），未变化的重复包不再发送，只有状态的回调
  不会再吞掉先到的元数据更新，元数据更新也不会把手环重置成“正在播放、0:00”；
  Release 构建由环境变量提供的密钥签名；连接后手环回一次设备状态再补发一次时间；
* **下滑刷新不会永久卡住**：设备未连接、仍在初始化或上一次同步尚未结束时，刷新
  请求可能被跳过；主界面现在会结束这个等不到完成广播的转圈状态，避免
  `SwipeRefreshLayout` 吞掉之后的手势。正常完成的取数仍由原有广播收尾；30 秒是
  等待上限，较慢的同步也可能先隐藏转圈、继续在后台进行。设备就绪后可以直接再次
  下拉同步。
* **月度/年度健康总结**：把步数与睡眠放在同一页——总步数、日均步数（只按有记录的
  天数平均，没同步的天数不按 0 计算）、有记录天数与达标天数、每日/每月柱状图和
  前十名步数日排行榜；睡眠部分包含平均睡眠时长、睡眠评分、睡眠效率、深睡/REM 占比、
  睡眠目标达成夜数与睡眠质量排行。年度视图把两部分都按月汇总，并可点进对应月份。
  入口在侧边抽屉和图表设置里；数据复用每日 `DailyTotals` 与睡眠会话，同一天/夜有
  多台设备记录时取最大值，避免重复计数。睡眠按醒来日归属；评分优先采用设备上报值，
  设备没有评分且启用了基于年龄的睡眠评分时才使用估算值。

Release APK 由本仓库签名而不是上游：`PATCHWORK_SIGN_*` 交给队列里的一个小构建补丁，
所以 F-Droid 仓库里的包名与官方一致、签名不同。

**BasicSync** —— 在 Android 上运行 Syncthing 的小型 Kotlin/Compose 外壳，它本身
只决定 Syncthing *什么时候*运行。补丁队列在 3.29 之上加四个补丁：

* 应用现在**直接打开同步页面**——Syncthing 的 Web 界面正是这个应用存在的意义，
  不再藏在设置列表第二层；同时新增**侧边栏**（手机上是抽屉，平板/电视上是常驻
  侧栏），放常用页面：同步、同步冲突（带数量角标）、设置、网络条件、同步计划，
  顶部显示应用版本与 Syncthing 实时运行状态。侧栏的 `WebView` 由 Activity 持有，
  切换页面时 Web 界面保留 DOM 状态而不会重新加载；
* **冲突管理页面**：每个同步冲突都显示所在目录、创建时间和三个操作——*使用冲突版本*
  （用冲突副本替换原文件）、*保留原文件*（删除冲突副本）、*打开所在目录*——破坏性
  操作都有确认框，逐条显示进度，并给出可读的错误信息。直接存储与 SAF 目录都支持，
  两者都复用 Syncthing 已经上报的 document URI；
* Gradle 构建读取 `PATCHWORK_VERSION_CODE`、`PATCHWORK_VERSION_NAME` 与
  `PATCHWORK_ABI`：上游的 versionCode 由 `git describe` 推导（提交数字段只有 5 位，
  长期维护的队列会溢出），而且默认要为四种 ABI 各编一遍 Go/Syncthing 运行时。
  三个变量在上游构建里都不存在，因此不影响上游行为。

**BaiduNetGo（桌面，不进 F-Droid）** —— 基于 pengstem 的百度网盘客户端做的完整源码
项目，Linux 与 Windows 桌面统一用 **Flutter** 渲染界面（宽屏多栏桌面布局），Go 为无头核心
（`internal/service` + `internal/webapi`：本机 HTTP/JSON + SSE），协议层基于 baidupcs
（`internal/baidu`）。源码 —— Go 核心、Flutter 界面（`flutter/`，含桌面与 Android 对等参照）、
Kotlin/Compose Android 客户端（`android/`）、构建工具、`VERSION`/`REVISION`、
`update.json` —— 都在 `desktop/baidunetgo/`；不再有上游拉取、补丁队列或预置源码树，原 MyGo
界面（`app/`、`main.go`、`mygo.json`）已删除。
GPL-3.0 源码直接构建：Linux 由 `scripts/build-baidunetgo-flutter.sh --linux-only`
编译 Go 核心为 `libbngcore.so`，运行 `flutter build linux`，打包为
`BaiduNetGo-<version>-linux-amd64.tar.gz`；Windows 由
`scripts/build-baidunetgo-flutter.sh --windows-only` 在 Windows 构建机上编译 `bngcore.dll`
并运行 `flutter build windows`，生成便携包
`BaiduNetGo-<version>-windows-amd64.zip`。Linux 包、
Windows 包和 `build-info.txt` 上传为 `baidunetgo-linux-<sha>` /
`baidunetgo-windows-<sha>` artifact，并附加到带 tag 的 Release
`baidunetgo-desktop-<version>-<short_sha>`（不标 `latest`）；每次构建还提交
`desktop/baidunetgo/update.json`：两端 Flutter 桌面都在「设置 → 更新」里读取它
（<https://raw.githubusercontent.com/PILIHU2022/Software-Repo/main/desktop/baidunetgo/update.json>，
构建时内置为默认 feed，可在设置中覆盖），Go 核心 API 也提供它。Linux 支持写入可写目录就地更新；
Windows 下载 zip 后由用户解压覆盖安装目录。桌面版本为 `VERSION.REVISION`（`0.16.1.17`），
feed 列出 `linux-amd64` 与 `windows-amd64`。

**BaiduNetGo（Android）** —— 同一完整源码树的 Kotlin/Compose 客户端（包名
`com.pengstem.baidunetgo`，GPL-3.0），最终 Android 目标；Go 核心以
`libbngcore.so`（`-buildmode=c-shared`）在应用进程内运行，Kotlin 通过薄 JNI 启动它、
再用本机 HTTP/JSON + SSE 与它通信，所以 Linux、Windows 与 Android 共用同一份实现。
设置、备份、文件、传输、查重、分享与登录均走 Go 核心；遗留的 `:core`、BouncyCastle、
`material-icons-extended` 与 `material-icons-core` 已删除。Android 客户端界面图标为
61 个 Mage Icons（另含 1 个由 Search 镜圈加横线派生的缩小图标 ZoomOut；Apache-2.0，https://mageicons.com/）资源 drawable，位于
`android/app/src/main/res/drawable/mage_*.xml`、经 `ui/icons/MageIcons.kt` 引用；
许可证与逐图标来源在 `android/app/src/main/assets/licenses/mage-icons/`。
Flutter Android 源码保留作功能对等参照，CI 不再构建。Flutter 参照与 Kotlin 客户端的目标功能一致：
扫码、**手机号登录**（应用内 WebView 打开百度官方登录页，登录成功后自动抓取 Cookie
并保存会话）与粘贴 Cookie；浏览、搜索、上传下载、重命名/移动/复制/删除，预览图片/
文本/视频；以及把选中的文件夹与相册按计划备份到网盘 —— 每个上传文件都可以用 OpenPGP
（RFC 9580）加密成 `.gpg`，可用 `sq` 或兼容工具解开，旧文件仍可用 `gpg -d`，与桌面端
备份写出的格式一致。
Go 核心迁移代码已落盘，但真实账号与设备回归验证仍待进行；详见
[`desktop/baidunetgo/docs/MIGRATION.md`](desktop/baidunetgo/docs/MIGRATION.md)。
`scripts/build-baidunetgo-kotlin.sh` 先构建 Go 核心 `libbngcore.so`，再运行 Gradle
并签名 APK；Flutter 构建脚本仍保留 Android 对等模式用于本地检查，但 CI 只构建
`--linux-only`。签名后的 APK 有三个出口：带 tag 的 GitHub Release
（`baidunetgo-android-<version_name>-<short_sha>`，不标 `latest`）、F-Droid 仓库，
以及应用内更新 feed `fdroid/baidunetgo/update.json`
（<https://software.sparkzh.top/baidunetgo/update.json>，由
`scripts/baidunetgo-android-feed.py` 在每次构建后重新生成，
`deploy-pages.yml` 随 `fdroid/` 一起部署）。它与其它应用一样用仓库里的 patchwork
测试密钥签名；`android/` 树里的 `dev.jks` 只是开发用密钥，从不参与发布。

两个带预编译原生依赖的 Android 应用（RecurringExpenseTracker、ScreenTime）都只编译
**ARM**：其 `app.conf` 里的 `KEEP_ABIS="arm64-v8a armeabi-v7a"` 会让
`build-app.sh` 在 Gradle 之后删掉 `lib/x86/`、`lib/x86_64/`，再按 16 KB 页对齐并用
v2/v3 重新签名。Fcitx5 的 `arm64-v8a` 构建保持不变。

## F-Droid 仓库

仓库地址（自定义域名，由 GitHub Pages 托管、CDN + TLS；**已上线并验证**）：

```
https://software.sparkzh.top/repo
```

索引返回 HTTP 200，`index-v2.json` 中列出 `de.dbauer.expensetracker` **6806**、
`com.atharok.screentime` **1303** 与 `org.fcitx.fcitx5.android` **11202**。
站点首页：<https://software.sparkzh.top/>。
GitHub Pages 地址 <https://pilihu2022.github.io/Software-Repo/repo> 会 301 跳转到
这个域名。

在 F-Droid 客户端中添加：**设置** → **存储库** → **添加存储库** → 粘贴上面的地址
（必须以 `/repo` 结尾）→ 在仓库详情中核对指纹。签名证书：

```
SHA-256: D3:34:88:79:40:65:C9:2E:37:0D:24:A1:0E:61:4E:1E:64:E3:19:B7:5E:6F:8B:B7:C4:AA:D6:7F:3A:5B:5E:01
```

> 包名与官方应用完全相同，但签名密钥不同。Android 会拒绝跨密钥覆盖安装，请先卸载
> 官方版本 —— 卸载会删除应用数据，请先备份。三个 Android 应用都是如此，Fcitx5 for Android
> 也一样：从官方版或官方 F-Droid 构建切换过来必须先卸载，`Download/Rime-Sync`
> 下的 Rime 用户数据请自行备份。

Pages 不可用时的 raw 备用地址：

```
https://raw.githubusercontent.com/PILIHU2022/Software-Repo/main/fdroid/repo
```

（raw.githubusercontent.com 不提供目录列表；把它当作仓库地址使用，F-Droid 会在其下
请求 `index-v2.json`。）

两个地址提供的是同一份签名索引。索引里始终写正式 Pages 地址，因此用 raw 地址添加
仓库时，部分客户端会提示地址不一致；内容完全相同。

每个已发布应用的 512×512 图标源在 `fdroid/icons-src/<package>.png`。发布脚本会把它
复制到 `fdroid/repo/<package>/en-US/icon.png`（index-v2）和
`fdroid/repo/icons/<package>.<versionCode>.png`（旧 index-v1），随后给 index-v1 补
`icon` 字段并重新签名。新增包时 `fdroid update` 可能顺带删掉其他包已有的
content-addressed index-v2 图标，图标脚本会从同一批源文件恢复它们。这些 APK 用的是
自适应 XML 图标，`fdroid update` 无法直接提取，所以图标由仓库提供。新增 app 时
记得添加对应的图标源文件。

## 自动化流程

每个 app 都有自己的流水线工作流——`expenses.yml`、`screentime.yml`、`fcitx5.yml`、
`basicsync.yml`、`gadgetbridge.yml`，以及 Tailscale 的
`tailscale-check.yml` + `tailscale-build.yml`——每个文件只声明那个 app 的触发条件，具体工作交给
可复用的 `app-build.yml`。流水线只为自己那个 app 启动：`push` 只匹配
`apps/<app>/**`（加该工作流文件本身），因此改 A 应用不会启动 B 应用的构建，纯文档或
`scripts/**` 提交则完全不触发 Actions。

每条流水线每天在自己的分钟数跑一次；GitHub 的 cron 无法直接表达“每 10 天”
（`*/10` 的日规则会在 1、11、21、31 号触发），所以运行时会检查
`.watch-state.json` 里该 app 的时间戳，只有满 10 天**且**上游 SHA 与
`fdroid/.build-state.json` 不同才构建。延迟或漏掉一天只是把该 app 的窗口顺延。

上游有提交时，构建前会先重锚队列：`scripts/rebase-queue.sh` 取新 head、用
`git am -3` 应用队列、把应用后的提交导出回 `apps/<app>/patches`（沿用原文件名），
并把新锚点写进 `apps/<app>/upstream.txt`，由 watch 任务以 `[skip ci]` 提交。队列
已经无法应用时，运行失败并开 issue，而不是回退到旧提交发布过期代码；10 天窗口
只有真正构建并发布成功的那次运行才会推进。

`app-build.yml` 里的任务，一次只跑一个 app：

1. **watch** —— `git ls-remote` 取该 app 的上游分支，与 `fdroid/.build-state.json`
   比较，过 10 天闸门，重锚队列；
2. **build** —— 在 `.cache/mirror/<app>.git` 维护 mirror、创建全新检出、按需递归
   初始化子模块（fcitx5）、用 `git am -3` 应用补丁队列、处理版本号、Gradle
   release 构建、keystore 签名；设置了 `KEEP_ABIS` 的应用随后删除非 ARM ABI、
   按 16 KB 对齐并重新签名，再用 `apksigner` / `aapt` 校验。fcitx5 任务还会额外
   释放约 10 GB runner 磁盘并安装 `extra-cmake-modules`/`gettext`、NDK
   28.0.13004108、CMake 3.31.6、build-tools 36.1.0；tailscale 任务会释放磁盘、
   安装 NDK 23.1.7779620/build-tools 36.0.0/platform 36、配置 Go 1.27.x、运行
   `make libtailscale`，并给未签名的 arm64 release APK 签名；
3. **publish** —— `publish-fdroid.sh` 每个包最多保留 3 个 APK，按
   `(package, versionCode)` 去重，用 fdroidserver（`fdroid update`）签名索引，把
   `fdroid/repo` 与 `.build-state.json` 以 `[skip ci]` 提交回 `main`，更新 README
   表格并部署 Pages。构建失败时保留旧状态，该 app 下次运行会重试；
4. **record** —— 只有在 build 与 publish 都成功后才推进该 app 的 10 天窗口；
5. **notify** —— 打开或评论 **“Patchwork build failed”** issue（附运行链接与本地
   复现命令），恢复后再关闭。

不再有“一次构建所有 app”的工作流：`app-build.yml` 可复用、只接收 app id，手动
构建就派发对应 app 的工作流（或本地跑 `scripts/build-app.sh <app>`）。

Tailscale 采用拆分的两个工作流：`tailscale-check.yml` 负责每日 cron/10 天窗口检查；
上游有新提交时会先重锚队列并以 `[skip ci]` 提交，窗口到期时才触发
`tailscale-build.yml`。后者带 push 与手动 `workflow_dispatch` 触发，并把实际
构建/发布交给 `app-build.yml`。

`baidunetgo.yml` 直接从 `desktop/baidunetgo/` 的完整源码树构建 BaiduNetGo：触及
`desktop/baidunetgo/**`、Flutter/Kotlin 构建脚本、feed 脚本或工作流文件的 push
立即构建，手动 `workflow_dispatch` 也总是构建；没有上游拉取、补丁重放、10 天窗口或回退。
`test` 任务运行版本/feed 回归脚本以及 `go vet`/`go test`/`go build ./...`、`flutter test`
与 Kotlin 单元测试；桌面任务构建 Linux 桌面包（`build-baidunetgo-flutter.sh
--linux-only`）与 Windows 桌面包（`build-baidunetgo-flutter.sh --windows-only`），上传
`baidunetgo-linux-<sha>` / `baidunetgo-windows-<sha>` artifact，发布到带 tag 的 Release
`baidunetgo-desktop-<version>-<short_sha>`（不标 `latest`），并提交
`desktop/baidunetgo/update.json`（feed 地址
<https://raw.githubusercontent.com/PILIHU2022/Software-Repo/main/desktop/baidunetgo/update.json>，
`linux-amd64` 与 `windows-amd64`）；`android` 任务用 `build-baidunetgo-kotlin.sh`
构建 Go 核心并签名 Kotlin APK，发布到
`baidunetgo-android-<version_name>-<short_sha>` Release 与 F-Droid 仓库，并提交
Android 更新 feed `fdroid/baidunetgo/update.json`
（<https://software.sparkzh.top/baidunetgo/update.json>，由 `deploy-pages.yml`
部署）。CI 不再构建 Flutter Android；原
`baidunetgo-flutter.yml` 已删除并合并进本工作流，旧的
`build-baidunetgo.sh`、`build-baidunetgo-android.sh`、`build-baidunetgo-arch.sh`
脚本已随补丁队列移除。

最近一次完整构建
（[run 40076793167](https://github.com/PILIHU2022/Software-Repo/actions/runs/40076793167)）
是绿色的。Pages 需要由仓库所有者手动启用一次（Settings → Pages → Build and
deployment → Source: “GitHub Actions”）；`GITHUB_TOKEN` 无权创建 Pages 站点。
站点发布在自定义域名 `software.sparkzh.top` 上（`fdroid/CNAME` 负责保持绑定），
`pilihu2022.github.io` 的地址会 301 跳转过去。

`deploy-pages.yml` 是每小时一次的安全网（`17 * * * *`，以及 `fdroid/**` 的推送）：
它只发布已提交的 `fdroid/`，不重新构建，Pages 不可用时也保持绿色。

## 版本号策略

```
versionCode = 上游 versionCode × 100 + PATCHWORK_REVISION
versionName = "<上游 versionName>-patchwork"
```

`PATCHWORK_REVISION` 默认取 `HEAD` 上触及 `apps/<app>` 整个目录的提交数（上限
99，可用同名环境变量覆盖）。统计整个应用目录而不只是补丁队列，是为了让
`KEEP_ABIS` 这类非补丁改动也能发布一个可升级的新包：任何下游提交都会让
`versionCode` 增加，即使上游版本号没变。

| 应用 | 上游 versionCode / versionName | 应用目录提交数 | 构建结果 |
| --- | --- | --- | --- |
| ScreenTime | `13` / `"1.4.1"` | 4 | `1304` / `"1.4.1-patchwork"` |
| RecurringExpenseTracker | `68` / `"0.21.4"` | 11 | `6811` / `"0.21.4-patchwork"` |
| Fcitx5 for Android | `112`（arm64-v8a）/ `"0.1.3"` | 7 | `11207` / `"0.1.3-patchwork"` |
| BasicSync | `256048` / `"3.29"` | 2 | `25604802` / `"3.29-patchwork"` |
| Gadgetbridge | `257` / `"2026.11.1"` | 5 | `25700` / `"2026.11.1-patchwork"` |

fcitx5 的上游 versionCode 本身就按 ABI 区分（`baseVersionCode × 10 + ABI id`，
arm64-v8a 的 id 为 2），所以完整公式是：

```
versionCode = (baseVersionCode × 10 + abiId) × 100 + PATCHWORK_REVISION
```

fcitx5-android 的 `app/build.gradle.kts` 里没有 `versionCode` 行，版本号由
build-logic 的 `Versions.calculateVersionCode()` 计算。因此补丁 `0003` 让该函数
读取可选的 `PATCHWORK_REVISION` 环境变量，`build-app.sh` 则以
`VERSION_STYLE=build-logic` 导出它和 `BUILD_ABI`、`BUILD_VERSION_NAME`，不再改写
文件。变量未设置时返回上游原值。由于保留了 per-ABI 顺序
（`111xx < 112xx < 113xx`），以后补发 `armeabi-v7a` 也不会与 arm64 版本冲突。

**BasicSync** 又是另一种情况：上游用 `git describe` 计算 versionCode，形式为
`major << 16 | minor << 11 | 提交数 << 3 | abi`，下游队列会吃掉只有 5 位的提交数
字段，超过 31 个提交就会撞进下一个版本的号段。因此 `build-app.sh` 的
`VERSION_STYLE=pinned` 分支从应用后的工作区里读出 `v<major>.<minor>-<count>-g<sha>`，
重建上游那部分编号，并通过环境变量把结果钉死：

```
versionCode = (major << 16 | minor << 11 | count << 3) × 100 + PATCHWORK_REVISION
versionName = "<major>.<minor>-patchwork"
```

**Tailscale** 不能用 ×100 公式：上游 versionCode 是当前 Unix 分钟数 ×10（约
300,000,000），再乘 100 会溢出 32 位字段。`VERSION_STYLE=tailscale` 会运行
`make tailscale.version`，保留原生 `VERSION_LONG`（例如
`1.106.8-t0b1472be1-g<sha>`）作为 `versionName`，并使用：

```
versionCode = (now / 60 * 10) + PATCHWORK_REVISION
```

时间戳让每次重建都可安装，修订号仍区分触及 `apps/tailscale` 的提交。Go 的版本
戳保持原生格式，因此 Tailscale 自己的版本上报不受影响。

每次构建只编一个 ABI（`BUILD_ABI=arm64-v8a`），所以不再叠加 ABI 位，
每个 APK 就是它自己架构的版本；补丁同时收窄 ABI 拆分，让内嵌的 Go/Syncthing
运行时只编一次。

**BaiduNetGo** 的版本保存在完整源码树中：`desktop/baidunetgo/VERSION`
（`MAJOR.MINOR.PATCH`）与 `REVISION`，两者手工递增。桌面（Linux 与 Windows
Flutter）使用 4 段版本 `VERSION.REVISION`（`0.16.1.17`）；Android（Kotlin，Flutter
Android 对等构建同公式）计算：

```
VERSION_PART = MAJOR × 1000 + MINOR × 10 + PATCH
VERSION_BASE = VERSION_PART × 100 + REVISION
versionCode  = VERSION_BASE × 10000 + BUILD_SEQ
versionName  = MAJOR.MINOR.PATCH.REVISION.BUILD_SEQ
```

当前 `0.16.1` / `17`、`BUILD_SEQ=1` 时为 `versionCode=161170001`、
`versionName=0.16.1.17.1`；没有补丁数，也没有 99 上限。`BUILD_SEQ` 来自
`BNG_BUILD_NUMBER`（CI 用 `github.run_number`，本地用计数器），所以同一条源码重跑
一次也一定拿到**更大的 versionCode**。这正是无损更新的前提：同一个 applicationId +
同一把签名钥匙，Android 就会把新 APK 覆盖安装到旧版本上，应用数据（登录会话、设置、
传输记录、备份与查重状态）全部保留；换钥匙则会被
`INSTALL_FAILED_UPDATE_INCOMPATIBLE` 挡住，只能卸载重装、数据全丢，所以
`signing/patchwork-test.jks` 必须一直是那一把，Android 构建的 `build-info.txt` 里
都记着 `signer_sha256`。脚本会拒绝低于已发布旧版 Android `100097055`
（0.10.0-patchwork.55）或桌面 `0.10.0.97` 的版本，并在溢出时直接失败。Android
applicationId 仍为 `com.pengstem.baidunetgo`；不再构建 Arch。

## 仓库结构

```
.
├── README.md                  # 英文说明（本仓库默认首页）
├── README.zh-CN.md            # 简体中文说明（本文件）
├── LICENSE                    # GPL-3.0-only
├── apps/
│   ├── expenses/{app.conf,patches/}     # 0001..0018，KEEP_ABIS=ARM
│   ├── screentime/{app.conf,patches/}   # 0001..0011，KEEP_ABIS=ARM
│   ├── fcitx5/{app.conf,patches/}       # 0001..0017
│   ├── basicsync/{app.conf,patches/}    # 0001..0004，VERSION_STYLE=pinned
│   └── tailscale/{app.conf,patches/}    # 0001..0003，VERSION_STYLE=tailscale
├── desktop/
│   ├── baidunetgo/            # 完整源码：Go 核心 + Flutter 桌面（Linux/Windows）与 Android 对等参照 + Kotlin Android、VERSION/REVISION、update.json
│   └── .build-state.json                # 上次成功构建的上游提交
├── .watch-state.json          # 每个 app 的上次 10 天窗口
├── scripts/
│   ├── build-app.sh           # 拉上游、打补丁、改版本、构建、校验
│   ├── baidunetgo-feed.py     # 生成更新 feed（update.json）
│   ├── baidunetgo-android-feed.py # 生成 Android 更新 feed
│   ├── build-baidunetgo-flutter.sh # 构建 Flutter Linux/Windows 桌面包（Android 对等模式仅本地检查）
│   ├── build-baidunetgo-kotlin.sh # 构建 Go 核心 + Kotlin Android APK 并签名
│   ├── check-upstream.sh      # 上游 SHA 差异 -> CI 矩阵
│   ├── publish-fdroid.sh      # 发布 APK 并签名索引
│   ├── test-baidunetgo-feed.sh # 上面那个生成器的回归测试
│   ├── test-baidunetgo-android-feed.sh # Android feed 的回归测试
│   ├── test-baidunetgo-version.sh # 版本号方案的回归测试（无损更新靠它）
│   ├── test-publish-fdroid.sh # 发布脚本的回归测试
│   └── sync-patches.sh        # 从作者仓库同步补丁队列
├── fdroid/
│   ├── config.yml
│   ├── metadata/*.yml
│   ├── repo/                  # APK + 索引，由 CI 提交
│   └── .build-state.json
├── signing/patchwork-test.jks # 故意公开的测试签名密钥
├── docs/design/               # 日历规格、Expenses 架构图谱
└── .github/workflows/{build,baidunetgo,deploy-pages}.yml
```

## 本地构建

expenses / screentime 的前置条件：bash、Git、JDK 21、Android SDK 37（预览版
platform 与 build-tools），以及用于剥离非 ARM ABI 的 `zip`。它们不需要 NDK。

Tailscale 还需要 Go 1.27.x 和 Android NDK（上游钉住 23.1.7779620，CI 会安装它），
以及 platform 36、build-tools 36.0.0。`build-app.sh tailscale` 会在 Gradle 之前运行
`make libtailscale`（gomobile），并给未签名的 arm64 release APK 签名；如果 `go` 不在
`PATH` 中，请把 `TOOLCHAINDIR` 指向一个 Go 工具链。

BaiduNetGo 由完整源码构建：Go（版本见 `desktop/baidunetgo/go.mod`）。Linux 桌面用
Flutter，需要 GTK 3/clang/cmake/ninja/pkg-config 构建包（工作流安装 `clang cmake
ninja-build pkg-config libgtk-3-dev liblzma-dev`）；Windows 桌面在 Windows 构建机上用 Flutter
与 Visual Studio C++ 工具链构建，打包需要 `zip`（或 PowerShell `Compress-Archive`）；Android APK 需要 Android SDK/NDK 与 JDK 21。

两端桌面构建（`build-baidunetgo-flutter.sh` 的 Linux/Windows 目标）都接受 `BNG_DESKTOP_FEED_URL`
以内置默认更新 feed（写入 `libbngcore.so` / `bngcore.dll` 并 grep 校验）。桌面构建会拒绝
不高于 `0.10.0.97` 的版本。内置 feed 由两端 Flutter 桌面经 Go 核心 API 读取。

BasicSync 在纯 Gradle 应用里工具链最特殊：Android SDK 包
`build-tools;37.0.0`、`platforms;android-37.0`、`ndk;30.0.16248370`（
`app/build.gradle.kts` 钉住的 NDK 版本），`PATH` 中要有 Go 工具链，还要
`external/go` 与 `external/syncthing` 两个钉住的子模块（约 200 MB），因为应用用
`gomobile` 把 Syncthing 当成 Go 库编译进去。首次构建要现编 Go 工具链和 gomobile
本身，约 8–12 分钟，之后复用缓存。`apps/basicsync/app.conf` 设置了
`SUBMODULES=recursive`，因此 `build-app.sh` 在 Gradle 之前拉子模块；`--no-build`
会在此之前停下。`$HOME` 不可写时要把 `GOCACHE` 指到仓库内（或任何可写目录）。

Fcitx5 for Android 需要更多：Android SDK 包 `platforms;android-36`、
`build-tools;36.1.0`、`cmake;3.31.6`、`ndk;28.0.13004108`，宿主机包
`extra-cmake-modules` 与 `gettext`（`msgfmt`），19 个 git 子模块（约 450 MB，
其中 `prebuilt` 是 364 MB 的 shallow 仓库），以及约 13 GB 空闲磁盘用于 SDK、
Gradle 缓存、检出和构建产物。4 vCPU 机器预计 15–30 分钟（16 核且缓存已热时约
3 分钟）。`apps/fcitx5/app.conf` 设置了 `SUBMODULES=recursive`，脚本会在 Gradle
之前执行 `git submodule update --init --recursive`；`--no-build` 在此之前就结束，
不会下载子模块。

未设置的 `ANDROID_HOME`、`ANDROID_USER_HOME`、`GRADLE_USER_HOME` 默认指向
`<repo>/.toolchain/`：

```bash
export ANDROID_HOME=/home/Spark/Projects/GitHub_APPS/.toolchain/android-sdk
export ANDROID_USER_HOME=/home/Spark/Projects/GitHub_APPS/.toolchain/android-home
export GRADLE_USER_HOME=/home/Spark/Projects/GitHub_APPS/.toolchain/gradle-home

./scripts/build-app.sh expenses --no-build    # 只拉上游 + 打补丁 + 改版本
./scripts/build-app.sh expenses              # 完整构建，输出到 dist/
./scripts/build-app.sh screentime --out dist
./scripts/build-app.sh fcitx5 --no-build     # 拉上游 + 补丁，不下载子模块（11202）
./scripts/build-app.sh fcitx5 --out .toolchain/tmp/fcitx5-dist
./scripts/check-upstream.sh                  # 输出 JSON；--all/--apps 选择 app
./scripts/publish-fdroid.sh --apk-dir dist   # 重建 fdroid/repo 与索引
./scripts/sync-patches.sh --check            # 对比作者仓库与补丁队列
./scripts/test-publish-fdroid.sh dist/RecurringExpenseTracker-0.21.4-patchwork.apk

# BaiduNetGo：Linux 桌面（Flutter）、Windows 桌面（Flutter，在 Windows 上运行）、
# Android（Kotlin，同时构建 Go 核心）。--version-only 只打印版本号。
./scripts/build-baidunetgo-flutter.sh --linux-only
./scripts/build-baidunetgo-flutter.sh --windows-only
./scripts/build-baidunetgo-kotlin.sh --out dist/baidunetgo-kotlin-android
./scripts/build-baidunetgo-kotlin.sh --version-only
# 仅本地对等检查：Flutter 构建脚本的默认模式仍会构建 Flutter Android APK，CI 不构建。
./scripts/build-baidunetgo-flutter.sh --out dist/baidunetgo-flutter-android
./scripts/test-baidunetgo-version.sh
./scripts/test-baidunetgo-feed.sh
./scripts/test-baidunetgo-android-feed.sh
```

`dist/build-info.txt`（`build-app.sh`）记录 `upstream_commit`、`version_code`、
`version_name`、`variant`、`built_at`、`apk`、`apk_size`、`sha256`；按 ABI 构建的
应用（如 fcitx5）还会多一行 `abi`，只出 ARM 的应用多一行 `abis`。BaiduNetGo 的构建
把 `build-info.txt` 写到 `--out` 目录：`source_commit`、`update_feed`、
`version_source`、`revision`、`version_base`、`build_seq`、`version_code`、
`version_name`、`version`、`built_at`、`sha256`，以及产物字段（Android 为
`apk`/`apk_size`，Linux 为 `linux_archive`/`linux_archive_size`，Windows 为 `windows_archive`/`windows_archive_size`）；Android 还记录
`signer_sha256`。构建缓存（`.cache/`）和产物（`dist/`）都已 gitignore。

如果本地 GitHub HTTPS 拉取卡住（例如代理损坏），只对那一次运行改用 SSH，不要改
脚本：

```bash
GIT_CONFIG_COUNT=1 \
GIT_CONFIG_KEY_0='url.ssh://git@github.com/.insteadOf' \
GIT_CONFIG_VALUE_0='https://github.com/' \
GIT_SSH_COMMAND='ssh -F /dev/null -o BatchMode=yes' \
./scripts/build-app.sh fcitx5
```

## 更新补丁

补丁仍在五个独立的 app clone 中开发；本仓库只消费导出的补丁文件。expenses 与
screentime 的队列放在 `.patchwork/patches/`（或 `patchwork` 分支）；fcitx5-android
的队列在 `feat/rime-sync-manager` 分支上，用
`git format-patch master..feat/rime-sync-manager` 导出。

```bash
# 1. 在 app clone 中从上游 main 建 feature 分支并开发
cd apps/ScreenTime
git switch -c feat/my-change main
# ... 修改、构建、提交 ...

# 2. 按现有补丁的格式导出队列
rm -f .patchwork/patches/*.patch
git format-patch main..feat/my-change \
  -o .patchwork/patches --no-signature --zero-commit --no-numbered

# 3. 同步进本仓库，提交并推送；CI 会自动重建
cd ../..
./scripts/sync-patches.sh
git add apps/screentime/patches
git commit -m "Update ScreenTime patch queue"
git push origin main
```

`./scripts/sync-patches.sh --check` 只报告差异（不同步时退出码为 1），适合 CI 或
本地提交前检查。对 expenses / screentime，如果 clone 不在 `patchwork` 分支，脚本
会通过 `git archive` 从该分支读取队列，不会修改 clone；对 fcitx5，脚本从
`feat/rime-sync-manager` 导出，clone 不可用时回退到
`.toolchain/tmp/fcitx5-patches` 里的暂存队列（可用 `FCITX5_PATCHES_DIR` 覆盖；
`FCITX5_BRANCH`、`FCITX5_BASE` 选择分支与基线）。

补丁必须保持“从上游 `main` 导出”的形式，并且仍能用 `git am -3` 应用；CI 检出时
使用 `fetch-depth: 0`，保证三方合并有完整历史。

## 签名 / 安全说明

**`signing/patchwork-test.jks` 是故意提交到仓库的测试密钥**，alias 为
`patchwork`，密码为 `patchwork123`。

- CI 不需要任何 secret 就能构建签名 APK；
- 任何能读取本仓库的人也能用同一把密钥签署更新包；
- 它不是安全边界，只适合个人自用。

如需替换：新建 keystore，把 base64 内容放进 `PATCHWORK_KEYSTORE_BASE64` secret，
并设置 `PATCHWORK_STORE_PASSWORD`、`PATCHWORK_KEY_ALIAS`、
`PATCHWORK_KEY_PASSWORD`；同时修改 `fdroid/config.yml`，让索引用新密钥签名。
更换密钥后，F-Droid 会把它当作另一个仓库，已安装的应用必须先卸载才能更新。

## 文档

- [`docs/design/tilla-calendar.md`](docs/design/tilla-calendar.md) —— 对 Tilla 2.8
  日历的逆向规格（布局、尺寸、日格状态优先级、手势阈值、数据模型），是补丁
  `0011`–`0015` 的依据。
- [`docs/design/expenses-architecture.md`](docs/design/expenses-architecture.md) ——
  RecurringExpenseTracker（`feat/tilla-ui`）架构图谱：模块、Room 层、重复语义、
  UI 插入点、日期投影。

两份文档都是写作时刻的快照，请把它们当作设计取舍的参考，而不是逐行对应的现状。

## 许可证

Copyright (C) 2026 PILIHU2022 (Spark)。

本仓库 —— 构建脚本、CI、文档、补丁队列与完整源码 BaiduNetGo —— 以
**GPL-3.0-only** 授权，完整文本见 [`LICENSE`](LICENSE)。

**为什么是 GPL-3.0-only**：补丁是自由软件上游的衍生作品 —— ScreenTime 为
GPL-3.0-or-later，RecurringExpenseTracker 为 GPL-3.0-only，Fcitx5 for Android
为 LGPL-2.1-only（其第 3 节允许改为 GPL v2 或更新版本分发）。GPL-3.0-only 与三者
都兼容，也避免了整个仓库出现 “only / or-later” 混合授权。

发布的 APK 由上述上游项目构建，并按各自上游条款分发：expenses 与 screentime 为
GPL-3.0，Fcitx5 for Android 为 **LGPL-2.1-only**。其对应源码是上面列出的上游仓库
（对应提交），加上本仓库中的补丁队列。`fdroid/metadata/` 中每个应用的元数据保留
各自上游项目的许可证声明（fcitx5 为 `License: LGPL-2.1-only`，另外两个分别为
`GPL-3.0-only` / `GPL-3.0-or-later`）。

`desktop/baidunetgo/` 中的 BaiduNetGo 以 GPL-3.0 分发；其 `NOTICE` 记录了上游
Apache-2.0 部分以及通过 baidupcs 链接的 GPL-3.0 传递依赖（baidu-tools 与
Baidu-Login）。

`signing/patchwork-test.jks` 及其密码是**公开的测试签名密钥**，不是秘密，也不附带
任何信任预期：任何人都可以用它给 APK 签名。超出个人用途请更换密钥。仓库其余部分
——脚本、CI、文档、补丁——仍然以 GPL-3.0-only 授权。

这是个人 fork / 补丁合集，与上游作者（Dennis Bauer、Atharok、Fcitx5 for Android
贡献者）无关，也未获其背书。
