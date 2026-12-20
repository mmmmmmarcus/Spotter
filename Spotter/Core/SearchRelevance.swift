import Foundation

enum FuzzyMatch {
    /// Everything but `.subsequence` is a literal hit — the query's own characters, contiguous — which is what lets `SearchRelevance` rank a declared alias above incidental letter soup.
    enum Tier: Sendable {
        case exact
        case prefix
        case wordStart
        case substring
        case subsequence

        var isLiteral: Bool { self != .subsequence }
    }

    struct Match: Sendable {
        let tier: Tier
        let score: Int
    }

    /// A string folded once, so a keystroke never re-folds the same field; plain ASCII also keeps its bytes for the fast path.
    struct Candidate: Sendable, Hashable {
        fileprivate let text: String
        /// Set only when every scalar is ASCII and no CR precedes an LF, so one byte is exactly one `Character`.
        fileprivate let bytes: [UInt8]?
        /// The NFC form's scalars — ASCII exactly, the rest hashed — since every tier needs each query scalar in the name.
        fileprivate let asciiLow: UInt64
        fileprivate let asciiHigh: UInt64
        fileprivate let otherBloom: UInt64

        init(_ raw: String) { self.init(normalized: FuzzyMatch.normalized(raw)) }

        fileprivate init(normalized text: String) {
            self.text = text
            bytes = FuzzyMatch.singleByteCharacters(text)
            let simple = bytes != nil
            var low: UInt64 = 0
            var high: UInt64 = 0
            var other: UInt64 = 0
            for scalar in (simple ? text : text.precomposedStringWithCanonicalMapping).unicodeScalars {
                let value = scalar.value
                if value < 64 {
                    low |= 1 << UInt64(value)
                } else if value < 128 {
                    high |= 1 << UInt64(value - 64)
                } else {
                    other |= 1 << UInt64(value % 64)
                }
            }
            asciiLow = low
            asciiHigh = high
            otherBloom = other
        }
    }

    /// A query folded once, so ranking a list doesn't re-fold the same string for every candidate field.
    struct Query: Sendable {
        fileprivate let text: String
        fileprivate let prepared: Candidate
        /// The text without spaces, compared against a reading's run-together form: `wei xin` → `weixin`.
        fileprivate let compact: Candidate
        /// Set only for a query mixing Latin with Han, kana or Hangul (`wei信`), read the way names are.
        fileprivate let reading: SearchReading?
        var isEmpty: Bool { text.isEmpty }

        /// `romanized` reads a mixed-script query as Latin; leave it off where nothing carries a `SearchReading`.
        init(_ raw: String, romanized: Bool = false) {
            text = FuzzyMatch.normalized(raw)
            prepared = Candidate(normalized: text)
            compact = text.contains(" ") ? Candidate(normalized: text.replacingOccurrences(of: " ", with: "")) : prepared
            reading = romanized && SearchReading.isMixedScript(raw) ? SearchReading(raw) : nil
        }
    }

    /// Tiered relevance (higher is better), or nil when the query doesn't match; tiers are spaced so a better kind always wins.
    static func match(query: String, candidate: String) -> Match? {
        match(Query(query), candidate: candidate)
    }

    /// One-off form: no masks to build for a string that is matched once.
    static func match(_ query: Query, candidate: String) -> Match? {
        guard !query.isEmpty else { return Match(tier: .exact, score: 0) }
        let text = normalized(candidate)
        if let q = query.prepared.bytes, let c = singleByteCharacters(text) { return asciiMatch(q, c, literalOnly: false) }
        return match(query.text, normalizedCandidate: text)
    }

    /// The UTF-8 of text where every scalar is ASCII and no CR precedes an LF, so one byte is exactly one `Character`.
    fileprivate static func singleByteCharacters(_ text: String) -> [UInt8]? {
        var previous: UInt8 = 0
        for byte in text.utf8 {
            if byte >= 0x80 || (previous == 0x0D && byte == 0x0A) { return nil }
            previous = byte
        }
        return Array(text.utf8)
    }

    static func match(_ query: Query, candidate: Candidate) -> Match? {
        guard !query.isEmpty else { return Match(tier: .exact, score: 0) }
        return match(query.prepared, candidate, literalOnly: false)
    }

