import AppKit
import SwiftUI

enum PaletteMode: Equatable, Identifiable {
    case launcher
    case clipboard
    case calculatorHistory
    case emoji
    case updates
    case plugin(PluginID)

    var id: String {
        switch self {
        case .launcher: return "launcher"
        case .clipboard: return "clipboard"
        case .calculatorHistory: return "calculator-history"
        case .emoji: return "emoji"
        case .updates: return "updates"
        case .plugin(let id): return "plugin:" + id.rawValue
        }
    }
    var pluginID: PluginID? {
        guard case .plugin(let id) = self else { return nil }
        return id
    }
    var title: String {
        switch self {
        case .launcher: return "Apps"
        case .clipboard: return "Clipboard"
        case .calculatorHistory: return "Calculator History"
        case .emoji: return "Emoji & Symbols"
        case .updates: return "Software Update"
        case .plugin: return "Plugin"
        }
    }
    var systemImage: String {
        switch self {
        case .launcher: return "magnifyingglass"
        case .clipboard: return "doc.on.doc"
        case .calculatorHistory: return "plus.forwardslash.minus"
        case .emoji: return "face.smiling"
        case .updates: return "arrow.down.circle"
        case .plugin: return "puzzlepiece.extension"
        }
    }
    /// The Tab cycle's stops, in order. The single source of truth for both the key handling and the
    /// header glyph, so the affordance can't promise a loop the keys don't perform. Every mode left
    /// out is a sub-screen reached from the launcher and keeps its back chevron.
    static let cycle: [PaletteMode] = [.launcher, .clipboard, .emoji]

    var placeholder: String {
        switch self {
        case .launcher: return "Search for apps and commands…"
        case .clipboard: return "Type to filter entries…"
        case .calculatorHistory: return "Do math, convert units, or search your past calculations…"
        case .emoji: return "Search emoji and symbols…"
        case .updates: return "Software Update"
        case .plugin: return "Search plugin results…"
        }
    }
}

/// The app a paste will land in, resolved once per palette show so the footer pill and menu rows can name it without re-reading `NSWorkspace` on every render.
struct PasteTarget: Equatable {
    let name: String
    /// Bundle path for `IconCache` — nil for a target with no on-disk bundle.
    let iconPath: String?

    init(name: String, iconPath: String?) {
        self.name = name
        self.iconPath = iconPath
    }

    init?(app: NSRunningApplication?) {
        guard let app, let name = app.localizedName else { return nil }
        self.name = name
        iconPath = app.bundleURL?.path
    }

    var pasteTitle: String { "Paste to \(name)" }
}

/// A destructive action awaiting an in-palette yes/no, rendered by `RootPaletteView` as a centered
/// overlay instead of a system dialog. The default highlight is always Cancel: every confirmed
/// action is one ↵ away in the palette, and a reflexive second ↵ must never be the confirmation.
struct PaletteConfirmation {
    let title: String
    let message: String
    let actionTitle: String
    /// Tints the action red. Selection defaults to Cancel either way.
    var isDestructive = true
    var onCancel: (() -> Void)? = nil
    let onConfirm: () -> Void
}

/// View-model shared between the panel's SwiftUI tree and the coordinator.
@MainActor
final class PaletteViewModel: ObservableObject {
    @Published var mode: PaletteMode = .launcher {
        didSet {
            guard oldValue != mode else { return }
            clipboardFilter = .all
            onModeChanged?(oldValue, mode)
        }
    }
    @Published var query: String = ""
    @Published var selection: Int = 0
    /// Changes every time the palette is shown so the search field can re-focus.
    @Published var focusToken = UUID()
    /// Changes only when `prepare` resets the palette, so the lists snap their scroll to the top even when query/mode were already at their defaults (`focusToken` can't serve: it bumps on every reopen, which must preserve a within-timeout scroll).
    @Published var resetToken = UUID()
    /// Changes when an action reorders the list under the selection (pinning a clip lifts it into the Pinned section), so the list scrolls the highlight back into view.
    @Published var followToken = UUID()
    /// Bumped by `PalettePanel` when ⌘. arrives in the clipboard. AppKit binds that chord to `cancelOperation:` alongside Escape, so the field editor consumes it and `onKeyPress(keys: ["."])` never fires — see docs/palette.md. `RootPaletteView` observes the token and resolves the row from the current results, so which row gets pinned still comes from one place.
    @Published var pinChordToken = UUID()
    /// Bumped by `PalettePanel` when Shift-Tab arrives. AppKit routes it to the field editor's `insertBacktab:`, which walks the key-view loop and lands focus on the header's mode-glyph button, so `onKeyPress` never fires and the search field loses first responder — see docs/palette.md.
    @Published var backTabToken = UUID()
    /// The clipboard list's type filter. Reset to `.all` on every `prepare` and on any mode change: a filter left on from last time would silently hide history the user came back for.
    @Published var clipboardFilter: ClipboardFilter = .all
    /// The app a paste would land in, mirrored from `PaletteWindowController.previousApp` on every show. Deliberately *not* cleared by `prepare` — pop-to-root resets the screen, not the paste target.
    @Published var pasteTarget: PasteTarget?
    /// A pending in-palette yes/no. While set, the overlay owns ↵ / Esc / ←→ and typing is frozen through the same mechanism as an open footer menu.
    private var resolvingConfirmation = false
    @Published var confirmation: PaletteConfirmation? {
        didSet { if !resolvingConfirmation { oldValue?.onCancel?() } }
    }

    func resolveConfirmation(_ confirmed: Bool) {
        guard let pending = confirmation else { return }
        resolvingConfirmation = true
        confirmation = nil
        resolvingConfirmation = false
        if confirmed { pending.onConfirm() } else { pending.onCancel?() }
    }
    /// Gates the mouse-hover highlight: true only while the pointer is physically moving (armed on `.mouseMoved`, disarmed on any `.keyDown` in `PalettePanel.sendEvent`). Plain, not `@Published` — read at hover time, never drives a re-render.
    var hoverHighlightArmed = false
    /// True while a footer popover menu (⌘K Actions or the app menu) is open, so `PalettePanel.sendEvent` swallows text-editing keystrokes the field editor would otherwise consume — the query must stay frozen while a menu owns the keyboard (matches Raycast). Plain, not `@Published` — read at event time, mirrored from the view's menu state.
    var menuOpen = false { didSet { onMenuOpenChanged?(menuOpen) } }
    /// True only while the Actions menu can consume printable keys for title matching; confirmations and the app menu still freeze arbitrary typing.
    var menuTypeaheadEnabled = false
    @Published private(set) var menuTypeaheadQuery = ""
    private var menuTypeaheadBuffer = PaletteMenuTypeaheadBuffer()
    /// Fired when `menuOpen` flips so `PalettePanel` can hide/show the search field's caret while it keeps first-responder status (no focus swap, so the placeholder never reflows).
    var onMenuOpenChanged: ((Bool) -> Void)?
    var onModeChanged: ((PaletteMode, PaletteMode) -> Void)?

