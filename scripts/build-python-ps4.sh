#!/usr/bin/env bash
#
# build-python-ps4.sh — Cross-build CPython 3.14 for the PS4 (Orbis).
#
# Kodi embeds CPython for Python addons.  This script builds a static
# libpython3.14.a, its headers and its standard library under
# $DEPS_PS4 (default /tmp/kodi-deps-ps4).  It is idempotent: if the library
# is already installed it does nothing unless --force is passed.
#
# Usage: ./scripts/build-python-ps4.sh [--force]
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PS4SDK="${PS4SDK:-${OO_PS4_TOOLCHAIN:-/opt/ps4/sdk}}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEPS_PS4="${DEPS_PS4:-/tmp/kodi-deps-ps4}"
VERSION="${PYTHON_VERSION:-3.14.6}"
SRC="${PYTHON_PS4_SRC:-/tmp/python-ps4/Python-${VERSION}}"
BUILD="${PYTHON_PS4_BUILD:-/tmp/python-ps4/build-${VERSION}}"
TOOLS="$REPO_ROOT/tools/python-ps4"
HOST_PYTHON="${HOST_PYTHON:-$(command -v python3.14 || command -v python3)}"

FORCE=0
[[ "${1:-}" == "--force" ]] && FORCE=1

log() { printf '\033[1;36m[python]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[fail]\033[0m %s\n' "$*" >&2; exit 1; }

[[ -d "$PS4SDK/include" ]] || die "PS4 SDK not found at $PS4SDK (set PS4SDK=...)"
[[ -n "$HOST_PYTHON" && -x "$HOST_PYTHON" ]] || die "host python3 not found"

if [[ $FORCE -eq 0 && -f "$DEPS_PS4/lib/libpython3.14.a" &&
      -f "$DEPS_PS4/include/python3.14/Python.h" &&
      -d "$DEPS_PS4/lib/python3.14" ]]; then
  log "libpython3.14 already installed in $DEPS_PS4"
  exit 0
fi

log "CPython $VERSION -> $DEPS_PS4"
rm -rf "$SRC" "$BUILD"
mkdir -p "$(dirname "$SRC")" "$BUILD"

archive="/tmp/python-ps4/Python-${VERSION}.tar.xz"
mkdir -p "$(dirname "$archive")"
if [[ ! -f "$archive" ]]; then
  curl -L --fail -o "$archive" \
    "https://www.python.org/ftp/python/${VERSION}/Python-${VERSION}.tar.xz" \
    || die "cannot download CPython $VERSION"
fi
tar xf "$archive" -C "$(dirname "$SRC")"

log "aplicando parches Orbis"
patch -d "$SRC" -p1 --forward < "$TOOLS/cpython-${VERSION}-orbis.patch" \
  || die "CPython patch failed"
# Orbis rejects O_CLOEXEC on open() with EINVAL; _io.FileIO must not use it.
patch -d "$SRC" -p1 --forward < "$TOOLS/cpython-${VERSION}-orbis-open-cloexec.patch" \
  || die "CPython O_CLOEXEC patch failed"
# Orbis has no POSIX advisory locks; use the port's ps4-trace VFS for
# sqlite3.connect() and for add-on SQLite databases.
patch -d "$SRC" -p1 --forward < "$TOOLS/cpython-${VERSION}-orbis-sqlite-vfs.patch" \
  || die "CPython Orbis sqlite VFS patch failed"
# La instrumentación de getpath escribe la excepción real en
# /data/kodi-ps4/python-getpath.log; sin ella solo se ve el genérico
# "error evaluating path".
patch -d "$SRC" -p1 --forward < "$TOOLS/cpython-${VERSION}-getpath-debug.patch" \
  || die "CPython getpath debug patch failed"
patch -d "$SRC" -p1 --forward < "$TOOLS/cpython-${VERSION}-encodings-debug.patch" \
  || die "CPython encodings debug patch failed"
# Orbis rechaza SOCK_CLOEXEC/SOCK_NONBLOCK en socket()/accept4()/socketpair()
# con EPROTONOSUPPORT (43), igual que libcurl; no pasar esos flags.
patch -d "$SRC" -p1 --forward < "$TOOLS/cpython-${VERSION}-orbis-socket.patch" \
  || die "CPython Orbis socket patch failed"