    /// Rejects what no tier can match, takes the byte path when both sides allow it, and otherwise defers to `String`.
    private static func match(_ q: Candidate, _ c: Candidate, literalOnly: Bool) -> Match? {
        guard (q.asciiLow & ~c.asciiLow) | (q.asciiHigh & ~c.asciiHigh) | (q.otherBloom & ~c.otherBloom) == 0
        else { return nil }
        if let qBytes = q.bytes, let cBytes = c.bytes { return asciiMatch(qBytes, cBytes, literalOnly: literalOnly) }
        return match(q.text, normalizedCandidate: c.text, literalOnly: literalOnly)
    }

    /// A name's reading, literal tiers only and demoted by `readingPenalty`, so the name itself wins at equal strength.
    static func match(_ query: Query, reading: SearchReading) -> Match? {
        guard !query.isEmpty else { return Match(tier: .exact, score: 0) }
        var best: Match?
        func keep(_ query: Candidate, _ candidate: Candidate, anchored: Bool = false) {
            guard let match = match(query, candidate, literalOnly: true),
                !anchored || match.tier == .exact || match.tier == .prefix,
                match.score > best?.score ?? .min
            else { return }
            best = match
        }
        for (spaced, compact) in zip(reading.preparedSpaced, reading.preparedCompact) {
            keep(query.prepared, spaced)
            keep(query.compact, compact)
            if let mixed = query.reading {
                keep(mixed.preparedSpaced[0], spaced)
                keep(mixed.preparedCompact[0], compact)
            }
        }
        // Initials only anchor at the start: `y` buried inside `wyyyy` is noise, not an abbreviation.
        if let initials = reading.preparedInitials {
            keep(query.compact, initials, anchored: true)
        }
        return best.map { Match(tier: $0.tier, score: $0.score - readingPenalty) }
    }

    /// Larger than any name-length difference and far below a tier gap, so a direct hit outranks a reading hit of the same tier.
    static let readingPenalty = 1_000

    private static func match(_ q: String, normalizedCandidate c: String, literalOnly: Bool = false) -> Match? {
        if c == q { return Match(tier: .exact, score: 100_000) }
        if c.hasPrefix(q) { return Match(tier: .prefix, score: 90_000 - c.count) }

        if let range = c.range(of: q) {
            let atWordStart = isWordStart(c, range.lowerBound)
            return Match(
                tier: atWordStart ? .wordStart : .substring,
                score: (atWordStart ? 80_000 : 70_000) - c.count)
        }

        guard !literalOnly, let sub = subsequenceScore(Array(q), Array(c)) else { return nil }
        return Match(tier: .subsequence, score: sub)
    }

    /// The same tiers and scores as the `String` path, for text where one byte is one `Character`.
    private static func asciiMatch(_ q: [UInt8], _ c: [UInt8], literalOnly: Bool) -> Match? {
        let n = c.count
        let m = q.count
        if n == m && c == q { return Match(tier: .exact, score: 100_000) }
        guard m <= n else { return nil }
        guard m > 0 else { return Match(tier: .prefix, score: 90_000 - n) }
        return c.withUnsafeBufferPointer { c in
            q.withUnsafeBufferPointer { q in
                if memcmp(c.baseAddress!, q.baseAddress!, m) == 0 {
                    return Match(tier: .prefix, score: 90_000 - n)
                }
                var start = 1
                while start + m <= n {
                    if c[start] == q[0] && memcmp(c.baseAddress! + start, q.baseAddress!, m) == 0 {
                        let atWordStart = !isASCIIAlphanumeric(c[start - 1])
                        return Match(tier: atWordStart ? .wordStart : .substring,
                            score: (atWordStart ? 80_000 : 70_000) - n)
                    }
                    start += 1
                }
                guard !literalOnly else { return nil }
                var qi = 0
                var score = 0
                var run = 0
                var prev = -2
                for ci in 0..<n where qi < m && c[ci] == q[qi] {
                    var bonus = 1
                    if ci == prev + 1 {
                        run += 1
                        bonus += run * 3
                    } else {
                        run = 0
                    }
                    if ci == 0 {
                        bonus += 12
                    } else if !isASCIIAlphanumeric(c[ci - 1]) {
                        bonus += 8
                    }
                    score += bonus
                    prev = ci
                    qi += 1
                }
                return qi == m ? Match(tier: .subsequence, score: score) : nil
            }
        }
    }

