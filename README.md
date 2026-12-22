# KODI for PS4 — runtime environment

A source-only port of **Kodi 22.0 RC2 Piers** to the PlayStation 4,
built with the OpenOrbis toolchain and a small GLES2/EGL translator on
top of **sceGnm + sceVideoOut** (no Piglet/OpenGL).

The Kodi PS4 **runtime environment is official**. The published baseline
release is **`0.1.4a`** (binary `APP_VER` `0.1.4a`), tag `v0.1.4a`.
The current pre-release is **`0.1.7-alpha-1`** (`APP_VER` `0.1.7a1`),
tag `v0.1.7-alpha-1`: it fixes the two runtime crashes from issue #2
(libc++ `ETIMEDOUT` at startup and libc++abi `__cxa_guard_acquire` on
add-on download), adds the map-independent toolchain patches and clean-host
build fixes, and carries the 0.1.6 runtime line (embedded CPython 3.14.6
module set, dynamic host module loader, SQLite WAL/lock VFS, runtime
journal, memory policy and `/proc` view, TLS and HTTP pool translations,
audio sink, game input and add-on allocator/CRT fixes). Its generic
precompiled shader loader ships only Kodi GUI/video shader blobs; optional
add-on shader presets are not part of the base package. A validated PS4
PKG (`kodi-ps4-0.1.7-alpha-1.pkg`) is attached to the GitHub release as a
separate asset. Earlier `0.1.4b`–`0.1.4u` and `0.1.6e`–`0.1.6l` builds
were local test probes/candidates and are not published as releases.

This repository contains **only the port**: patch series, overlay,
translators, platform glue, build scripts and public documentation.
Kodi itself is not vendored. Clone the official upstream at the commit
in `port/base.conf` and apply `port/`; `src/kodi` is a disposable
working tree.

> The project is a runtime environment for Orbis that runs Kodi, not a
> port of one game or one add-on. Kodi keeps its logic, UI and add-on
> manager. The port supplies the ABI, loader, memory/threading
> integration and translators. It does not patch individual add-ons,
> games or providers.

## Contents

