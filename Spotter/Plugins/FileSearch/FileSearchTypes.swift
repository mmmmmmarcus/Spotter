import Darwin
import Foundation

/// One indexed file or folder. Foundation-only and pure, like the rest of this file, so `Tools/file-search-test.swift` compiles the real policy, query and ranking standalone.
struct FileSearchResult: Identifiable, Equatable, Sendable {
    let id: String
    let url: URL
    let name: String
    /// Tilde-abbreviated parent directory, which is what the row draws as its subtitle.
    let parentPath: String
    let isDirectory: Bool

    /// `url` is taken as given: index paths are already real, and standardizing one costs a stat.
    init(url: URL, isDirectory: Bool, homeDirectory: URL) {
        id = url.path
        self.url = url
        name = url.lastPathComponent
        parentPath = FileSearchScope.abbreviate(
            url.deletingLastPathComponent().path, homeDirectory: homeDirectory)
        self.isDirectory = isDirectory
    }
}

enum FileSearchScope {
    static func abbreviate(_ path: String, homeDirectory: URL) -> String {
        let home = homeDirectory.path
        if path == home { return "~" }
        guard path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }

    static func contains(_ root: String, _ path: String) -> Bool {
        path == root || path.hasPrefix(root == "/" ? "/" : root + "/")
    }
}

/// What the index crawls and what it never enters. The roots are home and the two cloud locations under `~/Library`; `~/Library` itself, hidden names, apps and build output are structural exclusions, which is what keeps the index from becoming a crawl of everything the user owns.
struct FileSearchPolicy: Sendable, Equatable {
    enum Admission: Equatable {
        case skip
        case file
        case folder
    }

    /// Bumped whenever the rules below change, so an index built under the old ones is rebuilt.
    static let rulesVersion = 1
    /// Build output and vendored code: never what a person is looking for, and most of a developer home's entries.
    static let ignoredNames = ["node_modules", "DerivedData", "build", "dist", "target", "Pods"]
    /// A package is one result and never a folder to search inside, so it is indexed as a file.
    static let packageExtensions: Set<String> = [
        "appex", "bundle", "framework", "kext", "plugin", "xpc", "prefpane", "qlgenerator",
        "mdimporter", "saver", "photoslibrary", "musiclibrary", "imovielibrary", "fcpbundle",
        "logicx", "band", "rtfd", "pages", "numbers", "key", "xcodeproj", "xcworkspace",
        "playground", "xcarchive", "scptd", "workflow", "sparsebundle", "pkg", "mpkg",
    ]
    /// The two named exceptions to "`~/Library` is not a scope": user documents that only happen to live there.
    static let cloudScopes = ["Library/CloudStorage", "Library/Mobile Documents/com~apple~CloudDocs"]
    /// FSEvents takes at most eight exclusions; these are the parts of `~/Library` that churn all day.
    static let quietLibraryFolders = [
        "Library/Caches", "Library/Containers", "Library/Group Containers",
        "Library/Application Support", "Library/Logs", "Library/Developer", "Library/Metadata",
        "Library/Daemon Containers",
    ]

    let homeDirectory: URL
    /// The real home path: FSEvents and the crawl both report real paths.
    let homePath: String
    let roots: [String]
    /// Stable across processes, unlike `Hasher`, so a stored index can be matched to the rules that built it.
    let fingerprint: UInt64
    private let ignored: [ContiguousArray<CChar>]

    init(homeDirectory: URL) {
        let homePath = Self.realPath(homeDirectory.path)
        self.homePath = homePath
        self.homeDirectory = URL(filePath: homePath, directoryHint: .isDirectory)
        roots = [homePath] + Self.cloudScopes.map { homePath + "/" + $0 }
        ignored = Self.ignoredNames.map(\.utf8CString)
        let rules =
            ["\(Self.rulesVersion)"] + roots + ["\0"] + Self.ignoredNames
            + Self.packageExtensions.sorted()
        fingerprint = Self.fnv1a(rules.joined(separator: "\n"))
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.fingerprint == rhs.fingerprint }

    var exclusionPaths: [String] { Self.quietLibraryFolders.map { homePath + "/" + $0 } }

    /// The roots that exist right now, resolved: a missing cloud location is simply not crawled.
    func existingRoots() -> [String] {
        var seen = Set<String>()
        return roots.compactMap { root in
            guard let resolved = realpath(root, nil) else { return nil }
            defer { free(resolved) }
            let path = String(cString: resolved)
            return seen.insert(path).inserted ? path : nil
        }
    }

