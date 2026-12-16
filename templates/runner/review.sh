#!/usr/bin/env bash
# Stage: review — read-only AI review with bounded review-fix rounds (docs/08-ai-review.md).
# Owner: factory-review.
#
#   review.sh [--max-fix-rounds N]           pipeline passes "${REVIEW_MAX_FIX_ROUNDS:-2}"
#   review.sh --check-permissions <file>     offline check of the reviewer agent config
#   review.sh --self-test                    answer extraction + validation fixtures
#
# Each round: build the prompt (.factory/agent/workflows/review.md, the snapshot of instructions/) + spec + criteria + diff or file list),
# run the reviewer (run_agent factory-review, fresh session), extract its YAML answer from the
# transcript run_agent writes (.factory/logs/agent-factory-review-<n>.log), validate it, save .factory/review.yaml. Unparsable answer = review error
# (stage failed), never "no findings". Blocking findings -> fix prompt -> implementer
# (run_agent factory) -> docs-only change with clean hygiene skips the rebuild, else build.sh +
# verify.sh -> re-review. Stops when rounds are exhausted or the blocking count does not drop.
# Exit 0 passed; blocked: 1, or 0 with verdict fail kept in review.yaml when
# REVIEW_ON_BLOCKED=draft (deliver.sh then opens a draft with the findings).
set -euo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/checks.sh
. "$R/lib/checks.sh"

BLOCKING="${REVIEW_BLOCKING:-critical high}"          # answers: review.blocking
DIFF_LIMIT="${REVIEW_DIFF_LIMIT:-1500}"               # answers: review.diff_size_limit
GATE_ROUNDS="${MAX_FIX_ROUNDS:-2}"                    # for build.sh/verify.sh after a fix
REVIEW_ON_BLOCKED="${REVIEW_ON_BLOCKED:-stop}"        # stop | draft
DOC_RE='\.(md|rst|txt|adoc)$'
F="$FACTORY_WS/.factory"

# extract <raw-output> <out.yaml>: final YAML answer from the runtime's stdout. Handles plain
# text, a ```yaml fenced block inside prose, and JSON event streams (one JSON object per line,
# text in "text"/"content" fields, e.g. `opencode run --format json`, `claude -p
# --output-format stream-json`). Check your runtime's output format and adapt if needed.
extract() {
  python3 - "$1" "$2" <<'PY'
import json, re, sys
raw = open(sys.argv[1], encoding="utf-8", errors="replace").read()
texts, is_json = [], True
def walk(o):
    if isinstance(o, dict):
        for k, v in o.items():
            if k in ("text", "result", "content") and isinstance(v, str): texts.append(v)
            else: walk(v)
    elif isinstance(o, list):
        for v in o: walk(v)
for line in raw.splitlines():
    if not line.strip(): continue
    try: walk(json.loads(line))
    except ValueError: is_json = False; break
text = "".join(texts) if is_json and texts else raw
blocks = re.findall(r"```(?:ya?ml)?[ \t]*\n(.*?)```", text, re.S)
if blocks:
    ans = blocks[-1]
else:
    m = list(re.finditer(r"(?m)^summary:", text))
    ans = text[m[-1].start():] if m else text
open(sys.argv[2], "w").write(ans.strip() + "\n")
PY
}

# validate <review.yaml>: prints the blocking count; non-zero exit = review error
validate() {
  REVIEW_BLOCKING="$BLOCKING" python3 - "$1" <<'PY'
import os, sys, yaml
try:
    d = yaml.safe_load(open(sys.argv[1]))
except yaml.YAMLError as e:
    sys.exit(f"review error: not YAML: {e}")
if not isinstance(d, dict) or d.get("verdict") not in ("pass", "fail"):
    sys.exit("review error: no verdict pass|fail")
f = d.get("findings") or []
bad = [x for x in f if not isinstance(x, dict) or x.get("severity") not in ("critical", "high", "medium", "low") or not x.get("file")]
if bad: sys.exit(f"review error: {len(bad)} finding(s) without severity or file")
blocking = set(os.environ["REVIEW_BLOCKING"].split())
b = sum(1 for x in f if x["severity"] in blocking)
if (b > 0) != (d["verdict"] == "fail"):
    sys.exit(f"review error: verdict {d['verdict']} but {b} blocking finding(s)")
print(b)
PY
}

check_permissions() {  # offline: the reviewer config denies everything but reading
  python3 - "$1" <<'PY'
import re, sys, yaml
t = open(sys.argv[1]).read()
m = re.match(r"---\n(.*?)\n---", t, re.S)
fm = yaml.safe_load(m.group(1)) if m else yaml.safe_load(t)
rules = fm.get("permissions") or fm.get("permission")
errs = []
if isinstance(rules, list):     # OpenCode V2: ordered, last match wins
    if not rules or (rules[0].get("action"), rules[0].get("resource"), rules[0].get("effect")) != ("*", "*", "deny"):
        errs.append("first rule must be { action: '*', resource: '*', effect: deny }")
    readonly = re.compile(r"^(git (diff|log|show|blame|status)|rg|ls|grep|cat|find)( |\*|$)")
    for r in rules:
        if r.get("effect") != "allow": continue
        a, res = r.get("action"), str(r.get("resource"))
        if a in ("read", "glob", "grep", "list"): continue
        if a == "shell" and readonly.match(res): continue
        errs.append(f"allows {a} {res}")
elif isinstance(rules, dict):   # OpenCode V1 map
    for k in ("edit", "write"):
        if rules.get(k, "deny") != "deny": errs.append(f"{k} is not deny")
else:
    errs.append("no permissions found")
print("\n".join(errs) or "reviewer permissions: read-only")
sys.exit(1 if errs else 0)
PY
}

