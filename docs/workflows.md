# Reusable workflows

The generated `.github/workflows/keel.yml` and `.github/workflows/release.yml`
call these workflows, and you can call them directly from any repository
without installing the template:

```yaml
jobs:
  go:
    uses: brizenchi/keel/.github/workflows/go.yml@v2
    with:
      working-directory: backend
```

`@v2` is a branch that always points at the latest 2.x release. Pin a tag
(`@v2.0.0`) or a commit SHA for fully reproducible builds.

## `pr-title.yml`

| Job | Runs on | Inputs |
| --- | --- | --- |
| `pr-title` | pull requests only | `types` — allowed types as a regex alternation (default `feat\|fix\|perf\|refactor\|docs\|test\|build\|ci\|chore\|revert`) |

Fails unless the title matches `type(scope)!: subject` with a subject of at
most 72 characters. The title is passed through the environment, never
interpolated into the script.

## `pr-contract.yml`

| Job | Runs on | Inputs |
| --- | --- | --- |
| `pr-contract` | pull requests only | `require-linked-issue` (`false`), `required-sections` (`What and why,Impact and risk`) |

Checks that every required level-2 heading (`## ...`) is present and contains
substantive content (not empty, HTML comments only, untouched template
checkboxes, or placeholders like `N/A`, `None`, `TODO`). When
`require-linked-issue: true`, also requires `Closes/Fixes/Resolves #<number>`
or a full GitHub issue URL outside HTML comments. Uses Python3 stdlib only,
with PR text passed through environment variables.

## `ci-guards.yml`

| Job | Inputs |
| --- | --- |
| `ci-guards` | `max-timeout-minutes` (`60`), `workflows-dir` (`.github/workflows`) |

Inspects every PR-triggered or reusable workflow file and fails if any runner
job (`runs-on:`) omits `timeout-minutes` or exceeds `max-timeout-minutes`,
preventing hung jobs from stalling pull requests for GitHub's 360-minute
default.

## `ratchets.yml`

| Job | Inputs |
| --- | --- |
| `ratchets` | `config` (`keel.yml`), `baseline` (`.keel/baselines.txt`), `strict-prune` (`false`) |

Runs `.keel/bin/keel check --only schema,rules` with full git history so
preset-merged `pattern`, `path-immutable`, `co-change`, and `root-guard` rules
are evaluated identically locally and in GitHub Actions against `.keel/baselines.txt`.

## `architecture.yml`

| Job | Inputs |
| --- | --- |
| `architecture` | `config` (`keel.yml`), `baseline` (`.keel/baselines.txt`), `strict-prune` (`false`) |

Runs `.keel/bin/keel check --only schema,arch` to statically enforce Go,
TypeScript/JS, and Python module import boundaries declared under `architecture.forbid`
in `keel.yml` against `.keel/baselines.txt`.

## `notify.yml`

| Job | Inputs | Secrets |
| --- | --- | --- |
| `notify` | `provider` (`feishu` \| `slack` \| `webhook`), `title`, `message`, `severity` (`P0`), `event` (`alert`), `color` (`red`), `retries` (`3`), `retry-delay-seconds` (`2`), `fail-on-error` (`true`) | `webhook_url`, `fallback_webhook_url`, `feishu_sign_secret` |

Reliable zero-dependency Python3 notification delivery used by default-branch CI
failure alerts (`keel.yml`) and release / rollback notifications (`release.yml`):
exponential backoff retries (network, 5xx, 429), strict Feishu JSON receipt
verification (`code == 0` or `StatusCode == 0`), optional Feishu HMAC-SHA256
signing, automatic fallback failover, and GitHub Step Summary delivery receipts.
Skips gracefully when no webhook secret is configured.

## `post-deploy-verify.yml`

