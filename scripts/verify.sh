#!/usr/bin/env bash
# The single gate every change must pass.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
# shellcheck source=scripts/signing.sh
source "$ROOT/scripts/signing.sh"
resolve_signing_identity

echo "▶ 1/4  MindKit tests"
(cd MindKit && swift test --disable-sandbox)

echo "▶ 2/4  App diagnostic tests"
(cd App && swift test --disable-sandbox)

echo "▶ 3/4  Generate Xcode project"
if command -v xcodegen >/dev/null 2>&1; then
  xcodegen generate >/dev/null
else
  echo "xcodegen missing; skipping project generation" >&2
fi

echo "▶ 4/4  Build app (${SIGNING_LABEL})"
xcodebuild \
  -project Mindrr.xcodeproj \
  -scheme Mindrr \
  -configuration Debug \
  -derivedDataPath .build-xcode \
  build -quiet \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="${SIGNING_IDENTITY}"

echo "✅ verify passed"
