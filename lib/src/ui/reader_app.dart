import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:window_manager/window_manager.dart';
import 'dart:ui' show ImageFilter;

import '../localization/app_language.dart';
import '../localization/app_strings.dart';
import '../models/app_route.dart';
import '../models/article.dart';
import '../models/feed_source.dart';
import '../models/reader_settings.dart';
import '../state/reader_controller.dart';
import '../theme/app_theme.dart';
import '../utils/global_search.dart';
import 'desktop/window_actions.dart';
import 'dialogs/keyboard_shortcuts_dialog.dart';
import 'navigation/reader_back_policy.dart';
import 'navigation/reader_navigation_policy.dart';
import 'navigation/reader_shortcuts.dart';
import 'shell/brand_mark.dart';
import 'shell/compact_stat.dart';
import 'shell/header_sidebar_toggle.dart';
import 'shell/mobile_header_title.dart';
import 'shell/mobile_reader_header_title.dart';
import 'shell/phone_navigation_bar.dart';
import 'shell/reader_shell_body.dart';
import 'shell/shell_motion.dart';
import 'views/add_source_view.dart';
import 'views/library_startup_view.dart';
import 'views/settings_view.dart';
import 'widgets/article_reader_panel.dart';
import 'widgets/desktop_smooth_scroll.dart';
import 'widgets/motion.dart';
import 'widgets/navigation_sidebar.dart';
import 'widgets/network_image_box.dart';
import 'workspace/compact_multi_pane_workspace.dart';
import 'workspace/compact_workspace.dart';
import 'workspace/desktop_workspace.dart';
import 'workspace/phone_workspace.dart';
import 'workspace/reader_layout_policy.dart';

bool get _useWindowsWindowChrome =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
bool get _isNativeMobilePlatform => !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform.name == 'ohos');
Color _mobilePageBackgroundOf(BuildContext context) {
  return AppTheme.paletteOf(context).shellBackground;
}

class ReaderApp extends StatefulWidget {
  const ReaderApp({
    super.key,
    required this.controller,
  });

  final ReaderController controller;

  @override
  State<ReaderApp> createState() => _ReaderAppState();
}

class _ReaderAppState extends State<ReaderApp> {
  Brightness? _lastSystemOverlayBrightness;

  ReaderController get controller => widget.controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller.appChanges,
      builder: (BuildContext context, _) {
        return DynamicColorBuilder(
          builder: (
            ColorScheme? lightDynamic,
            ColorScheme? darkDynamic,
          ) {
            final Brightness systemBrightness =
                WidgetsBinding.instance.platformDispatcher.platformBrightness;
            final ThemeData lightTheme = AppTheme.themeFor(
              controller.settings.themeId,
              brightness: Brightness.light,
              materialYouLightColorScheme: lightDynamic,
              materialYouDarkColorScheme: darkDynamic,
            );
            final ThemeData darkTheme = AppTheme.themeFor(
              controller.settings.themeId,
              brightness: Brightness.dark,
              materialYouLightColorScheme: lightDynamic,
              materialYouDarkColorScheme: darkDynamic,
            );
            final ThemeMode themeMode =
                AppTheme.themeModeFor(controller.settings.appearanceMode);
            final Brightness effectiveBrightness = themeMode == ThemeMode.system
                ? systemBrightness
                : themeMode == ThemeMode.dark
                    ? Brightness.dark
                    : Brightness.light;
            final ThemeData activeTheme =
                effectiveBrightness == Brightness.dark ? darkTheme : lightTheme;
            final bool isDark = activeTheme.brightness == Brightness.dark;
            final Brightness overlayBrightness =
                isDark ? Brightness.light : Brightness.dark;

            if (_lastSystemOverlayBrightness != overlayBrightness) {
              _lastSystemOverlayBrightness = overlayBrightness;
              SystemChrome.setSystemUIOverlayStyle(
                SystemUiOverlayStyle(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Colors.transparent,
                  statusBarIconBrightness: overlayBrightness,
                  systemNavigationBarIconBrightness: overlayBrightness,
                  systemNavigationBarContrastEnforced: false,
                ),
              );
            }

            return MaterialApp(
              debugShowCheckedModeBanner: false,
              title: AppBrand.fullName,
              locale: controller.appLocale,
              supportedLocales: supportedAppLocales,
              localeListResolutionCallback: AppStrings.resolveLocaleList,
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: lightTheme,
              darkTheme: darkTheme,
              themeMode: themeMode,
              builder: (BuildContext context, Widget? child) {
                if (_useWindowsWindowChrome && child != null) {
                  return VirtualWindowFrame(child: child);
                }
                return child ?? const SizedBox.shrink();
              },
              home: controller.isReady
                  ? ReaderHome(controller: controller)
                  : LibraryStartupView(controller: controller),
            );
          },
        );
      },
    );
  }
}

class ReaderHome extends StatefulWidget {
  const ReaderHome({
    super.key,
    required this.controller,
  });

  final ReaderController controller;

  @override
  State<ReaderHome> createState() => _ReaderHomeState();
}

