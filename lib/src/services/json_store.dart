import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../models/article.dart';
import '../models/archived_source.dart';
import '../models/feed_source.dart';
import '../models/full_text_cache.dart';
import '../models/feed_refresh.dart';
import '../models/reader_settings.dart';
import '../models/reading_position.dart';
import '../models/user_profile.dart';
import '../storage/library_database.dart';

class PersistedReaderState {
  const PersistedReaderState({
    required this.feeds,
    required this.articles,
    required this.settings,
  });

  final List<FeedSource> feeds;
  final List<Article> articles;
  final ReaderSettings settings;
}

class JsonStore {
  JsonStore({
    Future<Directory> Function()? documentsDirectoryResolver,
  }) : _documentsDirectoryResolver =
            documentsDirectoryResolver ?? getApplicationDocumentsDirectory;

  static const String _appFolderName = 'rsstool';
  static const String _usersFolderName = 'users';
  static const String _feedsFileName = 'feeds.json';
  static const String _articlesFileName = 'articles.json';
  static const String _settingsFileName = 'reader_settings.json';
  static const String _libraryDatabaseFileName = 'library.sqlite';
  static const String _currentUserFileName = 'current_user.json';
  static const String _profileFileName = 'profile.json';
  static const String _avatarFileName = 'avatar.jpg';

  final Future<Directory> Function() _documentsDirectoryResolver;

  Future<LibraryDatabase>? _libraryDatabaseFuture;
  Future<void>? _closeFuture;
  bool _isClosed = false;

  Future<File> _recoveryMarker() async =>
      File(_path(await _ensureRoot(), 'library-recovery-required'));

  Future<bool> get recoveryRequired async => (await _recoveryMarker()).exists();

  Future<void> enterRecovery() async {
    final pending = _libraryDatabaseFuture;
    _libraryDatabaseFuture = null;
    await _closeDatabase(pending);
    await (await _recoveryMarker()).create();
  }

  Future<void> finishStartup() async {
    final marker = await _recoveryMarker();
    if (await marker.exists()) await marker.delete();
  }

  Future<PersistedReaderState> load({void Function()? onMigration}) async {
    final LibraryDatabase database = await _database(onMigration: onMigration);
    final snapshot = await database.loadSnapshot();
    return PersistedReaderState(
      feeds: snapshot.feeds,
      articles: snapshot.articles,
      settings: snapshot.settings,
    );
  }

  Future<Article?> updateArticleFlags(
    String id, {
    ArticleReadState? readState,
    bool? starred,
    bool? savedForLater,
  }) async => (await _database()).updateArticleFlags(
    id,
    readState: readState,
    starred: starred,
    savedForLater: savedForLater,
  );

  Future<int> deleteFeed(
    String id, {
    FeedRemovalPolicy policy = FeedRemovalPolicy.deleteAll,
  }) async => (await _database()).deleteFeed(id, policy: policy);

  Future<void> moveFeed(String id, {String? beforeId}) async =>
      (await _database()).moveFeed(id, beforeId: beforeId);

  Future<({List<FeedSource> feeds, ReaderSettings settings})>
  loadRefreshSchedule() async => (await _database()).loadRefreshSchedule();

  Future<List<FeedSource>> addSubscriptions(
    List<FeedSource> feeds,
    Map<String, FeedRefresh> initial, {
    required bool prepend,
  }) async =>
      (await _database()).addSubscriptions(feeds, initial, prepend: prepend);

  Future<void> editSubscription(
    FeedSource original,
    FeedSource edited,
    FeedRefresh? initial,
  ) async => (await _database()).editSubscription(original, edited, initial);

  Future<RefreshCommit> commitRefreshes(
    List<FeedRefresh> refreshes, {
    required DateTime fetchedAt,
    ReaderSettings? expectedSettings,
  }) async {
    // Recovery may have begun in the foreground while a worker was fetching.
    if (await recoveryRequired) {
      return (updatedSources: <FeedSource>[], newArticles: <Article>[], changedArticles: <Article>[]);
    }
    return (await _database()).commitRefreshes(
      refreshes,
      fetchedAt: fetchedAt,
      expectedSettings: expectedSettings,
    );
  }

