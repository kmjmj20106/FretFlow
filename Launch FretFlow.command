#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$HOME/Applications/FretFlow.app"
if [ ! -d "$APP_DIR" ]; then
  "$PROJECT_DIR/scripts/build-app.sh"
fi
open "$APP_DIR"
