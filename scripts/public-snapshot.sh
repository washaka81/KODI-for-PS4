#!/usr/bin/env bash
#
# public-snapshot.sh — build the privacy-reviewed public tree.
#
# The snapshot contains only this port's code and public documentation.
# It never copies src/ (the upstream Kodi checkout), build/, dist/ or
# docs/sessions/. Kodi is fetched from the official upstream by the
# developer when applying port/.
#
# Usage: ./scripts/public-snapshot.sh [output_dir]
#
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT_DIR/build/public-snapshot}"

die() { printf 'public-snapshot: %s\n' "$*" >&2; exit 1; }
log() { printf '\033[1;36m[public]\033[0m %s\n' "$*"; }

[[ "$OUT" != "$ROOT_DIR" ]] || die "output must not be the repository root"
rm -rf "$OUT"
mkdir -p "$OUT"

for f in CMakeLists.txt CHANGELOG.md VERSION LICENSE NOTICE.md \
         PRIVACY.md SECURITY.md CONTRIBUTING.md CODE_OF_CONDUCT.md \
         .gitignore; do
  [[ -f "$ROOT_DIR/$f" ]] && cp -a "$ROOT_DIR/$f" "$OUT/"
done
# Public changelog and contributor guide: release-facing summaries only;
# the internal versions contain console evidence and development history.
# In the public tree these files are already curated, so the copies are
# optional.
[[ -f "$ROOT_DIR/docs/PUBLIC-CHANGELOG.md" ]] &&
  cp -a "$ROOT_DIR/docs/PUBLIC-CHANGELOG.md" "$OUT/CHANGELOG.md"
[[ -f "$ROOT_DIR/docs/PUBLIC-CONTRIBUTING.md" ]] &&
  cp -a "$ROOT_DIR/docs/PUBLIC-CONTRIBUTING.md" "$OUT/CONTRIBUTING.md"

# Standard GitHub templates (no code, no private data).
if [[ -d "$ROOT_DIR/.github" ]]; then
  mkdir -p "$OUT/.github"
  rsync -a "$ROOT_DIR/.github/" "$OUT/.github/"
fi

RSYNC_EXCLUDES=(
  --exclude='*.o' --exclude='*.a' --exclude='*.so' --exclude='*.so.*'
  --exclude='*.d' --exclude='*.pyc' --exclude='*.pyo' --exclude='__pycache__'
  --exclude='eboot.bin' --exclude='gnm_engine' --exclude='glshim_test'
  --exclude='*.pkg' --exclude='*.elf' --exclude='*.bin' --exclude='*.oelf'
  --exclude='*.gp4' --exclude='*.log' --exclude='.applied'
  --exclude='*.bak' --exclude='*.orig' --exclude='*.rej'
  # Local build trees under tools/ are artifacts, never sources.
  --exclude='build/'
  --exclude='.git/' --exclude='*~' --exclude='*.swp' --exclude='.DS_Store'
)

for d in cmake packaging ps4 port scripts tools; do
  [[ -d "$ROOT_DIR/$d" ]] || continue
  mkdir -p "$OUT/$d"
  rsync -a "${RSYNC_EXCLUDES[@]}" "$ROOT_DIR/$d/" "$OUT/$d/"
done

# Public developer documentation; the internal versions contain console
# evidence, package history and diagnostic-only instructions.
[[ -f "$ROOT_DIR/docs/PUBLIC-PORT-README.md" ]] &&
  cp -a "$ROOT_DIR/docs/PUBLIC-PORT-README.md" "$OUT/port/README.md"
[[ -f "$ROOT_DIR/docs/PUBLIC-GNM-README.md" ]] &&
  cp -a "$ROOT_DIR/docs/PUBLIC-GNM-README.md" "$OUT/tools/gnm-engine/README.md"

# PkgTool.Core is a .NET binary that needs the OpenSSL 1.1 compatibility
# libraries on hosts whose system OpenSSL is newer.  They are a deliberate
# packaging dependency, not Kodi code.
if [[ -d "$ROOT_DIR/tools/ssl-compat" ]]; then
  mkdir -p "$OUT/tools/ssl-compat"
  cp -a "$ROOT_DIR/tools/ssl-compat/." "$OUT/tools/ssl-compat/"
fi

# Public documentation. Session logs, internal plans and tooling notes
# are development material and can contain console addresses or user
# paths, so only the curated public set is copied.
mkdir -p "$OUT/docs"
for f in STATUS.md PHILOSOPHY-FODA.md ADDONS-SUPPORT.md \
         PACKAGING-POLICY.md RELEASE.md PS4-WCHAR-ABI.md; do
  src="$ROOT_DIR/docs/public/$f"
  [[ -f "$src" ]] || src="$ROOT_DIR/docs/$f"
  [[ -f "$src" ]] && cp -a "$src" "$OUT/docs/$f"
