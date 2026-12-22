# Changelog

All notable changes to keel are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/): template output, CLI behaviour and
reusable-workflow inputs are the public API.

## [Unreleased]

### Added

- Layered AI context & module facts:
  - Project-owned `docs/ARCHITECTURE_MAP.md` (< 50 lines) for humans to see module boundaries, data flow, and owners.
  - `keel module add <dir> [--owner <@handle>] [--summary '<text>']` and `keel module list` CLI commands to scaffold and discover non-overwriting module-level `<dir>/AGENTS.md` guides (`Boundaries & Ownership`, `Invariants (Must Never Break)`, `Traps That Already Cost Us`).
  - Updated `docs/standards/TESTING.md` and root `AGENTS.md` with high-value invariant testing principles and targeted local test guidance.
- Issue forms & PR contract enforcement:
  - `issue-templates` component generating `.github/ISSUE_TEMPLATE/{bug_report.yml,feature_request.yml,cross_module_change.yml,config.yml}`.
  - `pr-contract` component and reusable `.github/workflows/pr-contract.yml` validating required PR body sections (`What and why`, `Impact and risk`) and optional linked-issue references (`require_linked_issue: true`).
  - Claude Code `.claude/hooks/guard.sh` linked-issue guard for `gh pr create` and reminder for `git push` when `require_linked_issue: true`.
- CI aggregate gate, draft skipping, and meta-guards:
  - `ci_aggregate_gate` (default `true`): single `verify` job in `keel.yml` aggregating all enabled required checks so `.keel/required-checks.txt` locks one check (`verify` or `<caller> / verify`); set `false` for per-job check lists.
  - `ci_skip_draft` (default `true`): skips expensive build, test, secret-scan, and ratchet jobs on draft PRs until `ready_for_review`.
  - Reusable `.github/workflows/ci-guards.yml` verifying every PR workflow runner job defines a bounded `timeout-minutes`.
- Mechanical per-rule checks & monotonic ratchet baseline:
  - `ratchets` component generating `.keel/ratchets.yml` (SQL string interpolation, immutable historical SQL migrations, structured logging contract, flaky test sleeps) and project-owned `.keel/ratchet-baseline.txt`.
  - Reusable `.github/workflows/ratchets.yml` and `keel ratchet init | check | prune` CLI commands.
- Controlled production releases & post-deploy verification:
  - Opt-in `release` component generating `.github/workflows/release.yml` (`workflow_dispatch` with `rc`/`patch`/`minor`/`major`, `ref`, `dry_run`, serial concurrency lock, monotonic semver check, post-deploy verification, automatic rollback and P0 alert on failure).
  - Reusable `.github/workflows/post-deploy-verify.yml` (HTTP health probe + optional smoke command).
- Extensible custom GitHub Actions (`custom_actions` + `keel action`):
  - New `custom_actions` answer (`{name, run? | uses?, working_directory?, paths?, required?, timeout?}`) rendered directly into `.github/workflows/keel.yml` and wired into `verify` (or `.keel/required-checks.txt` when `ci_aggregate_gate: false`).
  - New `keel action list | add | remove` CLI commands (plus `keel add/remove custom_actions`).
- Executable architecture boundaries (`architecture` component + `keel arch`):
  - New `architecture` component generating project-owned `.keel/architecture.yml` and `.keel/architecture-baseline.txt`, plus reusable `.github/workflows/architecture.yml` wired into `keel.yml` / `verify`.
  - Zero-dependency Python3 static import extractor supporting Go, TypeScript/JS, and Python with monotonic baseline support (`keel arch list | check | init | prune | add-rule`).
- Extensible constraints engine (`ratchets` + `keel rule`):
  - Extended `.keel/ratchets.yml` engine to support four rule types: `pattern` (`regex`), `path-immutable` (`git-diff-immutable`), `co-change` (coupled PR file updates), and `root-guard` (repository root entry allowlist).
  - New `keel rule list | add | enable | disable | remove` CLI commands.
- Reliable notification layer (`notify.yml` + `keel notify test`):
  - New reusable `.github/workflows/notify.yml` with exponential backoff retries (network, 5xx, 429), strict Feishu JSON receipt verification (`code == 0` or `StatusCode == 0`), optional Feishu HMAC-SHA256 signing (`FEISHU_SIGN_SECRET`), `ALERT_WEBHOOK_FALLBACK` failover, and GitHub Step Summary receipts.
  - Unified across `release.yml`, `probes.yml` / `keel probe run`, and default-branch CI failure alerts in `keel.yml`.
  - New `keel notify test [--route ...] [--provider ...] [--dry-run]` CLI command.
