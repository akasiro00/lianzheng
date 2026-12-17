import 'local_file_io.dart';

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
