import Foundation

/// A language Google Cloud Translation can translate into. The table is fixed at compile time: a
/// language menu is not worth a network round trip, and Settings has to render offline.
struct TranslationLanguage: Identifiable, Equatable, Sendable {
    let code: String
    let name: String

    var id: String { code }
}

enum TranslationLanguages {
    /// Ordered by name so Settings can offer it as-is.
    static let all: [TranslationLanguage] = [
        TranslationLanguage(code: "ar", name: "Arabic"),
        TranslationLanguage(code: "bn", name: "Bengali"),
        TranslationLanguage(code: "bg", name: "Bulgarian"),
        TranslationLanguage(code: "zh-CN", name: "Chinese (Simplified)"),
        TranslationLanguage(code: "zh-TW", name: "Chinese (Traditional)"),
        TranslationLanguage(code: "cs", name: "Czech"),
        TranslationLanguage(code: "da", name: "Danish"),
        TranslationLanguage(code: "nl", name: "Dutch"),
        TranslationLanguage(code: "en", name: "English"),
        TranslationLanguage(code: "fi", name: "Finnish"),
        TranslationLanguage(code: "fr", name: "French"),
        TranslationLanguage(code: "de", name: "German"),
        TranslationLanguage(code: "el", name: "Greek"),
        TranslationLanguage(code: "iw", name: "Hebrew"),
        TranslationLanguage(code: "hi", name: "Hindi"),
        TranslationLanguage(code: "hu", name: "Hungarian"),
        TranslationLanguage(code: "id", name: "Indonesian"),
        TranslationLanguage(code: "it", name: "Italian"),
        TranslationLanguage(code: "ja", name: "Japanese"),
        TranslationLanguage(code: "ko", name: "Korean"),
        TranslationLanguage(code: "ms", name: "Malay"),
        TranslationLanguage(code: "no", name: "Norwegian"),
        TranslationLanguage(code: "fa", name: "Persian"),
        TranslationLanguage(code: "pl", name: "Polish"),
        TranslationLanguage(code: "pt", name: "Portuguese"),
        TranslationLanguage(code: "ro", name: "Romanian"),
        TranslationLanguage(code: "ru", name: "Russian"),
        TranslationLanguage(code: "es", name: "Spanish"),
        TranslationLanguage(code: "sv", name: "Swedish"),
        TranslationLanguage(code: "th", name: "Thai"),
        TranslationLanguage(code: "tr", name: "Turkish"),
        TranslationLanguage(code: "uk", name: "Ukrainian"),
        TranslationLanguage(code: "vi", name: "Vietnamese"),
    ]

    /// What the plugin translated into before targets were configurable.
    static let defaultTargetCodes = ["zh-CN", "en"]

    /// When detection is inconclusive the text is treated as English, so a target list that
    /// contains English still drops its own row rather than paying for a pointless request.
    static let fallbackSourceCode = "en"

    static func language(for code: String) -> TranslationLanguage? {
        all.first { $0.code.caseInsensitiveCompare(code) == .orderedSame }
    }

    static func name(for code: String) -> String {
        language(for: code)?.name ?? code
    }

    /// Resolves stored codes into languages, dropping unknown ones and repeats but keeping order.
    static func targets(for codes: [String]) -> [TranslationLanguage] {
        var seen: Set<String> = []
        return codes.compactMap { language(for: $0) }.filter { seen.insert($0.code).inserted }
    }

    /// True when translating into `target` would hand back the text unchanged.
    static func isSameLanguage(target: String, as source: String) -> Bool {
        let target = canonical(target)
        let source = canonical(source)
        if target == source { return true }
        // Simplified and Traditional are real translations of each other, so `zh` needs an exact match.
        if target.hasPrefix("zh") || source.hasPrefix("zh") { return false }
        return primary(target) == primary(source)
    }

    /// Maps what a language detector reports onto the codes this table uses.
    static func normalizedSource(_ detected: String?) -> String {
        guard let detected, !detected.isEmpty else { return fallbackSourceCode }
        let canonical = canonical(detected)
        if let exact = all.first(where: { self.canonical($0.code) == canonical }) { return exact.code }
        if let byPrimary = all.first(where: { primary(self.canonical($0.code)) == primary(canonical) })
        {
            return byPrimary.code
        }
        return detected
    }

