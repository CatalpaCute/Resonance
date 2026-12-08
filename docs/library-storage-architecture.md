# Library storage architecture proposal

Status: proposed; implementation must follow the acceptance gates below.

## Context

Resonance currently stores feeds, articles, reader settings, user session, profiles, and avatars as separate JSON files under the application documents directory. JsonStore writes each file independently. That representation has no transaction spanning feeds and articles, no durable cross-isolate transaction boundary, and no safe way to commit a cloud restore as one logical operation. A background refresh can read a stale snapshot, perform network I/O, and later write that snapshot over newer foreground read/bookmark changes.

The current CI result is useful but not sufficient: the Windows job runs only test/json_store_user_test.dart, while Ubuntu runs the full suite. The storage design must be validated on every shipped platform, not inferred from one green job.

## Decision direction

Adopt SQLite as the authoritative store for structured library data rather than extending a custom multi-file JSON transaction/locking system.

Use a maintained Flutter/Dart SQLite integration only after a compatibility spike confirms support for Android, Windows, and Linux at the repository's minimum Dart/Flutter versions. Prefer a typed, migration-aware layer (Drift is the leading candidate) if its native runtime and background-isolate model work on all three release targets. Do not add a database dependency until that spike has a passing CI matrix.

Keep JSON as an import/export and compatibility format, not as the live concurrent database. Preserve existing JSON files as a recovery backup until migration has been verified and a later release explicitly retires them.

## Data ownership and schema

The database is the single source of truth for feed sources and refresh/notification metadata; articles and content; per-article read, starred, and saved-for-later state; reader settings participating in library operations; and schema/migration metadata.

Use explicit primary keys and uniqueness constraints. Feed IDs remain stable. Article identity must be reviewed before migration: prefer a canonical source ID plus normalized article URL (or a stable existing ID where compatibility requires it). Do not silently collapse records whose identity is ambiguous. Index article source, publication date, read state, and bookmark state according to observed queries. Avoid storing derived UI caches as authoritative data.

User profile/session and avatar lifecycle can remain separate initially, but must have explicit ownership and failure semantics. Stage avatar bytes before changing profile metadata; do not delete the previous avatar until the new profile/database state is committed.

## Concurrency model

All database writes go through one repository/database boundary. Background workers must open a supported database connection to the same database and use database transactions; they must not maintain their own JSON snapshots.

Network requests happen outside transactions. When a refresh response arrives, open a short transaction, re-read the current feed and article rows, verify the feed still exists and its URL/version still matches the request, then upsert fetched content while preserving the latest user-owned fields (read state, starred, saved-for-later). A deleted or edited feed makes the stale response a no-op.

Foreground user actions use short transactions against the same rows. SQLite serializes conflicting writes; the merge policy remains explicit and tested. Do not hold a database transaction or write lock while awaiting network I/O.

## Cloud restore transaction

1. Download all cloud payloads to staging memory/files without changing live data.
2. Validate schema/version, types, duplicate IDs, feed references, limits, and all cross-collection invariants. A missing collection is an error, not an empty library.
3. Stage avatar/file assets under new unique names and verify their contents.
4. In one database transaction, replace feeds, articles, and settings as a single logical snapshot. Any failure rolls the transaction back.
5. Only after the database transaction commits, atomically switch profile metadata to the staged asset. Retain the old asset until the metadata update succeeds; clean abandoned staged assets on startup.
6. Keep a pre-restore export/backup until a later successful launch confirms the restored database is readable. A failed restore must leave the previous database and profile usable.

If the selected SQLite integration cannot make the asset/profile portion transactional, implement an explicit recoverable journal/state machine for that boundary and test crash points. Do not claim cross-file atomicity.

## JSON migration

- Detect the existing JSON layout without modifying it.
- Parse and validate all files strictly; malformed records must not be silently filtered or replaced with empty defaults.
- Import into a new database in one transaction.
- Verify counts, IDs, feed references, read/bookmark states, and settings.
- Write a migration-complete marker only after verification.
- Keep original JSON files untouched as a recovery copy for at least one successful application release; never delete them during the migration run.
- Make migration idempotent and test interruption before, during, and after the transaction.

## Rollout plan

### Phase 0 — compatibility and data-contract spike

- Confirm SQLite package/platform support for Android, Windows, and Linux.
- Confirm background worker/isolate connection strategy on each platform.
- Capture current JSON fixtures and document every serialized field.
- Define stable article identity and restore conflict semantics.
- Add Windows full-suite CI; retain the Ubuntu full suite.

Exit criteria: package/toolchain compatibility proven by a minimal open/create/transaction/reopen test on all release platforms. No production storage code changed in this phase.

### Phase 1 — database and repository

- Add versioned schema and migrations.
- Implement repository methods for feeds, articles, settings, and snapshots.
- Add JSON-to-database migration and read-back verification.
- Move controller reads/writes behind repository interfaces.

Exit criteria: existing behavior and data round-trip tests pass; old JSON remains untouched; all platform suites pass.

### Phase 2 — refresh concurrency

- Route foreground and background writes through the repository.
- Fetch outside transactions; merge inside a transaction against latest rows.
- Add stale-feed, delete-during-refresh, bookmark-during-refresh, and read-state-during-refresh tests using independent database connections.

Exit criteria: no stale worker result can resurrect a feed or revert user state.

### Phase 3 — cloud restore and recovery

- Validate complete cloud snapshots before touching live state.
- Commit library tables in one transaction.
- Add recoverable asset/profile journal.
- Inject failures at every stage and verify old data remains usable.

Exit criteria: every injected failure leaves either the complete old snapshot or the complete new snapshot, never a mixture.

### Phase 4 — remove legacy live writes

- Keep JSON import/export and backup support.
- Remove old per-file live writes only after migration and rollback tests pass.
- Update docs and release notes with migration and backup behavior.

## Required CI and test matrix

For Ubuntu and Windows, run flutter analyze --fatal-infos and the complete flutter test suite. Add Android build/test coverage where practical. Linux and Windows database smoke tests must exercise the actual native SQLite runtime, not only mocked repositories.

Required failure/concurrency cases:

- simultaneous foreground and background writes through independent DB connections;
- user bookmarks/read state changed while refresh is in flight;
- feed edited or deleted while refresh is in flight;
- cloud restore with missing/malformed collections or broken references;
- failure during every restore stage, including avatar/profile update;
- process interruption during first-run JSON migration;
- reopening after abrupt process termination;
- repeated migration/restore attempts (idempotence).

## Non-goals for this refactor

- Rewriting RSS parsing, UI navigation, or unrelated presentation code.
- Changing the cloud wire format without a separate compatibility plan.
- Deleting user JSON files as part of migration.
- Treating a green CI run as proof of crash consistency without fault-injection and platform integration tests.

## Superseding PR

This architecture branch is intended to replace the experimental changes in PR #4. PR #4 must remain unmerged until this branch has a reviewed migration path and the full platform test matrix passes. Close PR #4 only after the replacement PR is opened and its scope is clearly linked.