class _ReaderHomeState extends State<ReaderHome> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final GlobalKey<SettingsViewState> _settingsKey =
      GlobalKey<SettingsViewState>();
  final FocusNode _searchFocusNode = FocusNode();
  final FocusNode _mobileSearchFocusNode = FocusNode();
  final TextEditingController _mobileSearchController = TextEditingController();
  final ScrollController _compactHomeListController = ScrollController();
  final ScrollController _compactBookmarksListController = ScrollController();
  final ScrollController _mobileSearchResultsController = ScrollController();
  late final PageController _phonePageController;

  bool _compactFilterExpanded = false;
  bool _compactRailCollapsed = true;
  bool _mobileSearchActive = false;
  int _mobileSearchSelectedIndex = -1;
  String _lastMobileSearchQuery = '';
  bool _desktopSettingsOpen = false;
  bool _desktopReaderFocusMode = false;
  String? _settingsSubPageTitle;
  bool _lastCompactLayout = true;
  AppRouteId? _lastObservedRoute;
  String? _lastObservedSourceId;
  bool? _lastObservedUnreadOnly;
  BookmarkFilter? _lastObservedBookmarkFilter;

  ReaderController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _phonePageController = PageController(
      initialPage: phoneNavigationIndexFor(controller.currentRoute),
    );
    _mobileSearchController.addListener(_handleMobileSearchQueryChanged);
    controller.shellChanges.addListener(_handleControllerChanged);
    HardwareKeyboard.instance.addHandler(_handleHomeKeyboard);
    _syncControllerSnapshot();
  }

  @override
  void didUpdateWidget(covariant ReaderHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.shellChanges.removeListener(_handleControllerChanged);
      widget.controller.shellChanges.addListener(_handleControllerChanged);
      _syncControllerSnapshot();
    }
  }

  @override
  void dispose() {
    controller.shellChanges.removeListener(_handleControllerChanged);
    HardwareKeyboard.instance.removeHandler(_handleHomeKeyboard);
    _phonePageController.dispose();
    _mobileSearchController.removeListener(_handleMobileSearchQueryChanged);
    _mobileSearchController.dispose();
    _mobileSearchFocusNode.dispose();
    _compactHomeListController.dispose();
    _compactBookmarksListController.dispose();
    _mobileSearchResultsController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  bool _handleHomeKeyboard(KeyEvent event) {
    if (_mobileSearchActive && _handleMobileSearchKeyboard(event)) {
      return true;
    }
    if (event is! KeyDownEvent || _lastCompactLayout) {
      return false;
    }
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    if (event.logicalKey == LogicalKeyboardKey.keyK &&
        (keyboard.isControlPressed || keyboard.isMetaPressed)) {
      _searchFocusNode.requestFocus();
      return true;
    }
    if (_desktopSettingsOpen ||
        isTextInputFocused() ||
        ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    return handleReaderShortcut(
      event,
      controller: controller,
      focusMode: _desktopReaderFocusMode,
      toggleFocusMode: _toggleReaderFocus,
      showShortcuts: _showKeyboardShortcutsDialog,
    );
  }

  void _toggleReaderFocus() {
    setState(() => _desktopReaderFocusMode = !_desktopReaderFocusMode);
  }

  void _showKeyboardShortcutsDialog() {
    showFluidDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return const KeyboardShortcutsDialog();
      },
    );
  }

  void _handleMobileSearchQueryChanged() {
    if (!_mobileSearchActive || !mounted) {
      return;
    }
    final bool queryChanged =
        _mobileSearchController.text != _lastMobileSearchQuery;
    _lastMobileSearchQuery = _mobileSearchController.text;
    setState(() {
      _mobileSearchSelectedIndex =
          _mobileSearchEntriesForCurrentPage().isEmpty ? -1 : 0;
    });
    if (queryChanged && _mobileSearchResultsController.hasClients) {
      _mobileSearchResultsController.jumpTo(0);
    }
  }

  bool _handleMobileSearchKeyboard(KeyEvent event) {
    if (event is! KeyDownEvent) {
      return false;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _closeMobileSearch();
      return true;
    }
    if (!_mobileSearchFocusNode.hasFocus) {
      return false;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _moveMobileSearchSelection(1);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _moveMobileSearchSelection(-1);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      _openSelectedMobileSearchEntry();
      return true;
    }
    return false;
  }

  void _openMobileSearch() {
    if (!_canUseMobileSearch) {
      return;
    }
    setState(() {
      _mobileSearchActive = true;
      _mobileSearchSelectedIndex =
          _mobileSearchEntriesForCurrentPage().isEmpty ? -1 : 0;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _mobileSearchFocusNode.requestFocus();
      }
    });
  }

  void _clearOrCloseMobileSearch() {
    if (_mobileSearchController.text.isNotEmpty) {
      _mobileSearchController.clear();
      return;
    }
    _closeMobileSearch();
  }

  void _closeMobileSearch() {
    if (!_mobileSearchActive && _mobileSearchController.text.isEmpty) {
      return;
    }
    _mobileSearchFocusNode.unfocus();
    setState(() {
      _mobileSearchActive = false;
      _mobileSearchSelectedIndex = -1;
      _lastMobileSearchQuery = '';
    });
    _mobileSearchController.clear();
  }

  void _moveMobileSearchSelection(int delta) {
    final List<_SearchEntry> entries = _mobileSearchEntriesForCurrentPage();
    if (entries.isEmpty) {
      setState(() {
        _mobileSearchSelectedIndex = -1;
      });
      return;
    }
    setState(() {
      if (_mobileSearchSelectedIndex < 0) {
        _mobileSearchSelectedIndex = 0;
        return;
      }
      _mobileSearchSelectedIndex =
          (_mobileSearchSelectedIndex + delta) % entries.length;
      if (_mobileSearchSelectedIndex < 0) {
        _mobileSearchSelectedIndex += entries.length;
      }
    });
  }

  void _openSelectedMobileSearchEntry() {
    final List<_SearchEntry> entries = _mobileSearchEntriesForCurrentPage();
    if (_mobileSearchSelectedIndex < 0 ||
        _mobileSearchSelectedIndex >= entries.length) {
      return;
    }
    final _SearchEntry entry = entries[_mobileSearchSelectedIndex];
    if (entry.source != null) {
      _openSearchSource(entry.source!);
      return;
    }
    if (entry.article != null) {
      _openSearchArticle(entry.article!.article);
    }
  }

  void _openDesktopSettings() {
    setState(() {
      _desktopSettingsOpen = true;
    });
  }

  void _closeDesktopSettings() {
    setState(() {
      _desktopSettingsOpen = false;
    });
  }

  // The navigation bar reads theme and translations from its own context.
  // Its only changing input from the workspace is the selected destination.
  PhoneNavigationBar? _phoneNavigation;

  PhoneNavigationBar _phoneNavigationFor(AppRouteId route) {
    final index = phoneNavigationIndexFor(route);
    final current = _phoneNavigation;
    if (current != null && current.selectedIndex == index) return current;
    return _phoneNavigation = PhoneNavigationBar(
      selectedIndex: index,
      onDestinationSelected: _animatePhonePageTo,
    );
  }

  void _animatePhonePageTo(int index) {
    if (!_phonePageController.hasClients) {
      _handlePhonePageChanged(index);
      return;
    }
    _phonePageController.animateToPage(
      index,
      duration: kFluidMotionDuration,
      curve: kFluidMotionCurve,
    );
  }

  void _handlePhonePageChanged(int index) {
    final AppRouteId route = phoneNavigationRouteForIndex(index);
    if (route != AppRouteId.settings && _settingsSubPageTitle != null) {
      setState(() {
        _settingsSubPageTitle = null;
      });
    } else if (route == AppRouteId.settings && _settingsSubPageTitle == null) {
      final String? restoredTitle =
          _settingsKey.currentState?.currentSubPageTitle(context.strings);
      if (restoredTitle != null) {
        setState(() {
          _settingsSubPageTitle = restoredTitle;
        });
      }
    }
    if (controller.currentRoute != route) {
      controller.setCurrentRoute(route);
    }
  }

  void _syncPhonePageWithRoute() {
    final int targetIndex = phoneNavigationIndexFor(controller.currentRoute);
    if (!_phonePageController.hasClients) {
      return;
    }
    final int currentPage =
        (_phonePageController.page ?? _phonePageController.initialPage).round();
    if (currentPage == targetIndex) {
      return;
    }
    _phonePageController.jumpToPage(targetIndex);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller.shellChanges,
      builder: (BuildContext context, _) {
        final ReaderPalette palette = AppTheme.paletteOf(context);

        return LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final layout = ReaderLayout(
              width: constraints.maxWidth,
              nativeMobile: _isNativeMobilePlatform,
              portrait: MediaQuery.orientationOf(context) == Orientation.portrait,
              settings: controller.settings,
              route: controller.currentRoute,
            );
            final compact = layout.compact;
            _lastCompactLayout = compact;
            if (!compact && controller.currentRoute == AppRouteId.settings) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || _lastCompactLayout) {
                  return;
                }
                controller.setCurrentRoute(AppRouteId.allArticles);
                _openDesktopSettings();
              });
            }
            final usePortraitMobileHome = layout.mobileRestyled;
            final mobilePageBackground = _mobilePageBackgroundOf(context);
            final useDrawer = layout.drawer;
            final useRail = layout.rail;
            final bool showPhoneBottomNavigation =
                shouldShowPhoneBottomNavigation(
                  phoneLayout: layout.phone,
                  route: controller.currentRoute,
                  readerOpen: controller.compactReaderOpen,
                );
            final double topInset = _useWindowsWindowChrome
                ? 0
                : MediaQuery.viewPaddingOf(context).top;
            final Widget mobileDrawer = Drawer(
              width: 236,
              backgroundColor: palette.sidebarBackground,
              elevation: 0,
              child: Padding(
                padding: EdgeInsets.only(top: topInset),
                child: NavigationSidebar(
                  controller: controller,
                  collapsed: false,
                  showCollapseToggle: false,
                  onNavigate: () => Navigator.of(context).pop(),
                ),
              ),
            );
            final bool interceptCompactBack =
                compact && !kIsWeb &&
                defaultTargetPlatform == TargetPlatform.android &&
                _compactBackAction() != ReaderBackAction.system;

            return PopScope(
              canPop: !interceptCompactBack,
              onPopInvokedWithResult: (
                bool didPop,
                Object? result,
              ) async {
                if (!didPop && interceptCompactBack) {
                  await _handleCompactBack();
                }
              },
              child: Shortcuts(
                shortcuts: const <ShortcutActivator, Intent>{
                  SingleActivator(LogicalKeyboardKey.keyK, control: true):
                      _FocusSearchIntent(),
                },
                child: Actions(
                  actions: <Type, Action<Intent>>{
                    _FocusSearchIntent: CallbackAction<_FocusSearchIntent>(
                      onInvoke: (_FocusSearchIntent intent) {
                        if (!compact) {
                          _searchFocusNode.requestFocus();
                        }
                        return null;
                      },
                    ),
                  },
                  child: Focus(
                    autofocus: true,
                    child: DesktopKeyboardScrollScope(
                      child: Scaffold(
                        key: _scaffoldKey,
                        backgroundColor: usePortraitMobileHome
                            ? mobilePageBackground
                            : palette.shellBackground,
                        drawer: useDrawer ? mobileDrawer : null,
                        bottomNavigationBar: showPhoneBottomNavigation
                            ? _phoneNavigationFor(controller.currentRoute)
                            : null,
                        body: ReaderShellBody(
                          controller: controller,
                          layout: layout,
                          railCollapsed: _compactRailCollapsed,
                          settingsOpen: _desktopSettingsOpen,
                          onOpenSettings: _openDesktopSettings,
                          onCloseSettings: _closeDesktopSettings,
                          header: _ShellHeader(
                            controller: controller,
                            compact: compact,
                            mobileRestyled: usePortraitMobileHome,
                            searchFocusNode: _searchFocusNode,
                            desktopSearchResultsForQuery: (
                              String query,
                            ) =>
                                _desktopSettingsOpen
                                    ? searchGlobalContent(
                                        feeds: const <FeedSource>[],
                                        articles: const <Article>[],
                                        query: query,
                                        sourceTitleForArticle:
                                            controller
                                                .sourceTitleForArticle,
                                      )
                                    : _searchResultsForRoute(
                                        controller.currentRoute,
                                        query,
                                      ),
                            mobileSearchActive: _mobileSearchActive,
                            mobileSearchEnabled:
                                usePortraitMobileHome &&
                                    _canUseMobileSearch,
                            mobileSearchController:
                                _mobileSearchController,
                            mobileSearchFocusNode:
                                _mobileSearchFocusNode,
                            onMobileSearchOpen: _openMobileSearch,
                            onMobileSearchClearOrClose:
                                _clearOrCloseMobileSearch,
                            topInset: topInset,
                            sidebarCollapsed: compact
                                ? _compactRailCollapsed
                                : controller
                                    .settings.desktopSidebarCollapsed,
                            showSidebarToggle: !compact || useRail,
                            onSidebarToggle: () {
                              if (compact) {
                                setState(() {
                                  _compactRailCollapsed =
                                      !_compactRailCollapsed;
                                });
                              } else {
                                controller.setDesktopSidebarCollapsed(
                                  !controller
                                      .settings.desktopSidebarCollapsed,
                                );
                              }
                            },
                            showMenuButton: compact && useDrawer,
                            onMenuPressed: () =>
                                _scaffoldKey.currentState?.openDrawer(),
                            settingsSubPageTitle: _settingsSubPageTitle,
                            onSettingsBack: _showSettingsCategories,
                          ),
                          workspace: showPhoneBottomNavigation
                              ? _buildPhonePagedWorkspace()
                              : FluidAnimatedSwitcher(
                                  // Outgoing desktop panes cannot use phone constraints.
                                  key: ValueKey<bool>(compact),
                                  slideOffset: Offset(compact ? 0.045 : 0.025, 0),
                                  child: KeyedSubtree(
                                    key: ValueKey<String>(layout.transitionSignature),
                                    child: _buildBody(layout),
                                  ),
                                ),
                        ),
                      ),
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

  bool get _canUseMobileSearch {
    return controller.currentRoute == AppRouteId.allArticles ||
        controller.currentRoute == AppRouteId.bookmarks;
  }

  bool get _showMobileSearchResults {
    return _mobileSearchActive &&
        _mobileSearchController.text.trim().isNotEmpty;
  }

  List<Article> _searchArticlesForRoute(AppRouteId route) {
    switch (route) {
      case AppRouteId.allArticles:
      case AppRouteId.sources:
      case AppRouteId.sourceDetail:
      case AppRouteId.bookmarks:
        return controller.visibleArticlesForRoute(route);
      case AppRouteId.readerDetail:
      case AppRouteId.discoverAddSource:
      case AppRouteId.settings:
        return const <Article>[];
    }
  }

  GlobalSearchResultSet _searchResultsForRoute(
    AppRouteId route,
    String query,
  ) {
    final List<Article> articles = _searchArticlesForRoute(route);
    final Set<String> sourceIds =
        articles.map((Article article) => article.sourceId).toSet();
    final List<FeedSource> feeds = controller.feeds
        .where((FeedSource source) => sourceIds.contains(source.id))
        .toList(growable: false);

    return searchGlobalContent(
      feeds: feeds,
      articles: articles,
      query: query,
      sourceTitleForArticle: controller.sourceTitleForArticle,
      articleScoreBoost: (Article article) {
        if (route == AppRouteId.allArticles &&
            (article.starred || article.savedForLater)) {
          return 34;
        }
        return 0;
      },
    );
  }

  GlobalSearchResultSet _mobileSearchResultsForCurrentPage() {
    return _searchResultsForRoute(
      controller.currentRoute,
      _mobileSearchController.text,
    );
  }

  List<_SearchEntry> _mobileSearchEntriesForCurrentPage() {
    return _searchEntries(_mobileSearchResultsForCurrentPage());
  }

  void _openSearchSource(FeedSource source) {
    controller.selectSource(source, enterSourceDetail: false);
  }

  void _openSearchArticle(Article article) {
    controller.selectArticle(
      article,
      openInReaderRoute: controller.settings.mobileWorkspaceMode ==
          MobileWorkspaceMode.singlePane,
    );
  }

  Widget _buildBody(ReaderLayout layout) {
    switch (layout.route) {
      case AppRouteId.discoverAddSource:
        return AddSourceView(controller: controller);
      case AppRouteId.settings:
        return _settingsPage();
      case AppRouteId.readerDetail:
        if (!layout.compact) {
          return ArticleReaderPanel(
            controller: controller,
            compact: false,
            onBack: controller.closeReaderRoute,
          );
        }
      case AppRouteId.allArticles:
      case AppRouteId.sources:
      case AppRouteId.sourceDetail:
      case AppRouteId.bookmarks:
        if (!layout.compact) {
          return DesktopWorkspace(
            controller: controller,
            focusedReader: layout.focusedReader,
            focusMode: _desktopReaderFocusMode,
            onToggleFocusMode: _toggleReaderFocus,
          );
        }
        if (layout.multiPane) {
          return CompactMultiPaneWorkspace(controller: controller);
        }
    }
    return CompactWorkspace(
      controller: controller,
      homeScroll: _compactHomeListController,
      bookmarksScroll: _compactBookmarksListController,
      filterExpanded: _compactFilterExpanded,
      onFilterChanged: _setFilterExpanded,
      searchResults: _mobileResultsPanel(),
      mobileRestyled: layout.mobileRestyled,
    );
  }

  Widget _settingsPage() => SettingsView(
    key: _settingsKey,
    controller: controller,
    onSubPageChanged: (title) => setState(() => _settingsSubPageTitle = title),
  );

  void _setFilterExpanded(bool expanded) {
    setState(() => _compactFilterExpanded = expanded);
  }

  Widget? _mobileResultsPanel() {
    if (!_showMobileSearchResults || !_canUseMobileSearch) return null;
    return _MobileSearchResultsPanel(
      controller: controller,
      results: _mobileSearchResultsForCurrentPage(),
      entries: _mobileSearchEntriesForCurrentPage(),
      query: _mobileSearchController.text,
      scrollController: _mobileSearchResultsController,
      onSourceSelected: _openSearchSource,
      onArticleSelected: _openSearchArticle,
    );
  }

  Widget _buildPhonePagedWorkspace() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncPhonePageWithRoute();
    });
    return PhoneWorkspace(
      controller: controller,
      homeScroll: _compactHomeListController,
      bookmarksScroll: _compactBookmarksListController,
      filterExpanded: _compactFilterExpanded,
      onFilterChanged: _setFilterExpanded,
      searchResults: _mobileResultsPanel(),
      pageController: _phonePageController,
      onPageChanged: _handlePhonePageChanged,
      settingsPage: _settingsPage(),
    );
  }

  ReaderBackAction _compactBackAction() => resolveReaderBack(
    route: controller.currentRoute,
    drawerOpen: _scaffoldKey.currentState?.isDrawerOpen ?? false,
    searchActive: _mobileSearchActive,
    filterExpanded: _compactFilterExpanded,
    readerOpen: controller.compactReaderOpen,
    settingsSubPage: _settingsSubPageTitle != null,
    sourceSelected: controller.activeSourceId != null,
    unreadOnly: controller.showOnlyUnread,
  );

  Future<void> _handleCompactBack() async {
    // Re-evaluate when invoked because drawer and focus can change between frames.
    switch (_compactBackAction()) {
      case ReaderBackAction.closeDrawer:
        Navigator.of(context).pop();
      case ReaderBackAction.closeSearch:
        _closeMobileSearch();
      case ReaderBackAction.collapseFilter:
        setState(() => _compactFilterExpanded = false);
      case ReaderBackAction.closeReader:
        controller.closeCompactReader();
      case ReaderBackAction.settingsCategories:
        _showSettingsCategories();
      case ReaderBackAction.home:
        controller.setCurrentRoute(AppRouteId.allArticles);
      case ReaderBackAction.clearSource:
        controller.clearSourceFilter();
      case ReaderBackAction.clearUnread:
        await controller.setShowOnlyUnread(false);
      case ReaderBackAction.system:
        return;
    }
  }

  void _showSettingsCategories() {
    setState(() => _settingsSubPageTitle = null);
    _settingsKey.currentState?.popToCategoryList();
  }

  void _handleControllerChanged() {
    final AppRouteId route = controller.currentRoute;
    final String? sourceId = controller.activeSourceId;
    final bool unreadOnly = controller.showOnlyUnread;
    final BookmarkFilter bookmarkFilter = controller.bookmarkFilter;

    if (_lastObservedRoute != null) {
      final bool routeChanged = route != _lastObservedRoute;
      final bool sourceChanged = sourceId != _lastObservedSourceId;
      final bool unreadChanged = unreadOnly != _lastObservedUnreadOnly;
      final bool bookmarkChanged =
          bookmarkFilter != _lastObservedBookmarkFilter;
      final bool enteredHomeFromAnotherPage = route == AppRouteId.allArticles &&
          _lastObservedRoute != AppRouteId.allArticles &&
          _lastObservedRoute != AppRouteId.readerDetail;
      final bool homeFiltersChanged =
          route == AppRouteId.allArticles && (sourceChanged || unreadChanged);

      // Returning from the reader should preserve position, but switching the
      // article set or re-entering home from another top-level page should
      // reset the list to the top for a predictable mobile flow.
      if (enteredHomeFromAnotherPage ||
          homeFiltersChanged ||
          (routeChanged && route == AppRouteId.bookmarks) ||
          bookmarkChanged) {
        _resetCompactHomeListPosition();
      }
    }

    if (_mobileSearchActive &&
        route != AppRouteId.allArticles &&
        route != AppRouteId.bookmarks &&
        route != AppRouteId.readerDetail) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _closeMobileSearch();
        }
      });
    }

    _syncControllerSnapshot();
  }

  void _syncControllerSnapshot() {
    _lastObservedRoute = controller.currentRoute;
    _lastObservedSourceId = controller.activeSourceId;
    _lastObservedUnreadOnly = controller.showOnlyUnread;
    _lastObservedBookmarkFilter = controller.bookmarkFilter;
  }

  void _resetCompactHomeListPosition() {
    if (!_compactHomeListController.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_compactHomeListController.hasClients) {
          _compactHomeListController.jumpTo(0);
        }
      });
      return;
    }
    _compactHomeListController.jumpTo(0);
  }
}

