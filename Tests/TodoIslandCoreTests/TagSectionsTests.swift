import Testing
@testable import TodoIslandCore

struct TagSectionsTests {
    @Test func parseStripsHashesBlanksAndDuplicates() {
        #expect(TagSections.parse(" ongoing, #todo ，, Ongoing\nwait ") == ["ongoing", "todo", "wait"])
        #expect(TagSections.parse("  ,  ") == [])
    }

    @Test func firstMatchingSectionWins() {
        let sections = ["ongoing", "todo"]
        #expect(TagSections.section(for: ["todo", "ongoing"], in: sections) == 0)
        #expect(TagSections.section(for: ["Todo"], in: sections) == 1)
    }

    @Test func untaggedAndUnknownTagsFallToLastSection() {
        #expect(TagSections.section(for: [], in: ["ongoing", "todo"]) == 1)
        #expect(TagSections.section(for: ["check"], in: ["ongoing", "todo"]) == 1)
        #expect(TagSections.section(for: ["check"], in: []) == nil)
    }

    @Test func groupKeepsOrderWithinSections() {
        let items = [("a", ["todo"]), ("b", ["ongoing"]), ("c", []), ("d", ["ongoing"])]
        let groups = TagSections.group(items, sections: ["ongoing", "todo"], tags: { $0.1 }).map { $0.map(\.0) }
        #expect(groups == [["b", "d"], ["a", "c"]])
        #expect(TagSections.group(items, sections: [], tags: { $0.1 }).map { $0.map(\.0) } == [["a", "b", "c", "d"]])
    }
}
