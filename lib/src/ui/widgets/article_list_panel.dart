import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/app_strings.dart';
import '../../models/app_route.dart';
import '../../models/article.dart';
import '../../models/reader_settings.dart';
import '../../state/reader_controller.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';
import 'desktop_smooth_scroll.dart';
import 'motion.dart';
import 'onboarding_welcome_panel.dart';

class ArticleListPanel extends StatefulWidget {
  const ArticleListPanel({
    super.key,
    required this.controller,
    required this.compact,
    this.animateEntrance = true,
    this.mobileRestyled = false,
    this.topContent,
    this.scrollController,
    this.routeOverride,
    this.articlesOverride,
    this.routeTitleOverride,
  });

  final ReaderController controller;
  final bool compact;
  final bool animateEntrance;
  final bool mobileRestyled;
  final Widget? topContent;
  final ScrollController? scrollController;
  final AppRouteId? routeOverride;
  final List<Article>? articlesOverride;
  final String? routeTitleOverride;

  @override
  State<ArticleListPanel> createState() => _ArticleListPanelState();
}

class _ArticleListPanelState extends State<ArticleListPanel> {
  late final ScrollController _ownedScrollController = ScrollController();
  final GlobalKey _activeItemKey = GlobalKey();
  String? _keyboardSelectedArticleId;

  ScrollController get _effectiveScrollController =>
      widget.scrollController ?? _ownedScrollController;

  @override
  void dispose() {
    _ownedScrollController.dispose();
    super.dispose();
  }

  String? _activeArticleIdForList(List<Article> articles) {
    if (_keyboardSelectedArticleId != null &&
        articles.any(
            (Article article) => article.id == _keyboardSelectedArticleId)) {
      return _keyboardSelectedArticleId;
    }
    if (widget.controller.selectedArticleId != null &&
        articles.any(
          (Article article) =>
              article.id == widget.controller.selectedArticleId,
        )) {
      return widget.controller.selectedArticleId;
    }
    return null;
  }

