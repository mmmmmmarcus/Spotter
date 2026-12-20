import Darwin
import Foundation

/// Mapped read-only: clean file-backed pages, which never count toward Spotter's footprint.
final class FileIndexSnapshot: @unchecked Sendable {
    static let fileName = "index.bin"

    private struct Header {
        static let size = 96
        /// "SPFIDX01", little-endian.
        static let magic: UInt64 = 0x3130_5844_4946_5053
        static let version: UInt32 = 1

        var magic = Header.magic
        var version = Header.version
        var rootCount: UInt32
        var entryCount: UInt64
        var folderCount: UInt64
        var blockCount: UInt64
        var nameCount: UInt64
        var namesLength: UInt64
        var eventID: UInt64
        var fingerprint: UInt64
        var builtAt: Double

        var sections: [(size: Int, count: Int)] {
            let entries = Int(entryCount)
            let words = (entries + 63) / 64
            let folders = Int(folderCount)
            let blocks = Int(blockCount)
            let names = Int(nameCount)
            return [
                (4, entries), (8, words), (4, words), (4, folders), (4, folders), (4, folders),
                (4, blocks), (4, blocks), (4, names), (8, names), (1, Int(namesLength)),
            ]
        }

        /// Bounds every count before it is used, so a damaged file cannot overflow the layout.
        func isValid(fileSize: Int) -> Bool {
            magic == Header.magic && version == Header.version && rootCount > 0
                && UInt64(rootCount) <= entryCount && entryCount <= UInt64(UInt32.max)
                && folderCount <= entryCount && blockCount <= folderCount
                && nameCount <= entryCount && namesLength <= UInt64(fileSize)
        }
    }

    let rootCount: Int
    let entryCount: Int
    let nameCount: Int
    /// The FSEvents id from before the crawl began, so a replay from it misses nothing.
    let eventID: UInt64
    let fingerprint: UInt64
    let builtAt: Date
    let fileSize: Int
    let nameID: UnsafeBufferPointer<UInt32>
    let nameMask: UnsafeBufferPointer<UInt64>
    private let directoryBits: UnsafeBufferPointer<UInt64>
    private let directoryRank: UnsafeBufferPointer<UInt32>
    private let childStart: UnsafeBufferPointer<UInt32>
    private let childCount: UnsafeBufferPointer<UInt32>
    private let subtreeEnd: UnsafeBufferPointer<UInt32>
    private let blockStart: UnsafeBufferPointer<UInt32>
    private let blockOwner: UnsafeBufferPointer<UInt32>
    private let nameEnd: UnsafeBufferPointer<UInt32>
    private let names: UnsafeBufferPointer<UInt8>
    private let mapping: UnsafeMutableRawPointer

    init?(contentsOf url: URL) {
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_size >= Header.size else { return nil }
        let size = Int(info.st_size)
        guard let base = mmap(nil, size, PROT_READ, MAP_PRIVATE, descriptor, 0),
            Int(bitPattern: base) != -1
        else { return nil }
        let header = base.loadUnaligned(as: Header.self)
        let offsets = header.isValid(fileSize: size) ? Self.offsets(of: header.sections) : []
        guard offsets.last == size else {
            munmap(base, size)
            return nil
        }
        func section<T>(_ index: Int) -> UnsafeBufferPointer<T> {
            UnsafeBufferPointer(
                start: (base + offsets[index]).assumingMemoryBound(to: T.self),
                count: header.sections[index].count)
        }
        mapping = base
        fileSize = size
        rootCount = Int(header.rootCount)
        entryCount = Int(header.entryCount)
        nameCount = Int(header.nameCount)
        eventID = header.eventID
        fingerprint = header.fingerprint
        builtAt = Date(timeIntervalSince1970: header.builtAt)
        nameID = section(0)
        directoryBits = section(1)
        directoryRank = section(2)
        childStart = section(3)
        childCount = section(4)
        subtreeEnd = section(5)
        blockStart = section(6)
        blockOwner = section(7)
        nameEnd = section(8)
        nameMask = section(9)
        names = section(10)
    }

