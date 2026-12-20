# Tinycast file index attribution

File Search's filename index in `Spotter/Plugins/FileSearch/` — `FileIndexCrawler.swift`,
`FileIndexSnapshot.swift`, `FileIndex.swift`, `FileSystemWatcher.swift`, `FileIndexer.swift`, and the
query and scoring rules in `FileSearchTypes.swift` — is adapted from
[Tinycast](https://github.com/abue-ammar/tinycast)'s Search Files, commit
`b20ff2ff98c18878b71ae79a9fd74c86276fb3b2` (2026-12-19): `Sources/FileIndexing/`,
`Tinycast/Features/FileSearch/Service/` and the design in `docs/features/file-search.md`.

Copyright remains with Tinycast's contributors. These sources are distributed under GNU AGPL v3, the
same license as Spotter; the upstream license is included as
[`Tinycast-LICENSE.txt`](Tinycast-LICENSE.txt).

Tinycast's index in turn follows the design of **fsearch** by Noah Dunnagan,
<https://github.com/noahdunnagan/fsearch>, MIT licensed: the `getattrlistbulk` crawl, the
block-ordered index with interned names, folder-only fields and parents taken from block starts, and
live updates from FSEvents as a dead-entry bitset plus an overlay. Its notice is reproduced in
[`THIRD_PARTY_NOTICES.md`](../../THIRD_PARTY_NOTICES.md).

## Spotter changes

- **In-process crawl, no helper.** Tinycast runs the crawl in `FileIndexHelper` so its malloc peak
  leaves with the process. Spotter keeps every growing crawl and layout structure (worker arenas, the
  pending-folder stack and its paths, every snapshot column, the name-interning table) in
  `MappedBuffer`, anonymous mappings that are unmapped when freed, and replaces Tinycast's
  per-name `[[UInt8]: UInt32]` interning dictionary with an open-addressing table over the name
  bytes. That removes the helper target, its signing and its install plumbing.
- **Spotter's scopes and exclusions.** Fixed roots (home, `~/Library/CloudStorage`, iCloud Drive)
  instead of configurable scopes; hidden names and `UF_HIDDEN` entries, `~/Library`, `.app` bundles
  and Spotter's build-output names are excluded structurally rather than through an ignore-pattern
  list; packages are indexed as single files. FSEvents exclusion paths keep `~/Library`'s churn out
  of the stream. A lookup falls through nested roots.
- **Smaller snapshot.** No modification-date or prior columns (Spotter has no Recent list and every
  root ranks the same), so a file entry is a 4-byte name id; Spotter's own magic and version.
- **Not ported:** Full Disk Access gating (macOS's folder prompts are the gate, and the first crawl
  waits for the first search), the type filter, Recent, previews, typed-path lookups, favorites and
  launcher file rows. Spotter's existing palette screen, actions and Settings shell are kept.
- **Lifecycle.** `AppCore` owns `FileIndexer`; the plugin is always on, so there is no disable path
  that deletes the index.
