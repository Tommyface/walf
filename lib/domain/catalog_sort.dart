import './models.dart';

// 热路径上的正则全部提到顶层：`sortCatalog` 按热度/播放量排序时每条都要算
// `catalogMetric`，原来每次调用现编两个 RegExp（7206 条 = 1.4 万次编译），
// `_visible` 一次重算 45–63ms 主要就耗在这里。
final RegExp _searchPunctuation = RegExp(
  r'[\s\u3000，。！？、：；·「」『』（）【】《》“”‘’.,!?:;\-_/()\[\]{}]+',
);
final RegExp _querySplit = RegExp(r'\s+');
final RegExp _seasonPattern = RegExp(r'第([0-9零〇一二两兩三四五六七八九十百]+)([季部])');
final RegExp _naturalChunk = RegExp(r'\d+|\D+');

enum CatalogSort {
  source('默认顺序'),
  name('名称'),
  season('自然季号'),
  date('上线日期'),
  heat('热度'),
  views('播放量');

  const CatalogSort(this.label);
  final String label;
}

class CatalogView {
  const CatalogView({
    this.sort = CatalogSort.source,
    this.release = '',
    this.allSources = false,
  });
  final CatalogSort sort;
  final String release;
  final bool allSources;

  CatalogView copyWith({
    CatalogSort? sort,
    String? release,
    bool? allSources,
  }) => CatalogView(
    sort: sort ?? this.sort,
    release: release ?? this.release,
    allSources: allSources ?? this.allSources,
  );

  Map<String, dynamic> toJson() => {
    'sort': sort.name,
    'release': release,
    'allSources': allSources,
  };

  factory CatalogView.fromJson(Map<String, dynamic> value) => CatalogView(
    sort:
        CatalogSort.values
            .where((sort) => sort.name == value['sort'])
            .firstOrNull ??
        CatalogSort.source,
    release: {'', 'finished', 'ongoing', 'unknown'}.contains(value['release'])
        ? value['release'] as String
        : '',
    allSources: value['allSources'] == true,
  );
}

String normalizedSearchText(String text) {
  final value = String.fromCharCodes(
    text.runes.map(
      (rune) => rune >= 0xff01 && rune <= 0xff5e ? rune - 0xfee0 : rune,
    ),
  );
  return value.toLowerCase().replaceAll(_searchPunctuation, '');
}

bool matchesDramaQuery(Drama drama, String query) {
  final fields = normalizedSearchText(
    '${drama.title} ${drama.description} ${drama.tags.join(' ')}',
  );
  final terms = query
      .trim()
      .split(_querySplit)
      .map(normalizedSearchText)
      .where((word) => word.isNotEmpty);
  return terms.every(fields.contains);
}

double? catalogMetric(String text) {
  // 手写扫描：原来每条都要 toLowerCase + replaceAll(正则) + 正则匹配，
  // 7206 条就是 2 万多次正则调用，`_visible` 一次重算 17–38ms 的大头。
  final value = text.trim();
  if (value.isEmpty) return null;
  final buffer = StringBuffer();
  var seenDot = false;
  var index = 0;
  var suffix = '';
  for (; index < value.length; index++) {
    final rune = value.codeUnitAt(index);
    if (rune >= 0x30 && rune <= 0x39) {
      buffer.writeCharCode(rune);
    } else if (rune == 0x2e && !seenDot) {
      seenDot = true;
      buffer.writeCharCode(rune);
    } else if (rune == 0x2c ||
        rune == 0xff0c ||
        rune == 0x20 ||
        rune == 0x3000 ||
        rune == 0x09) {
      continue;
    } else {
      suffix = value.substring(index);
      break;
    }
  }
  if (buffer.isEmpty) return null;
  final number = double.tryParse(buffer.toString());
  if (number == null || !number.isFinite) return null;
  final unit = suffix.isEmpty ? '' : String.fromCharCode(suffix.runes.first);
  return number *
      switch (unit) {
        '亿' => 100000000,
        '万' || 'w' || 'W' => 10000,
        '千' || 'k' || 'K' => 1000,
        'm' || 'M' => 1000000,
        'b' || 'B' => 1000000000,
        _ => 1,
      };
}

