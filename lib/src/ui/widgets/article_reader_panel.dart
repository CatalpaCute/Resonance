import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../localization/app_strings.dart';
import '../../models/article.dart';
import '../../models/full_text_cache.dart';
import '../../models/reader_settings.dart';
import '../../models/reading_position.dart';
import '../../state/reader_controller.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';
import '../../utils/reader_progress.dart';
import 'desktop_smooth_scroll.dart';
import 'motion.dart';
import 'network_image_box.dart';

class ArticleReaderPanel extends StatelessWidget {
  const ArticleReaderPanel({
    super.key,
    required this.controller,
    required this.compact,
    this.animateEntrance = true,
    this.onBack,
    this.focusMode = false,
    this.onToggleFocusMode,
  });

  final ReaderController controller;
  final bool compact;
  final bool animateEntrance;
  final VoidCallback? onBack;
  final bool focusMode;
  final VoidCallback? onToggleFocusMode;

  @override
  Widget build(BuildContext context) {
    final Article? article = controller.selectedArticle;
    final bool showReadLaterDone = controller.shouldShowReadLaterDoneAction;

    if (!compact) {
      return _DesktopArticleReader(
        controller: controller,
        article: article,
        animateEntrance: animateEntrance,
        onBack: onBack,
        focusMode: focusMode,
        onToggleFocusMode: onToggleFocusMode,
        showReadLaterDone: showReadLaterDone,
        onOpenOriginal: _openOriginal,
      );
    }

    return _MobileArticleReader(
      controller: controller,
      article: article,
      animateEntrance: animateEntrance,
      showReadLaterDone: showReadLaterDone,
      onOpenOriginal: _openOriginal,
    );
  }

  Future<void> _openOriginal(String rawUrl) async {
    final Uri uri = Uri.parse(rawUrl);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

class _MobileArticleReader extends StatefulWidget {
  const _MobileArticleReader({
    required this.controller,
    required this.article,
    required this.animateEntrance,
    required this.showReadLaterDone,
    required this.onOpenOriginal,
  });

  final ReaderController controller;
  final Article? article;
  final bool animateEntrance;
  final bool showReadLaterDone;
  final Future<void> Function(String rawUrl) onOpenOriginal;

  @override
  State<_MobileArticleReader> createState() => _MobileArticleReaderState();
}

class _MobileArticleReaderState extends State<_MobileArticleReader> {
  static const double _bottomBarBaseHeight = 58;

  final ScrollController _scrollController = ScrollController();
  late final _ArticleReadingSessionCoordinator _session =
      _ArticleReadingSessionCoordinator(
    scrollController: _scrollController,
    controller: widget.controller,
    isMounted: () => mounted,
    onSyncProgress: _syncProgress,
  );
  bool _bottomBarVisible = true;
  double _lastScrollOffset = 0;
  ReaderProgressEstimate _progress = const ReaderProgressEstimate(
    currentCharacters: 0,
    totalCharacters: 0,
    percent: 0,
    ratio: 0,
  );

  @override
  void initState() {
    super.initState();
    _progress = _initialProgressFor(widget.article);
    _scrollController.addListener(_syncProgress);
    _session.attachArticle(widget.article);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _syncProgress();
      }
    });
  }

  @override
  void didUpdateWidget(covariant _MobileArticleReader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.article?.id != widget.article?.id) {
      _progress = _initialProgressFor(widget.article);
      _bottomBarVisible = true;
      _lastScrollOffset = 0;
      _session.attachArticle(widget.article);
    } else {
      _session.syncReadBehavior(widget.article);
    }
  }

  @override
  void dispose() {
    _session.dispose();
    _scrollController.removeListener(_syncProgress);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Article? article = widget.article;
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;

    if (article == null) {
      final Widget emptyReader = ColoredBox(
        color: Colors.transparent,
        child: _EmptyReader(compact: true),
      );
      if (!widget.animateEntrance) {
        return emptyReader;
      }
      return MotionEntrance(
        signature: 'mobile-empty-reader',
        offset: const Offset(0.035, 0),
        child: emptyReader,
      );
    }

    final String sourceTitle = widget.controller.sourceTitleForArticle(article);
    final CachedFullText? activeFullText =
        widget.controller.activeFullTextFor(article.id);
    final bool isExtractingFullText =
        widget.controller.isExtractingFullText(article.id);
    final bool hasCachedFullText =
        widget.controller.hasCachedFullText(article.id);
    final String? fullTextError =
        widget.controller.fullTextErrorFor(article.id);
    final int readMinutes = _estimatedReadMinutes(
      article,
      overrideText: activeFullText?.contentText,
    );
    final double bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final double bottomBarHeight = _bottomBarBaseHeight + bottomInset;

    final Widget reader = Stack(
      children: <Widget>[
        Positioned.fill(
          child: NotificationListener<UserScrollNotification>(
            onNotification: (UserScrollNotification _) {
              _session.markUserScrolled();
              return false;
            },
            child: SingleChildScrollView(
              controller: _scrollController,
            padding: EdgeInsets.fromLTRB(
              20,
              22,
              20,
              bottomBarHeight + 28,
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      article.title,
                      style:
                          Theme.of(context).textTheme.headlineSmall?.copyWith(
                                fontSize: 30,
                                height: 1.16,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0,
                              ),
                    ),
                    const SizedBox(height: 14),
                    _ArticleMetaLine(
                      sourceTitle: sourceTitle,
                      iconUrl:
                          widget.controller.sourceIconForArticle(article),
                      author: article.author,
                      publishedAt: article.publishedAt,
                      readingTime: strings.estimatedReadingTime(readMinutes),
                    ),
                    if (activeFullText != null ||
                        fullTextError != null) ...<Widget>[
                      const SizedBox(height: 16),
                      _FullTextStatusStrip(
                        viewingFullText: activeFullText != null,
                        errorMessage: fullTextError,
                        isExtracting: isExtractingFullText,
                        onSwitchToOriginal: () => widget.controller
                            .useOriginalContentForArticle(article.id),
                        onRefresh: () => widget.controller
                            .extractFullTextForArticle(
                          article,
                          forceRefresh: true,
                        ),
                        onDismissError: () => widget.controller
                            .dismissFullTextError(article.id),
                      ),
                    ],
                    const SizedBox(height: 24),
                    _ReaderContent(
                      article: article,
                      compact: true,
                      contentMode:
                          widget.controller.settings.articleContentMode,
                      fontSize: widget.controller.settings.readerFontSize,
                      lineHeight: widget.controller.settings.readerLineHeight,
                      strings: strings,
                      onOpenUrl: widget.onOpenOriginal,
                      overrideHtml: activeFullText?.contentHtml,
                      overrideText: activeFullText?.contentText,
                      onCompleteReadLater: widget.showReadLaterDone
                          ? () => widget.controller
                              .completeReadLaterArticle(article)
                          : null,
                    ),
                    _ArticleAdjacentPager(
                      controller: widget.controller,
                      article: article,
                      compact: true,
                    ),
                  ],
                ),
              ),
            ),
          ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: bottomBarHeight,
          child: IgnorePointer(
            ignoring: !_bottomBarVisible,
            child: AnimatedSlide(
              offset: _bottomBarVisible ? Offset.zero : const Offset(0, 1.15),
              duration: kFluidMotionFastDuration,
              curve: kFluidMotionCurve,
              child: AnimatedOpacity(
                opacity: _bottomBarVisible ? 1 : 0,
                duration: kFluidMotionFastDuration,
                curve: kFluidMotionCurve,
                child: _MobileReaderBottomBar(
                  article: article,
                  progress: _progress,
                  blurEnabled: widget.controller.settings.blurEffectsEnabled,
                  baseColor: palette.shellBackground,
                  bottomInset: bottomInset,
                  viewingFullText: activeFullText != null,
                  hasCachedFullText: hasCachedFullText,
                  isExtractingFullText: isExtractingFullText,
                  onToggleFullText: () =>
                      widget.controller.toggleFullTextForArticle(article),
                  onReadToggle: () => widget.controller.toggleReadState(article),
                  onStarToggle: () => widget.controller.toggleStarred(article),
                  onReadLaterToggle: () =>
                      widget.controller.toggleSavedForLater(article),
                  onTypographyPressed: () => _showReaderTypographySheet(
                    context,
                    widget.controller,
                    compact: true,
                  ),
                  onOpenOriginal: () => widget.onOpenOriginal(article.url),
                ),
              ),
            ),
          ),
        ),
      ],
    );

    if (!widget.animateEntrance) {
      return reader;
    }

    return MotionEntrance(
      signature: 'mobile-${article.id}',
      offset: const Offset(0.035, 0),
      child: reader,
    );
  }

  ReaderProgressEstimate _initialProgressFor(Article? article) {
    final String? overrideText = article == null
        ? null
        : widget.controller.activeFullTextFor(article.id)?.contentText;
    return estimateReaderProgress(
      totalCharacters:
          article == null
              ? 0
              : _readableCharacterCount(overrideText ?? article.readerText),
      scrollOffset: 0,
      maxScrollExtent: 1,
    );
  }

  void _syncProgress() {
    final Article? article = widget.article;
    final String? overrideText = article == null
        ? null
        : widget.controller.activeFullTextFor(article.id)?.contentText;
    final int totalCharacters =
        article == null
            ? 0
            : _readableCharacterCount(overrideText ?? article.readerText);
    final double offset =
        _scrollController.hasClients ? _scrollController.offset : 0;
    final double maxScrollExtent = _scrollController.hasClients
        ? _scrollController.position.maxScrollExtent
        : 1;
    final ReaderProgressEstimate next = estimateReaderProgress(
      totalCharacters: totalCharacters,
      scrollOffset: offset,
      maxScrollExtent: maxScrollExtent,
    );
    _session.onScrollProgress(
      article: article,
      scrollOffset: offset,
      maxScrollExtent: maxScrollExtent,
      progress: next,
    );
    bool nextBottomBarVisible = _bottomBarVisible;
    if (_scrollController.hasClients) {
      final double delta = offset - _lastScrollOffset;
      if (offset <= 24 || (maxScrollExtent - offset) <= 36) {
        nextBottomBarVisible = true;
      } else if (delta > 12) {
        nextBottomBarVisible = false;
      } else if (delta < -12) {
        nextBottomBarVisible = true;
      }
      _lastScrollOffset = offset;
    }
    if ((next != _progress || nextBottomBarVisible != _bottomBarVisible) &&
        mounted) {
      setState(() {
        _progress = next;
        _bottomBarVisible = nextBottomBarVisible;
      });
    }
  }
}

