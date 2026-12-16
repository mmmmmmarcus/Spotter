# Hotkeys (in-house, zero dependencies)

Persistence keys are rename-stable by design: a plugin's display name may change while its
`PluginID` raw value must not change, so existing bindings survive display-name changes.

`Core/HotKey/` holds:

- `KeyShortcut` — Sendable model, Carbon keycode + modifiers, layout-aware glyphs via `UCKeyTranslate`.
- `HotKeyBinding` — the persisted binding enum; a `.combo` case encodes as the bare `KeyShortcut`
  record so every pre-double-tap binding and backup still reads.
- `HotKeyCenter` — the Carbon `RegisterEventHotKey` layer, pausable.
- `DoubleTapDetector` / `DoubleTapModifier` — pure, clock-injected recognition of "tap a lone
  modifier twice" (both compile into `Tools/hotkey-test.swift`).
- `DoubleTapMonitor` — the listen-only event tap that feeds it, installed only while something is bound.
- `HyperKey` / `HyperKeyTap` / `HyperKeyHoldMachine` — the Hyper Key: an HID-level Caps Lock remap
  owned by `AppCore.hyperKeyTap`, released in `applicationWillTerminate`, configured in General
  Settings and synced as four settings fields (`hyperKey`, `hyperKeyIncludesShift`,
  `hyperKeyQuickPress`, `hyperKeyReplacesGlyph`). It deliberately keeps running while the recorder
  pauses Carbon, because the recorder relies on the tap's rewritten flags to capture Hyper shortcuts.

`HotKeyManager` owns them all: persistence, conflict lookup, and dispatch.

## Two engines, one binding

A `HotKeyBinding` is either a `.combo` (a Carbon registration) or a `.doubleTap` of ⌘/⌃/⌥/⇧ — Carbon
cannot register a modifier-only shortcut at all, so double-taps run through an event tap instead. Both
kinds share conflict detection (comparing whole bindings, so two actions can never claim the same
modifier) and both render through `HotKeyBinding.keycaps`, which is why a double-tap shows as its
doubled glyph everywhere a combo shows its caps.

A tap fires on the second *release*, so the modifier is already up when the action runs — the palette
never opens with a phantom ⌘ held. A press longer than 0.25 s, a gap over 0.30 s, a second modifier
joining, or any key/click in between all cancel it. Caps Lock is deliberately excluded (it belongs to
the Hyper Key) and so is `fn`, which isn't a real modifier on every keyboard.

## The Hyper Key reads press and release from the event, never by toggling

`HyperKeyTap` owns the `CGEventTap`, the Caps Lock HID remap and the IOKit connection.
Every decision it makes — is the chord held, does this release fire Quick Press, which flags get
OR'd in and which scrubbed — lives in the pure, Foundation-only `HyperKeyHoldMachine`, driven by
`Tools/hotkey-test.swift` with a virtual clock.

A `flagsChanged` does not say in its *type* whether the key went down or up, so the tap used to
infer direction by flipping a bool on each transition. That has no ground truth: one missed or
duplicated event inverts the machine, and nothing re-synchronises it for the rest of the session —
every later press reads as a release, the chord is never applied, and no Hyper shortcut fires. A
`.tapDisabledByTimeout` mid-hold guaranteed exactly that, because re-enabling the tap dropped the
half-tracked hold while the key was still physically down, so the following release was read as a
press.

A `flagsChanged` *does* say it in its flags. Alongside the generic ⌃⌥⇧⌘ masks, a real modifier
press carries the `NX_DEVICE…KEYMASK` device bit of the one physical key involved
(`HyperKeyDeviceFlag`), and that bit stays set for exactly as long as the key is down. Each of the
four selectable keys is a right-side modifier with its own bit, so the direction is read straight
out of the event the tap is already holding — unlike `CGEventSource.keyState`, which races the
release. Caps Lock is unaffected: its F18 remap arrives as `keyDown`/`keyUp`, which self-describe.

