import CoreGraphics
import Testing
@testable import Moniturn

// What SkyLight reports on an M4 MacBook Air with nothing plugged in: the built-in screen, then two empty slots.
@Test func emptySlotsAreNotScreens() {
    #expect(isRealDisplay(vendor: 1552, model: 41058))
    #expect(!isRealDisplay(vendor: 0, model: 0))
}

// An Intel MacBook Pro (2015) with a screen plugged in: the built-in one, that one, then six empty slots, which
// Core Graphics answers 0xFFFFFFFF for.
@Test func emptySlotsAreNotScreensOnIntel() {
    #expect(isRealDisplay(vendor: 1552, model: 41001))
    #expect(isRealDisplay(vendor: 4268, model: 16766))
    #expect(!isRealDisplay(vendor: 0xFFFF_FFFF, model: 0xFFFF_FFFF))
}

// 0x003f003e is what WindowServer renamed a screen to when it was unplugged from an Intel MacBook Pro left with no other
// screen on: online, but nothing CoreDisplay knows about.
@MainActor @Test func aDisplayCoreDisplayKnowsNothingAboutIsAPlaceholder() {
    #expect(isPlaceholder(0x003F_003E))
    #expect(!isPlaceholder(CGMainDisplayID()))
}

// An Intel MacBook Pro answered 0xFFFFFFFF for a screen unplugged while it was off here. Read as a yes, that powered the
// built-in panel down after a sleep, with no other screen on.
@Test func aScreenThatIsGoneIsNotTheBuiltIn() {
    #expect(!isBuiltIn(answer: boolean_t(truncatingIfNeeded: 0xFFFF_FFFF)))
    #expect(!isBuiltIn(answer: 0))
    #expect(isBuiltIn(answer: 1))
}

// The ports of an M4 MacBook Air: the built-in screen's, one with a screen plugged in, and one it was unplugged from,
// whose vendor and model macOS still reports.
@Test func aScreenIsUnpluggedOnceItsPortHasNoAttributes() {
    #expect(!isUnplugged(port: ["DisplayAttributes": ["ProductAttributes": [:]]]))
    #expect(!isUnplugged(port: ["external": true, "DisplayAttributes": ["ProductAttributes": [:]]]))
    #expect(isUnplugged(port: ["external": true]))
    #expect(!isUnplugged(port: [:]))  // another driver's, which says neither
}

// 2 was unplugged from an Intel Mac while it was off, 3 is off and plugged in. 1 is the built-in screen, which macOS may not
// know while it's off.
@Test func aScreenUnpluggedWhileOffIsNotListed() {
    #expect(pluggedIn([1, 2, 3], kept: [1]) { $0 == 3 } == [1, 3])
}

// 0x003f003e is an ID no screen has.
@Test func macOSKnowsNoVendorForAScreenThatIsGone() {
    #expect(!isRealDisplay(vendor: CGDisplayVendorNumber(0x003F_003E), model: CGDisplayModelNumber(0x003F_003E)))
}

// What CoreDisplay says of a screen on a cable, a TV on AirPlay and OpenDisplay's screen on an M4 MacBook Air.
@Test func onlyOtherAppsScreensAreVirtual() {
    #expect(!isVirtual(["IODisplayLocation": "IOService:/AppleARMPE/arm-io", "kCGDisplayIsAirPlay": 0, "kCGDisplayIsVirtualDevice": 0]))
    #expect(!isVirtual(["kCGDisplayIsAirPlay": 1, "kCGDisplayIsVirtualDevice": 1]))
    #expect(isVirtual(["kCGDisplayIsAirPlay": 0, "kCGDisplayIsVirtualDevice": 1]))
}

@Test func theBuiltInGoesDarkAsItGoesOffAndGetsItsBrightnessBack() {
    #expect(brightnessChange(wasOn: true, isOn: false, saved: false) == .dim)
    #expect(brightnessChange(wasOn: false, isOn: true, saved: true) == .restore)
    #expect(brightnessChange(wasOn: true, isOn: true, saved: true) == .restore)  // left at 0 by a crash
    #expect(brightnessChange(wasOn: true, isOn: true, saved: false) == nil)
    #expect(brightnessChange(wasOn: false, isOn: false, saved: true) == nil)
}

