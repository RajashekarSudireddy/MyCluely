import Foundation
import CryptoKit

/// Injectable storage lets security tests run without touching local preference defaults.
public protocol CredentialStore: Sendable {
    func read(_ key: String) throws -> Data?
    func write(_ key: String, data: Data) throws
    func remove(_ key: String) throws
}

public enum CredentialStorageError: LocalizedError {
    case unavailable
    public var errorDescription: String? {
        "Secure storage is unavailable. Please sign in and try again."
    }
}

/// Zero-Keychain encrypted local session store backed by UserDefaults and CryptoKit AES-GCM.
/// No macOS Keychain (`Security.framework` / `SecItem*`) calls are made anywhere in the app.
public struct KeychainCredentialStore: CredentialStore {
    private let keyPrefix = "com.mycluely.local_session."

    public init() {}

    private func storageKey(_ key: String) -> String {
        keyPrefix + key
    }

    private func deriveKey(for key: String) -> SymmetricKey {
        let bundleId = Bundle.main.bundleIdentifier ?? "com.mycluely.MyCluely"
        let ikm = SymmetricKey(data: Data(bundleId.utf8))
        let salt = Data("com.mycluely.local-session-store.v1".utf8)
        let info = Data(key.utf8)
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: info, outputByteCount: 32)
    }

    public func read(_ key: String) throws -> Data? {
        guard let encoded = UserDefaults.standard.data(forKey: storageKey(key)) else {
            return nil
        }
        do {
            let sealedBox = try AES.GCM.SealedBox(combined: encoded)
            return try AES.GCM.open(sealedBox, using: deriveKey(for: key))
        } catch {
            return nil
        }
    }

    public func write(_ key: String, data: Data) throws {
        do {
            let sealed = try AES.GCM.seal(data, using: deriveKey(for: key))
            guard let combined = sealed.combined else {
                throw CredentialStorageError.unavailable
            }
            UserDefaults.standard.set(combined, forKey: storageKey(key))
        } catch {
            throw CredentialStorageError.unavailable
        }
    }

    public func remove(_ key: String) throws {
        UserDefaults.standard.removeObject(forKey: storageKey(key))
    }
}