    /// Detector output and Google's codes disagree on a handful of languages; reconcile them here so
    /// every comparison in the plugin is made on one spelling.
    private static func canonical(_ code: String) -> String {
        let lowered = code.lowercased().replacingOccurrences(of: "_", with: "-")
        switch lowered {
        case "zh-hans", "zh": return "zh-cn"
        case "zh-hant": return "zh-tw"
        case "he": return "iw"
        case "nb", "nn": return "no"
        case "in": return "id"
        default: return lowered
        }
    }

    private static func primary(_ code: String) -> String {
        String(code.prefix { $0 != "-" })
    }
}

/// Apple's on-device translator needs no key and sends nothing; Google's key is its whole gate.
enum TranslationProvider: String, CaseIterable, Identifiable, Sendable {
    case apple
    case google

    var id: String { rawValue }

    var name: String {
        switch self {
        case .apple: "Apple (On This Mac)"
        case .google: "Google Cloud Translation"
        }
    }

    var loadingMessage: String {
        switch self {
        case .apple: "Translating on this Mac…"
        case .google: "Translating with Google Cloud…"
        }
    }

    /// An unanswered choice follows the key: whoever already set one up keeps Google.
    static func resolved(stored: String?, hasGoogleKey: Bool) -> TranslationProvider {
        stored.flatMap(TranslationProvider.init(rawValue:)) ?? (hasGoogleKey ? .google : .apple)
    }

    /// The one readiness rule both surfaces and the page share.
    func isReady(hasGoogleKey: Bool) -> Bool {
        self == .apple || hasGoogleKey
    }
}

/// Apple's translator speaks `Locale.Language`; adapted from Tinycast's `TextTranslator` (AGPL-3.0).
enum AppleTranslationLanguages {
    /// Reader languages are much likelier in short, ambiguous text than the detector's raw odds say.
    static let readerLanguageOdds = 20.0

    /// Google spells four languages differently from the identifiers Apple's translator expects.
    static func identifier(for code: String) -> String {
        switch code.lowercased().replacingOccurrences(of: "_", with: "-") {
        case "zh-cn": "zh-Hans"
        case "zh-tw": "zh-Hant"
        case "iw": "he"
        case "no": "nb"
        default: code
        }
    }

    static func language(for code: String) -> Locale.Language {
        Locale.Language(identifier: identifier(for: code))
    }

    /// A region is not a language, but a script is: Egyptian into Saudi Arabic is no translation.
    static func isSameLanguage(_ lhs: Locale.Language, _ rhs: Locale.Language) -> Bool {
        let lhs = Locale.Language(identifier: lhs.maximalIdentifier)
        let rhs = Locale.Language(identifier: rhs.maximalIdentifier)
        return lhs.languageCode == rhs.languageCode && lhs.script == rhs.script
    }

    /// Whether Apple's supported list carries the language at all, in any region.
    static func supports(_ code: String, among supported: [Locale.Language]) -> Bool {
        let wanted = language(for: code)
        return supported.contains { isSameLanguage($0, wanted) }
    }

    /// A download is a locale, so the region a bare code resolves to can miss the one installed.
    static func variants(of language: Locale.Language, among supported: [Locale.Language])
        -> [Locale.Language]
    {
        let wanted = Locale.Language(identifier: language.maximalIdentifier)
        return [language]
            + supported.filter {
                let candidate = Locale.Language(identifier: $0.maximalIdentifier)
                return candidate.languageCode == wanted.languageCode
                    && candidate.script == wanted.script && !$0.isEquivalent(to: language)
            }
    }

    /// The detector's hypotheses weighted toward the reader's own languages; nil when it has none.
    static func weightedSource(hypotheses: [String: Double], readerLanguages: [String]) -> String? {
        let readers = readerLanguages.map(Locale.Language.init(identifier:))
        return hypotheses
            .filter { $0.key != "und" }
            .map { code, probability in
                let language = Locale.Language(identifier: code)
                let isReaders = readers.contains { isSameLanguage($0, language) }
                return (code: code, weight: probability * (isReaders ? readerLanguageOdds : 1))
            }
            .max { ($0.weight, $1.code) < ($1.weight, $0.code) }?.code
    }

    /// A download is a pair: the reader's language first, then another target, then a last resort.
    static func downloadPartner(
        for target: String, readerLanguages: [String], otherTargets: [String]
    ) -> String {
        let wanted = language(for: target)
        let candidates = readerLanguages + otherTargets + ["en", "zh-CN"]
        return candidates.first { !isSameLanguage(language(for: $0), wanted) } ?? "en"
    }
}

