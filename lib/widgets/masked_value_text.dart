import 'package:flutter/material.dart';

import '../theme/nebula_theme.dart';

/// 通用敏感信息展示组件：默认打码显示，点击右侧眼睛图标一键切换查看完整原文。
///
/// 当展示的 [rawValue] 变化（例如切换查看另一名人员）时自动恢复隐藏态，避免隐私遗留暴露。
class MaskedValueText extends StatefulWidget {
  const MaskedValueText({
    super.key,
    required this.rawValue,
    required this.maskedValue,
    this.style,
    this.iconSize = 15,
    this.maxLines = 1,
    this.expandText = true,
  });

  final String rawValue;
  final String maskedValue;
  final TextStyle? style;
  final double iconSize;
  final int maxLines;
  final bool expandText;

  @override
  State<MaskedValueText> createState() => _MaskedValueTextState();
}

class _MaskedValueTextState extends State<MaskedValueText> {
  bool _revealed = false;

  @override
  void didUpdateWidget(covariant MaskedValueText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rawValue != widget.rawValue) {
      _revealed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final raw = widget.rawValue.trim();
    if (raw.isEmpty) {
      return Text('—', style: widget.style);
    }

    final display = _revealed ? raw : widget.maskedValue;
    final hasMask = widget.maskedValue != raw;

    final textWidget = Text(
      display,
      maxLines: widget.maxLines,
      overflow: TextOverflow.ellipsis,
      style: widget.style,
    );

    if (!hasMask) {
      return textWidget;
    }

    return Row(
      mainAxisSize: widget.expandText ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (widget.expandText) Flexible(child: textWidget) else textWidget,
        const SizedBox(width: 4),
        Tooltip(
          message: _revealed ? '隐藏完整信息' : '查看完整信息',
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () => setState(() => _revealed = !_revealed),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Icon(
                _revealed
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: widget.iconSize,
                color: _revealed ? NebulaColors.cobalt : NebulaColors.textMuted,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
