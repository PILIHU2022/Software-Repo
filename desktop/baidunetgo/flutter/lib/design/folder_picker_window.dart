/// 大窗口目录选择器骨架：右上角「使用此文件夹」确认按钮、路径/快捷位置栏、
/// 当前目录筛选框与可扩展列表区。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'motion.dart';
import 'tokens.dart';
import 'widgets.dart';

class FolderPickerWindow extends StatelessWidget {
  const FolderPickerWindow({
    super.key,
    required this.title,
    required this.pathLabel,
    required this.canGoUp,
    required this.onGoUp,
    required this.confirmEnabled,
    required this.onConfirm,
    required this.onFilterChanged,
    required this.child,
    this.places = const <Widget>[],
    this.breadcrumb,
    this.footerHint = '点击文件夹进入，文件仅作参考；确认后使用当前所在文件夹。',
  });

  final String title;
  final String pathLabel;
  final bool canGoUp;
  final VoidCallback? onGoUp;
  final bool confirmEnabled;
  final VoidCallback? onConfirm;
  final ValueChanged<String> onFilterChanged;
  final Widget child;
  final List<Widget> places;
  final Widget? breadcrumb;
  final String footerHint;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final inset = screenWidth < 600 ? 12.0 : 32.0;
    return Dialog(
      insetPadding: EdgeInsets.all(inset),
      backgroundColor: c.surfaceHigh,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(BngSpace.radiusXl),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.isFinite
              ? math.min(constraints.maxWidth, 1040.0)
              : 1040.0;
          final height = constraints.maxHeight.isFinite
              ? math.min(constraints.maxHeight, 820.0)
              : 820.0;
          return SizedBox(
            key: const ValueKey('folder-picker-window'),
            width: width,
            height: height,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
                  child: Row(
                    children: [
                      if (screenWidth >= 480) ...[
                        Icon(
                          Icons.folder_open_rounded,
                          size: 22,
                          color: c.folder,
                        ),
                        const SizedBox(width: BngSpace.sm),
                      ],
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BngType.heading.copyWith(color: c.text),
                        ),
                      ),
                      const SizedBox(width: BngSpace.sm),
                      BngButton(
                        '使用此文件夹',
                        key: const ValueKey('folder-picker-confirm'),
                        icon: Icons.check_rounded,
                        onPressed: confirmEnabled ? onConfirm : null,
                      ),
                      const SizedBox(width: BngSpace.xs),
                      BngIconButton(
                        Icons.close_rounded,
                        tooltip: '关闭',
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: BngSpace.lg),
                  child: Row(
                    children: [
                      BngIconButton(
                        Icons.arrow_upward_rounded,
                        tooltip: '上一级',
                        onPressed: canGoUp ? onGoUp : null,
                      ),
                      const SizedBox(width: BngSpace.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (breadcrumb != null) ...[
                              breadcrumb!,
                              const SizedBox(height: 2),
                            ],
                            Text(
                              pathLabel,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: BngType.small.copyWith(color: c.muted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (places.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      BngSpace.lg,
                      BngSpace.sm,
                      BngSpace.lg,
                      0,
                    ),
                    child: Wrap(
                      spacing: BngSpace.sm,
                      runSpacing: 6,
                      children: places,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    BngSpace.lg,
                    BngSpace.sm,
                    BngSpace.lg,
                    BngSpace.sm,
                  ),
                  child: TextField(
                    key: const ValueKey('folder-picker-filter'),
                    onChanged: onFilterChanged,
                    style: BngType.body.copyWith(color: c.text),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '筛选当前文件夹',
                      hintStyle: BngType.small.copyWith(color: c.muted),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: c.muted,
                      ),
                      filled: true,
                      fillColor: c.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(
                          BngSpace.radiusPill,
                        ),
                        borderSide: BorderSide(color: c.outline),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(
                          BngSpace.radiusPill,
                        ),
                        borderSide: BorderSide(color: c.outline),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                    ),
                  ),
                ),
                const BngListDivider(indent: 16, endIndent: 16),
                Expanded(child: child),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      footerHint,
                      style: BngType.small.copyWith(color: c.muted),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