    func appendMenuTypeahead(_ characters: String, at now: Date = Date()) {
        menuTypeaheadBuffer.append(characters, at: now)
        menuTypeaheadQuery = menuTypeaheadBuffer.query
    }

    func deleteLastMenuTypeaheadCharacter() {
        menuTypeaheadBuffer.deleteLast()
        menuTypeaheadQuery = menuTypeaheadBuffer.query
    }

    func resetMenuTypeahead() {
        menuTypeaheadBuffer.reset()
        menuTypeaheadQuery = ""
    }

    func prepare(mode: PaletteMode) {
        self.mode = mode
        query = ""
        selection = 0
        clipboardFilter = .all
        hoverHighlightArmed = false
        menuOpen = false
        menuTypeaheadEnabled = false
        resetMenuTypeahead()
        confirmation = nil
        focusToken = UUID()
        resetToken = UUID()
    }
}

/// Single owner of every long-lived manager. Wired up once from the app delegate.
@MainActor
final class AppCore: ObservableObject {
    static let shared = AppCore()

    let launcherRanking: LauncherRankingStore
    let appIndex: AppIndex
    let customCommands = CustomCommandStore()
    let resourceMonitor = AppResourceMonitor()
    let settingsSync = SettingsSyncManager()
    let clipboardStore = ClipboardStore()
    let clipboardManager: ClipboardManager
    let clipboardTextIndexer: ClipboardTextIndexer
    let clipboardSemanticSearch: ClipboardSemanticSearch
    let textReplacements: TextReplacementStore
    let textReplacementManager: TextReplacementManager
    let hotKeys = HotKeyManager()
    let hyperKeyTap = HyperKeyTap()
    let permissions = PermissionsMonitor()
    let settings = AppSettings()
    let favorites = FavoritesStore()
    let visibility = VisibilityStore()
    let aliases = AliasStore()
    let calcHistory = CalculatorHistoryStore()
    let currencyRates = CurrencyRateStore()
    let emojiIndex = EmojiIndex()
    let sfSymbols = SFSymbolStore()
    let frequentEmoji = FrequentEmojiStore()
    let runningApps = RunningAppsMonitor()
    let backgroundTasks = BackgroundTaskStore()
    let palette = PaletteViewModel()
    let plugins = PluginRegistry()
    let worldClock = WorldClockStore()
    let dashboardWidgets = DashboardWidgetsStore()
    let calendarSchedule = CalendarScheduleStore()
    let appleShortcuts = AppleShortcutsStore()
    let navigation = NavigationStore()
    let menuSearch = NavigationStore()
    let dashboardWeather = DashboardWeatherStore()
    let uptime = UptimeStore()
    let dashboardMusic = DashboardMusicStore()
    let dashboardDeviceBattery = DashboardDeviceBatteryStore()
    let dashboardFileInfo = DashboardFileInfoStore()
    let killProcess = KillProcessManager()
    let fileIndexer = FileIndexer()
    lazy var fileSearch = FileSearchSession(index: fileIndexer.index)
    let openRouter = OpenRouterStore()
    let localAI = LocalAIStore()
    let selectedTextCapture = SelectedTextCapture()
    let selectionTools: SelectionToolsManager
    var extensionPasteTarget: NSRunningApplication? { windowController.previousApp }
    lazy var extensionKeepAwake = ExtensionKeepAwake(tasks: backgroundTasks)
    lazy var extensions = ExtensionManager(clipboardStore: clipboardStore, keepAwake: extensionKeepAwake)
    lazy var extensionCoordinator = ExtensionCoordinator(core: self)
    let translate = TranslateManager()
    lazy var raycastStore = RaycastStoreController(core: self)
    lazy var quickTranslate = QuickTranslateController(
        manager: translate, hotKeys: hotKeys,
        align: { [weak self] source, target in
            guard let self else { throw CancellationError() }
            return try await TranslationAlignmentClient.align(source: source, target: target, router: self.openRouter)
        },
        replaceSelection: { [weak self] original, pid, text in
            self?.replaceSelection(original: original, pid: pid, with: text)
        })
    let aiChat: AIChatStore
    let aiCommands: AICommandStore
    var aiCommandCaptureTask: Task<Void, Never>?
    var aiCommandCleanupTask: Task<Bool, Never>?
    var aiCommandRecoveryTasks: [UUID: Task<Void, Never>] = [:]
    let quicklinks = QuicklinkStore()
    let quicklinkManager: QuicklinkManager
    let windowMover = WindowMover()
    lazy var screenshot = ScreenshotManager(hotKeys: hotKeys)
    let updates = UpdateStore()
    let hud = CommandHUD()


    private lazy var windowController = PaletteWindowController(core: self)
    private lazy var quickClipboard = QuickClipboardController(store: clipboardStore, hotKeys: hotKeys)
    /// The open Quick Clipboard menu came from typing "@@", so further typing closes it.
    private var typedQuickClipboard = false
    lazy var quickAIChat: QuickAIChatController = {
        let controller = QuickAIChatController(chat: aiChat, router: openRouter) { [weak self] in
            self?.showSettings(plugin: .aiChat)
        }
        controller.attach = { [weak self] pasteboard, imagesOverText in
            self?.attachAIChatContent(from: pasteboard, imagesOverText: imagesOverText) ?? false
        }
        return controller
    }()
    private lazy var auxWindows = AuxWindowController { [weak self] in
        self?.syncActivationPolicy()
    }

