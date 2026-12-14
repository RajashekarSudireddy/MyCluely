import SwiftUI
import AppKit

@MainActor
public struct AuthView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var authManager: AuthManager
    private let showsHUDControls: Bool

    public enum AuthTab: String, CaseIterable, Identifiable {
        case signIn = "Sign In"
        case signUp = "Create Account"

        public var id: String { rawValue }
    }

    @State private var activeTab: AuthTab = .signIn
    @State private var email: String = ""
    @State private var displayName: String = ""
    @State private var password: String = ""
    @State private var confirmPassword: String = ""
    @State private var showPassword: Bool = false

    public init(appState: AppState, showsHUDControls: Bool = true) {
        self.appState = appState
        self.authManager = appState.authManager
        self.showsHUDControls = showsHUDControls
    }

    public var body: some View {
        VStack(spacing: 0) {
            if authManager.showGoogleSheet {
                GoogleSignInSheet(
                    isPresented: $authManager.showGoogleSheet,
                    authManager: authManager,
                    showsHUDControls: showsHUDControls
                )
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.96)),
                    removal: .opacity.combined(with: .scale(scale: 0.96))
                ))
            } else {
                authCardContent
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.96)),
                        removal: .opacity.combined(with: .scale(scale: 0.96))
                    ))
            }
        }
        .preferredColorScheme(.dark)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: authManager.showGoogleSheet)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: activeTab)
    }

    // MARK: - Auth Card Content

    private var authCardContent: some View {
        VStack(spacing: 14) {
            headerSection
            tabSelector

            if let error = authManager.errorMessage {
                errorMessageBanner(error)
            }

            inputFields
            primaryActionButton
            dividerSection
            googleAuthButton
            footerToggle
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
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Theme.primaryBlue.opacity(0.16))
                        .frame(width: 28, height: 28)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Theme.primaryBlue.opacity(0.35), lineWidth: 1)
                        )

                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(Theme.primaryLight)
                }

                Text("MyCluely")
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundColor(Theme.onSurface)

                Spacer(minLength: 4)

                if showsHUDControls {
                    HUDMinimizeButton()
                } else {
                    StitchStatusPill("AES-GCM-256", color: Theme.tertiaryGreen)
                }
            }

            Text("Authentication required to unlock your encrypted BYOK vault and live audio session.")
                .font(.system(size: 10.5))
                .foregroundColor(Theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 37)
        }
    }

    // MARK: - Tab Selector

    private var tabSelector: some View {
        HStack(spacing: 4) {
            ForEach(AuthTab.allCases) { tab in
                let isSelected = activeTab == tab
                Button(action: {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                        activeTab = tab
                        authManager.errorMessage = nil
                    }
                }) {
                    Text(tab.rawValue)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundColor(isSelected ? Theme.onSurface : Theme.onSurfaceVariant)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            isSelected ? Theme.surfaceHigh : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .stroke(isSelected ? Theme.borderMedium : Color.clear, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3.5)
        .stitchCard(background: Theme.surfaceLowest, cornerRadius: 9, borderColor: Theme.borderSubtle, lineWidth: 1)
    }

    // MARK: - Input Fields

    private var inputFields: some View {
        VStack(spacing: 8) {
            if activeTab == .signUp {
                HStack(spacing: 8) {
                    Image(systemName: "person.fill")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .frame(width: 16)

                    TextField("Full Name (e.g. Alex Chen)", text: $displayName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.onSurface)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .stitchCard(background: Theme.surfaceLowest, cornerRadius: Theme.buttonCornerRadius, borderColor: Theme.borderMedium, lineWidth: 1)
            }

            HStack(spacing: 8) {
                Image(systemName: "envelope.fill")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .frame(width: 16)

                TextField("Email address", text: $email)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.onSurface)
                    .onSubmit(submitForm)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .stitchCard(background: Theme.surfaceLowest, cornerRadius: Theme.buttonCornerRadius, borderColor: Theme.borderMedium, lineWidth: 1)

            let passwordPlaceholder = activeTab == .signIn ? "Password" : "Create password (min. 12 characters)"
            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.onSurfaceVariant)
                    .frame(width: 16)

                if showPassword {
                    TextField(passwordPlaceholder, text: $password)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.onSurface)
                        .onSubmit(submitForm)
                } else {
                    SecureField(passwordPlaceholder, text: $password)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.onSurface)
                        .onSubmit(submitForm)
                }

                Button(action: { showPassword.toggle() }) {
                    Image(systemName: showPassword ? "eye.slash" : "eye")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.onSurfaceVariant)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .stitchCard(background: Theme.surfaceLowest, cornerRadius: Theme.buttonCornerRadius, borderColor: Theme.borderMedium, lineWidth: 1)

            if activeTab == .signUp {
                HStack(spacing: 6) {
                    Image(systemName: password.count >= 12 ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 9.5))
                        .foregroundColor(password.count >= 12 ? Theme.tertiaryGreen : Theme.mutedText)
                    Text(password.count >= 12 ? "12+ characters met" : "\(password.count) / 12 characters minimum")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundColor(password.count >= 12 ? Theme.tertiaryGreen : Theme.mutedText)
                    Spacer()
                }
                .padding(.horizontal, 2)

                HStack(spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.onSurfaceVariant)
                        .frame(width: 16)

                    if showPassword {
                        TextField("Confirm password", text: $confirmPassword)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundColor(Theme.onSurface)
                            .onSubmit(submitForm)
                    } else {
                        SecureField("Confirm password", text: $confirmPassword)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundColor(Theme.onSurface)
                            .onSubmit(submitForm)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .stitchCard(background: Theme.surfaceLowest, cornerRadius: Theme.buttonCornerRadius, borderColor: Theme.borderMedium, lineWidth: 1)
            }
        }
    }

    // MARK: - Primary Action Button

    private var primaryActionButton: some View {
        Button(action: submitForm) {
            HStack(spacing: 6) {
                if authManager.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(activeTab == .signIn ? "Sign In" : "Create Account")
                    .font(.system(size: 12, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8.5)
            .background(Theme.primaryBlue, in: RoundedRectangle(cornerRadius: Theme.buttonCornerRadius, style: .continuous))
            .foregroundColor(.white)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.buttonCornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(authManager.isLoading)
    }

    // MARK: - Divider

    private var dividerSection: some View {
        HStack(spacing: 8) {
            Rectangle().fill(Theme.borderSubtle).frame(height: 1)
            Text("OR")
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundColor(Theme.mutedText)
            Rectangle().fill(Theme.borderSubtle).frame(height: 1)
        }
    }

    // MARK: - Google Sign-In Button

    private var googleAuthButton: some View {
        Button(action: {
            guard !authManager.isLoading else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                authManager.showGoogleSheet = true
            }
        }) {
            HStack(spacing: 8) {
                GoogleLogoView(size: 15)

                Text(activeTab == .signIn ? "Continue with Google" : "Sign up with Google")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(Color(hex: 0xF4F5F8), in: RoundedRectangle(cornerRadius: Theme.buttonCornerRadius, style: .continuous))
            .foregroundColor(Color(hex: 0x111318))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.buttonCornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.35), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(authManager.isLoading)
        .opacity(authManager.isLoading ? 0.6 : 1.0)
    }

    // MARK: - Footer Toggle

    private var footerToggle: some View {
        HStack(spacing: 4) {
            Text(activeTab == .signIn ? "Don't have an account?" : "Already have an account?")
                .font(.system(size: 10.5))
                .foregroundColor(Theme.onSurfaceVariant)

            Button(activeTab == .signIn ? "Sign up" : "Sign in") {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                    activeTab = (activeTab == .signIn ? .signUp : .signIn)
                    authManager.errorMessage = nil
                }
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(Theme.primaryLight)
            .buttonStyle(.plain)
        }
        .padding(.top, 2)
    }

    // MARK: - Error Banner

    private func errorMessageBanner(_ message: String) -> some View {
        HStack(alignment: .center, spacing: 7) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundColor(Theme.errorCoral)
                .font(.system(size: 11.5))

            Text(message)
                .font(.system(size: 10.5))
                .foregroundColor(Theme.errorCoral)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)
        }
        .padding(9)
        .background(Theme.errorRed.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Theme.errorRed.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - Submission

    private func submitForm() {
        guard !authManager.isLoading else { return }
        Task {
            do {
                if activeTab == .signIn {
                    try await authManager.signInWithEmail(email: email, password: password)
                } else {
                    try await authManager.signUpWithEmail(
                        email: email,
                        password: password,
                        confirmPassword: confirmPassword,
                        displayName: displayName
                    )
                }
            } catch {
                // Handled via authManager.errorMessage
            }
        }
    }
}