@Test func screensOfOneModelAreToldApart() {
    let built = Screen(id: 1, name: "Built-in Retina Display", x: 0, lit: true)
    let twins = [Screen(id: 3, name: "External Screen", x: 3840, lit: true), Screen(id: 2, name: "External Screen", x: 1710, lit: false)]
    #expect(labels([built] + twins, in: .en) == [1: "Built-in Retina Display", 2: "External Screen (left)", 3: "External Screen (right)"])
    let three = twins + [Screen(id: 4, name: "External Screen", x: 0, lit: true)]
    #expect(labels(three, in: .en) == [4: "External Screen (1)", 2: "External Screen (2)", 3: "External Screen (3)"])
}

@Test func screensAreListedAlphabetically() {
    let screens = [
        Screen(id: 5, name: "TV", x: 0, lit: true), Screen(id: 3, name: "External Screen", x: 3840, lit: true),
        Screen(id: 4, name: "External Screen", x: 1710, lit: false), Screen(id: 1, name: "built-in Retina Display", x: 9000, lit: true),
    ]
    #expect(alphabetical(screens).map(\.id) == [1, 4, 3, 5])
}

@Test func turningScreensOff() {
    #expect(
        passes(displays: [1, 2, 3], off: [], mirrors: [:], main: 1, lit: [1], mirror: false)
            == [[Change(id: 2, enable: false), Change(id: 3, enable: false)]])
}

// Off screens come back in a pass of their own, before another goes off.
@Test func turningScreensBackOn() {
    #expect(passes(displays: [1, 2, 3], off: [3], mirrors: [:], main: 1, lit: [1, 2, 3], mirror: false) == [[Change(id: 3, enable: true)]])
    #expect(
        passes(displays: [1, 2, 3], off: [3], mirrors: [:], main: 1, lit: [1, 3], mirror: false)
            == [[Change(id: 3, enable: true)], [Change(id: 2, enable: false)]])
}

@Test func mirroring() {
    #expect(passes(displays: [1, 2], off: [], mirrors: [:], main: 1, lit: [1, 2], mirror: true) == [[Change(id: 2, mirrorOf: 1)]])
    #expect(
        passes(displays: [1, 2], off: [], mirrors: [2: 1], main: 1, lit: [1, 2], mirror: false)
            == [[Change(id: 2, mirrorOf: kCGNullDirectDisplay)]])
    // With the main screen going off, the others mirror the first one left.
    #expect(
        passes(displays: [1, 2, 3], off: [], mirrors: [:], main: 1, lit: [2, 3], mirror: true)
            == [[Change(id: 1, enable: false), Change(id: 3, mirrorOf: 2)]])
}

// 16 is OpenDisplay's: turned off and on like the others, never mirrored, not even as the main screen.
@Test func virtualScreensAreNeverMirrored() {
    #expect(passes(displays: [1, 2, 16], off: [], mirrors: [:], main: 1, lit: [1, 2], mirror: false, virtual: [16]) == [[Change(id: 16, enable: false)]])
    #expect(
        passes(displays: [1, 2, 16], off: [16], mirrors: [:], main: 16, lit: [1, 2, 16], mirror: true, virtual: [16])
            == [[Change(id: 16, enable: true)], [Change(id: 2, mirrorOf: 1)]])
    // With one real screen left there is nothing to mirror.
    #expect(
        passes(displays: [1, 2, 16], off: [], mirrors: [2: 1], main: 1, lit: [2, 16], mirror: true, virtual: [16])
            == [[Change(id: 1, enable: false), Change(id: 2, mirrorOf: kCGNullDirectDisplay)]])
}

// The Dock left a screen's wallpaper over the built-in one of an Intel MacBook Pro, unless that screen also moved as it went
// off. It then came back where it had been moved to.
@Test func aScreenIsMovedAsItGoesOffAndPutBackAsItComesOn() {
    let places: [CGDirectDisplayID: CGPoint] = [1: .zero, 2: CGPoint(x: 1280, y: -640)]
    #expect(
        passes(displays: [1, 2], off: [], mirrors: [:], main: 1, lit: [1], mirror: false, places: places)
            == [[Change(id: 2, enable: false, origin: CGPoint(x: 11280, y: 9360))]])
    #expect(
        passes(displays: [1, 2], off: [2], mirrors: [:], main: 1, lit: [1, 2], mirror: false, places: places)
            == [[Change(id: 2, enable: true, origin: CGPoint(x: 1280, y: -640))]])
}

