import SwiftUI
import AppKit

public struct MarkdownAnswerView: View {
    public let text: String
    public let fontSize: CGFloat
    public let lineSpacing: CGFloat

    public init(text: String, fontSize: CGFloat = 12.5, lineSpacing: CGFloat = 2) {
        self.text = text
        self.fontSize = fontSize
        self.lineSpacing = lineSpacing
    }

    public static let maxRenderedCharacterCount = 64_000
    public static let truncationNotice = "[Answer truncated for display]"

    public enum MarkdownBlock: Identifiable, Equatable {
        case prose(id: Int, text: String)
        case code(id: Int, language: String?, code: String)

        public var id: Int {
            switch self {
            case .prose(let id, _), .code(let id, _, _):
                return id
            }
        }
    }

    public var body: some View {
        let blocks = Self.parseBlocks(from: text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                switch block {
                case .prose(_, let content):
                    proseView(content)
                case .code(_, let language, let code):
                    codeBlockView(language: language, code: code)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { _ in .discarded })
    }

    @ViewBuilder
    private func proseView(_ content: String) -> some View {
        Group {
            if let attributed = Self.buildAttributedString(from: content, fontSize: fontSize) {
                Text(attributed)
            } else {
                Text(content)
            }
        }
        .font(.system(size: fontSize, weight: .regular))
        .foregroundColor(Theme.onSurface)
        .lineSpacing(lineSpacing)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func codeBlockView(language: String?, code: String) -> some View {
        MarkdownCodeBlockView(language: language, code: code, fontSize: fontSize, lineSpacing: lineSpacing)
    }

    public static func parseBlocks(from rawText: String) -> [MarkdownBlock] {
        guard !rawText.isEmpty else { return [] }
        let boundedText: String
        let wasTruncated: Bool
        if let cutoff = rawText.index(
            rawText.startIndex,
            offsetBy: maxRenderedCharacterCount,
            limitedBy: rawText.endIndex
        ), cutoff < rawText.endIndex {
            boundedText = String(rawText[..<cutoff])
            wasTruncated = true
        } else {
            boundedText = rawText
            wasTruncated = false
        }

        let lines = boundedText.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var proseLines: [String] = []
        var codeLines: [String] = []
        var codeLanguage: String?
        var inCodeBlock = false
        var nextID = 0

        func flushProse() {
            defer { proseLines.removeAll(keepingCapacity: true) }
            guard let firstNonBlank = proseLines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  let lastNonBlank = proseLines.lastIndex(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                return
            }
            blocks.append(.prose(id: nextID, text: proseLines[firstNonBlank...lastNonBlank].joined(separator: "\n")))
            nextID += 1
        }

        func flushCode() {
            let content = codeLines.joined(separator: "\n")
            codeLines.removeAll(keepingCapacity: true)
            let lang = codeLanguage
            codeLanguage = nil
            guard !content.isEmpty || lang != nil else { return }
            blocks.append(.code(id: nextID, language: lang, code: content))
            nextID += 1
        }

        for line in lines {
            let trimmedFence = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedFence.hasPrefix("```") {
                if inCodeBlock {
                    flushCode()
                    inCodeBlock = false
                } else {
                    flushProse()
                    let lang = String(trimmedFence.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    codeLanguage = lang.isEmpty ? nil : lang
                    inCodeBlock = true
                }
                continue
            }

            if inCodeBlock {
                codeLines.append(line)
            } else {
                proseLines.append(line)
            }
        }

        if inCodeBlock {
            flushCode()
        } else {
            flushProse()
        }

        if wasTruncated {
            blocks.append(.prose(id: nextID, text: truncationNotice))
        } else if blocks.isEmpty {
            return [.prose(id: 0, text: boundedText)]
        }
        return blocks
    }

    public static func buildAttributedString(from rawText: String, fontSize: CGFloat = 12.5) -> AttributedString? {
        guard !rawText.isEmpty else { return nil }
        let boundedText: String
        if let cutoff = rawText.index(
            rawText.startIndex,
            offsetBy: maxRenderedCharacterCount,
            limitedBy: rawText.endIndex
        ), cutoff < rawText.endIndex {
            boundedText = String(rawText[..<cutoff]) + "\n\n" + truncationNotice
        } else {
            boundedText = rawText
        }

        let lines = boundedText.components(separatedBy: "\n")
        var result = AttributedString()
        var inCodeBlock = false
        var appendedLineCount = 0

        for line in lines {
            let trimmedFence = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedFence.hasPrefix("```") {
                inCodeBlock.toggle()
                continue
            }

            if appendedLineCount > 0 {
                result.append(AttributedString("\n"))
            }
            appendedLineCount += 1

            if inCodeBlock {
                var codeLine = AttributedString(line)
                codeLine.font = .system(size: max(10, fontSize - 0.5), design: .monospaced)
                codeLine.foregroundColor = Theme.primaryLight
                result.append(codeLine)
                continue
            }

            let normalized = normalizeMarkdownBlockPrefix(line)
            if var parsed = try? AttributedString(
                markdown: normalized.text,
                options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            ) {
                parsed.link = nil
                parsed.imageURL = nil
                let codeRanges = parsed.runs.compactMap { run -> Range<AttributedString.Index>? in
                    guard let intent = run.inlinePresentationIntent, intent.contains(.code) else {
                        return nil
                    }
                    return run.range
                }
                for range in codeRanges {
                    parsed[range].font = .system(size: max(10, fontSize - 0.5), design: .monospaced)
                    parsed[range].foregroundColor = Theme.primaryLight
                    parsed[range].backgroundColor = Theme.surfaceLowest
                }
                if normalized.isBullet, let bulletRange = parsed.range(of: "•") {
                    parsed[bulletRange].foregroundColor = Theme.primaryLight
                }
                result.append(parsed)
            } else {
                result.append(AttributedString(normalized.text))
            }
        }

        result.link = nil
        result.imageURL = nil
        return result
    }

    private static func normalizeMarkdownBlockPrefix(_ line: String) -> (text: String, isBullet: Bool) {
        let leadingWhitespaceCount = line.prefix(while: { $0 == " " || $0 == "\t" }).count
        let indent = String(line.prefix(leadingWhitespaceCount))
        let remainder = String(line.dropFirst(leadingWhitespaceCount))

        for bullet in ["- ", "* ", "+ "] {
            if remainder.hasPrefix(bullet) {
                return (indent + "• " + remainder.dropFirst(bullet.count), true)
            }
        }

        for heading in ["#### ", "### ", "## ", "# "] {
            if remainder.hasPrefix(heading) {
                let title = remainder.dropFirst(heading.count).trimmingCharacters(in: .whitespaces)
                return (title.isEmpty ? indent : "\(indent)**\(title)**", false)
            }
        }

        return (line, false)
    }
}

@MainActor
private struct MarkdownCodeBlockView: View {
    let language: String?
    let code: String
    let fontSize: CGFloat
    let lineSpacing: CGFloat

    @State private var copied = false
    @State private var isHoveringCopy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text((language?.isEmpty == false ? language! : "CODE").uppercased())
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.mutedText)
                    .tracking(0.6)
                    .lineLimit(1)

                Spacer()

                Button(action: copyCode) {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9, weight: .semibold))
                        Text(copied ? "Copied" : "Copy")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundColor(copied ? Theme.tertiaryGreen : (isHoveringCopy ? Theme.onSurface : Theme.onSurfaceVariant))
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(
                        copied ? Theme.tertiaryGreen.opacity(0.14) : (isHoveringCopy ? Theme.surfaceHighest : Theme.surfaceHigh),
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .onHover { isHoveringCopy = $0 }
                .help("Copy code snippet")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Theme.surface.opacity(0.65))

            Rectangle()
                .fill(Theme.borderSubtle)
                .frame(height: 0.75)

            Text(code)
                .font(.system(size: max(10.5, fontSize - 1), weight: .regular, design: .monospaced))
                .foregroundColor(Theme.primaryLight)
                .lineSpacing(max(2, lineSpacing))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
        }
        .background(Theme.surfaceLowest, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Theme.borderMedium, lineWidth: 1)
        )
    }

    private func copyCode() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        withAnimation(.easeInOut(duration: 0.16)) { copied = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            withAnimation(.easeInOut(duration: 0.16)) { copied = false }
        }
    }
}

