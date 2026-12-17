import 'dart:typed_data';

import 'ohos_bridge.dart';

bool get isOhosPlatform => false;

Future<String?> getOhosAppFilesDir() async => null;

Future<List<OhosPickedFile>> pickOhosFiles({
  required List<String> allowedExtensions,
  bool allowMultiple = false,
}) async => const [];

Future<String?> saveOhosFile({
  required String fileName,
  required Uint8List bytes,
  required List<String> allowedExtensions,
}) async => null;
