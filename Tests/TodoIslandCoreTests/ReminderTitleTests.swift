import Testing
@testable import TodoIslandCore

struct ReminderTitleTests {
    @Test func trimmedEditIsSaved() {
        #expect(ReminderTitle.edited("  买牛奶\n", original: "买面包") == "买牛奶")
    }

    @Test func innerSpacingIsKept() {
        #expect(ReminderTitle.edited("write the  release notes", original: "old") == "write the  release notes")
    }

    @Test func blankEditIsIgnored() {
        #expect(ReminderTitle.edited("", original: "买牛奶") == nil)
        #expect(ReminderTitle.edited("   \n\t", original: "买牛奶") == nil)
    }

    @Test func unchangedEditIsIgnored() {
        #expect(ReminderTitle.edited("买牛奶", original: "买牛奶") == nil)
        #expect(ReminderTitle.edited("  买牛奶 ", original: "买牛奶") == nil)
    }

    @Test func emojiAndCJKSegmentsSurvive() {
        #expect(ReminderTitle.edited("复盘 🚀 周会", original: "周会") == "复盘 🚀 周会")
    }
}
