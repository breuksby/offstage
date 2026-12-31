cask "offstage" do
  version "0.1.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/breuksby/offstage/releases/download/v#{version}/Offstage-#{version}-arm64.zip"
  name "Offstage"
  desc "Controls Google Meet from the edge of the screen"
  homepage "https://github.com/breuksby/offstage"

  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "Offstage.app"

  uninstall launchctl: "com.ajmalkp.offstage.helper",
            quit:      "com.ajmalkp.offstage"

  zap trash: [
    "~/Library/Caches/com.ajmalkp.offstage",
    "~/Library/HTTPStorages/com.ajmalkp.offstage",
    "~/Library/Preferences/com.ajmalkp.offstage.plist",
    "~/Library/Saved Application State/com.ajmalkp.offstage.savedState",
    "~/Library/WebKit/com.ajmalkp.offstage",
  ]
end
