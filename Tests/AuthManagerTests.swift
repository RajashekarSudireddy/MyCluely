import Foundation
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
    var sessionsByUid: [String: FirebaseAuthSession] = [:]
    var documentsByUid: [String: FirebaseUserDocument] = [:]
    var refreshCount = 0
    var failNextSignInError: AuthError?
    var failNextUpsertError: AuthError?
    var deletedUids: [String] = []

    private func syncLocked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    func signUp(email: String, password: String, displayName: String) async throws -> FirebaseAuthSession {
        try syncLocked {
            let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if passwordsByEmail[normalized] != nil {
                throw AuthError.userAlreadyExists
            }
            let uid = "uid-" + normalized.replacingOccurrences(of: "@", with: "-")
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
                expiresAt: Date().addingTimeInterval(3600)
            )
            sessionsByUid[uid] = session
            return session
        }
    }

    func signIn(email: String, password: String) async throws -> FirebaseAuthSession {
        try syncLocked {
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
            let uid = "uid-" + normalized.replacingOccurrences(of: "@", with: "-")
            let existing = sessionsByUid[uid]
            let issuedIdToken = ["id", "token", uid, "2"].joined(separator: "-")
            let issuedRefreshToken = ["refresh", "token", uid].joined(separator: "-")
            let session = FirebaseAuthSession(
                uid: uid,
                email: normalized,
                displayName: existing?.displayName ?? "Firebase User",
                authProvider: .emailPassword,
                idToken: issuedIdToken,
                refreshToken: issuedRefreshToken,
                expiresAt: Date().addingTimeInterval(3600)
            )
            sessionsByUid[uid] = session
            return session
        }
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
            let normalized = fallbackIdentity.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let uid = "google-uid-" + fallbackIdentity.subjectId
            let issuedIdToken = ["id", "token", uid, "1"].joined(separator: "-")
            let issuedRefreshToken = ["refresh", "token", uid].joined(separator: "-")
            let session = FirebaseAuthSession(
                uid: uid,
                email: normalized,
                displayName: fallbackIdentity.displayName,
                avatarUrl: fallbackIdentity.avatarUrl,
                authProvider: .google,
                idToken: issuedIdToken,
                refreshToken: issuedRefreshToken,
                expiresAt: Date().addingTimeInterval(3600)
            )
            sessionsByUid[uid] = session
            return session
        }
    }

    func refreshSession(refreshToken: String) async throws -> FirebaseAuthSession {
        try syncLocked {
            refreshCount += 1
            guard let existing = sessionsByUid.values.first(where: { $0.refreshToken == refreshToken }) else {
                throw AuthError.backendError("Your session expired. Please sign in again.")
            }
            var updated = existing
            updated.idToken = "refreshed-token-\(refreshCount)"
            updated.expiresAt = Date().addingTimeInterval(3600)
            sessionsByUid[existing.uid] = updated
            return updated
        }
    }

    func deleteAuthAccount(idToken: String) async throws {
        syncLocked {
            if let session = sessionsByUid.values.first(where: { $0.idToken == idToken }) {
                sessionsByUid.removeValue(forKey: session.uid)
                passwordsByEmail.removeValue(forKey: session.email)
                deletedUids.append(session.uid)
            }
        }
    }

    func fetchUserDocument(uid: String, idToken: String) async throws -> FirebaseUserDocument? {
        syncLocked { documentsByUid[uid] }
    }

    func upsertUserDocument(_ document: FirebaseUserDocument, idToken: String) async throws {
        try syncLocked {
            if let err = failNextUpsertError {
                failNextUpsertError = nil
                throw err
            }
            documentsByUid[document.uid] = document
        }
    }

    func deleteUserDocument(uid: String, idToken: String) async throws {
        syncLocked { _ = documentsByUid.removeValue(forKey: uid) }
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

        // Pre-PKCE legacy Google account (googleSubjectId == nil) verified re-binding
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
        try manager.authenticateWithGoogle(identity: GoogleUserIdentity(
            email: legacyGoogleEmail,
            displayName: "Verified Google User",
            subjectId: "verified-google-sub",
            emailVerified: true
        ))
        check(manager.isAuthenticated && manager.currentUser?.geminiApiKey == "fixture-legacy-google-gemini", "Verified Google OAuth restores legacy account keys")
        check(try storage.getAccount(byEmail: legacyGoogleEmail)?.googleSubjectId == "verified-google-sub", "Verified Google OAuth binds subject ID on legacy Google account")
        do {
            try manager.authenticateWithGoogle(identity: GoogleUserIdentity(
                email: legacyGoogleEmail,
                displayName: "Different Subject",
                subjectId: "different-google-sub",
                emailVerified: true
            ))
            preconditionFailure("Bound Google subject must reject mismatched subject IDs")
        } catch AuthError.googleAuthFailed { }
        print("PASS: legacy Google subject binding on verified OAuth and mismatch rejection")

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
        try await fbManagerA.signUpWithEmail(email: fbEmail, password: password, confirmPassword: password, displayName: "Cloud User")
        check(fbManagerA.isAuthenticated && fbManagerA.firebaseSession != nil, "Firebase email sign-up establishes session")
        let uidA = fbManagerA.firebaseSession!.uid
        check(fbBackend.documentsByUid[uidA] != nil, "Firebase sign-up creates Firestore user document")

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

        // Google Sign-In via Firebase IdP must succeed even when a local email/password or stale Google subject account exists for the email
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
        try await fbManagerB2.signInWithGoogle(identity: GoogleUserIdentity(
            email: conflictingEmail,
            displayName: "Conflict Resolved Google",
            subjectId: "fb-google-sub-conflict",
            emailVerified: true,
            idToken: conflictIdTok1,
            accessToken: conflictAccTok1
        ))
        check(fbManagerB2.isAuthenticated && fbManagerB2.currentUser?.authProvider == .google, "Firebase Google sign-in upgrades conflicting local email/password account")
        check(fbManagerB2.currentUser?.geminiApiKey == nil, "Upgrading conflicting local account does not leak old local keys")
        check(try fbStorageB.getAccount(byEmail: conflictingEmail)?.authProvider == .google && fbStorageB.getAccount(byEmail: conflictingEmail)?.googleSubjectId == "fb-google-sub-conflict", "Upgraded local storage entry reflects verified Google account")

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
        check(fbManagerB2.isAuthenticated && fbManagerB2.currentUser?.geminiApiKey == nil, "Firebase Google sign-in replaces mismatched stale local Google subject without leaking stale keys")
        check(try fbStorageB.getAccount(byEmail: conflictingEmail)?.googleSubjectId == "fb-google-sub-conflict-2", "Updated local storage entry holds new verified Google subject")

        // Google Sign-In via Firebase IdP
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
        try await isoManager.signUpWithEmail(email: isoEmailA, password: password, confirmPassword: password, displayName: "Iso Alpha")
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
        try await isoManager.signUpWithEmail(email: isoEmailB, password: password, confirmPassword: password, displayName: "Iso Beta")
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

        // Error propagation check
        fbBackend.failNextSignInError = .backendError("Too many sign-in attempts. Please wait a moment and try again.")
        do {
            try await fbManagerB2.signInWithEmail(email: fbEmail, password: password)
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
        try await fbPurgeManager.signUpWithEmail(email: fbPurgeEmail, password: password, confirmPassword: password, displayName: "Purge Firebase")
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
    }
}
