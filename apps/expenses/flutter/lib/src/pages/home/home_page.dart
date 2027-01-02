import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../data/expense_repository.dart';
import '../../services/service_catalog.dart';
import '../../state/app_scope.dart';
import '../../theme/app_theme.dart';
import '../../widgets/expressive.dart';
import '../../widgets/subscription_card.dart';
import '../editor/expense_editor_page.dart';
import 'home_strings.dart';

enum _StatusFilter { all, dueSoon, paused }

enum _SortMode { next, priceHigh, priceLow, name }

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    this.onOpenSettings,
    this.onOpenCalendar,
    this.onOpenStats,
    this.showFloatingActionButton = true,
  });

  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenCalendar;
  final VoidCallback? onOpenStats;
  final bool showFloatingActionButton;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final TextEditingController _search = TextEditingController();
  bool _prefsLoaded = false;
  bool _catalogRequested = false;
  bool _searchOpen = false;
  bool _gridMode = true;
  String _period = 'month';
  String _query = '';
  int? _tagFilter;
  _StatusFilter _status = _StatusFilter.all;
  _SortMode _sort = _SortMode.next;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_catalogRequested) {
      _catalogRequested = true;
      _loadCatalog();
    }
    final repo = AppScope.repo(context);
    if (!_prefsLoaded && repo.isReady) {
      _prefsLoaded = true;
      final grid = repo.prefs['home_grid_mode'];
      final storedPeriod = repo.prefs['home_period'];
      if (grid is bool && grid != _gridMode) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _gridMode != grid) setState(() => _gridMode = grid);
        });
      }
      if (storedPeriod is String &&
          const ['week', 'month', 'year'].contains(storedPeriod) &&
          storedPeriod != _period) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _period != storedPeriod)
            setState(() => _period = storedPeriod);
        });
      }
    }
  }

  Future<void> _loadCatalog() async {
    try {
      await ServiceCatalog.load();
    } catch (_) {
      // The card falls back to the first letter if the brand catalog fails.
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  ExpenseRepository get _repo => AppScope.repo(context);

  void _setPeriod(String value) {
    if (_period == value) return;
    setState(() => _period = value);
    _repo.updatePrefs({'home_period': value});
  }

  void _setGrid(bool grid) {
    if (_gridMode == grid) return;
    setState(() => _gridMode = grid);
    _repo.updatePrefs({'home_grid_mode': grid});
  }

  void _setSort(_SortMode sort) {
    setState(() => _sort = sort);
    _repo.updatePrefs({'home_sort': sort.name});
  }

  void _openEditor({int? expenseId}) {
    Navigator.of(context).push(
      MaterialPageRoute<int>(
        builder: (_) => ExpenseEditorPage(expenseId: expenseId),
      ),
    );
  }

  double _baseMonthly(Expense expense) {
    if (expense.monthlyPrice != 0) return expense.monthlyPrice;
    return _repo.convert(expense.rawMonthlyPrice, expense.currencyCode);
  }

  double _periodTotal(List<Expense> expenses) {
    final monthly = expenses.fold<double>(0, (sum, e) => sum + _baseMonthly(e));
    return switch (_period) {
      'week' => monthly * 12 / 52,
      'year' => monthly * 12,
      _ => monthly,
    };
  }

  DateTime? _nextCharge(List<Expense> expenses) {
    DateTime? next;
    for (final e in expenses) {
      final candidate = nextPaymentDate(e);
      if (candidate == null) continue;
      if (next == null || candidate.isBefore(next!)) next = candidate;
    }
    return next;
  }

  List<Expense> _visible(List<Expense> source) {
    final query = _query.trim().toLowerCase();
    final now = DateTime.now();
    final filtered = source
        .where((e) {
          if (query.isNotEmpty &&
              !e.name.toLowerCase().contains(query) &&
              !e.description.toLowerCase().contains(query)) {
            return false;
          }
          if (_tagFilter != null && !e.tags.any((t) => t.id == _tagFilter))
            return false;
          if (_status == _StatusFilter.paused && !e.suspended) return false;
          if (_status == _StatusFilter.dueSoon) {
            final next = nextPaymentDate(e, now);
            if (next == null) return false;
            final days = next
                .difference(DateTime(now.year, now.month, now.day))
                .inDays;
            if (days > 7) return false;
          }
          return true;
        })
        .toList(growable: false);

    filtered.sort((a, b) {
      switch (_sort) {
        case _SortMode.priceHigh:
          return _baseMonthly(b).compareTo(_baseMonthly(a));
        case _SortMode.priceLow:
          return _baseMonthly(a).compareTo(_baseMonthly(b));
        case _SortMode.name:
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case _SortMode.next:
          final an = nextPaymentDate(a, now);
          final bn = nextPaymentDate(b, now);
          if (an == null && bn == null) return a.name.compareTo(b.name);
          if (an == null) return 1;
          if (bn == null) return -1;
          return an.compareTo(bn);
      }
    });
    return filtered;
  }

  double _periodElapsed() {
    final now = DateTime.now();
    switch (_period) {
      case 'week':
        final start = DateTime(now.year, now.month, now.day - now.weekday + 1);
        return ((now.difference(start).inHours / 24) / 7)
            .clamp(0.02, 0.98)
            .toDouble();
      case 'year':
        final start = DateTime(now.year);
        final end = DateTime(now.year + 1);
        return (now.difference(start).inHours / end.difference(start).inHours)
            .clamp(0.02, 0.98)
            .toDouble();
      default:
        final start = DateTime(now.year, now.month);
        final end = DateTime(now.year, now.month + 1);
        return (now.difference(start).inHours / end.difference(start).inHours)
            .clamp(0.02, 0.98)
            .toDouble();
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = _repo;
    if (!repo.isReady) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(tr(context, 'Opening your expenses…', '正在打开订阅记录…')),
            ],
          ),
        ),
      );
    }

    final all = repo.expenses;
    final running = all.where((e) => !e.suspended).toList(growable: false);
    final visible = _visible(all);
    final total = _periodTotal(running);
    final next = _nextCharge(running);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      floatingActionButton: widget.showFloatingActionButton
          ? FloatingActionButton.extended(
              onPressed: () => _openEditor(),
              icon: const Icon(Icons.add_rounded, size: 26),
              label: Text(tr(context, 'Add subscription', '添加订阅')),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: () async => setState(() {}),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverAppBar.large(
              pinned: true,
              floating: true,
              backgroundColor: scheme.surface,
              surfaceTintColor: Colors.transparent,
              title: Text(tr(context, 'Expenses', '订阅记账')),
              actions: [
                IconButton(
                  tooltip: tr(context, 'Search', '搜索'),
                  onPressed: () => setState(() => _searchOpen = !_searchOpen),
                  icon: Icon(
                    _searchOpen ? Icons.close_rounded : Icons.search_rounded,
                  ),
                ),
                PopupMenuButton<_SortMode>(
                  tooltip: tr(context, 'Sort', '排序'),
                  icon: const Icon(Icons.sort_rounded),
                  initialValue: _sort,
                  onSelected: _setSort,
                  itemBuilder: (context) => [
                    _sortItem(
                      context,
                      _SortMode.next,
                      Icons.event_available_rounded,
                    ),
                    _sortItem(
                      context,
                      _SortMode.priceHigh,
                      Icons.south_rounded,
                    ),
                    _sortItem(context, _SortMode.priceLow, Icons.north_rounded),
                    _sortItem(
                      context,
                      _SortMode.name,
                      Icons.sort_by_alpha_rounded,
                    ),
                  ],
                ),
                IconButton(
                  tooltip: _gridMode
                      ? tr(context, 'List view', '列表视图')
                      : tr(context, 'Grid view', '网格视图'),
                  onPressed: () => _setGrid(!_gridMode),
                  icon: Icon(
                    _gridMode
                        ? Icons.view_agenda_outlined
                        : Icons.grid_view_rounded,
                  ),
                ),
                if (widget.onOpenSettings != null)
                  IconButton(
                    tooltip: tr(context, 'Settings', '设置'),
                    onPressed: widget.onOpenSettings,
                    icon: const Icon(Icons.tune_rounded),
                  ),
                if (widget.onOpenCalendar != null ||
                    widget.onOpenStats != null ||
                    repo.archivedExpenses.isNotEmpty)
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_horiz_rounded),
                    onSelected: (value) {
                      switch (value) {
                        case 'calendar':
                          widget.onOpenCalendar?.call();
                          break;
                        case 'stats':
                          widget.onOpenStats?.call();
                          break;
                        case 'archive':
                          _showArchive(context);
                          break;
                      }
                    },
                    itemBuilder: (context) => [
                      if (widget.onOpenCalendar != null)
                        PopupMenuItem(
                          value: 'calendar',
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.calendar_month_rounded),
                            title: Text(tr(context, 'Calendar', '日历')),
                          ),
                        ),
                      if (widget.onOpenStats != null)
                        PopupMenuItem(
                          value: 'stats',
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.insights_rounded),
                            title: Text(tr(context, 'Statistics', '统计')),
                          ),
                        ),
                      if (repo.archivedExpenses.isNotEmpty)
                        PopupMenuItem(
                          value: 'archive',
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.archive_outlined),
                            title: Text(
                              '${tr(context, 'Archive', '归档')} (${repo.archivedExpenses.length})',
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _SummaryHero(
                      total: repo.formatMoney(total),
                      activeCount: running.length,
                      nextCharge: next,
                      period: _period,
                      periodProgress: _periodElapsed(),
                      dailyAverage: repo.formatMoney(
                        total /
                            (switch (_period) {
                              'week' => 7,
                              'year' => 365,
                              _ => DateTime(
                                DateTime.now().year,
                                DateTime.now().month + 1,
                                0,
                              ).day,
                            }),
                      ),
                      onPeriodChanged: _setPeriod,
                    ),
                    const SizedBox(height: 14),
                    AnimatedSize(
                      duration: animationsDisabled(context)
                          ? Duration.zero
                          : AppMotion.switchDuration,
                      curve: AppMotion.curve,
                      alignment: Alignment.topCenter,
                      child: _searchOpen
                          ? Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: TextField(
                                controller: _search,
                                autofocus: true,
                                textInputAction: TextInputAction.search,
                                onChanged: (value) =>
                                    setState(() => _query = value),
                                decoration: InputDecoration(
                                  hintText: tr(
                                    context,
                                    'Search subscriptions',
                                    '搜索订阅',
                                  ),
                                  prefixIcon: const Icon(Icons.search_rounded),
                                  suffixIcon: _query.isEmpty
                                      ? null
                                      : IconButton(
                                          onPressed: () {
                                            _search.clear();
                                            setState(() => _query = '');
                                          },
                                          icon: const Icon(Icons.close_rounded),
                                        ),
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    _filters(context, repo),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
            if (visible.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _EmptyState(
                  filtered: all.isNotEmpty,
                  onAdd: () => _openEditor(),
                  onClear: () {
                    _search.clear();
                    setState(() {
                      _query = '';
                      _tagFilter = null;
                      _status = _StatusFilter.all;
                    });
                  },
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 120),
                sliver: _gridMode
                    ? SliverGrid.builder(
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 270,
                              mainAxisExtent: 190,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 12,
                            ),
                        itemCount: visible.length,
                        itemBuilder: (context, index) {
                          final e = visible[index];
                          return SubscriptionCard(
                            key: ValueKey<int>(e.id),
                            expense: e,
                            gridMode: true,
                            period: null,
                            showRenewalProgress:
                                repo.prefs['show_renewal_progress'] != false,
                            onTap: () => _openEditor(expenseId: e.id),
                          );
                        },
                      )
                    : SliverList(
                        delegate: SliverChildBuilderDelegate((context, index) {
                          if (index.isOdd) return const SizedBox(height: 12);
                          final e = visible[index ~/ 2];
                          return SubscriptionCard(
                            key: ValueKey<int>(e.id),
                            expense: e,
                            period: null,
                            showRenewalProgress:
                                repo.prefs['show_renewal_progress'] != false,
                            onTap: () => _openEditor(expenseId: e.id),
                          );
                        }, childCount: visible.length * 2 - 1),
                      ),
              ),
          ],
        ),
      ),
    );
  }

  PopupMenuItem<_SortMode> _sortItem(
    BuildContext context,
    _SortMode mode,
    IconData icon,
  ) {
    final label = switch (mode) {
      _SortMode.next => tr(context, 'Next charge', '下次扣费'),
      _SortMode.priceHigh => tr(context, 'Price: high to low', '价格从高到低'),
      _SortMode.priceLow => tr(context, 'Price: low to high', '价格从低到高'),
      _SortMode.name => tr(context, 'Name', '名称'),
    };
    return PopupMenuItem<_SortMode>(
      value: mode,
      child: Row(
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 12),
          Text(label),
          if (_sort == mode) ...[
            const Spacer(),
            const Icon(Icons.check_rounded, size: 18),
          ],
        ],
      ),
    );
  }

  Widget _filters(BuildContext context, ExpenseRepository repo) {
    final scheme = Theme.of(context).colorScheme;
    final chipShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _FilterChip(
                label: tr(context, 'All', '全部'),
                selected: _status == _StatusFilter.all,
                icon: Icons.apps_rounded,
                onTap: () => setState(() => _status = _StatusFilter.all),
              ),
              const SizedBox(width: 8),
              _FilterChip(
                label: tr(context, 'Due soon', '即将到期'),
                selected: _status == _StatusFilter.dueSoon,
                icon: Icons.notifications_active_outlined,
                onTap: () => setState(() => _status = _StatusFilter.dueSoon),
              ),
              const SizedBox(width: 8),
              _FilterChip(
                label: tr(context, 'Paused', '已暂停'),
                selected: _status == _StatusFilter.paused,
                icon: Icons.pause_circle_outline_rounded,
                onTap: () => setState(() => _status = _StatusFilter.paused),
              ),
            ],
          ),
        ),
        if (repo.tags.isNotEmpty) ...[
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  shape: chipShape,
                  selected: _tagFilter == null,
                  onSelected: (_) => setState(() => _tagFilter = null),
                  label: Text(tr(context, 'Every tag', '所有标签')),
                ),
                const SizedBox(width: 8),
                for (final tag in repo.tags) ...[
                  ChoiceChip(
                    shape: chipShape,
                    selected: _tagFilter == tag.id,
                    onSelected: (_) => setState(
                      () => _tagFilter = _tagFilter == tag.id ? null : tag.id,
                    ),
                    avatar: CircleAvatar(
                      radius: 7,
                      backgroundColor: tag.colorValue,
                    ),
                    label: Text(tag.title),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
        ],
        if (_query.isNotEmpty ||
            _tagFilter != null ||
            _status != _StatusFilter.all) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                Icons.filter_alt_outlined,
                size: 15,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 5),
              Text(
                tr(context, 'Filters are active', '筛选已启用'),
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _showArchive(BuildContext context) {
    final repo = _repo;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * 0.72,
        child: ListenableBuilder(
          listenable: repo,
          builder: (context, child) {
            final archived = repo.archivedExpenses;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
                  child: Text(
                    tr(context, 'Archive', '归档'),
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
                Expanded(
                  child: archived.isEmpty
                      ? Center(
                          child: Text(
                            tr(context, 'Nothing archived yet', '暂无归档'),
                            style: TextStyle(
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                          itemCount: archived.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final e = archived[index];
                            return ExpressiveCard(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              radius: 20,
                              child: Row(
                                children: [
                                  const Icon(Icons.archive_outlined),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          e.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        Text(
                                          repo.formatMoney(
                                            repo.convert(
                                              e.price,
                                              e.currencyCode,
                                            ),
                                          ),
                                          style: TextStyle(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onSurfaceVariant,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => repo.restoreExpense(e.id),
                                    child: Text(tr(context, 'Restore', '恢复')),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SummaryHero extends StatelessWidget {
  const _SummaryHero({
    required this.total,
    required this.activeCount,
    required this.nextCharge,
    required this.period,
    required this.periodProgress,
    required this.dailyAverage,
    required this.onPeriodChanged,
  });

  final String total;
  final int activeCount;
  final DateTime? nextCharge;
  final String period;
  final double periodProgress;
  final String dailyAverage;
  final ValueChanged<String> onPeriodChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = scheme.onPrimaryContainer;
    final muted = fg.withValues(alpha: 0.72);
    final nextLabel = nextCharge == null
        ? tr(context, 'Nothing planned', '暂无扣费计划')
        : daysLeftLabel(context, nextCharge!);
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.primaryContainer,
            Color.alphaBlend(
              scheme.tertiary.withValues(alpha: 0.20),
              scheme.primaryContainer,
            ),
            scheme.tertiaryContainer,
          ],
          stops: const [0, 0.58, 1],
        ),
        borderRadius: BorderRadius.circular(32),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withValues(alpha: 0.18),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: Stack(
          children: [
            Positioned(
              top: -46,
              right: -38,
              child: Container(
                width: 150,
                height: 150,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: fg.withValues(alpha: 0.055),
                ),
              ),
            ),
            Positioned(
              bottom: -65,
              left: -25,
              child: Container(
                width: 170,
                height: 170,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: fg.withValues(alpha: 0.045),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr(context, 'YOUR RECURRING SPEND', '你的周期支出'),
                          style: TextStyle(
                            color: muted,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.15,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: fg.withValues(alpha: 0.11),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          '$activeCount ${tr(context, 'active', '个订阅')}',
                          style: TextStyle(
                            color: fg,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: AnimatedSwitcher(
                      duration: animationsDisabled(context)
                          ? Duration.zero
                          : AppMotion.switchDuration,
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, 0.08),
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      ),
                      child: Text(
                        total,
                        key: ValueKey<String>('$period-$total'),
                        style: TextStyle(
                          color: fg,
                          fontSize: 42,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -1.8,
                          height: 1.02,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    switch (period) {
                      'week' => tr(context, 'per week, converted', '每周，已换算'),
                      'year' => tr(context, 'per year, converted', '每年，已换算'),
                      _ => tr(context, 'per month, converted', '每月，已换算'),
                    },
                    style: TextStyle(
                      color: muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 17),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 224,
                        child: PillSegmented<String>(
                          options: const ['week', 'month', 'year'],
                          selected: period,
                          onChanged: onPeriodChanged,
                          labelBuilder: (value) => periodLabel(context, value),
                        ),
                      ),
                      const Spacer(),
                    ],
                  ),
                  const SizedBox(height: 14),
                  RenewalWaveBar(
                    progress: periodProgress,
                    color: softOnSurfaceProgressFill(
                      fg,
                      scheme.primaryContainer,
                    ),
                    trackColor: fg.withValues(alpha: 0.10),
                    height: 6,
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: _HeroStat(
                          icon: Icons.event_rounded,
                          label: tr(context, 'Next charge', '下次扣费'),
                          value: nextLabel,
                          fg: fg,
                          muted: muted,
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 30,
                        color: fg.withValues(alpha: 0.16),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: _HeroStat(
                          icon: Icons.today_rounded,
                          label: tr(context, 'Daily average', '日均支出'),
                          value: dailyAverage,
                          fg: fg,
                          muted: muted,
                        ),
                      ),
                    ],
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

class _HeroStat extends StatelessWidget {
  const _HeroStat({
    required this.icon,
    required this.label,
    required this.value,
    required this.fg,
    required this.muted,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color fg;
  final Color muted;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 17, color: muted),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: muted,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fg,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FilterChip(
      selected: selected,
      onSelected: (_) => onTap(),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      avatar: Icon(
        icon,
        size: 17,
        color: selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant,
      ),
      label: Text(label),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.filtered,
    required this.onAdd,
    required this.onClear,
  });

  final bool filtered;
  final VoidCallback onAdd;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 100),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 430),
          child: ExpressiveCard(
            padding: const EdgeInsets.fromLTRB(28, 32, 28, 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 82,
                  height: 82,
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(28),
                  ),
                  child: Icon(
                    filtered
                        ? Icons.search_off_rounded
                        : Icons.subscriptions_rounded,
                    size: 38,
                    color: scheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  filtered
                      ? tr(context, 'No subscriptions match', '没有匹配的订阅')
                      : tr(context, 'Start your first subscription', '添加第一个订阅'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  filtered
                      ? tr(
                          context,
                          'Try another search or clear the filters.',
                          '换个关键词，或清除当前筛选。',
                        )
                      : tr(
                          context,
                          'Track renewals, get reminders, and see your real monthly spend.',
                          '跟踪续费、设置提醒，看清真实月度支出。',
                        ),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: filtered ? onClear : onAdd,
                    icon: Icon(
                      filtered
                          ? Icons.filter_alt_off_rounded
                          : Icons.add_rounded,
                    ),
                    label: Text(
                      filtered
                          ? tr(context, 'Clear filters', '清除筛选')
                          : tr(context, 'Add subscription', '添加订阅'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
