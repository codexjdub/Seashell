import Testing
@testable import SeashellCore

struct NoteGlanceTests {
    @Test func peekJoinsTheLinesAfterTheTitle() {
        #expect(NoteGlance(text: "Groceries\nMilk\nEggs\nBread").peek == "Milk, Eggs, Bread")
    }

    @Test func peekSkipsBlankLines() {
        #expect(NoteGlance(text: "\n\nGroceries\n\nMilk\n   \nEggs\n").peek == "Milk, Eggs")
    }

    @Test func peekLeavesOutMarks() {
        let text = "# Trip\n- [ ] **Book** the ferry\n- [x] bikes\n1. sunscreen\n## Day one\n`8:40` ~~or 9~~"
        #expect(NoteGlance(text: text).peek == "Book the ferry, bikes, sunscreen, Day one, 8:40 or 9")
    }

    @Test func peekLeavesOutHighlightAndQuoteMarks() {
        #expect(NoteGlance(text: "Trip\n> Bring the camera\nBook the ==cabin==").peek == "Bring the camera, Book the cabin")
    }

    @Test func aLineEndingInPunctuationNeedsNoComma() {
        #expect(NoteGlance(text: "Plan\nFerry at 8:40.\nBring bikes!\nLunch by the harbor").peek
            == "Ferry at 8:40. Bring bikes! Lunch by the harbor")
    }

    @Test func noPeekWithoutMoreThanATitle() {
        #expect(NoteGlance(text: "Groceries").peek == "")
        #expect(NoteGlance(text: "Groceries\n\n- \n").peek == "")
        #expect(NoteGlance(text: "").peek == "")
    }

    @Test func aLongNoteStopsOnceThePeekIsFull() {
        let lines = (1...500).map { "Line number \($0)" }
        let peek = NoteGlance(text: "Long\n" + lines.joined(separator: "\n")).peek
        #expect(peek.hasPrefix("Line number 1, Line number 2"))
        #expect(peek.count >= NoteGlance.peekLength)
        #expect(peek.count < NoteGlance.peekLength + 20)
    }

    @Test func countsToDos() {
        let glance = NoteGlance(text: "Groceries\n- [x] milk\n- [ ] eggs\n\t- [X] bread\nnot - [ ] one")
        #expect(glance.done == 2)
        #expect(glance.total == 3)
    }

    @Test func noToDos() {
        let glance = NoteGlance(text: "Groceries\n- milk")
        #expect(glance.done == 0)
        #expect(glance.total == 0)
    }

    @Test func aToDoTitleCountsToo() {
        let glance = NoteGlance(text: "- [ ] call the ferry")
        #expect(glance.total == 1)
        #expect(glance.peek == "")
    }
}

struct NoteTipsTests {
    @Test func startsWithTheFirst() {
        #expect(NoteTips().current == "- [ ] makes a to-do")
    }

    @Test func goesThroughThemInOrder() {
        var tips = NoteTips()
        var seen = [tips.current]
        for _ in 1..<NoteTips.all.count {
            tips.advance()
            seen.append(tips.current)
        }
        #expect(seen == NoteTips.all)
    }

    @Test func startsOverAfterTheLast() {
        var tips = NoteTips()
        for _ in NoteTips.all { tips.advance() }
        #expect(tips.current == NoteTips.all[0])
    }
}