  Future<FeedSource?> recordRefreshFailure(
    FeedSource source, {
    ReaderSettings? expectedSettings,
    DateTime? retryAfter,
  }) async {
    if (await recoveryRequired) return null;
    return (await _database()).recordRefreshFailure(
      source,
      expectedSettings: expectedSettings,
      retryAfter: retryAfter,
    );
  }

  Future<int> importSubscriptions(List<FeedSource> candidates) async {
    return (await _database()).importSubscriptions(candidates);
  }

  Future<void> saveFeeds(List<FeedSource> feeds) async {
    await (await _database()).saveFeeds(feeds);
  }

  Future<List<FeedSource>> markAutoRefreshAttempts({
    required List<FeedSource> candidates,
    required ReaderSettings expectedSettings,
    required DateTime attemptedAt,
  }) async {
    if (await recoveryRequired) return [];
    return (await _database()).markAutoRefreshAttempts(
      candidates: candidates,
      expectedSettings: expectedSettings,
      attemptedAt: attemptedAt,
    );
  }

  Future<void> releaseAutoRefreshAttempts({
    required List<FeedSource> candidates,
  }) async {
    if (await recoveryRequired) return;
    await (await _database()).releaseAutoRefreshAttempts(
      candidates: candidates,
    );
  }

  Future<RefreshSummary> mergeAutoRefreshResults({
    required List<FeedRefreshInput> refreshes,
    required ReaderSettings expectedSettings,
    required DateTime fetchedAt,
  }) async {
    if (await recoveryRequired) {
      return (updatedSources: <FeedSource>[], newArticles: <Article>[]);
    }
    return (await _database()).mergeAutoRefreshResults(
      refreshes: refreshes,
      expectedSettings: expectedSettings,
      fetchedAt: fetchedAt,
    );
  }

  Future<RefreshSummary> mergeManualRefreshResults({
    required List<FeedRefreshInput> refreshes,
    required DateTime fetchedAt,
  }) async {
    return (await _database()).mergeManualRefreshResults(
      refreshes: refreshes,
      fetchedAt: fetchedAt,
    );
  }

  Future<void> saveArticles(List<Article> articles) async {
    await (await _database()).saveArticles(articles);
  }

  Future<ReaderSettings> updateSettings(
      ReaderSettings Function(ReaderSettings) change) async {
    final db = await _database();
    return db.transaction(() async {
      final settings = change(await db.loadSettings());
      await db.saveSettings(settings);
      return settings;
    });
  }

  Future<void> saveSettings(ReaderSettings settings) async {
    await (await _database()).saveSettings(settings);
  }

  Future<Map<String, ArticleReadingPosition>> loadReadingPositions() async {
    return (await _database()).loadReadingPositions();
  }

  Future<void> updateReadingPosition(ArticleReadingPosition position) async {
    await (await _database()).updateReadingPosition(position);
  }

  Future<Map<String, ArchivedSourceMeta>> loadArchivedSources() async {
    return (await _database()).loadArchivedSources();
  }

  Future<Set<String>> loadCachedFullTextIds() async {
    return (await _database()).loadCachedFullTextIds();
  }

  Future<CachedFullText?> loadFullTextCache(String articleId) async {
    return (await _database()).loadFullTextCache(articleId);
  }

  Future<bool> saveFullTextCache(CachedFullText entry) async =>
      (await _database()).saveFullTextCache(entry);

  Future<void> saveChanges({
    List<FeedSource>? feeds,
    List<Article>? articles,
    ReaderSettings? settings,
  }) async {
    await (await _database()).saveChanges(
      feeds: feeds,
      articles: articles,
      settings: settings,
    );
  }

