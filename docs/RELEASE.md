# Release process — Kodi PS4

**Updated:** 2026-12-22

The source version is stored in `VERSION`. Every published version must be
validated on a PS4 first. The PS4 `APP_VER`/`VERSION` in `param.sfo` is
limited to 7 characters, so a long source label uses a short binary label:

| Source release | Binary `APP_VER` | Tag |
|---|---|---|
| `0.1.4a` | `0.1.4a` | `v0.1.4a` |
| `0.1.5-alpha-1` | `0.1.5a1` (planned) | `v0.1.5-alpha-1` |
| `0.1.6-alpha-1` | `0.1.6a1` (planned) | `v0.1.6-alpha-1` |
| `0.1.7-alpha-1` | `0.1.7a1` | `v0.1.7-alpha-1` |

`0.1.4a` is the published runtime environment baseline. `0.1.7-alpha-1` is
the current source and binary pre-release; its PS4 PKG is built with
`PS4_DIAG=OFF`, `SLIM_PKG=1` and `SKIP_PVR_BUILD=1`, passes the strict
`release-audit` and `PkgTool.Core pkg_validate`, and is attached as a
separate release asset. The source line was validated on console.

The GitHub repository snapshot contains **only port code** and public
documentation. A validated PKG may be attached separately as a GitHub
release asset when explicitly approved; logs, databases, playlists,
artwork, console captures, diagnostics and user data are never published.

## Version order

| Version | Role | Build |
|---|---|---|
| `0.1.4a` | Published runtime environment | 2026-12-03 |
| `0.1.5-alpha-1` | Source snapshot; binary `0.1.5a1` planned | 2026-12-07 |
| `0.1.6-alpha-1` | Source snapshot; binary `0.1.6a1` planned | 2026-12-13 |
| `0.1.6e`–`0.1.6l` | Local diagnostic/candidate builds (not published) | 2026-12-14–21 |
| `0.1.7-alpha-1` | Source + validated PS4 PKG pre-release (`0.1.7a1`) | 2026-12-22 |

The version order is authoritative. `0.1.4-alpha-1` is a historical
pre-release; `0.1.4d1`/`d2` were invalid labels. The runtime package is
runtime-only: no static PVR, no game cores and no per-add-on patches.

## 1. Prepare

```bash
./build.sh --bump patch
# or edit VERSION and CHANGELOG.md
```

## 2. Build and test

Build the PKG, install it on the test console, exercise the changed area
and keep the logs. Do not continue if the PKG does not boot, if it creates
a new coredump or if `crash.log` records a crash. The release series must
pass `release-audit` strictly (`PS4_DIAG=OFF`, `SLIM_PKG=1`).

## 3. Commit and tag

Commit the version and changelog in the development tree, generate the
public snapshot, then commit it on the public branch (`main`). Create the
annotated tag `v<version>` on the public snapshot commit; do not tag or
push the development tree.

## 4. Publish to GitHub

The GitHub repository receives the public code snapshot. Generate it from
the development tree:

```bash
./scripts/public-snapshot.sh /tmp/kodi-public
./scripts/privacy-check.sh /tmp/kodi-public/port /tmp/kodi-public/packaging
```

Commit the snapshot on `main`, create the annotated tag `v<version>` on
that commit and push the branch and tag. When a binary release is
approved, attach the console-validated `dist/kodi-ps4-<version>.pkg` to
the release and record its size and SHA-256 in the release notes and
`CHANGELOG.md`.

## 5. Privacy checklist

- `scripts/privacy-check.sh` passes.
- The PKG contains no `userdata`, add-on data, logs, databases, keys,
  playlists or private IP/MAC addresses.
- The release notes contain no personal data or console identifiers.
- No secrets or tokens are committed.
