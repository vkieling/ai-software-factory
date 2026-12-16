# Concept: what an AI software factory is

An AI software factory turns a structured ticket into a reviewed pull/merge request: a coding
agent implements the change in a sandbox, deterministic gates and an independent AI review check
it, and people decide whether to merge. It does not replace engineers; it moves them from typing
routine changes to specifying, reviewing and steering. This document explains the idea, the
principles that make it trustworthy, and where it fits.

## The idea in one picture

```mermaid
flowchart LR
  T[Ticket with spec] --> F[Factory run]
  F --> PR[PR/MR ready for review]
  PR --> H{People review}
  H -- merge --> M[main]
  H -- review comments --> R[Rework run] --> PR
```

A **run** is one end-to-end execution for one **ticket**. It reads the **spec**, prepares a clean
**workspace**, lets the **agent** edit code, runs **gates** (build, tests, format, lint), asks a
read-only **reviewer** for a second opinion, and ends in **delivery**: branches pushed and PR/MRs
opened. Every run leaves a **run record**. People merge; the factory never does.

## Why build one

- **Throughput on routine work.** Many tickets are well understood: add a property, extend a test,
  wire a new field through three layers. An agent with a good spec does these reliably.
- **Consistency.** The same instructions, gates and review rules apply to every change, at any hour.
- **Better specs.** Writing a spec the factory can execute forces the clarity that also helps human
  implementers and reviewers.
- **Measurable quality.** Because runs are recorded and replayable, you can measure success rates,
  cost and failure causes instead of arguing from anecdotes.
- **Engineers stay in control.** The output is an ordinary PR/MR in the normal review flow, so
  adoption needs no change in governance.

## Core principles

Each principle is a design rule with a trade-off. Later documents show how to implement them.

### 1. People decide; the factory never merges

Delivery means pushing branches and opening PR/MRs. Merging stays with code owners, in the product
repositories' normal review flow, with their CI.

- Why: accountability stays where it already is; a bad run costs a closed PR/MR, not a broken main.
- Trade-off: a human is always on the critical path. That is the point; make reviewing cheap
  instead (clear MR text, small diffs, review findings attached).

### 2. The spec is the contract

The factory works from a structured, machine-readable spec in the ticket (goal, repositories,
acceptance criteria, constraints, task type), not from free prose. Intake validates it before
any expensive work starts. See [05-spec-and-intake](05-spec-and-intake.md).

- Why: an agent fills gaps with guesses; a spec reduces guesses and makes them visible as
  recorded assumptions.
- Trade-off: authors spend a few minutes more per ticket. Templates and examples keep this small.
- Design rule: snapshot the exact spec used by each run, so results are reproducible even if the
  ticket is edited later.

### 3. The agent is sandboxed and has limited permissions

The agent edits only the workspace, cannot see delivery credentials, cannot push, and runs with
an explicit permission config (allowed paths, commands, network). See [03-runners](03-runners.md)
and [13-security](13-security.md).

- Why: the agent reads untrusted text (tickets, comments, code) and may be steered by it. Limit
  what any steering could achieve.
- Trade-off: some convenient actions (installing a tool, calling an API) need explicit design.

### 4. Deterministic gates before AI judgement

Build, tests, formatting, lint and hygiene checks run first and decide pass/fail. Failures go back
to the agent as a **fix round** with concrete evidence. Only a green change reaches AI review. See
[07-quality-gates](07-quality-gates.md).

- Why: gates are cheap, repeatable and unarguable; AI judgement is better spent on design and
  spec fit than on spotting a compile error.
- Trade-off: long builds make gates slow. Order them from fast to slow and cache aggressively.

### 5. Independent, read-only AI review

A separate reviewer session, with its own instructions and no write access, checks the diff
against the spec, acceptance criteria and coding standards. Blocking findings trigger a bounded
review-fix loop; remaining findings go into the PR/MR. See [08-ai-review](08-ai-review.md).

- Why: an author rarely spots its own blind spots; a fresh session with a different prompt does.
- Trade-off: extra time and model cost per run, usually small compared to the build.

### 6. Delivery is an ordinary PR/MR

Branch names, commit messages and MR text follow team conventions; changes spanning several
repositories become coordinated, cross-linked MRs. Review comments can start a **rework** run
that updates the same MRs. See [04-git-flows](04-git-flows.md) and
[09-delivery-and-rework](09-delivery-and-rework.md).

### 7. Every run is recorded and visible

Each run stores the spec used, stage outcomes, timings, cost, result file and a **failure
category** (agent, product, infra, input). A dashboard shows runs in progress and history. See
[10-observability](10-observability.md).

- Why: you cannot improve what you cannot see, and people trust what they can inspect.

### 8. Small, lean changes

Instructions and review both push for the smallest change that satisfies the spec: no drive-by
refactors, no speculative abstractions, no verbose comments. When the spec is ambiguous, the
agent finishes with stated assumptions rather than inventing scope.

- Why: small diffs are faster to review and safer to merge; bloat is the most common quality
  problem of coding agents.

### 9. Measure with evals

Practice tasks replayed from history, with hidden tests, measure the factory on a fixed set
before and after each change to prompts, models or pipeline. See [11-evals](11-evals.md).

- Why: without evals every tweak is a guess; with them, improvements compound
  ([15-improvement-loop](15-improvement-loop.md)).

## Good fits

- Changes with a clear pattern in the codebase: new configuration keys, fields, endpoints,
  adapters, test cases, small features along an existing seam.
- Work where acceptance can be checked by tests or builds.
- Bug fixes with a reproducer or a precise description of expected behaviour.
- Coordinated changes across several repositories that follow a known order (contract first).
- Documentation and test additions tied to code.
- Rework of review comments on factory PR/MRs.

## Poor fits

- Open-ended design or architecture work where the spec *is* the hard part.
- Changes whose correctness cannot be verified in the runner (hardware-only behaviour, manual
  visual judgement) unless you add a suitable gate.
- Large refactors touching most of a codebase; split them into specified steps first.
- Urgent production fixes where a human is faster than writing a spec.
- Tickets whose acceptance criteria are "make it better".

A useful test: *could a new team member do this from the ticket alone, with the code and the
docs?* If yes, the factory probably can too.

## What it is not

- **Not an auto-merger.** It proposes; people dispose.
- **Not a chat assistant.** Runs are batch, unattended and reproducible; interactive pairing is a
  different tool.
- **Not a replacement for CI.** Product CI still runs on factory PR/MRs exactly as on human ones.
- **Not a single prompt.** Most of its quality comes from specs, gates, review, records and evals
  around the model, not from the model alone.
- **Not finished at launch.** It is a product of its own, improved run by run.

## Checklist

- [ ] Delivery opens PR/MRs and has no merge permission.
- [ ] Tickets carry a structured spec, validated at intake and snapshotted per run.
- [ ] The agent runs sandboxed, without delivery credentials.
- [ ] Deterministic gates run before AI review; failures feed bounded fix rounds.
- [ ] A separate, read-only reviewer checks every change.
- [ ] Every run has a run record and is visible on a dashboard.
- [ ] Instructions and review enforce small changes and stated assumptions.
- [ ] An eval set exists and is run before changing prompts, models or stages.
