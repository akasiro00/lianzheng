import 'dart:io';

import 'package:flutter/widgets.dart';

/// 银河麒麟高分屏（如华为 L420x 14寸 2K 屏）在 Wayland + GTK3 下常回退为 dpr=1.0，
/// 此处仅对 Linux 且系统未上报缩放时应用无损矢量等比放大（默认 1.45x，可通过 LIANZHENG_UI_SCALE 覆盖）。
Widget wrapLinuxDpiScale(BuildContext context, Widget? child) {
  if (child == null) return const SizedBox.shrink();
  if (!Platform.isLinux) return child;

  final mq = MediaQuery.of(context);
  final envRaw = Platform.environment['LIANZHENG_UI_SCALE'];
  final envScale = envRaw == null ? null : double.tryParse(envRaw.trim());
  final scale = (envScale != null && envScale >= 0.8 && envScale <= 2.5)
      ? envScale
      : (mq.devicePixelRatio <= 1.05 ? 1.45 : 1.0);

  if ((scale - 1.0).abs() <= 0.01) return child;

  return LayoutBuilder(
    builder: (context, constraints) {
      final w = constraints.maxWidth;
      final h = constraints.maxHeight;
      if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0) {
        return child;
      }
      final logicalSize = Size(w / scale, h / scale);
      return FittedBox(
        fit: BoxFit.fill,
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: logicalSize.width,
          height: logicalSize.height,
          child: MediaQuery(
            data: mq.copyWith(
              size: logicalSize,
              devicePixelRatio: mq.devicePixelRatio * scale,
              padding: mq.padding / scale,
              viewInsets: mq.viewInsets / scale,
              viewPadding: mq.viewPadding / scale,
            ),
            child: child,
          ),
        ),
      );
    },
  );
}
