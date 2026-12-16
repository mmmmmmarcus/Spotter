import Foundation

/// Owns all global shortcut bindings: persistence, Carbon registration (via `HotKeyCenter`), conflict lookup, and dispatch.
@MainActor
final class HotKeyManager: ObservableObject {
    var onTogglePalette: (() -> Void)?
    var onRunPluginAction: ((PluginActionKey) -> Void)?
    var onRunCustomCommand: ((UUID) -> Void)?
    var onRunBuiltInCommand: ((CommandID) -> Void)?
    var onRunQuicklink: ((UUID) -> Void)?
    var onRunAICommand: ((UUID) -> Void)?

    /// The recorder currently capturing keystrokes, or `nil`; keeping this as plain app state makes recorders glitch-free, and any active recorder pauses both engines so the shortcut being typed can't fire the binding it's replacing.
    @Published var recordingAction: HotKeyAction? {
        didSet {
            guard recordingAction != oldValue else { return }
            center.isPaused = recordingAction != nil
            doubleTapMonitor.isPaused = recordingAction != nil
        }
    }

    /// The second engine: Carbon can't register a modifier-only shortcut, so double-taps are recognized by an event tap instead.
    let doubleTapMonitor = DoubleTapMonitor()

    private let center = HotKeyCenter()
    private var doubleTaps: [DoubleTapModifier: HotKeyAction] = [:]
    private let boundKey = "boundAppBundleIDs"
    private let boundPaneKey = "boundPaneBundleIDs"
    private let boundCustomCommandKey = "boundCustomCommandIDs"
    private let boundQuicklinkKey = "boundQuicklinkIDs"
    private let boundAICommandKey = "boundAICommandIDs"

    private var pluginActions: [PluginActionKey] = []
    /// `defaultsKey`s of actions whose every row is unchecked in Settings ▸ Shortcuts: the binding stays saved but nothing fires until the row is checked again.
    private var suppressedKeys: Set<String> = []

    func start(
        pluginActions: [PluginActionKey],
        defaultPluginShortcuts: [(PluginActionKey, KeyShortcut)] = [],
        defaultAICommandShortcuts: [(UUID, KeyShortcut)] = [],
        customCommandIDs: Set<UUID>,
        quicklinkIDs: Set<UUID>,
        aiCommandIDs: Set<UUID>
    ) {
        self.pluginActions = pluginActions
        seedDefaultShortcuts(
            defaultPluginShortcuts.map { (.plugin($0.0), $0.1) }
                + defaultAICommandShortcuts.map { (.aiCommand(id: $0.0), $0.1) })
        register(.togglePalette)
        register(.togglePaletteBackup)
        for action in pluginActions { register(.plugin(action)) }
        for bundleID in boundBundleIDs { register(.app(bundleID: bundleID)) }
        for bundleID in boundPaneBundleIDs { register(.settingsPane(bundleID: bundleID)) }
        let stale = Set(boundCustomCommandIDs).subtracting(customCommandIDs)
        for id in stale {
            UserDefaults.standard.removeObject(forKey: HotKeyAction.customCommand(id: id).defaultsKey)
        }
        let live = Set(boundCustomCommandIDs).intersection(customCommandIDs)
        persistBoundCustomCommandIDs(live)
        for id in live { register(.customCommand(id: id)) }
        // Fixed and fully known at launch, so unlike the per-item bindings below these need no index.
        for id in CommandID.allCases { register(.builtInCommand(id)) }
        let staleLinks = Set(boundQuicklinkIDs).subtracting(quicklinkIDs)
        for id in staleLinks {
            UserDefaults.standard.removeObject(forKey: HotKeyAction.quicklink(id: id).defaultsKey)
        }
        let liveLinks = Set(boundQuicklinkIDs).intersection(quicklinkIDs)
        persistBoundQuicklinkIDs(liveLinks)
        for id in liveLinks { register(.quicklink(id: id)) }
        let staleCommands = Set(boundAICommandIDs).subtracting(aiCommandIDs)
        for id in staleCommands {
            UserDefaults.standard.removeObject(forKey: HotKeyAction.aiCommand(id: id).defaultsKey)
        }
        persistBoundAICommandIDs(Set(boundAICommandIDs).intersection(aiCommandIDs))
        // Every live command, not just the indexed ones: the two shipped commands' bindings predate
        // this index and live under their historical keys. `register` no-ops without a saved shortcut.
        for id in aiCommandIDs { register(.aiCommand(id: id)) }

        doubleTapMonitor.onDoubleTap = { [weak self] modifier in
            guard let self, let action = doubleTaps[modifier] else { return }
            perform(action)
        }
        doubleTapMonitor.start()
        syncDoubleTaps()
    }

