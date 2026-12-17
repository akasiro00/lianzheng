import 'archive_repository.dart';
import 'demo_archive_repository.dart';

/// Web 预览通道回退为内存高仿真演示仓储。
Future<ArchiveRepository> openDefaultArchiveRepository() async {
  return DemoArchiveRepository();
}

bool get isNativeSqlitePlatform => false;
