# Development

How to build, test, package, and release Spotter.

## Requirements

- macOS 26 or later (Liquid Glass).
- Xcode 26 installed — it provides the SwiftUI macro plugin and SDK used to build.
- CMake (`brew install cmake`) for the bundled local embedding helper. The first build fetches pinned
  DigUp/llama.cpp sources into ignored `build/SemanticHelper/` and compiles a native CLI; subsequent
  builds reuse it. The helper-only SwiftPM manifest is isolated from Spotter's XcodeGen application.
  Model weights are never fetched by the build. Notices ship in `Resources/SemanticSearchLicenses`.


## This project's own GitHub login

Spotter's repository lives under a different account from the one `gh` is usually signed into on a
given Mac, and publishing reads the repository's Actions secrets — so a globally signed-in reader
gets an HTTP 403 partway through `scripts/release.sh publish`, after the version commit is already
made. `gh` 2.35 has no `auth switch` and no per-repository account, but it honours `GH_CONFIG_DIR`,
so the project keeps a config directory of its own:

```bash
source scripts/gh-env.sh && gh auth login
```

That directory is `~/.config/gh-spotter` — deliberately outside the working tree, since it holds an
OAuth token and a token inside the repository is one `git add -A` away from being published. Only
the user runs that login; tooling never does.

`scripts/release.sh` and `scripts/release-preflight.sh` source `scripts/gh-env.sh`, which exports
`GH_CONFIG_DIR` only when that directory exists — so a fresh clone keeps using the global login and
nothing breaks for someone who has not set one up. `git push` follows the same identity through a
repository-local credential helper in `.git/config`, which is not version-controlled.

Verify the split with `gh auth status` (global) against
`GH_CONFIG_DIR=~/.config/gh-spotter gh auth status` (this project).

## First-time setup

Debug builds sign with the release Developer ID identity when it is in the keychain, avoiding a
signing-identity change across rebuilds and dev↔stable swaps. The local installer rejects a build
that does not satisfy the installed app's signing requirement. TCC retention still needs actual
before/after access verification. Without that certificate, create the `Spotter Self-Signed` fallback identity once
— **[signing.md](signing.md) §1** — and override `CODE_SIGN_IDENTITY`.

## Build & run

Semantic clipboard tests (no model download needed):

```sh
swiftc -swift-version 6 Spotter/Plugins/Clipboard/ClipboardSemantic*.swift \
  Spotter/Plugins/Clipboard/ClipboardEmbeddingClient.swift \
  Spotter/Plugins/Clipboard/ClipboardStore.swift Spotter/Plugins/Clipboard/ClipboardColor.swift \
  Spotter/Plugins/Clipboard/ClipboardFilter.swift Spotter/Plugins/Screenshot/ScreenshotFileName.swift \
  Tools/clipboard-semantic-test.swift -o /tmp/clipboard-semantic-test
/tmp/clipboard-semantic-test
```

For real-model validation, pass three paths to the harness: the bundled `spotter-embed` executable,
the folder containing both pinned GGUF files, and DigUp's `Tests/LlamaRuntimeTests/Reference` folder.
This adds retrieval and consent-lifecycle tests using synthetic clipboard content in temporary folders.
It never enables indexing or reads clipboard history in the installed app.

Open the project in Xcode and run it:

```sh
open Spotter.xcodeproj    # then press ⌘R
```

Or from the command line:

```sh
xcodebuild -project Spotter.xcodeproj -scheme Spotter -configuration Debug build
```

`xcodebuild` uses whatever `xcode-select` points at; if that's the Command Line Tools rather than
Xcode, prefix with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` (the SwiftUI
`@State`/`@FocusState` macros need Xcode's macOS platform).

`Spotter.xcodeproj` is committed and generated from `project.yml` via
[XcodeGen](https://github.com/yonaskolb/XcodeGen) — after changing project settings in `project.yml`,
run `xcodegen generate` and commit the result.

No channel carries the restricted CloudKit entitlement: Notes' iCloud pipeline is retired, so a
Release build signs with the Developer ID certificate alone and embeds no provisioning profile.
Nothing in the repository registers an App ID or an iCloud container any more. Pure Note
merge/tombstone coverage remains available without an iCloud account.

One `project.yml` trap worth knowing: the app icon is the Icon Composer bundle `Spotter/spotter.icon`,
which is a *directory*. It must stay excluded from the recursive `sources` walk and added back as a
single `type: file` entry in the resources phase — without that XcodeGen registers its inner files as
loose resources, `actool` never compiles the icon, and the app ships with the generic placeholder
(no `CFBundleIconName` at all). `ASSETCATALOG_COMPILER_APPICON_NAME: spotter` resolves it.

### iOS Notes app

`SpotterNotes` is a second target in the same project: the Notes feature alone, for iPhone and iPad,
compiled from the same Foundation-only Notes sources as the Mac. Everything about it is in
[ios-notes.md](ios-notes.md).

```sh
# Simulator build; the named device needs an installed iOS 26+ simulator runtime.
xcodebuild -project Spotter.xcodeproj -scheme SpotterNotes -configuration Debug \
    -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
    -derivedDataPath build/DerivedData build

# Compile for any simulator when no matching runtime is installed.
xcodebuild -project Spotter.xcodeproj -scheme SpotterNotes -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DerivedData build

# Unsigned Release, to prove the archive configuration compiles.
xcodebuild -project Spotter.xcodeproj -scheme SpotterNotes -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData \
    CODE_SIGNING_ALLOWED=NO build
