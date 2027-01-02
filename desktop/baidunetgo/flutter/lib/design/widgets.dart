/// 通用组件：卡片、列表行、文件瓦片、按钮、分段、空状态、提示。
library;

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/store.dart';
import 'motion.dart';
import 'tokens.dart';

BngColors get c => bngTheme.colors;

/// 圆角卡片。
class BngCard extends StatelessWidget {
  const BngCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(BngSpace.lg),
    this.color,
    this.onTap,
    this.radius = BngSpace.radiusLg,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final VoidCallback? onTap;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final content = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? c.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: c.outline.withValues(alpha: 0.5)),
      ),
      child: child,
    );
    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        onTap: onTap,
        child: content,
      ),
    );
  }
}

/// 分组标题。
class BngSectionTitle extends StatelessWidget {
  const BngSectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(
        left: BngSpace.xs,
        right: BngSpace.xs,
        bottom: BngSpace.sm,
        top: BngSpace.lg,
      ),
      child: Row(
        children: [
          Text(
            text,
            style: BngType.bodyStrong.copyWith(color: c.muted, fontSize: 13),
          ),
          const Spacer(),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// 文件类型图标。
IconData fileIcon(BngFile f) {
  switch (f.kind) {
    case 'folder':
      return Icons.folder_rounded;
    case 'image':
      return Icons.image_rounded;
    case 'video':
      return Icons.movie_rounded;
    case 'pdf':
      return Icons.picture_as_pdf_rounded;
    case 'audio':
      return Icons.audiotrack_rounded;
    case 'archive':
      return Icons.folder_zip_rounded;
    case 'app':
      return Icons.android_rounded;
    case 'text':
      return Icons.description_rounded;
    default:
      return Icons.insert_drive_file_rounded;
  }
}

Color fileColor(BngFile f) {
  switch (f.kind) {
    case 'folder':
      return c.folder;
    case 'image':
      return c.image;
    case 'video':
      return c.video;
    case 'pdf':
      return c.danger;
    case 'audio':
      return c.success;
    case 'archive':
      return c.warning;
    default:
      return c.document;
  }
}

/// 文件前导图标（缩略图可用时用缩略图，否则用类型色块）。
class FileLeading extends StatelessWidget {
  const FileLeading({
    super.key,
    required this.file,
    this.size = 42,
    this.thumbnail = true,
  });

  final BngFile file;
  final double size;
  final bool thumbnail;

  @override
  Widget build(BuildContext context) {
    final color = fileColor(file);
    final borderRadius = BorderRadius.circular(size * 0.28);
    if (thumbnail && file.thumb.isNotEmpty && !file.isDir) {
      return ClipRRect(
        borderRadius: borderRadius,
        child: Image.network(
          file.thumb,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _iconBox(color, borderRadius),
          loadingBuilder: (context, child, progress) =>
              progress == null ? child : _iconBox(color, borderRadius),
        ),
      );
    }
    return _iconBox(color, borderRadius);
  }

  Widget _iconBox(Color color, BorderRadius radius) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: radius,
      ),
      child: Icon(fileIcon(file), color: color, size: size * 0.52),
    );
  }
}

/// 一行文件（列表视图）。
class FileRow extends StatelessWidget {
  const FileRow({
    super.key,
    required this.file,
    required this.selected,
    required this.store,
    this.selectionMode = false,
    this.showDivider = false,
    this.dividerIndent = 16,
    this.onTap,
    this.onDoubleTap,
    this.onLongPress,
    this.trailing,
  });

