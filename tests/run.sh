#!/usr/bin/env bash
# keel self-test.
#
# Snapshots the working tree (including uncommitted changes) into a throwaway
# Git repository, then exercises the CLI and the rendered output:
# components on/off, languages, CI modes, aggregate gate, draft skipping,
# PR contract, CI guards, modules, ratchets, release & post-deploy verify,
# synthetic probes, every configuration command, update merges, GitHub dry runs
# and commit-message linting.
#
# Requires: uv, git, python3, actionlint, shellcheck.
# The CLI runs under $KEEL_TEST_BASH (default /bin/bash, i.e. bash 3.2 on
# macOS) to keep it compatible with the oldest shell users are likely to have.
set -euo pipefail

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

snapshot "$work/tpl" v2.0.0

# ---------------------------------------------------------------- init

echo "== init: default components, Go + Node (standalone, aggregate gate)"
d=$(new_repo full)
(cd "$d" && keel init --defaults -- --data 'languages=["go","node"]' \
  --data 'node_projects=[{"dir":"web","scripts":"verify","package_manager":"npm"}]' >/dev/null)
for f in .keel/answers.yml .keel/bin/keel .keel/required-checks.txt .keel/ratchets.yml .keel/ratchet-baseline.txt \
         .keel/architecture.yml .keel/architecture-baseline.txt \
         .github/workflows/keel.yml lefthook.yml .gitleaks.toml .github/pull_request_template.md \
         .github/ISSUE_TEMPLATE/bug_report.yml .github/ISSUE_TEMPLATE/feature_request.yml \
         .github/ISSUE_TEMPLATE/cross_module_change.yml .github/ISSUE_TEMPLATE/config.yml \
         .github/CODEOWNERS .github/dependabot.yml SECURITY.md .editorconfig .gitignore \
         AGENTS.md CLAUDE.md .claude/settings.json docs/ARCHITECTURE_MAP.md \
         docs/standards/GO.md docs/standards/NODE.md docs/standards/AI_ASSISTANTS.md \
         docs/standards/PROJECT.md docs/standards/API_STANDARD.md \
         docs/standards/DATABASE.md docs/standards/INCIDENT_RESPONSE.md; do
  check "generated $f" "[ -e '$d/$f' ]"
done
check "release and probes are opt-in by default" "[ ! -e '$d/.github/workflows/release.yml' ] && [ ! -e '$d/ops/probes.yml' ]"
check "ARCHITECTURE_MAP.md is under 50 lines" "[ \"\$(wc -l < '$d/docs/ARCHITECTURE_MAP.md' | tr -d ' ')\" -lt 50 ]"
check "no PYTHON.md without python" "[ ! -e '$d/docs/standards/PYTHON.md' ]"
check "github_repo detected from origin" "grep -q 'github_repo: acme/full' '$d/.keel/answers.yml'"
check "installed version recorded" "grep -q '_commit: v2.0.0' '$d/.keel/answers.yml'"
check "workflows use @v2" "grep -q 'brizenchi/keel/.github/workflows/go.yml@v2' '$d/.github/workflows/keel.yml'"
check "explicit package manager" "grep -q 'package-manager: \"npm\"' '$d/.github/workflows/keel.yml'"
check "standalone runs on push to main" "grep -q 'branches: \[main\]' '$d/.github/workflows/keel.yml'"
check "pull_request listens for ready_for_review and edited" "grep -q 'ready_for_review' '$d/.github/workflows/keel.yml' && grep -q 'edited' '$d/.github/workflows/keel.yml'"
check "draft skipping enabled by default" "grep -q '!github.event.pull_request.draft' '$d/.github/workflows/keel.yml'"
check "aggregate verify job present" "grep -q '^  verify:' '$d/.github/workflows/keel.yml'"
check "default-branch CI failure notification job present" "grep -q '^  notify-failure:' '$d/.github/workflows/keel.yml' && grep -q 'brizenchi/keel/.github/workflows/notify.yml@v2' '$d/.github/workflows/keel.yml'"
check "required-checks locks only verify" "grep -qx 'verify' '$d/.keel/required-checks.txt'"
check "github dry run lists 1 aggregate required check" "[ \"\$(github_dry_run_checks '$d')\" = 1 ]"
check "issue template config links to repo" "grep -q 'github.com/acme/full/security/advisories/new' '$d/.github/ISSUE_TEMPLATE/config.yml'"
lint_output "$d"
commit_all "$d"
check "status runs" "(cd '$d' && keel status >/dev/null)"
out=$(cd "$d" && keel status); check "status reports up to date" "grep -q 'up to date (v2.0.0)' <<<\"\$out\""
check "refuses to init twice" "! (cd '$d' && keel init --defaults >/dev/null 2>&1)"

echo "== init: legacy per-check mode (ci_aggregate_gate=false)"
d=$(new_repo legacy_checks)
(cd "$d" && keel init --defaults -- --data 'languages=["go","node"]' \
  --data ci_aggregate_gate=false --data ci_skip_draft=false \
  --data 'node_projects=[{"dir":"web","scripts":"verify","package_manager":"npm"}]' >/dev/null)
check "no verify job when ci_aggregate_gate=false" "! grep -q '^  verify:' '$d/.github/workflows/keel.yml'"
check "no draft skip when ci_skip_draft=false" "! grep -q 'pull_request.draft' '$d/.github/workflows/keel.yml'"
check "github dry run lists all 9 individual checks" "[ \"\$(github_dry_run_checks '$d')\" = 9 ]"
lint_output "$d"

