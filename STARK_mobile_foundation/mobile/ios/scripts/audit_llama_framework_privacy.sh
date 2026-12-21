#!/bin/bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: $0 /path/to/STARK.app" >&2
  exit 2
fi

APP="$1"
FRAMEWORK="$APP/Frameworks/llama.framework"
BIN="$FRAMEWORK/llama"
MANIFEST="$FRAMEWORK/PrivacyInfo.xcprivacy"

test -d "$FRAMEWORK" || { echo "llama.framework missing from $APP" >&2; exit 1; }
test -f "$BIN" || { echo "llama.framework executable missing: $BIN" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Check direct imported references to Apple's published FileTimestamp required-reason APIs.
nm -u "$BIN" 2>/dev/null | awk '{print $NF}' | sed 's/^_//' |
  grep -E '^(stat|fstat|lstat|getattrlist|getattrlistbulk|fgetattrlist|getattrlistat)$' > "$TMP/required-api-symbols" || true

# Check Objective-C selectors commonly used by Foundation file-metadata wrappers.
strings -a "$BIN" |
  grep -E 'attributesOfItemAtPath:error:|fileModificationDate|NSFileModificationDate|NSFileCreationDate|contentModificationDateKey|creationDateKey' > "$TMP/metadata-selectors" || true

if [[ -s "$TMP/required-api-symbols" || -s "$TMP/metadata-selectors" ]]; then
  echo "Potential file-metadata API references found in llama.framework:" >&2
  cat "$TMP/required-api-symbols" "$TMP/metadata-selectors" >&2
  if [[ ! -f "$MANIFEST" ]]; then
    echo "Framework-level PrivacyInfo.xcprivacy is required for manual review before release." >&2
    exit 1
  fi
fi

if [[ -f "$MANIFEST" ]]; then
  plutil -lint "$MANIFEST"
  echo "llama.framework privacy manifest present and syntactically valid."
else
  echo "No direct FileTimestamp symbols or scanned metadata selectors found; no framework manifest requirement identified by this static check."
  echo "This static check is not a complete privacy certification; retain the source audit and review the signed archive privacy report."
fi
