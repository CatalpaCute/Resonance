import 'dart:async';
import 'dart:io';

import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:drift/native.dart' show SqliteException;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rsstool/src/models/article.dart';
import 'package:rsstool/src/models/feed_source.dart';
import 'package:rsstool/src/models/reader_settings.dart';
import 'package:rsstool/src/services/auto_refresh_engine.dart';
import 'package:rsstool/src/services/cloud_service_router.dart';
import 'package:rsstool/src/services/json_store.dart';
import 'package:rsstool/src/services/opml_service.dart';
import 'package:rsstool/src/services/rss_service.dart';
import 'package:rsstool/src/services/subscription_service.dart';
import 'package:rsstool/src/state/reader_controller.dart';
import 'package:rsstool/src/storage/library_database.dart';

import 'test_support/fake_official_cloud_service.dart';

FeedSource _feed(String id) => FeedSource(
  id: id,
  title: id,
  url: 'https://example.org/$id',
  enabled: true,
  autoRefreshEnabled: true,
  notificationEnabled: true,
  autoRefreshIntervalMinutes: 60,
);

http.Response _rss(String id, {String? etag, String padding = ''}) =>
    http.Response(
      '<rss version="2.0"><channel><title>$id</title><item><title>$id</title>'
      '<guid>$id</guid><link>https://example.org/articles/$id</link>'
      '<description>sample</description></item>$padding</channel></rss>',
      200,
      headers: {'etag': ?etag},
    );

