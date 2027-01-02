import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../data/expense_repository.dart';
import '../../services/notification_service.dart';
import '../../services/service_catalog.dart';
import '../../state/app_scope.dart';
import '../../theme/app_theme.dart';
import '../../widgets/expressive.dart';
import '../home/home_strings.dart';
import 'service_picker_sheet.dart';

class ExpenseEditorPage extends StatefulWidget {
  const ExpenseEditorPage({
    super.key,
    this.expenseId,
    this.initialServiceId,
    this.initialName,
    this.initialBrandColor,
  });

  final int? expenseId;
  final String? initialServiceId;
  final String? initialName;
  final int? initialBrandColor;

  @override
  State<ExpenseEditorPage> createState() => _ExpenseEditorPageState();
}

class _ExpenseEditorPageState extends State<ExpenseEditorPage> {
  static const _palette = <Color>[
    Color(0xFF00C9B7),
    Color(0xFF2F80ED),
    Color(0xFF7C5CFF),
    Color(0xFF2E9E5B),
    Color(0xFFF2994A),
    Color(0xFFE85D75),
    Color(0xFFE50914),
    Color(0xFFFF0000),
    Color(0xFF1DB954),
    Color(0xFF635BFF),
    Color(0xFF111827),
    Color(0xFF7C8B99),
    Color(0xFFFFC857),
    Color(0xFF00A8E8),
    Color(0xFFB5179E),
    Color(0xFF6D597A),
  ];

  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _price = TextEditingController();
  final _description = TextEditingController();
  final _link = TextEditingController();
  final _paymentMethod = TextEditingController();
  final _tagIds = <int>{};
  final _reminderDays = <int>{0};

  bool _initialized = false;
  bool _saving = false;
  int? _editingId;
  Expense? _editing;
  String? _serviceId;
  String? _serviceName;
  String? _serviceIcon;
  Color? _cardColor;
  bool _iconManuallyPicked = false;
  bool _autoMatchedIcon = false;
  bool _explicitNoBrand = false;
  bool _colorManuallyPicked = false;
  bool _autoMatchReady = false;
  bool _notify = true;
  bool _requireManual = false;
  bool _suspended = false;
  bool _isOneTime = false;
  bool _hasEndDate = false;
  bool _paymentTracking = true;
  int _everyX = 1;
  Recurrence _recurrence = Recurrence.monthly;
  String _currency = 'USD';
  DateTime _firstPayment = DateTime.now();
  DateTime? _endDate;

  ExpenseRepository get _repo => AppScope.repo(context);

  bool get _isEditing => _editingId != null;

