#!/usr/bin/env bash
# Factory run: local machine or VM loop. Install as <factory>/runner/loop.sh.
# Same file as templates/runner/loop.sh (kept identical; templates/runner/test.sh checks it).
# Usage: TICKET=<key> [MODE=new|rework] [FACTORY_DRY_RUN=1] [FACTORY_WS=<dir>] <factory>/runner/loop.sh
#
# - One run per call; one run at a time per machine (build-slot lock: flock, or a mkdir lock
#   where flock is missing, e.g. macOS). Never merges.
# - Workspace FACTORY_WS (answers runner.workspace, default ~/factory-ws): repos side by side +
#   .factory/ (this run's artifacts; stage logs in .factory/logs/<stage>.log, redacted).
# - Secrets come from the environment (e.g. an env file readable only by the factory user,
#   loaded before calling this script), never from files in a repo. They are required only for
#   real runs; FACTORY_DRY_RUN=1 needs none and makes no model calls, pushes or PR/MRs.
# - Each stage gets only the secrets it needs (docs/13-security.md).
# - report.sh always runs (trap on EXIT) once the lock is held; the owner marker is removed after it.
# Start it under the runner service or a systemd unit with limits, not an interactive SSH shell
# (docs/03-runners.md "Resource limits"). Bash 3.2-safe.
# Prerequisites: git, curl, python3 with PyYAML (`python3 -c 'import yaml'`; checked below).
set -euo pipefail

: "${TICKET:?set TICKET}"
MODE="${MODE:-new}"
FACTORY_DRY_RUN="${FACTORY_DRY_RUN:-0}"
python3 -c 'import yaml' 2>/dev/null || { echo "python3 with PyYAML required (pip install pyyaml)" >&2; exit 75; }
if [ "$FACTORY_DRY_RUN" != 1 ]; then
  : "${TRACKER_TOKEN:?missing (or set FACTORY_DRY_RUN=1)}" "${GIT_READ_TOKEN:?missing}" \
    "${GIT_BOT_TOKEN:?missing}" "${MODEL_API_KEY:?missing}"
fi
FACTORY_DIR="${FACTORY_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"   # loop.sh lives in <factory>/runner/
R="$FACTORY_DIR/runner"
FACTORY_WS="${FACTORY_WS:-$HOME/factory-ws}"
case "$FACTORY_WS" in /*) ;; *) FACTORY_WS="$PWD/$FACTORY_WS" ;; esac   # stages cd elsewhere
FACTORY_RUN_ID="${FACTORY_RUN_ID:-$(date +%Y%m%d-%H%M%S)-$TICKET}"
LOCK="${FACTORY_LOCK:-${TMPDIR:-/tmp}/factory-build-slot.lock}"
LOCK_WAIT="${FACTORY_LOCK_WAIT:-3600}"
# Run mode (.factory/mode, written by prepare; read by deliver and report): real | dry-run | rework.
if [ -z "${FACTORY_MODE:-}" ]; then
  if [ "$FACTORY_DRY_RUN" = 1 ]; then FACTORY_MODE=dry-run
  elif [ "$MODE" = rework ]; then FACTORY_MODE=rework
  else FACTORY_MODE=real; fi
fi
export TICKET MODE FACTORY_DRY_RUN FACTORY_MODE FACTORY_DIR FACTORY_WS FACTORY_RUN_ID
export REVIEW_MAX_FIX_ROUNDS="${REVIEW_MAX_FIX_ROUNDS:-2}"

# --- build slot: wait up to LOCK_WAIT seconds, then give up (failure category: infra) ---
LOCK_DIR=""
busy() { echo "build slot busy: $1 still held after ${LOCK_WAIT}s; run not started" >&2; exit 75; }
if command -v flock >/dev/null 2>&1; then
  exec 9>"$LOCK"
  flock -w "$LOCK_WAIT" 9 || busy "$LOCK"
else
  waited=0
  until mkdir "$LOCK.d" 2>/dev/null; do
    # stale lock from a crashed run: owner pid gone
    pid=$(cat "$LOCK.d/pid" 2>/dev/null || true)
    if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then rm -rf "$LOCK.d"; continue; fi
    [ "$waited" -ge "$LOCK_WAIT" ] && busy "$LOCK.d"
    sleep 5; waited=$((waited + 5))
  done
  LOCK_DIR="$LOCK.d"; echo $$ >"$LOCK_DIR/pid"
fi

mkdir -p "$FACTORY_WS"
cd "$FACTORY_WS"
rm -rf .factory
mkdir -p .factory/logs .factory/stages
# shellcheck source=lib/redact.sh
. "$R/lib/redact.sh"

finish() {
  rc=$?
  echo "== report"
  "$R/report.sh" >.factory/logs/report.log 2>&1 || echo "report failed (log: .factory/logs/report.log)" >&2
  rm -f .factory/owner     # report frees the workspace; repeated here so a broken report can't wedge it
  if [ -n "$LOCK_DIR" ]; then rm -rf "$LOCK_DIR"; fi
  echo "run $FACTORY_RUN_ID finished with exit $rc; artifacts in $FACTORY_WS/.factory"
  exit "$rc"
}
trap finish EXIT

stage() {  # stage <name> <command...>: redacted log in .factory/logs/<name>.log; stop on failure
  local name="$1" rc=0
  shift
  echo "== $name"
  "$@" 2>&1 | redact >".factory/logs/$name.log" || rc=$?
  if [ "$rc" -eq 0 ]; then
    echo "$name passed"
  else
    echo "$name failed (exit $rc, log: $FACTORY_WS/.factory/logs/$name.log)" >&2
    exit "$rc"
  fi
}

NO_GIT="-u GIT_READ_TOKEN -u GIT_BOT_TOKEN -u TRACKER_TOKEN"
# shellcheck disable=SC2086  # $NO_GIT is a list of env options
{
stage intake    env -u GIT_READ_TOKEN -u GIT_BOT_TOKEN -u MODEL_API_KEY "$R/intake.sh" "$TICKET" "$MODE"
stage prepare   env -u TRACKER_TOKEN -u GIT_BOT_TOKEN -u MODEL_API_KEY "$R/prepare.sh"
if [ "$MODE" = rework ]; then
  stage rework-collect env -u TRACKER_TOKEN -u GIT_BOT_TOKEN -u MODEL_API_KEY "$R/rework-collect.sh"
fi
stage implement env $NO_GIT "$R/implement.sh"
stage build     env $NO_GIT "$R/build.sh" --max-fix-rounds 2
stage verify    env $NO_GIT "$R/verify.sh" --max-fix-rounds 2
stage review    env $NO_GIT "$R/review.sh" --max-fix-rounds "$REVIEW_MAX_FIX_ROUNDS"
stage deliver   env -u TRACKER_TOKEN -u GIT_READ_TOKEN -u MODEL_API_KEY "$R/deliver.sh"
}
