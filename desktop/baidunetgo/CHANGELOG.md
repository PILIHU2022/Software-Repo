# 更新日志

## Unreleased

<!-- 写在这里的内容会成为下一个版本的更新说明；留空则按提交记录自动生成。 -->

### 变更

- 备份加密从 gpg 命令行迁到 Go 核心内置的 `github.com/ProtonMail/go-crypto/openpgp/v2`（RFC 9580，与 `sq` 互通）：新生成密钥默认 PQC v6（ML-DSA-65 + Ed25519 主密钥、ML-KEM-768 + X25519 加密子密钥），可选 RSA-3072 / Ed25519 兼容档；密码、收件人公钥、签名与旧 `.gpg` 文件继续兼容（向 v4 收件人自动使用经典格式，gpg 2.4 可解）。Android 备份页的加密子设置仅在开启「加密备份」或选择对应方式后显示，签名密钥生成可选算法档。
- 项目迁移为完整源码：不再依赖 `pengstem/baidunetgo` 上游或补丁队列，Go 核心、Flutter 界面与构建工具直接在本仓库维护。
- 迁移方向调整：Android 最终为 Kotlin + Jetpack Compose Material 3 Expressive + Go 核心（薄 JNI + 本机 HTTP/JSON + SSE），Flutter 保留 Linux 桌面与功能对等参照；Flutter Android 源码暂留但 CI 不再构建。Windows 桌面保持 Go/MyGo，`app/`、`main.go`、`mygo.json`、`resources/`、`tools/release`、`tools/appicon` 与 Windows 构建已恢复。
- Kotlin Android 客户端已接入 Go 核心（`goapi/GoCore`、`BngApi`、`GoCoreRuntime`、`GoSettingsStore`、`SettingsMapper`），备份、文件、传输、查重、分享与登录均通过 Go 核心完成；`:core`、BouncyCastle、`material-icons-extended` 与 `material-icons-core` 已删除，界面图标全部改为 Mage Icons（Apache-2.0，61 个，`ui/icons/MageIcons.kt`）。
- 文件页与目录选择器的地址栏改为可点击的网盘面包屑（`我的网盘 / Archives / Fonts`），根目录显示「我的网盘」，长路径可横向滚动并自动跟随当前文件夹；共享组件 `NetdiskBreadcrumb`，跳转时按目标路径重建返回栈。
- Go module path 改为 `github.com/PILIHU2022/Software-Repo/desktop/baidunetgo`，`-X` 路径同步。
- 网盘协议层以 `github.com/qjfoidnh/BaiduPCS-Go/baidupcs` 为底层；Batch A/B 将回收站、分享（创建/列表/取消/密码）、离线下载、文件操作（Mkdir/Rename/MoveAs/CopyAs/Delete）、List、Search、Quota 迁到 baidupcs，fake 网盘补齐 PCS 端点。视频清晰度、扫码登录、分享打开与转存、Fetch/ProbeUpload、流式传输等仍使用自研 Web API。语义变化：文件操作改为同步（批量部分失败未解析）、Search 单次请求无分页且只返回文件、List 可能缺缩略图/分类、Quota 数值可能与 web 不同；真实账号已在真机验证读取类操作与上传、重命名、下载、复制、删除、还原、创建/取消分享等写入类操作；完整备份运行、转存、离线下载与应用内 APK 更新尚未真机验证。
- Go 核心新增后台模式：`Config.Background` 关闭自身备份定时器，Android 由 WorkManager/前台服务驱动；`BngStart`/`nativeStart` 与 `BngStop`/`nativeStop` 使用引用计数，`/api/backup/run` 的 `background` 请求受网络/省电门控并在冲突时静默跳过。
- 旧 Kotlin `*.json.enc` 不迁移，升级后需重新登录/重设；Go 数据文件 `session.enc`、`settings.json`、`backup-state.json`、`transfers.json` 保持兼容当前 Flutter APK。
- 许可证切换为 GPL-3.0（整合作品按 GPL-3.0 分发），并更新第三方组件与 GPL 传递依赖声明。
- Kotlin Android 恢复迁移前布局：底部改为 4 项悬浮胶囊（文件、传输、工具箱、设置），备份与查重移入工具箱；工具箱支持卡片/列表切换、搜索与自动备份状态卡，并新增 Go 核心/baidupcs 支持的分享管理、回收站、离线下载、打开分享链接入口；文件页恢复搜索胶囊、刷新状态按钮、路径栏排序 chip、搜索范围提示与文件类型筛选。

