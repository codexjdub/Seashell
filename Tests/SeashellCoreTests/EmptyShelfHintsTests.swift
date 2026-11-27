import Testing
@testable import SeashellCore

struct EmptyShelfHintsTests {
    @Test func startsWithShaking() {
        #expect(EmptyShelfHints().current == "Drop files here, or shake while dragging.")
    }

    @Test func goesThroughEachInTurn() {
        var hints = EmptyShelfHints()
        var seen = [hints.current]
        for _ in 1..<EmptyShelfHints.all.count {
            hints.advance()
            seen.append(hints.current)
        }
        #expect(seen == EmptyShelfHints.all)
    }

    @Test func backToTheFirstAfterTheLast() {
        var hints = EmptyShelfHints()
        for _ in EmptyShelfHints.all { hints.advance() }
        #expect(hints.current == EmptyShelfHints.all[0])
    }

    @Test func everyHintIsDifferent() {
        #expect(Set(EmptyShelfHints.all).count == EmptyShelfHints.all.count)
    }
}
