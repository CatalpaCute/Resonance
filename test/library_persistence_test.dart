import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:rsstool/src/models/article.dart';
import 'package:rsstool/src/models/feed_refresh.dart';
import 'package:rsstool/src/models/feed_source.dart';
import 'package:rsstool/src/models/reader_settings.dart';
import 'package:rsstool/src/services/cloud_service_router.dart';
import 'package:rsstool/src/services/json_store.dart';
import 'package:rsstool/src/services/rss_service.dart';
import 'package:rsstool/src/state/reader_controller.dart';
import 'package:rsstool/src/storage/library_database.dart';
import 'package:rsstool/src/ui/reader_app.dart';

import 'test_support/fake_official_cloud_service.dart';

FeedSource feed(String id) => FeedSource(
  id: id,
  title: id,
  url: 'https://example.com/$id.xml',
  enabled: true,
  autoRefreshEnabled: true,
  notificationEnabled: false,
  autoRefreshIntervalMinutes: 60,
);

Article article(int index) => Article(
  id: 'article-$index',
  sourceId: 'news',
  title: 'Article $index',
  publishedAt: DateTime.utc(2026, 1, 1, 0, index),
  url: 'https://example.com/$index',
  readState: ArticleReadState.unread,
  starred: false,
  savedForLater: false,
);

