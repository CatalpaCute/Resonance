import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';

enum BannerKind { info, error }

class InlineBanner extends StatelessWidget {
  const InlineBanner({
    super.key,
    required this.icon,
    required this.text,
    required this.kind,
    required this.compact,
    required this.onClose,
  });

  final IconData icon;
  final String text;
  final BannerKind kind;
  final bool compact;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final bool isError = kind == BannerKind.error;
    final Color foreground = isError
        ? theme.colorScheme.error
        : theme.colorScheme.primary;
    final Color background = foreground.withValues(
      alpha: isError ? 0.09 : 0.08,
    );

    return Container(
      margin: EdgeInsets.fromLTRB(compact ? 10 : 12, 10, compact ? 10 : 12, 0),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 14,
        vertical: compact ? 9 : 11,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: foreground.withValues(alpha: 0.14)),
      ),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 17, color: foreground),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              maxLines: compact ? 3 : 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(color: foreground),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: onClose,
            icon: Icon(
              Icons.close_rounded,
              size: 16,
              color: palette.secondaryText,
            ),
          ),
        ],
      ),
    );
  }
}
