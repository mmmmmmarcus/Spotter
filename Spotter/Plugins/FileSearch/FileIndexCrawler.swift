import Darwin
import Foundation

/// Growable storage on anonymous mappings: freeing it unmaps the pages, so a crawl's peak leaves the process instead of staying dirty in malloc's zones.
final class MappedBuffer<Element: BitwiseCopyable>: @unchecked Sendable {
    private(set) var base: UnsafeMutablePointer<Element>?
    private(set) var count = 0
    private var capacity = 0
    private var mappedBytes = 0

    init(capacity: Int = 0) {
        if capacity > 0 { grow(to: capacity) }
    }

    deinit {
        if let base { munmap(base, mappedBytes) }
    }

    var buffer: UnsafeBufferPointer<Element> { UnsafeBufferPointer(start: base, count: count) }

    subscript(index: Int) -> Element {
        get { base![index] }
        set { base![index] = newValue }
    }

    func append(_ element: Element) {
        if count == capacity { grow(to: max(1, capacity * 2)) }
        base![count] = element
        count += 1
    }

    func append(contentsOf elements: UnsafeBufferPointer<Element>) {
        guard let source = elements.baseAddress, !elements.isEmpty else { return }
        if count + elements.count > capacity { grow(to: max(count + elements.count, capacity * 2)) }
        (base! + count).update(from: source, count: elements.count)
        count += elements.count
    }

    func append(repeating element: Element, count added: Int) {
        guard added > 0 else { return }
        if count + added > capacity { grow(to: max(count + added, capacity * 2)) }
        (base! + count).update(repeating: element, count: added)
        count += added
    }

    func truncate(to newCount: Int) {
        count = min(count, newCount)
    }

    private func grow(to minimum: Int) {
        let page = Int(getpagesize())
        let bytes = (minimum * MemoryLayout<Element>.stride + page - 1) / page * page
        let mapped = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)
        guard let mapped, Int(bitPattern: mapped) != -1 else {
            fatalError("MappedBuffer: mmap of \(bytes) bytes failed")
        }
        let next = mapped.bindMemory(to: Element.self, capacity: bytes / MemoryLayout<Element>.stride)
        if let base {
            next.update(from: base, count: count)
            munmap(base, mappedBytes)
        }
        base = next
        mappedBytes = bytes
        capacity = bytes / MemoryLayout<Element>.stride
    }
}

/// One `getattrlistbulk` call lists hundreds of entries with their type, so nothing is stat'd.
enum FileIndexCrawler {
    static let none = UInt32.max

    struct Entry: Sendable {
        var nameStart: UInt32
        var nameLength: UInt16
        var isDirectory: Bool
        var child: UInt32
    }

    struct Listing: Sendable {
        var names: [UInt8] = []
        var entries: [Entry] = []
    }

    struct Child: Sendable, Equatable {
        let name: String
        let isDirectory: Bool
    }

    /// Every entry and name a crawl worker listed, in one pair of mapped buffers.
    final class Arena: @unchecked Sendable {
        let names = MappedBuffer<UInt8>()
        let entries = MappedBuffer<Entry>()
        let blocks = MappedBuffer<Placed>()

        func name(of entry: Entry) -> UnsafeBufferPointer<UInt8> {
            UnsafeBufferPointer(start: names.base! + Int(entry.nameStart), count: Int(entry.nameLength))
        }
    }

    /// Where listing `id` landed: a run of one arena's entries.
    struct Block: Sendable {
        var arena: UInt32 = 0
        var start: UInt32 = 0
        var count: UInt32 = 0
    }

    struct Placed: Sendable {
        let id: UInt32
        let block: Block
    }

    struct Result: @unchecked Sendable {
        let roots: [String]
        let arenas: [Arena]
        /// Indexed by listing id; listing `i` for `i < roots.count` is root `i`.
        let blocks: MappedBuffer<Block>
    }

    enum Outcome: Sendable, Equatable {
        case built
        case unavailable
        case cancelled
        case failed
    }

    private static let bufferSize = 256 * 1024

    static func path(_ parent: String, _ name: String) -> String {
        parent == "/" ? "/" + name : parent + "/" + name
    }

    static func compare(_ a: UnsafeBufferPointer<UInt8>, _ b: UnsafeBufferPointer<UInt8>) -> Int {
        let shared = min(a.count, b.count)
        if shared > 0 {
            let order = memcmp(a.baseAddress!, b.baseAddress!, shared)
            if order != 0 { return Int(order) }
        }
        return a.count - b.count
    }

