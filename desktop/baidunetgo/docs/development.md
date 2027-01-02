# 开发与发版

BaiduNetGo 是完整源码项目：Linux 与 Windows 桌面界面统一用 Flutter（`flutter/`），Go 核心编译为 `libbngcore.so` / `bngcore.dll` 由 Flutter 经 dart:ffi 加载；Android 为 Kotlin + Jetpack Compose（`android/`，已接入 Go 核心，见 [MIGRATION.md](MIGRATION.md)）；核心用 Go（`internal/`、`cmd/`），协议层以 `baidupcs` 为底层。Flutter Android 源码保留作功能对等参照，CI 不构建。MyGo 界面、根目录入口（`main.go`/`app/`/`mygo.json`）与 `tools/release` 已移除，`go.mod` 不再依赖 `egoist/mygo`。

## 环境

- Go 1.27.3+（见 `go.mod`）
- Flutter SDK（仓库根 `.toolchain/flutter` 或系统安装；构建 Linux / Windows 桌面与 Flutter Android 对等参照）
- Android 构建：JDK 21、Android SDK、NDK 28.0.13004108（Kotlin APK 与 Flutter Android 对等构建）
- Linux 桌面构建：clang、cmake、ninja、pkg-config、GTK 3 开发包、liblzma-dev
- Windows 桌面构建：Windows 构建机上的 Flutter SDK、Visual Studio（Desktop development with C++）、`zip`（无 `zip` 时回退 PowerShell `Compress-Archive`）；交叉编译 `bngcore.dll` 需要 mingw-w64

## 构建

在仓库根目录运行：

```bash
./scripts/build-baidunetgo-flutter.sh --linux-only # Linux 桌面（Flutter）
./scripts/build-baidunetgo-flutter.sh --windows-only # Windows 桌面便携包（Flutter，在 Windows 上运行）
./scripts/build-baidunetgo-kotlin.sh                # Android APK（Kotlin + Go 核心）
./scripts/build-baidunetgo-flutter.sh               # 仅本地对等参考：Flutter Android APK
./scripts/build-baidunetgo-flutter.sh --version-only
```

脚本读取 `VERSION`/`REVISION` 计算版本号，公式与上限见脚本头部：桌面（Linux 与 Windows Flutter）为 `VERSION.REVISION`，Android（Kotlin 与 Flutter 对等构建）为 `VERSION.REVISION.<BUILD_SEQ>`。构建时把默认更新 feed 通过 `-ldflags -X` 内置进 Go 核心，桌面与 Android 分别由 `BNG_DESKTOP_FEED_URL`、`BNG_ANDROID_FEED_URL` 控制；两端 Flutter 桌面与核心 API 读取桌面 feed；Kotlin Android 的「检查更新」由 Kotlin 的 `data/UpdateChecker` 读取 `BuildConfig.UPDATE_FEED_URL`（与 `BNG_ANDROID_FEED_URL` 同值），可在「设置 → 更新 → 更新地址」覆盖为 Android 格式 feed，留空回退内置值。桌面脚本在生成 `libbngcore.so` / `bngcore.dll` 后用 grep 校验 `-X` 链接的 feed 字符串确实存在，CI 另做独立校验。桌面构建拒绝不高于 `0.10.0.97` 的版本。`scripts/test-baidunetgo-version.sh` 覆盖桌面版本的 `0.10.0.96`/`0.10.0.97` 拒绝与 `0.10.0.98` 接受用例。

只构建 Go 核心：

```bash
cd desktop/baidunetgo
tools/build-bngcore-desktop.sh build
tools/build-bngcore-windows.sh build   # 生成 bngcore.dll（本机或 mingw 交叉）
tools/build-bngcore-android.sh "" arm64-v8a
```

## 测试

```bash
cd desktop/baidunetgo
go vet ./internal/... ./cmd/...
go test ./internal/... ./cmd/...
go build ./...
cd flutter
flutter test
cd ../android
./gradlew :app:testDebugUnitTest --max-workers=12
```

版本与 feed 回归：

```bash
./scripts/test-baidunetgo-version.sh
./scripts/test-baidunetgo-feed.sh
./scripts/test-baidunetgo-android-feed.sh
./scripts/test-baidunetgo-demygo.sh
```

