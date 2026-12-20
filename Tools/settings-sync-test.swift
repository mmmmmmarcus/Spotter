import Foundation

@main
struct SettingsSyncTests {
    static func main() async throws {
        var revision = CoordinatedFileRevision()
        let first = Data("first".utf8)
        let second = Data("second".utf8)
        precondition(!revision.isCurrent(first))
        revision.record(first)
        precondition(revision.isCurrent(first))
        precondition(!revision.isCurrent(second))

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("spotter-settings-sync-\(UUID().uuidString)", isDirectory: true)
        let file = directory.appendingPathComponent("Settings.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let io = CoordinatedFileIO()
        try await io.write(first, to: file)
        let firstRead = try await io.read(from: file)
        precondition(firstRead == first)
        try await io.write(second, to: file)
        let secondRead = try await io.read(from: file)
        precondition(secondRead == second)
        precondition(FileManager.default.fileExists(atPath: file.path))

        let noChange = try await io.readIfChanged(from: file)
        precondition(noChange == nil, "our own coordinated write must not be reread")
        try Data("sibling".utf8).write(to: directory.appendingPathComponent("Other.json"))
        let siblingChange = try await io.readIfChanged(from: file)
        precondition(siblingChange == nil, "sibling directory changes must not read the sync payload")
        try Data("SECOND".utf8).write(to: file, options: .atomic)
        let replaced = try await io.readIfChanged(from: file)
        precondition(replaced == Data("SECOND".utf8), "same-size atomic replacement must be detected")
        let repeated = try await io.readIfChanged(from: file)
        precondition(repeated == nil, "duplicate notifications must not reread the payload")
        try Data("third!".utf8).write(to: file)
        let edited = try await io.readIfChanged(from: file)
        precondition(edited == Data("third!".utf8), "in-place same-size changes must be detected")
        await io.invalidate(file)
        let retry = try await io.readIfChanged(from: file)
        precondition(retry != nil, "failed applies must be retryable")
        try FileManager.default.removeItem(at: file)
        do {
            _ = try await io.readIfChanged(from: file)
            preconditionFailure("missing file must report failure, not unchanged")
        } catch { }
        try await io.write(second, to: file)

        let changed = DispatchSemaphore(value: 0)
        let watcher = CoordinatedFileWatcher(url: file) { changed.signal() }
        try Data("external replacement".utf8).write(to: file, options: .atomic)
        let observed = await Task.detached {
            waitForChange(changed)
        }.value
        watcher.stop()
        precondition(observed)

        testFixtureCoversEveryField()
        testSettingsRoundTrip()
        testCredentialsRoundTrip()
        testOlderFileLeavesNewFieldsUnset()
        testUnknownFieldsAreIgnored()
        testRemovedPluginsAreIgnored()
        testEmptyObjectDecodesToAllUnset()
        testPluginShortcutVersions()
        testChatChoice()
        print("Settings Sync: ALL PASSED")
    }

    private static func testChatChoice() {
        var current = populatedSettings()
        current.aiRouting = nil
        precondition(current.chatChoice == AIModelChoice(model: "vendor/chat", effort: "high"),
            "a current snapshot carries its chat model and effort")
        current.openRouterChatEffort = nil
        precondition(current.chatChoice == AIModelChoice(model: "vendor/chat"), "a missing effort is the model's default")
        current.openRouterChatModel = nil
        precondition(current.chatChoice == nil, "a snapshot without a chat model leaves the local choice alone")
        current.aiRouting = AILegacyRouting(everydayModel: "", professionalModel: "vendor/work")
        precondition(current.chatChoice == nil, "an unset Everyday tier carries no chat choice")
        current.aiRouting = AILegacyRouting(everydayModel: "vendor/fast", everydayEffort: "low")
        precondition(current.chatChoice == AIModelChoice(model: "vendor/fast", effort: "low"),
            "a Jev-era snapshot maps its Everyday pair to the chat model")
    }

    private static func testPluginShortcutVersions() {
        let quick = "clipboard.quick-history"
        let history = "clipboard.open"
        let local: [String: String] = [quick: "ctrl+cmd+z", history: "custom"]
        func replacing(_ bindings: [String: String]?, known: [String]?) -> [String: String] {
            var result = local
            let ids = PluginShortcutSync.replacementIDs(
                knownActionIDs: known, bindingIDs: bindings.map { Array($0.keys) })
            for id in ids { result[id] = nil }
            for (id, value) in bindings ?? [:] { result[id] = value }
            return result
        }
        precondition(replacing([:], known: nil) == local,
            "legacy empty maps must not erase shortcuts the writer might not know")
        let legacy = replacing([history: "legacy"], known: nil)
        precondition(legacy[quick] == local[quick] && legacy[history] == "legacy",
            "legacy files still update explicit bindings while preserving new actions")
        precondition(replacing([:], known: [history]) == [quick: "ctrl+cmd+z"],
            "an older catalog can clear its own actions, not newer actions")
        precondition(replacing([:], known: [history, quick]).isEmpty,
            "a current writer must propagate intentional unbinding")
        precondition(replacing([quick: "custom-quick"], known: [history, quick]) == [quick: "custom-quick"],
            "a current writer can reassign the quick clipboard shortcut")
        precondition(replacing(nil, known: [history, quick]) == local,
            "a missing map remains non-destructive")
        precondition(PluginShortcutSync.replacementIDs(knownActionIDs: [], bindingIDs: [quick]) == [quick],
            "explicit bindings remain authoritative even with an incomplete catalog")
    }

    private static func waitForChange(_ semaphore: DispatchSemaphore) -> Bool {
        semaphore.wait(timeout: .now() + 3) == .success
    }

    // MARK: - Backup format

    /// Every field set to a distinguishable value, so a round trip that drops one is a failure and
    /// `testFixtureCoversEveryField` fails the moment a new field is added without one.
    private static func populatedSettings() -> SettingsBackupData {
        SettingsBackupData(
            clipboardRetentionDays: 30,
            clipboardDisabledApps: ["com.apple.Passwords"],
            clipboardTextSearch: true,
            launchAtLogin: true,
            hyperKey: "capsLock",
            hyperKeyIncludesShift: false,
            hyperKeyQuickPress: "escape",
            hyperKeyReplacesGlyph: true,
            emojiSkinTone: "medium",
            showInDock: true,
            popToRootSeconds: 15,
            searchScopes: ["/Applications"],
            openOnCursorScreen: false,
            launcherSectionOrder: ["favorites", "apps"],
            launcherHiddenSections: ["commands"],
            preferredTerminal: "iterm",
            remembersPalettePosition: true,
            lockInputToEnglish: true,
            openRouterAPIKey: "sk-or-test-key",
            openRouterDefinitionModel: "vendor/define",
            openRouterGrammarModel: "vendor/grammar",
            openRouterChatModel: "vendor/chat",
            openRouterChatEffort: "high",
            openRouterWebSearch: true,
            aiRouting: AILegacyRouting(everydayModel: "vendor/fast",
                professionalModel: "vendor/work", reasoningModel: "vendor/deep"),
            googleTranslationAPIKey: "google-test-key",
            googleTranslationEnabled: true,
            googleTranslationTargets: ["ja", "fr", "de"],
            translationProvider: "apple",
            updateAutoCheckEnabled: true,
            currencyRatesEnabled: true,
            dashboardWidgets: SettingsBackupData.DashboardWidgets(
                widgetOrder: ["clock", "weather"],
                calendarSourceIdentifier: "calendar-id",
                includesAllDayEvents: false,
                weatherEnabled: true,
                weatherUnit: "celsius"),
            settingsSyncMigrations: ["legacy-bundle.translate-shortcuts.v1"])
    }

    private static func populatedPluginPrefs() -> SettingsBackupPluginPrefs {
        SettingsBackupPluginPrefs(
            killProcess: SettingsBackupPluginPrefs.KillProcess(
                sort: "cpu", groupApps: true, searchPaths: false, searchPIDs: true,
                prioritizeApps: true, showPID: false, showPath: true, refreshSeconds: 3.5),
            screenshot: SettingsBackupPluginPrefs.Screenshot(
                roundedCorners: true, captureScale: "retina", fileFormat: "png",
                includesWindowShadow: false, hidesSpotterWindows: true, previewDuration: 4.5),
            selectionTools: SettingsBackupPluginPrefs.SelectionTools(
                definitionPrompt: "define this", grammarPrompt: "fix this"),
            windowManagement: SettingsBackupPluginPrefs.WindowManagement(
                gap: 8, cycleOnRepeat: true),
            note: SettingsBackupPluginPrefs.Note(
                windowTransparency: 0.25, autoWindowSizing: false, backgroundStyle: "linedPaper"),
            raycastExtensions: SettingsBackupPluginPrefs.RaycastExtensions(
                packageManager: "pnpm",
                appearances: ["github": SettingsBackupPluginPrefs.RaycastExtensions.Appearance(
                    symbol: "chevron.left.forwardslash.chevron.right", tint: "indigo")]),
            dashboardWidgets: SettingsBackupData.DashboardWidgets(
                widgetOrder: ["uptime"],
                calendarSourceIdentifier: "legacy",
                includesAllDayEvents: true,
                weatherEnabled: false,
                weatherUnit: "fahrenheit"))
    }

    /// Walks the fixtures with `Mirror` so adding a field to the format without adding it here fails
    /// the harness instead of silently going untested.
    private static func testFixtureCoversEveryField() {
        assertNoUnsetField(populatedSettings(), path: "SettingsBackupData")
        assertNoUnsetField(populatedPluginPrefs(), path: "SettingsBackupPluginPrefs")
    }

    private static func assertNoUnsetField(_ value: Any, path: String) {
        for child in Mirror(reflecting: value).children {
            let name = child.label ?? "?"
            guard let unwrapped = unwrap(child.value) else {
                fatalError("\(path).\(name) is unset in the round-trip fixture")
            }
            if String(reflecting: type(of: unwrapped)).contains("SettingsBackup") {
                assertNoUnsetField(unwrapped, path: "\(path).\(name)")
            }
        }
    }

    /// `Optional.none` reflects as an optional with no children; anything else is a real value.
    private static func unwrap(_ value: Any) -> Any? {
        let mirror = Mirror(reflecting: value)
        guard mirror.displayStyle == .optional else { return value }
        return mirror.children.first?.value
    }

    private static func testSettingsRoundTrip() {
        let settings = populatedSettings()
        let decodedSettings = try! decode(SettingsBackupData.self, from: encode(settings))
        precondition(
            encode(decodedSettings) == encode(settings),
            "a settings field did not survive encode → decode")
        precondition(decodedSettings.currencyRatesEnabled == true)
        precondition(decodedSettings.updateAutoCheckEnabled == true)
        precondition(decodedSettings.dashboardWidgets?.weatherEnabled == true)
        precondition(decodedSettings.dashboardWidgets?.weatherUnit == "celsius")

        let prefs = populatedPluginPrefs()
        let decodedPrefs = try! decode(SettingsBackupPluginPrefs.self, from: encode(prefs))
        precondition(
            encode(decodedPrefs) == encode(prefs),
            "a plugin preference did not survive encode → decode")
        precondition(decodedPrefs.note?.windowTransparency == 0.25)
        precondition(decodedPrefs.note?.backgroundStyle == "linedPaper")
        precondition(decodedSettings.clipboardTextSearch == true)
        let raycast = decodedPrefs.raycastExtensions
        precondition(raycast?.packageManager == "pnpm")
        precondition(raycast?.appearances?["github"]?.tint == "indigo")
        precondition(raycast?.appearances?["github"]?.symbol == "chevron.left.forwardslash.chevron.right")
    }

    /// The owner's explicit ask: both API keys and the translate target list must come back intact.
    private static func testCredentialsRoundTrip() {
        let decoded = try! decode(SettingsBackupData.self, from: encode(populatedSettings()))
        precondition(decoded.openRouterAPIKey == "sk-or-test-key")
        precondition(decoded.googleTranslationAPIKey == "google-test-key")
        precondition(decoded.googleTranslationTargets == ["ja", "fr", "de"])
        precondition(decoded.translationProvider == "apple", "the translation provider must round-trip")
    }

    /// A v3 file written before a field existed must decode, and that field must read as "unset" —
    /// which is what makes the apply path leave this Mac's own value alone rather than resetting it.
    private static func testOlderFileLeavesNewFieldsUnset() {
        let newFields = ["currencyRatesEnabled", "settingsSyncMigrations", "openRouterChatEffort", "openRouterWebSearch", "clipboardTextSearch", "translationProvider"]
        var object = jsonObject(encode(populatedSettings()))
        for field in newFields {
            precondition(object[field] != nil, "\(field) is missing from the fixture")
            object.removeValue(forKey: field)
        }
        let older = try! JSONSerialization.data(withJSONObject: object)
        let decoded = try! decode(SettingsBackupData.self, from: older)
        precondition(decoded.currencyRatesEnabled == nil)
        precondition(decoded.settingsSyncMigrations == nil)
        precondition(decoded.openRouterWebSearch == nil, "old snapshots must leave the receiving Mac's search setting intact")
        precondition(decoded.clipboardTextSearch == nil, "old snapshots must leave the receiving Mac's text indexing alone")
        precondition(decoded.translationProvider == nil, "old snapshots must leave the receiving Mac's translation provider intact")
        precondition(decoded.chatChoice == AIModelChoice(model: "vendor/fast"),
            "a Jev-era snapshot's Everyday tier is its chat model")
        // Everything the older file did carry is still there.
        precondition(decoded.openRouterAPIKey == "sk-or-test-key")
        precondition(decoded.googleTranslationTargets == ["ja", "fr", "de"])
        precondition(decoded.updateAutoCheckEnabled == true)

        var prefs = jsonObject(encode(populatedPluginPrefs()))
        precondition(prefs["raycastExtensions"] != nil, "raycastExtensions is missing from the fixture")
        prefs.removeValue(forKey: "raycastExtensions")
        let olderPrefs = try! decode(SettingsBackupPluginPrefs.self,
            from: try! JSONSerialization.data(withJSONObject: prefs))
        precondition(olderPrefs.raycastExtensions == nil, "old snapshots must leave Raycast preferences alone")
        precondition(olderPrefs.note?.windowTransparency == 0.25)
        let preBackground = try! decode(SettingsBackupPluginPrefs.self,
            from: Data(#"{"note":{"windowTransparency":0.45}}"#.utf8))
        precondition(preBackground.note?.windowTransparency == 0.45)
        precondition(preBackground.note?.backgroundStyle == nil,
            "a snapshot without a Note background leaves the local choice alone")
        let partial = try! decode(SettingsBackupPluginPrefs.self,
            from: Data(#"{"raycastExtensions":{"packageManager":"bun"}}"#.utf8))
        precondition(partial.raycastExtensions?.packageManager == "bun")
        precondition(partial.raycastExtensions?.appearances == nil,
            "a missing Raycast field leaves that local value alone")
        let futureTint = try! decode(SettingsBackupPluginPrefs.self,
            from: Data(#"{"raycastExtensions":{"appearances":{"x":{"symbol":"star","tint":"ultraviolet"}}}}"#.utf8))
        precondition(futureTint.raycastExtensions?.appearances?["x"]?.tint == "ultraviolet",
            "an unknown tint decodes as data instead of failing the snapshot")
    }

    /// Synthesized `Codable` — no hand-written `CodingKeys`, no custom `init(from:)` — so a file from
    /// a newer build decodes here instead of throwing.
    private static func testUnknownFieldsAreIgnored() {
        var object = jsonObject(encode(populatedSettings()))
        object["aSettingFromTheFuture"] = ["nested": true]
        object["anotherOne"] = 7
        let data = try! JSONSerialization.data(withJSONObject: object)
        let decoded = try! decode(SettingsBackupData.self, from: data)
        precondition(decoded.currencyRatesEnabled == true)
        precondition(decoded.openRouterAPIKey == "sk-or-test-key")
    }

    private static func testEmptyObjectDecodesToAllUnset() {
        let decoded = try! decode(SettingsBackupData.self, from: Data("{}".utf8))
        for child in Mirror(reflecting: decoded).children {
            precondition(
                unwrap(child.value) == nil,
                "\(child.label ?? "?") decoded as a value from an empty object")
        }
        let prefs = try! decode(SettingsBackupPluginPrefs.self, from: Data("{}".utf8))
        for child in Mirror(reflecting: prefs).children {
            precondition(
                unwrap(child.value) == nil,
                "\(child.label ?? "?") decoded as a value from an empty object")
        }
    }

    private static func testRemovedPluginsAreIgnored() {
        let legacy = Data(#"{"changeCase":{"source":"selectedText"},"imageModification":{"output":"desktop"},"mole":{"binaryPath":"/old/mole"},"caffeinate":{"keepsDisplayAwake":true},"windowManagement":{"gap":8}}"#.utf8)
        let decoded = try! decode(SettingsBackupPluginPrefs.self, from: legacy)
        precondition(decoded.windowManagement?.gap == 8)
        let encoded = jsonObject(encode(decoded))
        for key in ["changeCase", "imageModification", "mole", "caffeinate"] {
            precondition(encoded[key] == nil)
        }
    }

    private static func encode<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try! encoder.encode(value)
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }

    private static func jsonObject(_ data: Data) -> [String: Any] {
        try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    }
}
