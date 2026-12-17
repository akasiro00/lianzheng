import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'archive_repository.dart';
import 'ohos_bridge.dart';
import 'sqlite_archive_repository.dart';

/// Windows / Android / HarmonyOS 原生端默认打开本地落盘 SQLite 数据库。
Future<ArchiveRepository> openDefaultArchiveRepository() async {
  late final String dirPath;
  if (isOhosPlatform) {
    final ohosDir = await getOhosAppFilesDir();
    dirPath = ohosDir ?? (await getApplicationDocumentsDirectory()).path;
  } else if (Platform.isWindows) {
    final localAppData =
        Platform.environment['LOCALAPPDATA'] ??
        (await getApplicationSupportDirectory()).path;
    dirPath = p.join(localAppData, 'LianzhengOfflineV2');
  } else {
    dirPath = (await getApplicationDocumentsDirectory()).path;
  }
  final dir = Directory(dirPath);
  if (!dir.existsSync()) {
    dir.createSync(recursive: true);
  }
  return SqliteArchiveRepository.openFile(p.join(dir.path, 'archive.sqlite3'));
}

bool get isNativeSqlitePlatform => true;
