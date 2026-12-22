#!/usr/bin/env bash
#
# console-sleep-test.sh — ask a running Kodi PS4 to time nanosleep/usleep/
# select/clock_nanosleep/busy from the native watcher thread (no Python GIL).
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
OUT="${1:-${REPO_ROOT}/build/sleep-test-$(date +%Y%m%d-%H%M%S).log}"

log() { printf '\033[1;36m[sleep-test]\033[0m %s\n' "$*"; }

mkdir -p "$(dirname "$OUT")"
MARKER="$(mktemp "${TMPDIR:-/tmp}/sleep-test.XXXXXX")"
trap 'rm -f "$MARKER"' EXIT
: >"$MARKER"

log "marker -> ${CONSOLE}:${CONSOLE_PORT}/data/kodi-ps4/sleep-test"
if ! curl -s --max-time 30 -T "$MARKER" "${FTP}/data/kodi-ps4/sleep-test"; then
  printf '\033[1;31m[sleep-test]\033[0m no se pudo crear el marcador\n' >&2
  exit 1
fi

for _ in $(seq 1 30); do
  sleep 1
  if curl -s --max-time 30 -o "$OUT" "${FTP}/data/kodi-ps4/sleep-test.log" && [[ -s "$OUT" ]]; then
    if grep -q '^nanosleep ' "$OUT"; then
      log "resultado: $OUT"
      cat "$OUT"
      exit 0
    fi
  fi
done

printf '\033[1;31m[sleep-test]\033[0m no apareció sleep-test.log\n' >&2
exit 1