class _FocusSearchIntent extends Intent {
  const _FocusSearchIntent();
}

class _ShellHeader extends StatelessWidget {
  const _ShellHeader({
    required this.controller,
    required this.compact,
    required this.mobileRestyled,
    required this.searchFocusNode,
    required this.desktopSearchResultsForQuery,
    required this.mobileSearchActive,
    required this.mobileSearchEnabled,
    required this.mobileSearchController,
    required this.mobileSearchFocusNode,
    required this.onMobileSearchOpen,
    required this.onMobileSearchClearOrClose,
    required this.topInset,
    required this.sidebarCollapsed,
    required this.showSidebarToggle,
    required this.onSidebarToggle,
    required this.showMenuButton,
    required this.onMenuPressed,
    this.settingsSubPageTitle,
    this.onSettingsBack,
  });

  final ReaderController controller;
  final bool compact;
  final bool mobileRestyled;
  final FocusNode searchFocusNode;
  final GlobalSearchResultSet Function(String query)
      desktopSearchResultsForQuery;
  final bool mobileSearchActive;
  final bool mobileSearchEnabled;
  final TextEditingController mobileSearchController;
  final FocusNode mobileSearchFocusNode;
  final VoidCallback onMobileSearchOpen;
  final VoidCallback onMobileSearchClearOrClose;
  final double topInset;
  final bool sidebarCollapsed;
  final bool showSidebarToggle;
  final VoidCallback onSidebarToggle;
  final bool showMenuButton;
  final VoidCallback onMenuPressed;
  final String? settingsSubPageTitle;
  final VoidCallback? onSettingsBack;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;
    final Article? selectedArticle = controller.selectedArticle;
    final bool compactReading = compact &&
        controller.currentRoute == AppRouteId.readerDetail &&
        selectedArticle != null;
    final bool compactSettings = compact &&
        controller.currentRoute == AppRouteId.settings &&
        settingsSubPageTitle != null;
    final bool disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final Duration motionDuration =
        disableAnimations ? Duration.zero : shellMotionDuration;
    final double headerHeight = compact
        ? (MediaQuery.textScalerOf(context).scale(18) * 1.5 + 8)
            .clamp(48.0, double.infinity)
        : 40;

