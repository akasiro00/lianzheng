// `.lzdb` 加密整库备份编解码器。
// 字节级完全兼容原 `database_backup.py`：
// Header = MAGIC("LZDB\x01", 5B) + salt(16B) + nonce(12B) = 33B
// KDF    = Scrypt(n=2^17=131072, r=8, p=1, dkLen=32)
// Cipher = AES-256-GCM(nonce=12B, macSize=128bit, aad=Header)

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

final Uint8List kBackupMagic = Uint8List.fromList([0x4C, 0x5A, 0x44, 0x42, 0x01]);
const int kBackupSaltLength = 16;
const int kBackupNonceLength = 12;
const int kBackupTagLength = 16;
const int kBackupHeaderLength = 5 + kBackupSaltLength + kBackupNonceLength; // 33

/// 默认使用与 Python `database_backup.py` 一致的 Scrypt 成本参数 N = 2^17。
/// 单元测试可通过 [scryptN] 降低参数以加速，生产导出始终保持 2^17。
const int kDefaultScryptN = 1 << 17;

Uint8List _deriveKey(String password, Uint8List salt, {int n = kDefaultScryptN}) {
  final scrypt = Scrypt()..init(ScryptParameters(n, 8, 1, 32, salt));
  return scrypt.process(Uint8List.fromList(utf8.encode(password)));
}

Uint8List _randomBytes(int length) {
  final rng = Random.secure();
  final bytes = Uint8List(length);
  for (var i = 0; i < length; i++) {
    bytes[i] = rng.nextInt(256);
  }
  return bytes;
}

/// 将整库快照加密为 `.lzdb` 字节流。
Uint8List encodeEncryptedBackup(
  Map<String, dynamic> snapshot,
  String password, {
  int scryptN = kDefaultScryptN,
  Uint8List? saltOverride,
  Uint8List? nonceOverride,
}) {
  if (password.length < 12) {
    throw const FormatException('备份密码至少需要 12 个字符');
  }
  final salt = saltOverride ?? _randomBytes(kBackupSaltLength);
  final nonce = nonceOverride ?? _randomBytes(kBackupNonceLength);

  final header = Uint8List(kBackupHeaderLength)
    ..setRange(0, 5, kBackupMagic)
    ..setRange(5, 21, salt)
    ..setRange(21, 33, nonce);

  final key = _deriveKey(password, salt, n: scryptN);
  final gcm = GCMBlockCipher(AESEngine())
    ..init(
      true,
      AEADParameters(
        KeyParameter(key),
        kBackupTagLength * 8,
        nonce,
        header,
      ),
    );

  final plaintext = Uint8List.fromList(utf8.encode(jsonEncode(snapshot)));
  final ciphertext = gcm.process(plaintext);

  final output = Uint8List(header.length + ciphertext.length)
    ..setRange(0, header.length, header)
    ..setRange(header.length, header.length + ciphertext.length, ciphertext);
  return output;
}

/// 解密并解析 `.lzdb` 加密整库备份字节流。
Map<String, dynamic> decodeEncryptedBackup(
  Uint8List data,
  String password, {
  int scryptN = kDefaultScryptN,
}) {
  if (data.length < kBackupHeaderLength + kBackupTagLength) {
    throw const FormatException('无法识别整库备份文件');
  }
  for (var i = 0; i < kBackupMagic.length; i++) {
    if (data[i] != kBackupMagic[i]) {
      throw const FormatException('无法识别整库备份文件');
    }
  }

  final header = Uint8List.sublistView(data, 0, kBackupHeaderLength);
  final salt = Uint8List.sublistView(data, 5, 21);
  final nonce = Uint8List.sublistView(data, 21, 33);
  final ciphertext = Uint8List.sublistView(data, kBackupHeaderLength);

  final key = _deriveKey(password, salt, n: scryptN);
  final gcm = GCMBlockCipher(AESEngine())
    ..init(
      false,
      AEADParameters(
        KeyParameter(key),
        kBackupTagLength * 8,
        nonce,
        header,
      ),
    );

  final Uint8List plaintext;
  try {
    plaintext = gcm.process(ciphertext);
  } on InvalidCipherTextException {
    throw const FormatException('备份密码错误或文件已损坏');
  } catch (_) {
    throw const FormatException('备份密码错误或文件已损坏');
  }

  try {
    final decoded = jsonDecode(utf8.decode(plaintext));
    if (decoded is! Map) {
      throw const FormatException('备份内容无效');
    }
    return Map<String, dynamic>.from(decoded);
  } catch (_) {
    throw const FormatException('备份内容无效');
  }
}
