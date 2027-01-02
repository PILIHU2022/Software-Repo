/// 传输页：进行中/已完成，速度与进度，暂停/继续/取消/重试。
library;

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/store.dart';
import '../design/backup_status_card.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';

class TransfersScreen extends StatefulWidget {
  const TransfersScreen({super.key, required this.store});
  final AppStore store;

  @override
  State<TransfersScreen> createState() => _TransfersScreenState();
}

class _TransfersScreenState extends State<TransfersScreen> {
  int _filter = 0; // 0 全部 1 进行中 2 已完成 3 失败

  AppStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    // 备份自己的上传不进任务队列，传输页靠这一份状态在顶部显示备份进度。
    store.refreshTransfers();
    store.refreshBackup();
  }

  List<TransferTask> get _tasks {
    final all = store.transfers.tasks;
    return switch (_filter) {
      1 => all.where((t) => t.state == 'running' || t.state == 'queued' || t.state == 'paused').toList(),
      2 => all.where((t) => t.isDone).toList(),
      3 => all.where((t) => t.isFailed).toList(),
      _ => all,
    };
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 820;
    final t = store.transfers;
    // 两个方向各一枚标签；手机宽度放不进标题行，就换到下一行。
    final speedChips = <Widget>[
      if (t.downSpeed > 0)
        BngChip(
          label: formatSpeedText(t.downSpeed),
          icon: Icons.download_rounded,
        ),
      if (t.upSpeed > 0)
        BngChip(
          label: formatSpeedText(t.upSpeed),
          icon: Icons.upload_rounded,
        ),
      if (t.anyActive && t.downSpeed <= 0 && t.upSpeed <= 0)
        const BngChip(label: '连接中…', icon: Icons.speed_rounded),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(BngSpace.lg, BngSpace.lg, BngSpace.lg, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('传输', style: BngType.display.copyWith(color: c.text)),
                  const Spacer(),
                  const SizedBox(width: BngSpace.sm),
                  BngIconButton(Icons.pause_circle_outline_rounded,
                      tooltip: '全部暂停', onPressed: store.pauseAll),
                  const SizedBox(width: BngSpace.sm),
                  BngIconButton(Icons.play_circle_outline_rounded,
                      tooltip: '全部继续', onPressed: store.resumeAll),
                  const SizedBox(width: BngSpace.sm),
                  BngIconButton(Icons.cleaning_services_rounded,
                      tooltip: '清空已完成', onPressed: store.clearFinished),
                ],
              ),
              if (!wide && speedChips.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: BngSpace.sm),
                  child: Wrap(
                    spacing: BngSpace.sm,
                    runSpacing: BngSpace.sm,
                    children: speedChips,
                  ),
                ),
              const SizedBox(height: BngSpace.md),
              BngSegmented(
                labels: const ['全部', '进行中', '已完成', '失败'],
                index: _filter,
                onChanged: (i) => setState(() => _filter = i),
              ),
              const SizedBox(height: BngSpace.sm),
              if (wide)
                Wrap(
                  spacing: BngSpace.lg,
                  runSpacing: 4,
                  children: [
                    for (final text in [
                      '下载中 ${store.transfers.down}',
                      '上传中 ${store.transfers.up}',
                      '排队 ${store.transfers.queued}',
                      if (store.transfers.threads > 0)
                        '下载 ${store.transfers.threads} 连接 × '
                            '${store.transfers.parallelDown} 个',
                      if (store.transfers.uploadConns > 0)
                        '上传 ${store.transfers.uploadConns} 连接 × '
                            '${store.transfers.parallelUp} 个',
                    ])
                      Text(text,
                          style: BngType.small.copyWith(color: c.muted)),
                  ],
                ),
              if (wide) ...[
                const SizedBox(height: BngSpace.md),
                _DesktopTransferOverview(store: store),
              ],
            ],
          ),
        ),
        if (store.backup.running || store.backup.paused)
          Padding(
            padding: const EdgeInsets.fromLTRB(
                BngSpace.lg, BngSpace.sm, BngSpace.lg, 0),
            child: BackupProgressCard(
              backup: store.backup,
              onPause: store.pauseBackup,
              onResume: store.resumeBackup,
              onStop: store.cancelBackup,
            ),
          ),
        const SizedBox(height: BngSpace.sm),
        Expanded(child: _list()),
      ],
    );
  }

  Widget _list() {
    final tasks = _tasks;
    final files = store.backup.files;
    final backupUploading = files.isNotEmpty;
    if (tasks.isEmpty && !backupUploading) {
      return const BngEmptyState(
        icon: Icons.swap_vert_rounded,
        title: '还没有传输任务',
        subtitle: '在文件页上传或下载，任务会出现在这里',
      );
    }
    // 卡片只说总进度，备份是并发传文件的，这里把同时在传的都列出来；
    // 它和任务卡片一起滚，窄窗口 / 小屏上不会把下面的列表挤爆。
    final lead = backupUploading ? 1 : 0;
    // 文件都处理完了（刚跑完一批、列表里全是跳过 / 失败）时，别说「正在上传」。
    final backupBusy = _backupActivelyProcessing(files);
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(
          BngSpace.lg, BngSpace.sm, BngSpace.lg, 140),
      itemCount: lead + tasks.length + (tasks.isEmpty ? 1 : 0),
      itemBuilder: (context, i) {
        if (lead > 0 && i == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: BngSpace.md),
            child: _BackupUploadFiles(files: files, store: store),
          );
        }
        final index = i - lead;
        if (index >= tasks.length) {
          // 队列空但备份在传：别让空状态看着像「什么都没在传」。
          return Padding(
            padding: const EdgeInsets.only(top: BngSpace.xl),
            child: BngEmptyState(
              icon: Icons.swap_vert_rounded,
              title: '还没有传输任务',
              subtitle: backupBusy
                  ? '备份文件正在上传，见上方列表'
                  : '备份刚处理过的文件见上方列表',
            ),
          );
        }
        return _TransferCard(store: store, task: tasks[index]);
      },
    );
  }
}

