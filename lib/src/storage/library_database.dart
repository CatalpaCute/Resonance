import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:drift/native.dart' show SqliteException;
import 'package:drift_flutter/drift_flutter.dart';

import '../models/article.dart';
import '../models/archived_source.dart';
import '../models/article_identity.dart';
import '../models/feed_refresh.dart';
import '../models/feed_source.dart';
import '../models/full_text_cache.dart';
import '../models/reader_settings.dart';
import '../models/reading_position.dart';
import '../services/opml_service.dart';

part 'library_database.g.dart';

@DataClassName('FeedSourceRow')
class FeedSources extends Table {
  TextColumn get id => text()();

  TextColumn get title => text()();

  TextColumn get url => text()();

  IntColumn get sortPosition => integer().withDefault(const Constant(0))();
  IntColumn get refreshRevision => integer().withDefault(const Constant(0))();
  TextColumn get resolvedUrl => text().nullable()();
  TextColumn get etag => text().nullable()();
  TextColumn get lastModified => text().nullable()();
  DateTimeColumn get lastCheckedAt => dateTime().nullable()();
  IntColumn get consecutiveFailures =>
      integer().withDefault(const Constant(0))();
  DateTimeColumn get nextRetryAt => dateTime().nullable()();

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

  TextColumn get entryIdentity => text().nullable()();

  BoolColumn get publishedAtEstimated =>
      boolean().withDefault(const Constant(false))();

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
  tables: <Type>[FeedSources, Articles, ReaderSettingsRows, StorageMetadata],
)
class LibraryDatabase extends _$LibraryDatabase {
  LibraryDatabase(super.e, {this.onMigration});

  final void Function()? onMigration;

  static const String _settingsKey = 'reader_settings';
  static const String _legacyImportKey = 'legacy_json_import_v1';
  static const String _autoRefreshAttemptPrefix = 'auto_refresh_attempt:';
  static const Duration _autoRefreshAttemptTimeout = Duration(minutes: 10);
  static const String _readingPositionsKey = 'reading_positions_v1';
  static const int _maxStoredReadingPositions = 500;
  static const String _archivedSourcesKey = 'archived_sources_v1';
  static const String _fullTextCachePrefix = 'full_text:';

