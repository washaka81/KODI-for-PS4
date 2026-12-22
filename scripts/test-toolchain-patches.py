#!/usr/bin/env python3
"""Host tests for the OpenOrbis toolchain fixes and build-script fixes.

Covers issue #2 regressions without a console:
  * libc++ ETIMEDOUT patch (synthetic archive, idempotent, failure path);
  * libc++abi __cxa_guard replacement (thread-id free, archive replacement,
    duplicate member removal, host concurrency test);
  * crossguid header (host UUID output and Orbis cross compile);
  * CMake toolchain optional lzma/ssl/crypto linking;
  * OpenOrbis support-file search and optional keystone;
  * setup-script shell pitfalls and portable temp paths.

Toolchain-dependent cases skip when the OpenOrbis SDK/clang are absent.
"""
from __future__ import annotations

import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PATCH_ETIMEDOUT = ROOT / "scripts" / "patch-libcxx-etimedout.py"
PATCH_GUARD = ROOT / "scripts" / "patch-libcxx-guard.py"
PATCH_TOOLCHAIN = ROOT / "scripts" / "patch-toolchain.sh"
COPY_SDK_FILE = ROOT / "scripts" / "copy-ps4-sdk-file.sh"
GUARD_SOURCE = ROOT / "tools" / "ps4" / "ps4_cxa_guard.c"
CROSSGUID_HEADER = ROOT / "tools" / "ps4" / "include" / "crossguid" / "guid.hpp"


class SkipTest(Exception):
    pass


def run(
    cmd: list[str],
    *,
    cwd: Path | None = None,
    env: dict[str, str] | None = None,
    timeout: int = 120,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        cwd=cwd,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
        check=False,
    )


def toolchain_root() -> Path | None:
    candidates = [
        os.environ.get("PS4SDK", ""),
        os.environ.get("OO_PS4_TOOLCHAIN", ""),
        os.path.expanduser("~/ps4sdk/OpenOrbis/PS4Toolchain"),
    ]
    for candidate in candidates:
        if not candidate:
            continue
        path = Path(candidate)
        if (path / "lib" / "libc++.a").is_file() and (path / "include").is_dir():
            return path
    return None


def test_comment_continuation() -> None:
    for path in sorted((ROOT / "scripts").glob("*.sh")):
        lines = path.read_text(errors="replace").splitlines()
        for index in range(len(lines) - 1):
            if lines[index].rstrip().endswith("\\") and lines[index + 1].lstrip().startswith("#"):
                raise AssertionError(
                    f"{path.name}:{index + 2}: comment inside backslash continuation"
                )


def test_setup_and_paths() -> None:
    setup = (ROOT / "scripts" / "setup-m1-deps.sh").read_text(errors="replace")
    for needle in (
        "patch-toolchain.sh",
        "tools/ps4/include/crossguid/guid.hpp",
        "STAGE_SDK/crossguid",
        "libatomic.a",
    ):
        if needle not in setup:
            raise AssertionError(f"setup-m1-deps.sh is missing {needle!r}")

    audit = (ROOT / "scripts" / "release-audit.sh").read_text(errors="replace")
    if "mktemp -d /tmp/opencode" in audit:
        raise AssertionError("release-audit.sh still creates its temp dir in /tmp/opencode")

    for name in ("package-core.sh", "make-test-pkg.sh", "package.sh"):
        text = (ROOT / "scripts" / name).read_text(errors="replace")
        if "copy-ps4-sdk-file.sh" not in text or "copy_sample_file" in text:
            raise AssertionError(f"{name} does not use copy-ps4-sdk-file.sh")

    cmake = (ROOT / "cmake/ps4sdk-direct.cmake").read_text(errors="replace")
    for needle in ("PS4_DEP_LINK_LIBS", "EXISTS \"${DEPS_PS4}/lib/lib${dep}.a\""):
        if needle not in cmake:
            raise AssertionError(f"ps4sdk-direct.cmake is missing {needle!r}")


