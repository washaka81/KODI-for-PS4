#!/usr/bin/env python3
"""Minimal LAN HLS reverse proxy for PS4 diagnostics.

The PS4 pays several seconds of TLS setup for every HLS playlist/segment.
This proxy fetches the origin from a host with a fast TLS stack (the PC) and
serves plain HTTP on the LAN.  It is intentionally generic: it rewrites any
HLS master/variant playlist and proxies the segments on demand.

Usage:
  python3 hls-lan-proxy.py [--port 8099] [--bind 0.0.0.0]

The default bind is 127.0.0.1; pass `--bind 0.0.0.0` only on a trusted
diagnostics LAN, because the proxy can otherwise be used as an open relay.

Then open this URL in the player (replace the origin URL):
  http://<PC-IP>:8099/playlist.m3u8?u=<url-encoded-origin-master-or-variant>

Only the Python standard library and the `curl` binary are required.
"""

from __future__ import annotations

import argparse
import os
import subprocess
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

USER_AGENT = os.environ.get(
    "HLS_PROXY_USER_AGENT",
    "Mozilla/5.0 (PlayStation 4) AppleWebKit/605.1.15 (KHTML, like Gecko)",
)
CURL = [
    "curl",
    "-sS",
    "--max-time",
    "30",
    "--max-filesize",
    "67108864",
    "--proto",
    "=http,https",
    "-A",
    USER_AGENT,
]
PLAYLIST_TTL = 1.0
SEGMENT_TTL = 60.0
_cache: dict[str, tuple[float, bytes]] = {}
_cache_lock = threading.Lock()


def log(message: str) -> None:
    print(time.strftime("%H:%M:%S") + " " + message, flush=True)


class _BitReader:
    def __init__(self, data: bytes) -> None:
        self.data = data
        self.pos = 0

    def u(self, bits: int) -> int:
        value = 0
        for _ in range(bits):
            byte = self.data[self.pos >> 3]
            value = (value << 1) | ((byte >> (7 - (self.pos & 7))) & 1)
            self.pos += 1
        return value

    def ue(self) -> int:
        zeros = 0
        while self.u(1) == 0:
            zeros += 1
            if zeros > 31:
                raise ValueError("ue")
        return (1 << zeros) - 1 + (self.u(zeros) if zeros else 0)

    def se(self) -> int:
        code = self.ue()
        return (code + 1) // 2 if code & 1 else -(code // 2)


def _rbsp(nal: bytes) -> bytes:
    out = bytearray()
    zeros = 0
    for byte in nal:
        if zeros >= 2 and byte == 3:
            zeros = 0
            continue
        out.append(byte)
        zeros = zeros + 1 if byte == 0 else 0
    return bytes(out)


def sps_info(ts: bytes) -> str | None:
    """Parse the first H.264 SPS in a TS segment: profile/level/size/refs.

    `num_ref_frames` is the field that decides whether Videodec2 stalls on the
    console, so the bridge reports it for every segment in real time.
    """
    search = 0
    while True:
        index = ts.find(b"\x00\x00\x01", search)
        if index < 0:
            return None
        search = index + 3
        if index + 4 >= len(ts) or (ts[index + 3] & 0x1F) != 7:
            continue
        start = index + 4
        end = ts.find(b"\x00\x00\x01", start)
        if end < 0:
            end = min(len(ts), start + 512)
        try:
            br = _BitReader(_rbsp(ts[start:end]))
            profile = br.u(8)
            br.u(8)
            level = br.u(8)
            br.ue()
            chroma = 1
            if profile in (100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135):
                chroma = br.ue()
                if chroma == 3:
                    br.u(1)
                br.ue()
                br.ue()
                br.u(1)
                if br.u(1):
                    return f"profile={profile} level={level} chroma={chroma} scaling=1"
            br.ue()
            poc_type = br.ue()
            if poc_type == 0:
                br.ue()
            elif poc_type == 1:
                br.u(1)
                br.se()
                br.se()
                for _ in range(br.ue()):
                    br.se()
            refs = br.ue()
            br.u(1)
            width = (br.ue() + 1) * 16
            height = (br.ue() + 1) * 16
            if not br.u(1):
                br.u(1)
                height *= 2
            br.u(1)
            return f"profile={profile} level={level} {width}x{height} refs={refs} chroma={chroma}"
        except Exception:
            continue


_stats = {"segments": 0, "bytes": 0, "last_sps": None, "last_ts": 0.0}
_stats_lock = threading.Lock()


def _summary_loop() -> None:
    while True:
        time.sleep(10)
        with _stats_lock:
            count = _stats["segments"]
            total = _stats["bytes"]
            last_sps = _stats["last_sps"]
            gap = time.monotonic() - _stats["last_ts"] if _stats["last_ts"] else 0
            _stats["segments"] = 0
            _stats["bytes"] = 0
        if count:
            log(
                f"summary segments={count} bytes={total} mbps={total * 8 / 10 / 1e6:.2f} "
                f"idle={gap:.1f}s last_sps={last_sps}"
            )



def strip_session(url: str) -> str:
    parts = urllib.parse.urlsplit(url)
    query = urllib.parse.parse_qsl(parts.query, keep_blank_values=True)
    query = [(k, v) for (k, v) in query if k.lower() != "nimblesessionid"]
    return urllib.parse.urlunsplit(
        (parts.scheme, parts.netloc, parts.path, urllib.parse.urlencode(query), parts.fragment)
    )


