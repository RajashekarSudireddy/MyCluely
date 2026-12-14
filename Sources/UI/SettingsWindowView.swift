import SwiftUI
import AppKit

@MainActor
public struct SettingsWindowView: View {
    @ObservedObject private var appState: AppState
    private let onClose: () -> Void

    public init(appState: AppState, onClose: @escaping () -> Void) {
        self.appState = appState
        self.onClose = onClose
    }

    public var body: some View {
        ScrollView {
            if appState.isAuthenticated {
                SettingsPopoverView(
                    appState: appState,
                    isPresented: Binding(get: { true }, set: { if !$0 { onClose() } }),
                    showsHUDControls: false
                )
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Theme.surfaceContainer)
                            .frame(width: 44, height: 44)
                            .overlay(Circle().stroke(Theme.borderMedium, lineWidth: 1))
                        Image(systemName: "person.crop.circle")
                            .font(.system(size: 20))
                            .foregroundColor(Theme.primaryLight)
                    }
                    Text("Sign-in required")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.onSurface)
                    Text("Sign in from the main window to configure Settings and encrypted BYOK credentials.")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(22)
                .frame(maxWidth: 340)
                .stitchCard(background: Theme.surfaceLow, cornerRadius: Theme.cardCornerRadius, borderColor: Theme.borderSubtle)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.surface)
        .preferredColorScheme(.dark)
    }
}
