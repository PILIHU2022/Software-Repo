# BaiduNetGo 备份加密迁移到 OpenPGP v2（RFC 9580 / PQC / sq 互通）

## 变更目的

- 把备份加密的底层从 gpg 命令行（go-crypto openpgp v1）迁移到 Go 核心内置的
  `github.com/ProtonMail/go-crypto v1.5.2` 的 `openpgp/v2`（RFC 9580）：新生成密钥默认
  PQC v6，另提供 RSA-3072 / Ed25519 兼容档，与 `sq`（Sequoia）互通，并继续兼容旧
  `.gpg` 文件与旧 v4 密钥。
- Android 备份页的加密子设置（加密范围、加密方式、加密密码、收件人、签名、签名密钥）
  仅在用户开启「加密备份」或选择对应方式后显示；签名密钥生成增加算法档选择。

## 修改文件

Go 核心：

- `desktop/baidunetgo/internal/pgp/pgp.go`
- `desktop/baidunetgo/internal/pgp/keys.go`
- `desktop/baidunetgo/internal/pgp/pgp_test.go`
- `desktop/baidunetgo/internal/pgp/keys_test.go`
- `desktop/baidunetgo/internal/pgp/algorithms_test.go`（新增）
- `desktop/baidunetgo/internal/pgp/legacy_v1_test.go`（新增）
- `desktop/baidunetgo/internal/pgp/sq_interop_test.go`（新增）
- `desktop/baidunetgo/internal/service/backup.go`
- `desktop/baidunetgo/internal/service/backup_keys_test.go`
- `desktop/baidunetgo/internal/webapi/server.go`
- `desktop/baidunetgo/internal/webapi/backup_key_generate_test.go`（新增）

Android：

- `desktop/baidunetgo/android/.../ui/BackupEncryptionVisibility.kt`（新增）
- `desktop/baidunetgo/android/.../ui/screens/BackupScreen.kt`
- `desktop/baidunetgo/android/.../ui/screens/GalleryBackupScreen.kt`
- `desktop/baidunetgo/android/.../ui/components/KeyDialogs.kt`
- `desktop/baidunetgo/android/.../ui/AppViewModel.kt`
- `desktop/baidunetgo/android/.../goapi/BngApi.kt`
- `desktop/baidunetgo/android/app/src/main/res/values/strings.xml`
- `desktop/baidunetgo/android/app/src/test/.../ui/BackupEncryptionVisibilityTest.kt`（新增）
- `desktop/baidunetgo/android/app/src/test/.../goapi/BngApiTest.kt`

Flutter 与文档：

- `desktop/baidunetgo/flutter/lib/screens/backup.dart`
- `desktop/baidunetgo/flutter/lib/core/api.dart`
- `desktop/baidunetgo/flutter/lib/core/store.dart`
- `desktop/baidunetgo/README.md`
- `desktop/baidunetgo/docs/development.md`
- `desktop/baidunetgo/CHANGELOG.md`
- 根 `README.md`、`README.zh-CN.md`（旧的“gpg -d 都能解开”表述改为 RFC 9580 / sq 表述）

## 主要行为变化

- `internal/pgp` 整体迁到 `openpgp/v2`：`Key = *v2.Entity`，`EncryptKeys` 对 v6/无收件人
  使用现代配置（AES-256/OCB、Argon2 S2K、SEIPD v2）；有 v4 收件人时自动回退经典
  SEIPD v1 / Iterated+Salted S2K，gpg 2.4 可解。`Decrypt`/`DecryptAny` 自动识别
  ASCII Armor 与二进制，兼容旧 gpg v4 / SEIPD v1 `.gpg` 文件与 v6 消息。
- 密钥生成：`GenerateKeyPair` 默认 `pqc`（v6 主密钥 ML-DSA-65+Ed25519、v6 加密子密钥
  ML-KEM-768+X25519）；`GenerateKeyPairWithAlgorithm` / `ParseKeyAlgorithm` 新增
  `rsa3072`、`ed25519` 兼容档（v4，gpg 2.4 可导入）。`POST /api/backup/keys/generate`
  新增可选 `algorithm` 字段（缺省/空 = pqc），`GenerateBackupKeyPairWithAlgorithm` 与
  Flutter 的 `generateBackupKey(..., {String? algorithm})` 可选参数对应；原三参
  `GenerateBackupKeyPair` 保持兼容；未知算法名报错。
- 错误语义保持：`ErrPassphrase` / `ErrNotEncrypted` / `ErrSignature` / `ErrNoKey` /
  `ErrNotPrivateKey` / `ErrNoKeys`；未知签名者（SignedBy==nil）与签名不匹配都映射
  `ErrSignature`，AEAD 篡改（读取阶段）也映射 `ErrPassphrase`。`Suffix` 仍为 `.gpg`，
  `BackupStatus` 结构未变。
