#!/usr/bin/env bash
# keel self-test.
#
# Snapshots the working tree (including uncommitted changes) into a throwaway
# Git repository, then exercises the CLI and the rendered output:
# keel.yml + JSON Schema + built-in presets, keel init / sync / check /
# status / update (including v2 -> v3 cleanup), custom actions, Go/TS/Python architecture
# boundaries, 4-type constraints engine, unified monotonic baselines,
# PR contract, CI guards, the release workflow (semver tag + GitHub Release),
# rejection of settings removed in v3, compatibility commands, and install.sh
# checksum verification.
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
for c in init sync check update status github; do
  check "keel $c --help shows usage" "keel $c --help 2>&1 | grep -q 'Core commands'"
done
rc=0; out=$(keel notify-test 2>&1) || rc=$?
check "notify-test is removed: prints a hint and exits 2" "[ $rc = 2 ] && grep -q 'removed in keel v3' <<<\"\$out\" && grep -q 'keel-stack' <<<\"\$out\""

snapshot "$work/tpl" v3.0.0

# ---------------------------------------------------------------- init with presets & auto-detect

echo "== init: --preset go-backend,strict-pr"
d=$(new_repo preset_full)
(cd "$d" && keel init --preset go-backend,strict-pr >/dev/null)
for f in keel.yml .keel/schema.json .keel/baselines.txt .keel/answers.yml .keel/bin/keel \
         .keel/required-checks.txt .github/workflows/keel.yml .github/ISSUE_TEMPLATE/bug_report.yml \
         docs/ARCHITECTURE_MAP.md docs/standards/GO.md docs/standards/API_STANDARD.md; do
  check "generated $f" "[ -e '$d/$f' ]"
done
for legacy in .keel/architecture.yml .keel/ratchets.yml .keel/architecture-baseline.txt .keel/ratchet-baseline.txt ops/probes.yml; do
  check "no scattered legacy file $legacy" "[ ! -e '$d/$legacy' ]"
done
check "keel.yml references schema.json" "head -1 '$d/keel.yml' | grep -q 'yaml-language-server: \$schema=.keel/schema.json'"
check "strict-pr sets require_issue: true" "grep -q 'require_issue: true' '$d/keel.yml' && grep -q 'require-linked-issue: true' '$d/.github/workflows/keel.yml'"
check "ARCHITECTURE_MAP.md is under 50 lines" "[ \"\$(wc -l < '$d/docs/ARCHITECTURE_MAP.md' | tr -d ' ')\" -lt 50 ]"
check "no notification or production-check workflows are generated" "[ ! -e '$d/.github/workflows/probes.yml' ] && [ ! -e '$d/.github/workflows/release.yml' ] && ! grep -q 'notify' '$d/.github/workflows/keel.yml'"
check "generated workflows reference keel's reusable workflows @v3" "grep -q 'brizenchi/keel/.github/workflows/pr-title.yml@v3' '$d/.github/workflows/keel.yml' && ! grep -rq '@v2' '$d/.github/workflows'"
check "generated keel.yml passes .keel/schema.json" "python3 -c 'import json,sys,yaml,jsonschema; jsonschema.validate(yaml.safe_load(open(sys.argv[1])), json.load(open(sys.argv[2])))' '$d/keel.yml' '$d/.keel/schema.json'"
check "schema.json rejects the sections removed in v3" "python3 -c 'import json,sys,yaml,jsonschema; c=yaml.safe_load(open(sys.argv[1])); c[\"notify\"]={\"provider\": \"feishu\"}; jsonschema.validate(c, json.load(open(sys.argv[2])))' '$d/keel.yml' '$d/.keel/schema.json' 2>/dev/null; [ \$? -ne 0 ]"
check "keel.yml has no notify / probes / release / service sections" "python3 -c 'import yaml,sys; c=yaml.safe_load(open(sys.argv[1])); assert not set(c) & {\"notify\",\"probes\",\"release\",\"service\"}, c.keys()' '$d/keel.yml'"
lint_output "$d"
commit_all "$d"
out=$(cd "$d" && keel status)
check "status reports in sync with keel.yml" "grep -q 'sync: in sync with keel.yml' <<<\"\$out\""
check "status lists active presets" "grep -q 'go-backend' <<<\"\$out\" && grep -q 'strict-pr' <<<\"\$out\""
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
check "no default-branch failure notification job (keel-stack handles workflow_run events)" "! grep -q 'notify' '$d/.github/workflows/keel.yml'"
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
(cd "$d" && keel init --preset go-backend >/dev/null)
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
presets: [go-backend]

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

