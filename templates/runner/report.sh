#!/usr/bin/env bash
# Stage: report — runs ALWAYS (if: always() / when: always / trap in the local loop).
# Owner: factory-observability (docs/10-observability.md).
#
#   report.sh                 merge .factory/* into .factory/run.json (run-record/v1), classify,
#                             copy to the store, print one line
#   report.sh --self-test     three fixture runs (delivered, product failure, input failure) + redaction
#
# Inputs (all optional; a missing stage is omitted, never a placeholder):
#   .factory/stages/<stage>.json    lib/record.sh            .factory/delivery.json   deliver.sh
#   .factory/review.yaml            review.sh                .factory/evidence/review-rounds.json
#   .factory/result.yaml, spec.yaml agent, intake            .factory/base-check.json gates (fixloop)
#   .factory/sessions/<agent>-<n>.json  lib/agent.sh: {agent, model, started, ended,
#                                   tokens: {input, output, cache_read}, cost_usd: number|null}.
#                                   cost_usd null -> estimated from config/prices.yaml:
#                                     <provider/model>: {input: <USD per 1M>, output: ..., cache_read: ...}
#   .factory/mode                   real | dry-run | eval | rework (prepare). dry-run and eval runs
#                                   get outcome "dry-run" / "eval" and never count as agent failures.
#   .factory/eval-score.json        eval-score.sh (eval mode)
# Classifier order: input -> infra (config/infra-patterns.txt) -> product (base-check.json says
# the failing check fails on base) -> agent.
# Store: FACTORY_RECORDS (local dir, default <factory>/records, git-ignored). Hosted runners are
# ephemeral: the pipeline uploads .factory/run.json + logs as artifacts, and RECORDS_UPLOAD_CMD
# (e.g. 'aws s3 cp --recursive {dir} s3://bucket/records/{month}/{id}/' or a collector POST)
# copies the record to durable storage.
set -uo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
FACTORY_HOME="${FACTORY_HOME:-$(cd "$R/.." && pwd)}"
# shellcheck source=/dev/null
[ -f "$R/lib/redact.sh" ] && . "$R/lib/redact.sh"
command -v redact >/dev/null 2>&1 || redact() { cat; }

