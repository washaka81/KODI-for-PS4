# Changelog

All published packages of the Kodi PS4 port. The Kodi base is the
official **22.0-RC2 Piers** release
(`d686683a55d50e576dd282f53fb2bf9914931b38`).

## [0.1.7-alpha-1] — 2026-12-22 — pre-release (source + PS4 PKG)

First public pre-release of the 0.1.7 line with a matching PS4 package
(`APP_VER` `0.1.7a1`).

- Fixes both crashes reported in issue #2:
  - toolchain patches run automatically at configure/build time:
    libc++ `pthread_cond_timedwait` timeout handling (`ETIMEDOUT` 110→60
    for FreeBSD/Orbis), thread-id-free `__cxa_guard_acquire/release/abort`
    replacement (shared pthread mutex/condition variable, Itanium guard
    bytes), and the 4-byte `wchar_t` shim;
  - clean-host build fixes: OpenSSL comment continuation in
    `setup-m1-deps.sh`, conditional `lzma`/`ssl`/`crypto` linking,
    header-only `crossguid/guid.hpp`, empty `libatomic.a` stub, optional
    keystone/sample files, portable temporary paths and documented host
    packages.
- Generic precompiled PSSL shader-blob loading (`PS4_LoadShaderBinary`) with
  refreshed GUI/video shader blobs. Add-on-specific shader-preset assets
  are not part of the base package or public snapshot.
- Game input: analog sticks and triggers reach game add-ons, phantom boot
  volume bar fixed, DualShock 4 controller profile data, single-call frame
  texture upload; add-on CRT `ioctl` recursion fixed for clean exit.
- Carries the 0.1.6 runtime line: embedded CPython 3.14.6 module set,
  dynamic host module loader, SQLite WAL/lock VFS, runtime journal, flex
  memory policy and `/proc` view, TLS curve widening, native HTTP pool,
  audio sink rewrite and add-on allocator/CRT fixes.
- Validation: host tests and toolchain patch tests PASS; strict
  `release-audit` PASS (`PS4_DIAG=OFF`, `SLIM_PKG=1`,
  `SKIP_PVR_BUILD=1`); `PkgTool.Core pkg_validate` PASS. Console
  validation of the same source line: clean boot (no
  `condition_variable timed wait failed`, no `CE-34878-0`), `crash.log`
  0 B; concurrent repository updates; real HTTPS add-on download/install
  (`script.module.exifread 3.5.1`) completed without an
  `__cxa_guard_acquire` abort.
- PKG: `kodi-ps4-0.1.7-alpha-1.pkg`, `APP_VER` `0.1.7a1`,
  435814400 bytes, SHA-256
  `81dbef01c4536cd1f00f9daab3501680baf77343de1c4326260986f159870949`.

## Unreleased — 0.1.6g–0.1.6l (local diagnostic builds, not published)

- Added a generic precompiled PSSL shader loader and fixed the GPU crash
  in CRT presets (the offline `psbc` compiler mis-tracked the 64-bit
  descriptor-set pointer SGPR pair `s0:s1`); all GUI/video shader blobs
  were regenerated. Isolated console selftest PASS on a CRT build; the
  curated CRT preset assets remain out of the base package.
- Fixed analog sticks and triggers in game add-ons, the phantom volume bar
  at boot, the DOOM controller profile data and the DOOM exit `ioctl`
  recursion; game frames upload in one texture call.
- `0.1.6l` fixed issue #2 (libc++ `ETIMEDOUT` startup crash and
  libc++abi `__cxa_guard_acquire` add-on abort) and was validated on
  console: clean boot, concurrent repository updates and a real HTTPS
  add-on download/install, `crash.log` 0 B.

## [0.1.6-alpha-1] — 2026-12-13 — source snapshot

Source-only pre-release; not a binary release. The latest validated local
candidate is `0.1.4cj` (diag), not published. Planned binary label for
this source line is `0.1.6a1`.

- Completes the embedded Python module set (libffi/`_ctypes` with working
  callbacks, `_bz2`, `_zoneinfo`, `_statistics`, CJK codecs) and fixes the
  `ffi_closure_alloc` self-recursion that spun add-ons importing `ctypes`.
- Adds a host module loader (`dlopen`/`dlsym` through the add-on CRT) so
  Kodi loads its binary add-ons and libretro cores dynamically, with no
  per-add-on patches; the game client create path and the RetroAchievements
  client teardown are covered by on-console cycles.
