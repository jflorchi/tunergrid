import Foundation
import Security

@Observable
@MainActor
final class AuthManager {
    private(set) var isAuthenticated = false
    private(set) var serverURL: URL?

    private let accessTokenKey  = "io.paratek.tunergrid.auth.access"
    private let refreshTokenKey = "io.paratek.tunergrid.auth.refresh"
    private let usernameKey     = "io.paratek.tunergrid.auth.username"
    private let passwordKey     = "io.paratek.tunergrid.auth.password"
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

    /// True when the stored access token is missing or its JWT `exp` claim is
    /// past (with a small margin). Lets callers refresh up front instead of
    /// paying a 401 + full-retry round trip on the first request.
    var accessTokenNeedsRefresh: Bool {
        guard let token = accessToken else { return true }
        guard let expiry = Self.jwtExpiry(token) else { return false }
        return expiry.timeIntervalSinceNow < 30
    }

    private static func jwtExpiry(_ jwt: String) -> Date? {
        let segments = jwt.split(separator: ".")
        guard segments.count == 3 else { return nil }
        var base64 = segments[1]
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        guard let data = Data(base64Encoded: base64),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exp = object["exp"] as? TimeInterval else { return nil }
        return Date(timeIntervalSince1970: exp)
    }

    private var storedUsername: String? {
        readKeychain(key: usernameKey)
    }

    private var storedPassword: String? {
        readKeychain(key: passwordKey)
    }

    func signIn(
        serverURL: URL,
        accessToken: String,
        refreshToken: String,
        username: String? = nil,
        password: String? = nil
    ) throws {
        do {
            try writeKeychain(key: accessTokenKey, value: accessToken)
            try writeKeychain(key: refreshTokenKey, value: refreshToken)
            if let username, let password {
                try writeKeychain(key: usernameKey, value: username)
                try writeKeychain(key: passwordKey, value: password)
            }
            self.serverURL = serverURL
            UserDefaults.standard.set(serverURL.absoluteString, forKey: serverURLDefaultsKey)
            isAuthenticated = true
        } catch {
            deleteKeychain(key: accessTokenKey)
            deleteKeychain(key: refreshTokenKey)
            deleteKeychain(key: usernameKey)
            deleteKeychain(key: passwordKey)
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

    func updateRefreshToken(_ refreshToken: String) throws {
        try writeKeychain(key: refreshTokenKey, value: refreshToken)
        isAuthenticated = true
    }

    func refreshAccessToken(using client: DispatcharrClient = DispatcharrClient()) async throws -> String {
        guard let serverURL else {
            throw DispatcharrError.unauthorized(nil)
        }

        guard let refreshToken else {
            return try await reauthenticate(using: client, serverURL: serverURL)
        }

        do {
            let tokens = try await client.refreshAccessToken(
                serverURL: serverURL,
                refreshToken: refreshToken
            )
            try updateAccessToken(tokens.access)
            if let refreshToken = tokens.refresh {
                try updateRefreshToken(refreshToken)
            }
            return tokens.access
        } catch DispatcharrError.unauthorized {
            return try await reauthenticate(using: client, serverURL: serverURL)
        }
    }

    func signOut() {
        deleteKeychain(key: accessTokenKey)
        deleteKeychain(key: refreshTokenKey)
        deleteKeychain(key: usernameKey)
        deleteKeychain(key: passwordKey)
        UserDefaults.standard.removeObject(forKey: serverURLDefaultsKey)
        serverURL = nil
        isAuthenticated = false
        GuideCacheStore.clear()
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

    private func reauthenticate(using client: DispatcharrClient, serverURL: URL) async throws -> String {
        guard let username = storedUsername, let password = storedPassword else {
            signOut()
            throw DispatcharrError.unauthorized("Your session expired. Please sign in again.")
        }

        do {
            let tokens = try await client.authenticate(
                serverURL: serverURL,
                username: username,
                password: password
            )
            try signIn(
                serverURL: serverURL,
                accessToken: tokens.access,
                refreshToken: tokens.refresh,
                username: username,
                password: password
            )
            return tokens.access
        } catch DispatcharrError.unauthorized {
            signOut()
            throw DispatcharrError.unauthorized("Your saved credentials are no longer valid. Please sign in again.")
        }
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