    /// `Character.isLetter || isNumber` restricted to ASCII, where it is exactly letters and digits.
    private static func isASCIIAlphanumeric(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39) || (byte | 0x20 >= 0x61 && byte | 0x20 <= 0x7A)
    }

    /// Score-only form, for callers that rank one field and don't band by match strength.
    static func score(query: String, candidate: String) -> Int? {
        match(query: query, candidate: candidate)?.score
    }

    static func isExactMatch(_ query: Query, candidate: String) -> Bool {
        query.text == normalized(candidate)
    }

    static func isExactMatch(_ query: Query, candidate: Candidate) -> Bool {
        query.text == candidate.text
    }

    /// The widest score `match` can return; `SearchRelevance` sizes its bands off this so they never overlap.
    static let maximumScore = 100_000

    /// App metadata can contain invisible bidirectional/zero-width format scalars (WhatsApp's display name starts with U+200E); they must not demote an otherwise-visible prefix match.
    fileprivate static func normalized(_ value: String) -> String {
        let scalars = value.unicodeScalars.filter {
            $0.properties.generalCategory != .format
        }
        return String(String.UnicodeScalarView(scalars)).lowercased()
    }

    private static func isWordStart(_ s: String, _ index: String.Index) -> Bool {
        if index == s.startIndex { return true }
        let before = s[s.index(before: index)]
        return !before.isLetter && !before.isNumber
    }

    /// Subsequence match with bonuses for consecutive hits and word boundaries, or nil when `q` isn't a subsequence of `c`.
    private static func subsequenceScore(_ q: [Character], _ c: [Character]) -> Int? {
        var qi = 0
        var score = 0
        var run = 0
        var prev = -2
        for (ci, ch) in c.enumerated() where qi < q.count && ch == q[qi] {
            var bonus = 1
            if ci == prev + 1 {
                run += 1
                bonus += run * 3
            } else {
                run = 0
            }
            if ci == 0 {
                bonus += 12
            } else {
                let before = c[ci - 1]
                if !before.isLetter && !before.isNumber { bonus += 8 }
            }
            score += bonus
            prev = ci
            qi += 1
        }
        guard qi == q.count else { return nil }
        return score
    }
}

/// Never flatten these into one string — which field matched is what picks the band.
/// Each field is folded once when it is set, so ranking a list re-folds nothing per keystroke.
struct SearchFields: Sendable {
    /// The display name, plus anything identifying the entry just as strongly — a snippet's expansion keyword.
    var names: [String] { didSet { preparedNames = names.map { FuzzyMatch.Candidate($0) } } }
    /// The user's own alias for the entry. Deliberate, so it outranks every vendor-supplied field.
    var userAlias: String? { didSet { preparedUserAlias = userAlias.map { FuzzyMatch.Candidate($0) } } }
    /// Spotlight's `kMDItemAlternateNames`: `iBooks`, `Codex`, `浏览器`.
    var alternateNames: [String] { didSet { preparedAlternateNames = alternateNames.map { FuzzyMatch.Candidate($0) } } }
    var bundleID: String? { didSet { prepareBundleID() } }
    var executableName: String? { didSet { preparedExecutableName = executableName.map { FuzzyMatch.Candidate($0) } } }
    /// How `names` are typed in Latin when they are written in Han, kana or Hangul; built once per entry, never per keystroke.
    var nameReadings: [SearchReading]
    var userAliasReading: SearchReading?

    fileprivate private(set) var preparedNames: [FuzzyMatch.Candidate]
    fileprivate private(set) var preparedUserAlias: FuzzyMatch.Candidate?
    fileprivate private(set) var preparedAlternateNames: [FuzzyMatch.Candidate]
    fileprivate private(set) var preparedBundleID: FuzzyMatch.Candidate?
    fileprivate private(set) var preparedBundleIdentity: FuzzyMatch.Candidate?
    fileprivate private(set) var preparedExecutableName: FuzzyMatch.Candidate?

