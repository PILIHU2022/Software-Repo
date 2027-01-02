import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A subscription brand shown in the service picker and on expense cards.
///
/// The bundled Tilla catalogue keeps [tillaId] so an existing `serviceId` from
/// the patchwork Kotlin build can be resolved back to the same artwork. Vendor
/// entries from WorldVectorLogo use a `wvl_` id and ship as SVG assets.
@immutable
class ServiceItem {
  const ServiceItem({
    required this.id,
    required this.tillaId,
    required this.name,
    required this.categoryId,
    required this.regionId,
    required this.colorHex,
    required this.iconAsset,
    this.nameZh = '',
    this.aliases = const <String>[],
    this.isVendor = false,
    this.legacyServiceId,
  });

  final String id;
  final int? tillaId;
  final String name;
  final String nameZh;
  final int categoryId;
  final int regionId;
  final String colorHex;
  final String iconAsset;
  final List<String> aliases;
  final bool isVendor;
  final String? legacyServiceId;

  String get displayName => nameZh.isEmpty ? name : nameZh;

  Color get brandColor => parseServiceColor(colorHex);

  Color get foregroundColor =>
      brandColor.computeLuminance() > 0.52 ? Colors.black : Colors.white;

  ServiceItem copyWith({
    String? id,
    int? tillaId,
    String? name,
    String? nameZh,
    int? categoryId,
    int? regionId,
    String? colorHex,
    String? iconAsset,
    List<String>? aliases,
    bool? isVendor,
    String? legacyServiceId,
  }) {
    return ServiceItem(
      id: id ?? this.id,
      tillaId: tillaId ?? this.tillaId,
      name: name ?? this.name,
      nameZh: nameZh ?? this.nameZh,
      categoryId: categoryId ?? this.categoryId,
      regionId: regionId ?? this.regionId,
      colorHex: colorHex ?? this.colorHex,
      iconAsset: iconAsset ?? this.iconAsset,
      aliases: aliases ?? this.aliases,
      isVendor: isVendor ?? this.isVendor,
      legacyServiceId: legacyServiceId ?? this.legacyServiceId,
    );
  }

  /// Parses either Tilla (`tillaId` + `name`) or WorldVectorLogo
  /// (`id` + `nameEn` + `nameZh`) catalogue records.
  factory ServiceItem.fromJson(Map<String, dynamic> json) {
    final rawTillaId = (json['tillaId'] as num?)?.toInt();
    final rawId = (json['id'] as String?)?.trim() ?? '';
    final explicitNameZh = _text(json['nameZh']);

    if (rawTillaId != null || rawId.startsWith('tilla_')) {
      final tillaId =
          rawTillaId ?? int.tryParse(rawId.substring('tilla_'.length));
      final name =
          _text(json['name']) ??
          _text(json['nameEn']) ??
          _text(json['nameZh']) ??
          'Service';
      final nameZh =
          explicitNameZh ??
          (_containsCjk(name) ? name : (_tillaNameZh[tillaId] ?? ''));
      final aliases = _mergeAliases(<String>[
        ..._stringList(json['aliases']),
        if (nameZh.isNotEmpty && nameZh != name) nameZh,
      ]);
      return ServiceItem(
        id: tillaId == null ? rawId : 'tilla_$tillaId',
        tillaId: tillaId,
        name: name,
        nameZh: nameZh,
        categoryId: (json['categoryId'] as num?)?.toInt() ?? 0,
        regionId: (json['regionId'] as num?)?.toInt() ?? 0,
        colorHex: normalizeServiceHex(json['color'] as String?),
        iconAsset: (json['iconAsset'] as String?) ?? '',
        aliases: aliases,
      );
    }

    final nameEn =
        _text(json['nameEn']) ??
        _text(json['name']) ??
        _text(json['nameZh']) ??
        'Service';
    final nameZh = explicitNameZh ?? (_containsCjk(nameEn) ? nameEn : '');
    final aliases = _mergeAliases(<String>[
      ..._stringList(json['aliases']),
      if (nameZh.isNotEmpty) nameZh,
    ]);
    return ServiceItem(
      id: rawId,
      tillaId: null,
      name: nameEn,
      nameZh: nameZh,
      categoryId: (json['categoryId'] as num?)?.toInt() ?? 0,
      regionId: (json['regionId'] as num?)?.toInt() ?? 0,
      colorHex: normalizeServiceHex(json['color'] as String?),
      iconAsset: (json['iconAsset'] as String?) ?? '',
      aliases: aliases,
      isVendor: true,
    );
  }
}

