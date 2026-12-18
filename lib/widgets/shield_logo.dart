import 'package:flutter/material.dart';

import '../theme/nebula_theme.dart';

/// 纯代码矢量盾牌 Logo（零位图，高分屏任意缩放不模糊）。
class ShieldLogo extends StatelessWidget {
  const ShieldLogo({super.key, this.size = 34});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _ShieldLogoPainter()),
    );
  }
}

class _ShieldLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final shieldPath = Path()
      ..moveTo(w * 0.50, h * 0.06)
      ..lineTo(w * 0.88, h * 0.21)
      ..lineTo(w * 0.84, h * 0.57)
      ..quadraticBezierTo(w * 0.78, h * 0.82, w * 0.50, h * 0.94)
      ..quadraticBezierTo(w * 0.22, h * 0.82, w * 0.16, h * 0.57)
      ..lineTo(w * 0.12, h * 0.21)
      ..close();

    // 柔和外发光
    canvas.drawShadow(shieldPath, NebulaColors.cobalt.withValues(alpha: 0.35), 4, false);

    // 钴蓝到极光青渐变主体
    final fillPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF1D4ED8), NebulaColors.cobalt, NebulaColors.auroraCyan],
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawPath(shieldPath, fillPaint);

    // 内部高亮半盾几何切面
    final innerPath = Path()
      ..moveTo(w * 0.50, h * 0.14)
      ..lineTo(w * 0.79, h * 0.26)
      ..lineTo(w * 0.76, h * 0.55)
      ..quadraticBezierTo(w * 0.71, h * 0.75, w * 0.50, h * 0.85)
      ..close();
    final glassHighlight = Paint()
      ..color = Colors.white.withValues(alpha: 0.20)
      ..style = PaintingStyle.fill;
    canvas.drawPath(innerPath, glassHighlight);

    // 中心安全对勾徽记
    final checkPath = Path()
      ..moveTo(w * 0.34, h * 0.50)
      ..lineTo(w * 0.46, h * 0.62)
      ..lineTo(w * 0.68, h * 0.38);
    final checkPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = w * 0.085
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    canvas.drawPath(checkPath, checkPaint);

    // 极细冰蓝高光描边
    final borderPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.65)
      ..strokeWidth = 1.1
      ..style = PaintingStyle.stroke;
    canvas.drawPath(shieldPath, borderPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
