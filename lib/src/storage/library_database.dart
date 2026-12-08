import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../models/article.dart';
import '../models/feed_source.dart';
import '../models/reader_settings.dart';

part 'library_database.g.dart';

@DataClassName('FeedSourceRow')
class FeedSources extends Table {
  TextColumn get id => text()();

  TextColumn get title => text()();

  TextColumn get url => text()();

  TextColumn get siteUrl => text().nullable()();

  TextColumn get iconUrl => text().nullable()();

  TextColumn get folderId => text().nullable()();

  BoolColumn get enabled => boolean()();

  BoolColumn get autoRefreshEnabled => boolean()();

  BoolColumn get notificationEnabled => boolean()();

  IntColumn get autoRefreshIntervalMinutes => integer()();

  DateTimeColumn get lastAutoRefreshAttemptAt => dateTime().nullable()();

  DateTimeColumn get lastFetchedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => <Column>{id};
}

@DataClassName('ArticleRow')
class Articles extends Table {
  TextColumn get id => text()();

  TextColumn get sourceId => text()();

  TextColumn get title => text()();

  TextColumn get author => text().nullable()();

  DateTimeColumn get publishedAt => dateTime()();

  TextColumn get summary => text().nullable()();

  TextColumn get summaryHtml => text().nullable()();

  TextColumn get content => text().nullable()();

  TextColumn get contentHtml => text().nullable()();

  TextColumn get url => text()();

  TextColumn get readState => text()();

  BoolColumn get starred => boolean()();

  BoolColumn get savedForLater => boolean()();

  @override
  Set<Column> get primaryKey => <Column>{id};
}

/// Reader settings remain local-only, matching the current cloud protocol.
/// Keeping the versioned JSON payload avoids silently dropping preferences
/// while still making the library and settings commit in one SQLite transaction.
@DataClassName('ReaderSettingsRow')
class ReaderSettingsRows extends Table {
  TextColumn get key => text()();

  TextColumn get payload => text()();

  @override
  Set<Column> get primaryKey => <Column>{key};
}

@DataClassName('StorageMetadataRow')
class StorageMetadata extends Table {
  TextColumn get key => text()();

  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => <Column>{key};
}

@DriftDatabase(
  tables: <Type>[
    FeedSources,
    Articles,
    ReaderSettingsRows,
    StorageMetadata,
  ],
)
class LibraryDatabase extends _$LibraryDatabase {
  LibraryDatabase(super.e);

  static const String _settingsKey = 'reader_settings';
  static const String _legacyImportKey = 'legacy_json_import_v1';

