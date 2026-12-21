import AppKit
import Carbon.HIToolbox

/// keyCode is what Carbon registers. key is what that key types with no modifiers, for the label.
/// modifiers holds only ⌃⌥⇧⌘.
nonisolated struct Shortcut: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt
    var key: String

    static let standard = Shortcut(keyCode: UInt16(kVK_ANSI_P), modifiers: NSEvent.ModifierFlags([.command, .option]).rawValue, key: "p")

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var label: String {
        let symbols = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let scalar = key.unicodeScalars.first?.value ?? 0
        // AppKit types the keys with no character as private use scalars from 0xF700.
        let name = switch scalar {
        case 0xF704...0xF726: "F\(scalar - 0xF703)"
        case 0xF700: "↑"
        case 0xF701: "↓"
        case 0xF702: "←"
        case 0xF703: "→"
        case 0x20: tr("space")
        case 0x0D: "↩"
        case 0x09: "⇥"
        case 0x7F: "⌫"
        default: key.uppercased()
        }
        return symbols.filter { flags.contains($0.0) }.map(\.1).joined() + name
    }
}

// Carbon hot keys are the global shortcuts that need no Accessibility or Input Monitoring permission.
private var hotKey: EventHotKeyRef?
private let pickerHotKey: UInt32 = 1, probeHotKey: UInt32 = 2

func registerHotKey(_ shortcut: Shortcut, id: UInt32) -> EventHotKeyRef? {
    let modifiers = [(NSEvent.ModifierFlags.command, cmdKey), (.shift, shiftKey), (.option, optionKey), (.control, controlKey)]
        .reduce(0) { shortcut.flags.contains($1.0) ? $0 | UInt32($1.1) : $0 }
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(modifiers), EventHotKeyID(signature: 0x4D6F6E69, id: id),
                                     GetEventDispatcherTarget(), 0, &ref)
    return status == noErr ? ref : nil
}

/// Whether another app holds `shortcut`: registering it fails then.
func isTaken(_ shortcut: Shortcut) -> Bool {
    guard let probe = registerHotKey(shortcut, id: probeHotKey) else { return true }
    UnregisterEventHotKey(probe)
    return false
}

/// nil while a shortcut is being recorded, so pressing it records it instead of opening the picker.
func setHotKey(_ shortcut: Shortcut?) {
    if let hotKey { UnregisterEventHotKey(hotKey) }
    hotKey = shortcut.flatMap { registerHotKey($0, id: pickerHotKey) }
}

func installHotKeyHandler() {
    var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetEventDispatcherTarget(), { _, _, _ in
        MainActor.assumeIsolated { screenPicker.show() }  // Carbon calls it on the main thread
        return noErr
    }, 1, &pressed, nil, nil)
}
