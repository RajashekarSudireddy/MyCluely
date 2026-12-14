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

            HStack(spacing: 0) {
                Text("G")
                    .font(.system(size: size * 0.78, weight: .black, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [
                                Color(red: 0.26, green: 0.52, blue: 0.96),
                                Color(red: 0.92, green: 0.26, blue: 0.21),
                                Color(red: 0.98, green: 0.74, blue: 0.02),
                                Color(red: 0.20, green: 0.66, blue: 0.33)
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
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Theme.onSurface)
                }

                Spacer(minLength: 4)

                if showsHUDControls {
                    HUDMinimizeButton()
                }

                Button(action: cancelAndClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .frame(width: 22, height: 22)
                        .background(Theme.surfaceHigh)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(Theme.borderSubtle, lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .contentShape(Circle())
                .accessibilityLabel("Close Google Sign-In")
                .help("Cancel and return to sign in")
            }

            Text("Continue with your verified Google account in your default browser via OAuth 2.0 PKCE.")
                .font(.system(size: 11))
                .foregroundColor(Theme.onSurfaceVariant)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            if let error = localError {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(Theme.errorCoral)
                        .font(.system(size: 11))
                    Text(error)
                        .font(.system(size: 10.5))
                        .foregroundColor(Theme.errorCoral)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.errorRed.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Theme.errorRed.opacity(0.35), lineWidth: 1)
                )
            }

            if !trimmedClientId.isEmpty || showClientIdConfig {
                Button(action: startRealGoogleOAuth) {
                    HStack(spacing: 6) {
                        if isAuthenticating {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "safari.fill")
                                .font(.system(size: 11.5))
                        }
                        Text(isAuthenticating ? "Waiting for Browser Sign-In…" : "Launch Browser Google Sign-In")
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8.5)
                    .background(
                        trimmedClientId.isEmpty ? Theme.surfaceHigh : Theme.primaryBlue,
                        in: RoundedRectangle(cornerRadius: Theme.buttonCornerRadius, style: .continuous)
                    )
                    .foregroundColor(trimmedClientId.isEmpty ? Theme.mutedText : .white)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.buttonCornerRadius, style: .continuous)
                            .stroke(trimmedClientId.isEmpty ? Theme.borderSubtle : Color.white.opacity(0.12), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isAuthenticating || trimmedClientId.isEmpty)
            }

            // OAuth 2.0 PKCE Client ID Config
            VStack(alignment: .leading, spacing: 7) {
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.16)) { showClientIdConfig.toggle() }
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 10.5))
                        Text(showClientIdConfig ? "Hide Google Client ID settings" : "Google Cloud OAuth Client ID")
                            .font(.system(size: 11, weight: .medium))
                        Spacer()
                        Image(systemName: showClientIdConfig ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9))
                    }
                    .foregroundColor(Theme.onSurfaceVariant)
                }
                .buttonStyle(.plain)

                if showClientIdConfig {
                    VStack(alignment: .leading, spacing: 6) {
                        Rectangle()
                            .fill(Theme.borderSubtle)
                            .frame(height: 1)

                        Text("Configure your Google OAuth 2.0 iOS/macOS Client ID:")
                            .font(.system(size: 10))
                            .foregroundColor(Theme.onSurfaceVariant)

                        TextField("123456789-abc.apps.googleusercontent.com", text: $inputClientId)
                            .textFieldStyle(.plain)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(Theme.onSurface)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .stitchCard(background: Theme.surfaceLowest, cornerRadius: 7, borderColor: Theme.borderMedium, lineWidth: 1)
                            .onChange(of: inputClientId) { _, newValue in
                                authManager.saveGoogleClientID(newValue)
                                if localError != nil { localError = nil }
                            }
                            .onSubmit(startRealGoogleOAuth)
                    }
                }
            }
        }
        .padding(18)
        .background {
            if !showsHUDControls {
                RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
                    .fill(Theme.surfaceLow)
            }
        }
        .overlay {
            if !showsHUDControls {
                RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
                    .stroke(Theme.borderSubtle, lineWidth: 1)
            }
        }
        .frame(width: 372)
        .preferredColorScheme(.dark)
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
