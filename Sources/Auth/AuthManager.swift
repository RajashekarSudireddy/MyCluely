import Foundation
import SwiftUI
import Combine

public enum CloudSyncState: Equatable, Sendable {
    case idle
    case syncing
    case synced(Date)
    case failed(String)
}

@MainActor
public final class AuthManager: ObservableObject {
    public static let shared = AuthManager()

    @Published public var currentUser: UserProfile?
    @Published public var isAuthenticated: Bool = false
    @Published public var isLoading: Bool = false
    @Published public var errorMessage: String? = nil
    @Published public var showGoogleSheet: Bool = false
    @Published public private(set) var firebaseSession: FirebaseAuthSession?
    @Published public private(set) var cloudSyncState: CloudSyncState = .idle
    @Published public private(set) var isDeletingAccount: Bool = false

    public var onAuthStateChanged: ((Bool) -> Void)?

    public private(set) var sessionID = UUID()

    public var isFirebaseConfigured: Bool { firebaseBackend != nil }
    public var hasPendingCloudSync: Bool { cloudSyncTask != nil }

    private let storage: AuthStorage
    private let updatesAppState: Bool
    private let firebaseBackend: (any FirebaseBackendClient)?
    private weak var boundAppState: AppState?
    private var targetAppState: AppState { boundAppState ?? AppState.shared }
    private var cloudSyncTask: Task<Void, Never>?
    private var cloudSyncTaskID: UInt64 = 0
    private var pendingSignOutFlushTask: Task<Void, Never>?
    private var pendingSignOutFlushTaskID: UInt64 = 0
    private var launchRefreshTask: Task<Void, Never>?
    private var deletingSessionID: UUID?
    private var authAttemptID: UInt64 = 0
    private var lastKnownCreatedAt: Date?
    private var lastKnownSettings: SyncedUserSettings?

    internal func bindAppState(_ appState: AppState) {
        if boundAppState == nil {
            boundAppState = appState
        }
    }

    public convenience init() {
        self.init(
            storage: .shared,
            updatesAppState: true,
            firebaseBackend: FirebaseRESTBackendService.fromDefaultConfig()
        )
    }

    public init(
        storage: AuthStorage = .shared,
        updatesAppState: Bool = true,
        firebaseBackend: (any FirebaseBackendClient)? = nil
    ) {
        self.storage = storage
        self.updatesAppState = updatesAppState
        self.firebaseBackend = firebaseBackend
        do {
            if let email = try storage.getActiveSessionEmail() {
                if firebaseBackend != nil {
                    let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard let fbSession = try? storage.getFirebaseSession(),
                          !fbSession.uid.isEmpty else {
                        try? storage.clearActiveSession()
                        return
                    }
                    let sessionEmail = fbSession.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard sessionEmail.isEmpty || sessionEmail == normalizedEmail else {
                        try? storage.clearActiveSession()
                        return
                    }
                    let restoredAccount: StoredUserAccount?
                    if let uidAccount = try storage.getFirebaseAccount(byUid: fbSession.uid),
                       uidAccount.id == fbSession.uid,
                       uidAccount.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedEmail {
                        restoredAccount = uidAccount
                    } else if var emailAccount = try storage.getAccount(byEmail: email),
                              emailAccount.id == fbSession.uid {
                        if emailAccount.geminiApiKey != nil || emailAccount.openaiApiKey != nil || emailAccount.openRouterApiKey != nil || emailAccount.passwordHash != nil || emailAccount.salt != nil {
                            emailAccount.geminiApiKey = nil
                            emailAccount.openaiApiKey = nil
                            emailAccount.openRouterApiKey = nil
                            emailAccount.passwordHash = nil
                            emailAccount.salt = nil
                            try? storage.saveAccount(emailAccount)
                        }
                        restoredAccount = emailAccount
                    } else {
                        restoredAccount = nil
                    }
                    guard let account = restoredAccount else {
                        try? storage.clearActiveSession()
                        return
                    }
                    try? storage.purgeLegacyKeys()
                    self.currentUser = account.toProfile()
                    self.isAuthenticated = true
                    self.sessionID = UUID()
                    self.lastKnownCreatedAt = account.createdAt
                    self.firebaseSession = fbSession
                } else if let account = try storage.getAccount(byEmail: email) {
                    self.currentUser = account.toProfile()
                    self.isAuthenticated = true
                    self.sessionID = UUID()
                    self.lastKnownCreatedAt = account.createdAt
                    self.firebaseSession = nil
                }
            }
        } catch {
            self.errorMessage = CredentialStorageError.unavailable.localizedDescription
        }
    }

    public func needsApiKey(for provider: AIProvider) -> Bool {
        guard isAuthenticated else { return false }
        switch provider {
        case .gemini:
            let key = currentUser?.geminiApiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return key.isEmpty
        case .openAI:
            let key = currentUser?.openaiApiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return key.isEmpty
        case .openRouter:
            let key = currentUser?.openRouterApiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return key.isEmpty
        }
    }

    public var googleClientID: String { storage.getGoogleClientId() }

    public func saveGoogleClientID(_ value: String) {
        storage.saveGoogleClientId(value)
    }

    // MARK: - Auth Attempt Fencing

    private func beginAuthAttempt() throws -> UInt64 {
        guard !isLoading, !isAuthenticated else {
            throw AuthError.backendError(
                isAuthenticated
                    ? "Already signed in. Please sign out before starting another sign-in."
                    : "Another authentication request is already in progress."
            )
        }
        authAttemptID &+= 1
        let captured = authAttemptID
        self.errorMessage = nil
        self.isLoading = true
        return captured
    }

    private func verifyAuthAttemptActive(_ capturedAttemptID: UInt64) throws {
        guard self.authAttemptID == capturedAttemptID, !self.isAuthenticated, !Task.isCancelled else {
            throw CancellationError()
        }
    }

    // MARK: - Email / Password Sign Up

