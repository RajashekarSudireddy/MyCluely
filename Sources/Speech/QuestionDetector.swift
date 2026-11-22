import Foundation

public final class QuestionDetector: @unchecked Sendable {
    private var debounceTimer: DispatchWorkItem?
    private let queue = DispatchQueue(label: "com.mycluely.questiondetector")
    private var lastCandidateQuestion: String?
    private var recentQuestions: Set<String> = []
    private let debounceInterval: TimeInterval
    private let deduplicationWindow: TimeInterval

    public var onQuestionDetected: ((String) -> Void)?

    private let interrogativeStarters: Set<String> = [
        "what", "why", "how", "who", "when", "where", "which", "whose", "whom",
        "can", "could", "would", "will", "should", "is", "are", "am", "was", "were",
        "do", "does", "did", "have", "has", "had", "may", "might"
    ]

    private let imperativePrefixes: [String] = [
        "explain ",
        "describe ",
        "walk me through ",
        "tell me about ",
        "tell me how ",
        "tell me what ",
        "tell me why ",
        "compare ",
        "define "
    ]

    private static let commonAbbreviations: Set<String> = [
        "e.g", "eg", "i.e", "ie", "vs", "etc",
        "dr", "mr", "mrs", "ms", "prof", "sr", "jr", "st",
        "no", "fig", "approx", "inc", "ltd", "co", "corp",
        "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec"
    ]

    public init(debounceInterval: TimeInterval = 1.1, deduplicationWindow: TimeInterval = 20.0) {
        self.debounceInterval = max(0.05, debounceInterval)
        self.deduplicationWindow = max(0.1, deduplicationWindow)
    }

