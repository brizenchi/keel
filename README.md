<div align="center">

# keel

**Engineering standards for any Git repository — installed in one command, tuned per project, upgraded without losing your edits.**

[![CI](https://github.com/brizenchi/keel/actions/workflows/ci.yml/badge.svg)](https://github.com/brizenchi/keel/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/brizenchi/keel?sort=semver)](https://github.com/brizenchi/keel/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

English · [简体中文](README.zh-CN.md)

</div>

keel gives a repository the boring-but-essential parts of a well-run codebase —
using only the `keel` CLI, Git, native GitHub features (Issues, PRs, Actions,
Rulesets, Releases, Secrets), and standard webhooks (Feishu, Slack, HTTP), with
**zero extra third-party SaaS platforms**. You pick the components you want;
every generated file stays a plain, editable file in your repository.

```console
$ keel init
? Components to install
  ◉ docs            standards documents (docs/standards/, docs/ARCHITECTURE_MAP.md)
  ◉ ci              language checks + CI meta-guards (.github/workflows/keel.yml)
  ◉ commit-lint     PR titles must follow Conventional Commits (CI)
  ◉ pr-contract     PR body structure & optional linked-issue check (CI)
  ◉ secrets         secret scanning: gitleaks config + CI job
  ◉ ratchets        mechanical per-rule checks with monotonic baseline (CI + CLI)
  ◉ hooks           local git hooks: secret scan + formatters (lefthook.yml)
  ◯ release         controlled release workflow with post-deploy verify & rollback
  ◯ probes          scheduled synthetic probes & vendor checks (GitHub Actions)
  …
? Backend / web service rules: API design, databases, incident response (Y/n)
? Languages used in this repository  ◉ Go  ◉ Node / TypeScript  ◯ Python
```

## Why keel

- **Choose, don't inherit.** Twenty independent components (`release` and
  `probes` are opt-in). Untick one and its files are never written; disable it
  later and they are removed.
- **Yours to edit.** Generated files are ordinary files. `keel update` performs
  a three-way merge, so local edits survive upgrades and real conflicts are
  shown like a Git merge. Project-owned files (`PROJECT.md`, `ARCHITECTURE_MAP.md`,
  `CODEOWNERS`, `.keel/ratchet-baseline.txt`, `.keel/architecture.yml`,
  `.keel/architecture-baseline.txt`, `ops/probes.yml`, `<dir>/AGENTS.md`)
  are never overwritten.
- **Extensible GitHub CI & custom actions.** Checks run in GitHub Actions through
  versioned [reusable workflows](docs/workflows.md). Add custom inline or reusable
  actions via `keel action add`, lock a single `verify` aggregate gate in your
  GitHub ruleset, skip expensive checks on draft PRs, and alert automatically on
  default-branch failures.
- **Architecture-as-Code & extensible constraints.** Enforce Go / TS / Python
  module import boundaries (`keel arch`) and multi-type constraints (`pattern`,
  `path-immutable`, `co-change`, `root-guard` via `keel rule` + `keel ratchet`)
  against monotonic baselines so legacy repos adopt immediately and debt only goes down.
- **Reliable notifications & GitHub-native ops.** Unified delivery layer (`notify.yml`
  and `keel notify test`) with exponential backoff retries, strict Feishu JSON receipt
  checks (`code == 0`), optional HMAC-SHA256 signing, and fallback failover — powering
  default-branch CI failure alerts, controlled releases (`keel enable release`), and
  scheduled synthetic probes (`keel enable probes`).
- **Go, Node / TypeScript, Python**, including monorepos with several modules.

## Install

keel needs `git` and [uv](https://docs.astral.sh/uv/) (or pipx).

```bash
curl -fsSL https://raw.githubusercontent.com/brizenchi/keel/main/install.sh | sh
```

This places a single script at `~/.local/bin/keel`. Every project also gets its
own copy at `.keel/bin/keel`, so teammates can run it without a global install.

## Quick start

```bash
cd your-repo            # a Git repository with a clean working tree
keel init               # choose components and answer a few questions
git diff                # review what was generated
keel hooks              # install local git hooks (needs lefthook, gitleaks)
keel ratchet init       # (legacy repos) baseline existing debt so only new violations fail
keel github --dry-run   # preview GitHub settings, then run without --dry-run
git add -A && git commit -m "chore: install keel"
```

Non-interactive, e.g. in a bootstrap script:

```bash
keel init --defaults -- \
  --data 'languages=["go","node"]' \
  --data 'go_modules=[{"dir": "."}]' \
  --data 'node_projects=[{"dir": "web"}]'
```

## Day-to-day

| Task | Command |
| --- | --- |
| See what is installed, outdated or missing | `keel status` |
| Check local tooling | `keel doctor` |
| Turn components on or off | `keel enable release probes` · `keel disable dependabot` |
| Change an answer | `keel set require_linked_issue=true alert_provider=slack` |
| Add a module to check in CI | `keel add go_modules dir=services/api` |
| Add a custom GitHub Action to CI | `keel action add e2e --run 'npm run e2e' --paths 'web/**'` |
| Enforce module import boundaries | `keel arch add-rule api-no-db --from 'api/**' --forbid '*/db*' --message '...'` · `keel arch check` |
| Manage constraints (`pattern`, `co-change`, `root-guard`) | `keel rule list` · `keel rule add ...` · `keel ratchet check` |
| Test notification delivery end-to-end | `keel notify test --route p0_prod --dry-run` |
| Scaffold a module-level `AGENTS.md` | `keel module add services/api --owner @team --summary "HTTP API"` |
| List module guides | `keel module list` |
| Validate `ops/probes.yml` & preview alerts | `keel probe run --dry-run` |
| Re-answer everything interactively | `keel config` |
| Upgrade to the latest release | `keel update` |
| Validate a commit message | `keel lint-commit -m "feat(api): add search"` |

Every command that changes template-managed files requires a clean working tree
and ends by listing the changed files, so each change is one reviewable diff.

## What you get

| Component | Files | Enforced by |
| --- | --- | --- |
| `docs` | `docs/standards/` + project-owned `docs/ARCHITECTURE_MAP.md` (< 50 lines) and `PROJECT.md` | review |
| `backend` | API design, database and incident response docs, matching rules in `AGENTS.md` / PR template, SQL ratchets | review + CI |
| `ci` | `.github/workflows/keel.yml` — Go/Node/Python checks, `ci-guards` timeout checks, draft skipping, single `verify` gate | GitHub Actions |
| `commit-lint` | Conventional Commits check of PR titles | GitHub Actions |
| `pr-contract` | Required PR body sections + optional linked-issue check (`require_linked_issue`) | GitHub Actions |
| `secrets` | `.gitleaks.toml` + full-history scan | GitHub Actions, local hook |
| `ratchets` | `.keel/ratchets.yml` + `.keel/ratchet-baseline.txt` — `pattern`, `path-immutable`, `co-change`, `root-guard` constraints | GitHub Actions, CLI |
| `architecture` | `.keel/architecture.yml` + `.keel/architecture-baseline.txt` — executable Go / TS / Python import boundary rules | GitHub Actions, CLI |
| `hooks` | `lefthook.yml` — secret scan and formatters on commit | git |
| `github` | `.keel/required-checks.txt` for `keel github` (1 check `verify` by default) | GitHub ruleset |
| `pr-template`, `issue-templates`, `codeowners`, `dependabot`, `security-policy`, `editorconfig`, `gitignore` | PR template, structured issue forms, CODEOWNERS, Dependabot, security policy, editor/git defaults | GitHub |
| `ai` | `AGENTS.md`, `CLAUDE.md`, `<dir>/AGENTS.md` (`keel module add`), Claude Code hooks | assistant / Claude Code |
| `release` *(opt-in)* | `.github/workflows/release.yml` — serial `workflow_dispatch` release, monotonic semver, post-deploy verify, automatic rollback + P0 alert | GitHub Actions |
| `probes` *(opt-in)* | `ops/probes.yml` + `.github/workflows/probes.yml` — scheduled endpoint & vendor checks, state-transition alerting (Feishu/Slack/webhook) | GitHub Actions, CLI |

Details: [docs/components.md](docs/components.md). All generated files are in English.

## Customising

| You want to… | Do this |
| --- | --- |
| Adjust any generated file | Edit it. `keel update` merges around your changes. |
| Record project architecture & conventions | `docs/ARCHITECTURE_MAP.md` (< 50 lines), `docs/standards/PROJECT.md`, and `keel module add <dir>` |
| Add custom mechanical checks | Append rules to `.keel/ratchets.yml` and run `keel ratchet check` |
| Require linked issues on every PR | `keel set require_linked_issue=true` |
| Gate a deploy on keel's checks | `keel set ci_mode=reusable`, call `./.github/workflows/keel.yml` from your pipeline and add `needs:` |
| Enable controlled production releases | `keel enable release`, configure `POST_DEPLOY_HEALTH_URL` / webhook secrets |
| Enable synthetic endpoint & vendor probes | `keel enable probes`, edit `ops/probes.yml`, test with `keel probe run --dry-run` |

All answers are documented in [docs/configuration.md](docs/configuration.md).

## Documentation

- [CLI reference](docs/cli.md)
- [Components](docs/components.md)
- [Configuration (answers)](docs/configuration.md)
- [Reusable workflows](docs/workflows.md)
- [Migrating from dev-standards 1.x](docs/migration.md)

## Versioning

Releases are tagged `vX.Y.Z` and follow [Semantic Versioning](https://semver.org/).
Generated workflows reference `@v2`, a branch that tracks the latest 2.x
release; projects record the exact installed tag in `.keel/answers.yml`.
See [CHANGELOG.md](CHANGELOG.md).

## Contributing

Issues and pull requests are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md).
Please report security issues privately as described in [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE) © brizenchi
