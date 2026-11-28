#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if ! SDK=$(xcrun --sdk macosx --show-sdk-path 2>/dev/null); then
  echo 'macOS SDK не найден. Установите Command Line Tools: xcode-select --install' >&2
  exit 1
fi
mkdir -p build dist
# Assemble and sign outside File Provider folders: Finder can attach metadata
# to bundles there while codesign is running.
BUILD_STAGE=$(mktemp -d "${TMPDIR:-/tmp}/pacific-build.XXXXXX")
trap 'rm -rf "$BUILD_STAGE"' EXIT
APP="$BUILD_STAGE/Pacific Stopwatch.app"
CONTENTS="$APP/Contents"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
# Probe the actual SDK/compiler API, rather than assuming a Swift version implies SDK 26.
cat > build/GlassProbe.swift <<'SWIFT'
import AppKit
@available(macOS 26.0, *)
func probe() {
    let glass = NSGlassEffectView()
    glass.style = .regular
    glass.cornerRadius = 24
    glass.contentView = NSView()
}
SWIFT
FLAGS=()
if xcrun swiftc -module-cache-path "$PWD/build/ModuleCache" -typecheck -sdk "$SDK" -target arm64-apple-macosx13.0 build/GlassProbe.swift >build/glass-probe.log 2>&1; then
  FLAGS+=(-D HAS_LIQUID_GLASS)
  echo 'SDK: Liquid Glass доступен (при запуске требуется macOS 26+).'
else
  echo 'SDK: используется стандартный NSVisualEffectView. Подробности: build/glass-probe.log'
fi
if [[ "${FORCE_CLASSIC:-0}" == 1 ]]; then FLAGS=(); fi
xcrun swiftc -module-cache-path "$PWD/build/ModuleCache" -O -sdk "$SDK" -target arm64-apple-macosx13.0 \
  ${FLAGS[@]+"${FLAGS[@]}"} Sources/Stopwatch.swift Sources/History.swift Sources/main.swift \
  -framework AppKit -framework SwiftUI -framework ServiceManagement \
  -o "$CONTENTS/MacOS/PacificStopwatch"
cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Pacific Stopwatch</string>
<key>CFBundleDisplayName</key><string>Pacific Stopwatch</string>
<key>CFBundleIdentifier</key><string>com.pacific.stopwatch</string>
<key>CFBundleExecutable</key><string>PacificStopwatch</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.1.0</string>
<key>CFBundleVersion</key><string>3</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
# Optional chosen application icon, converted with the system tools (no Xcode).
if [[ -f Assets/AppIcon.png ]]; then
  ICONSET="$BUILD_STAGE/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for SIZE in 16 32 128 256 512; do
    sips -z "$SIZE" "$SIZE" Assets/AppIcon.png --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null
    DOUBLE=$((SIZE * 2))
    sips -z "$DOUBLE" "$DOUBLE" Assets/AppIcon.png --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$CONTENTS/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c 'Add :CFBundleIconFile string AppIcon' "$CONTENTS/Info.plist"
fi
# Local ad-hoc signature. Set SIGN_IDENTITY to a Developer ID for distribution.
xattr -dr com.apple.FinderInfo "$APP" 2>/dev/null || true
xattr -dr com.apple.ResourceFork "$APP" 2>/dev/null || true
codesign --force --deep --sign "${SIGN_IDENTITY:--}" "$APP"
codesign --verify --deep --strict "$APP"
ditto --norsrc "$APP" "$PWD/dist/Pacific Stopwatch.app"
xattr -dr com.apple.FinderInfo "$PWD/dist/Pacific Stopwatch.app" 2>/dev/null || true
xattr -dr com.apple.ResourceFork "$PWD/dist/Pacific Stopwatch.app" 2>/dev/null || true
echo "Собрано: $PWD/dist/Pacific Stopwatch.app"
if [[ "${1:-}" == '--dmg' ]]; then
  STAGE="$BUILD_STAGE/dmg"
  mkdir -p "$STAGE"
  ditto "$APP" "$STAGE/Pacific Stopwatch.app"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname 'Pacific Stopwatch' -srcfolder "$STAGE" -ov -format UDZO "$PWD/dist/Pacific Stopwatch.dmg"
fi