done
# The public README is curated; the development README links to internal
# plans and sessions that are intentionally not published.  In the public
# tree the curated README is already at the root.
if [[ -f "$ROOT_DIR/docs/PUBLIC-README.md" ]]; then
  cp -a "$ROOT_DIR/docs/PUBLIC-README.md" "$OUT/README.md"
else
  cp -a "$ROOT_DIR/README.md" "$OUT/README.md"
fi

# Never ship the upstream Kodi checkout or a submodule pointer.
rm -rf "$OUT/src" "$OUT/.gitmodules"
[[ ! -e "$OUT/src" ]] || die "src/ leaked into the public snapshot"

# Nested checkouts (LibOrbisPkg-src) can carry their own .git directory.
if find "$OUT" -type d -name .git -print -quit | grep -q .; then
  die "nested .git directory leaked into the public snapshot"
fi

# The diagnostic series (canaries, watchers, probes) is development-only;
# the public release carries the release series in port/patches+overlay.
rm -rf "$OUT/port/diag"
[[ ! -e "$OUT/port/diag" ]] || die "port/diag leaked into the public snapshot"

# An add-on's curated shader presets (game.shader.presets) are not part of
# the generic runtime: keep them out of the public snapshot and base PKG.
rm -rf "$OUT/port/shaders"
rm -f "$OUT/scripts/build-crt-shader-addon.sh" \
      "$OUT/scripts/gen-crt-shader-bins.py" \
      "$OUT/scripts/install-crt-shader-addon.sh"

# The public docs index is curated; the development index points to
# sessions and plans that are intentionally not published.
cat > "$OUT/docs/README.md" <<'EOF'
# Kodi PS4 documentation

- [`STATUS.md`](STATUS.md) — public status and packages.
- [`PHILOSOPHY-FODA.md`](PHILOSOPHY-FODA.md) — runtime philosophy and rules.
- [`ADDONS-SUPPORT.md`](ADDONS-SUPPORT.md) — add-on support objective.
- [`PACKAGING-POLICY.md`](PACKAGING-POLICY.md) — package contents and policy.
- [`RELEASE.md`](RELEASE.md) — versioning and publication process.
- [`PS4-WCHAR-ABI.md`](PS4-WCHAR-ABI.md) — `wchar_t` ABI and shim table.

Kodi itself is not part of this snapshot. Clone the official upstream
into `src/kodi` before applying `port/`:

```bash
git clone https://github.com/xbmc/xbmc.git src/kodi
cd src/kodi && git checkout d686683a55d50e576dd282f53fb2bf9914931b38
```
EOF

# Public docs must be self-contained: internal plans, sessions and
# developer-only references are not copied.  Keep the prose, drop links
# whose target is absent from the public tree.
python3 - "$OUT" <<'PY'
import os, re, sys
root = sys.argv[1]
for dp, _, files in os.walk(os.path.join(root, "docs")):
    for name in files:
        if not name.endswith(".md"):
            continue
        path = os.path.join(dp, name)
        text = open(path, encoding="utf-8", errors="ignore").read()
        def repl(match):
            label, target = match.group(1), match.group(2)
            if target.startswith(("http://", "https://", "mailto:", "#")):
                return match.group(0)
            clean = target.split("#", 1)[0]
            if not clean or os.path.exists(os.path.normpath(os.path.join(dp, clean))):
                return match.group(0)
            return label
        updated = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", repl, text)
        if updated != text:
            open(path, "w", encoding="utf-8").write(updated)
PY

# Package privacy: no userdata, playlists, logs, keys or private IPs in
# the code that would be packaged.
if [[ -x "$OUT/scripts/privacy-check.sh" ]]; then
  "$OUT/scripts/privacy-check.sh" "$OUT/port" "$OUT/packaging" \
    || die "privacy-check failed on the public snapshot"
fi

# Public docs must not contain a real console IP/MAC or a user path.
if grep -rInE \
    '192\.168\.[0-9]+\.[0-9]+|10\.[0-9]+\.[0-9]+\.[0-9]+|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]+\.[0-9]+|([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}|/home/[A-Za-z0-9._-]+|/Users/[A-Za-z0-9._-]+' \
    "$OUT" --include='*.md' --include='*.txt' 2>/dev/null >/dev/null; then
  die "private IP/MAC/path found in public documentation"
fi

log "snapshot: $OUT"
log "Kodi source excluded (src/ and .gitmodules are not part of the release)"
log "diagnostic series excluded (port/diag is development-only)"
log "public docs: STATUS, PHILOSOPHY-FODA, ADDONS-SUPPORT, PACKAGING-POLICY, RELEASE, PS4-WCHAR-ABI"