echo "== init: minimal (docs only, no languages)"
d=$(new_repo minimal)
(cd "$d" && keel init --defaults -- --data 'components=["docs"]' >/dev/null)
for f in .github/workflows/keel.yml lefthook.yml .gitleaks.toml AGENTS.md .claude .keel/required-checks.txt SECURITY.md .github/CODEOWNERS .github/ISSUE_TEMPLATE .keel/ratchets.yml; do
  check "not generated: $f" "[ ! -e '$d/$f' ]"
done
check "docs and ARCHITECTURE_MAP generated" "[ -f '$d/docs/standards/README.md' ] && [ -f '$d/docs/ARCHITECTURE_MAP.md' ]"
check "no SECURITY.md link without security-policy" "! grep -q '(../../SECURITY.md)' '$d/docs/standards/SECURITY_STANDARD.md'"
lint_output "$d"

echo "== init: library without backend rules"
d=$(new_repo lib)
(cd "$d" && keel init --defaults -- --data 'languages=["python"]' --data backend=false >/dev/null)
for f in API_STANDARD.md DATABASE.md INCIDENT_RESPONSE.md; do
  check "not generated: docs/standards/$f" "[ ! -e '$d/docs/standards/$f' ]"
done
check "AGENTS.md has no HTTP API rules" "! grep -q 'HTTP APIs' '$d/AGENTS.md'"
check "AGENTS.md has no money rule" "! grep -q 'float types for money' '$d/AGENTS.md'"
check "PR template has no API/database items" "! grep -q 'Database changed' '$d/.github/pull_request_template.md'"
check "ratchets.yml omits SQL rules when backend=false" "! grep -q 'sql-string-concat' '$d/.keel/ratchets.yml'"
lint_output "$d"
commit_all "$d"
out=$(cd "$d" && keel components); check "components lists backend as off" "grep -q 'off backend' <<<\"\$out\""

echo "== init: ci component without languages produces no workflow"
d=$(new_repo cionly)
(cd "$d" && keel init --defaults -- --data 'components=["ci","hooks"]' >/dev/null)
check "no empty keel.yml" "[ ! -e '$d/.github/workflows/keel.yml' ]"
check "hooks file valid without commands" "python3 -c 'import yaml,sys; yaml.safe_load(open(sys.argv[1]))' '$d/lefthook.yml'"

echo "== init: Python + Go monorepo, reusable mode"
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
commit_all "$d"
(cd "$d" && keel set ci_aggregate_gate=false >/dev/null)
check "prefixed required check when aggregate off" "grep -qx 'checks / go-services-api / check' '$d/.keel/required-checks.txt'"
check "lint=false omits lint check" "! grep -q 'go-services-api / lint' '$d/.keel/required-checks.txt'"

# ---------------------------------------------------------------- module CLI

echo "== module: keel module add / list"
d=$(new_repo modtest)
(cd "$d" && keel init --defaults -- --data 'languages=["go"]' >/dev/null); commit_all "$d"
(cd "$d" && keel module add services/billing --owner @billing-team --summary "Invoices and ledger" >/dev/null)
check "module add creates services/billing/AGENTS.md" "[ -f '$d/services/billing/AGENTS.md' ]"
check "module AGENTS has Boundaries & Ownership" "grep -q '^## Boundaries & Ownership' '$d/services/billing/AGENTS.md'"
check "module AGENTS has Invariants" "grep -q '^## Invariants (Must Never Break)' '$d/services/billing/AGENTS.md'"
check "module AGENTS has Traps" "grep -q '^## Traps That Already Cost Us' '$d/services/billing/AGENTS.md'"
check "module AGENTS records owner and summary" "grep -q '@billing-team' '$d/services/billing/AGENTS.md' && grep -q 'Invoices and ledger' '$d/services/billing/AGENTS.md'"
printf '\n- Custom invariant: never mutate settled invoices.\n' >> "$d/services/billing/AGENTS.md"
out=$(cd "$d" && keel module add services/billing --owner @other 2>&1)
check "module add warns and does not overwrite" "grep -q 'already exists' <<<\"\$out\" && grep -q 'never mutate settled invoices' '$d/services/billing/AGENTS.md'"
out=$(cd "$d" && keel module list)
check "module list reports created module" "grep -q 'services/billing/AGENTS.md' <<<\"\$out\" && grep -q '@billing-team' <<<\"\$out\""

# ---------------------------------------------------------------- pr-contract & guard.sh

echo "== pr-contract workflow script & guard.sh"
pr_script="$work/pr_contract_check.py"
extract_workflow_python "$repo/.github/workflows/pr-contract.yml" "Check PR body contract" > "$pr_script"

good_body=$'## What and why\n\nFixes race condition in billing webhook retry handler.\n\n## Impact and risk\n\nLow risk. Rollback by reverting this PR.\n'
check "pr-contract accepts valid PR body" \
  "PR_BODY=\"\$good_body\" PR_TITLE='fix(billing): serialize retries' PR_ACTOR='alice' REQUIRE_LINKED_ISSUE=false REQUIRED_SECTIONS='What and why,Impact and risk' python3 '$pr_script' >/dev/null"

empty_template=$'## What and why\n\n<!-- Context -->\n\n## Impact and risk\n\n- [ ] New configuration: example\n<!-- Rollback -->\n'
check "pr-contract rejects comments-only and unchecked template" \
  "! PR_BODY=\"\$empty_template\" PR_TITLE='feat: test' PR_ACTOR='alice' REQUIRE_LINKED_ISSUE=false REQUIRED_SECTIONS='What and why,Impact and risk' python3 '$pr_script' >/dev/null"

