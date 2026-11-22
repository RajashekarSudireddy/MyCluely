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

    private var hudWidth: CGFloat {
        appState.isAuthenticated && !appState.needsSessionAPIKey && appState.isPillMode
            ? Theme.pillHUDWidth : Theme.fullHUDWidth
    }

    public var body: some View {
        VStack(spacing: 0) {
            if !appState.isAuthenticated {
                // Application Protection: Login / Sign Up / Google Auth
                AuthView(appState: appState)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.96)),
                        removal: .opacity.combined(with: .scale(scale: 0.96))
                    ))
            } else if appState.needsSessionAPIKey {
                // Mandatory per-user provider API key setup.
                ApiKeyPromptView(appState: appState)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.96)),
                        removal: .opacity.combined(with: .scale(scale: 0.96))
                    ))
            } else {
                // Main Live HUD View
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
                Theme.hudBackground
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
                .stroke(Theme.borderStroke, lineWidth: 1.2)
        )
        .shadow(color: Color.black.opacity(0.32), radius: 16, x: 0, y: 8)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: appState.isPillMode)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: appState.activeQA)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: appState.isAuthenticated)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: appState.needsSessionAPIKey)
    }
    
    // MARK: - Main HUD Content
    private var mainHUDContent: some View {
        VStack(spacing: 0) {
            headerBar
                .padding(.vertical, appState.isPillMode ? 8 : 0)
            if !appState.isPillMode {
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

    private var fullHUDContent: some View {
        VStack(spacing: 8) {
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
                        guard !appState.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                            appState.requestSettings()
                            return
                        }
                        guard active.status != .generating else { return }
                        if let onGenerateAnswer { onGenerateAnswer(active) }
                        else { AnswerService.shared.generateAnswer(for: active) }
                    },
                    canRegenerate: (!appState.isListening || appState.answeringMode == .localSTT)
                        && session.phase != .starting
                        && session.phase != .stopping
                )
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.95).combined(with: .opacity),
                    removal: .opacity
                ))
            }
            if appState.showHistory && !appState.history.isEmpty {
                historySection
            }
        }
        .padding([.horizontal, .bottom], 10)
        .padding(.top, 2)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Header Bar
    private var headerBar: some View {
        HStack(alignment: .center, spacing: 7) {
            Circle()
                .fill(sessionColor)
                .frame(width: 8, height: 8)
                .shadow(color: sessionColor.opacity(appState.isListening ? 0.7 : 0), radius: 4)

            Text("MyCluely")
                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Text(sessionTitle)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(sessionColor)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: 6)
            iconButton(
                systemName: sessionIsTransitioning
                    ? "hourglass"
                    : (appState.isListening && !appState.isPaused ? "pause.fill" : "play.fill"),
                isSelected: appState.isListening && !appState.isPaused,
                help: listenActionTitle
            ) {
                appState.togglePause()
            }
            .disabled(sessionIsTransitioning)

            if !appState.isPillMode && !appState.history.isEmpty {
                iconButton(systemName: "clock.arrow.circlepath", isSelected: appState.showHistory, help: "Recent Q&A History") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        appState.showHistory.toggle()
                    }
                }
            }

            iconButton(systemName: "gearshape.fill", isSelected: false, help: "Settings") {
                appState.requestSettings()
            }
            iconButton(
                systemName: appState.isPillMode ? "arrow.up.left.and.arrow.down.right" : "rectangle.compress.vertical",
                isSelected: appState.isPillMode,
                help: appState.isPillMode ? "Expand to Full HUD" : "Collapse to Pill Mode"
            ) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    appState.isPillMode.toggle()
                }
            }
            HUDMinimizeButton()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private var sourceAndEngineRow: some View {
        HStack(spacing: 8) {
            Label(appState.audioSource.rawValue, systemImage: appState.audioSource.iconName)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer()
            Label(
                hudEngineLabel,
                systemImage: (appState.answeringMode == .localSTT || appState.aiProvider == .openRouter) ? "cpu" : appState.aiProvider.iconName
            )
            .foregroundStyle(Theme.accentColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
        .font(.system(size: 9.5, weight: .medium))
        .lineLimit(1)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 2)
    }

    private var hudEngineLabel: String {
        if appState.aiProvider == .openRouter {
            return appState.answeringMode == .localSTT ? "Local speech + OpenRouter" : "OpenRouter"
        }
        return appState.answeringMode == .localSTT ? "Local speech + Gemini" : appState.aiProvider.shortName
    }

    private var sessionIsTransitioning: Bool {
        session.phase == .starting || session.phase == .stopping
    }

    private var sessionColor: Color {
        if session.phase == .starting { return Theme.accentColor }
        if session.phase == .stopping { return Theme.stoppedColor }
        return !appState.isListening ? Theme.stoppedColor : (appState.isPaused ? Theme.pausedColor : Theme.listeningColor)
    }

    private var sessionTitle: String {
        if session.phase == .starting { return "Starting…" }
        if session.phase == .stopping { return "Stopping…" }
        return !appState.isListening ? "Stopped" : (appState.isPaused ? "Paused" : "Listening")
    }

    private var listenActionTitle: String {
        if session.phase == .starting { return "Starting session…" }
        if session.phase == .stopping { return "Stopping session…" }
        return !appState.isListening ? "Listen" : (appState.isPaused ? "Resume hearing" : "Pause hearing")
    }

    private func iconButton(systemName: String, isSelected: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10.5))
                .foregroundColor(isSelected ? Theme.accentColor : .secondary)
                .frame(width: 22, height: 22)
                .background(isSelected ? Theme.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                .clipShape(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .accessibilityLabel(help)
        .help(help)
    }
    
    // MARK: - Permission Banner
    private func permissionBanner(_ message: String) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
                .font(.system(size: 11))
            
            Text(message)
                .font(.system(size: 10.5))
                .foregroundColor(.primary)
                .lineLimit(2)
                .textSelection(.enabled)
            
            Spacer()
            
            Button("Open Settings") {
                PermissionBannerAction.open(for: message, openAppSettings: { appState.requestSettings() })
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
            
            Button(action: {
                withAnimation { appState.permissionMessage = nil }
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .contentShape(Circle())
            .accessibilityLabel("Dismiss message")
            .help("Dismiss message")
        }
        .padding(7)
        .background(Color.orange.opacity(0.14))
        .cornerRadius(Theme.buttonCornerRadius)
    }
    
    // MARK: - History Section
    private var historySection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("RECENT QUESTIONS")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(.secondary)
                    .tracking(0.5)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer()
                Button("Clear") {
                    withAnimation { appState.clearHistory() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 9.5))
                .foregroundColor(.secondary)
            }
            
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 5) {
                    ForEach(appState.history) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Q: \(item.question)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                                .textSelection(.enabled)
                            Text("A: \(item.answer)")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                                .textSelection(.enabled)
                        }
                        .padding(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.cardBackground)
                        .cornerRadius(6)
                    }
                }
            }
            .frame(maxHeight: 110)
        }
        .padding(.top, 2)
    }
}