  final BngFile file;
  final bool selected;
  final AppStore store;
  final bool selectionMode;
  final bool showDivider;
  final double dividerIndent;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final subtitle = file.isDir
        ? '文件夹'
        : '${store.formatSize(file.size)} · ${store.formatTime(file.mtime)}';
    final rowContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: BngSpace.sm, vertical: 2),
      child: AnimatedContainer(
        duration: BngMotion.fade,
        curve: BngMotion.curve,
        decoration: BoxDecoration(
          color: selected
              ? c.accent.withValues(alpha: 0.16)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(BngSpace.radiusMd),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(BngSpace.radiusMd),
            onTap: onTap,
            onDoubleTap: onDoubleTap,
            onLongPress: onLongPress,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: BngSpace.md,
                vertical: 10,
              ),
              child: Row(
                children: [
                  if (selectionMode)
                    Padding(
                      padding: const EdgeInsets.only(right: BngSpace.sm),
                      child: Icon(
                        selected
                            ? Icons.check_circle_rounded
                            : Icons.radio_button_unchecked,
                        size: 20,
                        color: selected ? c.accent : c.muted,
                      ),
                    ),
                  FileLeading(file: file),
                  const SizedBox(width: BngSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BngType.body.copyWith(
                            color: c.text,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BngType.tiny.copyWith(color: c.muted),
                        ),
                      ],
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: BngSpace.sm),
                    trailing!,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (!showDivider) return rowContent;
    return Stack(
      children: [
        rowContent,
        Positioned(
          left: dividerIndent,
          right: dividerIndent,
          bottom: 0,
          child: const BngListDivider(),
        ),
      ],
    );
  }
}

/// 一个文件瓦片（网格视图）。
class FileTile extends StatelessWidget {
  const FileTile({
    super.key,
    required this.file,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    this.onDoubleTap,
  });

  final BngFile file;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback? onDoubleTap;

