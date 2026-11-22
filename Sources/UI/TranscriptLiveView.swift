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
        HStack(alignment: .center, spacing: 10) {
            // Equalizer Bars
            HStack(spacing: 2.5) {
                ForEach(0..<4) { index in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(audioStateColor)
                        .frame(width: 3, height: barHeight(for: index))
                        .animation(.spring(response: 0.18, dampingFraction: 0.5), value: appState.audioLevel)
                }
            }
            .frame(width: 20, height: 18)
            
            // Speech Text or State
            Group {
                if session.phase == .starting {
                    Text("Starting audio session…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Theme.accentColor)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                } else if session.phase == .stopping {
                    Text("Stopping audio session…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Theme.stoppedColor)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                } else if !appState.isListening {
                    Text("Stopped • Select Listen to start")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Theme.stoppedColor)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                } else if appState.isPaused {
                    Text("Paused • Select Resume to continue")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Theme.pausedColor)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                } else if appState.liveTranscript.isEmpty {
                    Text("Listening for questions...")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundColor(.secondary.opacity(0.8))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                } else {
                    Text(appState.liveTranscript)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.primary)
                        .lineLimit(2)
                        .truncationMode(.head)
                        .textSelection(.enabled)
                }
            }
            
            Spacer(minLength: 4)
            
            HStack(spacing: 4) {
                Circle().fill(badgeColor).frame(width: 5, height: 5)
                Text(badgeTitle)
                    .font(.system(size: 8.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundColor(badgeColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(badgeColor.opacity(0.12))
            .cornerRadius(5)
            .help(badgeHelp)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Theme.cardBackground)
        .cornerRadius(Theme.innerCornerRadius)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.innerCornerRadius)
                .stroke(Theme.borderStroke, lineWidth: 1)
        )
    }
    
    private var audioStateColor: Color {
        if !appState.isListening { return Theme.stoppedColor }
        if appState.isPaused { return Theme.pausedColor }
        return appState.answeringMode == .liveStreaming ? Theme.liveBadgeColor : Theme.listeningColor
    }

    private var badgeTitle: String {
        if !appState.isListening { return "STOPPED" }
        if appState.isPaused { return "PAUSED" }
        return appState.answeringMode == .liveStreaming ? "LIVE" : "LOCAL"
    }

    private var badgeColor: Color {
        if !appState.isListening { return Theme.stoppedColor }
        if appState.isPaused { return Theme.pausedColor }
        if appState.answeringMode == .localSTT { return Theme.listeningColor }
        if appState.liveStreamingStatus.contains("Reconnecting") { return .orange }
        return appState.liveStreamingStatus.contains("Active") ? Theme.liveBadgeColor : Theme.stoppedColor
    }

    private var badgeHelp: String {
        if !appState.isListening { return "The listening session is stopped." }
        if appState.isPaused { return "New audio is paused." }
        if appState.answeringMode == .localSTT {
            return "Local speech recognition. Detected questions are sent to Gemini."
        }
        return "\(appState.aiProvider.shortName): \(appState.liveStreamingStatus)"
    }

    private func barHeight(for index: Int) -> CGFloat {
        if !appState.isListening || appState.isPaused { return 4 }
        let factor = CGFloat(index + 1) * 0.25
        let base: CGFloat = 3.5
        let dynamic = CGFloat(appState.audioLevel) * 14 * factor
        return min(16, max(base, base + dynamic))
    }
}
