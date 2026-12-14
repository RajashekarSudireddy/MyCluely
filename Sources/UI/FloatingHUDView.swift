import SwiftUI
import AppKit

public enum PermissionBannerAction: Equatable, Sendable {
    case appSettings
    case systemPrivacy(anchor: String)

    public static func resolve(for message: String) -> PermissionBannerAction {
        let lower = message.lowercased()
        if lower.contains("api key")
            || lower.contains("api credentials")
            || lower.contains("keychain")
            || lower.contains("secure storage")
            || lower.contains("quota")
            || lower.contains("401")
            || lower.contains("403") {
            return .appSettings
        }
        if lower.contains("microphone") {
            return .systemPrivacy(anchor: "Privacy_Microphone")
        }
        if lower.contains("speech") {
            return .systemPrivacy(anchor: "Privacy_SpeechRecognition")
        }
        if lower.contains("screen") || lower.contains("system audio") || lower.contains("display") {
            return .systemPrivacy(anchor: "Privacy_ScreenCapture")
        }
        return .appSettings
    }

    @MainActor
    public static func open(for message: String, openAppSettings: () -> Void) {
        switch resolve(for: message) {
        case .appSettings:
            openAppSettings()
        case .systemPrivacy(let anchor):
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
                NSWorkspace.shared.open(url)
            } else {
                openAppSettings()
            }
        }
    }
}

@MainActor
public struct FloatingHUDView: View {
    @ObservedObject private var appState: AppState
    @ObservedObject private var session = ListeningSessionController.shared
    @State private var copiedHistoryItemID: UUID? = nil
    private let bodyViewportHeight: CGFloat?
    private let onGenerateAnswer: ((QAItem) -> Void)?

    public init(
        appState: AppState,
        onGenerateAnswer: ((QAItem) -> Void)? = nil,
        bodyViewportHeight: CGFloat? = nil
    ) {
        self.appState = appState
        self.onGenerateAnswer = onGenerateAnswer
        self.bodyViewportHeight = bodyViewportHeight
    }

    public init() {
        self.init(appState: .shared)
    }

    private var isPillPresentation: Bool {
        appState.isAuthenticated && !appState.needsSessionAPIKey && appState.isPillMode
    }

    private var hudWidth: CGFloat {
        isPillPresentation ? Theme.pillHUDWidth : Theme.fullHUDWidth
    }

    private var hudCornerRadius: CGFloat {
        isPillPresentation ? 26 : Theme.cardCornerRadius
    }