def _cache_get(key: tuple[str, bool], ttl: float) -> bytes | None:
    now = time.monotonic()
    with _cache_lock:
        item = _cache.get(key)
        if item and now - item[0] <= ttl:
            return item[1]
        if item:
            _cache.pop(key, None)
    return None


def _cache_put(key: tuple[str, bool], body: bytes) -> None:
    with _cache_lock:
        if len(_cache) >= 512:
            oldest = min(_cache.items(), key=lambda kv: kv[1][0])[0]
            _cache.pop(oldest, None)
        _cache[key] = (time.monotonic(), body)


def _safe_http_url(url: str) -> bool:
    parts = urllib.parse.urlsplit(url)
    return parts.scheme in ("http", "https") and bool(parts.netloc)


def fetch(url: str, want_playlist: bool) -> bytes:
    """Fetch url through curl; retry without the CDN session id on failure."""
    if not _safe_http_url(url):
        raise RuntimeError("only http/https URLs are allowed")
    host = urllib.parse.urlsplit(url).netloc
    kind = "playlist" if want_playlist else "segment"
    key = (url, want_playlist)
    ttl = PLAYLIST_TTL if want_playlist else SEGMENT_TTL
    cached = _cache_get(key, ttl)
    if cached is not None:
        log(f"hit kind={kind} host={host} bytes={len(cached)}")
        return cached

    started = time.monotonic()
    last = b""
    for candidate in (url, strip_session(url)):
        if not candidate:
            continue
        proc = subprocess.run(CURL + ["--", candidate], capture_output=True)
        if proc.returncode != 0 or not proc.stdout:
            last = proc.stderr or last
            continue
        body = proc.stdout
        if want_playlist and not body.lstrip().startswith(b"#EXTM3U"):
            last = body[:200]
            continue
        if not want_playlist and (len(body) < 256 or body.lstrip().startswith(b"<html")):
            last = body[:200]
            continue
        _cache_put(key, body)
        elapsed = int((time.monotonic() - started) * 1000)
        log(f"fetch kind={kind} host={host} bytes={len(body)} ms={elapsed}")
        if not want_playlist:
            info = sps_info(body)
            if info:
                log(f"sps {info}")
                with _stats_lock:
                    _stats["last_sps"] = info
            with _stats_lock:
                _stats["segments"] += 1
                _stats["bytes"] += len(body)
                _stats["last_ts"] = time.monotonic()
        return body
    raise RuntimeError(last.decode("utf-8", "replace") or "fetch failed")


def rewrite(playlist: str, base_url: str, master: bool) -> str:
    out = []
    for line in playlist.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            out.append(line)
            continue
        absolute = urllib.parse.urljoin(base_url, stripped)
        quoted = urllib.parse.quote(absolute, safe="")
        out.append(f"/variant.m3u8?u={quoted}" if master else f"/segment.ts?u={quoted}")
    return "\n".join(out) + "\n"


class Handler(BaseHTTPRequestHandler):
    server_version = "hls-lan-proxy/1"
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt: str, *args) -> None:  # noqa: A003
        print("%s - %s" % (self.address_string(), fmt % args), flush=True)

    def _send(self, body: bytes, ctype: str, head: bool = False) -> None:
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-cache")
        self.end_headers()
        if body and not head:
            self.wfile.write(body)

    def do_HEAD(self) -> None:  # noqa: N802
        parsed = urllib.parse.urlsplit(self.path)
        target = urllib.parse.parse_qs(parsed.query).get("u", [""])[0]
        if not target:
            self.send_error(400, "missing u=")
            return
        try:
            if parsed.path == "/segment.ts":
                cached = _cache_get((target, False), SEGMENT_TTL)
                length = len(cached) if cached else 0
                self.send_response(200)
                self.send_header("Content-Type", "video/mp2t")
                self.send_header("Content-Length", str(length))
                self.send_header("Cache-Control", "no-cache")
                self.end_headers()
                return
            body = fetch(target, want_playlist=True)
            text = body.decode("utf-8", "replace")
            master = "#EXT-X-STREAM-INF" in text
            rewritten = rewrite(text, target, master).encode("utf-8")
            self._send(rewritten, "application/vnd.apple.mpegurl", head=True)
        except Exception as exc:  # pragma: no cover - diagnostic path
            print("proxy HEAD error:", exc, flush=True)
            self.send_error(502, str(exc))

    def do_GET(self) -> None:  # noqa: N802
        parsed = urllib.parse.urlsplit(self.path)
        target = urllib.parse.parse_qs(parsed.query).get("u", [""])[0]
        if not target:
            self.send_error(400, "missing u=")
            return
        try:
            if parsed.path == "/segment.ts":
                body = fetch(target, want_playlist=False)
                self._send(body, "video/mp2t")
            else:
                body = fetch(target, want_playlist=True)
                text = body.decode("utf-8", "replace")
                master = "#EXT-X-STREAM-INF" in text
                rewritten = rewrite(text, target, master).encode("utf-8")
                self._send(rewritten, "application/vnd.apple.mpegurl")
        except Exception as exc:  # pragma: no cover - diagnostic path
            print("proxy error:", exc, flush=True)
            self.send_error(502, str(exc))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--bind", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8099)
    args = parser.parse_args()
    server = ThreadingHTTPServer((args.bind, args.port), Handler)
    threading.Thread(target=_summary_loop, daemon=True).start()
    log(f"hls-bridge listening on http://{args.bind}:{args.port}")
    server.serve_forever()


if __name__ == "__main__":
    main()
