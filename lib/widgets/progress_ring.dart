import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/nebula_theme.dart';

/// 纯代码 CustomPaint 环形完成度仪表盘（动态绑定填报百分比）。
class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.percentage,
    this.size = 56,
    this.strokeWidth = 5.5,
    this.showLabel = true,
  });

  final int percentage;
  final double size;
  final double strokeWidth;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final clamped = percentage.clamp(0, 100);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ProgressRingPainter(
          fraction: clamped / 100,
          strokeWidth: strokeWidth,
        ),
        child: showLabel
            ? Center(
                child: Text(
                  '$clamped%',
                  style: TextStyle(
                    fontSize: size * 0.25,
                    fontWeight: FontWeight.w700,
                    color: NebulaColors.textPrimary,
                  ),
                ),
              )
            : null,
      ),
    );
  }
}

class _ProgressRingPainter extends CustomPainter {
  const _ProgressRingPainter({
    required this.fraction,
    required this.strokeWidth,
  });

  final double fraction;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;

    final trackPaint = Paint()
      ..color = const Color(0xFFE2ECF9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    if (fraction <= 0) return;

    final rect = Rect.fromCircle(center: center, radius: radius);
    final sweep = math.pi * 2 * fraction;
    final progressPaint = Paint()
      ..shader = const SweepGradient(
        startAngle: -math.pi / 2,
        endAngle: math.pi * 1.5,
        colors: [NebulaColors.cobalt, NebulaColors.auroraCyan, NebulaColors.cobalt],
      ).createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, -math.pi / 2, sweep, false, progressPaint);
  }

  @override
  bool shouldRepaint(covariant _ProgressRingPainter oldDelegate) {
    return oldDelegate.fraction != fraction || oldDelegate.strokeWidth != strokeWidth;
  }
}
