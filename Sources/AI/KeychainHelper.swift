import Foundation
import CryptoKit
import Darwin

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

/// Zero-Keychain encrypted local session store backed by UserDefaults and CryptoKit AES-256-GCM.
/// Derives per-entry keys via HKDF<SHA256> from a random 256-bit CSPRNG master key stored in
/// an owner-only file (`0600` in a `0700` directory, excluded from backups) and binds each
/// ciphertext to `service:key` via GCM AAD.
/// No macOS Keychain (`Security.framework` / `SecItem*`) calls are made anywhere in the app.
public final class KeychainCredentialStore: CredentialStore, @unchecked Sendable {
    public static let defaultKeyPrefix = "com.mycluely.local_session."
    private static let masterKeyByteCount = 32
    private static let v2Salt = Data("com.mycluely.local-session-store.v2".utf8)
    private static let legacyV1Salt = Data("com.mycluely.local-session-store.v1".utf8)

    private let keyPrefix = KeychainCredentialStore.defaultKeyPrefix
    private let defaults: UserDefaults
    private let service: String
    private let keyFileURL: URL?
    private let lock = NSLock()
    private var cachedMasterKey: SymmetricKey?

    public static var defaultService: String {
        Bundle.main.bundleIdentifier ?? "com.mycluely.MyCluely"
    }

