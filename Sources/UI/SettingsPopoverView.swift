import SwiftUI
import AppKit

@MainActor
public struct SettingsPopoverView: View {
    @ObservedObject var appState: AppState
    @Binding var isPresented: Bool

    @State private var showGeminiApiKey: Bool = false
    @State private var showOpenAIApiKey: Bool = false
    @State private var showOpenRouterApiKey: Bool = false
    @State private var pasteGeminiFeedback: Bool = false
    @State private var pasteOpenAIFeedback: Bool = false
    @State private var pasteOpenRouterFeedback: Bool = false
    @State private var geminiKeyDraft: String
    @State private var openAIKeyDraft: String
    @State private var openRouterKeyDraft: String
    @State private var openRouterModelDraft: String
    @State private var geminiKeySaveMessage: String?
    @State private var openAIKeySaveMessage: String?
    @State private var openRouterKeySaveMessage: String?
    @State private var geminiKeySaveFailed = false
    @State private var openAIKeySaveFailed = false
    @State private var openRouterKeySaveFailed = false
    @State private var showDeleteAccountConfirmation = false
    @State private var isDeletingAccount = false
    @State private var accountActionError: String?
    @State private var verifyingProvider: AIProvider? = nil

    public init(appState: AppState, isPresented: Binding<Bool>, showsHUDControls: Bool = false) {
        _ = showsHUDControls
        self.appState = appState
        self._isPresented = isPresented
        self._geminiKeyDraft = State(initialValue: appState.apiKey)
        self._openAIKeyDraft = State(initialValue: appState.openAIApiKey)
        self._openRouterKeyDraft = State(initialValue: appState.openRouterApiKey)
        self._openRouterModelDraft = State(initialValue: appState.openRouterModelName)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Account Section
            accountSection

            // Audio Source Picker
            audioSourceSection

            // AI Model Provider
            aiProviderSection

            // AI Intelligence Engine
            intelligenceEngineSection

            // Model Configuration
            modelConfigurationSection

            // API Keys
            apiKeysSection

            // Toggles
            preferencesSection

            // Bottom Action Bar
            footerSection
        }
        .padding(14)
        .frame(width: 372)
        .preferredColorScheme(.dark)
        .alert("Delete Account?", isPresented: $showDeleteAccountConfirmation) {
            Button("Delete Account", role: .destructive) {
                deleteCurrentAccount()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes your MyCluely account, synced Firebase profile, and saved API keys.")
        }
        .onChange(of: geminiKeyDraft) { _, draft in
            if draft != appState.apiKey { geminiKeySaveMessage = nil }
        }
        .onChange(of: openAIKeyDraft) { _, draft in
            if draft != appState.openAIApiKey { openAIKeySaveMessage = nil }
        }
        .onChange(of: openRouterKeyDraft) { _, draft in
            if draft != appState.openRouterApiKey { openRouterKeySaveMessage = nil }
        }
        .onChange(of: appState.apiKey) { _, key in geminiKeyDraft = key }
        .onChange(of: appState.openAIApiKey) { _, key in openAIKeyDraft = key }
        .onChange(of: appState.openRouterApiKey) { _, key in openRouterKeyDraft = key }
        .onChange(of: appState.openRouterModelName) { _, model in
            openRouterModelDraft = model
        }
        .onChange(of: appState.authManager.sessionID) { _, _ in
            geminiKeyDraft = appState.apiKey
            openAIKeyDraft = appState.openAIApiKey
            openRouterKeyDraft = appState.openRouterApiKey
            geminiKeySaveMessage = nil
            openAIKeySaveMessage = nil
            openRouterKeySaveMessage = nil
            accountActionError = nil
            showGeminiApiKey = false
            showOpenAIApiKey = false
            showOpenRouterApiKey = false
        }
    }

