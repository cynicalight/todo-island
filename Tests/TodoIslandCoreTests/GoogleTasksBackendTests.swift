import Foundation
import Testing
@testable import TodoIslandCore

@MainActor
struct GoogleTasksBackendTests {
    private let listJSON = #"{"items":[{"id":"L1","title":"我的待办"},{"id":"L2","title":"工作"}]}"#
    private let firstListJSON = """
        {"items":[
          {"id":"T1","title":"写测试","notes":"#ongoing\\n细节","status":"needsAction",
           "due":"2026-12-07T00:00:00.000Z","updated":"2026-12-05T10:00:00.000Z"},
          {"id":"T2","title":"已完成","status":"completed"},
          {"id":"T3","title":"已删除","status":"needsAction","deleted":true},
          {"id":"T4","title":"隐藏","status":"needsAction","hidden":true},
          {"id":"T5","title":"   ","status":"needsAction"}
        ]}
        """
    private let secondListJSON = #"{"items":[{"id":"T1","title":"另一个 T1","status":"needsAction","notes":""}]}"#

    private func makeBackend(_ transport: FakeTransport, tokens: StubTokens? = nil) -> GoogleTasksBackend {
        GoogleTasksBackend(tokens: tokens ?? StubTokens(), transport: transport, calendar: .shanghai)
    }

