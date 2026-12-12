import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsstool/src/models/article.dart';
import 'package:rsstool/src/models/feed_source.dart';
import 'package:rsstool/src/models/reader_settings.dart';
import 'package:rsstool/src/models/reading_position.dart';
import 'package:rsstool/src/services/cloud_service_router.dart';
import 'package:rsstool/src/services/json_store.dart';
import 'package:rsstool/src/services/rss_service.dart';
import 'package:rsstool/src/state/reader_controller.dart';

import 'test_support/fake_official_cloud_service.dart';

void main() {
  group('Reading position & configurable mark-as-read', () {
    late Directory documentsDir;
    late JsonStore store;
    late ReaderController controller;
    late FakeOfficialCloudService cloudService;

    const FeedSource sampleFeed = FeedSource(
      id: 'feed-1',
      title: 'Editorial Journal',
      url: 'https://journal.example.com/rss.xml',
      siteUrl: 'https://journal.example.com',
      enabled: true,
      autoRefreshEnabled: false,
      notificationEnabled: false,
      autoRefreshIntervalMinutes: 1440,
    );

    final Article sampleArticle = Article(
      id: 'article-1',
      sourceId: 'feed-1',
      title: 'Longform Reading Notes',
      publishedAt: DateTime.utc(2026, 5, 1, 10),
      summary: 'A short summary.',
      content: 'Longform body content for testing reading position.',
      url: 'https://journal.example.com/posts/1',
      readState: ArticleReadState.unread,
      starred: false,
      savedForLater: false,
    );

    setUp(() async {
      documentsDir =
          await Directory.systemTemp.createTemp('rsstool_reading_exp_');
      store = JsonStore(
        documentsDirectoryResolver: () async => documentsDir,
      );
      await store.saveAll(
        feeds: <FeedSource>[sampleFeed],
        articles: <Article>[sampleArticle],
        settings: ReaderSettings.defaults,
      );
      cloudService = FakeOfficialCloudService();
      controller = ReaderController(
        store: store,
        cloudServiceResolver: DefaultCloudServiceResolver(
          officialCloudService: cloudService,
        ),
        rssService: RssService(),
        contentAutoSyncDebounceDuration: const Duration(milliseconds: 20),
      );
      await controller.initialize();
    });

    tearDown(() async {
      controller.dispose();
      await store.close();
      if (await documentsDir.exists()) {
        await documentsDir.delete(recursive: true);
      }
    });

    test('selectArticle honors MarkAsReadBehavior modes', () async {
      await controller.setMarkAsReadBehavior(MarkAsReadBehavior.manual);
      await controller.selectArticle(sampleArticle, openInReaderRoute: false);
      expect(controller.articles.first.isRead, isFalse);

      await controller.setMarkAsReadBehavior(MarkAsReadBehavior.afterDelay);
      await controller.selectArticle(sampleArticle, openInReaderRoute: false);
      expect(controller.articles.first.isRead, isFalse);

      await controller.setMarkAsReadBehavior(MarkAsReadBehavior.onScrollToEnd);
      await controller.selectArticle(sampleArticle, openInReaderRoute: false);
      expect(controller.articles.first.isRead, isFalse);

      await controller.markArticleAsRead(sampleArticle);
      expect(controller.articles.first.isRead, isTrue);

      await controller.toggleReadState(controller.articles.first);
      expect(controller.articles.first.isRead, isFalse);

      await controller.setMarkAsReadBehavior(MarkAsReadBehavior.onOpen);
      await controller.selectArticle(
        controller.articles.first,
        openInReaderRoute: false,
      );
      expect(controller.articles.first.isRead, isTrue);
    });

    test('persists and restores reading positions across restarts', () async {
      await controller.saveReadingPosition(
        articleId: sampleArticle.id,
        scrollOffset: 420.5,
        progressRatio: 0.42,
      );

      final ArticleReadingPosition? saved =
          controller.readingPositionFor(sampleArticle.id);
      expect(saved, isNotNull);
      expect(saved!.scrollOffset, closeTo(420.5, 0.01));
      expect(saved.progressRatio, closeTo(0.42, 0.001));

      controller.dispose();
      await store.close();

      store = JsonStore(
        documentsDirectoryResolver: () async => documentsDir,
      );
      controller = ReaderController(
        store: store,
        cloudServiceResolver: DefaultCloudServiceResolver(
          officialCloudService: cloudService,
        ),
        rssService: RssService(),
        contentAutoSyncDebounceDuration: const Duration(milliseconds: 20),
      );
      await controller.initialize();

      final ArticleReadingPosition? restored =
          controller.readingPositionFor(sampleArticle.id);
      expect(restored, isNotNull);
      expect(restored!.scrollOffset, closeTo(420.5, 0.01));
      expect(restored.progressRatio, closeTo(0.42, 0.001));

      await controller.saveReadingPosition(
        articleId: sampleArticle.id,
        scrollOffset: 0,
        progressRatio: 0,
      );
      expect(controller.readingPositionFor(sampleArticle.id), isNull);
    });
  });
}