Two fallbacks keep that from becoming a new failure mode. A key with no bit to read, and a keyboard
whose bit has never once been seen set, both keep the old toggle semantics — a bit that is always
clear is no evidence of a release. The first press that *does* carry the bit switches that key to
ground truth permanently.

A tap interruption no longer cancels the hold; it marks it unverified, and the next event re-derives
it from that event's own flags, so a release delivered into the blackout is noticed by the next
keystroke rather than leaving the chord stuck on. Only a session switch (another session owns the
keyboard) and a key change drop the hold outright. A hold adopted mid-press this way can never fire
Quick Press, since nothing is known about what happened while the tap was off.

## An unbound Hyper combo keeps the key's own modifier

When the Hyper key is a right-side modifier, only combos Spotter acts on get the chord. On each key
press during a hold, the tap asks `HotKeyManager.claimsHyperCombo` whether the ⌃⌥(⇧)⌘ combo is a live
Carbon registration; if not, the event passes through untouched, so Right ⌘ + ↵ reaches the
frontmost app as plain ⌘↵. The pure `HyperKeyComboRouter` remembers each key's route so its repeats
and release follow its press. While a recorder is capturing every combo is claimed, since an unbound
combo is exactly what it records. Modifier `flagsChanged` events still carry the chord. Caps Lock
stays a full Hyper key: it has no ordinary modifier to fall back to, so its combos always get the
chord for any app that listens for them.

The subsystem logs to Diagnostics under `hyper-key`: tap installed, tap creation refused for a
missing Accessibility grant, the grant being revoked under a live tap, either kind of system
disable, each re-enable, and a hold corrected from ground truth. Those are lifecycle transitions
only — this tap sees every keystroke on the Mac, so no key code, character, modifier or anything
else about what was typed is ever written, and nothing is logged on the passthrough path.

## Transient keys

`holdTransientKey(id:shortcut:onKeyDown:)` claims a bare system key for as long as a short-lived
surface is on screen — the screenshot preview thumbnail's Return, whose panel never becomes key, and
Escape, Space and Tab while a capture selection is up. Screenshot panels deliberately never take
keyboard focus, so menu-bar menus retain their focus across modifier-key changes. A transient key is deliberately *not* a
binding: nothing persists, it never appears in Settings, it takes no part in conflict detection, and
the caller must release it. Carbon consumes the key while it is held, so hold one only while its
surface is actually visible, and release it on every dismissal path. The recorder's pause covers
transient keys too, so recording a shortcut can never fire one.

## Persistence

Shortcuts persist as JSON strings under `KeyboardShortcuts_<name>` UserDefaults keys — a **legacy
format** from the removed KeyboardShortcuts package, kept so old bindings survive. The App Launcher
holds two independent actions, `togglePalette` and `togglePaletteBackup`, dispatching to the same
toggle — either binding summons the palette, and shared conflict detection keeps them off the same
shortcut. The set of bound
bundle IDs lives in `boundAppBundleIDs` and is re-registered on launch. System Settings panes use
`boundPaneBundleIDs`; custom commands use their stable UUIDs in `boundCustomCommandIDs`, and
quicklinks theirs in `boundQuicklinkIDs`. Built-in
plugins expose stable `PluginActionKey` values through `PluginRegistry`; new keys use the
`plugin.<plugin-id>.<action-id>` namespace while migrated actions may retain legacy defaults keys.

**Settings ▸ Shortcuts is the only pane that records a global shortcut.** Summon bindings live
in Global Shortcuts; plugin commands appear under their owner's heading. Plugin Settings pages do
not duplicate those recorders. Each binding retains its `KeyboardShortcuts_<name>` defaults key.

The deliberate exceptions are recorders that configure *the row's own item* rather than duplicate a
global setting, and they stay where the item is edited: an AI command's editor sheet, the Built-in
Commands card and the custom-command rows.

