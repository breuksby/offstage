#!/bin/bash
# Makes a release that opens on any Mac: signed with Developer ID, notarized by Apple, zipped, and set in the Homebrew cask.
#   ./release.sh --check     builds and packs it with the development certificate, to test this script. Changes nothing else.
#   ./release.sh             the real one. Asks Apple to notarize it, then updates Casks/offstage.rb.
#   ./release.sh --publish   commits the cask, tags the version and uploads the zip that was just made to GitHub.
# Set up once: a "Developer ID Application" certificate (Xcode, Settings, Accounts, Manage Certificates), and
#   xcrun notarytool store-credentials offstage --apple-id <your Apple ID> --team-id ZUDXDNG6AK
set -euo pipefail
cd "$(dirname "$0")"
VERSION=$(plutil -extract version raw ui/package.json) OUT=build/release MODE="${1:-}"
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
if [ "$MODE" = --check ]; then SIGN="Apple Development"
else
    SIGN="Developer ID Application"; clean
    security find-identity -v -p codesigning | grep -q "$SIGN" || stop "No Developer ID Application certificate on this Mac. See the top of this file."
    xcrun notarytool history --keychain-profile offstage >/dev/null 2>&1 || stop "No notarization login saved as \"offstage\". See the top of this file."
fi
rm -rf "$OUT"; mkdir -p "$OUT"
OFFSTAGE_ID=com.ajmalkp.offstage OFFSTAGE_SIGN="$SIGN" OFFSTAGE_OUT="$OUT" ./build.sh
pack() { rm -f "$ZIP"; ditto -c -k --keepParent "$APP" "$ZIP"; }
pack
if [ "$MODE" = --check ]; then echo "Packed $ZIP, $(sha). Not notarized, so do not share it."; exit; fi
xcrun notarytool submit "$ZIP" --keychain-profile offstage --wait | tee "$OUT/notary.txt"
grep -q "status: Accepted" "$OUT/notary.txt" || stop "Apple did not accept it. Look it up with: xcrun notarytool log <id> --keychain-profile offstage"
xcrun stapler staple "$APP"; spctl --assess --type execute --verbose "$APP"
pack
sed -i '' -e "s/^  version \".*\"/  version \"$VERSION\"/" -e "s/^  sha256 \".*\"/  sha256 \"$(sha)\"/" "$CASK"
echo "Ready: $ZIP. Test it, then run ./release.sh --publish"
