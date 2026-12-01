// Compile: swiftc -swift-version 6 Spotter/Plugins/AIChat/AIModelChoice.swift Spotter/Plugins/AIChat/AIChatTypes.swift Spotter/Plugins/AIChat/AIChatSelectionPrompts.swift Spotter/Plugins/AIChat/AICommand.swift Spotter/Plugins/AIChat/AICommandStore.swift Spotter/Core/OpenRouterStream.swift Spotter/Core/OpenRouterModelCatalog.swift Tools/ai-chat-test.swift -o /tmp/ai-chat-test && /tmp/ai-chat-test
import Foundation
import CoreGraphics

@main
struct AIChatTests {
    @MainActor
    static func main() {
        var failures = 0
        func check(_ message: String, _ condition: @autoclosure () -> Bool) {
            if condition() {
                print("PASS  \(message)")
            } else {
                failures += 1
                print("FAIL  \(message)")
            }
        }

        var routedSession = AIChatSession()
        check("new sessions have no model until their first turn", routedSession.modelChoice == nil)
        routedSession.selectedModel = "local-cli/codex/test-fast"
        routedSession.selectedEffort = "high"
        check("session pins its first selected pair", routedSession.modelChoice == AIModelChoice(model: "local-cli/codex/test-fast", effort: "high"))
        let savedSession = try! JSONEncoder().encode(routedSession)
        let restoredSession = try! JSONDecoder().decode(AIChatSession.self, from: savedSession)
        check("session model survives persistence", restoredSession.modelChoice == routedSession.modelChoice)
        var legacyJSON = try! JSONSerialization.jsonObject(with: savedSession) as! [String: Any]
        legacyJSON.removeValue(forKey: "selectedModel")
        legacyJSON.removeValue(forKey: "selectedEffort")
        let legacyData = try! JSONSerialization.data(withJSONObject: legacyJSON)
        check("older sessions decode without a model", (try! JSONDecoder().decode(AIChatSession.self, from: legacyData)).modelChoice == nil)
        let jevReply = "{\"id\":\"\(UUID())\",\"role\":\"assistant\",\"text\":\"Old reply\",\"routing\":{\"model\":\"vendor/work\",\"category\":\"professional\",\"fallback\":\"uncertain\",\"webSearch\":true,\"effort\":\"medium\"}}"
        let jevMessage = try! JSONDecoder().decode(AIChatMessage.self, from: Data(jevReply.utf8))
        check("Jev-era reply metadata still decodes", jevMessage.text == "Old reply" && jevMessage.legacyModel == AIModelChoice(model: "vendor/work", effort: "medium"))
        check("an older session follows the model its replies recorded",
            AIChatSession(messages: [jevMessage]).modelChoice == AIModelChoice(model: "vendor/work", effort: "medium"))
        let reencoded = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(jevMessage)) as! [String: Any]
        check("re-encoded Jev-era metadata keeps the shape older builds decode",
            (reencoded["routing"] as? [String: Any])?["model"] as? String == "vendor/work")
        let unknownReply = jevReply.replacingOccurrences(of: "\"model\":\"vendor/work\",", with: "")
        check("unreadable reply metadata cannot erase a conversation",
            (try? JSONDecoder().decode(AIChatMessage.self, from: Data(unknownReply.utf8)))?.legacyModel == nil)
        check("new replies record no per-message model", AIChatMessage(role: .assistant, text: "New").legacyModel == nil)

        func stream(_ input: String) throws -> String {
            var parser = OpenRouterStream()
            var result = ""
            for byte in input.utf8 { result += try parser.feed(byte) ?? "" }
            try parser.finish()
            return result
        }
        let first = "data: {\"choices\":[{\"index\":0,\"delta\":{\"content\":\"你好\"}}]}\r\n\r\n"
        let last = "data: {\"choices\":[{\"delta\":{\"content\":\"🙂\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"
        check("SSE byte boundaries preserve Chinese and emoji", (try? stream(first + last)) == "你好🙂")
        check("SSE comments and empty usage do not create text", (try? stream(": keepalive\n\ndata: {\"choices\":[]}\n\n" + first + last)) == "你好🙂")
        check("SSE requires completion marker", (try? stream(first)) == nil)
        check("SSE rejects malformed data", (try? stream("data: broken\n\n")) == nil)
        check("SSE reports provider failure after content", (try? stream(first + "data: {\"error\":{\"message\":\"Disconnected\"}}\n\n")) == nil)
        check("SSE joins multiline event data", (try? stream("data: {\"choices\":\n" + "data: [{\"delta\":{\"content\":\"hello\"}}]}\n\ndata: [DONE]\n\n")) == "hello")
        check("SSE ignores role-only chunks", (try? stream("data: {\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}\n\n" + last)) == "🙂")
        check("SSE rejects oversized frames", (try? stream("data: " + String(repeating: "a", count: 1_048_577))) == nil)
        func rejectsOversizedEvent(_ input: String) -> Bool {
            var parser = OpenRouterStream()
            do {
                for byte in input.utf8 { _ = try parser.feed(byte) }
            } catch OpenRouterStream.Failure.oversized {
                return true
            } catch {}
            return false
        }
        check("SSE event bound includes multiline separators before dispatch",
            rejectsOversizedEvent(String(repeating: "data: " + String(repeating: " ", count: 2_048) + "\n", count: 512)))
        let boundedPayload = "{\"choices\":[]}"
        let exactSize = "data: " + boundedPayload + "\n" + "data: "
            + String(repeating: " ", count: 1_048_576 - boundedPayload.utf8.count - 1) + "\n\n"
        check("SSE accepts multiline payload exactly at the event limit",
            (try? stream(exactSize + "data: [DONE]\n\n")) == "")

        func message(_ role: AIChatMessage.Role, _ text: String) -> AIChatMessage {
            AIChatMessage(role: role, text: text)
        }

