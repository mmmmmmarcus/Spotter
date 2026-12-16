# AI Chat

AI Chat uses Quick AI Chat as its only conversation surface. The launcher commands, ⌥Space,
AI commands other than Fix Text, running-task rows and the launcher's Ask AI fallback open the floating panel.

Fix Selected Text (Hyper+F) corrects spelling for one or two words, and grammar, spelling and
punctuation for longer selections. Word boundaries use Foundation's native segmentation, including
CJK text. It preserves meaning, language and tone and returns only replacement text. The existing
spelling command UUID and shortcut key remain stable. Its unchanged legacy prompt upgrades; custom
prompts, model and effort pins survive. Fresh or reset Fix Text commands use `google/gemini-3.5-flash-lite`
with Minimal effort; other built-in defaults are unchanged. A Fix Text set to **Chat Model** uses the chat model and effort.

The command cycles `{Fixing.}`, `{Fixing..}` and `{Fixing...}` every 650 ms inside a verifiable editable
selection, then replaces it with the complete
answer. It opens no chat or progress Toast; failures show an error Toast after attempting restoration. Diagnostics record guard states, text lengths and selection ranges without text contents. Partial,
empty, oversized, wrapped or cancelled answers never replace text. It uses no tools or web search.

`AISelectionReplacement` captures the control, UTF-16 range and full document text. External editors
use native paste and native keyboard selection of the current placeholder range, with bounded
asynchronous confirmation of the full value and range. AX range setters are deliberately not trusted:
Figma can acknowledge one without moving its canvas selection. A caret collapsed to either boundary of the placeholder is reselected with native arrow keys; unrelated ranges remain rejected. Every write rechecks the captured
control and document; only the selected range changes. Spotter Notes retains its attributed-text path
and excludes temporary progress/restoration from Undo. Progress writes stop on focus or document changes;
completion waits for an in-flight progress write, and cancellation restores only after it settles.

Copy-only editors without a verifiable full document keep their original selection until the complete
correction arrives. They revalidate through the shared AX/copy capture path, checking process,
control/window, any available range/marker, and intervening keyboard/mouse activity. The passive
request-scoped monitors retain no keys or text. No status Toast is used on this path either.

A newer invocation waits for preceding writes and immediate restoration to settle. Cancellation or
failure restores the original only while the placeholder and document still match. External editors
that cannot receive background writes defer restoration until their app becomes active again,
without stealing focus or pasting into a different control. AppCore owns these recovery tasks;
changed or closed documents discard the recovery. Pronunciation and other commands still use chat.
⌘↵ with a typed launcher query opens a new conversation and sends it. The main Palette no longer
contains a chat mode, composer, history list or chat actions menu; Tab cycles Apps, Clipboard and Emoji.
The launcher's Send to ChatGPT fallback remains a separate browser handoff.

The compact input has a separate 32-point circular clock button on its right, matching its glass
and vertical gradient. It opens up to ten recent nonempty sessions as a vertical stack of independent
32-point capsules above the input, with 8-point gaps. The picker is as wide as the expanded chat.
Selecting a capsule replaces the picker with its conversation at the same width and grows upward
to the full conversation height. There is no sidebar or date grouping. Short screens scroll the pills.
The expanded header has a draggable area followed by History, New Chat and Close on the right.
Session switching preserves per-session unsent drafts and attachments; the picker retains Copy and
Delete in each capsule's context menu. A capsule reads its session title: an ordinary conversation's
first message, or for an AI command conversation the command name and its selected text, such as
"Grammar Check: Transcribe the…" (the selection collapsed and capped at 40 characters by
`AIChatEngine.sessionTitle(for:commandLabel:)`; a legacy session with no recorded selection shows the
command name alone). Opening history never creates a blank session. History remains
in existing backup/sync data, while drafts remain local in-memory state.

**Spotter remembers the ten most recent conversations and forgets the rest** (owner decision, Nov
2026). `AIChatEngine.historyLimit` is the one constant and `AIChatEngine.retainedSessions` the one
rule, pure and pinned by `Tools/ai-chat-test.swift`. Recency is `startedAt` — the key History already
sorts by, since turns carry no timestamp — so the conversations that go are the ones at the far end
of the picker. Only sessions with messages count; a blank session is not a conversation. The store's
current session and the one awaiting a reply take their slots first and are never pruned, whatever
their age. `AIChatStore` applies the cap wherever the set can grow: when a session's first turn makes
it a conversation, and in `replace(sessions:currentID:)`, the path every backup restore and sync
reload takes — which also keeps the conversation open on this Mac when the incoming file still
carries it. Conversations live in memory and in the trusted backup/sync file only, so pruning is the
deletion: the change to `sessions` schedules a sync save, and a reload that trimmed an oversized file
writes the capped result straight back. A pruned session's saved failure leaves the request ledger
with it. There is no setting and no undo.

