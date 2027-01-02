/// 备份进行中的进度卡片：显示整个备份的总进度。
///
/// 备份页把它放在标题下面，点一下打开传输页；传输页自己也放一张，这样
/// 备份跑起来的时候「传输」页里不是空的，备份页的进度跳过去正好看到它。
/// 传输页那张还带暂停 / 停止按钮；暂停后按钮换成「继续」并给一行提示。
library;

import 'package:flutter/material.dart';

import '../core/models.dart';
import 'motion.dart';
import 'tokens.dart';
import 'widgets.dart';

/// 后端 `BackupStatus.phase` 的默认中文名。
///
/// 后端一般会在 `note` 里写好说明（例如「正在读取云端备份目录」），这里只是
/// `note` 为空时（老后端 / 某些阶段）的兜底，两者都没有时原样显示机器名。
String backupPhaseLabel(String phase) => switch (phase) {
  'index' => '读取云端目录',
  'scan' => '遍历本机',
  'hash' => '算本机 MD5',
  'upload' => '上传中',
  'compare' => '等待确认冲突',
  'wait' => '等待你选择',
  _ => phase,
};

/// 备份卡片的整体进度口径：从 0 起步，按「已处理文件数 / 计划文件数」走。
///
/// 以前 walk 扫描时就把已存在未变的文件计入 skipped，而 `plan` 要等 walk
/// 结束才赋值；界面在扫描期拿 `files` 当分母算出接近 100%，plan 一到位又
/// 掉回去。现在的约定：
/// - `plan > 0`：`finished = plan - remaining`（`remaining` 含暂停中的文件，
///   已取消 / 跳过 / 失败算已处理），比例 = `finished / plan`；本轮已结束
///   （`running` 为假且非 `paused`）时按完成 100% 展示。
/// - `plan <= 0`（扫描早期 / 老后端）：运行中不拿 `files` 或
///   `uploaded + skipped` 估比例，一律 0%；文案只报「已扫描 N 个文件」。
///   只有本轮已结束（非暂停）才按完成展示。
/// - 结果始终夹在 0..1。
({double fraction, int finished, int total, bool scanning}) backupProgressView(
  BackupStatus backup,
) {
  final p = backup.progress;
  final ended = !backup.running && !backup.paused;
  if (backup.plan > 0) {
    final finished = ended
        ? backup.plan
        : (backup.plan - backup.remaining).clamp(0, backup.plan).toInt();
    return (
      fraction: (finished / backup.plan).clamp(0.0, 1.0),
      finished: finished,
      total: backup.plan,
      scanning: false,
    );
  }
  if (ended) {
    return (
      fraction: 1.0,
      finished: p.uploaded + p.skipped + p.failed,
      total: 0,
      scanning: false,
    );
  }
  return (fraction: 0.0, finished: p.files, total: 0, scanning: true);
}

/// 阶段已持续时长的文案：不足 2 秒不显示计时；满 1 分钟改用分钟、满 1 小时
/// 改用小时（整数取整），其余按秒显示。
String formatPhaseElapsed(String phase, int seconds) {
  if (seconds < 2) return phase;
  if (seconds >= 3600) return '$phase · 已 ${seconds ~/ 3600} 小时';
  if (seconds >= 60) return '$phase · 已 ${seconds ~/ 60} 分钟';
  return '$phase · 已 $seconds 秒';
}

class BackupProgressCard extends StatelessWidget {
  const BackupProgressCard({
    super.key,
    required this.backup,
    this.onTap,
    this.onStop,
    this.onPause,
    this.onResume,
  });

  final BackupStatus backup;

  /// 点整张卡片时调用；给了它就显示「查看传输 ›」。
  final VoidCallback? onTap;

  /// 卡片右侧的停止按钮；备份页顶部已有「停止」，那里不用再给。
  final VoidCallback? onStop;

  /// 运行中时卡片的「暂停」；给了它才显示暂停按钮。
  final VoidCallback? onPause;

  /// 已暂停时卡片的「继续」；给了它才显示继续按钮。
  final VoidCallback? onResume;

