#!/usr/bin/env bash
# Stage: intake <ticket> [new|rework]  (docs/05-spec-and-intake.md)
# Reads the ticket, extracts exactly one fenced block starting with `factory: v1`, validates it
# and writes the snapshot .factory/spec.yaml + .factory/spec.sha256.
# Sources, in order:
#   1. request file <factory>/requests/<ticket>.yaml (fallback; also used by dry runs and evals)
#   2. fetch_ticket <ticket> from <factory>/runner/lib/tracker.sh, if present: prints the ticket
#      description (Markdown) to stdout. Write it for your tracker with TRACKER_TOKEN, e.g.
#        GitHub: curl -fsS -H "Authorization: Bearer $TRACKER_TOKEN" \
#                  "https://api.github.com/repos/<owner>/<repo>/issues/$1" | <extract .body>
#        GitLab: curl -fsS -H "PRIVATE-TOKEN: $TRACKER_TOKEN" "<gitlab>/api/v4/projects/<id>/issues/$1"
#        Jira:   curl -fsS -H "Authorization: Bearer $TRACKER_TOKEN" "<jira>/rest/api/2/issue/$1?fields=description"
#      Verify there too that the ticket is open and launchable (label, status, project).
# A missing `kind:` is filled from FACTORY_DEFAULT_KIND (config/factory.env, written by
# factory-agent-setup from agent_setup.task_types[0]) and marked `kind_source: default`; only
# `factory: v1` is required.
# Env: FACTORY_DIR, FACTORY_WS. Owner of this script: factory-runner.
set -euo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
FACTORY_DIR="${FACTORY_DIR:-$(cd "$R/.." && pwd)}"
export FACTORY_WS="${FACTORY_WS:-$PWD}"
TICKET="${1:?usage: intake.sh <ticket> [mode]}"
MODE="${2:-${MODE:-new}}"
# shellcheck disable=SC1091
[ -f "$FACTORY_DIR/config/factory.env" ] && . "$FACTORY_DIR/config/factory.env"
cd "$FACTORY_WS"
mkdir -p .factory/logs
# shellcheck source=lib/record.sh
. "$R/lib/record.sh"
# shellcheck source=lib/redact.sh
. "$R/lib/redact.sh"
# shellcheck source=lib/install-agent.sh
. "$R/lib/install-agent.sh"
record_trap intake

case "$MODE" in new|rework) ;; *) echo "mode must be new or rework, got $MODE" >&2; exit 2 ;; esac
case "$TICKET" in *[!A-Za-z0-9._-]*|"") echo "invalid ticket key: $TICKET" >&2; exit 2 ;; esac

req="$FACTORY_DIR/requests/$TICKET.yaml"
if [ -f "$req" ]; then
  echo "spec source: request file requests/$TICKET.yaml"
  cp "$req" .factory/spec.raw
elif [ -f "$R/lib/tracker.sh" ]; then
  # shellcheck disable=SC1091
  . "$R/lib/tracker.sh"
  echo "spec source: tracker ticket $TICKET"
  fetch_ticket "$TICKET" 2> >(redact >&2) >.factory/ticket.md
  # Extract fenced blocks (``` or ~~~) whose first non-empty line is `factory: v1`.
  awk '
    /^[ \t]*(```|~~~)/ { if (inb) { if (isf) { n++; out = out buf "\n---\n" } inb=0; next }
                        inb=1; buf=""; isf=-1; next }
    inb { if (isf == -1 && $0 ~ /[^ \t]/) isf = ($0 ~ /^factory:[ \t]*v1[ \t]*$/)
          buf = buf $0 "\n"; next }
    END { printf "%s", out; exit (n == 1 ? 0 : (n == 0 ? 3 : 4)) }
  ' .factory/ticket.md | sed '$d' >.factory/spec.raw || {
    rc=$?
    REC_STATUS=blocked
    if [ "$rc" -eq 4 ]; then REC_REASON="more than one factory: v1 block"; else REC_REASON="no factory: v1 block"; fi
    echo "$REC_REASON in $TICKET" >&2; exit 1; }
else
  REC_STATUS=blocked REC_REASON="no request file and no runner/lib/tracker.sh"
  echo "$REC_REASON for $TICKET" >&2; exit 1
fi

# Minimal validation; factory-agent-setup may add a schema check (required fields per type).
grep -q '^factory:[[:space:]]*v1[[:space:]]*$' .factory/spec.raw || { REC_STATUS=blocked REC_REASON="spec lacks factory: v1"; echo "$REC_REASON" >&2; exit 1; }
[ -z "$(tail -c1 .factory/spec.raw)" ] || echo >>.factory/spec.raw
fill_default_kind .factory/spec.raw || { REC_STATUS=blocked REC_REASON="spec lacks kind: and FACTORY_DEFAULT_KIND is unset"; echo "$REC_REASON" >&2; exit 1; }

{ echo "# snapshot of $TICKET at $(date -u +%Y-%m-%dT%H:%M:%SZ), mode $MODE"; cat .factory/spec.raw; } >.factory/spec.yaml
rm -f .factory/spec.raw
if command -v sha256sum >/dev/null; then sha256sum .factory/spec.yaml; else shasum -a 256 .factory/spec.yaml; fi | cut -d' ' -f1 >.factory/spec.sha256
echo "spec ok: kind $(sed -n 's/^kind:[[:space:]]*//p' .factory/spec.yaml | head -1), sha256 $(cat .factory/spec.sha256)"