# ---------------------------------------------------------------- docker-service & observability (code-level rules)

echo "== docker-service & observability presets"
d=$(new_repo obstest)
(cd "$d" && keel init --preset go-backend,docker-service,observability >/dev/null); commit_all "$d"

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

# ---------------------------------------------------------------- settings removed in v3 are rejected, not ignored

echo "== v3: removed settings, presets and components are rejected with a clear error"
for bad in \
  'notify: {provider: feishu}' \
  'probes: {endpoints: []}' \
  'service: {name: billing-api}' \
  'release: {health_url: "https://x.example/healthz"}'; do
  cp "$d/keel.yml" "$work/keel.yml.saved"
  printf '%s\n' "$bad" >> "$d/keel.yml"
  key=${bad%%:*}
  out=$(cd "$d" && keel check --only schema 2>&1 || true)
  check "keel check rejects '$key:' as removed in v3" "grep -q \"'$key' was removed in keel v3\" <<<\"\$out\""
  cp "$work/keel.yml.saved" "$d/keel.yml"
done
for pr in feishu-alerts slack-alerts production-service; do
  cp "$d/keel.yml" "$work/keel.yml.saved"
  python3 - "$d/keel.yml" "$pr" <<'PY'
import sys, yaml
cfg = yaml.safe_load(open(sys.argv[1])); cfg["presets"] = list(cfg.get("presets") or []) + [sys.argv[2]]
open(sys.argv[1], "w").write(yaml.safe_dump(cfg, sort_keys=False))
PY
  out=$(cd "$d" && keel check --only schema 2>&1 || true)
  check "keel check rejects preset $pr as removed in v3" "grep -q \"preset '$pr' was removed in keel v3\" <<<\"\$out\""
  cp "$work/keel.yml.saved" "$d/keel.yml"
done
cp "$d/keel.yml" "$work/keel.yml.saved"
python3 - "$d/keel.yml" <<'PY'
import sys, yaml
cfg = yaml.safe_load(open(sys.argv[1])); cfg["components"] = list(cfg.get("components") or []) + ["probes"]
open(sys.argv[1], "w").write(yaml.safe_dump(cfg, sort_keys=False))
PY
out=$(cd "$d" && keel check --only schema 2>&1 || true)
check "keel check rejects component probes as removed in v3" "grep -q \"component 'probes' was removed in keel v3\" <<<\"\$out\""
check "keel sync refuses a keel.yml with removed settings" "! (cd '$d' && keel sync >/dev/null 2>&1)"
cp "$work/keel.yml.saved" "$d/keel.yml"
printf 'notify: {provider: feishu}\n' >> "$d/keel.yml"
out=$(cd "$d" && keel check --only schema 2>&1 || true)
check "the notify error points to keel-stack" "grep -q 'keel-stack' <<<\"\$out\" && grep -q 'workflow_run' <<<\"\$out\""
cp "$work/keel.yml.saved" "$d/keel.yml"
for flag in --probes --heartbeat; do
  out=$(cd "$d" && keel check $flag 2>&1 || true)
  check "keel check $flag is rejected as removed in v3" "grep -q 'removed in keel v3' <<<\"\$out\""
