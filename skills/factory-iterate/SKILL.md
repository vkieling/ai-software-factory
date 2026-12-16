---
name: factory-iterate
description: Phase 10 and repeatable playbook for a factory improvement round (docs/15) — collect run data, run parallel read-only analysis agents with project-filled prompts, merge a ranked findings table, record the owner decision, plan streams by file ownership, set up worktrees, merge one at a time with tests on the real runner, measure before/after. Use when the user says "improve the factory", "analyse runs", "improvement round", "why are runs slow/expensive", "retro on the factory". Run again after every 30–50 runs.
---

# factory-iterate

One measured improvement round. Background: docs/15-improvement-loop.md (loop, prompt skeletons,
findings table), docs/14-build-up.md (which phase the factory is in), docs/10-observability.md,
docs/11-evals.md.

## 1. Read state

- Read `<factory>/setup/answers.yaml`: `observability.store`, `evals.tasks`, `design.runner`,
  `design.measures`, `delivery.label`, and `iterate.rounds` (previous rounds, deferred items).
- New round id: `R<n>` = last + 1. Round folder: `<factory>/rounds/R<n>/`.
- If there are fewer than ~10 real runs (always the case during the first setup), say so and
  offer: a) **set up the playbook only** (recommended at setup time) · b) run a round anyway on
  the little data there is · c) stop.

### Setup-time path: playbook only

Phase 10 during setup produces the playbook, not a round. Write:
- `<factory>/rounds/README.md` — when to start a round (2–4 weeks early on, then monthly or
  every 30–50 runs, after a model/platform change), where the data comes from
  (`observability.store`, eval reports, PR/MR threads with `delivery.label`), the analysis
  questions to start with (step 3 Q1 list), the analysis-agent prompt from step 4 filled for
  this project, the findings-table columns, the stream/worktree/merge rules from steps 5–6, and
  "run `factory-iterate` to start round R1".
- `<factory>/rounds/backlog.md` — empty list for ideas collected between rounds.
- `.gitignore`: `rounds/*/data/`.
- `answers.yaml`: `iterate: {rounds: [], playbook: rounds/README.md, generated: [...]}`.
Mark phase 10 `done` in `progress.md` with "playbook only" in its notes, and stop here; steps
2–8 run in later rounds.

## 2. Inspect: collect data (read-only)

Into `<factory>/rounds/R<n>/data/` (git-ignored):
- Run records since the previous round (min. last 20–30) from the observability store.
- Agent and reviewer transcripts, `review.yaml` files, delivered PR/MR diffs.
- Human review threads on factory PR/MRs (`gh api` / `glab api`, label from `delivery.label`).
- Latest eval report (the baseline) and periodic job status.
- Redact secrets with `<factory>/runner/lib/redact.sh`, and personal names; print counts per source.
- Compute the baseline: raw/adjusted success, median time per stage, fix rounds, cost per run,
  PR/MR size, eval pass rate → `baseline.md`.

## 3. Ask

1. **Analysis questions** (pick 4–6) — repetitive manual work in transcripts (recommended) ·
   run time/cost/failure breakdown (recommended) · human vs AI review comments (recommended) ·
   instruction bloat: rules used/ignored (recommended) · static-analysis gates that fit the repos ·
   a custom question from the owner or the deferred list.
2. **Round size** — 5–10 items (recommended) · 3 small items (clear cause/effect) · larger.
3. **Constraints** — none · freeze delivery format · freeze model/runtime · other.
4. **Coordinator** — this agent coordinates, owner approves each merge (recommended) · owner merges manually.

## 4. Confirm: analyse, then the owner decides

Start one read-only sub-agent per question in parallel, each with the docs/15 analysis skeleton
filled for this project:

```text
You are an analysis agent for an AI software factory. Read only; change nothing.
Question: <question>
Data: <factory>/rounds/R<n>/data/<subset>, covering <date range, run count>.
Context: stages <runner.stages>; gates <gates summary>; delivers PR/MRs to <forge> for
<repos>; task types <design.first_task_type, design.later_task_types>.
Do: count, don't guess; per finding give evidence (run IDs, file:line, counts), proposed change,
files it would touch (factory paths), effort S/M/L, gain S/M/L, how to measure. List what you
could not check.
Output: <factory>/rounds/R<n>/analysis/<slug>.md, findings table first, under 150 lines.
No secrets, no personal names.
```

Merge into `<factory>/rounds/R<n>/findings.md` using the docs/15 findings table columns
(# · Finding · Evidence · Proposed change · Files · Effort · Gain · Score · Measure), dedupe,
score = gain(1–3) × (4 − effort(1–3)), sort; add deferred items from earlier rounds.

### Owner decision

Show the table. Owner picks items, defers others, adds constraints. Record in
`<factory>/rounds/R<n>/decision.md`: chosen, deferred (with reason), constraints, date.

## 5. Generate: plan and implement

- `<factory>/rounds/R<n>/streams.md`: group chosen items so **each file has exactly one stream**
  (typical: instructions · agent tools · build checks · review loop · delivery/rework text ·
  operations). Per stream: items, owned files, readable files, interfaces relied on, tests, verify
  command, first or second wave. Merge order: lowest risk first.
- Worktrees (one per first-wave stream, same base):

  ```sh
  base=$(git -C <factory-repo> rev-parse HEAD)
  git -C <factory-repo> worktree add ../factory-R<n>-<stream> -b improve/R<n>-<stream> "$base"
  ```

- Start one fresh sub-agent per stream with the docs/15 implementation skeleton, filled with the
  worktree path, items with evidence, owned files, project constraints and test command. No push, no merge.

## 6. Verify: integrate and measure

Per stream, in merge order:
1. Read the diff; fix small issues, send larger ones back.
2. Merge that one stream into the factory main branch (owner approves).
3. Run the factory's full test suite **on the real runner** (not only locally); stop the line on failure.
4. Deploy only when no run is in flight (docs/12-operations.md).
Then brief second-wave streams on the new main the same way. Clean up:
`git worktree remove ../factory-R<n>-<stream>`.

Measure again: full eval set + at least one real ticket. Write `<factory>/rounds/R<n>/rollout.md`:
before/after table (same metrics as `baseline.md`), per item kept / reverted / reworked.

## 7. Update state

- Append to `iterate.rounds` in `answers.yaml`: `id`, `date`, `runs_analysed`, `items_done`,
  `deferred`, `baseline`, `after`; and `generated`. Mark phase 10 `done` in `progress.md`
  (notes: "round R<n> done").

## 8. Next

Tell the user the next round trigger: 2–4 weeks early on, then monthly or every 30–50 runs,
and right after a model/platform change. Collect ideas in a backlog between rounds; no changes
without evidence.