na_body=$'## What and why\n\nAdd cache.\n\n## Impact and risk\n\nN/A\n'
check "pr-contract rejects placeholder N/A" \
  "! PR_BODY=\"\$na_body\" PR_TITLE='feat: cache' PR_ACTOR='alice' REQUIRE_LINKED_ISSUE=false REQUIRED_SECTIONS='What and why,Impact and risk' python3 '$pr_script' >/dev/null"

commented_issue=$'## What and why\n\nFix crash.\n<!-- Closes #123 -->\n\n## Impact and risk\n\nRollback via git revert.\n'
check "pr-contract rejects missing linked issue when required" \
  "! PR_BODY=\"\$commented_issue\" PR_TITLE='fix: crash' PR_ACTOR='alice' REQUIRE_LINKED_ISSUE=true REQUIRED_SECTIONS='What and why,Impact and risk' python3 '$pr_script' >/dev/null"

linked_kw=$'## What and why\n\nFix crash. Closes #123\n\n## Impact and risk\n\nRollback via git revert.\n'
check "pr-contract accepts Closes #123 when required" \
  "PR_BODY=\"\$linked_kw\" PR_TITLE='fix: crash' PR_ACTOR='alice' REQUIRE_LINKED_ISSUE=true REQUIRED_SECTIONS='What and why,Impact and risk' python3 '$pr_script' >/dev/null"

linked_url=$'## What and why\n\nFix crash: https://github.com/acme/app/issues/42\n\n## Impact and risk\n\nRollback via git revert.\n'
check "pr-contract accepts full GitHub issue URL when required" \
  "PR_BODY=\"\$linked_url\" PR_TITLE='fix: crash' PR_ACTOR='alice' REQUIRE_LINKED_ISSUE=true REQUIRED_SECTIONS='What and why,Impact and risk' python3 '$pr_script' >/dev/null"

check "pr-contract bypasses dependabot" \
  "PR_BODY='' PR_TITLE='chore(deps): bump foo' PR_ACTOR='dependabot[bot]' REQUIRE_LINKED_ISSUE=true REQUIRED_SECTIONS='What and why,Impact and risk' python3 '$pr_script' >/dev/null"

d=$(new_repo guardtest)
(cd "$d" && keel init --defaults -- --data 'languages=["go"]' >/dev/null); commit_all "$d"
check "guard.sh allows gh pr create when require_linked_issue=false" \
  "CLAUDE_PROJECT_DIR='$d' '$d/.claude/hooks/guard.sh' <<< '{\"tool_input\":{\"command\":\"gh pr create --title test --body hello\"}}' >/dev/null 2>&1"
(cd "$d" && keel set require_linked_issue=true >/dev/null); commit_all "$d"
check "guard.sh blocks gh pr create without issue when require_linked_issue=true" \
  "! CLAUDE_PROJECT_DIR='$d' '$d/.claude/hooks/guard.sh' <<< '{\"tool_input\":{\"command\":\"gh pr create --title test --body hello\"}}' >/dev/null 2>&1"
check "guard.sh allows gh pr create with Closes #99 when require_linked_issue=true" \
  "CLAUDE_PROJECT_DIR='$d' '$d/.claude/hooks/guard.sh' <<< '{\"tool_input\":{\"command\":\"gh pr create --title test --body '\''Fixes bug. Closes #99'\''\"}}' >/dev/null 2>&1"
push_notice=$(CLAUDE_PROJECT_DIR="$d" "$d/.claude/hooks/guard.sh" <<< '{"tool_input":{"command":"git push origin main"}}' 2>&1)
check "guard.sh emits non-blocking reminder on git push without issue ref" \
  "grep -q 'require_linked_issue is enabled' <<<\"\$push_notice\""

# ---------------------------------------------------------------- ci-guards

echo "== ci-guards workflow script"
guards_script="$work/ci_guards_check.py"
extract_workflow_python "$repo/.github/workflows/ci-guards.yml" "Check workflow job timeouts" > "$guards_script"
check "ci-guards passes on keel's own workflows" \
  "MAX_TIMEOUT=60 WORKFLOWS_DIR='$repo/.github/workflows' python3 '$guards_script' >/dev/null"
bad_wf="$work/bad_wf"; mkdir -p "$bad_wf"
cat > "$bad_wf/test.yml" <<'YAML'
name: test
on: [pull_request]
jobs:
  caller:
    uses: ./.github/workflows/other.yml
  missing_timeout:
    runs-on: ubuntu-latest
    steps:
      - run: echo hi
YAML
check "ci-guards rejects PR runner job missing timeout-minutes" \
  "! MAX_TIMEOUT=60 WORKFLOWS_DIR='$bad_wf' python3 '$guards_script' >/dev/null"
cat > "$bad_wf/test.yml" <<'YAML'
name: test
on: [pull_request]
jobs:
  caller:
    uses: ./.github/workflows/other.yml
  with_timeout:
    runs-on: ubuntu-latest
    timeout-minutes: 15
    steps:
      - run: echo hi
YAML
check "ci-guards accepts bounded timeout-minutes and skips reusable callers" \
  "MAX_TIMEOUT=60 WORKFLOWS_DIR='$bad_wf' python3 '$guards_script' >/dev/null"

# ---------------------------------------------------------------- ratchets

