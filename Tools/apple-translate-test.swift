import Foundation
import Translation

// Smoke check against the real on-device translator; the live translation skips when no pair is installed.
@main
struct AppleTranslateTests {
    static func main() async {
        var failures = 0

        func check(_ message: String, _ condition: Bool) {
            if condition {
                print("PASS  \(message)")
            } else {
                failures += 1
                print("FAIL  \(message)")
            }
        }

        let supported = await supportedLanguages()
        check("Apple reports supported languages", !supported.isEmpty)

        let unsupported = TranslationLanguages.all.first {
            !AppleTranslationLanguages.supports($0.code, among: supported)
        }
        let probe = TranslationLanguages.targets(for: ["ja"]) + (unsupported.map { [$0] } ?? [])
        let rows = await AppleTranslator.translate("Good morning.", from: "en", into: probe)
        check("every target comes back as its own row", rows.map(\.code) == probe.map(\.code))
        check(
            "a row is either a translation or a stated failure, never silent",
            rows.allSatisfy { ($0.failure == nil) != $0.text.isEmpty })
        if unsupported != nil {
            check(
                "an unsupported target fails only its own row",
                rows.last?.failure?.contains("can't translate") == true)
        }

        let statuses = await AppleTranslator.statuses(for: probe)
        check("every target gets a Settings status", statuses.count == probe.count)
        if let unsupported {
            check("Settings marks the unsupported target", statuses[unsupported.code] == .unsupported)
        }

        if let pair = await installedPair(among: supported) {
            let target = TranslationLanguages.targets(for: [pair.target])
            let source = pair.source
            let translated = await AppleTranslator.translate(
                sampleText(for: source), from: source, into: target)
            check(
                "an installed pair translates (\(source) → \(pair.target))",
                translated.first?.failure == nil && translated.first?.text.isEmpty == false)
        } else {
            print("SKIP  no installed Apple Translation pair among Spotter's targets")
        }

        print(failures == 0 ? "\nApple Translate: ALL PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }

    nonisolated static func supportedLanguages() async -> [Locale.Language] {
        await LanguageAvailability().supportedLanguages
    }

    nonisolated static func installedPair(among supported: [Locale.Language]) async
        -> (source: String, target: String)?
    {
        let availability = LanguageAvailability()
        let codes = TranslationLanguages.all.map(\.code).filter {
            AppleTranslationLanguages.supports($0, among: supported)
        }
        for source in ["en"] + codes {
            for target in codes where !TranslationLanguages.isSameLanguage(target: target, as: source) {
                let status = await availability.status(
                    from: AppleTranslationLanguages.language(for: source),
                    to: AppleTranslationLanguages.language(for: target))
                if status == .installed { return (source, target) }
            }
        }
        return nil
    }

    static func sampleText(for source: String) -> String {
        source == "en" ? "Good morning, how are you today?" : "Good morning."
    }
}
