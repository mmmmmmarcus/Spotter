import Foundation
import Synchronization

/// The mapped snapshot plus what FSEvents changed since: a dead-entry bitset and an overlay of additions.
final class FileIndex: Sendable {
    /// Past this many changes since the snapshot, a rebuild is cheaper than carrying them.
    static let rebuildThreshold = 100_000

    private struct Added: Sendable {
        let name: String
        let isDirectory: Bool
        let mask: UInt64
    }

    private struct State: Sendable {
        var snapshot: FileIndexSnapshot?
        var policy: FileSearchPolicy?
        var dead: [UInt64] = []
        var deadCount = 0
        var added: [String: Added] = [:]
        var addedChildren: [String: Set<String>] = [:]

        var changeCount: Int { deadCount + added.count }

        func isDead(_ index: Int) -> Bool { dead[index >> 6] & (1 << UInt64(index & 63)) != 0 }

        mutating func kill(_ index: Int, in snapshot: FileIndexSnapshot) {
            markDead(index)
            guard snapshot.isDirectory(index) else { return }
            for descendant in snapshot.subtree(of: index) { markDead(descendant) }
        }

        private mutating func markDead(_ index: Int) {
            let bit: UInt64 = 1 << UInt64(index & 63)
            guard dead[index >> 6] & bit == 0 else { return }
            dead[index >> 6] |= bit
            deadCount += 1
        }

        mutating func add(_ path: String, _ child: FileIndexCrawler.Child) {
            var name = child.name
            let mask = name.withUTF8(FileSearchQuery.nameMask)
            added[path] = Added(name: child.name, isDirectory: child.isDirectory, mask: mask)
            addedChildren[parentPath(of: path), default: []].insert(child.name)
        }

        mutating func remove(_ path: String, isDirectory: Bool) {
            if let entry = added.removeValue(forKey: path) {
                addedChildren[parentPath(of: path)]?.remove(entry.name)
            }
            guard isDirectory else { return }
            let prefix = path == "/" ? "/" : path + "/"
            for key in added.keys.filter({ $0.hasPrefix(prefix) }) { added.removeValue(forKey: key) }
            for key in addedChildren.keys.filter({ $0 == path || $0.hasPrefix(prefix) }) {
                addedChildren.removeValue(forKey: key)
            }
        }
    }

    private let state = Mutex(State())
    private let lister = Mutex(FileIndexCrawler.Lister())

    init() {}

    var snapshot: FileIndexSnapshot? { state.withLock { $0.snapshot } }

    var itemCount: Int {
        state.withLock { state in
            guard let snapshot = state.snapshot else { return 0 }
            return snapshot.entryCount - snapshot.rootCount - state.deadCount + state.added.count
        }
    }

    func replace(with snapshot: FileIndexSnapshot?, policy: FileSearchPolicy?) {
        let words = ((snapshot?.entryCount ?? 0) + 63) / 64
        state.withLock {
            $0 = State(snapshot: snapshot, policy: policy, dead: [UInt64](repeating: 0, count: words))
        }
    }

    func search(_ query: FileSearchQuery.Prepared) -> [FileSearchResult] {
        let state = state.withLock { $0 }
        guard let snapshot = state.snapshot, let policy = state.policy else { return [] }
        let limit = FileSearchQuery.resultLimit
        let named = Self.results(
            Self.named(query, state: state, snapshot: snapshot, limit: limit), limit: limit,
            policy: policy)
        guard query.reachesFolders, named.count < limit else { return named }
        let throughFolders = Self.throughFolders(
            query, state: state, snapshot: snapshot, limit: limit - named.count)
        return named + Self.results(throughFolders, limit: limit - named.count, policy: policy)
    }