    /// Crawls, lays out and writes one snapshot. `eventID` must be read before this starts, so the first replay covers what changed while it ran.
    static func build(
        policy: FileSearchPolicy, eventID: UInt64, to url: URL, workers: Int, crawl: Crawl? = nil
    ) -> Outcome {
        let crawl = crawl ?? Crawl(policy: policy)
        guard let result = crawl.run(workers: workers) else {
            return crawl.isCancelled ? .cancelled : .unavailable
        }
        guard !crawl.isCancelled else { return .cancelled }
        do {
            try FileIndexSnapshot.write(result, eventID: eventID, fingerprint: policy.fingerprint, to: url)
        } catch {
            return .failed
        }
        return .built
    }

    /// Kept across live updates, so relisting a folder that did not change allocates nothing.
    final class Lister {
        private let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 64 * 1024, alignment: 8)
        private var listing = Listing()
        private var order: [Int] = []

        deinit {
            buffer.deallocate()
        }

        /// Hands `body` the entries sorted by name bytes, or returns nil when the folder won't open.
        func list<T>(
            _ path: String, policy: FileSearchPolicy,
            _ body: (_ entries: [Entry], _ order: [Int], _ name: (Entry) -> UnsafeBufferPointer<UInt8>) -> T
        ) -> T? {
            listing.names.removeAll(keepingCapacity: true)
            listing.entries.removeAll(keepingCapacity: true)
            let listed = FileIndexCrawler.withoutMaterializing {
                FileIndexCrawler.list(path, policy: policy, buffer: buffer) { name, length, isDirectory in
                    listing.entries.append(
                        Entry(
                            nameStart: UInt32(listing.names.count), nameLength: UInt16(length),
                            isDirectory: isDirectory, child: FileIndexCrawler.none))
                    listing.names.append(
                        contentsOf: UnsafeRawBufferPointer(start: name, count: length))
                }
            }
            guard listed else { return nil }
            // A huge folder's storage is not kept for the small ones that follow.
            defer {
                if listing.entries.capacity > 4_096 {
                    listing = Listing()
                    order = []
                }
            }
            return listing.names.withUnsafeBufferPointer { bytes in
                func name(_ entry: Entry) -> UnsafeBufferPointer<UInt8> {
                    let start = Int(entry.nameStart)
                    return UnsafeBufferPointer(rebasing: bytes[start..<start + Int(entry.nameLength)])
                }
                order.removeAll(keepingCapacity: true)
                order.append(contentsOf: listing.entries.indices)
                order.sort {
                    FileIndexCrawler.compare(name(listing.entries[$0]), name(listing.entries[$1])) < 0
                }
                return body(listing.entries, order, name)
            }
        }