- Pure GitHub Actions synthetic probes & vendor health checks:
  - Opt-in `probes` component generating project-owned `ops/probes.yml` and `.github/workflows/probes.yml` with GitHub Actions Cache state-transition alerting (`OK -> FAIL` immediate, `FAIL -> OK` recovery, ongoing hourly) and 5 standard alert route slots (`p0_prod`, `release_git`, `data_pipeline`, `db_errors`, `ext_api`) plus optional `heartbeat`.
  - `alert_provider` option (`feishu` | `slack` | `webhook`, default `feishu`) and `keel probe run [--config FILE] [--state FILE] [--dry-run] [--heartbeat]` CLI command.

## [2.1.2] — 2026-10-08

### Fixed

- `node.yml`: the `audit` job picked the package manager from the lock files
  with pnpm first, while the `check` job honours `package-manager` (npm first
  when detecting). With several lock files the audit could scan a stale one.
  Both jobs now use the same detection, and warn when a directory contains
  more than one lock file.

## [2.1.1] — 2026-10-08

### Fixed

- `keel update` (and `config`, `enable`, …) could end with
  `syntax error near unexpected token` when the update replaced
  `.keel/bin/keel` while it was running. The update itself had completed.
  Updating from 2.1.0 or earlier still shows the message once, because the old
  CLI is the one running.

## [2.1.0] — 2026-10-08

### Changed

- All generated standards documents, the PR template and generated comments are
  now in English (previously Simplified Chinese). `keel update` merges the new
  text like any upstream change; local edits are kept, but heavily edited
  documents may need conflicts resolved by hand.

### Added

- `backend` component (on by default): API design, database and incident
  response documents, plus the API, database, ownership and money rules in
  `AGENTS.md` and the PR template. Turn it off for libraries, CLIs and other
  projects without a service: `keel disable backend`. It is stored as its own
  answer, so installations from 2.0 keep these documents on update.
- Release assets: every release attaches the CLI and a `SHA256SUMS` file, and
  `install.sh` installs the latest release and verifies its checksum
  (`KEEL_VERSION` pins a release; `KEEL_REF` installs from a branch without
  verification).

### Fixed

- `ONBOARDING.md` pointed Node users to `.copier-answers.yml` instead of
  `.keel/answers.yml`.

## [2.0.0] — 2026-10-07

The project is renamed from **dev-standards** to **keel**. See
[docs/migration.md](docs/migration.md) for upgrading a 1.x installation.

### Added

- `keel` CLI (single bash script, also shipped as `.keel/bin/keel` in every
  project): `init`, `status`, `doctor`, `config`, `components`, `enable`,
  `disable`, `set`, `add`, `remove`, `update`, `hooks`, `github`,
  `lint-commit`.
- Selectable components at install time — `docs`, `ci`, `commit-lint`,
  `secrets`, `hooks`, `github`, `pr-template`, `codeowners`, `dependabot`,
  `security-policy`, `editorconfig`, `gitignore`, `ai`. Disabling a component
  removes its files; enabling it brings them back.
- `install.sh` installs the CLI to `~/.local/bin`.
- Reusable workflows: `vuln-blocking` / `audit-blocking` inputs (audits are
  non-blocking by default); `go.yml` supports golangci-lint v1 and v2;
  `node.yml` accepts an explicit `package-manager`.
- Open-source project files: contributing guide, code of conduct, security
  policy, issue and pull request templates, release workflow.

### Changed

- Generated files live under `.keel/`: answers in `.keel/answers.yml`,
  required checks in `.keel/required-checks.txt`, CLI in `.keel/bin/keel`.
- The generated workflow is `.github/workflows/keel.yml` and references the
  reusable workflows as `brizenchi/keel/.github/workflows/*.yml@v2`.
- The GitHub ruleset created by `keel github` is named `keel`.

### Removed

- `.standards/bin/setup-github` (now `keel github`) and
  `.standards/bin/check-commit-msg.sh` (now `keel lint-commit`).
- The `ai_rules` question (now the `ai` component).

## [1.0.0] — 2026-10-07

Released as **dev-standards**.

### Added

- Copier template: standards documents, AGENTS.md / CLAUDE.md, Claude Code
  hooks, lefthook (gitleaks + formatters), PR template, CODEOWNERS, Dependabot,
  SECURITY.md, `.standards/bin/setup-github`, `.standards/bin/check-commit-msg.sh`.
- Reusable workflows: `pr-title`, `secrets`, `go`, `node`, `python`.
- `install.sh` one-command installer.

[Unreleased]: https://github.com/brizenchi/keel/compare/v2.0.0...HEAD
[2.0.0]: https://github.com/brizenchi/keel/compare/v1.0.0...v2.0.0
[1.0.0]: https://github.com/brizenchi/keel/releases/tag/v1.0.0
