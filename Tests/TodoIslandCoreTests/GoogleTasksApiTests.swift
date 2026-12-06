import Foundation
import Testing
@testable import TodoIslandCore

@MainActor
struct GoogleTasksApiTests {
    private func client(_ transport: FakeTransport, tokens: StubTokens? = nil) -> GoogleTasksClient {
        GoogleTasksClient(transport: transport, tokens: tokens ?? StubTokens(), base: "https://example.test/tasks/v1")
    }

    @Test func taskListsPagesThroughResults() async throws {
        let transport = FakeTransport([
            FakeTransport.json(#"{"items":[{"id":"L1","title":"我的待办"}],"nextPageToken":"p2"}"#),
            FakeTransport.json(#"{"items":[{"id":"L2","title":"工作"}]}"#),
        ])
        let lists = try await client(transport).taskLists()

        #expect(lists.map(\.id) == ["L1", "L2"])
        #expect(lists.map(\.displayTitle) == ["我的待办", "工作"])
        #expect(transport.requests.count == 2)
        #expect(requestPath(transport.requests[0]) == "/tasks/v1/users/@me/lists")
        #expect(requestQuery(transport.requests[0])["maxResults"] == "1000")
        #expect(requestQuery(transport.requests[1])["pageToken"] == "p2")
        #expect(transport.requests[0].headers["Authorization"] == "Bearer token-1")
        #expect(transport.requests[0].headers["Accept"] == "application/json")
    }

    @Test func tasksAskForIncompleteOnlyAndPage() async throws {
        let transport = FakeTransport([
            FakeTransport.json(#"{"items":[{"id":"T1","title":"a"}],"nextPageToken":"p2"}"#),
            FakeTransport.json(#"{"items":[{"id":"T2","title":"b"}]}"#),
        ])
        let tasks = try await client(transport).tasks(listID: "L1")

        #expect(tasks.map(\.id) == ["T1", "T2"])
        #expect(requestPath(transport.requests[0]) == "/tasks/v1/lists/L1/tasks")
        let query = requestQuery(transport.requests[0])
        #expect(query["showCompleted"] == "false")
        #expect(query["showHidden"] == "false")
        #expect(query["maxResults"] == "100")
        #expect(query["updatedMin"] == nil)
        #expect(query["pageToken"] == nil)
        #expect(requestQuery(transport.requests[1])["pageToken"] == "p2")
    }

    @Test func incrementalFetchSendsUpdatedMin() async throws {
        let transport = FakeTransport([FakeTransport.json(#"{"items":[]}"#)])
        try await client(transport).tasks(listID: "L1", updatedMin: GoogleDate.parse("2026-12-06T08:30:00.000Z"))

        #expect(requestQuery(transport.requests[0])["updatedMin"] == "2026-12-06T08:30:00.000Z")
    }

    @Test func idsArePercentEncodedInThePath() async throws {
        let transport = FakeTransport([FakeTransport.json(#"{"items":[]}"#)])
        try await client(transport).tasks(listID: "a b/c")

        #expect(requestPath(transport.requests[0]) == "/tasks/v1/lists/a%20b%2Fc/tasks")
    }

    @Test func expiredTokenIsRenewedOnceAndRetried() async throws {
        let tokens = StubTokens()
        let transport = FakeTransport([
            FakeTransport.json(#"{"error":{"code":401,"message":"Invalid Credentials"}}"#, status: 401),
            FakeTransport.json(#"{"items":[{"id":"L1","title":"收件箱"}]}"#),
        ])
        let lists = try await client(transport, tokens: tokens).taskLists()

        #expect(lists.map(\.id) == ["L1"])
        #expect(tokens.renewals == 1)
        #expect(transport.requests.count == 2)
        #expect(transport.requests[0].headers["Authorization"] == "Bearer token-1")
        #expect(transport.requests[1].headers["Authorization"] == "Bearer token-1-renewed")
    }

    @Test func repeatedUnauthorizedBecomesAuthError() async throws {
        let tokens = StubTokens()
        let transport = FakeTransport([FakeTransport.json("{}", status: 401), FakeTransport.json("{}", status: 401)])
        do {
            _ = try await client(transport, tokens: tokens).taskLists()
            Issue.record("expected unauthorized")
        } catch {
            #expect(error as? TaskBackendError == .unauthorized)
        }
        #expect(tokens.renewals == 1)
    }

    @Test func httpErrorCarriesTheGoogleMessage() async throws {
        let transport = FakeTransport([
            FakeTransport.json(#"{"error":{"code":403,"message":"Quota exceeded"}}"#, status: 403),
        ])
        do {
            _ = try await client(transport).taskLists()
            Issue.record("expected an http error")
        } catch {
            #expect(error as? TaskBackendError == .http(403, "Quota exceeded"))
        }
    }

    @Test func httpErrorWithoutAMessageKeepsTheStatus() async throws {
        let transport = FakeTransport([HTTPResponse(status: 500, body: Data("oops".utf8))])
        do {
            _ = try await client(transport).taskLists()
            Issue.record("expected an http error")
        } catch {
            #expect(error as? TaskBackendError == .http(500, ""))
        }
    }

    @Test func undecodableBodyIsReported() async throws {
        let transport = FakeTransport([FakeTransport.json(#"{"items":"not an array"}"#)])
        do {
            _ = try await client(transport).taskLists()
            Issue.record("expected invalidResponse")
        } catch {
            #expect(error as? TaskBackendError == .invalidResponse)
        }
    }

    @Test func insertSendsTitleAndDue() async throws {
        let transport = FakeTransport([FakeTransport.json(#"{"id":"T9","title":"新任务"}"#)])
        _ = try await client(transport).insert(
            listID: "L1", GoogleTaskWrite(title: "新任务", due: "2026-12-07T00:00:00.000Z")
        )

        let request = transport.requests[0]
        #expect(request.method == "POST")
        #expect(requestPath(request) == "/tasks/v1/lists/L1/tasks")
        #expect(request.headers["Content-Type"] == "application/json; charset=UTF-8")
        let body = requestJSON(request)
        #expect(body?["title"] as? String == "新任务")
        #expect(body?["due"] as? String == "2026-12-07T00:00:00.000Z")
        #expect(body?["notes"] == nil)
    }

    @Test func patchSendsOnlyTheEditedFields() async throws {
        let transport = FakeTransport([FakeTransport.json(#"{"id":"T1","title":"改过"}"#)])
        _ = try await client(transport).patch(
            listID: "L1", taskID: "T1", GoogleTaskWrite(title: "改过", notes: "")
        )

        let request = transport.requests[0]
        #expect(request.method == "PATCH")
        #expect(requestPath(request) == "/tasks/v1/lists/L1/tasks/T1")
        let body = requestJSON(request)
        #expect(body?["title"] as? String == "改过")
        #expect(body?["notes"] as? String == "")
        #expect(body?["status"] == nil)
        #expect(body?.keys.count == 2)
    }

    @Test func patchingNothingThrows() async throws {
        let transport = FakeTransport()
        do {
            _ = try await client(transport).patch(listID: "L1", taskID: "T1", GoogleTaskWrite())
            Issue.record("expected emptyEdit")
        } catch {
            #expect(error as? TaskBackendError == .emptyEdit)
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func deleteUsesTheTaskPath() async throws {
        let transport = FakeTransport([HTTPResponse(status: 204, body: Data())])
        try await client(transport).delete(listID: "L1", taskID: "T1")

        #expect(transport.requests[0].method == "DELETE")
        #expect(requestPath(transport.requests[0]) == "/tasks/v1/lists/L1/tasks/T1")
    }

    // MARK: Dates and ids

    @Test func dueDatesRoundTripThroughLocalDays() throws {
        let shanghai = Calendar.shanghai
        let afternoon = try #require(shanghai.date(from: DateComponents(
            year: 2026, month: 12, day: 6, hour: 15, minute: 30
        )))
        #expect(GoogleDate.dueString(forLocalDay: afternoon, calendar: shanghai) == "2026-12-06T00:00:00.000Z")

        let back = try #require(GoogleDate.localDay(fromDue: "2026-12-06T00:00:00.000Z", calendar: shanghai))
        #expect(shanghai.dateComponents([.year, .month, .day], from: back) == DateComponents(
            year: 2026, month: 12, day: 6
        ))
        #expect(shanghai.dateComponents([.hour, .minute], from: back) == DateComponents(hour: 0, minute: 0))
    }

    @Test func dueDatesDoNotShiftWestOfGreenwich() throws {
        // The API's due is midnight UTC; taking its UTC day keeps it on the same local day everywhere.
        let losAngeles = Calendar.losAngeles
        let day = try #require(GoogleDate.localDay(fromDue: "2026-12-06T00:00:00.000Z", calendar: losAngeles))
        #expect(losAngeles.dateComponents([.year, .month, .day], from: day) == DateComponents(
            year: 2026, month: 12, day: 6
        ))
        #expect(GoogleDate.dueString(forLocalDay: day, calendar: losAngeles) == "2026-12-06T00:00:00.000Z")
    }

    @Test func timestampsParseWithAndWithoutFractionalSeconds() {
        #expect(GoogleDate.parse("2026-12-05T10:00:00.000Z") != nil)
        #expect(GoogleDate.parse("2026-12-05T10:00:00Z") != nil)
        #expect(GoogleDate.parse("2026-12-05") == nil)
        #expect(GoogleDate.parse("not a date") == nil)
        #expect(
            GoogleDate.parse("2026-12-05T10:00:00.123Z")
                == GoogleDate.parse("2026-12-05T10:00:00.123Z")
        )
    }

    @Test func taskIdsCarryTheirList() throws {
        let id = GoogleTaskRef.id(listID: "L1", taskID: "T1")
        #expect(id == "L1:T1")
        let ref = try GoogleTaskRef.split(id)
        #expect(ref.listID == "L1")
        #expect(ref.taskID == "T1")
    }

    @Test func malformedTaskIdsAreRejected() {
        for id in ["nocolon", ":T1", "L1:"] {
            do {
                _ = try GoogleTaskRef.split(id)
                Issue.record("expected malformedID for \(id)")
            } catch {
                #expect(error as? TaskBackendError == .malformedID(id))
            }
        }
    }
}
