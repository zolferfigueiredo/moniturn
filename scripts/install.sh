#!/bin/bash
# Builds Moniturn with build.sh, installs it in /Applications (Launch at login needs it there) and opens it.
set -euo pipefail
cd "$(dirname "$0")/.."

# The Developer ID signs when it's here, so macOS sees the same app as the release.
SIGN_ID=${SIGN_ID-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | sed -n 1p)}
SIGN_ID="$SIGN_ID" ./scripts/build.sh

# Only now, so a failed build leaves the running copy alone. -U: another user's copy is theirs, and can't be quit from here.
pkill -x -U "$(id -u)" Moniturn || true
while pgrep -x -U "$(id -u)" Moniturn >/dev/null; do sleep 0.2; done
rm -rf "/Applications/Moniturn.app"
ditto "dist/dmg/Moniturn.app" "/Applications/Moniturn.app"
open "/Applications/Moniturn.app"
echo "Moniturn installed and running"
