import Testing
@testable import SeashellCore

struct UndoPillTextTests {
    @Test func oneItemIsNamed() {
        #expect(UndoPillText.text(for: .movedToTrash, names: ["Report.pdf"]) == "Moved “Report.pdf” to the Trash")
        #expect(UndoPillText.text(for: .putBack, names: ["Report.pdf"]) == "Put “Report.pdf” back")
        #expect(UndoPillText.text(for: .moved(toShelf: "Work"), names: ["Report.pdf"]) == "Moved “Report.pdf” to “Work”")
    }

    @Test func severalAreCounted() {
        let names = ["a.txt", "b.txt"]
        #expect(UndoPillText.text(for: .movedToTrash, names: names) == "Moved 2 items to the Trash")
        #expect(UndoPillText.text(for: .putBack, names: names) == "Put 2 items back")
        #expect(UndoPillText.text(for: .moved(toShelf: "Work"), names: names) == "Moved 2 items to “Work”")
    }

    @Test func nothingDoneSaysNothing() {
        #expect(UndoPillText.text(for: .movedToTrash, names: []) == nil)
        #expect(UndoPillText.text(for: .moved(toShelf: "Work"), names: []) == nil)
    }
}