  /// Commits all structured library state in one SQLite transaction.
  Future<void> saveAll({
    required List<FeedSource> feeds,
    required List<Article> articles,
    required ReaderSettings settings,
  }) async {
    await (await _database()).saveAll(
      feeds: feeds,
      articles: articles,
      settings: settings,
    );
  }

  /// Replaces the cloud-owned library collections atomically.
  /// Reader settings are intentionally not part of the current cloud protocol.
  Future<void> replaceLibrary({
    required List<FeedSource> feeds,
    required List<Article> articles,
  }) async {
    try {
      await (await _database()).replaceLibrary(
        feeds: feeds,
        articles: articles,
      );
      return;
    } on FormatException {
      if (_isClosed) {
        rethrow;
      }
    }

    final LibraryDatabase database = await _openDatabase(
      importLegacyIfNeeded: false,
    );
    try {
      await database.replaceLibrary(
        feeds: feeds,
        articles: articles,
        markLegacyImportCompleted: true,
      );
      if (_isClosed) {
        await database.close();
        throw StateError('JsonStore has already been closed.');
      }
      _libraryDatabaseFuture = Future<LibraryDatabase>.value(database);
    } on Object {
      await database.close();
      rethrow;
    }
  }

  static const _activeLibrary = 'active-library';
  static const _rawFiles = [
    _libraryDatabaseFileName,
    'library.sqlite-wal',
    'library.sqlite-shm',
    'library.sqlite-journal',
    _feedsFileName,
    'feeds.json.tmp',
    _articlesFileName,
    'articles.json.tmp',
    _settingsFileName,
    'reader_settings.json.tmp',
  ];

  Future<Directory> _libraryDirectory(Directory root) async {
    final pointer = File(_path(root, _activeLibrary));
    if (!await pointer.exists()) return root;
    final name = await pointer.readAsString();
    if (!RegExp(r'^restored-[a-zA-Z0-9_-]+$').hasMatch(name)) {
      throw const FormatException('Invalid active library directory.');
    }
    final directory = Directory(_path(root, name));
    if (!await File(_path(directory, _libraryDatabaseFileName)).exists()) {
      throw const FormatException('Restored library database is missing.');
    }
    return directory;
  }

  Future<Uint8List> exportRawLibrary() async {
    final directory = await _libraryDirectory(await _ensureRoot());
    final archive = Archive();
    for (final name in _rawFiles) {
      final file = File(_path(directory, name));
      if (await file.exists()) {
        archive.addFile(ArchiveFile.bytes(name, await file.readAsBytes()));
      }
    }
    if (archive.isEmpty) throw StateError('No library files to export.');
    return ZipEncoder().encodeBytes(archive);
  }

  Future<void> restoreLibraryBackup(Uint8List bytes) async {
    if (_isClosed) throw StateError('JsonStore has already been closed.');
    final root = await _ensureRoot();
    final staged = await root.createTemp('restored-');
    var promoted = false;
    try {
      final dbFile = File(_path(staged, _libraryDatabaseFileName));
      if (bytes.length >= 16 &&
          ascii.decode(bytes.sublist(0, 16), allowInvalid: true) ==
              'SQLite format 3\x00') {
        await dbFile.writeAsBytes(bytes, flush: true);
      } else {
        final archive = ZipDecoder().decodeBytes(bytes);
        for (final entry in archive) {
          if (!entry.isFile || !_rawFiles.contains(entry.name)) continue;
          final content = entry.content;
          if (getCrc32(content) != entry.crc32) {
            throw FormatException('Damaged backup file: ${entry.name}');
          }
          await File(_path(staged, entry.name))
              .writeAsBytes(content, flush: true);
        }
      }
      final hasDatabase = await dbFile.exists();
      if (hasDatabase && await dbFile.length() < 100) {
        throw const FormatException('Incomplete SQLite backup.');
      }
      final db = LibraryDatabase.openAt(dbFile.path);
      try {
        final check = await db.customSelect('PRAGMA integrity_check').get();
        if (check.length != 1 ||
            check.single.read<String>('integrity_check') != 'ok') {
          throw const FormatException('SQLite backup failed integrity check.');
        }
        if (!await db.hasLegacyImportCompleted) {
          for (final name in [_feedsFileName, _articlesFileName]) {
            if (await _readLegacyJsonFile(File(_path(staged, name))) == null) {
              throw FormatException('Missing collection in $name.');
            }
          }
          await _importLegacyJsonIfNeeded(staged, db, null);
        }
        await db.loadSnapshot();
      } finally {
        await db.close();
      }
      await _closeDatabase(_libraryDatabaseFuture);
      _libraryDatabaseFuture = null;
      final pointer = File(_path(root, _activeLibrary));
      final pending = File(_path(staged, 'activate.tmp'));
      await pending.writeAsString(path.basename(staged.path), flush: true);
      await pending.rename(pointer.path);
      promoted = true;
    } finally {
      if (!promoted) await staged.delete(recursive: true);
    }
  }

