#!/usr/bin/env bash
# Stage: implement  (docs/06-agent-instructions.md)
# Builds the session prompt .factory/prompt.md from the instruction snapshot installed by prepare
#   .factory/agent/AGENTS.md (workspace rules) + workflows/common.md + workflows/<kind>.md (+ rework.md and threads in rework mode)
#   + the spec snapshot .factory/spec.yaml
# runs one agent session (lib/agent.sh, agent "factory") and checks the result file
# .factory/result.yaml (factory-check result, when factory-gates has installed it).
# The agent gets no git write access and no tokens except MODEL_API_KEY (see lib/agent.sh).
# Env: FACTORY_WS, MODE, FACTORY_DRY_RUN, FACTORY_AGENT (default factory). Owner: factory-runner.
set -euo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
FACTORY_DIR="${FACTORY_DIR:-$(cd "$R/.." && pwd)}"
export FACTORY_WS="${FACTORY_WS:-$PWD}"
MODE="${MODE:-new}"
cd "$FACTORY_WS"
# shellcheck source=lib/record.sh
. "$R/lib/record.sh"
# shellcheck source=lib/agent.sh
. "$R/lib/agent.sh"
record_trap implement

[ -f .factory/spec.yaml ] || { echo "no .factory/spec.yaml (intake did not run)" >&2; exit 1; }
kind="$(sed -n 's/^kind:[[:space:]]*//p' .factory/spec.yaml | head -1 | tr -d '"'"'"' \r')"
W=.factory/agent/workflows

{
  echo "# Factory run ${FACTORY_RUN_ID:-} — task type: $kind, mode: $MODE"
  echo
  # Workspace rules first: the agent runs at the workspace root, where no AGENTS.md is copied.
  # (OpenCode can also load them via "instructions" in opencode.json; then they appear twice,
  # which is harmless but costs tokens: keep one of the two.)
  [ -f .factory/agent/AGENTS.md ] && { cat .factory/agent/AGENTS.md; echo; }
  for f in "$W/common.md" "$W/$kind.md"; do
    if [ -f "$f" ]; then cat "$f"; echo; else echo "<!-- missing $f -->"; fi
  done
  if [ "$MODE" = rework ]; then
    [ -f "$W/rework.md" ] && cat "$W/rework.md"
    echo; echo "## Review threads (.factory/threads.json)"; echo
    if [ -f .factory/threads.json ]; then cat .factory/threads.json; else echo "(none)"; fi
  fi
  echo; echo "## Spec (.factory/spec.yaml)"; echo; echo '```yaml'; cat .factory/spec.yaml; echo '```'
  echo; echo "Write your result file to .factory/result.yaml before you finish."
} >.factory/prompt.md

rc=0; run_agent "${FACTORY_AGENT:-factory}" .factory/prompt.md || rc=$?
if [ "$rc" -eq 75 ]; then REC_REASON="infra: agent config missing in .factory/agent"; exit 75; fi

if [ "${FACTORY_DRY_RUN:-0}" = 1 ] && [ ! -f .factory/result.yaml ]; then
  printf 'status: done\nsummary: Dry run without an agent session.\nrepos_changed: []\nverification: []\n' >.factory/result.yaml
fi

[ -s .factory/result.yaml ] || { REC_REASON="agent wrote no .factory/result.yaml"; echo "$REC_REASON" >&2; exit 1; }
if command -v factory-check >/dev/null || [ -x "$FACTORY_DIR/bin/factory-check" ]; then
  PATH="$FACTORY_DIR/bin:$PATH" factory-check result
else
  echo "factory-check not installed yet (factory-gates): result file present, not validated"
fi