    init(
        names: [String], userAlias: String? = nil, alternateNames: [String] = [], bundleID: String? = nil,
        executableName: String? = nil, nameReadings: [SearchReading] = [], userAliasReading: SearchReading? = nil
    ) {
        self.names = names
        self.userAlias = userAlias
        self.alternateNames = alternateNames
        self.bundleID = bundleID
        self.executableName = executableName
        self.nameReadings = nameReadings
        self.userAliasReading = userAliasReading
        preparedNames = names.map { FuzzyMatch.Candidate($0) }
        preparedUserAlias = userAlias.map { FuzzyMatch.Candidate($0) }
        preparedAlternateNames = alternateNames.map { FuzzyMatch.Candidate($0) }
        preparedExecutableName = executableName.map { FuzzyMatch.Candidate($0) }
        prepareBundleID()
    }

    private mutating func prepareBundleID() {
        preparedBundleID = bundleID.map { FuzzyMatch.Candidate($0) }
        preparedBundleIdentity = bundleID.map { FuzzyMatch.Candidate(SearchRelevance.identifyingPart(of: $0)) }
    }
}

enum SearchRelevance {
    /// One band per (field, match strength): a literal hit on a weaker field outranks a subsequence hit on a stronger one, so a declared alias beats letter soup, while at equal strength the display name wins.
    private enum Band: Int {
        case executableName = 0
        case bundleID = 1
        case alternateNameSubsequence = 2
        case nameSubsequence = 3
        case userAliasSubsequence = 4
        case alternateNameLiteral = 5
        case nameLiteral = 6
        case userAliasLiteral = 7

        var offset: Int { rawValue * SearchRelevance.bandStride }
    }

    /// An order of magnitude above `FuzzyMatch`'s range and two above `LauncherRankingStore`'s boost cap, so a learned boost reorders inside a band but never lifts a result out of one.
    static let bandStride = 10 * FuzzyMatch.maximumScore

    /// Base relevance from the strongest matching field, or nil when no field matches.
    /// Never reads a mixed-script query: this form folds per call, and a reading per candidate is the cost `Query` exists to pay once.
    static func score(query: String, fields: SearchFields) -> Int? {
        score(query: FuzzyMatch.Query(query), fields: fields)
    }

    static func score(query: FuzzyMatch.Query, fields: SearchFields) -> Int? {
        // Every entry is equally relevant to an empty query, so no field claims a band.
        guard !query.isEmpty else { return 0 }
        var best: Int?

        func consider(_ candidate: FuzzyMatch.Candidate, literal: Band, subsequence: Band?) {
            guard let match = FuzzyMatch.match(query, candidate: candidate) else { return }
            // Identifier fields pass no subsequence band: "cop" ⊂ "com.apple.Photos" would change *which* apps appear, not just their order.
            guard let band = match.tier.isLiteral ? literal : subsequence else { return }
            best = max(best ?? Int.min, band.offset + match.score)
        }

        func considerReading(_ reading: SearchReading, band: Band) {
            guard let match = FuzzyMatch.match(query, reading: reading) else { return }
            best = max(best ?? Int.min, band.offset + match.score)
        }

        // The alias is just the strongest field: it matches on the same terms as a display name, literal and subsequence alike, and takes the top band of whichever group it lands in.
        if let alias = fields.preparedUserAlias {
            consider(alias, literal: .userAliasLiteral, subsequence: .userAliasSubsequence)
        }
        for name in fields.preparedNames {
            consider(name, literal: .nameLiteral, subsequence: .nameSubsequence)
        }
        // Readings only ever hit literally, so they share the literal band of the field they read.
        if let reading = fields.userAliasReading {
            considerReading(reading, band: .userAliasLiteral)
        }
        for reading in fields.nameReadings {
            considerReading(reading, band: .nameLiteral)
        }
        for alternate in fields.preparedAlternateNames {
            consider(alternate, literal: .alternateNameLiteral, subsequence: .alternateNameSubsequence)
        }
        if let bundleID = fields.preparedBundleID, let identity = fields.preparedBundleIdentity {
            consider(identity, literal: .bundleID, subsequence: nil)
            // A pasted identifier should still resolve, which the trimmed form alone can't do.
            if FuzzyMatch.isExactMatch(query, candidate: bundleID) {
                best = max(best ?? Int.min, Band.bundleID.offset + FuzzyMatch.maximumScore)
            }
        }
        if let executableName = fields.preparedExecutableName {
            consider(executableName, literal: .executableName, subsequence: nil)
        }
        return best
    }

