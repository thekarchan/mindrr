#!/usr/bin/env bash
# Build and launch the app.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
# shellcheck source=scripts/signing.sh
source "$ROOT/scripts/signing.sh"
resolve_signing_identity

xcodebuild \
  -project Mindrr.xcodeproj \
  -scheme Mindrr \
  -configuration Debug \
  -derivedDataPath .build-xcode \
  build -quiet \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="${SIGNING_IDENTITY}"

open ".build-xcode/Build/Products/Debug/Mindrr.app"
