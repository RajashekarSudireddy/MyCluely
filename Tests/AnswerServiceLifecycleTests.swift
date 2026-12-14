import Foundation
import Darwin

// The production convenience entry point is not used by these request tests.
// A singleton access fails immediately instead of touching real credentials.
@MainActor
final class AuthManager {
    static var shared: AuthManager { fatalError("Offline answer tests must not access authentication") }
    var isAuthenticated = false
    var sessionID = UUID()
}

@MainActor
final class AppState {
    static var shared: AppState { fatalError("Offline answer tests must not access application state") }
    var activeQA: QAItem?
    var apiKey = ""
    var modelName = ""
    var openRouterApiKey = ""
    var openRouterModelName = ""
    var usesOpenRouterAnswers = false
    var liveTranscript = ""
}

@MainActor
final class ListeningSessionController {
    static var shared: ListeningSessionController { fatalError("Offline answer tests must not access the application session") }
    var allowsManualAnswerGeneration = false
}

private enum AnswerFixtureError: Error { case providerUnavailable }

@MainActor
private final class AnswerSuspension {
    private var continuation: CheckedContinuation<String, Error>?
    var isWaiting: Bool { continuation != nil }

    func wait() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            AnswerServiceLifecycleTestsRunner.check(self.continuation == nil, "Use each answer suspension once")
            self.continuation = continuation
        }
    }

    func resume(with result: Result<String, Error>) {
        guard let continuation else {
            AnswerServiceLifecycleTestsRunner.check(false, "Resume a waiting answer request")
            return
        }
        self.continuation = nil
        continuation.resume(with: result)
    }
}

