import SwiftUI
import AppKit

public struct GoogleLogoView: View {
    public var size: CGFloat = 16
    
    public init(size: CGFloat = 16) {
        self.size = size
    }
    
    public var body: some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: size, height: size)
            
            // Clean high-res vector-inspired Google G
            HStack(spacing: 0) {
                Text("G")
                    .font(.system(size: size * 0.78, weight: .black, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [
                                Color(red: 0.26, green: 0.52, blue: 0.96), // Google Blue
                                Color(red: 0.92, green: 0.26, blue: 0.21), // Google Red
                                Color(red: 0.98, green: 0.74, blue: 0.02), // Google Yellow
                                Color(red: 0.20, green: 0.66, blue: 0.33)  // Google Green
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .frame(width: size, height: size)
    }
}

@MainActor
public struct GoogleSignInSheet: View {
    @ObservedObject var authManager: AuthManager
    @Binding var isPresented: Bool
    private let showsHUDControls: Bool
    
    @State private var inputClientId: String
    @State private var showClientIdConfig: Bool
    @State private var isAuthenticating: Bool = false
    @State private var localError: String? = nil
    @State private var authTask: Task<Void, Never>? = nil
    
    public init(isPresented: Binding<Bool>, authManager: AuthManager, showsHUDControls: Bool = false) {
        self._isPresented = isPresented
        self.authManager = authManager
        self.showsHUDControls = showsHUDControls
        let savedClientId = authManager.googleClientID
        self._inputClientId = State(initialValue: savedClientId)
        self._showClientIdConfig = State(initialValue: savedClientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    
    private var trimmedClientId: String {
        inputClientId.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    public var body: some View {
        VStack(spacing: 14) {
            // Header
            HStack(spacing: 6) {
                HStack(spacing: 8) {
                    GoogleLogoView(size: 20)
                    Text("Sign in with Google")
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(.primary)
                }
                
                Spacer()
                
                if showsHUDControls {
                    HUDMinimizeButton()
                }
                
                Button(action: cancelAndClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .contentShape(Circle())
                .accessibilityLabel("Close Google Sign-In")
                .help("Cancel and return to sign in")
            }
            
            Text("Continue with your verified Google account in your browser.")
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            
            if let error = localError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.red)
                        .font(.system(size: 11))
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundColor(.red)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.12))
                .cornerRadius(6)
            }
            
            if !trimmedClientId.isEmpty || showClientIdConfig {
                Button(action: startRealGoogleOAuth) {
                    HStack(spacing: 6) {
                        if isAuthenticating {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "safari.fill")
                        }
                        Text(isAuthenticating ? "Waiting for Browser Sign-In…" : "Launch Browser Google Sign-In")
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7.5)
                    .background(
                        trimmedClientId.isEmpty
                            ? AnyShapeStyle(Color.primary.opacity(0.08))
                            : AnyShapeStyle(LinearGradient(
                                colors: [Theme.accentColor, Theme.accentColor.opacity(0.85)],
                                startPoint: .top,
                                endPoint: .bottom
                            ))
                    )
                    .foregroundColor(trimmedClientId.isEmpty ? .secondary : .white)
                    .cornerRadius(Theme.buttonCornerRadius)
                }
                .buttonStyle(.plain)
                .disabled(isAuthenticating || trimmedClientId.isEmpty)
            }
            
            // Real OAuth 2.0 PKCE with Google Cloud
            VStack(alignment: .leading, spacing: 6) {
                Button(action: {
                    withAnimation { showClientIdConfig.toggle() }
                }) {
                    HStack {
                        Image(systemName: "gearshape")
                            .font(.system(size: 10.5))
                        Text(showClientIdConfig ? "Hide Google Client ID settings" : "Google Cloud OAuth Client ID")
                            .font(.system(size: 11, weight: .medium))
                        Spacer()
                        Image(systemName: showClientIdConfig ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9))
                    }
                    .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                
                if showClientIdConfig {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Configure your Google OAuth 2.0 iOS/macOS Client ID:")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                        
                        TextField("123456789-abc.apps.googleusercontent.com", text: $inputClientId)
                            .textFieldStyle(.plain)
                            .font(.system(size: 10.5, design: .monospaced))
                            .padding(6)
                            .background(Color.primary.opacity(0.05))
                            .cornerRadius(6)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12), lineWidth: 1))
                            .onChange(of: inputClientId) { _, newValue in
                                authManager.saveGoogleClientID(newValue)
                                if localError != nil { localError = nil }
                            }
                            .onSubmit(startRealGoogleOAuth)
                    }
                    .padding(8)
                    .background(Color.primary.opacity(0.03))
                    .cornerRadius(8)
                }
            }
        }
        .padding(16)
        .background {
            if !showsHUDControls {
                RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            }
        }
        .overlay {
            if !showsHUDControls {
                RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 1)
            }
        }
        .frame(width: 372)
        .onAppear {
            if trimmedClientId.isEmpty {
                showClientIdConfig = true
            }
        }
        .onDisappear {
            cancelActiveSignIn()
        }
    }
    
    private func cancelActiveSignIn() {
        authTask?.cancel()
        authTask = nil
        GoogleOAuthService.shared.cancelSignIn()
        isAuthenticating = false
    }
    
    private func cancelAndClose() {
        cancelActiveSignIn()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            isPresented = false
        }
    }
    
    private func startRealGoogleOAuth() {
        localError = nil
        let clientId = trimmedClientId
        guard !clientId.isEmpty else {
            showClientIdConfig = true
            localError = "Please enter a valid Google Client ID."
            return
        }
        
        authTask?.cancel()
        isAuthenticating = true
        authTask = Task { @MainActor in
            do {
                let identity = try await GoogleOAuthService.shared.authenticateWithGoogleOAuth(clientId: clientId)
                guard !Task.isCancelled, isPresented else { return }
                try await authManager.signInWithGoogle(identity: identity)
                isAuthenticating = false
                authTask = nil
                withAnimation {
                    isPresented = false
                }
            } catch AuthError.googleAuthCancelled {
                isAuthenticating = false
                authTask = nil
                if isPresented {
                    localError = AuthError.googleAuthCancelled.localizedDescription
                }
            } catch is CancellationError {
                isAuthenticating = false
                authTask = nil
            } catch {
                isAuthenticating = false
                authTask = nil
                if isPresented {
                    localError = error.localizedDescription
                }
            }
        }
    }
}
