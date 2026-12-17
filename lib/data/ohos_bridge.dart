import 'dart:typed_data';

import 'ohos_bridge_stub.dart'
    if (dart.library.io) 'ohos_bridge_native.dart' as impl;

class OhosPickedFile {
  const OhosPickedFile({
    required this.name,
    required this.bytes,
    this.path,
  });

  final String name;
  final Uint8List bytes;
  final String? path;
}

/// 当前运行环境是否为 HarmonyOS / OpenHarmony 原生端。
bool get isOhosPlatform => impl.isOhosPlatform;

/// 获取鸿蒙应用沙箱 `filesDir` 路径（非鸿蒙端返回 `null`）。
Future<String?> getOhosAppFilesDir() => impl.getOhosAppFilesDir();

/// 调起鸿蒙系统 DocumentViewPicker 选择一个或多个文件并读取字节。
Future<List<OhosPickedFile>> pickOhosFiles({
  required List<String> allowedExtensions,
  bool allowMultiple = false,
}) => impl.pickOhosFiles(
  allowedExtensions: allowedExtensions,
  allowMultiple: allowMultiple,
);

/// 调起鸿蒙系统 DocumentViewPicker 保存文件字节，取消返回 `null`。
Future<String?> saveOhosFile({
  required String fileName,
  required Uint8List bytes,
  required List<String> allowedExtensions,
}) => impl.saveOhosFile(
  fileName: fileName,
  bytes: bytes,
  allowedExtensions: allowedExtensions,
);
