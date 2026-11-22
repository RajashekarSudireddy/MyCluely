import AppKit
import SwiftUI

@MainActor
public struct MainWindowView: View {
    public enum Destination: String, CaseIterable, Identifiable, Hashable {
        case liveSession = "Live Session"
        case recentAnswers = "Recent Answers"

        public var id: String { rawValue }
        var symbol: String {
            self == .liveSession ? "waveform" : "clock.arrow.circlepath"
        }
    }

    @ObservedObject private var appState: AppState
    @ObservedObject private var session: ListeningSessionController
    private let onShowHUD: () -> Void
    private let onOpenSettings: () -> Void
    private let onGenerateAnswer: ((QAItem) -> Void)?

    @State private var destination: Destination? = .liveSession
    @State private var selectedHistoryID: UUID?
    @State private var copiedItemID: UUID?
    @State private var copiedAnswer: String?
    @State private var dismissedSessionError: String?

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
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
        } detail: {
            VStack(spacing: 0) {
                controls
                Divider()
                if !appState.isAuthenticated {
                    formContainer {
                        AuthView(appState: appState, showsHUDControls: false)
                    }
                } else if destination == .recentAnswers {
                    recentAnswers
                } else if appState.needsSessionAPIKey {
                    formContainer {
                        ApiKeyPromptView(appState: appState, showsHUDControls: false)
                    }
                } else {
                    liveSession
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: appState.history.map(\.id)) { _, ids in
            if let selectedHistoryID, ids.contains(selectedHistoryID) { return }
            selectedHistoryID = ids.first
        }
        .onChange(of: appState.isAuthenticated) { _, authenticated in
            if !authenticated {
                destination = .liveSession
                selectedHistoryID = nil
                dismissedSessionError = nil
            }
        }
        .onChange(of: session.lastError) { _, _ in
            dismissedSessionError = nil
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $destination) {
                ForEach(Destination.allCases) { page in
                    NavigationLink(value: page) {
                        Label(page.rawValue, systemImage: page.symbol)
                    }
                    .accessibilityLabel(page.rawValue)
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("MyCluely")

            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Label(appState.currentUser?.displayName ?? "Sign in to continue", systemImage: "person.crop.circle")
                    .font(.callout)
                    .lineLimit(1)
                Text("Your live audio workspace")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
    }

    private var pageTitle: some View {
        Text((destination ?? .liveSession).rawValue)
            .font(.headline)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                pageTitle
                Spacer(minLength: 8)
                sessionButtons
            }
            VStack(alignment: .leading, spacing: 12) {
                pageTitle
                HStack {
                    sessionButtons
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var sessionButtons: some View {
        HStack(spacing: 10) {
            Button(action: performSessionAction) {
                Label(sessionActionTitle, systemImage: sessionActionSymbol)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!appState.isAuthenticated || appState.needsSessionAPIKey || sessionIsBusy)
            .accessibilityLabel("\(sessionActionTitle) listening session")
            .help(session.phase == .listening ? "Pause new audio." : "Start or resume your listening session.")

            Button("Stop", systemImage: "stop.fill") { session.stop() }
                .buttonStyle(.bordered)
                .disabled(session.phase == .stopped || session.phase == .stopping)
                .accessibilityLabel("Stop listening session")
                .help("Stop audio capture and disconnect the answer provider.")

            Button("Show HUD", systemImage: "rectangle.on.rectangle", action: onShowHUD)
                .buttonStyle(.bordered)
                .disabled(!appState.isAuthenticated)
                .help("Open the compact floating HUD.")

            Button("Settings", systemImage: "gearshape", action: onOpenSettings)
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .disabled(!appState.isAuthenticated)
                .accessibilityLabel("Open Settings")
                .help("Choose audio sources, AI providers, and account settings.")
        }
        .controlSize(.regular)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var activeBannerMessage: String? {
        if let permissionMessage = appState.permissionMessage {
            return permissionMessage
        }
        if let lastError = session.lastError, lastError != dismissedSessionError {
            return lastError
        }
        return nil
    }

    private var liveSession: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                sessionSummary
                if let message = activeBannerMessage {
                    errorBanner(message)
                }
                transcriptCard
                if let item = appState.activeQA {
                    answerCard(item, isHistory: false)
                } else {
                    emptyState(
                        symbol: "text.bubble",
                        title: "Your next answer will appear here",
                        message: "Start a session and ask a question. MyCluely will show the question and its answer."
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .background(panelBackground, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var sessionSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Circle().fill(sessionColor).frame(width: 8, height: 8)
                Text(sessionStatusTitle)
                    .font(.headline)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer()
                if session.phase == .starting || session.phase == .stopping {
                    ProgressView().controlSize(.small)
                }
            }
            HStack(spacing: 12) {
                Label(appState.audioSource.rawValue, systemImage: appState.audioSource.iconName)
                Label(engineTitle, systemImage: (appState.answeringMode == .localSTT || appState.aiProvider == .openRouter) ? "cpu" : appState.aiProvider.iconName)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            if session.phase == .listening && appState.answeringMode == .liveStreaming {
                Text(appState.liveStreamingStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    private var transcriptCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Live Transcript", systemImage: "waveform")
                .font(.headline)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Divider()
            ScrollView {
                if appState.liveTranscript.isEmpty {
                    Text(transcriptPlaceholder)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(appState.liveTranscript)
                        .textSelection(.enabled)
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.system(size: 14))
            .frame(height: 132)
            .accessibilityLabel("Live transcript")
        }
        .padding(18)
        .background(panelBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(panelBorder))
    }

    private func answerCard(_ item: QAItem, isHistory: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(isHistory ? "Saved Answer" : "Current Answer", systemImage: "text.bubble")
                    .font(.headline)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer()
                Text(item.timestamp, format: .dateTime.hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            Divider()
            Text(item.question)
                .font(.system(size: 16, weight: .semibold))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                answerContent(item)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 110, maxHeight: 320)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    answerButtons(item)
                    Spacer(minLength: 0)
                    if !isHistory { dismissButton }
                }
                VStack(alignment: .leading, spacing: 8) {
                    answerButtons(item)
                    if !isHistory { dismissButton }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(18)
        .background(panelBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(panelBorder))
    }

    @ViewBuilder
    private func answerButtons(_ item: QAItem) -> some View {
        Button(copiedItemID == item.id && copiedAnswer == item.answer ? "Copied" : "Copy Answer", systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.answer, forType: .string)
            copiedItemID = item.id
            copiedAnswer = item.answer
        }
        .disabled(item.answer.isEmpty)
        .fixedSize()
        .help("Copy this answer to the clipboard.")
        Button(item.answer.isEmpty ? "Generate Answer" : "Regenerate", systemImage: "arrow.clockwise") {
            generateAnswer(for: item)
        }
        .disabled(!session.allowsManualAnswerGeneration || appState.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || item.status == .generating)
        .fixedSize()
        .help(!session.allowsManualAnswerGeneration ? "Stop Cloud Live before you generate or regenerate an answer." : (appState.apiKey.isEmpty ? "Add a Gemini API key in Settings to generate an answer." : "Generate an answer with Gemini."))
    }

    private var dismissButton: some View {
        Button("Dismiss", systemImage: "xmark") { appState.dismissActiveQA() }
            .fixedSize()
            .help("Move this question and answer to Recent Answers.")
    }

    @ViewBuilder
    private func answerContent(_ item: QAItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !item.answer.isEmpty {
                MarkdownAnswerView(text: item.answer, fontSize: 14, lineSpacing: 4)
            }
            switch item.status {
            case .detecting:
                Text("Question detected. Select Generate Answer when you are ready.")
                    .foregroundStyle(.secondary)
            case .generating:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Generating an answer…").foregroundStyle(.secondary)
                }
            case .completed:
                if item.answer.isEmpty {
                    Text("No answer was received. Select Generate Answer to try again.")
                        .foregroundStyle(.secondary)
                }
            case .error(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var recentAnswers: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(appState.history.count) recent \(appState.history.count == 1 ? "answer" : "answers")")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer()
                Button("Clear Recent Answers") {
                    appState.clearHistory()
                    selectedHistoryID = nil
                }
                .buttonStyle(.bordered)
                .disabled(appState.history.isEmpty)
                .help("Clear answers saved during this app session.")
            }
            .padding(20)
            Divider()
            if appState.history.isEmpty {
                emptyState(
                    symbol: "clock.arrow.circlepath",
                    title: "No recent answers",
                    message: "Dismiss an answer in Live Session to save it here. Recent answers are available until you quit or sign out."
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    List(appState.history, selection: $selectedHistoryID) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.question).font(.body.weight(.medium)).lineLimit(2)
                            Text(item.timestamp, format: .dateTime.month().day().hour().minute())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 5)
                        .tag(item.id)
                    }
                    .frame(minWidth: 170, idealWidth: 200, maxWidth: 260)
                    .onAppear { if selectedHistoryID == nil { selectedHistoryID = appState.history.first?.id } }

                    ScrollView {
                        if let item = selectedHistoryItem {
                            answerCard(item, isHistory: true)
                                .padding(16)
                        }
                    }
                    .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var selectedHistoryItem: QAItem? {
        appState.history.first(where: { $0.id == selectedHistoryID }) ?? appState.history.first
    }

    private func performSessionAction() {
        switch session.phase {
        case .stopped: session.start()
        case .listening, .paused: session.togglePause()
        case .starting, .stopping: break
        }
    }

    private func generateAnswer(for item: QAItem) {
        guard session.allowsManualAnswerGeneration else { return }
        guard !appState.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if appState.activeQA?.id != item.id {
            appState.dismissActiveQA()
            appState.activeQA = item
        }
        destination = .liveSession
        if let onGenerateAnswer { onGenerateAnswer(item) }
        else { AnswerService.shared.generateAnswer(for: item) }
    }

    private func formContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            content()
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyState(symbol: String, title: String, message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(maxWidth: 460)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message)
                .font(.callout)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Open Settings") {
                PermissionBannerAction.open(for: message, openAppSettings: onOpenSettings)
            }
            .buttonStyle(.bordered)
            Button(action: {
                withAnimation {
                    appState.permissionMessage = nil
                    dismissedSessionError = session.lastError
                }
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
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
        .padding(12)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
    }

    private var panelBackground: Color { Color(nsColor: .controlBackgroundColor) }
    private var panelBorder: Color { Color(nsColor: .separatorColor).opacity(0.65) }
    private var engineTitle: String {
        if appState.aiProvider == .openRouter {
            return appState.answeringMode == .localSTT ? "Local speech + OpenRouter" : "OpenRouter"
        }
        return appState.answeringMode == .localSTT ? "Local speech + Gemini" : appState.aiProvider.shortName
    }
    private var sessionIsBusy: Bool { session.phase == .starting || session.phase == .stopping }
    private var sessionActionTitle: String {
        switch session.phase {
        case .stopped: return "Start"
        case .starting: return "Starting…"
        case .listening: return "Pause"
        case .paused: return "Resume"
        case .stopping: return "Stopping…"
        }
    }
    private var sessionActionSymbol: String { session.phase == .listening ? "pause.fill" : "play.fill" }
    private var sessionStatusTitle: String {
        switch session.phase {
        case .stopped: return "Stopped"
        case .starting: return "Starting session…"
        case .listening: return "Listening"
        case .paused: return "Paused"
        case .stopping: return "Stopping session…"
        }
    }
    private var sessionColor: Color {
        switch session.phase {
        case .stopped, .stopping: return .secondary
        case .starting: return .accentColor
        case .listening: return .green
        case .paused: return .orange
        }
    }
    private var transcriptPlaceholder: String {
        switch session.phase {
        case .stopped: return "Start a session to hear audio. Choose your audio source in Settings."
        case .starting: return "The audio session is starting…"
        case .listening: return "Listening for speech…"
        case .paused: return "The session is paused. Select Resume to hear new audio."
        case .stopping: return "The audio session is stopping…"
        }
    }
}
