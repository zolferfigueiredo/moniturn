#!/bin/bash
# Bump both versions in Info.plist and write release-notes/<version>.json first. Builds dist/Moniturn-<version>.dmg, signs and notarizes it with Developer ID,
# then publishes it as a GitHub release of the current commit, which must be pushed.
# .github/workflows/release.yml runs it in two halves on every push to main, and to a beta branch (<feature>-beta):
#   ./scripts/release.sh build  the tests and the unsigned dist/dmg/Moniturn.app, in a virtual Mac on z's Mac
#   ./scripts/release.sh sign   Developer ID, the DMG, notarization and the release, on the self-hosted runner on z's Mac
# With neither it does both, by hand. Both stop early when this version is already released.
# One-time setup: xcrun notarytool store-credentials beehan --key <AuthKey.p8> --key-id <id> --issuer <issuer-id>
set -euo pipefail
cd "$(dirname "$0")/.."
MODE=all
case "${1:-}" in build | sign) MODE=$1; shift ;; esac

export SIGN_ID="Developer ID Application: Zolfer Figueiredo (497V6MCDS8)"
NAME=Moniturn
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
DMG="dist/$NAME-$VERSION.dmg"
if gh release view "v$VERSION" -R zolferfigueiredo/moniturn >/dev/null 2>&1; then
  echo "v$VERSION is already released."
  exit 0
fi
# A version with a "-", 0.12.0-widgets-beta.1, is a beta: a pre-release, which GitHub never calls latest, so neither the
# app's update check (unless it runs a beta) nor the website or the cask offer it. A beta branch publishes betas only.
PRERELEASE=false
case $VERSION in *-*) PRERELEASE=true ;; esac
case "${GITHUB_REF_NAME:-}" in *-beta)
  [ "$PRERELEASE" = true ] || { echo "$GITHUB_REF_NAME publishes betas only, and $VERSION isn't one."; exit 0; } ;;
esac
# What changed, one list of lines per language: the app shows it before it updates, and the release shows the English.
NOTES="release-notes/$VERSION.json"
[ -f "$NOTES" ] || { echo "$NOTES is missing: what changed in $VERSION, in every language."; exit 1; }

case $MODE in
  build) exec ./scripts/build.sh app ;;
  sign) ./scripts/build.sh dmg ;;
  *) ./scripts/build.sh ;;
esac
codesign --timestamp --sign "$SIGN_ID" "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile beehan --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature -vv "$DMG"
echo "Release ready: $(pwd)/$DMG"
# The app learns the newest version from releases/latest/download/latest.json and shows the notes of each version after
# its own: every file in release-notes/, newest first, as sort -V orders a beta's "-" written "~". A release leaves the
# betas' notes out, a beta keeps them. Older apps read only "version".
files=()
for version in $(cd release-notes && printf '%s\n' *.json | sed 's/\.json$//;s/-/~/' | sort -rV | sed 's/~/-/'); do
  case $version in *-*) [ "$PRERELEASE" = true ] || continue ;; esac
  files+=("release-notes/$version.json")
done
jq -cn --arg version "$VERSION" '{version: $version, notes: [inputs]}' "${files[@]}" > dist/latest.json
jq -r '.en[] | "- " + .' "$NOTES" > dist/notes.md
gh release create "v$VERSION" "$DMG" dist/latest.json -R zolferfigueiredo/moniturn --target "$(git rev-parse HEAD)" --title "$NAME $VERSION" --notes-file dist/notes.md --prerelease="$PRERELEASE"