  @override
  Widget build(BuildContext context) {
    final p = backup.progress;
    // 整体进度按这一轮的计划数算：`plan` 是这一轮要处理的总文件数，`remaining`
    // 是后端口径的「还要处理多少项」（含暂停中的，已取消 / 跳过 / 失败算已
    // 处理）。扫描期间 `plan` 还没定时不用 `files` 估比例，一律 0%（见
    // [backupProgressView]），这样从 0% 起步、不会先冲到 100% 再掉回来。
    final view = backupProgressView(backup);
    final overall = view.fraction;
    // 运行中未全部完成时向下取整：还剩 1 个文件时别提前显示 100%。
    final percent = overall >= 1.0 ? 100 : (overall * 100).floor();
    final finished = view.finished;
    final totalFiles = view.total;
    final progressLabel = totalFiles > 0
        ? '已处理 $finished / $totalFiles 个文件'
        : (view.scanning
              ? '已扫描 $finished 个文件'
              : '本轮已处理 $finished 个文件');
    final paused = backup.paused;
    // 阶段行：只在运行中、后端给了阶段时显示；暂停时保持原来的提示。
    final phaseText = backup.phase.isEmpty
        ? ''
        : (backup.note.isEmpty
              ? backupPhaseLabel(backup.phase)
              : backup.note);
    final showPhase = backup.running && !paused && phaseText.isNotEmpty;
    // upload speed: prefer top-level speed/uploadSpeed, fall back to summing uploading files
    final showSpeed =
        backup.running &&
        !paused &&
        backup.uploadSpeed.isFinite &&
        backup.uploadSpeed > 0;
    final showPause = !paused && onPause != null;
    final showResume = paused && onResume != null;
    // 还要处理多少项：`plan` 为 0 说明还在扫描 / 老后端没有这个字段，不显示。
    // 已结束（非暂停）时进度按完成展示，剩余项也不该再出现。
    final remaining =
        backup.plan > 0 &&
            backup.remaining > 0 &&
            (backup.running || backup.paused)
        ? backup.remaining
        : 0;
    return BngPressable(
      enabled: onTap != null,
      child: BngCard(
        onTap: onTap,
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              BngChip(
                label: paused ? '备份已暂停' : '备份进行中',
                color: paused ? c.warning : c.accent,
                icon: paused ? Icons.pause_rounded : Icons.sync_rounded,
              ),
              const SizedBox(width: BngSpace.sm),
              Expanded(
                child: Text(
                  '已上传 ${p.uploaded} 个 · 跳过 ${p.skipped} 个 · 失败 ${p.failed} 个',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: BngType.tiny.copyWith(color: c.muted),
                ),
              ),
            ],
          ),
          const SizedBox(height: BngSpace.md),
          // 卡片主体：整个备份的总进度，而不是当前那一个文件的字节数。
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                '$percent%',
                style: BngType.display.copyWith(color: c.text),
              ),
              const Spacer(),
              if (showPause || showResume || onStop != null) ...[
                if (showPause)
                  BngButton(
                    '暂停',
                    filled: false,
                    icon: Icons.pause_rounded,
                    onPressed: onPause,
                  )
                else if (showResume)
                  BngButton(
                    '继续',
                    filled: false,
                    icon: Icons.play_arrow_rounded,
                    onPressed: onResume,
                  ),
                if (onStop != null) ...[
                  const SizedBox(width: BngSpace.sm),
                  BngButton(
                    '停止',
                    filled: false,
                    danger: true,
                    icon: Icons.stop_rounded,
                    onPressed: onStop,
                  ),
                ],
              ],
            ],
          ),
          const SizedBox(height: BngSpace.sm),
          BngProgress(value: overall, height: 8),
          if (showSpeed) ...[
            const SizedBox(height: BngSpace.xs),
            Row(
              children: [
                Icon(Icons.upload_rounded, size: 13, color: c.accent),
                const SizedBox(width: BngSpace.xs),
                Expanded(
                  child: Text(
                    '上传 ${formatSpeedText(backup.uploadSpeed)}',
                    key: const ValueKey('backup-upload-speed'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BngType.tiny.copyWith(color: c.accent),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: BngSpace.sm),
          Row(
            children: [
              Expanded(
                child: Text(
                  progressLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BngType.tiny.copyWith(color: c.muted),
                ),
              ),
              if (remaining > 0) ...[
                Text(
                  '剩余 $remaining 项',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BngType.tiny.copyWith(color: c.accent),
                ),
                const SizedBox(width: BngSpace.sm),
              ],
              if (onTap != null) ...[
                const SizedBox(width: BngSpace.sm),
                Text('查看传输', style: BngType.tiny.copyWith(color: c.accent)),
                Icon(Icons.chevron_right_rounded, size: 15, color: c.accent),
              ],
            ],
          ),
          // 现在卡在哪个阶段、卡了多久：只有总数在走时不说明原因，用户会以为
// 备份卡死了。`phaseSeconds` 太短（刚进这个阶段）就不写计时；
// 满 1 分钟按分钟、满 1 小时按小时显示。总上传速度在下方速度行单独展示。
          if (showPhase) ...[
            const SizedBox(height: BngSpace.xs),
            Text(
              formatPhaseElapsed(phaseText, backup.phaseSeconds),
              maxLines: 4,
              softWrap: true,
              overflow: TextOverflow.ellipsis,
              style: BngType.tiny.copyWith(color: c.muted),
            ),
          ],
          if (paused) ...[
            const SizedBox(height: BngSpace.sm),
            Text(
              '备份已暂停，已上传的文件不会重复',
              style: BngType.tiny.copyWith(color: c.warning),
            ),
          ],
          // 当前正在传的那个文件只留一行小字，说明进度条走到哪了。
          if (p.file.isNotEmpty) ...[
            const SizedBox(height: BngSpace.sm),
            Text(
              '正在上传 ${p.file}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BngType.tiny.copyWith(color: c.muted),
            ),
          ],
        ],
      ),
      ),
    );
  }
}