AI Chat is an always-available system feature, shown in the Settings sidebar as **AI Chat &
Command**, but remains inert without an OpenRouter API key — the key is the gate and lives on that
same pane's **AI (OpenRouter)** card, moved there from General in 1.6.0 so the gate sits with the
feature it gates (entering or syncing a key is the consent act). The field is titled **Open Router API key**
and carries no example or standing explanatory text. Checking progress and validation results still
appear below it. The key remains included in settings backups and sync. AI Chat also owns **AI commands**, the prompts that run on
selected text; Spotter ships Define Selected Text, Check Selected Text Grammar, Fix Selected Text, and Get Selected Text Pronunciation.
Google-powered translation lives in the [Translate](translate.md) plugin. Its implementation lives in
`Spotter/Plugins/AIChat/` so it can reuse the registry's Settings, command, permission and shortcut
plumbing without being presented as an optional plugin.

## Files

| File | Role |
| --- | --- |
| `AIChatTypes.swift` | Foundation-only, pure: portable message/session models, derived session title, the request status vocabulary, the ten-conversation history cap, system prompt, transcript windowing and ChatGPT web URL. |
| `AIChatStore.swift` | The conversation, the one in-flight request, and failure state. |
| `AIModelChoice.swift` | Pure Foundation model/effort pair, the shipped chat default, supported-effort validation and the decode-only Jev-era mappings used for migration. |
| `AIChatSelectionPrompts.swift` | Foundation-only: the prompts the shipped AI commands start with. |
| `AICommand.swift` | Foundation-only, pure: the AI command record, built-in identity, `{selection}` substitution and list repair. |
| `AICommandStore.swift` | Foundation + Combine: the saved commands, their validation and the upgrade from the old prompt/model keys. |
| `AIChatLink.swift` | Foundation-only URL policy and Codex file/line reference normalization. |
| `AIChatPlugin.swift` | Registration and floating conversation entry points. |
| `AIChatView.swift` | The floating transcript and message rows. |
| `QuickAIChatController.swift` | AppCore-owned floating chat, composer state, focus and frame changes. |
| `QuickAIChatPanel.swift` | A native Liquid Glass panel with an invisible header drag area. |
| `QuickAIChatView.swift` | Compact composer and expanded conversation using the shared `AIChatTranscriptView`. |
| `QuickAIChatLayout.swift` | Pure Foundation + CoreGraphics placement and bottom-anchored expansion. |
| `AIChatMarkdownView.swift` | Transparent, self-sizing WebKit Markdown view and explicit link/copy bridge. |
| `AIChatSettingsView.swift` | Provider configuration, the chat model/effort and web search, and AI command editors. |

`Core/OpenRouterModelCatalog.swift` is Foundation-only and pure too: it turns the `/models` payload
into the brand → model menus.

`Tools/ai-chat-test.swift` compiles `AIChatTypes.swift`,
`AIModelChoice.swift`, `AIChatSelectionPrompts.swift`, `AICommand.swift`, `AICommandStore.swift` and
`Core/OpenRouterModelCatalog.swift` standalone, so these stay free of AppKit and SwiftUI. The
network lives in `OpenRouterStore`, never in any pure source.

## Quick AI Chat

**⌥Space** toggles Quick AI Chat, also available as the AI Chat launcher command and its one
configurable action in Settings → Shortcuts (persisted under the historical `ai-chat.quick-chat` id).
A second `ai-chat.open` action once opened the same window; a binding left on it is moved onto this
one once, replacing only an unchanged ⌥Space, and the old key is removed. The default is seeded once if unbound and conflict-free; existing shortcuts
and deliberate unbinding are preserved. Older settings snapshots that do not know this action
cannot erase it.

This is an owner-requested independent floating surface, owned by `AppCore` through
`QuickAIChatController`. It opens centered near the bottom of the cursor's display, 20 points above
the visible frame's bottom edge, so a bottom Dock stays clear. One native Regular Liquid Glass
surface contains a roughly 314-point-wide, 32-point-high composer labelled **Ask Spotter** (half the
palette width — 1.5 × `quickAIWidth`, owner decision, Dec 2026 — and half its compact height). Return
sends. Expansion has two stages: accepting the first prompt widens it to 418 points (`quickAIWidth * 2`) and opens a 220-point waiting conversation; the
first nonempty assistant text expands directly to the final 475-point height. Further tokens and
follow-ups scroll without changing the size. New Chat restores the 314-point compact width when history is closed. Closing
and reopening retains the attained stage. Replies for another session cannot resize this window.
After a drag, expansion preserves the current horizontal center and bottom position, clamped to fit
the visible screen. SwiftUI never owns the window frame. Compact glass corners use half-height
circular ends; expanded corners use a 26-point continuous radius. The native WindowServer shadow is
invalidated as the glass resizes. The panel has no extra handle strip. Its Siri-inspired backdrop
fades evenly from black to 35% black opacity from top to bottom while compact; after expansion it
keeps the reading area dark and fades to the same 35% opacity near the bottom. Regular glass gives
the background stronger native blur. The surface is always dark (owner decision, Nov 2026):
`Theme.QuickAI` pins the panel to the dark appearance, so the compact box and the expanded sheet are
black with light text in both system appearances and a system change does not restyle an open
panel. There is no light variant; replies inherit the panel's appearance, so their Markdown always
renders with the dark palette.

