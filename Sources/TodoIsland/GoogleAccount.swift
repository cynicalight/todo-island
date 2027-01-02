import AppKit
import LocalAuthentication
import Observation
import TodoIslandCore

struct URLSessionTransport: HTTPTransport {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        guard let url = URL(string: request.url) else { throw TaskBackendError.invalidResponse }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        urlRequest.timeoutInterval = 30
        for (field, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: field)
        }
        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        return HTTPResponse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }
}

/// Google Tasks sign-in state: OAuth client settings, the refresh token in the Keychain, and the
/// bearer token the API client asks for.
@MainActor
@Observable
final class GoogleAccount: AccessTokenSource {
    private enum Keys {
        static let clientID = "googleClientID"
        static let clientSecret = "googleClientSecret"
    }

    #if DEBUG
    private static let keychainService = "app.todoisland.TodoIsland.development.google"
    #else
    private static let keychainService = Bundle.main.bundleIdentifier == "app.todoisland.TodoIsland"
        ? "app.todoisland.TodoIsland.google" : "app.todoisland.TodoIsland.development.google"
    #endif
    private static let keychainAccount = "refreshToken"

    var clientID: String {
        didSet { UserDefaults.standard.set(clientID, forKey: Keys.clientID) }
    }
    var clientSecret: String {
        didSet { UserDefaults.standard.set(clientSecret, forKey: Keys.clientSecret) }
    }
    private(set) var isConnected = false
    private(set) var needsKeychainAccess = false
    private(set) var isConnecting = false
    private(set) var error: String?

    let hasBuiltInCredentials: Bool

    private let builtInConfig: GoogleOAuthConfig?
    private var accessTokenValue: String?
    private var accessTokenExpiry: Date?
    private var refreshTokenValue: String?
    @ObservationIgnored private let transport = URLSessionTransport()

    init() {
        let bundled = Self.loadBundledConfig()
        builtInConfig = bundled
        hasBuiltInCredentials = bundled != nil
        clientID = UserDefaults.standard.string(forKey: Keys.clientID) ?? ""
        clientSecret = UserDefaults.standard.string(forKey: Keys.clientSecret) ?? ""
    }

    func restore(allowPrompt: Bool = false) {
        guard refreshTokenValue == nil else { return }
        do {
            refreshTokenValue = try Keychain.load(service: Self.keychainService, account: Self.keychainAccount,
                                                  allowPrompt: allowPrompt)
            isConnected = refreshTokenValue != nil
            needsKeychainAccess = false
            error = nil
        } catch {
            needsKeychainAccess = true
            self.error = "无法读取已保存的 Google 凭据，请允许访问钥匙串。"
        }
    }

    var config: GoogleOAuthConfig {
        let custom = GoogleOAuthConfig(clientID: clientID, clientSecret: clientSecret)
        return custom.isConfigured ? custom : (builtInConfig ?? custom)
    }

