#!/usr/bin/env bash
#
# test-thread-budget.sh — host test for the PS4 thread/stack budget.
#
# Compiles the header-only budget with ASan/UBSan and verifies admission,
# stack accounting, rejection, peak tracking and concurrent reserve/release.
# It does not need Kodi or the Orbis toolchain.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${OUT:-${TMPDIR:-/tmp}/thread_budget_test}"
CXX="${CXX:-g++}"
HEADER_DIR="${THREAD_BUDGET_HEADER_DIR:-}"

if [[ -z "$HEADER_DIR" ]]; then
  for candidate in \
    "$REPO_ROOT/src/kodi/xbmc/platform/ps4" \
    "$REPO_ROOT/port/overlay/xbmc/platform/ps4" \
    "$REPO_ROOT/build/port-runtime/overlay/xbmc/platform/ps4" \
    "$REPO_ROOT/build/kodi-22rc2-clean/xbmc/platform/ps4"; do
    if [[ -f "$candidate/PS4ThreadBudget.h" ]]; then
      HEADER_DIR="$candidate"
      break
    fi
  done
fi

[[ -n "$HEADER_DIR" ]] || {
  echo "ERROR: PS4ThreadBudget.h not found; set THREAD_BUDGET_HEADER_DIR" >&2
  exit 2
}

mkdir -p "$(dirname "$OUT")"
"$CXX" -std=c++17 -O1 -g -pthread -fsanitize=address,undefined -fno-omit-frame-pointer \
  -I"$HEADER_DIR" \
  "$REPO_ROOT/tools/thread-budget-test/thread_budget_test.cpp" \
  -o "$OUT"

"$OUT"
echo "thread-budget host test: PASS"
