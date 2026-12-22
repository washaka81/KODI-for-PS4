#!/usr/bin/env bash
#
# copy-ps4-sdk-file.sh — copy a helper file shipped by the OpenOrbis SDK.
#
# Fresh OpenOrbis toolchain releases ship the support modules under
# samples/<name>/... and src/modules/, but not under every sample package and
# not always as loose files.  This helper searches the SDK for the requested
# relative path and copies it to the destination.
#
# Usage: ./scripts/copy-ps4-sdk-file.sh <sdk-dir> <relative-path> <dest> [--optional]
#
# Exit status is 1 when the file is missing unless --optional is given.
# --optional is used for sce_sys/keystone: LibOrbisPkg's PkgTool generates the
# keystone itself when the GP4 project does not contain one.
#
set -euo pipefail

if (($# < 3)); then
  echo "usage: $0 <sdk-dir> <relative-path> <dest> [--optional]" >&2
  exit 2
fi
SDK="$1"
REL="$2"
DEST="$3"
OPTIONAL="${4:-}"

find_in_tree() {
  local candidate
  for candidate in \
    "$SDK/samples/graphics/$REL" \
    "$SDK/$REL" \
    "$SDK/src/modules/$(basename "$REL")" \
    "$SDK/bin/data/modules/$(basename "$REL")"; do
    if [[ -f "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  if [[ -d "$SDK/samples" ]]; then
    candidate="$(find "$SDK/samples" -type f -path "*/$REL" 2>/dev/null | sort | head -1 || true)"
    if [[ -n "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  fi
  return 1
}

copy_from_pkg() {
  [[ -d "$SDK/samples" ]] || return 1
  command -v mktemp >/dev/null 2>&1 || return 1
  local tools="$SDK/bin/linux"
  [[ -x "$tools/PkgTool.Core" ]] || return 1
  local pkg tmp
  while IFS= read -r pkg; do
    [[ -n "$pkg" ]] || continue
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/ps4-sdk-file.XXXXXX")"
    if DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1 \
       "$tools/PkgTool.Core" pkg_extract "$pkg" "$tmp" >/dev/null 2>&1 &&
       [[ -f "$tmp/uroot/$REL" ]]; then
      mkdir -p "$(dirname "$DEST")"
      cp "$tmp/uroot/$REL" "$DEST"
      rm -rf "$tmp"
      return 0
    fi
    rm -rf "$tmp"
  done < <(find "$SDK/samples" -type f -name '*.pkg' 2>/dev/null | sort)
  return 1
}

mkdir -p "$(dirname "$DEST")"
if source_path="$(find_in_tree)"; then
  cp "$source_path" "$DEST"
  exit 0
fi
if copy_from_pkg; then
  exit 0
fi

if [[ "$OPTIONAL" == "--optional" ]]; then
  echo "copy-ps4-sdk-file: $REL not in SDK (optional; PkgTool generates it)" >&2
  exit 0
fi
echo "ERROR: OpenOrbis SDK file not found: $REL (searched $SDK)" >&2
exit 1
