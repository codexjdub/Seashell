import Testing
@testable import SeashellCore

struct ColorCodeTests {
    @Test func sixDigits() throws {
        let color = try #require(ColorCode("#FF7A59"))
        #expect(color.red == 1)
        #expect(color.green == Double(0x7A) / 255)
        #expect(color.blue == Double(0x59) / 255)
        #expect(color.alpha == 1)
        #expect(ColorCode("#ff7a59") == color)
        #expect(ColorCode("  #FF7A59\n") == color, "white space around it is fine")
    }

    @Test func opacityComesLast() throws {
        #expect(try #require(ColorCode("#FF7A5980")).alpha == Double(0x80) / 255)
        #expect(ColorCode("#F75C") == ColorCode("#FF7755CC"))
    }

    @Test func shortForms() {
        #expect(ColorCode("#F75") == ColorCode("#FF7755"))
        #expect(ColorCode("#333") == ColorCode("#333333"))
        #expect(ColorCode("#000") == ColorCode("#000000"))
    }

    @Test(arguments: ["#482", "#1234", "#1111", "#12", "#12345", "#1234567", "#", "", "FF7A59", "#GG7A59", "#FF7A59 coral",
                      "# FF7A59", "##FF7A59", "#FF7A59\n#333333", "#ＦＦ７Ａ５９", "#fée"])
    func notAColor(_ text: String) {
        #expect(ColorCode(text) == nil)
    }

    @Test func wordsReadOnIt() throws {
        #expect(try #require(ColorCode("#FFFFFF")).suitsDarkText(over: 1))
        #expect(try #require(ColorCode("#FF7A59")).suitsDarkText(over: 1))
        #expect(try !#require(ColorCode("#000000")).suitsDarkText(over: 1))
        #expect(try !#require(ColorCode("#1B2A6B")).suitsDarkText(over: 1))
    }

    @Test func seeThroughOnesGoByWhatIsBehind() throws {
        let faint = try #require(ColorCode("#00000010"))
        #expect(faint.suitsDarkText(over: 1))
        #expect(!faint.suitsDarkText(over: 0.15))
    }
}
