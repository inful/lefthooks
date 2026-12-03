#!/usr/bin/env bash
# tests/check-renovate-preset.sh
#
# Checks that the Renovate preset of the consumers moves BOTH pins:
#
#   - the `ref:` of the remotes in the lefthook.yml of the consumer, and
#   - the `uses:` of the reusable workflow in the workflow of the consumer.
#
# It builds a throw-away consumer pinned one version back, runs Renovate
# against it and reads what Renovate proposes. A preset that moves only one
# of the two pins fails here - and that failure is silent in the pull
# request Renovate opens: the pull request looks fine, one file is simply
# not in it. A preset whose lookup fails is silent in the same way.
#
# Needs: node (through npx), a GitHub token (GITHUB_TOKEN, or `gh auth
# token`) and the tags of this repository (git fetch --tags).
#
# Run from the repo root:
#   tests/check-renovate-preset.sh
#   make test-renovate

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}" || exit 1

RENOVATE_VERSION="45.12.1"
NODE_VERSION="26.13.1"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

command -v npx >/dev/null 2>&1 || fail "npx is not on PATH"
command -v python3 >/dev/null 2>&1 || fail "python3 is not on PATH"

# The fixture is pinned one version back, so that a newer version exists to
# move to. The tags of the repository are the versions.
TAGS="$(git tag --list 'v[0-9]*' --sort=-v:refname)"
PREVIOUS="$(echo "${TAGS}" | sed -n 2p)"
[[ -n "${PREVIOUS}" ]] || fail "no tags found - run: git fetch --tags"

TOKEN="${GITHUB_TOKEN:-$(gh auth token 2>/dev/null)}"
[[ -n "${TOKEN}" ]] || fail "no GitHub token - set GITHUB_TOKEN or log in with gh"

FIXTURE="$(mktemp -d)"
trap 'rm -rf "${FIXTURE}"' EXIT

# The consumer: the canonical lefthook.yml of a consumer, pinned one
# version back, and the workflow that calls the reusable workflow of the
# same version.
cp templates/lefthook.yml "${FIXTURE}/lefthook.yml"
sed -i.bak "s/ref: v[0-9][0-9.]*/ref: ${PREVIOUS}/" "${FIXTURE}/lefthook.yml"
rm -f "${FIXTURE}/lefthook.yml.bak"

mkdir -p "${FIXTURE}/.github/workflows"
cat > "${FIXTURE}/.github/workflows/lefthook-validate.yml" <<EOF
jobs:
  validate:
    uses: inful/lefthooks/.github/workflows/consumer-validate.yml@${PREVIOUS}
EOF

# The preset under test, verbatim.
cp .github/renovate.json "${FIXTURE}/renovate.json"

cd "${FIXTURE}" || exit 1
git init -q .
git add -A
git -c user.name=renovate-test -c user.email=renovate-test@example.com \
    commit -qm "a consumer pinned at ${PREVIOUS}"

LOG="${FIXTURE}/renovate.log"
# The token goes through the environment, not into a file.
RENOVATE_HOST_RULES="[{\"hostType\":\"github\",\"token\":\"${TOKEN}\"}]" \
    LOG_LEVEL=debug \
    npx --yes -p "node@${NODE_VERSION}" -p "renovate@${RENOVATE_VERSION}" \
    renovate --platform=local --dry-run=full > "${LOG}" 2>&1

python3 - "${LOG}" "${PREVIOUS}" <<'PY'
import json
import sys

log_path, previous = sys.argv[1], sys.argv[2]

with open(log_path, errors="replace") as fh:
    log = fh.read()

marker = "DEBUG: packageFiles with updates"
start = log.find(marker)
if start < 0:
    print("FAIL: Renovate reported nothing to update - see the log", file=sys.stderr)
    sys.exit(1)

# The report is a JSON object: the managers, and under them the files.
segment = log[start:]
begin = segment.find("{")
depth = 0
data = None
for index in range(begin, len(segment)):
    if segment[index] == "{":
        depth += 1
    elif segment[index] == "}":
        depth -= 1
        if depth == 0:
            data = json.loads(segment[begin:index + 1])
            break
if data is None:
    print("FAIL: cannot read the report of Renovate", file=sys.stderr)
    sys.exit(1)

wanted = {"lefthook.yml", ".github/workflows/lefthook-validate.yml"}
moved = {}
problems = []
for manager, files in data.items():
    for entry in files:
        package_file = entry.get("packageFile")
        for dep in entry.get("deps", []):
            for warning in dep.get("warnings", []):
                problems.append(f"{package_file}: {warning.get('message')}")
            for update in dep.get("updates", []):
                moved.setdefault(package_file, []).append(update.get("newValue"))

failed = False
for package_file in sorted(wanted):
    versions = moved.get(package_file)
    if not versions:
        print(
            f"FAIL: Renovate does not move the pin in {package_file}",
            file=sys.stderr,
        )
        failed = True
    else:
        print(f"  ok: {package_file} moves to {', '.join(versions)}")

for problem in problems:
    print(f"FAIL: Renovate could not look up a version - {problem}", file=sys.stderr)
    failed = True

if failed:
    print(
        f"The preset must move both pins of a consumer. The fixture is pinned "
        f"at {previous}; the log is in the run of this test.",
        file=sys.stderr,
    )
    sys.exit(1)

print(f"  ok: the preset moves both pins of a consumer (fixture pinned at {previous})")
PY