String? _text(Object? value) {
  final text = (value as String?)?.trim() ?? '';
  return text.isEmpty ? null : text;
}

List<String> _stringList(Object? value) {
  if (value is! List) return const <String>[];
  return <String>[
    for (final entry in value)
      if (entry is String && entry.trim().isNotEmpty) entry.trim(),
  ];
}

List<String> _mergeAliases(Iterable<String> values) {
  final seen = <String>{};
  final result = <String>[];
  for (final value in values) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) continue;
    if (seen.add(trimmed.toLowerCase())) result.add(trimmed);
  }
  return List<String>.unmodifiable(result);
}

bool _containsCjk(String value) => RegExp(r'[\u3400-\u9fff]').hasMatch(value);

String normalizeServiceHex(String? raw) {
  final value = (raw ?? '').trim();
  if (value.isEmpty) return '#FFFFFF';
  if (value.startsWith('#')) {
    return value.length == 9 ? value.substring(0, 7) : value;
  }
  return '#$value';
}

Color parseServiceColor(String raw) {
  final hex = normalizeServiceHex(raw).replaceFirst('#', '');
  if (hex.length == 6) {
    final value = int.tryParse(hex, radix: 16) ?? 0xFFFFFF;
    return Color(0xFF000000 | value);
  }
  if (hex.length == 8) {
    final value = int.tryParse(hex, radix: 16) ?? 0xFFFFFFFF;
    return Color(value);
  }
  return Colors.white;
}

/// Tilla category ids supplied with the bundled catalogue.
String serviceCategoryName(int categoryId) {
  return _categoryNames[categoryId] ?? 'Other';
}

/// Explicit Tilla Chinese names for English-labelled catalogue rows.
const _tillaNameZh = <int, String>{
  152: '百度网盘',
  153: '哔哩哔哩',
  156: '爱奇艺',
  157: 'QQ音乐',
  158: '腾讯视频',
  159: '优酷视频',
  209: '网易云音乐',
  212: '京东PLUS',
  253: '微信读书',
  566: 'QQ',
  588: '中国移动',
};

const _categoryNames = <int, String>{
  -2: 'Delivery & post',
  -1: 'AI tools',
  0: 'Other & popular',
  1: 'Books & audio',
  2: 'Work',
  3: 'Cloud storage',
  4: 'Support & creators',
  5: 'Learning',
  6: 'Games',
  7: 'Finance',
  8: 'Internet & communication',
  9: 'Music',
  10: 'Video streaming',
  11: 'Travel & transport',
  13: 'Food & delivery',
  15: 'Energy & home',
  16: 'Social',
  17: 'News',
  18: 'Security & privacy',
  19: 'Sports & fitness',
  20: 'Developer tools',
  21: 'Notes & productivity',
  22: 'Password managers',
  23: 'Mobile operators',
  24: 'Home services',
  25: 'Health',
  26: 'Domains & hosting',
  27: 'Smart home',
  28: 'Shopping',
  29: 'Antivirus',
  30: 'Insurance',
};

class ServiceCatalog {
  ServiceCatalog._();

  static const _assetPath = 'assets/data/tilla_services.json';
  static const _vendorAssetPath = 'assets/data/worldvectorlogo_services.json';

  static List<ServiceItem>? _all;

  /// WorldVectorLogo entries that duplicate a Tilla brand are folded into the
  /// Tilla row, keeping its stable `tilla_<id>` service id for existing data.
  static const Map<String, int> vendorMergeMap = <String, int>{
    'bilibili': 153,
    'iqiyi': 156,
    'netease-music': 209,
    'baidu-netdisk': 152,
    'youku': 159,
    'qq-music': 157,
    'tencent-qq': 566,
    'china-mobile': 588,
  };

