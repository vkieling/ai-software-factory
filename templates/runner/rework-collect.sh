#!/usr/bin/env bash
# Stage: rework-collect — rework mode only; the pipeline runs it after prepare.
# Owner: factory-delivery (docs/09-delivery-and-rework.md). Uses GIT_READ_TOKEN (read only).
#
# Per repo: find the open factory PR/MR for TICKET (label + branch contains the ticket key),
# require the bot as author, stop if more than one. Collect unresolved threads whose last comment
# is not the bot's, from people with reviewer rights or from bot reviewers (tagged source: bot):
#   GitHub: comment authorAssociation OWNER | MEMBER | COLLABORATOR; Bot authors via __typename
#   GitLab: project member access_level >= MIN_ACCESS_LEVEL (30 = Developer), /members/all
# Writes .factory/threads.json {"threads": [{repo, pr, thread, source, path, line, comments}]}
# and .factory/rework-heads.json {"<repo>": {branch, sha, pr}}, then updates each branch
# locally: rebase onto the default branch if every commit since the merge base is the bot's,
# else merge the default branch. No push here; deliver.sh pushes with a lease on the heads.
#
#   rework-collect.sh                 live (FORGE, FORGE_API, BOT_NAME, LABEL, TICKET from env)
#   rework-collect.sh --self-test     filters the built-in fixture threads, no network
# Exit 0 also for "nothing to do" (no threads, no launcher notes): then .factory/nothing-to-do exists.
set -euo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/checks.sh
. "$R/lib/checks.sh"          # factory_repos, redact

FORGE="${FORGE:-github}"
FORGE_API="${FORGE_API:-https://api.github.com}"
BOT_NAME="${BOT_NAME:-example-factory-bot}"
LABEL="${LABEL:-ai-factory}"
BOT_REVIEWERS="${BOT_REVIEWERS:-}"          # extra bot reviewer logins, e.g. "coderabbitai gitlab-duo"
MIN_ACCESS_LEVEL="${MIN_ACCESS_LEVEL:-30}"
F="$FACTORY_WS/.factory"

# filter <forge> <repo> <ticket> <prs.json> <threads.json> <members.json>: append to threads.json
# and rework-heads.json in $F. GitHub: prs.json is the GraphQL answer (threads inside).
# GitLab: prs.json = MR list, threads.json = discussions of the MR, members.json = /members/all.
filter() {
  BOT_NAME="$BOT_NAME" LABEL="$LABEL" BOT_REVIEWERS="$BOT_REVIEWERS" MIN_ACCESS_LEVEL="$MIN_ACCESS_LEVEL" \
  python3 - "$@" "$F" <<'PY'
import json, os, re, sys
forge, repo, ticket, prs_p, thr_p, mem_p, F = sys.argv[1:8]
bot = os.environ["BOT_NAME"]; bots = set(os.environ["BOT_REVIEWERS"].split())
key = re.compile(r"(^|/)" + re.escape(ticket) + r"(-|$)")
load = lambda p: json.load(open(p)) if p != "-" and os.path.exists(p) else None
out_p, heads_p = os.path.join(F, "threads.json"), os.path.join(F, "rework-heads.json")
out = load(out_p) or {"threads": []}; heads = load(heads_p) or {}
found = []
if forge == "github":
    nodes = load(prs_p)["data"]["repository"]["pullRequests"]["nodes"]
    prs = [p for p in nodes if key.search(p["headRefName"])]
    if len(prs) > 1: sys.exit(f"{repo}: more than one open factory PR for {ticket}")
    for p in prs:
        if p["author"]["login"] != bot: sys.exit(f"{repo}: PR #{p['number']} is not authored by {bot}")
        heads[repo] = {"branch": p["headRefName"], "sha": p["headRefOid"], "pr": p["number"]}
        for t in p["reviewThreads"]["nodes"]:
            c = t["comments"]["nodes"]
            if t["isResolved"] or not c or c[-1]["author"]["login"] == bot: continue
            first = c[0]
            is_bot = first["author"].get("__typename") == "Bot" or first["author"]["login"] in bots
            if not is_bot and first.get("authorAssociation") not in ("OWNER", "MEMBER", "COLLABORATOR"): continue
            found.append({"repo": repo, "pr": p["number"], "thread": t["id"], "source": "bot" if is_bot else "human",
                          "path": t.get("path"), "line": t.get("line"),
                          "comments": [{"author": x["author"]["login"], "body": x["body"]} for x in c]})
else:
    mrs = [m for m in load(prs_p) if key.search(m["source_branch"]) and os.environ["LABEL"] in m.get("labels", [])]
    if len(mrs) > 1: sys.exit(f"{repo}: more than one open factory MR for {ticket}")
    levels = {m["username"]: m.get("access_level", 0) for m in (load(mem_p) or [])}
    for m in mrs:
        if m["author"]["username"] != bot: sys.exit(f"{repo}: MR !{m['iid']} is not authored by {bot}")
        heads[repo] = {"branch": m["source_branch"], "sha": m["sha"], "pr": m["iid"]}
        for d in load(thr_p) or []:
            n = [x for x in d["notes"] if not x.get("system")]
            if not n or not n[0].get("resolvable") or n[0].get("resolved") or n[-1]["author"]["username"] == bot: continue
            who = n[0]["author"]["username"]
            is_bot = who in bots or n[0]["author"].get("bot") is True
            if not is_bot and levels.get(who, 0) < int(os.environ["MIN_ACCESS_LEVEL"]): continue
            pos = n[0].get("position") or {}
            found.append({"repo": repo, "pr": m["iid"], "thread": d["id"], "source": "bot" if is_bot else "human",
                          "path": pos.get("new_path"), "line": pos.get("new_line"),
                          "comments": [{"author": x["author"]["username"], "body": x["body"]} for x in n]})
out["threads"] += found
json.dump(out, open(out_p, "w"), indent=2); json.dump(heads, open(heads_p, "w"), indent=2)
print(f"{repo}: {len(found)} thread(s)")
PY
}

