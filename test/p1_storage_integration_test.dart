import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rsstool/src/models/article.dart';
import 'package:rsstool/src/models/feed_source.dart';
import 'package:rsstool/src/models/reader_settings.dart';
import 'package:rsstool/src/services/json_store.dart';
import 'package:rsstool/src/storage/library_database.dart';

FeedSource feed(String id, String url) => FeedSource(
  id: id, title: id, url: url, enabled: true,
  autoRefreshEnabled: false, notificationEnabled: false, autoRefreshIntervalMinutes: 60,
);

void main() {
  test('OPML append preserves existing feeds and articles across connections', () async {
    final Directory dir = await Directory.systemTemp.createTemp('opml-append');
    final JsonStore first = JsonStore(documentsDirectoryResolver: () async => dir);
    final JsonStore second = JsonStore(documentsDirectoryResolver: () async => dir);
    addTearDown(() async {
      await second.close();
      await first.close();
      await dir.delete(recursive: true);
    });
    final FeedSource original = feed('original', 'https://example.com/feed');
    final Article article = Article(
      id: 'legacy', sourceId: original.id, title: 'Saved', publishedAt: DateTime.utc(2024),
      url: 'https://example.com/story', readState: ArticleReadState.read,
      starred: true, savedForLater: true,
    );
    await first.saveAll(feeds: [original], articles: [article], settings: ReaderSettings.defaults);
    final int count = await second.importSubscriptions([
      feed('duplicate', 'https://EXAMPLE.com/feed#fragment'),
      feed('new', 'https://example.com/second'),
    ]);
    final state = await first.load();
    expect(count, 1);
    expect(state.feeds.map((item) => item.id), unorderedEquals(['original', 'new']));
    expect(state.articles.single.toJson(), article.toJson());
  });

  test('upgrades a v1-shaped SQLite file without changing article IDs or flags', () async {
    final Directory dir = await Directory.systemTemp.createTemp('identity-migration');
    final String path = p.join(dir.path, 'library.sqlite');
    LibraryDatabase db = LibraryDatabase.openAt(path);
    addTearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
    final FeedSource source = feed('source', 'https://example.com/rss');
    final Article old = Article(
      id: 'legacy-123', sourceId: source.id, title: 'Saved',
      publishedAt: DateTime.utc(2022), url: 'https://example.com/story',
      readState: ArticleReadState.read, starred: true, savedForLater: true,
    );
    await db.importLegacySnapshot(feeds: [source], articles: [old], settings: ReaderSettings.defaults);
    // Remove only the two v2 columns to reproduce the shipped v1 shape.
    await db.customStatement('ALTER TABLE articles DROP COLUMN entry_identity');
    await db.customStatement('ALTER TABLE articles DROP COLUMN published_at_estimated');
    await db.customStatement('PRAGMA user_version = 1');
    await db.close();
    db = LibraryDatabase.openAt(path);
    final initial = await db.loadSnapshot();
    expect(initial.articles.single.id, old.id);
    expect(initial.articles.single.starred, isTrue);
    expect(initial.articles.single.entryIdentity, isNull);
    final Article candidate = old.copyWith(
      id: 'new-hash', entryIdentity: 'publisher:abc', publishedAt: DateTime.utc(2026),
      publishedAtEstimated: true, readState: ArticleReadState.unread, starred: false,
      savedForLater: false,
    );
    final first = await db.mergeManualRefreshResults(
      refreshes: [(source: initial.feeds.single, fetchedTitle: null,
        fetchedSiteUrl: null, fetchedIconUrl: null, articles: [candidate])],
      fetchedAt: DateTime.utc(2026, 1, 1),
    );
    expect(first.updatedSources, hasLength(1));
    final current = await db.loadSnapshot();
    await db.mergeManualRefreshResults(
      refreshes: [(source: current.feeds.single, fetchedTitle: null,
        fetchedSiteUrl: null, fetchedIconUrl: null,
        articles: [candidate.copyWith(url: 'https://example.com/moved')])],
      fetchedAt: DateTime.utc(2026, 1, 2),
    );
    final Article saved = (await db.loadSnapshot()).articles.single;
    expect(saved.id, old.id);
    expect(saved.entryIdentity, 'publisher:abc');
    expect(saved.url, 'https://example.com/moved');
    expect(saved.publishedAt.toUtc(), old.publishedAt);
    expect(saved.starred && saved.savedForLater && saved.isRead, isTrue);
  });
}