  static LibraryDatabase openAt(String databasePath) {
    return LibraryDatabase(
      driftDatabase(
        name: 'resonance_library',
        native: DriftNativeOptions(
          databasePath: () async => databasePath,
          tempDirectoryPath: () async => Directory.systemTemp.path,
          setup: (database) {
            database.execute('PRAGMA busy_timeout = 5000');
            database.execute('PRAGMA journal_mode = WAL');
          },
        ),
      ),
    );
  }

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator migrator) async {
          await migrator.createAll();
          await customStatement(
            'CREATE INDEX IF NOT EXISTS articles_source_published_idx '
            'ON articles (source_id, published_at)',
          );
          await customStatement(
            'CREATE INDEX IF NOT EXISTS articles_read_published_idx '
            'ON articles (read_state, published_at)',
          );
          await customStatement(
            'CREATE INDEX IF NOT EXISTS articles_starred_published_idx '
            'ON articles (starred, published_at)',
          );
          await customStatement(
            'CREATE INDEX IF NOT EXISTS articles_saved_published_idx '
            'ON articles (saved_for_later, published_at)',
          );
          await customStatement(
            'CREATE INDEX IF NOT EXISTS feeds_refresh_due_idx '
            'ON feed_sources (enabled, auto_refresh_enabled, last_fetched_at)',
          );
        },
      );

  Future<bool> get hasLegacyImportCompleted async {
    final row = await (select(storageMetadata)
          ..where((StorageMetadata table) => table.key.equals(_legacyImportKey)))
        .getSingleOrNull();
    return row != null;
  }

  Future<List<FeedSource>> loadFeeds() async {
    final rows = await select(feedSources).get();
    return rows.map<FeedSource>(_feedFromRow).toList(growable: false);
  }

  Future<List<Article>> loadArticles() async {
    final rows = await select(articles).get();
    return rows.map<Article>(_articleFromRow).toList(growable: false);
  }

  Future<ReaderSettings> loadSettings() async {
    final row = await (select(readerSettingsRows)
          ..where((ReaderSettingsRows table) => table.key.equals(_settingsKey)))
        .getSingleOrNull();
    if (row == null) {
      return ReaderSettings.defaults;
    }

    final Object? decoded = jsonDecode(row.payload);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Stored reader settings are not a JSON object.');
    }
    return ReaderSettings.fromJson(decoded);
  }

  Future<
      ({
        List<FeedSource> feeds,
        List<Article> articles,
        ReaderSettings settings,
      })> loadSnapshot() {
    return transaction(() async {
      final List<FeedSource> feeds = await loadFeeds();
      final List<Article> articles = await loadArticles();
      final ReaderSettings settings = await loadSettings();
      return (
        feeds: feeds,
        articles: articles,
        settings: settings,
      );
    });
  }

  Future<void> importLegacySnapshot({
    required List<FeedSource> feeds,
    required List<Article> articles,
    required ReaderSettings settings,
  }) async {
    await transaction(() async {
      final marker = await (select(storageMetadata)
            ..where(
              (StorageMetadata table) => table.key.equals(_legacyImportKey),
            ))
          .getSingleOrNull();
      if (marker != null) {
        return;
      }

      await _replaceFeeds(feeds);
      await _replaceArticles(articles);
      await _writeSettings(settings);
      await into(storageMetadata).insert(
        StorageMetadataCompanion.insert(
          key: _legacyImportKey,
          value: DateTime.now().toUtc().toIso8601String(),
        ),
      );
    });
  }

  Future<void> saveFeeds(List<FeedSource> feeds) async {
    await transaction(() => _replaceFeeds(feeds));
  }

  Future<void> saveArticles(List<Article> articles) async {
    await transaction(() => _replaceArticles(articles));
  }

  Future<void> saveSettings(ReaderSettings settings) async {
    await transaction(() => _writeSettings(settings));
  }

  Future<void> saveChanges({
    List<FeedSource>? feeds,
    List<Article>? articles,
    ReaderSettings? settings,
  }) async {
    if (feeds == null && articles == null && settings == null) {
      return;
    }
    await transaction(() async {
      if (feeds != null) {
        await _replaceFeeds(feeds);
      }
      if (articles != null) {
        await _replaceArticles(articles);
      }
      if (settings != null) {
        await _writeSettings(settings);
      }
    });
  }

  Future<void> saveAll({
    required List<FeedSource> feeds,
    required List<Article> articles,
    required ReaderSettings settings,
  }) async {
    await transaction(() async {
      await _replaceFeeds(feeds);
      await _replaceArticles(articles);
      await _writeSettings(settings);
    });
  }

  Future<void> replaceLibrary({
    required List<FeedSource> feeds,
    required List<Article> articles,
    bool markLegacyImportCompleted = false,
  }) async {
    await transaction(() async {
      await _replaceFeeds(feeds);
      await _replaceArticles(articles);
      if (markLegacyImportCompleted) {
        await into(storageMetadata).insert(
          StorageMetadataCompanion.insert(
            key: _legacyImportKey,
            value: 'replaced:${DateTime.now().toUtc().toIso8601String()}',
          ),
          mode: InsertMode.insertOrIgnore,
        );
      }
    });
  }

  Future<void> _replaceFeeds(List<FeedSource> feeds) async {
    await delete(feedSources).go();
    if (feeds.isEmpty) {
      return;
    }
    await batch((Batch batch) {
      batch.insertAll(
        feedSources,
        feeds.map(_feedCompanion).toList(growable: false),
      );
    });
  }

  Future<void> _replaceArticles(List<Article> articles) async {
    await delete(this.articles).go();
    if (articles.isEmpty) {
      return;
    }
    await batch((Batch batch) {
      batch.insertAll(
        this.articles,
        articles.map(_articleCompanion).toList(growable: false),
      );
    });
  }

  Future<void> _writeSettings(ReaderSettings settings) async {
    await into(readerSettingsRows).insertOnConflictUpdate(
      ReaderSettingsRowsCompanion.insert(
        key: _settingsKey,
        payload: jsonEncode(settings.toJson()),
      ),
    );
  }

  FeedSourcesCompanion _feedCompanion(FeedSource feed) {
    return FeedSourcesCompanion.insert(
      id: feed.id,
      title: feed.title,
      url: feed.url,
      siteUrl: Value<String?>(feed.siteUrl),
      iconUrl: Value<String?>(feed.iconUrl),
      folderId: Value<String?>(feed.folderId),
      enabled: feed.enabled,
      autoRefreshEnabled: feed.autoRefreshEnabled,
      notificationEnabled: feed.notificationEnabled,
      autoRefreshIntervalMinutes: feed.autoRefreshIntervalMinutes,
      lastAutoRefreshAttemptAt:
          Value<DateTime?>(feed.lastAutoRefreshAttemptAt),
      lastFetchedAt: Value<DateTime?>(feed.lastFetchedAt),
    );
  }

  ArticlesCompanion _articleCompanion(Article article) {
    return ArticlesCompanion.insert(
      id: article.id,
      sourceId: article.sourceId,
      title: article.title,
      author: Value<String?>(article.author),
      publishedAt: article.publishedAt,
      summary: Value<String?>(article.summary),
      summaryHtml: Value<String?>(article.summaryHtml),
      content: Value<String?>(article.content),
      contentHtml: Value<String?>(article.contentHtml),
      url: article.url,
      readState: article.readState.name,
      starred: article.starred,
      savedForLater: article.savedForLater,
    );
  }

  FeedSource _feedFromRow(FeedSourceRow row) {
    return FeedSource(
      id: row.id,
      title: row.title,
      url: row.url,
      siteUrl: row.siteUrl,
      iconUrl: row.iconUrl,
      folderId: row.folderId,
      enabled: row.enabled,
      autoRefreshEnabled: row.autoRefreshEnabled,
      notificationEnabled: row.notificationEnabled,
      autoRefreshIntervalMinutes: row.autoRefreshIntervalMinutes,
      lastAutoRefreshAttemptAt: row.lastAutoRefreshAttemptAt,
      lastFetchedAt: row.lastFetchedAt,
    );
  }

  Article _articleFromRow(ArticleRow row) {
    return Article(
      id: row.id,
      sourceId: row.sourceId,
      title: row.title,
      author: row.author,
      publishedAt: row.publishedAt,
      summary: row.summary,
      summaryHtml: row.summaryHtml,
      content: row.content,
      contentHtml: row.contentHtml,
      url: row.url,
      readState: ArticleReadState.values.firstWhere(
        (ArticleReadState state) => state.name == row.readState,
        orElse: () => ArticleReadState.unread,
      ),
      starred: row.starred,
      savedForLater: row.savedForLater,
    );
  }
}