# Orbis no implementa uname(): os.uname() devuelve ENOSYS y los servicios
# Python que lo consultan fallan.  Tratarlo como "no disponible".
patch -d "$SRC" -p1 --forward < "$TOOLS/cpython-${VERSION}-platform-orbis.patch" \
  || die "CPython Orbis platform patch failed"

CLANG_RES="$(clang -print-resource-dir)"
# libc.a has 4-byte wchar_t wide functions for Kodi's C++ (see
# scripts/patch-libc-wchar.sh).  CPython is 2-byte here, so route its wide
# calls to the private implementations in tools/python-ps4/ps4_wchar.c.
WCHAR_RENAMES="-Dwcslen=_Py_ps4_wcslen -Dwmemcpy=_Py_ps4_wmemcpy \
-Dwmemmove=_Py_ps4_wmemmove -Dwmemset=_Py_ps4_wmemset \
-Dwmemcmp=_Py_ps4_wmemcmp -Dwmemchr=_Py_ps4_wmemchr \
-Dwcscpy=_Py_ps4_wcscpy -Dwcsncpy=_Py_ps4_wcsncpy \
-Dwcscmp=_Py_ps4_wcscmp -Dwcsncmp=_Py_ps4_wcsncmp \
-Dwcschr=_Py_ps4_wcschr -Dwcsrchr=_Py_ps4_wcsrchr \
-Dwcstok=_Py_ps4_wcstok -Dwcstol=_Py_ps4_wcstol \
-Dwcscoll=_Py_ps4_wcscoll -Dwcsxfrm=_Py_ps4_wcsxfrm \
-Dwcsftime=_Py_ps4_wcsftime \
-Dmbrtowc=_Py_ps4_mbrtowc -Dmbsrtowcs=_Py_ps4_mbsrtowcs \
-Dwcrtomb=_Py_ps4_wcrtomb -Dwcsrtombs=_Py_ps4_wcsrtombs \
-Dmbstowcs=_Py_ps4_mbstowcs -Dwcstombs=_Py_ps4_wcstombs \
-Dmbrlen=_Py_ps4_mbrlen -Dmbsinit=_Py_ps4_mbsinit"
CFLAGS="--target=x86_64-pc-freebsd12-elf -fPIC -fshort-wchar -fno-builtin-wcslen -funwind-tables \
-nostdinc -isysroot $PS4SDK -isystem $PS4SDK/include \
-isystem $PS4SDK/include/c++/v1 -isystem /tmp/ps4sdk-include-copy \
-isystem $CLANG_RES/include -I$DEPS_PS4/include -D__ORBIS__ -D_BSD_SOURCE \
-D_XOPEN_SOURCE=700 -D_POSIX_C_SOURCE=200809L $WCHAR_RENAMES"
LDFLAGS="-nostdlib -fuse-ld=lld -pie -Wl,-m,elf_x86_64 \
-Wl,--script,$PS4SDK/link.x -Wl,--eh-frame-hdr -L$PS4SDK/lib \
-L$DEPS_PS4/lib -lc -lkernel -lc++"
# The SDK release asset's mode_t is 32-bit; the kernel writes 16 bits.
# CPython is C-only, so narrowing it here does not affect libc++.
STAT_FIX="-include $TOOLS/ps4_stat_fix.h"

