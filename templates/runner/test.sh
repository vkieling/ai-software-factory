#!/usr/bin/env bash
# Self-test for the reference runner scripts. Builds a throwaway factory + product repo in a temp
# dir and dry-runs loop.sh end to end (no network, no model, no secrets).
# Usage: bash templates/runner/test.sh        (exit 0 = all checks passed)
set -euo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"
T="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/factory-runner-test.XXXXXX")" && pwd)"
trap "[ -n \"${KEEP:-}\" ] || rm -rf \"$T\"" EXIT
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1" >&2; fails=$((fails + 1)); }
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else fail "$d"; fi; }

# --- syntax ---
for f in "$SRC"/*.sh "$SRC"/lib/*.sh; do check "bash -n $(basename "$f")" bash -n "$f"; done
if command -v shellcheck >/dev/null; then
  check "shellcheck" shellcheck -x -S warning "$SRC"/*.sh "$SRC"/lib/*.sh
fi
check "pipelines/local-loop.sh == runner/loop.sh" cmp "$SRC/loop.sh" "$SRC/../pipelines/local-loop.sh"

# --- product repo (origin) ---
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
git init -q -b main "$T/src/app"
echo 'print(1)' >"$T/src/app/app.py"
git -C "$T/src/app" add . && git -C "$T/src/app" commit -qm init
git clone -q --bare "$T/src/app" "$T/origin/app.git"

# --- factory ---
F="$T/factory"
mkdir -p "$F/runner/lib" "$F/config" "$F/requests" "$F/instructions/workflows" "$F/bin"
cp "$SRC"/lib/*.sh "$F/runner/lib/"
cp "$SRC"/intake.sh "$SRC"/prepare.sh "$SRC"/implement.sh "$SRC"/loop.sh "$F/runner/"
for s in build:factory-gates verify:factory-gates review:factory-review deliver:factory-delivery \
         rework-collect:factory-delivery; do
  sed -e "s/__STAGE__/${s%%:*}/g" -e "s/__OWNER__/${s#*:}/g" "$SRC/stub.sh" >"$F/runner/${s%%:*}.sh"
done
# the real report stage (factory-observability), so the test covers mode, outcome and owner cleanup
cp "$SRC/report.sh" "$F/runner/report.sh"
chmod +x "$F"/runner/*.sh
echo "app|file://$T/origin/app.git|main" >"$F/config/repos.txt"
printf 'factory: v1\nkind: bugfix\nrepos: [app]\ngoal: Fix it.\n' >"$F/requests/T-1.yaml"
echo "# common workflow" >"$F/instructions/workflows/common.md"
echo "# workspace rules" >"$F/instructions/AGENTS.md"
echo "# bugfix" >"$F/instructions/workflows/bugfix.md"

WS="$T/ws"
export FACTORY_RECORDS="$T/records"
run_loop() { env -u TRACKER_TOKEN -u GIT_READ_TOKEN -u GIT_BOT_TOKEN -u MODEL_API_KEY -u FACTORY_MODE \
  FACTORY_WS="$WS" FACTORY_LOCK="$T/slot.lock" "$@" bash "$F/runner/loop.sh"; }
outcome() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("outcome"))' "$WS/.factory/run.json" 2>/dev/null; }

# --- dry run, new mode ---
if run_loop TICKET=T-1 FACTORY_DRY_RUN=1 >"$T/out.log" 2>&1; then ok "dry run exits 0"; else fail "dry run exits 0"; cat "$T/out.log" >&2; fi
for s in intake prepare implement build verify review deliver; do
  check "stage record $s" test -s "$WS/.factory/stages/$s.json"
done
check "intake passed" grep -q '"status": "passed"' "$WS/.factory/stages/intake.json"
check "spec snapshot" grep -q '^factory: v1' "$WS/.factory/spec.yaml"
check "spec hash" test -s "$WS/.factory/spec.sha256"
check "repo cloned" test -f "$WS/app/app.py"
check "base sha recorded" grep -q "$(git -C "$T/src/app" rev-parse HEAD)" "$WS/.factory/base.json"
check ".factory git-ignored" grep -qxF .factory/ "$WS/app/.git/info/exclude"
check "agent instructions installed" test -f "$WS/.factory/agent/workflows/common.md"
check "agent PATH has factory bin" grep -q "$F/bin" "$WS/.factory/agent.env"
check "prompt built" grep -q '# bugfix' "$WS/.factory/prompt.md"
check "workspace rules in prompt before common" sh -c "grep -n . '$WS/.factory/prompt.md' | grep -E 'workspace rules|common workflow' | head -1 | grep -q 'workspace rules'"
check "run mode dry-run" grep -qx dry-run "$WS/.factory/mode"
check "session record" grep -q '"cost_usd": null' "$WS/.factory/sessions/factory-1.json"
check "run.json written by report" test -s "$WS/.factory/run.json"
check "dry run not counted as failure" sh -c "case '$(outcome)' in failed|blocked|'') exit 1;; esac"
check "agent transcript" test -f "$WS/.factory/logs/agent-factory-1.log"
check "result file" test -s "$WS/.factory/result.yaml"
check "stage logs in .factory/logs" test -f "$WS/.factory/logs/prepare.log"
check "owner removed by report" test ! -e "$WS/.factory/owner"
check "lock released" test ! -e "$T/slot.lock.d"

# --- second run reuses the workspace (fetch + reset) ---
echo junk >"$WS/app/untracked.txt"
check "second dry run" run_loop TICKET=T-1 FACTORY_DRY_RUN=1
check "untracked file cleaned" test ! -e "$WS/app/untracked.txt"

# --- intake from a tracker description with one fenced factory block ---
cat >"$F/runner/lib/tracker.sh" <<'EOF'
fetch_ticket() { printf 'Some text\n\n```yaml\nfactory: v1\ngoal: x\n```\n\n```sh\necho other\n```\n'; }
EOF
echo 'FACTORY_DEFAULT_KIND=bugfix' >"$F/config/factory.env"
check "dry run via tracker block" run_loop TICKET=T-2 FACTORY_DRY_RUN=1
check "default kind filled" grep -qx 'kind_source: default' "$WS/.factory/spec.yaml"
check "default kind value" grep -qx 'kind: bugfix' "$WS/.factory/spec.yaml"
check "tracker spec extracted" grep -q '^goal: x' "$WS/.factory/spec.yaml"
check "other block ignored" sh -c "! grep -q 'echo other' '$WS/.factory/spec.yaml'"
cat >"$F/runner/lib/tracker.sh" <<'EOF'
fetch_ticket() { printf 'no block here\n'; }
EOF
check "no block -> run fails" sh -c "! FACTORY_WS='$WS' FACTORY_LOCK='$T/slot.lock' TICKET=T-3 FACTORY_DRY_RUN=1 bash '$F/runner/loop.sh'"
check "no block -> intake blocked" grep -q '"status": "blocked"' "$WS/.factory/stages/intake.json"
check "report ran after failure" test -s "$WS/.factory/run.json"
check "failure classified as input" python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["failure"]["category"] == "input"' "$WS/.factory/run.json"
check "owner removed after failure" test ! -e "$WS/.factory/owner"

# --- secrets required outside dry run ---
check "real run without secrets refused" sh -c "! env -u TRACKER_TOKEN TICKET=T-1 FACTORY_WS='$WS' bash '$F/runner/loop.sh'"

# --- busy slot ---
if command -v flock >/dev/null; then
  ( exec 9>"$T/slot.lock"; flock 9; sleep 5 ) & holder=$!; sleep 1
else
  mkdir "$T/slot.lock.d"; sleep 30 & holder=$!; echo "$holder" >"$T/slot.lock.d/pid"
fi
rc=0; run_loop TICKET=T-1 FACTORY_DRY_RUN=1 FACTORY_LOCK_WAIT=0 >"$T/busy.log" 2>&1 || rc=$?
kill "$holder" 2>/dev/null || true; wait "$holder" 2>/dev/null || true; rm -rf "$T/slot.lock.d"
check "busy slot exits 75" test "$rc" -eq 75
check "busy message" grep -q 'build slot busy' "$T/busy.log"

# --- real agent session refused without the agent config dir ---
mkdir -p "$T/noagent"; echo hi >"$T/noagent/p.md"
rc=0; ( FACTORY_WS="$T/noagent" FACTORY_DRY_RUN=0; . "$SRC/lib/agent.sh"; run_agent factory "$T/noagent/p.md" ) >/dev/null 2>&1 || rc=$?
check "real session without agent config -> 75" test "$rc" -eq 75

# --- redact ---
. "$SRC/lib/redact.sh"
tok="ghp_$(printf 'a1B2c3D4e5%.0s' 1 2 3 4)"     # 4 + 40 chars, like a real classic PAT
out=$(printf 'x %s y https://u:%s@host/r.git\n' "$tok" "$tok" | redact)
check "redact token pattern" sh -c "! printf '%s' '$out' | grep -q '$tok'"
out=$(MODEL_API_KEY="custom-key-1234567890" bash -c ". '$SRC/lib/redact.sh'; echo 'k=custom-key-1234567890' | redact")
check "redact secret value" test "$out" = "k=[redacted:MODEL_API_KEY]"

echo
if [ "$fails" -eq 0 ]; then echo "all checks passed"; else echo "$fails check(s) failed" >&2; exit 1; fi
