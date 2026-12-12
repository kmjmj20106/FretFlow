#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"
APP_DIR="${FRETFLOW_APP_DIR:-$HOME/Applications/FretFlow.app}"
mkdir -p "$PROJECT_DIR/dist"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources/Separation"
cp "$BIN_DIR/FretFlow" "$APP_DIR/Contents/MacOS/FretFlow"
cp "$BIN_DIR/FretServer" "$APP_DIR/Contents/MacOS/FretServer"
cp "$PROJECT_DIR/scripts/setup-separation.sh" "$PROJECT_DIR/scripts/separate_audio.py" "$APP_DIR/Contents/Resources/Separation/"
cp "$PROJECT_DIR/scripts/project_archive.py" "$APP_DIR/Contents/Resources/Separation/"
bash "$PROJECT_DIR/scripts/bundle-studio.sh" "$PROJECT_DIR" "$APP_DIR"
cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>FretFlow</string>
  <key>CFBundleDisplayName</key><string>FretFlow</string>
  <key>CFBundleIdentifier</key><string>com.fretflow.guitar</string>
  <key>CFBundleExecutable</key><string>FretFlow</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.11.0</string>
  <key>CFBundleVersion</key><string>19</string>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>FretFlow 프로젝트</string>
    <key>CFBundleTypeRole</key><string>Editor</string>
    <key>LSItemContentTypes</key><array><string>com.fretflow.project</string></array>
    <key>LSHandlerRank</key><string>Owner</string>
  </dict></array>
  <key>UTExportedTypeDeclarations</key><array><dict>
    <key>UTTypeIdentifier</key><string>com.fretflow.project</string>
    <key>UTTypeDescription</key><string>FretFlow 프로젝트</string>
    <key>UTTypeConformsTo</key><array><string>public.archive</string><string>public.data</string></array>
    <key>UTTypeTagSpecification</key><dict>
      <key>public.filename-extension</key><array><string>fretflow</string></array>
    </dict>
  </dict></array>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>기타 소리를 듣고 코드를 인식하거나 줄의 음높이를 측정해요. 오디오는 이 Mac에서만 처리하며 저장하지 않아요.</string>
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
