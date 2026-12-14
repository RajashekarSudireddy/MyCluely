import SwiftUI

@MainActor
public struct FloatingHUDShowcaseView: View {
    @ObservedObject private var appState: AppState
    @ObservedObject private var session: ListeningSessionController
    private let onToggleHUD: () -> Void

    public init(
        appState: AppState,
        session: ListeningSessionController,
        onToggleHUD: @escaping () -> Void
    ) {
        self.appState = appState
        self.session = session
        self.onToggleHUD = onToggleHUD
    }

    public var body: some View {
        GeometryReader { proxy in
            let isWideLayout = proxy.size.width >= 760
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    headerSection(isWideLayout: isWideLayout)

                    if isWideLayout {
                        HStack(alignment: .top, spacing: 12) {
                            previewCanvas
                                .frame(maxWidth: .infinity)
                            controlsRail
                                .frame(width: 282)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            previewCanvas
                            controlsRail
                        }
                    }

                    architectureCards(isWideLayout: isWideLayout)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.surface)
        }
    }

    // MARK: - Top Header

    @ViewBuilder
    private func headerSection(isWideLayout: Bool) -> some View {
        if isWideLayout {
            HStack(alignment: .center, spacing: 12) {
                headerCopy
                    .frame(maxWidth: .infinity, alignment: .leading)
                headerActions
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                headerCopy
                headerActions
            }
        }
    }

    private var headerCopy: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Floating HUD Window & Overlay")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(Theme.onSurface)

            Text("Translucent floating NSPanel calibrated for zero-distraction live answers over full-screen workspaces.")
                .font(.system(size: 11.5))
                .foregroundColor(Theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var headerActions: some View {
        HStack(spacing: 8) {
            if appState.hudExcludeFromScreenShare {
                StitchStatusPill("Stealth Overlay Active", color: Theme.tertiaryGreen, systemImage: "checkmark.shield.fill")
            } else {
                StitchStatusPill("Visible in Screen Share", color: Theme.warningAmber, systemImage: "eye")
            }

            Button(action: onToggleHUD) {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.on.rectangle")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("Summon / Hide HUD")
                        .font(.system(size: 11.5, weight: .semibold))
                    StitchKeycapBadge("⌘⇧H")
                }
                .foregroundColor(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(Theme.primaryBlue, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Toggle the live floating HUD panel (⌘⇧H).")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: - Live Preview Canvas

    private var previewCanvas: some View {
        ZStack(alignment: .topLeading) {
            // Flat dark desktop + IDE backdrop to demonstrate translucency
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.surfaceLowest)

            simulatedHostBackdrop
                .padding(12)

            // Foreground HUD previews — offset cleanly below backdrop title bar
            VStack(alignment: previewAlignment, spacing: 10) {
                pillModePreview
                fullHUDPreview
                Spacer(minLength: 4)
                showcaseFooterBar
            }
            .padding(.top, 38)
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, minHeight: 344, alignment: .topTrailing)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.borderMedium, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var previewAlignment: HorizontalAlignment {
        switch appState.hudAnchorPosition {
        case .topRight: return .trailing
        case .topCenter: return .center
        case .floatingFree: return .leading
        }
    }

    private var simulatedHostBackdrop: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 10.5))
                    .foregroundColor(Theme.mutedText.opacity(0.7))
                Text("ListeningSessionController.swift — Host Workspace Backdrop")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(Theme.mutedText.opacity(0.65))
                    .lineLimit(1)
                Spacer()
            }
            .padding(.bottom, 4)

            Group {
                Text("actor AudioSessionPipeline {")
                Text("    private let sampleRate: Double = 16_000")
                Text("    func forwardFrame(_ buffer: AVAudioPCMBuffer) async {")
                Text("        guard state.isListening && !state.isPaused else { return }")
                Text("        await streamClient.sendPCM16(buffer)")
                Text("    }")
                Text("}")
            }
            .font(.system(size: 11, design: .monospaced))
            .foregroundColor(Theme.onSurfaceVariant.opacity(0.24))
            .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.surfaceLow.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .allowsHitTesting(false)
    }

    private var pillModePreview: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(sessionStatusColor.opacity(0.12))
                    .frame(width: 24, height: 24)
                    .overlay(Circle().stroke(sessionStatusColor.opacity(0.24), lineWidth: 1))
                Circle()
                    .fill(sessionStatusColor)
                    .frame(width: 7.5, height: 7.5)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text("MyCluely")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(pillStateBadge)
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(sessionStatusColor)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(sessionStatusColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(sessionStatusColor.opacity(0.24), lineWidth: 0.75)
                        )
                }
                Text(pillSubtitle)
                    .font(.system(size: 10))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .lineLimit(1)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            StitchEqualizerBars(
                level: appState.audioLevel,
                isActive: appState.isListening,
                isPaused: appState.isPaused,
                barCount: 5,
                maxHeight: 13
            )

            HStack(spacing: 4) {
                HUDCircleIconButton(
                    systemName: appState.isListening && !appState.isPaused ? "pause.fill" : "play.fill",
                    isSelected: appState.isListening && !appState.isPaused,
                    selectedColor: Theme.tertiaryGreen,
                    help: "Toggle listening",
                    action: toggleSessionAction
                )
                HUDCircleIconButton(
                    systemName: "arrow.up.left.and.arrow.down.right",
                    isSelected: true,
                    selectedColor: Theme.primaryBlue,
                    help: "Switch HUD to Full mode",
                    action: { appState.isPillMode = false }
                )
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 52)
        .frame(maxWidth: Theme.pillHUDWidth)
        .background(
            Theme.surfaceLow.opacity(appState.hudBackdropOpacity),
            in: Capsule()
        )
        .overlay(
            Capsule()
                .stroke(appState.isPillMode ? Theme.primaryBlue : Theme.borderMedium, lineWidth: appState.isPillMode ? 1.4 : 1)
        )
        .shadow(color: Color.black.opacity(0.26), radius: 8, x: 0, y: 4)
    }

    private var fullHUDPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "ear.and.waveform")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.primaryLight)
                    .frame(width: 22, height: 22)
                    .background(Theme.primaryBlue.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Theme.primaryBlue.opacity(0.35), lineWidth: 1)
                    )

                Text("HUD Assistant")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.onSurface)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                StitchStatusPill(sessionStatusBadge, color: sessionStatusColor, showDot: true)

                Spacer(minLength: 4)

                Button(action: { appState.isPillMode.toggle() }) {
                    HStack(spacing: 4) {
                        Image(systemName: appState.isPillMode ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                            .font(.system(size: 10, weight: .semibold))
                        Text(appState.isPillMode ? "Full" : "Pill")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    }
                    .foregroundColor(Theme.onSurfaceVariant)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Toggle Compact Pill Mode.")
            }

            // Active audio source bar
            HStack(spacing: 8) {
                Image(systemName: appState.audioSource.iconName)
                    .font(.system(size: 11))
                    .foregroundColor(sessionStatusColor)
                Text("\(appState.audioSource.rawValue)\(appState.isListening ? " Active" : "")")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .lineLimit(1)
                Spacer(minLength: 4)
                StitchEqualizerBars(
                    level: appState.audioLevel,
                    isActive: appState.isListening,
                    isPaused: appState.isPaused,
                    barCount: 8,
                    maxHeight: 12
                )
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
            .background(Theme.surfaceLowest.opacity(0.82), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            // Detected Question box
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(appState.activeQA != nil ? "DETECTED QUESTION" : "PREVIEW QUESTION")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Theme.primaryLight)
                    Spacer()
                    Text(appState.activeQA?.timestamp.formatted(date: .omitted, time: .shortened) ?? "Live Preview")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(Theme.mutedText)
                }

                Text(previewQuestionText)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(Theme.onSurface)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surfaceContainer.opacity(0.85), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            // AI Response card
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(Theme.primaryLight)
                        .frame(width: 20, height: 20)
                        .background(Theme.primaryBlue.opacity(0.16), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .stroke(Theme.primaryBlue.opacity(0.35), lineWidth: 1)
                        )

                    Text(activeModelDisplayName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                        .lineLimit(1)

                    StitchStatusPill(previewResponseTag.text, color: previewResponseTag.color)
                    Spacer(minLength: 0)
                }

                MarkdownAnswerView(text: previewAnswerText, fontSize: 11.5, lineSpacing: 2.5)
                    .foregroundColor(Theme.onSurfaceVariant)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surfaceHigh.opacity(0.88), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Theme.borderSubtle, lineWidth: 1)
            )
        }
        .padding(11)
        .frame(maxWidth: Theme.fullHUDWidth)
        .background(
            Theme.surfaceLow.opacity(appState.hudBackdropOpacity),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(!appState.isPillMode ? Theme.primaryBlue.opacity(0.75) : Theme.borderMedium, lineWidth: !appState.isPillMode ? 1.3 : 1)
        )
        .opacity(appState.isPillMode ? 0.72 : 1.0)
        .shadow(color: Color.black.opacity(0.28), radius: 10, x: 0, y: 5)
    }

    private var showcaseFooterBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(Theme.tertiaryGreen)
                    .frame(width: 6, height: 6)
                Text("Anchor: \(appState.hudAnchorPosition.rawValue) · \(Int((appState.hudBackdropOpacity * 100).rounded()))% Glass")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(action: onToggleHUD) {
                Text("Toggle Live HUD")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Theme.primaryLight)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Right Controls Rail

    private var controlsRail: some View {
        VStack(alignment: .leading, spacing: 7) {
            globalActivationCard
            anchorAndTranslucencyCard
            runtimeBehaviorCard
        }
    }

    private var globalActivationCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("GLOBAL ACTIVATION")
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(Theme.mutedText)
                Spacer()
                Text("Carbon Hotkeys")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(Theme.tertiaryGreen)
            }

            Button(action: onToggleHUD) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Summon / Dismiss HUD")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(Theme.onSurface)
                        Text("Global macOS keystroke hook")
                            .font(.system(size: 9.5))
                            .foregroundColor(Theme.mutedText)
                    }
                    Spacer(minLength: 4)
                    StitchKeycapBadge("⌘⇧H")
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5.5)
                .stitchCard(background: Theme.surfaceLowest, cornerRadius: 8, borderColor: Theme.borderSubtle)
            }
            .buttonStyle(.plain)

            Button(action: toggleSessionAction) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Start / Pause Listening")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(Theme.onSurface)
                        Text("Controls the shared session")
                            .font(.system(size: 9.5))
                            .foregroundColor(Theme.mutedText)
                    }
                    Spacer(minLength: 4)
                    StitchKeycapBadge("⌘⇧P")
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5.5)
                .stitchCard(background: Theme.surfaceLowest, cornerRadius: 8, borderColor: Theme.borderSubtle)
            }
            .buttonStyle(.plain)
            .disabled(!appState.isAuthenticated || appState.needsSessionAPIKey || session.phase == .starting || session.phase == .stopping)
            .opacity((!appState.isAuthenticated || appState.needsSessionAPIKey) ? 0.5 : 1)
        }
        .padding(9)
        .stitchCard(background: Theme.surfaceContainer, cornerRadius: 11, borderColor: Theme.borderSubtle)
    }

    private var anchorAndTranslucencyCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("ANCHOR POSITION")
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(Theme.mutedText)
                Spacer()
                Text("Multi-display aware")
                    .font(.system(size: 9.5))
                    .foregroundColor(Theme.onSurfaceVariant)
            }

            HStack(spacing: 5) {
                ForEach(HUDAnchorPosition.allCases) { position in
                    let isSelected = appState.hudAnchorPosition == position
                    Button(action: { appState.hudAnchorPosition = position }) {
                        VStack(spacing: 2.5) {
                            Image(systemName: position.iconName)
                                .font(.system(size: 12, weight: .semibold))
                            Text(position.rawValue)
                                .font(.system(size: 9.5, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Text(position.subtitle)
                                .font(.system(size: 8.5, design: .monospaced))
                                .opacity(0.8)
                                .lineLimit(1)
                        }
                        .foregroundColor(isSelected ? .white : Theme.onSurfaceVariant)
                        .padding(.vertical, 5.5)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity)
                        .background(
                            isSelected ? Theme.primaryBlue : Theme.surfaceLow,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(isSelected ? Theme.primaryBlue : Theme.borderSubtle, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Material Backdrop Translucency")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Theme.onSurface)
                    Spacer()
                    Text("\(Int((appState.hudBackdropOpacity * 100).rounded()))% Glass")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Theme.primaryLight)
                }

                Slider(value: $appState.hudBackdropOpacity, in: 0.40...0.98)
                    .controlSize(.small)
                    .tint(Theme.primaryBlue)

                HStack {
                    Text("Airy Sheer (40%)")
                    Spacer()
                    Text("Vibrant Solid (98%)")
                }
                .font(.system(size: 8.5))
                .foregroundColor(Theme.mutedText)
            }
        }
        .padding(9)
        .stitchCard(background: Theme.surfaceContainer, cornerRadius: 11, borderColor: Theme.borderSubtle)
    }

    private var runtimeBehaviorCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("NSPANEL RUNTIME BEHAVIOR")
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.8)
                .foregroundColor(Theme.mutedText)

            behaviorToggleRow(
                title: "Compact Pill Mode",
                subtitle: "Collapses HUD into a 340×52 pt bar",
                isOn: $appState.isPillMode,
                tint: Theme.primaryBlue
            )

            Divider().overlay(Theme.borderSubtle)

            behaviorToggleRow(
                title: "Show in all macOS Spaces",
                subtitle: "Stays available over full-screen apps",
                isOn: $appState.hudShowInAllSpaces,
                tint: Theme.primaryBlue
            )

            Divider().overlay(Theme.borderSubtle)

            behaviorToggleRow(
                title: "Screen-share invisibility",
                subtitle: "Applies NSWindow.SharingType.none",
                isOn: $appState.hudExcludeFromScreenShare,
                tint: Theme.tertiaryGreen
            )
        }
        .padding(9)
        .stitchCard(background: Theme.surfaceContainer, cornerRadius: 11, borderColor: Theme.borderSubtle)
    }

    private func behaviorToggleRow(
        title: String,
        subtitle: String,
        isOn: Binding<Bool>,
        tint: Color
    ) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Theme.onSurface)
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundColor(Theme.mutedText)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(tint)
        }
    }

    // MARK: - Bottom Architecture Cards

    private func architectureCards(isWideLayout: Bool) -> some View {
        let cards = Group {
            specCard(
                label: "OVERLAY FOCUS",
                icon: "macwindow",
                accent: Theme.tertiaryGreen,
                headline: "Zero Focus Steal",
                tag: "Floating Panel",
                description: "Summoning the HUD or copying answers keeps keyboard focus inside your call, browser, or IDE."
            )
            specCard(
                label: "SCREEN-SHARE PRIVACY",
                icon: appState.hudExcludeFromScreenShare ? "eye.slash" : "eye",
                accent: appState.hudExcludeFromScreenShare ? Theme.primaryBlue : Theme.warningAmber,
                headline: appState.hudExcludeFromScreenShare ? "Hidden" : "Visible",
                tag: appState.hudExcludeFromScreenShare ? "Excluded" : "Captured",
                description: appState.hudExcludeFromScreenShare
                    ? "Excluded from screen sharing and screen recording tools while remaining visible on your display."
                    : "Screen-share exclusion is off. Turn on Screen-share invisibility above to hide the overlay."
            )
            specCard(
                label: "SESSION RETENTION",
                icon: "memorychip",
                accent: Theme.primaryLight,
                headline: "In-Memory Only",
                tag: "Max 30 Turns",
                description: "Live transcripts and recent Q&A items stay in volatile memory and clear on sign-out or quit."
            )
        }

        return Group {
            if isWideLayout {
                HStack(alignment: .top, spacing: 10) { cards }
            } else {
                VStack(spacing: 8) { cards }
            }
        }
    }

    private func specCard(
        label: String,
        icon: String,
        accent: Color,
        headline: String,
        tag: String,
        description: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.6)
                    .foregroundColor(Theme.mutedText)
                Spacer()
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundColor(accent)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(headline)
                    .font(.system(size: 16.5, weight: .bold))
                    .foregroundColor(Theme.onSurface)
                Text(tag)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundColor(accent)
            }

            Text(description)
                .font(.system(size: 10.5))
                .foregroundColor(Theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .stitchCard(background: Theme.surfaceContainer, cornerRadius: 11, borderColor: Theme.borderSubtle)
    }

    // MARK: - Helpers

    private func toggleSessionAction() {
        switch session.phase {
        case .stopped: session.start()
        case .listening, .paused: session.togglePause()
        case .starting, .stopping: break
        }
    }

    private var sessionStatusColor: Color {
        switch session.phase {
        case .listening: return Theme.tertiaryGreen
        case .paused: return Theme.warningAmber
        case .starting: return Theme.primaryBlue
        case .stopped, .stopping: return Theme.mutedText
        }
    }

    private var sessionStatusBadge: String {
        switch session.phase {
        case .listening: return "Listening"
        case .paused: return "Paused"
        case .starting: return "Starting"
        case .stopping: return "Stopping"
        case .stopped: return "Ready"
        }
    }

    private var pillStateBadge: String {
        switch session.phase {
        case .listening: return "LIVE"
        case .paused: return "PAUSED"
        case .starting: return "INIT"
        case .stopping: return "STOP"
        case .stopped: return "READY"
        }
    }

    private var pillSubtitle: String {
        if let question = appState.activeQA?.question, !question.isEmpty {
            return "\"\(question)\""
        }
        if !appState.liveTranscript.isEmpty {
            return appState.liveTranscript
        }
        return "\(appState.audioSource.rawValue) · \(activeModelDisplayName)"
    }

    private var activeModelDisplayName: String {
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

    private var previewQuestionText: String {
        if let qa = appState.activeQA, !qa.question.isEmpty {
            return "“\(qa.question)”"
        }
        return "“How does the Floating HUD stay visible without interrupting my active window?”"
    }

    private var previewAnswerText: String {
        if let qa = appState.activeQA, !qa.answer.isEmpty {
            return qa.answer
        }
        return """
        MyCluely renders the HUD inside a native **AppKit NSPanel** configured for zero-focus interruption:
        - **Non-Activating Panel:** Clicking copy or switching Pill/Full mode keeps keyboard focus in your active app.
        - **Screen-Share Exclusion:** When enabled, `NSWindow.SharingType.none` hides the HUD from screen-capture streams.
        """
    }

    private var previewResponseTag: (text: String, color: Color) {
        guard let qa = appState.activeQA else {
            return ("PREVIEW", Theme.primaryLight)
        }
        switch qa.status {
        case .generating: return ("STREAMING", Theme.tertiaryGreen)
        case .completed: return ("READY", Theme.tertiaryGreen)
        case .detecting: return ("DETECTED", Theme.secondaryViolet)
        case .error: return ("ERROR", Theme.errorCoral)
        }
    }
}
