# GitHub asks for a login even to look at a private release. gh has it, so gh downloads the file.
# Homebrew still caches it and checks its SHA-256.
class OffstageReleaseDownloadStrategy < CurlDownloadStrategy
  private

  def resolve_url_basename_time_file_size(url, timeout: nil)
    [url, parse_basename(url), nil, nil, "application/zip", false]
  end

  def _fetch(url:, resolved_url:, timeout:)
    gh = HOMEBREW_PREFIX/"bin/gh"
    raise "Install GitHub CLI with 'brew install gh' and run 'gh auth login'." unless gh.executable?

    command! gh, args:    ["release", "download", "v#{version}",
                           "--repo", "github.com/breuksby/offstage",
                           "--pattern", parse_basename(url),
                           "--output", temporary_path, "--clobber"],
                 timeout: timeout
  end
end

cask "offstage" do
  version "0.1.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/breuksby/offstage/releases/download/v#{version}/Offstage-#{version}-arm64.zip",
      using: OffstageReleaseDownloadStrategy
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