build_record() {  # build_record <.factory dir> <infra-patterns file> <prices.yaml>
  python3 - "$1" "$2" "$3" <<'PY'
import glob, hashlib, json, os, re, sys
F, pat_file, prices_file = sys.argv[1:4]
try:
    import yaml
    def y(p):
        try: return yaml.safe_load(open(p)) or {}
        except Exception: return None
except ImportError:
    y = lambda p: None
def j(p):
    try: return json.load(open(p))
    except Exception: return None
P = lambda *a: os.path.join(F, *a)
order = ["intake", "prepare", "rework-collect", "implement", "build", "verify", "test", "review", "deliver"]
stages = sorted([s for s in (j(p) for p in glob.glob(P("stages", "*.json"))) if s],
                key=lambda s: order.index(s["stage"]) if s.get("stage") in order else 99)
result, spec, review = y(P("result.yaml")) if os.path.exists(P("result.yaml")) else None, \
    y(P("spec.yaml")) if os.path.exists(P("spec.yaml")) else None, y(P("review.yaml")) if os.path.exists(P("review.yaml")) else None
delivery, base_check, ev = j(P("delivery.json")), j(P("base-check.json")), j(P("eval-score.json"))
env = os.environ.get
rec = {"schema": "run-record/v1",
       "run": {"id": env("FACTORY_RUN_ID") or "local-" + str(int(os.path.getmtime(F))), "url": env("FACTORY_RUN_URL", ""),
               "mode": (open(P("mode")).read().strip() if os.path.exists(P("mode")) else "") or env("FACTORY_MODE") or "real",
               "task_type": str((spec or {}).get("kind") or (result or {}).get("kind") or ""),
               "launched_by": env("FACTORY_LAUNCHED_BY", ""), "source": env("TICKET", ""),
               "queued_s": int(env("FACTORY_QUEUED_S", "0") or 0)}}
if os.path.exists(P("spec.yaml")):
    rec["spec"] = {"path": ".factory/spec.yaml", "sha256": hashlib.sha256(open(P("spec.yaml"), "rb").read()).hexdigest()}
if base_check: rec["base"] = base_check.get("base")
rec["stages"] = [{k: s.get(k) for k in ("stage", "status", "started_at", "duration_s", "attempts", "fix_rounds", "reason") if k in s} for s in stages]
sessions = [s for s in (j(p) for p in sorted(glob.glob(P("sessions", "*.json")))) if s]
if sessions:
    prices = y(prices_file) if os.path.exists(prices_file) else None
    total, sources = 0.0, set()
    for s in sessions:
        t = s.get("tokens") or {}
        if isinstance(s.get("cost_usd"), (int, float)):
            s["cost_source"] = "runtime"
        elif prices and s.get("model") in prices:
            p = prices[s["model"]]
            s["cost_usd"] = round(sum((t.get(k) or 0) * (p.get(k) or 0) for k in ("input", "output", "cache_read")) / 1e6, 4)
            s["cost_source"] = "estimated"
        else:
            s["cost_source"] = "unknown"
        sources.add(s["cost_source"])
        total += s["cost_usd"] or 0
    rec["sessions"] = sessions
    rec["cost"] = {"usd": round(total, 4), "source": sources.pop() if len(sources) == 1 else "mixed"}
if review:
    f = review.get("findings") or []
    rr = j(P("evidence", "review-rounds.json")) or {}
    rec["review"] = {"verdict": review.get("verdict"), "rounds": rr.get("rounds", 0),
                     "findings": {s: sum(1 for x in f if x.get("severity") == s) for s in ("critical", "high", "medium", "low")}}
if delivery: rec["delivery"] = delivery
if ev: rec["eval"] = ev
bad = next((s for s in stages if s.get("status") in ("failed", "blocked")), None)
if rec["run"]["mode"] in ("eval", "dry-run"):
    rec["outcome"] = rec["run"]["mode"]          # never counted as delivered or as an agent failure
elif not bad and delivery and stages:
    rec["outcome"] = "delivered"
elif not bad and stages and all(s.get("status") in ("passed", "skipped") for s in stages):
    rec["outcome"] = "skipped"                   # e.g. rework with nothing to do, no changes
else:
    rec["outcome"] = "blocked" if bad and bad["status"] == "blocked" else "failed"
if bad or rec["outcome"] in ("failed", "blocked"):
    pats = [l.strip().lower() for l in open(pat_file) if l.strip() and not l.startswith("#")] if os.path.exists(pat_file) else []
    logs = sorted(glob.glob(P("logs", "*.log")) + glob.glob(P("evidence", "*.log")))
    hit = next(((p, x) for p in logs for x in pats if x in open(p, errors="replace").read().lower()), None)
    reason = (bad or {}).get("reason", "") or ""
    failing = re.search(r"(?:product: |infra: |^)([\w.-]+) (?:fails|still failing)", reason)
    bc = (base_check or {}).get("checks", {})
    if (bad and bad["stage"] == "intake") or (result or {}).get("status") == "blocked":
        cat = ("input", f"intake: {reason}" if bad and bad["stage"] == "intake" else f"agent blocked: {(result or {}).get('blocked_reason')}", ".factory/result.yaml")
    elif reason.startswith("infra") or hit:
        cat = ("infra", f"infra pattern '{hit[1]}'" if hit else reason, hit[0].replace(F, ".factory") if hit else "")
    elif any(v.get("fails_on_base") for k, v in bc.items() if not failing or k == failing.group(1)):
        cat = ("product", "failing check also fails on base", ".factory/base-check.json")
    elif not stages:
        cat = ("infra", "no stage records: the run died before any stage finished", "")
    else:
        cat = ("agent", f"{(bad or {}).get('stage', 'deliver')}: {reason or 'no delivery'}", ".factory/base-check.json" if base_check else "no base check")
    # excerpt from the failing stage: the failing check's evidence log, else the stage's logs
    cands = []
    if failing: cands.append(P("evidence", failing.group(1) + ".log"))
    if bad:
        cands += sorted(glob.glob(P("evidence", bad["stage"] + "*.log")) + glob.glob(P("logs", bad["stage"] + "*.log"))
                        + glob.glob(P("logs", "agent-*" + bad["stage"] + "*.log")), key=os.path.getmtime, reverse=True)
    cands += logs[::-1]
    excerpt = ""
    for p in cands:
        if not os.path.exists(p): continue
        lines = [l for l in open(p, errors="replace").read().splitlines() if re.search(r"error|fail|refused|no space|missing", l, re.I)]
        if lines: excerpt = "\n".join(lines[-5:]); break
    rec["failure"] = {"category": cat[0], "reason": cat[1], "evidence": cat[2], "log_excerpt": excerpt,
                      "counted": rec["outcome"] not in ("eval", "dry-run")}   # eval/dry-run: diagnosis only
print(json.dumps(rec, indent=2))
PY
}