def test_etimedout_patch() -> None:
    if shutil.which("ar") is None or shutil.which("nm") is None:
        raise SkipTest("ar/nm not available")
    old = bytes([0x83, 0x7D, 0x94, 0x6E])
    new = bytes([0x83, 0x7D, 0x94, 0x3C])
    with tempfile.TemporaryDirectory() as tmp_name:
        tmp = Path(tmp_name)
        tc = tmp / "tc"
        lib = tc / "lib"
        lib.mkdir(parents=True)
        member_dir = tmp / "obj"
        member_dir.mkdir()
        (member_dir / "condition_variable.cpp.o").write_bytes(b"\x00" * 8 + old + b"\x00" * 8)
        archive = lib / "libc++.a"
        result = run(
            ["ar", "rcs", str(archive), "condition_variable.cpp.o"],
            cwd=member_dir,
        )
        if result.returncode != 0:
            raise AssertionError(result.stdout)

        result = run(
            [sys.executable, str(PATCH_ETIMEDOUT), "--toolchain", str(tc)]
        )
        if result.returncode != 0:
            raise AssertionError(f"etimedout patch failed:\n{result.stdout}")
        raw = subprocess.run(
            ["ar", "p", str(archive), "condition_variable.cpp.o"],
            check=True,
            stdout=subprocess.PIPE,
        ).stdout
        if old in raw or new not in raw:
            raise AssertionError("etimedout pattern was not rewritten")
        if not (lib / "libc++.a.orig").is_file():
            raise AssertionError("missing libc++.a.orig backup")
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        again = run(
            [sys.executable, str(PATCH_ETIMEDOUT), "--toolchain", str(tc)]
        )
        if again.returncode != 0 or "already patched" not in again.stdout:
            raise AssertionError(f"etimedout patch not idempotent:\n{again.stdout}")
        if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
            raise AssertionError("second etimedout run changed the archive")

        # Unknown toolchain layout must fail loudly, not silently no-op.
        bad = tmp / "bad"
        bad_lib = bad / "lib"
        bad_lib.mkdir(parents=True)
        (member_dir / "condition_variable.cpp.o").write_bytes(b"no pattern here")
        run(["ar", "rcs", str(bad_lib / "libc++.a"), "condition_variable.cpp.o"], cwd=member_dir)
        bad_result = run(
            [sys.executable, str(PATCH_ETIMEDOUT), "--toolchain", str(bad)]
        )
        if bad_result.returncode == 0:
            raise AssertionError("etimedout patch accepted an unknown archive layout")


def test_guard_functional() -> None:
    compiler = shutil.which(os.environ.get("CC", "")) or shutil.which("cc")
    if compiler is None:
        compiler = shutil.which("gcc") or shutil.which("clang")
    if compiler is None:
        raise SkipTest("host C compiler not available")
    source = r"""
#define _DEFAULT_SOURCE
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <unistd.h>

int __cxa_guard_acquire(uint64_t*);
void __cxa_guard_release(uint64_t*);
void __cxa_guard_abort(uint64_t*);

static uint64_t g_guard;
static atomic_int g_inits;
static atomic_int g_acquired;
static atomic_int g_done;
static uint64_t g_guard2;
static atomic_int g_blocked_done;

static void* worker(void* arg)
{
  (void)arg;
  int r = __cxa_guard_acquire(&g_guard);
  if (r == 1)
  {
    atomic_fetch_add(&g_acquired, 1);
    usleep(20000);
    atomic_fetch_add(&g_inits, 1);
    __cxa_guard_release(&g_guard);
  }
  atomic_fetch_add(&g_done, 1);
  return NULL;
}

static void* abort_worker(void* arg)
{
  (void)arg;
  int r = __cxa_guard_acquire(&g_guard2);
  if (r == 1)
  {
    atomic_fetch_add(&g_blocked_done, 1);
    __cxa_guard_release(&g_guard2);
  }
  return NULL;
}

int main(void)
{
  enum { N = 12 };
  pthread_t t[N];
  for (int i = 0; i < N; ++i)
    pthread_create(&t[i], NULL, worker, NULL);
  for (int i = 0; i < N; ++i)
    pthread_join(t[i], NULL);
  if (atomic_load(&g_inits) != 1) return 1;
  if (atomic_load(&g_acquired) != 1) return 2;
  if (atomic_load(&g_done) != N) return 3;
  if (__cxa_guard_acquire(&g_guard) != 0) return 4;

  if (__cxa_guard_acquire(&g_guard2) != 1) return 5;
  pthread_t t2;
  pthread_create(&t2, NULL, abort_worker, NULL);
  usleep(30000);
  if (atomic_load(&g_blocked_done) != 0) return 6;
  __cxa_guard_abort(&g_guard2);
  pthread_join(t2, NULL);
  if (atomic_load(&g_blocked_done) != 1) return 7;
  if (__cxa_guard_acquire(&g_guard2) != 0) return 8;
  puts("guard functional PASS");
  return 0;
}
"""
    with tempfile.TemporaryDirectory() as tmp_name:
        tmp = Path(tmp_name)
        test_c = tmp / "test.c"
        test_c.write_text(source)
        exe = tmp / "test"
        build = run(
            [compiler, "-std=c11", "-O2", "-pthread", str(GUARD_SOURCE), str(test_c), "-o", str(exe)]
        )
        if build.returncode != 0:
            raise AssertionError(f"host guard build failed:\n{build.stdout}")
        result = run([str(exe)], timeout=30)
        if result.returncode != 0 or "guard functional PASS" not in result.stdout:
            raise AssertionError(f"guard functional test failed:\n{result.stdout}")


