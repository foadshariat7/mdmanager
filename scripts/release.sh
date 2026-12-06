#!/bin/bash
# Builds a signed, notarized, stapled MarkVault.app and a zip ready to distribute outside the App Store.
#
# One-time setup (needs an Apple Developer account):
#   1. Install a "Developer ID Application" certificate in your login keychain (Xcode ▸ Settings ▸ Accounts).
#   2. Store notarization credentials once:
#        xcrun notarytool store-credentials markvault --apple-id you@example.com --team-id TEAMID
#      (it asks for an app-specific password from appleid.apple.com)
#
# Usage:
#   TEAM_ID=ABCDE12345 BUNDLE_ID=com.yourname.markvault scripts/release.sh
#   scripts/release.sh --check     # Release build + signature checks only, no account needed
#
# Optional: NOTARY_PROFILE (default "markvault"), OUTPUT_DIR (default ./build/release)
set -euo pipefail

cd "$(dirname "$0")/.."
PROJECT="Untitled Project.xcodeproj"
SCHEME="mdmanager"
OUTPUT_DIR="${OUTPUT_DIR:-$PWD/build/release}"
NOTARY_PROFILE="${NOTARY_PROFILE:-markvault}"
mkdir -p "$OUTPUT_DIR"

step() { printf '\n▸ %s\n' "$*"; }

if [[ "${1:-}" == "--check" ]]; then
    step "Release build (local signing)"
    xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release -destination 'platform=macOS' \
        -derivedDataPath "$OUTPUT_DIR/DerivedData" build -quiet
    APP="$OUTPUT_DIR/DerivedData/Build/Products/Release/MarkVault.app"
    step "Checks"
    codesign --verify --deep --strict "$APP" && echo "signature: valid"
    # Capture first: piping into `grep -q` can SIGPIPE codesign and trip pipefail.
    SIGNATURE=$(codesign -d --verbose=4 "$APP" 2>&1)
    ENTITLEMENTS=$(codesign -d --entitlements - "$APP" 2>/dev/null)
    if [[ "$SIGNATURE" == *runtime* ]]; then echo "hardened runtime: on"; else echo "hardened runtime: OFF"; exit 1; fi
    if [[ "$ENTITLEMENTS" == *com.apple.security.app-sandbox* ]]; then echo "app sandbox: on"; else echo "app sandbox: OFF"; exit 1; fi
    [[ -f "$APP/Contents/Resources/AppIcon.icns" ]] && echo "app icon: present"
    echo "OK — $APP"
    exit 0
fi

: "${TEAM_ID:?Set TEAM_ID to your Apple Developer team ID}"
: "${BUNDLE_ID:?Set BUNDLE_ID, e.g. com.yourname.markvault}"

ARCHIVE="$OUTPUT_DIR/MarkVault.xcarchive"
EXPORT_DIR="$OUTPUT_DIR/export"
OPTIONS="$OUTPUT_DIR/ExportOptions.plist"

step "Archive"
rm -rf "$ARCHIVE" "$EXPORT_DIR"
xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release -destination 'generic/platform=macOS' \
    -archivePath "$ARCHIVE" archive \
    DEVELOPMENT_TEAM="$TEAM_ID" PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" CODE_SIGN_STYLE=Automatic -quiet

step "Export with Developer ID"
cat > "$OPTIONS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT_DIR" -exportOptionsPlist "$OPTIONS" -quiet
APP="$EXPORT_DIR/MarkVault.app"
codesign --verify --deep --strict "$APP"

step "Notarize (this can take a few minutes)"
ZIP="$OUTPUT_DIR/MarkVault-notarize.zip"
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait

step "Staple and package"
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose "$APP"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
FINAL="$OUTPUT_DIR/MarkVault-$VERSION.zip"
rm -f "$ZIP" "$FINAL"
ditto -c -k --keepParent "$APP" "$FINAL"
echo "Done: $FINAL"
