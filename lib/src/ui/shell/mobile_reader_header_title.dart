import 'package:flutter/material.dart';
import '../../localization/app_strings.dart';
import '../../theme/app_theme.dart';
import '../widgets/network_image_box.dart';

class MobileReaderHeaderTitle extends StatelessWidget {
  const MobileReaderHeaderTitle({
    super.key,
    required this.sourceTitle,
    required this.iconUrl,
    required this.title,
    required this.strings,
    required this.mobileRestyled,
  });

  final String sourceTitle;
  final String? iconUrl;
  final String title;
  final AppStrings strings;
  final bool mobileRestyled;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Row(
      children: <Widget>[
        _MobileHeaderSourceAvatar(
          iconUrl: iconUrl,
          mobileRestyled: mobileRestyled,
        ),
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
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontSize: mobileRestyled ? 16 : null,
                  fontWeight: FontWeight.w600,
                  height: 1.15,
                ),
              ),
              if (MediaQuery.textScalerOf(context).scale(18) <= 23) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  '${strings.appName} @ $sourceTitle',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: palette.secondaryText,
                    fontWeight: FontWeight.w500,
                    height: 1.1,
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

class _MobileHeaderSourceAvatar extends StatelessWidget {
  const _MobileHeaderSourceAvatar({
    required this.iconUrl,
    required this.mobileRestyled,
  });

  final String? iconUrl;
  final bool mobileRestyled;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final double size = mobileRestyled ? 32 : 26;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: palette.primarySoft,
        borderRadius: BorderRadius.circular(mobileRestyled ? 12 : 9),
      ),
      clipBehavior: Clip.antiAlias,
      child: NetworkImageBox(
        url: iconUrl,
        placeholderIcon: iconUrl == null
            ? Icons.rss_feed_rounded
            : Icons.public_rounded,
        iconColor: Theme.of(context).colorScheme.primary,
        iconSize: mobileRestyled ? 17 : 15,
        decodeWidth: size,
      ),
    );
  }
}