    @Test func fetchMapsListsAndSkipsFinishedOrEmptyTasks() async throws {
        let transport = FakeTransport([
            FakeTransport.json(listJSON), FakeTransport.json(firstListJSON), FakeTransport.json(secondListJSON),
        ])
        let backend = makeBackend(transport)
        let fetch = try await backend.fetch(excluding: [], needsLabels: true)

        #expect(fetch.lists.map(\.id) == ["L1", "L2"])
        #expect(fetch.lists.map(\.title) == ["我的待办", "工作"])
        #expect(fetch.lists.allSatisfy { $0.color != nil })
        #expect(fetch.tasks.map(\.id) == ["L1:T1", "L2:T1"])
        #expect(backend.lists.map(\.id) == ["L1", "L2"])

        let first = try #require(fetch.tasks.first)
        #expect(first.title == "写测试")
        #expect(first.notes == "#ongoing\n细节")
        #expect(first.listID == "L1")
        #expect(first.listTitle == "我的待办")
        #expect(first.priority == 0)
        #expect(!first.dueHasTime)
        #expect(first.labels.isEmpty)
        #expect(first.created == GoogleDate.parse("2026-12-05T10:00:00.000Z"))
        let due = try #require(first.due)
        #expect(Calendar.shanghai.dateComponents([.year, .month, .day], from: due) == DateComponents(
            year: 2026, month: 12, day: 7
        ))

        // Same task id in another list stays a different island item, with "" notes read as none.
        #expect(fetch.tasks[1].listTitle == "工作")
        #expect(fetch.tasks[1].notes == nil)
    }

    @Test func excludedListsAreNotFetched() async throws {
        let transport = FakeTransport([
            FakeTransport.json(listJSON), FakeTransport.json(firstListJSON),
        ])
        let fetch = try await makeBackend(transport).fetch(excluding: ["L2"], needsLabels: true)

        #expect(fetch.lists.map(\.id) == ["L1", "L2"])
        #expect(fetch.tasks.map(\.id) == ["L1:T1"])
        #expect(transport.requests.count == 2)
        #expect(requestPath(transport.requests[1]) == "/tasks/v1/lists/L1/tasks")
    }

    @Test func fetchSurfacesHttpErrors() async throws {
        let transport = FakeTransport([
            FakeTransport.json(#"{"error":{"message":"backend down"}}"#, status: 500),
        ])
        do {
            _ = try await makeBackend(transport).fetch(excluding: [], needsLabels: true)
            Issue.record("expected an http error")
        } catch {
            #expect(error as? TaskBackendError == .http(500, "backend down"))
        }
    }

    @Test func completePatchesTheStatus() async throws {
        let transport = FakeTransport([
            FakeTransport.json(listJSON), FakeTransport.json(firstListJSON), FakeTransport.json(secondListJSON),
            FakeTransport.json(#"{"id":"T1","status":"completed"}"#),
        ])
        let backend = makeBackend(transport)
        _ = try await backend.fetch(excluding: [], needsLabels: true)
        try await backend.complete(id: "L1:T1")

        let request = transport.requests.last!
        #expect(request.method == "PATCH")
        #expect(requestPath(request) == "/tasks/v1/lists/L1/tasks/T1")
        #expect(requestJSON(request) as? [String: String] == ["status": "completed"])
    }

    @Test func editPatchesOnlyWhatChanged() async throws {
        let transport = FakeTransport([
            FakeTransport.json(listJSON), FakeTransport.json(firstListJSON), FakeTransport.json(secondListJSON),
            FakeTransport.json(#"{"id":"T1"}"#),
            FakeTransport.json(#"{"id":"T1"}"#),
        ])
        let backend = makeBackend(transport)
        _ = try await backend.fetch(excluding: [], needsLabels: true)

        try await backend.edit(id: "L1:T1", title: "新标题", notes: nil)
        #expect(requestJSON(transport.requests[3]) as? [String: String] == ["title": "新标题"])

        try await backend.edit(id: "L1:T1", title: nil, notes: "")
        #expect(requestJSON(transport.requests[4]) as? [String: String] == ["notes": ""])
    }

    @Test func editWithoutChangesSendsNothing() async throws {
        let transport = FakeTransport([FakeTransport.json(listJSON), FakeTransport.json(firstListJSON), FakeTransport.json(secondListJSON)])
        let backend = makeBackend(transport)
        _ = try await backend.fetch(excluding: [], needsLabels: true)
        let before = transport.requests.count

        try await backend.edit(id: "L1:T1", title: nil, notes: nil)
        #expect(transport.requests.count == before)
    }

    @Test func setDuePatchesTheLocalDay() async throws {
        let transport = FakeTransport([
            FakeTransport.json(listJSON), FakeTransport.json(firstListJSON), FakeTransport.json(secondListJSON),
            FakeTransport.json(#"{"id":"T1"}"#),
        ])
        let backend = makeBackend(transport)
        _ = try await backend.fetch(excluding: [], needsLabels: true)
        let due = Calendar.shanghai.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 9))!

        try await backend.setDue(id: "L1:T1", due: due)

        let request = transport.requests.last!
        #expect(request.method == "PATCH")
        #expect(requestPath(request) == "/tasks/v1/lists/L1/tasks/T1")
        #expect(requestJSON(request)?["due"] as? String == "2027-01-04T00:00:00.000Z")
    }

    @Test func clearingTheDueDateSendsAnExplicitNull() async throws {
        let transport = FakeTransport([
            FakeTransport.json(listJSON), FakeTransport.json(firstListJSON), FakeTransport.json(secondListJSON),
            FakeTransport.json(#"{"id":"T1"}"#),
        ])
        let backend = makeBackend(transport)
        _ = try await backend.fetch(excluding: [], needsLabels: true)

        try await backend.setDue(id: "L1:T1", due: nil)

        let body = requestJSON(transport.requests.last!)!
        #expect(body["due"] is NSNull)
        #expect(body.count == 1)
    }

    @Test func addUsesTheFirstVisibleListAndDueDay() async throws {
        let transport = FakeTransport([
            FakeTransport.json(listJSON), FakeTransport.json(firstListJSON), FakeTransport.json(secondListJSON),
            FakeTransport.json(#"{"id":"T9","title":"新任务"}"#),
        ])
        let backend = makeBackend(transport)
        _ = try await backend.fetch(excluding: [], needsLabels: true)
        let due = Calendar.shanghai.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 9))!

        let id = try await backend.add(title: "新任务", due: due)
        #expect(id == "L1:T9")

        let request = transport.requests.last!
        #expect(request.method == "POST")
        #expect(requestPath(request) == "/tasks/v1/lists/L1/tasks")
        let body = requestJSON(request)
        #expect(body?["title"] as? String == "新任务")
        #expect(body?["due"] as? String == "2026-12-07T00:00:00.000Z")
    }

    @Test func addSkipsTheDueDateInTheEverythingScope() async throws {
        let transport = FakeTransport([
            FakeTransport.json(listJSON), FakeTransport.json(firstListJSON), FakeTransport.json(secondListJSON),
            FakeTransport.json(#"{"id":"T9"}"#),
        ])
        let backend = makeBackend(transport)
        _ = try await backend.fetch(excluding: [], needsLabels: true)

        try await backend.add(title: "无日期", due: nil)
        #expect(requestJSON(transport.requests.last!)?["due"] == nil)
    }

    @Test func addFollowsTheVisibleSelection() async throws {
        let transport = FakeTransport([
            FakeTransport.json(listJSON), FakeTransport.json(firstListJSON),
            FakeTransport.json(#"{"id":"T9"}"#),
        ])
        let backend = makeBackend(transport)
        _ = try await backend.fetch(excluding: ["L1"], needsLabels: true)

        try await backend.add(title: "x", due: nil)
        #expect(requestPath(transport.requests.last!) == "/tasks/v1/lists/L2/tasks")
    }

    @Test func addWithoutListsFails() async throws {
        let transport = FakeTransport()
        do {
            try await makeBackend(transport).add(title: "x", due: nil)
            Issue.record("expected noTaskList")
        } catch {
            #expect(error as? TaskBackendError == .noTaskList)
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func exposesExpectedBackendMetadata() {
        let backend = makeBackend(FakeTransport())
        #expect(backend.notice == nil)
        #expect(backend.kind == .googleTasks)
    }

    @Test func accessFollowsTheTokenSource() async throws {
        let withoutToken = makeBackend(FakeTransport(), tokens: StubTokens(token: nil))
        #expect(try await withoutToken.start() == .denied)

        let withToken = makeBackend(FakeTransport(), tokens: StubTokens())
        #expect(try await withToken.start() == .granted)
    }
}

struct ListColorTests {
    @Test func hsbProducesPureColors() {
        let red = ListColor.hsb(hue: 0, saturation: 1, value: 1)
        #expect(red.red == 1)
        #expect(red.green == 0)
        #expect(red.blue == 0)
        #expect(red.alpha == 1)

        let green = ListColor.hsb(hue: 1.0 / 3, saturation: 1, value: 1)
        #expect(abs(green.red) < 0.0001)
        #expect(green.green == 1)
        #expect(abs(green.blue) < 0.0001)
    }

    @Test func hashedColorsAreStableAndInRange() {
        let first = ListColor.hashed("inbox-123")
        #expect(first == ListColor.hashed("inbox-123"))
        #expect(first != ListColor.hashed("work-456"))
        for component in [first.red, first.green, first.blue] {
            #expect(component >= 0 && component <= 1)
        }
        #expect(first.alpha == 1)
    }
}
