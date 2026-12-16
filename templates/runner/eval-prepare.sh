#!/usr/bin/env bash
# eval-prepare.sh <task-id> <workspace>: build a fresh eval workspace for one task.
# Owner: factory-evals (docs/11-evals.md).
#
# For each repo in evals/tasks/<id>/task.yaml:
#   base: <sha>             clone at the parent of the human commit, no later history
#   revert: <sha>, main_at  clone main_at and revert the human commit (old bases that no longer build)
# Later history is removed (no remotes, no other refs, reflog expired, gc) so `git log` cannot
# show the human change. The workspace is a separate clone: hidden tests (EVAL_HIDDEN_DIR,
# default <factory>/evals/hidden) are never copied here; eval-score.sh applies them after the agent.
# Base-check cache evals/base-cache/<repo>@<sha>.json with {"ok": false} -> exit 75 (infra-failed).
# Writes .factory/spec.yaml (from task.yaml spec; missing kind filled from FACTORY_DEFAULT_KIND in
# config/factory.env, as intake does) and .factory/mode (eval: delivery is skipped), and installs
# the agent like prepare (lib/install-agent.sh): .factory/agent/ snapshot, .factory/agent.env,
# .factory/ in each repo's .git/info/exclude.
#
# Env: EVAL_SOURCE_DIR   dir with a full clone of every repo by name (default: the factory's
#                        parent dir: runner.workspace for a separate factory repo). In-repo
#                        factory (<repo>/factory/): the parent IS the product repo; it is used
#                        directly when <dir>/<repo> is not a clone. Clones are local, no network.
# Self-test: eval-prepare.sh --self-test (also exercises eval-score.sh)
set -euo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
FACTORY_HOME="${FACTORY_HOME:-$(cd "$R/.." && pwd)}"
# shellcheck source=lib/install-agent.sh
. "$R/lib/install-agent.sh"

prepare() {
  local id="$1" ws="$2" task src repo base revert main_at cache
  task="$FACTORY_HOME/evals/tasks/$id/task.yaml"
  [ -f "$task" ] || { echo "no task $task" >&2; return 2; }
  src="${EVAL_SOURCE_DIR:-$(cd "$FACTORY_HOME/.." && pwd)}"
  rm -rf "$ws"; mkdir -p "$ws/.factory"
  python3 - "$task" <<'PY' >"$ws/.factory/repos.tsv"
import sys, yaml
t = yaml.safe_load(open(sys.argv[1]))
for name, r in (t.get("repos") or {}).items():
    print("\t".join([name, str(r.get("base", "")), str(r.get("revert", "")), str(r.get("main_at", ""))]))
PY
  while IFS="$(printf '\t')" read -r repo base revert main_at <&3; do
    cache="$FACTORY_HOME/evals/base-cache/$repo@${base:-$main_at}.json"
    if [ -f "$cache" ] && grep -q '"ok": *false' "$cache"; then echo "$repo base broken (cached)" >&2; return 75; fi
    from="$src/$repo"
    [ -e "$from/.git" ] || [ ! -e "$src/.git" ] || from="$src"      # in-repo factory: parent is the repo
    git clone -q --no-tags --no-checkout "$from" "$ws/$repo"
    if [ -n "$base" ]; then
      git -C "$ws/$repo" checkout -q --detach "$base"
    else
      git -C "$ws/$repo" checkout -q --detach "$main_at"
      git -C "$ws/$repo" -c user.name=eval -c user.email=eval@localhost revert --no-edit "$revert" >/dev/null
    fi
    git -C "$ws/$repo" remote remove origin
    git -C "$ws/$repo" for-each-ref --format='%(refname)' | while read -r ref; do git -C "$ws/$repo" update-ref -d "$ref"; done
    git -C "$ws/$repo" checkout -q -B main                  # a normal branch at the base
    git -C "$ws/$repo" reflog expire --expire=now --all
    git -C "$ws/$repo" gc -q --prune=now
    # shellcheck disable=SC2086  # FACTORY_EXCLUDES is a space-separated list
    exclude_factory_paths "$ws/$repo" ${FACTORY_EXCLUDES:-}
  done 3<"$ws/.factory/repos.tsv"
  python3 -c 'import sys,yaml; print(yaml.safe_dump(yaml.safe_load(open(sys.argv[1]))["spec"], sort_keys=False), end="")' "$task" >"$ws/.factory/spec.yaml"
  # shellcheck disable=SC1091
  [ -f "$FACTORY_HOME/config/factory.env" ] && . "$FACTORY_HOME/config/factory.env"
  fill_default_kind "$ws/.factory/spec.yaml" || { echo "task $id: spec lacks kind: and FACTORY_DEFAULT_KIND is unset" >&2; return 2; }
  install_agent "$FACTORY_HOME" "$ws"
  echo eval >"$ws/.factory/mode"
  echo "eval-prepare: $id ready in $ws"
}

