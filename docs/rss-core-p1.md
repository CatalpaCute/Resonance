# RSS core P1

This change intentionally leaves cloud restore and ordinary controller snapshot writes to the separate P0 work.

- Import OPML 1.0/1.1/2.0 UTF-8 files up to 5 MiB, with a selectable preview and canonical feed URL deduplication. Imports append subscriptions in a database transaction without fetching feeds or replacing articles. Nested group paths are encoded in the existing folderId field and round-trip on export; there is no new folder-management UI.
- Export on Windows/Linux through native save dialog, on Android through ACTION_CREATE_DOCUMENT, and on uncommitted iOS/Web targets through clipboard fallback. OPML does not contain articles or credentials.
- Discover feeds declared in HTML alternate links (RSS/Atom/RDF) or direct feed URLs; relative links use final page URL and HTML base. Does not guess undocumented paths.
- Limit each service to six concurrent requests, eight MiB per response and 25 seconds per redirect chain/attempt; retry transient network/HTTP failures up to twice with jitter. Respect Retry-After within a short retry budget; long delays are surfaced as errors. Conditional validators and parsed results are cached in memory for up to eight feeds, not persisted across process restarts. Manual refresh cancellation is scoped and cannot interrupt a SQLite transaction already committing.
- Use publisher GUID/Atom ID, then normalized URL, then content fingerprint to derive SHA-256 IDs for newly discovered articles. Store publisher identity in schema v2 and retain legacy IDs on unambiguous matches. Keep existing date for undated refreshes. A legacy URL that changed before identity was first learned cannot be automatically matched; avoid destructive guesses.
- Keep refresh disabled by default; offer manual/hourly/three-hour/daily presets in subscription management. Existing explicitly saved intervals stay unchanged. OS background scheduling remains best effort.
- Run existing test matrix plus actual Android app debug build, not just temporary storage smoke apps. Device-level SAF, WorkManager and desktop file-dialog behavior still need manual validation.
