#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"
APP_DIR="${FRETFLOW_APP_DIR:-$HOME/Applications/FretFlow.app}"
mkdir -p "$PROJECT_DIR/dist"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/FretFlow" "$APP_DIR/Contents/MacOS/FretFlow"
cp "$BIN_DIR/FretServer" "$APP_DIR/Contents/MacOS/FretServer"
cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>FretFlow</string>
  <key>CFBundleDisplayName</key><string>FretFlow</string>
  <key>CFBundleIdentifier</key><string>com.fretflow.guitar</string>
  <key>CFBundleExecutable</key><string>FretFlow</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.3.1</string>
  <key>CFBundleVersion</key><string>4</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>기타 소리를 듣고 현재 코드와 다음 코드의 운지법을 알려드려요. 오디오는 이 Mac에서만 처리하며 저장하지 않아요.</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
</dict></plist>
PLIST
if [ ! -f "$PROJECT_DIR/dist/AppIcon.icns" ]; then
  swift scripts/make-icon.swift "$PROJECT_DIR/dist"
  iconutil -c icns "$PROJECT_DIR/dist/AppIcon.iconset" -o "$PROJECT_DIR/dist/AppIcon.icns"
fi
cp "$PROJECT_DIR/dist/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
# Finder/iCloud can add metadata to newly created .app directories. Strip only
# signing-incompatible metadata from this generated bundle before signing it.
xattr -dr com.apple.FinderInfo "$APP_DIR" 2>/dev/null || true
xattr -dr com.apple.ResourceFork "$APP_DIR" 2>/dev/null || true
codesign --force --sign - "$APP_DIR/Contents/MacOS/FretServer"
codesign --force --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
ditto -c -k --norsrc --keepParent "$APP_DIR" "$PROJECT_DIR/dist/FretFlow-macOS-$(uname -m).zip"
printf '\nBuilt: %s\n' "$APP_DIR"