    public static func defaultMasterKeyURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("MyCluely", isDirectory: true)
            .appendingPathComponent("vault_master.key", isDirectory: false)
    }

    public init(
        defaults: UserDefaults = .standard,
        service: String = KeychainCredentialStore.defaultService,
        keyFileURL: URL? = nil,
        masterKey: SymmetricKey? = nil
    ) {
        self.defaults = defaults
        self.service = service
        if let masterKey {
            self.keyFileURL = nil
            self.cachedMasterKey = masterKey
        } else {
            self.keyFileURL = keyFileURL ?? Self.defaultMasterKeyURL()
            self.cachedMasterKey = nil
        }
    }

    private func storageKey(_ key: String) -> String {
        keyPrefix + key
    }

    private func associatedData(for key: String) -> Data {
        Data((service + ":" + key).utf8)
    }

    private func deriveKey(for key: String, masterKey: SymmetricKey) -> SymmetricKey {
        let info = Data((service + ":" + key).utf8)
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: masterKey,
            salt: Self.v2Salt,
            info: info,
            outputByteCount: Self.masterKeyByteCount
        )
    }

    private func deriveLegacyKey(for key: String) -> SymmetricKey {
        let ikm = SymmetricKey(data: Data(service.utf8))
        let info = Data(key.utf8)
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: Self.legacyV1Salt,
            info: info,
            outputByteCount: Self.masterKeyByteCount
        )
    }

    public func read(_ key: String) throws -> Data? {
        guard let encoded = defaults.data(forKey: storageKey(key)) else {
            return nil
        }
        let masterKey = try loadOrCreateMasterKey()
        guard let sealedBox = try? AES.GCM.SealedBox(combined: encoded) else {
            return nil
        }
        let entryKey = deriveKey(for: key, masterKey: masterKey)
        let aad = associatedData(for: key)
        if let plaintext = try? AES.GCM.open(sealedBox, using: entryKey, authenticating: aad) {
            return plaintext
        }
        // Seamless migration from legacy public-input v1 ciphertexts (no AAD).
        let legacyKey = deriveLegacyKey(for: key)
        if let legacyPlaintext = try? AES.GCM.open(sealedBox, using: legacyKey) {
            if let reSealed = try? AES.GCM.seal(legacyPlaintext, using: entryKey, authenticating: aad),
               let combined = reSealed.combined {
                defaults.set(combined, forKey: storageKey(key))
            }
            return legacyPlaintext
        }
        return nil
    }

    public func write(_ key: String, data: Data) throws {
        let masterKey = try loadOrCreateMasterKey()
        do {
            let entryKey = deriveKey(for: key, masterKey: masterKey)
            let aad = associatedData(for: key)
            let sealed = try AES.GCM.seal(data, using: entryKey, authenticating: aad)
            guard let combined = sealed.combined else {
                throw CredentialStorageError.unavailable
            }
            defaults.set(combined, forKey: storageKey(key))
        } catch let error as CredentialStorageError {
            throw error
        } catch {
            throw CredentialStorageError.unavailable
        }
    }

    public func remove(_ key: String) throws {
        defaults.removeObject(forKey: storageKey(key))
    }

    // MARK: - Master Key File Management

    private func loadOrCreateMasterKey() throws -> SymmetricKey {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cachedMasterKey {
            return cached
        }
        guard let url = keyFileURL else {
            throw CredentialStorageError.unavailable
        }
        try ensureSecureDirectory(url.deletingLastPathComponent())
        if let existing = try readExistingMasterKeyIfPresent(at: url) {
            cachedMasterKey = existing
            return existing
        }
        let created = try createAndPersistMasterKey(at: url)
        cachedMasterKey = created
        return created
    }

    private func ensureSecureDirectory(_ dirURL: URL) throws {
        let path = dirURL.path
        var dirStat = stat()
        if lstat(path, &dirStat) == 0 {
            guard (dirStat.st_mode & S_IFMT) == S_IFDIR, dirStat.st_uid == geteuid() else {
                throw CredentialStorageError.unavailable
            }
            if (dirStat.st_mode & 0o777) != 0o700 {
                guard chmod(path, mode_t(0o700)) == 0 else {
                    throw CredentialStorageError.unavailable
                }
            }
            return
        }
        guard errno == ENOENT else {
            throw CredentialStorageError.unavailable
        }
        do {
            try FileManager.default.createDirectory(
                at: dirURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: 0o700)]
            )
        } catch {
            throw CredentialStorageError.unavailable
        }
        var createdStat = stat()
        guard lstat(path, &createdStat) == 0,
              (createdStat.st_mode & S_IFMT) == S_IFDIR,
              createdStat.st_uid == geteuid(),
              chmod(path, mode_t(0o700)) == 0 else {
            throw CredentialStorageError.unavailable
        }
    }

    private func readExistingMasterKeyIfPresent(at url: URL) throws -> SymmetricKey? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW)
        if fd < 0 {
            if errno == ENOENT {
                return nil
            }
            throw CredentialStorageError.unavailable
        }
        defer { _ = Darwin.close(fd) }

        var fileStat = stat()
        guard fstat(fd, &fileStat) == 0,
              (fileStat.st_mode & S_IFMT) == S_IFREG,
              fileStat.st_uid == geteuid(),
              fileStat.st_size == Int64(Self.masterKeyByteCount) else {
            throw CredentialStorageError.unavailable
        }
        if (fileStat.st_mode & 0o777) != 0o600 {
            guard fchmod(fd, mode_t(0o600)) == 0 else {
                throw CredentialStorageError.unavailable
            }
        }

        var buffer = [UInt8](repeating: 0, count: Self.masterKeyByteCount)
        defer { Self.zeroize(&buffer) }
        var totalRead = 0
        while totalRead < Self.masterKeyByteCount {
            let bytesRead = buffer.withUnsafeMutableBytes { ptr in
                Darwin.read(fd, ptr.baseAddress!.advanced(by: totalRead), Self.masterKeyByteCount - totalRead)
            }
            if bytesRead < 0 {
                if errno == EINTR { continue }
                throw CredentialStorageError.unavailable
            }
            if bytesRead == 0 {
                throw CredentialStorageError.unavailable
            }
            totalRead += bytesRead
        }
        var trailing: UInt8 = 0
        while true {
            let extra = Darwin.read(fd, &trailing, 1)
            if extra < 0 {
                if errno == EINTR { continue }
                throw CredentialStorageError.unavailable
            }
            if extra > 0 {
                throw CredentialStorageError.unavailable
            }
            break
        }

        if !hasBackupExclusion(at: url) {
            try ensureExcludedFromBackup(url)
        }
        return SymmetricKey(data: buffer)
    }

    private func createAndPersistMasterKey(at url: URL) throws -> SymmetricKey {
        let newKey = SymmetricKey(size: .bits256)
        var rawBytes = [UInt8](repeating: 0, count: Self.masterKeyByteCount)
        defer { Self.zeroize(&rawBytes) }
        let copiedCount = newKey.withUnsafeBytes { src -> Int in
            guard src.count == Self.masterKeyByteCount else { return 0 }
            rawBytes.withUnsafeMutableBytes { dst in
                dst.copyMemory(from: src)
            }
            return src.count
        }
        guard copiedCount == Self.masterKeyByteCount else {
            throw CredentialStorageError.unavailable
        }

        let dirURL = url.deletingLastPathComponent()
        let tempURL = dirURL.appendingPathComponent(".vault_master.key.tmp.\(UUID().uuidString)", isDirectory: false)
        var fd = open(tempURL.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else {
            throw CredentialStorageError.unavailable
        }
        var shouldUnlinkTemp = true
        defer {
            if fd >= 0 {
                _ = Darwin.close(fd)
            }
            if shouldUnlinkTemp {
                _ = unlink(tempURL.path)
            }
        }

        guard fchmod(fd, mode_t(0o600)) == 0 else {
            throw CredentialStorageError.unavailable
        }
        var totalWritten = 0
        while totalWritten < rawBytes.count {
            let written = rawBytes.withUnsafeBytes { ptr in
                Darwin.write(fd, ptr.baseAddress!.advanced(by: totalWritten), rawBytes.count - totalWritten)
            }
            if written < 0 {
                if errno == EINTR { continue }
                throw CredentialStorageError.unavailable
            }
            if written == 0 {
                throw CredentialStorageError.unavailable
            }
            totalWritten += written
        }
        guard fsync(fd) == 0 else {
            throw CredentialStorageError.unavailable
        }
        let closeResult = Darwin.close(fd)
        fd = -1
        guard closeResult == 0 else {
            throw CredentialStorageError.unavailable
        }

        try ensureExcludedFromBackup(tempURL)

        let linkResult = link(tempURL.path, url.path)
        let linkErrno = errno
        if linkResult == 0 {
            _ = unlink(tempURL.path)
            shouldUnlinkTemp = false
            if !hasBackupExclusion(at: url) {
                try ensureExcludedFromBackup(url)
            }
            return newKey
        }
        if linkErrno == EEXIST {
            _ = unlink(tempURL.path)
            shouldUnlinkTemp = false
            guard let existing = try readExistingMasterKeyIfPresent(at: url) else {
                throw CredentialStorageError.unavailable
            }
            return existing
        }
        throw CredentialStorageError.unavailable
    }

    private func hasBackupExclusion(at url: URL) -> Bool {
        if (try? url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) == true {
            return true
        }
        return getxattr(url.path, "com.apple.metadata:com_apple_backup_excludeItem", nil, 0, 0, XATTR_NOFOLLOW) > 0
    }

    private func ensureExcludedFromBackup(_ url: URL) throws {
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
            try mutableURL.setResourceValues(values)
        } catch {
            throw CredentialStorageError.unavailable
        }
    }

    private static func zeroize(_ bytes: inout [UInt8]) {
        bytes.withUnsafeMutableBytes { ptr in
            if let base = ptr.baseAddress, ptr.count > 0 {
                _ = memset_s(base, ptr.count, 0, ptr.count)
            }
        }
    }
}
