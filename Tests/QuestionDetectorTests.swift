import Foundation
import Darwin

@main
struct QuestionDetectorTestsRunner {
    private static func check(_ condition: Bool, _ message: String) {
        guard condition else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    static func main() {
        print("🧪 Running QuestionDetector Automated Test Suite...")

        testCoreFinalQuestionsAndStatements()
        testDecimalVersionAndAbbreviationSentences()
        testImperativePrompts()
        testPartialHypothesisRevisionCancelsDebounce()
        testRolloverPendingResetPreservesDeduplication()

        print("✅ All QuestionDetector tests passed successfully!")
    }

    private static func testCoreFinalQuestionsAndStatements() {
        let detector = QuestionDetector()
        var detectedQuestions: [String] = []
        detector.onQuestionDetected = { q in
            detectedQuestions.append(q)
        }

        // 1. Direct question with question mark
        detector.processTranscript("What is the difference between TCP and UDP?", isFinal: true)

        // 2. Plain statements (must NOT trigger)
        detector.processTranscript("Today is a sunny day in San Francisco.", isFinal: true)
        detector.processTranscript("I went to the store.", isFinal: true)
        detector.processTranscript("Do not restart the production database.", isFinal: true)

        // 3. Question without question mark
        detector.processTranscript("Can you explain how concurrency works in Swift", isFinal: true)

        // 4. Short interjections (must NOT trigger)
        detector.processTranscript("What?", isFinal: true)
        detector.processTranscript("Why?", isFinal: true)

        // 5. Multi-sentence containing question
        detector.processTranscript("The previous deployment failed. How do we roll it back?", isFinal: true)

        // 6. Deduplication within 20s window
        detector.processTranscript("What is the difference between TCP and UDP?", isFinal: true)

        RunLoop.main.run(until: Date().addingTimeInterval(0.15))

        check(detectedQuestions.count == 3, "Expected exactly 3 core questions, got \(detectedQuestions.count): \(detectedQuestions)")
        check(detectedQuestions[0] == "What is the difference between TCP and UDP?", "Expected exact Test 1 question")
        check(detectedQuestions[1] == "Can you explain how concurrency works in Swift?", "Expected exact Test 3 question")
        check(detectedQuestions[2] == "How do we roll it back?", "Expected exact Test 5 question")
    }

    private static func testDecimalVersionAndAbbreviationSentences() {
        let detector = QuestionDetector()
        var detected: [String] = []
        detector.onQuestionDetected = { q in
            detected.append(q)
        }

        detector.processTranscript("Can you explain OAuth 2.0?", isFinal: true)
        detector.processTranscript("We upgraded to Swift 6.4. What changed in v1.2.3?", isFinal: true)
        detector.processTranscript(
            "Dr. Smith joined the call. How does Next.js handle e.g. server actions vs. API routes?",
            isFinal: true
        )

        RunLoop.main.run(until: Date().addingTimeInterval(0.15))

        check(detected.count == 3, "Expected 3 decimal/version/abbreviation questions, got \(detected.count): \(detected)")
        check(detected[0] == "Can you explain OAuth 2.0?", "Decimal version question must remain intact: got \(detected[0])")
        check(detected[1] == "What changed in v1.2.3?", "Multi-dot version question must remain intact: got \(detected[1])")
        check(
            detected[2] == "How does Next.js handle e.g. server actions vs. API routes?",
            "Abbreviations and dotted framework names must remain intact: got \(detected[2])"
        )
    }

    private static func testImperativePrompts() {
        let detector = QuestionDetector()
        var detected: [String] = []
        detector.onQuestionDetected = { q in
            detected.append(q)
        }

        detector.processTranscript("Explain the CAP theorem in distributed systems.", isFinal: true)
        detector.processTranscript("Describe how virtual memory paging works", isFinal: true)
        detector.processTranscript("Walk me through the OAuth 2.0 handshake", isFinal: true)
        detector.processTranscript("Tell me about actor isolation in Swift", isFinal: true)
        detector.processTranscript("I went to the store yesterday afternoon.", isFinal: true)

        RunLoop.main.run(until: Date().addingTimeInterval(0.15))

        check(detected.count == 4, "Expected 4 imperative prompts detected, got \(detected.count): \(detected)")
        check(detected[0] == "Explain the CAP theorem in distributed systems?", "Expected explain imperative")
        check(detected[1] == "Describe how virtual memory paging works?", "Expected describe imperative")
        check(detected[2] == "Walk me through the OAuth 2.0 handshake?", "Expected walk-me-through imperative")
        check(detected[3] == "Tell me about actor isolation in Swift?", "Expected tell-me-about imperative")
    }

    private static func testPartialHypothesisRevisionCancelsDebounce() {
        let detector = QuestionDetector(debounceInterval: 0.12, deduplicationWindow: 20.0)
        var detected: [String] = []
        detector.onQuestionDetected = { q in
            detected.append(q)
        }

        // Partial briefly looks like a question, then revises to a statement before debounce fires
        detector.processTranscript("Can we deploy today", isFinal: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        detector.processTranscript("Ken will deploy today", isFinal: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.22))

        check(detected.isEmpty, "Revised non-question partial must cancel pending debounce timer, got: \(detected)")

        // Genuine partial question followed by silence must fire after debounce
        detector.processTranscript("How do we scale Postgres", isFinal: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.22))

        check(detected == ["How do we scale Postgres?"], "Unrevised partial question must fire after silence debounce, got: \(detected)")
    }

    private static func testRolloverPendingResetPreservesDeduplication() {
        let detector = QuestionDetector(debounceInterval: 0.12, deduplicationWindow: 20.0)
        var detected: [String] = []
        detector.onQuestionDetected = { q in
            detected.append(q)
        }

        detector.processTranscript("Can you explain OAuth 2.0?", isFinal: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        check(detected.count == 1, "Initial question must trigger once")

        // Arm a partial right before simulated 60s rollover, then call resetPendingState()
        detector.processTranscript("What is the latency budget", isFinal: false)
        detector.resetPendingState()
        RunLoop.main.run(until: Date().addingTimeInterval(0.22))
        check(detected.count == 1, "resetPendingState() must cancel in-flight partial debounce")

        // Re-detecting the same question right after 60s rollover must STILL be deduplicated
        detector.processTranscript("Can you explain OAuth 2.0?", isFinal: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        check(detected.count == 1, "resetPendingState() must preserve recentQuestions deduplication across rollover")

        // Full reset() on session stop clears deduplication
        detector.reset()
        detector.processTranscript("Can you explain OAuth 2.0?", isFinal: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        check(detected.count == 2, "Full reset() must clear deduplication for a new session")
    }
}