  @override
  void initState() {
    super.initState();
    _name.addListener(_handleNameChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _autoMatchReady = true;
      _handleNameChanged();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    final repo = AppScope.repo(context);
    if (!repo.isReady && widget.expenseId != null) return;
    _initialized = true;
    _currency = repo.defaultCurrency.isEmpty ? 'USD' : repo.defaultCurrency;
    if (widget.expenseId != null) {
      Expense? found;
      for (final e in repo.allExpenses) {
        if (e.id == widget.expenseId) {
          found = e;
          break;
        }
      }
      _editingId = widget.expenseId;
      if (found != null) {
        _hydrate(found, repo);
      } else {
        _firstPayment = _dateOnly(DateTime.now());
      }
    } else {
      _firstPayment = _dateOnly(DateTime.now());
      _hydrateInitialChoice();
    }
    _loadServiceDetails();
  }

  @override
  void dispose() {
    _name.removeListener(_handleNameChanged);
    _name.dispose();
    _price.dispose();
    _description.dispose();
    _link.dispose();
    _paymentMethod.dispose();
    super.dispose();
  }

  void _handleNameChanged() {
    if (!mounted ||
        !_autoMatchReady ||
        _isEditing ||
        _iconManuallyPicked ||
        _explicitNoBrand) {
      return;
    }
    if (_serviceId != null && !_autoMatchedIcon) return;

    final suggestion = ServiceCatalog.suggestForName(_name.text);
    if (suggestion == null) {
      if (!_autoMatchedIcon) return;
      setState(() {
        _serviceId = null;
        _serviceName = null;
        _serviceIcon = null;
        _autoMatchedIcon = false;
        if (!_colorManuallyPicked) _cardColor = null;
      });
      return;
    }
    if (_autoMatchedIcon && _serviceId == suggestion.id) return;

    setState(() {
      _serviceId = suggestion.id;
      _serviceName = suggestion.name;
      _serviceIcon = suggestion.iconAsset;
      _autoMatchedIcon = true;
      if (!_colorManuallyPicked) _cardColor = suggestion.brandColor;
    });
  }

  DateTime _dateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  DateTime get _normalizedEndDate =>
      _endDate == null || _endDate!.isBefore(_firstPayment)
      ? _firstPayment
      : _endDate!;

  void _hydrate(Expense expense, ExpenseRepository repo) {
    _editing = expense;
    _name.text = expense.name;
    _price.text = _editablePrice(expense.price);
    _description.text = expense.description;
    _link.text = expense.link;
    _paymentMethod.text = expense.paymentMethod;
    _serviceId = expense.serviceId;
    _everyX = expense.everyXRecurrence < 1 ? 1 : expense.everyXRecurrence;
    _recurrence = expense.recurrence;
    _currency = expense.currencyCode.isEmpty ? _currency : expense.currencyCode;
    _firstPayment = expense.firstPayment == null
        ? _dateOnly(DateTime.now())
        : _dateOnly(
            DateTime.fromMillisecondsSinceEpoch(
              expense.firstPayment!,
            ).toLocal(),
          );
    _hasEndDate = expense.endDate != null;
    _endDate = expense.endDate == null
        ? null
        : _dateOnly(
            DateTime.fromMillisecondsSinceEpoch(expense.endDate!).toLocal(),
          );
    _notify = expense.notifyForExpense;
    _requireManual = expense.requireManualConfirmation;
    _suspended = expense.suspended;
    _isOneTime = expense.isOneTime;
    _paymentTracking = expense.paymentTracking;
    _tagIds
      ..clear()
      ..addAll(expense.tags.map((tag) => tag.id));
    _reminderDays.clear();
    for (final reminder in expense.reminders) {
      _reminderDays.add(reminder.daysBeforePayment);
    }
    if (_reminderDays.isEmpty) _reminderDays.add(0);
    final service = ServiceCatalog.resolve(_serviceId);
    _serviceName = service?.name;
    _serviceIcon = service?.iconAsset;
    final stored = repo.prefs['card_color_expense_${expense.id}'];
    if (stored is int && stored >= 0) {
      _cardColor = Color(stored);
    } else {
      _cardColor = service?.brandColor;
    }
  }

  void _hydrateInitialChoice() {
    _serviceId = widget.initialServiceId;
    _serviceName = widget.initialName;
    _cardColor = widget.initialBrandColor == null
        ? null
        : Color(widget.initialBrandColor!);
    final service = ServiceCatalog.resolve(widget.initialServiceId);
    if (service != null) {
      _serviceName = service.name;
      _serviceIcon = service.iconAsset;
      _cardColor ??= service.brandColor;
      if (widget.initialName == null || widget.initialName!.isEmpty) {
        _name.text = service.name;
      }
    }
    if (widget.initialName != null && widget.initialName!.isNotEmpty) {
      _name.text = widget.initialName!;
    }
  }

  Future<void> _loadServiceDetails() async {
    try {
      await ServiceCatalog.load();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    if (_serviceId == null && !_iconManuallyPicked && !_explicitNoBrand) {
      _handleNameChanged();
    }
    final service = ServiceCatalog.resolve(_serviceId);
    if (service == null) return;
    setState(() {
      _serviceName = service.name;
      _serviceIcon = service.iconAsset;
      if (!_colorManuallyPicked) _cardColor ??= service.brandColor;
      if (_name.text.trim().isEmpty) _name.text = service.name;
    });
  }

  String _editablePrice(double value) {
    if (value == value.roundToDouble()) return value.toInt().toString();
    return value
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }

  Future<void> _pickService() async {
    final picked = await ServicePickerSheet.show(
      context,
      selected: _serviceChoice,
    );
    if (!mounted || picked == null) return;
    final oldName = _serviceName?.trim() ?? '';
    final replaceName =
        _name.text.trim().isEmpty || _name.text.trim() == oldName;
    setState(() {
      if (picked.explicitNoBrand) {
        _iconManuallyPicked = true;
        _explicitNoBrand = true;
        _autoMatchedIcon = false;
        _serviceId = null;
        _serviceName = null;
        _serviceIcon = null;
        _cardColor = null;
      } else {
        _iconManuallyPicked = true;
        _explicitNoBrand = false;
        _autoMatchedIcon = false;
        _serviceId = picked.id;
        _serviceName = picked.name;
        _serviceIcon = picked.iconAsset;
        _cardColor = picked.color;
        if (replaceName) _name.text = picked.name;
      }
    });
  }

  ServiceChoice? get _serviceChoice {
    if (_serviceId == null && _serviceName == null) return null;
    final resolved = ServiceCatalog.resolve(_serviceId);
    return ServiceChoice(
      id: _serviceId ?? '',
      name: _serviceName ?? _name.text.trim(),
      nameZh: resolved?.nameZh ?? '',
      color: _cardColor,
      iconAsset: _serviceIcon,
    );
  }

  Future<void> _pickCurrency() async {
    final code = await _CurrencyPickerSheet.show(context, current: _currency);
    if (code != null && mounted) setState(() => _currency = code);
  }

  Future<void> _pickFirstPayment() async {
    final minDate = DateTime(2000);
    final maxDate = DateTime(2100);
    final initialDate = _firstPayment.isBefore(minDate)
        ? minDate
        : (_firstPayment.isAfter(maxDate) ? maxDate : _firstPayment);
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: minDate,
      lastDate: maxDate,
    );
    if (picked != null && mounted) {
      final date = _dateOnly(picked);
      setState(() {
        _firstPayment = date;
        if (_hasEndDate && (_endDate == null || _endDate!.isBefore(date))) {
          _endDate = date;
        }
      });
    }
  }

  Future<void> _pickEndDate() async {
    final minDate = DateTime(2000);
    final maxDate = DateTime(2100);
    final first = _firstPayment.isBefore(minDate)
        ? minDate
        : (_firstPayment.isAfter(maxDate) ? maxDate : _firstPayment);
    final currentEnd = _normalizedEndDate;
    final candidate = currentEnd.isBefore(first) ? first : currentEnd;
    final initialDate = candidate.isAfter(maxDate) ? maxDate : candidate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: first,
      lastDate: maxDate,
    );
    if (picked != null && mounted) {
      setState(() => _endDate = _dateOnly(picked));
    }
  }

