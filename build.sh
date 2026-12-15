#!/usr/bin/env bash
# Builds "Bear Blog.app" with swiftc alone: no Xcode project, no SwiftPM.
#
#   ./build.sh            debug build  -> build/Bear Blog.app
#   ./build.sh release    optimized, universal (arm64 + x86_64)
#   ./build.sh run        debug build, then launch it
#   ./build.sh dist       release build, packaged as build/dist/Bear-Blog-<version>.dmg and .zip
#   ./build.sh clean
#
# Signing: ad hoc by default (runs on the Mac that built it; other Macs need "Open Anyway" once).
# To ship to others without warnings, set a Developer ID and, optionally, a notarytool profile:
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=bearblog ./build.sh dist
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Bear Blog"
EXEC_NAME="BearBlog"
BUNDLE_ID="dev.bearblog.mac"
VERSION="${VERSION:-1.0}"   # the release workflow sets this from the git tag
MIN_MACOS="14.0"

BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
MODE="${1:-debug}"

if [[ "$MODE" == "clean" ]]; then
  rm -rf "$BUILD_DIR"
  echo "Cleaned."
  exit 0
fi

# The newest SDK needs Xcode's SwiftUI macro plugin (@State, @Environment...). With only the Command Line
# Tools installed that plugin is missing, so fall back to the newest older SDK that compiles without it.
# Override with SDK=/path/to/MacOSX.sdk.
if [[ -z "${SDK:-}" ]]; then
  SDK="$(xcrun --sdk macosx --show-sdk-path)"
  if ! echo 'import SwiftUI; struct T: View { @State var x = 0; var body: some View { Text("") } }' \
       | xcrun swiftc -typecheck -sdk "$SDK" -parse-as-library - >/dev/null 2>&1; then
    for cand in $(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX2*.*.sdk 2>/dev/null | sort -rV) \
                /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk; do
      if echo 'import SwiftUI; struct T: View { @State var x = 0; var body: some View { Text("") } }' \
         | xcrun swiftc -typecheck -sdk "$cand" -parse-as-library - >/dev/null 2>&1; then
        echo "▸ Default SDK needs Xcode's SwiftUI macros; using $(basename "$cand")"
        SDK="$cand"; break
      fi
    done
  fi
fi
SWIFTC="$(xcrun --sdk macosx --find swiftc)"
# Without SDKROOT the linker stamps the binary with the deployment target as its SDK version (14.0),
# and macOS then runs the app in its old-design compatibility mode (no Liquid Glass, glitchy sidebar).
export SDKROOT="$SDK"
SOURCES=()
while IFS= read -r -d '' f; do SOURCES+=("$f"); done < <(find Sources -name '*.swift' -print0 | sort -z)

FLAGS=(-sdk "$SDK" -swift-version 5 -parse-as-library -module-name "$EXEC_NAME"
       -framework SwiftUI -framework AppKit -framework WebKit -framework JavaScriptCore -framework Security)

if [[ "$MODE" == "release" || "$MODE" == "dist" ]]; then
  ARCHS=(arm64 x86_64)
  FLAGS+=(-O -whole-module-optimization)
else
  ARCHS=("$(uname -m)")
  FLAGS+=(-Onone -g -DDEBUG)
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$BUILD_DIR/obj"

echo "▸ Compiling ${#SOURCES[@]} Swift files (${ARCHS[*]})…"
BINARIES=()
for arch in "${ARCHS[@]}"; do
  out="$BUILD_DIR/obj/$EXEC_NAME-$arch"
  "$SWIFTC" "${FLAGS[@]}" -target "$arch-apple-macos$MIN_MACOS" "${SOURCES[@]}" -o "$out"
  BINARIES+=("$out")
done

if (( ${#BINARIES[@]} > 1 )); then
  xcrun lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/$EXEC_NAME"
else
  cp "${BINARIES[0]}" "$APP/Contents/MacOS/$EXEC_NAME"
fi

echo "▸ Bundling resources…"
cp Resources/markdown.js "$APP/Contents/Resources/"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleExecutable</key><string>$EXEC_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSSupportsAutomaticTermination</key><true/>
</dict>
</plist>
PLIST

SIGN_IDENTITY="${SIGN_IDENTITY:-}"
if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "▸ Signing as $SIGN_IDENTITY (hardened runtime)…"
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
  echo "▸ Signing (ad hoc)…"
  codesign --force --sign - --timestamp=none "$APP" >/dev/null
fi

echo "✓ Built $APP"

if [[ "$MODE" == "dist" ]]; then
  DIST="$BUILD_DIR/dist"
  NAME="Bear-Blog-$VERSION"   # no spaces: friendlier as a download name
  rm -rf "$DIST"; mkdir -p "$DIST/stage"

  echo "▸ Creating DMG…"
  cp -R "$APP" "$DIST/stage/"
  ln -s /Applications "$DIST/stage/Applications"   # drag-to-install
  hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$DIST/stage" -ov -format UDZO "$DIST/$NAME.dmg"
  rm -rf "$DIST/stage"
  [[ -n "$SIGN_IDENTITY" ]] && codesign --sign "$SIGN_IDENTITY" --timestamp "$DIST/$NAME.dmg"

  if [[ -n "$SIGN_IDENTITY" && -n "${NOTARY_PROFILE:-}" ]]; then
    echo "▸ Notarizing (a few minutes)…"
    xcrun notarytool submit "$DIST/$NAME.dmg" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DIST/$NAME.dmg"
  fi

  echo "▸ Creating zip…"
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$DIST/$NAME.zip"

  echo "✓ Packaged:"
  ls -lh "$DIST" | tail -n +2
fi

if [[ "$MODE" == "run" ]]; then
  pkill -x "$EXEC_NAME" 2>/dev/null || true
  open "$APP"
fi
