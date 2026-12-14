import Foundation
import AVFoundation
import Darwin

@main
struct OpenAILiveClientTestsRunner {
    private static func check(_ condition: Bool, _ message: String) {
        guard condition else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    static func main() {
        print("🧪 Running OpenAILiveClient & GeminiLiveClient Automated Test Suite...\n")

        testResampling16kHzTo24kHz()
        testGASessionPayload()
        testAudioChunkingMath()
        testOpenAIModelFallbackAndBoundedReconnect()
        testOpenAIPerTurnQuestionIsolationAndLateWhisper()
        testGeminiTurnAccumulationInterruptionAndSetupRetry()
        testLiveClientMemoryBoundsPlaybackCapsAndGoAwayBudget()
        testLiveOpenAIRealtimeHandshake()

        print("\n🎉 ALL OpenAILiveClient & GeminiLiveClient tests passed successfully!")
    }

    // MARK: - 1. Test 16kHz to 24kHz Resampling (Real OpenAILiveClient helper)
    static func testResampling16kHzTo24kHz() {
        print("▶️ [Test 1] Testing 16kHz -> 24kHz PCM16 linear interpolation resampling...")

        let frameCount = 1600 // 100ms at 16kHz
        let srcFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: AVAudioFrameCount(frameCount)) else {
            fatalError("Failed to allocate test buffer")
        }
        pcmBuffer.frameLength = AVAudioFrameCount(frameCount)

        if let floatChannel = pcmBuffer.floatChannelData?[0] {
            for i in 0..<frameCount {
                floatChannel[i] = sin(2.0 * Float.pi * 440.0 * Float(i) / 16000.0)
            }
        }

        guard let pcm16Data = OpenAILiveClient.resample16kHzTo24kHzPCM16(pcmBuffer) else {
            check(false, "Resampler must produce PCM16 output for non-empty 16kHz Float32 buffer")
            return
        }

        check(pcm16Data.count == 4800, "1600 samples @ 16kHz must resample to 2400 samples (4800 bytes) @ 24kHz")
        print("   ✅ Resampling succeeded: \(frameCount) samples @ 16kHz -> 2400 samples (\(pcm16Data.count) bytes) @ 24kHz")
    }

    // MARK: - 2. Test GA Session Payload (Real OpenAILiveClient helper)
    static func testGASessionPayload() {
        print("▶️ [Test 2] Testing GA session.update payload structure & text frame serialization...")

        let sessionPayload = OpenAILiveClient.makeSessionUpdatePayload()

        guard let jsonData = try? JSONSerialization.data(withJSONObject: sessionPayload, options: []),
              let jsonString = String(data: jsonData, encoding: .utf8) else {
            fatalError("Failed to serialize sessionPayload to UTF-8 text")
        }

        check(jsonString.contains("\"type\":\"session.update\""), "Must contain type session.update")
        check(jsonString.contains("\"type\":\"realtime\""), "Must specify GA session.type realtime")
        check(jsonString.contains("\"output_modalities\":[\"audio\"]"), "Must contain output_modalities")
        check(jsonString.contains("\"whisper-1\""), "Must configure whisper-1 input transcription")
        let openAISession = sessionPayload["session"] as? [String: Any]
        let openAIInstructions = openAISession?["instructions"] as? String ?? ""
        check(openAIInstructions.contains("Never refuse"), "OpenAI Realtime instructions must prohibit canned refusals")
        check(openAIInstructions.contains("concrete facts"), "OpenAI Realtime instructions must require concrete facts")
        check(!openAIInstructions.contains("cannot be verified"), "OpenAI Realtime instructions must not encourage ungrounded refusal disclaimers")
        print("   ✅ GA session payload correctly structured and serialized as UTF-8 string (\(jsonString.count) chars)")
    }

    // MARK: - 3. Test Audio Chunking Math
    static func testAudioChunkingMath() {
        print("▶️ [Test 3] Testing buffer accumulation & chunking at 4800 bytes...")

        let targetChunkSizeBytes = 4800
        var pendingAudioData = Data()

        let simulatedBytes = Data(repeating: 0x55, count: 11000)
        pendingAudioData.append(simulatedBytes)

        var chunksSent = 0
        while pendingAudioData.count >= targetChunkSizeBytes {
            let chunk = pendingAudioData.prefix(targetChunkSizeBytes)
            check(chunk.count == targetChunkSizeBytes, "Chunk size must be exact")
            pendingAudioData.removeFirst(targetChunkSizeBytes)
            chunksSent += 1
        }

        check(chunksSent == 2, "11,000 bytes must yield exactly 2 full chunks of 4800 bytes")
        check(pendingAudioData.count == 1400, "Remainder must be 1400 bytes")

        pendingAudioData.append(Data(repeating: 0xAA, count: 3600))
        check(pendingAudioData.count == 5000, "Accumulated buffer must equal 5000 bytes")

        _ = pendingAudioData.prefix(targetChunkSizeBytes)
        pendingAudioData.removeFirst(targetChunkSizeBytes)
        chunksSent += 1

        check(chunksSent == 3, "Must emit third 4800-byte chunk")
        check(pendingAudioData.count == 200, "Residual bytes must equal 200")
        print("   ✅ Buffer accumulation & chunking logic verified: 3 chunks emitted, 200 bytes residual")
    }