    /// Removed extension commands lose their live binding but keep the saved shortcut for reinstalls.
    func refreshPluginActions(_ actions: [PluginActionKey]) {
        let removed = Set(pluginActions).subtracting(actions)
        for key in removed {
            let action = HotKeyAction.plugin(key)
            center.unregister(id: action.defaultsKey)
            if recordingAction == action { recordingAction = nil }
        }
        pluginActions = actions
        for key in actions { register(.plugin(key)) }
        syncDoubleTaps()
    }

    /// Releases the Carbon key of a newly suppressed action, so the combo reaches other apps, and restores one that came back.
    func setSuppressedKeys(_ keys: Set<String>) {
        let changed = keys.symmetricDifference(suppressedKeys)
        guard !changed.isEmpty else { return }
        suppressedKeys = keys
        for action in candidateActions where changed.contains(action.defaultsKey) {
            center.unregister(id: action.defaultsKey)
            register(action)
        }
        syncDoubleTaps()
    }

    /// Seeds a shipped default once. The marker distinguishes a deliberate later unbind from a fresh install.
    private func seedDefaultShortcuts(_ defaults: [(HotKeyAction, KeyShortcut)]) {
        for (action, shortcut) in defaults {
            let marker = "hotkey.default-seeded." + action.defaultsKey
            guard UserDefaults.standard.object(forKey: marker) == nil else { continue }
            defer { UserDefaults.standard.set(true, forKey: marker) }
            guard UserDefaults.standard.object(forKey: action.defaultsKey) == nil else { continue }
            guard conflictOwner(of: shortcut, excluding: action) == nil else { continue }
            setShortcut(shortcut, for: action)
        }
    }

    /// Bundle IDs that currently have a per-app hotkey — lets `start()` know which records to load and lets launcher rows show keycaps.
    var boundBundleIDs: [String] {
        UserDefaults.standard.stringArray(forKey: boundKey) ?? []
    }

    /// Settings-pane bundle IDs with a hotkey — same role as `boundBundleIDs`, own namespace.
    var boundPaneBundleIDs: [String] {
        UserDefaults.standard.stringArray(forKey: boundPaneKey) ?? []
    }

    /// Custom-command UUIDs with a Carbon binding, indexed separately so startup can re-register them.
    var boundCustomCommandIDs: [UUID] {
        (UserDefaults.standard.stringArray(forKey: boundCustomCommandKey) ?? [])
            .compactMap(UUID.init(uuidString:))
    }

    /// Claims a bare system key for as long as a short-lived surface is on screen — the screenshot
    /// preview's Return. It is not a user binding: nothing persists, it never reaches Settings or a
    /// conflict check, and the caller must release it. Carbon consumes the key while it is held, so
    /// hold it only while the surface is actually visible.
    func holdTransientKey(id: String, shortcut: KeyShortcut, onKeyDown: @escaping () -> Void) {
        center.register(id: "transient." + id, shortcut: shortcut, onKeyDown: onKeyDown)
    }

    /// Whether a Hyper combo belongs to Spotter: a live binding, or any combo while a recorder is capturing (an unbound combo is exactly what it records).
    func claimsHyperCombo(_ shortcut: KeyShortcut) -> Bool {
        recordingAction != nil || center.claims(shortcut)
    }

    func releaseTransientKey(id: String) {
        center.unregister(id: "transient." + id)
    }

    func shortcut(for action: HotKeyAction) -> KeyShortcut? {
        binding(for: action)?.shortcut
    }

