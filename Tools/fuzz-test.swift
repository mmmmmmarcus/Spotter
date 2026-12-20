// Standalone test for the launcher matcher. Compiles the real Spotter/Core/SearchRelevance.swift —
// there is no copy of the scorer here, so a scoring change is caught rather than mirrored by hand.
//
//   swiftc -swift-version 6 Spotter/Core/SearchRelevance.swift Tools/fuzz-test.swift \
//       -o /tmp/fuzz-test && /tmp/fuzz-test

import Foundation

@main
struct FuzzTest {
    // MARK: - Corpus

    struct App {
        let name: String
        var alternates: [String] = []
        var bundleID: String?
        var executable: String?
        /// The user's own alias, folded in at rank time by `AppIndex` rather than stored on the entry.
        var userAlias: String?

        /// Mirrors AppEntry.searchFields, including the alternate-name sanitizing the scan applies.
        var fields: SearchFields {
            SearchFields(
                names: [name], userAlias: userAlias,
                alternateNames: SearchFields.usableAlternateNames(
                    alternates, displayName: name, fileName: name + ".app"),
                bundleID: bundleID, executableName: executable)
        }
    }

    // Alternate names taken verbatim from real kMDItemAlternateNames output, junk included.
    static let apps: [App] = [
        App(name: "Google Chrome", alternates: ["Google Chrome.app"], bundleID: "com.google.Chrome"),
        App(name: "Chess", alternates: ["Chess.app"], bundleID: "com.apple.Chess"),
        App(name: "Time Machine", bundleID: "com.apple.backup.launcher"),
        App(
            name: "Safari", alternates: ["浏览器", "browser", "사파리", "Safari.app"],
            bundleID: "com.apple.Safari"),
        App(name: "Bluetooth File Exchange"),
        App(name: "Screenshot"),
        App(name: "Screen Sharing"),
        App(
            name: "Visual Studio Code", bundleID: "com.microsoft.VSCode",
            executable: "Electron"),
        App(name: "Photos", bundleID: "com.apple.Photos"),
        App(name: "App Store", bundleID: "com.apple.AppStore"),
        App(
            name: "System Settings",
            alternates: ["Preferences", "Settings", "System Preferences", "System Settings.app"],
            bundleID: "com.apple.systempreferences"),
        App(name: "Calendar", alternates: ["iCal", "Calendar.app"], bundleID: "com.apple.iCal"),
        App(name: "Terminal", bundleID: "com.apple.Terminal"),
        App(name: "WhatsApp", bundleID: "net.whatsapp.WhatsApp"),
        App(name: "Wick"),
        App(name: "ChatGPT", alternates: ["Codex", "ChatGPT.app"], bundleID: "com.openai.codex"),
        // Nothing named "Codex" — its display name merely contains c-o-d-e…x as a subsequence.
        App(name: "Code Explorer"),
        App(name: "Books", alternates: ["Apple Books", "iBooks", "Books.app"]),
        App(name: "Contacts", alternates: ["Address Book", "Contacts.app"]),
        // Ships an untranslated localization placeholder — see SearchFields.usableAlternateNames.
        App(name: "Maps", alternates: ["ALTERNATE_NAME_1", "Maps.app"]),
        // Alternate that only repeats the display name; contributes nothing.
        App(name: "Image Playground", alternates: ["Image Playground", "Image Playground.app"]),
        App(name: "Spotter Version"),
        // The one corpus entry carrying a user alias.
        App(name: "kitty", bundleID: "net.kovidgoyal.kitty", userAlias: "iterm"),
    ]

    static func app(_ name: String) -> App { apps.first { $0.name == name }! }

    static func score(_ query: String, _ name: String) -> Int? {
        SearchRelevance.score(query: query, fields: app(name).fields)
    }

    /// Mirrors AppIndex.rank: strongest field, plus the learned boost, then the alphabetical tiebreak.
    static func rank(_ query: String, boosts: [String: Int] = [:]) -> [String] {
        apps.compactMap { app -> (String, Int)? in
            guard let s = SearchRelevance.score(query: query, fields: app.fields) else { return nil }
            return (app.name, s + boosts[app.name, default: 0])
        }
        .sorted {
            $0.1 != $1.1 ? $0.1 > $1.1
                : $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending
        }
        .map(\.0)
    }

    static func above(_ ranked: [String], _ winner: String, _ loser: String) -> Bool {
        guard let w = ranked.firstIndex(of: winner), let l = ranked.firstIndex(of: loser) else {
            return false
        }
        return w < l
    }

    // MARK: - Harness