| Job | Inputs | Secrets |
| --- | --- | --- |
| `verify` | `health-url` (`""`), `ready-url` (`""`), `expect-status` (`"200"`), `expect-body` (`""`), `max-latency-ms` (`5000`), `timeout-seconds` (`10`), `retries` (`3`), `retry-interval-seconds` (`5`), `sentry-project` (`""`), `sentry-release` (`""`), `sentry-org` (`""`), `sentry-url` (`https://sentry.io`), `sentry-environment` (`""`), `sentry-tag-key` (`""`), `sentry-tag-value` (`""`), `sentry-window-minutes` (`10`), `sentry-max-new-issues` (`0`), `sentry-poll-seconds` (`60`), `promql-url` (`""`), `promql-query` (`""`), `promql-max-value` (`0.05`), `promql-wait-seconds` (`0`), `smoke-cmd` (`""`), `require-check` (`false`) | `sentry_auth_token`, `sentry_org`, `sentry_url`, `promql_token` |

Each check runs only when it is configured, in this order:

1. **HTTP probes**: zero-dependency Python3 liveness/readiness checks (`/healthz`, `/readyz`).
2. **PromQL gate** (optional, self-hosted keel-stack): `GET /api/v1/query`, treating
   0 samples on cold services as 0 and failing if any finite sample exceeds `promql-max-value`.
3. **Sentry new-issue gate** (managed mode, when `sentry-project` and `sentry-release`
   are set): watches the release for `sentry-window-minutes` (0 to 30; 0 checks once),
   polling every `sentry-poll-seconds`, and fails as soon as more than
   `sentry-max-new-issues` unresolved issues were first seen in the release
   (`is:unresolved firstRelease:"<release>"`, plus `environment:` and
   `<tag-key>:"<tag-value>"` when given). Fails when the token is rejected or Sentry
   could not be read at all during the window. The token needs `event:read`.
4. **Smoke command**.

Used by `.github/workflows/release.yml` to verify production before promoting a
release; a failure rolls back and sends a P0 alert. Managed mode needs no
Prometheus: health endpoints plus Sentry. See [service-health.md](service-health.md#post-deploy-check-managed-mode).

## `secrets.yml`

| Job | Inputs |
| --- | --- |
| `gitleaks` | `gitleaks-version` (default `8.30.1`) |

Scans the full history. Uses the caller's `.gitleaks.toml` and
`.gitleaksignore` when present.

## `go.yml`

| Job | What it does |
| --- | --- |
| `check` | `gofmt -s -l`, `go vet`, `go test -race -cover` |
| `lint` | golangci-lint (v1 or v2 action chosen from `lint-version`), using the module's or repository's `.golangci.yml` |
| `vuln` | govulncheck — non-blocking unless `vuln-blocking: true` |

Inputs: `working-directory` (`.`), `packages` (`./...`), `go-version-file`
(`<dir>/go.mod`), `lint` (`true`), `lint-version` (`v2.5.0`), `vuln-blocking` (`false`).

## `node.yml`

| Job | What it does |
| --- | --- |
| `check` | Install with the package manager, then run each script in `scripts` that exists |
| `audit` | Production dependency audit, high severity — non-blocking unless `audit-blocking: true` |

Inputs: `working-directory` (`.`), `node-version` (`22`), `scripts`
(`lint test build`), `package-manager` (`auto`), `audit-blocking` (`false`).

## `python.yml`

| Job | What it does |
| --- | --- |
| `check` | `ruff check`, `ruff format --check`, install (uv), tests |
| `audit` | pip-audit of `uv.lock` or `requirements.txt` — non-blocking unless `audit-blocking: true` |

Inputs: `working-directory` (`.`), `python-version` (`3.12`), `test-command`
(auto: pytest when tests exist), `audit-blocking` (`false`).

## Why audits do not block by default

When `keel.yml` is called from a pipeline (`ci_mode: reusable`), a failed job
fails the whole call and blocks everything that `needs:` it. A vulnerability
published today in a dependency should not stop an unrelated hotfix from
shipping, so audit jobs report without failing unless you opt in.
