import 'package:flutter_test/flutter_test.dart';
import 'package:recurring_expense_tracker_flutter/src/services/service_catalog.dart';

void main() {
  group('service picker catalogue merge', () {
    final tillaBilibili = ServiceItem.fromJson({
      'tillaId': 153,
      'name': '哔哩哔哩',
      'categoryId': 10,
      'color': '#FB7299',
      'aliases': ['bilibili', 'b站'],
      'iconAsset': 'assets/services/icons/tilla_153.png',
    });
    final vendorBilibili = ServiceItem.fromJson({
      'id': 'wvl_bilibili',
      'key': 'bilibili',
      'nameEn': 'Bilibili',
      'nameZh': '哔哩哔哩',
      'categoryId': 10,
      'color': '#FB7299',
      'aliases': ['哔哩哔哩', 'bilibili', 'b站', 'bili'],
      'iconAsset': 'assets/services/vendor/bilibili.svg',
    });
    final vendorTaobao = ServiceItem.fromJson({
      'id': 'wvl_taobao',
      'key': 'taobao',
      'nameEn': 'Taobao',
      'nameZh': '淘宝',
      'categoryId': 28,
      'color': '#FF5000',
      'aliases': ['淘宝', 'taobao'],
      'iconAsset': 'assets/services/vendor/taobao.svg',
    });

    test('folds mapped vendors into the stable Tilla id', () {
      final merged = ServiceCatalog.mergeVendorItems(
        [tillaBilibili],
        [vendorBilibili, vendorTaobao],
      );

      expect(merged.map((item) => item.id), isNot(contains('wvl_bilibili')));
      expect(merged.where((item) => item.id == 'tilla_153'), hasLength(1));
      final bilibili = merged.firstWhere((item) => item.id == 'tilla_153');
      expect(bilibili.name, '哔哩哔哩');
      expect(bilibili.iconAsset, 'assets/services/vendor/bilibili.svg');
      expect(bilibili.aliases, containsAll(['哔哩哔哩', 'bili']));
      expect(bilibili.isVendor, isTrue);

      final taobao = merged.firstWhere((item) => item.id == 'wvl_taobao');
      expect(taobao.name, 'Taobao');
      expect(taobao.nameZh, '淘宝');
      expect(taobao.isVendor, isTrue);
      expect(merged, hasLength(2));
    });

    test('searches merged aliases and filters by category', () {
      final merged = ServiceCatalog.mergeVendorItems(
        [tillaBilibili],
        [vendorBilibili, vendorTaobao],
      );

      expect(ServiceCatalog.searchIn(merged, 'b站').single.id, 'tilla_153');
      expect(ServiceCatalog.searchIn(merged, '淘宝').single.id, 'wvl_taobao');
      expect(
        ServiceCatalog.searchIn(merged, '', categoryId: 28).single.id,
        'wvl_taobao',
      );
    });

    test('suggestFrom respects explicit brand names in a pure list', () {
      final source = <ServiceItem>[tillaBilibili, vendorTaobao];
      expect(ServiceCatalog.suggestFrom(source, '哔哩哔哩')?.id, 'tilla_153');
      expect(ServiceCatalog.suggestFrom(source, 'taobao')?.id, 'wvl_taobao');
      expect(ServiceCatalog.suggestFrom(source, 'family share'), isNull);
    });
  });
}
