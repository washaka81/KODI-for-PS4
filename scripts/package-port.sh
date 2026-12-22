#!/usr/bin/env bash
#
# package-port.sh — rebuild the port from port/, compile and package.
#
# Usage:
#   ./scripts/package-port.sh [name]
#
# The name is only used for the remote file (kodi-ps4-<name>.pkg).
# Changes must be captured in port/ (kodi-port.sh capture).
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NAME="${1:-port}"
if [[ -z "${BUILD_DIR:-}" ]]; then
  # Prefer the OpenSSL/external-FFmpeg tree: the internal-FFmpeg tree does
  # not contain the port's ps4http protocol or h264_videodec2 decoder.
  if [[ -f "$REPO_ROOT/build/kodi-ps4-openssl/CMakeCache.txt" ]]; then
    BUILD_DIR="$REPO_ROOT/build/kodi-ps4-openssl"
  else
    BUILD_DIR="$REPO_ROOT/build/kodi-ps4"
  fi
fi
TOOLCHAIN="${PS4SDK:-${OO_PS4_TOOLCHAIN:-$HOME/ps4sdk/OpenOrbis/PS4Toolchain}}"
export OO_PS4_TOOLCHAIN="$TOOLCHAIN"
export PS4SDK="$TOOLCHAIN"
export KODI_BUILD="$BUILD_DIR"
export DEPS_PS4="${DEPS_PS4:-${KODI_DEPS:-/tmp/kodi-deps-ps4}}"
export KODI_DEPS="$DEPS_PS4"
# Runtime-only packages leave the legacy PVR built-in OFF.  A diagnostic
# IPTV build can opt in; the add-on binary is then linked into the
# executable and only its metadata/resources travel in the package.
PVR_BUILTIN="${PS4_BUILTIN_PVR:-OFF}"
# Diagnostics are ON in the dev series and OFF in the release series.  The
# option changes the compile definitions globally, so the cache must match.
PS4_DIAG="${PS4_DIAG:-ON}"

CONTENT_ID="${CONTENT_ID:-IV0000-FGNM00012_00-KODIGNM000000000}"
TITLE_ID="${TITLE_ID:-FGNM00012}"
TITLE="${TITLE:-KODI}"
# Default to the source line in VERSION (0.1.6-alpha-1) instead of a
# placeholder: the PKG name and the SFO APP_VER must identify the build.
if [[ -z "${VERSION:-}" && -f "$REPO_ROOT/VERSION" ]]; then
  VERSION="$(tr -d '[:space:]' < "$REPO_ROOT/VERSION")"
fi
VERSION="${VERSION:-0.0.1}"
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}"
if command -v sha256sum >/dev/null 2>&1; then
  SHA256=(sha256sum)
else
  SHA256=(shasum -a 256)
fi

log() { printf '\033[1;36m[package]\033[0m %s\n' "$*"; }
die() {
  printf '\033[1;31m[fail]\033[0m %s\n' "$*" >&2
  exit 1
}

[[ -d "$BUILD_DIR" ]] || die "build tree not found: $BUILD_DIR"
# Anchor relative BUILD_DIR values: the pvr.iptvsimple configure resolves
# its CMAKE_PREFIX_PATH from the addon build dir, so a relative tree path
# silently breaks find_package(Kodi).
BUILD_DIR="$(cd "$BUILD_DIR" && pwd)"
[[ -x "$TOOLCHAIN/bin/linux/create-fself" ]] || die "PS4 toolchain not found"
mkdir -p "$REPO_ROOT/build"

log "1/4 applying and verifying port/ on src/kodi"
apply_args=()
[[ "${PORT_FORCE_APPLY:-0}" == "1" ]] && apply_args+=(--force)
"$REPO_ROOT/scripts/kodi-port.sh" apply "${apply_args[@]}"
"$REPO_ROOT/scripts/kodi-port.sh" verify

