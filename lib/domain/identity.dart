// 身份证号校验、姓名规范化与脱敏显示。
// 规则与原 `archive.py` 保持一致。

const List<int> _idWeights = [
  7,
  9,
  10,
  5,
  8,
  4,
  2,
  1,
  6,
  3,
  7,
  9,
  10,
  5,
  8,
  4,
  2,
];
const String _idCheckChars = '10X98765432';
final RegExp _idPattern = RegExp(r'^[1-9][0-9]{16}[0-9X]$');

/// 去除姓名中所有空白字符，用于同号姓名一致性比对。
String normalizeNameKey(String name) {
  return name.replaceAll(RegExp(r'\s+'), '');
}

/// 校验姓名与 18 位中国居民身份证号（含日期合法性与 ISO 7064 校验位）。
({String name, String number}) validateIdentity(String? rawName, String? rawNumber) {
  if (rawName == null || rawNumber == null) {
    throw const FormatException('请填写姓名和 18 位身份证号码');
  }
  final name = rawName.trim();
  final number = rawNumber.trim().toUpperCase();
  if (name.isEmpty || !_idPattern.hasMatch(number)) {
    throw const FormatException('请填写姓名和 18 位身份证号码');
  }
  final year = int.parse(number.substring(6, 10));
  final month = int.parse(number.substring(10, 12));
  final day = int.parse(number.substring(12, 14));
  final parsed = DateTime(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    throw const FormatException('身份证号码出生日期无效');
  }
  var sum = 0;
  for (var i = 0; i < 17; i++) {
    sum += (number.codeUnitAt(i) - 48) * _idWeights[i];
  }
  if (number[17] != _idCheckChars[sum % 11]) {
    throw const FormatException('身份证号码校验位错误');
  }
  return (name: name, number: number);
}

/// 校验单个 18 位身份证号是否合法。
bool isValidIdCard(String? rawNumber) {
  try {
    validateIdentity('核验', rawNumber);
    return true;
  } on FormatException {
    return false;
  }
}

/// 生成合法校验位的虚构身份证号（仅用于合成测试/演示数据）。
String buildSyntheticIdCard(DateTime birth, int serial, {String area = '362426'}) {
  final y = birth.year.toString().padLeft(4, '0');
  final m = birth.month.toString().padLeft(2, '0');
  final d = birth.day.toString().padLeft(2, '0');
  final s = serial.toString().padLeft(3, '0');
  final prefix = '$area$y$m$d$s';
  var sum = 0;
  for (var i = 0; i < 17; i++) {
    sum += (prefix.codeUnitAt(i) - 48) * _idWeights[i];
  }
  return '$prefix${_idCheckChars[sum % 11]}';
}

/// 身份证号脱敏：默认展示前 6 位 + 8 个 `*` + 后 4 位（与设计图一致）。
String maskIdCard(String number) {
  final trimmed = number.trim();
  if (trimmed.length >= 14) {
    return '${trimmed.substring(0, 6)}********${trimmed.substring(trimmed.length - 4)}';
  }
  if (trimmed.length >= 7) {
    return '${trimmed.substring(0, 3)}****${trimmed.substring(trimmed.length - 3)}';
  }
  return trimmed;
}

/// 判断字段键名或中文标签是否为电话/手机号字段。
bool isPhoneFieldKeyOrLabel(String keyOrLabel) {
  return keyOrLabel == 'mobilePhone' ||
      keyOrLabel == 'phone' ||
      keyOrLabel == 'tel' ||
      keyOrLabel.contains('电话') ||
      keyOrLabel.contains('手机');
}

