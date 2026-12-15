import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../localization/app_strings.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';

class KeyboardShortcutsDialog extends StatelessWidget {
  const KeyboardShortcutsDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;
    final bool isMac = defaultTargetPlatform == TargetPlatform.macOS;
    final List<({String label, String shortcut})> items =
        <({String label, String shortcut})>[
          (label: strings.shortcutSearch, shortcut: isMac ? '⌘ K' : 'Ctrl K'),
          (label: strings.shortcutNextArticle, shortcut: 'J'),
          (label: strings.shortcutPreviousArticle, shortcut: 'K'),
          (label: strings.shortcutToggleRead, shortcut: 'M'),
          (label: strings.shortcutToggleStar, shortcut: 'S'),
          (label: strings.shortcutToggleReadLater, shortcut: 'B'),
          (label: strings.shortcutToggleFocus, shortcut: 'F'),
          (label: strings.shortcutToggleFullText, shortcut: 'E'),
          (label: strings.shortcutRefresh, shortcut: 'R'),
          (label: strings.shortcutExitFocus, shortcut: 'Esc'),
          (label: strings.shortcutHelp, shortcut: '?'),
        ];

    return Dialog(
      backgroundColor: palette.panelBackground,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppDimens.radiusLg),
        side: BorderSide(color: palette.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      strings.keyboardShortcutsTitle,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).closeButtonTooltip,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: palette.secondaryText,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Divider(height: 1, color: palette.divider),
              const SizedBox(height: 10),
              for (final item in items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          item.label,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: palette.secondaryText,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: palette.panelMutedBackground,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: palette.border),
                        ),
                        child: Text(
                          item.shortcut,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w600,
                            color: palette.secondaryText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
