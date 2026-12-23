#!/usr/bin/env bash
# keel self-test.
#
# Snapshots the working tree (including uncommitted changes) into a throwaway
# Git repository, then exercises the CLI and the rendered output:
# keel.yml + JSON Schema + built-in presets, keel init / sync / check /
# notify-test / status / update, custom actions, Go/TS/Python architecture
# boundaries, 4-type constraints engine, unified monotonic baselines,
# PR contract, CI guards, release & post-deploy verify, synthetic probes,
# reliable notifications (retries, Feishu code!=0, HMAC signing, fallback),
# compatibility commands, and install.sh checksum verification.
#
# Requires: uv, git, python3, actionlint, shellcheck.
# The CLI runs under $KEEL_TEST_BASH (default /bin/bash, i.e. bash 3.2 on
# macOS) to keep it compatible with the oldest shell users are likely to have.
set -euo pipefail

# Fail fast with one clear message instead of a page of ✗ lines when a tool is missing.
missing=()
for tool in git python3 actionlint shellcheck; do
  command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
done
python3 -c 'import yaml' >/dev/null 2>&1 || missing+=("python3 module: yaml (PyYAML)")
python3 -c 'import jsonschema' >/dev/null 2>&1 || missing+=("python3 module: jsonschema")
if [ ${#missing[@]} -gt 0 ]; then
  echo "tests/run.sh: missing requirements:" >&2
  printf '  - %s\n' "${missing[@]}" >&2
  echo "Run it as: uv run --no-project --with pyyaml --with jsonschema -- bash tests/run.sh (see CONTRIBUTING.md)" >&2
  exit 2
fi

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
test_bash=${KEEL_TEST_BASH:-/bin/bash}
fail=0
pass() { printf '  \033[32m✓\033[0m %s\n' "$1"; }
bad() { printf '  \033[31m✗ %s\033[0m\n' "$1"; fail=1; }
check() { if eval "$2"; then pass "$1"; else bad "$1"; fi; }
gitc() { git -c user.name=test -c user.email=test@example.test "$@"; }

export NO_COLOR=1
export KEEL_SOURCE="$work/tpl"
keel() { "$test_bash" "$repo/template/.keel/bin/keel" "$@"; }

snapshot() { # copy tracked + untracked (non-ignored) files into a tagged repo
  local dir=$1 tag=$2 f
  rm -rf "$dir"; mkdir -p "$dir"
  (cd "$repo" && git ls-files -co --exclude-standard) | while IFS= read -r f; do
    [ -e "$repo/$f" ] || continue
    mkdir -p "$dir/$(dirname "$f")"; cp -p "$repo/$f" "$dir/$f"
  done
  (cd "$dir" && git init -q -b main && git add -A && gitc commit -qm snapshot && git tag "$tag")
}

new_repo() { # new_repo <name> -> path of an empty repo with one commit
  local d="$work/out/$1"
  mkdir -p "$d"
  (cd "$d" && git init -q -b main && gitc commit -q --allow-empty -m "chore: init" \
    && git remote add origin "git@github.com:acme/$1.git")
  echo "$d"
}

commit_all() { (cd "$1" && git add -A && gitc commit -qm "chore: keel change" >/dev/null); }

lint_output() { # lint_output <dir>
  local dst=$1
  if grep -rlE '\[\[ |\[% |%\]' "$dst" --exclude-dir=.git --exclude=.gitleaks.toml --exclude=keel >/dev/null 2>&1; then
    bad "unrendered template syntax: $(grep -rlE '\[\[ |\[% |%\]' "$dst" --exclude-dir=.git --exclude=.gitleaks.toml --exclude=keel | tr '\n' ' ')"
  else pass "no unrendered template syntax"; fi
  if (cd "$dst" && python3 - <<'PY'
import pathlib, re, sys
cjk = re.compile(r"[\u4e00-\u9fff]")
bad = [str(p) for p in pathlib.Path('.').rglob('*') if p.is_file() and '.git' not in p.parts
       and cjk.search(p.read_text(errors='ignore'))]
print("\n".join(bad)); sys.exit(1 if bad else 0)
PY
  ); then pass "output is English only"; else bad "non-English text in output"; fi
  if (cd "$dst" && python3 - <<'PY'
import pathlib, sys, yaml
bad = []
for p in pathlib.Path('.').rglob('*.y*ml'):
    if '.git' in p.parts: continue
    try: yaml.safe_load(p.read_text())
    except Exception as e: bad.append(f"{p}: {e}")
print("\n".join(bad)); sys.exit(1 if bad else 0)
PY
  ); then pass "YAML valid"; else bad "invalid YAML"; fi
  if [ -f "$dst/.keel/schema.json" ]; then
    if python3 -c 'import json, sys; json.load(open(sys.argv[1]))' "$dst/.keel/schema.json"; then pass "schema.json valid JSON"; else bad "schema.json invalid"; fi
  fi
  if compgen -G "$dst/.github/workflows/*.yml" >/dev/null; then
    if (cd "$dst" && actionlint .github/workflows/*.yml); then pass "actionlint"; else bad "actionlint"; fi
  fi
  local scripts=("$dst/.keel/bin/keel")
  [ -d "$dst/.claude/hooks" ] && scripts+=("$dst"/.claude/hooks/*.sh)
  if shellcheck -x "${scripts[@]}"; then pass "shellcheck"; else bad "shellcheck"; fi
  if [ -d "$dst/docs" ] || [ -f "$dst/AGENTS.md" ]; then
    local targets=()
    for t in docs AGENTS.md SECURITY.md .github; do [ -e "$dst/$t" ] && targets+=("$t"); done
    if python3 "$repo/tests/linkcheck.py" "$dst" "${targets[@]}" >/dev/null; then pass "markdown links"
    else bad "broken links: $(python3 "$repo/tests/linkcheck.py" "$dst" "${targets[@]}" | head -3)"; fi
  fi
}

github_dry_run_checks() { # prints the number of required status checks in the dry run
  (cd "$1" && keel github --dry-run --repo acme/demo) | python3 -c '
import json, re, sys
text = sys.stdin.read()
blocks = re.findall(r"^\{.*?^\}", text, re.S | re.M)
assert len(blocks) == 2, f"expected 2 JSON payloads, got {len(blocks)}"
json.loads(blocks[0]); ruleset = json.loads(blocks[1])
assert ruleset["name"] == "keel"
print(sum(len(r["parameters"]["required_status_checks"]) for r in ruleset["rules"] if r["type"] == "required_status_checks"))'
}

extract_workflow_python() { # extract_workflow_python <workflow.yml> <step-name>
  python3 - "$1" "$2" <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
for job in (doc.get("jobs") or {}).values():
    for step in (job.get("steps") or []):
        if step.get("name") == sys.argv[2]:
            run = step["run"]
            start = run.index("<<'PY'\n") + len("<<'PY'\n")
            end = run.rindex("\nPY")
            print(run[start:end])
            sys.exit(0)
sys.exit(f"step {sys.argv[2]!r} not found in {sys.argv[1]}")
PY
}

# ---------------------------------------------------------------- static

echo "== static checks"
check "reusable workflows pass actionlint" "(cd '$repo' && actionlint .github/workflows/*.yml)"
check "shellcheck: CLI, install.sh, hooks" "shellcheck -x '$repo/template/.keel/bin/keel' '$repo/install.sh' '$repo'/template/*/hooks/*.sh"
check "CLI parses with $test_bash" "'$test_bash' -n '$repo/template/.keel/bin/keel'"
check "schema.json is valid JSON" "python3 -c 'import json; json.load(open(\"$repo/template/.keel/schema.json\"))'"
check "repo markdown links pass" "python3 '$repo/tests/linkcheck.py' '$repo' README.md README.zh-CN.md docs CHANGELOG.md >/dev/null"
check "CHANGELOG has a section for the CLI version" \
  "grep -q \"^## \\[\$(sed -n 's/^KEEL_CLI_VERSION=\"\\(.*\\)\"\$/\\1/p' '$repo/template/.keel/bin/keel')\\]\" '$repo/CHANGELOG.md'"

echo "== lint-commit"
for ok in "feat(api): add pagination" "fix: correct typo" "feat(auth)!: require PKCE" "docs(standards): 补充规范" "Merge branch 'main'"; do
  check "accepts: $ok" "keel lint-commit -m \"$ok\" >/dev/null"
done
for no in "update stuff" "feat" "Feat(api): x" "feat(api):nospace" "feat: $(printf 'x%.0s' $(seq 1 80))"; do
  check "rejects: ${no:0:40}" "! keel lint-commit -m \"$no\" >/dev/null 2>&1"
done

echo "== help"
check "keel --help shows usage" "keel --help | grep -q 'Core commands'"
for c in init sync check notify-test update status github; do
  check "keel $c --help shows usage" "keel $c --help 2>&1 | grep -q 'Core commands'"
done

snapshot "$work/tpl" v2.0.0

# ---------------------------------------------------------------- init with presets & auto-detect

echo "== init: --preset go-backend,feishu-alerts,production-service,strict-pr"
d=$(new_repo preset_full)
(cd "$d" && keel init --preset go-backend,feishu-alerts,production-service,strict-pr >/dev/null)
for f in keel.yml .keel/schema.json .keel/baselines.txt .keel/answers.yml .keel/bin/keel \
         .keel/required-checks.txt .github/workflows/keel.yml .github/workflows/release.yml \
         .github/workflows/probes.yml .github/ISSUE_TEMPLATE/bug_report.yml \
         docs/ARCHITECTURE_MAP.md docs/standards/GO.md docs/standards/API_STANDARD.md; do
  check "generated $f" "[ -e '$d/$f' ]"
done
for legacy in .keel/architecture.yml .keel/ratchets.yml .keel/architecture-baseline.txt .keel/ratchet-baseline.txt ops/probes.yml; do
  check "no scattered legacy file $legacy" "[ ! -e '$d/$legacy' ]"
done
check "keel.yml references schema.json" "head -1 '$d/keel.yml' | grep -q 'yaml-language-server: \$schema=.keel/schema.json'"
check "strict-pr sets require_issue: true" "grep -q 'require_issue: true' '$d/keel.yml' && grep -q 'require-linked-issue: true' '$d/.github/workflows/keel.yml'"
check "production-service enables release and probes" "[ -f '$d/.github/workflows/release.yml' ] && [ -f '$d/.github/workflows/probes.yml' ]"
check "ARCHITECTURE_MAP.md is under 50 lines" "[ \"\$(wc -l < '$d/docs/ARCHITECTURE_MAP.md' | tr -d ' ')\" -lt 50 ]"
check "release.yml calls post-deploy-verify@v2 and notify@v2" \
  "grep -q 'post-deploy-verify.yml@v2' '$d/.github/workflows/release.yml' && grep -q 'notify.yml@v2' '$d/.github/workflows/release.yml' && grep -q 'cancel-in-progress: false' '$d/.github/workflows/release.yml'"
check "release.yml includes Grafana annotation and Sentry/GlitchTip release hooks" \
  "grep -q 'Push Grafana deployment annotation' '$d/.github/workflows/release.yml' && grep -q 'Register Sentry / GlitchTip release' '$d/.github/workflows/release.yml'"
check "probes.yml calls keel check --probes" "grep -q 'keel check' '$d/.github/workflows/probes.yml' && grep -q 'keel.yml' '$d/.github/workflows/probes.yml'"
lint_output "$d"
commit_all "$d"
out=$(cd "$d" && keel status)
check "status reports in sync with keel.yml" "grep -q 'sync: in sync with keel.yml' <<<\"\$out\""
check "status lists active presets" "grep -q 'go-backend' <<<\"\$out\" && grep -q 'feishu-alerts' <<<\"\$out\""
check "status reports missing git hooks" "grep -q 'git hooks not installed' <<<\"\$out\""
mkdir -p "$work/hooks" && printf '#!/bin/sh\n# lefthook\n' > "$work/hooks/pre-commit"
(cd "$d" && git config core.hooksPath "$work/hooks")
out=$(cd "$d" && keel status)
check "status finds hooks under core.hooksPath" "grep -q 'git hooks installed' <<<\"\$out\""
(cd "$d" && git config --unset core.hooksPath)

echo "== init: auto-detect root languages (go.mod + package.json)"
d=$(new_repo autodetect)
printf 'module example.com/demo\ngo 1.22\n' > "$d/go.mod"
printf '{"name":"demo"}\n' > "$d/package.json"
commit_all "$d"
(cd "$d" && keel init --defaults >/dev/null)
check "auto-detect adds go-backend and node-web presets" "grep -q 'go-backend' '$d/keel.yml' && grep -q 'node-web' '$d/keel.yml'"
check "auto-detect generates go and node CI jobs" "grep -q '^  go-root:' '$d/.github/workflows/keel.yml' && grep -q '^  node-root:' '$d/.github/workflows/keel.yml'"
check "required-checks locks only verify" "grep -qx 'verify' '$d/.keel/required-checks.txt' && [ \"\$(github_dry_run_checks '$d')\" = 1 ]"
check "default-branch CI failure notification job present" "grep -q '^  notify-failure:' '$d/.github/workflows/keel.yml' && grep -q 'notify.yml@v2' '$d/.github/workflows/keel.yml'"
check "keel-stack plan CI check is off by default" "[ ! -e '$d/.github/workflows/keel-stack-plan.yml' ] && [ ! -e '$d/ops/health.yml' ]"
lint_output "$d"

echo "== init: legacy per-check mode, minimal, backend=false, cionly, reusable"
d=$(new_repo legacy_checks)
(cd "$d" && keel init --defaults -- --data 'languages=["go","node"]' \
  --data ci_aggregate_gate=false --data ci_skip_draft=false \
  --data 'node_projects=[{"dir":"web","scripts":"verify","package_manager":"npm"}]' >/dev/null)
check "no verify job when ci_aggregate_gate=false" "! grep -q '^  verify:' '$d/.github/workflows/keel.yml'"
check "no draft skip when ci_skip_draft=false" "! grep -q 'pull_request.draft' '$d/.github/workflows/keel.yml'"
check "github dry run lists all 9 individual checks" "[ \"\$(github_dry_run_checks '$d')\" = 9 ]"
lint_output "$d"

d=$(new_repo minimal)
(cd "$d" && keel init --defaults -- --data 'components=["docs"]' >/dev/null)
for f in .github/workflows/keel.yml lefthook.yml .gitleaks.toml AGENTS.md .claude .keel/required-checks.txt SECURITY.md .github/CODEOWNERS .github/ISSUE_TEMPLATE; do
  check "not generated: $f" "[ ! -e '$d/$f' ]"
done
check "keel.yml and docs generated" "[ -f '$d/keel.yml' ] && [ -f '$d/docs/standards/README.md' ] && [ -f '$d/docs/ARCHITECTURE_MAP.md' ]"
check "no SECURITY.md link without security-policy" "! grep -q '(../../SECURITY.md)' '$d/docs/standards/SECURITY_STANDARD.md'"
lint_output "$d"

d=$(new_repo lib)
(cd "$d" && keel init --defaults -- --data 'languages=["python"]' --data backend=false >/dev/null)
for f in API_STANDARD.md DATABASE.md INCIDENT_RESPONSE.md; do
  check "not generated: docs/standards/$f" "[ ! -e '$d/docs/standards/$f' ]"
done
check "AGENTS.md has no HTTP API rules" "! grep -q 'HTTP APIs' '$d/AGENTS.md'"
check "PR template has no API/database items" "! grep -q 'Database changed' '$d/.github/pull_request_template.md'"
lint_output "$d"

d=$(new_repo cionly)
(cd "$d" && keel init --defaults -- --data 'components=["ci","hooks"]' >/dev/null)
check "no empty keel.yml workflow" "[ ! -e '$d/.github/workflows/keel.yml' ]"

d=$(new_repo mono)
(cd "$d" && keel init --defaults -- --data 'languages=["go","python"]' \
  --data 'go_modules=[{"dir":"."},{"dir":"services/api","lint":false,"packages":"./internal/..."}]' \
  --data 'python_projects=[{"dir":"tools/etl","test_command":"pytest -q"}]' \
  --data ci_mode=reusable --data ci_caller_job=checks --data 'commit_scopes=["api","etl"]' >/dev/null)
check "reusable trigger" "grep -q '^  workflow_call:' '$d/.github/workflows/keel.yml'"
check "prefixed aggregate verify check" "grep -qx 'checks / verify' '$d/.keel/required-checks.txt'"
check "ruff hook for python" "grep -q 'ruff-format' '$d/lefthook.yml'"
check "commit scopes documented" "grep -q '\`api\`' '$d/docs/standards/GIT_WORKFLOW.md'"
lint_output "$d"

# ---------------------------------------------------------------- keel sync & drift detection

echo "== sync: edit keel.yml -> drift detection -> custom actions & module AGENTS.md"
d=$(new_repo synctest)
(cd "$d" && keel init --preset go-backend,feishu-alerts >/dev/null)
cat > "$d/.github/workflows/bench.yml" <<'YAML'
name: bench
on:
  workflow_call:
jobs:
  bench:
    runs-on: ubuntu-latest
    timeout-minutes: 10
    steps:
      - run: echo bench
YAML
commit_all "$d"

cat > "$d/keel.yml" <<'YAML'
# yaml-language-server: $schema=.keel/schema.json
version: 1
presets: [go-backend, feishu-alerts]

github:
  repo: acme/synctest
  branch: develop
  require_issue: false
  aggregate_gate: true
  skip_draft: true

components: [docs, ci, commit-lint, pr-contract, secrets, ratchets, architecture, hooks, github, pr-template, issue-templates, codeowners, dependabot, security-policy, editorconfig, gitignore, ai]
backend: true

languages:
  go:
    - dir: .

actions:
  e2e:
    run: echo e2e ok
    dir: web
    paths: ["web/**", "api/**"]
    required: true
    timeout: 10
  opt-bench:
    uses: ./.github/workflows/bench.yml
    required: false

architecture:
  modules:
    - path: services/billing
      owner: "@billing-team"
      summary: "Invoices and ledger"
  forbid: []

rules: {}

notify:
  provider: feishu
  on_main_fail: release_git
  routes:
    p0_prod: ALERT_WEBHOOK_P0_PROD
    release_git: ALERT_WEBHOOK_RELEASE_GIT
    data_pipeline: ALERT_WEBHOOK_DATA_PIPELINE
    db_errors: ALERT_WEBHOOK_DB_ERRORS
    ext_api: ALERT_WEBHOOK_EXT_API
    heartbeat: ALERT_WEBHOOK_HEARTBEAT

probes:
  endpoints: []
  vendors: []
YAML

out=$(cd "$d" && keel status)
check "status detects unsynced drift before keel sync" "grep -q 'sync: DRIFT' <<<\"\$out\" && grep -q 'custom_actions' <<<\"\$out\" && grep -q 'missing_modules' <<<\"\$out\""

# Run keel sync directly while keel.yml is uncommitted!
(cd "$d" && keel sync >/dev/null)
check "sync updates default_branch to develop" "grep -q 'branches: \[develop\]' '$d/.github/workflows/keel.yml'"
check "sync renders action-e2e with timeout and path filter" \
  "grep -q '^  action-e2e:' '$d/.github/workflows/keel.yml' && grep -q 'timeout-minutes: 10' '$d/.github/workflows/keel.yml' && grep -q 'Check changed paths' '$d/.github/workflows/keel.yml'"
check "required action wired into verify needs; optional action excluded" \
  "grep -E '^    needs: \[.*action-e2e.*\]' '$d/.github/workflows/keel.yml' && ! grep -E '^    needs: \[.*action-opt-bench.*\]' '$d/.github/workflows/keel.yml'"
check "notify-failure wired to release_git secret" "grep -q 'secrets.ALERT_WEBHOOK_RELEASE_GIT' '$d/.github/workflows/keel.yml'"
check "sync scaffolds services/billing/AGENTS.md with 3 sections" \
  "[ -f '$d/services/billing/AGENTS.md' ] && grep -q '^## Boundaries & Ownership' '$d/services/billing/AGENTS.md' && grep -q '^## Invariants (Must Never Break)' '$d/services/billing/AGENTS.md' && grep -q '^## Traps That Already Cost Us' '$d/services/billing/AGENTS.md'"
out=$(cd "$d" && keel status)
check "status reports in sync after keel sync" "grep -q 'sync: in sync with keel.yml' <<<\"\$out\""
lint_output "$d"

# Ensure sync never overwrites existing module AGENTS.md
printf '\n- Custom invariant: never mutate settled invoices.\n' >> "$d/services/billing/AGENTS.md"
commit_all "$d"
(cd "$d" && keel sync --github --dry-run >/dev/null)
check "sync never overwrites existing module AGENTS.md" "grep -q 'never mutate settled invoices' '$d/services/billing/AGENTS.md'"

# Schema validation rejects typos
printf 'unknown_key: 123\n' >> "$d/keel.yml"
check "check rejects unknown top-level key in keel.yml" "! (cd '$d' && keel check >/dev/null 2>&1)"
check "sync refuses invalid keel.yml" "! (cd '$d' && keel sync >/dev/null 2>&1)"

# ---------------------------------------------------------------- keel check (presets + arch + 4 rule types + unified baseline)

echo "== check: presets + Go/TS/Python arch boundaries + 4 rule types + unified baseline"
d=$(new_repo chktest)
(cd "$d" && keel init --preset go-backend,node-web,python-service >/dev/null)

cat > "$d/keel.yml" <<'YAML'
# yaml-language-server: $schema=.keel/schema.json
version: 1
presets: [go-backend, node-web, python-service]

github:
  repo: acme/chktest
  branch: main

architecture:
  forbid:
    - id: api-no-db
      from: "internal/api/**/*.go"
      import: ["internal/db", "database/sql"]
      reason: "API must call domain services"
    - id: ui-no-server
      from: "web/components/**/*.tsx"
      import: ["**/server/**"]
      reason: "UI must use shared API client"
    - id: domain-no-infra
      from: "src/domain/**/*.py"
      import: ["src.infra*"]
      reason: "Domain layer must stay pure"

rules:
  api-sync:
    type: co-change
    when: ["api/**"]
    require: ["web/types/**"]
    reason: "Update web types with API schema"
  clean-root:
    type: root-guard
    allow: [".github", ".keel", ".claude", "docs", "internal", "web", "src", "migrations", "api", "keel.yml", "lefthook.yml", ".gitleaks.toml", ".editorconfig", ".gitignore", "AGENTS.md", "CLAUDE.md", "SECURITY.md"]
    reason: "Keep repository root clean"
YAML

mkdir -p "$d/internal/api" "$d/web/components" "$d/src/domain" "$d/migrations" "$d/api" "$d/web/types"
cat > "$d/internal/api/handler.go" <<'GO'
package api
import (
	"fmt"
	"github.com/acme/app/internal/db"
)
func Handle(id string) string {
	fmt.Println("legacy print")
	_ = db.Open
	return fmt.Sprintf("SELECT * FROM users WHERE id = '%s'", id)
}
GO
cat > "$d/internal/api/handler_test.go" <<'GO'
package api
import "time"
func TestLegacy() { time.Sleep(time.Second) }
GO
cat > "$d/web/components/Card.tsx" <<'TS'
import { query } from '../server/db';
export const Card = () => query();
TS
cat > "$d/src/domain/order.py" <<'PY'
from src.infra.redis import cache
def run(): return cache
PY
cat > "$d/migrations/001_init.sql" <<'SQL'
CREATE TABLE users (id TEXT PRIMARY KEY);
SQL
commit_all "$d"

check "keel check fails before baseline on preset + arch violations" "! (cd '$d' && keel check >/dev/null 2>&1)"
(cd "$d" && keel check --baseline >/dev/null)
check "unified baselines.txt records 3 arch + 3 rule entries (6 total)" \
  "[ \"\$(grep -c '^arch|' '$d/.keel/baselines.txt')\" = 3 ] && [ \"\$(grep -c '^rule|' '$d/.keel/baselines.txt')\" = 3 ]"
check "keel check passes immediately after --baseline" "(cd '$d' && keel check >/dev/null)"
check "keel check --only schema,arch passes" "(cd '$d' && keel check --only schema,arch >/dev/null)"
check "keel check --only schema,rules passes" "(cd '$d' && keel check --only schema,rules >/dev/null)"
commit_all "$d"

# New arch violation blocked
cat > "$d/internal/api/new_handler.go" <<'GO'
package api
import "database/sql"
var _ = sql.ErrNoRows
GO
check "keel check blocks new forbidden Go import" "! (cd '$d' && keel check >/dev/null 2>&1)"
rm "$d/internal/api/new_handler.go"

# New preset rule violation blocked
printf 'console.log("new leak")\n' > "$d/web/components/leak.ts"
check "keel check blocks new console.log from node-web preset" "! (cd '$d' && keel check >/dev/null 2>&1)"
rm "$d/web/components/leak.ts"

# Path-immutable migration blocked
printf 'ALTER TABLE users ADD COLUMN name TEXT;\n' >> "$d/migrations/001_init.sql"
check "keel check blocks edited historical SQL migration" "! (cd '$d' && keel check >/dev/null 2>&1)"
(cd "$d" && git checkout -- migrations/001_init.sql)

# Co-change blocked then satisfied
printf 'openapi: 3.1.0\n' > "$d/api/schema.yaml"
check "co-change blocks missing companion file" "! (cd '$d' && keel check >/dev/null 2>&1)"
printf 'export type User = { id: string };\n' > "$d/web/types/user.ts"
check "co-change passes when companion file updated" "(cd '$d' && keel check >/dev/null)"
commit_all "$d"

# Root-guard blocks stray root file
printf 'stray\n' > "$d/stray_report.txt"
check "root-guard blocks stray root file" "! (cd '$d' && keel check >/dev/null 2>&1)"
rm "$d/stray_report.txt"

# Fix 1 arch + 1 rule violation -> --strict-prune fails -> --prune tightens baseline monotonically
cat > "$d/src/domain/order.py" <<'PY'
def run(): return True
PY
cat > "$d/internal/api/handler_test.go" <<'GO'
package api
func TestFixed() {}
GO
check "keel check --strict-prune fails with fixed entries" "! (cd '$d' && keel check --strict-prune >/dev/null 2>&1)"
(cd "$d" && keel check --prune >/dev/null)
check "keel check --prune tightens to 2 arch + 2 rule entries" \
  "[ \"\$(grep -c '^arch|' '$d/.keel/baselines.txt')\" = 2 ] && [ \"\$(grep -c '^rule|' '$d/.keel/baselines.txt')\" = 2 ]"
check "keel check --strict-prune passes after prune" "(cd '$d' && keel check --strict-prune >/dev/null)"

# Ensure --prune NEVER adds new violations
printf 'print("sneaky")\n' > "$d/src/domain/sneaky.py"
(cd "$d" && keel check --prune >/dev/null)
check "keel check --prune never adds new violations" "! (cd '$d' && keel check >/dev/null 2>&1)"
rm "$d/src/domain/sneaky.py"

# Disabling a single preset rule via keel.yml override works
printf '  logging-contract-python:\n    enabled: false\n' >> "$d/keel.yml"
printf 'print("allowed when overridden")\n' > "$d/src/domain/ok_print.py"
check "keel.yml override disables single preset rule" "(cd '$d' && keel check >/dev/null)"
rm "$d/src/domain/ok_print.py"

# ---------------------------------------------------------------- docker-service, observability & service alert-rule export

echo "== docker-service, observability presets & service contract"
d=$(new_repo obstest)
(cd "$d" && keel init --preset go-backend,docker-service,observability,feishu-alerts,production-service >/dev/null); commit_all "$d"

# Multi-stage Dockerfile: missing HEALTHCHECK & USER in final stage (builder stage USER does not count)
cat > "$d/Dockerfile" <<'DOCKER'
FROM golang:1.22 AS builder
USER builder
RUN go build -o /app ./...

FROM alpine:3.20
COPY --from=builder /app /app
ENTRYPOINT ["/app"]
DOCKER
commit_all "$d"
check "docker-service blocks missing HEALTHCHECK and missing non-root USER in final stage" "! (cd '$d' && keel check >/dev/null 2>&1)"

# HEALTHCHECK NONE & USER root blocked
cat > "$d/Dockerfile" <<'DOCKER'
FROM alpine:3.20
HEALTHCHECK NONE
USER 0:0
ENTRYPOINT ["/app"]
DOCKER
check "docker-service blocks HEALTHCHECK NONE and USER 0:0" "! (cd '$d' && keel check >/dev/null 2>&1)"

# Baseline legacy Dockerfile debt -> passes -> fix Dockerfile -> prune tightens
commit_all "$d"
(cd "$d" && keel check --baseline >/dev/null)
check "docker-service baseline records 2 Dockerfile violations" "[ \"\$(grep -c '^rule|dockerfile-' '$d/.keel/baselines.txt')\" = 2 ]"
check "docker-service check passes after --baseline" "(cd '$d' && keel check >/dev/null)"
cat > "$d/Dockerfile" <<'DOCKER'
FROM golang:1.22 AS builder
WORKDIR /src
RUN go build -o /app ./...

FROM alpine:3.20
RUN adduser -D appuser
USER appuser
HEALTHCHECK --interval=30s CMD wget -qO- http://127.0.0.1:8080/healthz || exit 1
ENTRYPOINT ["/app"]
DOCKER
check "docker-service --strict-prune fails after Dockerfile fixed" "! (cd '$d' && keel check --strict-prune >/dev/null 2>&1)"
(cd "$d" && keel check --prune >/dev/null)
check "docker-service --prune removes fixed Dockerfile entries" "[ \"\$(grep -c '^rule|dockerfile-' '$d/.keel/baselines.txt')\" = 0 ]"
check "compliant multi-stage Dockerfile passes keel check" "(cd '$d' && keel check --strict-prune >/dev/null)"

# Observability preset: high-cardinality metrics blocked, low-cardinality & trace attributes allowed
mkdir -p "$d/internal/metrics"
cat > "$d/internal/metrics/good.go" <<'GO'
package metrics
func Good() {
	_ = prometheus.NewCounterVec(opts, []string{"tenant_tier", "route"})
	span.SetAttributes(attribute.String("user_id", uid))
	slog.InfoContext(ctx, "ok", "user_id", uid, "trace_id", tid)
}
GO
check "observability allows low-cardinality metrics, trace attributes, and log fields" "(cd '$d' && keel check >/dev/null)"

cat > "$d/internal/metrics/bad.go" <<'GO'
package metrics
func Bad() {
	_ = prometheus.NewCounterVec(opts, []string{"tenant_id", "route"})
}
GO
check "observability blocks high-cardinality tenant_id in Prometheus CounterVec" "! (cd '$d' && keel check >/dev/null 2>&1)"
cat > "$d/internal/metrics/bad.go" <<'GO'
package metrics
func Bad2() {
	counter.Add(ctx, 1, metric.WithAttributes(attribute.String("user_id", uid)))
}
GO
check "observability blocks high-cardinality user_id in OTel metric.WithAttributes" "! (cd '$d' && keel check >/dev/null 2>&1)"
rm "$d/internal/metrics/bad.go"
commit_all "$d"

# Service schema validation (invalid paths/SLO/route rejected)
cat >> "$d/keel.yml" <<'YAML'
service:
  name: billing-api
  health_path: healthz
  slo:
    p95_ms: 0
    error_rate: 1.5
    alert_route: nonexistent_route
YAML
check "keel check rejects invalid service health_path, slo, and alert_route" "! (cd '$d' && keel check >/dev/null 2>&1)"

# Valid service block with export_alert_rules: true -> status sees drift -> sync exports ops/keel-alert-rules.yml
(cd "$d" && git checkout -- keel.yml)
cat >> "$d/keel.yml" <<'YAML'
service:
  name: billing-api
  health_path: /healthz
  ready_path: /readyz
  slo:
    p95_ms: 250
    error_rate: 0.02
    window: 5m
    for: 5m
    alert_route: p0_prod
  observability:
    export_alert_rules: true
    grafana_annotations: true
    sentry_release: true
    verify_promql: 'sum(rate(http_server_requests_total{service="billing-api",status=~"5.."}[5m]))'
    verify_max_value: 0.02
YAML
out=$(cd "$d" && keel status)
check "status detects alert_rules drift before keel sync" "grep -q 'alert_rules' <<<\"\$out\""
(cd "$d" && keel sync >/dev/null)
check "keel sync exports ops/keel-alert-rules.yml" "[ -f '$d/ops/keel-alert-rules.yml' ]"
check "exported alert rules contain valid Prometheus SLO rules" \
  "python3 -c 'import yaml, sys; d=yaml.safe_load(open(sys.argv[1])); names=[r[\"alert\"] for r in d[\"groups\"][0][\"rules\"]]; assert names==[\"KeelServiceHighErrorRate\",\"KeelServiceHighLatencyP95\"]; assert \"> 0.25\" in d[\"groups\"][0][\"rules\"][1][\"expr\"]; assert d[\"groups\"][0][\"rules\"][0][\"labels\"][\"service\"]==\"billing-api\"' '$d/ops/keel-alert-rules.yml'"
check "keel sync wires verify_promql into release.yml" "grep -q 'billing-api' '$d/.github/workflows/release.yml'"
check "without a Sentry errors provider, release.yml keeps the legacy SENTRY_PROJECT secret and no gate" "grep -q 'SENTRY_PROJECT: \${{ secrets.SENTRY_PROJECT }}' '$d/.github/workflows/release.yml' && ! grep -q 'sentry-project:' '$d/.github/workflows/release.yml'"
lint_output "$d"
commit_all "$d"
sed -i.bak 's/export_alert_rules: true/export_alert_rules: false/' "$d/keel.yml" && rm "$d/keel.yml.bak"
(cd "$d" && keel sync >/dev/null)
check "disabling export_alert_rules removes ops/keel-alert-rules.yml" "[ ! -e '$d/ops/keel-alert-rules.yml' ]"

# ---------------------------------------------------------------- service health contract: keel.yml -> keel-stack health.yml
health_schema="$repo/tests/fixtures/keel-stack/schema-1.1/health.schema.json"
validate_health() { # validate_health <health.yml>: keel-stack health schema 1.1 (see tests/fixtures/keel-stack)
  python3 - "$health_schema" "$1" <<'PY'
import json, sys, yaml, jsonschema
jsonschema.validate(yaml.safe_load(open(sys.argv[2])), json.load(open(sys.argv[1])))
PY
}
validate_keel_schema() { # validate_keel_schema <dir>: keel.yml against the rendered .keel/schema.json
  python3 - "$1/.keel/schema.json" "$1/keel.yml" <<'PY'
import json, sys, yaml, jsonschema
jsonschema.validate(yaml.safe_load(open(sys.argv[2])), json.load(open(sys.argv[1])))
PY
}
set_service() { # set_service <dir> <yaml for the service mapping>
  python3 - "$1/keel.yml" "$2" <<'PY'
import sys, yaml
path, svc = sys.argv[1], sys.argv[2]
cfg = yaml.safe_load(open(path))
cfg["service"] = yaml.safe_load(svc)
open(path, "w").write("# yaml-language-server: $schema=.keel/schema.json\n" + yaml.safe_dump(cfg, sort_keys=False))
PY
}
check "legacy service block (name/paths/slo only) generates ops/health.yml" "[ -f '$d/ops/health.yml' ]"
check "legacy health.yml passes the keel-stack health schema 1.1" "validate_health '$d/ops/health.yml'"
check "legacy keel.yml still passes .keel/schema.json" "validate_keel_schema '$d'"
check "legacy slo.alert_route carries over as alert_route" "python3 -c 'import yaml,sys; s=yaml.safe_load(open(sys.argv[1]))[\"service\"]; assert s[\"name\"]==\"billing-api\" and s[\"alert_route\"]==\"p0_prod\" and \"probes\" not in s, s' '$d/ops/health.yml'"
check "observability.sentry_release maps to context.deploy_markers" "python3 -c 'import yaml,sys; s=yaml.safe_load(open(sys.argv[1]))[\"service\"]; assert s[\"context\"]=={\"deploy_markers\": True}, s' '$d/ops/health.yml'"
check "health.yml records generated_by {tool: keel, version, source: keel.yml, schema_version: 1.1}" "python3 - '$d/ops/health.yml' '$repo/template/.keel/bin/keel' <<'PY'
import re, sys, yaml
g = yaml.safe_load(open(sys.argv[1]))['generated_by']
cli = re.search(r'^KEEL_CLI_VERSION=\"(.+)\"$', open(sys.argv[2]).read(), re.M).group(1)
assert g == {'tool': 'keel', 'version': cli, 'source': 'keel.yml', 'schema_version': '1.1'}, g
PY"
check "health schema fixture is the 1.1 schema with the stable v1 \$id" "python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d[\"\$id\"]==\"https://github.com/brizenchi/keel-stack/schemas/health/v1.json\" and d[\"x-schema-version\"]==\"1.1\"' '$health_schema'"
check "generated health.yml starts with the do-not-edit header" "head -1 '$d/ops/health.yml' | grep -q '^# Generated by keel from keel.yml'"
commit_all "$d"

set_service "$d" '
name: billing-api
namespace: payments
kind: api
tier: critical
level: L3
owner: team-payments
runbook: https://docs.example.com/runbooks/billing-api
base_url: https://billing.example.com
health_path: /healthz
ready_path: /readyz
providers:
  errors: { provider: sentry, project: billing, tag_key: server_name }
  uptime: { provider: betterstack, check_frequency: 180 }
  notify: { provider: feishu, route: p0_prod, relay_url: "https://relay.example.com" }
  heartbeat: betterstack
  deploy_markers: sentry
objectives:
  time_window: 30d
  availability: 0.999
  latency: { target: 0.99, seconds: 0.25 }
dependencies:
  - { name: postgres-main, kind: database, critical: true, probe: "tcp://postgres.internal:5432" }
  - { name: stripe-api, kind: external-api, target: 0.99 }
heartbeats:
  - { name: nightly-invoice-run, max_age: 26h }
context: { traces: true, logs: true, deploy_markers: true }
slo: { p95_ms: 250, error_rate: 0.02 }
observability: { sentry_release: true, verify_sentry_minutes: 15, verify_sentry_max_new_issues: 1 }
'
check "full service block passes .keel/schema.json" "validate_keel_schema '$d'"
check "keel check fails while health.yml is stale (keel.yml changed, no keel sync)" "! (cd '$d' && keel check --only schema >/dev/null 2>&1)"
out=$(cd "$d" && keel status)
check "status detects health_file drift" "grep -q 'health_file' <<<\"\$out\""
(cd "$d" && keel sync >/dev/null)
check "full health.yml passes the keel-stack health schema 1.1" "validate_health '$d/ops/health.yml'"
check "health.yml maps keel.yml fields (probes from base_url, providers, objectives, heartbeats)" "python3 - '$d/ops/health.yml' <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
s = d['service']
assert d['version'] == 1
assert (s['kind'], s['tier'], s['level'], s['namespace']) == ('api', 'critical', 'L3', 'payments'), s
assert s['probes'] == {'liveness': 'https://billing.example.com/healthz', 'readiness': 'https://billing.example.com/readyz'}, s['probes']
assert s['providers']['errors'] == {'provider': 'sentry', 'project': 'billing', 'tag_key': 'server_name'}
assert s['providers']['deploy_markers'] == 'sentry'
assert s['slo'] == {'timeWindow': {'duration': '30d', 'isRolling': True}, 'objectives': {'availability': {'target': 0.999}, 'latency': {'target': 0.99, 'op': 'lte', 'value': 0.25}}}, s['slo']
assert s['heartbeats'] == [{'name': 'nightly-invoice-run', 'max_age': '26h'}]
assert s['dependencies'][0]['probe'] == 'tcp://postgres.internal:5432'
assert 'alert_route' not in s and 'p95_ms' not in str(s)
PY"
check "keel check passes once health.yml is in sync" "(cd '$d' && keel check --only schema >/dev/null 2>&1)"
rel="$d/.github/workflows/release.yml"
cp "$rel" "$work/release-sentry.yml"
check "release.yml registers the Sentry release in the health.yml project (providers.errors.project)" "grep -q 'SENTRY_PROJECT: \"billing\"' '$rel'"
check "release.yml registers the Sentry release in the deploy job, before verify" "python3 -c 'import yaml,sys; j=yaml.safe_load(open(sys.argv[1]))[\"jobs\"]; assert any(s.get(\"name\")==\"Register Sentry / GlitchTip release\" for s in j[\"deploy\"][\"steps\"]); assert not any(s.get(\"name\",\"\").startswith(\"Report GlitchTip\") for s in j[\"promote\"][\"steps\"])' '$rel'"
check "release.yml enables the Sentry new-issue gate (managed mode) from keel.yml" "python3 - '$rel' <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
w = doc['jobs']['verify']['with']
assert \"'billing'\" in w['sentry-project'], w
assert w['sentry-release'] == '\${{ needs.plan.outputs.sentry_release }}'
assert w['sentry-tag-key'] == 'server_name' and w['sentry-tag-value'] == 'billing-api', w
assert \"'15'\" in w['sentry-window-minutes'] and \"'1'\" in w['sentry-max-new-issues'], w
assert 'https://billing.example.com/readyz' in w['ready-url'], w
assert 'sentry_auth_token' in doc['jobs']['verify']['secrets']
assert any(s.get('name') == 'Check Sentry new-issue gate prerequisites' for s in doc['jobs']['plan']['steps'])
PY"
lint_output "$d"
commit_all "$d"
echo "level: L0" >> "$d/ops/health.yml"
check "keel check rejects a hand-edited health.yml" "! (cd '$d' && keel check --only schema >/dev/null 2>&1)"
(cd "$d" && git checkout -- ops/health.yml)
sed -i.bak 's/^  version: .*/  version: 0.0.1/' "$d/ops/health.yml" && rm "$d/ops/health.yml.bak"
check "a keel upgrade alone (generated_by.version differs) does not fail keel check" "grep -q 'version: 0.0.1' '$d/ops/health.yml' && (cd '$d' && keel check --only schema >/dev/null 2>&1)"
(cd "$d" && git checkout -- ops/health.yml)

# health_file: custom path moves the file; false removes it
python3 - "$d/keel.yml" <<'PY'
import sys, yaml
cfg = yaml.safe_load(open(sys.argv[1])); cfg["service"]["health_file"] = "deploy/billing-api.health.yml"
open(sys.argv[1], "w").write(yaml.safe_dump(cfg, sort_keys=False))
PY
(cd "$d" && keel sync >/dev/null)
check "health_file writes to the configured path" "validate_health '$d/deploy/billing-api.health.yml'"
check "moving health_file removes the old generated ops/health.yml" "[ ! -e '$d/ops/health.yml' ]"
commit_all "$d"
python3 - "$d/keel.yml" <<'PY'
import sys, yaml
cfg = yaml.safe_load(open(sys.argv[1])); cfg["service"]["health_file"] = False
open(sys.argv[1], "w").write(yaml.safe_dump(cfg, sort_keys=False))
PY
(cd "$d" && keel sync >/dev/null)
check "health_file: false stops generating health.yml" "[ ! -e '$d/ops/health.yml' ] && grep -q 'billing-api.health.yml' <<<\"\$(cd '$d' && git status --porcelain)\""
(cd "$d" && git checkout -- . && git clean -fdq)

# A hand-written file at the target path is never overwritten
python3 - "$d/keel.yml" <<'PY'
import sys, yaml
cfg = yaml.safe_load(open(sys.argv[1])); cfg["service"]["health_file"] = "ops/health.yml"
open(sys.argv[1], "w").write(yaml.safe_dump(cfg, sort_keys=False))
PY
mkdir -p "$d/ops" && printf 'version: 1\nservice: {name: hand-made}\n' > "$d/ops/health.yml" && commit_all "$d"
check "keel sync refuses to overwrite a hand-written health.yml" "! (cd '$d' && keel sync >/dev/null 2>&1) && grep -q hand-made '$d/ops/health.yml'"
(cd "$d" && git rm -q ops/health.yml && gitc commit -qm "chore: drop hand-made health.yml")

# Invalid health fields are rejected
for bad_svc in \
  '{name: jobs, kind: worker}' \
  '{name: "bad name"}' \
  '{name: x, tier: gold}' \
  '{name: x, providers: {errors: datadog}}' \
  '{name: x, providers: {uptime: {provider: betterstack, check_frequency: 5}}}' \
  '{name: x, objectives: {availability: 99.9}}' \
  '{name: x, heartbeats: [{name: nightly}]}' \
  '{name: x, dependencies: [{name: db, kind: mainframe}]}' \
  '{name: x, health_file: /etc/health.yml}' \
  '{name: x, observability: {verify_sentry: true}}' \
  '{name: x, providers: {errors: sentry}, observability: {verify_sentry_minutes: 45}}'; do
  cp "$d/keel.yml" "$work/keel.yml.saved"
  set_service "$d" "$bad_svc"
  check "keel check rejects service $bad_svc" "! (cd '$d' && keel check --only schema >/dev/null 2>&1)"
  cp "$work/keel.yml.saved" "$d/keel.yml"
done
set_service "$d" '{name: jobs, kind: cron, heartbeats: [{name: hourly-sync, max_age: 2h}]}'
(cd "$d" && keel sync >/dev/null)
check "cron service with heartbeats generates a valid health.yml without probes" "validate_health '$d/ops/health.yml' && ! grep -q probes '$d/ops/health.yml'"
(cd "$d" && git checkout -- . && git clean -fdq)

# ---------------------------------------------------------------- keel-stack plan in CI (opt-in at keel init, switch in keel.yml)
echo "== keel-stack plan --fail-on drift in CI"
d=$(new_repo keel-stack-plan)
(cd "$d" && keel init --defaults -- --data keel_stack_plan=true >/dev/null)
ks="$d/.github/workflows/keel-stack-plan.yml"
check "keel init with keel_stack_plan=true adds keel-stack-plan.yml" "[ -f '$ks' ]"
check "keel.yml carries the switch (plan_in_ci: true, keel-stack pinned to v0.4.0 by default)" "python3 -c 'import yaml,sys; k=yaml.safe_load(open(sys.argv[1]))[\"service\"][\"keel_stack\"]; assert k==dict(plan_in_ci=True, ref=\"v0.4.0\", config=\"stack.yml\"), k' '$d/keel.yml'"
check "keel init also generates ops/health.yml for the service" "validate_health '$d/ops/health.yml' && grep -q 'name: keel-stack-plan' '$d/ops/health.yml'"
check "keel.yml from init passes .keel/schema.json" "validate_keel_schema '$d'"
check "the CI step runs keel-stack plan --fail-on drift for this service" "grep -q 'plan --config \"\$CONFIG\" --service \"\$SERVICE\" --fail-on drift' '$ks' && grep -q 'SERVICE: \"keel-stack-plan\"' '$ks' && grep -q 'KEEL_STACK_REF: \"v0.4.0\"' '$ks'"
lint_output "$d"
out=$(cd "$d" && keel status)
check "status is in sync right after init" "grep -q 'in sync with keel.yml' <<<\"\$out\""
commit_all "$d"

# The plan step with a stand-in keel-stack (no provider is contacted)
plan_dir="$work/fake-runner"; mkdir -p "$plan_dir/keel-stack/bin"
cat > "$plan_dir/keel-stack/bin/keel-stack" <<'SH'
#!/usr/bin/env bash
echo "$*" > "$RUNNER_TEMP/args"
[ "${FAKE_DRIFT:-}" = 1 ] && { echo "~ 修改 drift"; exit 1; }
exit 0
SH
chmod +x "$plan_dir/keel-stack/bin/keel-stack"
python3 - "$ks" > "$work/plan-step.sh" <<'PY'
import sys, yaml
steps = yaml.safe_load(open(sys.argv[1]))["jobs"]["plan"]["steps"]
print(next(s["run"] for s in steps if s.get("name") == "keel-stack plan --fail-on drift"))
PY
python3 - "$ks" > "$work/install-step.sh" <<'PY'
import sys, yaml
steps = yaml.safe_load(open(sys.argv[1]))["jobs"]["plan"]["steps"]
print(next(s["run"] for s in steps if s.get("name") == "Install keel-stack"))
PY
check "install step stops with a clear error without KEEL_STACK_TOKEN (keel-stack is private)" \
  "out=\$(RUNNER_TEMP='$work' KEEL_STACK_REF=v0.4.0 KEEL_STACK_TOKEN= bash -e '$work/install-step.sh' 2>&1); [ \$? -ne 0 ] && grep -q 'KEEL_STACK_TOKEN is not set' <<<\"\$out\""
check "generated workflow states the private-repository prerequisite" "grep -q 'PREREQUISITE: keel-stack (brizenchi/keel-stack) is a private repository' '$ks'"
run_plan() { (cd "$d" && env RUNNER_TEMP="$plan_dir" CONFIG=stack.yml SERVICE=keel-stack-plan HEALTH_FILE=ops/health.yml "$@" bash -e "$work/plan-step.sh" >/dev/null 2>&1); }
check "plan step fails with a clear error when stack.yml is missing" "! run_plan"
printf 'version: 1\nname: acme\n' > "$d/stack.yml"
check "plan step passes when keel-stack reports no drift" "run_plan && [ \"\$(cat '$plan_dir/args')\" = 'plan --config stack.yml --service keel-stack-plan --fail-on drift' ]"
check "plan step fails when keel-stack reports drift" "! run_plan FAKE_DRIFT=1"
rm -f "$d/stack.yml"

# A keel.yml switch without ref also pins keel-stack v0.4.0
python3 - "$d/keel.yml" <<'PY'
import sys, yaml
cfg = yaml.safe_load(open(sys.argv[1])); del cfg["service"]["keel_stack"]["ref"]
open(sys.argv[1], "w").write(yaml.safe_dump(cfg, sort_keys=False))
PY
(cd "$d" && keel sync >/dev/null)
check "keel_stack without ref installs keel-stack v0.4.0" "grep -q 'KEEL_STACK_REF: \"v0.4.0\"' '$ks'"
commit_all "$d"

# Switch it off in keel.yml
sed -i.bak 's/plan_in_ci: true/plan_in_ci: false/' "$d/keel.yml" && rm "$d/keel.yml.bak"
(cd "$d" && keel sync >/dev/null)
check "plan_in_ci: false removes keel-stack-plan.yml on keel sync" "[ ! -e '$ks' ] && [ -f '$d/ops/health.yml' ]"
cp "$d/keel.yml" "$work/ks.saved"
sed -i.bak 's/plan_in_ci: false/plan_in_ci: maybe/' "$d/keel.yml" && rm "$d/keel.yml.bak"
check "keel check rejects an invalid keel_stack block" "! (cd '$d' && keel check --only schema >/dev/null 2>&1)"
cp "$work/ks.saved" "$d/keel.yml"

# ---------------------------------------------------------------- pr-contract, guard.sh, ci-guards

echo "== pr-contract, guard.sh & ci-guards"
pr_script="$work/pr_contract_check.py"
extract_workflow_python "$repo/.github/workflows/pr-contract.yml" "Check PR body contract" > "$pr_script"

good_body=$'## What and why\n\nFixes race condition in billing webhook retry handler.\n\n## Impact and risk\n\nLow risk. Rollback by reverting this PR.\n'
check "pr-contract accepts valid PR body" \
  "PR_BODY=\"\$good_body\" PR_TITLE='fix(billing): serialize retries' PR_ACTOR='alice' REQUIRE_LINKED_ISSUE=false REQUIRED_SECTIONS='What and why,Impact and risk' python3 '$pr_script' >/dev/null"
na_body=$'## What and why\n\nAdd cache.\n\n## Impact and risk\n\nN/A\n'
check "pr-contract rejects placeholder N/A" \
  "! PR_BODY=\"\$na_body\" PR_TITLE='feat: cache' PR_ACTOR='alice' REQUIRE_LINKED_ISSUE=false REQUIRED_SECTIONS='What and why,Impact and risk' python3 '$pr_script' >/dev/null"
commented_issue=$'## What and why\n\nFix crash.\n<!-- Closes #123 -->\n\n## Impact and risk\n\nRollback via git revert.\n'
check "pr-contract rejects missing linked issue when required" \
  "! PR_BODY=\"\$commented_issue\" PR_TITLE='fix: crash' PR_ACTOR='alice' REQUIRE_LINKED_ISSUE=true REQUIRED_SECTIONS='What and why,Impact and risk' python3 '$pr_script' >/dev/null"
linked_kw=$'## What and why\n\nFix crash. Closes #123\n\n## Impact and risk\n\nRollback via git revert.\n'
check "pr-contract accepts Closes #123 when required" \
  "PR_BODY=\"\$linked_kw\" PR_TITLE='fix: crash' PR_ACTOR='alice' REQUIRE_LINKED_ISSUE=true REQUIRED_SECTIONS='What and why,Impact and risk' python3 '$pr_script' >/dev/null"

d=$(new_repo guardtest)
(cd "$d" && keel init --defaults >/dev/null); commit_all "$d"
check "guard.sh allows gh pr create when require_linked_issue=false" \
  "CLAUDE_PROJECT_DIR='$d' '$d/.claude/hooks/guard.sh' <<< '{\"tool_input\":{\"command\":\"gh pr create --title test --body hello\"}}' >/dev/null 2>&1"
(cd "$d" && keel set require_linked_issue=true >/dev/null); commit_all "$d"
check "guard.sh blocks gh pr create without issue when require_linked_issue=true" \
  "! CLAUDE_PROJECT_DIR='$d' '$d/.claude/hooks/guard.sh' <<< '{\"tool_input\":{\"command\":\"gh pr create --title test --body hello\"}}' >/dev/null 2>&1"
check "guard.sh allows gh pr create with Closes #99" \
  "CLAUDE_PROJECT_DIR='$d' '$d/.claude/hooks/guard.sh' <<< '{\"tool_input\":{\"command\":\"gh pr create --title test --body '\''Fixes bug. Closes #99'\''\"}}' >/dev/null 2>&1"

guards_script="$work/ci_guards_check.py"
extract_workflow_python "$repo/.github/workflows/ci-guards.yml" "Check workflow job timeouts" > "$guards_script"
check "ci-guards passes on keel's own workflows" \
  "MAX_TIMEOUT=60 WORKFLOWS_DIR='$repo/.github/workflows' python3 '$guards_script' >/dev/null"
bad_wf="$work/bad_wf"; mkdir -p "$bad_wf"
cat > "$bad_wf/test.yml" <<'YAML'
name: test
on: [pull_request]
jobs:
  missing_timeout:
    runs-on: ubuntu-latest
    steps:
      - run: echo hi
YAML
check "ci-guards rejects PR runner job missing timeout-minutes" \
  "! MAX_TIMEOUT=60 WORKFLOWS_DIR='$bad_wf' python3 '$guards_script' >/dev/null"

# ---------------------------------------------------------------- probes, post-deploy-verify & reliable notifications

echo "== probes, post-deploy-verify & reliable notify (retries, Feishu code!=0, HMAC, fallback)"
srv_port_file="$work/srv.port"
python3 - "$srv_port_file" <<'PY' &
import base64, hashlib, hmac, http.server, json, socketserver, sys, urllib.parse
flaky_calls = {"count": 0}
sentry_queries: list = []
sentry_releases: list = []
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path == "/api/0/projects/acme/billing/issues/":
            if self.headers.get("Authorization") != "Bearer sentry-token":
                self.send_response(401); self.end_headers(); self.wfile.write(b'{"detail":"Invalid token"}'); return
            q = urllib.parse.parse_qs(parsed.query).get("query", [""])[0]
            sentry_queries.append(q)
            if 'firstRelease:"v9.9.9"' in q:
                self.send_response(400); self.end_headers(); self.wfile.write(b'{"detail":"Release does not exist"}'); return
            issues = []
            if 'firstRelease:"v1.0.1"' in q and "is:unresolved" in q:
                issues = [{"title": "TypeError: x is undefined", "permalink": "https://sentry.example/1"},
                          {"title": "KeyError: plan", "permalink": "https://sentry.example/2"}]
            if "server_name:" in q and 'server_name:"billing-api"' not in q:
                issues = []
            body = json.dumps(issues).encode()
            self.send_response(200); self.send_header("X-Hits", str(len(issues))); self.end_headers(); self.wfile.write(body)
        elif parsed.path == "/_sentry/last":
            self.send_response(200); self.end_headers()
            self.wfile.write(json.dumps({"queries": sentry_queries, "releases": sentry_releases}).encode())
        elif parsed.path in ("/healthz", "/readyz"):
            self.send_response(200); self.end_headers(); self.wfile.write(b'{"status":"ok"}')
        elif parsed.path == "/api/v1/query":
            q = urllib.parse.parse_qs(parsed.query).get("query", [""])[0]
            if q == "low_err":
                self.send_response(200); self.end_headers()
                self.wfile.write(b'{"status":"success","data":{"resultType":"vector","result":[{"metric":{"service":"api"},"value":[1700000000,"0.01"]}]}}')
            elif q == "high_err":
                self.send_response(200); self.end_headers()
                self.wfile.write(b'{"status":"success","data":{"resultType":"vector","result":[{"metric":{"service":"api"},"value":[1700000000,"0.12"]}]}}')
            elif q == "empty_cold":
                self.send_response(200); self.end_headers()
                self.wfile.write(b'{"status":"success","data":{"resultType":"vector","result":[]}}')
            elif q == "auth_check":
                if self.headers.get("Authorization") == "Bearer secret-prom-token":
                    self.send_response(200); self.end_headers()
                    self.wfile.write(b'{"status":"success","data":{"resultType":"scalar","result":[1700000000,"0.0"]}}')
                else:
                    self.send_response(401); self.end_headers(); self.wfile.write(b'unauthorized')
            else:
                self.send_response(400); self.end_headers(); self.wfile.write(b'{"status":"error","error":"bad query"}')
        else:
            self.send_response(503); self.end_headers(); self.wfile.write(b'{"status":"down"}')
    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length).decode("utf-8", errors="replace")
        data = json.loads(raw) if raw.strip() else {}
        if self.path == "/api/0/organizations/acme/releases/":
            ok = self.headers.get("Authorization") == "Bearer sentry-token"
            if ok:
                sentry_releases.append(data)
            self.send_response(201 if ok else 401); self.end_headers(); self.wfile.write(raw.encode() if ok else b"{}")
            return
        if self.path == "/feishu-signed":
            ts = str(data.get("timestamp", ""))
            sig = str(data.get("sign", ""))
            expected = base64.b64encode(hmac.new(f"{ts}\ntest-secret".encode(), b"", digestmod=hashlib.sha256).digest()).decode()
            if ts and sig == expected:
                self.send_response(200); self.end_headers(); self.wfile.write(b'{"StatusCode":0,"StatusMessage":"success"}')
            else:
                self.send_response(200); self.end_headers(); self.wfile.write(b'{"code":19021,"msg":"sign match fail"}')
        elif self.path == "/feishu-bad":
            self.send_response(200); self.end_headers(); self.wfile.write(b'{"code":19024,"msg":"Key Words Not Found"}')
        elif self.path == "/flaky":
            flaky_calls["count"] += 1
            if flaky_calls["count"] < 3:
                self.send_response(503); self.end_headers(); self.wfile.write(b'unavailable')
            else:
                self.send_response(200); self.end_headers(); self.wfile.write(b'{"code":0,"msg":"recovered"}')
        elif self.path == "/fallback":
            self.send_response(200); self.end_headers(); self.wfile.write(b'{"code":0,"msg":"fallback ok"}')
        else:
            self.send_response(404); self.end_headers()
    def log_message(self, *args): pass
srv = socketserver.TCPServer(("127.0.0.1", 0), H)
open(sys.argv[1], "w").write(str(srv.server_address[1]))
srv.serve_forever()
PY
srv_pid=$!
trap 'kill "$srv_pid" 2>/dev/null || true; rm -rf "$work"' EXIT
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$srv_port_file" ] && break; sleep 0.1; done
srv_port=$(cat "$srv_port_file")

pdv_script="$work/post_deploy_verify.py"
extract_workflow_python "$repo/.github/workflows/post-deploy-verify.yml" "HTTP health probe" > "$pdv_script"
check "post-deploy-verify passes on healthy /healthz and /readyz" \
  "HEALTH_URL='http://127.0.0.1:$srv_port/healthz' READY_URL='http://127.0.0.1:$srv_port/readyz' EXPECT_STATUS=200 EXPECT_BODY='\"status\":\"ok\"' MAX_LATENCY_MS=5000 TIMEOUT_SECONDS=5 RETRIES=1 RETRY_INTERVAL=0 python3 '$pdv_script' >/dev/null"
check "post-deploy-verify fails on unhealthy endpoint" \
  "! HEALTH_URL='http://127.0.0.1:$srv_port/down' EXPECT_STATUS=200 EXPECT_BODY='' MAX_LATENCY_MS=5000 TIMEOUT_SECONDS=5 RETRIES=1 RETRY_INTERVAL=0 python3 '$pdv_script' >/dev/null"

promql_script="$work/promql_verify.py"
extract_workflow_python "$repo/.github/workflows/post-deploy-verify.yml" "PromQL post-deploy verification" > "$promql_script"
check "post-deploy-verify PromQL passes when value <= max" \
  "PROMQL_URL='http://127.0.0.1:$srv_port' PROMQL_QUERY='low_err' PROMQL_MAX_VALUE=0.05 PROMQL_WAIT_SECONDS=0 TIMEOUT_SECONDS=5 python3 '$promql_script' >/dev/null"
check "post-deploy-verify PromQL fails when value > max" \
  "! PROMQL_URL='http://127.0.0.1:$srv_port' PROMQL_QUERY='high_err' PROMQL_MAX_VALUE=0.05 PROMQL_WAIT_SECONDS=0 TIMEOUT_SECONDS=5 python3 '$promql_script' >/dev/null"
check "post-deploy-verify PromQL passes on empty result (cold service)" \
  "PROMQL_URL='http://127.0.0.1:$srv_port' PROMQL_QUERY='empty_cold' PROMQL_MAX_VALUE=0.05 PROMQL_WAIT_SECONDS=0 TIMEOUT_SECONDS=5 python3 '$promql_script' >/dev/null"
check "post-deploy-verify PromQL sends Bearer token when configured" \
  "PROMQL_URL='http://127.0.0.1:$srv_port/api/v1/query' PROMQL_QUERY='auth_check' PROMQL_MAX_VALUE=0.05 PROMQL_WAIT_SECONDS=0 PROMQL_TOKEN='secret-prom-token' TIMEOUT_SECONDS=5 python3 '$promql_script' >/dev/null"
check "post-deploy-verify PromQL fails without required Bearer token" \
  "! PROMQL_URL='http://127.0.0.1:$srv_port/api/v1/query' PROMQL_QUERY='auth_check' PROMQL_MAX_VALUE=0.05 PROMQL_WAIT_SECONDS=0 TIMEOUT_SECONDS=5 python3 '$promql_script' >/dev/null"

# Managed mode: Sentry new-issue gate (Sentry API mocked locally)
sentry_script="$work/sentry_gate.py"
extract_workflow_python "$repo/.github/workflows/post-deploy-verify.yml" "Sentry new-issue gate" > "$sentry_script"
sentry_gate() { # sentry_gate <release> <max-new> [extra env...]
  local rel=$1 max=$2; shift 2
  env SENTRY_URL="http://127.0.0.1:$srv_port" SENTRY_ORG=acme SENTRY_PROJECT=billing SENTRY_RELEASE="$rel" \
    SENTRY_MAX_NEW_ISSUES="$max" SENTRY_WINDOW_MINUTES=0 SENTRY_POLL_SECONDS=1 SENTRY_AUTH_TOKEN=sentry-token \
    TIMEOUT_SECONDS=5 "$@" python3 "$sentry_script" >/dev/null 2>&1
}
check "Sentry gate passes when the release added no new issues" "sentry_gate v1.0.0 0"
check "Sentry gate fails (-> rollback) when new issues exceed the threshold" "! sentry_gate v1.0.1 0"
check "Sentry gate passes when new issues are within the threshold" "sentry_gate v1.0.1 2"
check "Sentry gate filters by tag when several services share a project" "sentry_gate v1.0.1 0 SENTRY_TAG_KEY=server_name SENTRY_TAG_VALUE=worker && ! sentry_gate v1.0.1 0 SENTRY_TAG_KEY=server_name SENTRY_TAG_VALUE=billing-api"
check "Sentry gate fails on a rejected token" "! sentry_gate v1.0.0 0 SENTRY_AUTH_TOKEN=wrong"
check "Sentry gate fails when Sentry cannot be read during the window" "! sentry_gate v9.9.9 0"
check "Sentry gate queries unresolved issues first seen in the release" \
  "curl -s 'http://127.0.0.1:$srv_port/_sentry/last' | python3 -c 'import json,sys; q=json.load(sys.stdin)[\"queries\"]; assert any(x.startswith(\"is:unresolved firstRelease:\\\"v1.0.1\\\"\") for x in q), q'"
check "Sentry gate watches for the configured window before passing" \
  "start=\$(date +%s); sentry_gate v1.0.0 0 SENTRY_WINDOW_MINUTES=0.05 && [ \$((\$(date +%s) - start)) -ge 2 ]"

# The plan job names the Sentry release <service>@<version> (no leading v)
semver_script="$work/semver.py"
extract_workflow_python "$work/release-sentry.yml" "Compute and verify monotonic version" > "$semver_script"
semver_repo="$work/semver-repo"; mkdir -p "$semver_repo"
(cd "$semver_repo" && git init -q && gitc commit -q --allow-empty -m init && git tag v1.3.2)
check "plan job names the Sentry release <service>@<version>" \
  "(cd '$semver_repo' && : > out && GITHUB_OUTPUT=out KIND=minor DRY_RUN=true SERVICE_NAME=billing-api python3 '$semver_script' >/dev/null && grep -qx 'sentry_release=billing-api@1.4.0' out && grep -qx 'version=v1.4.0' out)"
check "release.yml passes the Sentry release name to registration, the gate and the deploy webhook" \
  "[ \$(grep -c 'needs.plan.outputs.sentry_release' '$work/release-sentry.yml') -ge 3 ] && grep -q 'SERVICE_NAME: \"billing-api\"' '$work/release-sentry.yml'"

# Release registration uses the keel.yml project (same as health.yml) and reaches the mocked Sentry
register_script="$work/sentry_register.py"
extract_workflow_python "$work/release-sentry.yml" "Register Sentry / GlitchTip release" > "$register_script"
check "release registers the Sentry release in the health.yml project" \
  "SENTRY_URL='http://127.0.0.1:$srv_port' SENTRY_ORG=acme SENTRY_PROJECT=billing SENTRY_AUTH_TOKEN=sentry-token SENTRY_RELEASE=billing-api@1.0.0 REPO=acme/billing-api FULL_SHA=abc123 python3 '$register_script' >/dev/null && curl -s 'http://127.0.0.1:$srv_port/_sentry/last' | python3 -c 'import json,sys; r=json.load(sys.stdin)[\"releases\"][-1]; assert r[\"projects\"]==[\"billing\"] and r[\"version\"]==\"billing-api@1.0.0\" and r[\"dateReleased\"], r'"

d=$(new_repo probetest)
(cd "$d" && keel init --preset feishu-alerts,production-service >/dev/null); commit_all "$d"
cat > "$d/keel.yml" <<YAML
version: 1
presets: [feishu-alerts, production-service]
github:
  repo: acme/probetest
  branch: main
notify:
  provider: feishu
  on_main_fail: p0_prod
  routes:
    p0_prod: ALERT_WEBHOOK_P0_PROD
    ext_api: ALERT_WEBHOOK_EXT_API
    heartbeat: ALERT_WEBHOOK_HEARTBEAT
probes:
  repeat_alert_minutes: 60
  endpoints:
    - name: local-ok
      url: http://127.0.0.1:${srv_port}/healthz
      expect_status: [200]
      expect_body: '"status":"ok"'
      timeout_ms: 2000
      severity: P0
      route: p0_prod
  vendors:
    - name: local-down
      url: http://127.0.0.1:${srv_port}/down
      expect_status: [200]
      timeout_ms: 2000
      severity: P2
      route: ext_api
YAML

out=$(cd "$d" && keel check --probes --dry-run 2>&1 || true)
check "keel check --probes --dry-run reports OK+FAIL and previews Feishu card" \
  "grep -q 'OK   \[endpoint\] local-ok' <<<\"\$out\" && grep -q 'FAIL \[vendor\] local-down' <<<\"\$out\" && grep -q '\"msg_type\": \"interactive\"' <<<\"\$out\""

state_file="$d/.keel/probe-state.json"
out1=$(cd "$d" && keel check --probes --state "$state_file" 2>&1 || true)
check "first failure triggers FIRING alert" "grep -q 'skip alert: route .ext_api.' <<<\"\$out1\""
out2=$(cd "$d" && keel check --probes --state "$state_file" 2>&1 || true)
check "immediate repeat failure suppresses duplicate alert" "! grep -q 'skip alert: route .ext_api.' <<<\"\$out2\""
sed -i.bak 's#/down#/healthz#' "$d/keel.yml" && rm "$d/keel.yml.bak"
out3=$(cd "$d" && keel check --probes --state "$state_file" --dry-run --heartbeat 2>&1)
check "recovery triggers RESOLVED and heartbeat uses heartbeat route" \
  "grep -q '\[RESOLVED\] local-down' <<<\"\$out3\" && grep -q 'route=heartbeat' <<<\"\$out3\""

notify_script="$work/notify_check.py"
extract_workflow_python "$repo/.github/workflows/notify.yml" "Deliver reliable notification" > "$notify_script"
summary_file="$work/step_summary.md"

check "notify.yml rejects Feishu HTTP 200 with code!=0" \
  "! PROVIDER=feishu TITLE='t' MESSAGE='m' SEVERITY=P0 EVENT=test COLOR=red RETRIES=2 RETRY_DELAY=0 FAIL_ON_ERROR=true WEBHOOK_URL='http://127.0.0.1:$srv_port/feishu-bad' python3 '$notify_script' >/dev/null"
check "notify.yml retries 503 and succeeds on 3rd attempt" \
  "GITHUB_STEP_SUMMARY='$summary_file' PROVIDER=feishu TITLE='t' MESSAGE='m' SEVERITY=P0 EVENT=test COLOR=red RETRIES=3 RETRY_DELAY=0 FAIL_ON_ERROR=true WEBHOOK_URL='http://127.0.0.1:$srv_port/flaky' python3 '$notify_script' >/dev/null"
check "notify.yml writes delivery receipt to GITHUB_STEP_SUMMARY" "grep -q 'Notification Delivery Receipt' '$summary_file'"
check "notify.yml validates Feishu HMAC-SHA256 signature" \
  "PROVIDER=feishu TITLE='t' MESSAGE='m' SEVERITY=P0 EVENT=test COLOR=red RETRIES=1 RETRY_DELAY=0 FAIL_ON_ERROR=true WEBHOOK_URL='http://127.0.0.1:$srv_port/feishu-signed' FEISHU_SIGN_SECRET='test-secret' python3 '$notify_script' >/dev/null"
check "notify.yml fails over to fallback webhook" \
  "PROVIDER=feishu TITLE='t' MESSAGE='m' SEVERITY=P0 EVENT=test COLOR=red RETRIES=1 RETRY_DELAY=0 FAIL_ON_ERROR=true WEBHOOK_URL='http://127.0.0.1:$srv_port/feishu-bad' FALLBACK_WEBHOOK_URL='http://127.0.0.1:$srv_port/fallback' python3 '$notify_script' >/dev/null"

out=$(cd "$d" && FEISHU_SIGN_SECRET=test-secret keel notify-test --route p0_prod --dry-run)
check "keel notify-test --dry-run prints signed Feishu card" \
  "grep -q '\"sign\":' <<<\"\$out\" && grep -q '\"msg_type\": \"interactive\"' <<<\"\$out\""
check "keel notify-test delivers to signed Feishu endpoint" \
  "(cd '$d' && ALERT_WEBHOOK_P0_PROD='http://127.0.0.1:$srv_port/feishu-signed' FEISHU_SIGN_SECRET='test-secret' keel notify-test --route p0_prod --retry-delay 0 >/dev/null)"
check "keel notify-test rejects Feishu code!=0 without fallback" \
  "! (cd '$d' && ALERT_WEBHOOK_P0_PROD='http://127.0.0.1:$srv_port/feishu-bad' keel notify-test --route p0_prod --retry-delay 0 >/dev/null 2>&1)"
check "keel notify-test fails over to ALERT_WEBHOOK_FALLBACK" \
  "(cd '$d' && ALERT_WEBHOOK_P0_PROD='http://127.0.0.1:$srv_port/feishu-bad' ALERT_WEBHOOK_FALLBACK='http://127.0.0.1:$srv_port/fallback' keel notify-test --route p0_prod --retry-delay 0 >/dev/null)"

kill "$srv_pid" 2>/dev/null || true

# ---------------------------------------------------------------- compatibility commands

echo "== compatibility: enable / disable / set / add / remove"
d=$(new_repo cfg)
(cd "$d" && keel init --defaults -- --data 'languages=["go"]' >/dev/null); commit_all "$d"
(cd "$d" && keel disable ai dependabot >/dev/null)
check "disable ai and dependabot removes their files" "[ ! -e '$d/AGENTS.md' ] && [ ! -e '$d/.github/dependabot.yml' ]"
commit_all "$d"
(cd "$d" && keel enable ai >/dev/null)
check "enable ai restores AGENTS.md" "[ -f '$d/AGENTS.md' ]"
commit_all "$d"
(cd "$d" && keel set default_branch=develop >/dev/null)
check "set default_branch updates workflow" "grep -q 'branches: \[develop\]' '$d/.github/workflows/keel.yml'"
commit_all "$d"
(cd "$d" && keel add go_modules dir=services/api lint=false >/dev/null)
check "add go_modules adds job" "grep -q 'go-services-api:' '$d/.github/workflows/keel.yml'"
commit_all "$d"
(cd "$d" && keel remove go_modules services/api >/dev/null)
check "remove go_modules removes job" "! grep -q 'go-services-api' '$d/.github/workflows/keel.yml'"
lint_output "$d"

# ---------------------------------------------------------------- update (three-way merge + v2.1.2 compatibility)

echo "== update: preserves keel.yml, baselines.txt, local edits, and upgrades v2.1.2 repos"
d=$(new_repo upd)
(cd "$d" && keel init --preset go-backend,feishu-alerts >/dev/null); commit_all "$d"
printf '\n- Local rule: services talk through the gateway only.\n' >> "$d/AGENTS.md"
printf '\nProject owned text.\n' >> "$d/docs/standards/PROJECT.md"
printf '\n<!-- Custom architecture map note -->\n' >> "$d/docs/ARCHITECTURE_MAP.md"
printf '\n# custom user comment in keel.yml\n' >> "$d/keel.yml"
printf 'rule|logging-contract-go|pkg/a.go|deadbeef1234#1\n' >> "$d/.keel/baselines.txt"
sed -i.bak 's/aim for under 400 changed lines/aim for under 300 changed lines/' "$d/docs/standards/GIT_WORKFLOW.md" && rm "$d/docs/standards/GIT_WORKFLOW.md.bak"
# Simulate older v2.x answers missing backend
sed -i.bak '/^backend: /d' "$d/.keel/answers.yml" && rm "$d/.keel/answers.yml.bak"
commit_all "$d"

gw="$work/tpl/template/[% if 'docs' in components %]docs[% endif %]/standards/GIT_WORKFLOW.md.jinja"
sed -i.bak 's/\*\*Never force-push `\[\[ default_branch \]\]`/**Do not ever force-push `[[ default_branch ]]`/' "$gw" && rm "$gw.bak"
printf '\nNew upstream paragraph.\n' >> "$work/tpl/template/[% if 'docs' in components %]docs[% endif %]/standards/PROJECT.md.jinja"
printf '\n# upstream keel.yml line\n' >> "$work/tpl/template/keel.yml.jinja"
printf '# upstream baseline line\n' >> "$work/tpl/template/.keel/baselines.txt"
cli="$work/tpl/template/.keel/bin/keel"
{ head -1 "$cli"; printf '# %s\n' "padding that shifts every byte offset in the file" "$(printf 'x%.0s' $(seq 1 200))"; tail -n +2 "$cli"; } > "$cli.new"
mv "$cli.new" "$cli"; chmod +x "$cli"
(cd "$work/tpl" && git add -A && gitc commit -qm v2.1 && git tag v2.1.0)

out=$(cd "$d" && keel status); check "status sees the new release" "grep -q 'v2.1.0 available' <<<\"\$out\""
check "update with project's own CLI exits cleanly" "(cd '$d' && '$test_bash' .keel/bin/keel update >/dev/null 2>&1)"
check "AGENTS.md project rule kept" "grep -q 'Local rule: services talk through the gateway only.' '$d/AGENTS.md'"
check "local doc edit kept" "grep -q 'aim for under 300 changed lines' '$d/docs/standards/GIT_WORKFLOW.md'"
check "upstream doc change applied" "grep -q 'Do not ever force-push \`main\`' '$d/docs/standards/GIT_WORKFLOW.md'"
check "answers without backend keep backend docs" "[ -f '$d/docs/standards/API_STANDARD.md' ] && grep -q 'backend: true' '$d/.keel/answers.yml'"
check "PROJECT.md untouched" "grep -q 'Project owned text.' '$d/docs/standards/PROJECT.md' && ! grep -q 'New upstream paragraph.' '$d/docs/standards/PROJECT.md'"
check "keel.yml untouched" "grep -q 'custom user comment in keel.yml' '$d/keel.yml' && ! grep -q 'upstream keel.yml line' '$d/keel.yml'"
check "baselines.txt untouched" "grep -q 'deadbeef1234#1' '$d/.keel/baselines.txt' && ! grep -q 'upstream baseline line' '$d/.keel/baselines.txt'"
check "answers record v2.1.0" "grep -q '_commit: v2.1.0' '$d/.keel/answers.yml'"
check "the project's CLI was updated" "grep -q 'padding that shifts' '$d/.keel/bin/keel'"

# ---------------------------------------------------------------- install

echo "== install.sh: checksum-verified download"
rel="$work/release"; mkdir -p "$rel"
cp "$repo/template/.keel/bin/keel" "$rel/keel"
(cd "$rel" && if command -v sha256sum >/dev/null; then sha256sum keel; else shasum -a 256 keel; fi > SHA256SUMS)
check "installs a verified release" \
  "KEEL_DOWNLOAD_URL='file://$rel' KEEL_INSTALL_DIR='$work/bin' sh '$repo/install.sh' >/dev/null && '$test_bash' '$work/bin/keel' version | grep -q '^keel '"
printf '# tampered\n' >> "$rel/keel"
out=$(KEEL_DOWNLOAD_URL="file://$rel" KEEL_INSTALL_DIR="$work/bin2" sh "$repo/install.sh" 2>&1 || true)
check "rejects a tampered download" "grep -q 'checksum mismatch' <<<\"\$out\" && [ ! -e '$work/bin2/keel' ]"

echo
if [ "$fail" -eq 0 ]; then echo "ALL CHECKS PASSED"; else echo "SOME CHECKS FAILED"; exit 1; fi