    // MARK: - 4. Test OpenAI Model Fallback (`gpt-live-1.1` -> `gpt-realtime-2.1`), 401 Fast-Fail & Bounded Reconnect
    static func testOpenAIModelFallbackAndBoundedReconnect() {
        print("▶️ [Test 4] Testing gpt-live-1.1 -> gpt-realtime-2.1 auto-fallback, 401 fast-fail & max-3 reconnect cap...")

        check(OpenAILiveClient.normalizeModelName("") == "gpt-live-1.1", "Default empty OpenAI model to gpt-live-1.1")
        check(OpenAILiveClient.normalizeModelName("gpt-live-1.1") == "gpt-live-1.1", "Preserve primary gpt-live-1.1")
        check(OpenAILiveClient.normalizeModelName("gpt-live-1") == "gpt-live-1.1", "Upgrade legacy gpt-live-1 to gpt-live-1.1")
        check(OpenAILiveClient.normalizeModelName("gpt-realtime-2.1") == "gpt-realtime-2.1", "Preserve fallback gpt-realtime-2.1")
        check(OpenAILiveClient.normalizeModelName("gpt-4o-realtime-preview") == "gpt-realtime-2.1", "Upgrade legacy realtime preview to gpt-realtime-2.1")

        // 1. Primary gpt-live-1.1 encountering model error falls back to gpt-realtime-2.1 BEFORE counting reconnects
        let serverModelErr: [String: Any] = [
            "type": "invalid_request_error",
            "code": "model_not_found",
            "message": "The model `gpt-live-1.1` does not exist or you do not have access to it."
        ]
        let fallbackOnServerError = OpenAILiveClient.evaluateFailure(
            httpStatus: nil,
            closeCode: nil,
            closeReason: nil,
            serverError: serverModelErr,
            errorDescription: nil,
            currentModel: "gpt-live-1.1",
            activeFallbackModel: nil,
            hasEstablishedSessionOnce: false,
            isSessionConfigured: false,
            currentReconnectAttempts: 0
        )
        check(fallbackOnServerError == .fallbackToRealtimeModel("gpt-realtime-2.1"), "Model error on gpt-live-1.1 must automatically fall back to gpt-realtime-2.1")

        // 2. Primary gpt-live-1.1 encountering initial handshake failure falls back to gpt-realtime-2.1 BEFORE counting reconnects
        let fallbackOnHandshakeError = OpenAILiveClient.evaluateFailure(
            httpStatus: 404,
            closeCode: nil,
            closeReason: nil,
            serverError: nil,
            errorDescription: "Handshake failed",
            currentModel: "gpt-live-1.1",
            activeFallbackModel: nil,
            hasEstablishedSessionOnce: false,
            isSessionConfigured: false,
            currentReconnectAttempts: 0
        )
        check(fallbackOnHandshakeError == .fallbackToRealtimeModel("gpt-realtime-2.1"), "Initial handshake failure on gpt-live-1.1 must fall back to gpt-realtime-2.1")

        // 3. HTTP 401 / invalid_api_key stops immediately WITHOUT fallback or reconnect
        let authStop = OpenAILiveClient.evaluateFailure(
            httpStatus: 401,
            closeCode: nil,
            closeReason: nil,
            serverError: nil,
            errorDescription: nil,
            currentModel: "gpt-live-1.1",
            activeFallbackModel: nil,
            hasEstablishedSessionOnce: false,
            isSessionConfigured: false,
            currentReconnectAttempts: 0
        )
        if case .stopAuthFailure(let msg) = authStop {
            check(msg.localizedCaseInsensitiveContains("API key"), "401 must surface clear OpenAI API key error")
        } else {
            check(false, "HTTP 401 must stop immediately without falling back or reconnecting")
        }

        // 4. Transient network disconnects after fallback / session establishment retry max 3 times then stop
        for expectedAttempt in 1...3 {
            let action = OpenAILiveClient.evaluateFailure(
                httpStatus: nil,
                closeCode: 1006,
                closeReason: "Abnormal closure",
                serverError: nil,
                errorDescription: "Network connection lost",
                currentModel: "gpt-realtime-2.1",
                activeFallbackModel: "gpt-realtime-2.1",
                hasEstablishedSessionOnce: true,
                isSessionConfigured: false,
                currentReconnectAttempts: expectedAttempt - 1
            )
            if case .reconnect(let attempt, _) = action {
                check(attempt == expectedAttempt, "Expected reconnect attempt \(expectedAttempt)")
            } else {
                check(false, "Expected bounded reconnect for attempt \(expectedAttempt)")
            }
        }

        let exhausted = OpenAILiveClient.evaluateFailure(
            httpStatus: nil,
            closeCode: 1006,
            closeReason: "Abnormal closure",
            serverError: nil,
            errorDescription: "Network connection lost",
            currentModel: "gpt-realtime-2.1",
            activeFallbackModel: "gpt-realtime-2.1",
            hasEstablishedSessionOnce: true,
            isSessionConfigured: false,
            currentReconnectAttempts: 3
        )
        if case .stopReconnectExhausted = exhausted {
            // Expected
        } else {
            check(false, "Must cap reconnectAttempts at 3 and stop permanently")
        }

        print("   ✅ OpenAI model fallback, 401 fast-fail, and 3-retry cap verified")
    }

