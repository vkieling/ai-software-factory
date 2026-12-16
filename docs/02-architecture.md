# Architecture: components, stages and records

A factory is a small set of components around one pipeline of stages: intake, prepare,
implement, build, verify, review, deliver and report. Each stage has defined inputs and outputs
and writes into a run record, so every run can be inspected and measured.
This document describes the components, the data flow and the state a run keeps.

## Components

| Component | Responsibility | Examples |
|---|---|---|
| Issue tracker + spec | Holds tickets; the spec is a structured block in the ticket or a file | Jira, GitHub Issues, GitLab Issues, a `requests/` folder |
| Launcher / dashboard | Starts runs (manual, form, periodic job), shows progress and history | CI "run pipeline" button, a small web app, a CLI |
| Orchestrator | Sequences stages, holds locks, passes artifacts | GitHub Actions, GitLab CI, a local loop script |
| Runner | Machine where stages execute | Hosted or self-hosted CI runner, VM, workstation |
| Workspace | Checked-out repositories plus a scratch folder for the run | Clean clone per run or a reset long-lived tree |
| Agent runtime | Runs the coding agent headless with instructions and permissions | OpenCode (reference), Claude Code, Codex |
| Gates | Deterministic checks: build, tests, format, lint, hygiene | Build system, test runners, linters, emulator tests |
| Reviewer | Separate read-only AI session judging the diff | Same runtime, different agent config and prompt |
| Delivery | Commits, scans for secrets, pushes, opens PR/MRs | Git + forge API with a technical user token |
| Run records | Stored per run: spec used, stages, cost, outcome, category | JSON artifacts, a small database |
| Periodic jobs | Upkeep: syncing trees, updating stale PR/MRs, smoke runs, evals | Cron, scheduled pipelines |
| Evals | Replayed practice tasks with hidden tests | A task set plus a scoring stage |

Keep the **factory in its own repository**: pipeline definition, runner scripts, agent
instructions, reviewer prompt, templates. Product repositories stay unchanged apart from their
normal agent instruction files; this keeps factory changes reviewable and versioned separately.

## Data flow

```mermaid
flowchart TB
  subgraph Tracker
    TK[Ticket + spec]
  end
  L[Launcher / dashboard] -->|ticket key, options| O[Orchestrator]
  TK -->|read-only| I
  subgraph Run on runner
    I[intake] --> P[prepare] --> IM[implement] --> B[build] --> V[verify] --> RV[review] --> D[deliver] --> RP[report]
    B -- fix round --> IM
    V -- fix round --> IM
    RV -- review fix --> IM
  end
  O --> I
  D -->|push branches, open PR/MRs| F[(Forge)]
  RP --> RR[(Run records)]
  RR --> L
  F -->|people review, merge| MAIN[main]
  F -->|review comments| L
```

The tracker is read-only for the factory in the simplest design; status lives in the forge (PR/MR
labels) and on the dashboard. Writing back to tickets is optional and adds a credential.

## Stage model

| Stage | Inputs | Does | Outputs |
|---|---|---|---|
| intake | Ticket key, launch options | Fetch the ticket, extract and validate the spec, check it is in scope, detect rework | Spec snapshot, run plan (repos, task type, mode) or an *input* failure |
| prepare | Spec snapshot | Take the lock, reset or clone repos to latest main, install agent config, for rework fetch PR/MR branches and comments; optionally check the base builds ([07](07-quality-gates.md)) | Clean workspace, base commits recorded |
| implement | Workspace, spec, instructions | Agent session edits code and writes the result file | Diff, result file, agent log, token usage |
| build | Diff | Compile, fast gates (format, lint, hygiene), unit and host tests | Pass, or evidence for a fix round |
| verify | Built artefacts | Slower gates: integration, emulator/device, end-to-end UI tests | Pass, or evidence for a fix round |
| review | Diff, spec, standards | Read-only reviewer produces findings with severity | Findings; blocking ones go to a bounded review-fix loop |
| deliver | Green diff, result file, findings | Commit, secret scan, push branches, open or update PR/MRs, cross-link | PR/MR URLs |
| report | Everything above | Write the run record, upload small artifacts, clean up, release the lock | Run record |

Design rules:

- **Fail early and cheap.** Intake rejects bad specs before the lock is taken; build gates run
  fastest-first.
- **Fix rounds are bounded.** Each gate allows a small number of retries (for example two), with
  structured evidence (failing command, trimmed log, file list). If the same failure repeats, stop:
  non-converging loops burn time and money.
- **Classify before you retry.** A failure already present on main (*product*) or a runner
  fault (*infra*) never goes to the agent. The base check is in
  [07-quality-gates](07-quality-gates.md), the categories in [10-observability](10-observability.md).
- **report always runs**, also after failure or cancellation, and prepare repeats the cleanup in
  case a previous report never ran.
