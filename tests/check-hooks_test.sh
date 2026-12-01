#!/usr/bin/env bash
# tests/check-hooks_test.sh
#
# Runs the hooks of the central lefthook.yml in a throw-away repository
# and asserts what they do. The other test scripts read the config and
# check the commit-msg script; this one runs the shell of the hooks,
# which is where the bugs that block a commit live.
#
# Every case builds a fresh repository, stages the files of the case and
# runs "lefthook run pre-commit" in it with the central config. The
# files use the .txt and .sql extensions only, so the optional linters
# (markdownlint, shellcheck, hadolint) do not run and the verdict comes
# from the hook under test. The cases that need Go use it.
#
# The sqlc cases put a stand-in for the sqlc binary on the PATH, so the
# test needs no sqlc and can make the generator fail on purpose.
#
# Run from the repo root:
#   tests/check-hooks_test.sh
#   make test

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${REPO_ROOT}/lefthook.yml"

if [[ ! -f "${CONFIG}" ]]; then
    echo "FAIL: ${CONFIG} does not exist" >&2
    exit 1
fi

if ! command -v lefthook >/dev/null 2>&1; then
    echo "FAIL: lefthook is not on PATH" >&2
    exit 1
fi

if ! command -v gofmt >/dev/null 2>&1; then
    echo "FAIL: gofmt is not on PATH — the Go hooks cannot be tested" >&2
    exit 1
fi

PASS=0
FAIL=0
EXTRA_PATH=""
# The Go hooks other than gofmt are not part of most of the test: they
# need a Go toolchain and a module, and they are slow. The cases that
# are about them set this to the hooks they let run.
GO_HOOKS_EXCLUDED="govet,golangci-lint,go-test"
# The file that run_hook changes in the working tree after the staging,
# so that the tools see an edit that is not part of the commit.
DIRTY_FILE=""
TMPDIR="$(mktemp -d)"
trap 'rm -rf "${TMPDIR}"' EXIT

# new_repo creates a repository with the central config and echoes its path.
# It has a first commit: lefthook saves the unstaged changes before the
# hooks run, and that needs a commit to save them to.
new_repo() {
    local dir
    dir="$(mktemp -d "${TMPDIR}/repo.XXXXXX")"
    git -C "${dir}" init -q .
    cp "${CONFIG}" "${dir}/lefthook.yml"
    printf 'init\n' > "${dir}/README.md"
    git -C "${dir}" add README.md
    git -C "${dir}" -c user.email=test@example.com -c user.name=test \
        commit -q -m "init"
    echo "${dir}"
}

# new_repo_without_commit creates a repository that has no commit yet.
new_repo_without_commit() {
    local dir
    dir="$(mktemp -d "${TMPDIR}/repo.XXXXXX")"
    git -C "${dir}" init -q .
    cp "${CONFIG}" "${dir}/lefthook.yml"
    echo "${dir}"
}

# commit_all makes a commit of everything that is in the repository.
commit_all() {
    local repo="$1"
    git -C "${repo}" add -A
    git -C "${repo}" -c user.email=test@example.com -c user.name=test \
        commit -q -m "init"
}

# fake_sqlc writes a stand-in for the sqlc binary into the directory $1.
fake_sqlc() {
    local dir="$1"
    mkdir -p "${dir}"
    cat > "${dir}/sqlc" <<'FAKE'
#!/bin/sh
# Stand-in for the sqlc binary: it makes the drift check of the
# sqlc-check hook testable without sqlc.
case "${FAKE_SQLC_MODE}" in
    fail)
        echo "sqlc: parse error" >&2
        exit 1
        ;;
    drift)
        echo "package state" > generated.go
        ;;
esac
exit 0
FAKE
    chmod +x "${dir}/sqlc"
}

# run_hook stages the given files and runs the pre-commit hooks in the
# repository $1. It prints the output of lefthook and returns its exit code.
run_hook() {
    local repo="$1"; shift
    (
        cd "${repo}" || exit 1
        git add -- "$@" || exit 1
        if [ -n "${DIRTY_FILE}" ]; then
            printf 'an edit that is not staged\n' >> "${DIRTY_FILE}"
        fi
        PATH="${EXTRA_PATH:+${EXTRA_PATH}:}${PATH}" \
            LEFTHOOK_EXCLUDE="${GO_HOOKS_EXCLUDED}" \
            lefthook run pre-commit --no-tty 2>&1
    )
}

# expect <label> <pass|fail> <repo> <file>...
expect() {
    local label="$1" want="$2" repo="$3"
    shift 3
    local out rc got
    out="$(run_hook "${repo}" "$@")"
    rc=$?
    got="pass"
    [[ ${rc} -ne 0 ]] && got="fail"
    if [[ "${got}" == "${want}" ]]; then
        echo "  ok: ${label}"
        PASS=$((PASS + 1))
    else
        echo "  FAIL: ${label} — wanted ${want}, got ${got} (lefthook exit ${rc})" >&2
        echo "${out}" >&2
        FAIL=$((FAIL + 1))
    fi
}

