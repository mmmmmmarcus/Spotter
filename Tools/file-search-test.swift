// Standalone test for File Search's filename index. Compiles the real policy, crawler, snapshot and
// index sources — no copies to keep in sync:
//
//   swiftc -swift-version 6 Spotter/Plugins/FileSearch/FileSearchTypes.swift \
//       Spotter/Plugins/FileSearch/FileIndexCrawler.swift \
//       Spotter/Plugins/FileSearch/FileIndexSnapshot.swift \
//       Spotter/Plugins/FileSearch/FileIndex.swift Tools/file-search-test.swift \
//       -o /tmp/file-search-test && /tmp/file-search-test
//
// The crawl, snapshot round trip and live updates run against real temporary directories.

import Darwin
import Foundation

@main
@MainActor
struct FileSearchTests {
    static var failures = 0
    static var passes = 0

    static func main() {
        admission()
        policyShape()
        queryParsing()
        scoring()
        mappedBuffer()
        withTree { home in
            crawlAndSnapshot(home)
            ranking(home)
            throughFolders(home)
            liveUpdates(home)
            recursiveRescan(home)
        }
        damagedSnapshots()
        cancellationAndUnavailableRoots()

        print("\(passes)/\(passes + failures) passed")
        if failures > 0 { exit(1) }
    }

    // MARK: - Pure policy

    static func admission() {
        let policy = FileSearchPolicy(homeDirectory: URL(filePath: "/Users/tester"))
        let home = policy.homePath
        func admit(
            _ name: String, directory: Bool = false, hidden: Bool = false, in folder: String? = nil
        ) -> FileSearchPolicy.Admission {
            name.withCString { pointer in
                policy.admit(
                    name: pointer, length: name.utf8.count, isDirectory: directory, isHidden: hidden,
                    folder: folder ?? home + "/Documents")
            }
        }
        expect(admit(".ssh", directory: true) == .skip, "a dot name is never indexed")
        expect(admit(".DS_Store") == .skip, "nor a dot file")
        expect(admit("Secret", directory: true, hidden: true) == .skip, "nor a UF_HIDDEN entry")
        for name in ["node_modules", "DerivedData", "build", "dist", "target", "Pods", "BUILD"] {
            expect(admit(name, directory: true) == .skip, "an ignored folder is skipped: \(name)")
        }
        expect(admit("rebuild", directory: true) == .folder, "only a whole ignored name counts")
        expect(admit("Library", directory: true, in: home) == .skip, "~/Library is never entered")
        expect(
            admit("Library", directory: true, in: home + "/Documents") == .folder,
            "a Library folder elsewhere is ordinary")
        expect(admit("Xcode.app", directory: true) == .skip, "apps belong to the launcher")
        expect(admit("Notes.rtfd", directory: true) == .file, "a package is one result, never entered")
        expect(admit("App.XCODEPROJ", directory: true) == .file, "package extensions ignore case")
        expect(admit("v1.2", directory: true) == .folder, "a dotted folder name is still a folder")
        expect(admit("report.pdf") == .file, "an ordinary file is admitted")
        expect(admit("") == .skip, "an empty name is skipped")
    }

    static func policyShape() {
        let policy = FileSearchPolicy(homeDirectory: URL(filePath: "/Users/tester"))
        expect(
            policy.roots == [
                "/Users/tester", "/Users/tester/Library/CloudStorage",
                "/Users/tester/Library/Mobile Documents/com~apple~CloudDocs",
            ], "home first, then the two named cloud locations, got \(policy.roots)")
        expect(
            policy.fingerprint == FileSearchPolicy(homeDirectory: URL(filePath: "/Users/tester")).fingerprint,
            "the fingerprint is stable across instances")
        expect(
            policy.fingerprint != FileSearchPolicy(homeDirectory: URL(filePath: "/Users/other")).fingerprint,
            "a different home is a different index")
        expect(policy.exclusionPaths.count <= 8, "FSEvents takes at most eight exclusions")
        expect(
            policy.exclusionPaths.allSatisfy { $0.hasPrefix("/Users/tester/Library/") },
            "exclusions stay inside ~/Library")
        let result = FileSearchResult(
            url: URL(filePath: "/Users/tester/Documents/report.pdf"), isDirectory: false,
            homeDirectory: policy.homeDirectory)
        expect(result.parentPath == "~/Documents", "the parent is tilde-abbreviated")
        expect(
            FileSearchResult(
                url: URL(filePath: "/Users/tester2/a.txt"), isDirectory: false,
                homeDirectory: policy.homeDirectory
            ).parentPath == "/Users/tester2", "a sibling home is not abbreviated")
    }

