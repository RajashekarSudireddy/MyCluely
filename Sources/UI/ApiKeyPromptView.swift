import SwiftUI
import AppKit

@MainActor
public struct ApiKeyPromptView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var authManager: AuthManager
    private let showsHUDControls: Bool

    @State private var selectedProvider: AIProvider
    @State private var inputKey: String = ""
    @State private var showKey: Bool = false
    @State private var pasteFeedback: Bool = false
    @State private var errorMessage: String? = nil
    @State private var verificationMessage: String? = nil
    @State private var isVerifying: Bool = false

    public init(appState: AppState, showsHUDControls: Bool = true) {
        self.appState = appState
        self.authManager = appState.authManager
        self.showsHUDControls = showsHUDControls
        _selectedProvider = State(initialValue: appState.requiredAPIKeyProvider)
    }

    public var body: some View {
        VStack(spacing: 14) {
            headerSection

            if appState.answeringMode == .localSTT && appState.aiProvider != .openRouter {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "cpu")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.primaryLight)
                        .padding(.top, 1)
                    Text("Local STT sends detected questions to Gemini. Save a Gemini API key to enable answers.")
                        .font(.system(size: 10.5))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .stitchCard(background: Theme.surfaceLowest, cornerRadius: 9, borderColor: Theme.borderSubtle, lineWidth: 1)
            } else {
                providerSelectionSection
            }

            if let error = errorMessage {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(Theme.errorCoral)
                        .font(.system(size: 11))
                    Text(error)
                        .font(.system(size: 10.5))
                        .foregroundColor(Theme.errorCoral)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.errorRed.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Theme.errorRed.opacity(0.35), lineWidth: 1)
                )
            }

            if let verified = verificationMessage {
                HStack(spacing: 7) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(Theme.tertiaryGreen)
                        .font(.system(size: 11))
                    Text(verified)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Theme.tertiaryGreen)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.tertiaryGreen.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Theme.tertiaryGreen.opacity(0.32), lineWidth: 1)
                )
            }

            inputSection
            saveButton

            HStack(spacing: 6) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 10))
                    .foregroundColor(Theme.tertiaryGreen)
                Text("Sealed with AES-GCM-256 · Ephemeral RAM · Zero Keychain")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            footerSection
        }
        .padding(18)
        .background {
            if !showsHUDControls {
                RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
                    .fill(Theme.surfaceLow)
            }
        }
        .overlay {
            if !showsHUDControls {
                RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
                    .stroke(Theme.borderSubtle, lineWidth: 1)
            }
        }
        .frame(width: 372)
        .preferredColorScheme(.dark)
        .onAppear {
            syncInputKeyForProvider()
        }
        .onChange(of: authManager.sessionID) { _, _ in
            inputKey = ""
            showKey = false
            pasteFeedback = false
            errorMessage = nil
            verificationMessage = nil
            isVerifying = false
            selectedProvider = appState.requiredAPIKeyProvider
        }
        .onChange(of: appState.requiredAPIKeyProvider) { _, provider in
            selectedProvider = provider
            errorMessage = nil
            verificationMessage = nil
            syncInputKeyForProvider()
        }
        .onChange(of: inputKey) { _, _ in
            verificationMessage = nil
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(providerAccentColor.opacity(0.16))
                        .frame(width: 28, height: 28)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(providerAccentColor.opacity(0.35), lineWidth: 1)
                        )

                    Image(systemName: selectedProvider.iconName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(providerAccentColor)
                }

                Text(headerTitle)
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(Theme.onSurface)

                Spacer(minLength: 4)

                if showsHUDControls {
                    HUDMinimizeButton()
                } else {
                    StitchStatusPill("Step 2 of 2", color: Theme.primaryLight)
                }
            }

            Text("Save your BYOK API key into the encrypted vault, then choose Start Listening.")
                .font(.system(size: 10.5))
                .foregroundColor(Theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 37)
        }
    }

    // MARK: - Provider Selector

    private var providerSelectionSection: some View {
        HStack(spacing: 4) {
            ForEach(AIProvider.allCases) { provider in
                let isSelected = selectedProvider == provider
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        selectedProvider = provider
                        appState.aiProvider = provider
                        errorMessage = nil
                        syncInputKeyForProvider()
                    }
                }) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(isSelected ? Theme.tertiaryGreen : Theme.mutedText.opacity(0.45))
                            .frame(width: 6, height: 6)
                        Text(provider.shortName)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6.5)
                    .background(
                        isSelected ? Theme.surfaceHigh : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    )
                    .foregroundColor(isSelected ? Theme.onSurface : Theme.onSurfaceVariant)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .stroke(isSelected ? Theme.borderMedium : Color.clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3.5)
        .stitchCard(background: Theme.surfaceLowest, cornerRadius: 9, borderColor: Theme.borderSubtle, lineWidth: 1)
    }

    // MARK: - Input Section

    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(keyLabelTitle)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .tracking(0.6)

                Spacer()

                switch selectedProvider {
                case .gemini:
                    Link("Get Free API Key ↗", destination: URL(string: "https://aistudio.google.com/app/apikey")!)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(Theme.primaryLight)
                case .openAI:
                    Link("Get OpenAI Key ↗", destination: URL(string: "https://platform.openai.com/api-keys")!)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(Theme.primaryLight)
                case .openRouter:
                    Link("Get OpenRouter Key ↗", destination: URL(string: "https://openrouter.ai/keys")!)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(Theme.primaryLight)
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "key.fill")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.primaryLight)

                let placeholder = keyPlaceholder
                let securePlaceholder = keySecurePlaceholder

                if showKey {
                    TextField(placeholder, text: $inputKey)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Theme.onSurface)
                        .onSubmit(handleSave)
                } else {
                    SecureField(securePlaceholder, text: $inputKey)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Theme.onSurface)
                        .onSubmit(handleSave)
                }

                Button(action: { showKey.toggle() }) {
                    Image(systemName: showKey ? "eye.slash" : "eye")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.onSurfaceVariant)
                }
                .buttonStyle(.plain)
                .help(showKey ? "Hide Key" : "Show Key")

                Button(action: pasteFromClipboard) {
                    HStack(spacing: 3) {
                        Image(systemName: pasteFeedback ? "checkmark" : "doc.on.clipboard")
                        Text(pasteFeedback ? "Pasted" : "Paste")
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(pasteFeedback ? Theme.tertiaryGreen : Theme.onSurface)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 3.5)
                    .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(Theme.borderSubtle, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .stitchCard(background: Theme.surfaceLowest, cornerRadius: Theme.buttonCornerRadius, borderColor: Theme.borderMedium, lineWidth: 1)
        }
    }

    // MARK: - Save & Test Buttons

    private var saveButton: some View {
        let hasKey = !inputKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 8) {
            Button(action: handleVerify) {
                HStack(spacing: 5) {
                    if isVerifying {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 11))
                    }
                    Text(isVerifying ? "Testing…" : "Test Key")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundColor(hasKey ? Theme.onSurface : Theme.mutedText)
                .padding(.horizontal, 12)
                .padding(.vertical, 8.5)
                .stitchCard(
                    background: Theme.surfaceHigh,
                    cornerRadius: Theme.buttonCornerRadius,
                    borderColor: hasKey ? Theme.borderMedium : Theme.borderSubtle
                )
            }
            .buttonStyle(.plain)
            .disabled(!hasKey || isVerifying)
            .help("Verify this key with \(selectedProvider.shortName) before saving.")

            Button(action: handleSave) {
                HStack(spacing: 6) {
                    Image(systemName: selectedProvider.iconName)
                        .font(.system(size: 11))
                    Text("Save API Key")
                        .font(.system(size: 12, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8.5)
                .background(Theme.primaryBlue, in: RoundedRectangle(cornerRadius: Theme.buttonCornerRadius, style: .continuous))
                .foregroundColor(.white)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.buttonCornerRadius, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Footer Section

    private var footerSection: some View {
        HStack {
            if let email = authManager.currentUser?.email {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Theme.tertiaryGreen)
                        .frame(width: 5.5, height: 5.5)
                    Text(email)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .lineLimit(1)
                }
            }

            Spacer()

            Button("Sign Out") {
                Task { @MainActor in
                    await appState.signOutAsync()
                }
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(Theme.mutedText)
            .buttonStyle(.plain)
        }
        .padding(.top, 2)
    }

    // MARK: - Provider Helpers

    private var providerAccentColor: Color {
        switch selectedProvider {
        case .gemini: return Theme.primaryLight
        case .openAI: return Theme.tertiaryGreen
        case .openRouter: return Theme.warningAmber
        }
    }

    private var headerTitle: String {
        switch selectedProvider {
        case .gemini: return "Add Gemini API Key"
        case .openAI: return "Add OpenAI API Key"
        case .openRouter: return "Add OpenRouter API Key"
        }
    }

    private var keyLabelTitle: String {
        switch selectedProvider {
        case .gemini: return "GEMINI API KEY"
        case .openAI: return "OPENAI API KEY"
        case .openRouter: return "OPENROUTER API KEY"
        }
    }

    private var keyPlaceholder: String {
        switch selectedProvider {
        case .gemini: return "AIzaSy..."
        case .openAI: return "sk-..."
        case .openRouter: return "sk-or-v1-..."
        }
    }

    private var keySecurePlaceholder: String {
        switch selectedProvider {
        case .gemini: return "Paste Gemini API key..."
        case .openAI: return "Paste OpenAI API key..."
        case .openRouter: return "Paste OpenRouter API key..."
        }
    }

    // MARK: - Actions

    private func syncInputKeyForProvider() {
        switch selectedProvider {
        case .gemini:
            inputKey = authManager.currentUser?.geminiApiKey ?? appState.apiKey
        case .openAI:
            inputKey = authManager.currentUser?.openaiApiKey ?? appState.openAIApiKey
        case .openRouter:
            inputKey = authManager.currentUser?.openRouterApiKey ?? appState.openRouterApiKey
        }
    }

    private func handleVerify() {
        errorMessage = nil
        verificationMessage = nil
        let trimmed = inputKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isVerifying else { return }
        let provider = (appState.answeringMode == .localSTT && selectedProvider != .openRouter)
            ? AIProvider.gemini
            : selectedProvider
        let verificationProvider: APIKeyVerificationProvider
        switch provider {
        case .gemini: verificationProvider = .gemini
        case .openAI: verificationProvider = .openAI
        case .openRouter: verificationProvider = .openRouter
        }
        let capturedSessionID = authManager.sessionID
        isVerifying = true
        Task { @MainActor in
            defer {
                if authManager.sessionID == capturedSessionID {
                    isVerifying = false
                }
            }
            let result = await AnswerService.shared.verifyAPIKey(trimmed, provider: verificationProvider)
            guard authManager.sessionID == capturedSessionID else { return }
            if result.isValid {
                verificationMessage = result.message
            } else {
                errorMessage = result.message
            }
        }
    }

    private func handleSave() {
        errorMessage = nil
        let trimmed = inputKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Please paste a valid \(selectedProvider.shortName) API key to proceed."
            return
        }

        do {
            let provider = (appState.answeringMode == .localSTT && selectedProvider != .openRouter)
                ? AIProvider.gemini
                : selectedProvider
            switch provider {
            case .gemini:
                try authManager.saveGeminiApiKey(trimmed)
                appState.apiKey = trimmed
            case .openAI:
                try authManager.saveOpenAIApiKey(trimmed)
                appState.openAIApiKey = trimmed
            case .openRouter:
                try authManager.saveOpenRouterApiKey(trimmed)
                appState.openRouterApiKey = trimmed
            }
            if appState.answeringMode == .liveStreaming || provider == .openRouter {
                appState.aiProvider = provider
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func pasteFromClipboard() {
        if let str = NSPasteboard.general.string(forType: .string) {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                inputKey = trimmed
                withAnimation { pasteFeedback = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    withAnimation { pasteFeedback = false }
                }
            }
        }
    }
}