private final class MockBoundedURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (statusCode: Int, headers: [String: String], chunks: [Data]))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let config = Self.handler?(request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: config.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: config.headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for chunk in config.chunks {
            client?.urlProtocol(self, didLoad: chunk)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@main
struct AnswerServiceLifecycleTestsRunner {
    private static let fixtureKey = "fixture-key"

    @MainActor
    static func check(_ condition: Bool, _ message: String) {
        guard condition else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    @MainActor
    static func waitUntil(_ condition: () -> Bool, _ message: String) async {
        let deadline = Date().addingTimeInterval(2)
        while !condition() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        check(condition(), message)
    }

    @MainActor
    static func main() async {
        await testLateSuccessAfterCancellation()
        await testNoFallbackAfterCancellation()
        await testDismissedItem()
        await testOldResponseAfterNewRequest()
        await testSuccessfulFallback()
        await testMissingKey()
        await testAuthenticationErrorFastFail()
        await testTranscriptContextInclusionAndBounding()
        testPayloadTokenBudgetAndThoughtFiltering()
        await testOpenRouterFallbackChain()
        await testBoundedHTTPResponsesAndAnswerCharacterCap()
        print("PASS: answer cancellation, stale response isolation, dismissed items, fallback suppression, successful fallback, missing-key handling, 401/403 fast-fail, transcript context, 1024 token budget, OpenRouter support, 1 MB response cap and 32k answer cap")
    }

    @MainActor
    private static func testLateSuccessAfterCancellation() async {
        let response = AnswerSuspension()
        var returns = 0
        var updates: [QAItem] = []
        let service = AnswerService(request: { _, _, _ in
            let answer = try await response.wait()
            returns += 1
            return answer
        })
        service.generateAnswer(for: QAItem(question: "Fixture question"), apiKey: fixtureKey, preferredModel: "fixture-model", isCurrent: { true }, onUpdate: { updates.append($0) })
        await waitUntil({ response.isWaiting }, "Suspend the answer before Stop")
        let updateCount = updates.count
        service.cancelAll()
        response.resume(with: .success("Late fixture answer"))
        await waitUntil({ returns == 1 }, "Return the late answer")
        check(updates.count == updateCount && updates.last?.status == .generating, "A canceled answer must not update the item")
    }

    @MainActor
    private static func testNoFallbackAfterCancellation() async {
        for failure in [AnswerFixtureError.providerUnavailable as Error, CancellationError(), URLError(.cancelled)] {
            let response = AnswerSuspension()
            var attempts = 0
            var returns = 0
            var updates: [QAItem] = []
            let service = AnswerService(request: { _, _, _ in
                attempts += 1
                do {
                    let answer = try await response.wait()
                    returns += 1
                    return answer
                } catch {
                    returns += 1
                    throw error
                }
            })
            service.generateAnswer(for: QAItem(question: "Fixture cancellation question"), apiKey: fixtureKey, preferredModel: "fixture-model", isCurrent: { true }, onUpdate: { updates.append($0) })
            await waitUntil({ response.isWaiting }, "Suspend the request before cancellation")
            let updateCount = updates.count
            service.cancelAll()
            response.resume(with: .failure(failure))
            await waitUntil({ returns == 1 }, "Return the canceled request failure")
            check(attempts == 1 && updates.count == updateCount, "Cancellation must not start a fallback or publish an error")
        }
    }

    @MainActor
    private static func testDismissedItem() async {
        let response = AnswerSuspension()
        var isCurrent = true
        var returns = 0
        var updates: [QAItem] = []
        let service = AnswerService(request: { _, _, _ in
            let answer = try await response.wait()
            returns += 1
            return answer
        })
        service.generateAnswer(for: QAItem(question: "Fixture dismissed question"), apiKey: fixtureKey, preferredModel: "fixture-model", isCurrent: { isCurrent }, onUpdate: { updates.append($0) })
        await waitUntil({ response.isWaiting }, "Suspend the answer before the item is dismissed")
        let updateCount = updates.count
        isCurrent = false
        response.resume(with: .success("Dismissed fixture answer"))
        await waitUntil({ returns == 1 }, "Return the dismissed item response")
        check(updates.count == updateCount, "A late answer must not restore a dismissed item")
    }

    @MainActor
    private static func testOldResponseAfterNewRequest() async {
        let oldResponse = AnswerSuspension()
        let oldItem = QAItem(question: "Old fixture question")
        let newItem = QAItem(question: "New fixture question")
        var returns = 0
        var updates: [QAItem] = []
        let service = AnswerService(request: { question, _, _ in
            if question == oldItem.question {
                let answer = try await oldResponse.wait()
                returns += 1
                return answer
            }
            returns += 1
            return "Current fixture answer"
        })
        service.generateAnswer(for: oldItem, apiKey: fixtureKey, preferredModel: "fixture-model", isCurrent: { true }, onUpdate: { updates.append($0) })
        await waitUntil({ oldResponse.isWaiting }, "Suspend the old answer")
        service.generateAnswer(for: newItem, apiKey: fixtureKey, preferredModel: "fixture-model", isCurrent: { true }, onUpdate: { updates.append($0) })
        await waitUntil({ updates.last?.status == .completed }, "Complete the new answer")
        let updateCount = updates.count
        oldResponse.resume(with: .success("Stale fixture answer"))
        await waitUntil({ returns == 2 }, "Return the superseded answer")
        check(updates.count == updateCount && updates.last?.id == newItem.id, "A stale answer cannot replace the new question")
        check(updates.last?.answer == "Current fixture answer", "Keep the current answer after an old response returns")
    }

    @MainActor
    private static func testSuccessfulFallback() async {
        var models: [String] = []
        var updates: [QAItem] = []
        let service = AnswerService(request: { _, _, model in
            models.append(model)
            if models.count == 1 { throw AnswerFixtureError.providerUnavailable }
            return "Fixture fallback answer"
        })
        service.generateAnswer(for: QAItem(question: "Fixture fallback question"), apiKey: fixtureKey, preferredModel: "fixture-preferred", isCurrent: { true }, onUpdate: { updates.append($0) })
        await waitUntil({ updates.last?.status == .completed }, "Complete a valid fallback request")
        check(models == ["fixture-preferred", "gemini-3.8-flash"], "Try the preferred model followed by the primary fallback")
        check(updates.last?.answer == "Fixture fallback answer", "Publish the successful fallback response")
        check(updates.last?.providerLabel == "Gemini 3.8 Flash", "Stamp the resolved fallback model label onto the completed QAItem")
    }

    @MainActor
    private static func testMissingKey() async {
        var attempts = 0
        var updates: [QAItem] = []
        let service = AnswerService(request: { _, _, _ in
            attempts += 1
            return "Unexpected fixture answer"
        })
        service.generateAnswer(for: QAItem(question: "Fixture missing-key question"), apiKey: "", preferredModel: "fixture-model", isCurrent: { true }, onUpdate: { updates.append($0) })
        await waitUntil({ updates.last?.status == .completed }, "Complete missing-key guidance")
        check(attempts == 0, "A missing key must not make a provider request")
        check(updates.last?.answer.contains("API key") == true, "Show useful missing-key guidance")
    }

    @MainActor
    private static func testAuthenticationErrorFastFail() async {
        let authErrors: [Error] = [
            AnswerServiceError.authenticationFailed(statusCode: 401),
            NSError(domain: "GeminiAPI", code: 403, userInfo: [NSLocalizedDescriptionKey: "HTTP 403 error."])
        ]

        for authError in authErrors {
            var triedModels: [String] = []
            var updates: [QAItem] = []
            let service = AnswerService(request: { _, _, model in
                triedModels.append(model)
                throw authError
            })
            service.generateAnswer(
                for: QAItem(question: "Fixture 401/403 question"),
                apiKey: fixtureKey,
                preferredModel: "gemini-3.8-flash",
                isCurrent: { true },
                onUpdate: { updates.append($0) }
            )
            await waitUntil({
                if case .error = updates.last?.status { return true }
                return false
            }, "Publish fast-fail authentication error")
            check(triedModels == ["gemini-3.8-flash"], "HTTP 401/403 must fail fast without retrying fallback models")
            if case .error(let msg) = updates.last?.status {
                check(msg.localizedCaseInsensitiveContains("API key"), "Surface actionable API key message on 401/403")
            } else {
                check(false, "Expected .error status on 401/403")
            }
        }
    }

    @MainActor
    private static func testTranscriptContextInclusionAndBounding() async {
        var capturedPrompts: [String] = []
        var updates: [QAItem] = []
        let service = AnswerService(promptRequest: { prompt, _, _, _ in
            capturedPrompts.append(prompt)
            return "Contextual fixture answer"
        })

        // 1. Empty transcript context -> concise single-line question prompt
        service.generateAnswer(
            for: QAItem(question: "Why did they pick that?"),
            apiKey: fixtureKey,
            preferredModel: "gemini-3.8-flash",
            transcriptContext: "   ",
            isCurrent: { true },
            onUpdate: { updates.append($0) }
        )
        await waitUntil({ updates.last?.status == .completed }, "Complete empty-context request")
        check(capturedPrompts.last == "Answer this question directly and concisely: Why did they pick that?", "Omit transcript block when liveTranscript is empty")

        // 2. Long transcript (> 600 chars) -> bounded to last 600 chars alongside question
        updates.removeAll()
        let droppedPrefix = "DROPPED_PREFIX_" + String(repeating: "a", count: 400)
        let retainedTail = "RETAINED_TAIL_POSTGRESQL_" + String(repeating: "b", count: 550)
        let longTranscript = droppedPrefix + retainedTail
        service.generateAnswer(
            for: QAItem(question: "Why did they pick that?"),
            apiKey: fixtureKey,
            preferredModel: "gemini-3.8-flash",
            transcriptContext: longTranscript,
            isCurrent: { true },
            onUpdate: { updates.append($0) }
        )
        await waitUntil({ updates.last?.status == .completed }, "Complete bounded-context request")
        guard let contextualPrompt = capturedPrompts.last else {
            check(false, "Capture contextual user prompt")
            return
        }
        check(contextualPrompt.contains("Recent conversation transcript context:"), "Include transcript context header when non-empty")
        check(!contextualPrompt.contains("DROPPED_PREFIX_"), "Truncate transcript context older than 600 characters")
        check(contextualPrompt.contains("RETAINED_TAIL_POSTGRESQL_"), "Retain recent tail of liveTranscript")
        check(contextualPrompt.hasSuffix("Answer this question directly and concisely: Why did they pick that?"), "Append the detected question after context")
    }

    @MainActor
    private static func testPayloadTokenBudgetAndThoughtFiltering() {
        check(AnswerService.maxOutputTokens == 1024, "Configure maxOutputTokens to 1024 for Gemini 3.8 series")

        let restPrompt = AnswerService.buildSystemPrompt(isLiveAudioStream: false)
        let livePrompt = AnswerService.buildSystemPrompt(isLiveAudioStream: true)
        check(restPrompt.contains("Never refuse") && livePrompt.contains("Never refuse"), "Enforce anti-refusal rule across REST and Live system prompts")
        check(restPrompt.contains("compact bullet points") && livePrompt.contains("compact bullet points"), "Require compact bullet points for list and release questions")
        check(!restPrompt.contains("cannot be verified") && !livePrompt.contains("cannot be verified"), "Omit disclaimer refusal trigger from both prompts")
        check(restPrompt.contains("concrete facts") && livePrompt.contains("remain completely silent"), "Share factual guidance across prompts and preserve silence rule on Live")

        let proPayload = AnswerService.makeRequestPayload(userPrompt: "Test prompt", model: "gemini-3.8-pro")
        let proGenConfig = proPayload["generationConfig"] as? [String: Any]
        check(proGenConfig?["maxOutputTokens"] as? Int == 1024, "Set maxOutputTokens to 1024 on gemini-3.8-pro")
        check(proGenConfig?["thinkingConfig"] == nil, "Allow native reasoning on gemini-3.8-pro")
        let proTools = proPayload["tools"] as? [[String: Any]]
        check(proTools?.contains(where: { $0["googleSearch"] != nil }) == true, "Include googleSearch grounding tool on gemini-3.8-pro by default")

        let flashPayload = AnswerService.makeRequestPayload(userPrompt: "Test prompt", model: "gemini-3.8-flash")
        let flashGenConfig = flashPayload["generationConfig"] as? [String: Any]
        let flashThinking = flashGenConfig?["thinkingConfig"] as? [String: Any]
        check(flashThinking?["thinkingBudget"] as? Int == 0, "Keep thinkingBudget 0 on gemini-3.8-flash for low latency")
        let flashTools = flashPayload["tools"] as? [[String: Any]]
        check(flashTools?.contains(where: { $0["googleSearch"] != nil }) == true, "Include googleSearch grounding tool on gemini-3.8-flash by default")

        let fallbackFlashPayload = AnswerService.makeRequestPayload(userPrompt: "Test prompt", model: "gemini-3.8-flash", enableGoogleSearch: false)
        check(fallbackFlashPayload["tools"] == nil, "Omit googleSearch tools when fallback disables search grounding")

        let responseJSON: [String: Any] = [
            "candidates": [
                [
                    "content": [
                        "parts": [
                            ["thought": true, "text": "Internal reasoning step that must not appear in HUD."],
                            ["text": "  Direct concise answer.  "]
                        ]
                    ]
                ]
            ]
        ]
        let data = try! JSONSerialization.data(withJSONObject: responseJSON)
        let extracted = try? AnswerService.extractAnswerText(from: data)
        check(extracted == "Direct concise answer.", "Filter out thought parts when extracting Gemini REST response")

        // OpenRouter Chat Completions payload and extraction checks
        let orPayload = AnswerService.makeOpenRouterRequestPayload(userPrompt: "Test prompt", model: "openrouter/auto")
        check(orPayload["model"] as? String == "openrouter/auto", "Set OpenRouter model in request payload")
        check(orPayload["max_tokens"] as? Int == 1024, "Set max_tokens to 1024 on OpenRouter payload")
        let orMessages = orPayload["messages"] as? [[String: Any]]
        check(
            orMessages?.count == 2
            && (orMessages?.first?["content"] as? String) == AnswerService.systemPrompt
            && (orMessages?.last?["content"] as? String) == "Test prompt",
            "Include shared system prompt and user messages in OpenRouter payload"
        )

        let orStringJSON: [String: Any] = [
            "choices": [
                ["message": ["content": "  OpenRouter direct answer.  "]]
            ]
        ]
        let orStringData = try! JSONSerialization.data(withJSONObject: orStringJSON)
        check((try? AnswerService.extractOpenRouterAnswerText(from: orStringData)) == "OpenRouter direct answer.", "Extract string message content from OpenRouter response")

        let orPartsJSON: [String: Any] = [
            "choices": [
                [
                    "message": [
                        "content": [
                            ["type": "reasoning", "text": "Hidden reasoning."],
                            ["type": "text", "text": "  Part-based OpenRouter answer.  "]
                        ]
                    ]
                ]
            ]
        ]
        let orPartsData = try! JSONSerialization.data(withJSONObject: orPartsJSON)
        check((try? AnswerService.extractOpenRouterAnswerText(from: orPartsData)) == "Part-based OpenRouter answer.", "Extract text parts while filtering reasoning parts in OpenRouter response")
    }

    @MainActor
    private static func testOpenRouterFallbackChain() async {
        var models: [String] = []
        var updates: [QAItem] = []
        let service = AnswerService(request: { _, _, model in
            models.append(model)
            if models.count == 1 { throw AnswerFixtureError.providerUnavailable }
            return "OpenRouter fallback answer"
        })
        service.generateAnswer(
            for: QAItem(question: "Fixture OpenRouter question"),
            apiKey: fixtureKey,
            preferredModel: "anthropic/claude-3.7-sonnet",
            backend: .openRouter,
            isCurrent: { true },
            onUpdate: { updates.append($0) }
        )
        await waitUntil({ updates.last?.status == .completed }, "Complete OpenRouter fallback request")
        check(models == ["anthropic/claude-3.7-sonnet", "openrouter/auto"], "OpenRouter tries preferred model followed by openrouter/auto fallback")
        check(updates.last?.answer == "OpenRouter fallback answer", "Publish OpenRouter fallback response")
        check(updates.last?.providerLabel == "OpenRouter · openrouter/auto", "Stamp resolved OpenRouter fallback model label")

        // Header-authenticated API key verification requests (never query params)
        check(AnswerService.makeVerificationRequest(apiKey: "   ", provider: .gemini) == nil, "Reject blank API key verification request")
        let geminiReq = AnswerService.makeVerificationRequest(apiKey: fixtureKey, provider: .gemini)
        check(geminiReq?.value(forHTTPHeaderField: "x-goog-api-key") == fixtureKey && geminiReq?.url?.query?.contains(fixtureKey) == false, "Gemini key verification uses x-goog-api-key header without URL query leakage")
        let openAIReq = AnswerService.makeVerificationRequest(apiKey: fixtureKey, provider: .openAI)
        check(openAIReq?.value(forHTTPHeaderField: "Authorization") == "Bearer \(fixtureKey)", "OpenAI key verification uses Authorization Bearer header")
        let openRouterReq = AnswerService.makeVerificationRequest(apiKey: fixtureKey, provider: .openRouter)
        check(openRouterReq?.value(forHTTPHeaderField: "Authorization") == "Bearer \(fixtureKey)" && openRouterReq?.value(forHTTPHeaderField: "X-Title") == "MyCluely", "OpenRouter key verification uses Authorization Bearer and app headers")
    }

    @MainActor
    private static func testBoundedHTTPResponsesAndAnswerCharacterCap() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockBoundedURLProtocol.self]
        let mockSession = URLSession(configuration: config)
        defer { MockBoundedURLProtocol.handler = nil }

        let testURL = URL(string: "https://example.invalid/v1/test")!

        // 1. Oversized Content-Length (> 1 MB) must be rejected immediately
        MockBoundedURLProtocol.handler = { _ in
            (
                statusCode: 200,
                headers: ["Content-Length": "\(AnswerService.maxResponseBytes + 1)"],
                chunks: [Data(repeating: 0x41, count: 64)]
            )
        }
        var headerCapThrew = false
        do {
            _ = try await AnswerService.readBoundedResponseData(for: URLRequest(url: testURL), using: mockSession)
        } catch AnswerServiceError.responseTooLarge {
            headerCapThrew = true
        } catch {
            check(false, "Expected AnswerServiceError.responseTooLarge on oversized Content-Length, got \(error)")
        }
        check(headerCapThrew, "Reject HTTP responses whose Content-Length exceeds 1 MB")

        // 2. Streaming/chunked response without Content-Length exceeding 1 MB must abort cleanly
        let chunkSize = 65_536
        let overflowChunks = Array(repeating: Data(repeating: 0x42, count: chunkSize), count: 16) + [Data([0x43])]
        MockBoundedURLProtocol.handler = { _ in
            (statusCode: 200, headers: [:], chunks: overflowChunks)
        }
        var streamCapThrew = false
        do {
            _ = try await AnswerService.readBoundedResponseData(for: URLRequest(url: testURL), using: mockSession)
        } catch AnswerServiceError.responseTooLarge {
            streamCapThrew = true
        } catch {
            check(false, "Expected AnswerServiceError.responseTooLarge on > 1 MB stream, got \(error)")
        }
        check(streamCapThrew, "Abort streaming HTTP responses once received bytes exceed 1 MB")

        // 3. verifyAPIKey using bounded reader fails cleanly on oversized response
        let boundedService = AnswerService(session: mockSession)
        let verifyResult = await boundedService.verifyAPIKey(fixtureKey, provider: .gemini)
        if case .failed(let msg) = verifyResult {
            check(msg.localizedCaseInsensitiveContains("size"), "Surface size-limit failure from verifyAPIKey on oversized body")
        } else {
            check(false, "Expected .failed from verifyAPIKey on oversized response")
        }

        // 4. Valid response within 1 MB succeeds
        let smallBody = Data("{\"ok\":true}".utf8)
        MockBoundedURLProtocol.handler = { _ in
            (statusCode: 200, headers: ["Content-Length": "\(smallBody.count)"], chunks: [smallBody])
        }
        do {
            let (received, _) = try await AnswerService.readBoundedResponseData(for: URLRequest(url: testURL), using: mockSession)
            check(received == smallBody, "Accept bounded HTTP response within 1 MB limit")
        } catch {
            check(false, "Expected valid <= 1 MB HTTP response to succeed, got \(error)")
        }

        // 5. Gemini and OpenRouter extracted answers are capped at 32,000 characters
        let oversizedText = String(repeating: "G", count: AnswerService.maxAnswerCharacters + 8_000)
        let oversizedGeminiJSON: [String: Any] = [
            "candidates": [
                ["content": ["parts": [["text": oversizedText]]]]
            ]
        ]
        let oversizedGeminiData = try! JSONSerialization.data(withJSONObject: oversizedGeminiJSON)
        let boundedGemini = try! AnswerService.extractAnswerText(from: oversizedGeminiData)
        check(boundedGemini.count == AnswerService.maxAnswerCharacters, "Cap extracted Gemini REST answer at 32,000 characters")

        let oversizedOpenRouterJSON: [String: Any] = [
            "choices": [
                ["message": ["content": oversizedText]]
            ]
        ]
        let oversizedOpenRouterData = try! JSONSerialization.data(withJSONObject: oversizedOpenRouterJSON)
        let boundedOpenRouter = try! AnswerService.extractOpenRouterAnswerText(from: oversizedOpenRouterData)
        check(boundedOpenRouter.count == AnswerService.maxAnswerCharacters, "Cap extracted OpenRouter REST answer at 32,000 characters")
    }
}
