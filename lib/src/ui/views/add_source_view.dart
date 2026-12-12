import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

import '../../localization/app_strings.dart';
import '../../models/archived_source.dart';
import '../../models/feed_source.dart';
import '../../models/reader_settings.dart';
import '../../services/subscription_notification_service.dart';
import '../../services/opml_service.dart';
import '../../services/rss_service.dart';
import '../../state/reader_controller.dart';
import '../../theme/app_theme.dart';
import '../widgets/auto_refresh_interval_picker.dart';
import '../widgets/desktop_smooth_scroll.dart';
import '../widgets/feed_editor_dialog.dart';
import '../widgets/glass_card.dart';
import '../widgets/motion.dart';
import '../widgets/network_image_box.dart';
import '../widgets/onboarding_welcome_panel.dart';

class AddSourceView extends StatefulWidget {
  const AddSourceView({
    super.key,
    required this.controller,
  });

  final ReaderController controller;

  @override
  State<AddSourceView> createState() => _AddSourceViewState();
}

class _AddSourceViewState extends State<AddSourceView> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _urlController;
  late final TextEditingController _titleController;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController();
    _titleController = TextEditingController();
  }

  @override
  void dispose() {
    _urlController.dispose();
    _titleController.dispose();
    super.dispose();
  }

  bool _opmlBusy = false;
  bool _discovering = false;

  void _opmlMessage(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _discover() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    setState(() => _discovering = true);
    try {
      final List<FeedDiscoveryCandidate> found =
          await widget.controller.discoverFeeds(_urlController.text);
      if (!mounted) {
        return;
      }
      final AppStrings strings = context.strings;
      if (found.isEmpty) {
        _opmlMessage(strings.noFeedsDiscovered);
        return;
      }
      final FeedDiscoveryCandidate? selected = await showDialog<FeedDiscoveryCandidate>(
        context: context,
        builder: (dialogContext) => SimpleDialog(
          title: Text(strings.discoverFeeds),
          children: found.map((candidate) => SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, candidate),
            child: ListTile(
              title: Text(candidate.title),
              subtitle: Text(candidate.url),
            ),
          )).toList(),
        ),
      );
      if (selected != null && mounted) {
        _urlController.text = selected.url;
        if (_titleController.text.trim().isEmpty && selected.title != selected.url) {
          _titleController.text = selected.title;
        }
      }
    } on Object catch (error) {
      _opmlMessage(error.toString());
    } finally {
      if (mounted) {
        setState(() => _discovering = false);
      }
    }
  }

  Future<void> _importOpml() async {
    setState(() => _opmlBusy = true);
    try {
      final XFile? file = await openFile(acceptedTypeGroups: <XTypeGroup>[
        const XTypeGroup(label: 'OPML', extensions: <String>['opml', 'xml'],
            mimeTypes: <String>['text/xml', 'application/xml', 'text/x-opml'],
            uniformTypeIdentifiers: <String>['public.xml', 'public.data']),
      ]);
      if (file == null || !mounted) {
        return;
      }
      if (await file.length() > OpmlService.maxBytes) {
        throw const FormatException('OPML file exceeds 5 MiB.');
      }
      final Set<String> existing = <String>{};
      for (final FeedSource feed in widget.controller.feeds) {
        try {
          existing.add(OpmlService.normalizeUrl(feed.url));
        } on FormatException {
          existing.add(feed.url);
        }
      }
      final List<OpmlEntry> entries = OpmlService().parse(await file.readAsBytes())
          .where((entry) => !existing.contains(entry.url)).toList();
      if (!mounted) {
        return;
      }
      final AppStrings strings = context.strings;
      if (entries.isEmpty) {
        _opmlMessage(strings.opmlEmpty);
        return;
      }
      final Set<OpmlEntry> selected = entries.toSet();
      final List<OpmlEntry>? confirmed = await showDialog<List<OpmlEntry>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(strings.opmlPreview),
            content: SizedBox(
              width: 520,
              height: 360,
              child: Column(children: <Widget>[
                Row(children: <Widget>[
                  TextButton(onPressed: () => setDialogState(() => selected.addAll(entries)),
                      child: Text(strings.opmlSelectAll)),
                  TextButton(onPressed: () => setDialogState(selected.clear),
                      child: Text(strings.opmlClearSelection)),
                ]),
                Expanded(child: ListView.builder(
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final OpmlEntry entry = entries[index];
                    return CheckboxListTile(
                      value: selected.contains(entry),
                      title: Text(entry.title),
                      subtitle: Text(<String>[...entry.groups, entry.url].join(' / ')),
                      onChanged: (value) => setDialogState(() {
                        if (value == true) {
                          selected.add(entry);
                        } else {
                          selected.remove(entry);
                        }
                      }),
                    );
                  },
                )),
              ]),
            ),
            actions: <Widget>[
              TextButton(onPressed: () => Navigator.pop(dialogContext),
                  child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
              FilledButton(
                onPressed: selected.isEmpty ? null : () => Navigator.pop(
                    dialogContext, entries.where(selected.contains).toList()),
                child: Text('${strings.opmlImport} (${selected.length})'),
              ),
            ],
          ),
        ),
      );
      if (confirmed != null && mounted) {
        final int count = await widget.controller.importOpmlEntries(confirmed);
        _opmlMessage(widget.controller.errorMessage ?? strings.opmlImported(count));
      }
    } on Object catch (error) {
      _opmlMessage(error.toString());
    } finally {
      if (mounted) {
        setState(() => _opmlBusy = false);
      }
    }
  }

  Future<void> _exportOpml() async {
    setState(() => _opmlBusy = true);
    try {
      final String xml = await widget.controller.exportOpml();
      if (!mounted) {
        return;
      }
      final AppStrings strings = context.strings;
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        final bool? saved = await const MethodChannel('resonance/opml')
            .invokeMethod<bool>('export', Uint8List.fromList(utf8.encode(xml)));
        if (saved == true) {
          _opmlMessage(strings.opmlSaved);
        }
      } else if (kIsWeb || defaultTargetPlatform == TargetPlatform.iOS) {
        // file_selector does not expose a save dialog on these targets.
        await Clipboard.setData(ClipboardData(text: xml));
        _opmlMessage(strings.opmlCopied);
      } else {
        final FileSaveLocation? location = await getSaveLocation(
          suggestedName: 'resonance-subscriptions.opml',
        );
        if (location != null) {
          await XFile.fromData(Uint8List.fromList(utf8.encode(xml)), mimeType: 'text/x-opml')
              .saveTo(location.path);
          _opmlMessage(strings.opmlSaved);
        }
      }
    } on Object catch (error) {
      _opmlMessage(error.toString());
    } finally {
      if (mounted) {
        setState(() => _opmlBusy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;
    final bool compact = MediaQuery.sizeOf(context).width < 900;
    final GlassCardSurface surface =
        desktopContentSurface(widget.controller.settings, compact: compact);
    final bool flatDesktop = surface == GlassCardSurface.flat;
    final EdgeInsets pagePadding =
        EdgeInsets.all(flatDesktop ? 16 : (compact ? 14 : 22));
    final EdgeInsets contentPadding =
        EdgeInsets.all(flatDesktop ? 0 : (compact ? 16 : 20));
    final EdgeInsets managementPadding =
        EdgeInsets.all(flatDesktop ? 0 : (compact ? 14 : 16));

    return DesktopSmoothListView(
      keyboardScrollId: 'add-source-page',
      requestKeyboardFocusOnActivate: false,
      padding: pagePadding,
      children: <Widget>[
        GlassCard(
          padding: contentPadding,
          radius: compact ? 16 : 18,
          surface: surface,
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final bool stacked = constraints.maxWidth < 920;
              final Widget formColumn = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    strings.subscriptionManagement,
                    style: compact
                        ? theme.textTheme.headlineSmall
                        : theme.textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    strings.subscriptionManagementIntro,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: palette.secondaryText,
                      height: compact ? 1.45 : 1.55,
                    ),
                  ),
                  SizedBox(height: compact ? 18 : 22),
                  Text(
                    strings.addSourceTitle,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
                    OutlinedButton.icon(
                      onPressed: _opmlBusy || widget.controller.isBusy ? null : _importOpml,
                      icon: const Icon(Icons.file_open_outlined),
                      label: Text(strings.opmlImport),
                    ),
                    OutlinedButton.icon(
                      onPressed: _opmlBusy || widget.controller.isBusy ? null : _exportOpml,
                      icon: const Icon(Icons.file_download_outlined),
                      label: Text(strings.opmlExport),
                    ),
                  ]),
                  const SizedBox(height: 10),
                  Form(
                    key: _formKey,
                    child: Column(
                      children: <Widget>[
                        TextFormField(
                          controller: _urlController,
                          decoration: InputDecoration(
                            labelText: strings.feedUrlLabel,
                            hintText: strings.feedUrlHint,
                          ),
                          validator: (String? value) {
                            if (value == null || value.trim().isEmpty) {
                              return strings.enterFeedAddress;
                            }
                            return null;
                          },
                        ),
                        SizedBox(height: compact ? 12 : 14),
                        TextFormField(
                          controller: _titleController,
                          decoration: InputDecoration(
                            labelText: strings.displayName,
                            hintText: strings.displayNameHint,
                          ),
                        ),
                        SizedBox(height: compact ? 16 : 18),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton.icon(
                            onPressed: _discovering || widget.controller.isBusy ? null : _discover,
                            icon: const Icon(Icons.rss_feed),
                            label: Text(_discovering ? strings.discoveringFeeds : strings.discoverFeeds),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              padding: EdgeInsets.symmetric(
                                horizontal: compact ? 16 : 18,
                                vertical: compact ? 12 : 13,
                              ),
                            ),
                            onPressed: widget.controller.isBusy
                                ? null
                                : () async {
                                    if (!_formKey.currentState!.validate()) {
                                      return;
                                    }
                                    await widget.controller.addFeed(
                                      url: _urlController.text,
                                      title: _titleController.text,
                                    );
                                    if (mounted &&
                                        widget.controller.errorMessage ==
                                            null) {
                                      _urlController.clear();
                                      _titleController.clear();
                                    }
                                  },
                            icon: const Icon(Icons.add_link_rounded),
                            label: Text(strings.addNow),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );

              final Widget managementContent = Padding(
                padding: managementPadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      strings.currentSubscriptions,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      strings.currentSubscriptionsHint,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.secondaryText,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _RefreshPresetPicker(controller: widget.controller),
                    const SizedBox(height: 12),
                    _AutoRefreshSubscriptionsPanel(
                      compact: compact,
                      controller: widget.controller,
                    ),
                    const SizedBox(height: 12),
                    if (widget.controller.feeds.isEmpty)
                      Text(
                        strings.noSubscriptionsYet,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: palette.secondaryText,
                          height: 1.45,
                        ),
                      )
                    else
                      _buildManagedFeedList(compact: compact, strings: strings),
                  ],
                ),
              );
              final Widget managementCard =
                  compact || surface == GlassCardSurface.flat
                      ? managementContent
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            color: palette.panelMutedBackground,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: palette.border),
                          ),
                          child: managementContent,
                        );

              if (stacked) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    formColumn,
                    const SizedBox(height: 18),
                    managementCard,
                  ],
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(flex: 3, child: formColumn),
                  const SizedBox(width: 22),
                  SizedBox(width: 360, child: managementCard),
                ],
              );
            },
          ),
        ),
        SizedBox(height: compact ? 14 : 18),
        GlassCard(
          padding: contentPadding,
          radius: compact ? 16 : 18,
          surface: surface,
          child: RecommendedFeedsDiscoverySection(
            controller: widget.controller,
            compact: compact,
            navigateToReadingOnSubscribe: false,
          ),
        ),
      ],
    );
  }

  Widget _buildManagedFeedList({
    required bool compact,
    required AppStrings strings,
  }) {
    Widget buildItem(BuildContext context, int index) {
      final FeedSource feed = widget.controller.feeds[index];
      final bool autoRefreshEnabled =
          widget.controller.isFeedEffectivelyAutoRefreshEnabled(feed);
      final bool notificationEnabled =
          widget.controller.isFeedEffectivelyNotificationEnabled(feed);
      return _ManagedFeedTile(
        key: ValueKey<String>(feed.id),
        index: index,
        feed: feed,
        compact: compact,
        count: widget.controller.articleCountForSource(feed.id),
        unread: widget.controller.unreadCountForSource(feed.id),
        autoRefreshEnabled: autoRefreshEnabled,
        notificationEnabled: notificationEnabled,
        autoRefreshSummary:
            widget.controller.settings.autoRefreshMode == AutoRefreshMode.allOn
                ? strings.autoRefreshGlobalSummary(
                    widget.controller.settings.globalAutoRefreshIntervalMinutes,
                  )
                : strings.autoRefreshIntervalSummary(
                    feed.autoRefreshIntervalMinutes,
                  ),
        onActionSelected: (String action) async {
          await _handleFeedAction(feed, action);
        },
      );
    }

    Widget proxyDecorator(
      Widget child,
      int index,
      Animation<double> animation,
    ) {
      return Material(
        color: Colors.transparent,
        child: child,
      );
    }

    if (compact) {
      // Mobile should have one continuous page scroll. The reorderable list is
      // shrink-wrapped so source rows sit directly in the page flow instead of
      // creating a second, invisible scroll window.
      return ReorderableListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        itemCount: widget.controller.feeds.length,
        onReorder: (int oldIndex, int newIndex) async {
          await widget.controller.moveFeed(oldIndex, newIndex);
        },
        proxyDecorator: proxyDecorator,
        itemBuilder: buildItem,
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 520),
      child: DesktopSmoothReorderableListViewBuilder(
        keyboardScrollId: 'subscription-list',
        keyboardScrollOrder: 1,
        buildDefaultDragHandles: false,
        itemCount: widget.controller.feeds.length,
        onReorder: (int oldIndex, int newIndex) async {
          await widget.controller.moveFeed(oldIndex, newIndex);
        },
        proxyDecorator: proxyDecorator,
        itemBuilder: buildItem,
      ),
    );
  }

  Future<void> _handleFeedAction(FeedSource feed, String action) async {
    switch (action) {
      case 'refresh':
        await widget.controller.refreshSource(feed.id);
        return;
      case 'edit':
        final FeedEditorResult? result = await showFluidDialog<FeedEditorResult>(
          context: context,
          builder: (BuildContext dialogContext) {
            return FeedEditorDialog(
              dialogTitle: context.strings.editSource,
              confirmText: context.strings.update,
              initialTitle: feed.title,
              initialUrl: feed.url,
              initialAutoRefreshEnabled: feed.autoRefreshEnabled,
              initialNotificationEnabled: feed.notificationEnabled,
              initialAutoRefreshIntervalMinutes:
                  feed.autoRefreshIntervalMinutes,
              lockAutoRefreshControls:
                  widget.controller.settings.autoRefreshMode ==
                      AutoRefreshMode.allOn,
              enableNotificationControls:
                  widget.controller.isFeedNotificationConfigurable(feed),
              autoRefreshLockHint: context.strings.autoRefreshFollowGlobalHint,
              notificationLockHint: '当前这个订阅源没有参与自动更新，所以不会自动提醒。',
            );
          },
        );
        if (result != null) {
          await widget.controller.updateFeed(
            original: feed,
            url: result.url,
            title: result.title,
            autoRefreshEnabled: result.autoRefreshEnabled,
            notificationEnabled: result.notificationEnabled,
            autoRefreshIntervalMinutes: result.autoRefreshIntervalMinutes,
          );
          if (mounted &&
              widget.controller.errorMessage == null &&
              result.notificationEnabled &&
              !feed.notificationEnabled) {
            try {
              await SubscriptionNotificationService.instance
                  .ensureNotificationPermissionRequested();
            } catch (_) {
              // 权限申请失败不应回滚本次保存，后续仍可通过系统设置手动开启通知。
            }
          }
        }
        return;
      case 'delete':
        final ({int totalCount, int bookmarkedCount}) stats =
            widget.controller.articleRemovalStatsForSource(feed.id);
        final FeedRemovalPolicy? policy =
            await showFluidDialog<FeedRemovalPolicy>(
          context: context,
          builder: (BuildContext dialogContext) {
            return _FeedRemovalDialog(
              feedTitle: feed.title,
              totalCount: stats.totalCount,
              bookmarkedCount: stats.bookmarkedCount,
            );
          },
        );
        if (policy != null) {
          await widget.controller.removeFeed(feed.id, policy: policy);
        }
        return;
    }
  }
}