class _DesktopArticleReader extends StatefulWidget {
  const _DesktopArticleReader({
    required this.controller,
    required this.article,
    required this.animateEntrance,
    required this.onBack,
    required this.focusMode,
    required this.onToggleFocusMode,
    required this.showReadLaterDone,
    required this.onOpenOriginal,
  });

  final ReaderController controller;
  final Article? article;
  final bool animateEntrance;
  final VoidCallback? onBack;
  final bool focusMode;
  final VoidCallback? onToggleFocusMode;
  final bool showReadLaterDone;
  final Future<void> Function(String rawUrl) onOpenOriginal;

  @override
  State<_DesktopArticleReader> createState() => _DesktopArticleReaderState();
}

class _DesktopArticleReaderState extends State<_DesktopArticleReader> {
  static const double _toolbarHeight = 76;

  final ScrollController _scrollController = ScrollController();
  late final _ArticleReadingSessionCoordinator _session =
      _ArticleReadingSessionCoordinator(
    scrollController: _scrollController,
    controller: widget.controller,
    isMounted: () => mounted,
    onSyncProgress: _syncProgress,
  );
  final ValueNotifier<String?> _hoveredLinkUrl = ValueNotifier<String?>(null);
  ReaderProgressEstimate _progress = const ReaderProgressEstimate(
    currentCharacters: 0,
    totalCharacters: 0,
    percent: 0,
    ratio: 0,
  );