# The add-on build recipes use the Kodi devkit headers copied into the build
# tree.  Kodi's configure step does not always refresh them after a port
# apply, so a header-only ABI/lifecycle fix can silently compile add-ons
# against the previous copy (found with REA on client.cpp.obj: the AP
# single-object fix was absent).  Sync the applied source before any addon.
DEVKIT_SRC="$REPO_ROOT/src/kodi/xbmc/addons/kodi-dev-kit/include/kodi"
DEVKIT_DST="$BUILD_DIR/build/include/kodi"
if [[ -d "$DEVKIT_SRC" && -d "$DEVKIT_DST" ]]; then
  cp -a "$DEVKIT_SRC/." "$DEVKIT_DST/"
  log "devkit headers synced from src/kodi"
else
  log "devkit header sync skipped (source or build include missing)"
fi

log "2/4 building libglshim.a"
make -C "$REPO_ROOT/tools/gnm-engine/glshim" -j"$JOBS" \
  OPENGNM_PATH="${OPENGNM_PATH:-${HOME}/kodi-build-deps/opengnm}" \
  FREEGNM_PATH="${FREEGNM_PATH:-${HOME}/kodi-build-deps/freegnm}"

# The static pvr.iptvsimple library is legacy: the PS4 SDK dlopen() is a
# stub and the add-on was linked into the executable.  Runtime packages do
# not patch or link add-ons; Kodi resolves them.  The runtime-only path is
# the default: if the legacy build script is absent, force SKIP_PVR_BUILD=1.
if [[ ! -x "$REPO_ROOT/scripts/build-pvr-iptvsimple.sh" ]]; then
  SKIP_PVR_BUILD=1
fi
if [[ -x "$REPO_ROOT/scripts/build-pvr-iptvsimple.sh" && "${SKIP_PVR_BUILD:-0}" != "1" ]]; then
  if ! KODI_BUILD_DIR="$BUILD_DIR" "$REPO_ROOT/scripts/build-pvr-iptvsimple.sh"; then
    if [[ "${ALLOW_MISSING_PVR:-0}" == "1" ]]; then
      printf '\033[1;33m[warn]\033[0m pvr.iptvsimple failed; the PKG will not include IPTV\n' >&2
    else
      die "pvr.iptvsimple failed; use ALLOW_MISSING_PVR=1 to package without IPTV"
    fi
  fi
elif [[ "${SKIP_PVR_BUILD:-0}" == "1" ]]; then
  log "skipping pvr.iptvsimple build (SKIP_PVR_BUILD=1): runtime-only package"
fi

# Runtime/slim packages do not ship emulator or add-on payloads.  Kodi's
# add-on manager resolves add-ons; the runtime only provides the host and
# the generic PRX loader.  Game cores are not part of this series.

# A bare `cmake -D...` loses the toolchain/SWIG/python options; rerun the
# full configure with the same build tree.  Keep the PVR built-in optional:
# runtime packages default to OFF, an IPTV diagnostic can set it to ON.
cached_diag=""
if [[ -f "$BUILD_DIR/CMakeCache.txt" ]]; then
  cached_diag="$(sed -n 's/^PS4_DIAG:BOOL=//p' "$BUILD_DIR/CMakeCache.txt" | head -1)"
fi
if [[ "${SKIP_PVR_BUILD:-0}" == "1" || "$PVR_BUILTIN" == "ON" ||
      "$PS4_DIAG" != "${cached_diag:-}" ]]; then
  log "reconfiguring CMake (PS4_BUILTIN_PVR=$PVR_BUILTIN PS4_DIAG=$PS4_DIAG)"
  PS4_BUILTIN_PVR="$PVR_BUILTIN" PS4_DIAG="$PS4_DIAG" \
    "$REPO_ROOT/scripts/configure-kodi-ps4.sh" "$BUILD_DIR"
fi

log "3/4 building kodi-ps4"
JOBS="$JOBS" "$REPO_ROOT/scripts/build-kodi-ps4.sh" "$BUILD_DIR" kodi

if [[ -d "$REPO_ROOT/port/addons/script.ps4.launcher" ]]; then
  rm -rf "$BUILD_DIR/addons/script.ps4.launcher"
  cp -a "$REPO_ROOT/port/addons/script.ps4.launcher" "$BUILD_DIR/addons/"
fi