@MainActor
public struct QuestionAnswerCard: View {
    public let item: QAItem
    public let onDismiss: () -> Void
    public let onRegenerate: () -> Void
    public let canRegenerate: Bool
    public let onToggleBookmark: (() -> Void)?

    @State private var copied: Bool = false

    public init(
        item: QAItem,
        onDismiss: @escaping () -> Void,
        onRegenerate: @escaping () -> Void,
        canRegenerate: Bool = true,
        onToggleBookmark: (() -> Void)? = nil
    ) {
        self.item = item
        self.onDismiss = onDismiss
        self.onRegenerate = onRegenerate
        self.canRegenerate = canRegenerate
        self.onToggleBookmark = onToggleBookmark
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            detectedQuestionCard
            answerContainerCard
        }
    }

    // MARK: - Detected Question Callout

    private var detectedQuestionCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("DETECTED QUESTION")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Theme.mutedText)
                    .tracking(0.8)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 6)

                if let meta = questionMetadataLabel {
                    Text(meta)
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundColor(Theme.mutedText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }

            Text(item.question)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.onSurface)
                .lineLimit(3)
                .lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .stitchCard(
            background: Theme.surfaceLow,
            cornerRadius: Theme.innerCornerRadius,
            borderColor: Theme.borderSubtle,
            lineWidth: 1
        )
    }

    // MARK: - Studio Answer Container

    private var answerContainerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Theme.primaryBlue.opacity(0.16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(Theme.primaryBlue.opacity(0.35), lineWidth: 1)
                        )
                    Image(systemName: "sparkles")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(Theme.primaryLight)
                }
                .frame(width: 20, height: 20)

                Text(answerHeaderTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(Theme.onSurface)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if item.status == .generating {
                    StitchStatusPill("STREAMING", color: Theme.tertiaryGreen, showDot: true)
                } else if case .error = item.status {
                    StitchStatusPill("ERROR", color: Theme.errorCoral)
                }

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    if let onToggleBookmark {
                        HUDCircleIconButton(
                            systemName: item.isBookmarked ? "bookmark.fill" : "bookmark",
                            iconSize: 10,
                            weight: .medium,
                            isSelected: item.isBookmarked,
                            selectedColor: Theme.warningAmber,
                            help: item.isBookmarked ? "Remove bookmark" : "Bookmark answer",
                            action: onToggleBookmark
                        )
                    }

                    if !item.answer.isEmpty {
                        HUDCircleIconButton(
                            systemName: copied ? "checkmark" : "doc.on.doc",
                            iconSize: 10,
                            weight: .medium,
                            isSelected: copied,
                            selectedColor: Theme.tertiaryGreen,
                            help: "Copy answer to clipboard",
                            action: copyToClipboard
                        )
                    }

                    HUDCircleIconButton(
                        systemName: "arrow.clockwise",
                        iconSize: 10,
                        weight: .medium,
                        tintOverride: (!canRegenerate || item.status == .generating)
                            ? Theme.mutedText.opacity(0.55)
                            : nil,
                        help: canRegenerate ? "Regenerate answer" : "Stop Cloud Live before regenerating an answer.",
                        action: onRegenerate
                    )
                    .disabled(!canRegenerate || item.status == .generating)

                    HUDCircleIconButton(
                        systemName: "xmark",
                        iconSize: 9.5,
                        weight: .bold,
                        help: "Dismiss",
                        action: onDismiss
                    )
                }
            }

            Rectangle()
                .fill(Theme.borderSubtle)
                .frame(height: 1)

            answerBody
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .stitchCard(
            background: Theme.surfaceContainer,
            cornerRadius: Theme.innerCornerRadius,
            borderColor: answerBorderColor,
            lineWidth: 1
        )
    }

    @ViewBuilder
    private var answerBody: some View {
        switch item.status {
        case .detecting:
            HStack(spacing: 8) {
                Button(action: onRegenerate) {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Generate Answer")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(canRegenerate ? .white : Theme.mutedText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        canRegenerate ? Theme.primaryBlue : Theme.surfaceHigh,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canRegenerate)

                Text("Question detected")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Theme.mutedText)
                Spacer()
            }
            .padding(.vertical, 2)

        case .generating:
            if !item.answer.isEmpty {
                MarkdownAnswerView(text: item.answer, fontSize: 12.5, lineSpacing: 3)
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                        .frame(width: 14, height: 14)
                    Text("Synthesizing response…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Theme.onSurfaceVariant)
                    Spacer()
                }
                .padding(.vertical, 4)
            }

        case .completed:
            MarkdownAnswerView(text: item.answer, fontSize: 12.5, lineSpacing: 3)

        case .error(let errorMsg):
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(Theme.errorCoral)
                    .font(.system(size: 12))
                    .padding(.top, 1)

                Text(item.answer.isEmpty ? errorMsg : item.answer)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(Theme.errorCoral)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }
            .padding(8)
            .background(Theme.errorCoral.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Theme.errorCoral.opacity(0.28), lineWidth: 1)
            )
        }
    }

    // MARK: - Helpers

    private var answerHeaderTitle: String {
        if let providerLabel = item.providerLabel, !providerLabel.isEmpty {
            return providerLabel
        }
        return "AI Response"
    }

    private var questionMetadataLabel: String? {
        let timeString = Self.timeFormatter.string(from: item.timestamp)
        if let sourceLabel = item.sourceLabel, !sourceLabel.isEmpty {
            return "\(sourceLabel) · \(timeString)"
        }
        return timeString
    }

    private var answerBorderColor: Color {
        switch item.status {
        case .generating:
            return Theme.primaryBlue.opacity(0.45)
        case .error:
            return Theme.errorCoral.opacity(0.45)
        case .detecting, .completed:
            return Theme.borderSubtle
        }
    }

    private func copyToClipboard() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.answer, forType: .string)
        withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) {
            copied = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) {
                copied = false
            }
        }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