**Every launcher row that can be bound, is.** A row in Settings ▸ Shortcuts shows a recorder exactly
when `AppEntry.hotKeyAction` resolves, and each command kind resolves through its own case:

| Row | Action | Key |
| --- | --- | --- |
| A plugin's command | `.plugin(PluginActionKey)` | `plugin.<plugin-id>.<action-id>` |
| A custom command | `.customCommand(id:)` | `customCommandHotkey.<uuid>` |
| A quicklink | `.quicklink(id:)` | `quicklinkHotkey.<uuid>` |
| An AI command | `.aiCommand(id:)` | `aiCommandHotkey.<uuid>`, or the shipped command's own key |
| Spotter's own built-ins | `.builtInCommand(CommandID)` | `builtInCommandHotkey.<slug>` |

`CommandID` owns the identity and metadata of the built-ins and lives in its own `Core/CommandID.swift`
so the command-to-shortcut mapping compiles into `Tools/commands-test.swift` without dragging
`AppEntry` in; `CommandRegistry` only turns those into launcher entries. The harness pins the slugs,
because a collision would silently make two commands share one binding and a rename would unbind
whatever the user had set. Unlike the per-item kinds, the built-in set is fixed and fully known at
launch, so it needs no bound-ID index — every case is simply registered, and `register` no-ops
without a saved shortcut.

The three per-item kinds are indexed because they can disappear: on launch a binding whose custom
command, quicklink or AI command no longer exists is deleted rather than re-registered, and deleting
one from the UI drops its binding, favorite, alias and learned ranking in the same step. AI commands
are the one kind where the key is not derived from the UUID alone: the two Spotter ships resolve to
`KeyboardShortcuts_plugin.selection-tools.define` / `.grammar`, the keys they held as Selection Tools
actions, so an existing Define or Grammar binding survives becoming an AI command with no migration
at all. Every live command is registered at launch rather than only the indexed ones, since those two
bindings predate the index.

A plugin action with no registered handler makes registry dispatch a no-op while preserving the Carbon registration and saved
binding. Re-enabling resumes the action without creating plugin-specific branches in `HotKeyManager`.
Plugins with several commands expose a stable action key per command, so each can be bound directly.
Screenshot's `Capture Screenshot` action seeds Option-Z exactly once on a fresh install. The seed
marker is separate from the binding so a later clear remains unbound instead of returning after
relaunch; an existing Spotter conflict prevents the seed rather than stealing another action's key.
Carbon registration failures are mirrored to Diagnostics with the action's stable defaults key and
OSStatus. The saved shortcut remains visible so user intent is not discarded, but the failure is no
longer silent when another process or the system refuses the global combination.
Search registers Search Selected Text, and Translate registers Translate and Translate Selected Text.
All three persist under the `plugin.selection-tools.*` defaults namespace: Translate was split out of
Selection Tools in Sep 2026 and its two actions kept their original keys explicitly, so an existing
Hyper + T stays bound to the action it was recorded for. They intentionally ship unbound; users
record Hyper + S/T in Settings → Shortcuts, using the same recorder, conflict detection and Carbon
registration as every other plugin action.

The `com.spotter.app1` identity migration has a bounded second pass for those two Translate keys.
Some Macs had already recorded the original migration marker before their legacy domain received the
binding; the repair copies only a missing Translate shortcut, never overwrites a current value, and
keeps it through authoritative Settings Sync reloads from older writers. Current snapshots carry a
migration marker, so deliberately unbinding it in a current build remains authoritative.

## The Shortcuts pane is one table

`Features/Settings/ShortcutsSettingsView.swift` is the one Settings pane that is not a
`SettingsPane`, and the reason is laziness: its rows are every application, System Settings pane and
command on the Mac, and a grouped `Form` is not a lazy container. It is **one `List`** instead —
lazy, so only the visible rows are realized — with an ordinary foldable row per heading:

