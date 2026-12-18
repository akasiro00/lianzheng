import 'dart:typed_data';

import 'local_file_io.dart';

bool get isLinuxPlatform => false;

Future<List<LocalFileHandle>> pickLinuxFileHandlesImpl({
  required List<String> allowedExtensions,
  required bool allowMultiple,
  String? dialogTitle,
}) async {
  throw UnsupportedError('Web 环境不走 Linux 原生文件选择器');
}

Future<String?> saveLinuxFileImpl({
  required String fileName,
  required Uint8List bytes,
  required List<String> allowedExtensions,
  String? dialogTitle,
}) async {
  throw UnsupportedError('Web 环境不走 Linux 原生文件保存器');
}

Future<String?> pickLocalDirectoryPathImpl({String? dialogTitle}) async {
  throw UnsupportedError('浏览器预览不支持直接读取本地文件夹，请使用多选文件或 Windows / Android 原生版');
}

Future<List<PickedFilePayload>> scanDirectoryArchiveFilesImpl(
  String dirPath, {
  void Function(int done, int total, String label)? onProgress,
}) async {
  throw UnsupportedError('浏览器预览不支持直接读取本地文件夹，请使用多选文件或 Windows / Android 原生版');
}

Future<List<PickedFilePayload>?> pickDirectoryArchiveFilesImpl({
  String? dialogTitle,
}) async {
  throw UnsupportedError('浏览器预览不支持直接读取本地文件夹，请使用多选文件或 Windows / Android 原生版');
}
