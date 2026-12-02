# Settings sync

Settings → Backup groups manual export/import and automatic sync in one **Sync** card: one
**Export & Import** row offers both directions, and the rows beneath it attach Spotter to one
settings file. **The user chooses the folder; Spotter owns the file name inside it**
(`Spotter Settings.json`), so there is one control for both directions and the folder's contents
decide which one runs: a settings file already there is validated and applied before the path is
persisted, and a folder that definitively has none gets a fresh one written from the live non-Note
state.

Manual backup and automatic sync share the human-readable `SettingsBackup` format, but manual
exports/imports include Notes for disaster recovery while automatic Settings Sync always omits and
ignores Note content. Notes has its own replication — a user-chosen folder of Markdown files, under
Settings → Plugins → Notes — whose path is device-local and never travels here; only the Notes
window-transparency preference belongs to trusted Settings state.

The folder can be anywhere. When it is inside iCloud Drive, macOS transports the file to the user's
other Macs; Settings Sync itself uses no network service or CloudKit records.

## Connecting and disconnecting

**Turning Automatic Sync off *is* disconnecting**, so there is no separate Disconnect button. The
switch going off stops the watcher, releases the file presenter and its parent-directory source,
drops the recorded revision and the last-synced time, and removes the stored path — everything the
old Disconnect control did. The file itself is never touched; reconnecting means choosing a folder
again, which is the same trust prompt it always was.

The stored setting is still the full path (`settings-sync.file-path`), which is what makes the move
from a file picker to a folder picker invisible: a Mac that already chose a file keeps that exact
file, with no prompt and no re-selection, and its folder is simply read back off the path it already
holds. Nothing is renamed, moved or re-derived, and the migration touches the filesystem not at all.

**Unreachable is not unconfigured.** When a folder is joined, only a read that fails *because
nothing is there* (`NSFileNoSuchFileError` / `NSFileReadNoSuchFileError`, or `ENOENT`) may create a
file. Every other failure — an unplugged disk, a permissions refusal, an iCloud item that has not
materialized — means the file may well exist and simply cannot be reached, so Spotter reports the
condition and writes nothing; creating over it would destroy it. The same rule holds once a path is
configured: a failed read or write sets an inline error and the watcher keeps trying. **No IO
failure ever clears the stored path.** The only things that drop it are the user turning the switch
off and the user choosing a different folder.

## Format

`Spotter/Core/Backup/SettingsBackupData.swift` holds the two dependency-free halves of the snapshot —
every scalar setting and credential (`settings`) and every per-plugin preference (`pluginPrefs`) — so
`Tools/settings-sync-test.swift` compiles the real format and pins its JSON contract.
`SettingsBackup.swift` holds the rest of the record plus the gather/apply passes that touch the live
stores.

Every field is optional and every `Codable` conformance is synthesized: no `CodingKeys`, no
hand-written `init(from:)`. That is what makes both directions of compatibility work. A field a
writer didn't have is simply absent, and absent means *leave this Mac's value alone* — apply only
ever runs inside `if let`, so a missing field never resets anything and never throws. A field a
reader doesn't know is ignored rather than rejected. Only the `version` integer is checked, and only
to refuse a file from a future format.

## Coverage

Format v3 carries everything below. "Field" is the path inside the JSON.

### General

| Setting | Field |
| --- | --- |
| Clipboard retention | `settings.clipboardRetentionDays` |
| Apps excluded from clipboard history | `settings.clipboardDisabledApps` |
| Search text in images & PDFs (the preference; the recognized text stays local) | `settings.clipboardTextSearch` |
| Launch at login | `settings.launchAtLogin` |
| Hyper Key: physical key, ⇧ inclusion, quick press, glyph collapse | `settings.hyperKey`, `.hyperKeyIncludesShift`, `.hyperKeyQuickPress`, `.hyperKeyReplacesGlyph` |
| Emoji skin tone | `settings.emojiSkinTone` |
| Menu-bar icon / Dock icon | `settings.showInMenuBar`, `.showInDock` |
| Pop to root delay | `settings.popToRootSeconds` |
| Compact mode, favorites in compact mode | `settings.compactMode`, `.showFavoritesInCompactMode` |
| Open on the cursor's screen | `settings.openOnCursorScreen` |
| Remember palette position (the preference, not the point) | `settings.remembersPalettePosition` |
| Lock input to English | `settings.lockInputToEnglish` |
| Preferred terminal | `settings.preferredTerminal` |

### Launcher

