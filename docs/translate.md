# Translate plugin

Translate owns the **Translate** page, an enterable palette screen whose search field *is* the text
being translated, and **Translate Selected Text**, which reads the selection in the frontmost app.
Both go through the provider chosen in Translate settings — Apple's on-device translator or Google
Cloud Translation Basic — and present one row per configured target language. Completed palette rows copy their own text with Enter, and rows carry no
line limit — a translation the user cannot read in full is not a translation.

Split out of Selection Tools (now [Search](selection-tools.md)) in Sep 2026. The plugin ID is new
(`translate`), but nothing a user already had is: the two actions keep their original
`KeyboardShortcuts_plugin.selection-tools.translate` / `…translate-text` defaults keys, the two
launcher commands keep their `command:selection-tools:translate` / `command:selection-tools:translate-text`
IDs, and the API key and target list keep their `selection-tools.*` preference keys. A bound Hyper + T,
a favorited command, a ranked command and a stored key all survive the move untouched. Both actions
resolve their recorder through `AppEntry.hotKeyAction` like every other plugin command, and new
installs ship both unbound.

## Providers

`TranslationProvider` (`apple` / `google`) is a user preference owned by `TranslateManager`, stored
under `translate.provider` and chosen with the **Provider** picker at the top of Translate settings
(owner decision, Dec 2026). An unanswered choice resolves once, through the pure
`TranslationProvider.resolved`: Google when a Google key is already saved, so existing users keep
what they had, and Apple otherwise. The resolved value is written straight away, so saving a Google
key later never moves an Apple user onto a billed provider. It rides the trusted v3 snapshot as
`translationProvider`; a file without the field leaves the receiving Mac's choice alone. Switching
provider cancels any pending work and clears the shown result.