  @override
  void initState() {
    super.initState();
    _progress = _initialProgressFor(widget.article);
    _scrollController.addListener(_syncProgress);
    _session.attachArticle(widget.article);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _syncProgress();
      }
    });
  }

  @override
  void didUpdateWidget(covariant _DesktopArticleReader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.article?.id != widget.article?.id) {
      _progress = _initialProgressFor(widget.article);
      _hoveredLinkUrl.value = null;
      _session.attachArticle(widget.article);
    } else {
      _session.syncReadBehavior(widget.article);
    }
  }

  @override
  void dispose() {
    _session.dispose();
    _scrollController.removeListener(_syncProgress);
    _scrollController.dispose();
    _hoveredLinkUrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Article? article = widget.article;
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;

    if (article == null) {
      final Widget emptyReader = ColoredBox(
        color: Colors.transparent,
        child: _EmptyReader(compact: false),
      );
      if (!widget.animateEntrance) {
        return emptyReader;
      }
      return MotionEntrance(
        signature: 'desktop-empty-reader',
        offset: const Offset(0.026, 0),
        child: emptyReader,
      );
    }

    final String sourceTitle = widget.controller.sourceTitleForArticle(article);
    final CachedFullText? activeFullText =
        widget.controller.activeFullTextFor(article.id);
    final bool isExtractingFullText =
        widget.controller.isExtractingFullText(article.id);
    final bool hasCachedFullText =
        widget.controller.hasCachedFullText(article.id);
    final String? fullTextError =
        widget.controller.fullTextErrorFor(article.id);
    final int readMinutes = _estimatedReadMinutes(
      article,
      overrideText: activeFullText?.contentText,
    );
    final Color toolbarBaseColor =
        widget.controller.settings.desktopContentSurfaceMode ==
                DesktopContentSurfaceMode.flat
            ? palette.chromeBackground
            : palette.canvasBackground;

    final Widget reader = Stack(
      children: <Widget>[
        Positioned.fill(
          child: RawScrollbar(
            controller: _scrollController,
            padding: const EdgeInsets.only(top: _toolbarHeight),
            radius: const Radius.circular(999),
            thumbColor: palette.secondaryText.withValues(alpha: 0.32),
            child: DesktopSmoothScroll(
              controller: _scrollController,
              keyboardScrollId: 'article-reader',
              keyboardScrollOrder: 2,
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context)
                    .copyWith(scrollbars: false),
                child: NotificationListener<UserScrollNotification>(
                  onNotification: (UserScrollNotification _) {
                    _session.markUserScrolled();
                    return false;
                  },
                  child: SingleChildScrollView(
                    physics: DesktopSmoothScroll.physics,
                    controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(
                    34,
                    _toolbarHeight + 36,
                    34,
                    42,
                  ),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: widget
                            .controller.settings.readerContentWidth.maxWidth,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            article.title,
                            style: Theme.of(context)
                                .textTheme
                                .headlineMedium
                                ?.copyWith(
                                  fontSize: 34,
                                  height: 1.18,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0,
                                ),
                          ),
                          const SizedBox(height: 16),
                          _ArticleMetaLine(
                            sourceTitle: sourceTitle,
                            iconUrl: widget.controller
                                .sourceIconForArticle(article),
                            author: article.author,
                            publishedAt: article.publishedAt,
                            readingTime:
                                strings.estimatedReadingTime(readMinutes),
                          ),
                          if (activeFullText != null ||
                              fullTextError != null) ...<Widget>[
                            const SizedBox(height: 18),
                            _FullTextStatusStrip(
                              viewingFullText: activeFullText != null,
                              errorMessage: fullTextError,
                              isExtracting: isExtractingFullText,
                              onSwitchToOriginal: () => widget.controller
                                  .useOriginalContentForArticle(article.id),
                              onRefresh: () => widget.controller
                                  .extractFullTextForArticle(
                                article,
                                forceRefresh: true,
                              ),
                              onDismissError: () => widget.controller
                                  .dismissFullTextError(article.id),
                            ),
                          ],
                          const SizedBox(height: 26),
                          _ReaderContent(
                            article: article,
                            compact: false,
                            contentMode:
                                widget.controller.settings.articleContentMode,
                            fontSize:
                                widget.controller.settings.readerFontSize,
                            lineHeight:
                                widget.controller.settings.readerLineHeight,
                            strings: strings,
                            onOpenUrl: widget.onOpenOriginal,
                            overrideHtml: activeFullText?.contentHtml,
                            overrideText: activeFullText?.contentText,
                            onHoverUrl: (String? url) {
                              if (_hoveredLinkUrl.value != url) {
                                _hoveredLinkUrl.value = url;
                              }
                            },
                            onCompleteReadLater: widget.showReadLaterDone
                                ? () => widget.controller
                                    .completeReadLaterArticle(article)
                                : null,
                          ),
                          _ArticleAdjacentPager(
                            controller: widget.controller,
                            article: article,
                            compact: false,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: _toolbarHeight,
          child: _DesktopReaderToolbar(
            article: article,
            sourceTitle: sourceTitle,
            progress: _progress,
            blurEnabled: widget.controller.settings.blurEffectsEnabled,
            baseColor: toolbarBaseColor,
            onBack: widget.onBack,
            focusMode: widget.focusMode,
            onToggleFocusMode: widget.onToggleFocusMode,
            viewingFullText: activeFullText != null,
            hasCachedFullText: hasCachedFullText,
            isExtractingFullText: isExtractingFullText,
            onToggleFullText: () =>
                widget.controller.toggleFullTextForArticle(article),
            onReadToggle: () => widget.controller.toggleReadState(article),
            onStarToggle: () => widget.controller.toggleStarred(article),
            onReadLaterToggle: () =>
                widget.controller.toggleSavedForLater(article),
            onTypographyPressed: () => _showReaderTypographySheet(
              context,
              widget.controller,
              compact: false,
            ),
            onOpenOriginal: () => widget.onOpenOriginal(article.url),
          ),
        ),
        Positioned(
          left: 16,
          bottom: 14,
          child: ValueListenableBuilder<String?>(
            valueListenable: _hoveredLinkUrl,
            builder: (BuildContext context, String? url, Widget? _) {
              return _LinkHoverPreviewPill(url: url);
            },
          ),
        ),
      ],
    );

    if (!widget.animateEntrance) {
      return reader;
    }

    return MotionEntrance(
      signature: 'desktop-${article.id}',
      offset: const Offset(0.026, 0),
      child: reader,
    );
  }

  ReaderProgressEstimate _initialProgressFor(Article? article) {
    final String? overrideText = article == null
        ? null
        : widget.controller.activeFullTextFor(article.id)?.contentText;
    return estimateReaderProgress(
      totalCharacters:
          article == null
              ? 0
              : _readableCharacterCount(overrideText ?? article.readerText),
      scrollOffset: 0,
      maxScrollExtent: 1,
    );
  }

  void _syncProgress() {
    final Article? article = widget.article;
    final String? overrideText = article == null
        ? null
        : widget.controller.activeFullTextFor(article.id)?.contentText;
    final int totalCharacters =
        article == null
            ? 0
            : _readableCharacterCount(overrideText ?? article.readerText);
    final double offset =
        _scrollController.hasClients ? _scrollController.offset : 0;
    final double maxScrollExtent = _scrollController.hasClients
        ? _scrollController.position.maxScrollExtent
        : 1;
    final ReaderProgressEstimate next = estimateReaderProgress(
      totalCharacters: totalCharacters,
      scrollOffset: offset,
      maxScrollExtent: maxScrollExtent,
    );
    _session.onScrollProgress(
      article: article,
      scrollOffset: offset,
      maxScrollExtent: maxScrollExtent,
      progress: next,
    );
    if (next != _progress && mounted) {
      setState(() {
        _progress = next;
      });
    }
  }
}

class _ArticleReadingSessionCoordinator {
  _ArticleReadingSessionCoordinator({
    required this.scrollController,
    required this.controller,
    required this.isMounted,
    required this.onSyncProgress,
  });

  static const Duration _dwellMarkAsReadDuration = Duration(seconds: 5);
  static const Duration _shortArticleReadDuration = Duration(milliseconds: 1500);
  static const Duration _savePositionDebounce = Duration(milliseconds: 450);
  static const Duration _restoreStabilizeDelay = Duration(milliseconds: 280);

  final ScrollController scrollController;
  final ReaderController controller;
  final bool Function() isMounted;
  final VoidCallback onSyncProgress;

  String? _activeArticleId;
  MarkAsReadBehavior? _armedBehavior;
  Timer? _dwellReadTimer;
  Timer? _shortArticleReadTimer;
  Timer? _savePositionTimer;
  Timer? _restoreStabilizeTimer;
  bool _isRestoringPosition = false;
  bool _userScrolledSinceOpen = false;
  String? _pendingSaveArticleId;
  double? _pendingSaveOffset;
  double? _pendingSaveRatio;

  void attachArticle(Article? article) {
    _flushPendingPosition();
    _cancelTimers();
    _activeArticleId = article?.id;
    _armedBehavior = null;
    _userScrolledSinceOpen = false;

    final ArticleReadingPosition? saved = article == null
        ? null
        : controller.readingPositionFor(article.id);
    final bool shouldRestore = saved != null && saved.isMeaningful;
    _isRestoringPosition = shouldRestore;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!isMounted() || _activeArticleId != article?.id) {
        return;
      }
      if (scrollController.hasClients) {
        if (shouldRestore) {
          _jumpToSavedPosition(saved);
        } else {
          scrollController.jumpTo(0);
        }
      }
      onSyncProgress();
      if (shouldRestore) {
        _restoreStabilizeTimer = Timer(_restoreStabilizeDelay, () {
          if (!isMounted() || _activeArticleId != article?.id) {
            return;
          }
          if (!_userScrolledSinceOpen && scrollController.hasClients) {
            _jumpToSavedPosition(saved);
          }
          _isRestoringPosition = false;
          onSyncProgress();
        });
      } else {
        _isRestoringPosition = false;
      }
    });

    syncReadBehavior(article);
  }

  void syncReadBehavior(Article? article) {
    if (article == null || article.isRead) {
      _dwellReadTimer?.cancel();
      _dwellReadTimer = null;
      _shortArticleReadTimer?.cancel();
      _shortArticleReadTimer = null;
      _armedBehavior = null;
      return;
    }
    final MarkAsReadBehavior behavior = controller.settings.markAsReadBehavior;
    if (_armedBehavior == behavior) {
      return;
    }
    _armedBehavior = behavior;
    _dwellReadTimer?.cancel();
    _dwellReadTimer = null;
    _shortArticleReadTimer?.cancel();
    _shortArticleReadTimer = null;

    if (behavior == MarkAsReadBehavior.afterDelay) {
      final String targetId = article.id;
      _dwellReadTimer = Timer(_dwellMarkAsReadDuration, () {
        if (!isMounted() || _activeArticleId != targetId) {
          return;
        }
        if (controller.settings.markAsReadBehavior !=
            MarkAsReadBehavior.afterDelay) {
          return;
        }
        unawaited(controller.markArticleAsRead(article));
      });
    }
  }

  void markUserScrolled() {
    _userScrolledSinceOpen = true;
    _restoreStabilizeTimer?.cancel();
    _restoreStabilizeTimer = null;
    _isRestoringPosition = false;
  }

  void onScrollProgress({
    required Article? article,
    required double scrollOffset,
    required double maxScrollExtent,
    required ReaderProgressEstimate progress,
  }) {
    if (article == null || article.id != _activeArticleId) {
      return;
    }
    if (_isRestoringPosition) {
      return;
    }

    _schedulePositionSave(
      articleId: article.id,
      scrollOffset: scrollOffset,
      progressRatio: progress.ratio,
    );

    if (article.isRead ||
        controller.settings.markAsReadBehavior !=
            MarkAsReadBehavior.onScrollToEnd) {
      return;
    }

    if (maxScrollExtent <= 24) {
      if (_shortArticleReadTimer == null) {
        final String targetId = article.id;
        _shortArticleReadTimer = Timer(_shortArticleReadDuration, () {
          if (!isMounted() || _activeArticleId != targetId) {
            return;
          }
          if (controller.settings.markAsReadBehavior !=
              MarkAsReadBehavior.onScrollToEnd) {
            return;
          }
          unawaited(controller.markArticleAsRead(article));
        });
      }
      return;
    }

    if (progress.ratio >= 0.94 || (maxScrollExtent - scrollOffset) <= 36) {
      _shortArticleReadTimer?.cancel();
      _shortArticleReadTimer = null;
      unawaited(controller.markArticleAsRead(article));
    }
  }

  void dispose() {
    _flushPendingPosition();
    _cancelTimers();
  }

  void _jumpToSavedPosition(ArticleReadingPosition saved) {
    final double maxExtent = scrollController.position.maxScrollExtent;
    if (maxExtent <= 0) {
      return;
    }
    final double target = saved.progressRatio > 0
        ? (saved.progressRatio * maxExtent).clamp(0.0, maxExtent).toDouble()
        : saved.scrollOffset.clamp(0.0, maxExtent).toDouble();
    if ((scrollController.offset - target).abs() > 2) {
      scrollController.jumpTo(target);
    }
  }

  void _schedulePositionSave({
    required String articleId,
    required double scrollOffset,
    required double progressRatio,
  }) {
    _pendingSaveArticleId = articleId;
    _pendingSaveOffset = scrollOffset;
    _pendingSaveRatio = progressRatio;
    _savePositionTimer?.cancel();
    _savePositionTimer = Timer(_savePositionDebounce, _flushPendingPosition);
  }

  void _flushPendingPosition() {
    _savePositionTimer?.cancel();
    _savePositionTimer = null;
    final String? articleId = _pendingSaveArticleId;
    final double? offset = _pendingSaveOffset;
    final double? ratio = _pendingSaveRatio;
    _pendingSaveArticleId = null;
    _pendingSaveOffset = null;
    _pendingSaveRatio = null;
    if (articleId == null || offset == null || ratio == null) {
      return;
    }
    unawaited(
      controller.saveReadingPosition(
        articleId: articleId,
        scrollOffset: offset,
        progressRatio: ratio,
      ),
    );
  }

  void _cancelTimers() {
    _dwellReadTimer?.cancel();
    _dwellReadTimer = null;
    _shortArticleReadTimer?.cancel();
    _shortArticleReadTimer = null;
    _savePositionTimer?.cancel();
    _savePositionTimer = null;
    _restoreStabilizeTimer?.cancel();
    _restoreStabilizeTimer = null;
  }
}