/// Why Apple's translator could not produce one target's row.
enum AppleTranslationFailure: LocalizedError, Equatable, Sendable {
    case unsupported(source: String, target: String)
    /// A missing target is downloadable from Translate settings; a missing source only from macOS.
    case notInstalled(language: String, isTarget: Bool)
    case failed

    var errorDescription: String? {
        switch self {
        case .unsupported(let source, let target):
            "Apple Translation can't translate \(source) into \(target)."
        case .notInstalled(let language, true):
            "\(language) isn't downloaded for Apple Translation. Download it in Translate settings."
        case .notInstalled(let language, false):
            "\(language) isn't downloaded for Apple Translation. Add it in System Settings ▸ "
                + "General ▸ Language & Region ▸ Translation Languages."
        case .failed:
            "Apple Translation couldn't translate this text."
        }
    }
}

/// What Settings shows beside a target while Apple is the provider.
enum AppleTargetStatus: Equatable, Sendable {
    case installed
    case downloadable
    case unsupported
}

/// The one knob that decides what typing costs. Google bills per request per target language, so the
/// Translate page waits out this much silence before it spends anything. Retune here and nowhere
/// else: a shorter pause bills a fast typist mid-word, a longer one reads as a page that is broken.
enum TranslateTiming {
    static let typingPause: Duration = .seconds(1)
}

/// Which surface the plugin's one palette screen is showing: the result of Translate Selected Text,
/// or the Translate page whose search field is the text being translated.
enum TranslateScreen: Equatable, Sendable {
    case selection
    case compose
}

enum TranslateState: Equatable, Sendable {
    case idle
    case loading(original: String, targets: [TranslationLanguage])
    case translated(TranslationResult)
    case failed(String)

    /// The text this state belongs to, so a snapshot can refuse to show an answer under text that
    /// did not produce it.
    var original: String? {
        switch self {
        case .loading(let original, _): original
        case .translated(let result): result.original
        case .idle, .failed: nil
        }
    }
}

struct TranslationRow: Identifiable, Equatable, Sendable {
    let code: String
    let name: String
    let text: String
    /// One target's failure stays on its own row so the other targets still arrive.
    var failure: String? = nil

    var id: String { code }

    static func failed(_ target: TranslationLanguage, _ message: String) -> TranslationRow {
        TranslationRow(code: target.code, name: target.name, text: "", failure: message)
    }
}

struct TranslationResult: Equatable, Sendable {
    let original: String
    /// Detected on this Mac before anything leaves it; English when detection is inconclusive.
    let sourceLanguage: String
    let rows: [TranslationRow]

    /// Only a result with no failed row is memoized: a later download or retry must still run.
    var isComplete: Bool { rows.allSatisfy { $0.failure == nil } }

    /// What Copy and Replace write: the translations alone, never a failure message.
    var translatedText: String {
        rows.filter { $0.failure == nil }.map(\.text).joined(separator: "\n\n")
    }
}

extension TranslateState {
    /// A run whose every target failed for one reason is a failure, not a list of identical rows.
    static func settled(original: String, sourceLanguage: String, rows: [TranslationRow])
        -> TranslateState
    {
        let failures = Set(rows.compactMap(\.failure))
        if !rows.isEmpty, failures.count == 1, rows.allSatisfy({ $0.failure != nil }) {
            return .failed(failures.first!)
        }
        return .translated(
            TranslationResult(original: original, sourceLanguage: sourceLanguage, rows: rows))
    }
}

enum TranslateRowID {
    /// A language code can never collide with these: none of them contain a letter sequence this long.
    static let original = "original"
    /// Offered only after a failure — a retry is the one request the page asks the user to spend.
    static let retry = "translate-retry"
}

/// The re-billing guard. Text already translated into exactly these targets is never requested
/// again: retyping it, backspacing back to it, or running the same selection twice is free. Bounded
/// and in memory only — nothing here is ever written to disk.
struct TranslationMemo: Equatable, Sendable {
    struct Key: Hashable, Sendable {
        let text: String
        let targets: [String]
        /// Switching provider re-translates rather than answering with the other provider's text.
        let provider: TranslationProvider
    }

    static let capacity = 24

