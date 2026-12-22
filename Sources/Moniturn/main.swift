import AppKit
import UserNotifications
import os

let log = Logger(subsystem: "com.zolfer.moniturn", category: "app")

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let defaults = UserDefaults.standard
    let displays = Displays()
    var checking = false  // an update check or install is running

    /// Every setting with its default.
    static let settings: [String: Any] = ["updateEvery": 604800]

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: Self.settings)
        item.button?.image = NSImage(systemSymbolName: "display.2", accessibilityDescription: "Moniturn")
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        UNUserNotificationCenter.current().delegate = self
        installHotKeyHandler()
        setHotKeys(on: true)

        let updates = Timer(timeInterval: 3600, target: self, selector: #selector(autoCheck), userInfo: nil, repeats: true)
        updates.tolerance = 600
        RunLoop.main.add(updates, forMode: .common)
        // Back on a release, About's beta switch is forgotten, so the next beta starts with it on.
        if !isBeta(appVersion) { defaults.removeObject(forKey: "checkBetas") }
        autoCheck()
        Task { showUpdateComplete() }  // after launch finishes, not in the middle of it
    }

    func applicationWillTerminate(_ notification: Notification) { displays.turnAllOn() }

    /// The picker's is ⌃⌥⌘P until another is recorded, rotation's none until one is. Removed, either is none.
    func shortcut(for action: HotKeyAction) -> Shortcut? {
        guard let data = defaults.data(forKey: action.defaultsKey) else { return action.standard }
        return (try? JSONDecoder().decode(Shortcut?.self, from: data)) ?? nil
    }

    func setShortcut(_ shortcut: Shortcut?, for action: HotKeyAction) {
        defaults.set(try? JSONEncoder().encode(shortcut), forKey: action.defaultsKey)
        log.notice("\(action.defaultsKey, privacy: .public) = \(shortcut?.label ?? "none", privacy: .public)")
        setHotKey(shortcut, for: action)
    }
}

// One copy at a time: the one just opened (the DMG's, a build) takes over from any other.
for other in NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "") where other != .current {
    other.terminate()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// No menu bar of its own shows, but its keys still work: Cmd-W and Cmd-Q close the window in front. Quitting would
// take the menu away.
let keys = NSMenu()
for key in ["w", "q"] { keys.addItem(withTitle: "", action: #selector(NSWindow.performClose(_:)), keyEquivalent: key) }
app.mainMenu = NSMenu()
app.mainMenu?.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = keys
app.run()
