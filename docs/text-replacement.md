# Snippets plugin

Snippets are named pieces of reusable text: searched and pasted from the palette's **Search
Snippets** screen, and — when a snippet carries an optional expansion keyword — expanded in any
text field as you type, the original Text Replacement behavior. The plugin keeps its historical
`text-replacement` identity (plugin ID, permission wiring, preference keys) so preferences,
shortcuts and stored data survive the reshape; only the model and surfaces grew.

A prefix is shared by every keyword: with prefix `@@` and keyword `gmail` on a snippet holding
`abc@gmail.com`, typing `@@gmail` immediately removes the trigger and types the snippet. Matching is
case-insensitive, while snippet text is inserted exactly as saved. A snippet without a keyword is
palette-only and never touches typing.

## The palette screen

`PluginPaletteScreenRegistration` rendered by the shared list: rows show the snippet's name over a
one-line content preview, with keyworded snippets wearing a `prefix+keyword` accessory chip. ↵
pastes into the app the palette was summoned from, ⌘↵ copies, and the ⌘K menu adds both plus a jump
to Settings. Search matches names, content and keywords.

Every snippet is also a launcher row of its own: the plugin republishes its snippets as dynamic
launcher commands (the Quicklinks pattern, `reloadDynamicCommands` on every store change), so a
snippet's name is fuzzy-searchable from the root palette and ↵ pastes it directly — the Snippets
screen remains the place to search *content* and to copy without pasting.

## Model and migration

`Snippet { id, name, content, keyword? }` decodes both its own shape and the retired
`TextReplacementRule { id, keyword, replacement }` records — a legacy rule becomes an expanding
snippet named after its keyword, in place, under the same `text-replacement.rules` defaults key.
Settings backups keep their `textReplacement.rules` field name for the same reason; old backups
import, and new backups' keywordless snippets are simply dropped by old app versions.

## Lifecycle and permission

The plugin ships enabled. The event tap only installs once at least one *keyworded* snippet exists
or the Clipboard setting **Type @@ to Open Quick History** is on (the default), and the
Accessibility grant is present; palette search and
paste never need the tap. Its registration declares Accessibility so System → Permissions lists the
dependency. `TextReplacementManager` installs a modifying session event tap only while the plugin is
enabled; ending the user session or revoking Accessibility tears down or disables the tap. A one-second health check retries after the user grants permission and revives a
system-disabled tap.

`AppCore` owns the one `TextReplacementStore` and one `TextReplacementManager`; the plugin registry's
lifecycle closures only start and stop that manager. There is no helper process, runtime bundle or
separate window.

## Matching and expansion

`TextReplacementEngine` is Foundation-only and pure, built from the keyworded snippets only. It does
not retain an input history: after each character it keeps only the longest suffix that is still a
prefix of a configured trigger. Unrelated text immediately reduces the buffer to empty. Mouse
clicks, navigation keys and modified shortcuts reset the suffix; Backspace removes one pending
character.

Keywords are case-insensitive, contain no whitespace and cannot duplicate or prefix another keyword.
That last rule makes immediate expansion deterministic — `g` and `gmail` cannot both exist because
the shorter trigger would otherwise fire before the longer one could be completed. Palette-only
snippets never conflict with anything.

Snippet content uses the same dynamic template engine as Quicklinks. Clipboard, date/time, UUID and
cursor tokens are offered by the editor; `{snippet:Name}` composes one snippet from another with a
five-level recursion bound and loop detection. Values resolve only when a snippet is copied, pasted
or expanded. Unknown or unavailable tokens remain literal rather than deleting user text.

When a trigger matches, the original key event finishes normally. On the next main-runloop turn the
manager posts one synthetic Backspace per trigger character, followed by Unicode keyboard events for
the snippet. These events carry the same source marker used by Hyper Key, so neither event tap
reacts to or rewrites them. Expansion never reads or changes the clipboard (palette copy/paste, an
explicit user action, goes through `Paster` like every other palette paste).

## The @@ Quick Clipboard trigger

The same engine optionally carries one built-in trigger, `TextReplacementEngine.quickClipboardTrigger`
(`@@`), enabled by `AppSettings.clipboardTypedTrigger` (on by default, synced as
`clipboardTypedTrigger`). It joins the viable-suffix test, so typing retained is still only a suffix
that can become a trigger. A match returns `.quickClipboard` but keeps the pending `@@`, so a snippet
using the default `@@` prefix still expands if typing continues; a third `@` does not reopen. The
typed `@@` stays in the field: `AppCore.showTypedQuickClipboard` opens Quick Clipboard History at the
caret of the frontmost non-Spotter app, any keystroke the menu does not claim (anything but Escape,
Tab, Return and arrows) closes it, and only choosing an entry posts two marked Backspaces before
`Paster`'s delayed ⌘V. Dismissal leaves the text untouched.

## Persistence and Settings

The prefix defaults to `@@`; snippets start empty. `TextReplacementStore` persists both in the
application's bundle-scoped `UserDefaults` domain under `text-replacement.prefix` and
`text-replacement.rules`. The Settings pane presents a three-column table: Trigger (the full
prefix + keyword), Original Text, and Actions (edit/delete). A missing keyword displays a dash with
a palette-only explanation on hover. Content previews use up to two lines with the snippet's name
below in secondary text; hovering reveals the complete text. The Add button sits below the table on
the right. The editor retains name, multiline content up to 10,000 characters and optional keyword;
the shared expansion prefix remains in its own section. The Accessibility callout appears only when
a keyworded snippet actually needs it.

## Testing

Run the standalone harness without installing an event tap:

```sh
swiftc -swift-version 6 Spotter/Plugins/TextReplacement/TextReplacementEngine.swift \
    Spotter/Plugins/TextReplacement/TextReplacementStore.swift Tools/text-replacement-test.swift \
    -o /tmp/text-replacement-test && /tmp/text-replacement-test
```