### 新增

- 传输页的备份上传列表可以单独操作某一个文件：右侧的「暂停这个文件」「取消上传这个文件」（单独暂停后换成「继续上传」+「取消上传这个文件」）只影响这一行，其余文件照常上传；单独暂停的文件排到队尾、恢复后从头重传，取消只针对这一轮备份并显示为「已取消」而不算失败。进度卡在计划已知时于「已处理 X / Y 个文件」旁显示「剩余 N 项」，快排完或还没排计划时不显示。
- Kotlin 客户端补齐网络/省电判断：网络状态上报 `/api/network`（`NetworkUi(connected, wifi, metered, powerSave)`，`AppUiState.network` / `backupAutoBlocked`），10 秒轮询并在重新可见、打开视频与手动备份前刷新；设置页「网络与省电」组增加「当前网络」行（无网络 / Wi-Fi / 移动流量 / 其他网络，并显示省电模式开启/关闭），备份页在移动流量或省电模式下提示自动备份不会运行（手动备份不受影响）。
- Kotlin 客户端消费 Go 核心 SSE 的 `notice` 事件（`BngEventTypes.NOTICE`）：`notice.text` 非空时弹出消息，可显示「已继续 N 个未完成的传输，从断点接着传」等断点续传提示。
- Android 客户端界面图标全部改为 Mage Icons（Apache-2.0，https://mageicons.com/，pinned commit `eef3df3c9690256e0c4a2170c335c83f004e236c`，61 个 `svg/stroke` 图标）：`android/app/src/main/res/drawable/mage_*.xml` + `ui/icons/MageIcons.kt`，删除 `ui/icons/AppIcons.kt` 与 `material-icons-core` 依赖，许可与逐图标来源在 `android/app/src/main/assets/licenses/mage-icons/`。

### 修复

- 文件页菜单收尾：长按选择面板里「复制到…」补上 Copy 图标；删除重复的「分享文件」系统分享入口，把「创建分享链接」改名为「分享文件」并改用 Share 图标（详情对话框与搜索结果菜单同步）；「查看详情」改为先展示 路径 / 大小 / 修改时间 / 创建时间 / MD5 的属性块（补上创建时间），操作按钮改为对话框左下角一排纯图标（长按图标显示操作名）。
- 修复部分 WAV 无法在应用内播放（ExoPlayer 报 `Source error` /
  `ERROR_CODE_PARSING_CONTAINER_MALFORMED`）：有的广播系统、录音设备与剪辑工具把 `fmt `
  块的 `blockAlign`（一帧的字节数）写错——16 bit 立体声应为 4 却写成 2，同一块的 `byteRate`
  却按 4 算——VLC、系统播放器会忽略这个字段，而 Media3 的 `WavExtractor` 严格校验后判为
  malformed（日志里是 `Expected block size: 4; got: 2`）。回环流服务器在发出第一块时按
  `channels × bitsPerSample / 8` 把该字段改对：网盘上的文件不动、长度也不变，只处理
  PCM / IEEE float / `WAVE_FORMAT_EXTENSIBLE`（ADPCM 等编码的 `blockAlign` 是编码器自己的
  包长，不改），Kotlin 与 Flutter 参照端都能直接播放这类 WAV。
- Kotlin 客户端的 `launcher_icon` 设置在旧配置中缺失时，沿用设备当前启用的启动图标并写回设置，修复从旧 Kotlin 客户端升级后首次启动可能因切换图标别名而关闭应用的问题。
- 收件人公钥改为正确的 ASCII armor 写入 `backup-recipients.asc`，修复重启后收件人密钥列表无法重新解析而丢失的问题。
- Android 关于页改为完整源码的真实说明（GPL-3.0），项目地址与声明改指 BaiduPCS-Go（Apache-2.0、基于其网盘协议层），不再声称「与上游的关系是补丁而非分支产品」；版本号与 Build 号分两行显示，不再在数字中间折行。
- Go 核心登录完成时先绑定搜索索引账号再发布 `Ready` 状态，修复刚登录即刷新索引可能被静默丢弃的问题。
- 创建分享时自动生成 4 位提取码并把 `?pwd=` 拼入返回链接，`OpenShare` 同时兼容带提取码的整段链接，修复百度 `share/pset` 拒绝空提取码（`pwd length param error`）。
- 分享列表按百度返回的剩余秒数换算到期时间，并按 `expiredType=-1` 判断失效；Kotlin 与 Flutter 的分享列表都优先显示“已失效”，修复有效分享被误标和到期时间显示为 1970 年。
- Android 关于、登录与帮助页的安全说明改为 Go 核心实际的 `session.enc` 与应用私有目录 JSON 存储，不再声称使用 Android Keystore AES-GCM。

