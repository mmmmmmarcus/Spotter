import Foundation

/// The two dependency-free halves of a `SettingsBackup`: every scalar setting, credential and
/// per-plugin preference. Kept out of `SettingsBackup.swift` — which reaches the live stores — so
/// `Tools/settings-sync-test.swift` compiles the real format and pins its JSON contract.
///
/// Enum-backed settings are stored by raw value so the JSON stays legible and forward-compatible (an
/// unknown value is ignored on import rather than failing the whole decode).
struct SettingsBackupData: Codable, Sendable {
    struct DashboardWidgets: Codable, Sendable {
        /// The strip's arrangement. Absent in files written before it was configurable, which
        /// simply leaves the receiving Mac on the default order.
        var widgetOrder: [String]?
        var calendarSourceIdentifier: String?
        var includesAllDayEvents: Bool?
        // Weather consent travels with the trusted file: restoring one is itself the consent act.
        var weatherEnabled: Bool?
        var weatherUnit: String?
        // Where the weather is read, and the clock zone derived from it, deliberately do not: both
        // describe the Mac they were measured on, and with no manual control left, importing one
        // would strand the receiving Mac on another Mac's place with nothing to correct it with.
        // An older file's `weatherCity` / `clockTimeZoneIdentifier` are simply unread.
        /// Consent to count input, from before Uptime became a plugin of its own. Read for
        /// files written then; new files carry it in `SettingsBackupPluginPrefs.Uptime` instead.
    }

    var clipboardRetentionDays: Int?
    var clipboardDisabledApps: [String]?
    var clipboardTextSearch: Bool?
    var launchAtLogin: Bool?
    var hyperKey: String?
    var hyperKeyIncludesShift: Bool?
    var hyperKeyQuickPress: String?
    var hyperKeyReplacesGlyph: Bool?
    var emojiSkinTone: String?
    var showInDock: Bool?
    var popToRootSeconds: Int?
    var searchScopes: [String]?
    var openOnCursorScreen: Bool?
    var launcherSectionOrder: [String]?
    var launcherHiddenSections: [String]?
    var preferredTerminal: String?
    var remembersPalettePosition: Bool?
    var lockInputToEnglish: Bool?
    // The key is the OpenRouter gate (owner decision): importing or syncing a file that carries one activates the AI path on this Mac.
    var openRouterAPIKey: String?
    /// The two built-in AI commands' models, from before each command carried its own. Still
    /// written, so an older build reading this file keeps them; only read when the file carries
    /// no `aiCommands`.
    var openRouterDefinitionModel: String?
    var openRouterGrammarModel: String?
    var openRouterChatModel: String?
    var openRouterChatEffort: String?
    var openRouterWebSearch: Bool?
    /// Decode-only: a Jev-era writer's category mappings, whose Everyday tier was its chat model in practice.
    var aiRouting: AILegacyRouting?
    var googleTranslationAPIKey: String?
    /// Decode-only: the separate translation consent toggle is gone, the API key is the gate.
    var googleTranslationEnabled: Bool?
    var googleTranslationTargets: [String]?
    /// `TranslationProvider` raw value; absent leaves the receiving Mac's choice intact.
    var translationProvider: String?
    var updateAutoCheckEnabled: Bool?
    // Currency-conversion consent, like the update check: restoring a trusted file is the consent act.
    var currencyRatesEnabled: Bool?
    var dashboardWidgets: DashboardWidgets?
    /// Protocol markers that distinguish an old writer omitting migrated data from a current writer deliberately clearing it.
    var settingsSyncMigrations: [String]?

    /// The chat pair this file asks for, or nil to leave the receiving Mac's own choice alone.
    var chatChoice: AIModelChoice? {
        if let everyday = aiRouting?.choice(for: "everyday") { return everyday }
        return openRouterChatModel.map { AIModelChoice(model: $0, effort: openRouterChatEffort) }
    }
}

/// Per-plugin preferences that live in raw bundle-scoped `UserDefaults`. Gathered as effective values (defaults resolved), so a synced Mac lands on exactly what the source Mac shows.
struct SettingsBackupPluginPrefs: Codable, Sendable {
    struct KillProcess: Codable, Sendable {
        var sort: String?
        var groupApps: Bool?
        var searchPaths: Bool?
        var searchPIDs: Bool?
        var prioritizeApps: Bool?
        var showPID: Bool?
        var showPath: Bool?
        var refreshSeconds: Double?
    }
    struct Screenshot: Codable, Sendable {
        var roundedCorners: Bool?
        var captureScale: String?
        var fileFormat: String?
        var includesWindowShadow: Bool?
        var hidesSpotterWindows: Bool?
        var previewDuration: Double?
    }
    struct SelectionTools: Codable, Sendable {
        /// The two built-in AI commands' prompts, from before commands were records. Still
        /// written for older builds; only read when the file carries no `aiCommands`.
        var definitionPrompt: String?
        var grammarPrompt: String?
    }
    struct WindowManagement: Codable, Sendable {
        var gap: Int?
        var cycleOnRepeat: Bool?
    }
    struct Note: Codable, Sendable {
        // A file written before Notes moved to a folder carries `iCloudSyncEnabled`. It is
        // neither written nor read now: an old snapshot can never start the dormant CloudKit
        // engine, and the Notes folder is a device-local path that does not travel.
        var windowTransparency: Double?
        // Retained only so older v3 files decode; Note windows are now always user-sized.
        var autoWindowSizing: Bool?
        // A plain string, so a style from a newer build is dropped on apply rather than failing the decode.
        var backgroundStyle: String? = nil
    }
    struct RaycastExtensions: Codable, Sendable {
        // Plain strings, so a tint from a newer palette is dropped on apply rather than failing the whole decode.
        struct Appearance: Codable, Sendable {
            var symbol: String?
            var tint: String?
        }
        var packageManager: String?
        /// Keyed by manifest name, like the store they mirror.
        var appearances: [String: Appearance]?
    }
    var killProcess: KillProcess?
    var screenshot: Screenshot?
    var selectionTools: SelectionTools?
    var windowManagement: WindowManagement?
    var note: Note?
    var raycastExtensions: RaycastExtensions?
    // Decode-only migration from development builds that briefly classified Dashboard as a plugin.
    var dashboardWidgets: SettingsBackupData.DashboardWidgets?
}