**Apple** (`AppleTranslator.swift`, adapted from Tinycast's `TextTranslator` — see
[the attribution](vendor/tinycast-extensions.md#apple-translation-provider)) runs the Translation
framework's `TranslationSession(installedSource:target:)`, so it translates only between languages
already downloaded to this Mac. It opens no network connection of its own, needs no key and has no
consent dialog; with Apple selected both surfaces work with no Google key at all. Google's language
spellings are mapped onto Apple's `Locale.Language` identifiers (`zh-CN` → `zh-Hans`, `iw` → `he`,
`no` → `nb`) and matched by language and script, never region, so an installed `en-GB` serves an
`en` target. Apple needs a real source language to open a session, so its source detection weights
`NLLanguageRecognizer`'s hypotheses 20× toward the reader's preferred languages before choosing;
Google keeps the detector's dominant language. All of that matching lives in the pure
`AppleTranslationLanguages` and is pinned by `Tools/translate-test.swift`.

### Missing Apple languages

A language Apple supports but this Mac has not downloaded is never a silent failure. Its target row
reads `Japanese isn't downloaded for Apple Translation. Download it in Translate settings.`, and
activating that row opens Translate settings. There, with Apple selected, every target shows its
status: **Downloaded**, a **Download** button, or a note that Apple's translator does not support
the language at all. Download runs `prepareTranslation()` through SwiftUI's `.translationTask`,
which shows macOS's own download prompt, pairing the target with the reader's language (or another
configured target); the statuses refresh when it finishes, and a declined or failed download says
so beside the list. When the missing language is the detected *source* rather than a target, the
row points at System Settings ▸ General ▸ Language & Region ▸ Translation Languages instead, and
the Languages footer carries a **Translation Languages…** button that opens Language & Region.
Downloads never start on their own: translating only ever uses installed pairs.

### Google: the API key is the whole gate

There is no separate consent toggle. With no key no request can be made and neither surface can send
anything, so entering a key — or syncing a settings file that carries one — is the consent act. This
mirrors `OpenRouterStore` and is recorded in `AGENTS.md` as a deliberate owner decision, not a shape
to copy for new networked features. The Settings key row names Google Cloud Translation Basic, what
is sent, the per-target billing and the live-typing policy below; the manager re-checks the current
key after every request returns.

The key and the target list live in bundle-scoped `UserDefaults` and enter the trusted
`SettingsBackup` v3 snapshot under their existing `googleTranslationAPIKey` /
`googleTranslationTargets` fields, so clearing the key or editing targets propagates through sync.
The retired `googleTranslationEnabled` field stays in the Codable struct as decode-only, so an older
backup still opens. Requests use a private ephemeral `URLSession` with no URL cache and a fixed HTTPS
Cloud Translation Basic v2 endpoint.

## Targets and source detection

`TranslationLanguages.all` is a compile-time table of the languages Settings can offer — a language
menu is not worth a network round trip, and Settings has to render offline. Targets default to
`zh-CN` and `en`, and Settings adds them from a menu and removes them from the list. Each target gets
its own concurrent request and its own result row.

The source language is detected **on this Mac**, by `NLLanguageRecognizer`, before anything is sent.
When detection is inconclusive the text is treated as English. Any target the text is already
written in is dropped before the requests go out, so it costs neither a billable request nor a row to
skip past — an English text with English among the targets simply has no English row. Comparison is
on the primary subtag, except for Chinese, where Simplified and Traditional are real translations of
each other and only an exact match counts. When *every* target is filtered out the palette says so
and points at Settings rather than showing an empty result.

## What live translation costs, and what stops it costing more

The Translate page translates **as you type**. Google bills per request per target language, so the
policy that keeps that affordable is load-bearing, not an optimization:

1. **A pause, not a keystroke.** `TranslateManager.queryChanged` receives every edit and arms a timer
   for `TranslateTiming.typingPause` (1 second, owner decision, Sep 2026). Only silence that
   outlasts it spends anything. That
   constant is the single knob — retune it there and nowhere else. A sentence typed straight through
   costs one round of requests, not one per character.
2. **Nothing is ever paid for twice.** `TranslationMemo` keys a finished result by the exact text,
   the exact ordered target list and the provider, so switching provider translates afresh. Only a
   result with no failed row is remembered, so a download or a retry still runs. Retyping a phrase, backspacing into one already translated, or
   running the same selection again is answered from memory with no request at all. The memo holds
   `TranslationMemo.capacity` (24) entries, lives only in memory, is never written to disk, and is
   emptied when the API key changes — a different key is a different billing account.
3. **Superseded work is abandoned.** An edit that arrives while a request is in flight cancels that
   task, so a fast typist waits on the pause rather than on a queue of dead answers. Cancellation is
   honest about its limit: a request already on the wire may still be billed by Google. The pause is
   what prevents the request; cancellation only prevents the wait and the stale row.
4. **On-device detection still short-circuits.** A target the typed text is already written in is
   dropped before any request, exactly as in the selection flow.
5. **The blocked states send nothing.** With Google chosen and no key, or with no targets, the page
   opens, says what is missing and arms no timer at all. Apple's page is never blocked by a key.

The guards apply to both providers. Apple costs nothing per request, but the pause, memo and
cancellation still keep a fast typist from queueing on-device work for text already gone.

Each target is requested on its own, so one failure — an unsupported or undownloaded Apple language,
a Google error for one language — fails only its own row, which shows the reason and opens
Translate settings; the other targets still arrive. Copy and Replace Selection take only the
successful translations. When *every* target fails for the same reason (no network, a rejected
key), `TranslateState.settled` reports one failure instead, and the page replaces the rows with a
single **Try Again** row carrying the provider's message, so a retry is deliberate rather than
automatic. Editing the text clears that failure instead of retrying it.

`TranslateManager` subscribes to the palette's query only while its screen is on stage
(`onOpen`/`onClose` on the palette-screen registration), so a page that is not open cannot type
anything at Google.

## Screens

`TranslateManager.screen` says which surface the plugin's one palette screen shows, is set only by
the entry point that opened it (`AppCore.openTranslate`, or the selection flow), and publishes, so
switching surfaces invalidates the palette through the registration's normal observation. The typed page retains the shared `PluginPaletteList` selection, scrolling and Enter activation.
The selected-text experiment uses the result bubble described below.

**Selection.** Translate Selected Text presents a non-activating native Clear Liquid Glass bubble
near the pointer, an owner-requested experiment matching Quick Clipboard History. Completed content
starts with translated text, with blank lines between configured target languages. A symbol-only
footer carries up to three buttons — Copy Translation, Replace Selection and the Show/Hide Original
comparison toggle, in that order — and Replace Selection appears only when the text came from a
captured selection there is something to write back to. Comparison puts the original above a divider and the translation below; Copy always copies only the complete translated text. The 320-point-wide bubble fits short results and
scrolls longer ones within a 320-point height. The bubble fades in over 200 ms with a 6-point upward settle and shows the original in secondary text during loading.
Results replace the original with a 180 ms overlapping crossfade and frame resize; cached replies also wait until
the entry finishes. Reduce Motion removes movement and animated resizing. Errors appear in the same bubble. Escape
or clicking outside dismisses it and cancels pending work. Opening the palette or taking a screenshot
also closes it. `AppCore` owns `QuickTranslateController`; requests still use the same manager,
source detection, key gate and memo as the typed page.

Four keys act on the bubble: **↵** copies the full translation and dismisses, **⌘↵** writes the
translation over the selection in the app it came from and dismisses, **↓** opens the
original/translation comparison and **↑** closes it. Each is a Carbon claim taken from the frontmost
app, so each is held only while its own action is live — Escape for the bubble's whole life, ↵ and
one of ↓/↑ only once a translation is on screen, and ⌘↵ only when the text came from a captured
selection, never on the compose path or a failure bubble. Comparison claims only the arrow that
would change something: ↓ while it is hidden, ↑ while it is shown. Every claim is released when the
bubble closes and re-evaluated on every state change, including a result that disappears. The footer
is built from that same `QuickTranslateKeyAction.active` set through `footerActions`, which filters a
fixed presentation order, so a visible button and a claimed key can never disagree about what is
available; Escape alone has no button, since clicking outside already does it. Each button names its
key in the tooltip and runs the same handler as the key — Replace Selection clicks go through
`replaceOriginalSelection()`, replacing and dismissing exactly as ⌘↵ does, while Copy leaves the
bubble up. The word-matching status line starts past the last occupied footer slot, so its offset
follows the button count rather than a fixed width.

⌘↵ reuses AI Chat's `AISelectionReplacement`, orchestrated from `AppCore` — which owns both — so
Translate carries only the original text and the source pid and never reaches into the AI Chat
plugin. The replacement target is captured on the keypress rather than when the bubble opens,
because its paste-only path invalidates itself on any key or click. It revalidates the frontmost
app, the focused control, the window, the range and the original text before writing, then performs
a single direct write with no `{Fixing.}`-style placeholder: in a local `NSTextView` the translation
carries the captured run's attributes and is recorded for Undo, and in another app it goes through
the guarded AX write or the paste fallback. Any validation failure leaves the user's text completely
untouched and shows an error HUD.

**Compose.** The Translate page shows no `Original` row — the text is already on screen in the search
field — and the query is the input, never a filter. While the pause has not elapsed, or while a
result belongs to text that has since been edited, the page shows no rows and says
`Pause typing to translate into …` rather than leaving a stale answer under new input.

`TranslateResults` owns both orderings, which are the flat selection index's visible order.
`Tools/translate-test.swift` compiles the real `TranslateResults`, `TranslationMemo`,
`TranslationLanguages`, `TranslationProvider` and `AppleTranslationLanguages`, so a flipped order, a
memo that re-bills or a page that renders without a key fails the harness rather than the eye.
`Tools/apple-translate-test.swift` drives the real on-device translator: it checks per-target
failure rows and Settings statuses against Apple's live language list, and its live translation
skips cleanly when no language pair is installed.

## Selection capture

Translate shares `AppCore`'s `SelectedTextCapture` with Search and AI Chat; see
[search](selection-tools.md#selection-capture) for the capture tiers and their guarantees.

`TranslateResults.snapshot` defaults `provider` to Google and `hasAPIKey` to `false`, so a caller that
forgets to pass them renders the blocked page rather than a live one. Clearing the key cancels the active request, empties
the memo and clears the in-memory result, and both commands then refuse rather than translating.

The Settings API-key field has a hidden label and an in-field example prompt; the provider disclosure and key persistence behavior are unchanged.


## Word alignment in Quick Translate

Opening comparison sends the original and translated word arrays once to
`google/gemini-2.5-flash-lite` using the existing OpenRouter key. This owner-requested AI feature uses
the OpenRouter key gate, with the provider/data disclosure in Translate settings and the comparison
tooltip. It does not use tools or web search, and does not alter the translation or chat history.
The Google translation alone never triggers alignment. No OpenRouter key means comparison still
works and its status explains how to enable word matching.

`TranslationWordAlignment` uses on-device NaturalLanguage word tokenization and UTF-16 ranges for
AppKit. The model returns validated token-index links, supporting reordered and many-to-many words;
there is no position-based fallback. Mouse hit testing checks actual glyph bounds, and temporary
background attributes preserve selection and copy behavior. Model mistakes remain possible;
unmatched words highlight only themselves. Requests are bounded to 600 tokens per side, 24 KB word
content, 100 KB response and 12,000 completion tokens. The mapping lives only for the current panel;
toggling comparison reuses successful results, hovering sends nothing, dismissal cancels work, and
failed matching can be retried by reopening comparison. Credential changes are checked by the
shared OpenRouter transport around delivery. The original and translation remain usable during
matching or errors.

Comparison hover emphasizes the matched words with the primary text color and dims all other text
on both sides to secondary gray, without a background highlight. In light appearance the focused
words remain black; dark appearance keeps the native readable primary color. Leaving a word restores
the original text colors, including the source text's normal muted appearance.