  @override
  Widget build(BuildContext context) {
    return BngPressable(
      scale: 0.96,
      child: AnimatedContainer(
        duration: BngMotion.fade,
        curve: BngMotion.curve,
        decoration: BoxDecoration(
          color: selected ? c.accent.withValues(alpha: 0.16) : c.surface,
          borderRadius: BorderRadius.circular(BngSpace.radiusLg),
          border: Border.all(
            color: selected
                ? c.accent.withValues(alpha: 0.45)
                : c.outline.withValues(alpha: 0.35),
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(BngSpace.radiusLg),
            onTap: onTap,
            onDoubleTap: onDoubleTap,
            onLongPress: onLongPress,
            child: Padding(
              padding: const EdgeInsets.all(BngSpace.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Center(
                      child: file.isDir
                          ? Icon(
                              Icons.folder_rounded,
                              size: 56,
                              color: fileColor(file),
                            )
                          : file.thumb.isNotEmpty
                          ? ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.network(
                                file.thumb,
                                fit: BoxFit.cover,
                                width: double.infinity,
                                height: double.infinity,
                                errorBuilder: (_, __, ___) => Icon(
                                  fileIcon(file),
                                  size: 48,
                                  color: fileColor(file),
                                ),
                              ),
                            )
                          : Icon(
                              fileIcon(file),
                              size: 48,
                              color: fileColor(file),
                            ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: BngType.tiny.copyWith(color: c.text),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 主按钮。
class BngButton extends StatelessWidget {
  const BngButton(
    this.label, {
    super.key,
    this.onPressed,
    this.icon,
    this.filled = true,
    this.danger = false,
    this.busy = false,
    this.compact = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool filled;
  final bool danger;
  final bool busy;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final bg = danger ? c.danger : c.accent;
    final fg = filled ? c.onAccent : (danger ? c.danger : c.text);
    final child = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (busy)
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        else if (icon != null)
          Icon(icon, size: 18, color: fg),
        if ((icon != null || busy) && !compact) const SizedBox(width: 6),
        // `compact` means "icon only", but a caller that forgets the icon
        // would otherwise get a blank pill, so keep the label in that case.
        if (!compact || (icon == null && !busy))
          Text(
            label,
            style: BngType.bodyStrong.copyWith(color: fg, fontSize: 13),
          ),
      ],
    );
    return BngPressable(
      enabled: !busy && onPressed != null,
      scale: 0.97,
      child: Material(
        color: filled ? bg : bg.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(BngSpace.radiusPill),
        child: InkWell(
          borderRadius: BorderRadius.circular(BngSpace.radiusPill),
          onTap: busy ? null : onPressed,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : BngSpace.lg,
              vertical: compact ? 8 : 10,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 一个图标按钮。
class BngIconButton extends StatelessWidget {
  const BngIconButton(
    this.icon, {
    super.key,
    this.onPressed,
    this.tooltip,
    this.color,
    this.selected = false,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final Color? color;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final button = BngPressable(
      enabled: onPressed != null,
      scale: 0.94,
      child: AnimatedContainer(
        duration: BngMotion.fade,
        curve: BngMotion.curve,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: selected ? c.accent.withValues(alpha: 0.16) : c.surfaceHigh,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Icon(
                icon,
                size: 19,
                color: color ?? (selected ? c.accent : c.muted),
              ),
            ),
          ),
        ),
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

/// 分段控件。
class BngSegmented extends StatelessWidget {
  const BngSegmented({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
    this.compact = false,
  });

  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: c.surfaceHigh,
        borderRadius: BorderRadius.circular(BngSpace.radiusPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < labels.length; i++)
            _BngSegmentChip(
              label: labels[i],
              selected: i == index,
              compact: compact,
              onTap: () => onChanged(i),
            ),
        ],
      ),
    );
  }
}

class _BngSegmentChip extends StatefulWidget {
  const _BngSegmentChip({
    required this.label,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  State<_BngSegmentChip> createState() => _BngSegmentChipState();
}

class _BngSegmentChipState extends State<_BngSegmentChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final highlighted = widget.selected || _hovered;
    final bg = widget.selected
        ? c.accent
        : highlighted
        ? c.surfaceHigher
        : Colors.transparent;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: BngPressable(
          scale: 0.96,
          child: AnimatedContainer(
            duration: BngMotion.fade,
            curve: BngMotion.curve,
            padding: EdgeInsets.symmetric(
              horizontal: widget.compact ? 12 : 18,
              vertical: widget.compact ? 6 : 8,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(BngSpace.radiusPill),
            ),
            child: Text(
              widget.label,
              style: BngType.small.copyWith(
                fontSize: widget.compact ? 12 : 13,
                fontWeight: FontWeight.w600,
                color: widget.selected ? c.onAccent : c.muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 一行设置项。
class BngSettingRow extends StatelessWidget {
  const BngSettingRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.trailing,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: BngSpace.lg,
        vertical: BngSpace.md,
      ),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 20, color: c.muted),
            const SizedBox(width: BngSpace.md),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: BngType.body.copyWith(
                    color: c.text,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: BngType.tiny.copyWith(color: c.muted)),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: BngSpace.md),
            trailing!,
          ],
        ],
      ),
    );
    if (onTap == null) return content;
    return InkWell(onTap: onTap, child: content);
  }
}

/// 「标签 + 值」信息行：值比较短时同行右对齐，放不下时整个值换到下一行，
/// 不做截断（长路径、MD5、密钥这类信息要能看全）。
class BngInfoRow extends StatelessWidget {
  const BngInfoRow({
    super.key,
    required this.label,
    required this.value,
    this.mono = false,
    this.labelWidth = 78,
  });

  final String label;
  final String value;
  final bool mono;
  final double labelWidth;

  @override
  Widget build(BuildContext context) {
    final labelStyle = BngType.small.copyWith(color: c.muted);
    final valueStyle = (mono ? BngType.mono : BngType.small).copyWith(
      color: c.text,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final labelPainter = TextPainter(
          text: TextSpan(text: label, style: labelStyle),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();
        final valuePainter = TextPainter(
          text: TextSpan(text: value, style: valueStyle),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();
        final inline = labelPainter.width + 12 + valuePainter.width <= maxWidth;
        if (inline) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: labelWidth,
                  child: Text(label, style: labelStyle),
                ),
                Expanded(
                  child: SelectableText(
                    value,
                    textAlign: TextAlign.right,
                    style: valueStyle,
                  ),
                ),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: labelStyle),
              const SizedBox(height: 2),
              SelectableText(value, style: valueStyle),
            ],
          ),
        );
      },
    );
  }
}

/// 空状态。
class BngEmptyState extends StatelessWidget {
  const BngEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: c.surfaceHigh,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 34, color: c.muted),
          ),
          const SizedBox(height: BngSpace.lg),
          Text(title, style: BngType.heading.copyWith(color: c.text)),
          if (subtitle != null) ...[
            const SizedBox(height: BngSpace.xs),
            Text(
              subtitle!,
              textAlign: TextAlign.center,
              style: BngType.small.copyWith(color: c.muted),
            ),
          ],
          if (action != null) ...[const SizedBox(height: BngSpace.lg), action!],
        ],
      ),
    );
  }
}