    deinit {
        munmap(mapping, fileSize)
    }

    func name(id: Int) -> UnsafeBufferPointer<UInt8> {
        let start = id == 0 ? 0 : Int(nameEnd[id - 1])
        return UnsafeBufferPointer(rebasing: names[start..<Int(nameEnd[id])])
    }

    func name(_ index: Int) -> UnsafeBufferPointer<UInt8> { name(id: Int(nameID[index])) }

    func nameString(_ index: Int) -> String { String(decoding: name(index), as: UTF8.self) }

    func isDirectory(_ index: Int) -> Bool {
        directoryBits[index >> 6] & (1 << UInt64(index & 63)) != 0
    }

    var folderCount: Int { childStart.count }

    func children(of index: Int) -> Range<Int> {
        guard let folder = folder(of: index) else { return 0..<0 }
        return children(ofFolder: folder)
    }

    func children(ofFolder folder: Int) -> Range<Int> {
        let start = Int(childStart[folder])
        return start..<start + Int(childCount[folder])
    }

    func folders(in range: Range<Int>) -> Range<Int> {
        rank(range.lowerBound)..<rank(range.upperBound)
    }

    func forEachFolder(in range: Range<Int>, _ body: (_ index: Int, _ folder: Int) -> Void) {
        guard !range.isEmpty else { return }
        var word = range.lowerBound >> 6
        var folder = rank(range.lowerBound)
        var bits = directoryBits[word] & ~((1 << UInt64(range.lowerBound & 63)) - 1)
        while true {
            while bits != 0 {
                let index = word << 6 | bits.trailingZeroBitCount
                guard index < range.upperBound else { return }
                body(index, folder)
                folder += 1
                bits &= bits - 1
            }
            word += 1
            guard word << 6 < range.upperBound else { return }
            bits = directoryBits[word]
        }
    }

    func subtree(of index: Int) -> Range<Int> {
        guard let folder = folder(of: index) else { return 0..<0 }
        return Int(childStart[folder])..<Int(subtreeEnd[folder])
    }

    var roots: [String] { (0..<rootCount).map(nameString) }

    func path(of index: Int) -> String {
        var components: [String] = []
        var current = index
        while current >= rootCount {
            components.append(nameString(current))
            current = parent(of: current)
        }
        let root = nameString(current)
        guard !components.isEmpty else { return root }
        let tail = components.reversed().joined(separator: "/")
        return root == "/" ? "/" + tail : root + "/" + tail
    }

    /// Roots nest (the cloud folders sit under home's excluded `Library`), so a miss under one root falls through to the next.
    func lookup(_ path: String) -> Int? {
        roots: for root in 0..<rootCount {
            let rootPath = nameString(root)
            guard FileSearchScope.contains(rootPath, path) else { continue }
            var current = root
            for component in path.dropFirst(rootPath.count).split(separator: "/") {
                guard let child = child(named: component, in: children(of: current)) else {
                    continue roots
                }
                current = child
            }
            return current
        }
        return nil
    }

    private func folder(of index: Int) -> Int? {
        isDirectory(index) ? rank(index) : nil
    }

    /// Folders are numbered in entry order, so a folder's number is the directories before it.
    private func rank(_ index: Int) -> Int {
        guard index < entryCount else { return folderCount }
        let word = index >> 6
        return Int(directoryRank[word])
            + (directoryBits[word] & ((1 << UInt64(index & 63)) - 1)).nonzeroBitCount
    }

    /// Only block starts are stored, not a parent per entry.
    private func parent(of index: Int) -> Int {
        var low = 0
        var high = blockStart.count
        while low < high {
            let middle = (low + high) / 2
            if Int(blockStart[middle]) <= index { low = middle + 1 } else { high = middle }
        }
        return Int(blockOwner[low - 1])
    }

