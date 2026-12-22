# Kodi PS4 — public status

**Updated:** 2026-12-22
**Kodi base:** 22.0-RC2 Piers (`d686683a55d50e576dd282f53fb2bf9914931b38`)
**Published runtime baseline:** `0.1.4a` (`APP_VER` `0.1.4a`, runtime-only).
**Current pre-release:** `0.1.7-alpha-1` (`v0.1.7-alpha-1`, binary `APP_VER` `0.1.7a1`).
**Binary package:** `kodi-ps4-0.1.7-alpha-1.pkg` — 435814400 bytes,
SHA-256 `81dbef01c4536cd1f00f9daab3501680baf77343de1c4326260986f159870949` (attached to the GitHub release).

`0.1.7-alpha-1` is the current source and binary pre-release. It fixes
both crashes reported in issue #2 (libc++ `pthread_cond_timedwait`
`ETIMEDOUT` at startup and libc++abi `__cxa_guard_acquire` on add-on
download), wires the toolchain patches into configure/build and includes
the clean-host build fixes. It also carries the 0.1.6 runtime line:
embedded CPython 3.14.6 module set, dynamic host module loader, SQLite
WAL/lock VFS, runtime journal, flex memory policy and `/proc` view, TLS
curve widening, native HTTP pool, audio sink rewrite, game input and
add-on allocator/CRT fixes.

The source repository snapshot contains only port code and public
documentation. The validated PKG is attached to the GitHub release as a
separate asset; logs, databases, sessions, playlists and console captures
are never published.

## What works

- Kodi core builds, links and starts on PS4 through the GNM/GLES shim.
- Estuary renders; text, menus, controller input and System Info work.
- H.264 video through Videodec2 on the video plane; SD/BT.601 and 1080p
  share the YUV2RGB image path. Some sources can still fall back to
  software or fail in `CreateDecoder`.
- Stereo PCM audio through `sceAudioOut`, with audio-master clock
  feedback and a rebuffer watchdog.
- Native `libSceHttp`/`libSceSsl` transport for FFmpeg HTTP(S); curl
  keeps OpenSSL for playlists, artwork, EPG and add-ons.
- System Info reads memory, CPU usage/frequency/temperature and storage.
- First boot builds a generic hardware/TV profile (model, firmware,
  language, date/time, time zone, HDMI mode, safe area, HDR10 capability
  and network). Kodi applies the console time zone and locale.
- Embedded CPython 3.14.6 with the 2-byte `wchar_t` shim set and the Orbis
  `stat`/`O_CLOEXEC`/`mode_t`/ZIP/SQLite fixes.
- Kodi resolves its add-ons. PVR, Python and binary add-ons are contract
  loads; the port provides the ABI, loader, memory, threading and
  translators and does not patch individual add-ons.
- PS4 applications can be launched through `LaunchPS4App(titleId)`.

## Validation of 0.1.7-alpha-1

- Host tests (`scripts/test-host.sh`, including the toolchain patch
  tests) PASS; toolchain patches are idempotent and the cross-linked test
  has `__cxa_guard_*` without `PlatformThreadID`.
- Release build uses `PS4_DIAG=OFF`, `SLIM_PKG=1`,
  `SKIP_PVR_BUILD=1`; strict `scripts/release-audit.sh` PASS and
  `PkgTool.Core pkg_validate` PASS.
- Console validation of the source line: clean boot with no
  `condition_variable timed wait failed` and no `CE-34878-0`; `crash.log`
  0 B; concurrent repository updates completed; real HTTPS add-on
  download/install (`script.module.exifread 3.5.1`) completed with no
  `__cxa_guard_acquire` abort and Kodi/TTY responsive.
- The base package ships only Kodi GUI/video precompiled shader blobs;
  optional add-on shader-preset assets are excluded from the base PKG and
  public snapshot.

## Known limitations

- 720p live streams can still end in a flushing state on some sources.
- Audio can hit `PORT_FULL` after repeated channel changes.
- The full binary add-on matrix (`inputstream.adaptive`, DRM/Widevine,
  visualizations, screensavers) is not yet validated.
- Optional shader-preset add-on blobs are not packaged in the base runtime
  until a generic userdata shader-blob cache is implemented.
- HDR is announced only with a compatible display, a 10-bit swapchain and
  BT.2020/PQ metadata; otherwise the output is tone-mapped to SDR.

## Source layout

This repository contains only the port: patch series, overlay, shim,
translators, CPython glue, scripts and public documentation. Kodi source
is not vendored; clone the official upstream at the commit in
`port/base.conf` and apply `port/`.

## Privacy

No telemetry, accounts or user identifiers. The package is generic and
contains no user data, playlists, EPG data, artwork, provider URLs,
credentials, console IP/MAC addresses or user paths. See `PRIVACY.md`.

## Documentation

- [`README.md`](README.md) — documentation index.
- [`RELEASE.md`](RELEASE.md) — versioning and publication.
- [`PACKAGING-POLICY.md`](PACKAGING-POLICY.md) — package contents.
- [`ADDONS-SUPPORT.md`](ADDONS-SUPPORT.md) — add-on support.
- [`PHILOSOPHY-FODA.md`](PHILOSOPHY-FODA.md) — runtime philosophy.
- [`PS4-WCHAR-ABI.md`](PS4-WCHAR-ABI.md) — `wchar_t` ABI.
