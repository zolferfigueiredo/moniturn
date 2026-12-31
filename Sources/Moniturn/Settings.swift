import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Built when Settings or About opens, and let go when it closes, so its views don't stay in memory.
var settingsWindow: NSWindow?

func makeSettingsWindow() -> NSWindow {
    let tabs = NSTabViewController()
    tabs.tabStyle = .toolbar
    // The window takes each tab's height as it shows.
    func add(_ key: String, _ symbol: String, _ view: some View) {
        let page = NSHostingController(rootView: view.frame(width: 420))
        page.sizingOptions = .preferredContentSize
        page.title = tr(key)
        let item = NSTabViewItem(viewController: page)
        item.identifier = key
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        tabs.addTabViewItem(item)
    }
    add("general", "gearshape", GeneralSettings())
    // Unchanged otherwise, so only a new language draws it again.
    add("about_tab", "info.circle", Redrawn { AboutView().id(Language.current) })
    let window = NSWindow(contentViewController: tabs)
    window.styleMask = [.titled, .closable]
    window.toolbarStyle = .preference
    window.isReleasedWhenClosed = false
    window.delegate = delegate
    window.center()
    return window
}

extension AppDelegate: NSWindowDelegate {
    // showTab builds it again on the next open.
    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === settingsWindow { settingsWindow = nil }
    }
}

extension AppDelegate {
    @objc func showSettings() { showTab("general") }

    @objc func showAbout() { showTab("about_tab") }

    func showTab(_ tab: String) {
        if settingsWindow == nil { settingsWindow = makeSettingsWindow() }
        if let tabs = settingsWindow?.contentViewController as? NSTabViewController {
            tabs.selectedTabViewItemIndex = tabs.tabView.indexOfTabViewItem(withIdentifier: tab)
        }
        settingsWindow?.openInFront()
    }

    /// The tabs were named in the old language. The window takes its title from a tab as it opens.
    func renameTabs() {
        guard let tabs = settingsWindow?.contentViewController as? NSTabViewController else { return }
        for item in tabs.tabViewItems {
            item.label = tr(item.identifier as? String ?? "")
            item.viewController?.title = item.label
        }
        settingsWindow?.title = tabs.tabViewItems[tabs.selectedTabViewItemIndex].label
    }
}

/// Drawn again whenever a setting changes, so it shows it in the language picked.
struct Redrawn<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var changes = 0

    var body: some View {
        let _ = changes
        content().onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in changes += 1 }
    }
}

struct GeneralSettings: View {
    var body: some View {
        Redrawn {
            Form {
                Section(tr("app")) {
                    // Each language is named in itself, so it can always be found.
                    Picker(tr("language"), selection: Binding(get: { Language.current }, set: { delegate.chooseLanguage($0) })) {
                        ForEach(Language.allCases, id: \.self) { Text("\($0.flag) \($0.name)").tag($0) }
                    }
                    LabeledContent(tr("picker")) { ShortcutView(action: .picker) }
                    LabeledContent {
                        ShortcutView(action: .rotate)
                    } label: {
                        Text(tr("rotate_next"))
                        Text(tr("rotate_shortcut_info"))  // a grouped Form shows the second Text smaller, in grey
                    }
                    Toggle(isOn: Binding(get: { sendsUsageData() }, set: { setUsageData($0) })) {
                        Text(tr("usage_data"))
                        Text(tr("usage_data_note"))
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}

struct ShortcutView: NSViewRepresentable {
    let action: HotKeyAction
    func makeNSView(context: Context) -> ShortcutField { ShortcutField(action) }
    func updateNSView(_ field: ShortcutField, context: Context) { field.show() }
    // Its own size, not the width offered: a row with a shorter label offered more, which moved its field left.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: ShortcutField, context: Context) -> CGSize? { field.fittingSize }
}

/// A button that records the shortcut, and a ✕ that removes it. It has to take ⌘ or ⌃, and be free in other apps
/// and in Moniturn's other shortcut.
final class ShortcutField: NSStackView {
    private let action: HotKeyAction
    private let button = NSButton(title: "", target: nil, action: nil)
    private let remove = NSButton(
        image: NSImage(systemSymbolName: "xmark", accessibilityDescription: tr("remove_shortcut"))!,
        target: nil, action: nil)
    private var recorder: Any?

    init(_ action: HotKeyAction) {
        self.action = action
        super.init(frame: .zero)
        button.target = self
        button.action = #selector(toggleRecording)
        button.widthAnchor.constraint(equalToConstant: 156).isActive = true
        remove.target = self
        remove.action = #selector(clear)
        remove.isBordered = false
        remove.widthAnchor.constraint(equalToConstant: 16).isActive = true
        // The ✕ keeps its place while hidden, so the button doesn't move when a shortcut comes or goes.
        detachesHiddenViews = false
        addView(button, in: .leading)
        addView(remove, in: .leading)
        show()
    }

    required init?(coder: NSCoder) { nil }

    // Closing the window mid-recording would leave the shortcut off.
    override func viewDidMoveToWindow() {
        if window == nil { stop() }
    }

    func show(refused: String? = nil) {
        let shortcut = Moniturn.delegate.shortcut(for: action)
        button.title = refused ?? (recorder != nil ? tr("press_shortcut") : shortcut?.label ?? tr("record_shortcut"))
        button.contentTintColor = refused == nil ? nil : .systemOrange
        button.toolTip = tr("shortcut_tip")
        remove.toolTip = tr("remove_shortcut")
        remove.isHidden = shortcut == nil
    }

    @objc private func toggleRecording() {
        guard recorder == nil else { return stop() }
        setHotKeys(on: false)
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.record(event)
            return nil
        }
        show()
    }

    private func stop() {
        guard let recorder else { return }
        NSEvent.removeMonitor(recorder)
        self.recorder = nil
        setHotKeys(on: true)
        show()
    }

    // Needing ⌘ or ⌃ keeps the shortcut from swallowing typing in every app. One that is refused says why, and
    // recording goes on for another try. Delete removes it, Escape cancels.
    private func record(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        let shortcut = Shortcut(keyCode: event.keyCode, modifiers: flags.rawValue, key: event.characters(byApplyingModifiers: []) ?? "")
        // The other shortcuts are off while recording, so isTaken can't see them.
        let ours = HotKeyAction.allCases.filter { $0 != action }.compactMap { Moniturn.delegate.shortcut(for: $0) }
        if Int(event.keyCode) == kVK_Delete && flags.isEmpty {
            Moniturn.delegate.setShortcut(nil, for: action)
        } else if Int(event.keyCode) != kVK_Escape {
            let refused =
                shortcut.key.isEmpty || flags.isDisjoint(with: [.command, .control])
                ? tr("shortcut_tip")
                : ours.contains(shortcut) || isTaken(shortcut) ? tr("shortcut.taken") : nil
            if let refused {
                NSSound.beep()
                return show(refused: refused)
            }
            Moniturn.delegate.setShortcut(shortcut, for: action)
        }
        stop()
    }

    @objc private func clear() {
        stop()
        Moniturn.delegate.setShortcut(nil, for: action)
        show()
    }
}

extension NSWindow {
    /// macOS can refuse to activate a menu bar app while another app is in use, and then leaves its window behind that
    /// app's. Ordered front regardless, it is seen anyway.
    func openInFront() {
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }
}
