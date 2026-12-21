import AppKit

/// A screen as the menu lists it.
nonisolated struct Screen: Equatable {
    let id: CGDirectDisplayID
    var name: String
    var x: CGFloat  // its left edge: the menu goes left to right
    var lit: Bool
}

/// SkyLight lists one ID per display slot of the chip, plugged in or not. An empty slot has no vendor and no
/// model; counting those as screens that are off is what broke Rectangle's Display Mode on a MacBook Pro.
nonisolated func isRealDisplay(vendor: UInt32, model: UInt32) -> Bool { vendor != 0 || model != 0 }

/// Screens of one model are told apart left to right: two by side, more by number.
nonisolated func labels(_ screens: [Screen], in language: Language = .current) -> [CGDirectDisplayID: String] {
    var labels: [CGDirectDisplayID: String] = [:]
    for twins in Dictionary(grouping: screens, by: \.name).values {
        let sorted = twins.sorted { ($0.x, $0.id) < ($1.x, $1.id) }
        for (index, screen) in sorted.enumerated() {
            labels[screen.id] = switch sorted.count {
            case 1: screen.name
            case 2: tr(index == 0 ? "on_left" : "on_right", ["name": screen.name], in: language)
            default: tr("numbered", ["name": screen.name, "n": index + 1], in: language)
            }
        }
    }
    return labels
}

/// One display's part in a configuration. nil leaves that side alone; mirrorOf kCGNullDirectDisplay stops mirroring.
nonisolated struct Change: Equatable {
    let id: CGDirectDisplayID
    var enable: Bool?
    var mirrorOf: CGDirectDisplayID?
}

/// The configurations that turn `lit` on and every other display off, mirrored to one of them when `mirror`.
/// Screens that are off come back first, in a pass of their own, as Rectangle's Display Mode did.
nonisolated func passes(displays: [CGDirectDisplayID], off: Set<CGDirectDisplayID>, mirrors: [CGDirectDisplayID: CGDirectDisplayID],
                        main: CGDirectDisplayID, lit wanted: Set<CGDirectDisplayID>, mirror: Bool) -> [[Change]] {
    let lit = wanted.intersection(displays)
    var passes: [[Change]] = off.isEmpty ? [] : [off.sorted().map { Change(id: $0, enable: true) }]
    let master = lit.contains(main) ? main : lit.min() ?? main
    let last = displays.sorted().compactMap { id -> Change? in
        let on = lit.contains(id)
        let mirrorOf = mirror && on && lit.count > 1 && id != master ? master : kCGNullDirectDisplay
        let change = Change(id: id, enable: on ? nil : false,
                            mirrorOf: mirrors[id, default: kCGNullDirectDisplay] == mirrorOf ? nil : mirrorOf)
        return change.enable == nil && change.mirrorOf == nil ? nil : change
    }
    if !last.isEmpty { passes.append(last) }
    return passes
}

nonisolated enum Refusal: Error {
    case unavailable
    case code(Int32)
}

private typealias SetEnabled = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError
private typealias GetList = @convention(c) (UInt32, UnsafeMutablePointer<CGDirectDisplayID>?, UnsafeMutablePointer<UInt32>?) -> CGError

/// SkyLight's own calls: no public API turns a display off, or lists the displays that are off.
private func skyLight<Function>(_ names: String...) -> Function? {
    let handle = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT, which Swift doesn't import
    return names.lazy.compactMap { dlsym(handle, $0) }.first.map { unsafeBitCast($0, to: Function.self) }
}

private let setEnabled: SetEnabled? = skyLight("SLSConfigureDisplayEnabled", "CGSConfigureDisplayEnabled")
private let displayList: GetList? = skyLight("SLSGetDisplayList", "CGSGetDisplayList")

final class Displays: NSObject {
    /// False on a macOS without SkyLight's call: screens can still be mirrored, not turned off.
    static var canTurnOff: Bool { setEnabled != nil }

    /// The screens this app turned off. They leave the online list, so they are remembered here.
    private var off = Set<CGDirectDisplayID>()
    private var frames: [CGDirectDisplayID: CGRect] = [:]
    private var asleep = false

