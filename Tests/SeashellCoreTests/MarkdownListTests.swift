import Foundation
import Testing
@testable import SeashellCore

struct MarkdownListTests {
    private func apply(_ edit: NoteEdit?, to text: String) -> (text: String, selection: NSRange?)? {
        edit.map { ((text as NSString).replacingCharacters(in: $0.range, with: $0.replacement), $0.selection) }
    }

    private func caret(_ location: Int) -> NSRange {
        NSRange(location: location, length: 0)
    }

    // MARK: Return

    @Test func bulletsContinue() {
        let result = apply(MarkdownList.newline(in: "- milk", selection: caret(6)), to: "- milk")
        #expect(result?.text == "- milk\n- ")
        #expect(result?.selection == caret(9))
        #expect(apply(MarkdownList.newline(in: "* eggs", selection: caret(6)), to: "* eggs")?.text == "* eggs\n* ")
        #expect(apply(MarkdownList.newline(in: "\t+ tea", selection: caret(6)), to: "\t+ tea")?.text == "\t+ tea\n\t+ ")
    }

    @Test func numbersCountOn() {
        let result = apply(MarkdownList.newline(in: "3. milk", selection: caret(7)), to: "3. milk")
        #expect(result?.text == "3. milk\n4. ")
        #expect(result?.selection == caret(11))
        #expect(apply(MarkdownList.newline(in: "9) a", selection: caret(4)), to: "9) a")?.text == "9) a\n10) ")
    }

    @Test func emptyIndentedItemMovesOutALevel() {
        let tabbed = "- a\n\t- "
        let result = apply(MarkdownList.newline(in: tabbed, selection: caret(7)), to: tabbed)
        #expect(result?.text == "- a\n- ")
        #expect(result?.selection == caret(6))
        let spaced = "- a\n    - "
        #expect(apply(MarkdownList.newline(in: spaced, selection: caret(10)), to: spaced)?.text == "- a\n- ")
    }

    @Test func emptyItemEndsTheList() {
        let text = "1. a\n2. "
        let result = apply(MarkdownList.newline(in: text, selection: caret(8)), to: text)
        #expect(result?.text == "1. a\n")
        #expect(result?.selection == caret(5))
    }

    @Test func otherLinesBreakAsUsual() {
        for text in ["plain", "-milk", "1.5 cups", "#1 thing"] {
            #expect(MarkdownList.newline(in: text, selection: caret((text as NSString).length)) == nil, "\(text)")
        }
        #expect(MarkdownList.newline(in: "- milk", selection: caret(1)) == nil, "in the marker")
        #expect(MarkdownList.newline(in: "- milk", selection: NSRange(location: 2, length: 4)) == nil, "with text selected")
    }

    // MARK: Tab and ⇧Tab

    @Test func tabMovesAListLineIn() {
        let result = apply(MarkdownList.indent(in: "- milk", selection: caret(3)), to: "- milk")
        #expect(result?.text == "\t- milk")
        #expect(result?.selection == caret(4))
        let selected = apply(MarkdownList.indent(in: "- milk", selection: NSRange(location: 2, length: 4)), to: "- milk")
        #expect(selected?.selection == NSRange(location: 3, length: 4))
    }

    @Test func tabElsewhereTypesATab() {
        #expect(MarkdownList.indent(in: "plain", selection: caret(2)) == nil)
    }

    @Test func tabMovesSelectedLinesInSkippingBlanks() {
        let text = "a\n\nb\nafter"
        let result = apply(MarkdownList.indent(in: text, selection: NSRange(location: 0, length: 4)), to: text)
        #expect(result?.text == "\ta\n\n\tb\nafter")
        #expect(result?.selection == NSRange(location: 0, length: 7))
    }

    @Test func shiftTabMovesOutATabOrUpToFourSpaces() {
        #expect(apply(MarkdownList.outdent(in: "\t- milk", selection: caret(4)), to: "\t- milk")?.text == "- milk")
        let spaced = apply(MarkdownList.outdent(in: "  - milk", selection: caret(5)), to: "  - milk")
        #expect(spaced?.text == "- milk")
        #expect(spaced?.selection == caret(3))
        #expect(apply(MarkdownList.outdent(in: "      x", selection: caret(7)), to: "      x")?.text == "  x")
        let lines = "\ta\n    b\nc"
        #expect(apply(MarkdownList.outdent(in: lines, selection: NSRange(location: 0, length: 9)), to: lines)?.text == "a\nb\nc")
    }

