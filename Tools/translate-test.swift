import Foundation

@main
struct TranslateTests {
    static func main() async {
        var failures = 0

        func check(_ message: String, _ condition: @autoclosure () -> Bool) {
            if condition() {
                print("PASS  \(message)")
            } else {
                failures += 1
                print("FAIL  \(message)")
            }
        }

        check("quick panel hides idle", TranslateState.idle.quickPanelText == nil)
        check("quick panel shows source while loading", TranslateState.loading(original: "Hello", targets: []).quickPanelText == "Hello")
        check("quick panel preserves failure feedback", TranslateState.failed("Offline").quickPanelText == "Offline")
        let quickResult = TranslationResult(original: "Hello", sourceLanguage: "en", rows: [
            TranslationRow(code: "zh-CN", name: "Chinese", text: "你好"),
            TranslationRow(code: "ja", name: "Japanese", text: "こんにちは")])
        check("quick panel replaces source with target text only", TranslateState.translated(quickResult).quickPanelText == "你好\n\nこんにちは")

        // Carbon consumes a held key from the frontmost app, so a claim that outlives its action
        // eats the user's own Return or arrows.
        check(
            "a bubble with no translation claims nothing but Escape",
            QuickTranslateKeyAction.active(hasResult: false, canReplace: true, showsOriginal: false)
                == [.dismiss])
        check(
            "a failed or loading bubble never claims the comparison arrows",
            QuickTranslateKeyAction.active(hasResult: false, canReplace: false, showsOriginal: true)
                == [.dismiss])
        check(
            "a translation with no capturable selection cannot be written back",
            QuickTranslateKeyAction.active(hasResult: true, canReplace: false, showsOriginal: false)
                == [.dismiss, .copy, .openComparison])
        check(
            "a translation from a selection claims the replace key too",
            QuickTranslateKeyAction.active(hasResult: true, canReplace: true, showsOriginal: false)
                == [.dismiss, .copy, .replaceSelection, .openComparison])
        check(
            "comparison on screen claims only the arrow that closes it",
            QuickTranslateKeyAction.active(hasResult: true, canReplace: true, showsOriginal: true)
                == [.dismiss, .copy, .replaceSelection, .closeComparison])
        check(
            "no state claims both comparison arrows",
            [true, false].allSatisfy { shown in
                let active = QuickTranslateKeyAction.active(
                    hasResult: true, canReplace: true, showsOriginal: shown)
                return !active.isSuperset(of: [.openComparison, .closeComparison])
            })

        // The footer is the same availability rule rendered as buttons, so it can never offer an
        // action the bubble has not claimed a key for — or omit one it has.
        check(
            "a bubble with no translation shows no footer button",
            QuickTranslateKeyAction.footerActions(
                hasResult: false, canReplace: true, showsOriginal: false).isEmpty)
        check(
            "Escape never becomes a footer button",
            !QuickTranslateKeyAction.footerOrder.contains(.dismiss)
                && [true, false].allSatisfy { replace in
                    [true, false].allSatisfy { shown in
                        !QuickTranslateKeyAction.footerActions(
                            hasResult: true, canReplace: replace, showsOriginal: shown)
                            .contains(.dismiss)
                    }
                })
        check(
            "Copy precedes Replace Selection precedes the comparison toggle",
            QuickTranslateKeyAction.footerActions(
                hasResult: true, canReplace: true, showsOriginal: false)
                == [.copy, .replaceSelection, .openComparison])
        check(
            "the comparison slot follows Replace Selection once comparison is open",
            QuickTranslateKeyAction.footerActions(
                hasResult: true, canReplace: true, showsOriginal: true)
                == [.copy, .replaceSelection, .closeComparison])
        check(
            "no capturable selection drops the Replace button and closes the gap",
            QuickTranslateKeyAction.footerActions(
                hasResult: true, canReplace: false, showsOriginal: false)
                == [.copy, .openComparison])
        check(
            "the footer order is deterministic across repeated builds",
            (0..<64).allSatisfy { _ in
                QuickTranslateKeyAction.footerActions(
                    hasResult: true, canReplace: true, showsOriginal: false)
                    == [.copy, .replaceSelection, .openComparison]
            })
        check(
            "every footer button is a claimed key, and every claimed key but Escape has one",
            [true, false].allSatisfy { result in
                [true, false].allSatisfy { replace in
                    [true, false].allSatisfy { shown in
                        let keys = QuickTranslateKeyAction.active(
                            hasResult: result, canReplace: replace, showsOriginal: shown)
                        let footer = QuickTranslateKeyAction.footerActions(
                            hasResult: result, canReplace: replace, showsOriginal: shown)
                        return Set(footer) == keys.subtracting([.dismiss])
                            && footer.count == Set(footer).count
                    }
                }
            })

        do {
            let request = GoogleTranslationRequest(q: "你好 & hello", target: "en")
            let data = try JSONEncoder().encode(request)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: String]
            check("translation request preserves text", json?["q"] == "你好 & hello")
            check("translation request carries one target", json?["target"] == "en")
            check("translation request declares plain text", json?["format"] == "text")
        } catch {
            failures += 1
            print("FAIL  translation request encodes: \(error)")
        }