class _FeedRemovalDialog extends StatefulWidget {
  const _FeedRemovalDialog({
    required this.feedTitle,
    required this.totalCount,
    required this.bookmarkedCount,
  });

  final String feedTitle;
  final int totalCount;
  final int bookmarkedCount;

  @override
  State<_FeedRemovalDialog> createState() => _FeedRemovalDialogState();
}

class _FeedRemovalDialogState extends State<_FeedRemovalDialog> {
  FeedRemovalPolicy _selectedPolicy = FeedRemovalPolicy.keepBookmarked;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;
    final bool isDestructive = _selectedPolicy == FeedRemovalPolicy.deleteAll;

    return AlertDialog(
      title: Text(strings.deleteSource),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                strings.deleteSourceOverview(
                  widget.feedTitle,
                  widget.totalCount,
                  widget.bookmarkedCount,
                ),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: palette.secondaryText,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 14),
              _FeedRemovalOptionTile(
                selected: _selectedPolicy == FeedRemovalPolicy.keepBookmarked,
                title: strings.deletePolicyKeepBookmarkedTitle,
                description: strings.deletePolicyKeepBookmarkedDesc(
                  widget.bookmarkedCount,
                ),
                destructive: false,
                onTap: () {
                  setState(() {
                    _selectedPolicy = FeedRemovalPolicy.keepBookmarked;
                  });
                },
              ),
              const SizedBox(height: 8),
              _FeedRemovalOptionTile(
                selected: _selectedPolicy == FeedRemovalPolicy.keepAllArticles,
                title: strings.deletePolicyKeepAllTitle,
                description: strings.deletePolicyKeepAllDesc,
                destructive: false,
                onTap: () {
                  setState(() {
                    _selectedPolicy = FeedRemovalPolicy.keepAllArticles;
                  });
                },
              ),
              const SizedBox(height: 8),
              _FeedRemovalOptionTile(
                selected: _selectedPolicy == FeedRemovalPolicy.deleteAll,
                title: strings.deletePolicyDeleteAllTitle,
                description: strings.deletePolicyDeleteAllDesc,
                destructive: true,
                onTap: () {
                  setState(() {
                    _selectedPolicy = FeedRemovalPolicy.deleteAll;
                  });
                },
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
        FilledButton(
          style: isDestructive
              ? FilledButton.styleFrom(
                  backgroundColor: theme.colorScheme.error,
                  foregroundColor: theme.colorScheme.onError,
                )
              : null,
          onPressed: () => Navigator.of(context).pop(_selectedPolicy),
          child: Text(
            isDestructive
                ? strings.confirmDeleteAll
                : strings.confirmUnsubscribe,
          ),
        ),
      ],
    );
  }
}

