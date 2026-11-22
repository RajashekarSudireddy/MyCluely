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

    public var body: some View {
        Group {
            if let attributed = Self.buildAttributedString(from: text, fontSize: fontSize) {
                Text(attributed)
            } else {
                Text(text)
            }
        }
        .font(.system(size: fontSize, weight: .regular))
        .lineSpacing(lineSpacing)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }

    public static func buildAttributedString(from rawText: String, fontSize: CGFloat = 12.5) -> AttributedString? {
        guard !rawText.isEmpty else { return nil }
        let lines = rawText.components(separatedBy: "\n")
        var result = AttributedString()
        var inCodeBlock = false
        var appendedLineCount = 0

        for line in lines {
            let trimmedFence = line.trimmingCharacters(in: .whitespaces)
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
                result.append(codeLine)
                continue
            }

            let normalized = normalizeMarkdownBlockPrefix(line)
            if let parsed = try? AttributedString(
                markdown: normalized,
                options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            ) {
                result.append(parsed)
            } else {
                result.append(AttributedString(normalized))
            }
        }

        return result
    }

    private static func normalizeMarkdownBlockPrefix(_ line: String) -> String {
        let leadingWhitespaceCount = line.prefix(while: { $0 == " " || $0 == "\t" }).count
        let indent = String(line.prefix(leadingWhitespaceCount))
        let remainder = String(line.dropFirst(leadingWhitespaceCount))

        for bullet in ["- ", "* ", "+ "] {
            if remainder.hasPrefix(bullet) {
                return indent + "• " + remainder.dropFirst(bullet.count)
            }
        }

        for heading in ["#### ", "### ", "## ", "# "] {
            if remainder.hasPrefix(heading) {
                let title = remainder.dropFirst(heading.count).trimmingCharacters(in: .whitespaces)
                return title.isEmpty ? indent : "\(indent)**\(title)**"
            }
        }

        return line
    }
}

public struct QuestionAnswerCard: View {
    public let item: QAItem
    public let onDismiss: () -> Void
    public let onRegenerate: () -> Void
    public let canRegenerate: Bool
    
    @State private var copied: Bool = false
    
    public init(item: QAItem, onDismiss: @escaping () -> Void, onRegenerate: @escaping () -> Void, canRegenerate: Bool = true) {
        self.item = item
        self.onDismiss = onDismiss
        self.onRegenerate = onRegenerate
        self.canRegenerate = canRegenerate
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header with Question and Actions
            HStack(alignment: .top, spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "questionmark.circle.fill")
                        .foregroundColor(Theme.questionColor)
                        .font(.system(size: 13))
                    
                    Text(item.question)
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundColor(.primary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                Spacer(minLength: 8)
                
                HStack(spacing: 6) {
                    if !item.answer.isEmpty {
                        Button(action: copyToClipboard) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11))
                                .foregroundColor(copied ? .green : .secondary)
                                .frame(width: 22, height: 22)
                                .background(Color.primary.opacity(0.06))
                                .clipShape(Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .contentShape(Circle())
                        .help("Copy answer to clipboard")
                    }
                    
                    Button(action: onRegenerate) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .frame(width: 22, height: 22)
                            .background(Color.primary.opacity(0.06))
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .contentShape(Circle())
                    .disabled(!canRegenerate || item.status == .generating)
                    .help(canRegenerate ? "Regenerate answer" : "Stop Cloud Live before regenerating an answer.")
                    
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.secondary)
                            .frame(width: 22, height: 22)
                            .background(Color.primary.opacity(0.06))
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .contentShape(Circle())
                    .help("Dismiss")
                }
            }
            
            Divider()
                .opacity(0.3)
            
            // Answer Content / Streaming State
            switch item.status {
            case .detecting:
                HStack(spacing: 8) {
                    Button("Generate Answer", action: onRegenerate)
                        .buttonStyle(.bordered)
                        .disabled(!canRegenerate)
                    Text("Question detected.")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .padding(.vertical, 3)
                
            case .generating:
                if !item.answer.isEmpty {
                    // Streaming live answer
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "sparkles")
                            .foregroundColor(Theme.answerColor)
                            .font(.system(size: 12))
                            .padding(.top, 2)
                        
                        MarkdownAnswerView(text: item.answer, fontSize: 12.5)
                            .foregroundColor(.primary)
                        
                        Spacer()
                    }
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                            .scaleEffect(0.6)
                            .frame(width: 14, height: 14)
                        Text("Generating an answer…")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                    .padding(.vertical, 3)
                }
                
            case .completed:
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "sparkles")
                        .foregroundColor(Theme.answerColor)
                        .font(.system(size: 12))
                        .padding(.top, 2)
                    
                    MarkdownAnswerView(text: item.answer, fontSize: 12.5)
                        .foregroundColor(.primary)
                    
                    Spacer()
                }
                
            case .error(let errorMsg):
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.red)
                        .font(.system(size: 12))
                    
                    Text(item.answer.isEmpty ? errorMsg : item.answer)
                        .font(.system(size: 11.5))
                        .foregroundColor(.red)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    
                    Spacer()
                }
            }
        }
        .padding(10)
        .background(Theme.cardBackground)
        .cornerRadius(Theme.innerCornerRadius)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.innerCornerRadius)
                .stroke(item.status == .generating ? Theme.answerColor.opacity(0.4) : Theme.questionColor.opacity(0.25), lineWidth: 1)
        )
    }
    
    private func copyToClipboard() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.answer, forType: .string)
        withAnimation(.spring()) {
            copied = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            withAnimation(.spring()) {
                copied = false
            }
        }
    }
}