## [0.16.1] - 2026-12-19

### 修复

- 自动测速只运行一次，重启应用、切换会员等级或升级测速算法都不会自动重测。需要时可在设置中手动重测。

## [0.16.0] - 2026-12-18

### 新增

- Markdown 预览支持按标题跳转，可在工具栏收起或展开目录。
- 长代码预览右侧增加可点击、拖动的缩略图，滚动时固定当前作用域的标题，并用不同颜色区分嵌套括号。窗口较窄时自动收起缩略图和 Markdown 目录。

### 改进

- 扩大工具栏、路径导航、传输操作和预览按钮的点击范围，保持原有外观。
- 升级至 MyGo 1.0.0-beta.14，使用系统窗口事件区分关闭到托盘和退出应用。

## [0.15.1] - 2026-12-15

### 改进

- 按下侧栏开关时图标会轻微缩小，收起侧栏后显示展开箭头。开启「减少动态效果」时箭头直接切换。

## [0.15.0] - 2026-12-15

### 新增

- Windows 可在「设置 → 预览」中选择 PotPlayer 播放网盘视频和音频，支持自动查找或手动指定播放器路径。

### 改进

- 「设置 → 通用」可分别选择是否显示系统托盘或菜单栏图标、关窗后是否继续在后台传输。原有设置保持不变。
- 标题栏左侧统一为单行标题，右侧用圆角标签显示任务状态、项目数量或设置页版本号。

## [0.14.0] - 2026-12-15

### 新增

- 支持保存多个百度网盘账号，点击侧栏头像即可添加或切换。切换时暂停当前传输，各账号独立保存任务记录，退出登录仅移除当前账号。

### 改进

- macOS 改用仅当前用户可读写的本地文件保存登录密钥，减少更新后的密码提示。迁移旧登录状态时可能仍需授权一次。请勿分享应用数据目录，其中同时包含密钥和加密凭据。

## [0.13.0] - 2026-12-14

### 新增

- 外部播放器可选 mpv、VLC 和 macOS 上的 IINA。每个播放器可以单独指定路径，原有 mpv 设置继续生效。
- 在设置中开启关闭窗口时隐藏到系统托盘（macOS 为菜单栏），传输可在后台继续。从状态图标可恢复主窗口或退出。

### 修复

- 修复在视频悬停卡片上快速移动指针后画面停在旧位置的问题。移出卡片会取消读取，格式不支持或读取失败时可重试或切换到完整播放。

### 改进

- 移除文件工具栏的详情按钮和右侧详情栏，保留底部状态栏和文件「显示详情」操作。
- 左侧导航栏改为固定宽度，通过按钮或快捷键展开、收起时平滑滑动，并跟随系统的减少动态效果设置。
- 文件、分享、离线下载和回收站的刷新按钮会显示按压和加载状态，刷新期间避免重复请求。

## [0.12.2] - 2026-12-14

### 修复

- Fix toolbar flicker when a long folder path folds the controls before their first width measurement

## [0.12.1] - 2026-12-14

### 改进

- Keep the sidebar toggle beside the window controls so repeated clicks work in place

## [0.12.0] - 2026-12-14

### 新增

- 侧栏和文件详情栏可拖动调宽，窄窗口打开详情时自动收起左栏。打开设置、切换侧栏的快捷键可自定义。
- 拖入本地文件时可以直接放到目标文件夹，悬停片刻还能继续进入下一级目录。
- 搜索框提供最近搜索词和文件夹建议，结果高亮匹配的文件名。文本、代码和 Markdown 预览支持文内查找。
- 悬停图片或视频文件名可查看预览卡片。点击「预览视频画面」后，左右移动指针即可浏览视频片段。