        let olderSession = AIChatSession(
            messages: [message(.user, "Older")], startedAt: Date(timeIntervalSince1970: 1))
        let blankSession = AIChatSession(startedAt: Date(timeIntervalSince1970: 3))
        let newerSession = AIChatSession(
            messages: [message(.user, "Newer")], startedAt: Date(timeIntervalSince1970: 2))
        check(
            "history excludes blank sessions and orders newest first",
            AIChatEngine.historySessions([olderSession, blankSession, newerSession]).map(\.id)
                == [newerSession.id, olderSession.id])

        func conversations(_ count: Int) -> [AIChatSession] {
            (1...count).map {
                AIChatSession(messages: [message(.user, "Turn \($0)")], startedAt: Date(timeIntervalSince1970: Double($0)))
            }
        }
        check("history cap is ten conversations", AIChatEngine.historyLimit == 10)
        let atCap = conversations(10)
        check("ten conversations are left unchanged",
            AIChatEngine.retainedSessions(atCap, protecting: []) == atCap)
        check("no sessions stay no sessions", AIChatEngine.retainedSessions([], protecting: []).isEmpty)
        let overCap = conversations(13)
        check("over the cap keeps the ten most recent in their original order",
            AIChatEngine.retainedSessions(overCap, protecting: []) == Array(overCap.suffix(10)))
        check("recency is the start date, not the array position",
            AIChatEngine.retainedSessions(overCap.reversed(), protecting: []) == Array(overCap.suffix(10).reversed()))
        let oldestCurrent = AIChatEngine.retainedSessions(overCap, protecting: [overCap[0].id])
        check("the current session survives as the oldest and takes one of the ten slots",
            oldestCurrent == [overCap[0]] + overCap.suffix(9))
        let currentAndWaiting = AIChatEngine.retainedSessions(overCap, protecting: [overCap[0].id, overCap[1].id])
        check("the current and the replying session are both kept",
            currentAndWaiting == Array(overCap.prefix(2)) + overCap.suffix(8))
        check("a protected recent session costs no extra slot",
            AIChatEngine.retainedSessions(overCap, protecting: [overCap[12].id]) == Array(overCap.suffix(10)))
        let blankCurrent = AIChatSession(startedAt: Date(timeIntervalSince1970: 0))
        let blankOther = AIChatSession(startedAt: Date(timeIntervalSince1970: 99))
        check("blank sessions never consume the cap",
            AIChatEngine.retainedSessions([blankCurrent] + atCap + [blankOther], protecting: [blankCurrent.id])
                == [blankCurrent] + atCap + [blankOther])
        check("a blank current session is kept while the eleventh conversation goes",
            AIChatEngine.retainedSessions([blankCurrent] + overCap, protecting: [blankCurrent.id])
                == [blankCurrent] + overCap.suffix(10))
        check("an unknown protected id changes nothing",
            AIChatEngine.retainedSessions(overCap, protecting: [UUID()]) == Array(overCap.suffix(10)))
        let sameInstant = (0..<12).map { _ in
            AIChatSession(messages: [message(.user, "Same")], startedAt: Date(timeIntervalSince1970: 5))
        }
        check("equal start dates keep the later-listed conversations",
            AIChatEngine.retainedSessions(sameInstant, protecting: []) == Array(sameInstant.suffix(10)))

        check("empty transcript stays empty", AIChatEngine.transcriptWindow([]).isEmpty)

        let short = [
            message(.user, "hello"),
            message(.assistant, "hi"),
            message(.user, "what's Swift?"),
        ]
        check(
            "a transcript under budget survives whole",
            AIChatEngine.transcriptWindow(short) == short)

        // Oldest turns drop first; order is preserved.
        let long = [
            message(.user, String(repeating: "a", count: 90)),
            message(.assistant, String(repeating: "b", count: 90)),
            message(.user, "latest question"),
        ]
        let windowed = AIChatEngine.transcriptWindow(long, budget: 120)
        check("over budget drops the oldest first", windowed.count == 2)
        check("the kept turns stay in order", windowed.map(\.text) == [
            String(repeating: "b", count: 90), "latest question",
        ])

        // The newest message always survives, even alone over budget.
        let huge = [
            message(.user, "old context"),
            message(.user, String(repeating: "x", count: 500)),
        ]
        let hugeWindow = AIChatEngine.transcriptWindow(huge, budget: 100)
        check("the latest message survives over budget", hugeWindow.count == 1)
        check("and it is the latest one", hugeWindow.first?.text.first == "x")

        // Boundary: a message landing exactly on the budget is kept.
        let exact = [
            message(.user, String(repeating: "a", count: 50)),
            message(.user, String(repeating: "b", count: 50)),
        ]
        check(
            "an exact-budget fit keeps both", AIChatEngine.transcriptWindow(exact, budget: 100).count == 2)
        let attachment = AIChatMessage.Attachment(name: "reference.pdf", kind: .pdf,
            content: String(repeating: "document ", count: 20))
        let attached = [message(.assistant, "previous"),
            AIChatMessage(role: .user, text: "Analyze this", attachments: [attachment])]
        check("attachment content counts toward the transcript budget",
            AIChatEngine.transcriptWindow(attached, budget: 100).count == 1)

        // Session titles derive from the first user turn, like Notes titles.
        check("empty session titles as New Session", AIChatEngine.sessionTitle(for: []) == "New Session")
        check(
            "the untitled fallback is that same one string",
            AIChatEngine.untitledSessionTitle == AIChatEngine.sessionTitle(for: []))
        check(
            "title is the first user turn",
            AIChatEngine.sessionTitle(for: [
                message(.user, "what is Swift?"), message(.assistant, "a language"),
            ]) == "what is Swift?")
        check(
            "title skips a leading assistant turn",
            AIChatEngine.sessionTitle(for: [
                message(.assistant, "hello"), message(.user, "hi there"),
            ]) == "hi there")
        check(
            "title collapses whitespace",
            AIChatEngine.sessionTitle(for: [message(.user, "  a\n  b   c ")]) == "a b c")
        let longTitle = AIChatEngine.sessionTitle(
            for: [message(.user, String(repeating: "word ", count: 30))], limit: 20)
        check("long titles are capped with an ellipsis", longTitle.hasSuffix("…") && longTitle.count <= 22)

