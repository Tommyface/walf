part of 'lan_screen.dart';

class _LanConflicts extends StatelessWidget {
  const _LanConflicts({required this.controller});
  final LanController controller;

  String _value(String field, Object? value) {
    if (field == 'member') return value == true ? '保留追剧' : '取消追剧';
    if (value == null) return '清空续播进度';
    final row = lanMap(value);
    if (field == 'status') {
      return switch (row['status']) {
        'planned' => '想看',
        'watching' => '在看',
        _ => row['manual'] == true ? '已看 · 手动标记' : '已看',
      };
    }
    return '第 ' +
        row['episode'].toString() +
        ' 集 · ' +
        formatPosition((row['position'] as num).toDouble());
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller.store,
    builder: (context, _) {
      final records = controller.store.locked
          ? <LanRecord>[]
          : controller.store.lanDocument.records.values
                .where(
                  (record) =>
                      record.conflicts > 0 &&
                      controller.store.allowsSource(record.drama.source),
                )
                .toList();
      return Scaffold(
        appBar: AppBar(title: const Text('处理记录冲突')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: records.isEmpty
                ? const Center(child: Text('没有待处理的冲突'))
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: records.length,
                    itemBuilder: (context, index) {
                      final record = records[index];
                      return Card(
                        // LanRecord.id 就是 drama.id。
                        key: ValueKey('lan-conflict-${record.id}'),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                record.drama.title,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              for (final field in record.fields.entries.where(
                                (field) => field.value.conflict,
                              )) ...[
                                Padding(
                                  padding: const EdgeInsets.only(
                                    top: 16,
                                    bottom: 4,
                                  ),
                                  child: Text(switch (field.key) {
                                    'member' => '追剧列表',
                                    'status' => '观看状态',
                                    _ => '续播进度',
                                  }),
                                ),
                                for (final candidate in field.value.values)
                                  ListTile(
                                    leading: const Icon(
                                      Icons.radio_button_unchecked_rounded,
                                    ),
                                    title: Text(
                                      _value(field.key, candidate.value),
                                    ),
                                    subtitle: const Text('使用这条记录'),
                                    onTap: () =>
                                        saveUserChange(context, () async {
                                          await controller.store
                                              .resolveLanConflict(
                                                record.id,
                                                field.key,
                                                candidate,
                                                record.hash,
                                              );
                                          controller.flush();
                                        }),
                                  ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
      );
    },
  );
}
