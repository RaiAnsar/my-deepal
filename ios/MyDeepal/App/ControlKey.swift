import CryptoKit
import DeepalKit
import Foundation
import LocalAuthentication

/// The app's own keychain, outside the widget group. Key material is wrapped
/// by the Secure Enclave and cannot sign after biometric enrollment changes.
enum ControlKey {
    private typealias Key = SecureEnclave.P256.Signing.PrivateKey
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "MyDeepal.control.v1"]
    }
    static func forget() { SecItemDelete(query as CFDictionary) }

    static func authenticate(_ action: ProtectedAction, context: LAContext) async throws {
        context.localizedFallbackTitle = ""
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            throw APIError.service(message: "Enable Face ID or Touch ID on this iPhone to use vehicle controls.")
        }
        guard try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
            localizedReason: action.title + " in My Deepal") else { throw CancellationError() }
    }

    struct Handle: Sendable {
        let wrapped: Data
        let publicKey: String
        func signature(_ data: Data, action: ProtectedAction) async throws -> String {
            // No authentication reuse between requests, even consecutive taps.
            let context = LAContext()
            defer { context.invalidate() }
            try await ControlKey.authenticate(action, context: context)
            let key = try Key(dataRepresentation: wrapped, authenticationContext: context)
            return try key.signature(for: data).derRepresentation.base64EncodedString()
        }
    }

    static func prepare(config: ServiceConfig, reset: Bool) throws -> Handle {
        guard SecureEnclave.isAvailable, LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            throw APIError.service(message: "Face ID or Touch ID must be available and enrolled. Check iPhone Settings.")
        }
        var item = query
        item[kSecAttrAccount as String] = Data(SHA256.hash(data: Data(config.token.utf8))).base64EncodedString()
        var read = item
        read[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &value)
        let key: Key
        if !reset, status == errSecSuccess, let blob = value as? Data,
           let existing = try? Key(dataRepresentation: blob) {
            key = existing
        } else {
            guard status == errSecItemNotFound || status == errSecSuccess,
                  let acl = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                                                           [.biometryCurrentSet, .privateKeyUsage], nil) else {
                throw APIError.service(message: "Unlock your iPhone to set up controls.")
            }
            key = try Key(accessControl: acl)
        }
        return Handle(wrapped: key.dataRepresentation, publicKey: key.publicKey.derRepresentation.base64EncodedString())
    }

    static func commit(_ handle: Handle, config: ServiceConfig) throws {
        var item = query
        item[kSecAttrAccount as String] = Data(SHA256.hash(data: Data(config.token.utf8))).base64EncodedString()
        var status = SecItemUpdate(item as CFDictionary, [kSecValueData as String: handle.wrapped] as CFDictionary)
        if status == errSecItemNotFound {
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
            item[kSecValueData as String] = handle.wrapped
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw APIError.service(message: "Couldn’t save the key. Set up the control PIN again.") }
    }
}
