import 'package:flutter/material.dart';

/// 「星云极光 · 轻拟态科技风」设计系统 Token 与全局主题。
class NebulaColors {
  NebulaColors._();

  // 画布与表面
  static const Color canvas = Color(0xFFF3F6FB);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color glassFill = Color(0xC7FFFFFF); // 78% 白色毛玻璃
  static const Color sidebarFill = Color(0xD8F8FBFF);
  static const Color panelTint = Color(0xFFF7FAFF);

  // 描边
  static const Color iceBorder = Color(0xFFB3D3FA);
  static const Color subtleBorder = Color(0xFFDCE7F7);
  static const Color divider = Color(0xFFE5EDF8);

  // 品牌科技渐变：电光钴蓝 -> 极光青
  static const Color cobalt = Color(0xFF2563EB);
  static const Color auroraCyan = Color(0xFF06B6D4);
  static const Color focusRing = Color(0x2B2563EB); // 淡蓝微光焦环

  static const LinearGradient brandGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [cobalt, auroraCyan],
  );

  static const LinearGradient subtleAuraGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFEAF2FF), Color(0xFFF3F6FB), Color(0xFFE8FAFD)],
  );

  // 文本层级
  static const Color textPrimary = Color(0xFF14284B);
  static const Color textSecondary = Color(0xFF475E82);
  static const Color textMuted = Color(0xFF7B90B0);

  // 语义色
  static const Color successTeal = Color(0xFF0D9488);
  static const Color successSoft = Color(0xFFE6FAF7);
  static const Color warningAmber = Color(0xFFD97706);
  static const Color warningSoft = Color(0xFFFFF4E5);
  static const Color dangerRed = Color(0xFFDC2626);
  static const Color dangerSoft = Color(0xFFFEF2F2);
  static const Color dangerBorder = Color(0xFFFECACA);

  // 选中态
  static const Color selectedTint = Color(0xFFE6F0FF);
  static const Color goldFill = Color(0xFFFFE7A3);
  static const Color goldBorder = Color(0xFFB45309);
}

class NebulaTheme {
  NebulaTheme._();

  static const List<String> fontFallback = [
    'Microsoft YaHei UI',
    'PingFang SC',
    'HarmonyOS Sans SC',
    'Noto Sans CJK SC',
    'sans-serif',
  ];

  static ThemeData build() {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: NebulaColors.cobalt,
      brightness: Brightness.light,
      surface: NebulaColors.surface,
      primary: NebulaColors.cobalt,
      secondary: NebulaColors.auroraCyan,
      error: NebulaColors.dangerRed,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: NebulaColors.canvas,
      fontFamily: 'Microsoft YaHei UI',
      fontFamilyFallback: fontFallback,
      textTheme: const TextTheme(
        headlineSmall: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: NebulaColors.textPrimary,
          letterSpacing: 0.2,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: NebulaColors.textPrimary,
        ),
        titleSmall: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: NebulaColors.textPrimary,
        ),
        bodyMedium: TextStyle(
          fontSize: 13.5,
          color: NebulaColors.textPrimary,
          height: 1.45,
        ),
        bodySmall: TextStyle(
          fontSize: 12,
          color: NebulaColors.textSecondary,
          height: 1.4,
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: NebulaColors.divider,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: NebulaColors.surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        hintStyle: const TextStyle(color: NebulaColors.textMuted, fontSize: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: NebulaColors.subtleBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: NebulaColors.subtleBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: NebulaColors.cobalt, width: 1.5),
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        side: const BorderSide(color: NebulaColors.iceBorder, width: 1.4),
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return NebulaColors.cobalt;
          return Colors.white;
        }),
      ),
    );
  }
}

/// 带淡蓝微光焦环的科技风输入框外框包装器。
class NebulaGlowField extends StatefulWidget {
  const NebulaGlowField({
    super.key,
    required this.child,
    this.borderRadius = 12,
  });

  final Widget child;
  final double borderRadius;

  @override
  State<NebulaGlowField> createState() => _NebulaGlowFieldState();
}

class _NebulaGlowFieldState extends State<NebulaGlowField> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (value) {
        if (_focused != value) setState(() => _focused = value);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          boxShadow: _focused
              ? const [
                  BoxShadow(
                    color: NebulaColors.focusRing,
                    blurRadius: 10,
                    spreadRadius: 2.5,
                  ),
                ]
              : const [],
        ),
        child: widget.child,
      ),
    );
  }
}
