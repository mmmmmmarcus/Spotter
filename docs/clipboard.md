# Clipboard history

## Local semantic search

Settings → Clipboard → Semantic Search adds **Search Clipboard by Meaning**, off by default.
Enabling it asks permission for a one-time 865 MB EmbeddingGemma 2 download from Hugging Face.
The request contains model identifiers only; clipboard content, vectors and queries never leave the Mac.
Download progress reflects received bytes, and both pinned GGUF files must pass size and SHA-256 checks.
If downloading fails, Retry or **Import Model…** can install the same verified files from a chosen folder.
The folder must contain `embeddinggemma-2-Q8_0.gguf` and `mmproj-embeddinggemma-2-Q8_0.gguf`.

Search normally in the full Clipboard History Palette. Existing literal/OCR matches appear immediately;
after 350 ms of silence, semantic matches are appended under **Related Results**, with existing pin and
type-filter behavior preserved. Late results preserve the selected entry by identity. Quick Clipboard
History remains the fast grid without an additional search field. This first version indexes text and
images among the newest 10,000 retained entries; it does not open file-reference contents or scan folders.
Text is split into overlapping 1,200-character passages across the capture limit of 32,000 characters.
Matching uses the best passage per entry, a cosine floor and a bounded distance from the best result.

`AppCore` owns `ClipboardSemanticSearch`. Its actor-owned `ClipboardSemanticIndex` persists vectors and
content fingerprints under `Application Support/<bundle-id>/ClipboardSemanticSearch/Index`, without a
second plaintext copy. Embeddings carry a model/runtime/schema identity; incompatible or changed entries
are reindexed. New captures, imports, sync replacements, retention pruning, individual deletion and
Clear History reconcile the index. Deleted rows are also checked against SQLite before results appear.
Clear History cancels active indexing and deletes vectors while retaining the reusable model weights.
Turning semantic search off cancels downloads/workers/searches and removes both weights and vectors.
Consent and derived files are device-local and excluded from backup/sync.

The bundled, signed `Contents/Helpers/spotter-embed` is built from pinned MIT-licensed DigUp and llama.cpp
sources. Each bounded batch is a separate process, with no daemon, shell interpolation or runtime code
download. Queries use the text encoder; indexing uses the full local model for text/image consistency.
Cancellation kills the current helper; each batch has a 120-second deadline and a 2 MB output bound.
Apple silicon is required for this initial implementation. Existing clipboard search is unaffected by
a missing model, denied consent or a failed semantic request. Diagnostics contain errors, never content.

The standalone semantic harness covers ranking, Unicode passages, cache invalidation, exact-match
merging, filters, pins, checksums, worker validation and cancellation. Optional real-model coverage tests
English/Chinese text and image retrieval plus manager consent, clear/repopulate and disable cleanup.

Clipboard is a self-contained native plugin under `Spotter/Plugins/Clipboard/`. The directory owns
`ClipboardPlugin`, `ClipboardManager`, `ClipboardStore`, the palette view, Quick Clipboard History and its Settings view;
`AppCore` remains the sole owner of the long-lived manager and store instances.

Screenshot writes its captured TIFF directly to the system pasteboard with the same private
`internalType` marker used by Spotter paste actions. It is therefore available to every app without
being re-captured as a duplicate Clipboard-history entry.

## Poll-based capture

`ClipboardManager` runs a 0.5s `Timer` watching `NSPasteboard.general.changeCount`. To avoid
re-capturing Spotter's own writes, every write stamps a private `internalType` marker on the
pasteboard and the poller skips anything carrying it.

`ClipboardCapture` snapshots the advertised representations before any background work. A single
copied local image file takes priority over its preview. Other local file URLs (including folders and multi-file selections) become one `files` entry before any icon preview or accompanying filename text is considered. Standard file-URL items and legacy Finder filename lists are supported. Otherwise valid PNG, TIFF or other ImageIO image data takes priority over accompanying text. Image decoding and PNG conversion run off-main.
A copied image file Spotter cannot read — Desktop, Documents and Downloads without their privacy grant, Universal Clipboard's
protected `group.com.apple.coreservices.useractivityd` container, or a grant macOS dropped — stays a `files` entry instead of
silently becoming a preview-less row: the largest decodable pasteboard image (Finder's icon preview) is downsampled to
`ClipboardCapture.filePreviewMaxPixel` and stored as that entry's owned preview. Paste still restores the file reference.
Only when no usable image exists does capture fall back to text or a URL string. Copying an image URL
alone stays a link and never fetches it. Mixed representations produce one history item, not both an
image and its filename. Secret/internal markers and excluded source apps still skip the entire copy.
The history stores text, images and file references; old entries cannot recover discarded file URLs or image pixels. Previously missed files must be copied again after updating.

Its plugin lifecycle starts this timer once, from `onStart`, with the current pasteboard change
count so contents present before launch are not re-captured.

## Store

`Spotter/Plugins/Clipboard/ClipboardStore.swift` is SQLite-backed: rows plus a trigram FTS5 index in
`clipboard.sqlite3`, with image blobs as loose PNG files, all under
`~/Library/Caches/<bundle-id>/`. The newest 1000 rows are mirrored in the `@Published items` window;
FTS search reaches older rows.

A database that won't open is deleted and recreated (worst case the store degrades to session-only
in-memory history).

