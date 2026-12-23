# Components

Configure components under `components:` (or via `presets:`) in root **`keel.yml`**
and run `keel sync`. Disabling a component removes its managed files in one clean
diff; enabling it regenerates them.

| Component | Files | Default | Notes |
| --- | --- | --- | --- |
| `docs` | `docs/standards/*.md`, `docs/ARCHITECTURE_MAP.md` | on | Shared engineering standards plus project-owned `PROJECT.md` and `ARCHITECTURE_MAP.md` (< 50 lines). |
| `backend` | `API_STANDARD.md`, `DATABASE.md`, `INCIDENT_RESPONSE.md`, backend rules in `AGENTS.md` / PR template | on | Toggle via `backend: true/false` in `keel.yml` (or `go-backend` / `python-service` presets). |
| `ci` | language jobs, `ci-guards`, `actions`, `verify` gate, and `notify-failure` in `.github/workflows/keel.yml` | on | Single `verify` gate + draft skipping + custom actions + default-branch CI failure alerts. |
| `commit-lint` | `commits` job in `keel.yml` | on | Checks PR titles follow Conventional Commits. |
| `pr-contract` | `pr-contract` job in `keel.yml` | on | Validates required PR body sections (`What and why`, `Impact and risk`) and optional linked issue (`github.require_issue: true`). |
| `secrets` | `.gitleaks.toml`, `secrets` job in `keel.yml`, gitleaks hook in `lefthook.yml` | on | Full-history secret scanning. |
| `ratchets` | `ratchets` job in `keel.yml` (reads `keel.yml` + `.keel/baselines.txt`) | on | Extensible constraints engine (`pattern`, `path-immutable`, `co-change`, `root-guard`, `dockerfile`) merged with active `presets` (including `docker-service` and `observability`). |
| `architecture` | `architecture` job in `keel.yml` (reads `keel.yml` + `.keel/baselines.txt`) | on | Executable Architecture-as-Code static import boundary rules across Go, TypeScript/JS, and Python. |
| `hooks` | `lefthook.yml` | on | Lightweight pre-commit hooks only (secret scan + formatters). Install with `keel hooks`. |
| `github` | `.keel/required-checks.txt` | on | Read by `keel sync --github`. Locks 1 check (`verify`) when `aggregate_gate: true`. |
| `pr-template` | `.github/pull_request_template.md` | on | Structured PR template tailored per language. |
| `issue-templates` | `.github/ISSUE_TEMPLATE/{bug_report.yml,feature_request.yml,cross_module_change.yml,config.yml}` | on | Structured GitHub Issue Forms. |
| `codeowners` | `.github/CODEOWNERS` | on | Project-owned after first install. |
| `dependabot` | `.github/dependabot.yml` | on | Weekly grouped dependency updates; monthly Actions updates. |
| `security-policy` | `SECURITY.md` | on | Project-owned after first install. |
| `editorconfig` | `.editorconfig` | on | |
| `gitignore` | `.gitignore` | on | Only written when the project has none. |
| `ai` | `AGENTS.md`, `CLAUDE.md`, `.claude/settings.json`, `.claude/hooks/*` | on | Root `AGENTS.md` plus per-module `<path>/AGENTS.md` scaffolded from `architecture.modules` via `keel sync`. |
| `release` | `.github/workflows/release.yml` | off | Enable via `production-service` preset or `components:`. Controlled `workflow_dispatch` release with monotonic semver, post-deploy verify (health endpoints + new Sentry issues in managed mode, optional PromQL), automatic rollback + P0 alerts, Sentry / GlitchTip release registration in the health.yml project, and optional Grafana annotations. |
| `probes` | `.github/workflows/probes.yml` | off | Enable via `production-service` preset or `components:`. Acts as an external Dead-Man's-Switch when paired with `keel-stack`, or lightweight external synthetic monitoring standalone (`probes:` in `keel.yml`). |

Always generated: root **`keel.yml`** (project-owned), **`.keel/schema.json`**
(JSON Schema Draft-07), **`.keel/baselines.txt`** (unified monotonic baseline,
project-owned), **`.keel/answers.yml`** (Copier state), and **`.keel/bin/keel`**.

## What keel never touches

Your source code, your own workflows, and all *project-owned* files (`keel.yml`,
`.keel/baselines.txt`, `docs/ARCHITECTURE_MAP.md`, `docs/standards/PROJECT.md`,
`.github/CODEOWNERS`, `SECURITY.md`, `CLAUDE.md`, `.gitignore`, and any
`<path>/AGENTS.md` module guides) are never overwritten by `keel update`.