        do {
            let data = Data(
                #"{"data":{"translations":[{"detectedSourceLanguage":"en","translatedText":"你好"}]}}"#.utf8)
            let response = try JSONDecoder().decode(GoogleTranslationResponse.self, from: data)
            check(
                "translation response decodes translated text",
                response.data.translations.first?.translatedText == "你好")
        } catch {
            failures += 1
            print("FAIL  translation response decodes: \(error)")
        }

        do {
            let data = Data(#"{"error":{"message":"API key not valid"}}"#.utf8)
            let response = try JSONDecoder().decode(GoogleTranslationErrorResponse.self, from: data)
            check(
                "translation API errors retain provider detail",
                response.error?.message == "API key not valid")
        } catch {
            failures += 1
            print("FAIL  translation error decodes: \(error)")
        }

        check(
            "the default targets resolve",
            TranslationLanguages.targets(for: TranslationLanguages.defaultTargetCodes).map(\.code)
                == ["zh-CN", "en"])
        check(
            "unknown target codes are dropped",
            TranslationLanguages.targets(for: ["ja", "klingon", "ja"]).map(\.code) == ["ja"])
        check("known codes name themselves", TranslationLanguages.name(for: "ja") == "Japanese")
        check("unknown codes fall back to the code", TranslationLanguages.name(for: "xx") == "xx")

        check(
            "an English target is skipped for English",
            TranslationLanguages.isSameLanguage(target: "en", as: "en"))
        check(
            "a regional source still matches its target",
            TranslationLanguages.isSameLanguage(target: "pt", as: "pt-BR"))
        check(
            "Simplified and Traditional stay separate translations",
            !TranslationLanguages.isSameLanguage(target: "zh-TW", as: "zh-CN"))
        check(
            "a detector's zh-Hans is Google's zh-CN",
            TranslationLanguages.isSameLanguage(target: "zh-CN", as: "zh-Hans"))
        check(
            "different languages are never skipped",
            !TranslationLanguages.isSameLanguage(target: "ja", as: "en"))

        check(
            "undetected text is treated as English",
            TranslationLanguages.normalizedSource(nil) == "en")
        check(
            "a detected script maps onto the target table",
            TranslationLanguages.normalizedSource("zh-Hant") == "zh-TW")
        check(
            "Hebrew keeps Google's spelling",
            TranslationLanguages.normalizedSource("he") == "iw")

        // The pause is what keeps live translation cheap, so it has to stay a real pause.
        check(
            "the typing pause is long enough to be a pause",
            TranslateTiming.typingPause >= .milliseconds(400))
        check(
            "the typing pause is short enough to feel live",
            TranslateTiming.typingPause <= .seconds(2))

        let ja = TranslationLanguages.targets(for: ["ja"])
        let jaResult = TranslationResult(
            original: "Hello", sourceLanguage: "en",
            rows: [TranslationRow(code: "ja", name: "Japanese", text: "こんにちは")])
        var memo = TranslationMemo()
        let jaKey = TranslationMemo.key(text: "Hello", targets: ["ja"], provider: .google)
        check("an unseen text is never memoized", memo.value(for: jaKey) == nil)
        memo.insert(jaResult, for: jaKey)
        check("a translated text is answered from the memo", memo.value(for: jaKey) == jaResult)
        check(
            "a different target list is a different bill",
            memo.value(for: TranslationMemo.key(text: "Hello", targets: ["ja", "fr"], provider: .google)) == nil)
        check(
            "different text is a different bill",
            memo.value(for: TranslationMemo.key(text: "Hello!", targets: ["ja"], provider: .google)) == nil)
        check(
            "re-inserting the same key does not grow the memo",
            { memo.insert(jaResult, for: jaKey); return memo.count == 1 }())
        for index in 0..<(TranslationMemo.capacity + 8) {
            memo.insert(
                TranslationResult(original: "t\(index)", sourceLanguage: "en", rows: []),
                for: TranslationMemo.key(text: "t\(index)", targets: ["ja"], provider: .google))
        }
        check("the memo stays bounded", memo.count == TranslationMemo.capacity)
        memo.removeAll()
        check("clearing the memo forgets everything", memo.count == 0)
        memo.insert(jaResult, for: jaKey)
        check(
            "switching provider re-translates rather than reusing the other provider's text",
            memo.value(for: TranslationMemo.key(text: "Hello", targets: ["ja"], provider: .apple)) == nil)
        let partial = TranslationResult(
            original: "Hi", sourceLanguage: "en",
            rows: [
                TranslationRow(code: "ja", name: "Japanese", text: "やあ"),
                .failed(TranslationLanguages.targets(for: ["fr"])[0], "French isn't downloaded"),
            ])
        let partialKey = TranslationMemo.key(text: "Hi", targets: ["ja", "fr"], provider: .apple)
        memo.insert(partial, for: partialKey)
        check("a result with a failed row is never memoized", memo.value(for: partialKey) == nil)
        check("copy carries only the translations", partial.translatedText == "やあ")
        check(
            "the bubble shows a failed target's reason in place",
            TranslateState.translated(partial).quickPanelText == "やあ\n\nFrench isn't downloaded")

        // One target failing must never fail the others; identical failures everywhere are one failure.
        let fr = TranslationLanguages.targets(for: ["fr"])[0]
        let jaLanguage = TranslationLanguages.targets(for: ["ja"])[0]
        check(
            "a mixed run stays a translation",
            TranslateState.settled(original: "Hi", sourceLanguage: "en", rows: partial.rows)
                == .translated(partial))
        check(
            "the same failure on every target collapses to one failure",
            TranslateState.settled(
                original: "Hi", sourceLanguage: "en",
                rows: [.failed(fr, "Offline"), .failed(jaLanguage, "Offline")]) == .failed("Offline"))
        check(
            "different failures keep their own rows",
            {
                if case .translated = TranslateState.settled(
                    original: "Hi", sourceLanguage: "en",
                    rows: [.failed(fr, "French missing"), .failed(jaLanguage, "Japanese missing")])
                { return true }
                return false
            }())

        let translation = TranslationResult(
            original: "Hello", sourceLanguage: "en",
            rows: [
                TranslationRow(code: "zh-CN", name: "Chinese (Simplified)", text: "你好"),
                TranslationRow(code: "ja", name: "Japanese", text: "こんにちは"),
            ])
        let snapshot = TranslateResults.snapshot(screen: .selection, state: .translated(translation))
        check(
            "every translation leads and the original comes last",
            snapshot.items.map(\.id) == ["zh-CN", "ja", "original"])
        check(
            "translation rows carry the expected text",
            snapshot.items.map(\.title) == ["你好", "こんにちは", "Hello"])
        check(
            "the original names the detected language",
            snapshot.items.last?.subtitle == "Original · English")
        check(
            "every completed row is copyable",
            snapshot.items.allSatisfy { $0.primaryActionTitle.hasPrefix("Copy ") })
        check(
            "a long translation is never truncated",
            snapshot.items.allSatisfy { $0.titleLineLimit == nil })

        let loading = TranslateResults.snapshot(
            screen: .selection, state: .loading(original: "Source", targets: ja))
        check(
            "loading reserves each target ahead of the original",
            loading.items.map(\.id) == ["ja", "original"])
        check("loading keeps the original immediately copyable", loading.items.last?.title == "Source")

        let filtered = TranslateResults.snapshot(
            screen: .selection, state: .translated(translation), query: "Japanese")
        check("translation rows can be filtered by language", filtered.items.map(\.id) == ["ja"])

        let pageTargets = TranslationLanguages.targets(for: ["ja", "fr"])
        func page(
            _ state: TranslateState, _ query: String, hasAPIKey: Bool = true,
            targets: [TranslationLanguage]? = nil, provider: TranslationProvider = .google
        ) -> PluginPaletteSnapshot {
            TranslateResults.snapshot(
                screen: .compose, state: state, query: query,
                targets: targets ?? pageTargets, provider: provider, hasAPIKey: hasAPIKey)
        }

        let appleNoKey = page(.idle, " Hello ", hasAPIKey: false, provider: .apple)
        check("Apple translates with no Google key", appleNoKey.errorMessage == nil)
        check(
            "Apple's page still waits for the pause",
            appleNoKey.emptyMessage == "Pause typing to translate into Japanese, French")
        check(
            "Apple says it is translating on this Mac",
            page(.loading(original: "Hello", targets: pageTargets), "Hello", provider: .apple)
                .loadingMessage == "Translating on this Mac…")
        let failedRows = page(.translated(partial), "Hi", provider: .apple)
        check("a failed target keeps its own row", failedRows.items.map(\.id) == ["ja", "fr"])
        check(
            "a failed target's row opens Translate settings",
            failedRows.items.last?.primaryActionTitle == "Open Translate Settings"
                && TranslateResults.isFailedRow("fr", in: .translated(partial))
                && !TranslateResults.isFailedRow("ja", in: .translated(partial)))

        check(
            "an unanswered provider follows the key: no key means Apple",
            TranslationProvider.resolved(stored: nil, hasGoogleKey: false) == .apple)
        check(
            "an existing Google user keeps Google",
            TranslationProvider.resolved(stored: nil, hasGoogleKey: true) == .google)
        check(
            "a stored choice wins over the key",
            TranslationProvider.resolved(stored: "apple", hasGoogleKey: true) == .apple)
        check(
            "an unreadable stored choice falls back to the key rule",
            TranslationProvider.resolved(stored: "deepl", hasGoogleKey: false) == .apple)
        check("Apple needs no key", TranslationProvider.apple.isReady(hasGoogleKey: false))
        check("Google needs its key", !TranslationProvider.google.isReady(hasGoogleKey: false))
        check(
            "a Google page without a key names the missing key",
            page(.idle, "Hello", hasAPIKey: false, provider: .google).errorMessage
                == GoogleTranslationError.missingAPIKey.localizedDescription)

        let noKey = page(.idle, "Hello", hasAPIKey: false)
        check("the Translate page offers no row without a key", noKey.items.isEmpty)
        check(
            "the Translate page names the missing key",
            noKey.errorMessage == GoogleTranslationError.missingAPIKey.localizedDescription)
        check(
            "a missing key is never assumed away",
            TranslateResults.snapshot(screen: .compose, state: .idle, query: "Hello").items.isEmpty)
        let noTargets = page(.idle, "Hello", targets: [])
        check("the Translate page offers no row without a target", noTargets.items.isEmpty)
        check(
            "the Translate page names the empty target list",
            noTargets.errorMessage == GoogleTranslationError.noTargets.localizedDescription)

        let untyped = page(.idle, "   \n ")
        check("an empty Translate page has nothing to show", untyped.items.isEmpty)
        check(
            "an empty Translate page says how it works",
            untyped.emptyMessage == "Type text — it translates when you pause")

        let typed = page(.idle, " Hello ")
        check("typed text offers no row to press", typed.items.isEmpty)
        check(
            "typed text says the pause is what spends the request",
            typed.emptyMessage == "Pause typing to translate into Japanese, French")

        check(
            "the Translate page shows pending rows for the text it is translating",
            page(.loading(original: "Hello", targets: pageTargets), "Hello").items.map(\.id)
                == ["ja", "fr"])
        check(
            "the typed text itself is never repeated as a row",
            page(.loading(original: "Hello", targets: pageTargets), "Hello").items
                .allSatisfy { $0.id != "original" })
        let answered = page(
            .translated(
                TranslationResult(
                    original: "Hello", sourceLanguage: "en",
                    rows: [
                        TranslationRow(code: "ja", name: "Japanese", text: "こんにちは"),
                        TranslationRow(code: "fr", name: "French", text: "Bonjour"),
                    ])),
            "Hello")
        check("the Translate page lists one row per target", answered.items.map(\.id) == ["ja", "fr"])
        check(
            "the Translate page's rows are copyable",
            answered.items.allSatisfy { $0.primaryActionTitle.hasPrefix("Copy ") })
        let edited = page(
            .translated(
                TranslationResult(
                    original: "Hello", sourceLanguage: "en",
                    rows: [TranslationRow(code: "ja", name: "Japanese", text: "こんにちは")])),
            "Hello there")
        check("editing the text drops a stale answer", edited.items.isEmpty)
        let stalled = page(.loading(original: "Hello", targets: pageTargets), "Hello there")
        check("a run for older text never claims the newly typed text", stalled.items.isEmpty)
        check(
            "superseded text is never shown as loading",
            !stalled.isLoading)

        let retry = page(.failed("Google Cloud Translation failed (HTTP 403)."), "Hello")
        check("a failed page offers exactly one row", retry.items.map(\.id) == ["translate-retry"])
        check(
            "a failed page says why in the row",
            retry.items.first?.subtitle == "Google Cloud Translation failed (HTTP 403).")
        check("a failed row reads as a retry", retry.items.first?.primaryActionTitle == "Try Again")
        check("a failure message is never truncated", retry.items.first?.subtitleLineLimit == nil)

        check(
            "a missing key explains where to add one",
            GoogleTranslationError.missingAPIKey.localizedDescription.contains("Translate settings"))
        check(
            "an empty target list explains itself",
            GoogleTranslationError.noTargets.localizedDescription.contains("Translate settings"))

        // Apple's translator speaks Locale.Language, so Google's spellings must map onto it.
        check("Simplified Chinese is zh-Hans for Apple", AppleTranslationLanguages.identifier(for: "zh-CN") == "zh-Hans")
        check("Traditional Chinese is zh-Hant for Apple", AppleTranslationLanguages.identifier(for: "zh-TW") == "zh-Hant")
        check("Hebrew is he for Apple", AppleTranslationLanguages.identifier(for: "iw") == "he")
        check("Norwegian is Bokmål for Apple", AppleTranslationLanguages.identifier(for: "no") == "nb")
        check("other codes pass through", AppleTranslationLanguages.identifier(for: "ja") == "ja")
        let supported = ["en-US", "en-GB", "zh-Hans-CN", "zh-Hant-TW", "ja-JP", "pt-BR", "ar-AE"]
            .map(Locale.Language.init(identifier:))
        check("a region is not a language", AppleTranslationLanguages.isSameLanguage(
            Locale.Language(identifier: "ar-EG"), Locale.Language(identifier: "ar-SA")))
        check("a script is a language", !AppleTranslationLanguages.isSameLanguage(
            Locale.Language(identifier: "zh-Hans"), Locale.Language(identifier: "zh-Hant")))
        check("Apple supports a target in any region", AppleTranslationLanguages.supports("pt", among: supported))
        check("Apple support respects script", AppleTranslationLanguages.supports("zh-TW", among: supported))
        check("an unsupported target is reported", !AppleTranslationLanguages.supports("fi", among: supported))
        let englishVariants = AppleTranslationLanguages.variants(
            of: Locale.Language(identifier: "en"), among: supported).map(\.minimalIdentifier)
        check("variants start with the language itself", englishVariants.first == "en")
        check("variants include every regional download", Set(englishVariants).isSuperset(of: ["en-GB"]))
        check(
            "variants never cross script",
            AppleTranslationLanguages.variants(
                of: Locale.Language(identifier: "zh-Hans"), among: supported)
                .allSatisfy { Locale.Language(identifier: $0.maximalIdentifier).script?.identifier == "Hans" })
        check(
            "a reader's language wins an ambiguous detection",
            AppleTranslationLanguages.weightedSource(
                hypotheses: ["nl": 0.4, "de": 0.35], readerLanguages: ["de-DE"]) == "de")
        check(
            "a clear detection still beats the reader's language",
            AppleTranslationLanguages.weightedSource(
                hypotheses: ["ja": 0.98, "en": 0.01], readerLanguages: ["en-US"]) == "ja")
        check(
            "no hypothesis means no weighted source",
            AppleTranslationLanguages.weightedSource(hypotheses: ["und": 1], readerLanguages: ["en"]) == nil)
        check(
            "a download pairs with the reader's language",
            AppleTranslationLanguages.downloadPartner(
                for: "ja", readerLanguages: ["en-US"], otherTargets: ["fr"]) == "en-US")
        check(
            "a reader-language target pairs with another target",
            AppleTranslationLanguages.downloadPartner(
                for: "en", readerLanguages: ["en-GB"], otherTargets: ["zh-CN"]) == "zh-CN")
        check(
            "a lone English target still gets a partner",
            AppleTranslationLanguages.downloadPartner(
                for: "en", readerLanguages: ["en-US"], otherTargets: []) == "zh-CN")
        check(
            "a missing target points at Translate settings",
            AppleTranslationFailure.notInstalled(language: "Japanese", isTarget: true)
                .localizedDescription.contains("Translate settings"))
        check(
            "a missing source points at System Settings",
            AppleTranslationFailure.notInstalled(language: "German", isTarget: false)
                .localizedDescription.contains("Translation Languages"))

        print(failures == 0 ? "\nTranslate: ALL PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
