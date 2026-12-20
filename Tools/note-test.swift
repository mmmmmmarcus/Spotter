import Foundation

private final class TrashAttempts: @unchecked Sendable {
    var count = 0
}

@main
struct NoteTests {
    @MainActor
    static func main() async {
        var failures = 0

        func check<T: Equatable>(_ message: String, _ expected: T, _ actual: T) {
            if expected == actual {
                print("PASS  \(message)")
            } else {
                failures += 1
                print("FAIL  \(message): expected \(expected), got \(actual)")
            }
        }

        check("heading title", "Meeting Notes", NoteEngine.title(in: "# Meeting Notes\nAgenda"))
        check("H1 title can morph", "会议记录", NoteEngine.leadingH1Title(in: "# 会议记录\n正文"))
        check("plain first line does not morph", nil, NoteEngine.leadingH1Title(in: "会议记录\n正文"))
        check("H2 does not morph", nil, NoteEngine.leadingH1Title(in: "## 会议记录\n正文"))
        check("empty H1 does not morph", nil, NoteEngine.leadingH1Title(in: "# \n正文"))
        check("empty note gains an H1", "# ", NoteEngine.enforcingLeadingH1(in: ""))
        check(
            "plain title is promoted to H1", "# Meeting Notes\nAgenda",
            NoteEngine.enforcingLeadingH1(in: "Meeting Notes\nAgenda"))
        check(
            "existing H1 is unchanged", "# Meeting Notes\nAgenda",
            NoteEngine.enforcingLeadingH1(in: "# Meeting Notes\nAgenda"))
        check("bare H1 is an empty draft", true, NoteEngine.isEmptyDraft("# \n\t"))
        check("titled H1 is not an empty draft", false, NoteEngine.isEmptyDraft("# Meeting"))
        check("title exposes its first Emoji", "📝", NoteEngine.titleEmoji(in: "# 周会 📝 ✅"))
        check("Emoji is removed from its list label", "周会 ✅", NoteEngine.titleWithoutEmoji(in: "# 周会 📝 ✅"))
        check("a family stays one Emoji icon", "👨‍👩‍👧‍👦", NoteEngine.titleEmoji(in: "# 👨‍👩‍👧‍👦 Family"))
        check("a digit is not an Emoji icon", nil, NoteEngine.titleEmoji(in: "# Sprint 1"))
        check("a flag stays one Emoji icon", "🇨🇳", NoteEngine.titleEmoji(in: "# 🇨🇳 行程"))
        check("a leading Emoji is the marker", "🛒", NoteEngine.titleEmoji(in: "# 🛒 Groceries"))
        check("an Emoji after text is the marker", "📝", NoteEngine.titleEmoji(in: "# Meeting notes 📝"))
        check("a skin tone stays one Emoji marker", "👍🏽", NoteEngine.titleEmoji(in: "# 👍🏽 Done"))
        check("a keycap stays one Emoji marker", "1️⃣", NoteEngine.titleEmoji(in: "# 1️⃣ First"))
        check("a joined profession stays one Emoji marker", "🧑‍💻", NoteEngine.titleEmoji(in: "# Work 🧑‍💻 log"))
        check("a variation-selector Emoji is a marker", "❤️", NoteEngine.titleEmoji(in: "# ❤️ Favourites"))
        check("title markup does not hide the marker", "🎯", NoteEngine.titleEmoji(in: "# **🎯 Goals**"))
        check("a title without an Emoji has no marker", nil, NoteEngine.titleEmoji(in: "# Plain title"))
        check("an empty title has no marker", nil, NoteEngine.titleEmoji(in: "# "))
        check("only the title supplies the marker", nil, NoteEngine.titleEmoji(in: "# Plain\n🎉 body"))
        check("a marker is labelled by its title", "🛒 Groceries", NoteEngine.displayTitle(in: "# 🛒 Groceries\n- [ ] Milk"))
        check("an empty draft is labelled untitled", "Untitled Note", NoteEngine.displayTitle(in: "# "))
        check("an empty heading over a body is labelled untitled", "Untitled Note", NoteEngine.displayTitle(in: "# \nBody"))
        check("a bare marker is labelled untitled", "Untitled Note", NoteEngine.displayTitle(in: "#"))
        check("a tag-like title is not a bare heading", "#inbox", NoteEngine.displayTitle(in: "# #inbox"))
        check("an empty document is labelled untitled", "Untitled Note", NoteEngine.displayTitle(in: ""))
        check("todo title", "Ship the plugin", NoteEngine.title(in: "- [ ] Ship the plugin"))
        check("empty title", "Untitled Note", NoteEngine.title(in: " \n\t"))
        check(
            "only first line is title", "Untitled Note",
            NoteEngine.title(in: "\nSecond line is body"))
        check(
            "sidebar excerpt skips title", "First point Second point",
            NoteEngine.excerpt(in: "# Plan\n- First point\n- Second point"))
        check(
            "bullet continues", .continueWith("- "),
            NoteEngine.listContinuation(after: "- first"))
        check(
            "indented checklist continues unchecked", .continueWith("  - [ ] "),
            NoteEngine.listContinuation(after: "  - [x] done"))
        check(
            "numbered list increments", .continueWith("10. "),
            NoteEngine.listContinuation(after: "9. ninth"))
        check(
            "empty bullet exits list", .endList,
            NoteEngine.listContinuation(after: "- "))
        check(
            "plain line does not continue", nil,
            NoteEngine.listContinuation(after: "plain text"))

        let bold = NoteEngine.applying(
            .bold, to: "hello world", selection: NSRange(location: 6, length: 5))
        check("bold text", "hello **world**", bold.text)
        check("bold selection", NSRange(location: 8, length: 5), bold.selection)
        let unbold = NoteEngine.applying(.bold, to: bold.text, selection: bold.selection)
        check("toggle bold", "hello world", unbold.text)

        let unicode = "hello 👋"
        let waveRange = (unicode as NSString).range(of: "👋")
        check(
            "unicode range", "hello *👋*",
            NoteEngine.applying(.italic, to: unicode, selection: waveRange).text)

        check(
            "checklist lines", "- [ ] one\n- [ ] two",
            NoteEngine.applying(
                .checklist, to: "one\ntwo", selection: NSRange(location: 0, length: 7)
            ).text)
        check(
            "toggle checklist", "one\ntwo",
            NoteEngine.applying(
                .checklist, to: "- [ ] one\n- [ ] two", selection: NSRange(location: 0, length: 19)
            ).text)
        check(
            "numbered lines", "1. one\n2. two",
            NoteEngine.applying(
                .numberedList, to: "one\ntwo", selection: NSRange(location: 0, length: 7)
            ).text)
        check(
            "context format converts mixed blocks to body text", "one\ntwo\nthree\nfour",
            NoteEngine.applyingBlockFormat(
                NoteBlockFormat.text, to: "# one\n- two\n3. three\n- [ ] four",
                selection: NSRange(location: 0, length: 33)
            ).text)
        check(
            "context format converts lines to heading 1", "# one\n# two",
            NoteEngine.applyingBlockFormat(
                NoteBlockFormat.heading1, to: "one\n2. two",
                selection: NSRange(location: 0, length: 10)
            ).text)
        check(
            "context format converts heading 1 to heading 2", "## one",
            NoteEngine.applyingBlockFormat(
                NoteBlockFormat.heading2, to: "# one",
                selection: NSRange(location: 0, length: 5)
            ).text)
        check(
            "context format converts heading 2 to heading 3", "### one",
            NoteEngine.applyingBlockFormat(
                NoteBlockFormat.heading3, to: "## one",
                selection: NSRange(location: 0, length: 6)
            ).text)
        check(
            "context format converts lines to bullets", "- one\n  - two",
            NoteEngine.applyingBlockFormat(
                NoteBlockFormat.bulletedList, to: "## one\n  7. two",
                selection: NSRange(location: 0, length: 15)
            ).text)
        check(
            "context format renumbers nonempty lines", "1. one\n\n2. two",
            NoteEngine.applyingBlockFormat(
                NoteBlockFormat.numberedList, to: "- one\n\n# two",
                selection: NSRange(location: 0, length: 13)
            ).text)
        check(
            "link", "Read [Spotter](https://)",
            NoteEngine.applying(
                .link, to: "Read Spotter", selection: NSRange(location: 5, length: 7)
            ).text)

        check("bare brackets become a todo", "- [ ] ", NoteEngine.checklistInputRule(forLinePrefix: "[]"))
        check(
            "brackets keep their indentation", "  - [ ] ",
            NoteEngine.checklistInputRule(forLinePrefix: "  []"))
        check(
            "brackets replace an existing bullet", "- [ ] ",
            NoteEngine.checklistInputRule(forLinePrefix: "- []"))
        check(
            "Chinese brackets become a todo after space", "- [ ] ",
            NoteEngine.checklistInputRule(forLinePrefix: "【】"))
        check(
            "spaced Chinese brackets become a todo when closed", "- [ ] ",
            NoteEngine.checklistInputRule(forLinePrefix: "【 ", inserting: "】"))
        check(
            "full-width spaced Chinese brackets become a todo when closed", "  - [ ] ",
            NoteEngine.checklistInputRule(forLinePrefix: "  【　", inserting: "】"))
        check(
            "full-width brackets become a todo after space", "- [ ] ",
            NoteEngine.checklistInputRule(forLinePrefix: "［］"))
        check(
            "spaced full-width brackets become a todo when closed", "- [ ] ",
            NoteEngine.checklistInputRule(forLinePrefix: "［　", inserting: "］"))
        check("text before brackets is left alone", nil, NoteEngine.checklistInputRule(forLinePrefix: "a []"))
        check("a lone bracket is not a todo", nil, NoteEngine.checklistInputRule(forLinePrefix: "["))

        check("plain sum", "129+92", NoteEngine.arithmeticExpression(inLinePrefix: "129+92"))
        check(
            "sum after prose", "129+92",
            NoteEngine.arithmeticExpression(inLinePrefix: "Total: 129+92"))
        check(
            "a bullet is not a negation", "12+3",
            NoteEngine.arithmeticExpression(inLinePrefix: "- 12+3"))
        check(
            "a numbered marker is not part of the sum", "12+3",
            NoteEngine.arithmeticExpression(inLinePrefix: "3. 12+3"))
        check("a decimal survives", "1.5*2", NoteEngine.arithmeticExpression(inLinePrefix: "1.5*2"))
        check("digits glued to a word are an identifier", nil, NoteEngine.arithmeticExpression(inLinePrefix: "rev2+3"))
        check("a bare number is not a sum", nil, NoteEngine.arithmeticExpression(inLinePrefix: "129"))
        check("prose does not calculate", nil, NoteEngine.arithmeticExpression(inLinePrefix: "meeting"))
        check("a trailing operator is incomplete", nil, NoteEngine.arithmeticExpression(inLinePrefix: "129+"))
        check(
            "a sum glued to Chinese text is still a sum", "12+3",
            NoteEngine.arithmeticExpression(inLinePrefix: "总计12+3"))
        check(
            "a full-width colon ends the word before a sum", "12+3",
            NoteEngine.arithmeticExpression(inLinePrefix: "总计：12+3"))
        check(
            "a sum after Japanese text is still a sum", "1.5*2",
            NoteEngine.arithmeticExpression(inLinePrefix: "ごうけい1.5*2"))
        check(
            "an ASCII word still swallows the digits glued to it", nil,
            NoteEngine.arithmeticExpression(inLinePrefix: "total12+3"))
        check("an ASCII equals answers a sum", true, NoteEngine.isArithmeticEquals("="))
        check("a full-width equals answers a sum", true, NoteEngine.isArithmeticEquals("＝"))
        check("a letter is not an equals", false, NoteEngine.isArithmeticEquals("e"))

        let blocks = "Title\n> quoted\n---\n```swift\n- kept\n```\n| a | b |\n| --- | --- |\n| 1 | 2 |"
        let spans = NoteEngine.blockSpans(in: blocks)
        check(
            "block kinds in source order",
            [.quote, .rule, .codeBlock, .codeFence, .codeFence, .tableRow, .tableRow, .tableRow],
            spans.map(\.kind))
        check("quote marker covers \"> \"", NSRange(location: 6, length: 2), spans[0].markerRange)
        check("rule spans its own line", NSRange(location: 15, length: 3), spans[1].range)
        check("code block spans both fences", NSRange(location: 19, length: 19), spans[2].range)
        check("table starts at its header", NSRange(location: 39, length: 9), spans[5].range)
        check(
            "a fence shadows the blocks inside it", [.codeBlock, .codeFence, .codeFence],
            NoteEngine.blockSpans(in: "```\n---\n> not a quote\n```").map(\.kind))
        check(
            "an unterminated fence runs to the end", [.codeBlock, .codeFence],
            NoteEngine.blockSpans(in: "```\nstill code").map(\.kind))
        check("a bullet is not a rule", [], NoteEngine.blockSpans(in: "- item\n- item").map(\.kind))
        check(
            "a pipe needs a delimiter row to be a table", [],
            NoteEngine.blockSpans(in: "cats | dogs\nboth are fine").map(\.kind))

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("spotter-note-tests-\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent("notes.json")
        let suiteName = "spotter.note.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: suiteName)
        }

        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let store = NoteStore(fileURL: fileURL, defaults: defaults, now: { fixedDate })
        check("window transparency defaults to zero", 0.0, store.windowTransparency)
        store.setWindowTransparency(0.35)
        check("window transparency snaps to medium", 0.45, store.windowTransparency)
        check("background defaults to plain", NoteBackgroundStyle.plain, store.backgroundStyle)
        store.setBackgroundStyle(.linedPaper)
        check("background switches to lined paper", NoteBackgroundStyle.linedPaper, store.backgroundStyle)
        var titleChanges = 0
        store.onTitlesChanged = { titleChanges += 1 }
        store.updateSelectedContent("# Persisted\nBody")
        check("first title enters the launcher index", 1, titleChanges)
        store.updateSelectedContent("# Persisted\nEdited body")
        check("body editing leaves the title index alone", 1, titleChanges)
        store.updateSelectedContent("# Renamed\nBody")
        check("renaming refreshes the title index", 2, titleChanges)
        store.updateSelectedContent("# Persisted\nBody")
        check("restored title refreshes the index", 3, titleChanges)
        check("seven selectable tints", 7, NoteTint.selectable.count)
        check("three transparency presets", 3, NoteTransparency.allCases.count)
        await store.flush()
        let reopened = NoteStore(fileURL: fileURL, defaults: defaults, now: { fixedDate })
        check("persist count", 1, reopened.notes.count)
        check("persist content", "# Persisted\nBody", reopened.selectedNote?.content)
        check("window transparency persists", 0.45, reopened.windowTransparency)
        check("background style persists", NoteBackgroundStyle.linedPaper, reopened.backgroundStyle)
        defaults.set("graph-paper", forKey: "note.background-style")
        check("an unknown background reads as plain", NoteBackgroundStyle.plain,
              NoteStore(fileURL: fileURL, defaults: defaults, now: { fixedDate }).backgroundStyle)
        defaults.set(NoteBackgroundStyle.linedPaper.rawValue, forKey: "note.background-style")

        // Lined Paper geometry: Clackety Clack's dirty-rect row range, pixel snapping and continuation.
        check("paper rows cover only the dirty rect", 2...4,
              NotePaperRules.rowRange(firstRuleY: 10, rowHeight: 20, minY: 45, maxY: 95))
        check("a rect above the first rule clamps to row zero", 0...1,
              NotePaperRules.rowRange(firstRuleY: 10, rowHeight: 20, minY: -100, maxY: 30))
        check("a rect between two rules draws none", nil as ClosedRange<Int>?,
              NotePaperRules.rowRange(firstRuleY: 10, rowHeight: 20, minY: 31, maxY: 49))
        check("a zero row height draws none", nil as ClosedRange<Int>?,
              NotePaperRules.rowRange(firstRuleY: 10, rowHeight: 0, minY: 0, maxY: 100))
        check("continuation rules step one body row", [50.0, 70.0, 90.0] as [CGFloat],
              NotePaperRules.continuationRules(firstRuleY: 50, rowHeight: 20, minY: 40, maxY: 95))
        check("continuation never runs back above the text", [50.0] as [CGFloat],
              NotePaperRules.continuationRules(firstRuleY: 50, rowHeight: 20, minY: 0, maxY: 60))
        check("Retina snaps to half points", 12.5 as CGFloat, NotePaperRules.snapped(12.7, scale: 2))
        check("1x snaps to whole points", 12.0 as CGFloat, NotePaperRules.snapped(12.7, scale: 1))
        check("strokes are two device pixels on Retina", 1.0 as CGFloat, NotePaperRules.strokeWidth(scale: 2))
        check("strokes are two device pixels at 1x", 2.0 as CGFloat, NotePaperRules.strokeWidth(scale: 1))
        check("margin sits 28 points in", 28.0 as CGFloat, NotePaperRules.marginX(scale: 2))
        check("text clears the margin line", 18.0 as CGFloat, NotePaperRules.leadingInset(textInset: 20))
        check("a wide inset needs no extra", 0.0 as CGFloat, NotePaperRules.leadingInset(textInset: 60))
        check("a rule sits mid-gap below the descent", 5.0 as CGFloat, NotePaperRules.ruleDepth(descent: 3))
        check("a ruled row adds the paper spacing", 20.0 as CGFloat, NotePaperRules.rowHeight(lineHeight: 16))

        let secondID = reopened.createNote(content: "Second")
        await reopened.flush()
        check("create selects", secondID, reopened.selectedID)
        check("create promotes the title", "# Second", reopened.selectedNote?.content)
        let previousNote = reopened.selectAdjacent(.previous)
        check("previous note wraps backward through note order", "# Persisted\nBody", previousNote?.content)
        let nextNote = reopened.selectAdjacent(.next)
        check("next note wraps forward through note order", secondID, nextNote?.id)
        if let selected = reopened.selectedNote { reopened.delete(selected) }
        await reopened.flush()
        check("delete note", 1, reopened.notes.count)
        check("delete persists tombstone", 1, reopened.syncSnapshot.tombstones.count)
        let afterDelete = NoteStore(fileURL: fileURL, defaults: defaults, now: { fixedDate })
        check("reopen keeps tombstone", reopened.syncSnapshot.tombstones, afterDelete.syncSnapshot.tombstones)

        let emptyID = reopened.createNote(content: " \n\t")
        check("exit cleanup removes whitespace-only notes", 1, reopened.deleteEmptyNotes())
        check("exit cleanup preserves nonempty notes", 1, reopened.notes.count)
        check("exit cleanup selects a remaining note", reopened.notes.first?.id, reopened.selectedID)
        check(
            "exit cleanup records a tombstone", true,
            reopened.syncSnapshot.tombstones.contains { $0.id == emptyID })

        let synced = SpotterNote(content: "# Synced", createdAt: fixedDate)
        reopened.replace(notes: [synced], selectedID: synced.id)
        await reopened.flush()
        check("sync replaces notes", [synced], reopened.notes)
        check("sync restores selected note", synced.id, reopened.selectedID)

        let document = NoteSyncDocument(notes: reopened.notes, selectedID: reopened.selectedID)
        let encodedDocument = try! document.encoded()
        let decodedDocument = try! NoteSyncDocument(json: encodedDocument)
        check("legacy sync document round-trips", document, decodedDocument)
        check("legacy sync document keeps selection", synced.id, decodedDocument.selectedID)

        let newerDate = fixedDate.addingTimeInterval(60)
        let remoteEdit = SpotterNote(
            id: synced.id, content: "# Remote", createdAt: fixedDate, updatedAt: newerDate)
        reopened.applyRemoteSnapshot(NoteSyncSnapshot(notes: [remoteEdit], tombstones: []))
        check("newer remote edit wins", "# Remote", reopened.selectedNote?.content)
        let tiedDeletion = NoteTombstone(id: synced.id, deletedAt: newerDate)
        reopened.applyRemoteSnapshot(NoteSyncSnapshot(notes: [], tombstones: [tiedDeletion]))
        check("deletion wins an exact timestamp tie", nil, reopened.selectedNote)

        let olderEdit = SpotterNote(
            id: synced.id, content: "# Older", createdAt: fixedDate, updatedAt: fixedDate)
        let merged = NoteSyncMerge.merging(
            NoteSyncSnapshot(notes: [], tombstones: [tiedDeletion]),
            with: NoteSyncSnapshot(notes: [olderEdit], tombstones: []))
        check("older edit cannot resurrect a deletion", 0, merged.notes.count)

        // A deletion is absorbing: the other Mac's clock is not a vote on whether it happened, and
        // a tombstone that lost was dropped from the snapshot, so the note could never die again.
        let laterEdit = SpotterNote(
            id: synced.id, content: "# Later", createdAt: fixedDate,
            updatedAt: newerDate.addingTimeInterval(600))
        let afterDeletion = NoteSyncMerge.merging(
            NoteSyncSnapshot(notes: [], tombstones: [tiedDeletion]),
            with: NoteSyncSnapshot(notes: [laterEdit], tombstones: []))
        check("a later edit cannot resurrect a deletion either", 0, afterDeletion.notes.count)
        check("the tombstone survives the edit that beat it", 1, afterDeletion.tombstones.count)
        check(
            "an absorbing deletion is order-independent", afterDeletion,
            NoteSyncMerge.merging(
                NoteSyncSnapshot(notes: [laterEdit], tombstones: []),
                with: NoteSyncSnapshot(notes: [], tombstones: [tiedDeletion])))
        reopened.applyRemoteSnapshot(NoteSyncSnapshot(notes: [laterEdit], tombstones: []))
        check("the store refuses to resurrect a deleted note", nil, reopened.selectedNote)

        let futureDocument = Data(
            "{\"version\":2,\"notes\":[],\"selectedID\":null}".utf8)
        let rejectsFutureDocument: Bool
        do {
            _ = try NoteSyncDocument(json: futureDocument)
            rejectsFutureDocument = false
        } catch {
            rejectsFutureDocument = true
        }
        check("newer sync documents are rejected", true, rejectsFutureDocument)

        check(
            "a third dash completes a rule and opens the line under it", "-\n",
            NoteEngine.horizontalRuleCompletion(forLinePrefix: "--", inserting: "-"))
        check(
            "a fourth dash is just a dash", nil,
            NoteEngine.horizontalRuleCompletion(forLinePrefix: "---", inserting: "-"))
        check(
            "a bullet is not a rule", nil,
            NoteEngine.horizontalRuleCompletion(forLinePrefix: "- item", inserting: "-"))
        check(
            "underscores rule too", "_\n",
            NoteEngine.horizontalRuleCompletion(forLinePrefix: "__", inserting: "_"))

        check(
            "an answered sum reports its expression", "129+92",
            NoteEngine.arithmeticAnswer(inLine: "129+92=221")?.expression)
        check(
            "an answered sum reports its answer", "221",
            NoteEngine.arithmeticAnswer(inLine: "129+92=221")?.result)
        check(
            "a broken formula still reports, so the editor can mark it", "12+",
            NoteEngine.arithmeticAnswer(inLine: "12+=(?)")?.expression)
        check(
            "an answer inside a list item drops its marker when evaluated", "2+2",
            NoteEngine.arithmeticAnswer(inLine: "- [ ] 2+2=4")
                .flatMap { NoteEngine.arithmeticExpression(inLinePrefix: $0.expression) })
        check(
            "prose with an equals sign is not an answer", nil,
            NoteEngine.arithmeticAnswer(inLine: "todo = ship it"))
        check(
            "an unanswered sum is left alone", nil,
            NoteEngine.arithmeticAnswer(inLine: "129+92="))
        check(
            "a dangling operator is still a formula", "12+",
            NoteEngine.arithmeticCandidate(inLinePrefix: "12+"))
        check(
            "prose is not a formula", nil,
            NoteEngine.arithmeticCandidate(inLinePrefix: "ship it "))
        check(
            "a quantity is not a formula", nil,
            NoteEngine.arithmeticCandidate(inLinePrefix: "5 kg "))
        check(
            "a URL is not an answer", nil,
            NoteEngine.arithmeticAnswer(inLine: "https://example.com/x=1"))
        check(
            "a full-width equals keeps its line answered", "129+92",
            NoteEngine.arithmeticAnswer(inLine: "129+92＝221")?.expression)
        check(
            "a full-width equals reports its answer", "221",
            NoteEngine.arithmeticAnswer(inLine: "129+92＝221")?.result)
        check(
            "a Chinese line keeps its answer", "12+3",
            NoteEngine.arithmeticAnswer(inLine: "总计：12+3=15")
                .flatMap { NoteEngine.arithmeticExpression(inLinePrefix: $0.expression) })
        check(
            "Chinese prose with an equals sign is not an answer", nil,
            NoteEngine.arithmeticAnswer(inLine: "待办＝发布"))
        check("a Chinese title survives markup stripping", "会议记录", NoteEngine.title(in: "# 会议记录\n正文"))
        check(
            "a Chinese checklist continues", .continueWith("- [ ] "),
            NoteEngine.listContinuation(after: "- [ ] 写文档"))
        // Return on an item that "looks" empty deletes the whole line, so what counts as empty may
        // only ever be the ASCII blanks Markdown pads with. An input method in full-width mode types
        // U+3000 for the space bar, and `CharacterSet.whitespaces` counts it — and a non-breaking
        // space — as blank, which silently deleted a character the user had typed.
        check(
            "an ideographic space is content, not an empty item", .continueWith("- "),
            NoteEngine.listContinuation(after: "- \u{3000}"))
        check(
            "an ideographic space keeps a checklist item", .continueWith("- [ ] "),
            NoteEngine.listContinuation(after: "- [ ] \u{3000}\u{3000}"))
        check(
            "an ideographic space keeps a numbered item", .continueWith("3. "),
            NoteEngine.listContinuation(after: "2. \u{3000}"))
        check(
            "a non-breaking space is content too", .continueWith("- "),
            NoteEngine.listContinuation(after: "- \u{00A0}"))
        check(
            "ASCII padding still exits the list", .endList,
            NoteEngine.listContinuation(after: "-  \t "))

        // Decorations are collected by a pass that stands down while an input method holds a
        // composition, so they have to be moved onto the text as it stands now. An insertion before
        // a marker shifts it, one after it leaves it alone, and an edit through it drops it — a disc
        // drawn from an unadjusted range lands on the composing text while its own marker, cleared
        // by the same pass, is never drawn at all.
        let marker = NSRange(location: 4, length: 1)
        check(
            "a marker after an insertion shifts", NSRange(location: 9, length: 1),
            NoteEngine.adjusting(
                marker, forEdit: NSRange(location: 3, length: 0), changeInLength: 5,
                documentLength: 20))
        check(
            "a marker before an insertion stays", marker,
            NoteEngine.adjusting(
                marker, forEdit: NSRange(location: 6, length: 0), changeInLength: 5,
                documentLength: 20))
        check(
            "an insertion at a marker's own start shifts it", NSRange(location: 6, length: 1),
            NoteEngine.adjusting(
                marker, forEdit: NSRange(location: 4, length: 0), changeInLength: 2,
                documentLength: 20))
        check(
            "an insertion at a marker's own end leaves it", marker,
            NoteEngine.adjusting(
                marker, forEdit: NSRange(location: 5, length: 0), changeInLength: 2,
                documentLength: 20))
        check(
            "a marker the edit ran through is dropped", nil,
            NoteEngine.adjusting(
                marker, forEdit: NSRange(location: 3, length: 3), changeInLength: -2,
                documentLength: 8))
        check(
            "a marker past the end of the document is dropped", nil,
            NoteEngine.adjusting(
                marker, forEdit: NSRange(location: 0, length: 6), changeInLength: -6,
                documentLength: 0))
        check(
            "a block grows around an edit inside it", NSRange(location: 2, length: 12),
            NoteEngine.adjusting(
                NSRange(location: 2, length: 10), forEdit: NSRange(location: 5, length: 0),
                changeInLength: 2, documentLength: 20))
        check(
            "a block shrinks around a deletion inside it", NSRange(location: 2, length: 7),
            NoteEngine.adjusting(
                NSRange(location: 2, length: 10), forEdit: NSRange(location: 5, length: 3),
                changeInLength: -3, documentLength: 17))

        // The marker strip, on the Mac and on iOS, draws this store's order and selection and nothing else.
        let stripFile = directory.appendingPathComponent("strip.json")
        let stripSuite = "spotter.note.strip.tests.\(UUID().uuidString)"
        let stripDefaults = UserDefaults(suiteName: stripSuite)!
        defer { stripDefaults.removePersistentDomain(forName: stripSuite) }
        var stripClock = fixedDate
        let strip = NoteStore(fileURL: stripFile, defaults: stripDefaults, now: { stripClock })
        strip.updateSelectedContent("# Oldest")
        let oldestID = strip.selectedID!
        stripClock = fixedDate.addingTimeInterval(10)
        let middleID = strip.createNote(content: "# 🧭 Middle")
        stripClock = fixedDate.addingTimeInterval(20)
        let newestID = strip.createNote(content: "# Newest 🆕")
        check("markers run newest first", [newestID, middleID, oldestID], strip.notes.map(\.id))
        check("each marker comes from its own title", ["🆕", "🧭", nil], strip.notes.map(\.titleEmoji))
        check("a new Note is the one selected", newestID, strip.selectedID)
        strip.select(strip.notes[2])
        stripClock = fixedDate.addingTimeInterval(30)
        strip.updateSelectedContent("# Oldest\nedited")
        check("an edit moves its marker to the front", [oldestID, newestID, middleID], strip.notes.map(\.id))
        check("an edit keeps its Note selected", oldestID, strip.selectedID)
        check("previous wraps from the first marker to the last", middleID, strip.selectAdjacent(.previous)?.id)
        check("next wraps from the last marker to the first", oldestID, strip.selectAdjacent(.next)?.id)
        check("next steps to the following marker", newestID, strip.selectAdjacent(.next)?.id)
        await strip.flush()
        let stripReopened = NoteStore(fileURL: stripFile, defaults: stripDefaults, now: { stripClock })
        check("the open Note is remembered across launches", newestID, stripReopened.selectedID)
        check("the order is remembered across launches", [oldestID, newestID, middleID], stripReopened.notes.map(\.id))
        let spareID = strip.createNote(content: "# Spare")
        strip.select(strip.notes[2])
        strip.delete(strip.notes[0])
        check("deleting another Note leaves the selection alone", newestID, strip.selectedID)
        check("the deleted Note leaves the strip", [oldestID, newestID, middleID], strip.notes.map(\.id))
        check("the deleted Note is tombstoned", true, strip.syncSnapshot.tombstones.contains { $0.id == spareID })
        strip.delete(strip.notes[1])
        check("deleting the open Note selects the one that takes its place", middleID, strip.selectedID)
        strip.delete(strip.notes[1])
        check("deleting the last marker selects the one before it", oldestID, strip.selectedID)
        strip.delete(strip.notes[0])
        check("deleting the only Note leaves nothing selected", nil, strip.selectedID)
        check("an empty strip has nowhere to navigate", nil, strip.selectAdjacent(.next)?.id)
        check("an empty store still creates and selects", strip.createNote(), strip.selectedID)

        // Tints: a color is a user modification that syncs, but never one that reorders the list.
        let tintFile = directory.appendingPathComponent("tints.json")
        let tintSuite = "spotter.note.tint.tests.\(UUID().uuidString)"
        let tintDefaults = UserDefaults(suiteName: tintSuite)!
        defer { tintDefaults.removePersistentDomain(forName: tintSuite) }
        var clock = fixedDate
        let tinted = NoteStore(fileURL: tintFile, defaults: tintDefaults, now: { clock })
        tinted.updateSelectedContent("First")
        let firstID = tinted.selectedID!
        clock = fixedDate.addingTimeInterval(10)
        let latestID = tinted.createNote(content: "Second")
        check("a new note starts untinted", nil, tinted.selectedNote?.tint)

        clock = fixedDate.addingTimeInterval(20)
        tinted.setTint(.blue, for: firstID)
        let recolored = tinted.notes.first { $0.id == firstID }
        check("tint applies", NoteTint.blue, recolored?.tint)
        check("tint bumps the sync timestamp", clock, recolored?.updatedAt)
        check("tint leaves the order timestamp alone", fixedDate, recolored?.contentUpdatedAt)
        check("tint does not reorder the list", latestID, tinted.notes.first?.id)
        await tinted.flush()
        let reopenedTints = NoteStore(fileURL: tintFile, defaults: tintDefaults, now: { clock })
        check("tint persists", NoteTint.blue, reopenedTints.notes.first { $0.id == firstID }?.tint)
        check("reopening keeps the untinted order", latestID, reopenedTints.notes.first?.id)
        reopenedTints.setTint(nil, for: firstID)
        check("a tint can be cleared", nil, reopenedTints.notes.first { $0.id == firstID }?.tint)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let legacyNote = Data(
            """
            {"id":"\(firstID.uuidString)","content":"Legacy","createdAt":"2023-11-14T22:13:20Z",\
            "updatedAt":"2023-11-14T22:13:20Z"}
            """.utf8)
        let decodedLegacy = try! decoder.decode(SpotterNote.self, from: legacyNote)
        check("a pre-tint note decodes untinted", nil, decodedLegacy.tint)
        check(
            "a pre-tint note orders by its edit time", decodedLegacy.updatedAt,
            decodedLegacy.contentUpdatedAt)
        let futureTint = Data(
            """
            {"id":"\(firstID.uuidString)","content":"Future","createdAt":"2023-11-14T22:13:20Z",\
            "updatedAt":"2023-11-14T22:13:20Z","tint":"chartreuse"}
            """.utf8)
        let decodedFutureTint = try? decoder.decode(SpotterNote.self, from: futureTint)
        check("an unknown tint reads as untinted rather than failing", "Future", decodedFutureTint?.content)
        check("an unknown tint reads as no tint", nil, decodedFutureTint?.tint ?? nil)

        let redTwin = SpotterNote(
            id: firstID, content: "Same", createdAt: fixedDate, updatedAt: fixedDate, tint: .red)
        let blueTwin = SpotterNote(
            id: firstID, content: "Same", createdAt: fixedDate, updatedAt: fixedDate, tint: .blue)
        check(
            "identical notes with different tints converge",
            NoteSyncMerge.preferred(.note(redTwin), .note(blueTwin)),
            NoteSyncMerge.preferred(.note(blueTwin), .note(redTwin)))

        let bulletLine = "- alpha\n- beta\n"
        let indented = NoteEngine.applyingListIndent(
            .indent, to: bulletLine, selection: NSRange(location: 4, length: 0))
        check(
            "tab mid-line nests the caret's list line",
            "  - alpha\n- beta\n", indented?.text ?? "")
        check(
            "the caret rides its line through the indent",
            NSRange(location: 6, length: 0), indented?.selection ?? NSRange())
        let outdented = NoteEngine.applyingListIndent(
            .outdent, to: "  - alpha\n", selection: NSRange(location: 6, length: 0))
        check("shift-tab removes one indent unit", "- alpha\n", outdented?.text ?? "")
        let tabOutdent = NoteEngine.applyingListIndent(
            .outdent, to: "\t1. one\n", selection: NSRange(location: 3, length: 0))
        check("a legacy tab level outdents whole", "1. one\n", tabOutdent?.text ?? "")
        let span = NoteEngine.applyingListIndent(
            .indent, to: "- a\nplain\n- b\n", selection: NSRange(location: 0, length: 12))
        check(
            "a spanning selection indents only its list lines",
            "  - a\nplain\n  - b\n", span?.text ?? "")
        check(
            "tab on prose is not an indent",
            true, NoteEngine.applyingListIndent(
                .indent, to: "just prose\n", selection: NSRange(location: 3, length: 0)) == nil)

        func deletion(_ text: String, _ caret: Int, _ length: Int = 0) -> NSRange? {
            NoteEngine.listMarkerDeletion(
                in: text, selection: NSRange(location: caret, length: length))
        }
        check("delete takes a whole todo marker", NSRange(location: 0, length: 6), deletion("- [ ] task", 6))
        check("delete takes a whole bullet marker", NSRange(location: 0, length: 2), deletion("- item", 2))
        check("delete takes a starred bullet marker", NSRange(location: 0, length: 2), deletion("* item", 2))
        check("delete takes a whole ordered marker", NSRange(location: 0, length: 3), deletion("1. item", 3))
        check("delete takes a two-digit ordered marker", NSRange(location: 0, length: 4), deletion("10. item", 4))
        check(
            "delete takes an indented todo's indentation with it",
            NSRange(location: 0, length: 8), deletion("  - [ ] task", 8))
        check(
            "delete takes a twice-nested bullet's indentation with it",
            NSRange(location: 0, length: 6), deletion("    - item", 6))
        check(
            "delete takes a legacy tab indent with it",
            NSRange(location: 0, length: 4), deletion("\t1. item", 4))
        check("delete empties an empty item", NSRange(location: 0, length: 2), deletion("- ", 2))
        check("delete empties an empty todo", NSRange(location: 0, length: 6), deletion("- [ ] ", 6))
        check(
            "delete finds the marker on a later line",
            NSRange(location: 6, length: 2), deletion("intro\n- item", 8))
        check("a caret in the item's text deletes normally", nil, deletion("- item", 4))
        check("a caret at the line's start deletes normally", nil, deletion("- item", 0))
        check("a caret opening a later line deletes normally", nil, deletion("intro\n- item", 6))
        check("a caret inside the todo marker deletes normally", nil, deletion("- [ ] task", 4))
        check("a selection deletes normally", nil, deletion("- [ ] task", 6, 4))
        check("prose deletes normally", nil, deletion("plain text", 5))
        check(
            "a marker inside a fence is literal text", nil,
            deletion("```\n- item\n```", 6))
        check("a caret past the end deletes normally", nil, deletion("- item", 99))

        // ── Notes folder sync: format, naming and reconciliation ────────────────────────────────
        // Every removal the reconciler can emit must be one of these two provably safe cases.
        func removalsAreSafe(_ plan: NoteFolderPlan) -> Bool {
            plan.removals.values.allSatisfy {
                switch $0 {
                case .deleted, .redundantDuplicate: true
                }
            }
        }

        let folderClock = fixedDate.addingTimeInterval(1_000)
        var forkCounter = 0
        let formatID = UUID(uuidString: "00000000-0000-0000-0000-0000000000FF")!
        func nextID() -> UUID {
            forkCounter += 1
            return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", forkCounter))!
        }

        // Round-trip fidelity: the body is the user's Markdown and must come back byte-for-byte.
        let hostileBody = """
            # Title

            ---
            not: front matter
            ---

            ```
            ---
            ```
            trailing spaces   \u{000D}
            emoji 👋 and a tab\tinside

            """
        let roundTripNote = SpotterNote(
            id: formatID, content: hostileBody, createdAt: fixedDate,
            updatedAt: fixedDate.addingTimeInterval(5),
            contentUpdatedAt: fixedDate.addingTimeInterval(5), tint: .mint)
        let roundTripFile = NoteFolderDocument.serialize(roundTripNote)
        switch NoteFolderDocument.parse(roundTripFile, newID: nextID, now: { folderClock }) {
        case .note(let parsed, let extras):
            check("a note round-trips its body byte-for-byte", hostileBody, parsed.content)
            check("a note round-trips its id", roundTripNote.id, parsed.id)
            check("a note round-trips its tint", NoteTint.mint, parsed.tint)
            check("a note round-trips created", roundTripNote.createdAt, parsed.createdAt)
            check("a note round-trips updated", roundTripNote.updatedAt, parsed.updatedAt)
            check(
                "a note round-trips content-updated", roundTripNote.contentUpdatedAt,
                parsed.contentUpdatedAt)
            check("a Spotter header leaves no extras", [], extras)
            check(
                "serialising a parsed note reproduces the file", roundTripFile,
                NoteFolderDocument.serialize(parsed))
        default:
            failures += 1
            print("FAIL  a serialized note parses back as a note")
        }

        // Hostile inputs: nothing here may drop a byte the user wrote.
        func parsedContent(_ text: String) -> String? {
            switch NoteFolderDocument.parse(text, newID: nextID, now: { folderClock }) {
            case .note(let note, _): note.content
            case .adopted(let note): note.content
            case .ignored: nil
            }
        }
        let plainMarkdown = "# Shopping\n- milk\n"
        check("a hand-written file becomes a note", plainMarkdown, parsedContent(plainMarkdown))
        let humanFrontMatter = "---\ntitle: Mine\ntags: [a]\n---\nBody\n"
        check(
            "front matter without a spotter id is body, not a header", humanFrontMatter,
            parsedContent(humanFrontMatter))
        let unclosed = "---\nspotter-id: \(formatID.uuidString)\nstill open\n"
        check("an unclosed fence keeps the whole file", unclosed, parsedContent(unclosed))
        let badID = "---\nspotter-id: not-a-uuid\n---\nBody\n"
        check("a malformed id keeps the whole file", badID, parsedContent(badID))
        check("an empty file is not a note", nil, parsedContent(""))
        check("a whitespace-only file is not a note", nil, parsedContent("  \n\t\n"))
        let unknownTint = "---\nspotter-id: \(formatID.uuidString)\ntint: chartreuse\n---\nBody"
        check("an unknown tint keeps the note", "Body", parsedContent(unknownTint))
        switch NoteFolderDocument.parse(unknownTint, newID: nextID, now: { folderClock }) {
        case .note(let note, _): check("an unknown tint reads as untinted", nil, note.tint)
        default:
            failures += 1
            print("FAIL  an unknown tint still parses as a note")
        }
        let missingDates = "---\nspotter-id: \(formatID.uuidString)\n---\nBody"
        switch NoteFolderDocument.parse(missingDates, newID: nextID, now: { folderClock }) {
        case .note(let note, _):
            check("a header with no dates reads as just-appeared", folderClock, note.updatedAt)
        default:
            failures += 1
            print("FAIL  a header with no dates still parses as a note")
        }
        let withExtras = "---\nspotter-id: \(formatID.uuidString)\nauthor: me\n---\nBody"
        switch NoteFolderDocument.parse(withExtras, newID: nextID, now: { folderClock }) {
        case .note(let note, let extras):
            check("a foreign header line is kept", ["author: me"], extras)
            check(
                "a foreign header line survives a rewrite", true,
                NoteFolderDocument.serialize(note, extras: extras).contains("author: me"))
            check(
                "a foreign line can never close the block", false,
                NoteFolderDocument.serialize(note, extras: ["---", "spotter-id: x"])
                    .contains("spotter-id: x"))
        default:
            failures += 1
            print("FAIL  a foreign header line still parses as a note")
        }

        let twins = [
            SpotterNote(id: nextID(), content: "# Same", createdAt: fixedDate),
            SpotterNote(id: nextID(), content: "# Same", createdAt: fixedDate.addingTimeInterval(1)),
        ]
        let twinNames = NoteFileName.names(for: twins)
        check("a filename uses the full ID", twins[0].id.uuidString + ".md", twinNames[twins[0].id])
        check("equal titles keep separate IDs", twins[1].id.uuidString + ".md", twinNames[twins[1].id])
        check("names do not depend on order", twinNames, NoteFileName.names(for: twins.reversed()))
        check("an occupied ID is deferred, never suffixed", nil,
            NoteFileName.names(for: [twins[0]], reserved: [NoteFileName.name(for: twins[0].id).lowercased()])[twins[0].id])
        var changedTitle = twins[0]
        changedTitle.content = "# /Very different: title?"
        check("retitling cannot change a path", twinNames[twins[0].id], NoteFileName.names(for: [changedTitle])[twins[0].id])

        // Reconciliation.
        let noteA = SpotterNote(
            id: nextID(), content: "# Alpha\nbody", createdAt: fixedDate, updatedAt: fixedDate)
        let localOnly = NoteSyncSnapshot(notes: [noteA], tombstones: [])

        // A folder that has never seen this note gets it written, not the note dropped.
        let emptyFolderPlan = NoteFolderReconciler.plan(
            local: localOnly, scan: NoteFolderScan(files: []), pass: .steady, newID: nextID,
            now: { folderClock })
        check("an empty folder keeps every local note", 1, emptyFolderPlan.snapshot.notes.count)
        check("an empty folder is written, not read as deletions", 0, emptyFolderPlan.removals.count)
        check(
            "a note with no file yet is written", true,
            emptyFolderPlan.placements.first?.needsWrite == true)
        check(
            "a new file gets the ID name", NoteFileName.name(for: noteA.id),
            emptyFolderPlan.placements.first?.desiredName)

        let blankPlan = NoteFolderReconciler.plan(
            local: NoteSyncSnapshot(
                notes: [SpotterNote(id: nextID(), content: "  ", createdAt: fixedDate)],
                tombstones: []),
            scan: NoteFolderScan(files: []), pass: .steady, newID: nextID, now: { folderClock })
        check("a blank note writes no file", false, blankPlan.hasFileWork)
        check("a blank note is still a note", 1, blankPlan.snapshot.notes.count)

        // A file that exists but has not downloaded is present, not gone.
        let placeholderScan = NoteFolderScan(files: [NoteFolderFile(name: NoteFileName.name(for: noteA.id), contents: nil)])
        let placeholderPlan = NoteFolderReconciler.plan(
            local: localOnly, scan: placeholderScan, pass: .steady, newID: nextID,
            now: { folderClock })
        check("an undownloaded file is deferred", [NoteFileName.name(for: noteA.id)], placeholderPlan.deferred)
        check("an undownloaded file is never removed", 0, placeholderPlan.removals.count)
        check("an undownloaded file keeps its local note", 1, placeholderPlan.snapshot.notes.count)
        check(
            "an undownloaded file never produces an extra copy", nil,
            placeholderPlan.placements.first?.desiredName)

        // A missing file is not a deletion; only the ledger is.
        let liveFile = NoteFolderFile(
            name: NoteFileName.name(for: noteA.id), contents: NoteFolderDocument.serialize(noteA))
        let deletion = NoteTombstone(id: noteA.id, deletedAt: fixedDate.addingTimeInterval(30))
        let deletionPlan = NoteFolderReconciler.plan(
            local: localOnly,
            scan: NoteFolderScan(files: [liveFile], ledger: .readable([deletion])),
            pass: .steady, newID: nextID, now: { folderClock })
        check("a ledger deletion removes the note", 0, deletionPlan.snapshot.notes.count)
        check("a ledger deletion removes its file", 1, deletionPlan.removals.count)
        check(
            "a removal is always an explicit deletion", NoteFolderRemoval.deleted(noteA.id),
            deletionPlan.removals[NoteFileName.name(for: noteA.id)])
        check("removals stay provably safe", true, removalsAreSafe(deletionPlan))

        // The other Mac was offline, kept editing, and comes back with its own copy. The deletion
        // still stands: it is the one unambiguous signal here, and the file is already in the Trash.
        let revived = SpotterNote(
            id: noteA.id, content: "# Alpha again", createdAt: fixedDate,
            updatedAt: fixedDate.addingTimeInterval(60))
        let revivePlan = NoteFolderReconciler.plan(
            local: NoteSyncSnapshot(notes: [revived], tombstones: []),
            scan: NoteFolderScan(files: [], ledger: .readable([deletion])),
            pass: .steady, newID: nextID, now: { folderClock })
        check("an edit after the deletion does not outlive it", 0, revivePlan.snapshot.notes.count)
        check("the ledger keeps a tombstone an edit tried to beat", 1, revivePlan.snapshot.tombstones.count)
        check("a deletion nothing changed rewrites no ledger", nil, revivePlan.ledger)
        check("a returning Mac writes no file for a deleted note", 0, revivePlan.placements.count)

        // Same thing with the file still there: it is removed, not written back.
        let revivedFile = NoteFolderFile(
            name: "Alpha.md", contents: NoteFolderDocument.serialize(revived))
        let reviveWithFilePlan = NoteFolderReconciler.plan(
            local: NoteSyncSnapshot(notes: [revived], tombstones: []),
            scan: NoteFolderScan(files: [revivedFile], ledger: .readable([deletion])),
            pass: .steady, newID: nextID, now: { folderClock })
        check("a resurrected file is removed", 1, reviveWithFilePlan.removals.count)
        check(
            "and removed as the explicit deletion it is", NoteFolderRemoval.deleted(noteA.id),
            reviveWithFilePlan.removals["Alpha.md"])
        check("removals stay provably safe for a late edit", true, removalsAreSafe(reviveWithFilePlan))

        // An unreadable ledger is never rewritten and never deletes anything.
        let blindPlan = NoteFolderReconciler.plan(
            local: localOnly,
            scan: NoteFolderScan(files: [liveFile], ledger: .unavailable),
            pass: .steady, newID: nextID, now: { folderClock })
        check("an unreadable ledger is left alone", nil, blindPlan.ledger)
        check("an unreadable ledger deletes nothing", 0, blindPlan.removals.count)
        check("an unreadable ledger keeps every note", 1, blindPlan.snapshot.notes.count)

        // A retitle updates the same ID file without any move or removal.
        let retitled = SpotterNote(
            id: noteA.id, content: "# Beta\nbody", createdAt: fixedDate,
            updatedAt: fixedDate.addingTimeInterval(90))
        let retitlePlan = NoteFolderReconciler.plan(
            local: NoteSyncSnapshot(notes: [retitled], tombstones: []),
            scan: NoteFolderScan(files: [liveFile]), pass: .steady, newID: nextID,
            now: { folderClock })
        check("a retitle never moves the file", false, retitlePlan.placements.first?.needsMove == true)
        check("a retitle keeps the same file", NoteFileName.name(for: noteA.id), retitlePlan.placements.first?.currentName)
        check(
            "a retitle keeps the ID path", NoteFileName.name(for: noteA.id),
            retitlePlan.placements.first?.desiredName)
        check("a retitle removes nothing", 0, retitlePlan.removals.count)

        // Two files under one id.
        let identicalTwin = NoteFolderFile(
            name: "Alpha copy.md", contents: NoteFolderDocument.serialize(noteA))
        let duplicatePlan = NoteFolderReconciler.plan(
            local: localOnly, scan: NoteFolderScan(files: [liveFile, identicalTwin]),
            pass: .steady, newID: nextID, now: { folderClock })
        check("an identical duplicate collapses to one note", 1, duplicatePlan.snapshot.notes.count)
        check("exactly one of the two files is removed", 1, duplicatePlan.removals.count)
        check(
            "the removed copy is the redundant one",
            [NoteFolderRemoval.redundantDuplicate(noteA.id)], Array(duplicatePlan.removals.values))
        check(
            "the survivor still takes the canonical name", NoteFileName.name(for: noteA.id),
            duplicatePlan.placements.first?.desiredName)
        check("removals stay provably safe for duplicates", true, removalsAreSafe(duplicatePlan))

        let unicodeNote = SpotterNote(id: nextID(), content: "# Caf\u{00E9}", createdAt: fixedDate)
        let unicodeRaw = NoteFolderDocument.serialize(unicodeNote)
        let unicodePlan = NoteFolderReconciler.plan(
            local: NoteSyncSnapshot(notes: [unicodeNote], tombstones: []),
            scan: NoteFolderScan(files: [
                NoteFolderFile(name: NoteFileName.name(for: unicodeNote.id), contents: unicodeRaw),
                NoteFolderFile(name: "Unicode copy.md", contents: unicodeRaw.replacingOccurrences(of: "\u{00E9}", with: "e\u{0301}")),
            ]), pass: .steady, newID: nextID, now: { folderClock })
        check("equivalent Unicode with different bytes is not removed", 0, unicodePlan.removals.count)

        let divergentTwin = NoteFolderFile(
            name: "Alpha copy.md",
            contents: NoteFolderDocument.serialize(
                SpotterNote(
                    id: noteA.id, content: "# Alpha\ndifferent", createdAt: fixedDate,
                    updatedAt: fixedDate.addingTimeInterval(1))))
        // In steady state a second file under one id is a filesystem race — iCloud delivering a
        // retitle's create and delete in either order — not a second version. The newer file is the
        // note; the other is left where it is, so replication can finish clearing it.
        let forkPlan = NoteFolderReconciler.plan(
            local: localOnly, scan: NoteFolderScan(files: [liveFile, divergentTwin]),
            pass: .steady, newID: nextID, now: { folderClock })
        check("a divergent duplicate id stays one note", 1, forkPlan.snapshot.notes.count)
        check("a divergent duplicate removes nothing", 0, forkPlan.removals.count)
        check("a divergent duplicate forks nothing in steady state", 0, forkPlan.forked.count)
        check("the newer of the two files is the note", "# Alpha\ndifferent", forkPlan.snapshot.notes.first?.content)
        check("the divergent canonical file is not overwritten", nil, forkPlan.placements.first?.desiredName)

        // The adoption pass still keeps both, for the reason `NoteFolderPass` gives.
        let forkAdoptionPlan = NoteFolderReconciler.plan(
            local: localOnly, scan: NoteFolderScan(files: [liveFile, divergentTwin]),
            pass: .adoption, newID: nextID, now: { folderClock })
        check("the first pass keeps both texts", 2, forkAdoptionPlan.snapshot.notes.count)
        check("the first pass reports the fork", 1, forkAdoptionPlan.forked.count)
        check("the first pass removes nothing", 0, forkAdoptionPlan.removals.count)

        // ── The 1.5.29 resurrection: a fork must never launder a tombstone ───────────────────────
        // Deleting a note while the folder still holds two files under its id used to mint a fresh
        // id for the losing text. A fresh id has no tombstone, so the note came straight back and
        // could never be deleted again.
        let racedDeletion = NoteTombstone(id: noteA.id, deletedAt: fixedDate.addingTimeInterval(300))
        let launderPlan = NoteFolderReconciler.plan(
            local: NoteSyncSnapshot(notes: [], tombstones: [racedDeletion]),
            scan: NoteFolderScan(
                files: [liveFile, divergentTwin], ledger: .readable([racedDeletion])),
            pass: .steady, newID: nextID, now: { folderClock })
        check("a deletion beats a contested pair", 0, launderPlan.snapshot.notes.count)
        check("neither file is forked back to life", 0, launderPlan.forked.count)
        check("both files of the deleted id are removed", 2, launderPlan.removals.count)
        check("removals stay provably safe when a pair is deleted", true, removalsAreSafe(launderPlan))
        check("nothing is written back", 0, launderPlan.placements.count)

        // The same on the once-per-Mac pass, which forks freely but never past a tombstone.
        let launderAdoptionPlan = NoteFolderReconciler.plan(
            local: NoteSyncSnapshot(notes: [], tombstones: [racedDeletion]),
            scan: NoteFolderScan(
                files: [liveFile, divergentTwin], ledger: .readable([racedDeletion])),
            pass: .adoption, newID: nextID, now: { folderClock })
        check("the first pass cannot launder a tombstone either", 0, launderAdoptionPlan.snapshot.notes.count)
        check("and forks nothing past it", 0, launderAdoptionPlan.forked.count)

        // A tombstoned note whose file reappears from the other Mac stays deleted.
        let reappeared = NoteFolderReconciler.plan(
            local: NoteSyncSnapshot(notes: [], tombstones: [racedDeletion]),
            scan: NoteFolderScan(files: [liveFile]), pass: .steady, newID: nextID,
            now: { folderClock })
        check("a reappearing file does not revive its note", 0, reappeared.snapshot.notes.count)
        check("a reappearing file is removed again", 1, reappeared.removals.count)
        check(
            "the deletion is published to the ledger", [racedDeletion], reappeared.ledger)

        // A retitle observed mid-move: the two-step move's `~<uuid>.md` half and the new name reach
        // the other Mac together. One note, no fork, and the stray half is left alone.
        let retitledNote = SpotterNote(
            id: noteA.id, content: "# Alpha renamed\nbody", createdAt: fixedDate,
            updatedAt: fixedDate.addingTimeInterval(120))
        let midMoveScan = NoteFolderScan(files: [
            NoteFolderFile(
                name: NoteFolderFormat.temporaryName(for: noteA.id),
                contents: NoteFolderDocument.serialize(noteA)),
            NoteFolderFile(
                name: "Alpha renamed.md", contents: NoteFolderDocument.serialize(retitledNote)),
        ])
        let midMovePlan = NoteFolderReconciler.plan(
            local: localOnly, scan: midMoveScan, pass: .steady, newID: nextID, now: { folderClock })
        check("a retitle seen mid-move stays one note", 1, midMovePlan.snapshot.notes.count)
        check("a retitle seen mid-move forks nothing", 0, midMovePlan.forked.count)
        check("a retitle seen mid-move removes nothing", 0, midMovePlan.removals.count)
        check("a retitle seen mid-move settles on the new title", "Alpha renamed", midMovePlan.snapshot.notes.first?.title)
        check("a legacy retitle is migrated to its ID", true, midMovePlan.placements.first?.needsMove == true)

        // And the plain shape of the same race: both names present, one id, no marker.
        let midRetitleScan = NoteFolderScan(files: [
            liveFile,
            NoteFolderFile(
                name: "Alpha renamed.md", contents: NoteFolderDocument.serialize(retitledNote)),
        ])
        let midRetitlePlan = NoteFolderReconciler.plan(
            local: localOnly, scan: midRetitleScan, pass: .steady, newID: nextID,
            now: { folderClock })
        check("both names of one retitle stay one note", 1, midRetitlePlan.snapshot.notes.count)
        check("both names of one retitle fork nothing", 0, midRetitlePlan.forked.count)
        check("both names of one retitle ask for no file work", false, midRetitlePlan.hasFileWork)

        // An ordinary two-Mac edit collision still merges rather than duplicating.
        let myEdit = SpotterNote(
            id: noteA.id, content: "# Alpha\nmine", createdAt: fixedDate,
            updatedAt: fixedDate.addingTimeInterval(400))
        let theirEdit = NoteFolderFile(
            name: "Alpha.md",
            contents: NoteFolderDocument.serialize(
                SpotterNote(
                    id: noteA.id, content: "# Alpha\ntheirs", createdAt: fixedDate,
                    updatedAt: fixedDate.addingTimeInterval(500))))
        let collisionPlan = NoteFolderReconciler.plan(
            local: NoteSyncSnapshot(notes: [myEdit], tombstones: []),
            scan: NoteFolderScan(files: [theirEdit]), pass: .steady, newID: nextID,
            now: { folderClock })
        check("an ordinary edit collision merges", 1, collisionPlan.snapshot.notes.count)
        check("an ordinary edit collision duplicates nothing", 0, collisionPlan.forked.count)
        check(
            "the newer edit wins an ordinary collision", "# Alpha\ntheirs",
            collisionPlan.snapshot.notes.first?.content)

        // The first pass after a folder is adopted keeps both sides; every pass after it merges.
        let writtenHere = "# Alpha\nwritten here"
        let writtenThere = "# Alpha\nwritten on the other Mac"
        let divergedLocally = NoteSyncSnapshot(
            notes: [
                SpotterNote(
                    id: noteA.id, content: writtenHere, createdAt: fixedDate,
                    updatedAt: fixedDate.addingTimeInterval(200))
            ], tombstones: [])
        let divergedFile = NoteFolderFile(
            name: "Alpha.md",
            contents: NoteFolderDocument.serialize(
                SpotterNote(
                    id: noteA.id, content: writtenThere, createdAt: fixedDate,
                    updatedAt: fixedDate.addingTimeInterval(100))))
        let adoptionPlan = NoteFolderReconciler.plan(
            local: divergedLocally, scan: NoteFolderScan(files: [divergedFile]), pass: .adoption,
            newID: nextID, now: { folderClock })
        check(
            "the first pass keeps both sides of a divergence", 2, adoptionPlan.snapshot.notes.count)
        check("the first pass reports the loser as a fork", 1, adoptionPlan.forked.count)
        check(
            "the first pass keeps this Mac's text", true,
            adoptionPlan.snapshot.notes.contains { $0.content == writtenHere })
        check(
            "the first pass keeps the folder's text", true,
            adoptionPlan.snapshot.notes.contains { $0.content == writtenThere })
        check("the first pass removes nothing", 0, adoptionPlan.removals.count)
        check("both sides of a divergence get a file", 2, adoptionPlan.placements.count)
        check("removals stay provably safe on the first pass", true, removalsAreSafe(adoptionPlan))

        let steadyPlan = NoteFolderReconciler.plan(
            local: divergedLocally, scan: NoteFolderScan(files: [divergedFile]), pass: .steady,
            newID: nextID, now: { folderClock })
        check("a steady pass still merges to one note", 1, steadyPlan.snapshot.notes.count)
        check(
            "a steady pass lets the newer edit win", writtenHere,
            steadyPlan.snapshot.notes.first?.content)
        check("a steady pass forks nothing", 0, steadyPlan.forked.count)

        // The other direction: the folder is newer, so the copy on this Mac is the one forked.
        let folderIsNewer = NoteFolderFile(
            name: "Alpha.md",
            contents: NoteFolderDocument.serialize(
                SpotterNote(
                    id: noteA.id, content: writtenThere, createdAt: fixedDate,
                    updatedAt: fixedDate.addingTimeInterval(400))))
        let losingLocalPlan = NoteFolderReconciler.plan(
            local: divergedLocally, scan: NoteFolderScan(files: [folderIsNewer]), pass: .adoption,
            newID: nextID, now: { folderClock })
        check(
            "a local copy that loses the first pass is kept too", 2,
            losingLocalPlan.snapshot.notes.count)
        check(
            "the winning file stays where it is", "Alpha.md",
            losingLocalPlan.placements.first { $0.id == noteA.id }?.currentName)
        check(
            "the forked text gets a file of its own", 1,
            losingLocalPlan.placements.filter { $0.currentName == nil }.count)

        // Nothing differs, so the first pass must not manufacture a duplicate.
        let identicalAdoptionPlan = NoteFolderReconciler.plan(
            local: localOnly, scan: NoteFolderScan(files: [liveFile]), pass: .adoption,
            newID: nextID, now: { folderClock })
        check(
            "the first pass keeps one note when nothing differs", 1,
            identicalAdoptionPlan.snapshot.notes.count)
        check(
            "the first pass forks nothing when nothing differs", 0,
            identicalAdoptionPlan.forked.count)
        check(
            "the first pass writes nothing when nothing differs", false,
            identicalAdoptionPlan.hasFileWork)

        // An empty folder has no divergence to keep, so both passes must plan the same thing.
        let emptyAdoptionPlan = NoteFolderReconciler.plan(
            local: localOnly, scan: NoteFolderScan(files: []), pass: .adoption, newID: nextID,
            now: { folderClock })
        check("an empty folder plans the same either way", emptyFolderPlan, emptyAdoptionPlan)

        // An explicit deletion is a decision, not a divergence: the first pass must not undo it.
        let lateDeletion = NoteTombstone(id: noteA.id, deletedAt: fixedDate.addingTimeInterval(500))
        let deletedDivergencePlan = NoteFolderReconciler.plan(
            local: localOnly,
            scan: NoteFolderScan(files: [divergedFile], ledger: .readable([lateDeletion])),
            pass: .adoption, newID: nextID, now: { folderClock })
        check(
            "a won deletion survives the first pass", 0, deletedDivergencePlan.snapshot.notes.count)
        check("a won deletion is never forked back to life", 0, deletedDivergencePlan.forked.count)

        // An external editor changes the body without touching the header.
        let externallyEdited = NoteFolderFile(
            name: "Alpha.md",
            contents: NoteFolderDocument.serialize(
                SpotterNote(
                    id: noteA.id, content: "# Alpha\nedited in BBEdit", createdAt: fixedDate,
                    updatedAt: fixedDate)),
            modifiedAt: fixedDate.addingTimeInterval(500))
        let externalPlan = NoteFolderReconciler.plan(
            local: localOnly, scan: NoteFolderScan(files: [externallyEdited]),
            pass: .steady, newID: nextID, now: { folderClock })
        check(
            "an outside edit is not overwritten", "# Alpha\nedited in BBEdit",
            externalPlan.snapshot.notes.first?.content)

        // A hand-written file joins the folder as a note without disturbing anything else.
        let strayScan = NoteFolderScan(files: [
            liveFile,
            NoteFolderFile(name: "scratch.md", contents: "just some thoughts"),
            NoteFolderFile(name: "empty.md", contents: "\n\n"),
            NoteFolderFile(name: "readme.txt", contents: "not a note"),
        ])
        let strayPlan = NoteFolderReconciler.plan(
            local: localOnly, scan: strayScan, pass: .steady, newID: nextID, now: { folderClock })
        check("a stray Markdown file is adopted", 2, strayPlan.snapshot.notes.count)
        check("a blank stray file is left alone", true, strayPlan.deferred.contains("empty.md"))
        check("nothing stray is ever removed", 0, strayPlan.removals.count)

        // ── Notes folder sync: a real temporary directory ───────────────────────────────────────
        let folder = directory.appendingPathComponent("notes-folder", isDirectory: true)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let trashFolder = directory.appendingPathComponent("test-trash", isDirectory: true)
        try! FileManager.default.createDirectory(at: trashFolder, withIntermediateDirectories: true)
        let io = NoteFolderIO(trash: { url in
            try FileManager.default.moveItem(at: url, to: trashFolder.appendingPathComponent(UUID().uuidString + ".md"))
        })

        let liveNote = SpotterNote(
            id: nextID(), content: hostileBody, createdAt: fixedDate, updatedAt: fixedDate,
            contentUpdatedAt: fixedDate, tint: .blue)
        var diskLocal = NoteSyncSnapshot(notes: [liveNote], tombstones: [])
        var diskPlan = NoteFolderReconciler.plan(
            local: diskLocal, scan: try! await io.scan(folder: folder), pass: .steady,
            newID: nextID, now: { folderClock })
        try! await io.apply(diskPlan, in: folder)
        check(
            "the note reaches the folder under its ID", true,
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(NoteFileName.name(for: liveNote.id)).path))