    private static func loadBundledConfig() -> GoogleOAuthConfig? {
        let url = Bundle.main.url(forResource: "google-oauth", withExtension: "json")
            ?? URL(fileURLWithPath: "Resources/google-oauth.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return GoogleOAuthConfig.parseClientJSON(data)
    }

    // MARK: AccessTokenSource

    func accessToken() async throws -> String {
        if let accessTokenValue, let accessTokenExpiry, accessTokenExpiry > .now { return accessTokenValue }
        return try await renewAccessToken()
    }

    func renewAccessToken() async throws -> String {
        guard let refreshTokenValue else { throw TaskBackendError.unauthorized }
        let body = GoogleOAuth.refreshBody(config: config, refreshToken: refreshTokenValue)
        let response = try await transport.send(GoogleOAuth.tokenRequest(body: body))
        guard (200..<300).contains(response.status),
              let token = try? JSONDecoder().decode(GoogleTokenResponse.self, from: response.body) else {
            throw TaskBackendError.unauthorized
        }
        adopt(token)
        // Google may rotate the refresh token; keep whichever came back.
        if let refresh = token.refreshToken { storeRefreshToken(refresh) }
        return token.accessToken
    }

    // MARK: Connecting

    func connect() async {
        if needsKeychainAccess {
            restore(allowPrompt: true)
            return
        }
        error = nil
        guard config.isConfigured else {
            error = "先填 OAuth 客户端 ID 和密钥"
            return
        }
        guard !isConnecting else { return }
        isConnecting = true
        defer { isConnecting = false }

        do {
            let server = try LoopbackServer()
            defer { server.stop() }
            let verifier = PKCE.verifier()
            let state = PKCE.verifier(length: 43)
            let url = GoogleOAuth.authorizationURL(
                config: config, redirectURI: server.redirectURI, verifier: verifier, state: state
            )
            guard let authURL = URL(string: url) else {
                error = "无法生成授权链接"
                return
            }
            NSWorkspace.shared.open(authURL)
            let query = try await server.waitForCallback(timeout: 300)
            guard query["state"] == state else {
                error = "授权回调校验失败，请重试"
                return
            }
            if let denied = query["error"] {
                error = "授权被拒绝：\(denied)"
                return
            }
            guard let code = query["code"] else {
                error = "没有收到授权码"
                return
            }
            let body = GoogleOAuth.codeExchangeBody(
                config: config, code: code, verifier: verifier, redirectURI: server.redirectURI
            )
            let response = try await transport.send(GoogleOAuth.tokenRequest(body: body))
            guard (200..<300).contains(response.status),
                  let token = try? JSONDecoder().decode(GoogleTokenResponse.self, from: response.body) else {
                let detail = Self.oauthErrorDetail(from: response.body)
                error = detail.map { "换取访问令牌失败：\($0)" } ?? "换取访问令牌失败"
                return
            }
            adopt(token)
            if let refresh = token.refreshToken { storeRefreshToken(refresh) }
            if refreshTokenValue == nil { error = "没有拿到 refresh token，请重新连接" }
        } catch {
            self.error = error.localizedDescription
        }
        isConnected = refreshTokenValue != nil
    }

    func disconnect() {
        refreshTokenValue = nil
        accessTokenValue = nil
        accessTokenExpiry = nil
        Keychain.delete(service: Self.keychainService, account: Self.keychainAccount)
        isConnected = false
        error = nil
    }

    private func adopt(_ token: GoogleTokenResponse) {
        accessTokenValue = token.accessToken
        // Renew a minute early so a request never races the expiry.
        accessTokenExpiry = .now.addingTimeInterval(Double(token.expiresIn ?? 3600) - 60)
    }

    private func storeRefreshToken(_ token: String) {
        refreshTokenValue = token
        Keychain.save(token, service: Self.keychainService, account: Self.keychainAccount)
    }

    private static func oauthErrorDetail(from data: Data) -> String? {
        struct Body: Decodable {
            let error: String?
            let errorDescription: String?
            private enum CodingKeys: String, CodingKey {
                case error
                case errorDescription = "error_description"
            }
        }
        guard let body = try? JSONDecoder().decode(Body.self, from: data) else { return nil }
        return body.errorDescription ?? body.error
    }
}

enum Keychain {
    static func load(service: String, account: String, allowPrompt: Bool) throws -> String? {
        let context = LAContext()
        context.interactionNotAllowed = !allowPrompt
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseAuthenticationContext as String: context,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let token = String(data: data, encoding: .utf8) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status == errSecSuccess ? errSecDecode : status))
        }
        return token
    }

    static func save(_ value: String, service: String, account: String) {
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        if SecItemCopyMatching(identity as CFDictionary, nil) == errSecSuccess {
            SecItemUpdate(identity as CFDictionary, attributes as CFDictionary)
        } else {
            SecItemAdd(identity.merging(attributes) { $1 } as CFDictionary, nil)
        }
    }

    static func delete(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
