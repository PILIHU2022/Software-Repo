import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../data/expense_repository.dart';
import '../../services/service_catalog.dart';
import '../../services/service_logo.dart';
import '../../state/app_scope.dart';
import '../../theme/app_theme.dart';
import '../../widgets/expense_strings.dart';
import '../../widgets/expressive.dart';

class StatsPage extends StatefulWidget {
  const StatsPage({super.key});

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  String _period = 'monthly';
  bool _loadedPref = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loadedPref) return;
    _loadedPref = true;
    final stored = AppScope.repo(context).prefs['home_period'];
    if (stored is String) {
      if (stored == 'week') _period = 'weekly';
      if (stored == 'year') _period = 'yearly';
    }
  }

  double get _periodFactor {
    switch (_period) {
      case 'weekly':
        return 12 / 52;
      case 'yearly':
        return 12;
      case 'monthly':
      default:
        return 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repo(context);
    final scheme = Theme.of(context).colorScheme;
    final factor = _periodFactor;

    double expenseTotal = 0;
    double incomeOffset = 0;
    var paidSubscriptions = 0;
    for (final expense in repo.expenses) {
      if (expense.suspended) continue;
      final monthly = repo.convert(
        expense.rawMonthlyPrice,
        expense.currencyCode,
      );
      final amount = monthly * factor;
      if (expense.price < 0 || amount < 0) {
        incomeOffset += amount.abs();
      } else {
        expenseTotal += amount;
        paidSubscriptions++;
      }
    }
    final net = math.max(0, expenseTotal - incomeOffset).toDouble();
    final average = paidSubscriptions == 0
        ? 0.0
        : expenseTotal / paidSubscriptions;
    final slices = _buildSlices(context, repo, factor);

    return Scaffold(
      appBar: AppBar(
        title: Text(tr(context, 'Insights', '支出分析')),
        actions: [
          IconButton(
            onPressed: () => _showInfo(context),
            icon: const Icon(Icons.info_outline_rounded),
            tooltip: tr(context, 'About these numbers', '关于这些数据'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 30),
        children: [
          SizedBox(
            width: double.infinity,
            child: PillSegmented<String>(
              options: const <String>['weekly', 'monthly', 'yearly'],
              selected: _period,
              onChanged: (value) => setState(() => _period = value),
              labelBuilder: (value) => periodLabel(value, context),
            ),
          ),
          const SizedBox(height: 14),
          _SummaryCard(
            period: _period,
            expenseTotal: expenseTotal,
            incomeOffset: incomeOffset,
            net: net,
            average: average,
            subscriptions: paidSubscriptions,
            repo: repo,
          ),
          const SizedBox(height: 18),
          _SectionHeading(
            title: tr(context, 'Where the money goes', '钱花在哪里'),
            subtitle: tr(context, 'Grouped by your tags', '按标签归类'),
          ),
          const SizedBox(height: 10),
          _BreakdownCard(
            slices: slices,
            total: expenseTotal,
            period: _period,
            repo: repo,
          ),
          const SizedBox(height: 18),
          _SectionHeading(
            title: tr(context, 'Six-month trend', '近六个月趋势'),
            subtitle: tr(context, 'Scheduled charges per month', '每月计划扣费'),
          ),
          const SizedBox(height: 10),
          _TrendCard(expenses: repo.expenses, repo: repo),
          const SizedBox(height: 18),
          _SectionHeading(
            title: tr(context, 'Recent payments', '近期付款'),
            subtitle: tr(
              context,
              'Recorded charges and manual check-ins',
              '已记录扣费与手动确认',
            ),
          ),
          const SizedBox(height: 10),
          _PaymentsCard(repo: repo),
          const SizedBox(height: 14),
          Center(
            child: Text(
              tr(
                context,
                'All amounts are converted to ${repo.defaultCurrency} with bundled rates.',
                '所有金额已使用内置汇率换算为 ${repo.defaultCurrency}。',
              ),
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  List<_Slice> _buildSlices(
    BuildContext context,
    ExpenseRepository repo,
    double factor,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final grouped = <int, _Slice>{};
    for (final expense in repo.expenses) {
      if (expense.suspended || expense.price < 0) continue;
      final amount =
          repo.convert(expense.rawMonthlyPrice, expense.currencyCode) * factor;
      if (amount <= 0) continue;
      if (expense.tags.isEmpty) {
        final current = grouped[-1];
        grouped[-1] = _Slice(
          key: -1,
          label: tr(context, 'Uncategorized', '未分类'),
          color: scheme.primary,
          value: (current?.value ?? 0) + amount,
        );
      } else {
        final share = amount / expense.tags.length;
        for (final tag in expense.tags) {
          final current = grouped[tag.id];
          grouped[tag.id] = _Slice(
            key: tag.id,
            label: tag.title,
            color: tag.colorValue,
            value: (current?.value ?? 0) + share,
          );
        }
      }
    }
    final result = grouped.values.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return result;
  }

  void _showInfo(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.auto_graph_rounded),
        title: Text(tr(context, 'How it is calculated', '计算方式')),
        content: Text(
          tr(
            context,
            'Recurring expenses are normalised to a weekly, monthly or yearly '
                'equivalent. The trend counts each scheduled occurrence in the '
                'selected six months. Negative prices are treated as income and '
                'shown separately.',
            '周期支出会折算为周、月或年等值。趋势按所选六个月内的实际计划扣费次数累计；'
                '负价格视为收入并单独抵消。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr(context, 'Got it', '知道了')),
          ),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.period,
    required this.expenseTotal,
    required this.incomeOffset,
    required this.net,
    required this.average,
    required this.subscriptions,
    required this.repo,
  });

  final String period;
  final double expenseTotal;
  final double incomeOffset;
  final double net;
  final double average;
  final int subscriptions;
  final ExpenseRepository repo;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            scheme.primaryContainer,
            Color.alphaBlend(
              scheme.tertiary.withValues(alpha: 0.18),
              scheme.primaryContainer,
            ),
          ],
        ),
        borderRadius: BorderRadius.circular(32),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: scheme.surface.withValues(alpha: 0.52),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Text(
                  periodLabel(period, context).toUpperCase(),
                  style: TextStyle(
                    fontSize: 10,
                    letterSpacing: 1.1,
                    fontWeight: FontWeight.w900,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
              ),
              const Spacer(),
              Icon(
                Icons.auto_awesome_rounded,
                color: scheme.onPrimaryContainer.withValues(alpha: 0.7),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            tr(context, 'Net spending', '净支出'),
            style: TextStyle(
              color: scheme.onPrimaryContainer.withValues(alpha: 0.72),
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              repo.formatMoney(net),
              style: TextStyle(
                color: scheme.onPrimaryContainer,
                fontSize: 44,
                height: 1.06,
                fontWeight: FontWeight.w900,
                letterSpacing: -1.6,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _MiniMetric(
                label: tr(context, 'Charges', '支出'),
                value: repo.formatMoney(expenseTotal, compact: true),
              ),
              _MiniMetric(
                label: tr(context, 'Income', '收入'),
                value: repo.formatMoney(incomeOffset, compact: true),
              ),
              _MiniMetric(
                label: tr(context, 'Average', '平均'),
                value: repo.formatMoney(average, compact: true),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: scheme.surface.withValues(alpha: 0.44),
              borderRadius: BorderRadius.circular(15),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.subscriptions_outlined,
                  size: 16,
                  color: scheme.onPrimaryContainer,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    tr(
                      context,
                      '$subscriptions active paid subscriptions',
                      '$subscriptions 个活跃付费订阅',
                    ),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
                Text(
                  tr(
                    context,
                    'per ${periodLabel(period, context).toLowerCase()}',
                    '每${periodLabel(period, context)}',
                  ),
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onPrimaryContainer.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  const _MiniMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onPrimaryContainer;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: color.withValues(alpha: 0.62),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Text(
              title,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900),
            ),
          ),
          Text(
            subtitle,
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _Slice {
  const _Slice({
    required this.key,
    required this.label,
    required this.color,
    required this.value,
  });

  final int key;
  final String label;
  final Color color;
  final double value;
}

class _BreakdownCard extends StatelessWidget {
  const _BreakdownCard({
    required this.slices,
    required this.total,
    required this.period,
    required this.repo,
  });

  final List<_Slice> slices;
  final double total;
  final String period;
  final ExpenseRepository repo;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (slices.isEmpty) {
      return ExpressiveCard(
        child: Row(
          children: [
            IconBadge(
              icon: Icons.donut_large_rounded,
              color: scheme.surfaceContainerHighest,
              iconColor: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                tr(
                  context,
                  'No spending yet. Add a subscription and tag it to see the breakdown.',
                  '还没有支出。添加订阅并打上标签后即可查看分布。',
                ),
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      );
    }

    return ExpressiveCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      child: Column(
        children: [
          SizedBox(
            width: 218,
            height: 218,
            child: Stack(
              alignment: Alignment.center,
              children: [
                TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0, end: 1),
                  duration: animationsDisabled(context)
                      ? Duration.zero
                      : AppMotion.emphasisDuration,
                  curve: AppMotion.emphasizedDecelerate,
                  builder: (context, progress, _) => CustomPaint(
                    size: const Size.square(218),
                    painter: _DonutPainter(
                      slices: slices,
                      total: total,
                      progress: progress,
                      emptyColor: scheme.surfaceContainerHighest,
                    ),
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tr(context, 'Total', '合计'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      repo.formatMoney(total, compact: true),
                      style: const TextStyle(
                        fontSize: 25,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.7,
                      ),
                    ),
                    Text(
                      tr(
                        context,
                        'per ${periodLabel(period, context).toLowerCase()}',
                        '每${periodLabel(period, context)}',
                      ),
                      style: TextStyle(
                        fontSize: 10.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          for (var i = 0; i < slices.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            _SliceRow(slice: slices[i], total: total, repo: repo),
          ],
        ],
      ),
    );
  }
}

class _SliceRow extends StatelessWidget {
  const _SliceRow({
    required this.slice,
    required this.total,
    required this.repo,
  });

  final _Slice slice;
  final double total;
  final ExpenseRepository repo;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fraction = total <= 0
        ? 0.0
        : (slice.value / total).clamp(0.0, 1.0).toDouble();
    final percent = (fraction * 100).round();
    return Column(
      children: [
        Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: slice.color,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                slice.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ),
            Text(
              '$percent%',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              repo.formatMoney(slice.value, compact: true),
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 12.5,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 5,
            backgroundColor: softProgressTrackColor(scheme),
            valueColor: AlwaysStoppedAnimation<Color>(
              softProgressIndicatorColor(scheme, slice.color),
            ),
          ),
        ),
      ],
    );
  }
}

class _TrendCard extends StatelessWidget {
  const _TrendCard({required this.expenses, required this.repo});

  final List<Expense> expenses;
  final ExpenseRepository repo;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final months = List<DateTime>.generate(
      6,
      (index) => DateTime(now.year, now.month - 5 + index, 1),
    );
    final values = <double>[];
    for (final month in months) {
      final end = DateTime(month.year, month.month + 1, 0);
      var sum = 0.0;
      for (final expense in expenses) {
        if (expense.suspended || expense.price < 0) continue;
        final occurrences = occurrencesBetween(expense, month, end);
        final converted = repo.convert(expense.price, expense.currencyCode);
        sum += converted * occurrences.length;
      }
      values.add(sum);
    }
    final maxValue = values.fold<double>(
      0,
      (a, b) => math.max(a, b).toDouble(),
    );
    final scheme = Theme.of(context).colorScheme;
    return ExpressiveCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
      child: Column(
        children: [
          SizedBox(
            height: 164,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: 1),
              duration: animationsDisabled(context)
                  ? Duration.zero
                  : AppMotion.emphasisDuration,
              curve: AppMotion.emphasizedDecelerate,
              builder: (context, progress, _) => CustomPaint(
                child: const SizedBox.expand(),
                painter: _TrendPainter(
                  values: values,
                  maxValue: maxValue,
                  progress: progress,
                  baseColor: scheme.primary,
                  gridColor: scheme.outlineVariant.withValues(alpha: 0.45),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < months.length; i++)
                Expanded(
                  child: Text(
                    monthShort(months[i], context),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: i == months.length - 1
                          ? FontWeight.w900
                          : FontWeight.w600,
                      color: i == months.length - 1
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Icon(
                Icons.arrow_upward_rounded,
                size: 13,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 3),
              Text(
                tr(context, 'Peak ', '峰值 ') +
                    repo.formatMoney(maxValue, compact: true),
                style: TextStyle(
                  fontSize: 10.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter({
    required this.values,
    required this.maxValue,
    required this.progress,
    required this.baseColor,
    required this.gridColor,
  });

  final List<double> values;
  final double maxValue;
  final double progress;
  final Color baseColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var row = 0; row < 3; row++) {
      final y = size.height * (0.12 + row * 0.36);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    if (values.isEmpty) return;

    final slot = size.width / values.length;
    final barWidth = math.min(30.0, slot * 0.48).toDouble();
    for (var i = 0; i < values.length; i++) {
      final normalized = maxValue <= 0 ? 0.0 : values[i] / maxValue;
      final height = (size.height * 0.86 * normalized * progress)
          .clamp(0.0, size.height * 0.86)
          .toDouble();
      final x = slot * i + (slot - barWidth) / 2;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, size.height - height, barWidth, height),
        Radius.circular(barWidth / 2),
      );
      final isLast = i == values.length - 1;
      final paint = Paint()
        ..color = isLast ? baseColor : baseColor.withValues(alpha: 0.30);
      canvas.drawRRect(rect, paint);
      if (isLast && height > 0) {
        canvas.drawCircle(
          Offset(x + barWidth / 2, size.height - height - 6),
          3.2,
          Paint()..color = baseColor,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TrendPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.values != values ||
        oldDelegate.maxValue != maxValue;
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter({
    required this.slices,
    required this.total,
    required this.progress,
    required this.emptyColor,
  });

  final List<_Slice> slices;
  final double total;
  final double progress;
  final Color emptyColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final center = size.center(Offset.zero);
    final radius = (math.min(size.width, size.height) / 2 - 14).toDouble();
    if (radius <= 0) return;
    const strokeWidth = 24.0;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final background = Paint()
      ..color = emptyColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, background);
    if (slices.isEmpty || total <= 0) return;

    var start = -math.pi / 2;
    final gap = slices.length > 1 ? 0.035 : 0.0;
    for (final slice in slices) {
      final sweep = (slice.value / total) * math.pi * 2 * progress;
      if (sweep <= gap) {
        start += sweep;
        continue;
      }
      final paint = Paint()
        ..color = slice.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(rect, start + gap / 2, sweep - gap, false, paint);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.total != total ||
        oldDelegate.slices != slices;
  }
}

class _PaymentsCard extends StatelessWidget {
  const _PaymentsCard({required this.repo});

  final ExpenseRepository repo;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final records = repo.paymentRecords.toList()
      ..sort((a, b) => b.paymentDate.compareTo(a.paymentDate));
    final byId = <int, Expense>{
      for (final expense in repo.allExpenses) expense.id: expense,
    };
    final visible = records.take(20).toList();
    if (visible.isEmpty) {
      return ExpressiveCard(
        child: Row(
          children: [
            IconBadge(
              icon: Icons.receipt_long_outlined,
              color: scheme.surfaceContainerHighest,
              iconColor: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                tr(
                  context,
                  'No payments recorded yet. Long-press a card or use the editor to mark one paid.',
                  '还没有付款记录。长按订阅卡片或在编辑页确认付款即可记录。',
                ),
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      );
    }

    return ExpressiveCard(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      child: Column(
        children: [
          for (var i = 0; i < visible.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.3),
              ),
            _PaymentRow(
              record: visible[i],
              expense: byId[visible[i].expenseId],
              repo: repo,
              onDelete: () => _confirmDelete(context, visible[i]),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    PaymentRecord record,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.delete_outline_rounded),
        title: Text(tr(context, 'Delete payment?', '删除付款记录？')),
        content: Text(
          tr(
            context,
            'This removes the recorded payment from your history. The subscription itself stays untouched.',
            '这会从历史记录中删除该次付款，不会影响订阅本身。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(tr(context, 'Cancel', '取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tr(context, 'Delete', '删除')),
          ),
        ],
      ),
    );
    if (ok == true) {
      await repo.deletePaymentRecord(record.id);
    }
  }
}

class _PaymentRow extends StatelessWidget {
  const _PaymentRow({
    required this.record,
    required this.expense,
    required this.repo,
    required this.onDelete,
  });

  final PaymentRecord record;
  final Expense? expense;
  final ExpenseRepository repo;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final date = DateTime.fromMillisecondsSinceEpoch(record.paymentDate);
    final color = expense?.tags.isEmpty != false
        ? scheme.primary
        : expense!.tags.first.colorValue;
    final service = ServiceCatalog.resolve(expense?.serviceId);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          if (service != null)
            ServiceLogo(service: service, size: 40, padding: 7)
          else
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(Icons.check_rounded, size: 20, color: color),
            ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  expense?.name ?? tr(context, 'Deleted subscription', '已删除订阅'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  preferredDate(date, context, repo.prefs),
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (expense != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 130),
              child: Text(
                repo.formatMoney(
                  repo.convert(expense!.price, expense!.currencyCode),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 12.5,
                ),
              ),
            ),
          IconButton(
            onPressed: onDelete,
            icon: Icon(
              Icons.close_rounded,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
            visualDensity: VisualDensity.compact,
            tooltip: tr(context, 'Delete record', '删除记录'),
          ),
        ],
      ),
    );
  }
}