```

`xcodebuild` checks a simulator against the target's iOS 26.0 deployment target before it reads
command-line overrides, so an older runtime is refused by name; `generic/platform=iOS Simulator`
still compiles. The target overrides the project's manual Developer ID signing in both
configurations with automatic **Apple Development** signing for team `Q9MD524YL5`, so a device build
or an archive needs that team signed in to Xcode — which registers the `com.spotter.app1.ios` App ID
on first use, with no capabilities and no iCloud container. It has its own `CURRENT_PROJECT_VERSION`
for TestFlight build numbers and inherits `MARKETING_VERSION`. Nothing installs an iOS build, the
`Spotter` scheme builds only the Mac app, and the release workflow is untouched.

### Local dev builds install as the one Spotter.app

Debug builds are the **dev** channel and report the release base version with a `-dev` suffix (for
example `1.4.9-dev`). Public **stable** builds use the same base version without the suffix. Dev is
never published. Both builds produce **`Spotter.app`**, bundle id `com.spotter.app1`, so a rebuild keeps every persisted
thing keyed by bundle id: `~/Library/Preferences/<id>.plist` (settings + hotkey bindings),
`~/Library/Caches/<id>/` (clipboard history, calculator history, exchange rates, frequent emoji),
`~/Library/Application Support/<id>/` (the onboarding marker, Notes data and Quicklinks), the `SMAppService`
login item. macOS separately owns privacy grants; a matching bundle identifier alone does not
preserve them when the signing requirement changes.

The first build with this identity migrates from the former `com.spotter.app` domain before
`AppCore` initializes. It copies preferences, Application Support content and caches without deleting
the originals; new-identity values win on collisions. The onboarding marker is deliberately excluded
so Accessibility and Input Monitoring are requested for the new designated requirement. This is a
one-time manual DMG transition; subsequent builds retain `com.spotter.app1` and update normally.

The install contract (see `AGENTS.md`): build into a staging location (e.g.
`build/LocalInstallDerivedData`), and only after the build and its checks succeed, quit the running
Spotter, replace the exact `/Applications/Spotter.app`, and relaunch it. Never delete the working
installed copy before a new build has succeeded. Since old and new builds share one bundle id, they
cannot run side-by-side — replace, don't fork.

Reuse `build/LocalInstallDerivedData` and `build/DerivedData` rather than a fresh `-derivedDataPath`
per task; one-off build folders are full cold builds that pile up. To reclaim them (and old DMGs),
run:

```sh
scripts/clean-build.sh            # --dry-run lists what would go
```

It keeps `DerivedData`, `LocalInstallDerivedData` and `SemanticHelper`, and
refuses to run while an `xcodebuild` is writing into `build/`.

### Editor (VS Code) code-intelligence

Autocomplete / go-to-definition come from SourceKit-LSP driven by a `buildServer.json`. Generate it
once (it's machine-specific and git-ignored) after installing `xcode-build-server` by your preferred
method:

```sh
xcode-build-server config -project Spotter.xcodeproj -scheme Spotter \
    --build_root "$PWD/build/DerivedData"
```

`--build_root` matches the fixed path the VS Code build task / F5 use, so the editor indexes what you
actually build. Do a build once (⌘⇧B or F5) to populate it. In VS Code, **F5** builds and launches the
app; changes always apply (fixed build path — no need to delete `build/`).

## Tests

There's no XCTest target. Run the complete suite with bounded parallelism:

```sh
scripts/test-all.sh --jobs 4
```

Release preparation runs the same full suite and validates the website only when it has changes
beyond the synchronized version fallback:

```sh
scripts/release.sh prepare <x.y.z>
```

The `note-editor` harness also exercises the real AppKit editor's marked-text lifecycle without
opening a window or using the installed app's data.

Individual standalone harnesses:

```sh
swiftc -swift-version 6 Spotter/Core/SearchRelevance.swift Tools/fuzz-test.swift \
    -o /tmp/fuzz-test && /tmp/fuzz-test                            # search relevance + fuzzy matcher
swiftc -swift-version 6 Spotter/Core/AppVersion.swift Tools/app-version-test.swift \
    -o /tmp/app-version-test && /tmp/app-version-test              # launcher/About version labels
swiftc -swift-version 6 Spotter/Core/LauncherRankingStore.swift \
    Spotter/Core/SearchRelevance.swift Tools/ranking-test.swift \
    -o /tmp/ranking-test && /tmp/ranking-test                      # learned launcher ranking
swiftc -swift-version 6 Spotter/Core/LauncherFallback.swift \
    Spotter/Core/TerminalCommandRunner.swift Tools/launcher-fallback-test.swift \
    -o /tmp/launcher-fallback-test && /tmp/launcher-fallback-test  # query destinations + safe Terminal argv