  Future<void> close() {
    final Future<void>? existing = _closeFuture;
    if (existing != null) {
      return existing;
    }

    _isClosed = true;
    final Future<LibraryDatabase>? pending = _libraryDatabaseFuture;
    _libraryDatabaseFuture = null;
    final Future<void> closing = _closeDatabase(pending);
    _closeFuture = closing;
    return closing;
  }

  Future<void> _closeDatabase(
    Future<LibraryDatabase>? pending,
  ) async {
    if (pending == null) {
      return;
    }
    try {
      final LibraryDatabase database = await pending;
      await database.close();
    } on Object {
      // A failed open has already surfaced to the caller and has no live
      // connection to close. Disposal must not mask that original failure.
    }
  }

  Future<LibraryDatabase> _database({void Function()? onMigration}) async {
    if (_isClosed) {
      throw StateError('JsonStore has already been closed.');
    }

    final Future<LibraryDatabase>? pending = _libraryDatabaseFuture;
    if (pending != null) {
      try {
        return await pending;
      } on Object {
        if (identical(_libraryDatabaseFuture, pending)) {
          _libraryDatabaseFuture = null;
        }
        rethrow;
      }
    }

    final Future<LibraryDatabase> opening =
        _openDatabase(onMigration: onMigration);
    _libraryDatabaseFuture = opening;
    try {
      return await opening;
    } on Object {
      if (identical(_libraryDatabaseFuture, opening)) {
        _libraryDatabaseFuture = null;
      }
      rethrow;
    }
  }

  Future<LibraryDatabase> _openDatabase({
    bool importLegacyIfNeeded = true,
    void Function()? onMigration,
  }) async {
    final Directory root = await _libraryDirectory(await _ensureRoot());
    final LibraryDatabase database = LibraryDatabase.openAt(
      _path(root, _libraryDatabaseFileName),
      onMigration: onMigration,
    );

    try {
      // The first query runs Drift's schema migration before legacy import.
      await database.customSelect('SELECT 1').get();
      if (importLegacyIfNeeded) {
        await _importLegacyJsonIfNeeded(root, database, onMigration);
      }
      return database;
    } on Object {
      await database.close();
      rethrow;
    }
  }

  Future<void> _importLegacyJsonIfNeeded(
    Directory root,
    LibraryDatabase database,
    void Function()? onMigration,
  ) async {
    if (await database.hasLegacyImportCompleted) {
      return;
    }

    onMigration?.call();
    // Parse every legacy file before opening the import transaction. Invalid
    // data leaves the original JSON untouched and the migration marker absent.
    final List<FeedSource> feeds = await _readLegacyFeeds(root);
    final List<Article> articles = await _readLegacyArticles(root);
    final ReaderSettings settings = await _readLegacySettings(root);

    await database.importLegacySnapshot(
      feeds: feeds,
      articles: articles,
      settings: settings,
    );
  }

