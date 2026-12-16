#!/usr/bin/env bash
# Bounded fix rounds for build.sh and verify.sh (docs/07-quality-gates.md). Owner: factory-gates.
#
#   gate_loop <stage> <max_fix_rounds> <check>...
#
# Runs check_<name> from lib/checks.sh in order (cheap to expensive). On the first failure:
#   1. infra (rc 3: missing tool, network, disk) -> retry that check once, then stop: no fix round
#   2. base check (checks in BASE_CHECKABLE): run the check on the base commit in a throwaway
#      worktree and record it in .factory/base-check.json; fails on base too -> stop (product)
#   3. else render instructions/workflows/fix.md + evidence, run one agent fix session through
#      run_agent (lib/agent.sh), rerun from the first check
# After max rounds: blocked. Checks listed in ADVISORY_CHECKS run but only report.
#
# Returns 0 passed, 2 blocked, 3 infra, 4 product (fails on base). Exports FACTORY_ATTEMPTS and
# FACTORY_FIX_ROUNDS for record_end, and GATE_REASON (one line for the stage record).
# Env: FACTORY_AGENT_SESSION (continue the implement session in fix rounds, if the runtime can),
# FACTORY_BASE_CHECK=on-failure|off (answers: gates.base_check; "prepare" mode is done in prepare.sh).
# Self-test: bash lib/fixloop.sh --self-test

_FL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=checks.sh
. "$_FL_DIR/checks.sh"
# shellcheck source=/dev/null
[ -f "$_FL_DIR/agent.sh" ] && . "$_FL_DIR/agent.sh"
# Instructions come from the snapshot prepare installed (.factory/agent/), like implement.sh;
# the factory's instructions/ only when no snapshot exists (self-tests).
if [ -z "${FIX_TEMPLATE:-}" ]; then
  FIX_TEMPLATE="${FACTORY_WS:-$PWD}/.factory/agent/workflows/fix.md"
  [ -f "$FIX_TEMPLATE" ] || FIX_TEMPLATE="$FACTORY_HOME/instructions/workflows/fix.md"
fi
: "${FACTORY_BASE_CHECK:=on-failure}"

_in_list() { case " $2 " in *" $1 "*) return 0 ;; esac; return 1; }

# base_check <check>: run the check on the base commit of every repo, in throwaway worktrees.
# Updates .factory/base-check.json: {"base": "<sha>", "checks": {"<check>": {"fails_on_base": bool}}}
# "base" is the sha of the first repo (single-repo: the repo). Returns 0 if it fails on base.
base_check() {
  local check="$1" tmp r sha first="" rc=0
  tmp=$(mktemp -d)
  for r in $(factory_repos); do
    sha=$(git -C "$FACTORY_WS/$r" rev-parse "$FACTORY_BASE_REF")
    [ -z "$first" ] && first="$sha"
    mkdir -p "$(dirname "$tmp/ws/$r")"
    git -C "$FACTORY_WS/$r" worktree add -q --detach "$tmp/ws/$r" "$sha" >/dev/null 2>&1 || { rm -rf "$tmp"; return 2; }
  done
  ( FACTORY_WS="$tmp/ws"; EVID="$tmp/ws/.factory/evidence"; mkdir -p "$EVID"
    "check_$check" >/dev/null ) || rc=$?
  for r in $(factory_repos); do git -C "$FACTORY_WS/$r" worktree remove --force "$tmp/ws/$r" >/dev/null 2>&1 || true; done
  rm -rf "$tmp"
  [ "$rc" -eq 3 ] && return 2                    # infra on base: unknown, record nothing
  python3 - "$FACTORY_WS/.factory/base-check.json" "$first" "$check" "$rc" <<'PY'
import json, os, sys
p, base, check, rc = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
d = json.load(open(p)) if os.path.exists(p) else {}
if d.get("base") != base:
    d = {"base": base, "checks": {}}
d.setdefault("checks", {})[check] = {"fails_on_base": rc != 0}
json.dump(d, open(p, "w"), indent=2)
PY
  [ "$rc" -ne 0 ]
}

