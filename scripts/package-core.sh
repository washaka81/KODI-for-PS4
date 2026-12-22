#!/usr/bin/env bash
#
# package-core.sh — Package the Kodi core binary for the PS4.
#
# The core needs its resources (skins, system files, media) next to the
# executable, so the package carries them under media/kodi.  The application
# sets KODI_HOME to that directory and keeps the profile in $HOME.
#
set -euo pipefail

export DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export LD_LIBRARY_PATH="$ROOT_DIR/tools/ssl-compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
KODI_DIR="${KODI_SRC_DIR:-$ROOT_DIR/src/kodi}"
PS4SDK="${OO_PS4_TOOLCHAIN:-${PS4SDK:-}}"
if [[ -z "$PS4SDK" ]]; then
  for candidate in \
    "$HOME/ps4sdk/OpenOrbis/PS4Toolchain" \
    /opt/ps4/sdk \
    /opt/ps4/oosdk ; do
    if [[ -d "$candidate/bin/linux" ]]; then PS4SDK="$candidate"; break; fi
  done
fi
[[ -d "$PS4SDK/bin/linux" ]] || { echo "ERROR: PS4 SDK not found." >&2; exit 1; }

TOOLS="$PS4SDK/bin/linux"
STAGE="$ROOT_DIR/build/core-stage"
OUTPUT_DIR="${OUTPUT_DIR:-$ROOT_DIR/dist}"
CORE_ELF="${CORE_ELF:-$ROOT_DIR/build/kodi-core.elf}"
EBOOT="${EBOOT:-$ROOT_DIR/build/kodi-core-eboot.bin}"
CONTENT_ID="${CONTENT_ID:-IV0000-BREW99998_00-KODICORE00000000}"
TITLE_ID="${TITLE_ID:-BREW99998}"
TITLE="${TITLE:-KODI}"
VERSION="${VERSION:-0.0.1}"
# Release names may carry a pre-release suffix (0.1.3-alpha1), but the
# console's param.sfo APP_VER/VERSION fields are Utf8 with maxsize 8.  Use
# SFO_VERSION for the short form; the full VERSION still names the PKG.
# Long source labels do not fit in param.sfo (8 chars).  Keep the public
# alpha naming convention: 0.1.5-alpha-1 -> 0.1.5a1.
if [[ -z "${SFO_VERSION:-}" ]]; then
  if [[ "$VERSION" =~ ^([0-9]+\.[0-9]+\.[0-9]+)-alpha-([0-9]+)$ ]]; then
    SFO_VERSION="${BASH_REMATCH[1]}a${BASH_REMATCH[2]}"
  else
    SFO_VERSION="${VERSION%%-*}"
  fi
fi
CATEGORY="${CATEGORY:-gd}"