    public func processTranscript(_ text: String, isFinal: Bool) {
        queue.async { [weak self] in
            guard let self = self else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                self.cancelPendingDebounce()
                return
            }

            // Extract the most recent candidate sentence without breaking decimals or abbreviations
            let candidate = self.extractLastSentence(from: trimmed)

            if self.isQuestion(candidate) {
                if isFinal {
                    self.triggerQuestion(candidate)
                } else {
                    self.scheduleDebounce(for: candidate)
                }
            } else {
                // Cancel armed debounce if a revised partial (or final) hypothesis is no longer a question
                self.cancelPendingDebounce()
            }
        }
    }

    private func extractLastSentence(from text: String) -> String {
        let chars = Array(text)
        guard !chars.isEmpty else { return text }

        var sentences: [String] = []
        var segmentStart = 0
        var i = 0

        while i < chars.count {
            let ch = chars[i]

            if ch == "\n" || ch == ";" {
                let slice = String(chars[segmentStart..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !slice.isEmpty {
                    sentences.append(slice)
                }
                segmentStart = i + 1
                i += 1
                continue
            }

            if ch == "?" || ch == "!" {
                var end = i
                while end + 1 < chars.count && (chars[end + 1] == "?" || chars[end + 1] == "!") {
                    end += 1
                }
                if end + 1 < chars.count && Self.isClosingQuote(chars[end + 1]) {
                    end += 1
                }
                let slice = String(chars[segmentStart...end]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !slice.isEmpty {
                    sentences.append(slice)
                }
                segmentStart = end + 1
                i = end + 1
                continue
            }

            if ch == "." {
                if Self.isSentenceTerminatingPeriod(chars: chars, index: i) {
                    var end = i
                    if end + 1 < chars.count && Self.isClosingQuote(chars[end + 1]) {
                        end += 1
                    }
                    let slice = String(chars[segmentStart...end]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !slice.isEmpty {
                        sentences.append(slice)
                    }
                    segmentStart = end + 1
                    i = end + 1
                    continue
                }
            }

            i += 1
        }

        if segmentStart < chars.count {
            let tail = String(chars[segmentStart..<chars.count]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty {
                sentences.append(tail)
            }
        }

        return sentences.last ?? text
    }

    private static func isSentenceTerminatingPeriod(chars: [Character], index: Int) -> Bool {
        let next: Character? = (index + 1 < chars.count) ? chars[index + 1] : nil

        // Never split inside decimals/versions (2.0, v1.2.3, .5), dotted identifiers (Node.js, e.g.), or ellipses (...)
        if let next {
            if next.isNumber || next.isLetter || next == "." {
                return false
            }
        }

        // Inspect the token immediately preceding the period
        var scan = index - 1
        while scan >= 0 && (chars[scan].isLetter || chars[scan] == ".") {
            scan -= 1
        }
        if scan + 1 < index {
            let rawToken = String(chars[(scan + 1)..<index]).lowercased()
            let trimmedToken = rawToken.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if commonAbbreviations.contains(trimmedToken) {
                return false
            }
            // Single-letter initial followed by more text (e.g. "U. S." or "J. K.")
            if trimmedToken.count == 1, let only = trimmedToken.first, only.isLetter, next != nil {
                return false
            }
        }

        return true
    }

    private static func isClosingQuote(_ ch: Character) -> Bool {
        ch == "\"" || ch == "'" || ch == "\u{201D}" || ch == "\u{2019}"
    }

    private func isQuestion(_ sentence: String) -> Bool {
        let clean = sentence.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`\u{201C}\u{201D}\u{2018}\u{2019} "))
        var body = clean
        while let last = body.last, last == "." || last == "?" || last == "!" || last == ";" {
            body.removeLast()
        }
        let words = body.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",:;()[]\"'`")) }
            .filter { !$0.isEmpty }

        // Exclude ultra-short interjections like "what?", "really?"
        guard words.count >= 3 else { return false }

        // 1. Check for explicit question mark in the extracted candidate sentence
        if clean.contains("?") {
            return true
        }

        // 2. Check direct prompt imperatives ("explain ...", "describe ...", "walk me through ...", "tell me about ...")
        let lowerClause = body.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let imperativeCandidate: String
        if lowerClause.hasPrefix("please ") {
            imperativeCandidate = String(lowerClause.dropFirst("please ".count)).trimmingCharacters(in: .whitespaces)
        } else {
            imperativeCandidate = lowerClause
        }
        if imperativePrefixes.contains(where: { imperativeCandidate.hasPrefix($0) }) {
            return true
        }

        // 3. Check interrogative starters (excluding negative imperatives like "do not ...")
        if let first = words.first, interrogativeStarters.contains(first) {
            if first == "do", words.count >= 2, words[1] == "not" || words[1] == "n't" || words[1] == "nt" {
                return false
            }
            return true
        }

        // 4. Conversational request phrases
        if lowerClause.contains("can you ") ||
           lowerClause.contains("could you ") ||
           lowerClause.contains("would you ") ||
           lowerClause.contains("how do i ") ||
           lowerClause.contains("how does ") ||
           lowerClause.contains("what does ") ||
           lowerClause.contains("what is ") ||
           lowerClause.contains("tell me about ") ||
           lowerClause.contains("walk me through ") ||
           lowerClause.contains("do you know ") {
            return true
        }

        return false
    }

    private func scheduleDebounce(for question: String) {
        debounceTimer?.cancel()
        lastCandidateQuestion = question

        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self, let q = self.lastCandidateQuestion else { return }
            self.triggerQuestion(q)
        }
        debounceTimer = workItem

        queue.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
    }

    private func cancelPendingDebounce() {
        debounceTimer?.cancel()
        debounceTimer = nil
        lastCandidateQuestion = nil
    }

    private func triggerQuestion(_ question: String) {
        cancelPendingDebounce()

        var cleaned = question.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`\u{201C}\u{201D}\u{2018}\u{2019}"))
        while let last = cleaned.last, last == "." || last == "!" || last == ";" {
            cleaned.removeLast()
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        let normalized = cleaned.lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "?!;:\"'` "))
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalized.isEmpty else { return }
        guard !recentQuestions.contains(normalized) else { return }

        recentQuestions.insert(normalized)

        let window = deduplicationWindow
        queue.asyncAfter(deadline: .now() + window) { [weak self] in
            self?.recentQuestions.remove(normalized)
        }

        let formatted = cleaned.hasSuffix("?") ? cleaned : "\(cleaned)?"

        DispatchQueue.main.async { [weak self] in
            self?.onQuestionDetected?(formatted)
        }
    }

    /// Resets pending partial/debounce state across 60s STT rollovers while preserving `recentQuestions` deduplication.
    public func resetPendingState() {
        queue.async { [weak self] in
            self?.cancelPendingDebounce()
        }
    }

    public func reset() {
        queue.async { [weak self] in
            self?.cancelPendingDebounce()
            self?.recentQuestions.removeAll()
        }
    }
}
