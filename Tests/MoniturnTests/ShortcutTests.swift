import AppKit
import Carbon.HIToolbox
import Testing
@testable import Moniturn

// An arrow types 0x1D or so with no modifiers, which showed as nothing: ⌃⌥⇧ alone.
@Test func shortcutsNameKeysThatTypeNoCharacter() {
    let flags = NSEvent.ModifierFlags([.control, .option, .shift]).rawValue
    let right = Shortcut(keyCode: UInt16(kVK_RightArrow), modifiers: flags, key: "\u{1D}")
    #expect(right.label == "⌃⌥⇧→" && right.keyEquivalent == "\u{F703}")
    #expect(Shortcut(keyCode: UInt16(kVK_F5), modifiers: flags, key: "\u{10}").label == "⌃⌥⇧F5")
    #expect(Shortcut.standard.label == "⌃⌥⌘P" && Shortcut.standard.keyEquivalent == "p")
}
