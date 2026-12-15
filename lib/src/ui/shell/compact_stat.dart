import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';

class CompactStat extends StatelessWidget {
  const CompactStat({
    super.key,
    required this.mobileRestyled,
    required this.text,
  });

  final bool mobileRestyled;
  final String text;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.42,
      ),
      child: Container(
        padding: mobileRestyled
            ? const EdgeInsets.symmetric(horizontal: 14, vertical: 9)
            : const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: mobileRestyled
              ? palette.shellBackground
              : palette.panelBackground,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: palette.border),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            text,
            style: mobileRestyled
                ? Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)
                : Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ),
    );
  }
}
