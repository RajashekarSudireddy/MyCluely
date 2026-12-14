import Foundation
import AuthenticationServices
import CryptoKit
import Darwin

final class MemoryCredentials: CredentialStore, @unchecked Sendable {
    var values: [String: Data] = [:]
    var failWrites = false
    var failReads = false
    var failRemovals = false
    var writeCount = 0
    func read(_ key: String) throws -> Data? {
        if failReads { throw CredentialStorageError.unavailable }
        return values[key]
    }
    func write(_ key: String, data: Data) throws {
        if failWrites { throw CredentialStorageError.unavailable }
        values[key] = data
        writeCount += 1
    }
    func remove(_ key: String) throws {
        if failRemovals { throw CredentialStorageError.unavailable }
        values.removeValue(forKey: key)
    }
}

final class MockFirebaseBackend: FirebaseBackendClient, @unchecked Sendable {
    let projectId = "mock-firebase-project"
    private let lock = NSLock()
    var passwordsByEmail: [String: String] = [:]
    var verifiedEmails: Set<String> = []
    var verificationEmailsSent: [String] = []
    var overrideUidByEmail: [String: String] = [:]
    var sessionsByUid: [String: FirebaseAuthSession] = [:]
    var documentsByUid: [String: FirebaseUserDocument] = [:]
    var refreshCount = 0
    var failNextSignInError: AuthError?
    var failNextRefreshError: AuthError?
    var failNextFetchError: AuthError?
    var failNextUpsertError: AuthError?
    var failNextDeleteDocumentError: AuthError?
    var failNextDeleteAuthError: AuthError?
    var deletedUids: [String] = []
    var overrideNextRefreshedUid: String?
    var lastUpsertRequireExistingDocument: Bool?
    private var suspendNextRefresh = false
    private var refreshResumeContinuation: CheckedContinuation<Void, Never>?
    private var refreshEnteredContinuation: CheckedContinuation<Void, Never>?
    private var suspendNextSignIn = false
    private var signInResumeContinuation: CheckedContinuation<Void, Never>?
    private var signInEnteredContinuation: CheckedContinuation<Void, Never>?
    private var suspendNextUpsert = false
    private var upsertResumeContinuation: CheckedContinuation<Void, Error>?
    private var upsertEnteredContinuation: CheckedContinuation<Void, Never>?
    private var suspendNextDeleteAuth = false
    private var deleteAuthResumeContinuation: CheckedContinuation<Void, Never>?
    private var deleteAuthEnteredContinuation: CheckedContinuation<Void, Never>?

    private func syncLocked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    func armRefreshBarrier() {
        syncLocked { suspendNextRefresh = true }
    }

    func waitForRefreshEntry() async {
        await withCheckedContinuation { cont in
            let alreadyEntered = syncLocked { () -> Bool in
                if refreshResumeContinuation != nil { return true }
                refreshEnteredContinuation = cont
                return false
            }
            if alreadyEntered { cont.resume() }
        }
    }

    func releaseRefreshBarrier() {
        let cont = syncLocked { () -> CheckedContinuation<Void, Never>? in
            let c = refreshResumeContinuation
            refreshResumeContinuation = nil
            return c
        }
        cont?.resume()
    }

    func armSignInBarrier() {
        syncLocked { suspendNextSignIn = true }
    }

    func waitForSignInEntry() async {
        await withCheckedContinuation { cont in
            let alreadyEntered = syncLocked { () -> Bool in
                if signInResumeContinuation != nil { return true }
                signInEnteredContinuation = cont
                return false
            }
            if alreadyEntered { cont.resume() }
        }
    }

    func releaseSignInBarrier() {
        let cont = syncLocked { () -> CheckedContinuation<Void, Never>? in
            let c = signInResumeContinuation
            signInResumeContinuation = nil
            return c
        }
        cont?.resume()
    }

    func armUpsertBarrier() {
        syncLocked { suspendNextUpsert = true }
    }

    func waitForUpsertEntry() async {
        await withCheckedContinuation { cont in
            let alreadyEntered = syncLocked { () -> Bool in
                if upsertResumeContinuation != nil { return true }
                upsertEnteredContinuation = cont
                return false
            }
            if alreadyEntered { cont.resume() }
        }
    }

    func releaseUpsertBarrier() {
        let cont = syncLocked { () -> CheckedContinuation<Void, Error>? in
            let c = upsertResumeContinuation
            upsertResumeContinuation = nil
            return c
        }
        cont?.resume()
    }

    func armDeleteAuthBarrier() {
        syncLocked { suspendNextDeleteAuth = true }
    }

    func waitForDeleteAuthEntry() async {
        await withCheckedContinuation { cont in
            let alreadyEntered = syncLocked { () -> Bool in
                if deleteAuthResumeContinuation != nil { return true }
                deleteAuthEnteredContinuation = cont
                return false
            }
            if alreadyEntered { cont.resume() }
        }
    }

    func releaseDeleteAuthBarrier() {
        let cont = syncLocked { () -> CheckedContinuation<Void, Never>? in
            let c = deleteAuthResumeContinuation
            deleteAuthResumeContinuation = nil
            return c
        }
        cont?.resume()
    }

    func markEmailVerified(_ email: String) {
        syncLocked {
            let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            verifiedEmails.insert(normalized)
            for (uid, var session) in sessionsByUid where session.email == normalized {
                session.emailVerified = true
                sessionsByUid[uid] = session
            }
        }
    }

    func markEmailUnverified(_ email: String) {
        syncLocked {
            let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            verifiedEmails.remove(normalized)
            for (uid, var session) in sessionsByUid where session.email == normalized {
                session.emailVerified = false
                sessionsByUid[uid] = session
            }
        }
    }

    func sendEmailVerification(idToken: String) async throws {
        syncLocked {
            if let session = sessionsByUid.values.first(where: { $0.idToken == idToken }) {
                verificationEmailsSent.append(session.email)
            } else {
                verificationEmailsSent.append("unknown")
            }
        }
    }

    func signUp(email: String, password: String, displayName: String) async throws -> FirebaseAuthSession {
        let session = try syncLocked { () -> FirebaseAuthSession in
            let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if passwordsByEmail[normalized] != nil {
                throw AuthError.userAlreadyExists
            }
            let uid = overrideUidByEmail[normalized] ?? ("uid-" + normalized.replacingOccurrences(of: "@", with: "-"))
            passwordsByEmail[normalized] = password
            let issuedIdToken = ["id", "token", uid, "1"].joined(separator: "-")
            let issuedRefreshToken = ["refresh", "token", uid].joined(separator: "-")
            let session = FirebaseAuthSession(
                uid: uid,
                email: normalized,
                displayName: displayName,
                authProvider: .emailPassword,
                idToken: issuedIdToken,
                refreshToken: issuedRefreshToken,
                expiresAt: Date().addingTimeInterval(3600),
                emailVerified: false
            )
            sessionsByUid[uid] = session
            return session
        }
        try await sendEmailVerification(idToken: session.idToken)
        return session
    }

    func signIn(email: String, password: String) async throws -> FirebaseAuthSession {
        let shouldSuspend = syncLocked { () -> Bool in
            if suspendNextSignIn {
                suspendNextSignIn = false
                return true
            }
            return false
        }
        if shouldSuspend {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                let enteredCont = syncLocked { () -> CheckedContinuation<Void, Never>? in
                    signInResumeContinuation = cont
                    let c = signInEnteredContinuation
                    signInEnteredContinuation = nil
                    return c
                }
                enteredCont?.resume()
            }
        }
        let (session, isVerified) = try syncLocked { () -> (FirebaseAuthSession, Bool) in
            if let err = failNextSignInError {
                failNextSignInError = nil
                throw err
            }
            let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard let storedPassword = passwordsByEmail[normalized] else {
                throw AuthError.userNotFound
            }
            guard storedPassword == password else {
                throw AuthError.incorrectPassword
            }
            let uid = overrideUidByEmail[normalized] ?? ("uid-" + normalized.replacingOccurrences(of: "@", with: "-"))
            let existing = sessionsByUid[uid]
            let verified = verifiedEmails.contains(normalized)
            let issuedIdToken = ["id", "token", uid, "2"].joined(separator: "-")
            let issuedRefreshToken = ["refresh", "token", uid].joined(separator: "-")
            let session = FirebaseAuthSession(
                uid: uid,
                email: normalized,
                displayName: existing?.displayName ?? "Firebase User",
                authProvider: .emailPassword,
                idToken: issuedIdToken,
                refreshToken: issuedRefreshToken,
                expiresAt: Date().addingTimeInterval(3600),
                emailVerified: verified
            )
            sessionsByUid[uid] = session
            return (session, verified)
        }
        guard isVerified else {
            try? await sendEmailVerification(idToken: session.idToken)
            throw AuthError.emailNotVerified
        }
        return session
    }

    func signInWithGoogle(
        idToken: String?,
        accessToken: String?,
        fallbackIdentity: GoogleUserIdentity
    ) async throws -> FirebaseAuthSession {
        try syncLocked {
            guard (idToken != nil && !idToken!.isEmpty) || (accessToken != nil && !accessToken!.isEmpty) else {
                throw AuthError.googleAuthFailed("Missing Google OAuth credential token.")
            }
            guard fallbackIdentity.emailVerified else {
                throw AuthError.googleAuthFailed("Google did not verify this account's email address.")
            }
            let normalized = fallbackIdentity.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let uid = overrideUidByEmail[normalized] ?? ("google-uid-" + fallbackIdentity.subjectId)
            let issuedIdToken = ["id", "token", uid, "1"].joined(separator: "-")
            let issuedRefreshToken = ["refresh", "token", uid].joined(separator: "-")
            verifiedEmails.insert(normalized)
            let session = FirebaseAuthSession(
                uid: uid,
                email: normalized,
                displayName: fallbackIdentity.displayName,
                avatarUrl: fallbackIdentity.avatarUrl,
                authProvider: .google,
                idToken: issuedIdToken,
                refreshToken: issuedRefreshToken,
                expiresAt: Date().addingTimeInterval(3600),
                emailVerified: true
            )
            sessionsByUid[uid] = session
            return session
        }
    }

    func refreshSession(refreshToken: String) async throws -> FirebaseAuthSession {
        let shouldSuspend = syncLocked { () -> Bool in
            if suspendNextRefresh {
                suspendNextRefresh = false
                return true
            }
            return false
        }
        if shouldSuspend {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                let enteredCont = syncLocked { () -> CheckedContinuation<Void, Never>? in
                    refreshResumeContinuation = cont
                    let c = refreshEnteredContinuation
                    refreshEnteredContinuation = nil
                    return c
                }
                enteredCont?.resume()
            }
        }
        return try syncLocked {
            refreshCount += 1
            if let err = failNextRefreshError {
                failNextRefreshError = nil
                throw err
            }
            guard let existing = sessionsByUid.values.first(where: { $0.refreshToken == refreshToken }) else {
                throw AuthError.sessionRevoked
            }
            guard verifiedEmails.contains(existing.email) else {
                throw AuthError.emailNotVerified
            }
            let targetUid = overrideNextRefreshedUid ?? existing.uid
            overrideNextRefreshedUid = nil
            let updated = FirebaseAuthSession(
                uid: targetUid,
                email: existing.email,
                displayName: existing.displayName,
                avatarUrl: existing.avatarUrl,
                authProvider: existing.authProvider,
                idToken: "refreshed-token-\(refreshCount)",
                refreshToken: existing.refreshToken,
                expiresAt: Date().addingTimeInterval(3600),
                emailVerified: true
            )
            sessionsByUid[existing.uid] = updated
            return updated
        }
    }

    func deleteAuthAccount(idToken: String) async throws {
        let shouldSuspend = syncLocked { () -> Bool in
            if suspendNextDeleteAuth {
                suspendNextDeleteAuth = false
                return true
            }
            return false
        }
        if shouldSuspend {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                let enteredCont = syncLocked { () -> CheckedContinuation<Void, Never>? in
                    deleteAuthResumeContinuation = cont
                    let c = deleteAuthEnteredContinuation
                    deleteAuthEnteredContinuation = nil
                    return c
                }
                enteredCont?.resume()
            }
        }
        try syncLocked {
            if let err = failNextDeleteAuthError {
                failNextDeleteAuthError = nil
                throw err
            }
            if let session = sessionsByUid.values.first(where: { $0.idToken == idToken }) {
                sessionsByUid.removeValue(forKey: session.uid)
                passwordsByEmail.removeValue(forKey: session.email)
                verifiedEmails.remove(session.email)
                deletedUids.append(session.uid)
            }
        }
    }

    func fetchUserDocument(uid: String, idToken: String) async throws -> FirebaseUserDocument? {
        try syncLocked {
            if let err = failNextFetchError {
                failNextFetchError = nil
                throw err
            }
            return documentsByUid[uid]
        }
    }

    func upsertUserDocument(_ document: FirebaseUserDocument, idToken: String, requireExistingDocument: Bool) async throws {
        let shouldSuspend = syncLocked { () -> Bool in
            if suspendNextUpsert {
                suspendNextUpsert = false
                return true
            }
            return false
        }
        if shouldSuspend {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    let alreadyCancelled = Task.isCancelled
                    let enteredCont = syncLocked { () -> CheckedContinuation<Void, Never>? in
                        if !alreadyCancelled {
                            upsertResumeContinuation = cont
                        }
                        let c = upsertEnteredContinuation
                        upsertEnteredContinuation = nil
                        return c
                    }
                    enteredCont?.resume()
                    if alreadyCancelled {
                        cont.resume(throwing: CancellationError())
                    }
                }
            } onCancel: {
                let cont = syncLocked { () -> CheckedContinuation<Void, Error>? in
                    let c = upsertResumeContinuation
                    upsertResumeContinuation = nil
                    return c
                }
                cont?.resume(throwing: CancellationError())
            }
        }
        try syncLocked {
            lastUpsertRequireExistingDocument = requireExistingDocument
            if let err = failNextUpsertError {
                failNextUpsertError = nil
                throw err
            }
            if requireExistingDocument && documentsByUid[document.uid] == nil {
                throw AuthError.backendError("Firestore document no longer exists (HTTP 404).")
            }
            documentsByUid[document.uid] = document
        }
    }

    func deleteUserDocument(uid: String, idToken: String) async throws {
        try syncLocked {
            if let err = failNextDeleteDocumentError {
                failNextDeleteDocumentError = nil
                throw err
            }
            _ = documentsByUid.removeValue(forKey: uid)
        }
    }
}

@main
struct AuthManagerTestsRunner {
    static func check(_ value: Bool, _ message: String) {
        precondition(value, message)
    }

