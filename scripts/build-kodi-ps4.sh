#!/usr/bin/env bash
#
# build-kodi-ps4.sh — Build the Kodi core cross-build for PS4.
#
# Usage: ./scripts/build-kodi-ps4.sh [BUILD_DIR] [TARGET...]
#
# Defaults to building the `kodi` executable target.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
"$REPO_ROOT/scripts/ensure-build-deps.sh" >/dev/null 2>&1 || true
BUILD_DIR="${1:-$REPO_ROOT/build/kodi-ps4}"
shift || true
TARGETS=("$@")
[[ ${#TARGETS[@]} -eq 0 ]] && TARGETS=(kodi)

JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}"

# Kodi's FindSWIG uses find_program(... NO_CACHE ...), so a cached
# SWIG_EXECUTABLE is ignored when CMake reconfigures.  Put the host SWIG
# built by setup-swig.sh on PATH; ensure-build-deps.sh keeps the /tmp
# symlink alive after a reboot.
SWIG_PREFIX="${SWIG_PREFIX:-/tmp/kodi-ps4/swig-install}"
SWIG_BIN="$SWIG_PREFIX/bin"
if [[ -d "$SWIG_BIN" ]]; then
  export PATH="$SWIG_BIN:$PATH"
fi
# The SWIG binary keeps the configure-time prefix in its compiled-in
# SWIG_LIB path; if the tree was copied from /tmp/opencode, that path no
# longer exists and the Python binding fails with "Unable to open
# 'swigcompat.swg'".  Point SWIG at the installed library files.
if [[ -z "${SWIG_LIB:-}" ]]; then
  for swig_dir in "$SWIG_PREFIX"/share/swig/*; do
    if [[ -f "$swig_dir/swigcompat.swg" ]]; then
      export SWIG_LIB="$swig_dir"
      break
    fi
  done
fi

log() { printf '\033[1;36m[build]\033[0m %s\n' "$*"; }

TOOLCHAIN="${PS4SDK:-${OO_PS4_TOOLCHAIN:-$HOME/ps4sdk/OpenOrbis/PS4Toolchain}}"
log "patching PS4 toolchain runtime libraries ($TOOLCHAIN)"
"$REPO_ROOT/scripts/patch-toolchain.sh" --toolchain "$TOOLCHAIN"

[[ -d "$BUILD_DIR" ]] || die_noop=1
if [[ ! -f "$BUILD_DIR/CMakeCache.txt" ]]; then
  printf '\033[1;31m[fail]\033[0m no build tree at %s — run scripts/configure-kodi-ps4.sh first\n' "$BUILD_DIR" >&2
  exit 1
fi

log "BUILD_DIR = $BUILD_DIR"
log "TARGETS   = ${TARGETS[*]}  (JOBS=$JOBS)"

# Warn if src/kodi does not match the port/ capture (this does not block
# clean-base builds, but avoids compiling a half-applied tree by accident).
if [[ -d "$REPO_ROOT/port" && -x "$REPO_ROOT/scripts/kodi-port.sh" ]]; then
  if ! "$REPO_ROOT/scripts/kodi-port.sh" verify >/dev/null 2>&1; then
    printf '\033[1;33m[warn]\033[0m src/kodi no coincide con port/; revisa kodi-port.sh capture/apply\n' >&2
  fi
fi

# Check whether xbmc/xbmc master changed files the port already touched.
# This is informational: an overlap does not block the build, but it must
# be reviewed before accepting the result.
if [[ "${SKIP_UPSTREAM_CHECK:-0}" != "1" ]]; then
  log "revisando cambios de xbmc/xbmc master (informe: build/upstream-check.txt)"
  if ! "$REPO_ROOT/scripts/check-upstream.sh" --quiet; then
    printf '\033[1;33m[warn]\033[0m upstream check failed; continuing with the build\n' >&2
  fi
fi

cmake --build "$BUILD_DIR" --target "${TARGETS[@]}" -j"$JOBS"
