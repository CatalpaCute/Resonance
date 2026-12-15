import 'package:flutter/material.dart';
import '../../localization/app_strings.dart';

class BrandMark extends StatelessWidget {
  const BrandMark({
    super.key,
    required this.compact,
    this.mobileRestyled = false,
  });

  final bool compact;
  final bool mobileRestyled;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Container(
      width: compact ? (mobileRestyled ? 32 : 24) : 20,
      height: compact ? (mobileRestyled ? 32 : 24) : 20,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(
          compact ? (mobileRestyled ? 12 : 8) : 6,
        ),
        gradient: LinearGradient(
          colors: <Color>[
            theme.colorScheme.primary.withValues(alpha: 0.90),
            theme.colorScheme.primary.withValues(alpha: 0.28),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        AppBrand.mark,
        style:
            (mobileRestyled
                    ? theme.textTheme.titleSmall
                    : theme.textTheme.labelSmall)
                ?.copyWith(
                  color: theme.colorScheme.onPrimary,
                  fontWeight: FontWeight.w700,
                  height: mobileRestyled ? 1 : null,
                ),
      ),
    );
  }
}
