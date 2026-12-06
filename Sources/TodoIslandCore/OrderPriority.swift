/// EventKit has no order field, so the island's drag order is written into the only writable,
/// order-like field reminders have: `priority` (0 = none … 9). Rank 0 becomes 1, and everything
/// from rank 8 on shares 9, so a long list loses its tail order on the Reminders side.
public enum OrderPriority {
    public static func priority(forRank rank: Int) -> Int {
        min(max(rank + 1, 1), 9)
    }

    /// Priorities to write for `count` visible items, in display order.
    public static func priorities(_ count: Int) -> [Int] {
        (0..<max(count, 0)).map(priority(forRank:))
    }
}
