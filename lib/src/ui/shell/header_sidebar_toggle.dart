import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import 'shell_motion.dart';

class HeaderSidebarToggle extends StatelessWidget {
  const HeaderSidebarToggle({
    super.key,
    required this.collapsed,
    required this.onTap,
  });

  final bool collapsed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Tooltip(
      message: collapsed ? 'Expand sidebar' : 'Collapse sidebar',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: AnimatedContainer(
            duration: shellMotionDuration,
            curve: shellMotionCurve,
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: palette.panelBackground,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: palette.border),
            ),
            alignment: Alignment.center,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: collapsed ? 1 : 0),
              duration: shellMotionDuration,
              curve: shellMotionCurve,
              builder: (BuildContext context, double value, Widget? child) {
                return Transform.scale(
                  scale: 0.96 + (value * 0.04),
                  child: _PanelToggleGlyph(
                    collapsed: value >= 0.5,
                    color: palette.secondaryText,
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _PanelToggleGlyph extends StatelessWidget {
  const _PanelToggleGlyph({required this.collapsed, required this.color});

  final bool collapsed;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(15, 15),
      painter: _PanelToggleGlyphPainter(color: color, collapsed: collapsed),
    );
  }
}

class _PanelToggleGlyphPainter extends CustomPainter {
  const _PanelToggleGlyphPainter({
    required this.color,
    required this.collapsed,
  });

  final Color color;
  final bool collapsed;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final RRect panel = RRect.fromRectAndRadius(
      Rect.fromLTWH(1.2, 1.4, size.width - 2.4, size.height - 2.8),
      const Radius.circular(2.4),
    );
    canvas.drawRRect(panel, stroke);

    final double dividerX = collapsed ? 5.2 : 9.8;
    canvas.drawLine(
      Offset(dividerX, 3),
      Offset(dividerX, size.height - 3),
      stroke,
    );

    final Path arrow = Path();
    if (collapsed) {
      arrow
        ..moveTo(8.3, size.height / 2)
        ..lineTo(11.1, 5.2)
        ..moveTo(8.3, size.height / 2)
        ..lineTo(11.1, size.height - 5.2);
    } else {
      arrow
        ..moveTo(6.9, size.height / 2)
        ..lineTo(4.1, 5.2)
        ..moveTo(6.9, size.height / 2)
        ..lineTo(4.1, size.height - 5.2);
    }
    canvas.drawPath(arrow, stroke);
  }

  @override
  bool shouldRepaint(covariant _PanelToggleGlyphPainter other) {
    return other.color != color || other.collapsed != collapsed;
  }
}
