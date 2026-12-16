#!/usr/bin/env bash
# Stage: deliver — turn verified working-tree changes into one branch + PR/MR per changed repo.
# Owner: factory-delivery (docs/09-delivery-and-rework.md, docs/13-security.md).
#
#   deliver.sh [--dry-run]           TICKET=<key> (env); mode from .factory/mode (prepare):
#                                    real | dry-run (= --dry-run) | eval (skipped) | rework
#   deliver.sh --self-test           never-merge guard, scan and subject checks, no network
#
# Steps: 0 result.yaml valid + status policy · 1 stage changes per repo (factory files excluded)
# · 2 secret/binary/build-output scan of ALL repos before any push · 3 branch · 4 commit as bot
# · 5 push (token via GIT_ASKPASS, never in URL/argv) · 6 create/update PR/MR (label, ready or
# draft, delete source branch) · 7 sibling links + merge order · 8 rework: reply per thread
# · 9 .factory/delivery.json for report.sh.
# Order: all pushes happen before any PR/MR call. A forge API failure after the push leaves the
# branch without a PR/MR (stage failed, "infra: forge API ..."): open it from the pushed branch
# (by hand, or rerun the ticket: existing PR/MRs for a branch are found and updated, not duplicated).
# Forge responses are parsed only after curl succeeded.
# This script never merges. Its self-test greps it for merge calls (NEVER_MERGE_RE below).
# Dry run (--dry-run or FACTORY_DRY_RUN=1): prints every push/API call and the descriptions,
# commits nothing, pushes nothing. Needs git, curl, python3 + PyYAML.
# Stage record via record_trap: skipped (eval, no changes), blocked (agent blocked), failed with
# reason secret-scan | result.yaml invalid | push failed | "infra: forge API <call>".
set -euo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/checks.sh
. "$R/lib/checks.sh"          # factory_repos, changed_files, SECRET_RE, FACTORY_EXCLUDE, check_result
# shellcheck source=lib/subject.sh
. "$R/lib/subject.sh"

# ---------------------------------------------------------------- project settings (answers: delivery.*)
FORGE="${FORGE:-github}"                                  # github | gitlab
FORGE_API="${FORGE_API:-https://api.github.com}"          # GitLab: https://<host>/api/v4
BOT_NAME="${BOT_NAME:-example-factory-bot}"
BOT_EMAIL="${BOT_EMAIL:-example-factory-bot@users.noreply.github.com}"
LABEL="${LABEL:-ai-factory}"
PR_STATE="${PR_STATE:-ready}"                             # ready | draft
BLOCKED_POLICY="${BLOCKED_POLICY:-stop}"                  # stop | draft (publish blocked work as draft)
[ -n "${BRANCH_FORMAT:-}" ] || BRANCH_FORMAT='{type}/{ticket}-{slug}'   # team convention if one exists
[ -n "${TRAILER:-}" ] || TRAILER='Issue-ID: {ticket}'                    # e.g. 'Refs: #{ticket}'
RESOLVE_THREADS="${RESOLVE_THREADS:-0}"                   # 1 = resolve after replying
MERGE_ORDER="${MERGE_ORDER:-}"                            # repos, contract repo first; default: listed order
SECTIONS="${SECTIONS:-summary changes inferred verification review assumptions howto contact adr followups details}"
# Never-merge guard, split so this line doesn't match itself.
NEVER_MERGE_RE='/mer''ge([^_a-z]|$)|(gh|glab) (pr|mr) mer''ge'
# Files that must never be delivered: env files, factory state, binaries' usual build output.
BLOCKED_PATH_RE='(^|/)\.env($|\.)|(^|/)\.factory/|(^|/)(__pycache__|node_modules|dist|build|target|out|\.gradle|\.venv|venv|\.pytest_cache|\.mypy_cache|coverage)/|\.(pyc|pyo|class|o|obj|so|dylib|dll|exe|jar|war|whl|egg|zip|tar|gz)$'

MODE="${MODE:-new}"
DRY="${FACTORY_DRY_RUN:-0}"
F="$FACTORY_WS/.factory"

# ---------------------------------------------------------------- helpers

say() { printf '%s\n' "$*" | redact >&2; }
run() { if [ "$DRY" = 1 ]; then say "[dry-run] $*"; else "$@" 2>&1 | redact; fi; }

