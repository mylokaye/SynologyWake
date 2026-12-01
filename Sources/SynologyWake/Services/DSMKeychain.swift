import Foundation
import Security

enum DSMKeychain {
    struct Login: Equatable, Sendable {
        let server: URL
        let account: String
        fileprivate let service: String
        fileprivate let label: String

        init?(server: URL, account: String) {
            let account = account.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !account.isEmpty, server.scheme?.lowercased() == "https",
                  let host = server.host()?.lowercased(), !host.isEmpty else { return nil }
            let port = server.port ?? 443
            self.server = server
            self.account = account
            service = "com.mylokaye.SynologyWake.DSM/\(port)/\(host)"
            label = "Synology Wake (\(host):\(port))"
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.service == rhs.service && lhs.account == rhs.account
        }

        fileprivate var query: [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account
            ]
        }
    }

    private static let queue = DispatchQueue(label: "com.mylokaye.SynologyWake.keychain")

    static func password(for login: Login) async throws -> String? {
        try await perform {
            var query = login.query
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne

            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess else { throw KeychainError(status: status) }
            guard let data = item as? Data, let password = String(data: data, encoding: .utf8) else {
                throw KeychainError(status: errSecDecode)
            }
            return password
        }
    }

    static func save(_ password: String, for login: Login) async throws {
        try await perform {
            let data = Data(password.utf8)
            var item = login.query
            item[kSecAttrLabel as String] = login.label
            item[kSecValueData as String] = data
            var status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecDuplicateItem {
                let changes = [kSecValueData as String: data] as CFDictionary
                status = SecItemUpdate(login.query as CFDictionary, changes)
            }
            guard status == errSecSuccess else { throw KeychainError(status: status) }
        }
    }

    private static func perform<Value: Sendable>(
        _ operation: @escaping @Sendable () throws -> Value
    ) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result(catching: operation)) }
        }
    }

    private struct KeychainError: LocalizedError {
        let status: OSStatus

        var errorDescription: String? {
            SecCopyErrorMessageString(status, nil) as String?
        }
    }
}
