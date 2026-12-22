# Configuration (`keel.yml` & Presets)

All project configuration lives in a single root file: **`keel.yml`**, backed by
**`.keel/schema.json`** for IDE autocompletion and validation. Edit `keel.yml`
and run `keel sync` to update generated workflows and module guides.

Copier's internal state is stored in `.keel/answers.yml` (managed automatically
by `keel init`, `keel sync`, and `keel update`).

## Built-in presets

List one or more presets under `presets:` in `keel.yml` (or pass `--preset` to
`keel init`). Explicit fields in `keel.yml` always override preset defaults.

| Preset | Effect |
| --- | --- |
| `go-backend` | Enables `backend: true`, Go CI checks, SQL string-concat & immutable-migration rules, no production `fmt.Print*`, no test `time.Sleep` |
| `node-web` | Enables Node/TS CI checks, no production `console.log`, no test `setTimeout` polling |
| `python-service` | Enables `backend: true`, Python CI checks, SQL string-concat & immutable-migration rules, no production `print()`, no test `time.sleep` |
| `docker-service` | Multi-stage Dockerfile static checks: final stage requires `HEALTHCHECK` (not `NONE`) and non-root `USER` |
| `observability` | Blocks high-cardinality IDs (`user_id`, `tenant_id`, `request_id`, `trace_id`, `session_id`, `email`, `raw_url`) in Metrics labels + enforces structured logging |
| `strict-pr` | Enables `issue-templates`, `pr-contract`, and `github.require_issue: true` |
| `feishu-alerts` | Sets `notify.provider: feishu`, `on_main_fail: p0_prod`, and 5 standard route slots (`p0_prod`, `release_git`, `data_pipeline`, `db_errors`, `ext_api`) + `heartbeat` |
| `slack-alerts` | Same alert routing with `notify.provider: slack` |
| `production-service` | Enables opt-in `release` and `probes` components |

## `keel.yml` reference

| Section | Key fields | Meaning |
| --- | --- | --- |
| `version` | `1` | Schema version (required) |
| `presets` | list of preset names | Built-in presets applied before explicit overrides |
| `github` | `repo`, `branch`, `require_issue`, `aggregate_gate`, `skip_draft`, `ci_mode`, `ci_caller_job`, `codeowners`, `commit_scopes` | GitHub repository settings, PR issue requirement, single `verify` gate (default `true`), draft skipping (default `true`), standalone vs reusable CI |
| `components` | list of component names | Enabled components — see [components.md](components.md) |
| `backend` | `true` \| `false` | Backend / web service standards and SQL rules |
| `languages` | `go`, `node`, `python` | Per-module/project lists (`dir`, plus language-specific options below) |
| `actions` | map `<name>: {run \| uses, dir?, paths?, required?, timeout?}` | Extra GitHub Actions rendered as `action-<name>` and wired into `verify` (`required: false` reports status without blocking merge) |
| `architecture` | `exclude`, `modules: [{path, owner?, summary?}]`, `forbid: [{id, from, import, reason?, enabled?}]` | Static Go/TS/JS/Python import boundary checks and `<path>/AGENTS.md` module guides |
| `rules` | map `<id>: {type, enabled?, check?, pattern?, include?, exclude?, when?, require?, allow?, reason?}` | Extensible constraints (`pattern`, `path-immutable`, `co-change`, `root-guard`, `dockerfile`) merged over presets; set `{ enabled: false }` to turn off a preset rule |
| `release` | `health_url`, `expect_status`, `expect_body`, `smoke_cmd` | Default post-deploy verification settings for `.github/workflows/release.yml` (overridable via GitHub Repository Variables) |
| `service` | `name`, `namespace`, `kind`, `tier`, `level`, `owner`, `runbook`, `base_url`, `health_path`, `ready_path`, `probes`, `alert_route`, `providers`, `objectives`, `dependencies`, `heartbeats`, `context`, `health_file`, `slo`, `observability` | The service itself. `keel sync` generates keel-stack's `health.yml` from it (default `ops/health.yml`); the release workflow reads it for post-deploy checks. `slo` + `observability.export_alert_rules` keep the optional self-hosted PromQL alerts. See [service-health.md](service-health.md) |
| `notify` | `provider`, `on_main_fail`, `retries`, `retry_delay_seconds`, `routes` | Reliable webhook delivery (`feishu` \| `slack` \| `webhook`), default-branch failure route, and secret env mappings |
| `probes` | `repeat_alert_minutes`, `endpoints`, `vendors` | Declarative synthetic probes (Dead-Man's-Switch with `keel-stack`, or standalone external uptime probes) |

## Per-language options (`languages:`)

- **Go (`languages.go`)**: `{ dir, packages? ("./..."), lint? (true), lint_version? ("v2.5.0") }`
- **Node (`languages.node`)**: `{ dir, scripts? ("lint test build"), node_version? ("22"), package_manager? ("auto"|"npm"|"pnpm"|"yarn") }`
- **Python (`languages.python`)**: `{ dir, python_version? ("3.12"), test_command? ("") }`

## CI modes & gate options

- **`github.ci_mode: standalone`** (default): `.github/workflows/keel.yml` runs on
  pull requests (`opened`, `synchronize`, `reopened`, `edited`, `ready_for_review`,
  `converted_to_draft`) and pushes to `github.branch`.
- **`github.ci_mode: reusable`**: `keel.yml` triggers only via `workflow_call`,
  so your own pipeline can declare `needs: [keel]` before deploying.
- **`github.aggregate_gate: true`** (default): `.keel/required-checks.txt` locks
  a single check (`verify`, or `<caller> / verify` in reusable mode). Adding or
  removing languages, components, or custom `actions` never requires editing the
  GitHub branch ruleset. Set `aggregate_gate: false` to list individual checks.
