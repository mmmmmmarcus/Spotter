import Combine
import Foundation

/// Runs one index search at a time against the newest query and drops any result whose query has been superseded or cleared.
@MainActor
final class FileSearchSession: ObservableObject {
    typealias SearchOperation = @Sendable (String) async -> [FileSearchResult]

    enum State: Equatable {
        case idle
        case searching
        case ready
    }

    @Published private(set) var results: [FileSearchResult] = []
    @Published private(set) var state: State = .idle

    private var query = ""
    /// Bumped on every request and on every cancel; a finished search publishes only if it still matches.
    private var revision = 0
    private var pending: (query: String, revision: Int)?
    private var worker: Task<Void, Never>?
    private var queryObserver: AnyCancellable?
    private let searchOperation: SearchOperation

    /// No debounce: a search costs milliseconds, and the worker already runs only the newest request.
    init(index: FileIndex) {
        searchOperation = { query in
            await Task.detached(priority: .userInitiated) {
                guard let prepared = FileSearchQuery.prepare(query) else { return [] }
                return index.search(prepared)
            }.value
        }
    }

    /// The screen drives the session off the palette's own query rather than off `snapshot`, which runs inside a view update and must not start work.
    func observe(_ queries: some Publisher<String, Never>) {
        queryObserver = queries.sink { [weak self] query in self?.search(query) }
    }

    func stop() {
        queryObserver = nil
        cancel()
    }

    func search(_ rawQuery: String) {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            cancel()
            return
        }
        guard query != self.query else { return }
        self.query = query
        enqueue()
    }

    /// Re-runs the visible query, for when a different index has been swapped in.
    func refresh() {
        guard !query.isEmpty else { return }
        enqueue()
    }

    func cancel() {
        revision &+= 1
        pending = nil
        query = ""
        results = []
        state = .idle
    }

    private func enqueue() {
        revision &+= 1
        state = .searching
        pending = (query, revision)
        guard worker == nil else { return }
        worker = Task { [weak self] in await self?.run() }
    }

    private func run() async {
        while let request = pending {
            pending = nil
            let found = await searchOperation(request.query)
            guard revision == request.revision, query == request.query else { continue }
            results = found
            state = .ready
        }
        worker = nil
    }
}