swiftc Spotter/Core/Calculator/*.swift \
    Spotter/Plugins/CurrencyConversion/CalcCurrency.swift \
    Spotter/Plugins/CurrencyConversion/CurrencyData.generated.swift Tools/calc-test.swift \
    -o /tmp/calc-test && /tmp/calc-test                           # calculator engine
swiftc -swift-version 6 Spotter/Plugins/Clipboard/ClipboardStore.swift \
    Spotter/Plugins/Clipboard/ClipboardShortcutMigration.swift \
    Spotter/Plugins/Clipboard/ClipboardFilter.swift \
    Spotter/Plugins/Clipboard/QuickClipboardPresentation.swift \
    Spotter/Plugins/Screenshot/ScreenshotFileName.swift Tools/clipboard-test.swift \
    -o /tmp/clipboard-test && /tmp/clipboard-test                 # clipboard store
swiftc -swift-version 6 Spotter/Plugins/Clipboard/ClipboardCapture.swift \
    Tools/clipboard-capture-test.swift -o /tmp/clipboard-capture-test && /tmp/clipboard-capture-test
swiftc -swift-version 6 Spotter/Core/AppLog.swift Spotter/Core/ImageThumbnail.swift \
    Spotter/Plugins/Clipboard/ClipboardStore.swift \
    Spotter/Plugins/Clipboard/ClipboardColor.swift \
    Spotter/Plugins/Clipboard/ClipboardFilter.swift \
    Spotter/Plugins/Clipboard/QuickClipboardPresentation.swift \
    Spotter/Plugins/Clipboard/QuickClipboardAnchor.swift \
    Spotter/Plugins/Clipboard/QuickClipboardMenuView.swift \
    Spotter/Plugins/Clipboard/QuickClipboardMotion.swift \
    Spotter/Plugins/Screenshot/ScreenshotFileName.swift Tools/quick-clipboard-test.swift \
    -o /tmp/quick-clipboard-test && /tmp/quick-clipboard-test     # four-column grid, vertical scroll constraints, glass, motion and focus
swiftc -swift-version 6 Spotter/Core/SearchScopes.swift Tools/scopes-test.swift \
    -o /tmp/scopes-test && /tmp/scopes-test                       # launcher search scopes
swiftc -swift-version 6 Spotter/Core/LauncherSections.swift Tools/launcher-sections-test.swift \
    -o /tmp/launcher-sections-test && /tmp/launcher-sections-test # browse section order/visibility
swiftc -swift-version 6 Spotter/Plugins/CalendarSchedule/CalendarScheduleEngine.swift \
    Spotter/Plugins/CalendarSchedule/ScheduleNotes.swift \
    Spotter/Plugins/CalendarSchedule/ScheduleLayout.swift \
    Tools/calendar-schedule-test.swift \
    -o /tmp/calendar-schedule-test && /tmp/calendar-schedule-test # meeting links + calendar geometry
swiftc -swift-version 6 Spotter/Plugins/FileSearch/FileSearchTypes.swift \
    Spotter/Plugins/FileSearch/FileIndexCrawler.swift \
    Spotter/Plugins/FileSearch/FileIndexSnapshot.swift \
    Spotter/Plugins/FileSearch/FileIndex.swift Tools/file-search-test.swift \
    -o /tmp/file-search-test && /tmp/file-search-test             # file index crawl/snapshot/search
swiftc Spotter/Plugins/EmojiSymbols/EmojiCatalog.swift \
    Spotter/Plugins/EmojiSymbols/EmojiGridGeometry.swift \
    Spotter/Plugins/EmojiSymbols/EmojiData.generated.swift Tools/emoji-test.swift \
    -o /tmp/emoji-test && /tmp/emoji-test                         # emoji catalog + geometry
swiftc -swift-version 6 Spotter/Core/CustomCommand.swift \
    Spotter/Core/ShellCommandRunner.swift Tools/custom-command-test.swift \
    -o /tmp/custom-command-test && /tmp/custom-command-test        # custom command store + runner
swiftc -swift-version 6 Spotter/Core/CommandID.swift \
    Spotter/Plugins/Infrastructure/PluginTypes.swift \
    Spotter/Plugins/Infrastructure/PluginCommandSnapshot.swift \
    Spotter/Plugins/Commands/SystemCommand.swift Tools/commands-test.swift \
    -o /tmp/commands-test && /tmp/commands-test                    # built-in command catalog + compatibility
swiftc -swift-version 6 Spotter/Plugins/Infrastructure/PluginTypes.swift \
    Spotter/Plugins/WorldClock/WorldClockEngine.swift \
    Spotter/Plugins/WorldClock/WorldClockMapGeometry.swift \
    Spotter/Plugins/WorldClock/WorldClockStore.swift Tools/world-clock-test.swift \
    -o /tmp/world-clock-test && /tmp/world-clock-test              # world-clock engine + store
swiftc -swift-version 6 Spotter/Plugins/KillProcess/KillProcessEngine.swift \
    Tools/kill-process-test.swift -o /tmp/kill-process-test && /tmp/kill-process-test # process parsing + kill prefix/name matching
swiftc -swift-version 6 \
    Spotter/Plugins/Infrastructure/PluginTypes.swift \
    Spotter/Plugins/SelectionTools/SelectionToolsTypes.swift \
    Spotter/Plugins/SelectionTools/SearchURLBuilder.swift \
    Spotter/Plugins/SelectionTools/SelectionToolsResults.swift \
    Tools/selection-tools-test.swift \
    -o /tmp/selection-tools-test && /tmp/selection-tools-test
swiftc -swift-version 6 \
    Spotter/Plugins/Infrastructure/PluginTypes.swift \
    Spotter/Plugins/Translate/TranslateTypes.swift \
    Spotter/Plugins/Translate/TranslateResults.swift \
    Tools/translate-test.swift \
    -o /tmp/translate-test && /tmp/translate-test
# Real on-device translator; the live translation skips when no Apple language pair is installed.
swiftc -swift-version 6 Spotter/Plugins/Translate/TranslateTypes.swift \
    Spotter/Plugins/Translate/AppleTranslator.swift Tools/apple-translate-test.swift \
    -o /tmp/apple-translate-test && /tmp/apple-translate-test
swiftc -swift-version 6 Spotter/Plugins/Note/NoteEngine.swift Spotter/Plugins/Note/NoteStore.swift \
    Spotter/Plugins/Note/NoteSyncDocument.swift Spotter/Plugins/Note/NoteFolderDocument.swift \
    Spotter/Plugins/Note/NoteFolderIO.swift Spotter/Plugins/Note/NoteSwipeNavigation.swift \
    Tools/note-test.swift -o /tmp/note-test && /tmp/note-test
swiftc -swift-version 6 Spotter/Core/Theme.swift Spotter/Core/LocalTextPasteTarget.swift \
    Spotter/Plugins/Note/NoteEngine.swift Spotter/Plugins/Note/NoteMarkdownEditor.swift \
    Spotter/Plugins/Note/NoteSwipeNavigation.swift Spotter/Plugins/Note/NotePaperRules.swift \
    Spotter/Core/Calculator/*.swift \
    Spotter/Plugins/CurrencyConversion/CalcCurrency.swift \
    Spotter/Plugins/CurrencyConversion/CurrencyData.generated.swift \
    Tools/note-editor-test.swift -o /tmp/note-editor-test && /tmp/note-editor-test
swiftc -swift-version 6 Spotter/Plugins/Note/NoteEngine.swift SpotterNotes/NoteInputRules.swift \
    SpotterNotes/NoteSwitchMotion.swift Spotter/Core/Calculator/*.swift \
    Spotter/Plugins/CurrencyConversion/CalcCurrency.swift \
    Spotter/Plugins/CurrencyConversion/CurrencyData.generated.swift \
    Tools/note-ios-test.swift -o /tmp/note-ios-test && /tmp/note-ios-test # iOS editor input rules
swiftc -swift-version 6 Spotter/Plugins/TextReplacement/TextReplacementEngine.swift \
    Spotter/Plugins/TextReplacement/TextReplacementStore.swift Tools/text-replacement-test.swift \
    -o /tmp/text-replacement-test && /tmp/text-replacement-test
swiftc -swift-version 6 Spotter/Core/Backup/SettingsSyncFile.swift \
    Spotter/Core/Backup/PluginShortcutSync.swift \
    Spotter/Plugins/AIChat/AIModelChoice.swift \
    Spotter/Core/Backup/SettingsBackupData.swift Tools/settings-sync-test.swift -o /tmp/settings-sync-test && /tmp/settings-sync-test
swiftc -swift-version 6 Spotter/Core/UpdateFeed.swift Spotter/Core/UpdatePresentation.swift Tools/update-test.swift \
    -o /tmp/update-test && /tmp/update-test                       # updater feed + semver
swiftc -swift-version 6 Spotter/Plugins/WindowManagement/WindowCommand.swift \
    Spotter/Plugins/WindowManagement/WindowLayout.swift \
    Spotter/Plugins/WindowManagement/WindowActionMemory.swift Tools/window-command-test.swift \
    -o /tmp/window-command-test && /tmp/window-command-test   # window geometry + cycling
swiftc -swift-version 6 Spotter/Core/BackgroundTaskStore.swift Tools/background-task-test.swift \
    -o /tmp/background-task-test && /tmp/background-task-test     # task lifetime + dismissal
swiftc -swift-version 6 Spotter/Plugins/AIChat/AIChatTypes.swift \
    Spotter/Plugins/AIChat/AISpellingResponse.swift \
    Spotter/Plugins/AIChat/AIModelChoice.swift \
    Spotter/Plugins/AIChat/AIChatSelectionPrompts.swift \
    Spotter/Plugins/AIChat/AICommand.swift Spotter/Plugins/AIChat/AICommandStore.swift \
    Spotter/Core/OpenRouterStream.swift Spotter/Core/OpenRouterModelCatalog.swift Tools/ai-chat-test.swift \
    -o /tmp/ai-chat-test && /tmp/ai-chat-test                     # transcript + ChatGPT web URL + model catalog
swiftc -swift-version 6 Spotter/Plugins/DashboardWidgets/DashboardWidgetsEngine.swift \
    Spotter/Plugins/DashboardWidgets/DashboardWeatherEngine.swift \
    Spotter/Plugins/DashboardWidgets/DashboardMusicEngine.swift \
    Spotter/Plugins/DashboardWidgets/DashboardDeviceBatteryEngine.swift \
    Spotter/Plugins/DashboardWidgets/DashboardFileInfoEngine.swift \
    Tools/dashboard-widgets-test.swift \
    -o /tmp/dashboard-widgets-test && /tmp/dashboard-widgets-test # arrangement, clock hands, weather codes, music parsing, battery scans + merge, Finder selection
swiftc -swift-version 6 Spotter/Plugins/Uptime/UptimeEngine.swift Tools/uptime-test.swift \
    -o /tmp/uptime-test && /tmp/uptime-test                       # session rollover + input tallies
swiftc -swift-version 6 Spotter/Core/Theme.swift Spotter/Plugins/Note/NoteEngine.swift \
    Tools/theme-test.swift \
    -o /tmp/theme-test && /tmp/theme-test                         # light/dark token ramp
swiftc -swift-version 6 Spotter/Plugins/Quicklinks/QuicklinkTypes.swift \
    Spotter/Plugins/Quicklinks/QuicklinkStore.swift Tools/quicklink-test.swift \
    -o /tmp/quicklink-test && /tmp/quicklink-test                 # templates + encoding + store
swiftc -swift-version 6 Spotter/Core/HotKey/DoubleTapDetector.swift \
    Spotter/Core/HotKey/DoubleTapModifier.swift Tools/hotkey-test.swift \
    -o /tmp/hotkey-test && /tmp/hotkey-test                       # double-tap recognition
swiftc -swift-version 6 Spotter/Core/SearchRelevance.swift \
    Spotter/Core/PaletteMenuTypeahead.swift Tools/menu-typeahead-test.swift \
    -o /tmp/menu-typeahead-test && /tmp/menu-typeahead-test       # Actions menu type-ahead
swiftc -swift-version 6 -framework CoreGraphics -framework CoreText -framework ImageIO \
    -framework UniformTypeIdentifiers Spotter/Plugins/Screenshot/ScreenshotWindowPicker.swift \
    Spotter/Plugins/Screenshot/ScreenshotElementPicker.swift \
    Spotter/Plugins/Screenshot/ScreenshotGeometry.swift \
    Spotter/Plugins/Screenshot/ScreenshotColorSampler.swift \
    Spotter/Plugins/Screenshot/ScreenshotImageProcessor.swift \
    Spotter/Plugins/Screenshot/ScreenshotAnnotation.swift \
    Spotter/Plugins/Screenshot/ScreenshotTextLayout.swift \
    Spotter/Plugins/Screenshot/ScreenshotFileName.swift Tools/screenshot-test.swift \
    -o /tmp/screenshot-test && /tmp/screenshot-test             # geometry + colour sampling + annotation pixels
```

`Tools/fuzz-test.swift` compiles the real `Spotter/Core/SearchRelevance.swift`, so that file must
stay Foundation-only and pure — there is no copy of the scorer to keep in sync. The calc harness compiles the real engine
sources, which is why `Spotter/Core/Calculator/` and the parser/data sources in
`Spotter/Plugins/CurrencyConversion/` must stay Foundation-only.

The App Version harness pins the channel-aware Launcher label, full About label and missing-value
fallbacks without depending on the version of the test executable.

The World Clock harness compiles the real Foundation-only engine and Foundation + Combine store. It
injects a fixed date, calendar, local time zone and isolated `UserDefaults` suite, so daylight-saving,
formatting and saved-city checks never depend on the wall clock or the user's preferences.

The Background Tasks harness checks newest-first ordering, progress clamping, terminal-state
retention, sync encoding, relaunch interruption and the invariant that a running task cannot be dismissed.

The Launcher Fallbacks harness pins the four query destinations and verifies that arbitrary shell
text reaches Terminal as one exact `osascript` argument rather than interpolated AppleScript source.

The Screenshot harness pins drag normalization, display clamping, minimum region size, AppKit to
ScreenCaptureKit display-local conversion, the exact four-pixel radius, transparent TIFF corners
and the square-corner opt-out without requesting Screen Recording access or reading screen pixels.

The Widgets harness compiles the real Foundation-only engine. It pins widget preference
fallbacks, calendar-account/all-day filtering, time-zone resolution and analog-clock hand geometry
without touching EventKit or the user's files. Participant cases also pin name-only display,
email stripping, native acceptance and imported names without invented RSVP status.

Kill Process tests parse a fixed `ps` fixture and never signal a real process. Search tests URLComponents encoding without opening a browser, and
Translate pins its result ordering, its blocked-without-a-key page and the memo that keeps the same
text from being billed twice — without making a Google request; AI Chat tests transcript windowing, its ChatGPT web-query URL, and the selected-text
target-language and prompt logic without sending text over the network or opening a browser.

The `note-ios` harness runs the iOS editor's pure input rules and accessory-bar commands on macOS,
with the real engine and calculator and without UIKit or a simulator.

The Notes harness compiles the real Foundation-only model, store, merge rules and Markdown transformer.
It validates derived titles/previews, UTF-16 selections, formatting toggles and replacements,
H1/H2/H3/Text conversion, adjacent-note navigation, ASCII and Chinese-bracket checklist input,
empty-Note deletion tombstones, window-transparency persistence,
deterministic CloudKit conflict resolution and atomic persistence against a temporary archive without
opening a window, contacting iCloud or touching the user's notes file.

The Text Replacement harness compiles the real pure matcher and persisted store. It validates
case-insensitive trigger matching, bounded suffix retention, backspace behavior, conflict rejection
and bundle-scoped preference persistence without installing an event tap or observing real input.

The Settings Sync harness exercises the real coordinated JSON reader/writer against a temporary file
and validates the digest revision and file metadata guards, including sibling changes, duplicate
notifications, same-size replacements, in-place edits, missing files and retries after failed applies.

`Tools/clipboard-capture-test.swift` uses an isolated named pasteboard, never the user's general clipboard, to validate mixed image/text priority, JPEG/TIFF conversion, Finder image files, URL-only copies, invalid-image fallback, privacy markers, and snapshot stability during background decoding.

The clipboard harness likewise compiles the real `ClipboardStore.swift` and `ClipboardFilter.swift`,
including portable text/image sync snapshots and the type filter's derived link/email classifier, so
both files must keep to Foundation (plus SQLite3) and depend on no other app source. Each case drives a store rooted in a
throwaway temp directory (`ClipboardStore(directory:)`), so a run can never reach a real history.
Sync regressions verify zero writes for identical snapshots, image inode/mtime preservation on text
updates, changed/deleted blobs, bounded image caching, and local edits made during remote decoding.
Mapped snapshot checks cover atomic replacement/unlink lifetime and copying externally mutable files.
The same harness compiles `QuickClipboardPresentation.swift` (Foundation + CoreGraphics) and checks
keyset history paging beyond 1000 rows, capture during pagination, broad quick categories, deleted-entry validation, Unicode-safe previews, shared type symbols, mouse-anchored screen clamping,
and one-time shortcut transfer with custom bindings and later unbinding preserved.
`Tools/clipboard-capture-test.swift` also covers P12 files, legacy Finder filename lists, multi-file/folder copies, native file-URL pasteboard round trips, internal markers and missing-file refusal. `Tools/clipboard-test.swift` covers the additive file-reference migration, filename search, pin/reopen behavior, sync exclusion and preservation, and original-file survival on history deletion.

`Tools/quick-clipboard-test.swift` checks light/dark semantic label contrast, selection emphasis, fixed-size symbols, the fixed 276-point menu width and top-to-bottom row geometry, keyboard scroll-to-selection, three-column square image geometry and cropping, mixed-type cursor paging, Tab-only category key claims, text-only symbol removal, bounded visible row/tile creation, fixed-footer scrolling and history activation, editable web roles, numeric/marker caret fallback, empty rich-editor box anchoring and nonempty-selection rejection, the caret deadline with noncancellable readers and cancellation, caret priority, mouse fallback, cross-display coordinate conversion, below-first placement with the first row nearest the anchor and above fallback at the bottom edge, one untinted Clear glass surface containing all menu rows, borderless button click routing, the unified area shadow and 1×/2× cutout pixels for the complete menu,
native non-key panel and glass invariants, mixed image/text row geometry, centered footer filters and right-aligned history hit targets, filter dispatch and selection, spring/reversal setup, rebased dismissal after filter reflow and Reduce Motion. Image fixtures cover larger 48-point padded and rounded aspect-fit previews, untinted colors, image selection opacity, shared-cache immutability, and live image/text replacement. It creates offscreen
AppKit objects without displaying a menu or accepting visual appearance.

`Tools/quick-ai-chat-test.swift` compiles the real floating controller, panel, layout and shared
`AIChatStore` against an in-memory model transport and an empty hosted view. It covers bottom-anchored
expansion to twice the width around the composer center, compact-width restoration, dragged positions and screen clamping, native shadow enablement, Regular glass with a dark appearance and glass/host geometry, draft retention,
key and busy gates, session-scoped streaming, follow-up context, cancellation and shared history.
Two-stage checks cover initial compact expansion, first-reply expansion to the final height,
follow-up size retention, replies belonging to other sessions and New Chat reset. An offscreen
window probe checks native header dragging without posting mouse events. Model-selection fixtures cover
the chat pair, command pins, session retention, the web-search setting on the plain and tool paths.
It creates only offscreen panels and sends no network requests; appearance remains a user acceptance
step. It is included in `scripts/test-all.sh`, or run it independently with:

```sh
scripts/test-all.sh --run-case quick-ai-chat /tmp/spotter-tests
```

`Tools/openrouter-store-test.swift` compiles the real OpenRouter store against a private URLProtocol
fixture. It checks the shipped chat default, persistence of the chat pair and web-search setting, the
one-time migration of Jev-era Everyday mappings, effort and web-search request bodies, and key
revocation during catalog discovery, without network access. Run it with
`scripts/test-all.sh --run-case openrouter-store /tmp/spotter-tests`.

The custom-command harness spawns **real `/bin/zsh`** processes. Its shell-environment cases point
`ZDOTDIR` at a throwaway fixture directory (and unset `TERM_PROGRAM`), so a run can never read or write
the developer's own dotfiles. `/etc/zshrc` is still sourced for interactive shells, so the assertions
are relative — the fixture's alias resolves with `-i` and not without — rather than absolute.

## Generated data

Two Swift files are emitted by scripts and must never be hand-edited. Both download their source, so
run them online, then commit the result:

```sh
node Tools/gen-emoji.js            # -> Spotter/Plugins/EmojiSymbols/EmojiData.generated.swift
node Tools/gen-currencies.js       # -> Spotter/Plugins/CurrencyConversion/CurrencyData.generated.swift
```

`gen-currencies.js` joins two sources on the ISO code: **Frankfurter**'s currency list (the same feed
`CurrencyRateStore` fetches rates from, so the table and the rate source can't drift apart) and
**Unicode CLDR**'s `en` currency data, which supplies display names, signs and the singular/plural
noun. It reads the pinned `cldr-json` checkout rather than the host's `Intl`, whose output shifts
with the local ICU version and would make the file unreproducible.

Only unambiguous data is emitted. Anything two currencies claim — `dollars`, `pounds`, `krona` — is
left out and decided by hand in `CalcCurrency.contested`, the one currency table still written by
hand. Re-run the script when a currency is added or retired; nothing breaks in the meantime, since
an unquoted code just reports "no exchange rate".

## Working with a built-in plugin

Plugin-specific code belongs under `Spotter/Plugins/<Name>/`; the shared contract lives in
`Spotter/Plugins/Infrastructure/`. Read [plugins.md](plugins.md) for the registration contract,
performance rules and full checklist.

The repository includes a project-local skill at `.claude/skills/spotter-plugin/` (Claude Code;
invoke `/spotter-plugin`), mirrored at `.codex/skills/spotter-plugin/` (Codex; invoke
`$spotter-plugin`), to create, modify, migrate, debug, or remove a native plugin consistently. Both
directories are tracked by git, so cloning the repository on another computer brings the skill with
the source.

## Packaging a DMG

For a local Developer ID-signed and Apple-notarized DMG, first import the Release identity and store
the `spotter-notary` credentials described in [signing.md](signing.md), then run:

```sh
./build-dmg.sh            # -> build/Spotter-<version>.dmg (version from project.yml)
```

It builds a Release `Spotter.app`, verifies its Developer ID signature and Hardened Runtime,
notarizes and staples the app, then signs, notarizes and staples a DMG containing the app and an
`/Applications` symlink. Official per-channel releases (beta/stable) are built by CI — see below and
[`.github/workflows/release.yml`](../.github/workflows/release.yml).

## Signing & Gatekeeper

Debug builds sign with the same Developer ID identity as releases so TCC grants survive dev↔stable
swaps of `/Applications/Spotter.app`; `Spotter Self-Signed` is the documented fallback on a machine
without that certificate. Release builds add Hardened Runtime, a secure timestamp and Apple
notarization, so directly downloaded DMGs pass Gatekeeper.
Full credential setup, verification and migration details are in [signing.md](signing.md).

## In-app updates

`Core/UpdateStore.swift` checks GitHub Releases and installs a verified update in place. Stable and
beta builds stay on their own channels, automatic checks require explicit consent and re-check it
after the network request, and installation always requires a click. The complete feed, trust,
replacement and failure contracts are documented in [updates.md](updates.md).

## CI releases

`.github/workflows/release.yml` builds and publishes a DMG from GitHub Actions — no local machine
needed. `MARKETING_VERSION` in `project.yml` is the release version's single source of truth. Change
it, run `xcodegen generate`, commit both files, and run the repository's `spotter-release` skill
(`/spotter-release` in Claude Code, `$spotter-release` in Codex) to perform the release preflight.
Its checked-in entry point is:

```sh
scripts/release-preflight.sh --expected <x.y.z>
```

Then use the **Actions** tab (`Release` → **Run workflow**) and pick:

- **channel** — `beta` or `stable`. Beta builds `Spotter Beta.app` with its own bundle id so it can
  run beside stable; stable builds the same `Spotter.app` / `com.spotter.app1` identity a local
  Debug build produces (there is no separate dev app — see "Local builds install as the one
  Spotter.app" above). Beta gets an auto-incrementing `-beta.N` suffix (`N` = the Actions run
  number) so re-running never collides; stable ships the version as-is.

Stable releases are accepted only from the default branch. The workflow reads and validates the
numeric `x.y.z` version from `project.yml` and stops if its target tag already exists.
Every release must include committed `docs/releases/<version>.md` with concise user-facing change
bullets. Preflight and CI reject missing notes or notes without a change bullet. The workflow uses
that file as the complete GitHub Release body and verifies it before publishing the draft; the same
body appears in Spotter’s Release Notes area. The website's
offline fallback version is kept in sync by the release preflight.

The tracked release orchestrator performs context inspection, publication preflight, safe push,
stable dispatch, job-level waiting and independent downloadable-asset auditing:

```sh
scripts/release.sh context
scripts/release.sh publish <x.y.z>
scripts/release.sh audit <x.y.z>    # read-only audit of an existing stable release
```

It builds on a `macos-26` runner with Xcode 26 and publishes a GitHub Release tagged
`v<full-version>` with two assets: the DMG (`Spotter-<full-version>.dmg`) and the zip
(`Spotter-<full-version>.zip`) that the in-app updater downloads, both marked prerelease for beta.
The GitHub Release is the sole public distribution channel; the workflow does not mutate another
repository or post release announcements to an external service.

Before a release, configure the Developer ID `.p12` and App Store Connect notarization secrets listed
in [signing.md](signing.md). The workflow fails before publishing unless both the app and DMG pass
signature, Hardened Runtime, notarization, stapling and Gatekeeper checks.

## Website

`.github/workflows/website.yml` builds `website/` (Vite + React + TS) and deploys it to GitHub
Pages at `https://mmmmmmarcus.github.io/Spotter/` on every push to `main` that touches
`website/`. Enable it once via **Settings → Pages → Source = GitHub Actions**.

```sh
cd website && npm install && npm run dev     # local preview
```

The AI Chat harness covers the default-on command surface preference, saved opt-out and compact
command message metadata round trips. The Quick AI harness covers floating command session ownership,
full rendered request context, follow-ups, failures and the palette opt-out path.

The AI Chat harness additionally compiles `Spotter/Core/OpenRouterStream.swift` and covers SSE framing, Unicode, provider errors, truncation and size bounds.

### File descriptor regression

```sh
swiftc -swift-version 6 Spotter/Core/AppFileResources.swift Spotter/Core/ProcessPipe.swift \
    Tools/file-resources-test.swift -o /tmp/file-resources-test && /tmp/file-resources-test
```

Exercises repeated subprocess success and launch failure, simulated EMFILE recovery without
changing the hard limit, and 1000 diagnostic samples without descriptor growth. Limits are changed
only inside the standalone test process and restored afterwards.

### Weather refresh lifecycle regression

```sh
swiftc -swift-version 6 Spotter/Plugins/DashboardWidgets/DashboardWidgetsEngine.swift \
    Spotter/Plugins/DashboardWidgets/DashboardWeatherEngine.swift \
    Spotter/Plugins/DashboardWidgets/DashboardWeatherStore.swift \
    Tools/weather-refresh-test.swift -o /tmp/weather-refresh-test && /tmp/weather-refresh-test
```

The real store uses an injected forecast response, fake location callbacks and a temporary cache.
Tests cover the location-to-refresh feedback loop, success, retry backoff, coarse-fix jitter, a moved
place and denied authorization. This harness never contacts a provider or asks macOS for location.

### Selected text capture regression

```sh
swiftc -swift-version 6 Spotter/Core/SelectedTextReader.swift \
    Spotter/Core/SelectedTextCapture.swift \
    Spotter/Plugins/AIChat/AISpellingResponse.swift \
    Spotter/Plugins/AIChat/AISelectionReplacement.swift \
    Spotter/Core/SelectionCopyCapture.swift Tools/selected-text-capture-test.swift \
    -o /tmp/selected-text-capture-test && /tmp/selected-text-capture-test
```

Uses a private pasteboard and constructed (never posted) CGEvents to check empty Chromium selections,
asynchronous copy payloads, clipboard restoration and Hyper-safe copy modifiers.

### Screenshot text recognition

```sh
swiftc -swift-version 6 -parse-as-library Spotter/Plugins/Screenshot/ScreenshotTextLayout.swift \
    Spotter/Plugins/Screenshot/ScreenshotTextRecognizer.swift \
    Tools/screenshot-ocr-test.swift -o /tmp/screenshot-ocr-test && /tmp/screenshot-ocr-test
```

Runs the real on-device Live Text engine over rendered mixed Chinese and English: it pins the engine,
a first read with no cold model load (under 8 s; Vision's took about 27 s), at least ten of twelve
lines exact, 97% character accuracy, reading order, clean lines and an empty result for a blank capture.

### Screenshot focus regression

```sh
swiftc -swift-version 6 Spotter/Core/Theme.swift Spotter/Plugins/Note/NoteEngine.swift \
    Spotter/Core/AppLog.swift Spotter/Plugins/Screenshot/ScreenshotGeometry.swift \
    Spotter/Plugins/Screenshot/ScreenshotElementPicker.swift \
    Spotter/Plugins/Screenshot/ScreenshotCursor.swift \
    Spotter/Plugins/Screenshot/ScreenshotSelectionView.swift \
    Tools/screenshot-interaction-test.swift -o /tmp/screenshot-interaction-test
/tmp/screenshot-interaction-test
```

The real AppKit overlay is presented offscreen to verify that showing it, starting a drag and
closing it preserve keyboard focus and the active application. Constructed mouse events exercise
region selection, element-highlight clicks and Tab guards without posting input, recording the screen or writing clipboard data.
The harness is included in `scripts/test-all.sh`.


### SF Symbols CLI

`Tools/sf-symbols-test.swift` compiles the real catalog decoder, process transport and observable
search store. Fixtures verify JSON bounds, name validation, literal arguments, latest-query wins,
close cancellation, missing CLI, stderr, nonzero exits and deadlines. With SF Symbols 27+ installed,
it also runs real bounded searches and PNG/SVG exports into disposable temporary directories. It
never changes the clipboard or opens a UI. Run `scripts/test-all.sh --run-case sf-symbols /tmp/spotter-tests`
or include it in the complete harness suite.

The update harness also covers command-row selection preservation, install/check busy gates, retained
retry actions, byte fractions, unknown content lengths and rejection of stale installation progress.

## Raycast extensions

Raycast compatibility checks: `scripts/test-raycast.sh`, `scripts/test-raycast-models.sh`, and `node scripts/raycast-runtime/fixtures.mjs` (requires runtime development dependencies). The generated runtime is committed; ordinary Xcode builds do not need Node. See [Raycast extensions](raycast-extensions.md).

The full JavaScript suite includes `oauth-fixtures.mjs`, which can also run directly for OAuth URL
generation, native bridge arguments and API 2.8.2 exports. Callback state validation runs against the
real Swift parser in `test-raycast.sh`; these fixtures do not open a browser or use account secrets.

Local AI CLI path regression: `swiftc -swift-version 6 -parse-as-library Spotter/Plugins/AIChat/AIModelChoice.swift Spotter/Plugins/AIChat/LocalAIStore.swift Tools/local-ai-test.swift -o /tmp/spotter-local-ai-test && /tmp/spotter-local-ai-test`. The harness uses isolated defaults and temporary executable fixtures, and is included in `scripts/test-all.sh`.

`test-raycast-models.sh store catalog` also checks the Palette installation states, consent and
cancellation rows, action identity separation, reinstall labels, visible search errors, and bounded
command-artwork lookup in assets/root directories.

AI attachment regression: `scripts/test-all.sh --run-case ai-attachments /tmp/spotter-tests` compiles the real reader and message types. It checks SVG encodings, raster images with no text, named failures, payload persistence and document fencing. Local CLI fixtures also verify web-search flags, image arguments and temporary-file cleanup.

Quick Translate word alignment: `scripts/test-all.sh --run-case translation-alignment /tmp/spotter-tests` checks Unicode/Chinese token ranges, repeated words, bidirectional multiword mappings, invalid model indices, input budgets and the OpenRouter key gate with a fixture client.

The world-clock harness also checks row metadata across DST, fractional offsets and date boundaries.

Quick Clipboard regression covers configurable 5–12 item viewport sizes, short-screen bounds, grid rounding and scrolling beyond the configured count.

The quick-ai-chat harness covers sidebar expansion from an empty composer, switching and restoring
per-session drafts, selected/unselected session deletion and the existing streaming lifecycle.

Markdown integration fixtures (no network or model request):

```sh
scripts/test-all.sh --run-case ai-markdown /tmp/spotter-tests
```

To regenerate the pinned local renderer, run `npm --prefix Tools/AIChatMarkdown ci --ignore-scripts`,
`npm --prefix Tools/AIChatMarkdown test`, and `npm --prefix Tools/AIChatMarkdown run build`. Commit the
lockfile, generated resources and licenses together. The native harness checks the checked-in assets.

AI history grouping tests inject the calendar/clock and cover midnight, week boundaries and daylight
saving time. Quick Chat native layout tests pin the separate compact button/gap and full-width host.

Quick Clipboard regression coverage includes universal square tiles, a four-row viewport, arrow navigation, bounded view reuse, and screen-height clamping.

Navigation regression checks include unnamed menu wrappers, duplicate titles, invalid indexes and refusal of changed menu paths (`Tools/navigation-test.swift`).

### Update exit barrier and image diagnostics

`scripts/test-all.sh --run-case update-installer /tmp/spotter-tests` exercises the real process-exit
watch, timeout preservation, atomic exchange, invalid paths and unsigned replacement rejection using
only temporary fixtures. `quick-clipboard` also checks permission-denied versus missing-image
classification. Image failure logs are bounded and omit file paths/content. Screenshot interaction
tests cover the live overlay's pointer route; they do not establish real-machine Notification Center
or cross-version TCC retention.

Notes native copy/paste preserves list Markdown. Pasting a list block into an empty continued item
(or replacing its entire body) replaces that destination marker, preventing literal duplicate task,
bullet or number prefixes. Plain text, partial selections, occupied items and fenced code retain
normal paste behavior. The note-editor harness exercises native copy/readSelection with an isolated
pasteboard, binding updates and single-step undo.

Clipboard search caches related-result identities with its rows, restoring the Related Results grouping
after empty browsing and a repeated query. The semantic harness covers this cache round trip.

The Notes harness also checks ID-based folder migration, repeated title edits without filename churn,
duplicate cleanup and explicit deletion through an injected temporary Trash, stale-plan rejection,
failed Trash preservation, filename-cycle recovery and protected ID paths. It never alters real Notes
or the user's Trash.

The Raycast bridge suite (`scripts/test-raycast.sh`) also compiles `ExtensionKeepAwake.swift` and
`BackgroundTaskStore.swift`. Coffee tests launch short-lived native caffeinate children to check
countdowns, cancellation isolation, natural expiry and restored process identity. They use isolated
defaults and never run Coffee's global `killall` command.

The AI Chat harness covers adding Spelling and Pronunciation to an existing two-command list,
identity and JSON round trips, preservation of customizations, and built-in reset/delete rules.

Reasoning-effort regression coverage lives in the existing AI harnesses: `ai-chat` validates catalog
capabilities and backward-compatible command records; `openrouter-store` verifies the chat pair, streamed
request bodies, and revocation during catalog discovery; `quick-ai-chat` checks session
persistence, follow-ups and direct spelling dispatch; `local-ai` exercises real temporary CLI
processes, capability discovery and literal arguments with attachments and search. These tests do not invoke a paid model or require UI driving.

`selected-text-capture` also tests inline spelling progress, UTF-16 replacement ranges, guarded
restoration after cancellation/focus changes, stale-edit rejection and native rich-text preservation.
`quick-ai-chat` verifies exactly-once synchronous cleanup when spelling is stopped or superseded.

Fix Text tests cover the two-word scope boundary, punctuation/CJK segmentation, shipped-prompt
migration with custom settings preserved, native placeholder writes, delayed verification,
focus/selection changes, recovery, cancellation and newer edits. Copy-only guards still revalidate
through shared capture, with exactly-once cleanup. These fixtures do not invoke paid models.

Fix Text recovery tests also cover a caret collapsed to either placeholder boundary, rejection of
unrelated ranges, and diagnostics that never include selected or replacement text.

Fix Text regression coverage includes all three loading frame lengths, Unicode surrounding text,
focus/edit guards, Undo without progress frames, and cancellation/completion during an in-flight
loading paste. Command model tests cover Jev-era preset migration, inherited chat effort, new runs and session pins.
