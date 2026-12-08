# Native storage compatibility spike

This package is intentionally isolated from the production application. It
verifies the selected Drift/SQLite runtime on the same Flutter toolchain used
by release builds before production storage code or the application's minimum
Dart SDK constraint is changed.

## Run locally

From this directory:

```sh
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze --fatal-infos
flutter test
```

The generated `storage_spike_database.g.dart` file is produced by
build_runner; it is not a production application artifact.

## What it verifies

- Native SQLite can create a file, commit data, close, and reopen it.
- A failed Drift transaction rolls back all statements.
- Two independent Drift connections can write to the same SQLite file without
  losing committed rows.

Each connection enables SQLite WAL mode and a 5-second busy timeout.

Android WorkManager starts a separate Flutter engine. Drift's
`shareAcrossIsolates` option relies on an `IsolateNameServer` and is limited
to isolates in the same Flutter engine; it is not the cross-engine solution.
The worker must open its own connection to the same database file and rely on
SQLite's file locking and transactions. Cross-engine reactive query streams
are not assumed: the foreground app must reload persisted state when it
resumes.

The repository CI builds temporary Android, Linux, and Windows smoke apps
that depend on this package. Those builds verify native asset/toolchain
integration; they do not replace device-level Android runtime tests.