    // MARK: - 5. Test Per-Turn Question Isolation & Late Whisper Routing
    static func testOpenAIPerTurnQuestionIsolationAndLateWhisper() {
        print("▶️ [Test 5] Testing per-turn question isolation & late whisper-1 item_id routing...")

        var turnState = OpenAILiveClient.TurnState()

        // Turn 1 (`item_1`): Whisper finishes early -> response streams -> response.done clears question
        _ = turnState.onSpeechStarted(itemID: "item_1")
        let earlyTrans = turnState.onInputTranscriptionCompleted(itemID: "item_1", transcript: "  What is TLS 1.3?  ")
        check(earlyTrans?.cleanedTranscript == "What is TLS 1.3?", "Trim early Turn 1 Whisper transcript")
        turnState.onResponseCreated()
        let delta1 = turnState.onAnswerDelta("TLS 1.3 encrypts transport.")
        let qa1ID = delta1.qaID
        check(delta1.question == "What is TLS 1.3?", "Turn 1 uses its Whisper transcript")
        let done1 = turnState.onResponseDone(fallbackTranscript: nil)
        check(done1.qaID == qa1ID && done1.finalAnswer == "TLS 1.3 encrypts transport.", "Turn 1 finalizes cleanly")
        check(turnState.currentSpokenQuestion.isEmpty, "Turn 1 completion must clear currentSpokenQuestion")

        // Turn 2 (`item_2`): Answer delta arrives BEFORE Turn 2 Whisper completes -> MUST NOT leak Turn 1 question!
        _ = turnState.onSpeechStarted(itemID: "item_2")
        turnState.onResponseCreated()
        let delta2 = turnState.onAnswerDelta("QUIC runs over UDP.")
        let qa2ID = delta2.qaID
        check(qa2ID != qa1ID, "Turn 2 must allocate a fresh QAItem ID")
        check(delta2.question == "Live Question", "Turn 2 must NEVER inherit Turn 1's stale question before Whisper completes")
        _ = turnState.onResponseDone(fallbackTranscript: nil)

        // Turn 3 (`item_3`) starts streaming while Turn 2's Whisper arrives LATE!
        _ = turnState.onSpeechStarted(itemID: "item_3")
        turnState.onResponseCreated()
        let delta3 = turnState.onAnswerDelta("HTTP/3 uses QUIC.")
        let qa3ID = delta3.qaID
        check(delta3.question == "Live Question", "Turn 3 starts with placeholder before item_3 Whisper completes")

        // Late Whisper for Turn 2 (`item_2`) arrives while Turn 3 (`item_3`) is active!
        let lateTurn2WhisperJSON: [String: Any] = [
            "type": "conversation.item.input_audio_transcription.completed",
            "item_id": "item_2",
            "transcript": "How does QUIC differ from TCP?"
        ]
        let parsed = OpenAILiveClient.extractInputTranscription(from: lateTurn2WhisperJSON)
        let resolvedTurn2 = turnState.onInputTranscriptionCompleted(itemID: parsed.itemID, transcript: parsed.transcript ?? "")
        check(resolvedTurn2?.targetQAID == qa2ID, "Late Turn 2 Whisper must target Turn 2's archived QAItem ID")
        check(turnState.currentSpokenQuestion.isEmpty, "Late Turn 2 Whisper must NOT pollute Turn 3's currentSpokenQuestion")

        // Now Turn 3's own Whisper (`item_3`) arrives
        let resolvedTurn3 = turnState.onInputTranscriptionCompleted(itemID: "item_3", transcript: "What transport does HTTP/3 use?")
        check(resolvedTurn3?.targetQAID == qa3ID, "Turn 3 Whisper targets Turn 3's active QAItem ID")
        check(turnState.currentSpokenQuestion == "What transport does HTTP/3 use?", "Turn 3 updates currentSpokenQuestion")

        // Interruption mutes trailing audio deltas until next response.created
        let interrupted = turnState.onSpeechStarted(itemID: "item_4")
        check(interrupted.interruptedQAID == qa3ID && interrupted.partialAnswer == "HTTP/3 uses QUIC.", "Speech interruption captures in-flight QAItem and partial answer")
        check(turnState.isAudioMutedForInterruption, "Mute trailing audio deltas on speech_started")
        turnState.onResponseCreated()
        check(!turnState.isAudioMutedForInterruption, "Unmute audio deltas when next response.created arrives")

        // Pre-bound manual text turn preserves the exact QAItem UUID across response.created -> delta -> done
        let manualQAID = UUID()
        turnState.prepareManualTurn(qaID: manualQAID, itemID: "manual_1", question: "Explain Raft log compaction")
        turnState.onResponseCreated()
        let manualDelta = turnState.onAnswerDelta("Raft takes periodic snapshots.")
        check(manualDelta.qaID == manualQAID && manualDelta.question == "Explain Raft log compaction", "Manual text turn keeps pre-bound QAItem UUID across response.created")
        let manualDone = turnState.onResponseDone(fallbackTranscript: nil)
        check(manualDone.qaID == manualQAID && manualDone.finalAnswer == "Raft takes periodic snapshots.", "Manual text turn finalizes with the same QAItem UUID")

        let textPayloads = OpenAILiveClient.makeClientTextPromptPayloads(text: "Explain Raft", itemID: "manual_1")
        check(textPayloads.count == 2 && (textPayloads[0]["type"] as? String) == "conversation.item.create" && (textPayloads[1]["type"] as? String) == "response.create", "Build OpenAI Realtime client text prompt payloads")

        print("   ✅ Per-turn question isolation, late Whisper item_id routing, manual text turns, and interruption verified")
    }