    public var body: some View {
        VStack(spacing: 0) {
            if !appState.isAuthenticated {
                AuthView(appState: appState)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.96)),
                        removal: .opacity.combined(with: .scale(scale: 0.96))
                    ))
            } else if appState.needsSessionAPIKey {
                ApiKeyPromptView(appState: appState)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.96)),
                        removal: .opacity.combined(with: .scale(scale: 0.96))
                    ))
            } else {
                mainHUDContent
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.96)),
                        removal: .opacity.combined(with: .scale(scale: 0.96))
                    ))
            }
        }
        .frame(width: hudWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                Theme.surface.opacity(appState.hudBackdropOpacity)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: hudCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: hudCornerRadius, style: .continuous)
                .stroke(Theme.borderMedium, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.42), radius: 16, x: 0, y: 8)
        .preferredColorScheme(.dark)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: appState.isPillMode)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: appState.activeQA)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: appState.isAuthenticated)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: appState.needsSessionAPIKey)
    }

    // MARK: - Main HUD Content

    private var mainHUDContent: some View {
        VStack(spacing: 0) {
            if appState.isPillMode {
                pillBar
            } else {
                fullHeaderBar
                if let bodyViewportHeight {
                    ScrollView(.vertical) { fullHUDContent }
                        .frame(height: bodyViewportHeight)
                } else {
                    // The window measures this natural content before it installs
                    // the bounded scroll viewport in the displayed view.
                    fullHUDContent
                }
            }
        }
    }

    // MARK: - Compact Pill Bar (Exact 340 x 52 pt)

    private var pillBar: some View {
        HStack(alignment: .center, spacing: 7) {
            ZStack {
                Circle()
                    .fill(sessionColor.opacity(0.12))
                    .frame(width: 24, height: 24)
                    .overlay(
                        Circle()
                            .stroke(sessionColor.opacity(0.24), lineWidth: 1)
                    )
                Circle()
                    .fill(sessionColor)
                    .frame(width: 7.5, height: 7.5)
            }
            .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text("MyCluely")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    Text(pillStatusTag)
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(sessionColor)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(sessionColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(sessionColor.opacity(0.24), lineWidth: 0.75)
                        )
                }

                Text(pillPreviewLine)
                    .font(.system(size: 10, weight: .regular))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            StitchEqualizerBars(
                level: appState.audioLevel,
                isActive: appState.isListening,
                isPaused: appState.isPaused,
                barCount: 5,
                maxHeight: 13
            )

            HStack(spacing: 4) {
                iconButton(
                    systemName: sessionIsTransitioning
                        ? "hourglass"
                        : (appState.isListening && !appState.isPaused ? "pause.fill" : "play.fill"),
                    isSelected: appState.isListening && !appState.isPaused,
                    selectedColor: Theme.tertiaryGreen,
                    help: listenActionTitle
                ) {
                    appState.togglePause()
                }
                .disabled(sessionIsTransitioning)

                iconButton(systemName: "gearshape.fill", isSelected: false, help: "Settings") {
                    appState.requestSettings()
                }

                iconButton(
                    systemName: "arrow.up.left.and.arrow.down.right",
                    isSelected: true,
                    selectedColor: Theme.primaryBlue,
                    help: "Expand to Full HUD"
                ) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        appState.isPillMode = false
                    }
                }

                HUDMinimizeButton()
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 52)
    }

    // MARK: - Full HUD Header Bar (36 pt tall: 22 pt controls + 7 pt vertical padding)

    private var fullHeaderBar: some View {
        HStack(alignment: .center, spacing: 7) {
            Circle()
                .fill(sessionColor)
                .frame(width: 7.5, height: 7.5)

            Text("HUD Assistant")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(Theme.onSurface)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            StitchStatusPill(sessionTitle, color: sessionColor)

            Spacer(minLength: 6)

            HStack(spacing: 5) {
                iconButton(
                    systemName: sessionIsTransitioning
                        ? "hourglass"
                        : (appState.isListening && !appState.isPaused ? "pause.fill" : "play.fill"),
                    isSelected: appState.isListening && !appState.isPaused,
                    selectedColor: Theme.tertiaryGreen,
                    help: listenActionTitle
                ) {
                    appState.togglePause()
                }
                .disabled(sessionIsTransitioning)

                if !appState.history.isEmpty {
                    iconButton(
                        systemName: "clock.arrow.circlepath",
                        isSelected: appState.showHistory,
                        selectedColor: Theme.primaryBlue,
                        help: "Recent Q&A History"
                    ) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            appState.showHistory.toggle()
                        }
                    }
                }

                iconButton(systemName: "gearshape.fill", isSelected: false, help: "Settings") {
                    appState.requestSettings()
                }

                iconButton(
                    systemName: "rectangle.compress.vertical",
                    isSelected: false,
                    help: "Collapse to Pill Mode"
                ) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        appState.isPillMode = true
                    }
                }

                HUDMinimizeButton()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    // MARK: - Full HUD Body

    private var fullHUDContent: some View {
        VStack(spacing: 9) {
            Rectangle()
                .fill(Theme.borderSubtle)
                .frame(height: 1)

            sourceAndEngineRow

            if let message = appState.permissionMessage {
                permissionBanner(message)
            }

            TranscriptLiveView(appState: appState)

            if let active = appState.activeQA {
                QuestionAnswerCard(
                    item: active,
                    onDismiss: {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            appState.dismissActiveQA()
                        }
                    },
                    onRegenerate: {
                        let requiredKey = appState.usesOpenRouterAnswers
                            ? appState.openRouterApiKey
                            : appState.apiKey
                        guard !requiredKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                            appState.requestSettings()
                            return
                        }
                        guard active.status != .generating else { return }
                        if let onGenerateAnswer { onGenerateAnswer(active) }
                        else { AnswerService.shared.generateAnswer(for: active) }
                    },
                    canRegenerate: session.allowsManualAnswerGeneration,
                    onToggleBookmark: {
                        appState.toggleBookmark(for: active.id)
                    }
                )
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.96).combined(with: .opacity),
                    removal: .opacity
                ))
            }

            if appState.showHistory && !appState.history.isEmpty {
                historySection
            }

            shortcutFooterBar
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var sourceAndEngineRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: appState.audioSource.iconName)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Theme.mutedText)
                Text(appState.audioSource.rawValue)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Spacer(minLength: 6)

            HStack(spacing: 5) {
                Image(systemName: (appState.answeringMode == .localSTT || appState.aiProvider == .openRouter) ? "cpu" : appState.aiProvider.iconName)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Theme.primaryLight)
                Text(hudEngineLabel)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(Theme.primaryLight)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 7.5)
            .padding(.vertical, 2.5)
            .background(Theme.primaryBlue.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Theme.primaryBlue.opacity(0.24), lineWidth: 0.75)
            )
        }
        .padding(.horizontal, 2)
    }

    private var shortcutFooterBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                StitchKeycapBadge("⌘⇧P")
                Text(appState.isListening && !appState.isPaused ? "Pause" : "Listen")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(Theme.mutedText)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            HStack(spacing: 4) {
                StitchKeycapBadge("⌘⇧H")
                Text("Toggle HUD")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(Theme.mutedText)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Spacer(minLength: 4)

            if appState.hudExcludeFromScreenShare {
                HStack(spacing: 3.5) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(Theme.tertiaryGreen)
                    Text("Stealth")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundColor(Theme.mutedText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .padding(.top, 1)
        .padding(.horizontal, 2)
    }

    // MARK: - Computed Labels & Colors

    private var hudEngineLabel: String {
        if appState.aiProvider == .openRouter {
            return appState.answeringMode == .localSTT ? "Local + OpenRouter" : "OpenRouter"
        }
        return appState.answeringMode == .localSTT ? "Local + Gemini" : appState.aiProvider.shortName
    }

    private var sessionIsTransitioning: Bool {
        session.phase == .starting || session.phase == .stopping
    }

    private var sessionColor: Color {
        if session.phase == .starting { return Theme.primaryBlue }
        if session.phase == .stopping { return Theme.mutedText }
        return !appState.isListening ? Theme.mutedText : (appState.isPaused ? Theme.warningAmber : Theme.tertiaryGreen)
    }

    private var sessionTitle: String {
        if session.phase == .starting { return "Starting…" }
        if session.phase == .stopping { return "Stopping…" }
        return !appState.isListening ? "Stopped" : (appState.isPaused ? "Paused" : "Live")
    }

    private var pillStatusTag: String {
        if session.phase == .starting { return "INIT" }
        if session.phase == .stopping { return "STOP" }
        if !appState.isListening { return "IDLE" }
        return appState.isPaused ? "PAUSED" : "LIVE"
    }

    private var pillPreviewLine: String {
        if let question = appState.activeQA?.question, !question.isEmpty {
            return "“\(question)”"
        }
        if !appState.liveTranscript.isEmpty {
            return appState.liveTranscript
        }
        if !appState.isListening {
            return "Ready · \(appState.audioSource.rawValue)"
        }
        if appState.isPaused {
            return "Listening paused"
        }
        return "\(appState.audioSource.rawValue) active"
    }

    private var listenActionTitle: String {
        if session.phase == .starting { return "Starting session…" }
        if session.phase == .stopping { return "Stopping session…" }
        return !appState.isListening ? "Listen" : (appState.isPaused ? "Resume hearing" : "Pause hearing")
    }

    private func iconButton(
        systemName: String,
        isSelected: Bool,
        selectedColor: Color = Theme.primaryBlue,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        HUDCircleIconButton(
            systemName: systemName,
            iconSize: 10,
            weight: .semibold,
            isSelected: isSelected,
            selectedColor: selectedColor,
            help: help,
            action: action
        )
    }

    // MARK: - Permission Banner

    private func permissionBanner(_ message: String) -> some View {
        HStack(alignment: .center, spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(Theme.warningAmber)
                .font(.system(size: 11.5))

            Text(message)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(Theme.onSurface)
                .lineLimit(2)
                .textSelection(.enabled)

            Spacer(minLength: 4)

            Button("Settings") {
                PermissionBannerAction.open(for: message, openAppSettings: { appState.requestSettings() })
            }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Theme.primaryBlue, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

            Button(action: {
                withAnimation { appState.permissionMessage = nil }
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .frame(width: 22, height: 22)
                    .background(Theme.surfaceHigh)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Theme.borderSubtle, lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .contentShape(Circle())
            .accessibilityLabel("Dismiss message")
            .help("Dismiss message")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Theme.warningAmber.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Theme.warningAmber.opacity(0.28), lineWidth: 1)
        )
    }

    // MARK: - History Section

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("RECENT QUESTIONS")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Theme.mutedText)
                    .tracking(0.8)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Text("\(appState.history.count)")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(Theme.borderSubtle, lineWidth: 1)
                    )

                Spacer()

                Button("Clear") {
                    withAnimation { appState.clearHistory() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundColor(Theme.mutedText)
            }

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 5) {
                    ForEach(appState.history) { item in
                        let isCopied = copiedHistoryItemID == item.id
                        Button(action: { copyHistoryItem(item) }) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 5) {
                                    Text(item.question)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(Theme.onSurface)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    if item.isBookmarked {
                                        Image(systemName: "bookmark.fill")
                                            .font(.system(size: 9))
                                            .foregroundColor(Theme.warningAmber)
                                    }
                                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundColor(isCopied ? Theme.tertiaryGreen : Theme.mutedText)
                                }
                                Text(item.answer.isEmpty ? "No answer recorded." : item.answer)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(Theme.onSurfaceVariant)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .stitchCard(
                                background: isCopied ? Theme.surfaceHigh : Theme.surfaceLow,
                                cornerRadius: 9,
                                borderColor: isCopied ? Theme.tertiaryGreen.opacity(0.45) : Theme.borderSubtle,
                                lineWidth: 1
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help("Click to copy this answer to clipboard")
                    }
                }
            }
            .frame(maxHeight: 112)
        }
        .padding(.top, 2)
    }

    private func copyHistoryItem(_ item: QAItem) {
        let text = item.answer.isEmpty ? item.question : item.answer
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedHistoryItemID = item.id
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if copiedHistoryItemID == item.id {
                copiedHistoryItemID = nil
            }
        }
    }
}