yget() {  # yget <yaml-file> <dotted.key>: scalar or list joined by newlines; empty if absent
  python3 - "$1" "$2" <<'PY'
import sys, yaml
try:
    d = yaml.safe_load(open(sys.argv[1])) or {}
except OSError:
    d = {}
for k in sys.argv[2].split("."):
    d = d.get(k) if isinstance(d, dict) else None
print("\n".join(map(str, d)) if isinstance(d, list) else ("" if d is None else str(d).strip()))
PY
}

jget() {  # jget <json-file> <dotted.key>
  python3 -c 'import json,sys
d=json.load(open(sys.argv[1]))
for k in sys.argv[2].split("."): d=d.get(k) if isinstance(d,dict) else None
print("" if d is None else d)' "$1" "$2" 2>/dev/null || true
}

bot_token_var() {  # GIT_BOT_TOKEN_<REPO> if set (one token per repo), else GIT_BOT_TOKEN
  local v
  v="GIT_BOT_TOKEN_$(printf '%s' "$1" | LC_ALL=C tr '[:lower:]' '[:upper:]' | LC_ALL=C tr -c 'A-Z0-9\n' '_')"
  if [ -n "$(eval "printf '%s' \"\${$v:-}\"")" ]; then echo "$v"; else echo GIT_BOT_TOKEN; fi
}

repo_name() { basename "$(cd "$FACTORY_WS/$1" && pwd)"; }

repo_slug() {  # owner/name (GitHub) or url-encoded group%2Fname (GitLab) from origin
  local url path
  url=$(git -C "$FACTORY_WS/$1" remote get-url origin)
  path=$(printf '%s' "$url" | sed -E 's#^[a-z+]+://[^/]+/##; s#^[^@]+@[^:]+:##; s#\.git$##')
  if [ "$FORGE" = gitlab ]; then printf '%s' "$path" | sed 's#/#%2F#g'; else printf '%s' "$path"; fi
}

api() {  # api <repo> <METHOD> <path> [json-body]: token from a curl config on stdin, not argv
  local var tok
  if [ "$DRY" = 1 ]; then say "[dry-run] $2 $FORGE_API$3"; echo '{}'; return; fi
  var=$(bot_token_var "$(repo_name "$1")"); tok=$(eval "printf '%s' \"\${$var:-}\"")
  [ -n "$tok" ] || { echo "deliver: $var not set" >&2; return 1; }
  if [ "$FORGE" = gitlab ]; then
    printf 'header = "PRIVATE-TOKEN: %s"\n' "$tok"
  else
    printf 'header = "Authorization: Bearer %s"\nheader = "Accept: application/vnd.github+json"\n' "$tok"
  fi | curl -fsS --config - -X "$2" -H 'Content-Type: application/json' "$FORGE_API$3" ${4:+--data "$4"} 2> >(redact >&2) \
    || { echo "$2 $3 (curl exit $?)" >"$F/forge-api-error"; return 1; }
}

json_obj() { python3 -c 'import json,sys; a=sys.argv[1:]; print(json.dumps({a[i]: (a[i+1] == "true" if a[i+1] in ("true","false") else a[i+1]) for i in range(0, len(a), 2)}))' "$@"; }

# scan_staged <repo>: secrets in added lines, blocked paths, binary files. Prints hits; 1 if any.
scan_staged() {
  local repo="$1" hits
  hits=$( {
    git -C "$FACTORY_WS/$repo" diff --cached -U0 | grep -nE '^\+' | grep -E -- "$SECRET_RE" | sed 's/^/secret: /'
    git -C "$FACTORY_WS/$repo" diff --cached --name-only | grep -E -- "$BLOCKED_PATH_RE" | sed 's/^/blocked path: /'
    git -C "$FACTORY_WS/$repo" diff --cached --numstat | awk -F'\t' '$1 == "-" && $2 == "-" {print "binary file: " $3}'
  } || true )
  [ -z "$hits" ] && return 0
  printf '%s\n' "$hits" | redact | sed "s#^#$repo: #"
  return 1
}