echo "== ratchets: init / check / prune + immutable migrations"
d=$(new_repo rattest)
(cd "$d" && keel init --defaults -- --data 'languages=["go","node","python"]' >/dev/null)
mkdir -p "$d/pkg/repo" "$d/web" "$d/pyapp" "$d/migrations"
cat > "$d/pkg/repo/user.go" <<'GO'
package repo
import "fmt"
func GetUser(id string) string {
    fmt.Println("legacy print")
    return fmt.Sprintf("SELECT * FROM users WHERE id = '%s'", id)
}
GO
cat > "$d/pkg/repo/user_test.go" <<'GO'
package repo
import "time"
func TestLegacy() { time.Sleep(time.Second) }
GO
cat > "$d/migrations/001_init.sql" <<'SQL'
CREATE TABLE users (id TEXT PRIMARY KEY);
SQL
commit_all "$d"
check "ratchet check fails before init on legacy violations" "! (cd '$d' && keel ratchet check >/dev/null 2>&1)"
(cd "$d" && keel ratchet init >/dev/null)
check "ratchet init records baseline entries" "[ \"\$(grep -cvE '^(#|$)' '$d/.keel/ratchet-baseline.txt')\" = 3 ]"
check "ratchet check passes immediately after init" "(cd '$d' && keel ratchet check >/dev/null)"
commit_all "$d"

printf 'console.log("new leak")\n' > "$d/web/app.ts"
check "ratchet check fails on new console.log violation" "! (cd '$d' && keel ratchet check >/dev/null 2>&1)"
rm "$d/web/app.ts"

printf 'ALTER TABLE users ADD COLUMN name TEXT;\n' >> "$d/migrations/001_init.sql"
check "ratchet check fails on edited historical SQL migration" "! (cd '$d' && keel ratchet check >/dev/null 2>&1)"
(cd "$d" && git checkout -- migrations/001_init.sql)

# Fix one legacy violation -> check reports stale entry, strict-prune fails, prune tightens baseline
cat > "$d/pkg/repo/user_test.go" <<'GO'
package repo
func TestFixed() {}
GO
out=$(cd "$d" && keel ratchet check)
check "ratchet check hints to prune fixed entry" "grep -q 'keel ratchet prune' <<<\"\$out\""
check "ratchet check --strict-prune fails with stale entry" "! (cd '$d' && keel ratchet check --strict-prune >/dev/null 2>&1)"
(cd "$d" && keel ratchet prune >/dev/null)
check "ratchet prune tightens baseline to 2 entries" "[ \"\$(grep -cvE '^(#|$)' '$d/.keel/ratchet-baseline.txt')\" = 2 ]"
check "ratchet check --strict-prune passes after prune" "(cd '$d' && keel ratchet check --strict-prune >/dev/null)"

# Ensure prune NEVER adds a new violation to baseline
printf 'print("sneaky")\n' > "$d/pyapp/worker.py"
(cd "$d" && keel ratchet prune >/dev/null)
check "ratchet prune never adds new violations" "! (cd '$d' && keel ratchet check >/dev/null 2>&1)"
rm "$d/pyapp/worker.py"

# ---------------------------------------------------------------- extensible rules (co-change, root-guard, keel rule)

echo "== rules: keel rule + co-change + root-guard"
out=$(cd "$d" && keel rule list)
check "rule list shows built-in rules" "grep -q 'logging-contract-go' <<<\"\$out\""
(cd "$d" && keel rule add api-sync --type co-change --when 'api/**' --require 'web/types/**' --message 'Update web types with API changes' >/dev/null)
check "rule add appends co-change rule" "grep -q 'id: api-sync' '$d/.keel/ratchets.yml'"
mkdir -p "$d/api" "$d/web/types"
printf 'openapi: 3.1.0\n' > "$d/api/schema.yaml"
check "co-change fails when companion file missing" "! (cd '$d' && keel ratchet check >/dev/null 2>&1)"
printf 'export type User = { id: string };\n' > "$d/web/types/user.ts"
check "co-change passes when companion file updated" "(cd '$d' && keel ratchet check >/dev/null)"
commit_all "$d"

(cd "$d" && keel rule add clean-root --type root-guard --allow '.github,.keel,.claude,docs,pkg,web,pyapp,migrations,api,lefthook.yml,.gitleaks.toml,.editorconfig,.gitignore,AGENTS.md,CLAUDE.md,SECURITY.md' --message 'Keep repo root clean' >/dev/null)
check "root-guard passes on clean root" "(cd '$d' && keel ratchet check >/dev/null)"
printf 'stray report\n' > "$d/stray_report.txt"
check "root-guard blocks stray root file" "! (cd '$d' && keel ratchet check >/dev/null 2>&1)"
(cd "$d" && keel rule disable clean-root >/dev/null)
check "rule disable turns off root-guard" "(cd '$d' && keel ratchet check >/dev/null)"
(cd "$d" && keel rule enable clean-root >/dev/null)
check "rule enable re-activates root-guard" "! (cd '$d' && keel ratchet check >/dev/null 2>&1)"
rm "$d/stray_report.txt"
(cd "$d" && keel rule remove clean-root >/dev/null)
check "rule remove deletes rule from ratchets.yml" "! grep -q 'id: clean-root' '$d/.keel/ratchets.yml'"

# ---------------------------------------------------------------- custom actions

