import SwiftUI
import AppKit
import AVFoundation
import Speech

// MARK: - Shared OpenRouter Catalog

internal struct OpenRouterCatalogModel: Identifiable {
    let id: String
    let title: String
}

internal struct OpenRouterCatalogGroup: Identifiable {
    var id: String { name }
    let name: String
    let models: [OpenRouterCatalogModel]
}

internal enum OpenRouterModelCatalog {
    static let groups: [OpenRouterCatalogGroup] = [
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

    static func entry(for modelId: String) -> OpenRouterCatalogModel? {
        for group in groups {
            if let match = group.models.first(where: { $0.id == modelId }) {
                return match
            }
        }
        return nil
    }
}

// MARK: - Full-Width Preferences & BYOK Vault View

@MainActor
public struct PreferencesVaultView: View {
    private enum PreferencesTab: String, CaseIterable, Identifiable {
        case providers = "AI Providers & Models"
        case audio = "Audio & Capture"
        case account = "Account & Sync"
        case hotkeys = "Global Hotkeys"

        var id: String { rawValue }

        var iconName: String {
            switch self {
            case .providers: return "cpu"
            case .audio: return "waveform.and.mic"
            case .account: return "person.crop.circle"
            case .hotkeys: return "command"
            }
        }
    }

    private struct HotkeyEntry: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let scope: String
        let keys: String
    }

    private static let hotkeyEntries: [HotkeyEntry] = [
        HotkeyEntry(
            id: "toggle-listening",
            title: "Start / Pause / Resume Listening",
            subtitle: "Toggle active microphone and system audio capture",
            scope: "Global (Carbon) & Local",
            keys: "⌘⇧P"
        ),
        HotkeyEntry(
            id: "toggle-hud",
            title: "Show or Hide Floating HUD",
            subtitle: "Toggle the non-activating top-right floating overlay",
            scope: "Global (Carbon) & Local",
            keys: "⌘⇧H"
        ),
        HotkeyEntry(
            id: "copy-answer",
            title: "Copy Latest Answer",
            subtitle: "Copy the active AI answer directly to your clipboard",
            scope: "Session Menu / Local Monitor",
            keys: "⌘⇧C"
        ),
        HotkeyEntry(
            id: "show-main",
            title: "Show Main Window",
            subtitle: "Bring the MyCluely workspace window to the front",
            scope: "App Menu / Status Bar",
            keys: "⌘1"
        ),
        HotkeyEntry(
            id: "open-settings",
            title: "Open Settings Window",
            subtitle: "Open standalone Settings & BYOK credentials",
            scope: "App Menu / Status Bar",
            keys: "⌘,"
        ),
        HotkeyEntry(
            id: "minimize-window",
            title: "Minimize Window / Hide HUD",
            subtitle: "Minimize focused standard window or dismiss focused HUD",
            scope: "App Menu / Local Monitor",
            keys: "⌘M"
        ),
        HotkeyEntry(
            id: "close-window",
            title: "Close Window / Hide HUD",
            subtitle: "Stop capture on Main window close or hide focused HUD",
            scope: "File Menu / Local Monitor",
            keys: "⌘W"
        ),
        HotkeyEntry(
            id: "quit-app",
            title: "Quit MyCluely",
            subtitle: "Settle active session teardown and exit application",
            scope: "App Menu / Status Bar",
            keys: "⌘Q"
        )
    ]

    @ObservedObject private var appState: AppState
    @State private var selectedTab: PreferencesTab = .providers

    @State private var showGeminiApiKey: Bool = false
    @State private var showOpenAIApiKey: Bool = false
    @State private var showOpenRouterApiKey: Bool = false
    @State private var pasteFeedback: Bool = false

    @State private var geminiKeyDraft: String
    @State private var openAIKeyDraft: String
    @State private var openRouterKeyDraft: String
    @State private var openRouterModelDraft: String

    @State private var geminiKeySaveMessage: String?
    @State private var openAIKeySaveMessage: String?
    @State private var openRouterKeySaveMessage: String?
    @State private var geminiKeySaveFailed: Bool = false
    @State private var openAIKeySaveFailed: Bool = false
    @State private var openRouterKeySaveFailed: Bool = false
    @State private var verifyingProvider: AIProvider? = nil
    @State private var permissionRefreshNonce: Int = 0
    @State private var isRetryingCloudSync: Bool = false

    @State private var showDeleteAccountConfirmation: Bool = false
    @State private var isDeletingAccount: Bool = false
    @State private var accountActionError: String?

    public init(appState: AppState) {
        self.appState = appState
        self._geminiKeyDraft = State(initialValue: appState.apiKey)
        self._openAIKeyDraft = State(initialValue: appState.openAIApiKey)
        self._openRouterKeyDraft = State(initialValue: appState.openRouterApiKey)
        self._openRouterModelDraft = State(initialValue: appState.openRouterModelName)
    }

