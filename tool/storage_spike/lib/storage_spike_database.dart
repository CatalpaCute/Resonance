import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'storage_spike_database.g.dart';

class ProbeRows extends Table {
  IntColumn get id => integer().autoIncrement()();

  IntColumn get value => integer()();

  @override
  List<Index> get indexes => <Index>[
        Index('storage_probe_value_idx', <Column>[value]),
      ];
}

/// A deliberately tiny database used only to verify native Drift/SQLite
/// compatibility before the production application adopts the dependency.
///
/// WorkManager starts a separate Flutter engine. drift_flutter's
/// shareAcrossIsolates option only shares a Drift server inside one engine, so
/// this spike opens independent connections to the same SQLite file instead.
/// WAL and a per-connection busy timeout let SQLite coordinate those writers.
@DriftDatabase(tables: [ProbeRows])
class StorageSpikeDatabase extends _$StorageSpikeDatabase {
  StorageSpikeDatabase(DatabaseConnection connection) : super(connection);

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
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator migrator) async {
          await migrator.createAll();
        },
      );

  Future<void> insertProbe(int value) async {
    await into(probeRows).insert(ProbeRowsCompanion.insert(value: value));
  }

  Future<List<int>> readProbeValues() async {
    final rows = await (select(probeRows)
          ..orderBy([(ProbeRows row) => OrderingTerm.asc(row.value)]))
        .get();
    return rows.map((row) => row.value).toList();
  }
}
