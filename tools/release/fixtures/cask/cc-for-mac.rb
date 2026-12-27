cask "cc-for-mac" do
  version "0.1.0"
  sha256 "4e2a767076162dd15c1f9a97f3f961b771f947d006bc91c49d46e68d0f3e1a61"

  url "https://github.com/example-owner/cc-for-mac-releases/releases/download/v#{version}/CC-for-Mac-#{version}.zip"
  name "CC for Mac"
  desc "Menu bar app for CC boards and the agents working on them"
  homepage "https://commitcycle.com/"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates false
  depends_on arch: :arm64
  depends_on macos: :ventura

  app "CC for Mac.app"

  zap trash: [
    "~/Library/Application Support/CC for Mac",
    "~/Library/Application Support/com.commitcycle.mac",
    "~/Library/Caches/com.commitcycle.mac",
    "~/Library/Preferences/com.commitcycle.mac.plist",
  ]
end