stage_repo() {  # stage_repo <repo>: git add everything except factory files; 0 if anything staged
  local x
  git -C "$FACTORY_WS/$1" add -A -- .
  for x in $FACTORY_EXCLUDE; do git -C "$FACTORY_WS/$1" reset -q -- "$x" 2>/dev/null || true; done
  ! git -C "$FACTORY_WS/$1" diff --cached --quiet
}

render_description() {  # render_description <repo> <siblings-markdown> <base-branch>
  FACTORY_SECTIONS="$SECTIONS" python3 - "$F" "$FACTORY_WS/$1" "$2" "${3:-main}" <<'PY'
import json, os, subprocess, sys, yaml
F, repo, siblings, base = sys.argv[1:5]
def y(p):
    try: return yaml.safe_load(open(os.path.join(F, p))) or {}
    except Exception: return {}
r, s, v = y("result.yaml"), y("spec.yaml"), y("review.yaml")
stages = {}
for n in os.listdir(os.path.join(F, "stages")) if os.path.isdir(os.path.join(F, "stages")) else []:
    try: d = json.load(open(os.path.join(F, "stages", n))); stages[d["stage"]] = d
    except Exception: pass
on = set(os.environ["FACTORY_SECTIONS"].split())
lst = lambda xs: "\n".join(f"- {x}" for x in xs)
git = lambda *a: subprocess.run(["git", "-C", repo, *a], capture_output=True, text=True).stdout.split()
files = git("diff", "--cached", "--name-only") or git("diff", "--name-only", f"origin/{base}...HEAD")
o = []
if r.get("status") == "blocked":
    o.append(f"BLOCKED: {r.get('blocked_reason')}\n")
if "summary" in on: o.append(f"## Summary\n\n{str(r.get('summary', '')).strip()}\n")
if "changes" in on:
    o.append("## Changes in this repo\n\n" + lst(f"`{f}`" for f in files) + "\n" + (f"\n{siblings}\n" if siblings else ""))
ai = r.get("acceptance_inferred") or []
if "inferred" in on and ai:
    o.append("## Inferred acceptance criteria\n\nThe ticket had no (or incomplete) acceptance criteria; please check this reading of the ticket:\n\n" + lst(ai) + "\n")
if "verification" in on:
    p = [f"- {k}: {d['status']} ({d.get('duration_s', 0)} s)" for k, d in stages.items() if k in ("build", "verify")]
    a = [f"- `{c.get('command')}`: {c.get('result')} {c.get('note', '')}".rstrip() for c in r.get("verification") or []]
    o.append("## Verification\n\nFactory pipeline:\n" + ("\n".join(p) or "- (no stage records)") + "\n\nAgent:\n" + ("\n".join(a) or "- none") + "\n")
if "review" in on and v:
    f = v.get("findings") or []
    c = lambda *sev: sum(1 for x in f if x.get("severity") in sev)
    o.append(f"## AI review\n\nAI review: {c('critical', 'high')} blocking, {c('medium')} medium, {c('low')} low.\n"
             + lst(f"{x.get('severity')}: {x.get('title')} (`{x.get('file')}:{x.get('line')}`)" for x in f) + "\n")
if "assumptions" in on and r.get("assumptions"): o.append("## Assumptions\n\n" + lst(r["assumptions"]) + "\n")
if "howto" in on and s.get("verify"): o.append("## How to test\n\n" + lst(s["verify"]) + "\n")
if "contact" in on and os.environ.get("FACTORY_LAUNCHED_BY"): o.append(f"## Contact person\n\n{os.environ['FACTORY_LAUNCHED_BY']}\n")
adr = (s.get("details") or {}).get("adr") or []
if "adr" in on and adr: o.append("## ADR\n\n" + lst(adr) + "\n")
if "followups" in on and r.get("followups"): o.append("## Follow-ups\n\n" + lst(r["followups"]) + "\n")
if "details" in on:
    kind = s.get("kind") or r.get("kind") or "?"
    o.append(f"<details><summary>Run details</summary>\n\nRun: {os.environ.get('FACTORY_RUN_URL', 'local')} · Kind: {kind}"
             f" ({'default' if s.get('kind_source') == 'default' else 'from spec' if s.get('kind') else 'chosen by the agent'}) · Contract files: {', '.join(r.get('contract_changes') or []) or 'none'}\n\n</details>")
print("\n".join(o))
PY
}

# ---------------------------------------------------------------- self-test (no network)

