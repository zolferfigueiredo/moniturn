import AppKit
import Carbon.HIToolbox

/// One row of the picker: the screens to keep on, by their place in the list, or all of them mirrored.
nonisolated struct PickerOption: Equatable {
    let screens: [Int]
    let mirror: Bool
}

/// Every set of screens to keep on, fewest first, then all of them mirrored.
// ponytail: every subset, so 5 screens give 32 rows; trim to singles plus all if anyone has that many.
nonisolated func pickerOptions(count: Int, canTurnOff: Bool, canMirror: Bool = true) -> [PickerOption] {
    let all = Array(0..<count)
    var subsets: [[Int]] = [all]
    if canTurnOff {
        subsets = (1..<(1 << count)).map { (mask: Int) -> [Int] in all.filter { mask & (1 << $0) != 0 } }
        subsets.sort { (a: [Int], b: [Int]) -> Bool in a.count != b.count ? a.count < b.count : a.lexicographicallyPrecedes(b) }
    }
    var options = subsets.map { PickerOption(screens: $0, mirror: false) }
    if count > 1, canMirror { options.append(PickerOption(screens: all, mirror: true)) }
    return options
}

nonisolated func pickerTitle(_ option: PickerOption, in language: Language = .current) -> String {
    let numbers = option.screens.map { String($0 + 1) }
    return option.mirror ? tr("mirror_all", in: language)
        : numbers.count == 1 ? tr("only", ["n": numbers[0]], in: language)
        : tr("several", ["list": numbers.joined(separator: " + ")], in: language)
}

let screenPicker = ScreenPicker()

/// The shortcut's list of screen setups, with each screen's number shown on it.
/// Pressing the shortcut again moves down the list, and letting go of its keys then applies the setup, like Cmd+Tab.
final class ScreenPicker {
    private var panel: PickerPanel?
    private var badges: [NumberBadge] = []

    func show() {
        if let panel { return panel.selectNext() }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        let displays = delegate.displays, screens = displays.screens(), ids = screens.map(\.id)
        // No screen to list, so nothing to pick, and pressing the shortcut again divided by no rows.
        guard !screens.isEmpty else { return }
        let real = screens.indices.filter { !screens[$0].virtual }
        let options = pickerOptions(count: screens.count, canTurnOff: Displays.canTurnOff, canMirror: real.count > 1)
        let current = PickerOption(screens: screens.indices.filter { screens[$0].lit }, mirror: displays.mirroring)
        let rows = options.map { (title: pickerTitle($0), subtitle: ($0.mirror ? real : $0.screens).map { screens[$0].name }.joined(separator: ", ")) }
        let panel = PickerPanel(rows: rows, selected: options.firstIndex(of: current) ?? 0, screen: screen,
                                onChoose: { [weak self] index in
                                    self?.close()
                                    // The window server only learns the picker is gone once the main thread is next
                                    // idle, and turning a screen off can hold that thread for seconds (9 on an Intel
                                    // MacBook Pro): changed at once, the picker stayed frozen on the screen left on.
                                    Task {
                                        try? await Task.sleep(for: .milliseconds(100))
                                        displays.apply(lit: Set(options[index].screens.map { ids[$0] }), mirror: options[index].mirror)
                                    }
                                },
                                onCancel: { [weak self] in self?.close() })
        self.panel = panel
        badges = NSScreen.screens.compactMap { screen in
            screen.displayID.flatMap { ids.firstIndex(of: $0) }.map { NumberBadge(number: $0 + 1, screen: screen) }
        }
        badges.forEach { $0.orderFrontRegardless() }
        panel.makeKeyAndOrderFront(nil)
    }

    private func close() {
        let panel = self.panel
        self.panel = nil
        panel?.dismiss()
        badges.forEach { $0.orderOut(nil) }
        badges = []
    }
}

/// A screen's number, big in its middle, while the picker is open.
private final class NumberBadge: NSPanel {
    static let size: CGFloat = 180

    override var canBecomeKey: Bool { false }

    init(number: Int, screen: NSScreen) {
        let frame = NSRect(x: screen.frame.midX - Self.size / 2, y: screen.frame.midY - Self.size / 2, width: Self.size, height: Self.size)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        level = .floating
        hasShadow = true
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let box = NSView(frame: NSRect(origin: .zero, size: frame.size))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.black.cgColor
        box.layer?.borderColor = NSColor.white.cgColor
        box.layer?.borderWidth = 6
        box.layer?.cornerRadius = 28
        box.layer?.cornerCurve = .continuous

        let label = NSTextField(labelWithString: String(number))
        label.font = .systemFont(ofSize: 110, weight: .bold)
        label.textColor = .white
        label.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        ])
        contentView = box
    }
}

