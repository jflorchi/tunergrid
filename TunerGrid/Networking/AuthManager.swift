import Foundation
import Security

@Observable
@MainActor
final class AuthManager {
    private(set) var isAuthenticated = false
    private(set) var serverURL: URL?

    private let accessTokenKey  = "io.paratek.tunergrid.auth.access"
    private let refreshTokenKey = "io.paratek.tunergrid.auth.refresh"
    private let serverURLDefaultsKey = "io.paratek.tunergrid.serverURL"

    init() {
        loadStoredCredentials()
    }

    var accessToken: String? {
        readKeychain(key: accessTokenKey)
    }

    var refreshToken: String? {
        readKeychain(key: refreshTokenKey)
    }

    func signIn(serverURL: URL, accessToken: String, refreshToken: String) throws {
        do {
            try writeKeychain(key: accessTokenKey, value: accessToken)
            try writeKeychain(key: refreshTokenKey, value: refreshToken)
            self.serverURL = serverURL
            UserDefaults.standard.set(serverURL.absoluteString, forKey: serverURLDefaultsKey)
            isAuthenticated = true
        } catch {
            deleteKeychain(key: accessTokenKey)
            deleteKeychain(key: refreshTokenKey)
            UserDefaults.standard.removeObject(forKey: serverURLDefaultsKey)
            self.serverURL = nil
            isAuthenticated = false
            throw error
        }
    }

    func updateAccessToken(_ accessToken: String) throws {
        try writeKeychain(key: accessTokenKey, value: accessToken)
        isAuthenticated = true
    }

    func refreshAccessToken(using client: DispatcharrClient = DispatcharrClient()) async throws -> String {
        guard let serverURL, let refreshToken else {
            throw DispatcharrError.unauthorized(nil)
        }

        do {
            let accessToken = try await client.refreshAccessToken(
                serverURL: serverURL,
                refreshToken: refreshToken
            )
            try updateAccessToken(accessToken)
            return accessToken
        } catch DispatcharrError.unauthorized {
            signOut()
            throw DispatcharrError.unauthorized("Your session expired. Please sign in again.")
        }
    }

    func signOut() {
        deleteKeychain(key: accessTokenKey)
        deleteKeychain(key: refreshTokenKey)
        UserDefaults.standard.removeObject(forKey: serverURLDefaultsKey)
        serverURL = nil
        isAuthenticated = false
    }

    private func loadStoredCredentials() {
        guard
            let raw = UserDefaults.standard.string(forKey: serverURLDefaultsKey),
            let url = URL(string: raw),
            readKeychain(key: accessTokenKey) != nil,
            readKeychain(key: refreshTokenKey) != nil
        else { return }
        serverURL = url
        isAuthenticated = true
    }

    // MARK: - Keychain

    private func writeKeychain(key: String, value: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw DispatcharrError.keychainFailure("Unable to store credentials.")
        }
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrAccount: key,
        ]
        let attributes: [CFString: Any] = [kSecValueData: data]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return }

        guard status == errSecItemNotFound else {
            throw DispatcharrError.keychainFailure("Unable to store credentials. Keychain status: \(status).")
        }

        var addQuery = query
        addQuery[kSecValueData] = data
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw DispatcharrError.keychainFailure("Unable to store credentials. Keychain status: \(addStatus).")
        }
    }

    private func readKeychain(key: String) -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrAccount: key,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func deleteKeychain(key: String) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrAccount: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}