self_test() {
  local rc=0 t calls c f m="mer""ge"      # split so the fixtures don't trip the self-grep
  calls="curl -X PUT https://api.github.com/repos/acme/app/pulls/12/$m
curl -X PUT \"https://gitlab.example.com/api/v4/projects/acme%2Fapp/${m}_requests/7/$m\"
gh pr $m 12 --squash
glab mr $m 7"
  c=$(printf '%s\n' "$calls" | grep -cE "$NEVER_MERGE_RE" || true)
  [ "$c" -eq 4 ] && echo "ok   never-merge regex catches the merge calls" || { echo "FAIL never-merge regex caught $c of 4"; rc=1; }
  c=$(printf '%s\n' '/projects/1/merge_requests?state=opened' '/merge_requests/7/notes' 'git merge --no-edit origin/main' | grep -cE "$NEVER_MERGE_RE" || true)
  [ "$c" -eq 0 ] && echo "ok   never-merge regex ignores MR listing, notes, git merge" || { echo "FAIL false positives: $c"; rc=1; }
  for f in "$R/deliver.sh" "$R/rework-collect.sh"; do
    [ -f "$f" ] || continue
    if grep -nE "$NEVER_MERGE_RE" "$f"; then echo "FAIL merge call in $f"; rc=1
    else echo "ok   no merge call in $(basename "$f")"; fi
  done
  t=$(mktemp -d)
  ( cd "$t" && git init -q && git config user.email t@t && git config user.name t && echo a >a && git add a && git commit -qm i ) >/dev/null
  FACTORY_WS="$t"
  printf 'k = "glpat-%s"\n' "AbCdEfGhIjKlMnOpQrSt12" >"$t/conf.py"
  mkdir -p "$t/pkg/__pycache__"; printf '\0\1\2' >"$t/pkg/__pycache__/m.cpython-312.pyc"
  mkdir -p "$t/.factory"; echo x >"$t/.factory/result.yaml"
  stage_repo . || true
  c=$(scan_staged . || true)
  printf '%s\n' "$c" | grep -q 'secret' && echo "ok   scan blocks a 26-char glpat- token" || { echo "FAIL token"; rc=1; }
  printf '%s\n' "$c" | grep -q '__pycache__' && echo "ok   scan blocks __pycache__/*.pyc" || { echo "FAIL pyc"; rc=1; }
  printf '%s\n' "$c" | grep -q 'AbCdEf' && { echo "FAIL hit not redacted"; rc=1; }
  git -C "$t" diff --cached --name-only | grep -q '^\.factory/' && { echo "FAIL .factory staged"; rc=1; } || echo "ok   .factory/ not staged"
  rm -rf "$t"
  bash "$R/lib/subject.sh" --self-test >/dev/null && echo "ok   subject self-test" || { echo "FAIL subject"; rc=1; }

  # full runs: eval mode is skipped; a forge API failure is recorded as infra
  local sd="" d
  for d in "$R/../schema" "$R/.."; do [ -f "$d/result-file.schema.yaml" ] && { sd="$d"; break; }; done
  if [ -n "$sd" ] && [ -f "$R/lib/record.sh" ] && python3 -c 'import yaml' 2>/dev/null; then
    t=$(mktemp -d); mkdir -p "$t/home/schema"; cp "$sd/result-file.schema.yaml" "$t/home/schema/"
    git init -q --bare "$t/origin.git"
    ( cd "$t" && git init -q -b main ws && cd ws && git config user.email t@t && git config user.name t \
      && echo a >a.txt && git add . && git commit -qm i && git remote add origin "$t/origin.git" \
      && git push -q origin main && echo .factory >>.git/info/exclude && echo b >a.txt ) >/dev/null 2>&1
    mkdir -p "$t/ws/.factory"; cp "$sd/result-file.example.yaml" "$t/ws/.factory/result.yaml"
    echo eval >"$t/ws/.factory/mode"
    FACTORY_HOME="$t/home" FACTORY_WS="$t/ws" TICKET=T-1 bash "$0" >/dev/null 2>&1 || true
    grep -q '"status": "skipped"' "$t/ws/.factory/stages/deliver.json" 2>/dev/null \
      && echo "ok   eval mode: deliver skipped (recorded)" || { echo "FAIL eval mode"; rc=1; }
    echo real >"$t/ws/.factory/mode"; rm -f "$t/ws/.factory/stages/deliver.json"
    FACTORY_HOME="$t/home" FACTORY_WS="$t/ws" TICKET=T-1 GIT_BOT_TOKEN=dummy FORGE_API=http://127.0.0.1:9 \
      BOT_NAME=bot BOT_EMAIL=bot@localhost bash "$0" >"$t/out" 2>&1 || true
    grep -q '"reason": "infra: forge API' "$t/ws/.factory/stages/deliver.json" 2>/dev/null \
      && echo "ok   forge API failure recorded as infra" || { echo "FAIL forge API failure"; tail -5 "$t/out"; rc=1; }
    rm -rf "$t"
  else
    echo "skip full-run checks (needs schema, lib/record.sh and PyYAML)"
  fi
  return $rc
}