# param.sfo stores APP_VER/VERSION as Utf8 with maxsize 8.  The SDK tool
# prints an error but still returns 0 when the value does not fit, which
# produces a package the console rejects as damaged.
if (( ${#SFO_VERSION} > 8 )); then
  echo "ERROR: SFO_VERSION must be at most 8 characters for param.sfo (got '${SFO_VERSION}')" >&2
  exit 2
fi
SYSTEM_VER="${SYSTEM_VER:-0}"
ICON_PATH="${ICON_PATH:-$ROOT_DIR/packaging/icon0.png}"

[[ -f "$CORE_ELF" ]] || { echo "ERROR: $CORE_ELF not found." >&2; exit 1; }
[[ -f "$EBOOT" ]] || { echo "ERROR: $EBOOT not found." >&2; exit 1; }
# A truncated SELF (for example, if the disk fills while generating it) would
# boot with an error unrelated to the behaviour being tested.
elf_size=$(wc -c < "$CORE_ELF")
eboot_size=$(wc -c < "$EBOOT")
if [[ "${ALLOW_SMALL_EBOOT:-0}" != "1" ]] && (( eboot_size < elf_size / 2 )); then
  echo "ERROR: eboot ($eboot_size bytes) looks truncated for an ELF of $elf_size bytes" >&2
  echo "       Set ALLOW_SMALL_EBOOT=1 only after checking the SELF header." >&2
  exit 1
fi
[[ ${#CONTENT_ID} -eq 36 ]] || { echo "ERROR: content id must be 36 characters (got ${#CONTENT_ID}): $CONTENT_ID" >&2; exit 2; }
[[ -f "$ICON_PATH" ]] || { echo "ERROR: $ICON_PATH not found." >&2; exit 1; }

echo "Staging the package in $STAGE ..."
rm -rf "$STAGE"
mkdir -p "$STAGE/sce_sys/about" "$STAGE/sce_module" "$STAGE/media/kodi" "$OUTPUT_DIR"

cp "$EBOOT" "$STAGE/eboot.bin"
cp "$ICON_PATH" "$STAGE/sce_sys/icon0.png"

# Kodi resources: the skin, the system files and the media.
if [[ "${WITH_MEDIA:-1}" == "1" ]]; then
  cp -a "$KODI_DIR/addons/skin.estuary" "$STAGE/media/kodi/addons_tmp"
  mkdir -p "$STAGE/media/kodi/addons"
  mv "$STAGE/media/kodi/addons_tmp" "$STAGE/media/kodi/addons/skin.estuary"
  cp -a "$KODI_DIR/system" "$STAGE/media/kodi/system"
  cp -a "$KODI_DIR/media" "$STAGE/media/kodi/media"
  # The addon.xml definitions cmake generates in the build tree: the manifest
  # check in CAddonMgr::Init requires every mandatory addon to be findable.
  KODI_BUILD="${KODI_BUILD:-$ROOT_DIR/build/kodi-ps4}"
  if [[ ! -d "$KODI_BUILD/addons" && -d "$HOME/kodi-build-ps4/addons" ]]; then
    KODI_BUILD="$HOME/kodi-build-ps4"
  fi
  if [[ -d "$KODI_BUILD/addons" ]]; then
    cp -a "$KODI_BUILD/addons/." "$STAGE/media/kodi/addons/"
  else
    echo "ERROR: $KODI_BUILD/addons not found (build the core first)" >&2
    exit 1
  fi

  # The build tree can keep a pvr.iptvsimple from an earlier diagnostic
  # build.  A runtime package with the built-in OFF must not stage it,
  # regardless of SLIM_PKG.
  if [[ "${PS4_BUILTIN_PVR:-0}" != "1" && "${PS4_BUILTIN_PVR:-0}" != "ON" ]]; then
    rm -rf "$STAGE/media/kodi/addons/pvr.iptvsimple"
  fi

  # Slim packages drop the add-on .a placeholders.  The real code is linked
  # into Kodi; the archives only exist so the build tree can link them, and
  # the game add-on .a alone is ~159 MB.  No games in a vanilla Kodi package.
  if [[ "${SLIM_PKG:-0}" == "1" ]]; then
    find "$STAGE/media/kodi/addons" -type f -name '*.a' -delete 2>/dev/null || true
    if [[ "${PS4_BUILTIN_PVR:-0}" == "1" || "${PS4_BUILTIN_PVR:-0}" == "ON" ]]; then
      # The PVR code is linked into kodi-ps4; the package only needs the
      # add-on metadata, settings and language resources.
      rm -f "$STAGE/media/kodi/addons/pvr.iptvsimple/pvr.iptvsimple.so"
      echo "PVR metadata kept (built-in), .so removed"
    else
      rm -rf "$STAGE/media/kodi/addons/pvr.iptvsimple"
      echo "Static add-on archives/PVR payload removed (slim package)"
    fi
  fi

  # Python is linked statically; ship its standard library at the prefix that
  # XBPython sets in PYTHONHOME.
  PYTHON_LIB="${PYTHON_LIB:-${DEPS_PS4:-/tmp/kodi-deps-ps4}/lib/python3.14}"
  if grep -q 'ENABLE_PYTHON:BOOL=ON' "$KODI_BUILD/CMakeCache.txt" 2>/dev/null; then
    if [[ ! -d "$PYTHON_LIB" ]]; then
      echo "ERROR: ENABLE_PYTHON=ON but $PYTHON_LIB is missing." >&2
      echo "       Build the PS4 Python stdlib or reconfigure with ENABLE_PYTHON=OFF." >&2
      exit 1
    fi
    mkdir -p "$STAGE/media/kodi/system/python/lib"
    cp -a "$PYTHON_LIB" "$STAGE/media/kodi/system/python/lib/"
    if [[ -f "$ROOT_DIR/port/python/sitecustomize.py" ]]; then
      cp "$ROOT_DIR/port/python/sitecustomize.py" \
        "$STAGE/media/kodi/system/python/lib/python3.14/sitecustomize.py"
    fi
    echo "Python stdlib: $(du -sh "$STAGE/media/kodi/system/python/lib/python3.14" | cut -f1)"
    # Also ship a zip so the runtime can extract the stdlib through Kodi's
    # VFS when app0 does not expose the directory tree to POSIX/CPython.
    python3 - "$STAGE/media/kodi/system/python/lib/python3.14" "$STAGE/media/kodi/system/python314.zip" <<'PY'
import os, sys, zipfile
root, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, "w", zipfile.ZIP_STORED) as z:
    for dirpath, _, names in os.walk(root):
        for name in sorted(names):
            full = os.path.join(dirpath, name)
            z.write(full, os.path.relpath(full, root))
print(f"Python zip: {out}")
PY
  fi
  # Slim packages drop the CPython test suite and developer-only modules.
  # They are never imported by Kodi add-ons and each file/directory costs a
  # 64 KiB PFS block in the fake PKG.
  if [[ "${SLIM_PKG:-0}" == "1" ]]; then
    PY_STDLIB="$STAGE/media/kodi/system/python/lib/python3.14"
    if [[ -d "$PY_STDLIB" ]]; then
      rm -rf "$PY_STDLIB/test" "$PY_STDLIB/ensurepip" "$PY_STDLIB/idlelib" \
             "$PY_STDLIB/tkinter" "$PY_STDLIB/lib2to3" "$PY_STDLIB/pydoc_data" \
             "$PY_STDLIB/turtledemo" "$PY_STDLIB/venv"
      echo "Python stdlib trimmed (slim package)"
    fi
  fi
  # Trim heavy addon payloads that are not needed to boot into the GUI.
  # addon.xml stays so the mandatory manifest check keeps working; missing
  # content can be reinstalled from the boxed repository.xbmc.org (which is
  # kept).  Estuary, the default game controller and the repository are
  # never trimmed.
  if [[ "${PRUNE_ADDONS:-0}" == "1" ]]; then
    PRUNE_LIST="webinterface.default resource.images.weathericons.default
      service.xbmc.versioncheck game.controller.snes game.controller.keyboard
      game.controller.mouse metadata.themoviedb.org.python
      metadata.tvshows.themoviedb.org.python metadata.generic.artists
      metadata.generic.albums metadata.artists.universal
      metadata.album.universal audioencoder.kodi.builtin.wma
      audioencoder.kodi.builtin.aac"
    for addon in $PRUNE_LIST; do
      dir="$STAGE/media/kodi/addons/$addon"
      [[ -d "$dir" ]] || continue
      find "$dir" -type f ! -name addon.xml -delete 2>/dev/null || true
      find "$dir" -mindepth 1 -type d -empty -delete 2>/dev/null || true
    done
    echo "Addons trimmed (addon.xml kept); reinstall from repository.xbmc.org"
  fi
  # Slim release: optional add-ons that the boxed repository can reinstall.
  # Keep PVR, skin, metadata, game controllers and repository.xbmc.org.
  if [[ "${SLIM_PKG:-0}" == "1" ]]; then
    SLIM_LIST="webinterface.default resource.images.weathericons.default
      service.xbmc.versioncheck audioencoder.kodi.builtin.wma
      audioencoder.kodi.builtin.aac"
    for addon in $SLIM_LIST; do
      dir="$STAGE/media/kodi/addons/$addon"
      [[ -d "$dir" ]] || continue
      find "$dir" -type f ! -name addon.xml -delete 2>/dev/null || true
      find "$dir" -mindepth 1 -type d -empty -delete 2>/dev/null || true
    done
    echo "Optional addons trimmed (slim package)"
  fi

  # Clear shader used by the glshim engine (sceGnm clear utility).
  mkdir -p "$STAGE/assets/misc"
  if ! cp "$ROOT_DIR/tools/gnm-engine/assets/misc/clear.frag.sb" "$STAGE/assets/misc/"; then
    echo "ERROR: clear.frag.sb missing; glshim cannot clear the screen" >&2
    exit 1
  fi

  # Precompiled shader binaries (Piglet container + PSSL reflection, keyed by
  # the djb2 hash of the final GLSL source).  Fail if the directory is stale:
  # a mismatch leaves the GUI black at runtime.
  if [[ ! -d "$ROOT_DIR/build/shaderbin" ]]; then
    echo "ERROR: build/shaderbin not found; generate the shader blobs before packaging" >&2
    exit 1
  fi
  mkdir -p "$STAGE/media/kodi/system/shaders/bin"
  cp -a "$ROOT_DIR/build/shaderbin/." "$STAGE/media/kodi/system/shaders/bin/"
  # Validate the staged blobs and, for the base package, strip the optional
  # shader-preset blobs (those belong to an add-on, never to the generic PKG).
  if ! python3 "$ROOT_DIR/scripts/check-shader-bins.py" \
      --shaders-dir "$KODI_DIR/system/shaders/GLES/2.0" \
      --out "$STAGE/media/kodi/system/shaders/bin" \
      --strip-crt; then
    echo "ERROR: stale shader blobs; refusing to package a black GUI" >&2
    exit 1
  fi
  echo "Shader blobs: $(ls "$STAGE/media/kodi/system/shaders/bin" | wc -l)"
  # Desktop GL shaders are not used on the PS4 (GLES); drop the sources but
  # keep the GLES sources and the precompiled blobs.
  if [[ "${SLIM_PKG:-0}" == "1" ]]; then
    rm -rf "$STAGE/media/kodi/system/shaders/GL"
    echo "Desktop GL shaders trimmed (slim package)"
  fi
fi

# System helper files from the OpenOrbis toolchain.  The three support modules
# are required; keystone is optional because LibOrbisPkg generates it when the
# GP4 project omits it (fresh toolchain releases do not ship a keystone file).
"$ROOT_DIR/scripts/copy-ps4-sdk-file.sh" "$PS4SDK" \
  "sce_sys/keystone" "$STAGE/sce_sys/keystone" --optional
"$ROOT_DIR/scripts/copy-ps4-sdk-file.sh" "$PS4SDK" \
  "sce_sys/about/right.sprx" "$STAGE/sce_sys/about/right.sprx"
"$ROOT_DIR/scripts/copy-ps4-sdk-file.sh" "$PS4SDK" \
  "sce_module/libc.prx" "$STAGE/sce_module/libc.prx"
"$ROOT_DIR/scripts/copy-ps4-sdk-file.sh" "$PS4SDK" \
  "sce_module/libSceFios2.prx" "$STAGE/sce_module/libSceFios2.prx"

SFO="$STAGE/sce_sys/param.sfo"
"$TOOLS/PkgTool.Core" sfo_new "$SFO"
"$TOOLS/PkgTool.Core" sfo_setentry "$SFO" APP_TYPE --type Integer --maxsize 4 --value 1
"$TOOLS/PkgTool.Core" sfo_setentry "$SFO" APP_VER --type Utf8 --maxsize 8 --value "$SFO_VERSION"
# ATTRIBUTE bit 29 (0x20000000) is the "supports HDR" flag.  The current
# runtime does not have a 10-bit BT.2020/PQ swapchain with HDR10 metadata,
# so advertising HDR here would be false.  Enable it only when that pipeline
# is actually built and validated (HDR_READY=1).
HDR_ATTRIBUTE=0
if [[ "${HDR_READY:-0}" == "1" ]]; then
  HDR_ATTRIBUTE=536870912
fi
"$TOOLS/PkgTool.Core" sfo_setentry "$SFO" ATTRIBUTE --type Integer --maxsize 4 --value "$HDR_ATTRIBUTE"
"$TOOLS/PkgTool.Core" sfo_setentry "$SFO" CATEGORY --type Utf8 --maxsize 4 --value "$CATEGORY"
"$TOOLS/PkgTool.Core" sfo_setentry "$SFO" CONTENT_ID --type Utf8 --maxsize 48 --value "$CONTENT_ID"
"$TOOLS/PkgTool.Core" sfo_setentry "$SFO" DOWNLOAD_DATA_SIZE --type Integer --maxsize 4 --value 0
"$TOOLS/PkgTool.Core" sfo_setentry "$SFO" SYSTEM_VER --type Integer --maxsize 4 --value "$SYSTEM_VER"
"$TOOLS/PkgTool.Core" sfo_setentry "$SFO" TITLE --type Utf8 --maxsize 128 --value "$TITLE"
"$TOOLS/PkgTool.Core" sfo_setentry "$SFO" TITLE_ID --type Utf8 --maxsize 12 --value "$TITLE_ID"
"$TOOLS/PkgTool.Core" sfo_setentry "$SFO" VERSION --type Utf8 --maxsize 8 --value "$SFO_VERSION"

# sfo_setentry returns 0 even when it rejects an oversized value.  Verify the
# mandatory version fields before building the PKG.
if ! "$TOOLS/PkgTool.Core" sfo_listentries "$SFO" | grep -q "^APP_VER .*${SFO_VERSION}" ||
   ! "$TOOLS/PkgTool.Core" sfo_listentries "$SFO" | grep -q "^VERSION .*${SFO_VERSION}"; then
  echo "ERROR: param.sfo does not contain APP_VER/VERSION='${SFO_VERSION}'" >&2
  exit 1
fi

# Never package user data, credentials or a concrete console configuration.
"$ROOT_DIR/scripts/privacy-check.sh" "$STAGE"

# Package/runtime contract: slim layout, no provider payload, and built-in
# add-ons represented by metadata/resources only.  This keeps the runtime
# independent from any specific skin, provider or loadable library.
if [[ -x "$ROOT_DIR/scripts/check-package-contract.py" ]]; then
  python3 "$ROOT_DIR/scripts/check-package-contract.py" \
    --stage "$STAGE" \
    --elf "$CORE_ELF" \
    --expect-pvr "${PS4_BUILTIN_PVR:-OFF}" \
    --slim "${SLIM_PKG:-0}"
fi

GP4="$STAGE/kodi-core.gp4"
export OO_PS4_TOOLCHAIN="$PS4SDK"
# The SDK tool only accepts a flat list of files, the Kodi resources need
# the whole directory tree.
python3 "$ROOT_DIR/scripts/make-gp4.py" "$STAGE" "$GP4" "$CONTENT_ID"

echo "Building the fake PKG ..."
"$TOOLS/PkgTool.Core" pkg_build "$GP4" "$OUTPUT_DIR"

PKG_FILE="$OUTPUT_DIR/${CONTENT_ID}.pkg"
[[ -f "$PKG_FILE" ]] || { echo "ERROR: package not created" >&2; exit 1; }

# Preserve the matching ELF and symbol map for crash symbolization.  A crash
# address is only resolvable against the exact build that produced it; the
# old packages kept no ELF and the 0.1.3b crash had to be reconstructed from
# the PKG.  dist/ remains code-only; build/symbols is host-only and ignored.
SYMBOLS_DIR="${KODI_SYMBOLS_DIR:-$ROOT_DIR/build/symbols}"
SYMBOL_SOURCE="${PS4_SYMBOL_ELF:-$CORE_ELF}"
if [[ -f "$SYMBOL_SOURCE" ]]; then
  mkdir -p "$SYMBOLS_DIR"
  SYMBOL_ELF="$SYMBOLS_DIR/kodi-core-${VERSION}.elf"
  if cp -f "$SYMBOL_SOURCE" "$SYMBOL_ELF"; then
    if command -v nm >/dev/null 2>&1; then
      nm -n -C "$SYMBOL_ELF" > "$SYMBOLS_DIR/kodi-core-${VERSION}.nm" || true
    fi
    echo "Symbols: $SYMBOL_ELF"
  else
    echo "WARNING: could not archive the ELF for crash symbolization" >&2
  fi
fi

echo "PKG built: $PKG_FILE"
echo "Upload command (set CONSOLE to your console IP):"
echo "  CONSOLE=<ip> ./scripts/console-pkg.sh push \"$PKG_FILE\" kodi-ps4-${VERSION}.pkg"
if command -v sha256sum >/dev/null 2>&1; then
  sha256sum "$PKG_FILE"
else
  shasum -a 256 "$PKG_FILE"
fi
