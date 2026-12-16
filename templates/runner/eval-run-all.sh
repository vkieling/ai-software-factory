#!/usr/bin/env bash
# eval-run-all.sh — run the eval set one task at a time, yielding to real runs.
# Owner: factory-evals (docs/11-evals.md, docs/12-operations.md "Job contract").
#
#   eval-run-all.sh [task-id ...]      default: every evals/tasks/*/ in name order
#   eval-run-all.sh --self-test
#
# Before each task: stop (exit 0, "yielded") when a real run waits or the build slot is busy:
#   - FACTORY_QUEUE file is non-empty (tickets waiting), or EVAL_YIELD_CMD exits 0
#   - the build-slot lock loop.sh uses (FACTORY_LOCK, flock or "<lock>.d" mkdir lock) is held
# Otherwise take the slot for this one task: eval-prepare.sh into EVAL_WS (a separate clone,
# never the real workspace), the agent stages (EVAL_STAGES) with FACTORY_MODE=eval, then
# eval-score.sh and report.sh (outcome "eval", never counted as a real run). Release the slot.
# Summary: <factory>/evals/reports/<date>.json with one status per task, and pass rate.
# Hosted CI: the schedule's concurrency group plays the lock's role; set EVAL_YIELD_CMD to an
# API check for queued ticket pipelines if you have one.
set -uo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
FACTORY_HOME="${FACTORY_HOME:-$(cd "$R/.." && pwd)}"
LOCK="${FACTORY_LOCK:-${TMPDIR:-/tmp}/factory-build-slot.lock}"
EVAL_WS="${EVAL_WS:-${TMPDIR:-/tmp}/factory-eval-ws}"
EVAL_STAGES="${EVAL_STAGES:-implement build verify review}"

should_yield() {
  [ -n "${FACTORY_QUEUE:-}" ] && [ -s "$FACTORY_QUEUE" ] && { echo "real run queued ($FACTORY_QUEUE)"; return 0; }
  [ -n "${EVAL_YIELD_CMD:-}" ] && sh -c "$EVAL_YIELD_CMD" >/dev/null 2>&1 && { echo "EVAL_YIELD_CMD: real run waiting"; return 0; }
  return 1
}

take_slot() {  # non-blocking; same lock as loop.sh
  if command -v flock >/dev/null 2>&1; then
    exec 9>"$LOCK"; flock -n 9 && return 0
  else
    local pid
    pid=$(cat "$LOCK.d/pid" 2>/dev/null || true)
    if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then rm -rf "$LOCK.d"; fi   # stale
    if mkdir "$LOCK.d" 2>/dev/null; then echo $$ >"$LOCK.d/pid"; return 0; fi
  fi
  return 1
}
release_slot() {
  if command -v flock >/dev/null 2>&1; then flock -u 9 2>/dev/null; exec 9>&-; else rm -rf "$LOCK.d"; fi
}

run_task() {  # run_task <id>: prints the task status
  local id="$1" s rc=0
  export FACTORY_WS="$EVAL_WS" FACTORY_MODE=eval FACTORY_RUN_ID="eval-$id-$(date +%Y%m%d-%H%M%S)" TICKET="$id"
  "$R/eval-prepare.sh" "$id" "$EVAL_WS" >"${TMPDIR:-/tmp}/eval-$id.log" 2>&1 || rc=$?
  if [ "$rc" -ne 0 ]; then
    mkdir -p "$EVAL_WS/.factory"
    printf '{"task": "%s", "status": "infra-failed", "reason": "eval-prepare exit %s"}\n' "$id" "$rc" >"$EVAL_WS/.factory/eval-score.json"
  else
    mkdir -p "$EVAL_WS/.factory/logs"
    for s in $EVAL_STAGES; do
      case "$s" in
        review) "$R/review.sh" --max-fix-rounds "${REVIEW_MAX_FIX_ROUNDS:-2}" ;;
        build|verify) "$R/$s.sh" --max-fix-rounds "${MAX_FIX_ROUNDS:-2}" ;;
        *) "$R/$s.sh" ;;
      esac >>"$EVAL_WS/.factory/logs/eval-stages.log" 2>&1 || break     # score whatever exists
    done
    "$R/eval-score.sh" "$id" "$EVAL_WS" >/dev/null 2>&1
  fi
  "$R/report.sh" >/dev/null 2>&1 || true
  python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("status", "infra-failed"))' "$EVAL_WS/.factory/eval-score.json" 2>/dev/null || echo infra-failed
}

