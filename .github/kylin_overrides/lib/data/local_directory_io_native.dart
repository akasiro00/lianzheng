import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:file_selector/file_selector.dart' as fs;

import 'local_file_io.dart';
import 'ohos_bridge.dart';

const int _maxSingleArchiveFileBytes = 32 * 1024 * 1024;

bool get isLinuxPlatform => Platform.isLinux;

/// Linux 原生 GTK3 文件选择（使用官方 file_selector_linux，无需外部 zenity）。
Future<List<LocalFileHandle>> pickLinuxFileHandlesImpl({
  required List<String> allowedExtensions,
  required bool allowMultiple,
  String? dialogTitle,
}) async {
  final groups = allowedExtensions.isEmpty
      ? const <fs.XTypeGroup>[]
      : <fs.XTypeGroup>[
          fs.XTypeGroup(
            label: dialogTitle ?? '档案文件',
            extensions: allowedExtensions,
          ),
        ];
  if (allowMultiple) {
    final files = await fs.openFiles(acceptedTypeGroups: groups);
    return files
        .map(
          (xf) => LocalFileHandle.fromLoader(
            name: xf.name,
            path: xf.path,
            loader: () => xf.readAsBytes(),
          ),
        )
        .toList();
  }
  final xf = await fs.openFile(acceptedTypeGroups: groups);
  if (xf == null) return const [];
  return [
    LocalFileHandle.fromLoader(
      name: xf.name,
      path: xf.path,
      loader: () => xf.readAsBytes(),
    ),
  ];
}

/// Linux 原生 GTK3 文件保存并写入磁盘（无需外部 zenity）。
Future<String?> saveLinuxFileImpl({
  required String fileName,
  required Uint8List bytes,
  required List<String> allowedExtensions,
  String? dialogTitle,
}) async {
  final groups = allowedExtensions.isEmpty
      ? const <fs.XTypeGroup>[]
      : <fs.XTypeGroup>[
          fs.XTypeGroup(
            label: dialogTitle ?? '保存文件',
            extensions: allowedExtensions,
          ),
        ];
  final loc = await fs.getSaveLocation(
    suggestedName: fileName,
    acceptedTypeGroups: groups,
  );
  if (loc == null || loc.path.trim().isEmpty) return null;
  var savePath = loc.path;
  if (allowedExtensions.isNotEmpty) {
    final lower = savePath.toLowerCase();
    final hasExt = allowedExtensions.any(
      (ext) => lower.endsWith('.${ext.toLowerCase()}'),
    );
    if (!hasExt) {
      savePath = '$savePath.${allowedExtensions.first}';
    }
  }
  await File(savePath).writeAsBytes(bytes, flush: true);
  return savePath;
}

/// 弹出原生文件夹选择器并返回选中的目录路径（用户取消返回 `null`）。
Future<String?> pickLocalDirectoryPathImpl({String? dialogTitle}) async {
  if (isOhosPlatform) {
    throw UnsupportedError(
      '鸿蒙平板受系统文件沙箱限制，暂不支持直接遍历外部文件夹；请使用「智能导入」多选文件，或将文件夹打包为 .zip 后导入。',
    );
  }
  if (Platform.isLinux) {
    final dirPath = await fs.getDirectoryPath();
    if (dirPath == null || dirPath.trim().isEmpty) return null;
    return dirPath;
  }
  final dirPath = await FilePicker.platform.getDirectoryPath(dialogTitle: dialogTitle);
  if (dirPath == null || dirPath.trim().isEmpty) return null;
  return dirPath;
}

/// 安全递归扫描目录内全部 `.xlsx` / `.zip` 档案文件（跳过无权限子目录、`~$` 锁文件与隐藏文件）。
Future<List<PickedFilePayload>> scanDirectoryArchiveFilesImpl(
  String dirPath, {
  void Function(int done, int total, String label)? onProgress,
}) async {
  final rootDir = Directory(dirPath);
  if (!await rootDir.exists()) return const [];

  final rootPrefix = rootDir.path.endsWith(Platform.pathSeparator)
      ? rootDir.path
      : '${rootDir.path}${Platform.pathSeparator}';

  onProgress?.call(0, 0, '正在扫描文件夹中的档案文件...');
  await Future<void>.delayed(Duration.zero);

  final files = <File>[];
  final pendingDirs = <Directory>[rootDir];
  var scannedDirs = 0;

  while (pendingDirs.isNotEmpty) {
    final current = pendingDirs.removeLast();
    scannedDirs++;
    if (scannedDirs % 3 == 0) {
      onProgress?.call(0, 0, '正在扫描子目录（已发现 ${files.length} 个档案文件）...');
      await Future<void>.delayed(Duration.zero);
    }
    try {
      await for (final entity in current.list(
        recursive: false,
        followLinks: false,
      )) {
        final baseName = entity.path.split(Platform.pathSeparator).last;
        if (baseName.startsWith('~\$') || baseName.startsWith('.')) continue;
        if (entity is Directory) {
          pendingDirs.add(entity);
        } else if (entity is File) {
          final lower = baseName.toLowerCase();
          if (lower.endsWith('.xlsx') || lower.endsWith('.zip')) {
            files.add(entity);
          }
        }
      }
    } on FileSystemException {
      // 自动跳过系统受保护或无访问权限的子目录，避免整批导入中断
      continue;
    }
  }
  files.sort((a, b) => a.path.compareTo(b.path));

  final payloads = <PickedFilePayload>[];
  final total = files.length;
  for (var i = 0; i < total; i++) {
    final file = files[i];
    final relName = file.path.startsWith(rootPrefix)
        ? file.path.substring(rootPrefix.length)
        : file.path.split(Platform.pathSeparator).last;
    final displayRel = relName.replaceAll('\\', '/');
    onProgress?.call(i, total, '正在读取文档：$displayRel');
    await Future<void>.delayed(Duration.zero);
    try {
      final len = await file.length();
      if (len <= 0 || len > _maxSingleArchiveFileBytes) continue;
      final bytes = await file.readAsBytes();
      payloads.add(
        PickedFilePayload(
          name: displayRel,
          bytes: bytes,
          path: file.path,
        ),
      );
    } on FileSystemException {
      continue;
    }
  }
  return payloads;
}

/// 递归选择文件夹内全部 `.xlsx` 详表/名单与 `.zip` 档案包（自动跳过 `~$` 临时锁文件）。
///
/// 返回 `null` 表示用户取消了文件夹选择；返回空列表表示文件夹内无符合条件的文件。
Future<List<PickedFilePayload>?> pickDirectoryArchiveFilesImpl({
  String? dialogTitle,
}) async {
  final dirPath = await pickLocalDirectoryPathImpl(dialogTitle: dialogTitle);
  if (dirPath == null) return null;
  return scanDirectoryArchiveFilesImpl(dirPath);
}