File selections persist an ordered JSON URL list in `items.file_urls`, added in place for existing databases. Their paths feed the existing FTS index, but `ClipboardItem.text` stays nil so a local text editor never receives a filename disguised as the original payload. Files are referenced, not read or duplicated; retention, deletion and Clear History never remove the originals. A captured preview lives in `items.image_path` as an owned blob in the same `images` directory, so every thumbnail Spotter draws is read from its own cache and needs no privacy grant; it is deleted with the row, stays device-local like the reference, and survives the original's removal. Standard file URLs are restored on paste, with an internal marker on every item. Missing originals refuse the whole paste before clearing the pasteboard. Both history surfaces show filenames and file/folder symbols; the full preview lists paths and reports unavailable originals.

Image capture (TIFF→PNG re-encode + blob write) runs off the main actor via detached tasks; row
inserts, search, and pruning stay on the main actor.

Trusted v3 backups and automatic sync include the complete text/image history and pin stamps. Image
bytes are embedded in the JSON and written into the destination Mac's own cache, so machine-local
absolute paths never cross devices. A synced deletion replaces the destination history rather than
merging old rows back in. File references are device-local and excluded from portable backup/sync; applying a snapshot preserves existing local file entries.

Sync reads reuse image bytes in an off-main cache capped at 32 MiB, validating each cached file's
inode, modification date and size. Removed or changed files invalidate their cached bytes; oversized
images are read but not retained. Spotter-owned regular files with one link use safe file mapping,
so cached bytes can be reclaimed from the backing file instead of occupying a duplicate dirty heap
allocation. External paths, symlinks and hard links keep owned copies because another writer could
truncate them in place. Existing snapshots remain valid across Spotter's atomic replacements and
unlink operations. Applying an unchanged snapshot performs no SQLite or image writes.
New text normally inserts only the changed rows; a remote recency reorder may rebuild rowids, but
unchanged images retain their original path and inode (including screenshot names). Changed image
bytes are staged separately before the rows are updated, and only unreferenced owned blobs are
removed afterwards. Captures, pin changes and deletions made locally during asynchronous sync win
over that incoming snapshot. The wire format and retention rules are unchanged.

## Type filter

The trailing edge of the clipboard search bar carries a Liquid Glass dropdown showing the current
type's symbol and title. Its native menu offers **All Types, Text Only, Images Only, Files Only,
Screenshots Only, Links Only, Emails Only, Numbers Only**, with a checkmark on the active type.
Choosing a type preserves the query, restores search-field focus, resets selection to the first
result and scrolls to the top. **⌘P** cycles forward and **⇧⌘P** cycles backward without opening the
menu. The control stays out of keyboard focus traversal and exposes the active type to VoiceOver.

Text rows use `textformat.alt`, links use `link`, numbers use `number.sign`, and email addresses
keep their distinct `at` symbol. Images retain their thumbnails. Numbers must occupy the entire
trimmed entry: signed integers, decimals, correctly grouped thousands, scientific notation and
percentages are accepted. Mixed strings such as `50080C`, expressions and version strings remain
text. The detail pane uses the same classification for its Type label instead of calling every textual payload Text. Persisted kinds are text/image/files.

**Screenshots are derived too, off the file name.** Spotter names its own captures
`<App>_SpotterScreenshot_<yyMMddHHmm>.png`, and `ClipboardItem.isScreenshot` looks for that marker in
the file's name — so the filter costs no column, no migration and no backfill, exactly like the text
kinds below. Unlike them it is deliberately *not* exclusive: a capture is an image, so Images Only
keeps it and Screenshots Only is the narrower slice. An image capture reaches history at all because
`AppCore` inserts it directly after a successful capture; the pasteboard copy keeps its internal
marker, which is what stops the poller from recording a second, differently-named copy of the same
pixels. A capture from an app the user excluded from history is excluded here too.

