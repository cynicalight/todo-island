import Foundation

// MARK: - Wire models

/// https://developers.google.com/workspace/tasks/reference/rest/v1/tasklists
public struct GoogleTaskList: Decodable, Equatable, Sendable {
    public let id: String
    public let title: String?

    public var displayTitle: String { title ?? "" }
}

/// https://developers.google.com/workspace/tasks/reference/rest/v1/tasks
public struct GoogleTask: Decodable, Equatable, Sendable {
    public let id: String
    public let title: String?
    public let notes: String?
    /// `needsAction` or `completed`.
    public let status: String?
    /// RFC 3339 date, always midnight UTC: the API has no due time.
    public let due: String?
    public let completed: String?
    public let deleted: Bool?
    public let hidden: Bool?
    public let updated: String?
    public let parent: String?
}

struct GoogleTaskListsPage: Decodable, Sendable {
    let items: [GoogleTaskList]?
    let nextPageToken: String?
}

struct GoogleTasksPage: Decodable, Sendable {
    let items: [GoogleTask]?
    let nextPageToken: String?
}

/// A `tasks.insert` / `tasks.patch` body. nil fields are left out, so a PATCH only changes what
/// the island edited; an empty `notes` clears them (Google has no null-clears-field rule we rely on).
public struct GoogleTaskWrite: Encodable, Equatable, Sendable {
    public var title: String?
    public var notes: String?
    public var status: String?
    public var due: String?
    /// Sends an explicit `"due": null`, which is the only PATCH body that clears a due date; an
    /// omitted field leaves it alone.
    public var clearsDue: Bool

    public init(
        title: String? = nil, notes: String? = nil, status: String? = nil, due: String? = nil,
        clearsDue: Bool = false
    ) {
        self.title = title
        self.notes = notes
        self.status = status
        self.due = due
        self.clearsDue = clearsDue
    }

    public var isEmpty: Bool { title == nil && notes == nil && status == nil && due == nil && !clearsDue }

    private enum CodingKeys: String, CodingKey {
        case title, notes, status, due
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(notes, forKey: .notes)
        try container.encodeIfPresent(status, forKey: .status)
        if clearsDue {
            try container.encodeNil(forKey: .due)
        } else {
            try container.encodeIfPresent(due, forKey: .due)
        }
    }
}

// MARK: - Dates

public enum GoogleDate {
    /// `2026-12-06T00:00:00.000Z`, with or without fractional seconds.
    public static func parse(_ string: String) -> Date? {
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt).parse(string) {
            return date
        }
        return try? Date.ISO8601FormatStyle(timeZone: .gmt).parse(string)
    }

    public static func rfc3339(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt))
    }

    /// The UTC midnight Google wants for a due date, taken from the *local* day of `date`.
    public static func dueString(forLocalDay date: Date, calendar: Calendar = .current) -> String {
        let local = calendar.dateComponents([.year, .month, .day], from: date)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let midnight = utc.date(from: DateComponents(
            year: local.year, month: local.month, day: local.day, hour: 0, minute: 0, second: 0
        )) ?? date
        return rfc3339(midnight)
    }

    /// A due date as the start of that same day in `calendar`, so date-only comparisons stay local.
    public static func localDay(fromDue string: String, calendar: Calendar = .current) -> Date? {
        guard let parsed = parse(string) else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let day = utc.dateComponents([.year, .month, .day], from: parsed)
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        return local.date(from: DateComponents(year: day.year, month: day.month, day: day.day))
    }
}

// MARK: - Client

/// Google Tasks v1 over an injected transport, with one retry after a 401.
@MainActor
public final class GoogleTasksClient {
    public nonisolated static let defaultBase = "https://tasks.googleapis.com/tasks/v1"

    private let transport: any HTTPTransport
    private let tokens: any AccessTokenSource
    private let base: String

    public init(
        transport: any HTTPTransport,
        tokens: any AccessTokenSource,
        base: String = GoogleTasksClient.defaultBase
    ) {
        self.transport = transport
        self.tokens = tokens
        self.base = base
    }

    public func taskLists() async throws -> [GoogleTaskList] {
        var lists: [GoogleTaskList] = []
        var pageToken: String?
        repeat {
            var query = [URLQueryItem(name: "maxResults", value: "1000")]
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page: GoogleTaskListsPage = try await get("users/@me/lists", query: query)
            lists += page.items ?? []
            pageToken = page.nextPageToken
        } while pageToken.map({ !$0.isEmpty }) ?? false
        return lists
    }