  Future<void> _addTag() async {
    final result = await showDialog<(String, int)>(
      context: context,
      builder: (_) => const _AddTagDialog(),
    );
    if (result == null || !mounted) return;
    final id = await _repo.saveTag(result.$1, result.$2);
    if (!mounted) return;
    setState(() => _tagIds.add(id));
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final parsed = double.tryParse(_price.text.replaceAll(',', '.').trim());
    if (parsed == null) return;
    if (_serviceId == null && !_explicitNoBrand) {
      final suggestion = ServiceCatalog.suggestForName(_name.text);
      if (suggestion != null) {
        _serviceId = suggestion.id;
        _serviceName = suggestion.name;
        _serviceIcon = suggestion.iconAsset;
        if (!_colorManuallyPicked) _cardColor = suggestion.brandColor;
      }
    }
    final repo = _repo;
    setState(() => _saving = true);
    try {
      final reminderDays = _notify
          ? (_reminderDays.isEmpty
                ? <int>[0]
                : (_reminderDays.toList()..sort()))
          : <int>[];
      final effectiveEndDate = _hasEndDate ? _normalizedEndDate : null;
      final id = await repo.saveExpense(
        ExpenseDraft(
          id: _editingId,
          name: _name.text.trim(),
          description: _description.text.trim(),
          price: parsed,
          everyXRecurrence: _everyX < 1 ? 1 : _everyX,
          recurrence: _isOneTime ? Recurrence.monthly : _recurrence,
          firstPayment: _firstPayment.millisecondsSinceEpoch,
          currencyCode: _currency,
          notifyForExpense: _notify,
          requireManualConfirmation: _requireManual,
          endDate: effectiveEndDate?.millisecondsSinceEpoch,
          suspended: _suspended,
          serviceId: _serviceId,
          tagIds: _tagIds.toList(growable: false),
          reminderDays: reminderDays,
          paymentMethod: _paymentMethod.text.trim(),
          link: _link.text.trim(),
          isOneTime: _isOneTime,
          paymentTracking: _paymentTracking,
        ),
      );
      _editingId = id;
      await repo.updatePrefs({
        'card_color_expense_$id': _cardColor?.toARGB32() ?? -1,
      });
      final saved = repo.getExpense(id);
      saved.then((e) async {
        if (e != null) await NotificationService.instance.scheduleForExpense(e);
      });
      if (!mounted) return;
      Navigator.of(context).pop(id);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr(context, 'Could not save: $error', '保存失败：$error')),
        ),
      );
    }
  }

  Future<void> _archive() async {
    final id = _editingId;
    if (id == null) return;
    await _repo.archiveExpense(id);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _restore() async {
    final id = _editingId;
    if (id == null) return;
    await _repo.restoreExpense(id);
    if (mounted) {
      setState(() {
        _editing = _editing?.copyWith(clearArchivedDate: true);
      });
    }
  }

  Future<void> _delete() async {
    final id = _editingId;
    if (id == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.delete_outline_rounded),
        title: Text(tr(context, 'Delete this subscription?', '删除这个订阅？')),
        content: Text(
          tr(
            context,
            'This removes it permanently. Archive instead if you may want it back.',
            '这会永久删除。如果以后可能恢复，请改用归档。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr(context, 'Cancel', '取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr(context, 'Delete', '删除')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _repo.deleteExpense(id);
    await NotificationService.instance.cancelForExpense(id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final repo = _repo;
    final scheme = Theme.of(context).colorScheme;
    final archived = _editing?.isArchived ?? false;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _isEditing
              ? tr(context, 'Edit subscription', '编辑订阅')
              : tr(context, 'New subscription', '新建订阅'),
        ),
        actions: [
          if (_isEditing)
            IconButton(
              tooltip: tr(context, 'Delete', '删除'),
              onPressed: _delete,
              icon: Icon(Icons.delete_outline_rounded, color: scheme.error),
            ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
          children: [
            _ServiceSection(
              service: _serviceChoice,
              cardColor: _cardColor,
              onTap: _pickService,
              onColorPicked: (color) => setState(() {
                if (color == null) {
                  _colorManuallyPicked = false;
                  _cardColor = ServiceCatalog.resolve(_serviceId)?.brandColor;
                } else {
                  _colorManuallyPicked = true;
                  _cardColor = color;
                }
              }),
              palette: _palette,
            ),
            const SizedBox(height: 14),
            _Section(
              icon: Icons.payments_outlined,
              title: tr(context, 'Billing', '账单'),
              subtitle: tr(context, 'Amount, cycle and currency', '金额、周期与货币'),
              children: [
                TextFormField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: tr(context, 'Name', '名称'),
                    hintText: tr(
                      context,
                      'e.g. Netflix, rent, gym',
                      '例如：Netflix、房租、健身',
                    ),
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? tr(context, 'Enter a name', '请输入名称')
                      : null,
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _price,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                            RegExp(r'[-0-9.,]'),
                          ),
                        ],
                        decoration: InputDecoration(
                          labelText: tr(context, 'Amount', '金额'),
                          hintText: '0.00',
                          prefixIcon: const Icon(Icons.tag_rounded),
                        ),
                        validator: (value) {
                          final parsed = double.tryParse(
                            (value ?? '').replaceAll(',', '.').trim(),
                          );
                          if (parsed == null) {
                            return tr(context, 'Invalid amount', '金额无效');
                          }
                          return null;
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 104,
                      height: 58,
                      child: OutlinedButton(
                        onPressed: _pickCurrency,
                        child: Text(
                          _currency,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _FieldLabel(
                  title: tr(context, 'Billing cycle', '扣费周期'),
                  hint: tr(context, 'Every…', '每…'),
                ),
                const SizedBox(height: 9),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final recurrence in Recurrence.values)
                      ChoiceChip(
                        selected: _recurrence == recurrence,
                        onSelected: (_) =>
                            setState(() => _recurrence = recurrence),
                        label: Text(
                          tr(context, recurrence.label, switch (recurrence) {
                            Recurrence.daily => '每天',
                            Recurrence.weekly => '每周',
                            Recurrence.monthly => '每月',
                            Recurrence.yearly => '每年',
                          }),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr(context, 'Repeat every', '重复间隔'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    IconButton.filledTonal(
                      onPressed: _everyX > 1
                          ? () => setState(() => _everyX--)
                          : null,
                      icon: const Icon(Icons.remove_rounded, size: 19),
                    ),
                    SizedBox(
                      width: 44,
                      child: Text(
                        '$_everyX',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    IconButton.filledTonal(
                      onPressed: _everyX < 99
                          ? () => setState(() => _everyX++)
                          : null,
                      icon: const Icon(Icons.add_rounded, size: 19),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      tr(context, _recurrence.unitLabel, switch (_recurrence) {
                        Recurrence.daily => '天',
                        Recurrence.weekly => '周',
                        Recurrence.monthly => '月',
                        Recurrence.yearly => '年',
                      }),
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: _isOneTime,
                  onChanged: (value) => setState(() => _isOneTime = value),
                  title: Text(tr(context, 'One-time purchase', '一次性购买')),
                  subtitle: Text(
                    tr(
                      context,
                      'Do not add this to recurring monthly spend.',
                      '不计入月度周期支出。',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _Section(
              icon: Icons.event_repeat_rounded,
              title: tr(context, 'Schedule', '时间安排'),
              subtitle: tr(
                context,
                'First charge and optional end date',
                '首次扣费与结束日期',
              ),
              children: [
                _ValueTile(
                  icon: Icons.today_rounded,
                  label: tr(context, 'First payment', '首次扣费'),
                  value: formatFullDate(context, _firstPayment),
                  onTap: _pickFirstPayment,
                ),
                const Divider(height: 24),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: _hasEndDate,
                  onChanged: (value) => setState(() {
                    _hasEndDate = value;
                    _endDate ??= _firstPayment;
                  }),
                  title: Text(tr(context, 'End date', '结束日期')),
                  subtitle: Text(
                    tr(
                      context,
                      'Stop projecting payments after this day.',
                      '此日期后不再计算扣费。',
                    ),
                  ),
                ),
                if (_hasEndDate)
                  _ValueTile(
                    icon: Icons.event_busy_rounded,
                    label: tr(context, 'Ends on', '结束于'),
                    value: formatFullDate(context, _normalizedEndDate),
                    onTap: _pickEndDate,
                  ),
              ],
            ),
            const SizedBox(height: 14),
            _Section(
              icon: Icons.sell_outlined,
              title: tr(context, 'Organize', '整理'),
              subtitle: tr(
                context,
                'Tags, notes, link and payment method',
                '标签、备注、链接与支付方式',
              ),
              children: [
                _FieldLabel(
                  title: tr(context, 'Tags', '标签'),
                  hint: tr(context, 'Optional', '可选'),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tag in repo.tags)
                      FilterChip(
                        selected: _tagIds.contains(tag.id),
                        avatar: CircleAvatar(
                          radius: 7,
                          backgroundColor: tag.colorValue,
                        ),
                        label: Text(tag.title),
                        onSelected: (selected) => setState(() {
                          if (selected) {
                            _tagIds.add(tag.id);
                          } else {
                            _tagIds.remove(tag.id);
                          }
                        }),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.add_rounded, size: 18),
                      label: Text(tr(context, 'New tag', '新建标签')),
                      onPressed: _addTag,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _description,
                  maxLines: 3,
                  minLines: 2,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    labelText: tr(context, 'Notes', '备注'),
                    hintText: tr(
                      context,
                      'Plan details, account, etc.',
                      '套餐详情、账号等',
                    ),
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _link,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: tr(context, 'Link', '网址'),
                    hintText: 'https://',
                    prefixIcon: const Icon(Icons.link_rounded),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _paymentMethod,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: tr(context, 'Payment method', '支付方式'),
                    hintText: tr(
                      context,
                      'Visa, WeChat Pay, PayPal…',
                      'Visa、微信支付、PayPal…',
                    ),
                    prefixIcon: const Icon(Icons.credit_card_rounded),
                  ),
                ),
                const SizedBox(height: 9),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final method in const [
                      'Alipay',
                      'WeChat Pay',
                      'Visa',
                      'Mastercard',
                      'PayPal',
                      'Apple Pay',
                    ])
                      ActionChip(
                        label: Text(method),
                        onPressed: () =>
                            setState(() => _paymentMethod.text = method),
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 14),
            _Section(
              icon: Icons.notifications_active_outlined,
              title: tr(context, 'Reminders', '提醒'),
              subtitle: tr(
                context,
                'Stay ahead of the next charge',
                '提前知道下一次扣费',
              ),
              children: [
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: _notify,
                  onChanged: (value) => setState(() {
                    _notify = value;
                    if (value && _reminderDays.isEmpty) _reminderDays.add(0);
                  }),
                  title: Text(tr(context, 'Notify me', '提醒我')),
                  subtitle: Text(
                    tr(context, 'Use Android notifications.', '使用 Android 通知。'),
                  ),
                ),
                if (_notify) ...[
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final entry in const [
                        (0, 'On due date', '当天'),
                        (1, '1 day before', '提前 1 天'),
                        (3, '3 days before', '提前 3 天'),
                        (7, '7 days before', '提前 7 天'),
                      ])
                        FilterChip(
                          selected: _reminderDays.contains(entry.$1),
                          label: Text(tr(context, entry.$2, entry.$3)),
                          onSelected: (selected) => setState(() {
                            if (selected) {
                              _reminderDays.add(entry.$1);
                            } else {
                              _reminderDays.remove(entry.$1);
                            }
                          }),
                        ),
                    ],
                  ),
                ],
                const Divider(height: 22),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: _requireManual,
                  onChanged: (value) => setState(() => _requireManual = value),
                  title: Text(
                    tr(context, 'Confirm payments manually', '手动确认扣款'),
                  ),
                  subtitle: Text(
                    tr(
                      context,
                      'Mark a charge as paid yourself.',
                      '由你自己标记已付款。',
                    ),
                  ),
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: _paymentTracking,
                  onChanged: (value) =>
                      setState(() => _paymentTracking = value),
                  title: Text(tr(context, 'Track payment history', '记录付款历史')),
                  subtitle: Text(
                    tr(context, 'Keep a log of recorded charges.', '保留已付款记录。'),
                  ),
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: _suspended,
                  onChanged: (value) => setState(() => _suspended = value),
                  title: Text(tr(context, 'Pause subscription', '暂停订阅')),
                  subtitle: Text(
                    tr(
                      context,
                      'Hide it from upcoming spend and reminders.',
                      '从未来支出与提醒中隐藏。',
                    ),
                  ),
                ),
              ],
            ),
            if (_isEditing) ...[
              const SizedBox(height: 14),
              _Section(
                icon: Icons.more_horiz_rounded,
                title: tr(context, 'Manage', '管理'),
                subtitle: tr(context, 'Archive, restore or delete', '归档、恢复或删除'),
                children: [
                  if (archived)
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        onPressed: _restore,
                        icon: const Icon(Icons.unarchive_outlined),
                        label: Text(
                          tr(context, 'Restore from archive', '从归档恢复'),
                        ),
                      ),
                    )
                  else
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _archive,
                        icon: const Icon(Icons.archive_outlined),
                        label: Text(tr(context, 'Move to archive', '移到归档')),
                      ),
                    ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: TextButton.icon(
                      onPressed: _delete,
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: scheme.error,
                      ),
                      label: Text(
                        tr(context, 'Delete permanently', '永久删除'),
                        style: TextStyle(color: scheme.error),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: SizedBox(
          height: 56,
          child: FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  )
                : const Icon(Icons.check_rounded),
            label: Text(
              _saving
                  ? tr(context, 'Saving…', '保存中…')
                  : tr(context, 'Save subscription', '保存订阅'),
            ),
          ),
        ),
      ),
    );
  }
}

String formatFullDate(BuildContext context, DateTime date) {
  return '${monthShort(context, date.month)} ${date.day}, ${date.year}';
}

class _ServiceSection extends StatelessWidget {
  const _ServiceSection({
    required this.service,
    required this.cardColor,
    required this.onTap,
    required this.onColorPicked,
    required this.palette,
  });

  final ServiceChoice? service;
  final Color? cardColor;
  final VoidCallback onTap;
  final ValueChanged<Color?> onColorPicked;
  final List<Color> palette;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final current = service;
    final name = current?.name.trim();
    final displayName = current == null || name == null || name.isEmpty
        ? null
        : tr(context, name, current.nameZh.isEmpty ? name : current.nameZh);
    return ExpressiveCard(
      padding: const EdgeInsets.fromLTRB(18, 17, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: onTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        ServiceAvatar(
                          service: service,
                          size: 54,
                          fallbackColor: cardColor,
                          fallbackLabel: name,
                        ),
                        const SizedBox(width: 13),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                displayName == null
                                    ? tr(context, 'Choose a service', '选择服务')
                                    : displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.2,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                tr(
                                  context,
                                  'Auto-match by CN/EN name, or tap to search icons',
                                  '支持中英文厂商自动匹配，也可点击搜索选择',
                                ),
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.expand_more_rounded),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _FieldLabel(
                title: tr(context, 'Card colour', '卡片颜色'),
                hint: tr(context, 'Brand tone', '品牌色'),
              ),
              const Spacer(),
              if (cardColor != null)
                TextButton(
                  onPressed: () => onColorPicked(null),
                  child: Text(tr(context, 'Reset', '重置')),
                ),
            ],
          ),
          const SizedBox(height: 7),
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: palette.length + 1,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => onColorPicked(null),
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: cardColor == null
                              ? scheme.primary
                              : scheme.outlineVariant.withValues(alpha: 0.5),
                          width: cardColor == null ? 2 : 1,
                        ),
                      ),
                      child: Icon(
                        Icons.auto_awesome_rounded,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  );
                }
                final color = palette[index - 1];
                final selected = cardColor?.toARGB32() == color.toARGB32();
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onColorPicked(color),
                  child: Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: selected ? scheme.onSurface : Colors.transparent,
                        width: selected ? 2.5 : 1,
                      ),
                    ),
                    child: selected
                        ? Icon(
                            Icons.check_rounded,
                            size: 18,
                            color: color.computeLuminance() > 0.5
                                ? Colors.black87
                                : Colors.white,
                          )
                        : null,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.children,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExpressiveCard(
      padding: const EdgeInsets.fromLTRB(18, 17, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconBadge(
                icon: icon,
                size: 40,
                color: scheme.primaryContainer,
                iconColor: scheme.onPrimaryContainer,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel({required this.title, this.hint});

  final String title;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: TextStyle(
            color: scheme.onSurface,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (hint != null) ...[
          const SizedBox(width: 6),
          Text(
            hint!,
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
          ),
        ],
      ],
    );
  }
}

