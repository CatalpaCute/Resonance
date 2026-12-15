import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rsstool/src/localization/app_language.dart';
import 'package:rsstool/src/localization/app_strings.dart';
import 'package:rsstool/src/models/app_route.dart';
import 'package:rsstool/src/models/archived_source.dart';
import 'package:rsstool/src/models/article.dart';
import 'package:rsstool/src/models/feed_source.dart';
import 'package:rsstool/src/models/full_text_cache.dart';
import 'package:rsstool/src/models/reader_settings.dart';
import 'package:rsstool/src/models/reading_position.dart';
import 'package:rsstool/src/models/user_profile.dart';
import 'package:rsstool/src/services/cloud_service_router.dart';
import 'package:rsstool/src/services/full_text_extractor.dart';
import 'package:rsstool/src/services/json_store.dart';
import 'package:rsstool/src/services/rss_service.dart';
import 'package:rsstool/src/state/reader_controller.dart';
import 'package:rsstool/src/ui/reader_app.dart';
import 'package:rsstool/src/ui/shell/brand_mark.dart';
import 'package:rsstool/src/ui/shell/compact_stat.dart';
import 'package:rsstool/src/ui/shell/reader_shell_body.dart';
import 'package:rsstool/src/ui/widgets/article_list_panel.dart';
import 'package:rsstool/src/ui/widgets/article_reader_panel.dart';
import 'package:rsstool/src/ui/widgets/source_panel.dart';

import 'test_support/fake_official_cloud_service.dart';

const _feed = FeedSource(
  id: 'journal',
  title: 'Journal',
  url: 'https://example.org/rss',
  enabled: true,
  autoRefreshEnabled: false,
  notificationEnabled: false,
  autoRefreshIntervalMinutes: 60,
);

// Keep network, disk and clock-dependent activity out of widget and timing tests.
class _Store extends JsonStore {
  _Store(int count)
    : articles = List.generate(
        count,
        (i) => Article(
          id: '$i',
          sourceId: _feed.id,
          title: 'Entry $i',
          publishedAt: DateTime.utc(2020).add(Duration(minutes: i)),
          url: '',
          content: 'Reading notes',
          readState: ArticleReadState.unread,
          starred: i.isEven,
          savedForLater: i.isOdd,
        ),
      );
  final List<Article> articles;
  bool damaged = false;
  ReaderSettings settings = ReaderSettings.defaults.copyWith(
    appLanguageMode: AppLanguageMode.english,
    markAsReadBehavior: MarkAsReadBehavior.manual,
  );
  @override
  Future<PersistedReaderState> load({void Function()? onMigration}) async {
    if (damaged) throw StateError('Damaged library');
    return PersistedReaderState(
      feeds: const [_feed],
      articles: List.of(articles),
      settings: settings,
    );
  }

  @override
  Future<void> updateReadingPosition(ArticleReadingPosition position) async {}
  @override
  Future<void> finishStartup() async {}
  @override
  Future<void> enterRecovery() async {}
  @override
  Future<Map<String, ArticleReadingPosition>> loadReadingPositions() async =>
      {};
  @override
  Future<Map<String, ArchivedSourceMeta>> loadArchivedSources() async => {};
  @override
  Future<Set<String>> loadCachedFullTextIds() async => {};
  @override
  Future<bool> saveFullTextCache(CachedFullText entry) async => true;
  @override
  Future<CurrentUserSession> loadCurrentUserSession() async =>
      const CurrentUserSession.signedOut();
  @override
  Future<ReaderSettings> updateSettings(
    ReaderSettings Function(ReaderSettings) change,
  ) async => settings = change(settings);
  @override
  Future<Article?> updateArticleFlags(
    String id, {
    ArticleReadState? readState,
    bool? starred,
    bool? savedForLater,
  }) async {
    final index = int.parse(id);
    if (index >= articles.length) return null;
    return articles[index] = articles[index].copyWith(
      readState: readState,
      starred: starred,
      savedForLater: savedForLater,
    );
  }
}

