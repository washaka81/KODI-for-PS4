#!/usr/bin/env bash
#
# test-host.sh — run the host-only contract tests without the Orbis toolchain.
#
# These tests cover the standalone runtime pieces (RAM heap, owner ledger,
# thread budget) and the crash-log parser.  They are the local gate before a
# console build; they do not replace runtime-conformance or a console test.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

run() {
  local name="$1"
  shift
  printf '\033[1;36m[test]\033[0m %s\n' "$name"
  "$@"
}

run "ram-heap" ./scripts/test-ram-heap.sh
run "owner-registry" ./scripts/test-owner-registry.sh
run "crash-summary" ./scripts/test-crash-summary.sh
run "thread-budget" ./scripts/test-thread-budget.sh
run "runtime-contracts" python3 ./scripts/test-runtime-contracts.py
run "socket-flags" python3 ./scripts/check-ps4-socket-flags.py
run "sendfile-hdtr" ./scripts/test-sendfile-hdtr.sh
run "module-inspect" ./scripts/test-module-inspect.sh
run "procfs" ./scripts/test-procfs.sh
run "addon-shim" ./scripts/test-ps4-addon-shim.sh
run "journal" ./scripts/test-ps4-journal.sh
run "sqlite-vfs" ./scripts/test-sqlite-vfs.sh
run "self-symbols" ./scripts/test-self-symbols.sh
run "tls-timeline" python3 ./scripts/test-ps4-tls-timeline.py
run "ucontext-align" python3 ./scripts/test-ps4-ucontext-align.py
run "symbolize" python3 ./scripts/test-ps4-symbolize.py
run "ps4debug-ng-protocol" python3 ./scripts/test-ps4debug-ng-protocol.py
run "release-paths" ./scripts/test-release-paths.sh
run "port-manifests" python3 ./scripts/test-port-manifests.py
run "support-modules" python3 ./scripts/check-support-modules.py
run "toolchain-patches" python3 ./scripts/test-toolchain-patches.py
run "package-contract" ./scripts/test-package-contract.sh
run "release-audit" ./scripts/test-release-audit.sh

printf '\033[1;32m[ ok ]\033[0m host tests complete\n'
