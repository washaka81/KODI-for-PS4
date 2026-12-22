#!/usr/bin/env bash
#
# test-ram-heap.sh — host test for the PS4 segmented RAM heap.
#
# Builds PS4RamHeap.cpp with ASan/UBSan and runs the allocator contract
# test (alignment, canaries, coalescing, realloc, ownership and trim).
# This does not need the Orbis toolchain; it only validates the allocator.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${OUT:-${TMPDIR:-/tmp}/ram_heap_test}"
CXX="${CXX:-g++}"
PLATFORM_DIR="${PLATFORM_DIR:-$REPO_ROOT/src/kodi/xbmc/platform/ps4}"
if [[ ! -f "$PLATFORM_DIR/PS4RamHeap.cpp" ]]; then
  PLATFORM_DIR="$REPO_ROOT/port/overlay/xbmc/platform/ps4"
fi
[[ -f "$PLATFORM_DIR/PS4RamHeap.cpp" ]] || {
  echo "ERROR: PS4RamHeap.cpp not found; initialize src/kodi or apply port/" >&2
  exit 2
}

mkdir -p "$(dirname "$OUT")"
"$CXX" -std=c++17 -O1 -g -pthread -fsanitize=address,undefined -fno-omit-frame-pointer \
  -I"$PLATFORM_DIR" \
  "$REPO_ROOT/tools/ram-heap-test/ram_heap_test.cpp" \
  "$PLATFORM_DIR/PS4RamHeap.cpp" \
  -o "$OUT"

"$OUT"