    nonisolated(unsafe) static var failures = 0

    static func check(_ description: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if condition {
            print("PASS  \(description)")
        } else {
            print("FAIL  \(description)  \(detail())")
            failures += 1
        }
    }

    static func main() {
        displayNameRanking()
        fieldPriority()
        userAliases()
        alternateNameSanitizing()
        identifierFields()
        edgeCases()
        propertyLoop()
        romanizedReadings()
        romanizedRanking()
        readingBenchmark()

        print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: - Display-name ranking (unchanged behavior)

    static func displayNameRanking() {
        print("\n# display-name ranking")

        let chrome = rank("chrome")
        check("'chrome' top is Google Chrome", chrome.first == "Google Chrome", "got \(chrome)")
        check("'chrome' does not include Chess", !chrome.contains("Chess"), "got \(chrome)")

        let ch = rank("ch")
        check("'ch' includes Google Chrome", ch.contains("Google Chrome"), "got \(ch)")
        check("'ch' includes Chess", ch.contains("Chess"))
        check("'ch' ranks Chess (prefix) above Chrome", above(ch, "Chess", "Google Chrome"), "got \(ch)")

        check("'saf' top is Safari", rank("saf").first == "Safari", "got \(rank("saf"))")
        check("'tm' includes Time Machine", rank("tm").contains("Time Machine"), "got \(rank("tm"))")
        check(
            "'code' includes Visual Studio Code", rank("code").contains("Visual Studio Code"),
            "got \(rank("code"))")
        check("'terminal' exact top", rank("terminal").first == "Terminal")
        check(
            "a partial version query finds the normal launcher result",
            rank("vrsn").first == "Spotter Version", "got \(rank("vrsn"))")
        check("'xyz' matches nothing", rank("xyz").isEmpty, "got \(rank("xyz"))")

        let defaultW = rank("w")
        check(
            "shorter Wick wins the default prefix tie", above(defaultW, "Wick", "WhatsApp"),
            "got \(defaultW)")
        let learnedW = rank("w", boosts: ["WhatsApp": 2_100])
        check(
            "learned boost promotes WhatsApp within the prefix tier",
            above(learnedW, "WhatsApp", "Wick"), "got \(learnedW)")

        let marked = "\u{200E}WhatsApp"
        check(
            "invisible format mark does not demote a prefix match",
            FuzzyMatch.score(query: "w", candidate: marked)
                == FuzzyMatch.score(query: "w", candidate: "WhatsApp"))
        check(
            "learned marked WhatsApp can outrank Wick",
            FuzzyMatch.score(query: "w", candidate: marked)! + 2_100
                > FuzzyMatch.score(query: "w", candidate: "Wick")!)

        check("exact tier", FuzzyMatch.match(query: "chess", candidate: "Chess")?.tier == .exact)
        check("prefix tier", FuzzyMatch.match(query: "che", candidate: "Chess")?.tier == .prefix)
        check(
            "word-start tier",
            FuzzyMatch.match(query: "chrome", candidate: "Google Chrome")?.tier == .wordStart)
        check(
            "substring tier", FuzzyMatch.match(query: "afar", candidate: "Safari")?.tier == .substring)
        check(
            "subsequence tier",
            FuzzyMatch.match(query: "tm", candidate: "Time Machine")?.tier == .subsequence)
        check("no match is nil", FuzzyMatch.match(query: "zzz", candidate: "Chess") == nil)
        check(
            "only subsequence is non-literal",
            [FuzzyMatch.Tier.exact, .prefix, .wordStart, .substring].allSatisfy(\.isLiteral)
                && !FuzzyMatch.Tier.subsequence.isLiteral)
    }

    // MARK: - Field priority

    static func fieldPriority() {
        print("\n# field priority")

        // The decision this feature turns on: an alias the vendor declared beats letter soup.
        let codex = rank("codex")
        check("'codex' finds ChatGPT at all", codex.contains("ChatGPT"), "got \(codex)")
        check(
            "'codex' ranks the exact alias above a subsequence display-name hit",
            above(codex, "ChatGPT", "Code Explorer"), "got \(codex)")

        // ...but a strong display-name match still wins outright.
        let code = rank("code")
        check(
            "'code' ranks the prefix display name above the alias holder",
            above(code, "Code Explorer", "ChatGPT"), "got \(code)")

        let ical = rank("ical")
        check("'ical' finds Calendar by alias", ical.first == "Calendar", "got \(ical)")
        check("'ibooks' finds Books by alias", rank("ibooks").first == "Books", "got \(rank("ibooks"))")
        check(
            "'address book' finds Contacts by alias", rank("address book").first == "Contacts",
            "got \(rank("address book"))")
        check("'browser' finds Safari by alias", rank("browser").first == "Safari", "got \(rank("browser"))")
        check("non-Latin alias matches", rank("浏览器").first == "Safari", "got \(rank("浏览器"))")
        check(
            "'system preferences' finds System Settings by alias",
            rank("system preferences").first == "System Settings")

        // Band ordering, asserted directly on the scores.
        let userAlias = score("iterm", "kitty")!
        let nameLiteral = score("chatgpt", "ChatGPT")!
        let aliasLiteral = score("codex", "ChatGPT")!
        let nameSubsequence = score("codex", "Code Explorer")!
        let aliasSubsequence = score("aplbks", "Books")!
        let identifier = score("openai", "ChatGPT")!
        let executable = score("electron", "Visual Studio Code")!
        let ordered = [
            userAlias, nameLiteral, aliasLiteral, nameSubsequence, aliasSubsequence, identifier,
            executable,
        ]
        check(
            "bands are strictly ordered: user alias > name > alias > name-fuzzy > alias-fuzzy > id > exec",
            zip(ordered, ordered.dropFirst()).allSatisfy { $0 > $1 }, "got \(ordered)")
        check(
            "every band is a whole stride apart",
            zip(ordered, ordered.dropFirst()).allSatisfy {
                $0 - $1 > FuzzyMatch.maximumScore
            }, "got \(ordered)")

        // The strongest field wins; a weaker field on the same entry never drags it down.
        check(
            "Safari's exact display name beats its own alias band",
            score("safari", "Safari")! >= 6 * SearchRelevance.bandStride)
        check(
            "an entry with no matching field scores nil", score("qqqq", "Safari") == nil)
    }

    // MARK: - User aliases

    static func userAliases() {
        print("\n# user aliases")

        check("an alias ranks its entry first", rank("iterm").first == "kitty", "got \(rank("iterm"))")
        check(
            "the alias band sits one whole stride above every display name",
            score("iterm", "kitty")! >= 7 * SearchRelevance.bandStride)
        // Scored directly rather than through the corpus: an aliased collision in `apps` would
        // rewrite the display-name section's rankings, which are guarding a different property.
        let aliased = SearchFields(names: ["Ghostty"], userAlias: "terminal")
        check(
            "an alias beats another entry's exact display name",
            SearchRelevance.score(query: "terminal", fields: aliased)!
                > score("terminal", "Terminal")!)
        check(
            "a prefix of the alias claims the band",
            score("ite", "kitty")! >= 7 * SearchRelevance.bandStride)
        check(
            "a hit buried inside the alias claims it too",
            score("term", "kitty")! >= 7 * SearchRelevance.bandStride)
        // The alias matches on the same terms as a display name, subsequences included.
        check("a subsequence of the alias matches", score("itm", "kitty") != nil)
        check(
            "but a subsequence hit sits below every literal one",
            score("itm", "kitty")! >= 4 * SearchRelevance.bandStride
                && score("itm", "kitty")! < 5 * SearchRelevance.bandStride)
        // Same text, same query, stronger field: the alias has to win, subsequences included.
        check(
            "an alias subsequence outranks the same hit on a display name",
            SearchRelevance.score(
                query: "itm", fields: SearchFields(names: ["\u{FFFF}"], userAlias: "iterm"))!
                > SearchRelevance.score(query: "itm", fields: SearchFields(names: ["iterm"]))!)
        check(
            "the strongest field still wins on an aliased entry",
            score("kitty", "kitty")! >= 6 * SearchRelevance.bandStride
                && score("kitty", "kitty")! < 7 * SearchRelevance.bandStride)
        check("an entry with no alias is unaffected", score("iterm", "Terminal") == nil)
    }

    // MARK: - Spotlight junk

    static func alternateNameSanitizing() {
        print("\n# alternate-name sanitizing")

        let app = rank("app")
        check("'app' still finds App Store", app.first == "App Store", "got \(app)")
        // The tail here is `com.apple.*` bundle ids, which the identifier band keeps below every name hit.
        check(
            "'app' matches nothing by display name that isn't a real hit",
            app.filter { score("app", $0)! >= 5 * SearchRelevance.bandStride }
                == ["App Store", "WhatsApp", "Books"], "got \(app)")
        check(
            "'.app' alternates are dropped entirely",
            !apps.contains { $0.fields.alternateNames.contains { $0.hasSuffix(".app") } })
        check("'alternate' matches nothing", rank("alternate").isEmpty, "got \(rank("alternate"))")
        check(
            "the ALL_CAPS placeholder is dropped", Self.app("Maps").fields.alternateNames.isEmpty)
        check(
            "an alternate repeating the display name is dropped",
            Self.app("Image Playground").fields.alternateNames.isEmpty)
        check(
            "real aliases survive", Self.app("Books").fields.alternateNames == ["Apple Books", "iBooks"])

        let sanitize = SearchFields.usableAlternateNames
        check(
            "empty and whitespace-only names are dropped",
            sanitize(["", "   ", "\n"], "X", "X.app").isEmpty)
        check(
            "case-insensitive dedupe keeps the first spelling",
            sanitize(["iBooks", "IBOOKS", "ibooks"], "Books", "Books.app") == ["iBooks"])
        check("names are trimmed", sanitize(["  iCal  "], "Calendar", "Calendar.app") == ["iCal"])
        check(
            "a name matching the file name but not the display name is still dropped",
            sanitize(["Music.app"], "Apple Music", "Music.app").isEmpty)
        check(
            "an ALL_CAPS name without an underscore is kept",
            sanitize(["IINA"], "Media Player", "mpv.app") == ["IINA"])
        check(
            "a multi-word name with an underscore is kept",
            sanitize(["My_App Pro"], "X", "X.app") == ["My_App Pro"])
    }

    // MARK: - Identifier fields

    static func identifierFields() {
        print("\n# identifier fields")

        check("bundle-id vendor component matches", rank("openai").contains("ChatGPT"))
        check("bundle-id app component matches", rank("codex").contains("ChatGPT"))
        check("the trimmed bundle id matches as a prefix", rank("openai.co").contains("ChatGPT"))
        check("a pasted full bundle id matches", rank("com.openai.codex").contains("ChatGPT"))
        check(
            "bundle ids do not subsequence-match",
            !rank("cop").contains("ChatGPT"), "got \(rank("cop"))")
        check(
            "a short query does not drag in every reverse-DNS id",
            !rank("cml").contains("Photos"), "got \(rank("cml"))")
        // These queries still hit display names, so the check is that nothing lands in the identifier band.
        func identifierHits(_ query: String) -> [String] {
            rank(query).filter { score(query, $0)! < 2 * SearchRelevance.bandStride }
        }
        check("'com' matches nothing by bundle id", identifierHits("com").isEmpty, "got \(identifierHits("com"))")
        check("'co' matches nothing by bundle id", identifierHits("co").isEmpty, "got \(identifierHits("co"))")
        check("'com.' matches nothing by bundle id", identifierHits("com.").isEmpty)
        check(
            "a bundle id with no dot still matches",
            SearchRelevance.score(query: "solo", fields: SearchFields(names: ["X"], bundleID: "solo"))
                != nil)
        check("executable name matches literally", rank("electron").contains("Visual Studio Code"))
        check(
            "executable name does not subsequence-match",
            !rank("etn").contains("Visual Studio Code"), "got \(rank("etn"))")
        check(
            "an identifier hit never outranks any name hit",
            above(rank("chrome"), "Google Chrome", "Chess") || !rank("chrome").contains("Chess"))

        let noID = SearchFields(names: ["Solo"])
        check("an entry with no bundle id or executable still matches on its name",
            SearchRelevance.score(query: "solo", fields: noID) != nil)
        check("...and matches nothing else", SearchRelevance.score(query: "com", fields: noID) == nil)
    }

    // MARK: - Edge cases

    static func edgeCases() {
        print("\n# edge cases")

        let fields = app("Safari").fields
        check("empty query scores 0", SearchRelevance.score(query: "", fields: fields) == 0)
        check(
            "empty query never returns nil for any entry",
            apps.allSatisfy { SearchRelevance.score(query: "", fields: $0.fields) != nil })
        check(
            "a query longer than every candidate matches nothing",
            rank(String(repeating: "z", count: 500)).isEmpty)
        check("emoji query does not trap", rank("🙂🙃") == [])
        check(
            "combining marks do not trap",
            SearchRelevance.score(query: "e\u{0301}", fields: fields) == nil
                || SearchRelevance.score(query: "e\u{0301}", fields: fields) != nil)
        check(
            "an RTL query does not trap",
            SearchRelevance.score(query: "\u{202E}safari\u{202C}", fields: fields) != nil)
        check(
            "a format-scalar-only query is treated as empty",
            SearchRelevance.score(query: "\u{200E}", fields: fields) == 0)
        check(
            "an entry with every field empty matches nothing",
            SearchRelevance.score(query: "x", fields: SearchFields(names: [])) == nil)
        check(
            "a snippet keyword ranks at display-name strength",
            SearchRelevance.score(
                query: "sig", fields: SearchFields(names: ["Signature Block", "sig"]))!
                >= 6 * SearchRelevance.bandStride)

        check(
            "ranking is deterministic across repeats",
            (0..<50).allSatisfy { _ in rank("s") == rank("s") })
        check(
            "the learned boost cap cannot cross a FuzzyMatch tier",
            LauncherRankingBoostCap < 10_000)
        check(
            "the learned boost cap cannot cross a band",
            LauncherRankingBoostCap < SearchRelevance.bandStride - FuzzyMatch.maximumScore)
    }

    /// Mirrors LauncherRankingStore.maximumBoost; Tools/ranking-test.swift asserts the real one.
    static let LauncherRankingBoostCap = 4_500

    // MARK: - Randomized property loop

    /// Seeded so a failure reproduces exactly rather than vanishing on the next run.
    struct Random {
        private var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 16
        }
        mutating func int(_ bound: Int) -> Int { bound <= 0 ? 0 : Int(next() % UInt64(bound)) }
        mutating func element<T>(_ xs: [T]) -> T { xs[int(xs.count)] }
    }

