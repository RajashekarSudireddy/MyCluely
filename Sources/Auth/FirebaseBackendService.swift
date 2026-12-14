import Foundation
import CryptoKit

// MARK: - Firebase Configuration

public struct FirebaseConfig: Sendable, Equatable {
    public let apiKey: String
    public let projectId: String
    public let googleAppId: String
    public let clientId: String
    public let reversedClientId: String
    public let bundleId: String
    public let databaseId: String

    public init(
        apiKey: String,
        projectId: String,
        googleAppId: String,
        clientId: String,
        reversedClientId: String,
        bundleId: String,
        databaseId: String = "(default)"
    ) {
        self.apiKey = apiKey
        self.projectId = projectId
        self.googleAppId = googleAppId
        self.clientId = clientId
        self.reversedClientId = reversedClientId
        self.bundleId = bundleId
        self.databaseId = databaseId
    }

    public static func isValidProjectId(_ value: String) -> Bool {
        let scalars = Array(value.unicodeScalars)
        guard !scalars.isEmpty, scalars.count <= 63 else { return false }
        func isASCIIAlphaNum(_ s: UnicodeScalar) -> Bool {
            (s.value >= 0x30 && s.value <= 0x39)
                || (s.value >= 0x41 && s.value <= 0x5A)
                || (s.value >= 0x61 && s.value <= 0x7A)
        }
        guard isASCIIAlphaNum(scalars[0]) else { return false }
        return scalars.dropFirst().allSatisfy { isASCIIAlphaNum($0) || $0.value == 0x2D }
    }

    public static func isValidDatabaseId(_ value: String) -> Bool {
        if value == "(default)" { return true }
        let scalars = Array(value.unicodeScalars)
        guard scalars.count >= 3, scalars.count <= 63 else { return false }
        func isLowerASCII(_ s: UnicodeScalar) -> Bool {
            s.value >= 0x61 && s.value <= 0x7A
        }
        func isDigitASCII(_ s: UnicodeScalar) -> Bool {
            s.value >= 0x30 && s.value <= 0x39
        }
        guard isLowerASCII(scalars[0]) else { return false }
        return scalars.dropFirst().allSatisfy { isLowerASCII($0) || isDigitASCII($0) || $0.value == 0x2D }
    }

    public static func isValidFirestoreUID(_ value: String) -> Bool {
        let scalars = Array(value.unicodeScalars)
        guard !scalars.isEmpty, scalars.count <= 128 else { return false }
        guard value != ".", value != "..", !value.contains("..") else { return false }
        return scalars.allSatisfy { s in
            guard s.value >= 0x21 && s.value <= 0x7E else { return false }
            switch s.value {
            case 0x2F, // '/'
                 0x5C, // '\'
                 0x3F, // '?'
                 0x23, // '#'
                 0x25: // '%'
                return false
            default:
                return true
            }
        }
    }

