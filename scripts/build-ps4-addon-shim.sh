#!/usr/bin/env bash
#
# build-ps4-addon-shim.sh — build the allocator/ABI shim for PS4 add-ons.
#
# Outputs (under build/ps4-addon-shim by default):
#   libps4addonshim.a      strong malloc/free/... + 64-bit ABI probes
#   ps4-addon-crt.o        module_start/.init_array (C; see ps4-addon-crt.c)
#   ps4-addon-newdelete.o  operator new/delete glue (thin C++ TU)
#   crtprx.o               GoldHEN PRX entry
#   libc-hostalloc.a       toolchain libc without its allocator/ioctl objects
#   ps4-addon-link.x       linker script with init/fini array bounds
#
# The add-on is then linked with libps4addonshim.a and libc-hostalloc.a
# instead of -lc; see scripts/link-ps4-addon.sh.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLCHAIN="${PS4SDK:-${OO_PS4_TOOLCHAIN:-$HOME/ps4sdk/OpenOrbis/PS4Toolchain}}"
OUT="${OUT:-$REPO_ROOT/build/ps4-addon-shim}"
CXX="${CXX:-clang++}"
CC="${CC:-clang}"
TARGET="${PS4_TARGET:-x86_64-pc-freebsd12-elf}"
CXX_FLAGS=(--target="$TARGET" -fPIC -O2 -funwind-tables
           -isystem "$TOOLCHAIN/include" -isystem "$TOOLCHAIN/include/c++/v1")
C_FLAGS=(--target="$TARGET" -fPIC -O2 -isystem "$TOOLCHAIN/include")

log() { printf '\033[1;36m[shim]\033[0m %s\n' "$*"; }
die() {
  printf '\033[1;31m[shim] FAIL:\033[0m %s\n' "$*" >&2
  exit 1
}

[[ -d "$TOOLCHAIN/include" && -d "$TOOLCHAIN/lib" ]] ||
  die "PS4 toolchain not found: $TOOLCHAIN"
command -v "$CXX" >/dev/null || die "$CXX not found"
command -v llvm-ar >/dev/null || die "llvm-ar not found"

mkdir -p "$OUT"

log "compilando shim (C)"
"$CC" "${C_FLAGS[@]}" -I "$REPO_ROOT/tools/ps4-addon-shim" \
  -c "$REPO_ROOT/tools/ps4-addon-shim/ps4_shim_alloc.c" -o "$OUT/ps4_shim_alloc.o"
"$CC" --target="$TARGET" -c "$REPO_ROOT/tools/ps4-addon-shim/ps4_shim_bits.S" \
  -o "$OUT/ps4_shim_bits.o"
llvm-ar rcs "$OUT/libps4addonshim.a" "$OUT/ps4_shim_alloc.o" "$OUT/ps4_shim_bits.o"

log "compilando CRT del add-on (C)"
"$CC" "${C_FLAGS[@]}" -I "$REPO_ROOT/port/overlay/xbmc/platform/ps4" \
  -c "$REPO_ROOT/scripts/ps4-addon-crt.c" -o "$OUT/ps4-addon-crt.o"
"$CXX" "${CXX_FLAGS[@]}" -c "$REPO_ROOT/scripts/ps4-addon-newdelete.cpp" \
  -o "$OUT/ps4-addon-newdelete.o"
"$CC" "${C_FLAGS[@]}" -c "$REPO_ROOT/tools/ps4-addon-shim/crtprx.c" \
  -o "$OUT/crtprx.o"

log "generando linker script"
python3 "$REPO_ROOT/scripts/ps4-addon-link.py" --sdk "$TOOLCHAIN" \
  --out "$OUT/ps4-addon-link.x" >/dev/null

log "creando libc-hostalloc.a (sin allocator ni ioctl de la libc)"
cp "$TOOLCHAIN/lib/libc.a" "$OUT/libc-hostalloc.a"
# ioctl.lo defines the varargs ioctl as a shim over _ioctl.  The CRT also
# defines _ioctl and forwards it to ioctl, so keeping both recurses forever
# (_ioctl -> ioctl -> _ioctl) until the stack dies: the first write-mode
# fopen (musl __fdopen -> ioctl(TIOCGWINSZ)) kills the add-on.  Dropping it
# leaves ioctl to libkernel, the system implementation.
llvm-ar d "$OUT/libc-hostalloc.a" \
  malloc.lo aligned_alloc.lo lite_malloc.lo malloc_usable_size.lo \
  memalign.lo posix_memalign.lo ioctl.lo >/dev/null
if llvm-nm "$OUT/libc-hostalloc.a" 2>/dev/null | grep -Eq ' T (malloc|free|calloc|realloc|posix_memalign)$'; then
  die "libc-hostalloc.a todavía define allocator"
fi
if llvm-nm "$OUT/libc-hostalloc.a" 2>/dev/null | grep -Eq ' T ioctl$'; then
  die "libc-hostalloc.a todavía define ioctl (recursión con _ioctl del CRT)"
fi

log "listo: $OUT"
ls -l "$OUT/libps4addonshim.a" "$OUT/libc-hostalloc.a" \
  "$OUT/ps4-addon-crt.o" "$OUT/ps4-addon-newdelete.o" "$OUT/crtprx.o" \
  "$OUT/ps4-addon-link.x"