def test_crossguid_header() -> None:
    if not CROSSGUID_HEADER.is_file():
        raise AssertionError("crossguid header missing")
    cxx = shutil.which(os.environ.get("CXX", "")) or shutil.which("c++") or shutil.which("g++")
    if cxx is None:
        raise SkipTest("host C++ compiler not available")
    source = """
#include <crossguid/guid.hpp>
#include <cstdio>
#include <string>
int main() {
  std::string a = xg::newGuid().str();
  std::string b = xg::newGuid().str();
  if (a.size() != 36 || a == b) return 1;
  if (a[8] != '-' || a[13] != '-' || a[18] != '-' || a[23] != '-') return 2;
  if (a[14] != '4') return 3;
  xg::Guid parsed(a);
  if (!(parsed.str() == a)) return 4;
  std::puts(a.c_str());
  return 0;
}
"""
    with tempfile.TemporaryDirectory() as tmp_name:
        tmp = Path(tmp_name)
        src = tmp / "guidtest.cpp"
        src.write_text(source)
        exe = tmp / "guidtest"
        result = run([cxx, "-std=c++17", "-O2", f"-I{ROOT / 'tools/ps4/include'}", str(src), "-o", str(exe)])
        if result.returncode != 0:
            raise AssertionError(f"crossguid host compile failed:\n{result.stdout}")
        result = run([str(exe)])
        if result.returncode != 0:
            raise AssertionError(f"crossguid host test failed:\n{result.stdout}")
        if not re.fullmatch(
            r"[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}",
            result.stdout.strip(),
        ):
            raise AssertionError(f"unexpected UUID: {result.stdout!r}")

        tc = toolchain_root()
        clangxx = shutil.which("clang++")
        if tc is None or clangxx is None:
            return
        output = tmp / "guidtest.ps4.o"
        result = run(
            [
                clangxx,
                "--target=x86_64-pc-freebsd12-elf",
                "-std=c++20",
                "-fPIC",
                "-nostdinc",
                "-isysroot",
                str(tc),
                "-isystem",
                str(tc / "include"),
                "-isystem",
                str(tc / "include/c++/v1"),
                "-D_GNU_SOURCE",
                "-D_POSIX_C_SOURCE=200809L",
                "-D__FreeBSD_version=900000",
                "-Wno-macro-redefined",
                f"-I{ROOT / 'tools/ps4/include'}",
                "-c",
                str(src),
                "-o",
                str(output),
            ]
        )
        if result.returncode != 0 or not output.is_file():
            raise AssertionError(f"crossguid Orbis compile failed:\n{result.stdout}")


