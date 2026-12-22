#!/usr/bin/env bash
#
# patch-toolchain.sh — apply the OpenOrbis runtime patches before building.
#
# The prebuilt OpenOrbis static libraries have two Orbis-specific bugs that
# are not fixed upstream:
#   * libc++.a std::condition_variable treats the FreeBSD ETIMEDOUT (60) as a
#     Linux (110) timeout and throws on every timed wait;
#   * libc++abi.a __cxa_guard_acquire() identifies threads with PlatformThreadID
#     (Linux gettid), so racing function-local statics abort;
#   * libc.a wide-character functions use the C 2-byte wchar_t instead of
#     Kodi's C++ 4-byte wchar_t.
# Each patch is idempotent and keeps a .orig/.bak-wchar backup next to the
# archive.  Build, configure and dependency setup call this script so a fresh
# toolchain works without manual steps.
#
# Usage: ./scripts/patch-toolchain.sh [--toolchain DIR]
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLCHAIN="${PS4SDK:-${OO_PS4_TOOLCHAIN:-$HOME/ps4sdk/OpenOrbis/PS4Toolchain}}"

while (($#)); do
  case "$1" in
    --toolchain) TOOLCHAIN="${2:?--toolchain needs a directory}"; shift 2 ;;
    -h|--help)
      sed -n '2,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) echo "patch-toolchain: unknown option: $1" >&2; exit 2 ;;
  esac
done

[[ -d "$TOOLCHAIN/lib" ]] || {
  echo "ERROR: toolchain not found at $TOOLCHAIN" >&2
  exit 1
}

python3 "$REPO_ROOT/scripts/patch-libcxx-etimedout.py" --toolchain "$TOOLCHAIN"
python3 "$REPO_ROOT/scripts/patch-libcxx-guard.py" --toolchain "$TOOLCHAIN"
OO_PS4_TOOLCHAIN="$TOOLCHAIN" "$REPO_ROOT/scripts/patch-libc-wchar.sh"