| Setting | Field |
| --- | --- |
| Search scopes | `settings.searchScopes` |
| Section order and hidden sections | `settings.launcherSectionOrder`, `.launcherHiddenSections` |
| Favorites | `favoriteApps` |
| Hidden launcher items | `hiddenLauncherItems` |
| Per-entry aliases | `launcherAliases` |
| Learned ranking | `launcherRanking` |

### Shortcuts

Every binding, in `hotkeys`: palette and backup palette (`togglePalette`, `togglePaletteBackup`),
per-app (`apps`), per-settings-pane (`panes`), every plugin action (`pluginActions`, keyed
`<plugin-id>.<action-id>`, so a new plugin syncs with no format change), custom commands
(`customCommands`), quicklinks (`quicklinks`), AI commands (`aiCommands`) and Spotter's own built-in
commands (`builtInCommands`). Plugin exports also include `pluginActionIDs`, the complete catalog
including unbound actions. An empty plugin binding map clears only the actions that writer knows. A
per-item binding is applied only once its item exists, which is why quicklinks, custom commands and
AI commands are restored before the shortcut map is.

An absent shortcut map means the file predates that category and leaves the receiving Mac's newer
bindings alone; a present empty map is authoritative and clears that category, except plugin actions
whose catalog does not include that action. Legacy files without `pluginActionIDs` update explicit
bindings only: their missing entries cannot distinguish a deliberate clear from an unknown new
feature. `PluginShortcutSync` keeps that decision pure and covered by the Settings Sync harness.
Current writers propagate both reassignment and deliberate unbinding. The one-time app
identity repair recovers the two Translate shortcut keys from the former `com.spotter.app` domain
when the original migration marker already exists, and protects those recovered bindings through
Settings Sync merges from older writers. Current snapshots carry a migration marker, which is what
lets a later explicit unbind remain authoritative instead of being mistaken for legacy data loss.

Reloads remember the incoming file revision without rewriting it when applying an older snapshot
leaves the effective local state unchanged. This avoids a write loop between different catalogs;
the next actual local edit still exports the full current catalog and bindings.

### Credentials and networked features

Restoring one of these *is* the consent act — the file is trusted explicitly before it is applied.

| Setting | Field |
| --- | --- |
| OpenRouter API key (the gate for AI Chat and every AI command) | `settings.openRouterAPIKey` |
| Chat model, thinking effort, web search | `settings.openRouterChatModel`, `.openRouterChatEffort`, `.openRouterWebSearch` (absent fields leave local choices intact) |
| Jev-era Everyday / Professional / Deep Reasoning mappings (decode-only) | `settings.aiRouting` — its Everyday pair is applied as the chat model, and category-pinned commands in the same file resolve against it; never written |
| Google Cloud Translation API key (the gate for Translate) | `settings.googleTranslationAPIKey` |
| Translate target languages | `settings.googleTranslationTargets` |
| Daily update check consent | `settings.updateAutoCheckEnabled` |
| Currency-conversion consent | `settings.currencyRatesEnabled` |
| Weather consent and unit | `settings.dashboardWidgets.weatherEnabled`, `.weatherUnit` |

A **"have we asked yet" marker never travels**, only the answer. A grant that arrives in a trusted
file counts as answered, so the receiving Mac never re-prompts for a feature that is already on; but
a marker saying "asked" with the feature still off would suppress a dialog on a Mac where the user
has never seen the disclosure, which is exactly the wrong trade. Keep the local marker local and
derive "answered" from the restored grant.

### Plugins and system features

| Setting | Field |
| --- | --- |
| Widget strip order, calendar source, all-day events | `settings.dashboardWidgets.widgetOrder`, `.calendarSourceIdentifier`, `.includesAllDayEvents` |
| Kill Process: sort, grouping, search fields, prioritization, PID/path columns, refresh interval | `pluginPrefs.killProcess.*` |
| Screenshot: rounded corners, capture scale, file format, window shadow, hiding Spotter windows, preview duration | `pluginPrefs.screenshot.*` |
| Window Management: gap, cycle on repeat | `pluginPrefs.windowManagement.*` |
| Notes window transparency | `pluginPrefs.note.windowTransparency` |
| World Clock cities | `worldClockCities` |
| Quicklinks | `quicklinks` |
| Snippets prefix and rules | `textReplacement.prefix`, `.rules` |
| Custom commands | `customCommands` |
| AI commands (names, prompts, per-command models) | `aiCommands` |
| Raycast Extensions: commands in launcher, package manager | `pluginPrefs.raycastExtensions.showInLauncher`, `.packageManager` |
| Raycast Extensions: per-extension icon overrides (keyed by manifest name) | `pluginPrefs.raycastExtensions.appearances` |

