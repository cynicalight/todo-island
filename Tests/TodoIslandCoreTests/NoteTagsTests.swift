import Testing
@testable import TodoIslandCore

struct NoteTagsTests {
    @Test func readsWordStartingTags() {
        #expect(NoteTags.tags(in: "see #ongoing and #进行中\nissue#3 ## # #a-b_c") == ["ongoing", "进行中", "a-b_c"])
        #expect(NoteTags.tags(in: nil) == [])
    }

    @Test func movingIntoSectionPutsMarkerOnFirstLine() {
        #expect(NoteTags.moving(nil, to: "ongoing", sections: ["ongoing", "todo"]) == "#ongoing")
        #expect(NoteTags.moving("买菜清单\n第二行", to: "ongoing", sections: ["ongoing", "todo"]) == "#ongoing\n买菜清单\n第二行")
    }

    @Test func movingReplacesOtherSectionMarkersCaseInsensitively() {
        #expect(NoteTags.moving("#Ongoing\n细节", to: "wait", sections: ["ongoing", "wait", "todo"]) == "#wait\n细节")
        // Markers appended by older builds or typed mid-line are moved to the first line too.
        #expect(NoteTags.moving("细节\n#ongoing", to: "wait", sections: ["ongoing", "wait"]) == "#wait\n细节")
        #expect(NoteTags.moving("先做 #ongoing 这个", to: "todo", sections: ["ongoing", "todo"]) == "#todo\n先做 这个")
    }

    @Test func movingToCatchAllOnlyRemovesMarkers() {
        #expect(NoteTags.moving("#ongoing", to: nil, sections: ["ongoing", "todo"]) == nil)
        #expect(NoteTags.moving("#ongoing\n链接 https://x.y/#ongoing", to: nil, sections: ["ongoing"]) == "链接 https://x.y/#ongoing")
    }

    @Test func unrelatedTagsAndBlankLinesSurvive() {
        #expect(NoteTags.removing(["ongoing"], from: "a\n\nb #check\n#ongoing") == "a\n\nb #check")
        #expect(NoteTags.removing(["ongoing"], from: "#ongoing #check") == "#check")
    }

    @Test func sectionMarkerUsesSectionSpelling() {
        #expect(NoteTags.sectionMarker(in: "#check\n#Ongoing\nx", sections: ["ongoing", "todo"]) == "ongoing")
        #expect(NoteTags.sectionMarker(in: "#check", sections: ["ongoing"]) == nil)
        #expect(NoteTags.sectionMarker(in: nil, sections: ["ongoing"]) == nil)
    }

    @Test func editedBodyKeepsMarkerFirst() {
        #expect(NoteTags.composing(marker: "ongoing", body: "  新备注\n第二行 \n") == "#ongoing\n新备注\n第二行")
        #expect(NoteTags.composing(marker: "ongoing", body: " \n") == "#ongoing")
        #expect(NoteTags.composing(marker: nil, body: "\n") == nil)
    }
}
