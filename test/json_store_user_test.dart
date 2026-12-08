import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rsstool/src/models/reader_settings.dart';
import 'package:rsstool/src/models/user_profile.dart';
import 'package:rsstool/src/services/json_store.dart';

void main() {
  group('JsonStore user persistence', () {
    late Directory documentsDir;
    late JsonStore store;

    setUp(() async {
      documentsDir = await Directory.systemTemp.createTemp('rsstool_store_');
      store = JsonStore(
        documentsDirectoryResolver: () async => documentsDir,
      );
    });

    tearDown(() async {
      if (await documentsDir.exists()) {
        await documentsDir.delete(recursive: true);
      }
    });

    test('creates user profile and current session files', () async {
      final UserProfile profile = UserProfile.createEmpty('AbCd1234EfGh56');

      await store.saveUserProfile(profile);
      await store.saveCurrentUserSession(
        const CurrentUserSession(identityCode: 'AbCd1234EfGh56'),
      );

      final UserProfile? restored = await store.loadUserProfile(
        'AbCd1234EfGh56',
      );
      final CurrentUserSession session = await store.loadCurrentUserSession();
      final String rootPath = p.join(documentsDir.path, 'rsstool');

      expect(
        File(p.join(rootPath, 'current_user.json')).existsSync(),
        isTrue,
      );
      expect(
        File(
          p.join(rootPath, 'users', 'AbCd1234EfGh56', 'profile.json'),
        ).existsSync(),
        isTrue,
      );
      expect(restored?.identityCode, 'AbCd1234EfGh56');
      expect(session.identityCode, 'AbCd1234EfGh56');
    });

    test('signing out clears only the current session file', () async {
      final UserProfile profile = UserProfile.createEmpty('AbCd1234EfGh56');

      await store.saveUserProfile(profile);
      await store.saveCurrentUserSession(
        const CurrentUserSession(identityCode: 'AbCd1234EfGh56'),
      );
      await store.clearCurrentUserSession();

      final String rootPath = p.join(documentsDir.path, 'rsstool');
      expect(
        File(p.join(rootPath, 'current_user.json')).existsSync(),
        isFalse,
      );
      expect(
        File(
          p.join(rootPath, 'users', 'AbCd1234EfGh56', 'profile.json'),
        ).existsSync(),
        isTrue,
      );
    });

    test('saving avatar overwrites the fixed avatar path', () async {
      final UserProfile profile = UserProfile.createEmpty('AbCd1234EfGh56');

      await store.saveUserProfile(profile);
      final String firstPath = await store.saveUserAvatar(
        profile.identityCode,
        Uint8List.fromList(<int>[1, 2, 3]),
      );
      final String secondPath = await store.saveUserAvatar(
        profile.identityCode,
        Uint8List.fromList(<int>[4, 5]),
      );

      expect(firstPath, secondPath);
      expect(File(secondPath).readAsBytesSync(), <int>[4, 5]);
    });

    test('deleting avatar removes the local avatar file only', () async {
      final UserProfile profile = UserProfile.createEmpty('AbCd1234EfGh56');

      await store.saveUserProfile(profile);
      final String avatarPath = await store.saveUserAvatar(
        profile.identityCode,
        Uint8List.fromList(<int>[1, 2, 3]),
      );

      await store.deleteUserAvatar(profile.identityCode);

      expect(File(avatarPath).existsSync(), isFalse);
      expect(await store.loadUserProfile(profile.identityCode), isNotNull);
    });

    test('two writers replace settings without losing the destination',
        () async {
      final JsonStore other = JsonStore(
        documentsDirectoryResolver: () async => documentsDir,
      );
      await store.saveSettings(ReaderSettings.defaults
          .copyWith(globalAutoRefreshIntervalMinutes: 180));
      await Future.wait(<Future<void>>[
        for (int i = 0; i < 12; i++)
          (i.isEven ? store : other).saveSettings(
            ReaderSettings.defaults
                .copyWith(globalAutoRefreshIntervalMinutes: 60),
          ),
        for (int i = 0; i < 12; i++)
          store.load().then((PersistedReaderState state) {
            expect(state.settings.globalAutoRefreshIntervalMinutes,
                anyOf(60, 180));
          }),
      ]);
      expect(
          (await store.load()).settings.globalAutoRefreshIntervalMinutes, 60);
    });

    test('a failed replacement preserves the previous settings', () async {
      await store.saveSettings(
        ReaderSettings.defaults.copyWith(globalAutoRefreshIntervalMinutes: 60),
      );

      await expectLater(
        IOOverrides.runWithIOOverrides(
          () => store.saveSettings(ReaderSettings.defaults),
          _RejectFileRename(),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(
          (await store.load()).settings.globalAutoRefreshIntervalMinutes, 60);
    });

    test(
        'an interrupted legacy write requires recovery rather than an empty library',
        () async {
      expect((await store.load()).articles, isEmpty);
      final File temp =
          File(p.join(documentsDir.path, 'rsstool', 'articles.json.tmp'));
      await temp.writeAsString('[]');

      await expectLater(store.load(), throwsA(isA<LibraryReadException>()));
      expect(await temp.readAsString(), '[]');
    });
  });
}

final class _RejectFileRename extends IOOverrides {
  @override
  File createFile(String path) => _RenameFailingFile(super.createFile(path));
}

class _RenameFailingFile implements File {
  _RenameFailingFile(this._file);

  final File _file;

  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    await _file.writeAsString(contents,
        mode: mode, encoding: encoding, flush: flush);
    return this;
  }

  @override
  Future<File> rename(String newPath) async {
    throw FileSystemException('Simulated replacement failure', newPath);
  }

  @override
  Future<bool> exists() => _file.exists();

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      _file.delete(recursive: recursive);

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) =>
      _file.open(mode: mode);

  @override
  File get absolute => _file.absolute;

  @override
  String get path => _file.path;

  @override
  Directory get parent => _file.parent;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