class _ValueTile extends StatelessWidget {
  const _ValueTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            Icon(icon, size: 21, color: scheme.primary),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    value,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

class _AddTagDialog extends StatefulWidget {
  const _AddTagDialog();

  @override
  State<_AddTagDialog> createState() => _AddTagDialogState();
}

class _AddTagDialogState extends State<_AddTagDialog> {
  static const _colors = <Color>[
    Color(0xFF00C9B7),
    Color(0xFF2F80ED),
    Color(0xFF7C5CFF),
    Color(0xFF2E9E5B),
    Color(0xFFF2994A),
    Color(0xFFE85D75),
    Color(0xFF111827),
    Color(0xFF7C8B99),
  ];

  final _controller = TextEditingController();
  Color _selected = _colors.first;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      scrollable: true,
      title: Text(tr(context, 'New tag', '新建标签')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: tr(context, 'Tag name', '标签名称'),
              hintText: tr(context, 'e.g. Work, Family', '例如：工作、家庭'),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            tr(context, 'Colour', '颜色'),
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final color in _colors)
                InkWell(
                  borderRadius: BorderRadius.circular(99),
                  onTap: () => setState(() => _selected = color),
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: color == _selected
                            ? scheme.onSurface
                            : Colors.transparent,
                        width: 2.5,
                      ),
                    ),
                    child: color == _selected
                        ? Icon(
                            Icons.check_rounded,
                            size: 16,
                            color: color.computeLuminance() > 0.5
                                ? Colors.black87
                                : Colors.white,
                          )
                        : null,
                  ),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr(context, 'Cancel', '取消')),
        ),
        FilledButton(
          onPressed: () {
            final title = _controller.text.trim();
            if (title.isEmpty) return;
            Navigator.of(context).pop((title, _selected.toARGB32()));
          },
          child: Text(tr(context, 'Add', '添加')),
        ),
      ],
    );
  }
}