  static LibraryDatabase openAt(String databasePath,
      {void Function()? onMigration}) {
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
      onMigration: onMigration,
    );
  }

  // Independent foreground and background connections can get SQLITE_BUSY
  // immediately even with a busy timeout. Never replay a body or a commit.
  @override
  Future<T> transaction<T>(
    Future<T> Function() action, {
    bool requireNew = false,
  }) async {
    const sqliteBusy = 5;
    final elapsed = Stopwatch()..start();
    var started = false;
    for (var attempt = 0; ; attempt++) {
      try {
        return await super.transaction(() {
          started = true;
          return action();
        }, requireNew: requireNew);
      } catch (failure) {
        final error = failure is DriftRemoteException
            ? failure.remoteCause
            : failure;
        if (started ||
            error is! SqliteException ||
            error.resultCode != sqliteBusy ||
            error.causingStatement != 'BEGIN IMMEDIATE' ||
            attempt >= 5 ||
            elapsed.elapsedMilliseconds >= 1000) {
          rethrow;
        }
        await Future<void>.delayed(Duration(milliseconds: 20 << attempt));
      }
    }
  }

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (Migrator migrator, int from, int to) async {
      if (from > to) throw StateError('Unsupported library version $from.');
      onMigration?.call();
      // Two pre-release v2 builds shipped different subsets of these columns.
      await transaction(() async {
        final feedColumns = await _columnNames('feed_sources');
        final articleColumns = await _columnNames('articles');
        for (final column in [
          feedSources.sortPosition,
          feedSources.refreshRevision,
          feedSources.resolvedUrl,
          feedSources.etag,
          feedSources.lastModified,
          feedSources.lastCheckedAt,
          feedSources.consecutiveFailures,
          feedSources.nextRetryAt,
        ]) {
          if (!feedColumns.contains(column.$name)) {
            await migrator.addColumn(feedSources, column);
          }
        }
        if (!feedColumns.contains('sort_position')) {
          await customStatement(
            'UPDATE feed_sources SET sort_position = rowid',
          );
        }
        for (final column in [
          articles.entryIdentity,
          articles.publishedAtEstimated,
        ]) {
          if (!articleColumns.contains(column.$name)) {
            await migrator.addColumn(articles, column);
          }
        }
      });
    },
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

  Future<Set<String>> _columnNames(String table) async {
    final rows = await customSelect('PRAGMA table_info($table)').get();
    return rows.map((row) => row.read<String>('name')).toSet();
  }

  Future<bool> get hasLegacyImportCompleted async {
    final row =
        await (select(storageMetadata)..where(
              (StorageMetadata table) => table.key.equals(_legacyImportKey),
            ))
            .getSingleOrNull();
    return row != null;
  }

  Future<List<FeedSource>> loadFeeds() async {
    final rows = await (select(
      feedSources,
    )..orderBy([(table) => OrderingTerm.asc(table.sortPosition)])).get();
    return rows.map<FeedSource>(_feedFromRow).toList(growable: false);
  }

  Future<({List<FeedSource> feeds, ReaderSettings settings})>
  loadRefreshSchedule() => transaction(
    () async => (feeds: await loadFeeds(), settings: await loadSettings()),
  );

  Future<List<Article>> loadArticles() async {
    final rows = await (select(articles)
          ..orderBy(<OrderingTerm Function(Articles)>[
            (Articles table) => OrderingTerm.desc(table.publishedAt),
          ]))
        .get();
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

  Future<Map<String, ArticleReadingPosition>> loadReadingPositions() async {
    final StorageMetadataRow? row =
        await (select(storageMetadata)..where(
              (StorageMetadata table) => table.key.equals(_readingPositionsKey),
            ))
            .getSingleOrNull();
    if (row == null) {
      return <String, ArticleReadingPosition>{};
    }
    try {
      final Object? decoded = jsonDecode(row.value);
      if (decoded is! Map<String, dynamic>) {
        return <String, ArticleReadingPosition>{};
      }
      final Map<String, ArticleReadingPosition> result =
          <String, ArticleReadingPosition>{};
      for (final MapEntry<String, dynamic> entry in decoded.entries) {
        final ArticleReadingPosition? parsed = ArticleReadingPosition.fromJson(
          entry.key,
          entry.value,
        );
        if (parsed != null && parsed.isMeaningful) {
          result[entry.key] = parsed;
        }
      }
      return result;
    } on FormatException {
      return <String, ArticleReadingPosition>{};
    }
  }

  Future<void> updateReadingPosition(ArticleReadingPosition position) =>
      transaction(() async {
        final article =
            await (selectOnly(articles)
                  ..addColumns([articles.id])
                  ..where(articles.id.equals(position.articleId)))
                .getSingleOrNull();
        if (article == null) return;
        final positions = await loadReadingPositions();
        if (position.isMeaningful) {
          positions[position.articleId] = position;
        } else {
          positions.remove(position.articleId);
        }
        await _saveReadingPositions(positions);
      });

  Future<void> _saveReadingPositions(
    Map<String, ArticleReadingPosition> positions,
  ) async {
    final List<ArticleReadingPosition> sorted =
        positions.values
            .where((ArticleReadingPosition item) => item.isMeaningful)
            .toList(growable: false)
          ..sort(
            (ArticleReadingPosition first, ArticleReadingPosition second) =>
                second.updatedAt.compareTo(first.updatedAt),
          );
    final Map<String, dynamic> encoded = <String, dynamic>{
      for (final ArticleReadingPosition item in sorted.take(
        _maxStoredReadingPositions,
      ))
        item.articleId: item.toJson(),
    };
    await into(storageMetadata).insertOnConflictUpdate(
      StorageMetadataCompanion.insert(
        key: _readingPositionsKey,
        value: jsonEncode(encoded),
      ),
    );
  }

  Future<Map<String, ArchivedSourceMeta>> loadArchivedSources() async {
    final StorageMetadataRow? row =
        await (select(storageMetadata)..where(
              (StorageMetadata table) => table.key.equals(_archivedSourcesKey),
            ))
            .getSingleOrNull();
    if (row == null) {
      return <String, ArchivedSourceMeta>{};
    }
    try {
      final Object? decoded = jsonDecode(row.value);
      if (decoded is! Map<String, dynamic>) {
        return <String, ArchivedSourceMeta>{};
      }
      final Map<String, ArchivedSourceMeta> result =
          <String, ArchivedSourceMeta>{};
      for (final MapEntry<String, dynamic> entry in decoded.entries) {
        final ArchivedSourceMeta? parsed = ArchivedSourceMeta.fromJson(
          entry.key,
          entry.value,
        );
        if (parsed != null) {
          result[entry.key] = parsed;
        }
      }
      return result;
    } on FormatException {
      return <String, ArchivedSourceMeta>{};
    }
  }

  Future<void> _saveArchivedSources(
    Map<String, ArchivedSourceMeta> sources,
  ) async {
    final Map<String, dynamic> encoded = <String, dynamic>{
      for (final MapEntry<String, ArchivedSourceMeta> entry in sources.entries)
        entry.key: entry.value.toJson(),
    };
    await into(storageMetadata).insertOnConflictUpdate(
      StorageMetadataCompanion.insert(
        key: _archivedSourcesKey,
        value: jsonEncode(encoded),
      ),
    );
  }

  Future<Set<String>> loadCachedFullTextIds() async {
    final rows = await (selectOnly(storageMetadata)
          ..addColumns([storageMetadata.key])
          ..where(storageMetadata.key.like('full!_text:%', escapeChar: '!')))
        .get();
    return rows
        .map((row) => row.read(storageMetadata.key)!.substring(_fullTextCachePrefix.length))
        .where((id) => id.isNotEmpty)
        .toSet();
  }

  Future<CachedFullText?> loadFullTextCache(String articleId) async {
    final StorageMetadataRow? row =
        await (select(storageMetadata)..where(
              (StorageMetadata table) =>
                  table.key.equals('$_fullTextCachePrefix$articleId'),
            ))
            .getSingleOrNull();
    if (row == null) {
      return null;
    }
    try {
      return CachedFullText.fromJson(jsonDecode(row.value));
    } on FormatException {
      return null;
    }
  }

  Future<bool> saveFullTextCache(CachedFullText entry) => transaction(() async {
    // Extraction may finish after a refresh changes the URL or removes the article.
    final article =
        await (selectOnly(articles)
              ..addColumns([articles.url])
              ..where(articles.id.equals(entry.articleId)))
            .getSingleOrNull();
    if (article?.read(articles.url)?.trim() != entry.url) return false;
    await into(storageMetadata).insertOnConflictUpdate(
      StorageMetadataCompanion.insert(
        key: '$_fullTextCachePrefix${entry.articleId}',
        value: jsonEncode(entry.toJson()),
      ),
    );
    return true;
  });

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

  Future<int> _nextRevision() async {
    final rows = await customWriteReturning(
      "INSERT INTO storage_metadata (key, value) VALUES ('refresh_revision', '1') "
      "ON CONFLICT(key) DO UPDATE SET value = CAST(value AS INTEGER) + 1 "
      "RETURNING CAST(value AS INTEGER) AS revision",
      updates: {storageMetadata},
    );
    return rows.single.read<int>('revision');
  }

  Future<Article?> updateArticleFlags(
    String id, {
    ArticleReadState? readState,
    bool? starred,
    bool? savedForLater,
  }) async {
    final rows = await (update(articles)..where((table) => table.id.equals(id)))
        .writeReturning(
          ArticlesCompanion(
            readState: Value.absentIfNull(readState?.name),
            starred: Value.absentIfNull(starred),
            savedForLater: Value.absentIfNull(savedForLater),
          ),
        );
    return rows.isEmpty ? null : _articleFromRow(rows.single);
  }

  Future<int> importSubscriptions(List<FeedSource> candidates) async =>
      (await addSubscriptions(candidates, const {}, prepend: false)).length;

  /// Check uniqueness again inside the transaction, after any initial fetches.
  Future<List<FeedSource>> addSubscriptions(
    List<FeedSource> candidates,
    Map<String, FeedRefresh> initial, {
    required bool prepend,
  }) {
    return transaction(() async {
      final existing = await loadFeeds();
      final urls = existing
          .map((feed) => OpmlService.existingUrlKey(feed.url))
          .toSet();
      final ordered = select(feedSources)
        ..orderBy([
          (t) => prepend
              ? OrderingTerm.asc(t.sortPosition)
              : OrderingTerm.desc(t.sortPosition),
        ])
        ..limit(1);
      final edge = (await ordered.getSingleOrNull())?.sortPosition ?? 0;
      int position = prepend ? edge - candidates.length : edge + 1;
      final added = <FeedSource>[];
      final inserts = <FeedSourcesCompanion>[];
      final revision = await _nextRevision();
      for (final candidate in candidates) {
        final url = OpmlService.normalizeUrl(candidate.url);
        if (!urls.add(url)) continue;
        final source = candidate.copyWith(url: url, refreshRevision: revision);
        added.add(source);
        inserts.add(
          _feedCompanion(source).copyWith(sortPosition: Value(position++)),
        );
      }
      await batch((batch) => batch.insertAll(feedSources, inserts));
      final fetched = <FeedRefresh>[];
      for (final source in added) {
        final refresh = initial[source.id];
        if (refresh != null) fetched.add(refresh.forSource(source));
      }
      if (fetched.isEmpty) return added;
      final merged = await commitRefreshes(fetched, fetchedAt: DateTime.now());
      if (merged.updatedSources.length != added.length) {
        throw StateError('Initial subscription fetch was superseded.');
      }
      return merged.updatedSources;
    });
  }

  Future<void> editSubscription(
    FeedSource original,
    FeedSource edited,
    FeedRefresh? initial,
  ) => transaction(() async {
    final current = await (select(
      feedSources,
    )..where((t) => t.id.equals(original.id))).getSingleOrNull();
    if (current == null ||
        current.url != original.url ||
        edited.id != original.id) {
      throw StateError('Subscription changed while editing.');
    }
    final changedUrl = edited.url != original.url;
    if (changedUrl) {
      if (initial == null) throw StateError('Missing initial fetch.');
      final feeds = await loadFeeds();
      if (feeds.any(
        (other) =>
            other.id != edited.id &&
            OpmlService.existingUrlKey(other.url) == edited.url,
      )) {
        throw StateError('Feed URL already in use.');
      }
      await (delete(storageMetadata)..where(
            (t) => t.key.equals('$_autoRefreshAttemptPrefix${edited.id}'),
          ))
          .go();
    }
    final latest = _feedFromRow(current);
    final next = latest.copyWith(
      url: edited.url,
      title: edited.title == original.title ? latest.title : edited.title,
      autoRefreshEnabled:
          edited.autoRefreshEnabled == original.autoRefreshEnabled
          ? latest.autoRefreshEnabled
          : edited.autoRefreshEnabled,
      autoRefreshIntervalMinutes:
          edited.autoRefreshIntervalMinutes ==
              original.autoRefreshIntervalMinutes
          ? latest.autoRefreshIntervalMinutes
          : edited.autoRefreshIntervalMinutes,
      notificationEnabled:
          edited.notificationEnabled == original.notificationEnabled
          ? latest.notificationEnabled
          : edited.notificationEnabled,
      clearLastAutoRefreshAttemptAt: changedUrl,
      clearIconUrl: changedUrl,
      clearSiteUrl: changedUrl,
    );
    await (update(
      feedSources,
    )..where((t) => t.id.equals(next.id))).write(_feedCompanion(next));
    if (initial != null) {
      final merged = await commitRefreshes([
        initial.forSource(next),
      ], fetchedAt: DateTime.now());
      if (merged.updatedSources.isEmpty) {
        throw StateError('Subscription changed while editing.');
      }
    }
  });

  Future<int> deleteFeed(
    String id, {
    FeedRemovalPolicy policy = FeedRemovalPolicy.deleteAll,
  }) => transaction(() async {
    final feed = await (select(
      feedSources,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (feed == null) return 0;

    // Decide retention from the latest flags, even when the foreground list is stale.
    final remove = switch (policy) {
      FeedRemovalPolicy.keepBookmarked =>
        ' AND starred = 0 AND saved_for_later = 0',
      FeedRemovalPolicy.keepAllArticles => null,
      FeedRemovalPolicy.deleteAll => '',
    };
    if (remove != null) {
      final removed = await customWriteReturning(
        'DELETE FROM articles WHERE source_id = ?$remove RETURNING id',
        variables: [Variable.withString(id)],
        updates: {articles},
      );
      if (removed.isNotEmpty) {
        final positions = await loadReadingPositions();
        final before = positions.length;
        await batch((batch) {
          for (final row in removed) {
            final articleId = row.read<String>('id');
            positions.remove(articleId);
            batch.deleteWhere(
              storageMetadata,
              (table) => table.key.equals('$_fullTextCachePrefix$articleId'),
            );
          }
        });
        if (positions.length != before) await _saveReadingPositions(positions);
      }
    }
    final count = articles.id.count();
    final remaining =
        await (selectOnly(articles)
              ..addColumns([count])
              ..where(articles.sourceId.equals(id)))
            .getSingle();
    final retained = remaining.read(count)!;
    final archived = await loadArchivedSources();
    if (retained > 0) {
      archived[id] = ArchivedSourceMeta(
        id: id,
        title: feed.title,
        iconUrl: feed.iconUrl,
      );
      await _saveArchivedSources(archived);
    } else if (archived.remove(id) != null) {
      await _saveArchivedSources(archived);
    }
    await (delete(feedSources)..where((table) => table.id.equals(id))).go();
    await (delete(storageMetadata)
          ..where((table) => table.key.equals('$_autoRefreshAttemptPrefix$id')))
        .go();
    return retained;
  });

  Future<void> moveFeed(String id, {String? beforeId}) => transaction(() async {
    final rows = await (select(
      feedSources,
    )..orderBy([(table) => OrderingTerm.asc(table.sortPosition)])).get();
    final from = rows.indexWhere((row) => row.id == id);
    final to = beforeId == null
        ? rows.length
        : rows.indexWhere((row) => row.id == beforeId);
    if (from < 0 || to < 0 || from == to) return;
    final positions = [for (final row in rows) row.sortPosition];
    final moved = rows.removeAt(from);
    rows.insert(to > from ? to - 1 : to, moved);
    await batch((batch) {
      for (final (index, row) in rows.indexed) {
        if (row.sortPosition != positions[index]) {
          batch.update(
            feedSources,
            FeedSourcesCompanion(sortPosition: Value(positions[index])),
            where: (table) => table.id.equals(row.id),
          );
        }
      }
    });
  });

  Future<void> saveFeeds(List<FeedSource> feeds) async {
    await transaction(() => _replaceFeeds(feeds));
  }

  /// Marks refresh attempts without replacing a stale feed snapshot.
  ///
  /// The expected settings and per-feed scheduling fields act as a lightweight
  /// compare-and-set: a foreground edit or another worker that changed the
  /// schedule wins over this stale candidate.
  Future<List<FeedSource>> markAutoRefreshAttempts({
    required List<FeedSource> candidates,
    required ReaderSettings expectedSettings,
    required DateTime attemptedAt,
  }) async {
    if (candidates.isEmpty) {
      return <FeedSource>[];
    }

    return transaction(() async {
      final ReaderSettings currentSettings = await loadSettings();
      if (currentSettings.autoRefreshMode != expectedSettings.autoRefreshMode ||
          currentSettings.globalAutoRefreshIntervalMinutes !=
              expectedSettings.globalAutoRefreshIntervalMinutes) {
        return <FeedSource>[];
      }

      final DateTime normalizedAttemptedAt = attemptedAt.toUtc();
      final List<FeedSource> marked = <FeedSource>[];

      for (final FeedSource candidate in candidates) {
        final row = await (select(
          feedSources,
        )..where((t) => t.id.equals(candidate.id))).getSingleOrNull();
        final current = row == null ? null : _feedFromRow(row);
        final String attemptKey = '$_autoRefreshAttemptPrefix${candidate.id}';
        final marker =
            await (select(storageMetadata)..where(
                  (StorageMetadata table) => table.key.equals(attemptKey),
                ))
                .getSingleOrNull();
        if (marker != null &&
            !_isAttemptMarkerExpired(marker.value, normalizedAttemptedAt)) {
          continue;
        }
        if (current == null ||
            current.refreshRevision != candidate.refreshRevision ||
            !_sameInstant(
              current.sync.nextRetryAt,
              candidate.sync.nextRetryAt,
            ) ||
            current.url != candidate.url ||
            current.enabled != candidate.enabled ||
            current.autoRefreshEnabled != candidate.autoRefreshEnabled ||
            current.autoRefreshIntervalMinutes !=
                candidate.autoRefreshIntervalMinutes ||
            !_sameInstant(current.lastFetchedAt, candidate.lastFetchedAt) ||
            !_sameInstant(
              current.lastAutoRefreshAttemptAt,
              candidate.lastAutoRefreshAttemptAt,
            ) ||
            !_isAutoRefreshEligible(currentSettings, current)) {
          continue;
        }

        final int updated =
            await (update(
              feedSources,
            )..where((FeedSources table) => table.id.equals(current.id))).write(
              FeedSourcesCompanion(
                lastAutoRefreshAttemptAt: Value<DateTime?>(
                  normalizedAttemptedAt,
                ),
                // Consume a due retry so other schedulers see the new attempt.
                nextRetryAt: const Value(null),
              ),
            );
        if (updated > 0) {
          await into(storageMetadata).insertOnConflictUpdate(
            StorageMetadataCompanion.insert(
              key: '$_autoRefreshAttemptPrefix${current.id}',
              value: normalizedAttemptedAt.toIso8601String(),
            ),
          );
          marked.add(
            current.copyWith(lastAutoRefreshAttemptAt: normalizedAttemptedAt),
          );
        }
      }

      return marked;
    });
  }

  /// Releases refresh-attempt markers after a fetch completes without a
  /// successful merge. A token check prevents an older worker from clearing a
  /// newer worker's in-flight marker.
  Future<void> releaseAutoRefreshAttempts({
    required List<FeedSource> candidates,
  }) async {
    if (candidates.isEmpty) {
      return;
    }

    await transaction(() async {
      for (final FeedSource candidate in candidates) {
        final String key = '$_autoRefreshAttemptPrefix${candidate.id}';
        final String? expectedToken = candidate.lastAutoRefreshAttemptAt
            ?.toUtc()
            .toIso8601String();
        final marker =
            await (select(storageMetadata)
                  ..where((StorageMetadata table) => table.key.equals(key)))
                .getSingleOrNull();
        if (marker != null && marker.value == expectedToken) {
          await (delete(
            storageMetadata,
          )..where((StorageMetadata table) => table.key.equals(key))).go();
        }
      }
    });
  }

  Future<RefreshSummary> mergeAutoRefreshResults({
    required List<FeedRefreshInput> refreshes,
    required ReaderSettings expectedSettings,
    required DateTime fetchedAt,
  }) async {
    final commit = await commitRefreshes(
      refreshes.map(FeedRefresh.new).toList(),
      expectedSettings: expectedSettings,
      fetchedAt: fetchedAt,
    );
    return (
      updatedSources: commit.updatedSources,
      newArticles: commit.newArticles,
    );
  }

  Future<RefreshSummary> mergeManualRefreshResults({
    required List<FeedRefreshInput> refreshes,
    required DateTime fetchedAt,
  }) async {
    final commit = await commitRefreshes(
      refreshes.map(FeedRefresh.new).toList(),
      fetchedAt: fetchedAt,
    );
    return (
      updatedSources: commit.updatedSources,
      newArticles: commit.newArticles,
    );
  }

  /// A worker may release only its own attempt. All checks and writes run in
  /// the same transaction, including validator updates on a 304.
  Future<FeedSource?> _currentRequest(
    FeedSource request,
    ReaderSettings? expected,
  ) async {
    final row = await (select(
      feedSources,
    )..where((t) => t.id.equals(request.id))).getSingleOrNull();
    if (expected != null) {
      final token = request.lastAutoRefreshAttemptAt?.toUtc().toIso8601String();
      if (token == null) return null;
      final removed =
          await (delete(storageMetadata)..where(
                (t) =>
                    t.key.equals('$_autoRefreshAttemptPrefix${request.id}') &
                    t.value.equals(token),
              ))
              .go();
      if (removed == 0) return null;
      final settings = await loadSettings();
      if (row == null ||
          settings.autoRefreshMode != expected.autoRefreshMode ||
          settings.globalAutoRefreshIntervalMinutes !=
              expected.globalAutoRefreshIntervalMinutes ||
          row.autoRefreshEnabled != request.autoRefreshEnabled ||
          row.autoRefreshIntervalMinutes !=
              request.autoRefreshIntervalMinutes ||
          !_isAutoRefreshEligible(settings, _feedFromRow(row))) {
        return null;
      }
    }
    if (row == null ||
        row.url != request.url ||
        row.enabled != request.enabled ||
        row.refreshRevision != request.refreshRevision ||
        !_sameInstant(row.lastFetchedAt, request.lastFetchedAt)) {
      return null;
    }
    final current = _feedFromRow(row);
    final attempted = request.lastAutoRefreshAttemptAt;
    if (expected != null &&
        attempted != null &&
        (current.lastAutoRefreshAttemptAt == null ||
            attempted.isAfter(current.lastAutoRefreshAttemptAt!))) {
      return current.copyWith(lastAutoRefreshAttemptAt: attempted);
    }
    return current;
  }

  Future<FeedSource?> recordRefreshFailure(
    FeedSource source, {
    ReaderSettings? expectedSettings,
    DateTime? retryAfter,
  }) => transaction(() async {
    final current = await _currentRequest(source, expectedSettings);
    if (current == null) return null;
    final now = DateTime.now().toUtc();
    final failures = current.sync.consecutiveFailures + 1;
    final delay = Duration(minutes: 5 << (failures - 1).clamp(0, 6));
    final retry = now.add(delay);
    final deadline = retryAfter != null && retryAfter.isAfter(retry) ? retryAfter : retry;
    // Drift stores seconds. Round up so we never retry ahead of the deadline.
    const second = Duration.microsecondsPerSecond;
    final retryAt = DateTime.fromMicrosecondsSinceEpoch(
      ((deadline.microsecondsSinceEpoch + second - 1) ~/ second) * second,
      isUtc: true,
    );
    final sync = FeedSyncState(
      validators: current.sync.validators,
      lastCheckedAt: now,
      consecutiveFailures: failures,
      nextRetryAt: retryAt,
    );
    final updated = current.copyWith(sync: sync);
    await (update(
      feedSources,
    )..where((t) => t.id.equals(current.id))).write(_feedCompanion(updated));
    return updated;
  });

  Future<RefreshCommit> commitRefreshes(
    List<FeedRefresh> refreshes, {
    required DateTime fetchedAt,
    ReaderSettings? expectedSettings,
  }) => transaction(() async {
    final updated = <FeedSource>[];
    final changed = <String, Article>{};
    final added = <String>{};
    final checkedAt = fetchedAt.toUtc();
    for (final refresh in refreshes) {
      final input = refresh.input;
      final current = await _currentRequest(input.source, expectedSettings);
      if (current == null) continue;
      if (refresh.notModified &&
          (!(current.sync.validators?.hasConditions ?? false) ||
              current.sync.validators != input.source.sync.validators ||
              refresh.validators?.uri != current.sync.validators?.uri)) {
        continue;
      }
      final title = input.fetchedTitle?.trim() ?? '';
      final source = current.copyWith(
        title: current.title.trim().isEmpty && title.isNotEmpty
            ? title
            : current.title,
        siteUrl: input.fetchedSiteUrl,
        iconUrl: input.fetchedIconUrl,
        lastFetchedAt: checkedAt,
        refreshRevision: await _nextRevision(),
        sync: FeedSyncState(
          validators: refresh.validators,
          lastCheckedAt: checkedAt,
        ),
      );
      // Return the persisted timestamp precision for the next compare-and-set.
      final written =
          await (update(feedSources)..where((t) => t.id.equals(source.id)))
              .writeReturning(_feedCompanion(source));
      updated.add(_feedFromRow(written.single));
      if (refresh.notModified || input.articles.isEmpty) continue;
      final index = await _articleIndex(source.id, input.articles);
      for (final candidate in input.articles) {
        if (candidate.sourceId != source.id) {
          throw StateError(
            'Article ${candidate.id} does not belong to ${source.id}.',
          );
        }
        final existing = index.match(candidate);
        final next = ArticleIdentityIndex.merge(candidate, existing);
        if (existing != null && existing.url != next.url) {
          await (delete(storageMetadata)
                ..where((t) => t.key.equals('$_fullTextCachePrefix${next.id}')))
              .go();
        }
        if (existing == null) added.add(next.id);
        index.put(next);
        if (changed[next.id] != null &&
            changed[next.id]!.sourceId != source.id) {
          throw StateError('Article ID collision: ${next.id}');
        }
        changed[next.id] = next;
      }
    }
    if (changed.isNotEmpty) {
      await batch(
        (batch) => batch.insertAllOnConflictUpdate(
          articles,
          changed.values.map(_articleCompanion).toList(),
        ),
      );
    }
    final fresh = added.map((id) => changed[id]!).toList()
      ..sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    return (
      updatedSources: updated,
      newArticles: fresh,
      changedArticles: changed.values.toList(),
    );
  });

  Future<ArticleIdentityIndex> _articleIndex(
    String sourceId,
    List<Article> candidates,
  ) async {
    // Match historical GUIDs and URLs without materializing any article bodies.
    final query = selectOnly(articles)
      ..addColumns([
        articles.id,
        articles.url,
        articles.entryIdentity,
        articles.publishedAt,
        articles.publishedAtEstimated,
        articles.readState,
        articles.starred,
        articles.savedForLater,
      ])
      ..where(articles.sourceId.equals(sourceId));
    final rows = await query.get();
    final index = ArticleIdentityIndex(
      rows.map(
        (row) => Article(
          id: row.read(articles.id)!,
          sourceId: sourceId,
          title: '',
          url: row.read(articles.url)!,
          entryIdentity: row.read(articles.entryIdentity),
          publishedAt: row.read(articles.publishedAt)!,
          publishedAtEstimated: row.read(articles.publishedAtEstimated)!,
          readState: row.read(articles.readState) == 'read'
              ? ArticleReadState.read
              : ArticleReadState.unread,
          starred: row.read(articles.starred)!,
          savedForLater: row.read(articles.savedForLater)!,
        ),
      ),
    );
    // Keep cross-source collision detection below SQLite's parameter limit even
    // when a single feed publishes a very large archive.
    final ids = candidates
        .map((a) => a.id)
        .where((id) => !index.byId.containsKey(id))
        .toList();
    for (var start = 0; start < ids.length; start += 500) {
      final collision =
          await (selectOnly(articles)
                ..addColumns([articles.id])
                ..where(articles.id.isIn(ids.skip(start).take(500)))
                ..limit(1))
              .getSingleOrNull();
      if (collision != null) {
        throw StateError(
          'Article ID collision: ${collision.read(articles.id)}',
        );
      }
    }
    return index;
  }

  bool _isAttemptMarkerExpired(String markerValue, DateTime nowUtc) {
    final DateTime? recordedAt = DateTime.tryParse(markerValue)?.toUtc();
    if (recordedAt == null) {
      return true;
    }
    return nowUtc.difference(recordedAt) >= _autoRefreshAttemptTimeout;
  }

  bool _sameInstant(DateTime? left, DateTime? right) {
    if (left == null || right == null) {
      return left == right;
    }
    return left.isAtSameMomentAs(right);
  }

  bool _isAutoRefreshEligible(ReaderSettings settings, FeedSource source) {
    if (!settings.autoRefreshEnabled || !source.enabled) {
      return false;
    }
    switch (settings.autoRefreshMode) {
      case AutoRefreshMode.allOff:
        return false;
      case AutoRefreshMode.partial:
        return source.autoRefreshEnabled;
      case AutoRefreshMode.allOn:
        return true;
    }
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
      final revision = await _nextRevision();
      await _replaceFeeds([
        for (final feed in feeds)
          feed.copyWith(refreshRevision: revision, sync: const FeedSyncState()),
      ]);
      await (delete(storageMetadata)..where(
            (t) => t.key.like('auto!_refresh!_attempt:%', escapeChar: '!'),
          ))
          .go();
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
      batch.insertAll(feedSources, [
        for (final (index, feed) in feeds.indexed)
          _feedCompanion(feed).copyWith(sortPosition: Value(index)),
      ]);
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
      refreshRevision: Value(feed.refreshRevision),
      resolvedUrl: Value(feed.sync.validators?.uri.toString()),
      etag: Value(feed.sync.validators?.etag),
      lastModified: Value(feed.sync.validators?.lastModified),
      lastCheckedAt: Value(feed.sync.lastCheckedAt),
      consecutiveFailures: Value(feed.sync.consecutiveFailures),
      nextRetryAt: Value(feed.sync.nextRetryAt),
      title: feed.title,
      url: feed.url,
      siteUrl: Value<String?>(feed.siteUrl),
      iconUrl: Value<String?>(feed.iconUrl),
      folderId: Value<String?>(feed.folderId),
      enabled: feed.enabled,
      autoRefreshEnabled: feed.autoRefreshEnabled,
      notificationEnabled: feed.notificationEnabled,
      autoRefreshIntervalMinutes: feed.autoRefreshIntervalMinutes,
      lastAutoRefreshAttemptAt: Value<DateTime?>(
        feed.lastAutoRefreshAttemptAt?.toUtc(),
      ),
      lastFetchedAt: Value<DateTime?>(feed.lastFetchedAt?.toUtc()),
    );
  }

  ArticlesCompanion _articleCompanion(Article article) {
    return ArticlesCompanion.insert(
      id: article.id,
      sourceId: article.sourceId,
      title: article.title,
      author: Value<String?>(article.author),
      publishedAt: article.publishedAt.toUtc(),
      entryIdentity: Value<String?>(article.entryIdentity),
      publishedAtEstimated: Value<bool>(article.publishedAtEstimated),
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
      refreshRevision: row.refreshRevision,
      sync: FeedSyncState(
        validators: row.resolvedUrl == null
            ? null
            : (
                uri: Uri.parse(row.resolvedUrl!),
                etag: row.etag,
                lastModified: row.lastModified,
              ),
        lastCheckedAt: row.lastCheckedAt,
        consecutiveFailures: row.consecutiveFailures,
        nextRetryAt: row.nextRetryAt,
      ),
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
      entryIdentity: row.entryIdentity,
      publishedAtEstimated: row.publishedAtEstimated,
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
