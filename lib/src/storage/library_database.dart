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

  IntColumn get sortPosition => integer().withDefault(const Constant(0))();

  IntColumn get refreshRevision => integer().withDefault(const Constant(0))();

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
  LibraryDatabase(super.e, {this.onMigration});

  final void Function()? onMigration;

  static const String _settingsKey = 'reader_settings';
  static const String _legacyImportKey = 'legacy_json_import_v1';
  static const String _autoRefreshAttemptPrefix = 'auto_refresh_attempt:';
  static const Duration _autoRefreshAttemptTimeout = Duration(minutes: 10);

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

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (migrator, from, to) async {
          if (from > to) {
            throw StateError('Unsupported library version $from.');
          }
          onMigration?.call();
          await transaction(() async {
            final version =
                await customSelect('PRAGMA user_version').getSingle();
            if (version.read<int>('user_version') >= 2) return;
            await migrator.addColumn(feedSources, feedSources.sortPosition);
            await migrator.addColumn(feedSources, feedSources.refreshRevision);
            await customStatement(
                'UPDATE feed_sources SET sort_position = rowid');
            await customStatement('PRAGMA user_version = 2');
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

  Future<bool> get hasLegacyImportCompleted async {
    final row = await (select(storageMetadata)
          ..where((StorageMetadata table) => table.key.equals(_legacyImportKey)))
        .getSingleOrNull();
    return row != null;
  }

  Future<List<FeedSource>> loadFeeds() async {
    final rows = await (select(feedSources)
          ..orderBy([(table) => OrderingTerm.asc(table.sortPosition)]))
        .get();
    return rows.map<FeedSource>(_feedFromRow).toList(growable: false);
  }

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
        .writeReturning(ArticlesCompanion(
      readState: Value.absentIfNull(readState?.name),
      starred: Value.absentIfNull(starred),
      savedForLater: Value.absentIfNull(savedForLater),
    ));
    return rows.isEmpty ? null : _articleFromRow(rows.single);
  }

  Future<void> _ensureAvailableUrl(String url, String id) async {
    final match = await (select(feedSources)
          ..where((table) => table.url.equals(url) & table.id.equals(id).not())
          ..limit(1))
        .getSingleOrNull();
    if (match != null) throw StateError('Feed URL already in use: $url');
  }

  Future<void> writeFeed(
    FeedSource feed, {
    FeedSource? original,
    List<Article>? fetchedArticles,
  }) =>
      transaction(() async {
        final query = select(feedSources)
          ..where((table) => table.id.equals(feed.id));
        if (original == null) {
          await _ensureAvailableUrl(feed.url, feed.id);
          final first = await (select(feedSources)
                ..orderBy([(table) => OrderingTerm.asc(table.sortPosition)])
                ..limit(1))
              .getSingleOrNull();
          await into(feedSources).insert(_feedCompanion(feed).copyWith(
            sortPosition: Value((first?.sortPosition ?? 0) - 1),
            refreshRevision: Value(await _nextRevision()),
          ));
        } else {
          final current = await query.getSingleOrNull();
          if (current == null ||
              original.id != feed.id ||
              current.url != original.url) {
            throw StateError('Subscription changed while editing.');
          }
          final urlChanged = feed.url != original.url;
          if (urlChanged) {
            await _ensureAvailableUrl(feed.url, feed.id);
            if (fetchedArticles == null) {
              throw ArgumentError('A changed URL requires a fetch result.');
            }
            await (delete(storageMetadata)
                  ..where((table) =>
                      table.key.equals('$_autoRefreshAttemptPrefix${feed.id}')))
                .go();
          }
          await (update(feedSources)
                ..where((table) => table.id.equals(feed.id)))
              .write(
            FeedSourcesCompanion(
              title: feed.title == original.title
                  ? const Value.absent()
                  : Value(feed.title),
              url: urlChanged ? Value(feed.url) : const Value.absent(),
              autoRefreshEnabled:
                  feed.autoRefreshEnabled == original.autoRefreshEnabled
                      ? const Value.absent()
                      : Value(feed.autoRefreshEnabled),
              notificationEnabled:
                  feed.notificationEnabled == original.notificationEnabled
                      ? const Value.absent()
                      : Value(feed.notificationEnabled),
              autoRefreshIntervalMinutes: feed.autoRefreshIntervalMinutes ==
                      original.autoRefreshIntervalMinutes
                  ? const Value.absent()
                  : Value(feed.autoRefreshIntervalMinutes),
              siteUrl: urlChanged ? Value(feed.siteUrl) : const Value.absent(),
              iconUrl: urlChanged ? Value(feed.iconUrl) : const Value.absent(),
              lastAutoRefreshAttemptAt:
                  urlChanged ? const Value(null) : const Value.absent(),
            ),
          );
        }
        if (fetchedArticles != null) {
          final current = _feedFromRow(await query.getSingle());
          await mergeManualRefreshResults(refreshes: [
            (
              source: current,
              fetchedTitle: feed.title,
              fetchedSiteUrl: null,
              fetchedIconUrl: null,
              articles: fetchedArticles,
            )
          ], fetchedAt: feed.lastFetchedAt!);
        }
      });

  Future<void> deleteFeed(String id) => transaction(() async {
        await (delete(feedSources)..where((table) => table.id.equals(id))).go();
        await (delete(articles)..where((table) => table.sourceId.equals(id))).go();
        await (delete(storageMetadata)
              ..where((table) => table.key.equals('$_autoRefreshAttemptPrefix$id')))
            .go();
      });

  Future<void> moveFeed(String id, {String? beforeId}) => transaction(() async {
        final rows = await (select(feedSources)
              ..orderBy([(table) => OrderingTerm.asc(table.sortPosition)]))
            .get();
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

      final Map<String, FeedSource> currentById = <String, FeedSource>{
        for (final FeedSource source in await loadFeeds()) source.id: source,
      };
      final DateTime normalizedAttemptedAt = attemptedAt.toUtc();
      final List<FeedSource> marked = <FeedSource>[];

      for (final FeedSource candidate in candidates) {
        final FeedSource? current = currentById[candidate.id];
        final String attemptKey = '$_autoRefreshAttemptPrefix${candidate.id}';
        final String? expectedAttemptToken =
            candidate.lastAutoRefreshAttemptAt?.toUtc().toIso8601String();
        final marker = await (select(storageMetadata)
              ..where((StorageMetadata table) => table.key.equals(attemptKey)))
            .getSingleOrNull();
        if (marker != null &&
            marker.value != expectedAttemptToken &&
            !_isAttemptMarkerExpired(marker.value, normalizedAttemptedAt)) {
          continue;
        }
        if (current == null ||
            current.refreshRevision != candidate.refreshRevision ||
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

        final int updated = await (update(feedSources)
              ..where((FeedSources table) => table.id.equals(current.id)))
            .write(
          FeedSourcesCompanion(
            lastAutoRefreshAttemptAt: Value<DateTime?>(normalizedAttemptedAt),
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
        final String? expectedToken =
            candidate.lastAutoRefreshAttemptAt?.toUtc().toIso8601String();
        final marker = await (select(storageMetadata)
              ..where((StorageMetadata table) => table.key.equals(key)))
            .getSingleOrNull();
        if (marker != null && marker.value == expectedToken) {
          await (delete(storageMetadata)
                ..where((StorageMetadata table) => table.key.equals(key)))
              .go();
        }
      }
    });
  }

  /// Applies fetched content to the latest database state in one transaction.
  ///
  /// Only feeds that still exist, still use the requested URL, and still own
  /// this refresh attempt are updated. Existing article read/bookmark state is
  /// retained, and unrelated/deleted rows are never re-created from a snapshot.
  Future<({
    List<FeedSource> updatedSources,
    List<Article> newArticles,
  })> mergeAutoRefreshResults({
    required List<
            ({
              FeedSource source,
              String? fetchedTitle,
              String? fetchedSiteUrl,
              String? fetchedIconUrl,
              List<Article> articles,
            })>
        refreshes,
    required ReaderSettings expectedSettings,
    required DateTime fetchedAt,
  }) async {
    if (refreshes.isEmpty) {
      return (
        updatedSources: <FeedSource>[],
        newArticles: <Article>[],
      );
    }

    return transaction(() async {
      final ReaderSettings currentSettings = await loadSettings();
      final Map<String, FeedSource> feedsById = <String, FeedSource>{
        for (final FeedSource source in await loadFeeds()) source.id: source,
      };
      final Set<String> refreshedSourceIds = refreshes
          .map((refresh) => refresh.source.id)
          .toSet();
      final Set<String> candidateArticleIds = <String>{
        for (final refresh in refreshes)
          for (final Article candidate in refresh.articles) candidate.id,
      };
      final List<ArticleRow> existingRows = await (select(articles)
            ..where(
              (Articles table) => candidateArticleIds.isEmpty
                  ? table.sourceId.isIn(refreshedSourceIds)
                  : table.sourceId.isIn(refreshedSourceIds) |
                      table.id.isIn(candidateArticleIds),
            ))
          .get();
      final Map<String, Article> articlesById = <String, Article>{
        for (final ArticleRow row in existingRows)
          row.id: _articleFromRow(row),
      };
      final Map<String, Map<String, Article>> articlesBySourceAndUrl =
          <String, Map<String, Article>>{};
      for (final Article article in articlesById.values) {
        final String trimmedUrl = article.url.trim();
        if (trimmedUrl.isNotEmpty) {
          articlesBySourceAndUrl
              .putIfAbsent(article.sourceId, () => <String, Article>{})
              [trimmedUrl] = article;
        }
      }

      final DateTime normalizedFetchedAt = fetchedAt.toUtc();
      final List<FeedSource> updatedSources = <FeedSource>[];
      final Map<String, Article> changedArticlesById = <String, Article>{};
      final List<Article> newArticles = <Article>[];

      for (final refresh in refreshes) {
        final FeedSource attemptedSource = refresh.source;
        final String attemptKey =
            '$_autoRefreshAttemptPrefix${attemptedSource.id}';
        final String? expectedAttemptToken =
            attemptedSource.lastAutoRefreshAttemptAt?.toUtc().toIso8601String();
        final marker = await (select(storageMetadata)
              ..where((StorageMetadata table) => table.key.equals(attemptKey)))
            .getSingleOrNull();
        if (marker == null || marker.value != expectedAttemptToken) {
          continue;
        }

        final bool settingsUnchanged =
            currentSettings.autoRefreshMode == expectedSettings.autoRefreshMode &&
                currentSettings.globalAutoRefreshIntervalMinutes ==
                    expectedSettings.globalAutoRefreshIntervalMinutes;
        final FeedSource? current = feedsById[attemptedSource.id];
        if (!settingsUnchanged ||
            current == null ||
            current.refreshRevision != attemptedSource.refreshRevision ||
            current.url != attemptedSource.url ||
            current.enabled != attemptedSource.enabled ||
            current.autoRefreshEnabled != attemptedSource.autoRefreshEnabled ||
            current.autoRefreshIntervalMinutes !=
                attemptedSource.autoRefreshIntervalMinutes ||
            !_sameInstant(current.lastFetchedAt, attemptedSource.lastFetchedAt) ||
            !_isAutoRefreshEligible(currentSettings, current)) {
          await (delete(storageMetadata)
                ..where((StorageMetadata table) => table.key.equals(attemptKey)))
              .go();
          continue;
        }

        final DateTime? currentAttemptAt = current.lastAutoRefreshAttemptAt;
        final DateTime? attemptedAt = attemptedSource.lastAutoRefreshAttemptAt;
        final DateTime? latestAttemptAt = currentAttemptAt != null &&
                (attemptedAt == null ||
                    currentAttemptAt.isAfter(attemptedAt))
            ? currentAttemptAt
            : attemptedAt;
        final String? fetchedTitle = refresh.fetchedTitle?.trim();
        final FeedSource updatedSource = current.copyWith(
          refreshRevision: await _nextRevision(),
          title: current.title.trim().isEmpty &&
                  fetchedTitle != null &&
                  fetchedTitle.isNotEmpty
              ? fetchedTitle
              : current.title,
          siteUrl: refresh.fetchedSiteUrl ?? current.siteUrl,
          iconUrl: refresh.fetchedIconUrl ?? current.iconUrl,
          lastAutoRefreshAttemptAt: latestAttemptAt?.toUtc(),
          lastFetchedAt: normalizedFetchedAt,
        );
        await into(feedSources).insertOnConflictUpdate(
          _feedCompanion(updatedSource),
        );
        feedsById[updatedSource.id] = updatedSource;
        updatedSources.add(updatedSource);

        for (final Article candidate in refresh.articles) {
          if (candidate.sourceId != updatedSource.id) {
            throw StateError(
              'Refresh article ${candidate.id} belongs to '
              '${candidate.sourceId}, not ${updatedSource.id}.',
            );
          }

          final Article? existingById = articlesById[candidate.id];
          if (existingById != null &&
              existingById.sourceId != candidate.sourceId) {
            throw StateError(
              'Refresh article ID collision for ${candidate.id}.',
            );
          }
          final String candidateUrl = candidate.url.trim();
          final Article? existing = existingById ??
              (candidateUrl.isEmpty
                  ? null
                  : articlesBySourceAndUrl[candidate.sourceId]
                      ?[candidateUrl]);
          final Article nextArticle = candidate.copyWith(
            id: existing?.id ?? candidate.id,
            publishedAt: candidate.publishedAt.toUtc(),
            readState: existing?.readState ?? ArticleReadState.unread,
            starred: existing?.starred ?? false,
            savedForLater: existing?.savedForLater ?? false,
          );

          articlesById[nextArticle.id] = nextArticle;
          if (existing == null) {
            newArticles.add(nextArticle);
          }
          changedArticlesById[nextArticle.id] = nextArticle;

          final String nextUrl = nextArticle.url.trim();
          if (nextUrl.isNotEmpty) {
            articlesBySourceAndUrl
                .putIfAbsent(
                  nextArticle.sourceId,
                  () => <String, Article>{},
                )[nextUrl] = nextArticle;
          }
        }
        await (delete(storageMetadata)
              ..where((StorageMetadata table) => table.key.equals(attemptKey)))
            .go();
      }

      if (changedArticlesById.isNotEmpty) {
        await batch((Batch batch) {
          batch.insertAllOnConflictUpdate(
            articles,
            changedArticlesById.values
                .map(_articleCompanion)
                .toList(growable: false),
          );
        });
      }

      newArticles.sort(
        (Article a, Article b) => b.publishedAt.compareTo(a.publishedAt),
      );
      return (
        updatedSources: updatedSources,
        newArticles: newArticles,
      );
    });
  }

  /// Applies foreground refresh results to the latest database state.
  ///
  /// The network request is performed before this transaction starts. At
  /// commit time the feed must still exist, retain the requested URL and
  /// enabled state, and have the same last-fetched timestamp as the request
  /// snapshot. This prevents deleted, edited, or superseded requests from
  /// restoring stale feed data. Current feed configuration and article
  /// read/bookmark state are always taken from SQLite.
  Future<({
    List<FeedSource> updatedSources,
    List<Article> newArticles,
  })> mergeManualRefreshResults({
    required List<
            ({
              FeedSource source,
              String? fetchedTitle,
              String? fetchedSiteUrl,
              String? fetchedIconUrl,
              List<Article> articles,
            })>
        refreshes,
    required DateTime fetchedAt,
  }) async {
    if (refreshes.isEmpty) {
      return (
        updatedSources: <FeedSource>[],
        newArticles: <Article>[],
      );
    }

    return transaction(() async {
      final Map<String, FeedSource> feedsById = <String, FeedSource>{
        for (final FeedSource source in await loadFeeds()) source.id: source,
      };
      final Set<String> refreshedSourceIds = refreshes
          .map((refresh) => refresh.source.id)
          .toSet();
      final Set<String> candidateArticleIds = <String>{
        for (final refresh in refreshes)
          for (final Article candidate in refresh.articles) candidate.id,
      };
      final List<ArticleRow> existingRows = await (select(articles)
            ..where(
              (Articles table) => candidateArticleIds.isEmpty
                  ? table.sourceId.isIn(refreshedSourceIds)
                  : table.sourceId.isIn(refreshedSourceIds) |
                      table.id.isIn(candidateArticleIds),
            ))
          .get();
      final Map<String, Article> articlesById = <String, Article>{
        for (final ArticleRow row in existingRows)
          row.id: _articleFromRow(row),
      };
      final Map<String, Map<String, Article>> articlesBySourceAndUrl =
          <String, Map<String, Article>>{};
      for (final Article article in articlesById.values) {
        final String url = article.url.trim();
        if (url.isNotEmpty) {
          articlesBySourceAndUrl
              .putIfAbsent(article.sourceId, () => <String, Article>{})[url] =
              article;
        }
      }

      final DateTime normalizedFetchedAt = fetchedAt.toUtc();
      final List<FeedSource> updatedSources = <FeedSource>[];
      final Map<String, Article> changedArticlesById = <String, Article>{};
      final List<Article> newArticles = <Article>[];

      for (final refresh in refreshes) {
        final FeedSource requestedSource = refresh.source;
        final FeedSource? current = feedsById[requestedSource.id];
        if (current == null ||
            current.refreshRevision != requestedSource.refreshRevision ||
            current.url != requestedSource.url ||
            current.enabled != requestedSource.enabled ||
            !_sameInstant(current.lastFetchedAt, requestedSource.lastFetchedAt)) {
          continue;
        }

        final String? fetchedTitle = refresh.fetchedTitle?.trim();
        final FeedSource updatedSource = current.copyWith(
          refreshRevision: await _nextRevision(),
          title: current.title.trim().isEmpty &&
                  fetchedTitle != null &&
                  fetchedTitle.isNotEmpty
              ? fetchedTitle
              : current.title,
          siteUrl: refresh.fetchedSiteUrl ?? current.siteUrl,
          iconUrl: refresh.fetchedIconUrl ?? current.iconUrl,
          lastFetchedAt: normalizedFetchedAt,
        );
        await into(feedSources).insertOnConflictUpdate(
          _feedCompanion(updatedSource),
        );
        feedsById[updatedSource.id] = updatedSource;
        updatedSources.add(updatedSource);

        for (final Article candidate in refresh.articles) {
          if (candidate.sourceId != updatedSource.id) {
            throw StateError(
              'Refresh article ${candidate.id} belongs to '
              '${candidate.sourceId}, not ${updatedSource.id}.',
            );
          }

          final Article? existingById = articlesById[candidate.id];
          if (existingById != null &&
              existingById.sourceId != candidate.sourceId) {
            throw StateError(
              'Refresh article ID collision for ${candidate.id}.',
            );
          }
          final String candidateUrl = candidate.url.trim();
          final Article? existing = existingById ??
              (candidateUrl.isEmpty
                  ? null
                  : articlesBySourceAndUrl[candidate.sourceId]?[candidateUrl]);
          final Article nextArticle = candidate.copyWith(
            id: existing?.id ?? candidate.id,
            publishedAt: candidate.publishedAt.toUtc(),
            readState: existing?.readState ?? ArticleReadState.unread,
            starred: existing?.starred ?? false,
            savedForLater: existing?.savedForLater ?? false,
          );

          articlesById[nextArticle.id] = nextArticle;
          if (existing == null) {
            newArticles.add(nextArticle);
          }
          changedArticlesById[nextArticle.id] = nextArticle;

          final String nextUrl = nextArticle.url.trim();
          if (nextUrl.isNotEmpty) {
            articlesBySourceAndUrl
                .putIfAbsent(
                  nextArticle.sourceId,
                  () => <String, Article>{},
                )[nextUrl] = nextArticle;
          }
        }
      }

      if (changedArticlesById.isNotEmpty) {
        await batch((Batch batch) {
          batch.insertAllOnConflictUpdate(
            articles,
            changedArticlesById.values
                .map(_articleCompanion)
                .toList(growable: false),
          );
        });
      }

      newArticles.sort(
        (Article a, Article b) => b.publishedAt.compareTo(a.publishedAt),
      );
      return (
        updatedSources: updatedSources,
        newArticles: newArticles,
      );
    });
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

  bool _isAutoRefreshEligible(
    ReaderSettings settings,
    FeedSource source,
  ) {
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
      await _replaceFeeds(
          [for (final feed in feeds) feed.copyWith(refreshRevision: revision)]);
      await (delete(storageMetadata)
            ..where((table) =>
                table.key.like('auto!_refresh!_attempt:%', escapeChar: '!')))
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
      batch.insertAll(
        feedSources,
        [
          for (final (index, feed) in feeds.indexed)
            _feedCompanion(feed).copyWith(sortPosition: Value(index))
        ],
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
      refreshRevision: Value(feed.refreshRevision),
      siteUrl: Value<String?>(feed.siteUrl),
      iconUrl: Value<String?>(feed.iconUrl),
      folderId: Value<String?>(feed.folderId),
      enabled: feed.enabled,
      autoRefreshEnabled: feed.autoRefreshEnabled,
      notificationEnabled: feed.notificationEnabled,
      autoRefreshIntervalMinutes: feed.autoRefreshIntervalMinutes,
      lastAutoRefreshAttemptAt:
          Value<DateTime?>(feed.lastAutoRefreshAttemptAt?.toUtc()),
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
      refreshRevision: row.refreshRevision,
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