    private init() {
        let launcherRanking = LauncherRankingStore()
        self.launcherRanking = launcherRanking
        appIndex = AppIndex(ranking: launcherRanking, aliases: aliases)
        clipboardManager = ClipboardManager(store: clipboardStore, settings: settings)
        clipboardTextIndexer = ClipboardTextIndexer(store: clipboardStore)
        clipboardSemanticSearch = ClipboardSemanticSearch(store: clipboardStore)
        let textReplacements = TextReplacementStore()
        self.textReplacements = textReplacements
        textReplacementManager = TextReplacementManager(store: textReplacements)
        selectionTools = SelectionToolsManager()
        aiChat = AIChatStore(openRouter: openRouter, localAI: localAI)
        aiCommands = AICommandStore(legacyRouting: openRouter.legacyRouting)
        quicklinkManager = QuicklinkManager(store: quicklinks)
        textReplacementManager.expandReplacement = { [weak textReplacements] source in
            guard let textReplacements else { return source }
            let context = Self.dynamicTemplateContext(snippets: textReplacements.snippets)
            return DynamicTemplate.expand(source, context: context).text
        }
        textReplacementManager.quickClipboardTriggerEnabled = settings.clipboardTypedTrigger
        settings.onClipboardTypedTriggerChanged = { [weak self] in
            guard let self else { return }
            textReplacementManager.quickClipboardTriggerEnabled = settings.clipboardTypedTrigger
        }
        textReplacementManager.onQuickClipboardTrigger = { [weak self] count in
            self?.showTypedQuickClipboard(deletingTyped: count)
        }
        textReplacementManager.onQuickClipboardInterrupted = { [weak self] in
            guard let self, typedQuickClipboard, quickClipboard.isVisible else { return }
            typedQuickClipboard = false
            quickClipboard.dismiss()
        }
        quicklinkManager.contextProvider = { [weak textReplacements] in
            Self.dynamicTemplateContext(snippets: textReplacements?.snippets ?? [])
        }
        for registration in BuiltInPlugins.registrations(core: self) {
            plugins.register(registration)
        }
        palette.onModeChanged = { [weak self] oldMode, newMode in
            if let id = oldMode.pluginID { self?.plugins.deactivatePaletteScreen(id) }
            if let id = newMode.pluginID { self?.plugins.activatePaletteScreen(id) }
        }
        settings.onDockVisibilityChanged = { [weak self] in
            self?.syncActivationPolicy()
        }
    }

    private static func dynamicTemplateContext(snippets: [Snippet]) -> DynamicTemplateContext {
        let pasteboardText = NSPasteboard.general.string(forType: .string) ?? ""
        return DynamicTemplateContext(
            clipboardHistory: pasteboardText.isEmpty ? [] : [pasteboardText],
            snippets: Dictionary(snippets.map { ($0.name.lowercased(), $0.content) }, uniquingKeysWith: { first, _ in first }))
    }

    func start() {
        resourceMonitor.start()
        // AppKit's default tooltip delay is ~2–3s; shorten it (in ms) so palette tooltips appear promptly. Registration domain — never overrides a user default.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 250])
        syncActivationPolicy()

        clipboardStore.maxAge = settings.clipboardRetention.maxAge
        clipboardTextIndexer.start(enabled: settings.clipboardTextSearch)
        let textRemoval = clipboardStore.onItemRemoved
        let textClear = clipboardStore.onHistoryCleared
        clipboardStore.onItemRemoved = { [weak self] id in
            textRemoval?(id)
            self?.clipboardSemanticSearch.remove(id)
        }
        clipboardStore.onHistoryCleared = { [weak self] in
            textClear?()
            self?.clipboardSemanticSearch.clear()
        }
        clipboardStore.onHistoryChanged = { [weak self] in self?.clipboardSemanticSearch.historyDidChange() }
        clipboardSemanticSearch.onApplyMatches = { [weak self] query, ids in
            guard let self else { return }
            let previous = clipboardStore.search(palette.query, filter: palette.clipboardFilter)
            let selected = previous.indices.contains(palette.selection) ? previous[palette.selection].id : nil
            clipboardStore.setSemanticMatches(query: query, ids: ids)
            guard palette.mode == .clipboard else { return }
            let updated = clipboardStore.search(palette.query, filter: palette.clipboardFilter)
            if let selected, let position = updated.firstIndex(where: { $0.id == selected }) {
                palette.selection = position
            } else {
                palette.selection = min(palette.selection, max(0, updated.count - 1))
            }
        }
        clipboardSemanticSearch.start()
        appIndex.start(settings: settings)
        menuSearch.onResultsChanged = { [weak self] results in
            self?.appIndex.setMenuItems(results.map { result in
                AppEntry(id: result.id, name: result.title, url: URL(fileURLWithPath: "/"), bundleID: nil,
                    kind: .command, symbolImage: "menubar.rectangle", iconFilePath: result.bundlePath,
                    detailLabel: result.appName + " · " + result.subtitle,
                    alternateNames: [result.subtitle])
            })
        }
        plugins.onCommandsChanged = { [weak self] commands in
            self?.appIndex.setPluginCommands(commands)
            self?.syncSuppressedShortcuts()
        }
        visibility.onChange = { [weak self] in self?.syncSuppressedShortcuts() }
        for entry in plugins.initiallyHiddenLauncherCommands {
            let key = "plugin.command.visibility-initialized." + entry.id
            guard !UserDefaults.standard.bool(forKey: key) else { continue }
            visibility.setItemVisible(false, for: entry)
            UserDefaults.standard.set(true, forKey: key)
        }
        appIndex.setPluginCommands(plugins.launcherCommands)
        customCommands.onChange = { [weak self] _ in
            self?.plugins.reloadDynamicCommands(for: .commands)
        }
        aiCommands.onChange = { [weak self] _ in
            self?.plugins.reloadDynamicCommands(for: .aiChat)
        }
        quicklinks.onChange = { [weak self] in
            QuicklinkManager.invalidateOpenerCache()
            self?.plugins.reloadDynamicCommands(for: .quicklinks)
        }
        textReplacements.onSnippetsChanged = { [weak self] in
            self?.plugins.reloadDynamicCommands(for: .textReplacement)
        }
        appleShortcuts.onChange = { [weak self] in
            self?.plugins.reloadDynamicCommands(for: .appleShortcuts)
        }
        // Each argument step reuses the same field, so the prompt has to start empty.
        quicklinkManager.onStepAdvanced = { [weak self] in
            self?.palette.query = ""
            self?.palette.selection = 0
        }
        Task { await appIndex.refresh() }
        plugins.start()
        localAI.refresh()

        // Selected-text actions borrow the pasteboard only as a last resort; keep that transient copy and restore out of history.
        selectedTextCapture.suspendClipboardCapture = { [weak self] in
            self?.clipboardManager.beginSuppressingCapture()
        }
        selectedTextCapture.resumeClipboardCapture = { [weak self] in
            self?.clipboardManager.endSuppressingCapture()
        }

        openRouter.onCredentialsChanged = { [weak self] in self?.aiChat.stop() }
        aiChat.onRequestStarted = { [weak self] sessionID, sessionTitle in
            guard let self else { return UUID() }
            // The conversation names the row and the status is the subtitle, so several finished
            // AI rows can be told apart at a glance.
            return self.backgroundTasks.begin(
                title: sessionTitle, detail: AIChatEngine.waitingStatus,
                systemImage: "sparkles",
                onOpen: { [weak self] in
                    guard let self else { return }
                    if quickAIChat.owns(sessionID) { showQuickAIChat() }
                    else { openAIChat(sessionID: sessionID) }
                },
                onCancel: { [weak self] in self?.aiChat.stop() })
        }
        aiChat.onRequestFinished = { [weak self] taskID, sessionID, succeeded, detail in
            guard let self else { return }
            // The row exists to carry a reply the user walked away from. Landing in front of them,
            // in that very conversation, is the reply being read — there is nothing to come back to.
            if quickAIChat.isVisible && quickAIChat.owns(sessionID) {
                backgroundTasks.discard(id: taskID)
                return
            }
            if succeeded {
                backgroundTasks.complete(id: taskID, detail: detail)
            } else {
                backgroundTasks.fail(id: taskID, detail: detail)
            }
        }
        aiChat.onRequestCancelled = { [weak self] taskID in
            self?.backgroundTasks.discard(id: taskID)
        }

        // Terminate through NSApp so applicationWillTerminate still runs (Hyper Key remap cleanup) before the relaunch helper brings the new build up.
        updates.terminateForRelaunch = { NSApp.terminate(nil) }
        updates.start()
        // One place, both halves: the located coordinates are where the weather is read, and the
        // zone the forecast names for them is what the clock runs on.
        dashboardWeather.onResolveTimeZone = { [weak self] identifier in
            self?.dashboardWidgets.setClockTimeZoneIdentifier(identifier)
        }
        // A no-op until the weather question has been answered with a yes.
        dashboardWeather.start()
        uptime.start()
        permissions.start()

        hotKeys.onTogglePalette = { [weak self] in self?.togglePalette() }
        hotKeys.onRunPluginAction = { [weak self] action in self?.plugins.perform(action) }
        hotKeys.onRunCustomCommand = { [weak self] id in self?.runCustomCommand(id: id) }
        hotKeys.onRunBuiltInCommand = { [weak self] id in self?.runCommand(id) }
        hotKeys.onRunQuicklink = { [weak self] id in self?.runQuicklink(id: id) }
        hotKeys.onRunAICommand = { [weak self] id in self?.runAICommand(id: id) }
        syncSuppressedShortcuts()
        hotKeys.start(
            pluginActions: plugins.shortcutActions,
            defaultPluginShortcuts: plugins.defaultShortcutActions,
            defaultAICommandShortcuts: AIChatPlugin.defaultCommandShortcuts(includesShift: settings.hyperKeyIncludesShift),
            customCommandIDs: Set(customCommands.commands.map(\.id)),
            quicklinkIDs: Set(quicklinks.quicklinks.map(\.id)),
            aiCommandIDs: Set(aiCommands.commands.map(\.id)))
        settingsSync.start(core: self) { [weak self] in
            guard let self else { return }
            AIChatPlugin.migrateSpellingShortcut(hotKeys: hotKeys)
            AIChatPlugin.migrateOpenShortcut(hotKeys: hotKeys)
        }
        // Deliberately keeps running while `hotKeys.recordingAction` pauses Carbon: the recorder relies on the tap's rewritten flags to capture Hyper shortcuts.
        hyperKeyTap.claimsCombo = { [weak self] in self?.hotKeys.claimsHyperCombo($0) ?? true }
        hyperKeyTap.start(settings: settings)

        // First launch has no palette hotkey bound and shows nothing but the menu-bar icon; guide the user once. Marker is written at show-time so it stays one-time even if they Cmd-Q mid-flow.
        if !OnboardingState.hasOnboarded {
            OnboardingState.markShown()
            showOnboarding()
        } else {
            // Somebody already past the wizard gets the weather question on the first launch after
            // it existed, and never again whatever they answer.
            presentWeatherConsentIfNeeded()
        }
    }

