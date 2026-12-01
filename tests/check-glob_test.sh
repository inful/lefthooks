#!/usr/bin/env bash
# tests/check-glob_test.sh
#
# Shell-level test for the globs of the central lefthook.yml.
#
# The config sets `glob_matcher: doublestar`, so `*` does not cross a
# directory boundary. A hook gated on "*.go" therefore matches a file in
# the repository root only, and skips in silence on every consumer that
# keeps its files in a package directory - which is nearly all of them.
# The hooks that mean "a file of this kind, wherever it is" must be
# gated on "**/*".
#
# Each case reads the globs of one hook out of the config and asserts
# them. The test exits non-zero if any case fails.
#
# Run from the repo root:
#   tests/check-glob_test.sh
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

# The hooks with one glob, and the glob each of them must have.
HOOKS=(
    "gofmt:**/*.go"
    "govet:**/*.go"
    "golangci-lint:**/*.go"
    "go-test:**/*.go"
    "govulncheck:**/*.go"
    "markdownlint:**/*.md"
    "sqlc-check:**/*.sql"
    "typos:**/*"
    "gitleaks:**/*"
    "check-merge-conflicts:**/*"
    "check-trailing-whitespace:**/*"
    "check-large-files:**/*"
)

# globs_of prints the globs of the hook named $1, one per line. It reads
# both shapes a glob can have: a single value ("glob: **/*.go") and a
# list ("- \"**/*.go\"").
globs_of() {
    local hook="$1"
    awk -v hook="${hook}" '
        # The command block starts at "    <hook>:" and ends at the next
        # command or section of the same level.
        $0 ~ "^    " hook ":$" { inhook = 1; next }
        inhook && /^    [a-zA-Z0-9_-]+:/ { inhook = 0 }
        inhook && /^      glob:/ {
            line = $0
            sub(/^.*glob:[[:space:]]*/, "", line)
            gsub(/"/, "", line)
            sub(/[[:space:]]*$/, "", line)
            if (line != "") print line
        }
        inhook && /^        - "/ {
            line = $0
            sub(/^[[:space:]]*-[[:space:]]*"/, "", line)
            sub(/"[[:space:]]*$/, "", line)
            print line
        }
    ' "${CONFIG}"
}

for entry in "${HOOKS[@]}"; do
    hook="${entry%%:*}"
    want="${entry##*:}"
    got="$(globs_of "${hook}")"
    if [[ "${got}" != "${want}" ]]; then
        echo "  FAIL: ${hook} is gated on '${got:-nothing}', want '${want}'" >&2
        echo "        a file in a package directory would skip the hook in silence" >&2
        FAIL=$((FAIL + 1))
        continue
    fi
    echo "  ok: ${hook} is gated on '${got}'"
    PASS=$((PASS + 1))
done

# The hooks with a list of globs instead of one. Every glob in the list
# has to match at any depth.
LIST_HOOKS=(docbuilder-lint shellcheck hadolint)

for hook in "${LIST_HOOKS[@]}"; do
    globs="$(globs_of "${hook}")"
    if [[ -z "${globs}" ]]; then
        echo "  FAIL: ${hook} has no globs" >&2
        FAIL=$((FAIL + 1))
        continue
    fi

    bad=""
    while read -r glob; do
        [[ -z "${glob}" ]] && continue
        # The glob has to start with "**/": a glob that starts with a
        # directory ("scripts/*.sh") or with nothing ("*.md") matches
        # the root only, and a file in a package directory skips the
        # hook in silence. Note that the pattern is anchored at the
        # start: "**/*" as a pattern matches any glob that contains a
        # slash anywhere, so "scripts/*.sh" would pass.
        if [[ "${glob}" != "**/"* ]]; then
            bad="${bad} ${glob}"
        fi
    done <<< "${globs}"

    if [[ -n "${bad}" ]]; then
        echo "  FAIL: ${hook} is gated on${bad}, want every glob to be **/*" >&2
        echo "        a file in a package directory would skip the hook in silence" >&2
        FAIL=$((FAIL + 1))
        continue
    fi
    echo "  ok: ${hook} is gated on $(echo "${globs}" | tr '\n' ' ')"
    PASS=$((PASS + 1))
done

# The hooks that name a directory instead of a file type. Their globs are
# paths, and they have to stay inside the directory they name.
PATH_HOOKS=(actionlint)

for hook in "${PATH_HOOKS[@]}"; do
    globs="$(globs_of "${hook}")"
    if [[ -z "${globs}" ]]; then
        echo "  FAIL: ${hook} has no globs" >&2
        FAIL=$((FAIL + 1))
        continue
    fi

    bad=""
    while read -r glob; do
        [[ -z "${glob}" ]] && continue
        if [[ "${glob}" != ".github/workflows/"* ]]; then
            bad="${bad} ${glob}"
        fi
    done <<< "${globs}"

    if [[ -n "${bad}" ]]; then
        echo "  FAIL: ${hook} is gated on${bad}, want every glob to be .github/workflows/*" >&2
        FAIL=$((FAIL + 1))
        continue
    fi
    echo "  ok: ${hook} is gated on $(echo "${globs}" | tr '\n' ' ')"
    PASS=$((PASS + 1))
done

echo
echo "  ${PASS} passed, ${FAIL} failed"

if [[ ${FAIL} -ne 0 ]]; then
    exit 1
fi