    /// The one place a listed name is judged, so a rebuild, a live diff and the walk of a new folder always agree.
    func admit(
        name: UnsafePointer<CChar>, length: Int, isDirectory: Bool, isHidden: Bool, folder: String
    ) -> Admission {
        guard length > 0, name.pointee != 0x2E, !isHidden else { return .skip }
        for literal in ignored where literal.count - 1 == length {
            if literal.withUnsafeBufferPointer({ strcasecmp($0.baseAddress!, name) }) == 0 {
                return .skip
            }
        }
        guard isDirectory else { return .file }
        if folder == homePath, strcasecmp(name, "Library") == 0 { return .skip }
        let bytes = UnsafeRawBufferPointer(start: name, count: length)
        guard let dot = bytes.lastIndex(of: 0x2E), dot > 0, length - dot - 1 <= 16 else {
            return .folder
        }
        let pathExtension = String(decoding: bytes[(dot + 1)...], as: UTF8.self).lowercased()
        // Apps belong to the launcher, which already indexes them properly.
        if pathExtension == "app" { return .skip }
        return Self.packageExtensions.contains(pathExtension) ? .file : .folder
    }

    static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func fnv1a(_ text: String) -> UInt64 {
        text.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }
}

enum FileSearchQuery {
    static let resultLimit = 200
    static let nonASCIIBit: UInt64 = 1 << 40

    struct Prepared: Sendable {
        let terms: [[UInt8]]
        let whole: [UInt8]
        let mask: UInt64
        let termMasks: [UInt64]

        /// Each term owns one bit of a `UInt8`, so folders can stand in for at most eight.
        var reachesFolders: Bool { (2...8).contains(terms.count) }

        var everyTerm: UInt8 { UInt8(truncatingIfNeeded: (1 << terms.count) - 1) }
    }

    struct TermHits: Sendable {
        var held: UInt8 = 0
        var startingWords: UInt8 = 0
    }

    /// No name holds a `/`, so a typed path searches its components through folders instead.
    static func terms(in query: String) -> [String] {
        guard query != "~" else { return [] }
        let relative = query.hasPrefix("~/") ? query.dropFirst(2) : query[...]
        return relative.split { $0.isWhitespace || $0 == "/" }.map(String.init)
    }

    static func prepare(_ query: String) -> Prepared? {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let terms = terms(in: query).map { Array(fold($0).utf8) }
        guard !terms.isEmpty else { return nil }
        let whole = Array(terms.joined(separator: [0x20]))
        // From the terms, not `whole`: its spaces are no letter a name has to contain.
        return Prepared(
            terms: terms, whole: whole, mask: mask(of: terms.joined()),
            termMasks: terms.map { mask(of: $0) })
    }