    override init() {
        super.init()
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(sleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(wake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    /// Kept by display ID, so a screen that is off, or mirrored, keeps the name it had while it showed.
    private var names: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "names") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "names") }
    }

    private func online() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        return Array(ids.prefix(Int(count)))
    }

    var mirroring: Bool { online().contains { CGDisplayMirrorsDisplay($0) != kCGNullDirectDisplay } }

    /// The screens that are on, and the ones that are off: turned off here, or plugged in and off after a sleep.
    func screens() -> [Screen] {
        let online = online()
        var names = self.names
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            names[String(id)] = screen.localizedName
            frames[id] = screen.frame
        }
        if names != self.names { self.names = names }
        var ids = [CGDirectDisplayID](repeating: 0, count: 32), count: UInt32 = 0
        if let displayList, displayList(UInt32(ids.count), &ids, &count) == .success {
            // A closed lid takes the built-in screen offline, and it isn't one to turn on.
            off.formUnion(ids.prefix(Int(count)).filter {
                !online.contains($0) && CGDisplayIsBuiltin($0) == 0
                    && isRealDisplay(vendor: CGDisplayVendorNumber($0), model: CGDisplayModelNumber($0))
            })
        }
        let list = Set(online).union(off).map {
            Screen(id: $0, name: names[String($0)] ?? "", x: frames[$0]?.minX ?? .greatestFiniteMagnitude,
                   lit: online.contains($0) && !off.contains($0))
        }.sorted { ($0.x, $0.id) < ($1.x, $1.id) }
        let named = list.enumerated().map { index, screen in
            var screen = screen
            if screen.name.isEmpty { screen.name = tr("screen", ["n": index + 1]) }
            return screen
        }
        let labels = labels(named)
        return named.map { screen in
            var screen = screen
            screen.name = labels[screen.id] ?? screen.name
            return screen
        }
    }

    /// Turns the screens in `lit` on and the rest off, mirrored when `mirror`, and says why when macOS refuses.
    func apply(lit: Set<CGDirectDisplayID>, mirror: Bool) {
        let online = online(), all = Set(online).union(off)
        guard lit != all.subtracting(off) || mirror != mirroring else { return }
        let mirrors = Dictionary(uniqueKeysWithValues: online.map { ($0, CGDisplayMirrorsDisplay($0)) })
        let steps = passes(displays: Array(all), off: off, mirrors: mirrors, main: CGMainDisplayID(), lit: lit, mirror: mirror)
        let bringsBack = !off.isEmpty
        for (index, pass) in steps.enumerated() {
            do {
                try configure(pass)
            } catch {
                // A screen unplugged while off fails the whole pass, like an empty slot: each comes back on its
                // own instead, and one that can't is gone.
                guard index == 0, bringsBack else { return failed(error) }
                for id in off { try? configure([Change(id: id, enable: true)]) }
                off = []
                return apply(lit: lit, mirror: mirror)
            }
            if index == 0, bringsBack { off = [] }
        }
        off = all.subtracting(lit)
        log.notice("on: \(lit.sorted(), privacy: .public), off: \(self.off.sorted(), privacy: .public), mirror: \(mirror, privacy: .public)")
    }

    private func configure(_ changes: [Change]) throws {
        func check(_ error: CGError) throws {
            if error != .success { throw Refusal.code(error.rawValue) }
        }
        var config: CGDisplayConfigRef?
        try check(CGBeginDisplayConfiguration(&config))
        do {
            for change in changes {
                if let enable = change.enable {
                    guard let setEnabled else { throw Refusal.unavailable }
                    try check(setEnabled(config, change.id, enable))
                }
                if let mirrorOf = change.mirrorOf { try check(CGConfigureDisplayMirrorOfDisplay(config, change.id, mirrorOf)) }
            }
        } catch {
            CGCancelDisplayConfiguration(config)
            throw error
        }
        // App only while a screen is off: quitting Moniturn, or a crash, brings it back.
        try check(CGCompleteDisplayConfiguration(config, changes.contains { $0.enable == false } ? .forAppOnly : .permanently))
    }

    private func failed(_ error: Error) {
        log.error("display change: \(String(describing: error), privacy: .public)")
        let info = switch error as? Refusal {
        case .unavailable: tr("off_unavailable")
        case .code(let code): tr("change_failed_info", ["code": code])
        case nil: error.localizedDescription
        }
        delegate.alert(tr("change_failed"), info, tr("ok"))
    }

    @objc private func sleep() { asleep = true }

    @objc private func wake() {
        asleep = false
        Task {
            try? await Task.sleep(for: .seconds(2))  // the screens come back online one by one
            screensChanged()
        }
    }

    /// Screens turned off here come back once no other screen is on, say the one in use was unplugged. Not while
    /// asleep: every screen is offline then, and Rectangle's Display Mode lost track of the ones it had turned off.
    @objc private func screensChanged() {
        guard !off.isEmpty, !asleep else { return }
        let online = online()
        guard online.allSatisfy(off.contains) else { return }
        apply(lit: Set(online).union(off), mirror: false)
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