The expanded view uses `AIChatTranscriptView`: user bubbles, Markdown,
streaming line reveal, errors and follow-to-bottom behavior. Before the first reply,
the 120-point transcript starts at the submitted prompt without a top fade or automatic bottom scroll. A bottom composer supports
follow-ups and Stop inside a native regular Liquid Glass capsule, with no solid fill or custom border.
History, Close and New Chat use tinted native interactive circular glass, with equal 12-point top and side insets, matching the composer’s outer side and bottom padding. The close button appears to the right of New Chat in expanded mode; the compact
composer has no close button. Escape, ⌘W and the shortcut can hide either state; closing
keeps the conversation and unsent draft in memory for the next summon. It stays visible on click-away,
and the shortcut refocuses it when it is not key. New Chat (⌘N) returns to a fresh input while
keeping the previous conversation in the shared history. The blank header region to the left of History, New Chat and Close uses native window dragging without a visible
handle. The buttons, transcript and composer keep their own click and text-selection behavior. Reduce Motion disables frame animation.

Quick Chat uses `AIChatStore`, OpenRouter settings, the key gate and the single in-flight request gate.
Quick Chat selects the current session in the shared history; every request,
partial reply and failure remains scoped to the session that asked. Rejected sends keep the draft.
Conversations use the existing trusted history backup/sync; window state and unsent drafts are
process-local and are not synced. Closing does not cancel an answer: background tasks can return to
the floating conversation. Screenshot's Hide Spotter path also hides this panel.

**AI Chat is ordinary chat only** (owner decision, Nov 2026): MCP servers and the Cua computer-use
integration were removed to simplify AI Chat. Requests send no tool definitions, so there is no tool
configuration, tool-call confirmation or tool activity. The retired `ai-chat.mcp-configuration` and
`ai-chat.tools-consent` defaults are simply no longer read.

## Choosing a model

Every request uses a model and optional reasoning effort the user chose explicitly; Spotter never
classifies a prompt to pick one (Jev automatic selection was removed, owner decision, Nov 2026).

### The chat model

Settings → AI Chat & Command → **Chat** holds the chat **Model**, its **Thinking effort** (shown only
when the catalog offers levels for that model) and **Web Search**. Quick AI Chat turns, the launcher's
Ask fallback and every AI command set to **Chat Model** use this pair. Fresh installations use Codex
CLI `gpt-6-luna` with Low effort. Choosing a different model resets the effort to Model Default,
since supported levels differ per model. `OpenRouterStore` owns the pair (`openrouter.chat-model`,
`openrouter.chat-effort`, where an empty string records Model Default) and it rides trusted
backup/sync as `openRouterChatModel` / `openRouterChatEffort`.

A conversation records the pair its first turn used (`AIChatSession.selectedModel` /
`selectedEffort`) and keeps it for follow-ups, so changing the chat model affects new conversations,
not one already under way. Sessions from before that field follow the model their replies recorded.

**Upgrading from Jev.** On the first launch after the upgrade, `OpenRouterStore` reads the saved
Everyday / Professional / Deep Reasoning mappings (`openrouter.ai-routing`) once: the Everyday pair,
which answered every turn Jev did not classify, becomes the chat model and effort, and the key is
removed. An install that never saved mappings keeps its saved chat model with the model's default
effort, or gets the shipped default. The mappings are handed to `AICommandStore` (wired in
`AppCore.init`), which resolves every command that pinned a category to that category's configured
model and effort and persists the concrete pair; an unset tier, or a command left on **Automatic
(Jev)**, follows the chat model. A Jev-era backup or sync file resolves the same way against its own
`aiRouting`, and its Everyday pair is applied as the chat model; a file without `aiRouting` uses its
`openRouterChatModel` / `openRouterChatEffort`, and a file without either leaves the local choice
alone. Old replies' optional `routing` metadata still decodes and is preserved on re-encode, but new
replies carry none and no model caption is shown.

### Web search

One Settings switch, **Web Search**, applies to every chat turn — Quick AI conversations and AI
command conversations alike — and ships off. When on, OpenRouter requests carry the Exa-backed `web`
plugin (`plugins: [{id: "web", max_results: 5}]`), Codex runs with `web_search="live"` and Claude CLI
is allowed only its `WebSearch` tool. It rides the same key and the same consented provider — no new
network surface — but each search adds a per-request charge, which is why it is off by default.
Fix Text never searches. Stored as `openrouter.web-search`; synced as `openRouterWebSearch`.

### Manual selection

