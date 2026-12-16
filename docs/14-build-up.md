# Building a factory in phases

A factory is best built in small phases, each ending with something that works end to end and
data that shows whether it helps. This guide lays out six phases, from choosing the scope to a
lean, fast factory, generalised from a real build-up that took about four weeks from first
design to a self-improving factory. Each phase lists its goal, why it comes at that point, what
to build, exit criteria, lessons and rough effort.

## Overview

| Phase | Goal | Typical effort (1–2 people + agents) |
|---|---|---|
| 0 Decide | Scope, task types, success measures | 2–3 days |
| 1 First path | One task type from spec to PR/MR, human in the loop | 1 week |
| 2 Quality | Fix rounds, AI review, evals with hidden tests | 1 week |
| 3 Visibility | Run records, dashboard, metrics, failure categories, cost | 1 week |
| 4 Review loop and upkeep | Rework, rebasing, periodic jobs, controlled launching | 1–2 weeks |
| 5 Lean and fast | Instruction hygiene, deterministic checks, agent tools, smarter loops | 2–3 days per round, repeated |

Phases overlap a little in practice. The order matters more than the dates: each phase gives
the next one what it needs to work.

Design rule: **every phase ends with a real run on a real ticket.** A phase that is only
"designed" hasn't finished.

## Phase 0: decide scope and success measures

**Goal.** Agree on what the factory may do, for whom, and how you will know it works.

**Why first.** Without a fixed scope the factory grows into a general assistant, and you can't
measure it. Success measures chosen now become the metrics of phase 3.

**What to build.**

- A short design doc: the repositories in scope, the stage model
  ([architecture](02-architecture.md)) and the boundaries (the factory delivers, people merge).
- A list of task types (for example bugfix, new configuration property, small feature,
  dependency bump) and which one comes first. Pick a frequent, well-bounded type with clear
  tests.
- A first spec format for that type ([spec and intake](05-spec-and-intake.md)).
- Decision records for the big choices: separate factory repository, runner type
  ([runners](03-runners.md)), intake trigger, autonomy level, access model.
- Success measures, for example: share of runs that end in a mergeable PR/MR, human review time
  per PR/MR, cost per run, time from launch to PR/MR.
- Five to ten historical tickets of the first type, with their merged changes, as future evals.

**Exit criteria.** Written scope, first task type, spec draft, three to five decision records,
success measures with a target, a list of historical tickets.

**Lessons.**

- We learned to write decisions down as short records from day one. Later phases kept asking
  "why is it this way?", and the records answered in a minute.
- Keep the list of open questions (access rights, tokens, runner capacity) visible. Access
  questions took longer than any code.
- Start with one task type. A second one is cheap once the first path is solid.

## Phase 1: first end-to-end path

**Goal.** One ticket of the first task type goes from spec to agent to build and tests to an
open PR/MR, with a person checking every step.

**Why now.** The end-to-end path shows the hard parts early: runner setup, long builds,
credentials, shared resources. Polishing any single stage before this is premature.

**What to build.**

- Intake that validates the spec and stops early on bad input.
- A prepare stage that checks out a clean workspace at known base commits.
- The agent stage with lean instructions ([agent instructions](06-agent-instructions.md)), a
  preflight check that the agent runtime starts, and a structured result file.
- Build and test gates ([quality gates](07-quality-gates.md)).
- Delivery: push a branch and open a PR/MR, never merge ([git flows](04-git-flows.md)).
- A dry-run mode that does everything except push.
- A guard for any single shared resource (a large source tree, an emulator, a device): one run
  at a time, plus an owner marker checked by every stage.

**Exit criteria.** Three real tickets delivered as PR/MRs that a reviewer would accept with
minor comments. A failed run stops with a clear reason.

**Lessons.**

- Fail loudly on agent errors. An agent that exits with "success" but did nothing is the most
  common early surprise; check the result file and the diff.
- Long builds need generous stage timeouts and must never be cancelled automatically by a new
  commit.
- The agent should be able to run the same build and test commands as the gates, so it can
  check its own work before the gates do.
- Keep credentials out of the agent's environment from the first run ([security](13-security.md)).

## Phase 2: quality

**Goal.** Raise the share of runs that end in a good PR/MR, and measure that share honestly.

**Why now.** Phase 1 shows where runs fail. Before adding visibility or more users, make the
core path reliable.

**What to build.**

- Fix rounds: a gate failure goes back to the agent with the relevant log excerpt, up to a cap.
- A read-only AI reviewer before delivery ([AI review](08-ai-review.md)), with severities and
  a short list of shell commands it may use.
- Evals: historical tickets replayed at their base commit, scored against hidden tests the agent
  never sees ([evals](11-evals.md)). Add a few synthetic tasks for gaps.
- A rule for inferred acceptance criteria: the agent may add a small, fixed number, stated
  before implementing.

**Exit criteria.** An eval set of at least five tasks with a baseline score. Fix rounds and
review run on every ticket run. You can say "this change made the factory better" with numbers.