    // MARK: - Account Section
    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("ACCOUNT & SECURITY")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .tracking(0.6)
                Spacer()
                let vaultBadge = vaultStatusBadge
                StitchStatusPill(
                    vaultBadge.label,
                    color: vaultBadge.color,
                    showDot: true
                )
            }

            if let user = appState.currentUser {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(user.authProvider == .google ? Color.white : Theme.primaryBlue.opacity(0.20))
                                .frame(width: 32, height: 32)
                                .overlay(Circle().stroke(Theme.borderMedium, lineWidth: 1))

                            if user.authProvider == .google {
                                GoogleLogoView(size: 16)
                            } else {
                                Text(String(user.displayName.prefix(1)).uppercased())
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundColor(Theme.primaryLight)
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(user.displayName)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(Theme.onSurface)
                                    .lineLimit(1)

                                HStack(spacing: 3) {
                                    Image(systemName: user.authProvider.iconName)
                                        .font(.system(size: 8))
                                    Text(user.authProvider.rawValue)
                                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                }
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(
                                    user.authProvider == .google ? Theme.primaryBlue.opacity(0.10) : Theme.surfaceHigh,
                                    in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .stroke(
                                            user.authProvider == .google ? Theme.primaryBlue.opacity(0.24) : Theme.borderSubtle,
                                            lineWidth: 0.75
                                        )
                                )
                                .foregroundColor(user.authProvider == .google ? Theme.primaryLight : Theme.onSurfaceVariant)
                            }

                            Text(user.email)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(Theme.onSurfaceVariant)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        Button(action: {
                            guard !isDeletingAccount, !appState.authManager.isDeletingAccount else { return }
                            isPresented = false
                            Task { @MainActor in
                                await appState.signOutAsync()
                            }
                        }) {
                            HStack(spacing: 4) {
                                Image(systemName: "rectangle.portrait.and.arrow.right")
                                    .font(.system(size: 9.5))
                                Text("Sign Out")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4.5)
                            .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .foregroundColor(Theme.onSurface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(Theme.borderMedium, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isDeletingAccount || appState.authManager.isDeletingAccount)
                        .help("Sign out and lock application")
                    }

                    HStack {
                        if let accountActionError {
                            Text(accountActionError)
                                .font(.system(size: 9.5))
                                .foregroundColor(Theme.errorCoral)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button(isDeletingAccount ? "Deleting…" : "Delete Account…") {
                            accountActionError = nil
                            showDeleteAccountConfirmation = true
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Theme.errorCoral)
                        .buttonStyle(.plain)
                        .disabled(isDeletingAccount || appState.authManager.isDeletingAccount)
                        .help("Permanently remove this account and its saved API keys")
                    }
                }
                .padding(10)
                .stitchCard(background: Theme.surfaceLow, cornerRadius: Theme.innerCornerRadius, borderColor: Theme.borderSubtle, lineWidth: 1)
            }
        }
    }

    private func deleteCurrentAccount() {
        guard !isDeletingAccount else { return }
        isDeletingAccount = true
        accountActionError = nil
        Task { @MainActor in
            defer { isDeletingAccount = false }
            do {
                try await appState.deleteAccountAsync()
                isPresented = false
            } catch {
                accountActionError = error.localizedDescription
            }
        }
    }

    // MARK: - Audio Source
    private var audioSourceSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("AUDIO CAPTURE SOURCE")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(Theme.onSurfaceVariant)
                .tracking(0.6)

            HStack(spacing: 4) {
                ForEach(AudioSourceType.allCases) { source in
                    let isSelected = appState.audioSource == source
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            appState.audioSource = source
                        }
                    }) {
                        HStack(spacing: 5) {
                            Image(systemName: source.iconName)
                                .font(.system(size: 10.5))
                                .foregroundColor(isSelected ? Theme.primaryLight : Theme.mutedText)
                            Text(source.rawValue)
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
    }

    // MARK: - AI Model Provider
    private var aiProviderSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("AI MODEL PROVIDER")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(Theme.onSurfaceVariant)
                .tracking(0.6)

            HStack(spacing: 4) {
                ForEach(AIProvider.allCases) { provider in
                    let isSelected = appState.aiProvider == provider
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            appState.aiProvider = provider
                        }
                    }) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(isSelected ? Theme.tertiaryGreen : Theme.mutedText.opacity(0.45))
                                .frame(width: 6, height: 6)
                            Text(provider.shortName)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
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
    }

    // MARK: - Intelligence Engine
    private var intelligenceEngineSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("INTELLIGENCE ENGINE")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(Theme.onSurfaceVariant)
                .tracking(0.6)

            VStack(spacing: 6) {
                if appState.aiProvider == .openRouter {
                    openRouterEngineCard(
                        title: "OpenRouter AI (Speech + OpenRouter)",
                        subtitle: "On-device Apple Speech transcription with OpenRouter \(appState.openRouterModelName) answers.",
                        statusBadge: appState.liveStreamingStatus.contains("Active") ? "Connected" : nil
                    )
                } else {
                    let liveTitle = appState.aiProvider == .gemini
                        ? "24/7 Cloud Live (Gemini Live)"
                        : "24/7 Cloud Live (OpenAI Live)"
                    let liveSubtitle = appState.aiProvider == .gemini
                        ? "Continuous raw audio stream to \(appState.geminiLiveModel) with minimum latency."
                        : "Real-time 24kHz bi-directional WebSocket stream to OpenAI \(appState.openAIModelName)."

                    engineCard(
                        mode: .liveStreaming,
                        icon: appState.aiProvider.iconName,
                        iconColor: appState.aiProvider == .gemini ? Theme.primaryLight : Theme.tertiaryGreen,
                        title: liveTitle,
                        subtitle: liveSubtitle,
                        statusBadge: appState.liveStreamingStatus.contains("Active") ? "Connected" : nil
                    )

                    engineCard(
                        mode: .localSTT,
                        icon: "cpu",
                        iconColor: Theme.primaryLight,
                        title: "Local STT + Fast REST",
                        subtitle: "Apple Speech recognition with Gemini answers.",
                        statusBadge: nil
                    )
                }
            }
        }
    }

    private func openRouterEngineCard(title: String, subtitle: String, statusBadge: String?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: AIProvider.openRouter.iconName)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundColor(Theme.warningAmber)
                .frame(width: 18)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Theme.onSurface)

                    if let badge = statusBadge {
                        StitchStatusPill(badge, color: Theme.tertiaryGreen, showDot: true)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundColor(Theme.primaryBlue)
                }

                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(9)
        .stitchCard(background: Theme.surfaceContainer, cornerRadius: Theme.innerCornerRadius, borderColor: Theme.primaryBlue.opacity(0.45), lineWidth: 1)
    }

    private func engineCard(mode: AnsweringMode, icon: String, iconColor: Color, title: String, subtitle: String, statusBadge: String?) -> some View {
        let isSelected = appState.answeringMode == mode
        return Button(action: {
            withAnimation(.easeInOut(duration: 0.16)) {
                appState.answeringMode = mode
            }
        }) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(isSelected ? iconColor : Theme.mutedText)
                    .frame(width: 18)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .foregroundColor(Theme.onSurface)

                        if let badge = statusBadge {
                            StitchStatusPill(badge, color: Theme.tertiaryGreen, showDot: true)
                        }

                        Spacer(minLength: 4)

                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 13))
                            .foregroundColor(isSelected ? Theme.primaryBlue : Theme.mutedText.opacity(0.5))
                    }

                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(9)
            .stitchCard(
                background: isSelected ? Theme.surfaceContainer : Theme.surfaceLow,
                cornerRadius: Theme.innerCornerRadius,
                borderColor: isSelected ? Theme.primaryBlue.opacity(0.45) : Theme.borderSubtle,
                lineWidth: 1
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Active Model Configuration
    private var modelConfigurationSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(modelSectionTitle)
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .tracking(0.6)

                Spacer()

                Text(activeModelBadge)
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(Theme.primaryBlue.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Theme.primaryBlue.opacity(0.24), lineWidth: 0.75)
                    )
                    .foregroundColor(Theme.primaryLight)
            }

            if appState.requiredAPIKeyProvider == .gemini {
                if appState.answeringMode == .liveStreaming {
                    HStack(spacing: 6) {
                        modelSelectButton(
                            title: "Gemini 4 Live",
                            subtitle: "Ultra-low latency",
                            modelId: "gemini-4-live",
                            current: $appState.geminiLiveModel
                        )
                        modelSelectButton(
                            title: "3.8 Live Thinking",
                            subtitle: "Extended reasoning",
                            modelId: "gemini-3.8-live-extended-thinking",
                            current: $appState.geminiLiveModel
                        )
                    }
                } else {
                    HStack(spacing: 6) {
                        modelSelectButton(
                            title: "3.8 Flash",
                            subtitle: "Recommended",
                            modelId: "gemini-3.8-flash",
                            current: $appState.modelName
                        )
                        modelSelectButton(
                            title: "3.8 Flash-Lite",
                            subtitle: "Fastest",
                            modelId: "gemini-3.8-flash-lite",
                            current: $appState.modelName
                        )
                        modelSelectButton(
                            title: "3.8 Pro",
                            subtitle: "Deep reasoning",
                            modelId: "gemini-3.8-pro",
                            current: $appState.modelName
                        )
                    }
                }
            } else if appState.requiredAPIKeyProvider == .openAI {
                HStack(spacing: 6) {
                    modelSelectButton(
                        title: "GPT Live 1.1",
                        subtitle: "Voice Default",
                        modelId: "gpt-live-1.1",
                        current: $appState.openAIModelName
                    )
                    modelSelectButton(
                        title: "GPT Realtime 2.1",
                        subtitle: "Realtime API",
                        modelId: "gpt-realtime-2.1",
                        current: $appState.openAIModelName
                    )
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        modelSelectButton(
                            title: "Auto Router",
                            subtitle: "Best model",
                            modelId: "openrouter/auto",
                            current: $appState.openRouterModelName
                        )
                        modelSelectButton(
                            title: "Claude 3.7",
                            subtitle: "Anthropic",
                            modelId: "anthropic/claude-3.7-sonnet",
                            current: $appState.openRouterModelName
                        )
                        modelSelectButton(
                            title: "GPT-4.1 Mini",
                            subtitle: "Ultra-fast",
                            modelId: "openai/gpt-4.1-mini",
                            current: $appState.openRouterModelName
                        )
                    }

                    openRouterModelPickerSection
                }
            }
        }
    }

    private var openRouterModelPickerSection: some View {
        let trimmedDraft = openRouterModelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let canApplyCustom = !trimmedDraft.isEmpty && trimmedDraft != appState.openRouterModelName

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("MODEL PICKER")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .tracking(0.5)

                Spacer()

                Link("Browse Models ↗", destination: URL(string: "https://openrouter.ai/models")!)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(Theme.primaryLight)
            }

            Menu {
                ForEach(OpenRouterModelCatalog.groups) { group in
                    Section(group.name) {
                        ForEach(group.models) { model in
                            let isSelected = appState.openRouterModelName == model.id
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    appState.openRouterModelName = model.id
                                    openRouterModelDraft = model.id
                                }
                            } label: {
                                if isSelected {
                                    Label("\(model.title)  (\(model.id))", systemImage: "checkmark")
                                } else {
                                    Text("\(model.title)  (\(model.id))")
                                }
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "cpu")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.primaryLight)
                    Text("\(OpenRouterModelCatalog.entry(for: appState.openRouterModelName)?.title ?? "Custom Model") · \(appState.openRouterModelName)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(Theme.onSurface)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(Theme.mutedText)
                }
            }
            .menuStyle(.borderlessButton)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .stitchCard(background: Theme.surfaceContainer, cornerRadius: Theme.buttonCornerRadius, borderColor: Theme.borderMedium, lineWidth: 1)

            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10.5))
                    .foregroundColor(Theme.mutedText)

                TextField("Custom model ID (e.g. deepseek/deepseek-r1)", text: $openRouterModelDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(Theme.onSurface)
                    .onSubmit {
                        applyCustomOpenRouterModel()
                    }
                    .accessibilityLabel("Custom OpenRouter Model ID")

                Button(action: applyCustomOpenRouterModel) {
                    Text("Apply")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            canApplyCustom ? Theme.primaryBlue : Theme.surfaceHigh,
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                        .foregroundColor(canApplyCustom ? .white : Theme.mutedText)
                }
                .buttonStyle(.plain)
                .disabled(!canApplyCustom)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .stitchCard(background: Theme.surfaceLowest, cornerRadius: Theme.buttonCornerRadius, borderColor: Theme.borderSubtle, lineWidth: 1)
        }
    }

    private func applyCustomOpenRouterModel() {
        let trimmed = openRouterModelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        withAnimation(.easeInOut(duration: 0.16)) {
            appState.openRouterModelName = trimmed
            openRouterModelDraft = trimmed
        }
    }

    private var modelSectionTitle: String {
        switch appState.requiredAPIKeyProvider {
        case .gemini:
            return appState.answeringMode == .liveStreaming ? "GEMINI LIVE MODEL" : "GEMINI 3.8 MODEL"
        case .openAI: return "OPENAI STREAMING MODEL"
        case .openRouter: return "OPENROUTER MODEL"
        }
    }

    private var activeModelBadge: String {
        switch appState.requiredAPIKeyProvider {
        case .gemini:
            return appState.answeringMode == .liveStreaming ? appState.geminiLiveModel : appState.modelName
        case .openAI:
            return appState.openAIModelName
        case .openRouter:
            return appState.openRouterModelName
        }
    }

    private func modelSelectButton(title: String, subtitle: String, modelId: String, current: Binding<String>) -> some View {
        let isSelected = current.wrappedValue == modelId
        return Button(action: {
            withAnimation(.easeInOut(duration: 0.16)) {
                current.wrappedValue = modelId
            }
        }) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                    .foregroundColor(Theme.onSurface)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 8.5, design: .monospaced))
                    .foregroundColor(isSelected ? Theme.primaryLight : Theme.mutedText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .stitchCard(
                background: isSelected ? Theme.surfaceContainer : Theme.surfaceLow,
                cornerRadius: Theme.buttonCornerRadius,
                borderColor: isSelected ? Theme.primaryBlue.opacity(0.45) : Theme.borderSubtle,
                lineWidth: 1
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - API Keys (Scoped Strictly to Selected Provider)
    private var apiKeysSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("API CREDENTIALS")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .tracking(0.6)
                Spacer()
                StitchStatusPill("AES-GCM-256", color: Theme.tertiaryGreen, systemImage: "lock.fill")
            }

            switch appState.aiProvider {
            case .gemini:
                apiKeyRow(
                    title: "GOOGLE GEMINI API KEY",
                    key: $geminiKeyDraft,
                    showKey: $showGeminiApiKey,
                    pasteFeedback: $pasteGeminiFeedback,
                    getKeyUrl: "https://aistudio.google.com/app/apikey",
                    isActiveProvider: appState.requiredAPIKeyProvider == .gemini,
                    placeholder: "AIzaSy...",
                    provider: .gemini,
                    saveMessage: geminiKeySaveMessage,
                    saveFailed: geminiKeySaveFailed,
                    isDirty: geminiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines) != appState.apiKey,
                    onSave: { saveKey(for: .gemini) }
                )
            case .openAI:
                apiKeyRow(
                    title: "OPENAI API KEY",
                    key: $openAIKeyDraft,
                    showKey: $showOpenAIApiKey,
                    pasteFeedback: $pasteOpenAIFeedback,
                    getKeyUrl: "https://platform.openai.com/api-keys",
                    isActiveProvider: appState.requiredAPIKeyProvider == .openAI,
                    placeholder: "sk-...",
                    provider: .openAI,
                    saveMessage: openAIKeySaveMessage,
                    saveFailed: openAIKeySaveFailed,
                    isDirty: openAIKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines) != appState.openAIApiKey,
                    onSave: { saveKey(for: .openAI) }
                )
            case .openRouter:
                apiKeyRow(
                    title: "OPENROUTER API KEY",
                    key: $openRouterKeyDraft,
                    showKey: $showOpenRouterApiKey,
                    pasteFeedback: $pasteOpenRouterFeedback,
                    getKeyUrl: "https://openrouter.ai/keys",
                    isActiveProvider: appState.requiredAPIKeyProvider == .openRouter,
                    placeholder: "sk-or-v1-...",
                    provider: .openRouter,
                    saveMessage: openRouterKeySaveMessage,
                    saveFailed: openRouterKeySaveFailed,
                    isDirty: openRouterKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines) != appState.openRouterApiKey,
                    onSave: { saveKey(for: .openRouter) }
                )
            }
        }
        .padding(11)
        .stitchCard(background: Theme.surfaceLow, cornerRadius: Theme.innerCornerRadius, borderColor: Theme.borderSubtle, lineWidth: 1)
    }

    private func apiKeyRow(
        title: String,
        key: Binding<String>,
        showKey: Binding<Bool>,
        pasteFeedback: Binding<Bool>,
        getKeyUrl: String,
        isActiveProvider: Bool,
        placeholder: String,
        provider: AIProvider,
        saveMessage: String?,
        saveFailed: Bool,
        isDirty: Bool,
        onSave: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                HStack(spacing: 5) {
                    Text(title)
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(isActiveProvider ? Theme.onSurface : Theme.onSurfaceVariant)
                        .tracking(0.4)

                    if isActiveProvider {
                        Text("ACTIVE")
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Theme.primaryBlue.opacity(0.10), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .stroke(Theme.primaryBlue.opacity(0.24), lineWidth: 0.75)
                            )
                            .foregroundColor(Theme.primaryLight)
                    }
                }

                Spacer()

                Link("Get Key ↗", destination: URL(string: getKeyUrl)!)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(Theme.primaryLight)
            }

            HStack(spacing: 6) {
                Image(systemName: "key.fill")
                    .font(.system(size: 11))
                    .foregroundColor(isActiveProvider ? Theme.primaryLight : Theme.mutedText)

                if showKey.wrappedValue {
                    TextField(placeholder, text: key)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Theme.onSurface)
                        .onSubmit(onSave)
                        .accessibilityLabel(keyFieldAccessibilityLabel(for: provider))
                } else {
                    SecureField(placeholder, text: key)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Theme.onSurface)
                        .onSubmit(onSave)
                        .accessibilityLabel(keyFieldAccessibilityLabel(for: provider))
                }

                Button(action: { showKey.wrappedValue.toggle() }) {
                    Image(systemName: showKey.wrappedValue ? "eye.slash" : "eye")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.onSurfaceVariant)
                }
                .buttonStyle(.plain)
                .help(showKey.wrappedValue ? "Hide Key" : "Show Key")

                Button(action: {
                    pasteKey(to: key, feedback: pasteFeedback)
                }) {
                    HStack(spacing: 3) {
                        Image(systemName: pasteFeedback.wrappedValue ? "checkmark" : "doc.on.clipboard")
                        Text(pasteFeedback.wrappedValue ? "Pasted" : "Paste")
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(pasteFeedback.wrappedValue ? Theme.tertiaryGreen : Theme.onSurface)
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
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .stitchCard(
                background: Theme.surfaceLowest,
                cornerRadius: Theme.buttonCornerRadius,
                borderColor: isDirty ? Theme.primaryBlue.opacity(0.6) : Theme.borderMedium,
                lineWidth: 1
            )

            HStack(alignment: .center, spacing: 6) {
                if let saveMessage {
                    HStack(spacing: 4) {
                        Image(systemName: saveFailed ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                            .font(.system(size: 10))
                        Text(saveMessage)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundColor(saveFailed ? Theme.errorCoral : Theme.tertiaryGreen)
                }
                Spacer(minLength: 4)
                let hasDraft = !key.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let isVerifying = verifyingProvider == provider
                Button(action: { verifyKey(for: provider) }) {
                    HStack(spacing: 3.5) {
                        if isVerifying {
                            ProgressView().controlSize(.mini)
                        }
                        Text(isVerifying ? "Testing…" : "Test")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundColor(hasDraft ? Theme.onSurface : Theme.mutedText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .stitchCard(
                        background: Theme.surfaceHigh,
                        cornerRadius: 6,
                        borderColor: hasDraft ? Theme.borderMedium : Theme.borderSubtle
                    )
                }
                .buttonStyle(.plain)
                .disabled(!hasDraft || verifyingProvider != nil)
                .help("Verify API key with \(provider.shortName)")

                Button(action: onSave) {
                    Text("Save")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(isDirty ? .white : Theme.mutedText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            isDirty ? Theme.primaryBlue : Theme.surfaceHigh,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(isDirty ? Color.white.opacity(0.12) : Theme.borderSubtle, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!isDirty)
                .accessibilityLabel("Save \(keyFieldAccessibilityLabel(for: provider))")
            }
        }
    }

    private var vaultStatusBadge: (label: String, color: Color) {
        guard appState.authManager.isFirebaseConfigured else {
            return ("LOCAL VAULT", Theme.tertiaryGreen)
        }
        switch appState.authManager.cloudSyncState {
        case .idle, .synced: return ("CLOUD VAULT", Theme.tertiaryGreen)
        case .syncing: return ("SYNCING…", Theme.primaryLight)
        case .failed: return ("SYNC FAILED", Theme.warningAmber)
        }
    }

    private func verifyKey(for provider: AIProvider) {
        let draft: String
        let verificationProvider: APIKeyVerificationProvider
        switch provider {
        case .gemini:
            draft = geminiKeyDraft
            verificationProvider = .gemini
        case .openAI:
            draft = openAIKeyDraft
            verificationProvider = .openAI
        case .openRouter:
            draft = openRouterKeyDraft
            verificationProvider = .openRouter
        }
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, verifyingProvider == nil else { return }
        verifyingProvider = provider
        Task { @MainActor in
            defer { verifyingProvider = nil }
            let result = await AnswerService.shared.verifyAPIKey(trimmed, provider: verificationProvider)
            switch provider {
            case .gemini:
                geminiKeySaveFailed = !result.isValid
                geminiKeySaveMessage = result.message
            case .openAI:
                openAIKeySaveFailed = !result.isValid
                openAIKeySaveMessage = result.message
            case .openRouter:
                openRouterKeySaveFailed = !result.isValid
                openRouterKeySaveMessage = result.message
            }
        }
    }

    private func keyFieldAccessibilityLabel(for provider: AIProvider) -> String {
        switch provider {
        case .gemini: return "Gemini API key"
        case .openAI: return "OpenAI API key"
        case .openRouter: return "OpenRouter API key"
        }
    }

    private func saveKey(for provider: AIProvider) {
        let draft: String
        switch provider {
        case .gemini: draft = geminiKeyDraft
        case .openAI: draft = openAIKeyDraft
        case .openRouter: draft = openRouterKeyDraft
        }
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            switch provider {
            case .gemini:
                try appState.authManager.saveGeminiApiKey(trimmed)
                appState.apiKey = trimmed
                geminiKeyDraft = trimmed
                geminiKeySaveFailed = false
                geminiKeySaveMessage = trimmed.isEmpty ? "Key removed." : "Key saved."
            case .openAI:
                try appState.authManager.saveOpenAIApiKey(trimmed)
                appState.openAIApiKey = trimmed
                openAIKeyDraft = trimmed
                openAIKeySaveFailed = false
                openAIKeySaveMessage = trimmed.isEmpty ? "Key removed." : "Key saved."
            case .openRouter:
                try appState.authManager.saveOpenRouterApiKey(trimmed)
                appState.openRouterApiKey = trimmed
                openRouterKeyDraft = trimmed
                openRouterKeySaveFailed = false
                openRouterKeySaveMessage = trimmed.isEmpty ? "Key removed." : "Key saved."
            }
        } catch {
            switch provider {
            case .gemini:
                geminiKeySaveFailed = true
                geminiKeySaveMessage = error.localizedDescription
            case .openAI:
                openAIKeySaveFailed = true
                openAIKeySaveMessage = error.localizedDescription
            case .openRouter:
                openRouterKeySaveFailed = true
                openRouterKeySaveMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Preferences
    private var preferencesSection: some View {
        let isCloudLive = appState.answeringMode == .liveStreaming && appState.aiProvider != .openRouter
        return VStack(spacing: 8) {
            Toggle(isOn: $appState.autoAnswer) {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text("Auto-generate answers")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                    Text(isCloudLive
                         ? "Cloud Live streams answers automatically in real time"
                         : "Instantly fetches answer when question is asked")
                        .font(.system(size: 9.5))
                        .foregroundColor(Theme.onSurfaceVariant)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Theme.primaryBlue)
            .disabled(isCloudLive)
            .opacity(isCloudLive ? 0.6 : 1.0)

            Rectangle()
                .fill(Theme.borderSubtle)
                .frame(height: 1)

            Toggle(isOn: $appState.speakAnswersAloud) {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text("Speak answers aloud")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                    Text("Voice audio playback (headphones recommended)")
                        .font(.system(size: 9.5))
                        .foregroundColor(Theme.onSurfaceVariant)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Theme.tertiaryGreen)
        }
        .padding(10)
        .stitchCard(background: Theme.surfaceLow, cornerRadius: Theme.innerCornerRadius, borderColor: Theme.borderSubtle)
    }

    // MARK: - Footer
    private var footerSection: some View {
        HStack {
            Button("Privacy Settings ↗") {
                let anchor = appState.audioSource == .microphone ? "Privacy_Microphone" : "Privacy_ScreenCapture"
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
                    NSWorkspace.shared.open(url)
                }
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundColor(Theme.primaryLight)
            .buttonStyle(.plain)

            Spacer()

            Text("MyCluely · Native macOS")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundColor(Theme.mutedText)
        }
        .padding(.top, 2)
    }

    private func pasteKey(to binding: Binding<String>, feedback: Binding<Bool>) {
        if let str = NSPasteboard.general.string(forType: .string) {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                binding.wrappedValue = trimmed
                withAnimation { feedback.wrappedValue = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    withAnimation { feedback.wrappedValue = false }
                }
            }
        }
    }
}
