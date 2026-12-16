# Observability

A factory you can't see into, you can't improve. This guide covers what to store per run,
which views a dashboard needs, the metrics that matter, how to classify failures
automatically, and how to handle logs safely. The goal: answer "what happened, why, and what
did it cost?" for any run in under a minute.

## Run records

Write one run record per run (`.factory/run.json`, see
[02-architecture.md](02-architecture.md#state-and-artifacts)) stored with the run's
artifacts and copied to a central place the dashboard reads.

| Field | Why |
|---|---|
| Run ID, links to pipeline and ticket | Find everything about one run |
| Mode (new, rework, eval, smoke) | Compare like with like |
| Task type | Metrics per type |
| Launch source and user (manual, dashboard, job) | Attribution, access review |
| Spec snapshot and hash | Tickets change; reworks and audits need the exact version used |
| Base commits per repository | Reproduce the run |
| Per stage: status, start, duration, attempts, fix rounds, stop reason | Where time goes, where runs fail |
| Per agent session: model, tokens (input, output, cache), steps, tool calls, tool errors, cost | Cost and efficiency |
| Review summary: rounds, findings per severity, blocking count | Review quality and loop behaviour |
| Changed files per repository, lines added and removed | Size and bloat |
| PR/MR links | Follow the delivery |
| Outcome (delivered, delivered with blockers, verified without changes, blocked, failed) | Success rate |
| Failure category and reason | Fix the right thing |
| Queue time | Capacity planning |

Design rules:

- **A missing stage means it didn't run.** Don't write empty placeholders.
- **Version the schema** (`run-record/v1`) and keep readers tolerant of new fields.
- **Write the record even when the run fails.** A final report stage that always runs is the
  simplest way.
- Keep full details (review findings, fix-round histories) in separate files next to the record.

Trade-off: rich records cost a little storage and code, but every improvement round
([improvement loop](15-improvement-loop.md)) starts from them.

## Dashboard essentials

Start small. These views cover most needs:

| View | Shows |
|---|---|
| Run list | Ticket, task type, mode, launcher, outcome badge, duration, cost, failure reason in one line |
| Run detail | Stage timeline, attempts, review findings, PR/MR links, why it failed |
| Queue | Running and waiting runs, who holds the shared slot |
| Jobs | Periodic job status, last result, next run, pause and resume ([operations](12-operations.md)) |
| Metrics | Trends per week: success, fix rounds, time, cost |

Lessons:

- Show **why a run failed** on the list, not only in the detail view.
- Refresh active runs and clear finished ones from live views automatically.
- Deploy the dashboard through a pipeline with a health check, like any other service.
- Keep tables readable on small screens; people check status from phones.

## Metrics

| Metric | Definition | Use |
|---|---|---|
| Success rate | Delivered or verified runs ÷ all runs | Headline number |
| Adjusted success rate | Same, excluding product, infra and input failures | Agent and factory quality |
| First-pass rate per stage | Stage passed without a fix round | Where the agent needs help |
| Fix rounds per run | Total and per stage | Cost driver, loop health |
| Review rounds and convergence | Rounds per run; whether blocking findings shrink each round | Review-fix loop health |
| Time per stage | Median and 90th percentile | Find the slow stage |
| Queue time | Launch to start | Capacity |
| Cost | Per run, per stage, per model | Budget, model choice |
| PR/MR size | Lines changed, share of tests and docs | Bloat |
| Human review effort | Review comments per PR/MR, rework runs per PR/MR | What people still fix |
| Eval score | See [evals](11-evals.md) | Quality over time |

Design rules:

- Report the **adjusted** success rate next to the raw one. Mixing in a broken main or a
  network outage hides real progress.
- Track medians, not averages, for time; long builds make averages noisy.
- Estimate cost from token counts and list prices when the runtime doesn't report it, and mark
  the source (`reported` or `estimated`).

## Failure categories

| Category | Meaning | Examples |
|---|---|---|
| agent | The agent or reviewer didn't solve the task | Build still fails after the fix-round cap, unresolved blocking findings |
| product | Main was already broken | The same tests fail on the base commit |
| infra | The runner or a service failed | Disk full, network error, agent runtime didn't start, timeout without progress |
| input | The ticket or spec is unusable | Intake validation failed, agent reports blocked on missing information |

### Automatic classification

Classify in the report stage, in this order:

1. Intake validation failed, or the agent returned "blocked" on the spec → **input**.
2. Known infra patterns in logs (connection errors, disk, preflight failure, runner lost) →
   **infra**.
3. The failing gate also fails on the base commit ([base check](07-quality-gates.md#did-the-agent-break-it-or-was-main-already-broken))
   → **product**.
4. Anything else → **agent**.

We learned that step 3 matters most: without it, a broken main is counted against the agent
and wastes fix rounds.

Keep the classifier's evidence (the matched pattern, the base-check result) in the run record,
and let people override the category on the dashboard.

## Alerts and job status

- Alert on: periodic job failed twice in a row, no successful smoke run this week, disk
  nearly full, cost over a daily cap, a run holding the shared slot longer than its timeout.
- Send alerts where the team already looks (chat channel, email); keep them few.
- Show job status on the dashboard with last result and next scheduled run.

## Logs

- Keep stage logs, agent transcripts and reviewer transcripts as run artifacts.
- **Redact** before storing: tokens, passwords, credentials in URLs, personal data. Redact in
  the logger, not by hand, and test the redaction.
- Retention: for example 30 days for full logs and transcripts, longer for run records.
  Transcripts are the best input for improvement rounds, so keep enough history.
- Store a short log excerpt for every failure in the run record, so the reason is visible
  without opening logs.

See [security](13-security.md) for secrets handling.

## Checklist

- [ ] Run record written for every run, including failures, with spec snapshot
- [ ] Schema versioned; cost marked as reported or estimated
- [ ] Dashboard shows failure reason, queue and job status
- [ ] Raw and adjusted success rates reported
- [ ] Failure categories set automatically with evidence
- [ ] Alerts for failing jobs, disk and cost caps
- [ ] Logs redacted and retention set
