import Foundation
import Testing
@testable import SeashellCore

struct SettingChoicesTests {
    @Test func defaults() {
        #expect(Theme.standard == .system)
        #expect(LargeFileLimit.standard == .gb1)
        #expect(ShakeSensitivity.standard == .normal)
    }

    @Test func panelShortcuts() {
        #expect(PanelShortcut.standard == .controlOptionS)
        #expect(PanelShortcut.off.key == nil)
        #expect(PanelShortcut.controlOptionS.key?.code == 1)
        #expect(PanelShortcut.controlOptionCommandS.key?.modifiers == UInt32(0x1000 | 0x0800 | 0x0100))
        #expect(PanelShortcut.allCases.map(\.name) == ["⌃⌥S", "⌃⌥⌘S", "⌃⌥Z", "Off"])
    }

    @Test func newNoteShortcuts() {
        #expect(NewNoteShortcut.standard == .controlOptionN)
        #expect(NewNoteShortcut.off.key == nil)
        #expect(NewNoteShortcut.off.letter == nil)
        #expect(NewNoteShortcut.controlOptionN.key?.code == 45)
        #expect(NewNoteShortcut.controlOptionCommandN.key?.modifiers == UInt32(0x1000 | 0x0800 | 0x0100))
        #expect(NewNoteShortcut.allCases.map(\.name) == ["⌃⌥N", "⌃⌥⌘N", "Off"])
        // Neither can clash with one that opens the panel.
        #expect(!PanelShortcut.allCases.compactMap(\.key?.code).contains(45))
    }

    @Test func largeFileLimits() {
        #expect(LargeFileLimit.allCases.map(\.bytes) == [500_000_000, 1_000_000_000, 5_000_000_000, nil])
    }

    @Test func normalShakeIsTheOriginal() {
        let normal = ShakeSensitivity.normal.detector
        let original = ShakeDetector()
        #expect(normal?.reversalsNeeded == original.reversalsNeeded)
        #expect(normal?.minimumSwing == original.minimumSwing)
        #expect(normal?.window == original.window)
    }

    @Test func offWatchesNoShakes() {
        #expect(ShakeSensitivity.off.detector == nil)
    }

    @Test func gentleShakesWithLess() {
        let small: [Double] = [0, 20, 0, 20]
        var gentle = ShakeSensitivity.gentle.detector!
        #expect(ShakeDetectorTests.shakes(&gentle, through: small, over: 0.3).count == 1)
        var normal = ShakeSensitivity.normal.detector!
        #expect(ShakeDetectorTests.shakes(&normal, through: small, over: 0.3).isEmpty)
    }

    @Test func firmNeedsMore() {
        var firm = ShakeSensitivity.firm.detector!
        #expect(ShakeDetectorTests.shakes(&firm, through: [0, 40, 0, 40, 0], over: 0.4).isEmpty)
        firm.reset()
        #expect(ShakeDetectorTests.shakes(&firm, through: [0, 40, 0, 40, 0, 40], over: 0.5, start: 10).count == 1)
    }
}
