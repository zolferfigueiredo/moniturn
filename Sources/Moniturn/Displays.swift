import AppKit
import IOKit.graphics
import IOKit.i2c
import VirtualScreens

/// A screen as the menu lists it.
nonisolated struct Screen: Equatable {
    let id: CGDirectDisplayID
    var name: String
    var x: CGFloat  // its left edge
    var lit: Bool
    var virtual = false  // drawn by another app: never mirrored or rotated
    var locked = false  // a virtual screen that another one mirrors: listed, never changed
}

/// SkyLight lists one ID per display slot of the chip, plugged in or not. An empty slot has no vendor and no
/// model: 0 on Apple silicon, 0xFFFFFFFF (Core Graphics' answer for a display it doesn't know) on Intel. Counting
/// those as screens that are off breaks turning screens back on, on a MacBook Pro, and listed 8 screens for 2 on an
/// Intel one.
nonisolated func isRealDisplay(vendor: UInt32, model: UInt32) -> Bool {
    let none: Set<UInt32> = [0, .max]
    return !none.contains(vendor) || !none.contains(model)
}

/// The screens turned off here that are still plugged in. An Intel Mac forgets the ID of one unplugged while it's off, but
/// Displays.off keeps it, to put the screen back to sleep when its cable goes in again. `kept` have no cable to pull.
nonisolated func pluggedIn(
    _ off: Set<CGDirectDisplayID>, kept: Set<CGDirectDisplayID>, isKnown: (CGDirectDisplayID) -> Bool
) -> Set<CGDirectDisplayID> {
    off.filter { kept.contains($0) || isKnown($0) }
}

/// By name, and left to right within one model.
nonisolated func alphabetical(_ screens: [Screen]) -> [Screen] {
    screens.sorted {
        let order = $0.name.localizedStandardCompare($1.name)
        return order == .orderedSame ? ($0.x, $0.id) < ($1.x, $1.id) : order == .orderedAscending
    }
}

