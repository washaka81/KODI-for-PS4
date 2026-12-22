#!/usr/bin/env bash
#
# release-audit.sh — fail when a release ELF/eboot still carries diagnostic
# probes, trace paths or developer build paths.
#
# Usage:
#   ./scripts/release-audit.sh [--report] [--elf PATH] [--eboot PATH]
#
# Default paths are build/kodi-core.elf and build/kodi-core-eboot.bin.  The
# release series must build with PS4_DIAG=OFF before this gate can pass; the
# --report mode prints the findings without failing.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ELF="$REPO_ROOT/build/kodi-core.elf"
EBOOT="$REPO_ROOT/build/kodi-core-eboot.bin"
STRICT=1

while (($#)); do
  case "$1" in
    --report) STRICT=0 ;;
    --elf) ELF="${2:?--elf needs a path}"; shift ;;
    --eboot) EBOOT="${2:?--eboot needs a path}"; shift ;;
    -h|--help)
      sed -n '2,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

[[ -f "$ELF" ]] || { echo "release-audit: missing $ELF" >&2; exit 2; }
[[ -f "$EBOOT" ]] || { echo "release-audit: missing $EBOOT" >&2; exit 2; }

# Strings that must not reach a release: diagnostic probes, trace files and
# developer build roots.  PS4AllocTrace is deliberately not listed: the
# allocator's operator new/delete overrides are runtime code, not a probe.
BANNED_STRINGS=(
  'PS4MemCanary'
  'PS4RamProbe'
  'PS4VideoTrace'
  'PS4_MEM_CANARY'
  'PS4_RAM_PROBE'
  'PS4_THREAD_CANARY'
  'PS4_SAFETY'
  '/data/kodi-ps4/mem-canary'
  '/data/kodi-ps4/video-trace'
  '/data/kodi-ps4/ram-probe'
  '/data/kodi-ps4/diag.log'
  '/data/kodi-ps4/boot-trace.log'
  '/data/kodi-ps4/thread.log'
  '/data/kodi-ps4/perf.log'
  '/data/kodi-ps4/mem.log'
  '/home/'
  '/Users/'
  '/tmp/opencode'
)

BANNED_SYMBOLS=(
  'PS4MemCanary'
  'PS4RamProbe'
  'PS4VideoTrace'
  'PS4Perf'
)

fail=0
TMP="$(mktemp -d "${TMPDIR:-/tmp}/release-audit.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# Extract the string table once per artifact; running strings for every
# pattern made the gate read the whole ELF dozens of times.
strings "$ELF" 2>/dev/null >"$TMP/elf.strings" || true
strings "$EBOOT" 2>/dev/null >"$TMP/eboot.strings" || true

for artifact in elf eboot; do
  if [[ "$artifact" == "elf" ]]; then
    artifact_path="$ELF"
  else
    artifact_path="$EBOOT"
  fi
  strings_file="$TMP/$artifact.strings"
  for pattern in "${BANNED_STRINGS[@]}"; do
    # Kodi's own special://home/ paths contain the substring /home/; only
    # an absolute host root (start of string or after a non-slash) is a
    # leaked build path.
    if [[ "$pattern" == "/home/" || "$pattern" == "/Users/" ]]; then
      found=$(grep -E "(^|[^/])${pattern}" "$strings_file" >/dev/null && echo 1 || echo 0)
    else
      found=$(grep -F -- "$pattern" "$strings_file" >/dev/null && echo 1 || echo 0)
    fi
    if [[ "$found" == "1" ]]; then
      printf 'release-audit: %s contains %s\n' "$(basename "$artifact_path")" "$pattern" >&2
      fail=1
    fi
  done
done

if command -v nm >/dev/null 2>&1; then
  nm -C "$ELF" 2>/dev/null >"$TMP/elf.symbols" || true
  for pattern in "${BANNED_SYMBOLS[@]}"; do
    if grep -F -- "$pattern" "$TMP/elf.symbols" >/dev/null; then
      printf 'release-audit: %s exports %s\n' "$(basename "$ELF")" "$pattern" >&2
      fail=1
    fi
  done
fi

if ((fail)); then
  echo "release-audit: FAIL (diagnostic or build-path evidence found)" >&2
  if ((STRICT)); then
    exit 1
  fi
  echo "release-audit: report mode, not failing"
  exit 0
fi

echo "release-audit: PASS (no diagnostic probes or build paths)"