self_test() {
  local t rc=0 n
  t=$(mktemp -d)
  printf 'summary: "ok"\nverdict: pass\nacceptance: []\nfindings: []\n' >"$t/plain"
  printf 'Here is my review.\n\n```yaml\nsummary: "x"\nverdict: fail\nfindings:\n  - severity: high\n    repo: a\n    file: a.py\n    line: 3\n    title: t\n    detail: d\n    suggestion: s\n```\n' >"$t/fenced"
  printf '%s\n' '{"type":"step_start","part":{}}' \
    '{"type":"text","part":{"text":"```yaml\nsummary: \"j\"\nverdict: fail\n"}}' \
    '{"type":"text","part":{"text":"findings:\n  - {severity: critical, repo: a, file: b.py, line: 1, title: t, detail: d, suggestion: s}\n```"}}' >"$t/json"
  printf 'I could not finish the review.\n' >"$t/prose"
  printf 'summary: "x"\nverdict: pass\nfindings:\n  - {severity: high, file: a.py, line: 1, title: t}\n' >"$t/inconsistent"
  for c in plain:0 fenced:1 json:1; do
    extract "$t/${c%%:*}" "$t/out.yaml"
    n=$(validate "$t/out.yaml" 2>&1) && [ "$n" = "${c##*:}" ] && echo "ok   ${c%%:*} answer -> $n blocking" || { echo "FAIL ${c%%:*}: $n"; rc=1; }
  done
  for c in prose inconsistent; do
    extract "$t/$c" "$t/out.yaml"
    validate "$t/out.yaml" >/dev/null 2>&1 && { echo "FAIL $c accepted"; rc=1; } || echo "ok   $c answer -> review error"
  done
  printf -- '---\nmode: primary\npermissions:\n  - { action: "*", resource: "*", effect: deny }\n  - { action: read, resource: "*", effect: allow }\n  - { action: shell, resource: "git diff *", effect: allow }\n---\nbody\n' >"$t/ok.md"
  printf -- '---\npermissions:\n  - { action: "*", resource: "*", effect: deny }\n  - { action: edit, resource: "*", effect: allow }\n---\n' >"$t/bad.md"
  check_permissions "$t/ok.md" >/dev/null && echo "ok   read-only config accepted" || { echo "FAIL ok.md"; rc=1; }
  check_permissions "$t/bad.md" >/dev/null && { echo "FAIL edit allow accepted"; rc=1; } || echo "ok   edit allow rejected"
  rm -rf "$t"; return $rc
}

MAX=2
while [ $# -gt 0 ]; do
  case "$1" in
    --max-fix-rounds) MAX="$2"; shift 2 ;;
    --check-permissions) check_permissions "$2"; exit $? ;;
    --self-test) self_test; exit $? ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done

# ---------------------------------------------------------------- main
# shellcheck source=lib/record.sh
. "$R/lib/record.sh"
# shellcheck source=lib/agent.sh
. "$R/lib/agent.sh"
mkdir -p "$F/evidence" "$F/logs"
record_start review

workspace_diff() {  # all repos, factory files excluded (they are git-ignored or in FACTORY_EXCLUDE)
  local r x ex
  for r in $(factory_repos); do
    ex=""; for x in $FACTORY_EXCLUDE; do ex="$ex :(exclude)$x"; done
    # shellcheck disable=SC2086
    git -C "$FACTORY_WS/$r" diff "$FACTORY_BASE_REF" "$@" -- . $ex | sed "s#^\(diff --git a/\)#\1$r/#"
    for f in $(changed_files "$r"); do   # untracked files are part of the change
      git -C "$FACTORY_WS/$r" ls-files --error-unmatch -- "$f" >/dev/null 2>&1 \
        || git -C "$FACTORY_WS/$r" diff --no-index "$@" /dev/null "$f" || true
    done
  done
}

instr() {  # instr <file>: workflow from the .factory/agent snapshot (prepare), else the factory's
  if [ -f "$F/agent/workflows/$1" ]; then echo "$F/agent/workflows/$1"; else echo "$FACTORY_HOME/instructions/workflows/$1"; fi
}

