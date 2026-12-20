import Foundation

/// The tints a Note can carry. Raw strings rather than indices, so reordering the ramp can never
/// repaint existing Notes; `nil` is the untinted default every Note starts on.
enum NoteTint: String, Codable, CaseIterable, Sendable {
    case red
    case orange
    case yellow
    case green
    case mint
    case blue
    case purple
    case pink
    case graphite

    static let selectable: [Self] = [.red, .orange, .yellow, .green, .blue, .purple, .pink]

    var displayName: String {
        switch self {
        case .red: "Red"
        case .orange: "Orange"
        case .yellow: "Yellow"
        case .green: "Green"
        case .mint: "Mint"
        case .blue: "Blue"
        case .purple: "Purple"
        case .pink: "Pink"
        case .graphite: "Graphite"
        }
    }
}

enum NoteTransparency: Double, CaseIterable, Sendable {
    case low = 0
    case medium = 0.45
    case high = 0.9

    var title: String {
        switch self {
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        }
    }

    static func nearest(to value: Double) -> Self {
        guard value.isFinite else { return .low }
        return allCases.min { abs($0.rawValue - value) < abs($1.rawValue - value) } ?? .low
    }
}

/// What the Note window draws behind the text: today's plain glass, or a ruled notebook page.
enum NoteBackgroundStyle: String, CaseIterable, Sendable {
    case plain
    case linedPaper

    var title: String {
        switch self {
        case .plain: "Plain"
        case .linedPaper: "Lined Paper"
        }
    }
}

struct SpotterNote: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var content: String
    let createdAt: Date
    /// Any user modification, a tint change included — the timestamp sync resolves conflicts with.
    var updatedAt: Date
    /// Text edits only. Recoloring a Note must not move it in the list, so order tracks this instead.
    var contentUpdatedAt: Date
    var tint: NoteTint?

    init(
        id: UUID = UUID(), content: String = "", createdAt: Date = Date(), updatedAt: Date? = nil,
        contentUpdatedAt: Date? = nil, tint: NoteTint? = nil
    ) {
        self.id = id
        self.content = content
        self.createdAt = createdAt
        let modified = updatedAt ?? createdAt
        self.updatedAt = modified
        self.contentUpdatedAt = contentUpdatedAt ?? modified
        self.tint = tint
    }

    private enum CodingKeys: String, CodingKey {
        case id, content, createdAt, updatedAt, contentUpdatedAt, tint
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        content = try container.decode(String.self, forKey: .content)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        contentUpdatedAt =
            try container.decodeIfPresent(Date.self, forKey: .contentUpdatedAt) ?? updatedAt
        // A tint written by a newer build must not fail the whole archive; it reads as untinted.
        tint = try? container.decodeIfPresent(NoteTint.self, forKey: .tint)
    }

    var title: String { NoteEngine.title(in: content) }
    var displayTitle: String { NoteEngine.displayTitle(in: content) }
    var titleEmoji: String? { NoteEngine.titleEmoji(in: content) }
    var titleWithoutEmoji: String { NoteEngine.titleWithoutEmoji(in: content) }
    var excerpt: String { NoteEngine.excerpt(in: content) }
}

enum NoteMarkdownCommand: Sendable {
    case bold
    case italic
    case strikethrough
    case inlineCode
    case link
    case heading
    case bulletedList
    case numberedList
    case checklist
}

enum NoteBlockFormat: Equatable, Sendable {
    case text
    case heading1
    case heading2
    case heading3
    case bulletedList
    case numberedList
}

enum NoteListContinuation: Equatable, Sendable {
    case continueWith(String)
    case endList
}

enum NoteIndentDirection: Equatable, Sendable {
    case indent
    case outdent
}

enum NoteNavigationDirection: Equatable, Sendable {
    case previous
    case next
}

/// An answered arithmetic line, split so the editor can rewrite only the answer.
struct NoteArithmeticAnswer: Equatable, Sendable {
    /// Everything left of the `=`, ready for `NoteEngine.arithmeticExpression(inLinePrefix:)`.
    let expression: String
    /// UTF-16 range of the answer within its line.
    let resultRange: NSRange
    let result: String
}

struct NoteEditResult: Equatable, Sendable {
    let text: String
    let selection: NSRange
}

/// A block-level Markdown construct the editor styles in place. Inline spans stay with the editor's
/// own expressions; only these need a line-by-line scan to be found.
enum NoteBlockKind: Equatable, Sendable {
    /// A whole fenced block, both fence lines included — the range the code panel is drawn behind.
    case codeBlock
    /// One ``` or ~~~ line, dimmed inside its own block.
    case codeFence
    case quote
    case rule
    case tableRow
}

