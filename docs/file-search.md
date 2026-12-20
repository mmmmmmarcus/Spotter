# File Search

Find files and folders by name from the palette. **Search Files** is a launcher command with a
bindable shortcut, and its results open a dedicated plugin palette screen.

File Search searches **Spotter's own filename index**: a crawl of the scopes below, saved as one
memory-mapped file and kept current from FSEvents. Spotlight is not involved. The index design is
adapted from [Tinycast](https://github.com/abue-ammar/tinycast)'s Search Files, which follows
[fsearch](https://github.com/noahdunnagan/fsearch); see
[`vendor/tinycast-file-search.md`](vendor/tinycast-file-search.md).

## Files

`Spotter/Plugins/FileSearch/`

- `FileSearchTypes.swift` — the result, the crawl policy (roots, exclusions, fingerprint) and the
  query/scoring rules. Foundation-only and pure.
- `FileIndexCrawler.swift` — the `getattrlistbulk` crawl, the reusable live-update lister and
  `MappedBuffer`. Foundation (Darwin) only.
- `FileIndexSnapshot.swift` — the on-disk format: writer and memory-mapped reader. Foundation only.
- `FileIndex.swift` — search and the live overlay. Foundation + Synchronization.
- `FileSystemWatcher.swift` — the FSEvents stream (CoreServices).
- `FileIndexer.swift` — the lifecycle (`@MainActor`): load, build, watch, status.
- `FileSearchSession.swift` — serialization and publication of searches.
- `FileSearchPlugin.swift` / `FileSearchSettingsView.swift` — registration and its Settings pane.

`Tools/file-search-test.swift` compiles the first four files and runs the crawl, the snapshot round
trip and live updates against real temporary directories, plus the policy and ranking.

`AppCore` owns `fileIndexer` and the `fileSearch` session built on its index. The plugin's `onStart`
starts the indexer; nothing else wires it.

## Invariants

- **The index is device-local.** It lives at
  `Application Support/<bundle id>/FileIndex/index.bin`, is never in a backup or Settings Sync
  snapshot, and nothing in this feature opens a network connection.
- **Filenames only.** The crawl reads directory listings (name, type, flags). File contents are
  never opened.
- **The exclusions are structural** and live in one place, `FileSearchPolicy.admit`, which the
  crawl, a live diff and the walk of a new folder all call, so they always agree.
- **A crawl never downloads.** Every listing runs with `IOPOL_MATERIALIZE_DATALESS_FILES_OFF` on its
  own thread, so dataless iCloud and File Provider items are listed as they are.
- **A live update is idempotent.** Every FSEvents event relists one folder and diffs it, so a
  replay, a duplicate or an event that races a rebuild changes nothing twice.
- **A superseded query never publishes.** The session runs one search at a time, keeps only the
  newest pending request, and checks its revision before publishing.

## What is indexed

The roots are home, `~/Library/CloudStorage` and iCloud Drive
(`~/Library/Mobile Documents/com~apple~CloudDocs`), resolved with `realpath` because FSEvents
reports real paths; a root that does not exist is skipped. Under them:

- Names starting with `.` and entries carrying `UF_HIDDEN` are never indexed.
- `~/Library` itself is never entered — the two cloud roots are named individually because they
  are user documents that only happen to live there.
- `.app` bundles are skipped entirely (apps are the launcher's), so their interiors never are crawled.
- A package from `FileSearchPolicy.packageExtensions` (`.rtfd`, `.xcodeproj`, `.photoslibrary`, a
  `.framework`, …) is indexed as **one file** and never entered, so it opens rather than browses.
- `node_modules`, `DerivedData`, `build`, `dist`, `target` and `Pods` are skipped with everything
  in them (case-insensitive, whole names only — `rebuild` stays).
- Mount points are never entered, which keeps other volumes and firmlinked duplicates out.

Changing any of those rules means bumping `FileSearchPolicy.rulesVersion`: the fingerprint changes,
and an index built under the old rules is rebuilt on the next launch while the old one keeps
answering.

## Building the index

Nothing is crawled at launch on a Mac that has never searched files. `FileIndexer.start()` (from
`onStart`) maps a saved snapshot if there is one and resumes FSEvents from its event id; with none
on disk the status is **idle** until the File Search screen first opens and calls `ensureIndex()`.
That ordering is deliberate: the first crawl lists Desktop, Documents and Downloads, and macOS asks
before an app without Full Disk Access reads those, so the prompts should follow something the user
did rather than appear at login.

The crawl runs **in process**, on a utility dispatch queue with up to four workers sharing one folder
stack behind an `NSCondition` (`getattrlistbulk` blocks, so it stays off the cooperative pool).
Tinycast crawls in a helper process because on macOS 27 malloc keeps freed small blocks dirty, so a
crawl's peak would stay in the app's footprint. Spotter answers that inside the process instead:
every growing structure of a crawl — each worker's entries and names, the pending-folder stack and
its paths, every column of the layout and the name-interning table — is a `MappedBuffer`, an
anonymous mapping that is unmapped when freed. Only per-folder transients touch malloc. Measured
residue after a build is a few MB (see Benchmarks), so a helper target, its signing and the
install/release plumbing buy nothing here. A rebuild cancels the previous build's workers; each
write uses its own uniquely named partial file, renamed into place.

The FSEvents id is read before the crawl starts and stored in the index, so the first replay covers
everything that changed while it ran.

## Snapshot format

`FileIndexSnapshot` writes **block order**: the roots first, then each folder's children as one run
sorted by name bytes, blocks depth first. A lookup is a binary search per path component, and a
folder's whole subtree is the single range `childStart..<subtreeEnd`. Because the cloud roots sit
beneath home's excluded `Library`, a lookup that misses under one root falls through to the next.

A 96-byte header (magic `SPFIDX01`, version, counts, FSEvents id, rule fingerprint, build time) is
followed by 8-byte-aligned sections:

| Section | Per | Bytes |
| --- | --- | --- |
| name id | entry | 4 |
| directory bitset, rank per 64 | 64 entries | 8 + 4 |
| child start, child count, subtree end | folder | 4 + 4 + 4 |
| block start, block owner | non-empty folder | 4 + 4 |
| name end offset, 64-bit character mask | distinct name | 4 + 8 |
| name bytes | distinct name | its length |

- **Interned names.** Each distinct name is stored once with its character mask; shared names
  (`index.js`, `README.md`) cost 4 bytes per extra entry.
- **Folder-only fields** come from the bitset's rank, so files carry only their name id.
- **No parent column.** A parent is the owner of the block holding the entry, found by binary search
  over block starts — needed only for the ~200 paths a search shows.

The header bounds every count before the layout is computed, the file size must match the computed
layout exactly, and the file is mapped read-only: clean file-backed pages, which never count toward
Spotter's footprint. There is no modification-date or prior column — Spotter has no Recent list and
every root has the same weight.

## Searching

`FileSearchQuery.prepare` splits the query on whitespace and `/` (dropping a leading `~/`), folds
each term (lowercase, no diacritics) and ORs their character masks. `FileIndex.search` runs two
passes split across the cores with `concurrentPerform`: the first scores every **distinct name**
once, skipping a name whose mask lacks a query character and requiring every term as a substring;
the second walks the entries and keeps those whose name matched. Each chunk keeps its best 200, and
only the overall best 200 have their paths built. The live overlay is scored the same way.

One score orders the results: exact name +4000, name starts with the first term +2000, first term
at a word or camel-case boundary +1000, terms typed in order +1500, first term ending a word +500,
minus 4 per name byte. Ties go to the shorter path, then the path.

A query of two to eight terms that leaves room under 200 also matches **through folders**:
`spotter main` finds `~/dev/spotter/Sources/App/main.swift`. An entry qualifies when its name holds
at least one term and the folders between its root and itself start a word with every other term.
These hits list after every name hit, so they never reorder one.

There is no debounce: a search costs a few milliseconds, and the session's single worker already
coalesces typing onto the newest query. Previous rows stay visible while the next search runs.

## Live updates

`FileSystemWatcher` streams folder-level FSEvents for the snapshot's roots from its event id on a
utility queue, with a one-second latency and `NoDefer`, and excludes the churning parts of
`~/Library` (`FileSearchPolicy.quietLibraryFolders`, the eight FSEvents allows) so their writes never
wake the index. For each event `FileIndex.apply(folder:)` acts only if the path is an indexed
folder; anything else is in an excluded subtree, or a new folder its parent's event will find. The
folder is relisted through one reused `FileIndexCrawler.Lister` and merged against its block: both
sides are sorted by name bytes, so an unchanged row costs a `memcmp` and allocates nothing. A
removed entry is marked dead (a folder's whole subtree at once), a new one joins the overlay (a new
folder is walked whole), and a type change does both.

`MustScanSubDirs` rescans a folder recursively; when it lands at or above a cloud root that root is
rescanned, and at or above home it is a rebuild, as are `RootChanged`, wrapped event ids and more
than 100,000 changes since the snapshot. When the item count changes, Settings' count redraws at
most once a second. A relaunch replays from the snapshot's own event id, so changes made while
Spotter was not running land without a recrawl. A newly installed cloud provider joins at the next
**Rebuild Index**.

## Permissions and privacy

File Search is deliberately **not** consent-gated. It builds and persists a device-local filename
index of the scopes above, kept current with FSEvents, never synced and never sent anywhere. Its
structural exclusions are what keep it from becoming a crawl of everything the user owns.

It requests no TCC grant of its own and has no entitlement. Listing Desktop, Documents, Downloads,
iCloud Drive or a File Provider folder is subject to macOS's own folder-access prompts unless Spotter
already holds Full Disk Access — that prompt is the system's gate, as Automation is for File Info. A
folder the user declines is simply unreadable: the crawl skips it (only a crawl where no root can be
listed fails), and it joins after access is allowed in Privacy & Security and the index is rebuilt.

## Settings

Settings ▸ File Search shows the index's status — items indexed and when it was built, the running
count while indexing, or that it builds on first search — with **Build Index** / **Rebuild Index**,
followed by the *What Is Searched* card: the privacy boundary stated as what is indexed, what never
is, that only filenames are read and the index stays on this Mac, and how folder access works.

## Actions

↵ opens the item, ⌘↵ reveals it in Finder, and the ⌘K menu adds **Copy Path**. ⌘↵ reaches the screen
through `PluginPaletteScreenRegistration.performSecondaryAction`, which exists for exactly this shape
— a screen whose rows have one obvious secondary. Screens without one leave ⌘↵ inert rather than
aliasing it onto the primary.

While the first build runs and no index exists the screen shows the running count; if no root could
be listed it says so.

## The launcher's Search Files row

The launcher appends a **Search Files** fallback row to every non-empty query
(`Core/LauncherFallback.swift`). That row opens this screen with the query
already typed.

## Benchmarks

Measured 2026-12-20 on an Apple Silicon Mac running macOS 27.3, release build of the four pure files,
four workers:

| Scope | Entries | Distinct names | Crawl + write | Snapshot | Footprint peak → after |
| --- | --- | --- | --- | --- | --- |
| a real home (default roots) | 128,514 | 69,911 | 0.8 s | 3.4 MB | 12 MB → 3.6 MB |
| `/` as a synthetic home (stress) | 976,847 | 362,318 | 9.8 s | 21.4 MB | 73 MB → 5.3 MB |

Process footprint before the build was 1.5 MB. Queries over the million-entry index took 2–4 ms
(single letters ~4 ms, two-term through-folder queries 2–3 ms, a miss 0.14 ms); over the home index
0.1–3.2 ms.