    // MARK: - 6. Test Gemini Live Turn Accumulation, Interruption, Thought Filter & Setup Retry
    static func testGeminiTurnAccumulationInterruptionAndSetupRetry() {
        print("▶️ [Test 6] Testing Gemini Live input accumulation, thought filtering, interruption & thinkingConfig fallback...")

        var geminiTurn = GeminiLiveClient.TurnState()
        check(geminiTurn.appendInputTranscription("How ") == "How", "First fragment")
        check(geminiTurn.appendInputTranscription("does ") == "How does", "Second fragment")
        check(geminiTurn.appendInputTranscription("Raft consensus work?") == "How does Raft consensus work?", "Accumulate fragments within user turn instead of overwriting")

        // Thought parts are filtered out
        check(GeminiLiveClient.TurnState.nonThoughtText(from: ["thought": true, "text": "Hidden reasoning"]) == nil, "Skip thought == true parts")
        check(GeminiLiveClient.TurnState.nonThoughtText(from: ["text": "Visible answer"]) == "Visible answer", "Keep normal answer parts")

        let chunk1 = geminiTurn.appendAnswerChunk("Raft elects a leader ")
        check(chunk1.question == "How does Raft consensus work?", "Attach accumulated question to answer card")

        // Interruption clears accumulator so next turn never concatenates onto interrupted partial text
        let interrupted = geminiTurn.handleInterruption()
        check(interrupted.qaID == chunk1.qaID && interrupted.partialAnswer == "Raft elects a leader ", "Return interrupted partial answer for finalization")
        check(geminiTurn.currentAnswerAccumulator.isEmpty && geminiTurn.currentQAId == nil && geminiTurn.currentSpokenQuestion.isEmpty, "Reset turn state on interruption")

        let nextTurnChunk = geminiTurn.appendAnswerChunk("Fresh turn answer.")
        check(nextTurnChunk.qaID != chunk1.qaID && nextTurnChunk.fullAnswer == "Fresh turn answer.", "Next turn must never concatenate onto interrupted partial text")

        // Setup payload & thinkingConfig retry once on gemini-4-live invalid-argument failure
        let retryAction = GeminiLiveClient.evaluateFailure(
            httpStatus: nil,
            closeCode: 1007,
            closeReason: "Invalid value at 'setup.generation_config.thinking_config'",
            serverError: nil,
            errorDescription: nil,
            currentModel: "gemini-4-live",
            isSetupComplete: false,
            didRetryWithoutThinking: false,
            currentReconnectAttempts: 0
        )
        check(retryAction == .retryWithoutThinkingConfig, "Retry setup once without thinkingConfig on gemini-4-live invalid-argument error")

        let standardPayload = GeminiLiveClient.makeSetupPayload(model: "gemini-4-live", omitThinkingForStandardModel: false)
        let standardSetup = standardPayload["setup"] as? [String: Any]
        let standardGenConfig = standardSetup?["generationConfig"] as? [String: Any]
        let standardThinking = standardGenConfig?["thinkingConfig"] as? [String: Any]
        check(standardThinking?["thinkingBudget"] as? Int == 0, "Configure 0 thinkingBudget on default gemini-4-live")
        let standardTools = standardSetup?["tools"] as? [[String: Any]]
        check(standardTools?.contains(where: { $0["googleSearch"] != nil }) == true, "Enable googleSearch tool on default gemini-4-live setup")
        let standardSystemParts = (standardSetup?["systemInstruction"] as? [String: Any])?["parts"] as? [[String: Any]]
        let standardSystemText = standardSystemParts?.first?["text"] as? String ?? ""
        check(standardSystemText.contains("Never refuse") && standardSystemText.contains("concrete facts"), "Gemini Live setup prompt must enforce anti-refusal and concrete facts")
        check(!standardSystemText.contains("cannot be verified"), "Gemini Live setup prompt must not contain refusal guidance")

        let fallbackPayload = GeminiLiveClient.makeSetupPayload(model: "gemini-4-live", omitThinkingForStandardModel: true)
        let fallbackSetup = fallbackPayload["setup"] as? [String: Any]
        let fallbackGenConfig = fallbackSetup?["generationConfig"] as? [String: Any]
        check(fallbackGenConfig?["thinkingConfig"] == nil, "Omit thinkingConfig when retrying standard gemini-4-live")
        let fallbackTools = fallbackSetup?["tools"] as? [[String: Any]]
        check(fallbackTools?.contains(where: { $0["googleSearch"] != nil }) == true, "Preserve googleSearch tool when retrying gemini-4-live without thinkingConfig")

        let retryGoogleSearchAction = GeminiLiveClient.evaluateFailure(
            httpStatus: nil,
            closeCode: 1007,
            closeReason: "Invalid value at 'setup.tools'",
            serverError: nil,
            errorDescription: nil,
            currentModel: "gemini-4-live",
            isSetupComplete: false,
            didRetryWithoutThinking: false,
            didRetryWithoutGoogleSearch: false,
            currentReconnectAttempts: 0
        )
        check(retryGoogleSearchAction == .retryWithoutGoogleSearch, "Retry once without googleSearch if server rejects setup.tools")

        let modelFallbackAction = GeminiLiveClient.evaluateFailure(
            httpStatus: 404,
            closeCode: nil,
            closeReason: "models/gemini-4-live is not found for API version v1beta",
            serverError: nil,
            errorDescription: nil,
            currentModel: "gemini-4-live",
            isSetupComplete: false,
            didRetryWithoutThinking: false,
            didRetryWithoutGoogleSearch: false,
            didFallbackModel: false,
            currentReconnectAttempts: 0
        )
        check(modelFallbackAction == .fallbackModel("gemini-3.8-live"), "Fallback from gemini-4-live to gemini-3.8-live on 404 / model not found")

        let exhaustedFallbackAction = GeminiLiveClient.evaluateFailure(
            httpStatus: 404,
            closeCode: nil,
            closeReason: "models/gemini-3.8-live is not found",
            serverError: nil,
            errorDescription: nil,
            currentModel: "gemini-3.8-live",
            isSetupComplete: false,
            didRetryWithoutThinking: false,
            didRetryWithoutGoogleSearch: false,
            didFallbackModel: true,
            currentReconnectAttempts: 0
        )
        if case .stopInvalidRequest = exhaustedFallbackAction {
            // Expected
        } else {
            check(false, "Stop cleanly when fallback model is also unavailable")
        }

        let noSearchPayload = GeminiLiveClient.makeSetupPayload(model: "gemini-3.8-live-extended-thinking", omitThinkingForStandardModel: true, includeGoogleSearch: false)
        let extendedSetup = noSearchPayload["setup"] as? [String: Any]
        let extendedGenConfig = extendedSetup?["generationConfig"] as? [String: Any]
        let extendedThinking = extendedGenConfig?["thinkingConfig"] as? [String: Any]
        check(extendedThinking?["thinkingBudget"] as? Int == 2048, "Preserve 2048 thinkingBudget on gemini-3.8-live-extended-thinking")
        check(extendedSetup?["tools"] == nil, "Omit tools when includeGoogleSearch is false")

        let geminiAuthStop = GeminiLiveClient.evaluateFailure(
            httpStatus: nil,
            closeCode: 1008,
            closeReason: "API key not valid. Please pass a valid API key.",
            serverError: nil,
            errorDescription: nil,
            currentModel: "gemini-4-live",
            isSetupComplete: false,
            didRetryWithoutThinking: false,
            currentReconnectAttempts: 0
        )
        if case .stopAuthFailure = geminiAuthStop {
            // Expected
        } else {
            check(false, "Gemini close code 1008 / invalid API key must stop reconnecting immediately")
        }

        let manualGeminiID = UUID()
        geminiTurn.prepareManualTurn(qaID: manualGeminiID, question: "Compare TCP and QUIC")
        let manualGeminiChunk = geminiTurn.appendAnswerChunk("QUIC runs over UDP with 0-RTT.")
        check(manualGeminiChunk.qaID == manualGeminiID && manualGeminiChunk.question == "Compare TCP and QUIC", "Gemini manual turn keeps pre-bound QAItem UUID and question")
        let geminiTextPayload = GeminiLiveClient.makeClientTextTurnPayload(text: "Compare TCP and QUIC")
        let clientContent = geminiTextPayload["clientContent"] as? [String: Any]
        check(clientContent?["turnComplete"] as? Bool == true, "Gemini clientContent text turn marks turnComplete true")

        print("   ✅ Gemini Live input accumulation, thought filter, manual text turn, interruption, and setup retry verified")
    }