  Future<List<FeedSource>> _readLegacyFeeds(Directory root) async {
    final Object? raw = await _readLegacyJsonFile(
      File(_path(root, _feedsFileName)),
    );
    if (raw == null) {
      return <FeedSource>[];
    }
    if (raw is! List<dynamic>) {
      throw const FormatException('Legacy feeds.json must contain an array.');
    }

    final Set<String> ids = <String>{};
    final List<FeedSource> feeds = <FeedSource>[];
    for (int index = 0; index < raw.length; index++) {
      final Object? item = raw[index];
      if (item is! Map<String, dynamic>) {
        throw FormatException('Legacy feeds.json item $index is not an object.');
      }
      _requireString(item, 'id', 'feeds.json[$index]');
      _requireString(item, 'url', 'feeds.json[$index]');
      _validateOptionalStrings(
        item,
        const <String>['title', 'siteUrl', 'iconUrl', 'folderId'],
        'feeds.json[$index]',
      );
      _validateOptionalBools(
        item,
        const <String>[
          'enabled',
          'autoRefreshEnabled',
          'notificationEnabled',
        ],
        'feeds.json[$index]',
      );
      _validateOptionalInt(
        item,
        'autoRefreshIntervalMinutes',
        'feeds.json[$index]',
      );
      _validateOptionalDates(
        item,
        const <String>[
          'lastAutoRefreshAttemptAt',
          'lastFetchedAt',
        ],
        'feeds.json[$index]',
      );

      final FeedSource feed;
      try {
        feed = FeedSource.fromJson(item);
      } on Object catch (error) {
        throw FormatException('Invalid feeds.json item $index: $error');
      }
      if (!ids.add(feed.id)) {
        throw FormatException('Duplicate feed id "${feed.id}" in feeds.json.');
      }
      feeds.add(feed);
    }
    return feeds;
  }

  Future<List<Article>> _readLegacyArticles(Directory root) async {
    final Object? raw = await _readLegacyJsonFile(
      File(_path(root, _articlesFileName)),
    );
    if (raw == null) {
      return <Article>[];
    }
    if (raw is! List<dynamic>) {
      throw const FormatException('Legacy articles.json must contain an array.');
    }

    final Set<String> ids = <String>{};
    final List<Article> articles = <Article>[];
    for (int index = 0; index < raw.length; index++) {
      final Object? item = raw[index];
      if (item is! Map<String, dynamic>) {
        throw FormatException(
          'Legacy articles.json item $index is not an object.',
        );
      }
      _requireString(item, 'id', 'articles.json[$index]');
      _requireString(item, 'sourceId', 'articles.json[$index]');
      _validateOptionalStrings(
        item,
        const <String>[
          'title',
          'author',
          'summary',
          'summaryHtml',
          'entryIdentity',
          'content',
          'contentHtml',
          'url',
        ],
        'articles.json[$index]',
      );
      final Object? publishedAt = item['publishedAt'];
      if (publishedAt is! String || DateTime.tryParse(publishedAt) == null) {
        throw FormatException(
          'articles.json[$index].publishedAt is not a valid timestamp.',
        );
      }
      final Object? readState = item['readState'];
      if (readState != null &&
          (readState is! String ||
              !ArticleReadState.values.any(
                (ArticleReadState state) => state.name == readState,
              ))) {
        throw FormatException(
          'articles.json[$index].readState is not a supported value.',
        );
      }
      _validateOptionalBools(
        item,
        const <String>['starred', 'savedForLater', 'publishedAtEstimated'],
        'articles.json[$index]',
      );

      final Article article;
      try {
        article = Article.fromJson(item);
      } on Object catch (error) {
        throw FormatException('Invalid articles.json item $index: $error');
      }
      if (!ids.add(article.id)) {
        throw FormatException(
          'Duplicate article id "${article.id}" in articles.json.',
        );
      }
      // Legacy orphan articles are preserved. No foreign key is installed in
      // this first schema version, so migration never silently drops content.
      articles.add(article);
    }
    return articles;
  }

