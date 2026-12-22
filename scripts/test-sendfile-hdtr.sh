#!/usr/bin/env bash
#
# test-sendfile-hdtr.sh — host regression for the NULL-vector guard in the
# PS4 sendfile fallback (CPython 3.14 leaves hdr_cnt/trl_cnt uninitialized).
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CXX="${CXX:-g++}"
PLATFORM_DIR="$REPO_ROOT/src/kodi/xbmc/platform/ps4"
BIN="$(mktemp "${TMPDIR:-/tmp}/sendfile-hdtr.XXXXXX")"
trap 'rm -f "$BIN"' EXIT

if [[ ! -f "$PLATFORM_DIR/PS4SendfilePolicy.h" ]]; then
  echo "sendfile-hdtr: SKIP (src/kodi not initialized)"
  exit 0
fi

"$CXX" -std=c++17 -Wall -Wextra -Werror \
  -I "$PLATFORM_DIR" \
  "$REPO_ROOT/scripts/test-sendfile-hdtr.cpp" \
  -o "$BIN"
"$BIN"
