import CryptoKit
import Foundation

/// Where the Google client gets its bearer token. The app backs this with the Keychain; tests with
/// a stub. `renewAccessToken` is called once after a 401.
@MainActor
public protocol AccessTokenSource: AnyObject {
    func accessToken() async throws -> String
    func renewAccessToken() async throws -> String
}

/// RFC 7636 S256: verifier is 43…128 unreserved characters, challenge is base64url(sha256(verifier)).
public enum PKCE {
    private static let unreserved = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    public static func verifier(length: Int = 64) -> String {
        let count = min(max(length, 43), 128)
        var generator = SystemRandomNumberGenerator()
        return String((0..<count).map { _ in unreserved[Int.random(in: 0..<unreserved.count, using: &generator)] })
    }

    public static func challenge(_ verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public struct GoogleOAuthConfig: Equatable, Sendable {
    public var clientID: String
    public var clientSecret: String

    public init(clientID: String, clientSecret: String) {
        self.clientID = clientID
        self.clientSecret = clientSecret
    }

    public var isConfigured: Bool {
        !clientID.trimmingCharacters(in: .whitespaces).isEmpty
            && !clientSecret.trimmingCharacters(in: .whitespaces).isEmpty
    }

    public static let tasksScope = "https://www.googleapis.com/auth/tasks"
    public static let authorizeEndpoint = "https://accounts.google.com/o/oauth2/v2/auth"
    public static let tokenEndpoint = "https://oauth2.googleapis.com/token"

    /// Parses the `client_secret_*.json` file Google Cloud Console downloads for a Desktop OAuth client.
    public static func parseClientJSON(_ data: Data) -> GoogleOAuthConfig? {
        struct InstalledFile: Decodable {
            struct Credentials: Decodable {
                let clientID: String
                let clientSecret: String
                private enum CodingKeys: String, CodingKey {
                    case clientID = "client_id"
                    case clientSecret = "client_secret"
                }
            }
            let installed: Credentials
        }
        guard let parsed = try? JSONDecoder().decode(InstalledFile.self, from: data) else { return nil }
        let config = GoogleOAuthConfig(clientID: parsed.installed.clientID, clientSecret: parsed.installed.clientSecret)
        return config.isConfigured ? config : nil
    }
}

public enum GoogleOAuth {
    /// Browser URL for a Desktop-app OAuth client: loopback redirect, PKCE, offline access and
    /// `prompt=consent` so every connection yields a refresh token.
    public static func authorizationURL(
        config: GoogleOAuthConfig, redirectURI: String, verifier: String, state: String
    ) -> String {
        guard var components = URLComponents(string: GoogleOAuthConfig.authorizeEndpoint) else {
            return GoogleOAuthConfig.authorizeEndpoint
        }
        components.queryItems = [
            URLQueryItem(name: "client_id", value: config.clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: GoogleOAuthConfig.tasksScope),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: PKCE.challenge(verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
        ]
        return components.string ?? GoogleOAuthConfig.authorizeEndpoint
    }

    public static func codeExchangeBody(
        config: GoogleOAuthConfig, code: String, verifier: String, redirectURI: String
    ) -> Data {
        URLForm.encode([
            ("code", code),
            ("client_id", config.clientID),
            ("client_secret", config.clientSecret),
            ("redirect_uri", redirectURI),
            ("grant_type", "authorization_code"),
            ("code_verifier", verifier),
        ])
    }

    public static func refreshBody(config: GoogleOAuthConfig, refreshToken: String) -> Data {
        URLForm.encode([
            ("client_id", config.clientID),
            ("client_secret", config.clientSecret),
            ("refresh_token", refreshToken),
            ("grant_type", "refresh_token"),
        ])
    }

    public static func tokenRequest(body: Data) -> HTTPRequest {
        HTTPRequest(
            method: "POST", url: GoogleOAuthConfig.tokenEndpoint,
            headers: ["Content-Type": "application/x-www-form-urlencoded"], body: body
        )
    }
}

public struct GoogleTokenResponse: Decodable, Equatable, Sendable {
    public let accessToken: String
    public let expiresIn: Int?
    public let refreshToken: String?
    public let tokenType: String?
    public let scope: String?

    private enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
        case tokenType = "token_type"
        case scope
    }
}

/// The loopback redirect: Google sends the browser back to `http://127.0.0.1:<port>/?code=…&state=…`.
public enum GoogleRedirect {
    /// Query parameters of the redirect request line (`GET /?code=… HTTP/1.1`); nil if it isn't a
    /// GET at all.
    public static func query(fromRequestLine line: String) -> [String: String]? {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[0] == "GET" else { return nil }
        return query(fromTarget: String(parts[1]))
    }

    public static func query(from url: URL) -> [String: String] {
        query(fromTarget: url.absoluteString)
    }

    private static func query(fromTarget target: String) -> [String: String] {
        guard let components = URLComponents(string: "http://127.0.0.1" + target) else { return [:] }
        var result: [String: String] = [:]
        for item in components.queryItems ?? [] where result[item.name] == nil {
            result[item.name] = item.value ?? ""
        }
        return result
    }
}