**Links, emails and numbers are derived, never stored.** `ClipboardItem.Kind` separates `text`, `image` and `files`, while `ClipboardFilter` reads `ClipboardItem.textForm`
(`plain`/`link`/`email`/`number`) off the text on demand. No column, no migration, no backfill: improving the
classifier stays a code change. Because the whole list reclassifies on every render, the classifier is
guarded cheapest-first — over 2048 UTF-8 bytes is prose by definition (`utf8.count` is O(1), `count`
walks graphemes), then whitespace, a complete numeric token, then a `scheme://` / `mailto:` prefix, an address shape, and last a
bare domain. That last step is the only judgement call, since `report.pdf` and `index.html` are
domain-shaped too: a bare domain must be lower case (which is what keeps `Safari.app` out) and end in
one of a compact set of TLDs people actually copy. It is a heuristic whose worst case files a row
under the wrong type.

**The filter joins the search memo's key.** Keying on the query alone would serve stale rows, because
the filter changes without the query moving. Filtering happens *after* the pinned/rest split, so a
matching pin still leads its block in pin order. The FTS `LIMIT 200` still applies *before* the
filter, so a narrow filter over a broad query can show fewer rows than the history holds — pre-existing
in shape, but the filter makes it reachable.

The filter resets to All Types on every summon and on any mode change, chosen over stickiness so a
forgotten filter can never silently hide history. The empty state names the active filter, so one
hiding every entry no longer reads as "Clipboard history is empty".

## Pinned entries

