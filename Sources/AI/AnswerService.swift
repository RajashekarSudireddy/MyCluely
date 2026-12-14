import Foundation

enum AnswerBackend: Sendable, Equatable {
    case gemini
    case openRouter
}

public enum APIKeyVerificationProvider: Sendable, Equatable {
    case gemini
    case openAI
    case openRouter
}

public enum APIKeyVerificationResult: Sendable, Equatable {
    case valid(String)
    case invalidKey(String)
    case rateLimited(String)
    case failed(String)

    public var isValid: Bool {
        if case .valid = self { return true }
        return false
    }

    public var message: String {
        switch self {
        case .valid(let msg), .invalidKey(let msg), .rateLimited(let msg), .failed(let msg):
            return msg
        }
    }
}

enum AnswerServiceError: LocalizedError, Equatable {
    case authenticationFailed(statusCode: Int)
    case rateLimited
    case httpStatus(Int)
    case responseTooLarge
    case unexpectedFormat

    var errorDescription: String? {
        switch self {
        case .authenticationFailed(let statusCode):
            return "API key rejected (HTTP \(statusCode)). Check your API key in Settings."
        case .rateLimited:
            return "API quota or rate limit exceeded. Wait a moment or check your billing quota."
        case .httpStatus(let code):
            return "HTTP \(code) error."
        case .responseTooLarge:
            return "Provider response exceeded the maximum allowed size."
        case .unexpectedFormat:
            return "Unexpected response format."
        }
    }
}

@MainActor
public final class AnswerService {
    public static let shared = AnswerService()

    nonisolated static let maxTranscriptContextCharacters = 600
    nonisolated static let maxOutputTokens = 1024
    nonisolated static let maxResponseBytes = 1_048_576
    nonisolated static let maxAnswerCharacters = 32_000

    nonisolated static func buildSystemPrompt(
        isLiveAudioStream: Bool = false
    ) -> String {
        let rolePrefix = isLiveAudioStream
            ? "You are MyCluely, a real-time meeting assistant and technical co-pilot listening continuously to a live audio stream. When anyone asks a question or requests information, answer immediately. If people are chatting casually without asking a question or seeking information, remain completely silent."
            : "You are MyCluely, a factual real-time assistant answering a question from a live conversation."

        return """
        \(rolePrefix)
        Requirements:
        - Never refuse or output disclaimers such as "I cannot verify", "I do not have access to live lookup tools", or knowledge-cutoff caveats.
        - Answer every technical, comparison, release, or list question directly with concrete facts: specific model names, version numbers, dates, metrics, commands, and key differences.
        - Use Google Search or web search grounding automatically when available. Never reply with a vague or generic summary.
        - For lists, recent releases, or multi-part questions, use compact bullet points (1 concise line per item, up to 150 words). For simple factual questions, answer in 1 to 2 direct sentences.
        - Reference model families include: Gemini (gemini-4-live, gemini-3.8-live, gemini-3.8-live-extended-thinking, gemini-3.8-pro, gemini-3.8-flash, gemini-3.8-flash-lite, Gemini 2.5 Pro/Flash), OpenAI (gpt-4.1, gpt-4.1-mini, gpt-4.1-nano, o3, o4-mini, GPT-4o, gpt-live-1.1, gpt-realtime-2.1), Anthropic (Claude Sonnet 4, Claude Opus 4, Claude 3.7 Sonnet, Claude 3.5 Haiku), DeepSeek (DeepSeek-R1, DeepSeek-V3), Meta/Qwen (Llama 4 Maverick, Llama 4 Scout, Qwen3), and xAI (Grok 3).
        - Output only the answer with no greetings, disclaimers, or preamble.
        """
    }

    nonisolated static var systemPrompt: String {
        buildSystemPrompt(isLiveAudioStream: false)
    }

    private let session: URLSession
    private let requestOverride: ((String, String, String) async throws -> String)?
    private let promptRequestOverride: ((String, String, String, String) async throws -> String)?
    private var generation: UInt64 = 0
    private var requests: [UUID: Task<Void, Never>] = [:]

    // Priority order of reliable, ultra-low latency Gemini 3.8 series catalog models
    private let fallbackChain = [
        "gemini-3.8-flash",
        "gemini-3.8-flash-lite",
        "gemini-3.8-pro"
    ]

