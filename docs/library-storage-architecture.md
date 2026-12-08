# Library storage architecture

Status: active architecture refactor. Phase 1 SQLite/Drift library storage and
legacy JSON migration are implemented; row-level refresh merge and profile/avatar
restore journaling remain follow-up work.
The implementation is gated by the compatibility and data-preservation checks
below.

## Problem statement

Resonance currently stores feeds, articles, reader settings, account session,
profiles, and avatars as separate JSON files. JsonStore commits each file
independently. There is no transaction spanning the feed/article collections,
and the current background refresh reads a snapshot, performs network I/O, and
later writes that stale snapshot back. Cloud restore similarly updates several
files and in-memory state in separate steps.

The target is not merely an atomic write for one file. The target is a
recoverable library repository that preserves user changes under foreground /
background concurrency and never exposes a partially restored library.

## Storage decision

Use SQLite as the authoritative store for structured library data. Use Drift
as the typed query, transaction, and schema-migration layer. Do not extend a
custom multi-file JSON transaction/locking implementation.

The Phase 0 compatibility spike pins these package lines in an isolated
package:

- `drift: 2.34.4`
- `drift_flutter: 0.3.1`
- `drift_dev: 2.34.0` (generator)
- `build_runner: 2.15.1` (code generation runner)

This compatible set requires Dart 3.10 or newer. The latest `drift_dev` line was
not usable with the pinned Flutter SDK: it requires analyzer 13+, whose meta
constraint conflicts with Flutter 3.41.9's pinned meta version. The spike uses
the last pre-analyzer-13 generator line rather than overriding Flutter's SDK
packages. The application currently declares
Dart >=3.4, while its release workflow is pinned to Flutter 3.41.9 (Dart
3.11.5). The spike therefore tests the actual release toolchain without
silently changing the production app's declared minimum SDK. Before Phase 1,
make an explicit compatibility decision: either raise the app minimum to
Dart 3.10 or select and validate an older dependency line. Do not quietly
introduce a dependency that invalidates the published SDK constraint.

The current sqlite3 3.x native-assets implementation provides prebuilt native
SQLite libraries for Android, Linux, and Windows. Under the repository's pinned
Flutter 3.41.9 / Dart 3.11.5 toolchain, the isolated spike currently resolves
sqlite3 3.5.2 (confirmed by CI dependency resolution). Do not add the obsolete
sqlite3_flutter_libs 0.5.x build-script package. The selected drift_flutter
release pulls the no-op 0.6.0+eol compatibility package to prevent the old
0.5.x scripts from being pulled in.

References:
- https://pub.dev/packages/drift
- https://pub.dev/packages/drift_flutter
- https://pub.dev/packages/sqlite3
- https://drift.simonbinder.eu/platforms/vm/

## Background execution and connection model

Android WorkManager runs its callback in a separate Flutter engine. Drift's
`shareAcrossIsolates` option uses IsolateNameServer and only discovers a
database server inside the same Flutter engine; it is not a cross-engine
coordination mechanism.

Therefore:

- The foreground app owns one long-lived repository/database instance.
- The WorkManager callback opens its own Drift connection to the same on-disk
  SQLite database path, then closes it before the task exits.
- Both connections use SQLite transactions, WAL mode, and a per-connection
  busy timeout. SQLite file locking, not a Dart in-memory mutex, arbitrates
  independent connections.
- Do not expect Drift watch streams to notify across independent Flutter
  engines. Reload persisted state when the foreground app resumes.
- Desktop scheduled refreshes should use the app's repository instance rather
  than opening another database unless an actual second engine/process is
  introduced.

The Phase 0 spike tests two independent native connections to one file on
Windows and Linux. Android CI builds a temporary app against the same package
to verify native asset packaging. A device-level WorkManager integration test
is still required before claiming cross-engine runtime behavior is proven.

References:
- https://github.com/fluttercommunity/flutter_workmanager
- https://drift.simonbinder.eu/docs/advanced-features/isolates/

## Data ownership and schema direction

The database is the source of truth for:

- Feed sources and their refresh/notification metadata.
- Articles, content, and user-owned read/bookmark state.
- Reader settings (local-only in the current product protocol).
- Schema and migration metadata.

Keep account session/profile and avatar files outside the first database
migration unless a separate security/ownership decision justifies moving them.
They must nevertheless have explicit failure semantics and participate in a
recoverable restore journal.

Use explicit primary keys and indexes based on actual queries. Preserve all
existing feed IDs and article IDs during migration. The current article ID is
a 31-bit hash derived from source ID plus raw article URL (or title and
publication timestamp when URL is empty); it is not collision-proof. Do not
re-hash IDs or silently merge apparently equivalent URLs. A future canonical
URL uniqueness policy requires explicit duplicate handling.

The complete current JSON field inventory and cloud payload contract are
recorded in [library-data-contract.md](library-data-contract.md).

## Concurrency model

All structured library writes go through one repository/database boundary.

Network requests happen outside database transactions. When a refresh response
arrives, open a short transaction and re-read the current feed and article rows.
Verify that the feed still exists and that its URL/revision still matches the
request. Upsert fetched metadata/content while preserving the latest
user-owned fields (read state, starred, saved-for-later). A deleted or edited
feed makes a stale response a no-op.

Foreground user actions use short transactions against the same rows. SQLite
serializes conflicting writes; merge semantics remain explicit and tested.
Never hold a transaction or write lock while awaiting network I/O.