private final class PickerPanel: NSPanel {
    private static let rowHeight: CGFloat = 40
    private static let padding: CGFloat = 6
    private let onChoose: (Int) -> Void
    private let onCancel: () -> Void
    private var rows: [PickerRow] = []
    private var selectedIndex = 0
    private var cycled = false
    private var flagsMonitor: Any?

    override var canBecomeKey: Bool { true }

    init(rows items: [(title: String, subtitle: String)], selected: Int, screen: NSScreen,
         onChoose: @escaping (Int) -> Void, onCancel: @escaping () -> Void) {
        self.onChoose = onChoose
        self.onCancel = onCancel
        let listHeight = CGFloat(items.count) * Self.rowHeight
        // Just below the screen's number, so the number stays visible. Five or more screens give more rows than
        // fit there, so the list scrolls.
        let top = screen.frame.midY - NumberBadge.size / 2 - 16
        let bottom = screen.visibleFrame.minY + 8
        let room = max(top - bottom - Self.padding * 2, Self.rowHeight * 5)
        let size = NSSize(width: 320, height: min(listHeight, room) + Self.padding * 2)
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: max(bottom, top - size.height), width: size.width, height: size.height)

        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        level = .floating
        hasShadow = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let container = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        container.material = .hudWindow
        container.blendingMode = .behindWindow
        container.state = .active
        container.wantsLayer = true
        container.layer?.cornerRadius = 12
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true

        let scrollView = NSScrollView(frame: NSRect(x: Self.padding, y: Self.padding,
                                                    width: size.width - Self.padding * 2, height: size.height - Self.padding * 2))
        scrollView.drawsBackground = false
        scrollView.scrollerStyle = .overlay
        // No scroll bar, and no room kept for one, unless the list is cut off.
        scrollView.hasVerticalScroller = listHeight > room
        scrollView.tile()
        let list = FlippedView(frame: NSRect(x: 0, y: 0, width: scrollView.contentSize.width, height: listHeight))
        for (index, item) in items.enumerated() {
            // Hovering selects without scrolling: scrolling to the row under the pointer fights every scroll.
            let row = PickerRow(title: item.title, subtitle: item.subtitle,
                                onHover: { [weak self] in self?.select(index, scroll: false) },
                                onClick: { [weak self] in self?.onChoose(index) })
            row.frame = NSRect(x: 0, y: CGFloat(index) * Self.rowHeight, width: list.frame.width, height: Self.rowHeight)
            list.addSubview(row)
            rows.append(row)
        }
        scrollView.documentView = list
        container.addSubview(scrollView)
        contentView = container
        select(selected, scroll: true)

        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            if let self, self.cycled, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                self.onChoose(self.selectedIndex)
            }
            return event
        }
    }

    func selectNext() {
        cycled = true
        select((selectedIndex + 1) % rows.count, scroll: true)
    }

    func dismiss() {
        if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
        flagsMonitor = nil
        orderOut(nil)
    }

    override func resignKey() {
        super.resignKey()
        onCancel()
    }

    // The shortcut's keys may still be held, so they don't stop the arrows.
    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case kVK_UpArrow: select((selectedIndex + rows.count - 1) % rows.count, scroll: true)
        case kVK_DownArrow: select((selectedIndex + 1) % rows.count, scroll: true)
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space: onChoose(selectedIndex)
        case kVK_Escape: onCancel()
        default: break
        }
    }

    private func select(_ index: Int, scroll: Bool) {
        guard rows.indices.contains(index) else { return }
        selectedIndex = index
        for (i, row) in rows.enumerated() { row.setSelected(i == index) }
        if scroll { rows[index].scrollToVisible(rows[index].bounds) }
    }
}

/// Lays the rows out from the top, so a scrolling list starts at its first row.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class PickerRow: NSView {
    private let onHover: () -> Void
    private let onClick: () -> Void
    private let titleField: NSTextField
    private let subtitleField: NSTextField

    init(title: String, subtitle: String, onHover: @escaping () -> Void, onClick: @escaping () -> Void) {
        self.onHover = onHover
        self.onClick = onClick
        titleField = NSTextField(labelWithString: title)
        subtitleField = NSTextField(labelWithString: subtitle)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous

        titleField.font = .systemFont(ofSize: 13, weight: .medium)
        subtitleField.font = .systemFont(ofSize: 11)
        for field in [titleField, subtitleField] {
            field.lineBreakMode = .byTruncatingTail
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        let stack = NSStackView(views: [titleField, subtitleField])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(title), \(subtitle)")
        setSelected(false)
    }

    required init?(coder: NSCoder) { nil }

    func setSelected(_ selected: Bool) {
        layer?.backgroundColor = selected ? NSColor.selectedContentBackgroundColor.cgColor : nil
        titleField.textColor = selected ? .selectedMenuItemTextColor : .labelColor
        subtitleField.textColor = selected ? .selectedMenuItemTextColor : .secondaryLabelColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onHover() }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }

    override func accessibilityPerformPress() -> Bool {
        onClick()
        return true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
