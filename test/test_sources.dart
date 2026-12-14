import 'package:weft/domain/entity_1.dart';

/// 测试用站源集合：新架构把内置源迁移到了私有模块仓库，
/// 内置清单已清空（SourceSite.primaryValues 为空）。
/// 旧测试假设 hongguo 等内置源存在，这里以「模块源」身份统一注入，
/// 让测试在无需私有仓库的前提下恢复原本的站源供给。
const testSourceIds = <String>[
  'hongguo', 'huangdou', 'dsd', 'huaguo', 'faguo', 'wuguo',
  'mxdm', 'jcydm', 'hema', '51duanju', 'ezdmw',
];

void registerTestSources() {
  SourceSite.registerModules([
    for (final id in testSourceIds)
      SourceSite(id, id, '测试模块源 $id', capabilities: const ['catalog', 'detail', 'search']),
  ]);
}
