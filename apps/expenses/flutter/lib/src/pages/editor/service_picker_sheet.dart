import 'package:flutter/material.dart';

import '../../services/service_catalog.dart';
import '../../services/service_icon.dart';
import '../../theme/app_theme.dart';
import '../home/home_strings.dart';

@immutable
class ServiceChoice {
  const ServiceChoice({
    this.id,
    required this.name,
    this.nameZh = '',
    this.color,
    this.iconAsset,
    this.categoryId,
  });

  /// Empty string means "no brand"; null means "not chosen yet".
  final String? id;
  final String name;
  final String nameZh;
  final Color? color;
  final String? iconAsset;
  final int? categoryId;

  bool get hasBrand => id != null && id!.isNotEmpty;

  bool get explicitNoBrand => id != null && id!.isEmpty;

  static const noBrand = ServiceChoice(id: '', name: '');
}

class ServicePickerSheet extends StatefulWidget {
  const ServicePickerSheet({super.key, this.selected});

  final ServiceChoice? selected;

  static Future<ServiceChoice?> show(
    BuildContext context, {
    ServiceChoice? selected,
  }) {
    return showModalBottomSheet<ServiceChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => ServicePickerSheet(selected: selected),
    );
  }

  @override
  State<ServicePickerSheet> createState() => _ServicePickerSheetState();
}

class _ServicePickerSheetState extends State<ServicePickerSheet> {
  final TextEditingController _search = TextEditingController();
  List<ServiceItem> _items = ServiceCatalog.syncItems;
  bool _loading = true;
  String _query = '';
  int? _category;
  bool _vendorOnly = false;

  static const _categories = <(String, String, int?, bool)>[
    ('All', '全部', null, false),
    ('Popular', '常用', 0, false),
    ('Brands', '厂商', null, true),
    ('AI', 'AI', -1, false),
    ('Video', '视频', 10, false),
    ('Music', '音乐', 9, false),
    ('Cloud', '云存储', 3, false),
    ('Security', '安全', 18, false),
    ('Gaming', '游戏', 6, false),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await ServiceCatalog.load();
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<ServiceItem> get _filtered {
    final items = ServiceCatalog.searchIn(
      _items,
      _query,
      categoryId: _vendorOnly ? null : _category,
    );
    return _vendorOnly
        ? items.where((item) => item.isVendor).toList(growable: false)
        : items;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final height = MediaQuery.sizeOf(context).height * 0.9;
    return SizedBox(
      height: height,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr(context, 'Choose a service', '选择订阅服务'),
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(
                                fontWeight: FontWeight.w900,
                                letterSpacing: -0.6,
                              ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          tr(
                            context,
                            '${_items.length} services & brand icons',
                            '${_items.length} 个服务与品牌图标',
                          ),
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: tr(context, 'Close', '关闭'),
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
                  hintText: tr(
                    context,
                    'Search services & brands',
                    '搜索服务或厂商（中/英文）',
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
            ),
            SizedBox(
              height: 42,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  for (final category in _categories) ...[
                    ChoiceChip(
                      selected:
                          _category == category.$3 &&
                          _vendorOnly == category.$4,
                      onSelected: (_) => setState(() {
                        _category = category.$3;
                        _vendorOnly = category.$4;
                      }),
                      label: Text(tr(context, category.$1, category.$2)),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () => Navigator.of(context).pop(ServiceChoice.noBrand),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: scheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          Icons.style_outlined,
                          size: 21,
                          color: scheme.onSecondaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr(context, 'No brand / custom', '无品牌 / 自定义'),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              tr(
                                context,
                                'Use your own title and a tonal card',
                                '使用自定义名称与纯色卡片',
                              ),
                              style: TextStyle(
                                color: scheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _filtered.isEmpty
                  ? Center(
                      child: Text(
                        tr(context, 'No services found', '未找到服务'),
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 118,
                            mainAxisExtent: 112,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                          ),
                      itemCount: _filtered.length,
                      itemBuilder: (context, index) {
                        final item = _filtered[index];
                        final choice = ServiceChoiceList.fromItem(item);
                        final selected = widget.selected?.id == choice.id;
                        return InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () => Navigator.of(context).pop(choice),
                          child: AnimatedContainer(
                            duration: animationsDisabled(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 160),
                            padding: const EdgeInsets.fromLTRB(8, 9, 8, 7),
                            decoration: BoxDecoration(
                              color: selected
                                  ? scheme.secondaryContainer
                                  : scheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: selected
                                    ? scheme.primary.withValues(alpha: 0.55)
                                    : Colors.transparent,
                                width: 1.5,
                              ),
                            ),
                            child: Column(
                              children: [
                                ServiceAvatar(service: choice, size: 42),
                                const SizedBox(height: 7),
                                Text(
                                  tr(
                                    context,
                                    item.name,
                                    item.nameZh.isEmpty
                                        ? item.name
                                        : item.nameZh,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    height: 1.12,
                                  ),
                                ),
                              ],
                            ),
                          ),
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

class ServiceChoiceList {
  const ServiceChoiceList._();

  static ServiceChoice fromItem(ServiceItem item) {
    return ServiceChoice(
      id: item.id,
      name: item.name,
      nameZh: item.nameZh,
      color: item.brandColor,
      iconAsset: item.iconAsset,
      categoryId: item.categoryId,
    );
  }

  static List<ServiceChoice> fromItems(List<ServiceItem> items) {
    return [for (final item in items) fromItem(item)];
  }
}

class ServiceAvatar extends StatelessWidget {
  const ServiceAvatar({
    super.key,
    required this.service,
    this.size = 48,
    this.fallbackColor,
    this.fallbackLabel,
    this.showBorder = true,
  });

  final ServiceChoice? service;
  final double size;
  final Color? fallbackColor;
  final String? fallbackLabel;
  final bool showBorder;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = service?.color ?? fallbackColor ?? scheme.primaryContainer;
    final asset = service?.iconAsset ?? '';
    final svg = asset.toLowerCase().endsWith('.svg');
    final bg = svg
        ? Color.alphaBlend(
            base.withValues(alpha: 0.12),
            scheme.surfaceContainerLowest,
          )
        : (base.computeLuminance() > 0.82
              ? Color.alphaBlend(
                  base.withValues(alpha: 0.55),
                  scheme.surfaceContainerHigh,
                )
              : base);
    final label =
        (service?.name.trim().isNotEmpty == true
                ? service!.name.trim()
                : (fallbackLabel?.trim().isNotEmpty == true
                      ? fallbackLabel!.trim()
                      : '?'))
            .characters
            .first
            .toUpperCase();
    final letter = _letter(
      label,
      bg.computeLuminance() > 0.46 ? Colors.black87 : Colors.white,
    );
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * (svg ? 0.13 : 0.16)),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(size * 0.32),
        border: showBorder
            ? Border.all(
                color:
                    (bg.computeLuminance() > 0.5 ? Colors.black : Colors.white)
                        .withValues(alpha: 0.10),
              )
            : null,
      ),
      child: ServiceIconGraphic(iconAsset: asset, fallback: letter),
    );
  }

  Widget _letter(String value, Color color) {
    return Center(
      child: Text(
        value,
        style: TextStyle(
          color: color,
          fontWeight: FontWeight.w900,
          fontSize: size * 0.34,
          height: 1,
        ),
      ),
    );
  }
}