echo "== custom actions: keel action add / list / remove & verify integration"
d=$(new_repo acttest)
(cd "$d" && keel init --defaults -- --data 'languages=["go"]' >/dev/null); commit_all "$d"
(cd "$d" && keel action add e2e --run 'echo e2e ok' --dir web --paths 'web/**,api/**' --timeout 10 >/dev/null)
check "action add renders action-e2e with timeout and path filter" \
  "grep -q '^  action-e2e:' '$d/.github/workflows/keel.yml' && grep -q 'timeout-minutes: 10' '$d/.github/workflows/keel.yml' && grep -q 'Check changed paths' '$d/.github/workflows/keel.yml'"
check "required custom action is wired into verify needs" \
  "grep -E '^    needs: \[.*action-e2e.*\]' '$d/.github/workflows/keel.yml'"
commit_all "$d"

(cd "$d" && keel action add opt-bench --uses './.github/workflows/bench.yml' --required false >/dev/null)
check "optional uses action rendered and excluded from verify needs" \
  "grep -q '^  action-opt-bench:' '$d/.github/workflows/keel.yml' && ! grep -E '^    needs: \[.*action-opt-bench.*\]' '$d/.github/workflows/keel.yml'"
out=$(cd "$d" && keel action list)
check "action list shows both custom actions" "grep -q 'action-e2e' <<<\"\$out\" && grep -q 'action-opt-bench' <<<\"\$out\""
commit_all "$d"

(cd "$d" && keel set ci_aggregate_gate=false >/dev/null)
check "required-checks includes required custom action and omits optional one" \
  "grep -qx 'action-e2e' '$d/.keel/required-checks.txt' && ! grep -q 'action-opt-bench' '$d/.keel/required-checks.txt'"
commit_all "$d"
(cd "$d" && keel action remove opt-bench >/dev/null)
check "action remove deletes job from keel.yml" "! grep -q 'action-opt-bench' '$d/.github/workflows/keel.yml'"
lint_output "$d"

# ---------------------------------------------------------------- architecture boundaries

echo "== architecture: Go / TS / Python import boundaries + ratchet"
d=$(new_repo archtest)
(cd "$d" && keel init --defaults -- --data 'languages=["go","node","python"]' >/dev/null)
(cd "$d" && keel arch add-rule api-no-db --from 'internal/api/**/*.go' --forbid 'internal/db,database/sql' --message 'API must call services' >/dev/null)
(cd "$d" && keel arch add-rule ui-no-server --from 'web/components/**/*.tsx' --forbid '**/server/**' --message 'UI must use API client' >/dev/null)
(cd "$d" && keel arch add-rule domain-no-infra --from 'src/domain/**/*.py' --forbid 'src.infra*' --message 'Domain must stay pure' >/dev/null)
out=$(cd "$d" && keel arch list)
check "arch list shows all 3 rules" "grep -q 'api-no-db' <<<\"\$out\" && grep -q 'ui-no-server' <<<\"\$out\" && grep -q 'domain-no-infra' <<<\"\$out\""

mkdir -p "$d/internal/api" "$d/web/components" "$d/src/domain"
cat > "$d/internal/api/handler.go" <<'GO'
package api
import (
	"fmt"
	"github.com/acme/app/internal/db"
)
var _ = fmt.Sprint
var _ = db.Open
GO
cat > "$d/web/components/Card.tsx" <<'TS'
import { query } from '../server/db';
export const Card = () => query();
TS
cat > "$d/src/domain/order.py" <<'PY'
from src.infra.redis import cache
def run(): return cache
PY
commit_all "$d"

check "arch check catches Go, TS, and Python boundary violations" "! (cd '$d' && keel arch check >/dev/null 2>&1)"
(cd "$d" && keel arch init >/dev/null)
check "arch init baselines all 3 legacy violations" "[ \"\$(grep -cvE '^(#|$)' '$d/.keel/architecture-baseline.txt')\" = 3 ]"
check "arch check passes immediately after init" "(cd '$d' && keel arch check >/dev/null)"

cat > "$d/internal/api/new_handler.go" <<'GO'
package api
import "database/sql"
var _ = sql.ErrNoRows
GO
check "arch check blocks new forbidden Go import" "! (cd '$d' && keel arch check >/dev/null 2>&1)"
rm "$d/internal/api/new_handler.go"

cat > "$d/src/domain/order.py" <<'PY'
def run(): return True
PY
check "arch check --strict-prune fails after legacy violation fixed" "! (cd '$d' && keel arch check --strict-prune >/dev/null 2>&1)"
(cd "$d" && keel arch prune >/dev/null)
check "arch prune tightens baseline to 2 entries" "[ \"\$(grep -cvE '^(#|$)' '$d/.keel/architecture-baseline.txt')\" = 2 ]"
check "arch check --strict-prune passes after prune" "(cd '$d' && keel arch check --strict-prune >/dev/null)"

# ---------------------------------------------------------------- release & post-deploy-verify

echo "== release & post-deploy-verify"
d=$(new_repo reltest)
(cd "$d" && keel init --defaults -- --data 'languages=["go"]' >/dev/null); commit_all "$d"
(cd "$d" && keel enable release >/dev/null)
check "enable release generates release.yml" "[ -f '$d/.github/workflows/release.yml' ]"
check "release.yml has serial concurrency lock" "grep -q 'cancel-in-progress: false' '$d/.github/workflows/release.yml'"
check "release.yml calls post-deploy-verify@v2" "grep -q 'brizenchi/keel/.github/workflows/post-deploy-verify.yml@v2' '$d/.github/workflows/release.yml'"
check "release.yml calls notify@v2 for release and rollback" "grep -q 'brizenchi/keel/.github/workflows/notify.yml@v2' '$d/.github/workflows/release.yml' && grep -q '^  notify-rollback:' '$d/.github/workflows/release.yml'"
check "release.yml has rollback job that exits 1" "grep -q '^  rollback:' '$d/.github/workflows/release.yml' && grep -q 'exit 1' '$d/.github/workflows/release.yml'"
lint_output "$d"

