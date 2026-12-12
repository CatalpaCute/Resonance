# RSS core P1

## Subscriptions

- Import OPML 1.0/1.1/2.0 UTF-8 files up to 5 MiB, with a selectable preview and canonical feed URL deduplication. Imports append subscriptions in a database transaction without fetching feeds or replacing articles. Nested group paths are encoded in the existing folderId field and round-trip on export; there is no new folder-management UI.
- Export on Windows/Linux through native save dialog, on Android through ACTION_CREATE_DOCUMENT, and on uncommitted iOS/Web targets through clipboard fallback. OPML does not contain articles or credentials.
- Discover feeds declared in HTML alternate links (RSS/Atom/RDF) or direct feed URLs; relative links use final page URL and HTML base. Does not guess undocumented paths.
- Manual additions, discovery results, recommended feeds and OPML use the same normalized URL and a second duplicate check inside the insert transaction. Interactive additions fetch immediately. A recommended batch can succeed partially. OPML leaves the first fetch to a manual or scheduled refresh.

## Refresh and persistence

- Run up to six requests per service. Limit each response to 8 MiB and each attempt including redirects to 25 seconds. RSS and HTML payloads of at least 128 KiB use up to two parser isolates per engine.
- Commit each completed subscription independently. Foreground changes are coalesced for 100 ms. Cancelling a manual run keeps completed transactions and lets an active SQLite commit finish. Article flags, feed edits, order and deletions use targeted writes to preserve concurrent refreshes.
- Store the final URL, ETag, Last-Modified, last check, last success, failure count and next retry in SQLite. Send conditions only to the matching final URL. A 304 updates the feed check and revision without replaying articles. A failed transaction rolls back the body and its validators together. Standalone URL previews have a separate eight-entry memory cache.
- Retry transient network and HTTP failures up to twice with jitter. Retry-After delays over 15 seconds release the request slot. Failed subscriptions retry independently after 5 minutes, doubling up to 320 minutes or waiting for a later server deadline. Successful checks reset the failure count. Scheduling reads only feeds and settings.
- Schema v3 migrates v1 and both v2 column layouts. A per-feed revision, URL and automatic attempt token guard against stale responses, including two successful checks in one timestamp tick. HTTP state and revisions stay local.
- Use publisher GUID/Atom ID, then normalized URL, then content fingerprint to derive SHA-256 IDs for newly discovered articles. Store publisher identity in SQLite and retain legacy IDs on unambiguous matches. Keep existing date for undated refreshes. A legacy URL that changed before identity was first learned cannot be automatically matched; avoid destructive guesses.
- Keep refresh disabled by default; offer manual/hourly/three-hour/daily presets in subscription management. Existing explicitly saved intervals stay unchanged. OS background scheduling remains best effort.
- Run existing test matrix plus actual Android app debug build, not just temporary storage smoke apps. Device-level SAF, WorkManager and desktop file-dialog behavior still need manual validation.
