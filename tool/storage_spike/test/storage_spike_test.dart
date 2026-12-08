import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:resonance_storage_spike/storage_spike_database.dart';

void main() {
  group('Drift native storage compatibility spike', () {
    late Directory tempDirectory;

    setUpAll(() {
      // The independent-connection test intentionally opens two database
      // objects against one file, each with its own SQLite executor.
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    });

    setUp(() async {
      tempDirectory =
          await Directory.systemTemp.createTemp('resonance_drift_spike_');
    });

    tearDown(() async {
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    });

    String databasePath() =>
        '${tempDirectory.path}${Platform.pathSeparator}library.sqlite';

    test('creates, commits, closes and reopens a native SQLite database',
        () async {
      final StorageSpikeDatabase first =
          StorageSpikeDatabase.openAt(databasePath());

      await first.insertProbe(17);
      expect(await first.readProbeValues(), <int>[17]);
      await first.close();

      final StorageSpikeDatabase reopened =
          StorageSpikeDatabase.openAt(databasePath());
      expect(await reopened.readProbeValues(), <int>[17]);
      await reopened.close();
    });

    test('rolls back every statement in a failed transaction', () async {
      final StorageSpikeDatabase database =
          StorageSpikeDatabase.openAt(databasePath());

      await expectLater(
        database.transaction(() async {
          await database.insertProbe(1);
          await database.insertProbe(2);
          throw StateError('injected transaction failure');
        }),
        throwsA(isA<StateError>()),
      );

      expect(await database.readProbeValues(), isEmpty);
      await database.close();
    });

    test('coordinates independent connections writing the same database file',
        () async {
      final StorageSpikeDatabase foreground =
          StorageSpikeDatabase.openAt(databasePath());

      // Force the first connection to create the schema before opening the
      // second independent connection against the same file.
      expect(await foreground.readProbeValues(), isEmpty);

      final StorageSpikeDatabase background =
          StorageSpikeDatabase.openAt(databasePath());
      expect(await background.readProbeValues(), isEmpty);

      await Future.wait(
        List<Future<void>>.generate(40, (int value) {
          final StorageSpikeDatabase connection =
              value.isEven ? foreground : background;
          return connection.transaction(() => connection.insertProbe(value));
        }),
      );

      expect(
        await foreground.readProbeValues(),
        List<int>.generate(40, (int value) => value),
      );

      await background.close();
      await foreground.close();
    });
  });
}