- **Dry run and validate** are options of the same pipeline (skip push; stop after intake), not
  separate pipelines.

### Rework runs

A rework is the same pipeline with a different entry: intake finds the open factory PR/MRs for
the ticket, prepare updates their branches from latest main (see [04-git-flows](04-git-flows.md))
and collects unresolved review comments as input, and deliver pushes to the existing branches
instead of opening new PR/MRs. See [09-delivery-and-rework](09-delivery-and-rework.md).

```mermaid
sequenceDiagram
  participant Dev as Reviewer (person)
  participant L as Launcher
  participant F as Factory
  participant G as Forge
  Dev->>G: Comments on factory PR/MR
  Dev->>L: Start rework for ticket
  L->>F: run(ticket, rework)
  F->>G: Read open PR/MRs + unresolved threads
  F->>F: Rebase on main, agent addresses comments, gates, review
  F->>G: Lease-protected push, reply to threads
  G-->>Dev: Updated PR/MR
```

## State and artifacts

A run keeps its state in files. Keep them small, structured and versioned. The blueprint uses
these names everywhere (docs, templates, pipelines); rename them once if you like, but keep one
name per artifact.

| Artifact | Path | Written by | Kept |
|---|---|---|---|
| Scratch directory | `.factory/` in the workspace root | prepare creates, report cleans | Never delivered; excluded from commits |
| Spec snapshot | `.factory/spec.yaml` | intake | Long-term, with the run record |
| Plan | `.factory/plan.md` | agent | Run artifact |
| Result file | `.factory/result.yaml` | agent, every session | With the run record |
| Gate evidence | `.factory/evidence/` (log excerpts, test XML, screenshots) | build, verify | Run artifact |
| Review output | `.factory/review.yaml` | review stage, from the read-only reviewer's answer | With the run record |
| Logs | `.factory/logs/` (stage logs, transcripts) | every stage | Per retention policy |
| Run record | `.factory/run.json`, copied to central storage | report | Long-term |

Every stage is a script with the stage's name (`intake`, `prepare`, `implement`, `build`,
`verify`, `review`, `deliver`, `report`); the pipeline skeletons in `templates/pipelines/` call
them as `runner/<stage>.sh`, relative to the factory folder (the folder or repository that holds
the factory's scripts and instructions). Shared helpers live in `runner/lib/`. Everywhere in the
blueprint, `runner/<stage>.sh` means this path.

### Spec snapshot

The exact spec text and parsed fields the run used, plus the ticket key and fetch time. Stored
with the run record and kept long-term, so a run can be replayed and evals can reuse real specs.

### Result file

Written by the agent at the end of every session (implement, fix, rework):

- `status`: done or blocked
- `summary`: one paragraph; its first sentence becomes the commit subject
- `repos_changed`, `assumptions`, `acceptance_inferred`, `verification`, `followups`

The factory validates it; a missing or malformed result file is an *agent* failure. Schema in
[templates/result-file.schema.yaml](../templates/result-file.schema.yaml); details in
[06-agent-instructions](06-agent-instructions.md).

### Run record

Written by report:

- identifiers: run ID, ticket, launcher and who started it, factory version (commit)
- spec snapshot reference, task type, mode (deliver, dry run, rework, eval)
- per stage: start, end, outcome, fix rounds used
- agent and reviewer usage: model, tokens, cost
- outcome and **failure category** (agent, product, infra, input), with the failing stage
- PR/MR links, review findings count by severity

Run records feed the dashboard and metrics ([10-observability](10-observability.md)).

### Locks and ownership

When runs share a resource (one large build tree, one device), the orchestrator holds a lock for
the whole run and prepare writes an owner marker into the workspace; every later stage checks the
marker. Two layers protect against a misconfigured queue. See [03-runners](03-runners.md).

## Choosing boundaries

- **One agent session across repositories** when changes are coupled (contract plus consumers):
  the agent sees all of them and keeps them consistent. Separate sessions per repository only
  when repos are truly independent.
- **Build in the factory, rebuild in product CI.** The factory's build is for fast feedback; the
  PR/MR's own CI is the source of truth. Do not ship build outputs from the factory.
- **Separate parent and child pipeline** when a lock must cover several jobs: intake runs outside
  the lock, the child holds it end to end.

## Checklist

- [ ] Factory code, prompts and pipeline live in their own repository.
- [ ] All eight stages exist, each with defined inputs and outputs.
- [ ] Intake validates the spec before any lock or expensive step.
- [ ] Fix rounds are bounded and stop on repeated identical failures.
- [ ] Run artifacts use one name each under `.factory/`; spec snapshot, result file and run
      record have versioned schemas.
- [ ] report always runs and cleans up; prepare cleans up again.
- [ ] Shared resources are protected by a lock plus an owner marker.
- [ ] Rework reuses the same pipeline with a different entry.
