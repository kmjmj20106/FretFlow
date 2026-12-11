#!/bin/bash
set -euo pipefail

PROJECT_DIR="$1"
APP_DIR="$2"
case "$(uname -m)" in
  arm64) architecture=arm64; checksum=e7131995759b61a0170b646010d2ad35a5d37b4cb0d471f3e8317eac6f742f3d ;;
  x86_64) architecture=x64; checksum=c53383238206b9ae4db23c5d8a63645e2e753bec8ab51a49cc81939aa64e9422 ;;
  *) printf '지원하지 않는 macOS 아키텍처입니다.\n' >&2; exit 1 ;;
esac
runtime="node-v22.23.5-darwin-$architecture"
cache="$PROJECT_DIR/dist/runtime"
archive="$cache/$runtime.tar.gz"
mkdir -p "$cache"
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
verify() { printf '%s  %s\n' "$checksum" "$1" | shasum -a 256 -c >/dev/null; }
if ! test -f "$archive" || ! verify "$archive"; then
  curl -fsSL --retry 3 "https://nodejs.org/dist/v22.23.5/$runtime.tar.gz" -o "$temp/runtime.tar.gz"
  verify "$temp/runtime.tar.gz"
  mv "$temp/runtime.tar.gz" "$archive"
fi
tar -xzf "$archive" -C "$temp" "$runtime/bin/node" "$runtime/LICENSE"
cp "$temp/$runtime/bin/node" "$APP_DIR/Contents/MacOS/FretFlowRuntime"
npm --prefix "$PROJECT_DIR/web" ci
studio="$APP_DIR/Contents/Resources/Studio"
mkdir -p "$studio"
FRETFLOW_WEB_BUILD_DIR="$studio/dist" npm --prefix "$PROJECT_DIR/web" run build:desktop
cp "$PROJECT_DIR/web/serve.mjs" "$studio/"
cp "$temp/$runtime/LICENSE" "$studio/dist/licenses/node.txt"
codesign --force --sign - "$APP_DIR/Contents/MacOS/FretFlowRuntime"
