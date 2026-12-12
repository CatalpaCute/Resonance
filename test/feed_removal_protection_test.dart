import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsstool/src/models/app_route.dart';
import 'package:rsstool/src/models/archived_source.dart';
import 'package:rsstool/src/models/article.dart';
import 'package:rsstool/src/models/feed_source.dart';
import 'package:rsstool/src/models/reader_settings.dart';
import 'package:rsstool/src/services/cloud_service_router.dart';
import 'package:rsstool/src/services/json_store.dart';
import 'package:rsstool/src/services/rss_service.dart';
import 'package:rsstool/src/state/reader_controller.dart';

import 'test_support/fake_official_cloud_service.dart';

void main() {
  group('Feed removal & saved content protection', () {
    late Directory documentsDir;
    late JsonStore store;
    late ReaderController controller;
    late FakeOfficialCloudService cloudService;

    const FeedSource source = FeedSource(
      id: 'feed-1',
      title: 'Calm Weekly',
      url: 'https://calm.example.com/feed.xml',
      siteUrl: 'https://calm.example.com',
      iconUrl: 'https://calm.example.com/favicon.ico',
      enabled: true,
      autoRefreshEnabled: false,
      notificationEnabled: false,
      autoRefreshIntervalMinutes: 1440,
    );

    final List<Article> initialArticles = <Article>[
      Article(
        id: 'art-regular',
        sourceId: 'feed-1',
        title: 'Regular Post',
        publishedAt: DateTime.utc(2026, 5, 3),
        url: 'https://calm.example.com/1',
        readState: ArticleReadState.unread,
        starred: false,
        savedForLater: false,
      ),
      Article(
        id: 'art-starred',
        sourceId: 'feed-1',
        title: 'Starred Essay',
        publishedAt: DateTime.utc(2026, 5, 2),
        url: 'https://calm.example.com/2',
        readState: ArticleReadState.read,
        starred: true,
        savedForLater: false,
      ),
      Article(
        id: 'art-later',
        sourceId: 'feed-1',
        title: 'Read Later Essay',
        publishedAt: DateTime.utc(2026, 5, 1),
        url: 'https://calm.example.com/3',
        readState: ArticleReadState.unread,
        starred: false,
        savedForLater: true,
      ),
    ];

    Future<ReaderController> createAndInitController() async {
      store = JsonStore(
        documentsDirectoryResolver: () async => documentsDir,
      );
      final ReaderController next = ReaderController(
        store: store,
        cloudServiceResolver: DefaultCloudServiceResolver(
          officialCloudService: cloudService,
        ),
        rssService: RssService(),
        contentAutoSyncDebounceDuration: const Duration(milliseconds: 20),
      );
      await next.initialize();
      return next;
    }

    setUp(() async {
      documentsDir =
          await Directory.systemTemp.createTemp('rsstool_feed_removal_');
      cloudService = FakeOfficialCloudService();
      store = JsonStore(
        documentsDirectoryResolver: () async => documentsDir,
      );
      await store.saveAll(
        feeds: <FeedSource>[source],
        articles: initialArticles,
        settings: ReaderSettings.defaults,
      );
      await store.close();
      controller = await createAndInitController();
    });

    tearDown(() async {
      controller.dispose();
      await store.close();
      if (await documentsDir.exists()) {
        await documentsDir.delete(recursive: true);
      }
    });

    test('keepBookmarked protects starred and read-later items and preserves source attribution across restart', () async {
      await controller.saveReadingPosition(
        articleId: 'art-regular',
        scrollOffset: 250,
        progressRatio: 0.4,
      );
      await controller.saveReadingPosition(
        articleId: 'art-starred',
        scrollOffset: 360,
        progressRatio: 0.6,
      );

      await controller.removeFeed(
        source.id,
        policy: FeedRemovalPolicy.keepBookmarked,
      );

      expect(controller.feeds, isEmpty);
      expect(
        controller.articles.map((Article item) => item.id).toSet(),
        equals(<String>{'art-starred', 'art-later'}),
      );
      expect(controller.readingPositionFor('art-regular'), isNull);
      expect(controller.readingPositionFor('art-starred'), isNotNull);

      final Article starred = controller.articleForId('art-starred')!;
      expect(controller.sourceTitleForArticle(starred), 'Calm Weekly');
      expect(
        controller.sourceIconForArticle(starred),
        'https://calm.example.com/favicon.ico',
      );
      expect(
        controller
            .articlesForRoute(AppRouteId.allArticles)
            .map((Article item) => item.id)
            .toSet(),
        equals(<String>{'art-starred', 'art-later'}),
      );

      controller.dispose();
      await store.close();
      controller = await createAndInitController();

      final Article reloadedStarred = controller.articleForId('art-starred')!;
      expect(controller.sourceTitleForArticle(reloadedStarred), 'Calm Weekly');
      expect(
        controller.sourceIconForArticle(reloadedStarred),
        'https://calm.example.com/favicon.ico',
      );
    });

    test(
      'unsubscribe honors newer bookmarks and preserves another feed’s refresh',
      () async {
        final background = JsonStore(
          documentsDirectoryResolver: () async => documentsDir,
        );
        addTearDown(background.close);
        final other = source.copyWith(
          id: 'other',
          url: 'https://other.example.com/rss',
        );
        final added = await background.addSubscriptions(
          [other],
          const {},
          prepend: true,
        );
        await background.mergeManualRefreshResults(
          refreshes: [
            (
              source: added.single,
              fetchedTitle: null,
              fetchedSiteUrl: null,
              fetchedIconUrl: null,
              articles: [
                initialArticles.first.copyWith(id: 'fresh', sourceId: other.id),
              ],
            ),
          ],
          fetchedAt: DateTime.utc(2026, 6),
        );
        await background.updateArticleFlags('art-regular', starred: true);
        await background.updateArticleFlags('art-starred', starred: false);
        expect(controller.articleForId('art-regular')!.starred, isFalse);
        await controller.removeFeed(source.id);
        final state = await background.load();
        expect(state.feeds.single.id, other.id);
        expect(
          state.articles.map((a) => a.id),
          unorderedEquals(['art-regular', 'art-later', 'fresh']),
        );
        expect(controller.articleForId('art-regular')!.starred, isTrue);
        expect(controller.articleForId('fresh'), isNotNull);
      },
    );

    test('keepAllArticles unsubscribes while keeping all cached history', () async {
      await controller.removeFeed(
        source.id,
        policy: FeedRemovalPolicy.keepAllArticles,
      );

      expect(controller.feeds, isEmpty);
      expect(controller.articles, hasLength(3));
      expect(
        controller.sourceTitleForArticle(controller.articles.first),
        'Calm Weekly',
      );
    });

    test('deleteAll permanently removes feed and every article including bookmarks', () async {
      await controller.removeFeed(
        source.id,
        policy: FeedRemovalPolicy.deleteAll,
      );

      expect(controller.feeds, isEmpty);
      expect(controller.articles, isEmpty);
    });
  });
}