class _TransferMetric {
  final IconData icon;
  final String label;
  final String value;
  final String detail;
  final Color color;

  const _TransferMetric({
    required this.icon,
    required this.label,
    required this.value,
    required this.detail,
    required this.color,
  });
}

/// 桌面宽屏传输页顶部的紧凑概览：速度、队列与生效并发策略分块展示，
/// 不再把网速胶囊挤在标题行里。手机宽度仍走原来的紧凑标题行。
class _DesktopTransferOverview extends StatelessWidget {
  const _DesktopTransferOverview({required this.store});
  final AppStore store;

  @override
  Widget build(BuildContext context) {
    final t = store.transfers;
    final failed = t.tasks.where((task) => task.isFailed).length;
    String speedText(double speed, int count) => speed > 0
        ? formatSpeedText(speed)
        : (count > 0 ? '连接中…' : '0 B/s');
    final connections = <String>[
      if (t.threads > 0) '${t.threads} 下载连接',
      if (t.uploadConns > 0) '${t.uploadConns} 上传连接',
    ];
    final metrics = <_TransferMetric>[
      _TransferMetric(
        icon: Icons.south_rounded,
        label: '下行速率',
        value: speedText(t.downSpeed, t.down),
        detail: t.down > 0 ? '${t.down} 个下载任务' : '当前没有下载',
        color: c.success,
      ),
      _TransferMetric(
        icon: Icons.north_rounded,
        label: '上行速率',
        value: speedText(t.upSpeed, t.up),
        detail: t.up > 0 ? '${t.up} 个上传任务' : '当前没有上传',
        color: c.accent,
      ),
      _TransferMetric(
        icon: Icons.queue_play_next_rounded,
        label: '队列概览',
        value: '${t.active} 个进行中',
        detail: '${t.queued} 个排队 · $failed 个失败',
        color: c.warning,
      ),
      _TransferMetric(
        icon: Icons.hub_rounded,
        label: '并发策略',
        value: '下载 ${t.parallelDown} · 上传 ${t.parallelUp}',
        detail: connections.isEmpty ? '使用默认连接数' : connections.join(' · '),
        color: c.folder,
      ),
    ];
    return BngCard(
      padding: const EdgeInsets.all(BngSpace.md),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const gap = BngSpace.sm;
          final columns = constraints.maxWidth >= 820
              ? 4
              : (constraints.maxWidth >= 520 ? 2 : 1);
          final tileWidth =
              (constraints.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final metric in metrics)
                SizedBox(
                  width: tileWidth,
                  child: _TransferMetricTile(metric: metric),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _TransferMetricTile extends StatelessWidget {
  const _TransferMetricTile({required this.metric});
  final _TransferMetric metric;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(BngSpace.md),
      decoration: BoxDecoration(
        color: metric.color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(BngSpace.radiusMd),
        border: Border.all(color: metric.color.withValues(alpha: 0.16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(metric.icon, size: 15, color: metric.color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  metric.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BngType.tiny.copyWith(
                    color: c.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            metric.value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: BngType.heading.copyWith(color: c.text, fontSize: 15),
          ),
          const SizedBox(height: 2),
          Text(
            metric.detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: BngType.tiny.copyWith(color: c.muted),
          ),
        ],
      ),
    );
  }
}

/// 这一批备份文件里还有正在比对 / 上传 / 被单独暂停的（旧后端没有 `state`，
/// 按上传中算）。单独暂停的文件仍在这轮备份里，所以标题照样说「正在上传」。
int _backupStateCount(List<BackupFileProgress> files, String state) =>
    files.where((f) => f.state == state).length;

bool _backupActivelyProcessing(List<BackupFileProgress> files) => files.any(
  (f) =>
      f.state == 'hashing' ||
      f.state == 'uploading' ||
      f.state == 'paused' ||
      f.state.isEmpty,
);

/// 备份并发上传的文件列表。
///
/// 传输页顶部那张 [BackupProgressCard] 只说整个备份的总进度，备份同时会传
/// 2–4 个文件，用户想看见它们在各自走到哪了。列表最多显示 [maxRows] 条，
/// 再多只留一行「还有 N 个文件」。
///
/// 备份是逐个处理文件的：一个一个算本机 MD5、上传、或者因为内容没变跳过，
/// 所以这里不只列上传中的，跳过 / 失败的文件也列出来（带原因），并且不画
/// 进度条——它们没有字节在走。
///
/// 备份跑起来以后，每个还在处理队列里的文件右侧有两枚小按钮：上传 / 比对中
/// 时是「暂停这个文件」+「取消上传这个文件」，单独暂停后换成「继续上传」+
/// 「取消上传这个文件」。整个备份停下来（[active] 为假）时不给按钮，只留状态。
class _BackupUploadFiles extends StatelessWidget {
  const _BackupUploadFiles({required this.files, required this.store});

  /// 最多列这么多条，避免把下方的任务列表挤没了。
  static const int maxRows = 8;

  final List<BackupFileProgress> files;
  final AppStore store;

  /// 备份此刻真的在跑（没被整个暂停 / 停下）才给逐文件的暂停 / 取消按钮。
  bool get active => store.backup.running && !store.backup.paused;

  @override
  Widget build(BuildContext context) {
    final shown = files.take(maxRows).toList();
    final hidden = files.length - shown.length;
    // 还有在比对 / 上传的才叫「正在上传」；都处理完了（比如一批全是跳过）叫
    // 「最近处理」，免得标题说正在上传、列表里却全是「已跳过」。
    final busy = _backupActivelyProcessing(files);
    final uploading = files
        .where((f) => f.state.isEmpty || f.state == 'uploading')
        .length;
    final hashing = _backupStateCount(files, 'hashing');
    final paused = _backupStateCount(files, 'paused');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.upload_file_rounded, size: 15, color: c.accent),
            const SizedBox(width: BngSpace.xs + 2),
            Expanded(
              child: Text(
                // 标题写清各状态的实际数量：列表里还有跳过 / 失败 / 取消的
                // 行，不能把整个列表的文件数都说成「正在上传」。显示条数被
                // maxRows 截断时数量仍是未截断前的真实数量。
                busy
                    ? '备份当前 ${files.length} 个文件'
                      '（上传中 $uploading · 比对中 $hashing · 已暂停 $paused）'
                    : '备份最近处理 ${files.length} 个文件',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: BngType.small
                    .copyWith(color: c.text, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: BngSpace.sm),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final f in shown) _row(f)],
        ),
        if (hidden > 0)
          Padding(
            padding: const EdgeInsets.only(top: BngSpace.xs),
            child: Text(
              '还有 $hidden 个文件',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BngType.tiny.copyWith(color: c.muted),
            ),
          ),
      ],
    );
  }

