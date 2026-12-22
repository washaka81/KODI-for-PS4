#!/usr/bin/env python3
"""Patch the OpenOrbis libc++/libc++abi __cxa_guard_* implementations.

The prebuilt archives implement __cxa_guard_acquire/release/abort with a
global static guard that identifies the initializing thread through
PlatformThreadID().  That helper issues the Linux gettid syscall; on Orbis it
does not return a per-thread id, so two threads racing the same function-local
static are treated as recursive initialization and the process aborts in
__cxa_guard_acquire().

This script replaces the archive member that defines __cxa_guard_acquire in
every static C++ archive of the toolchain with a build of
tools/ps4/ps4_cxa_guard.c.  That implementation uses the Itanium ABI guard
bytes and one process-wide pthread mutex/condition variable, with no thread id
dependency.  It is idempotent and keeps a one-time <archive>.orig backup.

Usage: ./scripts/patch-libcxx-guard.py [--toolchain DIR] [--compiler CLANG]
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
SOURCE = REPO_ROOT / "tools" / "ps4" / "ps4_cxa_guard.c"
GUARD_SYMBOLS = (
    "__cxa_guard_acquire",
    "__cxa_guard_release",
    "__cxa_guard_abort",
)


def run(cmd: list[str], cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        cwd=tempfile.gettempdir() if cwd is None else cwd,
        check=False,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
    )


def nm_lines(path: Path) -> list[str]:
    result = run(["nm", "-A", "--defined-only", str(path)])
    if result.returncode != 0 and "no symbols" not in result.stdout:
        print(f"ERROR: nm failed for {path}: {result.stdout}", file=sys.stderr)
        raise SystemExit(1)
    return result.stdout.splitlines()


def guard_members(archive: Path) -> list[str]:
    members: list[str] = []
    for line in nm_lines(archive):
        parts = line.split(":", 2)
        if len(parts) != 3:
            continue
        _, member, rest = parts
        fields = rest.split()
        if len(fields) < 3:
            continue
        symbol = fields[-1]
        kind = fields[-2]
        if symbol == "__cxa_guard_acquire" and kind in ("T", "t", "W", "w"):
            if member not in members:
                members.append(member)
    return members


def inspect_object(data: bytes, path: Path) -> tuple[set[str], bool, bool]:
    path.write_bytes(data)
    result = run(["nm", str(path)])
    if result.returncode != 0 and "no symbols" not in result.stdout:
        print(f"ERROR: nm failed for {path}: {result.stdout}", file=sys.stderr)
        raise SystemExit(1)
    defined: set[str] = set()
    has_platform_thread = b"PlatformThreadID" in data
    has_syscall = False
    for line in result.stdout.splitlines():
        fields = line.split()
        if not fields:
            continue
        if len(fields) >= 2 and fields[-2] == "U" and fields[-1] == "syscall":
            has_syscall = True
        if "PlatformThreadID" in line:
            has_platform_thread = True
        if len(fields) >= 3:
            symbol = fields[-1]
            kind = fields[-2]
            if symbol in GUARD_SYMBOLS and kind in ("T", "W"):
                defined.add(symbol)
    return defined, has_platform_thread, has_syscall


def compile_replacement(toolchain: Path, compiler: str, output: Path) -> None:
    include = toolchain / "include"
    cmd = [
        compiler,
        "--target=x86_64-pc-freebsd12-elf",
        "-fPIC",
        "-O2",
        "-fno-stack-protector",
        "-nostdinc",
        "-isysroot",
        str(toolchain),
        "-isystem",
        str(include),
        "-isystem",
        str(include / "c++" / "v1"),
        "-c",
        str(SOURCE),
        "-o",
        str(output),
    ]
    result = run(cmd)
    if result.returncode != 0:
        print("ERROR: failed to compile ps4_cxa_guard.c:\n" + result.stdout, file=sys.stderr)
        raise SystemExit(1)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument(
        "--toolchain",
        default=os.environ.get(
            "OO_PS4_TOOLCHAIN", os.path.expanduser("~/ps4sdk/OpenOrbis/PS4Toolchain")
        ),
    )
    ap.add_argument("--compiler", default=os.environ.get("CLANG", "clang"))
    args = ap.parse_args()

    toolchain = Path(args.toolchain).expanduser().resolve()
    libdir = toolchain / "lib"
    if not libdir.is_dir():
        print(f"ERROR: {libdir} not found", file=sys.stderr)
        return 1
    if not SOURCE.is_file():
        print(f"ERROR: {SOURCE} not found", file=sys.stderr)
        return 1

    archives = sorted(libdir.glob("*.a"))
    for archive in archives:
        members = guard_members(archive)
        if not members:
            continue
        changed = False
        for member in members:
            raw = subprocess.run(
                ["ar", "p", str(archive), member],
                check=True,
                stdout=subprocess.PIPE,
            ).stdout
            listing = run(["ar", "t", str(archive)])
            if listing.returncode != 0:
                print(
                    f"ERROR: ar t failed for {archive}: {listing.stdout}",
                    file=sys.stderr,
                )
                return 1
            occurrences = listing.stdout.splitlines().count(member)
            with tempfile.TemporaryDirectory() as tmp:
                temp = Path(tmp)
                probe = temp / "probe.o"
                defined, has_platform, has_syscall = inspect_object(raw, probe)
                if (
                    defined == set(GUARD_SYMBOLS)
                    and not has_platform
                    and not has_syscall
                    and occurrences == 1
                ):
                    continue

                if "/" in member or member in (".", ".."):
                    print(f"ERROR: unexpected archive member name {member!r}", file=sys.stderr)
                    return 1
                obj = temp / member
                compile_replacement(toolchain, args.compiler, obj)

                backup = Path(str(archive) + ".orig")
                if not backup.exists():
                    shutil.copy2(archive, backup)
                    print(f"backup: {backup}")

                # Keep the archive free of old copies: libc++.a can contain
                # the member twice, so delete every occurrence before adding
                # the patched object.  ar r only replaces one copy by name.
                while True:
                    listing = run(["ar", "t", str(archive)])
                    if listing.returncode != 0:
                        print(
                            f"ERROR: ar t failed for {archive}: {listing.stdout}",
                            file=sys.stderr,
                        )
                        return 1
                    if member not in listing.stdout.splitlines():
                        break
                    delete = run(["ar", "d", str(archive), member])
                    if delete.returncode != 0:
                        print(
                            f"ERROR: ar d failed for {archive}: {delete.stdout}",
                            file=sys.stderr,
                        )
                        return 1
                insert = run(["ar", "r", str(archive), member], cwd=temp)
                if insert.returncode != 0:
                    print(
                        f"ERROR: ar r failed for {archive}: {insert.stdout}",
                        file=sys.stderr,
                    )
                    return 1
                if shutil.which("ranlib") is not None:
                    run(["ranlib", str(archive)])

                # Verify the replaced member before moving on.
                new_raw = subprocess.run(
                    ["ar", "p", str(archive), member],
                    check=True,
                    stdout=subprocess.PIPE,
                ).stdout
                new_defined, new_platform, new_syscall = inspect_object(
                    new_raw, temp / "verify.o"
                )
                if (
                    new_defined != set(GUARD_SYMBOLS)
                    or new_platform
                    or new_syscall
                ):
                    print(
                        f"ERROR: verification failed for {archive}:{member} "
                        f"(defined={sorted(new_defined)}, "
                        f"PlatformThreadID={new_platform}, syscall={new_syscall})",
                        file=sys.stderr,
                    )
                    return 1
                count = run(["ar", "t", str(archive)]).stdout.splitlines().count(member)
                if count != 1:
                    print(
                        f"ERROR: {archive.name} still has {count} copies of {member}",
                        file=sys.stderr,
                    )
                    return 1
                print(f"patched {archive.name}:{member} (thread-id free guard)")
                changed = True
        leftover = [
            line for line in run(["nm", "-A", str(archive)]).stdout.splitlines()
            if "PlatformThreadID" in line
        ]
        if leftover:
            print(
                f"ERROR: {archive.name} still references PlatformThreadID:\n"
                + "\n".join(leftover[:5]),
                file=sys.stderr,
            )
            return 1
        if not changed:
            print(f"{archive.name}: cxa_guard already patched")

    return 0


if __name__ == "__main__":
    sys.exit(main())
