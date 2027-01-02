import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../pages/editor/expense_editor_page.dart';
import '../pages/home/home_strings.dart';
import '../services/service_catalog.dart';
import '../services/service_icon.dart';
import '../state/app_scope.dart';
import '../theme/app_theme.dart';
import 'expressive.dart';

double renewalProgress(Expense expense, [DateTime? now]) {
  if (expense.suspended || expense.isOneTime) return 0;
  final next = nextPaymentDate(expense, now);
  if (next == null) return 0;
  final n = now ?? DateTime.now();
  final cycleDays = _cycleDays(expense.recurrence, expense.everyXRecurrence);
  final daysLeft =
      next.difference(DateTime(n.year, n.month, n.day)).inHours / 24;
  final progress = 1 - (daysLeft / cycleDays);
  return progress.clamp(0.025, 0.985).toDouble();
}

double _cycleDays(Recurrence recurrence, int every) {
  final step = every < 1 ? 1 : every;
  switch (recurrence) {
    case Recurrence.daily:
      return step.toDouble();
    case Recurrence.weekly:
      return 7.0 * step;
    case Recurrence.monthly:
      return 30.436875 * step;
    case Recurrence.yearly:
      return 365.2425 * step;
  }
}

String _billingSuffix(BuildContext context, Expense expense) {
  if (expense.isOneTime) return '';
  final view = switch (expense.recurrence) {
    Recurrence.daily => RecurrenceView.daily,
    Recurrence.weekly => RecurrenceView.weekly,
    Recurrence.monthly => RecurrenceView.monthly,
    Recurrence.yearly => RecurrenceView.yearly,
  };
  final every = expense.everyXRecurrence;
  if (every <= 1) return recurrenceSuffix(context, view);
  return ' / ${every}x${recurrenceName(context, view).toLowerCase()}';
}

Color readableOn(Color color) {
  return color.computeLuminance() > 0.46
      ? const Color(0xFF101412)
      : Colors.white;
}

class SubscriptionCard extends StatefulWidget {
  const SubscriptionCard({
    super.key,
    required this.expense,
    required this.onTap,
    this.onLongPress,
    this.gridMode = false,
    this.period,
    this.overrideColor,
    this.showRenewalProgress = true,
  });

  final Expense expense;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool gridMode;
  final String? period;
  final Color? overrideColor;
  final bool showRenewalProgress;

  @override
  State<SubscriptionCard> createState() => _SubscriptionCardState();
}