        func walk(_ root: String, policy: FileSearchPolicy) -> [(String, Child)] {
            var found: [(String, Child)] = []
            var pending = [root]
            while let folder = pending.popLast() {
                list(folder, policy: policy) { entries, _, name in
                    for entry in entries {
                        let child = Child(
                            name: String(decoding: name(entry), as: UTF8.self),
                            isDirectory: entry.isDirectory)
                        let childPath = FileIndexCrawler.path(folder, child.name)
                        found.append((childPath, child))
                        if child.isDirectory { pending.append(childPath) }
                    }
                }
            }
            return found
        }
    }

    /// Per thread, and restored after: a crawl must never download what it lists.
    private static func withoutMaterializing<T>(_ body: () -> T) -> T {
        let type = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let previous = getiopolicy_np(type, IOPOL_SCOPE_THREAD)
        setiopolicy_np(type, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer { if previous >= 0 { setiopolicy_np(type, IOPOL_SCOPE_THREAD, previous) } }
        return body()
    }

    private static let request: attrlist = {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr =
            attrgroup_t(truncatingIfNeeded: ATTR_CMN_RETURNED_ATTRS)
            | attrgroup_t(truncatingIfNeeded: ATTR_CMN_NAME)
            | attrgroup_t(truncatingIfNeeded: ATTR_CMN_ERROR)
            | attrgroup_t(truncatingIfNeeded: ATTR_CMN_OBJTYPE)
            | attrgroup_t(truncatingIfNeeded: ATTR_CMN_FLAGS)
        request.dirattr = attrgroup_t(truncatingIfNeeded: ATTR_DIR_MOUNTSTATUS)
        return request
    }()

    /// Lists one folder, handing every admitted entry to `append`; false when the folder won't open or the listing breaks off.
    private static func list(
        _ path: String, policy: FileSearchPolicy, buffer: UnsafeMutableRawBufferPointer,
        _ append: (_ name: UnsafePointer<CChar>, _ length: Int, _ isDirectory: Bool) -> Void
    ) -> Bool {
        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var request = request
        while true {
            let count = getattrlistbulk(descriptor, &request, buffer.baseAddress!, buffer.count, 0)
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { return false }
            guard count > 0 else { break }
            var record = UnsafeRawPointer(buffer.baseAddress!)
            for _ in 0..<count {
                decode(record, folder: path, policy: policy, append)
                record += Int(record.loadUnaligned(as: UInt32.self))
            }
        }
        return true
    }

    private static func decode(
        _ record: UnsafeRawPointer, folder: String, policy: FileSearchPolicy,
        _ append: (_ name: UnsafePointer<CChar>, _ length: Int, _ isDirectory: Bool) -> Void
    ) {
        let returned = record.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self)
        var field = record + 4 + MemoryLayout<attribute_set_t>.size
        if returned.commonattr & attrgroup_t(truncatingIfNeeded: ATTR_CMN_ERROR) != 0 {
            field += MemoryLayout<UInt32>.size
        }
        guard returned.commonattr & attrgroup_t(truncatingIfNeeded: ATTR_CMN_NAME) != 0 else {
            return
        }
        let reference = field.loadUnaligned(as: attrreference_t.self)
        let name = (field + Int(reference.attr_dataoffset)).assumingMemoryBound(to: CChar.self)
        let length = Int(reference.attr_length) - 1
        field += MemoryLayout<attrreference_t>.size
        var type: UInt32 = 0
        if returned.commonattr & attrgroup_t(truncatingIfNeeded: ATTR_CMN_OBJTYPE) != 0 {
            type = field.loadUnaligned(as: UInt32.self)
            field += MemoryLayout<UInt32>.size
        }
        var flags: UInt32 = 0
        if returned.commonattr & attrgroup_t(truncatingIfNeeded: ATTR_CMN_FLAGS) != 0 {
            flags = field.loadUnaligned(as: UInt32.self)
            field += MemoryLayout<UInt32>.size
        }
        // Not entered: another volume is not the user's home, and a firmlink would list files twice.
        if returned.dirattr & attrgroup_t(truncatingIfNeeded: ATTR_DIR_MOUNTSTATUS) != 0 {
            let status = field.loadUnaligned(as: UInt32.self)
            if status & UInt32(DIR_MNTSTATUS_MNTPOINT | DIR_MNTSTATUS_TRIGGER) != 0 { return }
        }
        guard length > 0, length <= Int(UInt16.max) else { return }
        let admission = policy.admit(
            name: name, length: length, isDirectory: type == VDIR.rawValue,
            isHidden: flags & UInt32(UF_HIDDEN) != 0, folder: folder)
        guard admission != .skip else { return }
        append(name, length, admission == .folder)
    }

    /// Up to `workers` threads share one folder stack and stop once it is empty and none is busy.
    final class Crawl: @unchecked Sendable {
        private let policy: FileSearchPolicy
        private let condition = NSCondition()
        /// A LIFO stack of folders still to list, with their paths in one byte arena, so a million pending paths allocate nothing in malloc.
        private let pending = MappedBuffer<Pending>()
        private let pendingPaths = MappedBuffer<UInt8>()
        private var busy = 0
        private var roots: [String] = []
        private var unavailableRoots = IndexSet()
        private var nextID: UInt32 = 0
        private var listedCount = 0
        private var cancelled = false

        private struct Pending {
            let id: UInt32
            let pathStart: Int
        }

        init(policy: FileSearchPolicy) {
            self.policy = policy
        }

        var listed: Int { condition.withLock { listedCount } }

        var isCancelled: Bool { condition.withLock { cancelled } }

        func cancel() {
            condition.withLock {
                cancelled = true
                condition.broadcast()
            }
        }

        /// Resolves the roots here rather than in `init`, so the caller's thread never touches a guarded folder.
        func run(workers: Int) -> Result? {
            let roots = policy.existingRoots()
            condition.withLock {
                self.roots = roots
                for (id, root) in roots.enumerated().reversed() {
                    var root = root
                    root.withUTF8 { push(UInt32(id), $0) }
                }
                nextID = UInt32(roots.count)
            }
            guard !roots.isEmpty else { return nil }
            let arenas = (0..<max(1, workers)).map { _ in Arena() }
            DispatchQueue.concurrentPerform(iterations: arenas.count) { worker in
                let buffer = UnsafeMutableRawBufferPointer.allocate(
                    byteCount: FileIndexCrawler.bufferSize, alignment: 8)
                defer { buffer.deallocate() }
                FileIndexCrawler.withoutMaterializing {
                    work(arena: arenas[worker], index: UInt32(worker), buffer: buffer)
                }
            }
            guard !isCancelled, unavailableRoots.count < roots.count else { return nil }
            let blocks = MappedBuffer<Block>(capacity: Int(nextID))
            blocks.append(repeating: Block(), count: Int(nextID))
            for arena in arenas {
                for placed in arena.blocks.buffer { blocks[Int(placed.id)] = placed.block }
            }
            // Only root listings move; child ids still point at their own slots.
            var readable: [String] = []
            for index in roots.indices where !unavailableRoots.contains(index) {
                let moved = blocks[index]
                blocks[index] = blocks[readable.count]
                blocks[readable.count] = moved
                readable.append(roots[index])
            }
            return Result(roots: readable, arenas: arenas, blocks: blocks)
        }

        /// Called with the lock held; `name`, when given, is appended to `parent` as one more component.
        private func push(
            _ id: UInt32, _ parent: UnsafeBufferPointer<UInt8>, name: UnsafeBufferPointer<UInt8>? = nil
        ) {
            pending.append(Pending(id: id, pathStart: pendingPaths.count))
            pendingPaths.append(contentsOf: parent)
            guard let name else { return }
            if parent.count != 1 || parent.first != 0x2F { pendingPaths.append(0x2F) }
            pendingPaths.append(contentsOf: name)
        }

        /// Called with the lock held.
        private func pop() -> (id: UInt32, path: String)? {
            guard pending.count > 0 else { return nil }
            let top = pending[pending.count - 1]
            pending.truncate(to: pending.count - 1)
            let bytes = UnsafeBufferPointer(
                start: pendingPaths.base! + top.pathStart, count: pendingPaths.count - top.pathStart)
            let path = String(decoding: bytes, as: UTF8.self)
            pendingPaths.truncate(to: top.pathStart)
            return (top.id, path)
        }

        private func work(arena: Arena, index: UInt32, buffer: UnsafeMutableRawBufferPointer) {
            var folders = 0
            condition.lock()
            while true {
                while pending.count == 0 && busy > 0 && !cancelled { condition.wait() }
                guard !cancelled, let folder = pop() else { break }
                busy += 1
                condition.unlock()

                let start = arena.entries.count
                let namesStart = arena.names.count
                let listed = FileIndexCrawler.list(folder.path, policy: policy, buffer: buffer) {
                    name, length, isDirectory in
                    arena.entries.append(
                        Entry(
                            nameStart: UInt32(arena.names.count), nameLength: UInt16(length),
                            isDirectory: isDirectory, child: FileIndexCrawler.none))
                    arena.names.append(
                        contentsOf: UnsafeBufferPointer(
                            start: UnsafeRawPointer(name).assumingMemoryBound(to: UInt8.self),
                            count: length))
                }
                if !listed {
                    arena.entries.truncate(to: start)
                    arena.names.truncate(to: namesStart)
                }

                condition.lock()
                if !listed, Int(folder.id) < roots.count { unavailableRoots.insert(Int(folder.id)) }
                folders = 0
                var parent = folder.path
                parent.withUTF8 { parent in
                    for entry in start..<arena.entries.count where arena.entries[entry].isDirectory {
                        arena.entries[entry].child = nextID
                        push(nextID, parent, name: arena.name(of: arena.entries[entry]))
                        nextID += 1
                        folders += 1
                    }
                }
                let count = arena.entries.count - start
                listedCount += count
                arena.blocks.append(
                    Placed(
                        id: folder.id,
                        block: Block(arena: index, start: UInt32(start), count: UInt32(count))))
                busy -= 1
                if folders > 0 || busy == 0 { condition.broadcast() }
            }
            condition.broadcast()
            condition.unlock()
        }
    }
}