get() {  # get <path> [graphql-json]: GET (or GraphQL POST) with GIT_READ_TOKEN, token off argv
  if [ "$FORGE" = gitlab ]; then printf 'header = "PRIVATE-TOKEN: %s"\n' "${GIT_READ_TOKEN:?}"
  else printf 'header = "Authorization: Bearer %s"\n' "${GIT_READ_TOKEN:?}"; fi \
    | curl -fsS --config - "$FORGE_API$1" ${2:+--data "$2"} 2> >(redact >&2)
}

update_branch() {  # update_branch <repo-dir> <branch>: local only
  local d="$FACTORY_WS/$1" b="$2" def others
  def=$(git -C "$d" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##' || true); def="${def:-main}"
  git -C "$d" fetch -q origin "$b" "$def"
  git -C "$d" switch -q -C "$b" "origin/$b"
  others=$(git -C "$d" log --format='%an' "origin/$def..HEAD" | grep -vxF "$BOT_NAME" || true)
  if [ -z "$others" ]; then git -C "$d" rebase -q "origin/$def"
  else git -C "$d" merge -q --no-edit "origin/$def"; fi     # people pushed: never rewrite their commits
}

self_test() {
  local t rc=0
  t=$(mktemp -d); F="$t"; BOT_NAME=example-factory-bot     # the fixtures' bot login
  cat >"$t/gh.json" <<'JSON'
{"data": {"repository": {"pullRequests": {"nodes": [
 {"number": 7, "headRefName": "fix/ORD-12-handle-empty-input", "headRefOid": "abc123", "author": {"login": "example-factory-bot"},
  "reviewThreads": {"nodes": [
   {"id": "T_keep_member", "isResolved": false, "path": "a.py", "line": 3, "comments": {"nodes": [
     {"author": {"login": "alice", "__typename": "User"}, "authorAssociation": "MEMBER", "body": "Rename this"}]}},
   {"id": "T_resolved", "isResolved": true, "path": "a.py", "line": 4, "comments": {"nodes": [
     {"author": {"login": "alice", "__typename": "User"}, "authorAssociation": "MEMBER", "body": "done"}]}},
   {"id": "T_bot_answered", "isResolved": false, "path": "a.py", "line": 5, "comments": {"nodes": [
     {"author": {"login": "bob", "__typename": "User"}, "authorAssociation": "COLLABORATOR", "body": "Why?"},
     {"author": {"login": "example-factory-bot", "__typename": "User"}, "authorAssociation": "NONE", "body": "Because"}]}},
   {"id": "T_keep_botreviewer", "isResolved": false, "path": "b.py", "line": 9, "comments": {"nodes": [
     {"author": {"login": "coderabbitai", "__typename": "Bot"}, "authorAssociation": "NONE", "body": "Possible None"}]}},
   {"id": "T_outsider", "isResolved": false, "path": "b.py", "line": 1, "comments": {"nodes": [
     {"author": {"login": "drive-by", "__typename": "User"}, "authorAssociation": "NONE", "body": "Do X instead"}]}}]}},
 {"number": 8, "headRefName": "feat/ORD-99-other", "headRefOid": "def", "author": {"login": "example-factory-bot"}, "reviewThreads": {"nodes": []}}]}}}}
JSON
  cat >"$t/gl-mrs.json" <<'JSON'
[{"iid": 3, "source_branch": "feat/ORD-12-paging", "sha": "f00", "labels": ["ai-factory"], "author": {"username": "example-factory-bot"}}]
JSON
  cat >"$t/gl-disc.json" <<'JSON'
[{"id": "d_keep_dev", "notes": [{"system": false, "resolvable": true, "resolved": false, "author": {"username": "carol"}, "body": "Add a test", "position": {"new_path": "c.py", "new_line": 2}}]},
 {"id": "d_reporter", "notes": [{"system": false, "resolvable": true, "resolved": false, "author": {"username": "rita"}, "body": "Nit"}]},
 {"id": "d_system", "notes": [{"system": true, "author": {"username": "carol"}, "body": "changed the description"}]},
 {"id": "d_resolved", "notes": [{"system": false, "resolvable": true, "resolved": true, "author": {"username": "carol"}, "body": "ok"}]}]
JSON
  echo '[{"username": "carol", "access_level": 30}, {"username": "rita", "access_level": 20}]' >"$t/gl-mem.json"
  filter github api ORD-12 "$t/gh.json" - - >/dev/null || rc=1
  filter gitlab client ORD-12 "$t/gl-mrs.json" "$t/gl-disc.json" "$t/gl-mem.json" >/dev/null || rc=1
  got=$(python3 -c 'import json,sys; print(" ".join("%s:%s" % (x["thread"], x["source"]) for x in json.load(open(sys.argv[1]))["threads"]))' "$t/threads.json")
  want="T_keep_member:human T_keep_botreviewer:bot d_keep_dev:human"
  [ "$got" = "$want" ] && echo "ok   threads filtered: $got" || { echo "FAIL threads: got '$got' want '$want'"; rc=1; }
  grep -q '"sha": "abc123"' "$t/rework-heads.json" && echo "ok   heads recorded" || { echo "FAIL heads"; rc=1; }
  sed 's/"login": "example-factory-bot"}, "reviewThreads": {"nodes": \[\]}/"login": "someone"}, "reviewThreads": {"nodes": []}/' "$t/gh.json" >"$t/gh2.json"
  filter github api ORD-99 "$t/gh2.json" - - >/dev/null 2>&1 && { echo "FAIL non-bot author accepted"; rc=1; } || echo "ok   PR not by the bot -> stop"
  rm -rf "$t"; return $rc
}

[ "${1:-}" = --self-test ] && { self_test; exit $?; }

# ---------------------------------------------------------------- main
# shellcheck source=lib/record.sh
. "$R/lib/record.sh"
TICKET="${TICKET:?set TICKET}"
record_start rework-collect
trap 'rc=$?; record_end rework-collect "$([ $rc -eq 0 ] && echo passed || echo failed)"' EXIT
mkdir -p "$F"; rm -f "$F/threads.json" "$F/rework-heads.json" "$F/nothing-to-do"
tmp=$(mktemp -d)
for r in $(factory_repos); do
  name=$(basename "$(cd "$FACTORY_WS/$r" && pwd)")
  path=$(git -C "$FACTORY_WS/$r" remote get-url origin | sed -E 's#^[a-z+]+://[^/]+/##; s#^[^@]+@[^:]+:##; s#\.git$##')
  if [ "$FORGE" = gitlab ]; then
    id=$(printf '%s' "$path" | sed 's#/#%2F#g')
    get "/projects/$id/merge_requests?state=opened&labels=$LABEL&per_page=100" >"$tmp/mrs.json"
    iid=$(python3 -c 'import json,re,sys; m=[x for x in json.load(open(sys.argv[1])) if re.search(r"(^|/)"+re.escape(sys.argv[2])+r"(-|$)", x["source_branch"])]; print(m[0]["iid"] if len(m)==1 else "")' "$tmp/mrs.json" "$TICKET")
    : >"$tmp/disc.json"; echo '[]' >"$tmp/mem.json"
    if [ -n "$iid" ]; then
      get "/projects/$id/merge_requests/$iid/discussions?per_page=100" >"$tmp/disc.json"
      get "/projects/$id/members/all?per_page=100" >"$tmp/mem.json"
    fi
    filter gitlab "$name" "$TICKET" "$tmp/mrs.json" "$tmp/disc.json" "$tmp/mem.json"
  else
    q='query($o:String!,$n:String!,$l:String!){repository(owner:$o,name:$n){pullRequests(states:OPEN,first:50,labels:[$l]){nodes{number headRefName headRefOid author{login} reviewThreads(first:100){nodes{id isResolved path line comments(first:50){nodes{author{login __typename} authorAssociation body}}}}}}}}'
    get /graphql "$(python3 -c 'import json,sys; print(json.dumps({"query": sys.argv[1], "variables": {"o": sys.argv[2].split("/")[0], "n": sys.argv[2].split("/")[1], "l": sys.argv[3]}}))' "$q" "$path" "$LABEL")" >"$tmp/gh.json"
    filter github "$name" "$TICKET" "$tmp/gh.json" - -
  fi
done
rm -rf "$tmp"
n=$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["threads"]))' "$F/threads.json" 2>/dev/null || echo 0)
if [ "$n" -eq 0 ] && [ ! -s "$F/launcher-notes.md" ]; then
  echo "rework-collect: nothing to do"; touch "$F/nothing-to-do"; exit 0
fi
for r in $(factory_repos); do
  name=$(basename "$(cd "$FACTORY_WS/$r" && pwd)")
  b=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2], {}).get("branch", ""))' "$F/rework-heads.json" "$name")
  [ -n "$b" ] && update_branch "$r" "$b"
done
echo "rework-collect: $n thread(s)"
