#!/usr/bin/env python3
"""Host-side runtime contracts for the Kodi PS4 port.

These checks are intentionally source-level: they catch regressions that do
not need the Orbis toolchain or a console.  They complement test-thread-budget
and the package contract.

Contracts:
  * font atlas: every text layout preloads all lines before Begin, and the
    GLES atlas rescales V when it grows; no skin-specific reference;
  * runtime agnosticism: platform/font code has no skin, provider or bundled
    add-on names, no playlist paths, and the PVR built-in defaults to OFF;
  * built-in add-ons: CAddonDll resolves the declarative registry instead of
    branching on a hardcoded id.

In the host CI job `src/kodi` may be an uninitialised submodule; use
`--require-kodi` in the port job, where the series has been applied.
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GUILIB = ROOT / "src/kodi/xbmc/guilib"
PS4 = ROOT / "src/kodi/xbmc/platform/ps4"
OVERLAY_PS4 = ROOT / "port/overlay/xbmc/platform/ps4"
DLL_H = ROOT / "src/kodi/xbmc/addons/binary-addons/DllAddon.h"
DLL_CPP = ROOT / "src/kodi/xbmc/addons/binary-addons/AddonDll.cpp"
CMAKELISTS = ROOT / "src/kodi/CMakeLists.txt"
PERIPHERAL_BUS = ROOT / "src/kodi/xbmc/peripherals/bus/virtual/PeripheralBusApplication.cpp"
OVERLAY_VIDEO_TRACE = ROOT / "port/overlay/xbmc/cores/VideoPlayer/PS4VideoTrace.h"

FONT_FILES = [
    GUILIB / "GUIFont.h",
    GUILIB / "GUIFont.cpp",
    GUILIB / "GUIFontTTF.h",
    GUILIB / "GUIFontTTF.cpp",
    GUILIB / "GUIFontTTFGLES.h",
    GUILIB / "GUIFontTTFGLES.cpp",
    GUILIB / "GUITextLayout.h",
    GUILIB / "GUITextLayout.cpp",
]

# Names that would make the shared runtime depend on one skin, provider or
# packaged add-on.  Generic Kodi concepts (PVR, EPG, add-on ids starting with
# pvr.) are allowed; the exact provider/add-on names are not.
FORBIDDEN_CODE_PATTERNS = [
    r"skin\.",
    r"plugin\.video\.",
    r"plugin\.program\.",
    r"service\.ps4\.",
    r"pvr\.iptvsimple",
    r"pvr\.prxtest",
    r"\bm3u8?\b",
    r"\bgame\.libretro\b",
    r"\bgame\.shader\.presets\b",
    r"\bperipheral\.joystick\b",
    r"\binputstream\.adaptive\b",
    r"\bscript\.ps4\.",
    r"\bservice\.xbmc\.",
    r"\brepository\.xbmc\.org\b",
    r"\bskin\.estuary\b",
    r"\bgame\.controller\.",
    r"\bmetadata\.",
    r"\baudioencoder\.",
    r"\baudiodecoder\.",
    r"\bvisualization\.",
    r"\bscreensaver\.",
    r"\bweather\.",
    r"\bresource\.images\.",
    r"\b(?:192\.168|10\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01]))\.\d{1,3}\.\d{1,3}\b",
    r"\b(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\b",
]


def fail(message: str) -> None:
    print(f"[FAIL] {message}")
    raise SystemExit(1)


def ok(message: str) -> None:
    print(f"[PASS] {message}")


def skip(message: str) -> None:
    print(f"[SKIP] {message}")


def text(path: Path) -> str:
    try:
        return path.read_text(errors="replace")
    except OSError as exc:
        fail(f"cannot read {path}: {exc}")


def require(path: Path, needle: str, label: str) -> None:
    if needle not in text(path):
        fail(f"{label}: missing {needle!r} in {path.relative_to(ROOT)}")
    ok(label)


def kodi_available() -> bool:
    return (GUILIB / "GUIFontTTF.cpp").is_file() and DLL_H.is_file() and CMAKELISTS.is_file()


def font_contract() -> None:
    for path in FONT_FILES:
        if not path.is_file():
            fail(f"font contract: missing {path.relative_to(ROOT)}")

    require(GUILIB / "GUIFontTTF.h", "PreloadText", "font contract: PreloadText declaration")
    require(
        GUILIB / "GUIFontTTF.cpp",
        "CGUIFontTTF::PreloadText",
        "font contract: PreloadText definition",
    )
    require(GUILIB / "GUIFont.h", "PreloadText", "font contract: CGUIFont wrapper")
    require(GUILIB / "GUIFont.cpp", "CGUIFont::PreloadText", "font contract: wrapper definition")

    layout = text(GUILIB / "GUITextLayout.cpp")
    if layout.count("PreloadText") < 4:
        fail("font contract: text layout must preload main and border fonts in all render paths")
    ok("font contract: multiline preload in all layout render paths")

    if "m_preloadPending" not in text(GUILIB / "GUITextLayout.h"):
        fail("font contract: m_preloadPending is not declared")
    if layout.count("m_preloadPending") < 4:
        fail("font contract: m_preloadPending is not set and checked per layout")
    ok("font contract: preload runs once per text/font/layout change")

    atlas = text(GUILIB / "GUIFontTTFGLES.cpp")
    for needle in ("oldScaleY", "ratio", "m_tempVertices", "m_vertex", "m_textureScaleY"):
        if needle not in atlas:
            fail(f"font contract: atlas rescale is missing {needle!r}")
    if "newHeight < 512" not in atlas or "newHeight = 512" not in atlas:
        fail("font contract: generic 512-row initial atlas is missing")
    ok("font contract: atlas grows before Begin and rescales current-line V")

    for path in FONT_FILES:
        data = text(path)
        if "Estuary" in data or "estuary" in data:
            fail(f"font contract: skin-specific name in {path.relative_to(ROOT)}")
    ok("font contract: no skin-specific font branch")


def source_agnostic_contract() -> None:
    files = sorted(PS4.glob("*.cpp")) + sorted(PS4.glob("*.h")) + FONT_FILES
    if OVERLAY_PS4.is_dir():
        files += sorted(OVERLAY_PS4.glob("*.cpp")) + sorted(OVERLAY_PS4.glob("*.h"))
    for extra in (PERIPHERAL_BUS, OVERLAY_VIDEO_TRACE):
        if extra.is_file():
            files.append(extra)
    for path in sorted(set(files)):
        if not path.is_file():
            continue
        data = text(path)
        for pattern in FORBIDDEN_CODE_PATTERNS:
            if re.search(pattern, data, re.IGNORECASE):
                fail(f"runtime agnosticism: {pattern!r} in {path.relative_to(ROOT)}")
    ok("runtime agnosticism: no skin/provider/bundled-add-on names in runtime code")

    cmake = text(CMAKELISTS)
    if 'CORE_PLATFORM_NAME STREQUAL "ps4" AND PS4_BUILTIN_PVR' not in cmake:
        fail("runtime agnosticism: PVR built-in link is not behind PS4_BUILTIN_PVR")
    ok("runtime agnosticism: PVR link is a package option, not unconditional")

    dll_h = text(DLL_H)
    dll_cpp = text(DLL_CPP)
    if "FindBuiltinAddon" not in dll_h or "FindBuiltinAddon" not in dll_cpp:
        fail("built-in registry: FindBuiltinAddon is not used by AddonDll")
    if re.search(r'ID\(\)\s*==\s*"pvr\.', dll_cpp):
        fail("built-in registry: AddonDll branches on a hardcoded add-on id")
    ok("built-in registry: declarative lookup, no per-add-on branch")


def script_contract() -> None:
    package_port = text(ROOT / "scripts/package-port.sh")
    if 'PVR_BUILTIN="${PS4_BUILTIN_PVR:-OFF}"' not in package_port:
        fail("runtime agnosticism: PS4_BUILTIN_PVR default is not OFF")
    ok("runtime agnosticism: PVR built-in defaults to OFF")

    package_core = text(ROOT / "scripts/package-core.sh")
    if "check-package-contract.py" not in package_core:
        fail("package contract: package-core.sh does not run the contract gate")
    ok("package contract: staged package is checked before packaging")


def diagnostics_contract() -> None:
    kstate = PS4 / "PS4KState.cpp"
    if not kstate.is_file():
        fail("kernel thread-state: PS4KState.cpp is missing")
    data = text(kstate)
    for needle in (
        "kern.proc.all",
        "{1 /* CTL_KERN */, 14 /* KERN_PROC */, 0 /* KERN_PROC_ALL */}",
        "202 /* SYS___sysctl */",
        "RawSysctl",
        "setc %1",
        "/data/kodi-ps4/thread-dump",
        "/data/kodi-ps4/thread-state.log",
        "pthread_getthreadid_np",
        "unconfirmed",
        "layout holds",
        "StartKernelStateWatcher",
    ):
        if needle not in data:
            fail(f"kernel thread-state: missing {needle!r}")
    ok("kernel thread-state: kern.proc.all dump with layout self-check")

    runtime = text(PS4 / "PS4Runtime.cpp")
    if "StartKernelStateWatcher();" not in runtime:
        fail("kernel thread-state: the watcher is not started from PS4RuntimeStart")
    ok("kernel thread-state: independent watcher thread, not the TTY worker or canary")

    if "PS4KState.cpp" not in text(PS4 / "CMakeLists.txt"):
        fail("kernel thread-state: PS4KState.cpp is not in the platform CMakeLists")
    ok("kernel thread-state: compiled into the platform library")

    script = ROOT / "scripts/console-thread-state.sh"
    if not script.is_file() or not script.stat().st_mode & 0o111:
        fail("kernel thread-state: console-thread-state.sh is missing or not executable")
    collect = text(ROOT / "scripts/collect-diag.sh")
    if "thread-state.log" not in collect:
        fail("kernel thread-state: collect-diag.sh does not fetch thread-state.log")
    conformance = text(ROOT / "scripts/runtime-conformance.py")
    if '"thread-state"' not in conformance:
        fail("kernel thread-state: runtime-conformance has no thread-state check")
    ok("kernel thread-state: console script, diag bundle and conformance check")


def python_cache_contract() -> None:
    platform = text(PS4 / "PlatformFreebsd.cpp")
    if "python-no-pyc" not in platform or "PS4_NO_PYC" not in platform:
        fail("python cache: missing the no-bytecode fallback")
    if 'setenv("PYTHONDONTWRITEBYTECODE", "1", 1)' in platform and "noPyc" not in platform:
        fail("python cache: bytecode is disabled unconditionally")
    ok("python cache: bytecode on by default with a marker fallback")

    xbp = text(ROOT / "src/kodi/xbmc/interfaces/python/XBPython.cpp")
    if "python-libc-malloc" not in xbp or "raw_allocator" not in xbp:
        fail("python cache: allocator diagnostic switch is missing")
    ok("python cache: allocator switch and logging present")



def thread_priority_contract() -> None:
    path = ROOT / "src/kodi/xbmc/platform/posix/threads/ThreadImplPosix.cpp"
    data = text(path)
    for needle in ("scePthreadSetprio", "scePthreadGetprio", "no-thread-priority",
                   "PS4_NO_THREAD_PRIORITY", "requested={} actual={}"):
        if needle not in data:
            fail(f"thread priority: missing {needle!r}")
    ok("thread priority: Orbis priorities mapped with a runtime fallback")


def perf_probe_contract() -> None:
    checks = [
        (ROOT / "src/kodi/xbmc/application/Application.cpp", "PS4PerfScope perfFrame"),
        (ROOT / "src/kodi/xbmc/interfaces/python/PythonInvoker.cpp", "PS4_PERF_PYTHON"),
        (ROOT / "src/kodi/xbmc/guilib/TextureGLES.cpp", "PS4_PERF_TEXTURE"),
        (PS4 / "PS4KState.cpp", "/data/kodi-ps4/perf-dump"),
    ]
    for path, needle in checks:
        if needle not in text(path):
            fail(f"perf probes: missing {needle!r} in {path.relative_to(ROOT)}")
    ok("perf probes: frame, Python and texture slots are wired")

    script = ROOT / "scripts/console-perf.sh"
    if not script.is_file() or not script.stat().st_mode & 0o111:
        fail("perf probes: console-perf.sh is missing or not executable")
    conformance = text(ROOT / "scripts/runtime-conformance.py")
    if '"perf-probes"' not in conformance:
        fail("perf probes: runtime-conformance has no perf-probes check")
    ok("perf probes: console dump and conformance check")

    kstate = text(PS4 / "PS4KState.cpp")
    if "/data/kodi-ps4/sleep-test" not in kstate:
        fail("sleep test: PS4KState has no native sleep-test marker")
    sleep_script = ROOT / "scripts/console-sleep-test.sh"
    if not sleep_script.is_file() or not sleep_script.stat().st_mode & 0o111:
        fail("sleep test: console-sleep-test.sh is missing or not executable")
    ok("sleep test: native marker and console script")


def sendfile_contract() -> None:
    path = PS4 / "PS4Sendfile.cpp"
    data = text(path)
    for needle in ("__wrap_sendfile", "fstatfs", "exfatfs", "pfsmnt", "pread", "send(",
                   "sendfile-trace", "sendfile-force-buffered"):
        if needle not in data:
            fail(f"sendfile contract: missing {needle!r}")
    ok("sendfile contract: unsafe console mounts fall back to buffered I/O")
    cmake = text(ROOT / "src/kodi/CMakeLists.txt")
    if "--wrap=sendfile" not in cmake:
        fail("sendfile contract: the linker does not wrap sendfile")
    ok("sendfile contract: linker wrapper enabled")


def time_contract() -> None:
    platform = text(PS4 / "PlatformFreebsd.cpp")
    for needle in ("__wrap_clock_nanosleep", "TIMER_ABSTIME", "__real_clock_nanosleep"):
        if needle not in platform:
            fail(f"time contract: missing {needle!r}")
    ok("time contract: absolute monotonic deadlines are converted to relative sleeps")
    cmake = text(ROOT / "src/kodi/CMakeLists.txt")
    if "--wrap=clock_nanosleep" not in cmake:
        fail("time contract: the linker does not wrap clock_nanosleep")
    ok("time contract: linker wrapper enabled")

def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--require-kodi",
        action="store_true",
        help="fail instead of skipping when src/kodi is not initialised",
    )
    args = parser.parse_args()

    if kodi_available():
        font_contract()
        source_agnostic_contract()
        diagnostics_contract()
        python_cache_contract()
        thread_priority_contract()
        perf_probe_contract()
        sendfile_contract()
        time_contract()
    elif args.require_kodi:
        fail("src/kodi is not initialised; run the port job before this contract")
    else:
        skip("source contracts: src/kodi not initialised (port CI runs them)")

    script_contract()
    print("runtime contracts: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