class _DesktopReaderToolbar extends StatelessWidget {
  const _DesktopReaderToolbar({
    required this.article,
    required this.sourceTitle,
    required this.progress,
    required this.blurEnabled,
    required this.baseColor,
    required this.viewingFullText,
    required this.hasCachedFullText,
    required this.isExtractingFullText,
    required this.onToggleFullText,
    required this.onReadToggle,
    required this.onStarToggle,
    required this.onReadLaterToggle,
    required this.onTypographyPressed,
    required this.onOpenOriginal,
    this.onBack,
    this.focusMode = false,
    this.onToggleFocusMode,
  });

  final Article article;
  final String sourceTitle;
  final ReaderProgressEstimate progress;
  final bool blurEnabled;
  final Color baseColor;
  final VoidCallback? onBack;
  final bool focusMode;
  final VoidCallback? onToggleFocusMode;
  final bool viewingFullText;
  final bool hasCachedFullText;
  final bool isExtractingFullText;
  final VoidCallback onToggleFullText;
  final VoidCallback onReadToggle;
  final VoidCallback onStarToggle;
  final VoidCallback onReadLaterToggle;
  final VoidCallback onTypographyPressed;
  final VoidCallback onOpenOriginal;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;
    final Color surfaceColor = baseColor.withValues(
      alpha: blurEnabled ? 0.70 : 1,
    );

    final Widget surface = DecoratedBox(
      decoration: BoxDecoration(
        color: surfaceColor,
        border: Border(
          bottom: BorderSide(
            color: palette.divider.withValues(alpha: blurEnabled ? 0.62 : 1),
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final bool tight = constraints.maxWidth < 620;
            final available = constraints.maxWidth - (onBack == null ? 0 : 44);
            // Allow for Material tap targets and leave room for progress.
            final buttons =
                4 +
                (article.url.trim().isEmpty ? 0 : 1) +
                (onToggleFocusMode == null ? 0 : 1);
            final compactActions =
                available < buttons * 40 + 48 + 112 + 24 + 48;
            const compactControls = 3 * 40 + 34 + 24;
            return Row(
              children: <Widget>[
                if (onBack != null) ...<Widget>[
                  _ReaderToolbarIconButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    onPressed: onBack!,
                  ),
                  const SizedBox(width: 4),
                ],
                SizedBox(
                  width: compactActions
                      ? ((available - compactControls) / 2).clamp(0, 112)
                      : tight
                      ? 112
                      : 170,
                  child: _FadingSingleLineText(
                    sourceTitle,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: palette.secondaryText,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: _ReaderProgressBar(progress: progress)),
                const SizedBox(width: 12),
                _ReaderToolbarIconButton(
                  icon: article.isRead
                      ? Icons.mark_email_unread_outlined
                      : Icons.done_rounded,
                  tooltip: strings.readStateAction(article.isRead),
                  onPressed: onReadToggle,
                ),
                _ReaderToolbarIconButton(
                  icon: article.starred
                      ? Icons.star_rounded
                      : Icons.star_border_rounded,
                  tooltip: strings.starAction(article.starred),
                  active: article.starred,
                  onPressed: onStarToggle,
                ),
                _ReaderToolbarIconButton(
                  icon: article.savedForLater
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  tooltip: strings.readLaterAction(article.savedForLater),
                  active: article.savedForLater,
                  onPressed: onReadLaterToggle,
                ),
                if (compactActions)
                  _CompactReaderMoreButton(
                    showFullTextAction: article.url.trim().isNotEmpty,
                    viewingFullText: viewingFullText,
                    hasCachedFullText: hasCachedFullText,
                    isExtractingFullText: isExtractingFullText,
                    onToggleFullText: onToggleFullText,
                    onTypographyPressed: onTypographyPressed,
                    onOpenOriginal: onOpenOriginal,
                    focusMode: focusMode,
                    onToggleFocusMode: onToggleFocusMode,
                  )
                else ...[
                  if (article.url.trim().isNotEmpty)
                    _ReaderToolbarIconButton(
                      icon: viewingFullText
                          ? Icons.chrome_reader_mode_rounded
                          : Icons.chrome_reader_mode_outlined,
                      tooltip: strings.fullTextActionTooltip(
                        viewingFullText: viewingFullText,
                        cached: hasCachedFullText,
                      ),
                      active: viewingFullText,
                      loading: isExtractingFullText,
                      onPressed: onToggleFullText,
                    ),
                  _ReaderToolbarIconButton(
                    icon: Icons.text_fields_rounded,
                    tooltip: strings.readerTypographyTooltip,
                    onPressed: onTypographyPressed,
                  ),
                  if (onToggleFocusMode != null)
                    _ReaderToolbarIconButton(
                      icon: focusMode
                          ? Icons.close_fullscreen_rounded
                          : Icons.open_in_full_rounded,
                      tooltip: strings.readerFocusModeTooltip(focusMode),
                      active: focusMode,
                      onPressed: onToggleFocusMode!,
                    ),
                  if (!tight)
                    _ReaderToolbarIconButton(
                      icon: Icons.open_in_new_rounded,
                      tooltip: strings.openOriginal,
                      onPressed: onOpenOriginal,
                    )
                  else
                    _ReaderToolbarMoreButton(onOpenOriginal: onOpenOriginal),
                ],
              ],
            );
          },
        ),
      ),
    );

    if (!blurEnabled) {
      return surface;
    }

    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: surface,
      ),
    );
  }
}

class _MobileReaderBottomBar extends StatelessWidget {
  const _MobileReaderBottomBar({
    required this.article,
    required this.progress,
    required this.blurEnabled,
    required this.baseColor,
    required this.bottomInset,
    required this.viewingFullText,
    required this.hasCachedFullText,
    required this.isExtractingFullText,
    required this.onToggleFullText,
    required this.onReadToggle,
    required this.onStarToggle,
    required this.onReadLaterToggle,
    required this.onTypographyPressed,
    required this.onOpenOriginal,
  });

  final Article article;
  final ReaderProgressEstimate progress;
  final bool blurEnabled;
  final Color baseColor;
  final double bottomInset;
  final bool viewingFullText;
  final bool hasCachedFullText;
  final bool isExtractingFullText;
  final VoidCallback onToggleFullText;
  final VoidCallback onReadToggle;
  final VoidCallback onStarToggle;
  final VoidCallback onReadLaterToggle;
  final VoidCallback onTypographyPressed;
  final VoidCallback onOpenOriginal;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;
    final Color surfaceColor = baseColor.withValues(
      alpha: blurEnabled ? 0.78 : 1,
    );