int _seasonNumber(String label) {
  final numeric = int.tryParse(label);
  if (numeric != null) return numeric;
  const digits = {
    '零': 0,
    '〇': 0,
    '一': 1,
    '二': 2,
    '两': 2,
    '兩': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };
  var number = 0;
  var digit = 0;
  for (final rune in label.runes) {
    final character = String.fromCharCode(rune);
    if (digits.containsKey(character)) {
      digit = digit * 10 + digits[character]!;
    } else {
      final multiplier = character == '百' ? 100 : 10;
      number += (digit == 0 ? 1 : digit) * multiplier;
      digit = 0;
    }
  }
  return number + digit;
}

String _naturalTitle(String title) =>
    normalizedSearchText(title).replaceAllMapped(
      _seasonPattern,
      (match) => '第${_seasonNumber(match[1]!)}${match[2]}',
    );

int naturalTitleCompare(String left, String right) {
  final a = _naturalChunk
      .allMatches(_naturalTitle(left))
      .map((match) => match[0]!)
      .toList();
  final b = _naturalChunk
      .allMatches(_naturalTitle(right))
      .map((match) => match[0]!)
      .toList();
  for (var index = 0; index < a.length && index < b.length; index++) {
    final numberA = int.tryParse(a[index]);
    final numberB = int.tryParse(b[index]);
    final comparison = numberA != null && numberB != null
        ? numberA.compareTo(numberB)
        : a[index].compareTo(b[index]);
    if (comparison != 0) return comparison;
  }
  return a.length.compareTo(b.length);
}

int _descending(num? a, num? b) => a == null
    ? (b == null ? 0 : 1)
    : b == null
    ? -1
    : b.compareTo(a);

List<Drama> sortCatalog(Iterable<Drama> rows, CatalogView view) {
  final items = rows.where((drama) {
    if (view.release.isEmpty) return true;
    final release = drama.releaseStatus == 'completed'
        ? 'finished'
        : drama.releaseStatus;
    return view.release == 'unknown'
        ? release.isEmpty || release == 'unknown'
        : release == view.release;
  }).toList();
  if (view.sort == CatalogSort.source) return items;
  // 预计算排序键 + 下标排序：原实现比较器里每次做 map 查找（metrics[a.id] /
  // positions[a.id]）或现算 normalizedSearchText，7206 条 × 90k 次比较很贵。
  final order = List<int>.generate(items.length, (i) => i);
  switch (view.sort) {
    case CatalogSort.heat:
    case CatalogSort.views:
    case CatalogSort.date:
      final metrics = <num?>[
        for (final drama in items)
          switch (view.sort) {
            CatalogSort.heat => catalogMetric(drama.heat),
            CatalogSort.views => catalogMetric(drama.views),
            CatalogSort.date => DateTime.tryParse(
              drama.onlineDate,
            )?.millisecondsSinceEpoch,
            _ => null,
          },
      ];
      order.sort((a, b) {
        final comparison = _descending(metrics[a], metrics[b]);
        return comparison != 0 ? comparison : a.compareTo(b);
      });
      return [for (final i in order) items[i]];
    case CatalogSort.name:
      final keys = <String>[
        for (final drama in items) normalizedSearchText(drama.title),
      ];
      order.sort((a, b) {
        final comparison = keys[a].compareTo(keys[b]);
        return comparison != 0 ? comparison : a.compareTo(b);
      });
      return [for (final i in order) items[i]];
    case CatalogSort.season:
      final positions = <String, int>{
        for (final entry in items.indexed) entry.$2.id: entry.$1,
      };
      items.sort((a, b) {
        final comparison = naturalTitleCompare(a.title, b.title);
        return comparison != 0
            ? comparison
            : positions[a.id]!.compareTo(positions[b.id]!);
      });
      return items;
    case CatalogSort.source:
      return items;
  }
}
