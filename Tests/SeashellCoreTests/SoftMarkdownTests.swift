import Foundation
import Testing
@testable import SeashellCore

struct SoftMarkdownTests {
    /// Each run as the text it covers and its style.
    private func runs(_ line: String) -> [(String, SoftMarkdown.Style)] {
        SoftMarkdown.line(line).runs.map { ((line as NSString).substring(with: $0.range), $0.style) }
    }

    private func expect(_ line: String, _ expected: [(String, SoftMarkdown.Style)],
                        sourceLocation: SourceLocation = #_sourceLocation) {
        let found = runs(line)
        #expect(found.map(\.0) == expected.map(\.0), sourceLocation: sourceLocation)
        #expect(found.map(\.1) == expected.map(\.1), sourceLocation: sourceLocation)
    }

    @Test func plainTextHasNoRuns() {
        #expect(SoftMarkdown.line("Milk and eggs").runs.isEmpty)
        #expect(SoftMarkdown.line("").runs.isEmpty)
        #expect(SoftMarkdown.line("").heading == nil)
    }

    @Test func headingsHaveALevelAndGreyMarks() {
        #expect(SoftMarkdown.line("# Trip").heading == 1)
        #expect(SoftMarkdown.line("### Day one").heading == 3)
        #expect(SoftMarkdown.line("###### Small").heading == 6)
        #expect(SoftMarkdown.line("#").heading == 1)
        expect("## Plan", [("##", .mark)])
    }

    @Test func notHeadings() {
        #expect(SoftMarkdown.line("#hashtag").heading == nil)
        #expect(SoftMarkdown.line("####### seven").heading == nil)
        #expect(SoftMarkdown.line("    # indented four").heading == nil)
        #expect(SoftMarkdown.line("Room #4").heading == nil)
    }

    @Test func boldAndItalic() {
        expect("**Book** the ferry", [("**", .mark), ("Book", .bold), ("**", .mark)])
        expect("a __big__ day", [("__", .mark), ("big", .bold), ("__", .mark)])
        expect("go *early*", [("*", .mark), ("early", .italic), ("*", .mark)])
        expect("go _early_", [("_", .mark), ("early", .italic), ("_", .mark)])
    }

    @Test func italicInsideBold() {
        expect("**very _much_ so**", [("**", .mark), ("very ", .bold), ("_", [.bold, .mark]),
                                      ("much", [.bold, .italic]), ("_", [.bold, .mark]), (" so", .bold), ("**", .mark)])
    }

    @Test func codeAndStrike() {
        expect("run `swift test` now", [("`", .mark), ("swift test", .code), ("`", .mark)])
        expect("~~old~~ new", [("~~", .mark), ("old", .strike), ("~~", .mark)])
        expect("``a ` b``", [("``", .mark), ("a ` b", .code), ("``", .mark)])
    }

    @Test func highlightCoversItsMarksToo() {
        expect("the ==cabin== now", [("==", [.mark, .highlight]), ("cabin", .highlight), ("==", [.mark, .highlight])])
        expect("==a **b**==", [("==", [.mark, .highlight]), ("a ", .highlight), ("**", [.mark, .highlight]),
                               ("b", [.bold, .highlight]), ("**==", [.mark, .highlight])])
        expect("これは==大事==です", [("==", [.mark, .highlight]), ("大事", .highlight), ("==", [.mark, .highlight])])
    }

    @Test func comparisonsAreNotHighlights() {
        #expect(SoftMarkdown.line("if a==b && c==d").runs.isEmpty)
        #expect(SoftMarkdown.line("f(x)==y || g(x)==z").runs.isEmpty)
        #expect(SoftMarkdown.line("a == b == c").runs.isEmpty)
        #expect(SoftMarkdown.line("==========").runs.isEmpty)
        #expect(SoftMarkdown.line("==open").runs.isEmpty)
    }