    final Widget surface = DecoratedBox(
      decoration: BoxDecoration(
        color: surfaceColor,
        border: Border(
          top: BorderSide(
            color: palette.divider.withValues(alpha: blurEnabled ? 0.62 : 1),
          ),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, 7, 12, 7 + bottomInset),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final bool tight = constraints.maxWidth < 380;
            return Row(
              children: <Widget>[
                Expanded(
                  child: _ReaderProgressBar(progress: progress),
                ),
                const SizedBox(width: 10),
                _ReaderToolbarIconButton(
                  icon: article.isRead
                      ? Icons.mark_email_unread_outlined
                      : Icons.done_rounded,
                  tooltip: strings.readStateAction(article.isRead),
                  onPressed: onReadToggle,
                ),
                _ReaderToolbarIconButton(
                  icon: article.starred
                      ? Icons.star_rounded
                      : Icons.star_border_rounded,
                  tooltip: strings.starAction(article.starred),
                  active: article.starred,
                  onPressed: onStarToggle,
                ),
                _ReaderToolbarIconButton(
                  icon: article.savedForLater
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  tooltip: strings.readLaterAction(article.savedForLater),
                  active: article.savedForLater,
                  onPressed: onReadLaterToggle,
                ),
                if (article.url.trim().isNotEmpty && !tight)
                  _ReaderToolbarIconButton(
                    icon: viewingFullText
                        ? Icons.chrome_reader_mode_rounded
                        : Icons.chrome_reader_mode_outlined,
                    tooltip: strings.fullTextActionTooltip(
                      viewingFullText: viewingFullText,
                      cached: hasCachedFullText,
                    ),
                    active: viewingFullText,
                    loading: isExtractingFullText,
                    onPressed: onToggleFullText,
                  ),
                if (!tight)
                  _ReaderToolbarIconButton(
                    icon: Icons.text_fields_rounded,
                    tooltip: strings.readerTypographyTooltip,
                    onPressed: onTypographyPressed,
                  ),
                if (!tight)
                  _ReaderToolbarIconButton(
                    icon: Icons.open_in_new_rounded,
                    tooltip: strings.openOriginal,
                    onPressed: onOpenOriginal,
                  )
                else
                  _CompactReaderMoreButton(
                    showFullTextAction: article.url.trim().isNotEmpty,
                    viewingFullText: viewingFullText,
                    hasCachedFullText: hasCachedFullText,
                    isExtractingFullText: isExtractingFullText,
                    onToggleFullText: onToggleFullText,
                    onTypographyPressed: onTypographyPressed,
                    onOpenOriginal: onOpenOriginal,
                  ),
              ],
            );
          },
        ),
      ),
    );

    if (!blurEnabled) {
      return surface;
    }

    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: surface,
      ),
    );
  }
}

class _CompactReaderMoreButton extends StatelessWidget {
  const _CompactReaderMoreButton({
    required this.showFullTextAction,
    required this.viewingFullText,
    required this.hasCachedFullText,
    required this.onToggleFullText,
    required this.onTypographyPressed,
    required this.onOpenOriginal,
    required this.isExtractingFullText,
    this.focusMode = false,
    this.onToggleFocusMode,
  });

  final bool isExtractingFullText;
  final bool focusMode;
  final VoidCallback? onToggleFocusMode;
  final bool showFullTextAction;
  final bool viewingFullText;
  final bool hasCachedFullText;
  final VoidCallback onToggleFullText;
  final VoidCallback onTypographyPressed;
  final VoidCallback onOpenOriginal;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return SizedBox(
      width: 34,
      height: 34,
      child: PopupMenuButton<String>(
        padding: EdgeInsets.zero,
        iconSize: 19,
        tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
        icon: Icon(
          Icons.more_horiz_rounded,
          color: palette.secondaryText,
        ),
        onSelected: (String value) {
          if (value == 'full_text') {
            onToggleFullText();
          } else if (value == 'focus') {
            onToggleFocusMode?.call();
          } else if (value == 'typography') {
            onTypographyPressed();
          } else if (value == 'open_original') {
            onOpenOriginal();
          }
        },
        itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
          if (showFullTextAction)
            PopupMenuItem<String>(
              value: 'full_text',
              enabled: !isExtractingFullText,
              child: Text(
                context.strings.fullTextActionTooltip(
                  viewingFullText: viewingFullText,
                  cached: hasCachedFullText,
                ),
              ),
            ),
          PopupMenuItem<String>(
            value: 'typography',
            child: Text(context.strings.readerTypographyTooltip),
          ),
          if (onToggleFocusMode != null)
            PopupMenuItem<String>(
              value: 'focus',
              child: Text(context.strings.readerFocusModeTooltip(focusMode)),
            ),
          PopupMenuItem<String>(
            value: 'open_original',
            child: Text(context.strings.openOriginal),
          ),
        ],
      ),
    );
  }
}

class _ReaderProgressBar extends StatelessWidget {
  const _ReaderProgressBar({
    required this.progress,
  });

  final ReaderProgressEstimate progress;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final double value = progress.ratio.clamp(0.0, 1.0).toDouble();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '${_formatCount(progress.currentCharacters)} / '
          '${_formatCount(progress.totalCharacters)} (${progress.percent}%)',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: palette.secondaryText,
            fontWeight: FontWeight.w600,
            letterSpacing: 0,
          ),
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(end: value),
            duration: kFluidMotionFastDuration,
            curve: kFluidMotionCurve,
            builder: (BuildContext context, double animatedValue, Widget? _) {
              return LinearProgressIndicator(
                value: animatedValue,
                minHeight: 3,
                backgroundColor: palette.divider,
                valueColor: AlwaysStoppedAnimation<Color>(
                  theme.colorScheme.primary,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ReaderToolbarIconButton extends StatelessWidget {
  const _ReaderToolbarIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
    this.loading = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool active;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final ThemeData theme = Theme.of(context);

    return AnimatedContainer(
      duration: kFluidMotionFastDuration,
      curve: kFluidMotionCurve,
      decoration: BoxDecoration(
        color: active
            ? palette.primarySoft.withValues(alpha: 0.72)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: IconButton(
        visualDensity: VisualDensity.compact,
        splashRadius: 18,
        constraints: const BoxConstraints.tightFor(width: 34, height: 34),
        tooltip: tooltip,
        color: active ? theme.colorScheme.primary : palette.secondaryText,
        icon: loading
            ? SizedBox(
                width: 15,
                height: 15,
                child: CircularProgressIndicator(
                  strokeWidth: 1.9,
                  color: theme.colorScheme.primary,
                ),
              )
            : AnimatedSwitcher(
                duration: kFluidMotionFastDuration,
                switchInCurve: kFluidMotionCurve,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (Widget child, Animation<double> animation) {
                  return FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(
                      scale: Tween<double>(begin: 0.78, end: 1.0)
                          .animate(animation),
                      child: child,
                    ),
                  );
                },
                child: Icon(
                  icon,
                  key: ValueKey<String>('${icon.codePoint}-$active'),
                  size: 19,
                ),
              ),
        onPressed: loading
            ? null
            : () {
                HapticFeedback.selectionClick();
                onPressed();
              },
      ),
    );
  }
}

class _ReaderToolbarMoreButton extends StatelessWidget {
  const _ReaderToolbarMoreButton({
    required this.onOpenOriginal,
  });

  final VoidCallback onOpenOriginal;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return PopupMenuButton<String>(
      tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
      icon: Icon(
        Icons.more_horiz_rounded,
        color: palette.secondaryText,
      ),
      onSelected: (String value) {
        if (value == 'open_original') {
          onOpenOriginal();
        }
      },
      itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'open_original',
          child: Text(context.strings.openOriginal),
        ),
      ],
    );
  }
}

class _FadingSingleLineText extends StatelessWidget {
  const _FadingSingleLineText(
    this.text, {
    required this.style,
  });

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (Rect bounds) {
        return const LinearGradient(
          colors: <Color>[
            Colors.black,
            Colors.black,
            Colors.transparent,
          ],
          stops: <double>[0, 0.78, 1],
        ).createShader(bounds);
      },
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.clip,
        softWrap: false,
        style: style,
      ),
    );
  }
}

class _ArticleMetaLine extends StatelessWidget {
  const _ArticleMetaLine({
    required this.sourceTitle,
    required this.iconUrl,
    required this.author,
    required this.publishedAt,
    required this.readingTime,
  });

  final String sourceTitle;
  final String? iconUrl;
  final String? author;
  final DateTime publishedAt;
  final String readingTime;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        _SourceAvatar(iconUrl: iconUrl),
        Text(
          sourceTitle,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: palette.secondaryText,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (author != null && author!.trim().isNotEmpty)
          _InlineMeta(
            icon: Icons.person_outline_rounded,
            label: author!.trim(),
          ),
        _InlineMeta(
          icon: Icons.event_rounded,
          label: _formatDateTime(publishedAt),
        ),
        _InlineMeta(
          icon: Icons.schedule_rounded,
          label: readingTime,
        ),
      ],
    );
  }
}

class _SourceAvatar extends StatelessWidget {
  const _SourceAvatar({
    required this.iconUrl,
  });

  final String? iconUrl;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: palette.primarySoft,
        borderRadius: BorderRadius.circular(999),
      ),
      clipBehavior: Clip.antiAlias,
      child: NetworkImageBox(
        url: iconUrl,
        placeholderIcon: iconUrl == null
            ? Icons.rss_feed_rounded
            : Icons.public_rounded,
        iconColor: Theme.of(context).colorScheme.primary,
        iconSize: 14,
        decodeWidth: 24,
      ),
    );
  }
}

