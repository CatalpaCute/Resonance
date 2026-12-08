# Existing library data contract

This document records the current persisted and cloud-facing shapes before
introducing a database. It is a migration input, not a proposal to preserve the
JSON file layout forever.

## Local files

The current application documents directory contains:

| Path | Shape | Owner |
|---|---|---|
| `rsstool/feeds.json` | JSON array of `FeedSource` | Library |
| `rsstool/articles.json` | JSON array of `Article` | Library |
| `rsstool/reader_settings.json` | JSON object of `ReaderSettings` | Local preferences |
| `rsstool/current_user.json` | `CurrentUserSession` object | Account session |
| `rsstool/users/<identityCode>/profile.json` | `UserProfile` object | Account profile |
| `rsstool/users/<identityCode>/avatar.jpg` | JPEG bytes, optional | Account avatar |

The storage root is created below `getApplicationDocumentsDirectory()`.
Missing local library files currently load as empty collections/default
settings. The migration must distinguish a genuinely absent first-run file
from a malformed or partially written existing file; malformed data must not
silently become an empty library.

## FeedSource fields

`feeds.json` stores an array with these fields:

- `id` — stable application feed identifier.
- `title`, `url` — display title and feed URL.
- `siteUrl`, `iconUrl`, `folderId` — optional metadata/organization.
- `enabled`, `autoRefreshEnabled`, `notificationEnabled` — behavior flags.
- `autoRefreshIntervalMinutes` — normalized refresh interval.
- `lastAutoRefreshAttemptAt`, `lastFetchedAt` — nullable timestamps.

## Article fields

`articles.json` stores an array with these fields:

- `id`, `sourceId` — article identifier and owning feed identifier.
- `title`, `author`, `publishedAt` — article metadata.
- `summary`, `summaryHtml`, `content`, `contentHtml` — nullable text/HTML.
- `url` — article URL.
- `readState` — enum name (`unread` or `read`).
- `starred`, `savedForLater` — user-owned state.

The current RSS ID generator uses the feed ID plus a 31-bit FNV-1a-style hash.
For non-empty URLs, the hash input is the raw string
`<sourceId>::<article.url>`; otherwise it uses
`<sourceId>::<title>::<publishedAt ISO timestamp>`. The stored URL is not
canonicalized before hashing. This is not a collision-proof primary key.

Migration must preserve every existing article ID and user state. Do not
recompute IDs or merge rows merely because normalized URLs appear equivalent.
A future unique key on `(source_id, canonical_url)` needs an explicit URL
normalization and duplicate-resolution policy. Empty-URL articles need a
separate deterministic fallback and collision handling.

## ReaderSettings fields

`reader_settings.json` currently serializes:

- Navigation/layout: `startupHomeMode`, `mobileSidebarMode`,
  `mobileWorkspaceMode`, `desktopWorkspaceMode`,
  `desktopContentSurfaceMode`, `desktopSidebarCollapsed`.
- Appearance: `themeId`, `appearanceMode`, `blurEffectsEnabled`,
  `appLanguageMode`.
- Reading: `articleListDensity`, `articleContentMode`, `readerFontSize`,
  `readerLineHeight`, `readerContentWidth`.
- Refresh/notifications: `autoRefreshMode`,
  `globalAutoRefreshIntervalMinutes`, `subscriptionNotificationMode`,
  `sourceFilterHintDismissed`.
- Cloud configuration: `cloudServiceEnabled`, `cloudAutoSyncEnabled`,
  `privateCloudEnabled`, `advancedCloudModeEnabled`,
  `cloudIdentityMode`, `cloudContentMode`, `privateCloudProtocol`,
  `privateCloudBaseUrl`, `privateCloudUsername`,
  `privateCloudPassword`, `privateCloudBasePath`,
  `privateCloudUserEndpoint`, `privateCloudContentEndpoint`.

The private-cloud password is currently persisted in this JSON object. The
database migration must not log it, expose it in diagnostics, or accidentally
include it in library exports. A separate secure-credential migration is a
security decision and must not be silently bundled into the storage rewrite.

The reader-settings decoder supports a legacy `autoRefreshEnabled` key when
`autoRefreshMode` is absent. Preserve this compatibility behavior during
migration.

## Account data

`current_user.json` contains only nullable `identityCode`.

`profile.json` contains:

- `identityCode`, `displayName`, nullable `avatarPath`.
- `createdAt`, `updatedAt`, nullable `lastCloudSyncAt`.
- `lastCloudSyncStatus`, nullable `lastCloudSyncMessage`.
- `pendingCloudCreate`, `pendingCloudProfileSync`,
  `pendingCloudAvatarSync`.

The avatar is currently stored as a fixed `avatar.jpg` path inside the
identity-specific directory. The restore journal must stage a new avatar
without overwriting the old one before the database/profile commit succeeds.

## Current cloud payloads

Feeds and articles are transferred as separate collections. The accepted
collection envelope is:

```json
{
  "identityCode": "<identity>",
  "updatedAt": "<ISO-8601 timestamp>",
  "feeds": []
}
```

The articles envelope uses the `articles` key instead. Both official-cloud and
private WebDAV adapters also accept a bare JSON array and wrap it in the
envelope. A not-found collection currently becomes an empty collection.

The current cloud restore does **not** download or upload
`ReaderSettings`; those settings are local-only today. Do not overwrite local
reader settings during restore or claim that cloud restore includes them unless
a separately versioned cloud protocol is designed and shipped.

The current controller decoder is permissive: a missing/wrong collection key
returns an empty list and non-object array members are filtered out. The new
restore validator must be strict about malformed data while retaining the
documented legacy bare-array format and the service's intentional not-found
semantics.

A missing avatar is currently interpreted as an instruction to clear the local
avatar. A network/decoding error must remain an error and must not be confused
with an intentional avatar absence.

## Snapshot model

`SyncSnapshot` defines an object containing `exportedAt`,
`feedSources`, `articleStates`, and `readerSettings`, but repository search
shows no current call sites. Treat it as an unused model, not as an active
persisted or cloud wire format.

## Database migration invariants

- Preserve all feed IDs, article IDs, article read/bookmark state, timestamps,
  content fields, settings values, session identity, and profile metadata.
- Verify every article's `sourceId` resolves to a feed unless an explicitly
  documented legacy orphan policy is applied.
- Detect duplicate IDs and malformed records; never silently drop them.
- Keep the original JSON files untouched until migration and read-back
  verification have succeeded and a later release has validated rollback.
- Do not import account secrets into logs, crash reports, test snapshots, or
  generic library exports.