    /// `apple.Photos` for `com.apple.Photos` — the leading reverse-DNS component carries no identity, and `com` alone prefixes nearly every installed app.
    fileprivate static func identifyingPart(of bundleID: String) -> String {
        guard let dot = bundleID.firstIndex(of: ".") else { return bundleID }
        return String(bundleID[bundleID.index(after: dot)...])
    }
}

extension SearchFields {
    /// Spotlight mixes junk in with the real aliases — every bundle lists its own `<Name>.app`, some repeat the display name — and indexing that makes `app` match everything.
    static func usableAlternateNames(
        _ raw: [String], displayName: String, fileName: String
    ) -> [String] {
        let rejected = Set([displayName, fileName].map(strippingAppExtension).map { $0.lowercased() })
        var seen = Set<String>()
        return raw.compactMap { candidate in
            let name = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !isPlaceholder(name) else { return nil }
            let key = strippingAppExtension(name).lowercased()
            guard !key.isEmpty, !rejected.contains(key), seen.insert(key).inserted else { return nil }
            return name
        }
    }

    private static func strippingAppExtension(_ name: String) -> String {
        name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    /// A lone SCREAMING_SNAKE token is an untranslated localization placeholder; `ALTERNATE_NAME_1` really ships on Home, Journal, Maps, Passwords and Weather.
    private static func isPlaceholder(_ name: String) -> Bool {
        name.contains("_") && !name.contains(where: { $0.isLowercase || $0.isWhitespace })
    }
}

/// A name written in Han, kana or Hangul as it is typed in Latin — `微信` as `wei xin`, `weixin` and `wx`. Adapted from Tinycast's `ScriptRomanization` (AGPL-3.0); see docs/vendor/tinycast-launcher.md.
struct SearchReading: Sendable, Hashable {
    /// Words one space apart; when a Han syllable carries ü, a second entry spells it `u` where the first has `v`.
    let spaced: [String]
    /// `spaced` run together, index for index.
    let compact: [String]
    /// One letter per Han syllable and Latin words whole — `wx`, `qqyy`; nil for a name with no Han.
    let initials: String?
    /// The forms above folded once, so matching a reading takes the byte path on every keystroke.
    fileprivate let preparedSpaced: [FuzzyMatch.Candidate]
    fileprivate let preparedCompact: [FuzzyMatch.Candidate]
    fileprivate let preparedInitials: FuzzyMatch.Candidate?

    /// Nil for a name with nothing to read, which is every Latin name: that path is one scan of its scalars.
    init?(_ name: String) {
        guard let script = Self.script(of: name) else { return nil }
        let words: [Word]
        switch script {
        case .han:
            let simplified = Self.words(in: name, locale: "zh_Hans")
            // Hans reads 音樂 a character at a time (`yin le`), so a lone-character Han word sends it to Hant's dictionary.
            if simplified.contains(where: { $0.isHan && $0.syllables.count == 1 }) {
                let traditional = Self.words(in: name, locale: "zh_Hant")
                words = traditional.count < simplified.count ? traditional : simplified
            } else {
                words = simplified
            }
        // The tokenizer reads kanji with their Japanese readings here, which ICU's Mandarin cannot.
        case .japanese: words = Self.words(in: name, locale: "ja")
        case .hangul: words = Self.words(in: name, locale: "ko")
        }
        let syllables = words.flatMap(\.syllables)
        guard !syllables.isEmpty else { return nil }
        var spacedForms = [syllables.joined(separator: " ")]
        // The tokenizer spells ü as `v`, the way pinyin keyboards type it; `lu` for 绿 is the other habit.
        if words.contains(where: { $0.isHan && $0.syllables.contains { $0.contains("v") } }) {
            let plain = words.flatMap { word in
                word.isHan ? word.syllables.map { $0.replacingOccurrences(of: "v", with: "u") } : word.syllables
            }
            spacedForms.append(plain.joined(separator: " "))
        }
        spaced = spacedForms
        compact = spacedForms.map { $0.replacingOccurrences(of: " ", with: "") }
        initials =
            words.contains(where: \.isHan)
            ? words.map { $0.isHan ? String($0.syllables.compactMap(\.first)) : $0.syllables.joined() }.joined()
                .replacingOccurrences(of: " ", with: "")
            : nil
        preparedSpaced = spaced.map { FuzzyMatch.Candidate(normalized: $0) }
        preparedCompact = compact.map { FuzzyMatch.Candidate(normalized: $0) }
        preparedInitials = initials.map { FuzzyMatch.Candidate(normalized: $0) }
    }

