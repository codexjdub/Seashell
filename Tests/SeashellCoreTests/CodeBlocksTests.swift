import Foundation
import Testing
@testable import SeashellCore

struct CodeBlocksTests {
    private func blocks(_ text: String) -> [String] {
        CodeBlocks(in: text).ranges.map { (text as NSString).substring(with: $0) }
    }

    @Test func aBlockGoesFromFenceToFence() {
        #expect(blocks("Trip\n```\ngate 12\n```\nend") == ["```\ngate 12\n```"])
        #expect(blocks("```swift\nlet a = 1\n\nlet b = 2\n```") == ["```swift\nlet a = 1\n\nlet b = 2\n```"])
        #expect(blocks("```\na\n```\nb\n```\nc\n```") == ["```\na\n```", "```\nc\n```"])
        #expect(blocks("```\r\na\r\n```\r\nb") == ["```\r\na\r\n```"])
    }

    @Test func anUnclosedOneIsNotABlock() {
        #expect(blocks("```\ngate 12").isEmpty)
        #expect(blocks("```\ngate 12\n```swift").isEmpty)
        #expect(blocks("plain").isEmpty)
        #expect(blocks("").isEmpty)
    }

    @Test func onlyWholeLinesOfBackticksCount() {
        #expect(blocks("see ``` here\nand ``` there").isEmpty)
        #expect(blocks("```inline```\ntext\n```inline```").isEmpty)
        #expect(blocks("    ```\ncode\n    ```").isEmpty)
        #expect(blocks("````\n```\na\n```\n````") == ["````\n```\na\n```\n````"])
    }

    @Test func aBlockHoldsItsLinesToTheirEnds() {
        let code = CodeBlocks(in: "a\n```\nb\n```\nc")
        #expect(code.block(at: 1) == nil)
        #expect(code.block(at: 2) != nil)
        #expect(code.block(at: 11) != nil)
        #expect(code.block(at: 12) == nil)
    }

    @Test func onlyBlocksThatChangedAreRestyled() {
        let old = CodeBlocks(in: "a\n```\nb\n```\nc")
        // Typing above, inside and below a block leaves it one.
        #expect(CodeBlocks(in: "xa\n```\nb\n```\nc").changed(from: old, edited: NSRange(location: 0, length: 1), delta: 1).isEmpty)
        #expect(CodeBlocks(in: "a\n```\nxb\n```\nc").changed(from: old, edited: NSRange(location: 6, length: 1), delta: 1).isEmpty)
        #expect(CodeBlocks(in: "a\n```\nb\n```\ncx").changed(from: old, edited: NSRange(location: 13, length: 1), delta: 1).isEmpty)
        // Its last backtick gone: the lines that were in it are plain again.
        #expect(CodeBlocks(in: "a\n```\nb\n``\nc").changed(from: old, edited: NSRange(location: 10, length: 0), delta: -1)
            == [NSRange(location: 2, length: 8)])
        // And typed again.
        #expect(old.changed(from: CodeBlocks(in: "a\n```\nb\n``\nc"), edited: NSRange(location: 10, length: 1), delta: 1)
            == [NSRange(location: 2, length: 9)])
    }

    /// Every edit of a few characters: the lines whose look changed are always
    /// among the ones that get restyled.
    @Test func everyChangeInWhatIsCodeIsCaught() {
        let text = "a\n```\nb\n```\nc\n```\nd\n```\ne" as NSString
        for start in 0...text.length { for length in 0...min(5, text.length - start) { for new in ["", "x", "\n", "`", "```\n"] {
            let after = text.replacingCharacters(in: NSRange(location: start, length: length), with: new) as NSString
            let edited = NSRange(location: start, length: (new as NSString).length)
            let delta = edited.length - length
            let old = CodeBlocks(in: text), now = CodeBlocks(in: after)
            let restyled = now.linesToRestyle(in: after, from: old, edited: edited, delta: delta)
            for place in 0..<after.length where !restyled.contains(where: { NSLocationInRange(place, $0) }) {
                let before = place < edited.location ? place : place - delta
                #expect((old.block(at: before) == nil) == (now.block(at: place) == nil), "\(start) \(length) \(new.debugDescription) at \(place)")
            }
        } } }
    }

    @Test func aLineSplitByReturnIsRestyledWhole() {
        // "> ab|cd": both halves.
        let none = CodeBlocks(in: "")
        #expect(none.linesToRestyle(in: "> ab\ncd\nend", from: none, edited: NSRange(location: 4, length: 1), delta: 1)
            == [NSRange(location: 0, length: 8)])
        // Typing in a line: just that one.
        #expect(none.linesToRestyle(in: "ab\ncd\nend", from: none, edited: NSRange(location: 3, length: 1), delta: 1)
            == [NSRange(location: 3, length: 3)])
    }

    // MARK: What isn't Markdown inside one

    private let text = "Trip\n```\n- [ ] a\n- [x] b\n```\n- [ ] c"

    @Test func toDosInCodeDoNotCount() {
        #expect(Checklist.items(in: text).map { (text as NSString).substring(with: $0.words) } == ["c"])
        #expect(Checklist.item(at: 12, in: text) == nil)
        #expect(Checklist.item(at: 33, in: text) != nil)
        #expect(NoteGlance(text: text).total == 1)
    }

    @Test func shortcutsLeaveCodeAlone() {
        let inCode = NSRange(location: 12, length: 0)
        let same = (text as NSString).substring(with: NSRange(location: 9, length: 8))  // with its line break
        #expect(Checklist.toggleTask(in: text, selection: inCode).edit.replacement == same)
        #expect(Checklist.toggleLines(in: text, selection: inCode).replacement == same)
        #expect(MarkdownList.newline(in: text, selection: NSRange(location: 16, length: 0)) == nil)
        // Selected together with lines outside it, only those change.
        let all = NSRange(location: 5, length: (text as NSString).length - 5)
        let ticked = Checklist.toggleTask(in: text, selection: all)
        #expect(ticked.ticks)
        #expect((text as NSString).replacingCharacters(in: ticked.edit.range, with: ticked.edit.replacement)
            == "Trip\n```\n- [ ] a\n- [x] b\n```\n- [x] c")
    }

    @Test func thePeekShowsCodeAsTypedWithoutItsFences() {
        #expect(NoteGlance(text: "Trip\n```\n**gate** 12\n```\nend").peek == "**gate** 12, end")
    }
}
