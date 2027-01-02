import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../data/expense_repository.dart';
import '../../services/service_catalog.dart';
import '../../services/service_logo.dart';
import '../../state/app_scope.dart';
import '../../theme/app_theme.dart';
import '../../widgets/expense_strings.dart';
import '../../widgets/expressive.dart';
import '../editor/expense_editor_page.dart';

class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});

  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage> {
  late DateTime _month;
  late DateTime _selected;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
    _selected = dateOnly(now);
  }

  void _changeMonth(int delta) {
    final target = DateTime(_month.year, _month.month + delta);
    final now = DateTime.now();
    setState(() {
      _month = target;
      _selected = sameDay(now, target) ? dateOnly(now) : DateTime(target.year, target.month, 1);
    });
  }

  void _jumpToday() {
    final now = DateTime.now();
    setState(() {
      _month = DateTime(now.year, now.month);
      _selected = dateOnly(now);
    });
  }

  Map<int, List<Expense>> _occurrenceMap(ExpenseRepository repo) {
    final start = DateTime(_month.year, _month.month, 1);
    final end = DateTime(_month.year, _month.month + 1, 0);
    final result = <int, List<Expense>>{};
    for (final expense in repo.expenses) {
      for (final date in occurrencesBetween(expense, start, end)) {
        result.putIfAbsent(date.day, () => <Expense>[]).add(expense);
      }
    }
    for (final list in result.values) {
      list.sort((a, b) => b.price.abs().compareTo(a.price.abs()));
    }
    return result;
  }

  double _convertedPrice(ExpenseRepository repo, Expense expense) =>
      repo.convert(expense.price, expense.currencyCode);

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repo(context);
    final scheme = Theme.of(context).colorScheme;
    final occurrences = _occurrenceMap(repo);
    final selectedExpenses = occurrences[_selected.day] ?? <Expense>[];
    final monthTotal = occurrences.values
        .expand((list) => list)
        .fold<double>(0, (sum, expense) => sum + _convertedPrice(repo, expense));
    final monthCount = occurrences.values.fold<int>(0, (sum, list) => sum + list.length);

    return Scaffold(
      appBar: AppBar(
        title: Text(tr(context, 'Calendar', '账单日历')),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton.icon(
              onPressed: _jumpToday,
              icon: const Icon(Icons.today_outlined, size: 18),
              label: Text(tr(context, 'Today', '今天')),
            ),
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                _MonthHeader(
                  month: _month,
                  monthCount: monthCount,
                  onPrevious: () => _changeMonth(-1),
                  onNext: () => _changeMonth(1),
                  formattedTotal: repo.formatMoney(monthTotal),
                ),
                const SizedBox(height: 14),
                _MonthGrid(
                  month: _month,
                  selected: _selected,
                  occurrences: occurrences,
                  onSelect: (date) => setState(() => _selected = date),
                ),
                const SizedBox(height: 18),
                _SelectedDayCard(
                  selected: _selected,
                  expenses: selectedExpenses,
                  repo: repo,
                  onEdit: _openEditor,
                ),
                const SizedBox(height: 18),
                _UpcomingSection(
                  repo: repo,
                  onEdit: _openEditor,
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.auto_awesome, size: 14, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        tr(context, 'Occurrences include recurring cycles and one-time charges.', '日历包含周期扣费与一次性支出。'),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                      ),
                    ),
                  ],
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  void _openEditor(int expenseId) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ExpenseEditorPage(expenseId: expenseId),
      ),
    );
  }
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader({
    required this.month,
    required this.monthCount,
    required this.onPrevious,
    required this.onNext,
    required this.formattedTotal,
  });

  final DateTime month;
  final int monthCount;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final String formattedTotal;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExpressiveCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
      color: scheme.primaryContainer.withValues(alpha: 0.72),
      child: Column(
        children: [
          Row(
            children: [
              IconButton.filledTonal(
                onPressed: onPrevious,
                icon: const Icon(Icons.chevron_left_rounded),
                tooltip: tr(context, 'Previous month', '上个月'),
              ),
              Expanded(
                child: Column(
                  children: [
                    Text(
                      monthTitle(month, context),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: scheme.onPrimaryContainer,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tr(context, '$monthCount charges this month', '本月 $monthCount 笔扣费'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onPrimaryContainer.withValues(alpha: 0.72),
                          ),
                    ),
                  ],
                ),
              ),
              IconButton.filledTonal(
                onPressed: onNext,
                icon: const Icon(Icons.chevron_right_rounded),
                tooltip: tr(context, 'Next month', '下个月'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: scheme.surface.withValues(alpha: 0.58),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              children: [
                Icon(Icons.account_balance_wallet_outlined, size: 19, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tr(context, 'Scheduled this month', '本月计划扣费'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Text(
                    formattedTotal,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w900,
                      fontSize: 19,
                      letterSpacing: -0.3,
                    ),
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

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.selected,
    required this.occurrences,
    required this.onSelect,
  });

  final DateTime month;
  final DateTime selected;
  final Map<int, List<Expense>> occurrences;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final days = monthGridDays(month);
    return ExpressiveCard(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
      child: Column(
        children: [
          Row(
            children: [
              for (var weekday = 1; weekday <= 7; weekday++)
                Expanded(
                  child: Center(
                    child: Text(
                      weekdayShort(weekday, context),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.2,
                        color: weekday >= 6 ? scheme.primary : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: days.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisExtent: 54,
              crossAxisSpacing: 2,
              mainAxisSpacing: 2,
            ),
            itemBuilder: (context, index) {
              final date = days[index];
              if (date == null) return const SizedBox.shrink();
              final isToday = sameDay(date, DateTime.now());
              final isSelected = sameDay(date, selected);
              final dayExpenses = occurrences[date.day] ?? const <Expense>[];
              return _DayCell(
                date: date,
                isToday: isToday,
                isSelected: isSelected,
                expenses: dayExpenses,
                onTap: () => onSelect(date),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.isToday,
    required this.isSelected,
    required this.expenses,
    required this.onTap,
  });

  final DateTime date;
  final bool isToday;
  final bool isSelected;
  final List<Expense> expenses;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = isSelected ? scheme.onPrimaryContainer : scheme.onSurface;
    final dotColors = expenses.map((expense) {
      final tag = expense.tags.isEmpty ? null : expense.tags.first;
      final service = ServiceCatalog.resolve(expense.serviceId);
      return tag?.colorValue ?? service?.brandColor ?? scheme.primary;
    }).take(3).toList();

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: animationsDisabled(context) ? Duration.zero : AppMotion.switchDuration,
        curve: AppMotion.curve,
        decoration: BoxDecoration(
          color: isSelected ? scheme.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(15),
          border: isToday && !isSelected
              ? Border.all(color: scheme.primary.withValues(alpha: 0.8), width: 1.5)
              : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '${date.day}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: isToday || isSelected ? FontWeight.w900 : FontWeight.w600,
                color: foreground,
              ),
            ),
            const SizedBox(height: 3),
            SizedBox(
              height: 5,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final color in dotColors)
                    Container(
                      width: 4,
                      height: 4,
                      margin: const EdgeInsets.symmetric(horizontal: 0.8),
                      decoration: BoxDecoration(
                        color: isSelected ? scheme.onPrimaryContainer : color,
                        shape: BoxShape.circle,
                      ),
                    ),
                  if (expenses.length > 3)
                    Text(
                      '+',
                      style: TextStyle(
                        fontSize: 7,
                        height: 0.8,
                        color: isSelected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SelectedDayCard extends StatelessWidget {
  const _SelectedDayCard({
    required this.selected,
    required this.expenses,
    required this.repo,
    required this.onEdit,
  });

  final DateTime selected;
  final List<Expense> expenses;
  final ExpenseRepository repo;
  final ValueChanged<int> onEdit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final total = expenses.fold<double>(
      0,
      (sum, expense) => sum + repo.convert(expense.price, expense.currencyCode),
    );
    return ExpressiveCard(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      preferredDate(selected, context, repo.prefs),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w900,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      expenses.isEmpty
                          ? tr(context, 'No charges scheduled', '没有扣费安排')
                          : tr(
                              context,
                              '${expenses.length} scheduled charge${expenses.length == 1 ? '' : 's'}',
                              '${expenses.length} 笔计划扣费',
                            ),
                      style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (expenses.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      repo.formatMoney(total),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: scheme.onSecondaryContainer,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (expenses.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Row(
                children: [
                  IconBadge(
                    icon: Icons.event_available_rounded,
                    color: scheme.surfaceContainerHighest,
                    iconColor: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      tr(context, 'Enjoy the quiet day — nothing renews here.', '今天很轻松，没有订阅续费。'),
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            )
          else
            for (var i = 0; i < expenses.length; i++) ...[
              if (i > 0) Divider(height: 18, color: scheme.outlineVariant.withValues(alpha: 0.35)),
              _DayExpenseRow(
                expense: expenses[i],
                repo: repo,
                onTap: () => onEdit(expenses[i].id),
              ),
            ],
        ],
      ),
    );
  }
}

class _DayExpenseRow extends StatelessWidget {
  const _DayExpenseRow({
    required this.expense,
    required this.repo,
    required this.onTap,
  });

  final Expense expense;
  final ExpenseRepository repo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tagColor = expense.tags.isEmpty ? scheme.primary : expense.tags.first.colorValue;
    final service = ServiceCatalog.resolve(expense.serviceId);
    final initial = expense.name.trim().isEmpty ? '?' : expense.name.trim()[0].toUpperCase();
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            if (service != null)
              ServiceLogo(service: service, size: 42, padding: 7)
            else
              Container(
                width: 42,
                height: 42,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tagColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  initial,
                  style: TextStyle(
                    color: tagColor,
                    fontWeight: FontWeight.w900,
                    fontSize: 17,
                  ),
                ),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    expense.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      recurrenceLabel(expense.recurrence.dbValue, context),
                      if (expense.everyXRecurrence > 1)
                        tr(context, 'every ${expense.everyXRecurrence}', '每 ${expense.everyXRecurrence} 个周期'),
                      if (expense.paymentMethod.isNotEmpty) expense.paymentMethod,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 110),
              child: Text(
                repo.formatMoney(repo.convert(expense.price, expense.currencyCode)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 18, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

class _UpcomingSection extends StatelessWidget {
  const _UpcomingSection({required this.repo, required this.onEdit});

  final ExpenseRepository repo;
  final ValueChanged<int> onEdit;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final horizon = dateOnly(now).add(const Duration(days: 7));
    final upcoming = <(Expense, DateTime)>[];
    for (final expense in repo.expenses) {
      final next = nextPaymentDate(expense, now);
      if (next == null) continue;
      if (next.isBefore(dateOnly(now)) || next.isAfter(horizon)) continue;
      upcoming.add((expense, next));
    }
    upcoming.sort((a, b) => a.$2.compareTo(b.$2));
    if (upcoming.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 10),
          child: Row(
            children: [
              Text(
                tr(context, 'Coming up', '即将到来'),
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  tr(context, '7 days', '7 天内'),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Theme.of(context).colorScheme.onTertiaryContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 102,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: upcoming.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final item = upcoming[index];
              return SizedBox(
                width: 168,
                child: ExpressiveCard(
                  radius: 22,
                  padding: const EdgeInsets.all(13),
                  onTap: () => onEdit(item.$1.id),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.$1.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                            ),
                          ),
                          Text(
                            relativeDay(item.$2, context),
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      Text(
                        repo.formatMoney(repo.convert(item.$1.price, item.$1.currencyCode)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 20, letterSpacing: -0.5),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
