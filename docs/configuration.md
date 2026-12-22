# Configuration

Answers are stored in `.keel/answers.yml`. Change them with `keel set`,
`keel add`, `keel remove`, `keel enable`, `keel disable` or `keel config` —
not by editing the file, which also records the installed version.

| Answer | Type | Default | Meaning |
| --- | --- | --- | --- |
| `project_name` | string | directory name | Used in documents |
| `github_repo` | `owner/name` | from `origin` | Used by `keel github`, `SECURITY.md`, issue templates, docs |
| `default_branch` | string | `main` | CI triggers, release ref default, and branch rules |
| `components` | list | default set (see [components.md](components.md)) | Enabled components (`release` and `probes` are opt-in) |
| `backend` | bool | `true` | Backend / web service standards, `AGENTS.md` rules, and SQL ratchets |
| `languages` | list of `go`, `node`, `python` | `[]` | Selects per-language docs, CI jobs, ratchets and hooks |
| `go_modules` | list | `[{dir: "."}]` | `{dir, packages?, lint?, lint_version?}` |
| `node_projects` | list | `[{dir: "."}]` | `{dir, scripts?, node_version?, package_manager?}` |
| `python_projects` | list | `[{dir: "."}]` | `{dir, python_version?, test_command?}` |
| `custom_actions` | list | `[]` | `{name, run? \| uses?, working_directory?, paths?, required?, timeout?}` wired into `keel.yml` and `verify` |
| `codeowners` | string | `@<owner>` | Default owners in `CODEOWNERS` |
| `commit_scopes` | list | `[]` | Suggested scopes shown in the Git workflow document |
| `require_linked_issue` | bool | `false` | Require PR bodies to link an issue (`Closes #N` or issue URL) in `pr-contract` and Claude Code `guard.sh` |
| `ci_mode` | `standalone` \| `reusable` | `standalone` | See below |
| `ci_caller_job` | string | `keel` | Job id that calls `keel.yml` in reusable mode |
| `ci_aggregate_gate` | bool | `true` | Aggregate all enabled CI checks into a single `verify` job so `.keel/required-checks.txt` only locks 1 check (`verify` or `<caller> / verify`); set `false` for individual per-job checks |
| `ci_skip_draft` | bool | `true` | Skip expensive build, test, secret-scan and ratchet jobs on draft PRs until marked ready for review |
| `alert_provider` | `feishu` \| `slack` \| `webhook` | `feishu` | Alert webhook payload format used by default-branch CI failure alerts, `release`, and `probes` |

## Per-module options

### Go (`go_modules`)

| Key | Default | |
| --- | --- | --- |
| `dir` | — | Module directory (where `go.mod` lives) |
| `packages` | `./...` | Space-separated patterns for vet, test, lint, govulncheck |
| `lint` | `true` | Run golangci-lint |
| `lint_version` | `v2.5.0` | `v1.x` or `v2.x`, matching your `.golangci.yml` format |

### Node (`node_projects`)

| Key | Default | |
| --- | --- | --- |
| `dir` | — | Directory with `package.json` |
| `scripts` | `lint test build` | Package scripts to run in order; missing ones are skipped |
| `node_version` | `22` | |
| `package_manager` | auto | `npm`, `pnpm` or `yarn`; auto prefers the lockfile, npm first |

### Python (`python_projects`)

| Key | Default | |
| --- | --- | --- |
| `dir` | — | Project directory |
| `python_version` | `3.12` | |
| `test_command` | auto | Default runs `pytest` when tests exist |

### Custom actions (`custom_actions`)

Manage entries with `keel action add/list/remove` or `keel add/remove custom_actions`.

| Key | Default | |
| --- | --- | --- |
| `name` | — | Slug identifier (rendered as job `action-<name>`) |
| `run` | — | Inline shell command (mutually exclusive with `uses`) |
| `uses` | — | Reusable workflow reference, e.g. `./.github/workflows/e2e.yml` |
| `working_directory` | `.` | Working directory for `run` |
| `paths` | `[]` | Optional glob list; skips safely when no changed file matches (does not block `verify`) |
| `required` | `true` | When `true`, included in `verify` (and `.keel/required-checks.txt` when `ci_aggregate_gate: false`); when `false`, reports status without blocking merge |
| `timeout` | `15` | `timeout-minutes` for `run` jobs (satisfies `ci-guards`) |

## CI modes & gate options

**standalone** — `.github/workflows/keel.yml` runs on pull requests (`opened`,
`synchronize`, `reopened`, `edited`, `ready_for_review`, `converted_to_draft`)
and pushes to the default branch.

**reusable** — `keel.yml` only runs when your own workflow calls it, so other
jobs (a deploy, for example) can depend on it:

```yaml
jobs:
  keel:
    uses: ./.github/workflows/keel.yml
  deploy:
    needs: [keel]
    # …
```

With `ci_aggregate_gate: true` (the default), `.keel/required-checks.txt` lists
only `verify` (or `keel / verify` in reusable mode). Adding or removing
languages and components no longer requires re-applying the GitHub branch
ruleset. Set `keel set ci_aggregate_gate=false` to list every individual check
instead.
