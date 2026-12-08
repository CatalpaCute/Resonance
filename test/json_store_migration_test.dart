import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rsstool/src/models/article.dart';
import 'package:rsstool/src/models/feed_source.dart';
import 'package:rsstool/src/models/reader_settings.dart';
import 'package:rsstool/src/services/json_store.dart';

void main() {
  group('JsonStore SQLite migration', () {
    late Directory documentsDirectory;
    late Directory legacyRoot;
    late JsonStore store;

    setUp(() async {
      documentsDirectory =
          await Directory.systemTemp.createTemp('resonance_migration_');
      legacyRoot = Directory(p.join(documentsDirectory.path, 'rsstool'));
      await legacyRoot.create(recursive: true);
      store = JsonStore(
        documentsDirectoryResolver: () async => documentsDirectory,
      );
    });

    tearDown(() async {
      await store.close();
      if (await documentsDirectory.exists()) {
        await documentsDirectory.delete(recursive: true);
      }
    });

    FeedSource feed(String id) {
      return FeedSource(
        id: id,
        title: 'Feed $id',
        url: 'https://example.com/$id.xml',
        enabled: true,
        autoRefreshEnabled: true,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 60,
      );
    }

    Article article({
      required String id,
      required String sourceId,
      bool starred = false,
    }) {
      return Article(
        id: id,
        sourceId: sourceId,
        title: 'Article $id',
        publishedAt: DateTime.parse('2026-06-01T12:00:00.250Z'),
        url: 'https://example.com/$id',
        readState: ArticleReadState.unread,
        starred: starred,
        savedForLater: false,
      );
    }

    File feedsFile() => File(p.join(legacyRoot.path, 'feeds.json'));
    File articlesFile() => File(p.join(legacyRoot.path, 'articles.json'));
    File settingsFile() =>
        File(p.join(legacyRoot.path, 'reader_settings.json'));

    test('imports all legacy collections and leaves source files untouched',
        () async {
      final List<FeedSource> feeds = <FeedSource>[feed('feed-1')];
      final List<Article> articles = <Article>[
        article(id: 'article-1', sourceId: 'feed-1', starred: true),
        // Legacy orphan rows are preserved rather than silently discarded.
        article(id: 'orphan-1', sourceId: 'deleted-feed'),
      ];
      final String feedsJson = jsonEncode(
        feeds.map((FeedSource item) => item.toJson()).toList(),
      );
      final String articlesJson = jsonEncode(
        articles.map((Article item) => item.toJson()).toList(),
      );
      final String settingsJson =
          jsonEncode(ReaderSettings.defaults.toJson());
      await feedsFile().writeAsString(feedsJson);
      await articlesFile().writeAsString(articlesJson);
      await settingsFile().writeAsString(settingsJson);

      final PersistedReaderState state = await store.load();

      expect(state.feeds.map((FeedSource item) => item.id), <String>['feed-1']);
      expect(
        state.articles.map((Article item) => item.id),
        <String>['article-1', 'orphan-1'],
      );
      expect(state.articles.first.starred, isTrue);
      expect(
        state.articles.first.publishedAt.toUtc(),
        DateTime.parse('2026-06-01T12:00:00.250Z'),
      );
      expect(state.settings.toJson(), ReaderSettings.defaults.toJson());
      expect(await feedsFile().readAsString(), feedsJson);
      expect(await articlesFile().readAsString(), articlesJson);
      expect(await settingsFile().readAsString(), settingsJson);
      expect(
        File(p.join(legacyRoot.path, 'library.sqlite')).existsSync(),
        isTrue,
      );
    });

    test('uses the completed database import instead of stale JSON files',
        () async {
      await feedsFile().writeAsString(jsonEncode(<Map<String, dynamic>>[
        feed('original').toJson(),
      ]));
      await articlesFile().writeAsString('[]');
      await store.load();
      await store.close();

      await feedsFile().writeAsString('{malformed stale legacy data');
      store = JsonStore(
        documentsDirectoryResolver: () async => documentsDirectory,
      );

      final PersistedReaderState state = await store.load();
      expect(state.feeds.single.id, 'original');
    });

    test('recovers an interrupted first write from the legacy tmp file',
        () async {
      await File('${feedsFile().path}.tmp').writeAsString(
        jsonEncode(<Map<String, dynamic>>[feed('recovered').toJson()]),
      );

      final PersistedReaderState state = await store.load();

      expect(state.feeds.single.id, 'recovered');
      expect(await feedsFile().exists(), isFalse);
      expect(await File('${feedsFile().path}.tmp').exists(), isTrue);
    });

    test('recovers from legacy tmp file when primary file is corrupted',
        () async {
      await feedsFile().writeAsString('{corrupted json');
      await File('${feedsFile().path}.tmp').writeAsString(
        jsonEncode(<Map<String, dynamic>>[feed('recovered-from-tmp').toJson()]),
      );

      final PersistedReaderState state = await store.load();

      expect(state.feeds.single.id, 'recovered-from-tmp');
    });

    test('rejects malformed legacy rows without marking migration complete',
        () async {
      const String malformed = '[{"id":42,"url":"https://example.com/rss"}]';
      await feedsFile().writeAsString(malformed);
      await articlesFile().writeAsString('[]');

      await expectLater(
        store.load(),
        throwsA(isA<FormatException>()),
      );
      expect(await feedsFile().readAsString(), malformed);

      await feedsFile().writeAsString(
        jsonEncode(<Map<String, dynamic>>[feed('fixed').toJson()]),
      );
      final PersistedReaderState state = await store.load();
      expect(state.feeds.single.id, 'fixed');
    });

    test('replaceLibrary recovers from malformed legacy JSON without altering it',
        () async {
      const String malformed = '[{"id":42,"url":"https://example.com/rss"}]';
      await feedsFile().writeAsString(malformed);

      await expectLater(
        store.load(),
        throwsA(isA<FormatException>()),
      );

      await store.replaceLibrary(
        feeds: <FeedSource>[feed('cloud-feed')],
        articles: <Article>[
          article(id: 'cloud-article', sourceId: 'cloud-feed'),
        ],
      );

      final PersistedReaderState state = await store.load();
      expect(state.feeds.single.id, 'cloud-feed');
      expect(state.articles.single.id, 'cloud-article');
      expect(await feedsFile().readAsString(), malformed);
    });

    test('saveChanges updates only the specified collections', () async {
      final ReaderSettings customSettings = ReaderSettings.defaults.copyWith(
        desktopSidebarCollapsed: true,
      );
      await store.saveAll(
        feeds: <FeedSource>[feed('feed-1')],
        articles: <Article>[article(id: 'article-1', sourceId: 'feed-1')],
        settings: customSettings,
      );

      await store.saveChanges(
        feeds: <FeedSource>[feed('feed-2')],
      );

      final PersistedReaderState state = await store.load();
      expect(state.feeds.single.id, 'feed-2');
      expect(state.articles.single.id, 'article-1');
      expect(state.settings.desktopSidebarCollapsed, isTrue);
    });

    test('rolls back feeds and articles together when a write fails',
        () async {
      final FeedSource originalFeed = feed('original-feed');
      final Article originalArticle = article(
        id: 'original-article',
        sourceId: originalFeed.id,
      );
      await store.saveAll(
        feeds: <FeedSource>[originalFeed],
        articles: <Article>[originalArticle],
        settings: ReaderSettings.defaults,
      );

      final Article duplicate = article(
        id: 'duplicate-article',
        sourceId: 'replacement-feed',
      );
      await expectLater(
        store.saveAll(
          feeds: <FeedSource>[feed('replacement-feed')],
          articles: <Article>[duplicate, duplicate],
          settings: ReaderSettings.defaults,
        ),
        throwsA(anything),
      );

      final PersistedReaderState restored = await store.load();
      expect(restored.feeds.single.id, 'original-feed');
      expect(restored.articles.single.id, 'original-article');
    });
  });
}
