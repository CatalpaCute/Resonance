import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsstool/src/models/article.dart';
import 'package:rsstool/src/models/feed_source.dart';
import 'package:rsstool/src/models/reader_settings.dart';
import 'package:rsstool/src/services/auto_refresh_engine.dart';
import 'package:rsstool/src/services/json_store.dart';
import 'package:rsstool/src/services/rss_service.dart';

void main() {
  group('AutoRefreshEngine', () {
    final AutoRefreshEngine engine = AutoRefreshEngine.defaultInstance();

    test(
        'preserves article state changed while a background refresh is fetching',
        () async {
      final Directory directory = await Directory.systemTemp.createTemp();
      final JsonStore foregroundStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      final JsonStore workerStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      final _PausedFeedRequest rssService = _PausedFeedRequest();
      final AutoRefreshEngine worker = AutoRefreshEngine(
        store: workerStore,
        rssService: rssService,
      );
      addTearDown(() async {
        await worker.close();
        await foregroundStore.close();
        await directory.delete(recursive: true);
      });

      final ReaderSettings settings = ReaderSettings.defaults.copyWith(
        autoRefreshMode: AutoRefreshMode.allOn,
      );
      final FeedSource feed = FeedSource(
        id: 'feed_1',
        title: 'Feed One',
        url: 'https://example.com/rss.xml',
        enabled: true,
        autoRefreshEnabled: false,
        notificationEnabled: true,
        autoRefreshIntervalMinutes: 60,
      );
      final Article article = Article(
        id: 'article_1',
        sourceId: feed.id,
        title: 'Original title',
        publishedAt: DateTime.parse('2026-05-18T12:00:00Z'),
        url: 'https://example.com/article-1',
        readState: ArticleReadState.unread,
        starred: false,
        savedForLater: false,
      );
      await foregroundStore.saveAll(
        feeds: <FeedSource>[feed],
        articles: <Article>[article],
        settings: settings,
      );

      final Future<AutoRefreshRunResult> running =
          worker.refreshPersistedDueFeeds();
      await rssService.started.future;

      await foregroundStore.saveChanges(
        feeds: <FeedSource>[
          feed.copyWith(title: 'Renamed Feed', folderId: 'folder_1'),
        ],
        articles: <Article>[
          article.copyWith(
            readState: ArticleReadState.read,
            starred: true,
            savedForLater: true,
          ),
        ],
      );
      rssService.response.complete(
        ParsedFeedResult(
          title: 'Feed One',
          url: feed.url,
          articles: <ParsedArticleDraft>[
            ParsedArticleDraft(
              title: 'Updated title',
              url: article.url,
              publishedAt: article.publishedAt,
            ),
          ],
        ),
      );

      final AutoRefreshRunResult result = await running;
      final PersistedReaderState persisted = await foregroundStore.load();

      expect(result.refreshedCount, 1);
      expect(persisted.feeds.single.title, 'Renamed Feed');
      expect(persisted.feeds.single.folderId, 'folder_1');
      expect(persisted.feeds.single.lastAutoRefreshAttemptAt, isNotNull);
      expect(persisted.articles.single.title, 'Updated title');
      expect(persisted.articles.single.readState, ArticleReadState.read);
      expect(persisted.articles.single.starred, isTrue);
      expect(persisted.articles.single.savedForLater, isTrue);
    });

    test('does not recreate a feed deleted while its refresh is fetching',
        () async {
      final Directory directory = await Directory.systemTemp.createTemp();
      final JsonStore foregroundStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      final JsonStore workerStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      final _PausedFeedRequest rssService = _PausedFeedRequest();
      final AutoRefreshEngine worker = AutoRefreshEngine(
        store: workerStore,
        rssService: rssService,
      );
      addTearDown(() async {
        await worker.close();
        await foregroundStore.close();
        await directory.delete(recursive: true);
      });

      final ReaderSettings settings = ReaderSettings.defaults.copyWith(
        autoRefreshMode: AutoRefreshMode.allOn,
      );
      final FeedSource feed = FeedSource(
        id: 'feed_1',
        title: 'Feed One',
        url: 'https://example.com/rss.xml',
        enabled: true,
        autoRefreshEnabled: false,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 60,
      );
      await foregroundStore.saveAll(
        feeds: <FeedSource>[feed],
        articles: <Article>[],
        settings: settings,
      );

      final Future<AutoRefreshRunResult> running =
          worker.refreshPersistedDueFeeds();
      await rssService.started.future;

      await foregroundStore.saveChanges(
        feeds: <FeedSource>[],
        articles: <Article>[],
      );
      rssService.response.complete(
        ParsedFeedResult(
          title: 'Feed One',
          url: feed.url,
          articles: <ParsedArticleDraft>[
            ParsedArticleDraft(
              title: 'Late article',
              url: 'https://example.com/late-article',
              publishedAt: DateTime.parse('2026-05-18T12:00:00Z'),
            ),
          ],
        ),
      );

      final AutoRefreshRunResult result = await running;
      final PersistedReaderState persisted = await foregroundStore.load();

      expect(result.attemptedCount, 1);
      expect(result.refreshedCount, 0);
      expect(persisted.feeds, isEmpty);
      expect(persisted.articles, isEmpty);
    });

    test('does not apply a fetch result after the feed URL changes',
        () async {
      final Directory directory = await Directory.systemTemp.createTemp();
      final JsonStore foregroundStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      final JsonStore workerStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      final _PausedFeedRequest rssService = _PausedFeedRequest();
      final AutoRefreshEngine worker = AutoRefreshEngine(
        store: workerStore,
        rssService: rssService,
      );
      addTearDown(() async {
        await worker.close();
        await foregroundStore.close();
        await directory.delete(recursive: true);
      });

      final ReaderSettings settings = ReaderSettings.defaults.copyWith(
        autoRefreshMode: AutoRefreshMode.allOn,
      );
      final FeedSource feed = FeedSource(
        id: 'feed_1',
        title: 'Feed One',
        url: 'https://example.com/old.xml',
        enabled: true,
        autoRefreshEnabled: false,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 60,
      );
      await foregroundStore.saveAll(
        feeds: <FeedSource>[feed],
        articles: <Article>[],
        settings: settings,
      );

      final Future<AutoRefreshRunResult> running =
          worker.refreshPersistedDueFeeds();
      await rssService.started.future;

      await foregroundStore.saveChanges(
        feeds: <FeedSource>[
          feed.copyWith(url: 'https://example.com/new.xml'),
        ],
      );
      rssService.response.complete(
        ParsedFeedResult(
          title: 'Stale Feed Title',
          url: feed.url,
          articles: <ParsedArticleDraft>[
            ParsedArticleDraft(
              title: 'Stale article',
              url: 'https://example.com/stale-article',
              publishedAt: DateTime.parse('2026-05-18T12:00:00Z'),
            ),
          ],
        ),
      );

      final AutoRefreshRunResult result = await running;
      final PersistedReaderState persisted = await foregroundStore.load();

      expect(result.refreshedCount, 0);
      expect(persisted.feeds.single.url, 'https://example.com/new.xml');
      expect(persisted.feeds.single.lastFetchedAt, isNull);
      expect(persisted.articles, isEmpty);
    });

    test('does not commit a result after automatic refresh is disabled',
        () async {
      final Directory directory = await Directory.systemTemp.createTemp();
      final JsonStore foregroundStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      final JsonStore workerStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      final _PausedFeedRequest rssService = _PausedFeedRequest();
      final AutoRefreshEngine worker = AutoRefreshEngine(
        store: workerStore,
        rssService: rssService,
      );
      addTearDown(() async {
        await worker.close();
        await foregroundStore.close();
        await directory.delete(recursive: true);
      });

      final ReaderSettings settings = ReaderSettings.defaults.copyWith(
        autoRefreshMode: AutoRefreshMode.allOn,
      );
      final FeedSource feed = FeedSource(
        id: 'feed_1',
        title: 'Feed One',
        url: 'https://example.com/rss.xml',
        enabled: true,
        autoRefreshEnabled: false,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 60,
      );
      await foregroundStore.saveAll(
        feeds: <FeedSource>[feed],
        articles: <Article>[],
        settings: settings,
      );

      final Future<AutoRefreshRunResult> running =
          worker.refreshPersistedDueFeeds();
      await rssService.started.future;

      await foregroundStore.saveSettings(
        settings.copyWith(autoRefreshMode: AutoRefreshMode.allOff),
      );
      rssService.response.complete(
        ParsedFeedResult(
          title: 'Feed One',
          url: feed.url,
          articles: <ParsedArticleDraft>[
            ParsedArticleDraft(
              title: 'Late article',
              url: 'https://example.com/late-article',
              publishedAt: DateTime.parse('2026-05-18T12:00:00Z'),
            ),
          ],
        ),
      );

      final AutoRefreshRunResult result = await running;
      final PersistedReaderState persisted = await foregroundStore.load();

      expect(result.attemptedCount, 1);
      expect(result.refreshedCount, 0);
      expect(persisted.settings.autoRefreshMode, AutoRefreshMode.allOff);
      expect(persisted.feeds.single.lastFetchedAt, isNull);
      expect(persisted.feeds.single.lastAutoRefreshAttemptAt, isNotNull);
      expect(persisted.articles, isEmpty);
    });

    test('rejects results after the global refresh interval changes', () async {
      await _expectRefreshSkippedForScheduleChange(
        settings: ReaderSettings.defaults.copyWith(
          autoRefreshMode: AutoRefreshMode.allOn,
          globalAutoRefreshIntervalMinutes: 60,
        ),
        feed: FeedSource(
          id: 'feed_1',
          title: 'Feed One',
          url: 'https://example.com/rss.xml',
          enabled: true,
          autoRefreshEnabled: false,
          notificationEnabled: false,
          autoRefreshIntervalMinutes: 60,
        ),
        mutate: (JsonStore store) => store.saveSettings(
          ReaderSettings.defaults.copyWith(
            autoRefreshMode: AutoRefreshMode.allOn,
            globalAutoRefreshIntervalMinutes: 180,
          ),
        ),
      );
    });

    test('rejects results after the per-feed refresh interval changes',
        () async {
      await _expectRefreshSkippedForScheduleChange(
        settings: ReaderSettings.defaults.copyWith(
          autoRefreshMode: AutoRefreshMode.partial,
        ),
        feed: FeedSource(
          id: 'feed_1',
          title: 'Feed One',
          url: 'https://example.com/rss.xml',
          enabled: true,
          autoRefreshEnabled: true,
          notificationEnabled: false,
          autoRefreshIntervalMinutes: 60,
        ),
        mutate: (JsonStore store) => store.saveChanges(
          feeds: <FeedSource>[
            FeedSource(
              id: 'feed_1',
              title: 'Feed One',
              url: 'https://example.com/rss.xml',
              enabled: true,
              autoRefreshEnabled: true,
              notificationEnabled: false,
              autoRefreshIntervalMinutes: 180,
            ),
          ],
        ),
      );
    });

    test(
        'releases the attempt marker when a fetch fails after schedule changes',
        () async {
      final Directory directory = await Directory.systemTemp.createTemp();
      final JsonStore foregroundStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      final JsonStore workerStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      final _PausedFeedRequest rssService = _PausedFeedRequest();
      final AutoRefreshEngine worker = AutoRefreshEngine(
        store: workerStore,
        rssService: rssService,
      );
      addTearDown(() async {
        await worker.close();
        await foregroundStore.close();
        await directory.delete(recursive: true);
      });

      final ReaderSettings settings = ReaderSettings.defaults.copyWith(
        autoRefreshMode: AutoRefreshMode.partial,
      );
      final FeedSource feed = FeedSource(
        id: 'feed_1',
        title: 'Feed One',
        url: 'https://example.com/rss.xml',
        enabled: true,
        autoRefreshEnabled: true,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 60,
      );
      await foregroundStore.saveAll(
        feeds: <FeedSource>[feed],
        articles: <Article>[],
        settings: settings,
      );

      final Future<AutoRefreshRunResult> running =
          worker.refreshPersistedDueFeeds();
      await rssService.started.future;
      await foregroundStore.saveChanges(
        feeds: <FeedSource>[
          feed.copyWith(autoRefreshIntervalMinutes: 180),
        ],
      );
      rssService.response.completeError(StateError('offline'));

      final AutoRefreshRunResult result = await running;
      final PersistedReaderState persisted = await foregroundStore.load();
      final List<FeedSource> retryCandidates =
          await workerStore.markAutoRefreshAttempts(
        candidates: persisted.feeds,
        expectedSettings: persisted.settings,
        attemptedAt: DateTime.now(),
      );

      expect(result.attemptedCount, 1);
      expect(result.refreshedCount, 0);
      expect(persisted.feeds.single.autoRefreshIntervalMinutes, 180);
      expect(retryCandidates, hasLength(1));
    });

    test('applies fetched feed metadata without overwriting existing titles',
        () async {
      final Directory directory = await Directory.systemTemp.createTemp();
      final JsonStore store =
          JsonStore(documentsDirectoryResolver: () async => directory);
      final _PausedFeedRequest rssService = _PausedFeedRequest();
      final AutoRefreshEngine worker = AutoRefreshEngine(
        store: store,
        rssService: rssService,
      );
      addTearDown(() async {
        await worker.close();
        await directory.delete(recursive: true);
      });

      final ReaderSettings settings = ReaderSettings.defaults.copyWith(
        autoRefreshMode: AutoRefreshMode.allOn,
      );
      final FeedSource feed = FeedSource(
        id: 'feed_meta',
        title: '',
        url: 'https://example.com/rss.xml',
        enabled: true,
        autoRefreshEnabled: false,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 60,
      );
      await store.saveAll(
        feeds: <FeedSource>[feed],
        articles: <Article>[],
        settings: settings,
      );

      final Future<AutoRefreshRunResult> running =
          worker.refreshPersistedDueFeeds();
      await rssService.started.future;
      rssService.response.complete(
        ParsedFeedResult(
          title: 'Fetched Feed Title',
          url: feed.url,
          siteUrl: 'https://example.com',
          iconUrl: 'https://example.com/favicon.ico',
          articles: <ParsedArticleDraft>[],
        ),
      );

      final AutoRefreshRunResult result = await running;
      final PersistedReaderState persisted = await store.load();

      expect(result.refreshedCount, 1);
      expect(persisted.feeds.single.title, 'Fetched Feed Title');
      expect(persisted.feeds.single.siteUrl, 'https://example.com');
      expect(persisted.feeds.single.iconUrl, 'https://example.com/favicon.ico');
    });

    test('reclaims an expired attempt marker left behind by a crashed worker',
        () async {
      final Directory directory = await Directory.systemTemp.createTemp();
      final JsonStore foregroundStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      final JsonStore workerStore =
          JsonStore(documentsDirectoryResolver: () async => directory);
      addTearDown(() async {
        await workerStore.close();
        await foregroundStore.close();
        await directory.delete(recursive: true);
      });

      final ReaderSettings settings = ReaderSettings.defaults.copyWith(
        autoRefreshMode: AutoRefreshMode.allOn,
      );
      final FeedSource feed = FeedSource(
        id: 'feed_crashed',
        title: 'Feed Crashed',
        url: 'https://example.com/rss.xml',
        enabled: true,
        autoRefreshEnabled: false,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 60,
      );
      await foregroundStore.saveAll(
        feeds: <FeedSource>[feed],
        articles: <Article>[],
        settings: settings,
      );

      final DateTime crashedAt = DateTime.parse('2026-05-18T10:00:00Z');
      final List<FeedSource> crashedAttempts =
          await workerStore.markAutoRefreshAttempts(
        candidates: <FeedSource>[feed],
        expectedSettings: settings,
        attemptedAt: crashedAt,
      );
      expect(crashedAttempts, hasLength(1));

      // Foreground saves its older feed snapshot before the crashed worker
      // could ever release its in-flight marker.
      await foregroundStore.saveChanges(
        feeds: <FeedSource>[feed.copyWith(title: 'Renamed Feed')],
      );
      final PersistedReaderState persisted = await foregroundStore.load();

      final List<FeedSource> blockedWhileFresh =
          await workerStore.markAutoRefreshAttempts(
        candidates: persisted.feeds,
        expectedSettings: persisted.settings,
        attemptedAt: crashedAt.add(const Duration(minutes: 5)),
      );
      expect(blockedWhileFresh, isEmpty);

      final List<FeedSource> reclaimedAfterTimeout =
          await workerStore.markAutoRefreshAttempts(
        candidates: persisted.feeds,
        expectedSettings: persisted.settings,
        attemptedAt: crashedAt.add(const Duration(minutes: 15)),
      );
      expect(reclaimedAfterTimeout, hasLength(1));
    });

    test('aligns next refresh time to real-world boundaries', () {
      final DateTime now = DateTime.parse('2026-04-30T12:00:00Z');
      final ReaderSettings settings = ReaderSettings.defaults.copyWith(
        autoRefreshMode: AutoRefreshMode.partial,
      );
      final List<FeedSource> feeds = <FeedSource>[
        FeedSource(
          id: 'a',
          title: 'A',
          url: 'https://example.com/a.xml',
          enabled: true,
          autoRefreshEnabled: true,
          notificationEnabled: false,
          autoRefreshIntervalMinutes: 15,
          lastFetchedAt: DateTime.parse('2026-04-30T11:50:00Z'),
        ),
        FeedSource(
          id: 'b',
          title: 'B',
          url: 'https://example.com/b.xml',
          enabled: true,
          autoRefreshEnabled: true,
          notificationEnabled: false,
          autoRefreshIntervalMinutes: 180,
          lastFetchedAt: DateTime.parse('2026-04-30T10:00:00Z'),
        ),
        FeedSource(
          id: 'c',
          title: 'C',
          url: 'https://example.com/c.xml',
          enabled: true,
          autoRefreshEnabled: true,
          notificationEnabled: false,
          autoRefreshIntervalMinutes: 1440,
          lastFetchedAt: DateTime.parse('2026-04-29T12:05:00Z'),
        ),
      ];

      final DateTime? nextAt = engine.nextRefreshAt(
        settings: settings,
        feeds: feeds,
        now: now,
      );
      final List<FeedSource> dueFeeds = engine.dueFeeds(
        settings: settings,
        feeds: feeds,
        now: now,
      );

      expect(nextAt?.toUtc(), DateTime.parse('2026-04-30T00:00:00Z'));
      expect(dueFeeds.map((FeedSource source) => source.id), <String>['a', 'b', 'c']);
    });

    test('treats first-time enabled source as due in the current aligned slot', () {
      final DateTime now = DateTime.parse('2026-04-30T12:07:00Z');
      final ReaderSettings settings = ReaderSettings.defaults.copyWith(
        autoRefreshMode: AutoRefreshMode.partial,
      );
      final FeedSource firstRunFeed = FeedSource(
        id: 'fresh',
        title: 'Fresh',
        url: 'https://example.com/fresh.xml',
        enabled: true,
        autoRefreshEnabled: true,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 60,
      );

      final DateTime? nextAt = engine.nextRefreshTimeForSource(
        settings: settings,
        source: firstRunFeed,
        now: now,
      );

      expect(nextAt?.toUtc(), DateTime.parse('2026-04-30T12:00:00Z'));
    });

    test('all-on mode uses global aligned interval without overriding per-source values', () {
      final DateTime now = DateTime.parse('2026-04-30T12:31:00Z');
      final ReaderSettings settings = ReaderSettings.defaults.copyWith(
        autoRefreshMode: AutoRefreshMode.allOn,
        globalAutoRefreshIntervalMinutes: 60,
      );
      final FeedSource feed = FeedSource(
        id: 'locked',
        title: 'Locked',
        url: 'https://example.com/locked.xml',
        enabled: true,
        autoRefreshEnabled: false,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 4320,
        lastFetchedAt: DateTime.parse('2026-04-30T11:30:00Z'),
      );

      final DateTime? nextAt = engine.nextRefreshTimeForSource(
        settings: settings,
        source: feed,
        now: now,
      );

      expect(nextAt?.toUtc(), DateTime.parse('2026-04-30T12:00:00Z'));
      expect(feed.autoRefreshIntervalMinutes, 4320);
    });

    test('marks source due when last refresh happened before current aligned slot', () {
      final DateTime now = DateTime.parse('2026-04-30T22:36:00Z');
      final ReaderSettings settings = ReaderSettings.defaults.copyWith(
        autoRefreshMode: AutoRefreshMode.partial,
      );
      final FeedSource feed = FeedSource(
        id: 'fifteen',
        title: 'Fifteen',
        url: 'https://example.com/fifteen.xml',
        enabled: true,
        autoRefreshEnabled: true,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 15,
        lastFetchedAt: DateTime.parse('2026-04-30T22:16:00Z'),
      );

      final DateTime? nextAt = engine.nextRefreshTimeForSource(
        settings: settings,
        source: feed,
        now: now,
      );

      expect(nextAt?.toUtc(), DateTime.parse('2026-04-30T22:30:00Z'));
      expect(
        engine.dueFeeds(
          settings: settings,
          feeds: <FeedSource>[feed],
          now: now,
        ).single.id,
        'fifteen',
      );
    });
  });
}



