#!/usr/bin/env bash
# Resolves a stable code-signing identity so macOS preserves Recent Documents
# (sharedfilelistd) and security-scoped bookmarks across rebuilds & reinstalls.
#
# Priority:
#   1. Explicit DEVELOPER_ID_APPLICATION env var (paid distribution certificate)
#   2. Explicit SIGNING_IDENTITY env var
#   3. Valid "Developer ID Application:" certificate in Keychain
#   4. Valid "Apple Development:" certificate in Keychain (free or paid Apple ID)
#   5. Ad-hoc ("-") fallback for clean environments without certificates

resolve_signing_identity() {
  SIGNING_IS_DEVELOPER_ID=0

  if [ -n "${DEVELOPER_ID_APPLICATION:-}" ]; then
    SIGNING_IDENTITY="${DEVELOPER_ID_APPLICATION}"
    SIGNING_LABEL="Developer ID (${SIGNING_IDENTITY})"
    SIGNING_IS_DEVELOPER_ID=1
    return
  fi

  if [ -n "${SIGNING_IDENTITY:-}" ]; then
    SIGNING_LABEL="${SIGNING_LABEL:-Custom (${SIGNING_IDENTITY})}"
    if [[ "${SIGNING_IDENTITY}" == *"Developer ID Application"* ]]; then
      SIGNING_IS_DEVELOPER_ID=1
    fi
    return
  fi

  local identities=""
  if command -v security >/dev/null 2>&1; then
    identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  fi

  local dev_id_re='^[[:space:]]*[0-9]+\)[[:space:]]+([0-9A-F]{40})[[:space:]]+"(Developer ID Application:[^"]+)"$'
  local apple_dev_re='^[[:space:]]*[0-9]+\)[[:space:]]+([0-9A-F]{40})[[:space:]]+"(Apple Development:[^"]+)"$'
  local line

  while IFS= read -r line; do
    if [[ "${line}" =~ ${dev_id_re} ]]; then
      SIGNING_IDENTITY="${BASH_REMATCH[1]}"
      SIGNING_LABEL="${BASH_REMATCH[2]}"
      SIGNING_IS_DEVELOPER_ID=1
      return
    fi
  done <<< "${identities}"

  while IFS= read -r line; do
    if [[ "${line}" =~ ${apple_dev_re} ]]; then
      SIGNING_IDENTITY="${BASH_REMATCH[1]}"
      SIGNING_LABEL="${BASH_REMATCH[2]}"
      return
    fi
  done <<< "${identities}"

  SIGNING_IDENTITY="-"
  SIGNING_LABEL="Ad-hoc (-)"
}
