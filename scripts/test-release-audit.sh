#!/usr/bin/env bash
#
# test-release-audit.sh — host test for scripts/release-audit.sh.
#
# The real release ELF is expected to fail until PS4_DIAG=OFF lands.  This
# test uses synthetic files to prove that the gate detects a banned string
# and that a clean artifact passes.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AUDIT="$REPO_ROOT/scripts/release-audit.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/release-audit-test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

printf 'PS4_MEM_CANARY\n/home/test/proyectos/kodips4\n' >"$TMP/bad.elf"
cp "$TMP/bad.elf" "$TMP/bad.eboot"

if "$AUDIT" --elf "$TMP/bad.elf" --eboot "$TMP/bad.eboot" >"$TMP/bad.out" 2>&1; then
  echo "FAIL: release-audit accepted an artifact with PS4_MEM_CANARY" >&2
  exit 1
fi
grep -Fq 'PS4_MEM_CANARY' "$TMP/bad.out" || {
  echo "FAIL: release-audit did not report PS4_MEM_CANARY" >&2
  exit 1
}
grep -Fq '/home/' "$TMP/bad.out" || {
  echo "FAIL: release-audit did not report the build path" >&2
  exit 1
}

if ! "$AUDIT" --report --elf "$TMP/bad.elf" --eboot "$TMP/bad.eboot" >/dev/null 2>&1; then
  echo "FAIL: --report mode should not fail" >&2
  exit 1
fi

printf 'clean Kodi artifact\n' >"$TMP/clean.elf"
cp "$TMP/clean.elf" "$TMP/clean.eboot"
"$AUDIT" --elf "$TMP/clean.elf" --eboot "$TMP/clean.eboot" >/dev/null

echo "release-audit host test: PASS"