The chat model and every AI command pick from a two-level menu — brand, then model — rather than a
typed identifier: OpenRouter publishes hundreds of models across dozens of vendors, which is a list
to browse, not a string to remember. A command's menu also carries **Chat Model**, which is the command
following the chat model and its effort instead of pinning one of its own; the shipped commands pin
`anthropic/claude-haiku-4.5`, the fast class their first answer has always used.
Opening Settings → AI Chat & Command reloads the catalog from
`https://openrouter.ai/api/v1/models` so the menu is what the provider offers right now; a Reload
button forces it, and the result is cached for 15 minutes and never persisted, so no stale list
outlives the app.

`OpenRouterModelCatalog` groups by the id's vendor prefix, strips the brand from the entry's
`"Anthropic: Claude Sonnet 5"` name, drops models that can't answer in text, orders brands
alphabetically and each brand's models newest first. The stored value is still the plain model id,
so existing settings, backups and sync are unchanged. A stored model the live catalog doesn't carry
— an older pick, or one OpenRouter has withdrawn — stays selected and stays selectable in a
**Current** section at the top of the menu, so nothing is silently rewritten. A command pinned to a
model the user's key can no longer reach therefore keeps that choice: its editor still names it, the
request still asks for it, and if OpenRouter refuses, the reply is a status row carrying OpenRouter's
own message. A pinned model offers its own Thinking effort; a command on Chat Model has none of its
own. The pair is resolved at invocation, so a later edit affects the next run, while an active request
and an existing command conversation keep their captured pair.

The list is fetched only once a key exists: the key remains the gate, an absent key clears the
catalog, and the request itself is unauthenticated and carries nothing about this Mac or its
conversations — it reads the same public catalog anyone can. It rides the same cacheless session as
every other OpenRouter call.

## Reply formatting

Codex `exec --json` wraps the answer in `item.completed` / `agent_message.text`; Spotter retains
that text verbatim and keeps commentary and tool/command logs out of the reply. Formatting follows
CommonMark plus the tables, task lists, strikethrough and local file links used by Codex's CLI renderer.

`AIChatMarkdownText` uses a transparent, self-sizing `WKWebView` with a nonpersistent data store.
The bundled markdown-it parser handles headings (ATX and setext), nested lists/quotes, task lists,
hard/soft breaks, reference links, bare URLs, inline emphasis/code, escaped pipes, tables and fenced
or indented code. highlight.js renders code syntax; code blocks have language labels and Copy.
KaTeX renders inline/display mathematics and Mermaid renders complete diagram fences after streaming
finishes; invalid diagrams retain readable source. Footnotes link within the containing transcript.
All scripts, styles and fonts are bundled locally, with pinned dependencies and licenses in
`Resources/AIChatMarkdown`; there is no CDN or automatic rendering request.

Links are visibly underlined and dispatched explicitly through the native bridge. HTTP(S) and email
links open the system handler. Codex file references resolve relative to the dedicated CLI workspace,
including `:line[:column]` and `#Lline` suffixes; Xcode/VS Code/Cursor receive line numbers when they
are the associated editor, otherwise Finder reveals the file. Unsupported schemes are not dispatched.
Image Markdown becomes an explicit Open Image link, matching the CLI's text-oriented output without
silently fetching remote resources. Raw HTML is escaped, KaTeX trust is off and Mermaid uses strict
mode; the page CSP disallows network connections, frames and image requests. User turns stay literal.

Streaming updates are throttled to 40 ms with the latest text, and newly added vertical space reveals
over 140 ms unless Reduce Motion is enabled. ResizeObserver reports the actual document height as
text, diagrams, fonts or window width change. A renderer failure falls back to selectable raw text.
Text selection spans the whole answer; code Copy preserves its source, and the history picker can
copy the raw conversation. `Tools/ai-markdown-test.swift` exercises actual bundled assets in WebKit,
including clickable link and copy events, rich blocks, CSP, resizing and incomplete streamed fences.
`Tools/AIChatMarkdown/test.mjs` additionally pins parser edge cases when rebuilding the assets.

## Interaction

- **↵ or ⌘↵ sends to Spotter AI** and clears the field after the request is accepted; the reply
  appends when it lands. While a reply is in flight the footer pill reads "Thinking…" and a pulsing
  status row sits under the transcript. Those words come from `AIChatEngine.waitingStatus`, the one
  status vocabulary the pill, the transcript row and the background-task row all read.
- **Send to ChatGPT** (⌘K, shown only when the composer holds a draft) opens an encoded `q` query in
  the default browser. Spotter dismisses without appending the prompt to its own transcript; ChatGPT
  owns the new web session, account and request. Like every other row in that menu it is reachable by
  Actions type-ahead, and the draft is sampled when the menu opens — which is exactly when palette
  input freezes, so the search field keeps first responder and the sampled text cannot go stale.
- The transcript keeps the newest content pinned to the bottom, user turns render as right-aligned
  bubbles (`chatBubble` radius, `controlSurface` fill), assistant turns as unadorned leading result
  text without an icon, and everything is text-selectable.
