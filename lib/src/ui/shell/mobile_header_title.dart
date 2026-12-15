import 'package:flutter/material.dart';
import '../../localization/app_strings.dart';
import '../../theme/app_theme.dart';

class MobileHeaderTitle extends StatelessWidget {
  const MobileHeaderTitle({
    super.key,
    required this.title,
    required this.leading,
    required this.strings,
    required this.mobileRestyled,
  });

  final String title;
  final Widget leading;
  final AppStrings strings;
  final bool mobileRestyled;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Row(
      children: <Widget>[
        leading,
        SizedBox(width: mobileRestyled ? 12 : 8),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: mobileRestyled
                    ? Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        height: 1.15,
                      )
                    : Theme.of(context).textTheme.titleMedium,
              ),
              if (MediaQuery.textScalerOf(context).scale(18) <= 23) ...[
                SizedBox(height: mobileRestyled ? 2 : 0),
                Text(
                  strings.appName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: palette.secondaryText,
                    fontWeight: mobileRestyled ? FontWeight.w500 : null,
                    height: mobileRestyled ? 1.1 : null,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