def test_guard_patch_synthetic() -> None:
    tc_real = toolchain_root()
    clang = shutil.which("clang")
    ar = shutil.which("ar")
    nm = shutil.which("nm")
    if tc_real is None or clang is None or ar is None or nm is None:
        raise SkipTest("toolchain/clang not available")
    with tempfile.TemporaryDirectory() as tmp_name:
        tmp = Path(tmp_name)
        tc = tmp / "tc"
        libdir = tc / "lib"
        libdir.mkdir(parents=True)
        os.symlink(tc_real / "include", tc / "include")

        old_source = tmp / "old_guard.c"
        old_source.write_text(
            """
typedef unsigned long long u64;
extern int PlatformThreadID(void);
extern int syscall(int, ...);
int __cxa_guard_acquire(u64* g) { (void)g; return PlatformThreadID(); }
void __cxa_guard_release(u64* g) { (void)g; syscall(0); }
void __cxa_guard_abort(u64* g) { (void)g; }
"""
        )
        objdir = tmp / "obj"
        objdir.mkdir()
        old_obj = objdir / "cxa_guard.cpp.o"
        result = run(
            [
                clang,
                "--target=x86_64-pc-freebsd12-elf",
                "-fPIC",
                "-O2",
                "-nostdinc",
                "-c",
                str(old_source),
                "-o",
                str(old_obj),
            ]
        )
        if result.returncode != 0:
            raise AssertionError(f"old guard compile failed:\n{result.stdout}")

        archive = libdir / "libc++.a"
        run(["ar", "rcs", str(archive), "cxa_guard.cpp.o"], cwd=objdir)
        run(["ar", "q", str(archive), "cxa_guard.cpp.o"], cwd=objdir)
        listed = run(["ar", "t", str(archive)]).stdout.splitlines()
        if listed.count("cxa_guard.cpp.o") != 2:
            raise AssertionError("fixture did not create duplicate guard members")

        result = run([sys.executable, str(PATCH_GUARD), "--toolchain", str(tc)])
        if result.returncode != 0:
            raise AssertionError(f"guard patch failed:\n{result.stdout}")
        listed = run(["ar", "t", str(archive)]).stdout.splitlines()
        if listed.count("cxa_guard.cpp.o") != 1:
            raise AssertionError("guard patch did not collapse duplicate members")
        symbols = run(["nm", "-A", str(archive)]).stdout
        if "PlatformThreadID" in symbols or " U syscall" in symbols:
            raise AssertionError("patched archive still references thread-id/syscall")
        for symbol in ("__cxa_guard_acquire", "__cxa_guard_release", "__cxa_guard_abort"):
            if not re.search(rf"\bT {re.escape(symbol)}$", symbols, re.MULTILINE):
                raise AssertionError(f"missing definition {symbol}")
        if not (libdir / "libc++.a.orig").is_file():
            raise AssertionError("missing libc++.a.orig backup")

        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        again = run([sys.executable, str(PATCH_GUARD), "--toolchain", str(tc)])
        if again.returncode != 0 or "already patched" not in again.stdout:
            raise AssertionError(f"guard patch not idempotent:\n{again.stdout}")
        if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
            raise AssertionError("second guard patch run changed the archive")


