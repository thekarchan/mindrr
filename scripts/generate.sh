#!/usr/bin/env bash
# Regenerate the Xcode project from project.yml. Never hand-edit the .xcodeproj.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen not found. Install it with: brew install xcodegen" >&2
  exit 1
fi

xcodegen generate