    private var order: [Key] = []
    private var entries: [Key: TranslationResult] = [:]

    static func key(text: String, targets: [String], provider: TranslationProvider) -> Key {
        Key(text: text, targets: targets, provider: provider)
    }

    var count: Int { entries.count }

    func value(for key: Key) -> TranslationResult? { entries[key] }

    mutating func insert(_ result: TranslationResult, for key: Key) {
        guard result.isComplete else { return }
        if entries[key] == nil { order.append(key) }
        entries[key] = result
        while order.count > Self.capacity {
            entries.removeValue(forKey: order.removeFirst())
        }
    }

    mutating func removeAll() {
        order.removeAll()
        entries.removeAll()
    }
}

struct GoogleTranslationRequest: Encodable, Equatable, Sendable {
    let q: String
    let target: String
    let format = "text"
}

struct GoogleTranslationResponse: Decodable, Equatable, Sendable {
    struct Payload: Decodable, Equatable, Sendable {
        let translations: [Translation]
    }

    /// Google also reports the language it detected; Spotter detects on device before sending, so
    /// there is nothing left to read off the response.
    struct Translation: Decodable, Equatable, Sendable {
        let translatedText: String
    }

    let data: Payload
}

struct GoogleTranslationErrorResponse: Decodable, Sendable {
    struct Payload: Decodable, Sendable {
        let message: String?
    }

    let error: Payload?
}

enum GoogleTranslationError: LocalizedError, Equatable, Sendable {
    case missingAPIKey
    case noTargets
    case invalidResponse
    case http(Int, detail: String?)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            "Add a Google Cloud Translation API key in Translate settings."
        case .noTargets:
            "Add a translation language in Translate settings."
        case .invalidResponse:
            "Google Cloud Translation returned an unreadable response."
        case .http(let status, let detail):
            if let detail, !detail.isEmpty {
                "Google Cloud Translation: \(detail) (HTTP \(status))"
            } else {
                "Google Cloud Translation failed (HTTP \(status))."
            }
        }
    }
}

/// The keys the Quick Translate bubble claims while it is on screen. Each claim is a Carbon-held
/// key taken from the frontmost app, so a claim may exist only while its action can actually run:
/// `active` is that whole rule, and the controller holds exactly the set it returns and nothing
/// else. Key codes stay in the controller — this file is Foundation-only.
enum QuickTranslateKeyAction: String, CaseIterable, Sendable {
    case dismiss
    case copy
    case replaceSelection = "replace-selection"
    case openComparison = "open-comparison"
    case closeComparison = "close-comparison"

    static func active(hasResult: Bool, canReplace: Bool, showsOriginal: Bool)
        -> Set<QuickTranslateKeyAction>
    {
        // A loading or failed bubble earns Escape alone: there is no translation to act on yet.
        guard hasResult else { return [.dismiss] }
        var actions: Set<QuickTranslateKeyAction> = [.dismiss, .copy]
        // Nothing to replace unless the text came out of someone's selection.
        if canReplace { actions.insert(.replaceSelection) }
        // Only the arrow that would change something is claimed; the other stays with the app.
        actions.insert(showsOriginal ? .closeComparison : .openComparison)
        return actions
    }

    /// The footer's slots, left to right. A `Set` has no order and the slots are positional, so the
    /// presentation order lives here rather than in whatever sequence the set happens to iterate.
    /// Copy is the primary action and leads; the two comparison arrows share the last slot, since
    /// `active` never makes both live at once.
    static let footerOrder: [QuickTranslateKeyAction] = [
        .copy, .replaceSelection, .openComparison, .closeComparison,
    ]

    /// The footer's buttons, derived from the same `active` set the key claims use so a visible
    /// button and a claimed key can never disagree about what the bubble can do. Escape has no
    /// button — clicking outside already does it.
    static func footerActions(hasResult: Bool, canReplace: Bool, showsOriginal: Bool)
        -> [QuickTranslateKeyAction]
    {
        let live = active(hasResult: hasResult, canReplace: canReplace, showsOriginal: showsOriginal)
        return footerOrder.filter(live.contains)
    }
}

extension TranslateState {
    var quickPanelText: String? {
        switch self {
        case .idle: nil
        case .loading(let original, _): original
        case .failed(let message): message
        case .translated(let result):
            result.rows.map { $0.failure ?? $0.text }.joined(separator: "\n\n")
        }
    }
}
