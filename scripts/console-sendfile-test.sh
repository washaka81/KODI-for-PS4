#!/usr/bin/env bash
#
# console-sendfile-test.sh — validate the PS4 sendfile wrapper on the console.
#
# Creates /data/kodi-ps4/sendfile-trace (and later
# sendfile-force-buffered), runs os.sendfile from the embedded CPython with a
# receiver thread, and checks sbytes, payload and the wrapper trace.
#
# Usage: CONSOLE=<ip> ./scripts/console-sendfile-test.sh
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${REPO_ROOT}/build/console.env"
if [[ -z "${CONSOLE:-}" && -f "$ENV_FILE" ]]; then
  # shellcheck disable=SC1090
  CONSOLE="$(. "$ENV_FILE" && printf '%s' "${CONSOLE:-}")"
fi
CONSOLE="${CONSOLE:-192.0.2.11}"
FTP="ftp://${CONSOLE}:2121"
DATA="/data/kodi-ps4"
LOCAL="$(mktemp -d "${TMPDIR:-/tmp}/sendfile-test.XXXXXX")"
trap 'rm -rf "$LOCAL"' EXIT

log() { printf '\033[1;36m[sendfile]\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31m[sendfile]\033[0m %s\n' "$*" >&2; exit 1; }

put() { curl -sS --max-time 30 -T "$1" "$FTP$2" >/dev/null; }
get() { curl -sS --max-time 30 "$FTP$1" -o "$2"; }
marker() { : >"$LOCAL/marker"; put "$LOCAL/marker" "$DATA/$1"; }
clear_marker() { curl -s --max-time 15 -Q "-DELE $DATA/$1" "$FTP/" >/dev/null 2>&1 || true; }

cat >"$LOCAL/sendfile_test.py" <<'PY'
import os
import socket
import threading

PATH = '/data/kodi-ps4/sendfile-src.bin'
PAYLOAD = b'K' * 65536
with open(PATH, 'wb') as handle:
    handle.write(PAYLOAD)
FD = os.open(PATH, os.O_RDONLY)


def transfer(headers=None, trailers=None):
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.bind(('127.0.0.1', 0))
    server.listen(1)
    client = socket.create_connection(('127.0.0.1', server.getsockname()[1]), timeout=10)
    peer, _ = server.accept()
    expected = b''.join(headers or []) + PAYLOAD + b''.join(trailers or [])
    received = bytearray()

    def reader():
        while len(received) < len(expected):
            chunk = peer.recv(65536)
            if not chunk:
                break
            received.extend(chunk)

    thread = threading.Thread(target=reader)
    thread.start()
    if headers is None:
        sent = os.sendfile(client.fileno(), FD, 0, len(PAYLOAD))
    else:
        sent = os.sendfile(client.fileno(), FD, 0, len(PAYLOAD), headers, trailers)
    thread.join(10)
    client.close()
    peer.close()
    server.close()
    return sent, bytes(received), expected


sent, received, expected = transfer()
print('plain sbytes=%d received=%d match=%s' % (sent, len(received), received == expected))
sent, received, expected = transfer([b'HDR:'], [b'\r\nTRL'])
print('hdtr  sbytes=%d received=%d match=%s' % (sent, len(received), received == expected))
os.close(FD)
PY

put "$LOCAL/sendfile_test.py" "$DATA/sendfile-test.py"
clear_marker sendfile-force-buffered
marker sendfile-trace
clear_marker sendfile.log

run_sendfile() {
  local out="$1" body job
  body="$("$REPO_ROOT/scripts/ps4-tty.sh" --job "py exec(open('$DATA/sendfile-test.py').read())" 60 2>&1)" ||
    fail "no se pudo encolar el test: $(tail -3 <<<"$body")"
  job="$(sed -n 's/.*"id": "\([^"]*\)".*/\1/p' <<<"$body" | head -1)"
  [[ -n "$job" ]] || job="$(sed -n 's/^job=\([^ ]*\).*/\1/p' <<<"$body" | head -1)"
  [[ -n "$job" ]] || fail "sin job id: $(tail -3 <<<"$body")"
  "$REPO_ROOT/scripts/ps4-tty.sh" --wait "$job" 120 >"$out.wait" 2>&1 || true
  "$REPO_ROOT/scripts/ps4-tty.sh" --job-log "$job" 40 >"$out.log" 2>&1 || true
  cat "$out.log" >"$out"
  cat "$out.wait" >>"$out"
}

log "ejecutando os.sendfile con el camino buffered (fs sin nombre)"
run_sendfile "$LOCAL/plain.out"
cat "$LOCAL/plain.out"
grep -q 'plain sbytes=65536 received=65536 match=True' "$LOCAL/plain.out" ||
  fail "el caso sin headers no transmitió el fichero completo"
grep -q 'hdtr  sbytes=65536 received=65545 match=True' "$LOCAL/plain.out" ||
  fail "el caso con headers/trailers no transmitió el fichero completo"

get "$DATA/sendfile.log" "$LOCAL/sendfile-plain.log"
grep -q 'call mount=.*unsafe=1 force=0' "$LOCAL/sendfile-plain.log" ||
  fail "la traza no muestra el camino buffered sin force: $(tail -3 "$LOCAL/sendfile-plain.log")"
grep -q 'buffered rc=0 errno=.* sbytes=65536' "$LOCAL/sendfile-plain.log" ||
  fail "la traza no confirma rc=0 y sbytes=65536: $(tail -3 "$LOCAL/sendfile-plain.log")"
grep -q 'hdr=0/' "$LOCAL/sendfile-plain.log" ||
  fail "el caso de 4 argumentos no llegó con vector de headers nulo"

log "repitiendo con sendfile-force-buffered"
marker sendfile-force-buffered
clear_marker sendfile.log
run_sendfile "$LOCAL/forced.out"
cat "$LOCAL/forced.out"
grep -q 'plain sbytes=65536 received=65536 match=True' "$LOCAL/forced.out" ||
  fail "el caso forzado sin headers no transmitió el fichero completo"
grep -q 'hdtr  sbytes=65536 received=65545 match=True' "$LOCAL/forced.out" ||
  fail "el caso forzado con headers/trailers no transmitió el fichero completo"

get "$DATA/sendfile.log" "$LOCAL/sendfile-forced.log"
grep -q 'call mount=.*force=1' "$LOCAL/sendfile-forced.log" ||
  fail "la traza no muestra force=1: $(tail -3 "$LOCAL/sendfile-forced.log")"
grep -q 'buffered rc=0 errno=.* sbytes=65536' "$LOCAL/sendfile-forced.log" ||
  fail "la traza forzada no confirma rc=0 y sbytes=65536: $(tail -3 "$LOCAL/sendfile-forced.log")"

clear_marker sendfile-force-buffered
clear_marker sendfile-trace
log "PASS: os.sendfile buffered y force=1, 65.536 B de fichero"