# _ctypes needs libffi: cross-build it into $DEPS_PS4 first (its pkgconfig
# file also lets CPython's configure detect it).  Without it CPython
# silently skips _ctypes and add-ons importing ctypes fail.
FFI_VERSION="${LIBFFI_VERSION:-3.4.6}"
if [[ ! -f "$DEPS_PS4/lib/libffi.a" ]]; then
  log "libffi $FFI_VERSION -> $DEPS_PS4"
  ffi_archive="/tmp/libffi-${FFI_VERSION}.tar.gz"
  mkdir -p "$(dirname "$ffi_archive")"
  if [[ ! -f "$ffi_archive" ]]; then
    curl -L --fail -o "$ffi_archive" \
      "https://github.com/libffi/libffi/releases/download/v${FFI_VERSION}/libffi-${FFI_VERSION}.tar.gz" \
      || die "cannot download libffi $FFI_VERSION"
  fi
  ffi_src="/tmp/libffi-ps4/libffi-${FFI_VERSION}"
  ffi_build="/tmp/libffi-ps4/build"
  rm -rf /tmp/libffi-ps4
  mkdir -p "$ffi_build"
  tar xf "$ffi_archive" -C /tmp/libffi-ps4
  (
    cd "$ffi_build"
    CC=clang CXX=clang++ AR=llvm-ar RANLIB=llvm-ranlib \
    CFLAGS="$CFLAGS" CXXFLAGS="$CFLAGS" LDFLAGS="$LDFLAGS" \
    ac_cv_func_memfd_create=no \
    "$ffi_src/configure" \
      --host=x86_64-unknown-freebsd12 \
      --build=x86_64-pc-linux-gnu \
      --prefix="$DEPS_PS4" --disable-shared --enable-static \
      > configure.log 2>&1 || { tail -40 configure.log; die "libffi configure failed"; }
    make -j"$(nproc)" > build.log 2>&1 || { tail -40 build.log; die "libffi build failed"; }
    make install > install.log 2>&1 || die "libffi install failed"
  )
fi
[[ -f "$DEPS_PS4/lib/libffi.a" ]] || die "libffi.a missing after build"

# _bz2 needs libbz2: build the static archive cross (only libbz2.a is
# needed; the bz2 CLI binary is not built).
BZ2_VERSION="${BZIP2_VERSION:-1.0.8}"
if [[ ! -f "$DEPS_PS4/lib/libbz2.a" ]]; then
  log "bzip2 $BZ2_VERSION -> $DEPS_PS4"
  bz2_archive="/tmp/bzip2-${BZ2_VERSION}.tar.gz"
  mkdir -p "$(dirname "$bz2_archive")"
  if [[ ! -f "$bz2_archive" ]]; then
    curl -L --fail -o "$bz2_archive" \
      "https://sourceware.org/pub/bzip2/bzip2-${BZ2_VERSION}.tar.gz" \
      || die "cannot download bzip2 $BZ2_VERSION"
  fi
  bz2_src="/tmp/bzip2-ps4/bzip2-${BZ2_VERSION}"
  rm -rf /tmp/bzip2-ps4
  mkdir -p /tmp/bzip2-ps4
  tar xf "$bz2_archive" -C /tmp/bzip2-ps4
  (
    cd "$bz2_src"
    make -j"$(nproc)" libbz2.a \
      CC=clang AR=llvm-ar RANLIB=llvm-ranlib \
      CFLAGS="$CFLAGS" > build.log 2>&1 || { tail -40 build.log; die "libbz2 build failed"; }
  )
  cp "$bz2_src/libbz2.a" "$DEPS_PS4/lib/"
  cp "$bz2_src/bzlib.h" "$DEPS_PS4/include/"
fi
[[ -f "$DEPS_PS4/lib/libbz2.a" ]] || die "libbz2.a missing after build"