report() {  # report <workspace>
  local F="$1/.factory" store id month dir pat
  store="${FACTORY_RECORDS:-$FACTORY_HOME/records}"
  pat="$FACTORY_HOME/config/infra-patterns.txt"
  if [ ! -f "$pat" ]; then
    pat=$(mktemp)
    printf '%s\n' 'factory: missing tool' 'command not found' 'no space left' 'connection refused' \
      'connection reset' 'could not resolve host' 'runner lost' 'failed to start' 'timed out' >"$pat"
  fi
  mkdir -p "$F"
  build_record "$F" "$pat" "$FACTORY_HOME/config/prices.yaml" | redact >"$F/run.json" || { echo "report: could not build run.json" >&2; return 0; }
  id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["run"]["id"])' "$F/run.json")
  month=$(date -u +%Y-%m); dir="$store/$month/$id"
  mkdir -p "$dir"; cp "$F/run.json" "$dir/"
  for l in "$F"/logs/*.log "$F"/evidence/*.log; do [ -f "$l" ] && redact <"$l" >"$dir/$(basename "$l")"; done
  if [ -n "${RECORDS_UPLOAD_CMD:-}" ]; then
    sh -c "$(printf '%s' "$RECORDS_UPLOAD_CMD" | sed -e "s#{dir}#$dir#g" -e "s#{month}#$month#g" -e "s#{id}#$id#g")" 2>&1 | redact || echo "report: upload failed (record kept in $dir)" >&2
  fi
  # Retention for a local store (answers: observability.retention_*): logs 30 d, records 365 d.
  find "$store" -name '*.log' -mtime +"${RETENTION_LOGS_DAYS:-30}" -delete 2>/dev/null || true
  find "$store" -name 'run.json' -mtime +"${RETENTION_RECORDS_DAYS:-365}" -delete 2>/dev/null || true
  python3 - "$F/run.json" <<'PY' | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
import json, sys
r = json.load(open(sys.argv[1])); f = r.get("failure") or {}
print(f"run {r['run']['id']}: {r['outcome']}" + (f" ({f['category']}: {f['reason']})" if f else "")
      + (f", cost ${r['cost']['usd']} ({r['cost']['source']})" if r.get("cost") else ""))
PY
  rm -f "$F/owner"     # release the workspace (owner marker written by prepare)
}

self_test() {
  local t rc=0 c
  t=$(mktemp -d); export FACTORY_RECORDS="$t/store" FACTORY_HOME="$t/home"
  mkdir -p "$t/home/config"
  printf 'anthropic/model-a: {input: 3.0, output: 15.0, cache_read: 0.3}\n' >"$t/home/config/prices.yaml"
  mk() { mkdir -p "$t/$1/.factory/stages" "$t/$1/.factory/logs" "$t/$1/.factory/evidence"; }
  st() { printf '{"stage": "%s", "status": "%s", "duration_s": 5, "attempts": 1, "fix_rounds": 0, "reason": "%s"}\n' "$2" "$3" "${4:-}" >"$t/$1/.factory/stages/$2.json"; }
  mk ok; st ok build passed; st ok deliver passed
  echo '{"app": {"branch": "fix/X-1-a", "sha": "abc", "pr_url": "https://example/pr/1"}}' >"$t/ok/.factory/delivery.json"
  mk prod; st prod build failed "product: unit fails on base"
  echo '{"base": "abc", "checks": {"unit": {"fails_on_base": true}}}' >"$t/prod/.factory/base-check.json"
  printf 'E   AssertionError\ntoken ghp_%s leaked\n' abcdefghijklmnopqrstuvwxyz0123456789 >"$t/prod/.factory/evidence/unit.log"
  printf 'build ok\n' >"$t/prod/.factory/logs/implement.log"
  mk input; st input intake failed "no factory: v1 block"
  mkdir -p "$t/ok/.factory/sessions"; echo "run_id=ok" >"$t/ok/.factory/owner"
  echo '{"agent": "factory", "model": "x/y", "tokens": {"input": 1000, "output": 10}, "cost_usd": 0.5}' >"$t/ok/.factory/sessions/factory-1.json"
  echo '{"agent": "factory-review", "model": "anthropic/model-a", "tokens": {"input": 1000000, "output": 100000, "cache_read": 0}, "cost_usd": null}' >"$t/ok/.factory/sessions/factory-review-1.json"
  mk ev; st ev build failed "unit still failing after 2 fix rounds"; echo eval >"$t/ev/.factory/mode"
  for c in ok:null prod:product input:input ev:agent; do
    FACTORY_RUN_ID="${c%%:*}" report "$t/${c%%:*}" >/dev/null
    got=$(python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); print((r.get("failure") or {}).get("category") or "null", r["schema"])' "$t/${c%%:*}/.factory/run.json")
    [ "$got" = "${c##*:} run-record/v1" ] && echo "ok   ${c%%:*}: category ${c##*:}" || { echo "FAIL ${c%%:*}: $got"; rc=1; }
  done
  c=$(python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); print(r["cost"]["usd"], r["cost"]["source"])' "$t/ok/.factory/run.json")
  [ "$c" = "5.0 mixed" ] && echo "ok   cost: runtime 0.5 + estimated 4.5 from prices.yaml" || { echo "FAIL cost: $c"; rc=1; }
  [ -e "$t/ok/.factory/owner" ] && { echo "FAIL owner marker kept"; rc=1; } || echo "ok   owner marker removed"
  c=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["outcome"])' "$t/ev/.factory/run.json")
  [ "$c" = eval ] && echo "ok   eval run: outcome eval, not an agent failure" || { echo "FAIL eval outcome $c"; rc=1; }
  python3 -c 'import json,sys; sys.exit("AssertionError" not in json.load(open(sys.argv[1]))["failure"]["log_excerpt"])' "$t/prod/.factory/run.json" \
    && echo "ok   excerpt from the failing check's log" || { echo "FAIL excerpt"; rc=1; }
  if [ -f "$R/lib/redact.sh" ]; then
    grep -rq 'ghp_abc' "$t/store" && { echo "FAIL token in stored copy"; rc=1; } || echo "ok   stored log redacted"
  else echo "skip redaction check (lib/redact.sh not present)"; fi
  rm -rf "$t"; return $rc
}

[ "${1:-}" = --self-test ] && { self_test; exit $?; }
report "${FACTORY_WS:-$PWD}"
exit 0
