import AppKit
import IOKit.graphics

/// A screen as the menu lists it.
nonisolated struct Screen: Equatable {
    let id: CGDirectDisplayID
    var name: String
    var x: CGFloat  // its left edge: the menu goes left to right
    var lit: Bool
    var locked = false  // another app's virtual screen: listed, never changed
}

/// SkyLight lists one ID per display slot of the chip, plugged in or not. An empty slot has no vendor and no
/// model: 0 on Apple silicon, 0xFFFFFFFF (Core Graphics' answer for a display it doesn't know) on Intel. Counting
/// those as screens that are off breaks turning screens back on, on a MacBook Pro, and listed 8 screens for 2 on an
/// Intel one.
nonisolated func isRealDisplay(vendor: UInt32, model: UInt32) -> Bool {
    let none: Set<UInt32> = [0, .max]
    return !none.contains(vendor) || !none.contains(model)
}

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

/// The screens to keep on, never none: with none of `wanted` left, a screen that is off comes on instead (turning off
/// the only screen on swaps to another), else the main one stays on.
nonisolated func keepingOneOn(_ wanted: Set<CGDirectDisplayID>, displays: Set<CGDirectDisplayID>, off: Set<CGDirectDisplayID>,
                              main: CGDirectDisplayID) -> Set<CGDirectDisplayID> {
    let lit = wanted.intersection(displays)
    guard lit.isEmpty else { return lit }
    let other = off.intersection(displays).min() ?? (displays.contains(main) ? main : displays.min())
    return other.map { [$0] } ?? []
}

nonisolated enum BrightnessChange: Equatable { case dim, restore }

/// The built-in screen's brightness goes to 0 as it goes off here, and back once it's on: so does a level left saved
/// by a quit or a crash while it was off.
nonisolated func brightnessChange(wasOn: Bool, isOn: Bool, saved: Bool) -> BrightnessChange? {
    if wasOn, !isOn { return .dim }
    return isOn && saved ? .restore : nil
}

/// 0, 90, 180, 270, then 0 again.
nonisolated func nextRotation(_ degrees: Int) -> Int { (degrees / 90 + 1) % 4 * 90 }

/// One display's part in a configuration. nil leaves that side alone; mirrorOf kCGNullDirectDisplay stops mirroring.
nonisolated struct Change: Equatable {
    let id: CGDirectDisplayID
    var enable: Bool?
    var mirrorOf: CGDirectDisplayID?
}

/// The configurations that turn `lit` on and every other display off, mirrored to one of them when `mirror`.
/// Screens that are off come back first, in a pass of their own.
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

private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32

/// An Intel Mac's built-in screen turned off here goes black with its backlight still lit (a 2015 MacBook Pro on
/// macOS 15): a brightness of 0 puts that out too, as Apple silicon does on its own.
private let brightness: (get: GetBrightness, set: SetBrightness)? = {
    #if arch(x86_64)
    _ = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    guard let get: GetBrightness = skyLight("DisplayServicesGetBrightness"),
          let set: SetBrightness = skyLight("DisplayServicesSetBrightness") else { return nil }
    return (get, set)
    #else
    return nil
    #endif
}()

/// The built-in panel's power, set through its driver. An Intel Mac's driver blanks a built-in screen turned off here
/// but leaves its panel powered: lit, at times with a red line down it. 0 powers the panel down, as display sleep
/// does; 2 is on.
private func setPanelPower(on: Bool) {
    #if arch(x86_64)
    let panel = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleBacklightDisplay"))
    guard panel != IO_OBJECT_NULL else { return }
    defer { IOObjectRelease(panel) }
    func read(_ key: String) -> Int32 {
        var value: Int32 = -1, low: Int32 = 0, high: Int32 = 0
        IODisplayGetIntegerRangeParameter(panel, 0, key as CFString, &value, &low, &high)
        return value
    }
    let was = read("dsyp"), wanted: Int32 = on ? 2 : 0
    guard was != wanted else { return }
    let result = IODisplaySetIntegerParameter(panel, 0, "dsyp" as CFString, wanted)
    IODisplayCommitParameters(panel, 0)
    log.notice("panel power \(was, privacy: .public) to \(wanted, privacy: .public): \(result, privacy: .public), backlight \(read("bklt"), privacy: .public)")
    #endif
}

