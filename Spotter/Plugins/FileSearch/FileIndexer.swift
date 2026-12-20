import Combine
import CoreServices
import Foundation

/// Owns the filename index's lifecycle: mapping the saved snapshot, crawling when there is none, and keeping it current from FSEvents.
@MainActor
final class FileIndexer: ObservableObject {
    enum Status: Equatable, Sendable {
        /// No index yet. The first crawl waits for the first search, so macOS's folder prompts follow something the user did.
        case idle
        case loading
        case building(items: Int)
        case ready(items: Int, builtAt: Date)
        case failed
    }

    @Published private(set) var status: Status = .idle
    /// An index is mapped, so searches answer even while a rebuild runs.
    @Published private(set) var hasIndex = false
    let index = FileIndex()
    /// Fired when a different index is swapped in, so the visible query can re-run against it.
    var onIndexChanged: (() -> Void)?
    private let policy: FileSearchPolicy
    private let directory: URL
    private var watcher: FileSystemWatcher?
    private var buildTask: Task<Void, Never>?
    private var liveRefresh: Task<Void, Never>?
    private var started = false
    private var wantsIndex = false
    private let events = DispatchQueue(label: "com.spotter.file-index.events", qos: .utility)

    private var indexURL: URL { directory.appending(path: FileIndexSnapshot.fileName) }

    init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        directory: URL? = nil
    ) {
        policy = FileSearchPolicy(homeDirectory: homeDirectory)
        self.directory =
            directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: Bundle.main.bundleIdentifier ?? "com.spotter.app1", directoryHint: .isDirectory)
            .appending(path: "FileIndex", directoryHint: .isDirectory)
    }

    /// Maps a saved snapshot and resumes FSEvents from its event id; with none on disk, nothing is crawled until `ensureIndex`.
    func start() {
        guard !started else { return }
        started = true
        status = .loading
        let url = indexURL
        Task { [weak self] in
            let snapshot = await Task.detached(priority: .utility) {
                FileIndexSnapshot(contentsOf: url)
            }.value
            guard let self, status == .loading else { return }
            status = .idle
            guard let snapshot else {
                if wantsIndex { build() }
                return
            }
            load(snapshot)
            // A rule change in an update is a fresh crawl; the old index answers until it lands.
            if snapshot.fingerprint != policy.fingerprint { build() }
        }
    }

    /// The File Search screen opened: crawl now if there is nothing to search yet.
    func ensureIndex() {
        wantsIndex = true
        guard status == .idle || status == .failed, !hasIndex, buildTask == nil else { return }
        build()
    }

    func rebuild() {
        wantsIndex = true
        guard status != .loading else { return }
        build()
    }

    private func load(_ snapshot: FileIndexSnapshot) {
        index.replace(with: snapshot, policy: policy)
        hasIndex = true
        watch(snapshot)
        status = .ready(items: index.itemCount, builtAt: snapshot.builtAt)
        onIndexChanged?()
    }

    /// Replayed from the snapshot's own event id, so whatever changed since the crawl began, including while Spotter was not running, lands.
    private func watch(_ snapshot: FileIndexSnapshot) {
        watcher = nil
        let index = index
        let roots = snapshot.roots
        let apply: @Sendable ([FileSystemWatcher.Event]) -> Void = { [weak self] batch in
            let countBefore = index.itemCount
            let needsRebuild = Self.handle(batch, roots: roots, index: index)
            // Most batches leave the count alone and need no trip to the main actor.
            guard needsRebuild || index.itemCount != countBefore else { return }
            Task { @MainActor in
                if needsRebuild {
                    self?.requestRebuild()
                } else {
                    self?.scheduleLiveRefresh()
                }
            }
        }
        watcher = FileSystemWatcher(
            paths: roots, excluding: policy.exclusionPaths, since: snapshot.eventID, queue: events,
            handler: apply)
        if watcher == nil { AppLog.error("file-search", "Couldn't watch the indexed folders") }
    }

    private nonisolated static func handle(
        _ batch: [FileSystemWatcher.Event], roots: [String], index: FileIndex
    ) -> Bool {
        var folders: [String: Bool] = [:]
        for event in batch where !event.has(kFSEventStreamEventFlagHistoryDone) {
            if event.has(kFSEventStreamEventFlagRootChanged)
                || event.has(kFSEventStreamEventFlagEventIdsWrapped)
            {
                return true
            }
            var path = event.path
            if path.count > 1, path.hasSuffix("/") { path.removeLast() }
            let recursive = event.has(kFSEventStreamEventFlagMustScanSubDirs)
            if recursive {
                let covered = roots.filter { FileSearchScope.contains(path, $0) }
                // Lost history at or above home is a rebuild; above only a cloud root, that root is rescanned.
                if covered.contains(roots[0]) { return true }
                for root in covered { folders[root] = true }
                if !covered.isEmpty { continue }
            }
            folders[path] = (folders[path] ?? false) || recursive
        }
        var needsRebuild = false
        for (path, recursive) in folders where index.apply(folder: path, recursive: recursive) {
            needsRebuild = true
        }
        return needsRebuild
    }

    private func requestRebuild() {
        guard buildTask == nil else { return }
        build()
    }

    /// At most once a second, so a burst of disk activity redraws the count once.
    private func scheduleLiveRefresh() {
        guard liveRefresh == nil else { return }
        liveRefresh = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled else { return }
            liveRefresh = nil
            guard case .ready(let items, let builtAt) = status else { return }
            let count = index.itemCount
            if count != items { status = .ready(items: count, builtAt: builtAt) }
        }
    }

    /// A newer request cancels this one, which stops its crawl workers.
    private func build() {
        buildTask?.cancel()
        let policy = policy
        let output = indexURL
        status = .building(items: 0)
        buildTask = Task { [weak self] in
            let crawl = FileIndexCrawler.Crawl(policy: policy)
            let progress = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard let self, case .building = status, !Task.isCancelled else { return }
                    status = .building(items: crawl.listed)
                }
            }
            let outcome = await Self.run(crawl, policy: policy, output: output)
            progress.cancel()
            guard let self, !Task.isCancelled else { return }
            buildTask = nil
            switch outcome {
            case .built:
                guard let snapshot = FileIndexSnapshot(contentsOf: output) else {
                    return fail("The new index couldn't be read back")
                }
                load(snapshot)
            case .unavailable:
                fail("None of the indexed folders could be listed")
            case .failed:
                fail("The index couldn't be written")
            case .cancelled:
                break
            }
        }
    }

    private func fail(_ reason: String) {
        AppLog.error("file-search", reason)
        if let snapshot = index.snapshot {
            status = .ready(items: index.itemCount, builtAt: snapshot.builtAt)
        } else {
            status = .failed
        }
    }

    /// The crawl blocks its threads in `getattrlistbulk`, so it runs on a utility dispatch queue rather than the cooperative pool.
    private nonisolated static func run(
        _ crawl: FileIndexCrawler.Crawl, policy: FileSearchPolicy, output: URL
    ) async -> FileIndexCrawler.Outcome {
        // Read before the crawl starts, so the first replay covers whatever changed while it ran.
        let eventID = FSEventsGetCurrentEventId()
        let workers = min(ProcessInfo.processInfo.activeProcessorCount, 4)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(
                        returning: FileIndexCrawler.build(
                            policy: policy, eventID: eventID, to: output, workers: workers,
                            crawl: crawl))
                }
            }
        } onCancel: {
            crawl.cancel()
        }
    }
}
