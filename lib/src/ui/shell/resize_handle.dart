import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../widgets/motion.dart';

class ResizeHandle extends StatefulWidget {
  const ResizeHandle({super.key});

  @override
  State<ResizeHandle> createState() => _ResizeHandleState();
}

class _ResizeHandleState extends State<ResizeHandle> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final ThemeData theme = Theme.of(context);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: kFluidMotionFastDuration,
        curve: kFluidMotionCurve,
        width: _hovered ? 3.5 : 2,
        height: _hovered ? 72 : 56,
        decoration: BoxDecoration(
          color: _hovered
              ? theme.colorScheme.primary.withValues(alpha: 0.45)
              : palette.border,
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );
  }
}
