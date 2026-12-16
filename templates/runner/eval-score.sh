#!/usr/bin/env bash
# eval-score.sh <task-id> <workspace>: score one eval run after the agent (and review) finished.
# Owner: factory-evals (docs/11-evals.md).
#
# 1. own tests: task.yaml own_tests_command (optional), run before the hidden tests
# 2. hidden tests: copy EVAL_HIDDEN_DIR/<id>/ into the workspace and run hidden_tests.command
#    from the workspace root. Hidden tests are separate, new files (Rust tests/hidden_*.rs, Go
#    *_hidden_test.go, Python tests/test_hidden_*.py, ...): a hidden path that already exists in
#    the workspace is never overwritten; the task is reported infra-failed (fix the task).
# 3. artifact checks: required_files exist; must_match / must_not_match regexes on the diff
# 4. side scores: review verdict, result status, file overlap with the human change
#    (task.yaml human: {<repo>: <sha>}, read from EVAL_SOURCE_DIR)
# Status: passed | failed | infra-failed (missing tool/env in the hidden test log) | unscored.
# Writes .factory/eval-score.json; report.sh merges it into run.json as "eval".
# Self-test: eval-prepare.sh --self-test
set -uo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
FACTORY_HOME="${FACTORY_HOME:-$(cd "$R/.." && pwd)}"
ID="${1:?task id}"; WS="${2:?workspace}"
TASK="$FACTORY_HOME/evals/tasks/$ID/task.yaml"
HID="${EVAL_HIDDEN_DIR:-$FACTORY_HOME/evals/hidden}/$ID"
SRC="${EVAL_SOURCE_DIR:-$(cd "$FACTORY_HOME/.." && pwd)}"
F="$WS/.factory"; mkdir -p "$F"
get() { python3 -c 'import sys,yaml
v=yaml.safe_load(open(sys.argv[1]))
for k in sys.argv[2].split("."): v=v.get(k) if isinstance(v,dict) else None
print("\n".join(map(str,v)) if isinstance(v,list) else ("" if v is None else v))' "$TASK" "$1"; }

diff_all() {  # agent's change in every repo, vs the prepared base
  local d
  for d in "$WS"/*/; do [ -e "$d.git" ] && git -C "$d" diff HEAD -- . && git -C "$d" ls-files --others --exclude-standard | sed 's/^/+++ new: /'; done
}

own_rc=0; cmd=$(get own_tests_command)
[ -n "$cmd" ] && { (cd "$WS" && sh -c "$cmd") >"$F/eval-own-tests.log" 2>&1 || own_rc=$?; }
d=$(diff_all)
art=true
for f in $(get artifact_checks.required_files); do [ -e "$WS/$f" ] || art=false; done
while IFS= read -r p; do [ -z "$p" ] || printf '%s\n' "$d" | grep -qE -- "$p" || art=false; done <<EOF
$(get artifact_checks.must_match)
EOF
while IFS= read -r p; do [ -z "$p" ] || ! printf '%s\n' "$d" | grep -qE -- "$p" || art=false; done <<EOF
$(get artifact_checks.must_not_match)
EOF
hid_rc=0
if [ -d "$HID" ]; then
  clash=$(cd "$HID" && find . -type f | while read -r f; do [ ! -e "$WS/$f" ] || echo "$f"; done)
  if [ -n "$clash" ]; then
    printf 'eval-score: hidden test paths exist in the workspace, not overwritten (factory: task error):\n%s\n' "$clash" >"$F/eval-hidden-tests.log"; hid_rc=98
  else cp -R "$HID/." "$WS/"; fi
else echo "eval-score: no hidden tests at $HID" >"$F/eval-hidden-tests.log"; hid_rc=99; fi
[ "$hid_rc" -eq 0 ] && { (cd "$WS" && sh -c "$(get hidden_tests.command)") >"$F/eval-hidden-tests.log" 2>&1 || hid_rc=$?; }

if [ "$(get scored)" != True ] && [ "$(get scored)" != true ]; then status=unscored
elif [ "$hid_rc" -eq 99 ] || [ "$hid_rc" -eq 98 ] || [ "$hid_rc" -eq 127 ] || grep -qiE 'command not found|No module named|factory: missing tool|no space left' "$F/eval-hidden-tests.log"; then status=infra-failed
elif [ "$hid_rc" -eq 0 ] && $art; then status=passed
else status=failed; fi

python3 - "$TASK" "$WS" "$SRC" "$ID" "$status" "$hid_rc" "$own_rc" "$art" <<'PY' >"$F/eval-score.json"
import json, os, subprocess, sys, yaml
task, ws, src, id_, status, hid, own, art = sys.argv[1:9]
t = yaml.safe_load(open(task))
def y(p):
    try: return yaml.safe_load(open(os.path.join(ws, ".factory", p))) or {}
    except Exception: return {}
git = lambda d, *a: subprocess.run(["git", "-C", d, *a], capture_output=True, text=True).stdout.split()
agent, human = set(), set()
for repo, sha in (t.get("human") or {}).items():
    rd = os.path.join(src, repo)
    rd = rd if os.path.exists(os.path.join(rd, ".git")) else src     # in-repo factory: parent is the repo
    human |= {f"{repo}/{f}" for f in git(rd, "show", "--name-only", "--format=", str(sha))}
for repo in (t.get("repos") or {}):
    d = os.path.join(ws, repo)
    agent |= {f"{repo}/{f}" for f in git(d, "diff", "--name-only", "HEAD") + git(d, "ls-files", "--others", "--exclude-standard")}
hidden = set(t.get("hidden_tests", {}).get("paths") or [])
agent -= hidden; human -= hidden
print(json.dumps({"task": id_, "revision": t.get("revision", 1), "status": status,
    "hidden_rc": int(hid), "own_tests_rc": int(own), "artifacts_ok": art == "true",
    "review_verdict": y("review.yaml").get("verdict"), "result_status": y("result.yaml").get("status"),
    "file_overlap": round(len(agent & human) / len(agent | human), 2) if agent | human else None,
    "unscored_reason": t.get("unscored_reason") if status == "unscored" else None}, indent=2))
PY
cat "$F/eval-score.json"