    @Test func quotes() {
        #expect(SoftMarkdown.line("> Bring the camera").isQuote)
        #expect(SoftMarkdown.line(">").isQuote)
        #expect(SoftMarkdown.line("  > > deeper").isQuote)
        expect("> the **good** one", [(">", .mark), ("**", .mark), ("good", .bold), ("**", .mark)])
        expect("> > deeper", [("> >", .mark)])
    }

    @Test func notQuotes() {
        #expect(!SoftMarkdown.line(">50% off").isQuote)
        #expect(!SoftMarkdown.line("a > b").isQuote)
        #expect(!SoftMarkdown.line("    > indented four").isQuote)
        #expect(!SoftMarkdown.line("plain").isQuote)
        #expect(SoftMarkdown.line(">_<").runs.isEmpty)
    }

    @Test func nothingIsStyledInsideCode() {
        expect("`**not bold**` but **this**", [("`", .mark), ("**not bold**", .code), ("`", .mark),
                                               ("**", .mark), ("this", .bold), ("**", .mark)])
    }

    @Test func marksNeedWordsOnTheInside() {
        #expect(SoftMarkdown.line("2 * 3 * 4").runs.isEmpty)
        #expect(SoftMarkdown.line("** not bold **").runs.isEmpty)
        #expect(SoftMarkdown.line("a ~~ b ~~ c").runs.isEmpty)
    }

    @Test func underscoresInsideWordsStayPlain() {
        #expect(SoftMarkdown.line("snake_case_name").runs.isEmpty)
        #expect(SoftMarkdown.line("see my_file_name.txt").runs.isEmpty)
        #expect(SoftMarkdown.line("2*3*4").runs.isEmpty)
    }

    @Test func listMarkersAndBoxesAreGrey() {
        expect("- milk", [("-", .mark)])
        expect("\t* eggs", [("*", .mark)])
        expect("12. bread", [("12.", .mark)])
        expect("- [ ] milk", [("-", .mark), ("[ ]", .mark)])
        expect("  + [x] eggs", [("+", .mark), ("[x]", .mark)])
        expect("1. [ ] milk", [("1.", .mark), ("[ ]", .mark)])
        expect("2) [x] eggs", [("2)", .mark), ("[x]", .mark)])
    }

    @Test func aListItemCanBeStyledToo() {
        expect("- **milk**", [("-", .mark), ("**", .mark), ("milk", .bold), ("**", .mark)])
        expect("* *soft* cheese", [("*", .mark), ("*", .mark), ("soft", .italic), ("*", .mark)])
    }

    @Test func aBulletWithoutASpaceIsNotAList() {
        #expect(SoftMarkdown.line("-5 degrees").runs.isEmpty)
        #expect(SoftMarkdown.line("---").runs.isEmpty)
    }

    @Test func rangesCountUTF16() {
        let line = "🦭 **seal**"
        let runs = SoftMarkdown.line(line).runs
        #expect(runs.map(\.range) == [NSRange(location: 3, length: 2), NSRange(location: 5, length: 4), NSRange(location: 9, length: 2)])
    }

    @Test func theTitleIsTheFirstLineWithWords() {
        #expect(SoftMarkdown.titleLine(in: "Groceries\nmilk") == NSRange(location: 0, length: 9))
        #expect(SoftMarkdown.titleLine(in: "\n  \nTrip\nferry") == NSRange(location: 4, length: 4))
        #expect(SoftMarkdown.titleLine(in: "\n \n") == nil)
        #expect(SoftMarkdown.titleLine(in: "") == nil)
    }

    @Test func theNextLineWithWordsSkipsBlankOnes() {
        // A new title typed above the old one: the old one is the next line with words.
        let text = "W\n\n  \nGroceries\nmilk" as NSString
        #expect(SoftMarkdown.lineWithWords(in: text, from: 2) == NSRange(location: 6, length: 9))
        #expect(SoftMarkdown.lineWithWords(in: text, from: 16) == NSRange(location: 16, length: 4))
        #expect(SoftMarkdown.lineWithWords(in: "a\n\n \n", from: 2) == nil)
        #expect(SoftMarkdown.lineWithWords(in: "a", from: 1) == nil)
    }
}
