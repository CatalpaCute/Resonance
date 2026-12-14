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
import '../theme/app_dimens.dart';
import '../theme/app_theme.dart';
import '../utils/global_search.dart';
import 'views/add_source_view.dart';
import 'views/library_startup_view.dart';
import 'views/settings_view.dart';
import 'widgets/article_list_panel.dart';
import 'widgets/article_reader_panel.dart';
import 'widgets/desktop_smooth_scroll.dart';
import 'widgets/motion.dart';
import 'widgets/navigation_sidebar.dart';
import 'widgets/network_image_box.dart';
import 'widgets/onboarding_welcome_panel.dart';
import 'widgets/source_panel.dart';

final bool _useWindowsWindowChrome =
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
final bool _isNativeMobilePlatform = !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform.name == 'ohos');
const Duration _shellMotionDuration = Duration(milliseconds: 280);
const Curve _shellMotionCurve = Cubic(0.18, 0.92, 0.28, 1.0);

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
  bool _resizingListPane = false;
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
      initialPage: _phoneNavigationIndexFor(controller.currentRoute),
    );
    _mobileSearchController.addListener(_handleMobileSearchQueryChanged);
    controller.addListener(_handleControllerChanged);
    HardwareKeyboard.instance.addHandler(_handleHomeKeyboard);
    _syncControllerSnapshot();
  }

  @override
  void didUpdateWidget(covariant ReaderHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
      _syncControllerSnapshot();
    }
  }

  @override
  void dispose() {
    controller.removeListener(_handleControllerChanged);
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
        _isTextInputFocused() ||
        ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape &&
        _desktopReaderFocusMode) {
      setState(() {
        _desktopReaderFocusMode = false;
      });
      return true;
    }
    if (keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed) {
      return false;
    }
    if (event.character == '?' ||
        (event.logicalKey == LogicalKeyboardKey.slash &&
            keyboard.isShiftPressed)) {
      _showKeyboardShortcutsDialog();
      return true;
    }
    if (keyboard.isShiftPressed) {
      return false;
    }

    final LogicalKeyboardKey key = event.logicalKey;
    if (key == LogicalKeyboardKey.keyJ) {
      return _selectAdjacentDesktopArticle(1);
    }
    if (key == LogicalKeyboardKey.keyK) {
      return _selectAdjacentDesktopArticle(-1);
    }
    if (key == LogicalKeyboardKey.keyR) {
      unawaited(controller.refreshAllFeeds());
      return true;
    }
    final Article? selected = controller.selectedArticle;
    if (selected == null) {
      return false;
    }
    if (key == LogicalKeyboardKey.keyM) {
      unawaited(controller.toggleReadState(selected));
      return true;
    }
    if (key == LogicalKeyboardKey.keyS) {
      unawaited(controller.toggleStarred(selected));
      return true;
    }
    if (key == LogicalKeyboardKey.keyB) {
      unawaited(controller.toggleSavedForLater(selected));
      return true;
    }
    if (key == LogicalKeyboardKey.keyF) {
      setState(() {
        _desktopReaderFocusMode = !_desktopReaderFocusMode;
      });
      return true;
    }
    if (key == LogicalKeyboardKey.keyE) {
      unawaited(controller.toggleFullTextForArticle(selected));
      return true;
    }
    return false;
  }

  bool _isTextInputFocused() {
    final BuildContext? focusContext =
        FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) {
      return false;
    }
    return focusContext.widget is EditableText ||
        focusContext.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _selectAdjacentDesktopArticle(int delta) {
    final List<Article> articles = controller.visibleArticles;
    if (articles.isEmpty) {
      return false;
    }
    final String? currentId = controller.selectedArticleId;
    final int currentIndex = currentId == null
        ? -1
        : articles.indexWhere((Article item) => item.id == currentId);
    final int nextIndex = currentIndex < 0
        ? (delta > 0 ? 0 : articles.length - 1)
        : (currentIndex + delta).clamp(0, articles.length - 1);
    if (nextIndex == currentIndex) {
      return false;
    }
    final bool openInReaderRoute =
        controller.settings.desktopWorkspaceMode ==
            DesktopWorkspaceMode.focusedReader;
    controller.selectArticle(
      articles[nextIndex],
      openInReaderRoute: openInReaderRoute,
    );
    return true;
  }

  void _showKeyboardShortcutsDialog() {
    showFluidDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return const _KeyboardShortcutsDialog();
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

  void _selectPhoneNavigationIndex(int index) {
    _animatePhonePageTo(index);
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
    final AppRouteId route = _phoneNavigationRouteForIndex(index);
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
    final int targetIndex = _phoneNavigationIndexFor(controller.currentRoute);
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
      animation: controller,
      builder: (BuildContext context, _) {
        final ReaderPalette palette = AppTheme.paletteOf(context);

        return LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final bool compact = constraints.maxWidth < 980;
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
            final bool usePhoneBottomNavigation =
                _usePhoneBottomNavigation(constraints);
            final bool usePortraitMobileHome = usePhoneBottomNavigation ||
                _usePortraitMobileHome(context, constraints);
            final Color mobilePageBackground = _mobilePageBackgroundOf(context);
            final bool useFlatDesktopContentSurface = !compact &&
                controller.settings.desktopContentSurfaceMode ==
                    DesktopContentSurfaceMode.flat;
            final bool useDrawer =
                !usePhoneBottomNavigation && _useDrawer(constraints.maxWidth);
            final bool useRail =
                compact && !usePhoneBottomNavigation && !useDrawer;
            final bool showPhoneBottomNavigation =
                _showPhoneBottomNavigation(usePhoneBottomNavigation);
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
                _shouldInterceptCompactAndroidBack(compact);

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
                            ? _PhoneNavigationBar(
                                controller: controller,
                                selectedIndex: _phoneNavigationIndexFor(
                                  controller.currentRoute,
                                ),
                                onDestinationSelected:
                                    _selectPhoneNavigationIndex,
                              )
                            : null,
                        body: Stack(
                          children: <Widget>[
                            Positioned.fill(
                              child: Column(
                                children: <Widget>[
                                  _ShellHeader(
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
                                    onSettingsBack: () {
                                      setState(() {
                                        _settingsSubPageTitle = null;
                                      });
                                      _settingsKey.currentState
                                          ?.popToCategoryList();
                                    },
                                  ),
                                  Expanded(
                                    child: Row(
                                      children: <Widget>[
                                        if (!compact)
                                          NavigationSidebar(
                                            controller: controller,
                                            collapsed: controller.settings
                                                .desktopSidebarCollapsed,
                                            showCollapseToggle: true,
                                            onOpenSettings:
                                                _openDesktopSettings,
                                            onToggleCollapse: () {
                                              controller
                                                  .setDesktopSidebarCollapsed(
                                                !controller.settings
                                                    .desktopSidebarCollapsed,
                                              );
                                            },
                                          ),
                                        if (useRail)
                                          NavigationSidebar(
                                            controller: controller,
                                            collapsed: _compactRailCollapsed,
                                            showCollapseToggle: false,
                                          ),
                                        Expanded(
                                          child: AnimatedContainer(
                                            duration: _shellMotionDuration,
                                            curve: _shellMotionCurve,
                                            color: usePortraitMobileHome
                                                ? mobilePageBackground
                                                : palette.chromeBackground,
                                            padding: EdgeInsets.fromLTRB(
                                              usePortraitMobileHome
                                                  ? 0
                                                  : compact
                                                      ? 6
                                                      : 10,
                                              usePortraitMobileHome
                                                  ? 0
                                                  : compact
                                                      ? 6
                                                      : 6,
                                              usePortraitMobileHome
                                                  ? 0
                                                  : compact
                                                      ? 6
                                                      : controller.settings
                                                              .desktopSidebarCollapsed
                                                          ? 12
                                                          : 10,
                                              usePortraitMobileHome
                                                  ? 0
                                                  : compact
                                                      ? 6
                                                      : 10,
                                            ),
                                            child:
                                                TweenAnimationBuilder<double>(
                                              tween: Tween<double>(
                                                end: compact
                                                    ? 0
                                                    : controller.settings
                                                            .desktopSidebarCollapsed
                                                        ? 1
                                                        : 0,
                                              ),
                                              duration: _shellMotionDuration,
                                              curve: _shellMotionCurve,
                                              child: _MainCanvas(
                                                compact: compact,
                                                mobileRestyled:
                                                    usePortraitMobileHome,
                                                flatDesktopSurface:
                                                    useFlatDesktopContentSurface,
                                                child: Column(
                                                  children: <Widget>[
                                                    if (controller
                                                            .errorMessage !=
                                                        null)
                                                      _InlineBanner(
                                                        icon: Icons
                                                            .warning_amber_rounded,
                                                        text: controller
                                                            .errorMessage!,
                                                        kind: _BannerKind.error,
                                                        compact: compact,
                                                        onClose: controller
                                                            .clearError,
                                                      ),
                                                    if (controller
                                                            .statusMessage !=
                                                        null)
                                                      _InlineBanner(
                                                        icon:
                                                            Icons.sync_rounded,
                                                        text: controller
                                                            .statusMessage!,
                                                        kind: _BannerKind.info,
                                                        compact: compact,
                                                        onClose: controller
                                                            .clearStatus,
                                                      ),
                                                    if (controller.canCancelManualRefresh)
                                                      Align(
                                                        alignment: Alignment.centerRight,
                                                        child: TextButton.icon(
                                                          onPressed: controller.cancelManualRefresh,
                                                          icon: const Icon(Icons.stop_circle_outlined),
                                                          label: Text(context.strings.cancelRefresh),
                                                        ),
                                                      ),
                                                    Expanded(
                                                      child: showPhoneBottomNavigation
                                                          ? _buildPhonePagedWorkspace(
                                                              mobileRestyled:
                                                                  usePortraitMobileHome,
                                                            )
                                                          : FluidAnimatedSwitcher(
                                                              slideOffset: compact
                                                                  ? const Offset(
                                                                      0.045, 0)
                                                                  : const Offset(
                                                                      0.025, 0),
                                                              child:
                                                                  KeyedSubtree(
                                                                key: ValueKey<
                                                                    String>(
                                                                  _bodyTransitionSignature(
                                                                    compact:
                                                                        compact,
                                                                    mobileRestyled:
                                                                        usePortraitMobileHome,
                                                                  ),
                                                                ),
                                                                child:
                                                                    _buildBody(
                                                                  context,
                                                                  compact:
                                                                      compact,
                                                                  mobileRestyled:
                                                                      usePortraitMobileHome,
                                                                ),
                                                              ),
                                                            ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              builder: (
                                                BuildContext context,
                                                double value,
                                                Widget? child,
                                              ) {
                                                return Transform.translate(
                                                  offset: Offset(
                                                    compact ? 0 : value * 4,
                                                    0,
                                                  ),
                                                  child: child,
                                                );
                                              },
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (!compact)
                              Positioned.fill(
                                child: IgnorePointer(
                                  ignoring: !_desktopSettingsOpen,
                                  child: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 420),
                                    reverseDuration: const Duration(
                                      milliseconds: 300,
                                    ),
                                    switchInCurve: const Cubic(
                                      0.2,
                                      0.9,
                                      0.24,
                                      1,
                                    ),
                                    switchOutCurve: const Cubic(
                                      0.32,
                                      0,
                                      0.67,
                                      0,
                                    ),
                                    layoutBuilder: (
                                      Widget? currentChild,
                                      List<Widget> previousChildren,
                                    ) {
                                      return Stack(
                                        fit: StackFit.expand,
                                        children: <Widget>[
                                          ...previousChildren,
                                          ?currentChild,
                                        ],
                                      );
                                    },
                                    transitionBuilder: (
                                      Widget child,
                                      Animation<double> animation,
                                    ) {
                                      final Animation<double> fade =
                                          CurvedAnimation(
                                        parent: animation,
                                        curve: const Interval(0.0, 0.88),
                                      );
                                      final Animation<double> scale =
                                          Tween<double>(
                                        begin: 0.965,
                                        end: 1,
                                      ).animate(
                                        CurvedAnimation(
                                          parent: animation,
                                          curve: const Cubic(
                                            0.2,
                                            0.9,
                                            0.24,
                                            1,
                                          ),
                                        ),
                                      );
                                      final Animation<Offset> slide =
                                          Tween<Offset>(
                                        begin: const Offset(0, 0.028),
                                        end: Offset.zero,
                                      ).animate(
                                        CurvedAnimation(
                                          parent: animation,
                                          curve: const Cubic(
                                            0.2,
                                            0.9,
                                            0.24,
                                            1,
                                          ),
                                        ),
                                      );
                                      final Animation<double> blurLift =
                                          Tween<double>(
                                        begin: 0.992,
                                        end: 1,
                                      ).animate(
                                        CurvedAnimation(
                                          parent: animation,
                                          curve: const Interval(0.18, 1.0),
                                        ),
                                      );

                                      return FadeTransition(
                                        opacity: fade,
                                        child: SlideTransition(
                                          position: slide,
                                          child: ScaleTransition(
                                            scale: scale,
                                            child: ScaleTransition(
                                              scale: blurLift,
                                              child: child,
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                    child: _desktopSettingsOpen
                                        ? SettingsView(
                                            key: const ValueKey<String>(
                                              'desktop-settings-overlay',
                                            ),
                                            controller: controller,
                                            onClose: _closeDesktopSettings,
                                          )
                                        : const SizedBox.shrink(
                                            key: ValueKey<String>(
                                              'desktop-settings-empty',
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                          ],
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

  bool _useDrawer(double width) {
    if (width >= 980) {
      return false;
    }
    switch (controller.settings.mobileSidebarMode) {
      case MobileSidebarMode.drawer:
        return true;
      case MobileSidebarMode.rail:
        return false;
      case MobileSidebarMode.adaptive:
        return width < 720;
    }
  }

  bool _usePhoneBottomNavigation(BoxConstraints constraints) {
    return _isNativeMobilePlatform && constraints.maxWidth < 600;
  }

  bool _showPhoneBottomNavigation(bool usePhoneBottomNavigation) {
    return usePhoneBottomNavigation &&
        !(controller.currentRoute == AppRouteId.readerDetail &&
            controller.compactReaderOpen);
  }

  AppRouteId _phoneNavigationRouteForIndex(int index) {
    switch (index) {
      case 0:
        return AppRouteId.allArticles;
      case 1:
        return AppRouteId.bookmarks;
      case 2:
        return AppRouteId.discoverAddSource;
      case 3:
        return AppRouteId.settings;
      default:
        return AppRouteId.allArticles;
    }
  }

  int _phoneNavigationIndexFor(AppRouteId route) {
    switch (route) {
      case AppRouteId.bookmarks:
        return 1;
      case AppRouteId.discoverAddSource:
        return 2;
      case AppRouteId.settings:
        return 3;
      case AppRouteId.allArticles:
      case AppRouteId.sources:
      case AppRouteId.sourceDetail:
      case AppRouteId.readerDetail:
        return 0;
    }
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

  bool _usePortraitMobileHome(
    BuildContext context,
    BoxConstraints constraints,
  ) {
    if (!_isNativeMobilePlatform || constraints.maxWidth >= 980) {
      return false;
    }
    return MediaQuery.orientationOf(context) == Orientation.portrait;
  }

  bool _useCompactMultiPaneWorkspace() {
    return controller.settings.mobileWorkspaceMode ==
            MobileWorkspaceMode.multiPane &&
        (controller.currentRoute == AppRouteId.allArticles ||
            controller.currentRoute == AppRouteId.bookmarks);
  }

  bool _useDesktopFocusedReader() {
    return controller.settings.desktopWorkspaceMode ==
            DesktopWorkspaceMode.focusedReader &&
        (controller.currentRoute == AppRouteId.allArticles ||
            controller.currentRoute == AppRouteId.bookmarks ||
            controller.currentRoute == AppRouteId.readerDetail);
  }

  Widget _buildBody(
    BuildContext context, {
    required bool compact,
    required bool mobileRestyled,
  }) {
    final bool useCompactMultiPane = compact && _useCompactMultiPaneWorkspace();
    final bool useDesktopFocusedReader = !compact && _useDesktopFocusedReader();

    switch (controller.currentRoute) {
      case AppRouteId.discoverAddSource:
        return AddSourceView(controller: controller);
      case AppRouteId.settings:
        return SettingsView(
          key: _settingsKey,
          controller: controller,
          onSubPageChanged: (String? title) {
            setState(() {
              _settingsSubPageTitle = title;
            });
          },
        );
      case AppRouteId.readerDetail:
        if (compact) {
          return _buildCompactWorkspace(mobileRestyled: mobileRestyled);
        }
        if (useDesktopFocusedReader) {
          return ArticleReaderPanel(
            controller: controller,
            compact: false,
            onBack: controller.closeReaderRoute,
          );
        }
        return ArticleReaderPanel(
          controller: controller,
          compact: compact,
          onBack: controller.closeReaderRoute,
        );
      case AppRouteId.allArticles:
      case AppRouteId.sources:
      case AppRouteId.sourceDetail:
      case AppRouteId.bookmarks:
        if (!compact) {
          return useDesktopFocusedReader
              ? _buildDesktopFocusedWorkspace()
              : _buildDesktopWorkspace();
        }
        return useCompactMultiPane
            ? _buildCompactMultiPaneWorkspace()
            : _buildCompactWorkspace(mobileRestyled: mobileRestyled);
    }
  }

  String _bodyTransitionSignature({
    required bool compact,
    required bool mobileRestyled,
  }) {
    final String layoutMode = compact
        ? controller.settings.mobileWorkspaceMode.name
        : controller.settings.desktopWorkspaceMode.name;
    final bool compactReaderWorkspace = compact &&
        controller.settings.mobileWorkspaceMode ==
            MobileWorkspaceMode.singlePane &&
        (controller.currentRoute == AppRouteId.allArticles ||
            controller.currentRoute == AppRouteId.readerDetail);
    final String route = compactReaderWorkspace
        ? 'compact_reader_workspace'
        : controller.currentRoute.storageValue;
    return <String>[
      route,
      compact ? 'compact' : 'desktop',
      mobileRestyled ? 'mobile_portrait' : 'regular',
      layoutMode,
    ].join('|');
  }

  Widget _buildDesktopWorkspace() {
    if (controller.isFirstLaunchEmptyLibrary &&
        controller.currentRoute == AppRouteId.allArticles) {
      return _WorkspacePane(
        child: OnboardingWelcomePanel(
          controller: controller,
          compact: false,
        ),
      );
    }
    final bool focusMode =
        _desktopReaderFocusMode && controller.selectedArticle != null;
    return Row(
      children: <Widget>[
        ClipRect(
          child: AnimatedContainer(
            duration: kFluidMotionDuration,
            curve: kFluidMotionCurve,
            width: focusMode ? 0 : 248,
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: 248,
              maxWidth: 248,
              child: AnimatedOpacity(
                opacity: focusMode ? 0 : 1,
                duration: kFluidMotionFastDuration,
                curve: kFluidMotionCurve,
                child: IgnorePointer(
                  ignoring: focusMode,
                  child: _WorkspacePane(
                    showTrailingDivider: true,
                    child: SourcePanel(controller: controller, compact: false),
                  ),
                ),
              ),
            ),
          ),
        ),
        ClipRect(
          child: AnimatedContainer(
            duration: _resizingListPane ? Duration.zero : kFluidMotionDuration,
            curve: kFluidMotionCurve,
            width: focusMode ? 0 : controller.articleListPaneWidth,
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: controller.articleListPaneWidth,
              maxWidth: controller.articleListPaneWidth,
              child: AnimatedOpacity(
                opacity: focusMode ? 0 : 1,
                duration: kFluidMotionFastDuration,
                curve: kFluidMotionCurve,
                child: IgnorePointer(
                  ignoring: focusMode,
                  child: _WorkspacePane(
                    showTrailingDivider: true,
                    child:
                        ArticleListPanel(controller: controller, compact: false),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (!focusMode)
          MouseRegion(
            cursor: SystemMouseCursors.resizeColumn,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (_) {
                setState(() {
                  _resizingListPane = true;
                });
              },
              onHorizontalDragUpdate: (DragUpdateDetails details) {
                controller.setArticleListPaneWidth(
                  controller.articleListPaneWidth + details.delta.dx,
                );
              },
              onHorizontalDragEnd: (_) {
                setState(() {
                  _resizingListPane = false;
                });
              },
              onHorizontalDragCancel: () {
                setState(() {
                  _resizingListPane = false;
                });
              },
              child: const SizedBox(
                width: 10,
                child: Center(child: _ResizeHandle()),
              ),
            ),
          ),
        Expanded(
          child: _WorkspacePane(
            child: ArticleReaderPanel(
              controller: controller,
              compact: false,
              focusMode: focusMode,
              onToggleFocusMode: () {
                setState(() {
                  _desktopReaderFocusMode = !_desktopReaderFocusMode;
                });
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDesktopFocusedWorkspace() {
    if (controller.isFirstLaunchEmptyLibrary &&
        controller.currentRoute == AppRouteId.allArticles) {
      return _WorkspacePane(
        child: OnboardingWelcomePanel(
          controller: controller,
          compact: false,
        ),
      );
    }
    return Row(
      children: <Widget>[
        SizedBox(
          width: 248,
          child: _WorkspacePane(
            showTrailingDivider: true,
            child: SourcePanel(controller: controller, compact: false),
          ),
        ),
        Expanded(
          child: _WorkspacePane(
            child: ArticleListPanel(controller: controller, compact: false),
          ),
        ),
      ],
    );
  }

  Widget _buildCompactWorkspace({required bool mobileRestyled}) {
    if (controller.currentRoute == AppRouteId.allArticles ||
        controller.currentRoute == AppRouteId.readerDetail) {
      if (_showMobileSearchResults &&
          controller.currentRoute == AppRouteId.allArticles) {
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
      // Keep the compact home list alive while the reader opens on top of it,
      // so Android back can return to the exact previous scroll position.
      return _CompactReaderDeck(
        showReader:
            controller.compactReaderOpen && controller.selectedArticle != null,
        list: ArticleListPanel(
          controller: controller,
          compact: true,
          animateEntrance: false,
          mobileRestyled: mobileRestyled,
          scrollController: _compactHomeListController,
          topContent: CompactSourceFilterHeader(
            controller: controller,
            mobileRestyled: mobileRestyled,
            expanded: _compactFilterExpanded,
            onExpandedChanged: (bool value) {
              setState(() {
                _compactFilterExpanded = value;
              });
            },
          ),
        ),
        reader: ArticleReaderPanel(
          controller: controller,
          compact: true,
          // Keep the deck slide as the main page motion, but still allow the
          // reader body itself to replay its light entrance so opening an
          // article doesn't feel like an instant hard swap.
          animateEntrance: true,
          onBack: controller.closeCompactReader,
        ),
      );
    }
    if (controller.currentRoute == AppRouteId.bookmarks) {
      if (_showMobileSearchResults) {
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
      return ArticleListPanel(
        controller: controller,
        compact: true,
        mobileRestyled: mobileRestyled,
        topContent: mobileRestyled
            ? CompactBookmarkFilterHeader(controller: controller)
            : null,
        scrollController: _compactBookmarksListController,
      );
    }
    return ArticleListPanel(
      controller: controller,
      compact: true,
      mobileRestyled: mobileRestyled,
    );
  }

  Widget _buildPhonePagedWorkspace({required bool mobileRestyled}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _syncPhonePageWithRoute();
      }
    });

    return PageView(
      controller: _phonePageController,
      physics: const PageScrollPhysics(parent: BouncingScrollPhysics()),
      onPageChanged: _handlePhonePageChanged,
      children: <Widget>[
        _KeepAlivePhonePage(
          child: _buildPhoneHomePage(mobileRestyled: mobileRestyled),
        ),
        _KeepAlivePhonePage(
          child: _buildPhoneBookmarksPage(mobileRestyled: mobileRestyled),
        ),
        _KeepAlivePhonePage(
          child: AddSourceView(controller: controller),
        ),
        _KeepAlivePhonePage(
          child: SettingsView(
            key: _settingsKey,
            controller: controller,
            onSubPageChanged: (String? title) {
              setState(() {
                _settingsSubPageTitle = title;
              });
            },
          ),
        ),
      ],
    );
  }

  Widget _buildPhoneHomePage({required bool mobileRestyled}) {
    if (_showMobileSearchResults &&
        controller.currentRoute == AppRouteId.allArticles) {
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

    return _CompactReaderDeck(
      showReader: false,
      list: ArticleListPanel(
        controller: controller,
        compact: true,
        mobileRestyled: mobileRestyled,
        scrollController: _compactHomeListController,
        routeOverride: AppRouteId.allArticles,
        articlesOverride: controller.visibleArticlesForRoute(AppRouteId.allArticles),
        routeTitleOverride: context.strings.routeTitle(AppRouteId.allArticles),
        topContent: CompactSourceFilterHeader(
          controller: controller,
          mobileRestyled: mobileRestyled,
          expanded: _compactFilterExpanded,
          onExpandedChanged: (bool value) {
            setState(() {
              _compactFilterExpanded = value;
            });
          },
        ),
      ),
      reader: const SizedBox.shrink(),
    );
  }

  Widget _buildPhoneBookmarksPage({required bool mobileRestyled}) {
    if (_showMobileSearchResults &&
        controller.currentRoute == AppRouteId.bookmarks) {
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

    return ArticleListPanel(
      controller: controller,
      compact: true,
      mobileRestyled: mobileRestyled,
      routeOverride: AppRouteId.bookmarks,
      articlesOverride: controller.visibleArticlesForRoute(AppRouteId.bookmarks),
      routeTitleOverride: context.strings.routeTitle(
        AppRouteId.bookmarks,
        bookmarkFilter: controller.bookmarkFilter,
      ),
      topContent: mobileRestyled
          ? CompactBookmarkFilterHeader(controller: controller)
          : null,
      scrollController: _compactBookmarksListController,
    );
  }

  Widget _buildCompactMultiPaneWorkspace() {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        const double leftPaneWidth = 248;
        const double resizeHandleWidth = 10;
        const double minimumReaderPaneWidth = 420;
        final double minimumWorkspaceWidth = leftPaneWidth +
            controller.articleListPaneWidth +
            resizeHandleWidth +
            minimumReaderPaneWidth;
        final double workspaceWidth =
            constraints.maxWidth < minimumWorkspaceWidth
                ? minimumWorkspaceWidth
                : constraints.maxWidth;

        // Reuse the desktop workspace as-is, but wrap it in a horizontal
        // canvas so mobile users can opt into the same multi-pane workflow
        // without introducing a second implementation to maintain.
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: workspaceWidth,
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: leftPaneWidth,
                  child: _WorkspacePane(
                    showTrailingDivider: true,
                    child: SourcePanel(controller: controller, compact: false),
                  ),
                ),
                SizedBox(
                  width: controller.articleListPaneWidth,
                  child: _WorkspacePane(
                    showTrailingDivider: true,
                    child: ArticleListPanel(
                        controller: controller, compact: false),
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragUpdate: (DragUpdateDetails details) {
                    controller.setArticleListPaneWidth(
                      controller.articleListPaneWidth + details.delta.dx,
                    );
                  },
                  child: const SizedBox(
                    width: resizeHandleWidth,
                    child: Center(child: _ResizeHandle()),
                  ),
                ),
                Expanded(
                  child: _WorkspacePane(
                    child: ArticleReaderPanel(
                      controller: controller,
                      compact: false,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  bool _shouldInterceptCompactAndroidBack(bool compact) {
    if (!compact || kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }

    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      return true;
    }
    if (_mobileSearchActive &&
        (controller.currentRoute == AppRouteId.allArticles ||
            controller.currentRoute == AppRouteId.bookmarks)) {
      return true;
    }
    if (controller.currentRoute == AppRouteId.allArticles &&
        _compactFilterExpanded) {
      return true;
    }
    if (controller.currentRoute == AppRouteId.readerDetail &&
        controller.compactReaderOpen) {
      return true;
    }
    if (controller.currentRoute != AppRouteId.allArticles) {
      return true;
    }
    if (controller.activeSourceId != null || controller.showOnlyUnread) {
      return true;
    }
    return false;
  }

  Future<void> _handleCompactBack() async {
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      Navigator.of(context).pop();
      return;
    }

    if (_mobileSearchActive &&
        (controller.currentRoute == AppRouteId.allArticles ||
            controller.currentRoute == AppRouteId.bookmarks)) {
      _closeMobileSearch();
      return;
    }

    if (controller.currentRoute == AppRouteId.allArticles &&
        _compactFilterExpanded) {
      setState(() {
        _compactFilterExpanded = false;
      });
      return;
    }

    if (controller.currentRoute == AppRouteId.readerDetail &&
        controller.compactReaderOpen) {
      controller.closeCompactReader();
      return;
    }

    if (controller.currentRoute == AppRouteId.settings &&
        _settingsSubPageTitle != null) {
      setState(() {
        _settingsSubPageTitle = null;
      });
      _settingsKey.currentState?.popToCategoryList();
      return;
    }

    if (controller.currentRoute != AppRouteId.allArticles) {
      controller.setCurrentRoute(AppRouteId.allArticles);
      return;
    }

    if (controller.activeSourceId != null) {
      controller.clearSourceFilter();
      return;
    }

    if (controller.showOnlyUnread) {
      await controller.setShowOnlyUnread(false);
    }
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

class _CompactReaderDeck extends StatelessWidget {
  const _CompactReaderDeck({
    required this.showReader,
    required this.list,
    required this.reader,
  });

  final bool showReader;
  final Widget list;
  final Widget reader;

  @override
  Widget build(BuildContext context) {
    final bool disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final Duration duration =
        disableAnimations ? Duration.zero : kFluidMotionDuration;

    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: AnimatedSlide(
            duration: duration,
            curve: kFluidMotionCurve,
            offset: showReader ? const Offset(-0.16, 0) : Offset.zero,
            child: AnimatedOpacity(
              duration: duration,
              curve: kFluidMotionCurve,
              opacity: showReader ? 0.6 : 1.0,
              child: IgnorePointer(
                ignoring: showReader,
                child: TickerMode(
                  enabled: !showReader,
                  child: list,
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedContainer(
              duration: duration,
              curve: kFluidMotionCurve,
              color: showReader
                  ? Colors.black.withValues(alpha: 0.16)
                  : Colors.transparent,
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !showReader,
            child: AnimatedSlide(
              duration: duration,
              curve: kFluidMotionCurve,
              offset: showReader ? Offset.zero : const Offset(1.02, 0),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: _mobilePageBackgroundOf(context),
                  boxShadow: <BoxShadow>[
                    if (showReader)
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.16),
                        blurRadius: 24,
                        spreadRadius: -2,
                        offset: const Offset(-6, 0),
                      ),
                  ],
                ),
                child: TickerMode(
                  enabled: showReader,
                  child: reader,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _KeepAlivePhonePage extends StatefulWidget {
  const _KeepAlivePhonePage({
    required this.child,
  });

  final Widget child;

  @override
  State<_KeepAlivePhonePage> createState() => _KeepAlivePhonePageState();
}

class _KeepAlivePhonePageState extends State<_KeepAlivePhonePage>
    with AutomaticKeepAliveClientMixin<_KeepAlivePhonePage> {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _PhoneNavigationBar extends StatelessWidget {
  const _PhoneNavigationBar({
    required this.controller,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  final ReaderController controller;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final AppStrings strings = context.strings;

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: palette.divider.withValues(alpha: 0.72)),
        ),
      ),
      child: NavigationBar(
        selectedIndex: selectedIndex,
        maintainBottomViewPadding: true,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: <NavigationDestination>[
          NavigationDestination(
            icon: const Icon(Icons.home_outlined),
            selectedIcon: const Icon(Icons.home_rounded),
            label: strings.homeTab,
          ),
          NavigationDestination(
            icon: const Icon(Icons.bookmark_border_rounded),
            selectedIcon: const Icon(Icons.bookmark_rounded),
            label: strings.bookmarksTab,
          ),
          NavigationDestination(
            icon: const Icon(Icons.format_list_bulleted_rounded),
            selectedIcon: const Icon(Icons.format_list_bulleted_rounded),
            label: strings.subscriptionsTab,
          ),
          NavigationDestination(
            icon: const Icon(Icons.settings_outlined),
            selectedIcon: const Icon(Icons.settings_rounded),
            label: strings.settingsTab,
          ),
        ],
        onDestinationSelected: onDestinationSelected,
      ),
    );
  }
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
    final double headerHeight = compact ? 48 : 40;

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
            duration: _shellMotionDuration,
            curve: _shellMotionCurve,
            offset: compact && mobileSearchActive && mobileSearchEnabled
                ? const Offset(-0.08, 0)
                : Offset.zero,
            child: AnimatedOpacity(
              duration: _shellMotionDuration,
              curve: _shellMotionCurve,
              opacity:
                  compact && mobileSearchActive && mobileSearchEnabled ? 0 : 1,
              child: IgnorePointer(
                ignoring: compact && mobileSearchActive && mobileSearchEnabled,
                child: Row(
                  children: <Widget>[
                    if (compact)
                      Padding(
                        padding: EdgeInsets.only(
                          left: mobileRestyled ? 10 : 8,
                          right: mobileRestyled ? 6 : 4,
                        ),
                        // Keep the compact leading slot aligned with the older,
                        // more stable layout so non-reader pages don't shift the
                        // brand mark or title baseline unexpectedly.
                        child: compactReading || compactSettings
                            ? IconButton(
                                onPressed: compactReading
                                    ? controller.closeCompactReader
                                    : onSettingsBack,
                                icon: const Icon(Icons.arrow_back_rounded),
                                splashRadius: 18,
                                tooltip: MaterialLocalizations.of(context)
                                    .backButtonTooltip,
                              )
                            : showSidebarToggle
                                ? _HeaderSidebarToggle(
                                    collapsed: sidebarCollapsed,
                                    onTap: onSidebarToggle,
                                  )
                                : showMenuButton
                                    ? IconButton(
                                        onPressed: onMenuPressed,
                                        icon: const Icon(Icons.menu_rounded),
                                        splashRadius: 18,
                                        tooltip: strings.subscriptionManagement,
                                      )
                                    : SizedBox(width: mobileRestyled ? 6 : 4),
                      )
                    else
                      const SizedBox(width: 12),
                    if (!compact)
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Row(
                          children: <Widget>[
                            const _BrandMark(compact: false),
                            if (showSidebarToggle) ...<Widget>[
                              const SizedBox(width: 10),
                              _HeaderSidebarToggle(
                                collapsed: sidebarCollapsed,
                                onTap: onSidebarToggle,
                              ),
                            ],
                          ],
                        ),
                      ),
                    Expanded(
                      child: compact
                          ? AnimatedSwitcher(
                              duration: _shellMotionDuration,
                              switchInCurve: _shellMotionCurve,
                              switchOutCurve: _shellMotionCurve,
                              transitionBuilder:
                                  (Widget child, Animation<double> anim) {
                                return FadeTransition(
                                  opacity: anim,
                                  child: SlideTransition(
                                    position: Tween<Offset>(
                                      begin: const Offset(0, 0.15),
                                      end: Offset.zero,
                                    ).animate(anim),
                                    child: child,
                                  ),
                                );
                              },
                              child: compactReading
                                  ? _MobileReaderHeaderTitle(
                                      key: const ValueKey<String>(
                                        'mobile-reader',
                                      ),
                                      controller: controller,
                                      article: selectedArticle,
                                      strings: strings,
                                      mobileRestyled: mobileRestyled,
                                    )
                                  : compactSettings
                                      ? _MobileHeaderTitle(
                                          key: const ValueKey<String>(
                                            'mobile-settings',
                                          ),
                                          controller: controller,
                                          strings: strings,
                                          mobileRestyled: mobileRestyled,
                                          routeTitleOverride:
                                              settingsSubPageTitle,
                                        )
                                      : _MobileHeaderTitle(
                                          key: const ValueKey<String>(
                                            'mobile-title',
                                          ),
                                          controller: controller,
                                          strings: strings,
                                          mobileRestyled: mobileRestyled,
                                          searchEnabled: mobileSearchEnabled,
                                          onSearchOpen: onMobileSearchOpen,
                                        ),
                            )
                          : Stack(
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
                                                    color:
                                                        palette.secondaryText,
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
                    if (compact && !compactReading)
                      AnimatedSwitcher(
                        duration: _shellMotionDuration,
                        switchInCurve: _shellMotionCurve,
                        switchOutCurve: _shellMotionCurve,
                        child: mobileSearchActive && mobileSearchEnabled
                            ? const SizedBox(
                                key: ValueKey<String>(
                                  'mobile-search-stat-hidden',
                                ),
                                width: 12,
                              )
                            : Padding(
                                key: const ValueKey<String>('mobile-stat'),
                                padding: EdgeInsets.only(
                                  right: mobileRestyled ? 12 : 10,
                                ),
                                child: _CompactStat(
                                  mobileRestyled: mobileRestyled,
                                  text: strings.unreadCountStat(
                                    controller.totalUnreadCount,
                                  ),
                                ),
                              ),
                      )
                    else if (compact && compactReading)
                      const SizedBox(width: 12),
                    if (_useWindowsWindowChrome && !compact)
                      _WindowActions(brightness: Theme.of(context).brightness)
                    else if (!compact)
                      const SizedBox(width: 10),
                  ],
                ),
              ),
            ),
          ),
          if (compact && mobileSearchEnabled)
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !mobileSearchActive,
                child: AnimatedSlide(
                  duration: _shellMotionDuration,
                  curve: _shellMotionCurve,
                  offset:
                      mobileSearchActive ? Offset.zero : const Offset(0.08, 0),
                  child: AnimatedOpacity(
                    duration: _shellMotionDuration,
                    curve: _shellMotionCurve,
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
}

class _BrandMark extends StatelessWidget {
  const _BrandMark({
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
        style: (mobileRestyled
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

class _MobileHeaderTitle extends StatelessWidget {
  const _MobileHeaderTitle({
    super.key,
    required this.controller,
    required this.strings,
    required this.mobileRestyled,
    this.routeTitleOverride,
    this.searchEnabled = false,
    this.onSearchOpen,
  });

  final ReaderController controller;
  final AppStrings strings;
  final bool mobileRestyled;
  final String? routeTitleOverride;
  final bool searchEnabled;
  final VoidCallback? onSearchOpen;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Row(
      children: <Widget>[
        _MobileSearchBrandTrigger(
          enabled: searchEnabled,
          onOpen: onSearchOpen,
          child: _BrandMark(compact: true, mobileRestyled: mobileRestyled),
        ),
        SizedBox(width: mobileRestyled ? 12 : 8),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                routeTitleOverride ?? controller.currentRouteTitle,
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
          ),
        ),
      ],
    );
  }
}

class _MobileReaderHeaderTitle extends StatelessWidget {
  const _MobileReaderHeaderTitle({
    super.key,
    required this.controller,
    required this.article,
    required this.strings,
    required this.mobileRestyled,
  });

  final ReaderController controller;
  final Article article;
  final AppStrings strings;
  final bool mobileRestyled;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final String sourceTitle = controller.sourceTitleForArticle(article);

    return Row(
      children: <Widget>[
        _MobileHeaderSourceAvatar(
          iconUrl: controller.sourceIconForArticle(article),
          mobileRestyled: mobileRestyled,
        ),
        SizedBox(width: mobileRestyled ? 12 : 8),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                article.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontSize: mobileRestyled ? 16 : null,
                      fontWeight: FontWeight.w600,
                      height: 1.15,
                    ),
              ),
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

class _CompactStat extends StatelessWidget {
  const _CompactStat({
    required this.mobileRestyled,
    required this.text,
  });

  final bool mobileRestyled;
  final String text;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Container(
      padding: mobileRestyled
          ? const EdgeInsets.symmetric(horizontal: 14, vertical: 9)
          : const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: mobileRestyled
            ? _mobilePageBackgroundOf(context)
            : palette.panelBackground,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: palette.border),
      ),
      child: Text(
        text,
        style: mobileRestyled
            ? Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                )
            : Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

class _HeaderSidebarToggle extends StatelessWidget {
  const _HeaderSidebarToggle({
    required this.collapsed,
    required this.onTap,
  });

  final bool collapsed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return Tooltip(
      message: collapsed ? 'Expand sidebar' : 'Collapse sidebar',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: AnimatedContainer(
            duration: _shellMotionDuration,
            curve: _shellMotionCurve,
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: palette.panelBackground,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: palette.border),
            ),
            alignment: Alignment.center,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: collapsed ? 1 : 0),
              duration: _shellMotionDuration,
              curve: _shellMotionCurve,
              builder: (BuildContext context, double value, Widget? child) {
                return Transform.scale(
                  scale: 0.96 + (value * 0.04),
                  child: _PanelToggleGlyph(
                    collapsed: value >= 0.5,
                    color: palette.secondaryText,
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _PanelToggleGlyph extends StatelessWidget {
  const _PanelToggleGlyph({
    required this.collapsed,
    required this.color,
  });

  final bool collapsed;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(15, 15),
      painter: _PanelToggleGlyphPainter(
        color: color,
        collapsed: collapsed,
      ),
    );
  }
}

class _PanelToggleGlyphPainter extends CustomPainter {
  const _PanelToggleGlyphPainter({
    required this.color,
    required this.collapsed,
  });

  final Color color;
  final bool collapsed;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final RRect panel = RRect.fromRectAndRadius(
      Rect.fromLTWH(1.2, 1.4, size.width - 2.4, size.height - 2.8),
      const Radius.circular(2.4),
    );
    canvas.drawRRect(panel, stroke);

    final double dividerX = collapsed ? 5.2 : 9.8;
    canvas.drawLine(
      Offset(dividerX, 3),
      Offset(dividerX, size.height - 3),
      stroke,
    );

    final Path arrow = Path();
    if (collapsed) {
      arrow
        ..moveTo(8.3, size.height / 2)
        ..lineTo(11.1, 5.2)
        ..moveTo(8.3, size.height / 2)
        ..lineTo(11.1, size.height - 5.2);
    } else {
      arrow
        ..moveTo(6.9, size.height / 2)
        ..lineTo(4.1, 5.2)
        ..moveTo(6.9, size.height / 2)
        ..lineTo(4.1, size.height - 5.2);
    }
    canvas.drawPath(arrow, stroke);
  }

  @override
  bool shouldRepaint(covariant _PanelToggleGlyphPainter other) {
    return other.color != color || other.collapsed != collapsed;
  }
}

class _WindowActions extends StatefulWidget {
  const _WindowActions({
    required this.brightness,
  });

  final Brightness brightness;

  @override
  State<_WindowActions> createState() => _WindowActionsState();
}

class _WindowActionsState extends State<_WindowActions> with WindowListener {
  bool _isMaximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _syncState();
  }

  Future<void> _syncState() async {
    _isMaximized = await windowManager.isMaximized();
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() {
    setState(() {
      _isMaximized = true;
    });
  }

  @override
  void onWindowUnmaximize() {
    setState(() {
      _isMaximized = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        WindowCaptionButton.minimize(
          brightness: widget.brightness,
          onPressed: () => windowManager.minimize(),
        ),
        _isMaximized
            ? WindowCaptionButton.unmaximize(
                brightness: widget.brightness,
                onPressed: () => windowManager.unmaximize(),
              )
            : WindowCaptionButton.maximize(
                brightness: widget.brightness,
                onPressed: () => windowManager.maximize(),
              ),
        WindowCaptionButton.close(
          brightness: widget.brightness,
          onPressed: () => windowManager.close(),
        ),
      ],
    );
  }
}

class _MainCanvas extends StatelessWidget {
  const _MainCanvas({
    required this.compact,
    required this.mobileRestyled,
    required this.flatDesktopSurface,
    required this.child,
  });

  final bool compact;
  final bool mobileRestyled;
  final bool flatDesktopSurface;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    if (mobileRestyled) {
      return ColoredBox(
        color: _mobilePageBackgroundOf(context),
        child: child,
      );
    }

    if (flatDesktopSurface) {
      return child;
    }

    return Container(
      decoration: BoxDecoration(
        color: palette.canvasBackground,
        borderRadius: BorderRadius.circular(compact ? 12 : 18),
        border: Border.all(color: palette.border),
        gradient: LinearGradient(
          colors: <Color>[
            palette.canvasBackground,
            palette.panelMutedBackground
                .withValues(alpha: compact ? 0.55 : 0.80),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: child,
    );
  }
}

class _WorkspacePane extends StatelessWidget {
  const _WorkspacePane({
    required this.child,
    this.showTrailingDivider = false,
  });

  final Widget child;
  final bool showTrailingDivider;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);

    return DecoratedBox(
      decoration: BoxDecoration(
        border: showTrailingDivider
            ? Border(
                right: BorderSide(color: palette.divider),
              )
            : null,
      ),
      child: child,
    );
  }
}

enum _BannerKind {
  info,
  error,
}

class _InlineBanner extends StatelessWidget {
  const _InlineBanner({
    required this.icon,
    required this.text,
    required this.kind,
    required this.compact,
    required this.onClose,
  });

  final IconData icon;
  final String text;
  final _BannerKind kind;
  final bool compact;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final bool isError = kind == _BannerKind.error;
    final Color foreground =
        isError ? theme.colorScheme.error : theme.colorScheme.primary;
    final Color background =
        foreground.withValues(alpha: isError ? 0.09 : 0.08);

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

class _ResizeHandle extends StatefulWidget {
  const _ResizeHandle();

  @override
  State<_ResizeHandle> createState() => _ResizeHandleState();
}

class _ResizeHandleState extends State<_ResizeHandle> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = AppTheme.paletteOf(context);
    final ThemeData theme = Theme.of(context);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: kFluidMotionFastDuration,
        curve: kFluidMotionCurve,
        width: _hovered ? 3.5 : 2,
        height: _hovered ? 72 : 56,
        decoration: BoxDecoration(
          color: _hovered
              ? theme.colorScheme.primary.withValues(alpha: 0.45)
              : palette.border,
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );
  }
}

class _KeyboardShortcutsDialog extends StatelessWidget {
  const _KeyboardShortcutsDialog();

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
                    tooltip:
                        MaterialLocalizations.of(context).closeButtonTooltip,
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
