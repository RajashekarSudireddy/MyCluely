import SwiftUI

@MainActor
public struct TranscriptLiveView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var session = ListeningSessionController.shared

    public init(appState: AppState) {
        self.appState = appState
    }

    public init() {
        self.appState = AppState.shared
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 9) {
            ZStack {
                Circle()
                    .fill(audioStateColor.opacity(0.12))
                    .frame(width: 24, height: 24)
                    .overlay(
                        Circle()
                            .stroke(audioStateColor.opacity(0.24), lineWidth: 1)
                    )
                Image(systemName: appState.audioSource.iconName)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(audioStateColor)
            }
            .frame(width: 24, height: 24)

            transcriptContent
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 7) {
                StitchEqualizerBars(
                    level: appState.audioLevel,
                    isActive: appState.isListening,
                    isPaused: appState.isPaused,
                    barCount: 6,
                    maxHeight: 14
                )

                StitchStatusPill(badgeTitle, color: badgeColor, showDot: true)
                    .help(badgeHelp)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .stitchCard(
            background: Theme.surfaceLowest,
            cornerRadius: 10,
            borderColor: appState.isListening && !appState.isPaused
                ? Theme.tertiaryGreen.opacity(0.24)
                : Theme.borderSubtle,
            lineWidth: 1
        )
    }

    @ViewBuilder
    private var transcriptContent: some View {
        if session.phase == .starting {
            Text("Starting audio session…")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(Theme.primaryLight)
                .lineLimit(1)
        } else if session.phase == .stopping {
            Text("Stopping audio session…")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(Theme.mutedText)
                .lineLimit(1)
        } else if !appState.isListening {
            Text("\(appState.audioSource.rawValue) · Stopped")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(Theme.mutedText)
                .lineLimit(1)
        } else if appState.isPaused {
            Text("Paused · Resume to continue")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(Theme.warningAmber)
                .lineLimit(1)
        } else if appState.liveTranscript.isEmpty {
            Text("\(appState.audioSource.rawValue) active")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(Theme.onSurfaceVariant)
                .lineLimit(1)
        } else {
            Text(appState.liveTranscript)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(Theme.onSurface)
                .lineLimit(2)
                .truncationMode(.tail)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var audioStateColor: Color {
        if session.phase == .starting { return Theme.primaryBlue }
        if session.phase == .stopping || !appState.isListening { return Theme.mutedText }
        if appState.isPaused { return Theme.warningAmber }
        return Theme.tertiaryGreen
    }

    private var badgeTitle: String {
        if !appState.isListening { return "IDLE" }
        if appState.isPaused { return "PAUSED" }
        if appState.answeringMode == .localSTT || appState.aiProvider == .openRouter {
            return "LOCAL"
        }
        if appState.liveStreamingStatus.contains("Reconnecting") {
            return "RETRY"
        }
        return "16 KHZ"
    }

    private var badgeColor: Color {
        if !appState.isListening { return Theme.mutedText }
        if appState.isPaused { return Theme.warningAmber }
        if appState.answeringMode == .localSTT || appState.aiProvider == .openRouter { return Theme.tertiaryGreen }
        if appState.liveStreamingStatus.contains("Reconnecting") { return Theme.warningAmber }
        if appState.liveStreamingStatus.contains("Active") || appState.liveStreamingStatus.contains("Preview") {
            return Theme.tertiaryGreen
        }
        return Theme.primaryLight
    }

    private var badgeHelp: String {
        if !appState.isListening { return "The listening session is stopped." }
        if appState.isPaused { return "New audio is paused." }
        if appState.answeringMode == .localSTT {
            let providerName = appState.usesOpenRouterAnswers ? "OpenRouter" : "Gemini"
            return "Local speech recognition. Detected questions are sent to \(providerName)."
        }
        return "\(appState.aiProvider.shortName): \(appState.liveStreamingStatus)"
    }
}
