import 'package:flutter/material.dart';

import '../../localization/app_strings.dart';
import '../../models/app_route.dart';
import '../../models/recommended_feed.dart';
import '../../state/reader_controller.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';
import 'desktop_smooth_scroll.dart';
import 'motion.dart';

class OnboardingWelcomePanel extends StatefulWidget {
  const OnboardingWelcomePanel({
    super.key,
    required this.controller,
    required this.compact,
  });

  final ReaderController controller;
  final bool compact;

  @override
  State<OnboardingWelcomePanel> createState() => _OnboardingWelcomePanelState();
}

class _OnboardingWelcomePanelState extends State<OnboardingWelcomePanel> {
  final TextEditingController _urlController = TextEditingController();

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _submitQuickAdd() async {
    final String rawUrl = _urlController.text.trim();
    if (rawUrl.isEmpty || widget.controller.isBusy) {
      return;
    }
    final bool ok = await widget.controller.quickAddFeedFromOnboarding(
      url: rawUrl,
    );
    if (ok && mounted) {
      _urlController.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;
    final bool compact = widget.compact;

    final Widget content = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: compact ? 640 : 860),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 16 : 36,
            compact ? 20 : 42,
            compact ? 16 : 36,
            compact ? 32 : 48,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: compact ? 38 : 42,
                    height: compact ? 38 : 42,
                    decoration: BoxDecoration(
                      color: palette.primarySoft,
                      borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                      border: Border.all(color: palette.border),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.auto_stories_outlined,
                      size: compact ? 20 : 22,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          strings.onboardingTitle,
                          style: (compact
                                  ? theme.textTheme.headlineSmall
                                  : theme.textTheme.headlineMedium)
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          strings.onboardingSubtitle,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: palette.secondaryText,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: compact ? 20 : 26),
              Container(
                padding: EdgeInsets.all(compact ? 14 : 18),
                decoration: BoxDecoration(
                  color: palette.panelBackground,
                  borderRadius: BorderRadius.circular(AppDimens.radiusLg),
                  border: Border.all(color: palette.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    if (compact) ...<Widget>[
                      TextField(
                        controller: _urlController,
                        keyboardType: TextInputType.url,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _submitQuickAdd(),
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.link_rounded, size: 19),
                          hintText: strings.onboardingQuickAddHint,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: <Widget>[
                          FilledButton.icon(
                            onPressed: widget.controller.isBusy
                                ? null
                                : _submitQuickAdd,
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: Text(strings.onboardingAddWebsiteAction),
                          ),
                          OutlinedButton.icon(
                            onPressed: widget.controller.isBusy
                                ? null
                                : () => widget.controller.setCurrentRoute(
                                      AppRouteId.discoverAddSource,
                                    ),
                            icon: const Icon(
                              Icons.file_upload_outlined,
                              size: 18,
                            ),
                            label: Text(strings.onboardingImportOpmlAction),
                          ),
                        ],
                      ),
                    ] else ...<Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextField(
                              controller: _urlController,
                              keyboardType: TextInputType.url,
                              textInputAction: TextInputAction.done,
                              onSubmitted: (_) => _submitQuickAdd(),
                              decoration: InputDecoration(
                                prefixIcon:
                                    const Icon(Icons.link_rounded, size: 19),
                                hintText: strings.onboardingQuickAddHint,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 15,
                              ),
                            ),
                            onPressed: widget.controller.isBusy
                                ? null
                                : _submitQuickAdd,
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: Text(strings.onboardingAddWebsiteAction),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 15,
                              ),
                            ),
                            onPressed: widget.controller.isBusy
                                ? null
                                : () => widget.controller.setCurrentRoute(
                                      AppRouteId.discoverAddSource,
                                    ),
                            icon: const Icon(
                              Icons.file_upload_outlined,
                              size: 18,
                            ),
                            label: Text(strings.onboardingImportOpmlAction),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(height: compact ? 22 : 28),
              RecommendedFeedsDiscoverySection(
                controller: widget.controller,
                compact: compact,
                navigateToReadingOnSubscribe: true,
              ),
              SizedBox(height: compact ? 18 : 22),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.lock_open_rounded,
                      size: 14,
                      color: palette.tertiaryText,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      strings.onboardingLocalFirstNote,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.tertiaryText,
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    return MotionEntrance(
      signature: compact ? 'onboarding-mobile' : 'onboarding-desktop',
      offset: const Offset(0, 0.02),
      child: compact
          ? SingleChildScrollView(child: content)
          : DesktopSmoothListView(
              keyboardScrollId: 'onboarding-welcome',
              requestKeyboardFocusOnActivate: false,
              children: <Widget>[content],
            ),
    );
  }
}

class RecommendedFeedsDiscoverySection extends StatefulWidget {
  const RecommendedFeedsDiscoverySection({
    super.key,
    required this.controller,
    required this.compact,
    required this.navigateToReadingOnSubscribe,
  });

  final ReaderController controller;
  final bool compact;
  final bool navigateToReadingOnSubscribe;

  @override
  State<RecommendedFeedsDiscoverySection> createState() =>
      _RecommendedFeedsDiscoverySectionState();
}