## Cloud restore transaction

The current cloud protocol transfers feeds and articles as separate collection
payloads and an optional avatar. It does not currently sync ReaderSettings;
those remain local and must not be overwritten during restore.

The target restore flow is:

1. Download all feeds, articles, and optional avatar bytes to staging without
   changing live state.
2. Validate envelope/version, types, duplicate IDs, feed references, limits,
   and cross-collection invariants. Preserve the documented legacy bare-array
   collection format. Distinguish an intentional not-found/empty collection
   from a malformed response.
3. Stage avatar bytes under a new unique filename and verify the image.
4. In one SQLite transaction, replace feeds and articles as a single logical
   library snapshot. Any database failure rolls back both collections.
5. After the database commit, switch profile metadata to the staged avatar (or
   clear it only when the cloud explicitly represents no avatar). Retain the
   previous avatar until the profile update succeeds.
6. Use a small recoverable journal for the database/profile/avatar boundary.
   On startup, finish or roll back an interrupted restore deterministically.
7. Keep a pre-restore backup until a later successful launch confirms the new
   database is readable.

The filesystem/profile boundary is not covered by a SQLite transaction. Do not
claim whole-restore atomicity without the journal and crash-point tests.

## JSON migration

- Detect the existing JSON layout without modifying it.
- Parse and validate all files strictly; malformed records must not be silently
  filtered or replaced with empty defaults.
- Import feeds, articles, and local settings into a new database in one
  transaction.
- Verify counts, IDs, feed references, read/bookmark states, timestamps,
  content fields, and settings values.
- Write a migration-complete marker only after read-back verification.
- Keep original JSON files untouched as a recovery copy for at least one
  successful application release; never delete them during migration.
- Make migration idempotent and test interruption before, during, and after
  the transaction.
- Do not log or export the private-cloud password currently stored in
  ReaderSettings. A secure-credential migration is a separate decision.

## Rollout plan

### Phase 0 — compatibility and data-contract spike

- Record the existing JSON and cloud contract in
  [library-data-contract.md](library-data-contract.md).
- Verify Drift's native runtime and SQLite file behavior on Windows and Linux.
- Build temporary Android, Linux, and Windows apps against the spike package to
  verify native asset/toolchain integration.
- Add full Windows application test coverage; retain the Ubuntu full suite.
- Confirm WorkManager's separate-engine connection strategy and document the
  limitation of shareAcrossIsolates.
- Decide whether raising the production Dart minimum to 3.10 is acceptable.

Exit criteria: package compatibility tests and all native smoke builds pass;
the app SDK compatibility decision is recorded; no production storage code or
user data format has changed.

### Phase 1 — database and repository

- Add a versioned production schema and migration tests.
- Implement repository methods for feeds, articles, settings, and snapshots.
- Add JSON-to-database migration and read-back verification.
- Move controller reads/writes behind repository interfaces.

Exit criteria: existing behavior and data round-trip tests pass; old JSON remains
untouched; full platform suites pass.

### Phase 2 — refresh concurrency

- Route foreground and background writes through the repository.
- Fetch outside transactions; merge inside a transaction against latest rows.
- Add stale-feed, delete-during-refresh, bookmark-during-refresh, and
  read-state-during-refresh tests using independent database connections.
- Verify Android WorkManager with an actual background engine/device test.

Exit criteria: no stale worker result can resurrect a feed or revert user state.

### Phase 3 — cloud restore and recovery

- Validate complete cloud collections before touching live state.
- Commit feeds and articles in one transaction.
- Add the recoverable avatar/profile journal.
- Inject failures at every restore stage and verify the old data remains usable.

Exit criteria: every injected failure leaves either the complete old library or
the complete new library, never a mixture; profile/avatar recovery is
deterministic.

### Phase 4 — remove legacy live writes

- Keep JSON import/export and backup support.
- Remove old per-file live writes only after migration and rollback tests pass.
- Update documentation and release notes with migration and backup behavior.

## Required CI and test matrix

- Ubuntu: application static analysis and complete application test suite.
- Windows: application static analysis and complete application test suite.
- Windows and Linux: native SQLite file, transaction rollback, reopen, and
  independent-connection write tests.
- Android: debug build of an app using the Drift/SQLite native runtime.
- Android device/integration test: WorkManager background engine opens the same
  database file and safely commits while the foreground app may be active.

Required failure/concurrency cases:

- Simultaneous foreground and background writes through independent DB
  connections.
- User bookmarks/read state changed while refresh is in flight.
- Feed edited or deleted while refresh is in flight.
- Cloud restore with missing/malformed collections or broken references.
- Failure during every restore stage, including avatar/profile update.
- Process interruption during first-run JSON migration.
- Reopening after abrupt process termination.
- Repeated migration/restore attempts (idempotence).

## Non-goals

- Rewriting RSS parsing, UI navigation, or unrelated presentation code.
- Changing the cloud wire format without a separate compatibility plan.
- Deleting user JSON files as part of migration.
- Treating a green CI run as proof of crash consistency without fault-injection
  and platform integration tests.

## Superseding PR

This branch is intended to replace the experimental changes in PR #4. PR #4
must remain unmerged until this replacement has a reviewed migration path and
the full platform test matrix passes. Close PR #4 only after the replacement
PR is ready and its scope is clearly linked.