/// Screens of one model are told apart left to right: two by side, more by number.
nonisolated func labels(_ screens: [Screen], in language: Language = .current) -> [CGDirectDisplayID: String] {
    var labels: [CGDirectDisplayID: String] = [:]
    for twins in Dictionary(grouping: screens, by: \.name).values {
        let sorted = twins.sorted { ($0.x, $0.id) < ($1.x, $1.id) }
        for (index, screen) in sorted.enumerated() {
            labels[screen.id] =
                switch sorted.count {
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
nonisolated func keepingOneOn(
    _ wanted: Set<CGDirectDisplayID>, displays: Set<CGDirectDisplayID>, off: Set<CGDirectDisplayID>,
    main: CGDirectDisplayID
) -> Set<CGDirectDisplayID> {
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

nonisolated enum AnchorStep: Equatable { case make, dropFirst, dropAfter }

/// The hidden screen kept while the built-in one is off (see Displays.makeAnchor): made before the built-in goes off,
/// with another screen staying on for it to mirror. Dropped before the built-in comes back while another screen is
/// plugged in, even one going off, else once it's back: unplugged, the hidden one was all that was left.
nonisolated func anchorStep(
    turningOff: Bool, turningOn: Bool, othersStayOn: Bool, othersPluggedIn: Bool,
    anchored: Bool
) -> AnchorStep? {
    if turningOff, othersStayOn, !anchored { return .make }
    guard turningOn, anchored else { return nil }
    return othersPluggedIn ? .dropFirst : .dropAfter
}

/// 0, 90, 180, 270, then 0 again.
nonisolated func nextRotation(_ degrees: Int) -> Int { (degrees / 90 + 1) % 4 * 90 }

/// One display's part in a configuration. nil leaves that side alone; mirrorOf kCGNullDirectDisplay stops mirroring.
nonisolated struct Change: Equatable {
    let id: CGDirectDisplayID
    var enable: Bool?
    var mirrorOf: CGDirectDisplayID?
    var origin: CGPoint?
}

/// The configurations that turn `lit` on and every other display off, mirrored to one of them when `mirror`.
/// Screens that are off come back first, in a pass of their own. The `virtual` ones mirror nothing: the app that draws one
/// couldn't capture it then.
/// Turning off a screen that isn't the main one changes nothing for the one left, so macOS doesn't announce the change, and
/// the Dock leaves its wallpaper over the other's. Moved far away as it goes, it is announced. `places` has where each
/// screen is, or was before it was moved: macOS brings it back where it was moved to.
nonisolated func passes(
    displays: [CGDirectDisplayID], off: Set<CGDirectDisplayID>, mirrors: [CGDirectDisplayID: CGDirectDisplayID],
    main: CGDirectDisplayID, lit wanted: Set<CGDirectDisplayID>, mirror: Bool,
    virtual: Set<CGDirectDisplayID> = [], places: [CGDirectDisplayID: CGPoint] = [:]
) -> [[Change]] {
    let lit = wanted.intersection(displays)
    var passes: [[Change]] = off.isEmpty ? [] : [off.sorted().map { Change(id: $0, enable: true, origin: places[$0]) }]
    let mirrored = lit.subtracting(virtual)
    let master = mirrored.contains(main) ? main : mirrored.min() ?? main
    let last = displays.sorted().compactMap { id -> Change? in
        let on = lit.contains(id)
        let mirrorOf = mirror && on && mirrored.count > 1 && id != master ? master : kCGNullDirectDisplay
        let mirrors = mirrors[id, default: kCGNullDirectDisplay]
        // With more left on, the main one, which places are counted from, could change before it comes back.
        let moves = !on && lit.count == 1 && id != main && mirrors == kCGNullDirectDisplay && !virtual.contains(id)
        let change = Change(
            id: id, enable: on ? nil : false, mirrorOf: virtual.contains(id) || mirrors == mirrorOf ? nil : mirrorOf,
            origin: moves ? places[id].map { CGPoint(x: $0.x + 10000, y: $0.y + 10000) } : nil)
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
            let set: SetBrightness = skyLight("DisplayServicesSetBrightness")
        else { return nil }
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

/// The message, over the video cable (DDC/CI), that sets a screen's own power: 1 is on, 4 is asleep. Never 5, its power
/// button's off: some screens then only listen to that button.
nonisolated func powerMessage(on: Bool) -> [UInt8] {
    let message: [UInt8] = [0x51, 0x84, 0x03, 0xD6, 0, on ? 1 : 4]
    return message + [message.reduce(0x6E, ^)]
}

/// Puts a screen that isn't built in to sleep, or wakes it. An Intel Mac stops the picture of one turned off here but
/// not its signal, so it stayed lit, all black (seen on HDMI). A screen that doesn't know the message stays so.
private func setScreenPower(on: Bool, at framebuffer: String) {
    #if arch(x86_64)
        let port = IORegistryEntryCopyFromPath(kIOMainPortDefault, framebuffer as CFString)
        guard port != IO_OBJECT_NULL else { return }
        defer { IOObjectRelease(port) }
        var message = powerMessage(on: on), buses: IOItemCount = 0, result = kIOReturnNoDevice
        IOFBGetI2CInterfaceCount(port, &buses)
        for bus in 0..<buses where result != kIOReturnSuccess {
            var interface = io_service_t(), connect: IOI2CConnectRef?
            guard IOFBCopyI2CInterfaceForBus(port, bus, &interface) == kIOReturnSuccess else { continue }
            defer { IOObjectRelease(interface) }
            guard IOI2CInterfaceOpen(interface, 0, &connect) == kIOReturnSuccess else { continue }
            defer { IOI2CInterfaceClose(connect, 0) }
            // Three times: nothing says whether the screen got it.
            for _ in 0..<3 {
                message.withUnsafeMutableBytes { bytes in
                    var request = IOI2CRequest()
                    request.sendAddress = 0x6E
                    request.sendTransactionType = IOOptionBits(kIOI2CSimpleTransactionType)
                    request.sendBuffer = vm_address_t(bitPattern: bytes.baseAddress)
                    request.sendBytes = UInt32(bytes.count)
                    request.replyTransactionType = IOOptionBits(kIOI2CNoTransactionType)
                    result = IOI2CSendRequest(connect, 0, &request)
                    if result == kIOReturnSuccess { result = request.result }
                }
                usleep(100_000)
            }
        }
        log.notice("screen \(on ? "woken" : "put to sleep", privacy: .public) at \(framebuffer, privacy: .public): \(result, privacy: .public)")
    #endif
}

private typealias InfoDictionary = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?
private let infoDictionary: InfoDictionary? = {
    _ = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY)
    return skyLight("CoreDisplay_DisplayCreateInfoDictionary")
}()

/// A display another app draws (OpenDisplay, BetterDisplay, a streaming or HiDPI dummy) has no connector, so no
/// IODisplayLocation. That app can take it away while it's off here: OpenDisplay 1.37 gives up after about 80 seconds
/// without a picture, and its next screen has a new ID. Its vendor and model aren't 0, so isRealDisplay lets it through.
/// An AirPlay screen has no connector either, but it's macOS's own: turned off, it keeps its ID and its stream.
nonisolated func isVirtual(_ info: [String: Any]) -> Bool { info["IODisplayLocation"] == nil && !isAirPlay(info) }

nonisolated func isAirPlay(_ info: [String: Any]) -> Bool { (info["kCGDisplayIsAirPlay"] as? NSNumber)?.boolValue ?? false }

private func info(_ id: CGDirectDisplayID) -> [String: Any]? { infoDictionary?(id)?.takeRetainedValue() as? [String: Any] }

func isVirtual(_ id: CGDirectDisplayID) -> Bool { info(id).map(isVirtual) ?? false }

/// Apple silicon still reports the vendor and model of a screen that was unplugged, so isRealDisplay lets it through. Its
/// driver drops DisplayAttributes from the port as the cable goes, not as the screen powers down.
nonisolated func isUnplugged(port: [String: Any]) -> Bool {
    (port["external"] as? NSNumber)?.boolValue == true && port["DisplayAttributes"] == nil
}

private func isUnplugged(_ id: CGDirectDisplayID) -> Bool {
    guard let location = info(id)?["IODisplayLocation"] as? String else { return false }
    let port = IORegistryEntryCopyFromPath(kIOMainPortDefault, location as CFString)
    guard port != IO_OBJECT_NULL else { return false }
    defer { IOObjectRelease(port) }
    var properties: Unmanaged<CFMutableDictionary>?
    guard IORegistryEntryCreateCFProperties(port, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
        let port = properties?.takeRetainedValue() as? [String: Any]
    else { return false }
    return isUnplugged(port: port)
}

private nonisolated func drain(_ services: io_iterator_t) {
    while case let service = IOIteratorNext(services), service != IO_OBJECT_NULL { IOObjectRelease(service) }
}

/// The registry path of the port a screen is plugged into, for setScreenPower. nil for the built-in one, a screen with no
/// connector, and on Apple silicon, which cuts the signal by itself.
private func framebuffer(of id: CGDirectDisplayID) -> String? {
    #if arch(x86_64)
        guard CGDisplayIsBuiltin(id) == 0, let location = info(id)?["IODisplayLocation"] as? String else { return nil }
        var entry = IORegistryEntryCopyFromPath(kIOMainPortDefault, location as CFString)
        while entry != IO_OBJECT_NULL, IOObjectConformsTo(entry, "IOFramebuffer") == 0 {
            var parent = io_registry_entry_t()
            IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            entry = parent
        }
        guard entry != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(entry) }
        return IORegistryEntryCopyPath(entry, kIOServicePlane)?.takeRetainedValue() as String?
    #else
        return nil
    #endif
}

/// What an Intel Mac keeps online once the last screen in use is unplugged: that screen under a new ID, with no picture
/// and nothing CoreDisplay knows about it. Counted as a screen in use, it kept the screens turned off here from coming
/// back, and left the Mac with none until WindowServer was killed.
func isPlaceholder(_ id: CGDirectDisplayID) -> Bool {
    guard let infoDictionary else { return false }
    guard let info = infoDictionary(id) else { return true }
    info.release()
    return false
}

/// Whether CGDisplayIsBuiltin's answer is a yes. For an ID macOS no longer knows, a screen unplugged while off here, an
/// Intel Mac answers 0xFFFFFFFF.
nonisolated func isBuiltIn(answer: boolean_t) -> Bool { answer == 1 }

/// No public call rotates a screen. IOKit's kIOFBSetTransform needs an IOFramebuffer, which Apple silicon doesn't
/// have; MonitorPanel's MPDisplay is what System Settings itself calls, on both chips (so does displayplacer).
private func panelDisplay(_ id: CGDirectDisplayID) -> (manager: NSObject, display: NSObject)? {
    guard Bundle(path: "/System/Library/PrivateFrameworks/MonitorPanel.framework")?.load() == true,
        let manager = (NSClassFromString("MPDisplayMgr") as? NSObject.Type)?.init()
    else { return nil }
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
    /// Kept from while it's on: macOS may not know its ID while it's off here.
    private var builtInID: CGDirectDisplayID?
    private var builtInIsOff: Bool { builtInID.map(off.contains) ?? false }
    /// Where each screen that was moved as it went off was before (see passes), on Intel Macs.
    private var moved: [CGDirectDisplayID: CGPoint] = [:]
    /// Kept by ID, for the ones that are off.
    private var airPlay = Set<CGDirectDisplayID>(), virtual = Set<CGDirectDisplayID>()
    private var blackout: Task<Void, Never>?
    private var keptAsleep: Task<Void, Never>?
    private var frames: [CGDirectDisplayID: CGRect] = [:]
    private var asleep = false
    /// Off here, and on for a moment while an Intel Mac wakes (see relight).
    private var relit = Set<CGDirectDisplayID>()
    /// Every screen is black while this is held (see fadeOut).
    private var fade: CGDisplayFadeReservationToken = 0
    /// The hidden screen kept while the built-in one is off (see makeAnchor), on Intel Macs, until making one fails.
    private var anchor: VirtualScreen?
    #if arch(x86_64)
        private var anchors = true
    #else
        private var anchors = false
    #endif

    override init() {
        super.init()
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(sleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(wake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // A quit or crash while the built-in screen was off here: macOS turned it back on, but not its panel or brightness.
        if let builtIn = online().first(where: { CGDisplayIsBuiltin($0) != 0 }) {
            setPanelPower(on: true)
            setBrightness(of: builtIn, brightnessChange(wasOn: true, isOn: true, saved: savedBrightness != nil))
        }
        wakeUp(Set(asleepAt.keys.compactMap(CGDirectDisplayID.init)))
        watchCables()
    }

    /// The port of each screen put to sleep here, by ID: macOS may not find one by its ID while it's off. Kept in the
    /// defaults, so the launch after a crash wakes them.
    private var asleepAt: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "asleepAt") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue.isEmpty ? nil : newValue, forKey: "asleepAt") }
    }

    private func wakeUp(_ ids: Set<CGDirectDisplayID>) {
        for id in ids { asleepAt.removeValue(forKey: String(id)).map { setScreenPower(on: true, at: $0) } }
    }

    private func putToSleep() {
        // Another screen can be on the port by now, and in use.
        let used = Set(online().filter { !off.contains($0) }.compactMap { framebuffer(of: $0) })
        for id in off { asleepAt[String(id)].map { if !used.contains($0) { setScreenPower(on: false, at: $0) } } }
    }

    /// A signal that comes back wakes the screens put to sleep here: their cable went in again, or the Mac woke. It
    /// reaches them seconds later, at no known time, so they are told more than once.
    private func keepAsleep() {
        keptAsleep?.cancel()
        guard !asleepAt.isEmpty else { return }
        keptAsleep = Task {
            for wait in [1, 2, 3, 4] {
                try? await Task.sleep(for: .seconds(wait))
                if Task.isCancelled { return }
                putToSleep()
            }
        }
    }

    /// The driver adds an IODisplayConnect each time a cable goes in, for a screen that is off here too.
    private func watchCables() {
        #if arch(x86_64)
            let port = IONotificationPortCreate(kIOMainPortDefault)
            IONotificationPortSetDispatchQueue(port, .main)
            var plugged = io_iterator_t()
            IOServiceAddMatchingNotification(
                port, kIOMatchedNotification, IOServiceMatching("IODisplayConnect"),
                { _, plugged in
                    drain(plugged)
                    MainActor.assumeIsolated {
                        log.notice("a screen was plugged in")
                        delegate.displays.keepAsleep()
                    }
                }, nil, &plugged)
            drain(plugged)  // the ones there already: it tells of no other until they are read
        #endif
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
        if let id = anchor?.displayID {
            anchor = nil
            // Quitting: the run loop has no later turn, so this one waits for macOS to take the hidden screen away.
            let end = Date() + 2
            while isOnline(id), Date() < end { RunLoop.current.run(until: Date() + 0.05) }
        }
        apply(lit: Set(online()).union(off), mirror: mirroring)
    }

    private func isOnline(_ id: CGDirectDisplayID) -> Bool {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32), count: UInt32 = 0
        CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count)
        return ids.prefix(Int(count)).contains(id)
    }

    /// An Intel Mac can't turn its built-in screen back on once the last other screen in use is unplugged:
    /// WindowServer, left with none, throws the built-in away, and its watchdog then ends the session. So while the
    /// built-in is off, a hidden screen mirrors one that is on. Unplugged, it's what is left, and the built-in comes
    /// back. Made while the built-in is still on: made once it was off, macOS blanked the built-in for good.
    private func makeAnchor(mirroring master: CGDirectDisplayID, then next: @escaping () -> Void) -> Bool {
        guard let mode = CGDisplayCopyDisplayMode(master),
            let screen = VirtualScreen(
                name: "Moniturn", width: UInt32(mode.width), height: UInt32(mode.height),
                hiDPI: mode.pixelWidth > mode.width, refreshRate: mode.refreshRate > 0 ? mode.refreshRate : 60)
        else {
            anchors = false
            return false
        }
        anchor = screen
        let id = screen.displayID
        Task {
            var result = CGError.failure
            defer {
                log.notice("hidden screen \(id, privacy: .public) mirrors \(master, privacy: .public): \(result.rawValue, privacy: .public)")
                if result != .success {
                    // Not tried again until the next launch: next() would only come back here.
                    anchor = nil
                    anchors = false
                }
                next()
            }
            guard await waitFor({ self.isOnline(id) }) else { return }
            // A new screen starts 1 by 1, and mirroring takes the best mode both screens have: mirrored that soon, the
            // other screen went to 640 by 480, grey for seconds. Given the other's mode first, it keeps its own.
            let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
            guard
                let same = (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode])?.first(where: {
                    $0.width == mode.width && $0.height == mode.height && $0.pixelWidth == mode.pixelWidth && $0.pixelHeight == mode.pixelHeight
                })
            else { return }
            if CGDisplayCopyDisplayMode(id)?.ioDisplayModeID != same.ioDisplayModeID {
                result = configure { CGConfigureDisplayWithDisplayMode($0, id, same, nil) }
                guard result == .success else { return }
            }
            guard await waitFor({ CGDisplayBounds(id).width == CGFloat(mode.width) }) else { return result = .failure }
            // macOS can mirror it by itself, to where a screen like it was before; asked again, the call then waits
            // 10 seconds for a change that never comes.
            result = CGDisplayMirrorsDisplay(id) == master ? .success : configure { CGConfigureDisplayMirrorOfDisplay($0, id, master) }
        }
        return true
    }

    private func configure(_ change: (CGDisplayConfigRef?) -> CGError) -> CGError {
        var config: CGDisplayConfigRef?
        var result = CGBeginDisplayConfiguration(&config)
        if result == .success { result = change(config) }
        if result == .success { return CGCompleteDisplayConfiguration(config, .forAppOnly) }
        CGCancelDisplayConfiguration(config)
        return result
    }

    /// Up to 3 seconds.
    private func waitFor(_ done: () -> Bool) async -> Bool {
        for _ in 0..<60 {
            if done() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return done()
    }

    /// macOS blinks every screen once per change, and the built-in going off takes 3: the hidden screen joins, mirrors
    /// another, then the built-in goes. Kept black over all of them, for 10 seconds at most, that's one blink. Joined
    /// into fewer changes, macOS ignored the mirroring, and the hidden screen became a desktop of its own.
    private func fadeOut() {
        guard CGAcquireDisplayFadeReservation(10, &fade) == .success else { return }
        CGDisplayFade(fade, 0.25, 0, 1, 0, 0, 0, 1)
    }

    private func fadeIn() {
        guard fade != 0 else { return }
        CGDisplayFade(fade, 0.25, 1, 0, 0, 0, 0, 0)
        CGReleaseDisplayFadeReservation(fade)
        fade = 0
    }

    private func dropAnchor(then next: @escaping () -> Void) {
        guard let id = anchor?.displayID else { return next() }
        anchor = nil
        Task {
            let gone = await waitFor { !self.isOnline(id) }
            log.notice("hidden screen \(id, privacy: .public) gone: \(gone, privacy: .public)")
            next()
        }
    }

    /// Kept by display ID, so a screen that is off, or mirrored, keeps the name it had while it showed.
    private var names: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "names") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "names") }
    }

    /// A virtual screen that another one mirrors is how its app drives that one (BetterDisplay's sharper text), so it's
    /// locked: turned off, it would take the other's picture along.
    private func online(locked: Bool = false) -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        ids = ids.prefix(Int(count)).filter { $0 != anchor?.displayID && !isPlaceholder($0) }
        builtInID = ids.first { isBuiltIn(answer: CGDisplayIsBuiltin($0)) } ?? builtInID
        let mirrored = Set(ids.map(CGDisplayMirrorsDisplay))
        return ids.filter { (mirrored.contains($0) && isVirtual($0)) == locked }
    }

    /// Only mirroring between real screens: one that mirrors another app's virtual display is that app's.
    var mirroring: Bool {
        let real = online().filter { !isVirtual($0) }
        return real.contains { real.contains(CGDisplayMirrorsDisplay($0)) }
    }

    private var offAndPluggedIn: Set<CGDirectDisplayID> {
        pluggedIn(off, kept: airPlay.union(virtual).union(builtInID.map { [$0] } ?? [])) {
            isRealDisplay(vendor: CGDisplayVendorNumber($0), model: CGDisplayModelNumber($0))
        }
    }

    /// The screens that are on, and the ones that are off: turned off here, or plugged in and off after a sleep.
    /// withLocked adds the locked virtual screens, for the menu to list.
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
        airPlay.formUnion(online.filter { info($0).map(isAirPlay) ?? false })
        virtual.formUnion(online.filter { isVirtual($0) })
        if let displayList, displayList(UInt32(ids.count), &ids, &count) == .success {
            let slots = ids.prefix(Int(count)), unplugged = slots.filter { !online.contains($0) && isUnplugged($0) }
            // AirPlay ended, or the app took its virtual screen away, while it was off: macOS drops the ID, and there is
            // no screen left to turn on.
            off.subtract(airPlay.union(virtual).subtracting(slots).union(unplugged))
            // A closed lid takes the built-in screen offline, and it isn't one to turn on.
            off.formUnion(
                slots.filter {
                    !online.contains($0) && !unplugged.contains($0) && CGDisplayIsBuiltin($0) == 0 && $0 != anchor?.displayID
                        && isRealDisplay(vendor: CGDisplayVendorNumber($0), model: CGDisplayModelNumber($0)) && !isVirtual($0)
                })
        }
        let locked: [CGDirectDisplayID] = withLocked ? self.online(locked: true) : []
        let shown: [CGDirectDisplayID] = Array(Set(online).union(offAndPluggedIn)) + locked
        let list = shown.map { id in
            Screen(
                id: id, name: names[String(id)] ?? "", x: frames[id]?.minX ?? .greatestFiniteMagnitude,
                lit: locked.contains(id) || online.contains(id) && !off.contains(id),
                virtual: virtual.contains(id), locked: locked.contains(id))
        }.sorted { ($0.x, $0.id) < ($1.x, $1.id) }
        let named = list.enumerated().map { index, screen in
            var screen = screen
            if screen.name.isEmpty { screen.name = tr("screen", ["n": index + 1]) }
            return screen
        }
        let labels = labels(named)
        return alphabetical(named).map { screen in
            var screen = screen
            screen.name = labels[screen.id] ?? screen.name
            return screen
        }
    }

    /// Turns the screens in `lit` on and the rest off, mirrored when `mirror`, and says why when macOS refuses.
    /// Every change goes through here, so none of them leaves every screen off.
    func apply(lit wanted: Set<CGDirectDisplayID>, mirror: Bool, blackedOut: Bool = false) {
        if !blackedOut { blackout?.cancel() }  // a newer choice wins over one still waiting
        let online = online(), all = Set(online).union(off)
        let lit = keepingOneOn(wanted, displays: all, off: offAndPluggedIn, main: CGMainDisplayID())
        guard lit != all.subtracting(off) || mirror != mirroring else { return }
        // A mirror of another app's virtual display reads as none, so it is left as it is.
        let mirrors = Dictionary(
            uniqueKeysWithValues: online.map { id in
                (id, online.contains(CGDisplayMirrorsDisplay(id)) ? CGDisplayMirrorsDisplay(id) : kCGNullDirectDisplay)
            })
        // Off, and staying off: brought back for a moment like the others, a TV or a tablet would freeze on that picture.
        let resting = off.subtracting(lit).intersection(airPlay.union(virtual))
        let returning = off.subtracting(resting)
        var places = moved
        #if arch(x86_64)
            for id in online where !off.contains(id) && !airPlay.contains(id) { places[id] = CGDisplayBounds(id).origin }
        #endif
        let steps = passes(
            displays: Array(all.subtracting(resting)), off: returning, mirrors: mirrors, main: CGMainDisplayID(), lit: lit,
            mirror: mirror, virtual: virtual, places: places)
        let bringsBack = !returning.isEmpty
        let builtIn = builtInID.flatMap { all.contains($0) ? $0 : nil }
        let dimming = builtIn.flatMap {
            brightnessChange(wasOn: online.contains($0) && !off.contains($0), isOn: lit.contains($0), saved: savedBrightness != nil)
        }
        let others = lit.subtracting(builtIn.map { [$0] } ?? []).intersection(online)
        let step = builtIn.flatMap { id in
            anchors
                ? anchorStep(
                    turningOff: dimming == .dim, turningOn: lit.contains(id) && !(online.contains(id) && !off.contains(id)),
                    othersStayOn: !others.isEmpty, othersPluggedIn: online.contains { $0 != id }, anchored: anchor != nil) : nil
        }
        // Each comes back here once the hidden screen is there, or gone.
        let master = others.contains(CGMainDisplayID()) ? CGMainDisplayID() : others.min()
        if step == .make, let master {
            fadeOut()
            if makeAnchor(
                mirroring: master,
                then: {
                    self.apply(lit: wanted, mirror: mirror)
                    self.fadeIn()
                })
            {
                return
            }
            fadeIn()
        }
        // Kept while the built-in is only on for a moment: every screen blinks as it goes, and again as it's made anew.
        if step == .dropFirst, relit.isEmpty { return dropAnchor { self.apply(lit: wanted, mirror: mirror) } }
        let streams = online.filter { !lit.contains($0) && airPlay.union(virtual).contains($0) }
        if !blackedOut, !streams.isEmpty {
            return blackOut(streams, pointerTo: lit.intersection(online).min()) { self.apply(lit: wanted, mirror: mirror, blackedOut: true) }
        }
        // Before it goes off, while macOS still takes its ID: the screen goes dark at once, not seconds later.
        if let builtIn, dimming == .dim { setBrightness(of: builtIn, .dim) }
        // Powered before it comes on, for macOS to bring it up into a panel that is on.
        if let builtIn, lit.contains(builtIn) { setPanelPower(on: true) }
        wakeUp(lit)
        let ports = all.subtracting(lit).compactMap { id in framebuffer(of: id).map { (String(id), $0) } }
        for (index, pass) in steps.enumerated() {
            do {
                try configure(pass, someStayOff: !resting.isEmpty)
            } catch {
                // A screen unplugged while off fails the whole pass, like an empty slot: each comes back on its
                // own instead, and one that can't is gone.
                guard index == 0, bringsBack else {
                    if let builtIn, dimming == .dim {
                        setBrightness(of: builtIn, .restore)
                        anchor = nil  // the built-in stays on
                    }
                    return failed(error)
                }
                for id in returning { try? configure([Change(id: id, enable: true, origin: moved[id])], someStayOff: !resting.isEmpty) }
                off = resting
                moved = [:]
                return apply(lit: lit, mirror: mirror, blackedOut: blackedOut)
            }
            if index == 0, bringsBack { off = resting }
            moved = places.filter { id, _ in pass.contains { $0.id == id && $0.enable == false && $0.origin != nil } }
        }
        off = all.subtracting(lit)
        if dimming == .dim { setPanelPower(on: false) }
        if !ports.isEmpty { asleepAt.merge(ports) { $1 } }
        putToSleep()
        if step == .dropAfter {
            anchor = nil
            log.notice("built-in back after the last other screen went: hidden screen dropped")
        }
        if let builtIn, dimming == .restore { setBrightness(of: builtIn, .restore) }
        log.notice("on: \(lit.sorted(), privacy: .public), off: \(self.off.sorted(), privacy: .public), mirror: \(mirror, privacy: .public)")
    }

    /// Nothing tells a TV on AirPlay, or a tablet that shows a virtual screen, that its screen went off: it keeps showing
    /// the last picture it got. This makes that picture black, then calls next.
    private func blackOut(_ ids: [CGDirectDisplayID], pointerTo other: CGDirectDisplayID?, then next: @escaping () -> Void) {
        blackout = Task {
            // A screen that mirrors another has no NSScreen to cover.
            for id in ids where CGDisplayMirrorsDisplay(id) != kCGNullDirectDisplay {
                _ = configure { CGConfigureDisplayMirrorOfDisplay($0, id, kCGNullDirectDisplay) }
            }
            _ = await waitFor { ids.allSatisfy { id in NSScreen.screens.contains { $0.displayID == id } } }
            // No window covers the pointer.
            if let other, let pointer = CGEvent(source: nil)?.location, ids.contains(where: { CGDisplayBounds($0).contains(pointer) }) {
                let bounds = CGDisplayBounds(other)
                CGWarpMouseCursorPosition(CGPoint(x: bounds.midX, y: bounds.midY))
            }
            let covers = NSScreen.screens.filter { $0.displayID.map(ids.contains) ?? false }.map { screen in
                let cover = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
                cover.backgroundColor = .black
                cover.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
                cover.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
                cover.setFrame(screen.frame, display: true)
                cover.orderFrontRegardless()
                return cover
            }
            // Gone in the same turn as the screen, or macOS would move them to one that is on.
            defer { covers.forEach { $0.orderOut(nil) } }
            try? await Task.sleep(for: .seconds(1))  // for the black to reach the TV
            if !Task.isCancelled { next() }
        }
    }

    private func configure(_ changes: [Change], someStayOff: Bool) throws {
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
                if let origin = change.origin { try check(CGConfigureDisplayOrigin(config, change.id, Int32(origin.x), Int32(origin.y))) }
            }
        } catch {
            CGCancelDisplayConfiguration(config)
            throw error
        }
        // App only while a screen is off: quitting Moniturn, or a crash, brings it back.
        try check(CGCompleteDisplayConfiguration(config, someStayOff || changes.contains { $0.enable == false } ? .forAppOnly : .permanently))
    }

    private func failed(_ error: Error) {
        fadeIn()  // the alert would wait behind it
        log.error("display change: \(String(describing: error), privacy: .public)")
        let info =
            switch error as? Refusal {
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
            await relight()
            // Waking powers every screen up, the ones that are off here too.
            if builtInIsOff { setPanelPower(on: false) }
            keepAsleep()
        }
    }

    /// Before sleep, macOS tells an Intel Mac's graphics driver to take no more pictures. It undoes that on waking, but
    /// not with a screen off here: every screen stayed black, backlight on, for over a minute and a half. Turning that
    /// screen on undoes it, and turning it off again leaves it so.
    private func relight() async {
        #if arch(x86_64)
            var ids = [CGDirectDisplayID](repeating: 0, count: 32), count: UInt32 = 0
            guard let displayList, displayList(UInt32(ids.count), &ids, &count) == .success else { return }
            // Not one unplugged by now: it can't come on, and would no longer be remembered as off.
            relit.formUnion(off.intersection(ids.prefix(Int(count))).subtracting(airPlay.union(virtual)))
            guard !relit.isEmpty, !asleep else { return }
            let mirror = mirroring
            apply(lit: Set(online()).subtracting(off).union(relit), mirror: mirror)
            try? await Task.sleep(for: .seconds(2))
            if asleep { return }  // they go off after the next wake
            apply(lit: Set(online()).subtracting(off).subtracting(relit), mirror: mirror)
            relit = []
            // The built-in stays on if the last other screen was unplugged meanwhile.
            if !builtInIsOff { dropAnchor {} }
        #endif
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
