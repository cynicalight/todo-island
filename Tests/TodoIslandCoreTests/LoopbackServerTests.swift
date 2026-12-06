import Foundation
import Testing
@testable import TodoIslandCore

/// Real sockets, real HTTP: the OAuth redirect is the one part of sign-in that can't be faked
/// away, so it gets an end-to-end test against the loopback listener.
struct LoopbackServerTests {
    @Test func redirectIsAnsweredAndItsQueryReturned() async throws {
        let server = try LoopbackServer()
        defer { server.stop() }
        #expect(server.port > 0)
        #expect(server.redirectURI == "http://127.0.0.1:\(server.port)")

        async let callback = server.waitForCallback(timeout: 10)
        // Give the accept loop a moment to reach select().
        try await Task.sleep(for: .milliseconds(100))
        let url = try #require(URL(string: server.redirectURI + "/?code=4/abc&state=xyz"))
        let (data, response) = try await URLSession.shared.data(from: url)

        let query = try await callback
        #expect(query["code"] == "4/abc")
        #expect(query["state"] == "xyz")
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(decoding: data, as: UTF8.self).contains("TodoIsland"))
    }

    @Test func noiseRequestsAreSkipped() async throws {
        let server = try LoopbackServer()
        defer { server.stop() }

        async let callback = server.waitForCallback(timeout: 10)
        try await Task.sleep(for: .milliseconds(100))
        // The browser's favicon request arrives first and must not end the wait.
        _ = try await URLSession.shared.data(from: URL(string: server.redirectURI + "/favicon.ico")!)
        _ = try await URLSession.shared.data(from: URL(string: server.redirectURI + "/?error=access_denied&state=s")!)

        let query = try await callback
        #expect(query["error"] == "access_denied")
        #expect(query["code"] == nil)
    }

    @Test func waitingTimesOut() async throws {
        let server = try LoopbackServer()
        defer { server.stop() }
        do {
            _ = try await server.waitForCallback(timeout: 0.2)
            Issue.record("expected a timeout")
        } catch {
            #expect(error as? GoogleAuthError == .timeout)
        }
    }
}