    private func child(named component: Substring, in range: Range<Int>) -> Int? {
        var component = component
        return component.withUTF8 { key in
            var low = range.lowerBound
            var high = range.upperBound
            while low < high {
                let middle = (low + high) / 2
                let order = FileIndexCrawler.compare(name(middle), key)
                if order == 0 { return middle }
                if order < 0 { low = middle + 1 } else { high = middle }
            }
            return nil
        }
    }

    private static func offsets(of sections: [(size: Int, count: Int)]) -> [Int] {
        var offsets = [Header.size]
        for section in sections {
            offsets.append((offsets[offsets.count - 1] + section.size * section.count + 7) & ~7)
        }
        return offsets
    }

    /// Block order: each folder's children are one sorted run, and a subtree is one range.
    static func write(
        _ crawl: FileIndexCrawler.Result, eventID: UInt64, fingerprint: UInt64, to url: URL
    ) throws {
        let capacity = crawl.roots.count + crawl.arenas.reduce(0) { $0 + $1.entries.count }
        let layout = Layout(capacity: capacity)
        layout.lay(crawl)
        try layout.write(eventID: eventID, fingerprint: fingerprint, to: url)
    }

    /// Every column lives in a mapped buffer, so laying out a million entries leaves nothing behind in malloc.
    private final class Layout {
        var rootCount = 0
        let nameID: MappedBuffer<UInt32>
        let directoryBits: MappedBuffer<UInt64>
        let childStart = MappedBuffer<UInt32>()
        let childCount = MappedBuffer<UInt32>()
        let subtreeEnd = MappedBuffer<UInt32>()
        let blockStart = MappedBuffer<UInt32>()
        let blockOwner = MappedBuffer<UInt32>()
        let nameEnd = MappedBuffer<UInt32>()
        let nameMask = MappedBuffer<UInt64>()
        let names = MappedBuffer<UInt8>()
        /// Open addressing over name ids + 1; sized for one name per entry at half load, so it never grows.
        private let slots: MappedBuffer<UInt32>
        private let slotMask: Int

        init(capacity: Int) {
            nameID = MappedBuffer(capacity: capacity)
            directoryBits = MappedBuffer(capacity: (capacity + 63) / 64)
            directoryBits.append(repeating: 0, count: (capacity + 63) / 64)
            var size = 16
            while size < capacity * 2 { size <<= 1 }
            slots = MappedBuffer(capacity: size)
            slots.append(repeating: 0, count: size)
            slotMask = size - 1
        }

        @discardableResult
        func append(_ name: UnsafeBufferPointer<UInt8>, isDirectory: Bool) -> Int? {
            let slot = nameID.count
            nameID.append(intern(name))
            guard isDirectory else { return nil }
            directoryBits[slot >> 6] |= 1 << UInt64(slot & 63)
            childStart.append(0)
            childCount.append(0)
            subtreeEnd.append(0)
            return childStart.count - 1
        }

