# inful/lefthooks

Centralized [lefthook](https://lefthook.dev/) configuration for
[`github.com/inful/*`](https://github.com/inful) repositories.

This repo is the source of truth. Consumer repos import it via lefthook's
[`remotes:`](https://lefthook.dev/configuration/remotes/) mechanism and
inherit exactly the hooks that apply to their project shape.

## Design

The master [`lefthook.yml`](./lefthook.yml) defines the **full** set of
hooks used across our repos. **Every hook self-gates** — it only fires
when its preconditions are met:

| Gate | Mechanism | What it does |
|------|-----------|--------------|
| **File type** | `glob:` on each command | If no staged files match the pattern, lefthook auto-skips the command. See [glob depth](#glob-depth) below. |
| **Project shape** | `skip:` with shell conditions | E.g. Go hooks skip when there's no `go.mod`; `sqlc-check` skips when there's no `sqlc.yaml`; any tool-not-installed hook skips silently. |

Result: any consumer repo that imports this config picks up exactly the
hooks that apply to it, with **no per-repo overrides required**. A repo
with only Markdown files gets markdownlint; a Go repo gets the Go suite;
a Go repo with sqlc.yaml additionally gets the sqlc drift check.

## Glob depth

The config sets `glob_matcher: doublestar`, so `**` crosses directory
boundaries and `*` does not. That makes the difference between these two:

| Glob | Matches |
|------|---------|
| `*.go` | `main.go` — and nothing in a package directory |
| `**/*.go` | `main.go`, `cmd/tool/main.go`, `internal/state/db.go` |

A hook gated on `*.go` therefore **skips in silence** on every consumer
that keeps its Go files in a package directory — which is nearly all of
them. The hook looks installed and runs nothing, and the log line says
"skip" rather than "fail".

The Go hooks use `**/*.go`, the Markdown hooks use `**/*.md`, the sqlc
hook uses `**/*.sql`, `shellcheck` uses `**/*.sh` and `hadolint` uses
`**/Dockerfile`.

`actionlint` is the exception, and deliberately so: it names the one
directory its files live in — `.github/workflows/` — rather than a file
type, so its glob is already a path.

The file-wide hooks that mean "any staged file" use `**/*`.

## Hook inventory

| Hook | Stage | Precondition | Action |
|------|-------|--------------|--------|
| `gofmt` | pre-commit | `**/*.go` staged, `gofmt` installed, `go.mod` present | Fix the formatting and stage the result |
| `govet` | pre-commit | `**/*.go` staged, `go` installed, `go.mod` present | Run `go vet ./...` on the committed state |
| `golangci-lint` | pre-commit | `**/*.go` staged, `golangci-lint` installed, `go.mod` present | Run the lint suite on the committed state |
| `go-test` | pre-commit | `**/*.go` staged, `go` installed, `go.mod` present | Run the short race tests on the committed state |
| `govulncheck` | pre-commit | `**/*.go` staged, `govulncheck` installed, `go.mod` present | Scan the source for known vulns in transitive deps (`-mode=source`) |
| `markdownlint` | pre-commit | `**/*.md` staged, `markdownlint` installed | Lint markdown |
| `sqlc-check` | pre-commit | `**/*.sql` staged, `sqlc` installed, `sqlc.yaml` present | Verify the generated code is up to date |
| `docbuilder-lint` | pre-commit | `**/*.md` / image assets staged, docbuilder binary on PATH OR local `cmd/docbuilder` fallback in `go.mod` | Lint the documentation tree that is about to be committed via `docbuilder lint` |
| `typos` | pre-commit | any file staged, `typos` installed | Spell-check the staged files |
| `gitleaks` | pre-commit | any file staged, `gitleaks` installed | Secret detection on the staged diff (needs gitleaks 8.19 or newer) |
| `shellcheck` | pre-commit | `**/*.sh` / `.bash` / `.zsh` / `.ksh` staged, `shellcheck` installed | Lint the staged shell scripts |
| `actionlint` | pre-commit | `.github/workflows/*.yml` staged, `actionlint` installed | Validate the staged GitHub Actions workflows |
| `hadolint` | pre-commit | `**/Dockerfile` staged, `hadolint` installed | Lint the staged Dockerfiles |
| `check-merge-conflicts` | pre-commit | any file staged | Block unresolved merge-conflict markers |
| `check-trailing-whitespace` | pre-commit | any file staged | Block trailing spaces and tabs |
| `check-large-files` | pre-commit | any file staged | Block files larger than 5 MB |
| `check-conventional-commit.sh` | commit-msg | always | Validate Conventional Commits format |
| `go-test-race` | pre-push | `go` installed, `go.mod` present | Run the full race tests |
| `golangci-lint` | pre-push | `go` installed, `go.mod` present | Lint with a longer timeout |

### What the hooks judge

The hooks that judge the whole repository — `govet`, `golangci-lint`,
`go-test`, `sqlc-check` and `docbuilder-lint` — run in a copy of the index,
so they see the state that is **committed**. A file that is half written in
the working tree does not refuse a commit that has nothing to do with it.

`gofmt` is the exception: it works on the staged files and stages the
formatted result. The fix is staged when the working tree and the index
agree; when they do not, lefthook keeps the edits of the developer and
leaves the fix unstaged, and it says so.

`govulncheck` needs the database of vuln.go.dev. It exits with 3 when it
finds a vulnerability and with 1 when it cannot run at all — a database
that cannot be fetched, for example. A finding refuses the commit; an
error of the tool does not, and the reason is printed.

### The first commit of a new repository

Lefthook saves the unstaged changes before the hooks of `pre-commit` run,
and that needs a commit to save them to. In a repository without a commit
it fails ("Failed to save unstaged changes: exit status 128") and takes the
whole hook with it. The hooks of `pre-commit` are therefore skipped until
the repository has its first commit; the ones of `commit-msg` run from the
start.

## Adding a consumer repo

### Quick path — `bin/install-into.sh`

```sh
# From this repo's root
bin/install-into.sh /path/to/infra/repo
```

The script:
1. Verifies the consumer is a git repo.
2. Copies [`templates/lefthook.yml`](./templates/lefthook.yml) into the
   consumer if `lefthook.yml` is missing.
3. Warns (does not fail) if the existing `lefthook.yml` doesn't
   reference `github.com/inful/lefthooks`.
4. Runs `lefthook install` in the consumer to wire up git hooks.
5. Prints a summary.

Idempotent. Safe to run on every fresh clone.

### Bulk path — `make install-all`

```sh
make install-all   # loops over the 6 known consumers
```

Or override the list:

```sh
make install-all CONSUMERS='/path/to/a /path/to/b'
```

### Manual path

Copy [`templates/lefthook.yml`](./templates/lefthook.yml) into the consumer
repo as its `lefthook.yml`. It is the same file the installer copies, so
there is one place where the import is written and it cannot drift.

Then from the consumer repo:

```sh
lefthook install    # wire up git hooks
```

The first time hooks fire, lefthook clones this repo, merges the config
into the consumer's effective config, and runs only the hooks that apply.

### Pinning the version

Tag a release of this repo, e.g. `v0.7.0`, and have consumer repos pin
their `remotes[].ref` to that tag. Bump the pin when you want consumers
to pick up a new shared version. This keeps a known-good config frozen
per-consumer and lets you stage rollouts repo-by-repo.

The bump is a file in every consumer and in every consumer workflow, so
it is done by [Renovate](https://docs.renovatebot.com/), not by hand.

The shared config is the preset of the consumers:
[`.github/renovate.json`](./.github/renovate.json). It knows the two
places a version is written:

- the `ref:` of the `remotes:` in the `lefthook.yml` of the consumer,
  with a custom manager of the type "regex"
- the `uses:` of the reusable workflow in the workflow of the consumer,
  with the manager "github-actions" that comes with Renovate

Both are one dependency, so one pull request moves both places. A
consumer that pins the workflow by commit (docbuilder does) is moved by
the same pull request: Renovate rewrites the commit and the version in
the comment next to it.

Only the shared config is managed. The actions and the dependencies of
the consumer are left alone — the preset enables only the two managers
above and switches off every action that is not `inful/lefthooks`. Drop
the `enabledManagers` and the first rule of the preset to let Renovate
loose on the consumer as well.

The preset is checked by `make test-renovate`: it builds a throw-away
consumer pinned one version back, runs Renovate against it and asserts
that **both** pins move. A preset that moves only one of them is silent
in the pull request — the pull request looks right, one file is simply
not in it — so the check is the only place where it shows.

A consumer uses it with three lines:

```json
{
  "$schema": "https://docs.renovatebot.com/renovate-schema.json",
  "extends": ["local>inful/lefthooks//.github/renovate.json"]
}
```

Enable the Mend app for the repository (it is free for a public
repository), and turn on **Settings → General → Pull Requests → Allow
auto-merge** in the consumer — without it GitHub refuses the merge that
Renovate asks for and the bump waits for a human.

Renovate opens the pull request of the bump in the consumer when a new
tag is cut here. The pull request merges itself when the continuous
integration of the consumer is green, so a consumer that breaks keeps
the version it has. "Green" here means the gate of the consumer: the
hooks of the pinned version pass their test suite and the merged config
of the consumer is valid — see [CI](#ci).

Without the app, the bump is one command:

```sh
make bump-consumers VERSION=v0.7.0
```

It rewrites the pin in the `lefthook.yml` and in the workflow of every
consumer and prints what it changed. The commit and the pull request are
left to you: every consumer is a repository of its own. A consumer whose
workflow pins a commit instead of a tag is reported, because that one has
to be updated by hand.

### Local-only overrides

If a consumer repo needs a hook the shared config doesn't cover (or
needs to disable one), create a `lefthook-local.yml` in the consumer.
Lefthook's merge order is `lefthook.yml` → `extends` → `remotes` →
`lefthook-local.yml`, so `lefthook-local.yml` overrides anything from
the shared remote config.

Add `lefthook-local.yml` to the consumer's `.gitignore` so overrides
stay local.

## Adding a new shared hook

1. Edit `lefthook.yml` in this repo.
2. Add the hook with both a `glob:` (file-type gate) and a `skip:` with
   any additional shell-conditional gates (tool presence, config-file
   presence, project layout).
3. Bump the version tag. The consumers move to it by themselves —
   Renovate opens the pull request of the bump in each of them and
   merges it when the consumer is green.
4. Document the new hook in the table above.

## Releasing

1. Bump the version tag of the release (e.g. `v0.8.0`) on `main`.
2. Bump the `ref:` in [`templates/lefthook.yml`](./templates/lefthook.yml)
   to the same tag — it is the version a new consumer starts with.
3. The consumers move by themselves: Renovate opens the pull request of
   the bump in each of them and merges it when the consumer is green.
   Without the app, `make bump-consumers VERSION=v0.8.0` does it by
   hand.

## Repo requirements for developers

- lefthook `>= 2.1.0` (matches `min_version` in `lefthook.yml`). `make test`
  runs the hooks in a throw-away repository, so it needs lefthook on PATH.
- Go, for the same reason: the test suite runs the Go hooks.
- For Go projects: a working `go` toolchain and (optionally)
  `golangci-lint`.
- For Markdown projects: optionally `markdownlint-cli`.
- For sqlc projects: optionally `sqlc`.

Missing tools cause their respective hooks to skip cleanly, never to
fail the commit.

## Installing the optional tools

Most hooks self-skip when the corresponding tool is not on PATH, so a
consumer with only `lefthook` installed still gets the Go/format/test/
commit-msg/pre-push coverage. To enable the optional hooks below,
install the relevant tool. Recommendations for **macOS** with Homebrew
(Linux/Windows: substitute your package manager; all tools have
pre-built binaries):

```sh
# Core — needed for every consumer
brew install lefthook go

# Per-language / per-project hooks
brew install golangci-lint        # golangci-lint hook (Go)
brew install markdownlint-cli     # markdownlint hook
brew install sqlc                 # sqlc-check hook (when sqlc.yaml present)
brew install shellcheck           # shellcheck hook (when **/*.sh staged)
brew install hadolint             # hadolint hook (when **/Dockerfile staged)
brew install actionlint           # actionlint hook (when .github/workflows/ exists)

# Spell / secrets — both have low false-positive rates; recommended
brew install typos-cli            # typos hook
brew install gitleaks             # gitleaks hook
```

`govulncheck` is the Go-team vulnerability scanner for transitive
dependencies (https://pkg.go.dev/golang.org/x/vuln/cmd/govulncheck). It
has no Homebrew formula; install via Go itself:

```sh
go install golang.org/x/vuln/cmd/govulncheck@latest
```

Or, for repo-pinned versions via [mise](https://mise.jdx.dev/) (so the
whole team uses identical versions without coordinating):

```sh
# Add to the consumer's mise.toml (one-time)
mise use lefthook@latest
mise use go@latest
mise use golangci-lint@latest
mise use govulncheck@latest
mise use typos@latest
mise use gitleaks@latest
# ... etc.
```

### Tool install via cargo (Linux-friendly)

```sh
cargo install typos-cli         # the typo checker
cargo install actionlint        # the GitHub Actions linter
```

### Tool install via go install

```sh
go install golang.org/x/vuln/cmd/govulncheck@latest  # Go dependency vuln scan
go install github.com/gitleaks/gitleaks/v8@latest
go install github.com/rhysd/actionlint/cmd/actionlint@latest
go install github.com/hadolint/hadolint@latest
```

The `gitleaks` hook uses `gitleaks git --pre-commit`, which needs
gitleaks 8.19 or newer; the `protect` command it replaced was removed
from the tool.

### Self-gating semantics

After running `lefthook install` on a consumer, every hook whose tool
is on PATH fires; every hook without its tool skips cleanly. None of
the hooks fail the commit for a missing tool — see each hook's `skip:`
condition in `lefthook.yml` for the exact gating rules.

For `typos` and `gitleaks` specifically, dropping the corresponding
default config from this repo's `templates/` into the consumer's repo
root (as `_typos.toml` / `.gitleaks.toml`) gives you tuned
project-aware behavior. Without a config file, both tools run with
their built-in defaults.

## CI

This repo ships two GitHub Actions workflows under `.github/workflows/`:

- **`ci.yml`** — runs on every push and PR to `main`. Installs
  lefthook via `go install`, then runs `make test`, `make validate`,
  and `make dump`. `make test` runs the commit-msg suite, the glob
  assertions and the hooks themselves in a throw-away repository;
  `validate` and `dump` catch YAML / schema errors in `lefthook.yml`.
  A second job, `the preset moves both pins`, runs
  `make test-renovate`: it asks Renovate what it does with a consumer
  pinned one version back and fails when the preset moves only one of
  the two pins.

- **`consumer-validate.yml`** — a **reusable workflow** (`workflow_call`
  trigger). It is the gate of a consumer, and it does two things:

  1. it reads the `ref:` pin out of the `lefthook.yml` of the consumer
     and runs the test suite of that version of this repository — the
     hooks the developer runs locally, tested before the consumer adopts
     them;
  2. it installs lefthook and runs `lefthook validate` against the
     calling repo's merged config.

  Consumer repos invoke it via:

  ```yaml
  # .github/workflows/lefthook-validate.yml in a consumer
  jobs:
    validate:
      uses: inful/lefthooks/.github/workflows/consumer-validate.yml@vX.Y.Z
  ```

  The `@vX.Y.Z` ref should match the `ref:` pin in the consumer's
  own `lefthook.yml`. Bump both in lockstep.

  This repo is **public**, so `lefthook validate` (which clones the
  remote config) works in CI without any extra auth — GitHub Actions'
  default `GITHUB_TOKEN` reads public repos over HTTPS without
  credentials. Consumer-side `git_url` in `lefthook.yml` is HTTPS for
  the same reason.

## Renovate

This repo is the source of the preset of the consumers:
[`.github/renovate.json`](./.github/renovate.json). A consumer extends
it with three lines and nothing else.

This repo has a Renovate configuration of its own:
[`renovate.json`](./renovate.json). It extends the same preset — the
preset switches off every action that is not `inful/lefthooks`, which is
right for a consumer but wrong for the repo that owns the preset — and
switches this repository's own actions back on.

## Layout

```
.
├── README.md                                  # this file
├── Makefile                                   # test / validate / install-into / install-all
├── lefthook.yml                               # the master hook set
├── renovate.json                              # the Renovate config of this repo
├── .github/
│   ├── renovate.json                          # the preset of the consumers
│   └── workflows/
│       ├── ci.yml                             # validate + test + dump on every push/PR
│       └── consumer-validate.yml              # reusable workflow for consumer CI
├── templates/
│   ├── lefthook.yml                           # canonical consumer config
│   ├── _typos.toml                            # default typos-cli config
│   └── .gitleaks.toml                         # default gitleaks config
├── bin/
│   └── install-into.sh                        # one-shot consumer bootstrap
├── .lefthook/
│   └── commit-msg/
│       └── check-conventional-commit.sh       # canonical commit-msg validator
└── tests/
    ├── check-conventional-commit_test.sh      # 16-case test suite
    ├── check-glob_test.sh                     # the globs of every hook
    ├── check-hooks_test.sh                    # the hooks, run in a temp repo
    └── check-renovate-preset.sh               # the preset moves both pins
```

The `.lefthook/` directory is lefthook's default `source_dir`. The
script inside is referenced from the remote config and resolved by
lefthook at hook-execution time.

## Migrating an existing consumer repo

1. Replace its `lefthook.yml` with the 7-line import above.
2. Delete any local commit-msg / format-check scripts (e.g.
   `scripts/check-commit-msg.sh`, `lefthook/check-fmt.sh`,
   `lefthook/check-conventional-commit.sh`, `hack/commitlint.sh`) —
   they are now provided by this repo.
3. Re-run `lefthook install` to refresh the git-hook symlinks.
4. Update CI / docs that referenced the deleted scripts.
5. Commit. The migration is a no-op for users who have already
   installed lefthook, except the deleted scripts become unused.

## Versioning

This repo follows [Semantic Versioning](https://semver.org/).

- **Major** bumps indicate a breaking change to the hook inventory
  (e.g. a hook that used to be opt-in becomes default, or vice versa).
- **Minor** bumps add new hooks (always gated, so safe to adopt).
- **Patch** bumps fix scripts or comment-only changes.

Consumers should pin `ref:` to a tag. The bump of that pin is done by
Renovate, and it waits for the gate of the consumer — the hooks of the
new version have to pass their test suite there first.
