import Testing
@testable import TodoIslandCore

struct ManualOrderTests {
    @Test func savedOrderWinsAndNewItemsFollowInDefaultOrder() {
        let items = ["a", "b", "new1", "c", "new2"]
        #expect(ManualOrder.apply(["c", "a", "b"], to: items, id: { $0 }) == ["c", "a", "b", "new1", "new2"])
    }

    @Test func staleIDsAreIgnored() {
        #expect(ManualOrder.apply(["gone", "b", "a"], to: ["a", "b"], id: { $0 }) == ["b", "a"])
    }

    @Test func mergeKeepsHiddenItems() {
        let merged = ManualOrder.merge(visible: ["b", "a"], into: ["a", "x", "b", "y"])
        #expect(merged == ["b", "a", "x", "y"])
        #expect(ManualOrder.apply(merged, to: ["a", "b", "x"], id: { $0 }) == ["b", "a", "x"])
    }
}