pdv_script="$work/post_deploy_verify.py"
extract_workflow_python "$repo/.github/workflows/post-deploy-verify.yml" "HTTP health probe" > "$pdv_script"

# Start a tiny local HTTP test server on an ephemeral port (probes + reliable notify endpoints)
srv_port_file="$work/srv.port"
python3 - "$srv_port_file" <<'PY' &
import base64, hashlib, hmac, http.server, json, socketserver, sys
flaky_calls = {"count": 0}
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/healthz":
            self.send_response(200); self.end_headers(); self.wfile.write(b'{"status":"ok"}')
        else:
            self.send_response(503); self.end_headers(); self.wfile.write(b'{"status":"down"}')
    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length).decode("utf-8", errors="replace")
        data = json.loads(raw) if raw.strip() else {}
        if self.path == "/feishu-ok":
            self.send_response(200); self.end_headers(); self.wfile.write(b'{"code":0,"msg":"success"}')
        elif self.path == "/feishu-signed":
            ts = str(data.get("timestamp", ""))
            sig = str(data.get("sign", ""))
            expected = base64.b64encode(hmac.new(f"{ts}\ntest-secret".encode(), b"", digestmod=hashlib.sha256).digest()).decode()
            if ts and sig == expected:
                self.send_response(200); self.end_headers(); self.wfile.write(b'{"StatusCode":0,"StatusMessage":"success"}')
            else:
                self.send_response(200); self.end_headers(); self.wfile.write(b'{"code":19021,"msg":"sign match fail"}')
        elif self.path == "/feishu-bad":
            # Simulates Feishu returning HTTP 200 with business error code != 0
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

check "post-deploy-verify passes on healthy endpoint" \
  "HEALTH_URL='http://127.0.0.1:$srv_port/healthz' EXPECT_STATUS=200 EXPECT_BODY='\"status\":\"ok\"' MAX_LATENCY_MS=5000 TIMEOUT_SECONDS=5 RETRIES=1 RETRY_INTERVAL=0 python3 '$pdv_script' >/dev/null"
check "post-deploy-verify fails on unhealthy endpoint" \
  "! HEALTH_URL='http://127.0.0.1:$srv_port/down' EXPECT_STATUS=200 EXPECT_BODY='' MAX_LATENCY_MS=5000 TIMEOUT_SECONDS=5 RETRIES=1 RETRY_INTERVAL=0 python3 '$pdv_script' >/dev/null"

# ---------------------------------------------------------------- probes

echo "== probes: ops/probes.yml & keel probe run"
d=$(new_repo probetest)
(cd "$d" && keel init --defaults -- --data 'languages=["go"]' >/dev/null); commit_all "$d"
(cd "$d" && keel enable probes >/dev/null)
check "enable probes generates ops/probes.yml and probes.yml" "[ -f '$d/ops/probes.yml' ] && [ -f '$d/.github/workflows/probes.yml' ]"
check "ops/probes.yml defaults to feishu with 5 standard routes" \
  "grep -q 'alert_format: feishu' '$d/ops/probes.yml' && grep -q 'p0_prod:' '$d/ops/probes.yml' && grep -q 'ext_api:' '$d/ops/probes.yml'"
lint_output "$d"
check "probe run --dry-run passes on empty config" "(cd '$d' && keel probe run --dry-run >/dev/null)"

cat > "$d/ops/probes.yml" <<YAML
version: 1
alert_format: feishu
repeat_alert_minutes: 60
routing:
  p0_prod: ALERT_WEBHOOK_P0_PROD
  ext_api: ALERT_WEBHOOK_EXT_API
  heartbeat: ALERT_WEBHOOK_HEARTBEAT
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
out=$(cd "$d" && keel probe run --dry-run 2>&1 || true)
check "probe run --dry-run reports OK + FAIL and previews Feishu card" \
  "grep -q 'OK   \[endpoint\] local-ok' <<<\"\$out\" && grep -q 'FAIL \[vendor\] local-down' <<<\"\$out\" && grep -q '\"msg_type\": \"interactive\"' <<<\"\$out\""

# Test state transition: FIRING -> suppressed ongoing -> RESOLVED
state_file="$d/.keel/probe-state.json"
out1=$(cd "$d" && keel probe run --state "$state_file" 2>&1 || true)
check "first failure triggers FIRING alert (gracefully skipped without secret)" "grep -q 'skip alert: route .ext_api.' <<<\"\$out1\""
out2=$(cd "$d" && keel probe run --state "$state_file" 2>&1 || true)
check "immediate repeat failure suppresses duplicate alert" "! grep -q 'skip alert: route .ext_api.' <<<\"\$out2\""
sed -i.bak 's#/down#/healthz#' "$d/ops/probes.yml" && rm "$d/ops/probes.yml.bak"
out3=$(cd "$d" && keel probe run --state "$state_file" --dry-run --heartbeat 2>&1)
check "recovery triggers RESOLVED and heartbeat uses heartbeat route" \
  "grep -q '\[RESOLVED\] local-down' <<<\"\$out3\" && grep -q 'route=heartbeat' <<<\"\$out3\""

