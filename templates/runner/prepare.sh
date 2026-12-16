#!/usr/bin/env bash
# Stage: prepare  (docs/02-architecture.md, docs/03-runners.md "Shared expensive resources")
# Puts the workspace ($FACTORY_WS = answers runner.workspace) into a clean, known state:
#   1. owner marker .factory/owner (this run owns the workspace; checked by every later stage)
#   2. each repo from <factory>/config/repos.txt cloned or reset to its base branch, cleaned
#      (build output outside the repo and ignored caches survive only via FACTORY_CLEAN_KEEP)
#   3. base SHAs recorded in .factory/base.json
#   4. factory paths git-ignored per repo (.git/info/exclude): .factory/ and anything copied
#      (steps 4-6: lib/install-agent.sh, shared with eval-prepare.sh)
#   5. agent configs + instructions installed into .factory/agent/ (not into the product repos)
#   6. .factory/agent.env with AGENT_PATH = <factory>/bin:$PATH (factory-check for the agent)
#   7. run mode .factory/mode: real | dry-run | eval | rework, from FACTORY_MODE if set, else
#      FACTORY_DRY_RUN=1 -> dry-run, MODE=rework -> rework, else real (eval-prepare writes eval).
#      deliver and report read it.
# Rework: the base is the default branch here; rework-collect.sh then moves to the PR/MR heads.
#
# config/repos.txt, one repo per line, `#` comments:   <name>|<clone-url or ->|<branch>
#   name    directory relative to the workspace root ("." = the workspace itself is the repo)
#   url     https clone URL without credentials; "-" = already checked out (hosted CI checkout)
#   branch  base branch, e.g. main
# Clones authenticate with GIT_READ_TOKEN through GIT_ASKPASS: the token never lands in a URL
# or .git/config. FACTORY_GIT_USER: x-access-token (GitHub, default) or oauth2 (GitLab).
# Owner of this script: factory-runner.
set -euo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
FACTORY_DIR="${FACTORY_DIR:-$(cd "$R/.." && pwd)}"
export FACTORY_WS="${FACTORY_WS:-$PWD}"
: "${FACTORY_RUN_ID:=manual-$(date +%Y%m%d-%H%M%S)}"
export FACTORY_RUN_ID
REPOS_FILE="${FACTORY_REPOS_FILE:-$FACTORY_DIR/config/repos.txt}"
cd "$FACTORY_WS"
mkdir -p .factory/logs
# shellcheck source=lib/record.sh
. "$R/lib/record.sh"
# shellcheck source=lib/redact.sh
. "$R/lib/redact.sh"
# shellcheck source=lib/install-agent.sh
. "$R/lib/install-agent.sh"
record_trap prepare

# 1. Owner marker. The pipeline lock serialises runs; this is the second guard.
if [ -f .factory/owner ] && ! grep -q "^run_id=$FACTORY_RUN_ID\$" .factory/owner; then
  echo "workspace owned by another run: $(tr '\n' ' ' <.factory/owner)" >&2; exit 75
fi
printf 'run_id=%s\nhost=%s\npid=%s\nstarted=%s\n' "$FACTORY_RUN_ID" "$(hostname)" "$$" \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >.factory/owner

# Credentials for git over https without writing them anywhere.
askpass="$FACTORY_WS/.factory/askpass.sh"
cat >"$askpass" <<'EOF'
#!/bin/sh
case "$1" in Username*) echo "${FACTORY_GIT_USER:-x-access-token}" ;; *) echo "${GIT_READ_TOKEN:-}" ;; esac
EOF
chmod 700 "$askpass"
git_r() { GIT_ASKPASS="$askpass" GIT_TERMINAL_PROMPT=0 git "$@" 2> >(redact >&2); }

[ -f "$REPOS_FILE" ] || { echo "missing $REPOS_FILE" >&2; exit 1; }
base_json="{"; count=0
while IFS='|' read -r name url branch; do
  case "$name" in ''|\#*) continue ;; esac
  branch="${branch:-main}"
  if [ "$name" = "." ] && [ "$url" != "-" ]; then echo "name . needs url -" >&2; exit 1; fi
  count=$((count + 1))
  if [ "$url" = "-" ]; then
    [ -d "$name/.git" ] || [ -f "$name/.git" ] || { echo "$name: expected an existing checkout" >&2; exit 1; }
    echo "$name: using existing checkout"
  elif [ -d "$name/.git" ]; then
    echo "$name: fetch + reset to origin/$branch"
    git_r -C "$name" fetch -q origin "$branch"
    git -C "$name" checkout -q -B "$branch" "origin/$branch"
    git -C "$name" reset -q --hard "origin/$branch"
  else
    echo "$name: clone $branch"
    git_r clone -q --branch "$branch" "$url" "$name"
  fi
  # 4. ignore factory paths in this repo (idempotent; info/exclude is never committed)
  # shellcheck disable=SC2086  # FACTORY_EXCLUDES is a space-separated list
  exclude_factory_paths "$name" ${FACTORY_EXCLUDES:-}
  # clean untracked files but keep ignored build output/caches (incremental builds); -e keeps .factory
  if [ "$url" != "-" ]; then git -C "$name" clean -qfd -e .factory/; fi
  sha="$(git -C "$name" rev-parse HEAD)"
  echo "$name: base $sha"
  [ "$base_json" = "{" ] || base_json="$base_json, "
  base_json="$base_json\"$name\": {\"branch\": \"$branch\", \"sha\": \"$sha\"}"
done <"$REPOS_FILE"
# 3. base SHAs (factory-gates adds .factory/base-check.json; delivery diffs against these)
echo "$base_json}" >.factory/base.json

# 5. agent configs and instructions: a snapshot under .factory/agent/, loaded by lib/agent.sh
#    (OpenCode: OPENCODE_CONFIG_DIR). Nothing is copied into the product repos. If your runtime
#    can only read rules from the repo (AGENTS.md / CLAUDE.md), copy them and add the paths to
#    FACTORY_EXCLUDES so they are ignored here and skipped by deliver.
# 6. PATH for the agent: factory-check (from factory-gates) in <factory>/bin (.factory/agent.env)
install_agent "$FACTORY_DIR" "$FACTORY_WS"
# 7. run mode
mode="${FACTORY_MODE:-}"
if [ -z "$mode" ]; then
  if [ "${FACTORY_DRY_RUN:-0}" = 1 ]; then mode=dry-run
  elif [ "${MODE:-new}" = rework ]; then mode=rework
  else mode=real; fi
fi
case "$mode" in real|dry-run|eval|rework) ;; *) echo "invalid FACTORY_MODE $mode" >&2; exit 2 ;; esac
echo "$mode" >.factory/mode
echo "prepared $count repo(s) in $FACTORY_WS, mode $mode"