self_test() {
  local t rc=0 h
  t=$(mktemp -d)
  mkdir -p "$t/src/app" "$t/factory"; cp -R "$R" "$t/factory/runner"
  ( cd "$t/src/app" && git init -q -b main && git config user.email h@h && git config user.name h
    printf 'echo 1\n' >count.sh && git add . && git commit -qm "initial"
    printf 'echo 2\n' >count.sh && mkdir tests && printf '[ "$(sh count.sh)" = 2 ]\n' >tests/check.sh
    git add . && git commit -qm "fix: count returns two" ) || return 1
  h=$(git -C "$t/src/app" rev-parse HEAD)
  mkdir -p "$t/factory/evals/tasks/e1" "$t/factory/evals/hidden/e1/app/tests" "$t/factory/config" \
    "$t/factory/instructions/workflows" "$t/factory/instructions/opencode/agents"
  echo 'FACTORY_DEFAULT_KIND=bugfix' >"$t/factory/config/factory.env"
  echo "# rules" >"$t/factory/instructions/AGENTS.md"
  echo "# common" >"$t/factory/instructions/workflows/common.md"
  echo "# bugfix" >"$t/factory/instructions/workflows/bugfix.md"
  echo "# factory agent" >"$t/factory/instructions/opencode/agents/factory.md"
  cp "$t/src/app/tests/check.sh" "$t/factory/evals/hidden/e1/app/tests/"
  cat >"$t/factory/evals/tasks/e1/task.yaml" <<YAML
id: e1
revision: 1
kind: bugfix
repos: {app: {base: $(git -C "$t/src/app" rev-parse HEAD~1)}}
human: {app: $h}
spec: {factory: v1, goal: count.sh prints 2}
hidden_tests: {paths: [app/tests/check.sh], command: "cd app && sh tests/check.sh"}
artifact_checks: {required_files: [app/count.sh], must_match: [], must_not_match: []}
scored: true
YAML
  export EVAL_SOURCE_DIR="$t/src" FACTORY_HOME="$t/factory"
  bash "$t/factory/runner/eval-prepare.sh" e1 "$t/ws" >/dev/null || { echo "FAIL prepare"; rm -rf "$t"; return 1; }
  git -C "$t/ws/app" log --all --format=%s | grep -q 'count returns two' && { echo "FAIL human commit visible"; rc=1; } || echo "ok   human commit not in workspace history"
  git -C "$t/ws/app" cat-file -e "$h" 2>/dev/null && { echo "FAIL human object reachable"; rc=1; } || echo "ok   human commit object pruned"
  [ -e "$t/ws/app/tests/check.sh" ] && { echo "FAIL hidden test present"; rc=1; } || echo "ok   hidden tests absent from workspace"
  [ -f "$t/ws/.factory/agent/opencode/agents/factory.md" ] && echo "ok   agent config installed" || { echo "FAIL agent config missing"; rc=1; }
  grep -q "^AGENT_PATH=.*$t/factory/bin" "$t/ws/.factory/agent.env" 2>/dev/null && echo "ok   agent.env written" || { echo "FAIL agent.env"; rc=1; }
  grep -qxF .factory/ "$t/ws/app/.git/info/exclude" && echo "ok   .factory git-ignored" || { echo "FAIL exclude"; rc=1; }
  grep -qx 'kind_source: default' "$t/ws/.factory/spec.yaml" && grep -qx 'kind: bugfix' "$t/ws/.factory/spec.yaml" && echo "ok   default kind filled" || { echo "FAIL default kind"; rc=1; }
  ( cd "$t/ws" && FACTORY_WS="$t/ws" FACTORY_DRY_RUN=1 FACTORY_MODE=eval bash "$t/factory/runner/implement.sh" >/dev/null 2>&1 ) || { echo "FAIL implement dry run"; rc=1; }
  if grep -q '# bugfix' "$t/ws/.factory/prompt.md" 2>/dev/null && ! grep -q 'missing' "$t/ws/.factory/prompt.md"; then echo "ok   prompt complete (no missing markers)"; else echo "FAIL prompt"; rc=1; fi
  ( cd "$t/ws" && bash "$t/factory/runner/eval-score.sh" e1 "$t/ws" >/dev/null )
  grep -q '"status": "failed"' "$t/ws/.factory/eval-score.json" && echo "ok   base fails hidden tests (task is meaningful)" || { echo "FAIL base score"; cat "$t/ws/.factory/eval-score.json"; rc=1; }
  bash "$t/factory/runner/eval-prepare.sh" e1 "$t/ws" >/dev/null
  mkdir -p "$t/ws/app/tests" && echo 'exit 0' >"$t/ws/app/tests/check.sh"   # agent file at a hidden path
  ( cd "$t/ws" && bash "$t/factory/runner/eval-score.sh" e1 "$t/ws" >/dev/null )
  grep -q 'exit 0' "$t/ws/app/tests/check.sh" && grep -q '"status": "infra-failed"' "$t/ws/.factory/eval-score.json" \
    && echo "ok   hidden tests never overwrite agent files" || { echo "FAIL hidden overwrite"; rc=1; }
  bash "$t/factory/runner/eval-prepare.sh" e1 "$t/ws" >/dev/null
  printf 'echo 2\n' >"$t/ws/app/count.sh"                      # "agent" applies the human fix
  ( cd "$t/ws" && bash "$t/factory/runner/eval-score.sh" e1 "$t/ws" >/dev/null )
  grep -q '"status": "passed"' "$t/ws/.factory/eval-score.json" && echo "ok   human change passes hidden tests" || { echo "FAIL human score"; cat "$t/ws/.factory/eval-score.json"; rc=1; }
  rm -rf "$t"; return $rc
}

case "${1:-}" in
  --self-test) self_test; exit $? ;;
  ""|-h|--help) sed -n '2,20p' "$0"; exit 2 ;;
  *) prepare "$1" "${2:?workspace dir}" ;;
esac