void main() {
  late Directory directory;
  late JsonStore store;
  late ReaderController controller;
  late Future<http.Response> Function(http.Request) handler;
  final settings = ReaderSettings.defaults.copyWith(
    autoRefreshMode: AutoRefreshMode.allOn,
  );
  JsonStore open() =>
      JsonStore(documentsDirectoryResolver: () async => directory);
  RssService network() => RssService(clientFactory: () => MockClient(handler));
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('rss-pipeline');
    store = open();
    handler = (request) async =>
        _rss(request.url.pathSegments.last, etag: '"one"');
    controller = ReaderController(
      store: store,
      cloudServiceResolver: DefaultCloudServiceResolver(
        officialCloudService: FakeOfficialCloudService(),
      ),
      rssService: RssService(
        clientFactory: () => MockClient((request) => handler(request)),
      ),
    );
  });
  tearDown(() async {
    controller.dispose();
    await store.close();
    await directory.delete(recursive: true);
  });

  test(
    'a restarted worker sends validators only at the resolved URL and a 304 skips articles',
    () async {
      final requests = <http.Request>[];
      handler = (request) async {
        requests.add(request);
        if (request.url.path == '/original') {
          return http.Response('', 301, headers: {'location': '/final'});
        }
        if (requests.length <= 2) {
          final body = _rss('item').body;
          return http.Response(
            body,
            200,
            headers: {
              'etag': '"one"',
              'last-modified': 'Thu, 01 Jan 2026 00:00:00 GMT',
            },
          );
        }
        return http.Response('', 304, headers: {'etag': '"two"'});
      };
      await store.saveSettings(settings);
      await controller.initialize();
      await controller.addFeed(url: 'example.org/original');
      await controller.toggleStarred(controller.articles.single);
      final original = controller.feeds.single;
      await store.close();
      store = open();
      final db = LibraryDatabase.openAt(
        '${directory.path}/rsstool/library.sqlite',
      );
      await db.customStatement(
        "CREATE TRIGGER forbid_replay BEFORE UPDATE ON articles BEGIN SELECT RAISE(ABORT, 'unexpected rewrite'); END",
      );
      await db.close();
      final worker = AutoRefreshEngine(store: store, rssService: network());
      final run = await worker.refreshPersistedDueFeeds(
        now: DateTime.now().add(const Duration(days: 2)),
      );
      expect(run.refreshedCount, 1);
      expect(run.sourceUpdates, isEmpty);
      expect(requests, hasLength(4));
      expect(requests[2].headers['if-none-match'], isNull);
      expect(requests[3].headers['if-none-match'], '"one"');
      expect(
        requests[3].headers['if-modified-since'],
        'Thu, 01 Jan 2026 00:00:00 GMT',
      );
      final state = await store.load();
      expect(state.articles.single.starred, isTrue);
      expect(state.feeds.single.sync.validators?.etag, '"two"');
      expect(
        state.feeds.single.refreshRevision,
        greaterThan(original.refreshRevision),
      );
      expect(state.feeds.single.toJson().containsKey('etag'), isFalse);
    },
  );

  test(
    'failed commit rolls back validators, retry obtains the missing body',
    () async {
      final source = _feed('one');
      await store.saveFeeds([source]);
      final service = SubscriptionService(store, network());
      final db = LibraryDatabase.openAt(
        '${directory.path}/rsstool/library.sqlite',
      );
      addTearDown(db.close);
      await db.customStatement(
        "CREATE TRIGGER fail_write BEFORE INSERT ON articles BEGIN SELECT RAISE(ABORT, 'failed insert'); END",
      );
      await expectLater(service.refresh(source), throwsA(anything));
      expect(
        (await store.loadRefreshSchedule()).feeds.single.sync.validators,
        isNull,
      );
      await db.customStatement('DROP TRIGGER fail_write');
      handler = (request) async {
        expect(request.headers['if-none-match'], isNull);
        return _rss('one', etag: '"two"');
      };
      await service.refresh(source);
      final state = await store.load();
      expect(state.articles, hasLength(1));
      expect(state.feeds.single.sync.validators?.etag, '"two"');
    },
  );

  test(
    'fast feed appears before a blocked peer and cancellation keeps committed data',
    () async {
      await store.saveFeeds([_feed('slow'), _feed('fast')]);
      await controller.initialize();
      final blocked = Completer<http.Response>();
      handler = (request) async => request.url.path == '/slow'
          ? blocked.future
          : _rss('fast', etag: '"fast"');
      final visible = Completer<void>();
      controller.addListener(() {
        if (!visible.isCompleted && controller.articles.isNotEmpty) {
          visible.complete();
        }
      });
      final running = controller.refreshAllFeeds();
      await visible.future.timeout(const Duration(seconds: 5));
      expect(controller.isBusy, isTrue);
      expect((await store.load()).articles.single.title, 'fast');
      await controller.toggleStarred(controller.articles.single);
      controller.cancelManualRefresh();
      blocked.complete(_rss('slow'));
      await running;
      final state = await store.load();
      expect(state.articles.single.starred, isTrue);
      expect(state.feeds.first.sync.lastCheckedAt, isNull);
      expect(controller.canCancelManualRefresh, isFalse);
      expect(controller.isBusy, isFalse);
      handler = (request) async => http.Response('', 304);
      await controller.refreshSource('fast');
      await controller.refreshSource('fast');
      expect(
        controller.feeds.last.refreshRevision,
        greaterThan(state.feeds.last.refreshRevision + 1),
      );
    },
  );

  test(
    'failed auto refresh persists backoff and retries only the due source',
    () async {
      await store.saveAll(
        feeds: [_feed('one'), _feed('two')],
        articles: [],
        settings: settings,
      );
      late DateTime retryDeadline;
      handler = (request) async {
        if (request.url.path != '/one') return _rss('two');
        // Retry-After starts at the response, before the failure is persisted.
        retryDeadline = DateTime.now().toUtc().add(const Duration(seconds: 900));
        return http.Response('', 429, headers: {'retry-after': '900'});
      };
      final engine = AutoRefreshEngine(store: store, rssService: network());
      final result = await engine.refreshPersistedDueFeeds();
      expect(result.attemptedCount, 2);
      expect(result.refreshedCount, 1);
      final state = await store.loadRefreshSchedule();
      final failed = state.feeds.first;
      expect(failed.sync.consecutiveFailures, 1);
      expect(failed.sync.nextRetryAt!.isBefore(retryDeadline), isFalse);
      expect(engine.dueFeeds(settings: settings, feeds: [failed]), isEmpty);
      handler = (request) async => _rss('one');
      final retry = AutoRefreshEngine(store: store, rssService: network());
      await retry.refreshPersistedDueFeeds(now: failed.sync.nextRetryAt);
      final recovered = (await store.load()).feeds.first;
      expect(recovered.sync.nextRetryAt, isNull);
      expect(recovered.sync.consecutiveFailures, 0);
    },
  );

  test(
    'automatic commit errors release the attempt and propagate to the scheduler',
    () async {
      final source = _feed('one');
      await store.saveAll(feeds: [source], articles: [], settings: settings);
      final db = LibraryDatabase.openAt(
        '${directory.path}/rsstool/library.sqlite',
      );
      addTearDown(db.close);
      await db.customStatement(
        "CREATE TRIGGER fail_write BEFORE INSERT ON articles BEGIN SELECT RAISE(ABORT, 'failed insert'); END",
      );
      final engine = AutoRefreshEngine(store: store, rssService: network());
      await expectLater(engine.refreshPersistedDueFeeds(), throwsA(anything));
      final state = await store.load();
      expect(state.articles, isEmpty);
      expect(state.feeds.single.sync.consecutiveFailures, 0);
      expect(state.feeds.single.sync.validators, isNull);
      await db.customStatement('DROP TRIGGER fail_write');
      final result = await engine.refreshPersistedDueFeeds(
        now: DateTime.now().add(const Duration(days: 2)),
      );
      expect(result.refreshedCount, 1);
    },
  );

  test(
    'an initially busy import rechecks URLs after the writer commits',
    () async {
      final path = '${directory.path}/contention.sqlite';
      final writer = LibraryDatabase.openAt(path);
      final importer = LibraryDatabase.openAt(path);
      addTearDown(writer.close);
      addTearDown(importer.close);
      await writer.loadFeeds();
      await importer.customStatement('PRAGMA busy_timeout = 0');
      late Future<void> check;
      await writer.transaction(() async {
        await writer.importSubscriptions([_feed('one')]);
        check = expectLater(
          importer.importSubscriptions([
            _feed('two').copyWith(url: 'HTTPS://EXAMPLE.org/one#top'),
            _feed('three'),
          ]),
          completion(1),
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await check;
      expect((await writer.loadFeeds()).map((feed) => feed.id), [
        'one',
        'three',
      ]);
    },
  );

  test(
    'a persistent writer lock fails cleanly and the connection recovers',
    () async {
      final path = '${directory.path}/locked.sqlite';
      final writer = LibraryDatabase.openAt(path);
      final importer = LibraryDatabase.openAt(path);
      addTearDown(writer.close);
      addTearDown(importer.close);
      await writer.loadFeeds();
      await importer.customStatement('PRAGMA busy_timeout = 0');
      await writer.transaction(() async {
        await expectLater(
          importer.importSubscriptions([_feed('one')]),
          throwsA(
            isA<DriftRemoteException>().having(
              (e) => e.remoteCause,
              'remoteCause',
              isA<SqliteException>().having((e) => e.resultCode, 'resultCode', 5),
            ),
          ),
        );
      });
      expect(await importer.loadFeeds(), isEmpty);
      expect(await importer.importSubscriptions([_feed('one')]), 1);
    },
  );

  test('a busy error inside a transaction never replays its body', () async {
    final db = LibraryDatabase.openAt('${directory.path}/rollback.sqlite');
    addTearDown(db.close);
    final failure = SqliteException(
      extendedResultCode: 5,
      message: 'database is locked',
      causingStatement: 'BEGIN IMMEDIATE',
    );
    var calls = 0;
    await expectLater(
      db.transaction<void>(() async {
        calls++;
        await db.importSubscriptions([_feed('one')]);
        throw failure;
      }),
      throwsA(same(failure)),
    );
    expect(calls, 1);
    expect(await db.loadFeeds(), isEmpty);
  });

  test(
    'concurrent stores deduplicate canonical URLs inside the transaction',
    () async {
      final other = open();
      addTearDown(other.close);
      await store.loadRefreshSchedule();
      await other.loadRefreshSchedule();
      final results = await Future.wait([
        store.importSubscriptions([_feed('one')]),
        other.importSubscriptions([
          _feed('two').copyWith(url: 'HTTPS://EXAMPLE.org/one#top'),
        ]),
      ]);
      expect(results, unorderedEquals([0, 1]));
      expect((await store.load()).feeds.single.url, _feed('one').url);
    },
  );

  test(
    'manual, OPML and immediate batch additions share canonical deduplication',
    () async {
      var calls = 0;
      handler = (request) async {
        calls++;
        return _rss('site');
      };
      await controller.initialize();
      await controller.addFeed(url: 'HTTPS://EXAMPLE.org/feed#top');
      expect(controller.feeds.single.url, 'https://example.org/feed');
      expect(
        SubscriptionService.normalizeInput('example.org:8080/a#b'),
        'https://example.org:8080/a',
      );
      expect(
        () => SubscriptionService.normalizeInput('ftp://example.org/feed'),
        throwsFormatException,
      );
      expect(
        () => SubscriptionService.normalizeInput('mailto:feed'),
        throwsFormatException,
      );
      final count = await controller.importOpmlEntries(const [
        OpmlEntry(url: 'https://example.org/feed', title: 'duplicate'),
        OpmlEntry(
          url: 'https://example.org/imported',
          title: 'other',
          groups: ['Folder'],
        ),
      ]);
      expect(count, 1);
      await controller.quickAddFeedFromOnboarding(
        url: 'example.org/imported#fragment',
      );
      expect(calls, 1);
      expect(controller.feeds, hasLength(2));
      expect(controller.feeds.last.folderId, contains('Folder'));
      expect(controller.articles, hasLength(1));
    },
  );

  test(
    'a stale response cannot replace a newer body or its validators in the same second',
    () async {
      final source = _feed('one');
      await store.saveFeeds([source]);
      final service = SubscriptionService(store, network());
      final initial = (await service.refresh(source))!.updatedSources.single;
      final started = Completer<void>();
      final blocked = Completer<http.Response>();
      handler = (request) async {
        started.complete();
        return blocked.future;
      };
      final stale = service.refresh(initial);
      await started.future;
      handler = (request) async => _rss('new', etag: '"new"');
      final latest = (await service.refresh(initial))!.updatedSources.single;
      blocked.complete(_rss('stale', etag: '"stale"'));
      expect((await stale)!.updatedSources, isEmpty);
      final state = await store.load();
      expect(state.feeds.single.refreshRevision, latest.refreshRevision);
      expect(state.feeds.single.sync.validators?.etag, '"new"');
      expect(
        state.articles.map((a) => a.title),
        unorderedEquals(['one', 'new']),
      );
    },
  );

  test(
    'automatic workers publish fast results and reconcile another worker’s commit',
    () async {
      await store.saveAll(
        feeds: [_feed('slow'), _feed('fast')],
        articles: [],
        settings: settings,
      );
      await controller.initialize();
      final blocked = Completer<http.Response>();
      final visible = Completer<void>();
      handler = (request) async =>
          request.url.path == '/slow' ? blocked.future : _rss('fast');
      final engine = AutoRefreshEngine(store: store, rssService: network());
      final run = engine.refreshPersistedDueFeeds(
        onCommitted: (commit) {
          if (commit.updatedSources.single.id == 'fast') visible.complete();
        },
      );
      await visible.future.timeout(const Duration(seconds: 5));
      expect((await store.load()).articles.single.title, 'fast');
      blocked.complete(_rss('slow'));
      expect((await run).sourceUpdates, hasLength(2));
      expect((await controller.refreshDueAutoRefreshFeeds()).attemptedCount, 0);
      expect(controller.articles, hasLength(2));
      expect(controller.dueAutoRefreshFeeds(), isEmpty);
    },
  );

  test(
    'a collision in the last SQL parameter batch rolls back the entire refresh',
    () async {
      final source = _feed('one');
      final other = _feed('other');
      final existing = Article(
        id: 'foreign',
        sourceId: other.id,
        title: 'kept',
        publishedAt: DateTime.utc(2025),
        url: 'https://example.org/story',
        readState: ArticleReadState.read,
        starred: true,
        savedForLater: true,
      );
      await store.saveAll(
        feeds: [source, other],
        articles: [existing],
        settings: settings,
      );
      final incoming = List.generate(
        1001,
        (i) => existing.copyWith(
          id: i == 1000 ? existing.id : 'article-$i',
          sourceId: source.id,
          url: 'https://example.org/story/$i',
        ),
      );
      await expectLater(
        store.mergeManualRefreshResults(
          refreshes: [
            (
              source: source,
              fetchedTitle: null,
              fetchedSiteUrl: null,
              fetchedIconUrl: null,
              articles: incoming,
            ),
          ],
          fetchedAt: DateTime.now(),
        ),
        throwsStateError,
      );
      final state = await store.load();
      expect(state.articles.single.sourceId, other.id);
      expect(state.feeds.first.lastFetchedAt, isNull);
    },
  );

  test('large RSS and HTML responses use the worker parser', () async {
    final padding = ' ' * (150 * 1024);
    handler = (request) async => request.url.path == '/page'
        ? http.Response(
            '<html><head><link rel="alternate" type="application/rss+xml" href="/feed"></head><body>$padding</body></html>',
            200,
          )
        : _rss('large', padding: padding);
    final service = network();
    expect(
      (await service.fetchFeed(
        'https://example.org/feed',
      )).articles.single.title,
      'large',
    );
    expect(
      (await service.discoverFeeds('https://example.org/page')).single.url,
      'https://example.org/feed',
    );
  });

  test(
    'both pre-release v2 schemas migrate without losing existing content',
    () async {
      for (final hasIdentity in [true, false]) {
        final path = '${directory.path}/db-$hasIdentity.sqlite';
        final db = LibraryDatabase.openAt(path);
        final source = _feed('old');
        await db.saveAll(
          feeds: [source],
          articles: [
            Article(
              id: 'old',
              sourceId: source.id,
              title: 'saved',
              publishedAt: DateTime.utc(2025),
              url: 'https://example.org/story',
              readState: ArticleReadState.read,
              starred: true,
              savedForLater: true,
              entryIdentity: 'publisher:abc',
            ),
          ],
          settings: settings,
        );
        for (final name in [
          'resolved_url',
          'etag',
          'last_modified',
          'last_checked_at',
          'consecutive_failures',
          'next_retry_at',
          if (hasIdentity) ...['refresh_revision', 'sort_position'],
        ]) {
          await db.customStatement(
            'ALTER TABLE feed_sources DROP COLUMN $name',
          );
        }
        if (!hasIdentity) {
          await db.customStatement(
            'ALTER TABLE articles DROP COLUMN entry_identity',
          );
          await db.customStatement(
            'ALTER TABLE articles DROP COLUMN published_at_estimated',
          );
        }
        await db.customStatement('PRAGMA user_version=2');
        await db.close();
        final next = LibraryDatabase.openAt(path);
        try {
          final state = await next.loadSnapshot();
          expect(state.feeds.single.id, source.id);
          expect(state.articles.single.starred, isTrue);
          expect(
            state.articles.single.entryIdentity,
            hasIdentity ? 'publisher:abc' : null,
          );
        } finally {
          await next.close();
        }
      }
    },
  );
}