class _FeedRemovalOptionTile extends StatelessWidget {
  const _FeedRemovalOptionTile({
    required this.selected,
    required this.title,
    required this.description,
    required this.destructive,
    required this.onTap,
  });

  final bool selected;
  final String title;
  final String description;
  final bool destructive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final Color activeColor =
        destructive ? theme.colorScheme.error : theme.colorScheme.primary;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: AnimatedContainer(
          duration: kFluidMotionFastDuration,
          curve: kFluidMotionCurve,
          padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
          decoration: BoxDecoration(
            color: selected
                ? activeColor.withValues(alpha: 0.08)
                : palette.panelBackground,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? activeColor.withValues(alpha: 0.55)
                  : palette.divider,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  size: 18,
                  color: selected ? activeColor : palette.secondaryText,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: destructive && selected
                            ? theme.colorScheme.error
                            : theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      description,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.secondaryText,
                        height: 1.4,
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

class _RefreshPresetPicker extends StatelessWidget {
  const _RefreshPresetPicker({required this.controller});
  final ReaderController controller;

  @override
  Widget build(BuildContext context) {
    final AppStrings strings = context.strings;
    final ReaderSettings settings = controller.settings;
    final List<({String label, int? minutes})> presets = [
      (label: strings.refreshManualPreset, minutes: null),
      (label: strings.refreshFrequentPreset, minutes: 60),
      (label: strings.refreshBalancedPreset, minutes: 180),
      (label: strings.refreshDailyPreset, minutes: 1440),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(strings.refreshPresets, style: Theme.of(context).textTheme.titleSmall),
        Text(strings.refreshPresetHint, style: Theme.of(context).textTheme.bodySmall),
        Wrap(
          spacing: 6, runSpacing: 4,
          children: presets.map((preset) => ChoiceChip(
            label: Text(preset.label),
            selected: preset.minutes == null
                ? settings.autoRefreshMode == AutoRefreshMode.allOff
                : settings.autoRefreshMode == AutoRefreshMode.allOn &&
                    settings.globalAutoRefreshIntervalMinutes == preset.minutes,
            onSelected: controller.isBusy ? null : (selected) async {
              if (selected) {
                await controller.applyRefreshPreset(preset.minutes);
              }
            },
          )).toList(),
        ),
      ],
    );
  }
}

class _AutoRefreshSubscriptionsPanel extends StatefulWidget {
  const _AutoRefreshSubscriptionsPanel({
    required this.compact,
    required this.controller,
  });

  final bool compact;
  final ReaderController controller;

  @override
  State<_AutoRefreshSubscriptionsPanel> createState() =>
      _AutoRefreshSubscriptionsPanelState();
}

class _AutoRefreshSubscriptionsPanelState
    extends State<_AutoRefreshSubscriptionsPanel> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;
    final bool useMobileWheel = widget.compact &&
        MediaQuery.orientationOf(context) == Orientation.portrait;

    final Widget body = _expanded
        ? Padding(
            padding: EdgeInsets.fromLTRB(
              widget.compact ? 12 : 14,
              0,
              widget.compact ? 12 : 14,
              widget.compact ? 12 : 14,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _AutoRefreshModeSlider(
                  mode: widget.controller.settings.autoRefreshMode,
                  onChanged: (AutoRefreshMode mode) {
                    widget.controller.setAutoRefreshMode(mode);
                  },
                ),
                if (widget.controller.settings.autoRefreshMode ==
                    AutoRefreshMode.allOn) ...<Widget>[
                  const SizedBox(height: 14),
                  Text(
                    strings.autoRefreshGlobalInterval,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    strings.autoRefreshGlobalIntervalHint,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.secondaryText,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 10),
                  AutoRefreshIntervalPicker(
                    selectedMinutes: widget
                        .controller.settings.globalAutoRefreshIntervalMinutes,
                    enabled: true,
                    mobileWheel: useMobileWheel,
                    onChanged: (int minutes) {
                      widget.controller
                          .setGlobalAutoRefreshIntervalMinutes(minutes);
                    },
                  ),
                ],
              ],
            ),
          )
        : const SizedBox.shrink();

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: palette.panelBackground,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.border),
      ),
      child: Material(
        color: Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () {
                setState(() {
                  _expanded = !_expanded;
                });
              },
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: widget.compact ? 12 : 14,
                  vertical: widget.compact ? 12 : 14,
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            strings.autoRefreshSettings,
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            strings.autoRefreshPanelHint,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: palette.secondaryText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    AnimatedRotation(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      turns: _expanded ? 0.5 : 0,
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: palette.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            ClipRect(
              child: AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: body,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ManagedFeedTile extends StatelessWidget {
  const _ManagedFeedTile({
    super.key,
    required this.index,
    required this.feed,
    required this.compact,
    required this.count,
    required this.unread,
    required this.autoRefreshEnabled,
    required this.notificationEnabled,
    required this.autoRefreshSummary,
    required this.onActionSelected,
  });

  final int index;
  final FeedSource feed;
  final bool compact;
  final int count;
  final int unread;
  final bool autoRefreshEnabled;
  final bool notificationEnabled;
  final String autoRefreshSummary;
  final Future<void> Function(String action) onActionSelected;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;

    return Padding(
      key: key,
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        decoration: BoxDecoration(
          color: palette.panelBackground,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: palette.border),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 12,
            vertical: compact ? 10 : 12,
          ),
          child: Row(
            children: <Widget>[
              _FeedAvatar(feed: feed, compact: compact),
              SizedBox(width: compact ? 10 : 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        if (autoRefreshEnabled)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Icon(
                              Icons.schedule_rounded,
                              size: 16,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        if (notificationEnabled)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Icon(
                              Icons.notifications_active_rounded,
                              size: 16,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        Expanded(
                          child: Text(
                            feed.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      strings.sourceStats(count, unread),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.secondaryText,
                      ),
                    ),
                    if (autoRefreshEnabled) ...<Widget>[
                      const SizedBox(height: 3),
                      Text(
                        autoRefreshSummary,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: strings.subscriptionManagement,
                onSelected: (String value) async {
                  await onActionSelected(value);
                },
                itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
                  PopupMenuItem<String>(
                    value: 'refresh',
                    child: Text(context.strings.refresh),
                  ),
                  PopupMenuItem<String>(
                    value: 'edit',
                    child: Text(context.strings.edit),
                  ),
                  PopupMenuItem<String>(
                    value: 'delete',
                    child: Text(context.strings.delete),
                  ),
                ],
              ),
              _FeedDragHandle(
                index: index,
                color: palette.secondaryText,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AutoRefreshModeSlider extends StatelessWidget {
  const _AutoRefreshModeSlider({
    required this.mode,
    required this.onChanged,
  });

  final AutoRefreshMode mode;
  final ValueChanged<AutoRefreshMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        const double horizontalInset = 6;
        final double segmentWidth = (width - horizontalInset * 2) / 3;
        final double thumbWidth =
            (segmentWidth - 8).clamp(74.0, 220.0).toDouble();
        const double thumbHeight = 40;
        final double thumbLeft = horizontalInset +
            mode.index * segmentWidth +
            ((segmentWidth - thumbWidth) / 2);

        AutoRefreshMode modeForDx(double dx) {
          final double clamped = dx.clamp(0, width).toDouble();
          final int index =
              ((clamped - horizontalInset) / segmentWidth).floor().clamp(0, 2);
          return AutoRefreshMode.values[index];
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (TapUpDetails details) {
            onChanged(modeForDx(details.localPosition.dx));
          },
          onHorizontalDragUpdate: (DragUpdateDetails details) {
            onChanged(modeForDx(details.localPosition.dx));
          },
          child: Container(
            height: 52,
            decoration: BoxDecoration(
              color: palette.panelMutedBackground,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: palette.border),
            ),
            child: Stack(
              children: <Widget>[
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  left: thumbLeft,
                  top: 6,
                  child: Container(
                    width: thumbWidth,
                    height: thumbHeight,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
                Row(
                  children: AutoRefreshMode.values.map((AutoRefreshMode value) {
                    final bool selected = value == mode;
                    return Expanded(
                      child: Center(
                        child: Text(
                          strings.autoRefreshModeLabel(value),
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: selected
                                ? theme.colorScheme.onPrimary
                                : theme.textTheme.labelLarge?.color ??
                                    theme.colorScheme.onSurface,
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w600,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _FeedDragHandle extends StatelessWidget {
  const _FeedDragHandle({
    required this.index,
    required this.color,
  });

  final int index;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final Widget icon = Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Icon(
        Icons.drag_indicator_rounded,
        color: color,
      ),
    );

    final bool useImmediateDrag = kIsWeb ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS;

    if (useImmediateDrag) {
      return ReorderableDragStartListener(
        index: index,
        child: icon,
      );
    }

    return ReorderableDelayedDragStartListener(
      index: index,
      child: icon,
    );
  }
}

class _FeedAvatar extends StatelessWidget {
  const _FeedAvatar({
    required this.feed,
    required this.compact,
  });

  final FeedSource feed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Container(
      width: compact ? 34 : 38,
      height: compact ? 34 : 38,
      decoration: BoxDecoration(
        color: palette.panelMutedBackground,
        borderRadius: BorderRadius.circular(10),
      ),
      clipBehavior: Clip.antiAlias,
      child: NetworkImageBox(
        url: feed.iconUrl,
        placeholderIcon: feed.iconUrl == null
            ? Icons.rss_feed_rounded
            : Icons.public_rounded,
        iconColor: Theme.of(context).colorScheme.primary,
        iconSize: 18,
        decodeWidth: compact ? 34 : 38,
      ),
    );
  }
}