    static func fold(_ text: String) -> String {
        guard text.utf8.contains(where: { $0 >= 0x80 }) else { return text.lowercased() }
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// A name's mask covers its folded spelling too, so `resume` still passes for `Résumé`.
    static func nameMask(_ name: UnsafeBufferPointer<UInt8>) -> UInt64 {
        let raw = mask(of: name)
        guard raw & nonASCIIBit != 0 else { return raw }
        return raw | mask(of: fold(String(decoding: name, as: UTF8.self)).utf8)
    }

    static func mask<Bytes: Sequence<UInt8>>(of bytes: Bytes) -> UInt64 {
        var mask: UInt64 = 0
        for byte in bytes { mask |= bit(byte) }
        return mask
    }

    @inline(__always)
    private static func bit(_ byte: UInt8) -> UInt64 {
        switch byte {
        case 0x61...0x7A: return 1 << UInt64(byte - 0x61)
        case 0x41...0x5A: return 1 << UInt64(byte - 0x41)
        case 0x30...0x39: return 1 << UInt64(26 + byte - 0x30)
        case 0x2E: return 1 << 36
        case 0x5F: return 1 << 37
        case 0x2D: return 1 << 38
        case 0x20: return 1 << 39
        case 0x80...: return nonASCIIBit
        default: return 0
        }
    }

    /// Exact name +4000, name starts with the first term +2000, first term at a word or camel-case boundary +1000, terms typed in order +1500, first term ending a word +500, minus 4 per name byte.
    static func score(_ query: Prepared, name: UnsafeBufferPointer<UInt8>, mask: UInt64) -> Int? {
        withFolded(name, mask: mask) { name in
            var first = 0
            for (index, term) in query.terms.enumerated() {
                guard let at = find(term, in: name) else { return nil }
                if index == 0 { first = at }
            }
            let wholeAt = query.terms.count == 1 ? first : find(query.whole, in: name)
            var score = -4 * name.count + leadScore(query.terms[0], at: first, in: name)
            if wholeAt == 0, name.count == query.whole.count {
                score += 4_000
            } else if query.terms.count > 1, wholeAt != nil {
                score += 1_500
            }
            return score
        }
    }

    /// A through-folders hit is scored on the first term its own name holds.
    static func score(
        _ query: Prepared, name: UnsafeBufferPointer<UInt8>, mask: UInt64, holding held: UInt8
    ) -> Int? {
        withFolded(name, mask: mask) { name in
            let lead = query.terms[held.trailingZeroBitCount]
            guard let first = find(lead, in: name) else { return nil }
            var score = -4 * name.count + leadScore(lead, at: first, in: name)
            if first == 0, name.count == lead.count { score += 4_000 }
            return score
        }
    }

    static func hits(_ query: Prepared, name: UnsafeBufferPointer<UInt8>, mask: UInt64) -> TermHits {
        var candidates: UInt8 = 0
        for index in query.termMasks.indices
        where mask & query.termMasks[index] == query.termMasks[index] {
            candidates |= 1 << index
        }
        guard candidates != 0 else { return TermHits() }
        return withFolded(name, mask: mask) { name in
            var hits = TermHits()
            var remaining = candidates
            while remaining != 0 {
                let index = remaining.trailingZeroBitCount
                remaining &= remaining - 1
                let term = query.terms[index]
                guard let first = find(term, in: name) else { continue }
                hits.held |= 1 << index
                if startsWord(term, in: name, from: first) { hits.startingWords |= 1 << index }
            }
            return hits
        }
    }

    private static func withFolded<T>(
        _ name: UnsafeBufferPointer<UInt8>, mask: UInt64, _ body: (UnsafeBufferPointer<UInt8>) -> T
    ) -> T {
        guard mask & nonASCIIBit != 0 else { return body(name) }
        let folded = Array(fold(String(decoding: name, as: UTF8.self)).utf8)
        return folded.withUnsafeBufferPointer(body)
    }

    private static func leadScore(
        _ lead: [UInt8], at first: Int, in name: UnsafeBufferPointer<UInt8>
    ) -> Int {
        var score = first == 0 ? 2_000 : isBoundary(name, at: first) ? 1_000 : 0
        // `report` should find `report.pdf` ahead of `reporting.pdf`.
        let end = first + lead.count
        if end == name.count || !isAlphanumeric(name[end]) { score += 500 }
        return score
    }

    private static func startsWord(
        _ term: [UInt8], in name: UnsafeBufferPointer<UInt8>, from first: Int
    ) -> Bool {
        var at = first
        while at > 0, !isBoundary(name, at: at) {
            guard let next = find(term, in: UnsafeBufferPointer(rebasing: name[(at + 1)...])) else {
                return false
            }
            at += 1 + next
        }
        return true
    }

    static func find(_ needle: [UInt8], in haystack: UnsafeBufferPointer<UInt8>) -> Int? {
        let count = needle.count
        guard count > 0, count <= haystack.count else { return count == 0 ? 0 : nil }
        return needle.withUnsafeBufferPointer { needle in
            let head = needle[0]
            var start = 0
            while start <= haystack.count - count {
                if lower(haystack[start]) == head {
                    var offset = 1
                    while offset < count, lower(haystack[start + offset]) == needle[offset] {
                        offset += 1
                    }
                    if offset == count { return start }
                }
                start += 1
            }
            return nil
        }
    }

    @inline(__always)
    private static func lower(_ byte: UInt8) -> UInt8 {
        byte &- 0x41 < 26 ? byte | 0x20 : byte
    }

    @inline(__always)
    private static func isAlphanumeric(_ byte: UInt8) -> Bool {
        byte &- 0x61 < 26 || byte &- 0x41 < 26 || byte &- 0x30 < 10 || byte >= 0x80
    }

    private static func isBoundary(_ name: UnsafeBufferPointer<UInt8>, at index: Int) -> Bool {
        let previous = name[index - 1]
        guard isAlphanumeric(previous) else { return true }
        return previous &- 0x61 < 26 && name[index] &- 0x41 < 26
    }
}
