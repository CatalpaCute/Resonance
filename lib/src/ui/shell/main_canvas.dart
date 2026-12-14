import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';

class MainCanvas extends StatelessWidget {
  const MainCanvas({
    super.key,
    required this.compact,
    required this.mobileRestyled,
    required this.flatDesktopSurface,
    required this.child,
  });

  final bool compact;
  final bool mobileRestyled;
  final bool flatDesktopSurface;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    if (mobileRestyled) {
      return ColoredBox(color: palette.shellBackground, child: child);
    }

    if (flatDesktopSurface) {
      return child;
    }

    return Container(
      decoration: BoxDecoration(
        color: palette.canvasBackground,
        borderRadius: BorderRadius.circular(compact ? 12 : 18),
        border: Border.all(color: palette.border),
        gradient: LinearGradient(
          colors: <Color>[
            palette.canvasBackground,
            palette.panelMutedBackground.withValues(
              alpha: compact ? 0.55 : 0.80,
            ),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: child,
    );
  }
}