    /// A row unchecked in Settings ▸ Shortcuts is off everywhere: an action is silenced once every launcher row that carries it is hidden.
    private func syncSuppressedShortcuts() {
        let hidden = visibility.hiddenItemKeys
        var suppressed = Set<String>()
        var shown = Set<String>()
        for key in hidden {
            suppressed.insert(HotKeyAction.app(bundleID: key).defaultsKey)
            suppressed.insert(HotKeyAction.settingsPane(bundleID: key).defaultsKey)
            if let id = CommandID(rawValue: key) { suppressed.insert(HotKeyAction.builtInCommand(id).defaultsKey) }
        }
        for entry in plugins.launcherCommands {
            guard let key = entry.hotKeyAction?.defaultsKey else { continue }
            if hidden.contains(entry.preferenceKey) { suppressed.insert(key) } else { shown.insert(key) }
        }
        hotKeys.setSuppressedKeys(suppressed.subtracting(shown))
    }

    // MARK: - Palette control

    /// The one way any feature asks a yes/no: an in-palette overlay, never a system dialog. Shows
    /// the palette first when the request came from a global hotkey with the panel closed.
    func confirmInPalette(_ confirmation: PaletteConfirmation) {
        if !windowController.isVisible {
            showPalette(mode: palette.mode, restoreAnyMode: true)
        }
        palette.confirmation = confirmation
    }

    func togglePalette() {
        if windowController.isVisible, palette.mode == .launcher {
            hidePalette()
        } else {
            showPalette(mode: .launcher, restoreAnyMode: true)
        }
    }

    func toggleClipboard() {
        if windowController.isVisible, palette.mode == .clipboard {
            hidePalette()
        } else {
            showPalette(mode: .clipboard)
        }
    }