    static func queryParsing() {
        expect(FileSearchQuery.prepare("") == nil, "an empty query prepares nothing")
        expect(FileSearchQuery.prepare("   ") == nil, "whitespace alone prepares nothing")
        expect(FileSearchQuery.prepare("~") == nil, "a bare tilde prepares nothing")
        expect(FileSearchQuery.terms(in: " a  b ") == ["a", "b"], "terms collapse whitespace")
        expect(
            FileSearchQuery.terms(in: "~/dev/spotter") == ["dev", "spotter"],
            "a typed path splits into its components")
        let folded = FileSearchQuery.prepare("Résumé")
        expect(folded?.terms == [Array("resume".utf8)], "terms are folded")
        expect(FileSearchQuery.prepare("a b c d e f g h i")?.reachesFolders == false, "nine terms stay on names")
        expect(FileSearchQuery.prepare("a b")?.reachesFolders == true, "two terms reach folders")
    }

    static func scoring() {
        func score(_ query: String, _ name: String) -> Int? {
            guard let prepared = FileSearchQuery.prepare(query) else { return nil }
            var name = name
            return name.withUTF8 { bytes in
                FileSearchQuery.score(prepared, name: bytes, mask: FileSearchQuery.nameMask(bytes))
            }
        }
        expect(score("report", "summary.pdf") == nil, "a missing term rejects the name")
        expect(score("report final", "Q4 report") == nil, "every term must appear")
        expect(score("resume", "Résumé.pdf") != nil, "matching is diacritic-insensitive")
        expect(score("REPORT", "report.pdf") != nil, "and case-insensitive")
        let ordered = ["report", "report.pdf", "reporting.pdf", "q4-report.pdf", "q4report.pdf"]
            .map { score("report", $0) ?? .min }
        expect(ordered == ordered.sorted(by: >), "exact > prefix+word > prefix > boundary > inside, got \(ordered)")
        expect(
            (score("myReport", "MyReport.swift") ?? 0) > (score("report", "myreport.swift") ?? 0),
            "a camel-case boundary counts as a word start")
        expect(
            (score("report 2024", "report 2024.pdf") ?? 0) > (score("report 2024", "2024 report.pdf") ?? 0),
            "terms typed in order rank higher")
    }

    static func mappedBuffer() {
        let buffer = MappedBuffer<UInt32>()
        for value in 0..<100_000 { buffer.append(UInt32(value)) }
        expect(buffer.count == 100_000 && buffer[99_999] == 99_999, "a mapped buffer grows across remaps")
        buffer.truncate(to: 10)
        expect(buffer.count == 10 && buffer.buffer.last == 9, "and truncates")
    }

    // MARK: - Real directories