## 调试

```bash
cd desktop/baidunetgo
BAIDUNETGO_FAKE=1 go run ./cmd/bngcore   # 无头核心 + 内置模拟网盘
```

`cmd/bngcore` 会打印 `{port,token,version}`；Flutter 通过本机 HTTP/JSON + SSE 与它通信，Kotlin 通过薄 JNI（`goapi/GoCore`、`BngApi`）启动并用同一本机 API 通信。`cmd/fakepand` 可单独启动假网盘。Android 后台由 WorkManager/前台服务驱动：`Config.Background` 关闭 Go 核心自己的定时器，`BngStart`/`nativeStart` 与 `BngStop`/`nativeStop` 使用引用计数，`/api/backup/run` 的 `background` 请求受网络/省电门控并在冲突时静默跳过。Windows 桌面开发可在 `desktop/baidunetgo/flutter` 下运行 `tools/build-bngcore-windows.sh ../../build` 后执行 `flutter run -d windows --dart-define=BNG_VERSION=0.16.1.17`。

`scripts/test-baidunetgo-demygo.sh` 为纯静态检查（不编译代码），会确认 MyGo 入口、`tools/release`、`internal/fontconfig`、旧构建脚本以及 `go.mod`/`go.sum` 中的 `egoist/mygo` 均已移除。

## 发版

- 版本由 `VERSION`（`MAJOR.MINOR.PATCH`）与 `REVISION` 手工维护；每次改动应递增 `REVISION`（或 `VERSION`），CI 用 `github.run_number` 作为 Android 构建序号。桌面版本为 `VERSION.REVISION`，Android 为 `VERSION.REVISION.<BUILD_SEQ>`。
Flutter 桌面调试：

```bash
cd desktop/baidunetgo
BNG_UPDATE_FEED_URL=https://example.com/update.json tools/build-bngcore-desktop.sh build
cd flutter
flutter run -d linux --dart-define=BNG_VERSION=0.16.1.17
```

Linux 桌面开发时也可把 `BNG_CORE_LIB` 指向生成的 `libbngcore.so` 绝对路径；Windows 桌面把 `bngcore.dll` 放在 `baidunetgo.exe` 同目录（或用 `BNG_CORE_LIB` 指定）。调试窗口尺寸可用环境变量 `BNG_WINDOW=WxH` 覆盖，假网盘用 `BAIDUNETGO_FAKE=1` 或 `--dart-define=BNG_FAKE=true`。

- `.github/workflows/baidunetgo.yml` 在推送到 `desktop/baidunetgo/**`、构建/feed 脚本或手动触发时运行：`test` → 桌面（Linux Flutter + Windows Flutter）与 `android`（Kotlin APK）→ 发布 Release、更新 feed、F-Droid；CI 不构建 Flutter Android。
- 发布流程与 feed 生成在仓库根 `scripts/`；不要手工伪造 feed 或覆盖已发布 APK。桌面 feed 列出 `linux-amd64` 与 `windows-amd64`。
- 不再构建 Arch，也不再构建 NSIS MyGo 安装包；Windows 桌面发布 `BaiduNetGo-<version>-windows-amd64.zip` 便携包，Linux 桌面发布 `BaiduNetGo-<version>-linux-amd64.tar.gz`。
- 桌面更新：Windows 与 Linux Flutter 界面统一通过 Go 核心 `internal/updates` 读取桌面 feed（`windows-amd64` zip / `linux-amd64` tar.gz）。Linux 对可写目录支持应用内覆盖安装（同步替换程序及旁边的 `lib/`、`data/`，重启后生效）；Windows 因运行中的 exe/dll 被系统锁定，下载 zip 后「更新应用」按钮会在资源管理器中定位该 zip 并引导用户退出应用后解压覆盖到安装目录，不接入上游 MyGo 签名更新器。

## 音频兼容：WAV 的 blockAlign

个别广播系统、录音设备和剪辑工具写出的 WAV 在 `fmt ` 块里把 `blockAlign`（一帧的字节数）
写错：PCM 16 bit 立体声应当是 4，文件里却是 2，而同一块的 `byteRate` 反而是按 4 算的。VLC
与系统播放器忽略这个字段照常播放，Media3 的 `WavExtractor` 则严格校验并报
`Expected block size: 4; got: 2`，ExoPlayer 随后显示 `Source error` /
`ERROR_CODE_PARSING_CONTAINER_MALFORMED`。

