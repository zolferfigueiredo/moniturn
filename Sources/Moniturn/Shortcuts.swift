import AppKit
import Carbon.HIToolbox

/// keyCode is what Carbon registers. key is what that key types with no modifiers, for the label.
/// modifiers holds only ⌃⌥⇧⌘.
nonisolated struct Shortcut: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt
    var key: String

    static let standard = Shortcut(keyCode: UInt16(kVK_ANSI_P), modifiers: NSEvent.ModifierFlags([.control, .option, .command]).rawValue, key: "p")

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var label: String {
        let symbols = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let name = Int(keyCode) == kVK_Space ? tr("space") : Self.special[Int(keyCode)]?.name ?? key.uppercased()
        return symbols.filter { flags.contains($0.0) }.map(\.1).joined() + name
    }

    /// What a menu item takes to show it.
    var keyEquivalent: String { Self.special[Int(keyCode)]?.equivalent ?? key.lowercased() }

    // These keys type an invisible character, like 0x1D for →, so they're named by key code. A menu item shows each
    // by AppKit's function key character.
    private static let special: [Int: (name: String, equivalent: String)] = {
        var keys: [Int: (name: String, equivalent: String)] = [
            kVK_UpArrow: ("↑", "\u{F700}"), kVK_DownArrow: ("↓", "\u{F701}"), kVK_LeftArrow: ("←", "\u{F702}"),
            kVK_RightArrow: ("→", "\u{F703}"), kVK_Home: ("↖", "\u{F729}"), kVK_End: ("↘", "\u{F72B}"),
            kVK_PageUp: ("⇞", "\u{F72C}"), kVK_PageDown: ("⇟", "\u{F72D}"), kVK_ForwardDelete: ("⌦", "\u{F728}"),
            kVK_Return: ("↩", "\r"), kVK_Tab: ("⇥", "\t"), kVK_Delete: ("⌫", "\u{8}"), kVK_Escape: ("⎋", "\u{1B}"),
        ]
        let fKeys = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
        ]
        for (index, code) in fKeys.enumerated() {
            keys[code] = ("F\(index + 1)", String(UnicodeScalar(0xF704 + UInt32(index))!))
        }
        return keys
    }()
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
    let status = RegisterEventHotKey(
        UInt32(shortcut.keyCode), UInt32(modifiers), EventHotKeyID(signature: 0x4D6F6E69, id: id),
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
    InstallEventHandler(
        GetEventDispatcherTarget(),
        { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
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