for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    --self-test) self_test; exit $? ;;
    *) echo "unknown option $a" >&2; exit 2 ;;
  esac
done

# ---------------------------------------------------------------- main
# shellcheck source=lib/record.sh
. "$R/lib/record.sh"
TICKET="${TICKET:?set TICKET}"
record_trap deliver            # records passed/failed on exit; finish() sets status and reason
finish() { REC_STATUS="$1"; REC_REASON="${2:-}"; if [ "$1" = passed ] || [ "$1" = skipped ]; then exit 0; fi; exit 1; }
forge_fail() { finish failed "infra: forge API $(cat "$F/forge-api-error" 2>/dev/null)"; }
rm -f "$F/forge-api-error"

# .factory/mode (prepare): real | dry-run | eval | rework. Eval runs never deliver.
case "$(cat "$F/mode" 2>/dev/null || echo real)" in
  eval) echo "deliver: eval run, nothing delivered"; finish skipped "eval mode" ;;
  dry-run) DRY=1 ;;
  rework) MODE=rework ;;
esac

# 0. result file valid; status policy
if ! check_result; then finish failed "result.yaml invalid (see .factory/evidence/result.log)"; fi
status=$(yget "$F/result.yaml" status); draft="$PR_STATE"
if [ "$status" = blocked ]; then
  [ "$BLOCKED_POLICY" = draft ] || finish blocked "agent blocked: $(yget "$F/result.yaml" blocked_reason)"
  draft=draft
fi
# review.sh exits 0 with verdict fail only when REVIEW_ON_BLOCKED=draft: open a draft
[ "$(yget "$F/review.yaml" verdict)" = fail ] && draft=draft

# 1. stage changes; 2. scan everything before any push
repos=""; hits=0
for r in $(factory_repos); do
  if stage_repo "$r"; then repos="$repos $r"; scan_staged "$r" >&2 || hits=1; fi
done
if [ "$hits" = 1 ]; then
  for r in $repos; do git -C "$FACTORY_WS/$r" reset -q; done
  finish failed secret-scan
fi
[ -z "$repos" ] && { echo "deliver: no changes"; finish skipped "no changes"; }
multi=""; [ "$(factory_repos | grep -c .)" -gt 1 ] && multi=multi

# 3. branch name, same in every repo
kind=$(yget "$F/spec.yaml" kind); [ -n "$kind" ] || kind=$(yget "$F/result.yaml" kind)
type=$(commit_type "$kind")
summary=$(yget "$F/result.yaml" summary)
plain=$(commit_subject x "" "$summary" 200); plain="${plain#x: }"
slug=$(branch_slug "$plain" 40)
branch=$(printf '%s' "$BRANCH_FORMAT" | sed -e "s#{type}#$type#g" -e "s#{ticket}#$TICKET#g" -e "s#{slug}#$slug#g")
trailer=$(printf '%s' "$TRAILER" | sed "s#{ticket}#$TICKET#g")

body_assumptions=$(yget "$F/result.yaml" assumptions | sed 's/^/- /')
: >"$F/delivery.tsv"
for r in $repos; do
  name=$(repo_name "$r")
  b="$branch"
  [ "$MODE" = rework ] && b=$(jget "$F/rework-heads.json" "$name.branch")
  subject=$(commit_subject "$type" "$(commit_scope "$FACTORY_WS/$r" "$multi")" "$summary" 60)
  msg="$subject