    // MARK: - 6B. Test Memory Bounds, Playback Queue Caps, FIFO Eviction & GoAway Budget
    static func testLiveClientMemoryBoundsPlaybackCapsAndGoAwayBudget() {
        print("▶️ [Test 6B] Testing Gemini/OpenAI TurnState caps, playback queue caps, FIFO eviction & GoAway budget...")

        // 1. GeminiLiveClient.TurnState rolling 800-char input transcript, 1,000-char question, 32,000-char answer caps
        var geminiTurn = GeminiLiveClient.TurnState()
        for idx in 0..<40 {
            _ = geminiTurn.appendInputTranscription("segment_\(idx)_" + String(repeating: "w", count: 35))
        }
        check(
            geminiTurn.currentInputTranscriptAccumulator.count <= GeminiLiveClient.TurnState.maxInputTranscriptCharacters,
            "Gemini input transcript accumulator must stay bounded at <= 800 chars"
        )
        check(
            geminiTurn.currentInputTranscriptAccumulator.contains("segment_39_")
                && !geminiTurn.currentInputTranscriptAccumulator.contains("segment_0_"),
            "Gemini input transcript accumulator must keep the rolling tail"
        )

        geminiTurn.prepareManualTurn(qaID: UUID(), question: String(repeating: "Q", count: 1_500))
        check(
            geminiTurn.currentSpokenQuestion.count == GeminiLiveClient.TurnState.maxSpokenQuestionCharacters,
            "Gemini spoken question must be capped at 1,000 chars"
        )

        let chunk5k = String(repeating: "A", count: 5_000)
        for _ in 0..<7 {
            _ = geminiTurn.appendAnswerChunk(chunk5k)
        }
        let overflowGemini = geminiTurn.appendAnswerChunk("OVERFLOW_IGNORED")
        check(
            geminiTurn.currentAnswerAccumulator.count == GeminiLiveClient.TurnState.maxAnswerCharacters
                && !overflowGemini.didAppend
                && !geminiTurn.currentAnswerAccumulator.contains("OVERFLOW_IGNORED"),
            "Gemini answer accumulator must cap at 32,000 chars and ignore overflow chunks"
        )

        // 2. GeminiLiveClient playback buffer queue cap & chunk byte cap
        let geminiClient = GeminiLiveClient.makeForTesting()
        check(
            geminiClient.tryReservePlaybackBufferSlot(byteCount: GeminiLiveClient.maxPlaybackChunkBytes + 2) == nil,
            "Gemini playback must reject single PCM chunks above maxPlaybackChunkBytes"
        )
        var reservedEpochs: [UInt64] = []
        for _ in 0..<GeminiLiveClient.maxPendingPlaybackBuffers {
            guard let epoch = geminiClient.tryReservePlaybackBufferSlot(byteCount: 4800) else {
                check(false, "Gemini playback must allow up to maxPendingPlaybackBuffers queued slots")
                return
            }
            reservedEpochs.append(epoch)
        }
        check(
            geminiClient.pendingPlaybackBufferCountForTesting == GeminiLiveClient.maxPendingPlaybackBuffers
                && geminiClient.tryReservePlaybackBufferSlot(byteCount: 4800) == nil,
            "Gemini playback must drop overflow chunks once 64 buffers are queued"
        )
        geminiClient.releasePlaybackBufferSlot(epoch: reservedEpochs[0])
        check(
            geminiClient.pendingPlaybackBufferCountForTesting == GeminiLiveClient.maxPendingPlaybackBuffers - 1
                && geminiClient.tryReservePlaybackBufferSlot(byteCount: 4800) != nil,
            "Gemini playback slot release frees capacity for the next chunk"
        )
        let staleEpoch = reservedEpochs[0]
        geminiClient.resetPlaybackBufferTracking()
        check(geminiClient.pendingPlaybackBufferCountForTesting == 0, "Gemini playback reset clears pending count")
        let freshEpoch = geminiClient.tryReservePlaybackBufferSlot(byteCount: 4800)!
        geminiClient.releasePlaybackBufferSlot(epoch: staleEpoch)
        check(
            geminiClient.pendingPlaybackBufferCountForTesting == 1,
            "Stale Gemini playback completion handlers from a prior turn must not decrement new turn queue count"
        )
        geminiClient.releasePlaybackBufferSlot(epoch: freshEpoch)
        check(geminiClient.pendingPlaybackBufferCountForTesting == 0, "Fresh Gemini epoch completion decrements count cleanly")

        // 3. GeminiLiveClient goAway bounded reconnect & retiring socket isolation
        for expectedAttempt in 1...GeminiLiveClient.maxGoAwayReconnects {
            let action = GeminiLiveClient.evaluateGoAway(
                currentGoAwayAttempts: expectedAttempt - 1,
                secondsSinceLastGoAway: 2.0
            )
            check(
                action == .reconnect(attempt: expectedAttempt, backoffSeconds: Double(expectedAttempt) * 1.5),
                "Rapid goAway attempt \(expectedAttempt) must apply bounded backoff"
            )
        }
        let goAwayExhausted = GeminiLiveClient.evaluateGoAway(
            currentGoAwayAttempts: GeminiLiveClient.maxGoAwayReconnects,
            secondsSinceLastGoAway: 2.0
        )
        if case .stopReconnectExhausted = goAwayExhausted {
            // Expected
        } else {
            check(false, "Exhausting rapid goAway budget must escalate to permanent failure")
        }
        let goAwayWindowReset = GeminiLiveClient.evaluateGoAway(
            currentGoAwayAttempts: GeminiLiveClient.maxGoAwayReconnects,
            secondsSinceLastGoAway: GeminiLiveClient.goAwayWindowResetSeconds + 1.0
        )
        check(
            goAwayWindowReset == .reconnect(attempt: 1, backoffSeconds: 1.5),
            "GoAway budget resets after sustained stable connection window"
        )

        let ephemeralSession = URLSession(configuration: .ephemeral)
        defer { ephemeralSession.invalidateAndCancel() }
        let activeTask = ephemeralSession.webSocketTask(with: URL(string: "wss://example.invalid/active")!)
        let staleTask = ephemeralSession.webSocketTask(with: URL(string: "wss://example.invalid/stale")!)
        var scheduledGoAwayReconnects: [(Int, Double)] = []
        let goAwayClient = GeminiLiveClient.makeForTesting()
        goAwayClient.onGoAwayScheduleReconnectForTesting = { attempt, backoff in
            scheduledGoAwayReconnects.append((attempt, backoff))
        }
        _ = goAwayClient.configureGoAwayTestState(activeTask: activeTask)

        // Stale socket goAway must be ignored
        let staleResult = goAwayClient.simulateGoAwayMessageForTesting(from: staleTask)
        check(
            !staleResult.socketCleared && !staleResult.isReconnecting && staleResult.goAwayAttempts == 0 && scheduledGoAwayReconnects.isEmpty,
            "GoAway from a stale WebSocket task must be ignored"
        )

        // Active socket goAway must disconnect immediately (preventing listenForMessages re-arm) and schedule backoff
        let activeResult = goAwayClient.simulateGoAwayMessageForTesting(from: activeTask)
        check(
            activeResult.socketCleared && activeResult.isReconnecting && activeResult.goAwayAttempts == 1
                && scheduledGoAwayReconnects.count == 1 && scheduledGoAwayReconnects[0].0 == 1 && scheduledGoAwayReconnects[0].1 == 1.5,
            "Active socket GoAway must disconnect retiring socket immediately and schedule bounded backoff reconnect"
        )

        // Rapid goAway past budget must disconnect and stop running permanently
        let exhaustedTask = ephemeralSession.webSocketTask(with: URL(string: "wss://example.invalid/exhausted")!)
        let exhaustedClient = GeminiLiveClient.makeForTesting()
        exhaustedClient.onGoAwayScheduleReconnectForTesting = { _, _ in
            check(false, "Exhausted GoAway budget must not schedule another reconnect")
        }
        _ = exhaustedClient.configureGoAwayTestState(
            activeTask: exhaustedTask,
            isReconnecting: false,
            goAwayAttempts: GeminiLiveClient.maxGoAwayReconnects,
            lastGoAwayUptime: ProcessInfo.processInfo.systemUptime - 1.0
        )
        let exhaustedResult = exhaustedClient.simulateGoAwayMessageForTesting(from: exhaustedTask)
        check(
            exhaustedResult.socketCleared && !exhaustedResult.isRunning && !exhaustedResult.isReconnecting,
            "Rapid GoAway loop past budget must disconnect and escalate to permanent stop"
        )

        // 4. OpenAILiveClient.TurnState FIFO eviction (<= 40) & character caps
        var openAITurn = OpenAILiveClient.TurnState()
        for idx in 0..<100 {
            _ = openAITurn.onInputTranscriptionCompleted(itemID: "item_\(idx)", transcript: "Question \(idx)")
            check(
                openAITurn.pendingTranscriptCount <= OpenAILiveClient.TurnState.maxPendingTranscriptCount,
                "OpenAI pendingTranscriptByUserItemID must never exceed 40 entries (step \(idx))"
            )
        }
        check(openAITurn.pendingTranscriptCount == 40, "OpenAI pendingTranscriptByUserItemID retains exactly 40 newest entries after 100 inserts")
        check(openAITurn.pendingTranscript(for: "item_0") == nil && openAITurn.pendingTranscript(for: "item_59") == nil, "FIFO eviction removes oldest 60 transcripts")
        check(openAITurn.pendingTranscript(for: "item_60") == "Question 60" && openAITurn.pendingTranscript(for: "item_99") == "Question 99", "FIFO eviction retains newest 40 transcripts")

        let longOpenAITranscript = String(repeating: "x", count: 1_200) + "_END_MARKER"
        let boundedTrans = openAITurn.onInputTranscriptionCompleted(itemID: "item_long", transcript: longOpenAITranscript)
        check(
            boundedTrans?.cleanedTranscript.count == OpenAILiveClient.TurnState.maxTranscriptCharacters
                && boundedTrans?.cleanedTranscript.hasSuffix("_END_MARKER") == true,
            "OpenAI incoming transcript must be bounded to 800 trailing characters"
        )

        openAITurn.prepareManualTurn(qaID: UUID(), itemID: "manual_long", question: String(repeating: "M", count: 1_400))
        check(
            openAITurn.currentSpokenQuestion.count == OpenAILiveClient.TurnState.maxSpokenQuestionCharacters,
            "OpenAI spoken question must be capped at 1,000 chars"
        )
        openAITurn.onResponseCreated()
        for _ in 0..<7 {
            _ = openAITurn.onAnswerDelta(chunk5k)
        }
        let overflowOpenAI = openAITurn.onAnswerDelta("OPENAI_OVERFLOW")
        check(
            openAITurn.currentAnswerAccumulator.count == OpenAILiveClient.TurnState.maxAnswerCharacters
                && !overflowOpenAI.didAppend
                && !openAITurn.currentAnswerAccumulator.contains("OPENAI_OVERFLOW"),
            "OpenAI answer accumulator must cap at 32,000 chars and ignore overflow deltas"
        )
        _ = openAITurn.onResponseDone(fallbackTranscript: nil)
        let fallbackDone = openAITurn.onResponseDone(fallbackTranscript: String(repeating: "F", count: 40_000))
        check(
            fallbackDone.finalAnswer.count == OpenAILiveClient.TurnState.maxAnswerCharacters,
            "OpenAI fallback response transcript must also cap at 32,000 chars"
        )

        // 5. OpenAILiveClient playback buffer queue cap & chunk byte cap
        let openAIClient = OpenAILiveClient.makeForTesting()
        check(
            openAIClient.tryReservePlaybackBufferSlot(byteCount: OpenAILiveClient.maxPlaybackChunkBytes + 2) == nil,
            "OpenAI playback must reject single PCM chunks above maxPlaybackChunkBytes"
        )
        var openAIEpochs: [UInt64] = []
        for _ in 0..<OpenAILiveClient.maxPendingPlaybackBuffers {
            guard let epoch = openAIClient.tryReservePlaybackBufferSlot(byteCount: 4800) else {
                check(false, "OpenAI playback must allow up to 64 queued buffers")
                return
            }
            openAIEpochs.append(epoch)
        }
        check(
            openAIClient.pendingPlaybackBufferCountForTesting == OpenAILiveClient.maxPendingPlaybackBuffers
                && openAIClient.tryReservePlaybackBufferSlot(byteCount: 4800) == nil,
            "OpenAI playback must drop overflow chunks once 64 buffers are queued"
        )
        openAIClient.resetPlaybackBufferTracking()
        check(openAIClient.pendingPlaybackBufferCountForTesting == 0, "OpenAI playback reset clears pending count")
        let nextOpenAIEpoch = openAIClient.tryReservePlaybackBufferSlot(byteCount: 4800)!
        openAIClient.releasePlaybackBufferSlot(epoch: openAIEpochs[0])
        check(
            openAIClient.pendingPlaybackBufferCountForTesting == 1,
            "Stale OpenAI playback completion handlers must not decrement a new turn's pending count"
        )
        openAIClient.releasePlaybackBufferSlot(epoch: nextOpenAIEpoch)
        check(openAIClient.pendingPlaybackBufferCountForTesting == 0, "Fresh OpenAI epoch completion decrements count cleanly")

        print("   ✅ Gemini/OpenAI memory caps, playback queue caps, FIFO eviction, and GoAway budget verified")
    }

