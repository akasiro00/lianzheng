import 'package:flutter/material.dart';

/// 纯代码渲染的「姓氏圆底头像」（零图片资源，按姓氏稳定分配柔和科技冷色调）。
class SurnameAvatar extends StatelessWidget {
  const SurnameAvatar({
    super.key,
    required this.name,
    this.size = 32,
  });

  final String name;
  final double size;

  static const _palettes = <(Color bg, Color fg)>[
    (Color(0xFFDBEAFE), Color(0xFF1D4ED8)),
    (Color(0xFFCFFAFE), Color(0xFF0E7490)),
    (Color(0xFFE0E7FF), Color(0xFF3730A3)),
    (Color(0xFFCCFBF1), Color(0xFF0F766E)),
    (Color(0xFFE0F2FE), Color(0xFF0369A1)),
  ];

  @override
  Widget build(BuildContext context) {
    final trimmed = name.trim();
    final char = trimmed.isEmpty ? '档' : trimmed.substring(0, 1);
    final idx = char.codeUnitAt(0) % _palettes.length;
    final (bg, fg) = _palettes[idx];

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        shape: BoxShape.circle,
        border: Border.all(color: fg.withValues(alpha: 0.18)),
      ),
      alignment: Alignment.center,
      child: Text(
        char,
        style: TextStyle(
          color: fg,
          fontSize: size * 0.44,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