(
  cd "$BUILD"
  # CPython's malloc_closure.c exports ffi_closure_alloc itself; with
  # HAVE_FFI_CLOSURE_ALLOC its body tail-calls itself (infinite loop:
  # any add-on importing ctypes at startup spins at 100% CPU).
  # Force CPython's own closure allocator instead.
  CONFIG_SITE="$TOOLS/config.site" \
  ac_cv_func_ffi_closure_alloc=no \
  CC=clang CXX=clang++ AR=llvm-ar RANLIB=llvm-ranlib \
  CFLAGS="$CFLAGS" CXXFLAGS="$CFLAGS" LDFLAGS="$LDFLAGS" \
  PKG_CONFIG_PATH="$DEPS_PS4/lib/pkgconfig" \
  "$SRC/configure" \
    --host=x86_64-unknown-freebsd12 \
    --build=x86_64-pc-linux-gnu \
    --with-build-python="$HOST_PYTHON" \
    --disable-shared --without-ensurepip --disable-test-modules \
    --with-openssl="$DEPS_PS4" --without-readline --disable-ipv6 \
    > configure.log 2>&1 || { tail -40 configure.log; die "CPython configure failed"; }

  cp "$TOOLS/Setup.local" Modules/Setup.local

  log "compilando libpython3.14.a"
  make -j"$(nproc)" libpython3.14.a CFLAGS="$CFLAGS $STAT_FIX" > build.log 2>&1 \
    || { tail -60 build.log; die "CPython build failed"; }

  # libmpdec and HACL are static helper archives in a normal shared build.
  # Merge them into libpython for the static PS4 link, renaming the libmpdec
  # objects so they cannot collide with Python's own context.o.
  tmp_mpd="$(mktemp -d)"
  for f in Modules/_decimal/libmpdec/*.o; do
    cp "$f" "$tmp_mpd/mpd_$(basename "$f")"
  done
  tmp_expat="$(mktemp -d)"
  for f in Modules/expat/*.o; do
    cp "$f" "$tmp_expat/expat_$(basename "$f")"
  done
  # Private 2-byte wchar_t helpers (see the top of the file).
  tmp_wchar="$(mktemp -d)"
  # -fno-builtin keeps the 2-byte loops from being rewritten into 4-byte
  # libc wcs*/wmem* calls by the loop-idiom pass.
  clang $CFLAGS -fno-builtin -c "$TOOLS/ps4_wchar.c" -o "$tmp_wchar/ps4_wchar.o" \
    || die "CPython wchar_t helpers failed to compile"
  # libffi objects merged the same way (static link has no -lffi consumer
  # side; _ctypes in Setup.local references ffi_call & friends).
  tmp_ffi="$(mktemp -d)"
  (cd "$tmp_ffi" && llvm-ar x "$DEPS_PS4/lib/libffi.a")
  for f in "$tmp_ffi"/*.o; do
    mv "$f" "$tmp_ffi/ffi_$(basename "$f")"
  done
  tmp_bz2="$(mktemp -d)"
  (cd "$tmp_bz2" && llvm-ar x "$DEPS_PS4/lib/libbz2.a")
  for f in "$tmp_bz2"/*.o; do
    mv "$f" "$tmp_bz2/bz2_$(basename "$f")"
  done
  llvm-ar rcs libpython3.14.a "$tmp_mpd"/*.o "$tmp_expat"/*.o \
    "$tmp_wchar/ps4_wchar.o" "$tmp_ffi"/*.o "$tmp_bz2"/*.o Modules/_hacl/*.o
  # Gate: _bz2/_ctypes/libffi must survive the merge. CPython's configure
  # silently drops them when a dependency is missing, and add-ons then
  # fail at import time on the console instead of at build time here.
  llvm-nm libpython3.14.a > nm-after-merge.txt
  for sym in PyInit__bz2 PyInit__ctypes ffi_call BZ2_bzCompress \
      PyInit__zoneinfo PyInit__statistics PyInit__multibytecodec \
      PyInit__codecs_cn PyInit__codecs_hk PyInit__codecs_iso2022 \
      PyInit__codecs_jp PyInit__codecs_kr PyInit__codecs_tw; do
    grep -Eq " T ${sym}$" nm-after-merge.txt \
      || die "libpython3.14.a missing ${sym} after merge"
  done
  rm -f nm-after-merge.txt
  rm -rf "$tmp_mpd" "$tmp_expat" "$tmp_wchar" "$tmp_ffi" "$tmp_bz2"

  log "instalando headers, librería y stdlib"
  mkdir -p "$DEPS_PS4/include/python3.14" "$DEPS_PS4/lib/python3.14"
  cp -a "$SRC"/Include/. "$DEPS_PS4/include/python3.14/"
  cp pyconfig.h "$DEPS_PS4/include/python3.14/"
  cp libpython3.14.a "$DEPS_PS4/lib/"
  cp -a "$SRC"/Lib/. "$DEPS_PS4/lib/python3.14/"
  if [[ -f "$ROOT_DIR/port/python/sitecustomize.py" ]]; then
    cp "$ROOT_DIR/port/python/sitecustomize.py" "$DEPS_PS4/lib/python3.14/"
  fi
  find "$DEPS_PS4/lib/python3.14" -type d -name '__pycache__' \
    -prune -exec rm -rf {} + 2>/dev/null || true
)

log "instalado: $DEPS_PS4/lib/libpython3.14.a"
log "stdlib:    $DEPS_PS4/lib/python3.14"