| Section | Rows |
| --- | --- |
| Global Shortcuts | the two summon bindings (`.togglePalette`, `.togglePaletteBackup`) |
| Applications | every application `AppIndex` knows |
| System Settings | every settings pane |
| Commands | one sub-heading per publisher: Spotter, System, Custom Commands, then each plugin |

The summon shortcuts used to sit in a hugging `Form` *above* a separately bordered scrolling list, so
the user scrolled inside a box inside the pane and the search field reached only the lower half. They
are now that `List`'s first section, the box is gone (`.scrollContentBackground(.hidden)`, so the
table sits directly on the pane), and **one search field filters the whole table** — summon
shortcuts included, matched with the same `FuzzyMatch` scorer the launcher rows use, so one query
means one thing everywhere in it. The field lives in the `VStack` **above** the `List`, not in it,
so it never scrolls away. Headings stay foldable with their counts, and a typed query still
overrides every fold.

All headings use the same non-pinned row layout, without native section-header backgrounds or
separators. The summon rows carry command/keyboard icons and reserve the leading visibility column
(`Theme.Size.shortcutRowIcon`, `Theme.Size.shortcutVisibilityControl`) so their names and recorders
land at the same x as every launcher row's. Fold state stays device-local under
`shortcuts.collapsedGroups`, and nothing about the bindings themselves moved: every one keeps its
`KeyboardShortcuts_<name>` defaults key, and a row shows a recorder exactly when
`AppEntry.hotKeyAction` resolves.

## Recorder

The settings recorder (`Features/Settings/ShortcutRecorder.swift`) is deliberately **not** a focusable
control: the active recorder is `HotKeyManager.recordingAction` state, and keys are captured by local
NSEvent monitors while all Carbon registrations are paused.

Every recorder is a fixed 120×24-point field. Unbound and recording-with-no-input states show no
placeholder; clicking activates capture and the accent border marks that state. Held modifiers
appear live, and a completed binding shows keycaps. Wide bindings fall back to compact text inside
the same field. A conflict shows a warning icon with the owner in its tooltip and accessibility
label rather than a sentence inside the field. Escape, Delete, outside-click cancellation,
double-tap recording and conflict validation retain their existing behavior.

Alias and Hotkey fields sit eight points apart. Launcher-row visibility checkboxes precede the
icon; unchecked rows have desaturated icons and faded content, while their checkbox remains fully
visible and editable. Unchecking a row also silences its shortcut (owner decision, Dec 2026): the
saved binding and favorite are preserved and the key is released to other apps until the row is
checked again. Global summon rows reserve the same leading columns.

## Quick Clipboard History default

Quick Clipboard History owns the shipped ⌃⌘Z default. `ClipboardShortcutMigration` runs in Clipboard's
`onStart`, before hotkey registration, and transfers the full-history binding only when it is exactly
⌃⌘Z and the quick action is unbound. Existing custom shortcuts are preserved. Its one-time marker and
`HotKeyManager`'s default-seeding marker prevent later changes or deliberate unbinding from being undone.
The stable legacy full-history key is retained for settings, backup and sync compatibility.

Sync snapshots include the writer’s complete `pluginActionIDs` catalog. Missing bindings clear only
actions in that catalog; legacy files without it update explicit bindings and preserve absent ones.
This prevents an older writer from erasing Quick Clipboard History after its one-time default seed.

Built-in AI commands seed Hyper+F for Fix Text and Hyper+P for Pronunciation, using the current
Include Shift preference. They share the one-time, conflict-aware default seeding used by plugin
actions; existing bindings and deliberate later unbinding are preserved.

The spelling shortcut migrates once from Hyper+W to Hyper+F when the destination is free.
It keeps the existing Hyper modifier set and never overwrites another binding or a custom shortcut.
Startup shortcut migration runs after the initial settings-sync read, so an older synced snapshot
cannot immediately restore the retired default; the migrated binding is then saved through normal sync.
