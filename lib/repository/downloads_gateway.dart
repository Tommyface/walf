import '../data/download_collections.dart';
import '../domain/models.dart';

/// 下载任务与存储目录。
abstract interface class DownloadsGateway {
  bool get supportsDownloads;

  Future<List<DownloadJob>> downloads();

  Future<int> enqueueDownloads(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  });

  Future<int> updateDownloadCollection(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  });

  Future<void> controlDownloads(String command, {String id = ''});

  Future<DownloadBatchResult> controlDownloadBatch(
    String command,
    List<String> ids, {
    Map<String, String> expectedVersions = const {},
  });

  Future<Map<String, dynamic>> storage();

  Future<String> downloadDirectory();

  Future<void> moveDownloads(String directory);

  Future<int> workLease(String id, String command);
}
