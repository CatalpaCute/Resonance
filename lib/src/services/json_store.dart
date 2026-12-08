import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../models/article.dart';
import '../models/feed_source.dart';
import '../models/reader_settings.dart';
import '../models/user_profile.dart';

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

class LibraryReadException implements Exception {
  const LibraryReadException(this.fileName);

  final String fileName;

  @override
  String toString() => 'Cannot load rsstool/$fileName';
}

class JsonStore {
  static final Map<String, Future<void>> _pendingFileOperations =
      <String, Future<void>>{};

  JsonStore({
    Future<Directory> Function()? documentsDirectoryResolver,
  }) : _documentsDirectoryResolver =
            documentsDirectoryResolver ?? getApplicationDocumentsDirectory;

  static const String _appFolderName = 'rsstool';
  static const String _usersFolderName = 'users';
  static const String _feedsFileName = 'feeds.json';
  static const String _articlesFileName = 'articles.json';
  static const String _settingsFileName = 'reader_settings.json';
  static const String _currentUserFileName = 'current_user.json';
  static const String _profileFileName = 'profile.json';
  static const String _avatarFileName = 'avatar.jpg';

  final Future<Directory> Function() _documentsDirectoryResolver;

  Future<PersistedReaderState> load() async {
    final Directory root = await _ensureRoot();
    return PersistedReaderState(
      feeds: await _readLibraryFile(root, _feedsFileName, <FeedSource>[],
          (Object? raw) => decodeLibraryCollection(raw, FeedSource.fromJson)),
      articles: await _readLibraryFile(root, _articlesFileName, <Article>[],
          (Object? raw) => decodeLibraryCollection(raw, Article.fromJson)),
      settings: await _readLibraryFile(
        root,
        _settingsFileName,
        ReaderSettings.defaults,
        (Object? raw) => ReaderSettings.fromJson(raw as Map<String, dynamic>),
      ),
    );
  }

  Future<void> saveFeeds(List<FeedSource> feeds) async {
    final Directory root = await _ensureRoot();
    final File file = File(_path(root, _feedsFileName));
    final List<Map<String, dynamic>> payload =
        feeds.map((FeedSource item) => item.toJson()).toList();
    await _writeAtomically(file, _prettyJson(payload));
  }

  Future<void> saveArticles(List<Article> articles) async {
    final Directory root = await _ensureRoot();
    final File file = File(_path(root, _articlesFileName));
    final List<Map<String, dynamic>> payload =
        articles.map((Article item) => item.toJson()).toList();
    await _writeAtomically(file, _prettyJson(payload));
  }

  Future<void> saveSettings(ReaderSettings settings) async {
    final Directory root = await _ensureRoot();
    final File file = File(_path(root, _settingsFileName));
    await _writeAtomically(file, _prettyJson(settings.toJson()));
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
    final Directory root = await _ensureRoot();
    final File feedsFile = File(_path(root, _feedsFileName));
    final File articlesFile = File(_path(root, _articlesFileName));
    final File avatarFile =
        File(_path(_userDirectory(root, identityCode), _avatarFileName));

    return await _safeFileLength(feedsFile) +
        await _safeFileLength(articlesFile) +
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

  Future<T> _readLibraryFile<T>(
    Directory root,
    String name,
    T defaultValue,
    T Function(Object?) decode,
  ) async {
    final File file = File(_path(root, name));
    return _withFileLock<T>(file, () async {
      try {
        try {
          return decode(jsonDecode(await file.readAsString()));
        } on PathNotFoundException {
          // Recover a previous version if the process stopped during replacement.
          final File backup = File('${file.path}.bak');
          if (await backup.exists()) {
            await backup.rename(file.path);
            return decode(jsonDecode(await file.readAsString()));
          }
          // The old writer could stop after deleting the destination.
          if (await File('${file.path}.tmp').exists()) {
            throw const FormatException('Interrupted legacy write');
          }
          return defaultValue;
        }
      } on Object {
        throw LibraryReadException(name);
      }
    });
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
    await _replaceFile(
        file, (File temp) => temp.writeAsString(content, flush: true));
  }

  Future<void> _writeBytesAtomically(File file, List<int> bytes) async {
    await _replaceFile(
        file, (File temp) => temp.writeAsBytes(bytes, flush: true));
  }

  Future<T> _withFileLock<T>(
    File file,
    Future<T> Function() action,
  ) async {
    final String key = file.absolute.path;
    final Future<void>? previousOperation = _pendingFileOperations[key];
    final Completer<void> currentOperation = Completer<void>();
    _pendingFileOperations[key] = currentOperation.future;
    try {
      if (previousOperation != null) {
        await previousOperation;
      }
      final File lockFile = File('${file.path}.lock');
      final RandomAccessFile handle =
          await lockFile.open(mode: FileMode.append);
      try {
        await handle.lock(FileLock.exclusive);
        final File backup = File('${file.path}.bak');
        if (!await file.exists() && await backup.exists()) {
          await backup.rename(file.path);
        }
        return await action();
      } finally {
        try {
          await handle.unlock();
        } finally {
          await handle.close();
        }
      }
    } finally {
      currentOperation.complete();
      if (identical(_pendingFileOperations[key], currentOperation.future)) {
        _pendingFileOperations.remove(key);
      }
    }
  }

  Future<void> _replaceFile(
    File file,
    Future<File> Function(File) write,
  ) async {
    await _withFileLock<void>(file, () async {
      final Directory staging = await file.parent.createTemp('.write-');
      final File backup = File('${file.path}.bak');
      try {
        final File temp = await write(File(_path(staging, 'data')));
        // Windows cannot rename over an existing destination. Move it aside
        // first, then install the fully flushed replacement. If installation
        // fails, put the original back before propagating the error.
        if (await backup.exists()) {
          await backup.delete();
        }
        if (await file.exists()) {
          await file.rename(backup.path);
        }
        try {
          await temp.rename(file.path);
        } catch (_) {
          if (!await file.exists() && await backup.exists()) {
            await backup.rename(file.path);
          }
          rethrow;
        }
        if (await backup.exists()) {
          await backup.delete();
        }
      } finally {
        try {
          await staging.delete(recursive: true);
        } on FileSystemException {
          // Cleanup must not hide a write failure or invalidate a committed write.
        }
      }
    });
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

List<T> decodeLibraryCollection<T>(
  Object? raw,
  T Function(Map<String, dynamic>) decode,
) {
  if (raw is! List<dynamic>) {
    throw const FormatException('Expected a library collection');
  }
  final Set<String> ids = <String>{};
  return raw.map((Object? item) {
    if (item is! Map<String, dynamic>) {
      throw const FormatException('Expected a library record');
    }
    final Object? id = item['id'];
    if (id is! String || id.trim().isEmpty || !ids.add(id)) {
      throw const FormatException('Invalid or duplicate library record ID');
    }
    return decode(item);
  }).toList();
}