# ---------------------------------------------------------------- reliable notifications

echo "== notify: retries, Feishu strict JSON receipt, HMAC signing, fallback & CLI"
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
check "notify.yml fails over to fallback webhook when primary fails" \
  "PROVIDER=feishu TITLE='t' MESSAGE='m' SEVERITY=P0 EVENT=test COLOR=red RETRIES=1 RETRY_DELAY=0 FAIL_ON_ERROR=true WEBHOOK_URL='http://127.0.0.1:$srv_port/feishu-bad' FALLBACK_WEBHOOK_URL='http://127.0.0.1:$srv_port/fallback' python3 '$notify_script' >/dev/null"

out=$(cd "$d" && FEISHU_SIGN_SECRET=test-secret keel notify test --route p0_prod --dry-run)
check "keel notify test --dry-run prints signed Feishu card" \
  "grep -q '\"sign\":' <<<\"\$out\" && grep -q '\"msg_type\": \"interactive\"' <<<\"\$out\""
check "keel notify test delivers to signed Feishu endpoint" \
  "(cd '$d' && ALERT_WEBHOOK_P0_PROD='http://127.0.0.1:$srv_port/feishu-signed' FEISHU_SIGN_SECRET='test-secret' keel notify test --route p0_prod --retry-delay 0 >/dev/null)"
check "keel notify test rejects Feishu code!=0 without fallback" \
  "! (cd '$d' && ALERT_WEBHOOK_P0_PROD='http://127.0.0.1:$srv_port/feishu-bad' keel notify test --route p0_prod --retry-delay 0 >/dev/null 2>&1)"
check "keel notify test fails over to ALERT_WEBHOOK_FALLBACK" \
  "(cd '$d' && ALERT_WEBHOOK_P0_PROD='http://127.0.0.1:$srv_port/feishu-bad' ALERT_WEBHOOK_FALLBACK='http://127.0.0.1:$srv_port/fallback' keel notify test --route p0_prod --retry-delay 0 >/dev/null)"

kill "$srv_pid" 2>/dev/null || true

# ---------------------------------------------------------------- configure

echo "== configure: enable / disable / set / add / remove"
d=$(new_repo cfg)
(cd "$d" && keel init --defaults -- --data 'languages=["go"]' >/dev/null); commit_all "$d"

(cd "$d" && keel disable ai dependabot issue-templates >/dev/null)
check "disable ai removes AGENTS.md and .claude" "[ ! -e '$d/AGENTS.md' ] && [ ! -e '$d/.claude' ]"
check "disable dependabot removes dependabot.yml" "[ ! -e '$d/.github/dependabot.yml' ]"
check "disable issue-templates removes ISSUE_TEMPLATE" "[ ! -e '$d/.github/ISSUE_TEMPLATE' ]"
check "disable keeps the installed version" "grep -q '_commit: v2.0.0' '$d/.keel/answers.yml'"
commit_all "$d"

(cd "$d" && keel enable ai >/dev/null)
check "enable ai restores AGENTS.md" "[ -f '$d/AGENTS.md' ] && [ -f '$d/.claude/settings.json' ]"
commit_all "$d"

(cd "$d" && keel disable backend >/dev/null)
check "disable backend removes API_STANDARD.md" "[ ! -e '$d/docs/standards/API_STANDARD.md' ] && grep -q 'backend: false' '$d/.keel/answers.yml'"
commit_all "$d"
(cd "$d" && keel enable backend >/dev/null)
check "enable backend restores API_STANDARD.md" "[ -f '$d/docs/standards/API_STANDARD.md' ] && grep -q 'HTTP APIs' '$d/AGENTS.md'"
commit_all "$d"

check "rejects unknown component" "! (cd '$d' && keel enable nope >/dev/null 2>&1)"

echo "dirty" > "$d/dirty.txt"
check "refuses to change a dirty tree" "! (cd '$d' && keel disable ai >/dev/null 2>&1)"
out=$(cd "$d" && keel disable ai 2>&1 || true); check "dirty tree message mentions commit" "grep -q 'Commit or stash' <<<\"\$out\""
rm "$d/dirty.txt"

(cd "$d" && keel set default_branch=develop >/dev/null)
check "set default_branch updates the workflow" "grep -q 'branches: \[develop\]' '$d/.github/workflows/keel.yml'"
commit_all "$d"

(cd "$d" && keel set ci_aggregate_gate=false >/dev/null)
commit_all "$d"
(cd "$d" && keel add go_modules dir=services/api lint=false >/dev/null)
check "add go module adds a job" "grep -q 'go-services-api:' '$d/.github/workflows/keel.yml'"
check "add go module keeps lint=false" "! grep -q 'go-services-api / lint' '$d/.keel/required-checks.txt'"
commit_all "$d"

(cd "$d" && keel add node_projects dir=web >/dev/null)
check "add node project enables the node language" "grep -q 'node-web:' '$d/.github/workflows/keel.yml' && [ -f '$d/docs/standards/NODE.md' ]"
commit_all "$d"

(cd "$d" && keel add commit_scopes api web >/dev/null)
check "add commit scopes" "grep -q '\`web\`' '$d/docs/standards/GIT_WORKFLOW.md'"
commit_all "$d"

(cd "$d" && keel remove go_modules services/api >/dev/null)
check "remove go module removes its job" "! grep -q 'go-services-api' '$d/.github/workflows/keel.yml'"
check "remove unknown entry fails" "! (cd '$d' && git add -A && gitc commit -qm x >/dev/null; keel remove go_modules nope >/dev/null 2>&1)"
lint_output "$d"

