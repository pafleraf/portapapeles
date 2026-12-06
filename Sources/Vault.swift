import Foundation
import CryptoKit
import Security

/// Cifrado del historial en disco. La clave se guarda en el Llavero de macOS.
enum Vault {
    private static let service = "local.rafael.portapapeles"
    private static let account = "clave-historial"
    /// Cabecera para reconocer los archivos cifrados por esta versión.
    private static let magic = Data("PPv2".utf8)

    enum VaultError: LocalizedError {
        case keychain(OSStatus)
        case notEncrypted

        var errorDescription: String? {
            switch self {
            case .keychain(let status):
                let message = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
                return "No se pudo usar el Llavero: \(message)"
            case .notEncrypted:
                return "El archivo no tiene el formato esperado."
            }
        }
    }

    static func loadOrCreateKey() throws -> SymmetricKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            return SymmetricKey(data: data)
        }
        guard status == errSecItemNotFound else { throw VaultError.keychain(status) }

        let key = SymmetricKey(size: .bits256)
        let keyData = key.withUnsafeBytes { Data($0) }
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "Portapapeles: clave del historial",
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: keyData,
        ]
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw VaultError.keychain(addStatus) }
        return key
    }

    static func encrypt(_ data: Data, key: SymmetricKey) throws -> Data {
        let box = try AES.GCM.seal(data, using: key)
        guard let combined = box.combined else { throw VaultError.notEncrypted }
        return magic + combined
    }

    static func decrypt(_ data: Data, key: SymmetricKey) throws -> Data {
        guard data.count > magic.count, data.prefix(magic.count) == magic else {
            throw VaultError.notEncrypted
        }
        let box = try AES.GCM.SealedBox(combined: data.dropFirst(magic.count))
        return try AES.GCM.open(box, using: key)
    }
}