### 改进

- macOS 版改用固定签名。首次升级时，钥匙串可能再请求一次授权。确认请求来自 BaiduNetGo 后选择「始终允许」，后续更新即可沿用授权。
- 升级到 MyGo v1.0.0-beta.13，缩略图和传输进度按需刷新，降低大目录浏览时的界面更新开销。
- 改进高分屏 PDF 渲染、缩略图内存回收和触控板交互，补充音频进度和传输速度提示，分享提取码可整段粘贴。

## [0.11.0] - 2026-12-14

### 新增

- 每次启动时自动检查 GitHub 上的新版本，也可在「设置 → 关于」或 macOS 应用菜单中点「检查更新…」。发现新版后可查看更新说明，再决定是否安装。

## [0.10.2] - 2026-12-14

### 修复

- 修复网络波动导致上传重试时丢失进度的问题。续传会保留已完成的分片，合并失败后无需重新上传。

## [0.10.1] - 2026-12-07

### 改进

- Default netdisk searches to the current folder

## [0.10.0] - 2026-12-02

### 改进

- 升级 MyGo 至 0.11.1，获得原生控件状态、焦点和音频解码修复。
- Markdown 预览可展开文档开头的 YAML 或 TOML 元数据。
- 文件名和搜索路径按实际截断结果显示完整文本提示，文件列表的选中高亮跟随原生菜单焦点。

## [0.9.1] - 2026-11-18

### 改进

- Upgrade MyGo to 0.10.0 for faster native UI layout

## [0.9.0] - 2026-11-17

### 改进

- Re-read streamed media on seeks to keep PGS subtitles visible during replay
- Use MyGo native menus, list motion and batched particles to simplify rendering

## [0.8.5] - 2026-11-17

### 改进

- Windows 发布构建使用纯原生 UI 模式，去掉 WebView2 运行时依赖。
- 右键菜单和工具栏菜单统一圆角、间距及淡入淡出动画。
- 文件列表改用 MyGo 内置移位动画，保留删除消散和上传聚合。
- 消散与聚合粒子改为实例化批量绘制，每个粒子只计算一次位移。

### 改进

- 升级 MyGo 至 0.9.2，获得原生界面绘制、音频播放和 Linux 桌面集成修复。
- 传输任务完成或移除后，剩余行平滑移动，并遵循系统减少动态效果设置。
- 搜索结果的长路径优先显示末尾文件夹；Ctrl/Cmd-F 选中已有搜索词，直接输入即可替换。

## [0.8.4] - 2026-11-17

### 改进

- Delay the mpv window until media loads to avoid Wayland color-surface conflicts

## [0.8.3] - 2026-11-09

### 改进

- 升级 MyGo 至 0.8.1，修复 macOS 动画期间 GPU 纹理未及时释放的问题，优化原生界面的文本和 Windows 绘制，并改善中文 Markdown 渲染及拖动取消行为。

## [0.8.2] - 2026-11-02

### 改进

- 升级 MyGo 至 0.7.4，减少 macOS 原生窗口闲置时的唤醒，修复 Windows 启动白闪、窗口边缘显示和长菜单文字裁切，并兼容 macOS 27 的 DMG 构建。

## [0.8.1] - 2026-11-01

### 改进

- Name new folders at the top as rows make room, fly folders and dropped files into their places, restyle the maker as an accent row, and drop the glow ring

## [0.8.0] - 2026-11-01

### 改进

- Move folder creation and uploading into a dashed row ending the files, named in place and lit by files dragged over the window

## [0.7.0] - 2026-11-01

### 修复

- Revert folder creation and drag changes to restore the previous file browser

### 改进

- Create folders in place and drop files onto folders to upload or move them with clear destinations
- Document repository workflows and architecture for coding assistants

## [0.6.1] - 2026-10-29

### 改进

- 升级 MyGo 至 0.7.3，修复 macOS 无文本输入框聚焦时的粘贴、复制和全选快捷键，以及原生对话框显示问题，并修复 Windows 调整窗口大小时内容被放大、裁切的问题。

## [0.6.0] - 2026-10-29

### 改进