Future<void> _expectRefreshSkippedForScheduleChange({
  required ReaderSettings settings,
  required FeedSource feed,
  required Future<void> Function(JsonStore store) mutate,
}) async {
  final Directory directory = await Directory.systemTemp.createTemp();
  final JsonStore foregroundStore =
      JsonStore(documentsDirectoryResolver: () async => directory);
  final JsonStore workerStore =
      JsonStore(documentsDirectoryResolver: () async => directory);
  final _PausedFeedRequest rssService = _PausedFeedRequest();
  final AutoRefreshEngine worker = AutoRefreshEngine(
    store: workerStore,
    rssService: rssService,
  );
  try {
    await foregroundStore.saveAll(
      feeds: <FeedSource>[feed],
      articles: <Article>[],
      settings: settings,
    );

    final Future<AutoRefreshRunResult> running =
        worker.refreshPersistedDueFeeds();
    await rssService.started.future;
    await mutate(foregroundStore);
    rssService.response.complete(
      ParsedFeedResult(
        title: 'Feed One',
        url: feed.url,
        articles: <ParsedArticleDraft>[
          ParsedArticleDraft(
            title: 'Stale article',
            url: 'https://example.com/stale-article',
            publishedAt: DateTime.parse('2026-05-18T12:00:00Z'),
          ),
        ],
      ),
    );

    final AutoRefreshRunResult result = await running;
    final PersistedReaderState persisted = await foregroundStore.load();

    expect(result.attemptedCount, 1);
    expect(result.refreshedCount, 0);
    expect(persisted.feeds.single.lastFetchedAt, isNull);
    expect(persisted.articles, isEmpty);
  } finally {
    await worker.close();
    await foregroundStore.close();
    await directory.delete(recursive: true);
  }
}

class _PausedFeedRequest extends RssService {
  final Completer<void> started = Completer<void>();
  final Completer<ParsedFeedResult> response = Completer<ParsedFeedResult>();

  @override
  Future<ParsedFeedResult> fetchSubscription(FeedSource source) {
    if (!started.isCompleted) {
      started.complete();
    }
    return response.future;
  }
}
