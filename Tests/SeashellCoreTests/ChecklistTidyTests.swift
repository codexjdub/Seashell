import Foundation
import Testing
@testable import SeashellCore

struct ChecklistTidyTests {
    private let start = NSRange(location: 0, length: 0)

    private func apply(_ edit: NoteEdit?, to text: String) -> String? {
        edit.map { (text as NSString).replacingCharacters(in: $0.range, with: $0.replacement) }
    }

    private func moved(_ text: String) -> String? { apply(Checklist.moveDoneToBottom(in: text, selection: start), to: text) }
    private func deleted(_ text: String) -> String? { apply(Checklist.deleteDone(in: text, selection: start), to: text) }

    // MARK: Moving

    @Test func doneOnesGoToTheBottomInOrder() {
        #expect(moved("Trip\n- [x] tent\n- [ ] boat\n- [x] map\n- [ ] food") == "Trip\n- [ ] boat\n- [ ] food\n- [x] tent\n- [x] map")
    }

    @Test func nothingToMoveIsNoEdit() {
        #expect(moved("- [ ] boat\n- [x] tent") == nil)
        #expect(moved("- [ ] boat\n- food") == nil)
        #expect(moved("Trip") == nil)
        #expect(moved("") == nil)
    }

    @Test func eachListKeepsItsOwn() {
        #expect(moved("# A\n- [x] a1\n- [ ] a2\n# B\n- [x] b1\n- [ ] b2\n\n- [x] c1\n- [ ] c2")
            == "# A\n- [ ] a2\n- [x] a1\n# B\n- [ ] b2\n- [x] b1\n\n- [ ] c2\n- [x] c1")
    }

    @Test func nestedLinesTravelWithTheirToDo() {
        #expect(moved("- [x] tent\n\tpegs too\n\t- [x] poles\n- [ ] boat") == "- [ ] boat\n- [x] tent\n\tpegs too\n\t- [x] poles")
        // A blank line before what's under it doesn't cut it off.
        #expect(moved("- [x] tent\n\n  pegs too\n- [ ] boat") == "- [ ] boat\n- [x] tent\n\n  pegs too")
    }

    @Test func aDoneOneWithAnOpenOneUnderItStays() {
        #expect(moved("- [x] tent\n\t- [ ] pegs\n- [ ] boat") == nil)
        // Its own nested list is still tidied.
        #expect(moved("- [x] tent\n\t- [x] poles\n\t- [ ] pegs\n- [ ] boat") == "- [x] tent\n\t- [ ] pegs\n\t- [x] poles\n- [ ] boat")
    }

    @Test func itemsWithoutBoxesCountAsOpen() {
        #expect(moved("- [x] tent\n- boat\n- [ ] food") == "- boat\n- [ ] food\n- [x] tent")
    }

    @Test func numbersStayInOrder() {
        #expect(moved("1. [x] tent\n2. [ ] boat\n3. [ ] food") == "1. [ ] boat\n2. [ ] food\n3. [x] tent")
        // Each nested list counts for itself.
        #expect(moved("1. [x] A\n\t1. [x] a1\n\t2. [x] a2\n2. [ ] B\n\t1. [ ] b1") == "1. [ ] B\n\t1. [ ] b1\n2. [x] A\n\t1. [x] a1\n\t2. [x] a2")
    }

    @Test func aLessIndentedItemEndsTheList() {
        // Otherwise "tent" would end up under "boat".
        #expect(moved("    - [x] tent\n- [ ] boat") == nil)
    }

    @Test func codeBlocksAreLeftAlone() {
        #expect(moved("```\n- [x] a\n- [ ] b\n```") == nil)
        #expect(moved("- [x] tent\n  ```\n  code\n\nmore\n  ```\n- [ ] boat") == "- [ ] boat\n- [x] tent\n  ```\n  code\n\nmore\n  ```")
    }

    @Test func lineBreaksStayWhereTheyWere() {
        #expect(moved("- [x] a\n- [ ] b\n") == "- [ ] b\n- [x] a\n")
        #expect(moved("- [x] a\r\n- [ ] b") == "- [ ] b\r\n- [x] a")
    }

    @Test func onlyTheLinesThatChangeAreTouched() {
        let edit = Checklist.moveDoneToBottom(in: "Trip\n- [ ] a\n- [x] b\n- [ ] c\nend", selection: start)
        #expect(edit?.range == NSRange(location: 13, length: 16))
        #expect(edit?.replacement == "- [ ] c\n- [x] b\n")
    }

    // MARK: Deleting

    @Test func doneOnesGo() {
        #expect(deleted("Trip\n- [x] tent\n- [ ] boat\n- [x] map\nend") == "Trip\n- [ ] boat\nend")
        #expect(deleted("- [ ] boat\n- food") == nil)
    }

    @Test func deletingTheLastLineLeavesNoEmptyOne() {
        #expect(deleted("Trip\n- [ ] boat\n- [x] tent") == "Trip\n- [ ] boat")
        #expect(deleted("Trip\n- [ ] boat\n- [x] tent\n") == "Trip\n- [ ] boat\n")
        #expect(deleted("Trip\n- [x] tent") == "Trip")
        #expect(deleted("- [x] tent") == "")
        #expect(deleted("- [x] a\n- [ ] b\n- [x] c") == "- [ ] b")
    }

    @Test func deletingNeverTakesAnOpenOne() {
        #expect(deleted("- [x] tent\n\t- [ ] pegs\n\t- [x] poles\n- [x] map\n\tthe big one\n\t- [x] fold it")
            == "- [x] tent\n\t- [ ] pegs")
    }

    @Test func numbersCloseUpAfterDeleting() {
        #expect(deleted("1. [ ] a\n2. [x] b\n3. [ ] c\n4. [ ] d") == "1. [ ] a\n2. [ ] c\n3. [ ] d")
        #expect(deleted("8. [ ] a\n9. [x] b\n10. [ ] c") == "8. [ ] a\n9. [ ] c")
    }

    // MARK: The cursor

    /// The text after the edit, with `|` where the cursor is; `|` marks it before, too.
    private func cursor(_ marked: String, _ change: (String, NSRange) -> NoteEdit?) -> String? {
        let location = (marked as NSString).range(of: "|").location
        let text = marked.replacingOccurrences(of: "|", with: "")
        guard let edit = change(text, NSRange(location: location, length: 0)), let selection = edit.selection,
              let result = apply(edit, to: text) else { return nil }
        return (result as NSString).replacingCharacters(in: selection, with: "|")
    }

    @Test func theCursorStaysInItsLine() {
        #expect(cursor("- [x] te|nt\n- [ ] boat", Checklist.moveDoneToBottom) == "- [ ] boat\n- [x] te|nt")
        #expect(cursor("Tr|ip\n- [x] tent\n- [ ] boat", Checklist.moveDoneToBottom) == "Tr|ip\n- [ ] boat\n- [x] tent")
        #expect(cursor("- [x] tent\n- [ ] boat\nen|d", Checklist.moveDoneToBottom) == "- [ ] boat\n- [x] tent\nen|d")
        #expect(cursor("- [x] tent\nen|d", Checklist.deleteDone) == "en|d")
        #expect(cursor("9. [ ] a\n10. [x] b\n11. [ ] c|c\n", Checklist.deleteDone) == "9. [ ] a\n10. [ ] c|c\n")
    }

    @Test func aDeletedLinesCursorGoesToTheNextOneLeft() {
        #expect(cursor("- [x] te|nt\n- [ ] boat\n- [x] map", Checklist.deleteDone) == "|- [ ] boat")
        #expect(cursor("- [ ] boat\n- [x] ma|p", Checklist.deleteDone) == "- [ ] boat|")
    }

    /// Whatever the list, no open to-do is ever lost, and moving loses nothing at all.
    @Test func nothingOpenIsLostInAnyShortList() {
        let kinds = ["- [ ] ", "- [x] ", "\t- [ ] ", "\t- [x] ", "\tnote ", "- ", "", "```", "1. [x] "]
        for a in kinds { for b in kinds { for c in kinds { for d in kinds {
            let lines = [a, b, c, d].enumerated().map { $1.isEmpty || $1 == "```" ? $1 : $1 + "w\($0)" }
            let text = lines.joined(separator: "\n")
            let words = { (text: String) in text.split(whereSeparator: { " \n\t".contains($0) }).filter { $0.hasPrefix("w") }.sorted() }
            if let moved = moved(text) {
                #expect(words(moved) == words(text), "\(text)")
                #expect(self.moved(moved) == nil, "moved twice: \(text)")
            }
            let open = Checklist.items(in: text).filter { !$0.isDone }.map { (text as NSString).substring(with: $0.words) }
            let after = deleted(text) ?? text
            #expect(Checklist.items(in: after).filter { !$0.isDone }.map { (after as NSString).substring(with: $0.words) } == open, "\(text)")
            #expect(deleted(after) == nil, "deleted twice: \(text)")
        } } } }
    }
}