- Memory: flex-pressure diversion instead of alloc-fail termination, a
  header-page guard in the free path, and a real runtime `/proc` view
  (meminfo/cpuinfo/stat/self) that degrades cleanly when the sandbox
  quota is exhausted.
- TLS: widened client curve list (X25519/P-256/P-384/P-521/X448) for
  curl, FFmpeg and Python after a handshake-failure root cause in our
  own ClientHello.
- Startup: staged runtime init with per-stage blame (~1.4 ms), a crash
  handler installed by default, and pre-warming that removes the
  intermittent startup abort race.
- Add-on CRT and allocator shim rewritten in C (thin C++ `operator
  new/delete` glue), including stdio-output interposition so libretro
  cores can use `puts`/`printf` safely inside PRX modules.
- Audio sink: owned chunk buffer (wait → copy → submit), an honest
  queue-depth delay for ActiveAE's clock, a shared AudioOut port across
  streams, and S16 output.
- Console validation of `0.1.4ch`: clean boots, ctypes callbacks, IAGL,
  Cave Story and Gghost launch/stop cycles, add-on install through the
  repository path. The pad controller-selection issue in games and the
  remaining graphics pacing work are still open.

## [0.1.5-alpha-1] — 2026-12-07 — source snapshot

Source-only pre-release; not a binary release. The latest validated local
candidate is `0.1.4ay`, not published. Planned binary label for this
source line is `0.1.5a1`.

- Fixes the playback stop/start deadlock by releasing the GUI graphics
  context and frame-move guard while a busy dialog waits for the player
  (upstream backport `fbd28c7792`).
- Keeps the active Home window loaded during the pre-playback memory
  release, so returning from video no longer shows a black Home or loses
  the controller focus/selector.
- Adds a native `libSceHttp` connection pool for FFmpeg HLS: clean-EOF
  reuse, a 30 s TTL and one fresh retry; measured 82.6% reuse with no
  request errors.
  - Errata: the pool TTL was 15 s nominal (measured with the slow Orbis
    monotonic clock, i.e. 90–225 s wall); patch 021 makes it 15 s
    wall-clock. See `docs/research/2026-12-09-ttl-y-conectividad.md`.
- Improves the SELF/ELF module inspector and `sysconf` translation, and
  unifies the add-on/Kodi host heap through the add-on shim.
- Fixes `sendfile` for CPython 3.14 (plain and with headers/trailers),
  `stat`, ZIP paths, SQLite through the trace VFS and Python init
  degradation.
- Adds the `PS4_DIAG=OFF` release path and a strict audit with no probes,
  canaries, diagnostic logs or build paths.
- Console validation of `0.1.4ay`: repeated playback start/stop,
  Stop/Select/Stop, Home/focus/Back, conformance boot PASS, `crash.log`
  0 B. The second-add-on matrix and the slim `0.1.5a1` package remain
  pending.
- Documentation and privacy cleanup for the public snapshot.

## [0.1.4w] — development candidate (superseded)

**APP_VER:** `0.1.4w`. Built locally with 0 errors / 0 warnings and
`pkg_validate` PASS; installed and validated on console for the runtime
debt and the PRX no-TLS lifecycle. **Not published**; pending the real
binary add-on matrix and release validation.

- Carries the validated Python/`stat` fixes and the direct-memory
  System Info/install guard.
- Adds the `getcwd` shim, the ZIP cache mutex/encoded-path fix, the
  `ps4-trace` VFS for CPython SQLite and Python init degradation.
- Runtime-only: no static PVR, no game cores and no per-add-on patches.
- Console validation: boot, `getcwd`, `stat`, SQLite, ZIP with/without
  spaces (session logs pending archive) and PRX
  `load → create → instance → destroy → unload` with `crash.log` 0 B.
  The full add-on matrix remains pending.

## [0.1.4a] — 2026-12-03 — runtime environment official

- First official runtime-only release: no static PVR and no game cores.
- Generic PRX/SPRX loader integrated in `SoLoader`.
- Boot, clean Quit, `crash.log` empty and no coredump/SIGSYS.

## [0.1.3] — 2026-11-30 — validated release

- CPython 2-byte `wchar_t` ABI fix and bytecode-cache workaround.
- `pvr.iptvsimple` 22.6.5 for M3U/HLS/TS and EPG.
- H.264 through Videodec2, stereo PCM through `sceAudioOut`, native
  HTTP(S) transport and PS4 app launching.

`0.1.4v`, `0.1.4w` and `0.1.4ay` are development candidates and are not
published. Previous development builds are diagnostic cuts and are not
releases. Binary packages are distributed separately from this
code-only repository.
