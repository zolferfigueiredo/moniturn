# Moniturn: Display Mode as its own menu bar app

## Context

Rectangle PR #1955 (Display Mode) is closed. The maintainer liked the idea but wants it out of Rectangle
(private SkyLight call), and on his Mac it failed: 5 screens listed for 3 displays, every name "Screen N",
every choice beeped, and the list fought his scrolling. Display Mode becomes a standalone menu bar app,
**Moniturn**, built to the macos-app-standards checklist, with each of those bugs designed out.

Everything is written to `~/www/moniturn`. Rectangle (the repo, the fork, the worktrees) is not changed.
No GitHub repo, remote, push or PR in this plan.

## Root cause (proved on this Mac, M4 MacBook Air, external screens unplugged)

The trigger is the sleep fix, commit 3f7e8b2 (`displays()` in Rectangle's `DisplayMode.swift`).

1. **5 screens.** `SLSGetDisplayList` returns one ID per framebuffer slot of the chip, plugged in or not. This
   Mac returns `[1, 2, 3]` with only the built-in screen on: IDs 2 and 3 are empty external slots (vendor 0,
   model 0, serial 0, 1x1 bounds, no UUID). The sleep fix adds every offline, non-built-in ID to `disabled`,
   so empty slots become "screens that are turned off". His MacBook Pro has 5 slots (1 built-in + 4 external,
   an M-series Max), 2 in use, so 2 phantoms: 3 + 2 = 5.
2. **"Screen 1, Screen 2…".** `numberedDisplays()` reads names and numbers only while `disabled` is empty.
   The phantoms are added before that first read, so names are never read, every subtitle falls back to
   "Screen N", and numbers go by display ID order. That is why his real screen wears the badge **5**.
3. **Beep on every choice.** `apply()` sees `disabled` non-empty and first turns "everything" back on,
   phantoms included. `SLSConfigureDisplayEnabled` accepts an empty slot (returns 0), but
   `CGCompleteDisplayConfiguration` then fails with **1001** (kCGErrorFailure), tested with `.forAppOnly`
   on slot 2. `fail()` beeps.
4. **Scrolling.** Hovering a row selects it, and `select()` calls `scrollToVisible`. While scrolling, rows pass
   under the pointer, so the list keeps snapping to them. A real NSMenu removes this whole class of bug.

## What Moniturn is

- Menu bar only (`LSUIElement`), AppKit, Swift package, macOS 15+, `com.zolfer.moniturn`, version 0.1.0.
- Menu, model A: Settings… ⌘,; a "Screens" section with one checkmark item per screen (click turns it
  off or on), "Mirror screens", "Turn all screens on" (disabled while all are on); then the standard footer
  (Launch at login, Keep in Dock, About Moniturn, Check for updates…, Check automatically ▸, Quit).
- **⌃⌥⌘P** opens the picker from Rectangle's Display Mode: every set of screens, then Mirror All Screens, with a
  number badge on each screen; pressing it again moves down, letting go applies. Changeable in Settings. Not ⌥⌘P,
  which is Finder's own Show Path Bar.
- Settings window, two tabs: General (shortcut, language) and About. The Update window as in the standard.
- Logo, sketch 3: a dark monitor behind a lit green one, a white curved arrow turning from the dark to the
  lit, on a deep green plate. Drawn by `Icon/make-icon.swift`; the DMG background uses the same greens, with a
  light box under each name (Finder draws them in black, even in Dark Mode).
- No website in v1.

## Display rules (each one closes a bug above)

- The screen list = online displays + displays Moniturn itself turned off. Never the raw slot list.
- After sleep, an offline ID from `SLSGetDisplayList` counts only if it is a real display (non-zero vendor or
  model, or a UUID). Empty slots report none of these. To confirm on an external screen turned off (verification step 2).
  On Apple silicon the slot of an unplugged screen keeps its vendor and model, so its port must also have `DisplayAttributes`.
- Names come from `NSScreen.localizedName`, kept per display ID and never wiped while a screen is off.
  Two screens with the same name get "(left)" / "(right)" by position.
- The last lit screen can't be turned off. A closed lid's built-in screen isn't listed.
- Turning off applies with `.forAppOnly`: quitting or a crash brings every screen back. Mirroring alone
  applies `.permanently`, as in the PR.
- The menu re-reads the state each time it opens.

## Files in `~/www/moniturn` (copied, renamed, then changed only where Moniturn needs it)

Sources are read from the other projects; none of them is changed.

| File | From |
|---|---|
| `Sources/Moniturn/Displays.swift` (list, names, off/on, mirror) | Rectangle `DisplayMode.swift`, logic only, fixed as above |
| `Menu.swift`, `main.swift`, `Updates.swift`, `Dock.swift`, `About.swift` | `~/www/claudiostat/Sources/ClaudioStat/` |
| `Settings.swift` (tabs + shortcut field) | ClaudioStat `Settings.swift` + TheeJ `ShortcutField` |
| `Shortcuts.swift` (Carbon hotkey, no Accessibility prompt) | `~/www/theej/Sources/TheeJ/Shortcuts.swift` |
| `Language.swift`, `Strings/{de,en,es,fr,it,ja,ko,pl,pt,ru,uk,zh}.swift` | ClaudioStat |
| `Icon/make-icon.swift`, `Icon/make-dmg-background.swift`, `scripts/dmg-layout.sh` | ClaudioStat, new green drawing |
| `scripts/build.sh`, `scripts/release.sh`, `run.sh`, `.github/workflows/{ci,release}.yml` | ClaudioStat |
| `Casks/moniturn.rb`, README, LICENSE, `.githooks/pre-commit`, `.github/*` templates | ClaudioStat |
| `Tests/MoniturnTests/{Displays,Language,Update,Icon}Tests.swift` | ClaudioStat + new display tests |

The update check, `scripts/release.sh`, the workflows and the cask name `zolferfigueiredo/moniturn`, as the standard
wants. They do nothing until that repo exists; no repo is created now.

Display tests: empty slot filtered out, same-name screens get distinct labels, last lit screen can't go off,
menu choice to configuration mapping.

## Order

1. Copy the infrastructure into `~/www/moniturn` and rename it.
2. `Displays.swift` + tests, then menu, shortcut, Settings.
3. Icon and DMG background, then the 12 languages.
4. Build with `./run.sh`, test on this Mac (below).

## Verification

1. `swift test` passes.
2. With both external screens plugged in, a throwaway probe (in the session scratchpad) turns one off
   (`.forAppOnly`) and prints its vendor, model and UUID, to confirm the after-sleep rule. Quitting the probe
   brings it back.
3. External screens unplugged: the menu lists only the built-in screen, no phantom slots, and ⌘⌥P opens the picker.
4. Both external screens: real names; turn one off and on; mirror; "Turn all screens on".
5. Turn an external screen off, sleep the Mac, wake it, turn that screen back on from the menu.
6. Quit Moniturn while an external screen is off: it comes back.
7. `footprint -p Moniturn` idle at about 10 to 15 MB, no growth after opening Settings and About 3 times.

## Not in this plan

- GitHub repo, git remote, push, PR, Deploydz runner, release.
- Any change to Rectangle, including removing Display Mode from your fork (it has the same bug today).
