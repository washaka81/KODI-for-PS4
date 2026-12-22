#!/usr/bin/env bash
#
# test-crash-summary.sh — host test for scripts/crash-summary.py.
#
# Uses the real kodi-core.elf when available and a synthetic crash block
# to verify that runtime addresses are normalized with the PS4 image base
# (0x400000) exactly once.  The old code passed rip/uc-scan/uc-stack as
# raw runtime addresses and resolved unrelated inline symbols.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ELF="${ELF:-$REPO_ROOT/build/kodi-core.elf}"
SUMMARY="$REPO_ROOT/scripts/crash-summary.py"

if [[ ! -f "$ELF" ]]; then
  echo "SKIP: $ELF not found (build kodi-core.elf first)"
  exit 0
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/crash-summary-test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# The symbol layout changes between builds; derive the fixture addresses
# from the ELF under test instead of hardcoding one build's offsets.
nm -n -C --defined-only "$ELF" >"$TMP/symbols.nm" 2>/dev/null || true
FREE_OFF="$(awk '$2 ~ /^[TtWw]$/ && $3 == "free" {print $1; exit}' "$TMP/symbols.nm")"
CHRONO_OFF="$(awk '$2 ~ /^[TtWw]$/ && tolower($0) ~ /chrono/ {print $1; exit}' "$TMP/symbols.nm")"
if [[ -z "$FREE_OFF" || -z "$CHRONO_OFF" ]]; then
  echo "SKIP: free/chrono symbols not found in $ELF"
  exit 0
fi
FREE_RT="$(printf '0x%x' $((0x400000 + 0x${FREE_OFF})))"
CHRONO_RT="$(printf '0x%x' $((0x400000 + 0x${CHRONO_OFF})))"

cat >"$TMP/crash.log" <<EOF
=== crash-SIGSEGV signal=11 addr=0 thread=123 ===
  bt[00]=0x5766e2
=== crash-regs signal=11(SIGSEGV) code=0 addr=0x0 rip=${FREE_RT} rsp=0x7eeff4998 rbp=0x0 rax=0x6 cr2=0x4 rsp_mod8=0 rbp_mod8=0 stack=unknown 0x0..0x0 signal=0 addr=0 thread=123 ===
  mc[31]=0x0000000000579493
  uc-image base=0x400000 end=0x8000000 rip=${FREE_RT} rip_off=0x0 stack=0x0..0x0 rsp=0x7eeff4998 rsp_mod8=0
  uc-scan[00] @0x7eeffa488 = ${CHRONO_RT}
EOF

cat >"$TMP/kodi.log" <<'EOF'
2026-12-03 12:00:00.000 T:1 info <general>: Starting Kodi (22.0-RC2 (21.90.902) Git:test). Platform: FreeBSD x86 64-bit
EOF

JSON="$("$SUMMARY" "$TMP" --elf "$ELF" --json)"

python3 - "$JSON" "$FREE_RT" "$CHRONO_RT" <<'PY'
import json
import sys

out = json.loads(sys.argv[1])
free_rt = sys.argv[2]
chrono_rt = sys.argv[3]
regs = out.get("last_regs") or {}
assert regs.get("rip") == free_rt, regs
resolved = out.get("resolved", {})

free = resolved.get(free_rt, "")
assert free == "free", f"{free_rt} -> {free!r}, expected 'free'"
assert "pair" not in free and "CGUIDialog" not in free, free

scan = resolved.get(chrono_rt, "")
assert "chrono" in scan, f"{chrono_rt} -> {scan!r}, expected chrono symbol"

print("PASS: crash-summary base normalization")
PY
