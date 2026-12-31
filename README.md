# Offstage

A native macOS dock for Google Meet. It stays fixed to the right edge of your normal desktop, on every desktop, while you work on the left.

**Status:** 0.1.0, private. Tested on macOS 27.3 with Apple silicon. It is built for macOS 15.2 and later, but older versions are untested.

## Install

Needs an Apple silicon Mac, and GitHub CLI signed in with access to this repository (`brew install gh`, `gh auth login`).

```bash
brew install offstage
```

The first time on a Mac, add and trust the tap before that:

```bash
brew tap breuksby/offstage https://github.com/breuksby/offstage
brew trust breuksby/offstage
```

Update with `brew upgrade offstage`. Remove it with `brew uninstall --zap offstage`.

This works once the first release is on GitHub.

## Set up

1. Open Offstage and use its two setup buttons. In System & App Protection Override, add Offstage and approve all access. Then turn on Screen Recording.
2. Join a call. Offstage opens on the right edge of the screen your work app is on.

## Privacy

Offstage has no network code, no accounts and no tracking. It records nothing: pictures of your screen are shown live and never saved. Only its settings are stored, on your Mac.

## Develop

- `./build.sh` builds `build/Offstage.app` for your own Mac, with its own app ID (`com.local.meetdock`). Do not use it next to the released app: both would open for a call. `./uninstall.sh` removes it.
- `cd ui && pnpm dev` shows the interface in a browser with sample data.

## Release

1. Raise the version in `ui/package.json` and add it to `CHANGELOG.md`. Commit.
2. `./release.sh` builds, signs, has Apple notarize it, and updates `Casks/offstage.rb`.
3. Test `build/release/Offstage.app`, then run `./release.sh --publish`.

`./release.sh --check` tests the build without Apple. It needs Xcode signed in to the Apple developer account, and no password: Xcode signs with a Developer ID key that Apple keeps, and sends the app to be notarized.

## Before this repository goes public

- Replace the pictures and app icons in `ui/src/assets/demo`. They belong to their owners.
- Check the Streamline license for the Flex Solid icons, or change to a free set.
- The Google Meet logo and name belong to Google. Decide whether to keep the logo.
- Choose a license. Without one, all rights are reserved.
- The cask then no longer needs its download class.

## Why it is not in the Mac App Store

The store requires the App Sandbox. Offstage reads and presses Meet's buttons and moves other apps' windows through Accessibility, which Apple says does not work in the sandbox. It also uses private calls for the split beside full-screen apps, which the store does not allow.

## How it works

- `Sources/BrowserClient.swift` finds the call in any open browser, reads Meet's own buttons through Accessibility and presses them. It turns on Chromium's page accessibility itself, only in a browser showing Meet. English labels only.
- `Sources/Feed.swift` is the one window Meet captures. It sits under the wallpaper, and clicking a tile swaps its picture.
- `Sources/WindowList.swift` lists windows, `Sources/Preview.swift` shows the call at the top of the dock. Thumbnails are off until you turn them on in the dock. `Sources/App.swift` has the dock window.
- `Helper/main.swift` starts at login and opens Offstage when a browser starts using the microphone. Offstage closes again after 20 seconds without a Meet call. When a meeting ends, Offstage minimizes and quits 30 seconds later, unless you rejoin or bring it back. Pull the top edge down for a one-row bar in the bottom right corner, and up to go back. The call preview on other tabs needs Meet's mini window: allow automatic picture-in-picture for meet.google.com in the browser and set it to Always in Meet's own settings. It is always on; only Login Items in System Settings can turn it off. `./uninstall.sh` removes the app, the helper, its settings and its permissions. The demos on the setup page (`ui/src/demo.tsx`) are the real interface with pictures of public web pages. A call joined without a microphone is not noticed.
- `ui/` is the dock interface, built with coss UI components. Its icons are from Flex Solid.
- The version comes from `ui/package.json`. It shows in the 3 dot menu and in the app's info.

## Known limits

- The browser needs one share picker each time a share starts. Switching after that does not.
- Sharing an entire screen from Meet can show the dock. Share only `Offstage Feed`.
- macOS cannot reserve screen space, so the dock moves windows aside itself. Each app needs your approval once. After a "no", macOS never asks again: turn the app on for Offstage in Settings.
- Beside a full-screen app the dock is the right half of a macOS Split View (`Sources/SplitTile.swift`). It joins through AppKit and SkyLight calls that are not public, so a macOS update can break it. The dock is then not shown over full-screen apps, the same as with "Hidden" under "Offstage in full screen apps" in its menu. It also stays out of a split that already has two apps.
- Entire-screen shares, screenshots and recordings show the dock. Pick "Hidden" under "Offstage in screen share" in its menu to leave it out. Windows shared from the dock never include it, and displays shared from the dock follow the same setting.
- A minimized window is opened when you share it. An app with other windows open needs approval for that.

## Checks

- `swiftc -parse-as-library Sources/MeetParser.swift Tests/parser.swift -o /tmp/parser && /tmp/parser`
- `swiftc -parse-as-library Sources/MicWatch.swift Tests/newcall.swift -o /tmp/newcall && /tmp/newcall`
- `open -n "build/Offstage.app" --stdout /tmp/feed.txt --args --feed-test` tests the hidden feed without a call.

## Sharing without the browser's window

The dock answers the browser's share window by itself. If a Chromium browser was started with `--auto-select-desktop-capture-source=Offstage Feed`, that window does not show at all.