    static func propertyLoop() {
        print("\n# randomized property loop")

        let alphabet = Array("abcdefghijklmnopqrstuvwxyz .-_0123456789浏览器사파리🙂\u{200E}\u{0301}")
        let allText = apps.flatMap { app -> [String] in
            [app.name] + app.alternates
                + [app.bundleID, app.executable, app.userAlias].compactMap { $0 }
        }
        var rng = Random(seed: 0x5EED_1234_ABCD_0001)

        var preparedMismatches = 0
        var bandViolations = 0
        var nondeterministic = 0
        var unstableOrder = 0
        var boostCrossedBand = 0
        var matched = 0
        let iterations = 100_000

        for i in 0..<iterations {
            // Three query shapes: a real slice of some field, a scrambled subsequence of one, and junk.
            let query: String
            switch i % 3 {
            case 0:
                let source = Array(rng.element(allText))
                let start = rng.int(max(1, source.count))
                let length = 1 + rng.int(max(1, source.count - start))
                query = String(source[start..<min(source.count, start + length)])
            case 1:
                let source = Array(rng.element(allText))
                query = String(source.enumerated().compactMap { rng.int(3) == 0 ? $0.element : nil })
            default:
                query = String((0..<(1 + rng.int(8))).map { _ in rng.element(alphabet) })
            }

            let prepared = FuzzyMatch.Query(query)
            for app in apps {
                let fields = app.fields
                let score = SearchRelevance.score(query: query, fields: fields)
                if SearchRelevance.score(query: prepared, fields: fields) != score { preparedMismatches += 1 }
                guard let score else { continue }
                matched += 1

                // Every score sits inside exactly one band, and the boost cap cannot lift it out.
                let band = score / SearchRelevance.bandStride
                let offset = score - band * SearchRelevance.bandStride
                if offset < 0 || offset > FuzzyMatch.maximumScore || band > 7 { bandViolations += 1 }
                if (score + LauncherRankingBoostCap) / SearchRelevance.bandStride != band {
                    boostCrossedBand += 1
                }
                if SearchRelevance.score(query: query, fields: fields) != score { nondeterministic += 1 }
            }

            if i % 97 == 0, rank(query) != rank(query) { unstableOrder += 1 }
        }

        check("prepared queries preserve matches and scores", preparedMismatches == 0, "\(preparedMismatches) mismatches")
        check("scores always sit inside their band", bandViolations == 0, "\(bandViolations) violations")
        check(
            "the max learned boost never lifts a score out of its band", boostCrossedBand == 0,
            "\(boostCrossedBand) crossings")
        check("scoring is deterministic", nondeterministic == 0, "\(nondeterministic) mismatches")
        check("rank order is stable", unstableOrder == 0, "\(unstableOrder) unstable")
        check(
            "the loop actually exercised matches", matched > iterations / 10,
            "only \(matched) matches over \(iterations) queries")

        // The band ordering must hold for every pair of fields, not just the sampled corpus.
        var inversions = 0
        var rng2 = Random(seed: 0x5EED_1234_ABCD_0002)
        for _ in 0..<20_000 {
            let text = rng2.element(allText)
            let asName = SearchFields(names: [text])
            let asUserAlias = SearchFields(names: ["\u{FFFF}"], userAlias: text)
            let asAlternate = SearchFields(names: ["\u{FFFF}"], alternateNames: [text])
            let asBundleID = SearchFields(names: ["\u{FFFF}"], bundleID: text)
            let asExecutable = SearchFields(names: ["\u{FFFF}"], executableName: text)
            let source = Array(text)
            let start = rng2.int(max(1, source.count))
            let query = String(source[start..<min(source.count, start + 1 + rng2.int(6))])
            guard !query.isEmpty,
                let name = SearchRelevance.score(query: query, fields: asName)
            else { continue }
            let userAlias = SearchRelevance.score(query: query, fields: asUserAlias)
            let alternate = SearchRelevance.score(query: query, fields: asAlternate)
            let bundleID = SearchRelevance.score(query: query, fields: asBundleID)
            let executable = SearchRelevance.score(query: query, fields: asExecutable)
            // Same text, weaker field: the score must drop, and identifier fields may drop out entirely.
            // The alias is the one field that goes the other way: same text, same query, it must
            // always score above the display name — and it matches whenever the name does.
            if userAlias == nil || userAlias! <= name { inversions += 1 }
            if let alternate, alternate >= name { inversions += 1 }
            if let bundleID, let alternate, bundleID >= alternate { inversions += 1 }
            if let executable, let bundleID, executable >= bundleID { inversions += 1 }
        }
        check("the same text always scores lower in a weaker field", inversions == 0, "\(inversions) inversions")
    }

