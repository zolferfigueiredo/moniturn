<p align="center">
  <img src="Icon/icon.png" width="128" height="128" alt="Moniturn icon">
</p>

<h1 align="center">Moniturn</h1>

<h3 align="center">Pick which screens stay on.</h3>

<p align="center">
  Turn your Mac's screens off and on, or mirror them, from the menu bar.<br>
  No cable to pull: press ⌃⌥⌘P and pick.
</p>

<p align="center">
  <a href="https://github.com/zolferfigueiredo/moniturn/releases/latest"><img src="https://img.shields.io/github/v/release/zolferfigueiredo/moniturn" alt="Latest release"></a>
  <a href="https://www.swift.org"><img src="https://img.shields.io/badge/Swift-6.2-orange" alt="Swift 6.2"></a>
  <img src="https://img.shields.io/badge/Platform-macOS%2014%2B-blue" alt="macOS 14 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="MIT license"></a>
  <a href="https://github.com/zolferfigueiredo/moniturn/actions/workflows/ci.yml"><img src="https://github.com/zolferfigueiredo/moniturn/actions/workflows/ci.yml/badge.svg?event=pull_request" alt="CI status"></a>
  <img src="https://img.shields.io/badge/Languages-12-blue" alt="12 languages">
</p>

<p align="center">
  <a href="https://github.com/zolferfigueiredo/moniturn/releases/latest"><b>Download for macOS</b></a>
  &nbsp;·&nbsp;
  <a href="https://moniturn.zolfer.com/">Website</a>
</p>

## Install