    static func withTree(_ body: (URL) -> Void) {
        let home = URL(filePath: NSTemporaryDirectory()).appending(path: "file-search-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let files = [
            "todo.txt", "Documents/report.pdf", "Documents/quarterly-report-draft.pdf",
            "Documents/Résumé.pdf", "Documents/Taxes/2024/receipt.pdf", "dev/spotter/README.md",
            "dev/spotter/Sources/App/main.swift", "dev/site/node_modules/react/index.js",
            "dev/site/build/output.txt", "dev/.git/config", ".ssh/config",
            "Applications/Thing.app/Contents/Info.plist", "Documents/Notes.rtfd/TXT.rtf",
            "Library/Preferences/com.example.plist",
            "Library/CloudStorage/Dropbox/shared-report.pdf",
            "Library/Mobile Documents/com~apple~CloudDocs/icloud-notes.txt",
        ]
        for file in files { write(home.appending(path: file)) }
        try? FileManager.default.createDirectory(
            at: home.appending(path: "Pictures/Empty"), withIntermediateDirectories: true)
        body(home)
    }

    static func build(_ home: URL) -> (FileSearchPolicy, URL, FileIndexSnapshot?) {
        let policy = FileSearchPolicy(homeDirectory: home)
        let output = home.appending(path: "Library/Application Support/index/\(FileIndexSnapshot.fileName)")
        let outcome = FileIndexCrawler.build(policy: policy, eventID: 42, to: output, workers: 4)
        expect(outcome == .built, "the crawl builds, got \(outcome)")
        return (policy, output, FileIndexSnapshot(contentsOf: output))
    }

    static func crawlAndSnapshot(_ home: URL) {
        let (policy, output, loaded) = build(home)
        guard let snapshot = loaded else { return expect(false, "the snapshot maps back") }
        expect(snapshot.eventID == 42, "the event id round-trips")
        expect(snapshot.fingerprint == policy.fingerprint, "the fingerprint round-trips")
        expect(abs(snapshot.builtAt.timeIntervalSinceNow) < 60, "builtAt is now")
        expect(snapshot.roots == policy.existingRoots(), "the roots are the real paths that exist")
        let siblings = (try? FileManager.default.contentsOfDirectory(atPath: output.deletingLastPathComponent().path)) ?? []
        expect(siblings == [FileIndexSnapshot.fileName], "no partial file remains, got \(siblings)")

        let index = FileIndex()
        index.replace(with: snapshot, policy: policy)
        let paths = Set(allPaths(snapshot).map { $0.replacingOccurrences(of: policy.homePath, with: "~") })
        for kept in [
            "~/todo.txt", "~/Documents", "~/Documents/report.pdf", "~/Documents/Résumé.pdf",
            "~/Documents/Taxes/2024/receipt.pdf", "~/dev/spotter/Sources/App/main.swift",
            "~/Documents/Notes.rtfd", "~/Pictures/Empty", "~/Library/CloudStorage/Dropbox/shared-report.pdf",
            "~/Library/Mobile Documents/com~apple~CloudDocs/icloud-notes.txt", "~/Applications",
        ] {
            expect(paths.contains(kept), "indexed: \(kept)")
        }
        for excluded in [
            "~/.ssh", "~/.ssh/config", "~/dev/.git/config", "~/dev/site/node_modules",
            "~/dev/site/node_modules/react/index.js", "~/dev/site/build/output.txt",
            "~/Applications/Thing.app", "~/Applications/Thing.app/Contents/Info.plist",
            "~/Documents/Notes.rtfd/TXT.rtf", "~/Library", "~/Library/Preferences/com.example.plist",
            "~/Library/Application Support/index/index.bin",
        ] {
            expect(!paths.contains(excluded), "never indexed: \(excluded)")
        }
        expect(index.itemCount == paths.count, "the item count excludes the roots, got \(index.itemCount) vs \(paths.count)")

        let rtfd = snapshot.lookup(policy.homePath + "/Documents/Notes.rtfd")
        expect(rtfd.map { !snapshot.isDirectory($0) } == true, "a package is stored as a file")
        let cloud = snapshot.lookup(policy.homePath + "/Library/CloudStorage/Dropbox")
        expect(cloud.map(snapshot.isDirectory) == true, "a lookup falls through home to a nested cloud root")
        expect(snapshot.lookup(policy.homePath + "/Library/Preferences") == nil, "an excluded path has no entry")
        if let taxes = snapshot.lookup(policy.homePath + "/Documents/Taxes") {
            expect(snapshot.subtree(of: taxes).count == 2, "a folder's subtree is one contiguous range")
        } else {
            expect(false, "nested folders resolve")
        }
    }