class _InlineMeta extends StatelessWidget {
  const _InlineMeta({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 15, color: palette.tertiaryText),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: palette.secondaryText,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

class _ReaderContent extends StatelessWidget {
  const _ReaderContent({
    required this.article,
    required this.compact,
    required this.contentMode,
    required this.fontSize,
    required this.lineHeight,
    required this.strings,
    required this.onOpenUrl,
    this.overrideHtml,
    this.overrideText,
    this.onHoverUrl,
    this.onCompleteReadLater,
  });

  final Article article;
  final bool compact;
  final ArticleContentMode contentMode;
  final ReaderFontSize fontSize;
  final ReaderLineHeight lineHeight;
  final AppStrings strings;
  final Future<void> Function(String url) onOpenUrl;
  final String? overrideHtml;
  final String? overrideText;
  final ValueChanged<String?>? onHoverUrl;
  final Future<void> Function()? onCompleteReadLater;

  @override
  Widget build(BuildContext context) {
    final String readerHtml = (overrideHtml ?? article.readerHtml).trim();
    final String readerText = (overrideText ?? article.readerText).trim();
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final bool useTextOnly = contentMode == ArticleContentMode.textOnly;
    final String linkColor = _cssColor(palette.linkText);
    final String codeBgColor = _cssColor(palette.panelMutedBackground);
    final String tableBorderColor = _cssColor(palette.border);
    // 基准字号按平台给定，再乘以用户选择的缩放系数；行距直接取用户设置。
    final double baseFontSize =
        compact ? (Theme.of(context).textTheme.bodyLarge?.fontSize ?? 16) : 18;
    final double scaledFontSize = baseFontSize * fontSize.scale;
    final TextStyle? readerStyle =
        Theme.of(context).textTheme.bodyLarge?.copyWith(
              fontSize: scaledFontSize,
              height: lineHeight.value,
            );

    if (readerHtml.isEmpty && readerText.isEmpty) {
      return Center(
        child: Text(
          strings.noReadableBody,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: palette.secondaryText,
              ),
        ),
      );
    }

    final Widget body = !useTextOnly && readerHtml.isNotEmpty
        ? HtmlWidget(
            readerHtml,
            textStyle: readerStyle,
            factoryBuilder: () =>
                _ReaderHtmlWidgetFactory(onHoverUrl: onHoverUrl),
            onTapUrl: (String url) async {
              await onOpenUrl(url);
              return true;
            },
            customWidgetBuilder: (element) {
              // 代码块：等宽字体 + 底色 + 横向滚动，长行不再被强制换行打乱缩进。
              if (element.localName == 'pre') {
                final String code = element.text.replaceAll(
                  RegExp(r'\s+$'),
                  '',
                );
                if (code.trim().isEmpty) {
                  return null;
                }
                return _CodeBlock(
                  code: code,
                  fontSize: scaledFontSize * 0.92,
                  compact: compact,
                );
              }
              return null;
            },
            customStylesBuilder: (element) {
              final String tagName = element.localName ?? '';
              if (tagName == 'img') {
                return <String, String>{
                  'display': 'block',
                  'max-width': '100%',
                  'width': 'auto',
                  'height': 'auto',
                  'margin': compact ? '10px 0' : '18px 0',
                  'border-radius': '14px',
                };
              }
              if (tagName == 'figure' || tagName == 'blockquote') {
                return <String, String>{
                  'display': 'block',
                  'max-width': '100%',
                  'margin': compact ? '14px 0' : '18px 0',
                };
              }
              if (tagName == 'p') {
                return <String, String>{
                  'margin': compact ? '0 0 14px 0' : '0 0 18px 0',
                };
              }
              // 标题分级：用 em 单位让字号随用户的正文字号缩放。
              const Map<String, String> headingSizes = <String, String>{
                'h1': '1.6em',
                'h2': '1.45em',
                'h3': '1.3em',
                'h4': '1.15em',
                'h5': '1.05em',
                'h6': '1em',
              };
              if (headingSizes.containsKey(tagName)) {
                return <String, String>{
                  'font-size': headingSizes[tagName]!,
                  'font-weight': '700',
                  'margin': '1.3em 0 0.55em',
                  'line-height': '1.3',
                };
              }
              // 行内代码：底色 + 内边距 + 等宽，与代码块视觉呼应。
              if (tagName == 'code') {
                return <String, String>{
                  'font-family': 'monospace',
                  'background-color': codeBgColor,
                  'padding': '1px 5px',
                  'border-radius': '5px',
                };
              }
              if (tagName == 'table') {
                return <String, String>{
                  'border-collapse': 'collapse',
                  'width': '100%',
                  'margin': compact ? '12px 0' : '18px 0',
                };
              }
              if (tagName == 'th') {
                return <String, String>{
                  'border': '1px solid $tableBorderColor',
                  'padding': '6px 10px',
                  'background-color': codeBgColor,
                  'font-weight': '700',
                  'text-align': 'left',
                };
              }
              if (tagName == 'td') {
                return <String, String>{
                  'border': '1px solid $tableBorderColor',
                  'padding': '6px 10px',
                };
              }
              if (tagName == 'a' &&
                  (element.attributes['href']?.isNotEmpty ?? false)) {
                return <String, String>{
                  'color': linkColor,
                };
              }
              return null;
            },
          )
        : SelectableText(
            readerText,
            style: readerStyle,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        body,
        if (onCompleteReadLater != null) ...<Widget>[
          SizedBox(height: compact ? 18 : 22),
          _ReadLaterDoneButton(
            compact: compact,
            label: strings.readLaterDoneAction,
            onPressed: onCompleteReadLater!,
          ),
        ],
      ],
    );
  }
}

int _readableCharacterCount(String text) {
  return text.replaceAll(RegExp(r'\s+'), '').runes.length;
}

class _CodeBlock extends StatefulWidget {
  const _CodeBlock({
    required this.code,
    required this.fontSize,
    required this.compact,
  });

  final String code;
  final double fontSize;
  final bool compact;

  @override
  State<_CodeBlock> createState() => _CodeBlockState();
}

