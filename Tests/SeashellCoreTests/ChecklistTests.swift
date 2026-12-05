import Foundation
import Testing
@testable import SeashellCore

struct ChecklistTests {
    /// Applies an edit the way the editor does, returning the text and where the cursor ends up.
    private func apply(_ edit: NoteEdit, to text: String) -> (text: String, selection: NSRange?) {
        ((text as NSString).replacingCharacters(in: edit.range, with: edit.replacement), edit.selection)
    }

    // MARK: Finding to-dos

    @Test func findsToDosAndDoneOnes() {
        let text = "Groceries\n- [ ] milk\n- [x] eggs\n  * [X] nested\n+ [ ]\nplain - [ ] not one\n-[ ] no space\n- [ ]tight"
        let items = Checklist.items(in: text)
        let ns = text as NSString
        #expect(items.map { ns.substring(with: $0.words) } == ["milk", "eggs", "nested", ""])
        #expect(items.map(\.isDone) == [false, true, true, false])
        #expect(ns.substring(with: items[2].marker) == "* [X]")
        #expect(ns.substring(with: items[2].line) == "  * [X] nested")
    }

    @Test func numberedToDosCountToo() {
        let text = "1. [ ] milk\n2) [x] eggs\n  10. [ ] nested\n3. plain\n4.[ ] tight"
        let items = Checklist.items(in: text)
        let ns = text as NSString
        #expect(items.map { ns.substring(with: $0.words) } == ["milk", "eggs", "nested"])
        #expect(items.map(\.isDone) == [false, true, false])
        #expect(ns.substring(with: items[2].marker) == "10. [ ]")
        #expect(ns.substring(with: items[2].box) == "[ ]")
        let ticked = apply(Checklist.toggle(items[2]), to: text)
        #expect(ticked.text == "1. [ ] milk\n2) [x] eggs\n  10. [x] nested\n3. plain\n4.[ ] tight")
    }

    @Test func findsToDosInSomeLines() {
        let text = "- [x] one\n- [ ] two\n- [x] three"
        let second = (text as NSString).lineRange(for: NSRange(location: 12, length: 0))
        #expect(Checklist.items(in: text, range: second).map(\.isDone) == [false])
    }

    @Test func itemAtLocationLooksAtThatLine() {
        let text = "Title\n- [ ] milk\nmore"
        #expect(Checklist.item(at: 0, in: text) == nil)
        #expect(Checklist.item(at: 8, in: text)?.isDone == false)
        #expect(Checklist.item(at: 16, in: text) != nil)  // its line break still counts as its line
        #expect(Checklist.item(at: 17, in: text) == nil)
        #expect(Checklist.item(at: (text as NSString).length, in: text) == nil)
    }

    // MARK: Ticking

    @Test func tickingFlipsTheBox() throws {
        let text = "- [ ] milk\n- [x] eggs"
        let items = Checklist.items(in: text)
        let ticked = apply(Checklist.toggle(items[0]), to: text)
        #expect(ticked.text == "- [x] milk\n- [x] eggs")
        #expect(ticked.selection == nil)
        #expect(apply(Checklist.toggle(items[1]), to: text).text == "- [ ] milk\n- [ ] eggs")
    }

    // MARK: Return (MarkdownList, as for any list item)

    @Test func returnStartsTheNextToDo() {
        let text = "  - [x] milk"
        let edit = MarkdownList.newline(in: text, selection: NSRange(location: 12, length: 0))
        let result = edit.map { apply($0, to: text) }
        #expect(result?.text == "  - [x] milk\n  - [ ] ")
        #expect(result?.selection == NSRange(location: 21, length: 0))
    }

    @Test func returnStartsTheNextNumberedToDo() {
        let text = "1. [x] milk"
        let result = MarkdownList.newline(in: text, selection: NSRange(location: 11, length: 0)).map { apply($0, to: text) }
        #expect(result?.text == "1. [x] milk\n2. [ ] ")
    }

    @Test func returnInTheMiddleSplitsTheWords() {
        let text = "- [ ] milk eggs"
        let result = MarkdownList.newline(in: text, selection: NSRange(location: 10, length: 0)).map { apply($0, to: text) }
        #expect(result?.text == "- [ ] milk\n- [ ]  eggs")
    }

    @Test func returnOnAnEmptyToDoEndsTheList() {
        let text = "- [ ] milk\n- [ ] "
        let result = MarkdownList.newline(in: text, selection: NSRange(location: 17, length: 0)).map { apply($0, to: text) }
        #expect(result?.text == "- [ ] milk\n")
        #expect(result?.selection == NSRange(location: 11, length: 0))
    }

    @Test func returnElsewhereIsAPlainLineBreak() {
        #expect(MarkdownList.newline(in: "milk", selection: NSRange(location: 4, length: 0)) == nil)
        // In the marker, or with text selected.
        #expect(MarkdownList.newline(in: "- [ ] milk", selection: NSRange(location: 2, length: 0)) == nil)
        #expect(MarkdownList.newline(in: "- [ ] milk", selection: NSRange(location: 6, length: 4)) == nil)
    }

    // MARK: ⇧⌘Return

    @Test func makesTheCursorsLineAToDo() {
        let text = "Groceries\nmilk"
        let result = apply(Checklist.toggleLines(in: text, selection: NSRange(location: 12, length: 0)), to: text)
        #expect(result.text == "Groceries\n- [ ] milk")
        #expect(result.selection == NSRange(location: 18, length: 0))  // still between "mi" and "lk"
    }