- Android 备份页：新增可单测的 `backupEncryptRows(folderEncrypt, mode, sign)` 与
  `galleryEncryptRows(albumEncrypt, mode)`；只有开启「加密备份」后显示加密范围、方式、
  密码（模式含密码时）、收件人（模式含密钥时）、签名，签名密钥仅在签名开启时显示。
  签名密钥生成对话框新增算法档（PQC 推荐 / RSA-3072 / Ed25519），`generateBackupKey`
  与 `AppViewModel.generateSigner` 透传 `algorithm`。
- 文案：`strings.xml` 与 Flutter 的 `.gpg` 说明、导入提示改为 OpenPGP RFC 9580 / sq，
  旧文件仍可用 gpg；`settings_gpg_note`、`help_backup_body` 同步。

## 实际验证

Go（工作区 `.gomodcache` / `.gocache`，`GOPROXY=off`，`GOMAXPROCS=12`；注：
`.cache/go-mod` 缺 `github.com/Eyevinn/mp4ff v0.65.0`，全量验证用 `.gomodcache`）：

- `gofmt -l internal cmd` → 无输出
- `go vet ./internal/... ./cmd/...` → 通过
- `go test -count=1 -p 12 ./internal/pgp/... ./internal/service/... ./internal/backup/...`
  → `ok`（pgp 6.5s、service 31.9s、backup 0.2s）
- `go test -count=1 -p 12 ./internal/... ./cmd/...` → 全部 `ok`
- `go build ./...` → 通过
- `internal/pgp` 测试覆盖：v2 自身往返、旧 gpg→Go、Go v4 密钥→gpg、sq↔Go 双向
  （收件人/签名/密码、armor/二进制、PQC 与 rsa3072）、v1 旧实现生成的旧文件/旧密钥、
  三档算法、篡改与错误语义（sq 测试在无 `sq` 时 skip；本机 sq 1.4.1、gpg 2.4.9）

Android：

- `./gradlew :app:testDebugUnitTest --max-workers=12` → BUILD SUCCESSFUL，202 tests 0 failed
  （1 既有 skip）
- `BackupEncryptionVisibilityTest`：7 个用例；`BngApiTest` 新增 algorithm 转发用例

Flutter：

- `flutter test` → 203 个测试通过；`flutter analyze` 仅 50 个既有 info

后续 Android 构建与真机 adb 验证（2026-12-26 16:39–16:47）：

- `scripts/build-baidunetgo-kotlin.sh` → 构建成功，产物
  `dist/baidunetgo-kotlin-android/BaiduNetGo-0.16.1.17.17.apk`
  （versionCode 161170017，versionName 0.16.1.17.17，sha256
  `1fd8ab101cfd04ad6414992158e404342e09d4e907c4cc4d639383b65b29eabe`，
  `jni_16kb_aligned=true`）
- `adb install -r --no-incremental` → `Success`；161170016 → 161170017，
  firstInstallTime 保持 2026-12-06 14:34:32（数据保留）
- `am start -W` → `Status: ok`，进入已登录文件页
- 真机 UI：初始备份页仅「加密备份」开关；开启后出现 加密范围/加密方式/加密密码/签名
  （无 收件人、无 签名密钥）；切「收件人密钥」只显示 收件人；切「密码+密钥」两者都
  显示；开「签名」显示 签名密钥；签名密钥对话框显示 PQC（推荐）/ RSA-3072 / Ed25519
  三档且切换描述变化；用 PQC 档实际生成密钥对成功（“密钥对已生成”+公钥）；移除后
  提示“已移除签名密钥”；随后恢复原设置（加密备份关、仅密码、签名关、移除生成密钥、
  IME 恢复 fcitx）并 force-stop
- logcat crash buffer 0 条、无 ANR、无 app 错误行
- 证据：`.scratch/build-verify/adb-20261226-1639/`，构建日志
  `.scratch/build-verify/build-20261226-1639/build.log`
- 观察（既有显示方式，非本次引入，未改）：签名密钥行显示
  “AdbTest <adb@example.com> <adb@example.com>”（email 重复）——v1 的
  `id.Name` + `id.UserId.Email` 组合同样如此

## 未验证 / 已知限制

- 未验证：实际触发备份上传/加密流程（可能消耗流量、改网盘）；APK 已构建并完成
  adb 安装与界面验证。
- gpg 2.4 不能解 v6 密钥、新 Argon2 对称消息或 AEAD 密码消息；新文件用 `sq` 或兼容
  RFC 9580 的工具解密；向 v4 收件人加密的文件仍用经典格式，gpg 2.4 可解。旧 `.gpg`
  仍可用 gpg 解开。
- Flutter 桌面仍没有生成密钥界面，只新增可选 `algorithm` API 参数。
- 未提交、未推送（按约定）；未改 fdroid。

## 本机 agent 下一步

本次在本机工作区完成并已在本机验证，无需 VPS 同步。改动未 `git commit`/`git push`，
待用户确认后再提交。
