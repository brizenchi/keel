# CLI reference

`keel` is a single bash script installed globally by [`install.sh`](../install.sh)
and copied into every project as `.keel/bin/keel`. It drives
[Copier](https://copier.readthedocs.io/) (through `uvx` or `pipx`), Python3
standard tooling, and the GitHub CLI.

Requirements: `git`, `uv` or `pipx`, and `python3` with PyYAML or `uv`.
Optional: `lefthook`, `gitleaks`, `gh`.

## Core commands

### `keel init [--preset p1,p2] [--version REF] [--defaults] [-- COPIER_ARGS]`

Initializes `keel.yml`, `.keel/schema.json`, `.keel/baselines.txt`, and the
selected GitHub workflows in the current repository. Automatically detects the
GitHub `owner/name` from `origin` and root languages (`go.mod`, `package.json`,
`pyproject.toml` / `requirements.txt`).

| Option | Meaning |
| --- | --- |
| `--preset p1,p2` | Non-interactive init using built-in presets (e.g. `go-backend,feishu-alerts`) |
| `--version REF` | Install a specific release tag (default: latest tag) |
| `--defaults` | Use defaults (plus detected root languages when no extra `--data` is given) |
| `-- ARGS` | Extra Copier arguments, e.g. `--data 'languages=["go"]'` |

### `keel sync [--github] [--dry-run] [--solo] [--approvals N] [--no-admin-bypass] [--repo owner/name]`

Validates root `keel.yml` against the schema, expands active `presets`, updates
`.keel/answers.yml`, and deterministically re-renders `.github/workflows/*` and
`.keel/required-checks.txt` without changing the installed keel version.

- Allows `keel.yml` and `.keel/baselines.txt` to have uncommitted edits so you can
  edit `keel.yml` and run `keel sync` immediately, then review one clean `git diff`.
- Scaffolds missing `<path>/AGENTS.md` guides for every entry in
  `architecture.modules` (never overwrites existing files).
- When `service.observability.export_alert_rules: true`, generates Prometheus /
  VictoriaMetrics alerting rules at `ops/keel-alert-rules.yml` (and cleans it up
  when disabled).
- With `--github`, also idempotently applies repository settings and the `keel`
  branch ruleset (`--dry-run` previews without changing GitHub).

### `keel check [options]`

Unified verification command backed by `keel.yml` (merged with active `presets`)
and `.keel/baselines.txt`. Used identically locally and in GitHub Actions.

| Option | Meaning |
| --- | --- |
| *(default)* | Validate `keel.yml` schema + architecture import boundaries + all constraint rules |
| `--baseline` | Scan tracked files and snapshot existing `arch\|` and `rule\|` debt into `.keel/baselines.txt` |
| `--prune` | Remove fixed entries from `.keel/baselines.txt` (monotonic: never adds new violations) |
| `--strict-prune` | Fail if `.keel/baselines.txt` contains fixed entries that can be pruned |
| `--base REF` | Base git ref for `path-immutable` and `co-change` diff checks |
| `--only schema,arch,rules,probes` | Run only the specified check subset |
| `--probes` | Shorthand for `--only schema,probes` (run synthetic probes from `keel.yml`) |
| `--dry-run` | With `--probes`: run checks and print Feishu/Slack/webhook alert payloads without sending |
| `--heartbeat` | With `--probes`: send an optional summary to the `heartbeat` route (never `p0_prod`) |
| `--state FILE` | Persist probe anti-flap state JSON (`OK->FAIL` firing, `FAIL->OK` resolved, hourly ongoing) |

### `keel notify-test [--route p0_prod] [--provider feishu|slack|webhook] [--dry-run] [--url URL] [--fallback-url URL] [--sign-secret SECRET]`

End-to-end self-test for the reliable notification layer configured under
`notify:` in `keel.yml`:

- Exponential backoff retries on network errors, HTTP 429, and HTTP 5xx;
- Strict Feishu JSON receipt verification (`code == 0` or `StatusCode == 0`);
- Optional Feishu HMAC-SHA256 signing via `FEISHU_SIGN_SECRET`;
- Automatic failover to `ALERT_WEBHOOK_FALLBACK` when primary delivery fails.

### `keel update [REF]`

Moves to the latest release (or `REF`) via Copier three-way merge. Preserves
`keel.yml`, `.keel/baselines.txt`, `docs/ARCHITECTURE_MAP.md`, `PROJECT.md`,
`CODEOWNERS`, `SECURITY.md`, `CLAUDE.md`, `.gitignore`, and all `<dir>/AGENTS.md`
while updating `.keel/schema.json`, `.keel/bin/keel`, and managed workflows.

### `keel status`

Displays installed template version and available updates, repository/branch,
active `presets`, CI gate mode and custom `actions` count, active architecture
and constraint rule counts, remaining debt in `.keel/baselines.txt` (`arch` vs
`rule`), **whether `keel.yml` has unsynced drift**, local hooks, and GitHub
ruleset status.

## Advanced / compatibility commands

Retained from keel v2.x so existing scripts continue to work unchanged:

| Command | Purpose |
| --- | --- |
| `keel doctor` | Check required (`git`, `uv`/`pipx`) and optional (`lefthook`, `gitleaks`, `gh`) tools |
| `keel hooks` | Run `lefthook install` for `lefthook.yml` |
| `keel github [...]` | Apply GitHub repository settings and `keel` branch ruleset directly |
| `keel config` | Re-answer Copier questions interactively |
| `keel components` | List components and their on/off state |
| `keel enable\|disable <c>...` | Toggle components directly in `.keel/answers.yml` |
| `keel set <k>=<v>...` | Change answers directly in `.keel/answers.yml` |
| `keel add\|remove <list> ...` | Edit list answers (`go_modules`, `node_projects`, `python_projects`, `commit_scopes`, `custom_actions`) |
| `keel lint-commit [FILE \| -m MSG]` | Validate a Conventional Commits subject (≤ 72 chars) |

## Environment

| Variable | Default | Purpose |
| --- | --- | --- |
| `KEEL_SOURCE` | `gh:brizenchi/keel` | Template source; a local path or fork works |
| `KEEL_COPIER_SPEC` | `copier>=9.4,<10` | Copier version used |
| `NO_COLOR` | | Disable coloured output |
| `FEISHU_SIGN_SECRET` | | Optional Feishu custom bot HMAC-SHA256 signing secret |
| `ALERT_WEBHOOK_FALLBACK` | | Optional fallback webhook URL if primary delivery fails |
| `KEEL_VERSION`, `KEEL_INSTALL_DIR` | latest release, `~/.local/bin` | Used by `install.sh` (verified against `SHA256SUMS`) |
| `KEEL_REF` | | `install.sh` only: install from a branch or commit (no checksum) |