private typealias InfoDictionary = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?
private let infoDictionary: InfoDictionary? = {
    _ = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY)
    return skyLight("CoreDisplay_DisplayCreateInfoDictionary")
}()

/// A display another app draws (OpenDisplay, BetterDisplay, a streaming or HiDPI dummy) has no connector, so no
/// IODisplayLocation. It belongs to that app: turning it off here made it come back under a new ID, and a list of
/// 4 screens for 3. Its vendor and model aren't 0, so isRealDisplay lets it through.
func isVirtual(_ id: CGDirectDisplayID) -> Bool {
    guard let info = infoDictionary?(id)?.takeRetainedValue() as? [String: Any] else { return false }
    return info["IODisplayLocation"] == nil
}

/// No public call rotates a screen. IOKit's kIOFBSetTransform needs an IOFramebuffer, which Apple silicon doesn't
/// have; MonitorPanel's MPDisplay is what System Settings itself calls, on both chips (so does displayplacer).
private func panelDisplay(_ id: CGDirectDisplayID) -> (manager: NSObject, display: NSObject)? {
    guard Bundle(path: "/System/Library/PrivateFrameworks/MonitorPanel.framework")?.load() == true,
          let manager = (NSClassFromString("MPDisplayMgr") as? NSObject.Type)?.init() else { return nil }
    let withID = NSSelectorFromString("displayWithID:")
    guard manager.responds(to: withID) else { return nil }
    typealias WithID = @convention(c) (NSObject, Selector, Int32) -> Unmanaged<NSObject>?
    let display = unsafeBitCast(manager.method(for: withID), to: WithID.self)(manager, withID, Int32(bitPattern: id))
    return display.map { (manager, $0.takeUnretainedValue()) }
}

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
        // A quit or crash while the built-in screen was off here: macOS turned it back on, but not its panel or brightness.
        if let builtIn = online().first(where: { CGDisplayIsBuiltin($0) != 0 }) {
            setPanelPower(on: true)
            setBrightness(of: builtIn, brightnessChange(wasOn: true, isOn: true, saved: savedBrightness != nil))
        }
    }

    /// The built-in screen's brightness from before it went off here. Kept in the defaults: macOS brings the screen
    /// back by itself after a crash, but not its brightness, so the next launch does.
    private var savedBrightness: Float? {
        get { (UserDefaults.standard.object(forKey: "builtInBrightness") as? NSNumber)?.floatValue }
        set { UserDefaults.standard.set(newValue, forKey: "builtInBrightness") }
    }

    private func setBrightness(of id: CGDirectDisplayID, _ change: BrightnessChange?) {
        guard let brightness, let change else { return }
        switch change {
        case .dim:
            // A level already saved is the one from before: dimmed twice (a retry, a restore that failed), the
            // second would save the 0.
            var level: Float = 0
            if savedBrightness == nil {
                guard brightness.get(id, &level) == 0 else { return }
                savedBrightness = level
            }
            _ = brightness.set(id, 0)
        case .restore:
            guard let level = savedBrightness, brightness.set(id, level) == 0 else { return }
            savedBrightness = nil
        }
    }

    /// Before quitting: macOS would turn the screens back on by itself, but the built-in one would stay at 0.
    func turnAllOn() {
        guard !off.isEmpty else { return }
        apply(lit: Set(online()).union(off), mirror: mirroring)
    }

    /// Kept by display ID, so a screen that is off, or mirrored, keeps the name it had while it showed.
    private var names: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "names") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "names") }
    }

    private func online(virtual: Bool = false) -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        return ids.prefix(Int(count)).filter { isVirtual($0) == virtual }
    }

    /// Only mirroring between screens listed here: a screen mirroring another app's virtual display is that app's.
    var mirroring: Bool {
        let online = online()
        return online.contains { online.contains(CGDisplayMirrorsDisplay($0)) }
    }

    /// The screens that are on, and the ones that are off: turned off here, or plugged in and off after a sleep.
    /// withLocked adds other apps' virtual screens, for the menu to list.
    func screens(withLocked: Bool = false) -> [Screen] {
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
                    && isRealDisplay(vendor: CGDisplayVendorNumber($0), model: CGDisplayModelNumber($0)) && !isVirtual($0)
            })
        }
        let locked: [CGDirectDisplayID] = withLocked ? self.online(virtual: true) : []
        let shown: [CGDirectDisplayID] = Array(Set(online).union(off)) + locked
        let list = shown.map { id in
            Screen(id: id, name: names[String(id)] ?? "", x: frames[id]?.minX ?? .greatestFiniteMagnitude,
                   lit: locked.contains(id) || online.contains(id) && !off.contains(id), locked: locked.contains(id))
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
    /// Every change goes through here, so none of them leaves every screen off.
    func apply(lit wanted: Set<CGDirectDisplayID>, mirror: Bool) {
        let online = online(), all = Set(online).union(off)
        let lit = keepingOneOn(wanted, displays: all, off: off, main: CGMainDisplayID())
        guard lit != all.subtracting(off) || mirror != mirroring else { return }
        // A mirror of another app's virtual display reads as none, so it is left as it is.
        let mirrors = Dictionary(uniqueKeysWithValues: online.map { id in
            (id, online.contains(CGDisplayMirrorsDisplay(id)) ? CGDisplayMirrorsDisplay(id) : kCGNullDirectDisplay)
        })
        let steps = passes(displays: Array(all), off: off, mirrors: mirrors, main: CGMainDisplayID(), lit: lit, mirror: mirror)
        let bringsBack = !off.isEmpty
        let builtIn = all.first { CGDisplayIsBuiltin($0) != 0 }
        let dimming = builtIn.flatMap {
            brightnessChange(wasOn: online.contains($0) && !off.contains($0), isOn: lit.contains($0), saved: savedBrightness != nil)
        }
        // Before it goes off, while macOS still takes its ID: the screen goes dark at once, not seconds later.
        if let builtIn, dimming == .dim { setBrightness(of: builtIn, .dim) }
        // Powered before it comes on, for macOS to bring it up into a panel that is on.
        if let builtIn, lit.contains(builtIn) { setPanelPower(on: true) }
        for (index, pass) in steps.enumerated() {
            do {
                try configure(pass)
            } catch {
                // A screen unplugged while off fails the whole pass, like an empty slot: each comes back on its
                // own instead, and one that can't is gone.
                guard index == 0, bringsBack else {
                    if let builtIn, dimming == .dim { setBrightness(of: builtIn, .restore) }
                    return failed(error)
                }
                for id in off { try? configure([Change(id: id, enable: true)]) }
                off = []
                return apply(lit: lit, mirror: mirror)
            }
            if index == 0, bringsBack { off = [] }
        }
        off = all.subtracting(lit)
        if dimming == .dim { setPanelPower(on: false) }
        if let builtIn, dimming == .restore { setBrightness(of: builtIn, .restore) }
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

    func canRotate(_ id: CGDirectDisplayID) -> Bool {
        !isVirtual(id) && panelDisplay(id)?.display.value(forKey: "canChangeOrientation") as? Bool ?? false
    }

    func rotate(_ id: CGDirectDisplayID, to degrees: Int) {
        guard let panel = panelDisplay(id) else { return }  // the menu offers only screens canRotate passed
        let wasMirroring = mirroring
        let set = NSSelectorFromString("setOrientation:")
        typealias SetOrientation = @convention(c) (NSObject, Selector, Int32) -> Void
        unsafeBitCast(panel.display.method(for: set), to: SetOrientation.self)(panel.display, set, Int32(degrees))
        log.notice("rotate \(id, privacy: .public) to \(degrees, privacy: .public)")
        // macOS sometimes turns mirroring on after a rotation (displayplacer undoes it too). The rotation finishes
        // on its own time, so this looks once it has.
        Task {
            try? await Task.sleep(for: .seconds(3))
            if !wasMirroring, mirroring { apply(lit: Set(screens().filter(\.lit).map(\.id)), mirror: false) }
        }
    }

    @objc private func sleep() { asleep = true }

    @objc private func wake() {
        asleep = false
        Task {
            try? await Task.sleep(for: .seconds(2))  // the screens come back online one by one
            screensChanged()
            // Waking powers every panel up, the built-in one too while it's off here.
            if off.contains(where: { CGDisplayIsBuiltin($0) != 0 }) { setPanelPower(on: false) }
        }
    }

    /// Screens turned off here come back once no other screen is on, say the one in use was unplugged. Not while
    /// asleep: every screen is offline then, and acting on that loses track of the ones turned off here.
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