done
out=$(cd "$d" && keel check --only probes 2>&1 || true)
check "keel check --only probes is rejected as removed in v3" "grep -q 'removed in keel v3' <<<\"\$out\""
check "keel check still passes on the clean keel.yml" "(cd '$d' && keel check --only schema >/dev/null 2>&1)"

# ---------------------------------------------------------------- release component: semver tag + GitHub Release only

echo "== release component (tag + GitHub Release, no deploy / verify / notify)"
d=$(new_repo reltest)
(cd "$d" && keel init --defaults -- --data 'components=["ci","release"]' >/dev/null)
rel="$d/.github/workflows/release.yml"
check "release component renders release.yml" "[ -f '$rel' ]"
check "release.yml only has plan and promote jobs" "python3 -c 'import yaml,sys; j=yaml.safe_load(open(sys.argv[1]))[\"jobs\"]; assert sorted(j)==[\"plan\",\"promote\"], sorted(j)' '$rel'"
check "release.yml has no deploy, post-deploy, rollback, Sentry, Grafana or notify steps" "! grep -v '^#' '$rel' | grep -qiE 'deploy|rollback|sentry|grafana|notify'"
check "release.yml tags and publishes a GitHub Release" "grep -q 'git tag -a' '$rel' && grep -q 'release create' '$rel'"
semver_script="$work/semver.py"
extract_workflow_python "$rel" "Compute and verify monotonic version" > "$semver_script"
semver_repo="$work/semver-repo"; mkdir -p "$semver_repo"
(cd "$semver_repo" && git init -q && gitc commit -q --allow-empty -m init && git tag v1.3.2)
check "release plan computes the next minor version" \
  "(cd '$semver_repo' && : > out && GITHUB_OUTPUT=out KIND=minor DRY_RUN=true python3 '$semver_script' >/dev/null && grep -qx 'version=v1.4.0' out && grep -qx 'previous_version=v1.3.2' out)"
check "release plan computes the next rc" \
  "(cd '$semver_repo' && : > out && GITHUB_OUTPUT=out KIND=rc DRY_RUN=true python3 '$semver_script' >/dev/null && grep -qx 'version=v1.3.3-rc.1' out)"
lint_output "$d"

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
(cd "$d" && keel init --preset go-backend >/dev/null); commit_all "$d"
printf '\n- Local rule: services talk through the gateway only.\n' >> "$d/AGENTS.md"
printf '\nProject owned text.\n' >> "$d/docs/standards/PROJECT.md"
printf '\n<!-- Custom architecture map note -->\n' >> "$d/docs/ARCHITECTURE_MAP.md"
printf '\n# custom user comment in keel.yml\n' >> "$d/keel.yml"
printf 'rule|logging-contract-go|pkg/a.go|deadbeef1234#1\n' >> "$d/.keel/baselines.txt"
sed -i.bak 's/aim for under 400 changed lines/aim for under 300 changed lines/' "$d/docs/standards/GIT_WORKFLOW.md" && rm "$d/docs/standards/GIT_WORKFLOW.md.bak"
# Simulate older v2.x answers missing backend
sed -i.bak '/^backend: /d' "$d/.keel/answers.yml" && rm "$d/.keel/answers.yml.bak"
# Simulate files keel v2 generated for notifications / production checks, plus a hand-written one
printf '# Generated by keel (https://github.com/brizenchi/keel).\nname: probes\n' > "$d/.github/workflows/probes.yml"
printf '# Generated by keel (https://github.com/brizenchi/keel).\nname: keel-stack-plan\n' > "$d/.github/workflows/keel-stack-plan.yml"
mkdir -p "$d/ops"
printf '# Generated by keel from keel.yml. Do not edit by hand.\nversion: 1\n' > "$d/ops/health.yml"
printf '# Generated by keel from keel.yml (`service.slo`). Do not edit by hand; run `keel sync`.\ngroups: []\n' > "$d/ops/keel-alert-rules.yml"
printf 'name: notify\n# our own workflow, not generated by keel\n' > "$d/.github/workflows/notify.yml"
printf 'notify:\n  provider: feishu\n' >> "$d/keel.yml"
commit_all "$d"