    /// A name transcribes in about half a millisecond, so a rescan reuses what the last pass already read.
    struct Cache: Sendable {
        private var previous: [String: SearchReading?]
        private var current: [String: SearchReading?] = [:]

        init() { previous = [:] }

        /// Only names the last pass asked about carry forward, so renamed or removed entries fall out.
        init(reusing cache: Cache) { previous = cache.current }

        mutating func reading(for name: String) -> SearchReading? {
            if let cached = current[name] { return cached }
            let reading = previous[name] ?? SearchReading(name)
            current[name] = .some(reading)
            return reading
        }
    }

    /// Whether a query mixes Latin with a script a reading covers, the one shape worth reading at query time.
    static func isMixedScript(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0)) }
            && script(of: text) != nil
    }

    private enum Script {
        case han
        case japanese
        case hangul
    }

    /// Kana wins over Han, so a Japanese title with kanji in it is read as Japanese.
    private static func script(of name: String) -> Script? {
        var hasHan = false
        var hasHangul = false
        for scalar in name.unicodeScalars where !scalar.isASCII {
            if contains(kanaRanges, scalar) { return .japanese }
            if contains(hanRanges, scalar) {
                hasHan = true
            } else if contains(hangulRanges, scalar) {
                hasHangul = true
            }
        }
        if hasHan { return .han }
        return hasHangul ? .hangul : nil
    }

    private struct Word {
        let isHan: Bool
        /// One per Han character for a Han word; a single entry for anything else.
        let syllables: [String]
    }

    /// `CFStringTokenizer` reads by word from a dictionary, which is what gets `音乐` right as `yin yue` where ICU's per-character transform says `yin le`.
    private static func words(in name: String, locale: String) -> [Word] {
        let text = name as NSString
        let tokenizer = CFStringTokenizerCreate(
            nil, text, CFRange(location: 0, length: text.length), kCFStringTokenizerUnitWord,
            Locale(identifier: locale) as CFLocale)
        var words: [Word] = []
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let token = text.substring(with: NSRange(location: range.location, length: range.length))
            let transcription =
                CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription)
                as? String
            let reading = folded(transcription ?? token)
            guard !reading.isEmpty else { continue }
            let hanCount = token.unicodeScalars.count { contains(hanRanges, $0) }
            guard locale.hasPrefix("zh"), hanCount > 0, hanCount == token.unicodeScalars.count else {
                words.append(Word(isHan: false, syllables: [reading]))
                continue
            }
            let guide = folded(token.applyingTransform(.mandarinToLatin, reverse: false) ?? "")
                .split(separator: " ").map(String.init)
            words.append(
                Word(isHan: true, syllables: syllables(of: reading, count: hanCount, guide: guide) ?? [reading]))
        }
        return words
    }

    /// Lowercase ASCII with ü as `v`; anything that is neither letter nor digit becomes a word break.
    private static func folded(_ text: String) -> String {
        let decomposed = text.decomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "u\u{0308}", with: "v")
            .replacingOccurrences(of: "U\u{0308}", with: "v")
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        let words = decomposed.split { !($0.isLetter || $0.isNumber) }
        return words.joined(separator: " ")
    }

    /// The tokenizer runs a word's syllables together (`weixin`); this splits them back into exactly one valid syllable per character, preferring ICU's per-character reading where two splits are possible (`fang an`, not `fan gan`).
    private static func syllables(of reading: String, count: Int, guide: [String]) -> [String]? {
        let letters = Array(reading.utf8)
        let length = letters.count
        guard count > 0, length >= count, length <= count * 6 else { return nil }
        let guide = guide.count == count ? guide : []
        // best[i][p]: the most guide agreements for i syllables covering the first p letters, -1 when unreachable.
        var best = Array(repeating: Array(repeating: -1, count: length + 1), count: count + 1)
        var cut = best
        best[0][0] = 0
        for index in 0..<count {
            for start in 0..<length where best[index][start] >= 0 {
                for end in (start + 1)...min(start + 6, length) {
                    let piece = String(decoding: letters[start..<end], as: UTF8.self)
                    guard pinyinSyllables.contains(piece) else { continue }
                    let agreement = best[index][start] + (guide.isEmpty || guide[index] != piece ? 0 : 1)
                    if agreement > best[index + 1][end] {
                        best[index + 1][end] = agreement
                        cut[index + 1][end] = start
                    }
                }
            }
        }
        guard best[count][length] >= 0 else { return nil }
        var pieces: [String] = []
        var end = length
        for index in stride(from: count, to: 0, by: -1) {
            let start = cut[index][end]
            pieces.append(String(decoding: letters[start..<end], as: UTF8.self))
            end = start
        }
        return pieces.reversed()
    }

    private static func contains(_ ranges: [ClosedRange<UInt32>], _ scalar: Unicode.Scalar) -> Bool {
        ranges.contains { $0.contains(scalar.value) }
    }

    private static let hanRanges: [ClosedRange<UInt32>] = [
        0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,
    ]
    private static let kanaRanges: [ClosedRange<UInt32>] = [
        0x3040...0x309F, 0x30A0...0x30FF, 0x31F0...0x31FF,
    ]
    private static let hangulRanges: [ClosedRange<UInt32>] = [
        0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xAC00...0xD7AF,
    ]

    /// Every toneless Mandarin syllable ICU's `Han-Latin` emits for U+4E00–U+9FFF, with ü spelled `v`; a closed inventory, not a word list.
    private static let pinyinSyllables: Set<String> = Set(
        """
        a ai an ang ao ba bai ban bang bao bei ben beng bi bian biao bie bin bing bo bu ca cai can cang cao ce cen \
        ceng cha chai chan chang chao che chen cheng chi chong chou chu chua chuai chuan chuang chui chun chuo ci \
        cong cou cu cuan cui cun cuo da dai dan dang dao de den deng di dia dian diao die ding diu dong dou du duan \
        dui dun duo e ei en eng er fa fan fang fei fen feng fiao fo fou fu ga gai gan gang gao ge gei gen geng gong \
        gou gu gua guai guan guang gui gun guo ha hai han hang hao he hei hen heng hm hong hou hu hua huai huan \
        huang hui hun huo ji jia jian jiang jiao jie jin jing jiong jiu ju juan jue jun ka kai kan kang kao ke kei \
        ken keng kong kou ku kua kuai kuan kuang kui kun kuo la lai lan lang lao le lei leng li lia lian liang liao \
        lie lin ling liu lo long lou lu luan lun luo lv lve m ma mai man mang mao me mei men meng mi mian miao mie \
        min ming miu mo mou mu n na nai nan nang nao ne nei nen neng ng ni nian niang niao nie nin ning niu nong \
        nou nu nuan nun nuo nv nve o ou pa pai pan pang pao pei pen peng pi pian piao pie pin ping po pou pu qi qia \
        qian qiang qiao qie qin qing qiong qiu qu quan que qun ran rang rao re ren reng ri rong rou ru rua ruan rui \
        run ruo sa sai san sang sao se sen seng sha shai shan shang shao she shei shen sheng shi shou shu shua \
        shuai shuan shuang shui shun shuo si song sou su suan sui sun suo ta tai tan tang tao te teng ti tian tiao \
        tie ting tong tou tu tuan tui tun tuo wa wai wan wang wei wen weng wo wu xi xia xian xiang xiao xie xin \
        xing xiong xiu xu xuan xue xun ya yan yang yao ye yi yin ying yo yong you yu yuan yue yun za zai zan zang \
        zao ze zei zen zeng zha zhai zhan zhang zhao zhe zhen zheng zhi zhong zhou zhu zhua zhuai zhuan zhuang \
        zhui zhun zhuo zi zong zou zu zuan zui zun zuo
        """.split(separator: " ").map(String.init))
}