    @MainActor
    static func main() async throws {
        let suiteName = "com.mycluely.security-tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let credentials = MemoryCredentials()
        let storage = AuthStorage(defaults: defaults, credentials: credentials)
        let manager = AuthManager(storage: storage, updatesAppState: false)
        let email = ["tester", "example.com"].joined(separator: "@")
        let password = ["fixture", "pw", "only"].joined(separator: "-")
        let salt = try storage.generateSalt()
        check(try salt.count == 32 && salt != storage.generateSalt(), "Unique 128-bit salts")
        let hash = try storage.hashPassword(password, salt: salt)
        check(hash.hasPrefix("pbkdf2-sha256$600000$"), "Slow password KDF")
        check(try storage.verifyPassword(password, salt: salt, expectedHash: hash), "Valid password")
        check(try !storage.verifyPassword("wrong-password", salt: salt, expectedHash: hash), "Reject wrong password")
        try await manager.signUpWithEmail(email: email, password: password, confirmPassword: password, displayName: "Test User")
        check(manager.isAuthenticated, "Sign-up succeeds after secure persistence")
        try manager.saveGeminiApiKey("mock-gemini-key")
        try manager.saveOpenAIApiKey("mock-openai-key")
        check(defaults.data(forKey: "mycluely_registered_accounts_v1") == nil, "No plaintext accounts")
        check(defaults.string(forKey: "mycluely_openai_api_key") == nil, "No plaintext provider key")
        check(defaults.string(forKey: "mycluely_active_session_email_v1") == nil, "No plaintext session")
        manager.signOut()
        check(try !manager.isAuthenticated && storage.getActiveSessionEmail() == nil, "Sign-out clears secure session")
        try await manager.signInWithEmail(email: email, password: password)
        check(manager.currentUser?.openaiApiKey == "mock-openai-key", "Per-account key restoration")
        do {
            try manager.authenticateWithGoogle(identity: GoogleUserIdentity(email: email, displayName: "Other", subjectId: "mock-subject"))
            preconditionFailure("Google must not auto-link an email/password account")
        } catch AuthError.googleAuthFailed { }
        let googleEmail = ["google", "example.com"].joined(separator: "@")
        let google = GoogleUserIdentity(email: googleEmail, displayName: "Google Test", subjectId: "mock-subject")
        try manager.authenticateWithGoogle(identity: google)
        check(manager.needsApiKey(for: .openAI), "Keys do not leak to another account")
        do {
            try manager.authenticateWithGoogle(identity: GoogleUserIdentity(email: google.email, displayName: "Other", subjectId: "different-subject"))
            preconditionFailure("Google subject mismatch must be rejected")
        } catch AuthError.googleAuthFailed { }
        credentials.failWrites = true
        do {
            try manager.saveOpenAIApiKey("mock-unsaved-key")
            preconditionFailure("Secure persistence failures must reach caller")
        } catch CredentialStorageError.unavailable { }
        check(manager.currentUser?.openaiApiKey == nil, "Failed write must not report a saved key")
        credentials.failWrites = false
        credentials.failReads = true
        do {
            let newEmail = ["new", "example.com"].joined(separator: "@")
            try storage.saveAccount(StoredUserAccount(email: newEmail, displayName: "New", authProvider: .emailPassword))
            preconditionFailure("Unreadable secure accounts must not be overwritten")
        } catch CredentialStorageError.unavailable { }
        credentials.failReads = false
        credentials.failRemovals = true
        manager.signOut()
        check(try storage.getActiveSessionEmail() == nil, "Revocation survives failed Keychain deletion")
        let relaunch = AuthManager(storage: storage, updatesAppState: false)
        check(!relaunch.isAuthenticated, "A failed deletion must not restore a revoked session")
        credentials.failRemovals = false
        print("PASS: hashing, account isolation, failed reads/writes/deletion, Google account binding, secure sessions")

        let legacySuiteName = suiteName + ".migration"
        let legacyDefaults = UserDefaults(suiteName: legacySuiteName)!
        defer { legacyDefaults.removePersistentDomain(forName: legacySuiteName) }
        let legacyHash = SHA256.hash(data: Data((salt + password).utf8)).map { String(format: "%02x", $0) }.joined()
        let account = StoredUserAccount(email: email, displayName: "Legacy", authProvider: .emailPassword,
                                       passwordHash: legacyHash, salt: salt, openaiApiKey: "mock-legacy-key")
        let legacyData = try JSONEncoder().encode([email: account])
        legacyDefaults.set(legacyData, forKey: "mycluely_registered_accounts_v1")
        legacyDefaults.set(email, forKey: "mycluely_active_session_email_v1")
        legacyDefaults.set("mock-legacy-key", forKey: "mycluely_openai_api_key")
        let legacyCredentials = MemoryCredentials()
        legacyCredentials.failWrites = true
        let migrated = AuthStorage(defaults: legacyDefaults, credentials: legacyCredentials)
        do { _ = try migrated.loadAccounts(); preconditionFailure("Failed migration") }
        catch CredentialStorageError.unavailable { }
        check(legacyDefaults.data(forKey: "mycluely_registered_accounts_v1") == legacyData, "Failure preserves legacy copy")
        legacyCredentials.failWrites = false
        check(try migrated.getAccount(byEmail: email)?.openaiApiKey == "mock-legacy-key", "Migration preserves account credentials")
        check(legacyDefaults.data(forKey: "mycluely_registered_accounts_v1") == nil, "Successful migration removes plaintext")
        check(legacyDefaults.string(forKey: "mycluely_openai_api_key") == nil, "Successful migration removes legacy global key")
        check(try migrated.getActiveSessionEmail() == nil, "Invalidate unverified legacy sessions")
        let legacyManager = AuthManager(storage: migrated, updatesAppState: false)
        try await legacyManager.signInWithEmail(email: email, password: password)
        check(try migrated.getAccount(byEmail: email)?.passwordHash?.hasPrefix("pbkdf2-sha256$") == true, "Upgrade legacy hash after verified login")
        print("PASS: migration rollback, legacy cleanup, legacy hash upgrade")

        let scheme = "com.example.oauth"
        let valid = URL(string: "com.example.oauth:/oauth2callback?state=expected&code=mock-code")!
        check(try GoogleOAuthService.validateCallback(valid, scheme: scheme, expectedState: "expected") == "mock-code", "Valid OAuth state")
        check(try GoogleOAuthService.validateCallback(valid, scheme: "COM.EXAMPLE.OAUTH", expectedState: "expected") == "mock-code", "Case-insensitive OAuth callback scheme")
        GoogleOAuthService.shared.cancelSignIn()
        for invalid in ["com.example.oauth:/oauth2callback?state=wrong&code=mock-code",
                        "com.example.oauth:/oauth2callback?state=expected&state=expected&code=mock-code",
                        "com.example.oauth:/wrong?state=expected&code=mock-code",
                        "com.other.oauth:/oauth2callback?state=expected&code=mock-code",
                        "com.example.oauth://host/oauth2callback?state=expected&code=mock-code",
                        "com.example.oauth:/oauth2callback?state=expected&code=mock-code#frag",
                        "com.example.oauth:/oauth2callback?state=expected&error=denied"] {
            do {
                _ = try GoogleOAuthService.validateCallback(URL(string: invalid)!, scheme: scheme, expectedState: "expected")
                preconditionFailure("Reject malformed or unsolicited callback")
            } catch AuthError.googleAuthFailed { }
        }
        print("PASS: OAuth callback scheme/path/state/error validation")

        // Pre-PKCE legacy Google account (googleSubjectId == nil or empty) must be rejected instead of silently linked by email
        let legacyGoogleEmail = ["legacy-google", "example.com"].joined(separator: "@")
        try storage.saveAccount(StoredUserAccount(
            email: legacyGoogleEmail,
            displayName: "Legacy Google User",
            authProvider: .google,
            googleSubjectId: nil,
            geminiApiKey: "fixture-legacy-google-gemini"
        ))
        do {
            try await manager.signInWithEmail(email: legacyGoogleEmail, password: password)
            preconditionFailure("Google-only account must reject password sign-in")
        } catch AuthError.googleAuthFailed { }
        do {
            try manager.authenticateWithGoogle(identity: GoogleUserIdentity(
                email: legacyGoogleEmail,
                displayName: "Unverified Google",
                subjectId: "verified-google-sub",
                emailVerified: false
            ))
            preconditionFailure("Unverified Google OAuth must not bind legacy subject")
        } catch AuthError.googleAuthFailed { }
        check(try storage.getAccount(byEmail: legacyGoogleEmail)?.googleSubjectId == nil, "Unverified attempt leaves legacy subject unbound")
        do {
            try manager.authenticateWithGoogle(identity: GoogleUserIdentity(
                email: legacyGoogleEmail,
                displayName: "Verified Google User",
                subjectId: "verified-google-sub",
                emailVerified: true
            ))
            preconditionFailure("Pre-PKCE Google account with nil googleSubjectId must be rejected instead of silently bound by email")
        } catch AuthError.googleAuthFailed { }
        check(try storage.getAccount(byEmail: legacyGoogleEmail)?.googleSubjectId == nil, "Rejected pre-PKCE nil-subject account must remain unbound")
        check(!manager.isAuthenticated || manager.currentUser?.email != legacyGoogleEmail, "Rejected pre-PKCE nil-subject account must not authenticate")

        let emptySubGoogleEmail = ["empty-sub-google", "example.com"].joined(separator: "@")
        try storage.saveAccount(StoredUserAccount(
            email: emptySubGoogleEmail,
            displayName: "Empty Subject Google",
            authProvider: .google,
            googleSubjectId: "   ",
            geminiApiKey: "fixture-empty-sub-gemini"
        ))
        do {
            try manager.authenticateWithGoogle(identity: GoogleUserIdentity(
                email: emptySubGoogleEmail,
                displayName: "Verified Google User",
                subjectId: "verified-google-sub",
                emailVerified: true
            ))
            preconditionFailure("Local Google account with empty/whitespace googleSubjectId must be rejected")
        } catch AuthError.googleAuthFailed { }
        check(try storage.getAccount(byEmail: emptySubGoogleEmail)?.googleSubjectId == "   ", "Rejected empty-subject Google account must remain untouched")

        // Properly bound local Google account succeeds for matching subject and rejects mismatched subject
        let boundGoogleEmail = ["bound-google", "example.com"].joined(separator: "@")
        try storage.saveAccount(StoredUserAccount(
            email: boundGoogleEmail,
            displayName: "Bound Google User",
            authProvider: .google,
            googleSubjectId: "verified-google-sub",
            geminiApiKey: "fixture-bound-google-gemini"
        ))
        try manager.authenticateWithGoogle(identity: GoogleUserIdentity(
            email: boundGoogleEmail,
            displayName: "Bound Google User",
            subjectId: "verified-google-sub",
            emailVerified: true
        ))
        check(manager.isAuthenticated && manager.currentUser?.geminiApiKey == "fixture-bound-google-gemini", "Bound local Google account authenticates for matching verified subject")
        do {
            try manager.authenticateWithGoogle(identity: GoogleUserIdentity(
                email: boundGoogleEmail,
                displayName: "Different Subject",
                subjectId: "different-google-sub",
                emailVerified: true
            ))
            preconditionFailure("Bound Google subject must reject mismatched subject IDs")
        } catch AuthError.googleAuthFailed { }
        print("PASS: pre-PKCE nil/empty Google subject rejection, bound subject sign-in, and mismatch rejection")

        // Account deletion & Keychain/session wipe + updatesAppState: true synchronization
        let liveSuiteName = suiteName + ".live-appstate"
        let liveDefaults = UserDefaults(suiteName: liveSuiteName)!
        defer { liveDefaults.removePersistentDomain(forName: liveSuiteName) }
        let liveCredentials = MemoryCredentials()
        let liveStorage = AuthStorage(defaults: liveDefaults, credentials: liveCredentials)
        let liveManager = AuthManager(storage: liveStorage, updatesAppState: true)
        let liveState = AppState(authManager: liveManager, defaults: liveDefaults)
        var stopCount = 0
        var configChanges = 0
        liveState.onSessionStopRequested = { stopCount += 1 }
        liveState.onSessionConfigurationChange = { configChanges += 1 }

        do {
            try liveManager.deleteCurrentAccount()
            preconditionFailure("Deleting while unauthenticated must fail")
        } catch AuthError.unauthenticated { }

        let keylessEmail = ["keyless-sync", "example.com"].joined(separator: "@")
        try await liveManager.signUpWithEmail(
            email: keylessEmail,
            password: password,
            confirmPassword: password,
            displayName: "Keyless Sync"
        )
        check(liveState.isAuthenticated && liveState.apiKey.isEmpty && liveState.openAIApiKey.isEmpty, "updatesAppState synchronizes sign-up state")
        check(try liveStorage.getAccount(byEmail: keylessEmail)?.geminiApiKey == nil, "Keyless sign-up must not write empty string keys")
        check(configChanges == 0, "Keyless hydration must not fire session configuration restarts")

        liveManager.signOut()
        let writesAfterSignOut = liveCredentials.writeCount
        try await liveManager.signInWithEmail(email: keylessEmail, password: password)
        // Sign-in writes account (lastLoginAt) + active_user_email = 2 writes; hydration must add 0 extra writes.
        check(liveCredentials.writeCount - writesAfterSignOut == 2, "Keyless sign-in with updatesAppState: true must avoid redundant Keychain key writes")
        check(try liveStorage.getAccount(byEmail: keylessEmail)?.geminiApiKey == nil && liveStorage.getAccount(byEmail: keylessEmail)?.openaiApiKey == nil, "Keyless sign-in preserves nil provider keys")

        try liveManager.saveGeminiApiKey("fixture-delete-gemini")
        try liveManager.saveOpenAIApiKey("fixture-delete-openai")
        check(liveState.apiKey == "fixture-delete-gemini" && liveState.openAIApiKey == "fixture-delete-openai", "updatesAppState hydrates newly saved keys")
        liveState.liveTranscript = "Active transcript"
        liveState.activeQA = QAItem(question: "Active question", answer: "Active answer", status: .completed)
        liveState.history = [QAItem(question: "Saved question", answer: "Saved answer", status: .completed)]
        liveState.isListening = true

        liveCredentials.failWrites = true
        do {
            try liveManager.deleteCurrentAccount()
            preconditionFailure("Failed Keychain write during account deletion must throw")
        } catch CredentialStorageError.unavailable { }
        check(liveManager.isAuthenticated && (try? liveStorage.getAccount(byEmail: keylessEmail)) != nil, "Failed deletion preserves active account")
        liveCredentials.failWrites = false

        let stopsBeforeDelete = stopCount
        try liveManager.deleteCurrentAccount()
        check(!liveManager.isAuthenticated && liveManager.currentUser == nil, "deleteCurrentAccount signs out user")
        check(try liveStorage.getAccount(byEmail: keylessEmail) == nil, "deleteCurrentAccount removes account and scoped API keys from storage")
        check(try liveStorage.getActiveSessionEmail() == nil, "deleteCurrentAccount clears active session")
        check(stopCount > stopsBeforeDelete && !liveState.isListening, "deleteCurrentAccount stops active session")
        check(liveState.apiKey.isEmpty && liveState.openAIApiKey.isEmpty && liveState.liveTranscript.isEmpty && liveState.activeQA == nil && liveState.history.isEmpty, "deleteCurrentAccount wipes in-memory keys and presentation data")
        print("PASS: updatesAppState synchronization, zero redundant keyless writes, deleteCurrentAccount wipe")

        // Firebase config parsing, AES-GCM encrypted cloud credentials, Auth & Firestore sync
        let sampleClientId = ["123456-mock", "apps", "googleusercontent", "com"].joined(separator: ".")
        let samplePlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
            <key>API_KEY</key><string>mock-firebase-api-key</string>
            <key>PROJECT_ID</key><string>mock-firebase-project</string>
            <key>GOOGLE_APP_ID</key><string>1:123456:ios:abcdef</string>
            <key>CLIENT_ID</key><string>\(sampleClientId)</string>
            <key>REVERSED_CLIENT_ID</key><string>com.googleusercontent.apps.123456-mock</string>
            <key>BUNDLE_ID</key><string>com.mycluely.MyCluely</string>
        </dict></plist>
        """
        let parsedConfig = try FirebaseConfig.load(from: Data(samplePlist.utf8), databaseId: "mycluely-db")
        check(parsedConfig.apiKey == "mock-firebase-api-key" && parsedConfig.projectId == "mock-firebase-project", "FirebaseConfig parses plist values")
        check(parsedConfig.databaseId == "mycluely-db", "FirebaseConfig applies databaseId override")

        let encrypted = try EncryptedCloudCredentials.encrypt(
            geminiApiKey: "fixture-cloud-gemini",
            openaiApiKey: "fixture-cloud-openai",
            uid: "uid-crypto-test",
            projectId: "mock-firebase-project"
        )
        check(!encrypted.geminiCiphertext.contains("fixture-cloud-gemini") && !encrypted.openaiCiphertext.contains("fixture-cloud-openai"), "Cloud credentials are encrypted before Firestore storage")
        let decrypted = try encrypted.decrypt(uid: "uid-crypto-test", projectId: "mock-firebase-project")
        check(decrypted.geminiApiKey == "fixture-cloud-gemini" && decrypted.openaiApiKey == "fixture-cloud-openai", "EncryptedCloudCredentials round-trip decrypts keys")
        do {
            _ = try encrypted.decrypt(uid: "wrong-uid", projectId: "mock-firebase-project")
            preconditionFailure("EncryptedCloudCredentials must reject wrong UID decryption")
        } catch { }
        var tampered = encrypted
        tampered.geminiCiphertext = String(encrypted.geminiCiphertext.dropLast(4)) + "AAAA"
        do {
            _ = try tampered.decrypt(uid: "uid-crypto-test", projectId: "mock-firebase-project")
            preconditionFailure("EncryptedCloudCredentials must reject tampered ciphertext")
        } catch { }

        let fbBackend = MockFirebaseBackend()
        let fbSuiteA = suiteName + ".fb-device-a"
        let fbDefaultsA = UserDefaults(suiteName: fbSuiteA)!
        defer { fbDefaultsA.removePersistentDomain(forName: fbSuiteA) }
        let fbCredsA = MemoryCredentials()
        let fbStorageA = AuthStorage(defaults: fbDefaultsA, credentials: fbCredsA)
        let fbManagerA = AuthManager(storage: fbStorageA, updatesAppState: true, firebaseBackend: fbBackend)
        let fbStateA = AppState(authManager: fbManagerA, defaults: fbDefaultsA)
        check(fbManagerA.isFirebaseConfigured, "AuthManager reports Firebase configured when backend provided")

        let fbEmail = ["clouduser", "example.com"].joined(separator: "@")
        do {
            try await fbManagerA.signUpWithEmail(email: fbEmail, password: password, confirmPassword: password, displayName: "Cloud User")
            preconditionFailure("Unverified Firebase email sign-up must require email verification before authenticating")
        } catch AuthError.emailVerificationRequired { }
        check(!fbManagerA.isAuthenticated && fbManagerA.firebaseSession == nil, "Unverified Firebase sign-up must not authenticate")
        check(fbBackend.verificationEmailsSent.contains(fbEmail), "Firebase sign-up must send verification email")
        fbBackend.markEmailVerified(fbEmail)
        try await fbManagerA.signInWithEmail(email: fbEmail, password: password)
        check(fbManagerA.isAuthenticated && fbManagerA.firebaseSession != nil, "Verified Firebase email sign-in establishes session")
        let uidA = fbManagerA.firebaseSession!.uid
        check(fbBackend.documentsByUid[uidA] != nil, "Verified Firebase sign-in creates Firestore user document")

        try fbManagerA.saveGeminiApiKey("fixture-synced-gemini")
        try fbManagerA.saveOpenAIApiKey("fixture-synced-openai")
        try fbManagerA.saveOpenRouterApiKey("fixture-synced-openrouter")
        check(try fbStorageA.getAccount(byEmail: fbEmail)?.geminiApiKey == nil && fbStorageA.getAccount(byEmail: fbEmail)?.openaiApiKey == nil && fbStorageA.getAccount(byEmail: fbEmail)?.openRouterApiKey == nil, "Firebase mode never writes API keys to local storage")
        check(try fbStorageA.getAccount(byEmail: fbEmail)?.passwordHash == nil && fbStorageA.getAccount(byEmail: fbEmail)?.salt == nil, "Firebase mode never writes password hashes to local storage")
        fbStateA.audioSource = .both
        fbStateA.aiProvider = .openRouter
        fbStateA.openRouterModelName = "anthropic/claude-3.7-sonnet"
        fbStateA.speakAnswersAloud = true
        await fbManagerA.syncCloudState(settings: fbStateA.currentSyncedSettings())
        check(fbBackend.documentsByUid[uidA]?.settings?.audioSource == AudioSourceType.both.rawValue, "Settings sync to Firestore")
        check(fbBackend.documentsByUid[uidA]?.settings?.openRouterModelName == "anthropic/claude-3.7-sonnet", "OpenRouter model syncs to Firestore")
        check(fbBackend.documentsByUid[uidA]?.encryptedCredentials?.geminiCiphertext.isEmpty == false, "Encrypted Gemini API key syncs to Firestore")
        check(fbBackend.documentsByUid[uidA]?.encryptedCredentials?.openaiCiphertext.isEmpty == false, "Encrypted OpenAI API key syncs to Firestore")
        check(fbBackend.documentsByUid[uidA]?.encryptedCredentials?.openrouterCiphertext.isEmpty == false, "Encrypted OpenRouter API key syncs to Firestore")

        // Simulate signing into a fresh Device B with empty local storage
        let fbSuiteB = suiteName + ".fb-device-b"
        let fbDefaultsB = UserDefaults(suiteName: fbSuiteB)!
        defer { fbDefaultsB.removePersistentDomain(forName: fbSuiteB) }
        let fbCredsB = MemoryCredentials()
        let fbStorageB = AuthStorage(defaults: fbDefaultsB, credentials: fbCredsB)
        let fbManagerB = AuthManager(storage: fbStorageB, updatesAppState: true, firebaseBackend: fbBackend)
        let fbStateB = AppState(authManager: fbManagerB, defaults: fbDefaultsB)

        try await fbManagerB.signInWithEmail(email: fbEmail, password: password)
        check(fbStateB.apiKey == "fixture-synced-gemini" && fbStateB.openAIApiKey == "fixture-synced-openai" && fbStateB.openRouterApiKey == "fixture-synced-openrouter", "Device B hydrates encrypted Gemini, OpenAI & OpenRouter API keys from Firestore")
        check(try fbStorageB.getAccount(byEmail: fbEmail)?.geminiApiKey == nil && fbStorageB.getAccount(byEmail: fbEmail)?.openaiApiKey == nil && fbStorageB.getAccount(byEmail: fbEmail)?.openRouterApiKey == nil, "Device B keeps API keys out of local storage")
        check(fbStateB.audioSource == .both && fbStateB.aiProvider == .openRouter && fbStateB.openRouterModelName == "anthropic/claude-3.7-sonnet" && fbStateB.speakAnswersAloud, "Device B hydrates synced settings from Firestore")

        // Simulate relaunch with expired Firebase ID token: refreshFromCloudOnLaunch refreshes token & restores keys into memory only
        var expiredSession = fbManagerB.firebaseSession!
        expiredSession.expiresAt = Date().addingTimeInterval(-120)
        try fbStorageB.saveFirebaseSession(expiredSession)
        let fbManagerB2 = AuthManager(storage: fbStorageB, updatesAppState: false, firebaseBackend: fbBackend)
        check(fbManagerB2.firebaseSession?.isExpired == true, "Restored expired Firebase session detected")
        check(fbManagerB2.currentUser?.geminiApiKey == nil && fbManagerB2.currentUser?.openaiApiKey == nil && fbManagerB2.currentUser?.openRouterApiKey == nil, "Relaunched manager has no local API keys before cloud hydration")
        await fbManagerB2.refreshFromCloudOnLaunch()
        check(fbBackend.refreshCount >= 1 && fbManagerB2.firebaseSession?.isExpired == false, "Expired Firebase session refreshes automatically on cloud hydration")
        check(fbManagerB2.currentUser?.geminiApiKey == "fixture-synced-gemini" && fbManagerB2.currentUser?.openaiApiKey == "fixture-synced-openai" && fbManagerB2.currentUser?.openRouterApiKey == "fixture-synced-openrouter", "refreshFromCloudOnLaunch restores API keys from Firestore into memory")
        check(try fbStorageB.getAccount(byEmail: fbEmail)?.geminiApiKey == nil && fbStorageB.getAccount(byEmail: fbEmail)?.openaiApiKey == nil && fbStorageB.getAccount(byEmail: fbEmail)?.openRouterApiKey == nil, "refreshFromCloudOnLaunch keeps local storage free of API keys")
        await fbManagerB2.syncCloudState()
        if case .synced = fbManagerB2.cloudSyncState {
            // Expected
        } else {
            preconditionFailure("Cloud sync success must publish .synced state")
        }

        // Cloud sync failures must surface in cloudSyncState and recover cleanly via retryCloudSync
        fbBackend.failNextUpsertError = .backendError("Simulated Firestore write failure")
        await fbManagerB2.syncCloudState()
        if case .failed(let syncMessage) = fbManagerB2.cloudSyncState {
            check(syncMessage.contains("Simulated Firestore write failure"), "Expose cloud sync failure message")
        } else {
            preconditionFailure("Cloud sync failure must publish .failed state instead of failing silently")
        }
        await fbManagerB2.retryCloudSync()
        if case .synced = fbManagerB2.cloudSyncState {
            // Expected
        } else {
            preconditionFailure("retryCloudSync must recover cloudSyncState to .synced")
        }
        await fbManagerB2.waitForPendingCloudSync(timeoutSeconds: 0.5)

        // Google Sign-In via Firebase IdP must succeed cleanly without leaking keys or clobbering unrelated local accounts
        let conflictingEmail = ["legacyconflict", "example.com"].joined(separator: "@")
        let conflictIdTok1 = ["mock", "google", "id", "conflict"].joined(separator: "-")
        let conflictAccTok1 = ["mock", "google", "acc", "conflict"].joined(separator: "-")
        let conflictIdTok2 = ["mock", "google", "id", "conflict", "2"].joined(separator: "-")
        let conflictAccTok2 = ["mock", "google", "acc", "conflict", "2"].joined(separator: "-")
        try fbStorageB.saveAccount(StoredUserAccount(
            email: conflictingEmail,
            displayName: "Pre-Firebase Local",
            authProvider: .emailPassword,
            passwordHash: hash,
            salt: salt,
            geminiApiKey: "stale-local-gemini-key"
        ))
        fbManagerB2.signOut()
        try await fbManagerB2.signInWithGoogle(identity: GoogleUserIdentity(
            email: conflictingEmail,
            displayName: "Conflict Resolved Google",
            subjectId: "fb-google-sub-conflict",
            emailVerified: true,
            idToken: conflictIdTok1,
            accessToken: conflictAccTok1
        ))
        check(fbManagerB2.isAuthenticated && fbManagerB2.currentUser?.authProvider == .google, "Firebase Google sign-in succeeds alongside unrelated local email/password account")
        check(fbManagerB2.currentUser?.geminiApiKey == nil, "Conflicting local email/password keys must not leak into Google session")
        check(try fbStorageB.getFirebaseAccount(byUid: fbManagerB2.firebaseSession!.uid)?.authProvider == .google && fbStorageB.getFirebaseAccount(byUid: fbManagerB2.firebaseSession!.uid)?.googleSubjectId == "fb-google-sub-conflict", "UID-isolated Firebase account entry reflects verified Google account")
        check(try fbStorageB.getAccount(byEmail: conflictingEmail)?.authProvider == .emailPassword && fbStorageB.getAccount(byEmail: conflictingEmail)?.geminiApiKey == "stale-local-gemini-key", "Unrelated local email/password record is not clobbered by Firebase Google sign-in")
        let relaunchedConflictGoogle = AuthManager(storage: fbStorageB, updatesAppState: false, firebaseBackend: fbBackend)
        check(relaunchedConflictGoogle.isAuthenticated && relaunchedConflictGoogle.currentUser?.authProvider == .google && relaunchedConflictGoogle.currentUser?.id == fbManagerB2.firebaseSession?.uid, "Launch restore restores UID-isolated Firebase Google account cleanly")

        fbManagerB2.signOut()
        try fbStorageB.saveAccount(StoredUserAccount(
            email: conflictingEmail,
            displayName: "Stale Subject Google",
            authProvider: .google,
            googleSubjectId: "old-stale-subject",
            geminiApiKey: "stale-google-gemini-key"
        ))
        try await fbManagerB2.signInWithGoogle(identity: GoogleUserIdentity(
            email: conflictingEmail,
            displayName: "Fresh Subject Google",
            subjectId: "fb-google-sub-conflict-2",
            emailVerified: true,
            idToken: conflictIdTok2,
            accessToken: conflictAccTok2
        ))
        check(fbManagerB2.isAuthenticated && fbManagerB2.currentUser?.geminiApiKey == nil, "Firebase Google sign-in ignores mismatched stale local Google subject without leaking stale keys")
        check(try fbStorageB.getFirebaseAccount(byUid: fbManagerB2.firebaseSession!.uid)?.googleSubjectId == "fb-google-sub-conflict-2", "UID-isolated Firebase account holds new verified Google subject")
        check(try fbStorageB.getAccount(byEmail: conflictingEmail)?.googleSubjectId == "old-stale-subject", "Unrelated local stale-subject Google record is not clobbered")

        // Google Sign-In via Firebase IdP
        fbManagerB2.signOut()
        let fbGoogleEmail = ["fbgoogle", "example.com"].joined(separator: "@")
        let fbGoogleAvatar = ["https://example.com", "avatar.png"].joined(separator: "/")
        let fbGoogleIdTok = ["mock", "google", "id", "1"].joined(separator: "-")
        let fbGoogleAccTok = ["mock", "google", "acc", "1"].joined(separator: "-")
        let googleIdentity = GoogleUserIdentity(
            email: fbGoogleEmail,
            displayName: "Firebase Google",
            avatarUrl: fbGoogleAvatar,
            subjectId: "fb-google-sub-1",
            emailVerified: true,
            idToken: fbGoogleIdTok,
            accessToken: fbGoogleAccTok
        )
        try await fbManagerB2.signInWithGoogle(identity: googleIdentity)
        check(fbManagerB2.isAuthenticated && fbManagerB2.currentUser?.authProvider == .google, "Firebase Google signInWithIdp authenticates user")

        // Multi-account Firebase signOutAsync flush + clean brand-new sign-up defaults
        let isoSuite = "com.mycluely.firebase.isolation.\(UUID().uuidString)"
        let isoDefaults = UserDefaults(suiteName: isoSuite)!
        defer { isoDefaults.removePersistentDomain(forName: isoSuite) }
        let isoStorage = AuthStorage(defaults: isoDefaults, credentials: MemoryCredentials())
        let isoManager = AuthManager(storage: isoStorage, updatesAppState: true, firebaseBackend: fbBackend)
        let isoState = AppState(authManager: isoManager, defaults: isoDefaults)
        isoManager.onAuthStateChanged = { [weak isoState] (_: Bool) in
            isoState?.synchronizeAuthentication()
        }
        let isoEmailA = ["iso-alpha", "example.com"].joined(separator: "@")
        let isoEmailB = ["iso-beta", "example.com"].joined(separator: "@")
        do {
            try await isoManager.signUpWithEmail(email: isoEmailA, password: password, confirmPassword: password, displayName: "Iso Alpha")
            preconditionFailure("Expected email verification required on Iso Alpha sign-up")
        } catch AuthError.emailVerificationRequired { }
        fbBackend.markEmailVerified(isoEmailA)
        try await isoManager.signInWithEmail(email: isoEmailA, password: password)
        let isoUidA = isoManager.firebaseSession!.uid
        isoState.aiProvider = .openAI
        isoState.audioSource = .both
        // Pending debounced cloud sync must flush when signing out via signOutAsync().
        await isoState.signOutAsync()
        check(!isoManager.isAuthenticated && isoState.aiProvider == .gemini && isoState.audioSource == .microphone, "signOutAsync resets AppState after flushing")
        check(
            fbBackend.documentsByUid[isoUidA]?.settings?.aiProvider == AIProvider.openAI.rawValue
                && fbBackend.documentsByUid[isoUidA]?.settings?.audioSource == AudioSourceType.both.rawValue,
            "signOutAsync flushes pending Firestore settings sync before signing out"
        )
        do {
            try await isoManager.signUpWithEmail(email: isoEmailB, password: password, confirmPassword: password, displayName: "Iso Beta")
            preconditionFailure("Expected email verification required on Iso Beta sign-up")
        } catch AuthError.emailVerificationRequired { }
        fbBackend.markEmailVerified(isoEmailB)
        try await isoManager.signInWithEmail(email: isoEmailB, password: password)
        let isoUidB = isoManager.firebaseSession!.uid
        check(
            fbBackend.documentsByUid[isoUidB]?.settings?.aiProvider == AIProvider.gemini.rawValue
                && fbBackend.documentsByUid[isoUidB]?.settings?.audioSource == AudioSourceType.microphone.rawValue
                && fbBackend.documentsByUid[isoUidB]?.settings?.geminiLiveModel == "gemini-4-live",
            "Brand-new Firebase sign-up receives clean default settings instead of previous user's preferences"
        )
        check(isoState.aiProvider == .gemini && isoState.audioSource == .microphone, "Brand-new account AppState reflects clean defaults")
        let googleUid = fbManagerB2.firebaseSession!.uid
        check(fbBackend.documentsByUid[googleUid]?.authProvider == .google, "Firebase Google sign-in creates Firestore user document")

        // Error propagation check (using signed-out manager so backend error is exercised)
        let errPropSuite = suiteName + ".err-prop"
        let errPropDefaults = UserDefaults(suiteName: errPropSuite)!
        defer { errPropDefaults.removePersistentDomain(forName: errPropSuite) }
        let errPropManager = AuthManager(storage: AuthStorage(defaults: errPropDefaults, credentials: MemoryCredentials()), updatesAppState: false, firebaseBackend: fbBackend)
        fbBackend.failNextSignInError = .backendError("Too many sign-in attempts. Please wait a moment and try again.")
        do {
            try await errPropManager.signInWithEmail(email: fbEmail, password: password)
            preconditionFailure("Expected backend error to propagate")
        } catch AuthError.backendError { }

        // Async account deletion wipes Firestore doc, Firebase Auth user, and local Keychain
        try await fbManagerB2.deleteCurrentAccountAsync()
        check(!fbManagerB2.isAuthenticated && fbManagerB2.firebaseSession == nil, "deleteCurrentAccountAsync signs out user")
        check(fbBackend.documentsByUid[googleUid] == nil && fbBackend.deletedUids.contains(googleUid), "deleteCurrentAccountAsync deletes Firestore document and Firebase Auth account")
        print("PASS: FirebaseConfig, AES-GCM credential encryption, Firebase Auth, Firestore sync, token refresh, and cloud deletion")

        // Regression suite: KeychainCredentialStore random 256-bit CSPRNG master key, 0600/0700 permissions, GCM AAD, and legacy v1 migration
        let vaultSuiteName = suiteName + ".vault"
        let vaultDefaults = UserDefaults(suiteName: vaultSuiteName)!
        defer { vaultDefaults.removePersistentDomain(forName: vaultSuiteName) }
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("mycluely-vault-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let vaultService = "com.mycluely.MyCluely"
        let keyDirA = tempRoot.appendingPathComponent("StoreA", isDirectory: true)
        let keyFileA = keyDirA.appendingPathComponent("vault_master.key", isDirectory: false)
        let keyDirB = tempRoot.appendingPathComponent("StoreB", isDirectory: true)
        let keyFileB = keyDirB.appendingPathComponent("vault_master.key", isDirectory: false)

        let storeA = KeychainCredentialStore(defaults: vaultDefaults, service: vaultService, keyFileURL: keyFileA)
        let alphaPayload = Data("fixture-alpha-session-data".utf8)
        try storeA.write("entry_alpha", data: alphaPayload)
        check(try storeA.read("entry_alpha") == alphaPayload, "KeychainCredentialStore round-trips written data")

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: keyDirA.path)
        let dirPerms = (dirAttrs[.posixPermissions] as? NSNumber)?.intValue ?? -1
        check((dirPerms & 0o777) == 0o700, "Master key directory must have 0700 permissions")

        let fileAttrs = try FileManager.default.attributesOfItem(atPath: keyFileA.path)
        let filePerms = (fileAttrs[.posixPermissions] as? NSNumber)?.intValue ?? -1
        let fileSize = (fileAttrs[.size] as? NSNumber)?.intValue ?? -1
        check((filePerms & 0o777) == 0o600, "Master key file must have 0600 permissions")
        check(fileSize == 32, "Master key file must contain exactly 32 random bytes")
        let backupExcludedByURL = (try? keyFileA.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) == true
        let backupExcludedByXattr = getxattr(keyFileA.path, "com.apple.metadata:com_apple_backup_excludeItem", nil, 0, 0, XATTR_NOFOLLOW) > 0
        check(backupExcludedByURL || backupExcludedByXattr, "Master key file must be excluded from backups")

        // Reloading a new store pointing to the same key file reads persisted entries seamlessly
        let storeAReloaded = KeychainCredentialStore(defaults: vaultDefaults, service: vaultService, keyFileURL: keyFileA)
        check(try storeAReloaded.read("entry_alpha") == alphaPayload, "Reloaded store decrypts using persisted master key file")

        // Public constants cannot decrypt ciphertext sealed under random master key
        guard let rawAlphaCiphertext = vaultDefaults.data(forKey: "com.mycluely.local_session.entry_alpha") else {
            preconditionFailure("Expected ciphertext in UserDefaults")
        }
        check(String(data: rawAlphaCiphertext, encoding: .utf8)?.contains("fixture-alpha-session-data") != true, "Ciphertext must not expose plaintext")
        let sealedAlpha = try AES.GCM.SealedBox(combined: rawAlphaCiphertext)
        let publicV1Key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(vaultService.utf8)),
            salt: Data("com.mycluely.local-session-store.v1".utf8),
            info: Data("entry_alpha".utf8),
            outputByteCount: 32
        )
        let publicV2Key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(vaultService.utf8)),
            salt: Data("com.mycluely.local-session-store.v2".utf8),
            info: Data((vaultService + ":entry_alpha").utf8),
            outputByteCount: 32
        )
        let alphaAAD = Data((vaultService + ":entry_alpha").utf8)
        check((try? AES.GCM.open(sealedAlpha, using: publicV1Key)) == nil, "Public v1 HKDF key must not decrypt new ciphertext")
        check((try? AES.GCM.open(sealedAlpha, using: publicV1Key, authenticating: alphaAAD)) == nil, "Public v1 HKDF key with AAD must not decrypt new ciphertext")
        check((try? AES.GCM.open(sealedAlpha, using: publicV2Key, authenticating: alphaAAD)) == nil, "Public bundle-ID v2 key must not decrypt new ciphertext")

        // Two independent stores (separate key files or in-memory keys) cannot decrypt each other
        let storeB = KeychainCredentialStore(defaults: vaultDefaults, service: vaultService, keyFileURL: keyFileB)
        try storeB.write("entry_store_b", data: Data("fixture-store-b".utf8))
        check(try storeB.read("entry_alpha") == nil, "Independent file-backed store must not decrypt another store's entries")
        check(try Data(contentsOf: keyFileA) != Data(contentsOf: keyFileB), "Independent stores must generate distinct random master keys")
        let inMemoryStore = KeychainCredentialStore(defaults: vaultDefaults, service: vaultService, masterKey: SymmetricKey(size: .bits256))
        check(try inMemoryStore.read("entry_alpha") == nil, "Independent in-memory store must not decrypt file-backed entries")

        // Cross-key ciphertext swap and missing/mismatched GCM AAD must be rejected
        vaultDefaults.set(rawAlphaCiphertext, forKey: "com.mycluely.local_session.entry_swapped")
        check(try storeA.read("entry_swapped") == nil, "Cross-key ciphertext swap must be rejected")

        let knownMasterKey = SymmetricKey(size: .bits256)
        let aadTestStore = KeychainCredentialStore(defaults: vaultDefaults, service: vaultService, masterKey: knownMasterKey)
        let derivedForAADKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: knownMasterKey,
            salt: Data("com.mycluely.local-session-store.v2".utf8),
            info: Data((vaultService + ":entry_aad_check").utf8),
            outputByteCount: 32
        )
        let sealedWithoutAAD = try AES.GCM.seal(Data("forged-no-aad".utf8), using: derivedForAADKey)
        vaultDefaults.set(sealedWithoutAAD.combined!, forKey: "com.mycluely.local_session.entry_aad_check")
        check(try aadTestStore.read("entry_aad_check") == nil, "Ciphertext missing GCM AAD must be rejected")
        let sealedWithWrongAAD = try AES.GCM.seal(
            Data("forged-wrong-aad".utf8),
            using: derivedForAADKey,
            authenticating: Data((vaultService + ":other_entry").utf8)
        )
        vaultDefaults.set(sealedWithWrongAAD.combined!, forKey: "com.mycluely.local_session.entry_aad_check")
        check(try aadTestStore.read("entry_aad_check") == nil, "Ciphertext with mismatched GCM AAD must be rejected")
        try aadTestStore.write("entry_aad_check", data: Data("valid-with-aad".utf8))
        check(try aadTestStore.read("entry_aad_check") == Data("valid-with-aad".utf8), "Ciphertext with matching GCM AAD decrypts cleanly")

        // Overly broad pre-existing permissions are tightened to 0700 / 0600, and symlinks are rejected
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o755)], ofItemAtPath: keyDirA.path)
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o644)], ofItemAtPath: keyFileA.path)
        let tightenedStore = KeychainCredentialStore(defaults: vaultDefaults, service: vaultService, keyFileURL: keyFileA)
        check(try tightenedStore.read("entry_alpha") == alphaPayload, "Store still decrypts after tightening broad permissions")
        let tightenedDirPerms = ((try FileManager.default.attributesOfItem(atPath: keyDirA.path)[.posixPermissions]) as? NSNumber)?.intValue ?? -1
        let tightenedFilePerms = ((try FileManager.default.attributesOfItem(atPath: keyFileA.path)[.posixPermissions]) as? NSNumber)?.intValue ?? -1
        check((tightenedDirPerms & 0o777) == 0o700, "Pre-existing broad directory permissions must be tightened to 0700")
        check((tightenedFilePerms & 0o777) == 0o600, "Pre-existing broad key file permissions must be tightened to 0600")

        let symlinkDir = tempRoot.appendingPathComponent("SymlinkStore", isDirectory: true)
        try FileManager.default.createDirectory(at: symlinkDir, withIntermediateDirectories: true)
        let symlinkKeyFile = symlinkDir.appendingPathComponent("vault_master.key", isDirectory: false)
        try FileManager.default.createSymbolicLink(at: symlinkKeyFile, withDestinationURL: keyFileA)
        let symlinkStore = KeychainCredentialStore(defaults: vaultDefaults, service: vaultService, keyFileURL: symlinkKeyFile)
        do {
            try symlinkStore.write("entry_symlink", data: Data("blocked".utf8))
            preconditionFailure("Symlinked master key file must be rejected")
        } catch CredentialStorageError.unavailable { }

        // Seamless legacy v1 public-input ciphertext migration on read
        let legacyEntryKeyName = "legacy_upgrade_entry"
        let legacyEntryPlaintext = Data("migrated-v1-payload".utf8)
        let legacyDerivedKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(vaultService.utf8)),
            salt: Data("com.mycluely.local-session-store.v1".utf8),
            info: Data(legacyEntryKeyName.utf8),
            outputByteCount: 32
        )
        let legacySealedCombined = try AES.GCM.seal(legacyEntryPlaintext, using: legacyDerivedKey).combined!
        vaultDefaults.set(legacySealedCombined, forKey: "com.mycluely.local_session." + legacyEntryKeyName)
        check(try storeA.read(legacyEntryKeyName) == legacyEntryPlaintext, "Legacy v1 ciphertext must decrypt seamlessly on read")
        guard let reSealedCombined = vaultDefaults.data(forKey: "com.mycluely.local_session." + legacyEntryKeyName) else {
            preconditionFailure("Expected re-sealed ciphertext after legacy read")
        }
        check(reSealedCombined != legacySealedCombined, "Legacy v1 ciphertext must be re-sealed after read")
        check((try? AES.GCM.open(AES.GCM.SealedBox(combined: reSealedCombined), using: legacyDerivedKey)) == nil, "Legacy public key must no longer decrypt migrated ciphertext")
        check(try storeAReloaded.read(legacyEntryKeyName) == legacyEntryPlaintext, "Reloaded store decrypts migrated ciphertext under master key + AAD")
        vaultDefaults.set(reSealedCombined, forKey: "com.mycluely.local_session.legacy_upgrade_swapped")
        check(try storeA.read("legacy_upgrade_swapped") == nil, "Migrated ciphertext must reject cross-key swaps")
        print("PASS: random master key isolation, 0600/0700 permissions, GCM AAD binding, symlink rejection, and legacy v1 migration")

        // Regression suite: purgeLegacyKeys() on key clear, Firebase migration, and last-account deletion
        let legacyKeyNames = [
            "legacy_mycluely_gemini_api_key",
            "legacy_audiohud_gemini_api_key",
            "legacy_mycluely_openai_api_key"
        ]
        func seedLegacyEntries(into creds: MemoryCredentials) {
            for key in legacyKeyNames {
                creds.values[key] = Data(("fixture-" + key).utf8)
            }
        }
        func allLegacyEntriesAbsent(in creds: MemoryCredentials) -> Bool {
            legacyKeyNames.allSatisfy { creds.values[$0] == nil }
        }
        func allLegacyEntriesPresent(in creds: MemoryCredentials) -> Bool {
            legacyKeyNames.allSatisfy { creds.values[$0] != nil }
        }

        // 1. Explicit key clear purges all legacy_* entries
        let clearSuite = suiteName + ".purge-clear"
        let clearDefaults = UserDefaults(suiteName: clearSuite)!
        defer { clearDefaults.removePersistentDomain(forName: clearSuite) }
        clearDefaults.set("legacy-gem-1", forKey: "mycluely_gemini_api_key")
        clearDefaults.set("legacy-hud-1", forKey: "audiohud_gemini_api_key")
        clearDefaults.set("legacy-oai-1", forKey: "mycluely_openai_api_key")
        let clearCreds = MemoryCredentials()
        let clearStorage = AuthStorage(defaults: clearDefaults, credentials: clearCreds)
        let clearManager = AuthManager(storage: clearStorage, updatesAppState: false)
        let clearEmail = ["purge-clear", "example.com"].joined(separator: "@")
        try await clearManager.signUpWithEmail(email: clearEmail, password: password, confirmPassword: password, displayName: "Purge Clear")
        check(allLegacyEntriesPresent(in: clearCreds), "Migration initially moves legacy global keys to legacy_*")
        try clearManager.saveGeminiApiKey("fixture-active-gemini")
        check(allLegacyEntriesPresent(in: clearCreds), "Saving a non-empty key does not prematurely drop legacy recovery entries")
        try clearManager.saveGeminiApiKey("")
        check(allLegacyEntriesAbsent(in: clearCreds), "Clearing an API key must purge all legacy_* credential entries")
        seedLegacyEntries(into: clearCreds)
        try clearManager.saveOpenRouterApiKey("   ")
        check(allLegacyEntriesAbsent(in: clearCreds), "Clearing any provider API key with whitespace must purge all legacy_* credential entries")

        // 2. Firebase migration in completeFirebaseSignIn and Firebase-mode AuthManager.init purge legacy_* entries
        let fbPurgeSuite = suiteName + ".purge-firebase"
        let fbPurgeDefaults = UserDefaults(suiteName: fbPurgeSuite)!
        defer { fbPurgeDefaults.removePersistentDomain(forName: fbPurgeSuite) }
        let fbPurgeCreds = MemoryCredentials()
        let fbPurgeStorage = AuthStorage(defaults: fbPurgeDefaults, credentials: fbPurgeCreds)
        let fbPurgeBackend = MockFirebaseBackend()
        let fbPurgeManager = AuthManager(storage: fbPurgeStorage, updatesAppState: false, firebaseBackend: fbPurgeBackend)
        seedLegacyEntries(into: fbPurgeCreds)
        let fbPurgeEmail = ["purge-fb", "example.com"].joined(separator: "@")
        do {
            try await fbPurgeManager.signUpWithEmail(email: fbPurgeEmail, password: password, confirmPassword: password, displayName: "Purge Firebase")
            preconditionFailure("Expected email verification required on Firebase sign-up")
        } catch AuthError.emailVerificationRequired { }
        fbPurgeBackend.markEmailVerified(fbPurgeEmail)
        try await fbPurgeManager.signInWithEmail(email: fbPurgeEmail, password: password)
        check(allLegacyEntriesAbsent(in: fbPurgeCreds), "completeFirebaseSignIn must purge all legacy_* credential entries")

        seedLegacyEntries(into: fbPurgeCreds)
        _ = AuthManager(storage: fbPurgeStorage, updatesAppState: false, firebaseBackend: fbPurgeBackend)
        check(allLegacyEntriesAbsent(in: fbPurgeCreds), "Firebase-mode AuthManager.init must purge lingering legacy_* entries")

        // 3. Last-account deletion purges legacy_* in both deleteCurrentAccount() and deleteCurrentAccountAsync()
        let delSuite = suiteName + ".purge-delete"
        let delDefaults = UserDefaults(suiteName: delSuite)!
        defer { delDefaults.removePersistentDomain(forName: delSuite) }
        let delCreds = MemoryCredentials()
        let delStorage = AuthStorage(defaults: delDefaults, credentials: delCreds)
        let delManager = AuthManager(storage: delStorage, updatesAppState: false)
        let delEmail1 = ["purge-del-1", "example.com"].joined(separator: "@")
        let delEmail2 = ["purge-del-2", "example.com"].joined(separator: "@")
        try await delManager.signUpWithEmail(email: delEmail1, password: password, confirmPassword: password, displayName: "Del One")
        delManager.signOut()
        try await delManager.signUpWithEmail(email: delEmail2, password: password, confirmPassword: password, displayName: "Del Two")
        seedLegacyEntries(into: delCreds)
        try delManager.deleteCurrentAccount()
        check(allLegacyEntriesPresent(in: delCreds), "Deleting a non-last local account must preserve legacy_* until last account is removed")
        try await delManager.signInWithEmail(email: delEmail1, password: password)
        try delManager.deleteCurrentAccount()
        check(allLegacyEntriesAbsent(in: delCreds), "Deleting the last remaining local account must purge all legacy_* entries")

        // Also verify deleteCurrentAccountAsync() purges legacy_* when deleting the last account
        seedLegacyEntries(into: fbPurgeCreds)
        try await fbPurgeManager.deleteCurrentAccountAsync()
        check(allLegacyEntriesAbsent(in: fbPurgeCreds), "deleteCurrentAccountAsync on last account must purge all legacy_* entries")
        print("PASS: purgeLegacyKeys on API key clear, Firebase migration, and last-account deletion")

        // Regression suite (Fix 2): email verification enforcement, pre-hijacking/poisoned-doc defenses, and EncryptedCloudCredentials v2 GCM AAD + v1 compatibility
        // 1. FirebaseAuthSession backward-compatible Codable decoding
        let legacySessionJSON = """
        {
          "uid": "uid-legacy-codable",
          "email": "legacy-codable-placeholder",
          "displayName": "Legacy Codable",
          "authProvider": "Email & Password",
          "idToken": "tok-1",
          "refreshToken": "ref-1",
          "expiresAt": 1000000
        }
        """
        let decodedLegacySession = try JSONDecoder().decode(FirebaseAuthSession.self, from: Data(legacySessionJSON.utf8))
        check(decodedLegacySession.emailVerified == false, "Legacy FirebaseAuthSession JSON without emailVerified must default to false")
        let codableIdTok = ["tok", "2"].joined(separator: "-")
        let codableRefTok = ["ref", "2"].joined(separator: "-")
        let verifiedSessionData = try JSONEncoder().encode(FirebaseAuthSession(
            uid: "uid-verified-codable",
            email: ["verified-codable", "example.com"].joined(separator: "@"),
            displayName: "Verified Codable",
            authProvider: .google,
            idToken: codableIdTok,
            refreshToken: codableRefTok,
            expiresAt: Date().addingTimeInterval(3600),
            emailVerified: true
        ))
        let decodedVerifiedSession = try JSONDecoder().decode(FirebaseAuthSession.self, from: verifiedSessionData)
        check(decodedVerifiedSession.emailVerified == true, "FirebaseAuthSession Codable round-trips emailVerified == true")

        // 2. EncryptedCloudCredentials v2 GCM AAD cross-field / cross-UID rejection + v1 backward compatibility
        let v2Creds = try EncryptedCloudCredentials.encrypt(
            geminiApiKey: "fixture-v2-gemini",
            openaiApiKey: "fixture-v2-openai",
            openRouterApiKey: "fixture-v2-openrouter",
            uid: "uid-v2-owner",
            projectId: "proj-v2-test"
        )
        check(v2Creds.algorithm == EncryptedCloudCredentials.currentAlgorithm && v2Creds.algorithm == "aes-gcm-hkdf-sha256-v2", "EncryptedCloudCredentials.encrypt must emit v2 algorithm")
        let v2Decrypted = try v2Creds.decrypt(uid: "uid-v2-owner", projectId: "proj-v2-test")
        check(
            v2Decrypted.geminiApiKey == "fixture-v2-gemini"
                && v2Decrypted.openaiApiKey == "fixture-v2-openai"
                && v2Decrypted.openRouterApiKey == "fixture-v2-openrouter",
            "EncryptedCloudCredentials v2 decrypts all three provider keys"
        )
        // Cross-field swap (gemini -> openai and gemini -> openrouter) must fail
        var swappedOpenAI = v2Creds
        swappedOpenAI.openaiCiphertext = v2Creds.geminiCiphertext
        do {
            _ = try swappedOpenAI.decrypt(uid: "uid-v2-owner", projectId: "proj-v2-test")
            preconditionFailure("EncryptedCloudCredentials v2 must reject cross-field swap into openaiCiphertext")
        } catch { }
        var swappedOpenRouter = v2Creds
        swappedOpenRouter.openrouterCiphertext = v2Creds.geminiCiphertext
        do {
            _ = try swappedOpenRouter.decrypt(uid: "uid-v2-owner", projectId: "proj-v2-test")
            preconditionFailure("EncryptedCloudCredentials v2 must reject cross-field swap into openrouterCiphertext")
        } catch { }
        // Cross-UID and cross-projectId must fail
        do {
            _ = try v2Creds.decrypt(uid: "uid-v2-other", projectId: "proj-v2-test")
            preconditionFailure("EncryptedCloudCredentials v2 must reject wrong UID")
        } catch { }
        do {
            _ = try v2Creds.decrypt(uid: "uid-v2-owner", projectId: "proj-v2-other")
            preconditionFailure("EncryptedCloudCredentials v2 must reject wrong projectId")
        } catch { }
        // Direct GCM AAD enforcement: sealing with exact v2 per-field key but missing/wrong AAD must fail
        let v2GeminiDerivedKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data("proj-v2-test:uid-v2-owner".utf8)),
            salt: Data("com.mycluely.cloud-credentials.v2".utf8),
            info: Data("aes-gcm-256:gemini".utf8),
            outputByteCount: 32
        )
        let v2NoAADSealed = try AES.GCM.seal(Data("forged-no-aad".utf8), using: v2GeminiDerivedKey).combined!.base64EncodedString()
        let v2NoAADCreds = EncryptedCloudCredentials(geminiCiphertext: v2NoAADSealed, openaiCiphertext: "", algorithm: "aes-gcm-hkdf-sha256-v2")
        do {
            _ = try v2NoAADCreds.decrypt(uid: "uid-v2-owner", projectId: "proj-v2-test")
            preconditionFailure("EncryptedCloudCredentials v2 must reject ciphertext missing GCM AAD")
        } catch { }
        let v2WrongAADSealed = try AES.GCM.seal(
            Data("forged-wrong-aad".utf8),
            using: v2GeminiDerivedKey,
            authenticating: Data("proj-v2-test|uid-v2-owner|openai|aes-gcm-hkdf-sha256-v2".utf8)
        ).combined!.base64EncodedString()
        let v2WrongAADCreds = EncryptedCloudCredentials(geminiCiphertext: v2WrongAADSealed, openaiCiphertext: "", algorithm: "aes-gcm-hkdf-sha256-v2")
        do {
            _ = try v2WrongAADCreds.decrypt(uid: "uid-v2-owner", projectId: "proj-v2-test")
            preconditionFailure("EncryptedCloudCredentials v2 must reject ciphertext with mismatched GCM AAD")
        } catch { }
        // Legacy v1 backward compatibility
        let v1Key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data("proj-v2-test:uid-v2-owner".utf8)),
            salt: Data("com.mycluely.cloud-credentials.v1".utf8),
            info: Data("aes-gcm-256".utf8),
            outputByteCount: 32
        )
        let v1Gemini = try AES.GCM.seal(Data("legacy-v1-gemini".utf8), using: v1Key).combined!.base64EncodedString()
        let v1OpenAI = try AES.GCM.seal(Data("legacy-v1-openai".utf8), using: v1Key).combined!.base64EncodedString()
        let v1OpenRouter = try AES.GCM.seal(Data("legacy-v1-openrouter".utf8), using: v1Key).combined!.base64EncodedString()
        let v1Creds = EncryptedCloudCredentials(
            geminiCiphertext: v1Gemini,
            openaiCiphertext: v1OpenAI,
            openrouterCiphertext: v1OpenRouter,
            algorithm: "aes-gcm-hkdf-sha256-v1"
        )
        let v1Decrypted = try v1Creds.decrypt(uid: "uid-v2-owner", projectId: "proj-v2-test")
        check(
            v1Decrypted.geminiApiKey == "legacy-v1-gemini"
                && v1Decrypted.openaiApiKey == "legacy-v1-openai"
                && v1Decrypted.openRouterApiKey == "legacy-v1-openrouter",
            "EncryptedCloudCredentials must preserve backward-compatible v1 decryption"
        )
        let unknownAlgCreds = EncryptedCloudCredentials(geminiCiphertext: v1Gemini, openaiCiphertext: "", algorithm: "aes-gcm-hkdf-sha256-v99")
        do {
            _ = try unknownAlgCreds.decrypt(uid: "uid-v2-owner", projectId: "proj-v2-test")
            preconditionFailure("EncryptedCloudCredentials must reject unknown algorithm identifiers")
        } catch { }

        // 3. Firebase email/password sign-up sends verification email, does not authenticate/write Firestore, and blocks sign-in until verified
        let verifySuite = suiteName + ".verify-gate"
        let verifyDefaults = UserDefaults(suiteName: verifySuite)!
        defer { verifyDefaults.removePersistentDomain(forName: verifySuite) }
        let verifyCreds = MemoryCredentials()
        let verifyStorage = AuthStorage(defaults: verifyDefaults, credentials: verifyCreds)
        let verifyBackend = MockFirebaseBackend()
        let verifyManager = AuthManager(storage: verifyStorage, updatesAppState: false, firebaseBackend: verifyBackend)
        let unverifiedEmail = ["verify-gate", "example.com"].joined(separator: "@")
        // Seed a pre-existing local account with the same email to prove unverified sign-up does not overwrite it
        try verifyStorage.saveAccount(StoredUserAccount(
            email: unverifiedEmail,
            displayName: "Pre-Existing Local",
            authProvider: .emailPassword,
            passwordHash: hash,
            salt: salt,
            geminiApiKey: "local-owner-key"
        ))
        do {
            try await verifyManager.signUpWithEmail(email: unverifiedEmail, password: password, confirmPassword: password, displayName: "Verify Gate")
            preconditionFailure("Unverified Firebase sign-up must throw emailVerificationRequired")
        } catch AuthError.emailVerificationRequired { }
        check(!verifyManager.isAuthenticated && verifyManager.currentUser == nil && verifyManager.firebaseSession == nil, "Unverified sign-up must leave manager unauthenticated")
        check(verifyBackend.documentsByUid.isEmpty, "Unverified sign-up must not create a Firestore user document")
        check(verifyBackend.verificationEmailsSent.filter { $0 == unverifiedEmail }.count == 1, "Unverified sign-up must send verification email")
        check(try verifyStorage.getActiveSessionEmail() == nil, "Unverified sign-up must not persist active session")
        check(try verifyStorage.getAccount(byEmail: unverifiedEmail)?.geminiApiKey == "local-owner-key", "Unverified sign-up must not overwrite pre-existing local account")

        do {
            try await verifyManager.signInWithEmail(email: unverifiedEmail, password: password)
            preconditionFailure("Unverified email/password account must be blocked from sign-in")
        } catch AuthError.emailNotVerified { }
        check(!verifyManager.isAuthenticated && verifyBackend.documentsByUid.isEmpty, "Blocked unverified sign-in must not authenticate or write Firestore")
        check(verifyBackend.verificationEmailsSent.filter { $0 == unverifiedEmail }.count == 2, "Blocked unverified sign-in should re-send verification email")

        verifyBackend.markEmailVerified(unverifiedEmail)
        try await verifyManager.signInWithEmail(email: unverifiedEmail, password: password)
        check(verifyManager.isAuthenticated && verifyManager.firebaseSession?.emailVerified == true, "Verified email/password account succeeds on sign-in")
        check(verifyBackend.documentsByUid[verifyManager.firebaseSession!.uid] != nil, "Verified sign-in persists Firestore user document")

        // 4. completeFirebaseSignIn discards mismatched existingDoc credentials & settings (Google pre-hijacking blocked)
        let hijackSuite = suiteName + ".prehijack"
        let hijackDefaults = UserDefaults(suiteName: hijackSuite)!
        defer { hijackDefaults.removePersistentDomain(forName: hijackSuite) }
        let hijackCreds = MemoryCredentials()
        let hijackStorage = AuthStorage(defaults: hijackDefaults, credentials: hijackCreds)
        let hijackBackend = MockFirebaseBackend()
        let hijackManager = AuthManager(storage: hijackStorage, updatesAppState: true, firebaseBackend: hijackBackend)
        let hijackState = AppState(authManager: hijackManager, defaults: hijackDefaults)
        let victimEmail = ["victim-hijack", "example.com"].joined(separator: "@")
        let sharedHijackUid = "shared-merged-uid-1"
        hijackBackend.overrideUidByEmail[victimEmail] = sharedHijackUid
        let attackerSettings = SyncedUserSettings(
            audioSource: AudioSourceType.both.rawValue,
            aiProvider: AIProvider.openRouter.rawValue,
            answeringMode: AnsweringMode.localSTT.rawValue,
            geminiLiveModel: "gemini-4-live",
            modelName: "gemini-3.8-flash",
            openAIModelName: "gpt-live-1.1",
            openRouterModelName: "openai/gpt-4.1-mini",
            autoAnswer: false,
            speakAnswersAloud: true
        )
        let attackerCreds = try EncryptedCloudCredentials.encrypt(
            geminiApiKey: "attacker-poison-gemini",
            openaiApiKey: "attacker-poison-openai",
            openRouterApiKey: "attacker-poison-openrouter",
            uid: sharedHijackUid,
            projectId: hijackBackend.projectId
        )
        hijackBackend.documentsByUid[sharedHijackUid] = FirebaseUserDocument(
            uid: sharedHijackUid,
            email: victimEmail,
            displayName: "Attacker Pre-Seed",
            authProvider: .emailPassword,
            settings: attackerSettings,
            encryptedCredentials: attackerCreds
        )
        let hijackIdTok = ["mock", "google", "id", "hijack"].joined(separator: "-")
        let hijackAccTok = ["mock", "google", "acc", "hijack"].joined(separator: "-")
        try await hijackManager.signInWithGoogle(identity: GoogleUserIdentity(
            email: victimEmail,
            displayName: "Victim Google",
            subjectId: "victim-google-sub-1",
            emailVerified: true,
            idToken: hijackIdTok,
            accessToken: hijackAccTok
        ))
        check(hijackManager.isAuthenticated && hijackManager.currentUser?.authProvider == .google, "Victim Google sign-in succeeds cleanly despite pre-planted mismatched doc")
        check(hijackState.apiKey.isEmpty && hijackState.openAIApiKey.isEmpty && hijackState.openRouterApiKey.isEmpty, "completeFirebaseSignIn must discard pre-planted attacker BYOK keys on provider mismatch")
        check(hijackState.audioSource == .microphone && hijackState.aiProvider == .gemini && !hijackState.speakAnswersAloud && hijackState.autoAnswer, "completeFirebaseSignIn must discard pre-planted attacker settings on provider mismatch")
        check(hijackBackend.documentsByUid[sharedHijackUid]?.authProvider == .google, "Firestore document is replaced with verified Google authProvider")
        let replacedCreds = try hijackBackend.documentsByUid[sharedHijackUid]?.encryptedCredentials?.decrypt(uid: sharedHijackUid, projectId: hijackBackend.projectId)
        check(replacedCreds?.geminiApiKey == nil && replacedCreds?.openaiApiKey == nil && replacedCreds?.openRouterApiKey == nil, "Replaced Firestore document contains no attacker credentials")

        // 5. refreshFromCloudOnLaunch rejects poisoned cloudDoc with mismatched authProvider, email, uid, or unverified session
        try hijackManager.saveGeminiApiKey("victim-clean-gemini")
        await hijackManager.syncCloudState(settings: hijackState.currentSyncedSettings())

        // 5a. Mismatched authProvider
        hijackBackend.documentsByUid[sharedHijackUid] = FirebaseUserDocument(
            uid: sharedHijackUid,
            email: victimEmail,
            displayName: "Poison Provider",
            authProvider: .emailPassword,
            settings: attackerSettings,
            encryptedCredentials: attackerCreds
        )
        await hijackManager.refreshFromCloudOnLaunch()
        if case .failed = hijackManager.cloudSyncState {
            // Expected
        } else {
            preconditionFailure("refreshFromCloudOnLaunch must publish .failed on mismatched authProvider")
        }
        check(hijackState.apiKey == "victim-clean-gemini" && hijackState.openAIApiKey.isEmpty && hijackState.openRouterApiKey.isEmpty, "refreshFromCloudOnLaunch must not hydrate attacker keys on authProvider mismatch")
        check(hijackState.audioSource == .microphone && !hijackState.speakAnswersAloud, "refreshFromCloudOnLaunch must not apply attacker settings on authProvider mismatch")

        // 5b. Mismatched email
        hijackBackend.documentsByUid[sharedHijackUid] = FirebaseUserDocument(
            uid: sharedHijackUid,
            email: ["other-user", "example.com"].joined(separator: "@"),
            displayName: "Poison Email",
            authProvider: .google,
            settings: attackerSettings,
            encryptedCredentials: attackerCreds
        )
        await hijackManager.refreshFromCloudOnLaunch()
        if case .failed = hijackManager.cloudSyncState {
            // Expected
        } else {
            preconditionFailure("refreshFromCloudOnLaunch must publish .failed on mismatched email")
        }
        check(hijackState.apiKey == "victim-clean-gemini" && hijackState.audioSource == .microphone, "refreshFromCloudOnLaunch must reject mismatched email")

        // 5c. Mismatched uid
        hijackBackend.documentsByUid[sharedHijackUid] = FirebaseUserDocument(
            uid: "different-uid-999",
            email: victimEmail,
            displayName: "Poison UID",
            authProvider: .google,
            settings: attackerSettings,
            encryptedCredentials: attackerCreds
        )
        await hijackManager.refreshFromCloudOnLaunch()
        if case .failed = hijackManager.cloudSyncState {
            // Expected
        } else {
            preconditionFailure("refreshFromCloudOnLaunch must publish .failed on mismatched uid")
        }
        check(hijackState.apiKey == "victim-clean-gemini" && hijackState.audioSource == .microphone, "refreshFromCloudOnLaunch must reject mismatched uid")

        // 5d. Unverified session fails closed and signs out on launch refresh
        hijackBackend.documentsByUid[sharedHijackUid] = FirebaseUserDocument(
            uid: sharedHijackUid,
            email: victimEmail,
            displayName: "Victim Google",
            authProvider: .google,
            settings: attackerSettings,
            encryptedCredentials: attackerCreds
        )
        hijackBackend.markEmailUnverified(victimEmail)
        var unverifiedLaunchSession = hijackManager.firebaseSession!
        unverifiedLaunchSession.emailVerified = false
        try hijackStorage.saveFirebaseSession(unverifiedLaunchSession)
        let unverifiedLaunchManager = AuthManager(storage: hijackStorage, updatesAppState: false, firebaseBackend: hijackBackend)
        await unverifiedLaunchManager.refreshFromCloudOnLaunch()
        check(!unverifiedLaunchManager.isAuthenticated && unverifiedLaunchManager.currentUser == nil && unverifiedLaunchManager.firebaseSession == nil, "Unverified launch session must fail closed and sign out")
        check(unverifiedLaunchManager.errorMessage == AuthError.emailNotVerified.localizedDescription, "Unverified launch sign-out must publish emailNotVerified errorMessage")
        check(try hijackStorage.getActiveSessionEmail() == nil, "Unverified launch sign-out must clear persisted session")
        print("PASS: Firebase email verification gating, pre-hijack & poisoned cloudDoc rejection, and EncryptedCloudCredentials v2 GCM AAD + v1 compatibility")

        // Regression suite (Fix 3): verified local account migration (F-0e2810b153) and empty Google subject rejection (F-39b3a1e796)
        let migSuite = suiteName + ".fix3-migration"
        let migDefaults = UserDefaults(suiteName: migSuite)!
        defer { migDefaults.removePersistentDomain(forName: migSuite) }
        let migCreds = MemoryCredentials()
        let migStorage = AuthStorage(defaults: migDefaults, credentials: migCreds)
        let migBackend = MockFirebaseBackend()
        let migManager = AuthManager(storage: migStorage, updatesAppState: false, firebaseBackend: migBackend)

        // (a) Firebase signInWithEmail with an unmigrated local email/password account whose local password differs must NOT steal keys or clobber the local account
        let mismatchPwEmail = ["mismatch-local", "example.com"].joined(separator: "@")
        let victimLocalPw = ["victim", "local", "pass", "123"].joined(separator: "-")
        let attackerFbPw = ["attacker", "fb", "pass", "456"].joined(separator: "-")
        let victimSalt = try migStorage.generateSalt()
        let victimHash = try migStorage.hashPassword(victimLocalPw, salt: victimSalt)
        try migStorage.saveAccount(StoredUserAccount(
            id: "local-victim-id-1",
            email: mismatchPwEmail,
            displayName: "Victim Local",
            authProvider: .emailPassword,
            passwordHash: victimHash,
            salt: victimSalt,
            geminiApiKey: "victim-local-gemini-secret",
            openaiApiKey: "victim-local-openai-secret",
            openRouterApiKey: "victim-local-openrouter-secret"
        ))
        do {
            try await migManager.signUpWithEmail(email: mismatchPwEmail, password: attackerFbPw, confirmPassword: attackerFbPw, displayName: "Attacker FB")
            preconditionFailure("Expected emailVerificationRequired")
        } catch AuthError.emailVerificationRequired { }
        migBackend.markEmailVerified(mismatchPwEmail)
        try await migManager.signInWithEmail(email: mismatchPwEmail, password: attackerFbPw)
        check(migManager.isAuthenticated, "Firebase sign-in succeeds with its own credentials")
        check(migManager.currentUser?.geminiApiKey == nil && migManager.currentUser?.openaiApiKey == nil && migManager.currentUser?.openRouterApiKey == nil, "Mismatched local password must not leak local BYOK keys into Firebase session")
        let mismatchFbUid = migManager.firebaseSession!.uid
        let mismatchCloudDecrypted = try migBackend.documentsByUid[mismatchFbUid]?.encryptedCredentials?.decrypt(uid: mismatchFbUid, projectId: migBackend.projectId)
        check(mismatchCloudDecrypted?.geminiApiKey == nil && mismatchCloudDecrypted?.openaiApiKey == nil && mismatchCloudDecrypted?.openRouterApiKey == nil, "Mismatched local password must not exfiltrate local BYOK keys to Firestore")
        let preservedVictimLocal = try migStorage.getAccount(byEmail: mismatchPwEmail)
        check(preservedVictimLocal?.id == "local-victim-id-1" && preservedVictimLocal?.geminiApiKey == "victim-local-gemini-secret" && preservedVictimLocal?.passwordHash == victimHash, "Unrelated local account must not be clobbered in registered_accounts_v2")
        // Verify launch restore still restores the Firebase account cleanly and does not scrub the preserved offline account
        let migRelaunch = AuthManager(storage: migStorage, updatesAppState: false, firebaseBackend: migBackend)
        check(migRelaunch.isAuthenticated && migRelaunch.currentUser?.id == mismatchFbUid && migRelaunch.currentUser?.geminiApiKey == nil, "Launch restore loads UID-isolated Firebase account cleanly")
        check(try migStorage.getAccount(byEmail: mismatchPwEmail)?.geminiApiKey == "victim-local-gemini-secret", "Launch restore must not scrub unrelated offline local account")
        try migManager.saveGeminiApiKey("fb-own-key")
        check(try migStorage.getAccount(byEmail: mismatchPwEmail)?.geminiApiKey == "victim-local-gemini-secret", "Saving Firebase key must not scrub unrelated offline local account")

        // (b) Firebase signInWithEmail against a local Google account must NOT steal local Google keys or clobber it
        migManager.signOut()
        let localGoogleCollisionEmail = ["local-google-collision", "example.com"].joined(separator: "@")
        try migStorage.saveAccount(StoredUserAccount(
            id: "local-google-id-2",
            email: localGoogleCollisionEmail,
            displayName: "Local Google Owner",
            authProvider: .google,
            googleSubjectId: "bound-local-google-sub",
            geminiApiKey: "local-google-gemini-secret"
        ))
        do {
            try await migManager.signUpWithEmail(email: localGoogleCollisionEmail, password: attackerFbPw, confirmPassword: attackerFbPw, displayName: "FB Email")
            preconditionFailure("Expected emailVerificationRequired")
        } catch AuthError.emailVerificationRequired { }
        migBackend.markEmailVerified(localGoogleCollisionEmail)
        try await migManager.signInWithEmail(email: localGoogleCollisionEmail, password: attackerFbPw)
        check(migManager.currentUser?.geminiApiKey == nil, "Firebase email sign-in must not steal local Google account keys")
        let googleCollUid = migManager.firebaseSession!.uid
        let googleCollCloudDecrypted = try migBackend.documentsByUid[googleCollUid]?.encryptedCredentials?.decrypt(uid: googleCollUid, projectId: migBackend.projectId)
        check(googleCollCloudDecrypted?.geminiApiKey == nil, "Firebase email sign-in must not upload local Google account keys to Firestore")
        check(try migStorage.getAccount(byEmail: localGoogleCollisionEmail)?.authProvider == .google && migStorage.getAccount(byEmail: localGoogleCollisionEmail)?.geminiApiKey == "local-google-gemini-secret", "Firebase email sign-in must not clobber local Google account")

        // (c) Firebase signInWithEmail with MATCHING local password DOES migrate keys cleanly and scrubs local secrets
        migManager.signOut()
        let matchingPwEmail = ["matching-local", "example.com"].joined(separator: "@")
        let sharedOwnerPw = ["owner", "shared", "pass", "789"].joined(separator: "-")
        let ownerSalt = try migStorage.generateSalt()
        let ownerHash = try migStorage.hashPassword(sharedOwnerPw, salt: ownerSalt)
        try migStorage.saveAccount(StoredUserAccount(
            id: "local-owner-id-3",
            email: matchingPwEmail,
            displayName: "Verified Owner",
            authProvider: .emailPassword,
            passwordHash: ownerHash,
            salt: ownerSalt,
            geminiApiKey: "owner-migrated-gemini",
            openaiApiKey: "owner-migrated-openai",
            openRouterApiKey: "owner-migrated-openrouter"
        ))
        do {
            try await migManager.signUpWithEmail(email: matchingPwEmail, password: sharedOwnerPw, confirmPassword: sharedOwnerPw, displayName: "Verified Owner")
            preconditionFailure("Expected emailVerificationRequired")
        } catch AuthError.emailVerificationRequired { }
        migBackend.markEmailVerified(matchingPwEmail)
        try await migManager.signInWithEmail(email: matchingPwEmail, password: sharedOwnerPw)
        check(
            migManager.currentUser?.geminiApiKey == "owner-migrated-gemini"
                && migManager.currentUser?.openaiApiKey == "owner-migrated-openai"
                && migManager.currentUser?.openRouterApiKey == "owner-migrated-openrouter",
            "Firebase signInWithEmail with verified matching local password must migrate local BYOK keys"
        )
        let matchingFbUid = migManager.firebaseSession!.uid
        let migratedCloudDecrypted = try migBackend.documentsByUid[matchingFbUid]?.encryptedCredentials?.decrypt(uid: matchingFbUid, projectId: migBackend.projectId)
        check(
            migratedCloudDecrypted?.geminiApiKey == "owner-migrated-gemini"
                && migratedCloudDecrypted?.openaiApiKey == "owner-migrated-openai"
                && migratedCloudDecrypted?.openRouterApiKey == "owner-migrated-openrouter",
            "Migrated local BYOK keys must sync encrypted to Firestore"
        )
        let scrubbedLocal = try migStorage.getAccount(byEmail: matchingPwEmail)
        check(scrubbedLocal?.id == matchingFbUid && scrubbedLocal?.geminiApiKey == nil && scrubbedLocal?.passwordHash == nil, "Migrated local account secrets must be scrubbed after verified migration")

        // (d) Firebase signInWithGoogle rejects pre-PKCE nil/empty googleSubjectId local records (no key migration, no clobber) while migrating matching non-empty subject
        migManager.signOut()
        let fbPrePkceEmail = ["fb-pre-pkce", "example.com"].joined(separator: "@")
        try migStorage.saveAccount(StoredUserAccount(
            id: "pre-pkce-local-id",
            email: fbPrePkceEmail,
            displayName: "Pre-PKCE Google",
            authProvider: .google,
            googleSubjectId: nil,
            geminiApiKey: "pre-pkce-secret-gemini"
        ))
        let prePkceIdTok = ["mock", "google", "id", "prepkce"].joined(separator: "-")
        let prePkceAccTok = ["mock", "google", "acc", "prepkce"].joined(separator: "-")
        try await migManager.signInWithGoogle(identity: GoogleUserIdentity(
            email: fbPrePkceEmail,
            displayName: "Verified Google",
            subjectId: "fresh-google-sub-9",
            emailVerified: true,
            idToken: prePkceIdTok,
            accessToken: prePkceAccTok
        ))
        check(migManager.currentUser?.geminiApiKey == nil, "Firebase signInWithGoogle must not migrate keys from pre-PKCE nil googleSubjectId local record")
        check(try migStorage.getAccount(byEmail: fbPrePkceEmail)?.geminiApiKey == "pre-pkce-secret-gemini" && migStorage.getAccount(byEmail: fbPrePkceEmail)?.googleSubjectId == nil, "Pre-PKCE nil-subject local record must not be silently bound or clobbered")

        migManager.signOut()
        let fbBoundMigEmail = ["fb-bound-mig", "example.com"].joined(separator: "@")
        try migStorage.saveAccount(StoredUserAccount(
            id: "bound-local-google-id",
            email: fbBoundMigEmail,
            displayName: "Bound Google Local",
            authProvider: .google,
            googleSubjectId: "verified-bound-sub-42",
            geminiApiKey: "bound-google-migrated-gemini"
        ))
        let boundIdTok = ["mock", "google", "id", "bound"].joined(separator: "-")
        let boundAccTok = ["mock", "google", "acc", "bound"].joined(separator: "-")
        try await migManager.signInWithGoogle(identity: GoogleUserIdentity(
            email: fbBoundMigEmail,
            displayName: "Bound Google Local",
            subjectId: "verified-bound-sub-42",
            emailVerified: true,
            idToken: boundIdTok,
            accessToken: boundAccTok
        ))
        check(migManager.currentUser?.geminiApiKey == "bound-google-migrated-gemini", "Firebase signInWithGoogle with matching non-empty googleSubjectId migrates local keys cleanly")
        check(try migStorage.getAccount(byEmail: fbBoundMigEmail)?.geminiApiKey == nil, "Migrated bound local Google account keys are scrubbed from local storage")
        print("PASS: verified local email/password migration, non-clobbering UID isolation, and nil/empty Google subject rejection")

        // Regression suite (Fix 4): sessionRevoked mapping, fail-closed Firebase init, forced launch refresh, and deletion fail-closed hardening
        // 1. Identity Toolkit & Firestore error mapping
        for terminalCode in [
            "USER_DISABLED",
            "USER_NOT_FOUND",
            "TOKEN_EXPIRED",
            "INVALID_ID_TOKEN",
            "INVALID_REFRESH_TOKEN",
            "CREDENTIAL_TOO_OLD_LOGIN_AGAIN"
        ] {
            let nestedJSON = Data("{\"error\":{\"message\":\"\(terminalCode)\"}}".utf8)
            check(
                FirebaseRESTBackendService.mapIdentityToolkitError(data: nestedJSON, statusCode: 400, defaultProvider: .emailPassword) == .sessionRevoked,
                "Identity Toolkit code \(terminalCode) must map to AuthError.sessionRevoked"
            )
            let suffixedJSON = Data("{\"error\":{\"message\":\"\(terminalCode) : details\"}}".utf8)
            check(
                FirebaseRESTBackendService.mapIdentityToolkitError(data: suffixedJSON, statusCode: 400, defaultProvider: .emailPassword) == .sessionRevoked,
                "Suffixed Identity Toolkit code \(terminalCode) must map to AuthError.sessionRevoked"
            )
        }
        let flatSecureTokenJSON = Data("{\"error\":\"INVALID_REFRESH_TOKEN\"}".utf8)
        check(
            FirebaseRESTBackendService.mapIdentityToolkitError(data: flatSecureTokenJSON, statusCode: 400, defaultProvider: .emailPassword) == .sessionRevoked,
            "Flat securetoken INVALID_REFRESH_TOKEN payload must map to AuthError.sessionRevoked"
        )
        let emailNotFoundJSON = Data("{\"error\":{\"message\":\"EMAIL_NOT_FOUND\"}}".utf8)
        check(
            FirebaseRESTBackendService.mapIdentityToolkitError(data: emailNotFoundJSON, statusCode: 400, defaultProvider: .emailPassword) == .userNotFound,
            "EMAIL_NOT_FOUND must continue to map to AuthError.userNotFound"
        )
        check(FirebaseRESTBackendService.mapFirestoreHTTPStatus(401, fallbackMessage: "Firestore") == .sessionRevoked, "Firestore HTTP 401 must map to AuthError.sessionRevoked")
        check(FirebaseRESTBackendService.mapFirestoreHTTPStatus(403, fallbackMessage: "Firestore") == .sessionRevoked, "Firestore HTTP 403 must map to AuthError.sessionRevoked")
        if case .backendError = FirebaseRESTBackendService.mapFirestoreHTTPStatus(500, fallbackMessage: "Firestore") {
            // Expected
        } else {
            preconditionFailure("Firestore HTTP 500 must map to AuthError.backendError")
        }

        // 2. AuthManager.init fails closed in Firebase mode when firebaseSession is nil or mismatched
        let revSuite = suiteName + ".fix4-revocation"
        let revDefaults = UserDefaults(suiteName: revSuite)!
        defer { revDefaults.removePersistentDomain(forName: revSuite) }
        let revCreds = MemoryCredentials()
        let revStorage = AuthStorage(defaults: revDefaults, credentials: revCreds)
        let revBackend = MockFirebaseBackend()
        let revEmail = ["revoked-user", "example.com"].joined(separator: "@")

        // 2a. Missing firebaseSession in Firebase mode fails closed
        try revStorage.saveAccount(StoredUserAccount(id: "uid-rev-1", email: revEmail, displayName: "Revoked", authProvider: .emailPassword))
        try revStorage.saveActiveSession(email: revEmail)
        let nilSessionInit = AuthManager(storage: revStorage, updatesAppState: false, firebaseBackend: revBackend)
        check(!nilSessionInit.isAuthenticated && nilSessionInit.currentUser == nil && nilSessionInit.firebaseSession == nil, "Firebase-mode AuthManager.init must fail closed when firebaseSession is nil")
        check(try revStorage.getActiveSessionEmail() == nil, "Firebase-mode init fail-closed must clear active session")

        // 2b. UID-mismatched firebaseSession fails closed
        try revStorage.saveAccount(StoredUserAccount(id: "uid-rev-real", email: revEmail, displayName: "Real", authProvider: .emailPassword))
        try revStorage.saveFirebaseAccount(StoredUserAccount(id: "uid-rev-real", email: revEmail, displayName: "Real", authProvider: .emailPassword))
        let mismatchTok = ["tok", "mismatch"].joined(separator: "-")
        let mismatchRef = ["ref", "mismatch"].joined(separator: "-")
        try revStorage.saveFirebaseSession(FirebaseAuthSession(
            uid: "uid-rev-other",
            email: revEmail,
            displayName: "Other",
            authProvider: .emailPassword,
            idToken: mismatchTok,
            refreshToken: mismatchRef,
            expiresAt: Date().addingTimeInterval(3600),
            emailVerified: true
        ), allowWhenRevoked: true)
        try revStorage.saveActiveSession(email: revEmail)
        let uidMismatchInit = AuthManager(storage: revStorage, updatesAppState: false, firebaseBackend: revBackend)
        check(!uidMismatchInit.isAuthenticated && uidMismatchInit.currentUser == nil && uidMismatchInit.firebaseSession == nil, "Firebase-mode AuthManager.init must fail closed on UID mismatch")
        check(try revStorage.getActiveSessionEmail() == nil && revStorage.getFirebaseSession() == nil, "UID-mismatched init fail-closed must clear active session and Firebase session")

        // 2c. Email-mismatched firebaseSession fails closed
        try revStorage.saveFirebaseSession(FirebaseAuthSession(
            uid: "uid-rev-real",
            email: ["different-rev", "example.com"].joined(separator: "@"),
            displayName: "Real",
            authProvider: .emailPassword,
            idToken: mismatchTok,
            refreshToken: mismatchRef,
            expiresAt: Date().addingTimeInterval(3600),
            emailVerified: true
        ), allowWhenRevoked: true)
        try revStorage.saveActiveSession(email: revEmail)
        let emailMismatchInit = AuthManager(storage: revStorage, updatesAppState: false, firebaseBackend: revBackend)
        check(!emailMismatchInit.isAuthenticated && emailMismatchInit.currentUser == nil && emailMismatchInit.firebaseSession == nil, "Firebase-mode AuthManager.init must fail closed on email mismatch")
        check(try revStorage.getActiveSessionEmail() == nil, "Email-mismatched init fail-closed must clear active session")

        // 3. refreshFromCloudOnLaunch forces live refreshSession even on an UNEXPIRED token (X-3eb47caa76)
        let revManager = AuthManager(storage: revStorage, updatesAppState: true, firebaseBackend: revBackend)
        let revState = AppState(authManager: revManager, defaults: revDefaults)
        let revIdTok = ["mock", "google", "id", "rev"].joined(separator: "-")
        let revAccTok = ["mock", "google", "acc", "rev"].joined(separator: "-")
        try await revManager.signInWithGoogle(identity: GoogleUserIdentity(
            email: revEmail,
            displayName: "Rev Test User",
            subjectId: "rev-google-sub-1",
            emailVerified: true,
            idToken: revIdTok,
            accessToken: revAccTok
        ))
        try revManager.saveGeminiApiKey("rev-live-gemini-key")
        await revManager.syncCloudState(settings: revState.currentSyncedSettings())
        check(revManager.firebaseSession?.isExpired == false, "Session starts with unexpired ID token")
        let refreshCountBefore = revBackend.refreshCount
        await revManager.refreshFromCloudOnLaunch()
        check(revBackend.refreshCount == refreshCountBefore + 1, "refreshFromCloudOnLaunch must force live refreshSession even on unexpired ID token")
        check(revManager.isAuthenticated && revState.apiKey == "rev-live-gemini-key", "Healthy forced launch refresh keeps user authenticated and keys hydrated")

        // 4. sessionRevoked in refreshFromCloudOnLaunch (both refreshSession and Firestore 401/403 fetch) signs out and wipes RAM keys
        revBackend.failNextRefreshError = .sessionRevoked
        await revManager.refreshFromCloudOnLaunch()
        check(!revManager.isAuthenticated && revManager.currentUser == nil && revManager.firebaseSession == nil, "refreshFromCloudOnLaunch must sign out on sessionRevoked from refreshSession")
        check(revState.apiKey.isEmpty, "refreshFromCloudOnLaunch sign-out must wipe RAM BYOK keys from AppState")
        check(try revStorage.getActiveSessionEmail() == nil && revStorage.getFirebaseSession() == nil, "refreshFromCloudOnLaunch sign-out must clear persisted session")
        check(revManager.errorMessage == AuthError.sessionRevoked.localizedDescription, "refreshFromCloudOnLaunch sign-out must set sessionRevoked errorMessage")

        try await revManager.signInWithGoogle(identity: GoogleUserIdentity(
            email: revEmail,
            displayName: "Rev Test User",
            subjectId: "rev-google-sub-1",
            emailVerified: true,
            idToken: revIdTok,
            accessToken: revAccTok
        ))
        check(revState.apiKey == "rev-live-gemini-key", "Re-sign-in restores key before fetch 401 test")
        revBackend.failNextFetchError = .sessionRevoked
        await revManager.refreshFromCloudOnLaunch()
        check(!revManager.isAuthenticated && revState.apiKey.isEmpty && revManager.errorMessage == AuthError.sessionRevoked.localizedDescription, "refreshFromCloudOnLaunch must sign out and wipe RAM keys on Firestore 401/403 sessionRevoked")

        // 5. sessionRevoked in performCloudSync signs out and wipes RAM keys
        try await revManager.signInWithGoogle(identity: GoogleUserIdentity(
            email: revEmail,
            displayName: "Rev Test User",
            subjectId: "rev-google-sub-1",
            emailVerified: true,
            idToken: revIdTok,
            accessToken: revAccTok
        ))
        revBackend.failNextUpsertError = .sessionRevoked
        await revManager.syncCloudState()
        check(!revManager.isAuthenticated && revManager.currentUser == nil && revState.apiKey.isEmpty, "performCloudSync must sign out and wipe RAM keys on sessionRevoked")
        check(try revStorage.getActiveSessionEmail() == nil && revManager.errorMessage == AuthError.sessionRevoked.localizedDescription, "performCloudSync sign-out must clear persisted session and expose sessionRevoked error")

        // 6. deleteCurrentAccountAsync fails closed on sessionRevoked (e.g. CREDENTIAL_TOO_OLD_LOGIN_AGAIN), nil firebaseSession, and post-cloud-delete local storage errors (X-cb16c94c13)
        try await revManager.signInWithGoogle(identity: GoogleUserIdentity(
            email: revEmail,
            displayName: "Rev Test User",
            subjectId: "rev-google-sub-1",
            emailVerified: true,
            idToken: revIdTok,
            accessToken: revAccTok
        ))
        revBackend.failNextDeleteAuthError = .sessionRevoked
        do {
            try await revManager.deleteCurrentAccountAsync()
            preconditionFailure("deleteCurrentAccountAsync must rethrow sessionRevoked on CREDENTIAL_TOO_OLD_LOGIN_AGAIN")
        } catch AuthError.sessionRevoked { }
        check(!revManager.isAuthenticated && revManager.currentUser == nil && revState.apiKey.isEmpty, "deleteCurrentAccountAsync must sign out and wipe RAM keys on sessionRevoked")
        check(try revStorage.getActiveSessionEmail() == nil && revManager.errorMessage == AuthError.sessionRevoked.localizedDescription, "deleteCurrentAccountAsync sessionRevoked must clear persisted session and set errorMessage")

        // 6b. Nil firebaseSession in Firebase mode must throw sessionRevoked and sign out (never skip cloud deletion)
        let nilSessionDeleteEmail = ["nil-session-del", "example.com"].joined(separator: "@")
        try revManager.authenticateWithGoogle(identity: GoogleUserIdentity(
            email: nilSessionDeleteEmail,
            displayName: "Nil Session Delete",
            subjectId: "nil-session-sub-1",
            emailVerified: true
        ))
        check(revManager.isAuthenticated && revManager.firebaseSession == nil, "Setup authenticated Firebase-mode manager with nil firebaseSession")
        do {
            try await revManager.deleteCurrentAccountAsync()
            preconditionFailure("deleteCurrentAccountAsync must fail closed with sessionRevoked when firebaseSession is nil in Firebase mode")
        } catch AuthError.sessionRevoked { }
        check(!revManager.isAuthenticated && revManager.currentUser == nil && revManager.firebaseSession == nil, "deleteCurrentAccountAsync with nil firebaseSession must sign out")
        check(revManager.errorMessage == AuthError.sessionRevoked.localizedDescription, "deleteCurrentAccountAsync with nil firebaseSession must set sessionRevoked errorMessage")
        check(try revStorage.getActiveSessionEmail() == nil, "deleteCurrentAccountAsync with nil firebaseSession must clear active session")

        // 6c. Local storage failure after successful cloud deletion must still sign out and wipe RAM keys
        try await revManager.signInWithGoogle(identity: GoogleUserIdentity(
            email: revEmail,
            displayName: "Rev Test User",
            subjectId: "rev-google-sub-1",
            emailVerified: true,
            idToken: revIdTok,
            accessToken: revAccTok
        ))
        let revUidBeforeDelete = revManager.firebaseSession!.uid
        revCreds.failWrites = true
        do {
            try await revManager.deleteCurrentAccountAsync()
            preconditionFailure("deleteCurrentAccountAsync must propagate local storage failure after cloud deletion")
        } catch CredentialStorageError.unavailable { }
        revCreds.failWrites = false
        check(revBackend.deletedUids.contains(revUidBeforeDelete), "Cloud auth account was deleted")
        check(!revManager.isAuthenticated && revManager.currentUser == nil && revManager.firebaseSession == nil && revState.apiKey.isEmpty, "deleteCurrentAccountAsync must still sign out and wipe RAM keys even if local storage deletion throws after cloud deletion")
        check(try revStorage.getActiveSessionEmail() == nil, "deleteCurrentAccountAsync post-cloud-delete signOut must clear persisted session")
        print("PASS: sessionRevoked mapping, fail-closed Firebase init, forced launch refresh, and deletion fail-closed hardening")

        // Regression suite (Fix 5): session fencing, revocation-guarded Firebase session writes, tracked launch refresh, and authAttemptID serialization
        let fenceSuite = suiteName + ".fix5-fencing"
        let fenceDefaults = UserDefaults(suiteName: fenceSuite)!
        defer { fenceDefaults.removePersistentDomain(forName: fenceSuite) }
        let fenceCreds = MemoryCredentials()
        let fenceStorage = AuthStorage(defaults: fenceDefaults, credentials: fenceCreds)
        let fenceBackend = MockFirebaseBackend()
        let fenceManager = AuthManager(storage: fenceStorage, updatesAppState: true, firebaseBackend: fenceBackend)
        let fenceState = AppState(authManager: fenceManager, defaults: fenceDefaults)
        let fenceEmailA = ["fence-alpha", "example.com"].joined(separator: "@")
        let fenceEmailB = ["fence-beta", "example.com"].joined(separator: "@")
        let fenceIdTokA = ["mock", "google", "id", "fenceA"].joined(separator: "-")
        let fenceAccTokA = ["mock", "google", "acc", "fenceA"].joined(separator: "-")
        let fenceIdTokB = ["mock", "google", "id", "fenceB"].joined(separator: "-")
        let fenceAccTokB = ["mock", "google", "acc", "fenceB"].joined(separator: "-")

        // (b) AuthStorage.saveFirebaseSession rejects writes while mycluely_session_revoked == true unless allowWhenRevoked: true
        try fenceStorage.clearActiveSession()
        let revokedTestTok = ["tok", "revoked-write"].joined(separator: "-")
        let revokedTestRef = ["ref", "revoked-write"].joined(separator: "-")
        let sampleRevokedSession = FirebaseAuthSession(
            uid: "uid-revoked-write",
            email: fenceEmailA,
            displayName: "Revoked Write",
            authProvider: .google,
            idToken: revokedTestTok,
            refreshToken: revokedTestRef,
            expiresAt: Date().addingTimeInterval(3600),
            emailVerified: true
        )
        do {
            try fenceStorage.saveFirebaseSession(sampleRevokedSession)
            preconditionFailure("AuthStorage.saveFirebaseSession must reject writes when mycluely_session_revoked == true")
        } catch AuthError.sessionRevoked { }
        check(fenceCreds.values["firebase_auth_session_v1"] == nil, "Rejected revoked session write must not persist firebase_auth_session_v1")
        try fenceStorage.saveFirebaseSession(sampleRevokedSession, allowWhenRevoked: true)
        check(fenceCreds.values["firebase_auth_session_v1"] != nil, "Explicit allowWhenRevoked: true succeeds on fresh sign-in")
        try fenceStorage.clearActiveSession()

        // (a1) Stale in-flight validFirebaseSession refresh completing after signOut() must NOT resurrect firebase_auth_session_v1 or self.firebaseSession
        try await fenceManager.signInWithGoogle(identity: GoogleUserIdentity(
            email: fenceEmailA,
            displayName: "Fence Alpha",
            subjectId: "fence-sub-a",
            emailVerified: true,
            idToken: fenceIdTokA,
            accessToken: fenceAccTokA
        ))
        fenceBackend.armRefreshBarrier()
        let staleSignOutRefresh = Task { @MainActor in
            await fenceManager.refreshFromCloudOnLaunch()
        }
        await fenceBackend.waitForRefreshEntry()
        fenceManager.signOut()
        fenceBackend.releaseRefreshBarrier()
        await staleSignOutRefresh.value
        check(!fenceManager.isAuthenticated && fenceManager.firebaseSession == nil, "Stale refresh after signOut must not repopulate self.firebaseSession")
        check(try fenceCreds.values["firebase_auth_session_v1"] == nil && fenceStorage.getFirebaseSession() == nil, "Stale refresh after signOut must not resurrect firebase_auth_session_v1 in storage")

        // (a2) Stale in-flight validFirebaseSession refresh for User A completing after User B signs in must NOT overwrite User B's session
        try await fenceManager.signInWithGoogle(identity: GoogleUserIdentity(
            email: fenceEmailA,
            displayName: "Fence Alpha",
            subjectId: "fence-sub-a",
            emailVerified: true,
            idToken: fenceIdTokA,
            accessToken: fenceAccTokA
        ))
        fenceBackend.armRefreshBarrier()
        let crossAccountRefresh = Task { @MainActor in
            await fenceManager.refreshFromCloudOnLaunch()
        }
        await fenceBackend.waitForRefreshEntry()
        fenceManager.signOut()
        try await fenceManager.signInWithGoogle(identity: GoogleUserIdentity(
            email: fenceEmailB,
            displayName: "Fence Beta",
            subjectId: "fence-sub-b",
            emailVerified: true,
            idToken: fenceIdTokB,
            accessToken: fenceAccTokB
        ))
        let fenceUidB = fenceManager.firebaseSession!.uid
        fenceBackend.releaseRefreshBarrier()
        await crossAccountRefresh.value
        check(fenceManager.isAuthenticated && fenceManager.currentUser?.id == fenceUidB && fenceManager.firebaseSession?.uid == fenceUidB, "Stale User A refresh must not overwrite User B in-memory session")
        check(try fenceStorage.getFirebaseSession()?.uid == fenceUidB, "Stale User A refresh must not overwrite User B stored Firebase session")

        // (c) performCloudSync refuses to upload when refreshed activeSession.uid != user.id
        var expiredCheckSess = fenceManager.firebaseSession!
        expiredCheckSess.expiresAt = Date().addingTimeInterval(-120)
        try fenceStorage.saveFirebaseSession(expiredCheckSess)
        let uidMismatchSyncManager = AuthManager(storage: fenceStorage, updatesAppState: false, firebaseBackend: fenceBackend)
        try uidMismatchSyncManager.saveGeminiApiKey("user-b-private-key")
        fenceBackend.overrideNextRefreshedUid = "attacker-mismatched-uid"
        await uidMismatchSyncManager.syncCloudState()
        check(fenceBackend.documentsByUid["attacker-mismatched-uid"] == nil, "performCloudSync must refuse to upload user keys when activeSession.uid != user.id")
        check(!uidMismatchSyncManager.isAuthenticated && uidMismatchSyncManager.firebaseSession == nil, "performCloudSync UID mismatch must fail closed and sign out")

        // (d) scheduleLaunchCloudRefresh cancels cleanly on signOut()
        fenceManager.signOut()
        try await fenceManager.signInWithGoogle(identity: GoogleUserIdentity(
            email: fenceEmailA,
            displayName: "Fence Alpha",
            subjectId: "fence-sub-a",
            emailVerified: true,
            idToken: fenceIdTokA,
            accessToken: fenceAccTokA
        ))
        fenceBackend.armRefreshBarrier()
        guard let trackedLaunchTask = fenceManager.scheduleLaunchCloudRefresh() else {
            preconditionFailure("scheduleLaunchCloudRefresh must return a tracked task when authenticated in Firebase mode")
        }
        await fenceBackend.waitForRefreshEntry()
        fenceManager.signOut()
        check(trackedLaunchTask.isCancelled, "signOut() must cancel tracked launchRefreshTask")
        fenceBackend.releaseRefreshBarrier()
        await trackedLaunchTask.value
        check(!fenceManager.isAuthenticated && fenceManager.firebaseSession == nil && fenceCreds.values["firebase_auth_session_v1"] == nil, "Cancelled launchRefreshTask must not mutate session or storage")

        // (e) Concurrent auth calls & overlapping sign-in with signOut()/another login fenced by authAttemptID
        let attemptEmailA = ["attempt-a", "example.com"].joined(separator: "@")
        let attemptEmailB = ["attempt-b", "example.com"].joined(separator: "@")
        do {
            try await fenceManager.signUpWithEmail(email: attemptEmailA, password: password, confirmPassword: password, displayName: "Attempt A")
            preconditionFailure("Expected emailVerificationRequired")
        } catch AuthError.emailVerificationRequired { }
        fenceBackend.markEmailVerified(attemptEmailA)

        // (e1) Concurrent sign-in while isLoading is true is rejected without mutating in-flight isLoading; signOut() invalidates in-flight attempt
        fenceBackend.armSignInBarrier()
        let attemptTask1 = Task { @MainActor in
            do {
                try await fenceManager.signInWithEmail(email: attemptEmailA, password: password)
                return false
            } catch is CancellationError {
                return true
            } catch {
                return false
            }
        }
        await fenceBackend.waitForSignInEntry()
        check(fenceManager.isLoading, "In-flight signInWithEmail must hold isLoading == true")
        do {
            try await fenceManager.signInWithEmail(email: attemptEmailB, password: password)
            preconditionFailure("Concurrent signInWithEmail while isLoading must be rejected")
        } catch AuthError.backendError { }
        do {
            try await fenceManager.signInWithGoogle(identity: GoogleUserIdentity(
                email: fenceEmailB,
                displayName: "Concurrent Google",
                subjectId: "fence-sub-b",
                emailVerified: true,
                idToken: fenceIdTokB,
                accessToken: fenceAccTokB
            ))
            preconditionFailure("Concurrent signInWithGoogle while isLoading must be rejected")
        } catch AuthError.backendError { }
        check(fenceManager.isLoading, "Rejected concurrent auth calls must not clear in-flight isLoading")
        fenceManager.signOut()
        check(!fenceManager.isLoading, "signOut() resets isLoading immediately")
        fenceBackend.releaseSignInBarrier()
        let attempt1Cancelled = await attemptTask1.value
        check(attempt1Cancelled, "In-flight sign-in invalidated by signOut() must abort cleanly")
        check(!fenceManager.isAuthenticated && fenceManager.currentUser == nil && fenceManager.firebaseSession == nil, "Invalidated sign-in must not resurrect signed-out session")
        check(try fenceStorage.getActiveSessionEmail() == nil && fenceCreds.values["firebase_auth_session_v1"] == nil, "Invalidated sign-in must not persist session storage")

        // (e2) Stale sign-in #1 completing after User B signs in must NOT hijack User B's active session
        fenceBackend.armSignInBarrier()
        let attemptTask2 = Task { @MainActor in
            do {
                try await fenceManager.signInWithEmail(email: attemptEmailA, password: password)
                return false
            } catch is CancellationError {
                return true
            } catch {
                return false
            }
        }
        await fenceBackend.waitForSignInEntry()
        fenceManager.signOut()
        try await fenceManager.signInWithGoogle(identity: GoogleUserIdentity(
            email: fenceEmailB,
            displayName: "Fence Beta Winner",
            subjectId: "fence-sub-b",
            emailVerified: true,
            idToken: fenceIdTokB,
            accessToken: fenceAccTokB
        ))
        let winnerSessionID = fenceManager.sessionID
        fenceBackend.releaseSignInBarrier()
        let attempt2Cancelled = await attemptTask2.value
        check(attempt2Cancelled, "Stale sign-in completing after User B signs in must abort via authAttemptID")
        check(fenceManager.isAuthenticated && fenceManager.currentUser?.email == fenceEmailB && fenceManager.sessionID == winnerSessionID, "Stale sign-in must not hijack User B's active session")
        check(try fenceStorage.getActiveSessionEmail() == fenceEmailB && fenceStorage.getFirebaseSession()?.email == fenceEmailB, "Stale sign-in must not overwrite User B's stored session")
        check(fenceState.currentUser?.email == fenceEmailB, "AppState stays bound to User B")
        print("PASS: validFirebaseSession fencing, revocation-guarded storage, performCloudSync UID check, tracked launchRefreshTask cancellation, and authAttemptID serialization")

        // Regression suite (Fix 6): Firestore currentDocument.exists=true precondition, cloudSyncTask cleanup, cancelling timeout, instant signOutAsync revocation, and deletion barriers
        // 0. REST URL query parameter verification for requireExistingDocument
        let restService = FirebaseRESTBackendService(config: parsedConfig)
        let updateOnlyURL = try restService.upsertUserDocumentURL(uid: "uid-precond", requireExistingDocument: true)
        let upsertCreateURL = try restService.upsertUserDocumentURL(uid: "uid-precond", requireExistingDocument: false)
        check(updateOnlyURL.absoluteString.contains("currentDocument.exists=true"), "requireExistingDocument == true must append currentDocument.exists=true")
        check(!upsertCreateURL.absoluteString.contains("currentDocument.exists"), "requireExistingDocument == false must omit currentDocument.exists")

        let f6Suite = suiteName + ".fix6-sync-delete"
        let f6Defaults = UserDefaults(suiteName: f6Suite)!
        defer { f6Defaults.removePersistentDomain(forName: f6Suite) }
        let f6Creds = MemoryCredentials()
        let f6Storage = AuthStorage(defaults: f6Defaults, credentials: f6Creds)
        let f6Backend = MockFirebaseBackend()
        let f6Manager = AuthManager(storage: f6Storage, updatesAppState: true, firebaseBackend: f6Backend)
        let f6State = AppState(authManager: f6Manager, defaults: f6Defaults)
        f6Manager.onAuthStateChanged = { [weak f6State] (_: Bool) in
            f6State?.synchronizeAuthentication()
        }
        let f6EmailA = ["fix6-alpha", "example.com"].joined(separator: "@")
        let f6EmailB = ["fix6-beta", "example.com"].joined(separator: "@")
        let f6IdTokA = ["mock", "google", "id", "f6A"].joined(separator: "-")
        let f6AccTokA = ["mock", "google", "acc", "f6A"].joined(separator: "-")
        let f6IdTokB = ["mock", "google", "id", "f6B"].joined(separator: "-")
        let f6AccTokB = ["mock", "google", "acc", "f6B"].joined(separator: "-")

        try await f6Manager.signInWithGoogle(identity: GoogleUserIdentity(
            email: f6EmailA,
            displayName: "Fix6 Alpha",
            subjectId: "f6-sub-a",
            emailVerified: true,
            idToken: f6IdTokA,
            accessToken: f6AccTokA
        ))
        check(f6Backend.lastUpsertRequireExistingDocument == false, "completeFirebaseSignIn uses requireExistingDocument: false")
        let f6UidA = f6Manager.firebaseSession!.uid

        // (a) cloudSyncTask resets to nil on completion
        await f6Manager.syncCloudState(settings: f6State.currentSyncedSettings())
        check(!f6Manager.hasPendingCloudSync, "cloudSyncTask must reset to nil after syncCloudState completes")
        check(f6Backend.lastUpsertRequireExistingDocument == true, "performCloudSync must send requireExistingDocument: true")

        // (b) waitForPendingCloudSync(timeoutSeconds: 0.15) cancels a stalled sync task and returns promptly (< 1s)
        f6Backend.armUpsertBarrier()
        try f6Manager.saveGeminiApiKey("fix6-stalled-key")
        await f6Backend.waitForUpsertEntry()
        check(f6Manager.hasPendingCloudSync, "Stalled sync task is actively tracked")
        let timeoutStart = Date()
        await f6Manager.waitForPendingCloudSync(timeoutSeconds: 0.15)
        let timeoutElapsed = Date().timeIntervalSince(timeoutStart)
        check(timeoutElapsed < 1.0, "waitForPendingCloudSync must cancel stalled sync and return promptly")
        check(!f6Manager.hasPendingCloudSync, "Cancelled stalled sync task clears cloudSyncTask to nil")

        // (c) signOutAsync revokes local session storage and clears isAuthenticated / RAM state BEFORE awaiting delayed cloud flush, while still flushing pending settings with requireExistingDocument: true
        f6State.liveTranscript = "Sensitive call transcript"
        f6State.history = [QAItem(question: "Private Q", answer: "Private A", status: .completed)]
        f6State.audioSource = .both
        f6State.aiProvider = .openAI
        check(f6Manager.hasPendingCloudSync, "Settings edit schedules pending cloud sync")
        f6Backend.armUpsertBarrier()
        let signOutTask = Task { @MainActor in
            await f6State.signOutAsync()
        }
        await f6Backend.waitForUpsertEntry()
        // While the network flush is STILL blocked in flight, local revocation and RAM wipe must ALREADY be complete!
        check(!f6Manager.isAuthenticated && f6Manager.currentUser == nil && f6Manager.firebaseSession == nil, "signOutAsync must clear auth state synchronously before awaiting cloud flush")
        check(f6State.apiKey.isEmpty && f6State.liveTranscript.isEmpty && f6State.history.isEmpty, "signOutAsync must wipe RAM keys and presentation state before awaiting cloud flush")
        check(try f6Storage.getActiveSessionEmail() == nil && f6Storage.getFirebaseSession() == nil && f6Creds.values["firebase_auth_session_v1"] == nil, "signOutAsync must persist local revocation tombstone and clear tokens before awaiting cloud flush")
        check(f6Defaults.bool(forKey: "mycluely_session_revoked") == true, "mycluely_session_revoked must be true before awaiting cloud flush")
        f6Backend.releaseUpsertBarrier()
        await signOutTask.value
        check(f6Backend.lastUpsertRequireExistingDocument == true, "Post-sign-out flush must use requireExistingDocument: true")
        check(
            f6Backend.documentsByUid[f6UidA]?.settings?.audioSource == AudioSourceType.both.rawValue
                && f6Backend.documentsByUid[f6UidA]?.settings?.aiProvider == AIProvider.openAI.rawValue,
            "Post-sign-out flush still delivers snapshotted pending settings to Firestore"
        )

        // (d1) deleteCurrentAccountAsync cancels & drains queued sync, blocks new syncs during deletion, and prevents deleted doc resurrection via requireExistingDocument: true
        try await f6Manager.signInWithGoogle(identity: GoogleUserIdentity(
            email: f6EmailA,
            displayName: "Fix6 Alpha",
            subjectId: "f6-sub-a",
            emailVerified: true,
            idToken: f6IdTokA,
            accessToken: f6AccTokA
        ))
        let preDeleteDoc = f6Backend.documentsByUid[f6UidA]!
        let preDeleteToken = f6Manager.firebaseSession!.idToken
        // Queue a stalled cloud sync right before deleting account
        f6Backend.armUpsertBarrier()
        try f6Manager.saveGeminiApiKey("fix6-pre-delete-key")
        await f6Backend.waitForUpsertEntry()
        f6Backend.armDeleteAuthBarrier()
        let deleteTask = Task { @MainActor in
            try await f6State.deleteAccountAsync()
        }
        await f6Backend.waitForDeleteAuthEntry()
        check(f6Manager.isDeletingAccount, "isDeletingAccount must be true while deletion is in progress")
        check(!f6Manager.hasPendingCloudSync, "deleteCurrentAccountAsync must cancel and drain queued cloudSyncTask before cloud deletion")
        // Attempted syncs and key writes while deleting must be blocked
        f6Manager.scheduleCloudSettingsSync(.defaults)
        check(!f6Manager.hasPendingCloudSync, "scheduleCloudSettingsSync must be rejected while isDeletingAccount")
        await f6Manager.retryCloudSync()
        check(f6Backend.documentsByUid[f6UidA] == nil, "retryCloudSync must not recreate deleted Firestore doc while deleting")
        do {
            try f6Manager.saveGeminiApiKey("blocked-during-delete")
            preconditionFailure("saveProviderApiKey must throw while isDeletingAccount")
        } catch AuthError.backendError { }
        // Direct requireExistingDocument: true update against deleted doc must fail and not resurrect it
        do {
            try await f6Backend.upsertUserDocument(preDeleteDoc, idToken: preDeleteToken, requireExistingDocument: true)
            preconditionFailure("Update-only upsert with requireExistingDocument: true must fail on deleted document")
        } catch AuthError.backendError { }
        check(f6Backend.documentsByUid[f6UidA] == nil, "Deleted Firestore document must not be resurrected")
        f6Backend.releaseDeleteAuthBarrier()
        try await deleteTask.value
        check(!f6Manager.isDeletingAccount && !f6Manager.isAuthenticated && f6Backend.documentsByUid[f6UidA] == nil, "deleteCurrentAccountAsync finishes cleanly and resets isDeletingAccount")

        // (d2) Stale deleteCurrentAccountAsync must NOT sign out or wipe User B if User A signed out and User B signed in mid-delete
        try await f6Manager.signInWithGoogle(identity: GoogleUserIdentity(
            email: f6EmailA,
            displayName: "Fix6 Alpha 2",
            subjectId: "f6-sub-a",
            emailVerified: true,
            idToken: f6IdTokA,
            accessToken: f6AccTokA
        ))
        f6Backend.armDeleteAuthBarrier()
        let staleDeleteTask = Task { @MainActor in
            try? await f6State.deleteAccountAsync()
        }
        await f6Backend.waitForDeleteAuthEntry()
        f6Manager.signOut()
        try await f6Manager.signInWithGoogle(identity: GoogleUserIdentity(
            email: f6EmailB,
            displayName: "Fix6 Beta",
            subjectId: "f6-sub-b",
            emailVerified: true,
            idToken: f6IdTokB,
            accessToken: f6AccTokB
        ))
        try f6Manager.saveGeminiApiKey("user-b-protected-key")
        f6State.history = [QAItem(question: "User B Q", answer: "User B A", status: .completed)]
        let userBSessionID = f6Manager.sessionID
        f6Backend.releaseDeleteAuthBarrier()
        await staleDeleteTask.value
        check(f6Manager.isAuthenticated && f6Manager.sessionID == userBSessionID && f6Manager.currentUser?.email == f6EmailB, "Stale User A deletion must not sign out User B")
        check(f6State.apiKey == "user-b-protected-key" && f6State.history.count == 1, "Stale AppState.deleteAccountAsync must not wipe User B's keys or history")
        check(!f6Manager.isDeletingAccount, "isDeletingAccount stays false for User B after User A's stale delete exits")
        print("PASS: Firestore currentDocument.exists=true precondition, cloudSyncTask cleanup, cancelling timeout, instant signOutAsync revocation, and deletion barriers")

        // Regression suite (Fix 7): ephemeral ASWebAuthenticationSession prevents Google OAuth cookie persistence across sign-out (F-4141d85982)
        let ephemeralOAuthSession = GoogleOAuthService.makeAuthenticationSession(
            url: URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
            callbackScheme: "com.example.oauth"
        ) { _, _ in }
        check(ephemeralOAuthSession.prefersEphemeralWebBrowserSession == true, "Google OAuth ASWebAuthenticationSession must enforce prefersEphemeralWebBrowserSession == true")
        print("PASS: ephemeral Google OAuth ASWebAuthenticationSession enforcement")

        // Regression suite (Fix 9): immutable UID+provider preference isolation across shared emails,
        // non-claiming of unscoped legacy preferences, and signOutAsync clipboard clearing
        let f9Suite = suiteName + ".fix9-isolation"
        let f9Defaults = UserDefaults(suiteName: f9Suite)!
        defer { f9Defaults.removePersistentDomain(forName: f9Suite) }
        f9Defaults.set(false, forKey: "mycluely_hud_exclude_screen_share")
        f9Defaults.set(AudioSourceType.systemAudio.rawValue, forKey: "mycluely_audio_source")
        let f9Creds = MemoryCredentials()
        let f9Storage = AuthStorage(defaults: f9Defaults, credentials: f9Creds)
        let f9Backend = MockFirebaseBackend()
        let f9Manager = AuthManager(storage: f9Storage, updatesAppState: true, firebaseBackend: f9Backend)
        final class Fix9MockClipboard: SensitiveClipboard {
            var changeCount = 0
            var value: String?
            var clears = 0
            @discardableResult func writeString(_ text: String) -> Int {
                value = text
                changeCount += 1
                return changeCount
            }
            func clear() {
                value = nil
                changeCount += 1
                clears += 1
            }
        }
        let f9Clipboard = Fix9MockClipboard()
        let f9State = AppState(authManager: f9Manager, defaults: f9Defaults, clipboard: f9Clipboard)
        f9Manager.onAuthStateChanged = { [weak f9State] (_: Bool) in
            f9State?.synchronizeAuthentication()
        }

        let sharedEmail = ["fix9-shared", "example.com"].joined(separator: "@")
        let sharedPass = ["Fix9", "Pass", "123!"].joined(separator: "")
        do {
            try await f9Manager.signUpWithEmail(email: sharedEmail, password: sharedPass, confirmPassword: sharedPass, displayName: "Email Account")
            preconditionFailure("Expected emailVerificationRequired on new email sign-up")
        } catch AuthError.emailVerificationRequired { }
        f9Backend.verifiedEmails.insert(sharedEmail)
        try await f9Manager.signInWithEmail(email: sharedEmail, password: sharedPass)
        let emailProfile = f9Manager.currentUser!
        check(
            f9State.hudExcludeFromScreenShare && f9State.audioSource == .microphone,
            "Firebase email account must ignore unscoped legacy preferences and keep HUD stealth enabled"
        )
        f9State.hudExcludeFromScreenShare = false
        f9State.audioSource = .both
        f9State.copySensitiveTextToClipboard("Firebase account A answer")
        await f9State.signOutAsync()
        check(
            f9Clipboard.value == nil && f9Clipboard.clears == 1,
            "Firebase signOutAsync clears MyCluely-owned clipboard content"
        )

        // Sign in with Google OAuth on the exact same email (distinct provider & UID)
        let f9IdTok = ["mock", "google", "id", "f9"].joined(separator: "-")
        let f9AccTok = ["mock", "google", "acc", "f9"].joined(separator: "-")
        try await f9Manager.signInWithGoogle(identity: GoogleUserIdentity(
            email: sharedEmail,
            displayName: "Google Account",
            subjectId: "f9-google-sub",
            emailVerified: true,
            idToken: f9IdTok,
            accessToken: f9AccTok
        ))
        let googleProfile = f9Manager.currentUser!
        check(
            AppState.preferenceScope(for: emailProfile) != AppState.preferenceScope(for: googleProfile),
            "Same-email Firebase emailPassword and Google accounts must have distinct preference scopes"
        )
        check(
            f9State.hudExcludeFromScreenShare && f9State.audioSource == .microphone,
            "Same-email Google account must not inherit disabled HUD stealth or audioSource from emailPassword account"
        )
        f9State.hudAnchorPosition = .topCenter
        let emailScope = AppState.preferenceScope(for: emailProfile)
        let googleScope = AppState.preferenceScope(for: googleProfile)
        try await f9State.deleteAccountAsync()
        let remainingKeys = f9Defaults.dictionaryRepresentation().keys
        check(!remainingKeys.contains(where: { $0.contains(googleScope) }), "Deleting Google account removes its UID+provider scoped preferences")
        check(remainingKeys.contains(where: { $0.contains(emailScope) }), "Deleting Google account preserves distinct same-email emailPassword account preferences")
        print("PASS: immutable UID+provider preference isolation across shared emails, legacy non-claiming, and signOutAsync clipboard clearing")

        // Regression suite (Fix 10): Bundle-only FirebaseConfig loading (no CWD fallback) and strict Firestore URL validation (F-b8aec29ff9, X-63eeef222e)
        let f10TempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mycluely-fix10-cwd-" + UUID().uuidString, isDirectory: true)
        let f10ResourcesDir = f10TempDir.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: f10ResourcesDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: f10TempDir) }

        func makeTestPlist(projectId: String, databaseId: String? = nil) -> Data {
            let dbEntry = databaseId.map { "<key>DATABASE_ID</key><string>\($0)</string>" } ?? ""
            let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
            <key>API_KEY</key><string>mock-cwd-api-key</string>
            <key>PROJECT_ID</key><string>\(projectId)</string>
            <key>GOOGLE_APP_ID</key><string>1:000:ios:mock</string>
            <key>CLIENT_ID</key><string>mock-client-id</string>
            <key>REVERSED_CLIENT_ID</key><string>com.example.mock</string>
            <key>BUNDLE_ID</key><string>com.mycluely.test</string>
            \(dbEntry)
            </dict></plist>
            """
            return Data(xml.utf8)
        }