    // MARK: - 7. Test Live Realtime WebSocket Handshake (Opt-In Only)
    static func testLiveOpenAIRealtimeHandshake() {
        print("▶️ [Test 7] Testing live OpenAI WebSocket connection with gpt-live-1.1...")

        guard ProcessInfo.processInfo.environment["MYCLUELY_RUN_LIVE_TESTS"] == "1",
              let apiKey = ProcessInfo.processInfo.environment["OPENAI_API_KEY"], !apiKey.isEmpty else {
            print("   Skipped live test; set MYCLUELY_RUN_LIVE_TESTS=1 and OPENAI_API_KEY to opt in.")
            return
        }

        let sema = DispatchSemaphore(value: 0)
        let url = URL(string: "wss://api.openai.com/v1/realtime?model=gpt-live-1.1")!
        var req = URLRequest(url: url)
        req.timeoutInterval = 10.0
        req.addValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let session = URLSession(configuration: .ephemeral)
        let ws = session.webSocketTask(with: req)
        ws.resume()

        var handshakeCompleted = false
        var sessionUpdated = false

        func sendSessionUpdate() {
            let sessionPayload = OpenAILiveClient.makeSessionUpdatePayload()
            let data = try! JSONSerialization.data(withJSONObject: sessionPayload)
            let jsonString = String(data: data, encoding: .utf8)!
            ws.send(.string(jsonString)) { error in
                if error != nil {
                    print("   Send session update failed (details omitted)")
                }
            }
        }

        func listen() {
            ws.receive { result in
                switch result {
                case .success(let msg):
                    if case .string(let text) = msg {
                        if text.contains("session.created") {
                            handshakeCompleted = true
                            sendSessionUpdate()
                            listen()
                        } else if text.contains("session.updated") {
                            sessionUpdated = true
                            sema.signal()
                        } else if text.contains("error") {
                            print("   Provider returned an error (details omitted)")
                            sema.signal()
                        } else {
                            listen()
                        }
                    }
                case .failure:
                    print("   WebSocket failed (details omitted)")
                    sema.signal()
                }
            }
        }

        listen()
        _ = sema.wait(timeout: .now() + 6.0)
        ws.cancel(with: .normalClosure, reason: nil)

        check(handshakeCompleted, "WebSocket must receive session.created from OpenAI")
        check(sessionUpdated, "WebSocket must receive session.updated after GA session.update text frame")
        print("   ✅ Live WebSocket connection and session.update verified with gpt-live-1.1!")
    }
}