    /// Scores every distinct name once, then walks the entries keeping those whose name matched.
    private static func named(
        _ query: FileSearchQuery.Prepared, state: State, snapshot: FileIndexSnapshot, limit: Int
    ) -> [Ranked] {
        let names = NameScores(count: snapshot.nameCount)
        chunked(0..<snapshot.nameCount, alignment: 64) { range in
            for id in range where snapshot.nameMask[id] & query.mask == query.mask {
                let score = FileSearchQuery.score(
                    query, name: snapshot.name(id: id), mask: snapshot.nameMask[id])
                if let score { names.set(id, score) }
            }
        }
        let base =
            names.isEmpty
            ? []
            : collect(snapshot.rootCount..<snapshot.entryCount, limit: limit) { range, top in
                for index in range {
                    guard let score = names.score(Int(snapshot.nameID[index])), !state.isDead(index)
                    else { continue }
                    top.insert(score, index)
                }
            }
        var ranked = Self.ranked(base, in: snapshot)
        for (path, entry) in state.added where entry.mask & query.mask == query.mask {
            var name = entry.name
            let score = name.withUTF8 { FileSearchQuery.score(query, name: $0, mask: entry.mask) }
            guard let score else { continue }
            ranked.append(Ranked(score: score, path: path, isDirectory: entry.isDirectory))
        }
        return ranked
    }

    /// An entry qualifies when its name holds a term and the folders between its root and itself start a word with every other term; these list after every name hit.
    private static func throughFolders(
        _ query: FileSearchQuery.Prepared, state: State, snapshot: FileIndexSnapshot, limit: Int
    ) -> [Ranked] {
        let every = query.everyTerm
        let names = SharedBuffer(repeating: FileSearchQuery.TermHits(), count: snapshot.nameCount)
        chunked(0..<snapshot.nameCount) { range in
            for id in range {
                names[id] = FileSearchQuery.hits(
                    query, name: snapshot.name(id: id), mask: snapshot.nameMask[id])
            }
        }
        let folders = folderTerms(snapshot, names: names)
        let base = collect(0..<snapshot.folderCount, limit: limit) { range, top in
            for folder in range where folders[folder] != 0 {
                let inherited = folders[folder]
                for index in snapshot.children(ofFolder: folder) {
                    let id = Int(snapshot.nameID[index])
                    let held = names[id].held
                    guard held != 0, held != every, held | inherited == every, !state.isDead(index),
                        let score = FileSearchQuery.score(
                            query, name: snapshot.name(id: id), mask: snapshot.nameMask[id],
                            holding: held)
                    else { continue }
                    top.insert(score, index)
                }
            }
        }
        var ranked = Self.ranked(base, in: snapshot)
        let roots = snapshot.roots
        for (path, entry) in state.added {
            var name = entry.name
            let score = name.withUTF8 { name -> Int? in
                let held = FileSearchQuery.hits(query, name: name, mask: entry.mask).held
                guard held != 0, held != every,
                    held | folderTerms(of: path, roots: roots, query: query) == every
                else { return nil }
                return FileSearchQuery.score(query, name: name, mask: entry.mask, holding: held)
            }
            guard let score else { continue }
            ranked.append(Ranked(score: score, path: path, isDirectory: entry.isDirectory))
        }
        return ranked
    }

    /// A parent's number is below its children's, so one forward pass completes every folder.
    private static func folderTerms(
        _ snapshot: FileIndexSnapshot, names: SharedBuffer<FileSearchQuery.TermHits>
    ) -> SharedBuffer<UInt8> {
        let terms = SharedBuffer<UInt8>(repeating: 0, count: snapshot.folderCount)
        chunked(snapshot.rootCount..<snapshot.entryCount) { range in
            snapshot.forEachFolder(in: range) { index, folder in
                terms[folder] = names[Int(snapshot.nameID[index])].startingWords
            }
        }
        for folder in 0..<snapshot.folderCount {
            let inherited = terms[folder]
            guard inherited != 0 else { continue }
            for child in snapshot.folders(in: snapshot.children(ofFolder: folder)) {
                terms[child] |= inherited
            }
        }
        return terms
    }