struct NoteBlockSpan: Equatable, Sendable {
    let kind: NoteBlockKind
    /// UTF-16, and never includes the line break — a background drawn over one runs to the next line.
    let range: NSRange
    /// Leading syntax the editor hides behind the rendered block; empty when there is none.
    let markerRange: NSRange

    init(kind: NoteBlockKind, range: NSRange, markerRange: NSRange = NSRange(location: 0, length: 0)) {
        self.kind = kind
        self.range = range
        self.markerRange = markerRange
    }
}

enum NoteEngine {
    static let requiredTitlePrefix = "# "

    /// Every Note is a Markdown document whose first line is its title. Existing documents keep
    /// their visible first-line title while gaining the required H1 marker; blank drafts stay blank.
    static func enforcingLeadingH1(in markdown: String) -> String {
        if markdown.hasPrefix(requiredTitlePrefix) { return markdown }
        if markdown.hasPrefix("#\t") {
            return requiredTitlePrefix + markdown.dropFirst(2)
        }

        let firstBreak = markdown.firstIndex(of: "\n")
        let firstLine = firstBreak.map { String(markdown[..<$0]) } ?? markdown
        let cleaned = stripMarkup(firstLine).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            return markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? requiredTitlePrefix
                : requiredTitlePrefix + "Untitled Note\n\n" + markdown
        }
        let remainder = firstBreak.map { String(markdown[$0...]) } ?? ""
        return requiredTitlePrefix + cleaned + remainder
    }

    static func isEmptyDraft(_ markdown: String) -> Bool {
        let normalized = enforcingLeadingH1(in: markdown)
        guard normalized.hasPrefix(requiredTitlePrefix) else { return false }
        return normalized.dropFirst(requiredTitlePrefix.count)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A morphable title is specifically the first line's H1 body; plain first lines and H2–H6
    /// remain ordinary editor content.
    static func leadingH1Title(in markdown: String) -> String? {
        let firstLine = markdown.components(separatedBy: .newlines).first ?? ""
        guard firstLine.hasPrefix("# ") || firstLine.hasPrefix("#\t") else { return nil }
        let body = String(firstLine.dropFirst(2))
        let cleaned = stripMarkup(body).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    static func title(in markdown: String) -> String {
        let firstLine = markdown.components(separatedBy: .newlines).first ?? ""
        let cleaned = stripMarkup(firstLine)
        return cleaned.isEmpty ? untitled : String(cleaned.prefix(80))
    }

    /// A heading that is still only its marker has no name yet; `title` would call such a draft `#`.
    static func displayTitle(in markdown: String) -> String {
        let firstLine = markdown.components(separatedBy: .newlines).first ?? ""
        let isBareHeading = firstLine.hasPrefix("#") && firstLine.allSatisfy { $0 == "#" || $0.isWhitespace }
        return isBareHeading ? untitled : title(in: markdown)
    }

    private static let untitled = "Untitled Note"

    static func titleEmoji(in markdown: String) -> String? {
        title(in: markdown).first(where: isEmoji).map(String.init)
    }

    static func titleWithoutEmoji(in markdown: String) -> String {
        let fullTitle = title(in: markdown)
        guard let index = fullTitle.firstIndex(where: isEmoji) else { return fullTitle }
        var label = fullTitle
        label.remove(at: index)
        let cleaned = label.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return cleaned.isEmpty ? fullTitle : cleaned
    }

    private static func isEmoji(_ character: Character) -> Bool {
        let scalars = character.unicodeScalars
        return scalars.contains { scalar in
            scalar.properties.isEmojiPresentation || scalar.value == 0xFE0F
                || scalar.value == 0x20E3
        }
    }

    static func listContinuation(after line: String) -> NoteListContinuation? {
        let indentation = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
        let body = String(line.dropFirst(indentation.count))

        for bullet in ["-", "*", "+"] {
            for state in [" ", "x", "X"] {
                let marker = "\(bullet) [\(state)] "
                if body.hasPrefix(marker) {
                    return isBlankListBody(body.dropFirst(marker.count))
                        ? .endList : .continueWith(indentation + bullet + " [ ] ")
                }
            }
        }

        for marker in ["- ", "* ", "+ "] where body.hasPrefix(marker) {
            return isBlankListBody(body.dropFirst(marker.count))
                ? .endList : .continueWith(indentation + marker)
        }

        let digits = body.prefix(while: { $0.isNumber })
        guard !digits.isEmpty, body.dropFirst(digits.count).hasPrefix(". "),
            let number = Int(digits)
        else { return nil }
        return isBlankListBody(body.dropFirst(digits.count + 2))
            ? .endList : .continueWith(indentation + "\(number + 1). ")
    }

    /// Whether a list item holds nothing but the ASCII blanks Markdown pads with — which is what
    /// makes Return delete the line rather than continue it. `CharacterSet.whitespaces` counts the
    /// ideographic space `U+3000` an input method types in full-width mode, and a non-breaking
    /// space, as blank; those are characters the user typed, so ending the list there would delete
    /// them silently.
    private static func isBlankListBody(_ body: Substring) -> Bool {
        body.allSatisfy { $0 == " " || $0 == "\t" }
    }

    /// Moves a UTF-16 range collected by an earlier pass onto the text as it stands now, following
    /// the text storage's own rule for its attributes: a range before the edit is untouched, one
    /// after it shifts, one the edit happened strictly inside grows with it, and one the edit ran
    /// through is gone. Nil means the pass that found it no longer describes anything — whatever
    /// was drawn there must not be drawn again until the next pass.
    static func adjusting(
        _ range: NSRange, forEdit edited: NSRange, changeInLength delta: Int, documentLength: Int
    ) -> NSRange? {
        let moved: NSRange
        if NSMaxRange(range) <= edited.location {
            moved = range
        } else if range.location >= NSMaxRange(edited) {
            moved = NSRange(location: range.location + delta, length: range.length)
        } else if edited.location > range.location, NSMaxRange(edited) <= NSMaxRange(range),
            range.length + delta > 0
        {
            moved = NSRange(location: range.location, length: range.length + delta)
        } else {
            return nil
        }
        guard moved.location >= 0, NSMaxRange(moved) <= documentLength else { return nil }
        return moved
    }

    static func excerpt(in markdown: String) -> String {
        let meaningful = markdown.components(separatedBy: .newlines)
            .map(stripMarkup)
            .filter { !$0.isEmpty }
        guard !meaningful.isEmpty else { return "No additional text" }
        let body = meaningful.dropFirst().prefix(2).joined(separator: " ")
        return body.isEmpty ? "No additional text" : String(body.prefix(120))
    }

    /// Turns completed ASCII or Chinese brackets into the Markdown source for a visual checkbox.
    static func checklistInputRule(
        forLinePrefix prefix: String, inserting typedText: String = " "
    ) -> String? {
        let indentation = String(prefix.prefix(while: { $0 == " " || $0 == "\t" }))
        var body = Substring(prefix.dropFirst(indentation.count))
        if let marker = ["- ", "* ", "+ "].first(where: { body.hasPrefix($0) }) {
            body = body.dropFirst(marker.count)
        }
        guard Self.checklistBrackets.contains(String(body) + typedText) else { return nil }
        return indentation + "- [ ] "
    }

    /// The completed bracket pairs that open a todo. A Chinese keyboard types `[` and `]` as `【】`
    /// with Chinese punctuation on and as `［］` in full-width mode, either with an interior space
    /// of either width, so all three widths reach the same marker.
    private static let checklistBrackets: Set<String> = [
        "[] ", "【】 ", "【 】", "【　】", "［］ ", "［ ］", "［　］",
    ]

    /// Typing the third `-`, `*` or `_` of a rule finishes the divider and opens the line under it:
    /// a rule separates what follows from what came before, so the caret belongs below it.
    static func horizontalRuleCompletion(
        forLinePrefix prefix: String, inserting typedText: String
    ) -> String? {
        guard let marker = typedText.first, typedText.count == 1,
            marker == "-" || marker == "*" || marker == "_"
        else { return nil }
        let completed = prefix + typedText
        // Exactly three, so a fourth dash typed into a finished rule is just a dash.
        guard isRule(completed), completed.filter({ !$0.isWhitespace }).count == 3 else { return nil }
        return typedText + "\n"
    }

    /// A line the editor keeps answered — `129+92=221`. Reported whenever the tail *reads* as an
    /// answer this editor wrote, even when the formula no longer evaluates: a broken sum has to
    /// reach the editor so it can mark it, rather than leave a stale number standing.
    static func arithmeticAnswer(inLine line: String) -> NoteArithmeticAnswer? {
        let text = line as NSString
        let equals = text.rangeOfCharacter(from: Self.equalsSigns, options: .backwards)
        guard equals.location != NSNotFound else { return nil }
        let head = text.substring(to: equals.location)
        let resultRange = NSRange(
            location: NSMaxRange(equals), length: text.length - NSMaxRange(equals))
        let result = text.substring(with: resultRange)
        guard isArithmeticResult(result), arithmeticCandidate(inLinePrefix: head) != nil
        else { return nil }
        return NoteArithmeticAnswer(expression: head, resultRange: resultRange, result: result)
    }

    /// The answer the editor writes when the formula beside it no longer resolves.
    static let unresolvedArithmeticResult = "(?)"

    /// A Chinese keyboard in full-width mode types `=` as `＝`, so both finish a sum and both are
    /// echoed back as the user typed them.
    static func isArithmeticEquals(_ typedText: String) -> Bool {
        typedText == "=" || typedText == "＝"
    }

    private static let equalsSigns = CharacterSet(charactersIn: "=＝")

    private static func isArithmeticResult(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        if trimmed == unresolvedArithmeticResult { return true }
        return trimmed.range(
            of: #"^[-+]?[0-9][0-9.,]*(?:[eE][-+]?[0-9]+)?%?$"#, options: .regularExpression) != nil
    }

    /// The arithmetic sitting immediately before a typed `=`, or nil when the line does not end in
    /// one. Only the substring is found here — evaluating it is the editor's job, so this stays pure
    /// and `Core/Calculator` keeps its single owner.
    static func arithmeticExpression(inLinePrefix prefix: String) -> String? {
        var line = Substring(prefix)
        while line.last == " " || line.last == "\t" { line = line.dropLast() }
        guard let last = line.last, last.isNumber || last == ")" || last == "%" else { return nil }
        return arithmeticCandidate(inLinePrefix: prefix)
    }

    /// The trailing run of arithmetic the line ends on, whether or not it is a finished sum. The
    /// strict check above is what refuses a dangling operator; this one only isolates the candidate,
    /// so the editor can tell a formula it cannot answer from prose it should leave alone.
    static func arithmeticCandidate(inLinePrefix prefix: String) -> String? {
        var line = Substring(prefix)
        while line.last == " " || line.last == "\t" { line = line.dropLast() }
        guard !line.isEmpty else { return nil }

        var start = line.endIndex
        while start > line.startIndex, Self.arithmeticCharacters.contains(line[line.index(before: start)]) {
            start = line.index(before: start)
        }
        // Whitespace is inside the set so `1 + 2` scans as one expression; step back over whatever it
        // swallowed at the front before judging what precedes the sum.
        while start < line.endIndex, line[start] == " " || line[start] == "\t" {
            start = line.index(after: start)
        }
        // Anything glued to a word ("rev2+3") is an identifier, not a sum the user wants evaluated.
        // CJK is written without spaces between words, so a Chinese character or full-width mark
        // ends one the way a space does — otherwise `总计：12+3=` could never answer while
        // `Total: 12+3=` does.
        if start > line.startIndex {
            let preceding = line[line.index(before: start)]
            guard preceding == " " || preceding == "\t" || isCJK(preceding) else { return nil }
        }

        var body = line[start...]
        // The operator set contains the list markers, so a bulleted or numbered line would otherwise
        // swallow its own marker and evaluate `- 12+3` as a negation.
        while true {
            if body.first == " " || body.first == "\t" {
                body = body.dropFirst()
            } else if ["- ", "* ", "+ "].contains(where: { body.hasPrefix($0) }) {
                body = body.dropFirst(2)
            } else if let marker = numberedListMarker(in: body) {
                body = body.dropFirst(marker)
            } else {
                break
            }
        }

        let expression = String(body)
        guard expression.count >= 3, expression.contains(where: { "+-*/×÷^%".contains($0) }),
            expression.contains(where: \.isNumber)
        else { return nil }
        return expression
    }

    private static let arithmeticCharacters = Set("0123456789.,+-*/×÷()%^ \t")

    /// Whether a character belongs to a CJK script or to the punctuation those scripts write with —
    /// the writing systems that put no space between a word and what follows it. Full-width letters
    /// and digits are deliberately left out: those still spell words.
    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x1100...0x11FF,  // Hangul jamo
            0x3000...0x303F,  // CJK symbols and punctuation
            0x3040...0x30FF,  // Hiragana and katakana
            0x3100...0x312F, 0x31A0...0x31BF,  // Bopomofo
            0x3130...0x318F,  // Hangul compatibility jamo
            0x31F0...0x31FF,  // Katakana phonetic extensions
            0x3400...0x4DBF,  // CJK unified ideographs extension A
            0x4E00...0x9FFF,  // CJK unified ideographs
            0xAC00...0xD7AF,  // Hangul syllables
            0xF900...0xFAFF,  // CJK compatibility ideographs
            0xFF01...0xFF0F, 0xFF1A...0xFF20,  // Full-width punctuation
            0xFF3B...0xFF40, 0xFF5B...0xFF65,
            0x20000...0x3FFFF:  // CJK unified ideographs, later extensions
            return true
        default:
            return false
        }
    }

    /// The length of a leading `12. ` marker — the trailing space is what separates it from `1.5`.
    private static func numberedListMarker(in body: Substring) -> Int? {
        let digits = body.prefix(while: \.isNumber)
        guard !digits.isEmpty, body.dropFirst(digits.count).hasPrefix(". ") else { return nil }
        return digits.count + 2
    }

    /// Locates every block-level construct in a note, in source order. A fenced block shadows
    /// everything inside it, so a rule or table drawn in an example stays literal text.
    static func blockSpans(in markdown: String) -> [NoteBlockSpan] {
        let source = markdown as NSString
        let lines = lineContentRanges(in: source)
        var spans: [NoteBlockSpan] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = source.substring(with: line).trimmingCharacters(in: .whitespaces)

            if let marker = fenceMarker(in: trimmed) {
                let opening = index
                index += 1
                while index < lines.count, !isFence(trimmedLine(index, lines, source), marker: marker) {
                    index += 1
                }
                // An unterminated fence still reads as code: the block runs to the end of the note.
                let closing = min(index, lines.count - 1)
                spans.append(
                    NoteBlockSpan(
                        kind: .codeBlock,
                        range: NSRange(
                            location: line.location, length: NSMaxRange(lines[closing]) - line.location)))
                spans.append(NoteBlockSpan(kind: .codeFence, range: lines[opening]))
                if index < lines.count {
                    spans.append(NoteBlockSpan(kind: .codeFence, range: lines[index]))
                    index += 1
                }
                continue
            }

            if isRule(trimmed) {
                spans.append(NoteBlockSpan(kind: .rule, range: line))
                index += 1
                continue
            }

            if let marker = quoteMarker(in: line, source: source) {
                spans.append(NoteBlockSpan(kind: .quote, range: line, markerRange: marker))
                index += 1
                continue
            }

            if let end = tableEnd(from: index, lines: lines, source: source) {
                for row in index..<end {
                    spans.append(NoteBlockSpan(kind: .tableRow, range: lines[row]))
                }
                index = end
                continue
            }

            index += 1
        }
        return spans
    }

    static func applying(
        _ command: NoteMarkdownCommand, to text: String, selection: NSRange
    ) -> NoteEditResult {
        let source = text as NSString
        let location = min(max(0, selection.location), source.length)
        let length = min(max(0, selection.length), source.length - location)
        let safeSelection = NSRange(location: location, length: length)

        switch command {
        case .bold:
            return wrapping("**", around: safeSelection, in: text, placeholder: "bold text")
        case .italic:
            return wrapping("*", around: safeSelection, in: text, placeholder: "italic text")
        case .strikethrough:
            return wrapping("~~", around: safeSelection, in: text, placeholder: "struck text")
        case .inlineCode:
            return wrapping("`", around: safeSelection, in: text, placeholder: "code")
        case .link:
            return insertingLink(around: safeSelection, in: text)
        case .heading, .bulletedList, .numberedList, .checklist:
            return formattingLines(command, selection: safeSelection, in: text)
        }
    }

    /// One nesting level as written into the Markdown source — two spaces, so a level reads as a
    /// step rather than the gulf a raw tab renders as.
    static let listIndentUnit = "  "

    /// Tab nests a list line and Shift-Tab un-nests it, wherever the caret sits in the line; every
    /// list line a selection touches moves together. Nil when no touched line is a list line, so
    /// the editor falls through to a plain tab.
    static func applyingListIndent(
        _ direction: NoteIndentDirection, to text: String, selection: NSRange
    ) -> NoteEditResult? {
        let source = text as NSString
        let location = min(max(0, selection.location), source.length)
        let length = min(max(0, selection.length), source.length - location)
        let lineRange = source.lineRange(for: NSRange(location: location, length: length))
        let block = source.substring(with: lineRange)
        let keepsTrailingNewline = block.hasSuffix("\n")
        var lines = block.components(separatedBy: "\n")
        if keepsTrailingNewline { lines.removeLast() }
        guard lines.contains(where: isListLine) else { return nil }

        var firstLineDelta = 0
        var transformed: [String] = []
        for (index, line) in lines.enumerated() {
            guard isListLine(line) else {
                transformed.append(line)
                continue
            }
            let updated: String
            switch direction {
            case .indent: updated = listIndentUnit + line
            case .outdent: updated = removingIndentLevel(from: line)
            }
            if index == 0 { firstLineDelta = (updated as NSString).length - (line as NSString).length }
            transformed.append(updated)
        }

        var replacement = transformed.joined(separator: "\n")
        if keepsTrailingNewline { replacement += "\n" }
        let result = source.replacingCharacters(in: lineRange, with: replacement)
        // A bare caret stays where it was typing (shifted with its line); a spanning selection keeps
        // the whole reshaped block, matching the block-format commands.
        let newSelection: NSRange
        if length == 0 {
            newSelection = NSRange(
                location: max(lineRange.location, location + firstLineDelta), length: 0)
        } else {
            newSelection = NSRange(
                location: lineRange.location, length: (replacement as NSString).length)
        }
        return NoteEditResult(text: result, selection: newSelection)
    }

    private static func isListLine(_ line: String) -> Bool {
        line.range(
            of: #"^[ \t]*([-*+] |\d+\. )"#, options: .regularExpression) != nil
    }

    /// Drops one nesting level: a leading tab, or up to one indent unit of spaces.
    private static func removingIndentLevel(from line: String) -> String {
        if line.hasPrefix("\t") { return String(line.dropFirst()) }
        let spaces = line.prefix(while: { $0 == " " }).count
        return String(line.dropFirst(min(spaces, listIndentUnit.count)))
    }

    /// The range one press of Delete removes when the caret sits immediately after a list marker:
    /// the whole prefix, indentation and marker together, so a todo never degrades through
    /// `- [ ]`, `- [` on its way out. Nil everywhere else — a caret in the line's own text, at the
    /// line's start or holding a selection deletes exactly as it always has.
    ///
    /// The indentation goes with the marker rather than one nesting level at a time: Shift-Tab is
    /// already the outdent key, so an outdenting Delete would duplicate it and cost a press per
    /// level before the item could stop being one. Two levels of indentation is also four leading
    /// spaces, which Markdown reads as an indented code block — not the ordinary paragraph this is
    /// meant to leave behind.
    static func listMarkerDeletion(in text: String, selection: NSRange) -> NSRange? {
        guard selection.length == 0, selection.location > 0 else { return nil }
        let source = text as NSString
        guard selection.location <= source.length else { return nil }
        let line = source.lineRange(for: NSRange(location: selection.location, length: 0))
        // Inside a fence the marker is literal text: nothing is drawn for it, so nothing special
        // is deleted for it either.
        let shadowed = blockSpans(in: text).contains {
            $0.kind == .codeBlock && NSLocationInRange(line.location, $0.range)
        }
        let lineText = source.substring(with: line)
        guard !shadowed,
            let prefix = lineText.range(of: listPrefixPattern, options: .regularExpression)
        else { return nil }
        let length = (String(lineText[prefix]) as NSString).length
        guard selection.location == line.location + length else { return nil }
        return NSRange(location: line.location, length: length)
    }

    // A copied list block replaces an empty destination marker instead of nesting raw Markdown inside it.
    static func listPasteReplacementRange(in text: String, selection: NSRange, inserting pasted: String) -> NSRange? {
        let source = text as NSString
        guard selection.location != NSNotFound, selection.location >= 0, selection.length >= 0,
            selection.location <= source.length, selection.length <= source.length - selection.location,
            let firstLine = pasted.components(separatedBy: .newlines).first,
            firstLine.range(of: listPrefixPattern, options: .regularExpression) != nil,
            let marker = listMarkerDeletion(in: text, selection: NSRange(location: selection.location, length: 0))
        else { return nil }
        let line = source.lineRange(for: NSRange(location: selection.location, length: 0))
        let end = NSMaxRange(selection)
        guard end <= NSMaxRange(line),
            source.substring(with: NSRange(location: end, length: NSMaxRange(line) - end))
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return NSRange(location: marker.location, length: end - marker.location)
    }

    private static let listPrefixPattern = #"^[ \t]*([-*+] \[[ xX]\] |[-*+] |\d+\. )"#

    static func applyingBlockFormat(
        _ format: NoteBlockFormat, to text: String, selection: NSRange
    ) -> NoteEditResult {
        let source = text as NSString
        let location = min(max(0, selection.location), source.length)
        let length = min(max(0, selection.length), source.length - location)
        let lineRange = source.lineRange(for: NSRange(location: location, length: length))
        let block = source.substring(with: lineRange)
        let keepsTrailingNewline = block.hasSuffix("\n")
        var lines = block.components(separatedBy: "\n")
        if keepsTrailingNewline { lines.removeLast() }

        var listNumber = 1
        let transformed = lines.map { line in
            let indentation = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
            let body = String(line.dropFirst(indentation.count))
            guard !body.trimmingCharacters(in: .whitespaces).isEmpty else { return line }
            let plainBody = removingBlockPrefix(from: body)

            let prefix: String
            switch format {
            case .text: prefix = ""
            case .heading1: prefix = "# "
            case .heading2: prefix = "## "
            case .heading3: prefix = "### "
            case .bulletedList: prefix = "- "
            case .numberedList:
                prefix = "\(listNumber). "
                listNumber += 1
            }
            return indentation + prefix + plainBody
        }

        var replacement = transformed.joined(separator: "\n")
        if keepsTrailingNewline { replacement += "\n" }
        let result = source.replacingCharacters(in: lineRange, with: replacement)
        return NoteEditResult(
            text: result,
            selection: NSRange(location: lineRange.location, length: (replacement as NSString).length))
    }

    private static func removingBlockPrefix(from line: String) -> String {
        let patterns = [
            #"^#{1,6}[ \t]+"#,
            #"^[-*+][ \t]+\[[ xX]\][ \t]+"#,
            #"^\d+\.[ \t]+"#,
            #"^[-*+][ \t]+"#,
        ]
        for pattern in patterns {
            if line.range(of: pattern, options: .regularExpression) != nil {
                return line.replacingOccurrences(
                    of: pattern, with: "", options: .regularExpression,
                    range: line.startIndex..<line.endIndex)
            }
        }
        return line
    }

    private static func wrapping(
        _ marker: String, around selection: NSRange, in text: String, placeholder: String
    ) -> NoteEditResult {
        let source = text as NSString
        let markerLength = (marker as NSString).length
        let selected = source.substring(with: selection)
        let before = selection.location >= markerLength
            ? source.substring(with: NSRange(location: selection.location - markerLength, length: markerLength))
            : nil
        let afterLocation = selection.location + selection.length
        let after = afterLocation + markerLength <= source.length
            ? source.substring(with: NSRange(location: afterLocation, length: markerLength))
            : nil

        if before == marker, after == marker {
            let replacementRange = NSRange(
                location: selection.location - markerLength,
                length: selection.length + markerLength * 2)
            let result = source.replacingCharacters(in: replacementRange, with: selected)
            return NoteEditResult(
                text: result,
                selection: NSRange(location: selection.location - markerLength, length: selection.length))
        }

        let body = selected.isEmpty ? placeholder : selected
        let replacement = marker + body + marker
        let result = source.replacingCharacters(in: selection, with: replacement)
        return NoteEditResult(
            text: result,
            selection: NSRange(location: selection.location + markerLength, length: (body as NSString).length))
    }

    private static func insertingLink(around selection: NSRange, in text: String) -> NoteEditResult {
        let source = text as NSString
        let selected = source.substring(with: selection)
        let label = selected.isEmpty ? "link title" : selected
        let replacement = "[\(label)](https://)"
        let result = source.replacingCharacters(in: selection, with: replacement)
        return NoteEditResult(
            text: result,
            selection: NSRange(location: selection.location + 1, length: (label as NSString).length))
    }

    private static func formattingLines(
        _ command: NoteMarkdownCommand, selection: NSRange, in text: String
    ) -> NoteEditResult {
        let source = text as NSString
        let lineRange = source.lineRange(for: selection)
        let block = source.substring(with: lineRange)
        let keepsTrailingNewline = block.hasSuffix("\n")
        var lines = block.components(separatedBy: "\n")
        if keepsTrailingNewline { lines.removeLast() }

        let nonempty = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let shouldRemove = !nonempty.isEmpty && nonempty.allSatisfy { lineMatches($0, command: command) }
        let transformed = lines.enumerated().map { index, line in
            transform(line, command: command, remove: shouldRemove, number: index + 1)
        }
        var replacement = transformed.joined(separator: "\n")
        if keepsTrailingNewline { replacement += "\n" }
        let result = source.replacingCharacters(in: lineRange, with: replacement)
        return NoteEditResult(
            text: result,
            selection: NSRange(location: lineRange.location, length: (replacement as NSString).length))
    }

    private static func lineMatches(_ line: String, command: NoteMarkdownCommand) -> Bool {
        let body = line.drop(while: { $0 == " " || $0 == "\t" })
        switch command {
        case .heading: return body.hasPrefix("# ")
        case .bulletedList: return body.hasPrefix("- ") && !body.hasPrefix("- [ ] ") && !body.hasPrefix("- [x] ")
        case .numberedList:
            return body.range(of: #"^\d+\.\s"#, options: .regularExpression) != nil
        case .checklist: return body.hasPrefix("- [ ] ") || body.hasPrefix("- [x] ")
        default: return false
        }
    }

    private static func transform(
        _ line: String, command: NoteMarkdownCommand, remove: Bool, number: Int
    ) -> String {
        let indentation = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
        let body = String(line.dropFirst(indentation.count))
        if remove {
            switch command {
            case .heading: return indentation + String(body.dropFirst(2))
            case .bulletedList: return indentation + String(body.dropFirst(2))
            case .numberedList:
                return indentation + body.replacingOccurrences(
                    of: #"^\d+\.\s"#, with: "", options: .regularExpression)
            case .checklist: return indentation + String(body.dropFirst(6))
            default: return line
            }
        }

        let prefix: String
        switch command {
        case .heading: prefix = "# "
        case .bulletedList: prefix = "- "
        case .numberedList: prefix = "\(number). "
        case .checklist: prefix = "- [ ] "
        default: return line
        }
        return indentation + prefix + body
    }

    private static func lineContentRanges(in source: NSString) -> [NSRange] {
        var ranges: [NSRange] = []
        var index = 0
        while index < source.length {
            let line = source.lineRange(for: NSRange(location: index, length: 0))
            index = NSMaxRange(line)
            var content = line
            while content.length > 0, isLineBreak(source.character(at: NSMaxRange(content) - 1)) {
                content.length -= 1
            }
            ranges.append(content)
        }
        return ranges
    }

    private static func trimmedLine(_ index: Int, _ lines: [NSRange], _ source: NSString) -> String {
        source.substring(with: lines[index]).trimmingCharacters(in: .whitespaces)
    }

    private static func fenceMarker(in trimmed: String) -> Character? {
        guard let marker = trimmed.first, marker == "`" || marker == "~" else { return nil }
        let run = trimmed.prefix { $0 == marker }
        guard run.count >= 3 else { return nil }
        // An info string may not contain the fence character itself, which is what rules out "``x``".
        return trimmed.dropFirst(run.count).contains(marker) ? nil : marker
    }

    private static func isFence(_ trimmed: String, marker: Character) -> Bool {
        trimmed.count >= 3 && trimmed.allSatisfy { $0 == marker }
    }

    private static func isRule(_ trimmed: String) -> Bool {
        guard let first = trimmed.first, first == "-" || first == "*" || first == "_" else {
            return false
        }
        let bare = trimmed.filter { !$0.isWhitespace }
        return bare.count >= 3 && bare.allSatisfy { $0 == first }
    }

    private static func quoteMarker(in line: NSRange, source: NSString) -> NSRange? {
        var offset = line.location
        let end = NSMaxRange(line)
        while offset < end, isSpace(source.character(at: offset)) { offset += 1 }
        guard offset < end, source.character(at: offset) == 0x3E else { return nil }
        offset += 1
        while offset < end, source.character(at: offset) == 0x20 { offset += 1 }
        return NSRange(location: line.location, length: offset - line.location)
    }

    /// A pipe table only when the row under the header is a delimiter row — otherwise a sentence that
    /// happens to contain a pipe would swallow the paragraph around it.
    private static func tableEnd(from start: Int, lines: [NSRange], source: NSString) -> Int? {
        guard start + 1 < lines.count else { return nil }
        let header = cells(in: source.substring(with: lines[start]))
        guard header.count >= 2 else { return nil }
        let delimiter = cells(in: source.substring(with: lines[start + 1]))
        guard delimiter.count == header.count, delimiter.allSatisfy(isDelimiterCell) else {
            return nil
        }
        var index = start + 2
        // Inside a table a ragged row is still a row; a blank or pipe-less line ends it.
        while index < lines.count, !cells(in: source.substring(with: lines[index])).isEmpty {
            index += 1
        }
        return index
    }

    private static func cells(in line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") else { return [] }
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
    }

    private static func isDelimiterCell(_ cell: String) -> Bool {
        let bare = cell.replacingOccurrences(of: ":", with: "")
        return !bare.isEmpty && bare.allSatisfy { $0 == "-" }
    }

    private static func isSpace(_ character: unichar) -> Bool {
        character == 0x20 || character == 0x09
    }

    private static func isLineBreak(_ character: unichar) -> Bool {
        character == 0x0A || character == 0x0D || character == 0x85 || character == 0x2028
            || character == 0x2029
    }

    private static func stripMarkup(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        result = result.replacingOccurrences(
            of: #"^(#{1,6}\s+|-\s+\[[ xX]\]\s+|[-*+]\s+|\d+\.\s+)"#,
            with: "", options: .regularExpression)
        result = result.replacingOccurrences(
            of: #"\[([^\]]+)\]\([^\)]+\)"#, with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(
            of: #"(\*\*|__|~~|`|\*|_)"#, with: "", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