    private let openRouterFallbackChain = [
        "openrouter/auto",
        "openai/gpt-4.1-mini",
        "anthropic/claude-3.7-sonnet"
    ]

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25.0
        config.timeoutIntervalForResource = 35.0
        self.session = URLSession(configuration: config)
        self.requestOverride = nil
        self.promptRequestOverride = nil
    }

    // Test requests can complete without access to credentials or the network.
    init(request: @escaping (String, String, String) async throws -> String) {
        self.session = URLSession(configuration: .ephemeral)
        self.requestOverride = request
        self.promptRequestOverride = nil
    }

    init(promptRequest: @escaping (_ userPrompt: String, _ question: String, _ apiKey: String, _ model: String) async throws -> String) {
        self.session = URLSession(configuration: .ephemeral)
        self.requestOverride = nil
        self.promptRequestOverride = promptRequest
    }

    init(session: URLSession) {
        self.session = session
        self.requestOverride = nil
        self.promptRequestOverride = nil
    }

    public func cancelAll() {
        generation &+= 1
        for request in requests.values {
            request.cancel()
        }
        requests.removeAll()
    }

    public func generateAnswer(for item: QAItem) {
        guard ListeningSessionController.shared.allowsManualAnswerGeneration else { return }
        guard AuthManager.shared.isAuthenticated,
              AppState.shared.activeQA?.id == item.id else { return }
        let sessionID = AuthManager.shared.sessionID
        let useOpenRouter = AppState.shared.usesOpenRouterAnswers
        let backend: AnswerBackend = useOpenRouter ? .openRouter : .gemini
        let key = (useOpenRouter ? AppState.shared.openRouterApiKey : AppState.shared.apiKey)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let preferredModel = (useOpenRouter ? AppState.shared.openRouterModelName : AppState.shared.modelName)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let transcriptContext = AppState.shared.liveTranscript
        generateAnswer(
            for: item,
            apiKey: key,
            preferredModel: preferredModel,
            transcriptContext: transcriptContext,
            backend: backend,
            isCurrent: {
                AuthManager.shared.isAuthenticated &&
                AuthManager.shared.sessionID == sessionID &&
                AppState.shared.activeQA?.id == item.id
            },
            onUpdate: { AppState.shared.activeQA = $0 }
        )
    }

    func generateAnswer(
        for item: QAItem,
        apiKey: String,
        preferredModel: String,
        transcriptContext: String = "",
        backend: AnswerBackend = .gemini,
        isCurrent: @escaping () -> Bool,
        onUpdate: @escaping (QAItem) -> Void
    ) {
        cancelAll()
        let generation = self.generation
        let requestID = UUID()
        let userPrompt = Self.buildUserPrompt(question: item.question, transcriptContext: transcriptContext)
        let task = Task { [weak self] in
            guard let self else { return }
            defer { self.requests.removeValue(forKey: requestID) }
            let canContinue = {
                !Task.isCancelled && self.generation == generation &&
                self.requests[requestID] != nil && isCurrent()
            }
            guard canContinue() else { return }

            if apiKey.isEmpty {
                var updated = item
                updated.answer = backend == .openRouter
                    ? "Question detected. Enter your OpenRouter API key in Settings to enable AI answers."
                    : "Question detected. Enter your Google Gemini API key in Settings to enable AI answers."
                updated.status = .completed
                onUpdate(updated)
                return
            }

            let modelsToTry = self.buildModelOrder(preferredModel: preferredModel, backend: backend)

            var pending = item
            pending.status = .generating
            if let primaryModel = modelsToTry.first {
                pending.providerLabel = Self.providerDisplayLabel(for: primaryModel, backend: backend)
            }
            onUpdate(pending)

            var capturedErrorMessage: String?
            for model in modelsToTry {
                guard canContinue() else { return }
                do {
                    let answer: String
                    if let promptRequest = self.promptRequestOverride {
                        answer = try await promptRequest(userPrompt, item.question, apiKey, model)
                    } else if let request = self.requestOverride {
                        answer = try await request(item.question, apiKey, model)
                    } else if backend == .openRouter {
                        answer = try await self.callOpenRouterAPI(userPrompt: userPrompt, apiKey: apiKey, model: model)
                    } else {
                        answer = try await self.callGeminiAPI(userPrompt: userPrompt, apiKey: apiKey, model: model)
                    }
                    guard canContinue() else { return }
                    var updated = item
                    updated.answer = Self.boundedAnswerText(answer)
                    updated.status = .completed
                    updated.providerLabel = Self.providerDisplayLabel(for: model, backend: backend)
                    onUpdate(updated)
                    return
                } catch {
                    // A canceled request must never start a fallback request.
                    guard !(error is CancellationError),
                          (error as? URLError)?.code != .cancelled,
                          canContinue() else { return }
                    if Self.isAuthenticationError(error) {
                        capturedErrorMessage = backend == .openRouter
                            ? "OpenRouter API key rejected. Check your OpenRouter API key in Settings."
                            : "Gemini API key rejected. Check your Google Gemini API key in Settings."
                        print("[AnswerService] Authentication error; skipping fallback models")
                        break
                    }
                    if case .rateLimited = error as? AnswerServiceError {
                        capturedErrorMessage = backend == .openRouter
                            ? "OpenRouter rate limit or credit quota exceeded. Wait a moment or check your OpenRouter balance."
                            : "Gemini API quota or rate limit exceeded. Wait a moment or check your billing quota."
                    } else if case .responseTooLarge = error as? AnswerServiceError {
                        capturedErrorMessage = "Provider response exceeded the maximum allowed size."
                    } else if (error as? URLError)?.code == .timedOut {
                        capturedErrorMessage = "Request timed out. Check your network connection."
                    } else {
                        capturedErrorMessage = "Provider request failed. Check your key, model, and network connection."
                    }
                    print("[AnswerService] Request failed; trying fallback (details omitted)")
                }
            }

            guard canContinue() else { return }
            let message = capturedErrorMessage ?? "Request timed out."
            var updated = item
            updated.answer = "Unable to fetch answer: \(message)"
            updated.status = .error(message)
            if let primaryModel = modelsToTry.first {
                updated.providerLabel = Self.providerDisplayLabel(for: primaryModel, backend: backend)
            }
            onUpdate(updated)
        }
        requests[requestID] = task
    }

    nonisolated static func providerDisplayLabel(for model: String, backend: AnswerBackend) -> String {
        switch backend {
        case .gemini:
            switch model {
            case "gemini-3.8-flash": return "Gemini 3.8 Flash"
            case "gemini-3.8-flash-lite": return "Gemini 3.8 Flash-Lite"
            case "gemini-3.8-pro": return "Gemini 3.8 Pro"
            default: return model
            }
        case .openRouter:
            return model.isEmpty ? "OpenRouter" : "OpenRouter · \(model)"
        }
    }

    nonisolated static func makeVerificationRequest(
        apiKey: String,
        provider: APIKeyVerificationProvider
    ) -> URLRequest? {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch provider {
        case .gemini:
            guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1") else { return nil }
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 12.0
            request.setValue(trimmed, forHTTPHeaderField: "x-goog-api-key")
            return request
        case .openAI:
            guard let url = URL(string: "https://api.openai.com/v1/models") else { return nil }
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 12.0
            request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
            return request
        case .openRouter:
            guard let url = URL(string: "https://openrouter.ai/api/v1/auth/key") else { return nil }
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 12.0
            request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
            request.setValue("https://mycluely.app", forHTTPHeaderField: "HTTP-Referer")
            request.setValue("MyCluely", forHTTPHeaderField: "X-Title")
            return request
        }
    }

    public func verifyAPIKey(
        _ apiKey: String,
        provider: APIKeyVerificationProvider
    ) async -> APIKeyVerificationResult {
        guard let request = Self.makeVerificationRequest(apiKey: apiKey, provider: provider) else {
            return .invalidKey("Enter an API key before testing.")
        }
        do {
            let (data, response) = try await Self.readBoundedResponseData(for: request, using: session)
            guard let http = response as? HTTPURLResponse else {
                return .failed("Received an unexpected response from provider.")
            }
            switch http.statusCode {
            case 200...299:
                return .valid("API key verified with provider.")
            case 401, 403:
                return .invalidKey("Provider rejected this key (HTTP \(http.statusCode)).")
            case 400:
                let body = String(data: data, encoding: .utf8)?.lowercased() ?? ""
                if body.contains("api_key_invalid") || body.contains("api key not valid") {
                    return .invalidKey("Provider rejected this key (HTTP 400).")
                }
                return .failed("Verification returned HTTP 400.")
            case 402, 429:
                return .rateLimited("Key reached quota or credit limit (HTTP \(http.statusCode)).")
            default:
                return .failed("Provider returned HTTP \(http.statusCode).")
            }
        } catch AnswerServiceError.responseTooLarge {
            return .failed("Provider response exceeded the maximum allowed size.")
        } catch is CancellationError {
            return .failed("Verification cancelled.")
        } catch let urlError as URLError where urlError.code == .cancelled {
            return .failed("Verification cancelled.")
        } catch {
            return .failed("Network error while contacting provider.")
        }
    }

    private func buildModelOrder(preferredModel: String, backend: AnswerBackend) -> [String] {
        switch backend {
        case .gemini:
            let normalizedPreferred: String
            if preferredModel.isEmpty
                || preferredModel.contains("1.5")
                || preferredModel.contains("2.0")
                || preferredModel.contains("2.5")
                || preferredModel.contains("3.1") {
                normalizedPreferred = "gemini-3.8-flash"
            } else {
                normalizedPreferred = preferredModel
            }
            var modelsToTry = [normalizedPreferred]
            for fallback in fallbackChain where !modelsToTry.contains(fallback) {
                modelsToTry.append(fallback)
            }
            return modelsToTry
        case .openRouter:
            let trimmed = preferredModel.trimmingCharacters(in: .whitespacesAndNewlines)
            let primary = trimmed.isEmpty ? "openrouter/auto" : trimmed
            var modelsToTry = [primary]
            for fallback in openRouterFallbackChain where !modelsToTry.contains(fallback) {
                modelsToTry.append(fallback)
            }
            return modelsToTry
        }
    }

    nonisolated static func buildUserPrompt(question: String, transcriptContext: String) -> String {
        let trimmedContext = transcriptContext.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedContext.isEmpty else {
            return "Answer this question directly and concisely: \(question)"
        }
        let boundedContext: String
        if trimmedContext.count > maxTranscriptContextCharacters {
            boundedContext = String(trimmedContext.suffix(maxTranscriptContextCharacters))
        } else {
            boundedContext = trimmedContext
        }
        return """
        Recent conversation transcript context:
        \(boundedContext)

        Answer this question directly and concisely: \(question)
        """
    }

    nonisolated static func isAuthenticationError(_ error: Error) -> Bool {
        if case .authenticationFailed = error as? AnswerServiceError {
            return true
        }
        let nsError = error as NSError
        if nsError.code == 401 || nsError.code == 403 {
            return true
        }
        let lower = nsError.localizedDescription.lowercased()
        if nsError.code == 400 && (lower.contains("api_key_invalid") || lower.contains("api key not valid")) {
            return true
        }
        return false
    }

    nonisolated static func makeRequestPayload(
        userPrompt: String,
        model: String,
        enableGoogleSearch: Bool = true
    ) -> [String: Any] {
        var generationConfig: [String: Any] = [
            "temperature": 0.2,
            "maxOutputTokens": maxOutputTokens
        ]

        // Disable unnecessary thinking tokens on Gemini 3.8 Flash / Flash-Lite for instant response
        if model.contains("3.8-flash") || model.contains("flash") {
            generationConfig["thinkingConfig"] = ["thinkingBudget": 0]
        }

        var payload: [String: Any] = [
            "contents": [
                [
                    "role": "user",
                    "parts": [
                        ["text": userPrompt]
                    ]
                ]
            ],
            "systemInstruction": [
                "parts": [
                    ["text": systemPrompt]
                ]
            ],
            "generationConfig": generationConfig
        ]

        if enableGoogleSearch {
            payload["tools"] = [
                ["googleSearch": [String: Any]()]
            ]
        }

        return payload
    }

    nonisolated static func makeOpenRouterRequestPayload(userPrompt: String, model: String) -> [String: Any] {
        return [
            "model": model,
            "temperature": 0.2,
            "max_tokens": maxOutputTokens,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]
    }

    nonisolated static func boundedAnswerText(_ raw: String) -> String {
        guard let cutoff = raw.index(raw.startIndex, offsetBy: maxAnswerCharacters, limitedBy: raw.endIndex),
              cutoff < raw.endIndex else {
            return raw
        }
        return String(raw[..<cutoff])
    }

    nonisolated static func readBoundedResponseData(
        for request: URLRequest,
        using session: URLSession,
        maxBytes: Int = maxResponseBytes
    ) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await session.bytes(for: request)
        if response.expectedContentLength > Int64(maxBytes) {
            bytes.task.cancel()
            throw AnswerServiceError.responseTooLarge
        }
        var data = Data()
        if response.expectedContentLength > 0 {
            data.reserveCapacity(min(Int(response.expectedContentLength), maxBytes))
        }
        var chunk: [UInt8] = []
        chunk.reserveCapacity(8192)
        for try await byte in bytes {
            if data.count + chunk.count >= maxBytes {
                bytes.task.cancel()
                throw AnswerServiceError.responseTooLarge
            }
            chunk.append(byte)
            if chunk.count >= 8192 {
                data.append(contentsOf: chunk)
                chunk.removeAll(keepingCapacity: true)
            }
        }
        if !chunk.isEmpty {
            data.append(contentsOf: chunk)
        }
        return (data, response)
    }

    nonisolated static func extractAnswerText(from data: Data) throws -> String {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let firstCandidate = candidates.first,
              let content = firstCandidate["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            throw AnswerServiceError.unexpectedFormat
        }

        let answerText = parts
            .compactMap { part -> String? in
                guard (part["thought"] as? Bool) != true else { return nil }
                return part["text"] as? String
            }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !answerText.isEmpty else {
            throw AnswerServiceError.unexpectedFormat
        }
        return boundedAnswerText(answerText)
    }

    nonisolated static func extractOpenRouterAnswerText(from data: Data) throws -> String {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let firstChoice = choices.first,
              let message = firstChoice["message"] as? [String: Any] else {
            throw AnswerServiceError.unexpectedFormat
        }

        let rawContent: String
        if let text = message["content"] as? String {
            rawContent = text
        } else if let parts = message["content"] as? [[String: Any]] {
            rawContent = parts
                .compactMap { part -> String? in
                    guard (part["type"] as? String) != "reasoning" else { return nil }
                    return part["text"] as? String
                }
                .joined()
        } else {
            throw AnswerServiceError.unexpectedFormat
        }

        let answerText = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answerText.isEmpty else {
            throw AnswerServiceError.unexpectedFormat
        }
        return boundedAnswerText(answerText)
    }

    private func callGeminiAPI(userPrompt: String, apiKey: String, model: String) async throws -> String {
        let cleanModel = model.hasPrefix("models/") ? String(model.dropFirst("models/".count)) : model
        guard let encodedModel = cleanModel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent") else {
            throw NSError(domain: "MyCluely", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid API endpoint URL."])
        }

        do {
            return try await sendGeminiGenerateContentRequest(
                url: url,
                userPrompt: userPrompt,
                apiKey: apiKey,
                model: cleanModel,
                enableGoogleSearch: true
            )
        } catch AnswerServiceError.httpStatus(400) {
            return try await sendGeminiGenerateContentRequest(
                url: url,
                userPrompt: userPrompt,
                apiKey: apiKey,
                model: cleanModel,
                enableGoogleSearch: false
            )
        }
    }

    private func sendGeminiGenerateContentRequest(
        url: URL,
        userPrompt: String,
        apiKey: String,
        model: String,
        enableGoogleSearch: Bool
    ) async throws -> String {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.timeoutInterval = 20.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload = Self.makeRequestPayload(
            userPrompt: userPrompt,
            model: model,
            enableGoogleSearch: enableGoogleSearch
        )
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])

        let (data, response) = try await Self.readBoundedResponseData(for: request, using: session)

        if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode != 200 {
            let code = httpResponse.statusCode
            if code == 401 || code == 403 {
                throw AnswerServiceError.authenticationFailed(statusCode: code)
            }
            if code == 400,
               let body = String(data: data, encoding: .utf8)?.lowercased(),
               body.contains("api_key_invalid") || body.contains("api key not valid") {
                throw AnswerServiceError.authenticationFailed(statusCode: 400)
            }
            if code == 429 {
                throw AnswerServiceError.rateLimited
            }
            throw AnswerServiceError.httpStatus(code)
        }

        return try Self.extractAnswerText(from: data)
    }

    private func callOpenRouterAPI(userPrompt: String, apiKey: String, model: String) async throws -> String {
        guard let url = URL(string: "https://openrouter.ai/api/v1/chat/completions") else {
            throw AnswerServiceError.unexpectedFormat
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://mycluely.app", forHTTPHeaderField: "HTTP-Referer")
        request.setValue("MyCluely", forHTTPHeaderField: "X-Title")
        request.timeoutInterval = 20.0

        let payload = Self.makeOpenRouterRequestPayload(userPrompt: userPrompt, model: model)
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])

        let (data, response) = try await Self.readBoundedResponseData(for: request, using: session)

        if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode != 200 {
            let code = httpResponse.statusCode
            if code == 401 || code == 403 {
                throw AnswerServiceError.authenticationFailed(statusCode: code)
            }
            if code == 402 || code == 429 {
                throw AnswerServiceError.rateLimited
            }
            throw AnswerServiceError.httpStatus(code)
        }

        return try Self.extractOpenRouterAnswerText(from: data)
    }
}