/// 清洗因 Excel 数值/货币格式导入导致的手机号千分位逗号、小数尾零与科学计数法表示
/// （如 `15,112,345,678`、`15,112,345,678.00`、`15112345678.0`、`1.5112345678E+10` → `15112345678`）。
String normalizePhoneNumber(dynamic raw) {
  if (raw == null) return '';
  final sb = StringBuffer();
  for (final rune in raw.toString().runes) {
    if (rune >= 0xFF10 && rune <= 0xFF19) {
      sb.writeCharCode(rune - 0xFF10 + 0x30);
    } else if (rune == 0xFF0C) {
      sb.write(',');
    } else if (rune == 0xFF0E) {
      sb.write('.');
    } else if (rune == 0xFF0B) {
      sb.write('+');
    } else if (rune == 0xFF0D) {
      sb.write('-');
    } else if (rune == 0xFF25) {
      sb.write('E');
    } else if (rune == 0xFF45) {
      sb.write('e');
    } else {
      sb.writeCharCode(rune);
    }
  }
  final text = sb.toString().trim();
  if (text.isEmpty) return '';

  var compact = text.replaceAll(RegExp(r'[\s,]+'), '');

  final sci = RegExp(r'^([+-]?\d+)(?:\.(\d*))?[eE]([+-]?\d+)$').firstMatch(compact);
  if (sci != null) {
    final intPart = sci.group(1)!.replaceFirst(RegExp(r'^\+'), '');
    final fracPart = sci.group(2) ?? '';
    final exp = int.tryParse(sci.group(3)!);
    if (exp != null && exp >= 0 && exp <= 30 && !intPart.startsWith('-')) {
      final digits = '$intPart$fracPart';
      final dotPos = intPart.length + exp;
      if (dotPos >= digits.length) {
        compact = '$digits${'0' * (dotPos - digits.length)}';
      } else if (dotPos > 0) {
        final tail = digits.substring(dotPos);
        if (RegExp(r'^0+$').hasMatch(tail)) {
          compact = digits.substring(0, dotPos);
        }
      }
    }
  }

  if (RegExp(r'^\d+(?:\.0+)?$').hasMatch(compact)) {
    return compact.replaceFirst(RegExp(r'\.0+$'), '');
  }

  if (compact.contains('-')) {
    final noHyphen = compact.replaceAll('-', '');
    if (RegExp(r'^1[3-9]\d{9}$').hasMatch(noHyphen)) {
      return noHyphen;
    }
  }

  return text;
}

/// 手机号脱敏：如 `138****8866`（自动兼容千分位/尾零/科学计数法格式）。
String maskPhone(String phone) {
  final trimmed = normalizePhoneNumber(phone);
  if (trimmed.length >= 11) {
    return '${trimmed.substring(0, 3)}****${trimmed.substring(trimmed.length - 4)}';
  }
  if (trimmed.length >= 7) {
    return '${trimmed.substring(0, 3)}****${trimmed.substring(trimmed.length - 2)}';
  }
  return trimmed;
}

/// 地址等长文本敏感信息脱敏：保留前 4 字与后 2 字，中间打码。
String maskAddress(String address) {
  final trimmed = address.trim();
  if (trimmed.length <= 6) return trimmed;
  return '${trimmed.substring(0, 4)}****${trimmed.substring(trimmed.length - 2)}';
}

/// 根据字段键名或中文标签判断是否为敏感信息并返回脱敏值（非敏感字段返回 null）。
String? maskSensitiveField(String keyOrLabel, String rawValue) {
  final trimmed = rawValue.trim();
  if (trimmed.isEmpty) return null;
  if (keyOrLabel == 'idCard' ||
      keyOrLabel.contains('证件号码') ||
      keyOrLabel.contains('身份证')) {
    return maskIdCard(trimmed);
  }
  if (keyOrLabel == 'mobilePhone' ||
      keyOrLabel.contains('电话') ||
      keyOrLabel.contains('手机')) {
    return maskPhone(trimmed);
  }
  if (keyOrLabel == 'address' ||
      keyOrLabel == 'originAddress' ||
      keyOrLabel.contains('常住地址') ||
      keyOrLabel.contains('户籍地址')) {
    return maskAddress(trimmed);
  }
  return null;
}

/// 从 18 位身份证号自动推算出生日期（`YYYY-MM-DD`）。
String extractBirthFromIdCard(String number) {
  final trimmed = number.trim();
  if (trimmed.length == 18 && RegExp(r'^\d{14}').hasMatch(trimmed)) {
    final y = trimmed.substring(6, 10);
    final m = trimmed.substring(10, 12);
    final d = trimmed.substring(12, 14);
    final yi = int.tryParse(y);
    final mi = int.tryParse(m);
    final di = int.tryParse(d);
    if (yi != null && mi != null && di != null) {
      final dt = DateTime(yi, mi, di);
      if (dt.year == yi && dt.month == mi && dt.day == di) {
        return '$y-$m-$d';
      }
    }
  }
  return '';
}

/// 从 18 位身份证号第 17 位自动推算性别（奇男偶女）。
String extractSexFromIdCard(String number) {
  final trimmed = number.trim();
  if (trimmed.length == 18) {
    final digit = int.tryParse(trimmed[16]);
    if (digit != null) {
      return digit.isOdd ? '男' : '女';
    }
  }
  return '';
}