gw="$work/tpl/template/[% if 'docs' in components %]docs[% endif %]/standards/GIT_WORKFLOW.md.jinja"
sed -i.bak 's/\*\*Never force-push `\[\[ default_branch \]\]`/**Do not ever force-push `[[ default_branch ]]`/' "$gw" && rm "$gw.bak"
printf '\nNew upstream paragraph.\n' >> "$work/tpl/template/[% if 'docs' in components %]docs[% endif %]/standards/PROJECT.md.jinja"
printf '\n# upstream keel.yml line\n' >> "$work/tpl/template/keel.yml.jinja"
printf '# upstream baseline line\n' >> "$work/tpl/template/.keel/baselines.txt"
cli="$work/tpl/template/.keel/bin/keel"
{ head -1 "$cli"; printf '# %s\n' "padding that shifts every byte offset in the file" "$(printf 'x%.0s' $(seq 1 200))"; tail -n +2 "$cli"; } > "$cli.new"
mv "$cli.new" "$cli"; chmod +x "$cli"
(cd "$work/tpl" && git add -A && gitc commit -qm v3.1 && git tag v3.1.0)

out=$(cd "$d" && keel status); check "status sees the new release" "grep -q 'v3.1.0 available' <<<\"\$out\""
upd_out=$(cd "$d" && "$test_bash" .keel/bin/keel update 2>&1) && upd_rc=0 || upd_rc=$?
check "update with project's own CLI exits cleanly" "[ $upd_rc = 0 ]"
check "update removes files keel v2 generated (probes, keel-stack plan, health.yml, alert rules) and lists them" \
  "[ ! -e '$d/.github/workflows/probes.yml' ] && [ ! -e '$d/.github/workflows/keel-stack-plan.yml' ] && [ ! -e '$d/ops/health.yml' ] && [ ! -e '$d/ops/keel-alert-rules.yml' ] && grep -q '.github/workflows/probes.yml' <<<\"\$upd_out\" && grep -q 'ops/health.yml' <<<\"\$upd_out\""
check "update keeps a hand-written notify.yml (no keel header)" "grep -q 'our own workflow' '$d/.github/workflows/notify.yml'"
check "update warns about keel.yml settings removed in v3" "grep -q \"removed in keel v3: 'notify:'\" <<<\"\$upd_out\""
check "AGENTS.md project rule kept" "grep -q 'Local rule: services talk through the gateway only.' '$d/AGENTS.md'"
check "local doc edit kept" "grep -q 'aim for under 300 changed lines' '$d/docs/standards/GIT_WORKFLOW.md'"
check "upstream doc change applied" "grep -q 'Do not ever force-push \`main\`' '$d/docs/standards/GIT_WORKFLOW.md'"
check "answers without backend keep backend docs" "[ -f '$d/docs/standards/API_STANDARD.md' ] && grep -q 'backend: true' '$d/.keel/answers.yml'"
check "PROJECT.md untouched" "grep -q 'Project owned text.' '$d/docs/standards/PROJECT.md' && ! grep -q 'New upstream paragraph.' '$d/docs/standards/PROJECT.md'"
check "keel.yml untouched" "grep -q 'custom user comment in keel.yml' '$d/keel.yml' && ! grep -q 'upstream keel.yml line' '$d/keel.yml'"
check "baselines.txt untouched" "grep -q 'deadbeef1234#1' '$d/.keel/baselines.txt' && ! grep -q 'upstream baseline line' '$d/.keel/baselines.txt'"
check "answers record v3.1.0" "grep -q '_commit: v3.1.0' '$d/.keel/answers.yml'"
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
