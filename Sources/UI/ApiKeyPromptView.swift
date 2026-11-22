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
    
    public init(appState: AppState, showsHUDControls: Bool = true) {
        self.appState = appState
        self.authManager = appState.authManager
        self.showsHUDControls = showsHUDControls
        _selectedProvider = State(initialValue: appState.requiredAPIKeyProvider)
    }
    
    public var body: some View {
        VStack(spacing: 14) {
            // Header
            headerSection
            
            // Provider Selection Segment
            if appState.answeringMode == .localSTT && appState.aiProvider != .openRouter {
                Text("Local STT sends detected questions to Gemini. Save a Gemini API key to enable answers.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                providerSelectionSection
            }
            
            // Error Message
            if let error = errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.red)
                        .font(.system(size: 11))
                    Text(error)
                        .font(.system(size: 10.5))
                        .foregroundColor(.red)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.12))
                .cornerRadius(6)
            }
            
            // API Key Input Card
            inputSection
            
            // Save & Activate Button
            saveButton
            
            // Footer with user email and Sign Out
            footerSection
        }
        .padding(16)
        .frame(width: 372)
        .onAppear {
            syncInputKeyForProvider()
        }
        .onChange(of: appState.requiredAPIKeyProvider) { _, provider in
            selectedProvider = provider
            errorMessage = nil
            syncInputKeyForProvider()
        }
    }
    
    // MARK: - Header
    
    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 8) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: headerGradientColors,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 26, height: 26)

                    Image(systemName: selectedProvider.iconName)
                        .font(.system(size: 13))
                        .foregroundColor(providerAccentColor)
                }
                
                HStack(spacing: 6) {
                    Text(headerTitle)
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                        .foregroundColor(.primary)
                    
                    Text((appState.answeringMode == .localSTT && selectedProvider != .openRouter) ? "Local STT" : selectedProvider.shortName)
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        .font(.system(size: 8.5, weight: .black))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(providerAccentColor.opacity(0.18))
                        .foregroundColor(providerAccentColor)
                        .cornerRadius(4)
                }
                
                Spacer()

                if showsHUDControls { HUDMinimizeButton() }
            }
            
            Text("Save your API key. Then choose Start Listening.")
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
                .lineLimit(2)
                .padding(.leading, 34)
        }
    }
    
    // MARK: - Provider Selector
    
    private var providerSelectionSection: some View {
        HStack(spacing: 6) {
            ForEach(AIProvider.allCases) { provider in
                let isSelected = selectedProvider == provider
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selectedProvider = provider
                        appState.aiProvider = provider
                        errorMessage = nil
                        syncInputKeyForProvider()
                    }
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: provider.iconName)
                            .font(.system(size: 10.5))
                        Text(provider.shortName)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(isSelected ? Theme.accentColor.opacity(0.18) : Color.primary.opacity(0.04))
                    .foregroundColor(isSelected ? Theme.accentColor : .primary)
                    .cornerRadius(6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(isSelected ? Theme.accentColor.opacity(0.5) : Color.white.opacity(0.08), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }
    
    // MARK: - Input Section
    
    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(keyLabelTitle)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(.secondary)
                    .tracking(0.5)
                
                Spacer()
                
                switch selectedProvider {
                case .gemini:
                    Link("Get Free API Key ↗", destination: URL(string: "https://aistudio.google.com/app/apikey")!)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(Theme.accentColor)
                case .openAI:
                    Link("Get OpenAI Key ↗", destination: URL(string: "https://platform.openai.com/api-keys")!)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(Theme.accentColor)
                case .openRouter:
                    Link("Get OpenRouter Key ↗", destination: URL(string: "https://openrouter.ai/keys")!)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(Theme.accentColor)
                }
            }
            
            HStack(spacing: 6) {
                Image(systemName: "key.fill")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                
                let placeholder = keyPlaceholder
                let securePlaceholder = keySecurePlaceholder
                
                if showKey {
                    TextField(placeholder, text: $inputKey)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .onSubmit(handleSave)
                } else {
                    SecureField(securePlaceholder, text: $inputKey)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .onSubmit(handleSave)
                }
                
                Button(action: { showKey.toggle() }) {
                    Image(systemName: showKey ? "eye.slash" : "eye")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help(showKey ? "Hide Key" : "Show Key")
                
                Button(action: pasteFromClipboard) {
                    HStack(spacing: 3) {
                        Image(systemName: pasteFeedback ? "checkmark" : "doc.on.clipboard")
                        Text(pasteFeedback ? "Pasted" : "Paste")
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(pasteFeedback ? .green : .primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.08))
                    .cornerRadius(4)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.05))
            .cornerRadius(Theme.buttonCornerRadius)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.buttonCornerRadius)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
        }
    }
    
    // MARK: - Save Button
    
    private var saveButton: some View {
        Button(action: handleSave) {
            HStack(spacing: 6) {
                Image(systemName: selectedProvider.iconName)
                    .font(.system(size: 11))
                Text("Save API Key")
                    .font(.system(size: 12, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                LinearGradient(
                    colors: [Theme.accentColor, Color(red: 0.1, green: 0.45, blue: 0.9)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .foregroundColor(.white)
            .cornerRadius(Theme.buttonCornerRadius)
            .shadow(color: Theme.accentColor.opacity(0.35), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - Footer Section
    
    private var footerSection: some View {
        HStack {
            if let email = authManager.currentUser?.email {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 5, height: 5)
                    Text(email)
                        .font(.system(size: 9.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            
            Spacer()
            
            Button("Sign Out") {
                withAnimation {
                    appState.signOut()
                }
            }
            .font(.system(size: 10))
            .foregroundColor(.secondary)
            .buttonStyle(.plain)
        }
        .padding(.top, 2)
    }
    
    // MARK: - Provider Helpers

    private var headerGradientColors: [Color] {
        switch selectedProvider {
        case .gemini: return [Color.cyan.opacity(0.3), Theme.accentColor.opacity(0.2)]
        case .openAI: return [Color.green.opacity(0.3), Color.blue.opacity(0.2)]
        case .openRouter: return [Color.orange.opacity(0.3), Theme.accentColor.opacity(0.2)]
        }
    }

    private var providerAccentColor: Color {
        switch selectedProvider {
        case .gemini: return Color.cyan
        case .openAI: return Color.green
        case .openRouter: return Color.orange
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
        case .gemini: return "Paste your Gemini API key here..."
        case .openAI: return "Paste your OpenAI API key here..."
        case .openRouter: return "Paste your OpenRouter API key here..."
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
