import Foundation
import Testing
@testable import MarkVaultCore

private let deckSource = """
---
theme: midnight
---
# Intro

Welcome.

---

## Second

- point

Note: old notes
second line

---

## Third
"""

@Test func addsNotesToASlideWithoutThem() {
    let updated = Presentation.settingNotes("Say hello first.", forSlide: 0, in: deckSource)
    let deck = Presentation.deck(from: updated)
    #expect(deck.map(\.notes) == ["Say hello first.", "old notes\nsecond line", ""])
    #expect(deck[0].content == "# Intro\n\nWelcome.")
    #expect(updated.contains("Welcome.\n\nNote: Say hello first.\n\n---"))
    #expect(Presentation.slides(from: updated).count == 3)
}

@Test func replacesAndRemovesExistingNotes() {
    let replaced = Presentation.settingNotes("New notes\nwith two lines", forSlide: 1, in: deckSource)
    #expect(Presentation.deck(from: replaced)[1].notes == "New notes\nwith two lines")
    #expect(!replaced.contains("old notes"))
    let removed = Presentation.settingNotes("  ", forSlide: 1, in: deckSource)
    #expect(Presentation.deck(from: removed)[1].notes.isEmpty)
    #expect(removed.contains("- point\n\n---\n\n## Third"))
    // Removing what was added gives back the original.
    let roundTrip = Presentation.settingNotes("", forSlide: 0, in: Presentation.settingNotes("x", forSlide: 0, in: deckSource))
    #expect(roundTrip == deckSource)
}

@Test func notesOnTheLastSlideAndLineEndingsArePreserved() {
    let crlf = deckSource.replacingOccurrences(of: "\n", with: "\r\n")
    let updated = Presentation.settingNotes("Thanks!", forSlide: 2, in: crlf)
    #expect(Presentation.deck(from: updated)[2].notes == "Thanks!")
    #expect(!updated.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
    #expect(updated.hasSuffix("## Third\r\n\r\nNote: Thanks!"))
    // Unknown slide index: nothing changes.
    #expect(Presentation.settingNotes("x", forSlide: 9, in: deckSource) == deckSource)
}

@Test func notesThatLookLikeSlideBreaksAreEscapedAndReadBackIntact() {
    let tricky = "first\n\n---\n# not a heading\n```\nlast"
    let updated = Presentation.settingNotes(tricky, forSlide: 0, in: deckSource)
    let deck = Presentation.deck(from: updated)
    #expect(deck.count == 3)
    #expect(deck[0].notes == tricky)
    #expect(deck[0].content == "# Intro\n\nWelcome.")
}

@Test func headingSplitDecksAndPersianNotes() {
    let source = "# یک\n\nمتن اول\n\n# دو\n\nمتن دوم\n"
    let updated = Presentation.settingNotes("یادداشت ارائه", forSlide: 1, in: source)
    #expect(updated == "# یک\n\nمتن اول\n\n# دو\n\nمتن دوم\n\nNote: یادداشت ارائه\n")
    #expect(Presentation.deck(from: updated).map(\.notes) == ["", "یادداشت ارائه"])
}