  KeyEventResult _handleArticleListKeyboard(
    KeyEvent event,
    List<Article> articles,
    bool openInReaderRoute,
  ) {
    final LogicalKeyboardKey key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveKeyboardSelection(articles, -1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveKeyboardSelection(articles, 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      final Article? article = _keyboardSelectedArticle(articles);
      if (article == null) {
        return KeyEventResult.ignored;
      }
      widget.controller.selectArticle(
        article,
        openInReaderRoute: openInReaderRoute,
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Article? _keyboardSelectedArticle(List<Article> articles) {
    final String? activeId = _activeArticleIdForList(articles);
    if (activeId == null && articles.isNotEmpty) {
      return articles[_firstVisibleArticleIndex(articles.length)];
    }
    if (activeId == null) {
      return null;
    }
    for (final Article article in articles) {
      if (article.id == activeId) {
        return article;
      }
    }
    return null;
  }

  void _moveKeyboardSelection(List<Article> articles, int delta) {
    if (articles.isEmpty) {
      return;
    }

    final String? activeId = _activeArticleIdForList(articles);
    int currentIndex = activeId == null
        ? -1
        : articles.indexWhere((Article article) => article.id == activeId);
    if (currentIndex == -1) {
      currentIndex = _firstVisibleArticleIndex(articles.length);
    } else {
      currentIndex += delta;
    }
    final int nextIndex = currentIndex.clamp(0, articles.length - 1).toInt();
    final String nextId = articles[nextIndex].id;
    setState(() {
      _keyboardSelectedArticleId = nextId;
    });
    _ensureArticleVisible(nextIndex);
  }

  int _firstVisibleArticleIndex(int articleCount) {
    if (!_effectiveScrollController.hasClients) {
      return 0;
    }
    final double offset = _effectiveScrollController.offset;
    if (offset <= 0) {
      return 0;
    }
    final bool compact = widget.compact;
    final AppRouteId route = widget.routeOverride ?? widget.controller.currentRoute;
    final bool compactHome = compact && route == AppRouteId.allArticles;
    final bool compactBookmarkRestyled =
        compact && widget.mobileRestyled && route == AppRouteId.bookmarks;
    final bool compactMobileListRoute = compactHome || compactBookmarkRestyled;
    final bool useLayeredCards = compactMobileListRoute || !compact;

    final double itemHeight = useLayeredCards ? 160.0 : 120.0;
    final int estimatedIndex = (offset / itemHeight).floor();
    return estimatedIndex.clamp(0, articleCount - 1);
  }

  bool _canPullToRefresh(AppRouteId route) {
    return route == AppRouteId.allArticles ||
        route == AppRouteId.sourceDetail ||
        route == AppRouteId.sources;
  }

  Future<void> _handlePullToRefresh(ReaderController controller) async {
    final String? sourceId = controller.activeSourceId;
    if (sourceId == null) {
      await controller.refreshAllFeeds();
    } else {
      await controller.refreshSource(sourceId);
    }
  }

  void _ensureArticleVisible(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final BuildContext? context = _activeItemKey.currentContext;
      if (!mounted || context == null) {
        return;
      }
      Scrollable.ensureVisible(
        context,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final ReaderController controller = widget.controller;
    final bool compact = widget.compact;
    final bool mobileRestyled = widget.mobileRestyled;
    final AppRouteId route = widget.routeOverride ?? controller.currentRoute;
    final List<Article> articles =
        widget.articlesOverride ?? controller.visibleArticles;
    final AppStrings strings = context.strings;
    final bool compactHome = compact && route == AppRouteId.allArticles;
    final bool compactBookmarkRestyled =
        compact && mobileRestyled && route == AppRouteId.bookmarks;
    final bool compactMobileListRoute = compactHome || compactBookmarkRestyled;
    final bool mobileHomeRestyled = mobileRestyled && compactMobileListRoute;
    // Design intent: the compact shell header already carries route + brand, so
    // the content area can focus on filters and article cards instead of repeating
    // another large title block.
    final bool showPanelHeader = !compactMobileListRoute;
    final bool useLayeredCards = compactMobileListRoute || !compact;
    final bool useSeparateReaderRoute = compact
        ? controller.settings.mobileWorkspaceMode ==
            MobileWorkspaceMode.singlePane
        : controller.settings.desktopWorkspaceMode ==
            DesktopWorkspaceMode.focusedReader;
    final bool isRefreshing = controller.isBusy ||
        (controller.activeSourceId != null &&
            controller.isFeedRefreshing(controller.activeSourceId!));
    final String? activeArticleId = _activeArticleIdForList(articles);

    final Widget content = Padding(
      padding: EdgeInsets.fromLTRB(
        mobileHomeRestyled
            ? 10
            : (compactMobileListRoute ? 4 : (compact ? 12 : 16)),
        mobileHomeRestyled
            ? 12
            : (compactMobileListRoute ? 4 : (compact ? 12 : 16)),
        mobileHomeRestyled
            ? 10
            : (compactMobileListRoute ? 4 : (compact ? 12 : 16)),
        compactMobileListRoute ? 0 : (compact ? 10 : 14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (showPanelHeader) ...<Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        widget.routeTitleOverride ??
                            controller.currentRouteTitle,
                        style: compact
                            ? Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                )
                            : Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        strings.visibleArticleCount(articles.length),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: AppTheme.paletteOf(context).secondaryText,
                            ),
                      ),
                    ],
                  ),
                ),
                if (route == AppRouteId.allArticles ||
                    route == AppRouteId.sourceDetail ||
                    route == AppRouteId.sources)
                  IconButton(
                    visualDensity: compact
                        ? VisualDensity.compact
                        : VisualDensity.standard,
                    onPressed: () {
                      if (controller.activeSourceId == null) {
                        controller.refreshAllFeeds();
                      } else {
                        controller.refreshSource(controller.activeSourceId!);
                      }
                    },
                    tooltip: strings.refreshCurrentView,
                    icon: Icon(
                      controller.activeSourceId != null &&
                              controller.isFeedRefreshing(
                                controller.activeSourceId!,
                              )
                          ? Icons.sync_rounded
                          : Icons.refresh_rounded,
                    ),
                  ),
              ],
            ),
            SizedBox(height: compact ? 8 : 10),
          ],
          if (widget.topContent != null) ...<Widget>[
            widget.topContent!,
            SizedBox(
              height:
                  mobileHomeRestyled ? 16 : (compactMobileListRoute ? 14 : 10),
            ),
          ],
          AnimatedSize(
            duration: kFluidMotionFastDuration,
            curve: kFluidMotionCurve,
            child: isRefreshing && articles.isNotEmpty
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        minHeight: 2.5,
                        backgroundColor: AppTheme.paletteOf(context).divider,
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          if (articles.isEmpty && isRefreshing)
            Expanded(
              child: _ArticleSkeletonList(
                compact: compact,
                layered: useLayeredCards,
              ),
            )
          else if (articles.isEmpty)
            Expanded(
              child: route == AppRouteId.allArticles &&
                      controller.isFirstLaunchEmptyLibrary
                  ? OnboardingWelcomePanel(
                      controller: controller,
                      compact: compact,
                    )
                  : _EmptyListState(compact: compact),
            )
          else
            Expanded(
              child: RefreshIndicator(
                // 仅移动端、且当前路由可刷新时启用下拉刷新；桌面端有刷新按钮与
                // 自动刷新，notificationPredicate 返回 false 即完全旁路该手势。
                onRefresh: () => _handlePullToRefresh(controller),
                notificationPredicate: (_) =>
                    compact && _canPullToRefresh(route),
                child: DesktopSmoothScroll(
                  controller: _effectiveScrollController,
                  keyboardScrollId: 'article-list',
                  keyboardScrollOrder: 1,
                  onKeyboardEvent: (KeyEvent event) {
                    return _handleArticleListKeyboard(
                      event,
                      articles,
                      useSeparateReaderRoute,
                    );
                  },
                  child: ListView.separated(
                    physics: DesktopSmoothScroll.physics,
                    padding: EdgeInsets.only(
                      bottom: compactMobileListRoute ? 18 : 8,
                    ),
                    key: PageStorageKey<String>(
                      'article-list-${route.storageValue}-${compact ? 'compact' : 'desktop'}',
                    ),
                    controller: _effectiveScrollController,
                    itemCount: articles.length,
                    separatorBuilder: (_, _) {
                      if (useLayeredCards) {
                        return SizedBox(
                            height: compactMobileListRoute ? 14 : 10);
                      }
                      return Divider(
                        height: 1,
                        color: AppTheme.paletteOf(context).divider,
                      );
                    },
                    itemBuilder: (BuildContext context, int index) {
                      final Article article = articles[index];
                      final bool active = activeArticleId == article.id;
                      final Widget tile = _ArticleTile(
                        compact: compact,
                        article: article,
                        active: active,
                        sourceTitle:
                            controller.sourceTitleForArticle(article),
                        density: controller.settings.articleListDensity,
                        mobileEmphasis: compactMobileListRoute,
                        hideBottomActions: mobileHomeRestyled,
                        layered: useLayeredCards,
                        onOpen: () {
                          setState(() {
                            _keyboardSelectedArticleId = article.id;
                          });
                          controller.selectArticle(
                            article,
                            openInReaderRoute: useSeparateReaderRoute,
                          );
                        },
                        onStarToggle: () => _handleStarToggle(
                          context,
                          controller,
                          route,
                          article,
                        ),
                        onSaveToggle: () => _handleSaveToggle(
                          context,
                          controller,
                          route,
                          article,
                        ),
                        onReadToggle: () => _handleReadToggle(
                          context,
                          controller,
                          article,
                        ),
                      );
                      final Widget interactiveTile = compact
                          ? _SwipeableArticleTile(
                              article: article,
                              cardRadius: compactMobileListRoute
                                  ? AppDimens.radiusLg
                                  : 16,
                              onReadToggle: () => _handleReadToggle(
                                context,
                                controller,
                                article,
                              ),
                              onSaveToggle: () => _handleSaveToggle(
                                context,
                                controller,
                                route,
                                article,
                              ),
                              child: tile,
                            )
                          : tile;
                      return KeyedSubtree(
                        key: active
                            ? _activeItemKey
                            : ValueKey<String>(article.id),
                        child: interactiveTile,
                      );
                    },
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (!widget.animateEntrance) {
      return content;
    }

    return MotionEntrance(
      signature: <String>[
        route.storageValue,
        controller.activeSourceId ?? 'all',
        controller.showOnlyUnread ? 'unread' : 'all-read-states',
        controller.bookmarkFilter.name,
        compact ? 'compact' : 'desktop',
        mobileRestyled ? 'mobile-restyled' : 'regular',
      ].join('|'),
      offset: compact ? const Offset(0, 0.018) : const Offset(0.018, 0),
      child: content,
    );
  }

  void _handleReadToggle(
    BuildContext context,
    ReaderController controller,
    Article article,
  ) {
    final bool wasRead = article.isRead;
    controller.toggleReadState(article);
    if (controller.showOnlyUnread && !wasRead) {
      _showUndoSnackBar(
        context,
        message: context.strings.markedAsReadToast,
        onUndo: () => controller.toggleReadState(
          article.copyWith(readState: ArticleReadState.read),
        ),
      );
    }
  }

  void _handleStarToggle(
    BuildContext context,
    ReaderController controller,
    AppRouteId route,
    Article article,
  ) {
    final bool wasStarred = article.starred;
    controller.toggleStarred(article);
    if (route == AppRouteId.bookmarks &&
        controller.bookmarkFilter == BookmarkFilter.starred &&
        wasStarred) {
      _showUndoSnackBar(
        context,
        message: context.strings.removedFromBookmarksToast,
        onUndo: () => controller.toggleStarred(
          article.copyWith(starred: false),
        ),
      );
    }
  }

  void _handleSaveToggle(
    BuildContext context,
    ReaderController controller,
    AppRouteId route,
    Article article,
  ) {
    final bool wasSaved = article.savedForLater;
    controller.toggleSavedForLater(article);
    if (route == AppRouteId.bookmarks &&
        controller.bookmarkFilter == BookmarkFilter.savedForLater &&
        wasSaved) {
      _showUndoSnackBar(
        context,
        message: context.strings.removedFromBookmarksToast,
        onUndo: () => controller.toggleSavedForLater(
          article.copyWith(savedForLater: false),
        ),
      );
    }
  }

  void _showUndoSnackBar(
    BuildContext context, {
    required String message,
    required VoidCallback onUndo,
  }) {
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
          content: Text(message),
          action: SnackBarAction(
            label: context.strings.undoAction,
            onPressed: onUndo,
          ),
        ),
      );
  }
}

class _ArticleTile extends StatelessWidget {
  const _ArticleTile({
    required this.compact,
    required this.article,
    required this.active,
    required this.sourceTitle,
    required this.density,
    required this.mobileEmphasis,
    required this.hideBottomActions,
    required this.layered,
    required this.onOpen,
    required this.onStarToggle,
    required this.onSaveToggle,
    required this.onReadToggle,
  });

  final bool compact;
  final Article article;
  final bool active;
  final String sourceTitle;
  final ArticleListDensity density;
  final bool mobileEmphasis;
  final bool hideBottomActions;
  final bool layered;
  final VoidCallback onOpen;
  final VoidCallback onStarToggle;
  final VoidCallback onSaveToggle;
  final VoidCallback onReadToggle;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;
    final int titleLines = mobileEmphasis ? 3 : 2;
    final int summaryLines =
        mobileEmphasis ? 3 : (density == ArticleListDensity.compact ? 2 : 3);
    final double cardRadius = mobileEmphasis
        ? AppDimens.radiusLg
        : (compact ? 16 : AppDimens.radiusMd);
    final bool showBottomActions = !hideBottomActions;
    final Color cardColor = layered
        ? palette.panelBackground
        : (active ? palette.hover : Colors.transparent);
    final Color borderColor = layered
        ? (active
            ? theme.colorScheme.primary.withValues(alpha: 0.20)
            : palette.border.withValues(alpha: 0.92))
        : Colors.transparent;
    final double borderWidth = layered ? (active ? 1.15 : 1) : 1;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(cardRadius),
        child: AnimatedContainer(
          duration: kFluidMotionFastDuration,
          curve: kFluidMotionCurve,
          padding: EdgeInsets.fromLTRB(
            layered ? (compact ? 14 : 16) : (compact ? 0 : 2),
            layered ? (mobileEmphasis ? 14 : 12) : (compact ? 9 : 12),
            layered ? (compact ? 14 : 16) : 0,
            layered ? (mobileEmphasis ? 12 : 10) : (compact ? 9 : 12),
          ),
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(cardRadius),
            border: Border.all(
              color: borderColor,
              width: borderWidth,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              AnimatedSize(
                duration: kFluidMotionFastDuration,
                curve: kFluidMotionCurve,
                alignment: Alignment.topLeft,
                child: AnimatedOpacity(
                  opacity: layered && active ? 1 : 0,
                  duration: kFluidMotionFastDuration,
                  curve: kFluidMotionCurve,
                  child: layered && active
                      ? Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Container(
                            width: 28,
                            height: 3,
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary
                                  .withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
              LayoutBuilder(
                builder: (context, constraints) => Row(
                  children: <Widget>[
                    Expanded(
                      child: Row(
                        children: <Widget>[
                          _ReadMarker(
                            isRead: article.isRead,
                            color: theme.colorScheme.primary,
                            borderColor: palette.border,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              sourceTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: palette.secondaryText,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth * 0.7,
                      ),
                      child: Text(
                        _formatTime(article.publishedAt),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: palette.tertiaryText,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: mobileEmphasis ? 10 : 8),
              AnimatedDefaultTextStyle(
                duration: kFluidMotionFastDuration,
                curve: kFluidMotionCurve,
                style: ((compact
                        ? theme.textTheme.titleMedium
                        : theme.textTheme.titleSmall) ??
                    const TextStyle())
                    .copyWith(
                  fontSize: mobileEmphasis
                      ? 18.5
                      : compact
                          ? null
                          : 15.5,
                  fontWeight: active
                      ? FontWeight.w700
                      : (article.isRead ? FontWeight.w500 : FontWeight.w600),
                  color: article.isRead
                      ? palette.secondaryText
                      : theme.textTheme.titleMedium?.color,
                  height: mobileEmphasis ? 1.24 : 1.3,
                ),
                child: Text(
                  article.title,
                  maxLines: titleLines,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SizedBox(height: mobileEmphasis ? 8 : 6),
              if (layered &&
                  article.author != null &&
                  article.author!.isNotEmpty) ...<Widget>[
                Text(
                  article.author!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: palette.tertiaryText,
                  ),
                ),
                SizedBox(height: mobileEmphasis ? 6 : 4),
              ],
              Text(
                article.readerText.isEmpty
                    ? strings.noReadableSummary
                    : article.readerText,
                maxLines: summaryLines,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: palette.secondaryText,
                  height: mobileEmphasis ? 1.52 : 1.46,
                ),
              ),
              if (showBottomActions) ...<Widget>[
                SizedBox(height: mobileEmphasis ? 10 : 8),
                Container(
                  height: 1,
                  color: layered
                      ? palette.divider.withValues(alpha: 0.92)
                      : palette.divider,
                ),
                SizedBox(height: mobileEmphasis ? 6 : 4),
                Row(
                  children: <Widget>[
                    if (!layered &&
                        article.author != null &&
                        article.author!.isNotEmpty)
                      Expanded(
                        child: Text(
                          article.author!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: palette.tertiaryText,
                          ),
                        ),
                      )
                    else
                      const Spacer(),
                    _TinyAction(
                      icon: article.starred
                          ? Icons.star_rounded
                          : Icons.star_border_rounded,
                      active: article.starred,
                      compact: compact,
                      tooltip: strings.starAction(article.starred),
                      onTap: onStarToggle,
                    ),
                    _TinyAction(
                      icon: article.savedForLater
                          ? Icons.schedule_rounded
                          : Icons.schedule_outlined,
                      active: article.savedForLater,
                      compact: compact,
                      tooltip: strings.readLaterAction(article.savedForLater),
                      onTap: onSaveToggle,
                    ),
                    _TinyAction(
                      icon: article.isRead
                          ? Icons.mark_email_unread_outlined
                          : Icons.done_rounded,
                      active: article.isRead,
                      compact: compact,
                      tooltip: strings.readStateAction(article.isRead),
                      onTap: onReadToggle,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _formatTime(DateTime dateTime) {
    final DateTime local = dateTime.toLocal();
    final String month = local.month.toString().padLeft(2, '0');
    final String day = local.day.toString().padLeft(2, '0');
    final String hour = local.hour.toString().padLeft(2, '0');
    final String minute = local.minute.toString().padLeft(2, '0');
    return '$month-$day $hour:$minute';
  }
}

class _ReadMarker extends StatelessWidget {
  const _ReadMarker({
    required this.isRead,
    required this.color,
    required this.borderColor,
  });

  final bool isRead;
  final Color color;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: isRead ? 0.88 : 1.0,
      duration: kFluidMotionFastDuration,
      curve: kFluidMotionCurve,
      child: AnimatedContainer(
        duration: kFluidMotionFastDuration,
        curve: kFluidMotionCurve,
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: isRead ? Colors.transparent : color,
          border: Border.all(
            color: isRead ? borderColor : color,
            width: 1,
          ),
        ),
      ),
    );
  }
}

class _SwipeableArticleTile extends StatelessWidget {
  const _SwipeableArticleTile({
    required this.article,
    required this.cardRadius,
    required this.onReadToggle,
    required this.onSaveToggle,
    required this.child,
  });

  final Article article;
  final double cardRadius;
  final VoidCallback onReadToggle;
  final VoidCallback onSaveToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return ClipRRect(
      borderRadius: BorderRadius.circular(cardRadius),
      child: Dismissible(
        key: ValueKey<String>('swipe-${article.id}'),
        movementDuration: kFluidMotionFastDuration,
        resizeDuration: kFluidMotionFastDuration,
        confirmDismiss: (DismissDirection direction) async {
          HapticFeedback.lightImpact();
          if (direction == DismissDirection.startToEnd) {
            onReadToggle();
          } else if (direction == DismissDirection.endToStart) {
            onSaveToggle();
          }
          return false;
        },
        background: Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: palette.primarySoft,
            borderRadius: BorderRadius.circular(cardRadius),
          ),
          child: Icon(
            article.isRead
                ? Icons.mark_email_unread_outlined
                : Icons.done_rounded,
            color: theme.colorScheme.primary,
            size: 22,
          ),
        ),
        secondaryBackground: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: palette.primarySoft,
            borderRadius: BorderRadius.circular(cardRadius),
          ),
          child: Icon(
            article.savedForLater
                ? Icons.bookmark_remove_rounded
                : Icons.bookmark_add_rounded,
            color: theme.colorScheme.primary,
            size: 22,
          ),
        ),
        child: child,
      ),
    );
  }
}

class _ArticleSkeletonList extends StatefulWidget {
  const _ArticleSkeletonList({
    required this.compact,
    required this.layered,
  });

  final bool compact;
  final bool layered;

  @override
  State<_ArticleSkeletonList> createState() => _ArticleSkeletonListState();
}

class _ArticleSkeletonListState extends State<_ArticleSkeletonList>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final bool disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return AnimatedBuilder(
      animation: _pulseController,
      builder: (BuildContext context, Widget? _) {
        final double opacity =
            disableAnimations ? 0.5 : (0.32 + _pulseController.value * 0.32);
        final Color barColor = palette.divider.withValues(alpha: opacity);

        return ListView.separated(
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 5,
          separatorBuilder: (_, _) => SizedBox(height: widget.layered ? 12 : 8),
          itemBuilder: (BuildContext context, int index) {
            return Container(
              padding: EdgeInsets.all(widget.compact ? 14 : 16),
              decoration: BoxDecoration(
                color: widget.layered
                    ? palette.panelBackground
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(
                  widget.compact ? AppDimens.radiusLg : AppDimens.radiusMd,
                ),
                border: widget.layered
                    ? Border.all(color: palette.border.withValues(alpha: 0.7))
                    : null,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: barColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        width: 96,
                        height: 10,
                        decoration: BoxDecoration(
                          color: barColor,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    height: 14,
                    decoration: BoxDecoration(
                      color: barColor,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: 210,
                    height: 14,
                    decoration: BoxDecoration(
                      color: barColor,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    height: 10,
                    decoration: BoxDecoration(
                      color: barColor,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _TinyAction extends StatefulWidget {
  const _TinyAction({
    required this.icon,
    required this.active,
    required this.compact,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final bool active;
  final bool compact;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_TinyAction> createState() => _TinyActionState();
}

class _TinyActionState extends State<_TinyAction>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: kFluidMotionFastDuration,
  );
  late final Animation<double> _scale = Tween<double>(
    begin: 1,
    end: 1.32,
  ).animate(CurvedAnimation(parent: _controller, curve: kFluidMotionCurve));

  @override
  void didUpdateWidget(covariant _TinyAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 只在切到"激活态"时回弹一次：点亮收藏/已读给出即时反馈，取消时不弹。
    if (widget.active && !oldWidget.active) {
      _controller.forward(from: 0).then((_) {
        if (mounted) {
          _controller.reverse();
        }
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);
    // 移动端把触控区放大到无障碍最小目标，桌面端保持紧凑。
    final double target =
        widget.compact ? AppDimens.minTouchTarget : 28;

    return IconButton(
      visualDensity: VisualDensity.compact,
      splashRadius: target * 0.5,
      constraints: BoxConstraints.tightFor(width: target, height: target),
      onPressed: widget.onTap,
      icon: ScaleTransition(
        scale: _scale,
        child: Icon(widget.icon, size: 16),
      ),
      color: widget.active
          ? Theme.of(context).colorScheme.primary
          : palette.secondaryText,
      tooltip: widget.tooltip,
    );
  }
}

class _EmptyListState extends StatelessWidget {
  const _EmptyListState({
    required this.compact,
  });

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;

    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.menu_book_outlined,
              size: compact ? 34 : 44,
              color: palette.tertiaryText,
            ),
            const SizedBox(height: 10),
            Text(
              strings.emptyArticleListTitle,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              strings.emptyArticleListBody,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: palette.secondaryText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