        // A session's own title is what names its background-task row: an override wins, otherwise
        // the first user turn, and only a conversation with no user turn falls back to untitled.
        check(
            "a session titles itself from its first user turn",
            AIChatSession(messages: [message(.user, "why is the sky blue?")]).title
                == "why is the sky blue?")
        check(
            "an override wins over the derived title",
            AIChatSession(
                messages: [message(.user, "sky")], titleOverride: "Definition"
            ).title == "Definition")
        check(
            "a conversation with no user turn falls back to the untitled name",
            AIChatSession().title == AIChatEngine.untitledSessionTitle)
        let grammarInput = AIChatMessage.CommandInput(name: "Check Selected Text Grammar",
            text: "  Transcribe the\n meeting   notes into a tidy summary for the whole team ")
        let grammarTurn = AIChatMessage(role: .user, text: "Rendered prompt", commandInput: grammarInput)
        let grammarTitle = AIChatSession(messages: [grammarTurn], titleOverride: "Grammar Check").title
        check("a command conversation titles itself with the command and its selection",
            grammarTitle.hasPrefix("Grammar Check: Transcribe the meeting notes") && grammarTitle.hasSuffix("…"))
        check("the selection part is capped and collapsed",
            grammarTitle.count <= "Grammar Check: ".count + 41 && !grammarTitle.contains("  "))
        check("a short selection is shown whole",
            AIChatSession(messages: [AIChatMessage(role: .user, text: "p",
                commandInput: .init(name: "Define Selected Text", text: "serendipity"))], titleOverride: "Definition").title
                == "Definition: serendipity")
        check("without an override the command input names the label",
            AIChatSession(messages: [AIChatMessage(role: .user, text: "p",
                commandInput: .init(name: "Explain", text: "this"))]).title == "Explain: this")
        check("a command conversation with a blank selection keeps the label alone",
            AIChatSession(messages: [AIChatMessage(role: .user, text: "p",
                commandInput: .init(name: "Explain", text: " \n "))], titleOverride: "Explain").title == "Explain")
        check("a command conversation before its first turn reads the label",
            AIChatSession(titleOverride: "Grammar Check").title == "Grammar Check")

        // The background-task row's subtitle uses this vocabulary and nothing else.
        check(
            "the request statuses are distinct and non-empty",
            !AIChatEngine.waitingStatus.isEmpty && !AIChatEngine.replyReadyStatus.isEmpty
                && AIChatEngine.waitingStatus != AIChatEngine.replyReadyStatus)

        check("system prompt is non-empty", !AIChatEngine.systemPrompt.isEmpty)
        check(
            "roles encode as OpenRouter role strings",
            AIChatMessage.Role.user.rawValue == "user"
                && AIChatMessage.Role.assistant.rawValue == "assistant")

        for (title, icon) in [("Translation", "translate"), ("Definition", "character.book.closed"),
                              ("Grammar Check", "text.badge.checkmark")] {
            let legacy = AIChatSession(titleOverride: title)
            let encoded = try! JSONEncoder().encode(legacy)
            let decoded = try! JSONDecoder().decode(AIChatSession.self, from: encoded)
            check("old \(title) session recovers its source icon", decoded.systemImage == icon)
        }
        check("ordinary chat uses the chat icon",
              AIChatSession().systemImage == "bubble.left.and.bubble.right")
        check("typing Definition in a chat does not classify its source",
              AIChatSession(messages: [message(.user, "Definition")]).systemImage
                == "bubble.left.and.bubble.right")
        var commandSession = AIChatSession(
            titleOverride: "Definition", sourceSystemImage: "sparkles")
        commandSession.messages.append(message(.assistant, "A follow-up answer"))
        let commandRoundTrip = try! JSONDecoder().decode(
            AIChatSession.self, from: JSONEncoder().encode(commandSession))
        check("explicit command source survives sync and follow-ups",
              commandRoundTrip.systemImage == "sparkles" && commandRoundTrip == commandSession)