    func toggleQuickClipboard() {
        typedQuickClipboard = false
        if quickClipboard.isVisible {
            quickClipboard.dismiss(restoringFocus: true)
            return
        }
        guard !screenshot.isCapturing else { return }
        let mouse = NSEvent.mouseLocation
        if windowController.isVisible {
            hidePalette(restoreFocus: true)
            quickClipboard.show(anchor: QuickClipboardAnchor.request(application: windowController.previousApp, mouse: mouse), application: windowController.previousApp, paste: { [weak self] item in
                guard let self else { return }
                if !windowController.paste(item, store: clipboardStore) {
                    windowController.restorePasteFocus()
                    clipboardPasteFailed()
                }
            }, restoreFocus: { [weak self] in self?.windowController.restorePasteFocus() },
                openHistory: { [weak self] in self?.openClipboardFromQuickHistory() })
            return
        }
        let targetApp = NSWorkspace.shared.frontmostApplication
        let targetWindow = NSApp.keyWindow
        let targetResponder = targetWindow?.firstResponder
        let restore: () -> Void = { [weak targetWindow, weak targetResponder] in
            if targetApp?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
                let targetWindow, targetWindow.isVisible {
                targetWindow.makeKeyAndOrderFront(nil)
                targetWindow.makeFirstResponder(targetResponder)
            } else {
                targetApp?.activate()
            }
        }
        quickClipboard.show(anchor: QuickClipboardAnchor.request(application: targetApp, mouse: mouse), application: targetApp, paste: { [weak self] item in
            guard let self else { return }
            restore()
            guard let targetApp, !targetApp.isTerminated,
                Paster.paste(item, store: clipboardStore, previousApp: targetApp) else {
                clipboardPasteFailed()
                return
            }
        }, restoreFocus: restore, openHistory: { [weak self] in self?.openClipboardFromQuickHistory() })
    }

    /// "@@" typed into another app's text field: the menu opens at the caret and a paste replaces the trigger.
    private func showTypedQuickClipboard(deletingTyped count: Int) {
        guard let targetApp = NSWorkspace.shared.frontmostApplication,
            targetApp.processIdentifier != ProcessInfo.processInfo.processIdentifier,
            !screenshot.isCapturing, !quickClipboard.isVisible else { return }
        typedQuickClipboard = true
        quickClipboard.show(anchor: QuickClipboardAnchor.request(application: targetApp, mouse: NSEvent.mouseLocation), application: targetApp, paste: { [weak self] item in
            guard let self else { return }
            typedQuickClipboard = false
            guard !targetApp.isTerminated else {
                clipboardPasteFailed()
                return
            }
            // Paster's ⌘V lands after a short delay, so the deletions posted now reach the field first.
            if Paster.paste(item, store: clipboardStore, previousApp: targetApp) {
                textReplacementManager.deleteTypedTrigger(count)
            } else {
                clipboardPasteFailed()
            }
        }, restoreFocus: { [weak self] in
            self?.typedQuickClipboard = false
            targetApp.activate()
        }, openHistory: { [weak self] in self?.openClipboardFromQuickHistory() })
    }

    private func openClipboardFromQuickHistory() {
        palette.prepare(mode: .clipboard)
        showPalette(mode: .clipboard)
    }

    private func clipboardPasteFailed() {
        hud.show(title: "Unable to Paste", symbol: "exclamationmark.triangle", isNoOp: true)
    }

    func toggleEmoji() {
        if windowController.isVisible, palette.mode == .emoji {
            hidePalette()
        } else {
            showPalette(mode: .emoji)
        }
    }

    func toggleQuickAIChat() {
        if quickAIChat.isKeyWindow { quickAIChat.hide() }
        else { showQuickAIChat() }
    }

    func showQuickAIChat(sessionID: UUID? = nil) {
        let target = isPaletteShowing ? windowController.previousApp : NSWorkspace.shared.frontmostApplication
        quickClipboard.dismiss(restoringFocus: false)
        if isPaletteShowing { hidePalette(restoreFocus: false) }
        if let sessionID { quickAIChat.openSession(sessionID) }
        quickAIChat.show(previousApplication: target)
    }

    /// Shows the palette, honoring Pop to Root Search: a reopen within the timeout restores the pre-close state — any mode for the generic summon (`restoreAnyMode`), else only when the preserved mode already matches the requested one.
    func showPalette(mode: PaletteMode, restoreAnyMode: Bool = false) {
        quickTranslate.dismiss(cancelWork: true)
        quickClipboard.dismiss(restoringFocus: true)
        let preserved = windowController.consumePreservedState()
        if !(preserved && (restoreAnyMode || palette.mode == mode)) {
            palette.prepare(mode: mode)
        }
        windowController.show()
        if let id = palette.mode.pluginID { plugins.activatePaletteScreen(id) }
        if palette.mode == .launcher {
            // Re-scan on open so an app uninstalled since the last scan drops out of the launcher.
            Task { await appIndex.refresh() }
            // Here rather than only in the card's own poll: with nothing reporting a level the card
            // isn't rendered, so it would never run to notice a device that has since connected.
            dashboardDeviceBattery.refresh()
            refreshDashboardFileInfo()
        }
    }

    func hidePalette(restoreFocus: Bool = true) {
        if let id = palette.mode.pluginID { plugins.deactivatePaletteScreen(id) }
        windowController.hide(restoreFocus: restoreFocus)
    }

    /// Dock-icon / reopen always summons the launcher, even when Settings or another auxiliary window is already open.
    func handleReopen() {
        showPalette(mode: .launcher, restoreAnyMode: true)
    }

    /// The Dock preference is the idle policy; auxiliary windows temporarily require regular-app activation for native layering and focus.
    private func syncActivationPolicy() {
        let policy: NSApplication.ActivationPolicy =
            settings.showInDock || auxWindows.hasOpenWindows ? .regular : .accessory
        NSApp.setActivationPolicy(policy)
    }

    /// Settings runs in its own window (the SwiftUI `Settings` scene is unreliable for accessory apps). A fresh window mounts directly on `tab` (no first-frame flicker); an already-open one is switched in place.
    func showSettings(tab: SettingsTab = .general) {
        showSettings(destination: .system(tab))
    }

    func showSettings(plugin id: PluginID) {
        showSettings(destination: .plugin(id))
    }

    func showSettings(destination: SettingsDestination) {
        let isNew = auxWindows.show(
            id: "settings", title: "Settings",
            size: CGSize(
                width: Theme.Size.settingsWindowWidth,
                height: Theme.Size.settingsWindowHeight),
            seamlessTitleBar: true
        ) {
            SettingsRootView(core: self, initialDestination: destination)
                .environmentObject(self.appIndex)
                .environmentObject(self.visibility)
                .environmentObject(self.aliases)
                .environmentObject(self.customCommands)
                .environmentObject(self.aiCommands)
                .environmentObject(self.plugins)
                .environmentObject(self.settingsSync)
        }
        if !isNew {
            NotificationCenter.default.post(
                name: .spotterSelectSettingsDestination, object: destination)
        }
    }

    func showAbout() {
        showSettings(tab: .about)
    }

