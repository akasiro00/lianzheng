import 'dart:io';

import 'package:flutter/services.dart';

import 'ohos_bridge.dart';

const MethodChannel _ohosChannel = MethodChannel(
  'com.lianzheng.lianzheng_archive/ohos_bridge',
);

bool get isOhosPlatform => Platform.operatingSystem == 'ohos';

Future<String?> getOhosAppFilesDir() async {
  if (!isOhosPlatform) return null;
  final dir = await _ohosChannel.invokeMethod<String>('getAppFilesDir');
  if (dir == null || dir.trim().isEmpty) return null;
  return dir;
}

Future<List<OhosPickedFile>> pickOhosFiles({
  required List<String> allowedExtensions,
  bool allowMultiple = false,
}) async {
  if (!isOhosPlatform) return const [];
  final rawList = await _ohosChannel.invokeMethod<List<dynamic>>('pickFiles', {
    'allowedExtensions': allowedExtensions,
    'allowMultiple': allowMultiple,
  });
  if (rawList == null || rawList.isEmpty) return const [];
  final out = <OhosPickedFile>[];
  for (final item in rawList) {
    if (item is! Map) continue;
    final name = item['name']?.toString() ?? 'unknown';
    final path = item['path']?.toString();
    final rawBytes = item['bytes'];
    Uint8List bytes;
    if (rawBytes is Uint8List) {
      bytes = rawBytes;
    } else if (rawBytes is List<int>) {
      bytes = Uint8List.fromList(rawBytes);
    } else {
      bytes = Uint8List(0);
    }
    out.add(OhosPickedFile(name: name, bytes: bytes, path: path));
  }
  return out;
}

Future<String?> saveOhosFile({
  required String fileName,
  required Uint8List bytes,
  required List<String> allowedExtensions,
}) async {
  if (!isOhosPlatform) return null;
  final saved = await _ohosChannel.invokeMethod<String>('saveFile', {
    'fileName': fileName,
    'bytes': bytes,
    'allowedExtensions': allowedExtensions,
  });
  if (saved == null || saved.trim().isEmpty) return null;
  return saved;
}