    static func ranking(_ home: URL) {
        let (policy, _, snapshot) = build(home)
        let index = FileIndex()
        index.replace(with: snapshot, policy: policy)
        let names = search(index, "report").map(\.name)
        expect(
            names.first == "report.pdf",
            "the exact name leads, got \(names)")
        expect(
            Set(names) == ["report.pdf", "quarterly-report-draft.pdf", "shared-report.pdf"],
            "every name holding the term, in home and the cloud roots, got \(names)")
        expect(search(index, "resume").map(\.name) == ["Résumé.pdf"], "a folded query finds an accented name")
        expect(search(index, "index.js").isEmpty, "build output stays out of results")
        expect(search(index, "documents").first?.isDirectory == true, "a folder is a result")
        expect(search(index, "documents").first?.parentPath == "~", "a home folder's parent is ~")
        let once = search(index, "pdf").map(\.id)
        expect(search(index, "pdf").map(\.id) == once, "ranking is stable")
    }

    static func throughFolders(_ home: URL) {
        let (policy, _, snapshot) = build(home)
        let index = FileIndex()
        index.replace(with: snapshot, policy: policy)
        let hits = search(index, "spotter main").map(\.name)
        expect(hits == ["main.swift"], "a folder word plus a name word finds the file, got \(hits)")
        expect(
            search(index, "taxes receipt").map(\.name) == ["receipt.pdf"],
            "terms reach through several folders")
        expect(search(index, "~/dev/spotter/readme").map(\.name) == ["README.md"], "a typed path matches through folders")
        expect(search(index, "dropbox shared").map(\.name) == ["shared-report.pdf"], "folders inside a cloud root count")
        expect(search(index, "spotter nothing").isEmpty, "a term no name holds finds nothing")
    }

    static func liveUpdates(_ home: URL) {
        let (policy, _, snapshot) = build(home)
        let index = FileIndex()
        index.replace(with: snapshot, policy: policy)
        let documents = policy.homePath + "/Documents"
        let before = index.itemCount

        write(home.appending(path: "Documents/invoice.pdf"))
        index.apply(folder: documents)
        expect(search(index, "invoice").map(\.name) == ["invoice.pdf"], "a new file appears after its folder's event")
        expect(index.itemCount == before + 1, "and is counted")
        index.apply(folder: documents)
        expect(index.itemCount == before + 1, "a replayed event changes nothing twice")

        write(home.appending(path: "Documents/Projects/Alpha/plan.md"))
        index.apply(folder: documents)
        expect(search(index, "plan").map(\.name) == ["plan.md"], "a new folder is walked whole")
        expect(search(index, "alpha plan").map(\.name) == ["plan.md"], "overlay entries match through folders")

        remove(home.appending(path: "Documents/report.pdf"))
        index.apply(folder: documents)
        expect(!search(index, "report").map(\.name).contains("report.pdf"), "a removed file disappears")

        remove(home.appending(path: "Documents/Taxes"))
        index.apply(folder: documents)
        expect(search(index, "receipt").isEmpty, "a removed folder takes its subtree")

        remove(home.appending(path: "Documents/Projects"))
        index.apply(folder: documents)
        expect(search(index, "plan").isEmpty, "a removed overlay folder takes its overlay children")

        remove(home.appending(path: "todo.txt"))
        try? FileManager.default.createDirectory(
            at: home.appending(path: "todo.txt"), withIntermediateDirectories: true)
        index.apply(folder: policy.homePath)
        expect(search(index, "todo").first?.isDirectory == true, "a file replaced by a folder changes type")

        write(home.appending(path: "Documents/node_modules/lib.js"))
        write(home.appending(path: "Documents/.hidden-note.txt"))
        index.apply(folder: documents)
        expect(search(index, "lib.js").isEmpty && search(index, "hidden-note").isEmpty, "live updates honour the exclusions")
        let counted = index.itemCount
        write(home.appending(path: "Library/Preferences/new.plist"))
        index.apply(folder: policy.homePath + "/Library/Preferences")
        expect(index.itemCount == counted, "an event in an excluded subtree is ignored")

        write(home.appending(path: "Documents/Report Final.pdf"))
        index.apply(folder: documents)
        expect(search(index, "report final").first?.name == "Report Final.pdf", "a new name ranks like an indexed one")
    }

