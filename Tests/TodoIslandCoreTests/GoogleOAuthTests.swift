import Foundation
import Testing
@testable import TodoIslandCore

struct GoogleOAuthTests {
    @Test func challengeMatchesTheRFC7636Vector() {
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        #expect(PKCE.challenge(verifier) == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        #expect(!PKCE.challenge(verifier).contains("="))
        #expect(!PKCE.challenge(verifier).contains("+"))
        #expect(!PKCE.challenge(verifier).contains("/"))
    }

    @Test func verifierUsesTheUnreservedAlphabetWithinBounds() {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let verifier = PKCE.verifier()
        #expect(verifier.count == 64)
        #expect(verifier.allSatisfy { allowed.contains($0) })
        #expect(PKCE.verifier(length: 10).count == 43)
        #expect(PKCE.verifier(length: 500).count == 128)
        #expect(PKCE.verifier() != PKCE.verifier())
    }

    private var config: GoogleOAuthConfig {
        GoogleOAuthConfig(clientID: "client.apps.googleusercontent.com", clientSecret: "secret")
    }

    @Test func authorizationURLAsksForOfflinePKCEAccess() throws {
        let url = GoogleOAuth.authorizationURL(
            config: config, redirectURI: "http://127.0.0.1:51234", verifier: "verifier-123", state: "state-abc"
        )
        let components = try #require(URLComponents(string: url))
        #expect(components.scheme == "https")
        #expect(components.host == "accounts.google.com")
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] { query[item.name] = item.value }

        #expect(query["client_id"] == "client.apps.googleusercontent.com")
        #expect(query["redirect_uri"] == "http://127.0.0.1:51234")
        #expect(query["response_type"] == "code")
        #expect(query["scope"] == "https://www.googleapis.com/auth/tasks")
        #expect(query["state"] == "state-abc")
        #expect(query["code_challenge"] == PKCE.challenge("verifier-123"))
        #expect(query["code_challenge_method"] == "S256")
        #expect(query["access_type"] == "offline")
        #expect(query["prompt"] == "consent")
    }

    @Test func codeExchangeBodyCarriesTheVerifier() {
        let fields = formFields(GoogleOAuth.codeExchangeBody(
            config: config, code: "the-code", verifier: "the-verifier", redirectURI: "http://127.0.0.1:51234"
        ))
        #expect(fields["code"] == "the-code")
        #expect(fields["client_id"] == "client.apps.googleusercontent.com")
        #expect(fields["client_secret"] == "secret")
        #expect(fields["redirect_uri"] == "http://127.0.0.1:51234")
        #expect(fields["grant_type"] == "authorization_code")
        #expect(fields["code_verifier"] == "the-verifier")
    }

    @Test func refreshBodyUsesTheRefreshGrant() {
        let fields = formFields(GoogleOAuth.refreshBody(config: config, refreshToken: "refresh-1"))
        #expect(fields["grant_type"] == "refresh_token")
        #expect(fields["refresh_token"] == "refresh-1")
        #expect(fields["client_id"] == "client.apps.googleusercontent.com")
        #expect(fields["client_secret"] == "secret")
    }

    @Test func tokenRequestIsAFormPost() {
        let body = Data("a=b".utf8)
        let request = GoogleOAuth.tokenRequest(body: body)
        #expect(request.method == "POST")
        #expect(request.url == "https://oauth2.googleapis.com/token")
        #expect(request.headers["Content-Type"] == "application/x-www-form-urlencoded")
        #expect(request.body == body)
    }

    @Test func tokenResponseDecodesSnakeCaseAndOptionalRefreshToken() throws {
        let first = try JSONDecoder().decode(
            GoogleTokenResponse.self,
            from: Data(#"{"access_token":"a-1","expires_in":3599,"refresh_token":"r-1","scope":"s","token_type":"Bearer"}"#.utf8)
        )
        #expect(first.accessToken == "a-1")
        #expect(first.expiresIn == 3599)
        #expect(first.refreshToken == "r-1")
        #expect(first.tokenType == "Bearer")
        #expect(first.scope == "s")

        let refreshed = try JSONDecoder().decode(
            GoogleTokenResponse.self, from: Data(#"{"access_token":"a-2","expires_in":3599}"#.utf8)
        )
        #expect(refreshed.accessToken == "a-2")
        #expect(refreshed.refreshToken == nil)
    }

    // MARK: Redirect

    @Test func redirectQueryComesFromTheRequestLine() {
        let query = GoogleRedirect.query(fromRequestLine: "GET /?code=4/abc&state=xyz HTTP/1.1")
        #expect(query?["code"] == "4/abc")
        #expect(query?["state"] == "xyz")
    }

    @Test func redirectWithoutQueryIsEmptyNotNil() {
        #expect(GoogleRedirect.query(fromRequestLine: "GET / HTTP/1.1")?.isEmpty == true)
        #expect(GoogleRedirect.query(fromRequestLine: "GET /favicon.ico HTTP/1.1")?.isEmpty == true)
    }

    @Test func nonGetRequestsAreIgnored() {
        #expect(GoogleRedirect.query(fromRequestLine: "POST /?code=1 HTTP/1.1") == nil)
        #expect(GoogleRedirect.query(fromRequestLine: "garbage") == nil)
    }

    @Test func deniedConsentIsVisible() {
        let query = GoogleRedirect.query(fromRequestLine: "GET /?error=access_denied&state=xyz HTTP/1.1")
        #expect(query?["error"] == "access_denied")
        #expect(query?["code"] == nil)
    }

    @Test func urlRedirectsParseToo() throws {
        let url = try #require(URL(string: "http://127.0.0.1:51234/?code=c-1&state=s-1"))
        #expect(GoogleRedirect.query(from: url) == ["code": "c-1", "state": "s-1"])
    }

    @Test func configIsOnlyConfiguredWithBothFields() {
        #expect(GoogleOAuthConfig(clientID: "a", clientSecret: "b").isConfigured)
        #expect(!GoogleOAuthConfig(clientID: "a", clientSecret: " ").isConfigured)
        #expect(!GoogleOAuthConfig(clientID: "", clientSecret: "b").isConfigured)
    }

    @Test func parsesDownloadedDesktopClientJSON() {
        let valid = Data(#"{"installed":{"client_id":"654-abc.apps.googleusercontent.com","client_secret":"GOCSPX-123"}}"#.utf8)
        #expect(GoogleOAuthConfig.parseClientJSON(valid) == GoogleOAuthConfig(
            clientID: "654-abc.apps.googleusercontent.com", clientSecret: "GOCSPX-123"
        ))
        let empty = Data(#"{"installed":{"client_id":"","client_secret":"GOCSPX-123"}}"#.utf8)
        #expect(GoogleOAuthConfig.parseClientJSON(empty) == nil)
        let webClient = Data(#"{"web":{"client_id":"a","client_secret":"b"}}"#.utf8)
        #expect(GoogleOAuthConfig.parseClientJSON(webClient) == nil)
    }
}
