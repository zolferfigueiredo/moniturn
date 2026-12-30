#!/bin/bash
# Builds a debug Moniturn.app in .cache/run and opens it, quitting any running copy first.
set -euo pipefail
cd "$(dirname "$0")"
# core.hooksPath is local config and does not survive a clone, so point it at the versioned
# hooks (commits to main and dev, and a branch called beta, are blocked) the first time anyone runs this.
if [[ -d .git && -d .githooks && "$(git config --get core.hooksPath || true)" != ".githooks" ]]; then
    git config core.hooksPath .githooks
    echo "Enabled the repository git hooks."
fi

WORK="$PWD/.cache/run"
export TMPDIR="$WORK/tmp" SWIFTPM_MODULECACHE_OVERRIDE="$WORK/modules" CLANG_MODULE_CACHE_PATH="$WORK/modules"
mkdir -p "$TMPDIR"
SWIFT_OPTS=(--scratch-path "$WORK/build" --cache-path "$WORK/cache" --config-path "$WORK/config"
            --security-path "$WORK/security" --manifest-cache none)

swift build "${SWIFT_OPTS[@]}"
BIN=$(swift build "${SWIFT_OPTS[@]}" --show-bin-path)

APP="$WORK/Moniturn.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# SwiftPM marks the app as built with the macOS 15 SDK, so macOS 26 and later draw it in their old look: smaller
# switches, older buttons. Marked with the SDK it was built with, it gets System Settings' look.
vtool -set-build-version macos "$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' Info.plist)" "$(xcrun --show-sdk-version)" \
    -replace -output "$APP/Contents/MacOS/Moniturn" "$BIN/Moniturn"
cp Info.plist "$APP/Contents/"
swift -module-cache-path "$WORK/modules" Icon/make-icon.swift "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
# The Developer ID signs when it's here, so macOS sees the same app as the release.
SIGN_ID=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | sed -n 1p)
codesign --force --sign "${SIGN_ID:--}" "$APP"

# Same bundle id as the installed copy: while it runs, open would just bring that one forward.
# -U: another user's copy is theirs, and can't be quit from here.
pkill -x -U "$(id -u)" Moniturn || true
while pgrep -x -U "$(id -u)" Moniturn >/dev/null; do sleep 0.2; done
open "$APP" --args "$@"
echo "Running $APP"