log "4/4 packaging"
cp "$BUILD_DIR/kodi-ps4" "$REPO_ROOT/build/kodi-core.elf"
python3 "$REPO_ROOT/scripts/patch-absolute-relocs.py" "$REPO_ROOT/build/kodi-core.elf"
python3 "$REPO_ROOT/scripts/patch-openssl-noadx.py" "$REPO_ROOT/build/kodi-core.elf"
if [[ "$PS4_DIAG" == "OFF" ]]; then
  # These scripts need .symtab/.rela, so strip only after both patches.
  python3 "$REPO_ROOT/scripts/patch-release-paths.py" "$REPO_ROOT/build/kodi-core.elf"
  # Keep the matching unstripped ELF for crash symbolization; the package
  # itself keeps .symtab (create-fself requires it) but drops debug info.
  cp -f "$REPO_ROOT/build/kodi-core.elf" "$REPO_ROOT/build/kodi-core-unstripped.elf"
  PS4_SYMBOL_ELF="$REPO_ROOT/build/kodi-core-unstripped.elf"
  strip --strip-debug "$REPO_ROOT/build/kodi-core.elf"
fi
# Keep DT_SCE_FILENAME relative: absolute host paths must not leak into
# the SELF (OpenOrbis-ARM64-Kit packaging note).
(
  cd "$REPO_ROOT"
  "$TOOLCHAIN/bin/linux/create-fself" \
    -in="build/kodi-core.elf" \
    -out="build/kodi-core.oelf" \
    -eboot="build/kodi-core-eboot.bin" \
    -paid=0x3800000000000035 \
    -authinfo="000000000000000000000000001C004000FF000000000080000000000000000000000000000000000000008000400040000000000000008000000000000000080040FFFF000000F000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
)

EBOOT="$REPO_ROOT/build/kodi-core-eboot.bin" \
CORE_ELF="$REPO_ROOT/build/kodi-core.elf" \
WITH_MEDIA=1 \
VERSION="$VERSION" \
SFO_VERSION="${SFO_VERSION:-}" \
PS4_SYMBOL_ELF="${PS4_SYMBOL_ELF:-}" \
KODI_BUILD="$BUILD_DIR" \
PYTHON_LIB="${PYTHON_LIB:-${DEPS_PS4:-${HOME}/kodi-deps-ps4}/lib/python3.14}" \
PS4_BUILTIN_PVR="$PVR_BUILTIN" \
CONTENT_ID="$CONTENT_ID" \
TITLE_ID="$TITLE_ID" \
TITLE="$TITLE" \
  "$REPO_ROOT/scripts/package-core.sh"

OUTPUT_DIR="${OUTPUT_DIR:-$REPO_ROOT/dist}"
PKG="$OUTPUT_DIR/${CONTENT_ID}.pkg"
[[ -f "$PKG" ]] || die "PKG was not created: $PKG"
log "validating PKG"
DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1 \
LD_LIBRARY_PATH="$REPO_ROOT/tools/ssl-compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
  "$TOOLCHAIN/bin/linux/PkgTool.Core" pkg_validate "$PKG" >/dev/null
VERSIONED_PKG="$OUTPUT_DIR/kodi-ps4-${VERSION}.pkg"
cp "$PKG" "$VERSIONED_PKG"
"${SHA256[@]}" "$PKG" "$VERSIONED_PKG"

# Diagnostic/release gate.  A release build (PS4_DIAG=OFF) must pass the
# audit; the dev build keeps the report so the probes it carries are visible.
[[ "$PS4_DIAG" == "OFF" ]] && RELEASE_AUDIT_STRICT=1
if [[ -x "$REPO_ROOT/scripts/release-audit.sh" ]]; then
  if [[ "${RELEASE_AUDIT_STRICT:-0}" == "1" ]]; then
    "$REPO_ROOT/scripts/release-audit.sh"
  else
    "$REPO_ROOT/scripts/release-audit.sh" --report || true
  fi
fi

log "next: upload and verify on console"
printf '  CONSOLE=<ip> REMOTE_DIR=/data/pkg ./scripts/console-pkg.sh push %s kodi-ps4-%s.pkg\n' "$VERSIONED_PKG" "$VERSION"
