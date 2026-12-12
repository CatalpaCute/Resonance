import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rsstool/src/localization/app_language.dart';
import 'package:rsstool/src/models/app_route.dart';
import 'package:rsstool/src/models/archived_source.dart';
import 'package:rsstool/src/models/article.dart';
import 'package:rsstool/src/models/feed_source.dart';
import 'package:rsstool/src/models/reader_settings.dart';
import 'package:rsstool/src/models/reading_position.dart';
import 'package:rsstool/src/models/user_profile.dart';
import 'package:rsstool/src/services/cloud_service_router.dart';
import 'package:rsstool/src/services/json_store.dart';
import 'package:rsstool/src/services/rss_service.dart';
import 'package:rsstool/src/state/reader_controller.dart';
import 'package:rsstool/src/ui/reader_app.dart';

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

ReaderController _create(_Store store) {
  final controller = ReaderController(
    store: store,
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