        private func intern(_ name: UnsafeBufferPointer<UInt8>) -> UInt32 {
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            for byte in name { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
            var slot = Int(truncatingIfNeeded: hash ^ (hash >> 29)) & slotMask
            while slots[slot] != 0 {
                let id = Int(slots[slot]) - 1
                let start = id == 0 ? 0 : Int(nameEnd[id - 1])
                let stored = UnsafeBufferPointer(start: names.base! + start, count: Int(nameEnd[id]) - start)
                if FileIndexCrawler.compare(stored, name) == 0 { return UInt32(id) }
                slot = (slot + 1) & slotMask
            }
            let id = UInt32(nameEnd.count)
            slots[slot] = id + 1
            names.append(contentsOf: name)
            nameEnd.append(UInt32(names.count))
            nameMask.append(FileSearchQuery.nameMask(name))
            return id
        }

        func lay(_ crawl: FileIndexCrawler.Result) {
            rootCount = crawl.roots.count
            for root in crawl.roots {
                var path = root
                _ = path.withUTF8 { append($0, isDirectory: true) }
            }
            struct Frame {
                let folder: Int
                let start: Int
                let block: FileIndexCrawler.Block
                let order: [Int]
                var cursor = 0
                var nextFolder: Int
            }
            var stack: [Frame] = []
            func openBlock(_ listing: Int, folder: Int, owner: Int) {
                let block = crawl.blocks[listing]
                let arena = crawl.arenas[Int(block.arena)]
                let start = nameID.count
                let firstFolder = childStart.count
                let base = Int(block.start)
                let order = (base..<base + Int(block.count)).sorted {
                    FileIndexCrawler.compare(
                        arena.name(of: arena.entries[$0]), arena.name(of: arena.entries[$1])) < 0
                }
                for index in order {
                    let entry = arena.entries[index]
                    append(arena.name(of: entry), isDirectory: entry.isDirectory)
                }
                childStart[folder] = UInt32(start)
                childCount[folder] = UInt32(order.count)
                if !order.isEmpty {
                    blockStart.append(UInt32(start))
                    blockOwner.append(UInt32(owner))
                }
                stack.append(
                    Frame(folder: folder, start: start, block: block, order: order, nextFolder: firstFolder))
            }

            for root in crawl.roots.indices {
                openBlock(root, folder: root, owner: root)
                while let top = stack.indices.last {
                    let frame = stack[top]
                    guard frame.cursor < frame.order.count else {
                        subtreeEnd[frame.folder] = UInt32(nameID.count)
                        stack.removeLast()
                        continue
                    }
                    stack[top].cursor += 1
                    let entry = crawl.arenas[Int(frame.block.arena)].entries[frame.order[frame.cursor]]
                    guard entry.isDirectory else { continue }
                    stack[top].nextFolder += 1
                    if entry.child != FileIndexCrawler.none {
                        openBlock(
                            Int(entry.child), folder: frame.nextFolder,
                            owner: frame.start + frame.cursor)
                    }
                }
            }
        }

        func write(eventID: UInt64, fingerprint: UInt64, to url: URL) throws {
            let directoryRank = MappedBuffer<UInt32>(capacity: directoryBits.count)
            var rank: UInt32 = 0
            for word in directoryBits.buffer {
                directoryRank.append(rank)
                rank += UInt32(word.nonzeroBitCount)
            }
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Unique per write, so a cancelled build still laying out can never interleave with its replacement.
            let partial = url.deletingLastPathComponent()
                .appending(path: ".\(url.lastPathComponent).\(UUID().uuidString).partial")
            guard FileManager.default.createFile(atPath: partial.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            var renamed = false
            defer { if !renamed { try? FileManager.default.removeItem(at: partial) } }
            let handle = try FileHandle(forWritingTo: partial)
            var written = 0
            func put(_ bytes: UnsafeRawBufferPointer) throws {
                if !bytes.isEmpty { try handle.write(contentsOf: bytes) }
                written += bytes.count
                let padding = (8 - written % 8) % 8
                if padding > 0 { try handle.write(contentsOf: Data(count: padding)) }
                written += padding
            }
            func put<T>(_ column: MappedBuffer<T>) throws {
                try put(UnsafeRawBufferPointer(column.buffer))
            }
            var header = Header(
                rootCount: UInt32(rootCount), entryCount: UInt64(nameID.count),
                folderCount: UInt64(childStart.count),
                blockCount: UInt64(blockStart.count), nameCount: UInt64(nameEnd.count),
                namesLength: UInt64(names.count), eventID: eventID, fingerprint: fingerprint,
                builtAt: Date().timeIntervalSince1970)
            try withUnsafeBytes(of: &header) { try put($0) }
            try handle.write(contentsOf: Data(count: Header.size - written))
            written = Header.size
            // The bitset was sized for the crawl's capacity; the file carries only the words the entries need.
            directoryBits.truncate(to: (nameID.count + 63) / 64)
            directoryRank.truncate(to: directoryBits.count)
            try put(nameID)
            try put(directoryBits)
            try put(directoryRank)
            try put(childStart)
            try put(childCount)
            try put(subtreeEnd)
            try put(blockStart)
            try put(blockOwner)
            try put(nameEnd)
            try put(nameMask)
            try put(names)
            try handle.close()
            guard rename(partial.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            renamed = true
        }
    }
}
