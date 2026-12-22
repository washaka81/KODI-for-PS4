#!/usr/bin/env bash
#
# test-release-paths.sh — host self-test for patch-release-paths.py.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CC="${CC:-gcc}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/release-paths.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

cat >"$WORK/main.c" <<'C'
#include <stdio.h>
static const char* host = "/home/test/proyectos/kodips4/src/kodi/example.cpp";
static const char* special = "special://home/addons";
int main(void)
{
  puts(host);
  puts(special);
  return host[0] == '\0' || special[0] == '\0';
}
C

"$CC" -O0 "$WORK/main.c" -o "$WORK/main"

if "$REPO_ROOT/scripts/patch-release-paths.py" "$WORK/main" --check >/dev/null; then
  echo "release-paths: --check did not detect a host path" >&2
  exit 1
fi

"$REPO_ROOT/scripts/patch-release-paths.py" "$WORK/main" >/dev/null
"$REPO_ROOT/scripts/patch-release-paths.py" "$WORK/main" --check >/dev/null

if strings "$WORK/main" | grep -Eq '(^|[^/])/home/'; then
  echo "release-paths: host path still present" >&2
  exit 1
fi
if ! strings "$WORK/main" | grep -q 'special://home/addons'; then
  echo "release-paths: special://home was corrupted" >&2
  exit 1
fi

"$WORK/main" >/dev/null
echo "release-paths: PASS"
