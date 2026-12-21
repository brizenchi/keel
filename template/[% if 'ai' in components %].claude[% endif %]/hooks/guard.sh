#!/usr/bin/env bash
# PreToolUse(Bash): refuse commands that bypass the repository's safety
# checks. Exit code 2 blocks the command and shows the reason to the assistant.
# See docs/standards/GIT_WORKFLOW.md and docs/standards/AI_ASSISTANTS.md.
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$(dirname "$0")/lib.sh"

cmd=$(json_field '.tool_input.command' <<<"$(cat)")
[ -n "$cmd" ] || exit 0

block() { echo "Blocked by .claude/hooks/guard.sh: $1" >&2; exit 2; }

if grep -Eq -- '(^|[[:space:]])--no-verify([[:space:]]|$)' <<<"$cmd"; then
  block "--no-verify skips the commit hooks (format, commit message, secret scan). Fix the reported problem instead."
fi
if grep -Eq -- 'git[[:space:]]+push([^|;&]*)[[:space:]](--force|--force-with-lease|-f)([[:space:]=]|$)' <<<"$cmd"; then
  block "force push rewrites shared history. Ask the user to do it explicitly if it is really needed."
fi
if grep -Eq -- 'git[[:space:]]+add([^|;&]*)[[:space:]](-f|--force)[[:space:]][^|;&]*\.env' <<<"$cmd"; then
  block "force-adding .env files would commit secrets."
fi

# Optional linked-issue guard when require_linked_issue: true in .keel/answers.yml.
repo_root=${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}
if [ -f "$repo_root/.keel/answers.yml" ] && grep -Eq '^require_linked_issue:[[:space:]]*true([[:space:]]|$)' "$repo_root/.keel/answers.yml"; then
  issue_re='((close[sd]?|fix(e[sd])?|resolve[sd]?)[[:space:]]*:?[[:space:]]*([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#[0-9]+|https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/issues/[0-9]+)'

  if grep -Eq -- '(^|[|;&[:space:]])gh[[:space:]]+pr[[:space:]]+create([[:space:]]|$)' <<<"$cmd"; then
    if ! grep -Eq -- '(^|[[:space:]])(--web|-w)([[:space:]]|$)' <<<"$cmd"; then
      has_issue=false
      if grep -Eiq -- "$issue_re" <<<"$cmd"; then
        has_issue=true
      else
        body_file=$(sed -nE 's/.*(--body-file|-F)[=[:space:]]+["'\'']?([^"'\''[:space:]]+)["'\'']?.*/\2/p' <<<"$cmd" | head -1)
        if [ -n "$body_file" ]; then
          [ -f "$body_file" ] || body_file="$repo_root/$body_file"
          if [ -f "$body_file" ] && grep -Eiq -- "$issue_re" "$body_file"; then
            has_issue=true
          fi
        fi
      fi
      if [ "$has_issue" = false ]; then
        block "require_linked_issue is enabled: include a linked issue (e.g. 'Closes #123' or a GitHub issue URL) in the PR body."
      fi
    fi
  fi

  if grep -Eq -- '(^|[|;&[:space:]])git[[:space:]]+push([[:space:]]|$)' <<<"$cmd"; then
    if ! grep -Eq -- '(^|[[:space:]])(--delete|-d|--tags|--dry-run|-n)([[:space:]]|$)' <<<"$cmd"; then
      branch=$(git -C "$repo_root" symbolic-ref --short HEAD 2>/dev/null || true)
      head_msg=$(git -C "$repo_root" log -1 --format=%B 2>/dev/null || true)
      if ! grep -Eiq -- '(#[0-9]+|issues/[0-9]+)' <<<"$branch $head_msg" && \
         ! grep -Eiq -- '(^|[/_-])(issue-)?[0-9]+([/_-]|$)' <<<"$branch"; then
        echo "Notice (.claude/hooks/guard.sh): require_linked_issue is enabled, and neither the branch ('$branch') nor HEAD commit references an issue. Include 'Closes #<number>' or a GitHub issue URL when opening the PR." >&2
      fi
    fi
  fi
fi

exit 0