- [Status](#status)
- [Features](#features)
- [Requirements](#requirements)
- [Build from source](#build-from-source)
- [Installation](#installation)
- [Runtime and add-ons](#runtime-and-add-ons)
- [Validation and quality gates](#validation-and-quality-gates)
- [Privacy](#privacy)
- [Repository layout](#repository-layout)
- [Documentation](#documentation)
- [Contributing](#contributing)
- [License](#license)
- [FAQ](#faq)

## Status

| Item | Value |
|---|---|
| Published runtime baseline | `0.1.4a` |
| Current pre-release | `0.1.7-alpha-1` (tag `v0.1.7-alpha-1`) |
| Binary `APP_VER` | `0.1.7a1` |
| Binary package | `kodi-ps4-0.1.7-alpha-1.pkg` (GitHub release asset) |
| Kodi base | 22.0 RC2 Piers (`d686683a55d5`) |
| Runtime mode | runtime-only: no static PVR, no game cores |
| Build | `PS4_DIAG=OFF`, `SLIM_PKG=1`, `SKIP_PVR_BUILD=1`; strict `release-audit`, `pkg_validate` PASS |
| Console validation | source line validated: clean boot, `crash.log` 0 B, concurrent repository updates and HTTPS add-on download/install without `__cxa_guard_acquire` abort |

The runtime environment is official. `0.1.4a` is the published baseline
runtime-only release. `0.1.7-alpha-1` is the current source and binary
pre-release based on the console-validated source line; runtime-only, no
static PVR and no game cores. The repository snapshot contains port code
and public documentation; the matching PKG is attached to the GitHub
release as a separate asset, never committed to the repository. Logs,
sessions and console captures are not published.

## Features

- **Kodi core** builds, links and starts through the GNM/GLES shim.
- **Estuary GUI** renders; text, menus, controller input and System Info
  work.
- **Video:** H.264 through Videodec2 on the video plane; SD/BT.601 and
  1080p share the YUV2RGB image path. Some sources still fall back to
  software or fail in `CreateDecoder`.
- **Audio:** stereo PCM through `sceAudioOut`, audio-master clock
  feedback and a rebuffer watchdog.
- **Network:** native `libSceHttp`/`libSceSsl` transport for FFmpeg
  HTTP(S); curl keeps OpenSSL for playlists, artwork, EPG and add-ons.
- **System Info:** real memory, CPU usage/frequency/temperature and
  storage.
- **Hardware profile:** model, firmware, language, date/time, time zone,
  HDMI mode, safe area, HDR10 capability and network are detected on
  first boot. Kodi applies the console time zone and locale.
- **Python:** embedded CPython 3.14.6 with the 2-byte `wchar_t` shim set;
  the runtime includes the one-time stdlib extraction and the Orbis
  `stat`/`O_CLOEXEC`/`mode_t`/ZIP/SQLite fixes.
- **PS4 apps:** `LaunchPS4App(titleId)` launches a title through
  `sceLncUtilLaunchApp`.

HDR is announced only when the display supports it, the swapchain is
10-bit and BT.2020/PQ metadata is present. Otherwise the output is
tone-mapped to SDR.

## Requirements

- Linux host. The OpenOrbis toolchain is Linux-only; use WSL2 or a Linux
  container on other systems.
- `git`, `curl`, `tar`, `clang`, `cmake`, `make`, `ar`, `python3`,
  `pkg-config`, `glslc` and the PCRE2 development files (`libpcre2-8`)
  used by the host SWIG build. On Debian/Ubuntu the build scripts also
  need `python3-mako`, `glslang-tools`, `spirv-tools`, `libtool-bin` and
  `liblzo2-dev`.
- OpenOrbis PS4 toolchain, or `PS4SDK`/`OO_PS4_TOOLCHAIN` pointing to an
  existing one.
- `PkgTool.Core` for packaging. `pkg_build` may need OpenSSL 1.1; point
  `LD_LIBRARY_PATH` at a compatible copy if your distribution does not
  provide it.

## Build from source

```bash
git clone https://github.com/washaka81/KODI-for-PS4.git
cd KODI-for-PS4

# One command: toolchain + Kodi + dependencies + port + build + PKG.
./build.sh --all
```

The first run downloads the toolchain and builds the target
dependencies, so it takes a while. Later runs are incremental.

The PKG is written to `dist/kodi-ps4-<version>.pkg` and its SHA-256 is
printed. The build runs the privacy check before packaging and never
includes `userdata`, playlists, EPG data, logs, databases or keys.

For a diagnostic build:

```bash
./build.sh --all --diag
```

The project is built from an official Kodi base plus `port/`; do not use
`src/kodi` as permanent storage for local changes. After editing it:

```bash
./scripts/kodi-port.sh capture
./scripts/kodi-port.sh check
```

## Installation

The PKG is installed on the PS4 with the Package Installer or FPKGi.
The package is generic: user configuration lives in `userdata`, never in
this repository or the PKG.

A typical flow:

1. Download `kodi-ps4-0.1.7-alpha-1.pkg` from the GitHub release and
   verify its SHA-256 against the release notes.
2. Copy the PKG to the console package directory.
3. Install it from the Package Installer/FPKG.
4. Launch Kodi from the XMB.
5. Configure playlists, EPG, artwork and add-ons in Kodi.

The source repository contains no PKGs, console logs or coredumps. The
validated PKG for `0.1.7-alpha-1` is attached only to the GitHub release.

## Runtime and add-ons

Kodi resolves and manages its add-ons. The port provides the host:

- Orbis ABI and C/C++ compatibility;
- memory owners and quotas;
- threading, TLS and POSIX translation;
- Python runtime and `wchar_t` shims;
- module/PRX loading and add-on lifecycle (in progress).

The generic PRX/SPRX loader and the multi-instance add-on state machine
are the next runtime milestone. Until they are complete, binary add-ons
that require a dedicated loader may still depend on a specific path; the
goal is to load the modules Kodi resolves without per-add-on patches.

Binary and Python add-ons are contract loads. If an add-on fails, the
fix belongs in the host/runtime: loader, ABI, memory, threads or POSIX
semantics. The port does not patch individual add-ons or emulators.

`pvr.iptvsimple`, a large IPTV playlist, EPG, artwork or a repository
are validation loads, not packaged content. The runtime-only package
does not link a static PVR add-on; install PVR clients through Kodi's
add-on manager.

## Validation and quality gates

Before a build is considered ready:

- 0 compiler errors and 0 compiler warnings;
- `PkgTool.Core pkg_validate` passes;
- boot and runtime conformance pass on a PS4;
- `crash.log` has no new crash blocks;
- thread stacks, EAGAIN, memory quotas and arena counters are within
  budget;
- shutdown reaches `PS4RUNTIME stop` and `Exiting` without a hang,
  SIGSEGV or system coredump.

The runtime source line was validated on console with build `0.1.6l`
(same code as this release); the `0.1.7-alpha-1` release package passes
the strict `release-audit` and `pkg_validate` gates. Its shutdown uses
`sceSystemServiceLoadExec("exit")` so PS4 does not reject libc's `_exit`
with SIGSYS and create a coredump.

Known limitations are tracked in [`docs/STATUS.md`](docs/STATUS.md); a
temporary guard is diagnostic, never the final behaviour.

## Privacy

No telemetry, accounts or user identifiers. The package and this
repository contain no:

- `userdata`, `addon_data`, playlists or EPG data;
- channel artwork, provider URLs or credentials;
- console IP/MAC addresses, user paths or captures;
- logs, databases, keys or coredumps.

See [`PRIVACY.md`](PRIVACY.md) and
[`docs/PACKAGING-POLICY.md`](docs/PACKAGING-POLICY.md).

## Repository layout

```text
port/base.conf   upstream Kodi commit
port/patches/    ordered patch series
port/overlay/    new files not covered by patches
port/addons/     non-Kodi files copied into the package
scripts/         build, packaging and console helpers
tools/gnm-engine GLES2/EGL translator on GNM
cmake/           PS4 toolchain files
docs/            public documentation
```

`src/` is not part of this repository. Clone the official upstream into
`src/kodi` before applying `port/`.

## Documentation

- [`docs/STATUS.md`](docs/STATUS.md) — public status and known limits.
- [`docs/PHILOSOPHY-FODA.md`](docs/PHILOSOPHY-FODA.md) — runtime
  philosophy, rules and scope.
- [`docs/ADDONS-SUPPORT.md`](docs/ADDONS-SUPPORT.md) — add-on support.
- [`docs/PACKAGING-POLICY.md`](docs/PACKAGING-POLICY.md) — package
  contents and policy.
- [`docs/RELEASE.md`](docs/RELEASE.md) — versioning and publication.
- [`docs/PS4-WCHAR-ABI.md`](docs/PS4-WCHAR-ABI.md) — `wchar_t` ABI.
- [`port/README.md`](port/README.md) — patch workflow.

## Contributing

See [`CONTRIBUTING.md`](CONTRIBUTING.md) and the issue/PR templates in
`.github/`. Keep changes generic: no provider-specific configuration, no
per-add-on patches and no console data in commits or releases.

## License

Kodi is licensed under GPL-2.0-or-later. This repository is distributed
under GPL-3.0; see [`LICENSE`](LICENSE) and [`NOTICE.md`](NOTICE.md).
Third-party components under `tools/` keep their own licenses.

## FAQ

### Why does the runtime use `0.1.4a`, `0.1.6e`, `0.1.7-alpha-1`, …?

`0.1.4a` is the published runtime-only baseline release and the source
tag is `v0.1.4a`. `0.1.4b`–`0.1.4u` and `0.1.6e`–`0.1.6l` were local
diagnostic/candidate builds and are not published as releases. The
current pre-release is `0.1.7-alpha-1`, tagged `v0.1.7-alpha-1` with
binary label `0.1.7a1`.

### Where is the PKG?

The source repository contains no binaries. The validated PKG for
`0.1.7-alpha-1` is attached to the GitHub release as a separate asset;
its size and SHA-256 are recorded in [`CHANGELOG.md`](CHANGELOG.md) and
the release notes. Logs, console captures and user data are never
published.

### Does the port patch add-ons or emulators?

No. Kodi resolves its add-ons; the port provides the host. A failing
add-on is a host/runtime bug unless the add-on itself is broken.

### Does the package contain playlists, logos or EPG data?

No. Those are user configuration in `userdata`. The package is generic
and blank for any installation.

### Is HDR enabled?

Only with a compatible display, a 10-bit swapchain and BT.2020/PQ
metadata. Otherwise the image is tone-mapped to SDR.