// With the main screen going off the others move anyway, a mirror has no place of its own, and with two left on the main
// one can change before it comes back.
@Test func onlyAScreenThatLeavesTheMainOneAloneIsMoved() {
    let places: [CGDirectDisplayID: CGPoint] = [1: .zero, 2: CGPoint(x: 1280, y: 0), 3: CGPoint(x: 3840, y: 0)]
    #expect(passes(displays: [1, 2], off: [], mirrors: [:], main: 1, lit: [2], mirror: false, places: places) == [[Change(id: 1, enable: false)]])
    #expect(
        passes(displays: [1, 2], off: [], mirrors: [2: 1], main: 1, lit: [1], mirror: false, places: places)
            == [[Change(id: 2, enable: false, mirrorOf: kCGNullDirectDisplay)]])
    #expect(
        passes(displays: [1, 2, 3], off: [], mirrors: [:], main: 1, lit: [1, 2], mirror: false, places: places)
            == [[Change(id: 3, enable: false)]])
}

// A screen unplugged since the menu opened isn't configured.
@Test func screensThatAreGoneAreLeftOut() {
    #expect(passes(displays: [1, 2], off: [], mirrors: [:], main: 1, lit: [1, 2, 9], mirror: false).isEmpty)
}

// Turning off the only screen on turns one that is off on instead; with none off, the main one stays on.
@Test func oneScreenAlwaysStaysOn() {
    #expect(keepingOneOn([], displays: [1, 2, 3], off: [3, 2], main: 1) == [2])
    #expect(keepingOneOn([9], displays: [1, 2], off: [], main: 1) == [1])
    #expect(keepingOneOn([], displays: [2], off: [], main: 1) == [2])
    #expect(keepingOneOn([1, 9], displays: [1, 2], off: [2], main: 1) == [1])
    #expect(keepingOneOn([], displays: [], off: [], main: 1).isEmpty)
}

// The bytes an external screen slept and woke to.
@Test func powerMessages() {
    #expect(powerMessage(on: false) == [0x51, 0x84, 0x03, 0xD6, 0, 4, 0x6A])
    #expect(powerMessage(on: true) == [0x51, 0x84, 0x03, 0xD6, 0, 1, 0x6F])
}

@Test func rotationCycles() {
    #expect([0, 90, 180, 270].map(nextRotation) == [90, 180, 270, 0])
}

@Test func pickerRowsLikeRectangle() {
    let rows = pickerOptions(count: 3, canTurnOff: true)
    #expect(
        rows.map { pickerTitle($0, in: .en) } == [
            "Screen 1 Only", "Screen 2 Only", "Screen 3 Only", "Screens 1 + 2", "Screens 1 + 3",
            "Screens 2 + 3", "Screens 1 + 2 + 3", "Mirror All Screens",
        ])
    // Without SkyLight's call nothing can go off: all of them, or mirrored.
    #expect(pickerOptions(count: 2, canTurnOff: false) == [PickerOption(screens: [0, 1], mirror: false), PickerOption(screens: [0, 1], mirror: true)])
    #expect(pickerOptions(count: 1, canTurnOff: true) == [PickerOption(screens: [0], mirror: false)])
    #expect(!pickerOptions(count: 2, canTurnOff: true, canMirror: false).contains { $0.mirror })  // one of them virtual
}

@Test func theHiddenScreenComesBeforeTheBuiltInGoesAndGoesBeforeItComesBack() {
    #expect(anchorStep(turningOff: true, turningOn: false, othersStayOn: true, othersPluggedIn: true, anchored: false) == .make)
    #expect(anchorStep(turningOff: true, turningOn: false, othersStayOn: true, othersPluggedIn: true, anchored: true) == nil)
    #expect(anchorStep(turningOff: false, turningOn: true, othersStayOn: true, othersPluggedIn: true, anchored: true) == .dropFirst)
    #expect(anchorStep(turningOff: false, turningOn: true, othersStayOn: false, othersPluggedIn: false, anchored: true) == .dropAfter)  // unplugged
    #expect(anchorStep(turningOff: false, turningOn: true, othersStayOn: true, othersPluggedIn: true, anchored: false) == nil)
    #expect(anchorStep(turningOff: false, turningOn: false, othersStayOn: true, othersPluggedIn: true, anchored: true) == nil)
}

// External only, then built-in only: the external one is going off but still plugged in, so the hidden screen goes first.
@Test func theHiddenScreenGoesFirstWhileAnotherScreenIsPluggedIn() {
    #expect(anchorStep(turningOff: false, turningOn: true, othersStayOn: false, othersPluggedIn: true, anchored: true) == .dropFirst)
}