    public var body: some View {
        GeometryReader { proxy in
            let isWideLayout = proxy.size.width >= 680
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    headerBar(isWide: proxy.size.width >= 640)
                    segmentedTabBar

                    switch selectedTab {
                    case .providers:
                        providersTabContent(isWide: isWideLayout)
                    case .audio:
                        audioTabContent(isWide: isWideLayout)
                    case .account:
                        accountTabContent(isWide: isWideLayout)
                    case .hotkeys:
                        hotkeysTabContent(isWide: isWideLayout)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.surface)
        }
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

    // MARK: - Header Bar

    @ViewBuilder
    private func headerBar(isWide: Bool) -> some View {
        let titleBlock = HStack(alignment: .center, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.surfaceHigh)
                    .frame(width: 32, height: 32)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Theme.borderMedium, lineWidth: 1)
                    )
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Theme.primaryLight)
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text("Preferences & Vault")
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundColor(Theme.onSurface)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Text("Configure inference gateways, encrypted BYOK credentials, audio pipeline & shortcuts")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .lineLimit(1)
            }
        }

        let statusPill = StitchStatusPill(
            activeModePillLabel,
            color: Theme.primaryLight,
            systemImage: appState.aiProvider.iconName
        )

        if isWide {
            HStack(alignment: .center, spacing: 12) {
                titleBlock
                Spacer(minLength: 8)
                statusPill
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                titleBlock
                statusPill
            }
        }
    }

    private var activeModePillLabel: String {
        if appState.aiProvider == .openRouter {
            return "OpenRouter REST"
        }
        return appState.answeringMode == .liveStreaming ? "Cloud Live" : "Local STT"
    }

    // MARK: - 4-Tab Segmented Bar

    private var segmentedTabBar: some View {
        HStack(spacing: 4) {
            ForEach(PreferencesTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        selectedTab = tab
                    }
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: tab.iconName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(isSelected ? Theme.primaryLight : Theme.mutedText)
                        Text(tab.rawValue)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .foregroundColor(isSelected ? Theme.onSurface : Theme.onSurfaceVariant)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        isSelected ? Theme.surfaceHigh : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(isSelected ? Theme.borderMedium : Color.clear, lineWidth: 0.85)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .stitchCard(background: Theme.surfaceLow, cornerRadius: 10, borderColor: Theme.borderSubtle)
    }

    // MARK: - Tab 1: AI Providers & Models

    @ViewBuilder
    private func providersTabContent(isWide: Bool) -> some View {
        if isWide {
            HStack(alignment: .top, spacing: 12) {
                activeInferenceGatewayColumn
                    .frame(maxWidth: .infinity)
                byokCredentialVaultColumn
                    .frame(width: 306)
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                activeInferenceGatewayColumn
                byokCredentialVaultColumn
            }
        }
    }

    // MARK: Left Column — Active Inference Gateway

    private var activeInferenceGatewayColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Card Header
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.primaryLight)
                Text("Active Inference Gateway")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(Theme.onSurface)
                Spacer()
                Text(gatewayTransportLabel)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(Theme.mutedText)
            }

            // 3-Way Provider Segmented Control
            HStack(spacing: 4) {
                ForEach(AIProvider.allCases) { provider in
                    let isSelected = appState.aiProvider == provider
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            appState.aiProvider = provider
                        }
                    }) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(isSelected ? Theme.tertiaryGreen : Theme.mutedText.opacity(0.45))
                                .frame(width: 6.5, height: 6.5)
                            Text(provider.shortName)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .foregroundColor(isSelected ? Theme.onSurface : Theme.onSurfaceVariant)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            isSelected ? Theme.surfaceHigh : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(isSelected ? Theme.borderMedium : Color.clear, lineWidth: 0.85)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .stitchCard(background: Theme.surfaceLowest, cornerRadius: 9, borderColor: Theme.borderSubtle)

            // Intelligence Engine Mode Switcher
            intelligenceEngineSwitcher

            // Designated Model Cards
            designatedModelsSection

            // Answer Behavior Switches
            answerBehaviorCard
        }
        .padding(12)
        .stitchCard(background: Theme.surfaceLow, cornerRadius: 12, borderColor: Theme.borderSubtle)
    }

    private var gatewayTransportLabel: String {
        if appState.aiProvider == .openRouter {
            return "HTTPS REST · OpenRouter"
        }
        return appState.answeringMode == .liveStreaming ? "WSS Bidi · Real-time" : "Local STT + HTTPS REST"
    }

    private var intelligenceEngineSwitcher: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("INTELLIGENCE ENGINE")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.mutedText)
                    .tracking(0.6)
                Spacer()
                if appState.liveStreamingStatus.contains("Active") {
                    StitchStatusPill("Connected", color: Theme.tertiaryGreen, showDot: true)
                }
            }

            if appState.aiProvider == .openRouter {
                HStack(alignment: .top, spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Theme.warningAmber.opacity(0.14))
                            .frame(width: 28, height: 28)
                        Image(systemName: AIProvider.openRouter.iconName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Theme.warningAmber)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Local Speech + OpenRouter")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Theme.onSurface)
                            Spacer()
                            StitchStatusPill("ACTIVE", color: Theme.tertiaryGreen, showDot: true)
                        }
                        Text("On-device Apple Speech recognition paired with OpenRouter Chat Completions (\(appState.openRouterModelName)).")
                            .font(.system(size: 10.5))
                            .foregroundColor(Theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(9)
                .stitchCard(background: Theme.surfaceContainer, cornerRadius: 9, borderColor: Theme.primaryBlue.opacity(0.4))
            } else {
                HStack(spacing: 8) {
                    engineModeCard(
                        mode: .liveStreaming,
                        title: "24/7 Cloud Live",
                        subtitle: appState.aiProvider == .gemini
                            ? "Continuous raw audio stream to \(appState.geminiLiveModel)"
                            : "24 kHz bi-directional WebSocket to \(appState.openAIModelName)",
                        icon: appState.aiProvider.iconName,
                        accent: appState.aiProvider == .gemini ? Theme.primaryLight : Theme.tertiaryGreen
                    )

                    engineModeCard(
                        mode: .localSTT,
                        title: "Local STT + Fast REST",
                        subtitle: "Apple Speech STT with Gemini REST answers.",
                        icon: "cpu",
                        accent: Theme.primaryLight
                    )
                }
            }
        }
    }

    private func engineModeCard(
        mode: AnsweringMode,
        title: String,
        subtitle: String,
        icon: String,
        accent: Color
    ) -> some View {
        let isSelected = appState.answeringMode == mode
        return Button(action: {
            withAnimation(.easeInOut(duration: 0.16)) {
                appState.answeringMode = mode
            }
        }) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(isSelected ? accent : Theme.mutedText)
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 12.5))
                        .foregroundColor(isSelected ? Theme.primaryBlue : Theme.mutedText.opacity(0.5))
                }

                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8.5)
            .stitchCard(
                background: isSelected ? Theme.surfaceContainer : Theme.surfaceLowest,
                cornerRadius: 9,
                borderColor: isSelected ? Theme.primaryBlue.opacity(0.55) : Theme.borderSubtle
            )
        }
        .buttonStyle(.plain)
    }

    private var designatedModelsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("DESIGNATED MODEL ARCHITECTURE")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.mutedText)
                    .tracking(0.6)
                Spacer()
                StitchStatusPill(activeModelIdentifier, color: Theme.primaryLight)
            }

            if appState.requiredAPIKeyProvider == .gemini {
                if appState.answeringMode == .liveStreaming {
                    VStack(spacing: 6) {
                        radioModelCard(
                            modelId: "gemini-4-live",
                            badge: "WebSocket Bidi",
                            badgeColor: Theme.primaryBlue,
                            rightLabel: "Default",
                            rightColor: Theme.tertiaryGreen,
                            description: "Latest Gemini 4 Live bidirectional audio & text streaming with Google Search grounding.",
                            highlights: ["Bidi Audio/Text", "Google Search Grounding"],
                            selection: $appState.geminiLiveModel
                        )
                        radioModelCard(
                            modelId: "gemini-3.8-live-extended-thinking",
                            badge: "Extended Thinking",
                            badgeColor: Theme.secondaryViolet,
                            rightLabel: "2,048 tokens",
                            rightColor: Theme.secondaryViolet,
                            description: "Allocates a 2,048-token thinking budget for complex synthesis with Google Search grounding.",
                            highlights: ["2,048 Thinking Tokens", "Google Search Grounding"],
                            selection: $appState.geminiLiveModel
                        )
                    }
                } else {
                    VStack(spacing: 6) {
                        radioModelCard(
                            modelId: "gemini-3.8-flash",
                            badge: "REST Stream",
                            badgeColor: Theme.primaryBlue,
                            rightLabel: "Primary",
                            rightColor: Theme.tertiaryGreen,
                            description: "Primary fast REST default with zero thinking budget overhead and Google Search grounding.",
                            highlights: ["thinkingBudget: 0", "Google Search Grounding"],
                            selection: $appState.modelName
                        )
                        radioModelCard(
                            modelId: "gemini-3.8-flash-lite",
                            badge: "Low Latency",
                            badgeColor: Theme.onSurfaceVariant,
                            rightLabel: "Fastest",
                            rightColor: Theme.mutedText,
                            description: "Secondary low-latency fallback engineered for rapid, concise Q&A turns.",
                            highlights: ["Fast Fallback"],
                            selection: $appState.modelName
                        )
                        radioModelCard(
                            modelId: "gemini-3.8-pro",
                            badge: "Deep Reasoning",
                            badgeColor: Theme.secondaryViolet,
                            rightLabel: "Tertiary",
                            rightColor: Theme.secondaryViolet,
                            description: "Highest cognitive capacity for system design trade-offs, live code review, and math synthesis.",
                            highlights: ["Complex Synthesis"],
                            selection: $appState.modelName
                        )
                    }
                }
            } else if appState.requiredAPIKeyProvider == .openAI {
                VStack(spacing: 6) {
                    radioModelCard(
                        modelId: "gpt-live-1.1",
                        badge: "24 kHz Voice Default",
                        badgeColor: Theme.tertiaryGreen,
                        rightLabel: "Primary",
                        rightColor: Theme.tertiaryGreen,
                        description: "Primary 24 kHz bidirectional audio and text stream via OpenAI Live WebSocket.",
                        highlights: ["24 kHz PCM", "WebSocket Bidi"],
                        selection: $appState.openAIModelName
                    )
                    radioModelCard(
                        modelId: "gpt-realtime-2.1",
                        badge: "Realtime Fallback",
                        badgeColor: Theme.onSurfaceVariant,
                        rightLabel: "Fallback",
                        rightColor: Theme.mutedText,
                        description: "Automatic realtime fallback endpoint for uninterrupted live session continuity.",
                        highlights: ["Realtime API"],
                        selection: $appState.openAIModelName
                    )
                }
            } else {
                openRouterModelsSection
            }
        }
    }

    private var openRouterModelsSection: some View {
        let trimmedDraft = openRouterModelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let canApplyCustom = !trimmedDraft.isEmpty && trimmedDraft != appState.openRouterModelName

        return VStack(alignment: .leading, spacing: 8) {
            radioModelCard(
                modelId: "openrouter/auto",
                badge: "Auto Router",
                badgeColor: Theme.primaryBlue,
                rightLabel: "Default",
                rightColor: Theme.tertiaryGreen,
                description: "Automatically selects the strongest available OpenRouter model for each question.",
                highlights: ["Dynamic Routing"],
                selection: $appState.openRouterModelName
            )
            radioModelCard(
                modelId: "anthropic/claude-3.7-sonnet",
                badge: "Anthropic",
                badgeColor: Theme.secondaryViolet,
                rightLabel: "Reasoning",
                rightColor: Theme.secondaryViolet,
                description: "High-precision technical reasoning and crisp structured engineering answers.",
                highlights: ["Code & Architecture"],
                selection: $appState.openRouterModelName
            )
            radioModelCard(
                modelId: "openai/gpt-4.1-mini",
                badge: "OpenAI",
                badgeColor: Theme.tertiaryGreen,
                rightLabel: "Ultra-Fast",
                rightColor: Theme.tertiaryGreen,
                description: "Low-latency compact synthesis ideal for rapid interview and meeting follow-ups.",
                highlights: ["Fast Turnaround"],
                selection: $appState.openRouterModelName
            )

            // Grouped Model Picker + Custom Model ID
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("FULL MODEL CATALOG & CUSTOM ID")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Theme.mutedText)
                        .tracking(0.5)
                    Spacer()
                    Link("Browse Models ↗", destination: URL(string: "https://openrouter.ai/models")!)
                        .font(.system(size: 10.5, weight: .medium))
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
                    HStack(spacing: 8) {
                        Image(systemName: "cpu")
                            .font(.system(size: 11.5))
                            .foregroundColor(Theme.primaryLight)
                        Text("\(OpenRouterModelCatalog.entry(for: appState.openRouterModelName)?.title ?? "Custom Model") · \(appState.openRouterModelName)")
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundColor(Theme.onSurface)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(Theme.mutedText)
                    }
                }
                .menuStyle(.borderlessButton)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .stitchCard(background: Theme.surfaceContainer, cornerRadius: 8, borderColor: Theme.borderMedium)

                HStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.mutedText)

                    TextField("Custom model ID (e.g. perplexity/sonar-pro)", text: $openRouterModelDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Theme.onSurface)
                        .onSubmit {
                            applyCustomOpenRouterModel()
                        }
                        .accessibilityLabel("Custom OpenRouter Model ID")

                    Button(action: applyCustomOpenRouterModel) {
                        Text("Apply")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(canApplyCustom ? .white : Theme.mutedText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4.5)
                            .background(
                                canApplyCustom ? Theme.primaryBlue : Theme.surfaceHigh,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canApplyCustom)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .stitchCard(background: Theme.surfaceLowest, cornerRadius: 8, borderColor: Theme.borderSubtle)
            }
            .padding(11)
            .stitchCard(background: Theme.surfaceLowest.opacity(0.65), cornerRadius: 10, borderColor: Theme.borderSubtle)
        }
    }

    private func radioModelCard(
        modelId: String,
        badge: String,
        badgeColor: Color,
        rightLabel: String,
        rightColor: Color,
        description: String,
        highlights: [String],
        selection: Binding<String>
    ) -> some View {
        let isSelected = selection.wrappedValue == modelId
        return Button(action: {
            withAnimation(.easeInOut(duration: 0.16)) {
                selection.wrappedValue = modelId
                if selection.wrappedValue == appState.openRouterModelName {
                    openRouterModelDraft = modelId
                }
            }
        }) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    Circle()
                        .stroke(isSelected ? Theme.primaryLight : Theme.mutedText.opacity(0.6), lineWidth: 1.6)
                        .frame(width: 16, height: 16)
                    if isSelected {
                        Circle()
                            .fill(Theme.primaryLight)
                            .frame(width: 8, height: 8)
                    }
                }
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 3.5) {
                    let badgePill = Text(badge)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(badgeColor == Theme.primaryBlue ? Theme.primaryLight : badgeColor)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(
                            (badgeColor == Theme.primaryBlue ? Theme.primaryBlue : badgeColor).opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke((badgeColor == Theme.primaryBlue ? Theme.primaryBlue : badgeColor).opacity(0.28), lineWidth: 0.75)
                        )
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    let rightTag = Text(rightLabel)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(rightColor)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            Text(modelId)
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundColor(Theme.onSurface)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)

                            badgePill

                            Spacer(minLength: 4)

                            rightTag
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(modelId)
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundColor(Theme.onSurface)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)

                            HStack(spacing: 6) {
                                badgePill
                                Spacer(minLength: 4)
                                rightTag
                            }
                        }
                    }

                    Text(description)
                        .font(.system(size: 10.5))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)

                    if isSelected && !highlights.isEmpty {
                        HStack(spacing: 10) {
                            ForEach(highlights, id: \.self) { item in
                                HStack(spacing: 3.5) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 9.5))
                                        .foregroundColor(Theme.tertiaryGreen)
                                    Text(item)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundColor(Theme.mutedText)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }
            }
            .padding(9)
            .stitchCard(
                background: isSelected ? Theme.surfaceContainer : Theme.surfaceLowest.opacity(0.75),
                cornerRadius: 10,
                borderColor: isSelected ? Theme.primaryBlue.opacity(0.55) : Theme.borderSubtle
            )
        }
        .buttonStyle(.plain)
    }

    private var answerBehaviorCard: some View {
        let isCloudLive = appState.answeringMode == .liveStreaming && appState.aiProvider != .openRouter
        return VStack(spacing: 7) {
            Toggle(isOn: $appState.autoAnswer) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Auto-generate answers")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                    Text(isCloudLive
                         ? "Cloud Live streams answers automatically in real time"
                         : "Instantly fetches an answer when a question is detected")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .lineLimit(1)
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
                VStack(alignment: .leading, spacing: 1) {
                    Text("Speak answers aloud")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                    Text("Low-latency voice audio playback (headphones recommended)")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .lineLimit(1)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Theme.tertiaryGreen)
        }
        .padding(9)
        .stitchCard(background: Theme.surfaceLowest, cornerRadius: 10, borderColor: Theme.borderSubtle)
    }

    // MARK: Right Column — BYOK Credential Vault

    private var byokCredentialVaultColumn: some View {
        let provider = appState.aiProvider
        let isFirebase = appState.authManager.isFirebaseConfigured
        let hasKey = hasSavedKey(for: provider)
        let isDirty = activeDraft(for: provider).trimmingCharacters(in: .whitespacesAndNewlines) != savedKey(for: provider)

        return VStack(alignment: .leading, spacing: 10) {
            // Vault Header
            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.tertiaryGreen)
                Text("BYOK Credential Vault")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(Theme.onSurface)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                Spacer(minLength: 4)
                StitchStatusPill("Ephemeral RAM", color: Theme.onSurfaceVariant)
            }

            // Compact 2-Line Cryptographic Summary
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(isFirebase ? Theme.tertiaryGreen : Theme.primaryLight)
                        .frame(width: 6, height: 6)
                    Text("Storage: \(isFirebase ? "Cloud Firestore" : "Local Encrypted Session")")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(Theme.onSurface)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(hasKey ? "Sealed" : "Not Set")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(hasKey ? Theme.tertiaryGreen : Theme.warningAmber)
                }

                Text("Cipher: AES-GCM-256 / HKDF-SHA256 · Zero macOS Keychain linkage")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(9)
            .stitchCard(background: Theme.surfaceLowest, cornerRadius: 9, borderColor: Theme.borderSubtle)

            // Active Provider Key Input
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(providerKeyTitle(provider))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                    Spacer()
                    Link(providerGetKeyLabel(provider), destination: URL(string: providerKeyURL(provider))!)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Theme.primaryLight)
                }

                HStack(spacing: 6) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.primaryLight)

                    if showKeyBinding(for: provider).wrappedValue {
                        TextField(providerPlaceholder(provider), text: draftBinding(for: provider))
                            .textFieldStyle(.plain)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Theme.onSurface)
                            .onSubmit { saveKey(for: provider) }
                            .accessibilityLabel("\(provider.shortName) API key")
                    } else {
                        SecureField(providerPlaceholder(provider), text: draftBinding(for: provider))
                            .textFieldStyle(.plain)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Theme.onSurface)
                            .onSubmit { saveKey(for: provider) }
                            .accessibilityLabel("\(provider.shortName) API key")
                    }

                    Button(action: { showKeyBinding(for: provider).wrappedValue.toggle() }) {
                        Image(systemName: showKeyBinding(for: provider).wrappedValue ? "eye.slash" : "eye")
                            .font(.system(size: 11.5))
                            .foregroundColor(Theme.onSurfaceVariant)
                            .frame(width: 24, height: 24)
                            .background(Theme.surfaceContainer, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(showKeyBinding(for: provider).wrappedValue ? "Hide Key" : "Show Key")

                    Button(action: { pasteKey(for: provider) }) {
                        HStack(spacing: 3) {
                            Image(systemName: pasteFeedback ? "checkmark" : "doc.on.clipboard")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(pasteFeedback ? "Pasted" : "Paste")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundColor(pasteFeedback ? Theme.tertiaryGreen : Theme.onSurface)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4.5)
                        .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7.5)
                .stitchCard(
                    background: Theme.surfaceLowest,
                    cornerRadius: 9,
                    borderColor: isDirty ? Theme.primaryBlue.opacity(0.65) : Theme.borderMedium
                )

                HStack(spacing: 6) {
                    if hasKey && !isDirty {
                        Button(action: { clearKey(for: provider) }) {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(Theme.errorCoral)
                                .frame(width: 26, height: 26)
                                .stitchCard(background: Theme.surfaceLowest, cornerRadius: 7, borderColor: Theme.errorCoral.opacity(0.28))
                        }
                        .buttonStyle(.plain)
                        .help("Remove saved \(provider.shortName) API key.")
                    }

                    Spacer(minLength: 4)

                    let draftNonEmpty = !activeDraft(for: provider).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    let isVerifying = verifyingProvider == provider
                    Button(action: { verifyKey(for: provider) }) {
                        HStack(spacing: 4.5) {
                            if isVerifying {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "checkmark.circle")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            Text(isVerifying ? "Testing…" : "Test Key")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundColor(draftNonEmpty ? Theme.onSurface : Theme.mutedText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5.5)
                        .stitchCard(
                            background: Theme.surfaceHigh,
                            cornerRadius: 7,
                            borderColor: draftNonEmpty ? Theme.borderMedium : Theme.borderSubtle
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!draftNonEmpty || verifyingProvider != nil)
                    .help("Verify this API key directly against \(provider.shortName).")

                    Button(action: { saveKey(for: provider) }) {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 10.5))
                            Text("Save Key")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundColor(isDirty ? .white : Theme.mutedText)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                        .background(
                            isDirty ? Theme.primaryBlue : Theme.surfaceHigh,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!isDirty)
                }
            }

            // Live Feedback / Verification Status Banner
            vaultFeedbackBanner(for: provider, hasKey: hasKey, isDirty: isDirty)

            // Cloud sync failure callout when Firebase sync fails
            if isFirebase, case .failed(let syncErr) = appState.authManager.cloudSyncState {
                HStack(alignment: .center, spacing: 7) {
                    Image(systemName: "icloud.slash")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.warningAmber)
                    Text("Cloud sync failed: \(syncErr)")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.warningAmber)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button(isRetryingCloudSync ? "…" : "Retry") {
                        retryCloudSync()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Theme.primaryBlue, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .disabled(isRetryingCloudSync || appState.authManager.isDeletingAccount)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(Theme.warningAmber.opacity(0.11), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Theme.warningAmber.opacity(0.32), lineWidth: 0.85)
                )
            }

            // Compact Status Rows for Other Providers
            VStack(spacing: 6) {
                ForEach(AIProvider.allCases.filter { $0 != provider }) { otherProvider in
                    let configured = hasSavedKey(for: otherProvider)
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            appState.aiProvider = otherProvider
                        }
                    }) {
                        HStack(spacing: 8) {
                            Image(systemName: otherProvider.iconName)
                                .font(.system(size: 11))
                                .foregroundColor(Theme.mutedText)
                                .frame(width: 16)
                            Text("\(otherProvider.shortName) API Key")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Theme.onSurface)
                            Spacer()
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(configured ? Theme.tertiaryGreen : Theme.mutedText.opacity(0.5))
                                    .frame(width: 6, height: 6)
                                Text(configured ? "Configured" : "Not set")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundColor(configured ? Theme.tertiaryGreen : Theme.mutedText)
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(Theme.mutedText)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6.5)
                        .stitchCard(background: Theme.surfaceLowest, cornerRadius: 8, borderColor: Theme.borderSubtle)
                    }
                    .buttonStyle(.plain)
                    .help("Switch to \(otherProvider.shortName) to configure its API key")
                }
            }
        }
        .padding(12)
        .stitchCard(background: Theme.surfaceLow, cornerRadius: 12, borderColor: Theme.borderSubtle)
    }

    @ViewBuilder
    private func vaultFeedbackBanner(for provider: AIProvider, hasKey: Bool, isDirty: Bool) -> some View {
        let message = saveMessage(for: provider)
        let failed = saveFailed(for: provider)

        if let message {
            HStack(spacing: 7) {
                Image(systemName: failed ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                    .font(.system(size: 12))
                    .foregroundColor(failed ? Theme.errorCoral : Theme.tertiaryGreen)
                Text(message)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(failed ? Theme.errorCoral : Theme.tertiaryGreen)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .background(
                (failed ? Theme.errorRed : Theme.tertiaryGreen).opacity(0.13),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke((failed ? Theme.errorRed : Theme.tertiaryGreen).opacity(0.35), lineWidth: 0.85)
            )
        } else if hasKey && !isDirty {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 12))
                    .foregroundColor(Theme.tertiaryGreen)
                Text("Saved & Sealed · AES-GCM-256")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(Theme.tertiaryGreen)
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .background(
                Theme.tertiaryGreen.opacity(0.12),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Theme.tertiaryGreen.opacity(0.32), lineWidth: 0.85)
            )
        }
    }

    // MARK: - Tab 2: Audio & Capture

    @ViewBuilder
    private func audioTabContent(isWide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // Audio Source Cards
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform.and.mic")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Theme.tertiaryGreen)
                        Text("Audio Capture Source")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Theme.onSurface)
                    }
                    Spacer()
                    StitchStatusPill("16 kHz Mono Float32", color: Theme.tertiaryGreen)
                }

                let cards = ForEach(AudioSourceType.allCases) { source in
                    audioSourceCard(source)
                }

                if isWide {
                    HStack(spacing: 10) { cards }
                } else {
                    VStack(spacing: 8) { cards }
                }
            }
            .padding(16)
            .stitchCard(background: Theme.surfaceLow, cornerRadius: 14, borderColor: Theme.borderSubtle)

            // Pipeline Summary + Privacy Permissions
            if isWide {
                HStack(alignment: .top, spacing: 14) {
                    audioPipelineSummaryCard
                        .frame(maxWidth: .infinity)
                    privacyPermissionsCard
                        .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 14) {
                    audioPipelineSummaryCard
                    privacyPermissionsCard
                }
            }
        }
    }

    private func audioSourceCard(_ source: AudioSourceType) -> some View {
        let isSelected = appState.audioSource == source
        let description: String
        switch source {
        case .microphone:
            description = "Captures your microphone via AVAudioEngine hardware input tap."
        case .systemAudio:
            description = "Driverless desktop audio capture via macOS ScreenCaptureKit."
        case .both:
            description = "Unity-gain 16 kHz mix of system call audio and your microphone."
        }

        return Button(action: {
            withAnimation(.easeInOut(duration: 0.16)) {
                appState.audioSource = source
            }
        }) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? Theme.primaryBlue.opacity(0.2) : Theme.surfaceHigh)
                            .frame(width: 30, height: 30)
                        Image(systemName: source.iconName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(isSelected ? Theme.primaryLight : Theme.mutedText)
                    }
                    Spacer()
                    Circle()
                        .fill(isSelected ? Theme.tertiaryGreen : Theme.surfaceHighest)
                        .frame(width: 8, height: 8)
                }

                Text(source.rawValue)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.onSurface)

                Text(description)
                    .font(.system(size: 11))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .stitchCard(
                background: isSelected ? Theme.surfaceContainer : Theme.surfaceLowest,
                cornerRadius: 11,
                borderColor: isSelected ? Theme.primaryBlue.opacity(0.55) : Theme.borderSubtle
            )
        }
        .buttonStyle(.plain)
    }

    private var audioPipelineSummaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "cpu.fill")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.primaryLight)
                Text("Native Audio Pipeline")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(Theme.onSurface)
                Spacer()
                StitchStatusPill(appState.isListening ? (appState.isPaused ? "PAUSED" : "CAPTURING") : "STANDBY",
                                 color: appState.isListening ? (appState.isPaused ? Theme.warningAmber : Theme.tertiaryGreen) : Theme.mutedText,
                                 showDot: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("16 kHz Mono Float32 · ScreenCaptureKit + AVAudioEngine")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.primaryLight)
                Text("Real-time sample-rate conversion and unity-gain dual-stream mixing run entirely in-process with zero kernel extensions or virtual loopback drivers.")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(11)
            .stitchCard(background: Theme.surfaceLowest, cornerRadius: 10, borderColor: Theme.borderSubtle)

            StitchAudioRMSMeter(
                level: appState.audioLevel,
                isListening: appState.isListening,
                isPaused: appState.isPaused
            )
        }
        .padding(16)
        .stitchCard(background: Theme.surfaceLow, cornerRadius: 14, borderColor: Theme.borderSubtle)
    }

    private var privacyPermissionsCard: some View {
        let _ = permissionRefreshNonce
        let micStatus = permissionBadge(for: AVCaptureDevice.authorizationStatus(for: .audio))
        let screenGranted = SystemAudioCapture.hasScreenRecordingPermission()
        let screenStatus: (label: String, color: Color) = screenGranted
            ? ("Granted", Theme.tertiaryGreen)
            : ("Needs Access", Theme.warningAmber)
        let speechAuth = SFSpeechRecognizer.authorizationStatus()
        let speechStatus = speechPermissionBadge(auth: speechAuth, onDeviceReady: SpeechTranscriber.shared.isOnDeviceRecognitionAvailable)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.secondaryViolet)
                Text("macOS Privacy Settings")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(Theme.onSurface)
                Spacer()
                Button(action: { permissionRefreshNonce &+= 1 }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Refresh")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundColor(Theme.onSurfaceVariant)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .stitchCard(background: Theme.surfaceContainer, cornerRadius: 6, borderColor: Theme.borderSubtle)
                }
                .buttonStyle(.plain)
                .help("Re-check macOS TCC permission states.")
            }

            privacyRow(
                title: "Microphone",
                subtitle: "Required for Microphone and System + Mic capture",
                icon: "mic.fill",
                statusLabel: micStatus.label,
                statusColor: micStatus.color,
                anchor: "Privacy_Microphone"
            )
            privacyRow(
                title: "Screen & System Audio Recording",
                subtitle: "Required for driverless ScreenCaptureKit system audio",
                icon: "speaker.wave.2.fill",
                statusLabel: screenStatus.label,
                statusColor: screenStatus.color,
                anchor: "Privacy_ScreenCapture"
            )
            privacyRow(
                title: "Speech Recognition",
                subtitle: "Required for on-device Local STT and OpenRouter modes",
                icon: "waveform",
                statusLabel: speechStatus.label,
                statusColor: speechStatus.color,
                anchor: "Privacy_SpeechRecognition"
            )
        }
        .padding(16)
        .stitchCard(background: Theme.surfaceLow, cornerRadius: 14, borderColor: Theme.borderSubtle)
    }

    private func permissionBadge(for status: AVAuthorizationStatus) -> (label: String, color: Color) {
        switch status {
        case .authorized: return ("Granted", Theme.tertiaryGreen)
        case .notDetermined: return ("Not Asked", Theme.mutedText)
        case .denied, .restricted: return ("Denied", Theme.errorCoral)
        @unknown default: return ("Unknown", Theme.mutedText)
        }
    }

    private func speechPermissionBadge(auth: SFSpeechRecognizerAuthorizationStatus, onDeviceReady: Bool) -> (label: String, color: Color) {
        switch auth {
        case .authorized:
            return onDeviceReady ? ("On-Device Ready", Theme.tertiaryGreen) : ("Offline Pack Missing", Theme.warningAmber)
        case .notDetermined:
            return ("Not Asked", Theme.mutedText)
        case .denied, .restricted:
            return ("Denied", Theme.errorCoral)
        @unknown default:
            return ("Unknown", Theme.mutedText)
        }
    }

    private func privacyRow(
        title: String,
        subtitle: String,
        icon: String,
        statusLabel: String,
        statusColor: Color,
        anchor: String
    ) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.surfaceContainer)
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundColor(Theme.primaryLight)
            }

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                        .lineLimit(1)
                    StitchStatusPill(statusLabel, color: statusColor, showDot: true)
                }
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            Button(action: { openPrivacyPane(anchor: anchor) }) {
                HStack(spacing: 4) {
                    Text("Open")
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Theme.onSurface)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(Theme.borderMedium, lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .stitchCard(background: Theme.surfaceLowest, cornerRadius: 10, borderColor: Theme.borderSubtle)
    }

    private func openPrivacyPane(anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Tab 3: Account & Sync

    @ViewBuilder
    private func accountTabContent(isWide: Bool) -> some View {
        if isWide {
            HStack(alignment: .top, spacing: 14) {
                accountProfileCard
                    .frame(maxWidth: .infinity)
                cloudSyncStatusCard
                    .frame(maxWidth: .infinity)
            }
        } else {
            VStack(spacing: 14) {
                accountProfileCard
                cloudSyncStatusCard
            }
        }
    }

    private var accountProfileCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 14))
                        .foregroundColor(Theme.primaryLight)
                    Text("User Profile & Session")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                }
                Spacer()
                StitchStatusPill(appState.isAuthenticated ? "Session Active" : "Signed Out",
                                 color: appState.isAuthenticated ? Theme.tertiaryGreen : Theme.mutedText,
                                 showDot: true)
            }

            if let user = appState.currentUser {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(user.authProvider == .google ? Color.white : Theme.primaryBlue.opacity(0.22))
                            .frame(width: 44, height: 44)
                            .overlay(
                                Circle().stroke(Theme.borderMedium, lineWidth: 1)
                            )

                        if user.authProvider == .google {
                            GoogleLogoView(size: 22)
                        } else {
                            Text(String(user.displayName.prefix(1)).uppercased())
                                .font(.system(size: 17, weight: .bold))
                                .foregroundColor(Theme.primaryLight)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(user.displayName)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(Theme.onSurface)
                                .lineLimit(1)

                            StitchStatusPill(user.authProvider.rawValue,
                                             color: user.authProvider == .google ? Theme.primaryLight : Theme.secondaryViolet,
                                             systemImage: user.authProvider.iconName)
                        }

                        Text(user.email)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(Theme.onSurfaceVariant)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(12)
                .stitchCard(background: Theme.surfaceContainer, cornerRadius: 11, borderColor: Theme.borderSubtle)

                if let accountActionError {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.errorCoral)
                        Text(accountActionError)
                            .font(.system(size: 11))
                            .foregroundColor(Theme.errorCoral)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.errorRed.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                HStack(spacing: 10) {
                    Button(action: {
                        guard !isDeletingAccount, !appState.authManager.isDeletingAccount else { return }
                        Task { @MainActor in
                            await appState.signOutAsync()
                        }
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "rectangle.portrait.and.arrow.right")
                                .font(.system(size: 11.5))
                            Text("Sign Out")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundColor(Theme.onSurface)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8.5)
                        .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Theme.borderMedium, lineWidth: 0.85)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isDeletingAccount || appState.authManager.isDeletingAccount)

                    Button(action: {
                        accountActionError = nil
                        showDeleteAccountConfirmation = true
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5))
                            Text(isDeletingAccount ? "Deleting…" : "Delete Account")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundColor(Theme.errorCoral)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8.5)
                        .background(Theme.errorRed.opacity(0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Theme.errorRed.opacity(0.35), lineWidth: 0.85)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isDeletingAccount || appState.authManager.isDeletingAccount)
                }
            } else {
                Text("Sign in to view account details and encrypted vault sync status.")
                    .font(.system(size: 12))
                    .foregroundColor(Theme.onSurfaceVariant)
            }
        }
        .padding(16)
        .stitchCard(background: Theme.surfaceLow, cornerRadius: 14, borderColor: Theme.borderSubtle)
    }

    private var cloudSyncStatusCard: some View {
        let isFirebase = appState.authManager.isFirebaseConfigured
        let syncDisplay = cloudSyncDisplayInfo(isFirebase: isFirebase)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: isFirebase ? "icloud.fill" : "internaldrive.fill")
                        .font(.system(size: 13.5))
                        .foregroundColor(Theme.secondaryViolet)
                    Text("Encrypted Sync & Storage")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                }
                Spacer()
                StitchStatusPill(syncDisplay.pillLabel, color: syncDisplay.pillColor, showDot: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                syncInfoRow(
                    label: "STORAGE BACKEND",
                    value: isFirebase ? "Cloud Firestore (mycluely-store)" : "Encrypted Local Session Store",
                    accent: isFirebase ? Theme.tertiaryGreen : Theme.primaryLight
                )
                if isFirebase {
                    syncInfoRow(
                        label: "SYNC STATUS",
                        value: syncDisplay.detail,
                        accent: syncDisplay.pillColor
                    )
                }
                syncInfoRow(
                    label: "CIPHER SUITE",
                    value: "AES-GCM-256 · HKDF-SHA256",
                    accent: Theme.secondaryViolet
                )
                syncInfoRow(
                    label: "TRANSCRIPT & Q&A HISTORY",
                    value: "RAM-only (max 30 items, never written to disk)",
                    accent: Theme.onSurfaceVariant
                )
                syncInfoRow(
                    label: "MACOS KEYCHAIN",
                    value: "Zero Security.framework / SecItem linkage",
                    accent: Theme.tertiaryGreen
                )
            }
            .padding(12)
            .stitchCard(background: Theme.surfaceLowest, cornerRadius: 11, borderColor: Theme.borderSubtle)

            if isFirebase {
                HStack {
                    Spacer()
                    Button(action: retryCloudSync) {
                        HStack(spacing: 5) {
                            if isRetryingCloudSync {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            Text(isRetryingCloudSync ? "Syncing…" : "Sync Now")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(Theme.onSurface)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .stitchCard(background: Theme.surfaceHigh, cornerRadius: 7, borderColor: Theme.borderMedium)
                    }
                    .buttonStyle(.plain)
                    .disabled(isRetryingCloudSync || appState.authManager.isDeletingAccount)
                }
            }
        }
        .padding(16)
        .stitchCard(background: Theme.surfaceLow, cornerRadius: 14, borderColor: Theme.borderSubtle)
    }

    private func cloudSyncDisplayInfo(isFirebase: Bool) -> (pillLabel: String, pillColor: Color, detail: String) {
        guard isFirebase else {
            return ("Local Only", Theme.primaryLight, "Stored in encrypted local preferences.")
        }
        switch appState.authManager.cloudSyncState {
        case .idle:
            return ("Firebase Ready", Theme.tertiaryGreen, "Connected to Firebase Firestore.")
        case .syncing:
            return ("Syncing…", Theme.primaryLight, "Uploading encrypted settings and keys…")
        case .synced(let date):
            return ("Synced", Theme.tertiaryGreen, "Last synced at \(date.formatted(date: .omitted, time: .shortened))")
        case .failed(let message):
            return ("Sync Failed", Theme.warningAmber, message)
        }
    }

    private func syncInfoRow(label: String, value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundColor(Theme.mutedText)
                .tracking(0.5)
            Text(value)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundColor(accent)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Tab 4: Global Hotkeys

    private func hotkeysTabContent(isWide: Bool) -> some View {
        let columns = isWide
            ? [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
            : [GridItem(.flexible())]

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "command")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.primaryLight)
                    Text("Global & Window Hotkeys")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                }
                Spacer()
                StitchStatusPill("\(Self.hotkeyEntries.count) Active Bindings", color: Theme.primaryLight)
            }

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Self.hotkeyEntries) { entry in
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(Theme.onSurface)
                            Text(entry.subtitle)
                                .font(.system(size: 10.5))
                                .foregroundColor(Theme.onSurfaceVariant)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(entry.scope)
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundColor(Theme.mutedText)
                        }
                        Spacer(minLength: 8)
                        StitchKeycapBadge(entry.keys)
                    }
                    .padding(12)
                    .stitchCard(background: Theme.surfaceContainer, cornerRadius: 11, borderColor: Theme.borderSubtle)
                }
            }
        }
        .padding(16)
        .stitchCard(background: Theme.surfaceLow, cornerRadius: 14, borderColor: Theme.borderSubtle)
    }

    // MARK: - Helpers & Actions

    private var activeModelIdentifier: String {
        switch appState.requiredAPIKeyProvider {
        case .gemini:
            return appState.answeringMode == .liveStreaming ? appState.geminiLiveModel : appState.modelName
        case .openAI:
            return appState.openAIModelName
        case .openRouter:
            return appState.openRouterModelName
        }
    }

    private func hasSavedKey(for provider: AIProvider) -> Bool {
        !savedKey(for: provider).isEmpty
    }

    private func savedKey(for provider: AIProvider) -> String {
        switch provider {
        case .gemini: return appState.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        case .openAI: return appState.openAIApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        case .openRouter: return appState.openRouterApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func activeDraft(for provider: AIProvider) -> String {
        switch provider {
        case .gemini: return geminiKeyDraft
        case .openAI: return openAIKeyDraft
        case .openRouter: return openRouterKeyDraft
        }
    }

    private func draftBinding(for provider: AIProvider) -> Binding<String> {
        switch provider {
        case .gemini: return $geminiKeyDraft
        case .openAI: return $openAIKeyDraft
        case .openRouter: return $openRouterKeyDraft
        }
    }

    private func showKeyBinding(for provider: AIProvider) -> Binding<Bool> {
        switch provider {
        case .gemini: return $showGeminiApiKey
        case .openAI: return $showOpenAIApiKey
        case .openRouter: return $showOpenRouterApiKey
        }
    }

    private func saveMessage(for provider: AIProvider) -> String? {
        switch provider {
        case .gemini: return geminiKeySaveMessage
        case .openAI: return openAIKeySaveMessage
        case .openRouter: return openRouterKeySaveMessage
        }
    }

    private func saveFailed(for provider: AIProvider) -> Bool {
        switch provider {
        case .gemini: return geminiKeySaveFailed
        case .openAI: return openAIKeySaveFailed
        case .openRouter: return openRouterKeySaveFailed
        }
    }

    private func providerKeyTitle(_ provider: AIProvider) -> String {
        switch provider {
        case .gemini: return "Google Gemini API Key"
        case .openAI: return "OpenAI API Key"
        case .openRouter: return "OpenRouter API Key"
        }
    }

    private func providerGetKeyLabel(_ provider: AIProvider) -> String {
        switch provider {
        case .gemini: return "Google AI Studio ↗"
        case .openAI: return "OpenAI Platform ↗"
        case .openRouter: return "OpenRouter Keys ↗"
        }
    }

    private func providerKeyURL(_ provider: AIProvider) -> String {
        switch provider {
        case .gemini: return "https://aistudio.google.com/app/apikey"
        case .openAI: return "https://platform.openai.com/api-keys"
        case .openRouter: return "https://openrouter.ai/keys"
        }
    }

    private func providerPlaceholder(_ provider: AIProvider) -> String {
        switch provider {
        case .gemini: return "AIzaSy..."
        case .openAI: return "sk-..."
        case .openRouter: return "sk-or-v1-..."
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

    private func pasteKey(for provider: AIProvider) {
        guard let str = NSPasteboard.general.string(forType: .string) else { return }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        draftBinding(for: provider).wrappedValue = trimmed
        withAnimation { pasteFeedback = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            withAnimation { pasteFeedback = false }
        }
    }

    private func saveKey(for provider: AIProvider) {
        let trimmed = activeDraft(for: provider).trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            switch provider {
            case .gemini:
                try appState.authManager.saveGeminiApiKey(trimmed)
                appState.apiKey = trimmed
                geminiKeyDraft = trimmed
                geminiKeySaveFailed = false
                geminiKeySaveMessage = trimmed.isEmpty ? "Key removed." : "Saved & Sealed · AES-GCM-256"
            case .openAI:
                try appState.authManager.saveOpenAIApiKey(trimmed)
                appState.openAIApiKey = trimmed
                openAIKeyDraft = trimmed
                openAIKeySaveFailed = false
                openAIKeySaveMessage = trimmed.isEmpty ? "Key removed." : "Saved & Sealed · AES-GCM-256"
            case .openRouter:
                try appState.authManager.saveOpenRouterApiKey(trimmed)
                appState.openRouterApiKey = trimmed
                openRouterKeyDraft = trimmed
                openRouterKeySaveFailed = false
                openRouterKeySaveMessage = trimmed.isEmpty ? "Key removed." : "Saved & Sealed · AES-GCM-256"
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

    private func clearKey(for provider: AIProvider) {
        draftBinding(for: provider).wrappedValue = ""
        saveKey(for: provider)
    }

    private func verifyKey(for provider: AIProvider) {
        let trimmed = activeDraft(for: provider).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, verifyingProvider == nil else { return }
        verifyingProvider = provider
        let verificationProvider: APIKeyVerificationProvider
        switch provider {
        case .gemini: verificationProvider = .gemini
        case .openAI: verificationProvider = .openAI
        case .openRouter: verificationProvider = .openRouter
        }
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

    private func retryCloudSync() {
        guard !isRetryingCloudSync, !appState.authManager.isDeletingAccount else { return }
        isRetryingCloudSync = true
        Task { @MainActor in
            defer { isRetryingCloudSync = false }
            await appState.authManager.retryCloudSync()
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
            } catch {
                accountActionError = error.localizedDescription
            }
        }
    }
}