A row's ⌘K Actions menu carries **Pin Entry / Unpin Entry** (⌘.), persisted as a `pinned_at` column
on `items` (added to existing databases by an `ALTER TABLE` migration, alongside `source_app`'s) —
a stamp rather than a flag, because the Pinned section is ordered by *when you pinned*, not by
recency.

Pins change four things:

- **Order.** `search` returns pinned rows first — for the empty query and for FTS hits alike — under
  one "Pinned" section above the date buckets, in pin order with the oldest pin at the top, so a new
  pin joins the end of the section instead of displacing the ones already there. `items` itself stays
  in pure recency order; the display split is memoized next to the search memo and invalidated with
  it. Pinned rows are matched **in memory**
  rather than taken from the FTS result, since the statement's `LIMIT` could otherwise drop one out
  of a busy query's matches — which holds because every pinned row is resident in `items`, however
  old (`load` fetches them all, and neither the window trim nor pruning drops one).
- **Unpinning re-recencies.** An unpinned row rejoins the history as its *newest* entry (Raycast does
  the same) rather than dropping back into the date bucket it came from, which would scroll the list
  out from under the selection. It's the same delete + re-insert `promote` uses.
- **Retention.** Pruning skips pinned rows (`AND pinned_at IS NULL`), so a pin outlives the retention
  window. "Clear History" still deletes everything.
- **Selection.** Pinning lifts a row out of its date bucket, so `AppCore.togglePinnedClip` moves the
  palette selection to the row's new index in the *current* results and bumps `palette.followToken`,
  which is what makes the list scroll the highlight back into view.

Pasting a pinned entry deliberately does **not** promote it: it holds its place in the Pinned
section, so `promote` skips pinned rows instead of rewriting the row and its FTS entry for no
visible change.

Deleting one entry, deleting all entries, and the ⌘Delete shortcut all pass through the shared
in-palette confirmation card. Cancel owns the initial Return highlight, and clearing history names
that pinned entries are included.

`load` reads every pinned row plus the newest 1000 unpinned ones as two indexed branches over a
partial index on `pinned_at` (`Tools/clipboard-test.swift` covers the shape). The single
`pinned_at IS NOT NULL OR rowid >= ?` form reads better but cannot be driven from an index while
holding row order, so it scans the whole table — ~12ms against ~1ms at 200k rows, on the main actor
at launch.

## Quick Clipboard History

`Quick Clipboard History` is a launcher command and an assignable global action in Settings → Shortcuts.
Typing `@@` in another app's text field also opens it at the caret (Settings → Clipboard → **Type @@
to Open Quick History**, on by default); a paste replaces the `@@`. The trigger rides the Snippets
typing matcher — see [text-replacement.md](text-replacement.md#the--quick-clipboard-trigger).
It defaults to **⌃⌘Z** under `KeyboardShortcuts_plugin.clipboard.quick-history`, participating in trusted
shortcut backup/sync. Before hotkeys register, a one-time migration transfers an existing ⌃⌘Z from
Clipboard History if Quick Clipboard History has no binding. Custom bindings stay intact. The migration
marker and existing default-seeding marker preserve later deliberate changes or unbinding; full
Clipboard History remains available from the palette with no shipped default shortcut. The sync
writer’s `pluginActionIDs` catalog distinguishes an unknown new action from an explicit unbind;
older snapshots cannot erase the quick action just by omitting its binding.

The user-requested exception to palette-first interaction is a nonactivating, non-key panel owned by
`AppCore` through `QuickClipboardController`. `AppCore` captures the global AppKit mouse position at
invocation. `QuickClipboardAnchor` prefers the active editable NSTextView's insertion caret, then
reads the target application's focused editable element and zero-length selection bounds through AX. Both application and system-wide focus are checked against the target PID; explicitly editable web elements are accepted even with a nonstandard role. If needed, Chromium accessibility is temporarily requested, with a bounded asynchronous wait for the lazy tree, and its prior flags restored. The bounded retry also runs when accessibility was already enabled. External lookup has a 50 ms presentation deadline; late results are discarded and the captured mouse is used without moving an already-visible menu. Cancelling presentation cancels lookup, including lazy-tree retries. Editable controls try numeric insertion-range bounds first, then collapsed text-marker bounds; the fallback checks marker length without reading the selected text. Empty Chromium editors can report their whole box for a collapsed marker: when the numeric insertion offset is zero and the character count is zero or one (a placeholder newline), the menu uses the reported box’s top-leading edge as an input-area anchor. This is explicitly a fallback anchor, not a fabricated precise caret; editors with longer content still require narrow caret geometry. A Spotter search field never overrides another application's caret.
External AX reads run off-main with bounded messaging timeouts and never prompt, activate an app,
change its selection, or read its text. Missing permission, unsupported caret bounds, nonempty
selections and invalid/offscreen geometry fall back to the captured mouse point. AX coordinates are
converted using the primary display origin, including on other displays. The resolved anchor determines
the display, placement and both animation directions. Caret menus align directly below the caret;
mouse menus prefer below/right, keeping the first row nearest the anchor when there is room below.
Both flip above/left as necessary and leave 12 points at the anchor
and at least 8 points inside the screen's visible frame.

The 365-point menu uses four columns of square tiles in every category, with up to four visible rows, with continuous native scrolling through retained history. `ClipboardStore.historyPage` reads 50 matching records at a time using a rowid
cursor (with the kind index for filtered categories), reaching beyond the resident 1000-row window. Captures cannot shift a
cursor page as an offset would. The menu creates buttons and loads thumbnails only for visible rows;
the controller validates older entries against SQLite again before pasting. Store changes refresh
the loaded range while preserving the selected identity, dismissing if it disappears.

All rows share one native `NSGlassEffectView` using `.clear` with 16-point corners. A transparent
`NSScrollView` sits above a fixed footer inside that surface. Its clip view locks horizontal origin
to zero, uses the actual viewport width for the document, and preserves vertical movement from diagonal
mouse or trackpad gestures without horizontal scrolling or bounce. The menu retains 6-point insets,
86-point square tiles, 3-point grid gaps and an 8-point footer gap. Four centered icons
with 12-point gaps select **All, Text, Images, Files**, with All selected each summon. Text tiles omit leading symbols and includes links, emails and numbers;
Images includes screenshots. Category selection changes only the symbol emphasis, with no rounded
background or outline, including while pressed. These broad quick-menu categories do not change the full palette's
more detailed filters. The right-aligned **Open Clipboard History** icon opens the shared palette,
clearing any old query/filter. Every icon has a tooltip and accessible name. Empty results name the
category and retain the footer. Filtering resets selection and scroll to the first entry, reflowing
height around the original anchor; loading older history does not enlarge or move the window.

Clear remains the selected material without a tint or dimming layer. Preview content is a
non-interactive child view, leaving hit testing and accessibility on each button. The system owns
appearance, contrast and Reduce Transparency. Symbols use 14-point medium `labelColor`. Selected
text has full opacity; unselected text has 35% opacity and symbols 50%. Text and symbols resolve
semantic label colors in the effective drawing appearance. Symbols retain pixel-aligned origins;
the opening animation invalidates glyph rendering once it reaches full size. Text previews collapse
whitespace and wrap inside their square; pastes retain the full payload. File tiles show a symbol above
their wrapping name. Image tiles use 4-point inner padding and centered square cropping, without filenames.
Loading is asynchronous and reuses the bounded 512-pixel cache in `ImageThumbnail`, with a photo symbol
for cold or unreadable previews. The menu holds its own copy of each visible tile's thumbnail, so a purge
or eviction of that shared cache never blanks a tile on screen, and reloads any visible tile it lacks.
`ImageThumbnail.loadAsync` hands the decoded bitmap straight back instead of reading it out of the cache
again, because a palette hide, the cost limit or memory pressure can empty that cache between the two —
which used to report a perfectly readable image as an unreadable one, silently, since nothing had failed.
Only a decode the loader reports as failed marks a path unreadable, a load releases each path as it
finishes rather than claiming the whole batch until the end, and a superseded load touches no state at
all, so a tile can never be left waiting on work that has already gone by.
All tiles have a subtle semantic fill to define their square area.
The original clipboard image remains unchanged. Only visible tiles load thumbnails, and keyboard
selection reveals each entry in row-major order. Images retain their original colors, with full opacity
when selected and 50% when unselected. Outer containers leave native glass edges unclipped.

The panel cannot become key or main, and buttons never request key status. Click or arrow navigation then Return
pastes; after the last entry, keyboard selection reaches the full-history footer action. Filters use mouse/accessibility activation. Escape or repeating the shortcut cancels. Up/down navigation scrolls the selected row into view and loads older entries at the end. In every category, left/right move within a row and up/down move between rows, loading the next cursor page when necessary. Tab alone cycles All → Text → Images → Files, wrapping at the end. Left/right are claimed while the panel is visible and never change categories. Bare keys are claimed only while presented,
through `HotKeyManager`'s existing transient Carbon registrations, so the input app keeps focus. Outside
clicks and app switches dismiss without restoring focus. Paste still goes through `Paster` and the
palette's captured target, with the internal marker and promotion.

`QuickClipboardMotion` scales the whole group from 0.50 to 1 using mass 1, stiffness 4600.56, damping 108.52
and a 0.150-second spring, preserving the original damping ratio and overshoot. The initial center is `anchor + 0.5 × (finalCenter − anchor)`, with both
position and scale animated together on an independent driver layer. A display link applies its
presentation to the actual menu `frame` with fixed `bounds`; AppKit retains ownership of native
backing-layer anchors and geometry, so glass and clipping stay in the same coordinate space. The
initial small frame and animations are installed before ordering the panel front. Driver opacity
sets **window composition alpha**, never glass or its ancestors, for a 0.145-second ease-out fade. Closing samples presentation scale, position and opacity
and shrinks to 0.20 around the same anchor while fading for 0.08 seconds; a pre-first-frame close uses the analytical spring state as fallback.
Filter reflow settles the current animation and rebases dismissal to the new resting frame without
replaying the opening animation. Reduce Motion keeps only a 0.12-second fade. Display links exist only during the bounded opening/closing animation, with task
cleanup even when a display link stops producing frames. Input ends immediately on dismissal and the
departing panel ignores mouse events. Screenshot's Hide Spotter path closes these panels immediately.

WindowServer shadow remains disabled. A single Core Animation shadow follows the rounded menu outline: 18% opacity, 24-point radius and a 4-point downward offset. It sits above the glass with an even-odd mask removing the entire menu interior, including row gaps and insets, so it cannot darken the glass backdrop. No per-frame bitmap generation or shadow cache is needed.

## Local text indexing

Settings → Clipboard can enable **Search Text in Images & PDFs**. It is off by default.
`ClipboardTextIndexer` reads copied image entries and image/PDF file entries entirely on device.
Vision recognizes raster text; PDFKit uses embedded text first and renders a bounded number of pages
for OCR when the document has none. Results are capped, cached under the bundle-scoped cache
directory and attached only as search annotations. They never replace the copied payload, enter
settings sync or leave the Mac. Disabling indexing cancels outstanding work.

Store, mouse and app-activation observers exist only during a session. Same-size updates preserve
selection by ID; viewport-height changes resize around the captured anchor, and losing the
selected entry dismisses it. No new polling, network access, history duplication or persistence is
introduced. `QuickClipboardPresentation` stays pure Foundation + CoreGraphics. The clipboard harness covers content/order/positioning, and the
quick-clipboard harness validates native surface focus/material
invariants, animation setup/reversal fallback and Reduce Motion without visual UI acceptance.

Quick Clipboard History uses a fixed four-row viewport (up to sixteen entries), shrinking for short histories.
Screen height caps the viewport, never the scrollable history. The former visible-item preference is no
longer read or exported; older backup fields are ignored and no clipboard records are changed.

Clipboard search caches related-result identities with its rows, restoring the Related Results grouping
after empty browsing and a repeated query. The semantic harness covers this cache round trip.
