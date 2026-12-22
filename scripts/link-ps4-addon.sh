#!/usr/bin/env bash
#
# link-ps4-addon.sh — link a static Kodi add-on archive as a PS4 SELF.
#
# The archive must have been compiled with the PS4 toolchain.  The link uses
# the common CRT, libps4addonshim.a (one heap with the host) and
# libc-hostalloc.a (the toolchain libc without its allocator/ioctl objects).
#
# Usage:
#   ./scripts/link-ps4-addon.sh --archive example-addon.a --out build/.../example-addon
#   ./scripts/link-ps4-addon.sh --archive foo.a --out /tmp/foo --libs "-lpugixml -llzma -lz"
#   ./scripts/link-ps4-addon.sh --libretro --archive libretro-core.a --out build/core
#
# --libretro keeps and exports the standard libretro API entry points
# (retro_init, retro_run, ...) instead of the Kodi add-on (ADDON_*) ones, so
# any libretro core loads through a libretro frontend add-on.  The archive
# must have been compiled with the PS4 toolchain; core-specific libraries go
# in --libs.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLCHAIN="${PS4SDK:-${OO_PS4_TOOLCHAIN:-$HOME/ps4sdk/OpenOrbis/PS4Toolchain}}"
DEPS="${DEPS_PS4:-$HOME/kodi-deps-ps4}"
SHIM_DIR="${SHIM_DIR:-$REPO_ROOT/build/ps4-addon-shim}"
ARCHIVE=""
OUT=""
LIBS="-lpugixml -llzma -lz"
PAID="${PS4_ADDON_PAID:-0x3800000000000035}"
MODE="addon"

# The libretro frontend add-on resolves these through the host loader; -u
# keeps them from being garbage collected so they stay in .dynsym.  Standard
# libretro API, no core-specific names.
LIBRETRO_SYMBOLS=(
  retro_init retro_deinit retro_api_version
  retro_get_system_info retro_get_system_av_info retro_get_region
  retro_set_environment retro_set_video_refresh retro_set_audio_sample
  retro_set_audio_sample_batch retro_set_input_poll retro_set_input_state
  retro_set_controller_port_device
  retro_reset retro_run
  retro_serialize_size retro_serialize retro_unserialize
  retro_cheat_reset retro_cheat_set
  retro_load_game retro_load_game_special retro_unload_game
  retro_get_memory_data retro_get_memory_size
)

log() { printf '\033[1;36m[link]\033[0m %s\n' "$*"; }
die() {
  printf '\033[1;31m[link] FAIL:\033[0m %s\n' "$*" >&2
  exit 1
}

while (($#)); do
  case "$1" in
    --archive) ARCHIVE="${2:?}"; shift 2 ;;
    --out) OUT="${2:?}"; shift 2 ;;
    --libs) LIBS="${2:?}"; shift 2 ;;
    --deps) DEPS="${2:?}"; shift 2 ;;
    --libretro) MODE="libretro"; shift ;;
    -h|--help) sed -n '2,26p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "opción desconocida: $1" ;;
  esac
done

[[ -n "$ARCHIVE" && -f "$ARCHIVE" ]] || die "falta --archive"
[[ -n "$OUT" ]] || die "falta --out"
[[ -d "$TOOLCHAIN/lib" ]] || die "toolchain no encontrado: $TOOLCHAIN"
[[ -d "$SHIM_DIR" ]] || die "shim no construido: ejecuta scripts/build-ps4-addon-shim.sh"
[[ -f "$SHIM_DIR/libps4addonshim.a" && -f "$SHIM_DIR/libc-hostalloc.a" ]] ||
  die "faltan libps4addonshim.a/libc-hostalloc.a en $SHIM_DIR"

mkdir -p "$(dirname "$OUT")"

log "enlazando $(basename "$ARCHIVE") ($MODE)"
KEEP_SYMBOLS=(-u ADDON_Create -u ADDON_GetTypeVersion -u ADDON_GetTypeMinVersion)
EXPORT_SYMBOLS=()
EXTRA_OBJECTS=()
if [[ "$MODE" == "libretro" ]]; then
  KEEP_SYMBOLS=()
  for symbol in "${LIBRETRO_SYMBOLS[@]}"; do KEEP_SYMBOLS+=(-u "$symbol"); done
  # -u keeps them from the garbage collector; the frontend resolves them from
  # .dynsym through the host loader, so export them explicitly.
  EXPORT_SYMBOLS=(--export-dynamic-symbol='retro_*')
  # Orbis has a 4-byte wchar_t while libretro cores assume 2-byte mostly
  # Windows-style wide chars; the port's shim provides the ps4wchar2_*
  # functions.  Linked before the archive so its symbols are available when
  # a core member is pulled in.
  WCHAR_OBJ="${SHIM_DIR}/ps4-wchar2.o"
  clang --target=x86_64-pc-freebsd12-elf -fPIC -O2 -nostdinc -isysroot "$TOOLCHAIN" \
    -isystem "$TOOLCHAIN/include" -D__ORBIS__ \
    -c "$REPO_ROOT/tools/ps4-wchar2/ps4_wchar2.c" -o "$WCHAR_OBJ"
  EXTRA_OBJECTS=("$WCHAR_OBJ")
fi
ld.lld -m elf_x86_64 -pie --script "$SHIM_DIR/ps4-addon-link.x" -e _init \
  --eh-frame-hdr -L"$TOOLCHAIN/lib" -L"$DEPS/lib" \
  "${KEEP_SYMBOLS[@]}" "${EXPORT_SYMBOLS[@]}" -u __cxa_finalize -u __init_libc \
  --wrap=fstat --wrap=stat --wrap=fopen \
  "$SHIM_DIR/crtprx.o" "$SHIM_DIR/ps4-addon-crt.o" "$SHIM_DIR/ps4-addon-newdelete.o" \
  "${EXTRA_OBJECTS[@]}" "$ARCHIVE" \
  "$SHIM_DIR/libps4addonshim.a" \
  --start-group -lc++ -lunwind "$SHIM_DIR/libc-hostalloc.a" -lkernel \
  $LIBS --end-group \
  -o "${OUT}.elf"

if ! llvm-readelf -h "${OUT}.elf" | grep -q 'ELF64'; then
  die "el ELF no es de 64 bits"
fi
if ! llvm-readelf -h "${OUT}.elf" | grep -q 'Advanced Micro Devices X86-64'; then
  die "el ELF no es x86-64"
fi

if llvm-nm -u "${OUT}.elf" 2>/dev/null |
  grep -Eq ' U (malloc|free|calloc|realloc|posix_memalign)$'; then
  die "el ELF conserva malloc/free sin resolver"
fi

log "creando SELF"
(
  cd "$(dirname "$OUT")"
  OO_PS4_TOOLCHAIN="$TOOLCHAIN" "$TOOLCHAIN/bin/linux/create-fself" \
    -in="$(basename "${OUT}.elf")" -out="$(basename "${OUT}.oelf")" \
    --lib="$(basename "${OUT}.prx")" --paid "$PAID" >/dev/null
)
log "hecho: ${OUT}.prx"