    /// Incomplete tasks of one list. `showHidden` stays off: hidden tasks are completed ones the
    /// first-party clients have already archived.
    public func tasks(listID: String, updatedMin: Date? = nil) async throws -> [GoogleTask] {
        var tasks: [GoogleTask] = []
        var pageToken: String?
        repeat {
            var query = [
                URLQueryItem(name: "showCompleted", value: "false"),
                URLQueryItem(name: "showHidden", value: "false"),
                URLQueryItem(name: "maxResults", value: "100"),
            ]
            if let updatedMin { query.append(URLQueryItem(name: "updatedMin", value: GoogleDate.rfc3339(updatedMin))) }
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page: GoogleTasksPage = try await get("lists/\(Self.segment(listID))/tasks", query: query)
            tasks += page.items ?? []
            pageToken = page.nextPageToken
        } while pageToken.map({ !$0.isEmpty }) ?? false
        return tasks
    }

    public func insert(listID: String, _ write: GoogleTaskWrite) async throws -> GoogleTask {
        let body = try encode(write)
        let data = try await send(
            "POST", path: "lists/\(Self.segment(listID))/tasks", body: body,
            contentType: "application/json; charset=UTF-8"
        )
        return try decode(GoogleTask.self, from: data)
    }

    public func patch(listID: String, taskID: String, _ write: GoogleTaskWrite) async throws -> GoogleTask {
        guard !write.isEmpty else { throw TaskBackendError.emptyEdit }
        let body = try encode(write)
        let data = try await send(
            "PATCH", path: "lists/\(Self.segment(listID))/tasks/\(Self.segment(taskID))", body: body,
            contentType: "application/json; charset=UTF-8"
        )
        return try decode(GoogleTask.self, from: data)
    }

    public func delete(listID: String, taskID: String) async throws {
        _ = try await send("DELETE", path: "lists/\(Self.segment(listID))/tasks/\(Self.segment(taskID))")
    }

    // MARK: Requests

    private func get<Value: Decodable>(_ path: String, query: [URLQueryItem]) async throws -> Value {
        let data = try await send("GET", path: path, query: query)
        return try decode(Value.self, from: data)
    }

    private func send(
        _ method: String, path: String, query: [URLQueryItem] = [], body: Data? = nil, contentType: String? = nil
    ) async throws -> Data {
        var token = try await tokens.accessToken()
        var response = try await exchange(method, path: path, query: query, body: body, contentType: contentType, token: token)
        if response.status == 401 {
            token = try await tokens.renewAccessToken()
            response = try await exchange(method, path: path, query: query, body: body, contentType: contentType, token: token)
            if response.status == 401 { throw TaskBackendError.unauthorized }
        }
        guard (200..<300).contains(response.status) else {
            throw TaskBackendError.http(response.status, Self.message(in: response.body) ?? "")
        }
        return response.body
    }

    private func exchange(
        _ method: String, path: String, query: [URLQueryItem], body: Data?, contentType: String?, token: String
    ) async throws -> HTTPResponse {
        var headers = ["Authorization": "Bearer \(token)", "Accept": "application/json"]
        if let contentType { headers["Content-Type"] = contentType }
        return try await transport.send(HTTPRequest(method: method, url: url(path, query), headers: headers, body: body))
    }

    private func url(_ path: String, _ query: [URLQueryItem]) -> String {
        var components = URLComponents(string: base) ?? URLComponents()
        components.percentEncodedPath += "/" + path
        components.queryItems = query.isEmpty ? nil : query
        return components.string ?? base
    }

    private func encode<Value: Encodable>(_ value: Value) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        do { return try encoder.encode(value) } catch { throw TaskBackendError.invalidResponse }
    }

    private func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw TaskBackendError.invalidResponse }
    }

    /// `error.message` from a Google error envelope, if there is one.
    static func message(in body: Data) -> String? {
        struct Envelope: Decodable {
            struct Body: Decodable { let message: String? }
            let error: Body?
        }
        return (try? JSONDecoder().decode(Envelope.self, from: body))?.error?.message
    }

    /// Percent-encodes one path segment (task list and task ids are base64url, but be strict).
    static func segment(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

/// Google task ids are only unique inside a list, so the island's task id carries both.
public enum GoogleTaskRef {
    public static func id(listID: String, taskID: String) -> String { "\(listID):\(taskID)" }

    public static func split(_ id: String) throws -> (listID: String, taskID: String) {
        guard let separator = id.firstIndex(of: ":"), separator > id.startIndex else {
            throw TaskBackendError.malformedID(id)
        }
        let taskID = String(id[id.index(after: separator)...])
        guard !taskID.isEmpty else { throw TaskBackendError.malformedID(id) }
        return (String(id[..<separator]), taskID)
    }
}