  /// A small synchronous catalogue used before the assets finish loading.
  static final List<ServiceItem> syncBuiltins = List<ServiceItem>.unmodifiable([
    _builtin(17, 'Netflix', 10, '#E50914'),
    _builtin(8, 'Spotify', 9, '#1DB954'),
    _builtin(10, 'YouTube Premium', 10, '#FF0000'),
    _builtin(9, 'YouTube Music', 9, '#FF0000'),
    _builtin(213, 'ChatGPT', -1, '#10A37F'),
    _builtin(321, 'Claude', -1, '#D97757'),
    _builtin(2, 'Apple One', 0, '#1C1C1E'),
    _builtin(5, 'iCloud', 3, '#3693F3'),
    _builtin(1, 'Apple Music', 9, '#FA243C'),
    _builtin(3, 'Apple TV', 10, '#1C1C1E'),
    _builtin(18, 'Disney+', 10, '#113CCF'),
    _builtin(101, 'Amazon Prime', 0, '#FF9900'),
    _builtin(44, 'Amazon Prime Video', 10, '#00A8E1'),
    _builtin(11, 'Google One', 3, '#4285F4'),
    _builtin(46, 'Dropbox', 3, '#0061FF'),
    _builtin(50, 'OneDrive', 3, '#0078D4'),
    _builtin(227, 'Notion', 0, '#111111'),
    _builtin(53, 'GitHub', 20, '#181717'),
    _builtin(52, 'Figma', 20, '#F24E1E'),
    _builtin(241, 'Canva', 0, '#00C4CC'),
    _builtin(203, 'Adobe', 0, '#ED2224'),
    _builtin(49, 'Slack', 16, '#4A154B'),
    _builtin(37, 'Discord', 6, '#5865F2'),
    _builtin(197, 'Telegram Premium', 16, '#229ED9'),
    _builtin(199, 'X Premium', 16, '#111111'),
    _builtin(217, 'Reddit Premium', 16, '#FF4500'),
    _builtin(55, 'Patreon', 4, '#F96854'),
    _builtin(71, 'Audible', 1, '#F8991C'),
    _builtin(84, 'Kindle Unlimited', 1, '#232F3E'),
    _builtin(60, 'Duolingo', 0, '#58CC02'),
    _builtin(174, 'Strava', 19, '#FC4C02'),
    _builtin(34, 'PlayStation Plus', 6, '#0070D1'),
    _builtin(40, 'Xbox Game Pass', 6, '#107C10'),
    _builtin(38, 'Twitch', 6, '#9146FF'),
    _builtin(41, 'Nintendo Switch Online', 6, '#E60012'),
    _builtin(24, '1Password', 22, '#0572EC'),
    _builtin(25, 'Bitwarden', 18, '#175DDC'),
    _builtin(31, 'Proton VPN', 18, '#6D4AFF'),
    _builtin(29, 'ExpressVPN', 18, '#DA3940'),
    _builtin(28, 'NordVPN', 18, '#4687FF'),
    _builtin(32, 'Surfshark', 18, '#1EBFBF'),
    _builtin(19, 'Hulu', 10, '#1CE783'),
    _builtin(59, 'Crunchyroll', 10, '#F47521'),
    _builtin(7, 'Deezer', 9, '#A238FF'),
    _builtin(6, 'Tidal', 9, '#000000'),
    _builtin(54, 'Medium', 8, '#000000'),
    _builtin(596, 'Substack', 17, '#FF6719'),
    _builtin(218, 'Tinder', 16, '#FE3C72'),
    _builtin(63, 'Uber One', 11, '#000000'),
    _builtin(61, 'PayPal', 7, '#003087'),
    _builtin(177, 'Todoist', 21, '#E44332'),
    _builtin(47, 'Evernote', 21, '#00A82D'),
    _builtin(292, 'Cloudflare', 26, '#F38020'),
    _builtin(72, 'Digital Ocean', 20, '#0080FF'),
    _builtin(82, 'Headspace', 0, '#F47D31'),
    _builtin(517, 'Calm', 25, '#1F8A70'),
    _builtin(20, 'Paramount+', 10, '#0064FF'),
    _builtin(15, 'HBO Max', 10, '#002BE7'),
    _builtin(536, 'The New York Times', 17, '#000000'),
    _builtin(152, '百度网盘', 3, '#06A7FF'),
    _builtin(153, '哔哩哔哩', 10, '#FB7299', aliases: ['b站', 'bilibili']),
    _builtin(156, '爱奇艺', 10, '#1CC749', aliases: ['iqiyi']),
    _builtin(157, 'QQ音乐', 9, '#F5B301', aliases: ['qq music', 'qqmusic']),
    _builtin(158, '腾讯视频', 10, '#FF5B00', aliases: ['tencent video']),
    _builtin(159, '优酷视频', 10, '#0F8BFF', aliases: ['youku', '优酷']),
    _builtin(
      209,
      '网易云音乐',
      9,
      '#EC4141',
      aliases: ['netease cloud music', 'netease music', '网易云'],
    ),
    _builtin(212, '京东PLUS', 28, '#E1251B', aliases: ['jd', 'jd plus', '京东']),
    _builtin(253, '微信读书', 0, '#1AAD19', aliases: ['wechat read']),
    _builtin(566, 'QQ', 16, '#12B7F5', aliases: ['qq', '腾讯qq']),
    _builtin(
      588,
      'China Mobile',
      23,
      '#0085D0',
      nameZh: '中国移动',
      aliases: ['china mobile', '移动'],
    ),
  ]);

