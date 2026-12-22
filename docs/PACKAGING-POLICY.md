# Packaging policy — Kodi PS4

**Updated:** 2026-12-22

## 1. One active package and one fallback

- The console keeps one active package and at most one tested fallback.
- The published baseline is `0.1.4a`; the current validated pre-release is
  `0.1.7-alpha-1` (`APP_VER` `0.1.7a1`).
- The repository snapshot is code-only. A console-validated PKG may be
  attached to the corresponding GitHub release as a separate asset; it is
  never committed to the repository.
- Regenerate `SHA256SUMS` after every cleanup. Do not accumulate
  intermediate builds.

## 2. Runtime-only by default

- `SLIM_PKG=1` forces `SKIP_GAME_BUILD=1`: game/emulator cores are not
  built.
- `SKIP_PVR_BUILD=1` avoids linking `pvr.iptvsimple`; Kodi resolves it.
- `PS4_BUILTIN_PVR=OFF` and `PS4_BUILTIN_GAME=OFF` are the runtime
  defaults. PVR and game add-ons are contract loads, not packaged content.
- The host loads the add-ons Kodi resolves; it does not patch individual
  add-ons.

## 3. Blank package

The PKG contains no:

- M3U/EPG lists, channel artwork, `userdata` or add-on preset assets;
- IP/MAC addresses, user paths or console-specific memory sizes;
- provider assets or per-load overrides.

Precompiled shader blobs for the optional shader-preset add-on are not
packaged in the base runtime; the base package carries only the GUI/video
shaders Kodi itself needs. User configuration lives in `userdata`, never
in `port/` or the PKG. Memory/performance settings must be optional,
documented and generic by default.

## 4. Release verification

1. Run the upstream check and review its report.
2. Build with `./scripts/package-port.sh <version>`; require a clean build.
3. Run `PkgTool.Core pkg_validate` on the PKG and the strict
   `scripts/release-audit.sh` (`PS4_DIAG=OFF`).
4. Install and test on a PS4: boot, `crash.log`, clean shutdown and log
   rotation.
5. Record SHA-256, size, console path and result in `CHANGELOG`, the
   status document and the session log.

No build is published without a console test. If it cannot be tested, it
remains a local candidate, not a release.
