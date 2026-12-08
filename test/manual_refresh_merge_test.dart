import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsstool/src/models/article.dart';
import 'package:rsstool/src/models/feed_source.dart';
import 'package:rsstool/src/models/reader_settings.dart';
import 'package:rsstool/src/services/json_store.dart';

void main() {
  group('manual refresh SQLite merge', () {
    test('preserves the latest feed settings and article state', () async {
      final Directory directory = await Directory.systemTemp.createTemp();
      final JsonStore foregroundStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      final JsonStore refreshStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      addTearDown(() async {
        await refreshStore.close();
        await foregroundStore.close();
        await directory.delete(recursive: true);
      });

      final DateTime previousAttempt = DateTime.utc(2026, 12, 8, 8);
      final FeedSource source = FeedSource(
        id: 'feed_manual',
        title: 'Original feed',
        url: 'https://example.com/rss.xml',
        enabled: true,
        autoRefreshEnabled: true,
        notificationEnabled: true,
        autoRefreshIntervalMinutes: 60,
        folderId: 'folder_old',
        lastAutoRefreshAttemptAt: previousAttempt,
      );
      final FeedSource unrelatedSource = FeedSource(
        id: 'feed_other',
        title: 'Other feed',
        url: 'https://other.example.com/rss.xml',
        enabled: true,
        autoRefreshEnabled: false,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 120,
      );
      final Article existingArticle = Article(
        id: 'article_existing',
        sourceId: source.id,
        title: 'Old title',
        publishedAt: DateTime.utc(2026, 12, 7),
        url: 'https://example.com/article',
        readState: ArticleReadState.unread,
        starred: false,
        savedForLater: false,
      );
      final Article unrelatedArticle = Article(
        id: 'article_other',
        sourceId: unrelatedSource.id,
        title: 'Other article',
        publishedAt: DateTime.utc(2026, 12, 6),
        url: 'https://other.example.com/article',
        readState: ArticleReadState.read,
        starred: true,
        savedForLater: false,
      );
      await foregroundStore.saveAll(
        feeds: <FeedSource>[source, unrelatedSource],
        articles: <Article>[existingArticle, unrelatedArticle],
        settings: ReaderSettings.defaults,
      );

      // Simulate a user editing the feed and reading/bookmarking an article
      // while the network request is still in flight.
      await foregroundStore.saveChanges(
        feeds: <FeedSource>[
          source.copyWith(
            title: 'Renamed feed',
            folderId: 'folder_new',
            autoRefreshIntervalMinutes: 180,
            notificationEnabled: false,
          ),
          unrelatedSource,
        ],
        articles: <Article>[
          existingArticle.copyWith(
            readState: ArticleReadState.read,
            starred: true,
            savedForLater: true,
          ),
          unrelatedArticle,
        ],
      );

      final Article refreshedExistingArticle = Article(
        id: existingArticle.id,
        sourceId: source.id,
        title: 'Updated title',
        publishedAt: DateTime.utc(2026, 12, 8),
        summary: 'New summary',
        content: 'New content',
        url: existingArticle.url,
        readState: ArticleReadState.unread,
        starred: false,
        savedForLater: false,
      );
      final Article newArticle = Article(
        id: 'article_new',
        sourceId: source.id,
        title: 'New article',
        publishedAt: DateTime.utc(2026, 12, 8, 9),
        url: 'https://example.com/new-article',
        readState: ArticleReadState.unread,
        starred: false,
        savedForLater: false,
      );

      final result = await refreshStore.mergeManualRefreshResults(
        refreshes: <({
          FeedSource source,
          String? fetchedTitle,
          String? fetchedSiteUrl,
          String? fetchedIconUrl,
          List<Article> articles,
        })>[
          (
            source: source,
            fetchedTitle: 'Fetched feed title',
            fetchedSiteUrl: 'https://example.com',
            fetchedIconUrl: 'https://example.com/favicon.ico',
            articles: <Article>[refreshedExistingArticle, newArticle],
          ),
        ],
        fetchedAt: DateTime.utc(2026, 12, 8, 10),
      );
      final PersistedReaderState persisted = await foregroundStore.load();

      expect(result.updatedSources, hasLength(1));
      expect(result.newArticles.map((Article item) => item.id), <String>[
        'article_new',
      ]);
      final FeedSource persistedSource =
          persisted.feeds.singleWhere((FeedSource item) => item.id == source.id);
      expect(persistedSource.title, 'Renamed feed');
      expect(persistedSource.folderId, 'folder_new');
      expect(persistedSource.autoRefreshIntervalMinutes, 180);
      expect(persistedSource.notificationEnabled, isFalse);
      expect(persistedSource.lastAutoRefreshAttemptAt, previousAttempt);
      expect(persistedSource.siteUrl, 'https://example.com');
      expect(persistedSource.iconUrl, 'https://example.com/favicon.ico');
      expect(
        persistedSource.lastFetchedAt,
        DateTime.utc(2026, 12, 8, 10),
      );

      final Article persistedExisting = persisted.articles
          .singleWhere((Article item) => item.id == existingArticle.id);
      expect(persistedExisting.title, 'Updated title');
      expect(persistedExisting.summary, 'New summary');
      expect(persistedExisting.content, 'New content');
      expect(persistedExisting.readState, ArticleReadState.read);
      expect(persistedExisting.starred, isTrue);
      expect(persistedExisting.savedForLater, isTrue);
      expect(
        persisted.articles.any((Article item) => item.id == newArticle.id),
        isTrue,
      );
      expect(
        persisted.articles.any((Article item) => item.id == unrelatedArticle.id),
        isTrue,
      );
      expect(
        persisted.feeds.any((FeedSource item) => item.id == unrelatedSource.id),
        isTrue,
      );
    });

    test('does not recreate deleted feeds or apply results for changed URLs',
        () async {
      final Directory directory = await Directory.systemTemp.createTemp();
      final JsonStore foregroundStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      final JsonStore refreshStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      addTearDown(() async {
        await refreshStore.close();
        await foregroundStore.close();
        await directory.delete(recursive: true);
      });

      final FeedSource deletedSource = FeedSource(
        id: 'feed_deleted',
        title: 'Deleted feed',
        url: 'https://example.com/deleted.xml',
        enabled: true,
        autoRefreshEnabled: false,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 60,
      );
      final FeedSource changedSource = FeedSource(
        id: 'feed_changed',
        title: 'Changed feed',
        url: 'https://example.com/old.xml',
        enabled: true,
        autoRefreshEnabled: false,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 60,
      );
      await foregroundStore.saveAll(
        feeds: <FeedSource>[deletedSource, changedSource],
        articles: <Article>[],
        settings: ReaderSettings.defaults,
      );
      await foregroundStore.saveFeeds(<FeedSource>[
        changedSource.copyWith(url: 'https://example.com/new.xml'),
      ]);

      final Article staleDeletedArticle = Article(
        id: 'article_deleted',
        sourceId: deletedSource.id,
        title: 'Stale deleted article',
        publishedAt: DateTime.utc(2026, 12, 8),
        url: 'https://example.com/deleted-article',
        readState: ArticleReadState.unread,
        starred: false,
        savedForLater: false,
      );
      final Article staleChangedArticle = Article(
        id: 'article_changed',
        sourceId: changedSource.id,
        title: 'Stale changed article',
        publishedAt: DateTime.utc(2026, 12, 8),
        url: 'https://example.com/old-article',
        readState: ArticleReadState.unread,
        starred: false,
        savedForLater: false,
      );

      final result = await refreshStore.mergeManualRefreshResults(
        refreshes: <({
          FeedSource source,
          String? fetchedTitle,
          String? fetchedSiteUrl,
          String? fetchedIconUrl,
          List<Article> articles,
        })>[
          (
            source: deletedSource,
            fetchedTitle: 'Stale deleted title',
            fetchedSiteUrl: null,
            fetchedIconUrl: null,
            articles: <Article>[staleDeletedArticle],
          ),
          (
            source: changedSource,
            fetchedTitle: 'Stale changed title',
            fetchedSiteUrl: null,
            fetchedIconUrl: null,
            articles: <Article>[staleChangedArticle],
          ),
        ],
        fetchedAt: DateTime.utc(2026, 12, 8, 10),
      );
      final PersistedReaderState persisted = await foregroundStore.load();

      expect(result.updatedSources, isEmpty);
      expect(persisted.feeds, hasLength(1));
      expect(persisted.feeds.single.id, changedSource.id);
      expect(persisted.feeds.single.url, 'https://example.com/new.xml');
      expect(persisted.articles, isEmpty);
    });

    test('rejects an older manual result after a newer refresh commits',
        () async {
      final Directory directory = await Directory.systemTemp.createTemp();
      final JsonStore store =
          JsonStore(documentsDirectoryResolver: () async => directory);
      addTearDown(() async {
        await store.close();
        await directory.delete(recursive: true);
      });

      final FeedSource source = FeedSource(
        id: 'feed_race',
        title: 'Race feed',
        url: 'https://example.com/rss.xml',
        enabled: true,
        autoRefreshEnabled: false,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 60,
      );
      await store.saveAll(
        feeds: <FeedSource>[source],
        articles: <Article>[],
        settings: ReaderSettings.defaults,
      );

      Article candidate(String title) => Article(
            id: 'article_race',
            sourceId: source.id,
            title: title,
            publishedAt: DateTime.utc(2026, 12, 8),
            url: 'https://example.com/race-article',
            readState: ArticleReadState.unread,
            starred: false,
            savedForLater: false,
          );

      final firstResult = await store.mergeManualRefreshResults(
        refreshes: <({
          FeedSource source,
          String? fetchedTitle,
          String? fetchedSiteUrl,
          String? fetchedIconUrl,
          List<Article> articles,
        })>[
          (
            source: source,
            fetchedTitle: null,
            fetchedSiteUrl: null,
            fetchedIconUrl: null,
            articles: <Article>[candidate('Newer result')],
          ),
        ],
        fetchedAt: DateTime.utc(2026, 12, 8, 10, 2),
      );
      final staleResult = await store.mergeManualRefreshResults(
        refreshes: <({
          FeedSource source,
          String? fetchedTitle,
          String? fetchedSiteUrl,
          String? fetchedIconUrl,
          List<Article> articles,
        })>[
          (
            source: source,
            fetchedTitle: null,
            fetchedSiteUrl: null,
            fetchedIconUrl: null,
            articles: <Article>[candidate('Older result')],
          ),
        ],
        fetchedAt: DateTime.utc(2026, 12, 8, 10, 1),
      );
      final PersistedReaderState persisted = await store.load();

      expect(firstResult.updatedSources, hasLength(1));
      expect(staleResult.updatedSources, isEmpty);
      expect(persisted.articles.single.title, 'Newer result');
      expect(
        persisted.feeds.single.lastFetchedAt,
        DateTime.utc(2026, 12, 8, 10, 2),
      );
    });
  });
}