build_prompt() {  # build_prompt <round> <out>
  local lines
  lines=$(workspace_diff --numstat | awk '{s += $1 + $2} END {print s + 0}')
  {
    cat "$(instr review.md)"
    printf '\n## Spec\n\n```yaml\n'; cat "$F/spec.yaml" 2>/dev/null || echo "(no spec)"; printf '```\n'
    printf '\n## Inferred acceptance criteria (implementer)\n\n'
    python3 -c 'import sys,yaml; r=yaml.safe_load(open(sys.argv[1])) or {}; [print("-", a) for a in r.get("acceptance_inferred") or []] or print("none")' "$F/result.yaml" 2>/dev/null || echo none
    printf '\n## Diff\n\n'
    if [ "$lines" -gt "$DIFF_LIMIT" ]; then
      echo "The diff has $lines changed lines (limit $DIFF_LIMIT). Files:"; workspace_diff --stat
      echo "Open each file's diff with: git -C <repo> diff $FACTORY_BASE_REF -- <file>"
    else
      printf '```diff\n'; workspace_diff; printf '```\n'
    fi
    if [ "$1" -gt 0 ]; then
      printf '\n## Previous review and the implementer'"'"'s responses\n\n```yaml\n'
      cat "$F/review-round$(($1 - 1)).yaml"; printf '```\n'
      python3 -c 'import sys,yaml; r=yaml.safe_load(open(sys.argv[1])) or {}; [print("-", a) for a in r.get("assumptions") or []]' "$F/result.yaml" 2>/dev/null || true
    fi
  } >"$2"
}

snapshot() {  # "<repo>/<file> <blob hash>" of every changed file
  local r f
  for r in $(factory_repos); do
    for f in $(changed_files "$r"); do
      printf '%s/%s %s\n' "$r" "$f" "$(git -C "$FACTORY_WS/$r" hash-object -- "$f" 2>/dev/null || echo deleted)"
    done
  done | sort
}

round=0; prev=999999; status=passed; reason=""; b=0
while :; do
  build_prompt "$round" "$F/review-prompt-$round.md"
  rc=0; run_agent factory-review "$F/review-prompt-$round.md" >"$F/logs/review-$round.err" 2>&1 || rc=$?
  if [ "$rc" -ne 0 ]; then status=failed; reason="review error: reviewer exited $rc"; break; fi
  # run_agent writes the (redacted) runtime output to .factory/logs/agent-<name>-<n>.log
  log=$(ls -t "$F"/logs/agent-factory-review-*.log 2>/dev/null | head -1)
  if [ "${FACTORY_DRY_RUN:-0}" = 1 ]; then
    printf 'summary: "dry run"\nverdict: pass\nacceptance: []\nfindings: []\n' >"$F/logs/review-$round.out"
  else cp "${log:-/dev/null}" "$F/logs/review-$round.out"; fi
  extract "$F/logs/review-$round.out" "$F/review.yaml"
  cp "$F/review.yaml" "$F/review-round$round.yaml"
  if ! b=$(validate "$F/review.yaml" 2>"$F/evidence/review-parse.log"); then
    status=failed; reason="$(head -1 "$F/evidence/review-parse.log")"; break
  fi
  [ "$b" -eq 0 ] && break
  if [ "$round" -ge "$MAX" ] || [ "$b" -ge "$prev" ]; then
    status=blocked; reason="$b blocking finding(s) after $round review-fix round(s)"; break
  fi
  prev=$b; round=$((round + 1))
  {
    cat "$(instr fix.md)"
    printf '\n## Review findings to fix (round %s of %s)\n\n' "$round" "$MAX"
    echo "Fix the blocking findings (${BLOCKING}). If you disagree with one, leave the code and record why in result.yaml assumptions."
    printf '\n```yaml\n'; cat "$F/review.yaml"; printf '```\n'
  } >"$F/review-fix-$round.md"
  snapshot >"$F/review-before-$round.txt"
  if [ -n "${FACTORY_AGENT_SESSION:-}" ]; then run_agent factory "$F/review-fix-$round.md" --session "$FACTORY_AGENT_SESSION" || true
  else run_agent factory "$F/review-fix-$round.md" || true; fi
  touched=$(snapshot | comm -13 "$F/review-before-$round.txt" - | cut -d' ' -f1)
  [ -z "$touched" ] && continue                              # nothing changed: re-review shows it
  nondoc=$(printf '%s\n' "$touched" | grep -vE "$DOC_RE" || true)
  if [ -z "$nondoc" ] && check_hygiene; then continue; fi   # docs only: skip rebuild
  if ! "$R/build.sh" --max-fix-rounds "$GATE_ROUNDS" || ! "$R/verify.sh" --max-fix-rounds "$GATE_ROUNDS"; then
    status=failed; reason="gates failed after review fix round $round"; break
  fi
done

printf '{"rounds": %d, "status": "%s", "blocking": %d}\n' "$round" "$status" "${b:-0}" >"$F/evidence/review-rounds.json"
export FACTORY_FIX_ROUNDS=$round
record_end review "$status" "$reason"
[ "$status" = passed ] && exit 0
[ "$status" = blocked ] && [ "$REVIEW_ON_BLOCKED" = draft ] && exit 0
exit 1
