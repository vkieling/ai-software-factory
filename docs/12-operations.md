# Operations

Once a factory delivers real PR/MRs, it needs upkeep: open PR/MRs drift from main, platforms move,
disks fill up and the factory itself changes. This guide covers periodic jobs, capacity and
scheduling around a single expensive resource, the ways runs are launched, deploying the
factory itself, and upkeep checklists. Done well, operations take minutes per week.

## Periodic jobs

Run recurring work as small jobs with one scheduler, one state store and one status view.

| Job | Purpose | Typical schedule |
|---|---|---|
| Stale PR/MRs | Update open factory PR/MRs from main ([mechanics](09-delivery-and-rework.md#keeping-prmrs-fresh)) | Workday mornings |
| Smoke run | One known-good ticket end to end, proves the whole path works | Weekly |
| Housekeeping | Clean old workspaces, logs past retention, caches | Weekly, off-hours |
| Platform sync | Update the platform or toolchain, test build, roll back on failure | Every one to two weeks, nightly |
| Weekly evals | Run the eval set ([evals](11-evals.md)) to track quality | Weekly, yields to ticket runs |

### Job contract

Give every job the same small interface:

- name, title, description (for the dashboard),
- schedule (cron) and optional time window,
- whether it needs the shared slot,
- timeout and optional cost cap,
- paused by default when first deployed,
- a `run` function that checks for cancellation regularly, supports dry-run and records a
  result (status, summary, details, cost).

A broken job module must not stop the other jobs; report it in a self-check.

### Design rules

- **Housekeeping never deletes build output** the factory relies on. Rebuilding a large tree
  takes hours. Use an allow-list of what may be cleaned.
- **Platform sync must be reversible:** test build after sync, automatic or one-step rollback,
  and a slot lock while a rollback is pending.
- **Jobs launch runs through the same entry point** as people do, so they get the same
  checks and records.
- **New jobs start paused.** Enable them after one dry run.
- Show each job's last result, next run and pause state on the dashboard
  ([observability](10-observability.md)).

## Capacity and scheduling

Many factories have one expensive resource: a large source tree, an emulator, a device, a
licence. Treat it as a single slot.

- **One run holds the slot** from prepare to report, guarded by a lock and an owner marker;
  others wait in a queue. Mechanics in [runners](03-runners.md#shared-expensive-resources).
- **Priorities:** ticket runs first, then rework, then periodic jobs. Weekly evals and smoke
  runs give way when ticket runs wait.
- **Windows:** put heavy jobs (platform sync, evals, housekeeping) in nightly or weekend
  windows. A job that can't finish in its window waits for the next one.
- **Never auto-cancel** a running factory run because of a new commit; long builds lose hours.

Trade-off: one slot is simple and safe but limits throughput. Add a second slot only when queue
time becomes a real problem, and only with fully separate workspaces.

## Launching

| Way | For | Notes |
|---|---|---|
| Manual pipeline trigger | Factory maintainers | Simple, needs CI access |
| Dashboard launch | The wider team | Authenticated and attributed, validated input |
| System launch | Periodic jobs | Same entry point, launcher recorded as the job |

Authentication, attribution and the threat model for launching are owned by
[security](13-security.md#launching-password-and-identity). Operational rules:

- Validate input before starting: ticket exists, spec passes intake.
- Show whether launching is enabled and why not, instead of hiding the button.
- Roll out in steps: monitoring only, then launch for a few people, then for the team. Write
  acceptance tests for each step.

## Deploying the factory itself

The factory is software. Treat its changes like product changes.

- **Tests run on the real runner**, not only locally; runners differ in language versions,
  tools and paths.
- **Deploy only when no run is in flight.** Check the slot owner first; wait or schedule.
- **Deploy windows:** prefer quiet hours; avoid deploying just before a scheduled job.
- **Health check after deploy** for the dashboard and the job scheduler, with automatic
  restart wait.
- **Small rollout notes** per deploy: what changed, how it was verified, how to roll back.
- **Factory commits skip product CI** where possible, and product CI never triggers factory
  deploys by accident.

## Upkeep checklists

### Weekly

- [ ] Smoke run passed
- [ ] Periodic jobs green; failures understood
- [ ] Failure categories reviewed; product and infra failures handed to the right owners
- [ ] Open factory PR/MRs: none stale, reviews answered
- [ ] Disk and cost within limits

### Monthly

- [ ] Eval trend checked against the baseline
- [ ] Improvement round planned or done ([improvement loop](15-improvement-loop.md))
- [ ] Access list for launching reviewed
- [ ] Credentials and tokens checked for expiry
- [ ] Retention and housekeeping allow-list still correct

### After a platform or model change

- [ ] Test build and smoke run passed
- [ ] Eval set run and compared
- [ ] Instructions and tools still match the new version

## Checklist

- [ ] One scheduler with a shared job contract; new jobs start paused
- [ ] Housekeeping never deletes build output
- [ ] Platform sync tested and reversible
- [ ] Single slot guarded, with priorities and windows
- [ ] Launching authenticated and attributed
- [ ] Factory deployed through tests on the real runner, with no run in flight
- [ ] Weekly and monthly upkeep done
