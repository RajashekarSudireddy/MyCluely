import AppKit
import CryptoKit
import SwiftUI

@MainActor
public struct MainWindowView: View {
    public enum Destination: String, CaseIterable, Identifiable, Hashable {
        case liveSession = "Live Session"
        case recentAnswers = "Recent Answers"
        case floatingHUD = "Floating HUD View"
        case settings = "Settings"

        public var id: String { rawValue }

        var symbol: String {
            switch self {
            case .liveSession: return "waveform"
            case .recentAnswers: return "clock.arrow.circlepath"
            case .floatingHUD: return "rectangle.stack"
            case .settings: return "gearshape"
            }
        }
    }

    @ObservedObject private var appState: AppState
    @ObservedObject private var session: ListeningSessionController
    private let onShowHUD: () -> Void
    private let onOpenSettings: () -> Void
    private let onGenerateAnswer: ((QAItem) -> Void)?

    @State private var destination: Destination
    @State private var hoveredDestination: Destination?
    @State private var copiedItemID: UUID?
    @State private var copiedAnswerFingerprint: Data?
    @State private var dismissedSessionError: String?
    @State private var manualQuestionDraft: String = ""

    public init(
        appState: AppState,
        session: ListeningSessionController,
        onShowHUD: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onGenerateAnswer: ((QAItem) -> Void)? = nil,
        initialDestination: Destination? = nil
    ) {
        self.appState = appState
        self.session = session
        self.onShowHUD = onShowHUD
        self.onOpenSettings = onOpenSettings
        self.onGenerateAnswer = onGenerateAnswer
        self._destination = State(initialValue: initialDestination ?? .liveSession)
    }