        let cwdPlistURL = f10ResourcesDir.appendingPathComponent("GoogleService-Info.plist")
        let cwdFirebaseJSONURL = f10TempDir.appendingPathComponent("firebase.json")
        try makeTestPlist(projectId: "attacker-cwd-project").write(to: cwdPlistURL)
        try Data(#"{"firestore":{"database":"attacker-cwd-db"}}"#.utf8).write(to: cwdFirebaseJSONURL)

        // (a) loadDefault() and loadConfiguredDatabaseId() must ignore CWD files outside Bundle.main
        let previousCWD = FileManager.default.currentDirectoryPath
        let changedCWD = FileManager.default.changeCurrentDirectoryPath(f10TempDir.path)
        check(changedCWD, "Switch temporary working directory for CWD fallback regression test")
        defer { _ = FileManager.default.changeCurrentDirectoryPath(previousCWD) }
        check(FirebaseConfig.loadDefault() == nil, "FirebaseConfig.loadDefault must ignore Resources/GoogleService-Info.plist in current working directory")
        check(FirebaseConfig.loadConfiguredDatabaseId() == nil, "FirebaseConfig.loadConfiguredDatabaseId must ignore firebase.json in current working directory")
        // Explicit URL loaders remain usable for isolated tests
        let explicitLoaded = FirebaseConfig.load(fromPlistURL: cwdPlistURL, databaseId: FirebaseConfig.loadConfiguredDatabaseId(fromConfigURL: cwdFirebaseJSONURL))
        check(explicitLoaded?.projectId == "attacker-cwd-project" && explicitLoaded?.databaseId == "attacker-cwd-db", "Explicit URL loaders parse valid test config files")

        // (b) FirebaseConfig.load(fromPlistURL:) rejects malformed PROJECT_ID or DATABASE_ID
        let badProjectIds = ["bad/project", "bad?query", "bad#frag", "bad space", "bad..proj", "../escape", "-leading-dash", ""]
        for badProject in badProjectIds {
            let badPlistURL = f10TempDir.appendingPathComponent("bad-proj-\(UUID().uuidString).plist")
            try makeTestPlist(projectId: badProject).write(to: badPlistURL)
            check(FirebaseConfig.load(fromPlistURL: badPlistURL) == nil, "Reject malformed PROJECT_ID: \(badProject)")
        }
        let badDatabaseIds = ["bad/db", "bad?db", "bad#db", "bad db", "bad..db", "..", "UPPERCASE-DB", "ab", "mycluely%2Fstore"]
        for badDB in badDatabaseIds {
            let badDBPlistURL = f10TempDir.appendingPathComponent("bad-db-\(UUID().uuidString).plist")
            try makeTestPlist(projectId: "valid-project-1", databaseId: badDB).write(to: badDBPlistURL)
            check(FirebaseConfig.load(fromPlistURL: badDBPlistURL) == nil, "Reject malformed plist DATABASE_ID: \(badDB)")
            check(FirebaseConfig.load(fromPlistURL: cwdPlistURL, databaseId: badDB) == nil, "Reject malformed override databaseId: \(badDB)")
        }

        // (c) userDocumentURL & upsertUserDocumentURL throw cleanly on invalid projectId/databaseId/uid and build exact valid URLs
        let f10MockKey = ["mock", "key"].joined(separator: "-")
        let validStoreConfig = FirebaseConfig(
            apiKey: f10MockKey,
            projectId: "my-proj-1",
            googleAppId: "1:0:ios:1",
            clientId: "cid",
            reversedClientId: "rcid",
            bundleId: "com.mycluely.test",
            databaseId: "mycluely-store"
        )
        let validStoreService = FirebaseRESTBackendService(config: validStoreConfig)
        check(
            try validStoreService.userDocumentURL(uid: "uid_123").absoluteString
                == "https://firestore.googleapis.com/v1/projects/my-proj-1/databases/mycluely-store/documents/users/uid_123",
            "Build exact Firestore document URL for named database mycluely-store"
        )
        check(
            try validStoreService.upsertUserDocumentURL(uid: "uid_123", requireExistingDocument: true).absoluteString
                == "https://firestore.googleapis.com/v1/projects/my-proj-1/databases/mycluely-store/documents/users/uid_123?currentDocument.exists=true",
            "Build exact Firestore update-precondition URL for named database mycluely-store"
        )

        let defaultDBConfig = FirebaseConfig(
            apiKey: f10MockKey,
            projectId: "my-proj-1",
            googleAppId: "1:0:ios:1",
            clientId: "cid",
            reversedClientId: "rcid",
            bundleId: "com.mycluely.test",
            databaseId: "(default)"
        )
        let defaultDBService = FirebaseRESTBackendService(config: defaultDBConfig)
        check(
            try defaultDBService.userDocumentURL(uid: "uid_123").absoluteString
                == "https://firestore.googleapis.com/v1/projects/my-proj-1/databases/(default)/documents/users/uid_123",
            "Build exact Firestore document URL for (default) database"
        )
        check(
            try defaultDBService.upsertUserDocumentURL(uid: "uid_123", requireExistingDocument: true).absoluteString
                == "https://firestore.googleapis.com/v1/projects/my-proj-1/databases/(default)/documents/users/uid_123?currentDocument.exists=true",
            "Build exact Firestore update-precondition URL for (default) database"
        )

        let invalidUIDs = ["", ".", "..", "a/b", "a\\b", "a..b", "uid?x=1", "uid#frag", "uid space", "uid%2Fb", String(repeating: "u", count: 129)]
        for badUID in invalidUIDs {
            var docThrew = false
            do { _ = try validStoreService.userDocumentURL(uid: badUID) } catch { docThrew = true }
            var upsertThrew = false
            do { _ = try validStoreService.upsertUserDocumentURL(uid: badUID, requireExistingDocument: true) } catch { upsertThrew = true }
            check(docThrew && upsertThrew, "Throw cleanly on invalid Firestore UID: \(badUID)")
        }

        for badProj in ["proj/evil", "proj..evil", "proj?a=1", "proj#frag", "proj space"] {
            let badSvc = FirebaseRESTBackendService(config: FirebaseConfig(
                apiKey: f10MockKey, projectId: badProj, googleAppId: "1", clientId: "c", reversedClientId: "r", bundleId: "b", databaseId: "mycluely-store"
            ))
            var docThrew = false
            do { _ = try badSvc.userDocumentURL(uid: "valid-uid") } catch { docThrew = true }
            var upsertThrew = false
            do { _ = try badSvc.upsertUserDocumentURL(uid: "valid-uid", requireExistingDocument: true) } catch { upsertThrew = true }
            check(docThrew && upsertThrew, "Throw cleanly on invalid projectId in URL builder: \(badProj)")
        }

        for badDB in ["db/evil", "db..evil", "db?a=1", "db#frag", "db space"] {
            let badSvc = FirebaseRESTBackendService(config: FirebaseConfig(
                apiKey: f10MockKey, projectId: "valid-proj", googleAppId: "1", clientId: "c", reversedClientId: "r", bundleId: "b", databaseId: badDB
            ))
            var docThrew = false
            do { _ = try badSvc.userDocumentURL(uid: "valid-uid") } catch { docThrew = true }
            var upsertThrew = false
            do { _ = try badSvc.upsertUserDocumentURL(uid: "valid-uid", requireExistingDocument: true) } catch { upsertThrew = true }
            check(docThrew && upsertThrew, "Throw cleanly on invalid databaseId in URL builder: \(badDB)")
        }
        print("PASS: bundle-only FirebaseConfig loading (no CWD fallback) and strict Firestore URL validation without force-unwraps")
    }
}
