import 'package:flutter/material.dart';
import '../../localization/app_strings.dart';
import '../../theme/app_theme.dart';

class CompactStat extends StatelessWidget {
  const CompactStat({
    super.key,
    required this.mobileRestyled,
    required this.count,
  });

  final bool mobileRestyled;
  final int count;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    final label = context.strings.unreadCountStat(count);
    final theme = Theme.of(context).textTheme;
    final style = mobileRestyled
        ? theme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)
        : theme.bodySmall;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final labelWidth = screenWidth * 0.42;
    final padding = mobileRestyled
        ? const EdgeInsets.symmetric(horizontal: 14, vertical: 9)
        : const EdgeInsets.symmetric(horizontal: 10, vertical: 6);
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.localeOf(context),
    )..layout();
    final compact = painter.width + padding.horizontal + 2 > labelWidth;
    painter.dispose();

    final stat = Container(
      constraints: BoxConstraints(
        maxWidth: compact ? screenWidth * 0.52 : labelWidth,
      ),
      padding: compact ? const EdgeInsets.all(4) : padding,
      decoration: BoxDecoration(
        color: mobileRestyled
            ? palette.shellBackground
            : palette.panelBackground,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: palette.border),
      ),
      child: Text(
        compact ? '$count' : label,
        semanticsLabel: label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
    );
    return Semantics(
      container: true,
      child: compact
          ? Tooltip(message: label, excludeFromSemantics: true, child: stat)
          : stat,
    );
  }
}