class _RecommendedFeedsDiscoverySectionState
    extends State<RecommendedFeedsDiscoverySection> {
  RecommendedFeedCategory? _selectedCategory;
  final Set<String> _selectedIds = <String>{};

  void _toggleSelection(RecommendedFeed feed) {
    if (widget.controller.isFeedUrlSubscribed(feed.url)) {
      return;
    }
    setState(() {
      if (!_selectedIds.remove(feed.id)) {
        _selectedIds.add(feed.id);
      }
    });
  }

  Future<void> _subscribeSelected() async {
    if (_selectedIds.isEmpty || widget.controller.isBusy) {
      return;
    }
    final List<RecommendedFeed> picks = kRecommendedFeeds
        .where((RecommendedFeed item) => _selectedIds.contains(item.id))
        .toList(growable: false);
    final int added = await widget.controller.addRecommendedFeeds(
      picks,
      navigateToReading: widget.navigateToReadingOnSubscribe,
    );
    if (added > 0 && mounted) {
      setState(() {
        _selectedIds.removeWhere(
          (String id) => kRecommendedFeeds.any(
            (RecommendedFeed item) =>
                item.id == id &&
                widget.controller.isFeedUrlSubscribed(item.url),
          ),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;
    final Locale locale = Localizations.localeOf(context);
    final List<RecommendedFeed> feeds = recommendedFeedsFor(
      category: _selectedCategory,
      locale: locale,
    );
    final int selectedPendingCount = kRecommendedFeeds
        .where(
          (RecommendedFeed item) =>
              _selectedIds.contains(item.id) &&
              !widget.controller.isFeedUrlSubscribed(item.url),
        )
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    strings.recommendedFeedsTitle,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    strings.recommendedFeedsSubtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.secondaryText,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            if (!widget.compact) ...<Widget>[
              const SizedBox(width: 12),
              FilledButton(
                onPressed:
                    selectedPendingCount == 0 || widget.controller.isBusy
                        ? null
                        : _subscribeSelected,
                child: Text(
                  strings.subscribeSelectedFeedsAction(selectedPendingCount),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            _CategoryChip(
              label: strings.recommendedCategoryAll,
              selected: _selectedCategory == null,
              onTap: () {
                setState(() {
                  _selectedCategory = null;
                });
              },
            ),
            for (final RecommendedFeedCategory category
                in RecommendedFeedCategory.values)
              _CategoryChip(
                label: strings.recommendedCategoryLabel(category),
                selected: _selectedCategory == category,
                onTap: () {
                  setState(() {
                    _selectedCategory = category;
                  });
                },
              ),
          ],
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final bool twoColumns = constraints.maxWidth >= 560;
            final double tileWidth = twoColumns
                ? (constraints.maxWidth - 10) / 2
                : constraints.maxWidth;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: feeds.map((RecommendedFeed feed) {
                final bool subscribed =
                    widget.controller.isFeedUrlSubscribed(feed.url);
                final bool selected = _selectedIds.contains(feed.id);
                return SizedBox(
                  width: tileWidth,
                  child: _RecommendedFeedCard(
                    feed: feed,
                    categoryLabel:
                        strings.recommendedCategoryLabel(feed.category),
                    description: strings.recommendedFeedDescription(feed),
                    subscribed: subscribed,
                    selected: selected,
                    onTap: () => _toggleSelection(feed),
                  ),
                );
              }).toList(growable: false),
            );
          },
        ),
        if (widget.compact) ...<Widget>[
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: selectedPendingCount == 0 || widget.controller.isBusy
                  ? null
                  : _subscribeSelected,
              child: Text(
                strings.subscribeSelectedFeedsAction(selectedPendingCount),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: AnimatedContainer(
          duration: kFluidMotionFastDuration,
          curve: kFluidMotionCurve,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? palette.primarySoft
                : palette.panelMutedBackground,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? theme.colorScheme.primary.withValues(alpha: 0.45)
                  : palette.border,
            ),
          ),
          child: Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: selected
                  ? theme.colorScheme.primary
                  : palette.secondaryText,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _RecommendedFeedCard extends StatelessWidget {
  const _RecommendedFeedCard({
    required this.feed,
    required this.categoryLabel,
    required this.description,
    required this.subscribed,
    required this.selected,
    required this.onTap,
  });

  final RecommendedFeed feed;
  final String categoryLabel;
  final String description;
  final bool subscribed;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;
    final bool highlighted = selected && !subscribed;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        onTap: subscribed ? null : onTap,
        child: AnimatedContainer(
          duration: kFluidMotionFastDuration,
          curve: kFluidMotionCurve,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: highlighted
                ? theme.colorScheme.primary.withValues(alpha: 0.07)
                : palette.panelBackground,
            borderRadius: BorderRadius.circular(AppDimens.radiusMd),
            border: Border.all(
              color: highlighted
                  ? theme.colorScheme.primary.withValues(alpha: 0.55)
                  : palette.border,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            feed.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          categoryLabel,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: palette.tertiaryText,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.secondaryText,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: subscribed
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: palette.panelMutedBackground,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: palette.border),
                        ),
                        child: Text(
                          strings.recommendedFeedSubscribed,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: palette.secondaryText,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      )
                    : Icon(
                        highlighted
                            ? Icons.check_circle_rounded
                            : Icons.add_circle_outline_rounded,
                        size: 20,
                        color: highlighted
                            ? theme.colorScheme.primary
                            : palette.tertiaryText,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
