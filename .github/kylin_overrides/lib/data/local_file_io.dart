import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'local_directory_io_web.dart'
    if (dart.library.io) 'local_directory_io_native.dart';
import 'ohos_bridge.dart';

class PickedFilePayload {
  const PickedFilePayload({
    required this.name,
    required this.bytes,
    this.path,
  });

  final String name;
  final Uint8List bytes;
  final String? path;
}

/// 跨平台（Windows / Android / HarmonyOS / Web）统一文件句柄封装。
class LocalFileHandle {
  LocalFileHandle.fromPlatformFile(PlatformFile file)
    : name = file.name,
      path = file.path,
      _memoryBytes = null,
      _platformFile = file,
      _loader = null;

  LocalFileHandle.fromMemory({
    required this.name,
    required Uint8List bytes,
    this.path,
  }) : _memoryBytes = bytes,
       _platformFile = null,
       _loader = null;

  LocalFileHandle.fromLoader({
    required this.name,
    this.path,
    required Future<Uint8List> Function() loader,
  }) : _memoryBytes = null,
       _platformFile = null,
       _loader = loader;

  final String name;
  final String? path;
  final Uint8List? _memoryBytes;
  final PlatformFile? _platformFile;
  final Future<Uint8List> Function()? _loader;

  Future<Uint8List> readAsBytes() async {
    if (_memoryBytes != null) return _memoryBytes;
    if (_loader != null) return _loader();
    return _platformFile!.xFile.readAsBytes();
  }
}

/// 跨平台选择多个本地文件句柄（不提前读字节，便于先弹出进度弹窗再逐个读取）。
Future<List<LocalFileHandle>> pickLocalFileHandles({
  required List<String> allowedExtensions,
  String? dialogTitle,
}) async {
  if (isOhosPlatform) {
    final picked = await pickOhosFiles(
      allowedExtensions: allowedExtensions,
      allowMultiple: true,
    );
    return picked
        .map(
          (f) => LocalFileHandle.fromMemory(
            name: f.name,
            bytes: f.bytes,
            path: f.path,
          ),
        )
        .toList();
  }
  if (isLinuxPlatform) {
    return pickLinuxFileHandlesImpl(
      allowedExtensions: allowedExtensions,
      allowMultiple: true,
      dialogTitle: dialogTitle,
    );
  }
  final result = await FilePicker.platform.pickFiles(
    dialogTitle: dialogTitle,
    type: FileType.custom,
    allowedExtensions: allowedExtensions,
    allowMultiple: true,
  );
  final files = result?.files ?? const <PlatformFile>[];
  return files.map(LocalFileHandle.fromPlatformFile).toList();
}

/// 跨平台选择单个本地文件句柄（不提前读字节，便于先弹出进度弹窗再读取大文件字节）。
Future<LocalFileHandle?> pickSingleLocalFileHandle({
  required List<String> allowedExtensions,
  String? dialogTitle,
}) async {
  if (isOhosPlatform) {
    final picked = await pickOhosFiles(
      allowedExtensions: allowedExtensions,
      allowMultiple: false,
    );
    if (picked.isEmpty) return null;
    final f = picked.first;
    return LocalFileHandle.fromMemory(
      name: f.name,
      bytes: f.bytes,
      path: f.path,
    );
  }
  if (isLinuxPlatform) {
    final list = await pickLinuxFileHandlesImpl(
      allowedExtensions: allowedExtensions,
      allowMultiple: false,
      dialogTitle: dialogTitle,
    );
    return list.isEmpty ? null : list.first;
  }
  final result = await FilePicker.platform.pickFiles(
    dialogTitle: dialogTitle,
    type: FileType.custom,
    allowedExtensions: allowedExtensions,
    allowMultiple: false,
  );
  final file = (result == null || result.files.isEmpty) ? null : result.files.first;
  if (file == null) return null;
  return LocalFileHandle.fromPlatformFile(file);
}

/// 逐个读取已选文件句柄字节并持续回调进度，避免批量多选文件时界面短暂卡顿。
Future<List<PickedFilePayload>> readPickedFileHandles(
  List<LocalFileHandle> files, {
  void Function(int done, int total, String label)? onProgress,
}) async {
  final payloads = <PickedFilePayload>[];
  final total = files.length;
  for (var i = 0; i < total; i++) {
    final f = files[i];
    onProgress?.call(i, total, '正在读取文档：${f.name}');
    await Future<void>.delayed(Duration.zero);
    final bytes = await f.readAsBytes();
    payloads.add(PickedFilePayload(name: f.name, bytes: bytes, path: f.path));
  }
  return payloads;
}

/// 跨平台（Windows / Android / HarmonyOS / Web）统一选择本地文件并读取字节。
Future<List<PickedFilePayload>> pickLocalFiles({
  required List<String> allowedExtensions,
  bool allowMultiple = false,
  String? dialogTitle,
}) async {
  if (!allowMultiple) {
    final file = await pickSingleLocalFileHandle(
      allowedExtensions: allowedExtensions,
      dialogTitle: dialogTitle,
    );
    if (file == null) return const [];
    final bytes = await file.readAsBytes();
    return [PickedFilePayload(name: file.name, bytes: bytes, path: file.path)];
  }

  final files = await pickLocalFileHandles(
    allowedExtensions: allowedExtensions,
    dialogTitle: dialogTitle,
  );
  if (files.isEmpty) return const [];
  return readPickedFileHandles(files);
}

/// 跨平台（Windows / Android / HarmonyOS / Web）统一保存本地文件字节。
Future<String?> saveLocalFile({
  required String fileName,
  required Uint8List bytes,
  required List<String> allowedExtensions,
  String? dialogTitle,
}) async {
  if (isOhosPlatform) {
    return saveOhosFile(
      fileName: fileName,
      bytes: bytes,
      allowedExtensions: allowedExtensions,
    );
  }
  if (isLinuxPlatform) {
    return saveLinuxFileImpl(
      fileName: fileName,
      bytes: bytes,
      allowedExtensions: allowedExtensions,
      dialogTitle: dialogTitle,
    );
  }
  final savedPath = await FilePicker.platform.saveFile(
    dialogTitle: dialogTitle,
    fileName: fileName,
    type: FileType.custom,
    allowedExtensions: allowedExtensions,
    bytes: bytes,
  );
  if (savedPath == null || savedPath.trim().isEmpty) return null;
  return savedPath;
}

/// 选择本地目录路径（返回 `null` 表示取消选择）。
Future<String?> pickLocalDirectoryPath({String? dialogTitle}) {
  return pickLocalDirectoryPathImpl(dialogTitle: dialogTitle);
}

/// 递归扫描指定目录内全部 `.xlsx` 与 `.zip` 文件，支持实时进度回调。
Future<List<PickedFilePayload>> scanDirectoryArchiveFiles(
  String dirPath, {
  void Function(int done, int total, String label)? onProgress,
}) {
  return scanDirectoryArchiveFilesImpl(dirPath, onProgress: onProgress);
}

/// 递归选择文件夹内全部 `.xlsx` 与 `.zip` 文件（返回 `null` 表示取消选择）。
Future<List<PickedFilePayload>?> pickDirectoryArchiveFiles({
  String? dialogTitle,
}) {
  return pickDirectoryArchiveFilesImpl(dialogTitle: dialogTitle);
}
