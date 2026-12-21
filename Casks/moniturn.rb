# Installs the DMG of release v<version>. CI keeps version equal to the app's, so a version bump bumps it too.
# The app updates itself, so brew upgrade leaves it alone, and Gatekeeper checks its notarization.
cask "moniturn" do
  version "0.2.0"
  sha256 :no_check

  url "https://github.com/zolferfigueiredo/moniturn/releases/download/v#{version}/Moniturn-#{version}.dmg"
  name "Moniturn"
  desc "Turn screens off and on, or mirror them, from the menu bar"
  homepage "https://github.com/zolferfigueiredo/moniturn"

  auto_updates true
  depends_on macos: :sequoia

  app "Moniturn.app"

  uninstall quit: "com.zolfer.moniturn"

  zap trash: "~/Library/Preferences/com.zolfer.moniturn.plist"
end