**Lessons.**

- Hidden tests beat checklists alone. We learned to also check the agent's own tests, for
  example with small mutations of the changed code: tests that pass on broken code aren't tests.
- Pin evals to a single base commit per task, or results drift for reasons outside the factory.
- A reviewer that only lists problems pushes the agent towards more code and more tests. Tell
  it what a good, lean change looks like, too. (Phase 5 returns to this.)

## Phase 3: visibility

**Goal.** Everyone can see what the factory did, why runs failed and what they cost.

**Why now.** With real runs and evals, data piles up. Without records you argue from memory.

**What to build** ([observability](10-observability.md)).

- A run record per run: spec snapshot, stages with durations and attempts, review summary,
  tokens and cost per session, outcome, failure category.
- Cost estimation per session, stage and model.
- A dashboard: run list, run detail with "why did it fail", queue, job status.
- Failure categories (agent, product, infra, input), set automatically where possible.

**Exit criteria.** Every run has a record. The dashboard answers "what is running, what
failed and why, what did it cost this week" without reading logs.

**Lessons.**

- Show the failure reason on the first screen. It was the most used dashboard feature.
- Deploy the dashboard like any other software: through a pipeline, with a health check.
- Store the exact spec used by each run. Tickets change; reworks need the version that was
  delivered.

## Phase 4: review loop and upkeep

**Goal.** The factory keeps its own PR/MRs alive until a person merges them, and runs without
daily attention.

**Why now.** Once PR/MRs are delivered regularly, review comments and drifting main branches
become the main source of manual work.

**What to build.**

- Rework: a run that reads open review threads, updates the PR/MR and replies per thread
  ([delivery and rework](09-delivery-and-rework.md)). Reuse the spec snapshot of the delivered run.
- Rebasing open PR/MRs onto main with safeguards (force-with-lease, stop on conflicts the agent
  can't resolve with confidence).
- A "verified, no changes" outcome: a rework that finds nothing to change still proves the
  branch builds and passes, and says so on the PR/MR.
- Periodic jobs ([operations](12-operations.md)): stale PR/MRs, weekly smoke run, housekeeping,
  platform sync, weekly evals.
- Launching for the wider team: a dashboard launch with a password and user attribution, plus a
  threat model ([security](13-security.md)).

**Exit criteria.** A PR/MR with review comments gets reworked without manual steps. Periodic jobs
run for two weeks with visible status. Teammates launch runs themselves.

**Lessons.**

- Roll out launching in steps: monitoring only, then launch with a guard, then wider access.
  Each step had its own acceptance tests, and that made fixes small.
- Periodic jobs share the expensive slot with ticket runs. Give them time windows and let
  ticket runs win.
- Keep a short rollout note per change of the factory itself. It doubles as the upkeep log.

## Phase 5: lean and fast

**Goal.** Make runs shorter, cheaper and their PR/MRs smaller, based on data from phases 2–4.

**Why now.** Only now is there enough real data: transcripts, PR/MR diffs, human review comments,
run times. Optimising earlier means guessing.

**What to build** (typical findings, see [improvement loop](15-improvement-loop.md)).

- Instruction hygiene: remove rules nobody needs, add lean-output rules (no unrequested docs,
  tests proportional to the change).
- Deterministic gates for formatting, lint and hygiene, so the reviewer doesn't spend rounds on
  them.
- Agent tools: one command for "build, test and show the relevant log lines" instead of
  hand-written commands in every session.
- Smarter loops: cap review-fix rounds, stop when findings don't converge, and only block on
  findings that matter.
- A check that main itself is healthy, so a broken main is classified as a product failure
  ([quality gates](07-quality-gates.md#did-the-agent-break-it-or-was-main-already-broken)).
- Clearer PR/MR text and titles.

**Exit criteria.** A before/after measurement with evals and at least one real ticket shows
equal or better quality at lower time or cost.

**Lessons.**

- The best ideas came from the data, not from intuition: what agents repeated across
  transcripts, what humans commented on that the reviewer missed.
- Split the work by file ownership so parallel agents don't collide, and merge one stream at a
  time with a full test run in between.
- This phase never ends. Repeat it on a cadence.

## Pitfalls across phases

| Pitfall | Design rule |
|---|---|
| Building the dashboard before the path works | Data first, views second |
| Many task types at once | One type to "boring", then the next |
| Trusting the agent's own success report | Gates and hidden tests decide |
| Treating the factory as a script | It is software: tests, deploys, decision records |
| Optimising by intuition | Measure, then change, then measure again |

## Checklist

- [ ] Scope, first task type and success measures written down
- [ ] One ticket delivered end to end with dry-run and real mode
- [ ] Fix rounds, AI review and an eval baseline in place
- [ ] Run records, dashboard and failure categories live
- [ ] Rework, rebasing and periodic jobs running unattended
- [ ] First improvement round measured before and after
