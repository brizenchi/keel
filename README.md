<div align="center">

# keel

**One `keel.yml` + built-in presets + 5 commands — the code review layer for any Git repository.**

[![CI](https://github.com/brizenchi/keel/actions/workflows/ci.yml/badge.svg)](https://github.com/brizenchi/keel/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/brizenchi/keel?sort=semver)](https://github.com/brizenchi/keel/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

English · [简体中文](README.zh-CN.md)

</div>

keel is the **code review layer**: it decides whether a pull request can be merged.
It uses only the `keel` CLI, Git and native GitHub features (PRs, Actions, Rulesets,
Releases) — CI gates, PR contract, architecture boundaries, constraint rules and
debt baselines. Notifications and production checks are not keel's job; they
belong to [keel-stack](#keel-vs-keel-stack).

## One config (`keel.yml`)

```yaml
# yaml-language-server: $schema=.keel/schema.json
version: 1
presets: [go-backend, strict-pr]

github:
  repo: acme/service
  branch: main
  require_issue: false
  aggregate_gate: true
  skip_draft: true

actions:
  api-contract:
    run: npm run test:contract
    dir: web
    paths: ["api/**", "web/**"]
    timeout: 15

architecture:
  modules:
    - path: internal/billing
      owner: "@billing-team"
      summary: "Invoices and ledger"
  forbid:
    - id: no-api-direct-db
      from: "internal/api/**/*.go"
      import: ["internal/db/**", "database/sql"]
      reason: "API handlers must call domain services"

rules:
  api-client-sync:
    type: co-change
    when: ["api/openapi.yaml"]
    require: ["web/src/api/**"]
    reason: "Regenerate frontend client in the same PR"
```

`.keel/schema.json` provides instant editor autocompletion and red-squiggle
validation in VS Code, Cursor, and JetBrains.

## 5 core commands

```bash
# 1. Initialize with auto-detected languages or explicit presets
keel init --preset go-backend,strict-pr

# 2. Edit keel.yml, then sync workflows, module AGENTS.md & GitHub rulesets
keel sync --github --dry-run      # drop --dry-run to apply ruleset

# 3. Validate keel.yml + architecture boundaries + constraints (+ legacy baselines)
keel check                        # --baseline to snapshot debt, --prune to tighten

# 4. Inspect version, presets, baseline debt & unsynced keel.yml drift
keel status

# 5. Upgrade keel with three-way merge (preserves keel.yml & .keel/baselines.txt)
keel update
```

## Built-in presets

90% of repositories need zero custom rules — pick presets in `keel.yml` or `--preset`:

| Preset | What it enables |
| --- | --- |
| `go-backend` | Go checks, backend docs, SQL string-concat & immutable-migration checks, no `fmt.Print*`, no test `time.Sleep` |
| `node-web` | Node/TS checks, no production `console.log`, no test `setTimeout` polling |
| `python-service` | Python checks, backend docs, SQL safety & immutable migrations, no `print()`, no test `time.sleep` |
| `docker-service` | Multi-stage Dockerfile checks: final stage requires `HEALTHCHECK` (not `NONE`) and non-root `USER` |
| `observability` | Blocks high-cardinality IDs (`user_id`, `tenant_id`, `request_id`, `trace_id`, `session_id`, `email`, `raw_url`) in Metrics labels + enforces structured logging |
| `strict-pr` | `issue-templates`, `pr-contract`, and `github.require_issue: true` |

Override or disable any preset rule directly in `keel.yml`:
`rules: { logging-contract-go: { enabled: false } }`.

## Why keel

- **GitHub-layer focus, zero SaaS.** Single `verify` aggregate gate (1 check in
  GitHub ruleset), draft PR skipping, `ci-guards` timeout checks, PR contract &
  issue forms, and GitHub ruleset sync.
- **Extensible by editing YAML.** Add custom GitHub Actions under `actions:`,
  static Go/TS/Python import prohibitions under `architecture.forbid:`, and
  `pattern`, `path-immutable`, `co-change`, or `root-guard` rules under `rules:`,
  then run `keel sync`.
- **Single monotonic baseline.** `.keel/baselines.txt` holds grandfathered `arch|`
  and `rule|` debt so legacy repositories adopt immediately (`keel check --baseline`)
  and debt only goes down (`keel check --prune`).
- **Plain releases.** The optional `release` component computes the next monotonic
  semantic version, tags it and publishes a GitHub Release; deploy from the
  published release however you like.
- **Yours to edit, safe to upgrade.** `keel update` performs a Copier three-way
  merge while leaving `keel.yml`, `.keel/baselines.txt`, `docs/ARCHITECTURE_MAP.md`,
  `PROJECT.md`, `CODEOWNERS`, and `<dir>/AGENTS.md` untouched.

## `keel` vs `keel-stack`

- **keel** is the code review layer: whether a change may merge. It sends no
  notifications and does not look at production.
- **keel-stack** handles everything after merge: production health, alerts and
  notifications. Main-branch CI failures and other GitHub events are delivered by
  keel-stack, which receives GitHub webhooks (`workflow_run` events) and routes them by
  severity. See [keel-stack](https://github.com/brizenchi/keel-stack) (a private
  repository).

Upgrading from keel 2.x: see the 3.0.0 migration notes in [CHANGELOG.md](CHANGELOG.md).

## Install

keel needs `git` and [uv](https://docs.astral.sh/uv/) (or pipx).

```bash
curl -fsSL https://raw.githubusercontent.com/brizenchi/keel/main/install.sh | sh
```

This places a single script at `~/.local/bin/keel`. Every project also gets its
own copy at `.keel/bin/keel`, so teammates can run it without a global install.

## Documentation

- [CLI reference](docs/cli.md)
- [Configuration (`keel.yml` & presets)](docs/configuration.md)
- [Components](docs/components.md)
- [Reusable workflows](docs/workflows.md)
- [Migration guides (2.x → 3.x, dev-standards 1.x → 2.x)](docs/migration.md)

## Versioning

Releases are tagged `vX.Y.Z` and follow [Semantic Versioning](https://semver.org/).
Generated workflows reference `@v3`, a branch that tracks the latest 3.x
release; projects record the exact installed tag in `.keel/answers.yml`. The `v2`
branch stays at the last 2.x release for projects that have not upgraded.
See [CHANGELOG.md](CHANGELOG.md).

## Contributing

Issues and pull requests are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md).
Please report security issues privately as described in [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE) © brizenchi