    /// The innermost root wins, since the cloud roots sit beneath home.
    private static func folderTerms(
        of path: String, roots: [String], query: FileSearchQuery.Prepared
    ) -> UInt8 {
        guard
            let root = roots.filter({ FileSearchScope.contains($0, path) })
                .max(by: { $0.count < $1.count })
        else { return 0 }
        var terms: UInt8 = 0
        for var folder in path.dropFirst(root.count).split(separator: "/").dropLast() {
            terms |= folder.withUTF8 { name in
                FileSearchQuery.hits(query, name: name, mask: FileSearchQuery.nameMask(name))
                    .startingWords
            }
        }
        return terms
    }

    private struct Ranked {
        let score: Int
        let path: String
        let isDirectory: Bool
    }

    private static func ranked(_ hits: [TopHits.Hit], in snapshot: FileIndexSnapshot) -> [Ranked] {
        hits.map { hit in
            Ranked(
                score: hit.score, path: snapshot.path(of: hit.index),
                isDirectory: snapshot.isDirectory(hit.index))
        }
    }

    /// Ties go to the shorter path, then the path itself, so an order never flickers.
    private static func results(
        _ ranked: [Ranked], limit: Int, policy: FileSearchPolicy
    ) -> [FileSearchResult] {
        ranked.sorted { left, right in
            if left.score != right.score { return left.score > right.score }
            if left.path.count != right.path.count { return left.path.count < right.path.count }
            return left.path < right.path
        }
        .prefix(limit)
        .map { hit in
            FileSearchResult(
                url: URL(filePath: hit.path, directoryHint: hit.isDirectory ? .isDirectory : .notDirectory),
                isDirectory: hit.isDirectory, homeDirectory: policy.homeDirectory)
        }
    }

    /// Only the overall best come back, so no more paths are built than can be shown.
    private static func collect(
        _ range: Range<Int>, limit: Int, _ scan: @Sendable (Range<Int>, inout TopHits) -> Void
    ) -> [TopHits.Hit] {
        let gathered = Gathered()
        chunked(range) { range in
            var top = TopHits(limit: limit)
            scan(range, &top)
            gathered.append(top.best)
        }
        let hits = gathered.hits.sorted { left, right in
            left.score != right.score ? left.score > right.score : left.index < right.index
        }
        return Array(hits.prefix(limit))
    }