    /// A combo decodes from the bare legacy `KeyShortcut` record, so existing `KeyboardShortcuts_*` values and old backups still load; a double-tap has its own shape.
    func binding(for action: HotKeyAction) -> HotKeyBinding? {
        // The stored value is a JSON *string* (a legacy package format); anything else reads as unbound.
        guard
            let json = UserDefaults.standard.string(forKey: action.defaultsKey),
            let data = json.data(using: .utf8)
        else { return nil }
        return try? JSONDecoder().decode(HotKeyBinding.self, from: data)
    }

    func setShortcut(_ shortcut: KeyShortcut?, for action: HotKeyAction) {
        setBinding(shortcut.map(HotKeyBinding.combo), for: action)
    }

    /// Persists (or clears, when `nil`) the binding, swaps the live registration, and publishes so the launcher and recorders re-render.
    func setBinding(_ binding: HotKeyBinding?, for action: HotKeyAction) {
        objectWillChange.send()
        let previous = self.binding(for: action)
        if let binding,
            let data = try? JSONEncoder().encode(binding),
            let json = String(data: data, encoding: .utf8)
        {
            UserDefaults.standard.set(json, forKey: action.defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: action.defaultsKey)
        }
        // Unregister unconditionally: the previous binding may have been a combo even when the new one isn't.
        center.unregister(id: action.defaultsKey)
        register(action)

        switch action {
        case .app(let bundleID):
            var set = Set(boundBundleIDs)
            if binding == nil { set.remove(bundleID) } else { set.insert(bundleID) }
            UserDefaults.standard.set(Array(set), forKey: boundKey)
        case .settingsPane(let bundleID):
            var set = Set(boundPaneBundleIDs)
            if binding == nil { set.remove(bundleID) } else { set.insert(bundleID) }
            UserDefaults.standard.set(Array(set), forKey: boundPaneKey)
        case .customCommand(let id):
            var set = Set(boundCustomCommandIDs)
            if binding == nil { set.remove(id) } else { set.insert(id) }
            persistBoundCustomCommandIDs(set)
        case .quicklink(let id):
            var set = Set(boundQuicklinkIDs)
            if binding == nil { set.remove(id) } else { set.insert(id) }
            persistBoundQuicklinkIDs(set)
        case .aiCommand(let id):
            var set = Set(boundAICommandIDs)
            if binding == nil { set.remove(id) } else { set.insert(id) }
            persistBoundAICommandIDs(set)
        case .togglePalette, .togglePaletteBackup, .plugin, .builtInCommand:
            break
        }
        // A rebuild re-decodes every action; only a double-tap entering or leaving changes the map.
        if previous?.doubleTapModifier != nil || binding?.doubleTapModifier != nil {
            syncDoubleTaps()
        }
    }

    func conflictOwner(of shortcut: KeyShortcut, excluding action: HotKeyAction) -> String? {
        conflictOwner(of: .combo(shortcut), excluding: action)
    }

    /// The display name of whatever else `binding` is bound to (or `nil` if free), driving the recorder's "Used by …" message. Comparing whole bindings gives double-taps conflict detection on the same terms as combos.
    func conflictOwner(of binding: HotKeyBinding, excluding action: HotKeyAction) -> String? {
        for candidate in candidateActions
        where candidate != action && self.binding(for: candidate) == binding {
            return displayName(of: candidate)
        }
        return nil
    }

    /// Every action that could currently hold a binding — the search space for conflicts and for rebuilding the double-tap map.
    private var candidateActions: [HotKeyAction] {
        var actions: [HotKeyAction] = [.togglePalette, .togglePaletteBackup]
        actions += pluginActions.map(HotKeyAction.plugin)
        actions += boundBundleIDs.map { .app(bundleID: $0) }
        actions += boundPaneBundleIDs.map { .settingsPane(bundleID: $0) }
        actions += boundCustomCommandIDs.map { .customCommand(id: $0) }
        actions += CommandID.allCases.map { .builtInCommand($0) }
        actions += boundQuicklinkIDs.map { .quicklink(id: $0) }
        // The shipped AI commands are always candidates: their bindings predate the index, so being
        // absent from it means nothing.
        actions += Set(boundAICommandIDs).union(AIBuiltInCommand.allCases.map(\.id))
            .map { .aiCommand(id: $0) }
        return actions
    }

