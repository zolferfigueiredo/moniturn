import AppKit
import ServiceManagement

extension AppDelegate {
    // Opening the app again (its Dock shortcut, Spotlight, Finder) shows the menu at the pointer. That also reaches
    // it when the notch hides the menu bar icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMenu()
        return false
    }

    /// The shortcut's menu, at the pointer.
    func showMenu() {
        item.menu?.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    // Rebuilt on every open, so the screens and the login item state are always current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult
        func action(_ title: String, _ selector: Selector, key: String = "", on: Bool = false, enabled: Bool = true) -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: selector, keyEquivalent: key)
            entry.target = self
            entry.state = on ? .on : .off
            entry.isEnabled = enabled
            menu.addItem(entry)
            return entry
        }

        action(tr("settings"), #selector(showSettings), key: ",").image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(.separator())
        let listed = displays.screens(withLocked: true), screens = listed.filter { !$0.locked }, lit = screens.filter(\.lit).count
        for screen in listed {
            // Turning off the last screen on turns another on instead (Displays.apply), so it needs another screen.
            let entry = action(screen.name, #selector(toggleScreen), on: screen.lit, enabled: !screen.locked && screens.count > 1)
            entry.representedObject = screen.id
            if screen.locked {
                // macOS 14.0 to 14.3 has no subtitle: the title says it.
                if #available(macOS 14.4, *) { entry.subtitle = tr("virtual_screen") } else { entry.title += " (\(tr("virtual_screen")))" }
            }
        }
        action(tr("arrange"), #selector(arrangeScreens), enabled: listed.count > 1)
        menu.addItem(.separator())
        action(tr("mirror"), #selector(toggleMirror), on: displays.mirroring, enabled: screens.filter { !$0.virtual }.count > 1)
        action(tr("all_on"), #selector(turnAllOn), enabled: lit < screens.count)

        let rotateKey = self.shortcut(for: .rotate)
        func angles(_ id: CGDirectDisplayID) -> NSMenu {
            let angles = NSMenu()
            let current = Int(CGDisplayRotation(id))
            for (title, tag) in [(tr("rotate_next"), -1), ("0°", 0), ("90°", 90), ("180°", 180), ("270°", 270)] {
                let entry = NSMenuItem(title: title, action: #selector(rotateScreen), keyEquivalent: "")
                entry.target = self
                entry.tag = tag  // -1: the next angle
                entry.state = tag == current ? .on : .off
                entry.representedObject = id
                if tag == -1, let rotateKey {
                    entry.keyEquivalent = rotateKey.keyEquivalent
                    entry.keyEquivalentModifierMask = rotateKey.flags
                }
                angles.addItem(entry)
                if tag == -1 { angles.addItem(.separator()) }
            }
            return angles
        }
        let rotatable = screens.filter { $0.lit && displays.canRotate($0.id) }
        if !rotatable.isEmpty {
            let rotate = NSMenuItem(title: tr("rotate"), action: nil, keyEquivalent: "")
            // One screen to rotate: its angles straight away.
            rotate.submenu = rotatable.count == 1 ? angles(rotatable[0].id) : NSMenu()
            if rotatable.count > 1 {
                for screen in rotatable { rotate.submenu?.addItem(withTitle: screen.name, action: nil, keyEquivalent: "").submenu = angles(screen.id) }
            }
            menu.addItem(rotate)
        }
        menu.addItem(.separator())

        // Registering from anywhere else (a build folder in /tmp) would point the login item at a bundle that disappears.
        action(
            tr("login"), #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled,
            enabled: Bundle.main.bundlePath.hasPrefix("/Applications/"))
        action(tr("dock"), #selector(toggleDock), on: inDock())
        menu.addItem(.separator())
        action(tr("about"), #selector(showAbout)).image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
        menu.addItem(.separator())
        // While an update installs, and until Reopen, its step stands in, in plain text that greys out:
        // the bold "Update available!" still looked clickable.
        let check = action(UpdateProgress.underway ?? tr("check"), #selector(checkNow), enabled: !checking && UpdateProgress.underway == nil)
        if let version = availableUpdate, UpdateProgress.underway == nil {
            check.attributedTitle = updateAvailableTitle(version)
            check.image = updateAvailableIcon()
        } else {
            check.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
        }
        let choices = NSMenu()
        choices.autoenablesItems = false
        let hourly = offersHourly(appVersion, defaults) ? [(3600, tr("hourly"))] : []
        for (seconds, name) in hourly + [(86400, tr("daily")), (604800, tr("weekly")), (0, tr("never"))] {
            let entry = NSMenuItem(title: name, action: #selector(chooseUpdateCheck), keyEquivalent: "")
            entry.target = self
            entry.tag = seconds
            entry.state = defaults.integer(forKey: "updateEvery") == seconds ? .on : .off
            choices.addItem(entry)
        }
        let auto = NSMenuItem(title: tr("auto"), action: nil, keyEquivalent: "")
        auto.submenu = choices
        auto.image = NSImage(size: NSSize(width: 16, height: 16))  // a blank image lines the title up with the icon rows
        menu.addItem(auto)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: tr("quit"), action: #selector(NSApplication.terminate), keyEquivalent: "q")
        quit.image = NSImage(systemSymbolName: "xmark.square", accessibilityDescription: nil)
        quit.target = NSApp
        menu.addItem(quit)
        showImages(menu)
    }

    private var lit: Set<CGDirectDisplayID> { Set(displays.screens().filter(\.lit).map(\.id)) }

    @objc func toggleScreen(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? CGDirectDisplayID else { return }
        displays.apply(lit: lit.symmetricDifference([id]), mirror: displays.mirroring)
    }

    @objc func rotateScreen(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? CGDirectDisplayID else { return }
        displays.rotate(id, to: sender.tag < 0 ? nextRotation(Int(CGDisplayRotation(id))) : sender.tag)
    }

    /// The rotation shortcut's: the screen the pointer is on turns to its next angle. A beep where none can.
    func rotateScreenUnderPointer() {
        var id = CGDirectDisplayID(), count: UInt32 = 0
        guard let point = CGEvent(source: nil)?.location, CGGetDisplaysWithPoint(point, 1, &id, &count) == .success,
            count == 1, displays.canRotate(id)
        else { return NSSound.beep() }
        displays.rotate(id, to: nextRotation(Int(CGDisplayRotation(id))))
    }

    @objc func toggleMirror() {
        let mirroring = displays.mirroring
        displays.apply(lit: mirroring ? lit : Set(displays.screens().map(\.id)), mirror: !mirroring)
    }

    // System Settings shows its Arrange… button only while more than one screen is connected.
    @objc func arrangeScreens() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension?arrangementSection")!)
    }

    @objc func turnAllOn() {
        displays.apply(lit: Set(displays.screens().map(\.id)), mirror: displays.mirroring)
    }

    @objc func chooseUpdateCheck(_ sender: NSMenuItem) {
        setUpdateEvery(sender.tag, in: defaults)
        log.notice("updateEvery = \(sender.tag, privacy: .public)")
    }

    func chooseLanguage(_ language: Language) {
        defaults.set(language.rawValue, forKey: "language")
        log.notice("language = \(language.rawValue, privacy: .public)")
        renameTabs()
    }

    // The restart blinks the screen and the menu bar, so it's asked first. Cancel changes nothing.
    @objc func toggleDock() {
        guard alert(tr("dock_restart_title"), tr("dock_restart_text"), tr("dock_restart"), tr("cancel")) else { return }
        toggleDockTile()
    }

    @objc func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            log.error("launch at login: \(error.localizedDescription, privacy: .public)")
        }
        if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}

// macOS 27 hides menu item images unless an item asks to show its own (preferredImageVisibility = .visible, 1).
// Set by key, as the macOS 26 SDK has no such property.
func showImages(_ menu: NSMenu) {
    guard #available(macOS 27, *) else { return }
    for item in menu.items {
        if item.image != nil { item.setValue(1, forKey: "preferredImageVisibility") }
        if let submenu = item.submenu { showImages(submenu) }
    }
}