    // MARK: - Romanized readings (Han, kana, Hangul)

    /// Mirrors an `AppEntry` whose name carries a `SearchReading`, as `AppIndex` builds it once per scan.
    static func readingFields(_ name: String, userAlias: String? = nil) -> SearchFields {
        SearchFields(
            names: [name], userAlias: userAlias,
            nameReadings: SearchReading(name).map { [$0] } ?? [],
            userAliasReading: userAlias.flatMap(SearchReading.init))
    }

    static let cjkApps = [
        "微信", "企业微信", "QQ音乐", "网易云音乐", "腾讯QQ", "高德地图", "淘宝桌面版", "绿色浏览器", "系統設定",
        "长城宽带", "メモ帳", "カカオトーク", "카카오톡", "Weibo", "Weixin Helper", "Wei Xin Notes", "Music",
        "Safari", "Notes",
    ]

    static func cjkRank(_ query: String) -> [String] {
        let prepared = FuzzyMatch.Query(query, romanized: true)
        return cjkApps.compactMap { name -> (String, Int)? in
            SearchRelevance.score(query: prepared, fields: readingFields(name)).map { (name, $0) }
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
        .map(\.0)
    }

    static func cjkScore(_ query: String, _ name: String) -> Int? {
        SearchRelevance.score(query: query, fields: readingFields(name))
    }

    static func romanizedReadings() {
        print("\n# romanized readings")

        func reads(_ name: String, _ spaced: [String], initials: String?) {
            let reading = SearchReading(name)
            check(
                "\(name) reads as \(spaced) / \(initials ?? "no initials")",
                reading?.spaced == spaced && reading?.initials == initials
                    && reading?.compact == spaced.map { $0.replacingOccurrences(of: " ", with: "") },
                "got \(String(describing: reading))")
        }
        reads("微信", ["wei xin"], initials: "wx")
        reads("QQ音乐", ["qq yin yue"], initials: "qqyy")
        reads("网易云音乐", ["wang yi yun yin yue"], initials: "wyyyy")
        reads("腾讯QQ", ["teng xun qq"], initials: "txqq")
        reads("企业微信 Pro", ["qi ye wei xin pro"], initials: "qywxpro")
        // Polyphones are read by word, not character: ICU alone says `zhang cheng` and `yin le`.
        reads("长城", ["chang cheng"], initials: "cc")
        reads("音樂", ["yin yue"], initials: "yy")
        reads("系統設定", ["xi tong she ding"], initials: "xtsd")
        reads("方案", ["fang an"], initials: "fa")
        reads("绿色", ["lv se", "lu se"], initials: "ls")
        reads("360安全卫士", ["360 an quan wei shi"], initials: "360aqws")
        // Kanji in a kana title take their Japanese reading; kana and Hangul mint no initials.
        reads("メモ帳", ["memo chou"], initials: nil)
        reads("카카오톡", ["kakaotog"], initials: nil)
        reads("네이버 지도", ["neibeo jido"], initials: nil)

        for latin in ["Safari", "Café Noir", "Adobe — Creative Cloud", "Ελληνικά", "Телеграм", "🙂", "", "\u{200E}"] {
            check("\(latin.debugDescription) has no reading", SearchReading(latin) == nil)
        }
        var cache = SearchReading.Cache()
        check("the cache reads a name", cache.reading(for: "微信") == SearchReading("微信"))
        check("the cache remembers a Latin name has no reading", cache.reading(for: "Safari") == nil)
        let carried = SearchReading.Cache(reusing: cache)
        var next = carried
        check("a carried cache returns the same reading", next.reading(for: "微信") == SearchReading("微信"))

        check("a mixed query is read", SearchReading.isMixedScript("wei信"))
        check("a pure Han query is not read at query time", !SearchReading.isMixedScript("微信"))
        check("a Latin query is not read at query time", !SearchReading.isMixedScript("weixin"))
    }

    static func romanizedRanking() {
        print("\n# romanized ranking")

        for query in ["weixin", "wei xin", "wx", "WX", "Weixin", "wei", "weix", "xin", "微信", "wei信"] {
            check("'\(query)' finds 微信", cjkRank(query).contains("微信"), "got \(cjkRank(query))")
        }
        check("'weixin' ranks 微信 first", cjkRank("weixin").first == "微信", "got \(cjkRank("weixin"))")
        check("'wx' ranks 微信 first", cjkRank("wx").first == "微信", "got \(cjkRank("wx"))")
        check("'wei信' ranks 微信 first", cjkRank("wei信").first == "微信", "got \(cjkRank("wei信"))")
        check("'qywx' finds 企业微信", cjkRank("qywx").first == "企业微信", "got \(cjkRank("qywx"))")

        check("'qqyy' finds QQ音乐", cjkRank("qqyy").first == "QQ音乐", "got \(cjkRank("qqyy"))")
        check("'qq yinyue' finds QQ音乐", cjkRank("qq yinyue").first == "QQ音乐", "got \(cjkRank("qq yinyue"))")
        check("'yinyue' finds both music apps", Set(cjkRank("yinyue")).isSuperset(of: ["QQ音乐", "网易云音乐"]))
        check("'wyyyy' finds 网易云音乐", cjkRank("wyyyy").first == "网易云音乐", "got \(cjkRank("wyyyy"))")
        check("'wangyiyun' finds 网易云音乐", cjkRank("wangyiyun").first == "网易云音乐")
        check("'wang yiyun' finds 网易云音乐", cjkRank("wang yiyun").first == "网易云音乐")
        check("'qq' ranks both QQ apps", Set(cjkRank("qq").prefix(2)) == ["QQ音乐", "腾讯QQ"], "got \(cjkRank("qq"))")
        check("'tengxun' finds 腾讯QQ", cjkRank("tengxun").first == "腾讯QQ")
        check("'gaode' finds 高德地图", cjkRank("gaode").first == "高德地图")
        check("'gddt' finds 高德地图", cjkRank("gddt").first == "高德地图")
        check("'changcheng' finds 长城宽带", cjkRank("changcheng").first == "长城宽带")
        check("'xitong' finds traditional 系統設定", cjkRank("xitong").first == "系統設定")
        check("'lvse' finds 绿色浏览器", cjkRank("lvse").first == "绿色浏览器")
        check("'luse' finds 绿色浏览器", cjkRank("luse").first == "绿色浏览器")
        check("'lsllq' finds 绿色浏览器", cjkRank("lsllq").first == "绿色浏览器")
        check("'memo' finds メモ帳", cjkRank("memo").first == "メモ帳", "got \(cjkRank("memo"))")
        check("'kakao' finds both Kakao apps", Set(cjkRank("kakao").prefix(2)) == ["カカオトーク", "카카오톡"])

        // Negative cases: a reading is literal-only, and initials anchor at the start.
        check("'wxn' matches no reading", !cjkRank("wxn").contains("微信"), "got \(cjkRank("wxn"))")
        check("'yy' does not reach 网易云音乐 through its initials' middle", !cjkRank("yy").contains("网易云音乐"))
        check("'zzz' matches nothing", cjkRank("zzz").isEmpty)
        check("'safari' never reaches a Han name", cjkRank("safari") == ["Safari"], "got \(cjkRank("safari"))")
        check("'notes' finds only Notes-named apps", !cjkRank("notes").contains { $0.unicodeScalars.contains { !$0.isASCII } })
        check("a pure Han query never reads a homophone", cjkScore("威信", "微信") == nil)
        check("a romanized query without a reading field matches nothing new", SearchRelevance.score(query: "weixin", fields: SearchFields(names: ["微信"])) == nil)

        // A direct hit outranks a reading hit of the same strength.
        check("'wei' ranks Weibo above 微信", above(cjkRank("wei"), "Weibo", "微信"), "got \(cjkRank("wei"))")
        check("'wei' ranks Wei Xin Notes above 微信", above(cjkRank("wei"), "Wei Xin Notes", "微信"), "got \(cjkRank("wei"))")
        check("'wei xin' ranks Wei Xin Notes (prefix) above 微信 (exact reading)",
            cjkScore("wei xin", "微信")! < SearchRelevance.bandStride * 7
                && FuzzyMatch.match(FuzzyMatch.Query("wei xin"), reading: SearchReading("微信")!)!.tier == .exact)
        check("an exact reading still outranks a direct prefix", above(cjkRank("weixin"), "微信", "Weixin Helper"), "got \(cjkRank("weixin"))")
        check("微信 typed exactly scores the direct maximum",
            cjkScore("微信", "微信") == 6 * SearchRelevance.bandStride + FuzzyMatch.maximumScore)
        check("an exact reading scores the penalty below the direct maximum",
            cjkScore("weixin", "微信") == 6 * SearchRelevance.bandStride + FuzzyMatch.maximumScore - FuzzyMatch.readingPenalty)
        check("a reading hit stays in the name's literal band",
            cjkScore("xin", "微信")! / SearchRelevance.bandStride == 6)
        check("the reading penalty cannot cross a tier with the learned boost",
            FuzzyMatch.readingPenalty + LauncherRankingBoostCap < 10_000)
        check("music finds Music, not 音乐 apps", cjkRank("music") == ["Music"], "got \(cjkRank("music"))")

        let aliased = readingFields("Ghostty", userAlias: "终端")
        check("a Han alias is read too", SearchRelevance.score(query: "zhongduan", fields: aliased)! >= 7 * SearchRelevance.bandStride)
        check("a reading of the alias outranks a direct name hit",
            SearchRelevance.score(query: "zd", fields: aliased)! > SearchRelevance.score(query: "zd", fields: readingFields("ZDoom"))!)

        // Every reading score sits inside its band, and the corpus stays deterministic.
        var violations = 0
        for name in cjkApps {
            for query in ["w", "wx", "weixin", "q", "qq", "yin", "y", "x", "memo", "k", "微", "wei信", "lu", "lv"] {
                guard let score = cjkScore(query, name) else { continue }
                let offset = score % SearchRelevance.bandStride
                if offset < 0 || offset > FuzzyMatch.maximumScore
                    || (score + LauncherRankingBoostCap) / SearchRelevance.bandStride != score / SearchRelevance.bandStride
                {
                    violations += 1
                }
            }
        }
        check("reading scores always sit inside their band", violations == 0, "\(violations) violations")
    }

    /// Readings are built once per entry; a keystroke only compares strings, so a Han-heavy index must rank as fast as a Latin one.
    static func readingBenchmark() {
        print("\n# reading benchmark")

        let syllables = Array("微信网易云音乐腾讯高德地图淘宝桌面版绿色浏览器系统设置长城宽带支付宝钉钉飞书百度网盘")
        let hanNames = (0..<3_000).map { index in
            String((0..<(2 + index % 4)).map { syllables[(index * 7 + $0 * 3) % syllables.count] }) + "\(index)"
        }
        let latinNames = (0..<3_000).map { "Application Number \($0)" }

        let clock = ContinuousClock()
        var hanFields: [SearchFields] = []
        let build = clock.measure { hanFields = hanNames.map { readingFields($0) } }
        let latinFields = latinNames.map { readingFields($0) }
        let queries = ["w", "wx", "weixin", "wang yi", "app", "number 12", "zz", "wei信", "微信"]

        func rankAll(_ fields: [SearchFields]) -> Duration {
            clock.measure {
                for query in queries {
                    let prepared = FuzzyMatch.Query(query, romanized: true)
                    var hits = 0
                    for field in fields where SearchRelevance.score(query: prepared, fields: field) != nil { hits += 1 }
                    precondition(hits >= 0)
                }
            }
        }
        _ = rankAll(hanFields)
        let han = rankAll(hanFields) / queries.count
        let latin = rankAll(latinFields) / queries.count
        print("      build 3000 Han readings: \(build)  (\(build / 3_000) each)")
        print("      rank 3000 Han names per keystroke: \(han)")
        print("      rank 3000 Latin names per keystroke: \(latin)")
        check("3000 readings build in under 3 s", build < .seconds(3), "\(build)")
        check("a keystroke over Han names costs at most 4x one over Latin names", han < latin * 4, "\(han) vs \(latin)")
    }
}
