#!/usr/bin/env bash
#
# test-owner-registry.sh — host test for the PS4 owner ledger and quotas.
#
# Builds PS4OwnerRegistry.h with ASan/UBSan and verifies lifecycle
# transitions, byte accounting, soft/hard admission and owner isolation.
# This does not need the Orbis toolchain.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${OUT:-${TMPDIR:-/tmp}/owner_registry_test}"
CXX="${CXX:-g++}"
PLATFORM_DIR="${PLATFORM_DIR:-$REPO_ROOT/src/kodi/xbmc/platform/ps4}"
if [[ ! -f "$PLATFORM_DIR/PS4OwnerRegistry.h" ]]; then
  PLATFORM_DIR="$REPO_ROOT/port/overlay/xbmc/platform/ps4"
fi
[[ -f "$PLATFORM_DIR/PS4OwnerRegistry.h" ]] || {
  echo "ERROR: PS4OwnerRegistry.h not found; initialize src/kodi or apply port/" >&2
  exit 2
}

mkdir -p "$(dirname "$OUT")"
cc -std=c17 -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer \
  -I"$PLATFORM_DIR" \
  -c "$PLATFORM_DIR/PS4OwnerLimits.c" \
  -o "$(dirname "$OUT")/PS4OwnerLimits.o"

"$CXX" -std=c++17 -O1 -g -pthread -fsanitize=address,undefined -fno-omit-frame-pointer \
  -I"$PLATFORM_DIR" \
  "$REPO_ROOT/tools/owner-registry-test/owner_registry_test.cpp" \
  "$(dirname "$OUT")/PS4OwnerLimits.o" \
  -o "$OUT"

"$OUT"

# C limits core semantics (precedence, clamps, parsing).
cc -std=c17 -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer \
  -I"$PLATFORM_DIR" \
  "$REPO_ROOT/scripts/test-owner-limits.c" \
  "$(dirname "$OUT")/PS4OwnerLimits.o" \
  -o "$(dirname "$OUT")/test-owner-limits"
"$(dirname "$OUT")/test-owner-limits"