    public static func load(from plistData: Data, databaseId: String? = nil) throws -> FirebaseConfig {
        let raw = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)
        guard let dict = raw as? [String: Any] else {
            throw AuthError.backendError("Invalid Firebase configuration plist format.")
        }
        let apiKey = (dict["API_KEY"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let projectId = (dict["PROJECT_ID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let googleAppId = (dict["GOOGLE_APP_ID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let clientId = (dict["CLIENT_ID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let reversedClientId = (dict["REVERSED_CLIENT_ID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let bundleId = (dict["BUNDLE_ID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let plistDatabaseId = (dict["DATABASE_ID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedDatabaseId = [databaseId, plistDatabaseId]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "(default)"

        guard !apiKey.isEmpty, !projectId.isEmpty else {
            throw AuthError.backendError("Firebase configuration is missing API_KEY or PROJECT_ID.")
        }
        guard isValidProjectId(projectId) else {
            throw AuthError.backendError("Invalid Firebase PROJECT_ID in configuration.")
        }
        guard isValidDatabaseId(resolvedDatabaseId) else {
            throw AuthError.backendError("Invalid Firestore database identifier in configuration.")
        }

        return FirebaseConfig(
            apiKey: apiKey,
            projectId: projectId,
            googleAppId: googleAppId,
            clientId: clientId,
            reversedClientId: reversedClientId,
            bundleId: bundleId,
            databaseId: resolvedDatabaseId
        )
    }

    public static func load(fromPlistURL plistURL: URL, databaseId: String? = nil) -> FirebaseConfig? {
        guard FileManager.default.isReadableFile(atPath: plistURL.path),
              let plistData = try? Data(contentsOf: plistURL),
              let config = try? load(from: plistData, databaseId: databaseId),
              isValidProjectId(config.projectId),
              isValidDatabaseId(config.databaseId) else {
            return nil
        }
        return config
    }

    public static func loadDefault(bundle: Bundle = .main) -> FirebaseConfig? {
        let plistCandidates: [URL?] = [
            bundle.url(forResource: "GoogleService-Info", withExtension: "plist"),
            bundle.bundleURL.appendingPathComponent("Contents/Resources/GoogleService-Info.plist")
        ]

        guard let plistURL = plistCandidates.compactMap({ $0 }).first(where: { FileManager.default.isReadableFile(atPath: $0.path) }) else {
            return nil
        }

        let configuredDatabaseId = loadConfiguredDatabaseId(bundle: bundle)
        return load(fromPlistURL: plistURL, databaseId: configuredDatabaseId)
    }

    public static func loadConfiguredDatabaseId(bundle: Bundle = .main) -> String? {
        let configCandidates: [URL?] = [
            bundle.url(forResource: "firebase", withExtension: "json"),
            bundle.bundleURL.appendingPathComponent("Contents/Resources/firebase.json")
        ]
        for url in configCandidates.compactMap({ $0 }) {
            if let db = loadConfiguredDatabaseId(fromConfigURL: url) {
                return db
            }
        }
        return nil
    }

    public static func loadConfiguredDatabaseId(fromConfigURL configURL: URL) -> String? {
        guard FileManager.default.isReadableFile(atPath: configURL.path),
              let data = try? Data(contentsOf: configURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let firestore = json["firestore"] as? [String: Any],
              let db = firestore["database"] as? String else {
            return nil
        }
        let trimmed = db.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidDatabaseId(trimmed) else { return nil }
        return trimmed
    }
}

// MARK: - Firebase Session, Synced Settings & Encrypted Credentials

public struct FirebaseAuthSession: Codable, Equatable, Sendable {
    public let uid: String
    public let email: String
    public let displayName: String
    public let avatarUrl: String?
    public let authProvider: AuthProvider
    public var idToken: String
    public var refreshToken: String
    public var expiresAt: Date
    public var emailVerified: Bool

    private enum CodingKeys: String, CodingKey {
        case uid
        case email
        case displayName
        case avatarUrl
        case authProvider
        case idToken
        case refreshToken
        case expiresAt
        case emailVerified
    }

    public init(
        uid: String,
        email: String,
        displayName: String,
        avatarUrl: String? = nil,
        authProvider: AuthProvider,
        idToken: String,
        refreshToken: String,
        expiresAt: Date,
        emailVerified: Bool = false
    ) {
        self.uid = uid
        self.email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.authProvider = authProvider
        self.idToken = idToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.emailVerified = emailVerified
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.uid = try container.decode(String.self, forKey: .uid)
        self.email = try container.decode(String.self, forKey: .email)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        self.displayName = try container.decode(String.self, forKey: .displayName)
        self.avatarUrl = try container.decodeIfPresent(String.self, forKey: .avatarUrl)
        self.authProvider = try container.decode(AuthProvider.self, forKey: .authProvider)
        self.idToken = try container.decode(String.self, forKey: .idToken)
        self.refreshToken = try container.decode(String.self, forKey: .refreshToken)
        self.expiresAt = try container.decode(Date.self, forKey: .expiresAt)
        self.emailVerified = try container.decodeIfPresent(Bool.self, forKey: .emailVerified) ?? false
    }

    public var isExpired: Bool {
        Date().addingTimeInterval(60) >= expiresAt
    }
}

public struct SyncedUserSettings: Codable, Equatable, Sendable {
    public var audioSource: String
    public var aiProvider: String
    public var answeringMode: String
    public var geminiLiveModel: String
    public var modelName: String
    public var openAIModelName: String
    public var openRouterModelName: String
    public var autoAnswer: Bool
    public var speakAnswersAloud: Bool
    public var updatedAt: Date

    public static var defaults: SyncedUserSettings {
        SyncedUserSettings(
            audioSource: AudioSourceType.microphone.rawValue,
            aiProvider: AIProvider.gemini.rawValue,
            answeringMode: AnsweringMode.liveStreaming.rawValue,
            geminiLiveModel: "gemini-4-live",
            modelName: "gemini-3.8-flash",
            openAIModelName: "gpt-live-1.1",
            openRouterModelName: "openrouter/auto",
            autoAnswer: true,
            speakAnswersAloud: false
        )
    }

    public init(
        audioSource: String,
        aiProvider: String,
        answeringMode: String,
        geminiLiveModel: String,
        modelName: String,
        openAIModelName: String,
        openRouterModelName: String = "openrouter/auto",
        autoAnswer: Bool,
        speakAnswersAloud: Bool,
        updatedAt: Date = Date()
    ) {
        self.audioSource = audioSource
        self.aiProvider = aiProvider
        self.answeringMode = answeringMode
        self.geminiLiveModel = geminiLiveModel
        self.modelName = modelName
        self.openAIModelName = openAIModelName
        self.openRouterModelName = openRouterModelName
        self.autoAnswer = autoAnswer
        self.speakAnswersAloud = speakAnswersAloud
        self.updatedAt = updatedAt
    }
}

public struct EncryptedCloudCredentials: Codable, Equatable, Sendable {
    public static let legacyV1Algorithm = "aes-gcm-hkdf-sha256-v1"
    public static let currentAlgorithm = "aes-gcm-hkdf-sha256-v2"

    private static let geminiFieldName = "gemini"
    private static let openaiFieldName = "openai"
    private static let openrouterFieldName = "openrouter"

    public var geminiCiphertext: String
    public var openaiCiphertext: String
    public var openrouterCiphertext: String
    public var algorithm: String
    public var updatedAt: Date

    public init(
        geminiCiphertext: String,
        openaiCiphertext: String,
        openrouterCiphertext: String = "",
        algorithm: String = EncryptedCloudCredentials.currentAlgorithm,
        updatedAt: Date = Date()
    ) {
        self.geminiCiphertext = geminiCiphertext
        self.openaiCiphertext = openaiCiphertext
        self.openrouterCiphertext = openrouterCiphertext
        self.algorithm = algorithm
        self.updatedAt = updatedAt
    }

    public static func encrypt(
        geminiApiKey: String?,
        openaiApiKey: String?,
        openRouterApiKey: String? = nil,
        uid: String,
        projectId: String,
        updatedAt: Date = Date()
    ) throws -> EncryptedCloudCredentials {
        let trimmedGemini = geminiApiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedOpenAI = openaiApiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedOpenRouter = openRouterApiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let geminiCiphertext = try encryptStringV2(trimmedGemini, uid: uid, projectId: projectId, fieldName: geminiFieldName)
        let openaiCiphertext = try encryptStringV2(trimmedOpenAI, uid: uid, projectId: projectId, fieldName: openaiFieldName)
        let openrouterCiphertext = try encryptStringV2(trimmedOpenRouter, uid: uid, projectId: projectId, fieldName: openrouterFieldName)
        return EncryptedCloudCredentials(
            geminiCiphertext: geminiCiphertext,
            openaiCiphertext: openaiCiphertext,
            openrouterCiphertext: openrouterCiphertext,
            algorithm: currentAlgorithm,
            updatedAt: updatedAt
        )
    }

    public func decrypt(uid: String, projectId: String) throws -> (geminiApiKey: String?, openaiApiKey: String?, openRouterApiKey: String?) {
        let gemini: String
        let openAI: String
        let openRouter: String
        switch algorithm {
        case Self.currentAlgorithm:
            gemini = try Self.decryptStringV2(geminiCiphertext, uid: uid, projectId: projectId, fieldName: Self.geminiFieldName)
            openAI = try Self.decryptStringV2(openaiCiphertext, uid: uid, projectId: projectId, fieldName: Self.openaiFieldName)
            openRouter = try Self.decryptStringV2(openrouterCiphertext, uid: uid, projectId: projectId, fieldName: Self.openrouterFieldName)
        case Self.legacyV1Algorithm:
            gemini = try Self.decryptStringV1(geminiCiphertext, uid: uid, projectId: projectId)
            openAI = try Self.decryptStringV1(openaiCiphertext, uid: uid, projectId: projectId)
            openRouter = try Self.decryptStringV1(openrouterCiphertext, uid: uid, projectId: projectId)
        default:
            throw AuthError.backendError("Unsupported cloud credential encryption algorithm.")
        }
        return (
            geminiApiKey: gemini.isEmpty ? nil : gemini,
            openaiApiKey: openAI.isEmpty ? nil : openAI,
            openRouterApiKey: openRouter.isEmpty ? nil : openRouter
        )
    }

    private static func deriveKeyV1(uid: String, projectId: String) -> SymmetricKey {
        let ikm = SymmetricKey(data: Data("\(projectId):\(uid)".utf8))
        let salt = Data("com.mycluely.cloud-credentials.v1".utf8)
        let info = Data("aes-gcm-256".utf8)
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: info, outputByteCount: 32)
    }

    private static func deriveKeyV2(uid: String, projectId: String, fieldName: String) -> SymmetricKey {
        let ikm = SymmetricKey(data: Data("\(projectId):\(uid)".utf8))
        let salt = Data("com.mycluely.cloud-credentials.v2".utf8)
        let info = Data(("aes-gcm-256:" + fieldName).utf8)
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: info, outputByteCount: 32)
    }

    private static func associatedDataV2(uid: String, projectId: String, fieldName: String) -> Data {
        Data("\(projectId)|\(uid)|\(fieldName)|\(currentAlgorithm)".utf8)
    }

    private static func encryptStringV2(
        _ plaintext: String,
        uid: String,
        projectId: String,
        fieldName: String
    ) throws -> String {
        guard !plaintext.isEmpty else { return "" }
        let key = deriveKeyV2(uid: uid, projectId: projectId, fieldName: fieldName)
        let aad = associatedDataV2(uid: uid, projectId: projectId, fieldName: fieldName)
        let sealed = try AES.GCM.seal(Data(plaintext.utf8), using: key, authenticating: aad)
        guard let combined = sealed.combined else {
            throw AuthError.backendError("Could not encode encrypted cloud credentials.")
        }
        return combined.base64EncodedString()
    }

    private static func decryptStringV2(
        _ ciphertext: String,
        uid: String,
        projectId: String,
        fieldName: String
    ) throws -> String {
        let trimmed = ciphertext.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        guard let data = Data(base64Encoded: trimmed) else {
            throw AuthError.backendError("Stored cloud credentials are malformed.")
        }
        let key = deriveKeyV2(uid: uid, projectId: projectId, fieldName: fieldName)
        let aad = associatedDataV2(uid: uid, projectId: projectId, fieldName: fieldName)
        let sealedBox = try AES.GCM.SealedBox(combined: data)
        let decrypted = try AES.GCM.open(sealedBox, using: key, authenticating: aad)
        guard let string = String(data: decrypted, encoding: .utf8) else {
            throw AuthError.backendError("Decrypted cloud credentials are invalid UTF-8.")
        }
        return string
    }

    private static func decryptStringV1(_ ciphertext: String, uid: String, projectId: String) throws -> String {
        let trimmed = ciphertext.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        guard let data = Data(base64Encoded: trimmed) else {
            throw AuthError.backendError("Stored cloud credentials are malformed.")
        }
        let key = deriveKeyV1(uid: uid, projectId: projectId)
        let sealedBox = try AES.GCM.SealedBox(combined: data)
        let decrypted = try AES.GCM.open(sealedBox, using: key)
        guard let string = String(data: decrypted, encoding: .utf8) else {
            throw AuthError.backendError("Decrypted cloud credentials are invalid UTF-8.")
        }
        return string
    }
}

public struct FirebaseUserDocument: Codable, Equatable, Sendable {
    public let uid: String
    public var email: String
    public var displayName: String
    public var avatarUrl: String?
    public let authProvider: AuthProvider
    public var settings: SyncedUserSettings?
    public var encryptedCredentials: EncryptedCloudCredentials?
    public let createdAt: Date
    public var updatedAt: Date
    public var lastLoginAt: Date

    public init(
        uid: String,
        email: String,
        displayName: String,
        avatarUrl: String? = nil,
        authProvider: AuthProvider,
        settings: SyncedUserSettings? = nil,
        encryptedCredentials: EncryptedCloudCredentials? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        lastLoginAt: Date = Date()
    ) {
        self.uid = uid
        self.email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.authProvider = authProvider
        self.settings = settings
        self.encryptedCredentials = encryptedCredentials
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastLoginAt = lastLoginAt
    }
}

// MARK: - Firebase Backend Protocol

public protocol FirebaseBackendClient: Sendable {
    var projectId: String { get }
    func signUp(email: String, password: String, displayName: String) async throws -> FirebaseAuthSession
    func signIn(email: String, password: String) async throws -> FirebaseAuthSession
    func signInWithGoogle(
        idToken: String?,
        accessToken: String?,
        fallbackIdentity: GoogleUserIdentity
    ) async throws -> FirebaseAuthSession
    func sendEmailVerification(idToken: String) async throws
    func refreshSession(refreshToken: String) async throws -> FirebaseAuthSession
    func deleteAuthAccount(idToken: String) async throws
    func fetchUserDocument(uid: String, idToken: String) async throws -> FirebaseUserDocument?
    func upsertUserDocument(_ document: FirebaseUserDocument, idToken: String, requireExistingDocument: Bool) async throws
    func deleteUserDocument(uid: String, idToken: String) async throws
}

public extension FirebaseBackendClient {
    func upsertUserDocument(_ document: FirebaseUserDocument, idToken: String) async throws {
        try await upsertUserDocument(document, idToken: idToken, requireExistingDocument: false)
    }
}

// MARK: - Firebase REST Backend Implementation

public final class FirebaseRESTBackendService: FirebaseBackendClient, @unchecked Sendable {
    public let config: FirebaseConfig
    public var projectId: String { config.projectId }
    private let urlSession: URLSession

    public init(config: FirebaseConfig) {
        self.config = config
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.timeoutIntervalForRequest = 15.0
        sessionConfig.timeoutIntervalForResource = 30.0
        self.urlSession = URLSession(configuration: sessionConfig)
    }

    deinit {
        urlSession.invalidateAndCancel()
    }

    public static func fromDefaultConfig() -> FirebaseRESTBackendService? {
        guard let config = FirebaseConfig.loadDefault() else { return nil }
        return FirebaseRESTBackendService(config: config)
    }

    // MARK: - Firebase Auth REST

    public func signUp(email: String, password: String, displayName: String) async throws -> FirebaseAuthSession {
        struct SignUpRequest: Encodable {
            let email: String
            let password: String
            let returnSecureToken: Bool
        }
        struct SignUpResponse: Decodable {
            let localId: String
            let email: String?
            let idToken: String
            let refreshToken: String
            let expiresIn: String?
        }

        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let fallbackName = normalizedEmail.components(separatedBy: "@").first ?? "User"
        let effectiveName = boundedDisplayName(displayName.isEmpty ? fallbackName : displayName)

        let url = try Self.makeEndpointURL("https://identitytoolkit.googleapis.com/v1/accounts:signUp")
        let response: SignUpResponse = try await postIdentityToolkit(
            url: url,
            body: SignUpRequest(email: normalizedEmail, password: password, returnSecureToken: true),
            defaultProvider: .emailPassword
        )

        var activeIdToken = response.idToken
        var activeRefreshToken = response.refreshToken
        var activeExpiresIn = response.expiresIn

        if !effectiveName.isEmpty {
            struct UpdateProfileRequest: Encodable {
                let idToken: String
                let displayName: String
                let returnSecureToken: Bool
            }
            struct UpdateProfileResponse: Decodable {
                let idToken: String?
                let refreshToken: String?
                let expiresIn: String?
            }
            let updateURL = try Self.makeEndpointURL("https://identitytoolkit.googleapis.com/v1/accounts:update")
            if let updated: UpdateProfileResponse = try? await postIdentityToolkit(
                url: updateURL,
                body: UpdateProfileRequest(idToken: activeIdToken, displayName: effectiveName, returnSecureToken: true),
                defaultProvider: .emailPassword
            ) {
                activeIdToken = updated.idToken ?? activeIdToken
                activeRefreshToken = updated.refreshToken ?? activeRefreshToken
                activeExpiresIn = updated.expiresIn ?? activeExpiresIn
            }
        }

        try await sendEmailVerification(idToken: activeIdToken)

        let ttl = TimeInterval(activeExpiresIn ?? "") ?? 3600
        return FirebaseAuthSession(
            uid: response.localId,
            email: response.email ?? normalizedEmail,
            displayName: effectiveName,
            avatarUrl: nil,
            authProvider: .emailPassword,
            idToken: activeIdToken,
            refreshToken: activeRefreshToken,
            expiresAt: Date().addingTimeInterval(ttl),
            emailVerified: false
        )
    }

    public func sendEmailVerification(idToken: String) async throws {
        struct SendOobCodeRequest: Encodable {
            let requestType: String
            let idToken: String
        }
        let url = try Self.makeEndpointURL("https://identitytoolkit.googleapis.com/v1/accounts:sendOobCode")
        let _: EmptyPayload = try await postIdentityToolkit(
            url: url,
            body: SendOobCodeRequest(requestType: "VERIFY_EMAIL", idToken: idToken),
            defaultProvider: .emailPassword
        )
    }

    public func signIn(email: String, password: String) async throws -> FirebaseAuthSession {
        struct SignInRequest: Encodable {
            let email: String
            let password: String
            let returnSecureToken: Bool
        }
        struct SignInResponse: Decodable {
            let localId: String
            let email: String?
            let displayName: String?
            let idToken: String
            let refreshToken: String
            let expiresIn: String?
        }

        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let url = try Self.makeEndpointURL("https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword")
        let response: SignInResponse = try await postIdentityToolkit(
            url: url,
            body: SignInRequest(email: normalizedEmail, password: password, returnSecureToken: true),
            defaultProvider: .emailPassword
        )

        let lookup = try await lookupAccount(idToken: response.idToken)
        guard lookup?.emailVerified == true else {
            try? await sendEmailVerification(idToken: response.idToken)
            throw AuthError.emailNotVerified
        }

        let resolvedEmail = (lookup?.email ?? response.email ?? normalizedEmail)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let fallbackName = resolvedEmail.components(separatedBy: "@").first ?? "User"
        var resolvedName = response.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if resolvedName.isEmpty {
            resolvedName = lookup?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        let resolvedAvatar = lookup?.photoUrl

        let ttl = TimeInterval(response.expiresIn ?? "") ?? 3600
        return FirebaseAuthSession(
            uid: response.localId,
            email: resolvedEmail,
            displayName: boundedDisplayName(resolvedName.isEmpty ? fallbackName : resolvedName),
            avatarUrl: sanitizedHttpURL(resolvedAvatar),
            authProvider: .emailPassword,
            idToken: response.idToken,
            refreshToken: response.refreshToken,
            expiresAt: Date().addingTimeInterval(ttl),
            emailVerified: true
        )
    }

    public func signInWithGoogle(
        idToken: String?,
        accessToken: String?,
        fallbackIdentity: GoogleUserIdentity
    ) async throws -> FirebaseAuthSession {
        struct SignInWithIdpRequest: Encodable {
            let postBody: String
            let requestUri: String
            let returnIdpCredential: Bool
            let returnSecureToken: Bool
        }
        struct SignInWithIdpResponse: Decodable {
            let localId: String
            let email: String?
            let displayName: String?
            let photoUrl: String?
            let idToken: String
            let refreshToken: String
            let expiresIn: String?
            let emailVerified: Bool?
        }

        let allowedChars = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let postBody: String
        if let idToken, !idToken.isEmpty {
            let encoded = idToken.addingPercentEncoding(withAllowedCharacters: allowedChars) ?? idToken
            postBody = "id_token=\(encoded)&providerId=google.com"
        } else if let accessToken, !accessToken.isEmpty {
            let encoded = accessToken.addingPercentEncoding(withAllowedCharacters: allowedChars) ?? accessToken
            postBody = "access_token=\(encoded)&providerId=google.com"
        } else {
            throw AuthError.googleAuthFailed("Missing Google OAuth credential token.")
        }

        let url = try Self.makeEndpointURL("https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp")
        let response: SignInWithIdpResponse = try await postIdentityToolkit(
            url: url,
            body: SignInWithIdpRequest(
                postBody: postBody,
                requestUri: ["http", "://", "localhost"].joined(),
                returnIdpCredential: true,
                returnSecureToken: true
            ),
            defaultProvider: .google
        )

        guard response.emailVerified == true else {
            throw AuthError.googleAuthFailed("Google did not verify this account's email address.")
        }

        let resolvedEmail = (response.email ?? fallbackIdentity.email).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawName = (response.displayName ?? fallbackIdentity.displayName).trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = resolvedEmail.components(separatedBy: "@").first ?? "Google User"
        let resolvedAvatar = sanitizedHttpURL(response.photoUrl ?? fallbackIdentity.avatarUrl)
        let ttl = TimeInterval(response.expiresIn ?? "") ?? 3600

        return FirebaseAuthSession(
            uid: response.localId,
            email: resolvedEmail,
            displayName: boundedDisplayName(rawName.isEmpty ? fallbackName : rawName),
            avatarUrl: resolvedAvatar,
            authProvider: .google,
            idToken: response.idToken,
            refreshToken: response.refreshToken,
            expiresAt: Date().addingTimeInterval(ttl),
            emailVerified: true
        )
    }

    public func refreshSession(refreshToken: String) async throws -> FirebaseAuthSession {
        struct RefreshResponse: Decodable {
            let id_token: String
            let refresh_token: String
            let expires_in: String?
            let user_id: String?
        }

        let url = try Self.makeEndpointURL("https://securetoken.googleapis.com/v1/token")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(config.apiKey, forHTTPHeaderField: "x-goog-api-key")
        if !config.bundleId.isEmpty {
            request.setValue(config.bundleId, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        }

        let allowedChars = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let encodedRefresh = refreshToken.addingPercentEncoding(withAllowedCharacters: allowedChars) ?? refreshToken
        request.httpBody = Data("grant_type=refresh_token&refresh_token=\(encodedRefresh)".utf8)

        let (data, httpResponse) = try await performRequest(request)
        guard (200...299).contains(httpResponse.statusCode) else {
            throw Self.mapIdentityToolkitError(data: data, statusCode: httpResponse.statusCode, defaultProvider: .emailPassword)
        }
        guard let decoded = try? JSONDecoder().decode(RefreshResponse.self, from: data) else {
            throw AuthError.backendError("Invalid Firebase token refresh response.")
        }

        guard let lookup = try await lookupAccount(idToken: decoded.id_token) else {
            throw AuthError.sessionRevoked
        }
        let isEmailVerified = lookup.emailVerified ?? false
        guard isEmailVerified else {
            throw AuthError.emailNotVerified
        }
        let uid = decoded.user_id ?? lookup.localId
        let email = lookup.email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let provider: AuthProvider = (lookup.providerUserInfo?.contains(where: { $0.providerId == "google.com" }) == true)
            ? .google
            : .emailPassword
        let fallbackName = email.components(separatedBy: "@").first ?? "User"
        let displayName = boundedDisplayName((lookup.displayName?.isEmpty == false ? lookup.displayName : nil) ?? fallbackName)
        let ttl = TimeInterval(decoded.expires_in ?? "") ?? 3600

        return FirebaseAuthSession(
            uid: uid,
            email: email,
            displayName: displayName,
            avatarUrl: sanitizedHttpURL(lookup.photoUrl),
            authProvider: provider,
            idToken: decoded.id_token,
            refreshToken: decoded.refresh_token,
            expiresAt: Date().addingTimeInterval(ttl),
            emailVerified: isEmailVerified
        )
    }

    public func deleteAuthAccount(idToken: String) async throws {
        struct DeleteRequest: Encodable {
            let idToken: String
        }
        struct EmptyResponse: Decodable {}
        let url = try Self.makeEndpointURL("https://identitytoolkit.googleapis.com/v1/accounts:delete")
        let _: EmptyResponse = try await postIdentityToolkit(
            url: url,
            body: DeleteRequest(idToken: idToken),
            defaultProvider: .emailPassword
        )
    }

    // MARK: - Cloud Firestore REST

    public func fetchUserDocument(uid: String, idToken: String) async throws -> FirebaseUserDocument? {
        let url = try userDocumentURL(uid: uid)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")

        let (data, httpResponse) = try await performRequest(request)
        if httpResponse.statusCode == 404 {
            return nil
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw Self.mapFirestoreHTTPStatus(httpResponse.statusCode, fallbackMessage: "Could not load user profile from Firestore")
        }
        return try decodeFirestoreUserDocument(from: data, fallbackUid: uid)
    }

    public func upsertUserDocumentURL(uid: String, requireExistingDocument: Bool) throws -> URL {
        let baseURL = try userDocumentURL(uid: uid)
        guard requireExistingDocument else {
            return baseURL
        }
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw AuthError.backendError("Could not construct Firestore update URL.")
        }
        var queryItems = components.queryItems ?? []
        queryItems.append(URLQueryItem(name: "currentDocument.exists", value: "true"))
        components.queryItems = queryItems
        guard let url = components.url else {
            throw AuthError.backendError("Could not construct Firestore update URL.")
        }
        return url
    }

    public func upsertUserDocument(
        _ document: FirebaseUserDocument,
        idToken: String,
        requireExistingDocument: Bool = false
    ) async throws {
        let url = try upsertUserDocumentURL(uid: document.uid, requireExistingDocument: requireExistingDocument)
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encodeFirestoreUserDocument(document)

        let (_, httpResponse) = try await performRequest(request)
        guard (200...299).contains(httpResponse.statusCode) else {
            throw Self.mapFirestoreHTTPStatus(httpResponse.statusCode, fallbackMessage: "Could not sync user profile to Firestore")
        }
    }

    public func deleteUserDocument(uid: String, idToken: String) async throws {
        let url = try userDocumentURL(uid: uid)
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")

        let (_, httpResponse) = try await performRequest(request)
        if httpResponse.statusCode == 404 {
            return
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw Self.mapFirestoreHTTPStatus(httpResponse.statusCode, fallbackMessage: "Could not delete user data from Firestore")
        }
    }

    // MARK: - Internal Helpers

    private struct LookupResponse: Decodable {
        struct ProviderInfo: Decodable {
            let providerId: String?
        }
        struct UserRecord: Decodable {
            let localId: String
            let email: String?
            let displayName: String?
            let photoUrl: String?
            let emailVerified: Bool?
            let providerUserInfo: [ProviderInfo]?
        }
        let users: [UserRecord]?
    }

    private func lookupAccount(idToken: String) async throws -> LookupResponse.UserRecord? {
        struct LookupRequest: Encodable {
            let idToken: String
        }
        let url = try Self.makeEndpointURL("https://identitytoolkit.googleapis.com/v1/accounts:lookup")
        let decoded: LookupResponse = try await postIdentityToolkit(
            url: url,
            body: LookupRequest(idToken: idToken),
            defaultProvider: .emailPassword
        )
        return decoded.users?.first
    }

    private func postIdentityToolkit<RequestBody: Encodable, ResponseBody: Decodable>(
        url: URL,
        body: RequestBody,
        defaultProvider: AuthProvider
    ) async throws -> ResponseBody {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.apiKey, forHTTPHeaderField: "x-goog-api-key")
        if !config.bundleId.isEmpty {
            request.setValue(config.bundleId, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        }
        request.httpBody = try JSONEncoder().encode(body)

        let (data, httpResponse) = try await performRequest(request)
        guard (200...299).contains(httpResponse.statusCode) else {
            throw Self.mapIdentityToolkitError(data: data, statusCode: httpResponse.statusCode, defaultProvider: defaultProvider)
        }
        if ResponseBody.self == EmptyPayload.self, let empty = EmptyPayload() as? ResponseBody {
            return empty
        }
        do {
            return try JSONDecoder().decode(ResponseBody.self, from: data)
        } catch {
            throw AuthError.backendError("Unexpected Firebase Auth response format.")
        }
    }

    private struct EmptyPayload: Decodable {}

    private func performRequest(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await urlSession.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw AuthError.backendError("Received a non-HTTP response from Firebase.")
            }
            return (data, httpResponse)
        } catch is CancellationError {
            throw CancellationError()
        } catch let authError as AuthError {
            throw authError
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            throw AuthError.backendError("Network error while contacting Firebase. Please check your connection.")
        }
    }

    private static func makeEndpointURL(_ raw: String) throws -> URL {
        guard let url = URL(string: raw) else {
            throw AuthError.backendError("Invalid Firebase endpoint URL.")
        }
        return url
    }

    public func userDocumentURL(uid: String) throws -> URL {
        guard FirebaseConfig.isValidProjectId(config.projectId) else {
            throw AuthError.backendError("Invalid Firebase project identifier.")
        }
        guard FirebaseConfig.isValidDatabaseId(config.databaseId) else {
            throw AuthError.backendError("Invalid Firestore database identifier.")
        }
        guard FirebaseConfig.isValidFirestoreUID(uid) else {
            throw AuthError.backendError("Invalid Firestore user identifier.")
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "firestore.googleapis.com"
        components.path = "/v1"
        guard let baseURL = components.url else {
            throw AuthError.backendError("Could not construct Firestore base URL.")
        }
        return baseURL
            .appendingPathComponent("projects", isDirectory: false)
            .appendingPathComponent(config.projectId, isDirectory: false)
            .appendingPathComponent("databases", isDirectory: false)
            .appendingPathComponent(config.databaseId, isDirectory: false)
            .appendingPathComponent("documents", isDirectory: false)
            .appendingPathComponent("users", isDirectory: false)
            .appendingPathComponent(uid, isDirectory: false)
    }

    public static func mapFirestoreHTTPStatus(_ statusCode: Int, fallbackMessage: String) -> AuthError {
        if statusCode == 401 || statusCode == 403 {
            return .sessionRevoked
        }
        return .backendError("\(fallbackMessage) (HTTP \(statusCode)).")
    }

    public static func mapIdentityToolkitError(data: Data, statusCode: Int, defaultProvider: AuthProvider) -> AuthError {
        struct FirebaseErrorEnvelope: Decodable {
            struct InnerError: Decodable {
                let message: String?
            }
            let error: InnerError?
        }
        struct StringErrorEnvelope: Decodable {
            let error: String?
        }

        let rawMessage: String
        if let nested = (try? JSONDecoder().decode(FirebaseErrorEnvelope.self, from: data))?.error?.message {
            rawMessage = nested
        } else if let flat = (try? JSONDecoder().decode(StringErrorEnvelope.self, from: data))?.error {
            rawMessage = flat
        } else {
            rawMessage = ""
        }
        let code = rawMessage
            .split(separator: ":")
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased() ?? rawMessage.uppercased()

        switch code {
        case "EMAIL_EXISTS":
            return .userAlreadyExists
        case "EMAIL_NOT_FOUND":
            return .userNotFound
        case "INVALID_PASSWORD":
            return .incorrectPassword
        case "INVALID_LOGIN_CREDENTIALS":
            return .backendError("Incorrect email or password. Please try again.")
        case "INVALID_EMAIL":
            return .invalidEmail
        case "WEAK_PASSWORD":
            return .passwordTooShort
        case "TOO_MANY_ATTEMPTS_TRY_LATER":
            return .backendError("Too many sign-in attempts. Please wait a moment and try again.")
        case "USER_DISABLED",
             "USER_NOT_FOUND",
             "TOKEN_EXPIRED",
             "INVALID_ID_TOKEN",
             "INVALID_REFRESH_TOKEN",
             "CREDENTIAL_TOO_OLD_LOGIN_AGAIN":
            return .sessionRevoked
        case "OPERATION_NOT_ALLOWED":
            return .backendError("This sign-in method is not enabled for this Firebase project.")
        case "INVALID_IDP_RESPONSE":
            return .googleAuthFailed("Google credential could not be verified by Firebase.")
        default:
            if defaultProvider == .google {
                return .googleAuthFailed("Firebase authentication failed (HTTP \(statusCode)).")
            }
            return .backendError("Firebase authentication failed (HTTP \(statusCode)).")
        }
    }

    private func boundedDisplayName(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "User" }
        return String(trimmed.prefix(120))
    }

    private func sanitizedHttpURL(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed.count <= 2048,
              trimmed.hasPrefix("https://") || trimmed.hasPrefix("http://") else {
            return nil
        }
        return trimmed
    }

    // MARK: - Firestore REST Document Encoding & Decoding

    private func encodeFirestoreUserDocument(_ doc: FirebaseUserDocument) throws -> Data {
        var fields: [String: Any] = [
            "uid": ["stringValue": doc.uid],
            "email": ["stringValue": doc.email],
            "displayName": ["stringValue": boundedDisplayName(doc.displayName)],
            "authProvider": ["stringValue": doc.authProvider.rawValue],
            "createdAt": ["timestampValue": Self.formatTimestamp(doc.createdAt)],
            "updatedAt": ["timestampValue": Self.formatTimestamp(doc.updatedAt)],
            "lastLoginAt": ["timestampValue": Self.formatTimestamp(doc.lastLoginAt)]
        ]

        if let avatar = sanitizedHttpURL(doc.avatarUrl) {
            fields["avatarUrl"] = ["stringValue": avatar]
        } else {
            fields["avatarUrl"] = ["nullValue": "NULL_VALUE"]
        }

        if let settings = doc.settings {
            let settingsFields: [String: Any] = [
                "audioSource": ["stringValue": settings.audioSource],
                "aiProvider": ["stringValue": settings.aiProvider],
                "answeringMode": ["stringValue": settings.answeringMode],
                "geminiLiveModel": ["stringValue": String(settings.geminiLiveModel.prefix(128))],
                "modelName": ["stringValue": String(settings.modelName.prefix(128))],
                "openAIModelName": ["stringValue": String(settings.openAIModelName.prefix(128))],
                "openRouterModelName": ["stringValue": String(settings.openRouterModelName.prefix(128))],
                "autoAnswer": ["booleanValue": settings.autoAnswer],
                "speakAnswersAloud": ["booleanValue": settings.speakAnswersAloud],
                "updatedAt": ["timestampValue": Self.formatTimestamp(settings.updatedAt)]
            ]
            fields["settings"] = ["mapValue": ["fields": settingsFields]]
        }

        if let creds = doc.encryptedCredentials {
            let credFields: [String: Any] = [
                "geminiCiphertext": ["stringValue": creds.geminiCiphertext],
                "openaiCiphertext": ["stringValue": creds.openaiCiphertext],
                "openrouterCiphertext": ["stringValue": creds.openrouterCiphertext],
                "algorithm": ["stringValue": creds.algorithm],
                "updatedAt": ["timestampValue": Self.formatTimestamp(creds.updatedAt)]
            ]
            fields["encryptedCredentials"] = ["mapValue": ["fields": credFields]]
        }

        return try JSONSerialization.data(withJSONObject: ["fields": fields], options: [])
    }

    private func decodeFirestoreUserDocument(from data: Data, fallbackUid: String) throws -> FirebaseUserDocument {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fields = root["fields"] as? [String: Any] else {
            throw AuthError.backendError("Invalid Firestore user document payload.")
        }

        let uid = Self.stringField("uid", in: fields) ?? fallbackUid
        let email = Self.stringField("email", in: fields) ?? ""
        let displayName = Self.stringField("displayName", in: fields) ?? (email.components(separatedBy: "@").first ?? "User")
        let avatarUrl = Self.stringField("avatarUrl", in: fields)
        let providerRaw = Self.stringField("authProvider", in: fields) ?? ""
        let authProvider: AuthProvider = (providerRaw == AuthProvider.google.rawValue || providerRaw == "google")
            ? .google
            : .emailPassword

        let createdAt = Self.timestampField("createdAt", in: fields) ?? Date()
        let updatedAt = Self.timestampField("updatedAt", in: fields) ?? createdAt
        let lastLoginAt = Self.timestampField("lastLoginAt", in: fields) ?? updatedAt

        var settings: SyncedUserSettings?
        if let settingsFields = Self.mapFields("settings", in: fields) {
            settings = SyncedUserSettings(
                audioSource: Self.stringField("audioSource", in: settingsFields) ?? AudioSourceType.microphone.rawValue,
                aiProvider: Self.stringField("aiProvider", in: settingsFields) ?? AIProvider.gemini.rawValue,
                answeringMode: Self.stringField("answeringMode", in: settingsFields) ?? AnsweringMode.liveStreaming.rawValue,
                geminiLiveModel: Self.stringField("geminiLiveModel", in: settingsFields) ?? "gemini-4-live",
                modelName: Self.stringField("modelName", in: settingsFields) ?? "gemini-3.8-flash",
                openAIModelName: Self.stringField("openAIModelName", in: settingsFields) ?? "gpt-live-1.1",
                openRouterModelName: Self.stringField("openRouterModelName", in: settingsFields) ?? "openrouter/auto",
                autoAnswer: Self.boolField("autoAnswer", in: settingsFields) ?? true,
                speakAnswersAloud: Self.boolField("speakAnswersAloud", in: settingsFields) ?? false,
                updatedAt: Self.timestampField("updatedAt", in: settingsFields) ?? updatedAt
            )
        }

        var encryptedCredentials: EncryptedCloudCredentials?
        if let credFields = Self.mapFields("encryptedCredentials", in: fields) {
            encryptedCredentials = EncryptedCloudCredentials(
                geminiCiphertext: Self.stringField("geminiCiphertext", in: credFields) ?? "",
                openaiCiphertext: Self.stringField("openaiCiphertext", in: credFields) ?? "",
                openrouterCiphertext: Self.stringField("openrouterCiphertext", in: credFields) ?? "",
                algorithm: Self.stringField("algorithm", in: credFields) ?? "",
                updatedAt: Self.timestampField("updatedAt", in: credFields) ?? updatedAt
            )
        }

        return FirebaseUserDocument(
            uid: uid,
            email: email,
            displayName: displayName,
            avatarUrl: sanitizedHttpURL(avatarUrl),
            authProvider: authProvider,
            settings: settings,
            encryptedCredentials: encryptedCredentials,
            createdAt: createdAt,
            updatedAt: updatedAt,
            lastLoginAt: lastLoginAt
        )
    }

    private static func stringField(_ key: String, in fields: [String: Any]) -> String? {
        (fields[key] as? [String: Any])?["stringValue"] as? String
    }

    private static func boolField(_ key: String, in fields: [String: Any]) -> Bool? {
        (fields[key] as? [String: Any])?["booleanValue"] as? Bool
    }

    private static func timestampField(_ key: String, in fields: [String: Any]) -> Date? {
        guard let raw = (fields[key] as? [String: Any])?["timestampValue"] as? String else { return nil }
        return parseTimestamp(raw)
    }

    private static func mapFields(_ key: String, in fields: [String: Any]) -> [String: Any]? {
        ((fields[key] as? [String: Any])?["mapValue"] as? [String: Any])?["fields"] as? [String: Any]
    }

    private static func formatTimestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    private static func parseTimestamp(_ raw: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) { return date }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: raw)
    }
}