1. Download `Moniturn-<version>.dmg` from the [latest release](https://github.com/zolferfigueiredo/moniturn/releases/latest).
2. Open it and drag **Moniturn** to **Applications**. It is signed and notarized, so macOS asks once before the first launch.
3. Open Moniturn. Its icon shows in the menu bar, and ⌃⌥⌘P opens the screen picker.

With Homebrew:

```sh
brew tap zolferfigueiredo/moniturn https://github.com/zolferfigueiredo/moniturn
brew install --cask moniturn
```

You need macOS 14 or later. Keep Moniturn in Applications: **Launch at login** and updates only work from there.

## Features

- **Turns a screen off without unplugging it.** The screen goes dark and your windows move to the screens left on. It works for a TV on AirPlay too.
- **A picker on ⌃⌥⌘P.** Every set of screens to keep on, then **Mirror All Screens**, with a big number on each screen so you know which is which. Press the shortcut again to move down the list, and let go to apply it, like Cmd+Tab. Arrows, Return and Escape work too.
- **The menu bar menu.** Each screen by its name, in alphabetical order, with a checkmark while it is on: click it to turn it off or on. Turning off the only screen on turns another one on instead. **Arrange screens…** under them opens Displays in System Settings to drag them into place. **Mirror screens** and **Turn all screens on** sit below.
- **Screens are named, not numbered.** Two screens of one model get "(left)" and "(right)".
- **Safe to quit.** Quitting Moniturn, or a crash, turns every screen back on. So does unplugging the last screen that was on.
- **Rotates screens.** **Rotate** in the menu turns a screen to the next angle (0°, 90°, 180°, 270°), or straight to one. A shortcut you record in **Settings** turns the screen under the pointer to its next angle.
- **Handles virtual screens too.** Screens another app draws, like OpenDisplay or BetterDisplay, turn off and on like the others. OpenDisplay disconnects when its screen stays off for more than about a minute: connect it again there to get it back. Moniturn never mirrors or rotates virtual screens, and one that another screen mirrors shows greyed out as **Virtual screen**.
- **Your shortcuts.** Record others in **Settings**, or remove them.
- **12 languages**, picked in **Settings**, the Mac's own by default.
- **Updates itself** from GitHub releases: daily, weekly or never: daily by default in a beta, weekly in a final version. A beta also has hourly, which stays once you pick it. Before you choose, the question lists what's new in each version since yours, in your language.

## Default shortcuts

| Shortcut | What it does |
|---|---|
| ⌃⌥⌘P | Opens the screen picker, or moves down it while it is open |
| ↑ ↓ | Moves through the picker |
| Return | Applies the setup picked |
| Escape | Closes the picker without a change |

## How it works

- macOS has no public way to turn a screen off, so Moniturn uses `SLSConfigureDisplayEnabled`, a private call in macOS's SkyLight framework, through `dlsym`. Mirroring uses Core Graphics' public `CGConfigureDisplayMirrorOfDisplay`.
- A screen turned off is changed for Moniturn only (`CGCompleteDisplayConfiguration` with `.forAppOnly`), which is why quitting brings it back.
- An Intel Mac keeps sending a signal to a screen that is off, so Moniturn puts an external one to sleep with a DDC/CI message over the video cable, and wakes it before it comes back. A screen that doesn't know the message stays lit, all black.
- When an Intel Mac wakes, the screens that are off come on for a few seconds, then go off again: with one off, macOS would leave every screen black.
- To find screens that stay off after a sleep, Moniturn reads SkyLight's display list and keeps only real displays. That list also holds the chip's empty display slots (vendor 0, model 0), which are never shown as screens. On Apple silicon a slot keeps the vendor and model of a screen that was unplugged, so Moniturn also checks that its port still has a screen on it. An Intel Mac forgets a screen that was unplugged while it was off, and then Moniturn no longer lists it either.
- It stores its settings and each screen's name in its own preferences (`com.zolfer.moniturn`).
- Over the network it reads `latest.json` from this repo's latest GitHub release, downloads the DMG when you update, and counts the copies in use.
- For that count, a random ID made for this copy, that it was installed, updated or used that week, Moniturn's version, the macOS version and the chip type go to `stats.zolfer.com`: when it's first opened, when it's updated and otherwise once a week. No name, screen or shortcut is sent, your IP address isn't stored with it, and the data is deleted after 2 years. **Send usage data** in **Settings** turns it off, which also deletes the ID.

## Build from source

You need Xcode 26 (Swift 6.2) on macOS 15 or later.

```sh
./run.sh                # builds a debug Moniturn.app in .cache/run and opens it
swift test              # the tests
./scripts/build.sh      # tests, a universal release app and dist/Moniturn-<version>.dmg, signed ad hoc
./scripts/install.sh    # the same, then installs that app in /Applications and opens it
```

`./scripts/build.sh app` stops at the unsigned `dist/dmg/Moniturn.app`, and `./scripts/build.sh dmg` signs it (with `SIGN_ID`, else ad hoc) and makes the DMG. `scripts/dmg-layout.sh` saves the DMG window's layout once; run it again only when the background or the icon spots change.

## Release

A pull request that raises the version in `Info.plist` and merges to `main` is a release. `dev` works the same way for betas, which become pre-releases: both change only through a pull request. GitHub builds the app, and the self-hosted runner on the maintainer's Mac (run by Deploydz) signs it with Developer ID, notarizes it and publishes the DMG and `latest.json` as a GitHub release (`scripts/release.sh`). The release's text is the English notes, and `latest.json` carries the notes of every version (betas only in a beta), which the app shows before it updates.

Each version's notes are `release-notes/<version>.json`: its `version`, its `date` and, for each of the 12 languages, the same lines saying what changed. Write it in the pull request that raises the version, or CI fails.

## Uninstall

```sh
brew uninstall --zap --cask moniturn
```

Or quit Moniturn, delete it from Applications, and delete `~/Library/Preferences/com.zolfer.moniturn.plist`. If you turned on **Launch at login**, turn it off first.

## Disclaimer

Turning screens off relies on a private macOS call. A macOS update may stop it working; mirroring would still work, and Moniturn says so when macOS refuses.

## License

[MIT](LICENSE)

---

<p align="center">
  If Moniturn is useful to you, please consider giving it a ⭐<br>
  It helps other people with more than one screen find it. Thank you!
</p>

<p align="center">
  Made with ❤️ by <a href="https://zolfer.com">zolfer.com</a>
</p>