    public func signUpWithEmail(
        email: String,
        password: String,
        confirmPassword: String,
        displayName: String
    ) async throws {
        let capturedAttemptID = try beginAuthAttempt()
        defer {
            if self.authAttemptID == capturedAttemptID {
                self.isLoading = false
            }
        }

        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedEmail.isEmpty, !password.isEmpty else {
            let error = AuthError.emptyFields
            self.errorMessage = error.localizedDescription
            throw error
        }

        guard isValidEmail(trimmedEmail) else {
            let error = AuthError.invalidEmail
            self.errorMessage = error.localizedDescription
            throw error
        }

        guard password.count >= 12 else {
            let error = AuthError.passwordTooShort
            self.errorMessage = error.localizedDescription
            throw error
        }

        guard password == confirmPassword else {
            let error = AuthError.passwordMismatch
            self.errorMessage = error.localizedDescription
            throw error
        }

        if let backend = firebaseBackend {
            do {
                let effectiveName = trimmedName.isEmpty
                    ? (trimmedEmail.components(separatedBy: "@").first ?? "User")
                    : trimmedName
                let session = try await backend.signUp(
                    email: trimmedEmail,
                    password: password,
                    displayName: effectiveName
                )
                try verifyAuthAttemptActive(capturedAttemptID)
                guard session.emailVerified else {
                    let error = AuthError.emailVerificationRequired
                    self.errorMessage = error.localizedDescription
                    throw error
                }
                try await completeFirebaseSignIn(
                    session: session,
                    backend: backend,
                    localAccountOverride: nil,
                    googleSubjectId: nil,
                    attemptID: capturedAttemptID
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as AuthError {
                if self.authAttemptID == capturedAttemptID {
                    self.errorMessage = error.localizedDescription
                }
                throw error
            } catch {
                if self.authAttemptID == capturedAttemptID {
                    self.errorMessage = error.localizedDescription
                }
                throw error
            }
            return
        }

        if try storage.getAccount(byEmail: trimmedEmail) != nil {
            let error = AuthError.userAlreadyExists
            self.errorMessage = error.localizedDescription
            throw error
        }

        // Derive cryptographic salt and PBKDF2 hash off the main actor so UI stays responsive.
        let storageRef = self.storage
        let (salt, hash) = try await Task.detached(priority: .userInitiated) {
            let generatedSalt = try storageRef.generateSalt()
            let derivedHash = try storageRef.hashPassword(password, salt: generatedSalt)
            return (generatedSalt, derivedHash)
        }.value

        try verifyAuthAttemptActive(capturedAttemptID)

        if try storage.getAccount(byEmail: trimmedEmail) != nil {
            let error = AuthError.userAlreadyExists
            self.errorMessage = error.localizedDescription
            throw error
        }

        let newAccount = StoredUserAccount(
            email: trimmedEmail,
            displayName: trimmedName.isEmpty ? trimmedEmail.components(separatedBy: "@").first ?? "User" : trimmedName,
            authProvider: .emailPassword,
            passwordHash: hash,
            salt: salt
        )

        try verifyAuthAttemptActive(capturedAttemptID)
        try storage.saveAccount(newAccount)
        try storage.saveActiveSession(email: trimmedEmail)
        finalizeLocalAuthentication(with: newAccount, firebaseSession: nil)
    }

    // MARK: - Email / Password Sign In

    public func signInWithEmail(email: String, password: String) async throws {
        let capturedAttemptID = try beginAuthAttempt()
        defer {
            if self.authAttemptID == capturedAttemptID {
                self.isLoading = false
            }
        }

        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        guard !trimmedEmail.isEmpty, !password.isEmpty else {
            let error = AuthError.emptyFields
            self.errorMessage = error.localizedDescription
            throw error
        }

        guard isValidEmail(trimmedEmail) else {
            let error = AuthError.invalidEmail
            self.errorMessage = error.localizedDescription
            throw error
        }

        if let backend = firebaseBackend {
            do {
                let session = try await backend.signIn(email: trimmedEmail, password: password)
                try verifyAuthAttemptActive(capturedAttemptID)
                let candidateLocal = try? storage.getAccount(byEmail: session.email)
                let verifiedLocal: StoredUserAccount?
                if let existingLocal = candidateLocal, existingLocal.authProvider == .emailPassword {
                    if existingLocal.id == session.uid {
                        verifiedLocal = existingLocal
                    } else if let salt = existingLocal.salt,
                              let expectedHash = existingLocal.passwordHash {
                        let storageRef = self.storage
                        let passwordMatches = (try? await Task.detached(priority: .userInitiated) {
                            try storageRef.verifyPassword(password, salt: salt, expectedHash: expectedHash)
                        }.value) ?? false
                        try verifyAuthAttemptActive(capturedAttemptID)
                        verifiedLocal = passwordMatches ? existingLocal : nil
                    } else {
                        verifiedLocal = nil
                    }
                } else {
                    verifiedLocal = nil
                }
                try await completeFirebaseSignIn(
                    session: session,
                    backend: backend,
                    localAccountOverride: verifiedLocal,
                    googleSubjectId: nil,
                    attemptID: capturedAttemptID
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as AuthError {
                if self.authAttemptID == capturedAttemptID {
                    self.errorMessage = error.localizedDescription
                }
                throw error
            } catch {
                if self.authAttemptID == capturedAttemptID {
                    self.errorMessage = error.localizedDescription
                }
                throw error
            }
            return
        }

        guard var account = try storage.getAccount(byEmail: trimmedEmail) else {
            let error = AuthError.userNotFound
            self.errorMessage = error.localizedDescription
            throw error
        }

        if account.authProvider == .google && account.passwordHash == nil {
            let error = AuthError.googleAuthFailed("This account is registered with Google. Please use 'Continue with Google'.")
            self.errorMessage = error.localizedDescription
            throw error
        }

        guard let salt = account.salt, let expectedHash = account.passwordHash else {
            let error = AuthError.incorrectPassword
            self.errorMessage = error.localizedDescription
            throw error
        }

        let storageRef = self.storage
        let upgradedCredentials: (verified: Bool, upgradedSalt: String?, upgradedHash: String?) = try await Task.detached(priority: .userInitiated) {
            let isValid = try storageRef.verifyPassword(password, salt: salt, expectedHash: expectedHash)
            guard isValid else { return (false, nil, nil) }
            if !expectedHash.hasPrefix("pbkdf2-sha256$") {
                let newSalt = try storageRef.generateSalt()
                let newHash = try storageRef.hashPassword(password, salt: newSalt)
                return (true, newSalt, newHash)
            }
            return (true, nil, nil)
        }.value

        try verifyAuthAttemptActive(capturedAttemptID)

        guard upgradedCredentials.verified else {
            let error = AuthError.incorrectPassword
            self.errorMessage = error.localizedDescription
            throw error
        }

        if let upgradedSalt = upgradedCredentials.upgradedSalt,
           let upgradedHash = upgradedCredentials.upgradedHash {
            account.salt = upgradedSalt
            account.passwordHash = upgradedHash
        }
        account.lastLoginAt = Date()
        try verifyAuthAttemptActive(capturedAttemptID)
        try storage.saveAccount(account)
        try storage.saveActiveSession(email: trimmedEmail)
        finalizeLocalAuthentication(with: account, firebaseSession: nil)
    }

    // MARK: - Google Sign-In & Sign-Up

    public func signInWithGoogle(identity: GoogleUserIdentity) async throws {
        let capturedAttemptID = try beginAuthAttempt()
        defer {
            if self.authAttemptID == capturedAttemptID {
                self.isLoading = false
            }
        }

        let trimmedEmail = identity.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedSubject = identity.subjectId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard identity.emailVerified, !trimmedSubject.isEmpty else {
            let error = AuthError.googleAuthFailed("Google did not verify this account's email address.")
            self.errorMessage = error.localizedDescription
            throw error
        }
        guard !trimmedEmail.isEmpty, isValidEmail(trimmedEmail) else {
            let error = AuthError.invalidEmail
            self.errorMessage = error.localizedDescription
            throw error
        }

        if let backend = firebaseBackend, (identity.idToken != nil || identity.accessToken != nil) {
            do {
                let session = try await backend.signInWithGoogle(
                    idToken: identity.idToken,
                    accessToken: identity.accessToken,
                    fallbackIdentity: identity
                )
                try verifyAuthAttemptActive(capturedAttemptID)
                let candidateLocal = try? storage.getAccount(byEmail: session.email)
                let compatibleLocal: StoredUserAccount? = {
                    guard let existing = candidateLocal, existing.authProvider == .google else { return nil }
                    if existing.id == session.uid { return existing }
                    let boundSubject = existing.googleSubjectId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !boundSubject.isEmpty && boundSubject == trimmedSubject {
                        return existing
                    }
                    return nil
                }()
                try await completeFirebaseSignIn(
                    session: session,
                    backend: backend,
                    localAccountOverride: compatibleLocal,
                    googleSubjectId: trimmedSubject,
                    attemptID: capturedAttemptID
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as AuthError {
                if self.authAttemptID == capturedAttemptID {
                    self.errorMessage = error.localizedDescription
                }
                throw error
            } catch {
                if self.authAttemptID == capturedAttemptID {
                    self.errorMessage = error.localizedDescription
                }
                throw error
            }
            return
        }

        try verifyAuthAttemptActive(capturedAttemptID)
        try authenticateWithGoogle(identity: identity)
    }

    public func authenticateWithGoogle(identity: GoogleUserIdentity) throws {
        let trimmedEmail = identity.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedSubject = identity.subjectId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard identity.emailVerified, !trimmedSubject.isEmpty else {
            let error = AuthError.googleAuthFailed("Google did not verify this account's email address.")
            self.errorMessage = error.localizedDescription
            throw error
        }
        guard !trimmedEmail.isEmpty, isValidEmail(trimmedEmail) else {
            let error = AuthError.invalidEmail
            self.errorMessage = error.localizedDescription
            throw error
        }

        let finalDisplayName = identity.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (trimmedEmail.components(separatedBy: "@").first ?? "Google User")
            : identity.displayName.trimmingCharacters(in: .whitespacesAndNewlines)

        var account: StoredUserAccount
        if var existing = try storage.getAccount(byEmail: trimmedEmail) {
            guard existing.authProvider == .google else {
                let error = AuthError.googleAuthFailed("This email belongs to a different local account. Sign in with its original method.")
                self.errorMessage = error.localizedDescription
                throw error
            }
            let boundSubject = existing.googleSubjectId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !boundSubject.isEmpty, boundSubject == trimmedSubject else {
                let error = AuthError.googleAuthFailed("This email belongs to an unverified or different local Google account and cannot be linked by email.")
                self.errorMessage = error.localizedDescription
                throw error
            }
            existing.lastLoginAt = Date()
            if existing.displayName.isEmpty || existing.displayName == existing.email {
                existing.displayName = finalDisplayName
            }
            if let avatar = identity.avatarUrl {
                existing.avatarUrl = avatar
            }
            try storage.saveAccount(existing)
            account = existing
        } else {
            // New user signing up with Google
            account = StoredUserAccount(
                email: trimmedEmail,
                displayName: finalDisplayName,
                avatarUrl: identity.avatarUrl,
                authProvider: .google,
                googleSubjectId: trimmedSubject
            )
            try storage.saveAccount(account)
        }

        try storage.saveActiveSession(email: trimmedEmail)
        finalizeLocalAuthentication(with: account, firebaseSession: nil)
    }

    // MARK: - Firebase Cloud Hydration & Sync

    private func completeFirebaseSignIn(
        session: FirebaseAuthSession,
        backend: any FirebaseBackendClient,
        localAccountOverride: StoredUserAccount?,
        googleSubjectId: String?,
        attemptID: UInt64
    ) async throws {
        try verifyAuthAttemptActive(attemptID)
        guard session.emailVerified else {
            throw AuthError.emailNotVerified
        }
        let now = Date()
        let rawExistingDoc = try await backend.fetchUserDocument(uid: session.uid, idToken: session.idToken)
        try verifyAuthAttemptActive(attemptID)
        let normalizedSessionEmail = session.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let existingDoc: FirebaseUserDocument? = {
            guard let doc = rawExistingDoc else { return nil }
            let normalizedDocEmail = doc.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard doc.uid == session.uid,
                  doc.authProvider == session.authProvider,
                  normalizedDocEmail == normalizedSessionEmail else {
                return nil
            }
            return doc
        }()
        let existingDocMismatched = (rawExistingDoc != nil && existingDoc == nil)

        var resolvedGemini = localAccountOverride?.geminiApiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedOpenAI = localAccountOverride?.openaiApiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedOpenRouter = localAccountOverride?.openRouterApiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let encrypted = existingDoc?.encryptedCredentials,
           let decrypted = try? encrypted.decrypt(uid: session.uid, projectId: backend.projectId) {
            if let cloudGemini = decrypted.geminiApiKey, !cloudGemini.isEmpty {
                resolvedGemini = cloudGemini
            }
            if let cloudOpenAI = decrypted.openaiApiKey, !cloudOpenAI.isEmpty {
                resolvedOpenAI = cloudOpenAI
            }
            if let cloudOpenRouter = decrypted.openRouterApiKey, !cloudOpenRouter.isEmpty {
                resolvedOpenRouter = cloudOpenRouter
            }
        }

        let createdAt = existingDoc?.createdAt ?? localAccountOverride?.createdAt ?? now
        let resolvedName: String = {
            if !session.displayName.isEmpty { return session.displayName }
            if let docName = existingDoc?.displayName, !docName.isEmpty { return docName }
            if let localName = localAccountOverride?.displayName, !localName.isEmpty { return localName }
            return session.email.components(separatedBy: "@").first ?? "User"
        }()

        let inMemoryAccount = StoredUserAccount(
            id: session.uid,
            email: session.email,
            displayName: resolvedName,
            avatarUrl: session.avatarUrl ?? existingDoc?.avatarUrl ?? localAccountOverride?.avatarUrl,
            authProvider: session.authProvider,
            passwordHash: nil,
            salt: nil,
            googleSubjectId: googleSubjectId ?? localAccountOverride?.googleSubjectId,
            geminiApiKey: resolvedGemini?.isEmpty == true ? nil : resolvedGemini,
            openaiApiKey: resolvedOpenAI?.isEmpty == true ? nil : resolvedOpenAI,
            openRouterApiKey: resolvedOpenRouter?.isEmpty == true ? nil : resolvedOpenRouter,
            createdAt: createdAt,
            lastLoginAt: now
        )

        let localStorageAccount = StoredUserAccount(
            id: session.uid,
            email: session.email,
            displayName: resolvedName,
            avatarUrl: inMemoryAccount.avatarUrl,
            authProvider: session.authProvider,
            passwordHash: nil,
            salt: nil,
            googleSubjectId: inMemoryAccount.googleSubjectId,
            geminiApiKey: nil,
            openaiApiKey: nil,
            openRouterApiKey: nil,
            createdAt: createdAt,
            lastLoginAt: now
        )

        let syncedSettings: SyncedUserSettings
        if let remoteSettings = existingDoc?.settings {
            syncedSettings = remoteSettings
        } else if let migratedLocal = localAccountOverride, updatesAppState {
            syncedSettings = targetAppState.savedSyncedSettings(
                accountID: migratedLocal.id,
                authProvider: migratedLocal.authProvider
            )
        } else {
            syncedSettings = .defaults
        }
        let encryptedCreds = try EncryptedCloudCredentials.encrypt(
            geminiApiKey: inMemoryAccount.geminiApiKey,
            openaiApiKey: inMemoryAccount.openaiApiKey,
            openRouterApiKey: inMemoryAccount.openRouterApiKey,
            uid: session.uid,
            projectId: backend.projectId,
            updatedAt: now
        )

        let document = FirebaseUserDocument(
            uid: session.uid,
            email: session.email,
            displayName: resolvedName,
            avatarUrl: inMemoryAccount.avatarUrl,
            authProvider: session.authProvider,
            settings: syncedSettings,
            encryptedCredentials: encryptedCreds,
            createdAt: createdAt,
            updatedAt: now,
            lastLoginAt: now
        )
        if existingDocMismatched {
            try? await backend.deleteUserDocument(uid: session.uid, idToken: session.idToken)
            try verifyAuthAttemptActive(attemptID)
        }
        try await backend.upsertUserDocument(document, idToken: session.idToken, requireExistingDocument: false)
        try verifyAuthAttemptActive(attemptID)

        try storage.saveFirebaseSession(session, allowWhenRevoked: true)
        try storage.saveFirebaseAccount(localStorageAccount)
        let existingLocalAtEmail = try? storage.getAccount(byEmail: session.email)
        let shouldUpdateLocalRecord: Bool = {
            guard let existing = existingLocalAtEmail else { return true }
            if localAccountOverride != nil { return true }
            return existing.id == session.uid && existing.authProvider == session.authProvider
        }()
        if shouldUpdateLocalRecord {
            try storage.saveAccount(localStorageAccount)
        }
        try? storage.purgeLegacyKeys()
        try storage.saveActiveSession(email: session.email)

        self.lastKnownCreatedAt = createdAt
        self.lastKnownSettings = syncedSettings
        self.cloudSyncState = .synced(now)
        finalizeLocalAuthentication(with: inMemoryAccount, firebaseSession: session)

        if updatesAppState {
            targetAppState.applySyncedSettings(syncedSettings)
        }
    }

    private func finalizeLocalAuthentication(
        with account: StoredUserAccount,
        firebaseSession: FirebaseAuthSession?
    ) {
        cloudSyncTask?.cancel()
        cloudSyncTask = nil
        launchRefreshTask?.cancel()
        launchRefreshTask = nil
        deletingSessionID = nil
        isDeletingAccount = false
        self.firebaseSession = firebaseSession
        self.currentUser = account.toProfile()
        self.isAuthenticated = true
        self.sessionID = UUID()
        self.showGoogleSheet = false
        self.errorMessage = nil
        self.onAuthStateChanged?(true)
        if updatesAppState {
            targetAppState.synchronizeAuthentication(using: self)
        }
    }

    @discardableResult
    public func scheduleLaunchCloudRefresh() -> Task<Void, Never>? {
        launchRefreshTask?.cancel()
        launchRefreshTask = nil
        guard isAuthenticated, isFirebaseConfigured else { return nil }
        let expectedSessionID = self.sessionID
        let task = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.sessionID == expectedSessionID else { return }
            await self.refreshFromCloudOnLaunch()
            if self.sessionID == expectedSessionID {
                self.launchRefreshTask = nil
            }
        }
        launchRefreshTask = task
        return task
    }

    private func handleTerminalSessionError(_ error: AuthError, expectedSessionID: UUID) {
        guard self.sessionID == expectedSessionID, self.isAuthenticated else { return }
        signOut()
        self.errorMessage = error.localizedDescription
    }

    public func refreshFromCloudOnLaunch() async {
        guard isAuthenticated,
              let backend = firebaseBackend,
              let currentSession = firebaseSession,
              let currentEmail = currentUser?.email else {
            return
        }
        let capturedSessionID = self.sessionID
        do {
            let activeSession = try await validFirebaseSession(
                currentSession,
                using: backend,
                expectedSessionID: capturedSessionID,
                forceRefresh: true
            )
            guard self.sessionID == capturedSessionID, self.isAuthenticated, !Task.isCancelled else { return }
            guard activeSession.emailVerified else {
                handleTerminalSessionError(.emailNotVerified, expectedSessionID: capturedSessionID)
                return
            }

            let cloudDoc = try await backend.fetchUserDocument(uid: activeSession.uid, idToken: activeSession.idToken)
            guard self.sessionID == capturedSessionID, self.isAuthenticated, !Task.isCancelled else { return }

            if let cloudDoc {
                let normalizedDocEmail = cloudDoc.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let normalizedCurrentEmail = currentEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard let activeUser = self.currentUser,
                      cloudDoc.uid == activeSession.uid,
                      cloudDoc.uid == activeUser.id,
                      normalizedDocEmail == normalizedCurrentEmail,
                      cloudDoc.authProvider == activeUser.authProvider else {
                    self.cloudSyncState = .failed("Cloud profile identity mismatch; refused remote hydration.")
                    return
                }
                self.lastKnownCreatedAt = cloudDoc.createdAt
                if let settings = cloudDoc.settings {
                    self.lastKnownSettings = settings
                    if updatesAppState {
                        targetAppState.applySyncedSettings(settings)
                    }
                }
                if let creds = cloudDoc.encryptedCredentials,
                   let decrypted = try? creds.decrypt(uid: activeSession.uid, projectId: backend.projectId) {
                    var keyChanged = false
                    let cloudGemini = decrypted.geminiApiKey?.isEmpty == true ? nil : decrypted.geminiApiKey
                    let cloudOpenAI = decrypted.openaiApiKey?.isEmpty == true ? nil : decrypted.openaiApiKey
                    let cloudOpenRouter = decrypted.openRouterApiKey?.isEmpty == true ? nil : decrypted.openRouterApiKey
                    if cloudGemini != currentUser?.geminiApiKey {
                        currentUser?.geminiApiKey = cloudGemini
                        if updatesAppState { targetAppState.hydrateProviderKey(cloudGemini ?? "", for: .gemini) }
                        keyChanged = true
                    }
                    if cloudOpenAI != currentUser?.openaiApiKey {
                        currentUser?.openaiApiKey = cloudOpenAI
                        if updatesAppState { targetAppState.hydrateProviderKey(cloudOpenAI ?? "", for: .openAI) }
                        keyChanged = true
                    }
                    if cloudOpenRouter != currentUser?.openRouterApiKey {
                        currentUser?.openRouterApiKey = cloudOpenRouter
                        if updatesAppState { targetAppState.hydrateProviderKey(cloudOpenRouter ?? "", for: .openRouter) }
                        keyChanged = true
                    }
                    if var existingAccount = try? storage.getAccount(byEmail: currentEmail),
                       existingAccount.id == activeUser.id,
                       (existingAccount.geminiApiKey != nil || existingAccount.openaiApiKey != nil || existingAccount.openRouterApiKey != nil || existingAccount.passwordHash != nil || existingAccount.salt != nil) {
                        existingAccount.geminiApiKey = nil
                        existingAccount.openaiApiKey = nil
                        existingAccount.openRouterApiKey = nil
                        existingAccount.passwordHash = nil
                        existingAccount.salt = nil
                        try? storage.saveAccount(existingAccount)
                    }
                    if keyChanged {
                        objectWillChange.send()
                    }
                }
                self.cloudSyncState = .synced(Date())
            }
        } catch is CancellationError {
            // Cancelled due to sign-out or session transition.
        } catch AuthError.sessionRevoked {
            handleTerminalSessionError(.sessionRevoked, expectedSessionID: capturedSessionID)
        } catch AuthError.emailNotVerified {
            handleTerminalSessionError(.emailNotVerified, expectedSessionID: capturedSessionID)
        } catch {
            if self.sessionID == capturedSessionID, self.isAuthenticated {
                self.cloudSyncState = .failed(error.localizedDescription)
            }
        }
    }

    public func retryCloudSync() async {
        guard !isDeletingAccount else { return }
        await syncCloudState(settings: nil)
    }

    private func awaitTask(_ pending: Task<Void, Never>, timeoutSeconds: Double) async {
        let clampedTimeout = max(0.05, timeoutSeconds)
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await withTaskCancellationHandler {
                    await pending.value
                } onCancel: {
                    pending.cancel()
                }
                return true
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(clampedTimeout * 1_000_000_000))
                return false
            }
            let finishedBeforeTimeout = await group.next() ?? false
            if !finishedBeforeTimeout {
                pending.cancel()
            }
            group.cancelAll()
        }
    }

    public func waitForPendingCloudSync(timeoutSeconds: Double = 2.5) async {
        let tasks = [cloudSyncTask, pendingSignOutFlushTask].compactMap { $0 }
        guard !tasks.isEmpty else { return }
        let clampedTimeout = max(0.05, timeoutSeconds)
        let deadline = Date().addingTimeInterval(clampedTimeout)
        for task in tasks {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                task.cancel()
                continue
            }
            await awaitTask(task, timeoutSeconds: remaining)
        }
    }

    public func scheduleCloudSettingsSync(_ settings: SyncedUserSettings) {
        guard !isDeletingAccount else { return }
        self.lastKnownSettings = settings
        guard firebaseBackend != nil, firebaseSession != nil, isAuthenticated else { return }
        cloudSyncTask?.cancel()
        cloudSyncTaskID &+= 1
        let taskID = cloudSyncTaskID
        cloudSyncTask = Task { @MainActor [weak self] in
            defer {
                if let self, self.cloudSyncTaskID == taskID {
                    self.cloudSyncTask = nil
                }
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self, !self.isDeletingAccount else { return }
            await self.performCloudSync(settings: settings)
        }
    }

    public func syncCloudState(settings: SyncedUserSettings? = nil) async {
        guard !isDeletingAccount else { return }
        if let settings {
            self.lastKnownSettings = settings
        }
        cloudSyncTask?.cancel()
        cloudSyncTaskID &+= 1
        let taskID = cloudSyncTaskID
        let task = Task { @MainActor [weak self] in
            defer {
                if let self, self.cloudSyncTaskID == taskID {
                    self.cloudSyncTask = nil
                }
            }
            guard !Task.isCancelled, let self, !self.isDeletingAccount else { return }
            await self.performCloudSync(settings: settings)
        }
        cloudSyncTask = task
        await task.value
    }

    private func performCloudSync(settings: SyncedUserSettings? = nil) async {
        guard !isDeletingAccount,
              let backend = firebaseBackend,
              let currentSession = firebaseSession,
              let user = currentUser,
              isAuthenticated else {
            return
        }
        let capturedSessionID = self.sessionID
        cloudSyncState = .syncing
        do {
            let activeSession = try await validFirebaseSession(
                currentSession,
                using: backend,
                expectedSessionID: capturedSessionID
            )
            guard !isDeletingAccount, self.sessionID == capturedSessionID, self.isAuthenticated, !Task.isCancelled else { return }
            guard activeSession.emailVerified else {
                handleTerminalSessionError(.emailNotVerified, expectedSessionID: capturedSessionID)
                return
            }
            guard let liveUser = self.currentUser,
                  activeSession.uid == liveUser.id,
                  activeSession.uid == user.id else {
                handleTerminalSessionError(.sessionRevoked, expectedSessionID: capturedSessionID)
                return
            }

            let now = Date()
            let createdAt = lastKnownCreatedAt ?? liveUser.createdAt
            let effectiveSettings = settings
                ?? lastKnownSettings
                ?? (updatesAppState ? targetAppState.currentSyncedSettings() : nil)
            let encrypted = try EncryptedCloudCredentials.encrypt(
                geminiApiKey: liveUser.geminiApiKey,
                openaiApiKey: liveUser.openaiApiKey,
                openRouterApiKey: liveUser.openRouterApiKey,
                uid: activeSession.uid,
                projectId: backend.projectId,
                updatedAt: now
            )

            let document = FirebaseUserDocument(
                uid: activeSession.uid,
                email: liveUser.email,
                displayName: liveUser.displayName,
                avatarUrl: liveUser.avatarUrl,
                authProvider: liveUser.authProvider,
                settings: effectiveSettings,
                encryptedCredentials: encrypted,
                createdAt: createdAt,
                updatedAt: now,
                lastLoginAt: liveUser.lastLoginAt
            )
            guard !isDeletingAccount, self.sessionID == capturedSessionID, self.isAuthenticated, !Task.isCancelled else { return }
            try await backend.upsertUserDocument(document, idToken: activeSession.idToken, requireExistingDocument: true)
            guard !isDeletingAccount, self.sessionID == capturedSessionID, self.isAuthenticated, !Task.isCancelled else { return }
            self.lastKnownCreatedAt = createdAt
            self.lastKnownSettings = effectiveSettings
            self.cloudSyncState = .synced(now)
        } catch is CancellationError {
            // Superseded by a newer sync task.
        } catch AuthError.sessionRevoked {
            handleTerminalSessionError(.sessionRevoked, expectedSessionID: capturedSessionID)
        } catch AuthError.emailNotVerified {
            handleTerminalSessionError(.emailNotVerified, expectedSessionID: capturedSessionID)
        } catch {
            guard !isDeletingAccount, self.sessionID == capturedSessionID, self.isAuthenticated else { return }
            self.cloudSyncState = .failed(error.localizedDescription)
        }
    }

    private func validFirebaseSession(
        _ session: FirebaseAuthSession,
        using backend: any FirebaseBackendClient,
        expectedSessionID: UUID,
        forceRefresh: Bool = false
    ) async throws -> FirebaseAuthSession {
        guard self.sessionID == expectedSessionID, self.isAuthenticated, !Task.isCancelled else {
            throw CancellationError()
        }
        guard forceRefresh || session.isExpired || !session.emailVerified else {
            guard self.currentUser?.id == session.uid else {
                throw AuthError.sessionRevoked
            }
            return session
        }
        let refreshed = try await backend.refreshSession(refreshToken: session.refreshToken)
        guard self.sessionID == expectedSessionID, self.isAuthenticated, !Task.isCancelled else {
            throw CancellationError()
        }
        guard refreshed.uid == session.uid, self.currentUser?.id == refreshed.uid else {
            throw AuthError.sessionRevoked
        }
        try storage.saveFirebaseSession(refreshed)
        self.firebaseSession = refreshed
        return refreshed
    }

    // MARK: - Per-User Provider API Keys

    public func saveGeminiApiKey(_ apiKey: String) throws {
        try saveProviderApiKey(apiKey, for: .gemini)
    }

    public func saveOpenAIApiKey(_ apiKey: String) throws {
        try saveProviderApiKey(apiKey, for: .openAI)
    }

    public func saveOpenRouterApiKey(_ apiKey: String) throws {
        try saveProviderApiKey(apiKey, for: .openRouter)
    }

    private func saveProviderApiKey(_ apiKey: String, for provider: AIProvider) throws {
        guard !isDeletingAccount else {
            throw AuthError.backendError("Account deletion is in progress.")
        }
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let email = currentUser?.email else { throw AuthError.unauthenticated }
        let normalized = trimmed.isEmpty ? nil : trimmed

        if firebaseBackend == nil {
            switch provider {
            case .gemini: try storage.updateGeminiApiKey(forEmail: email, apiKey: trimmed)
            case .openAI: try storage.updateOpenAIApiKey(forEmail: email, apiKey: trimmed)
            case .openRouter: try storage.updateOpenRouterApiKey(forEmail: email, apiKey: trimmed)
            }
        } else if (try? storage.getAccount(byEmail: email))?.id == currentUser?.id {
            switch provider {
            case .gemini: try? storage.updateGeminiApiKey(forEmail: email, apiKey: "")
            case .openAI: try? storage.updateOpenAIApiKey(forEmail: email, apiKey: "")
            case .openRouter: try? storage.updateOpenRouterApiKey(forEmail: email, apiKey: "")
            }
        }

        if trimmed.isEmpty {
            try? storage.purgeLegacyKeys()
        }

        switch provider {
        case .gemini: currentUser?.geminiApiKey = normalized
        case .openAI: currentUser?.openaiApiKey = normalized
        case .openRouter: currentUser?.openRouterApiKey = normalized
        }

        if updatesAppState { targetAppState.hydrateProviderKey(trimmed, for: provider) }
        objectWillChange.send()

        if firebaseBackend != nil, firebaseSession != nil {
            cloudSyncTask?.cancel()
            cloudSyncTaskID &+= 1
            let taskID = cloudSyncTaskID
            cloudSyncTask = Task { @MainActor [weak self] in
                defer {
                    if let self, self.cloudSyncTaskID == taskID {
                        self.cloudSyncTask = nil
                    }
                }
                guard let self, !Task.isCancelled, !self.isDeletingAccount else { return }
                await self.performCloudSync(settings: nil)
            }
        }
    }

    // MARK: - Sign Out & Account Deletion

    public func signOutAsync() async {
        struct SignOutFlushSnapshot: Sendable {
            let backend: any FirebaseBackendClient
            let session: FirebaseAuthSession
            let document: FirebaseUserDocument
        }

        let flushSnapshot: SignOutFlushSnapshot? = {
            guard !isDeletingAccount,
                  let backend = firebaseBackend,
                  let currentSession = firebaseSession,
                  let user = currentUser,
                  isAuthenticated,
                  cloudSyncTask != nil,
                  currentSession.uid == user.id else {
                return nil
            }
            let now = Date()
            let createdAt = lastKnownCreatedAt ?? user.createdAt
            let effectiveSettings = lastKnownSettings
                ?? (updatesAppState ? targetAppState.currentSyncedSettings() : nil)
            guard let encrypted = try? EncryptedCloudCredentials.encrypt(
                geminiApiKey: user.geminiApiKey,
                openaiApiKey: user.openaiApiKey,
                openRouterApiKey: user.openRouterApiKey,
                uid: currentSession.uid,
                projectId: backend.projectId,
                updatedAt: now
            ) else {
                return nil
            }
            let document = FirebaseUserDocument(
                uid: currentSession.uid,
                email: user.email,
                displayName: user.displayName,
                avatarUrl: user.avatarUrl,
                authProvider: user.authProvider,
                settings: effectiveSettings,
                encryptedCredentials: encrypted,
                createdAt: createdAt,
                updatedAt: now,
                lastLoginAt: user.lastLoginAt
            )
            return SignOutFlushSnapshot(backend: backend, session: currentSession, document: document)
        }()

        // Revoke local session storage and clear RAM state synchronously BEFORE any network I/O.
        signOut()

        guard let snapshot = flushSnapshot else { return }

        pendingSignOutFlushTask?.cancel()
        pendingSignOutFlushTaskID &+= 1
        let flushID = pendingSignOutFlushTaskID
        let flushTask = Task { @MainActor [weak self] in
            defer {
                if let self, self.pendingSignOutFlushTaskID == flushID {
                    self.pendingSignOutFlushTask = nil
                }
            }
            guard !Task.isCancelled else { return }
            do {
                let effectiveSession: FirebaseAuthSession
                if snapshot.session.isExpired || !snapshot.session.emailVerified {
                    let refreshed = try await snapshot.backend.refreshSession(refreshToken: snapshot.session.refreshToken)
                    guard !Task.isCancelled, refreshed.uid == snapshot.session.uid, refreshed.emailVerified else { return }
                    effectiveSession = refreshed
                } else {
                    effectiveSession = snapshot.session
                }
                guard !Task.isCancelled else { return }
                try await snapshot.backend.upsertUserDocument(
                    snapshot.document,
                    idToken: effectiveSession.idToken,
                    requireExistingDocument: true
                )
            } catch {
                // Best-effort post-sign-out flush; local session is already revoked.
            }
        }
        pendingSignOutFlushTask = flushTask
        await awaitTask(flushTask, timeoutSeconds: 2.5)
    }

    public func signOut() {
        authAttemptID &+= 1
        isLoading = false
        cloudSyncTask?.cancel()
        cloudSyncTask = nil
        launchRefreshTask?.cancel()
        launchRefreshTask = nil
        lastKnownCreatedAt = nil
        lastKnownSettings = nil
        firebaseSession = nil
        cloudSyncState = .idle
        do { try storage.clearActiveSession() }
        catch { self.errorMessage = CredentialStorageError.unavailable.localizedDescription }
        self.sessionID = UUID()
        self.currentUser = nil
        self.isAuthenticated = false
        self.showGoogleSheet = false
        self.onAuthStateChanged?(false)
        if updatesAppState {
            targetAppState.synchronizeAuthentication(using: self)
        }
    }

    public func deleteCurrentAccount() throws {
        guard isAuthenticated, let deletedUser = currentUser else {
            let error = AuthError.unauthenticated
            self.errorMessage = error.localizedDescription
            throw error
        }
        let email = deletedUser.email
        authAttemptID &+= 1
        launchRefreshTask?.cancel()
        launchRefreshTask = nil
        if updatesAppState {
            targetAppState.onSessionStopRequested?()
        }
        do {
            if firebaseBackend != nil {
                try storage.deleteFirebaseAccount(uid: deletedUser.id)
            }
            if firebaseBackend == nil || (try? storage.getAccount(byEmail: email))?.id == deletedUser.id {
                try storage.deleteAccount(email: email)
            }
        } catch {
            self.errorMessage = CredentialStorageError.unavailable.localizedDescription
            throw error
        }
        if (try? storage.loadAccounts().isEmpty) == true && (try? storage.loadFirebaseAccounts().isEmpty) == true {
            try? storage.purgeLegacyKeys()
        }
        if updatesAppState {
            targetAppState.clearScopedPreferences(for: deletedUser)
        }
        signOut()
    }

    public func deleteCurrentAccountAsync() async throws {
        guard !isDeletingAccount else {
            throw AuthError.backendError("Account deletion is already in progress.")
        }
        guard isAuthenticated, let deletedUser = currentUser else {
            let error = AuthError.unauthenticated
            self.errorMessage = error.localizedDescription
            throw error
        }
        let email = deletedUser.email
        let capturedSessionID = self.sessionID
        let targetUID: String? = deletedUser.id
        isDeletingAccount = true
        deletingSessionID = capturedSessionID
        defer {
            if self.deletingSessionID == capturedSessionID {
                self.deletingSessionID = nil
                self.isDeletingAccount = false
            }
        }

        authAttemptID &+= 1
        launchRefreshTask?.cancel()
        launchRefreshTask = nil
        let previousSync = cloudSyncTask
        cloudSyncTask?.cancel()
        cloudSyncTask = nil
        pendingSignOutFlushTask?.cancel()
        pendingSignOutFlushTask = nil
        if updatesAppState {
            targetAppState.onSessionStopRequested?()
        }

        if let previousSync {
            await previousSync.value
        }
        guard self.sessionID == capturedSessionID, self.isAuthenticated else {
            throw CancellationError()
        }

        var cloudAccountDeleted = false
        if let backend = firebaseBackend {
            guard let currentSession = firebaseSession else {
                handleTerminalSessionError(.sessionRevoked, expectedSessionID: capturedSessionID)
                throw AuthError.sessionRevoked
            }
            do {
                let activeSession = try await validFirebaseSession(
                    currentSession,
                    using: backend,
                    expectedSessionID: capturedSessionID
                )
                guard self.sessionID == capturedSessionID, self.isAuthenticated else {
                    throw CancellationError()
                }
                guard activeSession.emailVerified else {
                    throw AuthError.emailNotVerified
                }
                try await backend.deleteUserDocument(uid: activeSession.uid, idToken: activeSession.idToken)
                guard self.sessionID == capturedSessionID, self.isAuthenticated else {
                    throw CancellationError()
                }
                try await backend.deleteAuthAccount(idToken: activeSession.idToken)
                cloudAccountDeleted = true
            } catch is CancellationError {
                throw CancellationError()
            } catch AuthError.sessionRevoked {
                handleTerminalSessionError(.sessionRevoked, expectedSessionID: capturedSessionID)
                throw AuthError.sessionRevoked
            } catch AuthError.emailNotVerified {
                handleTerminalSessionError(.emailNotVerified, expectedSessionID: capturedSessionID)
                throw AuthError.emailNotVerified
            } catch {
                if self.sessionID == capturedSessionID {
                    self.errorMessage = error.localizedDescription
                }
                throw error
            }
        }

        let stillSameSession = (self.sessionID == capturedSessionID && self.isAuthenticated)
        do {
            if firebaseBackend != nil, let uid = targetUID {
                try storage.deleteFirebaseAccount(uid: uid)
            }
            if firebaseBackend == nil || (try? storage.getAccount(byEmail: email))?.id == targetUID {
                try storage.deleteAccount(email: email)
            }
        } catch {
            if updatesAppState && cloudAccountDeleted && (stillSameSession || currentUser?.id != deletedUser.id || currentUser?.authProvider != deletedUser.authProvider) {
                targetAppState.clearScopedPreferences(for: deletedUser)
            }
            if cloudAccountDeleted && self.sessionID == capturedSessionID && self.isAuthenticated {
                signOut()
            }
            if self.sessionID == capturedSessionID || !self.isAuthenticated {
                self.errorMessage = CredentialStorageError.unavailable.localizedDescription
            }
            throw error
        }
        if (try? storage.loadAccounts().isEmpty) == true && (try? storage.loadFirebaseAccounts().isEmpty) == true {
            try? storage.purgeLegacyKeys()
        }
        if updatesAppState && (stillSameSession || currentUser?.id != deletedUser.id || currentUser?.authProvider != deletedUser.authProvider) {
            targetAppState.clearScopedPreferences(for: deletedUser)
        }
        if self.sessionID == capturedSessionID && self.isAuthenticated {
            signOut()
        }
    }

    // MARK: - Validation

    private func isValidEmail(_ email: String) -> Bool {
        let emailRegex = #"^[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,64}$"#
        let predicate = NSPredicate(format: "SELF MATCHES %@", emailRegex)
        return predicate.evaluate(with: email)
    }
}