    /// Splits `range` across the cores; `alignment` keeps chunks off each other's bitset words.
    private static func chunked(
        _ range: Range<Int>, alignment: Int = 1, _ body: @Sendable (Range<Int>) -> Void
    ) {
        let chunks = max(1, min(ProcessInfo.processInfo.activeProcessorCount, range.count / 32_768))
        let size = ((range.count + chunks - 1) / chunks + alignment - 1) / alignment * alignment
        DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
            let lower = range.lowerBound + chunk * size
            let upper = min(range.upperBound, lower + size)
            if lower < upper { body(lower..<upper) }
        }
    }

    /// Idempotent, so a replayed or duplicate event is harmless; true asks for a rebuild.
    @discardableResult
    func apply(folder path: String, recursive: Bool = false) -> Bool {
        guard let (snapshot, changes) = diff(folder: path, recursive: recursive) else { return false }
        return state.withLock { state in
            // A rebuild landed meanwhile; it replays this event from its own start.
            guard state.snapshot === snapshot else { return false }
            for index in changes.kills { state.kill(index, in: snapshot) }
            for removal in changes.removals {
                state.remove(removal.path, isDirectory: removal.isDirectory)
            }
            for (childPath, child) in changes.additions { state.add(childPath, child) }
            return state.changeCount > Self.rebuildThreshold
        }
    }

    /// Its copy of the state dies on return, so `apply` writes the overlay without copying it.
    private func diff(
        folder path: String, recursive: Bool
    ) -> (FileIndexSnapshot, FolderDiff.Changes)? {
        let current = state.withLock { $0 }
        guard let snapshot = current.snapshot, let policy = current.policy else { return nil }
        let overlay = current.added[path]
        let base =
            overlay == nil
            ? snapshot.lookup(path).flatMap { index in
                snapshot.isDirectory(index) && !current.isDead(index) ? index : nil
            } : nil
        // Anything else is in an excluded subtree, or a new folder its parent's event will find.
        guard overlay?.isDirectory == true || base != nil else { return nil }

        var diff = FolderDiff(folder: path, state: current, snapshot: snapshot, policy: policy)
        let listed = lister.withLock { lister in
            recursive
                ? diff.rescan(base: base, using: lister) : diff.compare(base: base, using: lister)
        }
        guard listed, !diff.changes.isEmpty else { return nil }
        return (snapshot, diff.changes)
    }

    /// One folder's changes. A row that did not change costs a `memcmp` and allocates nothing.
    private struct FolderDiff {
        struct Changes {
            var kills: [Int] = []
            var removals: [(path: String, isDirectory: Bool)] = []
            var additions: [(String, FileIndexCrawler.Child)] = []

            var isEmpty: Bool { kills.isEmpty && removals.isEmpty && additions.isEmpty }
        }

        let folder: String
        let state: State
        let snapshot: FileIndexSnapshot
        let policy: FileSearchPolicy
        private(set) var changes = Changes()
        /// Walked once the listing is released, since walking reuses the same lister.
        private var newFolders: [String] = []

        init(folder: String, state: State, snapshot: FileIndexSnapshot, policy: FileSearchPolicy) {
            self.folder = folder
            self.state = state
            self.snapshot = snapshot
            self.policy = policy
        }

        /// Both sides are sorted by name bytes, so one merge pass finds every difference.
        mutating func compare(base: Int?, using lister: FileIndexCrawler.Lister) -> Bool {
            let overlayNames = state.addedChildren[folder] ?? []
            let listed: Void? = lister.list(folder, policy: policy) { entries, order, name in
                let rows = base.map(snapshot.children(of:)) ?? 0..<0
                var row = rows.lowerBound
                var overlaySeen = 0
                for position in order {
                    let entry = entries[position]
                    let entryName = name(entry)
                    while row < rows.upperBound,
                        FileIndexCrawler.compare(snapshot.name(row), entryName) < 0
                    {
                        killIfAlive(row)
                        row += 1
                    }
                    if row < rows.upperBound,
                        FileIndexCrawler.compare(snapshot.name(row), entryName) == 0
                    {
                        let matched = row
                        row += 1
                        if !state.isDead(matched) {
                            if snapshot.isDirectory(matched) != entry.isDirectory {
                                kill(matched)
                                add(entry, named: String(decoding: entryName, as: UTF8.self))
                            }
                            continue
                        }
                    }
                    let text = String(decoding: entryName, as: UTF8.self)
                    guard overlayNames.contains(text) else {
                        add(entry, named: text)
                        continue
                    }
                    overlaySeen += 1
                    update(text, to: entry)
                }
                while row < rows.upperBound {
                    killIfAlive(row)
                    row += 1
                }
                guard overlaySeen < overlayNames.count else { return }
                let onDisk = Set(order.map { String(decoding: name(entries[$0]), as: UTF8.self) })
                for gone in overlayNames where !onDisk.contains(gone) { removeAdded(gone) }
            }
            guard listed != nil else { return false }
            walkNewFolders(using: lister)
            return true
        }

        /// For an event that lost its detail: everything beneath the folder is listed afresh.
        mutating func rescan(base: Int?, using lister: FileIndexCrawler.Lister) -> Bool {
            if let base {
                for row in snapshot.children(of: base) { killIfAlive(row) }
            }
            for name in state.addedChildren[folder] ?? [] { removeAdded(name) }
            let listed: Void? = lister.list(folder, policy: policy) { entries, _, name in
                for entry in entries { add(entry, named: String(decoding: name(entry), as: UTF8.self)) }
            }
            guard listed != nil else { return false }
            walkNewFolders(using: lister)
            return true
        }

        private mutating func update(_ name: String, to entry: FileIndexCrawler.Entry) {
            let path = FileIndexCrawler.path(folder, name)
            guard let added = state.added[path] else {
                add(entry, named: name)
                return
            }
            if added.isDirectory != entry.isDirectory {
                changes.removals.append((path, added.isDirectory))
                add(entry, named: name)
            }
        }

        private mutating func killIfAlive(_ row: Int) {
            if !state.isDead(row) { kill(row) }
        }

        /// A vanished folder also takes whatever the overlay added beneath it.
        private mutating func kill(_ row: Int) {
            changes.kills.append(row)
            guard snapshot.isDirectory(row) else { return }
            changes.removals.append((FileIndexCrawler.path(folder, snapshot.nameString(row)), true))
        }

        private mutating func removeAdded(_ name: String) {
            let path = FileIndexCrawler.path(folder, name)
            changes.removals.append((path, state.added[path]?.isDirectory ?? false))
        }

        private mutating func add(_ entry: FileIndexCrawler.Entry, named name: String) {
            let child = FileIndexCrawler.Child(name: name, isDirectory: entry.isDirectory)
            let path = FileIndexCrawler.path(folder, name)
            changes.additions.append((path, child))
            if child.isDirectory { newFolders.append(path) }
        }

        private mutating func walkNewFolders(using lister: FileIndexCrawler.Lister) {
            for path in newFolders { changes.additions += lister.walk(path, policy: policy) }
            newFolders = []
        }
    }
}

