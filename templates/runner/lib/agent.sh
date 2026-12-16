#!/usr/bin/env bash
# run_agent <agent-name> <prompt-file> [--session <id>]
# One headless agent session in the workspace with a cleaned environment. Used by implement.sh,
# the fix rounds (factory-gates) and the review stage (factory-review).
# - Transcript (redacted) goes to .factory/logs/agent-<agent-name>-<n>.log.
# - Session record .factory/sessions/<agent-name>-<n>.json, read by report.sh:
#     {"agent", "model", "started", "ended",
#      "tokens": {"input", "output", "cache_read"}, "cost_usd": number|null}
#   parsed from the runtime's JSON output when available (OpenCode `--format json` events);
#   otherwise tokens and cost are null and report.sh may estimate from config/prices.yaml.
# - Only MODEL_API_KEY reaches the agent: no tracker, git or bot tokens, no CI variables.
#   The runtime config references the key via env; OpenCode V2 opencode.json:
#     "providers": {"<provider-id>": {"settings": {"apiKey": "{env:MODEL_API_KEY}"}}}
#   (https://opencode.ai/docs/providers/, /docs/config/ "Env vars"). Never write it to a file
#   (docs/13-security.md).
# - PATH = <factory>/bin (factory-check) + system PATH, from .factory/agent.env (written by prepare).
# - FACTORY_DRY_RUN=1: no model call; writes a stub transcript and a session record with nulls.
# Runtime from FACTORY_RUNTIME (opencode | claude-code | codex). OpenCode is the reference;
# the other two are sketches: check your runtime's docs for flags, config locations and
# JSON output. FACTORY_AGENT_MODEL (answers runner.agent_model) is recorded as the model when
# the runtime output does not name one. Session parsing needs python3 (no PyYAML).
# shellcheck source=redact.sh
. "$(dirname "${BASH_SOURCE[0]}")/redact.sh"

_agent_session_record() {  # <raw-output> <record> <agent> <started> <ended>
  python3 - "$@" "${FACTORY_AGENT_MODEL:-}" <<'PY' || printf '{"agent": "%s", "model": null, "started": "%s", "ended": "%s", "tokens": {"input": null, "output": null, "cache_read": null}, "cost_usd": null}\n' "$3" "$4" "$5" >"$2"
import json, sys
raw, out, agent, started, ended, model = sys.argv[1:7]
tok = {"input": None, "output": None, "cache_read": None}; cost = None; seen_model = None
def add(k, v):
    if isinstance(v, (int, float)): tok[k] = (tok[k] or 0) + v
def walk(o):
    global cost, seen_model
    if isinstance(o, dict):
        t = o.get("tokens")
        if isinstance(t, dict):           # OpenCode step/message events: tokens.{input,output,cache.read}
            add("input", t.get("input")); add("output", t.get("output"))
            c = t.get("cache"); add("cache_read", c.get("read") if isinstance(c, dict) else t.get("cache_read"))
        if isinstance(o.get("cost"), (int, float)): cost = (cost or 0) + o["cost"]
        m = o.get("modelID") or o.get("model")
        if isinstance(m, str) and m: seen_model = (o.get("providerID") + "/" + m) if isinstance(o.get("providerID"), str) else m
        for k, v in o.items():
            if k != "tokens": walk(v)
    elif isinstance(o, list):
        for v in o: walk(v)
try:
    for line in open(raw, errors="replace"):
        line = line.strip()
        if line.startswith("{"):
            try: walk(json.loads(line))
            except ValueError: pass
except OSError: pass
json.dump({"agent": agent, "model": seen_model or model or None, "started": started, "ended": ended,
           "tokens": tok, "cost_usd": cost}, open(out, "w"))
PY
}

run_agent() {
  local name="$1" prompt="$2" session="" ws n log rec raw agent_path cfg started
  shift 2
  if [ "${1:-}" = "--session" ]; then session="${2:?--session needs an id}"; fi
  ws="${FACTORY_WS:-$PWD}"
  [ -f "$prompt" ] || { echo "run_agent: prompt file $prompt missing" >&2; return 2; }
  mkdir -p "$ws/.factory/logs" "$ws/.factory/sessions"
  n=1; while [ -e "$ws/.factory/logs/agent-$name-$n.log" ]; do n=$((n + 1)); done
  log="$ws/.factory/logs/agent-$name-$n.log"
  rec="$ws/.factory/sessions/$name-$n.json"
  raw="$ws/.factory/sessions/.$name-$n.raw"
  started=$(date -u +%Y-%m-%dT%H:%M:%SZ)

  if [ "${FACTORY_DRY_RUN:-0}" = 1 ]; then
    echo "[dry-run] agent=$name runtime=${FACTORY_RUNTIME:-opencode} prompt=$prompt session=${session:-new}" >"$log"
    : >"$raw"; _agent_session_record "$raw" "$rec" "$name" "$started" "$started"; rm -f "$raw"
    return 0
  fi

  agent_path="$PATH"
  # shellcheck disable=SC1091
  [ -f "$ws/.factory/agent.env" ] && agent_path=$(. "$ws/.factory/agent.env"; printf '%s' "$AGENT_PATH")
  cfg="$ws/.factory/agent"     # agent configs and instructions installed by prepare

  # Never run a real session without the factory's agent config (permissions, deny-all defaults).
  local cfg_dir
  case "${FACTORY_RUNTIME:-opencode}" in
    opencode) cfg_dir="$cfg/opencode" ;; claude-code) cfg_dir="$cfg/claude" ;; codex) cfg_dir="$cfg/codex" ;; *) cfg_dir="$cfg" ;;
  esac
  if [ ! -d "$cfg_dir" ]; then
    echo "run_agent: agent config $cfg_dir missing (prepare/eval-prepare did not install it); refusing to start (infra)" | tee "$log" >&2
    return 75
  fi

  local -a cmd
  case "${FACTORY_RUNTIME:-opencode}" in
    opencode)
      # OPENCODE_CONFIG_DIR: agents/ and opencode.json from the factory snapshot, so nothing is
      # copied into the product repos (read by the CLI; alternatively OPENCODE_CONFIG=<file>).
      cmd=(env OPENCODE_CONFIG_DIR="$cfg/opencode" opencode run --format json --agent "$name")
      [ -n "$session" ] && cmd+=(--session "$session")
      cmd+=("$(cat "$prompt")") ;;
    claude-code)   # check your runtime's docs: settings file, --output-format json, --resume
      cmd=(claude -p --output-format json --settings "$cfg/claude/settings.json")
      [ -n "$session" ] && cmd+=(--resume "$session")
      cmd+=("$(cat "$prompt")") ;;
    codex)         # check your runtime's docs: CODEX_HOME profiles, --json, `codex exec resume`
      cmd=(env CODEX_HOME="$cfg/codex" codex exec --json)
      [ -n "$session" ] && cmd+=(resume "$session")
      cmd+=("$(cat "$prompt")") ;;
    *) echo "run_agent: unknown FACTORY_RUNTIME ${FACTORY_RUNTIME}" >&2; return 2 ;;
  esac

  local rc=0
  ( cd "$ws" && env -i HOME="$HOME" PATH="$agent_path" LANG="${LANG:-C.UTF-8}" TERM=dumb \
      FACTORY_WS="$ws" MODEL_API_KEY="${MODEL_API_KEY:-}" "${cmd[@]}" ) 2>&1 | redact >"$raw" || rc=$?
  cp "$raw" "$log"
  _agent_session_record "$raw" "$rec" "$name" "$started" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  rm -f "$raw"
  return "$rc"
}