class _CodeBlockState extends State<_CodeBlock> {
  bool _hovered = false;
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copyCode() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    HapticFeedback.selectionClick();
    _resetTimer?.cancel();
    if (!mounted) {
      return;
    }
    setState(() {
      _copied = true;
    });
    _resetTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) {
        setState(() {
          _copied = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;
    final bool showAction = widget.compact || _hovered || _copied;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Container(
        width: double.infinity,
        margin: EdgeInsets.symmetric(vertical: widget.compact ? 12 : 18),
        decoration: BoxDecoration(
          color: palette.panelMutedBackground,
          borderRadius: BorderRadius.circular(AppDimens.radiusMd),
          border: Border.all(color: palette.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: <Widget>[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(
                AppDimens.spaceLg,
                AppDimens.spaceMd,
                48,
                AppDimens.spaceMd,
              ),
              child: SelectableText(
                widget.code,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: widget.fontSize,
                  height: 1.5,
                  color: palette.secondaryText,
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: AnimatedOpacity(
                opacity: showAction ? 1 : 0.45,
                duration: kFluidMotionFastDuration,
                curve: kFluidMotionCurve,
                child: Tooltip(
                  message: _copied
                      ? strings.copiedCodeLabel
                      : strings.copyCodeTooltip,
                  child: Material(
                    color: palette.panelBackground.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(8),
                    child: InkWell(
                      onTap: _copyCode,
                      borderRadius: BorderRadius.circular(8),
                      child: AnimatedContainer(
                        duration: kFluidMotionFastDuration,
                        curve: kFluidMotionCurve,
                        padding: EdgeInsets.symmetric(
                          horizontal: _copied ? 8 : 6,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _copied
                                ? theme.colorScheme.primary
                                    .withValues(alpha: 0.35)
                                : palette.border,
                          ),
                        ),
                        child: AnimatedSwitcher(
                          duration: kFluidMotionFastDuration,
                          switchInCurve: kFluidMotionCurve,
                          child: _copied
                              ? Row(
                                  key: const ValueKey<String>('copied'),
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(
                                      Icons.check_rounded,
                                      size: 14,
                                      color: theme.colorScheme.primary,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      strings.copiedCodeLabel,
                                      style:
                                          theme.textTheme.labelSmall?.copyWith(
                                        color: theme.colorScheme.primary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                )
                              : Icon(
                                  Icons.content_copy_rounded,
                                  key: const ValueKey<String>('copy'),
                                  size: 14,
                                  color: palette.secondaryText,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

int _estimatedReadMinutes(Article article, {String? overrideText}) {
  final int count = _readableCharacterCount(overrideText ?? article.readerText);
  if (count <= 0) {
    return 1;
  }
  return (count / 500).ceil().clamp(1, 999).toInt();
}

class _FullTextStatusStrip extends StatelessWidget {
  const _FullTextStatusStrip({
    required this.viewingFullText,
    required this.errorMessage,
    required this.isExtracting,
    required this.onSwitchToOriginal,
    required this.onRefresh,
    required this.onDismissError,
  });

  final bool viewingFullText;
  final String? errorMessage;
  final bool isExtracting;
  final VoidCallback onSwitchToOriginal;
  final VoidCallback onRefresh;
  final VoidCallback onDismissError;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;

    if (errorMessage != null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: theme.colorScheme.error.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: theme.colorScheme.error.withValues(alpha: 0.28),
          ),
        ),
        child: Row(
          children: <Widget>[
            Icon(
              Icons.info_outline_rounded,
              size: 16,
              color: theme.colorScheme.error,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                errorMessage!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface,
                  height: 1.35,
                ),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
              onPressed: isExtracting ? null : onRefresh,
              child: Text(strings.fullTextRetry),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              onPressed: onDismissError,
              icon: Icon(Icons.close_rounded, color: palette.secondaryText),
            ),
          ],
        ),
      );
    }

    if (!viewingFullText) {
      return const SizedBox.shrink();
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: palette.panelMutedBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.chrome_reader_mode_rounded,
            size: 15,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              strings.fullTextBannerLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.secondaryText,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            constraints: const BoxConstraints.tightFor(width: 28, height: 28),
            tooltip: strings.fullTextRefreshTooltip,
            onPressed: isExtracting ? null : onRefresh,
            icon: Icon(Icons.refresh_rounded, color: palette.secondaryText),
          ),
          const SizedBox(width: 2),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            ),
            onPressed: onSwitchToOriginal,
            child: Text(strings.fullTextSwitchToOriginal),
          ),
        ],
      ),
    );
  }
}

String _formatCount(int value) {
  final String raw = value.toString();
  final StringBuffer buffer = StringBuffer();
  for (int index = 0; index < raw.length; index += 1) {
    if (index > 0 && (raw.length - index) % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(raw[index]);
  }
  return buffer.toString();
}

String _formatDateTime(DateTime dateTime) {
  final DateTime local = dateTime.toLocal();
  final String year = local.year.toString();
  final String month = local.month.toString().padLeft(2, '0');
  final String day = local.day.toString().padLeft(2, '0');
  final String hour = local.hour.toString().padLeft(2, '0');
  final String minute = local.minute.toString().padLeft(2, '0');
  return '$year-$month-$day $hour:$minute';
}

String _cssColor(Color color) {
  final int value = color.toARGB32() & 0xFFFFFF;
  return '#${value.toRadixString(16).padLeft(6, '0')}';
}

class _ReadLaterDoneButton extends StatelessWidget {
  const _ReadLaterDoneButton({
    required this.compact,
    required this.label,
    required this.onPressed,
  });

  final bool compact;
  final String label;
  final Future<void> Function() onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: () async {
        await onPressed();
      },
      icon: Icon(Icons.done_rounded, size: compact ? 18 : 20),
      label: Text(label),
      style: FilledButton.styleFrom(
        minimumSize: Size.fromHeight(compact ? 48 : 52),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(compact ? 18 : 20),
        ),
        textStyle: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}

class _ReaderHtmlWidgetFactory extends WidgetFactory {
  _ReaderHtmlWidgetFactory({
    this.onHoverUrl,
  });

  final ValueChanged<String?>? onHoverUrl;
  final Expando<String> _recognizerUrls = Expando<String>();

  @override
  GestureRecognizer? buildGestureRecognizer(
    BuildTree tree, {
    GestureTapCallback? onTap,
  }) {
    final GestureRecognizer? recognizer =
        super.buildGestureRecognizer(tree, onTap: onTap);
    if (recognizer != null && onHoverUrl != null) {
      final String? rawHref = tree.element.attributes['href']?.trim();
      final String? resolved =
          rawHref != null && rawHref.isNotEmpty ? (urlFull(rawHref) ?? rawHref) : null;
      if (resolved != null && resolved.isNotEmpty) {
        _recognizerUrls[recognizer] = resolved;
      }
    }
    return recognizer;
  }

  @override
  InlineSpan? buildTextSpan({
    List<InlineSpan>? children,
    GestureRecognizer? recognizer,
    TextStyle? style,
    String? text,
  }) {
    final String? url =
        recognizer != null ? _recognizerUrls[recognizer] : null;
    if (url == null || onHoverUrl == null) {
      return super.buildTextSpan(
        children: children,
        recognizer: recognizer,
        style: style,
        text: text,
      );
    }
    return TextSpan(
      children: children,
      recognizer: recognizer,
      style: style,
      text: text,
      mouseCursor: SystemMouseCursors.click,
      onEnter: (_) => onHoverUrl!(url),
      onExit: (_) => onHoverUrl!(null),
    );
  }

  @override
  Widget? buildGestureDetector(
    BuildTree tree,
    Widget child,
    GestureRecognizer recognizer,
  ) {
    final Widget? built = super.buildGestureDetector(tree, child, recognizer);
    final String? url = _recognizerUrls[recognizer];
    if (built == null || url == null || onHoverUrl == null) {
      return built;
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => onHoverUrl!(url),
      onExit: (_) => onHoverUrl!(null),
      child: built,
    );
  }

  @override
  Widget? buildImage(BuildTree tree, ImageMetadata data) {
    final ImageSource? src =
        data.sources.isNotEmpty ? data.sources.first : null;
    if (src == null) {
      return null;
    }

    Widget? built = buildImageWidget(tree, src);
    final String? title = data.title;
    if (built != null && title != null) {
      built = buildTooltip(tree, built, title);
    }

    return built;
  }

  @override
  Widget? buildImageWidget(BuildTree tree, ImageSource src) {
    final String url = src.url;

    ImageProvider? provider;
    if (url.startsWith('asset:')) {
      provider = imageProviderFromAsset(url);
    } else if (url.startsWith('data:image/')) {
      provider = imageProviderFromDataUri(url);
    } else if (url.startsWith('file:')) {
      provider = imageProviderFromFileUri(url);
    } else {
      provider = imageProviderFromNetwork(url);
    }
    if (provider == null) {
      return null;
    }
    final ImageProvider<Object> resolvedProvider = provider;

    final ImageMetadata? image = src.image;
    final String? semanticLabel = image?.alt ?? image?.title;

    // Design intent: desktop feeds often carry width/height attributes that the
    // HTML renderer treats too literally. Render the image as a full-width
    // block inside the reader and let Flutter derive the height from the real
    // image aspect ratio, which keeps size and rounded corners consistent.
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double maxWidth =
            constraints.maxWidth.isFinite ? constraints.maxWidth : 680;
        // 按渲染宽度降采样解码：正文图常远大于显示尺寸，全分辨率解码既费内存
        // 又易触发缓存驱逐。这里把解码宽度钉在显示宽度（含像素比），其余按比例。
        final int decodeWidth =
            (maxWidth * MediaQuery.devicePixelRatioOf(context))
                .round()
                .clamp(1, 4096);
        final ImageProvider<Object> displayProvider = ResizeImage(
          resolvedProvider,
          width: decodeWidth,
          policy: ResizeImagePolicy.fit,
        );
        return MouseRegion(
          cursor: SystemMouseCursors.zoomIn,
          child: GestureDetector(
            onTap: () => _showArticleImageLightbox(
              context,
              resolvedProvider,
              semanticLabel,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                width: maxWidth,
                child: Image(
                  width: maxWidth,
                  errorBuilder:
                      (BuildContext context, Object error, StackTrace? _) =>
                          onErrorBuilder(context, tree, error, src) ?? widget0,
                  loadingBuilder: (
                    BuildContext context,
                    Widget child,
                    ImageChunkEvent? loadingProgress,
                  ) {
                    if (loadingProgress == null) {
                      return child;
                    }

                    final int? totalBytes = loadingProgress.expectedTotalBytes;
                    final int loadedBytes =
                        loadingProgress.cumulativeBytesLoaded;
                    final double? progress =
                        totalBytes != null && totalBytes > 0
                            ? loadedBytes / totalBytes
                            : null;
                    return onLoadingBuilder(context, tree, progress, src) ??
                        child;
                  },
                  excludeFromSemantics: semanticLabel == null,
                  fit: BoxFit.fitWidth,
                  alignment: Alignment.center,
                  filterQuality: FilterQuality.medium,
                  image: displayProvider,
                  semanticLabel: semanticLabel,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

Future<void> _showReaderTypographySheet(
  BuildContext context,
  ReaderController controller, {
  required bool compact,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (BuildContext sheetContext) {
      return AnimatedBuilder(
        animation: controller,
        builder: (BuildContext context, Widget? _) {
          final ThemeData theme = Theme.of(context);
          final ReaderPalette palette = AppTheme.paletteOf(context);
          final AppStrings strings = context.strings;
          final ReaderSettings settings = controller.settings;

          return SafeArea(
            top: false,
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Container(
                  margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                  decoration: BoxDecoration(
                    color: palette.panelBackground,
                    borderRadius: BorderRadius.circular(AppDimens.radiusLg),
                    border: Border.all(color: palette.border),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: palette.divider,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        strings.readerTypographyTooltip,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 14),
                      _TypographyOptionRow<ReaderFontSize>(
                        label: strings.readerFontSizeTitle,
                        values: ReaderFontSize.values,
                        selected: settings.readerFontSize,
                        labelBuilder: strings.readerFontSizeLabel,
                        onSelected: controller.setReaderFontSize,
                      ),
                      const SizedBox(height: 12),
                      _TypographyOptionRow<ReaderLineHeight>(
                        label: strings.readerLineHeightTitle,
                        values: ReaderLineHeight.values,
                        selected: settings.readerLineHeight,
                        labelBuilder: strings.readerLineHeightLabel,
                        onSelected: controller.setReaderLineHeight,
                      ),
                      if (!compact) ...<Widget>[
                        const SizedBox(height: 12),
                        _TypographyOptionRow<ReaderContentWidth>(
                          label: strings.readerContentWidthTitle,
                          values: ReaderContentWidth.values,
                          selected: settings.readerContentWidth,
                          labelBuilder: strings.readerContentWidthLabel,
                          onSelected: controller.setReaderContentWidth,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

class _TypographyOptionRow<T> extends StatelessWidget {
  const _TypographyOptionRow({
    required this.label,
    required this.values,
    required this.selected,
    required this.labelBuilder,
    required this.onSelected,
  });

  final String label;
  final List<T> values;
  final T selected;
  final String Function(T value) labelBuilder;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: palette.secondaryText,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: values.map((T value) {
            final bool active = value == selected;
            return InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                HapticFeedback.selectionClick();
                onSelected(value);
              },
              child: AnimatedContainer(
                duration: kFluidMotionFastDuration,
                curve: kFluidMotionCurve,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: active ? palette.primarySoft : palette.shellBackground,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: active
                        ? theme.colorScheme.primary.withValues(alpha: 0.45)
                        : palette.border,
                  ),
                ),
                child: Text(
                  labelBuilder(value),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: active
                        ? theme.colorScheme.primary
                        : palette.secondaryText,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            );
          }).toList(growable: false),
        ),
      ],
    );
  }
}

Future<void> _showArticleImageLightbox(
  BuildContext context,
  ImageProvider<Object> imageProvider,
  String? semanticLabel,
) {
  return Navigator.of(context, rootNavigator: true).push<void>(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.88),
      transitionDuration: kFluidMotionFastDuration,
      reverseTransitionDuration: kFluidMotionFastDuration,
      pageBuilder: (
        BuildContext routeContext,
        Animation<double> animation,
        Animation<double> secondaryAnimation,
      ) {
        return _ArticleImageLightbox(
          imageProvider: imageProvider,
          semanticLabel: semanticLabel,
        );
      },
      transitionsBuilder: (
        BuildContext routeContext,
        Animation<double> animation,
        Animation<double> secondaryAnimation,
        Widget child,
      ) {
        final Animation<double> curved = CurvedAnimation(
          parent: animation,
          curve: kFluidMotionCurve,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    ),
  );
}

class _ArticleImageLightbox extends StatelessWidget {
  const _ArticleImageLightbox({
    required this.imageProvider,
    required this.semanticLabel,
  });

  final ImageProvider<Object> imageProvider;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final AppStrings strings = context.strings;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: <Widget>[
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).pop(),
              child: Center(
                child: InteractiveViewer(
                  minScale: 0.8,
                  maxScale: 4.0,
                  child: Image(
                    image: imageProvider,
                    fit: BoxFit.contain,
                    semanticLabel: semanticLabel,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.viewPaddingOf(context).top + 12,
            right: 16,
            child: Material(
              color: Colors.black.withValues(alpha: 0.54),
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: strings.imageViewerCloseTooltip,
                color: Colors.white,
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyReader extends StatelessWidget {
  const _EmptyReader({
    required this.compact,
  });

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppStrings strings = context.strings;

    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              strings.appName,
              style: (compact
                      ? theme.textTheme.headlineMedium
                      : theme.textTheme.displaySmall)
                  ?.copyWith(
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.primary.withValues(alpha: 0.78),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              strings.emptyReaderTitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
          ],
        ),
      ),
    );
  }
}
class _ArticleAdjacentPager extends StatelessWidget {
  const _ArticleAdjacentPager({
    required this.controller,
    required this.article,
    required this.compact,
  });

  final ReaderController controller;
  final Article article;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final List<Article> articles = controller.visibleArticles;
    final int index = articles.indexWhere(
      (Article item) => item.id == article.id,
    );
    if (index < 0) {
      return const SizedBox.shrink();
    }
    final Article? previous = index > 0 ? articles[index - 1] : null;
    final Article? next = index + 1 < articles.length
        ? articles[index + 1]
        : null;
    if (previous == null && next == null) {
      return const SizedBox.shrink();
    }

    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;

    return Padding(
      padding: EdgeInsets.only(top: compact ? 28 : 36),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Divider(height: 1, color: palette.divider),
          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, constraints) {
              final previousCard = previous == null
                  ? null
                  : _AdjacentArticleCard(
                      directionLabel: strings.previousArticle,
                      title: previous.title,
                      alignEnd: false,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        controller.selectArticle(
                          previous,
                          openInReaderRoute: compact,
                        );
                      },
                    );
              final nextCard = next == null
                  ? null
                  : _AdjacentArticleCard(
                      directionLabel: strings.nextArticle,
                      title: next.title,
                      alignEnd: true,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        controller.selectArticle(
                          next,
                          openInReaderRoute: compact,
                        );
                      },
                    );
              if (constraints.maxWidth < 320) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [?previousCard, ?nextCard],
                );
              }
              return Row(
                children: [
                  Expanded(child: previousCard ?? const SizedBox.shrink()),
                  const SizedBox(width: 12),
                  Expanded(child: nextCard ?? const SizedBox.shrink()),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _AdjacentArticleCard extends StatefulWidget {
  const _AdjacentArticleCard({
    required this.directionLabel,
    required this.title,
    required this.alignEnd,
    required this.onTap,
  });

  final String directionLabel;
  final String title;
  final bool alignEnd;
  final VoidCallback onTap;

  @override
  State<_AdjacentArticleCard> createState() => _AdjacentArticleCardState();
}

class _AdjacentArticleCardState extends State<_AdjacentArticleCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(AppDimens.radiusMd),
          child: AnimatedContainer(
            duration: kFluidMotionFastDuration,
            curve: kFluidMotionCurve,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: _hovered
                  ? palette.hover
                  : palette.panelMutedBackground.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(AppDimens.radiusMd),
              border: Border.all(
                color: _hovered
                    ? theme.colorScheme.primary.withValues(alpha: 0.25)
                    : palette.border.withValues(alpha: 0.8),
              ),
            ),
            child: Column(
              crossAxisAlignment: widget.alignEnd
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (!widget.alignEnd) ...<Widget>[
                      Icon(
                        Icons.arrow_back_rounded,
                        size: 13,
                        color: palette.tertiaryText,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                      child: Text(
                        widget.directionLabel,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: palette.tertiaryText,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (widget.alignEnd) ...<Widget>[
                      const SizedBox(width: 4),
                      Icon(
                        Icons.arrow_forward_rounded,
                        size: 13,
                        color: palette.tertiaryText,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: widget.alignEnd ? TextAlign.right : TextAlign.left,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: palette.secondaryText,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LinkHoverPreviewPill extends StatelessWidget {
  const _LinkHoverPreviewPill({
    required this.url,
  });

  final String? url;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final ThemeData theme = Theme.of(context);
    final bool visible = url != null && url!.isNotEmpty;

    return IgnorePointer(
      child: AnimatedSlide(
        offset: visible ? Offset.zero : const Offset(0, 0.35),
        duration: kFluidMotionFastDuration,
        curve: kFluidMotionCurve,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: kFluidMotionFastDuration,
          curve: kFluidMotionCurve,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: palette.panelBackground.withValues(alpha: 0.96),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: palette.border),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: palette.shadow.withValues(alpha: 0.10),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Text(
                url ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontFamily: 'monospace',
                  color: palette.secondaryText,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
