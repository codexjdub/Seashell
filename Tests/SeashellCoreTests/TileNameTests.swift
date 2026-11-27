import Testing
@testable import SeashellCore

struct TileNameTests {
    /// A tile ten letters wide.
    private func lines(_ name: String) -> [String] {
        TileName.lines(name) { $0.count <= 10 }
    }

    @Test func aNameThatFitsStaysOnOneLine() {
        #expect(lines("short.png") == ["short.png"])
        #expect(lines("Moodboard.") == ["Moodboard."])
    }

    @Test func aNameWithoutSpacesBreaksBeforeItsExtension() {
        #expect(lines("Moodboard.png") == ["Moodboard", ".png"])
        #expect(lines("Itinerary.pdf") == ["Itinerary", ".pdf"])
    }

    @Test func breaksAfterTheLastSpaceThatFits() {
        #expect(lines("Book the ferry.txt") == ["Book the", "ferry.txt"])
    }

    @Test func breaksAfterAHyphen() {
        #expect(lines("2026-11-26-report.pdf") == ["2026-11-", "26-re….pdf"])
    }

    @Test func aLongSecondLineLosesItsMiddleAndKeepsTheEnd() {
        #expect(lines("Sunset over the bay.png") == ["Sunset", "over…y.png"])
    }

    @Test func withNowhereToBreakItBreaksWhereTheLineRunsOut() {
        #expect(lines("abcdefghijklmnopqrstuvwxyz.txt") == ["abcdefghij", "klmno….txt"])
    }

    @Test func aWordThatDoesntFitStartsTheSecondLine() {
        #expect(lines("Hotel confirmation.pdf") == ["Hotel", "confi….pdf"])
        #expect(lines("A verylongwordhere.png") == ["A", "veryl….png"])
    }

    @Test func underscoresDontBreak() {
        #expect(lines("IMG_20261126_HDR.jpg") == ["IMG_202611", "26_HDR.jpg"])
    }

    @Test func everyLineFits() {
        let names = ["Screenshot 2026-11-26 at 10.42.13.png", "a-b-c-d-e-f-g-h-i-j-k-l-m.pdf", "          x.png",
                     "....................", "名前のとても長いファイルです.txt", "noextensionatallbutlong", "x.y"]
        for name in names {
            let shown = lines(name)
            #expect((1...2).contains(shown.count), "\(name)")
            #expect(shown.allSatisfy { $0.count <= 10 }, "\(name): \(shown)")
        }
    }

    @Test func knowsWhenLettersAreLeftOut() {
        for name in ["short.png", "Moodboard.png", "Book the ferry.txt", "Moodboard-final.pdf", "IMG_20261126_HDR.jpg"] {
            #expect(!TileName.isShortened(lines(name), from: name), "\(name): \(lines(name))")
        }
        for name in ["Sunset over the bay.png", "Hotel confirmation.pdf", "abcdefghijklmnopqrstuvwxyz.txt"] {
            #expect(TileName.isShortened(lines(name), from: name), "\(name): \(lines(name))")
        }
    }

    @Test func nothingFitsShowsAnEllipsis() {
        #expect(TileName.lines("abc") { $0.isEmpty } == ["…"])
    }
}