- 升级 MyGo 至 0.7.2，图片预览支持 SVG 矢量和 GIF 动画，沿用缩放、拖动、切图和复制图片操作；GIF 在关闭预览后停止解码，并限制解码内存。
- 排序、视图和设置预设使用单选菜单语义，macOS 保留系统菜单的样式。
- 网盘请求和扫码登录跟随系统代理与 PAC 配置，同时保留环境变量的优先级。
- 开发时可用 `e2e` 构建标签和 `MYGO_AUTOMATION` 驱动真实窗口、读取控件与截图。

## [0.5.4] - 2026-10-27

### 改进

- 升级 MyGo 至 0.7.1，修复 macOS 拖动窗口抖动，并获得局部重绘、侧栏折叠动画和输入焦点修复。
- 上传、删除粒子与拖入光圈按 60 帧请求绘制，减少高刷新率屏幕上的持续绘制开销。
- 内置音频预览使用长播放缓冲，缓解 macOS 切换深浅色时的断音，进度跟随实际听到的位置。
- 代码预览支持 Dart、GraphQL、R、Scala 高亮，纯文本和 Markdown 源码使用更宽松的行距。
- 适配新版 Windows 安装包名称，确保安装包上传到发布页，并从便携 ZIP 中排除。

## [0.5.3] - 2026-10-26

### 改进

- Show a name cut short to fit, in a narrow window's list or a grid tile, whole in a tooltip as the pointer rests on it, as Finder does, in the file list, search, recycle bin, shares, transfers, offline downloads, the folder picker and someone's share; names shown whole get none

## [0.5.2] - 2026-10-25

### 改进

- Move to MyGo v0.6.4 (and Go 1.27.3, which it needs), and use what it adds: back and forward, which now come from a touchpad's swipes between pages as well as a mouse's side buttons, step through pictures in the preview as Left and Right do, and the PDF viewer's Cmd-and-scroll zoom ignores a fling's momentum, so pressing Cmd as a scroll coasts no longer zooms by what is left of it
- Bring the course materials up to v0.5.1 for the 10-26 project plan report: add 0-项目规划书, update the requirements, design and management docs to the share links, retries, rename and 21,460 lines now in the code, write the AI notes' prompt statistics and two more cases, rewrite the talk script for the 5-minute deck, and put Word copies of all six under docs/course/word for handing in

## [0.5.1] - 2026-10-25

### 改进

- Zoom PDF previews as pictures zoom, with a pinch, Cmd and the wheel, Cmd +/-/0 and the title bar's buttons, keeping the point under the pointer where it is on its page, and draw them sharp as they grow: each page is drawn again at the new size up to 8 million pixels, and past that the part in view is drawn over it at full sharpness, so memory stays bounded at any zoom

## [0.5.0] - 2026-10-24

### 改进

