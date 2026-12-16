#!/usr/bin/env python3
"""Static HTML report from factory run records (run-record/v1). Owner: factory-observability.

    render-report.py <records-dir> [-o report.html] [--weeks 12]
    render-report.py --self-test

Reads every run.json under <records-dir> (report.sh stores <records>/<yyyy-mm>/<run-id>/run.json).
Shows weekly metrics and the run list with the failure reason in each row.
- Counted runs: mode real or rework. dry-run and eval runs are listed but never counted.
- Raw success = delivered / counted runs that ended delivered, failed or blocked.
- Adjusted success leaves out input and infra failures (not the agent's fault).
- Cost: run.json "cost.usd" (runtime or estimated from config/prices.yaml).
Python 3.8+, stdlib only. Publish the file as a CI artifact or on Pages.
"""
import argparse, datetime as dt, glob, html, json, os, shutil, statistics, sys, tempfile

ENDED = ("delivered", "failed", "blocked")


def load(root):
    runs = []
    for p in glob.glob(os.path.join(root, "**", "run.json"), recursive=True):
        try:
            with open(p) as fh:
                r = json.load(fh)
        except (OSError, ValueError):
            continue
        if r.get("schema") != "run-record/v1":
            continue
        st = [s.get("started_at") for s in r.get("stages") or [] if s.get("started_at")]
        r["_start"] = min(st) if st else dt.datetime.fromtimestamp(os.path.getmtime(p), dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        r["_dur"] = sum(s.get("duration_s") or 0 for s in r.get("stages") or [])
        runs.append(r)
    return sorted(runs, key=lambda r: r["_start"], reverse=True)


def week(r):
    d = dt.datetime.strptime(r["_start"][:10], "%Y-%m-%d").date()
    y, w, _ = d.isocalendar()
    return f"{y}-W{w:02d}"


def pct(a, b):
    return f"{100 * a / b:.0f}%" if b else "–"


def metrics(runs):
    c = [r for r in runs if r.get("run", {}).get("mode", "real") in ("real", "rework", "new") and r.get("outcome") in ENDED]
    ok = sum(1 for r in c if r["outcome"] == "delivered")
    excl = sum(1 for r in c if (r.get("failure") or {}).get("category") in ("input", "infra"))
    fix = [s.get("fix_rounds") or 0 for r in c for s in r.get("stages") or [] if s.get("stage") in ("build", "verify")]
    durs = [r["_dur"] for r in c]
    cost = [(r.get("cost") or {}).get("usd") for r in c if r.get("cost")]
    return {"runs": len(c), "raw": pct(ok, len(c)), "adjusted": pct(ok, len(c) - excl),
            "fix_rounds": f"{statistics.mean(fix):.1f}" if fix else "–",
            "median_min": f"{statistics.median(durs) / 60:.0f}" if durs else "–",
            "p90_min": f"{sorted(durs)[int(0.9 * (len(durs) - 1))] / 60:.0f}" if durs else "–",
            "cost": f"${sum(cost):.2f}" if cost else "–"}


def render(runs, weeks):
    e = html.escape
    by_week = {}
    for r in runs:
        by_week.setdefault(week(r), []).append(r)
    wk = sorted(by_week)[-weeks:][::-1]
    cols = ["runs", "raw", "adjusted", "fix_rounds", "median_min", "p90_min", "cost"]
    head = ["Week", "Counted runs", "Raw success", "Adjusted success", "Fix rounds / stage", "Median min", "p90 min", "Cost"]
    mrows = "".join("<tr><td>%s</td>%s</tr>" % (w, "".join(f"<td>{e(str(metrics(by_week[w])[k]))}</td>" for k in cols)) for w in wk)
    rrows = ""
    for r in runs:
        f = r.get("failure") or {}
        run = r.get("run", {})
        link = f'<a href="{e(run["url"])}">{e(run.get("id", ""))}</a>' if run.get("url") else e(str(run.get("id", "")))
        rrows += "<tr class='%s'><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>" % (
            e(r.get("outcome", "")), e(r["_start"][:16].replace("T", " ")), link, e(run.get("mode", "")), e(run.get("task_type", "")),
            e(r.get("outcome", "")), e(f.get("category", "")), e(f.get("reason", "")),
            e(f"${r['cost']['usd']:.2f}" if r.get("cost") else ""))
    return f"""<!doctype html><meta charset="utf-8"><title>Factory report</title>
<style>body{{font:14px system-ui,sans-serif;margin:2em}}table{{border-collapse:collapse;margin-bottom:2em}}
td,th{{border:1px solid #ccc;padding:4px 8px;text-align:left}}tr.failed,tr.blocked{{background:#fdecea}}
tr.delivered{{background:#eef8ee}}tr.eval,tr.dry-run{{color:#777}}</style>
<h1>Factory report</h1><p>Generated {dt.datetime.now(dt.timezone.utc):%Y-%m-%d %H:%M} UTC from {len(runs)} records.
Adjusted success leaves out input and infra failures; eval and dry-run runs are not counted.</p>
<h2>Per week</h2><table><tr>{"".join(f"<th>{h}</th>" for h in head)}</tr>{mrows}</table>
<h2>Runs</h2><table><tr><th>Start (UTC)</th><th>Run</th><th>Mode</th><th>Type</th><th>Outcome</th><th>Category</th><th>Reason</th><th>Cost</th></tr>{rrows}</table>
"""


def self_test():
    d = tempfile.mkdtemp()
    def rec(i, mode, outcome, cat=None, cost=None):
        p = os.path.join(d, "2026-12", f"r{i}")
        os.makedirs(p)
        r = {"schema": "run-record/v1", "run": {"id": f"r{i}", "mode": mode, "task_type": "bugfix"}, "outcome": outcome,
             "stages": [{"stage": "build", "status": "passed", "started_at": "2026-12-14T10:00:00Z", "duration_s": 600, "fix_rounds": 1}]}
        if cat: r["failure"] = {"category": cat, "reason": f"{cat} <reason>"}
        if cost is not None: r["cost"] = {"usd": cost, "source": "runtime"}
        with open(os.path.join(p, "run.json"), "w") as fh:
            json.dump(r, fh)
    rec(1, "real", "delivered", cost=1.0); rec(2, "real", "failed", "infra"); rec(3, "real", "failed", "agent", 2.0)
    rec(4, "eval", "eval", "agent"); rec(5, "dry-run", "dry-run")
    m = metrics(load(d))
    ok = m["runs"] == 3 and m["raw"] == "33%" and m["adjusted"] == "50%" and m["cost"] == "$3.00"
    out = render(load(d), 12)
    ok = ok and "&lt;reason&gt;" in out and out.count("<tr class=") == 5
    shutil.rmtree(d)
    print(("ok  " if ok else "FAIL") + f" metrics {m}")
    return 0 if ok else 1


def main():
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(self_test())
    a = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    a.add_argument("records"); a.add_argument("-o", "--out", default="report.html"); a.add_argument("--weeks", type=int, default=12)
    o = a.parse_args()
    runs = load(o.records)
    with open(o.out, "w") as fh:
        fh.write(render(runs, o.weeks))
    print(f"{o.out}: {len(runs)} runs")


if __name__ == "__main__":
    main()
