<div align="center">

# keel

**One `keel.yml` + built-in presets + 6 commands — GitHub code & notification reliability for any Git repository.**

[![CI](https://github.com/brizenchi/keel/actions/workflows/ci.yml/badge.svg)](https://github.com/brizenchi/keel/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/brizenchi/keel?sort=semver)](https://github.com/brizenchi/keel/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

English · [简体中文](README.zh-CN.md)

</div>

keel manages **GitHub-layer code reliability and notification reliability** using
only the `keel` CLI, Git, native GitHub features (Issues, PRs, Actions, Rulesets,
Releases, Secrets), and standard webhooks (Feishu, Slack, HTTP) — **zero extra
third-party SaaS platforms**.

## One config (`keel.yml`)

```yaml
# yaml-language-server: $schema=.keel/schema.json
version: 1
presets: [go-backend, feishu-alerts]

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

notify:
  provider: feishu
  on_main_fail: p0_prod
```

`.keel/schema.json` provides instant editor autocompletion and red-squiggle
validation in VS Code, Cursor, and JetBrains.

## 6 core commands

```bash
# 1. Initialize with auto-detected languages or explicit presets
keel init --preset go-backend,feishu-alerts

# 2. Edit keel.yml, then sync workflows, module AGENTS.md & GitHub rulesets
keel sync --github --dry-run      # drop --dry-run to apply ruleset

# 3. Validate keel.yml + architecture boundaries + constraints (+ legacy baselines)
keel check                        # --baseline to snapshot debt, --prune to tighten
keel check --probes --dry-run     # run synthetic probes & preview alert payloads

# 4. End-to-end test Feishu / Slack / HTTP delivery (retries, code==0 receipt, HMAC sign, fallback)
keel notify-test --route p0_prod --dry-run

# 5. Inspect version, presets, baseline debt & unsynced keel.yml drift
keel status

# 6. Upgrade keel with three-way merge (preserves keel.yml & .keel/baselines.txt)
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
| `feishu-alerts` | `notify.provider: feishu`, `on_main_fail: p0_prod`, 5 standard route slots + `heartbeat` |
| `slack-alerts` | Same alert routing with `notify.provider: slack` |
| `production-service` | Enables `release` (post-deploy verify: health endpoints + new Sentry issues, auto-rollback) and `probes` (scheduled GitHub Actions probes / Dead-Man's-Switch) |

Override or disable any preset rule directly in `keel.yml`:
`rules: { logging-contract-go: { enabled: false } }`.

## Why keel

- **GitHub-layer focus, zero SaaS.** Single `verify` aggregate gate (1 check in
  GitHub ruleset), draft PR skipping, `ci-guards` timeout checks, PR contract &
  issue forms, and default-branch CI failure alerts.
- **Extensible by editing YAML.** Add custom GitHub Actions under `actions:`,
  static Go/TS/Python import prohibitions under `architecture.forbid:`, and
  `pattern`, `path-immutable`, `co-change`, or `root-guard` rules under `rules:`,
  then run `keel sync`.
- **Single monotonic baseline.** `.keel/baselines.txt` holds grandfathered `arch|`
  and `rule|` debt so legacy repositories adopt immediately (`keel check --baseline`)
  and debt only goes down (`keel check --prune`).
- **Reliable notifications.** `.github/workflows/notify.yml` + `keel notify-test`
  enforce exponential backoff retries, strict Feishu JSON receipt checks
  (`code == 0` / `StatusCode == 0`), optional Feishu HMAC-SHA256 signing
  (`FEISHU_SIGN_SECRET`), and `ALERT_WEBHOOK_FALLBACK` failover.
- **Yours to edit, safe to upgrade.** `keel update` performs a Copier three-way
  merge while leaving `keel.yml`, `.keel/baselines.txt`, `docs/ARCHITECTURE_MAP.md`,
  `PROJECT.md`, `CODEOWNERS`, and `<dir>/AGENTS.md` untouched.

## `keel` vs `keel-stack`

`keel` manages **GitHub code reliability and release governance**; `keel-stack`
(a separate repository) manages **service health** with hosted services (Sentry,
Better Stack, Feishu) through `keel-stack plan` / `apply` / `verify`. keel never
touches production servers.

`keel.yml` is the single place a service is described:

1. **health.yml (keel → keel-stack)**: with a `service` block, `keel sync` generates
   keel-stack's health contract (default `ops/health.yml`, marked "generated by keel,
   do not edit"); `keel check` fails when it is out of date.
2. **Post-deploy check (managed mode)**: the release workflow probes the health and
   readiness endpoints, then counts new Sentry issues in the release for N minutes
   (default 10 minutes, 0 new issues); a failure rolls back and sends a P0 alert.
   No Prometheus needed.
3. **Deploy markers**: the release is registered in Sentry in the project health.yml
   names, which keel-stack checks for level L3.
4. **Drift check (optional)**: `service.keel_stack.plan_in_ci: true` adds a CI job
   running `keel-stack plan --fail-on drift`. keel-stack is a private repository, so
   this job needs a `KEEL_STACK_TOKEN` secret with read access to it; everything
   else here works without keel-stack access.

```yaml
service:
  name: billing-api
  kind: api                    # api | worker | cron
  tier: critical
  level: L3
  base_url: https://billing.example.com   # probes: /healthz, /readyz
  providers:
    errors: { provider: sentry, project: billing-api }
    uptime: betterstack
    notify: { provider: feishu, route: p0_prod }
    deploy_markers: sentry
```

See [docs/service-health.md](docs/service-health.md) for every field, the generated
file and the GitHub secrets. The self-hosted path is still available as an option:
`service.slo` + `observability.export_alert_rules` export Prometheus alert rules to
`ops/keel-alert-rules.yml`, Grafana deployment annotations (`GRAFANA_*`), and a PromQL
post-deploy gate (`observability.verify_promql`, `PROMQL_URL`).

When paired with `keel-stack`, the `probes` component serves as an external
**Dead-Man's-Switch** (monitoring whether the observability stack itself is reachable);
without `keel-stack`, it provides lightweight external synthetic uptime monitoring.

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
- [Service health (`health.yml`, post-deploy check, keel-stack)](docs/service-health.md)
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
