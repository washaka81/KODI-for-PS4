#!/usr/bin/env bash
#
# console-perf.sh — ask a running Kodi PS4 to dump PS4Perf and print the
# latest block.
#
# The kernel-state watcher checks /data/kodi-ps4/perf-dump every second.  This
# script creates the marker over FTP, waits for perf.log to be appended, and
# downloads it.  The watcher runs outside the TTY/Python worker, so the dump
# works while an add-on or the player is busy.
#
# Usage: ./scripts/console-perf.sh [destination.log]
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${REPO_ROOT}/build/console.env"
if [[ -z "${CONSOLE:-}" && -f "$ENV_FILE" ]]; then
  # shellcheck disable=SC1090
  CONSOLE="$(. "$ENV_FILE" && printf '%s' "${CONSOLE:-}")"
fi
CONSOLE="${CONSOLE:-192.0.2.11}"
CONSOLE_PORT="${CONSOLE_PORT:-2121}"
FTP="ftp://${CONSOLE}:${CONSOLE_PORT}"
STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="${1:-${REPO_ROOT}/build/perf-${STAMP}.log}"

log() { printf '\033[1;36m[perf]\033[0m %s\n' "$*"; }

mkdir -p "$(dirname "$OUT")"
MARKER="$(mktemp "${TMPDIR:-/tmp}/perf-dump.XXXXXX")"
trap 'rm -f "$MARKER"' EXIT
: >"$MARKER"

log "marker -> ${CONSOLE}:${CONSOLE_PORT}/data/kodi-ps4/perf-dump"
if ! curl -s --max-time 30 -T "$MARKER" "${FTP}/data/kodi-ps4/perf-dump"; then
  printf '\033[1;31m[perf]\033[0m no se pudo crear el marcador\n' >&2
  exit 1
fi

for _ in $(seq 1 6); do
  sleep 1
  if curl -s --max-time 30 -o "$OUT.tmp" "${FTP}/data/kodi-ps4/perf.log" && [[ -s "$OUT.tmp" ]]; then
    awk '/^PS4PERF tsc_mhz=/{block=""} {block=block $0 "\n"} END{printf "%s", block}' \
      "$OUT.tmp" >"$OUT"
    rm -f "$OUT.tmp"
    if grep -q '^PS4PERF slot=.*samples=[1-9]' "$OUT"; then
      log "dump: $OUT"
      cat "$OUT"
      exit 0
    fi
  fi
done

rm -f "$OUT.tmp"
printf '\033[1;31m[perf]\033[0m no aparecieron muestras; ¿build con PS4Perf?\n' >&2
exit 1
