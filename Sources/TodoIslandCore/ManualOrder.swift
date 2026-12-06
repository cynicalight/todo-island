/// User-defined item order. EventKit doesn't expose the Reminders app's manual order,
/// so the island keeps its own list of IDs.
public enum ManualOrder {
    /// Items in `order` come first in that order; the rest keep their incoming (default) order after them.
    public static func apply<T>(_ order: [String], to items: [T], id: (T) -> String) -> [T] {
        guard !order.isEmpty else { return items }
        var rank: [String: Int] = [:]
        for (index, key) in order.enumerated() where rank[key] == nil { rank[key] = index }
        return items.enumerated()
            .sorted { lhs, rhs in
                let l = rank[id(lhs.element)] ?? order.count + lhs.offset
                let r = rank[id(rhs.element)] ?? order.count + rhs.offset
                return l < r
            }
            .map(\.element)
    }

    /// New stored order after the user arranged the visible items as `visible`.
    /// IDs not currently visible (other scopes / hidden lists) keep their relative order after them.
    public static func merge(visible: [String], into order: [String]) -> [String] {
        let shown = Set(visible)
        return visible + order.filter { !shown.contains($0) }
    }
}