    @Test func emptyLineBecomesAnEmptyToDo() {
        let text = "Groceries\n"
        let result = apply(Checklist.toggleLines(in: text, selection: NSRange(location: 10, length: 0)), to: text)
        #expect(result.text == "Groceries\n- [ ] ")
        #expect(result.selection == NSRange(location: 16, length: 0))
    }

    @Test func selectedLinesBecomeToDosKeepingBulletsAndSkippingBlanks() {
        let text = "milk\n\n- eggs\n  bread\n- [x] tea\nafter"
        let selection = NSRange(location: 0, length: (text as NSString).range(of: "after").location)
        let result = apply(Checklist.toggleLines(in: text, selection: selection), to: text)
        #expect(result.text == "- [ ] milk\n\n- [ ] eggs\n  - [ ] bread\n- [x] tea\nafter")
    }

    @Test func aNumberedLineKeepsItsNumber() {
        let text = "1. milk\n2) eggs"
        let result = apply(Checklist.toggleLines(in: text, selection: NSRange(location: 0, length: 15)), to: text)
        #expect(result.text == "1. [ ] milk\n2) [ ] eggs")
    }

    @Test func allToDosGoBackToPlainLines() {
        let text = "- [ ] milk\n  - [x] eggs"
        let result = apply(Checklist.toggleLines(in: text, selection: NSRange(location: 0, length: 23)), to: text)
        #expect(result.text == "milk\n  eggs")
        #expect(result.selection == NSRange(location: 0, length: 11))
    }

    // MARK: ⌘Return, Toggle Task

    @Test func toggleTaskTicksTheCursorsToDo() {
        let text = "Groceries\n- [ ] milk\n- [ ] eggs"
        let toggle = Checklist.toggleTask(in: text, selection: NSRange(location: 18, length: 0))
        let result = apply(toggle.edit, to: text)
        #expect(result.text == "Groceries\n- [x] milk\n- [ ] eggs")
        #expect(result.selection == NSRange(location: 18, length: 0))
        #expect(toggle.ticks)
        #expect(toggle.ticking.map { (text as NSString).substring(with: $0.words) } == ["milk"])
    }

    @Test func toggleTaskUnticksADoneOne() {
        let text = "1. [x] milk"
        let toggle = Checklist.toggleTask(in: text, selection: NSRange(location: 11, length: 0))
        #expect(apply(toggle.edit, to: text).text == "1. [ ] milk")
        #expect(toggle.ticks)
        #expect(toggle.ticking.isEmpty)
    }

    @Test func toggleTaskGivesAListItemABox() {
        let text = "- milk"
        let result = apply(Checklist.toggleTask(in: text, selection: NSRange(location: 4, length: 0)).edit, to: text)
        #expect(result.text == "- [ ] milk")
        #expect(result.selection == NSRange(location: 8, length: 0))  // still between "mi" and "lk"
        #expect(apply(Checklist.toggleTask(in: "  3. milk", selection: NSRange(location: 9, length: 0)).edit, to: "  3. milk").text
                == "  3. [ ] milk")
    }

    @Test func toggleTaskMakesAPlainLineAToDo() {
        let text = "Groceries\n\tmilk"
        let result = apply(Checklist.toggleTask(in: text, selection: NSRange(location: 15, length: 0)).edit, to: text)
        #expect(result.text == "Groceries\n\t- [ ] milk")
    }

    @Test func toggleTaskOnAnEmptyLineStartsAToDo() {
        let text = "Groceries\n"
        let result = apply(Checklist.toggleTask(in: text, selection: NSRange(location: 10, length: 0)).edit, to: text)
        #expect(result.text == "Groceries\n- [ ] ")
        #expect(result.selection == NSRange(location: 16, length: 0))
    }

    @Test func toggleTaskOnSeveralLinesGivesBoxesFirst() {
        let text = "milk\n\n- [x] eggs\n- tea\nafter"
        let selection = NSRange(location: 0, length: (text as NSString).range(of: "after").location)
        let toggle = Checklist.toggleTask(in: text, selection: selection)
        #expect(apply(toggle.edit, to: text).text == "- [ ] milk\n\n- [x] eggs\n- [ ] tea\nafter")
        #expect(!toggle.ticks)
        #expect(toggle.ticking.isEmpty)
    }

    @Test func toggleTaskOnSeveralToDosTicksThemAllThenUnticksThemAll() {
        let text = "- [ ] milk\n\n- [x] eggs\n  - [ ] tea\nafter"
        let selection = NSRange(location: 3, length: (text as NSString).range(of: "tea").location - 3)
        let toggle = Checklist.toggleTask(in: text, selection: selection)
        let ticked = apply(toggle.edit, to: text)
        #expect(ticked.text == "- [x] milk\n\n- [x] eggs\n  - [x] tea\nafter")
        #expect(ticked.selection == selection)
        #expect(toggle.ticking.map { (text as NSString).substring(with: $0.words) } == ["milk", "tea"])
        let unticked = apply(Checklist.toggleTask(in: ticked.text, selection: selection).edit, to: ticked.text)
        #expect(unticked.text == "- [ ] milk\n\n- [ ] eggs\n  - [ ] tea\nafter")
    }

    // MARK: Titles

    @Test func titleDropsTheToDoMarker() {
        #expect(Checklist.withoutMarker("- [ ] Buy milk") == "Buy milk")
        #expect(Checklist.withoutMarker("- [x] Done") == "Done")
        #expect(Checklist.withoutMarker("- milk") == "- milk")
        #expect(Checklist.withoutMarker("1. [ ] Call the bank") == "Call the bank")
        #expect(NoteNaming.title(for: "\n- [ ] Call the bank\n- [ ] Pay rent") == "Call the bank")
        #expect(NoteNaming.title(for: "- [ ]") == "Untitled")
    }
}