# ---------------------------------------------------------------- update

echo "== update: keeps local edits, applies upstream changes"
d=$(new_repo upd)
(cd "$d" && keel init --defaults -- --data 'languages=["go"]' >/dev/null); commit_all "$d"
(cd "$d" && keel enable probes >/dev/null); commit_all "$d"
printf '\n- Local rule: services talk through the gateway only.\n' >> "$d/AGENTS.md"
printf '\nProject owned text.\n' >> "$d/docs/standards/PROJECT.md"
printf '\n<!-- Custom architecture map note -->\n' >> "$d/docs/ARCHITECTURE_MAP.md"
printf 'logging-contract-go|pkg/a.go|deadbeef1234#1\n' >> "$d/.keel/ratchet-baseline.txt"
printf '# custom architecture note\n' >> "$d/.keel/architecture.yml"
printf 'api-no-db|internal/api/a.go|database/sql#1\n' >> "$d/.keel/architecture-baseline.txt"
printf '# custom probe comment\n' >> "$d/ops/probes.yml"
sed -i.bak 's/aim for under 400 changed lines/aim for under 300 changed lines/' "$d/docs/standards/GIT_WORKFLOW.md" && rm "$d/docs/standards/GIT_WORKFLOW.md.bak"
# answers written before the backend question existed
sed -i.bak '/^backend: /d' "$d/.keel/answers.yml" && rm "$d/.keel/answers.yml.bak"
commit_all "$d"
gw="$work/tpl/template/[% if 'docs' in components %]docs[% endif %]/standards/GIT_WORKFLOW.md.jinja"
sed -i.bak 's/\*\*Never force-push `\[\[ default_branch \]\]`/**Do not ever force-push `[[ default_branch ]]`/' "$gw" && rm "$gw.bak"
printf '\nNew upstream paragraph.\n' >> "$work/tpl/template/[% if 'docs' in components %]docs[% endif %]/standards/PROJECT.md.jinja"
printf '\nNew upstream arch line.\n' >> "$work/tpl/template/[% if 'docs' in components %]docs[% endif %]/ARCHITECTURE_MAP.md.jinja"
printf '# upstream baseline line\n' >> "$work/tpl/template/.keel/[% if 'ratchets' in components %]ratchet-baseline.txt[% endif %]"
printf '# upstream arch line\n' >> "$work/tpl/template/.keel/[% if 'architecture' in components %]architecture.yml[% endif %]"
printf '# upstream arch baseline\n' >> "$work/tpl/template/.keel/[% if 'architecture' in components %]architecture-baseline.txt[% endif %]"
printf '# upstream probes line\n' >> "$work/tpl/template/[% if 'probes' in components %]ops[% endif %]/probes.yml.jinja"
# the new release also changes the CLI, which then replaces itself mid-run
cli="$work/tpl/template/.keel/bin/keel"
{ head -1 "$cli"; printf '# %s\n' "padding that shifts every byte offset in the file" "$(printf 'x%.0s' $(seq 1 200))"; tail -n +2 "$cli"; } > "$cli.new"
mv "$cli.new" "$cli"; chmod +x "$cli"
(cd "$work/tpl" && git add -A && gitc commit -qm v2.1 && git tag v2.1.0)
out=$(cd "$d" && keel status); check "status sees the new release" "grep -q 'v2.1.0 available' <<<\"\$out\""
check "update with the project's own CLI exits cleanly" "(cd '$d' && '$test_bash' .keel/bin/keel update >/dev/null 2>&1)"
check "AGENTS.md project rule kept" "grep -q 'Local rule: services talk through the gateway only.' '$d/AGENTS.md'"
check "local doc edit kept" "grep -q 'aim for under 300 changed lines' '$d/docs/standards/GIT_WORKFLOW.md'"
check "upstream doc change applied" "grep -q 'Do not ever force-push \`main\`' '$d/docs/standards/GIT_WORKFLOW.md'"
check "answers without backend keep backend docs" "[ -f '$d/docs/standards/API_STANDARD.md' ] && grep -q 'backend: true' '$d/.keel/answers.yml'"
check "PROJECT.md untouched" "grep -q 'Project owned text.' '$d/docs/standards/PROJECT.md' && ! grep -q 'New upstream paragraph.' '$d/docs/standards/PROJECT.md'"
check "ARCHITECTURE_MAP.md untouched" "grep -q 'Custom architecture map note' '$d/docs/ARCHITECTURE_MAP.md' && ! grep -q 'New upstream arch line.' '$d/docs/ARCHITECTURE_MAP.md'"
check "ratchet-baseline.txt untouched" "grep -q 'deadbeef1234#1' '$d/.keel/ratchet-baseline.txt' && ! grep -q 'upstream baseline line' '$d/.keel/ratchet-baseline.txt'"
check "architecture.yml untouched" "grep -q 'custom architecture note' '$d/.keel/architecture.yml' && ! grep -q 'upstream arch line' '$d/.keel/architecture.yml'"
check "architecture-baseline.txt untouched" "grep -q 'database/sql#1' '$d/.keel/architecture-baseline.txt' && ! grep -q 'upstream arch baseline' '$d/.keel/architecture-baseline.txt'"
check "ops/probes.yml untouched" "grep -q 'custom probe comment' '$d/ops/probes.yml' && ! grep -q 'upstream probes line' '$d/ops/probes.yml'"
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