    @Test func shiftTabWithNothingIndentedDoesNothing() {
        #expect(MarkdownList.outdent(in: "- milk", selection: caret(3)) == nil)
    }

    // MARK: ⌥↑ and ⌥↓

    private func move(_ text: String, _ selection: NSRange, up: Bool) -> (text: String, selection: NSRange?)? {
        apply(MarkdownList.moveLines(in: text, selection: selection, up: up), to: text)
    }

    @Test func theCursorsLineMovesUpAndDownAndTheCursorGoesWithIt() {
        let text = "milk\neggs\nbread"
        let up = move(text, caret(7), up: true)  // "eg|gs"
        #expect(up?.text == "eggs\nmilk\nbread")
        #expect(up?.selection == caret(2))
        let down = move(text, caret(7), up: false)
        #expect(down?.text == "milk\nbread\neggs")
        #expect(down?.selection == caret(13))
    }

    @Test func nothingAboveTheFirstLineOrBelowTheLast() {
        #expect(MarkdownList.moveLines(in: "milk\neggs", selection: caret(2), up: true) == nil)
        #expect(MarkdownList.moveLines(in: "milk\neggs", selection: caret(7), up: false) == nil)
        #expect(MarkdownList.moveLines(in: "milk\neggs\n", selection: caret(7), up: false) == nil, "the empty line after the last break isn't one")
        #expect(MarkdownList.moveLines(in: "", selection: caret(0), up: true) == nil)
    }

    @Test func theLastLineKeepsHavingNoBreak() {
        #expect(move("milk\neggs", caret(9), up: true)?.text == "eggs\nmilk")
        #expect(move("milk\neggs", caret(0), up: false)?.text == "eggs\nmilk")
        #expect(move("milk\neggs\n", caret(0), up: false)?.text == "eggs\nmilk\n")
    }

    @Test func selectedLinesMoveTogetherStillSelected() {
        let text = "a\nbb\ncc\nd"
        let up = move(text, NSRange(location: 3, length: 4), up: true)  // "b|b\nc|c"
        #expect(up?.text == "bb\ncc\na\nd")
        #expect(up?.selection == NSRange(location: 1, length: 4))
        let down = move(text, NSRange(location: 3, length: 4), up: false)
        #expect(down?.text == "a\nd\nbb\ncc")
        #expect(down?.selection == NSRange(location: 5, length: 4))
    }

    @Test func aSelectionEndingAtALineStartLeavesThatLineBe() {
        let text = "a\nbb\ncc"
        let result = move(text, NSRange(location: 2, length: 3), up: true)  // "bb\n" whole
        #expect(result?.text == "bb\na\ncc")
        #expect(result?.selection == NSRange(location: 0, length: 3))
    }

    @Test func aWrappedLineMovesWhole() {
        let long = String(repeating: "word ", count: 40)
        #expect(move("top\n" + long, caret(30), up: true)?.text == long + "\ntop")
    }

    @Test func numbersStayInPlaceSoTheListStillCounts() {
        #expect(move("1. a\n2. b\n3. c", caret(13), up: true)?.text == "1. a\n2. c\n3. b")
        #expect(move("1. a\n2. b\n3. c", caret(2), up: false)?.text == "1. b\n2. a\n3. c")
        #expect(move("1) a\n2) b", caret(9), up: true)?.text == "1) b\n2) a")
    }

    @Test func numbersOnlyCountWithTheirOwnLevel() {
        let text = "1. a\n\t1. sub\n2. b"
        #expect(move(text, caret(16), up: true)?.text == "1. a\n2. b\n\t1. sub")
    }

    @Test func aNumberedItemPastAPlainLineKeepsItsNumber() {
        #expect(move("Shopping\n1. milk", caret(12), up: true)?.text == "1. milk\nShopping")
        #expect(move("- a\n3. b", caret(7), up: true)?.text == "3. b\n- a")
    }

    @Test func theCursorKeepsItsPlaceWhenANumberGetsShorter() {
        let text = "9. x\n10. yy"
        let result = move(text, caret(11), up: true)  // the end of "10. yy"
        #expect(result?.text == "9. yy\n10. x")
        #expect(result?.selection == caret(5))
    }

    @Test func toDosMoveWithTheirTicks() {
        #expect(move("- [x] milk\n- [ ] eggs", caret(15), up: true)?.text == "- [ ] eggs\n- [x] milk")
    }
}