  Future<ReaderSettings> _readLegacySettings(Directory root) async {
    final Object? raw = await _readLegacyJsonFile(
      File(_path(root, _settingsFileName)),
    );
    if (raw == null) {
      return ReaderSettings.defaults;
    }
    if (raw is! Map<String, dynamic>) {
      throw const FormatException(
        'Legacy reader_settings.json must contain an object.',
      );
    }
    try {
      return ReaderSettings.fromJson(raw);
    } on Object catch (error) {
      throw FormatException('Invalid reader_settings.json: $error');
    }
  }

  Future<Object?> _readLegacyJsonFile(File file) async {
    final File tempFile = File('${file.path}.tmp');
    if (await file.exists()) {
      try {
        return jsonDecode(await file.readAsString());
      } on Object catch (primaryError) {
        if (await tempFile.exists()) {
          try {
            return jsonDecode(await tempFile.readAsString());
          } on Object catch (tempError) {
            throw FormatException(
              'Cannot recover ${file.path}; primary: $primaryError; '
              'temporary: $tempError',
            );
          }
        }
        throw FormatException('Cannot parse ${file.path}: $primaryError');
      }
    }

    // The previous JSON writer could delete the destination before renaming
    // its complete .tmp file. Recover that interrupted first write if present.
    if (await tempFile.exists()) {
      try {
        return jsonDecode(await tempFile.readAsString());
      } on Object catch (error) {
        throw FormatException('Cannot parse ${tempFile.path}: $error');
      }
    }
    return null;
  }