Command message metadata stores the original selection separately from the rendered model prompt
within chat sessions. A Raycast icon override whose tint this build does not know keeps the local
override for that extension rather than clearing it.

A file written before AI commands existed carries the two built-ins' prompts and models in
`pluginPrefs.selectionTools` and `settings.openRouterDefinitionModel` / `.openRouterGrammarModel`
instead; those are read only when the file has no `aiCommands` of its own, and are still written so
an older build reading a new file keeps them.

### Content

`calculatorHistory`,
`aiChat` (sessions and the current one), `backgroundTasks` (this Mac's own Queued and Running snapshots only; rows mirrored from another Mac are never re-exported),
`frequentEmoji`, `launcherRanking`. Done and Failed notifications stay process-local and are ignored
on import, including legacy snapshots. Local terminal notifications survive unrelated sync until
dismissed; successful notifications clear after being shown in the empty launcher and closing it.
Manual backups additionally contain `notes` and the selected note, and `clipboardHistory` (text and
image rows, pinned state and image bytes).

**Clipboard history does not sync** (owner decision, Dec 2026). Its image bytes made the snapshot
hundreds of MB, so every copy re-encoded and re-uploaded the whole file and each encode left about
1 GB of allocator memory charged to Spotter. Automatic sync never writes `clipboardHistory`, and a
file from an older Mac that still carries it is read with that field dropped, so it can neither
replace this Mac's history nor be written back. The first reload after updating rewrites such a file
without it.

## Deliberately device-local

None of this travels, and each has its own reason.

| State | Why it stays |
| --- | --- |
| Uptime's counts, and any notion of it being enabled | Uptime is always on and has no consent flag, so there is nothing to carry; the tallies measure this Mac rather than configure it. |
| Plugin enable state | There is none — a plugin cannot be disabled. |
| `palettePositionX` / `palettePositionY` | the palette's concrete screen point; display geometry differs per Mac. The *preference* (`remembersPalettePosition`) does sync. |
| `settings-sync.file-path`, `settings-sync.enabled` | the path to this very file, and with it the folder the user chose. A path from another Mac points at nothing, or at the wrong thing. |
| `note.folder-sync.folder-path`, `note.folder-sync.adoption-pending` | the Notes folder is the other synchronization path, and choosing it is its own consent act. Adoption runs once per Mac. |
| Note content and `note.selected-id` | `NoteFolderSyncManager` owns per-Note replication through that folder; typing must never rewrite the larger Settings file, and an incoming snapshot must never replace Notes. Manual backups still include them. |
| `dashboard-widgets.uptime-day`, `-keys`, `-clicks`, `-session-start` | daily key/click tallies are a measurement of *this* Mac, not a setting. The consent flag does sync. |
| The located weather place, and `dashboard-widgets.clock-time-zone` derived from it | a coordinate describes the Mac it was measured on. With manual city entry gone there would be nothing to correct an imported one with, so each Mac locates itself and an unlocatable one keeps its *own* saved zone. Consent and unit do sync. |
| `update.last-check` | when this Mac last asked. Merging it would either suppress a due check or force a redundant one. |
| `background-tasks.owner-id` | identifies rows this process owns, so a synced row is never mistaken for work running here. |
| Raycast keep-awake (Coffee) Background Tasks rows | they describe a caffeinate child on this Mac that no other Mac can cancel, and their per-second countdown would rewrite this file every second. |
| macOS privacy grants — Accessibility, Input Monitoring, Screen Recording, Automation, Full Disk Access | owned by `tccd` and keyed to this Mac and this signed bundle. Spotter cannot write them, and a "granted" flag that travelled would be a lie. |
| Onboarding marker (`Application Support/<bundle-id>/onboarded`) | per-install first-run state, deliberately a file so an uninstall clears it. |
| `app-identity-migration.*`, `plugin.command.visibility-initialized.*`, `plugin.command.visibility-migrated.*`, `hotkey.default-seeded.*` | one-shot migration and seed markers. Each Mac must run its own once; what they produce — hidden items, bindings — is what syncs. |
| `shortcuts.collapsedGroups` | which groups are folded in the Shortcuts pane. Window state, not a setting. |
| Caches: `currency-rates.json`, `weather.json`, app-icon and thumbnail caches, `Spotter.log` | provider responses and derived data, refetched or rebuilt locally. |
| `NSInitialToolTipDelay` | registration-domain default, never a user value. |
| `raycast-extensions.enabled` | whether this Mac runs third-party JavaScript; on by default, and a file must never change it. |
| `raycast-extensions.search-paths` | executable search paths describe this Mac's filesystem. |
| Raycast installed extensions and their stored data (preferences, LocalStorage, caches), and OAuth Keychain tokens | installing runs third-party code, which needs this Mac's own consent; their data and secrets belong to that install. |
| Semantic clipboard search consent, models and vectors | a large model download is consented per Mac; vectors are derived and rebuilt. |
| `local-ai.executable-paths` | paths to local CLI executables differ per Mac. |
| The recognized text from images & PDFs | derived and rebuilt by each Mac's indexer; only the preference syncs. |
| The retired CloudKit Notes engine's local state | the pipeline has no entry point; a v3 file carrying `note.iCloudSyncEnabled` is ignored on decode and can never start it. |

Runtime executors, in-flight requests and temporary files are not backup state either.

In a manual backup, clipboard image bytes are embedded in the JSON and rebuilt under the importing
Mac's own bundle-scoped cache; absolute cache paths never cross devices. Because v3 files can contain
credentials and private content, the trust dialog shown when a sync file is connected says so.

Older v1/v2 files remain importable. Missing fields are preserved during a manual import, while an
automatic v3 snapshot is authoritative: arrays, credentials and shortcuts can therefore propagate
deletions and cleared values.

## Live pipeline

`AppCore` owns one `SettingsSyncManager`. It observes every automatic-sync store,
coalesces local changes and runs save/reload operations in one serial worker. Each save encodes the
snapshot once and compares it with the last successful one, so device-local defaults changes
(including Uptime counters) never rewrite the file. Actual changes write canonical sorted v3 JSON through
`NSFileCoordinator`, preserving compatibility with existing Macs.
File- and SQLite-backed stores get a publisher each; every defaults-backed store rides the single
`UserDefaults.didChangeNotification` subscription, which is why adding a defaults-backed setting
needs no new observer.
An `NSFilePresenter` receives coordinated iCloud updates, while a parent-directory dispatch source
also catches uncoordinated editors and atomic file replacement. Reads and writes pass through one
actor; an inode, size and nanosecond modification/change-time stamp rejects unchanged files before
reading their payload, including notifications from sibling files and Spotter's own atomic writes.
A failed decode/apply invalidates that stamp so the next event can retry. When two Macs write independently, the last file version
delivered by the sync provider becomes the shared snapshot.

External bytes are decoded completely before they touch live state. A different valid snapshot is
compared with local state off-main; only changed sections are applied to the owning stores, with any
legacy `notes` and `clipboardHistory` fields ignored.
Locally executing AI requests and background tasks keep their executors so a remote snapshot cannot
orphan work in progress. A SHA-256 revision suppresses equivalent content without retaining a second
complete JSON payload. Disconnect cancels queued work and async operations re-check cancellation
before applying or writing. Malformed or unavailable files leave live state untouched, surface an inline error
and remain watched for recovery — an unavailable file is never read as an absent one.

Connecting a file requires an explicit trust alert because future changes are applied automatically.
Fresh installs still default every network feature to off; trusting a sync file or manually importing
a backup is the consent act that may restore its saved toggles and keys. Requests continue to re-check
their owning consent flag around every network call and use private cacheless sessions.

Settings-originated export, import and folder pickers are attached sheets. Cancelling restores the originating window, including when a floating Note is open. Palette-originated operations retain their modal fallback. Backup explains the content scope and links directly to Notes Settings.

Backup also imports Snippets and Quicklinks from Raycast v2+ `.rayconfig` exports. The passphrase is
used locally for scrypt plus AES-GCM decryption, and gzip payloads have explicit expansion limits.
Only data records are mapped; extension JavaScript, commands and executables are never installed or
run. Existing Spotter rows are preserved and exact name/content duplicates are skipped.

AI Chat streaming drafts are process-local. Automatic sync observes committed sessions and selected session changes, not token-level view updates.

AI shortcut snapshots include `hotkeys.aiCommandIDs`, listing known bound and unbound commands.
Replace clears only those known IDs and explicit incoming bindings. Legacy snapshots retain clearing
for Define, Grammar and custom commands, but cannot erase the newer Spelling/Pronunciation defaults
merely because their binding map omitted them. New snapshots still sync deliberate unbinding.