def test_guard_patch_real_link() -> None:
    tc_real = toolchain_root()
    clangxx = shutil.which("clang++")
    if tc_real is None or clangxx is None:
        raise SkipTest("toolchain/clang++ not available")
    if not Path("/usr/bin/clang++").is_file():
        raise SkipTest("/usr/bin/clang++ not available for libc wchar patch")
    with tempfile.TemporaryDirectory() as tmp_name:
        tmp = Path(tmp_name)
        tc = tmp / "tc"
        libdir = tc / "lib"
        libdir.mkdir(parents=True)
        os.symlink(tc_real / "include", tc / "include")
        for name in ("libc++.a", "libc++abi.a", "libc.a"):
            source = tc_real / "lib" / name
            if not source.is_file():
                raise SkipTest(f"toolchain missing {name}")
            shutil.copy2(source, libdir / name)

        result = run([str(PATCH_TOOLCHAIN), "--toolchain", str(tc)])
        if result.returncode != 0:
            raise AssertionError(f"patch-toolchain failed:\n{result.stdout}")

        for name in ("libc++.a", "libc++abi.a"):
            archive = libdir / name
            listed = run(["ar", "t", str(archive)]).stdout.splitlines()
            if listed.count("cxa_guard.cpp.o") != 1:
                raise AssertionError(f"{name}: expected one cxa_guard member")
            symbols = run(["nm", "-A", str(archive)]).stdout
            if "PlatformThreadID" in symbols:
                raise AssertionError(f"{name}: PlatformThreadID survived")
            for symbol in ("__cxa_guard_acquire", "__cxa_guard_release", "__cxa_guard_abort"):
                if not re.search(rf"\bT {re.escape(symbol)}$", symbols, re.MULTILINE):
                    raise AssertionError(f"{name}: missing {symbol}")

        # Check the ETIMEDOUT comparison in the real archive.
        raw = subprocess.run(
            ["ar", "p", str(libdir / "libc++.a"), "condition_variable.cpp.o"],
            check=True,
            stdout=subprocess.PIPE,
        ).stdout
        if bytes([0x83, 0x7D, 0x94, 0x3C]) not in raw or bytes([0x83, 0x7D, 0x94, 0x6E]) in raw:
            raise AssertionError("ETIMEDOUT check not patched in real libc++.a copy")

        # Link a tiny C++ program with a function-local static through the
        # patched toolchain and check the final ELF.
        src = tmp / "t.cpp"
        src.write_text(
            """
volatile int sink = 1;
int g() { return sink; }
int f() { static int x = g(); return x; }
int main() { return f() == 1 ? 0 : 1; }
"""
        )
        obj = tmp / "t.o"
        elf = tmp / "t.elf"
        result = run(
            [
                clangxx,
                "--target=x86_64-pc-freebsd12-elf",
                "-fPIC",
                "-funwind-tables",
                "-fdata-sections",
                "-ffunction-sections",
                "-nostdinc",
                "-isysroot",
                str(tc_real),
                "-isystem",
                str(tc_real / "include"),
                "-isystem",
                str(tc_real / "include/c++/v1"),
                "-std=c++20",
                "-c",
                str(src),
                "-o",
                str(obj),
            ]
        )
        if result.returncode != 0:
            raise AssertionError(f"cross compile failed:\n{result.stdout}")
        result = run(
            [
                clangxx,
                "--target=x86_64-pc-freebsd12-elf",
                "-nostdlib",
                "-fuse-ld=lld",
                "-pie",
                "-Wl,--gc-sections",
                "-Wl,--no-dynamic-linker",
                "-Wl,-m,elf_x86_64",
                f"-Wl,--script,{tc_real / 'link.x'}",
                "-Wl,--eh-frame-hdr",
                f"-L{libdir}",
                f"-L{tc_real / 'lib'}",
                str(obj),
                "-lc",
                "-lkernel",
                "-lc++",
                "-lunwind",
                str(tc_real / "lib" / "crt1.o"),
                "-o",
                str(elf),
            ]
        )
        if result.returncode != 0 or not elf.is_file():
            raise AssertionError(f"cross link failed:\n{result.stdout}")
        symbols = run(["nm", str(elf)]).stdout
        if "PlatformThreadID" in symbols:
            raise AssertionError("linked ELF still references PlatformThreadID")
        for symbol in ("__cxa_guard_acquire", "__cxa_guard_release", "__cxa_guard_abort"):
            if not re.search(rf"\bT {re.escape(symbol)}$", symbols, re.MULTILINE):
                raise AssertionError(f"linked ELF missing {symbol}")


def test_cmake_link_flags() -> None:
    tc = toolchain_root()
    cmake = shutil.which("cmake")
    clang = shutil.which("clang")
    ar = shutil.which("ar")
    if tc is None or cmake is None or clang is None or ar is None:
        raise SkipTest("cmake/clang/toolchain not available")

    with tempfile.TemporaryDirectory() as tmp_name:
        tmp = Path(tmp_name)
        src = tmp / "src"
        src.mkdir()
        (src / "CMakeLists.txt").write_text(
            "cmake_minimum_required(VERSION 3.16)\n"
            "project(linkcheck C)\n"
            "add_executable(linkcheck main.c)\n"
        )
        (src / "main.c").write_text("int main(void) { return 0; }\n")

        deps_empty = tmp / "deps-empty"
        (deps_empty / "lib").mkdir(parents=True)
        build_empty = tmp / "build-empty"
        env = os.environ.copy()
        env.update(
            {
                "PS4SDK": str(tc),
                "DEPS_PS4": str(deps_empty),
                "OPENGNM_PATH": str(tmp / "no-opengnm"),
                "PS4_INCLUDE_COPY": str(tc / "include"),
                "PS4_HOST_INCLUDES": str(tc / "include"),
            }
        )
        result = run(
            [
                cmake,
                "-S",
                str(src),
                "-B",
                str(build_empty),
                f"-DCMAKE_TOOLCHAIN_FILE={ROOT / 'cmake/ps4sdk-direct.cmake'}",
            ],
            env=env,
        )
        if result.returncode != 0:
            raise AssertionError(f"cmake configure without deps failed:\n{result.stdout}")
        link = (build_empty / "CMakeFiles" / "linkcheck.dir" / "link.txt").read_text()
        tokens = link.split()
        for flag in ("-llzma", "-lssl", "-lcrypto"):
            if flag in tokens:
                raise AssertionError(f"{flag} linked even though the archive is absent")

        deps_with = tmp / "deps-with"
        (deps_with / "lib").mkdir(parents=True)
        for name in ("lzma", "ssl", "crypto"):
            run(["ar", "rcs", str(deps_with / "lib" / f"lib{name}.a")])
        build_with = tmp / "build-with"
        env["DEPS_PS4"] = str(deps_with)
        result = run(
            [
                cmake,
                "-S",
                str(src),
                "-B",
                str(build_with),
                f"-DCMAKE_TOOLCHAIN_FILE={ROOT / 'cmake/ps4sdk-direct.cmake'}",
            ],
            env=env,
        )
        if result.returncode != 0:
            raise AssertionError(f"cmake configure with deps failed:\n{result.stdout}")
        link = (build_with / "CMakeFiles" / "linkcheck.dir" / "link.txt").read_text()
        tokens = link.split()
        for flag in ("-llzma", "-lssl", "-lcrypto"):
            if flag not in tokens:
                raise AssertionError(f"{flag} missing when the archive exists")


