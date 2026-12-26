# 关于页版本号改为描述下方新行

## 变更目的

「设置 → 关于 → 关于」行的版本号与 Build 号原本在右侧窄的 trailingContent 中，描述
被挤成两行；按用户要求把版本号直接换到描述下方的新行展示。

## 修改文件

- `desktop/baidunetgo/android/app/src/main/java/com/pengstem/baidunetgo/ui/screens/SettingsScreen.kt`

## 主要行为变化

- 「关于」行去掉 `trailingContent = { VersionTag() }`；`supportingContent` 改为
  `Column(verticalArrangement = Arrangement.spacedBy(2.dp))`，先显示
  “百度网盘 Go · Android 客户端”，下方左对齐显示 `版本 x.y.z...` 与 `Build n`。
- `VersionTag(horizontalAlignment: Alignment.Horizontal = Alignment.End)` 增加可选对齐
  参数（默认 End 不变），“当前版本”行保持原 trailing 两行显示。
- 文案/字符串/其它行未改。

## 实际验证

- `scripts/build-baidunetgo-kotlin.sh` → 成功：`BaiduNetGo-0.16.1.17.18.apk`
  （versionCode 161170018，sha256 `03c132285a803201d6ef2b65e626f9eb4b69e6d9b300e294d7b77e258abb5754`）
- `adb install -r --no-incremental` Success：161170017 → 161170018，firstInstallTime 不变
- 真机打开 设置 → 关于：UI dump 显示「百度网盘 Go · Android 客户端」下一行是
  `版本 0.16.1.17.18`，再下一行 `Build 161170018`（左对齐），描述不再被挤成两行；
  截图 `.scratch/build-verify/about-newline-20261226-1652/about-after.png`
- logcat crash buffer 0 条、无 ANR；已 force-stop
- 未重跑 Kotlin 单元测试（仅 UI 布局改动，assembleRelease 编译通过）

## 本机 agent 下一步

本次在本机工作区完成并已在本机验证，无需 VPS 同步。改动未 `git commit`/`git push`，
待用户确认后再提交。