- Have TestPathFolds find the widths where the path and the tools fold by bisection, since the font decides them and Linux CI's wider text broke the fixed 1500 and 1250 px checks, and check that the tools fold before the path does
- Show the sharer's photo in a share's preview, not the account's: the share's page names the one signed in "photo" and the sharer "share_photo"
- Open share links before saving them: one found on the clipboard opens by itself as the window comes forward (once per link, never the app's own), or with Cmd-V, showing who shared it, when, for how long and what it holds, its folders to go through with thumbnails, and a mark on each entry to save just those, asking for the password when the link came without one; shares are now read and saved through the web API instead of BaiduPCS-Go's flow
- Fold a folder's tools before its path, however wide the window: they fold whenever the whole path would not fit beside them open and open again only when it still would, so the path no longer folds while the tools could give way nor grows back as the window narrows; and drop the summary under the path, which the status bar repeats, so the path lines up with the tools
- Choose settings numbers from pop-ups of presets, as System Settings does, with the unit beside the setting's name so every control ends at the row's edge, in place of the stepper capsules; limits read 不限速 at zero, and the connection and file counts show only when chosen by hand, what auto-tuning chose being in the measurement's details
- Drop the empty unit place after every number capsule, which left a blank strip at the end of each row: a unit shows after its capsule only where there is one and the value has it, and a held plus keeps stepping as the unit coming in moves the capsule, the press followed wherever the pointer goes
- Put a setting's unit after its number capsule instead of inside it, in a place of one width after every capsule so that they line up and hold still as a limit turns to 不限

## [0.4.23] - 2026-10-24

### 改进

- Fold the folders above the current one into a "…" from the top down when the path is wider than the room the title bar's tools leave, measured from the names, as Finder's path bar does, so the folder's own name shows whole and shortens last, with "…" opening a menu of the folded folders, nearest first; in a narrow title bar the search field also folds into a round button that opens it and the upload button into its icon, leaving the room to the path
- Fold the selection bar's action labels away and open them out over 180 ms as the window narrows past the width that keeps them, instead of dropping them in one frame, through an animated value since MyGo skips layout transitions on frames where the window resized
- Step settings numbers in one capsule, a minus and a plus around the value with its unit, zero limits reading 不限, in place of a boxed field beside an AppKit stepper, and drop the lines under settings that only restated them (自动, 不限速, what auto-tuning picks); the measured speed now shows in manual mode too, as host and block size stay measured, so the rows no longer jump as a held plus turns auto off

## [0.4.22] - 2026-10-24

### 改进

- Update MyGo to 0.6.3, whose hidden scroll bars no longer take a press meant for the row under them, whose Ctrl+V on Windows no longer pastes twice into a name being edited, and whose Metal glyph sampling no longer drops text pixels on older Radeon GPUs
- Show the bare window while the saved session is read at start, in place of a loading animation that only flashed by

## [0.4.21] - 2026-10-23

### 改进

- Drop the line under each speed test card saying why its value was chosen, and the line naming the file measured, keeping a note only where something failed
- Rename a file where its name shows, in the list and the grid, as Finder does, instead of in a dialog: F2, Enter, the menu, the selection bar or a slow second click on the name edit it in place with the name before its extension chosen, Enter or a click away keeps it and Escape goes back

## [0.4.20] - 2026-10-23

### 改进

- Show the speed test's details as a card for each setting, the value chosen large with a column for each value tried and a line saying why it was chosen, in place of rows of bars and raw numbers

## [0.4.19] - 2026-10-22

### 改进

- Have the self-test download its file as listed, so the download is checked against the netdisk's MD5 as the app's are, and fail when the listed MD5 is not the content's

## [0.4.18] - 2026-10-22

### 新增

- Add Finder's shortcuts: Space looks at the file chosen and closes the preview again, Cmd-Down opens and Cmd-Up goes up, Cmd-R reads the folder again, Cmd-1 and Cmd-2 switch list and grid, Cmd-F finds and Cmd-comma opens the settings; the preview takes the focus itself, where its zoom-out button had it and Space pressed it

### 改进

- Let the settings cap the speed of all downloads and of all uploads, so a transfer need not take the whole connection, and ask before quitting or closing the window while transfers go on, which paused them without a word

## [0.4.17] - 2026-10-22

### 改进

- Search reads every page of results, up to 3,000, where it read only the first 500 and said nothing of the rest; searched from a folder, a switch keeps the search to that folder; and searching the same words again searches afresh

## [0.4.16] - 2026-10-22

### 改进

- Read the folder showing again, quietly, when the window comes to the front and every two minutes while it shows, and other folders as they show again, so changes made from the web or a phone appear without pressing refresh
- Fetch thumbnails at the size they show, about 140×90 for list icons and 360×270 for grid tiles where every one was 850×580 (2 MB of memory each), the ones asked for last first, skipping rows scrolled past, and keep up to 256 MB of them on disk across launches, deleted on sign-out

## [0.4.15] - 2026-10-22

### 改进

- Queue the files of a folder a few hundred at a time and tell listeners of changes at most every 50 ms, where each file went through the queue and its listeners alone: queueing 10,000 files took 10,000 notices and 50 million task copies, now 3 and 25,000
- Check a finished download against the content MD5 the listing and the download host agree on, downloading it afresh when it differs, and check the disk has room before a download starts; the listing's scrambled MD5s are decoded, which the info panel showed scrambled

## [0.4.14] - 2026-10-22

### 改进

- Try a failed transfer again by itself, five times over a few minutes, from where it stopped, unless trying again cannot help (session expired, disk or netdisk full, file gone); list a folder to download four subfolders at a time, say so on the transfers page while it does, and tell which folders could not be read instead of leaving their files out silently

## [0.4.13] - 2026-10-22

### 改进

- Go on with an upload paused, failed or left when the app quit from the parts the netdisk already has, keeping its checksums and upload id in transfers.json, where it started over and read the whole file again; an upload the netdisk let go of starts afresh, and the self-test checks a resumed upload against the real netdisk

## [0.4.12] - 2026-10-22

### 改进

- Ask before an upload, move or copy takes a name its folder has, offering to skip, replace or keep both, where uploads overwrote the file there silently and moves and copies failed; replacing puts the old one in the recycle bin, and a copy into its own folder takes a free name

## [0.4.11] - 2026-10-22

### 改进

- Pinch to zoom the image preview about the fingers and pan it with two fingers, as a native viewer does, where two fingers zoomed it before; a mouse wheel still zooms, now about the pointer
- Update MyGo to v0.6.2, which hovers the row that takes a removed one's place under a still pointer, shows the right cursor on scroll bars, brings the window forward on a second launch on Windows and Wayland, and reports touchpad pinches

## [0.4.10] - 2026-10-21

### 改进

- Tell the whole path when the pointer rests on a breadcrumb, the folders folded into "…" on it, and the whole summary on the line under them, which a narrow window cuts short

## [0.4.9] - 2026-10-21

### 改进

- Keep the selection bar on one line in a narrow window: under 660 px of page its actions drop their labels for icons with tooltips, and the count no longer shrinks, which squeezed "已选 1 项" into a column

## [0.4.8] - 2026-10-21

### 改进

- Use MyGo 0.6's loading.dev indicators for the waits that fill a page or stand for a task: a Pulse in the accent on the boot screen, a Ring while a folder loads, a Radar on the speed test's button; the small waits in buttons, rows and dialogs keep AppKit's spinner, which suits the native look

## [0.4.7] - 2026-10-21

### 新增

- Add the software engineering course materials under docs/course: requirements, design, project management, how the app was built with AI and what we learned, and the talk's script, with the code size, tests and history taken from the repository

### 改进

- Choose files by dragging over their rows, as in Finder, with MyGo 0.6's DragSelect (a right-click on a row not chosen now chooses it first, so its menu acts on it), line the speed card's unit up with its figure by baseline instead of a hand-tuned margin, and test dropping a file from Finder with Tester.DropFiles
- Upgrade MyGo to v0.6.0: it redraws only what changed, lays out again only what changed, folds translations out of the general GPU path, and adds the drag select, right-click choosing, row double clicks and Tester.DropFiles the next commits use
- Bring the README up to date: screenshots taken again in the macOS look (the old ones showed the first dark design), and the features added since the release workflow, sign-in migration, auto tuning, the system integration, file details and copying pictures, the specks, the debug variables and the newer packages

## [0.4.6] - 2026-10-20

### 改进

- Keep thumbnails through a folder read again: the cache was keyed by the thumbnail URL, which the netdisk signs afresh with every listing, so deleting one picture refetched and redrew all the others; it is now keyed by the file's fs_id, mtime and size, fakepan signs its thumbnail URLs per listing the same way, and a test deletes a picture and checks the rest keep theirs

## [0.4.5] - 2026-10-20

### 改进

- Give the app an icon, a white cloud with a download arrow on a blue squircle in the accent's colors, drawn by tools/appicon into resources/icon.png, which mygo build turns into the macOS .icns, the Windows executable's icon and the Linux desktop entry's; builds had none and showed the generic app icon

## [0.4.4] - 2026-10-20

### 改进

- Copy pictures: the image preview copies its picture as PNG (a button, Cmd+C, and a right-click menu that also copies the path and zooms, with Cmd+= / Cmd+- / Cmd+0), turned upright as a JPEG's EXIF orientation says; text previews copy their whole text; the file list's and search's menus copy a picture without opening it; tests for all of it (the code landed in 28c0fd0)
- Bring a folder's files in one after another from the top as it first shows, each popping up from a little below and a little smaller, rows 28 ms apart and tiles 45 ms, in place of the placeholders: a folder loading shows nothing, then a spinner if it takes a while, thumbnails on their way show the file's icon again, and the other pages' skeleton rows pulse as they did

## [0.4.3] - 2026-10-20

### 改进

- Sign macOS builds with entitlements that let wazero run its compiled code under the hardened runtime, which a fixed signing identity (-sign, so the keychain's Always Allow survives rebuilds) turns on and which otherwise kills the app as PDFium renders; note how to build signed

## [0.4.2] - 2026-10-20

### 改进

- Delete at once, with no question first, as Finder moves to the trash: the dialog hid the rows dissolving, and the toast still offers to undo it, from the recycle bin; delete apart from the dialogs, which it no longer closes, and keep toasts shorter, 4 s for undoing and 2.5 s for a transfer begun
- Show placeholder tiles while a folder loads in the grid, laid out as its tiles are and shimmering, instead of the list's striped rows

## [0.4.1] - 2026-10-20

### 改进

- Make the specks move every frame and finish: frames that MyGo only paints again do not build the view, so a dissolve's progress, set as the view built, stood still between builds (jumping when the pointer moved) and a deleted row stayed half dissolved until something rebuilt it; the effect now reads its progress as it paints, the view is built again while rows dissolve or uploads catch up, and a dissolve starts from the first frame that shows it, not the last one built, which could be seconds old

## [0.4.0] - 2026-10-20

### 改进

- Files come and go through specks drawn with MyGo's shaders: a deleted row breaks into specks of itself that drift up and away before the rows close up, an upload shows in its folder at once as a cloud of specks that settles into its row as its bytes go up, files dragged over the browser light a ring of flowing color that flares as they drop, and thumbnails on their way shimmer as one wave across the window; the specks search only the cells that can reach a pixel and the shimmer is a plain fill apiece, so a 20-row delete draws in about 2 ms a frame

## [0.3.0] - 2026-10-20

### 改进

- Tie the app to the system: a second launch brings the running window forward instead of running the same transfers into the same files, the Dock icon counts the transfers going and shows their progress, the computer stays awake while they run, a finished download's notification shows the file in its folder and an upload's opens its netdisk folder, and transfers wait queued while the computer is offline or asleep, going on where they were once it is back

## [0.2.0] - 2026-10-20

### 改进

- Show a file's or folder's details, from its context menu, the selection bar or Cmd-I: kind, size in bytes, place, times and MD5, and for a folder what it holds
- Sort the grid view from a menu in the title bar, by name, size or date and either way, as the list sorts by its columns; and in a narrow window fold the title bar's segmented choices into pop-up buttons, as Pulse does, with a narrower search field
- Settings drop the icon tile on every row, show the account's profile photo (fetched all along but never drawn) there and in the sidebar, and center the digits of the number fields, which the input left low: it centers a line only in a box taller than it

## [0.1.1] - 2026-10-20

### 改进

- Ask in CLAUDE.md for each finished task to be committed and pushed without being asked, the push releasing it with the next version
- Expect the netdisk client's v10 STOKEN opened only on Linux, as ReadNetdisk does, so the tests pass on macOS too
- Lay out the grid view in the app instead of ui.GridView, which builds each line as an element: a tile that a resize moved to another line was built anew and jumped there; now every tile is keyed by its file under one parent and glides from where it showed to its new cell, while resizing too
- Restyle as a native macOS app modeled on Pulse: the window's sidebar material, pages on colored tiles, the system typeface instead of IBM Plex, gray groups and striped rows; redo settings with an icon tile on every row, compact number fields with steppers, the speed measurement folded behind 详情 and a storage bar under the account
- Read a file once for every checksum a rapid upload needs, the whole-file MD5 alongside the CRC32 and block MD5s while the next chunk is read, instead of BaiduPCS-Go's checksum package
- Give the netdisk session its own HTTP transport: check certificates, dial with the request's context and timeouts, and spread connections over a host's addresses instead of the library's transport that skipped all three

## [0.1.0] - 2026-10-20

首个版本。

### 新增

- 扫码登录，或粘贴 Cookie / BDUSS+STOKEN；自动沿用本机百度网盘客户端或 BaiduPCS-Go 的登录
- 列表 / 网格浏览、缩略图、拼音排序、面包屑、全盘搜索
- 不落盘预览：图片、文本与代码、Markdown、PDF、音频边下边播，视频交给 mpv
- 文件操作：新建文件夹、重命名、移动 / 复制、删除可撤销、回收站
- 传输：多连接分块下载、断点续传、秒传上传、拖文件进窗口即上传
- 按会员等级测速，自动选择下载线路、连接数、分块大小和同时传输的文件数
- 分享：带提取码与有效期的链接、我的分享、粘贴分享文字一键转存
- 离线下载：HTTP / 磁力链接
- 刻度设计风格，跟随系统深浅色
