# Components

Choose components at `keel init`; change them later with `keel enable`,
`keel disable` or `keel config`. Disabling a component deletes its files
(after a clean-tree check, so the deletion is one reviewable diff); enabling it
generates them again.

| Component | Files | Default | Notes |
| --- | --- | --- | --- |
| `docs` | `docs/standards/*.md`, `docs/ARCHITECTURE_MAP.md` | on | Git workflow, code review, code style, security, testing, CI, onboarding, index; `GO.md` / `NODE.md` / `PYTHON.md` per language; `AI_ASSISTANTS.md` with `ai`; `API_STANDARD.md`, `DATABASE.md`, `INCIDENT_RESPONSE.md` with `backend`. `PROJECT.md` and `ARCHITECTURE_MAP.md` (< 50 lines) are project-owned. |
| `backend` | the three backend documents above; API, database, ownership and money rules in `AGENTS.md`; API/database items in the PR template; SQL ratchets | on | Turn off for libraries, CLIs and other projects without a service. Stored as its own answer (`backend: true/false`) rather than in `components`, so 2.0 installations keep it on update; the CLI treats it like any other component. |
| `ci` | language jobs + `ci-guards` (and `verify` aggregate gate) in `.github/workflows/keel.yml` | on | One job group per module/project listed in the answers, plus workflow timeout meta-guards. |
| `commit-lint` | `commits` job in `keel.yml` | on | Checks the PR title (the squash commit message). |
| `pr-contract` | `pr-contract` job in `keel.yml` | on | Validates required PR body sections (`What and why`, `Impact and risk`) are substantively filled in; optionally requires a linked issue (`require_linked_issue: true`). |
| `secrets` | `.gitleaks.toml`, `secrets` job in `keel.yml`, gitleaks step in `lefthook.yml` | on | Add historical false positives to `.gitleaksignore`. |
| `ratchets` | `.keel/ratchets.yml`, `.keel/ratchet-baseline.txt`, `ratchets` job in `keel.yml` | on | Extensible constraints engine (`pattern`, `path-immutable`, `co-change`, `root-guard`) with monotonic debt baseline (`keel ratchet init \| check \| prune` and `keel rule`). `.keel/ratchet-baseline.txt` is project-owned. |
| `architecture` | `.keel/architecture.yml`, `.keel/architecture-baseline.txt`, `architecture` job in `keel.yml` | on | Executable Architecture-as-Code static import boundary rules across Go, TypeScript/JS, and Python (`keel arch`). Both files are project-owned. |
| `hooks` | `lefthook.yml` | on | Pre-commit only: gitleaks (with `secrets`), gofmt (Go), ruff format (Python). Install with `keel hooks`. |
| `github` | `.keel/required-checks.txt` | on | Read by `keel github`. With `ci_aggregate_gate: true` (default) locks a single `verify` check; append your own check names. |
| `pr-template` | `.github/pull_request_template.md` | on | Structured PR sections (`What and why`, `How it was verified`, `Impact and risk`, `Checklist`) tailored per language. |
| `issue-templates` | `.github/ISSUE_TEMPLATE/{bug_report.yml,feature_request.yml,cross_module_change.yml,config.yml}` | on | Structured GitHub issue forms for bugs, outcome-oriented feature requests, and cross-module boundary changes. |
| `codeowners` | `.github/CODEOWNERS` | on | Project-owned after the first install. |
| `dependabot` | `.github/dependabot.yml` | on | Weekly grouped minor/patch updates per module; monthly GitHub Actions. |
| `security-policy` | `SECURITY.md` | on | Project-owned after the first install. |
| `editorconfig` | `.editorconfig` | on | |
| `gitignore` | `.gitignore` | on | Only written when the project has none. |
| `ai` | `AGENTS.md`, `CLAUDE.md`, `.claude/settings.json`, `.claude/hooks/*` | on | Root `AGENTS.md` (with project-owned *Project-specific rules*) plus per-module `<dir>/AGENTS.md` via `keel module add`. Claude Code hooks format edits, block `--no-verify` / force pushes / force-adding `.env`, and enforce linked issues when `require_linked_issue: true`. |
| `release` | `.github/workflows/release.yml` | off | Opt in with `keel enable release`. Manual `workflow_dispatch` release with serial concurrency lock, monotonic semver validation, post-deploy verification, automatic rollback + P0 alert on failure. |
| `probes` | `ops/probes.yml`, `.github/workflows/probes.yml` | off | Opt in with `keel enable probes`. GitHub Actions scheduled synthetic endpoint probes and third-party vendor health checks with state-transition alerting (`feishu` / `slack` / `webhook`) and local `keel probe run --dry-run`. `ops/probes.yml` is project-owned. |

Always generated: `.keel/answers.yml` (answers and installed version — do not
edit by hand; use the CLI) and `.keel/bin/keel`.

## What keel never touches

Your source code, your own workflows, and anything not listed above. The files
marked *project-owned* (`PROJECT.md`, `ARCHITECTURE_MAP.md`, `CODEOWNERS`,
`SECURITY.md`, `CLAUDE.md`, `.gitignore`, `.keel/ratchet-baseline.txt`,
`.keel/architecture.yml`, `.keel/architecture-baseline.txt`,
`ops/probes.yml`, and any `<dir>/AGENTS.md` created with `keel module add`) are
written once and then left alone by `keel update`.