    /// Rebuilt wholesale rather than patched, so the map can't drift from what's on disk. Conflict detection keeps it one action per modifier.
    private func syncDoubleTaps() {
        var map: [DoubleTapModifier: HotKeyAction] = [:]
        for action in candidateActions where !suppressedKeys.contains(action.defaultsKey) {
            guard let modifier = binding(for: action)?.doubleTapModifier else { continue }
            map[modifier] = action
        }
        doubleTaps = map
        doubleTapMonitor.update(bound: Set(map.keys))
    }

    private func displayName(of action: HotKeyAction) -> String {
        switch action {
        case .togglePalette:
            return "App Launcher"
        case .togglePaletteBackup:
            return "App Launcher (Backup)"
        case .plugin(let action):
            return action.title
        case .app(let bundleID):
            let apps = AppCore.shared.appIndex.apps
            return apps.first { $0.kind == .application && $0.bundleID == bundleID }?.name
                ?? bundleID
        case .settingsPane(let bundleID):
            let apps = AppCore.shared.appIndex.apps
            return apps.first { $0.kind == .systemSettings && $0.bundleID == bundleID }?.name
                ?? bundleID
        case .customCommand(let id):
            return AppCore.shared.customCommands.command(id: id)?.name ?? "Custom Command"
        case .builtInCommand(let id):
            return id.name
        case .quicklink(let id):
            return AppCore.shared.quicklinks.quicklinks.first { $0.id == id }?.name ?? "Quicklink"
        case .aiCommand(let id):
            return AppCore.shared.aiCommands.command(id: id)?.name ?? "AI Command"
        }
    }

    private func register(_ action: HotKeyAction) {
        guard !suppressedKeys.contains(action.defaultsKey), let shortcut = shortcut(for: action) else { return }
        center.register(id: action.defaultsKey, shortcut: shortcut) { [weak self] in
            self?.perform(action)
        }
    }

    private func perform(_ action: HotKeyAction) {
        switch action {
        case .togglePalette, .togglePaletteBackup: onTogglePalette?()
        case .plugin(let action): onRunPluginAction?(action)
        case .app(let bundleID): AppLauncher.toggle(bundleID: bundleID)
        case .settingsPane(let bundleID): AppLauncher.openSettingsPane(bundleID: bundleID)
        case .customCommand(let id): onRunCustomCommand?(id)
        case .builtInCommand(let id): onRunBuiltInCommand?(id)
        case .quicklink(let id): onRunQuicklink?(id)
        case .aiCommand(let id): onRunAICommand?(id)
        }
    }

    private func persistBoundCustomCommandIDs(_ ids: Set<UUID>) {
        UserDefaults.standard.set(
            ids.map { $0.uuidString.lowercased() }.sorted(), forKey: boundCustomCommandKey)
    }

    /// Quicklink UUIDs with a binding, indexed like the custom-command set so startup can re-register them and a deleted quicklink's shortcut can be dropped.
    var boundQuicklinkIDs: [UUID] {
        (UserDefaults.standard.stringArray(forKey: boundQuicklinkKey) ?? [])
            .compactMap(UUID.init(uuidString:))
    }

    private func persistBoundQuicklinkIDs(_ ids: Set<UUID>) {
        UserDefaults.standard.set(
            ids.map { $0.uuidString.lowercased() }.sorted(), forKey: boundQuicklinkKey)
    }

    /// AI command UUIDs with a binding, indexed like the quicklink set so a deleted command's
    /// shortcut can be dropped at the next launch.
    var boundAICommandIDs: [UUID] {
        (UserDefaults.standard.stringArray(forKey: boundAICommandKey) ?? [])
            .compactMap(UUID.init(uuidString:))
    }

    private func persistBoundAICommandIDs(_ ids: Set<UUID>) {
        UserDefaults.standard.set(
            ids.map { $0.uuidString.lowercased() }.sorted(), forKey: boundAICommandKey)
    }
}