class _Extractor extends FullTextExtractor {
  bool fail = false;

  @override
  Future<ExtractedFullText> extractFromUrl(String rawUrl) async {
    if (fail) throw const FormatException('Extraction failed');
    return const ExtractedFullText(
      contentHtml: '<p>Full article</p>',
      contentText: 'Full article',
    );
  }
}

ReaderController _create(_Store store, {FullTextExtractor? extractor}) {
  final controller = ReaderController(
    store: store,
    fullTextExtractor: extractor,
    rssService: RssService(),
    cloudServiceResolver: DefaultCloudServiceResolver(
      officialCloudService: FakeOfficialCloudService(),
    ),
  );
  addTearDown(controller.dispose);
  return controller;
}

void main() {
  test(
    'listeners see consistent selections, counts and immutable snapshots',
    () async {
      final controller = _create(_Store(3));
      final loading = controller.initialize();
      expect(controller.initialize(), same(loading));
      await loading;
      final before = controller.articles;
      final visible = controller.visibleArticles;
      expect(visible.map((a) => a.id), ['2', '1', '0']);
      expect(before.clear, throwsUnsupportedError);
      expect(visible.clear, throwsUnsupportedError);
      final changes = <(String?, int, bool?)>[];
      controller.addListener(
        () => changes.add((
          controller.selectedArticleId,
          controller.totalUnreadCount,
          controller.selectedArticle?.starred,
        )),
      );
      await controller.selectArticle(before.first, openInReaderRoute: false);
      await controller.toggleStarred(before.first);
      await controller.markArticleAsRead(before.first);
      expect(changes, [('0', 3, true), ('0', 3, false), ('0', 2, false)]);
      expect(before.first.starred, isTrue);
      expect(visible.last.isRead, isFalse);
      expect(controller.unreadCountForSource(_feed.id), 2);
      await controller.setShowOnlyUnread(true);
      expect(controller.visibleArticles.map((a) => a.id), ['2', '1']);
      final copy = controller.articlesForRoute(AppRouteId.bookmarks);
      copy.clear();
      expect(controller.articlesForRoute(AppRouteId.bookmarks).single.id, '2');
    },
  );

  test(
    'reader returns to bookmarks, missing notification targets fall back home',
    () async {
      final store = _Store(2);
      final controller = _create(store);
      await controller.initialize();
      controller.setCurrentRoute(AppRouteId.bookmarks);
      controller.selectBookmarkFilter(BookmarkFilter.savedForLater);
      await controller.selectArticle(
        controller.visibleArticles.single,
        openInReaderRoute: true,
      );
      expect(controller.shouldShowReadLaterDoneAction, isTrue);
      await controller.setMobileWorkspaceMode(MobileWorkspaceMode.multiPane);
      expect(controller.currentRoute, AppRouteId.bookmarks);
      expect(controller.compactReaderOpen, isFalse);
      await controller.navigateToArticleFromNotification('1');
      expect(controller.activeSourceId, _feed.id);
      expect(controller.currentRoute, AppRouteId.readerDetail);
      store.articles.removeLast();
      await controller.reloadPersistedState();
      expect(controller.selectedArticle, isNull);
      expect(controller.currentRoute, AppRouteId.allArticles);
      await controller.navigateToSourceFromNotification('missing');
      expect(controller.activeSourceId, isNull);
    },
  );

  test(
    'route caches track membership, source changes and the latest database row',
    () async {
      final store = _Store(3);
      final controller = _create(store);
      await controller.initialize();
      final home = controller.visibleArticlesForRoute(AppRouteId.allArticles);
      final bookmarks = controller.visibleArticlesForRoute(
        AppRouteId.bookmarks,
      );
      await controller.selectArticle(home.last, openInReaderRoute: false);
      expect(
        controller.visibleArticlesForRoute(AppRouteId.allArticles),
        same(home),
      );
      await controller.toggleSavedForLater(controller.articleForId('1')!);
      expect(
        controller.visibleArticlesForRoute(AppRouteId.bookmarks),
        same(bookmarks),
      );
      final current = controller.articleForId('0')!;
      store.articles[0] = current.copyWith(
        sourceId: 'other',
        publishedAt: DateTime.utc(2025),
        title: 'Updated',
      );
      await controller.toggleStarred(current);
      expect(
        controller.visibleArticlesForRoute(AppRouteId.allArticles).first.title,
        'Updated',
      );
      expect(
        controller.visibleArticlesForRoute(AppRouteId.bookmarks).single.id,
        '2',
      );
      expect(controller.articleCountForSource(_feed.id), 2);
      expect(controller.unreadCountForSource('other'), 1);
      expect(controller.totalUnreadCount, 3);
      expect(home.last.title, 'Entry 0');
      expect(bookmarks.last.starred, isTrue);
      controller.selectSource(_feed);
      expect(controller.visibleArticles.map((a) => a.id), ['2', '1']);
      await controller.setShowOnlyUnread(true);
      await controller.markArticleAsRead(controller.visibleArticles.first);
      expect(controller.visibleArticles.single.id, '1');
    },
  );

  testWidgets(
    'article changes update the workspace without rebuilding MaterialApp',
    (tester) async {
      final controller = _create(_Store(3));
      await tester.pumpWidget(ReaderApp(controller: controller));
      await controller.initialize();
      await tester.pumpAndSettle();
      final original = tester.widget<MaterialApp>(find.byType(MaterialApp));
      final before = tester.widget<ReaderHome>(find.byType(ReaderHome));
      await controller.toggleStarred(controller.articles.first);
      await tester.pump();
      await controller.markArticleAsRead(controller.articles.first);
      await tester.pump();
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)),
        same(original),
      );
      expect(before.controller.totalUnreadCount, 2);
      await controller.setAppearanceMode(AppearanceMode.dark);
      await tester.pumpAndSettle();
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      await controller.setAppLanguageMode(AppLanguageMode.zhCn);
      await tester.pumpAndSettle();
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).locale,
        appLocaleZhCn,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  Future<ReaderController> mountShell(
    WidgetTester tester,
    double width, {
    _Store? store,
    FullTextExtractor? extractor,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 900);
    addTearDown(tester.view.reset);
    final controller = _create(store ?? _Store(40), extractor: extractor);
    await controller.initialize();
    await tester.pumpWidget(ReaderApp(controller: controller));
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets(
    'desktop exits without laying out old panes at phone width',
    (tester) async {
      final controller = await mountShell(tester, 1100);
      final selected = controller.articles.first;
      await controller.selectArticle(selected, openInReaderRoute: false);
      for (final mode in DesktopContentSurfaceMode.values) {
        await controller.setDesktopContentSurfaceMode(mode);
        await tester.pumpAndSettle();
        for (final width in [390, 1100, 390, 1100]) {
          tester.view.physicalSize = Size(width.toDouble(), 900);
          for (var frame = 0; frame < 4; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
            expect(
              tester.takeException(),
              isNull,
              reason: '$mode $width frame $frame',
            );
            expect(find.byType(ArticleReaderPanel), findsOneWidget);
            expect(controller.selectedArticleId, selected.id);
          }
        }
        await tester.pumpAndSettle();
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'narrow full text strip keeps status and recovery actions usable',
    (tester) async {
      final store = _Store(40);
      store.settings = store.settings.copyWith(
        appLanguageMode: AppLanguageMode.zhCn,
      );
      store.articles[38] = store.articles[38].copyWith(
        url: 'https://example.org/article',
      );
      final extractor = _Extractor();
      final controller = await mountShell(
        tester,
        980,
        store: store,
        extractor: extractor,
      );
      final article = store.articles[38];
      await controller.selectArticle(article, openInReaderRoute: false);
      await tester.pumpAndSettle();
      final reader = find.byType(ArticleReaderPanel);
      final strings = tester.element(reader).strings;
      expect(tester.getSize(reader).width, 280);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      Future<void> tapAction(Finder action) async {
        await tester.ensureVisible(action);
        await tester.pumpAndSettle();
        await tester.tap(action);
        await tester.pumpAndSettle();
      }

      for (final scale in [1.0, 1.5, 2.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await controller.toggleFullTextForArticle(article);
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.text(strings.fullTextBannerLabel)).width,
          greaterThan(140),
        );
        extractor.fail = true;
        await tapAction(find.byTooltip(strings.fullTextRefreshTooltip));
        expect(
          tester.getSize(find.text(strings.fullTextExtractionFailed)).width,
          greaterThan(140),
        );
        extractor.fail = false;
        await tapAction(find.text(strings.fullTextRetry));
        expect(find.text(strings.fullTextExtractionFailed), findsNothing);
        await tapAction(find.text(strings.fullTextSwitchToOriginal));
        expect(controller.isViewingFullText(article.id), isFalse);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'large unread counts retain system scale and localized semantics',
    (tester) async {
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      final controller = await mountShell(tester, 320, store: _Store(12345));
      for (final language in [AppLanguageMode.english, AppLanguageMode.zhCn]) {
        await controller.setAppLanguageMode(language);
        await tester.pumpAndSettle();
        final stat = find.byType(CompactStat);
        final label = tester.element(stat).strings.unreadCountStat(12345);
        final text = find.descendant(of: stat, matching: find.byType(RichText));
        final render = tester.renderObject<RenderParagraph>(text);
        expect(render.textScaler.scale(14), 28);
        expect(render.getTransformTo(null).entry(0, 0), 1);
        expect(render.didExceedMaxLines, isFalse);
        expect(find.bySemanticsLabel(label), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('sidebar reverses safely across the desktop breakpoint', (
    tester,
  ) async {
    await mountShell(tester, 979);
    for (final width in [980, 979, 980, 979, 980]) {
      tester.view.physicalSize = Size(width.toDouble(), 900);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 48));
      expect(tester.takeException(), isNull);
    }
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('three panes preserve selection and preferred widths', (
    tester,
  ) async {
    final store = _Store(40);
    store.articles[38] = store.articles[38].copyWith(
      url: 'https://example.org/article',
    );
    final controller = await mountShell(tester, 1600, store: store);
    await controller.selectArticle(
      store.articles[38],
      openInReaderRoute: false,
    );
    await tester.pumpAndSettle();
    final list = find.byType(ArticleListPanel);
    final scroll = tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)).first,
        )
        .position;
    scroll.jumpTo(120);
    for (final preferred in [520.0, 360.0, 280.0]) {
      controller.setArticleListPaneWidth(preferred);
      await tester.pumpAndSettle();
      for (final width in [980, 1024, 1100, 1200, 1360, 1600]) {
        tester.view.physicalSize = Size(width.toDouble(), 900);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(find.byType(ArticleReaderPanel)).width,
          greaterThanOrEqualTo(280),
        );
        expect(
          tester.getSize(find.byType(ArticleListPanel)).width,
          inInclusiveRange(280, preferred),
        );
        expect(controller.articleListPaneWidth, preferred);
        expect(controller.selectedArticleId, '38');
        expect(scroll.pixels, 120);
        if (width == 980 && preferred == 520) {
          final reader = find.byType(ArticleReaderPanel);
          final strings = tester.element(reader).strings;
          await tester.tap(
            find.descendant(
              of: reader,
              matching: find.byIcon(Icons.more_horiz_rounded),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text(strings.readerTypographyTooltip), findsOneWidget);
          expect(find.text(strings.openOriginal), findsOneWidget);
          expect(
            find.text(
              strings.fullTextActionTooltip(
                viewingFullText: false,
                cached: false,
              ),
            ),
            findsOneWidget,
          );
          await tester.tap(find.text(strings.readerFocusModeTooltip(false)));
          await tester.pumpAndSettle();
          expect(tester.getSize(reader).width, greaterThan(700));
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }
      }
      expect(tester.getSize(find.byType(ArticleListPanel)).width, preferred);
    }
    controller.setArticleListPaneWidth(520);
    tester.view.physicalSize = const Size(1100, 900);
    await tester.pumpAndSettle();
    final constrained = tester.getSize(list).width;
    final divider = find.byWidgetPredicate(
      (widget) =>
          widget is MouseRegion &&
          widget.cursor == SystemMouseCursors.resizeColumn,
    );
    await tester.drag(divider, const Offset(-56, 0));
    await tester.pumpAndSettle();
    expect(controller.articleListPaneWidth, lessThan(constrained));
    expect(tester.getSize(list).width, controller.articleListPaneWidth);
    tester.view.physicalSize = const Size(390, 900);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('compact filters adapt to language and text scaling', (
    tester,
  ) async {
    final controller = await mountShell(tester, 390);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final (width, scale) in [
      (320, 2.0),
      (390, 1.5),
      (599, 1.3),
      (600, 1.0),
      (680, 1.0),
      (719, 2.0),
      (720, 1.3),
      (800, 1.5),
    ]) {
      tester.view.physicalSize = Size(width.toDouble(), 900);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.pumpAndSettle();
      final header = find.byType(CompactSourceFilterHeader);
      tester.widget<CompactSourceFilterHeader>(header).onExpandedChanged(true);
      await tester.pumpAndSettle();
      final strings = tester.element(header).strings;
      final unread = find.descendant(
        of: header,
        matching: find.text(strings.unreadOnly),
      );
      final manage = find.descendant(
        of: header,
        matching: find.text(strings.subscriptionManagement),
      );
      expect(manage.hitTestable(), findsOneWidget);
      final previous = controller.showOnlyUnread;
      await tester.tap(unread);
      await tester.pumpAndSettle();
      expect(controller.showOnlyUnread, !previous);
      expect(tester.takeException(), isNull, reason: 'width $width');
      if (width == 680) {
        await controller.setAppLanguageMode(AppLanguageMode.zhCn);
        await controller.setAppearanceMode(AppearanceMode.dark);
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('resizing switches navigation at the shell breakpoints', (
    tester,
  ) async {
    final controller = await mountShell(tester, 390);
    await controller.setDesktopSidebarCollapsed(true);
    await controller.setDesktopWorkspaceMode(
      DesktopWorkspaceMode.focusedReader,
    );
    await controller.selectArticle(
      controller.articles.first,
      openInReaderRoute: false,
    );
    final selected = controller.selectedArticleId;
    for (final width in [390, 599, 600, 719, 720, 800, 979, 980, 1360, 390]) {
      tester.view.physicalSize = Size(width.toDouble(), 900);
      await tester.pumpAndSettle();
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(
        scaffold.bottomNavigationBar != null,
        width < 600,
        reason: 'width $width',
      );
      expect(
        scaffold.drawer != null,
        width >= 600 && width < 720,
        reason: 'width $width',
      );
      expect(
        tester
            .widget<ArticleListPanel>(find.byType(ArticleListPanel).first)
            .compact,
        width < 980,
      );
      expect(controller.selectedArticleId, selected);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'phone navigation survives article changes and follows locale and tabs',
    (tester) async {
      final controller = await mountShell(tester, 390);
      NavigationBar bar() =>
          tester.widget<NavigationBar>(find.byType(NavigationBar));
      final initial = bar();
      await controller.toggleStarred(controller.articles.first);
      await tester.pumpAndSettle();
      expect(bar(), same(initial));
      await controller.setAppLanguageMode(AppLanguageMode.zhCn);
      await tester.pumpAndSettle();
      expect(
        (bar().destinations.first as NavigationDestination).label,
        isNot((initial.destinations.first as NavigationDestination).label),
      );
      await tester.tap(find.byType(NavigationDestination).at(1));
      await tester.pumpAndSettle();
      expect(bar().selectedIndex, 1);
      final bookmarks = tester
          .widget<ArticleListPanel>(find.byType(ArticleListPanel))
          .scrollController!;
      bookmarks.jumpTo(120);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(BrandMark), const Offset(100, 0));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(controller.currentRoute, AppRouteId.bookmarks);
      expect(bookmarks.offset, 120);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Android back closes the drawer before collapsing filters', (
    tester,
  ) async {
    final controller = await mountShell(tester, 680);
    await controller.setMobileSidebarMode(MobileSidebarMode.drawer);
    await tester.pumpAndSettle();
    CompactSourceFilterHeader filter() =>
        tester.widget<CompactSourceFilterHeader>(
          find.byType(CompactSourceFilterHeader),
        );
    filter().onExpandedChanged(true);
    await tester.pumpAndSettle();
    final scaffold = tester.state<ScaffoldState>(find.byType(Scaffold).first);
    scaffold.openDrawer();
    await tester.pumpAndSettle();
    expect(scaffold.isDrawerOpen, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(scaffold.isDrawerOpen, isFalse);
    expect(filter().expanded, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(filter().expanded, isFalse);
    expect(controller.currentRoute, AppRouteId.allArticles);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final width in [800, 1600]) {
    testWidgets('pane width updates stay local at $width', (tester) async {
      final controller = await mountShell(tester, width.toDouble());
      if (width < 980) {
        await controller.setMobileWorkspaceMode(MobileWorkspaceMode.multiPane);
        await tester.pumpAndSettle();
      }
      final shell = tester.widget<ReaderShellBody>(
        find.byType(ReaderShellBody),
      );
      final list = find.byType(ArticleListPanel);
      var updates = 0;
      controller.addListener(() => updates++);
      for (final requested in [400.0, 260.0, 550.0]) {
        controller.setArticleListPaneWidth(requested);
        await tester.pumpAndSettle();
        expect(tester.getSize(list).width, requested.clamp(280, 520));
        expect(
          tester.widget<ReaderShellBody>(find.byType(ReaderShellBody)),
          same(shell),
        );
      }
      expect(updates, 3);
      await controller.toggleStarred(controller.articles.first);
      await tester.pumpAndSettle();
      expect(
        tester.widget<ReaderShellBody>(find.byType(ReaderShellBody)),
        isNot(same(shell)),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('phone destinations and Android back synchronize the page', (
    tester,
  ) async {
    final controller = await mountShell(tester, 390);
    for (final (index, route) in [
      (1, AppRouteId.bookmarks),
      (2, AppRouteId.discoverAddSource),
      (3, AppRouteId.settings),
    ]) {
      await tester.tap(find.byType(NavigationDestination).at(index));
      await tester.pumpAndSettle();
      expect(controller.currentRoute, route);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        index,
      );
    }
    final strings = tester.element(find.byType(NavigationBar)).strings;
    await tester.tap(find.text(strings.settingsCategoryAi));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-category-ai')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.currentRoute, AppRouteId.settings);
    expect(
      find.byKey(const ValueKey('settings-category-list')),
      findsOneWidget,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.currentRoute, AppRouteId.allArticles);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      0,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'compact reader preserves list offset and back clears filters in order',
    (tester) async {
      final controller = await mountShell(tester, 800);
      controller.selectSource(_feed);
      await controller.setShowOnlyUnread(true);
      await tester.pumpAndSettle();
      final scroll = tester
          .widget<ArticleListPanel>(find.byType(ArticleListPanel))
          .scrollController!;
      scroll.jumpTo(180);
      await tester.pumpAndSettle();
      await controller.selectArticle(
        controller.articles.first,
        openInReaderRoute: true,
      );
      await tester.pumpAndSettle();
      expect(controller.compactReaderOpen, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(controller.compactReaderOpen, isFalse);
      expect(scroll.offset, 180);
      expect(controller.activeSourceId, _feed.id);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(controller.activeSourceId, isNull);
      expect(controller.showOnlyUnread, isTrue);
      expect(scroll.offset, 0);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(controller.showOnlyUnread, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('desktop list divider tracks drag and focus mode', (
    tester,
  ) async {
    final controller = await mountShell(tester, 1600);
    await controller.selectArticle(
      controller.articles.first,
      openInReaderRoute: false,
    );
    await tester.pumpAndSettle();
    final divider = find.byWidgetPredicate(
      (widget) =>
          widget is MouseRegion &&
          widget.cursor == SystemMouseCursors.resizeColumn,
    );
    final width = controller.articleListPaneWidth;
    await tester.drag(divider, const Offset(56, 0));
    await tester.pumpAndSettle();
    expect(controller.articleListPaneWidth, greaterThan(width));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pumpAndSettle();
    expect(divider, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(divider, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'desktop shortcuts respect search focus and controller replacement',
    (tester) async {
      final original = await mountShell(tester, 1360);
      final controller = _create(_Store(5));
      await controller.initialize();
      await tester.pumpWidget(ReaderApp(controller: controller));
      await tester.pumpAndSettle();
      final originalId = original.selectedArticleId;
      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.pumpAndSettle();
      final selected = controller.selectedArticleId;
      expect(selected, isNotNull);
      expect(original.selectedArticleId, originalId);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.pumpAndSettle();
      expect(controller.selectedArticleId, selected);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      expect(controller.selectedArticleId, selected);
    },
  );

  for (final (width, height, route) in [
    (390, 844, AppRouteId.allArticles),
    (800, 1100, AppRouteId.bookmarks),
    (979, 800, AppRouteId.discoverAddSource),
    (980, 800, AppRouteId.allArticles),
    (1360, 860, AppRouteId.readerDetail),
    (390, 844, AppRouteId.settings),
    (800, 1100, null),
  ]) {
    final name = '${width}_${route?.name ?? 'recovery'}';
    testWidgets('ReaderApp $name', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width.toDouble(), height.toDouble());
      addTearDown(tester.view.reset);
      final store = _Store(3)..damaged = route == null;
      final controller = _create(store);
      await controller.initialize();
      if (route == AppRouteId.readerDetail) {
        await controller.navigateToArticleFromNotification('0');
      } else if (route != null) {
        controller.setCurrentRoute(route);
      }
      if (route == AppRouteId.bookmarks) {
        await controller.setAppearanceMode(AppearanceMode.dark);
        await controller.setAppLanguageMode(AppLanguageMode.zhCn);
      }
      await tester.pumpWidget(ReaderApp(controller: controller));
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.byType(ReaderHome),
        route == null ? findsNothing : findsOneWidget,
      );
      if (Platform.isLinux) {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/reader_$name.png'),
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  if (const bool.fromEnvironment('READER_BENCHMARK')) {
    for (final count in [1000, 10000, 50000]) {
      test('reader timing $count', () async {
        final controller = _create(_Store(count));
        await controller.initialize();
        final samples = <int>[];
        for (var i = 0; i < 55; i++) {
          final timer = Stopwatch()..start();
          await controller.toggleStarred(controller.articleForId('$i')!);
          if (i >= 5) samples.add(timer.elapsedMicroseconds);
        }
        samples.sort();
        print('$count flags median ${samples[25]}us p95 ${samples[47]}us');
      });
    }
  }
}