private func parentPath(of path: String) -> String {
    guard let slash = path.lastIndex(of: "/") else { return path }
    return slash == path.startIndex ? "/" : String(path[..<slash])
}

private struct TopHits {
    struct Hit: Sendable {
        let score: Int
        let index: Int
    }

    let limit: Int
    private var hits: [Hit] = []
    private var floor = Int.min

    init(limit: Int) { self.limit = limit }

    mutating func insert(_ score: Int, _ index: Int) {
        guard score > floor else { return }
        hits.append(Hit(score: score, index: index))
        guard hits.count >= limit * 4 else { return }
        hits.sort { $0.score > $1.score }
        hits.removeSubrange(limit...)
        floor = hits[limit - 1].score
    }

    var best: [Hit] { Array(hits.sorted { $0.score > $1.score }.prefix(limit)) }
}

/// Unchecked: each chunk writes only its own 64-aligned range of names.
private final class NameScores: @unchecked Sendable {
    private let matched: UnsafeMutableBufferPointer<UInt64>
    private let scores: UnsafeMutableBufferPointer<Int32>

    init(count: Int) {
        matched = .allocate(capacity: max(1, (count + 63) / 64))
        matched.initialize(repeating: 0)
        scores = .allocate(capacity: max(count, 1))
    }

    deinit {
        matched.deallocate()
        scores.deallocate()
    }

    var isEmpty: Bool { !matched.contains { $0 != 0 } }

    func set(_ id: Int, _ score: Int) {
        scores[id] = Int32(clamping: score)
        matched[id >> 6] |= 1 << UInt64(id & 63)
    }

    func score(_ id: Int) -> Int? {
        matched[id >> 6] & (1 << UInt64(id & 63)) != 0 ? Int(scores[id]) : nil
    }
}

/// Unchecked: concurrent chunks write disjoint elements, and nothing reads until they finish.
private final class SharedBuffer<Element: BitwiseCopyable>: @unchecked Sendable {
    private let storage: UnsafeMutableBufferPointer<Element>

    init(repeating value: Element, count: Int) {
        storage = .allocate(capacity: max(count, 1))
        storage.initialize(repeating: value)
    }

    deinit {
        storage.deallocate()
    }

    subscript(index: Int) -> Element {
        get { storage[index] }
        set { storage[index] = newValue }
    }
}

private final class Gathered: Sendable {
    private let storage = Mutex<[TopHits.Hit]>([])

    func append(_ hits: [TopHits.Hit]) { storage.withLock { $0 += hits } }

    var hits: [TopHits.Hit] { storage.withLock { $0 } }
}
