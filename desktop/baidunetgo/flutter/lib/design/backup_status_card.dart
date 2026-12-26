/// 备份进行中的进度卡片：显示整个备份的总进度。
///
/// 备份页把它放在标题下面，点一下打开传输页；传输页自己也放一张，这样
/// 备份跑起来的时候「传输」页里不是空的，备份页的进度跳过去正好看到它。
/// 传输页那张还带暂停 / 停止按钮；暂停后按钮换成「继续」并给一行提示。
library;

import 'package:flutter/material.dart';

import '../core/models.dart';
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
    final totalFiles = p.files;
    final finished = p.uploaded + p.skipped + p.failed;
    final overall = totalFiles <= 0
        ? 0.0
        : (finished / totalFiles).clamp(0.0, 1.0);
    final percent = (overall * 100).round();
    final paused = backup.paused;
    // 阶段行：只在运行中、后端给了阶段时显示；暂停时保持原来的提示。
    final phaseText = backup.phase.isEmpty
        ? ''
        : (backup.note.isEmpty
              ? backupPhaseLabel(backup.phase)
              : backup.note);
    final showPhase = backup.running && !paused && phaseText.isNotEmpty;
    final showPause = !paused && onPause != null;
    final showResume = paused && onResume != null;
    // 还要处理多少项：`plan` 为 0 说明还在扫描 / 老后端没有这个字段，不显示。
    final remaining = backup.plan > 0 && backup.remaining > 0
        ? backup.remaining
        : 0;
    return BngCard(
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
                  '${p.uploaded} 上传 · ${p.skipped} 跳过 · ${p.failed} 失败',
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
          const SizedBox(height: BngSpace.sm),
          Row(
            children: [
              Expanded(
                child: Text(
                  '已处理 $finished / $totalFiles 个文件',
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
          // 备份卡死了。`phaseSeconds` 太短（刚进这个阶段）就不写秒数。
          if (showPhase) ...[
            const SizedBox(height: BngSpace.xs),
            Text(
              backup.phaseSeconds < 2
                  ? phaseText
                  : '$phaseText · 已 ${backup.phaseSeconds} 秒',
              maxLines: 1,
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
    );
  }
}
