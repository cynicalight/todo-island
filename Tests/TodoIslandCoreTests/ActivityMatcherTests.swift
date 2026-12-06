import Testing
@testable import TodoIslandCore

struct ActivityMatcherTests {
    private let candidates = [
        ActivityMatcher.Candidate(id: "report", title: "写周报"),
        ActivityMatcher.Candidate(id: "mail", title: "回复导师邮件"),
        ActivityMatcher.Candidate(id: "paper", title: "Review transformer paper"),
        ActivityMatcher.Candidate(id: "gym", title: "Gym"),
    ]

    @Test func chineseTitleMatchesWindowTitle() {
        #expect(ActivityMatcher.bestMatch(context: "周报-1128.md — Obsidian", candidates: candidates) == "report")
    }

    @Test func englishTokensMatchCaseInsensitively() {
        let context = "Attention Is All You Need (Transformer) - Paper.pdf - Preview"
        #expect(ActivityMatcher.bestMatch(context: context, candidates: candidates) == "paper")
    }

    @Test func cjkTokenFoundInsideLongOCRText() {
        let ocr = "收件箱\n张老师：关于下周组会的邮件请尽快回复\n草稿"
        #expect(ActivityMatcher.bestMatch(context: ocr, candidates: candidates) == "mail")
    }

    @Test func unrelatedContextHasNoMatch() {
        #expect(ActivityMatcher.bestMatch(context: "YouTube - Music", candidates: candidates) == nil)
        #expect(ActivityMatcher.bestMatch(context: "", candidates: candidates) == nil)
    }

    @Test func latinTitlesNeedWordBoundaries() {
        #expect(ActivityMatcher.bestMatch(context: "Gymnastics schedule", candidates: candidates) == nil)
        #expect(ActivityMatcher.bestMatch(context: "Gym - Calendar", candidates: candidates) == "gym")
    }
}
