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
        VStack(alignment: .leading, spacing: 14) {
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
            Text("ACCOUNT & SECURITY")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.secondary)
                .tracking(0.5)
            
            if let user = appState.currentUser {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        // Avatar / Badge
                        ZStack {
                            Circle()
                                .fill(user.authProvider == .google ? Color.white : Theme.accentColor.opacity(0.18))
                                .frame(width: 32, height: 32)
                            
                            if user.authProvider == .google {
                                GoogleLogoView(size: 16)
                            } else {
                                Text(String(user.displayName.prefix(1)).uppercased())
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(Theme.accentColor)
                            }
                        }
                        
                        VStack(alignment: .leading, spacing: 1.5) {
                            HStack(spacing: 5) {
                                Text(user.displayName)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(.primary)
                                
                                HStack(spacing: 3) {
                                    Image(systemName: user.authProvider.iconName)
                                        .font(.system(size: 8))
                                    Text(user.authProvider.rawValue)
                                        .font(.system(size: 8.5, weight: .medium))
                                }
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(user.authProvider == .google ? Color.blue.opacity(0.12) : Color.primary.opacity(0.08))
                                .foregroundColor(user.authProvider == .google ? Color.blue : .secondary)
                                .cornerRadius(4)
                            }
                            
                            Text(user.email)
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                        
                        Spacer()
                        
                        // Sign Out Button
                        Button(action: {
                            withAnimation {
                                isPresented = false
                                appState.signOut()
                            }
                        }) {
                            HStack(spacing: 4) {
                                Image(systemName: "rectangle.portrait.and.arrow.right")
                                    .font(.system(size: 9.5))
                                Text("Sign Out")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.08))
                            .foregroundColor(.primary)
                            .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                        .help("Sign out and lock application")
                    }
                    
                    HStack {
                        if let accountActionError {
                            Text(accountActionError)
                                .font(.system(size: 9.5))
                                .foregroundColor(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button(isDeletingAccount ? "Deleting…" : "Delete Account…") {
                            accountActionError = nil
                            showDeleteAccountConfirmation = true
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.red)
                        .buttonStyle(.plain)
                        .disabled(isDeletingAccount)
                        .help("Permanently remove this account and its saved API keys")
                    }
                }
                .padding(9)
                .background(Color.primary.opacity(0.04))
                .cornerRadius(Theme.innerCornerRadius)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.innerCornerRadius)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )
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
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.secondary)
                .tracking(0.5)
            
            HStack(spacing: 6) {
                ForEach(AudioSourceType.allCases) { source in
                    let isSelected = appState.audioSource == source
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            appState.audioSource = source
                        }
                    }) {
                        HStack(spacing: 5) {
                            Image(systemName: source.iconName)
                                .font(.system(size: 11))
                            Text(source.rawValue)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(isSelected ? Theme.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
                        .foregroundColor(isSelected ? Theme.accentColor : .primary)
                        .cornerRadius(Theme.buttonCornerRadius)
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.buttonCornerRadius)
                                .stroke(isSelected ? Theme.accentColor.opacity(0.5) : Color.white.opacity(0.08), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
    
    // MARK: - AI Model Provider
    private var aiProviderSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("AI MODEL PROVIDER")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.secondary)
                .tracking(0.5)
            
            HStack(spacing: 6) {
                ForEach(AIProvider.allCases) { provider in
                    let isSelected = appState.aiProvider == provider
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            appState.aiProvider = provider
                        }
                    }) {
                        HStack(spacing: 5) {
                            Image(systemName: provider.iconName)
                                .font(.system(size: 11))
                                .foregroundColor(isSelected ? Theme.accentColor : .secondary)
                            Text(provider.shortName)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(isSelected ? Theme.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
                        .foregroundColor(isSelected ? Theme.accentColor : .primary)
                        .cornerRadius(Theme.buttonCornerRadius)
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.buttonCornerRadius)
                                .stroke(isSelected ? Theme.accentColor.opacity(0.5) : Color.white.opacity(0.08), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
    
    // MARK: - Intelligence Engine
    private var intelligenceEngineSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("INTELLIGENCE ENGINE")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.secondary)
                .tracking(0.5)
            
            VStack(spacing: 6) {
                if appState.aiProvider == .openRouter {
                    openRouterEngineCard(
                        title: "OpenRouter AI (Speech + OpenRouter)",
                        subtitle: "On-device Apple Speech transcription with OpenRouter \(appState.openRouterModelName) answers.",
                        statusBadge: appState.liveStreamingStatus.contains("Active") ? "Connected" : nil
                    )
                } else {
                    // Cloud Live Option Card
                    let liveTitle = appState.aiProvider == .gemini
                        ? "24/7 Cloud Live (Gemini Live)"
                        : "24/7 Cloud Live (OpenAI Live)"
                    let liveSubtitle = appState.aiProvider == .gemini
                        ? "Continuous raw audio stream to \(appState.geminiLiveModel) with minimum latency."
                        : "Real-time 24kHz bi-directional WebSocket stream to OpenAI \(appState.openAIModelName)."

                    engineCard(
                        mode: .liveStreaming,
                        icon: appState.aiProvider.iconName,
                        iconColor: appState.aiProvider == .gemini ? Color.cyan : Color.green,
                        title: liveTitle,
                        subtitle: liveSubtitle,
                        statusBadge: appState.liveStreamingStatus.contains("Active") ? "Connected" : nil
                    )

                    // Local STT Option Card
                    engineCard(
                        mode: .localSTT,
                        icon: "cpu",
                        iconColor: Theme.questionColor,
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
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.orange)
                .frame(width: 18)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.primary)

                    if let badge = statusBadge {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 5, height: 5)
                            Text(badge)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.green)
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.green.opacity(0.12))
                        .cornerRadius(4)
                    }

                    Spacer()

                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundColor(Theme.accentColor)
                }

                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .background(Theme.accentColor.opacity(0.1))
        .cornerRadius(Theme.innerCornerRadius)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.innerCornerRadius)
                .stroke(Theme.accentColor.opacity(0.4), lineWidth: 1)
        )
    }
    
    private func engineCard(mode: AnsweringMode, icon: String, iconColor: Color, title: String, subtitle: String, statusBadge: String?) -> some View {
        let isSelected = appState.answeringMode == mode
        return Button(action: {
            withAnimation(.easeInOut(duration: 0.2)) {
                appState.answeringMode = mode
            }
        }) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(iconColor)
                    .frame(width: 18)
                    .padding(.top, 1)
                
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                            .foregroundColor(.primary)
                        
                        if let badge = statusBadge {
                            HStack(spacing: 3) {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 5, height: 5)
                                Text(badge)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.green)
                            }
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.green.opacity(0.12))
                            .cornerRadius(4)
                        }
                        
                        Spacer()
                        
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 13))
                            .foregroundColor(isSelected ? Theme.accentColor : .secondary.opacity(0.5))
                    }
                    
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(8)
            .background(isSelected ? Theme.accentColor.opacity(0.1) : Color.primary.opacity(0.04))
            .cornerRadius(Theme.innerCornerRadius)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.innerCornerRadius)
                    .stroke(isSelected ? Theme.accentColor.opacity(0.4) : Color.white.opacity(0.08), lineWidth: 1)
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
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.secondary)
                    .tracking(0.5)

                Spacer()

                Text(activeModelBadge)
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    .font(.system(size: 8.5, weight: .bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Theme.accentColor.opacity(0.18))
                    .foregroundColor(Theme.accentColor)
                    .cornerRadius(4)
            }

            if appState.requiredAPIKeyProvider == .gemini {
                if appState.answeringMode == .liveStreaming {
                    // Gemini Live Models (3.8 Live & 3.8 Live Extended Thinking)
                    HStack(spacing: 6) {
                        modelSelectButton(
                            title: "Gemini 3.8 Live",
                            subtitle: "Ultra-low latency",
                            modelId: "gemini-3.8-live",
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
                    // Gemini 3.8 Series Catalog REST Models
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
                // OpenAI Models (gpt-live-1.1 default, gpt-realtime-2.1)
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
                // OpenRouter Models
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

    private struct OpenRouterCatalogModel: Identifiable {
        let id: String
        let title: String
    }

    private struct OpenRouterCatalogGroup: Identifiable {
        var id: String { name }
        let name: String
        let models: [OpenRouterCatalogModel]
    }

    private static let openRouterCatalogGroups: [OpenRouterCatalogGroup] = [
        OpenRouterCatalogGroup(name: "Routing", models: [
            OpenRouterCatalogModel(id: "openrouter/auto", title: "Auto Router (Best model)")
        ]),
        OpenRouterCatalogGroup(name: "Web Search (Online)", models: [
            OpenRouterCatalogModel(id: "openrouter/auto:online", title: "Auto Router (Web Search)"),
            OpenRouterCatalogModel(id: "perplexity/sonar-pro", title: "Perplexity Sonar Pro"),
            OpenRouterCatalogModel(id: "perplexity/sonar", title: "Perplexity Sonar")
        ]),
        OpenRouterCatalogGroup(name: "Anthropic", models: [
            OpenRouterCatalogModel(id: "anthropic/claude-3.7-sonnet", title: "Claude 3.7 Sonnet"),
            OpenRouterCatalogModel(id: "anthropic/claude-sonnet-4", title: "Claude Sonnet 4"),
            OpenRouterCatalogModel(id: "anthropic/claude-3.5-haiku", title: "Claude 3.5 Haiku")
        ]),
        OpenRouterCatalogGroup(name: "OpenAI", models: [
            OpenRouterCatalogModel(id: "openai/gpt-4.1-mini", title: "GPT-4.1 Mini"),
            OpenRouterCatalogModel(id: "openai/gpt-4.1", title: "GPT-4.1"),
            OpenRouterCatalogModel(id: "openai/o4-mini", title: "o4-mini")
        ]),
        OpenRouterCatalogGroup(name: "Google", models: [
            OpenRouterCatalogModel(id: "google/gemini-2.5-flash", title: "Gemini 2.5 Flash"),
            OpenRouterCatalogModel(id: "google/gemini-2.5-pro", title: "Gemini 2.5 Pro")
        ]),
        OpenRouterCatalogGroup(name: "DeepSeek", models: [
            OpenRouterCatalogModel(id: "deepseek/deepseek-chat-v3-0324", title: "DeepSeek V3"),
            OpenRouterCatalogModel(id: "deepseek/deepseek-r1", title: "DeepSeek R1")
        ]),
        OpenRouterCatalogGroup(name: "Meta & Open Weights", models: [
            OpenRouterCatalogModel(id: "meta-llama/llama-4-maverick", title: "Llama 4 Maverick"),
            OpenRouterCatalogModel(id: "qwen/qwen3-235b-a22b", title: "Qwen3 235B")
        ]),
        OpenRouterCatalogGroup(name: "xAI", models: [
            OpenRouterCatalogModel(id: "x-ai/grok-3-beta", title: "Grok 3"),
            OpenRouterCatalogModel(id: "x-ai/grok-3-mini-beta", title: "Grok 3 Mini")
        ])
    ]

    private var selectedOpenRouterCatalogEntry: OpenRouterCatalogModel? {
        for group in Self.openRouterCatalogGroups {
            if let match = group.models.first(where: { $0.id == appState.openRouterModelName }) {
                return match
            }
        }
        return nil
    }

    private var openRouterModelPickerSection: some View {
        let trimmedDraft = openRouterModelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let canApplyCustom = !trimmedDraft.isEmpty && trimmedDraft != appState.openRouterModelName

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("MODEL PICKER")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(.secondary)
                    .tracking(0.4)

                Spacer()

                Link("Browse Models ↗", destination: URL(string: "https://openrouter.ai/models")!)
                    .font(.system(size: 9.5))
                    .foregroundColor(Theme.accentColor)
            }

            Menu {
                ForEach(Self.openRouterCatalogGroups) { group in
                    Section(group.name) {
                        ForEach(group.models) { model in
                            let isSelected = appState.openRouterModelName == model.id
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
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
                Label(
                    "\(selectedOpenRouterCatalogEntry?.title ?? "Custom Model") · \(appState.openRouterModelName)",
                    systemImage: "cpu"
                )
                .font(.system(size: 11, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.05))
            .cornerRadius(Theme.buttonCornerRadius)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.buttonCornerRadius)
                    .stroke(Theme.accentColor.opacity(0.3), lineWidth: 1)
            )

            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)

                TextField("Custom model ID (e.g. deepseek/deepseek-r1)", text: $openRouterModelDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10.5, design: .monospaced))
                    .onSubmit {
                        applyCustomOpenRouterModel()
                    }
                    .accessibilityLabel("Custom OpenRouter Model ID")

                Button(action: applyCustomOpenRouterModel) {
                    Text("Apply")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(canApplyCustom ? Theme.accentColor : Color.primary.opacity(0.08))
                        .foregroundColor(canApplyCustom ? .white : .secondary)
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)
                .disabled(!canApplyCustom)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.04))
            .cornerRadius(Theme.buttonCornerRadius)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.buttonCornerRadius)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private func applyCustomOpenRouterModel() {
        let trimmed = openRouterModelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            appState.openRouterModelName = trimmed
            openRouterModelDraft = trimmed
        }
    }

    private var modelSectionTitle: String {
        switch appState.requiredAPIKeyProvider {
        case .gemini: return "GEMINI 3.8 MODEL"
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
            withAnimation(.easeInOut(duration: 0.18)) {
                current.wrappedValue = modelId
            }
        }) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                    .foregroundColor(.primary)
                Text(subtitle)
                    .font(.system(size: 8.5))
                    .foregroundColor(isSelected ? Theme.accentColor : .secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(isSelected ? Theme.accentColor.opacity(0.16) : Color.primary.opacity(0.04))
            .cornerRadius(Theme.buttonCornerRadius)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.buttonCornerRadius)
                    .stroke(isSelected ? Theme.accentColor.opacity(0.5) : Color.white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - API Keys
    private var apiKeysSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("API CREDENTIALS")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.secondary)
                .tracking(0.5)
            
            switch appState.aiProvider {
            case .gemini:
                // Gemini API Key Field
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
                // OpenAI API Key Field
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
                // OpenRouter API Key Field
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
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                HStack(spacing: 4) {
                    Text(title)
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(isActiveProvider ? .primary : .secondary)
                        .tracking(0.4)
                    
                    if isActiveProvider {
                        Text("ACTIVE")
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Theme.accentColor.opacity(0.18))
                            .foregroundColor(Theme.accentColor)
                            .cornerRadius(3)
                    }
                }
                
                Spacer()
                
                Link("Get Key ↗", destination: URL(string: getKeyUrl)!)
                    .font(.system(size: 9.5))
                    .foregroundColor(Theme.accentColor)
            }
            
            HStack(spacing: 6) {
                Image(systemName: "key.fill")
                    .font(.system(size: 11))
                    .foregroundColor(isActiveProvider ? Theme.accentColor : .secondary)
                
                if showKey.wrappedValue {
                    TextField(placeholder, text: key)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .onSubmit(onSave)
                        .accessibilityLabel(keyFieldAccessibilityLabel(for: provider))
                } else {
                    SecureField(placeholder, text: key)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .onSubmit(onSave)
                        .accessibilityLabel(keyFieldAccessibilityLabel(for: provider))
                }
                
                Button(action: { showKey.wrappedValue.toggle() }) {
                    Image(systemName: showKey.wrappedValue ? "eye.slash" : "eye")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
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
                    .foregroundColor(pasteFeedback.wrappedValue ? .green : .primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.08))
                    .cornerRadius(4)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.05))
            .cornerRadius(Theme.buttonCornerRadius)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.buttonCornerRadius)
                    .stroke(isActiveProvider ? Theme.accentColor.opacity(0.3) : Color.white.opacity(0.1), lineWidth: 1)
            )

            HStack(alignment: .top) {
                if let saveMessage {
                    Text(saveMessage)
                        .font(.system(size: 10))
                        .foregroundColor(saveFailed ? .red : .green)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Save", action: onSave)
                    .controlSize(.small)
                    .disabled(!isDirty)
                    .accessibilityLabel("Save \(keyFieldAccessibilityLabel(for: provider))")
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
                VStack(alignment: .leading, spacing: 1) {
                    Text("Auto-generate answers")
                        .font(.system(size: 11, weight: .medium))
                    Text(isCloudLive
                         ? "Cloud Live streams answers automatically in real time"
                         : "Instantly fetches answer when question is asked")
                        .font(.system(size: 9.5))
                        .foregroundColor(.secondary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(isCloudLive)
            .opacity(isCloudLive ? 0.65 : 1.0)
            
            Toggle(isOn: $appState.speakAnswersAloud) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Speak answers aloud")
                        .font(.system(size: 11, weight: .medium))
                    Text("Voice audio playback (headphones recommended)")
                        .font(.system(size: 9.5))
                        .foregroundColor(.secondary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(8)
        .background(Color.primary.opacity(0.03))
        .cornerRadius(Theme.innerCornerRadius)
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
            .font(.system(size: 10))
            .buttonStyle(.link)
            
            Spacer()
            
            Text("MyCluely v1.2.0 • Native macOS")
                .font(.system(size: 9.5))
                .foregroundColor(.secondary.opacity(0.7))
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
