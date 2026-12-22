# Changelog

All notable changes to keel are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/): template output, CLI behaviour and
reusable-workflow inputs are the public API.

## [Unreleased]

## [2.2.0] — 2026-12-22

### Added

- Single declarative root configuration (`keel.yml`) + JSON Schema + Built-in Presets:
  - Consolidated project configuration into root `keel.yml` (project-owned, with `# yaml-language-server: $schema=.keel/schema.json`) and `.keel/schema.json` (JSON Schema Draft-07) for IDE autocompletion and strict validation.
  - Unified monotonic baseline `.keel/baselines.txt` storing both `arch|` and `rule|` debt entries in one file.
  - Nine built-in presets (`go-backend`, `node-web`, `python-service`, `docker-service`, `observability`, `strict-pr`, `feishu-alerts`, `slack-alerts`, `production-service`) shared identically by the local CLI and GitHub Actions workflows, with per-rule overrides in `keel.yml`.
- Docker service & observability contracts (`keel` × `keel-stack` decoupled handshake):
  - `docker-service` preset with multi-stage Dockerfile static checker (`dockerfile-healthcheck` and `dockerfile-non-root`), integrated with `.keel/baselines.txt`.
  - `observability` preset enforcing low-cardinality Metrics labels (`no-high-cardinality-metrics`, allowing Trace Attributes / Log Fields / Error Tags) and structured logging, plus vendor-agnostic observability standards (`/healthz`, `/readyz`, `OTEL_EXPORTER_OTLP_ENDPOINT`, `OTEL_SERVICE_NAME`, `SENTRY_DSN`, `X-Trace-Id`, SourceMap stripping) in `AGENTS.md`, `PROJECT.md`, and `INCIDENT_RESPONSE.md`.
  - Optional `service:` block in `keel.yml` & `.keel/schema.json` (`health_path`, `ready_path`, `slo`, `observability`) with `keel sync` exporting Prometheus/VictoriaMetrics alert rules to `ops/keel-alert-rules.yml`.
  - Upgraded `.github/workflows/post-deploy-verify.yml` with optional `ready-url` and PromQL SLO gate (`promql-url`, `promql-query`, `promql-max-value`, `promql-wait-seconds`, `promql_token` secret).
  - Upgraded `release.yml` with optional zero-dependency Grafana deployment annotations (`GRAFANA_URL`/`GRAFANA_API_TOKEN`) and GlitchTip/Sentry release reporting (`SENTRY_*`).
- Streamlined 6-command CLI DX (with full v2.x compatibility commands retained):
  - `keel init [--preset p1,p2]` (auto-detects root languages and GitHub repo), `keel sync [--github] [--dry-run]` (validates `keel.yml`, regenerates workflows, scaffolds missing `<path>/AGENTS.md` module guides, optionally syncs GitHub ruleset), `keel check [--baseline | --prune | --strict-prune] [--only ...] [--probes] [--dry-run]`, `keel notify-test [--route ...] [--dry-run]`, `keel update`, and `keel status` (includes baseline debt counts and `keel.yml` sync drift detection).
- Extensible Custom GitHub Actions (`actions:` in `keel.yml`):
  - Declare inline `run` commands or reusable `uses` workflows with optional `dir`, `paths` filtering, `required` (true/false), and `timeout`; wired automatically into `.github/workflows/keel.yml` and the `verify` aggregate gate.
- Executable Architecture Boundaries (`architecture` component):
  - Zero-dependency Python3 static import boundary checker supporting Go, TypeScript/JS (with relative path normalization), and Python (`ast`), plus reusable `.github/workflows/architecture.yml`.
- Extensible Constraints Engine (`ratchets` component):
  - Supports four constraint types in `keel.yml` (`pattern`, `path-immutable`, `co-change`, `root-guard`) plus reusable `.github/workflows/ratchets.yml`.
- Reliable Notification Layer (`.github/workflows/notify.yml` + `keel notify-test`):
  - Exponential backoff retries (network, 5xx, 429), strict Feishu JSON receipt validation (`code == 0` or `StatusCode == 0`), optional Feishu HMAC-SHA256 signing (`FEISHU_SIGN_SECRET`), `ALERT_WEBHOOK_FALLBACK` failover, and GitHub Step Summary receipts.
  - Unified across default-branch CI failure P0 alerts in `keel.yml` (`notify-failure`), controlled release/rollback alerts in `release.yml`, and synthetic probes in `probes.yml`.
- Layered AI context, Issue Forms, PR Contract, Single-Gate CI, Controlled Release, and Synthetic Probes:
  - Project-owned `docs/ARCHITECTURE_MAP.md` (< 50 lines) and module `<path>/AGENTS.md` guides; updated `docs/standards/TESTING.md` and root `AGENTS.md`.
  - `issue-templates` and `pr-contract` components + reusable `.github/workflows/pr-contract.yml`.
  - Single `verify` aggregate gate (`aggregate_gate: true`), draft PR skipping (`skip_draft: true`), and reusable `.github/workflows/ci-guards.yml` workflow timeout checks.
  - Opt-in `release` component (`.github/workflows/release.yml` + `.github/workflows/post-deploy-verify.yml`) and `probes` component (`.github/workflows/probes.yml` reading `probes:` from `keel.yml`).

### Fixed

- `keel <command> --help` now prints the usage. Before, the flag was rejected
  as an unknown option, and `keel update --help` passed it to Copier as a REF.
- `keel status` reported git hooks as missing in a linked worktree or when
  `core.hooksPath` is set. It now asks git where the `pre-commit` hook lives.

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

[Unreleased]: https://github.com/brizenchi/keel/compare/v2.2.0...HEAD
[2.2.0]: https://github.com/brizenchi/keel/compare/v2.1.2...v2.2.0
[2.1.2]: https://github.com/brizenchi/keel/compare/v2.1.1...v2.1.2
[2.1.1]: https://github.com/brizenchi/keel/compare/v2.1.0...v2.1.1
[2.1.0]: https://github.com/brizenchi/keel/compare/v2.0.0...v2.1.0
[2.0.0]: https://github.com/brizenchi/keel/compare/v1.0.0...v2.0.0
[1.0.0]: https://github.com/brizenchi/keel/releases/tag/v1.0.0
