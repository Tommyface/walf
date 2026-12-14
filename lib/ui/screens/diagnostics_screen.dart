import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../repository/app_repository.dart';
import '../../ui/components/section_header.dart';
import '../../ui/components/widgets.dart';

/// 聚合诊断页：回答「哪个源慢、哪个源失败率高、缓存命中率多少」。
///
/// 这是零内置源之后「下架失效源」的唯一决策依据——宿主的站点知识已全部下沉到
/// 模块，源失效没有任何编译期信号，只能靠运行数据判断。
///
/// 只读内存快照，不联网、不写盘。埋点自进程启动累计，因此数值是「自启动以来」
/// 而不是「最近一次」；需要对比时先点「清空累计」再复现。
class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key, required this.repository});
  final AppRepository repository;
  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  Map<String, dynamic>? _snapshot;
  Object? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.repository.diagnostics();
      if (!mounted) return;
      setState(() {
        _snapshot = data;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _reset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空累计数据？'),
        content: const Text('清空后需要重新复现问题才能看到分布。熔断状态不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await saveUserChange(context, () async {
      await widget.repository.resetDiagnostics();
      await _refresh();
    });
  }

  /// 复制为可粘贴的文本，供用户上报。
  ///
  /// 纯文本而不是 JSON：用户贴到工单里要能直接看懂，不必再解码。
  Future<void> _copy() async {
    final snapshot = _snapshot;
    if (snapshot == null) return;
    await Clipboard.setData(ClipboardData(text: _asText(snapshot)));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('诊断数据已复制')),
    );
  }

  String _asText(Map<String, dynamic> snapshot) {
    final buffer = StringBuffer();
    buffer.writeln('澜影诊断快照 ${snapshot['generatedAt'] ?? ''}');
    buffer.writeln('JS 引擎 ${snapshot['jsEngine'] ?? '未知'}');
    buffer.writeln('聚合轮次 ${snapshot['rounds'] ?? 0}'
        '，整轮平均 ${snapshot['roundAvgMs'] ?? 0} ms'
        '，最慢 ${snapshot['roundMaxMs'] ?? 0} ms');
    final hitRate = (snapshot['cacheHitRate'] as num?)?.toDouble() ?? -1;
    final poolRate = (snapshot['poolHitRate'] as num?)?.toDouble() ?? -1;
    buffer.writeln('缓存命中率 ${hitRate < 0 ? '无数据' : '${(hitRate * 100).toStringAsFixed(1)}%'}'
        '（命中 ${snapshot['cacheHits'] ?? 0} / 未命中 ${snapshot['cacheMisses'] ?? 0}）');
    buffer.writeln('JS 实例峰值 ${snapshot['vmPeak'] ?? 0} / 预算 ${snapshot['vmBudget'] ?? 0}'
        '，当前存活 ${snapshot['vmLive'] ?? 0}'
        '，池命中率 ${poolRate < 0 ? '无数据' : '${(poolRate * 100).toStringAsFixed(1)}%'}'
        '（命中 ${snapshot['poolHits'] ?? 0} / 未命中 ${snapshot['poolMisses'] ?? 0}）');
    buffer.writeln('熔断跳过 ${snapshot['breakerSkips'] ?? 0} 次'
        '，熔断中：${_openList(snapshot)}');
    buffer.writeln('');
    for (final row in _sources(snapshot)) {
      buffer.writeln('${row['source']}'
          '  平均 ${row['avgMs']} ms'
          '  最慢 ${row['maxMs']} ms'
          '  成功率 ${_percent(row['successRate'])}'
          '  条目 ${row['items']}'
          '  调用 ${row['calls']}'
          '  跳过 ${row['skipped']}'
          '${row['breakerOpen'] == true ? '  [熔断中]' : ''}');
      final lastError = row['lastError'] as String? ?? '';
      if (lastError.isNotEmpty) buffer.writeln('    最近错误：$lastError');
    }
    return buffer.toString();
  }

  String _openList(Map<String, dynamic> snapshot) {
    final open = (snapshot['breakerOpen'] as List? ?? const [])
        .whereType<String>()
        .toList();
    return open.isEmpty ? '无' : open.join('、');
  }

  List<Map<String, dynamic>> _sources(Map<String, dynamic> snapshot) => [
    for (final row in snapshot['sources'] as List? ?? const [])
      if (row is Map) Map<String, dynamic>.from(row),
  ];

  String _percent(Object? value) {
    final rate = (value as num?)?.toDouble() ?? 0;
    return '${(rate * 100).toStringAsFixed(0)}%';
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    return Scaffold(
      appBar: AppBar(
        title: const Text('聚合诊断'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: _loading ? null : _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: '复制',
            onPressed: snapshot == null ? null : _copy,
            icon: const Icon(Icons.copy_rounded),
          ),
          IconButton(
            tooltip: '清空累计',
            onPressed: _loading ? null : _reset,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ],
      ),
      body: _buildBody(snapshot),
    );
  }

  Widget _buildBody(Map<String, dynamic>? snapshot) {
    if (_loading && snapshot == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && snapshot == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, size: 40),
              const SizedBox(height: 12),
              Text('读取诊断数据失败：$_error', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: _refresh, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    if (snapshot == null) {
      return const Center(child: Text('暂无数据'));
    }
    final sources = _sources(snapshot);
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _OverviewCard(snapshot: snapshot),
          const SizedBox(height: 16),
          const SectionHeader(title: '站源明细', topGap: 0),
          if (sources.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text(
                '还没有采集到聚合数据。打开首页浏览一轮后再回来。',
                textAlign: TextAlign.center,
              ),
            ),
          for (final row in sources) _SourceTile(row: row, percent: _percent),
        ],
      ),
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({required this.snapshot});
  final Map<String, dynamic> snapshot;

  @override
  Widget build(BuildContext context) {
    final hitRate = (snapshot['cacheHitRate'] as num?)?.toDouble() ?? -1;
    final poolRate = (snapshot['poolHitRate'] as num?)?.toDouble() ?? -1;
    final open = (snapshot['breakerOpen'] as List? ?? const [])
        .whereType<String>()
        .toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _row('JS 引擎', '${snapshot['jsEngine'] ?? '未知'}'),
            _row('聚合轮次', '${snapshot['rounds'] ?? 0} 轮'),
            _row('整轮平均耗时', '${snapshot['roundAvgMs'] ?? 0} ms'),
            _row('整轮最慢', '${snapshot['roundMaxMs'] ?? 0} ms'),
            _row(
              '缓存命中率',
              // -1 表示从未查询过缓存，显示成 0% 会被误读成「完全不命中」。
              hitRate < 0
                  ? '无数据'
                  : '${(hitRate * 100).toStringAsFixed(1)}%'
                      '（${snapshot['cacheHits'] ?? 0}/${(snapshot['cacheHits'] ?? 0) + (snapshot['cacheMisses'] ?? 0)}）',
            ),
            _row(
              'JS 实例',
              '峰值 ${snapshot['vmPeak'] ?? 0} / 预算 ${snapshot['vmBudget'] ?? 0}'
                  '，当前 ${snapshot['vmLive'] ?? 0}',
            ),
            _row(
              '实例池命中率',
              // 与缓存命中率同一口径：-1 表示还没取过实例。
              poolRate < 0
                  ? '无数据'
                  : '${(poolRate * 100).toStringAsFixed(1)}%'
                      '（${snapshot['poolHits'] ?? 0}/${(snapshot['poolHits'] ?? 0) + (snapshot['poolMisses'] ?? 0)}）',
            ),
            _row('熔断跳过', '${snapshot['breakerSkips'] ?? 0} 次'),
            _row('熔断中', open.isEmpty ? '无' : open.join('、')),
            const SizedBox(height: 8),
            Text(
              '生成于 ${snapshot['generatedAt'] ?? ''}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 96, child: Text(label)),
        Expanded(child: Text(value)),
      ],
    ),
  );
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({required this.row, required this.percent});
  final Map<String, dynamic> row;
  final String Function(Object?) percent;

  @override
  Widget build(BuildContext context) {
    final breakerOpen = row['breakerOpen'] == true;
    final lastError = row['lastError'] as String? ?? '';
    return Card(
      child: ListTile(
        title: Row(
          children: [
            Expanded(child: Text('${row['source'] ?? ''}')),
            if (breakerOpen)
              const Chip(
                label: Text('熔断中'),
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '平均 ${row['avgMs'] ?? 0} ms · 最慢 ${row['maxMs'] ?? 0} ms · '
              '成功率 ${percent(row['successRate'])}',
            ),
            Text(
              '条目 ${row['items'] ?? 0} · 调用 ${row['calls'] ?? 0} · '
              '跳过 ${row['skipped'] ?? 0}',
            ),
            if (lastError.isNotEmpty)
              Text(
                '最近错误：$lastError',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    );
  }
}