        let portableSession = AIChatSession(
            messages: [message(.user, "同步这个对话"), message(.assistant, "好的")],
            startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let encodedSession = try! JSONEncoder().encode(portableSession)
        let decodedSession = try! JSONDecoder().decode(AIChatSession.self, from: encodedSession)
        check("a chat session round-trips through sync JSON", decodedSession == portableSession)

        check("an empty ChatGPT prompt has no URL", AIChatEngine.chatGPTURL(for: " \n ") == nil)
        let chatGPTPrompt = "  Explain Swift & Objective-C?\n用中文回答  "
        let chatGPTURL = AIChatEngine.chatGPTURL(for: chatGPTPrompt)
        let chatGPTComponents = chatGPTURL.flatMap {
            URLComponents(url: $0, resolvingAgainstBaseURL: false)
        }
        check("ChatGPT handoff uses HTTPS", chatGPTComponents?.scheme == "https")
        check("ChatGPT handoff targets chatgpt.com", chatGPTComponents?.host == "chatgpt.com")
        check("ChatGPT handoff targets the root path", chatGPTComponents?.path == "/")
        check(
            "ChatGPT handoff uses the q query shape",
            chatGPTURL?.absoluteString.hasPrefix("https://chatgpt.com/?q=") == true)
        check(
            "ChatGPT handoff round-trips Unicode, reserved bytes and newlines",
            chatGPTComponents?.queryItems == [
                URLQueryItem(name: "q", value: "Explain Swift & Objective-C?\n用中文回答")
            ])

        // One request owns the whole chat store even while the user browses another session.
        let firstSession = UUID()
        let secondSession = UUID()
        var requests = AIChatRequestLedger()
        check("the first request begins", requests.begin(sessionID: firstSession))
        check("another session cannot start concurrently", !requests.begin(sessionID: secondSession))
        check("the owner session shows waiting", requests.phase(for: firstSession) == .waiting)
        check("a background session stays idle", requests.phase(for: secondSession) == .idle)
        check(
            "a stale completion cannot clear the owner",
            !requests.finish(sessionID: secondSession, failure: nil)
                && requests.waitingSessionID == firstSession)
        check(
            "a failure is stored on the asking session",
            requests.finish(sessionID: firstSession, failure: "Offline")
                && requests.phase(for: firstSession) == .failed("Offline"))
        check("the second session can start after completion", requests.begin(sessionID: secondSession))
        requests.cancel()
        check("cancel clears only the active request", requests.waitingSessionID == nil)
        check("an earlier session's failure survives switching", requests.phase(for: firstSession) == .failed("Offline"))
        requests.remove(sessionID: firstSession)
        check("deleting a session drops its failure", requests.phase(for: firstSession) == .idle)

        // The rendered prompt is the first user turn, so the conversation can simply continue.
        check(
            "the shipped prompts still invite follow-ups",
            AIChatSelectionPrompts.defaultDefinition.contains("follow-up")
                && AIChatSelectionPrompts.defaultGrammar.contains("if asked"))

        let effortCatalog = try! OpenRouterModelCatalog.brands(fromJSON: Data(#"{"data":[{"id":"v/a","reasoning":{"supported_efforts":["low","high","high","default","bad!"]}},{"id":"v/b","reasoning":"unknown"},{"id":"v/c","reasoning":{"supported_efforts":42}}]}"#.utf8))
        let effortModels = effortCatalog.flatMap(\.models)
        check("only catalogued, valid reasoning efforts are offered", effortModels.first(where: { $0.id == "v/a" })?.reasoningEfforts == ["low", "high"])
        check("malformed optional reasoning metadata preserves models", effortModels.count == 3 && effortModels.filter { $0.id != "v/a" }.allSatisfy { $0.reasoningEfforts.isEmpty })
        check("unsupported efforts resolve to provider default", AIReasoningEffort.resolve("max", supported: ["low"]) == nil)
        var effortCommand = AICommand.makeBuiltIn(.spelling)
        effortCommand.effort = "low"
        let effortCommands = AICommandEngine.normalized([effortCommand])
        check("command normalization preserves its effort", effortCommands.first(where: { $0.builtIn == .spelling })?.effort == "low")
        check("effort changes make a built-in resettable", !effortCommand.isDefault)
        let effortRoundTrip = try! JSONDecoder().decode(AICommand.self, from: JSONEncoder().encode(effortCommand))
        check("command effort survives backup encoding", effortRoundTrip == effortCommand)
        var legacyCommand = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(effortCommand)) as! [String: Any]
        legacyCommand.removeValue(forKey: "effort")
        let decodedLegacyCommand = try! JSONDecoder().decode(AICommand.self, from: JSONSerialization.data(withJSONObject: legacyCommand))
        check("legacy commands retain provider-default effort", decodedLegacyCommand.effort == nil && decodedLegacyCommand.model == effortCommand.model)

        // The OpenRouter model catalog behind the Settings brand → model menus.
        let payload = """
            {"data": [
              {"id": "openai/gpt-legacy", "name": "OpenAI: GPT Legacy", "created": 100,
               "architecture": {"output_modalities": ["text"]}},
              {"id": "anthropic/claude-old", "name": "Anthropic: Claude Old", "created": 200,
               "architecture": {"output_modalities": ["text"]}},
              {"id": "anthropic/claude-new", "name": "Anthropic: Claude New", "created": 900,
               "architecture": {"output_modalities": ["text"]}},
              {"id": "black-forest-labs/flux", "name": "Black Forest Labs: FLUX", "created": 800,
               "architecture": {"output_modalities": ["image"]}},
              {"id": "anthropic/claude-new", "name": "Anthropic: Duplicate", "created": 950,
               "architecture": {"output_modalities": ["text"]}},
              {"id": "deep-mind/bare-id", "created": 300}
            ]}
            """
        let brands = (try? OpenRouterModelCatalog.brands(fromJSON: Data(payload.utf8))) ?? []
        check("brands are grouped by the id prefix", brands.map(\.id) == [
            "anthropic", "deep-mind", "openai",
        ])
        check("brands sort by title", brands.map(\.title) == ["Anthropic", "Deep Mind", "OpenAI"])
        check(
            "an image-only model can't answer a chat turn",
            !brands.contains { $0.id == "black-forest-labs" })
        check(
            "models are newest first with the brand prefix stripped",
            brands.first?.models.map(\.name) == ["Claude New", "Claude Old"])
        check(
            "a repeated id keeps only its first entry",
            brands.first?.models.count == 2)
        check(
            "a nameless entry falls back to the id tail and a prettified brand",
            brands[1].models.map(\.name) == ["bare-id"])
        check(
            "a catalogued id gets a brand-qualified label",
            OpenRouterModelCatalog.label(for: "anthropic/claude-new", in: brands)
                == "Anthropic · Claude New")
        check(
            "an unknown id has no catalog label",
            OpenRouterModelCatalog.label(for: "anthropic/claude-gone", in: brands) == nil)

        // The brand-free name behind the launcher's "Ask <model>…" row.
        check(
            "a catalogued id uses the catalog's own model name",
            OpenRouterModelCatalog.modelName(for: "anthropic/claude-new", in: brands)
                == "Claude New")
        check(
            "an uncatalogued id is prettified from its tail",
            OpenRouterModelCatalog.modelName(for: "google/gemini-2.0-flash", in: brands)
                == "Gemini 2.0 Flash")
        check(
            "short vowel-free words stay acronyms",
            OpenRouterModelCatalog.modelName(for: "openai/gpt-5.1", in: []) == "GPT 5.1"
                && OpenRouterModelCatalog.modelName(for: "deepseek/deepseek-r1", in: [])
                    == "Deepseek R1")
        check(
            "an id without a vendor prefix is used whole",
            OpenRouterModelCatalog.modelName(for: "sonar-pro", in: []) == "Sonar Pro")
        check(
            "a blank id has no name",
            OpenRouterModelCatalog.modelName(for: "  ", in: brands) == nil)
        check(
            "an empty payload yields no brands",
            (try? OpenRouterModelCatalog.brands(fromJSON: Data(#"{"data": []}"#.utf8)))?.isEmpty
                == true)
        check(
            "a malformed payload throws instead of guessing",
            (try? OpenRouterModelCatalog.brands(fromJSON: Data("not json".utf8))) == nil)


        // MARK: AI commands

        // Substitution is a template render, not a chat setup: the rendered text is the turn sent.
        check(
            "the placeholder is the selection's slot",
            AICommandEngine.render(prompt: "Define {selection} briefly.", selection: "gumption")
                == "Define gumption briefly.")
        check(
            "every occurrence is substituted",
            AICommandEngine.render(
                prompt: "{selection} — now translate {selection}.", selection: "hi")
                == "hi — now translate hi.")
        check(
            "a prompt without the token gets the selection appended",
            AICommandEngine.render(prompt: "Proofread this.", selection: "teh cat")
                == "Proofread this.\n\nteh cat")
        // The pre-AI-Commands prompts had no token; appending is what makes them keep working.
        check(
            "an appended prompt is trimmed before the blank line",
            AICommandEngine.render(prompt: "  Summarize.  ", selection: "text")
                == "Summarize.\n\ntext")
        // One pass: inserted text is never rescanned, so a selection quoting the token survives.
        check(
            "a selection containing the token is inserted, not rescanned",
            AICommandEngine.render(
                prompt: "Explain {selection}.", selection: "the {selection} token")
                == "Explain the {selection} token.")
        check(
            "a selection that is only the token stays literal",
            AICommandEngine.render(prompt: "{selection}", selection: "{selection}")
                == "{selection}")
        check(
            "an empty prompt sends the selection alone",
            AICommandEngine.render(prompt: "   ", selection: "just this") == "just this")
        check(
            "an empty selection leaves no dangling blank line",
            AICommandEngine.render(prompt: "Summarize.", selection: "") == "Summarize.")
        check(
            "the placeholder is the single-brace shape quicklinks use",
            AICommand.placeholder == "{selection}")
        check(
            "all shipped prompts carry the placeholder",
            AIBuiltInCommand.allCases.allSatisfy {
                AICommandEngine.hasPlaceholder($0.defaultPrompt)
            })

        // Identity: the shipped commands keep every key they had as Selection Tools actions.
        check(
            "Define keeps its historical shortcut key",
            AICommand.shortcutDefaultsKey(forID: AIBuiltInCommand.define.id)
                == "KeyboardShortcuts_plugin.selection-tools.define")
        check(
            "Grammar keeps its historical shortcut key",
            AICommand.shortcutDefaultsKey(forID: AIBuiltInCommand.grammar.id)
                == "KeyboardShortcuts_plugin.selection-tools.grammar")
        check(
            "the shipped launcher entry ids are unchanged",
            AIBuiltInCommand.legacyCases.map(\.entryID) == [
                "command:selection-tools:define", "command:selection-tools:grammar",
            ])
        check(
            "a shipped entry id resolves to its fixed command id",
            AICommand.id(fromEntryID: "command:selection-tools:grammar")
                == AIBuiltInCommand.grammar.id)
        check(
            "the two shipped ids are distinct",
            AIBuiltInCommand.define.id != AIBuiltInCommand.grammar.id)

        let userCommand = AICommand(name: "Summarize", prompt: "Summarize {selection}.")
        check(
            "a user command gets its own shortcut namespace",
            userCommand.shortcutDefaultsKey
                == "KeyboardShortcuts_aiCommandHotkey." + userCommand.id.uuidString.lowercased())
        check(
            "a user command's entry id round-trips",
            AICommand.id(fromEntryID: userCommand.entryID) == userCommand.id)
        check(
            "an unrelated entry id is not an AI command",
            AICommand.id(fromEntryID: "command:quit") == nil)

        // A command follows the chat model unless it pins one, and a pinned id is never rewritten —
        // a model the key can no longer reach stays the command's choice.
        let chatChoice = AIModelChoice(model: "vendor/chat", effort: "low")
        check(
            "no pinned model follows the chat model and effort",
            userCommand.resolvedChoice(chat: chatChoice) == chatChoice)
        check(
            "a blank pinned model follows the chat model",
            AICommand(name: "Blank", prompt: "p", model: "   ").resolvedChoice(chat: chatChoice) == chatChoice)
        check(
            "a withdrawn model stays the command's choice",
            AICommand(name: "Pinned", prompt: "p", model: "vendor/retired-model")
                .resolvedChoice(chat: chatChoice).model == "vendor/retired-model")
        check("a command pin carries its own effort, not the chat effort",
            AICommand(name: "Pinned", prompt: "p", model: "vendor/pinned", effort: "high")
                .resolvedChoice(chat: chatChoice) == AIModelChoice(model: "vendor/pinned", effort: "high"))
        check("a pinned model with no effort uses the model default",
            AICommand(name: "Pinned", prompt: "p", model: "vendor/pinned")
                .resolvedChoice(chat: chatChoice).effort == nil)
        check("an effort without a pinned model is dropped",
            AICommand(name: "Loose", prompt: "p", effort: "high").effort == nil)
        check(
            "a withdrawn model still has a name to show",
            OpenRouterModelCatalog.modelName(for: "vendor/retired-model", in: [])
                == "Retired Model")

        // Repair: whatever was decoded, all shipped commands exist once and lead.
        let fresh = AICommandEngine.normalized([])
        check(
            "an empty list rebuilds all shipped commands, in order",
            fresh.map(\.builtIn) == [.define, .grammar, .spelling, .pronunciation])
        check(
            "the rebuilt commands carry the shipped prompts",
            fresh[0].prompt == AIBuiltInCommand.define.defaultPrompt)
        check(
            "the rebuilt commands pin their shipped fast model",
            fresh.allSatisfy { $0.model == ($0.builtIn == .spelling ? AICommand.defaultFixTextModel : AICommand.defaultBuiltInModel) })

        check("Fix Text ships with Gemini Flash Lite and minimal effort", fresh[2].model == "google/gemini-3.5-flash-lite" && fresh[2].effort == "minimal" && fresh[2].isDefault)

        let seeded = AICommandEngine.normalized(
            [],
            seed: AICommandSeed(
                prompts: [.define: "my own definition prompt"],
                models: [.grammar: "vendor/my-model"]))
        check(
            "a pre-AI-Commands prompt seeds its command",
            seeded[0].prompt == "my own definition prompt")
        check(
            "an unseeded prompt stays the shipped one",
            seeded[1].prompt == AIBuiltInCommand.grammar.defaultPrompt)
        check("a pre-AI-Commands model seeds its command", seeded[1].model == "vendor/my-model")

        let mixed = AICommandEngine.normalized([
            AICommand(name: "  Summarize  ", prompt: "  Summarize {selection}.  "),
            AICommand(name: "Summarize", prompt: "a duplicate name"),
            AICommand(name: "Define Selected Text", prompt: "shadowing a built-in"),
            AICommand(name: "Broken", prompt: "   "),
            AICommand(
                id: UUID(), name: "renamed by a hand-edit", prompt: "kept prompt",
                model: nil, builtIn: .define),
        ])
        check("shipped commands still lead", mixed.map(\.builtIn) == [.define, .grammar, .spelling, .pronunciation, nil])
        check(
            "a built-in record with the wrong id is repaired onto the fixed one",
            mixed[0].id == AIBuiltInCommand.define.id && mixed[0].prompt == "kept prompt")
        check("a built-in keeps Spotter's name", mixed[0].name == "Define Selected Text")
        check("names and prompts are trimmed", mixed[4].name == "Summarize")
        check("a duplicate name drops out", mixed.filter { $0.name == "Summarize" }.count == 1)
        check("a command with no prompt drops out", !mixed.contains { $0.name == "Broken" })
        check(
            "a user command cannot shadow a built-in's name",
            mixed.filter { $0.name == "Define Selected Text" }.count == 1)

        check(
            "a command round-trips through sync JSON",
            (try? JSONDecoder().decode(
                AICommand.self, from: JSONEncoder().encode(userCommand))) == userCommand)

        // MARK: AI command store

        let suiteName = "com.spotter.ai-command-tests.\(UUID().uuidString)"
        guard let commandDefaults = UserDefaults(suiteName: suiteName) else {
            print("FAIL  could not create an isolated UserDefaults suite")
            exit(1)
        }
        commandDefaults.removePersistentDomain(forName: suiteName)
        defer { commandDefaults.removePersistentDomain(forName: suiteName) }

        // The upgrade an existing install actually takes: prompts and models under their old keys.
        commandDefaults.set("my definition prompt", forKey: "selection-tools.definition-prompt")
        commandDefaults.set("vendor/definition-model", forKey: "openrouter.definition-model")
        commandDefaults.set("vendor/shared-model", forKey: "openrouter.model")
        let store = AICommandStore(defaults: commandDefaults)
        let symbolCommand = AICommand(name: "Test", prompt: "Test", symbol: "star")
        try! store.add(symbolCommand)
        check("command symbol persists", AICommandStore(defaults: commandDefaults).command(id: symbolCommand.id)?.systemImage == "star")
        _ = store.remove(id: symbolCommand.id)
        check("grammar capsule uses its concise name", AIChatMessage.CommandInput(name: "Check Selected Text Grammar", text: "").displayName == "Grammar Check")
        check("custom command capsule preserves its full name", AIChatMessage.CommandInput(name: "Rewrite as a customer email", text: "").displayName == "Rewrite as a customer email")
        let compactInput = AIChatMessage(role: .user, text: "Long preset instructions: selected text",
            commandInput: .init(name: "Define", text: "selected text"))
        let compactReloaded = try! JSONDecoder().decode(AIChatMessage.self, from: JSONEncoder().encode(compactInput))
        check("command presentation survives sync while retaining the actual prompt",
            compactReloaded == compactInput && compactReloaded.displayedText == "selected text"
                && compactReloaded.text == "Long preset instructions: selected text")
        check("ordinary messages retain their complete displayed text",
            AIChatMessage(role: .user, text: "Regular prompt").displayedText == "Regular prompt")
        check("the store starts with all shipped commands", store.commands.count == 4)
        check(
            "a customized prompt migrates onto its command",
            store.command(.define)?.prompt == "my definition prompt")
        check(
            "a customized model migrates onto its command",
            store.command(.define)?.model == "vendor/definition-model")
        check(
            "the one-shared-model release still migrates",
            store.command(.grammar)?.model == "vendor/shared-model")
        check(
            "a migrated prompt without the token still renders",
            store.command(.define)?.rendered(selection: "word")
                == "my definition prompt\n\nword")

        let added = try? store.add(AICommand(name: " Summarize ", prompt: " {selection} "))
        check("add trims the name", added?.name == "Summarize")
        check("add appends after the shipped commands", store.commands.last?.id == added?.id)
        check(
            "a duplicate name is refused",
            (try? store.add(AICommand(name: "summarize", prompt: "p"))) == nil)
        check(
            "an empty prompt is refused",
            (try? store.add(AICommand(name: "Blank", prompt: "  "))) == nil)
        check(
            "a name colliding with a built-in is refused",
            (try? store.add(AICommand(name: "Define Selected Text", prompt: "p"))) == nil)

        store.setModel(nil, for: AIBuiltInCommand.define.id)
        check("a command can go back to the chat model", store.command(.define)?.model == nil)
        store.reset(.define)
        check(
            "reset restores the shipped prompt",
            store.command(.define)?.prompt == AIBuiltInCommand.define.defaultPrompt)
        check("reset restores the shipped model", store.command(.define)?.isDefault == true)
        check(
            "a shipped command cannot be removed",
            store.remove(id: AIBuiltInCommand.define.id) == nil)
        check("the shipped command is still there", store.commands.count == 5)

        let reloaded = AICommandStore(defaults: commandDefaults)
        check("commands persist across a relaunch", reloaded.commands == store.commands)
        check("a user command survives the relaunch", reloaded.commands.last?.name == "Summarize")

        if let addedID = added?.id {
            check("a user command can be removed", store.remove(id: addedID) != nil)
        }
        check("removal leaves the shipped commands", store.commands.count == 4)

        check(
            "replace repairs an imported list",
            store.replace(with: [AICommand(name: "Imported", prompt: "{selection}")]) == 5)
        check(
            "an import can never drop a shipped command",
            store.commands.map(\.builtIn) == [.define, .grammar, .spelling, .pronunciation, nil])

        check("all built-ins have distinct stable identities", Set(AIBuiltInCommand.allCases.map(\.id)).count == 4)
        for kind in [AIBuiltInCommand.spelling, .pronunciation] {
            let command = AICommand.makeBuiltIn(kind)
            check("new built-in entry resolves", AICommand.id(fromEntryID: command.entryID) == kind.id)
            check("new built-in uses UUID shortcut namespace", command.shortcutDefaultsKey == "KeyboardShortcuts_aiCommandHotkey." + kind.id.uuidString.lowercased())
            check("new built-in has no invented legacy prompt or model", kind.legacyPromptKey == nil && kind.legacyModelKey == nil)
            check("new command JSON preserves built-in identity", (try? JSONDecoder().decode(AICommand.self, from: JSONEncoder().encode(command))) == command)
            check("new command capsule uses concise title", AIChatMessage.CommandInput(name: command.name, text: "text").displayName == command.sessionTitle)
            check("new command preserves selected text verbatim", command.rendered(selection: "teh\n{selection} café").hasSuffix("teh\n{selection} café"))
            store.setPrompt("Custom {selection}", for: kind.id)
            store.setModel("vendor/custom", for: kind.id)
            var customized = store.command(kind)!
            customized.symbol = "star"
            try! store.update(customized)
            check("new built-in customizations persist", AICommandStore(defaults: commandDefaults).command(kind) == customized)
            check("new built-in cannot be deleted", store.remove(id: kind.id) == nil)
            store.reset(kind)
            check("new built-in resets prompt model and icon", store.command(kind) == command)
        }
        var oldDefinition = AICommand.makeBuiltIn(.define)
        oldDefinition.prompt = "Preserve my customized definition"
        oldDefinition.model = "vendor/my-choice"
        oldDefinition.symbol = "star"
        let previousCommands = [oldDefinition, AICommand.makeBuiltIn(.grammar), userCommand]
        commandDefaults.set(try! JSONEncoder().encode(previousCommands), forKey: "ai-commands")
        let upgraded = AICommandStore(defaults: commandDefaults)
        check("upgrade from two built-ins adds both commands", upgraded.commands.map(\.builtIn) == [.define, .grammar, .spelling, .pronunciation, nil])
        check("upgrade preserves existing built-in customization", upgraded.command(.define) == oldDefinition)
        check("upgrade preserves custom commands", upgraded.command(id: userCommand.id) == userCommand)
        check("new built-ins ignore legacy shared model", upgraded.command(.spelling)?.isDefault == true && upgraded.command(.pronunciation)?.isDefault == true)
        check("upgrade is idempotent across relaunch", AICommandStore(defaults: commandDefaults).commands == upgraded.commands)

        let oldShortcutIDs = AICommandEngine.shortcutReplacementIDs(knownIDs: nil, boundIDs: [], localCommands: upgraded.commands)
        check("old sync cannot clear newly shipped default shortcuts", !oldShortcutIDs.contains(AIBuiltInCommand.spelling.id) && !oldShortcutIDs.contains(AIBuiltInCommand.pronunciation.id))
        check("old sync still clears legacy and custom bindings", oldShortcutIDs.contains(AIBuiltInCommand.define.id) && oldShortcutIDs.contains(userCommand.id))
        let knownShortcutIDs = AICommandEngine.shortcutReplacementIDs(knownIDs: upgraded.commands.map(\.id), boundIDs: [], localCommands: upgraded.commands)
        check("new sync can deliberately clear shipped default shortcuts", knownShortcutIDs.contains(AIBuiltInCommand.spelling.id) && knownShortcutIDs.contains(AIBuiltInCommand.pronunciation.id))
        check("old sync can supply a new command binding", AICommandEngine.shortcutReplacementIDs(knownIDs: nil, boundIDs: [AIBuiltInCommand.spelling.id], localCommands: []).contains(AIBuiltInCommand.spelling.id))

        let routing = AILegacyRouting(everydayModel: "vendor/fast", professionalModel: "vendor/work",
            reasoningModel: "", everydayEffort: "low", professionalEffort: "medium", reasoningEffort: "xhigh")
        func presetCommand(_ category: String, id: UUID = UUID(), builtIn: AIBuiltInCommand? = nil) -> AICommand {
            var json: [String: Any] = ["id": id.uuidString, "name": builtIn?.name ?? "Preset \(category)",
                "prompt": "Fix {selection}", "preset": category]
            if let builtIn { json["builtIn"] = builtIn.rawValue }
            return try! JSONDecoder().decode(AICommand.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let professional = AICommandEngine.normalized([presetCommand("professional")], legacyRouting: routing).last!
        check("a category pin resolves once to that category's pair",
            professional.model == "vendor/work" && professional.effort == "medium" && professional.legacyPreset == nil)
        let unsetTier = AICommandEngine.normalized([presetCommand("reasoning")], legacyRouting: routing).last!
        check("an unset tier falls back to following the chat model", unsetTier.model == nil && unsetTier.effort == nil)
        let noRouting = AICommandEngine.normalized([presetCommand("everyday")]).last!
        check("a category pin without mappings follows the chat model", noRouting.model == nil && noRouting.legacyPreset == nil)
        let shippedReasoning = AICommandEngine.normalized([presetCommand("reasoning")], legacyRouting: .shipped).last!
        check("an install that never saved mappings resolves the shipped tier",
            shippedReasoning.model == AIModelChoice.defaultChat.model && shippedReasoning.effort == "xhigh")
        let fixPreset = AICommandEngine.normalized([presetCommand("everyday", id: AIBuiltInCommand.spelling.id, builtIn: .spelling)], legacyRouting: routing)
        check("a built-in's category pin resolves too", fixPreset.first { $0.builtIn == .spelling }?.model == "vendor/fast")
        let encodedPreset = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(presetCommand("everyday"))) as! [String: Any]
        check("the category pin is never written back", encodedPreset["preset"] == nil)

        let presetSuite = "spotter-command-presets-" + UUID().uuidString
        let presetDefaults = UserDefaults(suiteName: presetSuite)!
        defer { presetDefaults.removePersistentDomain(forName: presetSuite) }
        let storedPreset = presetCommand("professional")
        presetDefaults.set(try! JSONEncoder().encode([storedPreset]).replacingPreset(storedPreset.id, "professional"), forKey: "ai-commands")
        let migratedStore = AICommandStore(defaults: presetDefaults, legacyRouting: routing)
        check("the store migrates a stored category pin at launch",
            migratedStore.command(id: storedPreset.id)?.model == "vendor/work" && migratedStore.command(id: storedPreset.id)?.effort == "medium")
        check("the migrated pair is persisted, so a later launch needs no mappings",
            AICommandStore(defaults: presetDefaults).command(id: storedPreset.id)?.model == "vendor/work")
        let replaced = AICommandStore(defaults: UserDefaults(suiteName: presetSuite + ".import")!)
        replaced.replace(with: [presetCommand("everyday", id: storedPreset.id)], legacyRouting: routing)
        check("an imported Jev-era command resolves against the file's mappings", replaced.command(id: storedPreset.id)?.model == "vendor/fast")
        UserDefaults().removePersistentDomain(forName: presetSuite + ".import")
        let savedPinned = try! migratedStore.add(AICommand(name: "Follow", prompt: "p", model: "vendor/x", effort: "high"))
        migratedStore.setModel("vendor/pinned", for: savedPinned.id)
        check("choosing another model resets the command's effort",
            migratedStore.command(id: savedPinned.id)?.model == "vendor/pinned" && migratedStore.command(id: savedPinned.id)?.effort == nil)

        for reason in ["stop", "length", "content_filter", "tool_calls", ""] {
            var parser = OpenRouterStream(requiresCompleteReply: true)
            let finish = reason.isEmpty ? "" : "data: {\"choices\":[{\"finish_reason\":\"\(reason)\"}]}\n\n"
            let wire = "data: {\"choices\":[{\"delta\":{\"content\":\"the\"}}]}\n\n" + finish + "data: [DONE]\n\n"
            do {
                for byte in wire.utf8 { _ = try parser.feed(byte) }
                try parser.finish()
                check("replacement requires a successful stop: \(reason)", reason == "stop")
            } catch {
                check("truncated or unconfirmed replacement is rejected: \(reason)", reason != "stop")
            }
        }
        check("one word fixes spelling", AISpellingResponse.scope(for: "recieved") == .spelling)
        check("two words retain spelling scope", AISpellingResponse.scope(for: "teh mesage") == .spelling)
        check("three words fix grammar", AISpellingResponse.scope(for: "She go yesterday") == .grammar)
        check("line breaks count as word boundaries", AISpellingResponse.scope(for: "She\ngo\nyesterday") == .grammar)
        check("punctuation does not inflate the word count", AISpellingResponse.scope(for: "hello, world!") == .spelling)
        check("CJK sentences use native word segmentation", AISpellingResponse.scope(for: "我们昨天去公园玩了") == .grammar)
        var legacyFix = AICommand.makeBuiltIn(.spelling)
        legacyFix.prompt = AIChatSelectionPrompts.legacySpelling
        legacyFix.model = "custom-model"
        legacyFix.effort = "low"
        let migratedFix = AICommandEngine.normalized([legacyFix]).first { $0.builtIn == .spelling }!
        check("old shipped prompt upgrades without losing model or effort", migratedFix.prompt == AIChatSelectionPrompts.defaultSpelling && migratedFix.model == "custom-model" && migratedFix.effort == "low")
        legacyFix.prompt = "My custom editing prompt"
        check("custom correction prompts survive migration", AICommandEngine.normalized([legacyFix]).first { $0.builtIn == .spelling }?.prompt == legacyFix.prompt)
        check("only built-in spelling replaces the selection", AIBuiltInCommand.allCases.filter { AICommand.makeBuiltIn($0).replacesSelection } == [.spelling])
        check("a custom spelling-named command stays in chat", !AICommand(name: "Fix Spelling", prompt: "Fix this").replacesSelection)
        check("spelling response preserves whitespace and line breaks", (try? AISpellingResponse.replacement("  the\nword  ", original: "  teh\nword  ")) == "  the\nword  ")
        check("CLI trimming cannot remove selection boundary whitespace", (try? AISpellingResponse.replacement("the", original: " \nteh\t")) == " \nthe\t")
        check("model trailing newline is not added to the selection", (try? AISpellingResponse.replacement("the\n", original: "teh")) == "the")
        check("unchanged JSON remains literal text", (try? AISpellingResponse.replacement("{\"a\":1}", original: "{\"a\":1}")) == "{\"a\":1}")
        check("unchanged code fences remain literal text", (try? AISpellingResponse.replacement("```text\nword\n```", original: "```text\nword\n```")) != nil)
        for reply in ["", " \n", "```text\nthe\n```", "{\"corrected\":\"the\"}", "the\0", String(repeating: "x", count: AISpellingResponse.maximumBytes + 1)] {
            check("unsafe spelling output is rejected", (try? AISpellingResponse.replacement(reply, original: "teh")) == nil)
        }

        print(failures == 0 ? "\nAI Chat: ALL PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}

private extension Data {
    // JSONEncoder never writes `preset` now, so the fixture adds it back the way a Jev-era build stored it.
    func replacingPreset(_ id: UUID, _ category: String) -> Data {
        var array = try! JSONSerialization.jsonObject(with: self) as! [[String: Any]]
        for index in array.indices where array[index]["id"] as? String == id.uuidString { array[index]["preset"] = category }
        return try! JSONSerialization.data(withJSONObject: array)
    }
}