void main() {
  late Directory documents;
  late Directory root;
  late JsonStore store;
  late JsonStore background;
  late ReaderController controller;
  final fetchedAt = DateTime.utc(2026, 2);

  setUp(() async {
    documents = await Directory.systemTemp.createTemp('library-test-');
    root = await Directory(path.join(documents.path, 'rsstool')).create();
    store = JsonStore(documentsDirectoryResolver: () async => documents);
    background = JsonStore(documentsDirectoryResolver: () async => documents);
    controller = ReaderController(
      store: store,
      cloudServiceResolver: DefaultCloudServiceResolver(
        officialCloudService: FakeOfficialCloudService(),
      ),
      rssService: _TestRssService(),
    );
  });

  tearDown(() async {
    controller.dispose();
    await store.close();
    await background.close();
    await documents.delete(recursive: true);
  });

  Future<void> seed() async {
    await store.saveAll(
      feeds: [feed('news'), feed('other')],
      articles: List.generate(100, article),
      settings: ReaderSettings.defaults,
    );
    await controller.initialize();
  }

  Future<int> refresh(FeedSource source, List<Article> items) async {
    final result = await background.mergeManualRefreshResults(
      refreshes: [
        (
          source: source,
          fetchedTitle: null,
          fetchedSiteUrl: 'https://example.com/new',
          fetchedIconUrl: null,
          articles: items,
        ),
      ],
      fetchedAt: fetchedAt,
    );
    return result.updatedSources.length;
  }

  test(
    'stale article actions preserve all 110 rows and the latest fields',
    () async {
      await seed();
      final stale = controller.articles.last;
      await refresh(controller.feeds.first, [
        stale.copyWith(content: 'new body'),
        for (var index = 100; index < 110; index++) article(index),
      ]);
      await background.updateArticleFlags(stale.id, savedForLater: true);
      expect(controller.articles, hasLength(100));
      await controller.toggleStarred(stale);
      await controller.selectArticle(stale, openInReaderRoute: true);
      final snapshot = await background.load();
      expect(snapshot.articles, hasLength(110));
      final updated = snapshot.articles.last;
      expect(updated.content, 'new body');
      expect(updated.isRead, isTrue);
      expect(updated.starred, isTrue);
      expect(updated.savedForLater, isTrue);
      expect(controller.selectedArticle?.content, 'new body');
      await controller.completeReadLaterArticle(updated);
      await controller.toggleReadState(updated);
      await controller.toggleSavedForLater(stale);
      final result = (await background.load()).articles.last;
      expect(result.isRead, isFalse);
      expect(result.starred, isTrue);
      expect(result.savedForLater, isTrue);
      await background.deleteFeed('news');
      await controller.toggleStarred(stale);
      expect((await background.load()).articles, isEmpty);
      expect(controller.selectedArticle, isNull);
    },
  );

  test(
    'feed edits, moves and deletes preserve concurrent additions and settings',
    () async {
      await seed();
      final original = controller.feeds.first;
      await refresh(original, [article(100)]);
      await background.addSubscriptions([feed('new')], const {}, prepend: true);
      await background.editSubscription(
        original,
        original.copyWith(notificationEnabled: true),
        null,
      );
      await background.updateSettings(
        (settings) => settings.copyWith(themeId: 'other'),
      );
      await controller.applyRefreshPreset(180);
      await controller.setDesktopSidebarCollapsed(true);
      await controller.moveFeed(0, 2);
      await controller.updateFeed(
        original: original,
        url: original.url,
        title: 'Renamed',
        autoRefreshEnabled: true,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 60,
      );
      final snapshot = await background.load();
      expect(snapshot.feeds.map((item) => item.id), ['new', 'other', 'news']);
      expect(snapshot.feeds.last.title, 'Renamed');
      expect(snapshot.feeds.last.notificationEnabled, isTrue);
      expect(snapshot.feeds.last.siteUrl, 'https://example.com/new');
      expect(snapshot.feeds.last.lastFetchedAt, fetchedAt);
      expect(snapshot.settings.themeId, 'other');
      expect(snapshot.settings.globalAutoRefreshIntervalMinutes, 180);
      expect(snapshot.settings.desktopSidebarCollapsed, isTrue);
      expect(snapshot.articles, hasLength(101));
      await controller.removeFeed('other');
      await controller.addFeed(url: 'https://example.com/add.xml');
      final added = (await background.load()).feeds.first;
      expect(added.url, 'https://example.com/add.xml');
      await controller.removeFeed('news');
      final remaining = await background.load();
      expect(remaining.feeds.map((item) => item.id), [added.id, 'new']);
      expect(remaining.articles.single.sourceId, added.id);
    },
  );

  test(
    'refresh revisions reject a superseded request at the same instant',
    () async {
      await seed();
      await refresh(controller.feeds.first, []);
      final request = (await store.load()).feeds.first;
      expect(await refresh(request, [article(100)]), 1);
      expect(await refresh(request, [article(101)]), 0);
      expect((await store.load()).articles, hasLength(101));
    },
  );

  test('a collision rolls back the URL change and fetched articles', () async {
    await seed();
    final original = controller.feeds.last;
    await expectLater(
      background.editSubscription(
        original,
        original.copyWith(url: 'https://example.com/test.xml'),
        FeedRefresh((
          source: original,
          fetchedTitle: original.title,
          fetchedIconUrl: null,
          fetchedSiteUrl: null,
          articles: [article(0).copyWith(sourceId: original.id)],
        )),
      ),
      throwsStateError,
    );
    final persisted = await store.load();
    expect(persisted.feeds.last.url, original.url);
    expect(persisted.articles, hasLength(100));
  });

  test(
    'upgrading a v1 database retains its insertion order and articles',
    () async {
      await seed();
      await store.close();
      final db = LibraryDatabase.openAt(path.join(root.path, 'library.sqlite'));
      try {
        await db.customStatement(
          'ALTER TABLE feed_sources DROP COLUMN sort_position',
        );
        await db.customStatement(
          'ALTER TABLE feed_sources DROP COLUMN refresh_revision',
        );
        await db.customStatement('PRAGMA user_version = 1');
      } finally {
        await db.close();
      }
      final snapshot = await background.load();
      expect(snapshot.feeds.map((item) => item.id), ['news', 'other']);
      expect(snapshot.articles, hasLength(100));
      await background.moveFeed('other', beforeId: 'news');
      expect((await background.load()).feeds.first.id, 'other');
    },
  );

  test(
    'failed migration blocks writes, exports raw files and supports retry',
    () async {
      final legacy = File(path.join(root.path, 'feeds.json'));
      await legacy.writeAsString('broken');
      final states = <LibraryStartupState>[];
      controller.addListener(() => states.add(controller.startupState));
      await controller.initialize();
      expect(states, contains(LibraryStartupState.migrating));
      expect(controller.startupState, LibraryStartupState.recoveryRequired);
      expect(controller.startupError, contains('feeds.json'));
      expect(controller.isReady, isFalse);
      final archive = ZipDecoder().decodeBytes(
        await controller.exportRawLibrary(),
      );
      expect(utf8.decode(archive.findFile('feeds.json')!.content), 'broken');
      await legacy.writeAsString('[]');
      expect(await background.recoveryRequired, isTrue);
      await expectLater(
        controller.autoRefreshEngine.refreshPersistedDueFeeds(),
        throwsStateError,
      );
      await controller.addFeed(url: 'https://example.com/new.xml');
      await controller.setThemeId('blocked');
      await controller.generateIdentityAndSignIn();
      await controller.toggleStarred(article(0));
      expect((await controller.refreshDueAutoRefreshFeeds()).attemptedCount, 0);
      await controller.initialize();
      expect(controller.isReady, isTrue);
      expect(await background.recoveryRequired, isFalse);
      expect(controller.startupError, isNull);
      expect(controller.feeds, isEmpty);
      expect(controller.isSignedIn, isFalse);
      expect(controller.settings.themeId, ReaderSettings.defaults.themeId);
    },
  );

  test('recovery blocks late worker results and retry writes', () async {
    await seed();
    final source = (await background.loadRefreshSchedule()).feeds.first;
    await store.enterRecovery();
    final result = await background.commitRefreshes([
      FeedRefresh((
        source: source,
        fetchedTitle: null,
        fetchedSiteUrl: null,
        fetchedIconUrl: null,
        articles: [article(100)],
      )),
    ], fetchedAt: fetchedAt);
    expect(result.updatedSources, isEmpty);
    expect(await background.recordRefreshFailure(source), isNull);
    final snapshot = await background.load();
    expect(snapshot.articles, hasLength(100));
    expect(snapshot.feeds.first.sync.lastCheckedAt, isNull);
  });

  testWidgets(
    'the recovery screen replaces the workspace and displays the error',
    (tester) async {
      await tester.runAsync(() async {
        await File(path.join(root.path, 'feeds.json')).writeAsString('broken');
        await controller.initialize();
      });
      await tester.pumpWidget(ReaderApp(controller: controller));
      await tester.pump();
      expect(find.byType(ReaderHome), findsNothing);
      expect(find.byType(SelectableText), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Export raw files'), findsOneWidget);
      expect(find.text('Restore backup'), findsOneWidget);
      await tester.runAsync(() async {
        await File(path.join(root.path, 'feeds.json')).writeAsString('[]');
        await tester.tap(find.text('Retry'));
        await controller.initialize();
      });
      await tester.pump();
      expect(find.byType(ReaderHome), findsOneWidget);
    },
  );

  test(
    'restoring a SQLite backup preserves flags and settings across reopen',
    () async {
      await seed();
      await controller.toggleStarred(controller.articles.first);
      await controller.setDesktopSidebarCollapsed(true);
      await store.close();
      final db = File(path.join(root.path, 'library.sqlite'));
      final bytes = await db.readAsBytes();
      await db.writeAsString('broken');
      await background.restoreLibraryBackup(bytes);
      final reopened = JsonStore(
        documentsDirectoryResolver: () async => documents,
      );
      try {
        final snapshot = await reopened.load();
        expect(snapshot.articles, hasLength(100));
        expect(snapshot.articles.first.starred, isTrue);
        expect(snapshot.settings.desktopSidebarCollapsed, isTrue);
      } finally {
        await reopened.close();
      }
    },
  );

  test('a damaged database survives invalid and successful restores', () async {
    final db = File(path.join(root.path, 'library.sqlite'));
    await db.writeAsString('damaged database');
    await controller.initialize();
    expect(controller.startupState, LibraryStartupState.recoveryRequired);
    await expectLater(
      controller.restoreLibraryBackup(Uint8List(0)),
      throwsA(anything),
    );
    expect(controller.isReady, isFalse);
    expect(await db.readAsString(), 'damaged database');
    final backup = Archive()
      ..addFile(
        ArchiveFile.string(
          'feeds.json',
          jsonEncode([feed('restored').toJson()]),
        ),
      )
      ..addFile(ArchiveFile.string('articles.json', '[]'));
    await controller.restoreLibraryBackup(ZipEncoder().encodeBytes(backup));
    expect(controller.startupError, isNull);
    expect(controller.isReady, isTrue);
    expect((await background.load()).feeds.single.id, 'restored');
    expect(await db.readAsString(), 'damaged database');
  });
}

class _TestRssService extends RssService {
  @override
  Future<ParsedFeedResult> fetchSubscription(FeedSource source) async => ParsedFeedResult(
    title: 'Added',
    url: source.url,
    articles: [
      ParsedArticleDraft(
        title: 'Added article',
        url: '${source.url}/article',
        publishedAt: DateTime.utc(2026),
      ),
    ],
  );
}