    public var body: some View {
        Group {
            if appState.isAuthenticated {
                HStack(spacing: 0) {
                    sidebar
                        .frame(width: 210)
                        .background(Theme.surfaceLow)

                    Rectangle()
                        .fill(Theme.borderSubtle)
                        .frame(width: 1)

                    VStack(spacing: 0) {
                        topHeaderBar
                        Rectangle()
                            .fill(Theme.borderSubtle)
                            .frame(height: 1)

                        workspaceContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .background(Theme.surface)
                }
            } else {
                signedOutStage
            }
        }
        .background(Theme.surface)
        .preferredColorScheme(.dark)
        .onChange(of: appState.isAuthenticated) { _, authenticated in
            if !authenticated {
                destination = .liveSession
                copiedItemID = nil
                copiedAnswerFingerprint = nil
                dismissedSessionError = nil
                manualQuestionDraft = ""
            }
        }
        .onChange(of: appState.authManager.sessionID) { _, _ in
            destination = .liveSession
            copiedItemID = nil
            copiedAnswerFingerprint = nil
            dismissedSessionError = nil
            manualQuestionDraft = ""
        }
        .onChange(of: appState.activeQA?.id) { _, activeID in
            if activeID == nil || activeID != copiedItemID {
                copiedItemID = nil
                copiedAnswerFingerprint = nil
            }
        }
        .onChange(of: appState.history.isEmpty) { _, isEmpty in
            if isEmpty && appState.activeQA == nil {
                copiedItemID = nil
                copiedAnswerFingerprint = nil
            }
        }
        .onChange(of: session.lastError) { _, _ in
            dismissedSessionError = nil
        }
    }

    private var signedOutStage: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.primaryBlue.opacity(0.16))
                            .frame(width: 48, height: 48)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Theme.primaryBlue.opacity(0.38), lineWidth: 1)
                            )
                        Image(systemName: "ear.and.waveform")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundColor(Theme.primaryLight)
                    }

                    Text("MyCluely for macOS")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(Theme.onSurface)

                    Text("Real-time 16 kHz speech transcription and AI answers with your own API keys.")
                        .font(.system(size: 12.5))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }

                AuthView(appState: appState, showsHUDControls: false)

                HStack(spacing: 14) {
                    signedOutPill(icon: "waveform", text: "16 kHz Mic + System Audio")
                    signedOutPill(icon: "eye.slash", text: "Stealth Floating HUD")
                    signedOutPill(icon: "memorychip", text: "RAM-Only History")
                }
            }
            .padding(.vertical, 36)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.surface)
    }

    private func signedOutPill(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(Theme.primaryLight)
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(Theme.mutedText)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .stitchCard(background: Theme.surfaceLow, cornerRadius: 7, borderColor: Theme.borderSubtle)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("WORKSPACE")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.0)
                    .foregroundColor(Theme.mutedText)
                    .padding(.horizontal, 10)
                    .padding(.top, 16)
                    .padding(.bottom, 2)

                VStack(spacing: 4) {
                    ForEach(Destination.allCases) { page in
                        sidebarNavButton(for: page)
                    }
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 12)

            VStack(spacing: 10) {
                StitchAudioRMSMeter(
                    level: appState.audioLevel,
                    isListening: appState.isListening,
                    isPaused: appState.isPaused
                )

                sidebarUserStrip
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
        }
    }

    private func sidebarNavButton(for page: Destination) -> some View {
        let isSelected = appState.isAuthenticated && destination == page
        let isHovered = hoveredDestination == page && !isSelected

        return Button(action: {
            guard appState.isAuthenticated else { return }
            destination = page
        }) {
            HStack(spacing: 9) {
                Image(systemName: page.symbol)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .frame(width: 18)

                Text(page.rawValue)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)

                Spacer(minLength: 4)

                if page == .recentAnswers && retainedAnswerCount > 0 {
                    Text("\(retainedAnswerCount)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(isSelected ? .white : Theme.onSurfaceVariant)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(
                            isSelected ? Color.white.opacity(0.22) : Theme.surfaceHighest,
                            in: Capsule()
                        )
                }
            }
            .foregroundColor(
                isSelected
                    ? .white
                    : (appState.isAuthenticated ? (isHovered ? Theme.onSurface : Theme.onSurfaceVariant) : Theme.mutedText.opacity(0.6))
            )
            .padding(.horizontal, 10)
            .padding(.vertical, 8.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected
                    ? Theme.primaryBlue
                    : (isHovered ? Theme.surfaceHigh : Color.clear),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!appState.isAuthenticated)
        .onHover { hovering in
            hoveredDestination = hovering ? page : (hoveredDestination == page ? nil : hoveredDestination)
        }
        .accessibilityLabel(page.rawValue)
    }

    private var sidebarUserStrip: some View {
        Button(action: { destination = .settings }) {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(appState.isAuthenticated ? Theme.primaryBlue.opacity(0.22) : Theme.surfaceHigh)
                        .frame(width: 28, height: 28)
                    Text(String((appState.currentUser?.displayName ?? "U").prefix(1)).uppercased())
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(appState.isAuthenticated ? Theme.primaryLight : Theme.mutedText)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(appState.currentUser?.displayName ?? "Sign in to continue")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                        .lineLimit(1)

                    Text(userIdentitySubtitle)
                        .font(.system(size: 10))
                        .foregroundColor(Theme.mutedText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Theme.mutedText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .stitchCard(background: Theme.surfaceContainer.opacity(0.75), cornerRadius: 9, borderColor: Theme.borderSubtle)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Open account and provider settings.")
    }

    private var userIdentitySubtitle: String {
        guard let user = appState.currentUser else {
            return "Workspace locked"
        }
        return user.authProvider == .google ? "Google Account" : "Email Account"
    }

    // MARK: - Top Header Bar

    private var topHeaderBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                brandHeaderLeft
                Spacer(minLength: 8)
                headerRightControls(compact: false)
            }
            HStack(spacing: 8) {
                brandHeaderLeft
                Spacer(minLength: 4)
                headerRightControls(compact: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.surfaceLow.opacity(0.92))
    }

    private var brandHeaderLeft: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.primaryBlue.opacity(0.18))
                    .frame(width: 30, height: 30)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Theme.primaryBlue.opacity(0.4), lineWidth: 1)
                    )
                Image(systemName: "ear.and.waveform")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Theme.primaryLight)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("MyCluely")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    Text("v\(appVersionString)")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundColor(Theme.mutedText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(sessionColor)
                        .frame(width: 6, height: 6)
                    Text("\(headerStatusPrefix) · \(appState.audioSource.rawValue)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    if let startedAt = appState.sessionStartedAt, appState.isListening {
                        TimelineView(.periodic(from: .now, by: 1.0)) { context in
                            Text("· \(Self.formatElapsed(from: startedAt, to: context.date))")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundColor(Theme.mutedText)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }
            }
        }
    }

    private func headerRightControls(compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 8) {
            // Start / Pause / Resume primary action pill
            Button(action: performSessionAction) {
                HStack(spacing: 6) {
                    if sessionIsBusy {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: sessionActionSymbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(sessionActionAccent)
                    }
                    Text(compact ? sessionActionCompactTitle : sessionActionTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    StitchKeycapBadge("⌘⇧P")
                }
                .padding(.horizontal, compact ? 9 : 11)
                .padding(.vertical, 6)
                .stitchCard(
                    background: Theme.surfaceContainer,
                    cornerRadius: 8,
                    borderColor: sessionActionAccent.opacity(0.42)
                )
            }
            .buttonStyle(.plain)
            .disabled(!appState.isAuthenticated || appState.needsSessionAPIKey || sessionIsBusy)
            .opacity((!appState.isAuthenticated || appState.needsSessionAPIKey || sessionIsBusy) ? 0.5 : 1)
            .accessibilityLabel("\(sessionActionTitle) listening session")
            .help(session.phase == .listening ? "Pause new audio (⌘⇧P)." : "Start or resume your listening session (⌘⇧P).")

            // Stop button when session is active
            if session.phase != .stopped {
                Button(action: { session.stop() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10))
                            .foregroundColor(Theme.errorCoral)
                        if !compact {
                            Text("Stop")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(Theme.errorCoral)
                        }
                    }
                    .padding(.horizontal, compact ? 8 : 10)
                    .padding(.vertical, 6)
                    .stitchCard(
                        background: Theme.surfaceContainer,
                        cornerRadius: 8,
                        borderColor: Theme.errorCoral.opacity(0.35)
                    )
                }
                .buttonStyle(.plain)
                .disabled(session.phase == .stopping)
                .accessibilityLabel("Stop listening session")
                .help("Stop audio capture and disconnect the active provider.")
            }

            // HUD Toggle Button
            Button(action: onShowHUD) {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.on.rectangle")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Theme.primaryLight)
                    Text("HUD")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    StitchKeycapBadge("⌘⇧H")
                }
                .padding(.horizontal, compact ? 8 : 10)
                .padding(.vertical, 6)
                .stitchCard(background: Theme.surfaceContainer, cornerRadius: 8, borderColor: Theme.borderSubtle)
            }
            .buttonStyle(.plain)
            .disabled(!appState.isAuthenticated)
            .help("Show or hide the Floating HUD (⌘⇧H).")

            // Standalone Settings Window button (⌘,)
            Button(action: onOpenSettings) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .frame(width: 30, height: 30)
                    .background(Theme.surfaceContainer, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Theme.borderSubtle, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .disabled(!appState.isAuthenticated)
            .accessibilityLabel("Open Quick Settings Window")
            .help("Open compact Settings window (⌘,).")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: - Workspace Router

    @ViewBuilder
    private var workspaceContent: some View {
        if !appState.isAuthenticated {
            formContainer {
                AuthView(appState: appState, showsHUDControls: false)
            }
        } else {
            switch destination {
            case .recentAnswers:
                RecentAnswersView(
                    appState: appState,
                    canRegenerate: canGenerateManualAnswer,
                    regenerateHelp: manualAnswerHelpText,
                    onRegenerate: { item in
                        generateAnswer(for: item)
                    }
                )
            case .floatingHUD:
                FloatingHUDShowcaseView(
                    appState: appState,
                    session: session,
                    onToggleHUD: onShowHUD
                )
            case .settings:
                PreferencesVaultView(appState: appState)
            case .liveSession:
                if appState.needsSessionAPIKey {
                    formContainer {
                        ApiKeyPromptView(appState: appState, showsHUDControls: false)
                    }
                } else {
                    liveSessionView
                }
            }
        }
    }

    // MARK: - Live Session Page

    private var liveSessionView: some View {
        GeometryReader { proxy in
            // Right workspace width >= 650 pt corresponds to total window width >= 860 pt (210 pt sidebar)
            let isTwoColumn = proxy.size.width >= 650

            if isTwoColumn {
                VStack(alignment: .leading, spacing: 12) {
                    liveControlToolbar

                    if let message = activeBannerMessage {
                        errorBanner(message)
                    }

                    HStack(alignment: .top, spacing: 12) {
                        speechIngestionFeedCard(expandHeight: true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        instantAIResponseCard(expandHeight: true)
                            .frame(width: max(330, proxy.size.width * 0.48))
                            .frame(maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    quickAskComposerBar

                    microStatusFooter
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Theme.surface)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        liveControlToolbar

                        if let message = activeBannerMessage {
                            errorBanner(message)
                        }

                        speechIngestionFeedCard(expandHeight: false)
                        instantAIResponseCard(expandHeight: false)
                        quickAskComposerBar
                        microStatusFooter
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Theme.surface)
            }
        }
    }

    private var quickAskComposerBar: some View {
        let trimmed = manualQuestionDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let isBusy = session.phase == .starting || session.phase == .stopping
        let canSend = !trimmed.isEmpty && !isBusy && !appState.needsSessionAPIKey
        let modeHint: String = {
            if session.phase == .listening || session.phase == .paused {
                if appState.answeringMode == .liveStreaming && appState.aiProvider != .openRouter {
                    return "Ask a follow-up directly in \(appState.aiProvider.shortName) Live…"
                }
            }
            return "Ask a question or follow-up (uses recent transcript context)…"
        }()

        return HStack(spacing: 8) {
            Image(systemName: "text.bubble")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Theme.primaryLight)

            TextField(modeHint, text: $manualQuestionDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(Theme.onSurface)
                .onSubmit(submitManualPrompt)
                .disabled(isBusy)
                .accessibilityLabel("Quick ask prompt")

            if !manualQuestionDraft.isEmpty {
                Button(action: { manualQuestionDraft = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.mutedText)
                }
                .buttonStyle(.plain)
                .help("Clear prompt")
            }

            Button(action: submitManualPrompt) {
                HStack(spacing: 4) {
                    Text("Ask")
                        .font(.system(size: 11, weight: .semibold))
                    Image(systemName: "arrow.up")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundColor(canSend ? .white : Theme.mutedText)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    canSend ? Theme.primaryBlue : Theme.surfaceHigh,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .help("Send typed question to the active AI provider.")
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7.5)
        .stitchCard(
            background: Theme.surfaceLow,
            cornerRadius: 10,
            borderColor: trimmed.isEmpty ? Theme.borderSubtle : Theme.primaryBlue.opacity(0.5)
        )
    }

    private func submitManualPrompt() {
        let trimmed = manualQuestionDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, session.phase != .starting, session.phase != .stopping else { return }
        manualQuestionDraft = ""
        appState.submitManualQuestion(trimmed)
    }

    private var liveControlToolbar: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Row 1: Audio Source selector + Live Status & Equalizer
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    audioSourceSelector
                    Spacer(minLength: 8)
                    liveEqualizerIndicator
                }
                VStack(alignment: .leading, spacing: 7) {
                    audioSourceSelector
                    liveEqualizerIndicator
                }
            }

            Rectangle()
                .fill(Theme.borderSubtle)
                .frame(height: 1)

            // Row 2: Engine Mode selector + Auto-Answer toggle + Clear Transcript
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    engineModeSelector
                    Spacer(minLength: 8)
                    toolbarQuickToggles
                }
                VStack(alignment: .leading, spacing: 7) {
                    engineModeSelector
                    toolbarQuickToggles
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .stitchCard(background: Theme.surfaceLow, cornerRadius: 10, borderColor: Theme.borderSubtle)
    }

    private var audioSourceSelector: some View {
        HStack(spacing: 6) {
            Text("SOURCE")
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .tracking(0.8)
                .foregroundColor(Theme.mutedText)
                .fixedSize()

            HStack(spacing: 4) {
                ForEach([AudioSourceType.microphone, .systemAudio, .both]) { source in
                    let isSelected = appState.audioSource == source
                    Button(action: { appState.audioSource = source }) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(isSelected ? Theme.primaryBlue : Theme.mutedText.opacity(0.4))
                                .frame(width: 5, height: 5)
                            Text(source.rawValue)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundColor(isSelected ? Theme.onSurface : Theme.onSurfaceVariant)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4.5)
                        .background(
                            isSelected ? Theme.surfaceContainer : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(isSelected ? Theme.borderMedium : Color.clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var liveEqualizerIndicator: some View {
        HStack(spacing: 9) {
            HStack(spacing: 5.5) {
                Circle()
                    .fill(sessionColor)
                    .frame(width: 6.5, height: 6.5)
                Text(liveAudioStatusLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            StitchEqualizerBars(
                level: appState.audioLevel,
                isActive: appState.isListening,
                isPaused: appState.isPaused,
                barCount: 8,
                maxHeight: 13
            )
        }
    }

    @ViewBuilder
    private var engineModeSelector: some View {
        if appState.aiProvider == .openRouter {
            HStack(spacing: 8) {
                StitchStatusPill(
                    "OpenRouter · \(appState.openRouterModelName)",
                    color: Theme.primaryLight,
                    systemImage: "point.3.connected.trianglepath.dotted"
                )
                Text("Local STT + Fast REST")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(Theme.mutedText)
                    .lineLimit(1)
            }
        } else {
            HStack(spacing: 4) {
                Text("ENGINE")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundColor(Theme.mutedText)
                    .fixedSize()
                    .padding(.trailing, 2)

                engineModePill(
                    mode: .liveStreaming,
                    title: "Cloud Live · \(appState.aiProvider.shortName)",
                    icon: "bolt.fill",
                    accent: Theme.primaryLight
                )
                engineModePill(
                    mode: .localSTT,
                    title: "Local STT + Fast REST",
                    icon: "cpu",
                    accent: Theme.primaryLight
                )
            }
        }
    }

    private func engineModePill(
        mode: AnsweringMode,
        title: String,
        icon: String,
        accent: Color
    ) -> some View {
        let isSelected = appState.answeringMode == mode
        return Button(action: { appState.answeringMode = mode }) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundColor(isSelected ? accent : Theme.onSurfaceVariant)
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(
                isSelected ? Theme.primaryBlue.opacity(0.16) : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(isSelected ? Theme.primaryBlue.opacity(0.4) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var toolbarQuickToggles: some View {
        let isCloudLive = appState.answeringMode == .liveStreaming && appState.aiProvider != .openRouter
        return HStack(spacing: 8) {
            if isCloudLive {
                StitchStatusPill("Auto-Stream", color: Theme.tertiaryGreen, systemImage: "bolt.fill")
                    .help("Cloud Live automatically detects questions and streams answers in real time.")
            } else {
                HStack(spacing: 6) {
                    Text("Auto-Answer")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .fixedSize()
                    Toggle("", isOn: $appState.autoAnswer)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .tint(Theme.primaryBlue)
                }
                .help("Automatically fetch an answer when a spoken question is detected.")
            }

            if !appState.liveTranscript.isEmpty {
                Button(action: { appState.clearLiveTranscript() }) {
                    Image(systemName: "eraser")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .frame(width: 26, height: 24)
                        .stitchCard(background: Theme.surfaceContainer, cornerRadius: 6, borderColor: Theme.borderSubtle)
                }
                .buttonStyle(.plain)
                .help("Clear rolling transcript buffer.")
            }
        }
    }

    // MARK: - Left Card: Speech Ingestion Feed

    private func speechIngestionFeedCard(expandHeight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Card Header
            HStack(spacing: 7) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(Theme.primaryLight)

                Text("Speech Ingestion Feed")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(Theme.onSurface)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)

                Spacer(minLength: 4)

                HStack(spacing: 5) {
                    Circle()
                        .fill(sessionColor)
                        .frame(width: 6, height: 6)
                    Text(ingestionHeaderStatus)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Theme.surfaceContainer)

            Rectangle()
                .fill(Theme.borderSubtle)
                .frame(height: 1)

            // Body
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if appState.liveTranscript.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Text(appState.audioSource.rawValue.uppercased())
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundColor(Theme.primaryLight)
                                Text("·")
                                    .foregroundColor(Theme.mutedText)
                                Text(sessionStatusTitle)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(Theme.mutedText)
                            }
                            Text(transcriptPlaceholder)
                                .font(.system(size: 12.5))
                                .foregroundColor(Theme.mutedText)
                                .fixedSize(horizontal: false, vertical: true)

                            if session.phase == .stopped {
                                HStack(spacing: 8) {
                                    readinessBadge(icon: "key.fill", text: "\(appState.requiredAPIKeyProvider.shortName) Key Ready", ok: !appState.needsSessionAPIKey)
                                    readinessBadge(icon: appState.audioSource.iconName, text: appState.audioSource.rawValue, ok: true)
                                }
                                .padding(.top, 2)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.surfaceContainer.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(appState.audioSource.rawValue.uppercased())
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundColor(Theme.tertiaryGreen)
                                Text("·")
                                    .foregroundColor(Theme.mutedText)
                                Text("Rolling Transcript")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(Theme.mutedText)

                                Spacer()

                                if session.phase == .listening {
                                    Text("LIVE")
                                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                        .foregroundColor(Theme.tertiaryGreen)
                                }
                            }

                            Text(appState.liveTranscript)
                                .font(.system(size: 13))
                                .foregroundColor(Theme.onSurface)
                                .lineSpacing(4)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.surfaceContainer.opacity(0.82), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    if let qa = appState.activeQA {
                        detectedQuestionHighlightCard(qa)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: expandHeight ? 180 : 120, maxHeight: expandHeight ? .infinity : 210)
            .padding(12)
            .background(Theme.surfaceLow)
            .accessibilityLabel("Live transcript")
        }
        .stitchCard(background: Theme.surfaceLow, cornerRadius: 14, borderColor: Theme.borderSubtle)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func readinessBadge(icon: String, text: String, ok: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundColor(ok ? Theme.tertiaryGreen : Theme.warningAmber)
            Text(text)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Theme.onSurfaceVariant)
                .lineLimit(1)
        }
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3.5)
        .background(Theme.surfaceLowest, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Theme.borderSubtle, lineWidth: 0.75)
        )
    }

    private func detectedQuestionHighlightCard(_ qa: QAItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.turn.down.right")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(Theme.primaryLight)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(qa.sourceLabel == "Manual Ask" ? "MANUAL PROMPT" : "ACTIVE PROMPT")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Theme.primaryLight)
                    Text("·")
                        .foregroundColor(Theme.mutedText)
                    Text(qa.timestamp, format: .dateTime.hour().minute().second())
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(Theme.mutedText)
                }

                Text(qa.question)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            StitchStatusPill(qaStatusLabel(for: qa.status), color: qaStatusColor(for: qa.status))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .stitchCard(
            background: Theme.surfaceContainer.opacity(0.9),
            cornerRadius: 9,
            borderColor: Theme.primaryBlue.opacity(0.32)
        )
    }

    // MARK: - Right Card: Instant AI Response

    private func instantAIResponseCard(expandHeight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(Theme.primaryLight)
                        Text("INSTANT AI RESPONSE")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(0.8)
                            .foregroundColor(Theme.onSurface)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 5) {
                        Circle()
                            .fill(sessionColor)
                            .frame(width: 5.5, height: 5.5)
                        Text(appState.activeQA?.providerLabel ?? activeModelIdentifier)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(Theme.primaryLight)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let item = appState.activeQA {
                            Text("·")
                                .foregroundColor(Theme.mutedText)
                            Text(item.timestamp, format: .dateTime.hour().minute())
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(Theme.mutedText)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }

                if let item = appState.activeQA {
                    Text(item.question)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Theme.surfaceContainer)

            Rectangle()
                .fill(Theme.borderSubtle)
                .frame(height: 1)

            // Body
            if let item = appState.activeQA {
                ScrollView {
                    answerContent(item)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: expandHeight ? 160 : 120, maxHeight: expandHeight ? .infinity : 230)
                .padding(14)
                .background(Theme.surfaceLow)

                Rectangle()
                    .fill(Theme.borderSubtle)
                    .frame(height: 1)

                // Action Row
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 5) {
                        responseActionButtons(item)
                        Spacer(minLength: 2)
                        dismissActiveButton
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        responseActionButtons(item)
                        dismissActiveButton
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(Theme.surfaceContainer)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundColor(Theme.primaryLight)
                        .frame(width: 48, height: 48)
                        .background(Theme.surfaceContainer, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Theme.borderSubtle, lineWidth: 1)
                        )

                    Text("Your next answer will appear here")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundColor(Theme.onSurface)

                    Text("Start a session to capture live questions, or type a question in the Quick Ask bar below.")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 300)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity, minHeight: expandHeight ? 220 : 170, maxHeight: expandHeight ? .infinity : nil)
                .background(Theme.surfaceLow)
            }
        }
        .stitchCard(background: Theme.surfaceLow, cornerRadius: 14, borderColor: Theme.borderSubtle)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func answerContent(_ item: QAItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !item.answer.isEmpty {
                MarkdownAnswerView(text: item.answer, fontSize: 13.5, lineSpacing: 4)
                    .foregroundColor(Theme.onSurface)
            }
            switch item.status {
            case .detecting:
                Text("Question detected. Select Regenerate when you are ready.")
                    .font(.system(size: 12.5))
                    .foregroundColor(Theme.mutedText)
            case .generating:
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Generating answer…")
                        .font(.system(size: 12.5))
                        .foregroundColor(Theme.onSurfaceVariant)
                }
            case .completed:
                if item.answer.isEmpty {
                    Text("No answer was received. Select Regenerate to try again.")
                        .font(.system(size: 12.5))
                        .foregroundColor(Theme.mutedText)
                }
            case .error(let message):
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(Theme.errorCoral)
                        .font(.system(size: 12.5))
                    Text(message)
                        .font(.system(size: 12.5))
                        .foregroundColor(Theme.errorCoral)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .stitchCard(background: Theme.errorCoral.opacity(0.09), cornerRadius: 9, borderColor: Theme.errorCoral.opacity(0.3))
            }
        }
    }

    private static func answerFingerprint(for answer: String) -> Data {
        Data(SHA256.hash(data: Data(answer.utf8)))
    }

    private func responseActionButtons(_ item: QAItem) -> some View {
        let isCopied = copiedItemID == item.id && copiedAnswerFingerprint == Self.answerFingerprint(for: item.answer)
        let supportsSpokenPlayback = appState.answeringMode == .liveStreaming && appState.aiProvider != .openRouter

        return HStack(spacing: 5) {
            Button(action: {
                appState.copySensitiveTextToClipboard(item.answer)
                copiedItemID = item.id
                copiedAnswerFingerprint = Self.answerFingerprint(for: item.answer)
            }) {
                HStack(spacing: 4) {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5))
                        .foregroundColor(isCopied ? Theme.tertiaryGreen : Theme.onSurfaceVariant)
                    Text(isCopied ? "Copied" : "Copy")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Theme.onSurface)
                    StitchKeycapBadge("⌘⇧C")
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4.5)
                .stitchCard(background: Theme.surfaceHigh, cornerRadius: 7, borderColor: Theme.borderSubtle)
            }
            .buttonStyle(.plain)
            .disabled(item.answer.isEmpty)
            .opacity(item.answer.isEmpty ? 0.45 : 1)
            .help("Copy this answer to the clipboard (⌘⇧C).")

            Button(action: { appState.toggleBookmark(for: item.id) }) {
                Image(systemName: item.isBookmarked ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(item.isBookmarked ? Theme.warningAmber : Theme.onSurfaceVariant)
                    .frame(width: 26, height: 24)
                    .stitchCard(
                        background: item.isBookmarked ? Theme.warningAmber.opacity(0.14) : Theme.surfaceHigh,
                        cornerRadius: 7,
                        borderColor: item.isBookmarked ? Theme.warningAmber.opacity(0.4) : Theme.borderSubtle
                    )
            }
            .buttonStyle(.plain)
            .help(item.isBookmarked ? "Remove bookmark." : "Bookmark this answer.")

            Button(action: { generateAnswer(for: item) }) {
                HStack(spacing: 3.5) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .medium))
                    Text(item.answer.isEmpty ? "Generate" : "Regenerate")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundColor(Theme.onSurface)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .stitchCard(background: Theme.surfaceHigh, cornerRadius: 7, borderColor: Theme.borderSubtle)
            }
            .buttonStyle(.plain)
            .disabled(!canGenerateManualAnswer || item.status == .generating)
            .opacity((!canGenerateManualAnswer || item.status == .generating) ? 0.45 : 1)
            .help(manualAnswerHelpText)

            Button(action: { appState.speakAnswersAloud.toggle() }) {
                HStack(spacing: 3.5) {
                    Image(systemName: appState.speakAnswersAloud && supportsSpokenPlayback ? "speaker.wave.2.fill" : "speaker.slash")
                        .font(.system(size: 10.5, weight: .medium))
                    Text("Speak")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundColor(appState.speakAnswersAloud && supportsSpokenPlayback ? .white : Theme.onSurfaceVariant)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(
                    appState.speakAnswersAloud && supportsSpokenPlayback ? Theme.primaryBlue : Theme.surfaceHigh,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(appState.speakAnswersAloud && supportsSpokenPlayback ? Theme.primaryBlue : Theme.borderSubtle, lineWidth: 0.8)
                )
            }
            .buttonStyle(.plain)
            .disabled(!supportsSpokenPlayback)
            .opacity(supportsSpokenPlayback ? 1 : 0.45)
            .help(supportsSpokenPlayback ? "Toggle spoken voice responses." : "Spoken audio playback is available in Cloud Live mode.")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var dismissActiveButton: some View {
        Button(action: { appState.dismissActiveQA() }) {
            HStack(spacing: 3.5) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                Text("Dismiss")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundColor(Theme.onSurfaceVariant)
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .stitchCard(background: Theme.surfaceHigh, cornerRadius: 7, borderColor: Theme.borderSubtle)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Move this question and answer to Recent Answers.")
    }

    // MARK: - Micro-Status Footer

    private var microStatusFooter: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                footerLeftTelemetry
                Spacer(minLength: 8)
                footerRightShortcuts
            }
            VStack(alignment: .leading, spacing: 6) {
                footerLeftTelemetry
                footerRightShortcuts
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .stitchCard(background: Theme.surfaceLowest, cornerRadius: 9, borderColor: Theme.borderSubtle)
    }

    private var footerLeftTelemetry: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(sessionColor)
                .frame(width: 6, height: 6)
            Text("16,000 Hz Mono Float32 · In-RAM Only (Zero Keychain)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(Theme.onSurfaceVariant)
                .lineLimit(1)
        }
    }

    private var footerRightShortcuts: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                StitchKeycapBadge("⌘⇧P")
                Text("Start/Pause")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(Theme.mutedText)
            }
            HStack(spacing: 5) {
                StitchKeycapBadge("⌘⇧H")
                Text("HUD Overlay")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(Theme.mutedText)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: - Error Banner & Form Container

    private var activeBannerMessage: String? {
        if let permissionMessage = appState.permissionMessage {
            return permissionMessage
        }
        if let lastError = session.lastError, lastError != dismissedSessionError {
            return lastError
        }
        return nil
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundColor(Theme.warningAmber)

            Text(message)
                .font(.system(size: 12))
                .foregroundColor(Theme.onSurface)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            Button(action: {
                PermissionBannerAction.open(for: message, openAppSettings: onOpenSettings)
            }) {
                Text("Open Settings")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Theme.onSurface)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .stitchCard(background: Theme.surfaceHigh, cornerRadius: 7, borderColor: Theme.borderMedium)
            }
            .buttonStyle(.plain)

            Button(action: {
                withAnimation {
                    appState.permissionMessage = nil
                    dismissedSessionError = session.lastError
                }
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(Theme.mutedText)
                    .frame(width: 22, height: 22)
                    .background(Theme.surfaceHigh)
                    .clipShape(Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .contentShape(Circle())
            .accessibilityLabel("Dismiss message")
            .help("Dismiss message")
        }
        .padding(12)
        .stitchCard(
            background: Theme.warningAmber.opacity(0.11),
            cornerRadius: 10,
            borderColor: Theme.warningAmber.opacity(0.35)
        )
    }

    private func formContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            content()
                .padding(.vertical, 28)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.surface)
    }

    // MARK: - Actions & Derived State

    private func performSessionAction() {
        switch session.phase {
        case .stopped: session.start()
        case .listening, .paused: session.togglePause()
        case .starting, .stopping: break
        }
    }

    private var manualAnswerAPIKey: String {
        (appState.usesOpenRouterAnswers ? appState.openRouterApiKey : appState.apiKey)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canGenerateManualAnswer: Bool {
        session.allowsManualAnswerGeneration && !manualAnswerAPIKey.isEmpty
    }

    private var manualAnswerHelpText: String {
        if !session.allowsManualAnswerGeneration {
            return "Stop Cloud Live before manually generating or regenerating an answer."
        }
        if manualAnswerAPIKey.isEmpty {
            let provider = appState.usesOpenRouterAnswers ? "OpenRouter" : "Gemini"
            return "Add a \(provider) API key in Settings to generate an answer."
        }
        let provider = appState.usesOpenRouterAnswers ? "OpenRouter" : "Gemini"
        return "Generate an answer with \(provider)."
    }

    private func generateAnswer(for item: QAItem) {
        guard canGenerateManualAnswer else { return }
        if appState.activeQA?.id != item.id {
            appState.dismissActiveQA()
            appState.activeQA = item
        }
        destination = .liveSession
        if let onGenerateAnswer { onGenerateAnswer(item) }
        else { AnswerService.shared.generateAnswer(for: item) }
    }

    private var retainedAnswerCount: Int {
        if let active = appState.activeQA, !appState.history.contains(where: { $0.id == active.id }) {
            return appState.history.count + 1
        }
        return appState.history.count
    }

    private static func formatElapsed(from start: Date, to now: Date) -> String {
        let totalSeconds = max(0, Int(now.timeIntervalSince(start)))
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private var appVersionString: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.0"
    }

    private var activeModelIdentifier: String {
        if appState.aiProvider == .openRouter {
            return appState.openRouterModelName
        }
        if appState.answeringMode == .localSTT {
            return appState.modelName
        }
        switch appState.aiProvider {
        case .gemini:
            return appState.geminiLiveModel
        case .openAI:
            return appState.openAIModelName
        case .openRouter:
            return appState.openRouterModelName
        }
    }

    private var ingestionHeaderStatus: String {
        if session.phase == .listening && appState.answeringMode == .liveStreaming && appState.aiProvider != .openRouter {
            return appState.liveStreamingStatus
        }
        return sessionStatusTitle
    }

    private var liveAudioStatusLabel: String {
        switch session.phase {
        case .listening: return "Listening (16 kHz Mono)"
        case .paused: return "Paused (16 kHz Mono)"
        case .starting: return "Starting Audio…"
        case .stopping: return "Stopping…"
        case .stopped: return "Stopped"
        }
    }

    private var headerStatusPrefix: String {
        switch session.phase {
        case .stopped: return "Ready"
        case .starting: return "Starting"
        case .listening: return "Listening"
        case .paused: return "Paused"
        case .stopping: return "Stopping"
        }
    }

    private var sessionIsBusy: Bool { session.phase == .starting || session.phase == .stopping }

    private var sessionActionTitle: String {
        switch session.phase {
        case .stopped: return "Start Listening"
        case .starting: return "Starting…"
        case .listening: return "Pause"
        case .paused: return "Resume"
        case .stopping: return "Stopping…"
        }
    }

    private var sessionActionCompactTitle: String {
        switch session.phase {
        case .stopped: return "Start"
        case .starting: return "Starting"
        case .listening: return "Pause"
        case .paused: return "Resume"
        case .stopping: return "Stopping"
        }
    }

    private var sessionActionSymbol: String {
        switch session.phase {
        case .listening: return "pause.fill"
        case .paused: return "play.fill"
        case .stopped, .starting, .stopping: return "mic.fill"
        }
    }

    private var sessionActionAccent: Color {
        switch session.phase {
        case .listening: return Theme.warningAmber
        case .paused: return Theme.primaryBlue
        case .stopped: return Theme.tertiaryGreen
        case .starting, .stopping: return Theme.primaryLight
        }
    }

    private var sessionStatusTitle: String {
        switch session.phase {
        case .stopped: return "Stopped"
        case .starting: return "Starting…"
        case .listening: return "Listening"
        case .paused: return "Paused"
        case .stopping: return "Stopping…"
        }
    }

    private var sessionColor: Color {
        switch session.phase {
        case .stopped, .stopping: return Theme.mutedText
        case .starting: return Theme.primaryBlue
        case .listening: return Theme.tertiaryGreen
        case .paused: return Theme.warningAmber
        }
    }

    private var transcriptPlaceholder: String {
        switch session.phase {
        case .stopped: return "Start a session to capture live audio. Choose Microphone, System Audio, or System + Mic above."
        case .starting: return "Initializing audio pipeline and session connection…"
        case .listening: return "Listening for speech…"
        case .paused: return "The session is paused. Select Resume to continue capturing audio."
        case .stopping: return "Stopping audio capture and closing session…"
        }
    }

    private func qaStatusLabel(for status: QAStatus) -> String {
        switch status {
        case .detecting: return "Detected"
        case .generating: return "Synthesizing"
        case .completed: return "Answered"
        case .error: return "Error"
        }
    }

    private func qaStatusColor(for status: QAStatus) -> Color {
        switch status {
        case .detecting: return Theme.secondaryViolet
        case .generating: return Theme.primaryLight
        case .completed: return Theme.tertiaryGreen
        case .error: return Theme.errorCoral
        }
    }
}
