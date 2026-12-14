import 'package:flutter_test/flutter_test.dart';

import 'package:weft/data/storage_budget.dart';

void main() {
  group('存储体积预算', () {
    test('快照上限不得超过备份上限', () {
      expect(
        snapshotMaxBytes <= backupMaxBytes,
        isTrue,
        reason: '快照里的追剧/记录/搜索会进入备份，快照上限高于备份上限会造成'
            '「存得下、导不出」的死局；两者收敛到同一常量，改动时必须一起改',
      );
    });

    test('预算为 8 MiB 且两者相等', () {
      expect(backupMaxBytes, 8 * 1024 * 1024);
      expect(snapshotMaxBytes, backupMaxBytes);
    });
  });
}