    /// Launcher-first update flow: stay in the shared palette while the same store and installer used by Settings drive every state.
    func showUpdates() {
        palette.prepare(mode: .updates)
        Task { await updates.checkNow(source: .paletteOpen) }
    }

    func performUpdatePrimaryAction() {
        guard updates.presentation.primaryTitle(at: palette.selection) != nil else { return }
        switch updates.presentation.action(at: palette.selection) {
        case .upgrade:
            guard let release = updates.availableRelease else { return }
            if release.zipAssetURL != nil { Task { await updates.installAvailableUpdate() } }
            else { NSWorkspace.shared.open(release.pageURL) }
        case .check:
            Task { await updates.checkNow(source: .paletteAction) }
        }
    }

    /// Native plugin workspaces share AppCore's auxiliary-window owner instead of creating plugin-specific window singletons.
    @discardableResult
    func showPluginWindow<Content: View>(
        id: String, title: String, size: CGSize, resizable: Bool = false,
        floating: Bool = false, transparent: Bool = false, minimumSize: CGSize? = nil,
        closeButtonOnly: Bool = false, hidesStandardButtons: Bool = false,
        clearsInitialFocus: Bool = false, contentExtendsIntoTitleBar: Bool = false,
        movableByBackground: Bool = true, frameAutosaveName: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> Bool {
        resourceMonitor.record()
        return auxWindows.show(
            id: "plugin." + id, title: title, size: size, seamlessTitleBar: true,
            resizable: resizable, floating: floating, transparent: transparent,
            minimumSize: minimumSize, closeButtonOnly: closeButtonOnly,
            hidesStandardButtons: hidesStandardButtons,
            clearsInitialFocus: clearsInitialFocus,
            contentExtendsIntoTitleBar: contentExtendsIntoTitleBar,
            movableByBackground: movableByBackground,
            frameAutosaveName: frameAutosaveName
        ) {
            content()
                .environmentObject(self)
                .environmentObject(self.plugins)
        }
    }

    /// Closes Settings, About and every plugin workspace — used before a capture so Spotter's own
    /// windows cannot end up in the shot.
    func closeAuxiliaryWindows() {
        quickTranslate.dismiss(cancelWork: true)
        quickClipboard.dismiss(restoringFocus: true, animated: false)
        quickAIChat.hide(restoreFocus: false, animated: false)
        auxWindows.closeAll()
    }

    func closePluginWindow(id: String) {
        auxWindows.close(id: "plugin." + id)
    }

    func isPluginWindowShowing(id: String) -> Bool {
        auxWindows.isShowing(id: "plugin." + id)
    }

    var previousApplication: NSRunningApplication? { windowController.previousApp }
    /// Whether the palette panel is on screen — window commands need it to pick their target app.
    var isPaletteShowing: Bool { windowController.isVisible }

    /// The observable half of the above, for views that must go quiet when the palette leaves the
    /// screen. Hiding orders the panel out rather than tearing the hosting view down, so SwiftUI's
    /// own `onDisappear` never fires and a timeline or poll inside the tree would otherwise run
    /// forever behind a closed launcher.
    @Published private(set) var isPaletteVisible = false

    /// `PaletteWindowController` is the only writer: it is the one choke point every summon and
    /// every dismissal passes through, including the click-away that never reaches `hidePalette`.
    func paletteVisibilityDidChange(to visible: Bool) {
        guard isPaletteVisible != visible else { return }
        isPaletteVisible = visible
        clipboardSemanticSearch.search(visible && palette.mode == .clipboard ? palette.query : "")
        if visible {
            menuSearch.prepare(.menus, target: previousApplication)
            menuSearch.refresh()
        } else {
            menuSearch.prepare(.menus, target: nil)
        }
        if !visible { backgroundTasks.dismissSeenCompletions() }
        if !visible, let id = palette.mode.pluginID { plugins.deactivatePaletteScreen(id) }
        // The section's CPU/memory readings poll `ps`; a hidden palette must not keep sampling.
        if visible, settings.visibleLauncherSections.contains(.activeApps) {
            runningApps.startUsageSampling()
        } else if !visible {
            runningApps.stopUsageSampling()
        }
    }

    /// The first-run wizard: palette shortcut, then Accessibility. Also re-runnable from Settings.
    func showOnboarding() {
        auxWindows.show(
            id: "onboarding", title: "Welcome to Spotter",
            size: OnboardingView.windowSize, seamlessTitleBar: true
        ) {
            OnboardingView()
        }
    }

    /// Final onboarding step: close the wizard and drop straight into the launcher — unless the one
    /// weather question is still unanswered, in which case it is asked first and the launcher opens
    /// behind it once it is.
    func finishOnboarding() {
        auxWindows.close(id: "onboarding")
        guard !presentWeatherConsentIfNeeded(thenShowLauncher: true) else { return }
        showPalette(mode: .launcher)
    }

    // MARK: - Actions invoked from the palette UI

    func launch(_ app: AppEntry, searchQuery: String? = nil) {
        if app.isMenuBarItem {
            guard let result = menuSearch.results.first(where: { $0.id == app.id }) else { return }
            hidePalette(restoreFocus: false)
            NavigationReader.activateMenu(result)
            return
        }
        if let searchQuery {
            launcherRanking.record(itemKey: app.preferenceKey, query: searchQuery)
        }
        // Commands dispatch before the palette hides: mode-switching commands keep it open.
        if app.kind == .command {
            if let id = CustomCommand.id(fromEntryID: app.id) {
                runCustomCommand(id: id)
            } else {
                runCommand(app)
            }
            return
        }
        hidePalette(restoreFocus: false)
        switch app.kind {
        case .application:
            AppLauncher.launch(app.url)
        case .systemSettings:
            guard let bundleID = app.bundleID else { return }
            AppLauncher.openSettingsPane(bundleID: bundleID)
        case .command:
            break  // handled above
        }
    }

    func resetRanking(for app: AppEntry) {
        launcherRanking.reset(itemKey: app.preferenceKey)
    }

    // MARK: - Custom commands

    @discardableResult
    func addCustomCommand(_ draft: CustomCommand) throws -> CustomCommand {
        try customCommands.add(draft)
    }

    func updateCustomCommand(_ draft: CustomCommand) throws {
        try customCommands.update(draft)
    }

    func deleteCustomCommand(id: UUID) {
        guard let command = customCommands.command(id: id) else { return }
        removeCustomCommandReferences(ids: [id], entryIDs: [command.entryID])
        customCommands.remove(id: id)
    }

    @discardableResult
    func replaceCustomCommands(_ commands: [CustomCommand]) -> Int {
        let previous = Dictionary(uniqueKeysWithValues: customCommands.commands.map { ($0.id, $0) })
        let count = customCommands.replace(with: commands)
        let liveIDs = Set(customCommands.commands.map(\.id))
        let removed = Set(previous.keys).subtracting(liveIDs)
        let removedEntryIDs = Set(removed.compactMap { previous[$0]?.entryID })
        removeCustomCommandReferences(ids: removed, entryIDs: removedEntryIDs)
        return count
    }

    // MARK: - AI commands

    @discardableResult
    func addAICommand(_ draft: AICommand) throws -> AICommand {
        try aiCommands.add(draft)
    }

    func updateAICommand(_ draft: AICommand) throws {
        try aiCommands.update(draft)
    }

    func deleteAICommand(id: UUID) {
        guard let command = aiCommands.command(id: id), !command.isBuiltIn else { return }
        removeAICommandReferences(ids: [id], entryIDs: [command.entryID])
        aiCommands.remove(id: id)
    }

    @discardableResult
    func replaceAICommands(_ commands: [AICommand], legacyRouting: AILegacyRouting? = nil) -> Int {
        let previous = Dictionary(uniqueKeysWithValues: aiCommands.commands.map { ($0.id, $0) })
        let count = aiCommands.replace(with: commands, legacyRouting: legacyRouting)
        let liveIDs = Set(aiCommands.commands.map(\.id))
        let removed = Set(previous.keys).subtracting(liveIDs)
        let removedEntryIDs = Set(removed.compactMap { previous[$0]?.entryID })
        removeAICommandReferences(ids: removed, entryIDs: removedEntryIDs)
        return count
    }

    private func removeAICommandReferences(ids: Set<UUID>, entryIDs: Set<String>) {
        for id in ids {
            let action = HotKeyAction.aiCommand(id: id)
            if hotKeys.recordingAction == action { hotKeys.recordingAction = nil }
            hotKeys.setShortcut(nil, for: action)
        }
        favorites.remove(keys: entryIDs)
        visibility.removeItemKeys(entryIDs)
        aliases.removeKeys(entryIDs)
        for entryID in entryIDs {
            launcherRanking.reset(itemKey: entryID)
        }
    }

    /// The one funnel for both palette activation and the command's global hotkey, so the confirmation gate can't be bypassed by either.
    func runCustomCommand(id: UUID) {
        guard let command = customCommands.command(id: id)
        else { return }
        if command.requiresConfirmation {
            confirmInPalette(
                PaletteConfirmation(
                    title: command.name,
                    message: "Are you sure you want to run this command?",
                    actionTitle: "Run",
                    isDestructive: false
                ) { [weak self] in
                    self?.executeCustomCommand(command)
                })
            return
        }
        executeCustomCommand(command)
    }

    private func executeCustomCommand(_ command: CustomCommand) {
        if isPaletteShowing { hidePalette(restoreFocus: true) }
        Task {
            let outcome = await ShellCommandRunner.run(
                command.command, loadingShellEnvironment: command.loadsShellEnvironment)
            guard outcome != .success else {
                hud.show(title: "\(command.name) Finished", symbol: "checkmark.circle")
                return
            }
            AppLog.error("custom-commands", "“\(command.name)” failed: \(outcome)")
            self.presentCustomCommandFailure(command: command, outcome: outcome)
        }
    }

    private func removeCustomCommandReferences(ids: Set<UUID>, entryIDs: Set<String>) {
        for id in ids {
            let action = HotKeyAction.customCommand(id: id)
            if hotKeys.recordingAction == action { hotKeys.recordingAction = nil }
            hotKeys.setShortcut(nil, for: action)
        }
        favorites.remove(keys: entryIDs)
        visibility.removeItemKeys(entryIDs)
        aliases.removeKeys(entryIDs)
        for entryID in entryIDs {
            launcherRanking.reset(itemKey: entryID)
        }
    }

    private func presentCustomCommandFailure(
        command: CustomCommand, outcome: ShellCommandOutcome
    ) {
        let message: String
        // `127` is the shell's "command not found", so an alias or function that only exists in the user's config lands here.
        var suggestsShellEnvironment = false
        switch outcome {
        case .success:
            return
        case .launchFailure(let detail):
            message = "The shell could not be started.\n\n\(detail)"
        case .nonZeroExit(let status, let stderr):
            suggestsShellEnvironment = status == 127 && !command.loadsShellEnvironment
            message =
                "The command exited with status \(status)."
                + (stderr.map { "\n\n" + $0 } ?? "")
                + (suggestsShellEnvironment
                    ? "\n\nIf this is a shell alias or function, turn on Load Shell Environment for "
                        + "this command." : "")
        }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "“\(command.name)” Failed"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        if suggestsShellEnvironment { alert.addButton(withTitle: "Open Settings…") }
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        showSettings(plugin: .commands)
    }

    /// Quits the app behind an entry; a no-op (palette stays put) when it isn't running.
    func quit(_ app: AppEntry) {
        guard app.kind == .application, let bundleID = app.bundleID else { return }
        // Unlike `launch`, nothing here takes focus on its own — hand it back to where the user was, unless that's the app now on its way out.
        let quittingPreviousApp = windowController.previousApp?.bundleIdentifier == bundleID
        guard AppLauncher.quit(bundleID: bundleID) else { return }
        hidePalette(restoreFocus: !quittingPreviousApp)
    }

    /// Quit All: the one action whose blast radius reaches outside Spotter, so it confirms first. The target list is resolved once and both counted and terminated, so the set the user approves is the set that quits.
    private func quitAllApps() {
        let targets = AppLauncher.quitAllTargets()
        guard !targets.isEmpty else { return }
        confirmInPalette(
            PaletteConfirmation(
                title: targets.count == 1
                    ? "Quit 1 application?" : "Quit \(targets.count) applications?",
                message: "Applications with unsaved changes will ask you to save.",
                actionTitle: "Quit All"
            ) { [weak self] in
                self?.hidePalette(restoreFocus: false)
                for app in targets { app.terminate() }
            })
    }

    private func runCommand(_ entry: AppEntry) {
        if plugins.performCommand(entry, query: palette.mode == .launcher ? palette.query : "") { return }
        guard let command = CommandRegistry.command(for: entry) else { return }
        runCommand(command)
    }

    /// The one dispatch for Spotter's own built-in commands — a launcher row and a global shortcut bound to the same command both land here.
    func runCommand(_ command: CommandID) {
        switch command {
        case .calculatorHistory:
            showPalette(mode: .calculatorHistory)
        case .checkForUpdates:
            showUpdates()
        case .exportSettings:
            hidePalette(restoreFocus: false)
            BackupActions.exportSettings()
        case .importSettings:
            hidePalette(restoreFocus: false)
            BackupActions.importSettings()
        case .settings:
            hidePalette(restoreFocus: false)
            showSettings()
        case .about, .version:
            hidePalette(restoreFocus: false)
            showAbout()
        case .quitAllApps:
            // Hide before confirming: the palette is a floating panel and would sit above the alert.
            hidePalette(restoreFocus: false)
            quitAllApps()
        case .quit:
            NSApp.terminate(nil)
        }
    }

    /// Enter on the inline calculator card: copy the answer, remember the calculation, dismiss.
    func copyCalculatorResult(_ result: CalcResult) {
        guard case .value(let display, let copyText) = result.payload else { return }
        calcHistory.record(expression: result.expression, result: display)
        hidePalette(restoreFocus: false)
        Paster.copyPlainText(copyText)
    }

    /// ⌘↵ in the Quick Translate bubble: write the translation over the selection it came from.
    /// `AppCore` owns both surfaces, which is why the orchestration lives here rather than letting
    /// Translate reach into AI Chat's replacement machinery. The target is captured synchronously,
    /// on the keypress, because its paste-only path invalidates itself on any later key or click.
    func replaceSelection(original: String, pid: pid_t, with text: String) {
        let target: AISelectionReplacement
        do { target = try AISelectionReplacement.capture(text: original, pid: pid) }
        catch {
            AppLog.error("translate", "Selection replacement refused: \(error.localizedDescription)")
            hud.show(title: error.localizedDescription, symbol: "exclamationmark.triangle", isNoOp: true)
            return
        }
        Task { @MainActor [weak self] in
            do {
                try await target.replaceDirectly(with: text) { [weak self] in
                    guard let self, case .success(let current) = await selectedTextCapture.capture(),
                          current.source.processIdentifier == pid else { return nil }
                    return current.text
                }
            } catch {
                AppLog.error("translate", "Selection replacement failed: \(target.diagnosticSummary)")
                self?.hud.show(title: error.localizedDescription, symbol: "exclamationmark.triangle", isNoOp: true)
            }
        }
    }

    /// Plugin inline answers are copied but never added to calculator history.
    func copyPluginQueryResult(_ result: PluginQueryResult) {
        hidePalette(restoreFocus: false)
        Paster.copyPlainText(result.copyText)
    }

    /// Enter on a Calculator History row: re-copy the stored answer (no re-record).
    func copyHistoryEntry(_ entry: CalcHistoryEntry) {
        hidePalette(restoreFocus: false)
        Paster.copyPlainText(entry.result.replacingOccurrences(of: ",", with: ""))
    }

    func copyHistoryExpression(_ entry: CalcHistoryEntry) {
        hidePalette(restoreFocus: false)
        Paster.copyPlainText(entry.expression)
    }

    func showInFinder(_ app: AppEntry) {
        hidePalette(restoreFocus: false)
        AppLauncher.showInFinder(app.url)
    }

    func paste(_ item: ClipboardItem) {
        hidePalette(restoreFocus: false)
        // A successful write promotes the item to the head of its section; follow it so any preserved (pop-to-root) or open clipboard state highlights the row that moved.
        if windowController.paste(item, store: clipboardStore) {
            selectClip(item)
        } else {
            clipboardPasteFailed()
        }
    }

    func pasteKeepingWindowOpen(_ item: ClipboardItem) {
        if windowController.pasteKeepingWindowOpen(item, store: clipboardStore) {
            selectClip(item)
        } else {
            clipboardPasteFailed()
        }
    }

    func copyToClipboard(_ item: ClipboardItem) {
        hidePalette(restoreFocus: false)
        if Paster.copy(item, store: clipboardStore) {
            selectClip(item)
        } else {
            hud.show(title: "Unable to Copy", symbol: "exclamationmark.triangle", isNoOp: true)
        }
    }

    func revealClipboardItem(_ item: ClipboardItem) {
        let urls = item.kind == .files ? item.fileURLs : clipboardStore.imageURL(for: item).map { [$0] } ?? []
        guard !urls.isEmpty else { return }
        hidePalette(restoreFocus: false)
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// Pin or unpin a clipboard entry: the row jumps into (or out of) the Pinned section at the top, so the selection and the scroll follow it.
    func togglePinnedClip(_ item: ClipboardItem) {
        clipboardStore.togglePinned(item)
        selectClip(item)
        palette.followToken = UUID()
    }

    func confirmDeleteClip(_ item: ClipboardItem) {
        confirmInPalette(
            PaletteConfirmation(
                title: "Delete Clipboard Entry?",
                message: "This item will be permanently removed from clipboard history.",
                actionTitle: "Delete"
            ) { [weak self] in
                self?.clipboardStore.remove(item)
            })
    }

    func confirmClearClipboardHistory() {
        guard !clipboardStore.items.isEmpty else { return }
        confirmInPalette(
            PaletteConfirmation(
                title: "Delete All Clipboard Entries?",
                message: "Pinned entries and the complete clipboard history will be permanently deleted.",
                actionTitle: "Delete All"
            ) { [weak self] in
                self?.clipboardStore.clearAll()
            })
    }

    /// Put the selection on `item`'s row in the list as currently filtered — pinned rows hold the top, so a row that moved isn't always index 0.
    private func selectClip(_ item: ClipboardItem) {
        palette.selection =
            clipboardStore.rowIndex(
                of: item, in: palette.query, filter: palette.clipboardFilter) ?? 0
    }

    // MARK: - Emoji actions (frequency is tallied on the base glyph; the configured tone is applied at copy time)

    func pasteEmoji(_ entry: EmojiEntry) {
        frequentEmoji.record(entry.glyph)
        hidePalette(restoreFocus: false)
        windowController.pasteString(entry.display(tone: settings.emojiSkinTone))
    }

    func copyEmoji(_ entry: EmojiEntry) {
        frequentEmoji.record(entry.glyph)
        hidePalette(restoreFocus: false)
        Paster.copyString(entry.display(tone: settings.emojiSkinTone))
    }

    func pasteEmojiKeepingWindowOpen(_ entry: EmojiEntry) {
        frequentEmoji.record(entry.glyph)
        windowController.pasteStringKeepingWindowOpen(entry.display(tone: settings.emojiSkinTone))
    }
}
