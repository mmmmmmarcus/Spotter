import Combine
import Foundation

/// Keeps the native settings backup hot in the folder the user chose, including one in iCloud Drive.
@MainActor
final class SettingsSyncManager: ObservableObject {
    private enum Key {
        static let filePath = "settings-sync.file-path"
        static let enabled = "settings-sync.enabled"
    }

    /// The user chooses the folder; this is the name Spotter gives the file inside it. The stored
    /// setting stays the full path, so a setup made when the picker asked for a file keeps using
    /// exactly that file — the folder is simply read back off the path it already holds.
    static let fileName = "Spotter Settings.json"

    @Published private(set) var fileURL: URL?
    @Published private(set) var isEnabled: Bool
    @Published private(set) var isWorking = false
    @Published private(set) var lastSyncedAt: Date?
    @Published private(set) var errorMessage: String?

    private weak var core: AppCore?
    private let defaults: UserDefaults
    private let io = CoordinatedFileIO()
    private var revision = CoordinatedFileRevision()
    private var watcher: CoordinatedFileWatcher?
    private var cancellables: Set<AnyCancellable> = []
    private var workTask: Task<Void, Never>?
    private var pendingSave = false
    private var pendingReload = false
    private var savedSnapshot: Data?
    /// What this Mac and the file last agreed on; a reload applies only what the file changed since, so an unsaved local edit is not reverted.
    private var syncedBaseline: SettingsBackup?
    private var isConnecting = false
    private var connectionTask: Task<Void, Never>?
    private var hasStarted = false
    private var initialLoadCompleted: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let configuredURL = defaults.string(forKey: Key.filePath).map(URL.init(fileURLWithPath:))
        fileURL = configuredURL
        isEnabled = defaults.bool(forKey: Key.enabled) && configuredURL != nil
    }

    var statusText: String {
        if let errorMessage { return errorMessage }
        if isWorking { return "Syncing…" }
        guard isEnabled else { return fileURL == nil ? "Not configured" : "Paused" }
        guard let lastSyncedAt else { return "Waiting for the settings file…" }
        return "Up to date · " + lastSyncedAt.formatted(date: .omitted, time: .shortened)
    }

    func start(core: AppCore, afterInitialLoad: @escaping () -> Void = {}) {
        guard !hasStarted else { return }
        hasStarted = true
        initialLoadCompleted = afterInitialLoad
        self.core = core
        observeLocalChanges(core: core)
        if isEnabled {
            Task {
                if let fileURL { await io.invalidate(fileURL) }
                guard isEnabled else { finishInitialLoad(); return }
                startWatching()
                scheduleReload()
            }
        } else {
            finishInitialLoad()
        }
    }

    private func finishInitialLoad() {
        let completion = initialLoadCompleted
        initialLoadCompleted = nil
        completion?()
    }

    func connect(toFolder folder: URL) {
        let url = folder.standardizedFileURL.appending(path: Self.fileName)
        let previous = connectionTask
        previous?.cancel()
        connectionTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await connectNow(url)
        }
    }

    /// Turning sync off *is* disconnecting, so there is no separate Disconnect control: the watcher
    /// stops, the file presenter and its directory source are released, the recorded revision is
    /// dropped and the stored path goes with them. Nothing keeps a claim on a file the user has
    /// stepped away from.
    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        if enabled {
            // Only reachable from a path an older build left paused; the switch is disabled otherwise.
            guard fileURL != nil else { return }
            isEnabled = true
            defaults.set(true, forKey: Key.enabled)
            errorMessage = nil
            Task {
                if let fileURL { await io.invalidate(fileURL) }
                guard isEnabled else { return }
                startWatching()
                scheduleReload()
            }
        } else {
            connectionTask?.cancel()
            stopWatching()
            fileURL = nil
            isEnabled = false
            revision = CoordinatedFileRevision()
            lastSyncedAt = nil
            errorMessage = nil
            defaults.removeObject(forKey: Key.filePath)
            defaults.removeObject(forKey: Key.enabled)
            finishInitialLoad()
        }
    }

    /// Join the settings file already in the chosen folder, or write a new one there. Only a read
    /// that fails *because nothing is there* may create: every other failure means the file may well
    /// exist and simply cannot be reached right now, and creating over it would destroy it.
    private func connectNow(_ url: URL) async {
        isConnecting = true
        stopWatching()
        await workTask?.value
        defer {
            isConnecting = false
            isWorking = false
            if isEnabled {
                startWatching()
                scheduleReload()
            }
        }
        isWorking = true
        errorMessage = nil
        do {
            let data = try await io.read(from: url)
            try await join(url: url, data: data)
        } catch is CancellationError {
        } catch {
            if Self.isMissingFile(error) {
                await create(at: url)
            } else {
                errorMessage = "Couldn’t connect: " + error.localizedDescription
                AppLog.error("settings-sync", "Couldn’t connect: " + error.localizedDescription)
            }
        }
        isWorking = false
    }

    private func join(url: URL, data: Data) async throws {
        let backup = try await SettingsBackup.decodedOffMain(data).withoutClipboard
        guard let core else { throw CocoaError(.userCancelled) }
        stopWatching()
        await workTask?.value
        try Task.checkCancellation()
        _ = await backup.apply(to: core, mode: .replace, notes: .exclude)
        let captured = try await capture(core: core)
        let effectiveData = captured.data
        try Task.checkCancellation()
        if effectiveData != data { try await io.write(effectiveData, to: url) }
        try Task.checkCancellation()
        let fingerprint = await CoordinatedFileRevision.fingerprint(effectiveData)
        try Task.checkCancellation()
        remember(captured)
        configure(url: url, revision: fingerprint)
        lastSyncedAt = Date()
    }

    private func create(at url: URL) async {
        guard let core else { return }
        do {
            stopWatching()
            await workTask?.value
            let captured = try await capture(core: core)
            let data = captured.data
            try await io.write(data, to: url)
            try Task.checkCancellation()
            let fingerprint = await CoordinatedFileRevision.fingerprint(data)
            try Task.checkCancellation()
            remember(captured)
            configure(url: url, revision: fingerprint)
            lastSyncedAt = Date()
        } catch is CancellationError {
        } catch {
            errorMessage = "Couldn’t create the sync file: " + error.localizedDescription
            AppLog.error(
                "settings-sync", "Couldn’t create the sync file: " + error.localizedDescription)
        }
    }

    /// "There is no file here" and "this file cannot be reached" are different answers, and only the
    /// first is a fact about the user's configuration. An unmounted volume, a permissions refusal or
    /// an iCloud item that has not materialized all read as unknown, which is treated as
    /// configured-and-unavailable: the setting is kept, the condition is reported, and the watcher
    /// tries again.
    private static func isMissingFile(_ error: Error) -> Bool {
        let error = error as NSError
        switch error.domain {
        case NSCocoaErrorDomain:
            return error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError
        case NSPOSIXErrorDomain:
            return error.code == Int(ENOENT)
        default:
            return false
        }
    }

    private func configure(url: URL, revision: CoordinatedFileRevision) {
        fileURL = url
        isEnabled = true
        self.revision = revision
        defaults.set(url.path, forKey: Key.filePath)
        defaults.set(true, forKey: Key.enabled)
        startWatching()
    }

    private func observeLocalChanges(core: AppCore) {
        let publishers: [AnyPublisher<Void, Never>] = [
            core.settings.objectWillChange.eraseToAnyPublisher(),
            core.hotKeys.objectWillChange.eraseToAnyPublisher(),
            core.customCommands.objectWillChange.eraseToAnyPublisher(),
            core.aiCommands.objectWillChange.eraseToAnyPublisher(),
            core.favorites.objectWillChange.eraseToAnyPublisher(),
            core.visibility.objectWillChange.eraseToAnyPublisher(),
            core.quicklinks.objectWillChange.eraseToAnyPublisher(),
            core.calcHistory.objectWillChange.eraseToAnyPublisher(),
            core.aiChat.$sessions.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            core.aiChat.$currentID.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            core.backgroundTasks.$syncTasks.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            core.frequentEmoji.objectWillChange.eraseToAnyPublisher(),
            core.launcherRanking.objectWillChange.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(publishers)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.scheduleSave() }
            .store(in: &cancellables)
        // Device-local defaults are not sync changes: an unchanged snapshot is never rewritten.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.scheduleSave() }
            .store(in: &cancellables)
    }

    private struct Capture {
        let backup: SettingsBackup
        let data: Data
    }

    /// The whole automatic snapshot. Clipboard history is not in it (owner decision, Dec 2026): its image bytes made every copy re-encode and upload a file of hundreds of MB.
    private func capture(core: AppCore) async throws -> Capture {
        let backup = SettingsBackup.gatherMetadata(from: core)
        let data = try await backup.encodedOffMain()
        try Task.checkCancellation()
        return Capture(backup: backup, data: data)
    }

    private func remember(_ captured: Capture) {
        savedSnapshot = captured.data
        syncedBaseline = captured.backup
    }

    private func scheduleSave() {
        guard isEnabled, fileURL != nil else { return }
        pendingSave = true
        startWork()
    }

    private func scheduleReload() {
        guard isEnabled, fileURL != nil else { return }
        pendingReload = true
        startWork()
    }

    private func startWork() {
        guard workTask == nil, !isConnecting else { return }
        workTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled, isEnabled, pendingReload || pendingSave {
                do {
                    try await Task.sleep(for: .milliseconds(pendingReload ? 250 : 600))
                } catch { break }
                if pendingReload {
                    pendingReload = false
                    await reloadNow()
                } else {
                    pendingSave = false
                    await saveNow()
                }
            }
            workTask = nil
            if isEnabled, pendingReload || pendingSave { startWork() }
        }
    }

    private func saveNow() async {
        guard let core, let fileURL, isEnabled else { return }
        do {
            let captured = try await capture(core: core)
            let data = captured.data
            guard data != savedSnapshot else { return }
            let fingerprint = await CoordinatedFileRevision.fingerprint(data)
            try Task.checkCancellation()
            if revision != fingerprint {
                isWorking = true
                defer { isWorking = false }
                try await io.write(data, to: fileURL)
                try Task.checkCancellation()
                revision = fingerprint
                lastSyncedAt = Date()
            }
            remember(captured)
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            errorMessage = "Couldn’t save settings: " + error.localizedDescription
            AppLog.error("settings-sync", "Couldn’t save settings: " + error.localizedDescription)
        }
    }

    private func reloadNow() async {
        guard let core, let fileURL, isEnabled else { return }
        // Startup migrations must follow the initial snapshot, or sync immediately restores old defaults.
        defer { if !Task.isCancelled { finishInitialLoad() } }
        do {
            guard let (fingerprint, backup) = try await readChangedFile(fileURL) else { return }
            let local = try await capture(core: core)
            let localRevision = await CoordinatedFileRevision.fingerprint(local.data)
            let hasUnsavedLocalChanges = savedSnapshot.map { $0 != local.data } ?? false
            // Without a baseline (launch, first join) the file is authoritative, as before.
            var remoteChanges = backup
            if let syncedBaseline { remoteChanges = try await backup.changes(comparedTo: syncedBaseline) }
            let changes = try await remoteChanges.changes(comparedTo: local.backup)
            try Task.checkCancellation()
            isWorking = true
            defer {
                isWorking = false
            }
            _ = await changes.apply(
                to: core, mode: .replace, notes: .exclude)
            try Task.checkCancellation()
            let effective = try await capture(core: core)
            let effectiveData = effective.data
            let effectiveDataRevision = await CoordinatedFileRevision.fingerprint(effectiveData)
            try Task.checkCancellation()
            // Do not fight an older writer when its missing fields leave our effective state unchanged.
            let shouldWrite = effectiveDataRevision != fingerprint
                && (effectiveDataRevision != localRevision || hasUnsavedLocalChanges)
            if shouldWrite { try await io.write(effectiveData, to: fileURL) }
            try Task.checkCancellation()
            revision = shouldWrite ? effectiveDataRevision : fingerprint
            remember(effective)
            lastSyncedAt = Date()
            errorMessage = nil
        } catch is CancellationError {
            await io.invalidate(fileURL)
        } catch {
            await io.invalidate(fileURL)
            errorMessage = "Couldn’t read settings: " + error.localizedDescription
            AppLog.error("settings-sync", "Couldn’t read settings: " + error.localizedDescription)
        }
    }

    /// The decoded file and its revision when it changed since this Mac last saw it; the raw bytes stay inside this call.
    private func readChangedFile(_ fileURL: URL) async throws -> (CoordinatedFileRevision, SettingsBackup)? {
        guard let data = try await io.readIfChanged(from: fileURL) else { return nil }
        try Task.checkCancellation()
        let fingerprint = await CoordinatedFileRevision.fingerprint(data)
        try Task.checkCancellation()
        guard revision != fingerprint else { return nil }
        return (fingerprint, try await SettingsBackup.decodedOffMain(data).withoutClipboard)
    }

    private func startWatching() {
        guard watcher == nil, let fileURL, isEnabled else { return }
        watcher = CoordinatedFileWatcher(url: fileURL) { [weak self] in
            self?.scheduleReload()
        }
    }

    private func stopWatching() {
        workTask?.cancel()
        pendingSave = false
        pendingReload = false
        savedSnapshot = nil
        syncedBaseline = nil
        watcher?.stop()
        watcher = nil
    }
}