  static ServiceItem _builtin(
    int tillaId,
    String name,
    int categoryId,
    String color, {
    String nameZh = '',
    List<String> aliases = const <String>[],
  }) {
    final zh = nameZh.isNotEmpty ? nameZh : (_containsCjk(name) ? name : '');
    return ServiceItem(
      id: 'tilla_$tillaId',
      tillaId: tillaId,
      name: name,
      nameZh: zh,
      categoryId: categoryId,
      regionId: 0,
      colorHex: color,
      iconAsset: 'assets/services/icons/tilla_$tillaId.png',
      aliases: _mergeAliases(<String>[
        ...aliases,
        if (zh.isNotEmpty && zh != name) zh,
      ]),
    );
  }

  static final List<ServiceItem> _syncVendors = <ServiceItem>[
    _vendor('wvl_alipay', 'Alipay', '支付宝', 7, '#1677FF', const [
      '支付宝',
      'alipay',
      'zhifubao',
    ]),
    _vendor('wvl_wechat', 'WeChat', '微信', 8, '#07C160', const [
      '微信',
      'wechat',
      'weixin',
      'tencent wechat',
    ]),
    _vendor('wvl_wechat-pay', 'WeChat Pay', '微信支付', 7, '#07C160', const [
      '微信支付',
      'wechat pay',
      'weixin pay',
      '微信',
    ]),
    _vendor('wvl_xiaomi', 'Xiaomi', '小米', 23, '#FF6900', const [
      '小米',
      'xiaomi',
      'mi',
      'miui',
      '红米',
      'redmi',
    ]),
    _vendor('wvl_huawei', 'Huawei', '华为', 23, '#CF0A2C', const [
      '华为',
      'huawei',
      'harmonyos',
      '鸿蒙',
    ]),
    _vendor('wvl_taobao', 'Taobao', '淘宝', 28, '#FF5000', const [
      '淘宝',
      'taobao',
      '淘宝网',
    ]),
    _vendor('wvl_pinduoduo', 'Pinduoduo', '拼多多', 28, '#E02E24', const [
      '拼多多',
      'pinduoduo',
      'pdd',
    ]),
    _vendor('wvl_meituan', 'Meituan', '美团', 13, '#FFD100', const [
      '美团',
      'meituan',
      '美团外卖',
    ]),
    _vendor('wvl_samsung', 'Samsung', '三星', 23, '#1428A0', const [
      '三星',
      'samsung',
    ]),
    _vendor(
      'wvl_openai',
      'OpenAI / ChatGPT',
      'OpenAI / ChatGPT',
      -1,
      '#10A37F',
      const ['openai', 'chatgpt', 'gpt'],
    ),
    _vendor('wvl_tencent-qq', 'QQ', 'QQ', 16, '#12B7F5', const [
      'qq',
      '腾讯qq',
      'tencent qq',
    ]),
    _vendor('wvl_qq-music', 'QQ Music', 'QQ音乐', 9, '#F5B301', const [
      'qq音乐',
      'qq music',
      'qqmusic',
      'tencent music',
    ]),
    _vendor('wvl_bilibili', 'Bilibili', '哔哩哔哩', 10, '#FB7299', const [
      '哔哩哔哩',
      'bilibili',
      'b站',
      'b站会员',
      'bili',
    ]),
    _vendor('wvl_iqiyi', 'iQIYI', '爱奇艺', 10, '#1CC749', const [
      '爱奇艺',
      'iqiyi',
      'iqy',
    ]),
    _vendor(
      'wvl_netease-music',
      'NetEase Cloud Music',
      '网易云音乐',
      9,
      '#EC4141',
      const [
        '网易云音乐',
        '网易云',
        'netease cloud music',
        'netease music',
        'wangyiyun',
      ],
    ),
    _vendor('wvl_baidu-netdisk', 'Baidu Netdisk', '百度网盘', 3, '#06A7FF', const [
      '百度网盘',
      'baidu netdisk',
      'baidupan',
      'baidu wangpan',
      '网盘',
    ]),
    _vendor('wvl_youku', 'Youku', '优酷', 10, '#0F8BFF', const ['优酷', 'youku']),
    _vendor('wvl_china-mobile', 'China Mobile', '中国移动', 23, '#0085D0', const [
      '中国移动',
      '移动',
      'china mobile',
    ]),
    _vendor('wvl_tencent', 'Tencent', '腾讯', 0, '#006CB6', const [
      '腾讯',
      'tencent',
    ]),
    _vendor('wvl_microsoft', 'Microsoft', '微软', 2, '#737373', const [
      '微软',
      'microsoft',
      'office',
    ]),
    _vendor('wvl_apple', 'Apple', 'Apple / 苹果', 0, '#555555', const [
      '苹果',
      'apple',
      'iphone',
      'macbook',
      'mac',
    ]),
    _vendor('wvl_nintendo', 'Nintendo', '任天堂', 6, '#E60012', const [
      'nintendo',
      '任天堂',
      'switch',
    ]),
    _vendor('wvl_baidu', 'Baidu', '百度', 0, '#2932E1', const ['百度', 'baidu']),
    _vendor('wvl_alibaba', 'Alibaba', '阿里巴巴', 0, '#FF6A00', const [
      '阿里巴巴',
      'alibaba',
      '阿里',
    ]),
    _vendor('wvl_tencent-cloud', 'Tencent Cloud', '腾讯云', 26, '#006EFF', const [
      '腾讯云',
      'tencent cloud',
    ]),
    _vendor('wvl_dingtalk', 'DingTalk', '钉钉', 2, '#0089FF', const [
      '钉钉',
      'dingtalk',
      'dingding',
    ]),
    _vendor('wvl_zhihu', 'Zhihu', '知乎', 17, '#0084FF', const ['知乎', 'zhihu']),
  ];

