#!/usr/bin/env bash
#
# console-thread-state.sh — ask a running Kodi PS4 for a kernel thread dump.
#
# The memory-canary thread watches /data/kodi-ps4/thread-dump.  This script
# creates that marker over FTP, waits for the runtime to replace it with
# thread-state.log, downloads it and prints a summary.  It works even when the
# Python/TTY worker is blocked, because the dump runs on the canary thread.
#
# Usage: ./scripts/console-thread-state.sh [destination.log]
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
OUT="${1:-${REPO_ROOT}/build/thread-state-${STAMP}.log}"

log() { printf '\033[1;36m[thread-state]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[thread-state]\033[0m %s\n' "$*" >&2; exit 1; }

mkdir -p "$(dirname "$OUT")"
MARKER="$(mktemp "${TMPDIR:-/tmp}/thread-dump.XXXXXX")"
trap 'rm -f "$MARKER"' EXIT
: >"$MARKER"

# Drop an old dump first: the watcher writes the new one, and a stale file
# would make the wait succeed with yesterday's data.
curl -s --max-time 30 -Q "DELE /data/kodi-ps4/thread-state.log" "${FTP}/" >/dev/null 2>&1 || true

log "marker -> ${CONSOLE}:${CONSOLE_PORT}/data/kodi-ps4/thread-dump"
if ! curl -s --max-time 30 -T "$MARKER" "${FTP}/data/kodi-ps4/thread-dump"; then
  die "no se pudo crear el marcador (FTP)"
fi

for _ in $(seq 1 10); do
  sleep 1
  if curl -s --max-time 30 -o "$OUT" "${FTP}/data/kodi-ps4/thread-state.log" && [[ -s "$OUT" ]]; then
    if head -1 "$OUT" | grep -q '^# thread-state reason=manual'; then
      log "dump: $OUT"
      head -12 "$OUT"
      exit 0
    fi
  fi
done

die "thread-state.log no apareció; ¿está instalada una build con PS4KState?"
