import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';

class WorkspacePane extends StatelessWidget {
  const WorkspacePane({
    super.key,
    required this.child,
    this.showTrailingDivider = false,
  });

  final Widget child;
  final bool showTrailingDivider;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return DecoratedBox(
      decoration: BoxDecoration(
        border: showTrailingDivider
            ? Border(right: BorderSide(color: palette.divider))
            : null,
      ),
      child: child,
    );
  }
}