  static ServiceItem _vendor(
    String id,
    String name,
    String nameZh,
    int categoryId,
    String color,
    List<String> aliases,
  ) {
    return ServiceItem(
      id: id,
      tillaId: null,
      name: name,
      nameZh: nameZh,
      categoryId: categoryId,
      regionId: 0,
      colorHex: color,
      iconAsset: 'assets/services/vendor/${id.substring('wvl_'.length)}.svg',
      aliases: _mergeAliases(<String>[
        ...aliases,
        if (nameZh.isNotEmpty) nameZh,
      ]),
      isVendor: true,
    );
  }

  static final List<ServiceItem> _syncCatalog = List<ServiceItem>.unmodifiable(
    mergeVendorItems(syncBuiltins, _syncVendors),
  );

  /// The synchronous catalogue used while the JSON assets are loading.
  static List<ServiceItem> get syncItems => _syncCatalog;

  /// Loads both the Tilla catalogue and WorldVectorLogo vendor icons once.
  static Future<List<ServiceItem>> load({AssetBundle? bundle}) async {
    final cached = _all;
    if (cached != null) return cached;

    final loader = bundle ?? rootBundle;
    List<ServiceItem> tilla = const <ServiceItem>[];
    List<ServiceItem> vendors = const <ServiceItem>[];
    try {
      tilla = _decodeCatalog(await loader.loadString(_assetPath));
    } catch (_) {
      // A missing/corrupt asset must not make the app unusable offline.
    }
    try {
      vendors = _decodeCatalog(await loader.loadString(_vendorAssetPath));
    } catch (_) {
      // Vendor icons are optional; the Tilla catalogue still works.
    }

    final merged = mergeVendorItems(
      tilla.isEmpty ? syncBuiltins : tilla,
      vendors.isEmpty ? _syncVendors : vendors,
    );
    _all = List<ServiceItem>.unmodifiable(merged);
    return _all!;
  }