_fix_prompt() {  # _fix_prompt <stage> <check> <round> <max> <out>
  local log="$EVID/$2.log"
  {
    cat "$FIX_TEMPLATE"
    printf '\nStage: %s · check: %s · attempt %s of %s\n\n<failure-evidence>\n' "$1" "$2" "$3" "$4"
    failing_tests "$EVID"/*.xml | head -20 | sed 's/^/failing test: /'
    grep -vE '^[[:space:]]*$' "$log" | grep -iE -m 20 'error|fail|assert|expected|^[^:]+:[0-9]+:' | redact
    echo "..."
    grep -vE '^[[:space:]]*$' "$log" | tail -20 | redact
    printf '</failure-evidence>\nFull log: .factory/evidence/%s.log\n' "$2"
  } >"$5"
}

gate_loop() {
  local stage="$1" max="$2" round=0 check failed rc prompt; shift 2
  FACTORY_FIX_ROUNDS=0; FACTORY_ATTEMPTS=0; GATE_REASON=""
  export FACTORY_FIX_ROUNDS FACTORY_ATTEMPTS GATE_REASON
  mkdir -p "$EVID" "$FACTORY_WS/.factory/logs"
  while :; do
    FACTORY_ATTEMPTS=$((FACTORY_ATTEMPTS + 1)); failed=""
    for check in "$@"; do
      rc=0; "check_$check" || rc=$?
      [ "$rc" -eq 3 ] && { echo "$stage: retry $check once (infra)"; rc=0; "check_$check" || rc=$?; }
      if [ "$rc" -ne 0 ] && _in_list "$check" "$ADVISORY_CHECKS"; then
        echo "$stage: $check failed (advisory, not a gate)"; continue
      fi
      [ "$rc" -ne 0 ] && { failed="$check"; break; }
    done
    [ -z "$failed" ] && return 0
    cp "$EVID/$failed.log" "$EVID/$stage-attempt$FACTORY_ATTEMPTS-$failed.log" 2>/dev/null || true
    if [ "$rc" -eq 3 ]; then GATE_REASON="infra: $failed"; return 3; fi
    if [ "$round" -eq 0 ] && [ "$FACTORY_BASE_CHECK" = on-failure ] && _in_list "$failed" "$BASE_CHECKABLE"; then
      if base_check "$failed"; then GATE_REASON="product: $failed fails on base"; return 4; fi
    fi
    if [ "$round" -ge "$max" ]; then GATE_REASON="$failed still failing after $round fix rounds"; return 2; fi
    round=$((round + 1)); FACTORY_FIX_ROUNDS=$round
    prompt="$FACTORY_WS/.factory/fix-$stage-$round.md"
    _fix_prompt "$stage" "$failed" "$round" "$max" "$prompt"
    echo "$stage: fix round $round of $max for $failed"
    if [ -n "${FACTORY_AGENT_SESSION:-}" ]; then
      run_agent factory "$prompt" --session "$FACTORY_AGENT_SESSION" || true
    else
      run_agent factory "$prompt" || true
    fi
  done
}

# ---------------------------------------------------------------- self-test
if [ "${BASH_SOURCE[0]}" = "$0" ] && [ "${1:-}" = --self-test ]; then
  t=$(mktemp -d); rc=0
  ( cd "$t" && git init -q && git config user.email t@t && git config user.name t \
    && echo 1 >v && git add v && git commit -qm i && echo .factory >>.git/info/exclude ) >/dev/null
  export FACTORY_WS="$t" FACTORY_REPOS=. EVID="$t/.factory/evidence" FIX_TEMPLATE=/dev/null
  BASE_CHECKABLE="val"; ADVISORY_CHECKS="adv"
  _val() { [ "$(cat "$FACTORY_WS/v")" = 1 ]; }; check_val() { _check val _val; }
  _adv() { return 1; }; check_adv() { _check adv _adv; }
  run_agent() { echo 1 >"$FACTORY_WS/v"; }                 # fake agent: fixes the file
  echo 2 >"$t/v"
  gate_loop build 2 adv val >/dev/null; r=$?
  [ $r -eq 0 ] && [ "$FACTORY_FIX_ROUNDS" = 1 ] && echo "ok   fixed in 1 round, advisory ignored" || { echo "FAIL fix round r=$r"; rc=1; }
  grep -q '"fails_on_base": false' "$t/.factory/base-check.json" && echo "ok   base-check.json written" || { echo "FAIL base-check.json"; rc=1; }
  run_agent() { :; }; echo 2 >"$t/v"
  gate_loop build 2 val >/dev/null; r=$?
  [ $r -eq 2 ] && [ "$FACTORY_FIX_ROUNDS" = 2 ] && echo "ok   blocked after 2 rounds" || { echo "FAIL blocked r=$r"; rc=1; }
  ( cd "$t" && echo 2 >v && git commit -qam base2 )            # now the base itself fails
  gate_loop build 2 val >/dev/null; r=$?
  [ $r -eq 4 ] && grep -q '"fails_on_base": true' "$t/.factory/base-check.json" && echo "ok   fails on base -> product" || { echo "FAIL product r=$r"; rc=1; }
  _miss() { run_cmd . no-such-tool-xyz; }; check_miss() { _check miss _miss; }
  gate_loop build 2 miss >/dev/null; r=$?
  [ $r -eq 3 ] && [ "$FACTORY_FIX_ROUNDS" = 0 ] && echo "ok   missing tool -> infra, no fix round" || { echo "FAIL infra r=$r"; rc=1; }
  rm -rf "$t"; exit $rc
fi
