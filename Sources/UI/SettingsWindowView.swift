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
                .padding(.vertical, 10)
            } else {
                ContentUnavailableView("Sign-in required", systemImage: "person.crop.circle", description: Text("Sign in from the main window to change Settings."))
                    .padding()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
