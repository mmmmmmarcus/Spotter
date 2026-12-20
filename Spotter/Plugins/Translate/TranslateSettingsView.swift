import SwiftUI
import Translation

struct TranslateSettingsView: View {
    @ObservedObject private var translate = AppCore.shared.translate
    @State private var apiKeyDraft = AppCore.shared.translate.apiKey
    @State private var appleStatuses: [String: AppleTargetStatus] = [:]
    @State private var statusRefresh = 0
    @State private var download: TranslationSession.Configuration?
    @State private var downloadError: String?

    var body: some View {
        SettingsPane(title: "Translate") {
            if translate.provider == .google && translate.apiKey.isEmpty {
                SettingsCallout(
                    title: "Google Cloud Translation needs an API key.",
                    message:
                        "Create a Google Cloud project, enable Cloud Translation Basic, then paste its "
                        + "API key below. Without a key Spotter sends nothing to Google, and both "
                        + "Translate and Translate Selected Text stay unavailable — or choose Apple "
                        + "to translate on this Mac with no key.",
                    tint: .orange)
            }

            Section {
                SettingsRow(title: "Provider", subtitle: providerSubtitle) {
                    Picker("Provider", selection: Binding(
                        get: { translate.provider }, set: { translate.setProvider($0) })
                    ) {
                        ForEach(TranslationProvider.allCases) { provider in
                            Text(provider.name).tag(provider)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            if translate.provider == .google {
                googleSection
            }

            languagesSection

            Section {
                SettingsRow(title: "Word Matching", subtitle: "Opening original/translation comparison sends both texts to Gemini 2.5 Flash-Lite through your OpenRouter key, once per panel. Hovering makes no requests.") {
                    Text("Gemini Flash-Lite").foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: translate.apiKey) {
            if translate.apiKey != apiKeyDraft { apiKeyDraft = translate.apiKey }
        }
        .task(id: statusKey) { await refreshAppleStatuses() }
        // Apple's own download prompt; the pair is the target plus a language the reader uses.
        .translationTask(download) { @Sendable session in
            // The session never leaves this nonisolated closure; only the outcome hops to the main actor.
            let downloaded = await AppleTranslator.prepare(session)
            await finishDownload(downloaded)
        }
    }

    private func finishDownload(_ downloaded: Bool) {
        downloadError = downloaded
            ? nil
            : "The language wasn't downloaded. You can also add it in System Settings ▸ General ▸ "
                + "Language & Region ▸ Translation Languages."
        download = nil
        statusRefresh += 1
    }

    private var providerSubtitle: String {
        switch translate.provider {
        case .apple:
            "Translates on this Mac with Apple's translator. Nothing is sent anywhere and no key is "
                + "needed; each language is downloaded once."
        case .google:
            "Sends the text to Google Cloud Translation Basic with your API key."
        }
    }

    private var googleSection: some View {
        Section {
            SettingsRow(
                title: "API Key",
                subtitle:
                    "Each translation sends the text and this key to Google Cloud Translation "
                    + "Basic — one billable request per target language. The Translate page "
                    + "translates when you stop typing, never per keystroke, and never repeats "
                    + "text it has already translated into the same languages. Stored in "
                    + "bundle-scoped preferences and included in trusted sync or backup files."
            ) {
                SecureField("API Key", text: $apiKeyDraft, prompt: Text("Google Cloud API key"))
                    .labelsHidden()
                    .accessibilityLabel("API Key")
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .frame(width: 260)
                    .onSubmit { translate.setAPIKey(apiKeyDraft) }
                    .onChange(of: apiKeyDraft) { translate.setAPIKey(apiKeyDraft) }
            }

            SettingsRow(title: "Connection", subtitle: validationStatus) {
                HStack(spacing: Theme.Spacing.md) {
                    Button("Test API Key") {
                        Task { await translate.validateAPIKey() }
                    }
                    .disabled(translate.apiKey.isEmpty || translate.validation == .checking)
                    Link("Open Guide", destination: TranslateManager.providerURL)
                }
            }
        } header: {
            Text("Google Cloud Translation")
        }
    }

    private var languagesSection: some View {
        Section {
            if translate.targets.isEmpty {
                SettingsRow(title: "No target languages") {
                    EmptyView()
                }
            } else {
                ForEach(translate.targets) { language in
                    SettingsRow(title: language.name, subtitle: appleNote(for: language)) {
                        HStack(spacing: Theme.Spacing.md) {
                            if translate.provider == .apple {
                                appleAccessory(for: language)
                            }
                            Button(role: .destructive) {
                                translate.removeTarget(language.code)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove \(language.name)")
                        }
                    }
                }
            }
            if translate.provider == .apple, let downloadError {
                SettingsRow(title: "Download Failed", subtitle: downloadError) {
                    EmptyView()
                }
            }
        } header: {
            Text("Languages")
        } footer: {
            SettingsListActions {
                if translate.provider == .apple {
                    Button("Translation Languages…") {
                        AppLauncher.openSettingsPane(bundleID: "com.apple.Localization-Settings.extension")
                    }
                    .controlSize(.small)
                    .help("Open System Settings ▸ General ▸ Language & Region, then Translation Languages")
                }
                Menu("Add") {
                    ForEach(translate.availableTargets) { language in
                        Button(language.name) { translate.addTarget(language.code) }
                    }
                }
                .fixedSize()
                .accessibilityLabel("Add a Language")
                .disabled(translate.availableTargets.isEmpty)
            }
        }
    }

    @ViewBuilder
    private func appleAccessory(for language: TranslationLanguage) -> some View {
        switch appleStatuses[language.code] {
        case .installed:
            Text("Downloaded").foregroundStyle(.secondary)
        case .downloadable:
            Button("Download") {
                downloadError = nil
                download = AppleTranslator.downloadConfiguration(
                    for: language,
                    otherTargets: translate.targetCodes.filter { $0 != language.code })
            }
            .controlSize(.small)
            .disabled(download != nil)
        case .unsupported, nil:
            EmptyView()
        }
    }

    private func appleNote(for language: TranslationLanguage) -> String? {
        guard translate.provider == .apple, appleStatuses[language.code] == .unsupported else {
            return nil
        }
        return "Apple's translator doesn't support this language; it shows as an error row."
    }

    private var statusKey: String {
        "\(translate.provider.rawValue)|\(translate.targetCodes.joined(separator: ","))|\(statusRefresh)"
    }

    private func refreshAppleStatuses() async {
        guard translate.provider == .apple else { return }
        let statuses = await AppleTranslator.statuses(for: translate.targets)
        guard !Task.isCancelled else { return }
        appleStatuses = statuses
    }

    private var validationStatus: String? {
        switch translate.validation {
        case .unknown: nil
        case .checking: "Testing Google Cloud Translation…"
        case .valid(let message), .invalid(let message): message
        }
    }
}