$summary
${body_assumptions:+
Assumptions:
$body_assumptions
}
Run: ${FACTORY_RUN_URL:-local}
$trailer"
  # 4. commit as the bot
  if [ "$DRY" = 1 ]; then say "[dry-run] $name: commit on $b: $subject (${#subject} chars)"
  else
    [ "$MODE" = rework ] || git -C "$FACTORY_WS/$r" switch -q -c "$b"
    git -C "$FACTORY_WS/$r" -c user.name="$BOT_NAME" -c user.email="$BOT_EMAIL" commit -q -m "$msg"
  fi
  # 5. push; rework pushes rebased branches only with a lease on the recorded head
  askpass="$F/askpass.sh"   # prints the token from the env var named in FACTORY_ASKPASS_VAR
  cat >"$askpass" <<'SH'
#!/bin/sh
case "$1" in Username*) echo "${FACTORY_ASKPASS_USER:-x-access-token}" ;; *) eval "printf '%s' \"\$$FACTORY_ASKPASS_VAR\"" ;; esac
SH
  chmod 700 "$askpass"
  lease=""
  if [ "$MODE" = rework ]; then
    recorded=$(jget "$F/rework-heads.json" "$name.sha")
    [ -n "$recorded" ] || finish failed "rework: no recorded head for $name"
    lease="--force-with-lease=refs/heads/$b:$recorded"
  fi
  run env GIT_ASKPASS="$askpass" FACTORY_ASKPASS_VAR="$(bot_token_var "$name")" GIT_TERMINAL_PROMPT=0 \
    FACTORY_ASKPASS_USER="$([ "$FORGE" = gitlab ] && echo oauth2 || echo x-access-token)" \
    git -C "$FACTORY_WS/$r" push ${lease:+"$lease"} origin "HEAD:refs/heads/$b" \
    || finish failed "push failed for $name (lease rejected, or infra: network/auth)"
  rm -f "$askpass"
  printf '%s\t%s\t%s\n' "$r" "$name" "$b" >>"$F/delivery.tsv"
done

