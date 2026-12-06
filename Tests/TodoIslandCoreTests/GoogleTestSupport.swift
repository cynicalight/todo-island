import Foundation
import Testing
@testable import TodoIslandCore

/// Replays canned responses and keeps every request it saw.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    var requests: [HTTPRequest] = []
    var responses: [HTTPResponse]

    init(_ responses: [HTTPResponse] = []) {
        self.responses = responses
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        requests.append(request)
        guard !responses.isEmpty else {
            Issue.record("FakeTransport ran out of responses for \(request.method) \(request.url)")
            throw TaskBackendError.invalidResponse
        }
        return responses.removeFirst()
    }

    static func json(_ body: String, status: Int = 200) -> HTTPResponse {
        HTTPResponse(status: status, body: Data(body.utf8))
    }
}

@MainActor
final class StubTokens: AccessTokenSource {
    var token: String?
    var renewals = 0
    var issued = 0

    init(token: String? = "token-1") {
        self.token = token
    }

    func accessToken() async throws -> String {
        guard let token else { throw TaskBackendError.unauthorized }
        issued += 1
        return token
    }

    func renewAccessToken() async throws -> String {
        renewals += 1
        guard let token else { throw TaskBackendError.unauthorized }
        return token + "-renewed"
    }
}

func requestQuery(_ request: HTTPRequest) -> [String: String] {
    guard let components = URLComponents(string: request.url), let items = components.queryItems else { return [:] }
    var result: [String: String] = [:]
    for item in items { result[item.name] = item.value ?? "" }
    return result
}

func requestPath(_ request: HTTPRequest) -> String {
    URLComponents(string: request.url)?.percentEncodedPath ?? ""
}

func requestJSON(_ request: HTTPRequest) -> [String: Any]? {
    guard let body = request.body else { return nil }
    return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
}

func formFields(_ body: Data?) -> [String: String] {
    guard let body else { return [:] }
    var result: [String: String] = [:]
    let text = String(decoding: body, as: UTF8.self)
    for pair in text.split(separator: "&") {
        let halves = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        let name = String(halves[0]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
        let raw = halves.count > 1 ? String(halves[1]) : ""
        result[name] = raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
    }
    return result
}

extension Calendar {
    static var shanghai: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    static var losAngeles: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }
}
