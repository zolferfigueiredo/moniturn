import AppKit
import Foundation
import Testing
@testable import Moniturn

@Test(arguments: [
    ("0.1.3", "0.1.2", true),
    ("0.1.10", "0.1.9", true),  // numeric, not alphabetical
    ("1.0.0", "0.9.9", true),
    ("0.1.2", "0.1.2", false),
    ("0.1.1", "0.1.2", false),
    ("0.12.0", "0.12.0-widgets-beta.1", true),  // the release after its betas
    ("0.12.0-widgets-beta.1", "0.12.0", false),
    ("0.12.0-widgets-beta.2", "0.12.0-widgets-beta.1", true),
    ("0.12.0-widgets-beta.10", "0.12.0-widgets-beta.2", true),
    ("0.11.2", "0.12.0-widgets-beta.1", false),  // a fix on main isn't offered to the beta
])
func newerVersion(remote: String, local: String, expected: Bool) {
    #expect(isNewer(remote, than: local) == expected)
}

@Test func betaFindsTheNewestRelease() {
    let list = #"[{"tag_name": "v0.11.5"}, {"tag_name": "v0.12.0-widgets-beta.10"}, {"tag_name": "v0.12.0-widgets-beta.9"}]"#
    #expect(newestVersion(inReleases: Data(list.utf8)) == "0.12.0-widgets-beta.10")
    #expect(newestVersion(inReleases: Data(#"[{"tag_name": "v0.12.0-widgets-beta.3"}, {"tag_name": "v0.12.0"}]"#.utf8)) == "0.12.0")
    #expect(newestVersion(inReleases: Data(#"{"message": "API rate limit exceeded"}"#.utf8)) == nil)
    #expect(isBeta("0.12.0-widgets-beta.1") && !isBeta("0.12.0"))
}

@Test func releaseNotesOfTheVersionsAfterThisOne() {
    let json = Data(
        #"""
        {"version": "0.13.0", "notes": [
          {"version": "0.13.0", "date": "2027-01-10", "en": ["Thirteen"], "fr": ["Treize"]},
          {"version": "0.12.1", "en": ["Twelve one"]},
          {"version": "0.12.0", "date": "2026-12-21", "en": ["Twelve"], "fr": ["Douze"]}]}
        """#.utf8)
    #expect(
        releaseNotes(in: json, after: "0.12.0", upTo: "0.13.0", language: "fr") == [
            ReleaseNote(version: "0.13.0", date: "2027-01-10", lines: ["Treize"]),
            ReleaseNote(version: "0.12.1", date: nil, lines: ["Twelve one"]),  // English when the language is missing
        ])
    #expect(releaseNotes(in: json, after: "0.11.1", upTo: "0.12.1", language: "en").map(\.version) == ["0.12.1", "0.12.0"])
    // A release from before the notes, or none fetched.
    #expect(releaseNotes(in: Data(#"{"version": "0.13.0"}"#.utf8), after: "0.12.0", upTo: "0.13.0", language: "en").isEmpty)
    #expect(releaseNotes(in: nil, after: "0.12.0", upTo: "0.13.0", language: "en").isEmpty)
}

@Test func updateCheckSchedule() {
    let now = Date.now, hour: TimeInterval = 3600, day = 24 * hour
    #expect(updateCheckIsDue(last: nil, every: day, now: now))
    #expect(!updateCheckIsDue(last: nil, every: 0, now: now))
    #expect(!updateCheckIsDue(last: now - 23 * hour, every: day, now: now))
    #expect(updateCheckIsDue(last: now - 25 * hour, every: day, now: now))
    #expect(!updateCheckIsDue(last: now - 6 * day, every: 7 * day, now: now))
    #expect(updateCheckIsDue(last: now - 7 * day, every: 7 * day, now: now))
}

@MainActor @Test func menuImagesShowOnMacOS27() {
    guard #available(macOS 27, *) else { return }
    let icon = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    icon.image = NSImage(size: NSSize(width: 16, height: 16))
    let parent = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    parent.submenu = NSMenu()
    parent.submenu?.addItem(icon)
    let menu = NSMenu()
    menu.addItem(parent)
    showImages(menu)
    #expect(icon.value(forKey: "preferredImageVisibility") as? Int == 1)
    #expect(parent.value(forKey: "preferredImageVisibility") as? Int == 0)  // no image, left to AppKit
}

@Test(arguments: [true, false])
func betaSwitchStaysInTheRelease(on: Bool) {
    let suite = "MoniturnTests.betaSwitch.\(on)", defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    rememberBeta("0.12.0-widgets-beta.1", in: defaults)  // a beta's first launch
    #expect(checksBetas(defaults))
    defaults.set(on, forKey: "checkBetas")  // About's switch
    for version in ["0.12.0", "0.13.0-widgets-beta.1"] { rememberBeta(version, in: defaults) }
    #expect(defaults.object(forKey: "checkBetas") != nil && checksBetas(defaults) == on)
}

@Test func whoNeverRanABetaIsNotOfferedOne() {
    let suite = "MoniturnTests.noBeta", defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    rememberBeta("0.12.0", in: defaults)
    #expect(defaults.object(forKey: "checkBetas") == nil && !checksBetas(defaults))
}

@Test func betaAndReleaseAreOfferedTheNext() {
    let newest = { (tags: String) in newestVersion(inReleases: Data(tags.utf8)) }
    #expect(newest(#"[{"tag_name": "v0.13.0-widgets-beta.1"}, {"tag_name": "v0.12.0"}]"#) == "0.13.0-widgets-beta.1")
    #expect(isNewer("0.13.0-widgets-beta.1", than: "0.12.0"))  // a release with the switch on
    #expect(newest(#"[{"tag_name": "v0.12.0"}, {"tag_name": "v0.12.0-widgets-beta.1"}]"#) == "0.12.0")
    #expect(isNewer("0.12.0", than: "0.12.0-widgets-beta.1"))  // a beta, its release
}

@Test func hourlyIsForBetasUntilItIsPicked() {
    let defaults = UserDefaults(suiteName: "hourly-test")!
    defer { defaults.removePersistentDomain(forName: "hourly-test") }
    #expect(offersHourly("1.0.0-beta.1", defaults) && !offersHourly("1.0.0", defaults))
    setUpdateEvery(3600, in: defaults)
    #expect(defaults.integer(forKey: "updateEvery") == 3600 && offersHourly("1.0.0", defaults))
    setUpdateEvery(86400, in: defaults)
    #expect(defaults.integer(forKey: "updateEvery") == 86400 && offersHourly("1.0.0", defaults))
}