class _SubscriptionCardState extends State<SubscriptionCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wave;

  @override
  void initState() {
    super.initState();
    _wave = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4800),
    )..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (animationsDisabled(context)) {
      _wave.stop();
    } else if (!_wave.isAnimating) {
      _wave.repeat();
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  Color _resolveTileColor(BuildContext context, ServiceItem? service) {
    final scheme = Theme.of(context).colorScheme;
    final repo = AppScope.repo(context);
    final stored = repo.prefs['card_color_expense_${widget.expense.id}'];
    final storedColor = stored is int && stored >= 0 ? Color(stored) : null;
    final base =
        widget.overrideColor ??
        storedColor ??
        service?.brandColor ??
        scheme.primary;
    if (base.computeLuminance() > 0.78) {
      return Color.alphaBlend(
        base.withValues(alpha: 0.55),
        scheme.surfaceContainerHighest,
      );
    }
    if (base.computeLuminance() < 0.035) {
      return Color.alphaBlend(
        base.withValues(alpha: 0.92),
        scheme.surfaceContainerLow,
      );
    }
    return base;
  }

  double _displayAmount(BuildContext context) {
    final Expense e = widget.expense;
    final repo = AppScope.repo(context);
    final base = repo.convert(e.rawMonthlyPrice, e.currencyCode);
    switch (widget.period) {
      case 'week':
        return base * 12 / 52;
      case 'year':
        return base * 12;
      case 'month':
        return base;
      default:
        return repo.convert(e.price, e.currencyCode);
    }
  }

  String _priceText(BuildContext context) {
    final repo = AppScope.repo(context);
    return repo.formatMoney(_displayAmount(context));
  }

  String _periodText(BuildContext context) {
    if (widget.period != null) {
      return switch (widget.period) {
        'week' => tr(context, '/wk', '/周'),
        'year' => tr(context, '/yr', '/年'),
        _ => tr(context, '/mo', '/月'),
      };
    }
    return _billingSuffix(context, widget.expense);
  }

  String _nextText(BuildContext context) {
    final e = widget.expense;
    if (e.suspended) return tr(context, 'Paused', '已暂停');
    if (e.isOneTime) return tr(context, 'One-time', '一次性');
    final next = nextPaymentDate(e);
    if (next == null) return tr(context, 'No next charge', '无下次扣费');
    return daysLeftLabel(context, next);
  }

  Widget _icon(
    BuildContext context,
    ServiceItem? service,
    Color fg,
    double size,
  ) {
    final background = fg.withValues(alpha: 0.15);
    final fallback =
        (widget.expense.name.trim().isEmpty
                ? '?'
                : widget.expense.name.trim().characters.first)
            .toUpperCase();
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.18),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(size * 0.36),
        border: Border.all(color: fg.withValues(alpha: 0.12)),
      ),
      child: ServiceIconGraphic(
        iconAsset: service?.iconAsset ?? '',
        fallback: _letter(fg, fallback),
      ),
    );
  }

  Widget _letter(Color fg, String value) {
    return Center(
      child: Text(
        value,
        style: TextStyle(
          color: fg,
          fontWeight: FontWeight.w900,
          fontSize: 15,
          height: 1,
        ),
      ),
    );
  }

  Widget _gridLayout(BuildContext context, ServiceItem? service, Color bg) {
    final fg = readableOn(bg);
    final muted = fg.withValues(alpha: 0.74);
    final e = widget.expense;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(28),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        onLongPress: () {
          HapticFeedback.mediumImpact();
          (widget.onLongPress ?? () => _showActions(context))();
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 15, 16, 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _icon(context, service, fg, 42),
                  const Spacer(),
                  if (e.suspended)
                    _StatusPill(fg: fg, label: tr(context, 'Paused', '暂停'))
                  else if (e.isOneTime)
                    _StatusPill(fg: fg, label: tr(context, 'Once', '一次')),
                ],
              ),
              const Spacer(),
              Text(
                e.name.isEmpty ? tr(context, 'Untitled', '未命名') : e.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fg,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.15,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Flexible(
                    child: Text(
                      _priceText(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.9,
                        height: 1.05,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2, left: 2),
                    child: Text(
                      _periodText(context),
                      style: TextStyle(
                        color: muted,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Row(
                children: [
                  Icon(Icons.event_rounded, size: 13, color: muted),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      _nextText(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: muted,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              if (widget.showRenewalProgress &&
                  !e.isOneTime &&
                  !e.suspended) ...[
                const SizedBox(height: 8),
                AnimatedBuilder(
                  animation: _wave,
                  builder: (context, child) => RenewalWaveBar(
                    progress: renewalProgress(e),
                    color: softOnSurfaceProgressFill(fg, bg),
                    trackColor: fg.withValues(alpha: 0.10),
                    phase: animationsDisabled(context) ? 0 : _wave.value,
                    height: 5,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _listLayout(BuildContext context, ServiceItem? service, Color bg) {
    final fg = readableOn(bg);
    final muted = fg.withValues(alpha: 0.74);
    final e = widget.expense;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(26),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        onLongPress: () {
          HapticFeedback.mediumImpact();
          (widget.onLongPress ?? () => _showActions(context))();
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 14, 16, 14),
          child: Row(
            children: [
              _icon(context, service, fg, 46),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      e.name.isEmpty ? tr(context, 'Untitled', '未命名') : e.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        if (e.suspended) ...[
                          Icon(
                            Icons.pause_circle_outline_rounded,
                            size: 13,
                            color: muted,
                          ),
                          const SizedBox(width: 4),
                        ] else ...[
                          Icon(Icons.event_rounded, size: 13, color: muted),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: Text(
                            _nextText(context),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: muted,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (widget.showRenewalProgress &&
                        !e.isOneTime &&
                        !e.suspended) ...[
                      const SizedBox(height: 8),
                      AnimatedBuilder(
                        animation: _wave,
                        builder: (context, child) => RenewalWaveBar(
                          progress: renewalProgress(e),
                          color: softOnSurfaceProgressFill(fg, bg),
                          trackColor: fg.withValues(alpha: 0.10),
                          phase: animationsDisabled(context) ? 0 : _wave.value,
                          height: 4,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _priceText(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        color: fg,
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.6,
                        height: 1.05,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _periodText(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: muted,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final service = ServiceCatalog.resolve(widget.expense.serviceId);
    final bg = _resolveTileColor(context, service);
    return widget.gridMode
        ? _gridLayout(context, service, bg)
        : _listLayout(context, service, bg);
  }

  void _showActions(BuildContext context) {
    final repo = AppScope.repo(context);
    final e = widget.expense;
    final scheme = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: scheme.surfaceContainerLow,
      builder: (sheetContext) {
        void done(VoidCallback action) {
          Navigator.of(sheetContext).pop();
          if (!context.mounted) return;
          action();
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: Text(
                    e.name.isEmpty ? tr(context, 'Untitled', '未命名') : e.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 18,
                    ),
                  ),
                  subtitle: Text(
                    '${repo.formatMoney(repo.convert(e.price, e.currencyCode))}${_billingSuffix(context, e)}',
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.edit_rounded),
                  title: Text(tr(context, 'Edit subscription', '编辑订阅')),
                  onTap: () => done(() {
                    Navigator.of(context).push(
                      MaterialPageRoute<int>(
                        builder: (_) => ExpenseEditorPage(expenseId: e.id),
                      ),
                    );
                  }),
                ),
                ListTile(
                  leading: const Icon(Icons.receipt_long_rounded),
                  title: Text(tr(context, 'Record a payment', '记录一次付款')),
                  onTap: () => done(() async {
                    await repo.recordPayment(e.id);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(tr(context, 'Payment recorded', '已记录付款')),
                      ),
                    );
                  }),
                ),
                ListTile(
                  leading: Icon(
                    e.suspended
                        ? Icons.play_circle_outline_rounded
                        : Icons.pause_circle_outline_rounded,
                  ),
                  title: Text(
                    e.suspended
                        ? tr(context, 'Resume subscription', '恢复订阅')
                        : tr(context, 'Pause subscription', '暂停订阅'),
                  ),
                  onTap: () => done(() async {
                    await repo.setSuspended(e.id, !e.suspended);
                  }),
                ),
                ListTile(
                  leading: const Icon(Icons.archive_outlined),
                  title: Text(tr(context, 'Archive', '归档')),
                  onTap: () => done(() async {
                    await repo.archiveExpense(e.id);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(tr(context, 'Moved to archive', '已归档')),
                        action: SnackBarAction(
                          label: tr(context, 'Undo', '撤销'),
                          onPressed: () => repo.restoreExpense(e.id),
                        ),
                      ),
                    );
                  }),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.fg, required this.label});

  final Color fg;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: fg,
          fontSize: 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

class RenewalWaveBar extends StatelessWidget {
  const RenewalWaveBar({
    super.key,
    required this.progress,
    required this.color,
    this.trackColor,
    this.phase = 0,
    this.height = 5,
  });

  final double progress;
  final Color color;
  final Color? trackColor;
  final double phase;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: height,
      child: CustomPaint(
        painter: _WaveProgressPainter(
          progress: progress.clamp(0, 1).toDouble(),
          color: color,
          trackColor: trackColor ?? color.withValues(alpha: 0.12),
          phase: phase,
        ),
      ),
    );
  }
}

class _WaveProgressPainter extends CustomPainter {
  const _WaveProgressPainter({
    required this.progress,
    required this.color,
    required this.trackColor,
    required this.phase,
  });

  final double progress;
  final Color color;
  final Color trackColor;
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final radius = Radius.circular(size.height / 2);
    final track = RRect.fromRectAndRadius(Offset.zero & size, radius);
    canvas.drawRRect(track, Paint()..color = trackColor);

    if (progress <= 0) return;
    canvas.save();
    canvas.clipRRect(track);

    final fillWidth = size.width * progress;
    final baseline = size.height * 0.44;
    final amplitude = math.min(size.height * 0.28, 1.8);
    final waveLength = math.max(size.width * 0.45, 36.0);
    final path = Path();
    path.moveTo(0, baseline);
    final steps = math.max(12, (fillWidth / 3).ceil());
    for (var i = 0; i <= steps; i++) {
      final x = fillWidth * i / steps;
      final angle = (x / waveLength) * math.pi * 2 + phase * math.pi * 2;
      path.lineTo(x, baseline + math.sin(angle) * amplitude);
    }
    path.lineTo(fillWidth, size.height);
    path.lineTo(0, size.height);
    path.close();

    canvas.drawPath(path, Paint()..color = color);

    final sheen = Path();
    sheen.moveTo(0, baseline - amplitude * 0.4);
    for (var i = 0; i <= steps; i++) {
      final x = fillWidth * i / steps;
      final angle = (x / waveLength) * math.pi * 2 + phase * math.pi * 2 + 0.9;
      sheen.lineTo(x, baseline + math.sin(angle) * amplitude * 0.55);
    }
    sheen.lineTo(fillWidth, size.height);
    sheen.lineTo(0, size.height);
    sheen.close();
    canvas.drawPath(sheen, Paint()..color = color.withValues(alpha: 0.12));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WaveProgressPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.phase != phase;
  }
}