- **⌘K**: Stop Waiting (while in flight), Send to ChatGPT (with a draft), Copy Last Reply, Copy
  Conversation, New Session, Delete Session, and AI Chat Settings… Delete Session uses the shared
  in-palette confirmation card with Cancel selected first.
- **Esc** backs out to the launcher (the standard ladder); the conversation survives, and re-entering
  chat resumes it. An in-flight request appears there as an indeterminate background task **titled
  with the conversation** — `AIChatSession.title`, so an override (a selected-text action) wins and
  everything else derives from the first user turn — and subtitled with its status: `Thinking…` while
  in flight, `Reply ready.` on success, OpenRouter's own message on failure. Several finished AI rows
  are therefore told apart by the questions that made them. A send always appends the user turn
  before the row is titled, so the untitled fallback (`New Session`) is unreachable in practice;
  success or failure remains dismissible while Stop Waiting discards the row. In a transcript ↑/↓
  do nothing because messages are not selectable rows; on the fresh-session History surface they
  navigate conversations.
- `AIChatMode` is a core `PaletteMode` (like Emoji) rather than a `PluginPaletteList` screen: a
  conversation flow is not a filter-a-list interaction, and the emoji grid is the precedent for a
  mode with its own body view while the plugin carries the launcher command and the
  shortcut.

## AI commands

An **AI command** is a name, a prompt, a shortcut and a model choice. The prompt is a template:
`{selection}` — the same single-brace shape a quicklink's `{argument}` uses — is where the selected
text lands. Running one captures the selection through the `AppCore`-owned `SelectedTextCapture`,
renders the prompt, opens a new titled chat session and sends immediately, except Fix Text,
which replaces the verified original selection directly without a session. Other commands open
Quick AI Chat. The old surface preference is ignored. Each command has an editable SF Symbol, shown in Settings, launcher results and compact user bubbles; old records keep their existing default icon. Floating command sessions and their
capture/key errors open their owning floating conversation. Opening a command preserves
an unsent floating composer draft.

The rendered prompt remains the first model-facing user turn. Optional `AIChatMessage.commandInput`
metadata snapshots the command name and original selection, so the bubble shows a secondary-colored
`command` SF Symbol beside only the selection. Both chat surfaces share this rendering. Follow-ups
remain normal text bubbles and still send the original full prompt as context. Metadata survives
history and sync; older messages without it retain their existing display. The first reply uses the
command's own model; later messages use the chat model like any
other conversation, and web search stays off for it.

Substitution (`AICommandEngine.render`, pure) settles the three edge cases explicitly:

- **Several placeholders** — every occurrence is replaced.
- **No placeholder** — the selection is appended after a blank line. This is exactly what the
  pre-AI-Commands prompts did (instructions as a system prompt, selection as the turn), so a
  customization written before this existed keeps working untouched.
- **A selection containing `{selection}`** — the template is split on the token once and the parts
  joined with the selection, so inserted text is never rescanned.

Spotter ships four commands: **Define Selected Text**, **Check Selected Text Grammar**,
**Fix Selected Text** and **Get Selected Text Pronunciation**. They are
ordinary records — same launcher entry, same shortcut recorder, same run path as one the user writes
— with a fixed identity: their ids, launcher entry ids (`command:selection-tools:define` /
`:grammar`) and shortcut keys (`KeyboardShortcuts_plugin.selection-tools.*`) are the ones they have
always had for Define and Grammar; Spelling and Pronunciation use their stable UUID keys. This is why an existing binding, favorite, alias, learned rank or hidden-row choice
survives untouched. Their prompt, model and shortcut are editable and **Reset** restores Spotter's;
their name is not editable and they cannot be deleted, because those ids are what every existing
reference resolves through and a deleted one could not be recovered. A user who wants one gone hides
its launcher row and leaves it unbound.

User commands are added from the **Commands** group, whose **Add…** button sits below the list
card in a trailing-aligned section footer. Each row names its command and offers
its way in (**Edit…**, plus **Reset** for a built-in or **Delete** for a user command); the prompt,
the model and the shortcut are that command's own configuration and are set inside its editor sheet
rather than restated on the row. A command that has not been saved yet has no id for a binding to
hang on, so the editor shows the shortcut recorder only when editing an existing command. They are
dynamic launcher entries, the shape
Commands uses for custom shell commands and Quicklinks for links. Each gets a shortcut recorder
because `AppEntry.hotKeyAction` resolves its entry id to `.aiCommand(id:)`; bindings live under
`KeyboardShortcuts_aiCommandHotkey.<uuid>`, are indexed in `boundAICommandIDs` so a deleted
command's shortcut is dropped, and deleting a command also clears its favorite, alias and learned
rank. Names are unique case-insensitively and can't shadow a built-in's.

The key remains the whole gate: with no OpenRouter key, every AI command — shipped or user-written —
reports that instead of capturing anything, and no request can be made. A user-authored prompt is
never a way around it.