        let reread = NoteFolderReconciler.plan(
            local: diskLocal, scan: try! await io.scan(folder: folder), pass: .steady,
            newID: nextID, now: { folderClock })
        check("a written folder needs no further work", false, reread.hasFileWork)
        check("a written folder changes no note", diskLocal.notes, reread.snapshot.notes)
        check(
            "the body survives the real write and read", hostileBody,
            reread.snapshot.notes.first?.content)
        check(
            "the tint survives the real write and read", NoteTint.blue,
            reread.snapshot.notes.first?.tint)

        // A retitle updates the same ID path.
        let renamedNote = SpotterNote(
            id: liveNote.id, content: "# Renamed\nbody", createdAt: fixedDate,
            updatedAt: fixedDate.addingTimeInterval(120),
            contentUpdatedAt: fixedDate.addingTimeInterval(120), tint: .blue)
        diskLocal = NoteSyncSnapshot(notes: [renamedNote], tombstones: [])
        diskPlan = NoteFolderReconciler.plan(
            local: diskLocal, scan: try! await io.scan(folder: folder), pass: .steady,
            newID: nextID, now: { folderClock })
        try! await io.apply(diskPlan, in: folder)
        let afterRename = try! FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".md") }.sorted()
        check("a retitle leaves exactly one file", [NoteFileName.name(for: liveNote.id)], afterRename)

        // A file dropped into the folder by hand becomes a note on the next pass.
        try! "# Dropped in\nby hand".write(
            to: folder.appendingPathComponent("dropped.md"), atomically: true, encoding: .utf8)
        diskPlan = NoteFolderReconciler.plan(
            local: diskLocal, scan: try! await io.scan(folder: folder), pass: .steady,
            newID: nextID, now: { folderClock })
        try! await io.apply(diskPlan, in: folder)
        check("a dropped file becomes a note", 2, diskPlan.snapshot.notes.count)
        diskLocal = diskPlan.snapshot
        check(
            "an adopted file is migrated to its ID", true,
            FileManager.default.fileExists(
                atPath: folder.appendingPathComponent(NoteFileName.name(for: diskLocal.notes.first { $0.content.hasPrefix("# Dropped in") }!.id)).path))
        let adoptedRoundTrip = NoteFolderReconciler.plan(
            local: diskLocal, scan: try! await io.scan(folder: folder), pass: .steady,
            newID: nextID, now: { folderClock })
        check("an adopted file settles immediately", false, adoptedRoundTrip.hasFileWork)
        check(
            "an adopted file keeps its text", "# Dropped in\nby hand",
            adoptedRoundTrip.snapshot.notes.first { $0.content.hasPrefix("# Dropped in") }?.content)

        // Deleting a note removes its file and records the deletion in the ledger.
        let deletedNote = diskLocal.notes.first { $0.content.hasPrefix("# Dropped in") }!
        diskLocal = NoteSyncSnapshot(
            notes: diskLocal.notes.filter { $0.id != deletedNote.id },
            tombstones: [
                NoteTombstone(id: deletedNote.id, deletedAt: folderClock.addingTimeInterval(300))
            ])
        diskPlan = NoteFolderReconciler.plan(
            local: diskLocal, scan: try! await io.scan(folder: folder), pass: .steady,
            newID: nextID, now: { folderClock })
        try! await io.apply(diskPlan, in: folder)
        check(
            "a deleted note's file goes away", false,
            FileManager.default.fileExists(
                atPath: folder.appendingPathComponent(NoteFileName.name(for: deletedNote.id)).path))
        check(
            "the deletion is recorded in the ledger", true,
            FileManager.default.fileExists(
                atPath: folder.appendingPathComponent(NoteFolderFormat.ledgerFileName).path))

        // A second Mac reading that folder learns the deletion and does not resurrect the note.
        let otherMac = NoteSyncSnapshot(notes: [deletedNote, renamedNote], tombstones: [])
        let otherPlan = NoteFolderReconciler.plan(
            local: otherMac, scan: try! await io.scan(folder: folder), pass: .steady,
            newID: nextID, now: { folderClock })
        check("another Mac applies the deletion", 1, otherPlan.snapshot.notes.count)
        check(
            "another Mac keeps the surviving note", renamedNote.id, otherPlan.snapshot.notes.first?.id)

        // ── The 1.5.29 resurrection, over the real folder ────────────────────────────────────────
        // A retitle in flight: iCloud has delivered the new name while the old one is still there,
        // both carrying one id. This used to fork the older text to a fresh identifier — a note per
        // title state — and then let a deletion be laundered through that fresh identifier.
        let racedID = nextID()
        let racedBefore = SpotterNote(
            id: racedID, content: "# Disney\nplan", createdAt: fixedDate,
            updatedAt: folderClock.addingTimeInterval(10),
            contentUpdatedAt: folderClock.addingTimeInterval(10))
        let racedAfter = SpotterNote(
            id: racedID, content: "# Disney trip\nplan", createdAt: fixedDate,
            updatedAt: folderClock.addingTimeInterval(20),
            contentUpdatedAt: folderClock.addingTimeInterval(20))
        try! NoteFolderDocument.serialize(racedBefore).write(
            to: folder.appendingPathComponent("Disney.md"), atomically: true, encoding: .utf8)
        try! NoteFolderDocument.serialize(racedAfter).write(
            to: folder.appendingPathComponent("Disney trip.md"), atomically: true, encoding: .utf8)
        var racedLocal = NoteSyncSnapshot(
            notes: diskLocal.notes + [racedBefore], tombstones: diskLocal.tombstones)
        var racedPlan = NoteFolderReconciler.plan(
            local: racedLocal, scan: try! await io.scan(folder: folder), pass: .steady,
            newID: nextID, now: { folderClock })
        check(
            "an in-flight retitle on disk makes no second note", 1,
            racedPlan.snapshot.notes.filter { $0.title.hasPrefix("Disney") }.count)
        check("an in-flight retitle on disk forks nothing", 0, racedPlan.forked.count)
        try! await io.apply(racedPlan, in: folder)
        check(
            "and the file it did not choose is left alone", true,
            FileManager.default.fileExists(atPath: folder.appendingPathComponent("Disney.md").path))

        // Now delete it while the folder still holds that contested pair.
        racedLocal = NoteSyncSnapshot(
            notes: racedPlan.snapshot.notes.filter { $0.id != racedID },
            tombstones: racedPlan.snapshot.tombstones
                + [NoteTombstone(id: racedID, deletedAt: folderClock.addingTimeInterval(600))])
        racedPlan = NoteFolderReconciler.plan(
            local: racedLocal, scan: try! await io.scan(folder: folder), pass: .steady,
            newID: nextID, now: { folderClock })
        try! await io.apply(racedPlan, in: folder)
        check("deleting a contested note forks nothing", 0, racedPlan.forked.count)
        let survivingDisneyFiles = try! FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix("Disney") }.sorted()
        check("both legacy files of the deleted note are gone", [String](), survivingDisneyFiles)
        check("the deleted ID file is gone", false,
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(NoteFileName.name(for: racedID)).path))

        // The deletion sticks: a pass over the folder brings nothing back.
        let settled = NoteFolderReconciler.plan(
            local: racedPlan.snapshot, scan: try! await io.scan(folder: folder), pass: .steady,
            newID: nextID, now: { folderClock })
        check("the deleted note does not come back", 0, settled.snapshot.notes.filter { $0.title.hasPrefix("Disney") }.count)
        check("the deleted note needs no further file work", false, settled.hasFileWork)

        // And the other Mac, offline through all of that, comes back with its own edited copy.
        let staleMac = NoteSyncSnapshot(
            notes: [
                SpotterNote(
                    id: racedID, content: "# Disney trip\nplan, edited offline",
                    createdAt: fixedDate, updatedAt: folderClock.addingTimeInterval(900),
                    contentUpdatedAt: folderClock.addingTimeInterval(900))
            ], tombstones: [])
        let staleMacPlan = NoteFolderReconciler.plan(
            local: staleMac, scan: try! await io.scan(folder: folder), pass: .steady,
            newID: nextID, now: { folderClock })
        check(
            "an offline Mac applies the deletion instead of undoing it", false,
            staleMacPlan.snapshot.notes.contains { $0.id == racedID })
        check(
            "an offline Mac writes no file for it", false,
            staleMacPlan.placements.contains { $0.id == racedID })
        check("an offline Mac forks nothing", 0, staleMacPlan.forked.count)

        // Migration and ordinary edits must never use the Trash as a version store.
        let migrationFolder = directory.appendingPathComponent("id-migration", isDirectory: true)
        try! FileManager.default.createDirectory(at: migrationFolder, withIntermediateDirectories: true)
        func trashCount() -> Int { (try! FileManager.default.contentsOfDirectory(atPath: trashFolder.path)).count }
        func planFor(_ snapshot: NoteSyncSnapshot, in folder: URL) async -> NoteFolderPlan {
            NoteFolderReconciler.plan(local: snapshot, scan: try! await io.scan(folder: folder),
                pass: .steady, newID: nextID, now: { folderClock })
        }
        var migrating = SpotterNote(id: nextID(), content: "# Legacy title\nkeep me", createdAt: fixedDate, tint: .green)
        let legacyURL = migrationFolder.appendingPathComponent("Legacy title.md")
        let stableURL = migrationFolder.appendingPathComponent(NoteFileName.name(for: migrating.id))
        let extras = ["author: original"]
        try! NoteFolderDocument.serialize(migrating, extras: extras).write(to: legacyURL, atomically: true, encoding: .utf8)
        let trashBeforeMigration = trashCount()
        var migrationLocal = NoteSyncSnapshot(notes: [migrating], tombstones: [])
        let migrationPlan = await planFor(migrationLocal, in: migrationFolder)
        check("a legacy file migrates without a deletion", 0, migrationPlan.removals.count)
        try! await io.apply(migrationPlan, in: migrationFolder)
        check("migration preserves every file byte", NoteFolderDocument.serialize(migrating, extras: extras), try! String(contentsOf: stableURL, encoding: .utf8))
        check("migration removes the old name by moving it", false, FileManager.default.fileExists(atPath: legacyURL.path))
        check("migration produces no trash", trashBeforeMigration, trashCount())
        check("migration only happens once", false, (await planFor(migrationLocal, in: migrationFolder)).hasFileWork)
        for index in 1...12 {
            migrating.content = "# Retitle \(index)\nkeep me"
            migrating.updatedAt = fixedDate.addingTimeInterval(Double(index))
            migrating.contentUpdatedAt = migrating.updatedAt
            migrationLocal = NoteSyncSnapshot(notes: [migrating], tombstones: [])
            let plan = await planFor(migrationLocal, in: migrationFolder)
            check("retitle \(index) has no move", false, plan.placements.contains(where: \.needsMove))
            check("retitle \(index) has no deletion", 0, plan.removals.count)
            try! await io.apply(plan, in: migrationFolder)
        }
        check("repeated retitles keep exactly one ID file", [stableURL.lastPathComponent], try! FileManager.default.contentsOfDirectory(atPath: migrationFolder.path))
        check("repeated retitles produce no trash", trashBeforeMigration, trashCount())
        check("retitles preserve extra header fields", true, (try! String(contentsOf: stableURL, encoding: .utf8)).contains("author: original"))

        let copyURL = migrationFolder.appendingPathComponent("Legacy copy.md")
        try! FileManager.default.copyItem(at: stableURL, to: copyURL)
        let cleanupPlan = await planFor(migrationLocal, in: migrationFolder)
        check("an identical copy has a cleanup reason", NoteFolderRemoval.redundantDuplicate(migrating.id), cleanupPlan.removals[copyURL.lastPathComponent])
        try! await io.apply(cleanupPlan, in: migrationFolder)
        check("identical-copy cleanup bypasses Trash", trashBeforeMigration, trashCount())
        check("identical-copy cleanup preserves the survivor", NoteFolderDocument.serialize(migrating, extras: extras), try! String(contentsOf: stableURL, encoding: .utf8))

        try! NoteFolderDocument.serialize(migrating, extras: ["author: different"]).write(to: copyURL, atomically: true, encoding: .utf8)
        let extrasPlan = await planFor(migrationLocal, in: migrationFolder)
        check("different foreign metadata is not redundant", 0, extrasPlan.removals.count)
        let metadataAdoption = NoteFolderReconciler.plan(local: migrationLocal,
            scan: try! await io.scan(folder: migrationFolder), pass: .adoption, newID: nextID, now: { folderClock })
        check("metadata-only differences do not fork notes", 0, metadataAdoption.forked.count)
        try! FileManager.default.removeItem(at: copyURL)

        // Revalidate under folder coordination before any write, move or permanent duplicate cleanup.
        try! FileManager.default.copyItem(at: stableURL, to: copyURL)
        let staleCleanup = await planFor(migrationLocal, in: migrationFolder)
        let changedCopy = "# Edited after the scan\nunique writing"
        try! changedCopy.write(to: copyURL, atomically: true, encoding: .utf8)
        var refusedStaleCleanup = false
        do { try await io.apply(staleCleanup, in: migrationFolder) }
        catch NoteFolderIO.Failure.changedDuringSync { refusedStaleCleanup = true }
        catch { failures += 1; print("FAIL unexpected cleanup error: \(error)") }
        check("a changed duplicate aborts cleanup", true, refusedStaleCleanup)
        check("a changed duplicate keeps its new bytes", changedCopy, try! String(contentsOf: copyURL, encoding: .utf8))
        try! FileManager.default.removeItem(at: copyURL)

        try! FileManager.default.moveItem(at: stableURL, to: legacyURL)
        let occupiedPlan = await planFor(migrationLocal, in: migrationFolder)
        try! "# Arrived after scan".write(to: stableURL, atomically: true, encoding: .utf8)
        var refusedOccupied = false
        do { try await io.apply(occupiedPlan, in: migrationFolder) }
        catch NoteFolderIO.Failure.changedDuringSync { refusedOccupied = true }
        catch { failures += 1; print("FAIL unexpected occupied-path error: \(error)") }
        check("migration refuses a newly occupied ID path", true, refusedOccupied)
        check("a newly occupied ID path stays untouched", "# Arrived after scan", try! String(contentsOf: stableURL, encoding: .utf8))
        check("failed migration preserves its source", true, FileManager.default.fileExists(atPath: legacyURL.path))
        try! FileManager.default.removeItem(at: stableURL)
        try! await io.apply(await planFor(migrationLocal, in: migrationFolder), in: migrationFolder)

        let deleteID = NoteTombstone(id: migrating.id, deletedAt: folderClock)
        let deleteLocal = NoteSyncSnapshot(notes: [], tombstones: [deleteID])
        let failedTrash = NoteFolderIO(trash: { _ in throw CocoaError(.fileWriteNoPermission) })
        var refusedTrash = false
        do { try await failedTrash.apply(await planFor(deleteLocal, in: migrationFolder), in: migrationFolder) }
        catch { refusedTrash = true }
        check("Trash failure remains a failure", true, refusedTrash)
        check("Trash failure never permanently deletes a note", true, FileManager.default.fileExists(atPath: stableURL.path))
        check("deletion intent precedes removing its file", .readable([deleteID]), try! await io.scan(folder: migrationFolder).ledger)
        try! await io.apply(await planFor(deleteLocal, in: migrationFolder), in: migrationFolder)
        check("an explicit deletion uses Trash exactly once", trashBeforeMigration + 1, trashCount())
        check("an explicit deletion leaves no ID file", false, FileManager.default.fileExists(atPath: stableURL.path))
        check("a completed deletion is idempotent", false, (await planFor(deleteLocal, in: migrationFolder)).hasFileWork)

        let emptyDraft = SpotterNote(id: nextID(), content: "# ", createdAt: fixedDate)
        let emptyDraftPlan = await planFor(NoteSyncSnapshot(notes: [emptyDraft], tombstones: [deleteID]), in: migrationFolder)
        check("an empty H1 draft writes no file", 0, emptyDraftPlan.placements.count)
        check("an empty H1 draft creates no file work", false, emptyDraftPlan.hasFileWork)
        let emptyDeleted = NoteSyncSnapshot(notes: [], tombstones: [deleteID,
            NoteTombstone(id: emptyDraft.id, deletedAt: folderClock)])
        try! await io.apply(await planFor(emptyDeleted, in: migrationFolder), in: migrationFolder)
        check("closing an empty draft creates no trash", trashBeforeMigration + 1, trashCount())

        // Even malformed legacy filenames can be swapped without replacing either note.
        let swapFolder = directory.appendingPathComponent("id-swap", isDirectory: true)
        try! FileManager.default.createDirectory(at: swapFolder, withIntermediateDirectories: true)
        let firstSwap = SpotterNote(id: nextID(), content: "# First", createdAt: fixedDate)
        let secondSwap = SpotterNote(id: nextID(), content: "# Second", createdAt: fixedDate)
        let firstURL = swapFolder.appendingPathComponent(NoteFileName.name(for: firstSwap.id))
        let secondURL = swapFolder.appendingPathComponent(NoteFileName.name(for: secondSwap.id))
        try! NoteFolderDocument.serialize(firstSwap).write(to: secondURL, atomically: true, encoding: .utf8)
        try! NoteFolderDocument.serialize(secondSwap).write(to: firstURL, atomically: true, encoding: .utf8)
        let swapLocal = NoteSyncSnapshot(notes: [firstSwap, secondSwap], tombstones: [])
        try! await io.apply(await planFor(swapLocal, in: swapFolder), in: swapFolder)
        check("a cyclic migration keeps the first note", NoteFolderDocument.serialize(firstSwap), try! String(contentsOf: firstURL, encoding: .utf8))
        check("a cyclic migration keeps the second note", NoteFolderDocument.serialize(secondSwap), try! String(contentsOf: secondURL, encoding: .utf8))
        check("a cyclic migration leaves no staging file", 2, try! FileManager.default.contentsOfDirectory(atPath: swapFolder.path).count)
        check("cyclic migration never uses Trash", trashBeforeMigration + 1, trashCount())
        let interruptedURL = swapFolder.appendingPathComponent(NoteFolderFormat.temporaryName(for: firstSwap.id))
        try! FileManager.default.moveItem(at: firstURL, to: interruptedURL)
        try! await io.apply(await planFor(swapLocal, in: swapFolder), in: swapFolder)
        check("an interrupted staged migration preserves its ID", NoteFolderDocument.serialize(firstSwap), try! String(contentsOf: firstURL, encoding: .utf8))
        check("an interrupted staged migration settles", false, (await planFor(swapLocal, in: swapFolder)).hasFileWork)

        // A canonical path occupied by a directory or symlink is not an editable note file.
        let blockedFolder = directory.appendingPathComponent("id-blocked", isDirectory: true)
        try! FileManager.default.createDirectory(at: blockedFolder, withIntermediateDirectories: true)
        let blockedURL = blockedFolder.appendingPathComponent(NoteFileName.name(for: firstSwap.id))
        try! FileManager.default.createDirectory(at: blockedURL, withIntermediateDirectories: true)
        let blockedLocal = NoteSyncSnapshot(notes: [firstSwap], tombstones: [])
        check("a directory at the ID path blocks writes", 0, (await planFor(blockedLocal, in: blockedFolder)).placements.count)
        try! FileManager.default.removeItem(at: blockedURL)
        try! FileManager.default.createSymbolicLink(at: blockedURL, withDestinationURL: firstURL)
        check("a symlink at the ID path blocks writes", 0, (await planFor(blockedLocal, in: blockedFolder)).placements.count)

        // ── The adoption flag, against real defaults and a real folder ──────────────────────────
        let adoptionSuite = "spotter.note.adoption.\(UUID().uuidString)"
        let adoptionDefaults = UserDefaults(suiteName: adoptionSuite)!
        defer { adoptionDefaults.removePersistentDomain(forName: adoptionSuite) }
        let adoption = NoteFolderAdoption(defaults: adoptionDefaults)
        check(
            "a folder nobody just chose reconciles normally", NoteFolderPass.steady, adoption.pass)
        adoption.begin()
        check("choosing a folder starts an adoption", NoteFolderPass.adoption, adoption.pass)
        // A relaunch is nothing more than a second reader over the same persisted defaults.
        check(
            "the adoption survives a relaunch", NoteFolderPass.adoption,
            NoteFolderAdoption(defaults: UserDefaults(suiteName: adoptionSuite)!).pass)

        let adoptedFolder = directory.appendingPathComponent("adopted", isDirectory: true)
        try! FileManager.default.createDirectory(
            at: adoptedFolder, withIntermediateDirectories: true)
        let sharedID = nextID()
        let sharedFile = NoteFolderDocument.serialize(
            SpotterNote(
                id: sharedID, content: "# Shared\nfrom the other Mac", createdAt: fixedDate,
                updatedAt: fixedDate.addingTimeInterval(50)))
        try! sharedFile.write(
            to: adoptedFolder.appendingPathComponent("Shared.md"), atomically: true,
            encoding: .utf8)
        let adoptingLocal = NoteSyncSnapshot(
            notes: [
                SpotterNote(
                    id: sharedID, content: "# Shared\nfrom this Mac", createdAt: fixedDate,
                    updatedAt: fixedDate.addingTimeInterval(80))
            ], tombstones: [])
        let firstPass = NoteFolderReconciler.plan(
            local: adoptingLocal, scan: try! await io.scan(folder: adoptedFolder),
            pass: adoption.pass, newID: nextID, now: { folderClock })
        check("an adopted folder's divergence is kept whole", 2, firstPass.snapshot.notes.count)

        // The folder vanishes between the plan and the write, which is the manager's failure path:
        // it clears the flag only past `io.apply`, so the pass stays an adoption.
        try! FileManager.default.removeItem(at: adoptedFolder)
        var applyFailed = false
        do { try await io.apply(firstPass, in: adoptedFolder) } catch { applyFailed = true }
        if !applyFailed { adoption.finish() }
        check("a pass that cannot write fails", true, applyFailed)
        check("a failed pass leaves the adoption pending", NoteFolderPass.adoption, adoption.pass)

        try! FileManager.default.createDirectory(
            at: adoptedFolder, withIntermediateDirectories: true)
        try! sharedFile.write(
            to: adoptedFolder.appendingPathComponent("Shared.md"), atomically: true,
            encoding: .utf8)
        let retriedPass = NoteFolderReconciler.plan(
            local: firstPass.snapshot, scan: try! await io.scan(folder: adoptedFolder),
            pass: adoption.pass, newID: nextID, now: { folderClock })
        try! await io.apply(retriedPass, in: adoptedFolder)
        adoption.finish()
        check(
            "a retried adoption does not fork the same text twice", 2,
            retriedPass.snapshot.notes.count)
        check(
            "both texts reach the folder", 2,
            try! FileManager.default.contentsOfDirectory(atPath: adoptedFolder.path)
                .filter { $0.hasSuffix(".md") }.count)
        check("a completed pass clears the flag", NoteFolderPass.steady, adoption.pass)
        check(
            "the cleared flag survives a relaunch too", NoteFolderPass.steady,
            NoteFolderAdoption(defaults: UserDefaults(suiteName: adoptionSuite)!).pass)

        // A folder whose volume has no Trash keeps a deleted Note's file; the ledger is the deletion.
        let noTrashFolder = directory.appendingPathComponent("no-trash", isDirectory: true)
        try! FileManager.default.createDirectory(at: noTrashFolder, withIntermediateDirectories: true)
        let keptNote = SpotterNote(id: nextID(), content: "# Kept\nbody", createdAt: fixedDate)
        let goneNote = SpotterNote(id: nextID(), content: "# Gone\nbody", createdAt: fixedDate)
        let goneName = NoteFileName.name(for: goneNote.id)
        let goneURL = noTrashFolder.appendingPathComponent(goneName)
        try! NoteFolderDocument.serialize(goneNote).write(to: goneURL, atomically: true, encoding: .utf8)
        let attempts = TrashAttempts()
        let noTrash = NoteFolderIO(trash: { _ in
            attempts.count += 1
            throw NoteFolderIO.TrashUnavailable()
        })
        let goneTombstone = NoteTombstone(id: goneNote.id, deletedAt: folderClock)
        let noTrashLocal = NoteSyncSnapshot(notes: [keptNote], tombstones: [goneTombstone])
        let firstNoTrash = await planFor(noTrashLocal, in: noTrashFolder)
        check("a deletion is planned whether or not a Trash exists", NoteFolderRemoval.deleted(goneNote.id), firstNoTrash.removals[goneName])
        var retainedNames: [String]? = nil
        do { retainedNames = try await noTrash.apply(firstNoTrash, in: noTrashFolder) }
        catch { failures += 1; print("FAIL a missing Trash failed the pass: \(error)") }
        check("a missing Trash is reported, not thrown", [goneName], retainedNames)
        check("a missing Trash never deletes the file", NoteFolderDocument.serialize(goneNote), try! String(contentsOf: goneURL, encoding: .utf8))
        check("the tombstone still reaches the ledger", .readable([goneTombstone]), try! await io.scan(folder: noTrashFolder).ledger)
        check("the rest of the pass is still written", NoteFolderDocument.serialize(keptNote),
            try? String(contentsOf: noTrashFolder.appendingPathComponent(NoteFileName.name(for: keptNote.id)), encoding: .utf8))
        let settledNoTrash = await planFor(noTrashLocal, in: noTrashFolder)
        check("the reconciler keeps planning the removal", true, settledNoTrash.hasFileWork)
        check("a retained file stays reported", [goneName], try! await noTrash.apply(settledNoTrash, in: noTrashFolder))
        check("a settled deletion is not attempted again", 1, attempts.count)
        var editedGone = goneNote
        editedGone.content = "# Gone\nedited on a Mac that was offline"
        editedGone.updatedAt = folderClock.addingTimeInterval(60)
        try! NoteFolderDocument.serialize(editedGone).write(to: goneURL, atomically: true, encoding: .utf8)
        let editedNoTrash = await planFor(noTrashLocal, in: noTrashFolder)
        check("an edit after the deletion does not revive it", 1, editedNoTrash.snapshot.notes.count)
        check("a changed retained file is tried again", [goneName], try! await noTrash.apply(editedNoTrash, in: noTrashFolder))
        check("a changed retained file costs one more attempt", 2, attempts.count)
        check("a changed retained file keeps its new bytes", NoteFolderDocument.serialize(editedGone), try! String(contentsOf: goneURL, encoding: .utf8))
        let hardTrashFailure = NoteFolderIO(trash: { _ in throw CocoaError(.featureUnsupported) })
        var hardFailureThrew = false
        do { try await hardTrashFailure.apply(editedNoTrash, in: noTrashFolder) } catch { hardFailureThrew = true }
        check("only the explicit signal relaxes a Trash failure", true, hardFailureThrew)
        try! await io.apply(await planFor(noTrashLocal, in: noTrashFolder), in: noTrashFolder)
        check("a device with a Trash finishes the deletion", false, FileManager.default.fileExists(atPath: goneURL.path))
        check("nothing stays retained once the file is gone", [], try! await noTrash.apply(await planFor(noTrashLocal, in: noTrashFolder), in: noTrashFolder))

        // The Mac remembers the folder as a path, iOS as a bookmark; both persist through one seam.
        let locationSuite = "spotter-note-location-\(UUID().uuidString)"
        let locationDefaults = UserDefaults(suiteName: locationSuite)!
        let chosenFolder = directory.appendingPathComponent("chosen folder", isDirectory: true)
        try! FileManager.default.createDirectory(at: chosenFolder, withIntermediateDirectories: true)
        let unstandardized = directory.appendingPathComponent("elsewhere/../chosen folder", isDirectory: true)
        let pathLocation = NoteFolderLocation.path(defaults: locationDefaults)
        check("no folder is remembered at first", NoteFolderLocation.Saved.none, pathLocation.load())
        let savedPath = try! pathLocation.save(unstandardized)
        check("the Mac syncs with the standardized folder", unstandardized.standardizedFileURL, savedPath)
        check("the Mac persists a path under its existing key", unstandardized.standardizedFileURL.path, locationDefaults.string(forKey: "note.folder-sync.path"))
        check("the Mac stores no bookmark", nil, locationDefaults.data(forKey: "note.folder-sync.bookmark"))
        check("a saved path loads back", .folder(URL(fileURLWithPath: unstandardized.standardizedFileURL.path)), pathLocation.load())
        pathLocation.access(savedPath)()
        pathLocation.clear()
        check("clearing forgets the path", NoteFolderLocation.Saved.none, pathLocation.load())

        func realPath(_ url: URL) -> String { url.resolvingSymlinksInPath().path }
        func loadedPath(_ location: NoteFolderLocation) -> String? {
            if case .folder(let url) = location.load() { return realPath(url) }
            return nil
        }
        let bookmarkLocation = NoteFolderLocation.bookmark(defaults: locationDefaults)
        check("no bookmark is remembered at first", NoteFolderLocation.Saved.none, bookmarkLocation.load())
        let savedBookmark = try! bookmarkLocation.save(chosenFolder)
        check("a bookmark resolves to the chosen folder", realPath(chosenFolder), realPath(savedBookmark))
        check("iOS never writes the Mac's path key", nil, locationDefaults.string(forKey: "note.folder-sync.path"))
        check("iOS persists a bookmark", true, locationDefaults.data(forKey: "note.folder-sync.bookmark") != nil)
        check("a saved bookmark loads back", realPath(chosenFolder), loadedPath(bookmarkLocation))
        check("a second reader resolves the same bookmark", realPath(chosenFolder),
            loadedPath(.bookmark(defaults: UserDefaults(suiteName: locationSuite)!)))
        bookmarkLocation.access(savedBookmark)()
        let renamedFolder = directory.appendingPathComponent("renamed folder", isDirectory: true)
        try! FileManager.default.moveItem(at: chosenFolder, to: renamedFolder)
        check("a bookmark follows a renamed folder", realPath(renamedFolder), loadedPath(bookmarkLocation))
        try! FileManager.default.removeItem(at: renamedFolder)
        check("a folder that is gone is unresolvable, never no folder", .unresolvable, bookmarkLocation.load())
        check("an unresolvable bookmark is kept for a later start", true, locationDefaults.data(forKey: "note.folder-sync.bookmark") != nil)
        locationDefaults.set(Data("not a bookmark".utf8), forKey: "note.folder-sync.bookmark")
        check("a corrupt bookmark is unresolvable", .unresolvable, bookmarkLocation.load())
        var refusedMissingFolder = false
        do { _ = try bookmarkLocation.save(renamedFolder) } catch { refusedMissingFolder = true }
        check("a folder that cannot be bookmarked is refused", true, refusedMissingFolder)
        bookmarkLocation.clear()
        check("clearing forgets the bookmark", NoteFolderLocation.Saved.none, bookmarkLocation.load())
        locationDefaults.removePersistentDomain(forName: locationSuite)

        func status(error: String? = nil, connected: Bool = true, unavailable: Bool = false, working: Bool = false,
            pending: Int = 0, synced: Date? = nil, device: String = "this Mac") -> String {
            NoteFolderStatus.text(error: error, isConnected: connected, isUnavailable: unavailable, isWorking: working,
                pendingDownloads: pending, lastSyncedAt: synced, device: device)
        }
        check("the Mac's off wording is unchanged", "Off · Notes stay on this Mac", status(connected: false))
        check("iOS names its own device", "Off · Notes stay on this iPhone", status(connected: false, device: "this iPhone"))
        check("a lost folder never reads as off",
            "The Notes folder can’t be found · Notes stay on this iPad until you choose it again",
            status(connected: false, unavailable: true, device: "this iPad"))
        check("an error outranks every other status", "Couldn’t sync", status(error: "Couldn’t sync", working: true, pending: 2))
        check("a running pass says so", "Syncing…", status(working: true, pending: 2))
        check("one pending file is singular", "Waiting for 1 file to become available…", status(pending: 1))
        check("pending files are plural", "Waiting for 3 files to become available…", status(pending: 3))
        check("a folder not yet read is waiting", "Waiting for the folder…", status())
        check("a finished pass is up to date", "Up to date · " + fixedDate.formatted(date: .omitted, time: .shortened), status(synced: fixedDate))

        // The whole folder disappearing is an error, never a set of deletions.
        try! FileManager.default.removeItem(at: folder)
        var scanFailed = false
        do { _ = try await io.scan(folder: folder) } catch { scanFailed = true }
        check("an unreachable folder fails loudly", true, scanFailed)

        // One sideways scroll gesture over the editor changes the Note at most once.
        typealias SwipeEvent = (phase: NoteSwipePhase, x: Double, y: Double)
        func swipe(_ events: [SwipeEvent], inverted: Bool = true, tracker: NoteSwipeTracker = NoteSwipeTracker())
            -> (fired: [NoteNavigationDirection], consumed: [Bool], tracker: NoteSwipeTracker) {
            var tracker = tracker
            let outcomes = events.map {
                tracker.handle(phase: $0.phase, deltaX: $0.x, deltaY: $0.y, isDirectionInverted: inverted)
            }
            return (outcomes.compactMap(\.navigation), outcomes.map(\.consumesEvent), tracker)
        }
        let leftSwipe: [SwipeEvent] = [(.began, -2, 0), (.changed, -18, 1), (.changed, -25, -1), (.changed, -30, 0), (.ended, 0, 0)]
        let rightSwipe: [SwipeEvent] = leftSwipe.map { ($0.phase, -$0.x, $0.y) }
        let leftMomentum: [SwipeEvent] = [(.momentum, -40, 0), (.momentum, -30, 0), (.momentum, -90, 0)]
        let swipedLeft = swipe(leftSwipe)
        check("a swipe left selects the next Note once", [NoteNavigationDirection.next], swipedLeft.fired)
        check("a sideways swipe is kept from the scroll view between its ends",
            [false, true, true, true, false], swipedLeft.consumed)
        check("a swipe right selects the previous Note once", [NoteNavigationDirection.previous], swipe(rightSwipe).fired)
        check("classic scrolling still reads a finger moving left as next",
            [NoteNavigationDirection.next], swipe(rightSwipe, inverted: false).fired)
        check("classic scrolling still reads a finger moving right as previous",
            [NoteNavigationDirection.previous], swipe(leftSwipe, inverted: false).fired)
        check("travel after the change never changes the Note again", [NoteNavigationDirection.next],
            swipe([(.began, -3, 0), (.changed, -60, 0), (.changed, -200, 0), (.changed, -400, 0), (.ended, 0, 0)]).fired)
        check("the change fires on the event that crosses the threshold", [NoteNavigationDirection.next],
            swipe([(.began, -4, 0), (.changed, -(NoteSwipeTracker.fireDistance - 4), 0)]).fired)
        check("a nudge short of the threshold changes nothing", [NoteNavigationDirection](),
            swipe([(.began, -4, 0), (.changed, -(NoteSwipeTracker.fireDistance - 5), 0), (.ended, 0, 0)]).fired)
        check("a swipe that returns to where it began changes nothing", [NoteNavigationDirection](),
            swipe([(.began, -5, 0), (.changed, -25, 0), (.changed, 25, 0), (.changed, -8, 0), (.ended, 0, 0)]).fired)
        let flick = swipe(leftMomentum, tracker: swipe([(.began, -6, 0), (.changed, -20, 0), (.ended, 0, 0)]).tracker)
        check("momentum never completes a short flick", [NoteNavigationDirection](), flick.fired)
        check("momentum after a sideways swipe never scrolls the page", [true, true, true], flick.consumed)
        check("momentum after a completed swipe never skips a second Note", [NoteNavigationDirection](),
            swipe(leftMomentum, tracker: swipedLeft.tracker).fired)
        let verticalDrift = swipe([(.began, 0, -3), (.changed, -1, -6), (.changed, -90, -2), (.changed, -200, 0), (.ended, 0, 0)])
        check("a scroll that began vertical never changes the Note", [NoteNavigationDirection](), verticalDrift.fired)
        check("a scroll that began vertical stays an ordinary scroll throughout",
            [false, false, false, false, false], verticalDrift.consumed)
        check("momentum after a vertical scroll still scrolls the page", [false, false, false],
            swipe(leftMomentum, tracker: verticalDrift.tracker).consumed)
        check("a diagonal start is a vertical scroll", [NoteNavigationDirection](),
            swipe([(.began, -4, -3), (.changed, -120, 0), (.ended, 0, 0)]).fired)
        check("a new gesture after an ended one can change the Note again", [NoteNavigationDirection.next],
            swipe(leftSwipe, tracker: swipedLeft.tracker).fired)
        check("a new gesture after a cancelled one can change the Note again", [NoteNavigationDirection.previous],
            swipe(rightSwipe, tracker: swipe([(.began, -5, 0), (.changed, -20, 0), (.cancelled, 0, 0)]).tracker).fired)
        check("a vertical scroll does not disarm the next sideways swipe", [NoteNavigationDirection.next],
            swipe(leftSwipe, tracker: verticalDrift.tracker).fired)
        let adopted = swipe([(.changed, -50, 0), (.changed, -80, 0), (.ended, 0, 0)])
        check("a gesture that began over another view is never adopted", [NoteNavigationDirection](), adopted.fired)
        check("a gesture that began over another view scrolls as before", [false, false, false], adopted.consumed)
        let resting = swipe([(.idle, 0, 0), (.idle, -300, 0), (.cancelled, 0, 0)])
        check("phaseless events change nothing", [NoteNavigationDirection](), resting.fired)
        check("phaseless events reach the scroll view", [false, false, false], resting.consumed)
        print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