  /// 一条：文件名（+ 加密标记）和右侧的状态 / 逐文件按钮。
  ///
  /// 上传中（含旧数据没有 `state`）：名字下面一行字节数 / 速度，再下面是细
  /// 进度条与百分比；右侧是「暂停这个文件」+「取消上传这个文件」。
  /// 比对中：右侧状态名，下面一行 note；同样可以单独暂停 / 取消。
  /// 单独暂停：右侧「已暂停」，下面保留字节数、进度条与百分比（不显示残留
  /// 速度），按钮换成「继续上传」+「取消上传这个文件」。
  /// 已跳过 / 失败 / 已取消：只有状态名和原因，不给按钮；它们不画进度条。
  Widget _row(BackupFileProgress f) {
    // 手机这一行很窄：字节与速度里不留空格，否则「19.7 MB / 722 MB ·
    // 48.8 KB/s」会被省略号咬掉单位。
    String tight(String text) => text.replaceAll(' ', '');
    final hashing = f.state == 'hashing';
    final paused = f.state == 'paused';
    // 旧后端没有 `state`：按「正在上传」处理，和以前一样。
    final uploading = f.state.isEmpty || f.state == 'uploading';
    // 暂停时只留已传 / 总量，不显示停住之前的残留速度。
    final speed = uploading && f.speed > 0
        ? tight(formatSpeedText(f.speed))
        : '';
    final (icon, iconColor, label, labelColor) = switch (f.state) {
      'hashing' => (
        Icons.fingerprint_rounded,
        c.accent,
        '比对中',
        c.accent,
      ),
      'paused' => (Icons.pause_rounded, c.warning, '已暂停', c.warning),
      'skipped' => (
        Icons.skip_next_rounded,
        c.muted,
        '已跳过',
        c.muted,
      ),
      'failed' => (
        Icons.error_outline_rounded,
        c.danger,
        '失败',
        c.danger,
      ),
      'canceled' => (Icons.block_rounded, c.muted, '已取消', c.muted),
      _ => (Icons.upload_rounded, c.accent, '', c.muted),
    };
    // 后端给的原因和右侧标签重复时（「已暂停」「已取消上传」）不再多写一行。
    final note = label.isNotEmpty && f.note.startsWith(label) ? '' : f.note;
    final bytesText = [
      '${tight(formatBytesText(f.done))}/${tight(formatBytesText(f.total))}',
      if (speed.isNotEmpty) speed,
    ].join(' · ');
    final percent = f.total > 0
        ? (f.done * 100 / f.total).round().clamp(0, 100)
        : 0;
    final showProgress = uploading || (paused && f.total > 0);
    // 这个文件此刻还能单独操作：整个备份在跑，而且它还在处理队列里。
    final controllable =
        active && f.remote.isNotEmpty && (uploading || hashing || paused);
    return Padding(
      padding: const EdgeInsets.only(bottom: BngSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: iconColor),
              const SizedBox(width: BngSpace.xs + 2),
              // 名字吃掉剩下的宽度并省略；右侧给状态和两枚按钮留够位置。
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            f.name,
                            maxLines: 2,
                            softWrap: true,
                            overflow: TextOverflow.ellipsis,
                            style: BngType.small.copyWith(color: c.text),
                          ),
                        ),
                        if (f.encrypted) ...[
                          const SizedBox(width: BngSpace.xs),
                          Icon(Icons.lock_rounded, size: 12, color: c.muted),
                        ],
                      ],
                    ),
                    // 上传中把字节 / 速度挪到名字下面：右侧要留给按钮，挤在
                    // 同一行的话 360dp 上速度连同单位会被截掉。
                    if (uploading || (paused && f.total > 0))
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text(
                          bytesText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BngType.tiny.copyWith(color: c.muted),
                        ),
                      ),
                  ],
                ),
              ),
              if (!uploading) ...[
                const SizedBox(width: BngSpace.sm),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: BngType.tiny.copyWith(color: labelColor),
                  ),
                ),
              ],
              if (controllable) ...[
                const SizedBox(width: BngSpace.xs),
                if (uploading || hashing)
                  _FileButton(
                    icon: Icons.pause_rounded,
                    tooltip: '暂停这个文件',
                    onPressed: () => store.pauseBackupFile(f.remote),
                  )
                else if (paused)
                  _FileButton(
                    icon: Icons.play_arrow_rounded,
                    tooltip: '继续上传',
                    onPressed: () => store.resumeBackupFile(f.remote),
                  ),
                const SizedBox(width: 2),
                _FileButton(
                  icon: Icons.close_rounded,
                  tooltip: '取消上传这个文件',
                  color: c.danger,
                  onPressed: () => store.cancelBackupFile(f.remote),
                ),
              ],
            ],
          ),
          // 原因单独一行（和名字左边对齐），过长换行；没有 note 就不占位置。
          if (!uploading && note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(
                left: 13 + BngSpace.xs + 2,
                top: 2,
              ),
              child: Text(
                note,
                maxLines: f.state == 'failed' ? 8 : 4,
                softWrap: true,
                overflow: TextOverflow.ellipsis,
                style: BngType.tiny.copyWith(color: c.muted),
              ),
            ),
          if (showProgress) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: BngProgress(
                    value: f.progress.clamp(0.0, 1.0),
                    height: 4,
                    color: c.accent,
                  ),
                ),
                const SizedBox(width: BngSpace.sm),
                Text(
                  '$percent%',
                  maxLines: 1,
                  style: BngType.tiny.copyWith(
                    color: paused ? c.muted : c.accent,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 文件行右侧的紧凑图标按钮。
///
/// 比 [BngIconButton] 小一圈（36×36 的点击区，仍是能点准的大小），一行里放
/// 两枚也不会把名字和状态下挤没了。
class _FileButton extends StatelessWidget {
  const _FileButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(icon, size: 18),
      tooltip: tooltip,
      onPressed: onPressed,
      color: color ?? c.muted,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
    );
  }
}