# check_staged <label> <repo> <file> <content>
check_staged() {
    local label="$1" repo="$2" file="$3" want="$4"
    local staged
    staged="$(git -C "${repo}" show ":${file}" 2>/dev/null || true)"
    if [[ "${staged}" == "${want}" ]]; then
        echo "  ok: ${label}"
        PASS=$((PASS + 1))
    else
        echo "  FAIL: ${label} — the staged content is:" >&2
        echo "${staged}" >&2
        FAIL=$((FAIL + 1))
    fi
}

echo "→ Case 1: a staged merge-conflict marker blocks the commit"
repo="$(new_repo)"
printf '<<<<<<< HEAD\nours\n>>>>>>> branch\n' > "${repo}/conflict.txt"
expect "conflict markers are rejected" fail "${repo}" conflict.txt

echo "→ Case 2: a line of seven '=' is a heading, not a conflict"
repo="$(new_repo)"
printf 'Title\n=======\n\nSome text.\n' > "${repo}/heading.txt"
expect "a setext heading is accepted" pass "${repo}" heading.txt

echo "→ Case 3: trailing whitespace blocks the commit"
repo="$(new_repo)"
printf 'a line with a trailing space \n' > "${repo}/space.txt"
expect "trailing whitespace is rejected" fail "${repo}" space.txt

echo "→ Case 4: a file with CRLF line endings is accepted"
repo="$(new_repo)"
printf 'line one\r\nline two\r\n' > "${repo}/crlf.txt"
expect "CRLF line endings are accepted" pass "${repo}" crlf.txt

echo "→ Case 5: trailing whitespace in a file of any language is rejected"
repo="$(new_repo)"
printf 'SELECT 1;   \n' > "${repo}/query.sql"
expect "trailing whitespace in a .sql file is rejected" fail "${repo}" query.sql

echo "→ Case 6: a file larger than 5 MB blocks the commit"
repo="$(new_repo)"
dd if=/dev/zero of="${repo}/big.bin" bs=1048576 count=6 2>/dev/null
expect "a 6 MB file is rejected" fail "${repo}" big.bin

echo "→ Case 7: a failed sqlc generate blocks the commit"
repo="$(new_repo)"
printf 'version: "2"\n' > "${repo}/sqlc.yaml"
printf 'SELECT 1;\n' > "${repo}/query.sql"
EXTRA_PATH="$(mktemp -d "${TMPDIR}/bin.XXXXXX")"
fake_sqlc "${EXTRA_PATH}"
export FAKE_SQLC_MODE=fail
expect "a failed sqlc generate is rejected" fail "${repo}" sqlc.yaml query.sql

echo "→ Case 8: generated code that differs from the index blocks the commit"
export FAKE_SQLC_MODE=drift
expect "out of date generated code is rejected" fail "${repo}" sqlc.yaml query.sql

echo "→ Case 9: generated code that matches the index is accepted"
export FAKE_SQLC_MODE=clean
expect "up to date generated code is accepted" pass "${repo}" sqlc.yaml query.sql

echo "→ Case 10: a sqlc.yaml that is not committed is skipped, not a drift"
repo="$(new_repo)"
printf 'version: "2"\n' > "${repo}/sqlc.yaml"
printf 'SELECT 1;\n' > "${repo}/query.sql"
expect "an uncommitted sqlc.yaml is skipped" pass "${repo}" query.sql

echo "→ Case 11: gofmt rewrites the file and the fix is staged"
repo="$(new_repo)"
printf 'module example\n\ngo 1.22\n' > "${repo}/go.mod"
printf 'package main\n\nfunc main() {}\n' > "${repo}/main.go"
commit_all "${repo}"
printf 'package main\nfunc main(){x:=1;_=x}\n' > "${repo}/main.go"
expect "an unformatted file does not block the commit" pass "${repo}" main.go
check_staged "the formatted file is staged" "${repo}" main.go \
    "$(printf 'package main\n\nfunc main() { x := 1; _ = x }\n')"

echo "→ Case 12: the first commit of a new repository goes through"
repo="$(new_repo_without_commit)"
printf 'module example\n\ngo 1.22\n' > "${repo}/go.mod"
printf 'package main\n\nfunc main() {}\n' > "${repo}/main.go"
git -C "${repo}" add go.mod main.go
DIRTY_FILE="main.go"
expect "a repository without a commit does not break the hook" pass "${repo}" go.mod main.go
DIRTY_FILE=""

echo "→ Case 13: an unstaged broken file does not block the commit"
repo="$(new_repo)"
printf 'module example\n\ngo 1.22\n' > "${repo}/go.mod"
printf 'package main\n\nfunc main() {}\n' > "${repo}/main.go"
commit_all "${repo}"
printf 'package main\n\nfunc broken() { undefinedCall() }\n' > "${repo}/broken.go"
printf 'package main\n\n// a harmless change\n' > "${repo}/main.go"
GO_HOOKS_EXCLUDED="golangci-lint,go-test"
expect "a file that is not staged does not block the commit" pass "${repo}" main.go
GO_HOOKS_EXCLUDED="govet,golangci-lint,go-test"

echo
echo "Results: ${PASS} passed, ${FAIL} failed"
if [[ ${FAIL} -ne 0 ]]; then
    exit 1
fi
exit 0
