#!/bin/bash
# Builds "build/Offstage.app" for this Mac. Needs Xcode, pnpm and an Apple Development certificate.
# release.sh runs it with its own app ID and folder, then has Xcode sign it again.
set -euo pipefail
cd "$(dirname "$0")"
ID="${OFFSTAGE_ID:-com.local.meetdock}"
FINAL="build/Offstage.app"
APP="${OFFSTAGE_OUT:-build/next}/Offstage.app"   # replacing a running copy makes macOS drop its permissions mid-call
install_next() { [ -d "$APP" ] || { echo "No new build. Run ./build.sh first"; exit 1; }; rm -rf "$FINAL"; mv "$APP" "$FINAL"; pkill -x offstage-helper || true; echo "Built $FINAL"; }
if [ "${1:-}" = "--install" ]; then
    if pgrep -f "$PWD/$FINAL/Contents/MacOS/Offstage" >/dev/null; then echo "Quit Offstage first"; exit 1; fi
    install_next; exit
fi
# Sparkle installs updates. It is downloaded once, and only this exact file is accepted.
SPARKLE=build/sparkle-2.11.2
if [ ! -d "$SPARKLE" ]; then
    mkdir -p build; curl -fsSL -o build/sparkle.tar.xz https://github.com/sparkle-project/Sparkle/releases/download/2.11.2/Sparkle-2.11.2.tar.xz
    echo "5bf1bedbee125ed4de7fa2499969976ba5bd8e2a5bd0c2e3a6ad8757178ac528  build/sparkle.tar.xz" | shasum -a 256 -c - >/dev/null
    mkdir "$SPARKLE.new"; tar -xf build/sparkle.tar.xz -C "$SPARKLE.new"; mv "$SPARKLE.new" "$SPARKLE"; rm build/sparkle.tar.xz
fi
# Only a release looks for updates. The key is the public half, the private one is in the Keychain of the Mac that releases.
FEED=""
[ -n "${OFFSTAGE_FEED:-}" ] && FEED="<key>SUFeedURL</key><string>$OFFSTAGE_FEED</string>
    <key>SUPublicEDKey</key><string>k+i40KnQyJNc/bAnxDJQpDY4hry3Du+As49ppQZE16s=</string>
    <key>SUEnableAutomaticChecks</key><false/>
    <key>SUAllowsAutomaticUpdates</key><false/>"
(cd ui && pnpm install --frozen-lockfile --silent && pnpm build)
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
ditto "$SPARKLE/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
rm -rf "$APP/Contents/Frameworks/Sparkle.framework/"{XPCServices,Versions/B/XPCServices}   # only for sandboxed apps
cp "$SPARKLE/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE"
cp -R ui/dist "$APP/Contents/Resources/ui"
cp icon/AppIcon.icns "$APP/Contents/Resources/"   # drawn by icon/draw.swift
cp LICENSE NOTICE.md "$APP/Contents/Resources/"
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macosx15.2 Sources/*.swift -F "$SPARKLE" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$APP/Contents/MacOS/Offstage"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleName</key><string>Offstage</string>
    <key>CFBundleDisplayName</key><string>Offstage</string>
    <key>CFBundleExecutable</key><string>Offstage</string>
    <key>CFBundleIdentifier</key><string>$ID</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleShortVersionString</key><string>$(plutil -extract version raw ui/package.json)</string>
    <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M%S)</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>NSHumanReadableCopyright</key><string>© $(date +%Y) Ajmal K P</string>
    <key>LSMinimumSystemVersion</key><string>15.2</string>
    <key>NSHighResolutionCapable</key><true/>
    $FEED
</dict></plist>
PLIST
# The helper, which macOS starts at login and keeps running. SMAppService turns it on.
swiftc -O -swift-version 5 -target arm64-apple-macosx15.2 Helper/main.swift Sources/MicUse.swift Sources/MicWatch.swift -o "$APP/Contents/MacOS/offstage-helper"
mkdir -p "$APP/Contents/Library/LaunchAgents"
cat > "$APP/Contents/Library/LaunchAgents/$ID.helper.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>Label</key><string>$ID.helper</string>
    <key>BundleProgram</key><string>Contents/MacOS/offstage-helper</string>
    <key>AssociatedBundleIdentifiers</key><string>$ID</string>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ProcessType</key><string>Background</string>
</dict></plist>
PLIST
S="$APP/Contents/Frameworks/Sparkle.framework"
for part in "$S/Versions/B/Autoupdate" "$S/Versions/B/Updater.app" "$S"; do codesign --force --options runtime --sign "Apple Development" "$part"; done
codesign --force --options runtime --identifier "$ID.helper" --sign "Apple Development" "$APP/Contents/MacOS/offstage-helper"
codesign --force --options runtime --sign "Apple Development" "$APP"
codesign --verify --deep --strict "$APP"
[ -n "${OFFSTAGE_OUT:-}" ] && { echo "Built $APP"; exit; }
if pgrep -f "$PWD/$FINAL/Contents/MacOS/Offstage" >/dev/null; then
    echo "Built $APP. Offstage is running: quit it, then run ./build.sh --install"
    exit
fi
install_next