    static func recursiveRescan(_ home: URL) {
        let (policy, _, snapshot) = build(home)
        let index = FileIndex()
        index.replace(with: snapshot, policy: policy)
        write(home.appending(path: "dev/spotter/Sources/App/deep/inner.swift"))
        remove(home.appending(path: "dev/spotter/README.md"))
        index.apply(folder: policy.homePath + "/dev", recursive: true)
        expect(search(index, "inner").map(\.name) == ["inner.swift"], "a rescan finds deep additions")
        expect(search(index, "readme").isEmpty, "and deep removals")
        expect(search(index, "main.swift").map(\.name) == ["main.swift"], "and keeps what is still there")
    }

    static func damagedSnapshots() {
        let directory = URL(filePath: NSTemporaryDirectory()).appending(path: "file-search-bad-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let garbage = directory.appending(path: "garbage.bin")
        try? Data(repeating: 0xAB, count: 4096).write(to: garbage)
        expect(FileIndexSnapshot(contentsOf: garbage) == nil, "a file without the magic is refused")
        expect(FileIndexSnapshot(contentsOf: directory.appending(path: "missing.bin")) == nil, "a missing file is nil")
        withTree { home in
            let (_, output, snapshot) = build(home)
            expect(snapshot != nil, "a fresh snapshot maps")
            guard let data = try? Data(contentsOf: output) else { return expect(false, "the snapshot reads") }
            let truncated = directory.appending(path: "truncated.bin")
            try? data.prefix(data.count - 8).write(to: truncated)
            expect(FileIndexSnapshot(contentsOf: truncated) == nil, "a truncated snapshot is refused")
        }
    }

    static func cancellationAndUnavailableRoots() {
        withTree { home in
            let policy = FileSearchPolicy(homeDirectory: home)
            let crawl = FileIndexCrawler.Crawl(policy: policy)
            crawl.cancel()
            let output = home.appending(path: "cancelled.bin")
            let outcome = FileIndexCrawler.build(
                policy: policy, eventID: 0, to: output, workers: 2, crawl: crawl)
            expect(outcome == .cancelled, "a cancelled crawl reports cancelled, got \(outcome)")
            expect(!FileManager.default.fileExists(atPath: output.path), "and writes nothing")
        }
        let missing = FileSearchPolicy(homeDirectory: URL(filePath: "/nonexistent-\(UUID().uuidString)"))
        let outcome = FileIndexCrawler.build(
            policy: missing, eventID: 0, to: URL(filePath: NSTemporaryDirectory() + "/never.bin"), workers: 1)
        expect(outcome == .unavailable, "no listable root is unavailable, got \(outcome)")
    }

    // MARK: - Helpers

    static func search(_ index: FileIndex, _ query: String) -> [FileSearchResult] {
        FileSearchQuery.prepare(query).map(index.search) ?? []
    }

    static func allPaths(_ snapshot: FileIndexSnapshot) -> [String] {
        (snapshot.rootCount..<snapshot.entryCount).map(snapshot.path(of:))
    }

    static func write(_ url: URL) {
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: Data("x".utf8))
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    static func expect(_ condition: Bool, _ label: String) {
        if condition {
            passes += 1
        } else {
            print("FAIL: \(label)")
            failures += 1
        }
    }
}