    final Widget headerContent = compact
        ? _buildCompactHeaderRow(
            context,
            strings: strings,
            selectedArticle: selectedArticle,
            compactReading: compactReading,
            compactSettings: compactSettings,
            motionDuration: motionDuration,
          )
        : Row(
            children: <Widget>[
              const SizedBox(width: 12),
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Row(
                  children: <Widget>[
                    const BrandMark(compact: false),
                    if (showSidebarToggle) ...<Widget>[
                      const SizedBox(width: 10),
                      HeaderSidebarToggle(
                        collapsed: sidebarCollapsed,
                        onTap: onSidebarToggle,
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: Stack(
                  alignment: Alignment.center,
                  children: <Widget>[
                    Positioned.fill(
                      child: DragToMoveArea(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Row(
                            children: <Widget>[
                              Text(
                                strings.appName,
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                              const SizedBox(width: 16),
                              Flexible(
                                child: Text(
                                  controller.currentRouteTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        color: palette.secondaryText,
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    _DesktopSearchField(
                      controller: controller,
                      hintText: strings.searchArticlesOrSources,
                      focusNode: searchFocusNode,
                      resultsForQuery: desktopSearchResultsForQuery,
                    ),
                  ],
                ),
              ),
              if (_useWindowsWindowChrome)
                WindowActions(brightness: Theme.of(context).brightness)
              else
                const SizedBox(width: 10),
            ],
          );

    final Widget header = Container(
      height: headerHeight + topInset,
      padding: EdgeInsets.only(top: topInset),
      decoration: BoxDecoration(
        gradient: compact
            ? LinearGradient(
                colors: <Color>[
                  (mobileRestyled
                          ? _mobilePageBackgroundOf(context)
                          : palette.chromeBackground)
                      .withValues(alpha: 0.90),
                  (mobileRestyled
                          ? _mobilePageBackgroundOf(context)
                          : palette.chromeBackground)
                      .withValues(alpha: 0.80),
                ],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              )
            : null,
        color: compact
            ? null
            : (mobileRestyled
                ? _mobilePageBackgroundOf(context)
                : palette.chromeBackground),
        border: Border(
          bottom: BorderSide(
            color: compact
                ? palette.divider.withValues(alpha: 0.35)
                : palette.divider,
            width: compact ? 0.7 : 1.0,
          ),
        ),
      ),
      child: Stack(
        children: <Widget>[
          AnimatedSlide(
            duration: motionDuration,
            curve: shellMotionCurve,
            offset: compact && mobileSearchActive && mobileSearchEnabled
                ? const Offset(-0.08, 0)
                : Offset.zero,
            child: AnimatedOpacity(
              duration: motionDuration,
              curve: shellMotionCurve,
              opacity:
                  compact && mobileSearchActive && mobileSearchEnabled ? 0 : 1,
              child: IgnorePointer(
                ignoring: compact && mobileSearchActive && mobileSearchEnabled,
                child: headerContent,
              ),
            ),
          ),
          if (compact && mobileSearchEnabled)
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !mobileSearchActive,
                child: AnimatedSlide(
                  duration: motionDuration,
                  curve: shellMotionCurve,
                  offset:
                      mobileSearchActive ? Offset.zero : const Offset(0.08, 0),
                  child: AnimatedOpacity(
                    duration: motionDuration,
                    curve: shellMotionCurve,
                    opacity: mobileSearchActive ? 1 : 0,
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: mobileRestyled ? 16 : 20,
                        vertical: (headerHeight - 34) / 2,
                      ),
                      child: _MobileHeaderSearchField(
                        controller: mobileSearchController,
                        focusNode: mobileSearchFocusNode,
                        hintText: strings.searchArticlesOrSources,
                        onClearOrClose: onMobileSearchClearOrClose,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (compact) {
      return ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: header,
        ),
      );
    }
    return header;
  }

  Widget _buildCompactHeaderRow(
    BuildContext context, {
    required AppStrings strings,
    required Article? selectedArticle,
    required bool compactReading,
    required bool compactSettings,
    required Duration motionDuration,
  }) {
    const ValueKey<String> browseBarKey = ValueKey<String>('compact-bar-browse');
    const ValueKey<String> settingsBarKey =
        ValueKey<String>('compact-bar-settings');
    const ValueKey<String> readerBarKey = ValueKey<String>('compact-bar-reader');

    final ValueKey<String> activeBarKey = compactReading
        ? readerBarKey
        : compactSettings
            ? settingsBarKey
            : browseBarKey;

    final EdgeInsets leadingPadding = EdgeInsets.only(
      left: mobileRestyled ? 10 : 8,
      right: mobileRestyled ? 6 : 4,
    );

    Widget buildCompactIconButton({
      required VoidCallback? onPressed,
      required IconData icon,
      required String tooltip,
    }) {
      return IconButton(
        onPressed: onPressed,
        icon: Icon(icon),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 40, height: 40),
        visualDensity: VisualDensity.compact,
        splashRadius: 18,
        tooltip: tooltip,
      );
    }

    final Widget activeBar;
    if (compactReading && selectedArticle != null) {
      final ValueKey<String> readerTitleKey = ValueKey<String>(
        'mobile-reader-${selectedArticle.id}',
      );
      activeBar = Row(
        key: readerBarKey,
        children: <Widget>[
          Padding(
            padding: leadingPadding,
            child: buildCompactIconButton(
              onPressed: controller.closeCompactReader,
              icon: Icons.arrow_back_rounded,
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            ),
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: motionDuration,
              reverseDuration: motionDuration,
              switchInCurve: Curves.linear,
              switchOutCurve: Curves.linear,
              layoutBuilder: (
                Widget? currentChild,
                List<Widget> previousChildren,
              ) {
                return Stack(
                  alignment: Alignment.centerLeft,
                  clipBehavior: Clip.hardEdge,
                  children: <Widget>[
                    ...previousChildren,
                    ?currentChild,
                  ],
                );
              },
              transitionBuilder: (Widget child, Animation<double> anim) {
                final bool isIncoming = child.key == readerTitleKey;
                final Animation<double> opacity = CurvedAnimation(
                  parent: anim,
                  curve: isIncoming
                      ? const Interval(0.25, 1.0, curve: Curves.easeOutCubic)
                      : const Interval(0.55, 1.0, curve: Curves.easeOut),
                );
                final Animation<Offset> slide = Tween<Offset>(
                  begin: isIncoming
                      ? const Offset(0.04, 0)
                      : const Offset(-0.04, 0),
                  end: Offset.zero,
                ).animate(
                  CurvedAnimation(parent: anim, curve: shellMotionCurve),
                );
                return IgnorePointer(
                  ignoring: !isIncoming,
                  child: FadeTransition(
                    opacity: opacity,
                    child: SlideTransition(position: slide, child: child),
                  ),
                );
              },
              child: MobileReaderHeaderTitle(
                key: readerTitleKey,
                title: selectedArticle.title,
                sourceTitle: controller.sourceTitleForArticle(selectedArticle),
                iconUrl: controller.sourceIconForArticle(selectedArticle),
                strings: strings,
                mobileRestyled: mobileRestyled,
              ),
            ),
          ),
          const SizedBox(width: 12),
        ],
      );
    } else if (compactSettings) {
      activeBar = Row(
        key: settingsBarKey,
        children: <Widget>[
          Padding(
            padding: leadingPadding,
            child: buildCompactIconButton(
              onPressed: onSettingsBack,
              icon: Icons.arrow_back_rounded,
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            ),
          ),
          Expanded(
            child: MobileHeaderTitle(
              key: const ValueKey<String>('mobile-settings'),
              title: settingsSubPageTitle ?? controller.currentRouteTitle,
              strings: strings,
              mobileRestyled: mobileRestyled,
              leading: _MobileSearchBrandTrigger(
                enabled: false,
                onOpen: null,
                child: BrandMark(compact: true, mobileRestyled: mobileRestyled),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(right: mobileRestyled ? 12 : 10),
            child: CompactStat(
              mobileRestyled: mobileRestyled,
              count: controller.totalUnreadCount,
            ),
          ),
        ],
      );
    } else {
      activeBar = Row(
        key: browseBarKey,
        children: <Widget>[
          Padding(
            padding: leadingPadding,
            child: showSidebarToggle
                ? HeaderSidebarToggle(
                    collapsed: sidebarCollapsed,
                    onTap: onSidebarToggle,
                  )
                : showMenuButton
                    ? buildCompactIconButton(
                        onPressed: onMenuPressed,
                        icon: Icons.menu_rounded,
                        tooltip: strings.subscriptionManagement,
                      )
                    : SizedBox(width: mobileRestyled ? 6 : 4),
          ),
          Expanded(
            child: MobileHeaderTitle(
              key: const ValueKey<String>('mobile-title'),
              title: controller.currentRouteTitle,
              strings: strings,
              mobileRestyled: mobileRestyled,
              leading: _MobileSearchBrandTrigger(
                enabled: mobileSearchEnabled,
                onOpen: onMobileSearchOpen,
                child: BrandMark(compact: true, mobileRestyled: mobileRestyled),
              ),
            ),
          ),
          AnimatedSwitcher(
            duration: motionDuration,
            switchInCurve: shellMotionCurve,
            switchOutCurve: shellMotionCurve,
            child: mobileSearchActive && mobileSearchEnabled
                ? const SizedBox(
                    key: ValueKey<String>('mobile-search-stat-hidden'),
                    width: 12,
                  )
                : Padding(
                    key: const ValueKey<String>('mobile-stat'),
                    padding: EdgeInsets.only(right: mobileRestyled ? 12 : 10),
                    child: CompactStat(
                      mobileRestyled: mobileRestyled,
                      count: controller.totalUnreadCount,
                    ),
                  ),
          ),
        ],
      );
    }

    return AnimatedSwitcher(
      duration: motionDuration,
      reverseDuration: motionDuration,
      switchInCurve: Curves.linear,
      switchOutCurve: Curves.linear,
      layoutBuilder: (Widget? currentChild, List<Widget> previousChildren) {
        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.hardEdge,
          children: <Widget>[
            ...previousChildren,
            ?currentChild,
          ],
        );
      },
      transitionBuilder: (Widget child, Animation<double> anim) {
        final bool isIncoming = child.key == activeBarKey;
        final bool isBrowse = child.key == browseBarKey;
        final Animation<double> opacity = CurvedAnimation(
          parent: anim,
          curve: isIncoming
              ? const Interval(0.25, 1.0, curve: Curves.easeOutCubic)
              : const Interval(0.55, 1.0, curve: Curves.easeOut),
        );
        final Animation<Offset> slide = Tween<Offset>(
          begin: isBrowse ? const Offset(-0.06, 0) : const Offset(0.08, 0),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: anim, curve: shellMotionCurve));
        return IgnorePointer(
          ignoring: !isIncoming,
          child: FadeTransition(
            opacity: opacity,
            child: SlideTransition(position: slide, child: child),
          ),
        );
      },
      child: activeBar,
    );
  }
}

class _DesktopSearchField extends StatefulWidget {
  const _DesktopSearchField({
    required this.controller,
    required this.hintText,
    required this.focusNode,
    required this.resultsForQuery,
  });

  final ReaderController controller;
  final String hintText;
  final FocusNode focusNode;
  final GlobalSearchResultSet Function(String query) resultsForQuery;

  @override
  State<_DesktopSearchField> createState() => _DesktopSearchFieldState();
}

class _DesktopSearchFieldState extends State<_DesktopSearchField> {
  final TextEditingController _queryController = TextEditingController();
  final LayerLink _layerLink = LayerLink();
  final ScrollController _resultsScrollController = ScrollController();
  final List<GlobalKey> _resultItemKeys = <GlobalKey>[];
  OverlayEntry? _overlayEntry;
  int _selectedIndex = -1;
  bool _pointerInsideSearchSurface = false;

  static const double _searchRadius = 8;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_handleFocusChanged);
    _queryController.addListener(_handleQueryChanged);
    HardwareKeyboard.instance.addHandler(_handleHardwareKey);
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_handleFocusChanged);
    _queryController.removeListener(_handleQueryChanged);
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    _queryController.dispose();
    _resultsScrollController.dispose();
    _removeOverlay();
    super.dispose();
  }

  void _handleFocusChanged() {
    setState(() {});
    if (widget.focusNode.hasFocus) {
      _showOverlay();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            widget.focusNode.hasFocus ||
            _pointerInsideSearchSurface) {
          return;
        }
        _removeOverlay();
      });
    }
  }

  void _setPointerInsideSearchSurface(bool value) {
    _pointerInsideSearchSurface = value;
  }

  GlobalSearchResultSet get _searchResults {
    return widget.resultsForQuery(_queryController.text);
  }

  void _handleQueryChanged() {
    setState(() {});
    if (_overlayEntry != null) {
      final GlobalSearchResultSet currentResults = _searchResults;
      final int count = _searchEntries(currentResults).length;
      _syncResultItemKeys(count);
      setState(() {
        _selectedIndex = count == 0 ? -1 : 0;
      });
      _overlayEntry?.markNeedsBuild();
      _ensureSearchSelectionVisible(instant: true);
    }
  }

  void _syncResultItemKeys(int count) {
    while (_resultItemKeys.length < count) {
      _resultItemKeys.add(GlobalKey());
    }
    if (_resultItemKeys.length > count) {
      _resultItemKeys.removeRange(count, _resultItemKeys.length);
    }
  }

  void _ensureSearchSelectionVisible(
      {bool instant = false, int direction = 0}) {
    if (_selectedIndex < 0 || _selectedIndex >= _resultItemKeys.length) {
      return;
    }
    final GlobalKey itemKey = _resultItemKeys[_selectedIndex];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final BuildContext? itemContext = itemKey.currentContext;
      if (!mounted || itemContext == null || _overlayEntry == null) {
        return;
      }
      final ScrollPositionAlignmentPolicy alignmentPolicy = instant
          ? ScrollPositionAlignmentPolicy.explicit
          : direction < 0
              ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
              : ScrollPositionAlignmentPolicy.keepVisibleAtEnd;
      Scrollable.ensureVisible(
        itemContext,
        alignment: instant ? 0 : 0.5,
        alignmentPolicy: alignmentPolicy,
        duration: instant ? Duration.zero : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  bool _handleHardwareKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        (!widget.focusNode.hasFocus && _overlayEntry == null)) {
      return false;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      widget.focusNode.unfocus();
      _removeOverlay();
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _moveSelection(1);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _moveSelection(-1);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      _openSelected();
      return true;
    }
    return false;
  }

  void _showOverlay() {
    if (_overlayEntry != null) {
      return;
    }

    _overlayEntry = OverlayEntry(
      builder: (BuildContext context) {
        final ReaderPalette palette = AppTheme.paletteOf(context);
        final GlobalSearchResultSet results = _searchResults;
        final List<_SearchEntry> entries = _searchEntries(results);
        _syncResultItemKeys(entries.length);
        return Positioned(
          width: 420,
          child: CompositedTransformFollower(
            link: _layerLink,
            showWhenUnlinked: false,
            offset: const Offset(0, 38),
            child: MouseRegion(
              onEnter: (_) => _setPointerInsideSearchSurface(true),
              onExit: (_) => _setPointerInsideSearchSurface(false),
              child: TapRegion(
                groupId: 'desktop_search',
                onTapOutside: (_) {
                  if (_pointerInsideSearchSurface) {
                    return;
                  }
                  widget.focusNode.unfocus();
                  _removeOverlay();
                },
                child: Material(
                  color: palette.panelBackground,
                  borderRadius: BorderRadius.circular(_searchRadius),
                  clipBehavior: Clip.antiAlias,
                  elevation: 0,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: palette.panelBackground,
                      borderRadius: BorderRadius.circular(_searchRadius),
                      border: Border.all(color: palette.border),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: palette.shadow.withValues(alpha: 0.10),
                          blurRadius: 22,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 560),
                      child: _SearchSurfaceMotion(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Flexible(
                              child: _DesktopSearchResults(
                                controller: widget.controller,
                                results: results,
                                entries: entries,
                                scrollController: _resultsScrollController,
                                itemKeys: _resultItemKeys,
                                selectedIndex: _selectedIndex,
                                onSourceSelected: _openSource,
                                onArticleSelected: _openArticle,
                              ),
                            ),
                            _DesktopSearchFooter(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );

    Overlay.of(context).insert(_overlayEntry!);
    _handleQueryChanged();
  }

  void _removeOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  void _moveSelection(int delta) {
    if (_overlayEntry == null) return;

    final GlobalSearchResultSet currentResults = _searchResults;
    final int count = _searchEntries(currentResults).length;
    if (count == 0) return;
    _syncResultItemKeys(count);

    setState(() {
      if (_selectedIndex < 0) {
        _selectedIndex = 0;
        return;
      }
      _selectedIndex = (_selectedIndex + delta) % count;
      if (_selectedIndex < 0) {
        _selectedIndex += count;
      }
    });
    _overlayEntry?.markNeedsBuild();
    _ensureSearchSelectionVisible(direction: delta);
  }

  void _openSelected() {
    if (_overlayEntry == null || _selectedIndex < 0) return;

    final List<_SearchEntry> entries = _searchEntries(_searchResults);
    if (_selectedIndex >= entries.length) {
      return;
    }
    final _SearchEntry entry = entries[_selectedIndex];
    if (entry.source != null) {
      _openSource(entry.source!);
      return;
    }
    if (entry.article != null) {
      _openArticle(entry.article!.article);
    }
  }

  void _openSource(FeedSource source) {
    widget.focusNode.unfocus();
    _removeOverlay();
    widget.controller.selectSource(source, enterSourceDetail: false);
  }

  void _openArticle(Article article) {
    widget.focusNode.unfocus();
    _removeOverlay();
    widget.controller.selectArticle(
      article,
      openInReaderRoute: widget.controller.settings.desktopWorkspaceMode ==
          DesktopWorkspaceMode.focusedReader,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final ThemeData theme = Theme.of(context);
    final bool showShortcut =
        !widget.focusNode.hasFocus && _queryController.text.isEmpty;
    final TextStyle searchTextStyle = theme.textTheme.bodyMedium?.copyWith(
          color: Theme.of(context).colorScheme.onSurface,
          fontSize: 14,
          height: 1.2,
        ) ??
        TextStyle(
          color: Theme.of(context).colorScheme.onSurface,
          fontSize: 14,
          height: 1.2,
        );
    final TextStyle searchHintStyle = searchTextStyle.copyWith(
      color: palette.tertiaryText,
      fontWeight: FontWeight.w400,
    );

    return MouseRegion(
      onEnter: (_) => _setPointerInsideSearchSurface(true),
      onExit: (_) => _setPointerInsideSearchSurface(false),
      child: TapRegion(
        groupId: 'desktop_search',
        child: CompositedTransformTarget(
          link: _layerLink,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: 420,
              minWidth: 280,
            ),
            child: Material(
              color: Colors.transparent,
              child: Container(
                height: 34,
                padding: const EdgeInsets.fromLTRB(9, 0, 8, 0),
                decoration: BoxDecoration(
                  color: palette.panelBackground,
                  borderRadius: BorderRadius.circular(_searchRadius),
                  border: Border.all(
                    color: widget.focusNode.hasFocus
                        ? Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: 0.52)
                        : palette.border,
                    width: widget.focusNode.hasFocus ? 1.5 : 1,
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.search_rounded,
                      size: 17,
                      color: widget.focusNode.hasFocus
                          ? palette.secondaryText
                          : palette.tertiaryText,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 22,
                        child: Stack(
                          alignment: Alignment.centerLeft,
                          children: <Widget>[
                            if (_queryController.text.isEmpty)
                              IgnorePointer(
                                child: Text(
                                  widget.hintText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: searchHintStyle,
                                ),
                              ),
                            EditableText(
                              controller: _queryController,
                              focusNode: widget.focusNode,
                              textInputAction: TextInputAction.search,
                              onSubmitted: (_) => _openSelected(),
                              cursorColor:
                                  Theme.of(context).colorScheme.primary,
                              backgroundCursorColor: palette.tertiaryText,
                              cursorHeight: 17,
                              style: searchTextStyle,
                              maxLines: 1,
                              selectionColor:
                                  palette.primarySoft.withValues(alpha: 0.70),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (showShortcut) ...<Widget>[
                      const SizedBox(width: 8),
                      const _Keycap(label: 'Ctrl'),
                      const SizedBox(width: 4),
                      const _Keycap(label: 'K'),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Keycap extends StatelessWidget {
  const _Keycap({
    required this.label,
  });

  final String label;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Container(
      height: 23,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.panelMutedBackground.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: palette.border.withValues(alpha: 0.72)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: palette.secondaryText,
              fontWeight: FontWeight.w600,
              height: 1,
            ),
      ),
    );
  }
}

class _SearchEntry {
  const _SearchEntry.source(this.source) : article = null;

  const _SearchEntry.article(this.article) : source = null;

  final FeedSource? source;
  final GlobalSearchArticleResult? article;

  String get stableKey {
    final FeedSource? source = this.source;
    if (source != null) {
      return 'source-${source.id}';
    }
    final GlobalSearchArticleResult? article = this.article;
    if (article != null) {
      return 'article-${article.article.id}';
    }
    return 'empty';
  }
}

List<_SearchEntry> _searchEntries(
  GlobalSearchResultSet results,
) {
  final List<_SearchEntry> entries = <_SearchEntry>[];
  final Set<String> usedArticleIds = <String>{};

  for (final GlobalSearchSourceResult sourceResult in results.sourceResults) {
    entries.add(_SearchEntry.source(sourceResult.source));
    for (final GlobalSearchArticleResult articleResult
        in results.articleResults) {
      if (articleResult.article.sourceId != sourceResult.source.id) {
        continue;
      }
      if (usedArticleIds.add(articleResult.article.id)) {
        entries.add(_SearchEntry.article(articleResult));
      }
    }
  }

  for (final GlobalSearchArticleResult articleResult
      in results.articleResults) {
    if (usedArticleIds.add(articleResult.article.id)) {
      entries.add(_SearchEntry.article(articleResult));
    }
  }

  return entries;
}

class _MobileSearchResultsPanel extends StatelessWidget {
  const _MobileSearchResultsPanel({
    required this.controller,
    required this.results,
    required this.entries,
    required this.query,
    required this.scrollController,
    required this.onSourceSelected,
    required this.onArticleSelected,
  });

  final ReaderController controller;
  final GlobalSearchResultSet results;
  final List<_SearchEntry> entries;
  final String query;
  final ScrollController scrollController;
  final ValueChanged<FeedSource> onSourceSelected;
  final ValueChanged<Article> onArticleSelected;

  @override
  Widget build(BuildContext context) {
    if (results.isEmpty) {
      return _MobileSearchEmptyState(
          text: context.strings.globalSearchNoResults);
    }

    return MotionEntrance(
      signature: 'mobile-search-${results.query}',
      offset: const Offset(0, 0.018),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 260),
        curve: kFluidMotionCurve,
        alignment: Alignment.topCenter,
        child: ListView.separated(
          controller: scrollController,
          key: PageStorageKey<String>(
            'mobile-search-results-${results.query}',
          ),
          padding: const EdgeInsets.fromLTRB(10, 12, 10, 18),
          itemCount: entries.length,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (BuildContext context, int index) {
            final _SearchEntry entry = entries[index];
            final FeedSource? source = entry.source;
            final GlobalSearchArticleResult? article = entry.article;
            final Widget child;
            if (source != null) {
              child = _MobileSearchSourceCard(
                source: source,
                articleCount: controller.articleCountForSource(source.id),
                unreadCount: controller.unreadCountForSource(source.id),
                onTap: () => onSourceSelected(source),
              );
            } else if (article != null) {
              child = _MobileSearchArticleCard(
                result: article,
                query: query,
                onTap: () => onArticleSelected(article.article),
              );
            } else {
              child = const SizedBox.shrink();
            }
            return _SearchResultItemMotion(
              key: ValueKey<String>(
                'mobile-${results.query}-$index-${entry.stableKey}',
              ),
              index: index,
              child: child,
            );
          },
          physics: const BouncingScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        ),
      ),
    );
  }
}

class _SearchSurfaceMotion extends StatelessWidget {
  const _SearchSurfaceMotion({
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bool disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (disableAnimations) {
      return child;
    }

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: kFluidMotionCurve,
      builder: (BuildContext context, double value, Widget? child) {
        return Opacity(
          opacity: value,
          child: ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: value.clamp(0.001, 1),
              child: child,
            ),
          ),
        );
      },
      child: AnimatedSize(
        duration: const Duration(milliseconds: 260),
        curve: kFluidMotionCurve,
        alignment: Alignment.topCenter,
        child: child,
      ),
    );
  }
}

class _SearchResultItemMotion extends StatefulWidget {
  const _SearchResultItemMotion({
    super.key,
    required this.index,
    required this.child,
  });

  final int index;
  final Widget child;

  @override
  State<_SearchResultItemMotion> createState() =>
      _SearchResultItemMotionState();
}

class _SearchResultItemMotionState extends State<_SearchResultItemMotion>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<Offset> _offset;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    final CurvedAnimation curved = CurvedAnimation(
      parent: _controller,
      curve: kFluidMotionCurve,
    );
    _opacity = Tween<double>(begin: 0, end: 1).animate(curved);
    _offset = Tween<Offset>(
      begin: const Offset(0, 0.08),
      end: Offset.zero,
    ).animate(curved);

    final bool disableAnimations = WidgetsBinding
        .instance.platformDispatcher.accessibilityFeatures.disableAnimations;
    if (disableAnimations) {
      _controller.value = 1;
      return;
    }
    Future<void>.delayed(_staggerDelayFor(widget.index), () {
      if (mounted) {
        _controller.forward();
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Duration _staggerDelayFor(int index) {
    return Duration(milliseconds: index.clamp(0, 8) * 34);
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(
        position: _offset,
        child: widget.child,
      ),
    );
  }
}

class _MobileSearchEmptyState extends StatelessWidget {
  const _MobileSearchEmptyState({
    required this.text,
  });

  final String text;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.search_rounded,
              size: 46,
              color: palette.tertiaryText,
            ),
            const SizedBox(height: 14),
            Text(
              text,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: palette.secondaryText,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MobileSearchSourceCard extends StatelessWidget {
  const _MobileSearchSourceCard({
    required this.source,
    required this.articleCount,
    required this.unreadCount,
    required this.onTap,
  });

  final FeedSource source;
  final int articleCount;
  final int unreadCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          decoration: BoxDecoration(
            color: palette.panelBackground,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: palette.border.withValues(alpha: 0.82)),
          ),
          child: Row(
            children: <Widget>[
              _SearchSourceAvatar(iconUrl: source.iconUrl, size: 42),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      source.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      context.strings.sourceStats(articleCount, unreadCount),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: palette.secondaryText,
                            fontWeight: FontWeight.w500,
                          ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: palette.secondaryText,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileSearchArticleCard extends StatelessWidget {
  const _MobileSearchArticleCard({
    required this.result,
    required this.query,
    required this.onTap,
  });

  final GlobalSearchArticleResult result;
  final String query;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Article article = result.article;
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final ThemeData theme = Theme.of(context);
    final String snippet = _searchSnippetForArticle(
      article: article,
      query: query,
      fallback: context.strings.noReadableSummary,
    );

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
          decoration: BoxDecoration(
            color: palette.panelBackground,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: palette.border.withValues(alpha: 0.88)),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: palette.shadow.withValues(alpha: 0.045),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    article.isRead
                        ? Icons.circle_outlined
                        : Icons.circle_rounded,
                    size: 10,
                    color: article.isRead
                        ? palette.tertiaryText
                        : theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      result.sourceTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.secondaryText,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    _formatSearchDate(article.publishedAt),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.tertiaryText,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                article.title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w700,
                  height: 1.24,
                ),
              ),
              const SizedBox(height: 8),
              RichText(
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                text: TextSpan(
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: palette.secondaryText,
                    height: 1.52,
                  ),
                  children: _searchHighlightSpans(
                    text: snippet,
                    query: query,
                    highlightColor: theme.colorScheme.primary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopSearchResults extends StatelessWidget {
  const _DesktopSearchResults({
    required this.controller,
    required this.results,
    required this.entries,
    required this.scrollController,
    required this.itemKeys,
    required this.selectedIndex,
    required this.onSourceSelected,
    required this.onArticleSelected,
  });

  final ReaderController controller;
  final GlobalSearchResultSet results;
  final List<_SearchEntry> entries;
  final ScrollController scrollController;
  final List<GlobalKey> itemKeys;
  final int selectedIndex;
  final ValueChanged<FeedSource> onSourceSelected;
  final ValueChanged<Article> onArticleSelected;

  @override
  Widget build(BuildContext context) {
    if (results.isIdle || results.isEmpty) {
      return _DesktopSearchEmptyState(
        text: results.isIdle
            ? context.strings.globalSearchIdleHint
            : context.strings.globalSearchNoResults,
      );
    }

    final List<Widget> children = <Widget>[];
    for (int index = 0; index < entries.length; index += 1) {
      final _SearchEntry entry = entries[index];
      final FeedSource? source = entry.source;
      final GlobalSearchArticleResult? article = entry.article;
      if (source != null) {
        children.add(
          _SearchResultItemMotion(
            key:
                ValueKey<String>('desktop-${results.query}-${entry.stableKey}'),
            index: index,
            child: KeyedSubtree(
              key: itemKeys[index],
              child: _DesktopSearchSourceTile(
                source: source,
                articleCount: controller.articleCountForSource(source.id),
                unreadCount: controller.unreadCountForSource(source.id),
                selected: selectedIndex == index,
                onTap: () => onSourceSelected(source),
              ),
            ),
          ),
        );
      } else if (article != null) {
        children.add(
          _SearchResultItemMotion(
            key:
                ValueKey<String>('desktop-${results.query}-${entry.stableKey}'),
            index: index,
            child: KeyedSubtree(
              key: itemKeys[index],
              child: _DesktopSearchArticleTile(
                result: article,
                query: results.query,
                selected: selectedIndex == index,
                onTap: () => onArticleSelected(article.article),
              ),
            ),
          ),
        );
      }
    }

    return ListView(
      controller: scrollController,
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      children: children,
    );
  }
}

class _DesktopSearchEmptyState extends StatelessWidget {
  const _DesktopSearchEmptyState({
    required this.text,
  });

  final String text;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return SizedBox(
      height: 260,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.search_rounded,
              size: 58,
              color: palette.secondaryText,
            ),
            const SizedBox(height: 18),
            Text(
              text,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: palette.secondaryText,
                    fontWeight: FontWeight.w500,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopSearchSourceTile extends StatelessWidget {
  const _DesktopSearchSourceTile({
    required this.source,
    required this.articleCount,
    required this.unreadCount,
    required this.selected,
    required this.onTap,
  });

  final FeedSource source;
  final int articleCount;
  final int unreadCount;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 96),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
            decoration: BoxDecoration(
              color: selected ? palette.hover : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: <Widget>[
                _SearchSourceAvatar(iconUrl: source.iconUrl, size: 64),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        source.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        context.strings.sourceStats(articleCount, unreadCount),
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: palette.secondaryText,
                            ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Icon(
                  Icons.chevron_right_rounded,
                  color: palette.secondaryText,
                  size: 28,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopSearchArticleTile extends StatelessWidget {
  const _DesktopSearchArticleTile({
    required this.result,
    required this.query,
    required this.selected,
    required this.onTap,
  });

  final GlobalSearchArticleResult result;
  final String query;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final Article article = result.article;
    final TextStyle? snippetStyle = Theme.of(context)
        .textTheme
        .bodyMedium
        ?.copyWith(color: palette.secondaryText, height: 1.45);
    final String snippet = _searchSnippetForArticle(
      article: article,
      query: query,
      fallback: context.strings.noReadableSummary,
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: selected
                ? palette.hover
                : palette.panelBackground.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: palette.border.withValues(alpha: 0.76)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    article.isRead
                        ? Icons.circle_outlined
                        : Icons.circle_rounded,
                    size: 11,
                    color: article.isRead
                        ? palette.tertiaryText
                        : Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      result.sourceTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: palette.secondaryText,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    _formatSearchDate(article.publishedAt),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: palette.secondaryText,
                        ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                article.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      height: 1.28,
                    ),
              ),
              const SizedBox(height: 8),
              RichText(
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                text: TextSpan(
                  style: snippetStyle,
                  children: _searchHighlightSpans(
                    text: snippet,
                    query: query,
                    highlightColor: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _searchSnippetForArticle({
  required Article article,
  required String query,
  required String fallback,
}) {
  final String text = article.readerText.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (text.isEmpty) {
    return fallback;
  }

  final String normalizedQuery = query.trim().toLowerCase();
  if (normalizedQuery.isEmpty) {
    return text;
  }

  final int matchIndex = text.toLowerCase().indexOf(normalizedQuery);
  if (matchIndex < 0) {
    return text;
  }

  const int targetLength = 96;
  final int contextLength = targetLength - normalizedQuery.length;
  int start = matchIndex - (contextLength ~/ 2);
  if (start < 0) {
    start = 0;
  }
  int end = start + targetLength;
  if (end > text.length) {
    end = text.length;
    start = end - targetLength;
    if (start < 0) {
      start = 0;
    }
  }

  final String prefix = start > 0 ? '\u2026' : '';
  final String suffix = end < text.length ? '\u2026' : '';
  return '$prefix${text.substring(start, end).trim()}$suffix';
}

List<TextSpan> _searchHighlightSpans({
  required String text,
  required String query,
  required Color highlightColor,
}) {
  final String normalizedQuery = query.trim().toLowerCase();
  if (text.isEmpty || normalizedQuery.isEmpty) {
    return <TextSpan>[TextSpan(text: text)];
  }

  final String lowerText = text.toLowerCase();
  final List<TextSpan> spans = <TextSpan>[];
  int cursor = 0;
  while (cursor < text.length) {
    final int matchIndex = lowerText.indexOf(normalizedQuery, cursor);
    if (matchIndex < 0) {
      spans.add(TextSpan(text: text.substring(cursor)));
      break;
    }
    if (matchIndex > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, matchIndex)));
    }
    final int matchEnd = matchIndex + normalizedQuery.length;
    spans.add(
      TextSpan(
        text: text.substring(matchIndex, matchEnd),
        style: TextStyle(
          color: highlightColor,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    cursor = matchEnd;
  }
  return spans;
}

class _SearchSourceAvatar extends StatelessWidget {
  const _SearchSourceAvatar({
    required this.iconUrl,
    required this.size,
  });

  final String? iconUrl;
  final double size;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: palette.primarySoft,
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: NetworkImageBox(
        url: iconUrl,
        placeholderIcon: iconUrl == null
            ? Icons.rss_feed_rounded
            : Icons.public_rounded,
        iconColor: Theme.of(context).colorScheme.primary,
        iconSize: size * 0.46,
        decodeWidth: size,
      ),
    );
  }
}

class _DesktopSearchFooter extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Container(
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: palette.divider.withValues(alpha: 0.72)),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: <Widget>[
          const _Keycap(label: '\u2191'),
          const SizedBox(width: 6),
          const _Keycap(label: '\u2193'),
          const SizedBox(width: 14),
          Text(
            'Navigate',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: palette.secondaryText,
                  fontWeight: FontWeight.w600,
                ),
          ),
          const SizedBox(width: 22),
          const _Keycap(label: 'ESC'),
          const SizedBox(width: 10),
          Text(
            'Close',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: palette.secondaryText,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ),
    );
  }
}

String _formatSearchDate(DateTime dateTime) {
  final DateTime local = dateTime.toLocal();
  final String month = local.month.toString().padLeft(2, '0');
  final String day = local.day.toString().padLeft(2, '0');
  final String hour = local.hour.toString().padLeft(2, '0');
  final String minute = local.minute.toString().padLeft(2, '0');
  return '$month-$day $hour:$minute';
}

class _MobileHeaderSearchField extends StatelessWidget {
  const _MobileHeaderSearchField({
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.onClearOrClose,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final VoidCallback onClearOrClose;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final ThemeData theme = Theme.of(context);
    final TextStyle textStyle = theme.textTheme.bodyMedium?.copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w500,
          height: 1.2,
        ) ??
        const TextStyle(fontSize: 15, fontWeight: FontWeight.w500);

    return Container(
      height: 34,
      decoration: BoxDecoration(
        color: palette.canvasBackground,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(
          color: palette.border.withValues(alpha: 0.4),
          width: 0.8,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(10, 0, 6, 0),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.search_rounded,
            size: 20,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (BuildContext context, TextEditingValue value, _) {
                return Stack(
                  alignment: Alignment.centerLeft,
                  children: <Widget>[
                    if (value.text.isEmpty)
                      IgnorePointer(
                        child: Text(
                          hintText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textStyle.copyWith(
                            color: palette.tertiaryText,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    EditableText(
                      controller: controller,
                      focusNode: focusNode,
                      style: textStyle,
                      cursorColor: Theme.of(context).colorScheme.primary,
                      backgroundCursorColor: palette.tertiaryText,
                      selectionColor:
                          palette.primarySoft.withValues(alpha: 0.70),
                      maxLines: 1,
                      textInputAction: TextInputAction.search,
                    ),
                  ],
                );
              },
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (BuildContext context, TextEditingValue value, _) {
              return Tooltip(
                message: value.text.isEmpty ? 'Close search' : 'Clear search',
                child: IconButton(
                  visualDensity: VisualDensity.compact,
                  splashRadius: 18,
                  constraints:
                      const BoxConstraints.tightFor(width: 32, height: 32),
                  onPressed: onClearOrClose,
                  icon: Icon(
                    value.text.isEmpty
                        ? Icons.close_rounded
                        : Icons.backspace_outlined,
                    size: 18,
                    color: palette.secondaryText,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _MobileSearchBrandTrigger extends StatefulWidget {
  const _MobileSearchBrandTrigger({
    required this.enabled,
    required this.onOpen,
    required this.child,
  });

  final bool enabled;
  final VoidCallback? onOpen;
  final Widget child;

  @override
  State<_MobileSearchBrandTrigger> createState() =>
      _MobileSearchBrandTriggerState();
}

class _MobileSearchBrandTriggerState extends State<_MobileSearchBrandTrigger> {
  double _dragDistance = 0;
  bool _opened = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return widget.child;
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) {
        _dragDistance = 0;
        _opened = false;
      },
      onHorizontalDragUpdate: (DragUpdateDetails details) {
        if (_opened) {
          return;
        }
        _dragDistance += details.primaryDelta ?? 0;
        if (_dragDistance > 30) {
          _opened = true;
          widget.onOpen?.call();
        }
      },
      onHorizontalDragEnd: (_) {
        _dragDistance = 0;
        _opened = false;
      },
      child: widget.child,
    );
  }
}
