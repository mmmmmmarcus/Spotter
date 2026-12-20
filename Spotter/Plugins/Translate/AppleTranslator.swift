import Foundation
import NaturalLanguage
import Translation

/// Apple's on-device translator; adapted from Tinycast's `TextTranslator` (AGPL-3.0), see `docs/vendor/tinycast-extensions.md`.
enum AppleTranslator {
    /// Apple needs a real source to open a session, so short text leans toward the reader's languages.
    static func detectedSource(in text: String) -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 8)
        let weighted = AppleTranslationLanguages.weightedSource(
            hypotheses: Dictionary(uniqueKeysWithValues: hypotheses.map { ($0.key.rawValue, $0.value) }),
            readerLanguages: Locale.preferredLanguages)
        return TranslationLanguages.normalizedSource(weighted)
    }

    /// Every target is attempted on its own, so one unsupported or missing language fails only its row.
    static func translate(_ text: String, from source: String, into targets: [TranslationLanguage])
        async -> [TranslationRow]
    {
        await withTaskGroup(of: (Int, TranslationRow).self) { group in
            for (index, target) in targets.enumerated() {
                group.addTask {
                    do {
                        let translated = try await translate(text, from: source, to: target)
                        return (index, TranslationRow(code: target.code, name: target.name, text: translated))
                    } catch let failure as AppleTranslationFailure {
                        return (index, .failed(target, failure.localizedDescription))
                    } catch {
                        return (index, .failed(target, AppleTranslationFailure.failed.localizedDescription))
                    }
                }
            }
            var rows: [Int: TranslationRow] = [:]
            for await (index, row) in group { rows[index] = row }
            return targets.indices.compactMap { rows[$0] }
        }
    }

    /// Installed pairs only: a missing language is reported, never downloaded behind the user's back.
    private static func translate(
        _ text: String, from sourceCode: String, to target: TranslationLanguage
    ) async throws -> String {
        let source = AppleTranslationLanguages.language(for: sourceCode)
        let destination = AppleTranslationLanguages.language(for: target.code)
        let availability = LanguageAvailability()
        switch await availability.status(from: source, to: destination) {
        case .installed:
            return try await run(text, from: source, to: destination)
        case .supported:
            break
        case .unsupported:
            throw AppleTranslationFailure.unsupported(
                source: displayName(of: sourceCode), target: target.name)
        @unknown default:
            throw AppleTranslationFailure.unsupported(
                source: displayName(of: sourceCode), target: target.name)
        }
        let supported = await availability.supportedLanguages
        let sources = AppleTranslationLanguages.variants(of: source, among: supported)
        let targets = AppleTranslationLanguages.variants(of: destination, among: supported)
        if let pair = await installedPair(sources, targets, availability) {
            return try await run(text, from: pair.source, to: pair.target)
        }
        // Every source spelling already failed, so only a third language can prove the target is present.
        let partners = supported.filter {
            !AppleTranslationLanguages.isSameLanguage($0, source)
                && !AppleTranslationLanguages.isSameLanguage($0, destination)
        }
        if await installedPair(partners, targets, availability) != nil {
            throw AppleTranslationFailure.notInstalled(language: displayName(of: sourceCode), isTarget: false)
        }
        throw AppleTranslationFailure.notInstalled(language: target.name, isTarget: true)
    }

    private static func run(
        _ text: String, from source: Locale.Language, to target: Locale.Language
    ) async throws -> String {
        do {
            let session = TranslationSession(installedSource: source, target: target)
            return try await session.translate(text).targetText
        } catch {
            try Task.checkCancellation()
            throw AppleTranslationFailure.failed
        }
    }

    private static func installedPair(
        _ sources: [Locale.Language], _ targets: [Locale.Language],
        _ availability: LanguageAvailability
    ) async -> (source: Locale.Language, target: Locale.Language)? {
        for source in sources {
            for target in targets
            where await availability.status(from: source, to: target) == .installed {
                return (source, target)
            }
        }
        return nil
    }

    /// What Settings shows per target: unsupported by Apple, downloaded, or downloadable from Spotter.
    static func statuses(for targets: [TranslationLanguage]) async -> [String: AppleTargetStatus] {
        let availability = LanguageAvailability()
        let supported = await availability.supportedLanguages
        var statuses: [String: AppleTargetStatus] = [:]
        for target in targets {
            guard AppleTranslationLanguages.supports(target.code, among: supported) else {
                statuses[target.code] = .unsupported
                continue
            }
            let destination = AppleTranslationLanguages.language(for: target.code)
            let wanted = AppleTranslationLanguages.variants(of: destination, among: supported)
            let partners = supported.filter { !AppleTranslationLanguages.isSameLanguage($0, destination) }
            let installed = await installedPair(partners, wanted, availability) != nil
            statuses[target.code] = installed ? .installed : .downloadable
        }
        return statuses
    }

    /// The pair `prepareTranslation()` downloads for a target, partnered with a language the reader uses.
    static func downloadConfiguration(for target: TranslationLanguage, otherTargets: [String])
        -> TranslationSession.Configuration
    {
        let partner = AppleTranslationLanguages.downloadPartner(
            for: target.code, readerLanguages: Locale.preferredLanguages, otherTargets: otherTargets)
        return TranslationSession.Configuration(
            source: AppleTranslationLanguages.language(for: partner),
            target: AppleTranslationLanguages.language(for: target.code))
    }

    /// Shows macOS's own download prompt for the session's pair; false when declined, failed or cancelled.
    static func prepare(_ session: TranslationSession) async -> Bool {
        do {
            try await session.prepareTranslation()
            return !Task.isCancelled
        } catch {
            return false
        }
    }

    /// Codes outside the target table still read as a language name rather than a bare tag.
    private static func displayName(of code: String) -> String {
        if let known = TranslationLanguages.language(for: code) { return known.name }
        return Locale.current.localizedString(forIdentifier: code) ?? code
    }
}