class _TransferCard extends StatelessWidget {
  const _TransferCard({required this.store, required this.task});
  final AppStore store;
  final TransferTask task;

  @override
  Widget build(BuildContext context) {
    final downloading = task.kind == 'download';
    final color = downloading ? c.success : c.accent;
    final previewable = isPreviewableName(
      task.name.isNotEmpty ? task.name : task.remote,
    );
    final canOpen = downloading &&
        task.isDone &&
        task.state == 'done' &&
        task.local.isNotEmpty;
    final stateLabel = switch (task.state) {
      'running' => downloading ? '下载中' : '上传中',
      'paused' => '已暂停',
      'done' => '已完成',
      'failed' => '失败',
      _ => '排队中',
    };
    return BngPressable(
      enabled: canOpen,
      child: Padding(
        padding: const EdgeInsets.only(bottom: BngSpace.sm),
        child: BngCard(
          padding: const EdgeInsets.all(BngSpace.md),
        onTap: canOpen
            ? () {
                store.openLocalFile(
                  task.local,
                  name: task.name.isNotEmpty
                      ? task.name
                      : task.local.split(RegExp(r'[/\\]')).last,
                );
              }
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    downloading ? Icons.download_rounded : Icons.upload_rounded,
                    color: color,
                    size: 20,
                  ),
                ),
                const SizedBox(width: BngSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(task.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BngType.body.copyWith(
                              color: c.text, fontWeight: FontWeight.w500)),
                      const SizedBox(height: 2),
                      Text(
                        [
                          stateLabel,
                          if (task.isActive && task.speed > 0)
                            formatSpeedText(task.speed),
                          if (task.isActive &&
                              task.speed > 0 &&
                              task.size > task.done)
                            '剩余 ${_etaLabel(task.size - task.done, task.speed)}',
                          if (task.isFailed && task.error.isNotEmpty) task.error,
                          if (!task.isDone && !task.isFailed)
                            '${store.formatSize(task.done)} / ${store.formatSize(task.size)}',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BngType.tiny.copyWith(
                            color: task.isFailed ? c.danger : c.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: BngSpace.sm),
                if (task.isActive || task.state == 'queued')
                  BngIconButton(Icons.pause_rounded, tooltip: '暂停',
                      onPressed: () => store.transferAction('pause', [task.id])),
                if (task.isPaused)
                  BngIconButton(Icons.play_arrow_rounded, tooltip: '继续',
                      onPressed: () => store.transferAction('resume', [task.id])),
                if (task.isFailed)
                  BngIconButton(Icons.refresh_rounded, tooltip: '重试',
                      onPressed: () => store.transferAction('retry', [task.id])),
                if (!task.isDone)
                  const SizedBox(width: 4),
                if (!task.isDone)
                  BngIconButton(Icons.close_rounded,
                      tooltip: '取消',
                      color: c.danger,
                      onPressed: () => store.transferAction('cancel', [task.id])),
                if (task.isDone)
                  BngIconButton(Icons.delete_outline_rounded,
                      tooltip: '移除',
                      onPressed: () => store.transferAction('remove', [task.id])),
              ],
            ),
            if (!task.isDone) ...[
              const SizedBox(height: BngSpace.sm),
              BngProgress(
                value: task.progress,
                color: task.isFailed ? c.danger : color,
              ),
            ],
            if (downloading && !previewable) ...[
              const SizedBox(height: BngSpace.sm),
              Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 13, color: c.muted),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '下载后使用其他应用打开',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BngType.tiny.copyWith(color: c.muted),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
        ),
      ),
    );
  }
}

/// 剩余时间：`不到 1 分钟`、`3 分钟`、`1 小时 20 分`。速度未知时返回空串。
String _etaLabel(int left, double speed) {
  if (left <= 0 || speed <= 0) return '';
  final secs = (left / speed).ceil();
  if (secs < 60) return '不到 1 分钟';
  if (secs < 3600) return '${(secs / 60).ceil()} 分钟';
  final hours = secs ~/ 3600;
  final mins = (secs % 3600) ~/ 60;
  return mins == 0 ? '$hours 小时' : '$hours 小时 $mins 分';
}