`internal/stream` 的回环流服务器（`wavfix.go`）在发出第一块数据时按
`channels × bitsPerSample / 8` 把这一个字段改对，因此 Kotlin 内置播放器与 Flutter 参照端
都能直接播放这类文件：网盘上的文件不动、响应长度不变，只处理 PCM、IEEE float 与
`WAVE_FORMAT_EXTENSIBLE`；ADPCM 等编码的 `blockAlign` 是编码器自己的包长，不改，`JUNK` 等
块排在 `fmt` 之前也能定位，非 WAV 内容即使叫 `.wav` 也不改。

## 备份加密（OpenPGP / sq）

备份加密在 Go 核心 `internal/pgp` 中完成，使用
`github.com/ProtonMail/go-crypto v1.5.2` 的 `openpgp/v2`（RFC 9580），不再调用 gpg 命令行，
与 `sq`（Sequoia）互通。加密方式（密码、收件人公钥、密码 + 公钥）、签名与密钥导入的既有
设置保持兼容；`.gpg` 后缀保留以兼容已上传文件和旧备份状态，`BackupStatus` 结构不变。

- **密钥**：`POST /api/backup/keys/generate` 接受可选的 `algorithm` 参数（Flutter 侧
  `Api.generateBackupKey`/`Store.generateBackupKey` 也提供同名可选参数）：
  - 默认 `pqc`：v6 主密钥 ML-DSA-65+Ed25519（签名/认证）+ v6 加密子密钥 ML-KEM-768+X25519；
  - `rsa3072`：v4 RSA-3072；
  - `ed25519`：v4 EdDSA/Curve25519 兼容档。

  Android 的密钥生成对话框可选择这三档；Flutter 桌面目前没有生成密钥界面（仅保留 API）。
  已有 v4 密钥（RSA、ECDSA、ECDH、EdDSA 等）和 v6 密钥都可以导入并用于加密/签名。
- **新消息**：默认按 RFC 9580 输出——密码消息使用 v6 SKESK + Argon2、AES-256、AEAD OCB；
  向 v6 密钥加密使用 v6 PKESK。向 v4 收件人加密时自动回退经典格式（v4 PKESK、SEIPD v1），
  gpg 2.4 可以解密。
- **解密与兼容**：读取时自动识别 ASCII Armor 与二进制；兼容旧 `gpg` 产生的 v4/SEIPD v1
  `.gpg` 文件。旧文件仍可用 gpg 2.4 解密；新文件用 `sq decrypt` 或兼容 RFC 9580 的工具
  解密。gpg 2.4 不能解 v6 密钥、新 Argon2 消息或 AEAD 密码消息，不能用它验证这些新文件
  （除非该文件按 v4 收件人格式生成）。
- **签名**：仍由备份设置中的「签名」开关控制；私钥在导入时提供保护口令（未加密可留空），
  签名按密钥版本使用 v4 或 v6 格式。

## 界面图标

Android 客户端的界面图标全部使用 [Mage Icons](https://mageicons.com/)（Apache-2.0，上游
`https://github.com/Mage-Icons/mage-icons`，pinned commit
`eef3df3c9690256e0c4a2170c335c83f004e236c`，`svg/stroke`）的 61 个图标：
`android/app/src/main/res/drawable/mage_*.xml` 是由官方 SVG 转换来的 vector drawable，
`android/app/src/main/java/com/pengstem/baidunetgo/ui/icons/MageIcons.kt` 是
`@DrawableRes` 常量表（`MageIcons.X`，配 `painterResource`）。改图标时同时增改对应的
`mage_*.xml` 与 `MageIcons.kt` 条目。许可证全文、逐图标来源与 SHA-256 见
`android/app/src/main/assets/licenses/mage-icons/`（`License.txt`、`NOTICE.md`、`readme.md`）。

## 历史文档

`docs/course/` 是上游课程材料，保留作历史参考；其中提到的 MyGo 界面、`app/`、`tools/release` 等已随 Windows 桌面切换为 Flutter 而移除。