/// 加载中。
class BngLoading extends StatelessWidget {
  const BngLoading({super.key, this.label = '加载中…'});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 26,
            height: 26,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          const SizedBox(height: BngSpace.md),
          Text(label, style: BngType.small.copyWith(color: c.muted)),
        ],
      ),
    );
  }
}

/// 细进度条。
class BngProgress extends StatelessWidget {
  const BngProgress({
    super.key,
    required this.value,
    this.height = 6,
    this.color,
  });

  final double value;
  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: value.clamp(0, 1).toDouble()),
        duration: BngMotion.panel,
        curve: BngMotion.curve,
        builder: (context, animated, _) => LinearProgressIndicator(
          value: animated,
          minHeight: height,
          backgroundColor: c.surfaceHigher,
          valueColor: AlwaysStoppedAnimation(color ?? c.accent),
        ),
      ),
    );
  }
}

/// 字节数按 1024 进制写成紧凑文本：`0 B`、`999 B`、`1.2 KB`、`3.4 MB`。
String formatBytesText(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  if (unit == 0) return '$bytes B';
  final digits = value >= 100 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

/// 网络速度文本：`0 B/s`、`820 B/s`、`1.8 MB/s`。
///
/// [bytesPerSecond] 是字节/秒（后端预览进度与图片分块事件都用这个单位），
/// 和 models.dart 里按 bit 处理的 `formatBps` 区分开。
String formatSpeedText(double bytesPerSecond) {
  if (!bytesPerSecond.isFinite || bytesPerSecond <= 0) return '0 B/s';
  var value = bytesPerSecond;
  var unit = 0;
  while (value >= 1024 && unit < 3) {
    value /= 1024;
    unit++;
  }
  const units = ['B/s', 'KB/s', 'MB/s', 'GB/s'];
  final digits = value >= 100 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

/// 后端 [PreviewProgress]（percent 0..100、total 为字节数）换算成 0..1。
///
/// 总大小未知且还没完成时返回 null，横幅显示不确定进度条。
double? previewProgressFraction(PreviewProgress progress) {
  if (progress.total > 0) return (progress.percent / 100).clamp(0.0, 1.0);
  if (progress.phase == 'ready') return 1.0;
  return null;
}

/// 一次预览下载的进度快照；图片分块事件与后端预览进度都换算成它。
class PreviewFetch {
  const PreviewFetch({
    this.loaded = 0,
    this.total,
    this.speed = 0,
    this.elapsed = 0,
  });

  /// 已读取字节数。
  final int loaded;

  /// 总字节数；未知时为 null（后端返回 0 时也当作未知）。
  final int? total;

  /// 字节/秒。
  final double speed;

  /// 已用秒数。
  final double elapsed;

  /// 0..1；总字节数未知时为 null，进度条因此显示不确定动画。
  double? get fraction {
    final t = total;
    if (t == null || t <= 0) return null;
    return (loaded / t).clamp(0.0, 1.0);
  }
}

/// 预览顶部横幅：说明正在获取，给出百分比/字节数与速度。
///
/// 始终用深色半透明底 + 白色文字，压在图片或视频上读得清，放在浅色主题的
/// PDF 页上也同样清楚。有 [percent] 时画确定进度条，否则画不确定动画。
class PreviewLoadingBanner extends StatelessWidget {
  const PreviewLoadingBanner({
    super.key,
    required this.label,
    this.percent,
    this.done = 0,
    this.total = 0,
    this.speed = 0,
  });

  /// 例如「正在获取 PDF」。
  final String label;

  /// 0..1；null 表示总大小未知。
  final double? percent;
  final int done;
  final int total;

  /// 字节/秒；<=0 时不显示速度。
  final double speed;

  String? _bytesText() {
    if (done <= 0 && total <= 0) return null;
    if (total > 0) {
      return '已缓存 ${formatBytesText(done)} / ${formatBytesText(total)}';
    }
    return '已缓存 ${formatBytesText(done)}';
  }

  String get _semanticsLabel {
    final parts = <String>[label];
    final p = percent;
    if (p != null) parts.add('${(p.clamp(0, 1) * 100).round()}%');
    final bytes = _bytesText();
    if (bytes != null) parts.add(bytes);
    if (speed > 0) parts.add('下载速度 ${formatSpeedText(speed)}');
    return parts.join('，');
  }

  @override
  Widget build(BuildContext context) {
    final fraction = percent?.clamp(0.0, 1.0);
    final bytes = _bytesText();
    final pctText = fraction == null ? null : '${(fraction * 100).round()}%';
    return Semantics(
      container: true,
      // 子级文字只用来画界面；整条横幅作为一个语义节点朗读，避免 TalkBack
      // 把标签、百分比、字节和速度再逐条读一遍。
      excludeSemantics: true,
      label: _semanticsLabel,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: const Color(0xE6151820),
          borderRadius: BorderRadius.circular(BngSpace.radiusMd),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.35),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (fraction == null)
                  const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: Colors.white70,
                    ),
                  )
                else
                  const Icon(
                    Icons.download_rounded,
                    size: 15,
                    color: Colors.white70,
                  ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BngType.small.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (pctText != null)
                  Text(
                    pctText,
                    style: BngType.small.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 4,
                backgroundColor: Colors.white.withValues(alpha: 0.20),
                valueColor: AlwaysStoppedAnimation(c.accent),
              ),
            ),
            if (bytes != null || speed > 0) ...[
              const SizedBox(height: 5),
              Row(
                children: [
                  if (bytes != null)
                    Expanded(
                      child: Text(
                        bytes,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BngType.tiny.copyWith(
                          color: Colors.white.withValues(alpha: 0.82),
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  if (speed > 0)
                    Text(
                      '下载速度 ${formatSpeedText(speed)}',
                      style: BngType.tiny.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 直接从 [ImageStream] 显示网络图片，同时把分块下载事件换算成
/// [PreviewFetch]（累计字节、总字节、按时间平滑的速度）。
///
/// 替换 `Image.network` 使用：加载失败交给 [errorBuilder]，加载中交给
/// [loadingBuilder]，首帧到达后画 [RawImage]。重试时换一个 key（并清掉
/// 图片缓存）即可重新下载。
class BngTrackedNetworkImage extends StatefulWidget {
  const BngTrackedNetworkImage({
    super.key,
    required this.image,
    this.fit = BoxFit.contain,
    this.onProgress,
    this.onLoaded,
    this.onError,
    this.errorBuilder,
    this.loadingBuilder,
  });

  final ImageProvider image;
  final BoxFit fit;

  /// 每收到一块数据回调一次。
  final ValueChanged<PreviewFetch>? onProgress;
  final VoidCallback? onLoaded;
  final void Function(Object error, StackTrace? stack)? onError;
  final Widget Function(BuildContext, Object, StackTrace?)? errorBuilder;
  final Widget Function(BuildContext, PreviewFetch?)? loadingBuilder;

  @override
  State<BngTrackedNetworkImage> createState() => _BngTrackedNetworkImageState();
}

class _BngTrackedNetworkImageState extends State<BngTrackedNetworkImage> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ImageInfo? _info;
  Object? _error;
  StackTrace? _stack;
  PreviewFetch? _fetch;

  int _lastLoaded = 0;
  int? _total;
  DateTime? _lastAt;
  final Stopwatch _clock = Stopwatch();
  double _speed = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_stream == null) _listen();
  }

  @override
  void didUpdateWidget(covariant BngTrackedNetworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) {
      _detach();
      _listen();
    }
  }

  void _listen() {
    final stream = widget.image.resolve(createLocalImageConfiguration(context));
    _stream = stream;
    final listener = ImageStreamListener(
      _onImage,
      onChunk: _onChunk,
      onError: _onError,
    );
    _listener = listener;
    stream.addListener(listener);
  }

  void _detach() {
    final stream = _stream;
    final listener = _listener;
    if (stream != null && listener != null) stream.removeListener(listener);
    _stream = null;
    _listener = null;
    _info?.dispose();
    _info = null;
    _error = null;
    _stack = null;
    _fetch = null;
    _lastLoaded = 0;
    _total = null;
    _lastAt = null;
    _speed = 0;
    _clock
      ..stop()
      ..reset();
  }

  void _onImage(ImageInfo info, bool synchronousCall) {
    if (!mounted) {
      info.dispose();
      return;
    }
    final previous = _info;
    setState(() {
      _info = info;
      _error = null;
      _stack = null;
    });
    previous?.dispose();
    widget.onLoaded?.call();
  }

  void _onChunk(ImageChunkEvent event) {
    final now = DateTime.now();
    final expected = event.expectedTotalBytes;
    if (expected != null && expected > 0) _total = expected;
    if (!_clock.isRunning) {
      _clock.start();
    } else {
      final last = _lastAt;
      if (last != null) {
        final dt = now.difference(last).inMicroseconds / 1e6;
        final delta = event.cumulativeBytesLoaded - _lastLoaded;
        if (dt > 0.005 && delta >= 0) {
          final instant = delta / dt;
          _speed = _speed <= 0 ? instant : _speed * 0.65 + instant * 0.35;
        }
      }
    }
    _lastAt = now;
    _lastLoaded = event.cumulativeBytesLoaded;
    final fetch = PreviewFetch(
      loaded: event.cumulativeBytesLoaded,
      total: _total,
      speed: _speed,
      elapsed: _clock.elapsedMicroseconds / 1e6,
    );
    _fetch = fetch;
    if (mounted) setState(() {});
    widget.onProgress?.call(fetch);
  }

  void _onError(Object error, StackTrace? stack) {
    if (!mounted) return;
    setState(() {
      _error = error;
      _stack = stack;
    });
    widget.onError?.call(error, stack);
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) {
      return widget.errorBuilder?.call(context, error, _stack) ??
          const SizedBox.shrink();
    }
    final info = _info;
    if (info != null) {
      return RawImage(
        image: info.image,
        fit: widget.fit,
        scale: info.scale,
        filterQuality: FilterQuality.medium,
      );
    }
    return widget.loadingBuilder?.call(context, _fetch) ??
        const SizedBox.shrink();
  }
}

/// 小徽章。
class BngChip extends StatelessWidget {
  const BngChip({
    super.key,
    required this.label,
    this.color,
    this.icon,
    this.filled = true,
  });

  final String label;
  final Color? color;
  final IconData? icon;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? c.accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: filled ? tint.withValues(alpha: 0.16) : Colors.transparent,
        borderRadius: BorderRadius.circular(BngSpace.radiusPill),
        border: filled ? null : Border.all(color: tint.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: tint),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: BngType.tiny.copyWith(
              color: tint,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// 提示条（显示 store 的 toast）。
class ToastHost extends StatelessWidget {
  const ToastHost({super.key, required this.store});
  final AppStore store;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        return _buildToasts(context);
      },
    );
  }

  Widget _buildToasts(BuildContext context) {
    final toasts = store.toasts;
    if (toasts.isEmpty) return const SizedBox.shrink();
    // 手机上底部导航浮在页面上，提示条要抬到它上面，否则会挡住点击。
    final narrow = MediaQuery.of(context).size.width < 820;
    return Positioned(
      left: 0,
      right: 0,
      bottom: narrow ? 96 : 24,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final t in toasts)
              Padding(
                key: ValueKey('toast-${t.id}'),
                padding: const EdgeInsets.only(top: 6),
                child: _BngToastEntrance(
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 560),
                    padding: const EdgeInsets.symmetric(
                      horizontal: BngSpace.lg,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: switch (t.level) {
                        'error' => c.danger.withValues(alpha: 0.92),
                        'done' => c.success.withValues(alpha: 0.92),
                        'warning' => c.warning.withValues(alpha: 0.92),
                        _ => c.surfaceHigher,
                      },
                      borderRadius: BorderRadius.circular(BngSpace.radiusPill),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.2),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Text(
                      t.text,
                      style: BngType.small.copyWith(
                        color: t.level == 'info' ? c.text : Colors.white,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Toast 入场：只做轻微上浮（不做 Opacity 0 遮罩，不延迟移除），因此
/// `dismissToasts()` 后一帧 toast 文案就彻底离开组件树。
class _BngToastEntrance extends StatelessWidget {
  const _BngToastEntrance({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (bngAnimationsDisabled(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: BngMotion.fade,
      curve: BngMotion.curveDecelerate,
      child: child,
      builder: (context, value, child) =>
          Transform.translate(offset: Offset(0, 8 * (1 - value)), child: child),
    );
  }
}

/// 简单对话框：标题、内容、按钮。
Future<bool> showBngConfirm(
  BuildContext context, {
  required String title,
  String? message,
  String confirm = '确定',
  String cancel = '取消',
  bool danger = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: message == null
          ? null
          : Text(message, style: BngType.body.copyWith(color: c.text)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(cancel, style: TextStyle(color: c.muted)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(
            confirm,
            style: TextStyle(color: danger ? c.danger : c.accent),
          ),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// 输入一行文字的对话框。
Future<String?> showBngPrompt(
  BuildContext context, {
  required String title,
  String hint = '',
  String initial = '',
  String label = '确定',
}) async {
  final result = await showDialog<String>(
    context: context,
    builder: (context) => _BngPromptDialog(
      title: title,
      hint: hint,
      initial: initial,
      label: label,
    ),
  );
  return (result == null || result.trim().isEmpty) ? null : result.trim();
}

/// [showBngPrompt] 的对话框内容。控制器由 State 持有，路由退场动画结束后
/// 才随 State 一起释放，避免在退场重建时继续使用已 dispose 的控制器。
class _BngPromptDialog extends StatefulWidget {
  const _BngPromptDialog({
    required this.title,
    required this.hint,
    required this.initial,
    required this.label,
  });

  final String title;
  final String hint;
  final String initial;
  final String label;

  @override
  State<_BngPromptDialog> createState() => _BngPromptDialogState();
}

class _BngPromptDialogState extends State<_BngPromptDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          hintText: widget.hint,
          filled: true,
          fillColor: c.surfaceHigher,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(BngSpace.radiusMd),
            borderSide: BorderSide.none,
          ),
        ),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('取消', style: TextStyle(color: c.muted)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(widget.label, style: TextStyle(color: c.accent)),
        ),
      ],
    );
  }
}

/// 悬浮的多选操作条。
class SelectionBar extends StatelessWidget {
  const SelectionBar({
    super.key,
    required this.store,
    required this.children,
    required this.count,
  });

  final AppStore store;
  final int count;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    // 窄屏（手机竖屏）放不下"计数 + 6 个操作 + 关闭"：外边距和内边距都收一收，
    // 中间的操作按钮改成横向滚动，免得这一行画出溢出条纹；计数和关闭仍然固定
    // 在两头，任何宽度下都能点到。
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Container(
      margin: EdgeInsets.symmetric(
        horizontal: narrow ? BngSpace.md : BngSpace.lg,
        vertical: BngSpace.sm,
      ),
      padding: EdgeInsets.symmetric(
        horizontal: narrow ? BngSpace.sm : BngSpace.lg,
        vertical: narrow ? 8 : 10,
      ),
      decoration: BoxDecoration(
        color: c.surfaceHigher,
        borderRadius: BorderRadius.circular(BngSpace.radiusPill),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          BngChip(label: '已选 $count 项', color: c.accent),
          const SizedBox(width: BngSpace.sm),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(mainAxisSize: MainAxisSize.min, children: children),
            ),
          ),
          const SizedBox(width: BngSpace.sm),
          BngIconButton(
            Icons.close_rounded,
            tooltip: '取消选择',
            onPressed: store.clearSelection,
          ),
        ],
      ),
    );
  }
}

/// 同名冲突选择框：保留两者 / 替换（旧的进回收站）/ 跳过。
Future<String?> showConflictDialog(BuildContext context, List<String> names) {
  final preview = names.take(5).join('、');
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('目标文件夹已有同名文件'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            names.length <= 5
                ? '这些名字已存在：$preview'
                : '这些名字已存在：$preview…（共 ${names.length} 个）',
            style: BngType.small.copyWith(color: c.text),
          ),
          const SizedBox(height: BngSpace.md),
          Text(
            '选择怎么处理（对本次所有同名文件生效）：',
            style: BngType.tiny.copyWith(color: c.muted),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('取消', style: TextStyle(color: c.muted)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop('skip'),
          child: Text('跳过', style: TextStyle(color: c.muted)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop('replace'),
          child: Text('替换', style: TextStyle(color: c.danger)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop('rename'),
          child: Text('保留两者', style: TextStyle(color: c.accent)),
        ),
      ],
    ),
  );
}
