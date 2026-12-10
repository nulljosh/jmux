# Homebrew cask, served from this repo as a tap:
#   brew tap nulljosh/jmux https://github.com/nulljosh/jmux && brew install --cask jmux
# jmux updates itself (Settings → Check for Updates), so the cask always fetches the latest release.
cask "jmux" do
  version :latest
  sha256 :no_check

  url "https://github.com/nulljosh/jmux/releases/latest/download/jmux.zip"
  name "jmux"
  desc "Vertical-tab terminal that shows which coding agent needs you"
  homepage "https://github.com/nulljosh/jmux"

  auto_updates true
  depends_on macos: ">= :ventura"

  app "jmux.app"
  binary "#{appdir}/jmux.app/Contents/Resources/bin/jmux"

  # Ad-hoc signed, not notarized: without this, macOS refuses to open a downloaded copy.
  postflight do
    system_command "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "#{appdir}/jmux.app"]
  end

  zap trash: [
    "~/Library/Application Support/jmux",
    "~/Library/Caches/jmux",
    "~/.config/jmux",
  ]
end