  static List<ServiceItem> _decodeCatalog(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! List) return const <ServiceItem>[];
    final items = <ServiceItem>[];
    for (final entry in decoded) {
      if (entry is Map<String, dynamic>) {
        items.add(ServiceItem.fromJson(entry));
      } else if (entry is Map) {
        items.add(ServiceItem.fromJson(Map<String, dynamic>.from(entry)));
      }
    }
    return items;
  }

  static List<ServiceItem> get _current => _all ?? _syncCatalog;

  static ServiceItem? byId(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final item in _current) {
      if (item.id == id) return item;
    }
    return null;
  }

  static ServiceItem? resolve(String? serviceId) {
    if (serviceId == null || serviceId.isEmpty) return null;
    final direct = byId(serviceId);
    if (direct != null) return direct;
    final legacy = legacyServiceIds[serviceId];
    if (legacy != null) {
      final hit = byId('tilla_$legacy') ?? _fromSync('tilla_$legacy');
      if (hit != null) return hit;
    }
    final generic = genericServiceNames[serviceId];
    return ServiceItem(
      id: serviceId,
      tillaId: null,
      name: generic ?? _titleCase(serviceId.replaceFirst('generic_', '')),
      categoryId: 0,
      regionId: 0,
      colorHex: '#7C8B99',
      iconAsset: '',
      legacyServiceId: serviceId,
    );
  }

  static ServiceItem? _fromSync(String id) {
    for (final item in _current) {
      if (item.id == id) return item;
    }
    return null;
  }

  static List<ServiceItem> search(String query, {int? categoryId}) =>
      searchIn(_current, query, categoryId: categoryId);

  /// Pure catalogue search, safe to unit test without loading Flutter assets.
  static List<ServiceItem> searchIn(
    List<ServiceItem> source,
    String query, {
    int? categoryId,
  }) {
    final q = _normalize(query);
    final Iterable<ServiceItem> filtered = categoryId == null
        ? source
        : source.where((item) => item.categoryId == categoryId);
    if (q.isEmpty) return List<ServiceItem>.unmodifiable(filtered);
    return List<ServiceItem>.unmodifiable(
      filtered.where((item) => _matchesSearch(item, q)),
    );
  }

  static bool _matchesSearch(ServiceItem item, String q) {
    final terms = <String>[
      item.name,
      item.nameZh,
      ...item.aliases,
      serviceCategoryName(item.categoryId),
    ];
    for (final term in terms) {
      if (_normalize(term).contains(q)) return true;
    }
    return false;
  }

  static List<ServiceItem> byCategory(int categoryId) => _current
      .where((item) => item.categoryId == categoryId)
      .toList(growable: false);

  static ServiceItem? suggestForName(String name) =>
      suggestFrom(_current, name);

  /// Pure name-to-brand matcher used by the editor and by unit tests.
  ///
  /// Exact matches win over prefixes, prefixes over substrings. Short ASCII
  /// aliases (`mi`, `qq`, `1+`) only match at word boundaries so `family`
  /// cannot accidentally suggest Xiaomi.
  static ServiceItem? suggestFrom(List<ServiceItem> source, String name) {
    final q = _normalize(name);
    if (q.isEmpty) return null;

    _SuggestionHit? best;
    for (var index = 0; index < source.length; index++) {
      final item = source[index];
      final terms = <(String, int)>[
        (item.name, 0),
        if (item.nameZh.isNotEmpty) (item.nameZh, 1),
        for (final alias in item.aliases) (alias, 2),
      ];
      for (final term in terms) {
        final candidate = _normalize(term.$1);
        if (candidate.isEmpty) continue;
        final tier = _matchTier(candidate, q);
        if (tier == null) continue;
        final hit = _SuggestionHit(
          item: item,
          tier: tier,
          fieldRank: term.$2,
          term: candidate,
          index: index,
        );
        if (best == null || hit.isBetterThan(best)) best = hit;
      }
    }
    return best?.item;
  }

  static int? _matchTier(String candidate, String query) {
    if (candidate == query) return 0;
    final short = _isShortTerm(candidate);

    if (candidate.startsWith(query) && query.length >= 2) {
      return 1;
    }

    if (query.startsWith(candidate)) {
      if (!short || _hasBoundaryAfter(query, candidate.length)) {
        if (candidate.length >= 3 || candidate.contains(' ')) return 2;
      }
    }

    if (query.contains(candidate)) {
      if (!short || _hasWordBoundary(query, candidate)) return 3;
    }

    if (candidate.contains(query)) {
      if (query.length >= 4 && !short) return 3;
      if (_hasWordBoundary(candidate, query)) return 3;
    }
    return null;
  }

  static bool _isShortTerm(String value) =>
      RegExp(r'^[a-z0-9+]{1,3}$').hasMatch(value);

  static bool _hasBoundaryAfter(String value, int index) {
    if (index >= value.length) return true;
    return !_isAsciiAlnum(value.codeUnitAt(index));
  }

  static bool _hasWordBoundary(String value, String term) {
    if (term.isEmpty) return false;
    var from = 0;
    while (from <= value.length - term.length) {
      final index = value.indexOf(term, from);
      if (index < 0) return false;
      final leftOk = index == 0 || !_isAsciiAlnum(value.codeUnitAt(index - 1));
      final end = index + term.length;
      final rightOk =
          end >= value.length || !_isAsciiAlnum(value.codeUnitAt(end));
      if (leftOk && rightOk) return true;
      from = index + 1;
    }
    return false;
  }

  static bool _isAsciiAlnum(int codeUnit) {
    return (codeUnit >= 0x30 && codeUnit <= 0x39) ||
        (codeUnit >= 0x61 && codeUnit <= 0x7a) ||
        (codeUnit >= 0x41 && codeUnit <= 0x5a);
  }

  static String _normalize(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  /// Merges vendor rows into their Tilla counterparts and appends the rest.
  static List<ServiceItem> mergeVendorItems(
    List<ServiceItem> tilla,
    List<ServiceItem> vendors, {
    Map<String, int> mergeMap = vendorMergeMap,
  }) {
    final byTillaId = <int, int>{};
    final merged = <ServiceItem>[...tilla];
    for (var index = 0; index < merged.length; index++) {
      final tillaId = merged[index].tillaId;
      if (tillaId != null) byTillaId[tillaId] = index;
    }

    final vendorByTarget = <int, ServiceItem>{};
    for (final vendor in vendors) {
      final key = vendor.id.startsWith('wvl_')
          ? vendor.id.substring('wvl_'.length)
          : vendor.id;
      final target = mergeMap[key];
      if (target != null && byTillaId.containsKey(target)) {
        vendorByTarget[target] = vendor;
      } else {
        merged.add(vendor);
      }
    }

    for (final entry in vendorByTarget.entries) {
      final index = byTillaId[entry.key];
      if (index == null) continue;
      final item = merged[index];
      final vendor = entry.value;
      merged[index] = item.copyWith(
        nameZh: item.nameZh.isEmpty ? vendor.nameZh : item.nameZh,
        colorHex: vendor.colorHex,
        iconAsset: vendor.iconAsset,
        aliases: _mergeAliases(<String>[
          ...item.aliases,
          ...vendor.aliases,
          if (vendor.nameZh.isNotEmpty) vendor.nameZh,
        ]),
        isVendor: true,
      );
    }

    final seen = <String>{};
    final result = <ServiceItem>[
      for (final item in merged)
        if (seen.add(item.id)) item,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  /// Legacy ids from `apps/expenses/patches/0001-Add-a-built-in-service-icon-catalog.patch`.
  static const Map<String, int> legacyServiceIds = <String, int>{
    '1password': 24,
    'adobe': 203,
    'amazon': 101,
    'apple': 2,
    'applemusic': 1,
    'appletv': 3,
    'audible': 71,
    'bitwarden': 25,
    'canva': 241,
    'claude': 321,
    'cloudflare': 292,
    'crunchyroll': 59,
    'deezer': 7,
    'digitalocean': 72,
    'discord': 37,
    'dropbox': 46,
    'duolingo': 60,
    'evernote': 47,
    'expressvpn': 29,
    'figma': 52,
    'github': 53,
    'googledrive': 11,
    'googleone': 11,
    'headspace': 82,
    'hulu': 19,
    'instagram': 505,
    'jetbrains': 449,
    'max': 15,
    'medium': 54,
    'netflix': 17,
    'nintendo': 41,
    'nordvpn': 28,
    'notion': 227,
    'nytimes': 536,
    'onedrive': 50,
    'openai': 213,
    'paramountplus': 20,
    'patreon': 55,
    'paypal': 61,
    'playstation': 34,
    'primevideo': 44,
    'protonvpn': 31,
    'reddit': 217,
    'slack': 49,
    'snapchat': 269,
    'soundcloud': 144,
    'spotify': 8,
    'strava': 174,
    'substack': 596,
    'surfshark': 32,
    'telegram': 197,
    'tidal': 6,
    'tinder': 218,
    'todoist': 177,
    'twitch': 38,
    'uber': 63,
    'whatsapp': 0,
    'x': 199,
    'xbox': 40,
    'youtube': 10,
    'youtubemusic': 9,
  };

  static const Map<String, String> genericServiceNames = <String, String>{
    'generic_bank': 'Bank',
    'generic_childcare': 'Childcare',
    'generic_cloud': 'Cloud storage',
    'generic_education': 'Education',
    'generic_gym': 'Gym',
    'generic_health': 'Health',
    'generic_home': 'Home',
    'generic_income': 'Income',
    'generic_insurance': 'Insurance',
    'generic_internet': 'Internet',
    'generic_loan': 'Loan',
    'generic_other': 'Other',
    'generic_pet': 'Pet',
    'generic_phone': 'Phone',
    'generic_rent': 'Rent',
    'generic_shopping': 'Shopping',
    'generic_subscription': 'Subscription',
    'generic_tax': 'Tax',
    'generic_travel': 'Travel',
    'generic_utilities': 'Utilities',
  };

  static String _titleCase(String value) {
    return value
        .split(RegExp(r'[_\s-]+'))
        .where((part) => part.isNotEmpty)
        .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
        .join(' ');
  }
}

class _SuggestionHit {
  const _SuggestionHit({
    required this.item,
    required this.tier,
    required this.fieldRank,
    required this.term,
    required this.index,
  });

  final ServiceItem item;
  final int tier;
  final int fieldRank;
  final String term;
  final int index;

  bool isBetterThan(_SuggestionHit other) {
    if (tier != other.tier) return tier < other.tier;
    if (fieldRank != other.fieldRank) return fieldRank < other.fieldRank;
    if (item.isVendor != other.item.isVendor) return !item.isVendor;
    if (term.length != other.term.length)
      return term.length > other.term.length;
    return index < other.index;
  }
}