  void _requireString(
    Map<String, dynamic> json,
    String key,
    String location,
  ) {
    final Object? value = json[key];
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('$location.$key must be a non-empty string.');
    }
  }

  void _validateOptionalStrings(
    Map<String, dynamic> json,
    List<String> keys,
    String location,
  ) {
    for (final String key in keys) {
      final Object? value = json[key];
      if (value != null && value is! String) {
        throw FormatException('$location.$key must be a string or null.');
      }
    }
  }

  void _validateOptionalBools(
    Map<String, dynamic> json,
    List<String> keys,
    String location,
  ) {
    for (final String key in keys) {
      final Object? value = json[key];
      if (value != null && value is! bool) {
        throw FormatException('$location.$key must be a boolean or null.');
      }
    }
  }

  void _validateOptionalInt(
    Map<String, dynamic> json,
    String key,
    String location,
  ) {
    final Object? value = json[key];
    if (value != null && value is! int) {
      throw FormatException('$location.$key must be an integer or null.');
    }
  }

  void _validateOptionalDates(
    Map<String, dynamic> json,
    List<String> keys,
    String location,
  ) {
    for (final String key in keys) {
      final Object? value = json[key];
      if (value != null &&
          (value is! String || DateTime.tryParse(value) == null)) {
        throw FormatException('$location.$key must be a valid timestamp or null.');
      }
    }
  }

  Future<CurrentUserSession> loadCurrentUserSession() async {
    final Directory root = await _ensureRoot();
    final File file = File(_path(root, _currentUserFileName));
    if (!await file.exists()) {
      return const CurrentUserSession.signedOut();
    }
    final String content = await file.readAsString();
    if (content.trim().isEmpty) {
      return const CurrentUserSession.signedOut();
    }
    final Object? raw = jsonDecode(content);
    if (raw is! Map<String, dynamic>) {
      return const CurrentUserSession.signedOut();
    }
    return CurrentUserSession.fromJson(raw);
  }

  Future<void> saveCurrentUserSession(CurrentUserSession session) async {
    final Directory root = await _ensureRoot();
    final File file = File(_path(root, _currentUserFileName));
    await _writeAtomically(file, _prettyJson(session.toJson()));
  }

  Future<void> clearCurrentUserSession() async {
    final Directory root = await _ensureRoot();
    final File file = File(_path(root, _currentUserFileName));
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<UserProfile?> loadUserProfile(String identityCode) async {
    final Directory root = await _ensureRoot();
    final File file =
        File(_path(_userDirectory(root, identityCode), _profileFileName));
    if (!await file.exists()) {
      return null;
    }
    final String content = await file.readAsString();
    if (content.trim().isEmpty) {
      return null;
    }
    final Object? raw = jsonDecode(content);
    if (raw is! Map<String, dynamic>) {
      return null;
    }
    return UserProfile.fromJson(raw);
  }

  Future<void> saveUserProfile(UserProfile profile) async {
    final Directory root = await _ensureRoot();
    final Directory userDirectory = _userDirectory(root, profile.identityCode);
    if (!userDirectory.existsSync()) {
      await userDirectory.create(recursive: true);
    }
    final File file = File(_path(userDirectory, _profileFileName));
    await _writeAtomically(file, _prettyJson(profile.toJson()));
  }

  Future<String> saveUserAvatar(
    String identityCode,
    Uint8List bytes,
  ) async {
    final Directory root = await _ensureRoot();
    final Directory userDirectory = _userDirectory(root, identityCode);
    if (!userDirectory.existsSync()) {
      await userDirectory.create(recursive: true);
    }
    final File file = File(_path(userDirectory, _avatarFileName));
    await _writeBytesAtomically(file, bytes);
    return file.path;
  }

  Future<void> deleteUserAvatar(String identityCode) async {
    final Directory root = await _ensureRoot();
    final File file =
        File(_path(_userDirectory(root, identityCode), _avatarFileName));
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<int> estimateCurrentUserContentSyncBytes(String identityCode) async {
    final PersistedReaderState state = await load();
    final String feedsJson = _prettyJson(
      state.feeds.map((FeedSource item) => item.toJson()).toList(),
    );
    final String articlesJson = _prettyJson(
      state.articles.map((Article item) => item.toJson()).toList(),
    );
    final Directory root = await _ensureRoot();
    final File avatarFile =
        File(_path(_userDirectory(root, identityCode), _avatarFileName));

    return utf8.encode(feedsJson).length +
        utf8.encode(articlesJson).length +
        await _safeFileLength(avatarFile);
  }

  Future<Directory> _ensureRoot() async {
    final Directory documentsDir = await _documentsDirectoryResolver();
    final Directory appRoot = Directory(_path(documentsDir, _appFolderName));
    if (!appRoot.existsSync()) {
      await appRoot.create(recursive: true);
    }
    return appRoot;
  }

  String _path(Directory directory, String name) {
    return '${directory.path}${Platform.pathSeparator}$name';
  }

  Directory _userDirectory(Directory root, String identityCode) {
    return Directory(
      _path(
        Directory(_path(root, _usersFolderName)),
        identityCode,
      ),
    );
  }

  Future<void> _writeAtomically(File file, String content) async {
    // Account/profile files remain separate from the SQLite library transaction.
    // Restore will add a recoverable journal for the profile/avatar boundary.
    final File tempFile = File('${file.path}.tmp');
    await tempFile.writeAsString(content, flush: true);

    if (await file.exists()) {
      await file.delete();
    }
    await tempFile.rename(file.path);
  }

  Future<void> _writeBytesAtomically(File file, List<int> bytes) async {
    final File tempFile = File('${file.path}.tmp');
    await tempFile.writeAsBytes(bytes, flush: true);

    if (await file.exists()) {
      await file.delete();
    }
    await tempFile.rename(file.path);
  }

  String _prettyJson(Object value) {
    return const JsonEncoder.withIndent('  ').convert(value);
  }

  Future<int> _safeFileLength(File file) async {
    if (!await file.exists()) {
      return 0;
    }
    return file.length();
  }
}
