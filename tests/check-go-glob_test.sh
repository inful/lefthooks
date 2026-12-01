#!/usr/bin/env bash
# tests/check-go-glob_test.sh
#
# Shell-level test for the glob of the Go hooks in the central
# lefthook.yml.
#
# The config sets `glob_matcher: doublestar`, so `*` does not cross a
# directory boundary. A hook gated on "*.go" therefore matches a Go file
# in the repository root only, and skips in silence on every consumer that
# keeps its Go files in a package directory - which is nearly all of them.
# The four Go hooks must therefore be gated on "**/*.go".
#
# Each case reads the glob of one hook out of the config and asserts it
# matches a Go file at any depth. The test exits non-zero on the first
# failure.
#
# Run from the repo root:
#   tests/check-go-glob_test.sh
#   make test

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${REPO_ROOT}/lefthook.yml"

if [[ ! -f "${CONFIG}" ]]; then
    echo "FAIL: ${CONFIG} does not exist" >&2
    exit 1
fi

PASS=0
FAIL=0

# The Go hooks, and the glob each of them must have.
GO_HOOKS=(gofmt govet golangci-lint go-test)

# glob_of prints the glob of the hook named $1.
glob_of() {
    local hook="$1"
    awk -v hook="${hook}" '
        # The command block starts at "    <hook>:" and ends at the next
        # command or section of the same level.
        $0 ~ "^    " hook ":$" { inhook = 1; next }
        inhook && /^    [a-zA-Z0-9_-]+:/ { inhook = 0 }
        inhook && /glob:/ {
            line = $0
            sub(/^.*glob:[[:space:]]*/, "", line)
            gsub(/"/, "", line)
            sub(/[[:space:]]*$/, "", line)
            print line
            exit
        }
    ' "${CONFIG}"
}

for hook in "${GO_HOOKS[@]}"; do
    got="$(glob_of "${hook}")"
    if [[ "${got}" != "**/*.go" ]]; then
        echo "  FAIL: ${hook} is gated on '${got:-nothing}', want '**/*.go'" >&2
        echo "        a Go file in a package directory would skip the hook in silence" >&2
        FAIL=$((FAIL + 1))
        continue
    fi
    echo "  ok: ${hook} is gated on '${got}'"
    PASS=$((PASS + 1))
done

echo
echo "  ${PASS} passed, ${FAIL} failed"

if [[ ${FAIL} -ne 0 ]]; then
    exit 1
fi