class _CurrencyPickerSheet extends StatefulWidget {
  const _CurrencyPickerSheet({required this.current});

  final String current;

  static Future<String?> show(BuildContext context, {required String current}) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _CurrencyPickerSheet(current: current),
    );
  }

  @override
  State<_CurrencyPickerSheet> createState() => _CurrencyPickerSheetState();
}

class _CurrencyOption {
  const _CurrencyOption(this.code, this.name, this.symbol);

  final String code;
  final String name;
  final String symbol;
}

class _CurrencyPickerSheetState extends State<_CurrencyPickerSheet> {
  final TextEditingController _search = TextEditingController();
  List<_CurrencyOption>? _items;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = jsonDecode(
        await rootBundle.loadString('assets/data/currencies.json'),
      );
      final data = raw is Map<String, dynamic> ? raw['data'] : null;
      if (data is! Map<String, dynamic>)
        throw const FormatException('currencies');
      final items = <_CurrencyOption>[
        for (final entry in data.entries)
          _CurrencyOption(
            entry.key,
            (entry.value is Map ? entry.value['name'] as String? : null) ??
                entry.key,
            (entry.value is Map
                    ? entry.value['symbol_native'] as String?
                    : null) ??
                entry.key,
          ),
      ]..sort((a, b) => a.code.compareTo(b.code));
      if (!mounted) return;
      setState(() => _items = items);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _items = const [
          _CurrencyOption('USD', 'US Dollar', r'$'),
          _CurrencyOption('CNY', 'Chinese Yuan', 'CN¥'),
          _CurrencyOption('EUR', 'Euro', '€'),
          _CurrencyOption('JPY', 'Japanese Yen', '¥'),
          _CurrencyOption('GBP', 'British Pound', '£'),
          _CurrencyOption('HKD', 'Hong Kong Dollar', r'HK$'),
        ];
      });
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = _items;
    final query = _query.trim().toLowerCase();
    final filtered = items == null
        ? const <_CurrencyOption>[]
        : items
              .where(
                (item) =>
                    query.isEmpty ||
                    item.code.toLowerCase().contains(query) ||
                    item.name.toLowerCase().contains(query),
              )
              .toList(growable: false);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.82,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr(context, 'Currency', '货币'),
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w900),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: TextField(
                controller: _search,
                onChanged: (value) => setState(() => _query = value),
                decoration: InputDecoration(
                  hintText: tr(context, 'Search currencies', '搜索货币'),
                  prefixIcon: const Icon(Icons.search_rounded),
                ),
              ),
            ),
            Expanded(
              child: items == null
                  ? const Center(child: CircularProgressIndicator())
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final item = filtered[index];
                        final selected = item.code == widget.current;
                        return ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          selected: selected,
                          selectedTileColor: scheme.secondaryContainer,
                          leading: Container(
                            width: 40,
                            height: 40,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: Text(
                              item.symbol,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                            ),
                          ),
                          title: Text(
                            item.code,
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          subtitle: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: selected
                              ? Icon(Icons.check_rounded, color: scheme.primary)
                              : null,
                          onTap: () => Navigator.of(context).pop(item.code),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