main() {
  local ids="$*" id st out results="" yielded=""
  [ -n "$ids" ] || ids=$(for d in "$FACTORY_HOME"/evals/tasks/*/; do [ -f "$d/task.yaml" ] && basename "$d"; done)
  for id in $ids; do
    if why=$(should_yield); then yielded="$why"; break; fi
    if ! take_slot; then yielded="build slot busy ($LOCK)"; break; fi
    mkdir -p "$EVAL_WS"
    st=$(run_task "$id"); release_slot
    echo "eval $id: $st"; results="$results $id=$st"
  done
  [ -n "$yielded" ] && echo "eval-run-all: yielded before the next task: $yielded"
  mkdir -p "$FACTORY_HOME/evals/reports"
  out="$FACTORY_HOME/evals/reports/$(date -u +%Y-%m-%dT%H%M%SZ).json"
  python3 - "$out" "$yielded" $results <<'PY'
import json, sys
out, yielded, res = sys.argv[1], sys.argv[2], dict(a.split("=", 1) for a in sys.argv[3:])
scored = [s for s in res.values() if s in ("passed", "failed")]
r = {"tasks": res, "passed": sum(s == "passed" for s in scored), "scored": len(scored),
     "pass_rate": round(sum(s == "passed" for s in scored) / len(scored), 2) if scored else None,
     "yielded": yielded or None}
json.dump(r, open(out, "w"), indent=2)
print(f"eval-run-all: {r['passed']}/{r['scored']} passed -> {out}")
PY
}

self_test() {
  local t rc=0
  t=$(mktemp -d); mkdir -p "$t/f/runner" "$t/f/evals/tasks/a" "$t/f/evals/tasks/b"
  touch "$t/f/evals/tasks/a/task.yaml" "$t/f/evals/tasks/b/task.yaml"
  cp "$0" "$t/f/runner/"
  printf '#!/bin/sh\nmkdir -p "$2/.factory/logs"\n' >"$t/f/runner/eval-prepare.sh"
  printf '#!/bin/sh\necho "$FACTORY_MODE" >"$2/.factory/seen-mode"\nprintf "{\\"status\\": \\"%%s\\"}" "$([ "$1" = a ] && echo passed || echo failed)" >"$2/.factory/eval-score.json"\n' >"$t/f/runner/eval-score.sh"
  for s in implement build verify review report; do printf '#!/bin/sh\nexit 0\n' >"$t/f/runner/$s.sh"; done
  chmod +x "$t/f/runner/"*.sh
  export FACTORY_LOCK="$t/lock" EVAL_WS="$t/ws"
  out=$(FACTORY_HOME="$t/f" bash "$t/f/runner/eval-run-all.sh")
  printf '%s\n' "$out" | grep -q '1/2 passed' && echo "ok   two tasks run one by one, pass rate 1/2" || { echo "FAIL run: $out"; rc=1; }
  [ "$(cat "$t/ws/.factory/seen-mode")" = eval ] && echo "ok   stages run with FACTORY_MODE=eval" || { echo "FAIL mode"; rc=1; }
  echo "ORD-1" >"$t/queue"
  out=$(FACTORY_HOME="$t/f" FACTORY_QUEUE="$t/queue" bash "$t/f/runner/eval-run-all.sh")
  printf '%s\n' "$out" | grep -q 'yielded.*queued' && ! printf '%s\n' "$out" | grep -q '^eval a' \
    && echo "ok   queued real run: yields before the first task" || { echo "FAIL queue: $out"; rc=1; }
  if ! command -v flock >/dev/null 2>&1; then
    mkdir "$t/lock.d"; echo $$ >"$t/lock.d/pid"           # a live run holds the slot
    out=$(FACTORY_HOME="$t/f" bash "$t/f/runner/eval-run-all.sh")
    printf '%s\n' "$out" | grep -q 'slot busy' && echo "ok   busy slot: yields" || { echo "FAIL busy: $out"; rc=1; }
  else
    ( exec 8>"$t/lock"; flock 8; sleep 3 ) & sleep 1
    out=$(FACTORY_HOME="$t/f" bash "$t/f/runner/eval-run-all.sh")
    printf '%s\n' "$out" | grep -q 'slot busy' && echo "ok   busy slot: yields" || { echo "FAIL busy: $out"; rc=1; }
    wait
  fi
  rm -rf "$t"; return $rc
}

case "${1:-}" in
  --self-test) self_test; exit $? ;;
  *) main "$@" ;;
esac
