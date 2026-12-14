import '../domain/models.dart';

/// 剧集详情、海报、同名换源。
abstract interface class DetailGateway {
  Future<DramaDetail> detail(Drama drama);

  Future<String> cover(Drama drama, {bool force = false});

  Future<Map<String, dynamic>> crossSource(
    Drama drama, {
    bool cachedOnly = false,
    bool earlyReturn = false,
    String groupId = '',
  });
}
