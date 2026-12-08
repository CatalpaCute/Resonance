import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

/// A deliberately tiny database used only to verify native Drift/SQLite
/// compatibility before the production application adopts the dependency.
///
/// WorkManager starts a separate Flutter engine. drift_flutter's
/// shareAcrossIsolates option only shares a Drift server inside one engine, so
/// this spike opens independent connections to the same SQLite file instead.
/// WAL and a per-connection busy timeout let SQLite coordinate those writers.
class StorageSpikeDatabase extends GeneratedDatabase {
  StorageSpikeDatabase(DatabaseConnection connection) : super.connect(connection);

  static const String _databaseName = 'resonance_storage_spike';

  static StorageSpikeDatabase openAt(String databasePath) {
    return StorageSpikeDatabase(
      driftDatabase(
        name: _databaseName,
        native: DriftNativeOptions(
          databasePath: () async => databasePath,
          tempDirectoryPath: () async => Directory.systemTemp.path,
          setup: (database) {
            database.execute('PRAGMA journal_mode = WAL');
            database.execute('PRAGMA busy_timeout = 5000');
          },
        ),
      ),
    );
  }

  /// Opens the database at the standard application documents location.
  /// Used by the temporary platform build smoke apps.
  static StorageSpikeDatabase openDefault() {
    return StorageSpikeDatabase(
      driftDatabase(
        name: _databaseName,
        native: DriftNativeOptions(
          setup: (database) {
            database.execute('PRAGMA journal_mode = WAL');
            database.execute('PRAGMA busy_timeout = 5000');
          },
        ),
      ),
    );
  }

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo> get allTables => const <TableInfo>[];

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator migrator) async {
          await customStatement('''
            CREATE TABLE storage_probe (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              value INTEGER NOT NULL
            )
          ''');
        },
      );

  Future<void> insertProbe(int value) {
    return customStatement(
      'INSERT INTO storage_probe (value) VALUES ($value)',
    );
  }

  Future<List<int>> readProbeValues() async {
    final rows = await customSelect(
      'SELECT value FROM storage_probe ORDER BY value',
    ).get();
    return rows.map((row) => row.data['value']! as int).toList();
  }
}
