#!/usr/bin/env bash
# Stage records for the run record (docs/10-observability.md).
#   record_start <stage>                      start the clock; checks the workspace owner marker
#   record_end <stage> <status> [reason]      status: passed | failed | blocked | skipped
#   record_trap <stage>                       record_start + EXIT trap writing passed/failed
# Writes $FACTORY_WS/.factory/stages/<stage>.json; report.sh merges these into run.json.
# Optional env: FACTORY_ATTEMPTS, FACTORY_FIX_ROUNDS (set by the build/verify/review loops).
# Plain bash + date, no jq; bash 3.2-safe.
FACTORY_WS="${FACTORY_WS:-$PWD}"

_rec_dir() { printf '%s/.factory/stages' "$FACTORY_WS"; }
_json_str() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\n\t' '  '; }

# Owner marker (docs/03-runners.md "Shared expensive resources"): prepare writes .factory/owner
# with FACTORY_RUN_ID; every later stage refuses to run in a workspace owned by another run.
check_owner() {
  local f="$FACTORY_WS/.factory/owner" owner
  [ -f "$f" ] && [ -n "${FACTORY_RUN_ID:-}" ] || return 0
  owner=$(sed -n 's/^run_id=//p' "$f")
  if [ -n "$owner" ] && [ "$owner" != "$FACTORY_RUN_ID" ]; then
    echo "workspace $FACTORY_WS is owned by run $owner, not $FACTORY_RUN_ID" >&2
    return 1
  fi
}

record_start() {
  mkdir -p "$(_rec_dir)"
  _REC_START_EPOCH=$(date +%s)
  _REC_START_ISO=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  check_owner
}

record_end() {
  local stage="$1" status="$2" reason="${3:-}" now
  now=$(date +%s)
  mkdir -p "$(_rec_dir)"
  printf '{"stage": "%s", "status": "%s", "started_at": "%s", "ended_at": "%s", "duration_s": %s, "attempts": %s, "fix_rounds": %s, "reason": "%s"}\n' \
    "$stage" "$status" "${_REC_START_ISO:-}" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    "$((now - ${_REC_START_EPOCH:-$now}))" "${FACTORY_ATTEMPTS:-1}" "${FACTORY_FIX_ROUNDS:-0}" \
    "$(_json_str "$reason")" >"$(_rec_dir)/$stage.json"
}

# Usage at the top of a stage script, after `cd "$FACTORY_WS"`:  record_trap <stage>
# A stage may set REC_STATUS (e.g. blocked, skipped) and REC_REASON before exiting.
record_trap() {
  _REC_STAGE="$1"
  trap '_rc=$?; if [ -z "${REC_STATUS:-}" ]; then if [ $_rc -eq 0 ]; then REC_STATUS=passed; else REC_STATUS=failed; fi; fi; record_end "$_REC_STAGE" "$REC_STATUS" "${REC_REASON:-}"; exit $_rc' EXIT
  record_start "$1"
}