# 6. create or update PR/MRs; 7. sibling links after all exist
title_for() { commit_subject "$type" "" "$summary" 72; }
slug_of() { repo_slug "$1"; }
siblings=""
while IFS="$(printf '\t')" read -r r name b <&3; do
  slug=$(slug_of "$r"); base=$(git -C "$FACTORY_WS/$r" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##' || true); base="${base:-main}"
  desc=$(render_description "$r" "" "$base")
  [ "$DRY" = 1 ] && { echo "----- $name: description -----"; printf '%s\n' "$desc"; echo "------"; }
  if [ "$FORGE" = gitlab ]; then
    out=$(api "$r" GET "/projects/$slug/merge_requests?state=opened&source_branch=$b") || forge_fail
    existing=$(printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d[0]["iid"] if isinstance(d,list) and d else "")')
    t=$(title_for); [ "$draft" = draft ] && t="Draft: $t"
    if [ -z "$existing" ]; then
      out=$(api "$r" POST "/projects/$slug/merge_requests" "$(json_obj source_branch "$b" target_branch "$base" title "$t" description "$desc" labels "$LABEL" remove_source_branch true)") || forge_fail
    else
      out=$(api "$r" GET "/projects/$slug/merge_requests/$existing") || forge_fail
    fi
    num=$(printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("iid", 0))')
    url=$(printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("web_url", ""))')
  else
    owner="${slug%%/*}"
    out=$(api "$r" GET "/repos/$slug/pulls?state=open&head=$owner:$b") || forge_fail
    existing=$(printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d[0]["number"] if isinstance(d,list) and d else "")')
    if [ -z "$existing" ]; then
      out=$(api "$r" POST "/repos/$slug/pulls" "$(json_obj title "$(title_for)" head "$b" base "$base" body "$desc" draft "$([ "$draft" = draft ] && echo true || echo false)")") || forge_fail
      num=$(printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("number", 0))')
      api "$r" POST "/repos/$slug/issues/$num/labels" "{\"labels\": [\"$LABEL\"]}" >/dev/null || forge_fail
    else
      out=$(api "$r" GET "/repos/$slug/pulls/$existing") || forge_fail; num="$existing"
    fi
    url=$(printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("html_url", ""))')
  fi
  printf '%s\t%s\t%s\t%s\t%s\n' "$r" "$name" "$b" "$num" "$url" >>"$F/delivery.prs"
  siblings="$siblings $name: $url ·"
done 3<"$F/delivery.tsv"

order="${MERGE_ORDER:-$(cut -f2 "$F/delivery.tsv" | tr '\n' ' ')}"
while IFS="$(printf '\t')" read -r r name b num url <&3; do
  slug=$(slug_of "$r")
  sib=""
  [ -n "$multi" ] && sib="Part of a change set:${siblings%·}. Merge order: $order."
  base=$(git -C "$FACTORY_WS/$r" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##' || true); base="${base:-main}"
  desc=$(render_description "$r" "$sib" "$base")
  if [ "$MODE" = rework ]; then
    desc="$desc

## Rework $(date -u +%Y-%m-%d)

$(python3 -c 'import json,sys,yaml
r=yaml.safe_load(open(sys.argv[1])) or {}
for x in r.get("review_responses") or []: print("- %s: %s" % (x["status"], x["reply"].strip()))' "$F/result.yaml")"
  fi
  if [ "$FORGE" = gitlab ]; then api "$r" PUT "/projects/$slug/merge_requests/$num" "$(json_obj description "$desc")" >/dev/null || forge_fail
  else api "$r" PATCH "/repos/$slug/pulls/$num" "$(json_obj body "$desc")" >/dev/null || forge_fail; fi

  # 8. rework: one reply per thread of this repo; resolve only if configured
  if [ "$MODE" = rework ] && [ -f "$F/threads.json" ]; then
    python3 - "$F/threads.json" "$F/result.yaml" "$name" <<'PY' | while IFS="$(printf '\t')" read -r thread reply; do
import json, sys, yaml
t = json.load(open(sys.argv[1])); r = yaml.safe_load(open(sys.argv[2])) or {}
replies = {str(x["thread"]): x["reply"].strip().replace("\t", " ").replace("\n", " ") for x in r.get("review_responses") or []}
for th in t.get("threads", []):
    if th.get("repo") == sys.argv[3] and str(th["thread"]) in replies:
        print(f"{th['thread']}\t{replies[str(th['thread'])]}")
PY
      if [ "$FORGE" = gitlab ]; then
        api "$r" POST "/projects/$slug/merge_requests/$num/discussions/$thread/notes" "$(json_obj body "$reply")" >/dev/null || exit 1
        if [ "$RESOLVE_THREADS" = 1 ]; then api "$r" PUT "/projects/$slug/merge_requests/$num/discussions/$thread?resolved=true" >/dev/null || exit 1; fi
      else
        api "$r" POST /graphql "$(python3 -c 'import json,sys; print(json.dumps({"query": "mutation($t:ID!,$b:String!){addPullRequestReviewThreadReply(input:{pullRequestReviewThreadId:$t,body:$b}){comment{id}}}", "variables": {"t": sys.argv[1], "b": sys.argv[2]}}))' "$thread" "$reply")" >/dev/null || exit 1
        if [ "$RESOLVE_THREADS" = 1 ]; then api "$r" POST /graphql "$(python3 -c 'import json,sys; print(json.dumps({"query": "mutation($t:ID!){resolveReviewThread(input:{threadId:$t}){thread{id}}}", "variables": {"t": sys.argv[1]}}))' "$thread")" >/dev/null || exit 1; fi
      fi
      true
    done || forge_fail
  fi
done 3<"$F/delivery.prs"

# 9. delivery record for report.sh
python3 - "$F/delivery.prs" "$FACTORY_WS" "$DRY" >"$F/delivery.json" <<'PY'
import json, subprocess, sys
out = {}
for line in open(sys.argv[1]):
    r, name, b, num, url = line.rstrip("\n").split("\t")
    sha = subprocess.run(["git", "-C", f"{sys.argv[2]}/{r}", "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    out[name] = {"branch": b, "sha": sha, "pr_url": url, "dry_run": sys.argv[3] == "1"}
print(json.dumps(out, indent=2))
PY
rm -f "$F/delivery.tsv" "$F/delivery.prs"
if [ "$DRY" = 1 ]; then for r in $repos; do git -C "$FACTORY_WS/$r" reset -q; done; fi
finish passed
