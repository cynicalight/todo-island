import Darwin
import Foundation

public enum GoogleAuthError: LocalizedError, Equatable {
    case socket(String)
    case timeout
    case badRequest

    public var errorDescription: String? {
        switch self {
        case let .socket(reason): "无法在本机打开授权回调端口：\(reason)"
        case .timeout: "等待 Google 授权超时"
        case .badRequest: "授权回调无法解析"
        }
    }
}

/// Google only accepts loopback redirects for Desktop-app OAuth clients, so the sign-in waits for
/// the browser on 127.0.0.1:<random port> instead of a custom URL scheme.
///
/// Blocks in a detached thread while waiting, which is why it isn't `@MainActor`.
public final class LoopbackServer: @unchecked Sendable {
    private let listener: Int32
    public let port: UInt16

    public init() throws {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw GoogleAuthError.socket(Self.errnoText()) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, Darwin.listen(descriptor, 4) == 0 else {
            let reason = Self.errnoText()
            close(descriptor)
            throw GoogleAuthError.socket(reason)
        }

        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        guard named == 0 else {
            let reason = Self.errnoText()
            close(descriptor)
            throw GoogleAuthError.socket(reason)
        }
        listener = descriptor
        port = UInt16(bigEndian: actual.sin_port)
    }

    public var redirectURI: String { "http://127.0.0.1:\(port)" }

    public func stop() {
        shutdown(listener, SHUT_RDWR)
        close(listener)
    }

    /// Waits for the redirect request; returns its query parameters.
    public func waitForCallback(timeout: TimeInterval) async throws -> [String: String] {
        let listener = listener
        return try await withCheckedThrowingContinuation { continuation in
            Task.detached(priority: .userInitiated) {
                do {
                    continuation.resume(returning: try Self.acceptCallback(on: listener, timeout: timeout))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: Socket plumbing

    private static func acceptCallback(on listener: Int32, timeout: TimeInterval) throws -> [String: String] {
        let deadline = Date.now.addingTimeInterval(timeout)
        while true {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw GoogleAuthError.timeout }
            var readSet = fd_set()
            memset(&readSet, 0, MemoryLayout<fd_set>.size)
            setBit(listener, in: &readSet)
            var wait = timeval(tv_sec: Int(remaining), tv_usec: 0)
            let ready = select(listener + 1, &readSet, nil, nil, &wait)
            if ready == 0 { throw GoogleAuthError.timeout }
            if ready < 0 {
                if errno == EINTR { continue }
                throw GoogleAuthError.socket(errnoText())
            }

            let client = accept(listener, nil, nil)
            guard client >= 0 else { continue }
            defer { close(client) }
            var buffer = [UInt8](repeating: 0, count: 8192)
            let count = read(client, &buffer, buffer.count)
            guard count > 0, let text = String(bytes: buffer[0..<Int(count)], encoding: .utf8) else {
                continue
            }
            let requestLine = text.split(separator: "\r\n").first.map(String.init) ?? ""
            let query = GoogleRedirect.query(fromRequestLine: requestLine) ?? [:]
            let succeeded = query["error"] == nil && query["code"] != nil
            respond(client, message: succeeded ? donePage : errorPage)
            if query["code"] != nil || query["error"] != nil { return query }
            // Anything else (favicon and friends) is answered and skipped.
        }
    }

    private static func setBit(_ descriptor: Int32, in set: inout fd_set) {
        let index = Int(descriptor) >> 5
        withUnsafeMutablePointer(to: &set) { pointer in
            pointer.withMemoryRebound(to: Int32.self, capacity: 32) { bits in
                bits[index] |= Int32(1) << (descriptor & 31)
            }
        }
    }

    private static func respond(_ client: Int32, message: String) {
        let body = "<!doctype html><meta charset=utf-8><title>TodoIsland</title>"
            + "<body style=\"font:16px -apple-system,system-ui;padding:3em;text-align:center\">\(message)</body>"
        let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n"
            + "Content-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
        _ = (head + body).withCString { write(client, $0, strlen($0)) }
    }

    private static let donePage = "TodoIsland 已连接 Google Tasks，可以关闭这个页面。"
    private static let errorPage = "授权没有完成，回到 TodoIsland 重试。"

    private static func errnoText() -> String { String(cString: strerror(errno)) }
}
