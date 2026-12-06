import Testing
@testable import TodoIslandCore

struct OrderPriorityTests {
    @Test func ranksMapToOneUpToNine() {
        #expect(OrderPriority.priorities(3) == [1, 2, 3])
        #expect(OrderPriority.priorities(9) == [1, 2, 3, 4, 5, 6, 7, 8, 9])
    }

    @Test func emptyAndSingle() {
        #expect(OrderPriority.priorities(0) == [])
        #expect(OrderPriority.priorities(1) == [1])
    }

    @Test func itemsPastTheNinthShareNine() {
        #expect(OrderPriority.priorities(13) == [1, 2, 3, 4, 5, 6, 7, 8, 9, 9, 9, 9, 9])
    }

    @Test func neverDecreasingAndInsideRange() {
        for count in 0...40 {
            let values = OrderPriority.priorities(count)
            #expect(values.count == count)
            #expect(values.allSatisfy { (1...9).contains($0) })
            #expect(zip(values, values.dropFirst()).allSatisfy { $0 <= $1 })
        }
    }

    @Test func singleRankClamps() {
        #expect(OrderPriority.priority(forRank: -3) == 1)
        #expect(OrderPriority.priority(forRank: 0) == 1)
        #expect(OrderPriority.priority(forRank: 8) == 9)
        #expect(OrderPriority.priority(forRank: 99) == 9)
    }
}
