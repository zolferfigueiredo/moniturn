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

/// What a global shortcut does. The raw value is its Carbon hot key ID; 2 is the probe's.
nonisolated enum HotKeyAction: UInt32, CaseIterable {
    case picker = 1, rotate = 3

    var defaultsKey: String { self == .picker ? "shortcut" : "rotateShortcut" }
    var standard: Shortcut? { self == .picker ? .standard : nil }
}

// Carbon hot keys are the global shortcuts that need no Accessibility or Input Monitoring permission.
private var hotKeys: [HotKeyAction: EventHotKeyRef] = [:]
private let probeHotKey: UInt32 = 2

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

func setHotKey(_ shortcut: Shortcut?, for action: HotKeyAction) {
    if let hotKey = hotKeys.removeValue(forKey: action) { UnregisterEventHotKey(hotKey) }
    hotKeys[action] = shortcut.flatMap { registerHotKey($0, id: action.rawValue) }
}

/// All off while a shortcut is being recorded, so pressing any of them records it instead of acting.
func setHotKeys(on: Bool) {
    for action in HotKeyAction.allCases { setHotKey(on ? delegate.shortcut(for: action) : nil, for: action) }
}

func installHotKeyHandler() {
    var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
        var id = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                          MemoryLayout<EventHotKeyID>.size, nil, &id)
        let action = HotKeyAction(rawValue: id.id)
        MainActor.assumeIsolated {  // Carbon calls it on the main thread
            switch action {
            case .picker: screenPicker.show()
            case .rotate: delegate.rotateScreenUnderPointer()
            case nil: break
            }
        }
        return noErr
    }, 1, &pressed, nil, nil)
}