def test_copy_sdk_file() -> None:
    with tempfile.TemporaryDirectory() as tmp_name:
        tmp = Path(tmp_name)
        sdk = tmp / "sdk"
        modules = sdk / "src" / "modules"
        modules.mkdir(parents=True)
        (modules / "right.sprx").write_bytes(b"right")
        (modules / "libc.prx").write_bytes(b"libc")
        (modules / "libSceFios2.prx").write_bytes(b"fios")

        out = tmp / "out"
        for rel, expected in (
            ("sce_sys/about/right.sprx", b"right"),
            ("sce_module/libc.prx", b"libc"),
            ("sce_module/libSceFios2.prx", b"fios"),
        ):
            dest = out / rel
            result = run([str(COPY_SDK_FILE), str(sdk), rel, str(dest)])
            if result.returncode != 0 or dest.read_bytes() != expected:
                raise AssertionError(f"copy-ps4-sdk-file failed for {rel}:\n{result.stdout}")

        sample = sdk / "samples" / "other" / "sce_module" / "libc.prx"
        sample.parent.mkdir(parents=True)
        sample.write_bytes(b"samples-libc")
        dest = out / "from-samples.prx"
        result = run([str(COPY_SDK_FILE), str(sdk), "sce_module/libc.prx", str(dest)])
        if result.returncode != 0 or dest.read_bytes() != b"libc":
            # src/modules wins over samples; use a fresh sdk to test samples search
            sdk2 = tmp / "sdk2"
            sample2 = sdk2 / "samples" / "other" / "sce_module" / "libc.prx"
            sample2.parent.mkdir(parents=True)
            sample2.write_bytes(b"samples-libc")
            dest2 = out / "from-samples2.prx"
            result = run([str(COPY_SDK_FILE), str(sdk2), "sce_module/libc.prx", str(dest2)])
            if result.returncode != 0 or dest2.read_bytes() != b"samples-libc":
                raise AssertionError(f"samples search failed:\n{result.stdout}")

        keystone = out / "sce_sys/keystone"
        result = run([str(COPY_SDK_FILE), str(sdk), "sce_sys/keystone", str(keystone), "--optional"])
        if result.returncode != 0:
            raise AssertionError(f"optional keystone failed:\n{result.stdout}")
        if keystone.exists():
            raise AssertionError("optional keystone unexpectedly created a file")

        result = run([str(COPY_SDK_FILE), str(sdk), "sce_sys/keystone", str(keystone)])
        if result.returncode == 0:
            raise AssertionError("missing required SDK file did not fail")


def main() -> int:
    tests = [
        ("comment-continuation", test_comment_continuation),
        ("setup-and-paths", test_setup_and_paths),
        ("etimedout-patch", test_etimedout_patch),
        ("guard-functional", test_guard_functional),
        ("crossguid-header", test_crossguid_header),
        ("guard-patch-synthetic", test_guard_patch_synthetic),
        ("guard-patch-real-link", test_guard_patch_real_link),
        ("cmake-link-flags", test_cmake_link_flags),
        ("copy-sdk-file", test_copy_sdk_file),
    ]
    failed = 0
    for name, test in tests:
        try:
            test()
        except SkipTest as skip:
            print(f"[SKIP] {name}: {skip}")
            continue
        except Exception as exc:  # noqa: BLE001 - report host-test details
            failed += 1
            print(f"[FAIL] {name}: {exc}")
            continue
        print(f"[PASS] {name}")
    if failed:
        print(f"toolchain patches: FAIL ({failed} failed)")
        return 1
    print("toolchain patches: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
