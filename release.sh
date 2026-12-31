#!/bin/bash
# Makes a release that opens on any Mac: signed with Developer ID, notarized by Apple, zipped, and set in the Homebrew cask.
#   ./release.sh --check     builds and packs it with the development certificate, to test this script. Changes nothing else.
#   ./release.sh             the real one. Asks Apple to notarize it, then updates Casks/offstage.rb.
#   ./release.sh --publish   commits the cask, tags the version and uploads the zip that was just made to GitHub.
# Needs Xcode signed in to the Apple developer account (Settings, Accounts). Xcode then signs with a Developer ID key
# that Apple keeps, and sends the app to Apple, so no certificate or password has to be set up on this Mac.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=$(plutil -extract version raw ui/package.json) OUT=build/release MODE="${1:-}" ID=com.ajmalkp.offstage TEAM=ZUDXDNG6AK
APP="$OUT/Offstage.app" ZIP="$OUT/Offstage-$VERSION-arm64.zip" CASK=Casks/offstage.rb
stop() { echo "$1" >&2; exit 1; }
sha() { shasum -a 256 "$ZIP" | cut -d' ' -f1; }
clean() { [ -z "$(git status --porcelain -- . ":!$CASK")" ] || stop "Commit your changes first, so the release matches its tag."; }

case "$MODE" in ""|--check|--publish) ;; *) stop "Use --check, --publish or nothing." ;; esac
if [ "$MODE" = --publish ]; then
    clean
    [ -f "$ZIP" ] || stop "Run ./release.sh first."
    grep -q "$(sha)" "$CASK" && grep -q "version \"$VERSION\"" "$CASK" || stop "The cask does not match $ZIP. Run ./release.sh again."
    xcrun stapler validate -q "$APP" || stop "This build is not notarized."
    git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null && stop "v$VERSION is out already. Raise the version in ui/package.json."
    git add "$CASK"; git diff --cached --quiet || git commit -m "Release $VERSION"
    git tag "v$VERSION"; git push origin HEAD "v$VERSION"
    gh release create "v$VERSION" "$ZIP" --title "Offstage $VERSION" --notes "See CHANGELOG.md."
    exit
fi
[ "$MODE" = --check ] || clean
rm -rf "${OUT:?}"; mkdir -p "$OUT"
OFFSTAGE_ID="$ID" OFFSTAGE_OUT="$OUT" ./build.sh
pack() { rm -f "$ZIP"; ditto -c -k --keepParent "$APP" "$ZIP"; }
if [ "$MODE" = --check ]; then pack; echo "Packed $ZIP, $(sha). Not notarized, so do not share it."; exit; fi

# Xcode only signs and notarizes archives, so the app is put in one.
ARC="$OUT/Offstage.xcarchive"
mkdir -p "$ARC/Products/Applications"; mv "$APP" "$ARC/Products/Applications/"
cat > "$ARC/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>ApplicationProperties</key><dict>
        <key>ApplicationPath</key><string>Applications/Offstage.app</string>
        <key>Architectures</key><array><string>arm64</string></array>
        <key>CFBundleIdentifier</key><string>$ID</string>
        <key>CFBundleShortVersionString</key><string>$VERSION</string>
        <key>CFBundleVersion</key><string>$(plutil -extract CFBundleVersion raw "$ARC/Products/Applications/Offstage.app/Contents/Info.plist")</string>
        <key>SigningIdentity</key><string>Apple Development</string>
        <key>Team</key><string>$TEAM</string>
    </dict>
    <key>ArchiveVersion</key><integer>2</integer>
    <key>CreationDate</key><date>$(date -u +%Y-%m-%dT%H:%M:%SZ)</date>
    <key>Name</key><string>Offstage</string>
    <key>SchemeName</key><string>Offstage</string>
</dict></plist>
PLIST
cat > "$OUT/upload.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>method</key><string>developer-id</string>
    <key>destination</key><string>upload</string>
    <key>signingStyle</key><string>automatic</string>
    <key>teamID</key><string>$TEAM</string>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARC" -exportOptionsPlist "$OUT/upload.plist" -exportPath "$OUT/upload" -allowProvisioningUpdates > "$OUT/upload.txt" 2>&1 || { tail -15 "$OUT/upload.txt"; stop "Xcode could not send it to Apple."; }
echo "Sent to Apple. This usually takes a few minutes, the first time longer."
for _ in $(seq 360); do
    xcodebuild -exportNotarizedApp -archivePath "$ARC" -exportPath "$OUT" > "$OUT/notary.txt" 2>&1 && break
    sleep 20
done
[ -d "$APP" ] || { tail -5 "$OUT/notary.txt"; stop "No notarized app after 2 hours. Xcode's Organizer shows why."; }
xcrun stapler validate -q "$APP"; spctl --assess --type execute --verbose "$APP"
pack
sed -i '' -e "s/^  version \".*\"/  version \"$VERSION\"/" -e "s/^  sha256 \".*\"/  sha256 \"$(sha)\"/" "$CASK"
echo "Ready: $ZIP. Test it, then run ./release.sh --publish"
