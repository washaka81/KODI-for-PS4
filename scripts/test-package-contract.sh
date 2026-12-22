#!/usr/bin/env bash
#
# test-package-contract.sh — host self-test for check-package-contract.py.
#
# Exercises the gate with synthetic stages: provider payload, slim archive,
# PVR payload while the built-in is OFF, and a built-in PVR that still ships
# a .so.  The positive case runs only when a real ELF is available.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHECK="$REPO_ROOT/scripts/check-package-contract.py"
[[ -x "$CHECK" ]] || { echo "ERROR: $CHECK not found" >&2; exit 2; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/package-contract-test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

expect_fail() {
  if python3 "$CHECK" "$@" >/dev/null 2>&1; then
    fail "contract accepted an invalid stage: $*"
  fi
}

mkdir -p "$TMP/provider/media/kodi/addons"
touch "$TMP/provider/media/kodi/addons/provider.m3u"
expect_fail --stage "$TMP/provider" --expect-pvr OFF --slim 1 \
  && echo "provider payload rejected"

mkdir -p "$TMP/archive/media/kodi/addons/foo"
touch "$TMP/archive/media/kodi/addons/foo/libfoo.a"
expect_fail --stage "$TMP/archive" --expect-pvr OFF --slim 1 \
  && echo "slim archive rejected"

mkdir -p "$TMP/pvr-off/media/kodi/addons/pvr.iptvsimple/resources"
cat >"$TMP/pvr-off/media/kodi/addons/pvr.iptvsimple/addon.xml" <<'EOF'
<addon id="pvr.iptvsimple" version="1">
  <extension point="kodi.pvrclient" library_freebsd="pvr.iptvsimple.so"/>
</addon>
EOF
touch "$TMP/pvr-off/media/kodi/addons/pvr.iptvsimple/resources/settings.xml"
expect_fail --stage "$TMP/pvr-off" --expect-pvr OFF --slim 1 \
  && echo "PVR payload while built-in is OFF rejected"

mkdir -p "$TMP/pvr-so/media/kodi/addons/pvr.iptvsimple/resources"
cp "$TMP/pvr-off/media/kodi/addons/pvr.iptvsimple/addon.xml" \
  "$TMP/pvr-so/media/kodi/addons/pvr.iptvsimple/addon.xml"
cp "$TMP/pvr-off/media/kodi/addons/pvr.iptvsimple/resources/settings.xml" \
  "$TMP/pvr-so/media/kodi/addons/pvr.iptvsimple/resources/settings.xml"
touch "$TMP/pvr-so/media/kodi/addons/pvr.iptvsimple/pvr.iptvsimple.so"
expect_fail --stage "$TMP/pvr-so" --elf /nonexistent --expect-pvr ON --slim 1 \
  && echo "built-in PVR with a loadable .so rejected"

ELF="${ELF:-$REPO_ROOT/build/kodi-core.elf}"
if [[ -f "$ELF" ]] && nm -C "$ELF" 2>/dev/null | grep -q 'ADDON_Create'; then
  mkdir -p "$TMP/good/media/kodi/addons/pvr.iptvsimple/resources"
  cp "$TMP/pvr-off/media/kodi/addons/pvr.iptvsimple/addon.xml" \
    "$TMP/good/media/kodi/addons/pvr.iptvsimple/addon.xml"
  cp "$TMP/pvr-off/media/kodi/addons/pvr.iptvsimple/resources/settings.xml" \
    "$TMP/good/media/kodi/addons/pvr.iptvsimple/resources/settings.xml"
  python3 "$CHECK" --stage "$TMP/good" --elf "$ELF" --expect-pvr ON --slim 1 \
    >/dev/null
  echo "built-in PVR metadata accepted"
else
  echo "SKIP: $ELF not found or has no built-in PVR (positive case)"
fi

echo "package-contract host test: PASS"