Capture and missing-key failures render as chat status rows rather than a separate result list.

## Requests

`AIChatStore.send` appends the user turn, windows the transcript to a character budget
(`AIChatEngine.transcriptWindow`, newest kept, the latest message always surviving), prefixes the
system prompt, and calls the multi-turn `OpenRouterStore.chat(messages:model:)` (or the matching
local CLI) with the conversation's model and effort — the chat pair from Settings, or the command's
pinned pair (see [Choosing a model](#choosing-a-model)). Requests carry a
`max_tokens` cap: OpenRouter reserves credits for the whole completion window up front, so an
uncapped request 402s on a small balance even when the reply would cost cents. The key is re-checked
on both sides of the await, replies are non-streaming in this version, and a failure renders as a
status row carrying OpenRouter's own error message, with the sent turn retained. The reply lands in
the session that asked, even if the user switched sessions while waiting; failures also log to
Settings → Diagnostics.

The store permits exactly one request across every session. Switching conversations never makes a
second send eligible: the footer continues to show Thinking, Actions can stop the owning request,
and an empty background session explains how to return to it. Replies and failures stay keyed to the
session that asked, so a background failure is still visible when that session is revisited. A stale
completion cannot clear a newer request, and rejected sends (busy state or missing key) leave the
composer text intact.

## Privacy

AI commands — names, prompts and model choices — are user content and ride the trusted v3 backup and
sync snapshot, as does each command's shortcut. Spotter conversations are included in trusted v3
backups and automatic sync, including the selected conversation — at most the ten most recent, and a
restore or sync reload of a larger file comes out capped. Without sync they remain
session-only; with sync, quitting and relaunching restores the latest shared snapshot. Messages go
only to OpenRouter under the user's own key. The ChatGPT handoff does not call a network API from
Spotter; it opens the encoded prompt in the default
browser, where the URL may be retained by normal browser history and ChatGPT processes it under the
browser's signed-in account.

AI Chat and AI commands request OpenRouter SSE streaming. A stable assistant message reveals complete visual lines; a transient draft is committed once on completion, Stop, or failure, preserving partial text. Session changes never redirect an active reply. SSE framing handles UTF-8, comments, multiline data, usage frames and provider errors; EOF without [DONE] is a failure. The 1 MiB event bound includes the newline separators between data lines, including empty fields. Transport is cancelled on Stop and late delivery checks the exact request key.

The bundled Markdown renderer follows actual WebKit document height at the current width; streaming reveals new vertical space without hiding existing text. Completion, Stop and failure render all received text. Reduce Motion disables the reveal.

History pills show source icons for AI Commands only; ordinary conversations show just their titles.
AI commands capture their own symbol when creating a session, including a failed start, and the
optional `sourceSystemImage` travels with the session in backup/sync. Earlier sessions without this
field recover the three shipped selection-action icons from their fixed `titleOverride` values;
ordinary message text never determines the icon. The Sessions menu uses the same source icons,
with the current session still marked by a check.


## Request progress

Live progress reflects actual request stages: waiting for a reply and generating text. Each stage has
a matching SF Symbol and a left-to-right text highlight, disabled with Reduce Motion. Replies carry
no model caption.

## Local CLIs, attachments and formulas

The chat model and every AI command may select `Claude CLI` or `Codex CLI` alongside OpenRouter models.
`LocalAIStore` discovers a usable executable through common package-manager locations and a login
shell, verifies it with `--version`, and passes the bounded conversation through stdin.
Settings → AI Chat → Multiple Providers offers Enter Path for each provider; saving an empty path restores automatic detection.
Explicit paths take precedence without silently falling back when invalid; validation errors remain
visible. Paths are device-local UserDefaults, scoped to the bundle identifier and excluded from
backup/sync. Validation has a three-second timeout and ignores stale discovery results. Both
validation and chat prepend the selected executable directory to PATH for npm/nvm dependencies. Claude runs
in print mode with only WebSearch allowed when Web Search is on; Codex runs `exec --json` in its read-only sandbox. Both use the
bundle-scoped `Application Support/<bundle-id>/AIChat/Workspace` directory, created with owner-only
permissions, rather than the user's home directory. CLI login/configuration locations remain unchanged;
the working directory is not a new filesystem sandbox. Codex replies come only from completed
`agent_message` events after `turn.completed`; diagnostic output, reasoning, tools and prompt echoes
never become the answer. Failed runs display a bounded error, with specific guidance for incompatible
model caches and model-refresh timeouts. See [Codex non-interactive output](https://learn.chatgpt.com/docs/non-interactive-mode).
The Web Search setting applies on OpenRouter, Codex and Claude alike. A missing or broken CLI fails that request without changing provider.

The paperclip in Quick AI Chat and **Attach Files…** in AI Chat Actions accept up to ten local files.
Files can also be dropped anywhere on the Quick AI Chat panel or pasted with ⌘V, and an image on the
clipboard with no file behind it (a screenshot, a copied picture) attaches as `Pasted Image.png`.
`AIChatPasteboardContent` decides what counts: file URLs first, then image data. A paste lets text win
over an image rendition, since Numbers and Word put both on the clipboard, while a drop lets the image
win over the URL text a browser drag carries; anything else pastes or drops as ordinary text. The
composer is an AppKit `NSTextField` (`QuickAIChatComposerField`) rather than a SwiftUI `TextField`
because SwiftUI requires its own private field editor, which would type a dropped file's path into the
message; with an AppKit field the panel supplies `QuickAIChatFieldEditor`, which diverts those drops
and pastes. Reply web views register no drag types, so a drop on the transcript reaches the panel's
container instead of loading in the web view.
UTF-8 and BOM-marked UTF-16 documents (including SVG source) and PDF text are read locally; scanned PDFs use Vision. Raster images are downsampled to 1568 pixels and sent as actual PNG images, including images with no text. OpenRouter receives image content blocks; Codex receives temporary image files removed after the request; Claude receives structured image input. Failed files are named explicitly, while accepted files remain attached. A message is limited to 10 files and 20 MB. Inputs and
extracted content are bounded before being included in the user turn. Attachment names render under
the user's bubble and the extracted text becomes part of that turn's saved model context.

Assistant replies recognize display math delimited by `$$…$$` or `\[…\]`. The renderer uses the
system serif face and maps common TeX operators and Greek names to mathematical Unicode while
retaining selectable source and an accessibility label. Unsupported TeX remains visible instead of
loading a network renderer.

Quick AI Chat opens with a 220 ms fade and an 8-point upward settle, and closes with a
140 ms fade. Its two expansion stages use a 300 ms critically damped response without overshoot;
interrupted transitions resume from the current frame. Reduce Motion removes window movement and
keeps the fade. Screenshot cleanup hides the panel immediately. Waiting and tool progress are
text-only with the existing shimmer; failure rows retain their warning symbol.


### Codex CLI model selection

The model menus expand Codex CLI into concrete models read locally from
`codex debug models --bundled` when Settings opens. This bundled catalog does not verify account
entitlement; Codex checks availability when invoked. Older CLIs that cannot report the catalog
retain Use CLI Default and any saved selection. Concrete selections are stored as
`local-cli/codex/<slug>` and passed as a separate `--model` argument; the legacy `local-cli/codex`
value continues to use CLI configuration. Opening Settings makes no model-inference request.

The first turn of a conversation records its model on the session, included in existing history
persistence; later turns reuse it. Previously saved per-reply metadata supplies the model for older
sessions. Changes to the chat model affect new conversations. Explicit command model selections
also pin their conversation.


## AI settings organization

Settings groups are Multiple Providers (OpenRouter key, Claude CLI, Codex CLI), Chat (model,
Thinking effort and Web Search) and Commands. There is no surface toggle.
Quick Chat uses Enter to submit; its paperclip is on the right and the send arrow is removed.

Attachment staging follows Tinycast's approach of named refusals and bounded native images
([upstream reader](https://github.com/abue-ammar/tinycast/blob/71279c8de18fe77c56aa1cfaaeb68bf07748bbdd/Tinycast/Features/AI/UI/ChatAttachmentReader.swift)); SVG source and UTF-16 support are Spotter additions.
Local search arguments follow [Codex Web Search](https://developers.openai.com/codex/web-search)
and [Claude CLI reference](https://code.claude.com/docs/en/cli-reference).

Quick AI Chat animates each successfully submitted user message from the composer's bounds to its
transcript row using a short spring. A temporary overlay crosses the scroll-view boundary while the
real row reserves its layout; history reopening does not replay it. Closing or switching conversations
clears the transient message identity. Reduce Motion uses a brief fade without displacement or scale.

History capsules use the solid Quick AI backdrop token. Selecting a capsule shares its background geometry with the conversation during a short spring, fading in the transcript. Reduce Motion uses only a fade.

Keyboard-selected history capsules use a contrasting fill and a 2.5-point bright outline, with a 120 ms color transition and no change in size or position. Reduce Motion disables the selection transition.

Quick AI user bubbles use opaque white with dark text against the black surface, in both system appearances. Command symbols and attachment labels use the same dark text with secondary emphasis. History, New Chat and Close retain their active native glass appearance when the window loses focus; this appearance override does not claim keyboard focus. The panel's hosting view accepts the first mouse click, so these buttons and the composer's controls act on one click even after another app's window has taken key status; the click re-keys the panel without activating Spotter.

Every normal summon starts with the compact, non-resizable composer. More than 60 seconds after closing, Quick AI starts a fresh conversation; within 60 seconds it retains the current session context and draft until the next send or history selection. Old conversations and their drafts remain accessible through history; explicit session or AI-command opens bypass this timeout and expand their selected session. Elapsed time alone never resets a visible conversation or cancels a reply.

Dragging an expanded chat enables native edge resizing for that opening. The transcript and composer follow its width, with a minimum of 418 × 240 points. Reply updates preserve the user's size; history temporarily uses its fixed capsule layout. Closing and reopening discards the custom size. Compact and history surfaces cannot be manually resized.

Vertical wheel events over rendered answers and selectable message text route to the outer transcript scroll view. Horizontal gestures stay with WebKit so wide code blocks, tables and formulas can scroll sideways; text selection and links remain interactive.

Grammar Check also renders legacy JSON replies with `corrected` and `issues`, or JSON issue blocks after corrected prose, as readable text and change explanations. String issues and the legacy `original`/`suggestion`/`message` and `original`/`correction`/`reason` fields are supported. Invalid, incomplete or unfamiliar structures retain the raw Markdown fallback. Ordinary chats keep JSON code blocks unchanged. Stored replies and user-edited prompts are never rewritten.

The compact composer has no History button. Up opens the remembered conversations (ten at most) above it; Up/Down selects a pill and Enter opens it without submitting the draft. Escape closes the picker. The viewport shows at most ten pills and scrolls to the keyboard selection. In expanded chat, History collapses the current conversation into the bottom pill and displays the other conversations above it, sharing the same surface transition as opening a pill. IME composition and modified text-navigation keys retain their native handling.

AI Command user bubbles place a symbol-and-name capsule on their first line, above the selected text. Shipped command display names are Grammar Check, Definition, Fix Text and Pronunciation; custom commands retain their full names. The capsule uses the bubble's dark text, and stored prompts remain unchanged.

## Built-in text correction and pronunciation commands

**Fix Selected Text** returns only the corrected selection: spelling for one or two words,
plus grammar and punctuation for longer selections, preserving language, meaning and tone. **Get Selected Text Pronunciation**
returns a text guide with IPA, syllable stress, readable pronunciation and relevant regional variants;
it does not generate audio. Both capture selected text through the existing focus-restoration path
while Pronunciation opens Quick AI Chat with a concise command capsule and its own SF Symbol.
Fix Text uses the inline progress/replacement path described above.

Existing installations automatically receive the two records without replacing customized Define,
Grammar or user commands. Their UUIDs, launcher entries and shortcut keys remain stable; users can
edit their prompt, icon and model, assign shortcuts, or Reset in Settings → AI Chat & Command.
Built-ins cannot be deleted. They use the existing AI provider/key gates and settings backup/sync.

Fix Text defaults to **Hyper+F**, and Pronunciation to **Hyper+P**. Defaults use the configured
Hyper modifier set (including Shift only when enabled), seed once when unbound and conflict-free,
and preserve later customization or deliberate unbinding. A one-time upgrade moves the old Hyper+W
spelling default to Hyper+F with the same modifiers, only if Hyper+F is free. Conflicts retain the old
binding; custom shortcuts and deliberate unbinding are left alone.

The command editor uses a compact identity row with a visual icon picker beside the name. Prompt hints
and Insert Selection stay inside the prompt card; model and existing-command shortcut controls align
on separate rows below. Custom SF Symbol names remain available in the icon popover, validated before
applying. Built-in names remain fixed, and Reset Prompt changes only the draft prompt.

## Thinking effort

Settings → AI Chat & Command pairs the chat model with an optional **Thinking effort** row.
Command editors show the same row below an explicit model; a command on Chat Model inherits the
chat model and effort together. **Model Default** omits
the override, retaining the provider or CLI configuration. Existing installations and old backup
records decode without an override. Changing a model resets that selection's effort to Model Default.
No effort control is added to the Quick AI composer.

Only catalogued levels appear: OpenRouter's `reasoning.supported_efforts`, Codex's bundled
`supported_reasoning_levels`, and Claude's `initialize` model response `supportedEffortLevels`.
Claude CLI now offers its reported models alongside Use CLI Default. Codex Use CLI Default does not
advertise effort because it does not identify a concrete catalog model. Missing or malformed
capabilities produce no effort picker. Unknown saved levels are omitted at dispatch rather than sent.
The Claude catalog probe sends no user prompt, disables the CLI's own configured servers and hooks, does not persist a session,
and bounds output and process lifetime. Catalogs remain device-local and in memory.

`OpenRouterStore.chatEffort`, `AICommand.effort` and `AIChatSession.selectedEffort` carry the choice
through Settings, commands and conversation history. They ride the existing trusted backup and sync
records. A conversation retains its first selected pair on follow-ups. Fix Text uses its explicit
pair or the chat pair without creating a session.

OpenRouter streaming sends `reasoning: {effort: ...}` only when offered by the
catalog. An explicit override refreshes an absent/expired catalog under the existing API-key gate;
key changes and cancellation are checked before sending the prompt. Model Default adds no catalog
request. Codex gets a per-invocation `-c model_reasoning_effort="..."`; Claude gets `--effort`.
Neither writes to the user's CLI configuration. Attachment and web-search arguments retain the same
model/effort pair.
